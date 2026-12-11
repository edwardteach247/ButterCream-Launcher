[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("maxfps", "seriesx", "maxsettings")]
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
        Write-Host "        Open the launcher -> 'Diagnostics / Debug...' -> 'Download Diagnostic Package'." -ForegroundColor Yellow
    } else {
        Write-Host "[ERROR] Game build not installed: $larpExe" -ForegroundColor Red
        Write-Host "        Open the launcher -> 'Download / Change Version...' -> 'Install Normal Build'." -ForegroundColor Yellow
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

if ($SetHighPerfGpu) {
    try {
        $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path -LiteralPath $regPath)) {
            New-Item -Path $regPath -Force | Out-Null
        }
        $currentVal = (Get-ItemProperty -LiteralPath $regPath -Name $larpExe -ErrorAction SilentlyContinue).$larpExe
        if ($currentVal -ne "GpuPreference=2;") {
            Set-ItemProperty -LiteralPath $regPath -Name $larpExe -Value "GpuPreference=2;" -Type String
        }
    } catch {}
}

$dataDir = Join-Path $rootDir "data"
$cacheDir = Join-Path $rootDir "cache"
$logsDir = Join-Path $rootDir "logs"
$modsDir = Join-Path $rootDir "mods"
New-Item -ItemType Directory -Path $dataDir, $cacheDir, $logsDir, $modsDir -Force | Out-Null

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
    "LARP_FRAME_TIMES_FILE"
)) {
    [Environment]::SetEnvironmentVariable($varName, $null, "Process")
}

# Core portable runtime paths (shared seamlessly between bin\larp.exe and bin\larp-diag.exe)
$env:LARP_GAME_DIR = $cleanGameDir
$env:LARP_DATA_DIR = $dataDir
$env:LARP_CACHE_DIR = $cacheDir
$env:LARP_SHADER_REPLACE = Join-Path $binDir "shader-replace"

$fsrDir = Join-Path $binDir "fsr"
if (Test-Path -LiteralPath (Join-Path $fsrDir "amd_fidelityfx_loader_dx12.dll") -PathType Leaf) {
    $env:LARP_FSR_PATH = $fsrDir
}
$dlssDir = Join-Path $binDir "dlss"
if (Test-Path -LiteralPath (Join-Path $dlssDir "nvngx_dlss.dll") -PathType Leaf) {
    $env:LARP_DLSS_PATH = $dlssDir
}
$dxcPath = Join-Path $binDir "dxcompiler.dll"
if (Test-Path -LiteralPath $dxcPath -PathType Leaf) {
    $env:LARP_DXC_DLL = $dxcPath
}
$env:LARP_PERF_OVERLAY = if ($PerfOverlay -ne 0 -or $isDiag) { "1" } else { "0" }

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

$consoleArg = "series-x"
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
        "ButterCreme FullNative [DIAGNOSTIC] - $presetTitle"
    } else {
        "ButterCreme FullNative - $presetTitle"
    }
} catch {}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($logFile, $false, $utf8NoBom)
$writer.AutoFlush = $true

function Write-Both([string]$Line, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    Write-Host $Line -ForegroundColor $Color
    $writer.WriteLine($Line)
}

Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Cyan })
Write-Both ("  ButterCreme FullNative | $chanBanner | " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz")) $(if ($isDiag) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Cyan })
Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Cyan })
Write-Both ("  Build  : " + $buildMetaText + " (" + $exeName + ")") White
Write-Both ("  Preset : " + $presetTitle) White
Write-Both ("  Mode   : " + $presetSummary) Gray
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
Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Cyan })
Write-Both "" Gray

$exitCode = 0
try {
    $runArgs = @("run", $gameExe, "--execute", "--console", $consoleArg)
    if ($ExtraArgs) {
        $runArgs += $ExtraArgs
    }

    & $larpExe @runArgs 2>&1 | ForEach-Object {
        $line = if ($null -eq $_) { "" } else { $_.ToString() }
        [Console]::Out.WriteLine($line)
        $writer.WriteLine($line)
    }
    $exitCode = $LASTEXITCODE
} finally {
    $writer.Flush()
    $writer.Dispose()
}

Write-Host ""
Write-Host "Session log saved to: $logFile" -ForegroundColor Cyan
if ($isDiag -and (Test-Path -LiteralPath $frameCsv -PathType Leaf)) {
    Write-Host "Frametime CSV saved to: $frameCsv" -ForegroundColor Cyan
}

if ($exitCode -ne 0) {
    Write-Host ""
    Write-Host "ButterCreme FullNative [$Channel] exited with code $exitCode." -ForegroundColor Red
    switch ($exitCode) {
        -2005270523 {
            Write-Host "  HINT (0x887A0005 GPU Device Removed):" -ForegroundColor Yellow
            Write-Host "    - NVIDIA GPU: Click 'Fix NVIDIA Shader Heap' in the launcher (or run Fix-NvidiaShaderHeap.cmd as Administrator)." -ForegroundColor Yellow
            Write-Host "    - 8-12 GB VRAM GPU: Try the 'Max FPS' preset or lower Ray Tracing in F10." -ForegroundColor Yellow
        }
        -1073740791 {
            Write-Host "  HINT (WaterTarget / Wrong GPU or Out of VRAM):" -ForegroundColor Yellow
            Write-Host "    - On laptops/iGPU systems, verify Windows Graphics Settings -> High Performance for bin\$exeName." -ForegroundColor Yellow
            Write-Host "    - Try the 'Max FPS' preset if VRAM is under 12 GB." -ForegroundColor Yellow
        }
        -2147483645 {
            Write-Host "  HINT (Missing Asset / Title Assert):" -ForegroundColor Yellow
            Write-Host "    - Verify '<game_dir>\data\ttdb\graphics\ttdb_graphics.ttpf' exists (34,411,776 bytes)." -ForegroundColor Yellow
        }
    }
    if (-not $NoPauseOnError) {
        Write-Host ""
        Read-Host "Press Enter to close"
    }
}

exit $exitCode
