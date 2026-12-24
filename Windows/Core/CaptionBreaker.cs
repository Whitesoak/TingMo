using System.Text;
using System.Text.RegularExpressions;

namespace TingMo;

public static class CaptionBreaker
{
    private const string Stop = "。！？!?；;…";
    private const string Comma = "，,：:、";
    private const string Close = "”’」』）》】〕）)\"'";
    private const string Open = "“‘「『（《【〔(";
    private const string Numbers = "0123456789〇零一二三四五六七八九十百千万亿两点";
    private static readonly string[] Starters = [
        "接下来", "下一步", "而且", "尽管", "即使", "虽然", "否则", "与此同时", "然后", "另外", "首先", "其次", "最后", "所以", "但是", "不过",
        "如果", "因为", "同时", "还有", "现在", "那么", "我们", "大家", "请大家", "今天", "明天"
    ];

    // The punctuation model may change case or add spaces around English words
    // and decimals. Only accept punctuation inserted between matching characters.
    public static string Restore(string original, string prediction, bool final)
    {
        var result = new StringBuilder();
        int j = 0;
        for (int i = 0; i <= original.Length; i++) {
            char mark = '\0';
            while (j < prediction.Length) {
                char p = prediction[j];
                if (char.IsWhiteSpace(p)) { j++; continue; }
                if (i < original.Length && char.ToLowerInvariant(original[i]) == char.ToLowerInvariant(p)) break;
                if (!"。！？!?，,；;：:.".Contains(p)) break;
                mark = p;
                j++;
            }
            if (mark != '\0' && i > 0 && (final || i < original.Length)
                && (!char.IsPunctuation(original[i-1]) || "%％".Contains(original[i-1])) && (i == original.Length ||
                    (!char.IsPunctuation(original[i]) && !Protected(original,i)))) result.Append(mark);
            if (i == original.Length) break;
            if (!char.IsWhiteSpace(original[i])) {
                if (j == prediction.Length || char.ToLowerInvariant(original[i]) != char.ToLowerInvariant(prediction[j]))
                    return original;
                j++;
            }
            result.Append(original[i]);
        }
        return j == prediction.Length ? result.ToString() : original;
    }

    private static bool Latin(char c) => char.IsAsciiLetterOrDigit(c) || c == '_';
    private static bool Protected(string s, int i)
    {
        var a = s[i-1];
        var b = s[i];
        if (char.IsHighSurrogate(a) || char.IsLowSurrogate(b) || Open.Contains(a) || Close.Contains(b)
            || Stop.Contains(b) || Comma.Contains(b) || ".%％".Contains(b)) return true;
        if (Latin(a) && Latin(b)) return true;
        if (i > 1 && ",，:：".Contains(a) && char.IsDigit(s[i-2]) && char.IsDigit(b)) return true;
        if (i > 1 && "'’".Contains(a) && Latin(s[i-2]) && Latin(b)) return true;
        if (i+1 < s.Length && "'’".Contains(b) && Latin(a) && Latin(s[i+1])) return true;
        if (i > 1 && ".-/:@".Contains(a) && Latin(s[i-2]) && Latin(b)) return true;
        if (i+1 < s.Length && "-/@".Contains(b) && Latin(a) && Latin(s[i+1])) return true;
        return Numbers.Contains(a) && (Numbers.Contains(b) || "年月日号时分秒元次个万亿".Contains(b));
    }

    private static bool SentenceEnd(string s, int i)
    {
        int k = i - 1;
        while (k >= 0 && Close.Contains(s[k])) k--;
        if (k < 0) return false;
        if (Stop.Contains(s[k]) || s[k] == '\n') return true;
        if (s[k] != '.') return false;
        if (k+1 < s.Length && Latin(s[k+1]) && k > 0 && Latin(s[k-1])) return false;
        string prior = s[Math.Max(0,k-10)..(k+1)];
        return !Regex.IsMatch(prior, @"(?i)(?:\b(?:mr|mrs|ms|dr|prof|sr|jr|vs|etc)|(?:\b[a-z]\.)+[a-z])\.$");
    }

    // Map SenseVoice token onsets to the original text. A correction or an
    // unexpected tokenization can invalidate the mapping. Use proportional
    // timing instead of attaching an unrelated pause to the wrong word.
    private static Dictionary<int,double> Clock(string text, double duration, string[]? tokens, float[]? times)
    {
        Dictionary<int,double> map = [];
        if (times == null || tokens == null || times.Length != tokens.Length) return map;
        int k = 0;
        double previous = 0;
        for (int n = 0; n < tokens.Length; n++) {
            if (!float.IsFinite(times[n]) || times[n] < previous || times[n] > duration) return [];
            bool first = true;
            foreach (var c in tokens[n].Where(char.IsLetterOrDigit)) {
                while (k < text.Length && !char.IsLetterOrDigit(text[k])) k++;
                if (k == text.Length || char.ToLowerInvariant(c) != char.ToLowerInvariant(text[k])) return [];
                if (first) map[k] = previous = times[n];
                first = false;
                k++;
            }
        }
        return text[k..].Any(char.IsLetterOrDigit) ? [] : map;
    }

    // CTC timestamps mark token peaks. A slowly pronounced word can have a
    // large inter-token interval even when the speaker never paused.
    private static double Silence(float[]? audio, double left, double right, double floor)
    {
        if (audio == null) return Math.Max(0, right - left - .30);
        if (right - left < .25) return 0;
        const int stride = Engine.Rate / 50;
        int run = 0, longest = 0;
        int end = Math.Min((int)(right * Engine.Rate), audio.Length);
        for (int i = (int)(left * Engine.Rate); i + stride <= end; i += stride) {
            double power = 0;
            for (int j = 0; j < stride; j++) power += audio[i+j] * audio[i+j];
            run = power / stride < floor ? run + 1 : 0;
            longest = Math.Max(longest, run);
        }
        return longest / 50.0;
    }

