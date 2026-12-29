[CmdletBinding()]
param(
    [string]$Title = "ButterCream Launcher",
    [string]$InitialStatus = "Opening ButterCream Launcher...",
    [string]$StatusFile = "",
    [string]$ReadyEventName = "Local\ButterCreme-Launcher-Ready",
    [int]$WatchPid = 0,
    [int]$MaxSeconds = 25,
    [switch]$LaunchLauncher,
    [string]$LauncherScript = "",
    [string]$IconPath = "",
    [string]$CaptureTo = "",
    [string]$ThemeId = "",
    [string]$PrefsPath = "",
    [string]$ThemesPath = ""
)

$ErrorActionPreference = "SilentlyContinue"
$binDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($StatusFile)) {
    $spRoot = Split-Path -Parent $binDir
    $spTmp = if ($spRoot) { Join-Path $spRoot "tmp" } else { "" }
    try {
        if ($spTmp) {
            if (-not (Test-Path -LiteralPath $spTmp -PathType Container)) {
                New-Item -ItemType Directory -Path $spTmp -Force -ErrorAction Stop | Out-Null
            }
            $StatusFile = Join-Path $spTmp "bc-launcher-splash.status"
        }
    } catch { $StatusFile = "" }
    if ([string]::IsNullOrWhiteSpace($StatusFile)) {
        $StatusFile = Join-Path ([System.IO.Path]::GetTempPath()) "bc-launcher-splash.status"
    }
}
if ([string]::IsNullOrWhiteSpace($LauncherScript)) {
    $LauncherScript = Join-Path $binDir "launcher.ps1"
}
if ([string]::IsNullOrWhiteSpace($IconPath)) {
    $IconPath = Join-Path $binDir "buttercream.ico"
    if (-not (Test-Path -LiteralPath $IconPath -PathType Leaf)) {
        $IconPath = Join-Path $binDir "buttercreme.ico"
    }
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Start-LauncherProcess {
    if (-not (Test-Path -LiteralPath $LauncherScript -PathType Leaf)) { return $null }
    $rootDir = Split-Path -Parent $binDir
    $psExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
    if (-not (Test-Path -LiteralPath $psExe -PathType Leaf)) { $psExe = "powershell.exe" }
    $conhostExe = Join-Path $env:SystemRoot "System32\conhost.exe"
    if (Test-Path -LiteralPath $conhostExe -PathType Leaf) {
        $argStr = '--headless "{0}" -NoProfile -ExecutionPolicy Bypass -STA -File "{1}"' -f $psExe, $LauncherScript
        try {
            $proc = Start-Process -FilePath $conhostExe -ArgumentList $argStr -WorkingDirectory $rootDir -PassThru -ErrorAction Stop
            if ($proc) { return $proc }
        } catch {}
    }
    $argStr = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "{0}"' -f $LauncherScript
    return (Start-Process -FilePath $psExe -ArgumentList $argStr -WorkingDirectory $rootDir -PassThru)
}

# If main launcher GUI is already running, hand straight off so it shows its focus/already-running dialog.
if ([string]::IsNullOrWhiteSpace($CaptureTo) -and $LaunchLauncher) {
    $existingGui = $null
    try {
        if ([System.Threading.Mutex]::TryOpenExisting("Local\ButterCreme-Launcher-Gui", [ref]$existingGui)) {
            if ($existingGui) { $existingGui.Dispose() }
            [void](Start-LauncherProcess)
            exit 0
        }
    } catch {}
}

# Single-instance splash mutex so duplicate callers never stack two splash windows.
$splashMutex = $null
$splashMutexHeld = $false
if ([string]::IsNullOrWhiteSpace($CaptureTo)) {
    try {
        $splashMutex = New-Object System.Threading.Mutex($false, "Local\ButterCreme-Launcher-Splash")
        try {
            $splashMutexHeld = $splashMutex.WaitOne(0)
        } catch [System.Threading.AbandonedMutexException] {
            $splashMutexHeld = $true
        }
        if (-not $splashMutexHeld) {
            try { $splashMutex.Dispose() } catch {}
            $splashMutex = $null
            if ($LaunchLauncher) { [void](Start-LauncherProcess) }
            exit 0
        }
    } catch {
        $splashMutex = $null
        $splashMutexHeld = $false
    }
}

# Prepare manual-reset ready signal (always reset fresh when splash owns startup).
$readyEvent = $null
if ([string]::IsNullOrWhiteSpace($CaptureTo)) {
    try {
        $readyEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::ManualReset, $ReadyEventName)
        [void]$readyEvent.Reset()
    } catch {
        $readyEvent = $null
    }
    try {
        [System.IO.File]::WriteAllText($StatusFile, $InitialStatus, $utf8NoBom)
    } catch {}
}

