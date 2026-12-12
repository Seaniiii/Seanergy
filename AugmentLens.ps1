param([switch]$SelfTest, [string]$PreviewPath, [string]$FixtureFolder, [string]$StatsFixtureFolder, [string]$StatsPreview)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Runtime.WindowsRuntime

$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime]
$null = [Windows.Globalization.Language, Windows.Foundation, ContentType=WindowsRuntime]
$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType=WindowsRuntime]
$null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType=WindowsRuntime]
$null = [Windows.Media.Ocr.OcrResult, Windows.Foundation, ContentType=WindowsRuntime]
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and $_.GetParameters().Count -eq 1 -and
        $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
} | Select-Object -First 1

Add-Type -ReferencedAssemblies System.dll,System.Drawing.dll,System.Windows.Forms.dll -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

public sealed class AugmentWindow : Form {
    private const string GameTitle = "League of Legends (TM) Client";
    private const uint RootWindow = 2;

    [DllImport("user32.dll")]
    static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr window, out uint processId);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int GetWindowText(IntPtr window, StringBuilder text, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindow(string className, string windowName);
    [DllImport("user32.dll")]
    static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")]
    static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")]
    static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")]
    static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")]
    static extern bool GetClientRect(IntPtr window, out Rectangle rect);
    [DllImport("user32.dll")]
    static extern bool ClientToScreen(IntPtr window, ref Point point);
    [DllImport("user32.dll")]
    static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    public static IntPtr UseDesignCoordinates() { return SetThreadDpiAwarenessContext(new IntPtr(-5)); }
    public static IntPtr UsePhysicalScreenCoordinates() {
        return SetThreadDpiAwarenessContext(new IntPtr(-4));
    }
    public static void RestoreScreenCoordinates(IntPtr previous) {
        if (previous != IntPtr.Zero) SetThreadDpiAwarenessContext(previous);
    }

    public static Bitmap TitleImage(Image frame, Rectangle src, int scale) {
        var crop = new Bitmap(src.Width * scale, src.Height * scale);
        using (var g = Graphics.FromImage(crop)) {
            g.InterpolationMode = InterpolationMode.HighQualityBicubic;
            g.DrawImage(frame, new Rectangle(Point.Empty, crop.Size), src, GraphicsUnit.Pixel);
        }
        return crop;
    }
    public static Rectangle VisibleGameArea(out uint processId) {
        processId = 0;
        var window = FindWindow(null, GameTitle);
        if (window == IntPtr.Zero || IsIconic(window) || !IsWindowVisible(window))
            return Rectangle.Empty;

        IntPtr old = UsePhysicalScreenCoordinates();
        try {
            var area = ScreenClientArea(window);
            if (area.IsEmpty || (window != GetForegroundWindow() && !OfferAreaIsExposed(window, area)))
                return Rectangle.Empty;
            GetWindowThreadProcessId(window, out processId);
            return area;
        } finally {
            RestoreScreenCoordinates(old);
        }
    }

    static bool OfferAreaIsExposed(IntPtr window, Rectangle game) {
        // Screen capture includes windows over the game. Check where the card borders and titles appear.
        var offer = Rectangle.Union(OfferScreen.BorderBand(game.Size),
            OfferScreen.ModernLayout(game.Size, 4, false).TitleBand(game.Size));
        offer.Offset(game.Location);
        for (int row = 0; row <= 2; row++) {
            int y = offer.Top + (offer.Height - 1) * row / 2;
            for (int column = 0; column <= 8; column++) {
                int x = offer.Left + (offer.Width - 1) * column / 8;
                var hit = WindowFromPoint(new Point(x, y));
                if (hit != window && GetAncestor(hit, RootWindow) != window) return false;
            }
        }
        return true;
    }

    public static Rectangle ForegroundClientArea() {
        IntPtr window = GetForegroundWindow();
        var title = new StringBuilder(256);
        GetWindowText(window, title, title.Capacity);
        if (!String.Equals(title.ToString(), "League of Legends", StringComparison.OrdinalIgnoreCase))
            return Rectangle.Empty;

        IntPtr old = UsePhysicalScreenCoordinates();
        try { return ScreenClientArea(window); }
        finally { RestoreScreenCoordinates(old); }
    }

    static Rectangle ScreenClientArea(IntPtr window) {
        Rectangle rect;
        Point origin = Point.Empty;
        if (!GetClientRect(window, out rect) || !ClientToScreen(window, ref origin) ||
            rect.Width < 640 || rect.Height < 400) return Rectangle.Empty;
        return new Rectangle(origin, rect.Size);
    }

    public static bool GameWindowExists() {
        return FindWindow(null, GameTitle) != IntPtr.Zero;
    }
    public static uint GameWindowProcessId() {
        var window = FindWindow(null, GameTitle);
        if (window == IntPtr.Zero) return 0;
        uint processId;
        GetWindowThreadProcessId(window, out processId);
        return processId;
    }
    public static Bitmap CaptureRegion(Rectangle region) {
        IntPtr old = UsePhysicalScreenCoordinates();
        try {
            var frame = new Bitmap(region.Width, region.Height);
            try {
                using (var g = Graphics.FromImage(frame))
                    g.CopyFromScreen(region.Location, Point.Empty, frame.Size);
                return frame;
            } catch {
                frame.Dispose();
                throw;
            }
        } finally {
            RestoreScreenCoordinates(old);
        }
    }
}

public sealed class OfferLayout {
    public readonly int Count;
    public readonly double Spacing;
    public readonly double Width;

    public OfferLayout(int count, double spacing, double width) {
        Count = count;
        Spacing = spacing;
        Width = width;
    }
    public double Center(Size size, int index) {
        return size.Width / 2.0 + Spacing * (index - (Count - 1) / 2.0);
    }
    public Rectangle Title(Size size, int index) {
        int wide = (int)Math.Round(Width);
        int x = (int)Math.Round(Center(size, index) - wide / 2.0);
        return new Rectangle(x, (int)Math.Round(size.Height * .32), wide, (int)Math.Round(size.Height * .135));
    }
    public Rectangle TitleBand(Size size) {
        return Rectangle.Union(Title(size, 0), Title(size, Count - 1));
    }
}

public static class OfferScreen {
    public static OfferLayout LegacyLayout(Size size) {
        double spacing = Math.Min(size.Height * .34, size.Width * .272);
        return new OfferLayout(3, spacing, spacing * .91);
    }
    public static OfferLayout ModernLayout(Size size, int count, bool compact) {
        // 26.23 keeps the same card dimensions for three or four choices.
        double width = Math.Min(size.Width, size.Height * 16.0 / 9);
        return new OfferLayout(count, width * (compact ? .1855 : .20), width * (compact ? .168 : .174));
    }
    public static Rectangle BorderBand(Size size) {
        Rectangle band = Rectangle.Union(LegacyLayout(size).TitleBand(size), ModernLayout(size, 4, false).TitleBand(size));
        return Rectangle.FromLTRB(band.Left, (int)(size.Height * .14), band.Right, (int)Math.Ceiling(size.Height * .252));
    }
    static int Brightness(Bitmap image, int x, int y) {
        Color color = image.GetPixel(x, y);
        return Math.Min(color.R, Math.Min(color.G, color.B));
    }
    static int Luminance(Color color) {
        return (color.R + 2 * color.G + color.B) / 4;
    }
    public static OfferLayout Detect(Bitmap image, Size size, Point offset, OfferLayout current) {
        if (current != null && HasBorders(image, size, offset, current, false, 3)) return current;
        OfferLayout legacy = LegacyLayout(size);
        if (HasBorders(image, size, offset, legacy, true, 3)) return legacy;
        foreach (OfferLayout layout in new[] { ModernLayout(size, 4, false), ModernLayout(size, 3, false), ModernLayout(size, 4, true) }) {
            if (HasBorders(image, size, offset, layout, false, layout.Count)) return layout;
        }
        return null;
    }
    static bool HasBorders(Bitmap image, Size size, Point offset, OfferLayout layout, bool legacy, int required) {
        // Prismatic glow can light up the gaps, but the borders remain brighter.
        double spread = Math.Min(size.Height * .016, layout.Width * .065);
        int inner = Math.Max(1, (int)(size.Height * .031));
        int step = Math.Max(1, (int)(size.Height * .002));
        for (int y = (int)(size.Height * (legacy ? .16 : .14)) - offset.Y;
             y < (int)(size.Height * (legacy ? .217 : .22)) - offset.Y; y += step) {
            int gapLight = 0;
            for (int card = 1; card < layout.Count; card++) {
                int gap = (int)(layout.Center(size, card) - layout.Spacing / 2) - offset.X;
                gapLight = Math.Max(gapLight, Luminance(image.GetPixel(gap, y)));
            }
            if (gapLight > 231) continue;
            int edgeLight = gapLight + (gapLight < 120 ? 16 : 24);
            int cards = 0;
            for (int card = 0; card < layout.Count; card++) {
                double x = layout.Center(size, card) - offset.X;
                int border = 0;
                int borderLight = 0;
                int background = 0;
                for (int i = -5; i <= 5; i++) {
                    int column = (int)(x + i * spread);
                    Color color = image.GetPixel(column, y);
                    bool brightBorder = legacy ? Math.Min(color.R, Math.Min(color.G, color.B)) >= 138 :
                        color.R >= 110 && color.G >= 95 && color.B >= 75;
                    bool prismaticBorder = color.R >= 130 && color.G >= 70 && color.B >= 170 && color.B - color.G >= 25;
                    int light = Luminance(color);
                    if ((brightBorder || prismaticBorder) && light >= edgeLight) {
                        border++;
                        borderLight += light;
                    }
                    if (border + 5 - i < 8) break;
                }
                if (border >= 8) {
                    // Bonus stickers can light up the card below its top border.
                    int interiorLight = Math.Min(155, borderLight / border - 58);
                    for (int i = -5; i <= 5; i++) {
                        int column = (int)(x + i * spread);
                        Color color = image.GetPixel(column, y + inner);
                        if (Math.Min(color.R, Math.Min(color.G, color.B)) < 85 || Luminance(color) <= interiorLight) background++;
                        if (background + 5 - i < 8) break;
                    }
                }
                if (border >= 8 && background >= 8) cards++;
                if (cards == required) return true;
                if (cards + layout.Count - card - 1 < required) break;
            }
        }
        return false;
    }
    public static ulong TitleSignature(Bitmap image, Rectangle title, Point offset) {
        unchecked {
            ulong hash = 14695981039346656037UL;
            int step = Math.Max(2, title.Height / 48);
            title.Offset(-offset.X, -offset.Y);
            int inset = title.Width / 10;
            for (int y = title.Top + title.Height / 7; y < title.Bottom; y += step)
                for (int x = title.Left + inset; x < title.Right - inset; x += step)
                    hash = (hash ^ (Brightness(image, x, y) > 145 ? 1UL : 0UL)) * 1099511628211UL;
            return hash;
        }
    }
}

public sealed class OfferIndicator : Form {
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get {
            CreateParams p = base.CreateParams;
            p.ExStyle |= 0x08000000 | 0x00000080 | 0x00000020;
            return p;
        }
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x0084) { m.Result = new IntPtr(-1); return; }
        base.WndProc(ref m);
    }
}
'@

function Wait-OcrOperation($Operation, [type]$ResultType) {
    $task = $asTask.MakeGenericMethod($ResultType).Invoke($null, @($Operation))
    return $task.GetAwaiter().GetResult()
}

function Read-CardText([Drawing.Image]$Image, [switch]$Words) {
    $stream = New-Object IO.MemoryStream
    try {
        $Image.Save($stream, [Drawing.Imaging.ImageFormat]::Bmp)
        $stream.Position = 0
        $random = [System.IO.WindowsRuntimeStreamExtensions]::AsRandomAccessStream($stream)
        try {
            $decoder = Wait-OcrOperation ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($random)) ([Windows.Graphics.Imaging.BitmapDecoder])
            $bitmap = Wait-OcrOperation ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
            try {
                $result = Wait-OcrOperation ($script:ocr.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
                foreach ($line in $result.Lines) {
                    if (!$Words) { $line.Text; continue }
                    foreach ($word in $line.Words) {
                        [pscustomobject]@{ Text=$word.Text; Box=$word.BoundingRect }
                    }
                }
            } finally { $bitmap.Dispose() }
        } finally { $random.Dispose() }
    } finally { $stream.Dispose() }
}

function Normalize-Name([string]$Text) {
    return [regex]::Replace($Text.Normalize([Text.NormalizationForm]::FormKC).ToLowerInvariant(), '[^\p{L}\p{N}]', '')
}

function Normalize-CardName([string]$Text) {
    Normalize-Name ($Text -replace '^\s*퀘스트(?:\s*[:：]\s*|\s+)','')
}

$script:activeChampion = $null
$script:kitAugmentNames = @{}

