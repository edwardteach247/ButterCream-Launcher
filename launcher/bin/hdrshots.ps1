# ButterCreme Offline HDR Calibrator (launcher\bin\hdrshots.ps1)
# Adapted from larp-more-better / Frontier Launcher (GPL-3.0-or-later) and styled strictly
# in the official ButterCreme Whipped Buttercreme & Berry Espresso palette:
#   Canvas #120E0C | Elevated #1B1512 | Interactive #261E19 | Gold #F4C97A | Berry #F06E9C | Ink #FFF5E4 | InkOnGold #1A110C
#
# Loads .lhdr scene captures saved by F11 (<install>\hdrcalibration\hdr-*.lhdr) and previews
# live RenoDRT / ACES / DICE / Reinhard / Game tonemapping offline, then saves chosen HDR
# settings to data\7952987A\settings.ini [picture].

if (-not ("LarpHdrShot" -as [type])) {
    Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.IO;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public class LarpHdrShot
{
    public int Width;
    public int Height;
    public float GameNits;
    public float PeakNits;
    public float[] Ungraded;
    public float[] Graded;

    static float Half(ushort h)
    {
        int e = (h >> 10) & 0x1f;
        int m = h & 0x3ff;
        float v;
        if (e == 0) v = m / 1024f / 16384f;
        else if (e == 31) v = 65504f;
        else v = (float)((1.0 + m / 1024.0) * Math.Pow(2, e - 15));
        return (h & 0x8000) != 0 ? -v : v;
    }

    public static LarpHdrShot Load(string path)
    {
        byte[] b = File.ReadAllBytes(path);
        if (b.Length < 24 || b[0] != (byte)'L' || b[1] != (byte)'H' || b[2] != (byte)'D' || b[3] != (byte)'R') return null;
        LarpHdrShot s = new LarpHdrShot();
        s.Width = BitConverter.ToInt32(b, 8);
        s.Height = BitConverter.ToInt32(b, 12);
        s.GameNits = BitConverter.ToSingle(b, 16);
        s.PeakNits = BitConverter.ToSingle(b, 20);
        int n = s.Width * s.Height * 3;
        if (s.Width <= 0 || s.Height <= 0 || b.Length < 24 + n * 4) return null;
        s.Ungraded = new float[n];
        s.Graded = new float[n];
        for (int i = 0; i < n; i++)
        {
            s.Ungraded[i] = Half(BitConverter.ToUInt16(b, 24 + i * 2));
            s.Graded[i] = Half(BitConverter.ToUInt16(b, 24 + n * 2 + i * 2));
        }
        return s;
    }

    // Synthetic test chart so users can preview HDR curves even before capturing an .lhdr file
    public static LarpHdrShot CreateSyntheticRamp(int width, int height)
    {
        LarpHdrShot s = new LarpHdrShot();
        s.Width = width;
        s.Height = height;
        s.GameNits = 203f;
        s.PeakNits = 1000f;
        int n = width * height * 3;
        s.Ungraded = new float[n];
        s.Graded = new float[n];
        for (int y = 0; y < height; y++)
        {
            float band = (float)y / Math.Max(1, height - 1);
            for (int x = 0; x < width; x++)
            {
                float u = (float)x / Math.Max(1, width - 1);
                float ev = (float)Math.Pow(2.0, (u * 10.0) - 4.0); // 0.0625 to 64x paper white
                float r = ev, g = ev, bl = ev;
                if (band > 0.33f && band <= 0.66f) { r = ev * 1.15f; g = ev * 0.88f; bl = ev * 0.45f; } // Buttercreme Gold highlight sweep
                else if (band > 0.66f) { r = ev * 1.15f; g = ev * 0.38f; bl = ev * 0.62f; } // Berry Neon sweep
                int at = (y * width + x) * 3;
                s.Ungraded[at] = r; s.Ungraded[at + 1] = g; s.Ungraded[at + 2] = bl;
                s.Graded[at] = r; s.Graded[at + 1] = g; s.Graded[at + 2] = bl;
            }
        }
        return s;
    }

    // ToneMapper: 0 = Game, 1 = RenoDRT, 2 = ACES, 3 = DICE, 4 = Reinhard
    public int ToneMapper = 1;
    public float Peak = 1000f, Game = 203f, Exposure = 1f, Highlights = 1f, Shadows = 1f, Contrast = 1f,
        Saturation = 1f, HighlightSaturation = 1f, Blowout = 0f, Flare = 0f, HueCorrection = 0.5f, GradeStrength = 1f;

    static float Luma(float r, float g, float b) { return 0.272228718f * r + 0.674081683f * g + 0.0536895208f * b; }
    static float Sat(float v) { return v < 0 ? 0 : (v > 1 ? 1 : v); }
    static float Clean(float v) { return float.IsNaN(v) ? 0f : Math.Max(0f, Math.Min(v, 65504f)); }
    static float Smooth(float a, float b, float x) { float t = Sat((x - a) / (b - a)); return t * t * (3 - 2 * t); }

    static void Saturate(float[] c, float y, float sat)
    {
        float eff = sat;
        if (sat > 1f)
        {
            float mn = Math.Min(c[0], Math.Min(c[1], c[2]));
            eff = (y > mn + 1e-6f) ? Math.Min(sat, y / (y - mn)) : sat;
        }
        else eff = Math.Max(sat, 0f);
        for (int i = 0; i < 3; i++) c[i] = Math.Max(y + (c[i] - y) * eff, 0f);
    }

    void Grade(float[] c, float peak)
    {
        for (int i = 0; i < 3; i++) c[i] = Clean(c[i]) * Math.Max(Exposure, 0f);
        float y = Luma(c[0], c[1], c[2]);
        if (y > 1e-6f)
        {
            float yn = y;
            if (Math.Abs(Contrast - 1f) > 0.001f) yn = (float)Math.Pow(Math.Max(yn / 0.18f, 1e-6f), Math.Max(Contrast, 0.05f)) * 0.18f;
            if (Math.Abs(Highlights - 1f) > 0.001f && yn > 0.18f) yn = (float)Math.Pow(yn / 0.18f, Math.Max(Highlights, 0.05f)) * 0.18f;
            if (Math.Abs(Shadows - 1f) > 0.001f && yn < 0.18f)
            {
                float s = Sat(yn / 0.18f);
                float e = (float)Math.Pow(2, 1f - Math.Max(0f, Math.Min(Shadows, 2f)));
                yn = (float)Math.Pow(s, e) * 0.18f;
            }
            if (Flare > 0.001f) { float k = Flare * 0.005f; yn = yn * (yn / (yn + k)); }
            for (int i = 0; i < 3; i++) c[i] *= yn / y;
        }
        float y2 = Luma(c[0], c[1], c[2]);
        if (Math.Abs(Saturation - 1f) > 0.001f) Saturate(c, y2, Saturation);
        if (Math.Abs(HighlightSaturation - 1f) > 0.001f && y2 > 0.18f)
        {
            float hw = Smooth(0.18f, Math.Max(peak, 1f), y2);
            Saturate(c, y2, 1f + (HighlightSaturation - 1f) * hw);
        }
        for (int i = 0; i < 3; i++) c[i] = Clean(c[i]);
    }

    static float Rational(float x, float sh, float peak, float wc)
    {
        if (x <= sh) return x;
        float d = Math.Max(peak - sh, 1e-4f);
        float u = (x - sh) / d;
        float w = Math.Max((wc - sh) / d, 1.5f);
        float y = (u * (1f + u / (w * w))) / (1f + u);
        return sh + d * Math.Min(y, 1f);
    }

    float Curve(float x, float peak)
    {
        x = Math.Max(x, 0f);
        switch (ToneMapper)
        {
            case 2:
                if (x <= 0.18f) return 0.18f * (float)Math.Pow(x / 0.18f, 1.10);
                return Rational(0.18f + (x - 0.18f) * 1.10f, peak * 0.45f, peak, Math.Max(12f, peak * 3f));
            case 3:
                {
                    float start = peak * 0.5f;
                    if (x <= start) return x;
                    float d = Math.Max(peak - start, 1e-4f);
                    return start + d * (1f - (float)Math.Exp(-(x - start) / d));
                }
            case 4:
                return Rational(x, Math.Min(peak * 0.35f, 1f), peak, Math.Max(10f, peak * 2.5f));
            default:
                return Rational(x, peak * 0.65f, peak, Math.Max(10f, peak * 2.5f));
        }
    }

    void Map(float[] c, float peak)
    {
        float y = Math.Max(Luma(c[0], c[1], c[2]), 0f);
        float ytm = Curve(y, peak);
        float[] bl = new float[3];
        float[] bc = new float[3];
        for (int i = 0; i < 3; i++) { bl[i] = y > 1e-6f ? c[i] * (ytm / y) : 0f; bc[i] = Math.Max(0f, Math.Min(Curve(c[i], peak), peak)); }
        float ml = Math.Max(bl[0], Math.Max(bl[1], bl[2]));
        if (ml > peak && ml > ytm + 1e-6f)
        {
            float t = Sat((peak - ytm) / (ml - ytm));
            for (int i = 0; i < 3; i++) bl[i] = ytm + (bl[i] - ytm) * t;
        }
        float h = Sat(HueCorrection);
        for (int i = 0; i < 3; i++) c[i] = bc[i] + (Math.Max(0f, Math.Min(bl[i], peak)) - bc[i]) * h;
        if (Blowout > 0.001f && ytm > 0.18f)
        {
            float yr = Math.Max(Luma(c[0], c[1], c[2]), 0f);
            float t = Sat((yr - 0.18f) / Math.Max(peak - 0.18f, 0.1f));
            float k = Sat(Blowout * t * t);
            for (int i = 0; i < 3; i++) c[i] += (yr - c[i]) * k;
        }
        for (int i = 0; i < 3; i++) c[i] = Math.Max(0f, Math.Min(c[i], peak));
    }

    static double Pq(double nits)
    {
        double n = Math.Max(nits, 0) / 10000.0;
        double p = Math.Pow(n, 0.1593017578125);
        return Math.Pow((0.8359375 + 18.8515625 * p) / (1 + 18.6875 * p), 78.84375);
    }

    public Bitmap Render(int width)
    {
        width = Math.Max(16, Math.Min(width, Width));
        int height = Math.Max(1, Height * width / Width);
        float peakN = Math.Max(Peak, 100f);
        float game = Math.Max(50f, Math.Min(Game, peakN));
        float ratio = Math.Max(peakN / game, 1f);
        double top = Pq(peakN);
        Bitmap bmp = new Bitmap(width, height, PixelFormat.Format24bppRgb);
        BitmapData data = bmp.LockBits(new Rectangle(0, 0, width, height), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
        byte[] row = new byte[data.Stride];
        float[] c = new float[3];
        for (int y = 0; y < height; y++)
        {
            int sy = Math.Min(Height - 1, y * Height / height);
            for (int x = 0; x < width; x++)
            {
                int sx = Math.Min(Width - 1, x * Width / width);
                int at = (sy * Width + sx) * 3;
                float g = Sat(GradeStrength);
                for (int i = 0; i < 3; i++)
                {
                    float u = Clean(Ungraded[at + i]);
                    float gr = Clean(Graded[at + i]);
                    c[i] = ToneMapper == 0 ? gr : u + (gr - u) * g;
                }
                Grade(c, ratio);
                if (ToneMapper == 0)
                {
                    if (Blowout > 0.001f)
                    {
                        float yv = Math.Max(Luma(c[0], c[1], c[2]), 0f);
                        float tv = Sat((yv - 0.18f) / Math.Max(ratio - 0.18f, 0.1f));
                        float k = Sat(Blowout * tv * tv);
                        for (int i = 0; i < 3; i++) c[i] += (yv - c[i]) * k;
                    }
                    for (int i = 0; i < 3; i++) c[i] = Math.Max(0f, Math.Min(c[i], ratio));
                }
                else Map(c, ratio);
                float r = (1.70505f * c[0] - 0.62179f * c[1] - 0.08326f * c[2]) * game;
                float gg = (-0.13026f * c[0] + 1.1408f * c[1] - 0.01055f * c[2]) * game;
                float b = (-0.024f * c[0] - 0.12897f * c[1] + 1.15297f * c[2]) * game;
                row[x * 3 + 2] = (byte)(255 * Math.Min(1.0, Pq(r) / top) + 0.5);
                row[x * 3 + 1] = (byte)(255 * Math.Min(1.0, Pq(gg) / top) + 0.5);
                row[x * 3 + 0] = (byte)(255 * Math.Min(1.0, Pq(b) / top) + 0.5);
            }
            Marshal.Copy(row, 0, new IntPtr(data.Scan0.ToInt64() + (long)y * data.Stride), row.Length);
        }
        bmp.UnlockBits(data);
        return bmp;
    }
}
'@
}

function Get-HdrShots([string]$Root = "") {
    if ([string]::IsNullOrWhiteSpace($Root)) { $Root = Split-Path -Parent $PSScriptRoot }
    $dir = Join-Path $Root "hdrcalibration"
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -Filter "*.lhdr" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTimeUtc -Descending)
}