try {
    if (-not ("BcSplashDpi" -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class BcSplashDpi {
    [DllImport("user32.dll")]
    public static extern bool SetProcessDpiAwarenessContext(IntPtr dpiContext);
}
"@ -ErrorAction SilentlyContinue
    }
    if ("BcSplashDpi" -as [type]) {
        [void][BcSplashDpi]::SetProcessDpiAwarenessContext([IntPtr](-5))
    }
} catch {}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# Official ButterCream tokens (follows launcher-prefs.json overlayTheme when themes.ps1 is present)
$colBg       = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C Dark Espresso
$colCard     = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512 Mocha Roast
$colTrack    = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19 Cocoa Velvet
$colBorderHi = [System.Drawing.Color]::FromArgb(102, 81, 66)    # #665142 Caramel Edge
$colGold     = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A ButterCream Gold
$colBerry    = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C Berry Frosting Rose
$colText     = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4 Vanilla Frosting
$colMuted    = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6 Warm Oat
$colSubtle   = [System.Drawing.Color]::FromArgb(140, 120, 104)  # #8C7868 Cinnamon Mist
try {
    $spThemes = $ThemesPath
    if ([string]::IsNullOrWhiteSpace($spThemes) -or -not (Test-Path -LiteralPath $spThemes -PathType Leaf)) {
        $spThemes = Join-Path $binDir "themes.ps1"
    }
    if ((-not (Test-Path -LiteralPath $spThemes -PathType Leaf)) -and -not [string]::IsNullOrWhiteSpace($PrefsPath)) {
        $prefsRoot = Split-Path -Parent $PrefsPath
        if ($prefsRoot) { $spThemes = Join-Path $prefsRoot "bin\themes.ps1" }
    }
    if ($spThemes -and (Test-Path -LiteralPath $spThemes -PathType Leaf)) {
        . $spThemes
        $spPrefs = $PrefsPath
        if ([string]::IsNullOrWhiteSpace($spPrefs)) {
            $spRoot = Split-Path -Parent $binDir
            $spPrefs = Join-Path $spRoot "launcher-prefs.json"
        }
        $spThemeId = if (-not [string]::IsNullOrWhiteSpace($ThemeId)) {
            Resolve-BcThemeId $ThemeId
        } else {
            Read-BcThemeIdFromPrefs $spPrefs
        }
        $spSpec = Get-BcThemeSpec $spThemeId
        $colBg       = $spSpec.Bg
        $colCard     = $spSpec.Card
        $colTrack    = $spSpec.Surface
        $colBorderHi = $spSpec.BorderHi
        $colGold     = $spSpec.Accent
        $colBerry    = $spSpec.Accent2
        $colText     = $spSpec.Ink
        $colMuted    = $spSpec.Muted
        $colSubtle   = $spSpec.Subtle
    }
} catch {}

$fontTitle  = New-Object System.Drawing.Font("Segoe UI", 13.0, [System.Drawing.FontStyle]::Bold)
$fontStatus = New-Object System.Drawing.Font("Segoe UI", 9.0, [System.Drawing.FontStyle]::Regular)
$fontHint   = New-Object System.Drawing.Font("Segoe UI", 8.0, [System.Drawing.FontStyle]::Regular)

$icoBmp = $null
if (-not [string]::IsNullOrWhiteSpace($IconPath) -and (Test-Path -LiteralPath $IconPath -PathType Leaf)) {
    try {
        # .NET Framework 4.8 Icon.ToBitmap() fails on PNG-compressed ICO frames; decode the embedded PNG directly.
        $rawIco = [System.IO.File]::ReadAllBytes($IconPath)
        if ($rawIco.Length -ge 22 -and [System.BitConverter]::ToUInt16($rawIco, 0) -eq 0 -and [System.BitConverter]::ToUInt16($rawIco, 2) -eq 1) {
            $cnt = [System.BitConverter]::ToUInt16($rawIco, 4)
            $bestOff = -1; $bestLen = 0; $bestDiff = 9999
            for ($idx = 0; $idx -lt $cnt; $idx++) {
                $ent = 6 + ($idx * 16)
                if (($ent + 16) -gt $rawIco.Length) { break }
                $ew = [int]$rawIco[$ent]; if ($ew -eq 0) { $ew = 256 }
                $elen = [int][System.BitConverter]::ToUInt32($rawIco, $ent + 8)
                $eoff = [int][System.BitConverter]::ToUInt32($rawIco, $ent + 12)
                if ($eoff -lt 0 -or $elen -lt 8 -or ($eoff + $elen) -gt $rawIco.Length) { continue }
                $isPng = ($rawIco[$eoff] -eq 0x89 -and $rawIco[$eoff + 1] -eq 0x50 -and $rawIco[$eoff + 2] -eq 0x4E -and $rawIco[$eoff + 3] -eq 0x47)
                if (-not $isPng) { continue }
                $diff = [Math]::Abs($ew - 64)
                if ($ew -ge 48 -and $diff -lt $bestDiff) {
                    $bestDiff = $diff; $bestOff = $eoff; $bestLen = $elen
                } elseif ($bestOff -lt 0) {
                    $bestOff = $eoff; $bestLen = $elen
                }
            }
            if ($bestOff -ge 0) {
                $ms = New-Object System.IO.MemoryStream($rawIco, $bestOff, $bestLen, $false)
                try {
                    $img = [System.Drawing.Image]::FromStream($ms)
                    try {
                        $icoBmp = New-Object System.Drawing.Bitmap($img)
                    } finally {
                        $img.Dispose()
                    }
                } finally {
                    $ms.Dispose()
                }
            }
        }
    } catch {
        $icoBmp = $null
    }
}

$form = New-Object System.Windows.Forms.Form
$form.Text = $Title
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
$form.ClientSize = New-Object System.Drawing.Size(440, 154)
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$form.BackColor = $colBg
$form.ForeColor = $colText
$form.ShowInTaskbar = $false
$form.TopMost = $true
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None

try {
    $pi = $form.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"Instance,NonPublic")
    if ($pi) { $pi.SetValue($form, $true, $null) }
} catch {}

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.UseMnemonic = $false
$lblTitle.Text = $Title
$lblTitle.Font = $fontTitle
$lblTitle.ForeColor = $colText
$lblTitle.BackColor = [System.Drawing.Color]::Transparent
$lblTitle.Location = New-Object System.Drawing.Point(86, 30)
$lblTitle.Size = New-Object System.Drawing.Size(330, 28)
$form.Controls.Add($lblTitle)

