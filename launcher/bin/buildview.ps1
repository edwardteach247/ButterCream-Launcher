# ButterCreme Embedded Precompile Progress View (launcher\bin\buildview.ps1)
# Adapted from larp-more-better / Frontier Launcher (GPL-3.0-or-later) and styled strictly
# in the official ButterCreme Whipped Buttercreme & Berry Espresso palette:
#   Canvas #120E0C | Elevated #1B1512 | Interactive #261E19 | Selected #30241D
#   Gold #F4C97A   | Berry #F06E9C    | Vanilla #FFF5E4     | Ink on Gold #1A110C

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue

$script:BcBvTheme = @{
    Bg        = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C Dark Espresso
    Elevated  = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512 Mocha Roast
    Surface   = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19 Cocoa Velvet
    Selected  = [System.Drawing.Color]::FromArgb(48, 36, 29)     # #30241D Warm Selected Cocoa
    Border    = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129 Toasted Cocoa
    BorderHi  = [System.Drawing.Color]::FromArgb(102, 81, 66)    # #665142 Caramel Edge
    Gold      = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A Whipped Buttercreme Gold
    Cream     = [System.Drawing.Color]::FromArgb(255, 222, 158)  # #FFDE9E Warm Vanilla Cream
    Berry     = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C Berry Frosting Rose
    BerryDeep = [System.Drawing.Color]::FromArgb(200, 75, 122)   # #C84B7A Raspberry Glaze
    Ink       = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4 Vanilla Frosting
    Muted     = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6 Warm Oat
    InkOnGold = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C Deep Espresso Ink
    Ok        = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8 Mint Cream
}

