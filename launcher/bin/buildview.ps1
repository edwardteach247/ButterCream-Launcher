# ButterCream Embedded Precompile Progress View (launcher\bin\buildview.ps1)
# Adapted from larp-more-better / Frontier Launcher (GPL-3.0-or-later) and styled strictly
# in the official ButterCream Whipped ButterCream & Berry Espresso palette:
#   Canvas #120E0C | Elevated #1B1512 | Interactive #261E19 | Selected #30241D
#   Gold #F4C97A   | Berry #F06E9C    | Vanilla #FFF5E4     | Ink on Gold #1A110C

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue

function Ensure-BcProcessLinePump {
    if ("BcProcessLinePump" -as [type]) { return }
    try {
        Add-Type -TypeDefinition @"
using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;

public sealed class BcProcessLinePump : IDisposable {
    private readonly ConcurrentQueue<string> _queue = new ConcurrentQueue<string>();
    private volatile bool _attached;
    public volatile bool OutDone;
    public volatile bool ErrDone;

    public bool Start(Process proc) {
        if (proc == null || _attached) return false;
        _attached = true;
        OutDone = false;
        ErrDone = false;
        proc.OutputDataReceived += (s, e) => {
            if (e.Data != null) _queue.Enqueue(e.Data);
            else OutDone = true;
        };
        proc.ErrorDataReceived += (s, e) => {
            if (e.Data != null) _queue.Enqueue(e.Data);
            else ErrDone = true;
        };
        if (!proc.Start()) return false;
        proc.BeginOutputReadLine();
        proc.BeginErrorReadLine();
        return true;
    }

    public void Attach(Process proc) {
        if (proc == null || _attached) return;
        _attached = true;
        proc.OutputDataReceived += (s, e) => {
            if (e.Data != null) _queue.Enqueue(e.Data);
            else OutDone = true;
        };
        proc.ErrorDataReceived += (s, e) => {
            if (e.Data != null) _queue.Enqueue(e.Data);
            else ErrDone = true;
        };
        proc.BeginOutputReadLine();
        proc.BeginErrorReadLine();
    }

    public void Enqueue(string line) {
        if (line != null) _queue.Enqueue(line);
    }

    public string[] DrainAll() {
        var list = new List<string>();
        string item;
        while (_queue.TryDequeue(out item)) {
            list.Add(item);
        }
        return list.ToArray();
    }

    public void Dispose() {
        _attached = false;
    }
}
"@ -ErrorAction SilentlyContinue
    } catch {}
}

$script:BcBvTheme = @{
    Bg        = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C Dark Espresso
    Elevated  = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512 Mocha Roast
    Surface   = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19 Cocoa Velvet
    Selected  = [System.Drawing.Color]::FromArgb(48, 36, 29)     # #30241D Warm Selected Cocoa
    Border    = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129 Toasted Cocoa
    BorderHi  = [System.Drawing.Color]::FromArgb(102, 81, 66)    # #665142 Caramel Edge
    Gold      = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A Whipped ButterCream Gold
    Cream     = [System.Drawing.Color]::FromArgb(255, 222, 158)  # #FFDE9E Warm Vanilla Cream
    Berry     = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C Berry Frosting Rose
    BerryDeep = [System.Drawing.Color]::FromArgb(200, 75, 122)   # #C84B7A Raspberry Glaze
    Ink       = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4 Vanilla Frosting
    Muted     = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6 Warm Oat
    InkOnGold = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C Deep Espresso Ink
    Ok        = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8 Mint Cream
    Warn      = [System.Drawing.Color]::FromArgb(245, 185, 66)   # #F5B942 Salted Caramel
}

function Get-BcBuildScopeInfo([string]$Scope = "used") {
    $norm = if ($Scope -and $Scope.Trim().ToLowerInvariant() -in @("all", "full")) { "all" } else { "used" }
    if ($norm -eq "all") {
        return [PSCustomObject]@{
            Scope     = "all"
            BadgeText = "FULL CATALOG (~94k) - RECOMMENDED"
            Note      = "Full Catalog (Recommended): fastest way to smooth, stutter-free play across all areas."
            IsWarn    = $false
        }
    }
    return [PSCustomObject]@{
        Scope     = "used"
        BadgeText = "USED ONLY (~7k)"
        Note      = "Used Only prewarm: expect brief hitching in new areas as shaders build. Full Catalog is recommended."
        IsWarn    = $true
    }
}

$script:bv = @{}
$script:bvLastResult = [PSCustomObject]@{ Summary = ""; LastError = ""; ElapsedSec = 0; LogFile = "" }

function Format-BcDuration([double]$Seconds) {
    if ($Seconds -lt 0) { $Seconds = 0 }
    $tot = [int][Math]::Floor($Seconds)
    $mins = [int][Math]::Floor($tot / 60)
    $secs = $tot % 60
    return ("{0}:{1:00}" -f $mins, $secs)
}

function New-BcBuildFont([float]$Size, [System.Drawing.FontStyle]$Style = [System.Drawing.FontStyle]::Regular, [switch]$Pixels) {
    $unit = if ($Pixels) { [System.Drawing.GraphicsUnit]::Pixel } else { [System.Drawing.GraphicsUnit]::Point }
    foreach ($name in @("Segoe UI Semibold", "Bahnschrift SemiBold", "Segoe UI")) {
        try {
            $f = New-Object System.Drawing.Font($name, $Size, $Style, $unit)
            if ($f.Name -eq $name) { return $f }
            $f.Dispose()
        } catch {}
    }
    return (New-Object System.Drawing.Font("Segoe UI", $Size, $Style, $unit))
}