function Read-Catalog([string]$Path) {
    $doc = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($doc.schemaVersion -ne 1 -or $doc.licenseUrl -ne 'https://creativecommons.org/licenses/by/4.0/' -or
        $doc.attribution -ne 'Data: arammayhem.com' -or $doc.meta.patch -notmatch '^\d{2}\.\d+$') {
        throw '앱에 포함된 전체 증강 통계 파일을 읽을 수 없습니다.'
    }
    $byName = @{}
    foreach ($row in $doc.rows) {
        if ($row.retiredPatch -or !$row.name.'ko-KR' -or $row.rarity -notin @('silver','gold','prismatic')) { continue }
        $id = Normalize-CardName $row.name.'ko-KR'
        if (!$id -or $byName.ContainsKey($id)) { continue }
        $byName[$id] = $row
    }
    if ($byName.Count -lt 30) { throw '증강 데이터가 비어 있거나 손상되었습니다.' }
    return @{ Info=$doc.meta; Entries=$byName }
}

function Get-CardNameForKey([string]$Key) {
    if ($script:kitAugmentNames.ContainsKey($Key)) {
        $record = $script:kitAugmentNames[$Key]
        if ($record) { return $record.name }
        return ''
    }
    if ($script:catalog.Entries.ContainsKey($Key)) { return $script:catalog.Entries[$Key].name.'ko-KR' }
    if ($script:activeChampion -and $script:activeChampion.Entries[$Key]) {
        return $script:activeChampion.Entries[$Key].Name
    }
    return ''
}

function Find-CardName([string[]]$Lines) {
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $candidates = @()
        if ($i + 1 -lt $Lines.Count) { $candidates += ($Lines[$i] + $Lines[$i+1]) }
        $candidates += $Lines[$i]
        foreach ($candidate in $candidates) {
            $match = Get-CardNameForKey (Normalize-CardName $candidate)
            if ($match) { return $match }
        }
    }
    # Use exact, observed title misreads only after checking the catalog.
    if ($Lines.Count) {
        switch (Normalize-CardName $Lines[0]) {
            '권가' { return Get-CardNameForKey '퀸카' }
            'e러페포h卜' { return Get-CardNameForKey '트럼펫폭발' }
            '너으入어느벼' { return Get-CardNameForKey '넘을수없는벽' }
            '응급처치카트' { return Get-CardNameForKey '응급처치키트' }
            '보서거트리' { return Get-CardNameForKey '보석건틀릿' }
            '呑人' {
                if ($Lines.Count -ge 3 -and (Normalize-CardName $Lines[1]) -eq '曰丁' -and
                    (Normalize-CardName $Lines[2]) -eq '저항') {
                    return Get-CardNameForKey '흡수'
                }
            }
            '피hi국' {
                if ($Lines.Count -ge 2 -and (Normalize-CardName $Lines[1]) -eq '大그') {
                    return Get-CardNameForKey '핏빛코발트'
                }
            }
        }
    }
    return ''
}

function Find-NearCardName([string]$Title, [string[]]$RetryKeys = @()) {
    if ($Title -notmatch '^[가-힣]{4,}$') { return '' }
    $keys = if ($RetryKeys.Count) { $RetryKeys } else {
        @($script:catalog.Entries.Keys) + @($script:kitAugmentNames.Keys) | Sort-Object -Unique
    }
    $match = ''
    foreach ($key in $keys) {
        if ($key.Length -ne $Title.Length) { continue }
        $differences = 0
        for ($i = 0; $i -lt $Title.Length; $i++) {
            if ($key[$i] -ne $Title[$i]) { $differences++ }
            if ($differences -gt 1) { break }
        }
        if ($differences -ne 1) { continue }
        $name = Get-CardNameForKey $key
        if (!$name -or ($match -and $name -ne $match)) { return '' }
        $match = $name
    }
    # Themed card borders can exclude the right title from the visual hints.
    if (!$match -and $RetryKeys.Count) { return Find-NearCardName $Title }
    return $match
}

function Read-CardTitleRegion($Frame, [Drawing.Rectangle]$Source, [int]$Scale) {
    $region = [AugmentWindow]::TitleImage($Frame, $Source, $Scale)
    try { Read-CardText $region } finally { $region.Dispose() }
}

function Find-BlitzAugmentFromDescription([string[]]$Lines) {
    $description = Normalize-Name ($Lines -join '')
    if ($description.Contains('강철주먹효과로강화된기본공격과스킬이') -and
        $description.Contains('대상및주변적에게추가로피해')) {
        return Get-CardNameForKey '꽁'
    }
    return ''
}

function Get-CardNames([Drawing.Image]$Frame, [Drawing.Size]$Canvas = $Frame.Size,
    [Drawing.Point]$Offset = [Drawing.Point]::Empty, [OfferLayout]$Layout = [OfferScreen]::LegacyLayout($Canvas),
    [int[]]$Indices = (0..($Layout.Count - 1)), [switch]$Quick, [string[]]$RetryKeys = @(),
    [switch]$ReadBlitzDescription) {
    if (!$script:ocr) { throw 'Windows에서 한국어 OCR을 사용할 수 없습니다.' }
    if ($Canvas.Width -lt 640 -or $Canvas.Height -lt 400 -or $Canvas.Width -gt 8000 -or $Canvas.Height -gt 4500) {
        throw '640×400 이상, 8000×4500 이하의 전체 게임 화면을 사용해 주세요.'
    }
    $scales = if ($Canvas.Height -le 1440) { @(2, 1, 3, 4) } else { @(1) }
    if ($Quick) { $scales = @($scales[0]) }
    foreach ($index in $Indices) {
        $src = $Layout.Title($Canvas, $index)
        $src.Offset(-$Offset.X, -$Offset.Y)
        $match = ''
        foreach ($scale in $scales) {
            $lines = @(Read-CardTitleRegion $Frame $src $scale)
            if ($SelfTest) { Write-Verbose ($lines -join ' | ') }
            $match = Find-CardName $lines
            if ($match) { break }
        }
        if (!$match -and !$Quick -and ($Canvas.Height -le 1440 -or $RetryKeys.Count)) {
            if ($Canvas.Height -le 1440) {
                # Reduce the side padding and lower card labels before scaling the title again.
                $alternate = $src
                $inset = [int][Math]::Round($alternate.Width * .024)
                $alternate.Inflate(-$inset, 0)
                $alternate.Height -= [int][Math]::Round($Canvas.Height * .01)
                $match = Find-CardName @(Read-CardTitleRegion $Frame $alternate 2)
                if ($match) {
                    $match
                    continue
                }
            }
            $src.Y += [int][Math]::Round($Canvas.Height * .035)
            $src.Height = [int][Math]::Round($Canvas.Height * .08)
            $retryScales = if ($Canvas.Height -le 1440) { @(3,4) } else { @(1,2) }
            $tight = @(foreach ($retryScale in $retryScales) {
                if ([Math]::Max($src.Width,$src.Height) * $retryScale -le [Windows.Media.Ocr.OcrEngine]::MaxImageDimension) {
                    @(Read-CardTitleRegion $Frame $src $retryScale | Select-Object -First 1) -join ''
                }
            })
            $matches = @($tight | ForEach-Object { Find-CardName @($_) } | Where-Object { $_ } | Select-Object -Unique)
            if ($matches.Count -eq 1) { $match = $matches[0] }
            if (!$matches.Count -and $tight.Count -eq 2) {
                $key = Normalize-CardName $tight[0]
                if ($key -and $key -eq (Normalize-CardName $tight[1])) {
                    $match = Find-NearCardName $key $RetryKeys
                }
            }
            if (!$match -and !$matches.Count -and $Canvas.Height -le 1440) {
                # A one-pixel shift at native scale can recover thin strokes above the tags.
                foreach ($view in @(@(.38, .425, 1, 0), @(.38, .425, 1, 1),
                    @(.38, .445, 2, 0), @(.38, .445, 4, 0), @(.37, .445, 2, 0))) {
                    $src.Y = [int][Math]::Round($Canvas.Height * $view[0]) + $view[3] - $Offset.Y
                    $src.Height = [int][Math]::Round($Canvas.Height * ($view[1] - $view[0])) - $view[3]
                    $match = Find-CardName @(Read-CardTitleRegion $Frame $src $view[2])
                    if ($match) { break }
                }
            }
        }
        if (!$match -and !$Quick -and $ReadBlitzDescription) {
            $description = $Layout.Title($Canvas, $index)
            $description.Y = [int][Math]::Round($Canvas.Height * .459)
            $description.Height = [int][Math]::Ceiling($Canvas.Height * .555) - $description.Y
            $description.Inflate(-[int][Math]::Round($description.Width * .045), 0)
            $description.Offset(-$Offset.X, -$Offset.Y)
            if (([Drawing.Rectangle]::new([Drawing.Point]::Empty, $Frame.Size)).Contains($description)) {
                $match = Find-BlitzAugmentFromDescription @(Read-CardTitleRegion $Frame $description 2)
            }
        }
        $match
    }
}

$script:catalog = Read-Catalog (Join-Path $PSScriptRoot 'augments.json')
$ko = [Windows.Globalization.Language]::new('ko-KR')
$script:ocr = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($ko)

if ($SelfTest) {
    $expected = @('전환: 프리즘','무한 반복','탱크 엔진')
    $image = New-Object Drawing.Bitmap(1920, 1080)
    $graphics = [Drawing.Graphics]::FromImage($image)
    $font = New-Object Drawing.Font('Malgun Gothic', 24, [Drawing.FontStyle]::Bold)
    try {
        $graphics.Clear([Drawing.Color]::FromArgb(21, 31, 44))
        if ([OfferScreen]::Detect($image, $image.Size, [Drawing.Point]::Empty, $null)) { throw 'Empty screen detected as an offer.' }
        for ($i = 0; $i -lt $expected.Count; $i++) {
            $graphics.FillRectangle([Drawing.Brushes]::Ivory, (793+($i-1)*367), 194, 334, 14)
            $left = 960 + ($i - 1) * 367 - $graphics.MeasureString($expected[$i], $font).Width / 2
            $graphics.DrawString($expected[$i], $font, [Drawing.Brushes]::White, [float]$left, [float]420)
        }
        # Simulate a sticker lighting up the upper interior of the right card.
        $stickerGlow = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(132,140,102))
        try { $graphics.FillRectangle($stickerGlow, 1160, 208, 334, 48) } finally { $stickerGlow.Dispose() }
        $border = [OfferScreen]::BorderBand($image.Size)
        $borderImage = $image.Clone($border, $image.PixelFormat)
        try {
            $layout = [OfferScreen]::Detect($borderImage, $image.Size, $border.Location, $null)
            if (!$layout -or $layout.Count -ne 3) { throw 'Three-card border detection failed.' }
        } finally { $borderImage.Dispose() }
        $band = $layout.TitleBand($image.Size)
        $bandImage = $image.Clone($band, $image.PixelFormat)
        try {
            $actual = @(Get-CardNames $bandImage $image.Size $band.Location $layout)
            $leftTitle = $layout.Title($image.Size, 0)
            $middleTitle = $layout.Title($image.Size, 1)
            $leftSignature = [OfferScreen]::TitleSignature($bandImage, $leftTitle, $band.Location)
            $signature = [OfferScreen]::TitleSignature($bandImage, $middleTitle, $band.Location)
        } finally { $bandImage.Dispose() }
        if (($actual -join '|') -cne ($expected -join '|')) { throw ('OCR mismatch: ' + ($actual -join ' | ')) }
        $graphics.FillRectangle([Drawing.Brushes]::Black, 850, 415, 220, 50)
        if ([OfferScreen]::TitleSignature($image, $middleTitle, [Drawing.Point]::Empty) -eq $signature -or
            [OfferScreen]::TitleSignature($image, $leftTitle, [Drawing.Point]::Empty) -ne $leftSignature) {
            throw 'A reroll did not invalidate only the changed card.'
        }
        $graphics.Clear([Drawing.Color]::FromArgb(21, 31, 44))
        $empty = @(Get-CardNames $image)
        if ($empty.Count -ne 3 -or @($empty | Where-Object { $_ }).Count) { throw 'Blank image produced a card match.' }
        $fourNames = $expected + '유레카'
        foreach ($compact in $false,$true) {
            $graphics.Clear([Drawing.Color]::FromArgb(21, 31, 44))
            $four = [OfferScreen]::ModernLayout($image.Size, 4, $compact)
            for ($i = 0; $i -lt $four.Count; $i++) {
                $card = $four.Title($image.Size, $i)
                $graphics.FillRectangle([Drawing.Brushes]::Ivory, $card.Left + 12, 194, $card.Width - 24, 14)
                $left = $four.Center($image.Size, $i) - $graphics.MeasureString($fourNames[$i], $font).Width / 2
                $graphics.DrawString($fourNames[$i], $font, [Drawing.Brushes]::White, [float]$left, [float]420)
            }
            $detected = [OfferScreen]::Detect($image, $image.Size, [Drawing.Point]::Empty, $null)
            if (!$detected -or $detected.Count -ne 4) { throw 'Four-card border detection failed.' }
            $titleBand = $detected.TitleBand($image.Size)
            $cardFrame = $image.Clone($titleBand, $image.PixelFormat)
            try { $fourActual = @(Get-CardNames $cardFrame $image.Size $titleBand.Location $detected) }
            finally { $cardFrame.Dispose() }
            if (($fourActual -join '|') -cne ($fourNames -join '|')) { throw ('Four-card OCR mismatch: ' + ($fourActual -join ' | ')) }
        }
        Write-Output ('OCR OK: ' + ($fourActual -join ' | '))
        Write-Output ('Catalog: {0} entries, patch {1}' -f $script:catalog.Entries.Count, $script:catalog.Info.patch)
        if ($FixtureFolder) {
            foreach ($file in (Get-ChildItem -LiteralPath $FixtureFolder -Filter 'augments_*.bmp' -File)) {
                $fixture = [Drawing.Bitmap]::new($file.FullName)
                try {
                    $region = [OfferScreen]::BorderBand($fixture.Size)
                    $sample = $fixture.Clone($region, $fixture.PixelFormat)
                    try {
                        $detected = [OfferScreen]::Detect($sample, $fixture.Size, $region.Location, $null)
                        if (!$detected -or $detected.Count -ne 3) {
                            throw ('Offer not detected: ' + $file.Name)
                        }
                        Write-Output ('Offer detected: ' + $file.Name)
                    } finally { $sample.Dispose() }
                } finally { $fixture.Dispose() }
            }
        }
        if (!$PreviewPath -and !$StatsFixtureFolder) { return }
    } finally { $graphics.Dispose(); $font.Dispose(); $image.Dispose() }
}

