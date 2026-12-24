using SherpaOnnx;
using System.Text.RegularExpressions;

namespace TingMo;

public record Caption(double Start, double End, string Text);

// Input is always 16 kHz mono and callbacks run on the consumer thread.
// Silero defines the utterance boundaries. SenseVoice re-decodes each complete
// utterance with context, so provisional text never accumulates in the log.
public sealed class Engine : IDisposable
{
    public const int Rate = 16000;
    private const int Window = 512;
    private readonly OfflineRecognizer recognizer;
    private readonly VoiceActivityDetector vad;
    private readonly OfflinePunctuation? punctuation;
    private readonly Action<Caption> commit;
    private readonly Action<string>? preview;
    private readonly (string From, string To)[] rules;
    private readonly float[] block = new float[Window];
    private readonly List<float> rolling = new();
    private int fill, lastPreview;
    private double origin;
    private bool talking;
    private CaptionPreview layout = new();
    private static readonly Regex Tags = new(@"<\|[^|]*\|>", RegexOptions.Compiled);

    public Engine(string models, string language, string terms, Action<Caption> final, Action<string>? draft, bool spokenNumbers = false)
    {
        commit = final;
        preview = draft;
        rules = terms.Split('\n').Select(x => x.Split("=>", StringSplitOptions.TrimEntries))
            .Where(x => x.Length == 2 && x[0].Length > 0 && x[1].Length > 0)
            .OrderByDescending(x => x[0].Length).Take(100).Select(x => (x[0], x[1])).ToArray();
        string Asset(string name) {
            var path = Path.Combine(models, name);
            if (!File.Exists(path)) throw new FileNotFoundException($"缺少模型 {name}，请完整解压安装包。");
            return path;
        }
        var config = new OfflineRecognizerConfig();
        config.ModelConfig.SenseVoice.Model = Asset("model.int8.onnx");
        config.ModelConfig.SenseVoice.Language = language;
        config.ModelConfig.SenseVoice.UseInverseTextNormalization = spokenNumbers ? 0 : 1;
        config.ModelConfig.Tokens = Asset("tokens.txt");
        config.ModelConfig.NumThreads = Math.Clamp(Environment.ProcessorCount / 2, 1, 4);
        config.ModelConfig.Provider = "cpu";
        var detector = new VadModelConfig();
        detector.SileroVad.Model = Asset("silero_vad.onnx");
        detector.SileroVad.Threshold = 0.39f;
        detector.SileroVad.MinSilenceDuration = 0.62f;
        detector.SileroVad.MinSpeechDuration = 0.18f;
        detector.SileroVad.MaxSpeechDuration = 17f;
        detector.SileroVad.WindowSize = Window;
        detector.SampleRate = Rate;
        detector.NumThreads = 1;
        if (language is "zh" or "auto" or "yue") {
            var punct = new OfflinePunctuationConfig();
            punct.Model.CtTransformer = Asset("punct.int8.onnx");
            punct.Model.NumThreads = 1;
            punctuation = new OfflinePunctuation(punct);
        }
        recognizer = new OfflineRecognizer(config);
        vad = new VoiceActivityDetector(detector, 60);
    }

    public void Feed(ReadOnlySpan<float> samples, bool showPreview = true)
    {
        while (!samples.IsEmpty) {
            int n = Math.Min(samples.Length, Window - fill);
            samples[..n].CopyTo(block.AsSpan(fill));
            samples = samples[n..];
            fill += n;
            if (fill != Window) continue;
            fill = 0;
            vad.AcceptWaveform(block);
            rolling.AddRange(block);
            bool active = vad.IsSpeechDetected();
            if (!active && rolling.Count > 10 * Window) rolling.RemoveRange(0, rolling.Count - 10 * Window);
            if (active && !talking) lastPreview = 0;
            talking = active;
            Drain();
            if (active && showPreview && preview != null && rolling.Count - lastPreview >= Rate * 0.8) {
                lastPreview = rolling.Count;
                var parts = Recognize(rolling.ToArray(), 0, false);
                if (parts.Count != 0) preview(string.Join("\n", parts.Select(c => c.Text)));
            }
        }
    }

    private void Drain()
    {
        while (!vad.IsEmpty()) {
            var segment = vad.Front();
            vad.Pop();
            double start = origin + segment.Start / (double)Rate;
            foreach (var part in Recognize(segment.Samples, start, true)) commit(part);
            layout = new();
            rolling.Clear();
            lastPreview = 0;
        }
    }

    private List<Caption> Recognize(float[] audio, double start, bool final)
    {
        if (audio.Length < Rate / 8) return [];
        using var stream = recognizer.CreateStream();
        stream.AcceptWaveform(Rate, audio);
        recognizer.Decode(stream);
        var raw = stream.Result;
        var text = Tags.Replace(raw.Text, "").Trim();
        foreach (var rule in rules) text = text.Replace(rule.From, rule.To, StringComparison.Ordinal);
        if (punctuation != null && text.Any(c => c is >= '\u3400' and <= '\u9fff')
            && !text.Any(c => "。！？；".Contains(c))) {
            text = CaptionBreaker.Restore(text, punctuation.AddPunct(text), final);
        }
        return CaptionBreaker.Split(text, start, start + audio.Length / (double)Rate, raw.Tokens, raw.Timestamps, audio,
                                    final ? null : layout);
    }

    // A record boundary forces completion before switching files. The sample
    // clock restarts with the offset of the next block, preserving real gaps.
    public void Boundary(double nextStart)
    {
        if (fill > 0) Feed(new float[Window - fill], false);
        vad.Flush();
        Drain();
        vad.Reset();
        layout = new();
        rolling.Clear();
        talking = false;
        lastPreview = 0;
        origin = nextStart;
    }

    public void Dispose() { vad.Dispose(); recognizer.Dispose(); punctuation?.Dispose(); }
}