function New-BcBuildHeroBitmap([int]$W, [int]$H) {
    $t = $script:BcBvTheme
    $bmp = New-Object System.Drawing.Bitmap($W, $H, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

        $bgRect = New-Object System.Drawing.Rectangle(0, 0, $W, $H)
        $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, $t.Bg, $t.Selected, 90.0)
        try { $g.FillRectangle($bgBrush, $bgRect) } finally { $bgBrush.Dispose() }

        $barRect = New-Object System.Drawing.Rectangle(0, 0, $W, 3)
        $barBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($barRect, $t.Gold, $t.Berry, 0.0)
        try { $g.FillRectangle($barBrush, $barRect) } finally { $barBrush.Dispose() }

        $horizon = [int]($H * 0.64)
        $gridPen = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(42, 244, 201, 122), 1.0)
        try {
            $cx = [int]($W / 2)
            for ($i = -7; $i -le 7; $i++) {
                $g.DrawLine($gridPen, $cx, $horizon, ($cx + $i * ($W / 5)), $H)
            }
            $yy = 8.0
            while ($horizon + $yy -lt $H) {
                $g.DrawLine($gridPen, 0, [int]($horizon + $yy), $W, [int]($horizon + $yy))
                $yy *= 1.48
            }
        } finally { $gridPen.Dispose() }

        $glowR = [int]([Math]::Min($W, $H) * 0.24)
        $gcx = [int]($W / 2)
        $gcy = [int]($H * 0.34)
        $glowRect = New-Object System.Drawing.Rectangle(($gcx - $glowR), ($gcy - $glowR), ($glowR * 2), ($glowR * 2))
        $glowBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $glowRect,
            [System.Drawing.Color]::FromArgb(52, 244, 201, 122),
            [System.Drawing.Color]::FromArgb(44, 240, 110, 156),
            45.0
        )
        try { $g.FillEllipse($glowBrush, $glowRect) } finally { $glowBrush.Dispose() }

        $emSize = [float]([Math]::Min($W, $H) * 0.28)
        if (Get-Command Draw-ButterCreamCupcake -ErrorAction SilentlyContinue) {
            Draw-ButterCreamCupcake -G $g -X ($gcx - ($emSize / 2.0)) -Y ($gcy - ($emSize / 2.0)) -Size $emSize
        } else {
            $ringRect = New-Object System.Drawing.Rectangle([int]($gcx - $emSize / 2), [int]($gcy - $emSize / 2), [int]$emSize, [int]$emSize)
            $ringBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($ringRect, $t.Gold, $t.Berry, 45.0)
            $ringPen = New-Object System.Drawing.Pen($ringBrush, 4.0)
            $innerBrush = New-Object System.Drawing.SolidBrush($t.Elevated)
            try {
                $g.FillEllipse($innerBrush, $ringRect)
                $g.DrawEllipse($ringPen, $ringRect)
            } finally {
                $innerBrush.Dispose(); $ringPen.Dispose(); $ringBrush.Dispose()
            }
        }

        $fmt = New-Object System.Drawing.StringFormat
        $fmt.Alignment = [System.Drawing.StringAlignment]::Center
        $titleFont = New-BcBuildFont ([single]([Math]::Max(22, $H * 0.056))) ([System.Drawing.FontStyle]::Bold) -Pixels
        $subFont = New-BcBuildFont ([single]([Math]::Max(12, $H * 0.025))) ([System.Drawing.FontStyle]::Regular) -Pixels
        $bInk = New-Object System.Drawing.SolidBrush($t.Ink)
        $bGold = New-Object System.Drawing.SolidBrush($t.Gold)
        try {
            $ty = [int]($gcy + ($emSize * 0.56))
            $g.DrawString("BUTTERCREAM", $titleFont, $bInk, (New-Object System.Drawing.RectangleF(0, $ty, $W, ($titleFont.Height * 1.4))), $fmt)
            $g.DrawString("D3D12 SHADER & PIPELINE PRECOMPILER", $subFont, $bGold, (New-Object System.Drawing.RectangleF(0, ($ty + $titleFont.Height * 1.25), $W, ($subFont.Height * 1.4))), $fmt)
        } finally {
            $bGold.Dispose(); $bInk.Dispose(); $subFont.Dispose(); $titleFont.Dispose(); $fmt.Dispose()
        }
    } finally {
        $g.Dispose()
    }
    return $bmp
}

function Get-BcBuildSlides([int]$W, [int]$H, [string]$RootDir = "") {
    $slides = New-Object System.Collections.Generic.List[object]
    $slides.Add(@((New-BcBuildHeroBitmap $W $H), "ButterCream Shader Precompiler"))
    $root = if ($RootDir) { $RootDir } else { Split-Path -Parent $PSScriptRoot }
    $shotsDir = Join-Path $root "screenshots"
    if (Test-Path -LiteralPath $shotsDir -PathType Container) {
        $pics = @(Get-ChildItem -LiteralPath $shotsDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @(".png", ".jpg", ".jpeg") } |
            Sort-Object LastWriteTime -Descending | Select-Object -First 24)
        foreach ($f in $pics) {
            $slides.Add(@($f.FullName, "Screenshot ($($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))"))
        }
    }
    return ,$slides
}

function Get-BcBuildScaledSlide([int]$Idx, [int]$CW, [int]$CH) {
    $bv = $script:bv
    if ($CW -le 0 -or $CH -le 0) { return $null }
    $key = "$Idx,$CW,$CH"
    if ($bv.Scaled.ContainsKey($key)) { return $bv.Scaled[$key] }

    $rawImg = $null
    if ($bv.Loaded.ContainsKey($Idx)) {
        $rawImg = $bv.Loaded[$Idx]
    } else {
        $src = $bv.Slides[$Idx][0]
        if ($src -is [System.Drawing.Image]) {
            $rawImg = $src
        } else {
            try { $rawImg = [System.Drawing.Image]::FromFile([string]$src) } catch { $rawImg = $bv.Slides[0][0] }
        }
        $bv.Loaded[$Idx] = $rawImg
    }
    if (-not $rawImg) { return $null }

    $bmp = New-Object System.Drawing.Bitmap($CW, $CH, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.Clear($script:BcBvTheme.Bg)
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $fit = [Math]::Min($CW / [double]$rawImg.Width, $CH / [double]$rawImg.Height)
        $iw = [single]($rawImg.Width * $fit); $ih = [single]($rawImg.Height * $fit)
        $g.DrawImage($rawImg, [single](($CW - $iw) / 2.0), [single](($CH - $ih) / 2.0), $iw, $ih)

        $stripY = $CH - $bv.Strip
        $bandRect = New-Object System.Drawing.Rectangle(0, ($stripY - 30), $CW, ($bv.Strip + 30))
        $band = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $bandRect,
            [System.Drawing.Color]::FromArgb(0, 18, 14, 12),
            [System.Drawing.Color]::FromArgb(248, 18, 14, 12),
            90.0
        )
        try { $g.FillRectangle($band, $bandRect) } finally { $band.Dispose() }
    } finally {
        $g.Dispose()
    }
    $bv.Scaled[$key] = $bmp
    return $bmp
}

