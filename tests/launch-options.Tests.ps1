#Requires -Version 5.1
<#
  ButterCreme Launcher Automated Test Suite (PowerShell 5.1 compatible, zero external dependencies).
  Validates:
    - P0 Crash Helper parsing (unhandled exception priority over 0xC0000409, VC++ redist, loaded mods, 1200-byte GitHub URL cap)
    - F10 Upscaler Scale unlock (settings.ini [picture] upscaler_mode instead of LARP_UPSCALER_SCALE env lock)
    - W8E-1 3 new graphics settings (ambient_lighting_quality, particle_lighting_quality, volumetrics_raymarch_quality)
    - PS5 Pro 50-option preset, UMA Auto Mode preset, -CacheDir, -DisableMods
    - Growing-pagefile warning, NVIDIA PCI VEN_10DE fallback + Workstation GPU names
    - Foreign settings.ini audit & SHA-256 verified backup + corrupt NUL-byte protection + atomic retry I/O
    - OptiScaler detection / park / restore without touching OptiScaler.ini
    - Cross-fork safe save importer (saves.ps1), BuildView progress parser (buildview.ps1),
      Offline HDR Calibrator tone mapper (hdrshots.ps1), Visual controls.ini editor (controls-editor.ps1)
#>

$ErrorActionPreference = "Stop"

$repoRoot = Split-Path -Parent $PSScriptRoot
$launcherBinDir = Join-Path $repoRoot "launcher\bin"
$runGamePath  = Join-Path $launcherBinDir "run-game.ps1"
$launcherPath = Join-Path $launcherBinDir "launcher.ps1"
$getDllsPath  = Join-Path $launcherBinDir "get-dlls.ps1"

$script:passed = 0
$script:failed = 0
$script:failures = New-Object System.Collections.Generic.List[string]

function Assert-True([bool]$Cond, [string]$Message) {
    if ($Cond) {
        $script:passed++
    } else {
        $script:failed++
        $script:failures.Add($Message)
        Write-Host ("  [FAIL] " + $Message) -ForegroundColor Red
    }
}

function Assert-Equal($Actual, $Expected, [string]$Message) {
    if ($Actual -eq $Expected) {
        $script:passed++
    } else {
        $script:failed++
        $detail = "$Message (expected='$Expected', actual='$Actual')"
        $script:failures.Add($detail)
        Write-Host ("  [FAIL] " + $detail) -ForegroundColor Red
    }
}

function Assert-Match([string]$Actual, [string]$Pattern, [string]$Message) {
    if ($Actual -match $Pattern) {
        $script:passed++
    } else {
        $script:failed++
        $detail = "$Message (pattern='$Pattern' not found in '$Actual')"
        $script:failures.Add($detail)
        Write-Host ("  [FAIL] " + $detail) -ForegroundColor Red
    }
}

function Get-FunctionsScriptBlock([string]$ScriptPath, [string[]]$FunctionNames) {
    $tokens = $null; $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$tokens, [ref]$errs)
    if ($errs -and $errs.Count -gt 0) {
        throw "Parse errors in $($ScriptPath): $($errs[0].Message)"
    }
    $defs = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)
    $chunks = New-Object System.Collections.Generic.List[string]
    foreach ($fnName in $FunctionNames) {
        $match = $defs | Where-Object { $_.Name -eq $fnName } | Select-Object -First 1
        if (-not $match) { throw "Function '$fnName' not found in $ScriptPath" }
        $chunks.Add($match.Extent.Text)
    }
    return [PSCustomObject]@{
        Count = $chunks.Count
        Block = [scriptblock]::Create(($chunks -join "`r`n`r`n"))
    }
}

$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-tests-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null