Add-Type -Path (Join-Path $PSScriptRoot 'SeanergyControls.cs') -ReferencedAssemblies System.dll,System.Drawing.dll,System.Windows.Forms.dll

function Color([string]$Hex) { [Drawing.ColorTranslator]::FromHtml($Hex) }
function New-Label([string]$Text, [int]$X, [int]$Y, [int]$W, [int]$H, [int]$Size, [string]$Tint, [switch]$Bold) {
    $label = New-Object Windows.Forms.Label
    $label.Text = $Text
    $label.SetBounds($X,$Y,$W,$H)
    $label.ForeColor = Color $Tint
    $style = if ($Bold) { [Drawing.FontStyle]::Bold } else { [Drawing.FontStyle]::Regular }
    $label.Font = New-Object Drawing.Font('Malgun Gothic', $Size, $style)
    return $label
}

function New-Button([string]$Text, [int]$X, [int]$W, [bool]$Primary) {
    $button = New-Object SeanergyButton
    $button.SetBounds($X,162,$W,36)
    $button.Text = $Text
    $button.Cursor = [Windows.Forms.Cursors]::Hand
    $button.FlatStyle = 'Flat'
    $button.FlatAppearance.BorderSize = 0
    $button.FlatAppearance.MouseOverBackColor = if ($Primary) { Color '#A1EBD4' } else { Color '#344653' }
    if ($Primary) { $button.BackColor = Color '#88E3C4'; $button.ForeColor = Color '#102422' }
    else { $button.BackColor = Color '#1B2B39'; $button.ForeColor = Color '#E7F2F6' }
    return $button
}

. (Join-Path $PSScriptRoot 'ChampionStats.ps1')
. (Join-Path $PSScriptRoot 'ChampionSelect.ps1')
. (Join-Path $PSScriptRoot 'AramKitUpdates.ps1')
. (Join-Path $PSScriptRoot 'AugmentVisualHints.ps1')