function Parse-PrecompileProgressLine([string]$Line) {
    if ([string]::IsNullOrWhiteSpace($Line)) { return $null }
    $tr = $Line.Trim()

    # Strip ANSI escape codes if any
    $tr = [Regex]::Replace($tr, '\x1B\[[0-9;]*[A-Za-z]', '')

    # Ignore routine tracing INFO/DEBUG/WARN timestamp lines (even if fields say `error=...`);
    # only treat an actual ERROR/FATAL log level token as an error.
    if ($tr -match '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?\s+') {
        if ($tr -cmatch '^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?\s+(?:ERROR|FATAL)\b(?:\s+[\w:]+:)?\s*(.*)$') {
            $errTxt = $Matches[1].Trim()
            if (-not [string]::IsNullOrWhiteSpace($errTxt)) {
                return [PSCustomObject]@{ Kind = "error"; Text = $errTxt }
            }
        }
        return $null
    }

    if ($tr -ieq "game" -or $tr -ieq "done") {
        return [PSCustomObject]@{ Kind = "done"; Done = 1; Total = 1; Fraction = 1.0; Label = "Precompilation complete!" }
    }
    if ($tr -ieq "check") {
        return [PSCustomObject]@{ Kind = "check"; Done = 0; Total = 0; Fraction = 0.0; Label = "Checking pipeline catalog" }
    }

    # Native larp precompile --progress format: `progress <done>/<total> <phase> [pct]`
    if ($tr -match '^progress\s+(\d+)\s*/\s*(\d+)\s+([^\s]+)(?:\s+(\d+))?') {
        $d = [int]$Matches[1]
        $tot = [int]$Matches[2]
        $phase = $Matches[3].ToLowerInvariant()
        if ($phase -eq "done" -or $phase -eq "up-to-date") {
            $lbl = if ($phase -eq "up-to-date") { "All pipelines are already up to date!" } else { "Precompilation complete!" }
            return [PSCustomObject]@{ Kind = "done"; Done = [Math]::Max(1, $tot); Total = [Math]::Max(1, $tot); Fraction = 1.0; Label = $lbl }
        }
        if ($phase -eq "checking") {
            return [PSCustomObject]@{ Kind = "check"; Done = $d; Total = $tot; Fraction = 0.0; Label = "Checking pipeline catalog" }
        }
        if ($phase -eq "translating") {
            return [PSCustomObject]@{ Kind = "translating"; Done = $d; Total = $tot; Fraction = 0.0; Label = "Translating uncached shaders on CPU threads" }
        }
        if ($phase -eq "merging") {
            return [PSCustomObject]@{ Kind = "merging"; Done = $d; Total = $tot; Fraction = 0.99; Label = "Merging compiled pipeline cache" }
        }
        if ($phase -eq "rewarming") {
            $frac = if ($tot -gt 0) { [Math]::Max(0.0, [Math]::Min(0.99, ($d / [double]$tot))) } else { 0.99 }
            $rwLoaded = -1; $rwCompiled = -1; $rwMissing = -1
            if ($tr -match '\bloaded=(\d+)\b') { $rwLoaded = [int]$Matches[1] }
            if ($tr -match '\bcompiled=(\d+)\b') { $rwCompiled = [int]$Matches[1] }
            if ($tr -match '\bmissing=(\d+)\b') { $rwMissing = [int]$Matches[1] }
            return [PSCustomObject]@{ Kind = "rewarming"; Done = $d; Total = $tot; Loaded = $rwLoaded; Compiled = $rwCompiled; Missing = $rwMissing; Fraction = $frac; Label = "Loading active playing set into Windows D3DSCache" }
        }
        if ($phase -notin @("compiling", "building", "pipelines")) {
            return $null
        }
        $frac = if ($tot -gt 0) { [Math]::Max(0.0, [Math]::Min(1.0, ($d / [double]$tot))) } else { 0.0 }
        return [PSCustomObject]@{ Kind = "progress"; Done = $d; Total = $tot; Fraction = $frac; Rate = ""; EtaSec = -1; What = "pipelines" }
    }

    # Plan summary line: `precompile     39664 listed, 12345 selected (12000 cached, 345 to compile, 0 unresolved)`
    if ($tr -match '^precompile\s+(\d+)\s+listed,\s+(\d+)\s+selected\s+\((\d+)\s+cached,\s+(\d+)\s+to compile,\s+(\d+)\s+unresolved\)') {
        return [PSCustomObject]@{
            Kind       = "plan"
            Listed     = [int]$Matches[1]
            Selected   = [int]$Matches[2]
            Cached     = [int]$Matches[3]
            ToCompile  = [int]$Matches[4]
            Unresolved = [int]$Matches[5]
        }
    }

    # Translation phase lines
    if ($tr -match '^precompile\s+translating\b') {
        return [PSCustomObject]@{ Kind = "translating"; Label = ($tr -replace '^precompile\s+', '').Trim() }
    }
    if ($tr -match '^precompile\s+translated\s+(\d+)\s*/\s*(\d+)\s+unique shaders.*in\s+([\d.]+)s') {
        return [PSCustomObject]@{
            Kind       = "translated"
            Translated = [int]$Matches[1]
            Shaders    = [int]$Matches[2]
            Secs       = $Matches[3]
        }
    }
    if ($tr -match '^precompile\s+rewarming\b') {
        return [PSCustomObject]@{ Kind = "rewarming"; Done = 0; Total = 0; Fraction = 0.99; Label = ($tr -replace '^precompile\s+', '').Trim() }
    }
    if ($tr -match '^precompile\s+dispatching\s+(\d+)\s+recipes?\s+across\s+(\d+)\s+worker process.*x\s+(\d+)\s+thread') {
        return [PSCustomObject]@{
            Kind    = "dispatch"
            Recipes = [int]$Matches[1]
            Workers = [int]$Matches[2]
            Threads = [int]$Matches[3]
        }
    }
    if ($tr -match '^precompile:\s+(.+)$') {
        return [PSCustomObject]@{ Kind = "summary"; Text = $Matches[1].Trim() }
    }
    if ($tr -match '^Error:\s*(.+)$') {
        return [PSCustomObject]@{ Kind = "error"; Text = $Matches[1].Trim() }
    }

    # Tab-delimited LARP_PRECOMPILE_PROGRESS (`what\tdone\ttotal\trate\teta_sec`)
    if ($tr -match "`t") {
        $f = $tr -split "`t"
        $what = $f[0].Trim()
        if ($what -ieq "game" -or $what -ieq "done") {
            return [PSCustomObject]@{ Kind = "done"; Done = 1; Total = 1; Fraction = 1.0; Label = "Precompilation complete!" }
        }
        if ($what -ieq "check") {
            return [PSCustomObject]@{ Kind = "check"; Done = 0; Total = 0; Fraction = 0.0; Label = "Checking pipeline catalog" }
        }
        if ($f.Count -ge 3 -and ($f[1] -match '^\d+$') -and ($f[2] -match '^\d+$') -and [int]$f[2] -gt 0) {
            $d = [int]$f[1]; $tot = [int]$f[2]
            $rate = if ($f.Count -ge 4) { $f[3].Trim() } else { "" }
            $eta = if ($f.Count -ge 5 -and $f[4] -match '^\d+$') { [int]$f[4] } else { -1 }
            $frac = [Math]::Max(0.0, [Math]::Min(1.0, ($d / [double]$tot)))
            return [PSCustomObject]@{ Kind = "progress"; Done = $d; Total = $tot; Fraction = $frac; Rate = $rate; EtaSec = $eta; What = $what }
        }
    }

    # Strictly anchored legacy fallback so stray stderr ratios (e.g. `97/97 OptProfile pins`) never hijack progress.
    if ($tr -match '^(?:compiling|compiled|pipelines?)\s+(\d+)\s*/\s*(\d+)(?:\s+(?:pipelines?|shaders?))?\b') {
        $d = [int]$Matches[1]; $tot = [int]$Matches[2]
        if ($tot -gt 0) {
            $frac = [Math]::Max(0.0, [Math]::Min(1.0, ($d / [double]$tot)))
            return [PSCustomObject]@{ Kind = "progress"; Done = $d; Total = $tot; Fraction = $frac; Rate = ""; EtaSec = -1; What = "pipelines" }
        }
    }
    return $null
}

