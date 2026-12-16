[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("maxfps", "balanced", "seriess", "seriesx", "maxsettings", "ingame")]
    [string]$Preset,

    [Parameter(Mandatory = $true)]
    [string]$GameDir,

    [ValidateSet("precompile", "fast")]
    [string]$PipelineMode = "precompile",

    [ValidateSet("release", "diag")]
    [string]$Channel = "release",

    [int]$PerfOverlay = 1,
    [switch]$SetHighPerfGpu,
    [switch]$NoPauseOnError,

    [string]$Resolution = "",
    [string]$KeptMipsMb = "",
    [int]$DrawScale = 100,
    [int]$CrowdDensity = 100,
    [int]$TrafficDensity = 100,
    [int]$Fov = 0,
    [string]$SavesDir = "",
    [int]$StreamBudgetMb = 0,
    [string]$OverlayTheme = "",
    [switch]$Compact8GbAmd,
    [switch]$Compact6Gb,
    [switch]$NoLauncherSync,
    [switch]$UltimateEdition,
    [switch]$EnableMfgUnlocker,
    [switch]$LauncherManaged,
    [switch]$NoLaunch,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Continue"

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$isDiag = ($Channel -eq "diag")
$exeName = if ($isDiag) { "larp-diag.exe" } else { "larp.exe" }
$larpExe = Join-Path $binDir $exeName
$cleanGameDir = $GameDir.Trim().Trim('"').TrimEnd('\', '/')
$gameExe = Join-Path $cleanGameDir "game_scarlett_master.exe"

if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf)) {
    if ($isDiag) {
        Write-Host "[ERROR] Diagnostic build not installed: $larpExe" -ForegroundColor Red
        Write-Host "        Open the launcher -> 'Diagnostics...' -> 'Download / Switch Diag...'." -ForegroundColor Yellow
    } else {
        Write-Host "[ERROR] Game build not installed: $larpExe" -ForegroundColor Red
        Write-Host "        Open the launcher -> 'Versions & Download...' -> 'Install Normal Build'." -ForegroundColor Yellow
    }
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 1
}

if (-not (Test-Path -LiteralPath $gameExe -PathType Leaf)) {
    Write-Host "[ERROR] Missing game executable: $gameExe" -ForegroundColor Red
    Write-Host "        Point the launcher to your v1.0.2.1 game files folder containing game_scarlett_master.exe." -ForegroundColor Yellow
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 2
}

$d3d12Core = Join-Path $binDir "D3D12\D3D12Core.dll"
if (-not (Test-Path -LiteralPath $d3d12Core -PathType Leaf)) {
    Write-Host "[ERROR] Missing D3D12 Agility SDK: $d3d12Core" -ForegroundColor Red
    Write-Host "        Use the launcher's 'Download DLLs...' button (or copy D3D12Core.dll into bin\D3D12\)." -ForegroundColor Yellow
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 1
}

$startupWarnings = New-Object System.Collections.Generic.List[string]
try {
    $d3dVi = (Get-Item -LiteralPath $d3d12Core).VersionInfo
    if ($d3dVi.FileMajorPart -ne 1 -or $d3dVi.FileMinorPart -lt 620) {
        $startupWarnings.Add(("Stale D3D12Core.dll ({0}.{1}) detected - Agility SDK 1.620+ is recommended! Use 'Download DLLs...' to upgrade." -f $d3dVi.FileMajorPart, $d3dVi.FileMinorPart))
    }
} catch {}

# Foreign shader-replace check against shipped-shaders.txt
try {
    $srDir = Join-Path $binDir "shader-replace"
    $manifestTxt = Join-Path $srDir "shipped-shaders.txt"
    if (Test-Path -LiteralPath $srDir -PathType Container) {
        if (Test-Path -LiteralPath (Join-Path $srDir ".shader-pack-version") -PathType Leaf) {
            $startupWarnings.Add("Third-party Victory/ReVictory shader pack marker (.shader-pack-version) found in bin\shader-replace\ - may conflict with ButterCreme shaders!")
        }
        if (Test-Path -LiteralPath $manifestTxt -PathType Leaf) {
            $shippedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($ln in (Get-Content -LiteralPath $manifestTxt -ErrorAction SilentlyContinue)) {
                $t = $ln.Trim().Replace('\', '/')
                if ($t) { [void]$shippedSet.Add($t) }
            }
            $foreignCount = 0
            Get-ChildItem -LiteralPath $srDir -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -in @(".dxil", ".views", ".interface") } |
                ForEach-Object {
                    $rel = $_.FullName.Substring($srDir.Length + 1).Replace('\', '/')
                    if (-not $shippedSet.Contains($rel)) { $foreignCount++ }
                }
            if ($foreignCount -gt 0) {
                $startupWarnings.Add("$foreignCount unrecognized foreign shader file(s) found in bin\shader-replace\ (use System Check -> 'Remove Foreign Shaders').")
            }
        }
    }
} catch {}

# Conflicting overlays & controller remappers check
try {
    $overlayNames = @("MSIAfterburner", "RTSS", "obs64", "obs32")
    $remapperNames = @("DS4Windows", "DSX", "reWASD", "reWASDEngine", "x360ce", "JoyToKey", "antimicrox")
    $running = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    $hitOverlays = @($overlayNames | Where-Object { $running -contains $_ })
    $hitRemappers = @($remapperNames | Where-Object { $running -contains $_ })
    if ($hitOverlays.Count -gt 0) {
        $startupWarnings.Add(("Running overlay/hook app(s): {0} - can cause DX12 crashes or stutters if hooking larp." -f ($hitOverlays -join ", ")))
    }
    if ($hitRemappers.Count -gt 0) {
        $startupWarnings.Add(("Running controller remapper(s): {0} - can cause double inputs (native DualSense/Xbox/Switch support is built in)." -f ($hitRemappers -join ", ")))
    }
} catch {}

if ($SetHighPerfGpu) {
    try {
        $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path -LiteralPath $regPath)) {
            New-Item -Path $regPath -Force | Out-Null
        }
        foreach ($candExe in @((Join-Path $binDir "larp.exe"), (Join-Path $binDir "larp-diag.exe"))) {
            if (-not (Test-Path -LiteralPath $candExe -PathType Leaf)) { continue }
            $currentVal = (Get-ItemProperty -LiteralPath $regPath -Name $candExe -ErrorAction SilentlyContinue).$candExe
            if ($currentVal -ne "GpuPreference=2;") {
                Set-ItemProperty -LiteralPath $regPath -Name $candExe -Value "GpuPreference=2;" -Type String
            }
        }
    } catch {}
}

