using System.Text;
namespace TingMo;

public sealed class Transcript : IDisposable
{
    private readonly StreamWriter writer;
    private readonly double offset;
    private readonly bool srt;
    private int number;
    public string PathName { get; }
    public Transcript(string folder, bool srt, double offset)
    {
        this.offset = offset;
        this.srt = srt;
        Directory.CreateDirectory(folder);
        var name = $"听墨 {DateTime.Now:yyyy-MM-dd HH.mm.ss}";
        for (int i = 1; ; i++) {
            var suffix = (i == 1 ? "" : $" ({i})") + (srt ? ".srt" : ".txt");
            PathName = Path.Combine(folder, name + suffix);
            try {
                var stream = new FileStream(PathName, FileMode.CreateNew, FileAccess.Write, FileShare.Read);
                writer = new StreamWriter(stream, new UTF8Encoding(true)) { AutoFlush = true };
                break;
            } catch (IOException) when (File.Exists(PathName) && i < 1000) { }
        }
    }

    public static string Time(double seconds, bool precise = false)
    {
        long ms = (long)Math.Round(1000 * Math.Max(0, seconds));
        return $"{ms/3600000:00}:{ms/60000%60:00}:{ms/1000%60:00}" + (precise ? $",{ms%1000:000}" : "");
    }

    public void Append(Caption c)
    {
        var start = Math.Max(0, c.Start - offset);
        var end = Math.Max(start + 0.001, c.End - offset);
        if (srt) writer.WriteLine($"{++number}\r\n{Time(start,true)} --> {Time(end,true)}\r\n{c.Text}\r\n");
        else writer.WriteLine($"[{Time(start)}] {c.Text}");
    }
    public void Dispose() => writer.Dispose();
}
