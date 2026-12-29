[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$InstallDir,

    [Parameter(Mandatory = $true)]
    [string]$StageDir,

    [int]$WaitPid = 0,
    [switch]$Relaunch,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Stop"

# Recover InstallDir if an older v2.2.0 caller invoked Start-Process without quoting spaces in InstallDir
if (-not (Test-Path -LiteralPath $InstallDir -PathType Container) -and $ExtraArgs -and $ExtraArgs.Count -gt 0) {
    $rebuilt = ($InstallDir + " " + ($ExtraArgs -join " ")).Trim()
    if (Test-Path -LiteralPath $rebuilt -PathType Container) {
        $InstallDir = $rebuilt
    }
}

function Get-UpdPortableDir([string]$SubName) {
    if (-not [string]::IsNullOrWhiteSpace($InstallDir) -and (Test-Path -LiteralPath $InstallDir -PathType Container)) {
        try {
            $cand = Join-Path $InstallDir $SubName
            if (-not (Test-Path -LiteralPath $cand -PathType Container)) {
                New-Item -ItemType Directory -Path $cand -Force -ErrorAction Stop | Out-Null
            }
            $probe = Join-Path $cand (".bc-w-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
            [System.IO.File]::WriteAllText($probe, "", [System.Text.UTF8Encoding]::new($false))
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            return $cand
        } catch {}
    }
    return [System.IO.Path]::GetTempPath()
}

$updTmpRoot = Get-UpdPortableDir "tmp"
$updLogsRoot = Get-UpdPortableDir "logs"
$updLogInInstall = ($updLogsRoot -ne [System.IO.Path]::GetTempPath())
$tempLogPath = if ($updLogInInstall) { Join-Path $updLogsRoot "launcher-update.log" } else { Join-Path $updLogsRoot "bc-launcher-update-last.log" }
$logLines = New-Object System.Collections.Generic.List[string]
function Write-UpdLog([string]$Msg) {
    $line = ("[{0}] {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss.fff"), $Msg)
    $logLines.Add($line)
    try {
        [System.IO.File]::AppendAllText($tempLogPath, $line + "`r`n", [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Flush-InstallLog([string]$TargetRoot) {
    if ($updLogInInstall) { return }
    if ([string]::IsNullOrWhiteSpace($TargetRoot) -or -not (Test-Path -LiteralPath $TargetRoot -PathType Container)) { return }
    try {
        $logsDir = Join-Path $TargetRoot "logs"
        if (-not (Test-Path -LiteralPath $logsDir -PathType Container)) {
            New-Item -ItemType Directory -Path $logsDir -Force | Out-Null
        }
        $dstLog = Join-Path $logsDir "launcher-update.log"
        [System.IO.File]::WriteAllText($dstLog, (($logLines -join "`r`n") + "`r`n"), [System.Text.UTF8Encoding]::new($false))
    } catch {}
}

function Show-UpdaterError([string]$Message) {
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
        [System.Windows.Forms.MessageBox]::Show(
            $Message + "`r`n`r`nLog saved to:`r`n" + $tempLogPath,
            "ButterCream Launcher Update Failed",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    } catch {}
}

try {
    [System.IO.File]::WriteAllText($tempLogPath, "", [System.Text.UTF8Encoding]::new($false))
} catch {}

$splashStatusFile = Join-Path $updTmpRoot "bc-launcher-splash.status"
$splashShownByUpdater = $false
function Set-UpdaterSplashStatus([string]$Text) {
    if (-not $splashShownByUpdater) { return }
    try { [System.IO.File]::WriteAllText($splashStatusFile, $Text, [System.Text.UTF8Encoding]::new($false)) } catch {}
}

# Show branded splash immediately during Update & Restart so users always see live progress.
if ($Relaunch) {
    try {
        $candSplash = Join-Path $StageDir "bin\splash.ps1"
        if (-not (Test-Path -LiteralPath $candSplash -PathType Leaf)) {
            $candSplash = Join-Path $InstallDir "bin\splash.ps1"
        }
        if (Test-Path -LiteralPath $candSplash -PathType Leaf) {
            $tempSplash = Join-Path $updTmpRoot "bc-launcher-splash-upd.ps1"
            Copy-Item -LiteralPath $candSplash -Destination $tempSplash -Force -ErrorAction Stop
            $iconArg = ""
            $candIco = Join-Path $StageDir "bin\buttercream.ico"
            if (-not (Test-Path -LiteralPath $candIco -PathType Leaf)) {
                $candIco = Join-Path $StageDir "bin\buttercreme.ico"
            }
            if (-not (Test-Path -LiteralPath $candIco -PathType Leaf)) {
                $candIco = Join-Path $InstallDir "bin\buttercream.ico"
            }
            if (-not (Test-Path -LiteralPath $candIco -PathType Leaf)) {
                $candIco = Join-Path $InstallDir "bin\buttercreme.ico"
            }
            if (Test-Path -LiteralPath $candIco -PathType Leaf) {
                $tempIco = Join-Path $updTmpRoot "bc-launcher-splash-upd.ico"
                Copy-Item -LiteralPath $candIco -Destination $tempIco -Force -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $tempIco -PathType Leaf) {
                    $iconArg = ' -IconPath "{0}"' -f $tempIco
                }
            }
            $themeArgs = ""
            $candThemes = Join-Path $StageDir "bin\themes.ps1"
            if (-not (Test-Path -LiteralPath $candThemes -PathType Leaf)) {
                $candThemes = Join-Path $InstallDir "bin\themes.ps1"
            }
            if (Test-Path -LiteralPath $candThemes -PathType Leaf) {
                $tempThemes = Join-Path $updTmpRoot "bc-launcher-themes-upd.ps1"
                Copy-Item -LiteralPath $candThemes -Destination $tempThemes -Force -ErrorAction SilentlyContinue
                if (Test-Path -LiteralPath $tempThemes -PathType Leaf) {
                    $themeArgs += ' -ThemesPath "{0}"' -f $tempThemes
                }
            }
            $prefsCand = Join-Path $InstallDir "launcher-prefs.json"
            if (Test-Path -LiteralPath $prefsCand -PathType Leaf) {
                $themeArgs += ' -PrefsPath "{0}"' -f $prefsCand
                try {
                    $rawUpdPrefs = [System.IO.File]::ReadAllText($prefsCand, [System.Text.Encoding]::UTF8)
                    if ($rawUpdPrefs -match '"overlayTheme"\s*:\s*"([A-Za-z0-9_-]+)"') {
                        $themeArgs += ' -ThemeId "{0}"' -f $Matches[1]
                    }
                } catch {}
            }
            $spArgLine = '-NoProfile -ExecutionPolicy Bypass -STA -File "{0}" -InitialStatus "Updating ButterCream Launcher..." -StatusFile "{1}" -MaxSeconds 45{2}{3}' -f $tempSplash, $splashStatusFile, $iconArg, $themeArgs
            $conhostUpd = Join-Path $env:SystemRoot "System32\conhost.exe"
            if (Test-Path -LiteralPath $conhostUpd -PathType Leaf) {
                Start-Process -FilePath $conhostUpd -ArgumentList ("--headless powershell.exe " + $spArgLine) -WorkingDirectory $updTmpRoot | Out-Null
            } else {
                Start-Process -FilePath "powershell.exe" -ArgumentList $spArgLine -WorkingDirectory $updTmpRoot -WindowStyle Hidden | Out-Null
            }
            $splashShownByUpdater = $true
        }
    } catch {}
}

Write-UpdLog "=== ButterCream Launcher Updater starting ==="
Write-UpdLog "InstallDir = $InstallDir"
Write-UpdLog "StageDir   = $StageDir"
Write-UpdLog "WaitPid    = $WaitPid | Relaunch = $($Relaunch.IsPresent)"

try {
    # Wait up to 30 seconds for the parent launcher process to exit cleanly
    if ($WaitPid -gt 0) {
        $exited = $false
        for ($i = 0; $i -lt 120; $i++) {
            $proc = Get-Process -Id $WaitPid -ErrorAction SilentlyContinue
            if (-not $proc) { $exited = $true; break }
            Start-Sleep -Milliseconds 250
        }
        Write-UpdLog "Parent PID $WaitPid exited = $exited"
        Start-Sleep -Milliseconds 350
    }

    $installFull = [System.IO.Path]::GetFullPath($InstallDir).TrimEnd('\', '/')
    $stageFull = [System.IO.Path]::GetFullPath($StageDir).TrimEnd('\', '/')

    if (-not (Test-Path -LiteralPath $installFull -PathType Container)) {
        throw "Install directory not found: $installFull"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $stageFull "bin\launcher.ps1") -PathType Leaf)) {
        throw "Staged launcher update is missing bin\launcher.ps1: $stageFull"
    }

    # Reject only true symbolic links / NTFS junctions - allow OneDrive Cloud Files benign reparse points!
    function Assert-NotSymlinkOrJunction([string]$PathToCheck) {
        if (-not (Test-Path -LiteralPath $PathToCheck)) { return }
        try {
            $item = Get-Item -LiteralPath $PathToCheck -Force -ErrorAction Stop
            if ($item.LinkType -in @("SymbolicLink", "Junction")) {
                throw "Refusing to modify or read through $($item.LinkType): $PathToCheck"
            }
        } catch {
            if ($_.Exception.Message -like "Refusing to modify*") { throw }
        }
    }

    Assert-NotSymlinkOrJunction $installFull
    Assert-NotSymlinkOrJunction $stageFull

    # Preserve any existing custom launcher-config.json overrides (e.g. custom launcherRepo/gameRepo/fallbacks/manifestPublicKey)
    $existingCfgPath = Join-Path $installFull "bin\launcher-config.json"
    $preservedRepo = $null
    $preservedLauncherRepo = $null
    $preservedFallbackGameRepos = $null
    $preservedFallbackLauncherRepos = $null
    $preservedManifestUrl = $null
    $preservedPubKey = $null
    if (Test-Path -LiteralPath $existingCfgPath -PathType Leaf) {
        try {
            $oldCfg = Get-Content -LiteralPath $existingCfgPath -Raw | ConvertFrom-Json
            if ($oldCfg.gameRepo) { $preservedRepo = [string]$oldCfg.gameRepo }
            if ($oldCfg.launcherRepo) { $preservedLauncherRepo = [string]$oldCfg.launcherRepo }
            if ($oldCfg.PSObject.Properties['fallbackGameRepos'] -and $oldCfg.fallbackGameRepos) {
                $preservedFallbackGameRepos = @($oldCfg.fallbackGameRepos | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            }
            if ($oldCfg.PSObject.Properties['fallbackLauncherRepos'] -and $oldCfg.fallbackLauncherRepos) {
                $preservedFallbackLauncherRepos = @($oldCfg.fallbackLauncherRepos | ForEach-Object { [string]$_ } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            }
            if ($oldCfg.launcherManifestUrl) { $preservedManifestUrl = [string]$oldCfg.launcherManifestUrl }
            if ($oldCfg.manifestPublicKey) { $preservedPubKey = [string]$oldCfg.manifestPublicKey }
        } catch {}
    }

    # Copy ONLY launcher-owned files (never touch user state, game binaries, SDK DLLs, data, cache, logs).
    # Bridge allowlist accepts both ButterCream and legacy ButterCream filenames for seamless future renames.
    $allowedRelFiles = @(
        "ButterCream-Launcher.bat",
        "ButterCreme-Launcher.bat",
        "ButterCreme-FullNative-Launcher.bat",
        "README-QUICKSTART.txt",
        "bin\launcher.bat",
        "bin\splash.ps1",
        "bin\launcher.ps1",
        "bin\run-game.ps1",
        "bin\get-build.ps1",
        "bin\get-dlls.ps1",
        "bin\apply-launcher-update.ps1",
        "bin\saves.ps1",
        "bin\profiles.ps1",
        "bin\presets-ui.ps1",
        "bin\buildview.ps1",
        "bin\themes.ps1",
        "bin\easy-mode.ps1",
        "bin\hdrshots.ps1",
        "bin\controls-editor.ps1",
        "bin\mods.ps1",
        "bin\play-report.ps1",
        "bin\viper-keys.json",
        "bin\launcher-config.json",
        "bin\vram-estimates.json",
        "bin\buttercream.ico",
        "bin\buttercreme.ico"
    )

    function Copy-FileWithRetry([string]$SrcPath, [string]$DstPath) {
        $lastErr = $null
        for ($attempt = 1; $attempt -le 6; $attempt++) {
            try {
                Copy-Item -LiteralPath $SrcPath -Destination $DstPath -Force -ErrorAction Stop
                return
            } catch {
                $lastErr = $_
                Start-Sleep -Milliseconds (250 * $attempt)
            }
        }
        throw $lastErr
    }

    # Pre-flight symlink check + atomic backup for guaranteed rollback on partial failure
    $rollbackDir = Join-Path $updTmpRoot ("bc-launcher-rollback-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $rollbackDir -Force | Out-Null
    $backedUp = New-Object System.Collections.Generic.List[string]
    $createdNew = New-Object System.Collections.Generic.List[string]

    try {
        foreach ($rel in $allowedRelFiles) {
            $src = Join-Path $stageFull $rel
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
            Assert-NotSymlinkOrJunction $src
            $dst = Join-Path $installFull $rel
            Assert-NotSymlinkOrJunction $dst
            if (Test-Path -LiteralPath $dst -PathType Leaf) {
                $bak = Join-Path $rollbackDir $rel
                $bakDir = Split-Path -Parent $bak
                if (-not (Test-Path -LiteralPath $bakDir -PathType Container)) {
                    New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
                }
                Copy-FileWithRetry $dst $bak
                $backedUp.Add($rel)
            }
        }

        $copiedCount = 0
        foreach ($rel in $allowedRelFiles) {
            $src = Join-Path $stageFull $rel
            if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { continue }
            $dst = Join-Path $installFull $rel
            $dstDir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dstDir -PathType Container)) {
                New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
            }
            $existed = Test-Path -LiteralPath $dst -PathType Leaf
            Copy-FileWithRetry $src $dst
            if (-not $existed) { $createdNew.Add($rel) }
            $copiedCount++
        }
        Write-UpdLog "Copied $copiedCount launcher file(s) successfully."
    } catch {
        Write-UpdLog "ERROR during copy: $($_.Exception.Message) - rolling back..."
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
            $hasNewFbGame = ($newCfg.PSObject.Properties['fallbackGameRepos'] -and @($newCfg.fallbackGameRepos | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0)
            if (-not $hasNewFbGame -and $preservedFallbackGameRepos -and $preservedFallbackGameRepos.Count -gt 0) {
                $newCfg | Add-Member -NotePropertyName "fallbackGameRepos" -NotePropertyValue @($preservedFallbackGameRepos) -Force
                $changed = $true
            }
            $hasNewFbLauncher = ($newCfg.PSObject.Properties['fallbackLauncherRepos'] -and @($newCfg.fallbackLauncherRepos | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0)
            if (-not $hasNewFbLauncher -and $preservedFallbackLauncherRepos -and $preservedFallbackLauncherRepos.Count -gt 0) {
                $newCfg | Add-Member -NotePropertyName "fallbackLauncherRepos" -NotePropertyValue @($preservedFallbackLauncherRepos) -Force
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

    # Clean up staging temp folder if it lives under <InstallDir>\tmp or %TEMP%
    try {
        $tempRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath()).TrimEnd('\', '/')
        $localTmpRoot = [System.IO.Path]::GetFullPath((Join-Path $installFull "tmp")).TrimEnd('\', '/')
        $stageParent = Split-Path -Parent $stageFull
        if ($stageParent -and (
                $stageParent.StartsWith($localTmpRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
                $stageParent.StartsWith($tempRoot, [System.StringComparison]::OrdinalIgnoreCase)
            )) {
            Remove-Item -LiteralPath $stageFull -Recurse -Force -ErrorAction SilentlyContinue
        }
    } catch {}

    if ($Relaunch) {
        Set-UpdaterSplashStatus "Restarting ButterCream Launcher..."
        $launcherPs1 = Join-Path $installFull "bin\launcher.ps1"
        $conhostExe = Join-Path $env:SystemRoot "System32\conhost.exe"
        if (Test-Path -LiteralPath $launcherPs1 -PathType Leaf) {
            if (Test-Path -LiteralPath $conhostExe -PathType Leaf) {
                $relaunchArgs = '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "{0}"' -f $launcherPs1
                Write-UpdLog "Relaunching headless: $conhostExe $relaunchArgs"
                Start-Process -FilePath $conhostExe -ArgumentList $relaunchArgs -WorkingDirectory $installFull
            } else {
                $relaunchArgs = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "{0}"' -f $launcherPs1
                Write-UpdLog "Relaunching directly: powershell.exe $relaunchArgs"
                Start-Process -FilePath "powershell.exe" -ArgumentList $relaunchArgs -WorkingDirectory $installFull
            }
        } else {
            $launchBat = Join-Path $installFull "bin\launcher.bat"
            if (Test-Path -LiteralPath $launchBat -PathType Leaf) {
                Write-UpdLog "Fallback relaunch via launcher.bat: $launchBat"
                Start-Process -FilePath $launchBat -WorkingDirectory $installFull -WindowStyle Hidden
            }
        }
    }

    Write-UpdLog "=== Launcher update completed cleanly ==="
    Flush-InstallLog $installFull
    exit 0
} catch {
    Set-UpdaterSplashStatus "__CLOSE__"
    $errMsg = $_.Exception.Message
    Write-UpdLog "FATAL: $errMsg"
    Flush-InstallLog $InstallDir
    Show-UpdaterError $errMsg
    exit 1
}