$script:bv = @{}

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
    $bmp = New-Object System.Drawing.Bitmap($W, $H)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

        # Warm Espresso radial-like vertical gradient background
        $bgRect = New-Object System.Drawing.Rectangle(0, 0, $W, $H)
        $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, $t.Bg, $t.Selected, 90.0)
        try { $g.FillRectangle($bgBrush, $bgRect) } finally { $bgBrush.Dispose() }

        # Signature 3px dual-stop top bar (#F4C97A -> #F06E9C)
        $barRect = New-Object System.Drawing.Rectangle(0, 0, $W, 3)
        $barBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($barRect, $t.Gold, $t.Berry, 0.0)
        try { $g.FillRectangle($barBrush, $barRect) } finally { $barBrush.Dispose() }

        # Subtle architectural espresso grid in lower third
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

        # Soft whipped-gold & berry ambient glow behind the emblem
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

        # Draw centered ButterCreme Cupcake emblem if helper exists in launcher scope, else clean badge ring
        $emSize = [float]([Math]::Min($W, $H) * 0.28)
        if (Get-Command Draw-ButterCremeCupcake -ErrorAction SilentlyContinue) {
            Draw-ButterCremeCupcake -G $g -X ($gcx - ($emSize / 2.0)) -Y ($gcy - ($emSize / 2.0)) -Size $emSize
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
        $titleFont = New-BcBuildFont ([single]([Math]::Max(20, $H * 0.055))) ([System.Drawing.FontStyle]::Bold) -Pixels
        $subFont = New-BcBuildFont ([single]([Math]::Max(12, $H * 0.026))) ([System.Drawing.FontStyle]::Regular) -Pixels
        $bInk = New-Object System.Drawing.SolidBrush($t.Ink)
        $bGold = New-Object System.Drawing.SolidBrush($t.Gold)
        try {
            $ty = [int]($gcy + ($emSize * 0.56))
            $g.DrawString("BUTTERCREME FULLNATIVE", $titleFont, $bInk, (New-Object System.Drawing.RectangleF(0, $ty, $W, ($titleFont.Height * 1.4))), $fmt)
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
    $slides.Add(@((New-BcBuildHeroBitmap $W $H), "ButterCreme Shader Precompiler"))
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

function Get-BcBuildSlideImage([int]$Idx) {
    $bv = $script:bv
    if ($bv.Loaded.ContainsKey($Idx)) { return $bv.Loaded[$Idx] }
    $src = $bv.Slides[$Idx][0]
    if ($src -is [System.Drawing.Image]) {
        $bv.Loaded[$Idx] = $src
        return $src
    }
    try {
        $img = [System.Drawing.Image]::FromFile([string]$src)
        $bv.Loaded[$Idx] = $img
        return $img
    } catch {
        return $bv.Slides[0][0]
    }
}

function Parse-PrecompileProgressLine([string]$Line) {
    # Supports both tab-delimited LARP_PRECOMPILE_PROGRESS (`what\tdone\ttotal\trate\teta_sec`)
    # and stdout progress lines (`1234 / 5678 ...` or `45%` / `45.2%`).
    if ([string]::IsNullOrWhiteSpace($Line)) { return $null }
    $tr = $Line.Trim()
    if ($tr -ieq "game" -or $tr -ieq "done") {
        return [PSCustomObject]@{ Kind = "done"; Done = 1; Total = 1; Fraction = 1.0; Rate = ""; EtaSec = 0; Label = "Precompilation complete!" }
    }
    if ($tr -ieq "check") {
        return [PSCustomObject]@{ Kind = "check"; Done = 0; Total = 0; Fraction = 0.0; Rate = ""; EtaSec = 0; Label = "Checking pipeline catalog..." }
    }
    if ($tr -match "`t") {
        $f = $tr -split "`t"
        $what = $f[0].Trim()
        if ($what -ieq "game" -or $what -ieq "done") {
            return [PSCustomObject]@{ Kind = "done"; Done = 1; Total = 1; Fraction = 1.0; Rate = ""; EtaSec = 0; Label = "Precompilation complete!" }
        }
        if ($what -ieq "check") {
            return [PSCustomObject]@{ Kind = "check"; Done = 0; Total = 0; Fraction = 0.0; Rate = ""; EtaSec = 0; Label = "Checking pipeline catalog..." }
        }
        if ($f.Count -ge 3 -and ($f[1] -match '^\d+$') -and ($f[2] -match '^\d+$') -and [int]$f[2] -gt 0) {
            $d = [double]$f[1]; $tot = [double]$f[2]
            $rate = if ($f.Count -ge 4) { $f[3].Trim() } else { "" }
            $eta = if ($f.Count -ge 5 -and $f[4] -match '^\d+$') { [int]$f[4] } else { -1 }
            $frac = [Math]::Max(0.0, [Math]::Min(1.0, ($d / $tot)))
            $etaTxt = if ($eta -ge 0) { (" | {0}:{1:00} left" -f [int][Math]::Floor($eta / 60), ($eta % 60)) } else { "" }
            $rateTxt = if ($rate) { " | $rate/s" } else { "" }
            return [PSCustomObject]@{
                Kind     = "progress"
                Done     = [int]$d
                Total    = [int]$tot
                Fraction = $frac
                Rate     = $rate
                EtaSec   = $eta
                Label    = ("{0:N0} of {1:N0} {2}{3}{4}" -f $d, $tot, $what, $rateTxt, $etaTxt)
            }
        }
    }
    if ($tr -match '(\d+)\s*/\s*(\d+)') {
        $d = [double]$Matches[1]; $tot = [double]$Matches[2]
        if ($tot -gt 0) {
            $frac = [Math]::Max(0.0, [Math]::Min(1.0, ($d / $tot)))
            return [PSCustomObject]@{
                Kind     = "progress"
                Done     = [int]$d
                Total    = [int]$tot
                Fraction = $frac
                Rate     = ""
                EtaSec   = -1
                Label    = ("{0:N0} / {1:N0} pipelines compiled" -f $d, $tot)
            }
        }
    }
    if ($tr -match '(\d+(?:\.\d+)?)%') {
        $pct = [double]$Matches[1]
        $frac = [Math]::Max(0.0, [Math]::Min(1.0, ($pct / 100.0)))
        return [PSCustomObject]@{
            Kind     = "progress"
            Done     = [int]$pct
            Total    = 100
            Fraction = $frac
            Rate     = ""
            EtaSec   = -1
            Label    = $tr
        }
    }
    return $null
}

function Show-BuildView {
    param(
        [Parameter(Mandatory = $true)]$Parent,
        [string]$ProgressFile = "",
        [string]$RootDir = "",
        [scriptblock]$OnComplete = $null,
        [scriptblock]$IsAlive = $null,
        [scriptblock]$OnCancel = $null,
        [scriptblock]$OnFail = $null
    )
    $t = $script:BcBvTheme
    $w = [Math]::Max(640, $Parent.ClientSize.Width)
    $h = [Math]::Max(360, $Parent.ClientSize.Height)

    $canvas = New-Object System.Windows.Forms.Panel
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

    $script:bv = @{
        Canvas     = $canvas
        W          = $w
        H          = $h
        At         = 0
        Fraction   = 0.0
        Status     = "Preparing shader & pipeline precompilation..."
        SubStatus  = "Wait for 100% completion for smooth, stutter-free gameplay."
        Pct        = "0%"
        Slides     = (Get-BcBuildSlides -W $w -H $h -RootDir $RootDir)
        Loaded     = @{}
        File       = $ProgressFile
        OnComplete = $OnComplete
        IsAlive    = $IsAlive
        OnCancel   = $OnCancel
        OnFail     = $OnFail
        Ended      = $false
        FontTitle  = (New-BcBuildFont ([single]([Math]::Max(16, $h * 0.032))) ([System.Drawing.FontStyle]::Bold) -Pixels)
        FontText   = (New-Object System.Drawing.Font("Segoe UI", [single]([Math]::Max(11, $h * 0.020)), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel))
        FontPct    = (New-BcBuildFont ([single]([Math]::Max(18, $h * 0.036))) ([System.Drawing.FontStyle]::Bold) -Pixels)
        Strip      = [int]([Math]::Max(116, $h * 0.22))
    }

    $canvas.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $tCol = $script:BcBvTheme
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $cw = $s.ClientSize.Width; $ch = $s.ClientSize.Height

        $img = Get-BcBuildSlideImage $script:bv.At
        if ($img) {
            $fit = [Math]::Min($cw / [double]$img.Width, $ch / [double]$img.Height)
            $iw = [single]($img.Width * $fit); $ih = [single]($img.Height * $fit)
            $g.DrawImage($img, [single](($cw - $iw) / 2), [single](($ch - $ih) / 2), $iw, $ih)
        }

        # Bottom Espresso telemetry strip with #F4C97A -> #F06E9C shader compile bar
        $stripY = $ch - $script:bv.Strip
        $bandRect = New-Object System.Drawing.Rectangle(0, ($stripY - 28), $cw, ($script:bv.Strip + 28))
        $band = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $bandRect,
            [System.Drawing.Color]::FromArgb(0, 18, 14, 12),
            [System.Drawing.Color]::FromArgb(245, 18, 14, 12),
            90.0
        )
        try { $g.FillRectangle($band, $bandRect) } finally { $band.Dispose() }

        $m = 28
        $y = $stripY + 8
        $bInk = New-Object System.Drawing.SolidBrush($tCol.Ink)
        $bMuted = New-Object System.Drawing.SolidBrush($tCol.Muted)
        $bGold = New-Object System.Drawing.SolidBrush($tCol.Gold)
        $bTrack = New-Object System.Drawing.SolidBrush($tCol.Surface)
        $pBorder = New-Object System.Drawing.Pen($tCol.BorderHi, 1)
        $right = New-Object System.Drawing.StringFormat
        $right.Alignment = [System.Drawing.StringAlignment]::Far
        try {
            $g.DrawString("PRECOMPILING BUTTERCREME SHADERS & PIPELINES", $script:bv.FontTitle, $bInk, $m, $y)
            $slideInfo = "$($script:bv.At + 1) / $($script:bv.Slides.Count)  (Click image to cycle)"
            if ($script:bv.Slides.Count -gt 1) {
                $g.DrawString($slideInfo, $script:bv.FontText, $bMuted, (New-Object System.Drawing.RectangleF(0, ($y + 4), ($cw - $m), 24)), $right)
            }

            $by = $y + [int]($script:bv.FontTitle.Height * 1.25)
            $bhgt = 16
            $bw = $cw - (2 * $m)
            $g.FillRectangle($bTrack, $m, $by, $bw, $bhgt)
            $fw = [int]($bw * [Math]::Max(0.0, [Math]::Min(1.0, $script:bv.Fraction)))
            if ($fw -gt 2) {
                $fillRect = New-Object System.Drawing.Rectangle($m, $by, $fw, $bhgt)
                $fb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($fillRect, $tCol.Gold, $tCol.Berry, 0.0)
                try { $g.FillRectangle($fb, $fillRect) } finally { $fb.Dispose() }
            }
            $g.DrawRectangle($pBorder, $m, $by, $bw, $bhgt)

            $ty = $by + $bhgt + 10
            $g.DrawString($script:bv.Status, $script:bv.FontText, $bInk, $m, $ty)
            $g.DrawString($script:bv.SubStatus, $script:bv.FontText, $bMuted, $m, ($ty + 22))
            $g.DrawString($script:bv.Pct, $script:bv.FontPct, $bGold, (New-Object System.Drawing.RectangleF(0, ($ty - 2), ($cw - $m), ($script:bv.FontPct.Height * 1.3))), $right)
        } finally {
            $right.Dispose(); $pBorder.Dispose(); $bTrack.Dispose(); $bGold.Dispose(); $bMuted.Dispose(); $bInk.Dispose()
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
    $poll.Interval = 250
    $poll.Add_Tick({ Update-BuildView })
    $script:bv.Poll = $poll

    $Parent.Controls.Add($canvas)
    $canvas.BringToFront()
    $rotate.Start()
    $poll.Start()
}

function Update-BuildView {
    $bv = $script:bv
    if (-not $bv -or $bv.Ended -or -not $bv.Canvas) { return }
    try {
        if ($bv.File -and (Test-Path -LiteralPath $bv.File -PathType Leaf)) {
            $raw = [System.IO.File]::ReadAllText($bv.File)
            $lines = @($raw -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            if ($lines.Count -gt 0) {
                $lastLine = $lines[$lines.Count - 1]
                $parsed = Parse-PrecompileProgressLine $lastLine
                if ($parsed) {
                    if ($parsed.Kind -eq "done") {
                        $bv.Ended = $true; $bv.Poll.Stop()
                        $bv.Fraction = 1.0; $bv.Pct = "100%"; $bv.Status = $parsed.Label
                        $bv.Canvas.Invalidate()
                        if ($bv.OnComplete) { & $bv.OnComplete }
                        return
                    }
                    $bv.Fraction = $parsed.Fraction
                    $bv.Status = $parsed.Label
                    $bv.Pct = ("{0:0}%" -f (100.0 * $bv.Fraction))
                    $bv.Canvas.Invalidate()
                } else {
                    $bv.Status = $lastLine.Trim()
                    $bv.Canvas.Invalidate()
                }
            }
        }
    } catch {}
    if ($bv.IsAlive -and -not (& $bv.IsAlive)) {
        $bv.Ended = $true; $bv.Poll.Stop()
        if ($bv.Fraction -ge 0.99) {
            $bv.Fraction = 1.0; $bv.Pct = "100%"; $bv.Status = "Precompilation finished!"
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
    try {
        if ($bv.Canvas.Parent) { $bv.Canvas.Parent.Controls.Remove($bv.Canvas) }
        $bv.Canvas.Dispose()
    } catch {}
    foreach ($k in @($bv.Loaded.Keys)) {
        try { if ($bv.Loaded[$k] -is [System.Drawing.Image]) { $bv.Loaded[$k].Dispose() } } catch {}
    }
    $script:bv = @{}
}