function Apply-BcPrecompileEvent($Parsed) {
    $bv = $script:bv
    if (-not $Parsed -or -not $bv) { return }
    switch ($Parsed.Kind) {
        "check" {
            $bv.Indeterminate = $true
            $bv.PhaseBase = "Checking pipeline catalog"
            $bv.PhaseTitle = "CHECKING PIPELINE CATALOG"
            $bv.Status = $bv.PhaseBase
            $bv.Pct = "..."
        }
        "plan" {
            $bv.PlanSeen = $true
            $bv.AlreadyCached = $Parsed.Cached
            $bv.ToCompile = $Parsed.ToCompile
            $bv.PlanSelected = $Parsed.Selected
            $bv.Indeterminate = $true
            if ($Parsed.ToCompile -le 0) {
                $bv.PhaseTitle = "FINALIZING CACHE"
                $bv.PhaseBase = ("All {0:N0} selected pipelines are already cached - verifying cache" -f $Parsed.Selected)
                $bv.DetailNote = "Checking markers and finalizing before exit..."
                $bv.Fraction = 0.99
                $bv.Indeterminate = $true
                $bv.Pct = "99%"
            } else {
                $bv.PhaseTitle = "PRECOMPILING BUTTERCREAM SHADERS & PIPELINES"
                $bv.PhaseBase = ("Found {0:N0} pipelines to compile ({1:N0} already cached)" -f $Parsed.ToCompile, $Parsed.Cached)
                $bv.DetailNote = ("{0:N0} listed in catalog | {1:N0} selected | {2:N0} cached" -f $Parsed.Listed, $Parsed.Selected, $Parsed.Cached)
                $bv.Pct = "0%"
            }
            $bv.Status = $bv.PhaseBase
        }
        "translating" {
            $bv.Indeterminate = $true
            $bv.PhaseTitle = "TRANSLATING SHADERS (CPU)"
            if ($bv.ToCompile -gt 0) {
                $bv.PhaseBase = ("Translating uncached shaders for {0:N0} pipeline(s)" -f $bv.ToCompile)
            } else {
                $bv.PhaseBase = "Translating uncached shaders on CPU threads"
            }
            $bv.Status = $bv.PhaseBase
            $bv.DetailNote = "Translating Xbox DXIL to D3D12 shaders - progress bar begins as GPU workers compile."
            $bv.Pct = "..."
        }
        "translated" {
            $bv.Indeterminate = $true
            $bv.PhaseBase = ("Translated {0:N0} unique shaders in {1}s - launching workers" -f $Parsed.Translated, $Parsed.Secs)
            $bv.Status = $bv.PhaseBase
            $bv.DetailNote = ("{0:N0}/{1:N0} shaders ready | Starting D3D12 pipeline workers..." -f $Parsed.Translated, $Parsed.Shaders)
        }
        "dispatch" {
            $bv.CompileStartSec = $bv.Watch.Elapsed.TotalSeconds
            $bv.CompileBaseDone = 0
            $bv.MaxWorkDone = 0
            $bv.WorkersNote = ("{0} workers x {1} threads" -f $Parsed.Workers, $Parsed.Threads)
            if ($bv.ToCompile -le 0 -and $Parsed.Recipes -gt 0) { $bv.ToCompile = $Parsed.Recipes }
            $bv.Indeterminate = $false
            $bv.PhaseTitle = "COMPILING D3D12 PIPELINES"
            $bv.PhaseBase = ("Compiling 0 of {0:N0} pipelines ({1})" -f $Parsed.Recipes, $bv.WorkersNote)
            $bv.Status = $bv.PhaseBase
            $bv.Pct = "0%"
        }
        "merging" {
            $bv.Indeterminate = $true
            $bv.Fraction = 0.99
            $bv.PhaseTitle = "FINALIZING CACHE"
            $bv.PhaseBase = "Merging compiled pipeline markers into cache"
            $bv.DetailNote = "Writing merged pipeline markers to disk cache..."
            $bv.Status = $bv.PhaseBase
            $bv.Pct = "99%"
        }
        "rewarming" {
            $bv.PhaseTitle = "REWARMING DRIVER CACHE"
            if ($Parsed.Total -gt 0 -and $Parsed.Done -gt 0) {
                $rwFrac = [Math]::Max(0.0, [Math]::Min(0.99, ($Parsed.Done / [double]$Parsed.Total)))
                $bv.Indeterminate = $false
                $bv.Fraction = $rwFrac
                $rwPct = [Math]::Min(99.0, (100.0 * $rwFrac))
                $bv.Pct = if ($rwPct -gt 0 -and $rwPct -lt 10) { ("{0:0.0}%" -f $rwPct) } else { ("{0:0}%" -f $rwPct) }
                if ($Parsed.PSObject.Properties['Loaded'] -and $Parsed.Loaded -ge 0 -and $Parsed.PSObject.Properties['Compiled'] -and $Parsed.Compiled -ge 0) {
                    $bv.PhaseBase = ("Active set {0:N0} / {1:N0} ({2:N0} cached, {3:N0} compiled)" -f $Parsed.Done, $Parsed.Total, $Parsed.Loaded, $Parsed.Compiled)
                } else {
                    $bv.PhaseBase = ("Loading {0:N0} of {1:N0} active pipelines into Windows D3DSCache" -f $Parsed.Done, $Parsed.Total)
                }
            } else {
                $bv.Indeterminate = $true
                $bv.Fraction = 0.99
                $bv.Pct = "99%"
                $bv.PhaseBase = "Loading active playing set into Windows D3DSCache"
            }
            $bv.DetailNote = "Re-opening active playing set from disk cache into Windows D3DSCache (up to ~2 min)..."
            $bv.Status = $bv.PhaseBase
        }
        "summary" {
            $bv.Summary = $Parsed.Text
            $bv.DetailNote = $Parsed.Text
        }
        "error" {
            $bv.LastError = $Parsed.Text
            $bv.DetailNote = "Error: " + $Parsed.Text
        }
        "progress" {
            $nowSec = $bv.Watch.Elapsed.TotalSeconds
            $done = $Parsed.Done
            $tot = $Parsed.Total
            if ($bv.PlanSeen -and $bv.PlanSelected -gt 0 -and $tot -gt 0 -and $tot -ne $bv.PlanSelected -and $tot -ne $bv.ToCompile) {
                return
            }
            $useDelta = ($bv.PlanSeen -and $bv.ToCompile -gt 0 -and $bv.AlreadyCached -gt 0 -and $tot -ge $bv.AlreadyCached)
            if ($useDelta) {
                $workDone = [Math]::Max(0, [Math]::Min($bv.ToCompile, ($done - $bv.AlreadyCached)))
                $workTot = $bv.ToCompile
            } else {
                $workDone = [Math]::Max(0, [Math]::Min($tot, $done))
                $workTot = [Math]::Max(1, $tot)
            }
            if ($bv.CompileStartSec -lt 0) {
                $bv.CompileStartSec = $nowSec
                $bv.CompileBaseDone = $workDone
                $bv.MaxWorkDone = $workDone
            } elseif ($workDone -lt $bv.MaxWorkDone) {
                return
            } else {
                $bv.MaxWorkDone = $workDone
            }
            if ($workDone -ge $workTot) {
                $bv.Indeterminate = $true
                $bv.Fraction = 0.99
                $bv.Pct = "99%"
                $bv.PhaseTitle = "FINALIZING CACHE"
                $bv.PhaseBase = ("Finished compiling {0:N0} pipelines - finalizing cache & waiting for workers" -f $workTot)
                $bv.DetailNote = "Merging markers and finishing GPU driver cache writes before exit..."
                $bv.Status = $bv.PhaseBase
                return
            }
            $bv.Indeterminate = $false
            $bv.PhaseTitle = "COMPILING D3D12 PIPELINES"
            $frac = [Math]::Max(0.0, [Math]::Min(0.99, ($workDone / [double]$workTot)))
            $bv.Fraction = $frac
            $pctNum = [Math]::Min(99.0, (100.0 * $frac))
            $bv.Pct = if ($pctNum -gt 0 -and $pctNum -lt 10) { ("{0:0.0}%" -f $pctNum) } else { ("{0:0}%" -f $pctNum) }

            # Rolling throughput & ETA
            $dt = $nowSec - $bv.CompileStartSec
            $dd = $workDone - $bv.CompileBaseDone
            $rateTxt = ""
            $etaTxt = ""
            if ($Parsed.Rate) {
                $rateTxt = " | $($Parsed.Rate)/s"
                if ($Parsed.EtaSec -ge 0) { $etaTxt = " | $(Format-BcDuration $Parsed.EtaSec) left" }
            } elseif ($dt -ge 0.8 -and $dd -gt 0) {
                $rate = $dd / $dt
                $rateTxt = (" | {0:0.0}/s" -f $rate)
                $rem = $workTot - $workDone
                if ($rem -gt 0 -and $rate -gt 0.05) {
                    $etaTxt = " | $(Format-BcDuration ($rem / $rate)) left"
                }
            }
            if ($useDelta) {
                $bv.PhaseBase = ("{0:N0} of {1:N0} new pipelines compiled{2}{3}" -f $workDone, $workTot, $rateTxt, $etaTxt)
                $wPart = if ($bv.WorkersNote) { " | $($bv.WorkersNote)" } else { "" }
                $bv.DetailNote = ("Total cache: {0:N0} / {1:N0} ({2:N0} already cached){3}" -f $done, $tot, $bv.AlreadyCached, $wPart)
            } else {
                $what = if ($Parsed.What) { $Parsed.What } else { "pipelines" }
                $bv.PhaseBase = ("{0:N0} of {1:N0} {2}{3}{4}" -f $workDone, $workTot, $what, $rateTxt, $etaTxt)
                if ($bv.WorkersNote) { $bv.DetailNote = "Active: $($bv.WorkersNote)" }
            }
            $bv.Status = $bv.PhaseBase
        }
        "done" {
            $bv.Indeterminate = $false
            $bv.DoneSeen = $true
            $bv.Fraction = 1.0
            $bv.DisplayFrac = 1.0
            $bv.Pct = "100%"
            $bv.PhaseTitle = "PRECOMPILATION COMPLETE"
            $bv.PhaseBase = if ($Parsed.Label) { $Parsed.Label } else { "Precompilation complete!" }
            $bv.Status = $bv.PhaseBase
        }
    }
}

