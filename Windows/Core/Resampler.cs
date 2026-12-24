using NAudio.Dsp;
using NAudio.Wave;

namespace TingMo;

// Keep the same resampling filter across WASAPI events. The callback's buffer
// is copied before it is returned to the driver.
public sealed class Resampler
{
    private readonly WdlResampler wdl = new();
    private readonly WaveFormat format;
    private readonly int width;
    private readonly bool floating;

    public Resampler(WaveFormat format)
    {
        this.format = format;
        width = format.BitsPerSample / 8;
        floating = format.Encoding == WaveFormatEncoding.IeeeFloat;
        if ((floating && width != 4) || (!floating && format.Encoding != WaveFormatEncoding.Pcm)
            || width < 2 || width > 4) throw new InvalidOperationException("设备音频格式不受支持，请将默认设备设为常用 PCM 格式。");
        wdl.SetMode(true, 2, false);
        wdl.SetFilterParms();
        wdl.SetFeedMode(true);
        wdl.SetRates(format.SampleRate, Engine.Rate);
    }

    public float[] Convert(byte[] bytes)
    {
        int frames = bytes.Length / format.BlockAlign;
        if (frames == 0) return [];
        wdl.ResamplePrepare(frames, 1, out var input, out int offset);
        int index = 0;
        for (int i = 0; i < frames; i++) {
            double sum = 0;
            for (int c = 0; c < format.Channels; c++, index += width) {
                sum += width switch {
                    2 => BitConverter.ToInt16(bytes, index) / 32768.0,
                    3 => ((bytes[index] << 8) | (bytes[index+1] << 16) | (bytes[index+2] << 24)) / 2147483648.0,
                    _ when floating => BitConverter.ToSingle(bytes, index),
                    _ => BitConverter.ToInt32(bytes, index) / 2147483648.0
                };
            }
            input[offset + i] = (float)(sum / format.Channels);
        }
        var output = new float[(int)Math.Ceiling(frames * (double)Engine.Rate / format.SampleRate) + 64];
        var written = wdl.ResampleOut(output, 0, frames, output.Length, 1);
        Array.Resize(ref output, written);
        return output;
    }
}
