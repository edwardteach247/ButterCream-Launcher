[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("vram4gb", "maxfps", "performance", "balanced", "seriess", "seriesx", "portwatch", "ultra", "maxsettings", "ps5pro", "uma", "gtx1080", "ingame")]
    [string]$Preset,

    [Parameter(Mandatory = $true)]
    [string]$GameDir,

    [ValidateSet("precompile", "fast")]
    [string]$PipelineMode = "precompile",

    [ValidateSet("", "auto", "used_only", "all")]
    [string]$WarmMode = "",

    [ValidateSet("release", "diag")]
    [string]$Channel = "release",

    [string]$DiagProfile = "none",
    [switch]$DiagHeavyD3d12Debug,
    [switch]$DiagCardTimesAll,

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
    [string]$CacheDir = "",
    [string]$DataDir = "",
    [string]$ControlsIni = "",
    [int]$StreamBudgetMb = 0,
    [string]$OverlayTheme = "",
    [string]$AmbientLightingQuality = "",
    [string]$ParticleLightingQuality = "",
    [string]$VolumetricsRaymarchQuality = "",
    [switch]$Compact8GbAmd,
    [switch]$Compact6Gb,
    [switch]$LowVramGpu,
    [switch]$AmdRx9000,
    [string]$GpuNameOverride = "",
    [switch]$DisableMods,
    [switch]$NoLauncherSync,
    [switch]$UltimateEdition,
    [switch]$ViceCityPack,
    [switch]$UltrawideEdgeHud,
    [switch]$EnableMfgUnlocker,
    [ValidateSet("", "fast", "exact")]
    [string]$LegacyBaryMode = "",
    [switch]$LegacySkipFarShadows,
    [switch]$LegacySkipGrass,
    [switch]$LegacyNanScrub,
    [ValidateSet("", "on", "off")]
    [string]$RawReflections = "",
    [switch]$SteadierSound,
    [switch]$NoGpuCrashAuto,
    [string]$PresetOverridesFile = "",
    [string]$CustomPresetId = "",
    [ValidateSet("prompt", "auto")]
    [string]$F10SyncMode = "prompt",
    [switch]$LauncherManaged,
    [switch]$SkipAutoPrecompile,
    [string]$CustomBuildDir = "",
    [switch]$NoLaunch,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Continue"

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$modsHelperScript = Join-Path $binDir "mods.ps1"
if (Test-Path -LiteralPath $modsHelperScript -PathType Leaf) {
    $prevModsEap = $ErrorActionPreference
    try { . $modsHelperScript } catch {} finally { $ErrorActionPreference = $prevModsEap }
}
$profilesHelperScript = Join-Path $binDir "profiles.ps1"
if (Test-Path -LiteralPath $profilesHelperScript -PathType Leaf) {
    $prevProfEap = $ErrorActionPreference
    try { . $profilesHelperScript } catch {} finally { $ErrorActionPreference = $prevProfEap }
}
$isDiag = ($Channel -eq "diag")
$customBuildActive = $false
$customBuildRoot = ""
$customBuildMeta = $null
$exeCandidates = if ($isDiag) { @("ButterCream-diag.exe", "larp-diag.exe") } else { @("ButterCream.exe", "larp.exe") }
$exeName = $exeCandidates[0]
$larpExe = Join-Path $binDir $exeName
if (-not $isDiag -and -not [string]::IsNullOrWhiteSpace($CustomBuildDir)) {
    $cbCand = $CustomBuildDir.Trim().Trim('"').TrimEnd('\', '/')
    if (-not [System.IO.Path]::IsPathRooted($cbCand)) {
        Write-Host "[ERROR] Custom build folder must be an absolute path: $CustomBuildDir" -ForegroundColor Red
        if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
        exit 1
    }
    if (-not (Test-Path -LiteralPath $cbCand -PathType Container)) {
        Write-Host "[ERROR] Custom build folder does not exist: $cbCand" -ForegroundColor Red
        if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
        exit 1
    }
    $foundCustom = ""
    foreach ($candName in $exeCandidates) {
        $candPath = Join-Path $cbCand $candName
        if (Test-Path -LiteralPath $candPath -PathType Leaf) {
            $exeName = $candName
            $larpExe = $candPath
            $foundCustom = $candPath
            break
        }
    }
    if ([string]::IsNullOrWhiteSpace($foundCustom)) {
        Write-Host "[ERROR] Custom build folder has no ButterCream.exe or larp.exe: $cbCand" -ForegroundColor Red
        if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
        exit 1
    }
    $customBuildActive = $true
    $customBuildRoot = $cbCand
    $biPath = Join-Path $cbCand "build-info.json"
    if (Test-Path -LiteralPath $biPath -PathType Leaf) {
        try { $customBuildMeta = Get-Content -LiteralPath $biPath -Raw | ConvertFrom-Json } catch {}
    }
} else {
    foreach ($candName in $exeCandidates) {
        $candPath = Join-Path $binDir $candName
        if (Test-Path -LiteralPath $candPath -PathType Leaf) {
            $exeName = $candName
            $larpExe = $candPath
            break
        }
    }
}
function Get-BcFileAgilityMinor([string]$DllPath) {
    if (-not (Test-Path -LiteralPath $DllPath -PathType Leaf)) { return $null }
    try {
        $vi = (Get-Item -LiteralPath $DllPath).VersionInfo
        if ($vi.FileMajorPart -eq 1 -and $vi.FileMinorPart -ge 600) {
            return [int]$vi.FileMinorPart
        }
    } catch {}
    return $null
}
$script:agilityOverrideNote = ""
function Resolve-CompanionPath([string]$RelPath) {
    $managedPath = Join-Path $binDir $RelPath
    if ($customBuildActive -and -not [string]::IsNullOrWhiteSpace($customBuildRoot)) {
        $pCustom = Join-Path $customBuildRoot $RelPath
        if ($RelPath -ieq "D3D12\D3D12Core.dll") {
            $cMinor = Get-BcFileAgilityMinor $pCustom
            $mMinor = Get-BcFileAgilityMinor $managedPath
            if ($null -ne $mMinor -and $mMinor -ge 621 -and ($null -eq $cMinor -or $cMinor -lt $mMinor)) {
                $cLabel = if ($null -ne $cMinor) { "1.$cMinor" } else { "missing" }
                $script:agilityOverrideNote = "Custom folder D3D12\D3D12Core.dll is $cLabel while managed bin\ has 1.$mMinor - run Download DLLs to sync the custom folder for exe-relative loading."
                return $managedPath
            }
        }
        if (Test-Path -LiteralPath $pCustom) { return $pCustom }
    }
    return $managedPath
}
$cleanGameDir = $GameDir.Trim().Trim('"').TrimEnd('\', '/')
$gameExe = Join-Path $cleanGameDir "game_scarlett_master.exe"

if (-not $NoLaunch -and -not (Test-Path -LiteralPath $larpExe -PathType Leaf)) {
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
    Write-Host "        Point the launcher to your v1.0.2.1 game files containing game_scarlett_master.exe." -ForegroundColor Yellow
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 2
}

$d3d12Core = Resolve-CompanionPath "D3D12\D3D12Core.dll"
if (-not [string]::IsNullOrWhiteSpace($script:agilityOverrideNote)) {
    Write-Host ("[INFO] " + $script:agilityOverrideNote) -ForegroundColor Yellow
}
if (-not $NoLaunch -and -not (Test-Path -LiteralPath $d3d12Core -PathType Leaf)) {
    Write-Host "[ERROR] Missing D3D12 Agility SDK: $d3d12Core" -ForegroundColor Red
    Write-Host "        Use the launcher's 'Download DLLs...' button (or copy D3D12Core.dll into bin\D3D12\)." -ForegroundColor Yellow
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 1
}

# Single-instance named mutex so double-clicking Play cannot start two overlapping sessions (`12-funk-larp 47b0184`).
$script:bcStartMutex = $null
$script:bcStartMutexHeld = $false
function Release-StartMutex {
    if ($script:bcStartMutex) {
        try {
            if ($script:bcStartMutexHeld) { $script:bcStartMutex.ReleaseMutex() }
        } catch {}
        try { $script:bcStartMutex.Dispose() } catch {}
        $script:bcStartMutex = $null
        $script:bcStartMutexHeld = $false
    }
}
if (-not $NoLaunch) {
    try {
        $script:bcStartMutex = New-Object System.Threading.Mutex($false, "Local\ButterCreme-Game-Start")
        try {
            $script:bcStartMutexHeld = $script:bcStartMutex.WaitOne(0)
        } catch [System.Threading.AbandonedMutexException] {
            $script:bcStartMutexHeld = $true
        }
        if (-not $script:bcStartMutexHeld) {
            try { $script:bcStartMutex.Dispose() } catch {}
            $script:bcStartMutex = $null
            Write-Host "ButterCream is already starting or running in another launch session. Close the running game first." -ForegroundColor Yellow
            if (-not $NoPauseOnError -and -not $LauncherManaged) { Read-Host "Press Enter to close" }
            exit 1
        }
    } catch {
        $script:bcStartMutex = $null
        $script:bcStartMutexHeld = $false
    }
}

$startupWarnings = New-Object System.Collections.Generic.List[string]
if (Test-Path -LiteralPath $d3d12Core -PathType Leaf) {
    try {
        $d3dVi = (Get-Item -LiteralPath $d3d12Core -ErrorAction Stop).VersionInfo
        if ($d3dVi.FileMajorPart -ne 1 -or $d3dVi.FileMinorPart -lt 621) {
            $startupWarnings.Add(("Stale D3D12Core.dll ({0}.{1}) detected - Agility SDK 1.621+ is recommended! Use 'Download DLLs...' to upgrade." -f $d3dVi.FileMajorPart, $d3dVi.FileMinorPart))
        }
    } catch {}
}

# Pre-launch appdata0.rpf / .rpf package check (`47-clancy-larp 58b27f8` / `0781045`, #1018/#967)
if (-not $NoLaunch) {
    try {
        if (Get-Command Test-KnownGameExeHash -ErrorAction SilentlyContinue) {
            $geChk = Test-KnownGameExeHash -ExePath $gameExe
            if ($geChk.Warning) { $startupWarnings.Add($geChk.Warning) }
        }
    } catch {}
    try {
        $rpfFiles = @(Get-ChildItem -LiteralPath $cleanGameDir -File -ErrorAction Stop | Where-Object { $_.Extension -ieq ".rpf" } | Sort-Object Name)
        $hasAppData = $false
        foreach ($rf in $rpfFiles) { if ($rf.Name -ieq "appdata0.rpf") { $hasAppData = $true; break } }
        if (-not $hasAppData) {
            $renamedRpf = $rpfFiles | Where-Object { $_.Name.StartsWith("appdata0", [System.StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1
            if ($renamedRpf) {
                $startupWarnings.Add("Found '$($renamedRpf.Name)' instead of appdata0.rpf in the game folder - rename it to appdata0.rpf or the game may fail to start.")
            } else {
                $nestedRpf = Get-ChildItem -LiteralPath $cleanGameDir -Directory -ErrorAction SilentlyContinue | Sort-Object Name |
                    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "appdata0.rpf") -PathType Leaf } | Select-Object -First 1
                if ($nestedRpf) {
                    $startupWarnings.Add("appdata0.rpf is inside subfolder '$($nestedRpf.Name)' instead of next to game_scarlett_master.exe.")
                } else {
                    $startupWarnings.Add("appdata0.rpf is missing from the game folder - check that game_scarlett_master.exe sits beside appdata0.rpf and the other .rpf files.")
                }
            }
        } else {
            $cloudMask = 0x441000
            foreach ($rf in $rpfFiles) {
                if ($rf.Length -eq 0 -or (([int]$rf.Attributes -band $cloudMask) -ne 0)) {
                    $startupWarnings.Add("Game package '$($rf.Name)' is empty (0 bytes) or a cloud-only file (OneDrive/similar) - copy it again or choose 'Always keep on this device'.")
                    break
                }
            }
        }
    } catch {}
}

# Foreign shader-replace check against shipped-shaders.txt (warn only - never auto-delete)
try {
    $srDir = Join-Path $binDir "shader-replace"
    $manifestTxt = Join-Path $srDir "shipped-shaders.txt"
    if (-not (Test-Path -LiteralPath $manifestTxt -PathType Leaf)) {
        $altManifestTxt = Join-Path $srDir "SHIPPED_SHADERS.txt"
        if (Test-Path -LiteralPath $altManifestTxt -PathType Leaf) { $manifestTxt = $altManifestTxt }
    }
    if (Test-Path -LiteralPath $srDir -PathType Container) {
        if (Test-Path -LiteralPath (Join-Path $srDir ".shader-pack-version") -PathType Leaf) {
            $startupWarnings.Add("Third-party Victory/ReVictory shader pack marker (.shader-pack-version) found in bin\shader-replace\ - may conflict with ButterCream shaders (not deleted automatically).")
        }
        if (Test-Path -LiteralPath $manifestTxt -PathType Leaf) {
            $shippedSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($ln in (Get-Content -LiteralPath $manifestTxt -ErrorAction SilentlyContinue)) {
                $t = ([string]$ln).Trim().Replace('\', '/')
                if (-not $t -or $t.StartsWith("#")) { continue }
                [void]$shippedSet.Add($t)
            }
            $foreignSamples = New-Object System.Collections.Generic.List[string]
            $foreignCount = 0
            $srRootLen = $srDir.TrimEnd('\', '/').Length + 1
            Get-ChildItem -LiteralPath $srDir -Recurse -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -in @(".dxil", ".hlsl", ".views", ".interface") } |
                ForEach-Object {
                    $rel = $_.FullName.Substring($srRootLen).Replace('\', '/')
                    if (-not $shippedSet.Contains($rel)) {
                        $foreignCount++
                        if ($foreignSamples.Count -lt 3) { $foreignSamples.Add($rel) }
                    }
                }
            if ($foreignCount -gt 0) {
                $fPrev = $foreignSamples -join ", "
                if ($foreignCount -gt $foreignSamples.Count) { $fPrev += " (+$($foreignCount - $foreignSamples.Count) more)" }
                $startupWarnings.Add("$foreignCount unrecognized foreign/stale shader file(s) found in bin\shader-replace\ [$fPrev] - not deleted automatically (use System Check -> 'Clean Foreign').")
            }
        }
        # Legacy 8-bit lighting-tile SHA-256 audit (matches pcsetup/shaders.rs:49-73; warn only - never auto-delete)
        $legacyTileSpecs = @{
            300020 = @("1f3ccd52ec2410d679d327a257cc652f4adbe89b1ad9ca2585eaf2d323234198")
            40456  = @("b55732c13a2772c315a1decba02280781c14af5360dac84f93b36d71ef6c0526")
            40636  = @("652504ef701942416cff57600051c4ef5a1f6b7844e6e943c99dee7b275dc9e0")
            289836 = @("4f354d92a23c340425ea2bb92f013ed7783b382e183f2cb3b1280eec5463ff5a")
            206220 = @("1932d4a3e215764cdea167b6aace90d490259f2ac6ad24c52234749e97fd663a")
            200448 = @("257ce4368e3c14ef627f3742fc84da3d2b3bc5dce503ea719f2ccb868111f055")
            245936 = @("b2af581eab02508304eabc62a4c6bec7fe66b8edcdeff373d18f0fc84768ebba")
            333200 = @("61bd3a8fbd572d082781e20b4ed1093b86ae7437498a90fa2b0ea1354e81b639")
            219156 = @("60d1e1e67aa65197fbd30007ff79299b9f996550fec408926cbe9de6e517f681")
            30476  = @("127e5ef9ae6042493f7cbef4c68af3bf3d96ff3c0e589802fd1929cfdc305197")
            243600 = @("271293723b9e8c9fca3ccc4c9deff310c46afba681a5559ec92290cf234d0af5")
            42268  = @("ec6762f7fb63730ba87c2eed85290405ce28d8aadbaf8f0b9170137398e4a1c1")
            12556  = @("bb6a0c16ec509927230f369ec1357d452dab06bb41c6f2221254439ea72e460e")
            31552  = @("0de24e4fdf3b3a18d3628372f8f1c231833cfec5d1909afc5266901796d7e1e3")
            279560 = @("616afe7303eae7f4fdf6b73c4507589872d2e9a5c46b8225644ec79195a578c6")
            327640 = @("709660f7e5ae36dd14028c3a200ecf4ff57af608eb63eebdfa9775f5e19b1fe3")
            113784 = @("6cc5bd57d9a5496af2ba30ad24c15c677db0eb38d503fb1c52f082831f5d9f0c")
            12584  = @("e94226343b3d829f928b4ffcd83693c5d36508b5304370b3556083a62d2d4f66")
            12540  = @("28c2cce78829cfb3bc112e7d0a9187837c4cbba16d9a0a06d688036656a6fab7")
        }
        $legacyHits = New-Object System.Collections.Generic.List[string]
        $srRootLenL = $srDir.TrimEnd('\', '/').Length + 1
        $tileCands = @(Get-ChildItem -LiteralPath $srDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^[0-9a-f]{16}\.compute\.dxil$' })
        $nvOdPath = Join-Path $srDir "nvidia-od\191ecaed66eea3b1.compute.dxil"
        if (Test-Path -LiteralPath $nvOdPath -PathType Leaf) { $tileCands += (Get-Item -LiteralPath $nvOdPath) }
        foreach ($tc in $tileCands) {
            if ($legacyTileSpecs.ContainsKey([int]$tc.Length)) {
                $sha = (Get-FileHash -LiteralPath $tc.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($legacyTileSpecs[[int]$tc.Length] -contains $sha) {
                    $legacyHits.Add($tc.FullName.Substring($srRootLenL).Replace('\', '/'))
                }
            }
        }
        if ($legacyHits.Count -gt 0) {
            $lPrev = ($legacyHits | Select-Object -First 3) -join ", "
            if ($legacyHits.Count -gt 3) { $lPrev += " (+$($legacyHits.Count - 3) more)" }
            $startupWarnings.Add("Legacy 8-bit lighting-tile shader pack detected ($($legacyHits.Count) file(s): $lPrev) - update/switch to bundled shaders in System Check.")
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

# Battery power warning (laptops/handhelds heavily throttle GPU/CPU TDP unplugged)
if (-not $NoLaunch) {
    try {
        $batList = @(Get-CimInstance -ClassName "Win32_Battery" -ErrorAction SilentlyContinue)
        if ($batList.Count -gt 0 -and @($batList | Where-Object { $_.BatteryStatus -eq 1 }).Count -gt 0) {
            $batPct = if ($null -ne $batList[0].EstimatedChargeRemaining) { "$($batList[0].EstimatedChargeRemaining)%" } else { "unknown %" }
            $startupWarnings.Add("Running on battery power ($batPct): plug in AC power! Gaming laptops heavily throttle GPU/CPU performance on battery, which can cause low FPS, stutter, slow boots, or 30/60 Hz pacing.")
        }
    } catch {}
}

$dataDir = if (-not [string]::IsNullOrWhiteSpace($DataDir)) {
    $DataDir.Trim().Trim('"').TrimEnd('\', '/')
} else {
    Join-Path $rootDir "data"
}
$cleanControlsIni = if (-not [string]::IsNullOrWhiteSpace($ControlsIni)) {
    $ControlsIni.Trim().Trim('"')
} else {
    ""
}
$cacheDir = if (-not [string]::IsNullOrWhiteSpace($CacheDir)) {
    $candCacheDir = $CacheDir.Trim().Trim('"').TrimEnd('\', '/')
    $isForeignVodkaCache = $false
    foreach ($seg in ($candCacheDir -split '[\\/]+')) {
        if ($seg.Equals("app.skuza.vodka", [System.StringComparison]::OrdinalIgnoreCase)) {
            $isForeignVodkaCache = $true
            break
        }
    }
    if ($isForeignVodkaCache) {
        Write-Host "[WARN] Refusing foreign VODKA profile cache path ($candCacheDir); using ButterCream's own cache folder." -ForegroundColor Yellow
        Join-Path $rootDir "cache"
    } else {
        $candCacheDir
    }
} else {
    Join-Path $rootDir "cache"
}
$logsDir = Join-Path $rootDir "logs"
$modsDir = Join-Path $rootDir "mods"
if (-not $NoLaunch) {
    New-Item -ItemType Directory -Path $dataDir, $cacheDir, $logsDir, $modsDir -Force | Out-Null
}

function Write-SettingsIniAtomic {
    param(
        [Parameter(Mandatory = $true)][string]$IniPath,
        [hashtable]$PictureUpdates = @{},
        [hashtable]$UntestedUpdates = @{}
    )
    if ((-not $PictureUpdates -or $PictureUpdates.Count -eq 0) -and (-not $UntestedUpdates -or $UntestedUpdates.Count -eq 0)) {
        return $true
    }
    $iniDir = Split-Path -Parent $IniPath
    if ($iniDir -and -not (Test-Path -LiteralPath $iniDir -PathType Container)) {
        New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
    }

    $existingLines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $IniPath -PathType Leaf) {
        # Refuse to overwrite an unreadable or corrupt (binary/NUL) settings.ini (`18-larpcity-neo ec3880a`)
        try {
            $rawBytes = [System.IO.File]::ReadAllBytes($IniPath)
        } catch {
            throw "Refusing to overwrite unreadable settings.ini ($IniPath): $($_.Exception.Message)"
        }
        foreach ($b in $rawBytes) {
            if ($b -eq 0) {
                throw "Refusing to overwrite corrupt settings.ini containing NUL bytes: $IniPath"
            }
        }
        $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
        try {
            $rawText = $strictUtf8.GetString($rawBytes)
        } catch {
            throw "Refusing to overwrite corrupt non-UTF-8 settings.ini: $IniPath"
        }
        if ($rawText.Length -gt 0 -and $rawText[0] -eq [char]0xFEFF) { $rawText = $rawText.Substring(1) }
        $bakPath = Join-Path $iniDir "settings.before-launcher.ini"
        if (-not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
            try { Copy-Item -LiteralPath $IniPath -Destination $bakPath -Force } catch {}
        }
        foreach ($ln in ($rawText -split "`r?`n")) {
            $existingLines.Add($ln)
        }
        while ($existingLines.Count -gt 0 -and $existingLines[$existingLines.Count - 1] -eq "") {
            $existingLines.RemoveAt($existingLines.Count - 1)
        }
    }

    $sectionUpdates = @{
        "picture"  = (New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase))
        "untested" = (New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase))
    }
    if ($PictureUpdates) {
        foreach ($k in $PictureUpdates.Keys) { $sectionUpdates["picture"][[string]$k] = [string]$PictureUpdates[$k] }
    }
    if ($UntestedUpdates) {
        foreach ($k in $UntestedUpdates.Keys) { $sectionUpdates["untested"][[string]$k] = [string]$UntestedUpdates[$k] }
    }
    $written = @{
        "picture"  = (New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase))
        "untested" = (New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase))
    }

    $outLines = New-Object System.Collections.Generic.List[string]
    $curSec = ""
    $flushSec = {
        param([string]$SecName)
        if ($SecName -and $sectionUpdates.ContainsKey($SecName)) {
            $map = $sectionUpdates[$SecName]
            $doneSet = $written[$SecName]
            foreach ($kv in $map.GetEnumerator()) {
                if (-not $doneSet.Contains($kv.Key)) {
                    $valTrim = $kv.Value.Trim()
                    if (-not [string]::IsNullOrWhiteSpace($valTrim) -and -not $valTrim.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
                        $outLines.Add("$($kv.Key) = $valTrim")
                    }
                    [void]$doneSet.Add($kv.Key)
                }
            }
        }
    }
    $seenSections = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($raw in $existingLines) {
        $tr = $raw.Trim()
        if ($tr -match '^\[([^\]]+)\]$') {
            & $flushSec $curSec
            $curSec = $Matches[1].Trim().ToLowerInvariant()
            [void]$seenSections.Add($curSec)
            $outLines.Add($raw)
            continue
        }
        if ($curSec -and $sectionUpdates.ContainsKey($curSec) -and $tr -match '^([^#;=][^=]*?)\s*=\s*(.*)$') {
            $k = $Matches[1].Trim()
            if ($sectionUpdates[$curSec].ContainsKey($k)) {
                $newVal = $sectionUpdates[$curSec][$k].Trim()
                [void]$written[$curSec].Add($k)
                if ([string]::IsNullOrWhiteSpace($newVal) -or $newVal.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
                    continue
                }
                $outLines.Add("$k = $newVal")
                continue
            }
        }
        $outLines.Add($raw)
    }
    & $flushSec $curSec

    foreach ($secName in @("picture", "untested")) {
        if (-not $seenSections.Contains($secName)) {
            $pending = New-Object System.Collections.Generic.List[string]
            foreach ($kv in $sectionUpdates[$secName].GetEnumerator()) {
                $valTrim = $kv.Value.Trim()
                if (-not [string]::IsNullOrWhiteSpace($valTrim) -and -not $valTrim.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $pending.Add("$($kv.Key) = $valTrim")
                }
            }
            if ($pending.Count -gt 0) {
                if ($outLines.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($outLines[$outLines.Count - 1])) {
                    $outLines.Add("")
                }
                $outLines.Add("[$secName]")
                foreach ($pl in $pending) { $outLines.Add($pl) }
            }
        }
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $textOut = if ($outLines.Count -gt 0) { ($outLines -join "`r`n") + "`r`n" } else { "[picture]`r`n" }
    $tmp = $IniPath + ".tmp." + $PID
    [System.IO.File]::WriteAllText($tmp, $textOut, $utf8NoBom)

    # Atomic replace with 20x25ms retry on Defender/AV PermissionDenied or sharing violation (`01-vodka 30e05ef`)
    $maxRetries = 20
    for ($attempt = 0; $attempt -le $maxRetries; $attempt++) {
        try {
            Move-Item -LiteralPath $tmp -Destination $IniPath -Force -ErrorAction Stop
            return $true
        } catch {
            $ex = $_.Exception
            $isTransient = ($ex -is [System.UnauthorizedAccessException]) -or ($ex -is [System.IO.IOException])
            if ($isTransient -and $attempt -lt $maxRetries) {
                Start-Sleep -Milliseconds 25
                continue
            }
            if (Test-Path -LiteralPath $tmp -PathType Leaf) {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
            throw
        }
    }
    return $true
}

function Get-BlockedEngineSwitchNames {
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($n in @(
        "PATH", "PATHEXT", "SYSTEMROOT", "SYSTEMDRIVE", "COMSPEC", "WINDIR",
        "TEMP", "TMP", "USERPROFILE", "APPDATA", "LOCALAPPDATA",
        "PROGRAMDATA", "PROGRAMFILES", "OS", "PSMODULEPATH",
        "USERNAME", "USERDOMAIN", "COMPUTERNAME", "HOMEDRIVE", "HOMEPATH"
    )) {
        [void]$set.Add($n)
    }
    return ,$set
}

function Format-EngineSwitchDisplay([string]$Key, [string]$Value, [bool]$IsUnset) {
    if ($IsUnset) { return "$Key=<unset>" }
    if ($Key.Equals("LARP_OWNED", [System.StringComparison]::OrdinalIgnoreCase)) { return "$Key=<set>" }
    return "$Key=$Value"
}

function Get-ExplicitProcessEnvNames([string[]]$ExcludeNames = @()) {
    $excl = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($ex in $ExcludeNames) {
        if (-not [string]::IsNullOrEmpty($ex)) { [void]$excl.Add($ex) }
    }
    $set = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($de in ([Environment]::GetEnvironmentVariables("Process").GetEnumerator())) {
        $k = [string]$de.Key
        $v = [string]$de.Value
        if (-not [string]::IsNullOrEmpty($k) -and -not [string]::IsNullOrEmpty($v) -and -not $excl.Contains($k)) {
            [void]$set.Add($k)
        }
    }
    return ,$set
}

function Read-EngineSwitches([string]$TargetBinDir) {
    $path = Join-Path $TargetBinDir "engine-switches.txt"
    $entries = New-Object 'System.Collections.Specialized.OrderedDictionary' ([System.StringComparer]::OrdinalIgnoreCase)
    $warnings = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [PSCustomObject]@{ Path = $path; Exists = $false; Entries = @(); Warnings = @() }
    }
    $rawText = $null
    try {
        $fs = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
            try { $rawText = $sr.ReadToEnd() } finally { $sr.Dispose() }
        } finally {
            $fs.Dispose()
        }
    } catch {
        $warnings.Add(("Could not read bin\engine-switches.txt: {0}" -f $_.Exception.Message))
        return [PSCustomObject]@{ Path = $path; Exists = $true; Entries = @(); Warnings = $warnings.ToArray() }
    }
    if ($null -eq $rawText) { $rawText = "" }
    if ($rawText.IndexOf([char]0) -ge 0) {
        $warnings.Add("bin\engine-switches.txt contains NUL bytes (binary/corrupt) - ignoring file.")
        return [PSCustomObject]@{ Path = $path; Exists = $true; Entries = @(); Warnings = $warnings.ToArray() }
    }
    if ($rawText.Length -gt 0 -and $rawText[0] -eq [char]0xFEFF) {
        $rawText = $rawText.Substring(1)
    }

    $blocked = Get-BlockedEngineSwitchNames
    $lines = $rawText -split "\r\n|\n|\r"
    for ($idx = 0; $idx -lt $lines.Length; $idx++) {
        $lineNum = $idx + 1
        $trimmed = $lines[$idx].Trim()
        if ([string]::IsNullOrEmpty($trimmed)) { continue }
        if ($trimmed.StartsWith("#")) { continue }

        $preview = if ($trimmed.Length -gt 80) { $trimmed.Substring(0, 80) + "..." } else { $trimmed }
        $eqIdx = $trimmed.IndexOf('=')
        if ($eqIdx -lt 0) {
            $warnings.Add(("bin\engine-switches.txt line {0}: ignored malformed line (expected KEY=VALUE): {1}" -f $lineNum, $preview))
            continue
        }
        $key = $trimmed.Substring(0, $eqIdx).Trim()
        $rhs = $trimmed.Substring($eqIdx + 1).Trim()
        if ($key -cnotmatch '^[A-Za-z_][A-Za-z0-9_]*\z') {
            $warnings.Add(("bin\engine-switches.txt line {0}: ignored invalid variable name '{1}'" -f $lineNum, $key))
            continue
        }
        if ($blocked.Contains($key)) {
            $warnings.Add(("bin\engine-switches.txt line {0}: refused protected system variable '{1}'" -f $lineNum, $key))
            continue
        }

        $val = ""
        if ($rhs.Length -gt 0) {
            $firstCh = $rhs[0]
            if ($firstCh -eq '"' -or $firstCh -eq "'") {
                $closeIdx = $rhs.IndexOf($firstCh, 1)
                if ($closeIdx -lt 0) {
                    $warnings.Add(("bin\engine-switches.txt line {0}: ignored line with unclosed quote for '{1}'" -f $lineNum, $key))
                    continue
                }
                $tail = $rhs.Substring($closeIdx + 1).Trim()
                if ($tail.Length -gt 0 -and -not $tail.StartsWith("#")) {
                    $warnings.Add(("bin\engine-switches.txt line {0}: ignored trailing text after closing quote for '{1}'" -f $lineNum, $key))
                    continue
                }
                $val = $rhs.Substring(1, $closeIdx - 1)
            } else {
                $commentIdx = -1
                for ($ci = 0; $ci -lt $rhs.Length; $ci++) {
                    if ($rhs[$ci] -eq '#' -and ($ci -eq 0 -or [char]::IsWhiteSpace($rhs[$ci - 1]))) {
                        $commentIdx = $ci
                        break
                    }
                }
                if ($commentIdx -ge 0) {
                    $rhs = $rhs.Substring(0, $commentIdx)
                }
                $val = $rhs.Trim()
            }
        }

        $entry = [PSCustomObject]@{
            Key     = $key
            Value   = $val
            IsUnset = [string]::IsNullOrEmpty($val)
            Line    = $lineNum
        }
        if ($entries.Contains($key)) {
            $entries.Remove($key)
        }
        $entries.Add($key, $entry)
    }

    $outList = New-Object System.Collections.Generic.List[object]
    foreach ($ev in $entries.Values) { $outList.Add($ev) }
    return [PSCustomObject]@{
        Path     = $path
        Exists   = $true
        Entries  = $outList.ToArray()
        Warnings = $warnings.ToArray()
    }
}

# Clear any previous crash report so the launcher only surfaces crashes from this session
$lastCrashJsonPath = Join-Path $logsDir "last-crash.json"
$lastSessionJsonPath = Join-Path $logsDir "last-session.json"
if (Test-Path -LiteralPath $lastCrashJsonPath -PathType Leaf) {
    Remove-Item -LiteralPath $lastCrashJsonPath -Force -ErrorAction SilentlyContinue
}

# Preserve caller-supplied LARP_OWNED before clearing preset vars so comma-separated add-on merges
# never drop user-set entries (`57-larp-more-better` PR #53 `eec6872`).
$callerLarpOwned = [Environment]::GetEnvironmentVariable("LARP_OWNED", "Process")

# Clear preset-specific and external path env vars first so dev/other-install env vars never leak in
foreach ($varName in @(
    "LARP_GAME_DIR",
    "LARP_DATA_DIR",
    "LARP_CONTROLS_INI",
    "LARP_CACHE_DIR",
    "LARP_SHADER_REPLACE",
    "LARP_RESOLUTION",
    "LARP_DISPLAY_MODE",
    "LARP_FRAME_RATE",
    "LARP_FRAME_GENERATION",
    "LARP_UPSCALER",
    "LARP_UPSCALER_SCALE",
    "LARP_RAY_TRACING",
    "LARP_TEXTURE_DETAIL",
    "LARP_REFLEX",
    "LARP_GRAPHICS",
    "LARP_MAX_SETTINGS",
    "LARP_AUTO_PRECOMPILE",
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
    "LARP_NO_MODS",
    "LARP_MODS_DIR",
    "LARP_PRECOMPILE_PROGRESS",
    "LARP_BENCH",
    "LARP_TRAINER",
    "LARP_HOST_NAME",
    "VIPER_HOME",
    "VIPER_CORE",
    "VIPER_MODS_DIR",
    "VIPER_OFF",
    "VIPER_OFFLINE",
    "VIPER_FROM_LAUNCHER",
    "VIPER_HOLD",
    "VIPER_ALLOW_PRIVATE_IMAGE",
    "LARP_LOG",
    "LARP_CARD_TIMES",
    "LARP_HITCH_MS",
    "LARP_SLOW_CALL_MS",
    "LARP_MID_HITCH_MS",
    "LARP_MEM_MAP",
    "LARP_FRAME_TIMES_FILE",
    "LARP_D3D12_DRED",
    "LARP_D3D12_DEBUG",
    "LARP_D3D12_GBV",
    "LARP_SYNC_LOG",
    "LARP_CRASH_DUMP",
    "LARP_PHASE_LOG",
    "LARP_LITE_DIAG",
    "LARP_GPU_TIMING",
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
    "LARP_SETTINGS_PATH",
    "LARP_RT_MINIMIZE_MEMORY",
    "LARP_LOW_VRAM",
    "LARP_STREAM_HARD_CAP",
    "LARP_THIN_FAR",
    "LARP_DLSS_PRESET",
    "LARP_OVERLAY_THEME",
    "LARP_PERF_OVERLAY",
    "LARP_EXPERIMENTAL_VIRTUAL_HUD",
    "LARP_HUD_PLACEMENT",
    "LARP_HUD_SCALE",
    "LARP_LEGACY_BARY",
    "LARP_SKIP_SHADOW_MESH",
    "LARP_LEGACY_SKIP_GRASS",
    "LARP_NAN_SCRUB",
    "LARP_FRAME_CAP",
    "LARP_RR_RAW",
    "LARP_AUDIO_BUFFER_MS",
    "LARP_AUDIO_MMCSS"
)) {
    [Environment]::SetEnvironmentVariable($varName, $null, "Process")
}

# Snapshot caller's non-empty process env vars (after clearing isolated preset/path vars above)
# so explicit shell env vars stay above bin\engine-switches.txt, while engine-switches.txt wins
# over all launcher/preset defaults (`L6-extrasousacy f7bb8603`, `64adc719`).
$explicitProcessEnv = Get-ExplicitProcessEnvNames

# Core portable runtime paths (shared seamlessly between bin\larp.exe and bin\larp-diag.exe)
$env:LARP_GAME_DIR = $cleanGameDir
$env:LARP_DATA_DIR = $dataDir
if (-not [string]::IsNullOrWhiteSpace($cleanControlsIni)) {
    # Always pin LARP_CONTROLS_INI for non-default profiles so they never inherit root\controls.ini
    $env:LARP_CONTROLS_INI = $cleanControlsIni
}
$env:LARP_CACHE_DIR = $cacheDir
$env:LARP_SHADER_REPLACE = Join-Path $binDir "shader-replace"
$env:LARP_MODS_DIR = $modsDir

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

$fsrDir = Split-Path -Parent (Resolve-CompanionPath "fsr\amd_fidelityfx_loader_dx12.dll")
if (Test-Path -LiteralPath (Join-Path $fsrDir "amd_fidelityfx_loader_dx12.dll") -PathType Leaf) {
    $env:LARP_FSR_PATH = $fsrDir
}
$dlssDir = Split-Path -Parent (Resolve-CompanionPath "dlss\nvngx_dlss.dll")
if (Test-Path -LiteralPath (Join-Path $dlssDir "nvngx_dlss.dll") -PathType Leaf) {
    $env:LARP_DLSS_PATH = $dlssDir
}
$xessDir = Split-Path -Parent (Resolve-CompanionPath "xess\libxess.dll")
if (Test-Path -LiteralPath (Join-Path $xessDir "libxess.dll") -PathType Leaf) {
    $env:LARP_XESS_PATH = $xessDir
}
$dittoDir = Split-Path -Parent (Resolve-CompanionPath "dittosr\amd_fidelityfx_dx12.dll")
if (Test-Path -LiteralPath (Join-Path $dittoDir "amd_fidelityfx_dx12.dll") -PathType Leaf) {
    $env:LARP_DITTOSR_PATH = $dittoDir
}
$streamlineDir = Split-Path -Parent (Resolve-CompanionPath "streamline\sl.interposer.dll")
if (Test-Path -LiteralPath (Join-Path $streamlineDir "sl.interposer.dll") -PathType Leaf) {
    $env:LARP_STREAMLINE_DIR = $streamlineDir
}
$dxcPath = Resolve-CompanionPath "dxcompiler.dll"
if (Test-Path -LiteralPath $dxcPath -PathType Leaf) {
    $env:LARP_DXC_DLL = $dxcPath
}
$sdlPath = Resolve-CompanionPath "SDL3.dll"
if (Test-Path -LiteralPath $sdlPath -PathType Leaf) {
    $env:LARP_SDL_PATH = $sdlPath
}
# Normalize -DiagProfile: accepts "none", "all", or any combination of stutter,gpucrash,hang (+ or , separated)
$diagStutter = $false
$diagGpuCrash = $false
$diagHang = $false
$rawDiagProf = if ($DiagProfile) { $DiagProfile.Trim().ToLowerInvariant() } else { "none" }
if ($rawDiagProf -and $rawDiagProf -ne "none") {
    foreach ($tok in ($rawDiagProf -split '[,+\s]+')) {
        switch ($tok) {
            ""         {}
            "none"     {}
            "all"      { $diagStutter = $true; $diagGpuCrash = $true; $diagHang = $true }
            "stutter"  { $diagStutter = $true }
            "gpucrash" { $diagGpuCrash = $true }
            "hang"     { $diagHang = $true }
            default    { Write-Host "[WARN] Ignoring unknown DiagProfile token '$tok' (expected: none, all, stutter, gpucrash, hang)." -ForegroundColor Yellow }
        }
    }
}
$diagActiveTokens = New-Object System.Collections.Generic.List[string]
if ($diagStutter)  { $diagActiveTokens.Add("stutter") }
if ($diagGpuCrash) { $diagActiveTokens.Add("gpucrash") }
if ($diagHang)     { $diagActiveTokens.Add("hang") }
$normDiagProfile = if ($diagActiveTokens.Count -eq 3) { "all" } elseif ($diagActiveTokens.Count -gt 0) { $diagActiveTokens -join "+" } else { "none" }
$safeDiagSlug = if ($diagActiveTokens.Count -eq 3) { "all" } elseif ($diagActiveTokens.Count -gt 0) { $diagActiveTokens -join "-" } else { "none" }

$isLiteDiag = (-not $isDiag) -and ($diagActiveTokens.Count -gt 0)
if ($Preset -ne "ingame" -or $isDiag -or $diagStutter) {
    $env:LARP_PERF_OVERLAY = if ($PerfOverlay -ne 0 -or $isDiag -or $diagStutter) { "1" } else { "0" }
}

function Test-D3D12DebugLayerAvailable([string]$SystemRoot = $env:SystemRoot) {
    if ([string]::IsNullOrWhiteSpace($SystemRoot)) { return $false }
    $sdkLayers = Join-Path $SystemRoot "System32\d3d12sdklayers.dll"
    return (Test-Path -LiteralPath $sdkLayers -PathType Leaf)
}

if ($isDiag) {
    $env:LARP_LOG = "info,larp=debug,larp_hle::modules::audio=info,larp_hle::modules::apu=info"
    $env:LARP_CARD_TIMES = "1"
    $env:LARP_HITCH_MS = "40"
    $env:LARP_MEM_MAP = "0"
} elseif ($isLiteDiag) {
    $env:LARP_LITE_DIAG = "1"
    if ($diagStutter) {
        $env:LARP_HITCH_MS = "40"
        $env:LARP_CARD_TIMES = if ($DiagCardTimesAll) { "all" } else { "1" }
    }
    if ($diagHang) {
        $env:LARP_HITCH_MS = "40"
        $env:LARP_SYNC_LOG = "1"
        $env:LARP_D3D12_DRED = "auto"
    }
    if ($diagGpuCrash) {
        # Full DRED breadcrumbs supersede page-fault-only ("auto") when both are enabled
        $env:LARP_D3D12_DRED = "1"
        $env:LARP_SYNC_LOG = "1"
        $env:LARP_CRASH_DUMP = "small"
        if ($DiagHeavyD3d12Debug) {
            if (Test-D3D12DebugLayerAvailable) {
                $env:LARP_D3D12_DEBUG = "1"
            } else {
                $startupWarnings.Add("Skipped LARP_D3D12_DEBUG=1: Windows Graphics Tools (System32\d3d12sdklayers.dll) is not installed.")
            }
        }
    }
}

$pipelineSummary = "Pre-compile at boot (Recommended)"
if ($PipelineMode -eq "fast") {
    $pipelineSummary = "Fast Mode - skips auto-precompile on launch (stutters while compiling in-game)"
}

$consoleArg = ""
$presetTitle = ""
$presetSummary = ""
# Preset settings written to settings.ini [picture]/[untested] so F10 stays unlocked (`12-funk-larp 684472ad`)
$presetPictureIni = @{}
$presetUntestedIni = @{}

switch ($Preset) {
    "vram4gb" {
        # Live-profiled 3-4 GB VRAM / GTX 970M Ultra-Low 30 FPS preset (real 3 GB GPU: 14.70 Avg / 17.73 Med FPS, 3,000 MiB PeakVRAM, 0 OOM).
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "960x540"
        $env:LARP_UPSCALER_SCALE = "0.333"
        $env:LARP_FRAME_RATE = "30"
        $env:LARP_FRAME_CAP = "30"
        $env:LARP_RAY_TRACING = "off"
        $env:LARP_RT_MINIMIZE_MEMORY = "1"
        $env:LARP_LOW_VRAM = "1"
        $env:LARP_TEXTURE_DETAIL = "3"
        $env:LARP_KEPT_MIPS_MB = "64"
        $env:LARP_STREAM_HARD_CAP = "1"
        $env:LARP_THIN_FAR = "1"
        $env:LARP_SKIP_SHADOW_MESH = "mid"
        $env:LARP_LEGACY_SKIP_GRASS = "1"
        $presetPictureIni["upscaler"] = "fsr"
        $presetPictureIni["upscaler_mode"] = "ultra performance"
        $presetPictureIni["frame_generation"] = "off"
        $presetPictureIni["reflection_resolution"] = "half"
        $presetPictureIni["distant_rt_shadows"] = "off"
        $presetPictureIni["texture_detail"] = "3 levels down"
        $presetPictureIni["texture_cache"] = "64mb"
        $presetPictureIni["draw_scale"] = "20%"
        $presetPictureIni["crowd_density"] = "0%"
        $presetPictureIni["traffic_density"] = "0%"
        $presetPictureIni["heat_haze"] = "off"
        $presetPictureIni["motion_blur"] = "off"
        $vram4Untested = @{
            ped_max_texture_quality                   = "low"
            ped_prop_max_texture_quality              = "low"
            vehicle_max_texture_quality               = "low"
            weapon_max_texture_quality                = "low"
            terrain_virtual_texture_quality           = "low"
            texture_quality                           = "low"
            texture_streaming_quality                 = "low"
            max_tex_upgrades_per_frame                = "2"
            directional_shadow_quality                = "low"
            local_shadow_quality                      = "low"
            shadow_grass_shadows                      = "low"
            shadow_long_shadows                       = "off"
            shadow_particle_shadows                   = "off"
            shadow_alpha_shadow_quality               = "low"
            shadow_alpha_tinted_shadows               = "off"
            shadow_soft_shadows                       = "low"
            directional_screen_space_shadow_quality   = "0"
            world_height_shadow_quality               = "0"
            tree_quality                              = "low"
            tree_tessellation_enabled                 = "off"
            imposter_quality                          = "low"
            tessellation                              = "low"
            water_tessellation_quality                = "low"
            vehicle_hd_count                          = "0"
            vehicle_lod_bias                          = "1"
            grass_lod                                 = "0.25"
            lod_scale                                 = "0.25"
            small_cull_threshold                      = "4"
            ambient_lighting_quality                  = "low"
            global_illumination_quality               = "low"
            lighting_quality                          = "low"
            reflection_quality                        = "low"
            mirror_quality                            = "low"
            volumetrics_quality                       = "low"
            volumetrics_lighting_quality              = "low"
            volumetrics_raymarch_quality              = "low"
            volumetrics_raymarch_resolution_unclamped = "off"
            water_quality                             = "low"
            water_lighting_quality                    = "low"
            water_simulation_quality                  = "low"
            water_surface_wave_sim_quality            = "low"
            water_reflection_res_x                    = "256"
            water_reflection_res_y                    = "128"
            water_reflection_ssr                      = "off"
            particle_quality                          = "low"
            particle_lighting_quality                 = "low"
            subsurface_scatter_quality                = "low"
            alpha_transmission                        = "low"
            decal_quality                             = "low"
            deepsurface_quality                       = "low"
            damage_models_enabled                     = "off"
            fur_display_quality                       = "low"
            hair_display_quality                      = "low"
            hair_simulation_quality                   = "low"
            hair_gpu_memory_budget                    = "low"
            pom_quality                               = "low"
            ssro_sample_count                         = "1"
            decoration_resolution_shift               = "3"
            lens_flares_screen_res_div_exponent       = "4"
            timecycle_quality                         = "low"
            map_msaa                                  = "off"
            tex_lod_scale_global                      = "0.25"
            tex_lod_scale_buildings                   = "0.25"
            tex_lod_scale_objects                     = "0.25"
            tex_lod_scale_hd                          = "0.25"
            tex_lod_scale_lod                         = "0.5"
        }
        foreach ($vk in $vram4Untested.Keys) { $presetUntestedIni[$vk] = $vram4Untested[$vk] }
        $presetTitle = "3-4 GB VRAM / GTX 970M (30 FPS Ultra-Low)"
        $presetSummary = "--console series-s | 960x540 FSR Ultra-Perf (0.333x) | RT=off + MinMem + LowVRAM + HardCap | Tex -3 / 64mb | 30 FPS"
    }
    "maxfps" {
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1280x720"
        $env:LARP_FRAME_RATE = "144"
        $presetPictureIni["upscaler_mode"] = "ultra performance"
        $presetPictureIni["reflection_resolution"] = "half"
        $presetUntestedIni["rt_directional_shadows"] = "medium"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Max FPS (Benchmark / Series S / 720p Ultra-Performance)"
        $presetSummary = "--console series-s | 1280x720 | upscaler_mode=ultra performance (F10 unlocked) | half-res refl | 144 FPS cap | Reflex=off"
    }
    "performance" {
        # Aligned with Vodka 'performance' scale & density tier (self-contained Series S, FG off)
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1920x1080"
        $env:LARP_FRAME_RATE = "144"
        $presetPictureIni["upscaler_mode"] = "balanced"
        $presetPictureIni["texture_detail"] = "full"
        $presetPictureIni["draw_scale"] = "70%"
        $presetPictureIni["crowd_density"] = "50%"
        $presetPictureIni["traffic_density"] = "50%"
        $presetPictureIni["reflection_resolution"] = "half"
        $presetUntestedIni["rt_directional_shadows"] = "medium"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Performance (Series S / 1080p Balanced / 70% Draw / 50% Density)"
        $presetSummary = "--console series-s | 1920x1080 | upscaler_mode=balanced (0.58x, F10 unlocked) | full tex | draw=70% crowd/traffic=50% | half-res refl | 144 FPS cap"
    }
    "balanced" {
        # Aligned with Vodka 'balanced' scale & density tier (self-contained Series X, full refl, FG off)
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "2560x1440"
        $presetPictureIni["upscaler_mode"] = "quality"
        $presetPictureIni["texture_detail"] = "full"
        $presetPictureIni["draw_scale"] = "80%"
        $presetPictureIni["crowd_density"] = "75%"
        $presetPictureIni["traffic_density"] = "75%"
        $presetPictureIni["reflection_resolution"] = "full"
        $presetUntestedIni["rt_directional_shadows"] = "medium"
        $env:LARP_FRAME_RATE = "60"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Balanced (Series X / 1440p Quality / 80% Draw / 75% Density / 60 FPS)"
        $presetSummary = "--console series-x | 2560x1440 | upscaler_mode=quality (0.667x, F10 unlocked) | draw=80% crowd/traffic=75% | full-res refl | 60 FPS cap"
    }
    "seriess" {
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1920x1080"
        $presetPictureIni["reflection_resolution"] = "full"
        $presetUntestedIni["rt_directional_shadows"] = "medium"
        $presetTitle = "Standard Series S"
        $presetSummary = "--console series-s | 1920x1080 | Standard Series S console defaults (lighter RT/GI/shadows) | full-res refl | Auto DLSS / FSR"
    }
    "seriesx" {
        $consoleArg = "series-x"
        $presetPictureIni["reflection_resolution"] = "full"
        $presetUntestedIni["rt_directional_shadows"] = "medium"
        $presetTitle = "Standard Series X"
        $presetSummary = "--console series-x | Standard Series X console defaults | full-res refl | Auto DLSS / FSR"
    }
    "portwatch" {
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "3840x2160"
        $env:LARP_UPSCALER = "dlss"
        $env:LARP_UPSCALER_SCALE = "0.6667"
        $env:LARP_DISPLAY_MODE = "borderless"
        $env:LARP_FRAME_GENERATION = "off"
        $env:LARP_PERF_OVERLAY = "1"
        $env:LARP_LOG = "info"
        $DisableMods = $true
        $presetPictureIni["upscaler"] = "dlss"
        $presetPictureIni["upscaler_mode"] = "quality"
        $presetPictureIni["frame_generation"] = "off"
        $ExtraArgs = if ($ExtraArgs) { @($ExtraArgs) + @("--", "-skipToIIS") } else { @("--", "-skipToIIS") }
        $presetTitle = "PortWatch Test (4K DLSS Qual / Borderless / No Mods)"
        $presetSummary = "--console series-x -- -skipToIIS | 3840x2160 DLSS 0.667x (Quality) | Borderless | FG=off | Overlay=1 | No Mods | Log=info"
    }
    "ultra" {
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "3840x2160"
        $presetPictureIni["upscaler_mode"] = "quality"
        $presetPictureIni["reflection_resolution"] = "full"
        $presetPictureIni["distant_rt_shadows"] = "on"
        $env:LARP_RAY_TRACING = "full"
        $env:LARP_TEXTURE_DETAIL = "full"
        $env:LARP_GRAPHICS = "ultra"
        $env:LARP_FRAME_RATE = "144"
        $env:LARP_REFLEX = "off"
        $presetTitle = "LARP Ultra (1440p Upscaled to 4K / Full RT / Simple Ultra Mode)"
        $presetSummary = "--console series-x | 3840x2160 output (upscaler_mode=quality, F10 unlocked) | RT=full | full-res refl | Graphics=ultra | 144 FPS cap"
    }
    "maxsettings" {
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "3840x2160"
        $presetPictureIni["upscaler_mode"] = "native"
        $presetPictureIni["reflection_resolution"] = "full"
        $presetPictureIni["distant_rt_shadows"] = "on"
        $presetPictureIni["texture_cache"] = "no cap"
        $presetPictureIni["draw_scale"] = "150%"
        $presetPictureIni["crowd_density"] = "150%"
        $presetPictureIni["traffic_density"] = "150%"
        $presetPictureIni["scaling_mode"] = "1/1"
        $env:LARP_RAY_TRACING = "full"
        $env:LARP_TEXTURE_DETAIL = "full"
        $env:LARP_MAX_SETTINGS = "1"
        $env:LARP_FRAME_RATE = "uncapped"
        $env:LARP_REFLEX = "off"
        $pcmrMaxUntested = @{
            directional_shadow_quality                = "low"
            local_shadow_quality                      = "low"
            shadow_alpha_shadow_quality               = "high"
            terrain_virtual_texture_quality           = "high"
            bvh_quality                               = "ultra+"
            ambient_lighting_quality                  = "ultra"
            global_illumination_quality               = "ultra"
            hair_display_quality                      = "ultra"
            lighting_quality                          = "ultra"
            mirror_quality                            = "ultra"
            particle_quality                          = "ultra"
            particle_lighting_quality                 = "ultra"
            reflection_quality                        = "ultra"
            subsurface_scatter_quality                = "ultra"
            tessellation                              = "ultra"
            texture_quality                           = "ultra"
            volumetrics_quality                       = "ultra"
            volumetrics_raymarch_quality              = "ultra"
            water_quality                             = "ultra"
            alpha_transmission                        = "ultra"
            decal_quality                             = "ultra"
            deepsurface_quality                       = "ultra"
            fur_display_quality                       = "ultra"
            hair_gpu_memory_budget                    = "ultra"
            hair_simulation_quality                   = "ultra"
            texture_streaming_quality                 = "ultra"
            ped_max_texture_quality                   = "ultra"
            ped_prop_max_texture_quality              = "ultra"
            pom_quality                               = "ultra"
            rt_directional_shadows                    = "ultra"
            rt_local_shadows                          = "ultra"
            shadow_grass_shadows                      = "ultra"
            shadow_soft_shadows                       = "ultra"
            tree_quality                              = "ultra"
            imposter_quality                          = "ultra"
            vehicle_max_texture_quality               = "ultra"
            volumetrics_lighting_quality              = "ultra"
            water_lighting_quality                    = "ultra"
            water_simulation_quality                  = "ultra"
            water_surface_wave_sim_quality            = "ultra"
            water_tessellation_quality                = "ultra"
            weapon_max_texture_quality                = "ultra"
            timecycle_quality                         = "ultra"
            ai_behavior_quality                       = "ultra"
            ai_components_quality                     = "ultra"
            ai_motion_quality                         = "ultra"
            ai_timeslicing_quality                    = "ultra"
            physics_quality                           = "ultra"
            graphics_quality_preset                   = "3"
            desired_fps                               = "144"
            directional_screen_space_shadow_quality   = "1"
            world_height_shadow_quality               = "1"
            async_compute_enabled                     = "on"
            damage_models_enabled                     = "on"
            rt_lod_light_shadows                      = "on"
            rt_dynamic_shadows                        = "on"
            shadow_alpha_tinted_shadows               = "on"
            shadow_long_shadows                       = "on"
            shadow_particle_shadows                   = "on"
            transfer_queues_enabled                   = "on"
            tree_tessellation_enabled                 = "on"
            volumetrics_raymarch_resolution_unclamped = "on"
            water_reflection_ssr                      = "on"
            map_msaa                                  = "on"
            vrs_enabled                               = "off"
            decoration_resolution_shift               = "0"
            lens_flares_screen_res_div_exponent       = "0"
            small_cull_threshold                      = "0"
            vehicle_lod_bias                          = "-1"
            grass_lod                                 = "4"
            lod_scale                                 = "4"
            max_tex_upgrades_per_frame                = "40"
            ssro_sample_count                         = "8"
            vehicle_hd_count                          = "8"
            water_reflection_res_x                    = "2048"
            water_reflection_res_y                    = "1024"
        }
        foreach ($mk in $pcmrMaxUntested.Keys) { $presetUntestedIni[$mk] = $pcmrMaxUntested[$mk] }
        $presetTitle = "PCMR Max Settings (4K Native / Everything Maxed)"
        $presetSummary = "--console series-x | 3840x2160 native (F10 unlocked) | RT=full | BVH=ultra+ | 150% densities | no-cap cache | MaxSettings=1 | uncapped FPS"
    }
    "ps5pro" {
        # PS5 Pro 50-option graphics profile (`47-clancy-larp 0e20e3c`): Series X, 60 FPS, Quality upscaler, FG off
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = if ($LowVramGpu) { "2560x1440" } else { "3840x2160" }
        $env:LARP_FRAME_RATE = "60"
        $presetPictureIni["upscaler_mode"] = "quality"
        $presetPictureIni["frame_generation"] = "off"
        $presetPictureIni["motion_blur"] = "off"
        $presetPictureIni["texture_detail"] = if ($LowVramGpu) { "1 level down" } else { "full" }
        $presetPictureIni["reflection_resolution"] = "full"
        $presetPictureIni["full_size_reflections"] = "on"
        $ps5ProUntested = @{
            bvh_quality                                = "ultra"
            rt_directional_shadows                     = "medium"
            rt_lod_light_shadows                       = "on"
            rt_dynamic_shadows                         = "on"
            global_illumination_quality                = "high"
            reflection_quality                         = "ultra"
            mirror_quality                             = "high"
            directional_shadow_quality                 = "medium"
            local_shadow_quality                       = "low"
            shadow_soft_shadows                        = "low"
            directional_screen_space_shadow_quality    = "1"
            desired_fps                                = "60"
            graphics_quality_preset                    = "3"
            lighting_quality                           = "high"
            particle_quality                           = "high"
            subsurface_scatter_quality                 = "high"
            tessellation                               = "high"
            texture_quality                            = "high"
            volumetrics_quality                        = "high"
            water_quality                              = "high"
            async_compute_enabled                      = "on"
            damage_models_enabled                      = "on"
            decal_quality                              = "high"
            decoration_resolution_shift                = "0"
            deepsurface_quality                        = "high"
            fur_display_quality                        = "high"
            hair_gpu_memory_budget                     = "high"
            hair_simulation_quality                    = "high"
            texture_streaming_quality                  = "high"
            ped_max_texture_quality                    = "ultra"
            ped_prop_max_texture_quality               = "ultra"
            pom_quality                                = "high"
            shadow_alpha_shadow_quality                = "high"
            shadow_alpha_tinted_shadows                = "on"
            shadow_grass_shadows                       = "high"
            shadow_long_shadows                        = "on"
            shadow_particle_shadows                    = "on"
            tree_tessellation_enabled                  = "on"
            vehicle_max_texture_quality                = "ultra"
            vehicle_hd_count                           = "2"
            volumetrics_lighting_quality               = "medium"
            volumetrics_raymarch_resolution_unclamped  = "on"  # Startup-only setting (When::Start); written pre-launch before boot
            water_lighting_quality                     = "high"
            water_simulation_quality                   = "high"
            water_surface_wave_sim_quality             = "high"
            weapon_max_texture_quality                 = "high"
            map_msaa                                   = "on"
            vrs_enabled                                = "off"
            timecycle_quality                          = "medium"
        }
        foreach ($pk in $ps5ProUntested.Keys) { $presetUntestedIni[$pk] = $ps5ProUntested[$pk] }
        $presetTitle = "PS5 Pro Look (50-Option Profile / 60 FPS / Quality)"
        $presetSummary = "--console series-x | PS5 Pro 50-option settings.ini profile | upscaler_mode=quality (F10 unlocked) | 60 FPS | FG=off"
    }
    "uma" {
        # UMA Auto Mode (`38-neon-tequila 1fcbf04`): shared-memory APUs / handhelds / iGPUs
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1280x720"
        $env:LARP_FRAME_RATE = "60"
        $env:LARP_RAY_TRACING = "reduced"
        $env:LARP_TEXTURE_DETAIL = "1"
        $env:LARP_RT_MINIMIZE_MEMORY = "1"
        $env:LARP_REFLEX = "off"
        $presetPictureIni["upscaler_mode"] = "performance"
        $presetPictureIni["reflection_resolution"] = "half"
        $presetUntestedIni["volumetrics_lighting_quality"] = "medium"
        $presetUntestedIni["volumetrics_raymarch_quality"] = "low"
        $presetUntestedIni["ambient_lighting_quality"] = "low"
        $presetUntestedIni["particle_lighting_quality"] = "low"
        $presetUntestedIni["water_reflection_res_x"] = "512"
        $presetUntestedIni["water_reflection_res_y"] = "256"
        $presetTitle = "UMA Auto Mode (APU / Handheld / Shared-RAM iGPU)"
        $presetSummary = "--console series-s | 1280x720 | upscaler_mode=performance (F10 unlocked) | RT=reduced + MinMem | Tex=-1 | 60 FPS"
    }
    "gtx1080" {
        # Live-profiled GTX 1080 / Legacy 1080p 30 FPS Ultra-Low preset.
        # Real 8 GB GTX 1080 explosion bench: 30.15 Avg FPS at 0.333x Ultra-Perf (0.42x was 25.47 Avg / 28.84 Med on explosion+highway, ~5,713 MiB PeakVRAM baseline).
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1920x1080"
        $env:LARP_UPSCALER_SCALE = "0.333"
        $env:LARP_FRAME_RATE = "30"
        $env:LARP_FRAME_CAP = "30"
        $env:LARP_RAY_TRACING = "off"
        $env:LARP_TEXTURE_DETAIL = "1"
        $env:LARP_KEPT_MIPS_MB = "512"
        $env:LARP_SKIP_SHADOW_MESH = "mid"
        $env:LARP_LEGACY_SKIP_GRASS = "1"
        $env:LARP_THIN_FAR = "1"
        $presetPictureIni["upscaler"] = "fsr"
        $presetPictureIni["upscaler_mode"] = "ultra performance"
        $presetPictureIni["upscaler_sharpening"] = "0.3"
        $presetPictureIni["sync_interval"] = "1"
        $presetPictureIni["reflex"] = "on"
        $presetPictureIni["distant_rt_shadows"] = "off"
        $presetPictureIni["reflection_resolution"] = "half"
        $presetPictureIni["full_size_reflections"] = "off"
        $presetPictureIni["texture_detail"] = "1 level down"
        $presetPictureIni["texture_cache"] = "512mb"
        $presetPictureIni["draw_scale"] = "20%"
        $presetPictureIni["crowd_density"] = "25%"
        $presetPictureIni["traffic_density"] = "25%"
        $presetPictureIni["heat_haze"] = "off"
        $presetPictureIni["motion_blur"] = "off"
        $gtx1080Untested = @{
            ped_max_texture_quality                   = "medium"
            ped_prop_max_texture_quality              = "medium"
            vehicle_max_texture_quality               = "medium"
            weapon_max_texture_quality                = "medium"
            terrain_virtual_texture_quality           = "low"
            directional_shadow_quality                = "low"
            local_shadow_quality                      = "low"
            shadow_grass_shadows                      = "low"
            shadow_long_shadows                       = "off"
            shadow_particle_shadows                   = "off"
            shadow_alpha_shadow_quality               = "low"
            shadow_alpha_tinted_shadows               = "off"
            shadow_soft_shadows                       = "low"
            directional_screen_space_shadow_quality   = "0"
            world_height_shadow_quality               = "0"
            tree_quality                              = "low"
            tree_tessellation_enabled                 = "off"
            imposter_quality                          = "low"
            tessellation                              = "low"
            water_tessellation_quality                = "low"
            vehicle_hd_count                          = "0"
            vehicle_lod_bias                          = "1"
            grass_lod                                 = "0.25"
            lod_scale                                 = "0.25"
            small_cull_threshold                      = "4"
            ambient_lighting_quality                  = "low"
            global_illumination_quality               = "low"
            lighting_quality                          = "low"
            reflection_quality                        = "low"
            mirror_quality                            = "low"
            volumetrics_quality                       = "low"
            volumetrics_lighting_quality              = "low"
            volumetrics_raymarch_quality              = "low"
            volumetrics_raymarch_resolution_unclamped = "off"
            water_quality                             = "low"
            water_lighting_quality                    = "low"
            water_simulation_quality                  = "low"
            water_surface_wave_sim_quality            = "low"
            water_reflection_res_x                    = "256"
            water_reflection_res_y                    = "128"
            water_reflection_ssr                      = "off"
            particle_quality                          = "low"
            particle_lighting_quality                 = "low"
            subsurface_scatter_quality                = "low"
            alpha_transmission                        = "low"
            decal_quality                             = "low"
            deepsurface_quality                       = "low"
            damage_models_enabled                     = "off"
            fur_display_quality                       = "low"
            hair_display_quality                      = "low"
            hair_simulation_quality                   = "low"
            hair_gpu_memory_budget                    = "low"
            pom_quality                               = "low"
            ssro_sample_count                         = "1"
            decoration_resolution_shift               = "3"
            lens_flares_screen_res_div_exponent       = "4"
            timecycle_quality                         = "low"
            map_msaa                                  = "off"
        }
        foreach ($gk in $gtx1080Untested.Keys) { $presetUntestedIni[$gk] = $gtx1080Untested[$gk] }
        $presetTitle = "GTX 1080 / Legacy 1080p (30 FPS)"
        $presetSummary = "--console series-s | 1920x1080 FSR 0.333x (Ultra-Perf) | Tex -1 / 512mb | Low Geo/Shdw/Grass | 30 FPS cap"
    }
    "ingame" {
        $consoleArg = ""
        $presetTitle = "Use In-Game Menu Selections (Unlocked F10)"
        $presetSummary = "Unlocked F10 menu | No --console or graphics env locks | All F10 choices persist across reboots"
    }
}

# Optional Advanced / Tuning overrides from launcher GUI
$tuningNotes = New-Object System.Collections.Generic.List[string]
$mfgUnlockerDisabledByOverride = $false
if ($Preset -ne "ingame") {
    if (-not [string]::IsNullOrWhiteSpace($Resolution) -and $Resolution.Trim().ToLowerInvariant() -ne "default") {
        $env:LARP_RESOLUTION = $Resolution.Trim()
        $tuningNotes.Add("Res=" + $env:LARP_RESOLUTION)
    }
    if (-not [string]::IsNullOrWhiteSpace($KeptMipsMb) -and $KeptMipsMb.Trim().ToLowerInvariant() -ne "auto") {
        $env:LARP_KEPT_MIPS_MB = $KeptMipsMb.Trim()
        $tuningNotes.Add("KeptMips=" + $env:LARP_KEPT_MIPS_MB + "MB")
    }
    if ($DrawScale -ne 100 -and $DrawScale -ge 20 -and $DrawScale -le 200) {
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
        # Compact <=8 GB AMD GPU safe profile (`08-victory-xmem` / `17-revive`: Anti-Lag 2 stays OFF; scale via settings.ini so F10 stays unlocked).
        $env:LARP_RESOLUTION = "1920x1080"
        $presetPictureIni["upscaler_mode"] = "performance"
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
    foreach ($w8ePair in @(
        @{ Key = "ambient_lighting_quality";     Val = $AmbientLightingQuality;     Lbl = "AmbientLight" },
        @{ Key = "particle_lighting_quality";    Val = $ParticleLightingQuality;    Lbl = "ParticleLight" },
        @{ Key = "volumetrics_raymarch_quality"; Val = $VolumetricsRaymarchQuality; Lbl = "VolRaymarch" }
    )) {
        if (-not [string]::IsNullOrWhiteSpace($w8ePair.Val)) {
            $cleanW8 = $w8ePair.Val.Trim().ToLowerInvariant()
            if ($cleanW8 -in @("low", "medium", "high", "ultra")) {
                $presetUntestedIni[$w8ePair.Key] = $cleanW8
                $tuningNotes.Add("$($w8ePair.Lbl)=$cleanW8")
            }
        }
    }
    # Optional sparse preset override JSON (from Custom Presets or modified Standard drafts in Workbench V2)
    $ovSources = New-Object System.Collections.Generic.List[object]
    if (-not [string]::IsNullOrWhiteSpace($PresetOverridesFile) -and (Test-Path -LiteralPath $PresetOverridesFile -PathType Leaf)) {
        try {
            $ovJson = ([System.IO.File]::ReadAllText($PresetOverridesFile)) | ConvertFrom-Json -ErrorAction Stop
            $ovPairsFile = @{}
            if ($ovJson -and $ovJson.PSObject -and $ovJson.PSObject.Properties) {
                foreach ($op in $ovJson.PSObject.Properties) {
                    $ok = ([string]$op.Name).Trim().ToLowerInvariant()
                    $ov = ([string]$op.Value).Trim()
                    if ($ok -and $ov -and $ov -match '^[A-Za-z0-9._%+\- ]{1,48}$') { $ovPairsFile[$ok] = $ov }
                }
            }
            if ($ovPairsFile.Count -gt 0) { $ovSources.Add($ovPairsFile) }
        } catch {}
    }
    # Re-apply any pending F10 edits recorded on this exact preset during prior headless/shortcut launches
    if (-not $NoLaunch -and [string]::IsNullOrWhiteSpace($CustomPresetId) -and (Get-Command Get-PendingF10ScopeChanges -ErrorAction SilentlyContinue)) {
        $pendCh = Get-PendingF10ScopeChanges -DataDir $dataDir -PresetId $Preset -CustomPresetId ""
        if ($pendCh -and $pendCh.Count -gt 0) {
            $ovPairsPend = @{}
            foreach ($pk in $pendCh.Keys) { $ovPairsPend[[string]$pk] = [string]$pendCh[$pk] }
            $ovSources.Add($ovPairsPend)
            $tuningNotes.Add("PendingF10=$($ovPairsPend.Count)")
        }
    }
    if ($ovSources.Count -gt 0) {
        try {
            $ovPairs = @{}
            foreach ($srcMap in $ovSources) {
                foreach ($ok in $srcMap.Keys) { $ovPairs[$ok] = $srcMap[$ok] }
            }
            $picAllow = @(
                "resolution","monitor","language","hdr","hdr_tonemap",
                "hdr_peak_brightness","hdr_black_level","hdr_brightness",
                "hdr_paper_white","hdr_max_nits","hdr_full_frame_nits","hdr_min_nits",
                "hdr_peak_nits","hdr_game_nits","hdr_black_floor",
                "hdr_highlights","hdr_shadows","hdr_contrast","hdr_saturation","hdr_vignette",
                "exposure","gamma",
                "upscaler","fsr_version","upscaler_mode","upscaler_sharpening",
                "scaling_mode","taa","sync_interval",
                "frame_rate","frame_cap","frame_pacing",
                "frame_generation","frame_generator","dlss_mfg_unlock","reflex","anti_lag2",
                "graphics","ray_tracing","reflection_resolution","full_size_reflections","distant_rt_shadows",
                "fsr4_int8","ray_reconstruction","wronggpu_sr","nvapi_cvv",
                "texture_detail","texture_cache","heat_haze",
                "first_person","motion_blur","motion_blur_limit","motion_blur_scale",
                "fov_third_on_foot","fov_third_vehicle","fov_first_on_foot","fov_first_vehicle",
                "draw_scale","crowd_density","traffic_density",
                "hud_placement","hud_scale","key_icons","exit_game","ds_trigger_strength"
            )
            $untAllow = @(
                "directional_shadow_quality","global_illumination_quality","reflection_quality","volumetrics_quality",
                "ambient_lighting_quality","particle_lighting_quality","volumetrics_lighting_quality",
                "volumetrics_raymarch_quality","volumetrics_raymarch_resolution_unclamped",
                "rt_local_shadows","rt_directional_shadows","rt_lod_light_shadows","rt_dynamic_shadows",
                "bvh_quality","raw_reflections","mirror_quality",
                "local_shadow_quality","shadow_soft_shadows","shadow_long_shadows",
                "shadow_grass_shadows","shadow_particle_shadows","shadow_alpha_shadow_quality","shadow_alpha_tinted_shadows",
                "directional_screen_space_shadow_quality","world_height_shadow_quality",
                "lighting_quality","particle_quality","subsurface_scatter_quality",
                "alpha_transmission","decoration_resolution_shift","terrain_virtual_texture_quality",
                "lens_flares_screen_res_div_exponent",
                "tessellation","texture_quality","texture_streaming_quality","max_tex_upgrades_per_frame",
                "tex_lod_scale_global","tex_lod_scale_buildings","tex_lod_scale_objects",
                "tex_lod_scale_hd","tex_lod_scale_lod",
                "water_quality","water_lighting_quality","water_simulation_quality",
                "water_surface_wave_sim_quality","water_tessellation_quality",
                "water_reflection_res_x","water_reflection_res_y","water_reflection_ssr",
                "decal_quality","deepsurface_quality","damage_models_enabled",
                "fur_display_quality","hair_display_quality","hair_simulation_quality","hair_gpu_memory_budget",
                "tree_quality","tree_tessellation_enabled","imposter_quality",
                "grass_lod","lod_scale","small_cull_threshold","pom_quality","ssro_sample_count",
                "ped_max_texture_quality","ped_prop_max_texture_quality",
                "vehicle_max_texture_quality","vehicle_lod_bias","vehicle_hd_count","weapon_max_texture_quality",
                "map_msaa","vrs_enabled","timecycle_quality","manual_mip_bias",
                "internal_sharpen","sharpen_intensity","async_compute_enabled","transfer_queues_enabled",
                "ai_behavior_quality","ai_components_quality","ai_motion_quality","ai_timeslicing_quality","physics_quality"
            )
            $ovApplied = 0
            $envToggleMap = @{
                "rt_minimize_memory" = "LARP_RT_MINIMIZE_MEMORY"
                "low_vram_mode"      = "LARP_LOW_VRAM"
                "uma_mode"           = "LARP_UMA_MODE"
                "slim_vram_reserve"  = "LARP_SLIM_VRAM_RESERVE"
                "vram_trim"          = "LARP_VRAM_TRIM"
                "rr_raw"             = "LARP_RR_RAW"
                "dlss_nr"            = "LARP_DLSS_NR"
                "legacy_skip_grass"  = "LARP_LEGACY_SKIP_GRASS"
                "nan_scrub"          = "LARP_NAN_SCRUB"
                "keep_game_taa"      = "LARP_KEEP_GAME_TAA"
                "frame_warp"         = "LARP_FRAME_WARP"
                "audio_mmcss"        = "LARP_AUDIO_MMCSS"
                "mouse_thread"       = "LARP_MOUSE_THREAD"
                "auto_precompile"    = "LARP_AUTO_PRECOMPILE"
                "fast_play"          = "LARP_FAST_PLAY"
                "max_settings"       = "LARP_MAX_SETTINGS"
                "fg_hudless"         = "LARP_FG_HUDLESS"
                "fg_pace_made"       = "LARP_FG_PACE_MADE"
                "amd_glass_prepass"  = "LARP_AMD_GLASS_PREPASS"
                "skip_intro"         = "LARP_SKIP_INTRO"
                "motion_blur_zero"   = "LARP_MOTION_BLUR_ZERO"
                "keyboard_driving"   = "LARP_KEYBOARD_DRIVING"
                "map_mouse"          = "LARP_MAP_MOUSE"
                "stretch"            = "LARP_STRETCH"
                "panel_small_detail" = "LARP_PANEL_SMALL_DETAIL"
                "ds_triggers"          = "LARP_DS_TRIGGERS"
                "native_input"         = "LARP_NATIVE_INPUT"
                "phone_touch"          = "LARP_PHONE_TOUCH"
                "dark_edges"           = "LARP_DARK_EDGES"
                "depth_of_field"       = "LARP_DEPTH_OF_FIELD"
                "no_aim_vignette"      = "LARP_NO_AIM_VIGNETTE"
                "screenfx_vignette"    = "LARP_SCREENFX_VIGNETTE"
                "screenfx_grain"       = "LARP_SCREENFX_GRAIN"
                "screenfx_flares"      = "LARP_SCREENFX_FLARES"
                "screenfx_ca"          = "LARP_SCREENFX_CA"
                "vsync"                = "LARP_VSYNC"
                "present_vsync"        = "LARP_PRESENT_VSYNC"
                "no_tearing"           = "LARP_NO_TEARING"
                "ds_hid"               = "LARP_DS_HID"
                "ds_speaker"           = "LARP_DS_SPEAKER"
                "ds_haptics"           = "LARP_DS_HAPTICS"
                "ds_bt_haptics"        = "LARP_DS_BT_HAPTICS"
                "aniso_16"             = "LARP_ANISO_16"
                "rain_fix"             = "LARP_RAIN_FIX"
                "weather_fix"          = "LARP_WEATHER_FIX"
                "no_letterbox"         = "LARP_NO_LETTERBOX"
                "uw_map"               = "LARP_UW_MAP"
                "gamepad_hide_cursor"  = "LARP_GAMEPAD_HIDE_CURSOR"
                "mnk_enabled"          = "LARP_MNK"
                "ds_wanted_lightbar"   = "LARP_DS_WANTED_LIGHTBAR"
                "xbox_view_tap_hold"   = "LARP_XBOX_VIEW_TAP_HOLD"
                "auto_sprint"          = "LARP_AUTO_SPRINT"
                "hide_pipeline_banner" = "LARP_HIDE_PIPELINE_BANNER"
            }
            foreach ($k in $ovPairs.Keys) {
                $v = $ovPairs[$k]
                $vl = $v.ToLowerInvariant()
                if ($k -eq "console" -and $vl -in @("series-s", "series-x")) { $consoleArg = $vl; $ovApplied++ }
                elseif ($k -eq "resolution" -and $vl -ne "default" -and $vl -match '^\d{3,4}x\d{3,4}$') { $env:LARP_RESOLUTION = $vl; $ovApplied++ }
                elseif ($k -eq "frame_rate" -and $vl -ne "default") { $env:LARP_FRAME_RATE = $vl; $ovApplied++ }
                elseif ($k -eq "ray_tracing" -and $vl -ne "default") { $env:LARP_RAY_TRACING = $vl; $ovApplied++ }
                elseif ($k -eq "texture_detail" -and $vl -ne "default") {
                    $env:LARP_TEXTURE_DETAIL = switch ($vl) { "full" { "0" } "1 level down" { "1" } "2 levels down" { "2" } "3 levels down" { "3" } default { $vl } }
                    $presetPictureIni["texture_detail"] = $v
                    $ovApplied++
                }
                elseif ($k -eq "texture_cache" -and $vl -ne "default") {
                    $env:LARP_KEPT_MIPS_MB = switch ($vl) { "64mb" { "64" } "256mb" { "256" } "512mb" { "512" } "1gb" { "1024" } "2gb" { "2048" } "4gb" { "4096" } "no cap" { "-1" } default { $vl } }
                    $presetPictureIni["texture_cache"] = $v
                    $ovApplied++
                }
                elseif ($k -eq "upscaler_mode" -and $vl -ne "default") {
                    [Environment]::SetEnvironmentVariable("LARP_UPSCALER_SCALE", $null, "Process")
                    $presetPictureIni["upscaler_mode"] = $v
                    $ovApplied++
                }
                elseif ($k -eq "upscaler" -and $vl -eq "off") {
                    [Environment]::SetEnvironmentVariable("LARP_UPSCALER_SCALE", $null, "Process")
                    $presetPictureIni["upscaler"] = $v
                    $ovApplied++
                }
                elseif ($k -eq "stream_budget_mb" -and $v -match '^\d+$' -and [int]$v -gt 0) {
                    $ExtraArgs = @("--stream-budget", "$v") + @($ExtraArgs)
                    $ovApplied++
                }
                elseif ($k -eq "ram_budget_mb" -and $v -match '^\d+$' -and [int]$v -ge 1024) {
                    $env:LARP_RAM_BUDGET_MB = $v; $ovApplied++
                }
                elseif ($k -eq "larp_fov" -and $v -match '^\d+$' -and [int]$v -ge 45 -and [int]$v -le 120) {
                    $env:LARP_FOV = $v; $ovApplied++
                }
                elseif ($k -eq "dlss_preset" -and $vl -notin @("default", "") -and $vl -match '^(auto|[a-o]|\d{1,2})$') {
                    $env:LARP_DLSS_PRESET = $vl; $ovApplied++
                }
                elseif ($k -eq "dlss_nr_scale") {
                    $nrScaleMapped = switch ($vl) {
                        "2"   { "50" }
                        "3"   { "75" }
                        "4"   { "100" }
                        "50"  { "50" }
                        "67"  { "67" }
                        "75"  { "75" }
                        "100" { "100" }
                        default { "" }
                    }
                    if ($nrScaleMapped) { $env:LARP_DLSS_NR_SCALE = $nrScaleMapped; $ovApplied++ }
                }
                elseif ($k -eq "dlss_nr_style" -and $vl -in @("standard", "natural", "cinematic")) {
                    $env:LARP_DLSS_NR_STYLE = $vl; $ovApplied++
                }
                elseif ($k -eq "dlss_nr_intensity" -and $v -match '^(?:0?\.\d+|1(?:\.0+)?)$') {
                    $nrIntVal = [double]::Parse($v, [System.Globalization.CultureInfo]::InvariantCulture)
                    if ($nrIntVal -ge 0.20 -and $nrIntVal -le 1.00) {
                        $env:LARP_DLSS_NR_INTENSITY = $nrIntVal.ToString("0.00", [System.Globalization.CultureInfo]::InvariantCulture)
                        $ovApplied++
                    }
                }
                elseif ($k -eq "legacy_bary" -and $vl -in @("fast", "exact")) {
                    $env:LARP_LEGACY_BARY = $vl; $ovApplied++
                }
                elseif ($k -eq "skip_shadow_mesh" -and $vl -in @("far", "mid")) {
                    $env:LARP_SKIP_SHADOW_MESH = $vl; $ovApplied++
                }
                elseif ($k -eq "audio_buffer_ms" -and $v -match '^\d+$' -and [int]$v -ge 60 -and [int]$v -le 500) {
                    $env:LARP_AUDIO_BUFFER_MS = $v; $ovApplied++
                }
                elseif ($k -eq "game_language" -and $vl -ne "default" -and $v -match '^[A-Za-z]{2}(-[A-Za-z0-9]{2,4})?$') {
                    $env:LARP_GAME_LANGUAGE = $v; $ovApplied++
                }
                elseif ($k -eq "shader_cache_max_gb" -and $v -match '^\d+$' -and [int]$v -ge 1 -and [int]$v -le 128) {
                    $env:LARP_SHADER_CACHE_MAX_GB = $v; $ovApplied++
                }
                elseif ($k -eq "d3d12_dred" -and $vl -in @("hw", "0")) {
                    $env:LARP_D3D12_DRED = $vl; $ovApplied++
                }
                elseif ($k -eq "compact_8gb_amd" -and $vl -in @("on", "1", "true")) {
                    $env:LARP_RESOLUTION = "1920x1080"
                    $presetPictureIni["upscaler_mode"] = "performance"
                    $env:LARP_RAY_TRACING = "reduced"
                    $env:LARP_TEXTURE_DETAIL = "1"
                    [Environment]::SetEnvironmentVariable("LARP_ANTILAG2", $null, "Process")
                    $ovApplied++
                }
                elseif ($k -eq "mfg_unlocker") {
                    if ($vl -in @("on", "1", "true")) {
                        $mfgDllOv = Join-Path $binDir "mfg\MFGUnlocker.dll"
                        if (Test-Path -LiteralPath $mfgDllOv -PathType Leaf) {
                            $env:LARP_MFG_UNLOCKER = "1"
                            $env:LARP_MFG_UNLOCKER_DLL = $mfgDllOv
                            $ovApplied++
                        }
                    } elseif ($vl -in @("off", "0", "false")) {
                        $mfgUnlockerDisabledByOverride = $true
                        [Environment]::SetEnvironmentVariable("LARP_MFG_UNLOCKER", $null, "Process")
                        [Environment]::SetEnvironmentVariable("LARP_MFG_UNLOCKER_DLL", $null, "Process")
                        $ovApplied++
                    }
                }
                elseif ($k -eq "display_mode" -and $vl -in @("borderless", "windowed")) {
                    $env:LARP_DISPLAY_MODE = $vl; $ovApplied++
                }
                elseif ($k -eq "overlay_theme" -and $vl -in @("buttercream","buttercream_bright","buttercream_dark","tokyo_hc","vice_city","matrix","velvet","midnight","obsidian","frosting")) {
                    $env:LARP_OVERLAY_THEME = $vl; $ovApplied++
                }
                elseif ($k -eq "panel_style" -and $vl -in @("sleek", "classic")) {
                    $env:LARP_PANEL_STYLE = $vl; $ovApplied++
                }
                elseif ($k -eq "panel_corner" -and $vl -in @("top-left","top-right","bottom-left","bottom-right")) {
                    $env:LARP_PANEL_CORNER = $vl; $ovApplied++
                }
                elseif ($k -eq "prompts" -and $vl -in @("auto","xbox","playstation","nintendo","keys")) {
                    $env:LARP_PROMPTS = $vl; $ovApplied++
                }
                elseif ($k -eq "full_reflections" -and $vl -in @("on", "off")) {
                    $presetPictureIni["full_size_reflections"] = $vl; $ovApplied++
                }
                elseif ($k -eq "fg_backend" -and $vl -in @("ngx", "streamline")) {
                    $env:LARP_FG_BACKEND = $vl; $ovApplied++
                }
                elseif ($k -eq "preload_threads" -and $vl -in @("low", "medium", "high", "max")) {
                    $env:LARP_PRELOAD_THREADS = $vl; $ovApplied++
                }
                elseif ($k -eq "dstorage_workers" -and $v -match '^\d+$' -and [int]$v -ge 1 -and [int]$v -le 64) {
                    $env:LARP_DSTORAGE_WORKERS = $v; $ovApplied++
                }
                elseif ($k -eq "dstorage_staging_mb" -and $v -match '^\d+$' -and [int]$v -ge 16 -and [int]$v -le 512) {
                    $env:LARP_DSTORAGE_STAGING_MB = $v; $ovApplied++
                }
                elseif ($k -eq "pipeline_wait_ms" -and $v -match '^\d+$' -and [int]$v -ge 0 -and [int]$v -le 50) {
                    $env:LARP_PIPELINE_WAIT_MS = $v; $ovApplied++
                }
                elseif ($k -eq "skip_bink" -and $vl -in @("0", "1", "all")) {
                    $env:LARP_SKIP_BINK = $vl; $ovApplied++
                }
                elseif ($k -eq "vehicle_auto_center" -and $vl -in @("on", "off", "auto", "1", "0")) {
                    $env:LARP_VEHICLE_AUTO_CENTER = switch ($vl) { "on" { "1" } "off" { "0" } default { $vl } }; $ovApplied++
                }
                elseif ($k -eq "mouse_camera_direct" -and $vl -in @("direct", "on", "1")) {
                    $env:LARP_MOUSE_CAMERA = "direct"; $ovApplied++
                }
                elseif ($k -eq "advisor" -and $vl -in @("on", "off", "1", "0")) {
                    $env:LARP_NO_ADVISOR = if ($vl -in @("off", "0")) { "1" } else { "0" }; $ovApplied++
                }
                elseif ($k -eq "panel_scale" -and $v -in @("75", "100", "125", "150")) {
                    $env:LARP_PANEL_SCALE = $v; $ovApplied++
                }
                elseif ($k -eq "panel_opacity" -and $v -in @("0", "25", "50", "75", "90")) {
                    $env:LARP_PANEL_OPACITY = $v; $ovApplied++
                }
                elseif ($k -eq "panel_color" -and $vl -in @("buttercream","black","plum","graphite","navy","petrol","forest","wine","violet","brown","midnight")) {
                    $env:LARP_PANEL_COLOR = $vl; $ovApplied++
                }
                elseif ($k -eq "upscaler_sharpener" -and $vl -in @("rcas", "cas", "nis")) {
                    $env:LARP_SHARPEN_MODE = $vl; $ovApplied++
                }
                elseif ($k -eq "texture_sharpness" -and $vl -in @("sharp", "soft", "off")) {
                    $env:LARP_TEXTURE_SHARPNESS = $vl; $ovApplied++
                }
                elseif ($k -eq "color_filter" -and $v -match '^\d+$' -and [int]$v -ge 0 -and [int]$v -le 100) {
                    $env:LARP_COLOR_FILTER = $v; $ovApplied++
                }
                elseif ($k -eq "perf_overlay" -and $vl -in @("0", "1", "2")) {
                    $env:LARP_PERF_OVERLAY = $vl; $ovApplied++
                }
                elseif ($k -eq "luma_sharpen" -and $vl -in @("0", "0.25", "0.5", "0.75", "1", "1.5", "2")) {
                    $env:LARP_LUMASHARPEN = $vl; $ovApplied++
                }
                elseif ($k -eq "vibrance" -and $vl -in @("-0.5", "-0.25", "0", "0.15", "0.25", "0.5", "0.75", "1")) {
                    $env:LARP_VIBRANCE = $vl; $ovApplied++
                }
                elseif ($k -eq "uw_cutscenes" -and $vl -in @("original", "fill")) {
                    $env:LARP_UW_CUTSCENES = $vl; $ovApplied++
                }
                elseif ($k -eq "ds_speaker_route" -and $vl -in @("both", "pad_only", "main_only")) {
                    $env:LARP_DS_SPEAKER_ROUTE = $vl; $ovApplied++
                }
                elseif ($k -eq "controls_mode" -and $vl -in @("auto", "pad", "mnk")) {
                    $env:LARP_CONTROLS = $vl; $ovApplied++
                }
                elseif ($k -eq "dlss_rr_preset" -and $vl -in @("default", "d", "e", "f")) {
                    $env:LARP_DLSS_RR_PRESET = $vl; $ovApplied++
                }
                elseif ($k -eq "dlss_rr_scale" -and $vl -in @("auto", "0.5", "0.67", "0.75", "1")) {
                    $env:LARP_DLSS_RR_SCALE = $vl; $ovApplied++
                }
                elseif ($k -eq "frame_warp_max_deg" -and $vl -in @("2", "4", "6", "8", "12")) {
                    $env:LARP_FRAME_WARP_MAX_DEG = $vl; $ovApplied++
                }
                elseif ($k -eq "kb_throttle_ramp" -and $vl -in @("0", "smooth", "80", "160", "250", "400")) {
                    $env:LARP_KB_THROTTLE_RAMP = $vl; $ovApplied++
                }
                elseif ($k -eq "menu_key" -and $vl -in @("f10", "f12", "home", "insert", "end", "pageup", "pagedown") -and $vl -ne "f11") {
                    $env:LARP_MENU_KEY = $vl; $ovApplied++
                }
                elseif ($k -eq "panel_key" -and $vl -in @("f9", "f12", "home", "insert", "end", "pageup", "pagedown") -and $vl -ne "f11") {
                    $env:LARP_PANEL_KEY = $vl; $ovApplied++
                }
                elseif ($k -eq "first_person_key" -and $vl -in @("f7", "f8", "f12", "home", "insert", "end", "pageup", "pagedown") -and $vl -ne "f11") {
                    $env:LARP_FIRST_PERSON_KEY = $vl; $ovApplied++
                }
                elseif ($k -eq "edge_fnl" -and $vl -in @("none", "a", "b", "x", "y", "lb", "rb", "ls", "rs", "view", "menu", "up", "down", "left", "right")) {
                    $env:LARP_EDGE_FNL = $vl; $ovApplied++
                }
                elseif ($k -eq "edge_fnr" -and $vl -in @("none", "a", "b", "x", "y", "lb", "rb", "ls", "rs", "view", "menu", "up", "down", "left", "right")) {
                    $env:LARP_EDGE_FNR = $vl; $ovApplied++
                }
                elseif ($k -eq "menu_scale" -and $vl -in @("75", "85", "100", "115", "125", "150")) {
                    $env:LARP_MENU_SCALE = $vl; $ovApplied++
                }
                elseif ($envToggleMap.ContainsKey($k)) {
                    $envName = $envToggleMap[$k]
                    if ($vl -in @("on", "1", "true")) { [Environment]::SetEnvironmentVariable($envName, "1", "Process"); $ovApplied++ }
                    elseif ($vl -in @("off", "0", "false")) { [Environment]::SetEnvironmentVariable($envName, "0", "Process"); $ovApplied++ }
                    else { [Environment]::SetEnvironmentVariable($envName, $null, "Process") }
                }
                elseif ($picAllow -contains $k) { $presetPictureIni[$k] = $v; $ovApplied++ }
                elseif ($untAllow -contains $k) { $presetUntestedIni[$k] = $v; $ovApplied++ }
            }
            if ($ovApplied -gt 0) { $tuningNotes.Add("PresetOverrides=$ovApplied") }
        } catch {}
    }
}
$viperSessionActive = $false
$viperTrainerHint = $false
$viperStatusAtLaunch = $null
if (Get-Command Get-ViperFrameworkStatus -ErrorAction SilentlyContinue) {
    try { $viperStatusAtLaunch = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir } catch {}
}
function Test-LarpHasViperAutoCompat([string]$ExePath) {
    if ([string]::IsNullOrWhiteSpace($ExePath) -or -not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { return $false }
    try {
        $fi = Get-Item -LiteralPath $ExePath -ErrorAction Stop
        if ($fi.Length -lt 16 -or $fi.Length -gt 200MB) { return $false }
        # ISO-8859-1 (28591) maps bytes 1:1 with zero decoding errors; String.IndexOf runs in native code (~15 ms on 58 MB).
        $enc = [System.Text.Encoding]::GetEncoding(28591)
        $text = [System.IO.File]::ReadAllText($ExePath, $enc)
        return ($text.IndexOf("LARP_VIPER_COMPAT", [System.StringComparison]::Ordinal) -ge 0)
    } catch {}
    return $false
}

if ($DisableMods) {
    $env:LARP_NO_MODS = "1"
    $env:VIPER_OFF = "1"
    $tuningNotes.Add("Mods=DISABLED (LARP_NO_MODS=1, VIPER_OFF=1)")
} elseif ($viperStatusAtLaunch -and $viperStatusAtLaunch.Installed -and $viperStatusAtLaunch.Enabled) {
    $viperSessionActive = $true
    $env:VIPER_HOME = $viperStatusAtLaunch.ViperHome
    $env:VIPER_FROM_LAUNCHER = "1"
    if (-not $viperStatusAtLaunch.AllowTelemetry) {
        $env:VIPER_OFFLINE = "1"
    }
    if ($viperStatusAtLaunch.NeedsCompatEnv) {
        $vVerTxt = if ($viperStatusAtLaunch.Version) { "v$($viperStatusAtLaunch.Version)" } else { "installed" }
        $normCompatExe = if (-not $isDiag) { $larpExe } elseif (Test-Path -LiteralPath (Join-Path $binDir "ButterCream.exe") -PathType Leaf) { Join-Path $binDir "ButterCream.exe" } else { Join-Path $binDir "larp.exe" }
        $hasAutoCompat = Test-LarpHasViperAutoCompat $normCompatExe
        if ($hasAutoCompat) {
            # ButterCream 83a3d19+ handles VIper v0.3.12 surgically in-process (99.99% inline TLS,
            # 7 thunked signature sites, deferred 2 MiB large pages) — skip global =0 overrides.
            $tuningNotes.Add("VIper=$vVerTxt (built-in auto-compat)")
        } else {
            if (-not $explicitProcessEnv.Contains("LARP_TLS_DIRECT")) { $env:LARP_TLS_DIRECT = "0" }
            if (-not $explicitProcessEnv.Contains("LARP_LARGE_PAGES")) { $env:LARP_LARGE_PAGES = "0" }
            $tuningNotes.Add("VIper=$vVerTxt (legacy compat: TLS_DIRECT=0, LARGE_PAGES=0)")
        }
    } else {
        $env:VIPER_ALLOW_PRIVATE_IMAGE = "1"
        $tuningNotes.Add("VIper=v$($viperStatusAtLaunch.Version)")
    }
    if ($viperStatusAtLaunch.HasLegacyPadHost) {
        $legList = ($viperStatusAtLaunch.LegacyPadHostMods -join ", ")
        $startupWarnings.Add("Legacy VIper mod(s) ($legList) lack VIPER_HOME_DIR support: they ignore viper\viper.toml, may collide with F10, and can hijack Start+Select. Update them in Tab 4 (Mods) when newer versions are released.")
    }
    if (-not $NoLaunch) {
        try {
            Ensure-ViperSafeDefaults $rootDir
            $vpRun = Get-ViperPaths $rootDir
            if ((Test-Path -LiteralPath $vpRun.CoreAsiDll -PathType Leaf) -and -not (Test-Path -LiteralPath $vpRun.StagedAsiDll -PathType Leaf)) {
                Copy-Item -LiteralPath $vpRun.CoreAsiDll -Destination $vpRun.StagedAsiDll -Force
            }
            if ($viperStatusAtLaunch.AllowOverlayHost -and $viperStatusAtLaunch.HasManagerExe) {
                Write-BcModFileAtomic -Path $vpRun.ManagerPtrFile -Content ($vpRun.ManagerExe + "`r`n")
            } elseif (Test-Path -LiteralPath $vpRun.ManagerPtrFile -PathType Leaf) {
                Remove-Item -LiteralPath $vpRun.ManagerPtrFile -Force -ErrorAction SilentlyContinue
            }
            $trPath = Join-Path $vpRun.ViperModsDir "viper_trainer.dll"
            if (Test-Path -LiteralPath $trPath -PathType Leaf) { $viperTrainerHint = $true }
        } catch {}
    }
} else {
    $env:VIPER_OFF = "1"
    if ($viperStatusAtLaunch -and $viperStatusAtLaunch.OrphanViperMods) {
        $startupWarnings.Add("$($viperStatusAtLaunch.EnabledViperModCount) VIper mod(s) are in viper\mods\ while VIper Framework is OFF - enable VIper in Tab 4 (Mods) to load them.")
    }
}
# Issue #35 workaround: ButterCream 5.0.3 enabled LARP_XMEM_AWE=auto when SeLockMemoryPrivilege
# (2 MiB Huge Pages) is granted, causing XMemMapPhysicalPages to refuse mapping AWE pages into
# placeholder reservations and crash at boot (0x80000003). Default LARP_XMEM_AWE=0 while keeping
# 2 MiB MEM_LARGE_PAGES active; explicit env / engine-switches.txt / user.env / user.ps1 still win.
if (-not $explicitProcessEnv.Contains("LARP_XMEM_AWE") -and [string]::IsNullOrWhiteSpace($env:LARP_XMEM_AWE)) {
    $env:LARP_XMEM_AWE = "0"
    $tuningNotes.Add("AWE=0 (safe default with 2 MiB Huge Pages; GH #35)")
}
function Test-AmdRx9000Gpu([string]$Name = "", [int]$VendorId = 0, [int]$DeviceId = 0, [string]$PnpDeviceId = "") {
    # Detects AMD Radeon RX 9000 / R9000 (RDNA 4) GPUs (e.g. RX 9070 XT, RX 9060 XT, Radeon AI PRO R9700).
    $vid = $VendorId
    $did = $DeviceId
    if ($PnpDeviceId) {
        if ($vid -eq 0 -and $PnpDeviceId -match '(?i)VEN_([0-9A-F]{4})') { $vid = [Convert]::ToInt32($Matches[1], 16) }
        if ($did -eq 0 -and $PnpDeviceId -match '(?i)DEV_([0-9A-F]{4})') { $did = [Convert]::ToInt32($Matches[1], 16) }
    }
    if ($vid -ne 0 -and $vid -ne 0x1002) { return $false }
    $cleanName = if ($Name) { ($Name -replace '\0.*$', '' -replace '\s+', ' ').Trim() } else { "" }
    $upper = $cleanName.ToUpperInvariant()
    if ($upper -match '\b(NVIDIA|GEFORCE|RTX|GTX|INTEL|ARC)\b') { return $false }
    $isAmd = ($vid -eq 0x1002) -or ($upper -match '\b(AMD|RADEON)\b')
    if (-not $isAmd) { return $false }
    if ($upper -match '(?:^|[^A-Z0-9])R(?:X)?\s*9\d{3}(?:[^0-9]|$)') { return $true }
    if ($upper -match '\bRDNA\s*4\b') { return $true }
    if ($vid -eq 0x1002 -and $did -ge 0x7550 -and $did -le 0x759F) { return $true }
    return $false
}

function Resolve-Rx9000RtLocalShadows([string]$PresetName, [bool]$IsRx9000, [string]$RayTracingEnv = "") {
    # Clean-room ButterCream RDNA 4 local-shadow guard (`W11E++-4` / `25-victory-bogdy cd1dd79` concept):
    # Automatically sets rt_local_shadows = low on RT-enabled presets when running on AMD RX 9000 (RDNA 4)
    # to avoid blocky/staircase indoor local-shadow regressions. Never overwrites 'ingame' user selections
    # or runs where ray tracing is explicitly disabled.
    $pLow = if ($PresetName) { $PresetName.Trim().ToLowerInvariant() } else { "" }
    if (-not $IsRx9000) {
        return [PSCustomObject]@{ Apply = $false; Value = ""; Note = "" }
    }
    if ($pLow -eq "ingame" -or [string]::IsNullOrWhiteSpace($pLow)) {
        return [PSCustomObject]@{ Apply = $false; Value = ""; Note = "" }
    }
    if (-not [string]::IsNullOrWhiteSpace($RayTracingEnv) -and $RayTracingEnv.Trim() -match '^(?i)(off|0|false|none)$') {
        return [PSCustomObject]@{ Apply = $false; Value = ""; Note = "" }
    }
    return [PSCustomObject]@{
        Apply = $true
        Value = "low"
        Note  = "AMD RX 9000 (RDNA 4) detected: automatically set rt_local_shadows = low for RT-enabled preset '$pLow' to avoid RDNA 4 local-shadow regressions."
    }
}

function Get-LocalAmdRx9000Status {
    try {
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*"
        foreach ($ad in @(Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue)) {
            $dd = if ($ad.PSObject.Properties['DriverDesc']) { [string]$ad.DriverDesc } else { "" }
            $mid = if ($ad.PSObject.Properties['MatchingDeviceId']) { [string]$ad.MatchingDeviceId } else { "" }
            if ($dd -and (Test-AmdRx9000Gpu -Name $dd -PnpDeviceId $mid)) {
                return $true
            }
        }
    } catch {}
    return $false
}

function Get-LocalAmdGpuStatus {
    try {
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*"
        foreach ($ad in @(Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue)) {
            $dd = if ($ad.PSObject.Properties['DriverDesc']) { [string]$ad.DriverDesc } else { "" }
            $mid = if ($ad.PSObject.Properties['MatchingDeviceId']) { [string]$ad.MatchingDeviceId } else { "" }
            if ($mid -match '(?i)ven_1002' -or $dd -match '(?i)\b(AMD|RADEON)\b') {
                return $true
            }
        }
    } catch {}
    return $false
}

function Get-AmdDxcCacheExePrefixHash([string]$ExePathOrName) {
    $base = ""
    if (-not [string]::IsNullOrWhiteSpace($ExePathOrName)) {
        try { $base = [System.IO.Path]::GetFileName($ExePathOrName.Trim()) } catch { $base = $ExePathOrName.Trim() }
    }
    if ([string]::IsNullOrWhiteSpace($base)) { return "" }
    $bytes = [System.Text.Encoding]::Unicode.GetBytes($base.ToLowerInvariant())
    [uint64]$h = 2166136261
    foreach ($b in $bytes) {
        $h = (($h -bxor [uint64]$b) * [uint64]16777619) -band [uint64]4294967295
    }
    return ([uint32]$h).ToString("x8", [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-AmdDxcCacheSnapshot {
    param(
        [string]$ExePathOrName = "larp.exe",
        [string]$DxcCacheDir = ""
    )
    $exeBase = ""
    try { $exeBase = [System.IO.Path]::GetFileName($ExePathOrName.Trim()) } catch { $exeBase = "larp.exe" }
    if ([string]::IsNullOrWhiteSpace($exeBase)) { $exeBase = "larp.exe" }
    $prefix = Get-AmdDxcCacheExePrefixHash -ExePathOrName $exeBase
    $unpadded = if ($prefix) { $prefix.TrimStart('0') } else { "" }
    if ([string]::IsNullOrWhiteSpace($unpadded) -and $prefix) { $unpadded = "0" }
    $dir = if (-not [string]::IsNullOrWhiteSpace($DxcCacheDir)) {
        $DxcCacheDir
    } elseif (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        Join-Path $env:LOCALAPPDATA "AMD\DxcCache"
    } else {
        ""
    }
    [int]$count = 0
    [int64]$totalBytes = 0
    $dirExists = $false
    if (-not [string]::IsNullOrWhiteSpace($dir) -and -not [string]::IsNullOrWhiteSpace($prefix) -and (Test-Path -LiteralPath $dir -PathType Container)) {
        $dirExists = $true
        $pDot = $prefix + "."
        $uDot = $unpadded + "."
        foreach ($fi in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue)) {
            $nl = $fi.Name.ToLowerInvariant()
            if (-not $nl.EndsWith(".parc")) { continue }
            if ($nl.StartsWith($pDot) -or $nl.StartsWith($uDot)) {
                $count++
                $totalBytes += [int64]$fi.Length
            }
        }
    }
    return [PSCustomObject]@{
        ExeName     = $exeBase
        PrefixHex   = $prefix
        CacheDir    = $dir
        DirExists   = $dirExists
        FileCount   = $count
        TotalBytes  = $totalBytes
        SnapshotUtc = ([DateTime]::UtcNow.ToString("o"))
    }
}

function Find-SlowShaderLoadWindow {
    param(
        [string[]]$LogLines = @(),
        [double]$ThresholdMs = 200.0,
        [int]$MinCount = 3,
        [int]$WindowSeconds = 300
    )
    if (-not $LogLines -or $LogLines.Count -eq 0) {
        return [PSCustomObject]@{ Count = 0; MaxInWindow = 0; Triggered = $false }
    }
    $timed = New-Object System.Collections.Generic.List[double]
    $untimed = 0
    $rxSlow = '(?i)(?:pipeline\s+blobs?:\s*(?:created|made)\b.*?\bin|from\s+its\s+blob\s+in|shader\b.*?(?:load(?:ed|ing)?|compil(?:e|ed|ing)|pipeline).*?\bin)\s+(\d+(?:\.\d+)?)\s*ms\b'
    $rxIso = '(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?)'
    $rxHms = '(?<!\d)(\d{2}):(\d{2}):(\d{2})(?!\d)'
    foreach ($ln in $LogLines) {
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        $msMatch = [Regex]::Match($ln, $rxSlow)
        if (-not $msMatch.Success) { continue }
        $msVal = 0.0
        if (-not [double]::TryParse($msMatch.Groups[1].Value, [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$msVal)) { continue }
        if ($msVal -lt $ThresholdMs) { continue }
        $isoM = [Regex]::Match($ln, $rxIso)
        if ($isoM.Success) {
            $dt = [DateTimeOffset]::MinValue
            if ([DateTimeOffset]::TryParse($isoM.Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$dt)) {
                $timed.Add($dt.ToUnixTimeMilliseconds() / 1000.0)
                continue
            }
        }
        $hmsM = [Regex]::Match($ln, $rxHms)
        if ($hmsM.Success) {
            $sec = ([int]$hmsM.Groups[1].Value * 3600) + ([int]$hmsM.Groups[2].Value * 60) + [int]$hmsM.Groups[3].Value
            $timed.Add([double]$sec)
            continue
        }
        $untimed++
    }
    $maxWin = 0
    if ($timed.Count -gt 0) {
        $sorted = @($timed.ToArray() | Sort-Object)
        $left = 0
        for ($right = 0; $right -lt $sorted.Count; $right++) {
            while ($left -lt $right -and ($sorted[$right] - $sorted[$left]) -gt $WindowSeconds) {
                $left++
            }
            $span = $right - $left + 1
            if ($span -gt $maxWin) { $maxWin = $span }
        }
    }
    if ($untimed -gt $maxWin) { $maxWin = $untimed }
    $total = $timed.Count + $untimed
    return [PSCustomObject]@{
        Count       = $total
        MaxInWindow = $maxWin
        Triggered   = ($maxWin -ge $MinCount)
    }
}

function Test-AmdDxcCacheLoss {
    param(
        [bool]$IsAmd = $false,
        $Snapshot = $null,
        $Current = $null,
        [string[]]$LogLines = @(),
        [DateTimeOffset]$NowUtc = ([DateTimeOffset]::UtcNow),
        [int64]$MinWarmBytes = 2097152,
        [int64]$MinShrinkDeltaBytes = 2097152,
        [double]$CooldownHours = 24.0
    )
    $res = [PSCustomObject]@{
        ShouldWarn           = $false
        Reason               = ""
        SuppressedByCooldown = $false
        SnapshotFiles        = 0
        SnapshotBytes        = [int64]0
        CurrentFiles         = 0
        CurrentBytes         = [int64]0
        SlowLoadCount        = 0
        PrefixHex            = ""
        Message              = ""
    }
    if (-not $IsAmd) { return $res }
    if ($null -ne $Current) {
        $res.CurrentFiles = [int]$Current.FileCount
        $res.CurrentBytes = [int64]$Current.TotalBytes
        $res.PrefixHex = [string]$Current.PrefixHex
    }
    $reason = ""
    if ($null -ne $Snapshot) {
        $snapFiles = 0
        if ($Snapshot.PSObject.Properties['fileCount'] -and $null -ne $Snapshot.fileCount) { $snapFiles = [int]$Snapshot.fileCount }
        elseif ($Snapshot.PSObject.Properties['FileCount'] -and $null -ne $Snapshot.FileCount) { $snapFiles = [int]$Snapshot.FileCount }
        $snapBytes = [int64]0
        if ($Snapshot.PSObject.Properties['totalBytes'] -and $null -ne $Snapshot.totalBytes) { $snapBytes = [int64]$Snapshot.totalBytes }
        elseif ($Snapshot.PSObject.Properties['TotalBytes'] -and $null -ne $Snapshot.TotalBytes) { $snapBytes = [int64]$Snapshot.TotalBytes }
        $res.SnapshotFiles = $snapFiles
        $res.SnapshotBytes = $snapBytes
        if ([string]::IsNullOrWhiteSpace($res.PrefixHex) -and $Snapshot.PSObject.Properties['prefixHex']) {
            $res.PrefixHex = [string]$Snapshot.prefixHex
        }
        if ($snapFiles -gt 0 -and $snapBytes -ge $MinWarmBytes -and $null -ne $Current) {
            $curFiles = [int]$Current.FileCount
            $curBytes = [int64]$Current.TotalBytes
            if ($curFiles -eq 0 -or $curBytes -eq 0) {
                $reason = "missing"
            } elseif ($curBytes -lt $MinWarmBytes -or (($curBytes -lt ($snapBytes * 0.5)) -and (($snapBytes - $curBytes) -ge $MinShrinkDeltaBytes))) {
                $reason = "shrunk"
            }
        }
    }
    $slow = Find-SlowShaderLoadWindow -LogLines $LogLines -ThresholdMs 200.0 -MinCount 3 -WindowSeconds 300
    $res.SlowLoadCount = $slow.MaxInWindow
    if ([string]::IsNullOrWhiteSpace($reason) -and $slow.Triggered) {
        $reason = "slow_loads"
    }
    if ([string]::IsNullOrWhiteSpace($reason)) { return $res }

    $lastWarnRaw = ""
    if ($null -ne $Snapshot -and $Snapshot.PSObject.Properties['lastWarnUtc'] -and $null -ne $Snapshot.lastWarnUtc) {
        $lastWarnRaw = [string]$Snapshot.lastWarnUtc
    }
    if (-not [string]::IsNullOrWhiteSpace($lastWarnRaw)) {
        $lastDt = [DateTimeOffset]::MinValue
        if ([DateTimeOffset]::TryParse($lastWarnRaw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$lastDt)) {
            if (($NowUtc - $lastDt).TotalHours -lt $CooldownHours) {
                $res.Reason = $reason
                $res.SuppressedByCooldown = $true
                return $res
            }
        }
    }

    $res.ShouldWarn = $true
    $res.Reason = $reason
    $snapMb = [Math]::Round(($res.SnapshotBytes / 1048576.0), 1)
    $curMb = [Math]::Round(($res.CurrentBytes / 1048576.0), 1)
    $res.Message = switch ($reason) {
        "missing" { "AMD DxcCache entries for this build disappeared (was $snapMb MiB across $($res.SnapshotFiles) file(s), now 0). A driver update or cache reset may have cleared it; re-prepare shaders in the Launcher to avoid stutter." }
        "shrunk"  { "AMD DxcCache entries shrank unexpectedly (was $snapMb MiB across $($res.SnapshotFiles) file(s), now $curMb MiB across $($res.CurrentFiles) file(s)). Consider re-preparing shaders in the Launcher to avoid stutter." }
        default   { "Detected $($res.SlowLoadCount) slow shader/pipeline loads (>=200 ms within 5 min) on AMD. Your driver shader cache may have been cleared; consider re-preparing shaders in the Launcher." }
    }
    return $res
}

function Update-AmdDxcCacheLastWarn([string]$StatePath, $Snapshot, $Current, [DateTimeOffset]$NowUtc = ([DateTimeOffset]::UtcNow)) {
    if ([string]::IsNullOrWhiteSpace($StatePath)) { return }
    try {
        $dir = Split-Path -Parent $StatePath
        if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $exeName = if ($Current -and $Current.ExeName) { [string]$Current.ExeName } elseif ($Snapshot -and $Snapshot.PSObject.Properties['exeName']) { [string]$Snapshot.exeName } else { "larp.exe" }
        $prefixHex = if ($Current -and $Current.PrefixHex) { [string]$Current.PrefixHex } elseif ($Snapshot -and $Snapshot.PSObject.Properties['prefixHex']) { [string]$Snapshot.prefixHex } else { "" }
        $fileCount = if ($Snapshot -and $Snapshot.PSObject.Properties['fileCount']) { [int]$Snapshot.fileCount } elseif ($Current) { [int]$Current.FileCount } else { 0 }
        $totalBytes = if ($Snapshot -and $Snapshot.PSObject.Properties['totalBytes']) { [int64]$Snapshot.totalBytes } elseif ($Current) { [int64]$Current.TotalBytes } else { [int64]0 }
        $snapUtc = if ($Snapshot -and $Snapshot.PSObject.Properties['snapshotUtc']) { [string]$Snapshot.snapshotUtc } elseif ($Current -and $Current.SnapshotUtc) { [string]$Current.SnapshotUtc } else { $NowUtc.ToString("o") }
        $obj = [PSCustomObject]@{
            exeName     = $exeName
            prefixHex   = $prefixHex
            fileCount   = $fileCount
            totalBytes  = $totalBytes
            snapshotUtc = $snapUtc
            lastWarnUtc = $NowUtc.ToUniversalTime().ToString("o")
        }
        $utf8NoBomLocal = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($StatePath, ($obj | ConvertTo-Json -Compress), $utf8NoBomLocal)
    } catch {}
}

# W11E++-4: On AMD RX 9000 (RDNA 4), auto-apply rt_local_shadows = low for RT-enabled presets
$rx9000LogNote = ""
$isRx9000Detected = $false
if ($AmdRx9000) {
    $isRx9000Detected = $true
} elseif (-not [string]::IsNullOrWhiteSpace($GpuNameOverride)) {
    $isRx9000Detected = Test-AmdRx9000Gpu -Name $GpuNameOverride
} elseif (-not $NoLaunch) {
    $isRx9000Detected = Get-LocalAmdRx9000Status
}
$rx9000Rt = Resolve-Rx9000RtLocalShadows -PresetName $Preset -IsRx9000 $isRx9000Detected -RayTracingEnv ([string]$env:LARP_RAY_TRACING)
if ($rx9000Rt.Apply) {
    $presetUntestedIni["rt_local_shadows"] = $rx9000Rt.Value
    $tuningNotes.Add("RX9000-Auto: rt_local_shadows=low (RDNA 4)")
    $rx9000LogNote = $rx9000Rt.Note
}

# Isolated per-preset settings.ini (Option 1: LARP_SETTINGS_PATH when supported; Option 2 fallback: backup/restore shared settings.ini)
$sharedSettingsIniPath = Join-Path $dataDir "7952987A\settings.ini"
$settingsIniPath = $sharedSettingsIniPath
$usedLegacyIniSwap = $false
if (-not $NoLaunch -and (Get-Command Restore-LegacySharedSettingsIni -ErrorAction SilentlyContinue)) {
    try {
        if (Restore-LegacySharedSettingsIni -SettingsIniPath $sharedSettingsIniPath) {
            $startupWarnings.Add("Recovered shared settings.ini from an interrupted prior session.")
        }
    } catch {}
}
if ($Preset -ne "ingame") {
    $isoIniPath = if (Get-Command Get-PresetRuntimeIniPath -ErrorAction SilentlyContinue) {
        Get-PresetRuntimeIniPath -DataDir $dataDir -PresetId $Preset -CustomPresetId $CustomPresetId
    } else {
        Join-Path $dataDir ("runtime\std-" + $Preset + "\settings.ini")
    }
    if ($NoLaunch) {
        $env:LARP_SETTINGS_PATH = $isoIniPath
        $settingsIniPath = $isoIniPath
    } elseif ((Get-Command Test-ExeSupportsSettingsPath -ErrorAction SilentlyContinue) -and (Test-ExeSupportsSettingsPath $larpExe)) {
        $env:LARP_SETTINGS_PATH = $isoIniPath
        $settingsIniPath = $isoIniPath
        try {
            if (Get-Command Write-CleanPresetSettingsIni -ErrorAction SilentlyContinue) {
                [void](Write-CleanPresetSettingsIni -IniPath $isoIniPath -PictureUpdates $presetPictureIni -UntestedUpdates $presetUntestedIni)
            } else {
                [void](Write-SettingsIniAtomic -IniPath $isoIniPath -PictureUpdates $presetPictureIni -UntestedUpdates $presetUntestedIni)
            }
            $tuningNotes.Add("SettingsIso=LARP_SETTINGS_PATH")
        } catch {
            $startupWarnings.Add("Could not write isolated preset settings.ini: $($_.Exception.Message)")
        }
    } else {
        try {
            if (Get-Command Backup-LegacySharedSettingsIni -ErrorAction SilentlyContinue) {
                [void](Backup-LegacySharedSettingsIni -SettingsIniPath $sharedSettingsIniPath)
                $usedLegacyIniSwap = $true
            }
            if (Get-Command Write-CleanPresetSettingsIni -ErrorAction SilentlyContinue) {
                [void](Write-CleanPresetSettingsIni -IniPath $sharedSettingsIniPath -PictureUpdates $presetPictureIni -UntestedUpdates $presetUntestedIni)
            } elseif ($presetPictureIni.Count -gt 0 -or $presetUntestedIni.Count -gt 0) {
                [void](Write-SettingsIniAtomic -IniPath $sharedSettingsIniPath -PictureUpdates $presetPictureIni -UntestedUpdates $presetUntestedIni)
            }
            $tuningNotes.Add("SettingsIso=LegacySwap")
        } catch {
            $startupWarnings.Add("Could not prepare legacy isolated settings.ini: $($_.Exception.Message)")
        }
    }
}
if ($Preset -ne "ingame" -and -not [string]::IsNullOrWhiteSpace($OverlayTheme)) {
    $themeClean = $OverlayTheme.Trim().ToLowerInvariant()
    if ($themeClean -notin @("default", "ingame")) {
        $env:LARP_OVERLAY_THEME = $themeClean
        $tuningNotes.Add("Theme=" + $themeClean)
    }
}
function Merge-LarpOwnedIds([string[]]$Sources) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($src in @($Sources)) {
        if ([string]::IsNullOrWhiteSpace($src)) { continue }
        foreach ($tok in ($src -split ',')) {
            $id = $tok.Trim()
            if ([string]::IsNullOrWhiteSpace($id)) { continue }
            if ($id.Equals("none", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($seen.Add($id)) { $out.Add($id) }
        }
    }
    return ($out -join ",")
}

function Test-WideHudResolution([string]$Size) {
    if ([string]::IsNullOrWhiteSpace($Size)) { return $false }
    if ($Size.Trim() -notmatch '^(\d+)x(\d+)$') { return $false }
    $w = [int64]$Matches[1]
    $h = [int64]$Matches[2]
    return ($h -gt 0 -and ($w * 9) -gt ($h * 16) -and ($w * 2160) -le ($h * 16384))
}

function Get-IniKeyValueSimple([string]$FilePath, [string]$KeyName) {
    if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return "" }
    $val = ""
    foreach ($rawLn in (Get-Content -LiteralPath $FilePath -ErrorAction SilentlyContinue)) {
        $tLn = $rawLn.Trim()
        if ([string]::IsNullOrWhiteSpace($tLn) -or $tLn.StartsWith("#") -or $tLn.StartsWith(";") -or $tLn.StartsWith("[")) { continue }
        if ($tLn -match '^([^=]+?)\s*=\s*(.*)$') {
            if ($Matches[1].Trim().Equals($KeyName, [System.StringComparison]::OrdinalIgnoreCase)) {
                $val = ($Matches[2] -replace '\s+[;#].*$', '').Trim().Trim('"').Trim("'")
            }
        }
    }
    return $val
}

$launcherOwnedIds = New-Object System.Collections.Generic.List[string]
if ($UltimateEdition) {
    $launcherOwnedIds.Add("9PN4LLBR8RCH")
    $tuningNotes.Add("UltimateEdition=ON")
}
if ($ViceCityPack) {
    $launcherOwnedIds.Add("9PLVSSH8849X")
    $tuningNotes.Add("ViceCityPack=ON")
}
$mergedOwnedInit = Merge-LarpOwnedIds (@($callerLarpOwned) + $launcherOwnedIds.ToArray())
if ($mergedOwnedInit) {
    $env:LARP_OWNED = $mergedOwnedInit
}
if ($EnableMfgUnlocker -and -not $mfgUnlockerDisabledByOverride) {
    $mfgDll = Join-Path $binDir "mfg\MFGUnlocker.dll"
    if (Test-Path -LiteralPath $mfgDll -PathType Leaf) {
        $env:LARP_MFG_UNLOCKER = "1"
        $env:LARP_MFG_UNLOCKER_DLL = $mfgDll
        $tuningNotes.Add("MFGUnlocker=ON")
    }
} elseif ($EnableMfgUnlocker -and $mfgUnlockerDisabledByOverride) {
    $tuningNotes.Add("MFGUnlocker=OFF (preset override)")
}
# Optional Legacy / NoMesh GPU compatibility overrides (only emitted when user explicitly opts out of fastest defaults;
# zero env vars set on modern GPUs or default Fast mode; user engine-switches.txt / user.env still take precedence).
if ($LegacyBaryMode -eq "exact") {
    $env:LARP_LEGACY_BARY = "exact"
    $tuningNotes.Add("LegacyBary=exact")
}
if ($LegacySkipFarShadows) {
    $env:LARP_SKIP_SHADOW_MESH = "far"
    $tuningNotes.Add("SkipFarShadows=ON")
}
if ($LegacySkipGrass) {
    $env:LARP_LEGACY_SKIP_GRASS = "1"
    $tuningNotes.Add("SkipGrass=ON")
}
if ($LegacyNanScrub) {
    $env:LARP_NAN_SCRUB = "1"
    $tuningNotes.Add("NaNScrub=ON")
}

# Raw Reflections toggle (default on when DLSS + Ray Reconstruction active; LARP_RR_RAW=0 when off)
if ($RawReflections -eq "off") {
    $env:LARP_RR_RAW = "0"
    $tuningNotes.Add("RawReflections=OFF (LARP_RR_RAW=0)")
} elseif ($RawReflections -eq "on") {
    $presetUntestedIni["raw_reflections"] = "on"
    $tuningNotes.Add("RawReflections=ON")
} elseif (Test-Path -LiteralPath $settingsIniPath -PathType Leaf) {
    $rrIniVal = Get-IniKeyValueSimple $settingsIniPath "raw_reflections"
    if ($rrIniVal -match '^(?i)(off|0|false)$') {
        $env:LARP_RR_RAW = "0"
        $tuningNotes.Add("RawReflections=OFF (settings.ini -> LARP_RR_RAW=0)")
    }
}

# 1-click "Steadier sound" toggle (respects custom values via explicit env / engine-switches.txt / user.env)
if ($SteadierSound) {
    $env:LARP_AUDIO_BUFFER_MS = "150"
    $env:LARP_AUDIO_MMCSS = "1"
    $tuningNotes.Add("SteadierSound=ON (150ms + MMCSS)")
}

# Post-crash auto light-DRED (LARP_D3D12_DRED=hw across 3 clean exits; explicit env/diag always wins)
$gpuDetailsStatePath = Join-Path $logsDir "gpu-details-state.json"
$gpuDetailsRemaining = 0
if (-not $NoGpuCrashAuto -and (Test-Path -LiteralPath $gpuDetailsStatePath -PathType Leaf)) {
    try {
        $gdState = (Get-Content -LiteralPath $gpuDetailsStatePath -Raw -ErrorAction Stop) | ConvertFrom-Json
        if ($gdState -and $null -ne $gdState.remainingCleanExits) {
            $gpuDetailsRemaining = [Math]::Max(0, [int]$gdState.remainingCleanExits)
        }
    } catch {}
}
$autoLightDredArmed = $false
if (-not $NoGpuCrashAuto -and -not $isDiag -and $gpuDetailsRemaining -gt 0 -and [string]::IsNullOrWhiteSpace($env:LARP_D3D12_DRED)) {
    $env:LARP_D3D12_DRED = "hw"
    $autoLightDredArmed = $true
    $tuningNotes.Add("AutoLightDRED=hw ($gpuDetailsRemaining clean exit(s) left)")
}

$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$sessionStartUtc = [DateTime]::UtcNow
$logPrefix = if ($isDiag) { "buttercreme-DIAG-$Preset" } elseif ($isLiteDiag) { "buttercreme-LITE-$safeDiagSlug-$Preset" } else { "buttercreme-$Preset" }
$logFile = Join-Path $logsDir ($logPrefix + "-" + $ts + ".log")
$frameCsv = ""
$phaseLog = ""
if ($isDiag) {
    $frameCsv = Join-Path $logsDir ("buttercreme-DIAG-$Preset-$ts-frametimes.csv")
    $env:LARP_FRAME_TIMES_FILE = $frameCsv
} elseif ($isLiteDiag) {
    if ($diagStutter) {
        $frameCsv = Join-Path $logsDir ("buttercreme-LITE-$safeDiagSlug-$Preset-$ts-frametimes.csv")
        $env:LARP_FRAME_TIMES_FILE = $frameCsv
    }
    if ($diagHang) {
        $phaseLog = Join-Path $logsDir ("buttercreme-LITE-$safeDiagSlug-$Preset-$ts-phases.log")
        $env:LARP_PHASE_LOG = $phaseLog
    }
}

# Update-safe user overrides (lowest -> highest):
#   launcher/preset defaults < bin\engine-switches.txt < explicit process env < root\user.env < root\user.ps1
$engineSwitchKeys = New-Object System.Collections.Generic.List[string]
$engineSwitchSkipped = New-Object System.Collections.Generic.List[string]
$engineSwitches = Read-EngineSwitches -TargetBinDir $binDir
foreach ($esWarn in @($engineSwitches.Warnings)) {
    $startupWarnings.Add($esWarn)
}
$overrideHudVars = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
foreach ($esEntry in @($engineSwitches.Entries)) {
    if ($explicitProcessEnv.Contains($esEntry.Key)) {
        $engineSwitchSkipped.Add("$($esEntry.Key) (kept process env)")
        continue
    }
    if ($esEntry.Key -in @("LARP_EXPERIMENTAL_VIRTUAL_HUD", "LARP_HUD_PLACEMENT", "LARP_HUD_SCALE")) {
        [void]$overrideHudVars.Add($esEntry.Key)
    }
    if ($esEntry.Key.Equals("LARP_OWNED", [System.StringComparison]::OrdinalIgnoreCase)) {
        if ($esEntry.IsUnset) {
            if (-not [string]::IsNullOrWhiteSpace($callerLarpOwned)) {
                $engineSwitchSkipped.Add("LARP_OWNED (kept process env)")
                continue
            }
            [Environment]::SetEnvironmentVariable("LARP_OWNED", $null, "Process")
        } else {
            $mergedEsOwned = Merge-LarpOwnedIds @($env:LARP_OWNED, $esEntry.Value)
            [Environment]::SetEnvironmentVariable("LARP_OWNED", $(if ($mergedEsOwned) { $mergedEsOwned } else { $null }), "Process")
        }
    } elseif ($esEntry.IsUnset) {
        [Environment]::SetEnvironmentVariable($esEntry.Key, $null, "Process")
    } else {
        [Environment]::SetEnvironmentVariable($esEntry.Key, $esEntry.Value, "Process")
    }
    $engineSwitchKeys.Add((Format-EngineSwitchDisplay -Key $esEntry.Key -Value $esEntry.Value -IsUnset ([bool]$esEntry.IsUnset)))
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
            if ($k -in @("LARP_EXPERIMENTAL_VIRTUAL_HUD", "LARP_HUD_PLACEMENT", "LARP_HUD_SCALE")) {
                [void]$overrideHudVars.Add($k)
            }
            if ([string]::IsNullOrEmpty($v)) {
                [Environment]::SetEnvironmentVariable($k, $null, "Process")
                $userEnvKeys.Add("$k=<unset>")
            } elseif ($k.Equals("LARP_OWNED", [System.StringComparison]::OrdinalIgnoreCase)) {
                $mergedUeOwned = Merge-LarpOwnedIds @($env:LARP_OWNED, $v)
                [Environment]::SetEnvironmentVariable("LARP_OWNED", $(if ($mergedUeOwned) { $mergedUeOwned } else { $null }), "Process")
                $userEnvKeys.Add("LARP_OWNED=<set>")
            } else {
                [Environment]::SetEnvironmentVariable($k, $v, "Process")
                $userEnvKeys.Add("$k=$v")
            }
        }
    }
}

# Ultrawide native edge HUD wiring (`57-larp-more-better` PR #53 `eec6872` / PR #28 `354c6f0`).
# Enabled only on supported >16:9 resolutions (virtual width <= 16384 at 2160p height) outside Series S.
if ($UltrawideEdgeHud) {
    $isSeriesSProfile = ($consoleArg -eq "series-s")
    if ($Preset -eq "ingame") {
        $msConsole = Get-IniKeyValueSimple (Join-Path $dataDir "7952987A\menu_style.ini") "console"
        if ($msConsole.Equals("series-s", [System.StringComparison]::OrdinalIgnoreCase)) { $isSeriesSProfile = $true }
    }
    $hudOutputSize = $env:LARP_RESOLUTION
    if ([string]::IsNullOrWhiteSpace($hudOutputSize)) {
        $hudOutputSize = Get-IniKeyValueSimple $settingsIniPath "resolution"
    }
    if (-not $isSeriesSProfile -and (Test-WideHudResolution $hudOutputSize)) {
        if (-not $overrideHudVars.Contains("LARP_EXPERIMENTAL_VIRTUAL_HUD")) { $env:LARP_EXPERIMENTAL_VIRTUAL_HUD = "1" }
        if (-not $overrideHudVars.Contains("LARP_HUD_PLACEMENT")) { $env:LARP_HUD_PLACEMENT = "screen edges" }
        if (-not $overrideHudVars.Contains("LARP_HUD_SCALE")) { $env:LARP_HUD_SCALE = "100%" }
        $tuningNotes.Add("UltrawideHUD=edges ($($hudOutputSize.Trim()))")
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

# Warn if settings.ini enables HDR alongside Fullscreen window mode (`47-clancy-larp ac3c445`, #1014)
try {
    if (Test-Path -LiteralPath $settingsIniPath -PathType Leaf) {
        $hdrIniVal = ""
        $winModeIniVal = ""
        $dispModeIniVal = ""
        $fsIniVal = ""
        foreach ($rawIniLn in (Get-Content -LiteralPath $settingsIniPath -ErrorAction SilentlyContinue)) {
            $tLn = $rawIniLn.Trim()
            if ([string]::IsNullOrWhiteSpace($tLn) -or $tLn.StartsWith("#") -or $tLn.StartsWith(";") -or $tLn.StartsWith("[")) { continue }
            if ($tLn -match '^([^=]+?)\s*=\s*(.*)$') {
                $ik = $Matches[1].Trim().ToLowerInvariant()
                $iv = ($Matches[2] -replace '\s+[;#].*$', '').Trim().Trim('"').Trim("'")
                switch ($ik) {
                    "hdr"          { $hdrIniVal = $iv }
                    "window_mode"  { $winModeIniVal = $iv }
                    "display_mode" { $dispModeIniVal = $iv }
                    "fullscreen"   { $fsIniVal = $iv }
                }
            }
        }
        if ($hdrIniVal -match '^(?i)(on|1|true)$') {
            $fsSrc = ""
            if ($winModeIniVal -match '^(?i)(fullscreen|exclusive)$') { $fsSrc = "settings.ini window_mode=$winModeIniVal" }
            elseif ($dispModeIniVal -match '^(?i)(fullscreen|exclusive)$') { $fsSrc = "settings.ini display_mode=$dispModeIniVal" }
            elseif ($fsIniVal -match '^(?i)(on|1|true)$') { $fsSrc = "settings.ini fullscreen=$fsIniVal" }
            else {
                $msIniPath = Join-Path $dataDir "7952987A\menu_style.ini"
                if (Test-Path -LiteralPath $msIniPath -PathType Leaf) {
                    foreach ($ml in (Get-Content -LiteralPath $msIniPath -ErrorAction SilentlyContinue)) {
                        if ($ml.Trim() -match '^(?i)display_mode\s*=\s*(fullscreen|exclusive)(?:\s|$|[;#])') {
                            $fsSrc = "menu_style.ini display_mode=$($Matches[1])"
                        }
                    }
                }
                if (-not $fsSrc -and [string]$env:LARP_DISPLAY_MODE -match '^(?i)\s*(fullscreen|exclusive)\s*$') {
                    $fsSrc = "LARP_DISPLAY_MODE=$($Matches[1])"
                }
            }
            if ($fsSrc) {
                $startupWarnings.Add("HDR is enabled in settings.ini (hdr=$hdrIniVal) with Fullscreen mode ($fsSrc) - this can hang startup; switch to Borderless or disable HDR if it fails to start.")
            }
        }
    }
} catch {}

# Apply automatic High-Performance GPU pin AFTER overrides so LARP_DEDICATED_GPU=0 or LARP_ADAPTER=default skips it
if ($SetHighPerfGpu) {
    $dedGpuOff = ($env:LARP_DEDICATED_GPU -eq "0") -or ([string]$env:LARP_ADAPTER).Trim().Equals("default", [System.StringComparison]::OrdinalIgnoreCase)
    if ($dedGpuOff) {
        $tuningNotes.Add("HighPerfGpu=SKIPPED (LARP_DEDICATED_GPU/LARP_ADAPTER override)")
    } elseif (-not $NoLaunch) {
        try {
            $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
            if (-not (Test-Path -LiteralPath $regPath)) {
                New-Item -Path $regPath -Force | Out-Null
            }
            foreach ($candExe in @((Join-Path $binDir "ButterCream.exe"), (Join-Path $binDir "ButterCream-diag.exe"), (Join-Path $binDir "larp.exe"), (Join-Path $binDir "larp-diag.exe"))) {
                if (-not (Test-Path -LiteralPath $candExe -PathType Leaf)) { continue }
                $currentVal = (Get-ItemProperty -LiteralPath $regPath -Name $candExe -ErrorAction SilentlyContinue).$candExe
                if ($currentVal -ne "GpuPreference=2;") {
                    Set-ItemProperty -LiteralPath $regPath -Name $candExe -Value "GpuPreference=2;" -Type String
                }
            }
        } catch {}
    }
}

# Reflect effective Fast Mode (LARP_AUTO_PRECOMPILE=0 or legacy LARP_FAST_PLAY=1) and LARP_WARM state after overrides
$effFastPlay = ($env:LARP_FAST_PLAY -eq "1") -or ($env:LARP_AUTO_PRECOMPILE -match '^(?i)(0|false|off|no|skip)$') -or ($PipelineMode -eq "fast")
if ([string]::IsNullOrWhiteSpace($env:LARP_WARM)) {
    $usedPipeFile = Join-Path $cacheDir "pipelines\used-pipelines.txt"
    $hasUsedPipes = (Test-Path -LiteralPath $usedPipeFile -PathType Leaf) -and ((Get-Item -LiteralPath $usedPipeFile -ErrorAction SilentlyContinue).Length -gt 0)
    if ($WarmMode -eq "used_only" -and $hasUsedPipes) {
        $env:LARP_WARM = "used_only"
    } elseif ($WarmMode -eq "all") {
        $env:LARP_WARM = "all"
    } elseif ($WarmMode -eq "auto") {
        $env:LARP_WARM = "auto"
    }
}
$effWarmLabel = if (-not [string]::IsNullOrWhiteSpace($env:LARP_WARM)) { $env:LARP_WARM } else { "all (default)" }
if ($PipelineMode -eq "fast") {
    if ($env:LARP_AUTO_PRECOMPILE -match '^(?i)(1|true|on|yes|used|used_only|all|full)$') {
        $pipelineSummary = "Pre-compile at boot (Fast Mode overridden by LARP_AUTO_PRECOMPILE=$($env:LARP_AUTO_PRECOMPILE); LARP_WARM=$effWarmLabel)"
        $effFastPlay = $false
    } else {
        $pipelineSummary = "Fast Mode - skips auto-precompile on launch (LARP_WARM=$effWarmLabel)"
    }
} elseif ($effFastPlay) {
    $pipelineSummary = "Fast Mode (enabled via override; LARP_WARM=$effWarmLabel)"
} else {
    if ($env:LARP_WARM -eq "used_only") {
        $pipelineSummary = "Pre-compile at boot - Used Only (LARP_WARM=used_only, matches --used-only precompile)"
    } else {
        $pipelineSummary = "Pre-compile at boot - Full Catalog (LARP_WARM=$effWarmLabel)"
    }
}

# Read installed build metadata for traceable logs / PDB lookup
$buildMetaText = "local"
$installedFile = Join-Path $binDir "installed-builds.json"
if ($customBuildActive) {
    $cbParts = New-Object System.Collections.Generic.List[string]
    if ($customBuildMeta) {
        if ($customBuildMeta.PSObject.Properties['version'] -and $customBuildMeta.version) { $cbParts.Add("ver=$($customBuildMeta.version)") }
        if ($customBuildMeta.PSObject.Properties['gitSha'] -and $customBuildMeta.gitSha) { $cbParts.Add("sha=$($customBuildMeta.gitSha)") }
    }
    $cbTag = if ($cbParts.Count -gt 0) { " " + ($cbParts -join " ") } else { "" }
    $buildMetaText = "CUSTOM ($larpExe$cbTag)"
} elseif (Test-Path -LiteralPath $installedFile -PathType Leaf) {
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

$chanBanner = if ($isDiag) { "DIAGNOSTIC (Debug/Profiling Only)" } elseif ($isLiteDiag) { "Normal + Lite Diagnostics ($normDiagProfile)" } else { "Normal (Release)" }
try {
    $Host.UI.RawUI.WindowTitle = if ($isDiag) {
        "ButterCream [$Channel] - $presetTitle"
    } elseif ($isLiteDiag) {
        "ButterCream [LiteDiag:$normDiagProfile] - $presetTitle"
    } else {
        "ButterCream - $presetTitle"
    }
} catch {}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = $null
if (-not $NoLaunch) {
    $writer = New-Object System.IO.StreamWriter($logFile, $false, $utf8NoBom)
    $writer.AutoFlush = $true
}

function Write-Both([string]$Line, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    Write-Host $Line -ForegroundColor $Color
    if ($writer) { $writer.WriteLine($Line) }
}

Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both ("  ButterCream | $chanBanner | " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz")) $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both "======================================================================" $(if ($isDiag) { [ConsoleColor]::Magenta } else { [ConsoleColor]::Yellow })
Write-Both ("  Build  : " + $buildMetaText + " (" + $exeName + ")") White
Write-Both ("  Preset : " + $presetTitle) White
Write-Both ("  Mode   : " + $presetSummary) Gray
if ($tuningNotes.Count -gt 0) {
    Write-Both ("  Tuning : " + ($tuningNotes -join " | ")) Magenta
}
if ($rx9000LogNote) {
    Write-Both ("  [RX9000] " + $rx9000LogNote) Yellow
}
if ($engineSwitchKeys.Count -gt 0) {
    Write-Both ("  engine-switches.txt: " + ($engineSwitchKeys -join ", ")) DarkYellow
}
if ($engineSwitchSkipped.Count -gt 0) {
    Write-Both ("  engine-switches.txt (skipped): " + ($engineSwitchSkipped -join ", ")) DarkGray
}
if ($userEnvKeys.Count -gt 0) {
    Write-Both ("  user.env: " + ($userEnvKeys -join ", ")) DarkYellow
}
if ($userPs1Applied) {
    Write-Both "  user.ps1: applied custom PowerShell overrides" DarkYellow
} elseif ($userPs1Err) {
    Write-Both ("  [WARN] user.ps1 error: " + $userPs1Err) Yellow
}
Write-Both ("  Shaders: " + $pipelineSummary) $(if ($effFastPlay) { [ConsoleColor]::Yellow } else { [ConsoleColor]::Gray })
Write-Both ("  Game   : " + $gameExe) Gray
Write-Both ("  Data   : " + $dataDir) Gray
Write-Both ("  Cache  : " + $cacheDir) Gray
Write-Both ("  Log    : " + $logFile) Gray
if ($isDiag) {
    $dCard = if ($null -ne $env:LARP_CARD_TIMES) { $env:LARP_CARD_TIMES } else { "<unset>" }
    $dHitch = if ($null -ne $env:LARP_HITCH_MS) { $env:LARP_HITCH_MS } else { "<unset>" }
    $dMem = if ($null -ne $env:LARP_MEM_MAP) { $env:LARP_MEM_MAP } else { "<unset>" }
    $dOv = if ($null -ne $env:LARP_PERF_OVERLAY) { $env:LARP_PERF_OVERLAY } else { "<unset>" }
    Write-Both "  Diag   : LARP_CARD_TIMES=$dCard | LARP_HITCH_MS=$dHitch | LARP_MEM_MAP=$dMem | LARP_PERF_OVERLAY=$dOv" Yellow
    Write-Both "  Note   : DIAGNOSTIC BUILD (~35-45% CPU overhead vs Normal). For debugging/profiling only." Yellow
} elseif ($isLiteDiag) {
    $ldParts = New-Object System.Collections.Generic.List[string]
    $ldParts.Add("profile=$normDiagProfile")
    if ($env:LARP_LITE_DIAG) { $ldParts.Add("LARP_LITE_DIAG=$($env:LARP_LITE_DIAG)") }
    if ($env:LARP_HITCH_MS) { $ldParts.Add("LARP_HITCH_MS=$($env:LARP_HITCH_MS)") }
    if ($env:LARP_CARD_TIMES) { $ldParts.Add("LARP_CARD_TIMES=$($env:LARP_CARD_TIMES)") }
    if ($env:LARP_D3D12_DRED) { $ldParts.Add("LARP_D3D12_DRED=$($env:LARP_D3D12_DRED)") }
    if ($env:LARP_D3D12_DEBUG) { $ldParts.Add("LARP_D3D12_DEBUG=$($env:LARP_D3D12_DEBUG)") }
    if ($env:LARP_SYNC_LOG) { $ldParts.Add("LARP_SYNC_LOG=$($env:LARP_SYNC_LOG)") }
    if ($env:LARP_CRASH_DUMP) { $ldParts.Add("LARP_CRASH_DUMP=$($env:LARP_CRASH_DUMP)") }
    if ($env:LARP_FRAME_TIMES_FILE) { $ldParts.Add("CSV=on") }
    if ($env:LARP_PHASE_LOG) { $ldParts.Add("PHASE_LOG=on") }
    Write-Both ("  LiteDiag: " + ($ldParts -join " | ")) Yellow
    Write-Both "  Note   : Running Normal release ($exeName) with lightweight opt-in diagnostic flags (no extra download)." Yellow
}
$keysBanner = "  Keys   : F9 = Perf Overlay | F10 = Settings Menu | F7 = First Person"
if ($viperTrainerHint) { $keysBanner += " | Start+Select (F4/M) = VIper Trainer" }
Write-Both $keysBanner Yellow
if ($effFastPlay) {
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

$sessionStartUtc = [DateTime]::UtcNow
function Format-LaunchExceptionMessage([string]$RawMessage) {
    if ([string]::IsNullOrWhiteSpace($RawMessage)) { return "" }
    $m = $RawMessage.Trim()
    # Fix PowerShell 5.1 glued 'fileAt C:\...' wording & keep the primary error line clean
    $m = $m -replace '\r?\n[\s\S]*$', ''
    $m = $m -replace '(?<=[A-Za-z0-9.!?])At\s+(?=[A-Za-z]:\\)', ' - At '
    return $m.Trim()
}

function Test-IsAppControlBlockMessage([string]$Message) {
    if ([string]::IsNullOrWhiteSpace($Message)) { return $false }
    return ($Message -match '(?i)(application control policy|smart app control|device guard|app\s*locker|0x800711c7|\b4551\b)')
}

$exitCode = 0
try {
    $runArgs = @("run", $gameExe, "--execute")
    if (-not [string]::IsNullOrWhiteSpace($consoleArg)) {
        $runArgs += @("--console", $consoleArg)
    }
    # Pass --no-precompile only to builds supporting LARP_AUTO_PRECOMPILE (zero clap errors or stamp drift on older rollbacks).
    $wantSkipAutoPc = ($SkipAutoPrecompile -or $effFastPlay -or $isDiag -or $isLiteDiag -or $LauncherManaged)
    if ($wantSkipAutoPc -and (Get-Command Test-ExeSupportsAutoPrecompile -ErrorAction SilentlyContinue) -and (Test-ExeSupportsAutoPrecompile $larpExe)) {
        if ($runArgs -notcontains "--no-precompile") {
            $runArgs += "--no-precompile"
        }
    }
    if ($ExtraArgs) {
        $runArgs += $ExtraArgs
    }

    if ($NoLaunch) {
        $larpVars = Get-ChildItem Env:LARP_* -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }
        $viperVars = Get-ChildItem Env:VIPER_* -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" }
        $iniPairs = New-Object System.Collections.Generic.List[string]
        foreach ($k in ($presetPictureIni.Keys | Sort-Object)) { $iniPairs.Add("picture.$k=$($presetPictureIni[$k])") }
        foreach ($k in ($presetUntestedIni.Keys | Sort-Object)) { $iniPairs.Add("untested.$k=$($presetUntestedIni[$k])") }
        Write-Both ("DRYRUN_EXE=" + $larpExe) White
        Write-Both ("DRYRUN_CUSTOM_BUILD=" + $(if ($customBuildActive) { "1" } else { "0" })) Gray
        Write-Both ("DRYRUN_D3D12_CORE=" + $d3d12Core) Gray
        Write-Both ("DRYRUN_ARGS=" + ($runArgs -join " ")) White
        Write-Both ("DRYRUN_ENV=" + ($larpVars -join ";")) Gray
        Write-Both ("DRYRUN_VIPER_ENV=" + ($viperVars -join ";")) Gray
        Write-Both ("DRYRUN_SETTINGS_INI=" + ($iniPairs -join ";")) Gray
        Write-Both ("DRYRUN_SETTINGS_PATH=" + [string]$env:LARP_SETTINGS_PATH) Gray
        $exitCode = 0
    } else {
        # Ensure native stderr (INFO/WARN tracing from larp.exe) never triggers a
        # terminating NativeCommandError under 2>&1 redirection (GH #16).
        # Also catch PowerShell invocation errors (missing/quarantined/corrupt/blocked exe)
        # so run-game.ps1 never exits silently with code 0 and hides the error.
        $ErrorActionPreference = "Continue"
        do {
            if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf)) {
                Write-Both ("[ERROR] Failed to launch $exeName ($larpExe): file disappeared before launch.") Red
                Write-Both "        Possible cause: Windows Defender/antivirus quarantined it, or an update removed it. Reinstall in Versions & Download..." Yellow
                $exitCode = 1
                break
            }
            $global:LASTEXITCODE = $null
            $launchErrMsg = ""
            try {
                if (-not ("ButterCream.PipePump" -as [type])) {
                    Add-Type -TypeDefinition @"
using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

namespace ButterCream {
    public static class PipePump {
        private const int JobObjectExtendedLimitInformation = 9;
        private const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x00002000u;

        [StructLayout(LayoutKind.Sequential)]
        private struct JOBOBJECT_BASIC_LIMIT_INFORMATION {
            public long PerProcessUserTimeLimit;
            public long PerJobUserTimeLimit;
            public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize;
            public UIntPtr MaximumWorkingSetSize;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint PriorityClass;
            public uint SchedulingClass;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct IO_COUNTERS {
            public ulong ReadOperationCount;
            public ulong WriteOperationCount;
            public ulong OtherOperationCount;
            public ulong ReadTransferCount;
            public ulong WriteTransferCount;
            public ulong OtherTransferCount;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
            public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation;
            public IO_COUNTERS IoInfo;
            public UIntPtr ProcessMemoryLimit;
            public UIntPtr JobMemoryLimit;
            public UIntPtr PeakProcessMemoryUsed;
            public UIntPtr PeakJobMemoryUsed;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateJobObjectW(IntPtr lpJobAttributes, string lpName);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool SetInformationJobObject(IntPtr hJob, int JobObjectInfoClass, IntPtr lpJobObjectInfo, uint cbJobObjectInfoLength);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool AssignProcessToJobObject(IntPtr hJob, IntPtr hProcess);

        [DllImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool CloseHandle(IntPtr hObject);

        public static int ExtendedLimitInfoStructSize() {
            return Marshal.SizeOf(typeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION));
        }

        public static bool TryAttachKillOnCloseJob(IntPtr processHandle, out IntPtr jobHandle, out string warning) {
            jobHandle = IntPtr.Zero;
            warning = "";
            if (processHandle == IntPtr.Zero) {
                warning = "invalid process handle";
                return false;
            }
            IntPtr hJob = CreateJobObjectW(IntPtr.Zero, null);
            if (hJob == IntPtr.Zero) {
                warning = "CreateJobObjectW failed (win32=" + Marshal.GetLastWin32Error() + ")";
                return false;
            }
            IntPtr infoPtr = IntPtr.Zero;
            try {
                var info = new JOBOBJECT_EXTENDED_LIMIT_INFORMATION();
                info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
                int size = Marshal.SizeOf(typeof(JOBOBJECT_EXTENDED_LIMIT_INFORMATION));
                infoPtr = Marshal.AllocHGlobal(size);
                Marshal.StructureToPtr(info, infoPtr, false);
                if (!SetInformationJobObject(hJob, JobObjectExtendedLimitInformation, infoPtr, (uint)size)) {
                    warning = "SetInformationJobObject failed (win32=" + Marshal.GetLastWin32Error() + ")";
                    CloseHandle(hJob);
                    return false;
                }
                if (!AssignProcessToJobObject(hJob, processHandle)) {
                    warning = "AssignProcessToJobObject failed (win32=" + Marshal.GetLastWin32Error() + ")";
                    CloseHandle(hJob);
                    return false;
                }
                jobHandle = hJob;
                return true;
            } catch (Exception ex) {
                warning = ex.Message;
                try { CloseHandle(hJob); } catch { }
                return false;
            } finally {
                if (infoPtr != IntPtr.Zero) Marshal.FreeHGlobal(infoPtr);
            }
        }

        public static void ReleaseJobHandle(IntPtr jobHandle) {
            if (jobHandle != IntPtr.Zero) {
                try { CloseHandle(jobHandle); } catch { }
            }
        }

        public static string QuoteArg(string arg) {
            if (arg == null) return "\"\"";
            if (arg.Length > 0 && arg.IndexOfAny(new char[] { ' ', '\t', '\n', '\v', '"' }) < 0) return arg;
            var sb = new StringBuilder(arg.Length + 2);
            sb.Append('"');
            int backslashes = 0;
            for (int i = 0; i < arg.Length; i++) {
                char c = arg[i];
                if (c == '\\') {
                    backslashes++;
                } else if (c == '"') {
                    sb.Append('\\', backslashes * 2 + 1);
                    sb.Append('"');
                    backslashes = 0;
                } else {
                    if (backslashes > 0) {
                        sb.Append('\\', backslashes);
                        backslashes = 0;
                    }
                    sb.Append(c);
                }
            }
            if (backslashes > 0) sb.Append('\\', backslashes * 2);
            sb.Append('"');
            return sb.ToString();
        }

        public static string JoinArgs(string[] args) {
            if (args == null || args.Length == 0) return "";
            var parts = new string[args.Length];
            for (int i = 0; i < args.Length; i++) parts[i] = QuoteArg(args[i]);
            return string.Join(" ", parts);
        }

        // Pumps stdout/stderr on dedicated .NET threads straight into a buffered log writer
        // and a bounded console-mirror queue so PowerShell 5.1 GC, per-line AutoFlush, or
        // Windows Console QuickEdit pauses can never stall larp.exe even with LARP_SYNC_LOG=1.
        public static int Run(string exePath, string[] args, string workingDir, StreamWriter logWriter) {
            var psi = new ProcessStartInfo {
                FileName = exePath,
                Arguments = JoinArgs(args),
                WorkingDirectory = string.IsNullOrEmpty(workingDir) ? Environment.CurrentDirectory : workingDir,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8,
                CreateNoWindow = false
            };

            var logLock = new object();
            var consoleQueue = new ConcurrentQueue<string>();
            int queued = 0;
            const int MaxConsoleQueue = 4096;
            bool done = false;
            var consoleWake = new AutoResetEvent(false);

            Action<StreamReader> pumpReader = delegate(StreamReader reader) {
                try {
                    string line;
                    while ((line = reader.ReadLine()) != null) {
                        if (logWriter != null) {
                            lock (logLock) {
                                logWriter.WriteLine(line);
                            }
                        }
                        if (Interlocked.Increment(ref queued) <= MaxConsoleQueue) {
                            consoleQueue.Enqueue(line);
                            consoleWake.Set();
                        } else {
                            Interlocked.Decrement(ref queued);
                        }
                    }
                } catch { }
            };

            bool prevAutoFlush = logWriter != null && logWriter.AutoFlush;
            if (logWriter != null) {
                lock (logLock) { logWriter.AutoFlush = false; }
            }

            Thread consoleThread = new Thread(delegate() {
                var sw = Stopwatch.StartNew();
                while (true) {
                    string line;
                    int drained = 0;
                    while (consoleQueue.TryDequeue(out line)) {
                        Interlocked.Decrement(ref queued);
                        try { Console.Out.WriteLine(line); } catch { }
                        if (++drained >= 256) break;
                    }
                    if (logWriter != null && sw.ElapsedMilliseconds >= 250) {
                        lock (logLock) {
                            try { logWriter.Flush(); } catch { }
                        }
                        sw.Restart();
                    }
                    if (Volatile.Read(ref done) && consoleQueue.IsEmpty) break;
                    if (consoleQueue.IsEmpty) consoleWake.WaitOne(100);
                }
            });
            consoleThread.IsBackground = true;
            consoleThread.Start();

            int code;
            IntPtr jobHandle = IntPtr.Zero;
            try {
                using (var proc = new Process { StartInfo = psi }) {
                    proc.Start();
                    try {
                        if (!proc.HasExited) {
                            string jobWarn;
                            if (!TryAttachKillOnCloseJob(proc.Handle, out jobHandle, out jobWarn) && !string.IsNullOrEmpty(jobWarn)) {
                                string msg = "[WARN] Win32 Job Object containment unavailable (non-fatal): " + jobWarn;
                                if (logWriter != null) {
                                    lock (logLock) {
                                        try { logWriter.WriteLine(msg); } catch { }
                                    }
                                }
                                if (Interlocked.Increment(ref queued) <= MaxConsoleQueue) {
                                    consoleQueue.Enqueue(msg);
                                    consoleWake.Set();
                                } else {
                                    Interlocked.Decrement(ref queued);
                                }
                            }
                        }
                    } catch (Exception ex) {
                        string msg = "[WARN] Win32 Job Object containment skipped (non-fatal): " + ex.Message;
                        if (logWriter != null) {
                            lock (logLock) {
                                try { logWriter.WriteLine(msg); } catch { }
                            }
                        }
                    }
                    var tOut = new Thread(delegate() { pumpReader(proc.StandardOutput); }) { IsBackground = true };
                    var tErr = new Thread(delegate() { pumpReader(proc.StandardError); }) { IsBackground = true };
                    tOut.Start();
                    tErr.Start();
                    proc.WaitForExit();
                    tOut.Join();
                    tErr.Join();
                    code = proc.ExitCode;
                }
            } finally {
                ReleaseJobHandle(jobHandle);
                jobHandle = IntPtr.Zero;
                Volatile.Write(ref done, true);
                consoleWake.Set();
                consoleThread.Join(2000);
                consoleWake.Dispose();
                if (logWriter != null) {
                    lock (logLock) {
                        try { logWriter.Flush(); } catch { }
                        logWriter.AutoFlush = prevAutoFlush;
                    }
                }
            }
            return code;
        }
    }
}
"@
                }
                $workDir = (Get-Location).Path
                $exitCode = [ButterCream.PipePump]::Run($larpExe, [string[]]$runArgs, $workDir, $writer)
                $global:LASTEXITCODE = $exitCode
            } catch {
                $launchErrMsg = Format-LaunchExceptionMessage $_.Exception.Message
                Write-Both ("[ERROR] Failed to launch $exeName ($larpExe): $launchErrMsg") Red
                if (Test-IsAppControlBlockMessage $launchErrMsg) {
                    Write-Both "        Cause: Windows Smart App Control (or WDAC/AppLocker) blocked this unsigned build." Yellow
                    Write-Both "        Fix  : Check Windows Security -> App & browser control -> Smart App Control (no per-folder exclusions; turning it Off is system-wide and may require a Windows reset to re-enable)." Yellow
                } else {
                    Write-Both "        Possible cause: Windows Defender/antivirus quarantined or blocked it, Smart App Control refused it, or the file is missing/corrupted." Yellow
                }
                $exitCode = if ($null -ne $LASTEXITCODE -and [int]$LASTEXITCODE -ne 0) { [int]$LASTEXITCODE } else { 1 }
            }
            if ($exitCode -eq 82) {
                Write-Both "" Gray
                Write-Both "  [Restart] Seamless restart requested by F10 menu (exit 82) - relaunching..." Yellow
                Start-Sleep -Milliseconds 400
            }
        } while ($exitCode -eq 82)
    }
} finally {
    if (-not $NoLaunch) {
        if ($usedLegacyIniSwap -and (Get-Command Restore-LegacySharedSettingsIni -ErrorAction SilentlyContinue)) {
            try { [void](Restore-LegacySharedSettingsIni -SettingsIniPath $sharedSettingsIniPath) } catch {}
        }
        if ($Preset -ne "ingame" -and $f10SyncPath -and (Test-Path -LiteralPath $f10SyncPath -PathType Leaf)) {
            try {
                if (Get-Command ConvertFrom-F10SyncFile -ErrorAction SilentlyContinue) {
                    $parsedSync = ConvertFrom-F10SyncFile -SyncFilePath $f10SyncPath
                    if ($parsedSync.Ok) {
                        if (-not [string]::IsNullOrWhiteSpace($CustomPresetId)) {
                            $cpRes = Apply-F10SyncToCustomPreset -RootDir $rootDir -CustomPresetId $CustomPresetId -ChangesDict $parsedSync.Changes
                            if ($parsedSync.Globals.Count -gt 0) {
                                [void](Merge-F10SyncIntoPending -DataDir $dataDir -PresetId $Preset -CustomPresetId $CustomPresetId -ParsedGlobals $parsedSync.Globals)
                            }
                            if ($cpRes.Ok -and $cpRes.AppliedCount -gt 0) {
                                Write-Both ("[F10 Sync] Saved $($cpRes.AppliedCount) in-game F10 change(s) to custom preset '$($cpRes.PresetName)'.") Cyan
                            }
                        } elseif ($F10SyncMode -eq "auto") {
                            if ($parsedSync.Globals.Count -gt 0) {
                                [void](Merge-F10SyncIntoPending -DataDir $dataDir -PresetId $Preset -ParsedGlobals $parsedSync.Globals)
                            }
                            $forkChk = Get-F10PresetForkDiffs -BasePresetId $Preset -ChangesDict $parsedSync.Changes
                            if ($forkChk.Diffs.Count -gt 0) {
                                $baseFriendly = if (Get-Command Get-StandardPresetDisplayName -ErrorAction SilentlyContinue) { Get-StandardPresetDisplayName $Preset } else { $Preset }
                                $autoNm = Get-NextCustomPresetName -RootDir $rootDir -BaseName $baseFriendly
                                $newCp = New-CustomPreset -RootDir $rootDir -Name $autoNm -BasePreset $Preset -Overrides $forkChk.Filtered
                                if ($newCp.Ok) {
                                    Write-Both ("[F10 Sync] Auto-created custom preset '$($newCp.Preset.name)' from $($forkChk.Diffs.Count) F10 change(s) (standard '$baseFriendly' unchanged).") Cyan
                                }
                            }
                        } else {
                            $queued = Merge-F10SyncIntoPending -DataDir $dataDir -PresetId $Preset -ParsedGlobals $parsedSync.Globals -ParsedChanges $parsedSync.Changes
                            if ($queued -gt 0) {
                                Write-Both ("[F10 Sync] Queued $queued in-game F10 change(s) for '$Preset' (kept for re-launch; next Launcher open lets you save as Custom or Discard).") Cyan
                            }
                        }
                    }
                }
            } catch {}
            Remove-Item -LiteralPath $f10SyncPath -Force -ErrorAction SilentlyContinue
        }
    }
    if ($writer) {
        $writer.Flush()
        $writer.Dispose()
    }
    Release-StartMutex
}

if ($NoLaunch) {
    if (Test-Path -LiteralPath $logFile -PathType Leaf) {
        Remove-Item -LiteralPath $logFile -Force -ErrorAction SilentlyContinue
    }
    exit 0
}

Write-Host ""
Write-Host "Session log saved to: $logFile" -ForegroundColor Yellow
$effFrameCsv = $env:LARP_FRAME_TIMES_FILE
if (($isDiag -or $isLiteDiag) -and $effFrameCsv -and (Test-Path -LiteralPath $effFrameCsv -PathType Leaf)) {
    Write-Host "Frametime CSV saved to: $effFrameCsv" -ForegroundColor Yellow
}
$effPhaseLog = $env:LARP_PHASE_LOG
if ($isLiteDiag -and $effPhaseLog -and (Test-Path -LiteralPath $effPhaseLog -PathType Leaf)) {
    Write-Host "Phase log saved to: $effPhaseLog" -ForegroundColor Yellow
}

function Strip-BreakpadNoiseLines([string[]]$Lines) {
    if (-not $Lines -or $Lines.Count -eq 0) { return @() }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($ln in $Lines) {
        if ($null -eq $ln) { continue }
        $s = [string]$ln
        if ($s -match '(?i)^\s*BacktraceBreakpad:') { continue }
        $out.Add($s)
    }
    return @($out.ToArray())
}

function Get-FirstDxgiHresult([string[]]$Lines) {
    $map = @{
        "0x887A0001" = "DXGI_ERROR_INVALID_CALL (invalid API call or resource state)"
        "0x887A0002" = "DXGI_ERROR_NOT_FOUND (requested display/adapter output not found)"
        "0x887A0004" = "DXGI_ERROR_UNSUPPORTED (requested feature unsupported on GPU/driver)"
        "0x887A0005" = "DXGI_ERROR_DEVICE_REMOVED (GPU stopped responding or driver reset)"
        "0x887A0006" = "DXGI_ERROR_DEVICE_HUNG (GPU command batch timed out / Windows TDR)"
        "0x887A0007" = "DXGI_ERROR_DEVICE_RESET (driver recovered after bad command)"
        "0x887A0020" = "DXGI_ERROR_DRIVER_INTERNAL_ERROR (GPU driver internal fault)"
        "0x887A0022" = "DXGI_ERROR_NOT_CURRENTLY_AVAILABLE (resource busy or display mode locked)"
        "0x887A002B" = "DXGI_ERROR_ACCESS_DENIED (fullscreen/capture denied by OS or overlay)"
    }
    foreach ($ln in @($Lines)) {
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        if ($ln -match '(?i)(0x887a00[0-9a-f]{2})') {
            $norm = "0x" + $Matches[1].Substring(2).ToUpperInvariant()
            $desc = if ($map.ContainsKey($norm)) { $map[$norm] } else { "DXGI error $norm" }
            return [PSCustomObject]@{ Code = $norm; Description = $desc; Line = ([string]$ln).Trim() }
        }
    }
    return $null
}

function Test-KnownGameExeHash([string]$ExePath, [string[]]$KnownHashes = @()) {
    if ([string]::IsNullOrWhiteSpace($ExePath) -or -not (Test-Path -LiteralPath $ExePath -PathType Leaf)) {
        return [PSCustomObject]@{ Checked = $false; Status = "missing"; Sha256 = ""; Warning = "" }
    }
    try {
        $fi = Get-Item -LiteralPath $ExePath -ErrorAction Stop
        if ($fi.Length -lt 1048576) {
            return [PSCustomObject]@{ Checked = $false; Status = "stub"; Sha256 = ""; Warning = "" }
        }
        $sha = (Get-FileHash -LiteralPath $ExePath -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
        if (-not $KnownHashes -or $KnownHashes.Count -eq 0) {
            return [PSCustomObject]@{ Checked = $true; Status = "unlisted"; Sha256 = $sha; Warning = "" }
        }
        $normKnown = @($KnownHashes | ForEach-Object { ([string]$_).Trim().ToLowerInvariant() } | Where-Object { $_ -match '^[0-9a-f]{64}$' })
        if ($normKnown.Count -gt 0 -and $normKnown -notcontains $sha) {
            return [PSCustomObject]@{
                Checked = $true
                Status  = "unknown"
                Sha256  = $sha
                Warning = "Unrecognized game_scarlett_master.exe SHA-256 ($($sha.Substring(0, 12))...). Expected retail v1.0.2.1; mismatched versions can cause assert crashes."
            }
        }
        return [PSCustomObject]@{ Checked = $true; Status = "match"; Sha256 = $sha; Warning = "" }
    } catch {
        return [PSCustomObject]@{ Checked = $false; Status = "error"; Sha256 = ""; Warning = "" }
    }
}

function Test-CrashReporterBreakpoint([string]$Line) {
    if ([string]::IsNullOrWhiteSpace($Line)) { return $false }
    return ($Line.Trim() -match '(?i)(?:^|\s)(?:larp:\s*)?unhandled exception 0x80000003 at larp-image-[0-9a-f]{16}\.dll\+0x22106e0(?:\b|$)')
}

function Get-PrimaryUnhandledException([string[]]$Lines, [Nullable[int]]$FallbackExitCode = $null) {
    # Scan from the bottom so the last real unhandled exception header wins (`01-vodka 0f3cfc6` #2624),
    # while deferring the title crash reporter's follow-up 0x80000003 breakpoint (+0x22106e0) to the
    # earlier real fault exception (`01-vodka 26495f30` #5197).
    # Ignore first-chance exceptions and quoted title output lines during the primary pass.
    if (-not $Lines -or $Lines.Count -eq 0) { return $null }
    $latestExc = $null
    for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
        $ln = [string]$Lines[$i]
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        $tr = $ln.Trim()
        if ($tr -match '(?i)first-chance' -or $tr -match '(?i)^title said:') { continue }
        $parsed = $null
        if ($tr -match '(?i)(?:^|\s)(?:larp:\s*)?unhandled exception 0x([0-9a-f]+) at ([^\s+]+)\+0x([0-9a-f]+)') {
            $hexDigits = $Matches[1]
            $modName = $Matches[2].Trim()
            $offHex = $Matches[3]
            if ($hexDigits.Length -le 8 -and $modName.Length -le 120 -and $modName -match '^[A-Za-z0-9._-]+$') {
                try {
                    $u32 = [System.Convert]::ToUInt32($hexDigits, 16)
                    $i32 = [System.BitConverter]::ToInt32([System.BitConverter]::GetBytes($u32), 0)
                    $parsed = [PSCustomObject]@{
                        Code      = $i32
                        Hex       = ("0x{0:X8}" -f $u32)
                        Module    = $modName
                        OffsetHex = ("0x" + $offHex.ToLowerInvariant())
                        Site      = ($modName + "+0x" + $offHex.ToLowerInvariant())
                        RawLine   = $tr
                    }
                } catch {}
            }
        } elseif ($tr -match '(?i)(?:^|\s)(?:larp:\s*)?unhandled exception 0x([0-9a-f]+) at (0x[0-9a-f]+)') {
            $hexDigits = $Matches[1]
            $addrHex = $Matches[2]
            if ($hexDigits.Length -le 8) {
                try {
                    $u32 = [System.Convert]::ToUInt32($hexDigits, 16)
                    $i32 = [System.BitConverter]::ToInt32([System.BitConverter]::GetBytes($u32), 0)
                    $parsed = [PSCustomObject]@{
                        Code      = $i32
                        Hex       = ("0x{0:X8}" -f $u32)
                        Module    = ""
                        OffsetHex = $addrHex.ToLowerInvariant()
                        Site      = $addrHex.ToLowerInvariant()
                        RawLine   = $tr
                    }
                } catch {}
            }
        }
        if ($parsed) {
            if (-not $latestExc) {
                $latestExc = $parsed
                if (-not (Test-CrashReporterBreakpoint $parsed.RawLine)) {
                    return $parsed
                }
            } elseif (-not (Test-CrashReporterBreakpoint $parsed.RawLine)) {
                return $parsed
            }
        }
    }
    if ($latestExc) { return $latestExc }
    # If the process exited with a fatal fault code (e.g. 0xC0000005 / 0x80000003) without printing an
    # unhandled exception line, fall back to the last matching first-chance exception (frame #0).
    if ($null -ne $FallbackExitCode -and ($FallbackExitCode -in @(-1073741819, -2147483645, -1073741795))) {
        $wantHex = ("{0:X8}" -f ($FallbackExitCode -band 0xFFFFFFFF))
        for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
            $ln = [string]$Lines[$i]
            if ([string]::IsNullOrWhiteSpace($ln)) { continue }
            $tr = $ln.Trim()
            if ($tr -match '(?i)^title said:') { continue }
            if ($tr -match '(?i)(?:^|\s)(?:larp:\s*)?first-chance exception 0x([0-9a-f]+) at ([^\s+]+)\+0x([0-9a-f]+)') {
                $hexDigits = $Matches[1]
                $modName = $Matches[2].Trim()
                $offHex = $Matches[3]
                if ($hexDigits.Length -le 8 -and $modName.Length -le 120 -and $modName -match '^[A-Za-z0-9._-]+$') {
                    try {
                        $u32 = [System.Convert]::ToUInt32($hexDigits, 16)
                        if (("{0:X8}" -f $u32) -eq $wantHex) {
                            return [PSCustomObject]@{
                                Code      = [int]$FallbackExitCode
                                Hex       = ("0x{0}" -f $wantHex)
                                Module    = $modName
                                OffsetHex = ("0x" + $offHex.ToLowerInvariant())
                                Site      = ($modName + "+0x" + $offHex.ToLowerInvariant())
                                RawLine   = $tr
                            }
                        }
                    } catch {}
                }
            }
        }
    }
    return $null
}

function Get-LoadedModsFromLines([string[]]$Lines) {
    # Extract mods announced as `Mod <name> loaded (<path>).` (`26-mandy aef848ae9` / `34ae4c2fa`),
    # plus MFG Unlocker and non-system winmm.dll proxies.
    $mods = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if (-not $Lines) { return @() }
    foreach ($ln in $Lines) {
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        if ($ln -match '(?i)(?:^|\s)Mod\s+(.+?)\s+loaded\s+\(') {
            $name = $Matches[1].Trim()
            if ($name -and $mods.Count -lt 25 -and $seen.Add($name)) {
                $mods.Add($name)
            }
        } elseif ($ln -match '(?i)MFG Unlocker loaded\s+\(') {
            if ($mods.Count -lt 25 -and $seen.Add("MFGUnlocker")) { $mods.Add("MFGUnlocker") }
        } elseif ($ln -match '(?i)winmm\.dll:.*proxy beside larp') {
            if ($mods.Count -lt 25 -and $seen.Add("winmm.dll (proxy)")) { $mods.Add("winmm.dll (proxy)") }
        }
    }
    return $mods.ToArray()
}

function Test-IsSystemOrOwnModule([string]$ModulePathOrName) {
    if ([string]::IsNullOrWhiteSpace($ModulePathOrName)) { return $true }
    $norm = $ModulePathOrName.Trim().Replace('/', '\')
    $low = $norm.ToLowerInvariant()
    $leaf = ""
    try { $leaf = [System.IO.Path]::GetFileName($norm).ToLowerInvariant() } catch { $leaf = $low }
    if ([string]::IsNullOrWhiteSpace($leaf)) { return $true }
    if ($leaf -notmatch '\.(dll|asi)$') { return $true }
    # OS, WinSxS, .NET & WHQL GPU driver store paths
    if ($low -match '(?:^|\\)windows\\(?:system32|syswow64|winsxs|systemapps|microsoft\.net|assembly|servicing)\\') {
        return $true
    }
    if ($low -match '\\driverstore\\filerepository\\') { return $true }
    # ButterCream bundled VC++ CRT & standard DirectX/Agility runtime DLLs
    $ownSkip = @(
        "vcruntime140.dll", "vcruntime140_1.dll",
        "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll", "msvcp140_codecvt_ids.dll",
        "concrt140.dll", "vccorlib140.dll", "vcomp140.dll",
        "d3d12core.dll", "d3d12sdklayers.dll", "dxcompiler.dll", "dxil.dll", "d3dcompiler_47.dll",
        "dstorage.dll", "dstoragecore.dll", "sdl3.dll",
        "amd_fidelityfx_loader_xbox.dll", "amd_fidelityfx_upscaler_xbox.dll",
        "bink2scarlett.dll", "libhttpclient.gdk.dll", "xboxbvhbuilder.dll", "xcurl.dll",
        "sl.interposer.dll", "sl.common.dll", "sl.dlss.dll", "sl.dlss_d.dll", "sl.dlss_g.dll", "sl.reflex.dll", "sl.pcl.dll",
        "amd_fidelityfx_dx12.dll", "amd_fidelityfx_loader_dx12.dll", "amd_fidelityfx_upscaler_dx12.dll",
        "amd_fidelityfx_framegeneration_dx12.dll", "amd_fidelityfx_denoiser_dx12.dll",
        "libxess.dll", "libxess_fg.dll", "libxell.dll"
    )
    if ($ownSkip -contains $leaf) { return $true }
    # Bare leaf names (no path) that are known Windows OS or stock GPU driver modules
    $hasDir = ($norm -match '\\')
    if (-not $hasDir) {
        $bareOsSkip = @(
            "ntdll.dll", "kernel32.dll", "kernelbase.dll", "ucrtbase.dll", "msvcrt.dll",
            "user32.dll", "gdi32.dll", "gdi32full.dll", "win32u.dll", "advapi32.dll", "sechost.dll",
            "combase.dll", "rpcrt4.dll", "ole32.dll", "oleaut32.dll", "shell32.dll", "shlwapi.dll",
            "ws2_32.dll", "winhttp.dll", "crypt32.dll", "bcrypt.dll", "bcryptprimitives.dll",
            "dxgi.dll", "d3d12.dll", "d3d11.dll", "dxcore.dll", "dcomp.dll", "dwmapi.dll",
            "nvwgf2umx.dll", "nvldumdx.dll", "amdxc64.dll", "aticfx64.dll", "igd12umd64.dll", "igc64.dll",
            "xinput1_4.dll", "xinput1_3.dll", "dinput8.dll", "winmm.dll", "version.dll", "dbghelp.dll",
            "imm32.dll", "cfgmgr32.dll", "setupapi.dll", "powrprof.dll", "mmdevapi.dll", "audiodev.dll"
        )
        if ($bareOsSkip -contains $leaf) { return $true }
    }
    return $false
}

function Format-ThirdPartyModuleLeaf([string]$ModulePathOrName) {
    $norm = $ModulePathOrName.Trim().Replace('/', '\')
    $leaf = try { [System.IO.Path]::GetFileName($norm) } catch { $norm }
    if (-not $leaf) { return "" }
    $hasDir = ($norm -match '\\')
    if ($hasDir -and $leaf -match '^(?i)(dxgi|d3d12|d3d11|dinput8|xinput1_3|xinput1_4|winmm|version|dbghelp)\.dll$') {
        return "$leaf (non-system)"
    }
    return $leaf
}

function Get-ThirdPartyModulesFromMinidump([string]$DumpPath, [int]$MaxModules = 30) {
    if ([string]::IsNullOrWhiteSpace($DumpPath) -or -not (Test-Path -LiteralPath $DumpPath -PathType Leaf)) { return @() }
    $out = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $fs = $null
    $br = $null
    try {
        $fi = Get-Item -LiteralPath $DumpPath -ErrorAction Stop
        if ($fi.Length -lt 32 -or $fi.Length -gt 268435456) { return @() }
        $fs = [System.IO.File]::Open($DumpPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $br = New-Object System.IO.BinaryReader($fs)
        $sig = $br.ReadUInt32()
        if ($sig -ne 0x504D444D) { return @() } # 'MDMP'
        [void]$br.ReadUInt32() # Version
        $numStreams = $br.ReadUInt32()
        $dirRva = $br.ReadUInt32()
        if ($numStreams -eq 0 -or $numStreams -gt 64) { return @() }
        if (([int64]$dirRva + ([int64]$numStreams * 12)) -gt $fs.Length) { return @() }

        [int64]$modListRva = -1
        [int64]$modListSize = 0
        for ($si = 0; $si -lt $numStreams; $si++) {
            $fs.Position = [int64]$dirRva + ([int64]$si * 12)
            $sType = $br.ReadUInt32()
            $sSize = $br.ReadUInt32()
            $sRva = $br.ReadUInt32()
            if ($sType -eq 4) { # ModuleListStream
                $modListRva = [int64]$sRva
                $modListSize = [int64]$sSize
                break
            }
        }
        if ($modListRva -lt 0 -or $modListSize -lt 4 -or ($modListRva + 4) -gt $fs.Length) { return @() }
        $fs.Position = $modListRva
        $numMods = $br.ReadUInt32()
        if ($numMods -eq 0 -or $numMods -gt 2048) { return @() }
        $maxEntryBytes = [int64]$numMods * 108
        if (($modListRva + 4 + $maxEntryBytes) -gt $fs.Length) { return @() }

        for ($mi = 0; $mi -lt $numMods -and $out.Count -lt $MaxModules; $mi++) {
            $entryPos = $modListRva + 4 + ([int64]$mi * 108)
            $fs.Position = $entryPos + 20 # ModuleNameRva offset in MINIDUMP_MODULE
            $nameRva = [int64]$br.ReadUInt32()
            if ($nameRva -le 0 -or ($nameRva + 4) -gt $fs.Length) { continue }
            $fs.Position = $nameRva
            $byteLen = [int64]$br.ReadUInt32()
            if ($byteLen -le 0 -or $byteLen -gt 2048 -or ($byteLen % 2) -ne 0 -or ($nameRva + 4 + $byteLen) -gt $fs.Length) { continue }
            $nameBytes = $br.ReadBytes([int]$byteLen)
            $modPath = [System.Text.Encoding]::Unicode.GetString($nameBytes).TrimEnd([char]0)
            if (Test-IsSystemOrOwnModule $modPath) { continue }
            $label = Format-ThirdPartyModuleLeaf $modPath
            if ($label -and $seen.Add($label)) { $out.Add($label) }
        }
    } catch {
    } finally {
        if ($null -ne $br) { try { $br.Dispose() } catch {} }
        if ($null -ne $fs) { try { $fs.Dispose() } catch {} }
    }
    return $out.ToArray()
}

function Get-ThirdPartyModulesFromLines([string[]]$Lines, [int]$MaxModules = 30) {
    $out = New-Object System.Collections.Generic.List[string]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if (-not $Lines) { return @() }
    foreach ($ln in $Lines) {
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        # Skip negative/probe/missing log lines so absent optional DLLs are never reported as loaded
        $isNegativePathLine = $ln -match '(?i)(?:\bwas\s+not\s+found\b|\bcould\s+not\s+be\s+found\b|\bnot\s+found\b|\bnot\s+loaded\b|\bdid\s+not\s+load\b|\bnot\s+there\b|\bchecked\s*:|\bexpected_path\b|\bsearched\s*=|\brunning\s+without\s+it\b|\bskipped\b|\bskipping\b)'
        if (-not $isNegativePathLine) {
            # Full Windows paths to DLL/ASI modules in log output (emit leaf name only - zero PII/path leak!)
            $pathMatches = [Regex]::Matches($ln, '(?i)[A-Za-z]:[\\/][^\r\n\t"<>|?*()]+?\.(?:dll|asi)\b')
            foreach ($pm in $pathMatches) {
                $cand = $pm.Value.Trim()
                if (Test-IsSystemOrOwnModule $cand) { continue }
                $label = Format-ThirdPartyModuleLeaf $cand
                if ($label -and $seen.Add($label) -and $out.Count -lt $MaxModules) { $out.Add($label) }
            }
        }
        # Module+offset crash references (e.g. `at DiscordHook64.dll+0x1234`)
        $offMatches = [Regex]::Matches($ln, '(?i)\bat\s+([A-Za-z0-9._-]+\.(?:dll|asi))\+0x[0-9a-f]+')
        foreach ($om in $offMatches) {
            $cand = $om.Groups[1].Value.Trim()
            if (Test-IsSystemOrOwnModule $cand) { continue }
            $label = Format-ThirdPartyModuleLeaf $cand
            if ($label -and $seen.Add($label) -and $out.Count -lt $MaxModules) { $out.Add($label) }
        }
    }
    return $out.ToArray()
}

function Get-HardwareFeatureRefusal([string[]]$Lines) {
    # Parses structured runtime adapter-rejection output from `larp.exe` (`host.rs`):
    #   missing=barycentrics|mesh_tier|shader_model sm=<...> mesh_tier=<...> driver=<...>
    # Also parses `CardCaps::said()` refusal text and legacy `caps=missing` lines (`47-clancy-larp 17249f4`).
    if (-not $Lines -or $Lines.Count -eq 0) { return $null }
    for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
        $ln = [string]$Lines[$i]
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        $hasStructured = ($ln -match '(?i)\bmissing=([^\s\t]+)') -or ($ln -match '(?i)\bcaps=missing\b')
        $hasSaidLine = ($ln -match '(?i)SV_Barycentrics\s+(yes|no|unknown),\s*mesh shader tier\s+([^\s,]+),\s*shader model\s+([^\s(]+)\s*\(6\.6 needed:\s*(yes|no|unknown)\)(?:,\s*driver\s+([^,\r\n]+))?')
        if (-not $hasStructured -and -not $hasSaidLine) { continue }

        $missingList = New-Object System.Collections.Generic.List[string]
        $smVal = ""
        $meshTierRaw = ""
        $driverVal = ""
        $adapterName = ""

        if ($ln -match "`t") {
            $tabParts = $ln -split "`t"
            if ($tabParts.Count -ge 2 -and $tabParts[0] -notmatch '=') {
                $adapterName = $tabParts[0].Trim()
            }
        }

        if ($ln -match '(?i)\bmissing=([^\s\t]+)') {
            foreach ($tok in ($Matches[1] -split '[,|]')) {
                $ct = $tok.Trim().ToLowerInvariant()
                if ($ct -and $ct -ne "none" -and -not $missingList.Contains($ct)) { $missingList.Add($ct) }
            }
        }
        if ($missingList.Count -eq 0 -and -not ($ln -match '(?i)\bcaps=missing\b') -and -not $hasSaidLine) { continue }
        if ($ln -match '(?i)\bsm=([^\s\t,;]+)') { $smVal = $Matches[1].Trim() }
        if ($ln -match '(?i)\bmesh_tier=([^\s\t,;]+)') { $meshTierRaw = $Matches[1].Trim() }
        if ($ln -match '(?i)\bdriver=([^\s\t,;]+)') { $driverVal = $Matches[1].Trim() }

        if ($hasSaidLine -and $ln -match '(?i)SV_Barycentrics\s+(yes|no|unknown),\s*mesh shader tier\s+([^\s,]+),\s*shader model\s+([^\s(]+)\s*\(6\.6 needed:\s*(yes|no|unknown)\)(?:,\s*driver\s+([^,\r\n]+))?') {
            $bWord = $Matches[1].ToLowerInvariant()
            $mtWord = $Matches[2].Trim()
            $smWord = $Matches[3].Trim()
            $sm66Word = $Matches[4].ToLowerInvariant()
            $drvWord = if ($Matches[5]) { $Matches[5].Trim().TrimEnd('.') } else { "" }
            if ($bWord -eq "no" -and -not $missingList.Contains("barycentrics")) { $missingList.Add("barycentrics") }
            if ($mtWord -match '^(?i)(none|0)$') {
                if (-not $missingList.Contains("mesh_tier")) { $missingList.Add("mesh_tier") }
            } elseif ($sm66Word -eq "no" -and -not $missingList.Contains("shader_model")) {
                $missingList.Add("shader_model")
            }
            if (-not $smVal -and $smWord -ne "unknown") { $smVal = $smWord }
            if (-not $meshTierRaw -and $mtWord -ne "unknown") {
                $meshTierRaw = if ($mtWord -eq "none") { "0" } elseif ($mtWord -eq "1") { "10" } else { $mtWord }
            }
            if (-not $driverVal -and $drvWord -and $drvWord -notmatch '(?i)not given') { $driverVal = $drvWord }
        }

        $friendly = New-Object System.Collections.Generic.List[string]
        foreach ($m in $missingList) {
            switch ($m) {
                "barycentrics" { $friendly.Add("SV_Barycentrics") }
                "mesh_tier"    { $friendly.Add("Mesh Shaders (Tier 1)") }
                "shader_model" {
                    if ($smVal) { $friendly.Add("Shader Model 6.6 (GPU reported $smVal)") }
                    else { $friendly.Add("Shader Model 6.6") }
                }
                default        { $friendly.Add($m) }
            }
        }
        if ($friendly.Count -eq 0) {
            $friendly.Add("SV_Barycentrics, Mesh Shaders, or Shader Model 6.6")
        }

        $meshLabel = "Unknown"
        if (-not [string]::IsNullOrWhiteSpace($meshTierRaw)) {
            if ($meshTierRaw -match '^(?i)(0|none)$') {
                $meshLabel = "None (0)"
            } elseif ($meshTierRaw -match '^\d+$') {
                $mtNum = [int]$meshTierRaw
                if ($mtNum -ge 10 -and ($mtNum % 10) -eq 0) { $meshLabel = "Tier $([int]($mtNum / 10)) ($mtNum)" }
                elseif ($mtNum -eq 1) { $meshLabel = "Tier 1 (10)" }
                else { $meshLabel = "$mtNum" }
            } else {
                $meshLabel = $meshTierRaw
            }
        }

        $hasMeshHw = ($meshTierRaw -match '^\d+$' -and [int]$meshTierRaw -ge 1) -and (-not $missingList.Contains("mesh_tier"))
        $likelyOldDriver = ($missingList.Contains("shader_model") -and $hasMeshHw)

        $capParts = New-Object System.Collections.Generic.List[string]
        if ($smVal) { $capParts.Add("Shader Model $smVal") }
        if ($meshLabel -ne "Unknown") { $capParts.Add("Mesh Tier $meshLabel") }
        if ($driverVal) { $capParts.Add("Driver $driverVal") }
        $capStr = if ($capParts.Count -gt 0) { $capParts -join ", " } else { "capabilities not reported" }

        return [PSCustomObject]@{
            Matched         = $true
            AdapterName     = $adapterName
            MissingTokens   = $missingList.ToArray()
            MissingFriendly = $friendly.ToArray()
            ShaderModel     = $smVal
            MeshTierRaw     = $meshTierRaw
            MeshTierLabel   = $meshLabel
            DriverVersion   = $driverVal
            LikelyOldDriver = $likelyOldDriver
            Summary         = "Missing: $($friendly -join ', ') ($capStr)"
            RawLine         = $ln.Trim()
        }
    }
    return $null
}

function Test-CrashEntryHasFaultAddress([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    if ($Text -match '(?i)page fault(?:\s+at)?\s+0x[0-9a-f]+') { return $true }
    if ($Text -match '(?i)\bpage fault\b') { return $true }
    if ($Text -match '(?i)\bbreadcrumbs\b') { return $true }
    if ($Text -match '(?i)fault(?:ing)?\s+(?:va|address|at)\s*[:=]?\s*0x[0-9a-f]+') { return $true }
    if ($Text -match '(?i)(?:unhandled|first-chance)\s+exception\s+0x[0-9a-f]+\s+at\s+(?:[^\s+]+\+0x[0-9a-f]+|0x[0-9a-f]+)') { return $true }
    if ($Text -match '(?i)\bat\s+(?:[A-Za-z0-9._-]+\+0x[0-9a-f]+|0x[0-9a-f]{2,})') { return $true }
    if ($Text -match '(?i)\b(?:gpu\s*va|va|rip|addr|address)\s*[:=]?\s*0x[0-9a-f]{4,}') { return $true }
    return $false
}

function Select-BestCrashEntry([string[]]$Lines) {
    # Selects the newest crash entry, breaking same-second timestamp ties by preferring entries with
    # an explicit fault address / page fault / breadcrumbs (`47-clancy-larp 43be999`), else the later one.
    # Supports both `crashes.log` (`unix time <sec>`) blocks and timestamped `larp.log`/`stderr.log` lines.
    if (-not $Lines -or $Lines.Count -eq 0) {
        return [PSCustomObject]@{ Found = $false; Mode = "none"; Timestamp = ""; HasFaultAddress = $false; Lines = @(); Text = ""; PrimaryLine = "" }
    }

    # Mode 1: `unix time <sec>` structured blocks (crashes.log format)
    $unixStarts = New-Object System.Collections.Generic.List[int]
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ([string]$Lines[$i] -match '^unix time (\d+)') {
            $unixStarts.Add($i)
        }
    }
    if ($unixStarts.Count -gt 0) {
        $best = $null
        for ($bi = 0; $bi -lt $unixStarts.Count; $bi++) {
            $sIdx = $unixStarts[$bi]
            $eIdx = if (($bi + 1) -lt $unixStarts.Count) { $unixStarts[$bi + 1] - 1 } else { $Lines.Count - 1 }
            $blkLines = @($Lines[$sIdx..$eIdx])
            $blkText = ($blkLines -join "`n")
            [int64]$secVal = 0
            if ([string]$blkLines[0] -match '^unix time (\d+)') {
                try { $secVal = [int64]$Matches[1] } catch { $secVal = 0 }
            }
            $hasAddr = Test-CrashEntryHasFaultAddress $blkText
            $pLine = ""
            foreach ($bl in $blkLines) {
                $bt = ([string]$bl).Trim()
                if (-not $bt -or $bt -match '^unix time \d+') { continue }
                if (-not $pLine) { $pLine = $bt }
                if (Test-CrashEntryHasFaultAddress $bt) { $pLine = $bt; break }
            }
            $cand = [PSCustomObject]@{
                Found           = $true
                Mode            = "unix_time"
                Timestamp       = $secVal.ToString()
                TimestampSec    = $secVal
                HasFaultAddress = $hasAddr
                OrderIndex      = $bi
                Lines           = $blkLines
                Text            = $blkText
                PrimaryLine     = $pLine
            }
            if ($null -eq $best) {
                $best = $cand
            } elseif ($cand.TimestampSec -gt $best.TimestampSec) {
                $best = $cand
            } elseif ($cand.TimestampSec -eq $best.TimestampSec) {
                if ($cand.HasFaultAddress -and -not $best.HasFaultAddress) {
                    $best = $cand
                } elseif ($cand.HasFaultAddress -eq $best.HasFaultAddress -and $cand.OrderIndex -gt $best.OrderIndex) {
                    $best = $cand
                }
            }
        }
        return $best
    }

    # Mode 2: Timestamped crash lines in `larp.log` / `stderr.log` (ISO-8601 or HH:MM:SS)
    $crashLineRe = '(?i)(host GPU failure|device removed|device hung|unhandled exception|page fault|fault(?:ing)?\s+(?:va|address)|breadcrumbs|\bfatal\b|out of memory|commit limit|os error 1455|ERROR_COMMITMENT_LIMIT|0x887a000[567]|0xc0000005|0xc0000409)'
    $bestLog = $null
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        $ln = [string]$Lines[$i]
        if ([string]::IsNullOrWhiteSpace($ln)) { continue }
        $tr = $ln.Trim()
        if ($tr -notmatch $crashLineRe) { continue }
        $tsKey = ""
        if ($tr -match '^\[?(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?\]?\s+') {
            $tsKey = "$($Matches[1]) $($Matches[2])"
        } elseif ($tr -match '^\[?(\d{2}:\d{2}:\d{2})(?:\.\d+)?\]?\s+') {
            $tsKey = $Matches[1]
        } else {
            continue
        }
        $hasAddr = Test-CrashEntryHasFaultAddress $tr
        $cand = [PSCustomObject]@{
            Found           = $true
            Mode            = "log_timestamp"
            Timestamp       = $tsKey
            HasFaultAddress = $hasAddr
            OrderIndex      = $i
            Lines           = @($tr)
            Text            = $tr
            PrimaryLine     = $tr
        }
        if ($null -eq $bestLog) {
            $bestLog = $cand
        } else {
            $cmp = [string]::CompareOrdinal($cand.Timestamp, $bestLog.Timestamp)
            if ($cmp -gt 0) {
                $bestLog = $cand
            } elseif ($cmp -eq 0) {
                if ($cand.HasFaultAddress -and -not $bestLog.HasFaultAddress) {
                    $bestLog = $cand
                } elseif ($cand.HasFaultAddress -eq $bestLog.HasFaultAddress -and $cand.OrderIndex -gt $bestLog.OrderIndex) {
                    $bestLog = $cand
                }
            }
        }
    }
    if ($null -ne $bestLog) { return $bestLog }
    return [PSCustomObject]@{ Found = $false; Mode = "none"; Timestamp = ""; HasFaultAddress = $false; Lines = @(); Text = ""; PrimaryLine = "" }
}

function Get-CrashDiagnosis(
    [int]$Code,
    [string]$SessionLogPath = "",
    [string]$DataDirPath = "",
    [string]$ExeFileName = "",
    [string]$ChannelName = "",
    [string]$PresetName = "",
    [string]$BuildMeta = "",
    [string[]]$RawLogLines = $null,
    [string]$DumpPath = ""
) {
    $effDataDir = if ($DataDirPath) { $DataDirPath } else { $dataDir }
    $effExeName = if ($ExeFileName) { $ExeFileName } else { $exeName }
    $effChannel = if ($ChannelName) { $ChannelName } else { $Channel }
    $effPreset  = if ($PresetName)  { $PresetName }  else { $Preset }
    $effBuild   = if ($BuildMeta)   { $BuildMeta }   else { $buildMetaText }

    $hexStr = ("0x{0:X8}" -f ($Code -band 0xFFFFFFFF))
    $headLines = @()
    $tailLines = @()
    if ($null -ne $RawLogLines) {
        $tailLines = @($RawLogLines)
        $headLines = @($RawLogLines)
    } else {
        try {
            if ($SessionLogPath -and (Test-Path -LiteralPath $SessionLogPath -PathType Leaf)) {
                $headLines = @(Get-Content -LiteralPath $SessionLogPath -TotalCount 600 -ErrorAction SilentlyContinue)
                $tailLines = @(Get-Content -LiteralPath $SessionLogPath -Tail 400 -ErrorAction SilentlyContinue)
            }
        } catch {}
    }

    $recentCrashLines = @()
    $recentCrashText = ""
    if ($effDataDir -and $null -eq $RawLogLines) {
        $crashLogPath = Join-Path $effDataDir "7952987A\crashes.log"
        try {
            if (Test-Path -LiteralPath $crashLogPath -PathType Leaf) {
                $fi = Get-Item -LiteralPath $crashLogPath
                if (((Get-Date) - $fi.LastWriteTime).TotalSeconds -le 120) {
                    $rawCrash = @(Get-Content -LiteralPath $crashLogPath -Tail 160 -ErrorAction SilentlyContinue)
                    # Select newest `unix time` block, breaking same-second ties by preferring explicit fault address (`47-clancy-larp 43be999`).
                    $bestFileCrash = Select-BestCrashEntry $rawCrash
                    if ($bestFileCrash.Found) {
                        $recentCrashLines = @($bestFileCrash.Lines)
                    } else {
                        $recentCrashLines = $rawCrash
                    }
                    $recentCrashText = $recentCrashLines -join "`n"
                }
            }
        } catch {}
    }

    $combinedLines = Strip-BreakpadNoiseLines (@($tailLines) + @($recentCrashLines))
    $bestCrashEntry = Select-BestCrashEntry $combinedLines
    # When RawLogLines directly supplies multiple `unix time` crash blocks, scope diagnosis to the winning block
    # (plus any non-`unix time` preamble lines) so same-second or older weaker blocks do not override it.
    $diagLines = $combinedLines
    if ($null -ne $RawLogLines -and $bestCrashEntry.Found -and $bestCrashEntry.Mode -eq "unix_time") {
        $preamble = New-Object System.Collections.Generic.List[string]
        foreach ($rl in (Strip-BreakpadNoiseLines $RawLogLines)) {
            if ([string]$rl -match '^unix time \d+') { break }
            $preamble.Add([string]$rl)
        }
        $diagLines = @($preamble.ToArray()) + @($bestCrashEntry.Lines)
    }
    $firstDxgi = Get-FirstDxgiHresult $diagLines
    $combined = ($diagLines -join "`n")
    $loadedModList = New-Object System.Collections.Generic.List[string]
    $loadedModSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($lm in @(Get-LoadedModsFromLines (@($headLines) + @($tailLines)))) {
        if ($loadedModSeen.Add($lm)) { $loadedModList.Add($lm) }
    }
    $viperDiagVer = ""
    $viperDiagVise = ""
    $viperDiagMods = @()
    $viperDiagRefused = @()
    if ($null -eq $RawLogLines -and (Get-Command Read-ViperSessionStatus -ErrorAction SilentlyContinue)) {
        try {
            $vst = Read-ViperSessionStatus -RootDir $rootDir -AfterUtc $sessionStartUtc
            if ($vst -and $vst.Found) {
                $viperDiagVer = $vst.CoreVersion
                $viperDiagVise = $vst.ViseState
                $viperDiagMods = @($vst.ModsLoaded)
                $viperDiagRefused = @($vst.ModsRefused)
                foreach ($vm in $viperDiagMods) {
                    $tag = "VIper:$vm"
                    if ($loadedModSeen.Add($tag)) { $loadedModList.Add($tag) }
                }
                if ($viperDiagVise -and $viperDiagVise -notin @("", "disabled")) {
                    $vTag = "VIper:VISE($viperDiagVise)"
                    if ($loadedModSeen.Add($vTag)) { $loadedModList.Add($vTag) }
                }
            }
        } catch {}
    }
    $loadedMods = $loadedModList.ToArray()
    # Collect non-system / 3rd-party loaded DLL leaf names (no user paths) from logs & recent minidump
    $tpList = New-Object System.Collections.Generic.List[string]
    $tpSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($tm in @(Get-ThirdPartyModulesFromLines (@($headLines) + @($tailLines) + @($recentCrashLines)))) {
        if ($tpSeen.Add($tm)) { $tpList.Add($tm) }
    }
    $effDumpPath = $DumpPath
    if (-not $effDumpPath -and $null -eq $RawLogLines) {
        $dmpDirs = @($logsDir, $binDir)
        if ($effDataDir) { $dmpDirs += (Join-Path $effDataDir "7952987A") }
        $newestDmp = $null
        foreach ($dd in $dmpDirs) {
            if ($dd -and (Test-Path -LiteralPath $dd -PathType Container)) {
                foreach ($df in (Get-ChildItem -LiteralPath $dd -Filter "*.dmp" -File -ErrorAction SilentlyContinue)) {
                    if (((Get-Date) - $df.LastWriteTime).TotalSeconds -le 180) {
                        if ($null -eq $newestDmp -or $df.LastWriteTime -gt $newestDmp.LastWriteTime) { $newestDmp = $df }
                    }
                }
            }
        }
        if ($newestDmp) { $effDumpPath = $newestDmp.FullName }
    }
    if ($effDumpPath) {
        foreach ($tm in @(Get-ThirdPartyModulesFromMinidump -DumpPath $effDumpPath)) {
            if ($tpSeen.Add($tm) -and $tpList.Count -lt 30) { $tpList.Add($tm) }
        }
    }
    $thirdPartyModules = $tpList.ToArray()
    # On DXGI device-removal/hang/reset exit codes (0x887A0005..7), scrape exceptions from the current session log only
    # so a prior session's unhandled exception in crashes.log is not attached to the GPU hang report.
    $isGpuDeviceExit = $Code -in @(-2005270523, -2005270522, -2005270521)
    $primaryExc = if ($isGpuDeviceExit) { Get-PrimaryUnhandledException @($tailLines) $Code } else { Get-PrimaryUnhandledException $diagLines $Code }

    # P0 Fix (`01-vodka 0f3cfc6` #2624): parse `larp: unhandled exception 0x... at <mod>+0x<off>` BEFORE
    # switching on fail-fast exit code 0xC0000409 so driver 0xC0000005 crashes are NEVER misdiagnosed as OOM/iGPU!
    $effectiveCode = $Code
    $exceptionCode = $null
    $exceptionHex = ""
    $faultingModule = ""
    $faultingOffset = ""
    if ($primaryExc) {
        $exceptionCode = $primaryExc.Code
        $exceptionHex = $primaryExc.Hex
        $faultingModule = $primaryExc.Module
        $faultingOffset = $primaryExc.OffsetHex
        if (($Code -eq -1073740791 -or $Code -eq -2147483645) -and $primaryExc.Code -ne $Code) {
            $effectiveCode = $primaryExc.Code
        }
    }

    $hints = New-Object System.Collections.Generic.List[string]
    $fixes = New-Object System.Collections.Generic.List[string]
    $title = ""

    # Priority 0: Structured hardware feature-check rejection (`W12E-6b`, `47-clancy-larp 17249f4` / `977ff3c`)
    $hwRefusal = Get-HardwareFeatureRefusal $diagLines
    if ($hwRefusal -and $hwRefusal.Matched) {
        $missJoin = ($hwRefusal.MissingFriendly -join ", ")
        $title = "GPU Feature Check Failed (Missing: $missJoin)"
        $capDetails = New-Object System.Collections.Generic.List[string]
        if ($hwRefusal.ShaderModel) { $capDetails.Add("Shader Model $($hwRefusal.ShaderModel)") }
        if ($hwRefusal.MeshTierLabel -ne "Unknown") { $capDetails.Add("Mesh Shader Tier $($hwRefusal.MeshTierLabel)") }
        if ($hwRefusal.DriverVersion) { $capDetails.Add("Driver $($hwRefusal.DriverVersion)") }
        $capLine = if ($capDetails.Count -gt 0) { " Reported by GPU: " + ($capDetails -join ", ") + "." } else { "" }
        $adapterPrefix = if ($hwRefusal.AdapterName) { "Adapter '$($hwRefusal.AdapterName)' failed" } else { "Graphics adapter failed" }
        $hints.Add("$adapterPrefix required D3D12 feature check: missing $missJoin.$capLine")
        if ($hwRefusal.LikelyOldDriver) {
            $hints.Add("Most likely cause: an outdated graphics driver! Your GPU reports Mesh Shader support ($($hwRefusal.MeshTierLabel)), so installing the newest NVIDIA, AMD Adrenalin, or Intel Arc driver usually enables Shader Model 6.6 and resolves this.")
        } else {
            $hints.Add("First, install the newest graphics driver from NVIDIA, AMD, or Intel (an old driver can hide DirectX 12 Ultimate features). On dual-GPU laptops/PCs, click 'Fix High-Perf GPU' or assign bin\$effExeName to your dedicated GPU in Windows Graphics Settings.")
        }
        $hints.Add("If the same check still fails with a current driver on your dedicated GPU, the card lacks required DirectX 12 Ultimate hardware (SV_Barycentrics, Mesh Shaders, Shader Model 6.6). Supported GPUs: NVIDIA GeForce RTX 20 or newer (GTX cards are not supported), AMD Radeon RX 6000 or newer, or Intel Arc.")
        $fixes.Add("highperf_dev"); $fixes.Add("system_check")
    }

    # Priority 1a: Win32 1455 (`ERROR_COMMITMENT_LIMIT`) / Virtual Memory Commit Limit / Alloc-Error Hook (`W12E-6c`, `47-clancy-larp 61f1260`)
    if (-not $title -and $combined -match '(?i)(commit limit was reached|virtual memory commit limit|ERROR_COMMITMENT_LIMIT|os error 1455|win32(?:\s+error)?\s*[:=]?\s*1455\b|error(?:\s+code)?\s*[:=]?\s*1455\b|0x800705af|0x0*5af\b|paging file is too small|refused to commit pages)') {
        $title = "Windows Virtual Memory Commit Limit Reached (Win32 1455)"
        $commitDetail = ""
        if ($combined -match '(?i)allocation of (\d+) bytes was refused.*?commit in use (\d+)\s*MB of a limit of (\d+)\s*MB') {
            $commitDetail = " (refused $($Matches[1]) bytes; Windows commit in use $($Matches[2]) MB / $($Matches[3]) MB limit)"
        } elseif ($combined -match '(?i)commit in use (\d+)\s*MB of a limit of (\d+)\s*MB') {
            $commitDetail = " (Windows commit in use $($Matches[1]) MB / $($Matches[2]) MB limit)"
        }
        $hints.Add("Windows reached its virtual memory commit limit (RAM + pagefile combined - Win32 error 1455 / ERROR_COMMITMENT_LIMIT)$commitDetail.")
        $hints.Add("Increase your Windows Pagefile: click 'Fix Pagefile (Admin)' to set System Managed on a drive with 20+ GB free space (or set a manual minimum of at least 16-32 GB in Windows Virtual Memory settings), then reboot.")
        $hints.Add("Close memory-heavy apps (web browsers, Discord, IDEs) before launching, or switch to a lighter VRAM/memory preset.")
        $fixes.Add("pagefile"); $fixes.Add("lower_preset")
    }

    # Priority 1b: General OOM / Allocation Refusal (without commit-limit 1455)
    if (-not $title -and $combined -match '(?i)(out of memory:\s*an allocation of \d+ bytes was refused|LLVM ERROR:\s*out of memory|memory allocation of \d+ bytes failed|0x8007000e|E_OUTOFMEMORY)') {
        $title = "Out of Memory / Pagefile Too Small"
        $hints.Add("Windows ran out of memory or VRAM during shader compilation or world streaming.")
        $hints.Add("Click 'Fix Pagefile (Admin)' to set System Managed pagefile (keep 20+ GB free on your system drive).")
        $hints.Add("Close browsers/apps before launching, or switch to a lighter VRAM preset.")
        $fixes.Add("pagefile"); $fixes.Add("lower_preset")
    }

    # Priority 2: Missing replacement shaders folder
    if (-not $title -and $combined -match '(?i)no replacement shaders') {
        $title = "Missing Replacement Shaders (bin\shader-replace\)"
        $hints.Add("ButterCream could not find its shader-replace\ folder next to bin\$effExeName.")
        $hints.Add("Re-download/re-install the Normal game build from Versions & Download, or clean foreign shaders.")
        $fixes.Add("update_build"); $fixes.Add("clean_shaders")
    }

    # Priority 3: WaterTarget / Wrong GPU / VRAM exhaustion
    if (-not $title -and $combined -match '(?i)WaterTarget:\s*no host copy') {
        $title = "Wrong GPU or Out of VRAM (WaterTarget)"
        $hints.Add("ButterCream could not allocate a host render target - usually caused by launching on an integrated GPU or exceeding VRAM.")
        $hints.Add("Click 'Fix High-Perf GPU' to pin ButterCream to your dedicated GPU, and try a lighter VRAM preset (Max FPS / Series S).")
        $fixes.Add("highperf_dev"); $fixes.Add("lower_preset")
    }

    # Priority 4: MSVCP140 / VCRUNTIME140 old/corrupt VC++ Redistributable (`47-clancy-larp 82ca75c`)
    # Do NOT blame VC++ runtime for 0xC0000005 inside VCRUNTIME140 (e.g. memcpy given a bad pointer/length by caller),
    # and do NOT match a bare substring in $combined when $faultingModule is already known to be a different module.
    $isCrtMod = ($faultingModule -match '(?i)^(msvcp140|vcruntime140)') -or ([string]::IsNullOrEmpty($faultingModule) -and ($combined -match '(?i)\b(msvcp140|vcruntime140)[^\s]*\.dll'))
    $isCrtLoaderOrAbi = ($effectiveCode -in @(-1073741515, -1073741511, -1073741701, -1073741795)) -or ($faultingModule -match '(?i)^msvcp140' -and $effectiveCode -eq -1073741819 -and $combined -match '(?i)(?:read|write)\s+0x[0-9a-f]{1,3}\b')
    if (-not $title -and $isCrtMod -and $isCrtLoaderOrAbi) {
        $siteTag = if ($faultingModule) { " ($faultingModule+$faultingOffset)" } else { "" }
        $title = "Outdated or Corrupt Visual C++ Runtime$siteTag"
        $hints.Add("Crash inside Microsoft Visual C++ runtime (MSVCP140 / VCRUNTIME140). Install or repair the latest Microsoft Visual C++ 2015-2022 Redistributable (x64): https://aka.ms/vs/17/release/vc_redist.x64.exe")
        $hints.Add("After installing VC++ Redistributable, restart Windows and re-run 'Check Runtime DLLs'.")
        $fixes.Add("dlls"); $fixes.Add("update_build")
    }

    # Priority 5: Rust panic
    if (-not $title) {
        $panicLine = $tailLines | Where-Object { $_ -match "^thread '.*' (\(\d+\) )?panicked at " -and $_ -notmatch 'cannot unwind' } | Select-Object -Last 1
        if ($panicLine) {
            $title = "Internal Runtime Panic"
            $hints.Add($panicLine.Trim())
            $hints.Add("Click 'Report Bug (Zip Logs + GitHub Issues)' below so the sanitized log can be investigated.")
            $fixes.Add("clean_shaders")
        }
    }

    # Priority 6: Launch failure or CLI Error block on exit code 1
    if (-not $title -and $effectiveCode -eq 1) {
        $launchErrLine = $tailLines | Where-Object { $_ -match '^\s*\[ERROR\]\s+Failed to launch\s+' } | Select-Object -Last 1
        if ($launchErrLine) {
            if (Test-IsAppControlBlockMessage $launchErrLine) {
                $title = "Blocked by Windows Smart App Control ($effExeName)"
                $hints.Add("Windows blocked bin\$effExeName (unsigned or new build). Your game files and launcher update are NOT broken.")
                $hints.Add("Confirm: Event Viewer -> Microsoft -> Windows -> CodeIntegrity -> Operational (Event ID 3077).")
                $hints.Add("Fix: Windows Security -> App & browser control -> Smart App Control (no folder exclusions; turning Off may require a Windows reset to re-enable). Managed PCs (WDAC/AppLocker): allow-list the folder/hash, or try a previously allowed build.")
                $fixes.Add("update_build"); $fixes.Add("system_check")
            } else {
                $title = "Failed to Launch $effExeName"
                $hints.Add($launchErrLine.Trim())
                $hints.Add("Check Windows Security > Protection history in case Defender/Smart App Control quarantined or blocked bin\$effExeName.")
                $hints.Add("If bin\$effExeName is missing or corrupted, open Versions & Download... to reinstall the build.")
                $fixes.Add("update_build"); $fixes.Add("dlls"); $fixes.Add("system_check")
            }
        } else {
            $errLine = $tailLines | Where-Object { $_ -match '^\s*Error:\s*' } | Select-Object -Last 1
            if ($errLine) {
                $title = "Startup / Configuration Error"
                $hints.Add($errLine.Trim())
                $hints.Add("Verify your Game Folder and Runtime DLLs in Setup, or click 'Report Bug' if the error persists.")
                $fixes.Add("dlls"); $fixes.Add("verify_game")
            }
        }
    }

    # Priority 7: C++ exception (0xE06D7363 = -529697949)
    if (-not $title -and $effectiveCode -eq -529697949) {
        $title = "C++ Exception (0xE06D7363)"
        $ctxLine = $tailLines | Where-Object { $_ -match '(?i)(title said:|C\+\+ .* thrown)' } | Select-Object -Last 1
        if ($ctxLine) { $hints.Add($ctxLine.Trim()) }
        if ($combined -match '(?i)887a0005') {
            $hints.Add("GPU Device Removed (0x887A0005): Apply NVIDIA Shader Heap fix, try textures 1 level lower, and update GPU driver. (A longer TDR timeout only helps slow shaders, not a stopped card.)")
            $fixes.Add("gpu_heap"); $fixes.Add("lower_preset")
        } elseif ($combined -match '(?i)887e0003') {
            $hints.Add("D3D12 Agility SDK mismatch (0x887E0003): Run 'Check Runtime DLLs' to refresh D3D12Core.dll 1.621+.")
            $fixes.Add("dlls")
        } elseif ($combined -match '(?i)8007000e') {
            $hints.Add("Out of memory / VRAM (0x8007000E): Set pagefile to System Managed and try Max FPS or lower RT.")
            $fixes.Add("pagefile"); $fixes.Add("lower_preset")
        } elseif ($combined -match '(?i)(sl\.|mfgunlocker|nvngx)') {
            $hints.Add("Crash inside DLSS / Streamline / MFGUnlocker: Disable MFGUnlocker in Tab 3 or refresh DLSS DLLs.")
            $fixes.Add("dlls")
        } else {
            $hints.Add("Check Runtime DLLs, NVIDIA Shader Heap, or submit the zipped log via Report Bug.")
            $fixes.Add("gpu_heap"); $fixes.Add("dlls")
        }
    }

    # Priority 8: Known NTSTATUS / HRESULT codes (using $effectiveCode so primary exception wins over 0xC0000409!)
    if (-not $title) {
        $siteSuffix = if ($faultingModule) { " in $faultingModule+$faultingOffset" } else { "" }
        switch ($effectiveCode) {
            -1073741819 {
                $title = "Access Violation (0xC0000005)$siteSuffix"
                if ($Code -eq -1073740791) {
                    $hints.Add("Primary fault was 0xC0000005$siteSuffix (process then terminated via fail-fast 0xC0000409).")
                } elseif ($Code -eq -2147483645) {
                    $hints.Add("Primary fault was 0xC0000005$siteSuffix (game crash reporter then stopped at breakpoint 0x80000003).")
                }
                if ($faultingModule -match '(?i)amdxc64\.dll' -or $combined -match '(?i)amdxc64\.dll') {
                    $hints.Add("AMD driver shader compiler crash (amdxc64.dll): Clear the shader cache so broken cached DXIL is rebuilt, and make sure you are on the latest ButterCream release and AMD Adrenalin driver.")
                    $fixes.Add("clear_cache"); $fixes.Add("update_build")
                }
                if ($faultingModule -match '(?i)nvwgf2umx\.dll' -or $combined -match '(?i)nvwgf2umx\.dll') {
                    if ($combined -match '(?i)nvwgf2umx\.dll\+(0x(?:7c9c79|528d58|460b97|fd8ab9|b1722c|b17200))\b') {
                        $nvOff = $Matches[1].ToLowerInvariant()
                        if ($nvOff -eq '0x7c9c79') {
                            $hints.Add("Known NVIDIA driver crash signature (nvwgf2umx.dll+0x7c9c79 - command-list queue mismatch / driver 621.47 era): update ButterCream & NVIDIA driver, and clear shader cache.")
                        } else {
                            $hints.Add("Known NVIDIA 621.47 driver crash signature (nvwgf2umx.dll+$nvOff - shader compiler / SetPipelineState fault): update ButterCream & try another NVIDIA driver version, and clear shader cache.")
                        }
                        $fixes.Add("update_build"); $fixes.Add("clear_cache")
                    }
                    $hints.Add("NVIDIA driver crash (nvwgf2umx.dll): Apply NVIDIA Shader Heap + DXCache Isolation, update your NVIDIA driver, and close overlays (RTSS / Afterburner / OBS).")
                    $fixes.Add("gpu_heap"); $fixes.Add("check_conflicts")
                }
                if ($faultingModule -match '(?i)(igd12|igc|igd)' -or $combined -match '(?i)igd12(um|dxva|umd)') {
                    $hints.Add("Intel GPU driver crash ($faultingModule): Update your Intel Arc/Iris graphics driver and clear the shader cache.")
                    $fixes.Add("clear_cache"); $fixes.Add("update_build")
                }
                if ($faultingModule -match '(?i)^(vcruntime140|msvcp140)') {
                    $hints.Add("Fault occurred inside $faultingModule (typically a bad pointer or length passed by the game/runtime to memcpy or CRT, not a corrupt VC++ install). Share this bug report via Report Bug.")
                    if ($combined -match '(?i)RBF resource failed its content check') {
                        $hints.Add("Pause-menu RBF mismatch detected right before crash: update to ButterCream 4.0.1+ (or temporarily set exit_game = off in settings.ini).")
                        $fixes.Add("update_build")
                    }
                }
                if ($combined -match '(?i)(\+0x2215c35|\+0x23cf683)') {
                    $hints.Add("Game 30s watchdog timeout hit while compiling shaders or after the GPU stopped responding. Use Pre-compile mode; during play, lower textures or update the GPU driver (longer TDR does not fix a stopped card).")
                    $fixes.Add("lower_preset"); $fixes.Add("gpu_heap")
                }
                if ($hints.Count -eq 0 -or ($hints.Count -eq 1 -and $Code -eq -1073740791)) {
                    $hints.Add("Often caused by conflicting overlays (MSI Afterburner / RTSS / OBS), foreign shaders, or stale GPU shader cache.")
                    $hints.Add("Close overlays, audit foreign shaders, or clear the shader cache and retry.")
                    $fixes.Add("clean_shaders"); $fixes.Add("clear_cache"); $fixes.Add("check_conflicts")
                }
            }
            -2005270523 {
                $title = "GPU Device Removed (0x887A0005)"
                $hints.Add("The GPU stopped responding (device removed). NVIDIA: Apply Shader Heap + Isolated DXCache; update your GPU driver.")
                $hints.Add("On 8-12 GB VRAM GPUs, switch to Max FPS / Standard Series S or lower Ray Tracing / Texture Detail.")
                $hints.Add("Note: Raising Windows TDR timeout only helps slow shader/RT compilation - it does not fix a stopped card (can turn a stop into a 30s freeze).")
                $fixes.Add("gpu_heap"); $fixes.Add("lower_preset")
            }
            -2005270522 {
                $title = "GPU Device Hung / Timeout (0x887A0006)"
                $hints.Add("Windows TDR reset the GPU while executing a long shader/frame. Raise TDR (10s) if this happens during heavy compilation/RT, or lower textures/RT if the card itself stopped.")
                $hints.Add("On NVIDIA GPUs, apply Shader Heap fix and close overlays (RTSS / Afterburner).")
                $fixes.Add("tdr"); $fixes.Add("gpu_heap")
            }
            -1073740791 {
                $title = "Fail-Fast / Fatal Error (0xC0000409)$siteSuffix"
                if ($combined -match '(?i)nvwgf2umx\.dll\+0xfd8ab9\b') {
                    $hints.Add("Known NVIDIA 621.47 driver crash signature (nvwgf2umx.dll+0xfd8ab9 - SetPipelineState abort): update ButterCream & try another NVIDIA driver version, and clear shader cache.")
                    $fixes.Add("update_build"); $fixes.Add("clear_cache")
                }
                $hints.Add("Process terminated with fail-fast (0xC0000409). Common causes: running on integrated graphics (laptops), out of VRAM/pagefile, or an unlogged driver/runtime abort.")
                $hints.Add("Click 'Fix High-Perf GPU' to force your dedicated GPU, ensure Pagefile is System Managed, and try Max FPS / Series S on 8-12 GB GPUs.")
                $fixes.Add("highperf_dev"); $fixes.Add("lower_preset"); $fixes.Add("pagefile")
            }
            -2147483645 {
                $title = "Title Assert / Breakpoint (0x80000003)$siteSuffix"
                if ($combined -match '(?i)\+0x1330a44') {
                    $hints.Add("Corrupt or incomplete .rpf archive detected (+0x1330a44). Verify all .rpf files in your game folder (check file sizes, re-copy from backup, and ensure no cloud-only OneDrive placeholders).")
                    $fixes.Add("verify_game")
                } elseif ($combined -match '(?i)\+0x3e42541') {
                    $hints.Add("Missing texture DB file! Verify '<game_dir>\data\ttdb\graphics\ttdb_graphics.ttpf' exists (34,411,776 bytes).")
                    $fixes.Add("verify_game")
                } elseif ($combined -match '(?i)\+0x247af2d') {
                    $hints.Add("Custom output resolution assert at startup. Reset F10 resolution to default or update to the latest build.")
                    $fixes.Add("reset_f10"); $fixes.Add("update_build")
                } elseif ($combined -match '(?i)\+0x2237178') {
                    $hints.Add("Missing, renamed, or corrupt appdata0.rpf in your game folder. Check that appdata0.rpf is present under its exact name (a copy may have renamed it to appdata0 (1).rpf), sits right beside game_scarlett_master.exe, and is not 0 bytes or cloud-only.")
                    $fixes.Add("verify_game")
                } elseif ($combined -match '(?i)\+0x2219650' -and $combined -match '(?i)\brdx\s*=\s*(?:0x)?0*882000\b') {
                    $hints.Add("Series S Native/DLAA render-target assert: Keep upscaling enabled (scale < 1.0) on Series S, or use Series X.")
                    $fixes.Add("lower_preset")
                } elseif ($combined -match '(?i)\+0x2219650') {
                    $hints.Add("Title allocator OOM trap (sysMemAllocator): Ensure your stream/card budget is not forced too low, set Pagefile to System Managed, and update to the latest build.")
                    $fixes.Add("update_build"); $fixes.Add("pagefile"); $fixes.Add("lower_preset")
                } else {
                    $hints.Add("Verify your game folder (especially data\ttdb\graphics\ttdb_graphics.ttpf) and check the log excerpt below.")
                    $fixes.Add("verify_game"); $fixes.Add("reset_f10")
                }
            }
            -1073741515 {
                $title = "Missing System DLL / VC++ Runtime (0xC0000135)"
                $hints.Add("A required runtime DLL could not be loaded. Click 'Check Runtime DLLs' or install the Microsoft Visual C++ 2015-2022 x64 Redistributable (aka.ms/vs/17/release/vc_redist.x64.exe).")
                $fixes.Add("dlls"); $fixes.Add("update_build")
            }
            -1073741795 {
                $title = "Unsupported CPU Instruction / Missing AVX2 (0xC000001D)"
                $hints.Add("ButterCream requires a CPU with x86-64-v3 (AVX2 & SSE4.2) support.")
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

    # Priority 9: Generic fallback helper for any other unexpected exit
    if (-not $title) {
        $title = "Unexpected Exit (Code $Code / $hexStr)"
        $hints.Add("ButterCream exited unexpectedly without matching a known crash signature.")
        $hints.Add("Try checking Runtime DLLs, closing overlays (Afterburner/RTSS/OBS), or lowering VRAM preset.")
        $hints.Add("Click 'Report Bug (Zip Logs + GitHub Issues)' to bundle a sanitized log zip and share it on GitHub.")
        $fixes.Add("gpu_heap"); $fixes.Add("dlls"); $fixes.Add("clean_shaders")
    }

    # Q-2.2 Wave 22/23 forensics: RTSSHooks64 + sl.dlss_g clash, .rpf +0x1330a44, <4 GiB ASLR, first DXGI HRESULT, anti-malware warning
    $hasRtss = (($thirdPartyModules | Where-Object { $_ -match '(?i)rtsshooks64' }).Count -gt 0) -or ($combined -match '(?i)RTSSHooks64')
    $hasSlDlssG = (($thirdPartyModules | Where-Object { $_ -match '(?i)sl\.dlss_g' }).Count -gt 0) -or ($combined -match '(?i)sl\.dlss_g')
    if ($hasRtss -and $hasSlDlssG) {
        $hints.Insert(0, "Overlay clash detected: RTSSHooks64 (RivaTuner/Afterburner) + sl.dlss_g (Streamline Frame Gen) loaded together. Close RTSS/Afterburner or switch Frame Gen backend off Streamline.")
        if (-not ($fixes -contains "check_conflicts")) { $fixes.Insert(0, "check_conflicts") }
    }
    if ($combined -match '(?i)\+0x1330a44' -and -not (($hints -join " ") -match '0x1330a44')) {
        $hints.Add("Possible corrupt .rpf game archive (+0x1330a44). Re-verify all .rpf files beside game_scarlett_master.exe.")
        if (-not ($fixes -contains "verify_game")) { $fixes.Add("verify_game") }
    }
    if ($combined -match '(?i)(ASLR|below 4\s*GiB|under 4\s*GiB|<\s*4\s*GiB|0x00000000[0-9a-f]{8}\s+reserved|address space.*4\s*GiB)') {
        $hints.Add("Low <4 GiB virtual address space / ASLR layout conflict detected. Close resident injectors/overlays and reboot Windows to refresh address-space layout.")
    }
    if ($firstDxgi) {
        $dxLine = "First DXGI HRESULT: $($firstDxgi.Code) - $($firstDxgi.Description)"
        if (-not (($hints -join " ") -match [regex]::Escape($firstDxgi.Code))) {
            $hints.Add($dxLine)
        } elseif ($hints -notcontains $dxLine) {
            $hints.Add($dxLine)
        }
    }
    # Prepend loaded-mods hint & retry-without-mods fix first when mods were active (`26-mandy aef848ae9` / `34ae4c2fa`)
    if ($loadedMods.Count -gt 0) {
        $modPreview = if ($loadedMods.Count -gt 5) {
            (($loadedMods | Select-Object -First 5) -join ", ") + " and $($loadedMods.Count - 5) more"
        } else {
            ($loadedMods -join ", ")
        }
        $hints.Insert(0, "Mods were loaded ($modPreview): try launching once without mods first (LARP_NO_MODS=1) - a mod runs in the game process and can look like a game or GPU driver crash.")
        $fixes.Insert(0, "retry_no_mods")
    }
    $hints.Add("Security reminder: Never run commands, scripts, or downloads posted in replies to crash reports - it is malware. We never ask for that.")

    # Build a concise, relevant log excerpt (up to 28 lines, BacktraceBreakpad noise stripped)
    $cleanTail = Strip-BreakpadNoiseLines $tailLines
    $errMatches = @($cleanTail | Where-Object { $_ -match '(?i)(error|panic|assert|exception|fatal|0x[0-9a-f]{6,}|removed|hung|failed|WaterTarget|amdxc64|nvwgf2umx|msvcp140|vcruntime140|ttdb_graphics|1455|commit limit|ERROR_COMMITMENT_LIMIT|missing=|shader_model|mesh_tier|barycentrics|page fault|breadcrumbs|out of memory|RTSSHooks64|sl\.dlss_g|1330a44)' } | Select-Object -Last 12)
    $endTail = @($cleanTail | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Last 16)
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
        $excerpt = ($excerpt + "`r`n--- crashes.log ---`r`n" + ((Strip-BreakpadNoiseLines ($recentCrashText -split "`r?`n")) -join "`r`n").Trim()).Trim()
    }

    $primaryLine = if ($primaryExc) {
        $primaryExc.RawLine
    } elseif ($hwRefusal -and $hwRefusal.Matched) {
        $hwRefusal.RawLine
    } elseif ($bestCrashEntry -and $bestCrashEntry.Found -and -not [string]::IsNullOrWhiteSpace($bestCrashEntry.PrimaryLine)) {
        $bestCrashEntry.PrimaryLine
    } elseif ($errMatches.Count -gt 0) {
        [string]$errMatches[$errMatches.Count - 1]
    } else {
        ""
    }

    return [PSCustomObject]@{
        timestamp          = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        exitCode           = $Code
        exitHex            = $hexStr
        exceptionCode      = $exceptionCode
        exceptionHex       = $exceptionHex
        faultingModule     = $faultingModule
        faultingOffset     = $faultingOffset
        loadedMods         = @($loadedMods)
        thirdPartyModules  = @($thirdPartyModules)
        viperVersion       = $viperDiagVer
        viperMods          = @($viperDiagMods)
        viperViseState     = $viperDiagVise
        viperRefused       = @($viperDiagRefused)
        hardwareRefusal    = $hwRefusal
        selectedCrashEntry = $bestCrashEntry
        firstDxgiHresult   = if ($firstDxgi) { $firstDxgi.Code } else { "" }
        primaryLine        = $primaryLine
        channel        = $effChannel
        diagProfile    = if ($isDiag) { "full" } else { $normDiagProfile }
        preset         = $effPreset
        build          = $effBuild
        title          = $title
        hints          = @($hints)
        fixes          = @($fixes | Select-Object -Unique)
        logFile        = $SessionLogPath
        frameCsvFile   = if ($effFrameCsv -and (Test-Path -LiteralPath $effFrameCsv -PathType Leaf)) { $effFrameCsv } else { "" }
        phaseLogFile   = if ($effPhaseLog -and (Test-Path -LiteralPath $effPhaseLog -PathType Leaf)) { $effPhaseLog } else { "" }
        excerpt        = $excerpt
    }
}

# Record exact session metadata on EVERY exit (clean exit 0, Ctrl+C, or crash) so Bug Reports
# accurately reflect Diag Profile, loaded mods, and exact play-session log/CSV/phase files.
$sessLoadedMods = @()
$sessThirdPartyMods = @()
$sessViperVer = ""
$sessViperVise = ""
$sessViperMods = @()
$sessViperRefused = @()
if (Test-Path -LiteralPath $logFile -PathType Leaf) {
    try {
        $sessLines = @(Get-Content -LiteralPath $logFile -TotalCount 400 -ErrorAction SilentlyContinue)
        if ($sessLines.Count -gt 0 -and (Get-Command Get-LoadedModsFromLines -ErrorAction SilentlyContinue)) {
            $sessLoadedMods = @(Get-LoadedModsFromLines -Lines $sessLines)
        }
        if ($sessLines.Count -gt 0 -and (Get-Command Get-ThirdPartyModulesFromLines -ErrorAction SilentlyContinue)) {
            $sessThirdPartyMods = @(Get-ThirdPartyModulesFromLines -Lines $sessLines)
        }
    } catch {}
}
if (Get-Command Read-ViperSessionStatus -ErrorAction SilentlyContinue) {
    try {
        $vstSess = Read-ViperSessionStatus -RootDir $rootDir
        if ($vstSess -and $vstSess.Found) {
            $sessViperVer = [string]$vstSess.CoreVersion
            $sessViperVise = [string]$vstSess.ViseState
            $sessViperMods = @($vstSess.ModsLoaded)
            $sessViperRefused = @($vstSess.ModsRefused)
            foreach ($vmS in $sessViperMods) {
                $vtS = "VIper:$vmS"
                if ($sessLoadedMods -notcontains $vtS) { $sessLoadedMods += $vtS }
            }
            if ($sessViperVise -and $sessViperVise -notin @("", "disabled")) {
                $vtV = "VIper:VISE($sessViperVise)"
                if ($sessLoadedMods -notcontains $vtV) { $sessLoadedMods += $vtV }
            }
        }
    } catch {}
}
$sessCrashed = ($exitCode -ne 0 -and $exitCode -ne -1073741510)
$sessHex = ("0x{0:X8}" -f ($exitCode -band 0xFFFFFFFF))
$sessDiagProf = if ($isDiag) { "full" } else { $normDiagProfile }
$sessObj = [PSCustomObject]@{
    sessionId    = $ts
    timestamp    = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    exitCode     = $exitCode
    exitHex      = $sessHex
    crashed      = $sessCrashed
    channel      = $Channel
    diagProfile  = $sessDiagProf
    preset       = $Preset
    build        = $buildMetaText
    logFile      = $logFile
    frameCsvFile = if ($effFrameCsv -and (Test-Path -LiteralPath $effFrameCsv -PathType Leaf)) { $effFrameCsv } else { "" }
    phaseLogFile = if ($effPhaseLog -and (Test-Path -LiteralPath $effPhaseLog -PathType Leaf)) { $effPhaseLog } else { "" }
    loadedMods   = @($sessLoadedMods)
    thirdPartyModules = @($sessThirdPartyMods)
    viperVersion = $sessViperVer
    viperMods    = @($sessViperMods)
    viperViseState = $sessViperVise
    viperRefused = @($sessViperRefused)
}
try {
    [System.IO.File]::WriteAllText($lastSessionJsonPath, ($sessObj | ConvertTo-Json -Depth 4), $utf8NoBom)
} catch {}

# Clear stale last-crash.json after a clean exit so future non-crash bug reports don't attach an old crash;
# also count down auto light-DRED (LARP_D3D12_DRED=hw) across 3 clean exits.
if ($exitCode -eq 0) {
    if (Test-Path -LiteralPath $lastCrashJsonPath -PathType Leaf) {
        try { Remove-Item -LiteralPath $lastCrashJsonPath -Force -ErrorAction SilentlyContinue } catch {}
    }
    if (-not $NoGpuCrashAuto -and $gpuDetailsRemaining -gt 0) {
        $nextRem = $gpuDetailsRemaining - 1
        try {
            if ($nextRem -le 0) {
                Remove-Item -LiteralPath $gpuDetailsStatePath -Force -ErrorAction SilentlyContinue
            } else {
                $gdObj = [PSCustomObject]@{ remainingCleanExits = $nextRem; updatedAt = (Get-Date).ToUniversalTime().ToString("o") }
                [System.IO.File]::WriteAllText($gpuDetailsStatePath, ($gdObj | ConvertTo-Json -Compress), $utf8NoBom)
            }
        } catch {}
    }
}

$sessDurationMin = [Math]::Round(([Math]::Max(0.0, ([DateTime]::UtcNow - $sessionStartUtc).TotalMinutes)), 2)
$sessCrashTitle = ""
$diag = $null
# Ignore normal exit (0) and Ctrl+C (-1073741510 / 0xC000013A)
if ($sessCrashed) {
    $diag = Get-CrashDiagnosis -Code $exitCode -SessionLogPath $logFile
    $sessCrashTitle = [string]$diag.title
    $isGpuOrWatchdogCrash = ($exitCode -in @(-2005270523, -2005270522, -2005270521)) -or
        ($sessCrashTitle -match '(?i)(GPU Device|device removed|device hung|watchdog|0x887A|DRED|nvwgf2um|amdxc64)') -or
        ([string]$diag.excerpt -match '(?i)(0x887a000[567]|host gpu failure|30\s*s.*watchdog|\+0x2215c35|\+0x23cf683)')
    if (-not $NoGpuCrashAuto -and $isGpuOrWatchdogCrash) {
        try {
            $gdArm = [PSCustomObject]@{ remainingCleanExits = 3; armedAt = (Get-Date).ToUniversalTime().ToString("o"); lastReason = $sessCrashTitle }
            [System.IO.File]::WriteAllText($gpuDetailsStatePath, ($gdArm | ConvertTo-Json -Compress), $utf8NoBom)
            if ($diag.hints -is [System.Collections.IList]) {
                $diag.hints.Add("Auto-armed light GPU crash details (LARP_D3D12_DRED=hw) for the next 3 clean runs.")
            }
        } catch {}
    }
    try {
        $crashJson = $diag | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($lastCrashJsonPath, $crashJson, $utf8NoBom)
    } catch {}
}

# Append compact 1-line JSONL record for Play Report crash-frequency history (trimmed to last 100 runs)
try {
    $histJsonlPath = Join-Path $logsDir "session-history.jsonl"
    $histRow = [PSCustomObject]@{
        sessionId    = $ts
        timestamp    = $sessObj.timestamp
        durationMin  = $sessDurationMin
        exitCode     = $exitCode
        exitHex      = $sessHex
        crashed      = $sessCrashed
        crashTitle   = $sessCrashTitle
        channel      = $Channel
        diagProfile  = $sessDiagProf
        preset       = $Preset
        build        = $buildMetaText
        logFile      = $logFile
        frameCsvFile = $sessObj.frameCsvFile
    }
    $histLine = ($histRow | ConvertTo-Json -Compress)
    $existingHist = @()
    if (Test-Path -LiteralPath $histJsonlPath -PathType Leaf) {
        $existingHist = @(Get-Content -LiteralPath $histJsonlPath -ErrorAction SilentlyContinue | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    }
    $existingHist += $histLine
    if ($existingHist.Count -gt 100) {
        $existingHist = @($existingHist[($existingHist.Count - 100)..($existingHist.Count - 1)])
    }
    [System.IO.File]::WriteAllLines($histJsonlPath, [string[]]$existingHist, $utf8NoBom)
} catch {}

if ($sessCrashed -and $diag) {

    Write-Host ""
    Write-Host ("ButterCream [$Channel] exited with code $exitCode ($($diag.exitHex)).") -ForegroundColor Red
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

if (-not $NoLaunch) {
    try {
        $isAmdForCache = $isRx9000Detected -or ($GpuNameOverride -match '(?i)\b(AMD|RADEON)\b') -or (Get-LocalAmdGpuStatus)
        if ($isAmdForCache) {
            $amdStatePath = Join-Path $cacheDir "amd-dxccache-state.json"
            $amdSnap = $null
            if (Test-Path -LiteralPath $amdStatePath -PathType Leaf) {
                try { $amdSnap = (Get-Content -LiteralPath $amdStatePath -Raw -ErrorAction Stop) | ConvertFrom-Json } catch { $amdSnap = $null }
            }
            $amdCur = Get-AmdDxcCacheSnapshot -ExePathOrName $exeName
            $amdLogTail = @()
            if (Test-Path -LiteralPath $logFile -PathType Leaf) {
                $amdLogTail = @(Get-Content -LiteralPath $logFile -Tail 4000 -ErrorAction SilentlyContinue)
            }
            $amdCheck = Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $amdSnap -Current $amdCur -LogLines $amdLogTail
            if ($amdCheck.ShouldWarn) {
                Write-Host ""
                Write-Host ("[AMD DxcCache] " + $amdCheck.Message) -ForegroundColor Yellow
                Update-AmdDxcCacheLastWarn -StatePath $amdStatePath -Snapshot $amdSnap -Current $amdCur
            }
        }
    } catch {}
}

exit $exitCode
