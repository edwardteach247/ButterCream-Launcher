# ButterCream First-Time Boot Splash & Easy Mode Setup Wizard
# Modular UI layer for ButterCream-Launcher (Whipped ButterCream & Berry Espresso palette).
# Zero external image dependencies; all geometric artwork and icons are GDI+ vector rendered.

$script:BcEasyTheme = @{
    Bg         = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C
    BgMid      = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512
    Card       = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512
    CardSel    = [System.Drawing.Color]::FromArgb(48, 36, 29)     # #30241D
    Surface    = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19
    SurfaceHi  = [System.Drawing.Color]::FromArgb(52, 41, 34)     # #342922
    Border     = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129
    BorderHi   = [System.Drawing.Color]::FromArgb(102, 81, 66)    # #665142
    Gold       = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A
    GoldBright = [System.Drawing.Color]::FromArgb(255, 222, 158)  # #FFDE9E
    Berry      = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C
    BerryDeep  = [System.Drawing.Color]::FromArgb(200, 75, 122)   # #C84B7A
    Ink        = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4
    InkOnGold  = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C
    Muted      = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6
    Subtle     = [System.Drawing.Color]::FromArgb(140, 120, 104)  # #8C7868
    Ok         = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8
    OkBg       = [System.Drawing.Color]::FromArgb(22, 50, 38)
    Warn       = [System.Drawing.Color]::FromArgb(245, 185, 66)   # #F5B942
    WarnBg     = [System.Drawing.Color]::FromArgb(56, 38, 18)
    Danger     = [System.Drawing.Color]::FromArgb(242, 109, 125)  # #F26D7D
    DangerBg   = [System.Drawing.Color]::FromArgb(58, 24, 30)
}

$script:easyState = $null

function Get-BestFittingPresetForVram {
    <#
    .SYNOPSIS
      Selects the highest-VRAM user-facing preset whose estimated VRAM does not exceed GpuVramGb.
      Pure helper (accepts optional -PresetVramMap for deterministic unit testing).
    #>
    param(
        [double]$GpuVramGb = 0.0,
        $GpuInfo = $null,
        [object[]]$PresetDefs = @(),
        [hashtable]$PresetVramMap = $null,
        [switch]$ShowBenchMaxFps
    )
    $isUma = $false
    $isLegacyNv = $false
    if ($GpuInfo) {
        $gName = if ($GpuInfo.PSObject.Properties['Name'] -and $GpuInfo.Name) { [string]$GpuInfo.Name } else { "" }
        if ($gName -match '(?i)\b(radeon\s+graphics|radeon\(tm\)\s+8\d{2}m|780m|760m|8060s|8050s|8040s|strix\s+halo|z1\s+extreme|z2\s+extreme|ryzen\s+ai|vega\s+\d+|uhd|iris\s+xe|arc\s+\d{3}v)\b') {
            $isUma = $true
        }
        if ($GpuInfo.PSObject.Properties['IsNonRtxNvidia'] -and [bool]$GpuInfo.IsNonRtxNvidia) { $isLegacyNv = $true }
        if ($GpuInfo.PSObject.Properties['LegacyCompat'] -and $GpuInfo.LegacyCompat -and $GpuInfo.LegacyCompat.PSObject.Properties['Applies'] -and [bool]$GpuInfo.LegacyCompat.Applies) {
            $isLegacyNv = $true
        }
    }

    $emptyOv = [PSCustomObject]@{
        resolution = "default"; keptMipsMb = "auto"; drawScale = 100; crowdDensity = 100; trafficDensity = 100
        streamBudgetMb = 0; compact8GbAmd = $false; compact6Gb = $false
    }

    # Canonical lowest -> highest progression for Easy Mode (excludes unlocked 'ingame')
    $defaultOrder = @("vram4gb", "uma", "gtx1080", "maxfps", "performance", "seriess", "balanced", "seriesx", "ps5pro", "ultra", "maxsettings")
    $defMap = @{}
    foreach ($pd in @($PresetDefs)) {
        if ($pd -and $pd.Id) { $defMap[[string]$pd.Id] = $pd }
    }

    $candidates = New-Object System.Collections.Generic.List[object]
    $tierIdx = 0
    foreach ($presetKey in $defaultOrder) {
        if ($presetKey -eq "maxfps" -and -not $ShowBenchMaxFps) { continue }
        if ($presetKey -eq "uma" -and -not $isUma) { continue }
        if ($presetKey -eq "gtx1080" -and -not $isLegacyNv) { continue }

        $estGb = 0.0
        $sev = "ok"
        if ($PresetVramMap -and $PresetVramMap.ContainsKey($presetKey)) {
            $estGb = [double]$PresetVramMap[$presetKey]
        } elseif (Get-Command Get-PresetVramEstimate -ErrorAction SilentlyContinue) {
            $ve = Get-PresetVramEstimate -PresetId $presetKey -GpuVramGb $GpuVramGb -OverridesObj $emptyOv -InGameMap @{} -SkipRecLookup
            if ($ve) {
                $estGb = [double]$ve.TotalGb
                $sev = [string]$ve.Severity
            }
        } else {
            continue
        }

        if ($GpuVramGb -gt 0) {
            if ($PresetVramMap) {
                $fits = ($estGb -le ($GpuVramGb + 0.001))
                $sev = if ($fits) { "ok" } else { "over" }
            } else {
                $fits = ($estGb -le ($GpuVramGb + 0.001) -and $sev -ne "over")
            }
        } else {
            $fits = $true
        }

        $pdObj = if ($defMap.ContainsKey($presetKey)) { $defMap[$presetKey] } else { $null }
        $candidates.Add([PSCustomObject]@{
            Id          = $presetKey
            Tier        = $tierIdx
            Title       = if ($pdObj) { [string]$pdObj.Title } else { $presetKey }
            ShortTitle  = switch ($presetKey) {
                "vram4gb"     { "3-4 GB Ultra-Low" }
                "uma"         { "UMA Auto" }
                "gtx1080"     { "GTX 1080 1080p" }
                "maxfps"      { "Max FPS" }
                "performance" { "Performance" }
                "seriess"     { "Series S" }
                "balanced"    { "Balanced 1440p" }
                "seriesx"     { "Series X" }
                "ps5pro"      { "PS5 Pro Look" }
                "ultra"       { "Ultra (1440p->4K)" }
                "maxsettings" { "Max Settings (4K)" }
                default       { if ($pdObj) { [string]$pdObj.Title } else { $presetKey } }
            }
            Desc        = if ($pdObj) { [string]$pdObj.Desc } else { "" }
            EstGb       = [Math]::Round($estGb, 1)
            Fits        = $fits
            Severity    = $sev
            Recommended = $false
        })
        $tierIdx++
    }

    $recId = "seriess"
    if ($candidates.Count -gt 0) {
        if ($GpuVramGb -le 0) {
            $hasSs = @($candidates | Where-Object { $_.Id -eq "seriess" })
            $recId = if ($hasSs.Count -gt 0) { "seriess" } else { [string]$candidates[0].Id }
        } else {
            $fitting = @($candidates | Where-Object { $_.Fits })
            if ($fitting.Count -gt 0) {
                # Highest VRAM preset that does not exceed the GPU limit (tie-break: higher tier index)
                $best = $fitting | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $true }, @{ Expression = { $_.Tier }; Descending = $true } | Select-Object -First 1
                $recId = [string]$best.Id
            } else {
                $lowest = $candidates | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $false }, @{ Expression = { $_.Tier }; Descending = $false } | Select-Object -First 1
                $recId = [string]$lowest.Id
            }
        }
        foreach ($c in $candidates) {
            if ($c.Id -eq $recId) { $c.Recommended = $true }
        }
    }

    return [PSCustomObject]@{
        RecommendedId = $recId
        GpuVramGb     = $GpuVramGb
        Presets       = @($candidates | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $false }, @{ Expression = { $_.Tier }; Descending = $false })
    }
}

function New-BcEasyBackdropBitmap {
    param(
        [int]$Width = 1240,
        [int]$Height = 860,
        [switch]$SparseSplash
    )
    $w = [Math]::Max(640, $Width)
    $h = [Math]::Max(480, $Height)
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $t = $script:BcEasyTheme

        # Calm vertical gradient base (follows active theme palette)
        $bgRect = New-Object System.Drawing.Rectangle(0, 0, $w, $h)
        $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, $t.Bg, $t.BgMid, 90.0)
        try { $g.FillRectangle($bgBrush, $bgRect) } finally { $bgBrush.Dispose() }

        $isLightBg = ((0.299 * $t.Bg.R) + (0.587 * $t.Bg.G) + (0.114 * $t.Bg.B)) -gt 140
        $gA = if ($isLightBg) { if ($SparseSplash) { 30 } else { 22 } } else { if ($SparseSplash) { 30 } else { 20 } }
        $gB = if ($isLightBg) { 20 } else { 20 }
        $latA1 = if ($isLightBg) { 20 } else { if ($SparseSplash) { 16 } else { 13 } }
        $latA2 = if ($isLightBg) { 14 } else { if ($SparseSplash) { 11 } else { 9 } }

        # Soft ambient radial glow behind center (welcome) or top-right (wizard pages)
        $glowPath = New-Object System.Drawing.Drawing2D.GraphicsPath
        $gx = if ($SparseSplash) { [int]($w * 0.5) - 340 } else { [int]($w * 0.72) - 380 }
        $gy = if ($SparseSplash) { [int]($h * 0.30) - 280 } else { -180 }
        $gw = if ($SparseSplash) { 680 } else { 760 }
        $gh = if ($SparseSplash) { 560 } else { 620 }
        $glowPath.AddEllipse($gx, $gy, $gw, $gh)
        $pgb = New-Object System.Drawing.Drawing2D.PathGradientBrush($glowPath)
        $pgb.CenterColor = [System.Drawing.Color]::FromArgb($gA, $t.Gold.R, $t.Gold.G, $t.Gold.B)
        $pgb.SurroundColors = @([System.Drawing.Color]::FromArgb(0, $t.Bg.R, $t.Bg.G, $t.Bg.B))
        try { $g.FillPath($pgb, $glowPath) } finally { $pgb.Dispose(); $glowPath.Dispose() }

        # Faint secondary aura on bottom-left edge for depth without clutter
        $berryPath = New-Object System.Drawing.Drawing2D.GraphicsPath
        $berryPath.AddEllipse(-220, ($h - 420), 620, 620)
        $pgb2 = New-Object System.Drawing.Drawing2D.PathGradientBrush($berryPath)
        $pgb2.CenterColor = [System.Drawing.Color]::FromArgb($gB, $t.Berry.R, $t.Berry.G, $t.Berry.B)
        $pgb2.SurroundColors = @([System.Drawing.Color]::FromArgb(0, $t.Bg.R, $t.Bg.G, $t.Bg.B))
        try { $g.FillPath($pgb2, $berryPath) } finally { $pgb2.Dispose(); $berryPath.Dispose() }

        # Subtle architectural diamond / isometric line lattice (low alpha, never busy)
        $step = 88
        $penLat = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($latA1, $t.Gold.R, $t.Gold.G, $t.Gold.B), 1.0)
        $penLat2 = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($latA2, $t.Berry.R, $t.Berry.G, $t.Berry.B), 1.0)
        try {
            $maxSpan = $w + $h
            for ($d = -$h; $d -le $maxSpan; $d += $step) {
                $g.DrawLine($penLat, $d, 0, ($d + $h), $h)
                $g.DrawLine($penLat2, $d, 0, ($d - $h), $h)
            }
        } finally {
            $penLat.Dispose()
            $penLat2.Dispose()
        }

        # Soft vignette mask over center content area so cards & splash text stay serene and legible
        $vigPath = New-Object System.Drawing.Drawing2D.GraphicsPath
        $vigPath.AddEllipse([int]($w * 0.10), [int]($h * 0.08), [int]($w * 0.80), [int]($h * 0.84))
        $vigBrush = New-Object System.Drawing.Drawing2D.PathGradientBrush($vigPath)
        $vigBrush.CenterColor = [System.Drawing.Color]::FromArgb($(if ($SparseSplash) { 120 } else { 165 }), $t.Bg.R, $t.Bg.G, $t.Bg.B)
        $vigBrush.SurroundColors = @([System.Drawing.Color]::FromArgb(0, $t.Bg.R, $t.Bg.G, $t.Bg.B))
        try { $g.FillPath($vigBrush, $vigPath) } finally { $vigBrush.Dispose(); $vigPath.Dispose() }

        # Crisp minimal geometric accent arcs & tiny rotated diamonds near flanks
        $pArcGold = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($(if ($isLightBg) { 48 } else { 36 }), $t.Gold.R, $t.Gold.G, $t.Gold.B), 1.2)
        $pArcBerry = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($(if ($isLightBg) { 38 } else { 28 }), $t.Berry.R, $t.Berry.G, $t.Berry.B), 1.2)
        $bNode = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($(if ($isLightBg) { 52 } else { 38 }), $t.Gold.R, $t.Gold.G, $t.Gold.B))
        $bNode2 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($(if ($isLightBg) { 42 } else { 32 }), $t.Berry.R, $t.Berry.G, $t.Berry.B))
        try {
            if ($SparseSplash) {
                $cx = [int]($w / 2); $cy = [int]($h * 0.24)
                $g.DrawEllipse($pArcGold, ($cx - 190), ($cy - 190), 380, 380)
                $g.DrawEllipse($pArcBerry, ($cx - 265), ($cy - 265), 530, 530)
                # Subtle rotated diamond frame around emblem zone
                $pts = @(
                    (New-Object System.Drawing.Point($cx, ($cy - 146))),
                    (New-Object System.Drawing.Point(($cx + 146), $cy)),
                    (New-Object System.Drawing.Point($cx, ($cy + 146))),
                    (New-Object System.Drawing.Point(($cx - 146), $cy))
                )
                $g.DrawPolygon($pArcGold, $pts)
            } else {
                # Asymmetric geometric flank arcs keeping the center clean
                $g.DrawArc($pArcGold, ($w - 340), -140, 520, 520, 95, 110)
                $g.DrawArc($pArcBerry, ($w - 280), -90, 410, 410, 100, 100)
                $g.DrawArc($pArcBerry, -210, ($h - 320), 460, 460, 265, 110)
                $g.DrawArc($pArcGold, -160, ($h - 260), 340, 340, 270, 95)
            }
            # Corner accent diamonds
            foreach ($pt in @(
                @{ X = ($w - 64); Y = 96; S = 6; B = $bNode },
                @{ X = ($w - 92); Y = 122; S = 4; B = $bNode2 },
                @{ X = 54; Y = ($h - 118); S = 6; B = $bNode2 },
                @{ X = 80; Y = ($h - 94); S = 4; B = $bNode }
            )) {
                $s = $pt.S
                $dPts = @(
                    (New-Object System.Drawing.Point($pt.X, ($pt.Y - $s))),
                    (New-Object System.Drawing.Point(($pt.X + $s), $pt.Y)),
                    (New-Object System.Drawing.Point($pt.X, ($pt.Y + $s))),
                    (New-Object System.Drawing.Point(($pt.X - $s), $pt.Y))
                )
                $g.FillPolygon($pt.B, $dPts)
            }
        } finally {
            $bNode2.Dispose(); $bNode.Dispose(); $pArcBerry.Dispose(); $pArcGold.Dispose()
        }

        # Signature 3px Whipped ButterCream Gold -> Berry Frosting Rose top bar
        $topRect = New-Object System.Drawing.Rectangle(0, 0, $w, 3)
        $topBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($topRect, $t.Gold, $t.Berry, 0.0)
        try { $g.FillRectangle($topBrush, $topRect) } finally { $topBrush.Dispose() }
    } finally {
        $g.Dispose()
    }
    return $bmp
}

