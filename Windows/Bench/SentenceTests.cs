using TingMo;
using SherpaOnnx;

public static class SentenceTests
{
    public static void Check(string models)
    {
        static void Require(bool ok, string message) {
            if (!ok) throw new Exception("Sentence check: " + message);
        }

        var quoted = CaptionBreaker.Split("他说：“开始吧！”我们先确认版本 3.14。还有问题吗？", 10, 18);
        Require(quoted.Count == 3 && quoted[0].Text == "他说：“开始吧！”" &&
                quoted[1].Text.EndsWith("3.14。"), "closing quote / decimal");
        Require(CaptionBreaker.Split("Dr. Wang is here. Let's start!",0,4).Count == 2, "abbreviation");
        const string raw = "今天我们发布v1.2.0请检查CPU占用率12.5%";
        var restored = CaptionBreaker.Restore(raw, "今天我们发布 V1 . 2 . 0，请检查 cpu 占用率 12 . 5 %。", true);
        Require(restored == "今天我们发布v1.2.0，请检查CPU占用率12.5%。", "numbers: " + restored);
        Require(CaptionBreaker.Restore("开会", "开会。", false) == "开会", "premature final");
        Require(CaptionBreaker.Restore("开会", "开庭。", true) == "开会", "model changed source");
        const string plain = "报告已经整理完毕我们明天继续讨论";
        var clock = plain.Select((_,i) => i*.2f + (i >= 8 ? .8f : 0)).ToArray();
        var tokens = plain.Select(c=>c.ToString()).ToArray();
        var quiet = new float[5 * Engine.Rate];
        Array.Fill(quiet, .15f);
        var slow = CaptionBreaker.Split(plain, 10, 15, tokens, clock, quiet);
        Require(slow.Count == 1, "slow speech");
        Array.Clear(quiet, (int)(1.6*Engine.Rate), (int)(.68*Engine.Rate));
        var paused = CaptionBreaker.Split(plain, 10, 15, tokens, clock, quiet);
        Require(paused.Count == 2 && paused[0].Text == "报告已经整理完毕" &&
                paused[0].End == paused[1].Start && paused[1].Start is > 11.6 and < 12.41, "pause clock");
        const string longLine = "我们已经完成本次产品全部功能的测试然后我们一起确认下周的具体发布日期";
        var parts = CaptionBreaker.Split(longLine, 0, 9);
        Require(parts.Count == 2 && parts[1].Text.StartsWith("然后") &&
                string.Concat(parts.Select(x=>x.Text)) == longLine, "long unpunctuated input");
        var config = new OfflinePunctuationConfig();
        config.Model.CtTransformer = Path.Combine(models, "punct.int8.onnx");
        using var model = new OfflinePunctuation(config);
        const string sample = "我们先确认一下时间明天下午三点开会大家都能参加吗好的那我们接着看下一个问题";
        var punctuated = CaptionBreaker.Restore(sample, model.AddPunct(sample), true);
        var lines = CaptionBreaker.Split(punctuated,0,10);
        Require(lines.Count >= 2 && lines.Any(x => x.Text.EndsWith("吗？")), "automatic question: " + punctuated);
        Console.WriteLine("Sentence tests passed: " + string.Join(" / ", lines.Select(x=>x.Text)));
    }
}