function Show-BuildView {
    param(
        [Parameter(Mandatory = $true)]$Parent,
        [string]$ProgressFile = "",
        [string]$LogFile = "",
        [string[]]$LogHeader = @(),
        $LinePump = $null,
        [string]$RootDir = "",
        [string]$Scope = "used",
        [scriptblock]$OnComplete = $null,
        [scriptblock]$IsAlive = $null,
        [scriptblock]$OnCancel = $null,
        [scriptblock]$OnFail = $null
    )
    if ($script:bv -and $script:bv.Canvas) { Close-BuildView }
    $t = $script:BcBvTheme
    $w = [Math]::Max(640, $Parent.ClientSize.Width)
    $h = [Math]::Max(360, $Parent.ClientSize.Height)

    $canvas = New-Object System.Windows.Forms.Panel
    $canvas.Size = New-Object System.Drawing.Size($w, $h)
    $canvas.Location = New-Object System.Drawing.Point(0, 0)
    $canvas.Dock = [System.Windows.Forms.DockStyle]::Fill
    $canvas.BackColor = $t.Bg
    $canvas.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"Instance,NonPublic").SetValue($canvas, $true)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.UseMnemonic = $false
    $btnCancel.Text = "Close / Cancel"
    $btnCancel.Font = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
    $btnCancel.Size = New-Object System.Drawing.Size(128, 30)
    $btnCancel.Location = New-Object System.Drawing.Point(($w - 148), 16)
    $btnCancel.Anchor = [System.Windows.Forms.AnchorStyles]::Top -bor [System.Windows.Forms.AnchorStyles]::Right
    $btnCancel.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCancel.FlatAppearance.BorderColor = $t.Berry
    $btnCancel.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40)
    $btnCancel.ForeColor = $t.Ink
    $btnCancel.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCancel.Add_Click({
        $cb = $script:bv.OnCancel
        Close-BuildView
        if ($cb) { & $cb }
    })
    $canvas.Controls.Add($btnCancel)

    $logWriter = $null
    if (-not [string]::IsNullOrWhiteSpace($LogFile)) {
        try {
            New-Item -ItemType Directory -Path (Split-Path -Parent $LogFile) -Force | Out-Null
            $logWriter = New-Object System.IO.StreamWriter($LogFile, $false, (New-Object System.Text.UTF8Encoding($false)))
            $logWriter.AutoFlush = $true
            if ($LogHeader -and $LogHeader.Count -gt 0) {
                foreach ($hl in $LogHeader) {
                    if ($null -ne $hl) { $logWriter.WriteLine([string]$hl) }
                }
            }
        } catch { $logWriter = $null }
    }

    $script:bv = @{
        Canvas          = $canvas
        Parent          = $Parent
        HiddenSiblings  = (New-Object System.Collections.Generic.List[object])
        W               = $w
        H               = $h
        At              = 0
        Fraction        = 0.0
        DisplayFrac     = 0.0
        Indeterminate   = $true
        ShimmerPos      = 0.0
        PhaseTitle      = "PRECOMPILING BUTTERCREAM SHADERS & PIPELINES"
        PhaseBase       = "Checking pipeline catalog"
        Status          = "Checking pipeline catalog..."
        DetailNote      = "Scanning your GPU cache and recorded pipeline recipes."
        ScopeInfo       = (Get-BcBuildScopeInfo $Scope)
        Pct             = "..."
        Slides          = (Get-BcBuildSlides -W $w -H $h -RootDir $RootDir)
        Loaded          = @{}
        Scaled          = @{}
        File            = $ProgressFile
        LogFile         = $LogFile
        LogWriter       = $logWriter
        LinePump        = $LinePump
        Watch           = [System.Diagnostics.Stopwatch]::StartNew()
        PlanSeen        = $false
        PlanSelected    = 0
        AlreadyCached   = 0
        ToCompile       = 0
        CompileStartSec = -1.0
        CompileBaseDone = 0
        MaxWorkDone     = 0
        WorkersNote     = ""
        Summary         = ""
        LastError       = ""
        DoneSeen        = $false
        TickCount       = 0
        OnComplete      = $OnComplete
        IsAlive         = $IsAlive
        OnCancel        = $OnCancel
        OnFail          = $OnFail
        Ended           = $false
        FontTitle       = (New-BcBuildFont ([single]([Math]::Max(16, $h * 0.029))) ([System.Drawing.FontStyle]::Bold) -Pixels)
        FontText        = (New-Object System.Drawing.Font("Segoe UI", [single]([Math]::Max(12, $h * 0.019)), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel))
        FontBadge       = (New-BcBuildFont ([single]([Math]::Max(11, $h * 0.015))) ([System.Drawing.FontStyle]::Bold) -Pixels)
        FontPct         = (New-BcBuildFont ([single]([Math]::Max(20, $h * 0.038))) ([System.Drawing.FontStyle]::Bold) -Pixels)
        Strip           = [int]([Math]::Max(150, $h * 0.21))
    }

    $canvas.Add_Paint({
        param($s, $e)
        $bv = $script:bv
        if (-not $bv -or -not $bv.Canvas) { return }
        $g = $e.Graphics
        $tCol = $script:BcBvTheme
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $cw = $s.ClientSize.Width; $ch = $s.ClientSize.Height

        $bgBmp = Get-BcBuildScaledSlide -Idx $bv.At -CW $cw -CH $ch
        if ($bgBmp) {
            $clip = [System.Drawing.Rectangle]::Ceiling($e.ClipRectangle)
            $clip.Intersect((New-Object System.Drawing.Rectangle(0, 0, $bgBmp.Width, $bgBmp.Height)))
            if ($clip.Width -gt 0 -and $clip.Height -gt 0) {
                $g.DrawImage($bgBmp, $clip, $clip, [System.Drawing.GraphicsUnit]::Pixel)
            }
        }

        $si = $bv.ScopeInfo
        if ($si -and $e.ClipRectangle.Top -le 60) {
            $badgeCol = if ($si.IsWarn) { $tCol.Warn } else { $tCol.Ok }
            $bPillFill = New-Object System.Drawing.SolidBrush($tCol.Surface)
            $pPillEdge = New-Object System.Drawing.Pen($badgeCol, 1.2)
            $bBadgeTxt = New-Object System.Drawing.SolidBrush($badgeCol)
            $sfCenter = New-Object System.Drawing.StringFormat
            $sfCenter.Alignment = [System.Drawing.StringAlignment]::Center
            $sfCenter.LineAlignment = [System.Drawing.StringAlignment]::Center
            try {
                $txtSz = $g.MeasureString($si.BadgeText, $bv.FontBadge)
                $pillW = [Math]::Max(154, [int][Math]::Ceiling($txtSz.Width + 28))
                $pillRect = New-Object System.Drawing.Rectangle(28, 16, $pillW, 30)
                $g.FillRectangle($bPillFill, $pillRect)
                $g.DrawRectangle($pPillEdge, $pillRect)
                $g.DrawString($si.BadgeText, $bv.FontBadge, $bBadgeTxt, [System.Drawing.RectangleF]$pillRect, $sfCenter)
            } finally {
                $sfCenter.Dispose(); $bBadgeTxt.Dispose(); $pPillEdge.Dispose(); $bPillFill.Dispose()
            }
        }

        $stripY = $ch - $bv.Strip
        if ($e.ClipRectangle.Bottom -lt ($stripY - 30)) { return }

        $m = 28
        $y = $stripY + 8
        $bInk = New-Object System.Drawing.SolidBrush($tCol.Ink)
        $bMuted = New-Object System.Drawing.SolidBrush($tCol.Muted)
        $bGold = New-Object System.Drawing.SolidBrush($tCol.Gold)
        $bOk = New-Object System.Drawing.SolidBrush($tCol.Ok)
        $bWarn = New-Object System.Drawing.SolidBrush($tCol.Warn)
        $bTrack = New-Object System.Drawing.SolidBrush($tCol.Surface)
        $pBorder = New-Object System.Drawing.Pen($tCol.BorderHi, 1)
        $right = New-Object System.Drawing.StringFormat
        $right.Alignment = [System.Drawing.StringAlignment]::Far
        try {
            $titleBrush = if ($bv.DoneSeen) { $bOk } else { $bInk }
            $g.DrawString($bv.PhaseTitle, $bv.FontTitle, $titleBrush, $m, $y)

            $elapsedStr = "Elapsed " + (Format-BcDuration $bv.Watch.Elapsed.TotalSeconds)
            $rightHdr = if ($bv.Slides.Count -gt 1) {
                "$elapsedStr  |  Slide $($bv.At + 1)/$($bv.Slides.Count)"
            } else {
                $elapsedStr
            }
            $g.DrawString($rightHdr, $bv.FontText, $bMuted, (New-Object System.Drawing.RectangleF(0, ($y + 4), ($cw - $m), 24)), $right)

            $by = $y + [int]($bv.FontTitle.Height * 1.25)
            $bhgt = 18
            $bw = $cw - (2 * $m)
            $g.FillRectangle($bTrack, $m, $by, $bw, $bhgt)

            if ($bv.Indeterminate) {
                # Smooth sliding Gold -> Berry pulse bar so user always sees live activity
                $segW = [Math]::Max(80, [int]($bw * 0.28))
                $travel = $bw + $segW
                $pos = [int](($bv.ShimmerPos * $travel) - $segW)
                $x0 = [Math]::Max($m, ($m + $pos))
                $x1 = [Math]::Min(($m + $bw), ($m + $pos + $segW))
                if ($x1 - $x0 -gt 2) {
                    $gRect = New-Object System.Drawing.Rectangle(($m + $pos), $by, $segW, $bhgt)
                    $fb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($gRect, $tCol.Gold, $tCol.Berry, 0.0)
                    $prevClip = $g.Clip
                    try {
                        $g.SetClip((New-Object System.Drawing.Rectangle($m, $by, $bw, $bhgt)))
                        $g.FillRectangle($fb, $x0, $by, ($x1 - $x0), $bhgt)
                    } finally {
                        $g.Clip = $prevClip
                        $fb.Dispose()
                    }
                }
            } else {
                $fw = [int]($bw * [Math]::Max(0.0, [Math]::Min(1.0, $bv.DisplayFrac)))
                if ($fw -gt 2) {
                    $fillRect = New-Object System.Drawing.Rectangle($m, $by, $fw, $bhgt)
                    $fb = if ($bv.DoneSeen) {
                        New-Object System.Drawing.Drawing2D.LinearGradientBrush($fillRect, $tCol.Gold, $tCol.Ok, 0.0)
                    } else {
                        New-Object System.Drawing.Drawing2D.LinearGradientBrush($fillRect, $tCol.Gold, $tCol.Berry, 0.0)
                    }
                    try { $g.FillRectangle($fb, $fillRect) } finally { $fb.Dispose() }
                }
            }
            $g.DrawRectangle($pBorder, $m, $by, $bw, $bhgt)

            $ty = $by + $bhgt + 11
            $statusDisp = $bv.Status
            if ($bv.Indeterminate) {
                $dots = "." * (([int][Math]::Floor($bv.TickCount / 4) % 3) + 1)
                $statusDisp = $bv.PhaseBase.TrimEnd('.') + $dots
            }
            $g.DrawString($statusDisp, $bv.FontText, $bInk, (New-Object System.Drawing.RectangleF($m, $ty, ($bw - 110), 22)))
            $g.DrawString($bv.DetailNote, $bv.FontText, $bMuted, (New-Object System.Drawing.RectangleF($m, ($ty + 23), ($bw - 110), 22)))
            if ($si) {
                $noteBrush = if ($si.IsWarn) { $bWarn } else { $bOk }
                $g.DrawString($si.Note, $bv.FontText, $noteBrush, (New-Object System.Drawing.RectangleF($m, ($ty + 50), $bw, 24)))
            }
            $pctBrush = if ($bv.DoneSeen) { $bOk } else { $bGold }
            $g.DrawString($bv.Pct, $bv.FontPct, $pctBrush, (New-Object System.Drawing.RectangleF(0, ($ty - 1), ($cw - $m), ($bv.FontPct.Height * 1.35))), $right)
        } finally {
            $right.Dispose(); $pBorder.Dispose(); $bTrack.Dispose(); $bWarn.Dispose(); $bOk.Dispose(); $bGold.Dispose(); $bMuted.Dispose(); $bInk.Dispose()
        }
    })

    $canvas.Add_MouseClick({
        param($s, $e)
        if ($script:bv.Slides.Count -lt 2) { return }
        if ($e.Y -gt ($s.ClientSize.Height - $script:bv.Strip)) { return }
        $delta = if ($e.X -lt ($s.ClientSize.Width / 2)) { -1 } else { 1 }
        $script:bv.At = ($script:bv.At + $delta + $script:bv.Slides.Count) % $script:bv.Slides.Count
        $script:bv.Canvas.Invalidate()
    })

    $rotate = New-Object System.Windows.Forms.Timer
    $rotate.Interval = 8000
    $rotate.Add_Tick({
        if ($script:bv.Slides -and $script:bv.Slides.Count -gt 1) {
            $script:bv.At = ($script:bv.At + 1) % $script:bv.Slides.Count
            $script:bv.Canvas.Invalidate()
        }
    })
    $script:bv.Rotate = $rotate

    $poll = New-Object System.Windows.Forms.Timer
    $poll.Interval = 80
    $poll.Add_Tick({ Update-BuildView })
    $script:bv.Poll = $poll

    $Parent.SuspendLayout()
    try {
        foreach ($ctrl in @($Parent.Controls)) {
            if ($ctrl -and $ctrl -ne $canvas -and $ctrl.Visible) {
                $script:bv.HiddenSiblings.Add($ctrl)
                $ctrl.Visible = $false
            }
        }
        $Parent.Controls.Add($canvas)
        $canvas.BringToFront()
    } finally {
        $Parent.ResumeLayout($true)
    }
    $btnCancel.Location = New-Object System.Drawing.Point(([Math]::Max(16, ($canvas.ClientSize.Width - $btnCancel.Width - 20))), 16)
    $btnCancel.BringToFront()
    $rotate.Start()
    $poll.Start()
}