function Close-BcEasyMode {
    $st = $script:easyState
    if (-not $st) { return }
    try {
        $par = $st.Parent
        if ($par -and -not $par.IsDisposed) {
            Invoke-LockedRedraw $par {
                if ($st.Host -and $st.Host.Parent) {
                    $par.Controls.Remove($st.Host)
                }
                if ($st.HiddenControls) {
                    foreach ($c in $st.HiddenControls) {
                        try { if ($c -and -not $c.IsDisposed) { $c.Visible = $true } } catch {}
                    }
                }
            }
        }
    } catch {}
    foreach ($k in @("SplashBg", "PageBg", "HeroLogo", "CornerLogo")) {
        try { if ($st[$k] -is [System.Drawing.Image]) { $st[$k].Dispose() } } catch {}
    }
    try { if ($st.Host -and -not $st.Host.IsDisposed) { $st.Host.Dispose() } } catch {}
    $script:easyState = $null
}

function New-BcEasyCupcakeBitmap([int]$Size, [switch]$WithHalo) {
    $pad = if ($WithHalo) { 28 } else { 0 }
    $total = $Size + (2 * $pad)
    $bmp = New-Object System.Drawing.Bitmap($total, $total, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $t = $script:BcEasyTheme
        if ($WithHalo) {
            $ringRect = New-Object System.Drawing.RectangleF(6, 6, ($total - 12), ($total - 12))
            $fillB = New-Object System.Drawing.Drawing2D.LinearGradientBrush($ringRect, $t.BgMid, $t.Surface, 90.0)
            $ringP = New-Object System.Drawing.Drawing2D.LinearGradientBrush($ringRect, $t.Gold, $t.Berry, 45.0)
            $pen = New-Object System.Drawing.Pen($ringP, 2.6)
            try {
                $g.FillEllipse($fillB, $ringRect)
                $g.DrawEllipse($pen, $ringRect)
            } finally {
                $pen.Dispose(); $ringP.Dispose(); $fillB.Dispose()
            }
        }
        if (Get-Command Draw-ButterCreamCupcake -ErrorAction SilentlyContinue) {
            Draw-ButterCreamCupcake $g $pad $pad $Size
        }
    } finally {
        $g.Dispose()
    }
    return $bmp
}

function Set-BcEasyButtonTone {
    param(
        $Button,
        [ValidateSet("gold", "green", "espresso", "muted")][string]$Tone
    )
    $t = $script:BcEasyTheme
    switch ($Tone) {
        "gold" {
            $Button.Tag = "gold"
            $Button.Enabled = $true
            $Button.BackColor = $t.Gold
            $Button.ForeColor = $t.InkOnGold
            $Button.FlatAppearance.BorderSize = 0
            $Button.FlatAppearance.MouseOverBackColor = $t.GoldBright
            $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
        }
        "green" {
            $Button.Tag = "green"
            $Button.Enabled = $true
            $Button.BackColor = $t.Ok
            $Button.ForeColor = $t.InkOnGold
            $Button.FlatAppearance.BorderSize = 0
            $Button.FlatAppearance.MouseOverBackColor = if ($t.ContainsKey("OkHover")) { $t.OkHover } else { [System.Drawing.Color]::FromArgb(145, 240, 190) }
            $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
        }
        "espresso" {
            $Button.Tag = "espresso"
            $Button.Enabled = $true
            $Button.BackColor = $t.Surface
            $Button.ForeColor = $t.Ink
            $Button.FlatAppearance.BorderSize = 1
            $Button.FlatAppearance.BorderColor = $t.BorderHi
            $Button.FlatAppearance.MouseOverBackColor = $t.SurfaceHi
            $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
        }
        "muted" {
            # Keep Enabled=true so WinForms FlatStyle renders crisp #8C7868 ink instead of black-on-espresso;
            # click handlers check ($this.Tag -eq "muted") and no-op cleanly.
            $Button.Tag = "muted"
            $Button.Enabled = $true
            $Button.BackColor = $t.BgMid
            $Button.ForeColor = $t.Subtle
            $Button.FlatAppearance.BorderSize = 1
            $Button.FlatAppearance.BorderColor = $t.Border
            $Button.FlatAppearance.MouseOverBackColor = $t.BgMid
            $Button.FlatAppearance.MouseDownBackColor = $t.BgMid
            $Button.Cursor = [System.Windows.Forms.Cursors]::Default
        }
    }
}

function Resolve-BcEasySaveSource($Src) {
    if (-not $Src) { return $null }
    if ($Src -is [string]) {
        $p = $Src.Trim()
        if ([string]::IsNullOrWhiteSpace($p)) { return $null }
        return [PSCustomObject]@{ Label = "Save Source"; Path = $p; SlotCount = 0; TotalBytes = 0; LatestWrite = $null; Kind = "" }
    }
    # Check real Find-PriorInstalls properties first (SavesDir / Label / StorageDir / InstallRoot)
    $pathVal = ""
    foreach ($prop in @("SavesDir", "SavesPath", "RootPath", "InstallRoot")) {
        if ($Src.PSObject.Properties[$prop] -and -not [string]::IsNullOrWhiteSpace([string]$Src.$prop)) {
            $pathVal = ([string]$Src.$prop).Trim()
            break
        }
    }
    if ([string]::IsNullOrWhiteSpace($pathVal)) { return $null }
    $label = ""
    foreach ($prop in @("Label", "Source", "Hint")) {
        if ($Src.PSObject.Properties[$prop] -and -not [string]::IsNullOrWhiteSpace([string]$Src.$prop)) {
            $label = ([string]$Src.$prop).Trim()
            break
        }
    }
    if (-not $label) { $label = "Save Source" }
    $slotCnt = if ($Src.PSObject.Properties['SlotCount'] -and $null -ne $Src.SlotCount) { [int]$Src.SlotCount } else { 0 }
    $totBytes = if ($Src.PSObject.Properties['TotalBytes'] -and $null -ne $Src.TotalBytes) { [int64]$Src.TotalBytes } else { 0 }
    $latestDt = $null
    if ($Src.PSObject.Properties['LatestWrite'] -and $Src.LatestWrite) {
        try {
            $candDt = [datetime]$Src.LatestWrite
            if ($candDt.Year -ge 2000) { $latestDt = $candDt }
        } catch {}
    }
    $kind = if ($Src.PSObject.Properties['Kind'] -and $Src.Kind) { [string]$Src.Kind } else { "" }
    $metaLine = if ($Src.PSObject.Properties['MetaSummary'] -and $Src.MetaSummary) { [string]$Src.MetaSummary } else { "" }
    if (-not $metaLine -and (Get-Command Get-LatestSaveInfo -ErrorAction SilentlyContinue) -and (Test-Path -LiteralPath $pathVal -PathType Container)) {
        try {
            $li = Get-LatestSaveInfo $pathVal
            if ($li) {
                $metaLine = [string]$li.SummaryLine
                if ($slotCnt -le 0) { $slotCnt = [int]$li.SlotCount }
            }
        } catch {}
    }
    if (-not $metaLine -and $latestDt) {
        $metaLine = "Last saved " + $latestDt.ToString("MMM d, yyyy h:mm tt")
    }
    return [PSCustomObject]@{
        Label       = $label
        Path        = $pathVal
        SlotCount   = $slotCnt
        TotalBytes  = $totBytes
        LatestWrite = $latestDt
        Kind        = $kind
        MetaLine    = $metaLine
    }
}

function Update-BcEasyStepPills([string]$ActiveStep) {
    $st = $script:easyState
    if (-not $st -or -not $st.StepPills) { return }
    $t = $script:BcEasyTheme
    $order = @("essentials", "saves", "presets", "upgrades", "ready")
    $actIdx = [array]::IndexOf($order, $ActiveStep)
    for ($i = 0; $i -lt $order.Count; $i++) {
        $lbl = $st.StepPills[$i]
        $baseText = $st.StepPillLabels[$i]
        if ($i -lt $actIdx) {
            $lbl.Text = "OK $baseText"
            $lbl.ForeColor = $t.Ok
            $lbl.BackColor = $t.OkBg
        } elseif ($i -eq $actIdx) {
            $lbl.Text = "$($i + 1). $baseText"
            $lbl.ForeColor = $t.InkOnGold
            $lbl.BackColor = $t.Gold
        } else {
            $lbl.Text = "$($i + 1). $baseText"
            $lbl.ForeColor = $t.Subtle
            $lbl.BackColor = $t.Surface
        }
    }
}

function Refresh-BcEasyEssentials {
    $st = $script:easyState
    if (-not $st -or -not $st.Ess) { return }
    $t = $script:BcEasyTheme
    $b = if ($script:buildState) { $script:buildState } else { Update-BuildStatus }
    $g = if ($script:gameFolderState) { $script:gameFolderState } else { Update-GameFolderStatus }
    $d = if ($script:dllState) { $script:dllState } else { Update-DllStatus }
    $gu = $script:gameUpdateInfo

    $hasGame = [bool]($b -and $b.HasNormal)
    $hasUpd = [bool]($hasGame -and $gu -and $gu.updateAvailable -and $gu.latestTag)
    if ($hasGame) {
        $verTxt = if ($b.NormalMeta -and $b.NormalMeta.tag) { [string]$b.NormalMeta.tag } else { [string]$b.NormalLabel }
        $st.Ess.BuildBadge.Text = "OK"
        $st.Ess.BuildBadge.ForeColor = $t.Ok
        $st.Ess.BuildBadge.BackColor = $t.OkBg
        if ($hasUpd) {
            $st.Ess.BuildStatus.Text = "Installed: $verTxt  (Update $($gu.latestTag) available)"
            $st.Ess.BuildStatus.ForeColor = $t.Gold
            $st.Ess.BuildBtn.Text = "Update to $($gu.latestTag)"
            Set-BcEasyButtonTone $st.Ess.BuildBtn "green"
        } else {
            $st.Ess.BuildStatus.Text = "Installed: $verTxt"
            $st.Ess.BuildStatus.ForeColor = $t.Ok
            $st.Ess.BuildBtn.Text = "Up to Date..."
            Set-BcEasyButtonTone $st.Ess.BuildBtn "espresso"
        }
    } else {
        $st.Ess.BuildBadge.Text = "1"
        $st.Ess.BuildBadge.ForeColor = $t.Danger
        $st.Ess.BuildBadge.BackColor = $t.DangerBg
        $latHint = if ($gu -and $gu.latestTag) { "  (Latest: $($gu.latestTag))" } else { "" }
        $st.Ess.BuildStatus.Text = "Required!$latHint"
        $st.Ess.BuildStatus.ForeColor = $t.Danger
        $st.Ess.BuildBtn.Text = "Download Latest"
        Set-BcEasyButtonTone $st.Ess.BuildBtn "green"
    }

    $hasDir = [bool]($g -and $g.Valid)
    if ($hasDir) {
        $st.Ess.DirBadge.Text = "OK"
        $st.Ess.DirBadge.ForeColor = $t.Ok
        $st.Ess.DirBadge.BackColor = $t.OkBg
        $pShow = [string]$g.Path
        if ($pShow.Length -gt 62) { $pShow = "..." + $pShow.Substring($pShow.Length - 59) }
        $st.Ess.DirStatus.Text = "Selected: $pShow"
        $st.Ess.DirStatus.ForeColor = $t.Ok
        $st.Ess.DirBtn.Text = "Change Folder..."
        Set-BcEasyButtonTone $st.Ess.DirBtn "espresso"
    } else {
        $st.Ess.DirBadge.Text = "2"
        $st.Ess.DirBadge.ForeColor = $t.Danger
        $st.Ess.DirBadge.BackColor = $t.DangerBg
        $st.Ess.DirStatus.Text = "Required! Select the folder containing the .exe file."
        $st.Ess.DirStatus.ForeColor = $t.Danger
        $st.Ess.DirBtn.Text = "Select Game Folder..."
        Set-BcEasyButtonTone $st.Ess.DirBtn "green"
    }

    $hasDlls = [bool]($d -and $d.AllRequiredOk)
    $okCnt = 0; $missCnt = 0
    if ($d -and $d.Packs) {
        foreach ($pk in $d.Packs) {
            if ($pk.Present) { $okCnt++ } elseif ($pk.Required) { $missCnt++ }
        }
    }
    if ($hasDlls) {
        $st.Ess.DllBadge.Text = "OK"
        $st.Ess.DllBadge.ForeColor = $t.Ok
        $st.Ess.DllBadge.BackColor = $t.OkBg
        $st.Ess.DllStatus.Text = "Ready ($okCnt runtime pack(s) installed)"
        $st.Ess.DllStatus.ForeColor = $t.Ok
        $st.Ess.DllBtn.Text = "Manage DLLs..."
        Set-BcEasyButtonTone $st.Ess.DllBtn "espresso"
    } else {
        $st.Ess.DllBadge.Text = "3"
        $st.Ess.DllBadge.ForeColor = $t.Danger
        $st.Ess.DllBadge.BackColor = $t.DangerBg
        $missWord = if ($missCnt -gt 0) { " ($missCnt required missing)" } else { "" }
        $st.Ess.DllStatus.Text = "Required!$missWord"
        $st.Ess.DllStatus.ForeColor = $t.Danger
        $st.Ess.DllBtn.Text = "Get DLLs..."
        Set-BcEasyButtonTone $st.Ess.DllBtn "green"
    }

    $allOk = ($hasGame -and $hasDir -and $hasDlls)
    if ($allOk) {
        $st.Ess.FootHint.Text = "All essentials are ready. Click Next to continue."
        $st.Ess.FootHint.ForeColor = $t.Ok
        Set-BcEasyButtonTone $st.Ess.BtnNext "gold"
    } else {
        $todo = New-Object System.Collections.Generic.List[string]
        if (-not $hasGame) { $todo.Add("Game Build") }
        if (-not $hasDir) { $todo.Add("Game Folder") }
        if (-not $hasDlls) { $todo.Add("DLLs") }
        $st.Ess.FootHint.Text = "Still required: " + ($todo -join ", ")
        $st.Ess.FootHint.ForeColor = $t.Warn
        Set-BcEasyButtonTone $st.Ess.BtnNext "muted"
    }
}

function Update-BcEasySavesActionState {
    $st = $script:easyState
    if (-not $st -or -not $st.Saves) { return }
    $hasSaveSel = ($null -ne $st.Saves.SelectedSource)
    $profTxt = ([string]$st.Saves.TxtProfile.Text).Trim()
    $hasProf = (-not [string]::IsNullOrWhiteSpace($profTxt))
    if ($hasSaveSel) {
        $st.Saves.BtnImport.Text = "Import Saves & Next  ->"
        Set-BcEasyButtonTone $st.Saves.BtnImport "gold"
        $st.Saves.FootHint.Text = "Ready to import saves (existing saves are backed up automatically)."
        $st.Saves.FootHint.ForeColor = $script:BcEasyTheme.Ok
    } elseif ($hasProf) {
        $st.Saves.BtnImport.Text = "Create Profile & Next  ->"
        Set-BcEasyButtonTone $st.Saves.BtnImport "gold"
        $st.Saves.FootHint.Text = "Will create/switch to profile '$profTxt'."
        $st.Saves.FootHint.ForeColor = $script:BcEasyTheme.Gold
    } else {
        $st.Saves.BtnImport.Text = "Import Saves"
        Set-BcEasyButtonTone $st.Saves.BtnImport "muted"
        $st.Saves.FootHint.Text = "Choose a save source above, enter a profile name, or press Skip."
        $st.Saves.FootHint.ForeColor = $script:BcEasyTheme.Subtle
    }
}