[Windows.Forms.Application]::EnableVisualStyles()
$form = New-Object AugmentWindow
$form.Text = 'Seanergy'
$form.Font = New-Object Drawing.Font('Malgun Gothic', 10)
# WinForms uses 96-DPI design units for the main window; the physical overlay has its own DPI context.
function Get-DesignWorkingArea($Window) {
    $context = [AugmentWindow]::UseDesignCoordinates()
    try {
        if ($Window) { return [Windows.Forms.Screen]::FromControl($Window).WorkingArea }
        return [Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
    } finally { [AugmentWindow]::RestoreScreenCoordinates($context) }
}
$initialDpiContext = [AugmentWindow]::UseDesignCoordinates()
$desktop = Get-DesignWorkingArea
$uiWidth = [Math]::Min(960,[Math]::Max(620,$desktop.Width - 20))
$form.AutoScaleMode = 'None'
$form.ClientSize = [Drawing.Size]::new([Math]::Min($uiWidth,$desktop.Width - 20),[Math]::Min(396,$desktop.Height - 42))
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.BackColor = Color '#101923'
$form.ForeColor = Color '#F2F7FA'
# Fix the window's DPI context before constructing child controls.
$null = $form.Handle
[AugmentWindow]::RestoreScreenCoordinates($initialDpiContext)
$homePanel = [Windows.Forms.Panel]::new()
$homePanel.Dock = 'Fill'
$homePanel.AutoScroll = $true
$form.Controls.Add($homePanel)
$brandImage = $null
$iconPath = Join-Path $PSScriptRoot 'Seanergy.ico'
if ([IO.File]::Exists($iconPath)) {
    $form.Icon = [Drawing.Icon]::new($iconPath,64,64)
    $markPath = Join-Path $PSScriptRoot 'Seanergy-mark.png'
    $brandImage = if ([IO.File]::Exists($markPath)) { [Drawing.Image]::FromFile($markPath) } else { $form.Icon.ToBitmap() }
    $brandMark = [Windows.Forms.PictureBox]::new()
    $brandMark.SetBounds(23,8,42,42)
    $brandMark.SizeMode = 'Zoom'
    $brandMark.Image = $brandImage
    $homePanel.Controls.Add($brandMark)
}
$homePanel.Controls.Add((New-Label 'Seanergy' 73 11 130 41 18 '#F4F7F7' -Bold))
$phaseLine = [Windows.Forms.Panel]::new()
$phaseLine.SetBounds(0,57,$uiWidth,1)
$phaseLine.BackColor = Color '#364955'
$homePanel.Controls.Add($phaseLine)
$stages = [ordered]@{
    '대기' = New-Label '대기' 199 17 40 28 10 '#C3D0D7'
    '챔피언 선택' = New-Label '챔피언 선택' 254 17 85 28 10 '#C3D0D7'
    '인게임' = New-Label '인게임' 352 17 56 28 10 '#C3D0D7'
}
foreach ($stage in $stages.Values) {
    $stage.TextAlign = 'MiddleCenter'
    $homePanel.Controls.Add($stage)
}
foreach ($x in 240,340) { $homePanel.Controls.Add((New-Label '›' $x 20 13 22 10 '#93A9B6')) }
$phaseMarker = [Windows.Forms.Panel]::new()
$phaseMarker.BackColor = Color '#88E3C4'
$homePanel.Controls.Add($phaseMarker)
function Set-StageIndicator([string]$Name) {
    $stage = $stages[$Name]
    if ($phaseMarker.Left -eq $stage.Left -and $phaseMarker.Width -eq $stage.Width) { return }
    foreach ($item in $stages.Values) {
        $item.ForeColor = if ($item -eq $stage) { Color '#F4F7F7' } else { Color '#A5B8C3' }
    }
    $phaseMarker.SetBounds($stage.Left,54,$stage.Width,3)
    $stage.AccessibleDescription = '현재 경기 단계'
    foreach ($item in $stages.Values) { if ($item -ne $stage) { $item.AccessibleDescription = '' } }
}
Set-StageIndicator '대기'
$nicknamePending = '롤 로그인 대기 중'
$idLeft = [Math]::Max(415,$uiWidth-405)
$nicknameLabel = New-Label $nicknamePending $idLeft 15 ($uiWidth-190-$idLeft) 34 11 '#C3D0D7'
$nicknameLabel.TextAlign = 'MiddleRight'
$nicknameLabel.AutoEllipsis = $true
$nicknameLabel.UseMnemonic = $false
$homePanel.Controls.Add($nicknameLabel)
$copyIdButton = New-Button '⧉' 0 36 $false
$copyIdButton.Font = New-Object Drawing.Font('Segoe UI Symbol', 14)
$copyIdButton.Size = [Drawing.Size]::new(36, 32)
$copyIdButton.AccessibleName = '라이엇 ID 복사'
$copyIdButton.SetBounds(($uiWidth-181),14,35,32)
$copyIdButton.Visible = $false
$homePanel.Controls.Add($copyIdButton)
$copyIdTip = [Windows.Forms.ToolTip]::new()
$copyIdTip.SetToolTip($copyIdButton, '라이엇 ID 복사')
$statsGroup = [Windows.Forms.Panel]::new()
$statsGroup.BackColor = Color '#1B2A36'
$monitorStatus = New-Label '자동 감지 준비 중' 16 50 650 26 10 '#88E3C4' -Bold
$statsGroup.Controls.Add($monitorStatus)
$autoAcceptOption = [Windows.Forms.CheckBox]::new()
$autoAcceptOption.Text = '매칭 자동 수락'
$autoAcceptOption.Checked = $true
$autoAcceptOption.SetBounds(26,234,230,28)
$autoAcceptOption.FlatStyle = [Windows.Forms.FlatStyle]::Flat
$autoAcceptOption.Cursor = [Windows.Forms.Cursors]::Hand
$matchLabel = New-Label '' 299 227 143 44 10 '#F2F7FA' -Bold
$matchLabel.TextAlign = [Drawing.ContentAlignment]::MiddleRight
$acceptMatchButton = New-Button '수락' 453 176 $true
$acceptMatchButton.Top = 226
$acceptMatchButton.Height = 46
$acceptMatchButton.Font = New-Object Drawing.Font('Malgun Gothic', 14, [Drawing.FontStyle]::Bold)
$declineMatchButton = New-Button '거절' 642 65 $false
$declineMatchButton.Top = 234
$declineMatchButton.Height = 30
$startMatchButton = New-Button '매칭 시작' 453 254 $true
$startMatchButton.Top = 226
$startMatchButton.Height = 46
$startMatchButton.Font = $acceptMatchButton.Font
$stopMatchButton = New-Button '매칭 중지' 453 254 $false
$stopMatchButton.Top = 226
$stopMatchButton.Height = 46
$stopMatchButton.Font = $acceptMatchButton.Font
$launchLeagueButton = New-Button '롤 켜기' 453 254 $true
$launchLeagueButton.Top = 226
$launchLeagueButton.Height = 46
$launchLeagueButton.Font = $acceptMatchButton.Font
foreach ($button in @($acceptMatchButton,$declineMatchButton,$startMatchButton,$stopMatchButton,$launchLeagueButton)) {
    $button.Visible = $false
    $button.Enabled = $false
}
$statsGroup.Controls.Add((New-Label '챔피언 통계' 16 13 100 25 10 '#F4F7F7' -Bold))
$championInput = [Windows.Forms.TextBox]::new()
$championInput.SetBounds(118,10,195,29)
$championInput.BackColor = Color '#172634'
$championInput.ForeColor = Color '#F2F7FA'
$championInput.AccessibleName = '챔피언 이름'
$statsButton = New-Button '통계 열기' 325 112 $true
$statsButton.Top = 6
$statsGroup.Controls.AddRange([Windows.Forms.Control[]]@($championInput,$statsButton))
$statsGroup.Controls.Add((New-Label '입력 후 Enter' 452 13 210 24 9 '#AEBDC8'))
$toolsPanel = [Windows.Forms.Panel]::new()
$toolsPanel.SetBounds(0,60,$uiWidth,335)
$toolsPanel.BackColor = $form.BackColor
$homePanel.Controls.Add($toolsPanel)
$toolsPanel.Controls.Add((New-Label '무작위 총력전  /  아수라장' 32 8 400 24 10 '#C3D0D7'))
$lobbyTitle = New-Label '경기 대기' 30 34 400 46 24 '#F4F7F7' -Bold
$toolsPanel.Controls.Add($lobbyTitle)
$toolsPanel.Controls.Add($statsGroup)
$statsGroup.SetBounds(32,94,($uiWidth-64),143)
foreach ($control in @($autoAcceptOption,$matchLabel,$startMatchButton,$stopMatchButton,$launchLeagueButton,$acceptMatchButton,$declineMatchButton)) {
    $toolsPanel.Controls.Add($control)
    $control.Top += 32
    if ($control -ne $autoAcceptOption) { $control.Left += $uiWidth-740 }
}
$partyAutoStartLabel = New-Label '매칭 자동 시작 · 나 포함' 26 298 160 28 10 '#C3D0D7'
$partyAutoStartButtons = @(
    (New-Button '끔' 190 44 $false)
    (New-Button '1명' 240 44 $false)
    (New-Button '2명' 290 44 $false)
    (New-Button '3명' 340 44 $false)
)
$partyAutoStartStatus = New-Label '' 396 298 220 28 10 '#88E3C4'
$partyAutoStartButtons[0].Tag = 0
$partyAutoStartButtons[1].Tag = 1
$partyAutoStartButtons[2].Tag = 2
$partyAutoStartButtons[3].Tag = 3
foreach ($button in $partyAutoStartButtons) {
    $button.Top = 298
    $button.Height = 28
    $button.FlatAppearance.BorderSize = 1
}
$toolsPanel.Controls.AddRange([Windows.Forms.Control[]](@($partyAutoStartLabel,$partyAutoStartStatus) + $partyAutoStartButtons))
$statsButton.FlatAppearance.BorderSize = 1
$statsButton.BackColor = Color '#263846'
$statsButton.ForeColor = Color '#F4F7F7'
$statsButton.FlatAppearance.MouseOverBackColor = Color '#344653'
$utilityButton = New-Button '통계 · 매칭' 0 120 $false
$utilityButton.SetBounds(($uiWidth-140),12,108,34)
$utilityButton.Visible = $false
$homePanel.Controls.Add($utilityButton)
$championInput.TabIndex = 0
$statsButton.TabIndex = 1
$utilityButton.Add_Click({
    $toolsPanel.Visible = !$toolsPanel.Visible
    $pickerPanel.Enabled = $liveStatsPanel.Enabled = !$toolsPanel.Visible
    if ($toolsPanel.Visible) {
        $toolsPanel.Height = [Math]::Max(335,$form.ClientSize.Height-$toolsPanel.Top)
        $toolsPanel.BringToFront()
    }
    $utilityButton.Text = if ($toolsPanel.Visible) { '돌아가기' } else { '통계 · 매칭' }
})

function Update-StageChrome {
    $active = $pickerPanel.Visible -or $liveStatsPanel.Visible
    if ($pickerPanel.Visible) { Set-StageIndicator '챔피언 선택' }
    elseif ($liveStatsPanel.Visible) { Set-StageIndicator '인게임' }
    else { Set-StageIndicator '대기' }
    $toolsPanel.Height = 335
    $toolsPanel.Visible = !$active
    $pickerPanel.Enabled = $liveStatsPanel.Enabled = $true
    $utilityButton.Visible = $active
    $utilityButton.Text = '통계 · 매칭'
}
$form.Add_ClientSizeChanged({
    if ($utilityButton.Visible -and $toolsPanel.Visible) {
        $toolsPanel.Height = [Math]::Max(335,$form.ClientSize.Height-$toolsPanel.Top)
    }
})

$status = New-Label '챔피언 선택 대기 중 · 필요하면 이름을 직접 입력할 수 있어요.' 16 79 650 25 10 '#BBD0DC'
$statsGroup.Controls.Add($status)
$kitSourceLabel = New-Label 'ARAMKit 전체 구간 · 데이터 확인 중' 16 107 650 26 9 '#B4C6D7'
$statsGroup.Controls.Add($kitSourceLabel)

. (Join-Path $PSScriptRoot 'ItemBuilds.ps1')
. (Join-Path $PSScriptRoot 'ChampionPicker.ps1')

$liveStatsPanel = [Windows.Forms.Panel]::new()
$liveStatsPanel.SetBounds(32,75,($uiWidth-64),530)
$liveStatsPanel.BackColor = Color '#1B2A36'
$liveStatsPanel.AutoScroll = $true
$liveStatsPanel.Visible = $false
$homePanel.Controls.Add($liveStatsPanel)
$liveStatsTitle = New-Label '내 능력치' 16 8 230 42 21 '#F4F7F7' -Bold
$liveStatsStatus = New-Label '' 260 11 ($liveStatsPanel.Width-284) 28 9 '#AEBDC8'
$liveStatsStatus.TextAlign = [Drawing.ContentAlignment]::MiddleRight
$liveStatsPanel.Controls.AddRange([Windows.Forms.Control[]]@($liveStatsTitle,$liveStatsStatus))
$liveStatFields = @(
    @{ Key='moveSpeed'; Label='이동 속도'; Format='N0' }
    @{ Key='abilityHaste'; Label='스킬 가속'; Format='N0' }
    @{ Key='attackDamage'; Label='공격력'; Format='N0' }
    @{ Key='abilityPower'; Label='주문력'; Format='N0' }
    @{ Key='attackSpeed'; Label='공격 속도'; Format='N2' }
    @{ Key='armor'; Label='방어력'; Format='N0' }
    @{ Key='magicResist'; Label='마법 저항력'; Format='N0' }
    @{ Key='omnivamp'; Label='모든 피해 흡혈'; Format='0.#%' }
    @{ Key='magicPenetrationFlat'; Label='마법 관통력'; Format='0.#'; Ratio='magicPenetrationPercent'; Lethality='magicLethality' }
    @{ Key='armorPenetrationFlat'; Label='방어구 관통력'; Format='0.#'; Ratio='armorPenetrationPercent'; Lethality='physicalLethality' }
    @{ Key='tenacity'; Label='강인함'; Format="0.#'%'" }
    @{ Key='critChance'; Label='치명타 확률/피해'; Format='0.#%' }
)
$liveColumn = [int](($liveStatsPanel.Width-48)/5)
for ($i = 0; $i -lt $liveStatFields.Count; $i++) {
    $field = $liveStatFields[$i]
    $x = 16 + $liveColumn * ($i % 5)
    $y = 60 + 57 * [int][Math]::Floor($i / 5)
    $caption = New-Label $field.Label $x $y ($liveColumn-8) 20 9 '#B4C6D7'
    $field.ValueLabel = New-Label '—' $x ($y + 20) ($liveColumn-8) 28 $(if ($liveColumn -lt 120) { 11 } else { 12 }) '#F2F7FA' -Bold
    $liveStatsPanel.Controls.AddRange([Windows.Forms.Control[]]@($caption,$field.ValueLabel))
}

$liveTeams = [ordered]@{
    ORDER=@{ Title='블루팀'; Tint='#83CFFF'; Left=16; Cards=@() }
    CHAOS=@{ Title='퍼플팀'; Tint='#D4ABFF'; Left=([int]($liveStatsPanel.Width/2)); Cards=@() }
}
foreach ($team in $liveTeams.Values) {
    $team.Heading = New-Label $team.Title $team.Left 241 ([int]($liveStatsPanel.Width/2)-32) 26 12 $team.Tint -Bold
    $liveStatsPanel.Controls.Add($team.Heading)
    for ($i = 0; $i -lt 5; $i++) {
        $card = [Windows.Forms.Panel]::new()
        $card.SetBounds($team.Left,(280 + 49 * $i),([int]($liveStatsPanel.Width/2)-32),44)
        $card.BackColor = Color '#233440'
        $portrait = [Windows.Forms.PictureBox]::new()
        $portrait.SetBounds(8,6,32,32)
        $portrait.SizeMode = [Windows.Forms.PictureBoxSizeMode]::Zoom
        $name = New-Label '—' 48 0 ($card.Width-54) 44 9 '#E7F2F6' -Bold
        $name.TextAlign = [Drawing.ContentAlignment]::MiddleLeft
        $name.AutoEllipsis = $true
        $card.Controls.AddRange([Windows.Forms.Control[]]@($portrait,$name))
        $liveStatsPanel.Controls.Add($card)
        $team.Cards += @{ Panel=$card; Portrait=$portrait; Name=$name }
    }
}
$liveItemBuilds = New-ItemBuildPanel ($liveStatsPanel.Width-48)
$liveItemBuilds.Panel.Location = [Drawing.Point]::new(16,($liveTeams.CHAOS.Cards[-1].Panel.Bottom+18))
$liveStatsPanel.Controls.Add($liveItemBuilds.Panel)

$pickerPanel.Add_VisibleChanged({ Update-StageChrome })
$liveStatsPanel.Add_VisibleChanged({ Update-StageChrome })

function Set-LiveStatsValues($Snapshot, [string]$Message) {
    $liveStatsStatus.Text = $Message
    foreach ($field in $liveStatFields) {
        $value = if ($Snapshot) { $Snapshot.GetValue($field.Key) }
        if ($Snapshot -and $field.ContainsKey('Ratio') -and !$value) {
            $lethality = $Snapshot.GetValue($field.Lethality)
            if ($null -ne $lethality) { $value = $lethality }
        }
        $caption = if ($null -eq $value) { '—' } else { $value.ToString($field.Format) }
        if ($field.Key -eq 'critChance' -and $Snapshot) {
            $damage = $Snapshot.GetValue('critDamage')
            # Riot reports critical chance as a ratio and critical damage in percent points.
            $caption += ' · ' + $(if ($null -eq $damage) { '—' } else { $damage.ToString("0.#'%'") })
        }
        if ($Snapshot -and $field.ContainsKey('Ratio')) {
            # The game reports the fraction of resistances that remains after penetration.
            $remaining = $Snapshot.GetValue($field.Ratio)
            if ($null -ne $remaining) { $caption += ' · ' + (1.0 - $remaining).ToString('0.#%') }
        }
        if ($field.ValueLabel.Text -cne $caption) { $field.ValueLabel.Text = $caption }
    }
}

function Set-LiveTeams($Players) {
    $catalog = if ($Players) { Get-ChampionSelectCatalog }
    $localPlayer = if ($Players) { $Players | Where-Object IsSelf | Select-Object -First 1 }
    foreach ($side in $liveTeams.Keys) {
        $row = $liveTeams[$side]
        $enemy = $localPlayer -and $localPlayer.Team -ne $side
        $row.Heading.Text = $row.Title + $(if ($localPlayer) { if ($enemy) { ' · 상대팀' } else { ' · 우리 팀' } })
        $members = @($Players | Where-Object { $_ -and $_.Team -eq $side })
        for ($i = 0; $i -lt $row.Cards.Count; $i++) {
            $slot = $row.Cards[$i]
            $member = if ($i -lt $members.Count) { $members[$i] }
            $champion = if ($member -and $member.Champion) {
                $id = $catalog.Names[(Normalize-Name $member.Champion)]
                if ($id) { $catalog.Champions[$id] }
            }
            $name = if ($champion) { $champion.Name } elseif ($member -and $member.DisplayName) { $member.DisplayName } else { '—' }
            $mine = $member -and $member.IsSelf
            if ($mine) { $name += ' · 나' }
            if ($slot.Name.Text -cne $name) {
                $slot.Name.Text = $name
                $tip = if ($member) { $name } else { '' }
                $pickerTips.SetToolTip($slot.Portrait,$tip)
                $pickerTips.SetToolTip($slot.Name,$tip)
            }
            $slot.Name.ForeColor = if ($mine) { Color $row.Tint } else { Color '#E7F2F6' }
            $slot.Panel.BackColor = if ($mine) { Color '#263E50' } else { Color '#233440' }
            $portrait = Get-ChampionPickerPortrait $champion 32
            if ($slot.Portrait.Image -ne $portrait) { $slot.Portrait.Image = $portrait }
        }
    }
}

function Update-KitSourceLabel {
    $catalog = Get-KitSnapshot
    $snapshot = if ($script:activeChampion -and $script:activeChampion.Entries.Count -and
        (!$catalog -or (Test-SameKitRelease $script:activeChampion.Snapshot $catalog))) {
        $script:activeChampion.Snapshot
    } else { $catalog }
    $kitSourceLabel.Text = Format-KitSource $snapshot $catalog
}

function Open-StatsPage([string]$Url) {
    Start-Process -FilePath $Url
}

function Set-ChampionAugmentStats($Champion, $Catalog, [string]$SelectionSource) {
    $snapshot = Get-KitSnapshot $Champion.Id
    $shared = Get-KitSnapshot
    $names = if ($shared) { $shared.names } else { $Catalog }
    $augments = @(if (!$shared -or (Test-SameKitRelease $snapshot $shared)) {
        Get-RankedChampionAugments @(Get-KitAugmentRows $snapshot) $names
    })
    if (!$script:kitAugmentNames.Count) { $script:kitAugmentNames = New-KitAugmentNameIndex $names $script:catalog.Entries }
    if ($SelectionSource -eq 'auto') { $championInput.Text = $Champion.Name }
    $script:activeChampion = New-ChampionAugmentIndex $Champion $augments
    $script:activeChampion.Id = $Champion.Id
    $script:activeChampion.Source = $SelectionSource
    $script:activeChampion.StatisticsCatalog = $Catalog
    $script:activeChampion.Snapshot = $snapshot
    $label = if ($SelectionSource -eq 'auto') { '자동 적용' } else { '카드 통계 적용' }
    $status.Text = if ($snapshot) { "$($Champion.Name) $label" }
        else { "$($Champion.Name) 확인 · ARAMKit 통계 불러오는 중" }
    Update-KitSourceLabel
}

function Open-ChampionStats {
    $name = $championInput.Text.Trim()
    $web = 'https://aramkit.com/ko-KR/champions'
    if (!$name) {
        try { Open-StatsPage $web }
        catch { $status.Text = '브라우저에서 ARAMKit을 열지 못했어요.' }
        return
    }

    try {
        $pickCatalog = Get-ChampionSelectCatalog
    } catch {
        $status.Text = '앱의 챔피언 목록을 읽지 못했어요.'
        return
    }
    $id = $pickCatalog.Names[(Normalize-Name $name)]
    if (!$id) {
        $status.Text = "‘$name’ 챔피언을 찾지 못했어요. 이름을 확인해 주세요."
        return
    }

    $champion = $pickCatalog.Champions[$id]
    $browserError = $null
    try { Open-StatsPage "$web/$($champion.RiotId.ToLowerInvariant())" }
    catch { $browserError = '브라우저에서 ARAMKit을 열지 못했어요.' }

    try { Set-ChampionAugmentStats $champion $pickCatalog.Augments 'manual' }
    catch { $status.Text = '게임 중 표시할 증강 통계를 적용하지 못했어요.' }
    if ($browserError) { $status.Text += " · $browserError" }
}
$statsButton.Add_Click({ Open-ChampionStats })
$championInput.Add_TextChanged({
    if ($script:activeChampion) {
        $script:activeChampion = $null
        $status.Text = 'Enter 또는 통계 열기를 눌러 새 챔피언의 통계를 적용하세요.'
        Update-KitSourceLabel
    }
})
$championInput.Add_KeyDown({
    param($sender,$eventArgs)
    if ($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Enter) {
        $eventArgs.SuppressKeyPress = $true
        Open-ChampionStats
    }
})

$indicator = New-Object OfferIndicator
$indicator.FormBorderStyle = 'None'
$indicator.StartPosition = 'Manual'
$indicator.TopMost = $true
$indicator.ShowInTaskbar = $false
# Keep the overlay ineligible for focus even during WinForms show/hide transitions.
$indicator.Enabled = $false
$indicator.BackColor = [Drawing.Color]::Magenta
$indicator.TransparencyKey = $indicator.BackColor
$indicatorCards = @(for ($i=0;$i -lt 4;$i++) {
    $plate = [SeanergyOfferPlate]::new()
    $indicator.Controls.Add($plate)
    $plate
})

# Create the overlay's hidden window before the first display, using physical screen coordinates.
$overlayCoordinates = [AugmentWindow]::UsePhysicalScreenCoordinates()
try { $null = $indicator.Handle }
finally { [AugmentWindow]::RestoreScreenCoordinates($overlayCoordinates) }

function Show-Offer([string[]]$Names, [Drawing.Rectangle]$Game, $Layout = $null) {
    if ($Names.Count -notin 3,4) { return }
    if (!$Layout) { $Layout = [OfferScreen]::ModernLayout($Game.Size,$Names.Count,$false) }
    $shared = Get-KitSnapshot
    $champion = $script:activeChampion
    $differentRelease = $shared -and $champion -and $champion.Snapshot -and
        !(Test-SameKitRelease $champion.Snapshot $shared)
    $previousCoordinates = [AugmentWindow]::UsePhysicalScreenCoordinates()
    try {
        $area = [Drawing.Rectangle]::Intersect($Game,[Windows.Forms.SystemInformation]::VirtualScreen)
        if ($area.Width -lt 48 -or $area.Height -lt 48) { $area = $Game }
        $width = [int][Math]::Min(288,[Math]::Min($Layout.Spacing-8,$area.Width/$Names.Count-4))
        $height = if ($width -lt 196) { 96 } elseif ($width -lt 276) { 80 } else { 74 }
        if ($champion) { $height += [SeanergyOfferPlate]::RankRowHeight }
        $top = [Math]::Min($area.Top+[int]($area.Height*.06), $Game.Top+[OfferScreen]::BorderBand($Game.Size).Top-$height-8)
        if ($top -lt $area.Top+4) { $top=$area.Bottom-$height-8 }
        $indicator.SetBounds($area.Left,$top,$area.Width,$height)
        for ($i=0;$i -lt $indicatorCards.Count;$i++) {
            $plate=$indicatorCards[$i]
            $plate.Visible=$i -lt $Names.Count
            if ($i -ge $Names.Count) { continue }
            $key=Normalize-CardName $Names[$i]
            $entry=$script:kitAugmentNames[$key]
            $local=$script:catalog.Entries[$key]
            $championEntry=if ($champion -and !$differentRelease) { $champion.Entries[$key] }
            $known=$entry -or $local -or $championEntry
            $plate.Text=if ($known) { $Names[$i] } else { '인식 못 함' }
            $kind=if ($championEntry) { $championEntry.Rarity } elseif ($entry) { $entry.rarity } elseif ($local) { $local.rarity }
            $plate.Rarity=switch ($kind) { silver {'◇ 실버'} gold {'◇ 골드'} prismatic {'◇ 프리즘'} default {''} }
            $plate.RankChampion=if ($champion) { $champion.Name } else { '' }
            $plate.Rank=if ($championEntry -and $null -ne $championEntry.Rank) { '{0}위' -f $championEntry.Rank }
                elseif ($differentRelease -and $known) { '패치 갱신 중' }
                elseif ($champion -and $known) { '집계 없음' } else { '' }
            $rankSample=if ($championEntry -and $null -ne $championEntry.Rank) { $championEntry.Stats.sampleCount }
            $plate.RankSample=if ($rankSample) { '{0:N0}' -f $rankSample } else { '' }
            $plate.LowRankSample=$rankSample -gt 0 -and $rankSample -lt $lowSampleThreshold
            $record=if ($shared -and $entry) { $shared.ById[$entry.id] }
            $plate.Pick=if ($record) { '{0:P2}' -f $record.pickRate } else { '—' }
            $plate.Sample=if ($record) { '{0:N0}' -f $record.sampleCount } else { '—' }
            $rankDescription=if ($plate.Rank) { " $($plate.RankChampion) 기준 등급 내 순위 $($plate.Rank)" } else { '' }
            if ($plate.RankSample) {
                $rankDescription += " 챔피언 표본 $($plate.RankSample)경기"
                if ($plate.LowRankSample) { $rankDescription += (' 표본 {0:N0}경기 미만 주의' -f $lowSampleThreshold) }
            }
            $plate.AccessibleName="$($plate.Text) $($plate.Rarity)$rankDescription 전체 픽률 $($plate.Pick) 전체 표본 $($plate.Sample)"
            $x=[int]($Game.Left+$Layout.Center($Game.Size,$i)-$area.Left-$width/2)
            $plate.SetBounds($x,0,$width,$height)
            $plate.Invalidate()
        }
        if (!$indicator.Visible) { $indicator.Show() }
    } finally { [AugmentWindow]::RestoreScreenCoordinates($previousCoordinates) }
}

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 350
$watch = @{ Layout=$null; LastScan=[DateTime]::MinValue; Missing=0; Area=[Drawing.Rectangle]::Empty;
    Names=$null; Signatures=$null; Attempts=$null }
function Clear-AutomaticOffer {
    if ($indicator.Visible) { $indicator.Hide() }
    $watch.Layout = $null
}

$liveChampion = @{ Client=$null; GameProcess=0; ChampionId=''; Confirmed=$false; RiotId=$null; Task=$null; Cancellation=$null;
    Attempt=0; NextAttempt=[DateTime]::MinValue }
try {
    Add-Type -Path (Join-Path $PSScriptRoot 'LiveChampionClient.cs') -ReferencedAssemblies System.dll,System.Core.dll,System.Net.Http.dll,System.Web.Extensions.dll
    $liveChampion.Client = [LiveChampionClient]::new((Join-Path $PSScriptRoot 'riotgames.pem'))
} catch {
    if ($SelfTest) { throw }
    Write-Verbose '라이엇 로컬 API를 초기화하지 못해 픽창 인식을 사용합니다.'
}

$riotProfile = @{
    RiotId=$null; Task=$null; Cancellation=$null; NextRead=[DateTime]::MinValue
}

function Set-RiotIdClipboard([string]$Id) {
    [Windows.Forms.Clipboard]::SetText($Id)
}

$copyIdButton.Add_Click({
    try {
        Set-RiotIdClipboard $nicknameLabel.Text
        $copyIdTip.Show('복사완료', $copyIdButton, 0, $copyIdButton.Height, 1100)
    } catch {
        $copyIdTip.Show('복사하지 못했어요. 다시 눌러 주세요.', $copyIdButton, 0, $copyIdButton.Height, 1600)
    }
})

function Update-RiotProfile {
    $now = [DateTime]::UtcNow
    if ($riotProfile.Task -and $riotProfile.Task.IsCompleted) {
        try { $riotProfile.RiotId = $riotProfile.Task.GetAwaiter().GetResult() }
        catch { $riotProfile.RiotId = $null }
        $riotProfile.Task = $null
        $riotProfile.NextRead = $now.AddSeconds(4)
    }
    $inGameId = if ($liveChampion.RiotId -and [AugmentWindow]::GameWindowExists()) { $liveChampion.RiotId }
    if ($inGameId -notmatch '^[^#\r\n]+#[^#\r\n]+$') { $inGameId = $null }
    if (!$inGameId -and !$riotProfile.Task -and $now -ge $riotProfile.NextRead) {
        $riotProfile.Task = $liveChampion.Client.ReadLobbyAsync($riotProfile.Cancellation.Token)
    }
    $id = if ($inGameId) { $inGameId } else { $riotProfile.RiotId }
    $caption = if ($id) { $id } else { $nicknamePending }
    if ($nicknameLabel.Text -ceq $caption) { return }
    $nicknameLabel.Text = $caption
    $copyIdButton.Visible = [bool]$id
}

$riotProfileTimer = [Windows.Forms.Timer]::new()
$riotProfileTimer.Interval = 400
$riotProfileTimer.Add_Tick({ Update-RiotProfile })

$matchmaking = @{
    Read=$null; ReadStarted=[DateTime]::MinValue; NextRead=[DateTime]::MinValue; InChampionSelect=$false
    ProcessId=0; LastReady=[DateTime]::MinValue; RespondedProcessId=0; AutoAttemptedProcessId=0
    Reply=$null; Accepted=$false; Automatic=$false; Notice=''; NoticeUntil=[DateTime]::MinValue
    StartableLobby=$null; StoppableLobby=$null; Searching=$false
    PartyLobby=$null; AutoStartCount=0; AutoStartHandledLobby=''; AutoStartSaveFailed=$false
    SearchRequest=$null; Stopping=$false; SearchBlockedUntil=[DateTime]::MinValue
    ClientRunning=$true; LaunchBlockedUntil=[DateTime]::MinValue
}

function Set-MatchmakingReadCadence([bool]$InChampionSelect) {
    if ($matchmaking.InChampionSelect -eq $InChampionSelect) { return }
    $matchmaking.InChampionSelect = $InChampionSelect
    $riotProfileTimer.Interval = if ($InChampionSelect) { 125 } else { 400 }
    $matchmaking.NextRead = $matchmaking.ReadStarted.AddMilliseconds($(if ($InChampionSelect) { 250 } else { 1000 }))
}

$partyAutoStartPath = if (!$SelfTest -and $localAppData) { Join-Path $localAppData 'AugmentLens\matchmaking-settings.json' }

function Read-PartyAutoStart {
    if (!$partyAutoStartPath -or ![IO.File]::Exists($partyAutoStartPath)) { return }
    try {
        $saved = [IO.File]::ReadAllText($partyAutoStartPath) | ConvertFrom-Json
        if ($saved.memberCount -in @(0,1,2,3) -and $saved.handledLobby -match '^(?:[0-9A-F]{64})?$') {
            $matchmaking.AutoStartCount = [int]$saved.memberCount
            $matchmaking.AutoStartHandledLobby = [string]$saved.handledLobby
        }
    } catch { Write-Verbose '매칭 자동 시작 설정을 읽지 못했어요.' }
}

function Save-PartyAutoStart {
    if (!$partyAutoStartPath) { return $true }
    $temp = $partyAutoStartPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($partyAutoStartPath))
        $settings = @{ memberCount=$matchmaking.AutoStartCount; handledLobby=$matchmaking.AutoStartHandledLobby }
        [IO.File]::WriteAllText($temp, ($settings | ConvertTo-Json -Compress))
        if ([IO.File]::Exists($partyAutoStartPath)) { [IO.File]::Replace($temp,$partyAutoStartPath,[NullString]::Value) }
        else { [IO.File]::Move($temp,$partyAutoStartPath) }
        return $true
    } catch { return $false }
    finally {
        if ([IO.File]::Exists($temp)) { Remove-Item -LiteralPath $temp -ErrorAction SilentlyContinue }
    }
}