function Update-BuildView {
    $bv = $script:bv
    if (-not $bv -or $bv.Ended -or -not $bv.Canvas) { return }
    $bv.TickCount++

    $gotLines = New-Object System.Collections.Generic.List[string]
    try {
        if ($bv.LinePump) {
            $drained = $bv.LinePump.DrainAll()
            if ($drained -and $drained.Length -gt 0) {
                foreach ($dl in $drained) { $gotLines.Add($dl) }
            }
        }
        if ($gotLines.Count -eq 0 -and $bv.File -and (Test-Path -LiteralPath $bv.File -PathType Leaf)) {
            $fs = [System.IO.File]::Open($bv.File, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs)
            try { $raw = $sr.ReadToEnd() } finally { $sr.Dispose(); $fs.Dispose() }
            $fLines = @($raw -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($fLines.Count -gt 0) {
                $last = $fLines[$fLines.Count - 1]
                if ($last -ne $bv.LastFileLine) {
                    $bv.LastFileLine = $last
                    $gotLines.Add($last)
                }
            }
        }
    } catch {}

    foreach ($ln in $gotLines) {
        if ($bv.LogWriter) {
            try { $bv.LogWriter.WriteLine($ln) } catch {}
        }
        $parsed = Parse-PrecompileProgressLine $ln
        if ($parsed) { Apply-BcPrecompileEvent $parsed }
    }

    # Advance shimmer or smoothly ease bar fill
    if ($bv.Indeterminate) {
        $bv.ShimmerPos = ($bv.ShimmerPos + 0.032)
        if ($bv.ShimmerPos -gt 1.0) { $bv.ShimmerPos -= 1.0 }
    } else {
        $diff = $bv.Fraction - $bv.DisplayFrac
        if ([Math]::Abs($diff) -lt 0.002) {
            $bv.DisplayFrac = $bv.Fraction
        } else {
            $bv.DisplayFrac += ($diff * 0.35)
        }
    }

    # Repaint only the bottom telemetry strip for minimal CPU overhead
    $ch = $bv.Canvas.ClientSize.Height
    $cw = $bv.Canvas.ClientSize.Width
    $stripY = [Math]::Max(0, ($ch - $bv.Strip - 4))
    $bv.Canvas.Invalidate((New-Object System.Drawing.Rectangle(0, $stripY, $cw, ($ch - $stripY))))

    $alive = $true
    if ($bv.IsAlive) {
        try { $alive = [bool](& $bv.IsAlive) } catch { $alive = $false }
    }

    if (-not $alive) {
        # Wait briefly for async stdout/stderr EOF and drain all trailing lines
        if ($bv.LinePump) {
            try {
                $dw = [System.Diagnostics.Stopwatch]::StartNew()
                while ((-not $bv.LinePump.OutDone -or -not $bv.LinePump.ErrDone) -and $dw.ElapsedMilliseconds -lt 500) {
                    Start-Sleep -Milliseconds 15
                }
                foreach ($dl in $bv.LinePump.DrainAll()) {
                    if ($bv.LogWriter) { try { $bv.LogWriter.WriteLine($dl) } catch {} }
                    $parsed = Parse-PrecompileProgressLine $dl
                    if ($parsed) { Apply-BcPrecompileEvent $parsed }
                }
            } catch {}
        }
        $bv.Ended = $true
        $bv.Poll.Stop()
        $bv.Watch.Stop()
        $script:bvLastResult = [PSCustomObject]@{
            Summary    = $bv.Summary
            LastError  = $bv.LastError
            ElapsedSec = $bv.Watch.Elapsed.TotalSeconds
            LogFile    = $bv.LogFile
        }
        if ($bv.DoneSeen -or ($bv.Fraction -ge 0.99 -and -not $bv.LastError) -or ($bv.PlanSeen -and $bv.ToCompile -eq 0 -and -not $bv.LastError)) {
            $bv.Indeterminate = $false
            $bv.DoneSeen = $true
            $bv.Fraction = 1.0
            $bv.DisplayFrac = 1.0
            $bv.Pct = "100%"
            $bv.Canvas.Invalidate()
            if ($bv.OnComplete) { & $bv.OnComplete }
        } elseif ($bv.OnFail) {
            & $bv.OnFail
        }
    }
}

function Close-BuildView {
    $bv = $script:bv
    if (-not $bv -or -not $bv.Canvas) { return }
    try { if ($bv.Poll) { $bv.Poll.Stop(); $bv.Poll.Dispose() } } catch {}
    try { if ($bv.Rotate) { $bv.Rotate.Stop(); $bv.Rotate.Dispose() } } catch {}
    try { if ($bv.LogWriter) { $bv.LogWriter.Flush(); $bv.LogWriter.Dispose() } } catch {}
    try { if ($bv.LinePump) { $bv.LinePump.Dispose() } } catch {}
    try {
        $par = if ($bv.Canvas.Parent) { $bv.Canvas.Parent } else { $bv.Parent }
        if ($par -and -not $par.IsDisposed) {
            $par.SuspendLayout()
            try {
                if ($bv.Canvas.Parent) { $par.Controls.Remove($bv.Canvas) }
                if ($bv.HiddenSiblings) {
                    foreach ($ctrl in $bv.HiddenSiblings) {
                        try {
                            if ($ctrl -and -not $ctrl.IsDisposed) { $ctrl.Visible = $true }
                        } catch {}
                    }
                }
            } finally {
                $par.ResumeLayout($true)
            }
        }
        $bv.Canvas.Dispose()
    } catch {}
    foreach ($k in @($bv.Scaled.Keys)) {
        try { if ($bv.Scaled[$k] -is [System.Drawing.Image]) { $bv.Scaled[$k].Dispose() } } catch {}
    }
    foreach ($k in @($bv.Loaded.Keys)) {
        try { if ($bv.Loaded[$k] -is [System.Drawing.Image]) { $bv.Loaded[$k].Dispose() } } catch {}
    }
    $script:bv = @{}
}