function Populate-BcEasySaveSources([object[]]$Sources) {
    $st = $script:easyState
    if (-not $st -or -not $st.Saves) { return }
    $t = $script:BcEasyTheme
    $pnl = $st.Saves.ListPanel
    $pnl.Controls.Clear()
    $st.Saves.RowButtons = New-Object System.Collections.Generic.List[object]

    $srcList = New-Object System.Collections.Generic.List[object]
    foreach ($rawSrc in @($Sources)) {
        if ($rawSrc -and $rawSrc.PSObject.Properties['HasSaves'] -and -not [bool]$rawSrc.HasSaves) { continue }
        $norm = Resolve-BcEasySaveSource $rawSrc
        if ($norm) { $srcList.Add($norm) }
    }
    if ($srcList.Count -eq 0) {
        $empty = New-Object System.Windows.Forms.Label
        $empty.UseMnemonic = $false
        $empty.Text = "No existing saves were detected automatically.`r`nClick 'Browse Folder...' or 'Browse .zip...' above, enter a new profile name below, or click Skip."
        $empty.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Regular)
        $empty.ForeColor = $t.Muted
        $empty.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $empty.Location = New-Object System.Drawing.Point(24, 52)
        $empty.Size = New-Object System.Drawing.Size(752, 86)
        $pnl.Controls.Add($empty)
        Update-BcEasySavesActionState
        return
    }

    $y = 6
    $cardW = 774
    foreach ($src in $srcList) {
        $row = New-Object System.Windows.Forms.Panel
        $row.Location = New-Object System.Drawing.Point(8, $y)
        $row.Size = New-Object System.Drawing.Size($cardW, 74)
        $row.BackColor = $t.Surface
        $row.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $row.Cursor = [System.Windows.Forms.Cursors]::Hand
        $row.Tag = $src

        $rb = New-Object System.Windows.Forms.RadioButton
        $rb.UseMnemonic = $false
        $rb.Location = New-Object System.Drawing.Point(14, 27)
        $rb.Size = New-Object System.Drawing.Size(18, 18)
        $rb.BackColor = $t.Surface
        $rb.Tag = $src
        $row.Controls.Add($rb)

        $parts = New-Object System.Collections.Generic.List[string]
        if ($src.SlotCount -gt 0) { $parts.Add("$($src.SlotCount) story slot(s)") }
        if ($src.TotalBytes -gt 0) {
            if ($src.TotalBytes -ge 1MB) { $parts.Add(("{0:0.0} MB" -f ($src.TotalBytes / 1MB))) }
            else { $parts.Add(("{0:0} KB" -f [Math]::Max(1, [Math]::Round($src.TotalBytes / 1KB)))) }
        }
        $extraTag = if ($parts.Count -gt 0) { "  (" + ($parts -join ", ") + ")" } else { "" }

        $lTitle = New-Object System.Windows.Forms.Label
        $lTitle.UseMnemonic = $false
        $lTitle.AutoEllipsis = $true
        $lTitle.Text = "$($src.Label)$extraTag"
        $lTitle.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
        $lTitle.ForeColor = $t.Ink
        $lTitle.Location = New-Object System.Drawing.Point(40, 8)
        $lTitle.Size = New-Object System.Drawing.Size(716, 20)
        $lTitle.Tag = $src
        $row.Controls.Add($lTitle)

        $lMeta = New-Object System.Windows.Forms.Label
        $lMeta.UseMnemonic = $false
        $lMeta.AutoEllipsis = $true
        $lMeta.Text = if ($src.MetaLine) { $src.MetaLine } else { "Save folder ready to import" }
        $lMeta.Font = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Bold)
        $lMeta.ForeColor = if ($src.MetaLine) { $t.Ok } else { $t.Muted }
        $lMeta.Location = New-Object System.Drawing.Point(40, 29)
        $lMeta.Size = New-Object System.Drawing.Size(716, 18)
        $lMeta.Tag = $src
        $row.Controls.Add($lMeta)

        $lPath = New-Object System.Windows.Forms.Label
        $lPath.UseMnemonic = $false
        $lPath.AutoEllipsis = $true
        $lPath.Text = $src.Path
        $lPath.Font = New-Object System.Drawing.Font("Segoe UI", 8.0, [System.Drawing.FontStyle]::Regular)
        $lPath.ForeColor = $t.Subtle
        $lPath.Location = New-Object System.Drawing.Point(40, 49)
        $lPath.Size = New-Object System.Drawing.Size(716, 16)
        $lPath.Tag = $src
        $row.Controls.Add($lPath)

        $onPick = {
            param($sender, $ev)
            $picked = $sender.Tag
            $st2 = $script:easyState
            if (-not $st2 -or -not $st2.Saves) { return }
            $st2.Saves.SelectedSource = $picked
            foreach ($entry in $st2.Saves.RowButtons) {
                $match = ($entry.Src -eq $picked)
                $entry.Radio.Checked = $match
                $entry.Panel.BackColor = if ($match) { $script:BcEasyTheme.CardSel } else { $script:BcEasyTheme.Surface }
                $entry.Radio.BackColor = $entry.Panel.BackColor
            }
            Update-BcEasySavesActionState
        }
        $row.Add_Click($onPick)
        $lTitle.Add_Click($onPick)
        $lMeta.Add_Click($onPick)
        $lPath.Add_Click($onPick)
        $rb.Add_Click($onPick)
        $pnl.Controls.Add($row)
        $st.Saves.RowButtons.Add([PSCustomObject]@{ Panel = $row; Radio = $rb; Src = $src })
        $y += 80
    }
    Update-BcEasySavesActionState
}

function Refresh-BcEasyPresets {
    $st = $script:easyState
    if (-not $st -or -not $st.Presets) { return }
    $t = $script:BcEasyTheme
    $ps = $st.Presets
    $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
    $showBench = ($script:prefs -and $script:prefs.PSObject.Properties['showBenchmarkMaxFps'] -and [bool]$script:prefs.showBenchmarkMaxFps)
    $fit = Get-BestFittingPresetForVram -GpuVramGb $gpuGb -GpuInfo $script:gpuInfo -PresetDefs $presetDefs -ShowBenchMaxFps:$showBench
    $ps.Fit = $fit
    if ([string]::IsNullOrWhiteSpace($ps.SelectedId)) {
        $ps.SelectedId = $fit.RecommendedId
    }

    $pnl = $ps.ListPanel
    $pnl.Controls.Clear()
    $ps.Cards = @{}

    $sbW = [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
    $cardW = 900 - $sbW - 10
    $y = 2
    foreach ($pr in $fit.Presets) {
        $card = New-Object System.Windows.Forms.Panel
        $card.Location = New-Object System.Drawing.Point(2, $y)
        $card.Size = New-Object System.Drawing.Size($cardW, 64)
        $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $card.Cursor = [System.Windows.Forms.Cursors]::Hand
        $card.Tag = $pr.Id

        $rb = New-Object System.Windows.Forms.RadioButton
        $rb.Location = New-Object System.Drawing.Point(16, 22)
        $rb.Size = New-Object System.Drawing.Size(18, 18)
        $rb.Tag = $pr.Id
        $card.Controls.Add($rb)

        $lName = New-Object System.Windows.Forms.Label
        $lName.UseMnemonic = $false
        $lName.AutoSize = $true
        $lName.Text = $pr.Title
        $lName.Font = New-Object System.Drawing.Font("Segoe UI", 10.5, [System.Drawing.FontStyle]::Bold)
        $lName.ForeColor = $t.Ink
        $lName.Location = New-Object System.Drawing.Point(44, 10)
        $lName.Tag = $pr.Id
        $card.Controls.Add($lName)

        if ($pr.Recommended) {
            $recPill = New-Object System.Windows.Forms.Label
            $recPill.UseMnemonic = $false
            $recPill.Text = "RECOMMENDED"
            $recPill.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
            $recPill.ForeColor = $t.InkOnGold
            $recPill.BackColor = $t.Ok
            $recPill.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $recPill.Location = New-Object System.Drawing.Point(($cardW - 236), 12)
            $recPill.Size = New-Object System.Drawing.Size(102, 18)
            $recPill.Tag = $pr.Id
            $card.Controls.Add($recPill)
        }

        $vText = if ($gpuGb -gt 0) { "~$($pr.EstGb) / $gpuGb GB" } else { "~$($pr.EstGb) GB" }
        $vCol = if ($gpuGb -le 0) { $t.Muted } elseif ($pr.Severity -eq "over" -or -not $pr.Fits) { $t.Danger } elseif ($pr.Severity -eq "tight") { $t.Warn } else { $t.Ok }
        $lVram = New-Object System.Windows.Forms.Label
        $lVram.UseMnemonic = $false
        $lVram.Text = $vText
        $lVram.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
        $lVram.ForeColor = $vCol
        $lVram.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $lVram.Location = New-Object System.Drawing.Point(($cardW - 126), 11)
        $lVram.Size = New-Object System.Drawing.Size(112, 20)
        $lVram.Tag = $pr.Id
        $card.Controls.Add($lVram)

        $lDesc = New-Object System.Windows.Forms.Label
        $lDesc.UseMnemonic = $false
        $lDesc.AutoEllipsis = $true
        $lDesc.Text = $pr.Desc
        $lDesc.Font = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Regular)
        $lDesc.ForeColor = $t.Muted
        $lDesc.Location = New-Object System.Drawing.Point(44, 36)
        $lDesc.Size = New-Object System.Drawing.Size(($cardW - 64), 19)
        $lDesc.Tag = $pr.Id
        $card.Controls.Add($lDesc)

        $onPickP = {
            param($sender, $ev)
            Select-BcEasyPreset ([string]$sender.Tag)
        }
        foreach ($ctl in @($card, $rb, $lName, $lVram, $lDesc)) { $ctl.Add_Click($onPickP) }
        $pnl.Controls.Add($card)
        $ps.Cards[$pr.Id] = [PSCustomObject]@{ Card = $card; Radio = $rb; Data = $pr }
        $y += 70
    }
    Select-BcEasyPreset $ps.SelectedId
    if ($ps.Cards.ContainsKey($ps.SelectedId)) {
        try { $pnl.ScrollControlIntoView($ps.Cards[$ps.SelectedId].Card) } catch {}
    }
}

function Select-BcEasyPreset([string]$PresetId) {
    $st = $script:easyState
    if (-not $st -or -not $st.Presets) { return }
    $ps = $st.Presets
    $t = $script:BcEasyTheme
    $ps.SelectedId = $PresetId
    $selObj = $null
    foreach ($k in $ps.Cards.Keys) {
        $entry = $ps.Cards[$k]
        $isSel = ($k -eq $PresetId)
        $entry.Radio.Checked = $isSel
        $entry.Card.BackColor = if ($isSel) { $t.CardSel } else { $t.Surface }
        $entry.Radio.BackColor = $entry.Card.BackColor
        if ($isSel) { $selObj = $entry.Data }
    }
    if ($selObj) {
        $gpuGb = if ($ps.Fit) { [double]$ps.Fit.GpuVramGb } else { 0.0 }
        $pct = if ($gpuGb -gt 0) { [Math]::Min(100.0, ($selObj.EstGb / $gpuGb) * 100.0) } else { 40.0 }
        $ps.VramPct = $pct
        $ps.VramCol = if ($gpuGb -le 0) { $t.Gold } elseif (-not $selObj.Fits -or $selObj.Severity -eq "over") { $t.Danger } elseif ($selObj.Severity -eq "tight") { $t.Warn } else { $t.Ok }
        $ps.VramTitle.Text = if ($gpuGb -gt 0) {
            "Selected: $($selObj.Title)  |  Estimated VRAM: ~$($selObj.EstGb) GB of $gpuGb GB"
        } else {
            "Selected: $($selObj.Title)  |  Estimated VRAM: ~$($selObj.EstGb) GB"
        }
        $ps.VramTitle.ForeColor = $ps.VramCol
        $ps.VramBar.Invalidate()
        if ($selObj.Recommended) {
            $ps.BtnNext.Text = "Next (Use Default)  ->"
        } else {
            $ps.BtnNext.Text = "Next ($($selObj.ShortTitle))  ->"
        }
    }
}

function Refresh-BcEasyUpgrades {
    $st = $script:easyState
    if (-not $st -or -not $st.Upgrades) { return }
    $t = $script:BcEasyTheme
    if ($null -eq $script:sysAudit) {
        $script:gpuInfo = Get-GpuSummary
        $script:sysAudit = Get-SystemAudit $script:gpuInfo $txtGameDir.Text
    }
    $aud = $script:sysAudit
    $tipCnt = if ($aud -and $aud.PerfTips) { @($aud.PerfTips).Count } else { 0 }
    if ($aud -and -not $aud.AllReqsOk) {
        $st.Upgrades.Summary.Text = "Some required hardware/OS checks need attention. Optional boosts available: $tipCnt"
        $st.Upgrades.Summary.ForeColor = $t.Danger
    } elseif ($aud -and $aud.RebarState -eq "OFF") {
        $st.Upgrades.Summary.Text = "Required checks passed  |  ReBAR is OFF (big boost available in BIOS)  |  $tipCnt boost tip(s)"
        $st.Upgrades.Summary.ForeColor = $t.Danger
    } elseif ($tipCnt -gt 0) {
        $st.Upgrades.Summary.Text = "All required checks passed  |  $tipCnt optional performance upgrade(s) available below."
        $st.Upgrades.Summary.ForeColor = $t.Gold
    } else {
        $st.Upgrades.Summary.Text = "All required checks passed  |  Every detected performance upgrade is already enabled!"
        $st.Upgrades.Summary.ForeColor = $t.Ok
    }

    if (Get-Command Add-SystemAuditCardsToPanel -ErrorAction SilentlyContinue) {
        $onAct = {
            param([string]$ActionId)
            $curSt = $script:easyState
            if (-not $curSt) { return }
            if (Get-Command Invoke-SystemAuditCardAction -ErrorAction SilentlyContinue) {
                $changed = Invoke-SystemAuditCardAction -ActionId $ActionId -OwnerForm $curSt.Parent
                if ($changed) {
                    $script:gpuInfo = Get-GpuSummary
                    Update-NvidiaBadge
                    Update-SystemBar -Reprobe
                    Refresh-BcEasyUpgrades
                }
            }
        }
        [void](Add-SystemAuditCardsToPanel -ScrollPanel $st.Upgrades.Scroll -CardWidth 1126 -OnAction $onAct)
    }
}