function Set-PartyAutoStart([int]$Count) {
    $previous = $matchmaking.AutoStartCount
    $matchmaking.AutoStartCount = $Count
    $matchmaking.AutoStartSaveFailed = !(Save-PartyAutoStart)
    if ($matchmaking.AutoStartSaveFailed) { $matchmaking.AutoStartCount = $previous }
}

function Mark-PartyAutoStartHandled($Lobby) {
    if ($matchmaking.AutoStartCount -eq 0 -or $matchmaking.AutoStartHandledLobby -eq $Lobby.AutoStartKey) { return $true }
    $matchmaking.AutoStartHandledLobby = $Lobby.AutoStartKey
    $matchmaking.AutoStartSaveFailed = !(Save-PartyAutoStart)
    return !$matchmaking.AutoStartSaveFailed
}

function Update-PartyAutoStartControls {
    $lobby = $matchmaking.PartyLobby
    foreach ($button in $partyAutoStartButtons) {
        $selected = $button.Tag -eq $matchmaking.AutoStartCount
        $button.FlatAppearance.BorderColor = if ($selected) { Color '#88E3C4' } else { Color '#345062' }
        $button.AccessibleDescription = if ($selected) { '현재 설정' } else { '' }
    }
    $partyAutoStartStatus.Text = if ($matchmaking.AutoStartSaveFailed) {
        '자동 시작 설정 저장 실패'
    } elseif (!$matchmaking.AutoStartCount) { '' }
    elseif (!$lobby -or $lobby.MemberCount -lt 1) {
        '방장 로비에서 자동 적용'
    } elseif ($matchmaking.AutoStartHandledLobby -eq $lobby.AutoStartKey) {
        '이 로비에서는 다시 시작하지 않음'
    } else {
        "인원 $($lobby.MemberCount)/$($matchmaking.AutoStartCount) · 대기 중"
    }
}
Read-PartyAutoStart
Update-PartyAutoStartControls

