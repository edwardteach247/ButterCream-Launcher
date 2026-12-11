[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$InstallDir,

    [Parameter(Mandatory = $true)]
    [string]$StageDir,

    [int]$WaitPid = 0,
    [switch]$Relaunch
)

$ErrorActionPreference = "Stop"

# Wait for the parent launcher process to exit so no files are locked
if ($WaitPid -gt 0) {
    for ($i = 0; $i -lt 60; $i++) {
        $proc = Get-Process -Id $WaitPid -ErrorAction SilentlyContinue
        if (-not $proc) { break }
        Start-Sleep -Milliseconds 250
    }
    Start-Sleep -Milliseconds 300
}

$installFull = [System.IO.Path]::GetFullPath($InstallDir).TrimEnd('\', '/')
$stageFull = [System.IO.Path]::GetFullPath($StageDir).TrimEnd('\', '/')

if (-not (Test-Path -LiteralPath (Join-Path $stageFull "bin\launcher.ps1") -PathType Leaf)) {
    throw "Staged launcher update is missing bin\launcher.ps1: $stageFull"
}

# Preserve any existing custom launcher-config.json overrides (e.g. custom launcherRepo/gameRepo)
$existingCfgPath = Join-Path $installFull "bin\launcher-config.json"
$stagedCfgPath = Join-Path $stageFull "bin\launcher-config.json"
$preservedRepo = $null
$preservedLauncherRepo = $null
$preservedManifestUrl = $null
if (Test-Path -LiteralPath $existingCfgPath -PathType Leaf) {
    try {
        $oldCfg = Get-Content -LiteralPath $existingCfgPath -Raw | ConvertFrom-Json
        if ($oldCfg.gameRepo) { $preservedRepo = [string]$oldCfg.gameRepo }
        if ($oldCfg.launcherRepo) { $preservedLauncherRepo = [string]$oldCfg.launcherRepo }
        if ($oldCfg.launcherManifestUrl) { $preservedManifestUrl = [string]$oldCfg.launcherManifestUrl }
    } catch {}
}

# Copy ONLY launcher-owned files (never touch user state, game binaries, SDK DLLs, data, cache, logs)
$allowedRelFiles = @(
    "ButterCreme-FullNative-Launcher.bat",
    "Fix-NvidiaShaderHeap.cmd",
    "README-QUICKSTART.txt",
    "bin\launcher.bat",
    "bin\launcher.ps1",
    "bin\run-game.ps1",
    "bin\get-build.ps1",
    "bin\get-dlls.ps1",
    "bin\apply-launcher-update.ps1",
    "bin\launcher-config.json",
    "scripts\fix-nvidia-shader-heap.ps1"
)

foreach ($rel in $allowedRelFiles) {
    $src = Join-Path $stageFull $rel
    if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
    $dst = Join-Path $installFull $rel
    $dstDir = Split-Path -Parent $dst
    if (-not (Test-Path -LiteralPath $dstDir -PathType Container)) {
        New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
    }
    Copy-Item -LiteralPath $src -Destination $dst -Force
}

# If the incoming launcher-config.json left launcherRepo blank but the user previously configured one, preserve it
if (Test-Path -LiteralPath $existingCfgPath -PathType Leaf) {
    try {
        $newCfg = Get-Content -LiteralPath $existingCfgPath -Raw | ConvertFrom-Json
        $changed = $false
        if ([string]::IsNullOrWhiteSpace($newCfg.launcherRepo) -and -not [string]::IsNullOrWhiteSpace($preservedLauncherRepo)) {
            $newCfg.launcherRepo = $preservedLauncherRepo
            $changed = $true
        }
        if ([string]::IsNullOrWhiteSpace($newCfg.launcherManifestUrl) -and -not [string]::IsNullOrWhiteSpace($preservedManifestUrl)) {
            $newCfg.launcherManifestUrl = $preservedManifestUrl
            $changed = $true
        }
        if ([string]::IsNullOrWhiteSpace($newCfg.gameRepo) -and -not [string]::IsNullOrWhiteSpace($preservedRepo)) {
            $newCfg.gameRepo = $preservedRepo
            $changed = $true
        }
        if ($changed) {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($existingCfgPath, ($newCfg | ConvertTo-Json -Depth 4), $utf8NoBom)
        }
    } catch {}
}

# Clean up staging parent temp folder if it lives under %TEMP%
try {
    $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
    $stageParent = Split-Path -Parent $stageFull
    if ($stageParent.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
        Remove-Item -LiteralPath $stageFull -Recurse -Force -ErrorAction SilentlyContinue
    }
} catch {}

if ($Relaunch) {
    $launchBat = Join-Path $installFull "bin\launcher.bat"
    if (Test-Path -LiteralPath $launchBat -PathType Leaf) {
        Start-Process -FilePath "cmd.exe" -ArgumentList @("/c", "`"$launchBat`"") -WorkingDirectory $installFull -WindowStyle Hidden
    }
}
exit 0
