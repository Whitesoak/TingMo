using NAudio.Wave;
using TingMo;

var directory = Path.GetFullPath(args[0]);
var files = Directory.GetFiles(args[1], "*.wav").OrderBy(x => x);
SentenceTests.Check(directory);
SelfTest.Check(directory, files.First());
string result = "";
int previewCount = 0;
using var engine = new Engine(directory, "zh", "", c => result += c.Text + "\n", s => previewCount++, !args.Contains("--formatted"));
foreach (string path in files) {
    using var wave = new WaveFileReader(path);
    var source = wave.ToSampleProvider();
    if (wave.WaveFormat.Channels != 1 || wave.WaveFormat.SampleRate != 16000)
        throw new InvalidDataException("需要 16 kHz 单声道文件。");
    float[] buf = new float[1600];
    int count;
    result = "";
    while ((count = source.Read(buf, 0, buf.Length)) > 0)
        engine.Feed(buf.AsSpan(0, count));
    engine.Boundary(0);
    File.WriteAllText(Path.ChangeExtension(path, ".win"), result);
}
Console.WriteLine($"预览更新 {previewCount} 次");