foreach ($button in $partyAutoStartButtons) {
    $button.Add_Click({
        param($sender, $eventArgs)
        Set-PartyAutoStart $sender.Tag
        Update-PartyAutoStartControls
    })
}

function Set-MatchmakingPrompt([string]$Text, [bool]$ShowButtons, [bool]$ShowStart = $false,
    [bool]$ShowLaunch = $false, [bool]$ShowStop = $false) {
    $lobbyTitle.Text = if ($ShowButtons) { '매칭 완료' } elseif ($ShowStop) { '상대 찾는 중' } elseif ($ShowStart) { '매칭 준비' } else { '경기 대기' }
    $matchLabel.Text = $Text
    $acceptMatchButton.Visible = $acceptMatchButton.Enabled = $ShowButtons
    $declineMatchButton.Visible = $declineMatchButton.Enabled = $ShowButtons
    $startMatchButton.Visible = $startMatchButton.Enabled = $ShowStart
    $launchLeagueButton.Visible = $launchLeagueButton.Enabled = $ShowLaunch
    $stopMatchButton.Visible = $stopMatchButton.Enabled = $ShowStop
    $stages['대기'].Text = if ($ShowButtons -or $ShowStop) { '매칭' } else { '대기' }
    Update-PartyAutoStartControls
}

function Test-MatchmakingSearchActionAvailable([DateTime]$Now, [bool]$Stop) {
    $lobby = if ($Stop) { $matchmaking.StoppableLobby } else { $matchmaking.StartableLobby }
    $blocked = $matchmaking.Stopping -eq $Stop -and $Now -lt $matchmaking.SearchBlockedUntil
    return $lobby -and !$matchmaking.SearchRequest -and !$matchmaking.Reply -and
        $matchmaking.Searching -eq $Stop -and !$blocked -and
        ($Now - $matchmaking.LastReady).TotalSeconds -lt 2.5
}

function Test-MatchmakingResponsePending([DateTime]$Now) {
    return !$matchmaking.Reply -and $matchmaking.ProcessId -ne 0 -and
        $matchmaking.ProcessId -ne $matchmaking.RespondedProcessId -and
        ($Now - $matchmaking.LastReady).TotalSeconds -lt 2.5
}

function Send-MatchmakingResponse([bool]$Accept, [switch]$Automatic) {
    if (!(Test-MatchmakingResponsePending ([DateTime]::UtcNow))) { return }

    $matchmaking.Accepted = $Accept
    $matchmaking.Automatic = $Automatic.IsPresent
    if ($Automatic) { $matchmaking.AutoAttemptedProcessId = $matchmaking.ProcessId }
    $notice = if ($Automatic) { '자동 수락 중' } else { '응답 전송 중' }
    Set-MatchmakingPrompt $notice $false
    $matchmaking.Reply = $liveChampion.Client.RespondToReadyCheckAsync(
        $matchmaking.ProcessId, $Accept, $riotProfile.Cancellation.Token)
}

$acceptMatchButton.Add_Click({ Send-MatchmakingResponse $true })
$declineMatchButton.Add_Click({ Send-MatchmakingResponse $false })
function Send-MatchmakingSearchAction([bool]$Stop, [int]$TargetMemberCount = 0) {
    if (!(Test-MatchmakingSearchActionAvailable ([DateTime]::UtcNow) $Stop) -or [AugmentWindow]::GameWindowExists()) { return }
    $lobby = if ($Stop) { $matchmaking.StoppableLobby } else { $matchmaking.StartableLobby }
    $saved = Mark-PartyAutoStartHandled $lobby
    if ($TargetMemberCount -and !$saved) {
        Update-PartyAutoStartControls
        return
    }
    $matchmaking.PartyLobby = $null
    $matchmaking.StartableLobby = $null
    $matchmaking.StoppableLobby = $null
    $matchmaking.Stopping = $Stop
    $matchmaking.SearchBlockedUntil = [DateTime]::MinValue
    $notice = if ($Stop) { '매칭 중지 중' } elseif ($TargetMemberCount) { '자동 매칭 시작 중' } else { '매칭 시작 중' }
    Set-MatchmakingPrompt $notice $false
    $matchmaking.SearchRequest = if ($Stop) {
        $liveChampion.Client.StopMatchmakingAsync($lobby,$riotProfile.Cancellation.Token)
    } elseif ($TargetMemberCount) {
        $liveChampion.Client.StartPartyMatchmakingAsync($lobby,$TargetMemberCount,$riotProfile.Cancellation.Token)
    } else { $liveChampion.Client.StartMatchmakingAsync($lobby,$riotProfile.Cancellation.Token) }
}

$startMatchButton.Add_Click({ Send-MatchmakingSearchAction $false })
$stopMatchButton.Add_Click({ Send-MatchmakingSearchAction $true })
$launchLeagueButton.Add_Click({
    $now = [DateTime]::UtcNow
    if ($matchmaking.ClientRunning -or $now -lt $matchmaking.LaunchBlockedUntil -or [AugmentWindow]::GameWindowExists()) { return }
    try {
        if ([LiveChampionClient]::StartLeague()) {
            $matchmaking.LaunchBlockedUntil = $now.AddSeconds(8)
            $matchmaking.Notice = '롤 실행 중'
        } else { $matchmaking.Notice = '롤 설치 상태 확인' }
    } catch { $matchmaking.Notice = '롤 실행 실패' }
    $matchmaking.NoticeUntil = $now.AddSeconds(4)
    $matchmaking.NextRead = $now
    Set-MatchmakingPrompt $matchmaking.Notice $false
})

function Update-Matchmaking {
    $now = [DateTime]::UtcNow
    if ($matchmaking.SearchRequest) {
        if (!$matchmaking.SearchRequest.IsCompleted) { return }
        try {
            $sent = $matchmaking.SearchRequest.GetAwaiter().GetResult()
            $matchmaking.Notice = if (!$sent) { '롤 로비 다시 확인' }
                elseif ($matchmaking.Stopping) { '매칭 중지 요청 보냄' } else { '매칭 시작 요청 보냄' }
            if ($sent) { $matchmaking.SearchBlockedUntil = $now.AddSeconds(3) }
        } catch { $matchmaking.Notice = '롤에서 확인 필요' }
        $matchmaking.SearchRequest = $null
        $matchmaking.NoticeUntil = $now.AddSeconds(3)
        $matchmaking.NextRead = $now
    }
    if ($matchmaking.Reply) {
        if (!$matchmaking.Reply.IsCompleted) { return }
        try {
            $sent = $matchmaking.Reply.GetAwaiter().GetResult()
            if ($sent) { $matchmaking.RespondedProcessId = $matchmaking.ProcessId }
            $matchmaking.Notice = if (!$sent) { '응답 시간 종료' }
                elseif ($matchmaking.Automatic) { '자동 수락 완료' }
                elseif ($matchmaking.Accepted) { '수락 완료' } else { '거절 완료' }
        } catch { $matchmaking.Notice = '롤에서 확인 필요' }
        $matchmaking.Reply = $null
        # Require a fresh ready check before retrying a failed or ambiguous response.
        $matchmaking.LastReady = [DateTime]::MinValue
        $matchmaking.Read = $null
        $matchmaking.NoticeUntil = $now.AddSeconds(3)
        $matchmaking.NextRead = $now
    }

    if ($matchmaking.Read -and $matchmaking.Read.IsCompleted) {
        try {
            $activity = $matchmaking.Read.GetAwaiter().GetResult()
            $matchmaking.ProcessId = $activity.ReadyProcessId
            $matchmaking.PartyLobby = $activity.Lobby
            $matchmaking.StartableLobby = $activity.StartableLobby
            $matchmaking.StoppableLobby = $activity.StoppableLobby
            if ($activity.IsPostGame -and $matchmaking.AutoStartHandledLobby) {
                $handledLobby = $matchmaking.AutoStartHandledLobby
                $matchmaking.AutoStartHandledLobby = ''
                $matchmaking.AutoStartSaveFailed = !(Save-PartyAutoStart)
                if ($matchmaking.AutoStartSaveFailed) { $matchmaking.AutoStartHandledLobby = $handledLobby }
            }
            if ($activity.StoppableLobby) { $null = Mark-PartyAutoStartHandled $activity.StoppableLobby }
            $matchmaking.Searching = $activity.IsSearching
            $matchmaking.ClientRunning = $activity.IsClientRunning
            Set-MatchmakingReadCadence $activity.IsChampionSelect
            Set-ChampionPickerSnapshot $activity.Selection $matchmaking.ReadStarted
            if ($matchmaking.ProcessId -ne $matchmaking.RespondedProcessId) {
                $matchmaking.RespondedProcessId = 0
            }
            if ($matchmaking.ProcessId -ne $matchmaking.AutoAttemptedProcessId) {
                $matchmaking.AutoAttemptedProcessId = 0
            }
            $matchmaking.LastReady = $matchmaking.ReadStarted
        } catch {
            $matchmaking.ProcessId = 0
            $matchmaking.PartyLobby = $null
            $matchmaking.StartableLobby = $null
            $matchmaking.StoppableLobby = $null
            $matchmaking.Searching = $false
            $matchmaking.ClientRunning = [LiveChampionClient]::IsLeagueClientRunning()
            Set-ChampionPickerSnapshot $null
        }
        $matchmaking.Read = $null
    }

    if ([AugmentWindow]::GameWindowExists()) {
        Set-MatchmakingReadCadence $false
        $matchmaking.ProcessId = 0
        $matchmaking.PartyLobby = $null
        $matchmaking.StartableLobby = $null
        $matchmaking.StoppableLobby = $null
        $matchmaking.Searching = $false
        Set-ChampionPickerSnapshot $null
        Set-MatchmakingPrompt '' $false
        return
    }
    if (!$matchmaking.Read -and $now -ge $matchmaking.NextRead) {
        $matchmaking.Read = $liveChampion.Client.ReadLobbyActivityAsync($riotProfile.Cancellation.Token)
        $matchmaking.ReadStarted = $now
        $matchmaking.NextRead = $now.AddMilliseconds($(if ($matchmaking.InChampionSelect) { 250 } else { 1000 }))
    }

    $pending = Test-MatchmakingResponsePending $now
    if ($pending -and $autoAcceptOption.Checked -and $matchmaking.ProcessId -ne $matchmaking.AutoAttemptedProcessId) {
        Send-MatchmakingResponse $true -Automatic
        return
    }
    $prompt = if ($now -lt $matchmaking.NoticeUntil -and $matchmaking.Notice) { $matchmaking.Notice }
        elseif ($pending) { '매칭 완료' }
        elseif ($matchmaking.Searching) { '매칭 중' }
        else { '' }
    $showStart = !$pending -and (Test-MatchmakingSearchActionAvailable $now $false)
    if ($showStart -and !$matchmaking.AutoStartSaveFailed -and $matchmaking.AutoStartCount -gt 0 -and
        $matchmaking.AutoStartHandledLobby -ne $matchmaking.StartableLobby.AutoStartKey -and
        $matchmaking.StartableLobby.MemberCount -eq $matchmaking.AutoStartCount) {
        Send-MatchmakingSearchAction $false $matchmaking.AutoStartCount
        return
    }
    $showStop = !$pending -and (Test-MatchmakingSearchActionAvailable $now $true)
    $showLaunch = !$pending -and !$matchmaking.ClientRunning -and $now -ge $matchmaking.LaunchBlockedUntil
    Set-MatchmakingPrompt $prompt $pending $showStart $showLaunch $showStop
}