function Show-HdrCalibratorDialog {
    param(
        $OwnerForm = $null,
        [string]$RootDir = "",
        [scriptblock]$OnSaveHdr = $null,
        [string]$CaptureTo = ""
    )
    if ([string]::IsNullOrWhiteSpace($RootDir)) { $RootDir = Split-Path -Parent $PSScriptRoot }

    # Official ButterCreme Brand Palette
    $cBg      = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C
    $cCard    = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512
    $cSurf    = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19
    $cBorder  = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129
    $cGold    = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A
    $cBerry   = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C
    $cInk     = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4
    $cMuted   = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6
    $cInkGold = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C
    $cBtnPri  = [System.Drawing.Color]::FromArgb(64, 46, 35)     # #402E23
    $cOk      = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8

    $fTit   = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $fBtn   = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
    $fSmall = New-Object System.Drawing.Font("Segoe UI", 8.5)

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "ButterCreme Offline HDR Calibrator (RenoDRT / ACES / DICE)"
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(880, 560)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $cBg
    $dlg.ForeColor = $cInk
    if ($OwnerForm -and $OwnerForm.Icon) { $dlg.Icon = $OwnerForm.Icon }
    if (Get-Command Enable-DarkTitleBar -ErrorAction SilentlyContinue) { Enable-DarkTitleBar $dlg }

    # Top 3px dual-stop gradient bar
    $topBar = New-Object System.Windows.Forms.Panel
    $topBar.Location = New-Object System.Drawing.Point(0, 0)
    $topBar.Size = New-Object System.Drawing.Size(880, 3)
    $topBar.Add_Paint({
        param($s, $e)
        $r = New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)
        $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $cGold, $cBerry, 0.0)
        try { $e.Graphics.FillRectangle($br, $r) } finally { $br.Dispose() }
    })
    $dlg.Controls.Add($topBar)

    $lblTit = New-Object System.Windows.Forms.Label
    $lblTit.UseMnemonic = $false
    $lblTit.Text = "OFFLINE HDR TONEMAP CALIBRATOR"
    $lblTit.Font = $fTit
    $lblTit.ForeColor = $cGold
    $lblTit.Location = New-Object System.Drawing.Point(18, 12)
    $lblTit.AutoSize = $true
    $dlg.Controls.Add($lblTit)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.UseMnemonic = $false
    $lblSub.Text = "Previews F11 .lhdr captures from hdrcalibration\ (or built-in HDR test ramp) and saves HDR tonemap/peak/paper-white into settings.ini."
    $lblSub.Font = $fSmall
    $lblSub.ForeColor = $cMuted
    $lblSub.Location = New-Object System.Drawing.Point(18, 36)
    $lblSub.Size = New-Object System.Drawing.Size(844, 18)
    $dlg.Controls.Add($lblSub)

    # Left Preview Panel
    $pnlPrev = New-Object System.Windows.Forms.Panel
    $pnlPrev.Location = New-Object System.Drawing.Point(18, 62)
    $pnlPrev.Size = New-Object System.Drawing.Size(540, 424)
    $pnlPrev.BackColor = $cCard
    $pnlPrev.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($pnlPrev)

    $cmbShot = New-Object System.Windows.Forms.ComboBox
    $cmbShot.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbShot.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbShot.Location = New-Object System.Drawing.Point(10, 10)
    $cmbShot.Size = New-Object System.Drawing.Size(418, 24)
    $cmbShot.Font = $fSmall
    $cmbShot.BackColor = $cSurf
    $cmbShot.ForeColor = $cInk
    $pnlPrev.Controls.Add($cmbShot)

    $btnOpenFolder = New-Object System.Windows.Forms.Button
    $btnOpenFolder.Text = "Open Folder"
    $btnOpenFolder.Font = $fSmall
    $btnOpenFolder.Location = New-Object System.Drawing.Point(434, 9)
    $btnOpenFolder.Size = New-Object System.Drawing.Size(94, 26)
    $btnOpenFolder.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenFolder.FlatAppearance.BorderColor = $cBorder
    $btnOpenFolder.BackColor = $cSurf
    $btnOpenFolder.ForeColor = $cInk
    $btnOpenFolder.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlPrev.Controls.Add($btnOpenFolder)

    $picPreview = New-Object System.Windows.Forms.PictureBox
    $picPreview.Location = New-Object System.Drawing.Point(10, 42)
    $picPreview.Size = New-Object System.Drawing.Size(518, 342)
    $picPreview.BackColor = $cBg
    $picPreview.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $picPreview.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlPrev.Controls.Add($picPreview)

    $lblShotMeta = New-Object System.Windows.Forms.Label
    $lblShotMeta.UseMnemonic = $false
    $lblShotMeta.Location = New-Object System.Drawing.Point(10, 392)
    $lblShotMeta.Size = New-Object System.Drawing.Size(518, 22)
    $lblShotMeta.Font = $fSmall
    $lblShotMeta.ForeColor = $cMuted
    $pnlPrev.Controls.Add($lblShotMeta)

    # Right Controls Panel
    $pnlCtrl = New-Object System.Windows.Forms.Panel
    $pnlCtrl.Location = New-Object System.Drawing.Point(568, 62)
    $pnlCtrl.Size = New-Object System.Drawing.Size(294, 424)
    $pnlCtrl.BackColor = $cCard
    $pnlCtrl.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($pnlCtrl)

    $tmNames = @("renodrt", "aces", "dice", "reinhard", "game")
    $tmIdxMap = @{ "game" = 0; "renodrt" = 1; "aces" = 2; "dice" = 3; "reinhard" = 4 }

    $lblTm = New-Object System.Windows.Forms.Label
    $lblTm.Text = "Tone Mapper:"; $lblTm.Font = $fBtn; $lblTm.ForeColor = $cGold
    $lblTm.Location = New-Object System.Drawing.Point(12, 12); $lblTm.Size = New-Object System.Drawing.Size(110, 20)
    $pnlCtrl.Controls.Add($lblTm)

    $cmbTm = New-Object System.Windows.Forms.ComboBox
    $cmbTm.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbTm.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbTm.Location = New-Object System.Drawing.Point(126, 10); $cmbTm.Size = New-Object System.Drawing.Size(154, 24)
    $cmbTm.Font = $fSmall; $cmbTm.BackColor = $cSurf; $cmbTm.ForeColor = $cInk
    foreach ($n in $tmNames) { [void]$cmbTm.Items.Add($n) }
    $cmbTm.SelectedIndex = 0
    $pnlCtrl.Controls.Add($cmbTm)

    $sliders = @{}
    $sliderDefs = @(
        @{ Key = "Peak";       Label = "Peak Nits";       Min = 400; Max = 4000; Val = 1000; Scale = 1.0;   Unit = " nits" },
        @{ Key = "Game";       Label = "Paper White";     Min = 80;  Max = 500;  Val = 203;  Scale = 1.0;   Unit = " nits" },
        @{ Key = "Exposure";   Label = "Exposure";        Min = 50;  Max = 200;  Val = 100;  Scale = 0.01;  Unit = "x" },
        @{ Key = "Contrast";   Label = "Contrast";        Min = 50;  Max = 150;  Val = 100;  Scale = 0.01;  Unit = "x" },
        @{ Key = "Highlights"; Label = "Highlights";      Min = 50;  Max = 150;  Val = 100;  Scale = 0.01;  Unit = "x" },
        @{ Key = "Shadows";    Label = "Shadows";         Min = 50;  Max = 150;  Val = 100;  Scale = 0.01;  Unit = "x" },
        @{ Key = "Saturation"; Label = "Saturation";      Min = 50;  Max = 150;  Val = 100;  Scale = 0.01;  Unit = "x" },
        @{ Key = "Blowout";    Label = "Highlight Blow";  Min = 0;   Max = 100;  Val = 0;    Scale = 0.01;  Unit = "" }
    )
    $sy = 44
    foreach ($sd in $sliderDefs) {
        $lb = New-Object System.Windows.Forms.Label
        $lb.Text = $sd.Label; $lb.Font = $fSmall; $lb.ForeColor = $cInk
        $lb.Location = New-Object System.Drawing.Point(12, $sy); $lb.Size = New-Object System.Drawing.Size(130, 16)
        $pnlCtrl.Controls.Add($lb)

        $vl = New-Object System.Windows.Forms.Label
        $vl.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $vl.Font = $fSmall; $vl.ForeColor = $cGold
        $vl.Location = New-Object System.Drawing.Point(150, $sy); $vl.Size = New-Object System.Drawing.Size(130, 16)
        $pnlCtrl.Controls.Add($vl)

        $tb = New-Object System.Windows.Forms.TrackBar
        $tb.Minimum = $sd.Min; $tb.Maximum = $sd.Max; $tb.Value = $sd.Val
        $tb.TickStyle = [System.Windows.Forms.TickStyle]::None
        $tb.AutoSize = $false
        $tb.Location = New-Object System.Drawing.Point(10, ($sy + 17))
        $tb.Size = New-Object System.Drawing.Size(272, 24)
        $tb.BackColor = $cCard
        $pnlCtrl.Controls.Add($tb)

        $sliders[$sd.Key] = [PSCustomObject]@{ Bar = $tb; Label = $vl; Scale = $sd.Scale; Unit = $sd.Unit; Def = $sd.Val }
        $sy += 46
    }

    $script:activeHdrShot = $null
    $shots = @(Get-HdrShots -Root $RootDir)
    foreach ($sh in $shots) { [void]$cmbShot.Items.Add($sh.Name) }
    [void]$cmbShot.Items.Add("[Built-in HDR Calibration Ramp]")
    $cmbShot.SelectedIndex = 0

    $renderPreview = {
        if (-not $script:activeHdrShot) { return }
        $tmName = [string]$cmbTm.SelectedItem
        $script:activeHdrShot.ToneMapper = if ($tmIdxMap.ContainsKey($tmName)) { $tmIdxMap[$tmName] } else { 1 }
        foreach ($k in $sliders.Keys) {
            $e = $sliders[$k]
            $v = [single]($e.Bar.Value * $e.Scale)
            $e.Label.Text = if ($e.Scale -eq 1.0) { ("{0:0}{1}" -f $v, $e.Unit) } else { ("{0:0.00}{1}" -f $v, $e.Unit) }
            $script:activeHdrShot.$k = $v
        }
        $oldImg = $picPreview.Image
        $picPreview.Image = $script:activeHdrShot.Render(480)
        if ($oldImg) { try { $oldImg.Dispose() } catch {} }
    }

    $loadSelectedShot = {
        $idx = $cmbShot.SelectedIndex
        if ($idx -ge 0 -and $idx -lt $shots.Count) {
            $loaded = [LarpHdrShot]::Load($shots[$idx].FullName)
            if ($loaded) {
                $script:activeHdrShot = $loaded
                $lblShotMeta.Text = "Loaded $($shots[$idx].Name) ($($loaded.Width)x$($loaded.Height), Peak $([int]$loaded.PeakNits) nits)"
            } else {
                $script:activeHdrShot = [LarpHdrShot]::CreateSyntheticRamp(480, 270)
                $lblShotMeta.Text = "Could not decode $($shots[$idx].Name) - showing built-in HDR calibration ramp."
            }
        } else {
            $script:activeHdrShot = [LarpHdrShot]::CreateSyntheticRamp(480, 270)
            $lblShotMeta.Text = "No F11 .lhdr capture selected - showing built-in HDR calibration ramp (White / Gold / Berry)."
        }
        & $renderPreview
    }

    $cmbShot.Add_SelectedIndexChanged($loadSelectedShot)
    $cmbTm.Add_SelectedIndexChanged($renderPreview)
    foreach ($k in $sliders.Keys) {
        $sliders[$k].Bar.Add_Scroll($renderPreview)
    }
    $btnOpenFolder.Add_Click({
        $hDir = Join-Path $RootDir "hdrcalibration"
        New-Item -ItemType Directory -Path $hDir -Force | Out-Null
        Start-Process explorer.exe -ArgumentList "`"$hDir`""
    })

    # Footer buttons
    $lblSaveMsg = New-Object System.Windows.Forms.Label
    $lblSaveMsg.UseMnemonic = $false
    $lblSaveMsg.Font = $fSmall; $lblSaveMsg.ForeColor = $cOk
    $lblSaveMsg.Location = New-Object System.Drawing.Point(18, 504); $lblSaveMsg.Size = New-Object System.Drawing.Size(340, 26)
    $dlg.Controls.Add($lblSaveMsg)

    $btnResetHdr = New-Object System.Windows.Forms.Button
    $btnResetHdr.Text = "Reset Defaults"
    $btnResetHdr.Font = $fBtn
    $btnResetHdr.Location = New-Object System.Drawing.Point(374, 500); $btnResetHdr.Size = New-Object System.Drawing.Size(130, 34)
    $btnResetHdr.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnResetHdr.FlatAppearance.BorderColor = $cBorder
    $btnResetHdr.BackColor = $cSurf; $btnResetHdr.ForeColor = $cInk
    $btnResetHdr.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnResetHdr.Add_Click({
        $cmbTm.SelectedIndex = 0
        foreach ($k in $sliders.Keys) { $sliders[$k].Bar.Value = $sliders[$k].Def }
        & $renderPreview
        $lblSaveMsg.Text = "Reset preview to RenoDRT 1000 / 203 nits defaults."
    })
    $dlg.Controls.Add($btnResetHdr)

    $btnSaveHdr = New-Object System.Windows.Forms.Button
    $btnSaveHdr.Text = "Save HDR to settings.ini"
    $btnSaveHdr.Font = $fBtn
    $btnSaveHdr.Location = New-Object System.Drawing.Point(514, 500); $btnSaveHdr.Size = New-Object System.Drawing.Size(224, 34)
    $btnSaveHdr.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSaveHdr.FlatAppearance.BorderSize = 0
    $btnSaveHdr.BackColor = $cGold; $btnSaveHdr.ForeColor = $cInkGold
    $btnSaveHdr.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnSaveHdr.Add_Click({
        $tmChoice = [string]$cmbTm.SelectedItem
        $peakVal = [int]$sliders["Peak"].Bar.Value
        $paperVal = [int]$sliders["Game"].Bar.Value
        $hdrPic = @{
            hdr             = "on"
            hdr_tonemap     = $tmChoice
            hdr_max_nits    = "$peakVal"
            hdr_paper_white = "$paperVal"
        }
        if ($OnSaveHdr) {
            & $OnSaveHdr $hdrPic
        }
        $lblSaveMsg.Text = "Saved HDR ($tmChoice, $peakVal / $paperVal nits) to settings.ini!"
    })
    $dlg.Controls.Add($btnSaveHdr)

    $btnCloseHdr = New-Object System.Windows.Forms.Button
    $btnCloseHdr.Text = "Close"
    $btnCloseHdr.Font = $fBtn
    $btnCloseHdr.Location = New-Object System.Drawing.Point(748, 500); $btnCloseHdr.Size = New-Object System.Drawing.Size(114, 34)
    $btnCloseHdr.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCloseHdr.FlatAppearance.BorderColor = $cBorder
    $btnCloseHdr.BackColor = $cSurf; $btnCloseHdr.ForeColor = $cInk
    $btnCloseHdr.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCloseHdr.Add_Click({ $dlg.Close() })
    $dlg.Controls.Add($btnCloseHdr)
    $dlg.CancelButton = $btnCloseHdr

    & $loadSelectedShot

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $dlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $dlg.Close()
        })
    }
    if ($OwnerForm) { [void]$dlg.ShowDialog($OwnerForm) } else { [void]$dlg.ShowDialog() }
    if ($picPreview.Image) { try { $picPreview.Image.Dispose() } catch {} }
    $dlg.Dispose()
}