    public static List<Caption> Split(string text, double start, double end,
                                      string[]? tokens = null, float[]? times = null, float[]? audio = null,
                                      CaptionPreview? preview = null)
    {
        text = text.Trim();
        if (text.Length == 0) return [];
        var duration = Math.Max(.001, end - start);
        double floor = 0;
        if (audio is {Length: >0}) {
            foreach (var x in audio) floor += x*x;
            floor = Math.Max(1e-9, floor / audio.Length * .006);
        }
        var map = Clock(text, duration, tokens, times);
        double[] pauses = new double[text.Length+1];
        double[] time = new double[text.Length+1];
        double[] width = new double[text.Length+1];
        for (int i = 0; i < text.Length; i++)
            width[i+1] = width[i] + (text[i] <= 127 ? .53 : 1);
        int last = 0;
        double? previous = null;
        for (int i = 0; i <= text.Length; i++) {
            double at = duration;
            if (i < text.Length && !map.TryGetValue(i, out at)) continue;
            if (previous.HasValue && i < text.Length)
                pauses[i] = Silence(audio, previous.Value, at, floor);
            previous = at;
            if (i == 0) continue;
            var target = i == text.Length ? duration : Math.Max(time[last], at - pauses[i] / 2);
            for (int j = last+1; j <= i; j++)
                time[j] = time[last] + (target - time[last]) * (j-last) / (i-last);
            last = i;
        }

        // Find the best set of breaks up to each position, limiting the
        // search to one line. A long indivisible word may exceed the target.
        var candidates = new List<int> {0};
        var cost = new double[text.Length+1];
        var parent = new int[text.Length+1];
        preview?.Begin(text);
        for (int i = 1; i <= text.Length; i++) {
            bool lastChar = i == text.Length;
            if (!lastChar && Protected(text, i)) continue;
            bool required = lastChar || SentenceEnd(text,i) || preview?.Locked(i) == true;
            double penalty = 0;
            if (!required) {
                bool comma = Comma.Contains(text[i-1]);
                bool phrase = Starters.Any(s => text.AsSpan(i).StartsWith(s, StringComparison.Ordinal));
                if (preview?.Preferred(i) == true) penalty -= 4;
                if (comma) penalty -= 19;
                if (phrase) penalty -= comma ? 2 : 11;
                if (char.IsWhiteSpace(text[i-1])) penalty -= 5;
                if ("的在和与从把对是将了及这那第新每".Contains(text[i-1])) penalty += 9;
                if ("的了吗呢着过们".Contains(text[i])) penalty += 12;
                penalty -= pauses[i] >= .5 ? 29 :
                    Math.Min(comma || phrase ? 22 : 13, Math.Max(0,pauses[i]-.10)*80);
                if (comma && pauses[i] >= .14) penalty -= 4;
            }
            cost[i] = double.PositiveInfinity;
            double limit = required && char.IsPunctuation(text[i-1]) ? 24 : 23;
            for (int k = candidates.Count-1; k >= 0; k--) {
                int j = candidates[k];
                double size = width[i]-width[j];
                if (size > limit && k < candidates.Count-1) break;
                double delta = size-15, tiny = Math.Max(0,6-size);
                double slow = Math.Max(0,time[i]-time[j]-8);
                double line = 19 + delta*delta*.08 + tiny*tiny*3 + slow*slow*3;
                // SenseVoice punctuation often groups several complete clauses
                // with commas. Prefer one after a substantial clause, but don't
                // strand a two-character tail or split a compact list.
                bool clause = !required && Comma.Contains(text[i-1]) && size >= 11;
                double score = cost[j]+line+penalty - (clause ? 6 : 0);
                if (score < cost[i]) {
                    cost[i] = score;
                    parent[i] = j;
                }
            }
            if (required) candidates.Clear();
            candidates.Add(i);
        }
        var breaks = new Stack<int>();
        for (int i = text.Length; i > 0; i = parent[i]) breaks.Push(i);
        preview?.Observe(breaks);
        var parts = new List<Caption>();
        int from = 0;
        foreach (int cut in breaks) {
            string part = text[from..cut].Trim();
            if (part.Length > 0) {
                double a = start + time[from];
                double b = start + time[cut];
                if (parts.Count > 0 && (!part.Any(char.IsLetterOrDigit) || b - a < .02))
                    parts[^1] = parts[^1] with { End = b, Text = parts[^1].Text + part };
                else parts.Add(new(a, b, part));
            }
            from = cut;
        }
        return parts;
    }
}

// Remember only the positions that two consecutive drafts agree on. As
// soon as the ASR revises that prefix, let the affected lines reflow.
public sealed class CaptionPreview
{
    private string previous = "";
    private int shared;
    private HashSet<int> proposed = [];
    private readonly HashSet<int> locked = [];

    internal void Begin(string text)
    {
        shared = 0;
        while (shared < previous.Length && shared < text.Length && previous[shared] == text[shared]) shared++;
        locked.RemoveWhere(i => i >= shared);
        previous = text;
    }

    internal bool Locked(int i) => locked.Contains(i);
    internal bool Preferred(int i) => i+3 <= shared && proposed.Contains(i);

    internal void Observe(IEnumerable<int> breaks)
    {
        var next = breaks.Where(i => i < previous.Length).ToHashSet();
        locked.UnionWith(next.Where(Preferred));
        proposed = next;
    }
}