function Refresh-BcEasyReady {
    $st = $script:easyState
    if (-not $st -or -not $st.Ready) { return }
    $t = $script:BcEasyTheme
    $rd = $st.Ready

    $selPresetId = if ($script:selectedPreset) { [string]$script:selectedPreset } else { "seriess" }
    $pDef = @($presetDefs | Where-Object { $_.Id -eq $selPresetId } | Select-Object -First 1)
    $pTitle = if ($pDef) { [string]$pDef.Title } else { $selPresetId }
    $bTag = if ($script:buildState -and $script:buildState.NormalMeta -and $script:buildState.NormalMeta.tag) { [string]$script:buildState.NormalMeta.tag } elseif ($script:buildState -and $script:buildState.HasNormal) { [string]$script:buildState.NormalLabel } else { "Not installed" }
    $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
    $vTxt = ""
    if ($script:lastVramEst -and $script:lastVramEst.TotalGb -gt 0) {
        $vTxt = if ($gpuGb -gt 0) { " (~$($script:lastVramEst.TotalGb) / $gpuGb GB VRAM)" } else { " (~$($script:lastVramEst.TotalGb) GB VRAM)" }
    }
    $rd.SubSummary.Text = "Preset: $pTitle$vTxt   |   Game Build: $bTag"

    $effScope = if ($script:prefs -and $script:prefs.PSObject.Properties['precompileScope'] -and $script:prefs.precompileScope -eq "all") { "all" } else { "used" }
    if ($effScope -eq "all") {
        Set-BcEasyButtonTone $rd.BtnScopeFull "gold"
        Set-BcEasyButtonTone $rd.BtnScopeUsed "espresso"
    } else {
        Set-BcEasyButtonTone $rd.BtnScopeFull "espresso"
        Set-BcEasyButtonTone $rd.BtnScopeUsed "gold"
    }

    $hasCat = $false
    try {
        $cDir = Get-ActiveCacheDir
        $hasCat = (Test-Path -LiteralPath (Join-Path $cDir "pipelines\created-pipelines.bin") -PathType Leaf) -or (Test-Path -LiteralPath (Join-Path $cDir "created-pipelines.bin") -PathType Leaf)
    } catch {}
    $fresh = $script:lastShaderFreshness
    $isFresh = ($fresh -and $fresh.Status -eq "fresh")
    $isStale = ($fresh -and $fresh.Status -eq "stale")
    $handledScope = if ($script:prefs -and $script:prefs.PSObject.Properties['precompileHandledScope']) { [string]$script:prefs.precompileHandledScope } else { "" }
    $scopeUp = ($effScope -eq "all" -and $handledScope -ne "all" -and $hasCat)
    $hasBuildAndDir = ($script:buildState -and $script:buildState.HasNormal -and $script:gameFolderState -and $script:gameFolderState.Valid)

    if (-not $hasCat) {
        $rd.FreshBadge.Text = "FIRST BOOT"
        $rd.FreshBadge.ForeColor = $t.Gold
        $rd.FreshBadge.BackColor = $t.WarnBg
        $rd.FreshNote.Text = "No shader list recorded yet. First launch builds shaders and may take a few minutes; after that, offline precompile is ready anytime."
        $rd.FreshNote.ForeColor = $t.Muted
        $rd.BtnPrecompile.Text = "Precompile (After 1st Boot)"
        Set-BcEasyButtonTone $rd.BtnPrecompile "muted"
    } elseif ($isFresh -and -not $scopeUp) {
        $rd.FreshBadge.Text = "UP TO DATE"
        $rd.FreshBadge.ForeColor = $t.Ok
        $rd.FreshBadge.BackColor = $t.OkBg
        $rd.FreshNote.Text = "Your shader cache matches the current build. You are ready for smooth gameplay!"
        $rd.FreshNote.ForeColor = $t.Ok
        $rd.BtnPrecompile.Text = "Re-run Precompile"
        Set-BcEasyButtonTone $rd.BtnPrecompile "espresso"
    } elseif ($isStale -or $scopeUp -or -not $isFresh) {
        $rd.FreshBadge.Text = "RECOMMENDED"
        $rd.FreshBadge.ForeColor = $t.InkOnGold
        $rd.FreshBadge.BackColor = $t.Danger
        $rd.FreshNote.Text = if ($effScope -eq "all") {
            "Full Catalog precompile is recommended: builds every recorded pipeline once for the smoothest play (first run may take several minutes)."
        } else {
            "Used Only precompile builds the main playing set faster up front, though new areas may stutter briefly while extra shaders build."
        }
        $rd.FreshNote.ForeColor = $t.Gold
        $rd.BtnPrecompile.Text = if ($effScope -eq "all") { "Precompile Full Catalog" } else { "Precompile Shaders" }
        if ($hasBuildAndDir) { Set-BcEasyButtonTone $rd.BtnPrecompile "green" } else { Set-BcEasyButtonTone $rd.BtnPrecompile "muted" }
    }

    if ($hasBuildAndDir) {
        Set-BcEasyButtonTone $rd.BtnLaunch "gold"
    } else {
        Set-BcEasyButtonTone $rd.BtnLaunch "espresso"
    }
}

function Update-BcEasyThemeSwatches([string]$ActiveId) {
    $st = $script:easyState
    if (-not $st -or -not $st.ThemeCards) { return }
    $t = $script:BcEasyTheme
    $normId = if (Get-Command Resolve-BcThemeId -ErrorAction SilentlyContinue) { Resolve-BcThemeId $ActiveId } else { "buttercream" }
    foreach ($entry in $st.ThemeCards) {
        $isSel = ($entry.Id -eq $normId)
        $entry.Card.BackColor = if ($isSel) { $t.CardSel } else { $t.Card }
        $entry.NameLabel.ForeColor = if ($isSel) { $t.Gold } else { $t.Ink }
        $entry.DescLabel.ForeColor = $t.Muted
        $entry.Card.Invalidate()
    }
}

function Refresh-BcEasyTheme([hashtable]$OldRemap = $null) {
    $st = $script:easyState
    if (-not $st -or -not $st.Host) { return }
    $w = [Math]::Max(900, $st.Host.ClientSize.Width)
    $h = [Math]::Max(680, $st.Host.ClientSize.Height)
    $oldSplash = $st.SplashBg
    $oldPage = $st.PageBg
    $oldHero = $st.HeroLogo

    $newSplash = New-BcEasyBackdropBitmap -Width $w -Height $h -SparseSplash
    $newPage = New-BcEasyBackdropBitmap -Width $w -Height $h
    $newHero = New-BcEasyCupcakeBitmap -Size 112 -WithHalo

    $st.SplashBg = $newSplash
    $st.PageBg = $newPage
    $st.HeroLogo = $newHero
    $st.Host.BackColor = $script:BcEasyTheme.Bg
    $st.Host.BackgroundImage = if ($st.Step -eq "welcome") { $newSplash } else { $newPage }
    if ($st.HeroPic) { $st.HeroPic.Image = $newHero }

    if ($OldRemap -and (Get-Command Invoke-BcRemapControlColors -ErrorAction SilentlyContinue)) {
        Invoke-BcRemapControlColors -Ctrl $st.Host -RemapTable $OldRemap
    }
    $activeId = if ($script:BcActiveThemeId) { [string]$script:BcActiveThemeId } else { "buttercream" }
    Update-BcEasyThemeSwatches $activeId
    if ($st.BtnEasyStart) { Set-BcEasyButtonTone $st.BtnEasyStart "gold" }
    if ($st.BtnAdvSkip) { Set-BcEasyButtonTone $st.BtnAdvSkip "espresso" }
    if ($st.Step -and $st.Step -ne "welcome") {
        Update-BcEasyStepPills $st.Step
        switch ($st.Step) {
            "essentials" { Refresh-BcEasyEssentials }
            "saves" { Update-BcEasySavesActionState }
            "presets" { Refresh-BcEasyPresets }
            "upgrades" { Refresh-BcEasyUpgrades }
            "ready" { Refresh-BcEasyReady }
        }
    }
    $st.Host.Invalidate($true)
    foreach ($oldImg in @($oldSplash, $oldPage, $oldHero)) {
        try { if ($oldImg -is [System.Drawing.Image]) { $oldImg.Dispose() } } catch {}
    }
}

function Select-BcEasyTheme {
    param(
        [Parameter(Mandatory = $true)][string]$ThemeId,
        [switch]$NoPersist
    )
    $st = $script:easyState
    $parentWin = if ($st) { $st.Parent } else { $null }
    $normId = if (Get-Command Resolve-BcThemeId -ErrorAction SilentlyContinue) { Resolve-BcThemeId $ThemeId } else { $ThemeId.Trim().ToLowerInvariant() }
    if (Get-Command Invoke-BcLiveThemeSwitch -ErrorAction SilentlyContinue) {
        [void](Invoke-BcLiveThemeSwitch -ThemeId $normId -RootForm $parentWin)
    } elseif ($st) {
        Update-BcEasyThemeSwatches $normId
    }
    if (-not $NoPersist) {
        if ($script:prefs) {
            $script:prefs.overlayTheme = $normId
            if (Get-Command Save-Prefs -ErrorAction SilentlyContinue) {
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            }
        }
        if ((Get-Command Get-ActiveProfilePaths -ErrorAction SilentlyContinue) -and (Get-Command Set-BcMenuStyleTheme -ErrorAction SilentlyContinue)) {
            $apTheme = Get-ActiveProfilePaths
            if ($apTheme -and $apTheme.MenuStyleIni) {
                [void](Set-BcMenuStyleTheme -MenuStyleIniPath $apTheme.MenuStyleIni -ThemeId $normId)
            }
        }
        if ($cmbAdvTheme -and $script:advThemeKeys) {
            $prevSup = $script:suppressVramEvents
            $script:suppressVramEvents = $true
            try {
                $ti = [Array]::IndexOf($script:advThemeKeys, $normId)
                if ($ti -ge 0) { $cmbAdvTheme.SelectedIndex = $ti }
            } finally {
                $script:suppressVramEvents = $prevSup
            }
        }
    }
}

function Set-BcEasyStep {
    param(
        [ValidateSet("welcome", "essentials", "saves", "presets", "upgrades", "ready")][string]$Step,
        [switch]$SkipAutoScan
    )
    $st = $script:easyState
    if (-not $st) { return }
    $st.Step = $Step
    $isSplash = ($Step -eq "welcome")
    Invoke-LockedRedraw $st.Host {
        $st.Chrome.Visible = (-not $isSplash)
        $st.Pages.welcome.Visible = $isSplash
        $st.Pages.essentials.Visible = ($Step -eq "essentials")
        $st.Pages.saves.Visible = ($Step -eq "saves")
        $st.Pages.presets.Visible = ($Step -eq "presets")
        $st.Pages.upgrades.Visible = ($Step -eq "upgrades")
        $st.Pages.ready.Visible = ($Step -eq "ready")
        $st.Host.BackgroundImage = if ($isSplash) { $st.SplashBg } else { $st.PageBg }
        if (-not $isSplash) {
            $st.Chrome.BringToFront()
            Update-BcEasyStepPills $Step
            $st.Chrome.Invalidate($true)
            $st.Chrome.Update()
        }
    }

    switch ($Step) {
        "essentials" { Refresh-BcEasyEssentials }
        "saves" {
            if (-not $SkipAutoScan -and -not $st.Saves.Scanned) {
                $st.Saves.Scanned = $true
                if ($script:startupPriorInstalls -and $script:startupPriorInstalls.Count -gt 0) {
                    Populate-BcEasySaveSources $script:startupPriorInstalls
                } elseif (Get-Command Find-PriorInstalls -ErrorAction SilentlyContinue) {
                    $found = @(Find-PriorInstalls)
                    Populate-BcEasySaveSources $found
                } else {
                    Populate-BcEasySaveSources @()
                }
            }
            Update-BcEasySavesActionState
        }
        "presets" { Refresh-BcEasyPresets }
        "upgrades" { Refresh-BcEasyUpgrades }
        "ready" { Refresh-BcEasyReady }
    }
}

