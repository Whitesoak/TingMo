using NAudio.CoreAudioApi;
using System.Diagnostics;
using System.IO;
using System.Threading.Channels;
using NAudio.Wave;

namespace TingMo;

public sealed class Session
{
    private record Packet(double At, byte[]? Bytes = null, bool Switch = false, bool Record = false);
    private readonly Channel<Packet> inbox = Channel.CreateBounded<Packet>(256);
    private readonly Stopwatch watch = new();
    private readonly Options settings;
    private readonly Action<Caption> final;
    private readonly Action<string> preview;
    private readonly Action<string> error;
    private readonly Action<string?> recording;
    private readonly Action<double> meter;
    private Engine? engine;
    private WasapiCapture? capture;
    private Resampler? audio;
    private Transcript? log;
    private Task? worker;
    private System.Threading.Timer? timer;
    private bool stopping;
    private long samples;
    public double Elapsed => watch.Elapsed.TotalSeconds;

    public Session(Options options, Action<Caption> final, Action<string> preview, Action<string> error,
                   Action<string?> recording, Action<double> meter)
    {
        settings = options;
        this.final = final;
        this.preview = preview;
        this.error = error;
        this.recording = recording;
        this.meter = meter;
    }

    public async Task Start(bool record)
    {
        string models = Path.Combine(AppContext.BaseDirectory, "models");
        engine = await Task.Run(() => new Engine(models, settings.Language, settings.Terms, Save, preview, settings.Spoken));
        capture = settings.Microphone ? new WasapiCapture() : new WasapiLoopbackCapture();
        audio = new Resampler(capture.WaveFormat);
        capture.DataAvailable += (_, e) => {
            if (e.BytesRecorded > 0) Post(new(Elapsed, e.Buffer[..e.BytesRecorded]));
        };
        capture.RecordingStopped += (_, e) => {
            if (!stopping) error(e.Exception?.Message ?? "音频设备已断开，请重新开始。");
        };
        worker = Task.Run(Consume);
        watch.Start();
        if (record) Switch(true);
        capture.StartRecording();
        // Some loopback devices stop delivering samples during silence.
        timer = new System.Threading.Timer(_ => Post(new(Elapsed)), null, 250, 250);
    }

    private void Post(Packet item)
    {
        if (!inbox.Writer.TryWrite(item) && !stopping) error("本机未能及时处理音频，已停止识别。");
    }
    public void Switch(bool enable) => Post(new(Elapsed, Switch: true, Record: enable));

    private void Save(Caption c)
    {
        final(c);
        log?.Append(c);
    }

    private void Feed(float[] data)
    {
        if (data.Length == 0) return;
        double power = 0;
        foreach (float v in data) power += v * v;
        meter(Math.Clamp((10 * Math.Log10(power / data.Length + 1e-10) + 60) / 55, 0, 1));
        engine!.Feed(data, inbox.Reader.Count < 4);
        samples += data.Length;
    }

    private async Task Consume()
    {
        try {
            await foreach (var packet in inbox.Reader.ReadAllAsync()) {
                if (packet.Switch) {
                    var at = Math.Max(packet.At, samples / (double)Engine.Rate);
                    engine!.Boundary(at);
                    samples = (long)(at * Engine.Rate);
                    log?.Dispose();
                    log = null;
                    if (packet.Record) log = new Transcript(settings.Folder, settings.Srt, at);
                    recording(log?.PathName);
                    continue;
                }
                var pcm = packet.Bytes == null ? Array.Empty<float>() : audio!.Convert(packet.Bytes);
                long gap = (long)(packet.At * Engine.Rate) - pcm.Length - samples;
                if (gap > Engine.Rate * 0.22) {
                    if (gap > 2 * Engine.Rate) {
                        engine!.Boundary(packet.At - pcm.Length / (double)Engine.Rate);
                        samples += gap;
                    } else Feed(new float[gap]);
                }
                Feed(pcm);
            }
            engine!.Boundary(Elapsed);
        } catch (Exception ex) { error(ex.Message); }
        finally {
            try { log?.Dispose(); } catch (Exception ex) { error(ex.Message); }
        }
    }

    public async Task Stop()
    {
        stopping = true;
        timer?.Dispose();
        watch.Stop();
        try { capture?.Dispose(); }
        finally {
            inbox.Writer.TryComplete();
            if (worker != null) await worker;
            engine?.Dispose();
        }
    }
}
