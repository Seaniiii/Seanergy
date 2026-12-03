using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;

public sealed class AugmentIconMatcher
{
    private const int Grid = 20;
    private readonly Dictionary<string, double[]> patterns = new Dictionary<string, double[]>();

    public void Add(string key, string encoded)
    {
        byte[] bytes = Convert.FromBase64String(encoded);
        if (bytes.Length != Grid * Grid) throw new ArgumentException("Invalid icon pattern size.");
        double[] pixels = Array.ConvertAll(bytes, value => (double)value);
        if (Normalize(pixels)) patterns[key] = pixels;
    }

    public static string ReadRarity(Bitmap frame, int center, int top, int height)
    {
        int gold = 0, prismatic = 0, silver = 0;
        int width = (int)Math.Round(height * .06);
        int step = Math.Max(1, (int)Math.Round(height / 110.0));
        int bottom = Math.Min(frame.Height, top + (int)Math.Round(height * .09));
        for (int y = Math.Max(0, top); y < bottom; y++)
        {
            for (int x = Math.Max(0, center - width); x < Math.Min(frame.Width, center + width); x += step)
            {
                Color pixel = frame.GetPixel(x, y);
                int r = pixel.R, g = pixel.G, b = pixel.B;
                if (r >= 142 && r - b >= 24 && g - b >= 11)
                    gold++;
                else if (r >= 140 && b >= 145 && r - g >= 11 && b - g >= 14)
                    prismatic++;
                else if (Math.Min(r, Math.Min(g, b)) >= 174 && Math.Max(r, Math.Max(g, b)) < 252 &&
                    Math.Max(r, Math.Max(g, b)) - Math.Min(r, Math.Min(g, b)) <= 21)
                    silver++;
            }
        }
        if (gold >= 14 && gold >= prismatic * 1.5 && gold >= silver * .7) return "gold";
        if (prismatic >= 13 && prismatic >= gold * 1.5) return "prismatic";
        if (silver >= 24 && gold < 12 && prismatic < 12) return "silver";
        return "";
    }

    public string[] Match(Bitmap frame, int centerX, int centerY, int height, string[] allowedKeys)
    {
        var keys = allowedKeys.Where(patterns.ContainsKey).Distinct().ToArray();
        if (keys.Length == 0) return new string[0];
        var scores = new double[keys.Length];
        using (var small = new Bitmap(Grid, Grid))
        using (var graphics = Graphics.FromImage(small))
        {
            graphics.InterpolationMode = InterpolationMode.Bilinear;
            var pixels = new double[Grid * Grid];
            int step = Math.Max(1, (int)Math.Round(height * .007));
            foreach (double scale in new[] { .129, .139, .149 })
            {
                int size = (int)Math.Round(height * scale);
                for (int dy = -step; dy <= step; dy += step)
                {
                    for (int dx = -step; dx <= step; dx += step)
                    {
                        var region = new Rectangle(centerX + dx - size / 2, centerY + dy - size / 2, size, size);
                        if (!new Rectangle(Point.Empty, frame.Size).Contains(region)) continue;
                        graphics.DrawImage(frame, new Rectangle(0, 0, Grid, Grid), region, GraphicsUnit.Pixel);
                        for (int y = 0; y < Grid; y++)
                            for (int x = 0; x < Grid; x++)
                            {
                                Color color = small.GetPixel(x, y);
                                pixels[y * Grid + x] = (color.R + 2 * color.G + color.B) / 4.0;
                            }
                        if (!Normalize(pixels)) continue;
                        for (int i = 0; i < keys.Length; i++)
                        {
                            double[] pattern = patterns[keys[i]];
                            double correlation = 0;
                            for (int j = 0; j < pixels.Length; j++) correlation += pixels[j] * pattern[j];
                            if (correlation > scores[i]) scores[i] = correlation;
                        }
                    }
                }
            }
        }
        double best = scores.Max();
        if (best < .84) return new string[0];
        return keys.Where((key, i) => scores[i] >= Math.Max(.78, best - .065)).ToArray();
    }

    private static bool Normalize(double[] samples)
    {
        if (samples.Max() - samples.Min() < 40) return false;
        double mean = samples.Average();
        double variance = 0;
        for (int i = 0; i < samples.Length; i++)
        {
            samples[i] -= mean;
            variance += samples[i] * samples[i];
        }
        double magnitude = Math.Sqrt(variance);
        if (magnitude <= 0) return false;
        for (int i = 0; i < samples.Length; i++) samples[i] /= magnitude;
        return true;
    }
}