$lblStatus = New-Object System.Windows.Forms.Label
$lblStatus.UseMnemonic = $false
$lblStatus.Text = $InitialStatus
$lblStatus.Font = $fontStatus
$lblStatus.ForeColor = $colMuted
$lblStatus.BackColor = [System.Drawing.Color]::Transparent
$lblStatus.Location = New-Object System.Drawing.Point(86, 61)
$lblStatus.Size = New-Object System.Drawing.Size(330, 22)
$lblStatus.AutoEllipsis = $true
$form.Controls.Add($lblStatus)

$lblHint = New-Object System.Windows.Forms.Label
$lblHint.UseMnemonic = $false
$lblHint.Text = "Starting up - please wait..."
$lblHint.Font = $fontHint
$lblHint.ForeColor = $colSubtle
$lblHint.BackColor = [System.Drawing.Color]::Transparent
$lblHint.Location = New-Object System.Drawing.Point(86, 84)
$lblHint.Size = New-Object System.Drawing.Size(330, 18)
$form.Controls.Add($lblHint)

$script:phase = if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) { 0.34 } else { 0.0 }
$script:launchedPid = $WatchPid
$script:lastStatus = $InitialStatus
$script:sw = [System.Diagnostics.Stopwatch]::StartNew()
$script:lastTickMs = 0