$liveStats = @{ GameProcess=0; Cancellation=$null; Task=$null; NextRead=[DateTime]::MinValue; BaseHeight=0;
    TeamsTask=$null; TeamsComplete=$false; TeamPlayers=@(); NextTeamsRead=[DateTime]::MinValue }

function Reset-LiveStats {
    if ($liveStats.Cancellation) {
        $liveStats.Cancellation.Cancel()
        $liveStats.Cancellation.Dispose()
    }
    $liveStats.Cancellation = $null
    $liveStats.Task = $null
    $liveStats.TeamsTask = $null
    $liveStats.TeamsComplete = $false
    $liveStats.TeamPlayers = @()
    $liveStats.NextTeamsRead = [DateTime]::MinValue
    $liveStats.GameProcess = 0
    $liveStats.NextRead = [DateTime]::MinValue
    if ($liveStatsPanel.Visible) {
        $liveStatsPanel.Hide()
        $form.ClientSize = [Drawing.Size]::new($form.ClientSize.Width,$liveStats.BaseHeight)
    }
}

function Update-LiveStats([uint32]$GameProcess) {
    if ($liveStats.GameProcess -ne $GameProcess) { Reset-LiveStats }
    if (!$GameProcess -or $pickerPanel.Visible -or $form.WindowState -eq 'Minimized') { return }

    if (!$liveStats.GameProcess) {
        $liveStats.GameProcess = $GameProcess
        $liveStats.Cancellation = [Threading.CancellationTokenSource]::new()
        $liveStats.BaseHeight = $form.ClientSize.Height
        Set-LiveStatsValues $null '능력치 연결 중'
        Set-LiveTeams $null
        $liveStatsPanel.AutoScrollPosition = [Drawing.Point]::Empty
        $workingArea = Get-DesignWorkingArea $form
        $chrome = $form.Height - $form.ClientSize.Height
        $naturalHeight = $liveItemBuilds.Panel.Bottom + [int]($statsGroup.Left / 2)
        $availableHeight = $workingArea.Height - $chrome - $liveStatsPanel.Top - $statsGroup.Left
        $liveStatsPanel.Height = [Math]::Max(80,[Math]::Min($naturalHeight,$availableHeight))
        $form.ClientSize = [Drawing.Size]::new($form.ClientSize.Width,($liveStatsPanel.Bottom + $statsGroup.Left))
        $form.Top = [Math]::Max($workingArea.Top,[Math]::Min($form.Top,($workingArea.Bottom - $form.Height)))
        $liveStatsPanel.Show()
    }
    Set-ItemBuildPanel $liveItemBuilds $liveChampion.ChampionId
    $snapshot = $null
    if ($liveStats.Task -and $liveStats.Task.IsCompleted) {
        try { $snapshot = $liveStats.Task.GetAwaiter().GetResult() }
        catch { $snapshot = $null }
        $liveStats.Task = $null
        if ($snapshot) { Set-LiveStatsValues $snapshot '' }
        else { Set-LiveStatsValues $null '능력치 연결 대기 중' }
    }
    $now = [DateTime]::UtcNow
    if ($liveStats.TeamsTask -and $liveStats.TeamsTask.IsCompleted) {
        try { $players = $liveStats.TeamsTask.GetAwaiter().GetResult() }
        catch { $players = $null }
        $liveStats.TeamsTask = $null
        if ($players) {
            $liveStats.TeamPlayers = @(foreach ($side in 'ORDER','CHAOS') {
                $incoming = @($players | Where-Object { $_.Team -eq $side -and ($_.Champion -or $_.DisplayName) })
                $previous = @($liveStats.TeamPlayers | Where-Object Team -eq $side)
                if ($incoming.Count -ge $previous.Count) { $incoming } else { $previous }
            })
            Set-LiveTeams $liveStats.TeamPlayers
            $blue = @($liveStats.TeamPlayers | Where-Object Team -eq 'ORDER').Count
            $purple = @($liveStats.TeamPlayers | Where-Object Team -eq 'CHAOS').Count
            $liveStats.TeamsComplete = $blue -ge 5 -and $purple -ge 5
        }
    }
    if ($snapshot -and !$liveStats.TeamsComplete -and !$liveStats.TeamsTask -and $now -ge $liveStats.NextTeamsRead) {
        $liveStats.TeamsTask = $liveChampion.Client.ReadTeamsAsync($snapshot,$liveStats.Cancellation.Token)
        $liveStats.NextTeamsRead = $now.AddSeconds(4)
    }
    if (!$liveStats.Task -and $now -ge $liveStats.NextRead) {
        $liveStats.Task = $liveChampion.Client.ReadStatsAsync($liveStats.Cancellation.Token)
        $liveStats.NextRead = $now.AddSeconds(2)
    }
}

$riotProfileTimer.Add_Tick({ Update-LiveStats ([AugmentWindow]::GameWindowProcessId()) })
$riotProfileTimer.Add_Tick({ Update-Matchmaking })
$riotProfileTimer.Add_Tick({ Update-ChampionPicker })

function Reset-LiveChampion {
    if ($liveChampion.Cancellation) {
        $liveChampion.Cancellation.Cancel()
        $liveChampion.Cancellation.Dispose()
    }
    $liveChampion.Cancellation = $null
    $liveChampion.Task = $null
    $liveChampion.GameProcess = 0
    $liveChampion.ChampionId = ''
    $liveChampion.Confirmed = $false
    $liveChampion.RiotId = $null
    $liveChampion.Attempt = 0
    $liveChampion.NextAttempt = [DateTime]::MinValue
}

function Update-LiveChampion([uint32]$GameProcess) {
    if (!$liveChampion.Client -or !$GameProcess) { return $false }
    if ($liveChampion.GameProcess -ne $GameProcess) {
        Reset-LiveChampion
        $liveChampion.GameProcess = $GameProcess
        $liveChampion.Cancellation = [Threading.CancellationTokenSource]::new()
    }
    if ($liveChampion.Confirmed) { return $false }

    $pending = $liveChampion.Task
    if (!$pending) {
        if ([DateTime]::UtcNow -ge $liveChampion.NextAttempt) {
            $liveChampion.Task = $liveChampion.Client.ReadAsync($liveChampion.Cancellation.Token)
            $liveChampion.Attempt++
        }
        return $false
    }
    if (!$pending.IsCompleted) { return $false }

    $liveChampion.Task = $null
    $retrySeconds = @(2,4,8,15)[[Math]::Min($liveChampion.Attempt - 1,3)]
    $liveChampion.NextAttempt = [DateTime]::UtcNow.AddSeconds($retrySeconds)
    try { $player = $pending.GetAwaiter().GetResult() }
    catch { return $false }
    if (!$player) { return $false }
    if ($player.RiotId) { $liveChampion.RiotId = $player.RiotId }
    $name = $player.Champion
    if (!$name) { return $false }

    $pickCatalog = Get-ChampionSelectCatalog
    $id = $pickCatalog.Names[(Normalize-Name $name)]
    if (!$id) { return $false }
    $liveChampion.Confirmed = $true
    $liveChampion.ChampionId = $id
    if ($script:activeChampion -and $script:activeChampion.Id -eq $id) { return $false }

    $champion = $pickCatalog.Champions[$id]
    try { Set-ChampionAugmentStats $champion $pickCatalog.Augments 'auto' }
    catch {
        $script:activeChampion = $null
        $championInput.Text = $champion.Name
        $status.Text = "$($champion.Name) 확인 · ARAMKit 증강 통계를 적용하지 못했어요."
        Update-KitSourceLabel
    }
    return $true
}

$timer.Add_Tick({
    try {
        [uint32]$gameProcess = 0
        $game = [AugmentWindow]::VisibleGameArea([ref]$gameProcess)
        if ($game.IsEmpty) {
            if ($timer.Interval -ne 350) { $timer.Interval = 350 }
            $watch.Area = [Drawing.Rectangle]::Empty
            Clear-AutomaticOffer
            if ([AugmentWindow]::GameWindowExists()) {
                $monitorStatus.Text = '롤 경기 화면이 보이면 증강을 자동으로 감지해요.'
                return
            }
            if ($liveChampion.GameProcess) { Reset-LiveChampion }
            Update-ChampionSelect
            return
        }
        $script:champSelect.SawGame = $true
        $liveChampionChanged = Update-LiveChampion $gameProcess
        if ($watch.Area -ne $game) {
            Clear-AutomaticOffer
            $watch.Area = $game
            $watch.Missing = 0
        }
        $border = [OfferScreen]::BorderBand($game.Size)
        $screenBorder = $border
        $screenBorder.Offset($game.Location)
        $frame = [AugmentWindow]::CaptureRegion($screenBorder)
        try { $layout = [OfferScreen]::Detect($frame, $game.Size, $border.Location, $watch.Layout) }
        finally { $frame.Dispose() }
        if (!$layout) {
            if ($timer.Interval -ne 550) { $timer.Interval = 550 }
            if ($watch.Missing -lt 2) { $watch.Missing++ }
            if ($watch.Missing -eq 2 -and $watch.Layout) {
                Clear-AutomaticOffer
            }
            $monitorStatus.Text = '롤 경기 화면 감지 · 증강 선택 대기 중'
            return
        }
        if ($timer.Interval -ne 350) { $timer.Interval = 350 }
        $watch.Missing = 0
        $layoutChanged = $layout -ne $watch.Layout
        if ($liveChampionChanged -and !$layoutChanged -and $indicator.Visible) {
            Show-Offer $watch.Names $game $layout
        }
        if ($layoutChanged) {
            if (!$script:kitAugmentNames.Count) {
                $shared = Get-KitSnapshot
                $augmentCatalog = if ($shared) { $shared.names } else { (Get-ChampionSelectCatalog).Augments }
                $script:kitAugmentNames = New-KitAugmentNameIndex $augmentCatalog $script:catalog.Entries
            }
            $watch.Layout = $layout
            $watch.Names = [string[]]::new($layout.Count)
            $watch.Signatures = [System.UInt64[]]::new($layout.Count)
            $watch.Attempts = [int[]]::new($layout.Count)
        }
        $now = [DateTime]::UtcNow
        $elapsed = ($now - $watch.LastScan).TotalMilliseconds
        if (!$layoutChanged -and $elapsed -lt 550) { return }

        $titles = $layout.TitleBand($game.Size)
        $screenTitles = $titles
        $screenTitles.Offset($game.Location)
        $frame = [AugmentWindow]::CaptureRegion($screenTitles)
        try {
            $changed = @(for ($i = 0; $i -lt $layout.Count; $i++) {
                $signature = [OfferScreen]::TitleSignature($frame, $layout.Title($game.Size, $i), $titles.Location)
                if ($layoutChanged -or $signature -ne $watch.Signatures[$i]) {
                    $watch.Signatures[$i] = $signature
                    $watch.Names[$i] = ''
                    $watch.Attempts[$i] = 0
                    $i
                }
            })
            if ($changed.Count) {
                $read = @(Get-CardNames $frame $game.Size $titles.Location $layout -Indices $changed -Quick)
                for ($i = 0; $i -lt $changed.Count; $i++) {
                    $watch.Names[$changed[$i]] = $read[$i]
                    $watch.Attempts[$changed[$i]] = 1
                }
            } else {
                if ($elapsed -lt 900) { return }
                $unread = 0..($layout.Count - 1) | Where-Object { !$watch.Names[$_] -and $watch.Attempts[$_] -eq 1 } | Select-Object -First 1
                if ($null -eq $unread) { return }
                $readBlitzDescription = $liveChampion.ChampionId -eq '53'
                if ($script:augmentIconMatcher -or $readBlitzDescription) {
                    $title = $layout.Title($game.Size,$unread)
                    $bottom = if ($readBlitzDescription) { [int][Math]::Ceiling($game.Height * .555) } else { $title.Bottom }
                    $retryArea = [Drawing.Rectangle]::FromLTRB(
                        $title.Left,([int][Math]::Floor($game.Height * .135)),$title.Right,$bottom)
                    $screenRetry = $retryArea
                    $screenRetry.Offset($game.Location)
                    $retryFrame = [AugmentWindow]::CaptureRegion($screenRetry)
                    try {
                        if ([OfferScreen]::TitleSignature($retryFrame,$title,$retryArea.Location) -ne $watch.Signatures[$unread]) { return }
                        $keys = @(Get-AugmentVisualCandidates $retryFrame $game.Size $retryArea.Location $layout $unread)
                        $watch.Names[$unread] = Get-CardNames $retryFrame $game.Size $retryArea.Location $layout -Indices $unread -RetryKeys $keys -ReadBlitzDescription:$readBlitzDescription
                    } finally { $retryFrame.Dispose() }
                } else {
                    $watch.Names[$unread] = Get-CardNames $frame $game.Size $titles.Location $layout -Indices $unread
                }
                $watch.Attempts[$unread] = 2
            }
            $watch.LastScan = [DateTime]::UtcNow
        } finally { $frame.Dispose() }
        $matches = @($watch.Names | Where-Object { $_ }).Count
        $monitorStatus.Text = "증강 화면 감지 · $($layout.Count)장 중 ${matches}장 인식"
        if ($matches -gt 0) { Show-Offer $watch.Names $game $layout }
        elseif ($indicator.Visible) { $indicator.Hide() }
    } catch {
        Clear-AutomaticOffer
        $watch.LastScan = [DateTime]::UtcNow
        $monitorStatus.Text = '롤 화면을 읽지 못했어요. 게임 화면이 보이는지 확인해 주세요.'
    }
})
$form.Add_Shown({
    $shared = Get-KitSnapshot
    if ($shared) { $script:kitAugmentNames = New-KitAugmentNameIndex $shared.names $script:catalog.Entries }
    Initialize-AugmentVisualHints
    Update-KitSourceLabel
    if (!$SelfTest) { Start-AramKitUpdates }
    if (!$SelfTest -and $liveChampion.Client) {
        $riotProfile.Cancellation = [Threading.CancellationTokenSource]::new()
        $riotProfileTimer.Start()
    }
    if (!$script:ocr) {
        $monitorStatus.Text = '자동 감지에 필요한 Windows 한국어 OCR을 사용할 수 없어요.'
    } else {
        $monitorStatus.Text = '자동 감지 켜짐 · 롤 경기 화면 대기 중'
        if (!$SelfTest) { $timer.Start() }
    }
})
$form.Add_FormClosed({
    $timer.Stop()
    $timer.Dispose()
    $riotProfileTimer.Stop()
    $riotProfileTimer.Dispose()
    $copyIdTip.Dispose()
    $pickerTips.Dispose()
    if ($brandImage) { $brandImage.Dispose() }
    foreach ($portrait in $script:championPicker.Portraits.Values) { $portrait.Dispose() }
    foreach ($image in $script:championPicker.SpellImages.Values) { $image.Dispose() }
    if ($riotProfile.Cancellation) {
        $riotProfile.Cancellation.Cancel()
        $riotProfile.Cancellation.Dispose()
    }
    $indicator.Dispose()
    Reset-LiveStats
    Reset-LiveChampion
    if ($liveChampion.Client) { $liveChampion.Client.Dispose() }
    Stop-AramKitUpdates
    Stop-ItemBuildIcons
})