function Show-BcEasyMode {
    param(
        [Parameter(Mandatory = $true)]$Parent,
        [ValidateSet("welcome", "essentials", "saves", "presets", "upgrades", "ready")][string]$InitialStep = "welcome",
        [switch]$SkipAutoScan
    )
    if ($script:easyState) { Close-BcEasyMode }
    $t = $script:BcEasyTheme
    $w = [Math]::Max(900, $Parent.ClientSize.Width)
    $h = [Math]::Max(680, $Parent.ClientSize.Height)

    $hostPnl = New-Object System.Windows.Forms.Panel
    $hostPnl.Dock = [System.Windows.Forms.DockStyle]::Fill
    $hostPnl.BackColor = $t.Bg
    $hostPnl.BackgroundImageLayout = [System.Windows.Forms.ImageLayout]::Stretch
    Set-DoubleBuffered $hostPnl

    $splashBg = New-BcEasyBackdropBitmap -Width $w -Height $h -SparseSplash
    $pageBg   = New-BcEasyBackdropBitmap -Width $w -Height $h
    $heroLogo = New-BcEasyCupcakeBitmap -Size 112 -WithHalo
    $cornerLogo = New-BcEasyCupcakeBitmap -Size 36

    $hidden = New-Object System.Collections.Generic.List[object]
    $verStr = if ($script:launcherCfg -and $script:launcherCfg.launcherVersion) { "v$($script:launcherCfg.launcherVersion)" } else { "" }

    $fDisplay  = New-Object System.Drawing.Font("Segoe UI", 34, [System.Drawing.FontStyle]::Bold)
    $fCatch    = New-Object System.Drawing.Font("Segoe UI", 12.5, [System.Drawing.FontStyle]::Regular)
    $fTitle    = New-Object System.Drawing.Font("Segoe UI", 21, [System.Drawing.FontStyle]::Bold)
    $fSub      = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Regular)
    $fCardTit  = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $fBtnLg    = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $fBtnMd    = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
    $fSmall    = New-Object System.Drawing.Font("Segoe UI", 8.75, [System.Drawing.FontStyle]::Regular)
    $fPill     = New-Object System.Drawing.Font("Segoe UI", 8.25, [System.Drawing.FontStyle]::Bold)

    # --- Shared Top Chrome (Pages 1-4) ---
    $chrome = New-Object System.Windows.Forms.Panel
    $chrome.Location = New-Object System.Drawing.Point(0, 0)
    $chrome.Size = New-Object System.Drawing.Size($w, 72)
    $chrome.BackColor = [System.Drawing.Color]::Transparent
    $chrome.Visible = $false
    $hostPnl.Controls.Add($chrome)

    $picCorner = New-Object System.Windows.Forms.PictureBox
    $picCorner.Image = $cornerLogo
    $picCorner.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $picCorner.BackColor = [System.Drawing.Color]::Transparent
    $picCorner.Location = New-Object System.Drawing.Point(28, 17)
    $picCorner.Size = New-Object System.Drawing.Size(36, 36)
    $chrome.Controls.Add($picCorner)

    $lblCornerName = New-Object System.Windows.Forms.Label
    $lblCornerName.UseMnemonic = $false
    $lblCornerName.Text = "ButterCream"
    $lblCornerName.Font = New-Object System.Drawing.Font("Segoe UI", 13.5, [System.Drawing.FontStyle]::Bold)
    $lblCornerName.ForeColor = $t.Gold
    $lblCornerName.BackColor = [System.Drawing.Color]::Transparent
    $lblCornerName.Location = New-Object System.Drawing.Point(72, 13)
    $lblCornerName.AutoSize = $true
    $chrome.Controls.Add($lblCornerName)

    $lblCornerVer = New-Object System.Windows.Forms.Label
    $lblCornerVer.UseMnemonic = $false
    $lblCornerVer.Text = "Easy Setup  |  $verStr"
    $lblCornerVer.Font = $fSmall
    $lblCornerVer.ForeColor = $t.Muted
    $lblCornerVer.BackColor = [System.Drawing.Color]::Transparent
    $lblCornerVer.Location = New-Object System.Drawing.Point(73, 39)
    $lblCornerVer.AutoSize = $true
    $chrome.Controls.Add($lblCornerVer)

    $stepPillLabels = @("Essentials", "Saves", "Preset", "Upgrades", "Play")
    $stepPills = New-Object System.Collections.Generic.List[object]
    $pillWidths = @(116, 98, 98, 122, 98)
    $px = 328
    for ($si = 0; $si -lt $stepPillLabels.Count; $si++) {
        $pl = New-Object System.Windows.Forms.Label
        $pl.UseMnemonic = $false
        $pl.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $pl.Font = $fPill
        $pl.Location = New-Object System.Drawing.Point($px, 21)
        $pl.Size = New-Object System.Drawing.Size($pillWidths[$si], 28)
        $chrome.Controls.Add($pl)
        $stepPills.Add($pl)
        $px += ($pillWidths[$si] + 8)
    }

    $btnSwitchAdv = New-Object System.Windows.Forms.Button
    $btnSwitchAdv.UseMnemonic = $false
    $btnSwitchAdv.Text = "Advanced Mode"
    $btnSwitchAdv.Font = $fBtnMd
    $btnSwitchAdv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSwitchAdv.Location = New-Object System.Drawing.Point(($w - 196), 18)
    $btnSwitchAdv.Size = New-Object System.Drawing.Size(168, 34)
    Set-BcEasyButtonTone $btnSwitchAdv "espresso"
    $btnSwitchAdv.Add_Click({
        if ($script:prefs) {
            $script:prefs.welcomeChosen = $true
            $script:prefs.uiMode = "advanced"
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Close-BcEasyMode
    })
    $chrome.Controls.Add($btnSwitchAdv)

    $hdrRule = New-Object System.Windows.Forms.Panel
    $hdrRule.Location = New-Object System.Drawing.Point(28, 70)
    $hdrRule.Size = New-Object System.Drawing.Size(($w - 56), 1)
    $hdrRule.BackColor = $t.Border
    $chrome.Controls.Add($hdrRule)

    # --- Page 0: First-Time Boot Welcome Splash ---
    $pgWelcome = New-Object System.Windows.Forms.Panel
    $pgWelcome.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pgWelcome.BackColor = [System.Drawing.Color]::Transparent
    $hostPnl.Controls.Add($pgWelcome)

    $picHero = New-Object System.Windows.Forms.PictureBox
    $picHero.Image = $heroLogo
    $picHero.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $picHero.BackColor = [System.Drawing.Color]::Transparent
    $heroTotal = $heroLogo.Width
    $picHero.Location = New-Object System.Drawing.Point([int](($w - $heroTotal) / 2), 108)
    $picHero.Size = New-Object System.Drawing.Size($heroTotal, $heroTotal)
    $pgWelcome.Controls.Add($picHero)

    $lblHeroTitle = New-Object System.Windows.Forms.Label
    $lblHeroTitle.UseMnemonic = $false
    $lblHeroTitle.Text = "ButterCream"
    $lblHeroTitle.Font = $fDisplay
    $lblHeroTitle.ForeColor = $t.Ink
    $lblHeroTitle.BackColor = [System.Drawing.Color]::Transparent
    $lblHeroTitle.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblHeroTitle.Location = New-Object System.Drawing.Point(0, 294)
    $lblHeroTitle.Size = New-Object System.Drawing.Size($w, 64)
    $pgWelcome.Controls.Add($lblHeroTitle)

    $lblHeroCatch = New-Object System.Windows.Forms.Label
    $lblHeroCatch.UseMnemonic = $false
    $lblHeroCatch.Text = "Smooth, fast Vice City on Windows - ready in a minute."
    $lblHeroCatch.Font = $fCatch
    $lblHeroCatch.ForeColor = $t.Muted
    $lblHeroCatch.BackColor = [System.Drawing.Color]::Transparent
    $lblHeroCatch.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblHeroCatch.Location = New-Object System.Drawing.Point(0, 360)
    $lblHeroCatch.Size = New-Object System.Drawing.Size($w, 30)
    $pgWelcome.Controls.Add($lblHeroCatch)

    $lblHeroVer = New-Object System.Windows.Forms.Label
    $lblHeroVer.UseMnemonic = $false
    $lblHeroVer.Text = "Launcher $verStr"
    $lblHeroVer.Font = $fSmall
    $lblHeroVer.ForeColor = $t.Subtle
    $lblHeroVer.BackColor = [System.Drawing.Color]::Transparent
    $lblHeroVer.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblHeroVer.Location = New-Object System.Drawing.Point(0, 396)
    $lblHeroVer.Size = New-Object System.Drawing.Size($w, 22)
    $pgWelcome.Controls.Add($lblHeroVer)

    $btnEasyStart = New-Object System.Windows.Forms.Button
    $btnEasyStart.UseMnemonic = $false
    $btnEasyStart.Text = "Easy Setup"
    $btnEasyStart.Font = $fBtnLg
    $btnEasyStart.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnEasyStart.Location = New-Object System.Drawing.Point(([int]($w / 2) - 236), 446)
    $btnEasyStart.Size = New-Object System.Drawing.Size(222, 54)
    Set-BcEasyButtonTone $btnEasyStart "gold"
    $btnEasyStart.Add_Click({
        if ($script:prefs) {
            $script:prefs.welcomeChosen = $true
            $script:prefs.uiMode = "easy"
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Set-BcEasyStep "essentials"
    })
    $pgWelcome.Controls.Add($btnEasyStart)

    $btnAdvSkip = New-Object System.Windows.Forms.Button
    $btnAdvSkip.UseMnemonic = $false
    $btnAdvSkip.Text = "Advanced (Skip Setup)"
    $btnAdvSkip.Font = $fBtnLg
    $btnAdvSkip.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnAdvSkip.Location = New-Object System.Drawing.Point(([int]($w / 2) + 14), 446)
    $btnAdvSkip.Size = New-Object System.Drawing.Size(222, 54)
    Set-BcEasyButtonTone $btnAdvSkip "espresso"
    $btnAdvSkip.Add_Click({
        if ($script:prefs) {
            $script:prefs.welcomeChosen = $true
            $script:prefs.uiMode = "advanced"
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Close-BcEasyMode
    })
    $pgWelcome.Controls.Add($btnAdvSkip)

    $lblHeroNote = New-Object System.Windows.Forms.Label
    $lblHeroNote.UseMnemonic = $false
    $lblHeroNote.Text = "You can switch between Easy Setup and Advanced anytime."
    $lblHeroNote.Font = $fSmall
    $lblHeroNote.ForeColor = $t.Subtle
    $lblHeroNote.BackColor = [System.Drawing.Color]::Transparent
    $lblHeroNote.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblHeroNote.Location = New-Object System.Drawing.Point(0, 518)
    $lblHeroNote.Size = New-Object System.Drawing.Size($w, 22)
    $pgWelcome.Controls.Add($lblHeroNote)

    # --- Theme Selector (applies live across Launcher & writes menu_style.ini for the game) ---
    $lblThemeHdr = New-Object System.Windows.Forms.Label
    $lblThemeHdr.UseMnemonic = $false
    $lblThemeHdr.Text = "THEME  -  LAUNCHER & IN-GAME (F9 / F10)"
    $lblThemeHdr.Font = $fPill
    $lblThemeHdr.ForeColor = $t.Muted
    $lblThemeHdr.BackColor = [System.Drawing.Color]::Transparent
    $lblThemeHdr.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblThemeHdr.Location = New-Object System.Drawing.Point(0, 588)
    $lblThemeHdr.Size = New-Object System.Drawing.Size($w, 20)
    $pgWelcome.Controls.Add($lblThemeHdr)

    $themeCards = New-Object System.Collections.Generic.List[object]
    $themeChoices = if (Get-Command Get-BcLauncherThemeChoices -ErrorAction SilentlyContinue) {
        Get-BcLauncherThemeChoices
    } else {
        @()
    }
    $activeThemeNow = if ($script:prefs -and $script:prefs.PSObject.Properties['overlayTheme'] -and $script:prefs.overlayTheme -and $script:prefs.overlayTheme -ne "ingame") {
        if (Get-Command Resolve-BcThemeId -ErrorAction SilentlyContinue) { Resolve-BcThemeId $script:prefs.overlayTheme } else { [string]$script:prefs.overlayTheme }
    } elseif ($script:BcActiveThemeId) {
        [string]$script:BcActiveThemeId
    } else {
        "buttercream"
    }

    if ($themeChoices.Count -gt 0) {
        $swW = 162; $swH = 78; $swGap = 12
        $totRowW = ($themeChoices.Count * $swW) + (($themeChoices.Count - 1) * $swGap)
        $sx = [int](($w - $totRowW) / 2)
        $sy = 616
        foreach ($tc in $themeChoices) {
            $cardP = New-Object System.Windows.Forms.Panel
            $cardP.Location = New-Object System.Drawing.Point($sx, $sy)
            $cardP.Size = New-Object System.Drawing.Size($swW, $swH)
            $isSelNow = ($tc.Id -eq $activeThemeNow)
            $cardP.BackColor = if ($isSelNow) { $t.CardSel } else { $t.Card }
            $cardP.Cursor = [System.Windows.Forms.Cursors]::Hand
            $cardP.Tag = @{ Id = $tc.Id; Spec = $tc }
            Set-DoubleBuffered $cardP
            $cardP.Add_Paint({
                param($s, $e)
                $g = $e.Graphics
                $info = $s.Tag
                $spec = $info.Spec
                $curT = $script:BcEasyTheme
                $isActive = ($spec.Id -eq $script:BcActiveThemeId)
                # Mini 3-swatch bar (Canvas | Primary Accent | Secondary Accent)
                $bw = $s.ClientSize.Width - 20
                $b1 = [int]($bw * 0.42)
                $b2 = [int]($bw * 0.34)
                $b3 = $bw - $b1 - $b2
                $brBg = New-Object System.Drawing.SolidBrush($spec.Bg)
                $brA1 = New-Object System.Drawing.SolidBrush($spec.Accent)
                $brA2 = New-Object System.Drawing.SolidBrush($spec.Accent2)
                $pSwBd = New-Object System.Drawing.Pen($spec.BorderHi, 1)
                $pFrame = New-Object System.Drawing.Pen($(if ($isActive) { $curT.Gold } else { $curT.Border }), $(if ($isActive) { 2.0 } else { 1.0 }))
                try {
                    $g.FillRectangle($brBg, 10, 10, $b1, 14)
                    $g.FillRectangle($brA1, (10 + $b1), 10, $b2, 14)
                    $g.FillRectangle($brA2, (10 + $b1 + $b2), 10, $b3, 14)
                    $g.DrawRectangle($pSwBd, 10, 10, $bw, 14)
                    $ins = if ($isActive) { 1 } else { 0 }
                    $g.DrawRectangle($pFrame, $ins, $ins, ($s.ClientSize.Width - 1 - (2 * $ins)), ($s.ClientSize.Height - 1 - (2 * $ins)))
                } finally {
                    $pFrame.Dispose(); $pSwBd.Dispose(); $brA2.Dispose(); $brA1.Dispose(); $brBg.Dispose()
                }
            })

            $lblNm = New-Object System.Windows.Forms.Label
            $lblNm.UseMnemonic = $false
            $lblNm.Text = [string]$tc.ShortLabel
            $lblNm.Font = New-Object System.Drawing.Font("Segoe UI", 9.25, [System.Drawing.FontStyle]::Bold)
            $lblNm.ForeColor = if ($isSelNow) { $t.Gold } else { $t.Ink }
            $lblNm.BackColor = [System.Drawing.Color]::Transparent
            $lblNm.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $lblNm.Location = New-Object System.Drawing.Point(6, 31)
            $lblNm.Size = New-Object System.Drawing.Size(($swW - 12), 20)
            $lblNm.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lblNm.Tag = $tc.Id
            $cardP.Controls.Add($lblNm)

            $lblDs = New-Object System.Windows.Forms.Label
            $lblDs.UseMnemonic = $false
            $lblDs.AutoEllipsis = $true
            $lblDs.Text = [string]$tc.Desc
            $lblDs.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Regular)
            $lblDs.ForeColor = $t.Muted
            $lblDs.BackColor = [System.Drawing.Color]::Transparent
            $lblDs.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $lblDs.Location = New-Object System.Drawing.Point(6, 51)
            $lblDs.Size = New-Object System.Drawing.Size(($swW - 12), 18)
            $lblDs.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lblDs.Tag = $tc.Id
            $cardP.Controls.Add($lblDs)

            $onPickTheme = {
                param($sender, $ev)
                $tid = if ($sender.Tag -is [hashtable]) { [string]$sender.Tag.Id } else { [string]$sender.Tag }
                if ($tid) { Select-BcEasyTheme -ThemeId $tid }
            }
            $cardP.Add_Click($onPickTheme)
            $lblNm.Add_Click($onPickTheme)
            $lblDs.Add_Click($onPickTheme)
            $pgWelcome.Controls.Add($cardP)
            $themeCards.Add([PSCustomObject]@{ Id = $tc.Id; Card = $cardP; NameLabel = $lblNm; DescLabel = $lblDs; Spec = $tc })
            $sx += ($swW + $swGap)
        }
    }

    $lblThemeFoot = New-Object System.Windows.Forms.Label
    $lblThemeFoot.UseMnemonic = $false
    $lblThemeFoot.Text = "Saved automatically for both ButterCream Launcher and in-game menus (menu_style.ini)."
    $lblThemeFoot.Font = $fSmall
    $lblThemeFoot.ForeColor = $t.Subtle
    $lblThemeFoot.BackColor = [System.Drawing.Color]::Transparent
    $lblThemeFoot.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblThemeFoot.Location = New-Object System.Drawing.Point(0, 706)
    $lblThemeFoot.Size = New-Object System.Drawing.Size($w, 22)
    $pgWelcome.Controls.Add($lblThemeFoot)

    # --- Helper for shared page footer rule ---
    $addFootRule = {
        param($Pg)
        $r = New-Object System.Windows.Forms.Panel
        $r.Location = New-Object System.Drawing.Point(28, 774)
        $r.Size = New-Object System.Drawing.Size(($w - 56), 1)
        $r.BackColor = $t.Border
        $Pg.Controls.Add($r)
    }

    # --- Page 1: Essentials ---
    $pgEss = New-Object System.Windows.Forms.Panel
    $pgEss.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pgEss.BackColor = [System.Drawing.Color]::Transparent
    $pgEss.Visible = $false
    $hostPnl.Controls.Add($pgEss)

    $eLeft = [int](($w - 860) / 2)
    $lblEssTit = New-Object System.Windows.Forms.Label
    $lblEssTit.UseMnemonic = $false
    $lblEssTit.Text = "Let's get the essentials ready"
    $lblEssTit.Font = $fTitle
    $lblEssTit.ForeColor = $t.Ink
    $lblEssTit.BackColor = [System.Drawing.Color]::Transparent
    $lblEssTit.Location = New-Object System.Drawing.Point($eLeft, 118)
    $lblEssTit.Size = New-Object System.Drawing.Size(860, 42)
    $pgEss.Controls.Add($lblEssTit)

    $lblEssSub = New-Object System.Windows.Forms.Label
    $lblEssSub.UseMnemonic = $false
    $lblEssSub.Text = "Three quick items and you are ready to set up saves, graphics, and performance."
    $lblEssSub.Font = $fSub
    $lblEssSub.ForeColor = $t.Muted
    $lblEssSub.BackColor = [System.Drawing.Color]::Transparent
    $lblEssSub.Location = New-Object System.Drawing.Point($eLeft, 162)
    $lblEssSub.Size = New-Object System.Drawing.Size(860, 26)
    $pgEss.Controls.Add($lblEssSub)

    $newEssCard = {
        param([int]$Y, [string]$Title, [string]$Desc, [string]$BtnText)
        $c = New-Object System.Windows.Forms.Panel
        $c.Location = New-Object System.Drawing.Point($eLeft, $Y)
        $c.Size = New-Object System.Drawing.Size(860, 114)
        $c.BackColor = $t.Card
        $c.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $pgEss.Controls.Add($c)

        $bdg = New-Object System.Windows.Forms.Label
        $bdg.UseMnemonic = $false
        $bdg.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $bdg.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
        $bdg.Location = New-Object System.Drawing.Point(24, 31)
        $bdg.Size = New-Object System.Drawing.Size(50, 50)
        $c.Controls.Add($bdg)

        $tl = New-Object System.Windows.Forms.Label
        $tl.UseMnemonic = $false
        $tl.Text = $Title
        $tl.Font = $fCardTit
        $tl.ForeColor = $t.Ink
        $tl.Location = New-Object System.Drawing.Point(94, 20)
        $tl.Size = New-Object System.Drawing.Size(500, 26)
        $c.Controls.Add($tl)

        $dl = New-Object System.Windows.Forms.Label
        $dl.UseMnemonic = $false
        $dl.Text = $Desc
        $dl.Font = $fSmall
        $dl.ForeColor = $t.Muted
        $dl.Location = New-Object System.Drawing.Point(94, 48)
        $dl.Size = New-Object System.Drawing.Size(500, 22)
        $c.Controls.Add($dl)

        $sl = New-Object System.Windows.Forms.Label
        $sl.UseMnemonic = $false
        $sl.AutoEllipsis = $true
        $sl.Font = $fBtnMd
        $sl.Location = New-Object System.Drawing.Point(94, 74)
        $sl.Size = New-Object System.Drawing.Size(504, 22)
        $c.Controls.Add($sl)

        $bn = New-Object System.Windows.Forms.Button
        $bn.UseMnemonic = $false
        $bn.Text = $BtnText
        $bn.Font = $fBtnMd
        $bn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $bn.Location = New-Object System.Drawing.Point(616, 26)
        $bn.Size = New-Object System.Drawing.Size(218, 48)
        $c.Controls.Add($bn)

        return [PSCustomObject]@{ Card = $c; Badge = $bdg; Status = $sl; Btn = $bn }
    }

    $cBuild = & $newEssCard 218 "ButterCream Game" "Download and install the latest Windows release build." "Download Latest"
    $lnkVersions = New-Object System.Windows.Forms.LinkLabel
    $lnkVersions.Text = "Pick a specific version..."
    $lnkVersions.Font = $fSmall
    $lnkVersions.LinkColor = $t.Muted
    $lnkVersions.ActiveLinkColor = $t.Gold
    $lnkVersions.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lnkVersions.Location = New-Object System.Drawing.Point(616, 80)
    $lnkVersions.Size = New-Object System.Drawing.Size(218, 20)
    $lnkVersions.Add_LinkClicked({
        Show-BuildsDialog
        [void](Update-BuildStatus)
        Refresh-BcEasyEssentials
    })
    $cBuild.Card.Controls.Add($lnkVersions)

    $cBuild.Btn.Add_Click({
        $bNow = Update-BuildStatus
        $guNow = $script:gameUpdateInfo
        $wantDirect = (-not $bNow.HasNormal) -or ($guNow -and $guNow.updateAvailable -and $guNow.latestTag)
        if ($wantDirect) {
            $tagToGet = if ($guNow -and $guNow.latestTag) { [string]$guNow.latestTag } else { "latest" }
            [void](Invoke-BuildInstallConsole -ChannelName "release" -TagName $tagToGet)
            [void](Update-BuildStatus)
            Update-NvidiaBadge
            Update-SystemBar -Reprobe
        } else {
            Show-BuildsDialog
            [void](Update-BuildStatus)
        }
        Refresh-BcEasyEssentials
    })

    $cDir = & $newEssCard 354 "Game Folder" "Select your game folder (the one with the .exe file in it)." "Select Game Folder..."
    $cDir.Btn.Add_Click({
        Open-GameFolderBrowser
        [void](Update-GameFolderStatus -Persist)
        Refresh-BcEasyEssentials
    })

    $cDll = & $newEssCard 490 "Runtime DLLs" "Official D3D12 Agility SDK, DXC, DLSS, FSR & XeSS files." "Get DLLs..."
    $cDll.Btn.Add_Click({
        [void](Show-RuntimeDllsDialog)
        [void](Update-DllStatus)
        Refresh-BcEasyEssentials
    })

    & $addFootRule $pgEss
    $btnEssBack = New-Object System.Windows.Forms.Button
    $btnEssBack.UseMnemonic = $false
    $btnEssBack.Text = "<-  Back"
    $btnEssBack.Font = $fBtnMd
    $btnEssBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnEssBack.Location = New-Object System.Drawing.Point(28, 790)
    $btnEssBack.Size = New-Object System.Drawing.Size(130, 44)
    Set-BcEasyButtonTone $btnEssBack "espresso"
    $btnEssBack.Add_Click({ Set-BcEasyStep "welcome" })
    $pgEss.Controls.Add($btnEssBack)

    $lblEssFoot = New-Object System.Windows.Forms.Label
    $lblEssFoot.UseMnemonic = $false
    $lblEssFoot.Font = $fSub
    $lblEssFoot.BackColor = [System.Drawing.Color]::Transparent
    $lblEssFoot.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblEssFoot.Location = New-Object System.Drawing.Point(180, 798)
    $lblEssFoot.Size = New-Object System.Drawing.Size(740, 26)
    $pgEss.Controls.Add($lblEssFoot)

    $btnEssNext = New-Object System.Windows.Forms.Button
    $btnEssNext.UseMnemonic = $false
    $btnEssNext.Text = "Next  ->"
    $btnEssNext.Font = $fBtnLg
    $btnEssNext.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnEssNext.Location = New-Object System.Drawing.Point(($w - 268), 790)
    $btnEssNext.Size = New-Object System.Drawing.Size(240, 44)
    Set-BcEasyButtonTone $btnEssNext "muted"
    $btnEssNext.Add_Click({
        if ([string]$this.Tag -eq "muted") { return }
        Set-BcEasyStep "saves"
    })
    $pgEss.Controls.Add($btnEssNext)

    # --- Page 2: Save Importing ---
    $pgSaves = New-Object System.Windows.Forms.Panel
    $pgSaves.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pgSaves.BackColor = [System.Drawing.Color]::Transparent
    $pgSaves.Visible = $false
    $hostPnl.Controls.Add($pgSaves)

    $sLeft = [int](($w - 860) / 2)
    $lblSavTit = New-Object System.Windows.Forms.Label
    $lblSavTit.UseMnemonic = $false
    $lblSavTit.Text = "Import existing saves?"
    $lblSavTit.Font = $fTitle
    $lblSavTit.ForeColor = $t.Ink
    $lblSavTit.BackColor = [System.Drawing.Color]::Transparent
    $lblSavTit.Location = New-Object System.Drawing.Point($sLeft, 108)
    $lblSavTit.Size = New-Object System.Drawing.Size(860, 42)
    $pgSaves.Controls.Add($lblSavTit)

    $lblSavSub = New-Object System.Windows.Forms.Label
    $lblSavSub.UseMnemonic = $false
    $lblSavSub.Text = "Pick saves from another launcher/repo, create a new player profile, or skip to start fresh."
    $lblSavSub.Font = $fSub
    $lblSavSub.ForeColor = $t.Muted
    $lblSavSub.BackColor = [System.Drawing.Color]::Transparent
    $lblSavSub.Location = New-Object System.Drawing.Point($sLeft, 152)
    $lblSavSub.Size = New-Object System.Drawing.Size(860, 26)
    $pgSaves.Controls.Add($lblSavSub)

    $savCard = New-Object System.Windows.Forms.Panel
    $savCard.Location = New-Object System.Drawing.Point($sLeft, 198)
    $savCard.Size = New-Object System.Drawing.Size(860, 520)
    $savCard.BackColor = $t.Card
    $savCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pgSaves.Controls.Add($savCard)

    $lblSavListHdr = New-Object System.Windows.Forms.Label
    $lblSavListHdr.UseMnemonic = $false
    $lblSavListHdr.Text = "DETECTED SAVE SOURCES"
    $lblSavListHdr.Font = $fPill
    $lblSavListHdr.ForeColor = $t.Gold
    $lblSavListHdr.Location = New-Object System.Drawing.Point(24, 22)
    $lblSavListHdr.AutoSize = $true
    $savCard.Controls.Add($lblSavListHdr)

    $btnSavBrowseZip = New-Object System.Windows.Forms.Button
    $btnSavBrowseZip.UseMnemonic = $false
    $btnSavBrowseZip.Text = "Browse .zip..."
    $btnSavBrowseZip.Font = $fSmall
    $btnSavBrowseZip.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSavBrowseZip.Location = New-Object System.Drawing.Point(710, 14)
    $btnSavBrowseZip.Size = New-Object System.Drawing.Size(124, 32)
    Set-BcEasyButtonTone $btnSavBrowseZip "espresso"
    $btnSavBrowseZip.Add_Click({
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = "Select a save archive (.zip)"
        $ofd.Filter = "Zip Archives (*.zip)|*.zip|All Files (*.*)|*.*"
        if ($ofd.ShowDialog($Parent) -eq [System.Windows.Forms.DialogResult]::OK) {
            Populate-BcEasySaveSources @([PSCustomObject]@{ Label = ("Zip Archive (" + [System.IO.Path]::GetFileName($ofd.FileName) + ")"); SavesDir = $ofd.FileName; HasSaves = $true; SlotCount = 0; TotalBytes = (Get-Item -LiteralPath $ofd.FileName).Length })
        }
        $ofd.Dispose()
    })
    $savCard.Controls.Add($btnSavBrowseZip)

    $btnSavBrowse = New-Object System.Windows.Forms.Button
    $btnSavBrowse.UseMnemonic = $false
    $btnSavBrowse.Text = "Browse Folder..."
    $btnSavBrowse.Font = $fSmall
    $btnSavBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSavBrowse.Location = New-Object System.Drawing.Point(552, 14)
    $btnSavBrowse.Size = New-Object System.Drawing.Size(148, 32)
    Set-BcEasyButtonTone $btnSavBrowse "espresso"
    $btnSavBrowse.Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fbd.Description = "Select a folder containing saves from another launcher or prior ButterCream install"
        if ($fbd.ShowDialog($Parent) -eq [System.Windows.Forms.DialogResult]::OK) {
            $pickedDir = $fbd.SelectedPath
            $found = @()
            if (Get-Command Find-SaveSourcesInFolder -ErrorAction SilentlyContinue) {
                $found = @(Find-SaveSourcesInFolder -FolderPath $pickedDir -SourceHint "Selected Folder" -MaxDepth 4 -IncludeEmptyInstalls)
            }
            if ($found.Count -eq 0) {
                $found = @([PSCustomObject]@{ Source = "Selected Folder"; SavesPath = $pickedDir; RootPath = $pickedDir; HasSaves = $true; SlotCount = 0 })
            }
            Populate-BcEasySaveSources $found
        }
        $fbd.Dispose()
    })
    $savCard.Controls.Add($btnSavBrowse)

    $pnlSavList = New-Object System.Windows.Forms.Panel
    $pnlSavList.Location = New-Object System.Drawing.Point(24, 56)
    $pnlSavList.Size = New-Object System.Drawing.Size(810, 274)
    $pnlSavList.BackColor = $t.Bg
    $pnlSavList.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlSavList.AutoScroll = $true
    Set-DoubleBuffered $pnlSavList
    $savCard.Controls.Add($pnlSavList)

    $chkSavKeepSettings = New-Object System.Windows.Forms.CheckBox
    $chkSavKeepSettings.UseMnemonic = $false
    $chkSavKeepSettings.Text = "Keep my current in-game settings slot (recommended when importing someone else's saves)"
    $chkSavKeepSettings.Font = $fSmall
    $chkSavKeepSettings.ForeColor = $t.Muted
    $chkSavKeepSettings.Location = New-Object System.Drawing.Point(24, 344)
    $chkSavKeepSettings.Size = New-Object System.Drawing.Size(800, 24)
    $chkSavKeepSettings.Checked = $true
    $savCard.Controls.Add($chkSavKeepSettings)

    $savDiv = New-Object System.Windows.Forms.Panel
    $savDiv.Location = New-Object System.Drawing.Point(24, 384)
    $savDiv.Size = New-Object System.Drawing.Size(810, 1)
    $savDiv.BackColor = $t.Border
    $savCard.Controls.Add($savDiv)

    $lblSavProfHdr = New-Object System.Windows.Forms.Label
    $lblSavProfHdr.UseMnemonic = $false
    $lblSavProfHdr.Text = "OR CREATE / USE A NEW PROFILE"
    $lblSavProfHdr.Font = $fPill
    $lblSavProfHdr.ForeColor = $t.Gold
    $lblSavProfHdr.Location = New-Object System.Drawing.Point(24, 404)
    $lblSavProfHdr.AutoSize = $true
    $savCard.Controls.Add($lblSavProfHdr)

    $lblSavProfNote = New-Object System.Windows.Forms.Label
    $lblSavProfNote.UseMnemonic = $false
    $lblSavProfNote.Text = "Each profile keeps its own saves, keybinds, and graphics preferences."
    $lblSavProfNote.Font = $fSmall
    $lblSavProfNote.ForeColor = $t.Muted
    $lblSavProfNote.Location = New-Object System.Drawing.Point(24, 428)
    $lblSavProfNote.Size = New-Object System.Drawing.Size(810, 20)
    $savCard.Controls.Add($lblSavProfNote)

    $txtSavProf = New-Object System.Windows.Forms.TextBox
    $txtSavProf.Font = New-Object System.Drawing.Font("Segoe UI", 10.5, [System.Drawing.FontStyle]::Regular)
    $txtSavProf.BackColor = $t.Bg
    $txtSavProf.ForeColor = $t.Ink
    $txtSavProf.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtSavProf.Location = New-Object System.Drawing.Point(24, 456)
    $txtSavProf.Size = New-Object System.Drawing.Size(420, 30)
    $txtSavProf.Add_TextChanged({ Update-BcEasySavesActionState })
    $savCard.Controls.Add($txtSavProf)

    & $addFootRule $pgSaves
    $btnSavBack = New-Object System.Windows.Forms.Button
    $btnSavBack.UseMnemonic = $false
    $btnSavBack.Text = "<-  Back"
    $btnSavBack.Font = $fBtnMd
    $btnSavBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSavBack.Location = New-Object System.Drawing.Point(28, 790)
    $btnSavBack.Size = New-Object System.Drawing.Size(130, 44)
    Set-BcEasyButtonTone $btnSavBack "espresso"
    $btnSavBack.Add_Click({ Set-BcEasyStep "essentials" })
    $pgSaves.Controls.Add($btnSavBack)

    $lblSavFoot = New-Object System.Windows.Forms.Label
    $lblSavFoot.UseMnemonic = $false
    $lblSavFoot.Font = $fSmall
    $lblSavFoot.BackColor = [System.Drawing.Color]::Transparent
    $lblSavFoot.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblSavFoot.Location = New-Object System.Drawing.Point(174, 798)
    $lblSavFoot.Size = New-Object System.Drawing.Size(556, 26)
    $pgSaves.Controls.Add($lblSavFoot)

    $btnSavSkip = New-Object System.Windows.Forms.Button
    $btnSavSkip.UseMnemonic = $false
    $btnSavSkip.Text = "Skip"
    $btnSavSkip.Font = $fBtnMd
    $btnSavSkip.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSavSkip.Location = New-Object System.Drawing.Point(($w - 466), 790)
    $btnSavSkip.Size = New-Object System.Drawing.Size(140, 44)
    Set-BcEasyButtonTone $btnSavSkip "espresso"
    $btnSavSkip.Add_Click({ Set-BcEasyStep "presets" })
    $pgSaves.Controls.Add($btnSavSkip)

    $btnSavImport = New-Object System.Windows.Forms.Button
    $btnSavImport.UseMnemonic = $false
    $btnSavImport.Text = "Import Saves"
    $btnSavImport.Font = $fBtnLg
    $btnSavImport.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSavImport.Location = New-Object System.Drawing.Point(($w - 310), 790)
    $btnSavImport.Size = New-Object System.Drawing.Size(282, 44)
    Set-BcEasyButtonTone $btnSavImport "muted"
    $btnSavImport.Add_Click({
        if ([string]$this.Tag -eq "muted") { return }
        $sv = $script:easyState.Saves
        $profName = ([string]$sv.TxtProfile.Text).Trim()
        if ($profName -and (Get-Command New-LauncherProfile -ErrorAction SilentlyContinue)) {
            $pRes = New-LauncherProfile -RootDir $rootDir -Name $profName -CopySettingsFromId ""
            if ($pRes.Ok -and $pRes.Profile -and (Get-Command Set-ActiveLauncherProfile -ErrorAction SilentlyContinue)) {
                [void](Set-ActiveLauncherProfile -RootDir $rootDir -ProfileId $pRes.Profile.id)
                $script:activeProfile = $null
                $script:activeProfile = Get-ActiveProfilePaths
                if (Get-Command Refresh-FooterProfilePicker -ErrorAction SilentlyContinue) { Refresh-FooterProfilePicker }
            }
        }
        if ($sv.SelectedSource -and (Get-Command Import-LarpSaves -ErrorAction SilentlyContinue)) {
            $srcResolved = Resolve-BcEasySaveSource $sv.SelectedSource
            $srcPath = if ($srcResolved) { $srcResolved.Path } else { "" }
            if ([string]::IsNullOrWhiteSpace($srcPath)) {
                [System.Windows.Forms.MessageBox]::Show($Parent, "Could not resolve a valid folder or .zip path for the selected save source.", "Save Import", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
            $imp = Import-LarpSaves -Root $rootDir -Source $srcPath -ForceKeepLocalSettings:([bool]$sv.ChkKeepSettings.Checked)
            if (-not $imp.Ok) {
                [System.Windows.Forms.MessageBox]::Show($Parent, $imp.Message, "Save Import", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
        }
        Set-BcEasyStep "presets"
    })
    $pgSaves.Controls.Add($btnSavImport)

    # --- Page 3: Preset Selection (clean, zero settings clutter) ---
    $pgPre = New-Object System.Windows.Forms.Panel
    $pgPre.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pgPre.BackColor = [System.Drawing.Color]::Transparent
    $pgPre.Visible = $false
    $hostPnl.Controls.Add($pgPre)

    $pLeft = [int](($w - 900) / 2)
    $lblPreTit = New-Object System.Windows.Forms.Label
    $lblPreTit.UseMnemonic = $false
    $lblPreTit.Text = "Choose your graphics preset"
    $lblPreTit.Font = $fTitle
    $lblPreTit.ForeColor = $t.Ink
    $lblPreTit.BackColor = [System.Drawing.Color]::Transparent
    $lblPreTit.Location = New-Object System.Drawing.Point($pLeft, 100)
    $lblPreTit.Size = New-Object System.Drawing.Size(900, 40)
    $pgPre.Controls.Add($lblPreTit)

    $lblPreSub = New-Object System.Windows.Forms.Label
    $lblPreSub.UseMnemonic = $false
    $lblPreSub.Text = "We pre-selected the highest-quality preset that fits your GPU VRAM. Pick another if you like, or keep the default."
    $lblPreSub.Font = $fSub
    $lblPreSub.ForeColor = $t.Muted
    $lblPreSub.BackColor = [System.Drawing.Color]::Transparent
    $lblPreSub.Location = New-Object System.Drawing.Point($pLeft, 142)
    $lblPreSub.Size = New-Object System.Drawing.Size(900, 24)
    $pgPre.Controls.Add($lblPreSub)

    $pnlPreList = New-Object System.Windows.Forms.Panel
    $pnlPreList.Location = New-Object System.Drawing.Point($pLeft, 178)
    $pnlPreList.Size = New-Object System.Drawing.Size(900, 466)
    $pnlPreList.BackColor = $t.Bg
    $pnlPreList.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlPreList.AutoScroll = $true
    Set-DoubleBuffered $pnlPreList
    $pgPre.Controls.Add($pnlPreList)

    $pnlVramCard = New-Object System.Windows.Forms.Panel
    $pnlVramCard.Location = New-Object System.Drawing.Point($pLeft, 658)
    $pnlVramCard.Size = New-Object System.Drawing.Size(900, 62)
    $pnlVramCard.BackColor = $t.Card
    $pnlVramCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pgPre.Controls.Add($pnlVramCard)

    $lblPreVramTitle = New-Object System.Windows.Forms.Label
    $lblPreVramTitle.UseMnemonic = $false
    $lblPreVramTitle.Font = $fBtnMd
    $lblPreVramTitle.ForeColor = $t.Ok
    $lblPreVramTitle.Location = New-Object System.Drawing.Point(18, 10)
    $lblPreVramTitle.Size = New-Object System.Drawing.Size(864, 20)
    $pnlVramCard.Controls.Add($lblPreVramTitle)

    $pbPreVram = New-Object System.Windows.Forms.Panel
    $pbPreVram.Location = New-Object System.Drawing.Point(18, 36)
    $pbPreVram.Size = New-Object System.Drawing.Size(864, 14)
    $pbPreVram.BackColor = $t.Bg
    $pbPreVram.Add_Paint({
        param($s, $ev)
        $st2 = $script:easyState
        if (-not $st2 -or -not $st2.Presets) { return }
        $t2 = $script:BcEasyTheme
        $pct = [double]$st2.Presets.VramPct
        $fw = [int]([Math]::Round($s.Width * ([Math]::Max(0.0, [Math]::Min(100.0, $pct)) / 100.0)))
        if ($fw -gt 2) {
            $b = New-Object System.Drawing.SolidBrush($st2.Presets.VramCol)
            try { $ev.Graphics.FillRectangle($b, 0, 0, $fw, $s.Height) } finally { $b.Dispose() }
        }
        $p = New-Object System.Drawing.Pen($t2.BorderHi, 1)
        try { $ev.Graphics.DrawRectangle($p, 0, 0, ($s.Width - 1), ($s.Height - 1)) } finally { $p.Dispose() }
    })
    $pnlVramCard.Controls.Add($pbPreVram)

    $lblPreF10Hint = New-Object System.Windows.Forms.Label
    $lblPreF10Hint.UseMnemonic = $false
    $lblPreF10Hint.Text = "All individual settings are available in Advanced mode or in-game using F10."
    $lblPreF10Hint.Font = $fSmall
    $lblPreF10Hint.ForeColor = $t.Muted
    $lblPreF10Hint.BackColor = [System.Drawing.Color]::Transparent
    $lblPreF10Hint.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblPreF10Hint.Location = New-Object System.Drawing.Point($pLeft, 732)
    $lblPreF10Hint.Size = New-Object System.Drawing.Size(900, 22)
    $pgPre.Controls.Add($lblPreF10Hint)

    & $addFootRule $pgPre
    $btnPreBack = New-Object System.Windows.Forms.Button
    $btnPreBack.UseMnemonic = $false
    $btnPreBack.Text = "<-  Back"
    $btnPreBack.Font = $fBtnMd
    $btnPreBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnPreBack.Location = New-Object System.Drawing.Point(28, 790)
    $btnPreBack.Size = New-Object System.Drawing.Size(130, 44)
    Set-BcEasyButtonTone $btnPreBack "espresso"
    $btnPreBack.Add_Click({ Set-BcEasyStep "saves" -SkipAutoScan })
    $pgPre.Controls.Add($btnPreBack)

    $btnPreNext = New-Object System.Windows.Forms.Button
    $btnPreNext.UseMnemonic = $false
    $btnPreNext.Text = "Next (Use Default)  ->"
    $btnPreNext.Font = $fBtnLg
    $btnPreNext.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnPreNext.Location = New-Object System.Drawing.Point(($w - 308), 790)
    $btnPreNext.Size = New-Object System.Drawing.Size(280, 44)
    Set-BcEasyButtonTone $btnPreNext "gold"
    $btnPreNext.Add_Click({
        $ps = $script:easyState.Presets
        if ($ps -and $ps.SelectedId) {
            Update-PresetCards $ps.SelectedId
            Save-Prefs $ps.SelectedId $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Set-BcEasyStep "upgrades"
    })
    $pgPre.Controls.Add($btnPreNext)

    # --- Page 4: Performance Upgrades (wide open System Check & 1-Click Fixes) ---
    $pgUpg = New-Object System.Windows.Forms.Panel
    $pgUpg.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pgUpg.BackColor = [System.Drawing.Color]::Transparent
    $pgUpg.Visible = $false
    $hostPnl.Controls.Add($pgUpg)

    $uLeft = 36
    $uW = $w - 72
    $lblUpgTit = New-Object System.Windows.Forms.Label
    $lblUpgTit.UseMnemonic = $false
    $lblUpgTit.Text = "Performance Upgrades"
    $lblUpgTit.Font = $fTitle
    $lblUpgTit.ForeColor = $t.Ink
    $lblUpgTit.BackColor = [System.Drawing.Color]::Transparent
    $lblUpgTit.Location = New-Object System.Drawing.Point($uLeft, 88)
    $lblUpgTit.Size = New-Object System.Drawing.Size($uW, 40)
    $pgUpg.Controls.Add($lblUpgTit)

    $lblUpgSub = New-Object System.Windows.Forms.Label
    $lblUpgSub.UseMnemonic = $false
    $lblUpgSub.Text = "System requirements & optional 1-click performance boosts. Use the button inside any card to enable or toggle it directly."
    $lblUpgSub.Font = $fSub
    $lblUpgSub.ForeColor = $t.Muted
    $lblUpgSub.BackColor = [System.Drawing.Color]::Transparent
    $lblUpgSub.Location = New-Object System.Drawing.Point($uLeft, 130)
    $lblUpgSub.Size = New-Object System.Drawing.Size($uW, 24)
    $pgUpg.Controls.Add($lblUpgSub)

    $lblUpgSum = New-Object System.Windows.Forms.Label
    $lblUpgSum.UseMnemonic = $false
    $lblUpgSum.Font = $fBtnMd
    $lblUpgSum.BackColor = $t.Card
    $lblUpgSum.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $lblUpgSum.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $lblUpgSum.Padding = New-Object System.Windows.Forms.Padding(14, 0, 0, 0)
    $lblUpgSum.Location = New-Object System.Drawing.Point($uLeft, 162)
    $lblUpgSum.Size = New-Object System.Drawing.Size($uW, 36)
    $pgUpg.Controls.Add($lblUpgSum)

    $pnlUpgScroll = New-Object System.Windows.Forms.Panel
    $pnlUpgScroll.Location = New-Object System.Drawing.Point($uLeft, 208)
    $pnlUpgScroll.Size = New-Object System.Drawing.Size($uW, 554)
    $pnlUpgScroll.BackColor = $t.Bg
    $pnlUpgScroll.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlUpgScroll.AutoScroll = $true
    Set-DoubleBuffered $pnlUpgScroll
    $pgUpg.Controls.Add($pnlUpgScroll)

    & $addFootRule $pgUpg
    $btnUpgBack = New-Object System.Windows.Forms.Button
    $btnUpgBack.UseMnemonic = $false
    $btnUpgBack.Text = "<-  Back"
    $btnUpgBack.Font = $fBtnMd
    $btnUpgBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUpgBack.Location = New-Object System.Drawing.Point(28, 790)
    $btnUpgBack.Size = New-Object System.Drawing.Size(124, 44)
    Set-BcEasyButtonTone $btnUpgBack "espresso"
    $btnUpgBack.Add_Click({ Set-BcEasyStep "presets" })
    $pgUpg.Controls.Add($btnUpgBack)

    $btnUpgCheck = New-Object System.Windows.Forms.Button
    $btnUpgCheck.UseMnemonic = $false
    $btnUpgCheck.Text = "Check Again"
    $btnUpgCheck.Font = $fBtnMd
    $btnUpgCheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUpgCheck.Location = New-Object System.Drawing.Point(164, 790)
    $btnUpgCheck.Size = New-Object System.Drawing.Size(134, 44)
    Set-BcEasyButtonTone $btnUpgCheck "espresso"
    $btnUpgCheck.Add_Click({
        $script:gpuInfo = Get-GpuSummary
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
        Refresh-BcEasyUpgrades
    })
    $pgUpg.Controls.Add($btnUpgCheck)

    $btnUpgRestore = New-Object System.Windows.Forms.Button
    $btnUpgRestore.UseMnemonic = $false
    $btnUpgRestore.Text = "Restore PC Defaults..."
    $btnUpgRestore.Font = $fBtnMd
    $btnUpgRestore.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUpgRestore.Location = New-Object System.Drawing.Point(310, 790)
    $btnUpgRestore.Size = New-Object System.Drawing.Size(196, 44)
    Set-BcEasyButtonTone $btnUpgRestore "espresso"
    $btnUpgRestore.FlatAppearance.BorderColor = $t.Berry
    $btnUpgRestore.Add_Click({
        if (Show-RestorePcDefaultsDialog -OwnerForm $Parent) {
            $script:gpuInfo = Get-GpuSummary
            Update-NvidiaBadge
            Update-DevModeButtons
            Update-SystemBar -Reprobe
            Refresh-BcEasyUpgrades
        }
    })
    $pgUpg.Controls.Add($btnUpgRestore)

    $btnUpgAdv = New-Object System.Windows.Forms.Button
    $btnUpgAdv.UseMnemonic = $false
    $btnUpgAdv.Text = "Open Advanced"
    $btnUpgAdv.Font = $fBtnMd
    $btnUpgAdv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUpgAdv.Location = New-Object System.Drawing.Point(($w - 468), 790)
    $btnUpgAdv.Size = New-Object System.Drawing.Size(166, 44)
    Set-BcEasyButtonTone $btnUpgAdv "espresso"
    $btnUpgAdv.Add_Click({
        if ($script:prefs) {
            $script:prefs.welcomeChosen = $true
            $script:prefs.setupSeen = $true
            $script:prefs.uiMode = "advanced"
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Close-BcEasyMode
        Select-LauncherTab "play"
    })
    $pgUpg.Controls.Add($btnUpgAdv)

    $btnUpgDone = New-Object System.Windows.Forms.Button
    $btnUpgDone.UseMnemonic = $false
    $btnUpgDone.Text = "Next: Precompile & Launch  ->"
    $btnUpgDone.Font = $fBtnMd
    $btnUpgDone.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUpgDone.Location = New-Object System.Drawing.Point(($w - 308), 790)
    $btnUpgDone.Size = New-Object System.Drawing.Size(280, 44)
    Set-BcEasyButtonTone $btnUpgDone "gold"
    $btnUpgDone.Add_Click({
        Set-BcEasyStep "ready"
    })
    $pgUpg.Controls.Add($btnUpgDone)

    # --- Page 5: Precompile Shaders & Launch ---
    $pgReady = New-Object System.Windows.Forms.Panel
    $pgReady.Dock = [System.Windows.Forms.DockStyle]::Fill
    $pgReady.BackColor = [System.Drawing.Color]::Transparent
    $pgReady.Visible = $false
    $hostPnl.Controls.Add($pgReady)

    $rLeft = [int](($w - 860) / 2)
    $lblRdyTit = New-Object System.Windows.Forms.Label
    $lblRdyTit.UseMnemonic = $false
    $lblRdyTit.Text = "Precompile & Ready to Play"
    $lblRdyTit.Font = $fTitle
    $lblRdyTit.ForeColor = $t.Ink
    $lblRdyTit.BackColor = [System.Drawing.Color]::Transparent
    $lblRdyTit.Location = New-Object System.Drawing.Point($rLeft, 114)
    $lblRdyTit.Size = New-Object System.Drawing.Size(860, 42)
    $pgReady.Controls.Add($lblRdyTit)

    $lblRdySub = New-Object System.Windows.Forms.Label
    $lblRdySub.UseMnemonic = $false
    $lblRdySub.Font = $fSub
    $lblRdySub.ForeColor = $t.Muted
    $lblRdySub.BackColor = [System.Drawing.Color]::Transparent
    $lblRdySub.Location = New-Object System.Drawing.Point($rLeft, 158)
    $lblRdySub.Size = New-Object System.Drawing.Size(860, 24)
    $pgReady.Controls.Add($lblRdySub)

    # Card 1: Precompile Shaders & First-Boot Info
    $cardPre = New-Object System.Windows.Forms.Panel
    $cardPre.Location = New-Object System.Drawing.Point($rLeft, 206)
    $cardPre.Size = New-Object System.Drawing.Size(860, 250)
    $cardPre.BackColor = $t.Card
    $cardPre.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pgReady.Controls.Add($cardPre)

    $lblPreHdr = New-Object System.Windows.Forms.Label
    $lblPreHdr.UseMnemonic = $false
    $lblPreHdr.Text = "SHADER & PIPELINE PRECOMPILE"
    $lblPreHdr.Font = $fPill
    $lblPreHdr.ForeColor = $t.Gold
    $lblPreHdr.Location = New-Object System.Drawing.Point(24, 20)
    $lblPreHdr.AutoSize = $true
    $cardPre.Controls.Add($lblPreHdr)

    $lblRdyFreshBadge = New-Object System.Windows.Forms.Label
    $lblRdyFreshBadge.UseMnemonic = $false
    $lblRdyFreshBadge.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblRdyFreshBadge.Font = $fPill
    $lblRdyFreshBadge.Location = New-Object System.Drawing.Point(246, 17)
    $lblRdyFreshBadge.Size = New-Object System.Drawing.Size(130, 22)
    $cardPre.Controls.Add($lblRdyFreshBadge)

    $lblFirstBootInfo = New-Object System.Windows.Forms.Label
    $lblFirstBootInfo.UseMnemonic = $false
    $lblFirstBootInfo.Text = "Heads-up on your first boot: the game may take a few minutes to start while shaders compile for your GPU. Precompiling once ahead of time is the fastest way to smooth, stutter-free gameplay."
    $lblFirstBootInfo.Font = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Regular)
    $lblFirstBootInfo.ForeColor = $t.Ink
    $lblFirstBootInfo.Location = New-Object System.Drawing.Point(24, 52)
    $lblFirstBootInfo.Size = New-Object System.Drawing.Size(810, 44)
    $cardPre.Controls.Add($lblFirstBootInfo)

    $lblRdyFreshNote = New-Object System.Windows.Forms.Label
    $lblRdyFreshNote.UseMnemonic = $false
    $lblRdyFreshNote.Font = $fSmall
    $lblRdyFreshNote.ForeColor = $t.Gold
    $lblRdyFreshNote.Location = New-Object System.Drawing.Point(24, 102)
    $lblRdyFreshNote.Size = New-Object System.Drawing.Size(810, 38)
    $cardPre.Controls.Add($lblRdyFreshNote)

    $btnRdyScopeFull = New-Object System.Windows.Forms.Button
    $btnRdyScopeFull.UseMnemonic = $false
    $btnRdyScopeFull.Text = "Full Catalog (Recommended)"
    $btnRdyScopeFull.Font = $fBtnMd
    $btnRdyScopeFull.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyScopeFull.Location = New-Object System.Drawing.Point(24, 152)
    $btnRdyScopeFull.Size = New-Object System.Drawing.Size(256, 38)
    $btnRdyScopeFull.Add_Click({
        if ($script:prefs) {
            $script:prefs.precompileScope = "all"
            $script:prefs.precompileScopeChosen = $true
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            if (Get-Command Update-PrecompileScopeButtons -ErrorAction SilentlyContinue) { Update-PrecompileScopeButtons }
            if (Get-Command Update-ShaderFreshnessBadge -ErrorAction SilentlyContinue) { Update-ShaderFreshnessBadge }
        }
        Refresh-BcEasyReady
    })
    $cardPre.Controls.Add($btnRdyScopeFull)

    $btnRdyScopeUsed = New-Object System.Windows.Forms.Button
    $btnRdyScopeUsed.UseMnemonic = $false
    $btnRdyScopeUsed.Text = "Used Only (Faster Now)"
    $btnRdyScopeUsed.Font = $fBtnMd
    $btnRdyScopeUsed.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyScopeUsed.Location = New-Object System.Drawing.Point(292, 152)
    $btnRdyScopeUsed.Size = New-Object System.Drawing.Size(230, 38)
    $btnRdyScopeUsed.Add_Click({
        if ($script:prefs) {
            $script:prefs.precompileScope = "used"
            $script:prefs.precompileScopeChosen = $true
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            if (Get-Command Update-PrecompileScopeButtons -ErrorAction SilentlyContinue) { Update-PrecompileScopeButtons }
            if (Get-Command Update-ShaderFreshnessBadge -ErrorAction SilentlyContinue) { Update-ShaderFreshnessBadge }
        }
        Refresh-BcEasyReady
    })
    $cardPre.Controls.Add($btnRdyScopeUsed)

    $btnRdyPrecompile = New-Object System.Windows.Forms.Button
    $btnRdyPrecompile.UseMnemonic = $false
    $btnRdyPrecompile.Text = "Precompile Full Catalog"
    $btnRdyPrecompile.Font = $fBtnMd
    $btnRdyPrecompile.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyPrecompile.Location = New-Object System.Drawing.Point(568, 148)
    $btnRdyPrecompile.Size = New-Object System.Drawing.Size(266, 46)
    $btnRdyPrecompile.Add_Click({
        if ([string]$this.Tag -eq "muted") { return }
        if (Test-LarpProcessRunning) {
            [System.Windows.Forms.MessageBox]::Show($Parent, "Close the running game before precompiling shaders.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $gNow = Update-GameFolderStatus
        if (-not $gNow.Valid) { return }
        $useAll = ($script:prefs -and $script:prefs.precompileScope -eq "all")
        $afterCb = {
            if ($script:easyState -and $script:easyState.Step -eq "ready") {
                Refresh-BcEasyReady
            }
        }
        [void](Invoke-PrecompileShaders -SelectedGameDir $gNow.Path -AllPipelines:$useAll -OwnerForm $Parent -AfterComplete $afterCb)
    })
    $cardPre.Controls.Add($btnRdyPrecompile)

    $lblPreTip = New-Object System.Windows.Forms.Label
    $lblPreTip.UseMnemonic = $false
    $lblPreTip.Text = "Tip: You can cancel precompiling anytime and resume later. Updates check automatically if shaders need rebuilding."
    $lblPreTip.Font = $fSmall
    $lblPreTip.ForeColor = $t.Subtle
    $lblPreTip.Location = New-Object System.Drawing.Point(24, 210)
    $lblPreTip.Size = New-Object System.Drawing.Size(810, 22)
    $cardPre.Controls.Add($lblPreTip)

    # Card 2: Launch Game & Advanced Settings
    $cardGo = New-Object System.Windows.Forms.Panel
    $cardGo.Location = New-Object System.Drawing.Point($rLeft, 480)
    $cardGo.Size = New-Object System.Drawing.Size(860, 174)
    $cardGo.BackColor = $t.Card
    $cardGo.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pgReady.Controls.Add($cardGo)

    $lblGoHdr = New-Object System.Windows.Forms.Label
    $lblGoHdr.UseMnemonic = $false
    $lblGoHdr.Text = "ALL SET - JUMP IN OR TWEAK SETTINGS"
    $lblGoHdr.Font = $fPill
    $lblGoHdr.ForeColor = $t.Gold
    $lblGoHdr.Location = New-Object System.Drawing.Point(24, 20)
    $lblGoHdr.AutoSize = $true
    $cardGo.Controls.Add($lblGoHdr)

    $lblGoDesc = New-Object System.Windows.Forms.Label
    $lblGoDesc.UseMnemonic = $false
    $lblGoDesc.Text = "In-game keys: F9 = Performance Overlay   |   F10 = Settings Menu   |   F7 = First Person"
    $lblGoDesc.Font = $fSub
    $lblGoDesc.ForeColor = $t.Muted
    $lblGoDesc.Location = New-Object System.Drawing.Point(24, 48)
    $lblGoDesc.Size = New-Object System.Drawing.Size(810, 24)
    $cardGo.Controls.Add($lblGoDesc)

    $btnRdyLaunch = New-Object System.Windows.Forms.Button
    $btnRdyLaunch.UseMnemonic = $false
    $btnRdyLaunch.Text = "LAUNCH GAME"
    $btnRdyLaunch.Font = New-Object System.Drawing.Font("Segoe UI", 14, [System.Drawing.FontStyle]::Bold)
    $btnRdyLaunch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyLaunch.Location = New-Object System.Drawing.Point(24, 92)
    $btnRdyLaunch.Size = New-Object System.Drawing.Size(446, 56)
    Set-BcEasyButtonTone $btnRdyLaunch "gold"
    $btnRdyLaunch.Add_Click({
        if ($script:prefs) {
            $script:prefs.welcomeChosen = $true
            $script:prefs.setupSeen = $true
            $script:prefs.uiMode = "easy"
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Close-BcEasyMode
        Update-VramBudgetUi
        Select-LauncherTab "play"
        Invoke-MainLaunchFlow -Mode "normal"
    })
    $cardGo.Controls.Add($btnRdyLaunch)

    $btnRdyAdv = New-Object System.Windows.Forms.Button
    $btnRdyAdv.UseMnemonic = $false
    $btnRdyAdv.Text = "Advanced Settings"
    $btnRdyAdv.Font = $fBtnLg
    $btnRdyAdv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyAdv.Location = New-Object System.Drawing.Point(490, 92)
    $btnRdyAdv.Size = New-Object System.Drawing.Size(344, 56)
    Set-BcEasyButtonTone $btnRdyAdv "espresso"
    $btnRdyAdv.Add_Click({
        if ($script:prefs) {
            $script:prefs.welcomeChosen = $true
            $script:prefs.setupSeen = $true
            $script:prefs.uiMode = "advanced"
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Close-BcEasyMode
        Update-VramBudgetUi
        Select-LauncherTab "play"
    })
    $cardGo.Controls.Add($btnRdyAdv)

    & $addFootRule $pgReady
    $btnRdyBack = New-Object System.Windows.Forms.Button
    $btnRdyBack.UseMnemonic = $false
    $btnRdyBack.Text = "<-  Back"
    $btnRdyBack.Font = $fBtnMd
    $btnRdyBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyBack.Location = New-Object System.Drawing.Point(28, 790)
    $btnRdyBack.Size = New-Object System.Drawing.Size(130, 44)
    Set-BcEasyButtonTone $btnRdyBack "espresso"
    $btnRdyBack.Add_Click({ Set-BcEasyStep "upgrades" })
    $pgReady.Controls.Add($btnRdyBack)

    $lblRdyFoot = New-Object System.Windows.Forms.Label
    $lblRdyFoot.UseMnemonic = $false
    $lblRdyFoot.Text = "Press Easy Setup... on Setup anytime to revisit this wizard."
    $lblRdyFoot.Font = $fSmall
    $lblRdyFoot.ForeColor = $t.Subtle
    $lblRdyFoot.BackColor = [System.Drawing.Color]::Transparent
    $lblRdyFoot.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $lblRdyFoot.Location = New-Object System.Drawing.Point(174, 798)
    $lblRdyFoot.Size = New-Object System.Drawing.Size(($w - 386), 24)
    $pgReady.Controls.Add($lblRdyFoot)

    $btnRdyFluxer = New-Object System.Windows.Forms.Button
    $btnRdyFluxer.UseMnemonic = $false
    $btnRdyFluxer.Text = "Join Fluxer"
    $btnRdyFluxer.Font = $fBtnMd
    $btnRdyFluxer.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRdyFluxer.Location = New-Object System.Drawing.Point(($w - 196), 790)
    $btnRdyFluxer.Size = New-Object System.Drawing.Size(168, 44)
    Set-BcEasyButtonTone $btnRdyFluxer "espresso"
    $btnRdyFluxer.FlatAppearance.BorderColor = $t.Gold
    $btnRdyFluxer.ForeColor = $t.Gold
    $btnRdyFluxer.Add_Click({
        $fluxUrl = if ($script:fluxerInviteUrl) { [string]$script:fluxerInviteUrl } else { "https://fluxer.gg/umf5T7Qd" }
        try {
            Start-Process $fluxUrl | Out-Null
        } catch {
            [System.Windows.Forms.MessageBox]::Show(
                $Parent,
                "Join our Fluxer community with bug reports or to discuss new features:`r`n`r`n$fluxUrl",
                "Join ButterCream on Fluxer",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
        }
    })
    $pgReady.Controls.Add($btnRdyFluxer)

    # Place all 5 wizard pages cleanly below the 72px header chrome (zero overlap in live WinForms and DrawToBitmap)
    foreach ($pgShift in @($pgEss, $pgSaves, $pgPre, $pgUpg, $pgReady)) {
        $pgShift.Dock = [System.Windows.Forms.DockStyle]::None
        $pgShift.Location = New-Object System.Drawing.Point(0, 72)
        $pgShift.Size = New-Object System.Drawing.Size($w, ($h - 72))
        foreach ($ctrl in $pgShift.Controls) {
            $ctrl.Top = $ctrl.Top - 72
        }
    }
    $chrome.BringToFront()

    $script:easyState = @{
        Parent         = $Parent
        Host           = $hostPnl
        Chrome         = $chrome
        SplashBg       = $splashBg
        PageBg         = $pageBg
        HeroLogo       = $heroLogo
        CornerLogo     = $cornerLogo
        HeroPic        = $picHero
        BtnEasyStart   = $btnEasyStart
        BtnAdvSkip     = $btnAdvSkip
        ThemeCards     = $themeCards
        HiddenControls = $hidden
        Step           = $InitialStep
        StepPills      = $stepPills
        StepPillLabels = $stepPillLabels
        Pages          = @{ welcome = $pgWelcome; essentials = $pgEss; saves = $pgSaves; presets = $pgPre; upgrades = $pgUpg; ready = $pgReady }
        Ess            = @{
            BuildBadge  = $cBuild.Badge; BuildStatus = $cBuild.Status; BuildBtn = $cBuild.Btn
            DirBadge    = $cDir.Badge;   DirStatus   = $cDir.Status;   DirBtn   = $cDir.Btn
            DllBadge    = $cDll.Badge;   DllStatus   = $cDll.Status;   DllBtn   = $cDll.Btn
            FootHint    = $lblEssFoot;   BtnNext     = $btnEssNext
        }
        Saves          = @{
            Scanned        = $false
            SelectedSource = $null
            ListPanel      = $pnlSavList
            RowButtons     = @()
            ChkKeepSettings = $chkSavKeepSettings
            TxtProfile     = $txtSavProf
            BtnImport      = $btnSavImport
            FootHint       = $lblSavFoot
        }
        Presets        = @{
            ListPanel  = $pnlPreList
            VramTitle  = $lblPreVramTitle
            VramBar    = $pbPreVram
            VramPct    = 0.0
            VramCol    = $t.Ok
            BtnNext    = $btnPreNext
            SelectedId = ""
            Fit        = $null
            Cards      = @{}
        }
        Upgrades       = @{
            Summary = $lblUpgSum
            Scroll  = $pnlUpgScroll
        }
        Ready          = @{
            SubSummary    = $lblRdySub
            FreshBadge    = $lblRdyFreshBadge
            FreshNote     = $lblRdyFreshNote
            BtnScopeFull  = $btnRdyScopeFull
            BtnScopeUsed  = $btnRdyScopeUsed
            BtnPrecompile = $btnRdyPrecompile
            BtnLaunch     = $btnRdyLaunch
            BtnAdv        = $btnRdyAdv
            BtnFluxer     = $btnRdyFluxer
        }
    }

    Invoke-LockedRedraw $Parent {
        foreach ($c in @($Parent.Controls)) {
            if ($c -and $c -ne $hostPnl -and $c.Visible) {
                $hidden.Add($c)
                $c.Visible = $false
            }
        }
        $Parent.Controls.Add($hostPnl)
        $hostPnl.BringToFront()
    }
    Set-BcEasyStep $InitialStep -SkipAutoScan:$SkipAutoScan
}