$dataDir = Join-Path $rootDir "data"
$cacheDir = Join-Path $rootDir "cache"
$logsDir = Join-Path $rootDir "logs"
$modsDir = Join-Path $rootDir "mods"
New-Item -ItemType Directory -Path $dataDir, $cacheDir, $logsDir, $modsDir -Force | Out-Null

# Clear any previous crash report so the launcher only surfaces crashes from this session
$lastCrashJsonPath = Join-Path $logsDir "last-crash.json"
if (Test-Path -LiteralPath $lastCrashJsonPath -PathType Leaf) {
    Remove-Item -LiteralPath $lastCrashJsonPath -Force -ErrorAction SilentlyContinue
}

# Clear preset-specific and external path env vars first so dev/other-install env vars never leak in
foreach ($varName in @(
    "LARP_GAME_DIR",
    "LARP_DATA_DIR",
    "LARP_CACHE_DIR",
    "LARP_SHADER_REPLACE",
    "LARP_RESOLUTION",
    "LARP_FRAME_RATE",
    "LARP_UPSCALER",
    "LARP_UPSCALER_SCALE",
    "LARP_RAY_TRACING",
    "LARP_TEXTURE_DETAIL",
    "LARP_REFLEX",
    "LARP_MAX_SETTINGS",
    "LARP_FAST_PLAY",
    "LARP_FAST_PLAY_BASE",
    "LARP_FSR_PATH",
    "LARP_DLSS_PATH",
    "LARP_XESS_PATH",
    "LARP_DITTOSR_PATH",
    "LARP_SKODAR_PATH",
    "LARP_STREAMLINE_PATH",
    "LARP_DXC_DLL",
    "LARP_SDL_PATH",
    "LARP_STREAMLINE_DIR",
    "LARP_DITTOSR_PATH",
    "LARP_BENCH",
    "LARP_ZROX",
    "LARP_LOG",
    "LARP_CARD_TIMES",
    "LARP_HITCH_MS",
    "LARP_MEM_MAP",
    "LARP_FRAME_TIMES_FILE",
    "LARP_OWNED",
    "LARP_KEPT_MIPS_MB",
    "LARP_DRAW_SCALE",
    "LARP_CROWD_DENSITY",
    "LARP_TRAFFIC_DENSITY",
    "LARP_FOV",
    "LARP_MFG_UNLOCKER",
    "LARP_MFG_UNLOCKER_DLL",
    "LARP_GAME_LANGUAGE",
    "LARP_MOUSE_THREAD",
    "LARP_PAD_MERGE",
    "LARP_ANTILAG2",
    "LARP_SAVES_DIR",
    "LARP_LAUNCHER_SYNC",
    "LARP_F10_SYNC_PATH",
    "LARP_RT_MINIMIZE_MEMORY",
    "LARP_DLSS_PRESET",
    "LARP_OVERLAY_THEME",
    "LARP_PERF_OVERLAY"
)) {
    [Environment]::SetEnvironmentVariable($varName, $null, "Process")
}

# Core portable runtime paths (shared seamlessly between bin\larp.exe and bin\larp-diag.exe)
$env:LARP_GAME_DIR = $cleanGameDir
$env:LARP_DATA_DIR = $dataDir
$env:LARP_CACHE_DIR = $cacheDir
$env:LARP_SHADER_REPLACE = Join-Path $binDir "shader-replace"

# Two-way Launcher <-> F10 sync (`f10-sync.json`, 14-minixs / 16-darlinglucia):
# Delete any stale sync file before launch so only edits from this session are imported on exit.
# In `ingame` mode, larp's own settings.ini + menu.ini are the sole source of truth, so skip sync.
$f10SyncPath = Join-Path $dataDir "f10-sync.json"
if (Test-Path -LiteralPath $f10SyncPath -PathType Leaf) {
    Remove-Item -LiteralPath $f10SyncPath -Force -ErrorAction SilentlyContinue
}
if (-not $NoLauncherSync -and $Preset -ne "ingame") {
    $env:LARP_LAUNCHER_SYNC = "1"
    $env:LARP_F10_SYNC_PATH = $f10SyncPath
}