if ($StatsFixtureFolder) {
    $pickCatalog = Get-ChampionSelectCatalog
    $champion = $pickCatalog.Champions['22']
    $fixture = Get-Content -LiteralPath (Join-Path $StatsFixtureFolder 'aramkit-22.json') -Raw -Encoding UTF8
    $script:kitSnapshots['22'] = Read-KitSnapshot $fixture '22'
    $form.StartPosition = 'Manual'
    $form.Location = [Drawing.Point]::new(-2000,-1500)
    $form.Show()
    Update-ChampionPicker
    $script:openedPage = $null
    function Open-StatsPage([string]$Url) { $script:openedPage = $Url }
    $statsButton.PerformClick()
    if ($script:openedPage -ne 'https://aramkit.com/ko-KR/champions') { throw 'Empty input did not open the Korean ARAMKit champion list.' }
    $championInput.Text = '라이즈'
    $enter = [Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Enter)
    $onKeyDown = $championInput.GetType().GetMethod('OnKeyDown', [Reflection.BindingFlags]'Instance,NonPublic')
    $null = $onKeyDown.Invoke($championInput, @($enter))
    if (!$enter.SuppressKeyPress -or $script:openedPage -ne 'https://aramkit.com/ko-KR/champions/ryze') {
        throw 'Enter did not open the Korean ARAMKit page for Ryze.'
    }
    $championInput.Text = 'Lee Sin'
    $statsButton.PerformClick()
    if ($script:openedPage -ne 'https://aramkit.com/ko-KR/champions/leesin') { throw 'The English champion name did not open the Korean ARAMKit champion page.' }
    $championInput.Text = '애쉬'
    $statsButton.PerformClick()
    if ($script:openedPage -ne 'https://aramkit.com/ko-KR/champions/ashe' -or !$homePanel.Visible -or
        !$script:activeChampion -or $script:activeChampion.Name -ne '애쉬' -or $kitSourceLabel.Text -notmatch 'ARAMKit') {
        throw 'The button did not open the Korean ARAMKit page and apply overlay stats.'
    }
    if ((Find-CardName @('로켓 배송')) -ne '초장거리 저격' -or
        (Find-CardName @('퀘스트: 우르프의 챔피언')) -ne '우르프의 챔피언' -or
        (Find-CardName @('권가','저항')) -ne '퀸카' -or
        (Find-CardName @('E 러페 포H卜','보조 피하량')) -ne '트럼펫 폭발' -or
        (Find-CardName @('너 으 入 어 느 벼','보조 항')) -ne '넘을 수 없는 벽' -or
        (Find-CardName @('응급처치 카트','보조 저항')) -ne '응급처치 키트' -or
        (Find-CardName @('보서 거 트리','피하량')) -ne '보석 건틀릿' -or
        (Find-NearCardName '확보된길' @('마법사물리')) -ne '확보된 킬' -or
        (Find-CardName @('呑 人','曰 丁','저항')) -ne '흡수' -or
        (Find-CardName @('呑 人','曰 丁','속도')) -or
        (Find-BlitzAugmentFromDescription @('강철 주먹 효과로 강화된 기본 공격과','스킬이 대상 및 주변 적에게 추가로 피해를','입힙니다.')) -ne '꽁!' -or
        (Find-BlitzAugmentFromDescription @('강철 주먹 효과로 강화된 기본 공격과 스킬이 적에게 피해를 입힙니다.')) -or
        (Find-CardName @('피HI 국','^ 大 그-/','피하량')) -ne '핏빛 코발트' -or
        (Find-CardName @('피HI 국','피하량'))) {
        throw 'Known alternate augment names did not resolve.'
    }
    $snapshot = Get-KitSnapshot '22'
    $rows = @(Get-KitAugmentRows $snapshot)
    $ranks = @(Get-RankedChampionAugments $rows (Get-KitSnapshot).names)
    foreach ($type in @('prismatic','gold','silver')) {
        $group = @($ranks | Where-Object Rarity -eq $type)
        $actualRanks = $group | ForEach-Object { $_.Rank }
        if (($actualRanks -join '|') -ne ((1..$group.Count) -join '|')) { throw "Incorrect ranks in $type." }
    }
    $top = @($ranks | Where-Object Rarity -eq 'prismatic' | Select-Object -First 2)
    $first = $top[0]
    $raw = $snapshot.ById[[string]$first.Stats.id]
    if ($first.Stats.sampleCount -ne $raw.sampleCount -or $first.Stats.winRate -ne $raw.winRate -or
        $first.Stats.pickRate -ne $raw.pickRate) {
        throw 'Displayed sample, win rate or pick rate did not match ARAMKit.'
    }
    $firstName = $first.Name
    if ($StatsPreview) {
        $image = [Drawing.Bitmap]::new($form.Width,$form.Height)
        try {
            $form.DrawToBitmap($image,[Drawing.Rectangle]::new(0,0,$image.Width,$image.Height))
            $image.Save($StatsPreview,[Drawing.Imaging.ImageFormat]::Png)
        } finally { $image.Dispose() }
    }
    $offer = [string[]]@($firstName, $top[1].Name, '', '유레카')
    Show-Offer $offer ([Drawing.Rectangle]::new(-2000,-1500,1920,1080))
    $overall = (Get-KitSnapshot).ById[[string]$first.Stats.id]
    if (!$indicator.Visible -or $indicatorCards[0].Text -ne $firstName -or
        $indicatorCards[0].Pick -ne ('{0:P2}' -f $overall.pickRate) -or
        $indicatorCards[0].Sample -ne ('{0:N0}' -f $overall.sampleCount) -or
        $indicatorCards[0].RankSample -ne ('{0:N0}' -f $first.Stats.sampleCount) -or
        $indicatorCards[0].RankChampion -ne '애쉬' -or $indicatorCards[0].Rank -ne '1위' -or
        $indicatorCards[1].Rank -ne '2위' -or $indicatorCards[0].AccessibleName -match '승률' -or
        $indicatorCards[2].Text -ne '인식 못 함' -or $indicatorCards[2].Rank -or $indicatorCards[3].Text -ne '유레카') {
        throw 'Overlay did not display champion ranks, global pick data and slot identity.'
    }
    if ($StatsPreview) {
        $image = [Drawing.Bitmap]::new($indicator.Width,$indicator.Height)
        try {
            $indicator.Update()
            $indicator.DrawToBitmap($image,[Drawing.Rectangle]::new(0,0,$image.Width,$image.Height))
            $image.Save(([IO.Path]::ChangeExtension($StatsPreview,'offer.png')),[Drawing.Imaging.ImageFormat]::Png)
        } finally { $image.Dispose() }
    }
    $selectedChampion = $script:activeChampion
    $rankedStats = $selectedChampion.Entries[(Normalize-CardName $firstName)].Stats
    $originalSample = $rankedStats.sampleCount
    $originalRevision = $selectedChampion.Snapshot.revision
    try {
        foreach ($count in 2999,3000) {
            $rankedStats.sampleCount = $count
            Show-Offer $offer ([Drawing.Rectangle]::new(-2000,-1500,1280,720))
            $plate = $indicatorCards[0]
            if ($overall.sampleCount -lt 3000 -or $plate.Rank -ne '1위' -or
                $plate.RankSample -ne ('{0:N0}' -f $count) -or $plate.Sample -ne ('{0:N0}' -f $overall.sampleCount) -or
                $plate.LowRankSample -ne ($count -lt 3000) -or
                !$plate.AccessibleName.Contains(('챔피언 표본 {0:N0}경기' -f $count)) -or
                !$plate.AccessibleName.Contains(('전체 표본 {0:N0}' -f $overall.sampleCount))) {
                throw 'The rank warning or sample labels used the wrong population.'
            }
        }
        $selectedChampion.Snapshot.revision = 'previous-fixture-revision'
        Show-Offer $offer ([Drawing.Rectangle]::new(-2000,-1500,1280,720))
        if ($plate.Rank -ne '패치 갱신 중' -or $plate.RankSample -or $plate.LowRankSample) {
            throw 'An out-of-date champion sample was displayed.'
        }
        $script:activeChampion = $null
        Show-Offer $offer ([Drawing.Rectangle]::new(-2000,-1500,1280,720))
        if ($plate.Rank -or $plate.RankSample -or $plate.LowRankSample -or
            $plate.Sample -ne ('{0:N0}' -f $overall.sampleCount)) {
            throw 'Global stats were lost or given a champion warning without a champion.'
        }
    } finally {
        $script:activeChampion = $selectedChampion
        $rankedStats.sampleCount = $originalSample
        $selectedChampion.Snapshot.revision = $originalRevision
    }
    Write-Output 'Overlay sample scopes OK: 2,999 warns, 3,000 does not, and stale or unavailable champion data is omitted.'
    Clear-AutomaticOffer
    $championInput.Text = '아리'
    if ($script:activeChampion) { throw 'Previous champion stats were not cleared.' }
    Update-ChampionSelectChoice '22' $pickCatalog
    Update-ChampionSelectChoice '22' $pickCatalog
    if (!$script:activeChampion -or $script:activeChampion.Source -ne 'auto' -or
        $script:activeChampion.Id -ne '22' -or $championInput.Text -ne '애쉬') {
        throw 'Automatically selected champion did not apply to the augment statistics.'
    }
    Clear-AutomaticChampion '챔피언 선택 대기 중'
    Write-Output "Champion augment stats OK: $($champion.Name), ARAMKit v$($snapshot.patch), browser route, overlay ranks and global pick data."
}

if ($PreviewPath) {
    $form.StartPosition = 'Manual'
    $form.Location = [Drawing.Point]::new(-2000, -1500)
    if (!$form.Visible) { $form.Show() }
    $form.Update()
    Show-Offer $expected ([Drawing.Rectangle]::new(-2000, -1500, 1920, 1080))
    if (!$indicator.Visible -or $indicatorCards[3].Visible -or
        @($indicatorCards[0..2] | Where-Object { $_.Text -eq '인식 못 함' -or $_.Pick -notmatch '^(—|[0-9]+[.,][0-9]{2}\s*%)$' }).Count) {
        throw 'Automatic indicator did not display the card data.'
    }
    Clear-AutomaticOffer
    if ($indicator.Visible) { throw 'Automatic indicator did not hide.' }
    $preview = New-Object Drawing.Bitmap($form.Width, $form.Height)
    try {
        $form.DrawToBitmap($preview, (New-Object Drawing.Rectangle(0,0,$preview.Width,$preview.Height)))
        $preview.Save($PreviewPath,[Drawing.Imaging.ImageFormat]::Png)
    } finally { $preview.Dispose(); $form.Close(); $form.Dispose() }
    return
}
if ($SelfTest) { $form.Dispose(); return }
[Windows.Forms.Application]::Run($form)
$form.Dispose()
