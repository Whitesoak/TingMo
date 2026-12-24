using NAudio.Wave;
using TingMo;

public static class SelfTest
{
    public static void Check(string models, string file)
    {
        using var wave = new WaveFileReader(file);
        var src = wave.ToSampleProvider();
        var input = new float[1600];
        var processed = new List<float>();
        // Replicate a shared-mode 48 kHz stereo playback device from a fixture.
        var resampler = new Resampler(WaveFormat.CreateIeeeFloatWaveFormat(48000, 2));
        int n;
        while ((n = src.Read(input, 0, input.Length)) > 0) {
            var stereo = new float[n * 6];
            for (int i = 0; i < stereo.Length; i++) stereo[i] = input[i / 6];
            var bytes = new byte[stereo.Length * 4];
            Buffer.BlockCopy(stereo, 0, bytes, 0, bytes.Length);
            processed.AddRange(resampler.Convert(bytes));
        }
        if (Math.Abs(processed.Count - wave.SampleCount) > 16)
            throw new Exception("Sample-rate conversion drift");
        var results = new List<Caption>();
        using var engine = new Engine(models, "zh", "", results.Add, null);
        var samples = processed.ToArray();
        for (int i = 0; i < 2; i++) {
            engine.Feed(samples, false);
            engine.Boundary(30.0 * (i + 1));
            if (results.Count == 0 || results[0].Start < i*30 || results[^1].End > i*30+wave.TotalTime.TotalSeconds+0.5)
                throw new Exception("Recording interval mismatch: " + string.Join(", ",results));
            results.Clear();
        }
        string temp = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString());
        try {
            using var file1 = new Transcript(temp, true, 4);
            using var file2 = new Transcript(temp, true, 4);
            file1.Append(new Caption(4.25, 5, "你好"));
            // A reader must allow the existing writer to continue on Windows.
            using var tail = new StreamReader(new FileStream(file1.PathName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite));
            if (file1.PathName == file2.PathName || !tail.ReadToEnd().Contains("00:00:00,250 --> 00:00:01,000"))
                throw new Exception("SRT export failed");
        } finally { Directory.Delete(temp, true); }
        Console.WriteLine("48 kHz stereo, recording boundaries, duplicate names and SRT verified.");
    }
}