if (-not [string]::IsNullOrWhiteSpace($SavesDir)) {
    $cleanSaves = $SavesDir.Trim().Trim('"').TrimEnd('\', '/')
    if ($cleanSaves -and (Test-Path -LiteralPath $cleanSaves -PathType Container)) {
        $env:LARP_SAVES_DIR = $cleanSaves
    }
}

$fsrDir = Join-Path $binDir "fsr"
if (Test-Path -LiteralPath (Join-Path $fsrDir "amd_fidelityfx_loader_dx12.dll") -PathType Leaf) {
    $env:LARP_FSR_PATH = $fsrDir
}
$dlssDir = Join-Path $binDir "dlss"
if (Test-Path -LiteralPath (Join-Path $dlssDir "nvngx_dlss.dll") -PathType Leaf) {
    $env:LARP_DLSS_PATH = $dlssDir
}
$xessDir = Join-Path $binDir "xess"
if (Test-Path -LiteralPath (Join-Path $xessDir "libxess.dll") -PathType Leaf) {
    $env:LARP_XESS_PATH = $xessDir
}
$dittoDir = Join-Path $binDir "dittosr"
if (Test-Path -LiteralPath (Join-Path $dittoDir "amd_fidelityfx_dx12.dll") -PathType Leaf) {
    $env:LARP_DITTOSR_PATH = $dittoDir
}
$streamlineDir = Join-Path $binDir "streamline"
if (Test-Path -LiteralPath (Join-Path $streamlineDir "sl.interposer.dll") -PathType Leaf) {
    $env:LARP_STREAMLINE_DIR = $streamlineDir
}
$dxcPath = Join-Path $binDir "dxcompiler.dll"
if (Test-Path -LiteralPath $dxcPath -PathType Leaf) {
    $env:LARP_DXC_DLL = $dxcPath
}
if ($Preset -ne "ingame" -or $isDiag) {
    $env:LARP_PERF_OVERLAY = if ($PerfOverlay -ne 0 -or $isDiag) { "1" } else { "0" }
}

if ($isDiag) {
    $env:LARP_LOG = "info,larp=debug,larp_hle::modules::audio=info,larp_hle::modules::apu=info"
    $env:LARP_CARD_TIMES = "1"
    $env:LARP_HITCH_MS = "40"
    $env:LARP_MEM_MAP = "0"
}

$pipelineSummary = "Pre-compile at boot (Recommended)"
if ($PipelineMode -eq "fast") {
    $env:LARP_FAST_PLAY = "1"
    $env:LARP_FAST_PLAY_BASE = "512"
    $pipelineSummary = "Fast Mode (LARP_FAST_PLAY=1, base=512) - faster boot, stutters while compiling"
}

$consoleArg = ""
$presetTitle = ""
$presetSummary = ""

switch ($Preset) {
    "maxfps" {
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1280x720"
        $env:LARP_FRAME_RATE = "144"
        $env:LARP_UPSCALER_SCALE = "0.333"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Max FPS (Series S / 720p Ultra-Performance)"
        $presetSummary = "--console series-s | 1280x720 | scale=0.333 (DLSS/FSR) | 144 FPS cap | Reflex=off"
    }
    "balanced" {
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "2560x1440"
        $env:LARP_UPSCALER_SCALE = "0.58"
        $env:LARP_FRAME_RATE = "60"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Balanced (Series X / 1440p Balanced DLSS/FSR / 60 FPS Cap)"
        $presetSummary = "--console series-x | 2560x1440 | scale=0.58 Balanced (DLSS/FSR) | 60 FPS cap | Reflex=off"
    }
    "seriess" {
        $consoleArg = "series-s"
        $presetTitle = "Standard Series S"
        $presetSummary = "--console series-s | Standard Series S console defaults (lighter RT/GI/shadows) | Auto DLSS / FSR"
    }
    "seriesx" {
        $consoleArg = "series-x"
        $presetTitle = "Standard Series X"
        $presetSummary = "--console series-x | Standard Series X console defaults | Auto DLSS / FSR"
    }
    "maxsettings" {
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "3840x2160"
        $env:LARP_UPSCALER_SCALE = "0.6667"
        $env:LARP_RAY_TRACING = "full"
        $env:LARP_TEXTURE_DETAIL = "full"
        $env:LARP_MAX_SETTINGS = "1"
        $env:LARP_FRAME_RATE = "144"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Max Settings (1440p Upscaled to 4K / Full RT / Ultra Everything)"
        $presetSummary = "--console series-x | 3840x2160 output (2560x1440 render, scale=0.6667 Quality DLSS/FSR) | RT=full | MaxSettings=1 | 144 FPS cap"
    }
    "ingame" {
        $consoleArg = ""
        $presetTitle = "Use In-Game Menu Selections (Unlocked F10)"
        $presetSummary = "Unlocked F10 menu | No --console or graphics env locks | All F10 choices persist across reboots"
    }
}

# Optional Advanced / Tuning overrides from launcher GUI
$tuningNotes = New-Object System.Collections.Generic.List[string]
if ($Preset -ne "ingame") {
    if (-not [string]::IsNullOrWhiteSpace($Resolution) -and $Resolution.Trim().ToLowerInvariant() -ne "default") {
        $env:LARP_RESOLUTION = $Resolution.Trim()
        $tuningNotes.Add("Res=" + $env:LARP_RESOLUTION)
    }
    if (-not [string]::IsNullOrWhiteSpace($KeptMipsMb) -and $KeptMipsMb.Trim().ToLowerInvariant() -ne "auto") {
        $env:LARP_KEPT_MIPS_MB = $KeptMipsMb.Trim()
        $tuningNotes.Add("KeptMips=" + $env:LARP_KEPT_MIPS_MB + "MB")
    }
    if ($DrawScale -ne 100 -and $DrawScale -ge 50 -and $DrawScale -le 200) {
        $env:LARP_DRAW_SCALE = ([math]::Round($DrawScale / 100.0, 2)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        $tuningNotes.Add("Draw=" + $DrawScale + "%")
    }
    if ($CrowdDensity -ne 100 -and $CrowdDensity -ge 0 -and $CrowdDensity -le 150) {
        $env:LARP_CROWD_DENSITY = ([math]::Round($CrowdDensity / 100.0, 2)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        $tuningNotes.Add("Crowd=" + $CrowdDensity + "%")
    }
    if ($TrafficDensity -ne 100 -and $TrafficDensity -ge 0 -and $TrafficDensity -le 150) {
        $env:LARP_TRAFFIC_DENSITY = ([math]::Round($TrafficDensity / 100.0, 2)).ToString([System.Globalization.CultureInfo]::InvariantCulture)
        $tuningNotes.Add("Traffic=" + $TrafficDensity + "%")
    }
    if ($Fov -ge 45 -and $Fov -le 120) {
        $env:LARP_FOV = $Fov.ToString()
        $tuningNotes.Add("FOV=" + $Fov)
    }
    if ($Compact8GbAmd) {
        # Compact <=8 GB AMD GPU safe profile (`08-victory-xmem` / `17-revive`: Anti-Lag 2 stays OFF).
        $env:LARP_RESOLUTION = "1920x1080"
        $env:LARP_UPSCALER_SCALE = "0.5"
        $env:LARP_RAY_TRACING = "reduced"
        $env:LARP_TEXTURE_DETAIL = "1"
        [Environment]::SetEnvironmentVariable("LARP_ANTILAG2", $null, "Process")
        $tuningNotes.Add("Compact8GB-AMD=ON (Anti-Lag 2 OFF)")
    }
    if ($Compact6Gb) {
        # Compact <=6.5 GB GPU survival profile (`35-shadder` `e138276`: RT minimize memory + auto CNN/Transformer DLSS preset).
        $env:LARP_RT_MINIMIZE_MEMORY = "1"
        $env:LARP_DLSS_PRESET = "auto"
        $tuningNotes.Add("Compact6GB=ON (RTMinMem=1, DLSSPreset=auto)")
    }
    if ($StreamBudgetMb -gt 0) {
        $ExtraArgs = @("--stream-budget", "$StreamBudgetMb") + @($ExtraArgs)
        $tuningNotes.Add("StreamBudget=" + $StreamBudgetMb + "MB")
    }
}
if ($Preset -ne "ingame" -and -not [string]::IsNullOrWhiteSpace($OverlayTheme)) {
    $themeClean = $OverlayTheme.Trim().ToLowerInvariant()
    if ($themeClean -notin @("default", "ingame")) {
        $env:LARP_OVERLAY_THEME = $themeClean
        $tuningNotes.Add("Theme=" + $themeClean)
    }
}
if ($UltimateEdition) {
    $env:LARP_OWNED = "9PN4LLBR8RCH"
    $tuningNotes.Add("UltimateEdition=ON")
}
if ($EnableMfgUnlocker) {
    $mfgDll = Join-Path $binDir "mfg\MFGUnlocker.dll"
    if (Test-Path -LiteralPath $mfgDll -PathType Leaf) {
        $env:LARP_MFG_UNLOCKER = "1"
        $env:LARP_MFG_UNLOCKER_DLL = $mfgDll
        $tuningNotes.Add("MFGUnlocker=ON")
    }
}

# Update-safe user overrides: root\user.env then root\user.ps1
$userEnvKeys = New-Object System.Collections.Generic.List[string]
$userEnvPath = Join-Path $rootDir "user.env"
if (Test-Path -LiteralPath $userEnvPath -PathType Leaf) {
    foreach ($rawLine in (Get-Content -LiteralPath $userEnvPath -ErrorAction SilentlyContinue)) {
        $trimmed = $rawLine.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
        if ($trimmed.StartsWith("#") -or $trimmed.StartsWith(";")) { continue }
        if ($trimmed -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
            $k = $Matches[1]
            $v = $Matches[2].Trim()
            if ($v.Length -ge 2) {
                if (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'"))) {
                    $v = $v.Substring(1, $v.Length - 2)
                }
            }
            if ([string]::IsNullOrEmpty($v)) {
                [Environment]::SetEnvironmentVariable($k, $null, "Process")
                $userEnvKeys.Add("$k=<unset>")
            } else {
                [Environment]::SetEnvironmentVariable($k, $v, "Process")
                $dispVal = if ($k -eq "LARP_OWNED") { "<set>" } else { $v }
                $userEnvKeys.Add("$k=$dispVal")
            }
        }
    }
}

$userPs1Applied = $false
$userPs1Err = ""
$userPs1Path = Join-Path $rootDir "user.ps1"
if (Test-Path -LiteralPath $userPs1Path -PathType Leaf) {
    try {
        . $userPs1Path
        $userPs1Applied = $true
    } catch {
        $userPs1Err = $_.Exception.Message
    }
}

# Read installed build metadata for traceable logs / PDB lookup
$buildMetaText = "local"
$installedFile = Join-Path $binDir "installed-builds.json"
if (Test-Path -LiteralPath $installedFile -PathType Leaf) {
    try {
        $ib = Get-Content -LiteralPath $installedFile -Raw | ConvertFrom-Json
        $chMeta = if ($isDiag) { $ib.diag } else { $ib.release }
        if ($chMeta) {
            $buildMetaText = "tag=$($chMeta.tag) commit=$($chMeta.commit)"
            if ($chMeta.pdbGuid) { $buildMetaText += " pdb=$($chMeta.pdbGuid)" }
            if ($chMeta.symbolsFile) { $buildMetaText += " symbols=$($chMeta.symbolsFile)" }
        }
    } catch {}
}

$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$logPrefix = if ($isDiag) { "buttercreme-DIAG-$Preset" } else { "buttercreme-$Preset" }
$logFile = Join-Path $logsDir ($logPrefix + "-" + $ts + ".log")
if ($isDiag) {
    $frameCsv = Join-Path $logsDir ("buttercreme-DIAG-$Preset-$ts-frametimes.csv")
    $env:LARP_FRAME_TIMES_FILE = $frameCsv
}

$chanBanner = if ($isDiag) { "DIAGNOSTIC (Debug/Profiling Only)" } else { "Normal (Release)" }
try {
    $Host.UI.RawUI.WindowTitle = if ($isDiag) {
        "ButterCreme [$Channel] - $presetTitle"
    } else {
        "ButterCreme - $presetTitle"
    }
} catch {}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($logFile, $false, $utf8NoBom)
$writer.AutoFlush = $true

function Write-Both([string]$Line, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    Write-Host $Line -ForegroundColor $Color
    $writer.WriteLine($Line)
}

Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both ("  ButterCreme | $chanBanner | " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz")) $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both ("  Build  : " + $buildMetaText + " (" + $exeName + ")") White
Write-Both ("  Preset : " + $presetTitle) White
Write-Both ("  Mode   : " + $presetSummary) Gray
if ($tuningNotes.Count -gt 0) {
    Write-Both ("  Tuning : " + ($tuningNotes -join " | ")) Magenta
}
if ($userEnvKeys.Count -gt 0) {
    Write-Both ("  user.env: " + ($userEnvKeys -join ", ")) DarkYellow
}
if ($userPs1Applied) {
    Write-Both "  user.ps1: applied custom PowerShell overrides" DarkYellow
} elseif ($userPs1Err) {
    Write-Both ("  [WARN] user.ps1 error: " + $userPs1Err) Yellow
}
Write-Both ("  Shaders: " + $pipelineSummary) $(if ($PipelineMode -eq "fast") { [ConsoleColor]::Yellow } else { [ConsoleColor]::Gray })
Write-Both ("  Game   : " + $gameExe) Gray
Write-Both ("  Data   : " + $dataDir) Gray
Write-Both ("  Cache  : " + $cacheDir) Gray
Write-Both ("  Log    : " + $logFile) Gray
if ($isDiag) {
    Write-Both "  Diag   : LARP_CARD_TIMES=1 | LARP_HITCH_MS=40 | LARP_MEM_MAP=0 | LARP_PERF_OVERLAY=1" Yellow
    Write-Both "  Note   : DIAGNOSTIC BUILD (~35-45% CPU overhead vs Normal). For debugging/profiling only." Yellow
}
Write-Both "  Keys   : F9 = Perf Overlay | F10 = Settings Menu | F7 = First Person" Yellow
if ($PipelineMode -eq "fast") {
    Write-Both "  Note   : Fast Mode active - boots faster, but expect stutters as shaders compile in-game." Yellow
} else {
    Write-Both "  Note   : On first launch, wait for the top shader compilation bar to reach 100%." Yellow
}
foreach ($w in $startupWarnings) {
    Write-Both ("  [WARN] " + $w) Yellow
}
Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both "" Gray

# Pre-launch hygiene (`30-port-gellhorn` + `17-revive`, GPL-3.0):
# 1) Prune orphaned *.tmp files from cache\ left behind by interrupted writes.
# 2) Automatic pre-launch save backup into backups\auto-<timestamp> (retains newest 10).
try {
    if (Test-Path -LiteralPath $cacheDir -PathType Container) {
        Get-ChildItem -LiteralPath $cacheDir -Recurse -Filter "*.tmp" -File -ErrorAction SilentlyContinue |
            Where-Object { ((Get-Date) - $_.LastWriteTime).TotalMinutes -ge 2 } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
} catch {}
try {
    $saveSrc = if (-not [string]::IsNullOrWhiteSpace($SavesDir) -and (Test-Path -LiteralPath $SavesDir -PathType Container)) {
        $SavesDir.Trim().Trim('"').TrimEnd('\', '/')
    } else {
        Join-Path $dataDir "7952987A\saves"
    }
    if (Test-Path -LiteralPath $saveSrc -PathType Container) {
        $saveFiles = @(Get-ChildItem -LiteralPath $saveSrc -Recurse -File -ErrorAction SilentlyContinue)
        if ($saveFiles.Count -gt 0) {
            $autoRoot = Join-Path $rootDir "backups"
            New-Item -ItemType Directory -Path $autoRoot -Force | Out-Null
            $autoDst = Join-Path $autoRoot ("auto-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
            Copy-Item -LiteralPath $saveSrc -Destination $autoDst -Recurse -Force -ErrorAction SilentlyContinue
            $autoDirs = @(Get-ChildItem -LiteralPath $autoRoot -Directory -Filter "auto-*" -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
            if ($autoDirs.Count -gt 10) {
                $autoDirs | Select-Object -Skip 10 | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }
} catch {}

$exitCode = 0
try {
    $runArgs = @("run", $gameExe, "--execute")
    if (-not [string]::IsNullOrWhiteSpace($consoleArg)) {
        $runArgs += @("--console", $consoleArg)
    }
    if ($ExtraArgs) {
        $runArgs += $ExtraArgs
    }

    if ($NoLaunch) {
        $larpVars = Get-ChildItem Env:LARP_* -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }
        Write-Both ("DRYRUN_ARGS=" + ($runArgs -join " ")) White
        Write-Both ("DRYRUN_ENV=" + ($larpVars -join ";")) Gray
        $exitCode = 0
    } else {
        do {
            & $larpExe @runArgs 2>&1 | ForEach-Object {
                $line = if ($null -eq $_) { "" } else { $_.ToString() }
                [Console]::Out.WriteLine($line)
                $writer.WriteLine($line)
            }
            $exitCode = $LASTEXITCODE
            if ($exitCode -eq 82) {
                Write-Both "" Gray
                Write-Both "  [Restart] Seamless restart requested by F10 menu (exit 82) - relaunching..." Yellow
                Start-Sleep -Milliseconds 400
            }
        } while ($exitCode -eq 82)
    }
} finally {
    $writer.Flush()
    $writer.Dispose()
}

if ($NoLaunch) {
    Remove-Item -LiteralPath $logFile -Force -ErrorAction SilentlyContinue
    exit 0
}

Write-Host ""
Write-Host "Session log saved to: $logFile" -ForegroundColor Yellow
if ($isDiag -and (Test-Path -LiteralPath $frameCsv -PathType Leaf)) {
    Write-Host "Frametime CSV saved to: $frameCsv" -ForegroundColor Yellow
}

function Get-CrashDiagnosis([int]$Code, [string]$SessionLogPath) {
    $hexStr = ("0x{0:X8}" -f ($Code -band 0xFFFFFFFF))
    $tailLines = @()
    try {
        if (Test-Path -LiteralPath $SessionLogPath -PathType Leaf) {
            $tailLines = @(Get-Content -LiteralPath $SessionLogPath -Tail 400 -ErrorAction SilentlyContinue)
        }
    } catch {}
    $crashLogPath = Join-Path $dataDir "7952987A\crashes.log"
    $recentCrashText = ""
    try {
        if (Test-Path -LiteralPath $crashLogPath -PathType Leaf) {
            $fi = Get-Item -LiteralPath $crashLogPath
            if (((Get-Date) - $fi.LastWriteTime).TotalSeconds -le 120) {
                $recentCrashText = (Get-Content -LiteralPath $crashLogPath -Tail 120 -ErrorAction SilentlyContinue) -join "`n"
            }
        }
    } catch {}

    $combined = (($tailLines -join "`n") + "`n" + $recentCrashText)
    $hints = New-Object System.Collections.Generic.List[string]
    $fixes = New-Object System.Collections.Generic.List[string]
    $title = ""

    # Priority 1: OOM / Windows Pagefile exhaustion
    if ($combined -match '(?i)(paging file is too small|os error 1455|LLVM ERROR:\s*out of memory|memory allocation of \d+ bytes failed|refused to commit pages|0x8007000e)') {
        $title = "Out of Memory / Pagefile Too Small"
        $hints.Add("Windows ran out of commit memory (RAM + Pagefile) during shader compilation or world streaming.")
        $hints.Add("Click 'Fix Pagefile (Admin)' to set System Managed pagefile (keep 20+ GB free on your system drive).")
        $hints.Add("Close browsers/apps before launching, or switch to a lighter VRAM preset.")
        $fixes.Add("pagefile"); $fixes.Add("lower_preset")
    }

    # Priority 2: Missing replacement shaders folder
    if (-not $title -and $combined -match '(?i)no replacement shaders') {
        $title = "Missing Replacement Shaders (bin\shader-replace\)"
        $hints.Add("ButterCreme could not find its shader-replace\ folder next to bin\$exeName.")
        $hints.Add("Re-download/re-install the Normal game build from Versions & Download, or clean foreign shaders.")
        $fixes.Add("update_build"); $fixes.Add("clean_shaders")
    }

    # Priority 3: WaterTarget / Wrong GPU / VRAM exhaustion
    if (-not $title -and $combined -match '(?i)WaterTarget:\s*no host copy') {
        $title = "Wrong GPU or Out of VRAM (WaterTarget)"
        $hints.Add("ButterCreme could not allocate a host render target - usually caused by launching on an integrated GPU or exceeding VRAM.")
        $hints.Add("Click 'Fix High-Perf GPU' to pin ButterCreme to your dedicated GPU, and try a lighter VRAM preset (Max FPS / Series S).")
        $fixes.Add("highperf_dev"); $fixes.Add("lower_preset")
    }

    # Priority 4: Rust panic
    if (-not $title) {
        $panicLine = $tailLines | Where-Object { $_ -match "^thread '.*' (\(\d+\) )?panicked at " -and $_ -notmatch 'cannot unwind' } | Select-Object -Last 1
        if ($panicLine) {
            $title = "Internal Runtime Panic"
            $hints.Add($panicLine.Trim())
            $hints.Add("Click 'Report Bug (Zip Logs + GitHub Issues)' below so the sanitized log can be investigated.")
            $fixes.Add("clean_shaders")
        }
    }

    # Priority 5: CLI Error block on exit code 1
    if (-not $title -and $Code -eq 1) {
        $errLine = $tailLines | Where-Object { $_ -match '^\s*Error:\s*' } | Select-Object -Last 1
        if ($errLine) {
            $title = "Startup / Configuration Error"
            $hints.Add($errLine.Trim())
            $hints.Add("Verify your Game Folder and Runtime DLLs in Setup, or click 'Report Bug' if the error persists.")
            $fixes.Add("dlls"); $fixes.Add("verify_game")
        }
    }

    # Priority 6: C++ exception (0xE06D7363 = -529697949)
    if (-not $title -and $Code -eq -529697949) {
        $title = "C++ Exception (0xE06D7363)"
        $ctxLine = $tailLines | Where-Object { $_ -match '(?i)(title said:|C\+\+ .* thrown)' } | Select-Object -Last 1
        if ($ctxLine) { $hints.Add($ctxLine.Trim()) }
        if ($combined -match '(?i)887a0005') {
            $hints.Add("GPU Device Removed (0x887A0005): Apply NVIDIA Shader Heap fix + Raise TDR (10s).")
            $fixes.Add("gpu_heap"); $fixes.Add("tdr")
        } elseif ($combined -match '(?i)887e0003') {
            $hints.Add("D3D12 Agility SDK mismatch (0x887E0003): Run 'Check Runtime DLLs' to refresh D3D12Core.dll 1.620+.")
            $fixes.Add("dlls")
        } elseif ($combined -match '(?i)8007000e') {
            $hints.Add("Out of memory / VRAM (0x8007000E): Set pagefile to System Managed and try Max FPS or lower RT.")
            $fixes.Add("pagefile"); $fixes.Add("lower_preset")
        } elseif ($combined -match '(?i)(sl\.|mfgunlocker|nvngx)') {
            $hints.Add("Crash inside DLSS / Streamline / MFGUnlocker: Disable MFGUnlocker in Tab 3 or refresh DLSS DLLs.")
            $fixes.Add("dlls")
        } else {
            $hints.Add("Check Runtime DLLs, NVIDIA Shader Heap / TDR, or submit the zipped log via Report Bug.")
            $fixes.Add("gpu_heap"); $fixes.Add("dlls")
        }
    }

    # Priority 7: Known NTSTATUS / HRESULT exit codes
    if (-not $title) {
        switch ($Code) {
            -1073741819 {
                $title = "Access Violation (0xC0000005)"
                if ($combined -match '(?i)amdxc64\.dll') {
                    $hints.Add("AMD driver shader compiler crash (amdxc64.dll): Clear the shader cache so broken cached DXIL is rebuilt, and make sure you are on the latest ButterCreme release and AMD Adrenalin driver.")
                    $fixes.Add("clear_cache"); $fixes.Add("update_build")
                }
                if ($combined -match '(?i)nvwgf2umx\.dll') {
                    $hints.Add("NVIDIA driver crash (nvwgf2umx.dll): Apply NVIDIA Shader Heap + DXCache Isolation and close overlays (RTSS / Afterburner / OBS).")
                    $fixes.Add("gpu_heap"); $fixes.Add("check_conflicts")
                }
                if ($combined -match '(?i)(\+0x2215c35|\+0x23cf683)') {
                    $hints.Add("Game watchdog timeout hit while compiling shaders or loading. Use Pre-compile mode and Raise TDR (10s).")
                    $fixes.Add("tdr")
                }
                if ($hints.Count -eq 0) {
                    $hints.Add("Often caused by conflicting overlays (MSI Afterburner / RTSS / OBS), foreign shaders, or stale AMD shader cache.")
                    $hints.Add("Close overlays, audit foreign shaders, or clear the shader cache and retry.")
                    $fixes.Add("clean_shaders"); $fixes.Add("clear_cache"); $fixes.Add("check_conflicts")
                }
            }
            -2005270523 {
                $title = "GPU Device Removed (0x887A0005)"
                $hints.Add("NVIDIA GPU: Click 'Fix GPU Heap / TDR' to apply Shader Heap + Isolated DXCache.")
                $hints.Add("Raise Windows GPU timeout (TDR 10s) if crashes happen during heavy RT or shader compilation.")
                $hints.Add("On 8-12 GB VRAM GPUs, switch to Max FPS / Standard Series S or lower Ray Tracing / Texture Detail.")
                $fixes.Add("gpu_heap"); $fixes.Add("tdr"); $fixes.Add("lower_preset")
            }
            -2005270522 {
                $title = "GPU Device Hung / Timeout (0x887A0006)"
                $hints.Add("Windows TDR reset the GPU while executing a long shader/frame. Click 'Raise TDR (10s)' (reboot required).")
                $hints.Add("On NVIDIA GPUs, apply Shader Heap fix and close overlays (RTSS / Afterburner).")
                $fixes.Add("tdr"); $fixes.Add("gpu_heap")
            }
            -1073740791 {
                $title = "Fatal GPU / Stack Allocation Error (0xC0000409)"
                $hints.Add("Usually caused by running on integrated graphics (laptops) or running out of VRAM.")
                $hints.Add("Click 'Fix High-Perf GPU' to force your dedicated GPU, and switch to Max FPS / Series S on 8-12 GB GPUs.")
                $fixes.Add("highperf_dev"); $fixes.Add("lower_preset")
            }
            -2147483645 {
                $title = "Title Assert / Breakpoint (0x80000003)"
                if ($combined -match '(?i)\+0x3e42541') {
                    $hints.Add("Missing texture DB file! Verify '<game_dir>\data\ttdb\graphics\ttdb_graphics.ttpf' exists (34,411,776 bytes).")
                    $fixes.Add("verify_game")
                } elseif ($combined -match '(?i)\+0x247af2d') {
                    $hints.Add("Custom output resolution assert at startup. Reset F10 resolution to default or update to the latest build.")
                    $fixes.Add("reset_f10"); $fixes.Add("update_build")
                } elseif ($combined -match '(?i)\+0x2237178') {
                    $hints.Add("Missing or corrupt appdata0 pack in your game folder. Re-verify your unpacked game files.")
                    $fixes.Add("verify_game")
                } elseif ($combined -match '(?i)\+0x2219650') {
                    $hints.Add("Series S Native/DLAA render-target assert: Keep upscaling enabled (scale < 1.0) on Series S, or use Series X.")
                    $fixes.Add("lower_preset")
                } else {
                    $hints.Add("Verify your game folder (especially data\ttdb\graphics\ttdb_graphics.ttpf) and check the log excerpt below.")
                    $fixes.Add("verify_game"); $fixes.Add("reset_f10")
                }
            }
            -1073741515 {
                $title = "Missing System DLL / VC++ Runtime (0xC0000135)"
                $hints.Add("A required runtime DLL could not be loaded. Click 'Check Runtime DLLs' or install the Microsoft Visual C++ 2015-2022 x64 Redistributable.")
                $fixes.Add("dlls"); $fixes.Add("update_build")
            }
            -1073741795 {
                $title = "Unsupported CPU Instruction / Missing AVX2 (0xC000001D)"
                $hints.Add("ButterCreme requires a CPU with x86-64-v3 (AVX2 & SSE4.2) support.")
                $hints.Add("Open System Check to inspect your CPU instruction set readiness.")
                $fixes.Add("system_check")
            }
            78 {
                $title = "DXR Ray Tracing Not Supported (Exit 78)"
                $hints.Add("Your selected GPU does not expose DirectX Raytracing (DXR 1.1+). Ensure your dedicated RTX/RX GPU is selected in Windows Graphics Settings.")
                $fixes.Add("highperf_dev")
            }
        }
    }

    # Priority 8: Generic fallback helper for any other unexpected exit
    if (-not $title) {
        $title = "Unexpected Exit (Code $Code / $hexStr)"
        $hints.Add("ButterCreme exited unexpectedly without matching a known crash signature.")
        $hints.Add("Try checking Runtime DLLs, closing overlays (Afterburner/RTSS/OBS), or lowering VRAM preset.")
        $hints.Add("Click 'Report Bug (Zip Logs + GitHub Issues)' to bundle a sanitized log zip and share it on GitHub.")
        $fixes.Add("gpu_heap"); $fixes.Add("dlls"); $fixes.Add("clean_shaders")
    }

    # Build a concise, relevant log excerpt (up to 28 lines)
    $errMatches = @($tailLines | Where-Object { $_ -match '(?i)(error|panic|assert|exception|fatal|0x[0-9a-f]{6,}|removed|hung|failed|WaterTarget|amdxc64|nvwgf2umx|ttdb_graphics)' } | Select-Object -Last 12)
    $endTail = @($tailLines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Last 16)
    $exList = New-Object System.Collections.Generic.List[string]
    foreach ($ln in $errMatches) {
        if (-not $exList.Contains($ln)) { $exList.Add($ln) }
    }
    if ($errMatches.Count -gt 0 -and $endTail.Count -gt 0) { $exList.Add("--- Last log lines ---") }
    foreach ($ln in $endTail) {
        if (-not $exList.Contains($ln)) { $exList.Add($ln) }
    }
    $excerpt = ($exList -join "`r`n")
    if ($recentCrashText) {
        $excerpt = ($excerpt + "`r`n--- crashes.log ---`r`n" + $recentCrashText.Trim()).Trim()
    }

    return [PSCustomObject]@{
        timestamp = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        exitCode  = $Code
        exitHex   = $hexStr
        channel   = $Channel
        preset    = $Preset
        build     = $buildMetaText
        title     = $title
        hints     = @($hints)
        fixes     = @($fixes | Select-Object -Unique)
        logFile   = $SessionLogPath
        excerpt   = $excerpt
    }
}

# Ignore normal exit (0) and Ctrl+C (-1073741510 / 0xC000013A)
if ($exitCode -ne 0 -and $exitCode -ne -1073741510) {
    $diag = Get-CrashDiagnosis -Code $exitCode -SessionLogPath $logFile
    try {
        $crashJson = $diag | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($lastCrashJsonPath, $crashJson, $utf8NoBom)
    } catch {}

    Write-Host ""
    Write-Host ("ButterCreme [$Channel] exited with code $exitCode ($($diag.exitHex)).") -ForegroundColor Red
    Write-Host ("  DIAGNOSIS: " + $diag.title) -ForegroundColor Yellow
    foreach ($h in $diag.hints) {
        Write-Host ("    - " + $h) -ForegroundColor Yellow
    }

    if (-not $NoPauseOnError -and -not $LauncherManaged) {
        Write-Host ""
        $ans = (Read-Host "Press [Y] to zip sanitized logs for bug report (larp zip-logs), or Enter to close").Trim().ToUpperInvariant()
        if ($ans -eq "Y") {
            Write-Host ""
            & $larpExe zip-logs
            Write-Host ""
            Read-Host "Press Enter to close"
        }
    }
}

exit $exitCode
