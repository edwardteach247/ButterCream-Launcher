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

function Assert-NotReparsePoint([string]$PathToCheck) {
    if (-not (Test-Path -LiteralPath $PathToCheck)) { return }
    $attr = [System.IO.File]::GetAttributes($PathToCheck)
    if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Refusing to modify or read through symlink/reparse point: $PathToCheck"
    }
}

Assert-NotReparsePoint $installFull
Assert-NotReparsePoint $stageFull

# Preserve any existing custom launcher-config.json overrides (e.g. custom launcherRepo/gameRepo/manifestPublicKey)
$existingCfgPath = Join-Path $installFull "bin\launcher-config.json"
$stagedCfgPath = Join-Path $stageFull "bin\launcher-config.json"
$preservedRepo = $null
$preservedLauncherRepo = $null
$preservedManifestUrl = $null
$preservedPubKey = $null
if (Test-Path -LiteralPath $existingCfgPath -PathType Leaf) {
    try {
        $oldCfg = Get-Content -LiteralPath $existingCfgPath -Raw | ConvertFrom-Json
        if ($oldCfg.gameRepo) { $preservedRepo = [string]$oldCfg.gameRepo }
        if ($oldCfg.launcherRepo) { $preservedLauncherRepo = [string]$oldCfg.launcherRepo }
        if ($oldCfg.launcherManifestUrl) { $preservedManifestUrl = [string]$oldCfg.launcherManifestUrl }
        if ($oldCfg.manifestPublicKey) { $preservedPubKey = [string]$oldCfg.manifestPublicKey }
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

# Pre-flight reparse-point check + atomic backup for guaranteed rollback on partial failure
$rollbackDir = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-launcher-rollback-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $rollbackDir -Force | Out-Null
$backedUp = New-Object System.Collections.Generic.List[string]
$createdNew = New-Object System.Collections.Generic.List[string]

try {
    foreach ($rel in $allowedRelFiles) {
        $src = Join-Path $stageFull $rel
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
        Assert-NotReparsePoint $src
        $dst = Join-Path $installFull $rel
        Assert-NotReparsePoint $dst
        if (Test-Path -LiteralPath $dst -PathType Leaf) {
            $bak = Join-Path $rollbackDir $rel
            $bakDir = Split-Path -Parent $bak
            if (-not (Test-Path -LiteralPath $bakDir -PathType Container)) {
                New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
            }
            Copy-Item -LiteralPath $dst -Destination $bak -Force
            $backedUp.Add($rel)
        }
    }

    foreach ($rel in $allowedRelFiles) {
        $src = Join-Path $stageFull $rel
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
        $dst = Join-Path $installFull $rel
        $dstDir = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $dstDir -PathType Container)) {
            New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
        }
        $existed = Test-Path -LiteralPath $dst -PathType Leaf
        Copy-Item -LiteralPath $src -Destination $dst -Force
        if (-not $existed) { $createdNew.Add($rel) }
    }
} catch {
    # Atomic rollback: restore every modified file and remove newly created files
    foreach ($rel in $createdNew) {
        $dst = Join-Path $installFull $rel
        if (Test-Path -LiteralPath $dst -PathType Leaf) {
            Remove-Item -LiteralPath $dst -Force -ErrorAction SilentlyContinue
        }
    }
    foreach ($rel in $backedUp) {
        $bak = Join-Path $rollbackDir $rel
        $dst = Join-Path $installFull $rel
        if (Test-Path -LiteralPath $bak -PathType Leaf) {
            Copy-Item -LiteralPath $bak -Destination $dst -Force -ErrorAction SilentlyContinue
        }
    }
    Remove-Item -LiteralPath $rollbackDir -Recurse -Force -ErrorAction SilentlyContinue
    throw "Launcher update failed and was rolled back cleanly: $($_.Exception.Message)"
}
Remove-Item -LiteralPath $rollbackDir -Recurse -Force -ErrorAction SilentlyContinue

# If the incoming launcher-config.json left fields blank that the user previously configured, preserve them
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
        if ([string]::IsNullOrWhiteSpace($newCfg.manifestPublicKey) -and -not [string]::IsNullOrWhiteSpace($preservedPubKey)) {
            $newCfg | Add-Member -NotePropertyName "manifestPublicKey" -NotePropertyValue $preservedPubKey -Force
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