try {
    Write-Host "=== 1. Loading Pure Functions via PowerShell 5.1 AST ===" -ForegroundColor Cyan
    $sb1 = Get-FunctionsScriptBlock $runGamePath @(
        "Get-PrimaryUnhandledException",
        "Get-LoadedModsFromLines",
        "Get-CrashDiagnosis",
        "Write-SettingsIniAtomic"
    )
    . $sb1.Block
    Assert-Equal $sb1.Count 4 "Imported 4 testable functions from run-game.ps1"

    $sb2 = Get-FunctionsScriptBlock $launcherPath @(
        "Read-TextFileWithRetry",
        "Write-TextFileAtomicWithRetry",
        "Assert-SettingsIniReadableAndValid",
        "Test-ForeignSettingsIniAudit",
        "Invoke-CleanForeignSettingsIniWithBackup",
        "Get-PagefileAudit",
        "Get-NvidiaGpuClassification",
        "Get-OptiScalerStatus",
        "Invoke-ToggleOptiScalerPark",
        "Limit-Utf8Bytes",
        "Build-GitHubIssueUrl"
    )
    . $sb2.Block
    Assert-Equal $sb2.Count 11 "Imported 11 testable functions from launcher.ps1"

    # Provide minimal script-scoped defaults used by launcher helpers when tested in isolation
    $script:rootDir = $tmpRoot
    $script:binDir  = Join-Path $tmpRoot "bin"
    New-Item -ItemType Directory -Path $script:binDir -Force | Out-Null

    Write-Host "=== 2. P0 Crash Diagnosis Tests (W9E-3 / 01-vodka / 26-mandy) ===" -ForegroundColor Cyan
    # Test 2a: 0xC0000409 exit code with driver 0xC0000005 unhandled exception must NOT misdiagnose as OOM/iGPU
    $nvCrashLines = @(
        "INFO larp: starting title",
        "larp: unhandled exception 0xc0000005 at nvwgf2umx.dll+0x460be7"
    )
    $dNv = Get-CrashDiagnosis -Code (-1073740791) -RawLogLines $nvCrashLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Equal $dNv.exceptionHex "0xC0000005" "Unhandled exception parsed before 0xC0000409 switch"
    Assert-Equal $dNv.faultingModule "nvwgf2umx.dll" "Faulting module extracted cleanly"
    Assert-Match $dNv.title "Access Violation|nvwgf2umx\.dll" "Title reports Access Violation in nvwgf2umx.dll"
    Assert-True ($dNv.title -notmatch 'OOM|Stack Buffer Overrun') "NVIDIA 0xC0000005 not misdiagnosed as OOM/0xC0000409"
    Assert-True (($dNv.fixes -contains "gpu_heap")) "NVIDIA driver crash recommends gpu_heap fix"

    # Test 2b: AMD driver crash recommends clear_cache
    $amdLines = @("larp: unhandled exception 0xc0000005 at amdxc64.dll+0x12ab")
    $dAmd = Get-CrashDiagnosis -Code (-1073740791) -RawLogLines $amdLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Equal $dAmd.faultingModule "amdxc64.dll" "AMD faulting module extracted"
    Assert-True (($dAmd.fixes -contains "clear_cache")) "AMD amdxc64 crash recommends clear_cache"

    # Test 2c: First-chance exception / quoted title log line ignored -> falls through to 0xC0000409
    $quotedLines = @(
        "title said: larp: unhandled exception 0xc0000005 at fake.dll+0x1234",
        "larp: first-chance exception 0xc0000005 at nvwgf2umx.dll+0x9999"
    )
    $dQuoted = Get-CrashDiagnosis -Code (-1073740791) -RawLogLines $quotedLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Equal $dQuoted.exceptionHex "" "Quoted / first-chance lines ignored by exception parser"
    Assert-Match $dQuoted.title "0xC0000409|Fast-Fail" "Falls through cleanly to real 0xC0000409 exit code"

    # Test 2d: MSVCP140 ABI null-deref shows VC++ Redist hint; VCRUNTIME140 bad-pointer AV does not falsely blame VC++
    $vcLines = @("larp: unhandled exception 0xc0000005 at MSVCP140.dll+0x3310 (read 0x0)")
    $dVc = Get-CrashDiagnosis -Code (-1073741819) -RawLogLines $vcLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-True ((($dVc.hints -join " ") -match 'aka\.ms/vs/17/release/vc_redist\.x64\.exe')) "VC++ Redist hint shown for MSVCP140.dll null-deref ABI mismatch"
    $vcPtrLines = @("larp: unhandled exception 0xc0000005 at VCRUNTIME140.dll+0x1234 (read 0x7ff012345678)")
    $dVcPtr = Get-CrashDiagnosis -Code (-1073741819) -RawLogLines $vcPtrLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-True ((($dVcPtr.hints -join " ") -match 'not a corrupt VC\+\+ install')) "VCRUNTIME140 non-null AV does not falsely blame VC++ install"

    # Test 2e: Loaded mods extraction (6+ mods -> lists 5 + 'and 2 more' + retry_no_mods)
    $modLines = @(
        "Mod BetterWeather loaded (mods\BetterWeather.dll)",
        "Mod CustomCars loaded (mods\CustomCars.dll)",
        "Mod FastTravel loaded (mods\FastTravel.dll)",
        "Mod CleanHUD loaded (mods\CleanHUD.dll)",
        "Mod ExtraRadio loaded (mods\ExtraRadio.dll)",
        "Mod PhotoTools loaded (mods\PhotoTools.dll)",
        "Mod NightLights loaded (mods\NightLights.dll)",
        "larp: unhandled exception 0xc0000005 at game_scarlett_master.exe+0x12345"
    )
    $dMod = Get-CrashDiagnosis -Code (-1073741819) -RawLogLines $modLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Equal @($dMod.loadedMods).Count 7 "All 7 loaded mods extracted"
    Assert-Match ([string]$dMod.hints[0]) "and 2 more" "First hint caps mod list at 5 and appends 'and N more'"
    Assert-True (($dMod.fixes -contains "retry_no_mods")) "Loaded mods crash adds retry_no_mods fix action"

    Write-Host "=== 3. F10 Upscaler Unlock & Preset Dry-Run Tests (run-game.ps1 -NoLaunch) ===" -ForegroundColor Cyan
    $fakeGameDir = Join-Path $tmpRoot "fake-game"
    New-Item -ItemType Directory -Path $fakeGameDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $fakeGameDir "game_scarlett_master.exe"), "stub")

    function Invoke-RunGameDryRun([string[]]$ExtraArgs) {
        $allArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $runGamePath, "-GameDir", $fakeGameDir, "-NoLaunch", "-NoPauseOnError") + $ExtraArgs
        $out = & powershell.exe @allArgs 2>&1
        $rc = $LASTEXITCODE
        return [PSCustomObject]@{
            ExitCode = $rc
            Text     = ($out -join "`n")
        }
    }

    foreach ($pCheck in @(
        @{ Preset = "maxfps";      WantScale = "picture\.upscaler_mode=ultra performance" },
        @{ Preset = "balanced";    WantScale = "picture\.upscaler_mode=balanced" },
        @{ Preset = "maxsettings"; WantScale = "picture\.upscaler_mode=quality" },
        @{ Preset = "ps5pro";      WantScale = "picture\.upscaler_mode=quality" },
        @{ Preset = "uma";         WantScale = "picture\.upscaler_mode=performance" }
    )) {
        $dr = Invoke-RunGameDryRun @("-Preset", $pCheck.Preset)
        Assert-Equal $dr.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset '$($pCheck.Preset)'"
        Assert-True ($dr.Text -notmatch 'LARP_UPSCALER_SCALE=') "Preset '$($pCheck.Preset)' NEVER exports LARP_UPSCALER_SCALE (F10 unlocked)"
        Assert-Match $dr.Text $pCheck.WantScale "Preset '$($pCheck.Preset)' writes upscaler_mode to settings.ini [picture]"
    }

    # Test ingame preset does NOT override upscaler_mode
    $drInGame = Invoke-RunGameDryRun @("-Preset", "ingame")
    Assert-Equal $drInGame.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset 'ingame'"
    Assert-True ($drInGame.Text -notmatch 'LARP_UPSCALER_SCALE=') "Preset 'ingame' does not export LARP_UPSCALER_SCALE"
    Assert-True ($drInGame.Text -notmatch 'picture\.upscaler_mode=') "Preset 'ingame' does not overwrite user upscaler_mode"

    # Test PS5 Pro 50-option preset + -LowVramGpu adaptation
    $drPs5Low = Invoke-RunGameDryRun @("-Preset", "ps5pro", "-LowVramGpu")
    Assert-Equal $drPs5Low.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for PS5 Pro + -LowVramGpu"
    Assert-Match $drPs5Low.Text 'picture\.texture_detail=1 level down' "PS5 Pro with -LowVramGpu drops texture_detail 1 level"
    Assert-Match $drPs5Low.Text 'untested\.bvh_quality=ultra' "PS5 Pro writes curated bvh_quality=ultra"
    Assert-Match $drPs5Low.Text 'untested\.global_illumination_quality=high' "PS5 Pro writes global_illumination_quality=high"
    Assert-Match $drPs5Low.Text 'untested\.water_surface_wave_sim_quality=high' "PS5 Pro writes water_surface_wave_sim_quality=high"
    $ps5Line = ($drPs5Low.Text -split "`n" | Where-Object { $_ -like 'DRYRUN_SETTINGS_INI=*' } | Select-Object -First 1)
    $ps5Count = @(($ps5Line -replace '^DRYRUN_SETTINGS_INI=', '') -split ';' | Where-Object { $_ }).Count
    Assert-True ($ps5Count -ge 45) "PS5 Pro writes full ~50-option settings.ini profile (actual=$ps5Count)"

    # Test UMA preset + W8E-1 explicit overrides + -CacheDir + -DisableMods
    $customCache = Join-Path $tmpRoot "custom-cache"
    $drUma = Invoke-RunGameDryRun @(
        "-Preset", "uma",
        "-CacheDir", $customCache,
        "-DisableMods",
        "-AmbientLightingQuality", "low",
        "-ParticleLightingQuality", "medium",
        "-VolumetricsRaymarchQuality", "ultra"
    )
    Assert-Equal $drUma.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for UMA + W8E-1 overrides"
    Assert-Match $drUma.Text '--console series-s' "UMA preset selects series-s"
    Assert-Match $drUma.Text 'LARP_RAY_TRACING=reduced' "UMA preset selects reduced RT"
    Assert-Match $drUma.Text 'LARP_RT_MINIMIZE_MEMORY=1' "UMA preset enables RT minimize memory"
    Assert-Match $drUma.Text 'LARP_NO_MODS=1' "-DisableMods exports LARP_NO_MODS=1"
    Assert-Match $drUma.Text ([regex]::Escape("LARP_CACHE_DIR=$customCache")) "-CacheDir overrides LARP_CACHE_DIR"
    Assert-Match $drUma.Text 'untested\.ambient_lighting_quality=low' "W8E-1 -AmbientLightingQuality propagates"
    Assert-Match $drUma.Text 'untested\.particle_lighting_quality=medium' "W8E-1 -ParticleLightingQuality propagates"
    Assert-Match $drUma.Text 'untested\.volumetrics_raymarch_quality=ultra' "W8E-1 -VolumetricsRaymarchQuality propagates"

    Write-Host "=== 4. GitHub Issue URL 1,200-Byte Cap & Hardware Labeling (47-clancy-larp) ===" -ForegroundColor Cyan
    $hugeLine = "ERROR: " + ("X" * 3000)
    $mockCrashHuge = [PSCustomObject]@{
        title        = "GPU Fault"
        exceptionHex = "0xC0000005"
        primaryLine  = $hugeLine
    }
    $mockGpu = [PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4080"; VramGb = 16 }
    $url = Build-GitHubIssueUrl -RepoSlug "edwardteach247/ButterCream" -CrashReport $mockCrashHuge -GpuInfo $mockGpu -RamGb 32.0 -MaxCrashBytes 1200
    Assert-Match $url '^https://github\.com/edwardteach247/ButterCream/issues/new\?' "GitHub Issue URL uses gameRepo"
    $decodedUrl = [Uri]::UnescapeDataString($url)
    Assert-Match $decodedUrl '16 GB VRAM' "Issue body explicitly labels GPU VRAM"
    Assert-Match $decodedUrl 'System RAM: 32 GB' "Issue body explicitly labels System RAM"
    $bodyPart = ($url -split '&body=', 2)[1]
    $decodedBody = [Uri]::UnescapeDataString($bodyPart)
    $crashBlock = ([regex]::Match($decodedBody, '(?s)```\n(.*?)\n```')).Groups[1].Value
    $crashBytes = [System.Text.Encoding]::UTF8.GetByteCount($crashBlock)
    Assert-True ($crashBytes -le 1200) "Quoted crash snippet strictly capped <= 1200 UTF-8 bytes (actual=$crashBytes)"

    Write-Host "=== 5. Growing Pagefile Audit (46-ravana 58de8aa9) ===" -ForegroundColor Cyan
    $pfGrow = Get-PagefileAudit -RamGb 32.0 -PagingFilesOverride @("C:\pagefile.sys 32768 49152")
    Assert-Equal $pfGrow.Status "WARN" "InitialSize < MaximumSize triggers WARN"
    Assert-True $pfGrow.IsGrowingManual "IsGrowingManual flag set when Initial < Max"
    Assert-Match $pfGrow.Value '32\.0 GiB.*48\.0 GiB' "Growing pagefile value shows both GiB sizes"

    $pfFixed = Get-PagefileAudit -RamGb 32.0 -PagingFilesOverride @("C:\pagefile.sys 49152 49152")
    Assert-Equal $pfFixed.Status "PASS" "Fixed Initial == Max >= 48 GiB returns PASS"
    Assert-True (-not $pfFixed.IsGrowingManual) "Fixed pagefile is not flagged as growing"

    $pfManaged = Get-PagefileAudit -RamGb 32.0 -PagingFilesOverride @("C:\pagefile.sys 0 0")
    Assert-Equal $pfManaged.Status "PASS" "System Managed pagefile returns PASS"

    Write-Host "=== 6. NVIDIA PCI Fallback & Workstation GPU Classification (26-mandy / 03-gimzzy) ===" -ForegroundColor Cyan
    $g50 = Get-NvidiaGpuClassification -Name "1wtIRo5E UdiDAR" -PnpDeviceId "PCI\VEN_10DE&DEV_2B85&SUBSYS_000010DE"
    Assert-True $g50.IsNvidia "PCI VEN_10DE detected despite scrambled name"
    Assert-Equal $g50.Series 50 "DEV_2B85 resolves to RTX 50 series via PCI fallback"
    Assert-True $g50.DetectedByPciFallback "DetectedByPciFallback set to true"

    $g40 = Get-NvidiaGpuClassification -Name "Unknown Display" -PnpDeviceId "PCI\VEN_10DE&DEV_2820"
    Assert-Equal $g40.Series 40 "DEV_2820 resolves to RTX 40 series via PCI fallback"

    $g30 = Get-NvidiaGpuClassification -Name "Unknown Display" -PnpDeviceId "PCI\VEN_10DE&DEV_2489"
    Assert-Equal $g30.Series 30 "DEV_2489 resolves to RTX 30 series via PCI fallback"

    $gWsA = Get-NvidiaGpuClassification -Name "NVIDIA RTX A4500 Laptop GPU"
    Assert-True ($gWsA.IsNvidia -and $gWsA.IsWorkstation) "RTX A4500 recognized as NVIDIA Workstation"
    Assert-Equal $gWsA.Series 30 "RTX A4500 mapped to Ampere/RTX 30 series"

    $gWsAda = Get-NvidiaGpuClassification -Name "NVIDIA RTX 4000 SFF Ada Generation"
    Assert-True ($gWsAda.IsNvidia -and $gWsAda.IsWorkstation) "RTX 4000 Ada recognized as NVIDIA Workstation"
    Assert-Equal $gWsAda.Series 40 "RTX 4000 Ada mapped to RTX 40 series"

    $gWsBw = Get-NvidiaGpuClassification -Name "NVIDIA RTX PRO 6000 Blackwell Workstation Edition"
    Assert-True ($gWsBw.IsNvidia -and $gWsBw.IsWorkstation) "RTX PRO 6000 Blackwell recognized as NVIDIA Workstation"
    Assert-Equal $gWsBw.Series 50 "RTX PRO 6000 Blackwell mapped to RTX 50 series"

    $gAmd = Get-NvidiaGpuClassification -Name "AMD Radeon RX 7900 XTX" -PnpDeviceId "PCI\VEN_1002&DEV_744C"
    Assert-True (-not $gAmd.IsNvidia) "AMD GPU not classified as NVIDIA"

    Write-Host "=== 7. Foreign settings.ini Audit, Backup & Corrupt Config Protection ===" -ForegroundColor Cyan
    $iniDir = Join-Path $tmpRoot "data\7952987A"
    New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
    $testIni = Join-Path $iniDir "settings.ini"
    $iniSample = @(
        "[picture]",
        "upscaler = dlss",
        "foreign_fork_magic = 999",
        "[untested]",
        "vehicle_texture_limit = ultra",
        "ambient_lighting_quality = high",
        "particle_lighting_quality = medium",
        "volumetrics_raymarch_quality = ultra"
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($testIni, $iniSample + "`r`n", (New-Object System.Text.UTF8Encoding($false)))

    $fAudit = Test-ForeignSettingsIniAudit -IniPath $testIni -GpuVramGb 8.0
    Assert-True (-not $fAudit.IsClean) "Foreign key & risky <=8 GB key detected"
    Assert-True (($fAudit.ForeignKeys -contains "foreign_fork_magic")) "foreign_fork_magic flagged as foreign"
    Assert-True (($fAudit.RiskyLowVram -contains "vehicle_texture_limit=ultra")) "vehicle_texture_limit=ultra flagged as risky on 8 GB"
    Assert-True (-not ($fAudit.ForeignKeys -contains "ambient_lighting_quality")) "W8E-1 ambient_lighting_quality is recognized valid key"
    Assert-True (-not ($fAudit.ForeignKeys -contains "particle_lighting_quality")) "W8E-1 particle_lighting_quality is recognized valid key"
    Assert-True (-not ($fAudit.ForeignKeys -contains "volumetrics_raymarch_quality")) "W8E-1 volumetrics_raymarch_quality is recognized valid key"

    $cleanRes = Invoke-CleanForeignSettingsIniWithBackup -IniPath $testIni -GpuVramGb 8.0
    Assert-True $cleanRes.Ok "Clean + SHA-256 verified backup succeeded"
    Assert-True (Test-Path -LiteralPath (Join-Path $cleanRes.BackupDir "settings.ini") -PathType Leaf) "Backup settings.ini exists"
    Assert-True (Test-Path -LiteralPath (Join-Path $cleanRes.BackupDir "cleanup-manifest.txt") -PathType Leaf) "SHA-256 cleanup-manifest.txt exists"
    $postText = [System.IO.File]::ReadAllText($testIni)
    Assert-True ($postText -notmatch 'foreign_fork_magic') "Foreign key stripped from settings.ini"
    Assert-True ($postText -notmatch 'vehicle_texture_limit\s*=\s*ultra') "Risky vehicle_texture_limit=ultra stripped on 8 GB"
    Assert-Match $postText 'upscaler = dlss' "Valid [picture] key preserved"
    Assert-Match $postText 'volumetrics_raymarch_quality = ultra' "Valid W8E-1 [untested] key preserved"

    # Corrupt NUL-byte config protection
    $corruptIni = Join-Path $tmpRoot "corrupt-settings.ini"
    [System.IO.File]::WriteAllBytes($corruptIni, [byte[]]@(0x5B, 0x70, 0x00, 0x5D))
    $threwLauncher = $false
    try { [void](Assert-SettingsIniReadableAndValid $corruptIni) } catch { $threwLauncher = $true }
    Assert-True $threwLauncher "Assert-SettingsIniReadableAndValid refuses NUL-byte corrupt config"

    $threwRunGame = $false
    try { [void](Write-SettingsIniAtomic -IniPath $corruptIni -PictureUpdates @{ upscaler = "dlss" }) } catch { $threwRunGame = $true }
    Assert-True $threwRunGame "Write-SettingsIniAtomic refuses to overwrite NUL-byte corrupt config"

    # Clean atomic write round-trip
    $cleanAtom = Join-Path $tmpRoot "atomic-settings.ini"
    [void](Write-SettingsIniAtomic -IniPath $cleanAtom -PictureUpdates @{ upscaler_mode = "quality" } -UntestedUpdates @{ ambient_lighting_quality = "high" })
    $atomText = Read-TextFileWithRetry -FilePath $cleanAtom -MaxWaitMs 500
    Assert-Match $atomText 'upscaler_mode = quality' "Write-SettingsIniAtomic writes [picture] key"
    Assert-Match $atomText 'ambient_lighting_quality = high' "Write-SettingsIniAtomic writes [untested] key"

    Write-Host "=== 8. OptiScaler Detection & Non-Destructive Park/Restore (37-legend) ===" -ForegroundColor Cyan
    $optiBin = Join-Path $tmpRoot "opti-bin"
    New-Item -ItemType Directory -Path $optiBin -Force | Out-Null
    $optiDll = Join-Path $optiBin "dxgi.dll"
    $optiIni = Join-Path $optiBin "OptiScaler.ini"
    [System.IO.File]::WriteAllText($optiDll, "MZ...OptiScaler v0.7.7-pre9 proxy payload...")
    [System.IO.File]::WriteAllText($optiIni, "[Upscalers]`r`nDx12Upscaler=fsr31`r`n")
    $os1 = Get-OptiScalerStatus -BinFolder $optiBin
    Assert-Equal $os1.State "Active" "OptiScaler detected as Active in dxgi.dll"
    Assert-Equal $os1.ProxyName "dxgi.dll" "OptiScaler proxy filename detected"

    $pk = Invoke-ToggleOptiScalerPark -BinFolder $optiBin -Park $true
    Assert-True $pk.Ok "OptiScaler parked cleanly"
    Assert-True (Test-Path -LiteralPath (Join-Path $optiBin "dxgi.dll.bc-off") -PathType Leaf) "dxgi.dll renamed to dxgi.dll.bc-off"
    Assert-True (Test-Path -LiteralPath $optiIni -PathType Leaf) "OptiScaler.ini left untouched when parking"
    $os2 = Get-OptiScalerStatus -BinFolder $optiBin
    Assert-Equal $os2.State "Parked" "OptiScaler detected as Parked"

    $rs = Invoke-ToggleOptiScalerPark -BinFolder $optiBin -Park $false
    Assert-True $rs.Ok "OptiScaler restored cleanly"
    Assert-True (Test-Path -LiteralPath $optiDll -PathType Leaf) "dxgi.dll restored back from .bc-off"

    Write-Host "=== 9. Modular Engines: saves.ps1, buildview.ps1, hdrshots.ps1, controls-editor.ps1 ===" -ForegroundColor Cyan
    . (Join-Path $launcherBinDir "saves.ps1")
    . (Join-Path $launcherBinDir "buildview.ps1")
    . (Join-Path $launcherBinDir "hdrshots.ps1")
    . (Join-Path $launcherBinDir "controls-editor.ps1")

    # 9a. saves.ps1: cross-fork safe save import + auto-backup + SettingsProfileSettings protection + .zip support
    $saveAppRoot = Join-Path $tmpRoot "save-app"
    $scidSub = "0009000000000001\00000000-0000-0000-0000-00007952987a"
    $curSaves = Join-Path $saveAppRoot "data\7952987A\saves\$scidSub"
    New-Item -ItemType Directory -Path (Join-Path $curSaves "SettingsProfileSettings~0000000000000001") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $curSaves "SettingsProfileSettings~0000000000000001\prof.bin"), "LOCAL_SETTINGS")
    [System.IO.File]::WriteAllText((Join-Path $saveAppRoot "data\7952987A\settings.ini"), "[picture]`r`nupscaler = dlss`r`n")

    $extSaveSrc = Join-Path $tmpRoot "ext-fork\data\7952987A\saves\$scidSub"
    New-Item -ItemType Directory -Path (Join-Path $extSaveSrc "SARC0000~0123456789ABCDEF"), (Join-Path $extSaveSrc "SettingsProfileSettings~FEDCBA9876543210") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $extSaveSrc "SARC0000~0123456789ABCDEF\save.dat"), "IMPORTED_SAVE_DATA")
    [System.IO.File]::WriteAllText((Join-Path $extSaveSrc "SettingsProfileSettings~FEDCBA9876543210\prof.bin"), "FOREIGN_SETTINGS")

    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $saveZip = Join-Path $tmpRoot "external-saves.zip"
    [System.IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $tmpRoot "ext-fork"), $saveZip)

    $impZip = Import-LarpSaves -Root $saveAppRoot -Source $saveZip -ForceKeepLocalSettings
    Assert-True $impZip.Ok "Import-LarpSaves imported .zip save archive cleanly ($($impZip.Message))"
    Assert-True (-not [string]::IsNullOrWhiteSpace($impZip.BackupPath) -and (Test-Path -LiteralPath $impZip.BackupPath -PathType Container)) "Auto-backup created under save-backups"
    Assert-True (Test-Path -LiteralPath (Join-Path $curSaves "SARC0000~0123456789ABCDEF\save.dat") -PathType Leaf) "Imported save slot SARC0000~0123456789ABCDEF present"
    Assert-True (Test-Path -LiteralPath (Join-Path $curSaves "SettingsProfileSettings~0000000000000001\prof.bin") -PathType Leaf) "Local SettingsProfileSettings preserved"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $curSaves "SettingsProfileSettings~FEDCBA9876543210\prof.bin"))) "Foreign SettingsProfileSettings skipped when ForceKeepLocalSettings set"
    Assert-Match ([System.IO.File]::ReadAllText((Join-Path $saveAppRoot "data\7952987A\settings.ini"))) 'upscaler = dlss' "settings.ini untouched by save importer"

    # 9b. buildview.ps1: progress line parser
    $pChk = Parse-PrecompileProgressLine "check"
    Assert-Equal $pChk.Kind "check" "BuildView parses 'check' phase"
    $pPipe = Parse-PrecompileProgressLine ("pipelines`t50`t100`t12`t4")
    Assert-Equal $pPipe.Kind "progress" "BuildView parses tab-delimited pipelines phase"
    Assert-True ([Math]::Abs($pPipe.Fraction - 0.5) -lt 0.01) "BuildView computes 50% fraction accurately"
    $pDone = Parse-PrecompileProgressLine "game"
    Assert-Equal $pDone.Kind "done" "BuildView parses 'game' completion marker"
    $pRaw = Parse-PrecompileProgressLine "Compiling 120 / 240 pipelines"
    Assert-True ([Math]::Abs($pRaw.Fraction - 0.5) -lt 0.01) "BuildView parses stdout N / M fallback"

    # 9c. hdrshots.ps1: synthetic HDR calibration ramp renders cleanly across all 5 tonemappers (0..4)
    $ramp = [LarpHdrShot]::CreateSyntheticRamp(64, 36)
    foreach ($tmIdx in @(0, 1, 2, 3, 4)) {
        $ramp.ToneMapper = $tmIdx
        $bmp = $ramp.Render(64)
        Assert-True ($null -ne $bmp -and $bmp.Width -eq 64 -and $bmp.Height -eq 36) "LarpHdrShot renders 64x36 bitmap for ToneMapper=$tmIdx"
        $bmp.Dispose()
    }

    # 9d. controls-editor.ps1: preserves comments + unknown keys and round-trips bindings
    $ctrlPath = Join-Path $tmpRoot "controls.ini"
    $ctrlOrig = @(
        "# User custom comment",
        "[controls]",
        "move_forward = W",
        "custom_unknown_key = F12"
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($ctrlPath, $ctrlOrig + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    [void](Write-ControlsIniAtomic -IniPath $ctrlPath -Updates ([ordered]@{ move_forward = "W, Up"; jump = "Space" }))
    $ctrlRead = Read-ControlsIni $ctrlPath
    $ctrlRaw = [System.IO.File]::ReadAllText($ctrlPath)
    Assert-Match $ctrlRaw '# User custom comment' "controls.ini comment preserved"
    Assert-Match $ctrlRaw 'custom_unknown_key = F12' "controls.ini unknown key preserved"
    Assert-Equal $ctrlRead.Values["move_forward"] "W, Up" "controls.ini dual-slot binding round-tripped"
    Assert-Equal $ctrlRead.Values["jump"] "Space" "controls.ini new binding appended cleanly"

    Write-Host "=== 10. Runtime DLL Packs (get-dlls.ps1 sdl3 pinned SHA-256 & retired latewarp removed) ===" -ForegroundColor Cyan
    $dllRaw = [System.IO.File]::ReadAllText($getDllsPath)
    Assert-True ($dllRaw -notmatch '"latewarp"') "get-dlls.ps1 removed retired latewarp pack"
    Assert-Match $dllRaw '274a51d063f1e66dc4a529af80e52e5f9de382be3f045b84f0560d76b277f417' "get-dlls.ps1 pins SDL3 3.4.22 ZIP SHA-256"
    Assert-Match $dllRaw '"sdl3"' "get-dlls.ps1 accepts sdl3 pack"

} finally {
    if (Test-Path -LiteralPath $tmpRoot -PathType Container) {
        Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ""
Write-Host ("TEST SUMMARY: Passed={0}, Failed={1}" -f $script:passed, $script:failed) -ForegroundColor $(if ($script:failed -eq 0) { "Green" } else { "Red" })
if ($script:failed -gt 0) {
    Write-Host "Failures:" -ForegroundColor Red
    foreach ($f in $script:failures) { Write-Host ("  - " + $f) -ForegroundColor Red }
    exit 1
}
exit 0