$form.Add_Paint({
    param($s, $ev)
    $g = $ev.Graphics
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = $s.ClientSize.Width
    $h = $s.ClientSize.Height

    # Subtle mocha inner card band
    $cardBrush = New-Object System.Drawing.SolidBrush($colCard)
    try { $g.FillRectangle($cardBrush, 1, 3, ($w - 2), ($h - 4)) } finally { $cardBrush.Dispose() }

    # Signature top 3px Gold -> Berry gradient bar
    $topRect = New-Object System.Drawing.Rectangle(0, 0, $w, 3)
    $topBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $topRect, $colGold, $colBerry, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal
    )
    try { $g.FillRectangle($topBrush, $topRect) } finally { $topBrush.Dispose() }

    # 1px Caramel Edge outer border
    $borderPen = New-Object System.Drawing.Pen($colBorderHi, 1)
    try { $g.DrawRectangle($borderPen, 0, 0, ($w - 1), ($h - 1)) } finally { $borderPen.Dispose() }

    # Cupcake badge on left
    if ($icoBmp) {
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($icoBmp, 24, 34, 48, 48)
    } else {
        $ringBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            (New-Object System.Drawing.Rectangle(24, 34, 48, 48)),
            $colGold, $colBerry, [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal
        )
        $innerBrush = New-Object System.Drawing.SolidBrush($colBg)
        $dotBrush = New-Object System.Drawing.SolidBrush($colGold)
        try {
            $g.FillEllipse($ringBrush, 24, 34, 48, 48)
            $g.FillEllipse($innerBrush, 27, 37, 42, 42)
            $g.FillEllipse($dotBrush, 41, 51, 14, 14)
        } finally {
            $ringBrush.Dispose()
            $innerBrush.Dispose()
            $dotBrush.Dispose()
        }
    }

    # Animated indeterminate progress bar
    $barX = 24
    $barY = 122
    $barW = $w - 48
    $barH = 8
    $trackBrush = New-Object System.Drawing.SolidBrush($colTrack)
    try { $g.FillRectangle($trackBrush, $barX, $barY, $barW, $barH) } finally { $trackBrush.Dispose() }

    $segW = 132
    $travel = $barW - $segW
    $pos = 0.5 - 0.5 * [Math]::Cos($script:phase * [Math]::PI * 2.0)
    $sx = $barX + [int][Math]::Round($pos * $travel)
    $segRect = New-Object System.Drawing.Rectangle($sx, $barY, $segW, $barH)
    $segBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
        $segRect, $colGold, $colBerry, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal
    )
    try { $g.FillRectangle($segBrush, $segRect) } finally { $segBrush.Dispose() }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 30
$timer.Add_Tick({
    $elapsedSec = $script:sw.Elapsed.TotalSeconds
    if ($elapsedSec -ge $MaxSeconds) {
        $timer.Stop()
        $form.Close()
        return
    }
    if ($readyEvent) {
        try {
            if ($readyEvent.WaitOne(0)) {
                $timer.Stop()
                $form.Close()
                return
            }
        } catch {}
    }
    # Check status file ~every 120ms for live step text or close sentinel
    $nowMs = $script:sw.ElapsedMilliseconds
    if (($nowMs - $script:lastTickMs) -ge 120) {
        $script:lastTickMs = $nowMs
        if ($script:launchedPid -gt 0) {
            try {
                $proc = Get-Process -Id $script:launchedPid -ErrorAction SilentlyContinue
                if (-not $proc -or $proc.HasExited) {
                    $timer.Stop()
                    $form.Close()
                    return
                }
            } catch {}
        }
        try {
            if (Test-Path -LiteralPath $StatusFile -PathType Leaf) {
                $txt = [System.IO.File]::ReadAllText($StatusFile).Trim()
                if ($txt -eq "__CLOSE__") {
                    $timer.Stop()
                    $form.Close()
                    return
                }
                if (-not [string]::IsNullOrWhiteSpace($txt) -and $txt -ne $script:lastStatus) {
                    $script:lastStatus = $txt
                    $lblStatus.Text = $txt
                }
            }
        } catch {}
    }
    $script:phase = ($script:phase + 0.018) % 1.0
    $form.Invalidate((New-Object System.Drawing.Rectangle(24, 120, ($form.ClientSize.Width - 48), 12)))
})

$form.Add_Shown({
    $form.Refresh()
    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        $form.Close()
        return
    }
    if ($LaunchLauncher) {
        $proc = Start-LauncherProcess
        if ($proc) { $script:launchedPid = $proc.Id }
        else { $form.Close(); return }
    }
    $timer.Start()
})

try {
    [void]$form.ShowDialog()
} finally {
    try { $timer.Stop(); $timer.Dispose() } catch {}
    if ($icoBmp) { try { $icoBmp.Dispose() } catch {} }
    try { $fontTitle.Dispose(); $fontStatus.Dispose(); $fontHint.Dispose() } catch {}
    try { $form.Dispose() } catch {}
    if ($readyEvent) { try { $readyEvent.Dispose() } catch {} }
    if ($splashMutex) {
        try { if ($splashMutexHeld) { $splashMutex.ReleaseMutex() } } catch {}
        try { $splashMutex.Dispose() } catch {}
    }
}
exit 0
