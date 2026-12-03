using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;

public sealed class ChampionPortraits
{
    private const int Side = 16;
    private readonly Dictionary<string, List<float[]>> portraits = new Dictionary<string, List<float[]>>();

    public static byte[] Samples(Bitmap image, Rectangle area, double fraction)
    {
        int size = Math.Max(1, (int)Math.Round(Math.Min(area.Width, area.Height) * fraction));
        var source = new Rectangle(area.X + (area.Width - size) / 2, area.Y + (area.Height - size) / 2, size, size);
        var pixels = new byte[Side * Side * 3];
        using (var resized = new Bitmap(Side, Side))
        {
            using (var graphics = Graphics.FromImage(resized))
            {
                graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                graphics.DrawImage(image, new Rectangle(0, 0, Side, Side), source, GraphicsUnit.Pixel);
            }
            for (int y = 0; y < Side; y++)
            for (int x = 0; x < Side; x++)
            {
                Color pixel = resized.GetPixel(x, y);
                int offset = (y * Side + x) * 3;
                pixels[offset] = pixel.R;
                pixels[offset + 1] = pixel.G;
                pixels[offset + 2] = pixel.B;
            }
        }
        return pixels;
    }

    private static float[] Normalize(byte[] samples)
    {
        if (samples.Length != Side * Side * 3) return null;
        var means = new double[3];
        for (int i = 0; i < samples.Length; i++) means[i % 3] += samples[i];
        for (int channel = 0; channel < 3; channel++) means[channel] /= Side * Side;
        var feature = new float[samples.Length];
        double squareSum = 0;
        for (int i = 0; i < samples.Length; i++)
        {
            float delta = (float)(samples[i] - means[i % 3]);
            feature[i] = delta;
            squareSum += delta * delta;
        }
        if (squareSum < samples.Length * 110) return null;
        float norm = (float)Math.Sqrt(squareSum);
        for (int i = 0; i < feature.Length; i++) feature[i] /= norm;
        return feature;
    }

    public void Add(string id, string samples)
    {
        var feature = Normalize(Convert.FromBase64String(samples));
        if (feature == null) return;
        List<float[]> templates;
        if (!portraits.TryGetValue(id, out templates))
        {
            templates = new List<float[]>();
            portraits.Add(id, templates);
        }
        templates.Add(feature);
    }

    public string Identify(Bitmap image, Rectangle area)
    {
        var inside = Normalize(Samples(image, area, .80));
        var wider = Normalize(Samples(image, area, .92));
        if (inside == null || wider == null) return null;
        string centered = BestMatch(new[] { inside, wider }, .74f, .075f);
        if (centered != null) return centered;

        // The client's icon can be off-center within a slot after scaling.
        int shift = Math.Max(1, (int)Math.Round(area.Width * .055));
        var shifted = new List<float[]>();
        for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++)
        {
            if (x == 0 && y == 0) continue;
            var sample = area;
            sample.Offset(x * shift, y * shift);
            var vector = Normalize(Samples(image, sample, .80));
            if (vector != null) shifted.Add(vector);
        }
        return BestMatch(shifted, .78f, .085f);
    }

    private string BestMatch(IList<float[]> observations, float minimum, float margin)
    {
        string candidate = null;
        float best = -1, runnerUp = -1;
        foreach (var item in portraits)
        {
            float score = -1;
            foreach (var feature in item.Value)
            {
                foreach (var observation in observations)
                {
                    float dot = 0;
                    for (int i = 0; i < feature.Length; i++) dot += observation[i] * feature[i];
                    score = Math.Max(score, dot);
                }
            }
            if (score > best)
            {
                runnerUp = best;
                best = score;
                candidate = item.Key;
            }
            else runnerUp = Math.Max(runnerUp, score);
        }
        return best >= minimum && best - runnerUp >= margin ? candidate : null;
    }

    public static ulong Signature(Bitmap frame, Rectangle area)
    {
        unchecked
        {
            ulong hash = 14695981039346656037UL;
            for (int y = area.Top; y < area.Bottom; y += 2)
            for (int x = area.Left; x < area.Right; x += 3)
            {
                Color color = frame.GetPixel(x, y);
                uint sample = (uint)((color.R >> 5) << 6 | (color.G >> 5) << 3 | (color.B >> 5));
                hash = (hash ^ sample) * 1099511628211UL;
            }
            return hash;
        }
    }

    public static double GoldText(Bitmap frame, Rectangle area)
    {
        int gold = 0, pixels = 0;
        for (int y = area.Top; y < area.Bottom; y += 2)
        for (int x = area.Left; x < area.Right; x += 2)
        {
            Color color = frame.GetPixel(x, y);
            if (color.R >= 188 && color.G >= 138 && color.B < 125 && color.R - color.B > 95) gold++;
            pixels++;
        }
        return pixels == 0 ? 0 : (double)gold / pixels;
    }
}
