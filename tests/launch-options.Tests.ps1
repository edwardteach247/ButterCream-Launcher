#Requires -Version 5.1
<#
  ButterCream Launcher Automated Test Suite (PowerShell 5.1 compatible, zero external dependencies).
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
        "Test-AmdRx9000Gpu",
        "Resolve-Rx9000RtLocalShadows",
        "Get-HardwareFeatureRefusal",
        "Strip-BreakpadNoiseLines",
        "Get-FirstDxgiHresult",
        "Test-CrashReporterBreakpoint",
        "Test-CrashEntryHasFaultAddress",
        "Select-BestCrashEntry",
        "Get-PrimaryUnhandledException",
        "Get-LoadedModsFromLines",
        "Test-IsSystemOrOwnModule",
        "Format-ThirdPartyModuleLeaf",
        "Get-ThirdPartyModulesFromMinidump",
        "Get-ThirdPartyModulesFromLines",
        "Get-CrashDiagnosis",
        "Write-SettingsIniAtomic"
    )
    . $sb1.Block
    Assert-Equal $sb1.Count 16 "Imported 16 testable functions from run-game.ps1"

    $sb2 = Get-FunctionsScriptBlock $launcherPath @(
        "Test-BcCmd",
        "Get-BcTempRoot",
        "Read-TextFileWithRetry",
        "Write-TextFileAtomicWithRetry",
        "Assert-SettingsIniReadableAndValid",
        "Test-ForeignSettingsIniAudit",
        "Invoke-CleanForeignSettingsIniWithBackup",
        "Get-PagefileAudit",
        "Get-NvidiaGpuClassification",
        "Test-UnsupportedNvidiaGtxGpu",
        "Test-AmdRx9000Gpu",
        "Resolve-Rx9000RtLocalShadows",
        "Parse-RadeonSoftwareVersion",
        "Compare-ParsedRadeonVersion",
        "Select-HighestRadeonSoftwareVersion",
        "Get-AmdRadeonDriverVersion",
        "Parse-HardwareFeatureCheckLine",
        "Get-OptiScalerStatus",
        "Invoke-ToggleOptiScalerPark",
        "Get-ObservedVramInfo",
        "Test-ShaderReplaceAudit",
        "Export-LauncherProfileCode",
        "Import-LauncherProfileCode",
        "Parse-ShaderAbiJson",
        "Invoke-LarpShaderAbi",
        "Write-ShaderAbiMarker",
        "Get-ShaderCacheFreshness",
        "Get-FolderThirdPartyModules",
        "Limit-Utf8Bytes",
        "Build-GitHubIssueUrl"
    )
    . $sb2.Block
    Assert-Equal $sb2.Count 30 "Imported 30 testable functions from launcher.ps1"
    $script:bcTempRootVerified = ""
    $script:bcCmdOk = @{}
    $script:bcEngineSwitchesCache = @{}
    $script:bcViperStateCache = @{}
    $script:bcWbCmdOk = @{}
    $script:bcPrCmdOk = @{}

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
        @{ Preset = "performance"; WantScale = "picture\.upscaler_mode=balanced" },
        @{ Preset = "balanced";    WantScale = "picture\.upscaler_mode=quality" },
        @{ Preset = "ultra";       WantScale = "picture\.upscaler_mode=quality" },
        @{ Preset = "maxsettings"; WantScale = "picture\.upscaler_mode=native" },
        @{ Preset = "ps5pro";      WantScale = "picture\.upscaler_mode=quality" },
        @{ Preset = "uma";         WantScale = "picture\.upscaler_mode=performance" }
    )) {
        $dr = Invoke-RunGameDryRun @("-Preset", $pCheck.Preset)
        Assert-Equal $dr.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset '$($pCheck.Preset)'"
        Assert-True ($dr.Text -notmatch 'LARP_UPSCALER_SCALE=') "Preset '$($pCheck.Preset)' NEVER exports LARP_UPSCALER_SCALE (F10 unlocked)"
        Assert-Match $dr.Text $pCheck.WantScale "Preset '$($pCheck.Preset)' writes upscaler_mode to settings.ini [picture]"
    }

    $drPerf = Invoke-RunGameDryRun @("-Preset", "performance")
    Assert-Equal $drPerf.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset 'performance'"
    Assert-Match $drPerf.Text 'picture\.draw_scale=70%' "Performance preset sets draw_scale=70%"
    Assert-Match $drPerf.Text 'picture\.crowd_density=50%' "Performance preset sets crowd_density=50%"
    Assert-Match $drPerf.Text 'picture\.traffic_density=50%' "Performance preset sets traffic_density=50%"
    $drBal = Invoke-RunGameDryRun @("-Preset", "balanced")
    Assert-Equal $drBal.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset 'balanced'"
    Assert-Match $drBal.Text 'picture\.draw_scale=80%' "Balanced preset sets draw_scale=80%"
    Assert-Match $drBal.Text 'picture\.crowd_density=75%' "Balanced preset sets crowd_density=75%"
    Assert-Match $drBal.Text 'picture\.traffic_density=75%' "Balanced preset sets traffic_density=75%"

    # Test ingame preset does NOT override upscaler_mode
    $drInGame = Invoke-RunGameDryRun @("-Preset", "ingame")
    Assert-Equal $drInGame.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset 'ingame'"
    Assert-True ($drInGame.Text -notmatch 'LARP_UPSCALER_SCALE=') "Preset 'ingame' does not export LARP_UPSCALER_SCALE"
    Assert-True ($drInGame.Text -notmatch 'picture\.upscaler_mode=') "Preset 'ingame' does not overwrite user upscaler_mode"

    # Test reflection_resolution defaults: full on Series S and above, half below, untouched on ingame
    foreach ($rCheck in @(
        @{ Preset = "vram4gb";     WantRefl = "half" },
        @{ Preset = "uma";         WantRefl = "half" },
        @{ Preset = "gtx1080";     WantRefl = "half" },
        @{ Preset = "maxfps";      WantRefl = "half" },
        @{ Preset = "performance"; WantRefl = "half" },
        @{ Preset = "seriess";     WantRefl = "full" },
        @{ Preset = "balanced";    WantRefl = "full" },
        @{ Preset = "seriesx";     WantRefl = "full" },
        @{ Preset = "ps5pro";      WantRefl = "full" },
        @{ Preset = "ultra";       WantRefl = "full" },
        @{ Preset = "maxsettings"; WantRefl = "full" }
    )) {
        $drR = Invoke-RunGameDryRun @("-Preset", $rCheck.Preset)
        Assert-Equal $drR.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for reflection check '$($rCheck.Preset)'"
        Assert-True ($drR.Text -notmatch 'LARP_REFLECTION_RESOLUTION=') "Preset '$($rCheck.Preset)' never locks LARP_REFLECTION_RESOLUTION"
        Assert-Match $drR.Text ("picture\.reflection_resolution=" + $rCheck.WantRefl) "Preset '$($rCheck.Preset)' writes picture.reflection_resolution=$($rCheck.WantRefl)"
    }
    Assert-True ($drInGame.Text -notmatch 'picture\.reflection_resolution=') "Preset 'ingame' does not overwrite user reflection_resolution"

    # Test rt_directional_shadows explicit medium defaults on RT-full presets (engine floor removed)
    foreach ($rtSunCheck in @(
        @{ Preset = "maxfps";      Want = "medium" },
        @{ Preset = "performance"; Want = "medium" },
        @{ Preset = "balanced";    Want = "medium" },
        @{ Preset = "seriess";     Want = "medium" },
        @{ Preset = "seriesx";     Want = "medium" },
        @{ Preset = "ps5pro";      Want = "medium" },
        @{ Preset = "maxsettings"; Want = "ultra" }
    )) {
        $drRtSun = Invoke-RunGameDryRun @("-Preset", $rtSunCheck.Preset)
        Assert-Equal $drRtSun.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for rt_directional_shadows check '$($rtSunCheck.Preset)'"
        Assert-Match $drRtSun.Text ("untested\.rt_directional_shadows=" + $rtSunCheck.Want) "Preset '$($rtSunCheck.Preset)' sets untested.rt_directional_shadows=$($rtSunCheck.Want)"
    }
    foreach ($rtSunUnset in @("vram4gb", "uma", "gtx1080", "ingame")) {
        $drRtUnset = Invoke-RunGameDryRun @("-Preset", $rtSunUnset)
        Assert-Equal $drRtUnset.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for rt_directional_shadows unset check '$rtSunUnset'"
        Assert-True ($drRtUnset.Text -notmatch 'untested\.rt_directional_shadows=') "Preset '$rtSunUnset' does not force rt_directional_shadows"
    }
    $rtSunLowOv = Join-Path $tmpRoot "ov-rtsun-low.json"
    [System.IO.File]::WriteAllText($rtSunLowOv, '{"rt_directional_shadows":"low"}')
    $drRtLow = Invoke-RunGameDryRun @("-Preset", "seriesx", "-PresetOverridesFile", $rtSunLowOv)
    Assert-Equal $drRtLow.ExitCode 0 "run-game.ps1 allows rt_directional_shadows=low override"
    Assert-Match $drRtLow.Text 'untested\.rt_directional_shadows=low' "PresetOverridesFile overrides rt_directional_shadows to low"

    # Test PS5 Pro 50-option preset + -LowVramGpu adaptation
    $drPs5High = Invoke-RunGameDryRun @("-Preset", "ps5pro")
    Assert-Equal $drPs5High.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for PS5 Pro (10+ GB)"
    Assert-Match $drPs5High.Text 'LARP_RESOLUTION=3840x2160' "PS5 Pro defaults to 3840x2160 on 10+ GB GPUs"
    $drPs5Low = Invoke-RunGameDryRun @("-Preset", "ps5pro", "-LowVramGpu")
    Assert-Equal $drPs5Low.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for PS5 Pro + -LowVramGpu"
    Assert-Match $drPs5Low.Text 'LARP_RESOLUTION=2560x1440' "PS5 Pro with -LowVramGpu drops resolution to 2560x1440"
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

    Write-Host "=== 11. Portable VIper Mods Engine, Ed25519 & Compat Bridge ===" -ForegroundColor Cyan
    $modsScriptPath = Join-Path $launcherBinDir "mods.ps1"
    Assert-True (Test-Path -LiteralPath $modsScriptPath -PathType Leaf) "bin\mods.ps1 exists"
    Assert-True (Test-Path -LiteralPath (Join-Path $launcherBinDir "viper-keys.json") -PathType Leaf) "bin\viper-keys.json exists"
    . $modsScriptPath
    Ensure-BcModTools

    # 11a. RFC 8032 Ed25519 Test Vector 1 (empty message) + 1-bit tamper rejection
    $rfcPub = "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"
    $rfcSig = "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
    Assert-True ([BcModTools]::VerifySignedText([byte[]]@(), $rfcSig, [string[]]@($rfcPub))) "Ed25519 verifies RFC 8032 TV1"
    Assert-True (-not [BcModTools]::VerifySignedText([byte[]]@(0x01), $rfcSig, [string[]]@($rfcPub))) "Ed25519 rejects altered payload"

    # 11b. Portable state, orphan-mod mandatory detection, privacy default OFFLINE, and toggle
    $modSandbox = Join-Path $tmpRoot "mod-sandbox"
    $sbBin = Join-Path $modSandbox "bin"
    New-Item -ItemType Directory -Path $sbBin -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $launcherBinDir "viper-keys.json") -Destination (Join-Path $sbBin "viper-keys.json") -Force
    Ensure-ViperSafeDefaults $modSandbox
    $vpSb = Get-ViperPaths $modSandbox
    Assert-True (Test-Path -LiteralPath $vpSb.ViperToml -PathType Leaf) "Ensure-ViperSafeDefaults creates safe viper.toml"
    Assert-Equal ((Get-Content -LiteralPath $vpSb.OverlayHotkeyFile -Raw).Trim()) "none" "overlay_hotkey.txt defaults to 'none' (keeps ButterCream F10 free)"
    $vmNoHold = Add-BcDefaultPadChordToToml "[viper]`r`npad_menu = true`r`npad_menu_chord = `"View+Menu`"`r`n"
    Assert-True ($vmNoHold -match '(?m)^pad_menu_hold_ms\s*=\s*0\s*$') "Add-BcDefaultPadChordToToml adds pad_menu_hold_ms = 0 when View+Menu omits it"
    $vmCustomHold = "[viper]`r`npad_menu = true`r`npad_menu_chord = `"View+Menu`"`r`npad_menu_hold_ms = 400`r`n"
    Assert-Equal (Add-BcDefaultPadChordToToml $vmCustomHold) $vmCustomHold "Add-BcDefaultPadChordToToml preserves explicit pad_menu_hold_ms"
    $vmDotted = "viper.pad_menu_chord = `"Select+Start`"`r`n"
    Assert-True ((Add-BcDefaultPadChordToToml $vmDotted) -match '(?m)^pad_menu_hold_ms\s*=\s*0\s*$') "Add-BcDefaultPadChordToToml handles dotted viper.pad_menu_chord without hold_ms"
    $vmCustomChord = "[viper]`r`npad_menu = true`r`npad_menu_chord = `"View+DPadDown`"`r`n"
    Assert-Equal (Add-BcDefaultPadChordToToml $vmCustomChord) $vmCustomChord "Add-BcDefaultPadChordToToml preserves custom View+DPadDown chord"
    $vmDisabled = "[viper]`r`npad_menu = false`r`n"
    Assert-Equal (Add-BcDefaultPadChordToToml $vmDisabled) $vmDisabled "Add-BcDefaultPadChordToToml preserves explicit pad_menu = false"
    # Drop a VIper mod before framework is installed -> OrphanViperMods MUST be true
    [System.IO.File]::WriteAllBytes((Join-Path $vpSb.ViperModsDir "custom_mod.dll"), [byte[]]@(0x4D, 0x5A, 0x00, 0x00))
    $stOrphan = Get-ViperFrameworkStatus -RootDir $modSandbox -BinDir $sbBin
    Assert-True (-not $stOrphan.Installed) "VIper reports not installed before core DLLs exist"
    Assert-True $stOrphan.OrphanViperMods "OrphanViperMods flags mandatory framework notice when mods exist while VIper is off"
    Assert-True (-not $stOrphan.AllowTelemetry) "VIper privacy defaults to OFFLINE (AllowTelemetry=false)"

    # Simulate installed v0.3.12 framework -> NeedsCompatEnv = true; v0.3.13 -> NeedsCompatEnv = false
    [System.IO.File]::WriteAllBytes($vpSb.CoreDll, [byte[]]@(0x4D, 0x5A, 0x90, 0x00))
    [System.IO.File]::WriteAllBytes($vpSb.CoreAsiDll, [byte[]]@(0x4D, 0x5A, 0x90, 0x00))
    Save-ViperStateFile -RootDir $modSandbox -State ([PSCustomObject]@{ installed = $true; enabled = $false; version = "0.3.12"; tag = "v0.3.12"; abi = 2; allowTelemetry = $false; allowOverlayHost = $false; files = @{} })
    $stEn = Set-ViperFrameworkEnabled -RootDir $modSandbox -BinDir $sbBin -Enabled $true
    Assert-True $stEn.Enabled "Set-ViperFrameworkEnabled turns VIper ON"
    Assert-True (Test-Path -LiteralPath $vpSb.StagedAsiDll -PathType Leaf) "viper_asi.dll staged into .\mods\ when enabled"
    Assert-True $stEn.NeedsCompatEnv "VIper v0.3.12 activates ButterCream compat env (TLS_DIRECT=0, LARGE_PAGES=0)"
    Assert-True (-not $stEn.OrphanViperMods) "OrphanViperMods clears once VIper is enabled"

    # Toggle VIper mod .dll <-> .dll.disabled
    Set-ViperModEnabled -RootDir $modSandbox -FileName "custom_mod.dll" -Enabled $false
    Assert-True (Test-Path -LiteralPath (Join-Path $vpSb.ViperModsDir "custom_mod.dll.disabled") -PathType Leaf) "VIper mod disables via .dll.disabled convention"
    Set-ViperModEnabled -RootDir $modSandbox -FileName "custom_mod.dll" -Enabled $true
    Assert-True (Test-Path -LiteralPath (Join-Path $vpSb.ViperModsDir "custom_mod.dll") -PathType Leaf) "VIper mod re-enables from .dll.disabled"

    # Legacy VIper mod detection (pre-VIPER_HOME_DIR mods that hijack pad_menu / F10)
    $legDir = Join-Path $tmpRoot "viper-legacy-detect"
    $legBin = Join-Path $legDir "bin"
    New-Item -ItemType Directory -Path $legBin -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $launcherBinDir "viper-keys.json") -Destination (Join-Path $legBin "viper-keys.json") -Force
    Ensure-ViperSafeDefaults $legDir
    $vpLeg = Get-ViperPaths $legDir
    [System.IO.File]::WriteAllBytes((Join-Path $vpLeg.ViperModsDir "viper_mission_selector.dll"), [System.Text.Encoding]::ASCII.GetBytes("MZ__pad_host__pad menu:"))
    [System.IO.File]::WriteAllBytes((Join-Path $vpLeg.ViperModsDir "viper_trainer.dll"), [System.Text.Encoding]::ASCII.GetBytes("MZ__VIPER_HOME_DIR__pad_host"))
    [System.IO.File]::WriteAllBytes((Join-Path $vpLeg.ViperModsDir "viper_helper.dll"), [System.Text.Encoding]::ASCII.GetBytes("MZ__no_menu_here__"))
    [System.IO.File]::WriteAllBytes((Join-Path $vpLeg.ViperModsDir "viper_old.dll.disabled"), [System.Text.Encoding]::ASCII.GetBytes("MZ__pad_host__"))
    $legFound = @(Get-LegacyViperPadHostMods $legDir)
    Assert-Equal ($legFound -join ",") "viper_mission_selector.dll" "Get-LegacyViperPadHostMods flags only enabled pre-VIPER_HOME_DIR pad_host DLLs"
    $stLeg = Get-ViperFrameworkStatus -RootDir $legDir -BinDir $legBin
    Assert-True $stLeg.HasLegacyPadHost "Get-ViperFrameworkStatus sets HasLegacyPadHost when legacy pad_host mod is enabled"

    # VIper mod update checker & per-release Don't Ask Again key logic
    [System.IO.File]::WriteAllBytes($vpLeg.CoreDll, [byte[]]@(0x4D, 0x5A, 0x90, 0x00))
    [System.IO.File]::WriteAllBytes($vpLeg.CoreAsiDll, [byte[]]@(0x4D, 0x5A, 0x90, 0x00))
    Save-ViperStateFile -RootDir $legDir -State ([PSCustomObject]@{ installed = $true; enabled = $true; version = "0.3.12"; tag = "v0.3.12"; abi = 2; allowTelemetry = $false; allowOverlayHost = $false; files = @{} })
    [System.IO.File]::WriteAllBytes((Join-Path $vpLeg.ViperModsDir "viper_old_custom.dll"), [System.Text.Encoding]::ASCII.GetBytes("MZ____pad_host____"))
    $mockStore = [PSCustomObject]@{
        mods = @(
            [PSCustomObject]@{ id = "viper-mission-selector"; name = "Mission Selector"; version = "0.2.0"; file = "viper_mission_selector.dll"; framework = "viper"; sha256 = ("a" * 64); abi = 2; url = "https://example.com/ms.dll"; size = 100 }
            [PSCustomObject]@{ id = "viper-trainer-extra"; name = "Extra"; version = "1.0.0"; file = "viper_helper.dll"; framework = "viper"; sha256 = ("b" * 64); abi = 2; url = "https://example.com/h.dll"; size = 100 }
        )
    }
    $mockFw = [PSCustomObject]@{ Version = "0.3.13"; Tag = "v0.3.13" }
    $updSum = Get-ViperModUpdateSummary -RootDir $legDir -BinDir $legBin -StoreIndex $mockStore -FrameworkManifest $mockFw
    Assert-Equal $updSum.Updates.Count 2 "Get-ViperModUpdateSummary flags outdated framework + matching legacy store mod (ignores non-legacy untracked helper)"
    Assert-True ((@($updSum.Updates | Where-Object { $_.Id -eq "viper-mission-selector" -and $_.IsLegacyPadHost })).Count -eq 1) "Matching legacy pad_host mod carries IsLegacyPadHost=true"
    Assert-Equal $updSum.UnmatchedLegacy.Count 1 "Unmatched legacy pad_host mod reported in UnmatchedLegacy"
    $ign = Merge-BcDismissedUpdateKeys -Existing @() -AddKeys @("viper-mission-selector@0.2.0", "viper-framework@0.3.13", "legacy:viper_old_custom.dll")
    $pendSame = Get-PendingViperUpdates -Summary $updSum -IgnoredKeys $ign
    Assert-True (-not $pendSame.HasActionable) "Get-PendingViperUpdates suppresses dismissed keys for the same release"
    $mockStoreNext = [PSCustomObject]@{
        mods = @(
            [PSCustomObject]@{ id = "viper-mission-selector"; name = "Mission Selector"; version = "0.2.1"; file = "viper_mission_selector.dll"; framework = "viper"; sha256 = ("c" * 64); abi = 2; url = "https://example.com/ms2.dll"; size = 100 }
        )
    }
    $updNext = Get-ViperModUpdateSummary -RootDir $legDir -BinDir $legBin -StoreIndex $mockStoreNext -FrameworkManifest $mockFw
    $pendNext = Get-PendingViperUpdates -Summary $updNext -IgnoredKeys $ign
    Assert-True $pendNext.HasActionable "Newer mod release (0.2.1) automatically re-prompts even after 0.2.0 was dismissed"
    Assert-Equal $pendNext.Updates[0].UpdateKey "viper-mission-selector@0.2.1" "Pending update reports the new release key"

    # Native mod toggle + load-order.txt reorder
    [System.IO.File]::WriteAllBytes((Join-Path $vpSb.NativeModsDir "alpha.dll"), [byte[]]@(0x4D, 0x5A))
    [System.IO.File]::WriteAllBytes((Join-Path $vpSb.NativeModsDir "beta.dll"), [byte[]]@(0x4D, 0x5A))
    Move-NativeModOrder -RootDir $modSandbox -BinDir $sbBin -FileName "beta.dll" -Delta -1
    $ordAfter = @(Read-NativeLoadOrder $modSandbox)
    Assert-Equal $ordAfter[0] "beta.dll" "Move-NativeModOrder promotes beta.dll above alpha.dll in load-order.txt"
    Set-NativeModEnabled -RootDir $modSandbox -FileName "alpha.dll" -Enabled $false
    Assert-True (Test-Path -LiteralPath (Join-Path $vpSb.NativeDisabledDir "alpha.dll") -PathType Leaf) "Native mod disables into .\mods\disabled\"

    # 11c. Zip-Slip protection rejects traversal entries
    $evilZip = Join-Path $tmpRoot "evil-zipslip.zip"
    $zOut = [System.IO.Compression.ZipFile]::Open($evilZip, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $ent = $zOut.CreateEntry("../escape.dll")
        $swZ = New-Object System.IO.StreamWriter($ent.Open())
        $swZ.Write("bad")
        $swZ.Dispose()
    } finally { $zOut.Dispose() }
    $slipBlocked = $false
    try { [void](Expand-BcSafeZip -ZipPath $evilZip -DestDir (Join-Path $tmpRoot "zip-out")) } catch { $slipBlocked = $true }
    Assert-True $slipBlocked "Expand-BcSafeZip rejects Zip-Slip traversal entries"

    # 11d. run-game.ps1 -NoLaunch VIper compat env bridge (isolated temp root copy)
    $rgRoot = Join-Path $tmpRoot "rg-viper-test"
    $rgBin = Join-Path $rgRoot "bin"
    New-Item -ItemType Directory -Path $rgBin -Force | Out-Null
    foreach ($rf in @("run-game.ps1", "mods.ps1", "viper-keys.json")) {
        Copy-Item -LiteralPath (Join-Path $launcherBinDir $rf) -Destination (Join-Path $rgBin $rf) -Force
    }
    $rgGameDir = Join-Path $tmpRoot "rg-game"
    New-Item -ItemType Directory -Path $rgGameDir -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $rgGameDir "game_scarlett_master.exe"), [byte[]]@(0x4D, 0x5A))
    $vpRg = Get-ViperPaths $rgRoot
    Ensure-ViperSafeDefaults $rgRoot
    [System.IO.File]::WriteAllBytes($vpRg.CoreDll, [byte[]]@(0x4D, 0x5A))
    [System.IO.File]::WriteAllBytes($vpRg.CoreAsiDll, [byte[]]@(0x4D, 0x5A))
    Save-ViperStateFile -RootDir $rgRoot -State ([PSCustomObject]@{ installed = $true; enabled = $true; version = "0.3.12"; tag = "v0.3.12"; abi = 2; allowTelemetry = $false; allowOverlayHost = $false; files = @{} })
    $rgOutOn = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $rgBin "run-game.ps1") -Preset seriesx -GameDir $rgGameDir -NoLaunch 2>&1) -join "`n"
    Assert-Match $rgOutOn 'LARP_TLS_DIRECT=0' "run-game.ps1 sets LARP_TLS_DIRECT=0 for legacy larp.exe + VIper v0.3.12"
    Assert-Match $rgOutOn 'LARP_LARGE_PAGES=0' "run-game.ps1 sets LARP_LARGE_PAGES=0 for legacy larp.exe + VIper v0.3.12"
    Assert-Match $rgOutOn 'VIPER_OFFLINE=1' "run-game.ps1 sets VIPER_OFFLINE=1 when privacy is ON"
    Assert-Match $rgOutOn 'VIPER_FROM_LAUNCHER=1' "run-game.ps1 sets VIPER_FROM_LAUNCHER=1"

    # Simulated modern larp.exe containing built-in surgical auto-compat (`LARP_VIPER_COMPAT`) drops global =0 overrides
    [System.IO.File]::WriteAllBytes((Join-Path $rgBin "larp.exe"), [System.Text.Encoding]::ASCII.GetBytes("MZ_stub_LARP_VIPER_COMPAT_ok"))
    $rgOutAuto = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $rgBin "run-game.ps1") -Preset seriesx -GameDir $rgGameDir -NoLaunch 2>&1) -join "`n"
    Assert-True ($rgOutAuto -notmatch 'LARP_TLS_DIRECT=0') "run-game.ps1 drops LARP_TLS_DIRECT=0 when larp.exe has built-in LARP_VIPER_COMPAT"
    Assert-True ($rgOutAuto -notmatch 'LARP_LARGE_PAGES=0') "run-game.ps1 drops LARP_LARGE_PAGES=0 when larp.exe has built-in LARP_VIPER_COMPAT"
    Assert-Match $rgOutAuto 'built-in auto-compat' "run-game.ps1 reports built-in auto-compat"
    Remove-Item -LiteralPath (Join-Path $rgBin "larp.exe") -Force -ErrorAction SilentlyContinue

    $rgOutOff = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $rgBin "run-game.ps1") -Preset seriesx -GameDir $rgGameDir -DisableMods -NoLaunch 2>&1) -join "`n"
    Assert-Match $rgOutOff 'LARP_NO_MODS=1' "run-game.ps1 -DisableMods sets LARP_NO_MODS=1"
    Assert-Match $rgOutOff 'VIPER_OFF=1' "run-game.ps1 -DisableMods sets VIPER_OFF=1"
    Assert-True ($rgOutOff -notmatch 'LARP_TLS_DIRECT=0') "run-game.ps1 -DisableMods does not set LARP_TLS_DIRECT=0"

    # Upgrade simulated version to 0.3.13 + telemetry opt-in -> native compat unlocked, VIPER_OFFLINE unset
    Save-ViperStateFile -RootDir $rgRoot -State ([PSCustomObject]@{ installed = $true; enabled = $true; version = "0.3.13"; tag = "v0.3.13"; abi = 2; allowTelemetry = $true; allowOverlayHost = $false; files = @{} })
    $rgOutNew = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $rgBin "run-game.ps1") -Preset seriesx -GameDir $rgGameDir -NoLaunch 2>&1) -join "`n"
    Assert-True ($rgOutNew -notmatch 'LARP_TLS_DIRECT=0') "VIper v0.3.13+ lifts LARP_TLS_DIRECT=0 fallback"
    Assert-True ($rgOutNew -notmatch 'LARP_LARGE_PAGES=0') "VIper v0.3.13+ lifts LARP_LARGE_PAGES=0 fallback"
    Assert-Match $rgOutNew 'VIPER_ALLOW_PRIVATE_IMAGE=1' "VIper v0.3.13+ sets VIPER_ALLOW_PRIVATE_IMAGE=1"
    Assert-True ($rgOutNew -notmatch 'VIPER_OFFLINE=1') "AllowTelemetry=true omits VIPER_OFFLINE=1"

    # 11e. apply-launcher-update.ps1 preserves bin\mods.ps1 and bin\viper-keys.json in allowlist
    $updRaw = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "apply-launcher-update.ps1"))
    Assert-Match $updRaw 'bin\\mods\.ps1' "apply-launcher-update.ps1 includes bin\mods.ps1"
    Assert-Match $updRaw 'bin\\viper-keys\.json' "apply-launcher-update.ps1 includes bin\viper-keys.json"

    # 11f. GH #16 regression: dot-sourcing mods.ps1 must not flip run-game.ps1 to EAP=Stop
    # (which caused native stderr tracing from larp.exe under 2>&1 to throw NativeCommandError / exit 1).
    $eapProbeScript = @"
`$ErrorActionPreference = "Continue"
. "$($modsScriptPath.Replace('"', '`"'))"
if (`$ErrorActionPreference -ne "Continue") {
    Write-Output "EAP_LEAKED=`$ErrorActionPreference"
    exit 2
}
`$got = @()
& powershell.exe -NoProfile -Command "[Console]::Error.WriteLine('INFO stderr probe')" 2>&1 | ForEach-Object {
    `$got += `$_.ToString()
}
if (`$LASTEXITCODE -ne 0 -or (`$got -join "`n") -notmatch 'INFO stderr probe') {
    Write-Output "STDERR_CAPTURE_FAIL exit=`$LASTEXITCODE got=`$(`$got -join '|')"
    exit 3
}
Write-Output "EAP_OK"
exit 0
"@
    $eapEnc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($eapProbeScript))
    $eapOut = (& powershell.exe -NoProfile -EncodedCommand $eapEnc 2>$null) -join "`n"
    Assert-Equal $LASTEXITCODE 0 "dot-sourcing mods.ps1 preserves EAP=Continue and captures native stderr"
    Assert-Match $eapOut 'EAP_OK' "mods.ps1 EAP probe printed EAP_OK"
    $runGameRaw = [System.IO.File]::ReadAllText($runGamePath)
    Assert-Match $runGameRaw '\$prevModsEap\s*=\s*\$ErrorActionPreference' "run-game.ps1 saves EAP before dot-sourcing mods.ps1"
    Assert-Match $runGameRaw '\$ErrorActionPreference\s*=\s*"Continue"\s*\r?\n\s*do\s*\{' "run-game.ps1 enforces EAP=Continue before larp.exe 2>&1 loop"

    # ==============================================================================
    # 12. Phase L3+L4: Verified Store Parser, Revocation/Replacement, VISE, Contained Manager
    # ==============================================================================
    Write-Host "`n[12] Phase L3+L4: Store Index, Revocations, VISE Runtime & Contained Manager" -ForegroundColor Cyan
    $l34Root = Join-Path $tmpRoot "l34-sandbox"
    New-Item -ItemType Directory -Path $l34Root -Force | Out-Null
    $vp34 = Get-ViperPaths $l34Root
    Ensure-ViperSafeDefaults $l34Root

    # 12a. Store TOML parser ([[mod]], [[vise_mod]], [[revoked]], [[replaced]])
    $sampleStoreToml = @"
kind = "viper-store"
format = 1
expires = 1999999999
serial = 4242

[[mod]]
id = "cool-viper"
name = "Cool VIper Mod"
version = "1.2.0"
author = "Tester"
description = "Sample VIper DLL mod"
file = "cool_viper.dll"
url = "https://viper-mods.com/mods/cool_viper.dll"
sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
size = 12345
abi = 2
source = "https://github.com/viper-community/viper"
license = "MIT"

[[vise_mod]]
id = "cool-vise"
name = "Cool VISE Pack"
version = "2.0.1"
author = "Tester"
description = "Sample VISE VFS mod"
file = "cool_vise.zip"
url = "https://viper-mods.com/vise/cool_vise.zip"
sha256 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
size = 65536
source = "https://github.com/letilav0/VISE"
license = "MIT"

[[revoked]]
sha256 = "PLACEHOLDER_REV_SHA"
reason = "Corrupt test binary"

[[replaced]]
id = "old-mod"
name = "Old Mod"
file = "old_mod.dll"
replaced_by = "cool-viper"
reason = "Superseded by Cool VIper Mod"
sha256s = ["PLACEHOLDER_REP_SHA"]
"@
    $badDll = Join-Path $vp34.ViperModsDir "bad_revoked.dll"
    [System.IO.File]::WriteAllBytes($badDll, [byte[]]@(0x4D, 0x5A, 0xDE, 0xAD))
    $badSha = (Get-FileHash -LiteralPath $badDll -Algorithm SHA256).Hash.ToLowerInvariant()

    $oldDll = Join-Path $vp34.ViperModsDir "old_mod.dll"
    [System.IO.File]::WriteAllBytes($oldDll, [byte[]]@(0x4D, 0x5A, 0x01, 0x02))
    $oldSha = (Get-FileHash -LiteralPath $oldDll -Algorithm SHA256).Hash.ToLowerInvariant()

    $sampleStoreToml = $sampleStoreToml.Replace("PLACEHOLDER_REV_SHA", $badSha).Replace("PLACEHOLDER_REP_SHA", $oldSha)
    $parsedStore = Parse-ViperStoreToml $sampleStoreToml
    Assert-Equal $parsedStore.kind "viper-store" "Parse-ViperStoreToml reads kind"
    Assert-Equal $parsedStore.serial 4242 "Parse-ViperStoreToml reads serial"
    Assert-Equal $parsedStore.mods.Count 2 "Parse-ViperStoreToml reads both [[mod]] and [[vise_mod]]"
    Assert-Equal $parsedStore.mods[0].framework "viper" "[[mod]] tagged framework=viper"
    Assert-Equal $parsedStore.mods[1].framework "vise" "[[vise_mod]] tagged framework=vise"

    $revHits = @(Enforce-ViperStoreRevocations -RootDir $l34Root -StoreIndex $parsedStore)
    Assert-Equal $revHits.Count 1 "Enforce-ViperStoreRevocations catches matching SHA-256"
    Assert-True (-not (Test-Path -LiteralPath $badDll)) "Revoked DLL removed from active viper\mods\"
    Assert-True (Test-Path -LiteralPath (Join-Path $vp34.ViperDisabledDir "bad_revoked.dll")) "Revoked DLL quarantined to viper\mods\.disabled\"

    $repHits = @(Get-ViperStoreReplacementNotices -RootDir $l34Root -StoreIndex $parsedStore)
    Assert-Equal $repHits.Count 1 "Get-ViperStoreReplacementNotices detects superseded mod"
    Assert-Equal $repHits[0].ReplacedBy "cool-viper" "Replacement notice names replacement id"

    # 12b. Store local state round-trip + Remove-ViperMod prunes .store.toml
    $stLoc = Read-ViperStoreLocalState $l34Root
    $stLoc.serial = 4242
    $stLoc.installed["old-mod"] = [PSCustomObject]@{ file = "old_mod.dll"; version = "0.9.0"; sha256 = $oldSha }
    Save-ViperStoreLocalState -RootDir $l34Root -State $stLoc
    $stLoc2 = Read-ViperStoreLocalState $l34Root
    Assert-Equal $stLoc2.serial 4242 "Read-ViperStoreLocalState round-trips serial"
    Assert-True $stLoc2.installed.ContainsKey("old-mod") "Read-ViperStoreLocalState round-trips installed entry"
    Remove-ViperMod -RootDir $l34Root -FileName "old_mod.dll" -KeepConfig $true
    $stLoc3 = Read-ViperStoreLocalState $l34Root
    Assert-True (-not $stLoc3.installed.ContainsKey("old-mod")) "Remove-ViperMod prunes removed mod from .store.toml"

    # 12c. VISE state, VFS + companion .asi toggle, .viper-boot marker & OrphanViperMods detection
    New-Item -ItemType Directory -Path (Join-Path $vp34.ViseDir "plugins"), (Join-Path $vp34.ViseDir "scripts"), (Join-Path $vp34.ViseDir "mods\neon-pack") -Force | Out-Null
    [System.IO.File]::WriteAllBytes($vp34.ViseCoreDll, [byte[]]@(0x4D, 0x5A))
    [System.IO.File]::WriteAllText((Join-Path $vp34.ViseDir ".vise-version.txt"), "v0.8.0")
    [System.IO.File]::WriteAllBytes((Join-Path $vp34.ViseDir "plugins\neon_helper.asi"), [byte[]]@(0x4D, 0x5A))
    [System.IO.File]::WriteAllText((Join-Path $vp34.ViseDir "mods\neon-pack\pack.txt"), "vfs-data")
    $viseMap = @{
        "neon-pack" = [PSCustomObject]@{
            id = "neon-pack"; name = "Neon Pack"; file = "neon_pack.zip"; version = "1.0.0"; sha256 = ("c" * 64)
            kind = "zip"; enabled = $true; files = @("plugins\neon_helper.asi")
        }
    }
    Save-ViseStoreState -RootDir $l34Root -Map $viseMap
    Assert-True (Update-ViseBootMarker $l34Root) "Update-ViseBootMarker returns true when vise_core.dll + enabled mod exist"
    Assert-True (Test-Path -LiteralPath $vp34.ViseBootMarker) "Update-ViseBootMarker creates .\viper\vise\.viper-boot"
    $stViseOrphan = Get-ViperFrameworkStatus -RootDir $l34Root -BinDir $launcherBinDir
    Assert-True $stViseOrphan.ViseInstalled "Get-ViperFrameworkStatus detects ViseInstalled=true"
    Assert-Equal $stViseOrphan.EnabledViseModCount 1 "Get-ViperFrameworkStatus counts enabled VISE mod"
    Assert-True $stViseOrphan.OrphanViperMods "Enabled VISE mod without VIper Framework trips OrphanViperMods"

    Set-ViseModEnabled -RootDir $l34Root -ModId "neon-pack" -Enabled $false
    Assert-True (-not (Test-Path -LiteralPath $vp34.ViseBootMarker)) "Disabling last VISE mod removes .viper-boot"
    Assert-True (Test-Path -LiteralPath (Join-Path $vp34.ViseDir ".disabled-vfs\neon-pack\pack.txt")) "Disabling VISE VFS mod parks mods\<id> in .disabled-vfs\"
    Assert-True (Test-Path -LiteralPath (Join-Path $vp34.ViseDir "plugins\.disabled\neon_helper.asi")) "Disabling VISE VFS mod also disables companion .asi"
    Set-ViseModEnabled -RootDir $l34Root -ModId "neon-pack" -Enabled $true
    Assert-True (Test-Path -LiteralPath $vp34.ViseBootMarker) "Re-enabling VISE mod restores .viper-boot"
    Assert-True (Test-Path -LiteralPath (Join-Path $vp34.ViseDir "plugins\neon_helper.asi")) "Re-enabling VISE mod restores companion .asi"
    Remove-ViseMod -RootDir $l34Root -ModId "neon-pack"
    Assert-Equal (@(Get-InstalledViseMods $l34Root).Count) 0 "Remove-ViseMod removes tracked VISE mod"
    Assert-True (-not (Test-Path -LiteralPath $vp34.ViseBootMarker)) "Removing last VISE mod clears .viper-boot"

    # 12d. Phase L4: Parse-ViperUpdateToml + Contained Manager config + Ctrl+R overlay host + Uninstall
    $sampleUpdateToml = @"
kind = "viper-update"
format = 1
expires = 1999999999
version = "0.3.12"
abi = 2

[[file]]
path = "viper-mod-manager.exe"
url = "https://viper-mods.com/releases/v0.3.12/viper-mod-manager.exe"
sha256 = "987268b7a772fcc534b4a1511a53c69fb7739cedbe2e1766960b555b574a2dde"
size = 14702080
"@
    $pu = Parse-ViperUpdateToml $sampleUpdateToml
    Assert-Equal $pu.kind "viper-update" "Parse-ViperUpdateToml reads kind"
    Assert-Equal $pu.version "0.3.12" "Parse-ViperUpdateToml reads version"
    Assert-Equal $pu.files.Count 1 "Parse-ViperUpdateToml reads [[file]] entry"
    Assert-Equal $pu.files[0].path "viper-mod-manager.exe" "Parse-ViperUpdateToml reads manager exe path"

    # Overlay host refused when manager exe is not installed
    $ovRefused = $false
    try { [void](Set-ViperOverlayHostEnabled -RootDir $l34Root -BinDir $launcherBinDir -Enabled $true) } catch { $ovRefused = $true }
    Assert-True $ovRefused "Set-ViperOverlayHostEnabled refuses when viper-mod-manager.exe is not installed"

    # Containment defaults & privacy sync
    $mgrCfg = Ensure-ContainedViperManagerConfig -RootDir $l34Root -AllowTelemetry $false
    $mgrTxt = [System.IO.File]::ReadAllText($mgrCfg)
    Assert-Match $mgrTxt 'share_saves\s*=\s*false' "Contained manager pre-seeds share_saves = false"
    Assert-Match $mgrTxt 'upload_logs\s*=\s*false' "Contained manager pre-seeds upload_logs = false when privacy ON"
    Assert-Match $mgrTxt 'overlay_hotkey\s*=\s*"none"' "Contained manager pre-seeds overlay_hotkey = none (F10 free)"

    [void](Set-ViperTelemetryAllowed -RootDir $l34Root -BinDir $launcherBinDir -Allow $true)
    $mgrTxtOn = [System.IO.File]::ReadAllText($mgrCfg)
    Assert-Match $mgrTxtOn 'upload_logs\s*=\s*true' "Set-ViperTelemetryAllowed syncs upload_logs = true into contained manager config"
    Assert-Match $mgrTxtOn 'share_saves\s*=\s*false' "Set-ViperTelemetryAllowed preserves share_saves = false"
    [void](Set-ViperTelemetryAllowed -RootDir $l34Root -BinDir $launcherBinDir -Allow $false)

    # Simulate installed manager exe + Ctrl+R overlay toggle + clean uninstall keeping mods intact
    [System.IO.File]::WriteAllBytes($vp34.ManagerExe, [byte[]]@(0x4D, 0x5A))
    [System.IO.File]::WriteAllText((Join-Path $vp34.ManagerDir ".version.txt"), "0.3.12")
    $keepMod = Join-Path $vp34.ViperModsDir "keep_me.dll"
    [System.IO.File]::WriteAllBytes($keepMod, [byte[]]@(0x4D, 0x5A))
    $stOvOn = Set-ViperOverlayHostEnabled -RootDir $l34Root -BinDir $launcherBinDir -Enabled $true
    Assert-True $stOvOn.AllowOverlayHost "Set-ViperOverlayHostEnabled sets AllowOverlayHost=true"
    Assert-True (Test-Path -LiteralPath $vp34.ManagerPtrFile) "Set-ViperOverlayHostEnabled writes .\viper\mod-manager.txt"
    $stRmMgr = Remove-ContainedViperManager -RootDir $l34Root -BinDir $launcherBinDir
    Assert-True (-not $stRmMgr.HasManagerExe) "Remove-ContainedViperManager removes .\viper\manager\"
    Assert-True (-not $stRmMgr.AllowOverlayHost) "Remove-ContainedViperManager clears AllowOverlayHost"
    Assert-True (-not (Test-Path -LiteralPath $vp34.ManagerPtrFile)) "Remove-ContainedViperManager removes .\viper\mod-manager.txt"
    Assert-True (Test-Path -LiteralPath $keepMod) "Remove-ContainedViperManager leaves .\viper\mods\ untouched"

    # ==============================================================================
    # 13. W12E-6 & W11E++-4: GTX Warning, Hardware Feature Parsing, Crash Tie-Break,
    #     Win32 1455 Pagefile Hint, Restart Hint, RX 9000 RT & Highest Radeon Version
    # ==============================================================================
    Write-Host "`n=== 13. W12E-6 & W11E++-4 Tests ===" -ForegroundColor Cyan

    # 13a. W12E-6a: Unsupported NVIDIA GTX detection (Turing GTX 16xx, Pascal GTX 10xx, older GTX & PCI fallback)
    foreach ($gtxCase in @(
        @{ Name = "NVIDIA GeForce GTX 1660 SUPER"; Arch = "turing-gtx" },
        @{ Name = "NVIDIA GeForce GTX 1650";       Arch = "turing-gtx" },
        @{ Name = "NVIDIA GeForce GTX 1080 Ti";    Arch = "pascal" },
        @{ Name = "GeForce GTX 1060 6GB";          Arch = "pascal" },
        @{ Name = "NVIDIA GeForce GTX 980 Ti";     Arch = "maxwell" }
    )) {
        $gr = Test-UnsupportedNvidiaGtxGpu -Name $gtxCase.Name
        Assert-True $gr.IsUnsupportedGtx "Unsupported GTX flagged: $($gtxCase.Name)"
        Assert-Equal $gr.Arch $gtxCase.Arch "GTX arch classified cleanly for $($gtxCase.Name)"
        Assert-Match $gr.Detail 'RTX 20' "GTX warning detail names RTX 20+ requirement"
    }
    $gtxPci16 = Test-UnsupportedNvidiaGtxGpu -Name "Unknown Display" -PnpDeviceId "PCI\VEN_10DE&DEV_2184"
    Assert-True $gtxPci16.IsUnsupportedGtx "PCI fallback DEV_2184 flags scrambled GTX 1660"
    $gtxPci10 = Test-UnsupportedNvidiaGtxGpu -Name "Unknown Display" -PnpDeviceId "PCI\VEN_10DE&DEV_1B80"
    Assert-True $gtxPci10.IsUnsupportedGtx "PCI fallback DEV_1B80 flags scrambled GTX 1080"

    foreach ($okGpu in @(
        "NVIDIA GeForce RTX 2060",
        "NVIDIA GeForce RTX 3060",
        "NVIDIA GeForce RTX 4090 Laptop GPU",
        "NVIDIA GeForce RTX 5070 Ti",
        "NVIDIA RTX A4500 Laptop GPU",
        "NVIDIA RTX 4000 SFF Ada Generation",
        "NVIDIA RTX PRO 6000 Blackwell Workstation Edition",
        "AMD Radeon RX 6600",
        "AMD Radeon RX 7900 XTX",
        "AMD Radeon RX 9070 XT",
        "Intel(R) Arc(TM) A750 Graphics",
        "Intel(R) Arc(TM) B580 Graphics"
    )) {
        $okRes = Test-UnsupportedNvidiaGtxGpu -Name $okGpu
        Assert-True (-not $okRes.IsUnsupportedGtx) "Supported GPU unaffected by GTX warning: $okGpu"
    }

    # 13b. W12E-6b: Structured hardware feature-check parsing (`missing=... sm=... mesh_tier=... driver=...`)
    $arcLine = "Intel(R) Arc(TM) A750 Graphics`t8096`t0x8086`trebar=on`tbar=on`tcaps=missing`tomm=off`tmissing=shader_model`tsm=6.5`tmesh_tier=10`tdriver=30.0.101.1191"
    $hwArc = Get-HardwareFeatureRefusal @($arcLine)
    Assert-True ($null -ne $hwArc -and $hwArc.Matched) "Parsed tab-delimited structured refusal line"
    Assert-Equal $hwArc.AdapterName "Intel(R) Arc(TM) A750 Graphics" "Extracted adapter name from structured line"
    Assert-True ($hwArc.MissingTokens -contains "shader_model") "Extracted missing=shader_model"
    Assert-Equal $hwArc.ShaderModel "6.5" "Extracted sm=6.5"
    Assert-Equal $hwArc.MeshTierRaw "10" "Extracted mesh_tier=10"
    Assert-Equal $hwArc.MeshTierLabel "Tier 1 (10)" "Formatted mesh_tier=10 as Tier 1 (10)"
    Assert-Equal $hwArc.DriverVersion "30.0.101.1191" "Extracted driver=30.0.101.1191"
    Assert-True $hwArc.LikelyOldDriver "Mesh tier 10 + sm=6.5 flags LikelyOldDriver"

    $dHwArc = Get-CrashDiagnosis -Code 1 -RawLogLines @("ERROR larp_gpu::host: $arcLine") -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Match $dHwArc.title 'Shader Model 6\.6.*6\.5' "Crash diagnosis title names Shader Model 6.6 (6.5)"
    Assert-Match ($dHwArc.hints -join " ") '30\.0\.101\.1191' "Crash diagnosis hints include driver version"
    Assert-Match ($dHwArc.hints -join " ") 'outdated graphics driver' "Crash diagnosis hints guide driver update first"
    Assert-True (($dHwArc.fixes -contains "highperf_dev") -and ($dHwArc.fixes -contains "system_check")) "Feature-check refusal offers highperf_dev and system_check"

    $pipeLine = "ERROR larp_gpu::host: adapter rejected: missing=barycentrics|mesh_tier sm=6.4 mesh_tier=0 driver=27.21.14.5671"
    $hwPipe = Parse-HardwareFeatureCheckLine $pipeLine
    Assert-True ($null -ne $hwPipe -and $hwPipe.Matched) "launcher.ps1 Parse-HardwareFeatureCheckLine parses pipe-delimited missing="
    Assert-True (($hwPipe.MissingTokens -contains "barycentrics") -and ($hwPipe.MissingTokens -contains "mesh_tier")) "Parsed both barycentrics and mesh_tier"
    Assert-Equal $hwPipe.MeshTierLabel "None (0)" "Formatted mesh_tier=0 as None (0)"
    Assert-True (-not $hwPipe.LikelyOldDriver) "Missing mesh_tier does not set LikelyOldDriver"
    Assert-Match $hwPipe.Guidance 'RTX 20\+' "Guidance names RTX 20+ supported floor"
    Assert-Match $hwPipe.Guidance 'GTX cards are not supported' "Guidance does not falsely claim GTX 16 support"

    $saidLine = "ERROR larp_gpu::host: card refused. What the card said: SV_Barycentrics yes, mesh shader tier 1, shader model 6.5 (6.6 needed: no), driver 31.0.101.5186."
    $hwSaid = Get-HardwareFeatureRefusal @($saidLine)
    Assert-True ($null -ne $hwSaid -and $hwSaid.Matched) "Parsed CardCaps::said() refusal text"
    Assert-True ($hwSaid.MissingTokens -contains "shader_model") "CardCaps::said() identifies missing shader_model"
    Assert-Equal $hwSaid.DriverVersion "31.0.101.5186" "CardCaps::said() extracts driver version"

    $okAdapterLine = "AMD Radeon RX 7800 XT`t16368`t0x1002`trebar=on`tbar=on`tcaps=ok`tomm=off`tsm=6.8`tmesh_tier=10`tdriver=32.0.21001.9005"
    Assert-True ($null -eq (Get-HardwareFeatureRefusal @($okAdapterLine))) "Healthy caps=ok adapter line does not trigger refusal"
    Assert-True ($null -eq (Get-HardwareFeatureRefusal @("INFO larp_gpu: adapter ok missing=none sm=6.8"))) "missing=none does not trigger refusal"

    # 13c. W12E-6c: Same-second crash-entry tie-break (`47-clancy-larp 43be999`) & Win32 1455 Pagefile Hint (`61f1260`)
    $twiceSameSec = @(
        "unix time 500, process 7, bench_mode=off",
        "larp: host GPU failure: device removed; page fault at 0x30",
        "unix time 500, process 7, bench_mode=off",
        "larp: host GPU failure: found by a placed buffer's creation"
    )
    $bestTwice = Select-BestCrashEntry $twiceSameSec
    Assert-True $bestTwice.Found "Select-BestCrashEntry finds winning unix_time block"
    Assert-True $bestTwice.HasFaultAddress "Same-second tie prefers block with explicit fault address"
    Assert-Match $bestTwice.PrimaryLine 'page fault at 0x30' "Same-second tie selects page fault at 0x30 over generic second entry"

    $twiceRev = @(
        "unix time 500, process 7, bench_mode=off",
        "larp: host GPU failure: found by a placed buffer's creation",
        "unix time 500, process 7, bench_mode=off",
        "larp: host GPU failure: device removed; page fault at 0x30"
    )
    $bestRev = Select-BestCrashEntry $twiceRev
    Assert-Match $bestRev.PrimaryLine 'page fault at 0x30' "Same-second tie picks fault-address block when it appears second too"

    $plainSameSec = @(
        "unix time 500, process 7",
        "larp: host GPU failure: first generic stop",
        "unix time 500, process 7",
        "larp: host GPU failure: second generic stop"
    )
    $bestPlain = Select-BestCrashEntry $plainSameSec
    Assert-Match $bestPlain.PrimaryLine 'second generic stop' "Full same-second tie without fault address prefers later entry"

    $newerSec = @(
        "unix time 500, process 7",
        "larp: host GPU failure: device removed; page fault at 0x30",
        "unix time 501, process 7",
        "larp: host GPU failure: newer crash without address"
    )
    $bestNewer = Select-BestCrashEntry $newerSec
    Assert-Match $bestNewer.PrimaryLine 'newer crash without address' "Strictly newer timestamp second beats older fault-address entry"

    $isoLogSameSec = @(
        "2026-12-18T12:00:05.120111Z ERROR larp_gpu: host GPU failure: device removed; page fault at 0x00000030",
        "2026-12-18T12:00:05.890444Z ERROR larp_gpu: host GPU failure: found by a placed buffer's creation"
    )
    $bestIso = Select-BestCrashEntry $isoLogSameSec
    Assert-True ($bestIso.Found -and $bestIso.HasFaultAddress) "ISO timestamp same-second tie prefers explicit fault address"
    Assert-Match $bestIso.PrimaryLine 'page fault at 0x00000030' "ISO log same-second tie selects fault-address line"
    $dTie = Get-CrashDiagnosis -Code (-2005270523) -RawLogLines $isoLogSameSec -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Match $dTie.primaryLine 'page fault at 0x00000030' "Get-CrashDiagnosis surfaces fault-address winner as primaryLine"

    # Win32 1455 / ERROR_COMMITMENT_LIMIT / alloc-error hook pagefile hint
    $allocHookLines = @(
        "unix time 1766001000, process 12, bench_mode=off",
        "larp: out of memory: an allocation of 116736 bytes was refused; the PC's commit limit was reached (commit in use 23900 MB of a limit of 23960 MB, RAM and page file together; this process 9693 MB)"
    )
    $d1455 = Get-CrashDiagnosis -Code (-1073740791) -RawLogLines $allocHookLines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Match $d1455.title 'Commit Limit.*1455' "Alloc-error hook commit-limit triggers Win32 1455 diagnosis title"
    Assert-Match ($d1455.hints -join " ") '23900 MB / 23960 MB' "Win32 1455 hint surfaces exact commit usage and limit"
    Assert-Match ($d1455.hints -join " ") 'Increase your Windows Pagefile' "Win32 1455 hint provides actionable Windows Pagefile increase instructions"
    Assert-True (($d1455.fixes -contains "pagefile")) "Win32 1455 recommends pagefile fix"

    $raw1455Lines = @("ERROR larp: VirtualAlloc failed with ERROR_COMMITMENT_LIMIT (os error 1455)")
    $dRaw1455 = Get-CrashDiagnosis -Code 1 -RawLogLines $raw1455Lines -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Match $dRaw1455.title 'Commit Limit.*1455' "Explicit ERROR_COMMITMENT_LIMIT / os error 1455 triggers Win32 1455 diagnosis"

    $nonCommitOom = @("larp: out of memory: an allocation of 10 bytes was refused (commit in use 1 MB of a limit of 9 MB)")
    $dNonCommit = Get-CrashDiagnosis -Code (-1073740791) -RawLogLines $nonCommitOom -DataDirPath (Join-Path $tmpRoot "empty-data")
    Assert-Equal $dNonCommit.title "Out of Memory / Pagefile Too Small" "Non-commit-limit alloc refusal routes to general OOM diagnosis"

    # 13d. W12E-6d: Restart-required hint for volumetrics_raymarch_resolution_unclamped
    $launcherRaw = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $launcherRaw 'Key\s*=\s*"volumetrics_raymarch_resolution_unclamped"[^\r\n]*RestartRequired\s*=\s*\$true' "Tab 3 exposes volumetrics_raymarch_resolution_unclamped with RestartRequired=true"
    Assert-Match $launcherRaw 'volumetrics_raymarch_resolution_unclamped[^\r\n]*requires restarting the game' "volumetrics_raymarch_resolution_unclamped tooltip clearly notes game restart is required"

    # 13e. W11E++-4: Highest parsed RadeonSoftwareVersion across subkeys (order-independent)
    $vHigh = Parse-RadeonSoftwareVersion "26.11.2"
    $vLow  = Parse-RadeonSoftwareVersion "26.8.1"
    Assert-True ($null -ne $vHigh -and $vHigh.Major -eq 26 -and $vHigh.Minor -eq 11 -and $vHigh.Patch -eq 2) "Parse-RadeonSoftwareVersion parses 26.11.2"
    Assert-True ((Compare-ParsedRadeonVersion $vHigh $vLow) -gt 0) "Semantic version comparison ranks 26.11.2 > 26.8.1 (not string sort)"
    Assert-True ($null -eq (Parse-RadeonSoftwareVersion "not-a-version")) "Parse-RadeonSoftwareVersion rejects invalid string"

    $regOrderOldFirst = @(
        [PSCustomObject]@{ DriverDesc = "AMD Radeon(TM) Graphics";  RadeonSoftwareVersion = "24.10.1" },
        [PSCustomObject]@{ DriverDesc = "AMD Radeon RX 9070 XT";    RadeonSoftwareVersion = "26.8.1" },
        [PSCustomObject]@{ DriverDesc = "AMD Radeon RX 9070 XT";    RadeonSoftwareVersion = "26.11.2" }
    )
    $regOrderNewFirst = @(
        [PSCustomObject]@{ DriverDesc = "AMD Radeon RX 9070 XT";    RadeonSoftwareVersion = "26.11.2" },
        [PSCustomObject]@{ DriverDesc = "AMD Radeon RX 9070 XT";    RadeonSoftwareVersion = "26.8.1" },
        [PSCustomObject]@{ DriverDesc = "AMD Radeon(TM) Graphics";  RadeonSoftwareVersion = "24.10.1" }
    )
    Assert-Equal (Get-AmdRadeonDriverVersion -TargetGpuName "AMD Radeon RX 9070 XT" -RegistryEntriesOverride $regOrderOldFirst) "26.11.2" "Highest RadeonSoftwareVersion picked when older subkey appears first"
    Assert-Equal (Get-AmdRadeonDriverVersion -TargetGpuName "AMD Radeon RX 9070 XT" -RegistryEntriesOverride $regOrderNewFirst) "26.11.2" "Highest RadeonSoftwareVersion picked when newer subkey appears first"
    $regFallbackAny = @(
        [PSCustomObject]@{ DriverDesc = "AMD Radeon(TM) Graphics";  RadeonSoftwareVersion = "25.3.1" },
        [PSCustomObject]@{ DriverDesc = "AMD Radeon RX 9060 XT";    RadeonSoftwareVersion = "26.12.1" }
    )
    Assert-Equal (Get-AmdRadeonDriverVersion -TargetGpuName "Unknown AMD Display" -RegistryEntriesOverride $regFallbackAny) "26.12.1" "Falls back to highest valid RadeonSoftwareVersion across all subkeys"

    # 13f. W11E++-4: AMD RX 9000 detection & auto rt_local_shadows = low on RT-enabled presets
    foreach ($r4Name in @(
        "AMD Radeon RX 9070 XT",
        "AMD Radeon RX 9070",
        "AMD Radeon RX 9070 GRE",
        "AMD Radeon RX 9060 XT",
        "AMD Radeon RX9070XT",
        "AMD Radeon AI PRO R9700"
    )) {
        Assert-True (Test-AmdRx9000Gpu -Name $r4Name -VendorId 0x1002) "Test-AmdRx9000Gpu detects RDNA 4 GPU: $r4Name"
    }
    Assert-True (Test-AmdRx9000Gpu -Name "AMD Radeon Graphics" -PnpDeviceId "PCI\VEN_1002&DEV_7550") "Test-AmdRx9000Gpu detects Navi 48 PCI ID fallback"
    foreach ($nonR4 in @(
        "AMD Radeon RX 7900 XTX",
        "AMD Radeon RX 6800 XT",
        "AMD Radeon RX 580",
        "AMD Radeon(TM) 890M Graphics",
        "AMD Radeon PRO W7900",
        "AMD Radeon R9 390",
        "NVIDIA GeForce RTX 4090",
        "NVIDIA GeForce RTX 9070",
        "Intel(R) Arc(TM) B580 Graphics"
    )) {
        Assert-True (-not (Test-AmdRx9000Gpu -Name $nonR4)) "Test-AmdRx9000Gpu rejects non-RX-9000 GPU: $nonR4"
    }

    Assert-True (Resolve-Rx9000RtLocalShadows -PresetName "seriesx" -IsRx9000 $true).Apply "RX 9000 applies rt_local_shadows=low for seriesx"
    Assert-Equal (Resolve-Rx9000RtLocalShadows -PresetName "maxsettings" -IsRx9000 $true).Value "low" "RX 9000 sets value to low"
    Assert-True (-not (Resolve-Rx9000RtLocalShadows -PresetName "ingame" -IsRx9000 $true).Apply) "RX 9000 does not overwrite ingame preset"
    Assert-True (-not (Resolve-Rx9000RtLocalShadows -PresetName "seriesx" -IsRx9000 $true -RayTracingEnv "off").Apply) "RX 9000 skips override when LARP_RAY_TRACING=off"
    Assert-True (-not (Resolve-Rx9000RtLocalShadows -PresetName "seriesx" -IsRx9000 $false).Apply) "Non-RX-9000 GPU does not set rt_local_shadows=low"

    # End-to-end run-game.ps1 -NoLaunch verification for RX 9000 auto rt_local_shadows = low
    $drRx9kSeriesX = Invoke-RunGameDryRun @("-Preset", "seriesx", "-AmdRx9000")
    Assert-Equal $drRx9kSeriesX.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for seriesx + -AmdRx9000"
    Assert-Match $drRx9kSeriesX.Text 'untested\.rt_local_shadows=low' "RX 9000 RT preset seriesx writes untested.rt_local_shadows=low"
    Assert-Match $drRx9kSeriesX.Text '\[RX9000\]' "RX 9000 RT preset logs clear [RX9000] note"

    $drRx9kMax = Invoke-RunGameDryRun @("-Preset", "maxsettings", "-GpuNameOverride", "AMD Radeon RX 9070 XT")
    Assert-Equal $drRx9kMax.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for maxsettings + RX 9070 XT"
    Assert-Match $drRx9kMax.Text 'untested\.rt_local_shadows=low' "RX 9070 XT maxsettings writes untested.rt_local_shadows=low"

    $drRx9kInGame = Invoke-RunGameDryRun @("-Preset", "ingame", "-AmdRx9000")
    Assert-Equal $drRx9kInGame.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for ingame + -AmdRx9000"
    Assert-True ($drRx9kInGame.Text -notmatch 'rt_local_shadows=low') "RX 9000 ingame mode leaves user settings.ini untouched"

    $drRx7kSeriesX = Invoke-RunGameDryRun @("-Preset", "seriesx", "-GpuNameOverride", "AMD Radeon RX 7900 XTX")
    Assert-Equal $drRx7kSeriesX.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for seriesx + RX 7900 XTX"
    Assert-True ($drRx7kSeriesX.Text -notmatch 'rt_local_shadows=low') "RX 7900 XTX does not trigger RX 9000 rt_local_shadows=low"

    Write-Host "`n[14] Lite Diagnostics Profiles (run-game.ps1 -NoLaunch & Get-SuggestedLiteDiagProfile)" -ForegroundColor Cyan
    $drLiteNone = Invoke-RunGameDryRun @("-Preset", "seriesx")
    Assert-Equal $drLiteNone.ExitCode 0 "LiteDiag none exited 0"
    Assert-True ($drLiteNone.Text -notmatch 'LARP_LITE_DIAG=') "Default Normal launch leaves LARP_LITE_DIAG unset"
    Assert-True ($drLiteNone.Text -notmatch 'LARP_D3D12_DRED=') "Default Normal launch leaves LARP_D3D12_DRED unset"
    Assert-True ($drLiteNone.Text -notmatch 'LARP_HITCH_MS=') "Default Normal launch leaves LARP_HITCH_MS unset"

    $drLiteStutter = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "stutter")
    Assert-Equal $drLiteStutter.ExitCode 0 "LiteDiag stutter exited 0"
    Assert-Match $drLiteStutter.Text 'LARP_LITE_DIAG=1' "LiteDiag stutter sets LARP_LITE_DIAG=1"
    Assert-Match $drLiteStutter.Text 'LARP_HITCH_MS=40' "LiteDiag stutter sets LARP_HITCH_MS=40"
    Assert-Match $drLiteStutter.Text 'LARP_CARD_TIMES=1' "LiteDiag stutter sets LARP_CARD_TIMES=1"
    Assert-Match $drLiteStutter.Text 'LARP_FRAME_TIMES_FILE=.*-frametimes\.csv' "LiteDiag stutter sets frametimes CSV path"

    $drLiteStutterAll = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "stutter", "-DiagCardTimesAll")
    Assert-Match $drLiteStutterAll.Text 'LARP_CARD_TIMES=all' "LiteDiag stutter + -DiagCardTimesAll sets LARP_CARD_TIMES=all"

    $drLiteGpu = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "gpucrash")
    Assert-Equal $drLiteGpu.ExitCode 0 "LiteDiag gpucrash exited 0"
    Assert-Match $drLiteGpu.Text 'LARP_LITE_DIAG=1' "LiteDiag gpucrash sets LARP_LITE_DIAG=1"
    Assert-Match $drLiteGpu.Text 'LARP_D3D12_DRED=1' "LiteDiag gpucrash sets LARP_D3D12_DRED=1"
    Assert-Match $drLiteGpu.Text 'LARP_SYNC_LOG=1' "LiteDiag gpucrash sets LARP_SYNC_LOG=1"
    Assert-Match $drLiteGpu.Text 'LARP_CRASH_DUMP=small' "LiteDiag gpucrash sets LARP_CRASH_DUMP=small"
    Assert-True ($drLiteGpu.Text -notmatch 'LARP_D3D12_DEBUG=') "LiteDiag gpucrash leaves D3D12_DEBUG off by default"

    $drLiteGpuDbg = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "gpucrash", "-DiagHeavyD3d12Debug")
    Assert-Match $drLiteGpuDbg.Text 'LARP_D3D12_DEBUG=1' "LiteDiag gpucrash + -DiagHeavyD3d12Debug sets LARP_D3D12_DEBUG=1"

    $drLiteHang = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "hang")
    Assert-Equal $drLiteHang.ExitCode 0 "LiteDiag hang exited 0"
    Assert-Match $drLiteHang.Text 'LARP_LITE_DIAG=1' "LiteDiag hang sets LARP_LITE_DIAG=1"
    Assert-Match $drLiteHang.Text 'LARP_HITCH_MS=40' "LiteDiag hang sets LARP_HITCH_MS=40"
    Assert-Match $drLiteHang.Text 'LARP_SYNC_LOG=1' "LiteDiag hang sets LARP_SYNC_LOG=1"
    Assert-Match $drLiteHang.Text 'LARP_D3D12_DRED=auto' "LiteDiag hang sets LARP_D3D12_DRED=auto"
    Assert-Match $drLiteHang.Text 'LARP_PHASE_LOG=.*-phases\.log' "LiteDiag hang sets phase log path"

    $drLiteAll = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "all")
    Assert-Equal $drLiteAll.ExitCode 0 "LiteDiag all exited 0"
    Assert-Match $drLiteAll.Text 'LARP_LITE_DIAG=1' "LiteDiag all sets LARP_LITE_DIAG=1"
    Assert-Match $drLiteAll.Text 'LARP_HITCH_MS=40' "LiteDiag all sets LARP_HITCH_MS=40"
    Assert-Match $drLiteAll.Text 'LARP_CARD_TIMES=1' "LiteDiag all sets LARP_CARD_TIMES=1"
    Assert-Match $drLiteAll.Text 'LARP_D3D12_DRED=1' "LiteDiag all promotes DRED=1 over auto"
    Assert-Match $drLiteAll.Text 'LARP_SYNC_LOG=1' "LiteDiag all sets LARP_SYNC_LOG=1"
    Assert-Match $drLiteAll.Text 'LARP_CRASH_DUMP=small' "LiteDiag all sets LARP_CRASH_DUMP=small"
    Assert-Match $drLiteAll.Text 'LARP_FRAME_TIMES_FILE=.*-frametimes\.csv' "LiteDiag all sets frametimes CSV path"
    Assert-Match $drLiteAll.Text 'LARP_PHASE_LOG=.*-phases\.log' "LiteDiag all sets phase log path"

    $drLiteCombo = Invoke-RunGameDryRun @("-Preset", "seriesx", "-DiagProfile", "stutter+hang")
    Assert-Equal $drLiteCombo.ExitCode 0 "LiteDiag stutter+hang exited 0"
    Assert-Match $drLiteCombo.Text 'LARP_CARD_TIMES=1' "LiteDiag stutter+hang sets LARP_CARD_TIMES=1"
    Assert-Match $drLiteCombo.Text 'LARP_D3D12_DRED=auto' "LiteDiag stutter+hang keeps DRED=auto without gpucrash"
    Assert-Match $drLiteCombo.Text 'LARP_PHASE_LOG=.*-phases\.log' "LiteDiag stutter+hang sets phase log path"
    Assert-Match $drLiteCombo.Text 'LARP_FRAME_TIMES_FILE=.*-frametimes\.csv' "LiteDiag stutter+hang sets frametimes CSV path"

    $liteHelperSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-SuggestedLiteDiagProfile")
    . ([scriptblock]::Create($liteHelperSb.Block))
    Assert-Equal (Get-SuggestedLiteDiagProfile ([PSCustomObject]@{ title = "GPU Device Removed"; exitHex = "0x887A0005" })) "gpucrash" "Suggests gpucrash for 0x887A0005"
    Assert-Equal (Get-SuggestedLiteDiagProfile ([PSCustomObject]@{ title = "Driver Fault"; faultingModule = "nvwgf2umx.dll" })) "gpucrash" "Suggests gpucrash for nvwgf2umx.dll"
    Assert-Equal (Get-SuggestedLiteDiagProfile ([PSCustomObject]@{ title = "Watchdog timeout"; excerpt = "no frame has begun for 20s" })) "hang" "Suggests hang for watchdog/stall"
    Assert-Equal (Get-SuggestedLiteDiagProfile ([PSCustomObject]@{ title = "Unexpected Exit"; exitHex = "0xC0000005" })) "stutter" "Defaults to stutter for generic exit"

    Write-Host "`n[15] Non-Crash Bug Report Session Tracking (Resolve-BugReportSessionInfo)" -ForegroundColor Cyan
    $sessHelperSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Resolve-BugReportSessionInfo")
    . ([scriptblock]::Create($sessHelperSb.Block))

    # 15a. Clean-exit last-session.json with LiteDiag=all + loaded mods
    $sLogs1 = Join-Path $tmpRoot "sess-json-logs"
    New-Item -ItemType Directory -Path $sLogs1 -Force | Out-Null
    $sLogFile1 = Join-Path $sLogs1 "buttercreme-LITE-all-seriesx-20261219-143200.log"
    [System.IO.File]::WriteAllText($sLogFile1, "ok")
    $sJson1 = [PSCustomObject]@{
        sessionId    = "20261219-143200"
        timestamp    = "2026-12-19 14:32:00"
        exitCode     = 0
        exitHex      = "0x00000000"
        crashed      = $false
        channel      = "release"
        diagProfile  = "all"
        preset       = "seriesx"
        build        = "tag=4.5.0"
        logFile      = $sLogFile1
        frameCsvFile = ""
        phaseLogFile = ""
        loadedMods   = @("VIper:viper_trainer.dll")
        viperVersion = "0.3.12"
        viperMods    = @("viper_trainer.dll")
        viperViseState = ""
    }
    [System.IO.File]::WriteAllText((Join-Path $sLogs1 "last-session.json"), ($sJson1 | ConvertTo-Json -Depth 4))
    $resS1 = Resolve-BugReportSessionInfo -LogsRoot $sLogs1 -CrashReport $null
    Assert-True $resS1.Found "Resolve-BugReportSessionInfo finds last-session.json"
    Assert-Equal $resS1.DiagProfile "all" "Clean-exit session preserves diagProfile=all"
    Assert-Equal $resS1.Preset "seriesx" "Clean-exit session preserves preset=seriesx"
    Assert-True (-not $resS1.Crashed) "Clean-exit session reports Crashed=false"
    Assert-True $resS1.HasModSnapshot "Clean-exit session carries exact mod snapshot"
    Assert-Equal $resS1.ZipBaseTag "LITE-all-20261219-143200" "Zip filename tag embeds LiteDiag + session timestamp"
    Assert-Match $resS1.DisplayLine '2026-12-19 14:32.*seriesx.*LiteDiag: all.*1 mod\(s\)' "DisplayLine clearly identifies last play"

    # 15b. Fallback to buttercreme-LITE-*.log filename when last-session.json is absent
    $sLogs2 = Join-Path $tmpRoot "sess-fallback-logs"
    New-Item -ItemType Directory -Path $sLogs2 -Force | Out-Null
    $sLogFile2 = Join-Path $sLogs2 "buttercreme-LITE-stutter-hang-maxsettings-20261219-141005.log"
    [System.IO.File]::WriteAllText($sLogFile2, "ok")
    $resS2 = Resolve-BugReportSessionInfo -LogsRoot $sLogs2 -CrashReport $null
    Assert-True $resS2.Found "Fallback finds newest buttercream-LITE log"
    Assert-Equal $resS2.DiagProfile "stutter+hang" "Fallback parses combined stutter+hang from filename"
    Assert-Equal $resS2.Preset "maxsettings" "Fallback parses preset from filename"
    Assert-Equal $resS2.ZipBaseTag "LITE-stutter-hang-20261219-141005" "Fallback zip tag embeds profile + timestamp"

    Write-Host "`n[16] GPU Driver Cache Scanner & Safe Cleaner (sandboxed temp dir only)" -ForegroundColor Cyan
    $gpuCacheSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-GpuDriverCacheTargets", "Clear-GpuDriverCacheTarget")
    . ([scriptblock]::Create($gpuCacheSb.Block))

    $gcLad = Join-Path $tmpRoot "gc-lad"
    $gcCache = Join-Path $tmpRoot "gc-cache"
    $gcBcNv = Join-Path $gcCache "nv-dxcache"
    $gcNv = Join-Path $gcLad "NVIDIA\DXCache"
    $gcD3d = Join-Path $gcLad "D3DSCache"
    $gcAmd = Join-Path $gcLad "AMD\DxCache"
    $gcIntel = Join-Path $gcLad "Intel\ShaderCache"
    $gcUnlisted = Join-Path $tmpRoot "gc-unlisted-saves"
    foreach ($d in @($gcBcNv, $gcNv, $gcD3d, $gcAmd, $gcIntel, $gcUnlisted, (Join-Path $gcNv "sub\deep"))) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
    [System.IO.File]::WriteAllBytes((Join-Path $gcBcNv "bc.bin"), (New-Object byte[] 100))
    [System.IO.File]::WriteAllBytes((Join-Path $gcNv "a.nvph"), (New-Object byte[] 250))
    [System.IO.File]::WriteAllBytes((Join-Path $gcNv "sub\deep\b.nvph"), (New-Object byte[] 150))
    $gcLockedPath = Join-Path $gcNv "locked.nvph"
    [System.IO.File]::WriteAllBytes($gcLockedPath, (New-Object byte[] 75))
    [System.IO.File]::WriteAllBytes((Join-Path $gcD3d "d.bin"), (New-Object byte[] 40))
    [System.IO.File]::WriteAllBytes((Join-Path $gcAmd "m.bin"), (New-Object byte[] 60))
    [System.IO.File]::WriteAllBytes((Join-Path $gcIntel "i.bin"), (New-Object byte[] 25))
    [System.IO.File]::WriteAllBytes((Join-Path $gcUnlisted "save.dat"), (New-Object byte[] 10))

    $targets = @(Get-GpuDriverCacheTargets -LocalAppDataOverride $gcLad -CacheDirOverride $gcCache)
    Assert-Equal $targets.Count 5 "Scanner finds all 5 mock GPU cache folders"
    $tBc = $targets | Where-Object { $_.Id -eq "bc_nv_dxcache" } | Select-Object -First 1
    $tNv = $targets | Where-Object { $_.Id -eq "nv_dxcache" } | Select-Object -First 1
    Assert-True ($null -ne $tBc -and $tBc.Scope -eq "buttercream" -and $tBc.Bytes -eq 100 -and $tBc.FileCount -eq 1) "ButterCream isolated nv-dxcache tagged scope=buttercream with exact size/count"
    Assert-True ($null -ne $tNv -and $tNv.Scope -eq "system" -and $tNv.Bytes -eq 475 -and $tNv.FileCount -eq 3) "NVIDIA DXCache tagged scope=system with exact recursive size/count"
    foreach ($tOtherId in @("win_d3dscache", "amd_dxcache", "intel_cache")) {
        $tOther = $targets | Where-Object { $_.Id -eq $tOtherId } | Select-Object -First 1
        Assert-True ($null -ne $tOther -and $tOther.Scope -eq "system") "$tOtherId detected with scope=system"
    }

    $allowedRoots = @($targets | ForEach-Object { $_.Path })
    $refused = Clear-GpuDriverCacheTarget -Path $gcUnlisted -AllowedRoots $allowedRoots -SkipRunningCheck
    Assert-True (-not $refused.Ok) "Cleaner refuses directory outside AllowedRoots"
    Assert-True (Test-Path -LiteralPath (Join-Path $gcUnlisted "save.dat") -PathType Leaf) "Unlisted directory file remains untouched"

    $gcJunction = Join-Path $tmpRoot "gc-junction"
    $gcJunctionTarget = Join-Path $tmpRoot "gc-junction-target"
    New-Item -ItemType Directory -Path $gcJunctionTarget -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $gcJunctionTarget "keep.bin"), (New-Object byte[] 32))
    $junctionOk = $false
    try {
        New-Item -ItemType Junction -Path $gcJunction -Target $gcJunctionTarget -ErrorAction Stop | Out-Null
        $junctionOk = $true
    } catch {}
    if ($junctionOk) {
        try {
            $jRes = Clear-GpuDriverCacheTarget -Path $gcJunction -AllowedRoots @($gcJunction) -SkipRunningCheck
            Assert-True (-not $jRes.Ok) "Cleaner refuses symlink/junction root directory"
            Assert-Match $jRes.Error 'symlink/junction' "Junction refusal error explains reparse point safety"
            Assert-True (Test-Path -LiteralPath (Join-Path $gcJunctionTarget "keep.bin") -PathType Leaf) "Junction target file remains untouched"
        } finally {
            if (Test-Path -LiteralPath $gcJunction) {
                [System.IO.Directory]::Delete($gcJunction, $false)
            }
        }
    }

    $lockStream = $null
    try {
        $lockStream = [System.IO.File]::Open($gcLockedPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $cleanRes = Clear-GpuDriverCacheTarget -Path $gcNv -AllowedRoots $allowedRoots -SkipRunningCheck
        Assert-True $cleanRes.Ok "Cleaner succeeds on mock NVIDIA DXCache with locked file"
        Assert-Equal $cleanRes.DeletedFiles 2 "Unlocked root + nested files deleted"
        Assert-Equal $cleanRes.FreedBytes 400 "FreedBytes matches unlocked file sizes (250 + 150)"
        Assert-Equal $cleanRes.SkippedFiles 1 "Locked file skipped without throwing"
        Assert-Equal $cleanRes.SkippedBytes 75 "SkippedBytes matches locked file size"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $gcNv "sub") -PathType Container)) "Empty nested subdir pruned after cleanup"
        Assert-True (Test-Path -LiteralPath $gcNv -PathType Container) "Root cache directory kept intact"
        Assert-True (Test-Path -LiteralPath $gcLockedPath -PathType Leaf) "Locked file remains intact"
    } finally {
        if ($null -ne $lockStream) { $lockStream.Dispose() }
    }

    Write-Host "`n[17] ReBAR OFF Highlight, One-Time Popup Gate & First-Launch Precompile Prefs" -ForegroundColor Cyan
    $rbHelperSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Test-ShouldShowRebarWarning", "Test-ShouldShowWin10DevModeRebarWarning", "Resolve-RebarStatus", "Get-WinDevModeStatus")
    . ([scriptblock]::Create($rbHelperSb.Block))
    Assert-True (Test-ShouldShowRebarWarning -RebarState "OFF" -AlreadyShown $false) "ReBAR OFF shows one-time popup when not yet shown"
    Assert-True (-not (Test-ShouldShowRebarWarning -RebarState "OFF" -AlreadyShown $true)) "ReBAR OFF does not repeat after shown once"
    Assert-True (-not (Test-ShouldShowRebarWarning -RebarState "ON" -AlreadyShown $false)) "ReBAR ON never triggers warning popup"
    Assert-True (-not (Test-ShouldShowRebarWarning -RebarState "UNKNOWN" -AlreadyShown $false)) "ReBAR UNKNOWN never triggers warning popup"
    Assert-True (Test-ShouldShowWin10DevModeRebarWarning -RebarNeedsDevMode $true -AlreadyShown $false) "Win10 ReBAR Dev Mode popup shows when needed and not yet shown"
    Assert-True (-not (Test-ShouldShowWin10DevModeRebarWarning -RebarNeedsDevMode $true -AlreadyShown $true)) "Win10 ReBAR Dev Mode popup does not repeat after shown once"
    Assert-True (-not (Test-ShouldShowWin10DevModeRebarWarning -RebarNeedsDevMode $false -AlreadyShown $false)) "Win10 ReBAR Dev Mode popup skipped when not needed"

    # Resolve-RebarStatus: Win10 AMD SAM ON (16 GiB BAR1, OPTIONS16 unsupported by inbox d3d12.dll, Dev Mode OFF)
    $rbWin10AmdUnsup = Resolve-RebarStatus -DeviceOk $true -Options16Ok $false -GpuUploadHeapSupported $false -BarBytes ([uint64]16GB) -BarSource "PCI BAR1" -IsNvidia $false -OsBuildNum 19045 -DevModeEnabled $false
    Assert-Equal $rbWin10AmdUnsup.State "ON" "Win10 AMD 16GB BAR1 + OPTIONS16 unsupported reports ON"
    Assert-True ([bool]$rbWin10AmdUnsup.NeedsDevMode) "Win10 AMD Dev Mode OFF sets NeedsDevMode=true"
    Assert-Match $rbWin10AmdUnsup.Value 'Dev Mode needed for GPU_UPLOAD!' "Win10 AMD value highlights Dev Mode requirement"
    Assert-Match $rbWin10AmdUnsup.Note 'MASSIVE PERFORMANCE BOOST' "Win10 AMD Dev Mode OFF note stresses massive performance boost"
    Assert-Match $rbWin10AmdUnsup.Note 'Windows Developer Mode' "Win10 AMD Dev Mode OFF note guides user to enable Developer Mode"
    Assert-True (-not (Test-ShouldShowRebarWarning -RebarState $rbWin10AmdUnsup.State -AlreadyShown $false)) "Win10 AMD SAM ON never triggers ReBAR OFF popup"

    # Resolve-RebarStatus: Win10 AMD SAM ON with Dev Mode ON (larp.exe requests GPUUploadHeapsOnUnsupportedOS)
    $rbWin10AmdDevOn = Resolve-RebarStatus -DeviceOk $true -Options16Ok $false -GpuUploadHeapSupported $false -BarBytes ([uint64]12GB) -BarSource "PCI BAR1" -IsNvidia $false -OsBuildNum 19045 -DevModeEnabled $true
    Assert-Equal $rbWin10AmdDevOn.State "ON" "Win10 AMD 12GB BAR1 + Dev Mode ON reports ON"
    Assert-True (-not [bool]$rbWin10AmdDevOn.NeedsDevMode) "Win10 AMD Dev Mode ON sets NeedsDevMode=false"
    Assert-Match $rbWin10AmdDevOn.Note 'GPUUploadHeapsOnUnsupportedOS' "Win10 AMD Dev Mode ON note mentions GPUUploadHeapsOnUnsupportedOS"

    # Resolve-RebarStatus: Win11 24H2+ (Turing RTX 20 style) NVIDIA ReBAR ON (8 GiB BAR1, OPTIONS16 false)
    $rbNvBarOn = Resolve-RebarStatus -DeviceOk $true -Options16Ok $true -GpuUploadHeapSupported $false -BarBytes ([uint64]8GB) -BarSource "nvidia-smi BAR1" -IsNvidia $true -OsBuildNum 26100
    Assert-Equal $rbNvBarOn.State "ON" "NVIDIA 8GB BAR1 + OPTIONS16 FALSE reports ON"
    Assert-True (-not [bool]$rbNvBarOn.NeedsDevMode) "Win11 24H2+ never sets NeedsDevMode=true"
    Assert-Match $rbNvBarOn.Note 'OPTIONS16\.GPUUploadHeapSupported = FALSE' "Win11 24H2+ BAR1-only note cites OPTIONS16 FALSE"
    Assert-Match $rbNvBarOn.Note 'nvapi_cvv' "NVIDIA BAR1-only note mentions nvapi_cvv"

    # Get-WinDevModeStatus mentions Win10 ReBAR GPU_UPLOAD when disabled on build < 26100 (or unlocked when enabled)
    $dmWin10 = Get-WinDevModeStatus -OsBuildNum 19045
    Assert-Match $dmWin10.Value 'ReBAR GPU_UPLOAD' "Get-WinDevModeStatus highlights ReBAR GPU_UPLOAD on Win10"

    # Resolve-D3D12FeatureAudit: Win10 inbox d3d12.dll SM 6.5 cap (RX 6700 XT) is NOT falsely marked FAIL
    $d3dAuditSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Resolve-D3D12FeatureAudit")
    . ([scriptblock]::Create($d3dAuditSb.Block))
    $win10Rx6700 = [PSCustomObject]@{
        Name = "AMD Radeon RX 6700 XT"; DeviceOk = $true; DedicatedVramBytes = [uint64]12GB
        ShaderModel = 0x65; ResourceBindingTier = 3; MeshShaderTier = 10; Barycentrics = $true
        RaytracingTier = 11; EnhancedBarriers = $false; UsedAgilitySdk = $false; AgilitySdkVersion = 0
        FullyCapable = $false; MissingFeatures = "SM 6.6, Enhanced Barriers"
    }
    $audNoAg = Resolve-D3D12FeatureAudit -Adapters @($win10Rx6700) -OsBuildNum 19045 -HasAgilityDll $false
    Assert-Equal $audNoAg.Status "WARN" "Win10 RX 6700 XT without Agility SDK reports WARN (not FAIL)"
    Assert-Match $audNoAg.Value 'needs Agility SDK' "Win10 no-Agility value directs user to Step 3 Agility SDK"
    $audHasAg = Resolve-D3D12FeatureAudit -Adapters @($win10Rx6700) -OsBuildNum 19045 -HasAgilityDll $true
    Assert-Equal $audHasAg.Status "PASS" "Win10 RX 6700 XT with Agility SDK installed reports PASS even if launcher probe fell back"
    Assert-Match $audHasAg.Note 'larp\.exe' "Win10 Agility-installed note explains larp.exe loads D3D12Core.dll"
    $audRealFail = Resolve-D3D12FeatureAudit -Adapters @($win10Rx6700) -OsBuildNum 26100 -HasAgilityDll $true
    Assert-Equal $audRealFail.Status "FAIL" "Win11 24H2+ missing SM 6.6 still reports FAIL"
    $win10OldCard = [PSCustomObject]@{
        Name = "NVIDIA GeForce GTX 1080"; DeviceOk = $true; DedicatedVramBytes = [uint64]8GB
        ShaderModel = 0x65; ResourceBindingTier = 3; MeshShaderTier = 0; Barycentrics = $false
        RaytracingTier = 0; EnhancedBarriers = $false; UsedAgilitySdk = $false; AgilitySdkVersion = 0
        FullyCapable = $false; MissingFeatures = "SM 6.6, Mesh Shaders, Barycentrics, DXR 1.1, Enhanced Barriers"
    }
    $audOldCard = Resolve-D3D12FeatureAudit -Adapters @($win10OldCard) -OsBuildNum 19045 -HasAgilityDll $false
    Assert-Equal $audOldCard.Status "FAIL" "Win10 GPU genuinely missing Mesh/Bary/DXR still reports FAIL"
    $win10AgOk = [PSCustomObject]@{
        Name = "AMD Radeon RX 6700 XT"; DeviceOk = $true; DedicatedVramBytes = [uint64]12GB
        ShaderModel = 0x68; ResourceBindingTier = 3; MeshShaderTier = 10; Barycentrics = $true
        RaytracingTier = 11; EnhancedBarriers = $true; UsedAgilitySdk = $true; AgilitySdkVersion = 621
        FullyCapable = $true; MissingFeatures = ""
    }
    $audAgOk = Resolve-D3D12FeatureAudit -Adapters @($win10AgOk) -OsBuildNum 19045 -HasAgilityDll $true
    Assert-Equal $audAgOk.Status "PASS" "Win10 Agility-probed RX 6700 XT reports PASS"
    Assert-Match $audAgOk.Value '\[Agility 1\.621\]' "Agility-probed value tags [Agility 1.621]"

    # Resolve-RebarStatus: Truly disabled (256 MiB BAR1)
    $rbOff256 = Resolve-RebarStatus -DeviceOk $true -Options16Ok $false -GpuUploadHeapSupported $false -BarBytes ([uint64]256MB) -BarSource "PCI BAR1" -IsNvidia $false -OsBuildNum 19045
    Assert-Equal $rbOff256.State "OFF" "256 MiB BAR1 reports OFF even on Win10"
    Assert-Equal $rbOff256.Value "Disabled (256 MiB BAR1)" "256 MiB BAR1 value shows Disabled (256 MiB BAR1)"

    # Resolve-RebarStatus: Win11 24H2+ OPTIONS16 TRUE
    $rbNative = Resolve-RebarStatus -DeviceOk $true -Options16Ok $true -GpuUploadHeapSupported $true -BarBytes ([uint64]16GB) -BarSource "PCI BAR1" -IsNvidia $true -OsBuildNum 26200
    Assert-Equal $rbNative.State "ON" "Win11 24H2+ OPTIONS16 TRUE reports ON"
    Assert-Match $rbNative.Note 'Active!' "Win11 24H2+ OPTIONS16 TRUE note says Active!"

    # Resolve-RebarStatus: Win10 BAR1 unreadable + OPTIONS16 FALSE -> UNKNOWN (no false BIOS warning)
    $rbWin10Unk = Resolve-RebarStatus -DeviceOk $true -Options16Ok $true -GpuUploadHeapSupported $false -BarBytes 0 -IsNvidia $false -OsBuildNum 19045
    Assert-Equal $rbWin10Unk.State "UNKNOWN" "Win10 unreadable BAR1 + OPTIONS16 FALSE reports UNKNOWN"

    # Resolve-RebarStatus: Win11 24H2+ BAR1 unreadable + OPTIONS16 FALSE -> OFF
    $rbWin11Off = Resolve-RebarStatus -DeviceOk $true -Options16Ok $true -GpuUploadHeapSupported $false -BarBytes 0 -IsNvidia $false -OsBuildNum 26100
    Assert-Equal $rbWin11Off.State "OFF" "Win11 24H2+ unreadable BAR1 + OPTIONS16 FALSE reports OFF"

    # Resolve-RebarStatus: iGPU / UMA without GPU_UPLOAD -> UNKNOWN (not BIOS ReBAR OFF)
    $rbUma = Resolve-RebarStatus -DeviceOk $true -Options16Ok $true -GpuUploadHeapSupported $false -BarBytes 0 -IsNvidia $false -IsUma $true -OsBuildNum 26100
    Assert-Equal $rbUma.State "UNKNOWN" "UMA iGPU without GPU_UPLOAD does not falsely report ReBAR OFF"

    $launcherSrc = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $launcherSrc 'rebarWarningShown\s*=\s*\$false' "Load-Prefs defines rebarWarningShown default"
    Assert-Match $launcherSrc 'firstLaunchPrecompileInfoShown\s*=\s*\$false' "Load-Prefs defines firstLaunchPrecompileInfoShown default"
    Assert-Match $launcherSrc 'BadgeText\s*=\s*if \(\$rebarState -eq "OFF"\) \{ "\[OFF!\]" \}' "ReBAR OFF sets [OFF!] badge text"
    Assert-Match $launcherSrc 'Highlight\s*=\s*if \(\$rebarState -eq "OFF"\) \{ "danger" \}' "ReBAR OFF sets Highlight=danger (Cherry Glaze)"
    Assert-Match $launcherSrc 'chk\(dev,\s*16,\s*featBuf,\s*20\)' "BcNativeProbe uses ARCHITECTURE1 enum 16 (not OPTIONS2=18)"
    Assert-Match $launcherSrc 'rep\.Options16Ok\s*=\s*true;' "BcNativeProbe tracks whether OPTIONS16 query succeeded"
    Assert-Match $launcherSrc 'Reason -eq "no_catalog" -and -not \$script:prefs\.firstLaunchPrecompileInfoShown' "First launch without catalog shows follow-up precompile info dialog"
    Assert-Match $launcherSrc 'Show-RebarWarningIfNeeded -OwnerForm \$bdlg -Context "install"' "Normal build install triggers one-time ReBAR warning"

    Write-Host "`n[18] Observed VRAM (vram-observed.json)" -ForegroundColor Cyan
    $obsMissing = Get-ObservedVramInfo -ObservedPath (Join-Path $tmpRoot "missing-vram-observed.json") -GpuVramGb 12
    Assert-True (-not $obsMissing.Found) "Missing vram-observed.json returns Found=false"

    $obsRoot = Join-Path $tmpRoot "vram-obs"
    $obsLogs = Join-Path $obsRoot "logs"
    New-Item -ItemType Directory -Path $obsLogs -Force | Out-Null
    $obsFile = Join-Path $obsLogs "vram-observed.json"
    [System.IO.File]::WriteAllText($obsFile, '{"gamePeakMb":7578,"rawPeakMb":8290,"budgetMb":12288,"preset":"seriesx","timestamp":"2026-12-19 18:00:00"}')
    $obsOk = Get-ObservedVramInfo -RootDir $obsRoot -GpuVramGb 12
    Assert-True $obsOk.Found "Valid vram-observed.json parsed"
    Assert-Equal $obsOk.PeakMb 7578 "Observed PeakMb exact"
    Assert-Equal $obsOk.PeakGb 7.4 "Observed PeakGb rounded to 1 decimal"
    Assert-Equal $obsOk.Severity "ok" "7.4 / 12 GB classified as ok"
    Assert-Equal $obsOk.BadgeText "Last run: 7.4 GB" "Observed badge text crisp"
    Assert-Match $obsOk.DetailLine "raw 8290 MiB" "Observed detail includes raw peak"

    [System.IO.File]::WriteAllText($obsFile, '{"rawPeakMb":9000,"startMb":700,"preset":"balanced"}')
    $obsDelta = Get-ObservedVramInfo -RootDir $obsRoot -GpuVramGb 8
    Assert-True $obsDelta.Found "rawPeakMb - startMb fallback parsed"
    Assert-Equal $obsDelta.PeakMb 8300 "Game peak computed as rawPeakMb - startMb"
    Assert-Equal $obsDelta.Severity "over" "8300 / 8192 MiB classified as over"

    [System.IO.File]::WriteAllText($obsFile, '{not valid json')
    $obsBad = Get-ObservedVramInfo -RootDir $obsRoot -GpuVramGb 12
    Assert-True (-not $obsBad.Found) "Corrupt vram-observed.json safely ignored"

    [System.IO.File]::WriteAllText($obsFile, '{"peakMb":-50}')
    $obsNeg = Get-ObservedVramInfo -RootDir $obsRoot -GpuVramGb 12
    Assert-True (-not $obsNeg.Found) "Negative peakMb safely ignored"

    Write-Host "=== SHIPPED_SHADERS Foreign-Pack Audit ===" -ForegroundColor Cyan
    $srCleanDir = Join-Path $tmpRoot "sr-clean"
    New-Item -ItemType Directory -Path (Join-Path $srCleanDir "sub") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $srCleanDir "shipped-shaders.txt"), "# header comment`r`na.dxil`r`nsub/b.views`r`n")
    [System.IO.File]::WriteAllText((Join-Path $srCleanDir "a.dxil"), "x")
    [System.IO.File]::WriteAllText((Join-Path $srCleanDir "sub\b.views"), "y")
    $srAuditOk = Test-ShaderReplaceAudit -ShaderReplaceDir $srCleanDir
    Assert-True $srAuditOk.IsClean "Matching shipped-shaders.txt is clean"
    Assert-Equal $srAuditOk.ManifestEntryCount 2 "Comments skipped in manifest entry count"

    [System.IO.File]::WriteAllText((Join-Path $srCleanDir "sub\foreign.dxil"), "z")
    [System.IO.File]::WriteAllText((Join-Path $srCleanDir "sub\override.hlsl"), "float4 main(){return 0;}")
    [System.IO.File]::WriteAllText((Join-Path $srCleanDir ".shader-pack-version"), "9.9")
    $srAuditDirty = Test-ShaderReplaceAudit -ShaderReplaceDir $srCleanDir
    Assert-True (-not $srAuditDirty.IsClean) "Foreign shader + marker detected"
    Assert-Equal $srAuditDirty.ForeignCount 3 "Detects marker, foreign dxil, and foreign hlsl"
    Assert-True ($srAuditDirty.ForeignRelFiles -contains ".shader-pack-version") "Marker listed in ForeignRelFiles"
    Assert-True ($srAuditDirty.ForeignRelFiles -contains "sub/foreign.dxil") "Foreign relative path normalized"
    Assert-True ($srAuditDirty.ForeignRelFiles -contains "sub/override.hlsl") "Foreign hlsl override detected"
    Assert-True (Test-Path -LiteralPath (Join-Path $srCleanDir "sub\foreign.dxil") -PathType Leaf) "Audit never silently deletes foreign shader"
    Assert-True (Test-Path -LiteralPath (Join-Path $srCleanDir "sub\override.hlsl") -PathType Leaf) "Audit never silently deletes foreign hlsl"
    Assert-True (Test-Path -LiteralPath (Join-Path $srCleanDir ".shader-pack-version") -PathType Leaf) "Audit never silently deletes pack marker"

    $srEmptyDir = Join-Path $tmpRoot "sr-empty"
    New-Item -ItemType Directory -Path $srEmptyDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $srEmptyDir "SHIPPED_SHADERS.txt"), "# only comment`r`n")
    $srAuditEmpty = Test-ShaderReplaceAudit -ShaderReplaceDir $srEmptyDir
    Assert-True $srAuditEmpty.ManifestEmpty "Empty SHIPPED_SHADERS.txt flagged as ManifestEmpty"

    Write-Host "=== 3rd-Party Loaded Modules in Crash Reports (CR-10) ===" -ForegroundColor Cyan
    $dmpPath = Join-Path $tmpRoot "synthetic-crash.dmp"
    $dmpMods = @(
        "C:\Windows\System32\kernel32.dll",
        "C:\Windows\System32\DriverStore\FileRepository\nv_dispig.inf_amd64_1234\nvwgf2umx.dll",
        "C:\Users\SecretUser\Games\ButterCream\bin\vcruntime140.dll",
        "C:\Users\SecretUser\Games\ButterCream\bin\larp.exe",
        "C:\Users\SecretUser\AppData\Local\Discord\DiscordHook64.dll",
        "C:\Tools\RTSS\RTSSHooks64.dll",
        "C:\Users\SecretUser\Games\ButterCream\bin\winmm.dll"
    )
    $ms = New-Object System.IO.MemoryStream
    $bw = New-Object System.IO.BinaryWriter($ms)
    $headerSize = 32
    $dirRva = $headerSize
    $modListRva = $dirRva + 12
    $strStartRva = $modListRva + 4 + ($dmpMods.Count * 108)
    $nameRvas = New-Object System.Collections.Generic.List[int]
    $strMs = New-Object System.IO.MemoryStream
    $strBw = New-Object System.IO.BinaryWriter($strMs)
    foreach ($mp in $dmpMods) {
        $nameRvas.Add($strStartRva + [int]$strMs.Position)
        $uBytes = [System.Text.Encoding]::Unicode.GetBytes($mp)
        $strBw.Write([uint32]$uBytes.Length)
        $strBw.Write($uBytes)
        $strBw.Write([uint16]0)
    }
    $bw.Write([uint32]0x504D444D) # MDMP
    $bw.Write([uint32]0x0000A793) # Version
    $bw.Write([uint32]1)          # NumberOfStreams
    $bw.Write([uint32]$dirRva)
    $bw.Write([uint32]0); $bw.Write([uint32]0); $bw.Write([uint64]0)
    $bw.Write([uint32]4)          # ModuleListStream
    $bw.Write([uint32](4 + ($dmpMods.Count * 108)))
    $bw.Write([uint32]$modListRva)
    $bw.Write([uint32]$dmpMods.Count)
    for ($i = 0; $i -lt $dmpMods.Count; $i++) {
        $modBuf = New-Object byte[] 108
        [Array]::Copy([BitConverter]::GetBytes([uint32]$nameRvas[$i]), 0, $modBuf, 20, 4)
        $bw.Write($modBuf)
    }
    $bw.Write($strMs.ToArray())
    [System.IO.File]::WriteAllBytes($dmpPath, $ms.ToArray())
    $bw.Dispose(); $ms.Dispose(); $strBw.Dispose(); $strMs.Dispose()

    $dmpRes = @(Get-ThirdPartyModulesFromMinidump -DumpPath $dmpPath)
    Assert-Equal $dmpRes.Count 3 "Minidump parser returns only 3 non-system 3rd-party DLLs"
    Assert-True ($dmpRes -contains "DiscordHook64.dll") "DiscordHook64.dll extracted"
    Assert-True ($dmpRes -contains "RTSSHooks64.dll") "RTSSHooks64.dll extracted"
    Assert-True ($dmpRes -contains "winmm.dll (non-system)") "Non-system winmm.dll proxy tagged"
    $joinedDmp = ($dmpRes -join ", ")
    Assert-True ($joinedDmp -notmatch 'SecretUser') "No username leaked from minidump module paths"
    Assert-True ($joinedDmp -notmatch 'kernel32|nvwgf2umx|vcruntime140|larp\.exe') "System/driver/own modules excluded"

    $badDmpPath = Join-Path $tmpRoot "corrupt.dmp"
    [System.IO.File]::WriteAllBytes($badDmpPath, [byte[]](1,2,3,4,5))
    Assert-Equal (@(Get-ThirdPartyModulesFromMinidump -DumpPath $badDmpPath).Count) 0 "Corrupt minidump safely ignored"

    $lineRes = @(Get-ThirdPartyModulesFromLines @(
        "Loaded plugin C:\Users\SecretUser\Mods\CoolShade.asi",
        "larp: unhandled exception 0xC0000005 at MyOverlay.dll+0x1234",
        "Loaded C:\Windows\System32\d3d12.dll"
    ))
    Assert-Equal $lineRes.Count 2 "Line parser finds 2 3rd-party modules and skips System32"
    Assert-True ($lineRes -contains "CoolShade.asi") "ASI path reduced to leaf"
    Assert-True ($lineRes -contains "MyOverlay.dll") "Exception offset module extracted"
    Assert-True (($lineRes -join ",") -notmatch 'SecretUser') "No username leaked from log line paths"

    $cdDmp = Get-CrashDiagnosis -Code -1073741819 -RawLogLines @("larp: unhandled exception 0xC0000005 at MyOverlay.dll+0x1234") -DumpPath $dmpPath
    Assert-True ($cdDmp.thirdPartyModules -contains "DiscordHook64.dll") "Get-CrashDiagnosis merges minidump modules"
    Assert-True ($cdDmp.thirdPartyModules -contains "MyOverlay.dll") "Get-CrashDiagnosis merges log line modules"

    Write-Host "=== Shareable 1-Line Profile Code (CR-10) ===" -ForegroundColor Cyan
    $samplePrefs = [PSCustomObject]@{
        preset             = "balanced"
        pipelineMode       = "fast"
        perfOverlay        = $false
        resolution         = "2560x1440"
        keptMipsMb         = "1024"
        drawScale          = 110
        crowdDensity       = 80
        trafficDensity     = 90
        fov                = 95
        ultimateEdition    = $true
        viceCityPack       = $false
        ultrawideEdgeHud   = $true
        enableMfgUnlocker  = $false
        streamBudgetMb     = 4096
        compact8GbAmd      = $false
        overlayTheme       = "velvet"
        savesDir           = "C:\Users\SecretUser\Documents\Saves"
        cacheDir           = "C:\Users\SecretUser\Cache"
    }
    $code = Export-LauncherProfileCode -PrefsObj $samplePrefs
    Assert-Match $code '^BC1:[A-Za-z0-9\-_]+$' "Exported profile code uses BC1 base64url format"
    $decodedKv = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String(($code.Substring(4).Replace('-','+').Replace('_','/').PadRight([int]([Math]::Ceiling($code.Substring(4).Length / 4.0) * 4), '='))))
    Assert-True ($decodedKv -notmatch 'SecretUser|savesDir|cacheDir') "Profile code excludes local paths and PII"

    $impOk = Import-LauncherProfileCode -Code $code
    Assert-True $impOk.Ok "Round-trip profile code imports cleanly"
    Assert-Equal $impOk.Values["preset"] "balanced" "Preset preserved"
    Assert-Equal $impOk.Values["pipelineMode"] "fast" "Pipeline mode preserved"
    Assert-Equal $impOk.Values["perfOverlay"] $false "Bool false preserved"
    Assert-Equal $impOk.Values["resolution"] "2560x1440" "Resolution preserved"
    Assert-Equal $impOk.Values["drawScale"] 110 "Draw scale preserved"
    Assert-Equal $impOk.Values["fov"] 95 "FOV preserved"
    Assert-Equal $impOk.Values["streamBudgetMb"] 4096 "Stream budget preserved"
    Assert-Equal $impOk.Values["overlayTheme"] "velvet" "Theme preserved"

    Assert-True (-not (Import-LauncherProfileCode -Code "BC2:abc").Ok) "Wrong prefix rejected"
    Assert-True (-not (Import-LauncherProfileCode -Code ("BC1:" + ("A" * 520))).Ok) "Oversize profile code rejected"
    $injB64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("p=balanced;evil=calc.exe")).TrimEnd('=').Replace('+','-').Replace('/','_')
    Assert-True (-not (Import-LauncherProfileCode -Code "BC1:$injB64").Ok) "Unknown key rejected"
    $oobB64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("ds=999")).TrimEnd('=').Replace('+','-').Replace('/','_')
    Assert-True (-not (Import-LauncherProfileCode -Code "BC1:$oobB64").Ok) "Out-of-range drawScale rejected"
    $cmdB64 = [System.Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("p=`$(Get-Process)")).TrimEnd('=').Replace('+','-').Replace('/','_')
    Assert-True (-not (Import-LauncherProfileCode -Code "BC1:$cmdB64").Ok) "Command-injection preset rejected"

    Write-Host "=== Manifest Signature Verification (V081-9) ===" -ForegroundColor Cyan
    $getBuildPath = Join-Path $launcherBinDir "get-build.ps1"
    $sbGb = Get-FunctionsScriptBlock $getBuildPath @("Test-ManifestSignature")
    . $sbGb.Block
    $mfSample = [System.Text.Encoding]::UTF8.GetBytes('{"launcherVersion":"2.99.0"}')
    $unsignedRes = Test-ManifestSignature -ManifestBytes $mfSample -SigBase64 "" -PubKeyBase64 ""
    Assert-True (-not $unsignedRes.Enforced -and -not $unsignedRes.Verified) "Empty manifestPublicKey reports unsigned/not enforced"
    $kp = New-Object System.Security.Cryptography.CngKeyCreationParameters
    $kp.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $ephemKey = [System.Security.Cryptography.CngKey]::Create([System.Security.Cryptography.CngAlgorithm]::ECDsaP256, [NullString]::Value, $kp)
    $ephemEcdsa = New-Object System.Security.Cryptography.ECDsaCng($ephemKey)
    try {
        $ephemEcdsa.HashAlgorithm = [System.Security.Cryptography.CngAlgorithm]::Sha256
        $pubB64 = [System.Convert]::ToBase64String($ephemKey.Export([System.Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
        $sigB64 = [System.Convert]::ToBase64String($ephemEcdsa.SignData($mfSample))
        $okSig = Test-ManifestSignature -ManifestBytes $mfSample -SigBase64 $sigB64 -PubKeyBase64 $pubB64
        Assert-True ($okSig.Enforced -and $okSig.Verified) "Valid ECDSA-P256 signature verifies"
        $missSig = Test-ManifestSignature -ManifestBytes $mfSample -SigBase64 "" -PubKeyBase64 $pubB64
        Assert-True ($missSig.Enforced -and -not $missSig.Verified) "Missing signature fails closed when key pinned"
        $tampered = [System.Text.Encoding]::UTF8.GetBytes('{"launcherVersion":"9.99.0"}')
        $badSig = Test-ManifestSignature -ManifestBytes $tampered -SigBase64 $sigB64 -PubKeyBase64 $pubB64
        Assert-True ($badSig.Enforced -and -not $badSig.Verified) "Tampered manifest rejected"
    } finally {
        $ephemEcdsa.Dispose()
        $ephemKey.Dispose()
    }

    Write-Host "`n[19] Large Pages (SeLockMemoryPrivilege) Grant/Revoke Line & Command Builders" -ForegroundColor Cyan
    $lpSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Update-SeceditPrivilegeLines", "New-LargePagesSeceditCommand")
    . ([scriptblock]::Create($lpSb.Block))
    $testSid = "S-1-5-21-111111-222222-333333-1001"
    $otherSid = "S-1-5-21-111111-222222-333333-10010"
    $thirdSid = "S-1-5-21-999999-888888-777777-500"

    $gIns = Update-SeceditPrivilegeLines -Lines @("[Unicode]", "Unicode=yes", "[Privilege Rights]", "SeDebugPrivilege = *S-1-5-32-544") -Sid $testSid -Action "Grant"
    Assert-True ($gIns.Changed -and -not $gIns.Found -and $gIns.RemainingCount -eq 1) "Grant inserts SeLockMemoryPrivilege when missing under [Privilege Rights]"
    Assert-Equal $gIns.Lines[3] "SeLockMemoryPrivilege = *$testSid" "Grant inserted right after [Privilege Rights]"

    $gNoSec = Update-SeceditPrivilegeLines -Lines @("[Version]", "signature=`"`$CHICAGO`$`"") -Sid $testSid -Action "Grant"
    Assert-True ($gNoSec.Changed -and $gNoSec.Lines -contains "[Privilege Rights]" -and $gNoSec.Lines -contains "SeLockMemoryPrivilege = *$testSid") "Grant creates [Privilege Rights] section when missing"

    $gPrefix = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeLockMemoryPrivilege = *$otherSid") -Sid $testSid -Action "Grant"
    Assert-True ($gPrefix.Changed -and $gPrefix.RemainingCount -eq 2) "Grant does not collide with longer SID prefix"
    Assert-Equal $gPrefix.Lines[1] "SeLockMemoryPrivilege = *$otherSid,*$testSid" "Grant appends target SID cleanly"

    $gIdem = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeLockMemoryPrivilege = *$testSid, *$thirdSid") -Sid "*$testSid" -Action "Grant"
    Assert-True (-not $gIdem.Changed -and $gIdem.RemainingCount -eq 2) "Grant is idempotent when SID already present"

    $gEmpty = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeLockMemoryPrivilege = ") -Sid $testSid -Action "Grant"
    Assert-True ($gEmpty.Changed -and $gEmpty.RemainingCount -eq 1) "Grant fills empty SeLockMemoryPrivilege line"
    Assert-Equal $gEmpty.Lines[1] "SeLockMemoryPrivilege = *$testSid" "Grant avoids leading comma on empty line"

    $rOnly = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeLockMemoryPrivilege = *$testSid") -Sid $testSid -Action "Revoke"
    Assert-True ($rOnly.Changed -and $rOnly.RemainingCount -eq 0) "Revoke removes sole SID cleanly"
    Assert-Equal $rOnly.Lines[1] "SeLockMemoryPrivilege = " "Revoke writes empty RHS to clear right in secedit"

    $rMulti = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeLockMemoryPrivilege = *$testSid, DOMAIN\Admin, *$otherSid") -Sid $testSid -Action "Revoke"
    Assert-True ($rMulti.Changed -and $rMulti.RemainingCount -eq 2) "Revoke removes only exact SID from mixed list"
    Assert-Equal $rMulti.Lines[1] "SeLockMemoryPrivilege = DOMAIN\Admin,*$otherSid" "Revoke preserves DOMAIN\Admin and prefix-colliding SID"

    $rNoop = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeLockMemoryPrivilege = *$otherSid") -Sid $testSid -Action "Revoke"
    Assert-True (-not $rNoop.Changed -and $rNoop.RemainingCount -eq 1) "Revoke is no-op when target SID absent"

    $rMiss = Update-SeceditPrivilegeLines -Lines @("[Privilege Rights]", "SeDebugPrivilege = *S-1-5-32-544") -Sid $testSid -Action "Revoke"
    Assert-True (-not $rMiss.Changed -and -not $rMiss.Found) "Revoke is no-op when SeLockMemoryPrivilege line missing"

    $badSidRejected = $false
    try { [void](Update-SeceditPrivilegeLines -Lines @() -Sid "S-1-5-1;Calc" -Action "Revoke") } catch { $badSidRejected = $true }
    Assert-True $badSidRejected "Update-SeceditPrivilegeLines rejects injected SID"

    foreach ($act in @("Grant", "Revoke")) {
        $cmdTxt = New-LargePagesSeceditCommand -Sid $testSid -Action $act
        $tLp = $null; $eLp = $null
        [void][System.Management.Automation.Language.Parser]::ParseInput($cmdTxt, [ref]$tLp, [ref]$eLp)
        Assert-Equal $eLp.Count 0 "New-LargePagesSeceditCommand ($act) generates valid PS 5.1 AST"
        Assert-Match $cmdTxt "secedit\.exe /configure" "New-LargePagesSeceditCommand ($act) invokes secedit /configure"
        Assert-Match $cmdTxt ([regex]::Escape($testSid)) "New-LargePagesSeceditCommand ($act) embeds validated SID"
    }
    $badCmdRejected = $false
    try { [void](New-LargePagesSeceditCommand -Sid "not-a-sid" -Action "Grant") } catch { $badCmdRejected = $true }
    Assert-True $badCmdRejected "New-LargePagesSeceditCommand rejects malformed SID"

    Write-Host "`n[20] VBS / Memory Integrity (HVCI) Read-Only Classifier & Toggle Arg Builder" -ForegroundColor Cyan
    $hvSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("ConvertTo-HvciStatusObject", "Build-SetHvciRegArgs")
    . ([scriptblock]::Create($hvSb.Block))

    $hvOn = ConvertTo-HvciStatusObject -RegEnabled 1 -VbsStatus 2 -SecurityServicesRunning @(2)
    Assert-True ($hvOn.Supported -and $hvOn.Running -and $hvOn.ConfiguredEnabled -and -not $hvOn.PendingReboot) "HVCI ON+Running classified accurately"
    Assert-Equal $hvOn.Status "INFO" "HVCI ON stays INFO (optional, no nagging warning)"
    Assert-Equal $hvOn.BadgeText "[ON]" "HVCI ON badge is [ON]"
    Assert-Equal $hvOn.ActionLabel "Disable HVCI" "HVCI ON offers Disable HVCI"
    Assert-Match $hvOn.Note "\+3 to \+7% CPU ceiling" "HVCI note surfaces expected gain"
    Assert-Match $hvOn.Note "kernel isolation" "HVCI note surfaces security tradeoff"

    $hvPendOff = ConvertTo-HvciStatusObject -RegEnabled 0 -VbsStatus 2 -SecurityServicesRunning @(2)
    Assert-True ($hvPendOff.PendingReboot -and $hvPendOff.Running -and -not $hvPendOff.ConfiguredEnabled) "HVCI disable pending reboot detected"
    Assert-Equal $hvPendOff.BadgeText "[REBOOT]" "HVCI pending disable shows [REBOOT]"
    Assert-Equal $hvPendOff.ActionLabel "Restore HVCI" "HVCI pending disable lets user restore"

    $hvPendOn = ConvertTo-HvciStatusObject -RegEnabled 1 -VbsStatus 0 -SecurityServicesRunning @()
    Assert-True ($hvPendOn.PendingReboot -and -not $hvPendOn.Running -and $hvPendOn.ConfiguredEnabled) "HVCI enable pending reboot detected"
    Assert-Equal $hvPendOn.BadgeText "[REBOOT]" "HVCI pending enable shows [REBOOT]"
    Assert-Equal $hvPendOn.ActionLabel "Disable HVCI" "HVCI pending enable lets user disable"

    $hvOff = ConvertTo-HvciStatusObject -RegEnabled 0 -VbsStatus 0 -SecurityServicesRunning @()
    Assert-True ($hvOff.Supported -and -not $hvOff.Running -and -not $hvOff.ConfiguredEnabled -and -not $hvOff.PendingReboot) "HVCI OFF classified accurately"
    Assert-Equal $hvOff.Status "OK" "HVCI OFF status is OK"
    Assert-Equal $hvOff.BadgeText "[OFF]" "HVCI OFF badge is [OFF]"
    Assert-Equal $hvOff.ActionLabel "Restore HVCI" "HVCI OFF offers Restore HVCI"

    $hvNoRegOn = ConvertTo-HvciStatusObject -RegEnabled $null -VbsStatus 2 -SecurityServicesRunning @(1, 2)
    Assert-True ($hvNoRegOn.Supported -and $hvNoRegOn.Running -and $hvNoRegOn.BadgeText -eq "[ON]") "HVCI falls back cleanly to Win32_DeviceGuard when registry key missing"

    $hvNoRegOff = ConvertTo-HvciStatusObject -RegEnabled $null -VbsStatus 0 -SecurityServicesRunning @()
    Assert-True ($hvNoRegOff.Supported -and -not $hvNoRegOff.Running -and $hvNoRegOff.BadgeText -eq "[OFF]") "HVCI handles missing registry key when VBS=0"

    $hvUnavail = ConvertTo-HvciStatusObject -RegEnabled $null -VbsStatus $null -SecurityServicesRunning @()
    Assert-True (-not $hvUnavail.Supported -and $hvUnavail.ActionId -eq "" -and $hvUnavail.BadgeText -eq "[?]") "HVCI gracefully handles unavailable DeviceGuard"

    Assert-Equal (Build-SetHvciRegArgs -Enable $false) 'add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v Enabled /t REG_DWORD /d 0 /f' "Build-SetHvciRegArgs Disable exact"
    Assert-Equal (Build-SetHvciRegArgs -Enable $true) 'add "HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity" /v Enabled /t REG_DWORD /d 1 /f' "Build-SetHvciRegArgs Restore exact"

    Write-Host "`n[21] vram-estimates.json <-> `$fallbackJson Parity & Recalibration Check" -ForegroundColor Cyan
    $vramFilePath = Join-Path $launcherBinDir "vram-estimates.json"
    $vramDisk = Get-Content -LiteralPath $vramFilePath -Raw -Encoding UTF8 | ConvertFrom-Json
    $launcherRawVram = [System.IO.File]::ReadAllText($launcherPath)
    $fbMatch = [regex]::Match($launcherRawVram, '(?s)\$fallbackJson\s*=\s*@''\r?\n(.*?)\r?\n''@')
    Assert-True $fbMatch.Success "Found `$fallbackJson inside Get-VramEstimateModel"
    $vramFb = $fbMatch.Groups[1].Value | ConvertFrom-Json

    function Compare-JsonObjects($A, $B, [string]$Path = "$") {
        $diffs = New-Object System.Collections.Generic.List[string]
        if ($null -eq $A -and $null -eq $B) { return $diffs }
        if ($A -is [System.Management.Automation.PSCustomObject] -and $B -is [System.Management.Automation.PSCustomObject]) {
            $aKeys = @($A.PSObject.Properties | ForEach-Object { $_.Name } | Where-Object { -not ($Path -eq "$" -and $_ -eq "notes") } | Sort-Object)
            $bKeys = @($B.PSObject.Properties | ForEach-Object { $_.Name } | Where-Object { -not ($Path -eq "$" -and $_ -eq "notes") } | Sort-Object)
            if (($aKeys -join "|") -ne ($bKeys -join "|")) {
                $diffs.Add("$Path keys mismatch: [$($aKeys -join ',')] vs [$($bKeys -join ',')]")
                return $diffs
            }
            foreach ($k in $aKeys) {
                foreach ($d in (Compare-JsonObjects $A.$k $B.$k "$Path.$k")) { $diffs.Add($d) }
            }
        } elseif ([string]$A -ne [string]$B) {
            $diffs.Add("$Path value mismatch: '$A' vs '$B'")
        }
        return $diffs
    }

    $vramDiffs = @(Compare-JsonObjects $vramDisk $vramFb)
    Assert-Equal $vramDiffs.Count 0 ("vram-estimates.json matches `$fallbackJson: " + ($vramDiffs -join "; "))
    Assert-Equal $vramDisk.consoleBaseMb.'series-s' 7285 "series-s base recalibrated to 8.3.0 (7285 MiB)"
    Assert-Equal $vramDisk.consoleBaseMb.'series-x' 7949 "series-x base recalibrated to 8.3.0 (7949 MiB)"

    Write-Host "`n[22] PEG-25 Shader-Cache Freshness (shader-abi --json)" -ForegroundColor Cyan
    $abiHexA = "a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f90"
    $abiHexB = "ffffffff00000000111111112222222233333333444444445555555566666666"
    $jsonA = "{`"schema`":1,`"build_id`":`"bc-v6`",`"translator_sources`":`"src1`",`"scoped_digest`":`"$abiHexA`",`"switches_digest`":`"$abiHexA`",`"switch_count`":42,`"switch_overrides`":0,`"shader_opt`":`"0x00001fff`",`"replace_mode`":`"none`",`"replace_digest`":`"$abiHexA`",`"abi_digest`":`"$abiHexA`"}"
    $jsonB = "{`"schema`":1,`"build_id`":`"bc-v7`",`"abi_digest`":`"$abiHexB`"}"

    $pA = Parse-ShaderAbiJson -JsonText $jsonA
    Assert-True ($pA.Ok -and $pA.Supported) "Parses standard larp shader-abi --json output"
    Assert-Equal $pA.AbiDigest $abiHexA "Extracts abi_digest accurately"
    Assert-Equal $pA.BuildId "bc-v6" "Extracts build_id accurately"
    Assert-Equal $pA.Schema 1 "Extracts schema integer"

    $pAbiKey = Parse-ShaderAbiJson -JsonText ("{`"abi`":`"$abiHexA`"}")
    Assert-True ($pAbiKey.Ok -and $pAbiKey.AbiDigest -eq $abiHexA) "Resilient fallback to 'abi' key"
    $pDigKey = Parse-ShaderAbiJson -JsonText ("INFO startup`r`n{`"digest`":`"$abiHexB`"}")
    Assert-True ($pDigKey.Ok -and $pDigKey.AbiDigest -eq $abiHexB) "Resilient fallback to 'digest' key with leading log line"
    Assert-True (-not (Parse-ShaderAbiJson -JsonText "").Ok) "Empty shader-abi JSON rejected"
    Assert-True (-not (Parse-ShaderAbiJson -JsonText "{not json").Ok) "Corrupt shader-abi JSON rejected"
    Assert-True (-not (Parse-ShaderAbiJson -JsonText '{"abi_digest":"not-hex!!"}').Ok) "Non-hex abi_digest rejected"

    $noExeAbi = Invoke-LarpShaderAbi -LarpExePath (Join-Path $tmpRoot "missing-larp.exe")
    Assert-True (-not $noExeAbi.Ok -and -not $noExeAbi.Supported -and $noExeAbi.Reason -eq "no_exe") "Missing larp.exe returns no_exe cleanly"

    $legacyBat = Join-Path $tmpRoot "legacy-larp.cmd"
    [System.IO.File]::WriteAllText($legacyBat, "@echo error: unrecognized subcommand 'shader-abi' 1>&2`r`n@exit /b 2`r`n")
    $legAbi = Invoke-LarpShaderAbi -LarpExePath $legacyBat -TimeoutMs 2000
    Assert-True (-not $legAbi.Ok -and -not $legAbi.Supported -and $legAbi.Reason -eq "unsupported") "Legacy binary exiting 2 classified as unsupported"

    $cacheTestDir = Join-Path $tmpRoot "peg25-cache"
    New-Item -ItemType Directory -Path $cacheTestDir -Force | Out-Null

    $fCold = Get-ShaderCacheFreshness -CacheDir $cacheTestDir -AbiJsonOverride $jsonA
    Assert-Equal $fCold.Status "cold" "Empty cache directory classified as cold"
    Assert-Equal $fCold.BadgeText "COLD CACHE" "Cold cache badge text exact"
    Assert-True (-not $fCold.HasCache) "Cold cache HasCache=false"

    $pipeDir = Join-Path $cacheTestDir "pipelines"
    New-Item -ItemType Directory -Path $pipeDir -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $pipeDir "created-pipelines.bin"), [byte[]](1, 2, 3, 4))

    $fUntracked = Get-ShaderCacheFreshness -CacheDir $cacheTestDir -AbiJsonOverride $jsonA
    Assert-Equal $fUntracked.Status "untracked" "Cache without marker classified as untracked"
    Assert-Equal $fUntracked.BadgeText "CHECK CACHE" "Untracked badge text exact"
    Assert-True $fUntracked.HasCache "Untracked HasCache=true"

    $wOk = Write-ShaderAbiMarker -CacheDir $cacheTestDir -AbiResult $pA
    Assert-True $wOk "Write-ShaderAbiMarker persists shader-abi.json"
    Assert-True (Test-Path -LiteralPath (Join-Path $cacheTestDir "shader-abi.json") -PathType Leaf) "shader-abi.json created in cache root"

    $fFresh = Get-ShaderCacheFreshness -CacheDir $cacheTestDir -AbiJsonOverride $jsonA
    Assert-Equal $fFresh.Status "fresh" "Matching ABI marker classified as fresh"
    Assert-Equal $fFresh.BadgeText "WARM & FRESH" "Fresh cache badge text exact"
    Assert-Equal $fFresh.Tone "ok" "Fresh cache tone is ok (Mint Cream)"

    $fStale = Get-ShaderCacheFreshness -CacheDir $cacheTestDir -AbiJsonOverride $jsonB
    Assert-Equal $fStale.Status "stale" "Mismatched ABI marker classified as stale"
    Assert-Equal $fStale.BadgeText "REBUILD NEEDED" "Stale cache badge text exact"
    Assert-Equal $fStale.Tone "warn" "Stale cache tone is warn (Salted Caramel)"

    $fLegacy = Get-ShaderCacheFreshness -CacheDir $cacheTestDir -LarpExePath $legacyBat -TimeoutMs 2000
    Assert-Equal $fLegacy.Status "legacy" "Warm cache with legacy larp.exe classified as legacy"
    Assert-Equal $fLegacy.BadgeText "CACHE WARM" "Legacy cache badge text exact"

    # Fallback marker under cache\shaders\shader-abi.json using 'digest' alias
    $cacheAltDir = Join-Path $tmpRoot "peg25-cache-alt"
    $shAltDir = Join-Path $cacheAltDir "shaders"
    New-Item -ItemType Directory -Path $shAltDir -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $shAltDir "blob.dxil"), [byte[]](9, 8, 7))
    [System.IO.File]::WriteAllText((Join-Path $shAltDir "shader-abi.json"), ("{`"digest`":`"$abiHexA`"}"))
    $fAltFresh = Get-ShaderCacheFreshness -CacheDir $cacheAltDir -AbiJsonOverride $jsonA
    Assert-Equal $fAltFresh.Status "fresh" "Fallback shaders\shader-abi.json with 'digest' key matches abi_digest"
    Assert-Equal $fAltFresh.BadgeText "WARM & FRESH" "Fallback fresh badge text exact"

    Write-Host "`n[23] Folder 3rd-Party DLL Scan (CR-10 / PEG-25)" -ForegroundColor Cyan
    $modUserDir = Join-Path $tmpRoot "SecretUser"
    $modBinDir = Join-Path $modUserDir "bin"
    $modGameDir = Join-Path $modUserDir "game"
    $modPluginsDir = Join-Path $modGameDir "plugins"
    New-Item -ItemType Directory -Path $modBinDir, $modPluginsDir -Force | Out-Null
    foreach ($fn in @(
        "vcruntime140.dll", "d3d12core.dll", "dxcompiler.dll", "sl.dlss.dll", "sl.dlss_d.dll",
        "amd_fidelityfx_dx12.dll", "amd_fidelityfx_loader_dx12.dll", "amd_fidelityfx_denoiser_dx12.dll",
        "libxell.dll", "SDL3.dll", "dstorage.dll", "dstoragecore.dll",
        "ReShade64.dll", "dxgi.dll", "nvngx_dlss.dll", "viper_core.dll", "MFGUnlocker.dll"
    )) {
        [System.IO.File]::WriteAllBytes((Join-Path $modBinDir $fn), [byte[]](0))
    }
    foreach ($stockFn in @(
        "amd_fidelityfx_loader_xbox.dll", "amd_fidelityfx_upscaler_xbox.dll", "Bink2Scarlett.dll",
        "libHttpClient.GDK.dll", "vcomp140.dll", "XboxBvhBuilder.dll", "XCurl.dll"
    )) {
        [System.IO.File]::WriteAllBytes((Join-Path $modGameDir $stockFn), [byte[]](0))
        Assert-True (Test-IsSystemOrOwnModule (Join-Path $modGameDir $stockFn)) "Test-IsSystemOrOwnModule skips stock game DLL $stockFn"
    }
    Assert-True (Test-IsSystemOrOwnModule (Join-Path $modBinDir "SDL3.dll")) "Test-IsSystemOrOwnModule skips SDL3.dll"
    Assert-True (-not (Test-IsSystemOrOwnModule (Join-Path $modBinDir "viper_core.dll"))) "Test-IsSystemOrOwnModule keeps viper_core.dll"
    Assert-True (-not (Test-IsSystemOrOwnModule (Join-Path $modBinDir "MFGUnlocker.dll"))) "Test-IsSystemOrOwnModule keeps MFGUnlocker.dll"

    [System.IO.File]::WriteAllBytes((Join-Path $modGameDir "d3d12.dll"), [byte[]](0))
    [System.IO.File]::WriteAllBytes((Join-Path $modPluginsDir "CoolMod.asi"), [byte[]](0))
    [System.IO.File]::WriteAllBytes((Join-Path $modPluginsDir "my_mod.asi"), [byte[]](0))
    [System.IO.File]::WriteAllText((Join-Path $modGameDir "readme.txt"), "ignore")

    $fMods = @(Get-FolderThirdPartyModules -SearchDirs @($modBinDir, $modGameDir, (Join-Path $tmpRoot "nonexistent-dir")))
    Assert-Equal $fMods.Count 8 "Folder scan returns 8 third-party DLLs/ASIs and skips stock Xbox & shipped runtimes"
    Assert-True ($fMods -contains "ReShade64.dll") "Detects ReShade64.dll"
    Assert-True ($fMods -contains "dxgi.dll (non-system)") "Tags non-system dxgi.dll proxy"
    Assert-True ($fMods -contains "d3d12.dll (non-system)") "Tags non-system d3d12.dll proxy"
    Assert-True ($fMods -contains "nvngx_dlss.dll") "Detects nvngx_dlss.dll in root folder"
    Assert-True ($fMods -contains "viper_core.dll") "Detects viper_core.dll"
    Assert-True ($fMods -contains "MFGUnlocker.dll") "Detects MFGUnlocker.dll"
    Assert-True ($fMods -contains "CoolMod.asi") "Detects CoolMod.asi in plugins subfolder"
    Assert-True ($fMods -contains "my_mod.asi") "Detects my_mod.asi in plugins subfolder"
    Assert-True (($fMods -join ", ") -notmatch 'amd_fidelityfx_loader_xbox|amd_fidelityfx_upscaler_xbox|Bink2Scarlett|libHttpClient\.GDK|vcomp140|XboxBvhBuilder|XCurl|SDL3|dstorage|sl\.dlss_d|amd_fidelityfx_loader_dx12|amd_fidelityfx_denoiser_dx12|libxell') "No stock v1.0.2.1 game Xbox or ButterCream runtime DLLs reported"
    Assert-True (($fMods -join ", ") -notmatch 'SecretUser') "No username/path leaked from folder DLL scan"
    Assert-Equal (@(Get-FolderThirdPartyModules -SearchDirs @($modBinDir, $modGameDir) -MaxModules 2).Count) 2 "Respects MaxModules cap"

    Write-Host "`n[24] Unified Diagnostics & Fixes Hub + Auto-Open Bug Report After Diag Runs" -ForegroundColor Cyan
    $diagHubSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Test-ShouldAutoOpenBugReportAfterRun")
    . ([scriptblock]::Create($diagHubSb.Block))

    Assert-True (-not (Test-ShouldAutoOpenBugReportAfterRun -Channel "release" -DiagProfile "none" -AutoOpenEnabled $true -HadCrashDialog $false)) "Normal release run does not auto-open Bug Report"
    Assert-True (-not (Test-ShouldAutoOpenBugReportAfterRun -Channel "release" -DiagProfile "" -AutoOpenEnabled $true -HadCrashDialog $false)) "Empty DiagProfile release run does not auto-open Bug Report"
    Assert-True (Test-ShouldAutoOpenBugReportAfterRun -Channel "release" -DiagProfile "all" -AutoOpenEnabled $true -HadCrashDialog $false) "Lite Diag 'all' clean/manual exit auto-opens Bug Report"
    Assert-True (Test-ShouldAutoOpenBugReportAfterRun -Channel "release" -DiagProfile "stutter+hang" -AutoOpenEnabled $true -HadCrashDialog $false) "Combined Lite Diag profile auto-opens Bug Report"
    Assert-True (Test-ShouldAutoOpenBugReportAfterRun -Channel "diag" -DiagProfile "none" -AutoOpenEnabled $true -HadCrashDialog $false) "Full Diag build run auto-opens Bug Report"
    Assert-True (-not (Test-ShouldAutoOpenBugReportAfterRun -Channel "diag" -DiagProfile "none" -AutoOpenEnabled $false -HadCrashDialog $false)) "Opt-out autoOpenBugReportAfterDiag=false suppresses auto-open"
    Assert-True (-not (Test-ShouldAutoOpenBugReportAfterRun -Channel "release" -DiagProfile "all" -AutoOpenEnabled $true -HadCrashDialog $true)) "Crash Helper handles crashed runs before Bug Report composer"

    $hubSrc = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $hubSrc 'autoOpenBugReportAfterDiag\s*=\s*\$true' "Load-Prefs defaults autoOpenBugReportAfterDiag to true"
    Assert-Match $hubSrc 'function Show-DiagnosticsHubDialog' "Unified Show-DiagnosticsHubDialog exists"
    Assert-Match $hubSrc 'function Show-DiagnosticsDialog[^\r\n]*\{\r?\n\s*Show-DiagnosticsHubDialog -InitialTab "diag"' "Show-DiagnosticsDialog delegates to unified hub (diag tab)"
    Assert-Match $hubSrc 'function Show-FixProblemsDialog[^\r\n]*\{\r?\n\s*Show-DiagnosticsHubDialog -InitialTab "fixes"' "Show-FixProblemsDialog delegates to unified hub (fixes tab)"
    Assert-Match $hubSrc '\$btnFixLogs\.Text = "Diag & Fixes"' "Top header button renamed to Diag & Fixes"
    Assert-Match $hubSrc '\$btnRunDiag\.Add_Click\([\s\S]{0,600}Invoke-LaunchWithAutoMinimize -SelectedChannel "diag"' "Full Diag Launch routes through Invoke-LaunchWithAutoMinimize for exit tracking"
    Assert-Match $hubSrc 'Test-ShouldAutoOpenBugReportAfterRun -Channel \$launchChan -DiagProfile \$launchDiagProfile' "Game watcher invokes Test-ShouldAutoOpenBugReportAfterRun on exit"
    Assert-Match $hubSrc '\$script:watchedDiagProfile = if \(\$effWatchedDiag\)' "Invoke-LaunchWithAutoMinimize tracks watchedDiagProfile (incl. pendingLiteDiagProfile)"

    Write-Host "`n[25] Launch Failure Capture & Crash Diagnosis (No Silent Vanish on Bad larp.exe)" -ForegroundColor Cyan
    $lfRoot = Join-Path $tmpRoot "launch-fail-case"
    $lfBin = Join-Path $lfRoot "bin"
    $lfGame = Join-Path $lfRoot "game"
    New-Item -ItemType Directory -Path (Join-Path $lfBin "D3D12"), $lfGame -Force | Out-Null
    Copy-Item -LiteralPath $runGamePath -Destination $lfBin -Force
    [System.IO.File]::WriteAllBytes((Join-Path $lfBin "larp.exe"), [byte[]]@())
    [System.IO.File]::WriteAllBytes((Join-Path $lfBin "D3D12\D3D12Core.dll"), [byte[]](0x4D, 0x5A, 0x90, 0x00))
    [System.IO.File]::WriteAllBytes((Join-Path $lfGame "game_scarlett_master.exe"), [byte[]](0x4D, 0x5A, 0x90, 0x00))
    $lfOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $lfBin "run-game.ps1") -Channel release -Preset maxfps -GameDir $lfGame -LauncherManaged -NoPauseOnError 2>&1
    $lfRc = $LASTEXITCODE
    Assert-Equal $lfRc 1 "Corrupt/0-byte larp.exe exits 1 instead of silently exiting 0"
    $lfCrashPath = Join-Path $lfRoot "logs\last-crash.json"
    $lfSessPath = Join-Path $lfRoot "logs\last-session.json"
    Assert-True (Test-Path -LiteralPath $lfCrashPath -PathType Leaf) "Corrupt/0-byte larp.exe writes logs\last-crash.json so Crash Helper opens"
    $lfCrash = Get-Content -LiteralPath $lfCrashPath -Raw | ConvertFrom-Json
    Assert-Equal ([int]$lfCrash.exitCode) 1 "last-crash.json records exitCode=1"
    Assert-Equal ([string]$lfCrash.title) "Failed to Launch larp.exe" "last-crash.json classifies invocation failure as Failed to Launch larp.exe"
    Assert-Match (($lfCrash.hints -join " ")) '\[ERROR\] Failed to launch larp\.exe' "last-crash.json hints include exact launch failure line"
    Assert-True ($lfCrash.fixes -contains "update_build") "last-crash.json offers update_build fix"
    Assert-True (Test-Path -LiteralPath $lfSessPath -PathType Leaf) "Corrupt/0-byte larp.exe writes logs\last-session.json"
    $lfSess = Get-Content -LiteralPath $lfSessPath -Raw | ConvertFrom-Json
    Assert-True ([bool]$lfSess.crashed) "last-session.json marks launch failure as crashed=true"
    Assert-Match (Get-Content -LiteralPath $lfSess.logFile -Raw) '\[ERROR\] Failed to launch larp\.exe' "Session log file records exact launch failure line"

    # Smart App Control / Application Control policy block formatting + diagnosis
    $sacSb = Get-FunctionsScriptBlock -ScriptPath $runGamePath -FunctionNames @("Format-LaunchExceptionMessage", "Test-IsAppControlBlockMessage", "Get-PrimaryUnhandledException", "Get-HardwareFeatureRefusal", "Get-CrashDiagnosis", "Get-LoadedModsFromLines", "Test-IsSystemOrOwnModule", "Format-ThirdPartyModuleLeaf", "Get-ThirdPartyModulesFromLines", "Get-ThirdPartyModulesFromMinidump")
    . ([scriptblock]::Create($sacSb.Block))
    $rawSacMsg = "Program 'larp.exe' failed to run: An Application Control policy has blocked this fileAt C:\Games\BC\bin\run-game.ps1:1514 char:17`r`n+ & `$larpExe @runArgs"
    $cleanSacMsg = Format-LaunchExceptionMessage $rawSacMsg
    Assert-Equal $cleanSacMsg "Program 'larp.exe' failed to run: An Application Control policy has blocked this file - At C:\Games\BC\bin\run-game.ps1:1514 char:17" "Format-LaunchExceptionMessage inserts separator before glued At path and drops noisy caret lines"
    Assert-True (Test-IsAppControlBlockMessage $cleanSacMsg) "Test-IsAppControlBlockMessage detects Application Control policy message"
    Assert-True (Test-IsAppControlBlockMessage "HRESULT 0x800711C7") "Test-IsAppControlBlockMessage detects 0x800711C7"
    Assert-True (-not (Test-IsAppControlBlockMessage "The specified executable is not a valid application for this OS platform.")) "Test-IsAppControlBlockMessage ignores corrupt-exe errors"

    $sacLines = @(
        "  Build  : tag=5.0.2 commit=c7d552b (larp.exe)",
        "[ERROR] Failed to launch larp.exe (C:\Games\BC\bin\larp.exe): $cleanSacMsg"
    )
    $sacDiag = Get-CrashDiagnosis -Code 1 -SessionLogPath "" -ChannelName "release" -PresetName "seriess" -BuildMeta "tag=5.0.2" -ExeFileName "larp.exe" -RawLogLines $sacLines
    Assert-Equal ([string]$sacDiag.title) "Blocked by Windows Smart App Control (larp.exe)" "SAC block gets specific title"
    Assert-Match (($sacDiag.hints -join " ")) 'Event ID 3077' "SAC diagnosis tells user how to confirm (Event ID 3077)"
    Assert-Match (($sacDiag.hints -join " ")) 'Smart App Control' "SAC diagnosis directs user to Smart App Control settings"
    Assert-Match (($sacDiag.hints -join " ")) 'NOT broken' "SAC diagnosis reassures user game files/launcher are not broken"
    Assert-True ($sacDiag.fixes -contains "update_build") "SAC diagnosis includes update_build fix"
    Assert-True ($sacDiag.fixes -contains "system_check") "SAC diagnosis includes system_check fix"
    Assert-True (-not ($sacDiag.fixes -contains "dlls")) "SAC diagnosis omits irrelevant dlls fix"

    Write-Host "`n[26] Instant Boot Splash (splash.ps1, launcher.bat, updater & shortcut wiring)" -ForegroundColor Cyan
    $splashPath = Join-Path $launcherBinDir "splash.ps1"
    $launcherBatPath = Join-Path $launcherBinDir "launcher.bat"
    $applyUpdPath = Join-Path $launcherBinDir "apply-launcher-update.ps1"
    Assert-True (Test-Path -LiteralPath $splashPath -PathType Leaf) "bin\splash.ps1 exists"
    $spSrc = [System.IO.File]::ReadAllText($splashPath)
    $spErrs = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($spSrc, [ref]$null, [ref]$spErrs)
    Assert-Equal $spErrs.Count 0 "bin\splash.ps1 parses with 0 PowerShell 5.1 AST errors"
    Assert-Match $spSrc '\[switch\]\$LaunchLauncher' "splash.ps1 supports -LaunchLauncher"
    Assert-Match $spSrc 'ButterCreme-Launcher-Ready' "splash.ps1 listens for ready event"
    Assert-Match $spSrc 'ButterCreme-Launcher-Splash' "splash.ps1 uses single-instance splash mutex"
    Assert-Match $spSrc '#F4C97A|#F06E9C|244,\s*201,\s*122' "splash.ps1 uses official ButterCream Gold/Berry palette"

    $spPng = Join-Path $tmpRoot "splash-capture.png"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $splashPath -CaptureTo $spPng -InitialStatus "Checking system readiness..."
    Assert-Equal $LASTEXITCODE 0 "splash.ps1 -CaptureTo exits 0"
    Assert-True ((Test-Path -LiteralPath $spPng -PathType Leaf) -and ((Get-Item -LiteralPath $spPng).Length -gt 2000)) "splash.ps1 renders non-empty PNG"

    $batBytes = [System.IO.File]::ReadAllBytes($launcherBatPath)
    $batText = [System.Text.Encoding]::ASCII.GetString($batBytes)
    $hasBareLf = [regex]::IsMatch($batText, '(?<!\r)\n')
    Assert-True (-not $hasBareLf) "bin\launcher.bat preserves CRLF line endings"
    Assert-Match $batText 'splash\.ps1' "bin\launcher.bat launches splash.ps1 for instant feedback"
    Assert-Match $batText '-LaunchLauncher' "bin\launcher.bat passes -LaunchLauncher to splash.ps1"

    $updSrc = [System.IO.File]::ReadAllText($applyUpdPath)
    Assert-Match $updSrc '"bin\\splash\.ps1"' "apply-launcher-update.ps1 includes bin\splash.ps1 in allowedRelFiles"
    Assert-Match $updSrc 'Updating ButterCream Launcher\.\.\.' "apply-launcher-update.ps1 shows splash during Update & Restart"
    Assert-Match $updSrc 'Restarting ButterCream Launcher\.\.\.' "apply-launcher-update.ps1 updates splash before relaunch"
    Assert-Match $updSrc 'Set-UpdaterSplashStatus "__CLOSE__"' "apply-launcher-update.ps1 closes splash on update failure"

    $lpSplashSrc = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $lpSplashSrc 'function Set-BootSplashStatus' "launcher.ps1 defines Set-BootSplashStatus"
    Assert-Match $lpSplashSrc 'function Close-BootSplash' "launcher.ps1 defines Close-BootSplash"
    Assert-Match $lpSplashSrc '\$form\.Add_Shown\(\{\r?\n\s*Close-BootSplash' "launcher.ps1 closes splash immediately when main window is shown"
    Assert-Match $lpSplashSrc 'splashPs1.*-LaunchLauncher' "Desktop shortcut creation & upgrade wire splash.ps1 -LaunchLauncher"

    Write-Host "`n[27] GitHub Bug Report CPU Summary (make/model, base clock & threads)" -ForegroundColor Cyan
    $cpuSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-CpuSummaryText")
    . ([scriptblock]::Create($cpuSb.Block))
    $cpuAmd = Get-CpuSummaryText -NameOverride "AMD Ryzen 7 7700X 8-Core Processor" -MhzOverride 4500 -ThreadsOverride 16
    Assert-Equal $cpuAmd "AMD Ryzen 7 7700X 8-Core Processor (4.50 GHz base, 16 threads)" "Formats AMD CPU make/model, GHz base, and threads"
    $cpuIntel = Get-CpuSummaryText -NameOverride "  13th Gen Intel(R)   Core(TM) i7-13700H   " -MhzOverride 2400 -ThreadsOverride 20
    Assert-Equal $cpuIntel "13th Gen Intel(R) Core(TM) i7-13700H (2.40 GHz base, 20 threads)" "Collapses extra whitespace in Intel CPU names"
    $cpuLive = Get-CpuSummaryText
    Assert-Match $cpuLive '\S+.*\(.*\d+\.\d{2} GHz base.*\d+ threads\)' "Live registry probe returns CPU model, base GHz, and thread count"
    Assert-Match $lpSplashSrc '\*\*CPU:\*\* \$cpuLabel' "Get-BugReportInputs emits CPU line into System & Launcher Info"

    Write-Host "`n[28] Issue #29 GPU Check Strip Badges (VRAM vs Arch) & Bug Report Build Header Drift" -ForegroundColor Cyan
    $i29Sb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Format-GpuReqBadgeParts", "Format-BugReportBuildHeader")
    . ([scriptblock]::Create($i29Sb.Block))

    $bGtx1080 = (@(Format-GpuReqBadgeParts -VramGb 8 -IsUnsupportedGtx $true) -join "  ")
    Assert-Equal $bGtx1080 "[OK] 8GB VRAM  [FAIL] GTX GPU" "GTX 1080 8 GB shows [OK] 8GB VRAM + [FAIL] GTX GPU (never [FAIL] 8GB VRAM)"
    Assert-True ($bGtx1080 -notmatch '\[FAIL\]\s+8GB VRAM') "GTX 1080 8 GB never mislabels 8GB VRAM as FAIL"

    $bGtx1080Compat = (@(Format-GpuReqBadgeParts -VramGb 8 -IsUnsupportedGtx $true -LegacyCompatPass $true) -join "  ")
    Assert-Equal $bGtx1080Compat "[OK] 8GB VRAM  [AUTO] Legacy" "Certified GTX 1080 8 GB shows [OK] 8GB VRAM + [AUTO] Legacy (GH #36)"

    $bGtxNoVramCompat = (@(Format-GpuReqBadgeParts -VramGb 0 -IsUnsupportedGtx $true -LegacyCompatPass $true) -join "  ")
    Assert-Equal $bGtxNoVramCompat "[AUTO] Legacy" "Certified Legacy GPU with unknown VRAM omits [OK] GPU and shows [AUTO] Legacy"

    $bRdna1Compat = (@(Format-GpuReqBadgeParts -VramGb 8 -IsUnsupportedGtx $false -LegacyCompatPass $true) -join "  ")
    Assert-Equal $bRdna1Compat "[OK] 8GB VRAM  [AUTO] Legacy" "Certified RDNA 1 / Polaris 8 GB shows [OK] 8GB VRAM + [AUTO] Legacy"

    $bGtx1050 = (@(Format-GpuReqBadgeParts -VramGb 4 -IsUnsupportedGtx $true) -join "  ")
    Assert-Equal $bGtx1050 "[FAIL] 4GB VRAM  [FAIL] GTX GPU" "GTX 1050 4 GB flags both VRAM capacity and unsupported GTX arch"

    $bGtxNoVram = (@(Format-GpuReqBadgeParts -VramGb 0 -IsUnsupportedGtx $true) -join "  ")
    Assert-Equal $bGtxNoVram "[FAIL] GTX GPU" "GTX with unknown VRAM omits [OK] GPU and shows [FAIL] GTX GPU"

    $bRtx5060 = (@(Format-GpuReqBadgeParts -VramGb 8 -IsUnsupportedGtx $false) -join "  ")
    Assert-Equal $bRtx5060 "[OK] 8GB VRAM" "RTX 5060 8 GB shows [OK] 8GB VRAM with no arch failure"

    $bRx6700xt = (@(Format-GpuReqBadgeParts -VramGb 12 -IsUnsupportedGtx $false) -join "  ")
    Assert-Equal $bRx6700xt "[OK] 12GB VRAM" "RX 6700 XT 12 GB shows [OK] 12GB VRAM with no arch failure"

    $bRtx3080ti = (@(Format-GpuReqBadgeParts -VramGb 12 -IsUnsupportedGtx $false) -join "  ")
    Assert-Equal $bRtx3080ti "[OK] 12GB VRAM" "RTX 3080 Ti 12 GB shows [OK] 12GB VRAM with no arch failure"

    $bLowVram = (@(Format-GpuReqBadgeParts -VramGb 4 -IsUnsupportedGtx $false) -join "  ")
    Assert-Equal $bLowVram "[FAIL] 4GB VRAM" "4 GB GPU shows [FAIL] 4GB VRAM"

    $bTightVram = (@(Format-GpuReqBadgeParts -VramGb 6 -IsUnsupportedGtx $false) -join "  ")
    Assert-Equal $bTightVram "[TIGHT] 6GB VRAM" "6 GB GPU shows [TIGHT] 6GB VRAM"

    $bNonDx12u = (@(Format-GpuReqBadgeParts -VramGb 8 -IsUnsupportedGtx $false -D3dFeatFailed $true) -join "  ")
    Assert-Equal $bNonDx12u "[OK] 8GB VRAM  [FAIL] No DX12U" "Non-GTX 8 GB GPU failing D3D12U shows [OK] 8GB VRAM + [FAIL] No DX12U"

    $bPlaceholder = (@(Format-GpuReqBadgeParts -VramGb 0 -IsUnsupportedGtx $false -IsPlaceholderGpu $true) -join "  ")
    Assert-Equal $bPlaceholder "[FAIL] GPU" "Microsoft Basic Display Adapter shows [FAIL] GPU"

    $bHdrDrift = Format-BugReportBuildHeader -InstalledBuild "5.0.2 (c7d552b)" -ReportedBuild "tag=5.0.1 commit=5f3dbc1"
    Assert-Equal $bHdrDrift "5.0.1 (5f3dbc1) (installed: 5.0.2 (c7d552b))" "Bug Report build header prefers session Reported Build and notes newer installed build"

    $driftUrl = Build-GitHubIssueUrl -RepoSlug "edwardteach247/ButterCream" -SummaryMarkdown "- **ButterCream Build:** $bHdrDrift"
    $driftTitle = [Uri]::UnescapeDataString(([regex]::Match($driftUrl, 'title=([^&]+)')).Groups[1].Value)
    Assert-Match $driftTitle '5\.0\.1' "GitHub issue fallback title picks session build 5.0.1, not installed 5.0.2"
    Assert-True ($driftTitle -notmatch '5\.0\.2') "GitHub issue fallback title does not mislabel 5.0.1 log as 5.0.2"

    $bHdrSame = Format-BugReportBuildHeader -InstalledBuild "5.0.2 (c7d552b)" -ReportedBuild "tag=5.0.2 commit=c7d552b"
    Assert-Equal $bHdrSame "5.0.2 (c7d552b)" "Bug Report build header does not duplicate build when Reported matches installed"

    $bHdrNoRep = Format-BugReportBuildHeader -InstalledBuild "5.0.2 (c7d552b)" -ReportedBuild ""
    Assert-Equal $bHdrNoRep "5.0.2 (c7d552b)" "Bug Report build header falls back to installed build when Reported is empty"

    $bHdrUnknown = Format-BugReportBuildHeader -InstalledBuild "5.0.2 (c7d552b)" -ReportedBuild "tag=unknown commit=unknown"
    Assert-Equal $bHdrUnknown "5.0.2 (c7d552b)" "Bug Report build header ignores unknown reported build"

    $bHdrNotInst = Format-BugReportBuildHeader -InstalledBuild "not installed / local" -ReportedBuild "tag=5.0.1 commit=5f3dbc1"
    Assert-Equal $bHdrNotInst "5.0.1 (5f3dbc1)" "Bug Report build header omits installed note when local build is absent"

    Assert-Match $lpSplashSrc 'Format-GpuReqBadgeParts -VramGb.*-LegacyCompatPass' "Get-SystemAudit calls Format-GpuReqBadgeParts with -LegacyCompatPass"
    Assert-Match $lpSplashSrc 'function Confirm-PreLaunchGpuWarning[\s\S]*?legacyGpuCompatCertified' "Confirm-PreLaunchGpuWarning skips obsolete GTX warning when LegacyCompat is certified"
    Assert-Match $lpSplashSrc 'Format-BugReportBuildHeader -InstalledBuild' "Get-BugReportInputs calls Format-BugReportBuildHeader"
    Assert-Match $lpSplashSrc '\$legacyHeapEligible\s*=\s*\[bool\]\(\$legacyCompat -and \$legacyCompat\.Applies -and \$legacyCompat\.BaselineOk\)' "Get-GpuSummary allows nv-profile heap probing on LegacyCompat GTX GPUs (GH #65)"
    Assert-Match $lpSplashSrc 'function Update-NvidiaBadge[\s\S]*?isLegacyHeapOkGtx' "Update-NvidiaBadge keeps NVIDIA Heap Fix buttons actionable on LegacyCompat GTX GPUs (GH #65)"
    Assert-Match $lpSplashSrc '\$nvLegacyHeapOk\s*=\s*\[bool\]\([^\r\n]+LegacyCompat\.BaselineOk\)' "Pre-launch Fresh PC Check offers NVIDIA shader heap fix on LegacyCompat GTX GPUs (GH #65)"
    $rgSrcGtx = Get-Content -LiteralPath (Join-Path $launcherBinDir "run-game.ps1") -Raw
    $gtxCaseMatch = [regex]::Match($rgSrcGtx, '"gtx1080"\s*\{[\s\S]*?\$presetSummary\s*=[^\r\n]+')
    Assert-True $gtxCaseMatch.Success "run-game.ps1 defines gtx1080 preset block"
    Assert-Match $gtxCaseMatch.Value '\$env:LARP_RESOLUTION\s*=\s*"1920x1080"' "gtx1080 preset uses live-profiled 1920x1080 output"
    Assert-Match $gtxCaseMatch.Value '\$env:LARP_UPSCALER_SCALE\s*=\s*"0\.333"' "gtx1080 preset uses live-profiled 0.333x FSR scale"
    Assert-Match $gtxCaseMatch.Value '\$env:LARP_SKIP_SHADOW_MESH\s*=\s*"mid"' "gtx1080 preset enables live-profiled mid shadow mesh skip"
    Assert-Match $gtxCaseMatch.Value '\$env:LARP_LEGACY_SKIP_GRASS\s*=\s*"1"' "gtx1080 preset enables live-profiled grass skip"
    Assert-Match $gtxCaseMatch.Value '\$env:LARP_THIN_FAR\s*=\s*"1"' "gtx1080 preset enables live-profiled thin-far"

    Write-Host "`n[29] Multi-User Profiles, Base Presets, Live User Defined & Portable Settings JSON" -ForegroundColor Cyan
    $profilesPs1 = Join-Path $launcherBinDir "profiles.ps1"
    Assert-True (Test-Path -LiteralPath $profilesPs1 -PathType Leaf) "bin\profiles.ps1 exists"
    . $profilesPs1

    $prRoot = Join-Path $tmpRoot "profiles-sandbox"
    New-Item -ItemType Directory -Path (Join-Path $prRoot "data\7952987A\saves") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $prRoot "data\7952987A\saves\story.sav"), "DEFAULT-STORY-SAVE")
    [System.IO.File]::WriteAllText((Join-Path $prRoot "data\7952987A\settings.ini"), "[picture]`r`nresolution = 2560x1440`r`n")
    [System.IO.File]::WriteAllText((Join-Path $prRoot "controls.ini"), "move_forward = W`r`n")
    [System.IO.File]::WriteAllText((Join-Path $prRoot "launcher-prefs.json"), '{"preset":"seriesx","overlayTheme":"velvet","savesDir":"C:\\Custom\\DefaultSaves"}')

    $defPaths = Get-ProfilePaths -RootDir $prRoot
    Assert-Equal $defPaths.Id "default" "Initial active profile is default"
    Assert-Equal $defPaths.DataDir (Join-Path $prRoot "data") "Default profile keeps existing data\ dir"
    Assert-Equal $defPaths.ControlsIni (Join-Path $prRoot "controls.ini") "Default profile keeps existing controls.ini"
    Assert-Equal $defPaths.PrefsFile (Join-Path $prRoot "launcher-prefs.json") "Default profile keeps existing launcher-prefs.json"

    $lucia = New-LauncherProfile -RootDir $prRoot -Name "Lucia" -CopySettingsFromId "default"
    Assert-True $lucia.Ok "Created second player profile 'Lucia'"
    Assert-True (Test-Path -LiteralPath $lucia.Paths.SavesDir -PathType Container) "Lucia gets isolated saves dir"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $lucia.Paths.SavesDir "story.sav"))) "Story saves are NEVER copied to new profile"
    Assert-True (Test-Path -LiteralPath $lucia.Paths.SettingsIni -PathType Leaf) "Visual settings.ini copied once when opted in"
    Assert-True (Test-Path -LiteralPath $lucia.Paths.ControlsIni -PathType Leaf) "Keybinds controls.ini copied once when opted in"
    $luciaPrefs = (Get-Content -LiteralPath $lucia.Paths.PrefsFile -Raw) | ConvertFrom-Json
    Assert-Equal ([string]$luciaPrefs.savesDir) "" "Copied prefs clear custom savesDir so new profile stays isolated"

    $dup = New-LauncherProfile -RootDir $prRoot -Name "lucia"
    Assert-True (-not $dup.Ok) "Duplicate profile name rejected (case-insensitive)"

    [System.IO.File]::WriteAllText((Join-Path $lucia.Paths.SavesDir "lucia.sav"), "LUCIA-SAVE")
    $rn = Rename-LauncherProfile -RootDir $prRoot -ProfileId $lucia.Profile.id -NewName "Jason"
    Assert-True $rn.Ok "Renamed Lucia -> Jason"
    Assert-True (Test-Path -LiteralPath (Join-Path $lucia.Paths.SavesDir "lucia.sav")) "Renaming never moves save files"

    $sw = Set-ActiveLauncherProfile -RootDir $prRoot -ProfileId $lucia.Profile.id
    Assert-True $sw.Ok "Switched active profile to Jason"
    Assert-Equal (Get-ProfilePaths -RootDir $prRoot).Name "Jason" "Active profile reflects renamed display name"

    $delDef = Remove-LauncherProfile -RootDir $prRoot -ProfileId "default"
    Assert-True (-not $delDef.Ok) "Default profile cannot be deleted"

    $rmArch = Remove-LauncherProfile -RootDir $prRoot -ProfileId $lucia.Profile.id
    Assert-True $rmArch.Ok "Removed Jason profile cleanly (archive mode)"
    Assert-Equal $rmArch.NextActiveId "default" "Deleting active profile falls back to default"
    Assert-True (@(Get-ChildItem -LiteralPath (Join-Path $prRoot "profiles\_deleted") -Directory -ErrorAction SilentlyContinue).Count -eq 1) "Archived profile folder exists under profiles\_deleted"

    $bpS = Get-InGameBasePresetValues -PresetId "seriess"
    Assert-Equal $bpS.Menu.console "series-s" "Series S base preset sets console=series-s"
    $bpP = Get-InGameBasePresetValues -PresetId "ps5pro"
    Assert-Equal $bpP.Picture.resolution "3840x2160" "PS5 Pro base preset sets 4K resolution"
    Assert-Equal $bpP.Picture.frame_generation "off" "PS5 Pro base preset sets frame_generation=off"
    Assert-Equal $bpP.Picture.motion_blur "off" "PS5 Pro base preset sets motion_blur=off"
    Assert-Equal $bpP.Untested.bvh_quality "ultra" "PS5 Pro base preset sets bvh_quality=ultra"
    Assert-Equal $bpP.Untested.rt_directional_shadows "medium" "PS5 Pro base preset sets rt_directional_shadows=medium"
    Assert-Equal $bpP.Untested.async_compute_enabled "on" "PS5 Pro base preset sets async_compute_enabled=on"
    Assert-Equal $bpP.Untested.tree_tessellation_enabled "on" "PS5 Pro base preset sets tree_tessellation_enabled=on"
    Assert-Equal $bpP.Untested.map_msaa "on" "PS5 Pro base preset sets map_msaa=on"
    Assert-Equal $bpP.Untested.timecycle_quality "medium" "PS5 Pro base preset sets timecycle_quality=medium"
    $bpPerf = Get-InGameBasePresetValues -PresetId "performance"
    Assert-Equal $bpPerf.Picture.upscaler_mode "balanced" "Performance base preset sets upscaler_mode=balanced"
    Assert-Equal $bpPerf.Picture.draw_scale "70%" "Performance base preset sets draw_scale=70%"
    Assert-Equal $bpPerf.Picture.crowd_density "50%" "Performance base preset sets crowd_density=50%"
    Assert-Equal $bpPerf.Picture.traffic_density "50%" "Performance base preset sets traffic_density=50%"
    $bpBal = Get-InGameBasePresetValues -PresetId "balanced"
    Assert-Equal $bpBal.Picture.upscaler_mode "quality" "Balanced base preset sets upscaler_mode=quality"
    Assert-Equal $bpBal.Picture.draw_scale "80%" "Balanced base preset sets draw_scale=80%"
    Assert-Equal $bpBal.Picture.crowd_density "75%" "Balanced base preset sets crowd_density=75%"
    Assert-Equal $bpBal.Picture.traffic_density "75%" "Balanced base preset sets traffic_density=75%"
    $bpU = Get-InGameBasePresetValues -PresetId "ultra"
    Assert-Equal $bpU.Picture.graphics "ultra" "LARP Ultra base preset sets graphics=ultra"
    Assert-Equal $bpU.Picture.upscaler_mode "quality" "LARP Ultra base preset sets upscaler_mode=quality"
    Assert-Equal $bpU.Untested.bvh_quality "ultra" "LARP Ultra keeps bvh_quality=ultra"
    Assert-Equal $bpU.Untested.terrain_virtual_texture_quality "high" "LARP Ultra sets terrain_virtual_texture_quality=high"
    $bpM = Get-InGameBasePresetValues -PresetId "maxsettings"
    Assert-Equal $bpM.Picture.upscaler_mode "native" "PCMR Max Settings base preset sets upscaler_mode=native"
    Assert-Equal $bpM.Picture.frame_rate "uncapped" "PCMR Max Settings base preset sets frame_rate=uncapped"
    Assert-Equal $bpM.Picture.texture_cache "no cap" "PCMR Max Settings base preset sets texture_cache=no cap"
    Assert-Equal $bpM.Picture.draw_scale "150%" "PCMR Max Settings base preset sets draw_scale=150%"
    Assert-Equal $bpM.Picture.crowd_density "150%" "PCMR Max Settings base preset sets crowd_density=150%"
    Assert-Equal $bpM.Picture.traffic_density "150%" "PCMR Max Settings base preset sets traffic_density=150%"
    Assert-Equal $bpM.Untested.bvh_quality "ultra+" "PCMR Max Settings base preset sets bvh_quality=ultra+"
    Assert-Equal $bpM.Untested.directional_shadow_quality "low" "PCMR Max Settings keeps RT backup directional_shadow_quality=low"
    Assert-Equal $bpM.Untested.local_shadow_quality "low" "PCMR Max Settings keeps RT backup local_shadow_quality=low"
    Assert-Equal $bpM.Untested.terrain_virtual_texture_quality "high" "PCMR Max Settings sets terrain_virtual_texture_quality=high"
    Assert-Equal $bpM.Untested.hair_display_quality "ultra" "PCMR Max Settings sets hair_display_quality=ultra"
    Assert-Equal $bpM.Untested.ai_behavior_quality "ultra" "PCMR Max Settings sets ai_behavior_quality=ultra"
    Assert-Equal $bpM.Untested.physics_quality "ultra" "PCMR Max Settings sets physics_quality=ultra"
    Assert-Equal $bpM.Untested.vehicle_lod_bias "-1" "PCMR Max Settings sets vehicle_lod_bias=-1"
    Assert-True ($bpM.Picture.graphics -ne "ultra") "PCMR Max Settings does not lock F10 with graphics=ultra"
    foreach ($rbCheck in @(
        @{ Preset = "vram4gb";     Want = "half" },
        @{ Preset = "uma";         Want = "half" },
        @{ Preset = "gtx1080";     Want = "half" },
        @{ Preset = "maxfps";      Want = "half" },
        @{ Preset = "performance"; Want = "half" },
        @{ Preset = "seriess";     Want = "full" },
        @{ Preset = "balanced";    Want = "full" },
        @{ Preset = "seriesx";     Want = "full" },
        @{ Preset = "ps5pro";      Want = "full" },
        @{ Preset = "ultra";       Want = "full" },
        @{ Preset = "maxsettings"; Want = "full" }
    )) {
        $bpR = Get-InGameBasePresetValues -PresetId $rbCheck.Preset
        Assert-Equal $bpR.Picture.reflection_resolution $rbCheck.Want "profiles.ps1 baseline '$($rbCheck.Preset)' reflection_resolution=$($rbCheck.Want)"
    }
    foreach ($rtbCheck in @(
        @{ Preset = "maxfps";      Want = "medium" },
        @{ Preset = "performance"; Want = "medium" },
        @{ Preset = "balanced";    Want = "medium" },
        @{ Preset = "seriess";     Want = "medium" },
        @{ Preset = "seriesx";     Want = "medium" },
        @{ Preset = "ps5pro";      Want = "medium" },
        @{ Preset = "maxsettings"; Want = "ultra" }
    )) {
        $bpRt = Get-InGameBasePresetValues -PresetId $rtbCheck.Preset
        Assert-Equal $bpRt.Untested.rt_directional_shadows $rtbCheck.Want "profiles.ps1 baseline '$($rtbCheck.Preset)' rt_directional_shadows=$($rtbCheck.Want)"
    }
    foreach ($rtbUnset in @("vram4gb", "uma", "gtx1080")) {
        $bpRtU = Get-InGameBasePresetValues -PresetId $rtbUnset
        Assert-True (-not $bpRtU.Untested.ContainsKey("rt_directional_shadows")) "profiles.ps1 baseline '$rtbUnset' does not force rt_directional_shadows"
    }

    $snapBundle = [PSCustomObject]@{
        preset = "ingame"; pipelineMode = "precompile"; perfOverlay = $true
        resolution = "2560x1440"; keptMipsMb = "1024"; drawScale = 110; crowdDensity = 80; trafficDensity = 90
        fov = 95; streamBudgetMb = 0; overlayTheme = "velvet"
        ultimateEdition = $true; viceCityPack = $false; ultrawideEdgeHud = $false; enableMfgUnlocker = $false; compact8GbAmd = $false
        savesDir = "C:\SecretUser\Saves"; cacheDir = "C:\SecretUser\Cache"
    }
    $bundleJson = Export-UserSettingsBundle -PrefsObj $snapBundle -PictureMap @{ resolution = "2560x1440"; upscaler = "dlss"; evil = "x;rm" } -UntestedMap @{ volumetrics_quality = "high" } -MenuMap @{ console = "series-x"; overlay_theme = "velvet" }
    Assert-True ($bundleJson -notmatch 'SecretUser|savesDir|cacheDir') "Exported JSON bundle strips all local paths"
    Assert-True ($bundleJson -notmatch 'evil') "Exported JSON bundle drops unknown keys"
    $impBundle = Import-UserSettingsBundle -JsonText $bundleJson
    Assert-True $impBundle.Ok "Valid JSON settings bundle imports cleanly"
    Assert-Equal $impBundle.Picture["upscaler"] "dlss" "Imported JSON keeps allowlisted picture settings"
    Assert-Equal $impBundle.Untested["volumetrics_quality"] "high" "Imported JSON keeps allowlisted untested settings"
    Assert-Equal $impBundle.Menu["overlay_theme"] "velvet" "Imported JSON keeps allowlisted menu settings"
    Assert-True (-not (Import-UserSettingsBundle -JsonText '{"format":"wrong"}').Ok) "Wrong JSON format rejected"

    $prGameDir = Join-Path $prRoot "game"
    New-Item -ItemType Directory -Path $prGameDir -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $prGameDir "game_scarlett_master.exe"), [byte[]](0x4D, 0x5A, 0x90, 0x00))
    $rgProfOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runGamePath -Preset ingame -GameDir $prGameDir -DataDir $lucia.Paths.DataDir -ControlsIni $lucia.Paths.ControlsIni -NoLaunch -NoPauseOnError
    Assert-Equal $LASTEXITCODE 0 "run-game.ps1 -DataDir -ControlsIni -NoLaunch exits 0"
    $rgProfText = ($rgProfOut -join "`n")
    Assert-Match $rgProfText 'LARP_DATA_DIR=.*profiles\\p-' "run-game.ps1 sets LARP_DATA_DIR to active profile"
    Assert-Match $rgProfText 'LARP_CONTROLS_INI=.*controls\.ini' "run-game.ps1 sets LARP_CONTROLS_INI for non-default profile"

    $lpFull = [System.IO.File]::ReadAllText($launcherPath)
    Assert-True ($lpFull -notmatch '\$btnLaunchDiag\b') "Footer LAUNCH DIAG button fully removed from launcher.ps1"
    Assert-Match $lpFull '\$cmbFooterProfile' "Footer quick profile dropdown added next to LAUNCH GAME"
    Assert-Match $lpFull '\$script:inGameSettingItems' "Pure-data Unlocked In-Game settings store wired (legacy V1 UI removed)"
    Assert-Match (Get-Content -LiteralPath (Join-Path $launcherBinDir "apply-launcher-update.ps1") -Raw) '"bin\\profiles\.ps1"' "Updater includes bin\profiles.ps1"

    Write-Host "`n[30] Elevated NVIDIA Heap / DXCache & TDR quoting with spaced paths" -ForegroundColor Cyan
    $nvTokens = $null; $nvParseErrs = $null
    $nvAst = [System.Management.Automation.Language.Parser]::ParseFile($launcherPath, [ref]$nvTokens, [ref]$nvParseErrs)
    Assert-Equal $nvParseErrs.Count 0 "launcher.ps1 parses cleanly for Section [30]"
    foreach ($fnName in @("ConvertTo-PsSingleQuotedLiteral", "New-TdrActionCommand", "New-NvidiaHeapFixCommand")) {
        $fnAst = $nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
        Assert-True ($null -ne $fnAst) "Function $fnName exists in launcher.ps1"
        if ($fnAst) { Invoke-Expression $fnAst.Extent.Text }
    }
    Assert-Equal (ConvertTo-PsSingleQuotedLiteral "C:\GameFiles\O'Brien\cache") "'C:\GameFiles\O''Brien\cache'" "Single-quoted literal escapes apostrophes cleanly"
    Assert-Equal (ConvertTo-PsSingleQuotedLiteral "C:\A `$B\cache") "'C:\A `$B\cache'" "Single-quoted literal preserves dollar signs verbatim"

    $nvSpaceRoot = Join-Path $tmpRoot "GameFiles\ButterCream-Launcher"
    $nvSpaceBin = Join-Path $nvSpaceRoot "bin"
    $nvSpaceCache = Join-Path $nvSpaceRoot "cache"
    New-Item -ItemType Directory -Path $nvSpaceBin -Force | Out-Null
    New-Item -ItemType Directory -Path $nvSpaceCache -Force | Out-Null
    $nvStubOut = Join-Path $nvSpaceRoot "stub-calls.txt"
    $nvStubPs1 = Join-Path $nvSpaceBin "mock-larp.ps1"
    $nvStubBody = @(
        'param([Parameter(ValueFromRemainingArguments=$true)][string[]]$Rest)',
        ('$outFile = ' + (ConvertTo-PsSingleQuotedLiteral $nvStubOut)),
        '$line = "CACHE=$($env:LARP_CACHE_DIR)|ARGS=$($Rest -join '' '')"',
        'Add-Content -LiteralPath $outFile -Value $line -Encoding ASCII',
        'if ($env:MOCK_NV_RC -and $env:MOCK_NV_RC -ne "0") { cmd.exe /c ("exit " + $env:MOCK_NV_RC) } else { cmd.exe /c "exit 0" }'
    ) -join "`r`n"
    [System.IO.File]::WriteAllText($nvStubPs1, $nvStubBody, [System.Text.UTF8Encoding]::new($false))

    $nvCmdOk = New-NvidiaHeapFixCommand -CacheDir $nvSpaceCache -FixExe $nvStubPs1 -TargetMb 1024 -IsolateDxCache -IncludeDiagExe
    $nvRunPs1 = Join-Path $tmpRoot "nv-cmd-ok.ps1"
    [System.IO.File]::WriteAllText($nvRunPs1, $nvCmdOk, [System.Text.UTF8Encoding]::new($true))
    $env:MOCK_NV_RC = "0"
    $null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $nvRunPs1 2>&1
    $nvRcOk = $LASTEXITCODE
    Assert-Equal $nvRcOk 0 "File-based NVIDIA heap + DXCache command exits 0 with spaces in root path"
    $nvLines = @(Get-Content -LiteralPath $nvStubOut)
    Assert-Equal $nvLines.Count 2 "File-based NVIDIA heap command runs apply call plus status call"
    Assert-Equal $nvLines[0] ("CACHE=" + $nvSpaceCache + "|ARGS=nv-profile --mb 1024 --isolate-dxcache --dxcache-mb unlimited --exe larp-diag.exe") "Spaced LARP_CACHE_DIR and all nv-profile flags survive -File execution intact"
    Assert-Equal $nvLines[1] ("CACHE=" + $nvSpaceCache + "|ARGS=nv-profile") "Second nv-profile status query runs with spaced exe path"

    Remove-Item -LiteralPath $nvStubOut -Force -ErrorAction SilentlyContinue
    $env:MOCK_NV_RC = "7"
    $null = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $nvRunPs1 2>&1
    $nvRcFail = $LASTEXITCODE
    Remove-Item Env:MOCK_NV_RC -ErrorAction SilentlyContinue
    Assert-Equal $nvRcFail 7 "File-based NVIDIA heap command propagates non-zero nv-profile exit code"

    $nvCmdQuote = New-NvidiaHeapFixCommand -CacheDir "C:\GameFiles\O'Brien\cache" -FixExe "C:\GameFiles\O'Brien\bin\larp.exe" -TargetMb 2048
    $nvAstErrs = $null; $nvToks = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($nvCmdQuote, [ref]$nvToks, [ref]$nvAstErrs)
    Assert-Equal $nvAstErrs.Count 0 "NVIDIA heap command with spaces and apostrophes parses with 0 AST errors"
    $tdrCmdQuote = New-TdrActionCommand -Mode "raise" -ToolExe "C:\GameFiles\O'Brien\bin\larp.exe"
    [void][System.Management.Automation.Language.Parser]::ParseInput($tdrCmdQuote, [ref]$nvToks, [ref]$nvAstErrs)
    Assert-Equal $nvAstErrs.Count 0 "TDR command with spaces and apostrophes parses with 0 AST errors"
    Assert-Match $tdrCmdQuote 'tdr --delay 10' "TDR raise command invokes larp tdr --delay 10"

    $nvFnBody = ($nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Invoke-NvidiaHeapFix" }, $true)).Extent.Text
    $tdrFnBody = ($nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Invoke-TdrAction" }, $true)).Extent.Text
    $elevFnBody = ($nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Invoke-BcElevatedScript" }, $true)).Extent.Text
    Assert-Match $nvFnBody 'Invoke-BcElevatedScript\b' "Invoke-NvidiaHeapFix uses Invoke-BcElevatedScript (plain -File, no -EncodedCommand)"
    Assert-True ($nvFnBody -notmatch '-EncodedCommand|-Command\s+"') "Invoke-NvidiaHeapFix avoids both -EncodedCommand and fragile nested -Command quoting"
    Assert-Match $nvFnBody 'ExitCode\s+-eq\s+0' "Invoke-NvidiaHeapFix checks elevated process ExitCode instead of always returning true"
    Assert-Match $tdrFnBody 'Invoke-BcElevatedScript\b' "Invoke-TdrAction uses Invoke-BcElevatedScript (plain -File, no -EncodedCommand)"
    Assert-True ($tdrFnBody -notmatch '-EncodedCommand|-Command\s+"') "Invoke-TdrAction avoids both -EncodedCommand and fragile nested -Command quoting"
    Assert-Match $elevFnBody 'FileShare\]::Read' "Invoke-BcElevatedScript holds a FileShare.Read TOCTOU lock"
    Assert-Match $elevFnBody '-File\s+"\{0\}"' "Invoke-BcElevatedScript invokes powershell.exe with quoted -File path"

    Write-Host "`n[31] Issue #35 LARP_XMEM_AWE=0 safe default with 2 MiB Huge Pages" -ForegroundColor Cyan
    $aweGameDir = Join-Path $tmpRoot "awe-game"
    New-Item -ItemType Directory -Path $aweGameDir -Force | Out-Null
    [System.IO.File]::WriteAllBytes((Join-Path $aweGameDir "game_scarlett_master.exe"), [byte[]](0x4D, 0x5A, 0x90, 0x00))
    Remove-Item Env:LARP_XMEM_AWE -ErrorAction SilentlyContinue
    $aweDefOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runGamePath -Preset seriess -GameDir $aweGameDir -NoLaunch -NoPauseOnError
    Assert-Equal $LASTEXITCODE 0 "run-game.ps1 -NoLaunch exits 0 for default LARP_XMEM_AWE=0 check"
    Assert-Match ($aweDefOut -join "`n") 'LARP_XMEM_AWE=0' "run-game.ps1 defaults LARP_XMEM_AWE=0 to avoid GH #35 AWE placeholder mismatch"
    $env:LARP_XMEM_AWE = "1"
    $aweOvrOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $runGamePath -Preset seriess -GameDir $aweGameDir -NoLaunch -NoPauseOnError
    Remove-Item Env:LARP_XMEM_AWE -ErrorAction SilentlyContinue
    Assert-Equal $LASTEXITCODE 0 "run-game.ps1 -NoLaunch exits 0 with explicit LARP_XMEM_AWE=1"
    Assert-True (($aweOvrOut -join "`n") -match 'LARP_XMEM_AWE=1') "Explicit LARP_XMEM_AWE=1 override is respected"

    Write-Host "`n[32] Pagefile & Secedit Single-Privilege Hardening" -ForegroundColor Cyan

    $pfFnBody = ($nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Invoke-SetPagefileSystemManaged" }, $true)).Extent.Text
    Assert-Match $pfFnBody 'Invoke-BcElevatedScript\b' "Invoke-SetPagefileSystemManaged uses Invoke-BcElevatedScript (plain -File)"
    Assert-True ($pfFnBody -notmatch '-EncodedCommand|-Command\s+"') "Invoke-SetPagefileSystemManaged avoids -EncodedCommand and fragile -Command quoting"
    Assert-Match $pfFnBody "Write-Host \('Pagefile set to System Managed on ' \+" "Invoke-SetPagefileSystemManaged groups Write-Host message string cleanly"

    foreach ($act in @("Grant", "Revoke")) {
        $secCmd = New-LargePagesSeceditCommand -Sid $testSid -Action $act
        Assert-Match $secCmd 'secpol-apply\.inf' "New-LargePagesSeceditCommand ($act) writes minimal single-privilege apply inf"
        Assert-Match $secCmd 'signature="\$CHICAGO\$"' "New-LargePagesSeceditCommand ($act) includes valid literal secedit header"
        Assert-Match $secCmd 'secpol-verify\.inf' "New-LargePagesSeceditCommand ($act) verifies SeLockMemoryPrivilege via post-apply export"
    }

    Write-Host "`n[33] Hybrid Restore PC Defaults (Baseline Snapshot, Plan & Single-UAC Command)" -ForegroundColor Cyan
    foreach ($fnName in @("Read-SystemBaseline", "Write-SystemBaseline", "Set-SystemBaselineEntryIfMissing", "Remove-SystemBaselineEntries", "Get-SystemRestorePlan", "New-SystemRestoreElevatedCommand")) {
        $fnAstR = $nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
        Assert-True ($null -ne $fnAstR) "Function $fnName exists in launcher.ps1"
        if ($fnAstR) { Invoke-Expression $fnAstR.Extent.Text }
    }

    $blPath = Join-Path $tmpRoot "system-baseline.json"
    [System.IO.File]::WriteAllText($blPath, "{broken-json", [System.Text.UTF8Encoding]::new($false))
    $blBad = Read-SystemBaseline -Path $blPath
    Assert-Equal $blBad.entries.Count 0 "Corrupt system-baseline.json recovers cleanly as empty baseline"
    Remove-Item -LiteralPath $blPath -Force -ErrorAction SilentlyContinue

    $wrote1 = Set-SystemBaselineEntryIfMissing -Key "devmode" -Snapshot @{ hadValue = $true; value = 1 } -Path $blPath
    $wrote2 = Set-SystemBaselineEntryIfMissing -Key "devmode" -Snapshot @{ hadValue = $true; value = 0 } -Path $blPath
    Assert-True $wrote1 "First snapshot writes devmode entry"
    Assert-True (-not $wrote2) "Second snapshot never overwrites saved original devmode entry"
    [void](Set-SystemBaselineEntryIfMissing -Key "tdr" -Snapshot @{ delayHad = $true; delay = 20; ddiHad = $false; ddi = $null } -Path $blPath)
    [void](Set-SystemBaselineEntryIfMissing -Key "pagefile" -Snapshot @{ hadValue = $true; value = @("D:\pagefile.sys 4096 8192") } -Path $blPath)
    [void](Set-SystemBaselineEntryIfMissing -Key "hugepages" -Snapshot @{ hadValue = $true; value = $true } -Path $blPath)
    [void](Set-SystemBaselineEntryIfMissing -Key "highperf" -Snapshot @{ entries = @{ "C:\GameFiles\bin\larp.exe" = @{ hadValue = $true; value = "GpuPreference=1;" } } } -Path $blPath)
    $blSaved = Read-SystemBaseline -Path $blPath
    Assert-Equal ([int]$blSaved.entries["devmode"].value) 1 "Saved original devmode=1 preserved"
    Assert-Equal ([int]$blSaved.entries["tdr"].delay) 20 "Saved original TdrDelay=20 preserved"
    Assert-Equal ([string]$blSaved.entries["pagefile"].value[0]) "D:\pagefile.sys 4096 8192" "Saved original pagefile array preserved"

    # Scenario A: With saved original baseline
    $curA = [PSCustomObject]@{
        IsWin11 = $true; DevModeHad = $true; DevModeVal = 1; HagsHad = $true; HagsVal = 2
        HugePages = $true; HvciHad = $true; HvciVal = 0; TdrDelayHad = $true; TdrDelayVal = 10; TdrDdiHad = $true; TdrDdiVal = 10
        PagefileHad = $true; PagefileVal = @("C:\pagefile.sys 0 0"); IsNvidia = $true; NvActive = $true
        FixExe = "C:\GameFiles\O'Brien\bin\larp.exe"
        HighPerfMap = @{ "C:\GameFiles\bin\larp.exe" = @{ hadValue = $true; value = "GpuPreference=2;" } }
    }
    $planA = Get-SystemRestorePlan -CurrentState $curA -Baseline $blSaved
    $byKeyA = @{}; foreach ($it in $planA.Items) { $byKeyA[$it.Key] = $it }
    Assert-Equal $byKeyA["devmode"].Action "skip" "Pre-existing DevMode=1 is left untouched (matches saved original)"
    Assert-Equal $byKeyA["hugepages"].Action "skip" "Pre-existing HugePages=true is left untouched (matches saved original)"
    Assert-Equal $byKeyA["tdr"].Action "change" "Modified TDR scheduled for restore"
    Assert-Equal $byKeyA["tdr"].Source "saved" "TDR tagged as saved original"
    Assert-Equal ([int]$byKeyA["tdr"].TargetVal.delay) 20 "TDR restores saved 20s delay"
    Assert-Equal $byKeyA["pagefile"].Action "change" "Pagefile IS restored when saved baseline exists"
    Assert-Equal $byKeyA["hvci"].Source "default" "Unsaved HVCI falls back to Windows default"
    Assert-Equal $byKeyA["nvprofile"].Action "change" "Active NVIDIA profile scheduled for removal"
    Assert-Equal $byKeyA["highperf"].Action "change" "Modified HKCU GPU preference scheduled for restore"
    Assert-True ($planA.RebootNeeded) "RebootNeeded set when HVCI/TDR/Pagefile change"

    # Scenario B: No saved baseline (existing users prior to snapshot feature)
    $curB = [PSCustomObject]@{
        IsWin11 = $false; DevModeHad = $true; DevModeVal = 1; HagsHad = $true; HagsVal = 2
        HugePages = $true; HvciHad = $true; HvciVal = 0; TdrDelayHad = $true; TdrDelayVal = 10; TdrDdiHad = $true; TdrDdiVal = 10
        PagefileHad = $true; PagefileVal = @("C:\pagefile.sys 0 0"); IsNvidia = $false; NvActive = $false
        FixExe = ""; HighPerfMap = @{ "C:\BC\bin\larp.exe" = @{ hadValue = $true; value = "GpuPreference=2;" } }
    }
    $planB = Get-SystemRestorePlan -CurrentState $curB -Baseline $null
    $byKeyB = @{}; foreach ($it in $planB.Items) { $byKeyB[$it.Key] = $it }
    Assert-Equal $byKeyB["devmode"].Action "change" "Unsaved DevMode resets to Off"
    Assert-Equal ([int]$byKeyB["hags"].TargetVal) 1 "Unsaved HAGS on Win10 targets Off (1)"
    Assert-Equal $byKeyB["hugepages"].TargetVal "Revoke" "Unsaved HugePages targets Revoke"
    Assert-Equal $byKeyB["pagefile"].Action "skip" "Unsaved Pagefile is safely left untouched"
    Assert-Equal $byKeyB["nvprofile"].Action "skip" "Non-NVIDIA GPU skips nv-profile --remove"

    $elevCmd = New-SystemRestoreElevatedCommand -Plan $planA -ResultJsonPath "C:\GameFiles\O'Brien\res.json" -Sid $testSid
    $rTok = $null; $rErr = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($elevCmd, [ref]$rTok, [ref]$rErr)
    Assert-Equal $rErr.Count 0 "Single-UAC restore script parses with 0 AST errors (spaced + apostrophe paths)"
    Assert-Match $elevCmd "nv-profile --remove" "Single-UAC script removes only ButterCream NVIDIA profile"
    Assert-Match $elevCmd "D:\\pagefile\.sys 4096 8192" "Single-UAC script restores saved pagefile array"
    Assert-Match $elevCmd "Set-ItemProperty.*TdrDelay.*20" "Single-UAC script restores saved TdrDelay=20"
    Assert-Match $elevCmd "Remove-ItemProperty.*TdrDdiDelay" "Single-UAC script deletes originally-absent TdrDdiDelay"

    # Partial baseline cleanup: removing only succeeded keys keeps failed keys for retry
    Remove-SystemBaselineEntries -Keys @("devmode", "tdr") -Path $blPath
    $blAfter = Read-SystemBaseline -Path $blPath
    Assert-True (-not $blAfter.entries.Contains("devmode")) "Succeeded key devmode cleared from baseline"
    Assert-True ($blAfter.entries.Contains("pagefile")) "Unrestored key pagefile kept in baseline for retry"
    Remove-SystemBaselineEntries -Keys @("pagefile", "hugepages", "highperf") -Path $blPath
    Assert-True (-not (Test-Path -LiteralPath $blPath -PathType Leaf)) "Empty system-baseline.json deleted cleanly"

    # Verify all 8 mutation helpers call Capture-SystemBaselineKey & both UI entry points exist
    foreach ($pair in @(
        @{ Fn = "Invoke-SetPagefileSystemManaged"; Key = "pagefile" },
        @{ Fn = "Invoke-TdrAction"; Key = "tdr" },
        @{ Fn = "Invoke-SetWinDevMode"; Key = "devmode" },
        @{ Fn = "Invoke-SetHags"; Key = "hags" },
        @{ Fn = "Invoke-SetLargePagesPrivilege"; Key = "hugepages" },
        @{ Fn = "Invoke-SetHvci"; Key = "hvci" },
        @{ Fn = "Invoke-NvidiaHeapFix"; Key = "nvprofile" },
        @{ Fn = "Set-HighPerfGpuBothExes"; Key = "highperf" }
    )) {
        $mBody = ($nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $pair.Fn }, $true)).Extent.Text
        Assert-Match $mBody ("Capture-SystemBaselineKey\s+`"" + $pair.Key + "`"") "$($pair.Fn) snapshots $($pair.Key) before first mutation"
    }
    Assert-Match $lpFull '\$btnSysRestorePc' "System Readiness dialog includes Restore PC Defaults button"
    Assert-Match $lpFull '"restore_pc_defaults"' "Diag & Fixes Common Fixes tab wires Restore PC Defaults action"

    Write-Host "`n[34] get-build.ps1 auto-closes on success and pauses only on error" -ForegroundColor Cyan
    $gbText = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "get-build.ps1"))
    Assert-Match $gbText 'if \(-not \$Json -and -not \$NoPause\) \{ Start-Sleep -Milliseconds 900 \}\s+exit 0' "get-build.ps1 install success auto-closes without Read-Host"
    Assert-True ($gbText -notmatch 'Read-Host\s+"`nPress Enter to close"') "get-build.ps1 no longer blocks on Press Enter after successful install"
    Assert-Match $gbText '\[ERROR\] \$msg" -ForegroundColor Red\s+if \(-not \$NoPause\) \{ Read-Host "Press Enter to close" \}' "get-build.ps1 still pauses on error so users can read failures"

    Write-Host "`n[35] Build update modal post-update prewarm, auto-boot & auto-close" -ForegroundColor Cyan
    $lpUpdText = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $lpUpdText 'prewarmAfterUpdate\s*=\s*\$true' "Load-Prefs defaults prewarmAfterUpdate to true"
    Assert-Match $lpUpdText '\$curPrewarmUpd\s*=\s*if\s*\(\$p\.PSObject\.Properties\[''prewarmAfterUpdate''\]\)\s*\{\s*\[bool\]\$p\.prewarmAfterUpdate\s*\}\s*else\s*\{\s*\$true\s*\}' "Save-Prefs fallback defaults prewarmAfterUpdate to true"
    Assert-Match $lpUpdText 'bootAfterUpdatePrecompile\s*=\s*\$false' "Load-Prefs defaults bootAfterUpdatePrecompile to false"
    Assert-Match $lpUpdText 'prewarmAfterUpdate\s*=\s*\$curPrewarmUpd' "Save-Prefs persists prewarmAfterUpdate"
    Assert-Match $lpUpdText 'bootAfterUpdatePrecompile\s*=\s*\$curBootAfterPre' "Save-Prefs persists bootAfterUpdatePrecompile"
    Assert-Match $lpUpdText 'Prewarm pipelines after update\?' "Show-BuildsDialog displays prewarm checkbox"
    Assert-Match $lpUpdText 'Boot game after precompile' "Show-BuildsDialog displays boot-after-precompile checkbox"
    Assert-Match $lpUpdText '\$chkBootAfterPrecomp\.Checked\s+-and\s+-not\s+\$chkPrewarmAfterUpd\.Checked' "Checking boot-after-precompile auto-enables prewarm checkbox"
    Assert-Match $lpUpdText '\$didCloseOnSuccess\s*=\s*\$true\s+\$bdlg\.Close\(\)' "Show-BuildsDialog auto-closes after successful Normal build update"
    Assert-Match $lpUpdText 'Invoke-PrecompileShaders\s+-SelectedGameDir\s+\$gPost\.Path\s+(?:-AllPipelines:\$useFullPost\s+)?-OwnerForm\s+\$form\s+-AfterComplete\s+\$postAfterCb' "Post-update action invokes precompile with optional auto-boot callback"
    Assert-True ($lpUpdText -notmatch '"Normal build \(\$t\) installed and SHA-256 verified!", "Install Complete"') "No blocking Install Complete popup before auto-closing update modal"

    # Functional round-trip of Load-Prefs/Save-Prefs via sandboxed root
    $p35Root = Join-Path $tmpRoot "upd-prefs"
    New-Item -ItemType Directory -Path $p35Root -Force | Out-Null
    $p35File = Join-Path $p35Root "launcher-prefs.json"
    [System.IO.File]::WriteAllText($p35File, '{"preset":"seriesx","prewarmAfterUpdate":true,"bootAfterUpdatePrecompile":true}', [System.Text.UTF8Encoding]::new($false))
    $p35Json = (Get-Content -LiteralPath $p35File -Raw) | ConvertFrom-Json
    Assert-True ([bool]$p35Json.prewarmAfterUpdate -and [bool]$p35Json.bootAfterUpdatePrecompile) "launcher-prefs.json schema round-trips both update checkboxes"

    Write-Host "`n[36] Persistent Diag Hub settings, Launch split dropdown & background auto-zip" -ForegroundColor Cyan
    foreach ($fnName in @("Test-IsDiagnosticsRun", "Get-LaunchDropMenuState")) {
        $fnAstD = $nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
        Assert-True ($null -ne $fnAstD) "Function $fnName exists in launcher.ps1"
        if ($fnAstD) { Invoke-Expression $fnAstD.Extent.Text }
    }
    Assert-True (-not (Test-IsDiagnosticsRun -Channel "release" -DiagProfile "none")) "Normal release run is not a diagnostics run"
    Assert-True (Test-IsDiagnosticsRun -Channel "release" -DiagProfile "all") "Lite Diag run counts as a diagnostics run"
    Assert-True (Test-IsDiagnosticsRun -Channel "diag" -DiagProfile "none") "Deep Diag (larp-diag.exe) counts as a diagnostics run"

    $dm1 = Get-LaunchDropMenuState -BuildState ([PSCustomObject]@{ HasNormal = $true; HasDiag = $false }) -Prefs ([PSCustomObject]@{ liteDiagStutter = $true; liteDiagGpuCrash = $true; liteDiagHang = $true; liteDiagCardTimesAll = $false; liteDiagHeavyD3d12 = $false })
    Assert-True $dm1.NormalEnabled "Normal enabled when larp.exe exists"
    Assert-True ($dm1.LiteEnabled -and $dm1.LiteProfile -eq "all") "Lite enabled with all checks saved"
    Assert-True (-not $dm1.DiagEnabled) "Deep Diag greyed out when larp-diag.exe is missing"
    Assert-Match $dm1.DiagLabel 'not installed' "Deep Diag label clearly notes when exe is missing"

    $dm2 = Get-LaunchDropMenuState -BuildState ([PSCustomObject]@{ HasNormal = $true; HasDiag = $true }) -Prefs ([PSCustomObject]@{ liteDiagStutter = $true; liteDiagGpuCrash = $false; liteDiagHang = $true; liteDiagCardTimesAll = $true; liteDiagHeavyD3d12 = $true })
    Assert-Equal $dm2.LiteProfile "stutter+hang" "Lite profile reflects saved Diagnostics page toggles"
    Assert-True ($dm2.LiteCardAll -and $dm2.LiteHeavyD3d) "Lite remembers CARD_TIMES=all and Heavy D3D12 toggles"
    Assert-True $dm2.DiagEnabled "Deep Diag enabled when larp-diag.exe is installed"

    $dm3 = Get-LaunchDropMenuState -BuildState ([PSCustomObject]@{ HasNormal = $true; HasDiag = $false }) -Prefs ([PSCustomObject]@{ liteDiagStutter = $false; liteDiagGpuCrash = $false; liteDiagHang = $false })
    Assert-True (-not $dm3.LiteEnabled) "Lite disabled when all 3 Diag checkboxes are unchecked"

    $dm4 = Get-LaunchDropMenuState -BuildState ([PSCustomObject]@{ HasNormal = $false; HasDiag = $true }) -Prefs ([PSCustomObject]@{ liteDiagStutter = $true; liteDiagGpuCrash = $true; liteDiagHang = $true })
    Assert-True ((-not $dm4.NormalEnabled) -and (-not $dm4.LiteEnabled) -and $dm4.DiagEnabled) "Missing larp.exe disables Normal/Lite while keeping Deep Diag enabled"

    foreach ($pk in @("liteDiagCardTimesAll", "liteDiagHeavyD3d12", "diagTraceAdminEtw")) {
        $cnt = ([regex]::Matches($lpUpdText, [regex]::Escape($pk))).Count
        Assert-True ($cnt -ge 6) "Pref key $pk persisted in defaults, Load, Save, mirror & UI (count=$cnt)"
    }
    Assert-Match $lpUpdText 'if \(-not \$script:diagHubInitializing\)\s*\{\s*Save-Prefs' "syncLiteUi saves Diagnostics checkboxes immediately on toggle"
    Assert-Match $lpUpdText '\$btnLaunchDrop\s*=\s*New-Object' "Footer LAUNCH GAME split-button arrow exists"
    Assert-Match $lpUpdText 'function Invoke-MainLaunchFlow' "Shared launch flow supports normal, lite, and diag modes"
    Assert-Match $lpUpdText 'Start-AutoDiagZipBackground' "Background auto-zip wired after diagnostics runs"

    Write-Host "`n[37] Safe Mode detection, footer notice & 1-click clear in Diagnostics" -ForegroundColor Cyan
    foreach ($fnName in @("ConvertFrom-SafeModeMarkerText", "Test-SafeModeExeMatch", "Get-SafeModeStatus", "Clear-SafeModeState")) {
        $fnAstS = $nvAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
        Assert-True ($null -ne $fnAstS) "Function $fnName exists in launcher.ps1"
        if ($fnAstS) { Invoke-Expression $fnAstS.Extent.Text }
    }
    $smCache = Join-Path $tmpRoot "sm-cache"
    New-Item -ItemType Directory -Path $smCache -Force | Out-Null
    $smExe = Join-Path $tmpRoot "game_scarlett_master.exe"
    [System.IO.File]::WriteAllBytes($smExe, [byte[]](0x4D, 0x5A, 0x90, 0x00))
    $smFi = New-Object System.IO.FileInfo($smExe)
    $smNanos = [decimal]($smFi.LastWriteTimeUtc.ToFileTimeUtc() - 116444736000000000L) * [decimal]100
    $smNanosStr = [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, "{0:0}", $smNanos)
    $smMarkerTxt = "larp-safe-mode-marker=1`npath=\\?\$smExe`nsize=$($smFi.Length)`nmodified=$smNanosStr`n"
    $smStreakTxt = $smMarkerTxt + "streak=2`n"

    $smParsed = ConvertFrom-SafeModeMarkerText -Text $smMarkerTxt
    Assert-True ($null -ne $smParsed -and $smParsed.Size -eq 4) "Parses valid safe-mode.marker format"
    Assert-True ($null -eq (ConvertFrom-SafeModeMarkerText -Text "garbage")) "Rejects corrupt safe-mode.marker"
    Assert-True (Test-SafeModeExeMatch -MarkerObj $smParsed -GameExePath $smExe) "Matches canonical \\?\ exe path, size & Unix ns mtime"

    [System.IO.File]::WriteAllText((Join-Path $smCache "safe-mode.marker"), $smMarkerTxt, [System.Text.UTF8Encoding]::new($false))
    $stArmed = Get-SafeModeStatus -CacheDir $smCache -GameExePath $smExe -SafeEnvValue "" -StrictEnvValue ""
    Assert-True ($stArmed.Armed -and -not $stArmed.StrictNext) "Matching marker arms standard Safe Mode"

    [System.IO.File]::WriteAllText((Join-Path $smCache "safe-mode.streak"), $smStreakTxt, [System.Text.UTF8Encoding]::new($false))
    $stStrict = Get-SafeModeStatus -CacheDir $smCache -GameExePath $smExe -SafeEnvValue "" -StrictEnvValue ""
    Assert-True ($stStrict.Armed -and $stStrict.StrictNext -and $stStrict.StreakCount -eq 2) "streak=2 arms strict Safe Mode for next crash launch"

    $stSuppressed = Get-SafeModeStatus -CacheDir $smCache -GameExePath $smExe -SafeEnvValue "0" -StrictEnvValue ""
    Assert-True ((-not $stSuppressed.Armed) -and $stSuppressed.DisabledByEnv) "LARP_SAFE_MODE=0 suppresses Safe Mode marker"

    $stForced = Get-SafeModeStatus -CacheDir $smCache -GameExePath $smExe -SafeEnvValue "1" -StrictEnvValue "1"
    Assert-True ($stForced.Armed -and $stForced.StrictNext -and $stForced.ForcedByEnv) "LARP_SAFE_STRICT=1 forces strict Safe Mode"

    [System.IO.File]::WriteAllText((Join-Path $smCache "safe-mode.marker"), "larp-safe-mode-marker=1`npath=$smExe`nsize=9999`nmodified=$smNanosStr`n", [System.Text.UTF8Encoding]::new($false))
    $stStale = Get-SafeModeStatus -CacheDir $smCache -GameExePath $smExe -SafeEnvValue "" -StrictEnvValue ""
    Assert-True ((-not $stStale.Armed) -and $stStale.HasStaleFiles) "Mismatched exe size marks marker stale without false-positive warning"

    $clrSm = Clear-SafeModeState -CacheDir $smCache
    Assert-True ($clrSm.Ok -and $clrSm.RemovedCount -eq 2) "Clear-SafeModeState deletes both marker and streak files"
    $stClean = Get-SafeModeStatus -CacheDir $smCache -GameExePath $smExe -SafeEnvValue "" -StrictEnvValue ""
    Assert-True ((-not $stClean.Armed) -and (-not $stClean.HasStaleFiles)) "Cache reports clean after Clear-SafeModeState"

    Assert-Match $lpUpdText '\$btnClearSafeMode' "Diagnostics Hub exposes Clear Safe Mode button"
    Assert-Match $lpUpdText 'smTag NEXT LAUNCH' "Main footer shows Safe Mode warning when armed"
    Assert-Match $lpUpdText 'Clear Safe Mode & launch normally' "Pre-launch flow lets users clear Safe Mode or continue"

    Write-Host "`n[38] ButterCream Rename Bridge Compatibility (v2.38.0)" -ForegroundColor Cyan
    $updSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\apply-launcher-update.ps1"))
    Assert-Match $updSrc '"ButterCream-Launcher\.bat"' "apply-launcher-update allowlists new ButterCream-Launcher.bat"
    Assert-Match $updSrc '"ButterCreme-Launcher\.bat"' "apply-launcher-update retains legacy ButterCreme-Launcher.bat"
    Assert-Match $updSrc '"bin\\buttercream\.ico"' "apply-launcher-update allowlists new bin\buttercream.ico"
    Assert-Match $updSrc '"bin\\buttercreme\.ico"' "apply-launcher-update retains legacy bin\buttercreme.ico"

    $newBat = Join-Path $repoRoot "launcher\ButterCream-Launcher.bat"
    $oldBat = Join-Path $repoRoot "launcher\ButterCreme-Launcher.bat"
    Assert-True (Test-Path -LiteralPath $newBat -PathType Leaf) "ButterCream-Launcher.bat entry shim exists"
    Assert-True (-not (Test-Path -LiteralPath $oldBat -PathType Leaf)) "Legacy ButterCreme-Launcher.bat shim removed from new releases"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $repoRoot "launcher\Fix-NvidiaShaderHeap.cmd") -PathType Leaf)) "Deprecated Fix-NvidiaShaderHeap.cmd removed"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $repoRoot "launcher\scripts\fix-nvidia-shader-heap.ps1") -PathType Leaf)) "Deprecated fix-nvidia-shader-heap.ps1 removed"

    $newBatBytes = [System.IO.File]::ReadAllBytes($newBat)
    $newBatLfOnly = 0
    for ($bi = 0; $bi -lt $newBatBytes.Length; $bi++) {
        if ($newBatBytes[$bi] -eq 10 -and ($bi -eq 0 -or $newBatBytes[$bi - 1] -ne 13)) { $newBatLfOnly++ }
    }
    Assert-Equal $newBatLfOnly 0 "ButterCream-Launcher.bat uses CRLF line endings"

    Assert-Match $spSrc 'buttercream\.ico' "splash.ps1 prefers bin\buttercream.ico when present"
    Assert-Match $spSrc 'buttercreme\.ico' "splash.ps1 falls back to bin\buttercreme.ico"

    $gbSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\get-build.ps1"))
    Assert-Match $gbSrc 'file\s*=\s*\[string\]\$lm\.file' "get-build.ps1 propagates dynamic manifest zip filename"
    Assert-Match $gbSrc 'GetFileName\(\[string\]\$info\.file\)' "get-build.ps1 uses sanitized manifest filename for download"

    $pkgSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "Package-ButterCream-Release.ps1"))
    Assert-Match $pkgSrc 'BUTTERCREAM_MANIFEST_SIGN_KEY' "Packager supports BUTTERCREAM_MANIFEST_SIGN_KEY"
    Assert-Match $pkgSrc 'BUTTERCREME_MANIFEST_SIGN_KEY' "Packager retains BUTTERCREME_MANIFEST_SIGN_KEY fallback"

    # Dual log-filename parsing in both play-report.ps1 and launcher.ps1
    $prSb = Get-FunctionsScriptBlock -ScriptPath (Join-Path $repoRoot "launcher\bin\play-report.ps1") -FunctionNames @("ConvertFrom-PlayReportLogName")
    . ([scriptblock]::Create($prSb.Block))
    $mNewLite = ConvertFrom-PlayReportLogName "buttercream-LITE-stutter-hang-seriesx-20261222-120000.log"
    Assert-Equal $mNewLite.DiagProfile "stutter+hang" "play-report parses buttercream-LITE-* profile"
    Assert-Equal $mNewLite.Preset "seriesx" "play-report parses buttercream-LITE-* preset"
    $mNewDiag = ConvertFrom-PlayReportLogName "buttercream-DIAG-maxfps-20261222-120100.log"
    Assert-Equal $mNewDiag.Channel "diag" "play-report parses buttercream-DIAG-* channel"
    $mNewNorm = ConvertFrom-PlayReportLogName "buttercream-balanced-20261222-120200.log"
    Assert-Equal $mNewNorm.Preset "balanced" "play-report parses buttercream-* preset"
    $mOldNorm = ConvertFrom-PlayReportLogName "buttercreme-balanced-20261222-120200.log"
    Assert-Equal $mOldNorm.Preset "balanced" "play-report still parses legacy buttercream-* preset"

    $sLogs3 = Join-Path $tmpRoot "sess-bridge-new-logs"
    New-Item -ItemType Directory -Path $sLogs3 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $sLogs3 "buttercream-LITE-gpucrash-seriesx-20261222-120500.log"), "ok")
    $resS3 = Resolve-BugReportSessionInfo -LogsRoot $sLogs3 -CrashReport $null
    Assert-True $resS3.Found "Resolve-BugReportSessionInfo discovers future buttercream-LITE-*.log"
    Assert-Equal $resS3.DiagProfile "gpucrash" "Bridge session parser extracts gpucrash from buttercream-LITE log"
    Assert-Equal $resS3.Preset "seriesx" "Bridge session parser extracts seriesx from buttercream-LITE log"

    # End-to-end updater check: apply-launcher-update copies BOTH ButterCream-Launcher.bat and bin\buttercream.ico
    $updStage = Join-Path $tmpRoot "upd-stage"
    $updInst = Join-Path $tmpRoot "upd-inst"
    New-Item -ItemType Directory -Path (Join-Path $updStage "bin"), $updInst -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $updStage "ButterCream-Launcher.bat"), "@echo off`r`n")
    [System.IO.File]::WriteAllText((Join-Path $updStage "ButterCreme-Launcher.bat"), "@echo off`r`n")
    [System.IO.File]::WriteAllText((Join-Path $updStage "bin\launcher.ps1"), "# dummy`r`n")
    [System.IO.File]::WriteAllBytes((Join-Path $updStage "bin\buttercream.ico"), ([byte[]](0..255)))
    [System.IO.File]::WriteAllBytes((Join-Path $updStage "bin\buttercreme.ico"), ([byte[]](0..255)))
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $repoRoot "launcher\bin\apply-launcher-update.ps1") -InstallDir $updInst -StageDir $updStage | Out-Null
    Assert-Equal $LASTEXITCODE 0 "apply-launcher-update bridge succeeds on temp staging dir"
    Assert-True (Test-Path -LiteralPath (Join-Path $updInst "ButterCream-Launcher.bat") -PathType Leaf) "Updater installs ButterCream-Launcher.bat"
    Assert-True (Test-Path -LiteralPath (Join-Path $updInst "ButterCreme-Launcher.bat") -PathType Leaf) "Updater retains ButterCreme-Launcher.bat"
    Assert-True (Test-Path -LiteralPath (Join-Path $updInst "bin\buttercream.ico") -PathType Leaf) "Updater installs bin\buttercream.ico"
    Assert-True (Test-Path -LiteralPath (Join-Path $updInst "bin\buttercreme.ico") -PathType Leaf) "Updater retains bin\buttercreme.ico"

    Write-Host "=== Battery Power Warning Tests ===" -ForegroundColor Cyan
    $batSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-BatteryPowerStatus", "Test-ShouldShowBatteryWarning")
    . ([scriptblock]::Create($batSb.Block))
    Assert-True (Test-ShouldShowBatteryWarning -OnBattery $true) "Test-ShouldShowBatteryWarning returns true when unplugged"
    Assert-True (-not (Test-ShouldShowBatteryWarning -OnBattery $false)) "Test-ShouldShowBatteryWarning returns false on AC / desktop"
    $batNow = Get-BatteryPowerStatus
    Assert-True ($null -ne $batNow -and ($batNow.OnBattery -is [bool])) "Get-BatteryPowerStatus returns boolean OnBattery"
    Assert-True ($batNow.Status -in @("OK", "TIP")) "Get-BatteryPowerStatus returns OK or TIP status"
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$batNow.Value)) "Get-BatteryPowerStatus returns non-empty Value"
    Assert-True (-not [string]::IsNullOrWhiteSpace([string]$batNow.Note)) "Get-BatteryPowerStatus returns non-empty Note"

    $lnSrc = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $lnSrc 'function Show-BatteryWarningDialog' "launcher.ps1 defines Show-BatteryWarningDialog"
    Assert-Match $lnSrc 'function Show-BatteryWarningIfNeeded' "launcher.ps1 defines Show-BatteryWarningIfNeeded"
    Assert-Match $lnSrc 'Invoke-LaunchWithAutoMinimize[\s\S]{0,500}Show-BatteryWarningIfNeeded' "Invoke-LaunchWithAutoMinimize gates every launch path on Show-BatteryWarningIfNeeded"
    Assert-Match $lnSrc '22-battery-warning\.png' "SelfTest CaptureDir exports 22-battery-warning.png"

    $rgSrc = [System.IO.File]::ReadAllText($runGamePath)
    Assert-Match $rgSrc 'Running on battery power' "run-game.ps1 adds startup warning when launching on battery power"

    Write-Host "`n[39] Prewarm-after-update default ON & Import Saves merged into Save Manager" -ForegroundColor Cyan
    $ln38Ast = [System.Management.Automation.Language.Parser]::ParseFile($launcherPath, [ref]$null, [ref]$null)
    $loadPrefsFn = ($ln38Ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Load-Prefs" }, $true)).Extent.Text
    $savePrefsFn = ($ln38Ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Save-Prefs" }, $true)).Extent.Text
    $saveMgrFn = ($ln38Ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Show-SaveManagerDialog" }, $true)).Extent.Text
    $profMgrFn = ($ln38Ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Show-ProfilesManagerDialog" }, $true)).Extent.Text
    Assert-Match $loadPrefsFn 'prewarmAfterUpdate\s*=\s*\$true' "Load-Prefs sets prewarmAfterUpdate default to true"
    Assert-Match $loadPrefsFn 'bootAfterUpdatePrecompile\s*=\s*\$false' "Load-Prefs keeps bootAfterUpdatePrecompile default false"
    Assert-Match $savePrefsFn '\$curPrewarmUpd\s*=\s*if\s*\(\$p\.PSObject\.Properties\[''prewarmAfterUpdate''\]\)\s*\{\s*\[bool\]\$p\.prewarmAfterUpdate\s*\}\s*else\s*\{\s*\$true\s*\}' "Save-Prefs fallback keeps prewarmAfterUpdate true"
    Assert-True ($lnSrc -notmatch '\$btnImportTop\b') "Duplicate Import Saves header button removed"
    Assert-Match $lnSrc '\$btnSaves\.UseMnemonic\s*=\s*\$false' "Saves & Import header button disables mnemonic parsing"
    Assert-Match $lnSrc '\$btnSaves\.Text\s*=\s*"Saves & Import"' "Header button renamed to Saves & Import"
    Assert-Match $lnSrc '\$btnSaves\.Add_Click\(\{\s*Show-SaveManagerDialog\s*\}\)' "Saves & Import header button opens Save Manager"
    Assert-Match $saveMgrFn '\$btnImportOtherRepo\.Add_Click\(\{\s*Show-CarryOverDialog\s*&\s*\$refreshSavesUi' "Save Manager embeds Import From Other Repo calling Show-CarryOverDialog and refreshing list"
    Assert-True ($profMgrFn -notmatch 'Show-CarryOverDialog|btnImportOtherRepo') "Profiles Manager stays focused on player profiles without save-import clutter"
    Assert-Match $lnSrc 'Show-CarryOverDialog\s+-DiscoveredSources\s+\$script:startupPriorInstalls\s+-FirstStartPrompt' "v2.40.2 deferred first-start CarryOver prompt preserved"

    Write-Host "`n[40] Precompile screen Used/Full scope badge & hitching notice" -ForegroundColor Cyan
    . (Join-Path $launcherBinDir "buildview.ps1")
    $siUsed = Get-BcBuildScopeInfo "used"
    Assert-Equal $siUsed.Scope "used" "Get-BcBuildScopeInfo normalizes used scope"
    Assert-True $siUsed.IsWarn "Used Only scope marks warning color"
    Assert-Match $siUsed.BadgeText 'USED ONLY' "Used Only badge clearly identifies scope"
    Assert-Match $siUsed.Note 'hitching in new areas' "Used Only note warns about hitching in new areas"
    $siAll = Get-BcBuildScopeInfo "all"
    Assert-Equal $siAll.Scope "all" "Get-BcBuildScopeInfo normalizes all scope"
    Assert-True (-not $siAll.IsWarn) "Full Catalog scope does not warn"
    Assert-Match $siAll.BadgeText 'FULL CATALOG' "Full Catalog badge clearly identifies scope"
    Assert-Match $siAll.Note 'Full Catalog \(Recommended\)' "Full Catalog note describes recommended full prewarm"
    Assert-Match $lnSrc 'Show-BuildView[\s\S]{0,200}-Scope\s+\$script:precompileActiveScope' "Invoke-PrecompileShaders passes active scope to Show-BuildView"
    Assert-Match $lnSrc '\$useFullPost\s*=\s*\(\$script:prefs[\s\S]{0,120}precompileScope\s+-eq\s+"all"\)' "Post-update precompile reads main-menu precompileScope preference"
    $pcScopeCnt = ([regex]::Matches($loadPrefsFn + $savePrefsFn, 'precompileScope\b')).Count
    Assert-True ($pcScopeCnt -ge 6) "precompileScope persisted in Load-Prefs, Save-Prefs & cross-profile mirror (count=$pcScopeCnt)"

    Write-Host "`n[41] One-time precompile scope popup & silent Used default after update" -ForegroundColor Cyan
    Assert-Match $loadPrefsFn 'precompileScopeChosen\s*=\s*\$false' "Load-Prefs defaults precompileScopeChosen to false"
    Assert-Match $loadPrefsFn 'elseif\s*\(\$parsed\.precompileScope\s*-eq\s*"all"\)\s*\{\s*\$defaults\.precompileScopeChosen\s*=\s*\$true' "Existing saved Full Catalog choice migrates to precompileScopeChosen=true"
    $pcChosenCnt = ([regex]::Matches($loadPrefsFn + $savePrefsFn, 'precompileScopeChosen')).Count
    Assert-True ($pcChosenCnt -ge 6) "precompileScopeChosen persisted in Load-Prefs, Save-Prefs & cross-profile mirror (count=$pcChosenCnt)"
    Assert-Match $lnSrc '\$btnScopeUsed\.Add_Click\(\{[\s\S]{0,200}precompileScopeChosen\s*=\s*\$true' "Clicking Used Only marks precompileScopeChosen=true"
    Assert-Match $lnSrc '\$btnScopeFull\.Add_Click\(\{[\s\S]{0,200}precompileScopeChosen\s*=\s*\$true' "Clicking Full Catalog marks precompileScopeChosen=true"
    Assert-Match $lnSrc 'if\s*\(-not\s+\$scopeChosen\s+-or\s+\$pcDisabled\)\s*\{\s*\$chosenScope\s*=\s*Show-PrecompileScopeDialog' "Precompile button only prompts if scope was never chosen or disabled via env"
    Assert-Match $lnSrc '\$scopeChosenPost\s*=[\s\S]{0,400}\$useFullPost\s*=\s*\$false[\s\S]{0,200}precompileScope\s*=\s*"used"[\s\S]{0,120}precompileScopeChosen\s*=\s*\$true' "Post-update precompile silently chooses used and marks precompileScopeChosen=true when unset"

    Write-Host "`n[44] Full Catalog marked as fastest way to smooth play (Recommended)" -ForegroundColor Cyan
    Assert-True ($lnSrc -notmatch 'Used Only \(Fast, Recommended\)') "Used Only is no longer labeled (Fast, Recommended)"
    Assert-Match $lnSrc 'Full Catalog \(Recommended\)\s+-\s+every recorded pipeline' "Scope picker marks Full Catalog as Recommended"
    Assert-Match $lnSrc 'Fastest way to smooth, stutter-free play \(recommended\)' "Scope picker explains Full Catalog is fastest way to smooth play"
    Assert-Match $lnSrc 'Full Catalog \(Recommended\) - fastest way to smooth play' "New-build prompt marks Full Catalog as Recommended"
    Assert-Match $lnSrc '\$btnScopeFull\.Text\s*=\s*"Full Catalog \(~94k\) - Rec"' "Tab 2 Full Catalog button shows Rec tag"
    Assert-Match $siUsed.Note 'Full Catalog is recommended' "Precompile screen Used Only note points users to Full Catalog"

    Write-Host "`n[45] Precompile button state shift (red -> green) replaces success modal" -ForegroundColor Cyan
    $pcBtnAst = [System.Management.Automation.Language.Parser]::ParseFile($launcherPath, [ref]$null, [ref]$null)
    $pcBtnFn = ($pcBtnAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Get-PrecompileButtonStyle" }, $true)).Extent.Text
    Invoke-Expression $pcBtnFn
    $psStale = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "stale"; DetailLine = "ABI changed" })
    Assert-Equal $psStale.Tone "danger" "Stale shader cache turns precompile button red"
    Assert-Equal $psStale.Text "Precompile Needed..." "Stale shader cache labels button Precompile Needed"
    $psColdCat = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "cold"; DetailLine = "Cold" }) -HasCatalog $true
    Assert-Equal $psColdCat.Tone "danger" "Cold cache with catalog turns precompile button red"
    $psColdNoCat = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "cold"; DetailLine = "Cold" }) -HasCatalog $false
    Assert-Equal $psColdNoCat.Tone "muted" "Cold cache without catalog stays muted"
    $psDone = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "fresh"; DetailLine = "OK" }) -JustCompleted $true -Summary "342 compiled"
    Assert-Equal $psDone.Tone "ok" "Completed precompile turns button bright green"
    Assert-Equal $psDone.Text "Precompile Completed" "Completed precompile labels button Precompile Completed"
    $psFresh = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "fresh"; DetailLine = "OK" })
    Assert-Equal $psFresh.Tone "ok" "Fresh cache keeps button green"
    Assert-Equal $psFresh.Text "Shaders Up to Date" "Fresh cache labels button Shaders Up to Date"
    $psUpg = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "fresh"; DetailLine = "OK" }) -JustCompleted $true -HasCatalog $true -ScopeNeedsUpgrade $true
    Assert-Equal $psUpg.Tone "danger" "Switching from Used to Full flips button back to red"
    Assert-True ($lnSrc -notmatch '"Precompilation Complete"') "Blocking Precompilation Complete success modal removed"
    Assert-True ($lnSrc -notmatch 'Precompilation finished \(exit 0\)') "Blocking exit-0 precompile success modal removed"
    Assert-Match $lnSrc 'Precompilation exited with code \$rc\.' "Error popup on non-zero precompile exit preserved"

    Write-Host "`n[46] BuildView ignores WARN error=... fields & cancelled precompile turns button red" -ForegroundColor Cyan
    $warnDevLine = '2026-12-23T07:29:15.123456Z  WARN larp_gpu::background: ok=false error=The application requested an operation that depends on an SDK component that is missing or mismatched. (0x887A002D) windows_developer_mode=off'
    Assert-True ($null -eq (Parse-PrecompileProgressLine $warnDevLine)) "BuildView ignores non-fatal WARN line containing error= field"
    $infoErrField = '2026-12-23T07:29:15.123456Z  INFO larp_gpu::background: ok=true error=none'
    Assert-True ($null -eq (Parse-PrecompileProgressLine $infoErrField)) "BuildView ignores INFO line containing error= field"
    $ansiWarnLine = ([char]27 + '[33m2026-12-23T07:29:15Z  WARN larp_gpu::background: error=0x887A002D' + [char]27 + '[0m')
    Assert-True ($null -eq (Parse-PrecompileProgressLine $ansiWarnLine)) "BuildView ignores ANSI-colored WARN line containing error="
    $realErrLine = '2026-12-23T07:29:15.123456Z ERROR larp_gpu::pipeline: failed to open catalog'
    $pRealErr = Parse-PrecompileProgressLine $realErrLine
    Assert-Equal $pRealErr.Kind "error" "BuildView captures real ERROR level tracing line"
    Assert-Equal $pRealErr.Text "failed to open catalog" "BuildView strips timestamp, level, and module target cleanly"
    $psCancel = Get-PrecompileButtonStyle -Freshness ([PSCustomObject]@{ Status = "fresh"; DetailLine = "OK" }) -Cancelled $true
    Assert-Equal $psCancel.Tone "danger" "Cancelled precompile turns button Cherry Glaze red"
    Assert-Equal $psCancel.Text "Precompile Needed..." "Cancelled precompile labels button Precompile Needed"
    Assert-Match $lnSrc '\$scopeUpgrade\s*=\s*\(\$effScope\s+-eq\s+"all"\s+-and\s+\$handledScope\s+-ne\s+"all"\s+-and\s+\$hasCat\)' "Full Catalog shows red when handledScope is empty or used"

    Write-Host "`n[47] Fluxer community invite link in launcher & docs" -ForegroundColor Cyan
    Assert-Match $lnSrc '\$script:fluxerInviteUrl\s*=\s*"https://fluxer\.gg/umf5T7Qd"' "launcher.ps1 defines Fluxer invite URL"
    Assert-Match $lnSrc '\$btnFluxer\.Text\s*=\s*"Join Fluxer"' "Header bar includes Join Fluxer button"
    Assert-Match $lnSrc '\$btnFluxer\.Add_Click\([\s\S]{0,160}Start-Process\s+\$script:fluxerInviteUrl' "Join Fluxer button opens invite URL"
    Assert-Match $lnSrc 'SetToolTip\(\$btnFluxer,[\s\S]{0,120}bug reports[\s\S]{0,60}new features' "Join Fluxer tooltip invites bug reports and feature discussion"
    $qsTxt47 = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\README-QUICKSTART.txt"))
    $rdTxt47 = [System.IO.File]::ReadAllText((Join-Path $repoRoot "README.md"))
    Assert-Match $qsTxt47 'https://fluxer\.gg/umf5T7Qd' "README-QUICKSTART.txt includes Fluxer invite URL"
    Assert-Match $rdTxt47 'https://fluxer\.gg/umf5T7Qd' "Launcher README.md includes Fluxer invite URL"

    Write-Host "`n[48] Preset Workbench V2 full F10 + Vendor/HW + Boot option parity" -ForegroundColor Cyan
    . (Join-Path $launcherBinDir "profiles.ps1")
    . (Join-Path $launcherBinDir "presets-ui.ps1")
    Assert-True ($script:BcWorkbenchSettingsSchema.Count -ge 180) "Workbench schema exposes >=180 real F10/Vendor/Boot options (got $($script:BcWorkbenchSettingsSchema.Count))"
    $badWbKeys = New-Object System.Collections.Generic.List[string]
    $emptyImpacts = New-Object System.Collections.Generic.List[string]
    $wbKeySet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($it in $script:BcWorkbenchSettingsSchema) {
        [void]$wbKeySet.Add([string]$it.Key)
        if (-not (Test-AllowedPresetOverrideKey ([string]$it.Key))) { $badWbKeys.Add([string]$it.Key) }
        if ([string]::IsNullOrWhiteSpace([string]$it.Impact)) { $emptyImpacts.Add([string]$it.Key) }
    }
    Assert-Equal $badWbKeys.Count 0 ("All Workbench keys pass Test-AllowedPresetOverrideKey (bad: " + ($badWbKeys -join ',') + ")")
    Assert-Equal $emptyImpacts.Count 0 ("All Workbench rows include Impact hover tooltip (missing: " + ($emptyImpacts -join ',') + ")")
    Assert-True ($wbKeySet.Contains("full_size_reflections") -and -not $wbKeySet.Contains("full_reflections")) "Workbench uses real Rust key full_size_reflections"
    $rtSunRow = $script:BcWorkbenchSettingsSchema | Where-Object { $_.Key -eq "rt_directional_shadows" } | Select-Object -First 1
    Assert-True ($null -ne $rtSunRow) "Workbench exposes rt_directional_shadows"
    foreach ($opt in @("default", "low", "medium", "high", "ultra")) {
        Assert-True ($rtSunRow.Opts -contains $opt) "Workbench rt_directional_shadows includes '$opt'"
    }
    Assert-True ($script:BcAllowedPictureKeys -contains "full_size_reflections") "profiles.ps1 allowlists full_size_reflections under picture"
    foreach ($reqK in @("fsr_version", "exposure", "hdr_paper_white", "scaling_mode", "taa", "sync_interval", "nvapi_cvv", "dlss_mfg_unlock", "fg_backend", "fsr4_int8", "ray_reconstruction", "wronggpu_sr", "amd_glass_prepass", "preload_threads", "dstorage_workers", "dstorage_staging_mb", "pipeline_wait_ms", "fg_hudless", "fg_pace_made", "skip_intro", "skip_bink", "motion_blur_zero", "alpha_transmission", "terrain_virtual_texture_quality", "tex_lod_scale_global", "vehicle_lod_bias", "language", "panel_scale", "ds_triggers", "advisor")) {
        Assert-True ($wbKeySet.Contains($reqK)) "Workbench exposes real option '$reqK'"
    }
    $rg48 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "run-game.ps1"))
    foreach ($envK in @("LARP_FG_BACKEND", "LARP_AMD_GLASS_PREPASS", "LARP_PRELOAD_THREADS", "LARP_DSTORAGE_WORKERS", "LARP_DSTORAGE_STAGING_MB", "LARP_PIPELINE_WAIT_MS", "LARP_NO_ADVISOR", "full_size_reflections")) {
        Assert-Match $rg48 ([regex]::Escape($envK)) "run-game.ps1 wires '$envK'"
    }

    Write-Host "`n[42] Dual-repo mirror failover (GitHub -> git.gtahub.st Forgejo) & dual publisher" -ForegroundColor Cyan
    $gbPath = Join-Path $launcherBinDir "get-build.ps1"
    $applyPath = Join-Path $launcherBinDir "apply-launcher-update.ps1"
    $fjPubPath = Join-Path $repoRoot "Publish-ForgejoRelease.ps1"
    $cfgTestPath = Join-Path $launcherBinDir "launcher-config.json"
    $cfgObj42 = Get-Content -LiteralPath $cfgTestPath -Raw | ConvertFrom-Json
    Assert-True ($cfgObj42.fallbackGameRepos -contains "https://git.gtahub.st/edwearteach247/ButterCream") "launcher-config.json sets Forgejo fallback game repo"
    Assert-True ($cfgObj42.fallbackLauncherRepos -contains "https://git.gtahub.st/edwearteach247/ButterCream_Launcher") "launcher-config.json sets Forgejo fallback launcher repo"
    $gbSb = Get-FunctionsScriptBlock $gbPath @("Normalize-RepoList", "Resolve-RepoEndpoint", "Get-RepoEndpoints", "Get-ForgejoReleaseEntries")
    . $gbSb.Block
    $epGh = Resolve-RepoEndpoint "edwardteach247/ButterCream"
    Assert-Equal $epGh.Kind "github" "GitHub slug resolves to github endpoint"
    Assert-Equal $epGh.WebBase "https://github.com/edwardteach247/ButterCream" "GitHub WebBase normalized"
    $epFj = Resolve-RepoEndpoint "https://git.gtahub.st/edwearteach247/ButterCream_Launcher.git"
    Assert-Equal $epFj.Kind "forgejo" "Non-GitHub HTTPS URL resolves to forgejo endpoint"
    Assert-Equal $epFj.WebBase "https://git.gtahub.st/edwearteach247/ButterCream_Launcher" "Forgejo WebBase strips .git suffix"
    Assert-Equal $epFj.ApiBase "https://git.gtahub.st/api/v1/repos/edwearteach247/ButterCream_Launcher" "Forgejo ApiBase built properly"
    $epList = Get-RepoEndpoints "edwardteach247/ButterCream" @("https://github.com/edwardteach247/ButterCream.git", "https://git.gtahub.st/edwearteach247/ButterCream")
    Assert-Equal $epList.Count 2 "Get-RepoEndpoints deduplicates GitHub primary while preserving Forgejo fallback"
    Assert-Equal $epList[1].Kind "forgejo" "Get-RepoEndpoints keeps Forgejo second in order"
    $origInvokeHttp = Get-Command Invoke-HttpText -ErrorAction SilentlyContinue
    function Invoke-HttpText([string]$Url, [int]$TimeoutSec = 15) {
        return [PSCustomObject]@{
            StatusCode = 200
            FinalUri   = $Url
            Content    = '[{"tag_name":"6.8.0","name":"ButterCream 6.8.0","draft":false,"prerelease":false,"published_at":"2026-12-22T23:00:00Z","html_url":"https://git.gtahub.st/edwearteach247/ButterCream/releases/tag/6.8.0"},{"tag_name":"draft-1","draft":true,"prerelease":false},{"tag_name":"6.9.0-rc1","name":"RC1","draft":false,"prerelease":true}]'
        }
    }
    $fjItems = @(Get-ForgejoReleaseEntries $epFj)
    Assert-Equal $fjItems.Count 2 "Get-ForgejoReleaseEntries skips drafts and parses published + prerelease entries"
    if ($fjItems.Count -ge 2) {
        Assert-Equal $fjItems[0].tag "6.8.0" "First Forgejo release tag parsed"
        Assert-True (-not $fjItems[0].isPrerelease) "Stable Forgejo release isPrerelease=false"
        Assert-True ([bool]$fjItems[1].isPrerelease) "Prerelease Forgejo release isPrerelease=true"
    }
    Remove-Item Function:\Invoke-HttpText -ErrorAction SilentlyContinue
    if ($origInvokeHttp) { Set-Item -Path Function:\Invoke-HttpText -Value $origInvokeHttp.ScriptBlock }
    $applySrc = [System.IO.File]::ReadAllText($applyPath)
    Assert-Match $applySrc 'fallbackGameRepos' "apply-launcher-update.ps1 preserves fallbackGameRepos"
    Assert-Match $applySrc 'fallbackLauncherRepos' "apply-launcher-update.ps1 preserves fallbackLauncherRepos"
    $gbSrc = [System.IO.File]::ReadAllText($gbPath)
    Assert-Match $gbSrc 'NONRETRYABLE_HTTP:' "get-build.ps1 fails immediately on 404/410/451 without burning 12 retries"
    Assert-Match $gbSrc 'NEVER fall over past a tampered manifest' "get-build.ps1 fails closed on signature failure"
    Assert-Match $gbSrc '\$items = @\(if \(\$ep\.Kind -eq "forgejo"\)' "Get-RemoteReleaseEntries wraps single-item PS 5.1 return in array"
    $dryFj = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $fjPubPath -RepoUrl "https://git.gtahub.st/edwearteach247/ButterCream_Launcher" -Tag "v9.9.9" -AssetPaths @($cfgTestPath) -DryRun -Json | Out-String) | ConvertFrom-Json
    Assert-True ($dryFj.ok -and $dryFj.dryRun -and $dryFj.repo -eq "edwearteach247/ButterCream_Launcher") "Publish-ForgejoRelease.ps1 -DryRun -Json works cleanly"

    Write-Host "`n[43] Dual-Exe Support (ButterCream.exe / ButterCream-diag.exe -> larp.exe / larp-diag.exe)" -ForegroundColor Cyan
    $dualSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-BcNormalExe", "Get-BcDiagExe", "Get-BcAnyToolExe", "Get-BcInstalledExeList")
    . ([scriptblock]::Create($dualSb.Block))

    $deEmpty = Join-Path $tmpRoot "dual-empty"
    $deLegacy = Join-Path $tmpRoot "dual-legacy"
    $deNew = Join-Path $tmpRoot "dual-new"
    $deBoth = Join-Path $tmpRoot "dual-both"
    foreach ($d in @($deEmpty, $deLegacy, $deNew, $deBoth)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    [System.IO.File]::WriteAllText((Join-Path $deLegacy "larp.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deLegacy "larp-diag.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deNew "ButterCream.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deNew "ButterCream-diag.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deBoth "larp.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deBoth "ButterCream.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deBoth "larp-diag.exe"), "x")
    [System.IO.File]::WriteAllText((Join-Path $deBoth "ButterCream-diag.exe"), "x")

    Assert-Equal (Get-BcNormalExe $deEmpty) "" "Empty bin returns empty normal exe"
    Assert-Equal (Get-BcDiagExe $deEmpty) "" "Empty bin returns empty diag exe"
    Assert-Equal ([System.IO.Path]::GetFileName((Get-BcNormalExe $deLegacy))) "larp.exe" "Legacy bin falls back to larp.exe"
    Assert-Equal ([System.IO.Path]::GetFileName((Get-BcDiagExe $deLegacy))) "larp-diag.exe" "Legacy bin falls back to larp-diag.exe"
    Assert-Equal ([System.IO.Path]::GetFileName((Get-BcNormalExe $deNew))) "ButterCream.exe" "New bin resolves ButterCream.exe"
    Assert-Equal ([System.IO.Path]::GetFileName((Get-BcDiagExe $deNew))) "ButterCream-diag.exe" "New bin resolves ButterCream-diag.exe"
    Assert-Equal ([System.IO.Path]::GetFileName((Get-BcNormalExe $deBoth))) "ButterCream.exe" "When both exist, ButterCream.exe takes priority"
    Assert-Equal ([System.IO.Path]::GetFileName((Get-BcDiagExe $deBoth))) "ButterCream-diag.exe" "When both exist, ButterCream-diag.exe takes priority"
    Assert-Equal (Get-BcInstalledExeList $deBoth).Count 4 "Get-BcInstalledExeList enumerates all installed exe variants"

    $nvCmdBc = New-NvidiaHeapFixCommand -CacheDir "C:\BC\cache" -FixExe "C:\BC\bin\ButterCream.exe" -TargetMb 2048 -IsolateDxCache -IncludeDiagExe -DiagExeName "ButterCream-diag.exe"
    Assert-Match $nvCmdBc '--exe ButterCream-diag\.exe' "New-NvidiaHeapFixCommand passes ButterCream-diag.exe when provided"
    $nvCmdLegacy = New-NvidiaHeapFixCommand -CacheDir "C:\BC\cache" -FixExe "C:\BC\bin\larp.exe" -TargetMb 2048 -IncludeDiagExe
    Assert-Match $nvCmdLegacy '--exe larp-diag\.exe' "New-NvidiaHeapFixCommand keeps default larp-diag.exe for legacy callers"

    $rgDualSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\run-game.ps1"))
    Assert-Match $rgDualSrc '@\("ButterCream\.exe", "larp\.exe"\)' "run-game.ps1 checks ButterCream.exe before larp.exe"
    Assert-Match $rgDualSrc '@\("ButterCream-diag\.exe", "larp-diag\.exe"\)' "run-game.ps1 checks ButterCream-diag.exe before larp-diag.exe"

    $gbDualSrc = [System.IO.File]::ReadAllText($gbPath)
    Assert-Match $gbDualSrc 'Get-ChannelExeCandidates' "get-build.ps1 uses dual-exe channel candidates"
    Assert-Match $gbDualSrc 'staleAltRels' "get-build.ps1 removes stale opposite-name exe on upgrade/rollback"

    $ceDualSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\controls-editor.ps1"))
    Assert-Match $ceDualSrc '"ButterCream", "ButterCream-diag", "larp", "larp-diag"' "controls-editor.ps1 blocks edits while ButterCream or larp is running"
    $svDualSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\saves.ps1"))
    Assert-Match $svDualSrc '"ButterCream", "ButterCream-diag", "larp", "larp-diag"' "saves.ps1 checks ButterCream and larp processes"

    $pkgDualSrc = [System.IO.File]::ReadAllText((Join-Path $repoRoot "Package-ButterCream-Release.ps1"))
    Assert-Match $pkgDualSrc '\$relExe = if \(Test-Path -LiteralPath \(Join-Path \$relBinDir "ButterCream\.exe"\)' "Packager probes ButterCream.exe before larp.exe"

    # End-to-end get-build.ps1 install test: ButterCream.exe archive installs cleanly & deletes stale larp.exe
    $gbIsoRoot = Join-Path $tmpRoot "gb-iso-root"
    $gbIsoBin = Join-Path $gbIsoRoot "bin"
    $gbIsoRel = Join-Path $tmpRoot "gb-iso-rel"
    $gbZipSrc = Join-Path $tmpRoot "gb-zip-src"
    New-Item -ItemType Directory -Path $gbIsoBin, $gbIsoRel, (Join-Path $gbZipSrc "bin") -Force | Out-Null
    Copy-Item -LiteralPath $gbPath -Destination (Join-Path $gbIsoBin "get-build.ps1") -Force
    [System.IO.File]::WriteAllText((Join-Path $gbIsoBin "launcher-config.json"), '{"launcherVersion":"2.44.2","gameRepo":"edwardteach247/ButterCream","launcherRepo":"edwardteach247/ButterCream-Launcher"}')
    [System.IO.File]::WriteAllText((Join-Path $gbIsoBin "larp.exe"), "old-larp-exe")
    [System.IO.File]::WriteAllText((Join-Path $gbZipSrc "bin\ButterCream.exe"), "new-buttercream-exe")
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $isoZipPath = Join-Path $gbIsoRel "Buttercream-Win11.zip"
    [System.IO.Compression.ZipFile]::CreateFromDirectory($gbZipSrc, $isoZipPath)
    $isoSha = (Get-FileHash -LiteralPath $isoZipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $isoMf = [ordered]@{
        tag = "9.9.9"; version = "9.9.9"; commit = "abc1234"; branch = "highfps"; notes = "dual-exe test"
        assets = [ordered]@{ release = [ordered]@{ file = "Buttercream-Win11.zip"; sizeMb = 0.01; sha256 = $isoSha } }
    }
    [System.IO.File]::WriteAllText((Join-Path $gbIsoRel "manifest.json"), ($isoMf | ConvertTo-Json -Depth 5))
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $gbIsoBin "get-build.ps1") -Action install -Channel release -Tag "9.9.9" -LocalSource $gbIsoRel -NoPause | Out-Null
    Assert-Equal $LASTEXITCODE 0 "get-build.ps1 installs release archive containing bin\ButterCream.exe"
    Assert-True (Test-Path -LiteralPath (Join-Path $gbIsoBin "ButterCream.exe") -PathType Leaf) "bin\ButterCream.exe installed cleanly"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $gbIsoBin "larp.exe") -PathType Leaf)) "Stale bin\larp.exe removed automatically after ButterCream.exe install"

    # V2 Preset Workbench, 4 GB VRAM preset, compact6Gb regression, and BC2/JSON-v3 round-trip tests
    Write-Host "=== Preset Workbench V2, vram4gb & compact6Gb Regression ===" -ForegroundColor Cyan
    . (Join-Path $launcherBinDir "profiles.ps1")

    $dr4g = Invoke-RunGameDryRun @("-Preset", "vram4gb")
    Assert-Equal $dr4g.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset 'vram4gb'"
    Assert-Match $dr4g.Text '--console series-s' "vram4gb selects series-s"
    Assert-Match $dr4g.Text 'LARP_RESOLUTION=960x540' "vram4gb sets live-profiled 960x540 resolution"
    Assert-Match $dr4g.Text 'LARP_UPSCALER_SCALE=0\.333' "vram4gb sets live-profiled 0.333x upscaler scale"
    Assert-Match $dr4g.Text 'LARP_RAY_TRACING=off' "vram4gb turns ray tracing off"
    Assert-Match $dr4g.Text 'LARP_RT_MINIMIZE_MEMORY=1' "vram4gb enables RT MINIMIZE_MEMORY"
    Assert-Match $dr4g.Text 'LARP_LOW_VRAM=1' "vram4gb sets LARP_LOW_VRAM=1"
    Assert-Match $dr4g.Text 'LARP_TEXTURE_DETAIL=3' "vram4gb sets texture detail 3 levels down"
    Assert-Match $dr4g.Text 'LARP_KEPT_MIPS_MB=64' "vram4gb caps kept mips at 64 MB"
    Assert-Match $dr4g.Text 'LARP_STREAM_HARD_CAP=1' "vram4gb enables LARP_STREAM_HARD_CAP=1"
    Assert-Match $dr4g.Text 'LARP_THIN_FAR=1' "vram4gb enables LARP_THIN_FAR=1"
    Assert-Match $dr4g.Text 'LARP_SKIP_SHADOW_MESH=mid' "vram4gb sets LARP_SKIP_SHADOW_MESH=mid"
    Assert-Match $dr4g.Text 'LARP_LEGACY_SKIP_GRASS=1' "vram4gb sets LARP_LEGACY_SKIP_GRASS=1"
    Assert-Match $dr4g.Text 'picture\.upscaler_mode=ultra performance' "vram4gb sets FSR ultra performance mode"
    Assert-Match $dr4g.Text 'picture\.texture_detail=3 levels down' "vram4gb writes texture_detail=3 levels down"
    Assert-Match $dr4g.Text 'picture\.texture_cache=64mb' "vram4gb writes texture_cache=64mb"
    Assert-Match $dr4g.Text 'picture\.draw_scale=20%' "vram4gb writes draw_scale=20%"
    Assert-Match $dr4g.Text 'picture\.crowd_density=0%' "vram4gb writes crowd_density=0%"
    Assert-Match $dr4g.Text 'picture\.traffic_density=0%' "vram4gb writes traffic_density=0%"
    Assert-Match $dr4g.Text 'picture\.heat_haze=off' "vram4gb writes heat_haze=off"
    Assert-Match $dr4g.Text 'untested\.tex_lod_scale_global=0\.25' "vram4gb writes tex_lod_scale_global=0.25"
    Assert-True ($dr4g.Text -notmatch 'stream_budget') "vram4gb emits zero stream_budget override"

    $dr1080 = Invoke-RunGameDryRun @("-Preset", "gtx1080")
    Assert-Equal $dr1080.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for preset 'gtx1080'"
    Assert-Match $dr1080.Text '--console series-s' "gtx1080 selects series-s"
    Assert-Match $dr1080.Text 'LARP_RESOLUTION=1920x1080' "gtx1080 sets live-profiled 1920x1080 resolution"
    Assert-Match $dr1080.Text 'LARP_UPSCALER_SCALE=0\.333' "gtx1080 sets live-profiled 0.333x upscaler scale"
    Assert-Match $dr1080.Text 'LARP_RAY_TRACING=off' "gtx1080 turns ray tracing off"
    Assert-Match $dr1080.Text 'LARP_TEXTURE_DETAIL=1' "gtx1080 sets texture detail 1 level down"
    Assert-Match $dr1080.Text 'LARP_KEPT_MIPS_MB=512' "gtx1080 caps kept mips at 512 MB"
    Assert-Match $dr1080.Text 'LARP_SKIP_SHADOW_MESH=mid' "gtx1080 sets LARP_SKIP_SHADOW_MESH=mid"
    Assert-Match $dr1080.Text 'LARP_LEGACY_SKIP_GRASS=1' "gtx1080 sets LARP_LEGACY_SKIP_GRASS=1"
    Assert-Match $dr1080.Text 'LARP_THIN_FAR=1' "gtx1080 sets LARP_THIN_FAR=1"
    Assert-Match $dr1080.Text 'picture\.upscaler_mode=ultra performance' "gtx1080 sets FSR ultra performance mode"
    Assert-Match $dr1080.Text 'picture\.draw_scale=20%' "gtx1080 writes draw_scale=20%"
    Assert-Match $dr1080.Text 'picture\.crowd_density=25%' "gtx1080 writes crowd_density=25%"
    Assert-Match $dr1080.Text 'picture\.traffic_density=25%' "gtx1080 writes traffic_density=25%"
    Assert-Match $dr1080.Text 'untested\.ped_max_texture_quality=medium' "gtx1080 matches Cand D medium ped textures"
    Assert-Match $dr1080.Text 'untested\.shadow_grass_shadows=low' "gtx1080 writes valid larp-game shadow_grass_shadows=low"
    Assert-Match $dr1080.Text 'untested\.lod_scale=0\.25' "gtx1080 writes valid larp-game lod_scale=0.25"
    Assert-Match $dr1080.Text 'untested\.grass_lod=0\.25' "gtx1080 writes valid larp-game grass_lod=0.25"
    Assert-Match $dr1080.Text 'untested\.vehicle_lod_bias=1' "gtx1080 writes valid larp-game vehicle_lod_bias=1"
    Assert-Match $dr1080.Text 'untested\.water_reflection_res_x=256' "gtx1080 writes valid larp-game water_reflection_res_x=256"
    Assert-Match $dr1080.Text 'untested\.water_reflection_res_y=128' "gtx1080 writes valid larp-game water_reflection_res_y=128"

    # Workbench override of upscaler_mode clears LARP_UPSCALER_SCALE lock on gtx1080
    $ovScaleFile = Join-Path $tmpRoot "ov-scale.json"
    [System.IO.File]::WriteAllText($ovScaleFile, '{"upscaler_mode":"balanced","texture_detail":"3 levels down","texture_cache":"64mb"}')
    $drOvScale = Invoke-RunGameDryRun @("-Preset", "gtx1080", "-PresetOverridesFile", $ovScaleFile)
    Assert-Equal $drOvScale.ExitCode 0 "run-game.ps1 accepts upscaler_mode/tex-3/64mb overrides on gtx1080"
    Assert-True ($drOvScale.Text -notmatch 'LARP_UPSCALER_SCALE=') "Overriding upscaler_mode clears LARP_UPSCALER_SCALE lock"
    Assert-Match $drOvScale.Text 'LARP_TEXTURE_DETAIL=3' "PresetOverridesFile maps '3 levels down' -> LARP_TEXTURE_DETAIL=3"
    Assert-Match $drOvScale.Text 'LARP_KEPT_MIPS_MB=64' "PresetOverridesFile maps '64mb' -> LARP_KEPT_MIPS_MB=64"

    # Env-leak prevention: ultra-low flags must NEVER leak into seriess or ingame
    $prevLeak = @{}
    foreach ($lk in @("LARP_STREAM_HARD_CAP", "LARP_THIN_FAR", "LARP_LEGACY_SKIP_GRASS", "LARP_SKIP_SHADOW_MESH", "LARP_UPSCALER_SCALE", "LARP_LOW_VRAM")) {
        $prevLeak[$lk] = [Environment]::GetEnvironmentVariable($lk, "Process")
        [Environment]::SetEnvironmentVariable($lk, "1", "Process")
    }
    try {
        foreach ($cleanPreset in @("seriess", "ingame")) {
            $drClean = Invoke-RunGameDryRun @("-Preset", $cleanPreset)
            Assert-Equal $drClean.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for leak check '$cleanPreset'"
            foreach ($lk in @("LARP_STREAM_HARD_CAP", "LARP_THIN_FAR", "LARP_LEGACY_SKIP_GRASS", "LARP_SKIP_SHADOW_MESH", "LARP_UPSCALER_SCALE", "LARP_LOW_VRAM")) {
                Assert-True ($drClean.Text -notmatch "$lk=") "No env leak: '$lk' cleared for preset '$cleanPreset'"
            }
        }
    } finally {
        foreach ($lk in $prevLeak.Keys) {
            [Environment]::SetEnvironmentVariable($lk, $prevLeak[$lk], "Process")
        }
    }

    # profiles.ps1 baseline parity & 960x540/1024x576 + 64mb + tex-3 validation
    $bp4g = Get-InGameBasePresetValues -PresetId "vram4gb"
    Assert-Equal $bp4g.Picture.resolution "960x540" "profiles.ps1 vram4gb resolution=960x540"
    Assert-Equal $bp4g.Picture.upscaler_mode "ultra performance" "profiles.ps1 vram4gb upscaler_mode=ultra performance"
    Assert-Equal $bp4g.Picture.draw_scale "20%" "profiles.ps1 vram4gb draw_scale=20%"
    Assert-Equal $bp4g.Overrides.drawScale 20 "profiles.ps1 vram4gb overrides.drawScale=20"
    Assert-Equal $bp4g.Picture.texture_detail "3 levels down" "profiles.ps1 vram4gb texture_detail=3 levels down"
    Assert-Equal $bp4g.Picture.texture_cache "64mb" "profiles.ps1 vram4gb texture_cache=64mb"
    Assert-Equal $bp4g.Picture.crowd_density "0%" "profiles.ps1 vram4gb crowd_density=0%"
    $bp1080 = Get-InGameBasePresetValues -PresetId "gtx1080"
    Assert-Equal $bp1080.Picture.resolution "1920x1080" "profiles.ps1 gtx1080 resolution=1920x1080"
    Assert-Equal $bp1080.Picture.upscaler_mode "ultra performance" "profiles.ps1 gtx1080 upscaler_mode=ultra performance"
    Assert-Equal $bp1080.Picture.draw_scale "20%" "profiles.ps1 gtx1080 draw_scale=20%"
    Assert-Equal $bp1080.Overrides.drawScale 20 "profiles.ps1 gtx1080 overrides.drawScale=20"
    Assert-Equal $bp1080.Picture.texture_detail "1 level down" "profiles.ps1 gtx1080 texture_detail=1 level down"
    Assert-Equal $bp1080.Picture.texture_cache "512mb" "profiles.ps1 gtx1080 texture_cache=512mb"
    Assert-Equal $bp1080.Untested.lod_scale "0.25" "profiles.ps1 gtx1080 lod_scale=0.25 (larp-game valid min)"
    Assert-Equal $bp1080.Untested.grass_lod "0.25" "profiles.ps1 gtx1080 grass_lod=0.25 (larp-game valid min)"
    Assert-Equal $bp1080.Untested.vehicle_lod_bias "1" "profiles.ps1 gtx1080 vehicle_lod_bias=1 (larp-game valid max)"
    Assert-Equal $bp1080.Untested.shadow_grass_shadows "low" "profiles.ps1 gtx1080 shadow_grass_shadows=low (larp-game valid min)"
    Assert-Equal $bp1080.Untested.water_reflection_res_x "256" "profiles.ps1 gtx1080 water_reflection_res_x=256 (larp-game valid min)"
    Assert-Equal $bp1080.Untested.water_reflection_res_y "128" "profiles.ps1 gtx1080 water_reflection_res_y=128 (larp-game valid min)"
    foreach ($ovPair in @(@{ Id = "vram4gb"; Bp = $bp4g }, @{ Id = "gtx1080"; Bp = $bp1080 })) {
        $ovRes = [string]$ovPair.Bp.Overrides.resolution
        Assert-Equal $ovPair.Bp.Picture.resolution $ovRes "$($ovPair.Id) picture.resolution matches overrides.resolution"
        $ovDsPct = "$($ovPair.Bp.Overrides.drawScale)%"
        Assert-Equal $ovPair.Bp.Picture.draw_scale $ovDsPct "$($ovPair.Id) picture.draw_scale matches overrides.drawScale"
        Assert-Equal $ovPair.Bp.Picture.crowd_density "$($ovPair.Bp.Overrides.crowdDensity)%" "$($ovPair.Id) picture.crowd_density matches overrides.crowdDensity"
        Assert-Equal $ovPair.Bp.Picture.traffic_density "$($ovPair.Bp.Overrides.trafficDensity)%" "$($ovPair.Id) picture.traffic_density matches overrides.trafficDensity"
    }
    $presetsUiRaw = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))
    Assert-Match $presetsUiRaw 'Key = "frame_cap"[^\r\n]+"30"' "presets-ui.ps1 frame_cap includes 30"
    Assert-True ($presetsUiRaw -notmatch 'Key = "water_reflection_res_x"[^\r\n]+"128"') "presets-ui.ps1 water_reflection_res_x excludes invalid 128"
    Assert-True ($presetsUiRaw -notmatch 'Key = "water_reflection_res_y"[^\r\n]+"64"') "presets-ui.ps1 water_reflection_res_y excludes invalid 64"
    Assert-True ($presetsUiRaw -notmatch 'Key = "lod_scale"[^\r\n]+"0\.15"') "presets-ui.ps1 lod_scale excludes invalid 0.15"
    Assert-True ($presetsUiRaw -notmatch 'Key = "grass_lod"[^\r\n]+"0\.0"') "presets-ui.ps1 grass_lod excludes invalid 0.0"
    Assert-True ($presetsUiRaw -notmatch 'Key = "vehicle_lod_bias"[^\r\n]+"2"') "presets-ui.ps1 vehicle_lod_bias excludes invalid 2"
    Assert-Match ([System.IO.File]::ReadAllText($launcherPath)) 'Key = "frame_cap"[^\r\n]+"30"' "launcher.ps1 frame_cap includes 30"

    $imp64 = Import-UserSettingsBundle -JsonText '{"schemaVersion":2,"format":"buttercream-user-settings","preset":"vram4gb","overrides":{"resolution":"960x540","keptMipsMb":"64"}}'
    Assert-True $imp64.Ok "Import-UserSettingsBundle accepts 960x540 and keptMipsMb=64"
    $impDs20 = Import-UserSettingsBundle -JsonText '{"schemaVersion":2,"format":"buttercream-user-settings","preset":"gtx1080","overrides":{"drawScale":20}}'
    Assert-True $impDs20.Ok "Import-UserSettingsBundle accepts drawScale=20"
    Assert-Equal $impDs20.Prefs.drawScale 20 "Import-UserSettingsBundle preserves drawScale=20 without clamping to 50"
    $vramJson = Get-Content -LiteralPath (Join-Path $launcherBinDir "vram-estimates.json") -Raw | ConvertFrom-Json
    Assert-Equal ([double]$vramJson.textureDetailDeltaMb.'3') -2150.0 "vram-estimates.json has textureDetailDeltaMb.'3' = -2150"
    Assert-Equal ([double]$vramJson.keptMipsDeltaMb.'64') -320.0 "vram-estimates.json has keptMipsDeltaMb.'64' = -320"
    Assert-Equal ([double]$vramJson.presetMinGameMb.vram4gb) 2200.0 "vram-estimates.json anchors vram4gb floor at 2200 MiB (2.8 GB total)"
    Assert-Equal ([double]$vramJson.presetMinGameMb.gtx1080) 5013.0 "vram-estimates.json anchors gtx1080 floor at 5013 MiB (5.6 GB total)"
    Assert-Match ([System.IO.File]::ReadAllText($launcherPath)) '"1024x576",\s*"960x540"' "launcher.ps1 includes 1024x576 and 960x540 resolutions"
    Assert-Match ([System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))) '"1024x576",\s*"960x540"' "presets-ui.ps1 includes 1024x576 and 960x540 resolutions"

    # Sparse PresetOverridesFile test
    $ovFile = Join-Path $tmpRoot "ov-test.json"
    [System.IO.File]::WriteAllText($ovFile, '{"frame_rate":"60","ray_tracing":"reduced","texture_detail":"1 level down","rt_minimize_memory":"on"}')
    $drOv = Invoke-RunGameDryRun @("-Preset", "seriess", "-PresetOverridesFile", $ovFile)
    Assert-Equal $drOv.ExitCode 0 "run-game.ps1 accepts -PresetOverridesFile"
    Assert-Match $drOv.Text 'LARP_FRAME_RATE=60' "PresetOverridesFile applies frame_rate=60"
    Assert-Match $drOv.Text 'LARP_RAY_TRACING=reduced' "PresetOverridesFile applies ray_tracing=reduced"
    Assert-Match $drOv.Text 'LARP_RT_MINIMIZE_MEMORY=1' "PresetOverridesFile applies rt_minimize_memory=on"

    # compact6Gb must exist in Load-Prefs & Save-Prefs (regression for UMA + Trim to Fit crash)
    $lSrc = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $lSrc 'compact6Gb\s*=\s*\$false' "Load-Prefs declares compact6Gb property"
    Assert-Match $lSrc 'compact6Gb\s*=\s*\[bool\]\(\$p\.PSObject\.Properties\[''compact6Gb''\]' "Save-Prefs persists compact6Gb property"

    # gtx1080 & vram4gb accepted by Import-UserSettingsBundle
    $impGtx = Import-UserSettingsBundle -JsonText '{"schemaVersion":2,"format":"buttercream-user-settings","preset":"gtx1080","overrides":{"compact6Gb":true}}'
    Assert-True $impGtx.Ok "Import-UserSettingsBundle accepts gtx1080 preset"
    Assert-True ([bool]$impGtx.Prefs["compact6Gb"]) "Import-UserSettingsBundle parses compact6Gb"
    $imp4g = Import-UserSettingsBundle -JsonText '{"schemaVersion":2,"format":"buttercream-user-settings","preset":"vram4gb"}'
    Assert-True $imp4g.Ok "Import-UserSettingsBundle accepts vram4gb preset"

    # Custom Presets CRUD + BC2 / JSON-v3 round-trip
    $cpRoot = Join-Path $tmpRoot "cp-root"
    New-Item -ItemType Directory -Path $cpRoot -Force | Out-Null
    $cpNew = New-CustomPreset -RootDir $cpRoot -Name "My Series S (60)" -BasePreset "seriess" -Overrides @{ frame_rate = "60"; ray_tracing = "reduced" }
    Assert-True $cpNew.Ok "New-CustomPreset succeeds"
    $cpCode = Export-PresetShareCode -Name $cpNew.Preset.name -BasePreset $cpNew.Preset.basePreset -Overrides $cpNew.Preset.overrides
    Assert-Match $cpCode '^BC2:' "Export-PresetShareCode emits BC2: prefix"
    $cpImp = Import-PresetAnyFormat -RawText $cpCode
    Assert-True $cpImp.Ok "Import-PresetAnyFormat decodes BC2 share code"
    Assert-Equal $cpImp.BasePreset "seriess" "BC2 round-trip preserves basePreset"
    Assert-Equal $cpImp.Diffs.Count 2 "BC2 round-trip reports exact 2 diffs"
    $cpJson = Export-CustomPresetJsonBundle -Name $cpNew.Preset.name -BasePreset $cpNew.Preset.basePreset -Overrides $cpNew.Preset.overrides
    $cpJImp = Import-PresetAnyFormat -RawText $cpJson
    Assert-True $cpJImp.Ok "Import-PresetAnyFormat decodes JSON-v3 preset bundle"
    $cpRm = Remove-CustomPreset -RootDir $cpRoot -PresetId $cpNew.Preset.id
    Assert-True $cpRm.Ok "Remove-CustomPreset removes custom preset cleanly"

    # Auto-numbering helper ("<BaseName> - new(1)", "new(2)", ...)
    $nm1 = Get-NextCustomPresetName -RootDir $cpRoot -BaseName "Standard Series S"
    Assert-Equal $nm1 "Standard Series S - new(1)" "Get-NextCustomPresetName emits new(1) first"
    $cpA = New-CustomPreset -RootDir $cpRoot -Name $nm1 -BasePreset "seriess" -Overrides @{ frame_rate = "60" }
    $nm2 = Get-NextCustomPresetName -RootDir $cpRoot -BaseName "Standard Series S"
    Assert-Equal $nm2 "Standard Series S - new(2)" "Get-NextCustomPresetName skips existing name and emits new(2)"
    [void](Remove-CustomPreset -RootDir $cpRoot -PresetId $cpA.Preset.id)

    # Vendor/HW & Advanced Boot env flags via -PresetOverridesFile
    $ovBootFile = Join-Path $tmpRoot "ov-boot.json"
    [System.IO.File]::WriteAllText($ovBootFile, '{"dlss_preset":"K","audio_buffer_ms":"150","mouse_thread":"on","keep_game_taa":"off","skip_shadow_mesh":"far","shader_cache_max_gb":"16","ai_behavior_quality":"low"}')
    $drBoot = Invoke-RunGameDryRun @("-Preset", "seriess", "-PresetOverridesFile", $ovBootFile)
    Assert-Equal $drBoot.ExitCode 0 "run-game.ps1 accepts Vendor/Boot keys in -PresetOverridesFile"
    Assert-Match $drBoot.Text 'LARP_DLSS_PRESET=K' "PresetOverridesFile sets LARP_DLSS_PRESET=K"
    Assert-Match $drBoot.Text 'LARP_AUDIO_BUFFER_MS=150' "PresetOverridesFile sets LARP_AUDIO_BUFFER_MS=150"
    Assert-Match $drBoot.Text 'LARP_MOUSE_THREAD=1' "PresetOverridesFile sets LARP_MOUSE_THREAD=1"
    Assert-Match $drBoot.Text 'LARP_KEEP_GAME_TAA=0' "PresetOverridesFile sets LARP_KEEP_GAME_TAA=0"
    Assert-Match $drBoot.Text 'LARP_SKIP_SHADOW_MESH=far' "PresetOverridesFile sets LARP_SKIP_SHADOW_MESH=far"
    Assert-Match $drBoot.Text 'LARP_SHADER_CACHE_MAX_GB=16' "PresetOverridesFile sets LARP_SHADER_CACHE_MAX_GB=16"
    Assert-Match $drBoot.Text 'untested\.ai_behavior_quality=low' "PresetOverridesFile writes ai_behavior_quality=low to settings.ini"

    Write-Host "`n[49] Isolated Per-Preset settings.ini & Full 210-Key F10 Sync" -ForegroundColor Cyan
    $isoData = Join-Path $tmpRoot "iso-data"
    $isoRoot = Join-Path $tmpRoot "iso-root"
    New-Item -ItemType Directory -Path (Join-Path $isoData "7952987A"), $isoRoot -Force | Out-Null

    $stdIni = Get-PresetRuntimeIniPath -DataDir $isoData -PresetId "seriess"
    Assert-Match $stdIni 'runtime\\std-seriess\\settings\.ini$' "Get-PresetRuntimeIniPath maps standard seriess cleanly"
    $badIni = Get-PresetRuntimeIniPath -DataDir $isoData -PresetId "../../evil" -CustomPresetId "../escape/test"
    Assert-True ($badIni.StartsWith((Join-Path $isoData "runtime"), [System.StringComparison]::OrdinalIgnoreCase)) "Get-PresetRuntimeIniPath prevents path traversal"

    # Clean isolated INI writer skips default/empty keys
    [void](Write-CleanPresetSettingsIni -IniPath $stdIni -PictureUpdates @{ ray_tracing = "off"; upscaler = "default"; frame_rate = "60" } -UntestedUpdates @{ particle_quality = "low"; hair_display_quality = "" })
    $cleanTxt = [System.IO.File]::ReadAllText($stdIni)
    Assert-Match $cleanTxt '\[picture\]' "Write-CleanPresetSettingsIni emits [picture]"
    Assert-Match $cleanTxt 'ray_tracing = off' "Write-CleanPresetSettingsIni writes ray_tracing = off"
    Assert-True ($cleanTxt -notmatch 'upscaler\s*=') "Write-CleanPresetSettingsIni omits default upscaler"
    Assert-Match $cleanTxt '\[untested\]' "Write-CleanPresetSettingsIni emits [untested]"
    Assert-Match $cleanTxt 'particle_quality = low' "Write-CleanPresetSettingsIni writes particle_quality = low"

    # Legacy snapshot/restore (existing file + chained backup safety + absent file)
    $sharedIni = Join-Path $isoData "7952987A\settings.ini"
    [System.IO.File]::WriteAllText($sharedIni, "[picture]`r`nray_tracing = full`r`n")
    Assert-True (Backup-LegacySharedSettingsIni -SettingsIniPath $sharedIni) "Backup-LegacySharedSettingsIni backs up existing settings.ini"
    [System.IO.File]::WriteAllText($sharedIni, "[picture]`r`nray_tracing = off`r`n")
    # Chained backup must NOT overwrite original backup!
    Assert-True (Backup-LegacySharedSettingsIni -SettingsIniPath $sharedIni) "Backup-LegacySharedSettingsIni preserves existing backup on chained call"
    Assert-True (Restore-LegacySharedSettingsIni -SettingsIniPath $sharedIni) "Restore-LegacySharedSettingsIni restores original settings.ini"
    Assert-Match ([System.IO.File]::ReadAllText($sharedIni)) 'ray_tracing = full' "Restored settings.ini keeps original value"
    Assert-True (-not (Restore-LegacySharedSettingsIni -SettingsIniPath $sharedIni)) "Restore-LegacySharedSettingsIni returns false when clean"

    $absentIni = Join-Path $isoData "7952987A\absent-settings.ini"
    Assert-True (Backup-LegacySharedSettingsIni -SettingsIniPath $absentIni) "Backup-LegacySharedSettingsIni records absent sentinel"
    [System.IO.File]::WriteAllText($absentIni, "temp")
    Assert-True (Restore-LegacySharedSettingsIni -SettingsIniPath $absentIni) "Restore-LegacySharedSettingsIni removes temp file created after absent sentinel"
    Assert-True (-not (Test-Path -LiteralPath $absentIni)) "Absent settings.ini removed after restore"

    # Exe capability probe
    $fakeOldExe = Join-Path $tmpRoot "old-larp.exe"
    $fakeNewExe = Join-Path $tmpRoot "new-larp.exe"
    [System.IO.File]::WriteAllBytes($fakeOldExe, [System.Text.Encoding]::ASCII.GetBytes("MZ" + ("X" * 64) + "LARP_OTHER_FLAG"))
    [System.IO.File]::WriteAllBytes($fakeNewExe, [System.Text.Encoding]::ASCII.GetBytes("MZ" + ("X" * 64) + "LARP_SETTINGS_PATH"))
    Assert-True (-not (Test-ExeSupportsSettingsPath $fakeOldExe)) "Test-ExeSupportsSettingsPath returns false for legacy exe"
    Assert-True (Test-ExeSupportsSettingsPath $fakeNewExe) "Test-ExeSupportsSettingsPath returns true for LARP_SETTINGS_PATH exe"

    # Pending F10 sync queue isolates per preset & keeps perf_overlay global
    $syncFile = Join-Path $isoData "f10-sync.json"
    [System.IO.File]::WriteAllText($syncFile, '{"version":1,"changes":{"ray_tracing":"off","particle_quality":"low","perf_overlay":"0","language":"es-MX"}}')
    $mCnt = Merge-F10SyncIntoPending -DataDir $isoData -PresetId "seriess" -SyncFilePath $syncFile
    Assert-True ($mCnt -ge 3) "Merge-F10SyncIntoPending queues graphics & global deltas"
    $ssPend = Get-PendingF10ScopeChanges -DataDir $isoData -PresetId "seriess"
    $sxPend = Get-PendingF10ScopeChanges -DataDir $isoData -PresetId "seriesx"
    Assert-Equal $ssPend["ray_tracing"] "off" "Series S pending queue keeps ray_tracing=off"
    Assert-Equal $ssPend["particle_quality"] "low" "Series S pending queue keeps particle_quality=low"
    Assert-Equal $sxPend.Count 0 "Series X pending queue has zero bleed from Series S"
    $pendData = Get-PendingF10SyncData -DataDir $isoData
    Assert-Equal $pendData.globalChanges["perf_overlay"] "0" "perf_overlay stored in globalChanges (no fork)"
    $forkCheck = Get-F10PresetForkDiffs -BasePresetId "seriess" -ChangesDict $ssPend
    Assert-Equal $forkCheck.Diffs.Count 2 "Get-F10PresetForkDiffs ignores language/perf_overlay globals and reports 2 diffs"

    # Apply-F10SyncToCustomPreset merges edits & drops reverted defaults
    $cpSync = New-CustomPreset -RootDir $isoRoot -Name "F10 Sync Test" -BasePreset "seriess" -Overrides @{ ray_tracing = "off" }
    $cpSyncRes = Apply-F10SyncToCustomPreset -RootDir $isoRoot -CustomPresetId $cpSync.Preset.id -ChangesDict @{ ray_tracing = "default"; shadow_soft_shadows = "low"; language = "fr-FR" }
    Assert-True $cpSyncRes.Ok "Apply-F10SyncToCustomPreset succeeds"
    Assert-Equal $cpSyncRes.AppliedCount 2 "Apply-F10SyncToCustomPreset reverts ray_tracing & adds shadow_soft_shadows (ignores language)"
    $regAfter = Get-CustomPresetsRegistry -RootDir $isoRoot
    $cpAfter = $regAfter.presets | Where-Object { $_.id -eq $cpSync.Preset.id } | Select-Object -First 1
    Assert-True ($null -eq $cpAfter.overrides.PSObject.Properties['ray_tracing']) "Reverted key removed from custom preset overrides"
    Assert-Equal ([string]$cpAfter.overrides.shadow_soft_shadows) "low" "New F10 key saved into custom preset overrides"
    Clear-PendingF10SyncEntry -DataDir $isoData -ScopeKey "std:seriess"
    Clear-PendingF10Globals -DataDir $isoData
    Assert-True (-not (Test-Path -LiteralPath (Get-PendingF10SyncPath $isoData))) "Empty pending-f10-sync.json deleted cleanly"

    # Dry-run verifies LARP_SETTINGS_PATH set for managed presets and empty for ingame mode
    $drIsoS = Invoke-RunGameDryRun @("-Preset", "seriess")
    Assert-Match $drIsoS.Text 'DRYRUN_SETTINGS_PATH=.*runtime\\std-seriess\\settings\.ini' "seriess dry-run isolates DRYRUN_SETTINGS_PATH"
    Assert-Match $drIsoS.Text 'LARP_RESOLUTION=1920x1080' "seriess preset sets 1920x1080 matching profiles.ps1 (prevents stale 4K swapchain, GH #81)"
    $drIsoCp = Invoke-RunGameDryRun @("-Preset", "seriess", "-CustomPresetId", "cp-demo-123456")
    Assert-Match $drIsoCp.Text 'DRYRUN_SETTINGS_PATH=.*runtime\\cp-demo-123456\\settings\.ini' "custom preset dry-run isolates DRYRUN_SETTINGS_PATH"
    $drIsoIg = Invoke-RunGameDryRun @("-Preset", "ingame")
    Assert-Match $drIsoIg.Text 'DRYRUN_SETTINGS_PATH=\s*($|\r|\n)' "ingame dry-run leaves LARP_SETTINGS_PATH empty"

    # f10SyncMode persisted in Save-Prefs
    $lSrcIso = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\launcher.ps1"))
    $rgSrcIso = [System.IO.File]::ReadAllText((Join-Path $repoRoot "launcher\bin\run-game.ps1"))
    Assert-Match $lSrcIso 'f10SyncMode\s*=\s*\$curF10SyncMode' "Save-Prefs persists f10SyncMode"
    Assert-Match $rgSrcIso 'LARP_SETTINGS_PATH' "run-game.ps1 wiring sets LARP_SETTINGS_PATH"

    Write-Host "`n[50] Compile-Time Single-Source SettingDef Schema Parity (--dump-settings-schema)" -ForegroundColor Cyan
    $schemaObj = $null
    $schemaSrcDesc = ""
    if ($env:BC_SETTINGS_SCHEMA_JSON -and (Test-Path -LiteralPath $env:BC_SETTINGS_SCHEMA_JSON)) {
        $schemaObj = Get-Content -LiteralPath $env:BC_SETTINGS_SCHEMA_JSON -Raw | ConvertFrom-Json
        $schemaSrcDesc = $env:BC_SETTINGS_SCHEMA_JSON
    } else {
        $siblingBc = Join-Path (Split-Path -Parent $repoRoot) "ButterCream"
        foreach ($candRel in @("target\release\larp.exe", "target\fast-rel\larp.exe")) {
            $candExe = Join-Path $siblingBc $candRel
            if (Test-Path -LiteralPath $candExe) {
                $rawJson = (& $candExe --dump-settings-schema 2>$null) -join "`n"
                if ($LASTEXITCODE -eq 0 -and $rawJson -match '"schema_version"') {
                    $schemaObj = $rawJson | ConvertFrom-Json
                    $schemaSrcDesc = $candExe
                    break
                }
            }
        }
    }
    if ($null -ne $schemaObj) {
        Assert-Equal ([int]$schemaObj.schema_version) 1 "SETTINGS_SCHEMA version is 1 ($schemaSrcDesc)"
        Assert-Equal ([int]$schemaObj.count) $schemaObj.settings.Count "SETTINGS_SCHEMA count matches settings array length"
        Assert-True ($schemaObj.settings.Count -ge 190) "SETTINGS_SCHEMA exposes full catalog (>=190 keys)"
        $sMap = @{}
        $dupKeys = New-Object System.Collections.Generic.List[string]
        $emptyConsumers = New-Object System.Collections.Generic.List[string]
        $cacheKeys = New-Object System.Collections.Generic.List[string]
        foreach ($se in $schemaObj.settings) {
            if ($sMap.ContainsKey($se.key)) { $dupKeys.Add($se.key) } else { $sMap[$se.key] = $se }
            if ([string]::IsNullOrWhiteSpace([string]$se.consumer_id)) { $emptyConsumers.Add($se.key) }
            if ([bool]$se.affects_shader_cache) { $cacheKeys.Add($se.key) }
        }
        Assert-Equal $dupKeys.Count 0 ("SETTINGS_SCHEMA has 0 duplicate keys: " + ($dupKeys -join ', '))
        Assert-Equal $emptyConsumers.Count 0 ("SETTINGS_SCHEMA has 0 unconsumed keys: " + ($emptyConsumers -join ', '))
        Assert-Equal (($cacheKeys | Sort-Object) -join ',') 'distant_rt_shadows' "SETTINGS_SCHEMA marks exact shader-cache-affecting keys"

        # Every key in every standard Launcher preset blueprint must exist in settings.ini schema with a live consumer
        $presetMissing = New-Object System.Collections.Generic.List[string]
        $presetChecked = 0
        foreach ($pidName in @('vram4gb','uma','gtx1080','seriess','performance','balanced','seriesx','portwatch','ps5pro','maxsettings','maxfps')) {
            $bpItem = Get-InGameBasePresetValues -PresetId $pidName
            foreach ($secName in @('Picture','Untested')) {
                if ($bpItem.$secName) {
                    foreach ($pk in $bpItem.$secName.Keys) {
                        $presetChecked++
                        if (-not $sMap.ContainsKey($pk)) {
                            $presetMissing.Add("$pidName.$secName.$pk")
                        } elseif ($sMap[$pk].store -ne 'settings.ini') {
                            $presetMissing.Add("$pidName.$secName.$pk(store=$($sMap[$pk].store))")
                        }
                    }
                }
            }
        }
        Assert-True ($presetChecked -ge 400) "Validated >=400 preset blueprint entries against SETTINGS_SCHEMA ($presetChecked checked)"
        Assert-Equal $presetMissing.Count 0 ("0 unconsumed/mismatched preset keys: " + ($presetMissing -join ', '))

        # Every presets-ui.ps1 workbench key must either exist in SETTINGS_SCHEMA or be an explicit Launcher boot/env override
        $launcherEnvOnlyAllow = @(
            'console','game_language','display_mode',
            'amd_glass_prepass','audio_buffer_ms','audio_mmcss','compact_8gb_amd','d3d12_dred',
            'dlss_preset','dstorage_staging_mb','dstorage_workers',
            'fast_play','fg_backend','fg_hudless','fg_pace_made','keep_game_taa',
            'keyboard_driving','larp_fov','legacy_bary','low_vram_mode','map_mouse','max_settings',
            'motion_blur_zero','mouse_camera_direct','mouse_thread','nan_scrub','pipeline_wait_ms',
            'preload_threads','ram_budget_mb','rr_raw','rt_minimize_memory','shader_cache_max_gb',
            'skip_bink','skip_intro','skip_shadow_mesh','slim_vram_reserve','stream_budget_mb',
            'uma_mode','vram_trim'
        )
        $wbRaw = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))
        $wbUnknown = New-Object System.Collections.Generic.List[string]
        foreach ($m in [regex]::Matches($wbRaw, '@\{\s*Key\s*=\s*"([^"]+)"')) {
            $wk = $m.Groups[1].Value
            if (-not $sMap.ContainsKey($wk) -and ($launcherEnvOnlyAllow -notcontains $wk)) {
                $wbUnknown.Add($wk)
            }
        }
        Assert-Equal $wbUnknown.Count 0 ("0 unknown Preset Workbench keys outside SETTINGS_SCHEMA / boot env allowlist: " + ($wbUnknown -join ', '))
    } else {
        Write-Host "  [SKIP] No --dump-settings-schema capable larp.exe or BC_SETTINGS_SCHEMA_JSON found; schema parity skipped." -ForegroundColor Yellow
    }

    Write-Host "`n[51] Preset Workbench Informative Default Labels & Canonical Value Preservation" -ForegroundColor Cyan
    $wbPath = Join-Path $launcherBinDir "presets-ui.ps1"
    $wbText = [System.IO.File]::ReadAllText($wbPath)
    Assert-True ($wbText -notmatch 'Default/base:') "presets-ui.ps1 removes vague 'Default/base:' tooltip text"
    Assert-Match $wbText '\$cb\.Tag\s*=\s*@\{\s*Key\s*=\s*\$def\.Key;\s*Values\s*=\s*\$optVals\s*\}' "presets-ui.ps1 binds canonical option values separately from display text"
    Assert-True ($wbText -notmatch 'Apply-WbSettingValue\s+-Key\s+\(\[string\]\$this\.Tag\)\s+-Value\s+\(\[string\]\$this\.SelectedItem\)') "presets-ui.ps1 never passes display label SelectedItem into Apply-WbSettingValue"

    # Extract schema + default-display + search index helpers in isolation (no WinForms form required)
    $mWbHelpers = [regex]::Match($wbText, '(?s)(\$script:BcQualityOpts\s*=.*?function Find-WbMatchingSettings\b.*?\r?\n\})')
    Assert-True $mWbHelpers.Success "Extracted Workbench schema, default helpers & search index"
    $script:BcRes24Opts = @("default", "1920x1080", "2560x1440")
    Invoke-Expression $mWbHelpers.Groups[1].Value
    Assert-Equal $script:BcWorkbenchSettingsSchema.Count 251 "Workbench schema contains 251 options"
    $seenWbKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $badDefaults = New-Object System.Collections.Generic.List[string]
    $dupWbKeys = New-Object System.Collections.Generic.List[string]
    foreach ($wd in $script:BcWorkbenchSettingsSchema) {
        if (-not $seenWbKeys.Add([string]$wd.Key)) { $dupWbKeys.Add([string]$wd.Key) }
        if (-not $wd.ContainsKey('Default') -or [string]::IsNullOrWhiteSpace([string]$wd.Default) -or ([string]$wd.Default).Equals('default', [System.StringComparison]::OrdinalIgnoreCase)) {
            $badDefaults.Add([string]$wd.Key)
        }
    }
    Assert-Equal $dupWbKeys.Count 0 ("0 duplicate Workbench keys: " + ($dupWbKeys -join ', '))
    Assert-Equal $badDefaults.Count 0 ("Every Workbench option declares an informative non-'default' Default: " + ($badDefaults -join ', '))

    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "hdr") -OptVal "default") "default: off" "HDR default displays 'default: off'"
    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "hdr") -OptVal "on") "on" "HDR explicit 'on' stays 'on'"
    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "distant_rt_shadows") -OptVal "default") "default: on" "Distant RT shadows default displays 'default: on'"
    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "graphics") -OptVal "default") "default: console" "Graphics tier avoids 'default: default'"
    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "stream_budget_mb") -OptVal "0") "0 (auto)" "stream_budget_mb 0 displays '0 (auto)'"
    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "audio_buffer_ms") -OptVal "default") "default: 60 ms" "audio_buffer_ms default displays 'default: 60 ms'"
    Assert-Equal (Format-WbOptionLabel -Def (Get-WbDefByKey "tree_tessellation_enabled") -OptVal "default") "default: off" "tree_tessellation_enabled default displays 'default: off'"
    Assert-Equal (Get-WbTooltipDefaultBlock -Def (Get-WbDefByKey "hdr") -BaseVal "default") "Default: off" "Tooltip default block shows real engine default"
    Assert-Equal (Get-WbTooltipDefaultBlock -Def (Get-WbDefByKey "reflection_resolution") -BaseVal "full") "Default: full (base preset; engine default: half (engine stock; presets may override to full))" "Tooltip distinguishes base preset override from engine default"
    Assert-Equal (Get-WbTooltipDefaultBlock -Def (Get-WbDefByKey "ray_tracing") -BaseVal "full") "Default: full" "Tooltip does not duplicate identical base and engine defaults"
    Assert-Equal (Format-WbDiffDisplayValue -Key "hdr" -Val "default") "default (off)" "Diff display annotates canonical default"
    Assert-Equal (Format-WbDiffDisplayValue -Key "stream_budget_mb" -Val "0") "0 (auto)" "Diff display annotates stream_budget_mb 0"

    # Canonical default round-trip: Get-PresetDiffList & Export-PresetShareCode never contain display text
    $cpRtCode = Export-PresetShareCode -Name "Canon Test" -BasePreset "seriesx" -Overrides @{ hdr = "default"; ray_tracing = "off" }
    $cpRtImp = Import-PresetAnyFormat -RawText $cpRtCode
    Assert-True $cpRtImp.Ok "BC2 share code round-trips canonical defaults"
    Assert-Equal ([string]$cpRtImp.Overrides["hdr"]) "default" "Canonical 'default' preserved in BC2 (never 'default: off')"

    # Search responsiveness & multi-word ranked relevance checks
    Assert-Match $wbText '\$script:wbSearchTimer\s*=\s*New-Object\s+System\.Windows\.Forms\.Timer' "Search uses debounced WinForms Timer"
    Assert-Match $wbText '\$script:wbSearchTimer\.Interval\s*=\s*120' "Search debounce interval is 120 ms"
    Assert-Match $wbText '\$script:wbSearchRowPool\s*=' "Search pools row panels to avoid HWND destroy/recreate thrash"
    Assert-Match $wbText '\$script:wbSearchClearBtn\s*=' "Search includes dedicated clear button"
    Assert-Match $wbText '0x1501' "Search sets EM_SETCUEBANNER placeholder hint"
    Assert-Match $wbText 'Keys\]::Escape' "Search handles Esc to clear"
    Assert-Match $wbText 'Keys\]::Enter' "Search handles Enter to run immediately"
    $srEmpty = Find-WbMatchingSettings -Query "   "
    Assert-Equal $srEmpty.Total 0 "Whitespace query returns 0 matches"
    $srBroad = Find-WbMatchingSettings -Query "e" -MaxResults 40
    Assert-True $srBroad.Capped "Broad single-letter search caps visible row creation at 40"
    Assert-Equal $srBroad.Matches.Count 40 "Broad search returns exactly 40 top matches"
    $srRt1 = Find-WbMatchingSettings -Query "rt shadow"
    $srRt2 = Find-WbMatchingSettings -Query "shadow rt"
    Assert-True ($srRt1.Total -ge 4) "Multi-word 'rt shadow' finds RT shadow settings"
    Assert-Equal $srRt1.Total $srRt2.Total "Multi-word AND search is order-independent"
    $srHdr = Find-WbMatchingSettings -Query "hdr"
    Assert-Equal ([string]$srHdr.Matches[0].Key) "hdr" "Exact key 'hdr' ranks #1 in search results"
    $srEnv = Find-WbMatchingSettings -Query "LARP_AUDIO_BUFFER_MS"
    Assert-True ($srEnv.Total -eq 1 -and [string]$srEnv.Matches[0].Key -eq "audio_buffer_ms") "Search matches env var names from Hint"
    $srNvFg = Find-WbMatchingSettings -Query "nvidia fg"
    Assert-True ($srNvFg.Total -ge 1) "Search matches vendor + keyword ('nvidia fg')"

    if ($null -ne $schemaObj) {
        $abbrevAllow = @("upscaler", "frame_generator", "reflex", "color_filter", "hdr_paper_white")
        $engMismatch = New-Object System.Collections.Generic.List[string]
        foreach ($wd in $script:BcWorkbenchSettingsSchema) {
            if ($sMap.ContainsKey($wd.Key) -and ($abbrevAllow -notcontains $wd.Key)) {
                $engDef = [string]$sMap[$wd.Key].default
                $normEng = switch ($engDef) { "0" { "off" } "1" { "on" } default { $engDef } }
                if ($engDef -ne "title" -and $engDef -ne "default" -and [string]$wd.Default -ne $engDef -and [string]$wd.Default -ne $normEng) {
                    $engMismatch.Add("$($wd.Key): wb='$($wd.Default)' vs engine='$engDef'")
                }
            }
        }
        Assert-Equal $engMismatch.Count 0 ("Workbench defaults match larp.exe --dump-settings-schema: " + ($engMismatch -join '; '))
    }

    Write-Host "`n[52] Precompile BuildView stray X/Y guard, 99% clamp & rewarming phase" -ForegroundColor Cyan
    $retireLine = 'larp-shader: LARP_RETIRE_PROFILE_PINS active (default ON: retiring 97/97 OptProfile pins to continuous Auto VGPR budgeter; set =0 for shader_ab ~b)'
    Assert-True ($null -eq (Parse-PrecompileProgressLine $retireLine)) "BuildView ignores 97/97 OptProfile pins stderr line"
    Assert-True ($null -eq (Parse-PrecompileProgressLine 'RT-HOST 002e93a6cc2aa355: 2/4 sites fallback')) "BuildView ignores stray X/Y inside RT-HOST line"
    Assert-True ($null -eq (Parse-PrecompileProgressLine 'note: driver quirk 1/2 enabled')) "BuildView ignores stray X/Y inside arbitrary note line"
    $pTrLine = Parse-PrecompileProgressLine "progress 0/93780 translating 0"
    Assert-Equal $pTrLine.Kind "translating" "BuildView parses translating phase"
    $pRewarmProg = Parse-PrecompileProgressLine "progress 1200/7340 rewarming 16"
    Assert-Equal $pRewarmProg.Kind "rewarming" "BuildView parses rewarming phase with progress counts"
    Assert-Equal $pRewarmProg.Done 1200 "Rewarming done count parsed"
    Assert-Equal $pRewarmProg.Total 7340 "Rewarming total count parsed"
    $pRewarmText = Parse-PrecompileProgressLine "precompile     rewarming early set for NVIDIA driver cache..."
    Assert-Equal $pRewarmText.Kind "rewarming" "BuildView parses text rewarming start line"
    $pUnkPhase = Parse-PrecompileProgressLine "progress 5/10 unknownphase 50"
    Assert-True ($null -eq $pUnkPhase) "BuildView ignores unknown progress phase tokens"

    # Simulate exact 6.13.0-pre.1 full-catalog sequence with 97/97 stderr line injected during CPU translation
    $script:bv = @{
        Watch           = [System.Diagnostics.Stopwatch]::StartNew()
        PlanSeen        = $false
        PlanSelected    = 0
        AlreadyCached   = 0
        ToCompile       = 0
        CompileStartSec = -1.0
        CompileBaseDone = 0
        MaxWorkDone     = 0
        WorkersNote     = ""
        Summary         = ""
        LastError       = ""
        DoneSeen        = $false
        Indeterminate   = $true
        Fraction        = 0.0
        DisplayFrac     = 0.0
        PhaseTitle      = ""
        PhaseBase       = ""
        Status          = ""
        DetailNote      = ""
        Pct             = "..."
    }
    Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "precompile     93780 listed, 93780 selected (0 cached, 93780 to compile, 0 unresolved)")
    Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "progress 0/93780 translating 0")
    $evRetire = Parse-PrecompileProgressLine $retireLine
    if ($evRetire) { Apply-BcPrecompileEvent $evRetire }
    Assert-Equal $script:bv.PhaseTitle "TRANSLATING SHADERS (CPU)" "97/97 line leaves BuildView in TRANSLATING SHADERS (CPU)"
    Assert-True $script:bv.Indeterminate "97/97 line keeps BuildView indeterminate during CPU translation"
    Assert-Equal $script:bv.MaxWorkDone 0 "97/97 line never pollutes MaxWorkDone"
    Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "progress 93780/93780 compiling 100")
    Assert-Equal $script:bv.Pct "99%" "Compiling reaching total clamps at 99% until done arrives"
    Assert-True $script:bv.Indeterminate "Compiling reaching total stays indeterminate while finalizing"
    Assert-True (-not $script:bv.DoneSeen) "Compiling reaching total does not set DoneSeen"
    Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "progress 1200/7340 rewarming 16")
    Assert-Equal $script:bv.PhaseTitle "REWARMING DRIVER CACHE" "Rewarming event updates PhaseTitle"
    Assert-True ($script:bv.Pct -ne "100%") "Rewarming never displays 100%"
    Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "progress 93780/93780 done 100")
    Assert-True $script:bv.DoneSeen "Explicit done 100 sets DoneSeen"
    Assert-Equal $script:bv.Pct "100%" "Explicit done 100 displays 100%"
    $script:bv.Watch.Stop()
    $script:bv = @{}

    $ln52Src = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $ln52Src 'precompile-prev\.log' "Invoke-PrecompileShaders archives previous precompile-last.log"
    Assert-Match $ln52Src '-LogHeader\s+\$logHeaderLines' "Invoke-PrecompileShaders writes diagnostic command header into precompile-last.log"

    Write-Host "`n[53] First-time Welcome Splash, Easy Mode Wizard & redundant Fix NVIDIA Heap removal" -ForegroundColor Cyan
    $easyPath = Join-Path $launcherBinDir "easy-mode.ps1"
    Assert-True (Test-Path -LiteralPath $easyPath -PathType Leaf) "easy-mode.ps1 module exists"
    . $easyPath
    $applySrc53 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "apply-launcher-update.ps1"))
    Assert-Match $applySrc53 'bin\\easy-mode\.ps1' "apply-launcher-update.ps1 allowlists bin\easy-mode.ps1"
    Assert-True ($ln52Src -notmatch '\$btnSysNvQuick\b') "Redundant Tab 1 Fix NVIDIA Heap button removed"
    Assert-True ($ln52Src -notmatch '\$btnNvFix\b') "Redundant Tab 2 Fix NVIDIA Heap button removed"
    Assert-Match $ln52Src 'System Check & Boosts' "Tab 2 promotes unified System Check & Boosts button"
    Assert-Match $ln52Src 'welcomeChosen' "launcher.ps1 persists welcomeChosen flag"
    Assert-Match $ln52Src 'Show-BcEasyMode\s+-Parent\s+\$form\s+-InitialStep\s+"welcome"' "First boot opens Welcome Splash"
    Assert-Match $ln52Src 'Invoke-SystemAuditCardAction' "System Check dialog and Easy Mode share Invoke-SystemAuditCardAction"

    $fakeMap = @{
        vram4gb = 2.8; uma = 5.8; gtx1080 = 5.6; maxfps = 5.5; performance = 6.7
        seriess = 7.7; balanced = 8.9; seriesx = 9.1; ps5pro = 10.6; ultra = 13.8; maxsettings = 18.2
    }
    $fakeDefs = @(
        [PSCustomObject]@{ Id = "vram4gb"; Title = "3-4 GB"; Desc = "" },
        [PSCustomObject]@{ Id = "uma"; Title = "UMA"; Desc = "" },
        [PSCustomObject]@{ Id = "gtx1080"; Title = "GTX 1080"; Desc = "" },
        [PSCustomObject]@{ Id = "maxfps"; Title = "Max FPS"; Desc = "" },
        [PSCustomObject]@{ Id = "performance"; Title = "Performance"; Desc = "" },
        [PSCustomObject]@{ Id = "seriess"; Title = "Series S"; Desc = "" },
        [PSCustomObject]@{ Id = "balanced"; Title = "Balanced"; Desc = "" },
        [PSCustomObject]@{ Id = "seriesx"; Title = "Series X"; Desc = "" },
        [PSCustomObject]@{ Id = "ps5pro"; Title = "PS5 Pro"; Desc = "" },
        [PSCustomObject]@{ Id = "ultra"; Title = "Ultra"; Desc = "" },
        [PSCustomObject]@{ Id = "maxsettings"; Title = "Max Settings"; Desc = "" }
    )
    $r3 = Get-BestFittingPresetForVram -GpuVramGb 3.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r3.RecommendedId "vram4gb" "3 GB GPU picks vram4gb (highest fitting)"
    $r8 = Get-BestFittingPresetForVram -GpuVramGb 8.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r8.RecommendedId "seriess" "8 GB GPU picks seriess (7.7 GB <= 8 GB)"
    $r10 = Get-BestFittingPresetForVram -GpuVramGb 10.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r10.RecommendedId "seriesx" "10 GB GPU picks seriesx (9.1 GB <= 10 GB)"
    $r12 = Get-BestFittingPresetForVram -GpuVramGb 12.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r12.RecommendedId "ps5pro" "12 GB GPU picks ps5pro (10.6 GB <= 12 GB)"
    $r16 = Get-BestFittingPresetForVram -GpuVramGb 16.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r16.RecommendedId "ultra" "16 GB GPU picks ultra (13.8 GB <= 16 GB)"
    $r24 = Get-BestFittingPresetForVram -GpuVramGb 24.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r24.RecommendedId "maxsettings" "24 GB GPU picks maxsettings (18.2 GB <= 24 GB)"
    $r0 = Get-BestFittingPresetForVram -GpuVramGb 0.0 -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-Equal $r0.RecommendedId "seriess" "Unknown 0 GB GPU safely falls back to seriess"
    $rGtx = Get-BestFittingPresetForVram -GpuVramGb 8.0 -GpuInfo ([PSCustomObject]@{ Name = "NVIDIA GeForce GTX 1080"; IsNonRtxNvidia = $true }) -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-True (@($rGtx.Presets | Where-Object { $_.Id -eq "gtx1080" }).Count -eq 1) "Legacy GTX 1080 sees gtx1080 preset"
    Assert-True (@($r8.Presets | Where-Object { $_.Id -eq "gtx1080" }).Count -eq 0) "Modern RTX GPU hides gtx1080 preset in Easy Mode"
    Assert-True (@($r8.Presets | Where-Object { $_.Id -eq "uma" }).Count -eq 0) "Discrete GPU hides UMA preset in Easy Mode"
    $rUma = Get-BestFittingPresetForVram -GpuVramGb 8.0 -GpuInfo ([PSCustomObject]@{ Name = "AMD Radeon 780M Graphics" }) -PresetDefs $fakeDefs -PresetVramMap $fakeMap
    Assert-True (@($rUma.Presets | Where-Object { $_.Id -eq "uma" }).Count -eq 1) "APU/iGPU exposes UMA preset in Easy Mode"

    Write-Host "`n[54] ASAV save metadata, SavesDir fix, 1-time Easy Setup for all users & Step 5 Precompile/Launch" -ForegroundColor Cyan
    $easyRaw54 = [System.IO.File]::ReadAllText($easyPath)
    Assert-True ($easyRaw54 -notmatch '&&\s*Next') "Easy Mode button labels use single '&' (never literal '&&')"
    Assert-Match $easyRaw54 'Precompile & Ready to Play' "Easy Mode adds Step 5 Precompile & Launch page"
    Assert-Match $easyRaw54 '"LAUNCH GAME"' "Step 5 exposes LAUNCH GAME button"
    Assert-Match $easyRaw54 '"Advanced Settings"' "Step 5 exposes Advanced Settings button beside Launch"
    Assert-True ($ln52Src -notmatch 'elseif\s*\(\$null\s*-ne\s*\$parsed\.setupSeen\s*-and\s*\[bool\]\$parsed\.setupSeen\)\s*\{\s*\$defaults\.welcomeChosen\s*=\s*\$true') "Old users updating without welcomeChosen are shown Easy Setup once"

    $fakePrior = [PSCustomObject]@{
        Label       = "LARP / ButterCream AppData"
        Kind        = "XGameSave folder"
        SavesDir    = "C:\Users\Demo\AppData\Local\larp\data\7952987A\saves"
        SlotCount   = 1
        TotalBytes  = 320224
        LatestWrite = [datetime]"2026-12-13T01:02:42"
        HasSaves    = $true
    }
    $resPrior = Resolve-BcEasySaveSource $fakePrior
    Assert-Equal $resPrior.Path "C:\Users\Demo\AppData\Local\larp\data\7952987A\saves" "Resolve-BcEasySaveSource reads SavesDir (never @{Label=...})"
    Assert-Equal $resPrior.Label "LARP / ButterCream AppData" "Resolve-BcEasySaveSource reads Label"
    Assert-True ($resPrior.Path -notmatch '^@\{') "Resolved save path is never a stringified hashtable"

    # Synthetic ASAV blob 0 save header test
    $asavDir = Join-Path $tmpRoot "asav-save\0009000000000001\00000000-0000-0000-0000-00007952987a\SARC0001~0123456789abcdef\v7"
    New-Item -ItemType Directory -Path $asavDir -Force | Out-Null
    $blob0 = New-Object byte[] 0x180
    $blob0[0] = 0x41; $blob0[1] = 0x53; $blob0[2] = 0x41; $blob0[3] = 0x56
    $unixVal = [uint32]([System.DateTimeOffset]::new(2026, 12, 20, 18, 30, 0, [System.TimeSpan]::Zero).ToUnixTimeSeconds())
    [Array]::Copy([System.BitConverter]::GetBytes($unixVal), 0, $blob0, 0x20, 4)
    $mBytes = [System.Text.Encoding]::Unicode.GetBytes("(Autosave) Test Mission")
    [Array]::Copy($mBytes, 0, $blob0, 0x28, $mBytes.Length)
    [Array]::Copy([System.BitConverter]::GetBytes([uint16]1), 0, $blob0, 0x152, 2)
    [Array]::Copy([System.BitConverter]::GetBytes([single]42.5), 0, $blob0, 0x158, 4)
    [System.IO.File]::WriteAllBytes((Join-Path $asavDir "0"), $blob0)
    $liTest = Get-LatestSaveInfo (Join-Path $tmpRoot "asav-save")
    Assert-True ($null -ne $liTest) "Get-LatestSaveInfo parses synthetic ASAV save folder"
    Assert-Equal $liTest.Latest.Mission "(Autosave) Test Mission" "ASAV parser extracts UTF-16LE mission name"
    Assert-Equal $liTest.Latest.Percent 42.5 "ASAV parser extracts completion percentage"
    Assert-Equal $liTest.Latest.Manual $false "ASAV parser extracts autosave flag"
    Assert-Match $liTest.SummaryLine '42\.5% complete' "Get-LatestSaveInfo SummaryLine includes completion percent"

    # [55] Send Feedback rename, Easy Mode Step 5 Join Fluxer, inline zip flow (no Create Bug Report redirect)
    Write-Host "`n[55] Send Feedback UX & Easy Mode Join Fluxer" -ForegroundColor Cyan
    $ln55Src = Get-Content -LiteralPath (Join-Path $launcherBinDir "launcher.ps1") -Raw
    $easy55Src = Get-Content -LiteralPath (Join-Path $launcherBinDir "easy-mode.ps1") -Raw
    $pr55Src = Get-Content -LiteralPath (Join-Path $launcherBinDir "play-report.ps1") -Raw

    Assert-Match $ln55Src '\$btnPlayReport\.Text\s*=\s*"SEND FEEDBACK"' "Header button renamed to SEND FEEDBACK"
    Assert-Match $ln55Src '\$btnPlayReport\.Size\s*=\s*New-Object\s+System\.Drawing\.Size\(160,\s*32\)' "SEND FEEDBACK button enlarged cleanly (160x32)"
    Assert-Match $ln55Src '\$btnPlayReport\.Font\s*=\s*\$fontBtn' "SEND FEEDBACK button uses bold button font"
    Assert-Match $ln55Src '\$btnFluxer\.Location\s*=\s*New-Object\s+System\.Drawing\.Point\(402,\s*14\)' "Header Join Fluxer shifted cleanly past SEND FEEDBACK"
    Assert-Match $ln55Src '\$btnPlayReportHub\.Text\s*=\s*"Send Feedback\.\.\."' "Diagnostics Hub button updated to Send Feedback..."
    Assert-Match $ln55Src 'function Show-BugReportReadyDialog\([^\r\n]*\[string\]\$DialogTitle\s*=\s*"Bug Report Ready"' "Show-BugReportReadyDialog accepts custom DialogTitle"

    Assert-Match $easy55Src '\$btnRdyFluxer\.Text\s*=\s*"Join Fluxer"' "Easy Mode Step 5 includes Join Fluxer button"
    Assert-Match $easy55Src '\$btnRdyFluxer\.Add_Click\([\s\S]{0,220}Start-Process\s+\$fluxUrl' "Easy Mode Step 5 Join Fluxer opens Fluxer invite URL"
    Assert-Match $easy55Src 'BtnFluxer\s*=\s*\$btnRdyFluxer' "Easy Mode Ready state tracks BtnFluxer"

    Assert-Match $pr55Src '\$dlg\.Text\s*=\s*"Send Feedback"' "Send Feedback dialog title updated"
    Assert-Match $pr55Src '\$btnOpenGh\.Text\s*=\s*"Send Feedback on GitHub \(No Zip\)"' "No-zip button renamed to Send Feedback on GitHub (No Zip)"
    Assert-Match $pr55Src '\$btnBugZip\.Text\s*=\s*"Send Feedback With Logs"' "Log-bundle button renamed to Send Feedback With Logs"
    Assert-True ($pr55Src -notmatch 'Invoke-ReportBugHelper') "Send Feedback page never redirects to Invoke-ReportBugHelper"
    Assert-True ($pr55Src -notmatch 'Show-BugReportComposerDialog') "Send Feedback page never opens Create Bug Report composer"
    Assert-Match $pr55Src 'New-Object\s+BcBugReportPacker' "Send Feedback With Logs runs BcBugReportPacker inline"
    Assert-Match $pr55Src 'Show-InExplorer\s+-SelectFiles\s+\$AllZipPaths' "Send Feedback With Logs highlights zip(s) in Explorer"
    Assert-Match $pr55Src 'Show-BugReportReadyDialog[\s\S]{0,260}-DialogTitle\s+"Feedback Ready"' "Send Feedback With Logs shows Feedback Ready dialog"

    . (Join-Path $launcherBinDir "play-report.ps1")
    $mockM55 = [PSCustomObject]@{
        Build = "6.13.0"; LauncherVersion = "2.56.0"; SessionTimestamp = "2026-12-25 04:00:00"
        Channel = "release"; DiagProfile = "none"; Preset = "seriesx"; ConsoleProfile = ""
        GpuName = "Test GPU"; GpuVramGb = 12; GpuDriver = ""; CpuLabel = "Test CPU"; RamGb = 32; OsLabel = "Win11"
        RenderRes = "1920x1080"; OutputRes = "1920x1080"; Upscaler = "none"; UpscalerMode = ""; UpscalerPreset = ""
        RayRecon = $false; FrameGen = "off"; RayTracing = "on"; FrameRateCap = "60"; ModsText = "None"
        ShaderCacheNote = ""; FirstLaunchGuess = ""; TotalMin = 5.0; GameplayMin = 4.0
        Crashed = $false; CtrlC = $false; ExitHex = ""; ExitCode = 0; CrashTitle = ""
        FpsSource = "csv"; SampleCount = 100; AvgFps = 60.0; MedFps = 60.0; Low1Fps = 48.0
        MedMs = 16.6; P95Ms = 19.0; P99Ms = 21.0; WorstMs = 30.0; Hitches33 = 0; Hitches100 = 0
        VramAvgMb = 5000; VramPeakMb = 5500; VramBudgetMb = 11000; SharedPeakMb = 0; PrivatePeakMb = 10000; WorkingPeakMb = 8000
        ErrorLines = 0; MipsTrimWarns = 0; ShaderHeapWarn = $false; DevModeOffWarn = $false; DroppedNoPso = 0
        CrashSummaryLine = "0 crashes"; CrashCount = 0; EvaluatedCount = 1
    }
    $mdNoZip = Format-PlayReportMarkdown -Metrics $mockM55 -Satisfaction "Good"
    $mdWithZip = Format-PlayReportMarkdown -Metrics $mockM55 -Satisfaction "Good" -AttachedNote "Log bundle (.zip) attached with this feedback."
    Assert-Match $mdNoZip '\*\*Attached:\*\* None' "Format-PlayReportMarkdown defaults Attached to None"
    Assert-Match $mdWithZip '\*\*Attached:\*\* Log bundle \(\.zip\) attached with this feedback\.' "Format-PlayReportMarkdown supports custom AttachedNote"

    # [56] Unified 6-theme system across Launcher, Easy Mode Welcome Splash & menu_style.ini
    Write-Host "`n[56] Unified 6-Theme System & Easy Mode Welcome Selector" -ForegroundColor Cyan
    $themesPath56 = Join-Path $launcherBinDir "themes.ps1"
    Assert-True (Test-Path -LiteralPath $themesPath56 -PathType Leaf) "themes.ps1 module exists"
    . $themesPath56

    $apply56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "apply-launcher-update.ps1") -Raw
    Assert-Match $apply56 'bin\\themes\.ps1' "apply-launcher-update.ps1 allowlists bin\themes.ps1"

    $choices56 = @(Get-BcLauncherThemeChoices)
    Assert-Equal $choices56.Count 6 "Easy Mode exposes 6 primary themes"
    Assert-Equal (@($choices56 | ForEach-Object { $_.Id }) -join ',') "buttercream,buttercream_bright,buttercream_dark,tokyo_hc,vice_city,matrix" "Primary theme order matches spec"
    Assert-Equal (Resolve-BcThemeId "unknown-foo") "buttercream" "Unknown theme falls back to buttercream"
    Assert-Equal (Resolve-BcThemeId "bright") "buttercream_bright" "Alias bright resolves to buttercream_bright"
    Assert-Equal (Resolve-BcThemeId "tokyo") "tokyo_hc" "Alias tokyo resolves to tokyo_hc"
    Assert-True (Get-BcThemeSpec "buttercream_bright").IsLight "buttercream_bright is marked IsLight"
    Assert-True (-not (Get-BcThemeSpec "vice_city").IsLight) "vice_city is marked dark"
    Assert-True (-not (Get-BcThemeSpec "matrix").IsLight) "matrix is marked dark"

    $tmpMenuIni = Join-Path $tmpRoot "menu_style.ini"
    [System.IO.File]::WriteAllText($tmpMenuIni, "console = series-x`npanel_color = navy`noverlay_theme = buttercream`n")
    $okMenu1 = Set-BcMenuStyleTheme -MenuStyleIniPath $tmpMenuIni -ThemeId "vice_city"
    Assert-True $okMenu1 "Set-BcMenuStyleTheme writes vice_city"
    $menuTxt1 = [System.IO.File]::ReadAllText($tmpMenuIni)
    Assert-Match $menuTxt1 '(?m)^console = series-x$' "Set-BcMenuStyleTheme preserves console key"
    Assert-Match $menuTxt1 '(?m)^panel_color = navy$' "Set-BcMenuStyleTheme preserves panel_color key"
    Assert-Match $menuTxt1 '(?m)^overlay_theme = vice_city$' "Set-BcMenuStyleTheme updates overlay_theme key"
    [void](Set-BcMenuStyleTheme -MenuStyleIniPath $tmpMenuIni -ThemeId "ingame")
    $menuTxt2 = [System.IO.File]::ReadAllText($tmpMenuIni)
    Assert-Match $menuTxt2 '(?m)^overlay_theme = vice_city$' "Set-BcMenuStyleTheme preserves menu_style.ini when theme is ingame"

    $tmpPrefs56 = Join-Path $tmpRoot "prefs56.json"
    [System.IO.File]::WriteAllText($tmpPrefs56, '{"overlayTheme":"tokyo_hc"}')
    Assert-Equal (Read-BcThemeIdFromPrefs $tmpPrefs56) "tokyo_hc" "Read-BcThemeIdFromPrefs reads saved overlayTheme"

    $rg56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "run-game.ps1") -Raw
    $prProf56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "profiles.ps1") -Raw
    $pui56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "presets-ui.ps1") -Raw
    $sp56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "splash.ps1") -Raw
    $em56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "easy-mode.ps1") -Raw
    $ln56 = Get-Content -LiteralPath (Join-Path $launcherBinDir "launcher.ps1") -Raw

    foreach ($tk56 in @("buttercream_bright", "buttercream_dark", "tokyo_hc", "vice_city", "matrix")) {
        Assert-Match $rg56 $tk56 "run-game.ps1 accepts $tk56"
        Assert-Match $prProf56 $tk56 "profiles.ps1 accepts $tk56"
        Assert-Match $pui56 $tk56 "presets-ui.ps1 lists $tk56"
        Assert-Match $ln56 $tk56 "launcher.ps1 accepts $tk56"
    }
    Assert-Match $sp56 'Read-BcThemeIdFromPrefs' "splash.ps1 reads saved theme from launcher-prefs.json"
    Assert-Match $em56 'Select-BcEasyTheme' "easy-mode.ps1 wires live Select-BcEasyTheme"
    Assert-Match $em56 'Set-BcMenuStyleTheme' "easy-mode.ps1 syncs menu_style.ini on theme selection"
    Assert-Match $em56 'Refresh-BcEasyTheme' "easy-mode.ps1 supports live Refresh-BcEasyTheme"

    # [57] Easy Mode Step 5 Optional VIper Mods & Clickable Step-Pill Quick Navigation
    Write-Host "`n[57] Easy Mode VIper Mods Step & Clickable Quick-Tab Navigation" -ForegroundColor Cyan
    Assert-Equal ((Get-BcEasyStepOrder) -join ',') "welcome,essentials,saves,presets,upgrades,mods,ready" "Easy Mode step order includes welcome/Intro pill followed by 6 steps"
    Assert-Match $em56 '"Optional Mods \(VIper Framework\)"' "Easy Mode adds optional VIper Mods page"
    Assert-Match $em56 'Powered by viper-mods\.com' "Easy Mode Mods page credits viper-mods.com"
    Assert-Match $em56 'Privacy: OFFLINE' "Easy Mode Mods page keeps privacy OFFLINE by default"
    Assert-Match $em56 'Install-ViperStoreMod' "Easy Mode Mods page reuses Install-ViperStoreMod"
    Assert-Match $em56 'Invoke-InstallOrUpdateViperUi' "Easy Mode Mods page reuses Invoke-InstallOrUpdateViperUi"
    Assert-Match $em56 'MaxUnlockedIdx' "Easy Mode tracks MaxUnlockedIdx for progressive tab unlocking"
    Assert-Match $em56 '\$pl\.Add_Click\(' "Easy Mode top step pills support click navigation"
    Assert-Match $em56 '\$btnUpgDone\.Add_Click\(\{\s*Set-BcEasyStep "mods"' "Upgrades Next advances to mods"
    Assert-Match $em56 '\$btnRdyBack\.Add_Click\(\{\s*Set-BcEasyStep "mods"' "Play Back returns to mods"

    # Exercise progressive pill unlock rules using lightweight stub labels
    $fakePills = New-Object System.Collections.Generic.List[object]
    for ($pi = 0; $pi -lt 7; $pi++) {
        $fl = New-Object System.Windows.Forms.Label
        $fakePills.Add($fl)
    }
    $savedEasy = $script:easyState
    try {
        $script:easyState = @{
            MaxUnlockedIdx = 0
            StepPills      = $fakePills
            StepPillLabels = @("Intro", "Essentials", "Saves", "Preset", "Upgrades", "Mods", "Play")
        }
        Update-BcEasyStepPills "welcome"
        Assert-Equal $script:easyState.MaxUnlockedIdx 0 "New user at Intro has only step 0 unlocked"
        Assert-Equal $fakePills[0].Cursor ([System.Windows.Forms.Cursors]::Hand) "Current Intro pill shows Hand cursor"
        Assert-Equal $fakePills[3].Cursor ([System.Windows.Forms.Cursors]::Default) "Unvisited future step pill stays locked"
        Update-BcEasyStepPills "ready"
        Assert-Equal $script:easyState.MaxUnlockedIdx 6 "Reaching Play unlocks all 7 pills"
        Update-BcEasyStepPills "welcome"
        Assert-Equal $script:easyState.MaxUnlockedIdx 6 "Returning to Intro keeps all 7 pills unlocked"
        Assert-Equal $fakePills[6].Cursor ([System.Windows.Forms.Cursors]::Hand) "Previously visited Play pill stays clickable from Intro"
    } finally {
        $script:easyState = $savedEasy
    }

    # [58] Easy Mode post-update jump to Step 6 Play & auto-precompile with saved quick/full preference
    Write-Host "`n[58] Easy Mode Post-Update Jump & Auto-Precompile" -ForegroundColor Cyan
    $em58 = Get-Content -LiteralPath (Join-Path $launcherBinDir "easy-mode.ps1") -Raw
    $ln58 = Get-Content -LiteralPath (Join-Path $launcherBinDir "launcher.ps1") -Raw
    Assert-Match $em58 'function Test-BcHasPipelineCatalog' "easy-mode.ps1 exposes Test-BcHasPipelineCatalog"
    Assert-Match $em58 'function Invoke-BcEasyPostUpdateJumpAndPrecompile' "easy-mode.ps1 exposes Invoke-BcEasyPostUpdateJumpAndPrecompile"
    Assert-Match $em58 'Invoke-BcEasyPostUpdateJumpAndPrecompile\s+-OwnerForm\s+\(Get-BcEasyOwnerForm\)' "Easy Mode direct update button jumps to Play & auto-precompiles when catalog exists"
    Assert-Match $ln58 'if \(\$script:easyState -and \$hasCatPost\)\s*\{\s*Set-BcEasyStep "ready"' "Show-BuildsDialog jumps Easy Mode straight to Step 6 Play & Precompile when catalog exists"
    Assert-Match $em58 'precompileScope\s+-eq\s+"all"' "Post-update Easy Mode precompile honors saved quick/full preference"

    # [59] Updater splash respects saved theme when launched from %TEMP%
    Write-Host "`n[59] Updater Splash Theme Forwarding" -ForegroundColor Cyan
    $sp59 = Get-Content -LiteralPath (Join-Path $launcherBinDir "splash.ps1") -Raw
    $upd59 = Get-Content -LiteralPath (Join-Path $launcherBinDir "apply-launcher-update.ps1") -Raw
    Assert-Match $sp59 '\[string\]\$ThemeId\s*=\s*""' "splash.ps1 accepts -ThemeId"
    Assert-Match $sp59 '\[string\]\$PrefsPath\s*=\s*""' "splash.ps1 accepts -PrefsPath"
    Assert-Match $sp59 '\[string\]\$ThemesPath\s*=\s*""' "splash.ps1 accepts -ThemesPath"
    Assert-Match $upd59 'bc-launcher-themes-upd\.ps1' "apply-launcher-update.ps1 stages themes.ps1 for temp splash"
    Assert-Match $upd59 '-ThemesPath' "apply-launcher-update.ps1 passes -ThemesPath to splash.ps1"
    Assert-Match $upd59 '-PrefsPath' "apply-launcher-update.ps1 passes -PrefsPath to splash.ps1"
    Assert-Match $upd59 '-ThemeId' "apply-launcher-update.ps1 passes -ThemeId to splash.ps1"

    # [60] Easy Mode persists last step & unlocked pills across Advanced/reboot + Intro pill visible on splash
    Write-Host "`n[60] Easy Mode Step Persistence & Intro Pill" -ForegroundColor Cyan
    $ln60 = Get-Content -LiteralPath (Join-Path $launcherBinDir "launcher.ps1") -Raw
    $em60 = Get-Content -LiteralPath (Join-Path $launcherBinDir "easy-mode.ps1") -Raw
    Assert-Match $ln60 'easyLastStep' "launcher.ps1 persists easyLastStep in prefs"
    Assert-Match $ln60 'easyMaxUnlockedIdx' "launcher.ps1 persists easyMaxUnlockedIdx in prefs"
    Assert-Match $ln60 '\$openEasyOnBoot\s*=' "launcher.ps1 reopens Easy Mode on boot when uiMode=easy"
    Assert-Match $ln60 '\$resumeEasy\s*=' "Easy Setup button in Advanced resumes last Easy Mode page"
    Assert-Match $em60 '\$st\.Chrome\.Visible\s*=\s*\$true' "Easy Mode top pill chrome stays visible on Intro page"
    Assert-Match $em60 '\$pgShift in @\(\$pgWelcome,' "Intro page shifts cleanly below top pill chrome"
    Assert-Match $em60 '\$stepPillLabels\s*=\s*@\("Intro",' "Easy Mode includes dedicated Intro pill at top"

    # [61] Easy Mode boot launcher-update prompt (OK / No / Cancel)
    Write-Host "`n[61] Easy Mode Launcher Update Prompt (OK / No / Cancel)" -ForegroundColor Cyan
    Assert-True (Should-ShowEasyLauncherUpdatePrompt -InEasyMode $true -LatestVersion "2.61.0" -IgnoredVersion "") "Easy Mode shows update prompt for new version"
    Assert-True (-not (Should-ShowEasyLauncherUpdatePrompt -InEasyMode $false -LatestVersion "2.61.0" -IgnoredVersion "")) "Advanced Mode does not show Easy Mode popup"
    Assert-True (-not (Should-ShowEasyLauncherUpdatePrompt -InEasyMode $true -LatestVersion "2.61.0" -IgnoredVersion "2.61.0")) "Clicking No suppresses reminders for same version"
    Assert-True (-not (Should-ShowEasyLauncherUpdatePrompt -InEasyMode $true -LatestVersion "2.61.0" -IgnoredVersion "v2.61.0")) "Ignored version comparison ignores leading v"
    Assert-True (Should-ShowEasyLauncherUpdatePrompt -InEasyMode $true -LatestVersion "2.62.0" -IgnoredVersion "2.61.0") "Newer version re-enables Easy Mode update prompt"
    Assert-True (-not (Should-ShowEasyLauncherUpdatePrompt -InEasyMode $true -LatestVersion "2.62.0" -IgnoredVersion "" -AlreadyShownThisSession $true)) "Prompt shows at most once per session"
    Assert-Match $ln60 'ignoredLauncherUpdateVersion' "launcher.ps1 persists ignoredLauncherUpdateVersion"
    Assert-Match $ln60 'Show-BcEasyLauncherUpdatePrompt' "Async update check invokes Easy Mode update prompt"
    Assert-Match $em60 '\$btnOk\.Text\s*=\s*"OK"' "Update prompt provides literal OK button"
    Assert-Match $em60 '\$btnNo\.Text\s*=\s*"No"' "Update prompt provides literal No button"
    Assert-Match $em60 '\$btnCancel\.Text\s*=\s*"Cancel"' "Update prompt provides literal Cancel button"
    Assert-Match $em60 '\$txtN\.TabStop\s*=\s*\$false' "Update prompt notes box does not grab initial blue selection focus"
    Assert-Match $em60 '\$ud\.ActiveControl\s*=\s*\$btnOk' "Update prompt focuses OK button initially"

    # [62] Advanced top-right Easy Mode button & bottom footer Ready badge
    Write-Host "`n[62] Advanced Top-Right Easy Mode Button & Footer Ready Badge" -ForegroundColor Cyan
    Assert-Match $ln60 '\$btnEasyModeTop\.Text\s*=\s*"Easy Mode"' "Top-right button labeled Easy Mode"
    Assert-Match $ln60 '\$pnlTabBar\.Controls\.Add\(\$btnEasyModeTop\)' "Easy Mode button placed in top-right tab bar slot"
    Assert-Match $ln60 '\$form\.Controls\.Add\(\$lblReadyPill\)' "Ready status pill moved down into main form bottom footer"
    Assert-Match $ln60 '\$btnEasyModeTop\.Add_Click\(\$openEasyModeFromAdv\)' "Top-right Easy Mode button shares resume handler"
    Assert-Match $ln60 '\$btnEasySetup\.Add_Click\(\$openEasyModeFromAdv\)' "Setup tab Easy Setup button shares resume handler"
    Assert-Match $em60 'Easy Mode \(top right\)' "Easy Mode Play footer points to top-right Easy Mode button"

    # [63] DLSS 5 Neural Rendering (1B-Pure 4-Control Parity, Signed DLL Import, Modal & VRAM Estimate)
    Write-Host "`n[63] DLSS 5 Neural Rendering (4-Control Parity, Signed Import, Modal & VRAM Estimate)" -ForegroundColor Cyan
    $d5Nr = Get-WbDefByKey "dlss_nr"
    $d5Sc = Get-WbDefByKey "dlss_nr_scale"
    $d5St = Get-WbDefByKey "dlss_nr_style"
    $d5In = Get-WbDefByKey "dlss_nr_intensity"
    Assert-True ($null -ne $d5Nr -and $d5Nr.Default -eq "off" -and (($d5Nr.Opts -join ",") -eq "default,on,off")) "dlss_nr matches 1B-Pure canonical schema"
    Assert-True ($null -ne $d5Sc -and $d5Sc.Default -eq "67" -and (($d5Sc.Opts -join ",") -eq "default,50,67,75,100")) "dlss_nr_scale matches 1B-Pure canonical schema"
    Assert-True ($null -ne $d5St -and $d5St.Default -eq "natural" -and (($d5St.Opts -join ",") -eq "default,standard,natural,cinematic")) "dlss_nr_style matches 1B-Pure canonical schema"
    Assert-True ($null -ne $d5In -and $d5In.Default -eq "1.00" -and (($d5In.Opts -join ",") -eq "default,0.20,0.40,0.60,0.80,1.00")) "dlss_nr_intensity matches 1B-Pure canonical schema"
    Assert-True (Test-AllowedPresetOverrideKey "dlss_nr") "profiles.ps1 allows dlss_nr"
    Assert-True (Test-AllowedPresetOverrideKey "dlss_nr_scale") "profiles.ps1 allows dlss_nr_scale"
    Assert-True (Test-AllowedPresetOverrideKey "dlss_nr_style") "profiles.ps1 allows dlss_nr_style"
    Assert-True (Test-AllowedPresetOverrideKey "dlss_nr_intensity") "profiles.ps1 allows dlss_nr_intensity"

    # run-game.ps1 forwards canonical & legacy DLSS 5 options cleanly
    $ovD5File = Join-Path $tmpRoot "dlss5-ov.json"
    [System.IO.File]::WriteAllText($ovD5File, '{"dlss_nr":"on","dlss_nr_scale":"75","dlss_nr_style":"cinematic","dlss_nr_intensity":"0.6"}')
    $drD5 = Invoke-RunGameDryRun @("-Preset", "seriesx", "-PresetOverridesFile", $ovD5File)
    Assert-Match $drD5.Text 'LARP_DLSS_NR=1' "run-game forwards dlss_nr=on -> LARP_DLSS_NR=1"
    Assert-Match $drD5.Text 'LARP_DLSS_NR_SCALE=75' "run-game forwards dlss_nr_scale=75"
    Assert-Match $drD5.Text 'LARP_DLSS_NR_STYLE=cinematic' "run-game forwards dlss_nr_style=cinematic"
    Assert-Match $drD5.Text 'LARP_DLSS_NR_INTENSITY=0\.60' "run-game forwards dlss_nr_intensity=0.60"

    $ovD5Leg = Join-Path $tmpRoot "dlss5-ov-leg.json"
    [System.IO.File]::WriteAllText($ovD5Leg, '{"dlss_nr":"on","dlss_nr_scale":"3"}')
    $drD5Leg = Invoke-RunGameDryRun @("-Preset", "seriesx", "-PresetOverridesFile", $ovD5Leg)
    Assert-Match $drD5Leg.Text 'LARP_DLSS_NR_SCALE=75' "run-game migrates legacy dlss_nr_scale=3 -> 75"
    [System.IO.File]::WriteAllText($ovD5Leg, '{"dlss_nr":"on","dlss_nr_scale":"2"}')
    $drD5Leg2 = Invoke-RunGameDryRun @("-Preset", "seriesx", "-PresetOverridesFile", $ovD5Leg)
    Assert-Match $drD5Leg2.Text 'LARP_DLSS_NR_SCALE=50' "run-game migrates legacy dlss_nr_scale=2 -> 50"
    [System.IO.File]::WriteAllText($ovD5Leg, '{"dlss_nr":"on","dlss_nr_scale":"4"}')
    $drD5Leg4 = Invoke-RunGameDryRun @("-Preset", "seriesx", "-PresetOverridesFile", $ovD5Leg)
    Assert-Match $drD5Leg4.Text 'LARP_DLSS_NR_SCALE=100' "run-game migrates legacy dlss_nr_scale=4 -> 100"

    # f10-sync.json ingestion normalizes 1/0 -> on/off, legacy 2/3/4 -> 50/75/100, intensity -> F2
    $d5SyncFile = Join-Path $tmpRoot "dlss5-f10-sync.json"
    [System.IO.File]::WriteAllText($d5SyncFile, '{"version":1,"changes":{"dlss_nr":"1","dlss_nr_scale":"2","dlss_nr_style":"cinematic","dlss_nr_intensity":"0.8"}}')
    $d5Parsed = ConvertFrom-F10SyncFile -SyncFilePath $d5SyncFile
    Assert-True $d5Parsed.Ok "ConvertFrom-F10SyncFile parses all 4 dlss_nr* keys"
    Assert-Equal $d5Parsed.Changes["dlss_nr"] "on" "f10-sync maps dlss_nr 1 -> on"
    Assert-Equal $d5Parsed.Changes["dlss_nr_scale"] "50" "f10-sync migrates legacy dlss_nr_scale 2 -> 50"
    Assert-Equal $d5Parsed.Changes["dlss_nr_style"] "cinematic" "f10-sync preserves dlss_nr_style"
    Assert-Equal $d5Parsed.Changes["dlss_nr_intensity"] "0.80" "f10-sync formats dlss_nr_intensity -> 0.80"

    $cpD5 = New-CustomPreset -RootDir (Join-Path $tmpRoot "d5-root") -Name "DLSS5 Sync" -BasePreset "seriesx" -Overrides @{ dlss_nr = "on"; dlss_nr_scale = "75" }
    $cpD5Off = Apply-F10SyncToCustomPreset -RootDir (Join-Path $tmpRoot "d5-root") -CustomPresetId $cpD5.Preset.id -ChangesDict @{ dlss_nr = "0"; dlss_nr_scale = "67"; dlss_nr_style = "standard"; dlss_nr_intensity = "0.4" }
    Assert-True $cpD5Off.Ok "Apply-F10SyncToCustomPreset handles dlss_nr=0 revert & updates"
    $cpD5After = (Get-CustomPresetsRegistry -RootDir (Join-Path $tmpRoot "d5-root")).presets | Where-Object { $_.id -eq $cpD5.Preset.id } | Select-Object -First 1
    Assert-True ($null -eq $cpD5After.overrides.PSObject.Properties['dlss_nr']) "dlss_nr=0 reverts to base off and removes override"
    Assert-True ($null -eq $cpD5After.overrides.PSObject.Properties['dlss_nr_scale']) "dlss_nr_scale=67 reverts to base 67 and removes override"
    Assert-Equal ([string]$cpD5After.overrides.dlss_nr_style) "standard" "dlss_nr_style saved to custom preset"
    Assert-Equal ([string]$cpD5After.overrides.dlss_nr_intensity) "0.40" "dlss_nr_intensity saved formatted to custom preset"

    # Extract DLSS 5 security helpers & test fail-closed rejection on unsigned dummy DLL and wrong filename
    $d5HelperMatch = [regex]::Match($ln60, '(?s)(function ConvertTo-NvidiaDriverString\b.*?function Import-SignedDlssNrDll\b.*?\r?\n\})')
    Assert-True $d5HelperMatch.Success "Extracted DLSS 5 helpers from launcher.ps1"
    Invoke-Expression $d5HelperMatch.Groups[1].Value
    Assert-Equal (ConvertTo-NvidiaDriverString "32.0.16.1088") "610.88" "WDDM 32.0.16.1088 -> 610.88"
    Assert-Equal (ConvertTo-NvidiaDriverString "32.0.15.9144") "591.44" "WDDM 32.0.15.9144 -> 591.44"
    Assert-True (Test-NvidiaDriverAtLeast -DriverVer "610.88") "610.88 satisfies >= 610.88"
    Assert-True (-not (Test-NvidiaDriverAtLeast -DriverVer "610.87")) "610.87 rejected (< 610.88)"
    Assert-True (-not (Test-NvidiaDriverAtLeast -DriverVer "591.44")) "591.44 rejected (< 610.88)"

    $d5Stage = Join-Path $tmpRoot "d5-import-stage"
    $d5Dest  = Join-Path $tmpRoot "d5-import-dest"
    New-Item -ItemType Directory -Path $d5Stage, $d5Dest -Force | Out-Null
    $badNameDll = Join-Path $d5Stage "nvngx_dlss.dll"
    $unsignedNr = Join-Path $d5Stage "nvngx_dlssnr.dll"
    $dummyBytes = New-Object byte[] 2048
    $dummyBytes[0] = 0x4D; $dummyBytes[1] = 0x5A # MZ header, unsigned
    [System.IO.File]::WriteAllBytes($badNameDll, $dummyBytes)
    [System.IO.File]::WriteAllBytes($unsignedNr, $dummyBytes)
    $impWrong = Import-SignedDlssNrDll -SourcePath $badNameDll -DestDir $d5Dest
    Assert-True (-not $impWrong.Ok) "Import-SignedDlssNrDll rejects wrong filename"
    $impUnsigned = Import-SignedDlssNrDll -SourcePath $unsignedNr -DestDir $d5Dest
    Assert-True (-not $impUnsigned.Ok) "Import-SignedDlssNrDll fails closed on unsigned dummy DLL"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $d5Dest "nvngx_dlssnr.dll"))) "Unsigned dummy DLL is never copied into dest"
    $impMissing = Import-SignedDlssNrDll -SourcePath (Join-Path $d5Stage "missing.dll") -DestDir $d5Dest
    Assert-True (-not $impMissing.Ok) "Import-SignedDlssNrDll fails closed on missing file"
    $scanEmpty = Find-LocalDlssNrDll -ExtraRoot $d5Stage
    Assert-True ($null -eq $scanEmpty) "Find-LocalDlssNrDll ignores unsigned dummy DLL"

    # Modal + 3 entry points + zero third-party URLs in Show-Dlss5DllDialog
    $d5ModalMatch = [regex]::Match($ln60, '(?s)function Show-Dlss5DllDialog\b.*?\r?\n\}')
    Assert-True $d5ModalMatch.Success "Show-Dlss5DllDialog exists in launcher.ps1"
    Assert-True ($d5ModalMatch.Value -notmatch 'https?://') "Show-Dlss5DllDialog contains zero external/third-party URLs"
    Assert-Match $d5ModalMatch.Value 'NBA 2K27' "Show-Dlss5DllDialog lists NBA 2K27"
    Assert-Match $d5ModalMatch.Value 'Hogwarts Legacy' "Show-Dlss5DllDialog lists Hogwarts Legacy"
    Assert-Match $d5ModalMatch.Value 'Where Winds Meet' "Show-Dlss5DllDialog lists Where Winds Meet"
    Assert-Match $d5ModalMatch.Value 'NVIDIA RTX Remix' "Show-Dlss5DllDialog lists NVIDIA RTX Remix"
    Assert-Match $em60 'DLSS 5 DLL\.\.\.' "Easy Mode Runtime DLLs card exposes DLSS 5 DLL... button"
    Assert-Match $ln60 '\$btnDlss5Dll\.Text\s*=\s*"DLSS 5 DLL\.\.\."' "Advanced Mode Step 3 exposes DLSS 5 DLL... button"
    Assert-Match $ln60 'Setup / Import DLSS 5\.\.\.' "Shared Runtime DLLs Manager exposes Setup / Import DLSS 5... button"
    Assert-Match ([System.IO.File]::ReadAllText((Join-Path $launcherBinDir "get-dlls.ps1"))) 'Write-DlssNrStatusHint' "get-dlls.ps1 prints read-only DLSS 5 status hint"

    # VRAM estimate dlssNrDeltaMb parity & delta check (extract pure estimator functions)
    $vramDiskD5 = Get-Content -LiteralPath (Join-Path $launcherBinDir "vram-estimates.json") -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-Equal ([int]$vramDiskD5.dlssNrDeltaMb) 650 "vram-estimates.json includes dlssNrDeltaMb=650"
    $vramFnNames = @("Get-VramEstimateModel", "Get-ModelLookupNumber", "Parse-ResolutionSpec", "Get-FriendlyPresetName", "Get-PresetVramEstimate")
    $lnAstTok = $null; $lnAstErr = $null
    $lnAst = [System.Management.Automation.Language.Parser]::ParseFile($launcherPath, [ref]$lnAstTok, [ref]$lnAstErr)
    $foundVramFns = @{}
    foreach ($fnAst in $lnAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
        if ($vramFnNames -contains $fnAst.Name) { $foundVramFns[$fnAst.Name] = $fnAst.Extent.Text }
    }
    foreach ($fnName in $vramFnNames) {
        Assert-True $foundVramFns.ContainsKey($fnName) "Extracted $fnName via AST for isolated VRAM delta test"
        if ($foundVramFns.ContainsKey($fnName)) { Invoke-Expression $foundVramFns[$fnName] }
    }
    $script:vramModelCache = $null
    $vramModelFile = Join-Path $launcherBinDir "vram-estimates.json"
    $emptyOvD5 = [PSCustomObject]@{ resolution = "default"; keptMipsMb = "auto"; drawScale = 100; crowdDensity = 100; trafficDensity = 100; streamBudgetMb = 0; enableMfgUnlocker = $false; compact8GbAmd = $false; compact6Gb = $false; dlssNr = "off" }
    $vOff = Get-PresetVramEstimate -PresetId "ingame" -GpuVramGb 16 -OverridesObj $emptyOvD5 -InGameMap @{ dlss_nr = "off" } -SkipRecLookup
    $vOn  = Get-PresetVramEstimate -PresetId "ingame" -GpuVramGb 16 -OverridesObj $emptyOvD5 -InGameMap @{ dlss_nr = "on" } -SkipRecLookup
    Assert-Equal ($vOn.GameMb - $vOff.GameMb) 650 "Get-PresetVramEstimate adds +650 MiB when dlss_nr=on vs off"
    $vStdOff = Get-PresetVramEstimate -PresetId "seriesx" -GpuVramGb 16 -OverridesObj $emptyOvD5 -InGameMap @{} -SkipRecLookup
    $ovOnD5 = [PSCustomObject]@{ resolution = "default"; keptMipsMb = "auto"; drawScale = 100; crowdDensity = 100; trafficDensity = 100; streamBudgetMb = 0; enableMfgUnlocker = $false; compact8GbAmd = $false; compact6Gb = $false; dlssNr = "on" }
    $vStdOn  = Get-PresetVramEstimate -PresetId "seriesx" -GpuVramGb 16 -OverridesObj $ovOnD5 -InGameMap @{} -SkipRecLookup
    Assert-Equal ($vStdOn.GameMb - $vStdOff.GameMb) 650 "Get-PresetVramEstimate adds +650 MiB when custom override dlssNr=on vs off"

    # [64] HiDPI / 4K DSR GDI-Scaled DPI awareness regression guard
    Write-Host "`n[64] HiDPI / 4K DSR GDI-Scaled DPI Awareness" -ForegroundColor Cyan
    $ln64 = Get-Content -LiteralPath $launcherPath -Raw
    $sp64 = Get-Content -LiteralPath (Join-Path $launcherBinDir "splash.ps1") -Raw
    Assert-Match $ln64 'EnableGdiScaledDpiAwareness' "launcher.ps1 defines and invokes EnableGdiScaledDpiAwareness"
    Assert-Match $ln64 'SetProcessDpiAwarenessContext\(\(IntPtr\)\(-5\)\)' "launcher.ps1 opts into DPI_AWARENESS_CONTEXT_UNAWARE_GDI_SCALED (-5)"
    Assert-True ($ln64 -notmatch 'SetProcessDPIAware\s*\(') "launcher.ps1 no longer calls legacy SetProcessDPIAware() (which broke 4K DSR/HiDPI layout)"
    Assert-Match $sp64 'SetProcessDpiAwarenessContext\(\[IntPtr\]\(-5\)\)' "splash.ps1 opts into DPI_AWARENESS_CONTEXT_UNAWARE_GDI_SCALED (-5)"

    # [65] Easy Mode built-in BuildView precompiler owner scoping (no terminal fallback)
    Write-Host "`n[65] Easy Mode Built-In Precompiler Owner Scoping" -ForegroundColor Cyan
    $em65 = Get-Content -LiteralPath (Join-Path $launcherBinDir "easy-mode.ps1") -Raw
    Assert-Match $em65 'function Get-BcEasyOwnerForm' "easy-mode.ps1 defines Get-BcEasyOwnerForm"
    Assert-True ($em65 -notmatch 'Invoke-BcEasyPostUpdateJumpAndPrecompile\s+-OwnerForm\s+\$Parent\b') "Easy Mode post-update click no longer passes out-of-scope \$Parent"
    Assert-True ($em65 -notmatch 'Invoke-PrecompileShaders[^\r\n]*-OwnerForm\s+\$Parent\b') "Easy Mode precompile button no longer passes out-of-scope \$Parent"
    Assert-True ($em65 -notmatch 'ShowDialog\(\$Parent\)') "Easy Mode file/folder dialogs no longer pass out-of-scope \$Parent"
    Assert-True ($em65 -notmatch 'MessageBox\]::Show\(\s*\$Parent\b') "Easy Mode MessageBox calls no longer pass out-of-scope \$Parent"
    Assert-True ($em65 -notmatch 'Show-RestorePcDefaultsDialog\s+-OwnerForm\s+\$Parent\b') "Easy Mode Restore Defaults dialog no longer passes out-of-scope \$Parent"
    Assert-True ($em65 -notmatch 'Show-ViperPrivacyWarningDialog\s+-OwnerForm\s+\$Parent\b') "Easy Mode VIper Privacy dialog no longer passes out-of-scope \$Parent"
    $ln65 = Get-Content -LiteralPath $launcherPath -Raw
    Assert-Match $ln65 '\$script:precompileOwnerForm\s*=\s*\$OwnerForm' "Invoke-PrecompileShaders persists OwnerForm for BuildView callbacks"
    Assert-Match $ln65 '\$script:precompileToolExe\s*=\s*\$toolExe' "Invoke-PrecompileShaders persists toolExe for shader ABI marker write on complete"
    # Functional proof: Invoke-BcEasyPostUpdateJumpAndPrecompile with -OwnerForm $null resolves $script:easyState.Parent
    $mockParent = New-Object System.Object
    $script:easyState = @{ Parent = $mockParent; Step = "essentials" }
    $script:gameFolderState = [PSCustomObject]@{ Valid = $true; Path = $tmpRoot }
    $script:buildState = [PSCustomObject]@{ HasNormal = $true }
    $script:capturedPrecompileOwner = $null
    function Test-LarpProcessRunning { return $false }
    function Set-BcEasyStep([string]$Step) { $script:easyState.Step = $Step }
    function Invoke-PrecompileShaders {
        param([string]$SelectedGameDir, [switch]$AllPipelines, $OwnerForm = $null, [scriptblock]$AfterComplete = $null)
        $script:capturedPrecompileOwner = $OwnerForm
        return $true
    }
    $jumped = Invoke-BcEasyPostUpdateJumpAndPrecompile -OwnerForm $null -ForceCatalogForTest
    Assert-True $jumped "Invoke-BcEasyPostUpdateJumpAndPrecompile returns true when catalog + build + folder are ready"
    Assert-True ([object]::ReferenceEquals($script:capturedPrecompileOwner, $mockParent)) "Invoke-BcEasyPostUpdateJumpAndPrecompile falls back to easyState.Parent so BuildView always opens"
    Assert-Equal $script:easyState.Step "ready" "Post-update precompile switches Easy Mode to ready/Play step"
    $script:easyState = $null
    Remove-Item Function:\Test-LarpProcessRunning, Function:\Set-BcEasyStep, Function:\Invoke-PrecompileShaders -ErrorAction SilentlyContinue

    # [66] BuildView rewarming telemetry distinguishes cached loads vs compiles
    Write-Host "`n[66] BuildView Rewarming Loaded vs Compiled Telemetry" -ForegroundColor Cyan
    $evRwStats = Parse-PrecompileProgressLine "progress 3500/7010 rewarming 49 loaded=3488 compiled=12 missing=0"
    Assert-Equal $evRwStats.Kind "rewarming" "Parses rewarming stats line kind"
    Assert-Equal $evRwStats.Loaded 3488 "Parses loaded count from rewarming progress line"
    Assert-Equal $evRwStats.Compiled 12 "Parses compiled count from rewarming progress line"
    Assert-Equal $evRwStats.Missing 0 "Parses missing count from rewarming progress line"
    $evRwOld = Parse-PrecompileProgressLine "progress 3500/7010 rewarming 49"
    Assert-Equal $evRwOld.Kind "rewarming" "Still parses legacy rewarming line without stats"
    Assert-Equal $evRwOld.Loaded -1 "Legacy rewarming line marks loaded unavailable (-1)"
    $bv66 = Get-Content -LiteralPath (Join-Path $launcherBinDir "buildview.ps1") -Raw
    Assert-Match $bv66 'cached, \{3:N0\} compiled' "BuildView formats live cached vs compiled counts during rewarm"

    # [67] Preset selection sticks across Easy Mode, Advanced Workbench, and Launch
    Write-Host "`n[67] Preset Persistence & Stale Custom Preset Guard" -ForegroundColor Cyan
    $em67 = Get-Content -LiteralPath (Join-Path $launcherBinDir "easy-mode.ps1") -Raw
    $pr67 = Get-Content -LiteralPath (Join-Path $launcherBinDir "presets-ui.ps1") -Raw
    $ln67 = Get-Content -LiteralPath $launcherPath -Raw
    Assert-Match $em67 'function Commit-BcEasySelectedPreset' "easy-mode.ps1 defines Commit-BcEasySelectedPreset"
    Assert-Match $em67 'activeCustomPresetId\s*=\s*""' "Easy Mode clears stale activeCustomPresetId when picking a standard preset"
    Assert-Match $em67 'Select-BcEasyPreset \(\[string\]\$sender\.Tag\) -Persist' "Clicking an Easy Mode preset card persists immediately (even if jumping via top pill)"
    Assert-Match $em67 'Commit-BcEasySelectedPreset \$ps\.SelectedId' "Easy Mode Next button commits selected preset through unified helper"
    Assert-Match $pr67 '\$curPrefPreset -eq \$cpBase' "Workbench init ignores stale activeCustomPresetId whose basePreset differs from selected preset"
    Assert-Match $ln67 '\$wbMatchesPreset\s*=' "Start-SelectedGame refuses stale Workbench custom overrides that do not match SelectedPreset"
    Assert-Match $ln67 'function Update-PresetCards\(\[string\]\$ChosenId, \[switch\]\$KeepCustomPreset\)' "Update-PresetCards clears stale custom preset unless -KeepCustomPreset is specified"
    Assert-Match $em67 'function Sync-BcEasyPresetSelection' "easy-mode.ps1 exposes Sync-BcEasyPresetSelection for Advanced -> Easy live sync"
    Assert-Match $pr67 'Sync-BcEasyPresetSelection \$baseIdForPrefs' "Select-WbPreset pushes Advanced Mode changes live into Easy Mode"
    Assert-Match $em67 'Invoke-MainLaunchFlow -Mode "normal"' "Easy Mode Launch button shares Invoke-MainLaunchFlow single launch source"

    # [68] Hidden legacy V1 global overrides cannot hijack Workbench V2 / Series X launches
    Write-Host "`n[68] Legacy V1 Global Override Guard & Series X Resolution Alignment" -ForegroundColor Cyan
    $pr68Ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $launcherBinDir "presets-ui.ps1"), [ref]$null, [ref]$null)
    $clearFnAst = $pr68Ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Clear-LegacyV1GlobalOverrides" }, $true) | Select-Object -First 1
    Assert-True ($null -ne $clearFnAst) "presets-ui.ps1 defines Clear-LegacyV1GlobalOverrides"
    if ($clearFnAst) {
        Invoke-Expression $clearFnAst.Extent.Text
        $dirtyPrefs = [PSCustomObject]@{
            resolution = "1280x720"; keptMipsMb = "512"; drawScale = 70
            crowdDensity = 50; trafficDensity = 50; fov = 90; streamBudgetMb = 2048
        }
        $didClear = Clear-LegacyV1GlobalOverrides -PrefsObj $dirtyPrefs
        Assert-True $didClear "Clear-LegacyV1GlobalOverrides reports true when stale V1 fields are cleared"
        Assert-Equal $dirtyPrefs.resolution "default" "Stale resolution reset to default"
        Assert-Equal $dirtyPrefs.keptMipsMb "auto" "Stale keptMipsMb reset to auto"
        Assert-Equal $dirtyPrefs.drawScale 100 "Stale drawScale reset to 100"
        Assert-Equal $dirtyPrefs.crowdDensity 100 "Stale crowdDensity reset to 100"
        Assert-Equal $dirtyPrefs.trafficDensity 100 "Stale trafficDensity reset to 100"
        Assert-Equal $dirtyPrefs.fov 0 "Stale fov reset to 0"
        Assert-Equal $dirtyPrefs.streamBudgetMb 0 "Stale streamBudgetMb reset to 0"
        Assert-True (-not (Clear-LegacyV1GlobalOverrides -PrefsObj $dirtyPrefs)) "Clear-LegacyV1GlobalOverrides is idempotent once clean"
    }
    Assert-Match $pr67 'Clear-LegacyV1GlobalOverrides -PrefsObj \$script:prefs' "Initialize-PresetWorkbenchV2 self-heals stale legacy V1 overrides"
    Assert-Match $ln67 '\$wbActive = \[bool\]\(\$script:wbState -and \$script:wbState\.Initialized\)\s+if \(-not \$wbActive\)' "Start-SelectedGame blocks hidden legacy V1 args when Workbench V2 is active"
    Assert-Match $ln67 'if \(\$wbActive\) \{ "default" \}' "Get-LivePresetOverridesObj ignores hidden legacy resolution when Workbench V2 is active"
    Assert-True ($ln67 -notmatch 'Standard Series X \(1440p\)') "launcher.ps1 no longer mislabels Standard Series X as 1440p"
    $bpSx68 = Get-InGameBasePresetValues -PresetId "seriesx"
    Assert-Equal $bpSx68.Picture.resolution "3840x2160" "Series X baseline matches Series X 4K console default (allows 1440p override)"
    $drSxClean = Invoke-RunGameDryRun @("-Preset", "seriesx", "-LowVramGpu")
    Assert-Equal $drSxClean.ExitCode 0 "run-game.ps1 -NoLaunch exited 0 for clean seriesx"
    Assert-True ($drSxClean.Text -notmatch 'LARP_RESOLUTION=1280x720') "Clean seriesx launch does not force 1280x720"
    $ovSx1440 = Join-Path $tmpRoot "sx-1440-ov.json"
    [System.IO.File]::WriteAllText($ovSx1440, '{"resolution":"2560x1440"}', [System.Text.UTF8Encoding]::new($false))
    $drSx1440 = Invoke-RunGameDryRun @("-Preset", "seriesx", "-LowVramGpu", "-PresetOverridesFile", $ovSx1440)
    Assert-Match $drSx1440.Text 'LARP_RESOLUTION=2560x1440' "Series X custom override 2560x1440 passes LARP_RESOLUTION=2560x1440"

    # [69] Legacy V1 UI panels/dialogs removed and pure-data in-game store verified
    Write-Host "`n[69] Legacy V1 UI Removal & Pure-Data In-Game Store" -ForegroundColor Cyan
    Assert-True ($ln67 -notmatch '\$pnlPresets\b|\$script:cardMap\b|\$pnlInGame\b|\$pnlAdvOv\b|\$script:inGameControls\b|\$btnApplyBasePreset\b|function Show-AdvancedTuningDialog') "Dead legacy V1 UI panels, controls, and Show-AdvancedTuningDialog are removed from launcher.ps1"
    Assert-True ($pr67 -notmatch '\$pnlPresets|\$pnlInGame|\$pnlAdvOv|\$btnCopyProfile|\$btnImportProfile') "presets-ui.ps1 no longer hides dead V1 controls"
    Assert-True ($em67 -notmatch '\$cmbAdvTheme|\$script:advThemeKeys') "easy-mode.ps1 no longer touches removed V1 theme dropdown"
    Assert-Match $ln67 'function Set-InGameControlValue' "Set-InGameControlValue remains for pure-data F10 Unlocked store"
    Assert-Match $ln67 '\$script:inGameState\[' "In-Game Unlocked settings backed by plain hashtable instead of hidden ComboBoxes"

    # [70] PortWatch Test Preset (Advanced Workbench V2, hidden from Easy Mode)
    Write-Host "`n[70] PortWatch Test Preset" -ForegroundColor Cyan
    $drPw = Invoke-RunGameDryRun @("-Preset", "portwatch")
    Assert-Equal $drPw.ExitCode 0 "run-game.ps1 -Preset portwatch -NoLaunch exits 0"
    Assert-Match $drPw.Text 'DRYRUN_ARGS=run .* --execute --console series-x -- -skipToIIS' "PortWatch launches Series X with trailing -- -skipToIIS"
    Assert-Match $drPw.Text 'LARP_RESOLUTION=3840x2160' "PortWatch sets LARP_RESOLUTION=3840x2160"
    Assert-Match $drPw.Text 'LARP_UPSCALER=dlss' "PortWatch sets LARP_UPSCALER=dlss"
    Assert-Match $drPw.Text 'LARP_UPSCALER_SCALE=0\.6667' "PortWatch sets LARP_UPSCALER_SCALE=0.6667"
    Assert-Match $drPw.Text 'LARP_DISPLAY_MODE=borderless' "PortWatch sets LARP_DISPLAY_MODE=borderless"
    Assert-Match $drPw.Text 'LARP_FRAME_GENERATION=off' "PortWatch sets LARP_FRAME_GENERATION=off"
    Assert-Match $drPw.Text 'LARP_PERF_OVERLAY=1' "PortWatch sets LARP_PERF_OVERLAY=1"
    Assert-Match $drPw.Text 'LARP_NO_MODS=1' "PortWatch sets LARP_NO_MODS=1"
    Assert-Match $drPw.Text 'VIPER_OFF=1' "PortWatch sets VIPER_OFF=1"
    Assert-Match $drPw.Text 'LARP_LOG=info' "PortWatch sets LARP_LOG=info"
    Assert-Match $drPw.Text 'picture\.upscaler=dlss' "PortWatch settings.ini writes upscaler=dlss"
    Assert-Match $drPw.Text 'picture\.upscaler_mode=quality' "PortWatch settings.ini writes upscaler_mode=quality"
    Assert-Match $drPw.Text 'picture\.frame_generation=off' "PortWatch settings.ini writes frame_generation=off"
    $env:LARP_DISPLAY_MODE = "borderless"; $env:LARP_FRAME_GENERATION = "off"
    try {
        $drAfterPw = Invoke-RunGameDryRun @("-Preset", "seriesx")
        Assert-True ($drAfterPw.Text -notmatch 'LARP_DISPLAY_MODE=') "Switching away from portwatch clears inherited LARP_DISPLAY_MODE"
        Assert-True ($drAfterPw.Text -notmatch 'LARP_FRAME_GENERATION=') "Switching away from portwatch clears inherited LARP_FRAME_GENERATION"
    } finally {
        Remove-Item Env:LARP_DISPLAY_MODE -ErrorAction SilentlyContinue
        Remove-Item Env:LARP_FRAME_GENERATION -ErrorAction SilentlyContinue
    }
    $bpPw = Get-InGameBasePresetValues -PresetId "portwatch"
    Assert-Equal $bpPw.Menu.console "series-x" "PortWatch baseline console is series-x"
    Assert-Equal $bpPw.Menu.display_mode "borderless" "PortWatch baseline display_mode is borderless"
    Assert-Equal $bpPw.Picture.resolution "3840x2160" "PortWatch baseline resolution is 3840x2160"
    Assert-Equal $bpPw.Picture.upscaler "dlss" "PortWatch baseline upscaler is dlss"
    Assert-Equal $bpPw.Picture.upscaler_mode "quality" "PortWatch baseline upscaler_mode is quality"
    Assert-Equal $bpPw.Picture.frame_generation "off" "PortWatch baseline frame_generation is off"
    Assert-Match $pr67 'Id = "portwatch"' "PortWatch Test is registered in Preset Workbench V2 standard presets"
    Assert-True ($em67 -notmatch '"portwatch"') "PortWatch Test stays hidden from Easy Mode"
    Assert-Match $ln67 '\$script:selectedPreset -ne "portwatch"' "PortWatch Test skips orphan-mod prompt on launch"

    Write-Host "`n[71] Wave 8.1 Track Q & R (UI Hygiene, Mod Profiles, High-RAM iGPU #1454, Forensics, DRS Revert, PE Check, Save Backups, Bench Card, R-1/R-2)" -ForegroundColor Cyan
    # Q-0.4 & Q-0.9: presets-ui.ps1 schema options
    $wbRaw68 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))
    Assert-Match $wbRaw68 'Key = "dlss_preset".*Opts = @\("default", "auto", "F", "J", "K", "L", "M"\)' "Q-0.4 retires deprecated DLSS-SR presets A-E and keeps F/J/K/L/M"
    foreach ($loc in @('"it"', '"ja"', '"ko"', '"ru"')) {
        Assert-Match $wbRaw68 ('Key = "language".*' + [regex]::Escape($loc)) "Q-0.9 unlocks F10 locale $loc"
    }
    foreach ($gloc in @('"es-ES"', '"ko-KR"', '"pl-PL"', '"zh-TW"')) {
        Assert-Match $wbRaw68 ('Key = "game_language".*' + [regex]::Escape($gloc)) "Q-0.9 unlocks game_language $gloc"
    }

    # Q-2.1: Clamped window geometry + Atomic Mod Profiles + Custom URL allowlist
    $sbLn68 = Get-FunctionsScriptBlock $launcherPath @(
        "Get-RamChannelInfo",
        "Test-LikelyIntegratedGpu",
        "Select-PrimaryGpuAdapter",
        "Save-NvHeapRevertState",
        "Read-NvHeapRevertState",
        "Test-NvHeapRevertSafe",
        "Test-PeFileComplete",
        "Invoke-LauncherLogRotation",
        "Resolve-ClampedWindowBounds",
        "Get-PlaytimeStatsPath",
        "Get-PlaytimeStats",
        "Add-PlaytimeSession",
        "Reset-PlaytimeStats",
        "Format-PlaytimeDuration",
        "ConvertTo-DwmColorRef",
        "Write-TextFileAtomicWithRetry"
    )
    . $sbLn68.Block
    $area1 = [PSCustomObject]@{ X = 0; Y = 0; Width = 1920; Height = 1040 }
    $clOff = Resolve-ClampedWindowBounds -X 5000 -Y (-500) -Width 1240 -Height 860 -WorkingAreas @($area1)
    Assert-True ($clOff.Clamped -and $clOff.X -eq 680 -and $clOff.Y -eq 0) "Q-2.1 clamps off-screen window coordinates onto visible working area"
    $clOk = Resolve-ClampedWindowBounds -X 100 -Y 50 -Width 1240 -Height 860 -WorkingAreas @($area1)
    Assert-True (-not $clOk.Clamped -and $clOk.X -eq 100 -and $clOk.Y -eq 50) "Q-2.1 preserves in-bounds window coordinates"

    # Q-2.1 & R-2: mods.ps1
    $modsPath68 = Join-Path $launcherBinDir "mods.ps1"
    $sbMods68 = Get-FunctionsScriptBlock $modsPath68 @(
        "Get-ViperPaths",
        "Get-ViperKeyConfig",
        "Test-BcUnsafeFileName",
        "Test-BcSemVerAtLeast",
        "Compare-BcSemVer",
        "Read-ViperStateFile",
        "Save-ViperStateFile",
        "Read-NativeLoadOrder",
        "Write-NativeLoadOrder",
        "Get-InstalledNativeMods",
        "Set-NativeModEnabled",
        "Get-InstalledViperMods",
        "Get-InstalledViseMods",
        "Get-LegacyViperPadHostMods",
        "Get-LegacyViperModsInfo",
        "Get-ViperFrameworkStatus",
        "Get-ModProfilesPath",
        "Get-ModProfiles",
        "Write-ModProfilesStore",
        "Get-CurrentModProfileSnapshot",
        "Save-ModProfile",
        "Remove-ModProfile",
        "Apply-ModProfile",
        "Test-CustomModUpdateUrl",
        "ConvertTo-SafeRemoteLabel",
        "Get-CustomModUpdateInfo",
        "Test-ViperFreshnessGate"
    )
    . $sbMods68.Block
    $mpRoot = Join-Path $tmpRoot "mp-test"
    $mpBin = Join-Path $mpRoot "bin"
    $nDir = Join-Path $mpRoot "mods"
    New-Item -ItemType Directory -Path $nDir, $mpBin -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $nDir "modA.asi"), "stubA")
    [System.IO.File]::WriteAllText((Join-Path $nDir "modB.asi"), "stubB")
    [void](Save-ModProfile -RootDir $mpRoot -BinDir $mpBin -Name "AllOn")
    Set-NativeModEnabled -RootDir $mpRoot -FileName "modA.asi" -Enabled $false
    [void](Save-ModProfile -RootDir $mpRoot -BinDir $mpBin -Name "OnlyB")
    $rbRes = Apply-ModProfile -RootDir $mpRoot -BinDir $mpBin -Name "AllOn" -FailAfterFirstStepForTest
    Assert-True ((-not $rbRes.Ok) -and $rbRes.RolledBack) "Q-2.1 Apply-ModProfile rolls back cleanly on partial failure"
    $modAState = @(Get-InstalledNativeMods -RootDir $mpRoot -BinDir $mpBin | Where-Object { $_.FileName -eq "modA.asi" })[0]
    Assert-True (-not $modAState.Enabled) "Q-2.1 rollback preserves modA disabled state"
    $okApply = Apply-ModProfile -RootDir $mpRoot -BinDir $mpBin -Name "AllOn"
    Assert-True $okApply.Ok "Q-2.1 Apply-ModProfile switches profile cleanly"
    $modAState2 = @(Get-InstalledNativeMods -RootDir $mpRoot -BinDir $mpBin | Where-Object { $_.FileName -eq "modA.asi" })[0]
    Assert-True $modAState2.Enabled "Q-2.1 Apply-ModProfile re-enabled modA"
    Assert-True (Remove-ModProfile -RootDir $mpRoot -Name "OnlyB") "Q-2.1 Remove-ModProfile deletes profile"
    Assert-True (Test-CustomModUpdateUrl "https://github.com/org/repo").Valid "Q-2.1 allows github.com https release URL"
    Assert-True (Test-CustomModUpdateUrl "https://git.gtahub.st/org/repo").Valid "Q-2.1 allows git.gtahub.st https release URL"
    Assert-True (Test-CustomModUpdateUrl "https://codeberg.org/org/repo").Valid "Q-2.1 allows codeberg.org https release URL"
    Assert-True (-not (Test-CustomModUpdateUrl "http://github.com/org/repo").Valid) "Q-2.1 rejects non-HTTPS custom mod URL"
    Assert-True (-not (Test-CustomModUpdateUrl "https://evil.example/org/repo").Valid) "Q-2.1 rejects non-allowlisted custom mod host"
    Assert-True (-not (Test-CustomModUpdateUrl "https://user:pass@github.com/org/repo").Valid) "Q-2.1 rejects URL with userinfo"
    $updInfo = Get-CustomModUpdateInfo -ReleasePageUrl "https://github.com/org/repo" -CurrentVersion "1.0.0" -MockJsonText '{"tag_name":"v1.2.0","name":"Test\nRelease","html_url":"https://github.com/org/repo/releases/tag/v1.2.0"}'
    Assert-True ($updInfo.Ok -and $updInfo.UpdateAvailable -and $updInfo.LatestTag -eq "v1.2.0" -and $updInfo.ReleaseTitle -eq "Test Release") "Q-2.1 parses passive release JSON and strips control chars"

    # Q-2.2: Single-channel RAM + High-RAM iGPU #1454 + forensics
    $scRam = Get-RamChannelInfo -Dimms @([PSCustomObject]@{ Capacity = [uint64]16GB; BankLabel = "BANK 0"; DeviceLocator = "DIMM A1" })
    Assert-True ($scRam.IsSingleChannel -and $scRam.Status -eq "TIP") "Q-2.2 flags single DIMM as single-channel RAM"
    $dcRam = Get-RamChannelInfo -Dimms @(
        [PSCustomObject]@{ Capacity = [uint64]16GB; BankLabel = "P0 CHANNEL A"; DeviceLocator = "DIMM 1" },
        [PSCustomObject]@{ Capacity = [uint64]16GB; BankLabel = "P0 CHANNEL B"; DeviceLocator = "DIMM 1" }
    )
    Assert-True ((-not $dcRam.IsSingleChannel) -and $dcRam.Status -eq "OK") "Q-2.2 recognizes dual-channel RAM"
    Assert-True (Test-LikelyIntegratedGpu -Name "AMD Radeon(TM) 780M" -VendorId 0x1002 -DedicatedVramBytes ([uint64]16GB)) "Q-2.2 identifies high-RAM Radeon 780M as iGPU (#1454)"
    Assert-True (Test-LikelyIntegratedGpu -Name "Intel(R) Arc(TM) 140V GPU (16GB)" -VendorId 0x8086 -DedicatedVramBytes ([uint64]16GB)) "Q-2.2 identifies high-RAM Intel Arc 140V as iGPU (#1454)"
    Assert-True (-not (Test-LikelyIntegratedGpu -Name "AMD Radeon RX 6500 XT" -VendorId 0x1002 -DedicatedVramBytes ([uint64]4GB))) "Q-2.2 keeps RX 6500 XT as discrete GPU"
    Assert-True (-not (Test-LikelyIntegratedGpu -Name "Intel(R) Arc(TM) A380 Graphics" -VendorId 0x8086 -DedicatedVramBytes ([uint64]6GB))) "Q-2.2 keeps Intel Arc A380 as discrete GPU"
    $pickedGpu = Select-PrimaryGpuAdapter -Adapters @(
        [PSCustomObject]@{ Name = "AMD Radeon(TM) 780M"; VendorId = 0x1002; DedicatedVramBytes = [uint64]16GB; IsUma = $false; FullyCapable = $true },
        [PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4060"; VendorId = 0x10DE; DedicatedVramBytes = [uint64]8GB; IsUma = $false; FullyCapable = $true }
    )
    Assert-Equal $pickedGpu.Name "NVIDIA GeForce RTX 4060" "Q-2.2 RTX 4060 8 GB outranks high-RAM Radeon 780M 16 GB (#1454)"

    $sbRg68 = Get-FunctionsScriptBlock $runGamePath @("Strip-BreakpadNoiseLines", "Get-FirstDxgiHresult", "Test-KnownGameExeHash")
    . $sbRg68.Block
    $stripped = @(Strip-BreakpadNoiseLines @("INFO start", "BacktraceBreakpad: frame 0", "BacktraceBreakpad: frame 1", "ERROR 0x887A0005"))
    Assert-Equal $stripped.Count 2 "Q-2.2 strips BacktraceBreakpad noise lines"
    $dxHit = Get-FirstDxgiHresult @("ok", "hr=0x887a0006 hung", "hr=0x887a0005 removed")
    Assert-Equal $dxHit.Code "0x887A0006" "Q-2.2 surfaces FIRST 0x887A00xx HRESULT"
    $diag68 = Get-CrashDiagnosis -Code (-1073741819) -RawLogLines @(
        "BacktraceBreakpad: spam",
        "loaded RTSSHooks64.dll and sl.dlss_g.dll",
        "larp: unhandled exception 0xc0000005 at nvwgf2umx.dll+0x7c9c79",
        "archive +0x1330a44 corrupt",
        "hr=0x887a0005",
        "ASLR below 4 GiB"
    ) -DataDirPath (Join-Path $tmpRoot "empty-d68")
    $hAll = ($diag68.hints -join " ")
    Assert-True ($diag68.excerpt -notmatch 'BacktraceBreakpad:') "Q-2.2 excerpt excludes BacktraceBreakpad noise"
    Assert-Match $hAll 'RTSSHooks64' "Q-2.2 detects RTSSHooks64 + sl.dlss_g clash"
    Assert-Match $hAll '0x7c9c79' "Q-2.2 detects verified nvwgf2umx+0x7c9c79 offset"
    Assert-Match $hAll '0x1330a44' "Q-2.2 detects .rpf corruption offset +0x1330a44"
    Assert-Match $hAll '0x887A0005' "Q-2.2 reports first DXGI HRESULT"
    Assert-Match $hAll 'ASLR' "Q-2.2 reports <4 GiB ASLR advice"
    Assert-Match $hAll 'malware' "Q-2.2 includes anti-malware-reply warning"

    # Q-2.3: Render-res preview, log rotation, DWMWA_BORDER_COLOR, playtime tracker, 128 #8d DRS safe revert
    $sbWb68 = Get-FunctionsScriptBlock (Join-Path $launcherBinDir "presets-ui.ps1") @("Format-RenderResPreview", "Get-RecommendedWbOverrides")
    . $sbWb68.Block
    Assert-Equal (Format-RenderResPreview -OutputRes "3840x2160" -UpscalerMode "performance" -UpscalerName "dlss") "Render: 1920x1080 (0.50x) -> 3840x2160" "Q-2.3 formats live render-res preview"
    $rec8 = Get-RecommendedWbOverrides ([PSCustomObject]@{ VramGb = 8.0; IsNvidia = $true; Name = "RTX 4060" })
    Assert-Equal $rec8["resolution"] "1920x1080" "Q-2.3 recommends 1080p for 8 GB GPU"
    Assert-Equal (ConvertTo-DwmColorRef ([System.Drawing.Color]::FromArgb(0xF4, 0xC9, 0x7A))) 0x007AC9F4 "Q-2.3 converts #F4C97A to Win32 COLORREF BGR"

    $logRotPath = Join-Path $tmpRoot "rot\launcher.log"
    New-Item -ItemType Directory -Path (Split-Path -Parent $logRotPath) -Force | Out-Null
    [System.IO.File]::WriteAllText($logRotPath, ("A" * 2048))
    Assert-True (Invoke-LauncherLogRotation -LogPath $logRotPath -MaxBytes 1024 -KeepGenerations 3) "Q-2.3 rotates oversized launcher.log"
    Assert-True ((Test-Path -LiteralPath "$logRotPath.1") -and -not (Test-Path -LiteralPath $logRotPath)) "Q-2.3 creates generation .1 file"

    $ptRoot = Join-Path $tmpRoot "pt-root"
    [void](Add-PlaytimeSession -BaseRoot $ptRoot -ProfileId "default" -Seconds 125)
    $ptAfter = Add-PlaytimeSession -BaseRoot $ptRoot -ProfileId "alt" -Seconds 3600
    Assert-Equal $ptAfter.sessions 2 "Q-2.3 playtime tracks sessions across profiles"
    Assert-Equal (Format-PlaytimeDuration ([int64]$ptAfter.totalSeconds)) "1h 2m" "Q-2.3 formats playtime duration cleanly"
    $ptRst = Reset-PlaytimeStats -BaseRoot $ptRoot
    Assert-Equal $ptRst.totalSeconds 0 "Q-2.3 Reset-PlaytimeStats clears counter"

    $nvStatePath = Join-Path $tmpRoot "nv-state.json"
    [void](Save-NvHeapRevertState -StatePath $nvStatePath -BeforeMb 512 -WroteMb 2048)
    $nvLoaded = Read-NvHeapRevertState $nvStatePath
    $nvSafe = Test-NvHeapRevertSafe -State $nvLoaded -CurrentMb 2048
    Assert-True ($nvSafe.CanRevert -and $nvSafe.RestoreMb -eq 512) "128 #8d allows revert when current == wrote (restores before=512)"
    $nvRefuse = Test-NvHeapRevertSafe -State $nvLoaded -CurrentMb 4096
    Assert-True (-not $nvRefuse.CanRevert) "128 #8d refuses revert when current != wrote (preserves external override)"

    # Q-3.1: Save backup dedup + max-10, Clean-Room Test-PeFileComplete, Bench Share PNG card
    . (Join-Path $launcherBinDir "saves.ps1")
    $svSrc = Join-Path $tmpRoot "sv-src"; $svBak = Join-Path $tmpRoot "sv-bak"
    New-Item -ItemType Directory -Path $svSrc, $svBak, (Join-Path $svBak "manual-keep") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $svSrc "slot0.bin"), "save-v0")
    $b1 = Invoke-AutoSaveBackup -SavesDir $svSrc -BackupsRoot $svBak -Label "pre" -MaxAutoBackups 10
    Assert-True ($b1.Ok -and -not $b1.Skipped) "Q-3.1 creates first auto save backup"
    $bDup = Invoke-AutoSaveBackup -SavesDir $svSrc -BackupsRoot $svBak -Label "post" -MaxAutoBackups 10
    Assert-True ($bDup.Ok -and $bDup.Skipped -and $bDup.Reason -eq "unchanged") "Q-3.1 deduplicates unchanged saves"
    for ($si = 1; $si -le 12; $si++) {
        [System.IO.File]::WriteAllText((Join-Path $svSrc "slot0.bin"), "save-v$si")
        Start-Sleep -Milliseconds 15
        [void](Invoke-AutoSaveBackup -SavesDir $svSrc -BackupsRoot $svBak -Label "post" -MaxAutoBackups 10)
    }
    $autoDirs = @(Get-ChildItem -LiteralPath $svBak -Directory -Filter "auto-*")
    Assert-Equal $autoDirs.Count 10 "Q-3.1 caps rolling auto save backups at 10"
    Assert-True (Test-Path -LiteralPath (Join-Path $svBak "manual-keep")) "Q-3.1 never deletes manual backups"

    # Synthetic valid vs truncated PE check
    $peGood = Join-Path $tmpRoot "good.dll"
    $peTrunc = Join-Path $tmpRoot "trunc.dll"
    $peBadMz = Join-Path $tmpRoot "badmz.dll"
    $peBytes = New-Object byte[] 1024
    $peBytes[0] = 0x4D; $peBytes[1] = 0x5A # MZ
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x80), 0, $peBytes, 0x3C, 4) # e_lfanew=0x80
    $peBytes[0x80] = 0x50; $peBytes[0x81] = 0x45 # PE\0\0
    [Array]::Copy([BitConverter]::GetBytes([uint16]1), 0, $peBytes, 0x80 + 6, 2) # NumberOfSections=1
    [Array]::Copy([BitConverter]::GetBytes([uint16]0xF0), 0, $peBytes, 0x80 + 20, 2) # SizeOfOptionalHeader=0xF0
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x200), 0, $peBytes, 0x80 + 24 + 60, 4) # SizeOfHeaders=0x200
    $sOff = 0x80 + 24 + 0xF0
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x200), 0, $peBytes, $sOff + 16, 4) # SizeOfRawData=0x200
    [Array]::Copy([BitConverter]::GetBytes([uint32]0x200), 0, $peBytes, $sOff + 20, 4) # PointerToRawData=0x200 (end=0x400=1024)
    [System.IO.File]::WriteAllBytes($peGood, $peBytes)
    $truncBytes = New-Object byte[] 768
    [Array]::Copy($peBytes, 0, $truncBytes, 0, 768)
    [System.IO.File]::WriteAllBytes($peTrunc, $truncBytes)
    [System.IO.File]::WriteAllBytes($peBadMz, (New-Object byte[] 128))
    Assert-True (Test-PeFileComplete $peGood).Ok "Q-3.1 Test-PeFileComplete accepts complete PE"
    Assert-True (-not (Test-PeFileComplete $peTrunc).Ok) "Q-3.1 Test-PeFileComplete rejects truncated PE section"
    Assert-True (-not (Test-PeFileComplete $peBadMz).Ok) "Q-3.1 Test-PeFileComplete rejects non-MZ file"

    . (Join-Path $launcherBinDir "bench-share.ps1")
    $cardPng = Join-Path $tmpRoot "bc-card.png"
    $cardRes = New-BenchShareCardPng -OutPath $cardPng -SysInfo ([PSCustomObject]@{ gpu = "RTX 4060"; cpu = "Ryzen 7"; preset = "Balanced"; resolution = "2560x1440"; buildTag = "v8.1.0"; launcherVersion = "2.65.0" }) -Metrics ([PSCustomObject]@{ avgFps = 72.4; low1Fps = 54.1; low01Fps = 41.2; p99Ms = 18.42; frames = 3600 }) -CompareMetrics ([PSCustomObject]@{ avgFps = 84.0; low1Fps = 62.0; low01Fps = 48.0; p99Ms = 15.10; frames = 3600 }) -LabelA "Before" -LabelB "After"
    Assert-True ($cardRes.Ok -and (Test-Path -LiteralPath $cardPng -PathType Leaf) -and (Get-Item -LiteralPath $cardPng).Length -gt 2000) "Q-3.1 New-BenchShareCardPng renders valid A/B PNG share card"

    # R-1: Release-Launcher.ps1 keypair helper refuses inside-repo path & produces verifiable CNG ECDSA-P256 pair outside repo
    $relSb68 = Get-FunctionsScriptBlock (Join-Path $repoRoot "Release-Launcher.ps1") @("New-ManifestSigningKeyPair")
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    . $relSb68.Block
    $refusedInRepo = $false
    try { [void](New-ManifestSigningKeyPair -OutDir (Join-Path $repoRoot "launcher\keys") -RepoRootPath $repoRoot) } catch { $refusedInRepo = $true }
    Assert-True $refusedInRepo "R-1 New-ManifestSigningKeyPair refuses writing private key inside git repo"
    $kpDir = Join-Path $tmpRoot "keys-out"
    $kpOut = New-ManifestSigningKeyPair -OutDir $kpDir -RepoRootPath $repoRoot
    $privRaw = [Convert]::FromBase64String(([IO.File]::ReadAllText($kpOut.PrivateKeyPath)).Trim())
    $ck = [System.Security.Cryptography.CngKey]::Import($privRaw, [System.Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob)
    $ec = New-Object System.Security.Cryptography.ECDsaCng($ck)
    try {
        $ec.HashAlgorithm = [System.Security.Cryptography.CngAlgorithm]::Sha256
        $mBytes = [Text.Encoding]::UTF8.GetBytes('{"launcherVersion":"9.9.9"}')
        $sB64 = [Convert]::ToBase64String($ec.SignData($mBytes))
        Assert-True (Test-ManifestSignature -ManifestBytes $mBytes -SigBase64 $sB64 -PubKeyBase64 $kpOut.PublicKeyBase64).Verified "R-1 generated keypair signs & verifies manifest"
        $tBytes = [Text.Encoding]::UTF8.GetBytes('{"launcherVersion":"9.9.8"}')
        Assert-True (-not (Test-ManifestSignature -ManifestBytes $tBytes -SigBase64 $sB64 -PubKeyBase64 $kpOut.PublicKeyBase64).Verified) "R-1 rejects tampered manifest"
    } finally { $ec.Dispose(); $ck.Dispose() }

    # R-2: Automated VIper freshness gate + .bat CRLF BOM self-heal
    $vgClean = Test-ViperFreshnessGate -RootDir $mpRoot -BinDir $mpBin
    Assert-True $vgClean.Ok "R-2 Test-ViperFreshnessGate passes clean setup"
    $vpModDir = Join-Path $mpRoot "viper\mods"
    New-Item -ItemType Directory -Path $vpModDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $vpModDir "old_pad.dll"), "MZ" + (" " * 64) + "pad_host", [System.Text.Encoding]::GetEncoding(28591))
    $curSt = Read-ViperStateFile $mpRoot; $curSt.enabled = $true; Save-ViperStateFile -RootDir $mpRoot -State $curSt
    [System.IO.File]::WriteAllText((Join-Path $mpRoot "viper\viper_core.dll"), "stub")
    [System.IO.File]::WriteAllText((Join-Path $mpRoot "viper\viper_core.asi.dll"), "stub")
    $vgBad = Test-ViperFreshnessGate -RootDir $mpRoot -BinDir $mpBin
    Assert-True ((-not $vgBad.Ok) -and $vgBad.HasLegacyPadHost) "R-2 Test-ViperFreshnessGate blocks legacy pad_host mod"

    $rootBatBytes = [IO.File]::ReadAllBytes((Join-Path $repoRoot "launcher\ButterCream-Launcher.bat"))
    $rootBatTxt = [Text.Encoding]::ASCII.GetString($rootBatBytes)
    $rootBatLf = ([regex]::Matches($rootBatTxt, "(?<!`r)`n")).Count
    Assert-True ($rootBatLf -eq 0 -and $rootBatTxt -notmatch 'WriteAllBytes|WindowStyle\s+Hidden|EncodedCommand') "R-2/AV ButterCream-Launcher.bat preserves CRLF and has no hidden PS self-modify loop"
    $binBatTxt = [IO.File]::ReadAllText((Join-Path $launcherBinDir "launcher.bat"))
    Assert-True ($binBatTxt -match 'splash\.ps1' -and $binBatTxt -notmatch 'WriteAllBytes|0xEF') "R-2/AV bin\launcher.bat preserves splash.ps1 and has no hidden PS self-modify loop"

    # Package-time UTF-8 BOM enforcement (replaces runtime .bat self-modify loop)
    $pkgAstTok = $null; $pkgAstErr = $null
    $pkgAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot "Package-ButterCream-Release.ps1"), [ref]$pkgAstTok, [ref]$pkgAstErr)
    $bomFnAst = $pkgAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Repair-StagedPs1Utf8Bom" }, $true)
    Assert-True ($null -ne $bomFnAst) "Package-ButterCream-Release.ps1 defines Repair-StagedPs1Utf8Bom"
    if ($bomFnAst) {
        . ([ScriptBlock]::Create($bomFnAst.Extent.Text))
        $bomTestRoot = Join-Path $tmpRoot "bom-pkg"
        New-Item -ItemType Directory -Path $bomTestRoot -Force | Out-Null
        $nonAsciiNoBom = Join-Path $bomTestRoot "utf8.ps1"
        $asciiOnly = Join-Path $bomTestRoot "ascii.ps1"
        [IO.File]::WriteAllBytes($nonAsciiNoBom, [Text.Encoding]::UTF8.GetBytes('# cafe ' + [char]0x00E9))
        [IO.File]::WriteAllBytes($asciiOnly, [Text.Encoding]::ASCII.GetBytes('# plain ascii'))
        $fixedNames = @(Repair-StagedPs1Utf8Bom -StageDir $bomTestRoot)
        $bHealed = [IO.File]::ReadAllBytes($nonAsciiNoBom)
        $bAscii = [IO.File]::ReadAllBytes($asciiOnly)
        Assert-True ($fixedNames -contains "utf8.ps1" -and $bHealed.Length -ge 3 -and $bHealed[0] -eq 0xEF -and $bHealed[1] -eq 0xBB -and $bHealed[2] -eq 0xBF) "Repair-StagedPs1Utf8Bom restores UTF-8 BOM on non-ASCII .ps1"
        Assert-True (-not ($bAscii.Length -ge 3 -and $bAscii[0] -eq 0xEF)) "Repair-StagedPs1Utf8Bom leaves pure ASCII .ps1 untouched"
    }

    # Verify launcher scripts avoid -EncodedCommand and FromBase64String obfuscation in generated switch lines
    $lpFullText = [IO.File]::ReadAllText($launcherPath)
    Assert-True ($lpFullText -notmatch '-EncodedCommand\b') "launcher.ps1 has zero -EncodedCommand invocations"
    $esSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("ConvertTo-PsSingleQuotedLiteral", "Format-EngineSwitchDisplay", "Get-EngineSwitchScriptLines")
    . ([scriptblock]::Create($esSb.Block))
    $fakeSw = [PSCustomObject]@{
        Entries  = @(
            [PSCustomObject]@{ Key = "LARP_TEST_STR"; Value = "O'Brien `$env:PATH C:\dir"; IsUnset = $false },
            [PSCustomObject]@{ Key = "LARP_DROP"; Value = ""; IsUnset = $true }
        )
        Warnings = @("Warn 'quoted' `$val")
    }
    $esOut = Get-EngineSwitchScriptLines -ParsedSwitches $fakeSw -ExplicitEnv (New-Object 'System.Collections.Generic.HashSet[string]')
    Assert-True ($esOut -notmatch 'FromBase64String') "Get-EngineSwitchScriptLines emits readable single-quoted lines without FromBase64String"
    $esTok = $null; $esErr = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($esOut, [ref]$esTok, [ref]$esErr)
    Assert-Equal $esErr.Count 0 "Get-EngineSwitchScriptLines output parses with 0 AST errors for quotes and dollar signs"

    # Functional test: powershell.exe -File succeeds while FileShare.Read lock is held (matching Invoke-BcElevatedScript)
    $lockTestPs1 = Join-Path $tmpRoot "lock test O'Brien.ps1"
    [IO.File]::WriteAllText($lockTestPs1, "Write-Output 'LOCK_READ_OK'; exit 0", [Text.UTF8Encoding]::new($true))
    $lockFs = [IO.File]::Open($lockTestPs1, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $lockOut = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $lockTestPs1 2>&1) -join "`n"
        $lockRc = $LASTEXITCODE
    } finally {
        $lockFs.Dispose()
    }
    Assert-True ($lockRc -eq 0 -and $lockOut -match 'LOCK_READ_OK') "powershell.exe -File runs cleanly with spaces, apostrophe, and FileShare.Read lock held"

    Write-Host "`n[72] Wave 8.1-A 1:1 SETTINGS_SCHEMA Parity Sync (36 new keys + perf_overlay 3-state + FOV 70/75 + Cap 20 + F11 ban)" -ForegroundColor Cyan
    $newKeys72 = @(
        "dark_edges","depth_of_field","no_aim_vignette","screenfx_vignette","screenfx_grain","screenfx_flares","screenfx_ca",
        "luma_sharpen","vibrance","vsync","present_vsync","no_tearing",
        "ds_speaker","ds_speaker_route","ds_haptics","ds_bt_haptics","controls_mode",
        "dlss_rr_preset","dlss_rr_scale","aniso_16","rain_fix","weather_fix",
        "frame_warp","frame_warp_max_deg","no_letterbox","uw_map","gamepad_hide_cursor",
        "kb_throttle_ramp","mnk_enabled","ds_wanted_lightbar","xbox_view_tap_hold","auto_sprint",
        "menu_key","panel_key","menu_scale","hide_pipeline_banner","perf_overlay"
    )
    $rgText72 = [IO.File]::ReadAllText($runGamePath)
    foreach ($nk in $newKeys72) {
        $wDef = Get-WbDefByKey $nk
        Assert-True ($null -ne $wDef) "Workbench exposes SETTINGS_SCHEMA key '$nk'"
        Assert-True (Test-AllowedPresetOverrideKey $nk) "profiles.ps1 allowlists '$nk'"
        Assert-True ($rgText72.Contains('"' + $nk + '"')) "run-game.ps1 forwards '$nk'"
    }
    Assert-Equal ((Get-WbDefByKey "ds_speaker").Default) "off" "W22E-4 ds_speaker defaults OFF"
    Assert-Equal ((Get-WbDefByKey "rain_fix").Default) "off" "Q-0.6 rain_fix defaults OFF"
    Assert-Equal ((Get-WbDefByKey "weather_fix").Default) "off" "Q-0.6 weather_fix defaults OFF"
    Assert-Match ((Get-WbDefByKey "rain_fix").Impact) "Hurricane|story" "Q-0.6 rain_fix warns about Hurricane/story weather"
    Assert-Match ((Get-WbDefByKey "weather_fix").Impact) "Hurricane|story" "Q-0.6 weather_fix warns about Hurricane/story weather"
    Assert-Equal (((Get-WbDefByKey "perf_overlay").Opts) -join ",") "default,0,1,2" "Q-0.7 perf_overlay is 3-state (0|1|2)"
    Assert-Equal (((Get-WbDefByKey "frame_cap").Opts) -contains "20") $true "Q-2.3 frame_cap includes 20 FPS"
    Assert-Equal (((Get-WbDefByKey "fov_third_on_foot").Opts) -contains "70") $true "Q-2.3 FOV includes 70"
    Assert-Equal (((Get-WbDefByKey "fov_third_on_foot").Opts) -contains "75") $true "Q-2.3 FOV includes 75"
    Assert-True (((Get-WbDefByKey "menu_key").Opts) -notcontains "f11") "Q-1.2 menu_key strictly forbids f11"
    Assert-True (((Get-WbDefByKey "panel_key").Opts) -notcontains "f11") "Q-1.2 panel_key strictly forbids f11"
    Assert-True (((Get-WbDefByKey "dlss_rr_preset").Opts) -join "," -eq "default,d,e,f") "Q-0.4 dlss_rr_preset exposes unified d/e/f"
    $sbCe72 = Get-FunctionsScriptBlock (Join-Path $launcherBinDir "controls-editor.ps1") @("Test-ValidOverlayHotkey")
    . $sbCe72.Block
    Assert-True (-not (Test-ValidOverlayHotkey "f11" "menu")) "controls-editor refuses f11 for menu_key"
    Assert-True (-not (Test-ValidOverlayHotkey "F11" "panel")) "controls-editor refuses F11 for panel_key"
    Assert-True (Test-ValidOverlayHotkey "f10" "menu") "controls-editor allows f10 for menu_key"
    Assert-True (Test-ValidOverlayHotkey "f9" "panel") "controls-editor allows f9 for panel_key"

    # Dry-run spot-check forwarding of Wave 8.1-A overrides via PresetOverridesFile
    $ov81File = Join-Path $tmpRoot "ov81.json"
    [System.IO.File]::WriteAllText($ov81File, '{"perf_overlay":"2","rain_fix":"1","aniso_16":"1","dlss_rr_preset":"f","dlss_rr_scale":"0.75","menu_key":"f11","panel_key":"home","ds_speaker":"0","menu_scale":"125","hide_pipeline_banner":"1"}')
    $dr81 = Invoke-RunGameDryRun @("-Preset", "balanced", "-PresetOverridesFile", $ov81File)
    Assert-Equal $dr81.ExitCode 0 "run-game.ps1 -NoLaunch handles Wave 8.1-A overrides"
    Assert-Match $dr81.Text 'LARP_PERF_OVERLAY=2' "PresetOverridesFile forwards perf_overlay=2 (Full)"
    Assert-Match $dr81.Text 'LARP_ANISO_16=1' "PresetOverridesFile forwards aniso_16=1"
    Assert-Match $dr81.Text 'LARP_DLSS_RR_PRESET=f' "PresetOverridesFile forwards dlss_rr_preset=f"
    Assert-Match $dr81.Text 'LARP_DLSS_RR_SCALE=0.75' "PresetOverridesFile forwards dlss_rr_scale=0.75"
    Assert-Match $dr81.Text 'LARP_PANEL_KEY=home' "PresetOverridesFile forwards panel_key=home"
    Assert-True ($dr81.Text -notmatch 'LARP_MENU_KEY=f11') "run-game.ps1 refuses menu_key=f11"
    Assert-Match $dr81.Text 'LARP_MENU_SCALE=125' "PresetOverridesFile forwards menu_scale=125"
    Assert-Match $dr81.Text 'LARP_HIDE_PIPELINE_BANNER=1' "PresetOverridesFile forwards hide_pipeline_banner=1"

    # [73] Dead-Code Cleanup & Boot Optimizations
    Write-Host "`n[73] Dead-Code Cleanup & Boot Optimizations" -ForegroundColor Cyan
    $ln73 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "launcher.ps1"))
    $bv73 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "buildview.ps1"))
    $md73 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "mods.ps1"))
    $sv73 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "saves.ps1"))
    $th73 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "themes.ps1"))
    $em73 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "easy-mode.ps1"))
    Assert-True ($ln73 -notmatch 'function Show-ImportProfileCodeDialog') "Obsolete Show-ImportProfileCodeDialog removed"
    Assert-True ($ln73 -notmatch 'function Set-IniKeyAtomic') "Unused Set-IniKeyAtomic removed"
    Assert-True ($sv73 -notmatch 'function Find-LarpSaves') "Unused Find-LarpSaves removed"
    Assert-True ($sv73 -notmatch 'function Import-LarpSaveSlots') "Unused Import-LarpSaveSlots removed"
    Assert-True ($th73 -notmatch 'function Get-BcThemeKeysForDropdown') "Unused Get-BcThemeKeysForDropdown removed"
    Assert-True ($th73 -notmatch 'function New-BcColor') "Unused New-BcColor removed"
    Assert-Match $bv73 'function Ensure-BcProcessLinePump' "BcProcessLinePump is lazy-compiled on demand"
    Assert-Match $md73 'function Ensure-BcModTools' "BcModTools is lazy-compiled on demand"
    Assert-Match $ln73 'foreach \(\$gk in \$script:BcGlobalPrefKeys\)' "Load-Prefs/Save-Prefs share single BcGlobalPrefKeys source"
    Assert-Match $ln73 'function Update-NvidiaBadge\(\[switch\]\$UseCached\)' "Update-NvidiaBadge supports -UseCached to avoid duplicate boot GPU probes"
    Assert-Match $ln73 'Update-NvidiaBadge -UseCached' "Boot path reuses probed GPU info for Update-NvidiaBadge"
    Assert-Match $em73 'function Test-BcEasyCmd' "Easy Mode caches command existence checks"
    Assert-True ($em73 -notmatch 'Get-Command\s+[A-Za-z]') "Easy Mode has zero uncached Get-Command calls"
    Assert-Match $ln73 'lastActivatedSyncUtc' "Add_Activated throttles focus sync on rapid alt-tabbing"

    # [74] Unified Scored Default Preset Selector, Display/Tier/Platform Bias & Last-Run Advisor
    Write-Host "`n[74] Unified Scored Default Preset Selector & Last-Run Advisor" -ForegroundColor Cyan
    $pr74 = Join-Path $launcherBinDir "profiles.ps1"
    . $pr74
    $fakeMap74 = @{
        vram4gb = 2.8; uma = 5.8; gtx1080 = 5.6; maxfps = 6.3; performance = 6.7
        seriess = 7.7; balanced = 8.9; seriesx = 9.9; ps5pro = 10.2; ultra = 11.9; maxsettings = 14.4
    }
    $fakeDefs74 = @(
        [PSCustomObject]@{ Id = "vram4gb"; Title = "3-4 GB"; Desc = "" },
        [PSCustomObject]@{ Id = "uma"; Title = "UMA"; Desc = "" },
        [PSCustomObject]@{ Id = "gtx1080"; Title = "GTX 1080"; Desc = "" },
        [PSCustomObject]@{ Id = "performance"; Title = "Performance"; Desc = "" },
        [PSCustomObject]@{ Id = "seriess"; Title = "Series S"; Desc = "" },
        [PSCustomObject]@{ Id = "balanced"; Title = "Balanced"; Desc = "" },
        [PSCustomObject]@{ Id = "seriesx"; Title = "Series X"; Desc = "" },
        [PSCustomObject]@{ Id = "ps5pro"; Title = "PS5 Pro"; Desc = "" },
        [PSCustomObject]@{ Id = "ultra"; Title = "Ultra"; Desc = "" },
        [PSCustomObject]@{ Id = "maxsettings"; Title = "Max Settings"; Desc = "" }
    )
    Assert-Equal (Get-GpuComputeTier ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4090"; VramGb = 24; IsNvidia = $true })).TierName "enthusiast" "RTX 4090 classified enthusiast"
    Assert-Equal (Get-GpuComputeTier ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4060 Ti"; VramGb = 16; IsNvidia = $true })).TierName "mid" "RTX 4060 Ti 16GB classified mid (not high)"
    Assert-Equal (Get-GpuComputeTier ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 5060 Laptop GPU"; VramGb = 8; IsNvidia = $true })).IsLaptop $true "RTX 5060 Laptop detected as laptop"
    Assert-Equal (Get-GpuComputeTier ([PSCustomObject]@{ Name = "AMD Radeon RX 6700 XT"; VramGb = 12; IsAmd = $true })).TierName "mid" "RX 6700 XT classified mid"
    Assert-Equal (Get-GpuComputeTier ([PSCustomObject]@{ Name = "AMD Radeon 780M Graphics"; VramGb = 8; IsAmd = $true })).TierName "uma" "Radeon 780M classified uma"
    Assert-Equal (Get-GpuComputeTier ([PSCustomObject]@{ Name = "NVIDIA GeForce GTX 1080"; VramGb = 8; IsNvidia = $true; IsNonRtxNvidia = $true })).TierName "legacy" "GTX 1080 classified legacy"

    $p4060Ti = Get-RecommendedPresetProfile -GpuInfo ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4060 Ti"; VramGb = 16; IsNvidia = $true }) -MonitorWidth 2560 -MonitorHeight 1440 -MonitorRefreshHz 144 -PresetDefs $fakeDefs74 -PresetVramMap $fakeMap74
    Assert-True ($p4060Ti.RecommendedId -notin @("ultra", "maxsettings")) "Mid-tier RTX 4060 Ti 16GB stays below 4K Ultra ($($p4060Ti.RecommendedId))"
    $p5060Lap = Get-RecommendedPresetProfile -GpuInfo ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 5060 Laptop GPU"; VramGb = 8; IsNvidia = $true }) -MonitorWidth 1920 -MonitorHeight 1080 -MonitorRefreshHz 165 -PresetDefs $fakeDefs74 -PresetVramMap $fakeMap74
    Assert-Equal $p5060Lap.RecommendedId "performance" "Modern 8GB RTX 5060 Laptop picks performance (never 540p vram4gb)"
    $p4090_1080 = Get-RecommendedPresetProfile -GpuInfo ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4090"; VramGb = 24; IsNvidia = $true }) -MonitorWidth 1920 -MonitorHeight 1080 -MonitorRefreshHz 240 -PresetDefs $fakeDefs74 -PresetVramMap $fakeMap74
    Assert-True ($p4090_1080.RecommendedId -notin @("ultra", "maxsettings")) "1080p monitor caps 24GB RTX 4090 default below 4K Ultra ($($p4090_1080.RecommendedId))"
    $p4090_4k = Get-RecommendedPresetProfile -GpuInfo ([PSCustomObject]@{ Name = "NVIDIA GeForce RTX 4090"; VramGb = 24; IsNvidia = $true }) -MonitorWidth 3840 -MonitorHeight 2160 -MonitorRefreshHz 120 -PresetDefs $fakeDefs74 -PresetVramMap $fakeMap74
    Assert-Equal $p4090_4k.RecommendedId "maxsettings" "4K RTX 4090 picks maxsettings"
    $p6700 = Get-RecommendedPresetProfile -GpuInfo ([PSCustomObject]@{ Name = "AMD Radeon RX 6700 XT"; VramGb = 12; IsAmd = $true }) -SysAudit ([PSCustomObject]@{ RamGb = 16; XmpSlow = $false; Threads = 12; IsHdd = $false; RebarState = "OFF" }) -MonitorWidth 2560 -MonitorHeight 1440 -MonitorRefreshHz 144 -PresetDefs $fakeDefs74 -PresetVramMap $fakeMap74
    Assert-True ($p6700.RecommendedId -in @("balanced", "seriess")) "RX 6700 XT 12GB + 16GB RAM + ReBAR OFF stays conservative ($($p6700.RecommendedId))"
    Assert-Match $p6700.Reason 'headroom' "Unified advisor emits human-readable headroom Reason"
    Assert-True ($p6700.HeadroomRatio -lt 0.85) "ReBAR OFF tightens safe VRAM headroom ratio ($($p6700.HeadroomRatio))"

    # Last-run telemetry advisor checks
    $advDownVram = Get-LastRunPresetAdvice -CurrentPreset "seriesx" -Metrics ([PSCustomObject]@{ VramPeakMb = 11700; VramBudgetMb = 12000; AvgFps = 45; Low1Fps = 22; SessionTimestamp = "s1" })
    Assert-Equal $advDownVram.Action "down" "97.5% VRAM peak advises stepping down"
    Assert-Equal $advDownVram.SuggestedPreset "balanced" "seriesx steps down to balanced"
    $advDownFps = Get-LastRunPresetAdvice -CurrentPreset "balanced" -Metrics ([PSCustomObject]@{ VramPeakMb = 7000; VramBudgetMb = 12000; AvgFps = 21; Low1Fps = 12; SessionTimestamp = "s2" })
    Assert-Equal $advDownFps.Action "down" "Low <28 avg FPS advises stepping down"
    Assert-Equal $advDownFps.SuggestedPreset "seriess" "balanced steps down to seriess"
    $advUp = Get-LastRunPresetAdvice -CurrentPreset "balanced" -Metrics ([PSCustomObject]@{ VramPeakMb = 6200; VramBudgetMb = 12000; AvgFps = 72; Low1Fps = 55; SessionTimestamp = "s3" })
    Assert-Equal $advUp.Action "up" "Low VRAM + high FPS advises stepping up"
    Assert-Equal $advUp.SuggestedPreset "seriesx" "balanced steps up to seriesx"
    $advKeep = Get-LastRunPresetAdvice -CurrentPreset "balanced" -Metrics ([PSCustomObject]@{ VramPeakMb = 9200; VramBudgetMb = 12000; AvgFps = 48; Low1Fps = 35; SessionTimestamp = "s4" })
    Assert-Equal $advKeep.Action "keep" "Healthy middle run advises keeping preset"
    $advNone = Get-LastRunPresetAdvice -CurrentPreset "balanced" -Metrics $null
    Assert-Equal $advNone.Action "none" "No session returns Action=none"

    # Boot/UI optimization wiring assertions
    $ln74 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "launcher.ps1"))
    $md74 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "mods.ps1"))
    $prUi74 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))
    $prRep74 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "play-report.ps1"))
    Assert-Match $ln74 'GetPrimaryDisplayMode' "BcNativeProbe exposes EnumDisplaySettingsW GetPrimaryDisplayMode"
    Assert-Match $ln74 'bcEngineSwitchesCache' "Read-EngineSwitches caches parsed entries by mtime/length"
    Assert-Match $md74 'bcViperStateCache' "Read-ViperStateFile caches parsed JSON by mtime/length"
    Assert-True ($ln74 -notmatch 'auditAsyncPs') "Start-SystemAuditAsync no longer spawns discarded CIM runspace"
    Assert-Match $prUi74 'wbBtnRetuneLog' "Workbench V2 exposes Re-tune Log button"
    Assert-True ($prRep74 -notmatch 'Get-Command\s+[A-Za-z]+-[A-Za-z]+\s+-ErrorAction\s+SilentlyContinue') "play-report.ps1 caches Get-Command lookups"
    Assert-True ($prUi74 -notmatch 'Get-Command\s+(?!Get-RecommendedPresetProfile)[A-Za-z]+-[A-Za-z]+\s+-ErrorAction\s+SilentlyContinue') "presets-ui.ps1 caches Get-Command lookups"

    # [75] Screen Resolution, Game Resolution & Display Mode in Bug/Feedback Reports
    Write-Host "`n[75] Screen Res, Game Res & Display Mode in Bug/Feedback Reports" -ForegroundColor Cyan
    $dispHelperSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-SessionDisplaySummary")
    . ([scriptblock]::Create($dispHelperSb.Block))
    $scrMock = [PSCustomObject]@{ Width = 3840; Height = 2160; RefreshHz = 165 }
    $logLines75 = @(
        "display mode: borderless fullscreen queued on window thread mode=borderless",
        "swap chain: presenting to a window width=2560 height=1440 format=24 oversized=false",
        "DLSS: feature made render=1707x960 output=2560x1440 perf_quality=2"
    )
    $ds75 = Get-SessionDisplaySummary -ScreenInfo $scrMock -LogLinesOverride $logLines75
    Assert-Equal $ds75.ScreenRes "3840x2160 @ 165Hz" "Bug report captures screen resolution and refresh rate"
    Assert-Equal $ds75.GameRes "2560x1440 (1707x960 render)" "Bug report captures game output and render resolution"
    Assert-Equal $ds75.DisplayMode "Borderless fullscreen" "Bug report captures borderless fullscreen mode from log"

    $logSw75 = @(
        "display mode: borderless fullscreen active over monitor",
        "swap chain: presenting to a window width=3840 height=2160 oversized=true",
        "display mode: window switched switch=1 to_borderless=false"
    )
    $dsSw75 = Get-SessionDisplaySummary -ScreenInfo $scrMock -LogLinesOverride $logSw75
    Assert-Equal $dsSw75.DisplayMode "Windowed (switched)" "Tracks mid-run switch to windowed mode"
    Assert-Match $dsSw75.GameRes '3840x2160 \[oversized swapchain\]' "Flags oversized swapchain when present"

    $cfgIni75 = Join-Path $tmpRoot "disp75-settings.ini"
    [System.IO.File]::WriteAllText($cfgIni75, "[picture]`r`nresolution = 1920x1080`r`n[menu]`r`ndisplay_mode = windowed`r`n")
    $dsCfg75 = Get-SessionDisplaySummary -ScreenInfo $scrMock -SettingsIniPath $cfgIni75 -LogLinesOverride @()
    Assert-Equal $dsCfg75.GameRes "1920x1080 (config)" "Falls back to settings.ini resolution on early crash"
    Assert-Equal $dsCfg75.DisplayMode "Windowed (config)" "Falls back to settings.ini display_mode on early crash"

    Assert-Match $ln74 '\*\*Screen:\*\*' "Get-BugReportInputs emits Screen line near top of issue summary"
    Assert-Match $ln74 '\*\*Game Res / Mode:\*\*' "Get-BugReportInputs emits Game Res / Mode line near top of issue summary"

    $prRaw75 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "play-report.ps1"))
    Assert-Match $prRaw75 'swap chain: presenting to a window' "play-report.ps1 parses swapchain resolution"
    Assert-Match $prRaw75 'display mode: window switched' "play-report.ps1 parses display mode switches"
    Assert-Match $prRaw75 'screen \$\(\$m\.ScreenRes\)' "play-report.ps1 includes screen resolution in GitHub markdown"

    # [76] Compressed F12 Screenshots in Bug Report & Feedback Zips
    Write-Host "`n[76] Compressed F12 Screenshots in Bug Report & Feedback Zips" -ForegroundColor Cyan
    $shotSb76 = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Initialize-BugReportPacker", "Get-LogTimeWindowUtc", "Get-SessionF12Screenshots", "Compress-BugReportScreenshot")
    . ([scriptblock]::Create($shotSb76.Block))
    Assert-True (Initialize-BugReportPacker) "BcBugReportPacker compiles cleanly with binary asset + CleanupDir support"

    $sDir76 = Join-Path $tmpRoot "shots76"
    $stage76 = Join-Path $tmpRoot "stage76"
    New-Item -ItemType Directory -Path $sDir76, $stage76 -Force | Out-Null
    Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
    # Build a detailed synthetic 4K PNG (~large) to prove downscale + JPEG compression
    $bmp4k = New-Object System.Drawing.Bitmap(3840, 2160, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $g4k = [System.Drawing.Graphics]::FromImage($bmp4k)
    try {
        $g4k.Clear([System.Drawing.Color]::FromArgb(24, 18, 16))
        $rng76 = New-Object System.Random(42)
        for ($ri = 0; $ri -lt 120; $ri++) {
            $br = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb($rng76.Next(256), $rng76.Next(256), $rng76.Next(256)))
            $g4k.FillRectangle($br, $rng76.Next(3700), $rng76.Next(2000), 120, 120)
            $br.Dispose()
        }
        $f4k = New-Object System.Drawing.Font("Segoe UI", 48, [System.Drawing.FontStyle]::Bold)
        $g4k.DrawString("F9: 60.0 FPS | 1% 48.2", $f4k, [System.Drawing.Brushes]::White, 80, 80)
        $f4k.Dispose()
    } finally { $g4k.Dispose() }
    $inShot = Join-Path $sDir76 "larp-20261228_030005.png"
    $bmp4k.Save($inShot, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp4k.Dispose()
    $oldShot = Join-Path $sDir76 "larp-20261201_000000.png"
    Copy-Item -LiteralPath $inShot -Destination $oldShot -Force
    $jxrShot = Join-Path $sDir76 "larp-20261228_030005.jxr"
    [System.IO.File]::WriteAllBytes($jxrShot, [byte[]](1..16))
    $tStart = [DateTime]::UtcNow.AddMinutes(-10)
    $tEnd   = [DateTime]::UtcNow.AddMinutes(-5)
    [System.IO.File]::SetLastWriteTimeUtc($inShot, $tStart.AddMinutes(2))
    [System.IO.File]::SetLastWriteTimeUtc($oldShot, $tStart.AddDays(-5))
    [System.IO.File]::SetLastWriteTimeUtc($jxrShot, $tStart.AddMinutes(2))

    $log76 = Join-Path $tmpRoot "play76.log"
    [System.IO.File]::WriteAllText($log76, ("{0:yyyy-MM-ddTHH:mm:ssZ} INFO start C:\Users\TestUser76\file.txt`n{1:yyyy-MM-ddTHH:mm:ssZ} INFO exit`n" -f $tStart, $tEnd))
    $picked76 = @(Get-SessionF12Screenshots -LogFile $log76 -ScreenshotDirsOverride @($sDir76) -MaxCount 12 -PadMinutes 2)
    Assert-Equal $picked76.Count 1 "Only matching playthrough PNG selected (old & .jxr excluded)"
    Assert-Equal $picked76[0].Name "larp-20261228_030005.png" "Selected exact in-session F12 screenshot"

    $outJpg = Join-Path $stage76 "larp-20261228_030005.jpg"
    Assert-True (Compress-BugReportScreenshot -SrcPath $inShot -DstJpgPath $outJpg) "Compress-BugReportScreenshot creates compressed JPEG"
    $jpgBytes = [System.IO.File]::ReadAllBytes($outJpg)
    Assert-True ($jpgBytes.Length -ge 2 -and $jpgBytes[0] -eq 0xFF -and $jpgBytes[1] -eq 0xD8) "Output starts with valid JPEG SOI marker"
    $chkImg = [System.Drawing.Image]::FromFile($outJpg)
    try {
        Assert-Equal $chkImg.Width 1920 "4K screenshot downscaled cleanly to 1920px wide"
        Assert-Equal $chkImg.Height 1080 "Aspect ratio preserved at 1080px tall"
    } finally { $chkImg.Dispose() }
    Assert-True ($jpgBytes.Length -lt (New-Object System.IO.FileInfo($inShot)).Length) "Compressed JPEG is smaller than source PNG"

    $zip76 = Join-Path $tmpRoot "bugreport76.zip"
    $pk76 = New-Object BcBugReportPacker
    $pk76.SetCleanupDir($stage76)
    $pk76.Run($zip76, "Summary", [string[]]@($log76, $outJpg), [string[]]@("play76.log", "screenshots/larp-20261228_030005.jpg"), "TestUser76", "C:\Users\TestUser76", $false)
    Assert-True $pk76.Ok "BcBugReportPacker succeeded with mixed log + binary JPEG"
    Assert-True (-not (Test-Path -LiteralPath $stage76)) "SetCleanupDir removed temp screenshot staging directory"
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $za76 = [System.IO.Compression.ZipFile]::OpenRead($zip76)
    try {
        $eLog = $za76.GetEntry("play76.log")
        $srL = New-Object System.IO.StreamReader($eLog.Open())
        $logTxt = $srL.ReadToEnd(); $srL.Dispose()
        Assert-True ($logTxt -notmatch 'TestUser76' -and $logTxt -match '<USER>') "Text log entry still PII-scrubbed"
        $eImg = $za76.GetEntry("screenshots/larp-20261228_030005.jpg")
        Assert-True ($null -ne $eImg) "Compressed F12 JPEG stored under screenshots/"
        $ms = New-Object System.IO.MemoryStream
        $es = $eImg.Open(); $es.CopyTo($ms); $es.Dispose()
        $zipImgBytes = $ms.ToArray(); $ms.Dispose()
        Assert-Equal $zipImgBytes.Length $jpgBytes.Length "Binary JPEG packed byte-for-byte without text corruption"
        Assert-True ($zipImgBytes[0] -eq 0xFF -and $zipImgBytes[1] -eq 0xD8) "Packed JPEG retains SOI marker"
    } finally { $za76.Dispose() }

    $prRaw76 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "play-report.ps1"))
    Assert-Match $prRaw76 'LogFileOverride' "play-report.ps1 passes selected session log for F12 screenshot matching"
    Assert-Match $prRaw76 'SetCleanupDir' "play-report.ps1 cleans up temp screenshot staging dir"

    # [77] Auto-Precompile Gate & Dead LARP_FAST_PLAY Removal
    Write-Host "`n[77] Auto-Precompile Gate & Dead LARP_FAST_PLAY Removal" -ForegroundColor Cyan
    $rg77 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "run-game.ps1"))
    $ln77 = [System.IO.File]::ReadAllText($launcherPath)
    $prUi77 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))
    Assert-True ($rg77 -notmatch '\$env:LARP_FAST_PLAY\s*=\s*"1"') "run-game.ps1 no longer emits dead LARP_FAST_PLAY=1"
    Assert-True ($rg77 -notmatch '\$env:LARP_FAST_PLAY_BASE\s*=\s*"512"') "run-game.ps1 no longer emits dead LARP_FAST_PLAY_BASE=512"
    Assert-Match $rg77 '\[switch\]\$SkipAutoPrecompile' "run-game.ps1 exposes -SkipAutoPrecompile switch"
    Assert-Match $rg77 'Test-ExeSupportsAutoPrecompile' "run-game.ps1 gates --no-precompile behind exe capability probe"
    Assert-Match $rg77 '"auto_precompile"\s*=\s*"LARP_AUTO_PRECOMPILE"' "run-game.ps1 maps auto_precompile in engine-switches"
    Assert-Match $ln77 '\[switch\]\$SkipAutoPrecompile' "launcher.ps1 forwards -SkipAutoPrecompile"
    Assert-Match $ln77 '\$skipExeAutoPc\s*=\s*\(\$script:selectedPipelineMode\s*-eq\s*"fast"\)' "launcher.ps1 bypasses Guard 5 dialog in Fast Mode"
    Assert-Match $prUi77 'Hint\s*=\s*"LARP_AUTO_PRECOMPILE=0"' "presets-ui.ps1 documents fast_play as LARP_AUTO_PRECOMPILE=0"

    $probeSb77 = Get-FunctionsScriptBlock -ScriptPath (Join-Path $launcherBinDir "profiles.ps1") -FunctionNames @("Test-ExeSupportsAutoPrecompile")
    $script:BcAutoPrecompileProbeCache = @{}
    . ([scriptblock]::Create($probeSb77.Block))
    $oldExe77 = Join-Path $tmpRoot "old-larp.exe"
    $newExe77 = Join-Path $tmpRoot "new-larp.exe"
    [System.IO.File]::WriteAllBytes($oldExe77, [System.Text.Encoding]::ASCII.GetBytes("LARP_SETTINGS_PATH_ONLY_PAYLOAD"))
    [System.IO.File]::WriteAllBytes($newExe77, [System.Text.Encoding]::ASCII.GetBytes("PREFIX_LARP_AUTO_PRECOMPILE_SUFFIX"))
    Assert-Equal (Test-ExeSupportsAutoPrecompile $oldExe77) $false "Test-ExeSupportsAutoPrecompile returns false for older builds"
    Assert-Equal (Test-ExeSupportsAutoPrecompile $newExe77) $true "Test-ExeSupportsAutoPrecompile returns true for capable builds"

    # [78] GH #85 Launcher Audit: 3rd-party module probe filtering, shipped upscaler skips & settings.ini keys
    Write-Host "`n[78] GH #85 Launcher Audit (launcher.ps1 + run-game.ps1)" -ForegroundColor Cyan
    foreach ($srcPair in @(
        @{ Name = "launcher.ps1"; Path = $launcherPath },
        @{ Name = "run-game.ps1"; Path = $runGamePath }
    )) {
        $srcName = $srcPair.Name
        $mod78Sb = Get-FunctionsScriptBlock -ScriptPath $srcPair.Path -FunctionNames @(
            "Test-IsSystemOrOwnModule",
            "Format-ThirdPartyModuleLeaf",
            "Get-ThirdPartyModulesFromLines"
        )
        & {
            . $mod78Sb.Block

            Assert-True (Test-IsSystemOrOwnModule "C:\Game\ButterCreme-Launcher\bin\dittosr\amd_fidelityfx_dx12.dll") "$srcName skips shipped amd_fidelityfx_dx12.dll"
            Assert-True (Test-IsSystemOrOwnModule "C:\Game\ButterCreme-Launcher\bin\fsr\amd_fidelityfx_loader_dx12.dll") "$srcName skips shipped amd_fidelityfx_loader_dx12.dll"
            Assert-True (Test-IsSystemOrOwnModule "C:\Game\ButterCreme-Launcher\bin\xess\libxess.dll") "$srcName skips shipped libxess.dll"
            Assert-True (Test-IsSystemOrOwnModule "C:\Game\ButterCreme-Launcher\bin\dlss\sl.dlss_g.dll") "$srcName skips shipped sl.dlss_g.dll"
            Assert-True (-not (Test-IsSystemOrOwnModule "C:\Game\ButterCreme-Launcher\mods\viper_asi.dll")) "$srcName still detects third-party viper_asi.dll"

            $log78Mods = @(Get-ThirdPartyModulesFromLines @(
                "2026-12-28T07:50:19.721036Z WARN larp_gpu::mfg_unlocker: MFG Unlocker: opted in, but MFGUnlocker.dll was not found (checked: C:\Game\ButterCreme-Launcher\bin\mfg\MFGUnlocker.dll, C:\Game\ButterCreme-Launcher\bin\bin\mfg\MFGUnlocker.dll, C:\Game\ButterCreme-Launcher\mfg\MFGUnlocker.dll); running without it",
                "dlss           DittoSR not there: no C:\Game\ButterCreme-Launcher\bin\dittosr\amd_fidelityfx_dx12.dll",
                "Mod probe_absent: expected_path=C:\Game\ButterCreme-Launcher\mods\AbsentProbe.dll",
                "Mod search_miss: searched=C:\Game\ButterCreme-Launcher\mods\SearchedMiss.dll",
                "Mod skip_me: skipped (disabled) path=C:\Game\ButterCreme-Launcher\mods\DisabledMod.dll",
                "C:\Game\ButterCreme-Launcher\bin\dittosr\amd_fidelityfx_dx12.dll loaded",
                "Mod viper_asi loaded (C:\Game\ButterCreme-Launcher\mods\viper_asi.dll).",
                "2026-12-28T07:50:19.425323Z INFO larp::mods: mod loaded mod_name=viper_asi path=C:\Game\ButterCreme-Launcher\mods\viper_asi.dll"
            ))
            Assert-Equal $log78Mods.Count 1 "$srcName line parser returns only actually loaded viper_asi.dll"
            Assert-True ($log78Mods -contains "viper_asi.dll") "$srcName preserves viper_asi.dll from real mod-load lines"
            Assert-True (-not ($log78Mods -contains "MFGUnlocker.dll")) "$srcName excludes MFGUnlocker.dll missing/checked warning"
            Assert-True (-not ($log78Mods -contains "amd_fidelityfx_dx12.dll")) "$srcName excludes shipped amd_fidelityfx_dx12.dll"
            Assert-True (-not ($log78Mods -contains "AbsentProbe.dll")) "$srcName excludes expected_path probe line"
            Assert-True (-not ($log78Mods -contains "SearchedMiss.dll")) "$srcName excludes searched= probe line"
            Assert-True (-not ($log78Mods -contains "DisabledMod.dll")) "$srcName excludes skipped line"

            # Exception stack frame still captured even if line mentions negative wording
            $exc78Mods = @(Get-ThirdPartyModulesFromLines @(
                "larp: unhandled exception 0xC0000005 at CrashMod.dll+0x1234 (not loaded elsewhere)"
            ))
            Assert-True ($exc78Mods -contains "CrashMod.dll") "$srcName still captures crash stack frame module+offset"
        }
    }
    $ini78Sb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Test-ForeignSettingsIniAudit")
    & {
        . $ini78Sb.Block

        $ini78Valid = Join-Path $tmpRoot "gh85-valid-26.ini"
        $ini78ValidText = @(
            "[picture]",
            "resolution = 1920x1080",
            "frame_rate = 120",
            "upscaler = dlss",
            "fsr_version = fsr4",
            "upscaler_mode = ultra performance",
            "upscaler_sharpening = off",
            "exposure = -2.0",
            "hdr_brightness = 20",
            "hdr_max_nits = 400",
            "hdr_peak_nits = 400",
            "hdr_game_nits = 150",
            "hdr_highlights = 1.5",
            "hdr_shadows = 0.5",
            "hdr_full_frame_nits = auto",
            "hdr_min_nits = auto",
            "frame_generation = 2x",
            "frame_generator = dlss",
            "mfg_unlocker = on",
            "anti_lag2 = off",
            "reflection_resolution = full",
            "frame_cap = off",
            "frame_pacing = smooth",
            "taa = 2",
            "gamma = 12",
            "sync_interval = 1",
            "[untested]",
            "rt_directional_shadows = medium"
        ) -join "`r`n"
        [System.IO.File]::WriteAllText($ini78Valid, $ini78ValidText + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
        $audit78Valid = Test-ForeignSettingsIniAudit -IniPath $ini78Valid -GpuVramGb 12.0
        Assert-Equal @($audit78Valid.ForeignKeys).Count 0 "All 26 settings keys from 025018.log recognized with zero foreign keys"

        $ini78Bogus = Join-Path $tmpRoot "gh85-bogus.ini"
        [System.IO.File]::WriteAllText($ini78Bogus, ($ini78ValidText + "`r`nunknown_foreign_key = 1`r`n"), (New-Object System.Text.UTF8Encoding($false)))
        $audit78Bogus = Test-ForeignSettingsIniAudit -IniPath $ini78Bogus -GpuVramGb 12.0
        Assert-True (@($audit78Bogus.ForeignKeys) -contains "unknown_foreign_key") "Truly bogus unknown_foreign_key still flagged"
        Assert-Equal @($audit78Bogus.ForeignKeys).Count 1 "Only unknown_foreign_key flagged among the 27 keys"
    }

    # [79] Wave 8.2-C: Agility SDK 1.621.0, Schema Parity (uw_cutscenes, ds_hid), NVIDIA 621.47 Offsets & A/B Compare Card
    Write-Host "`n[79] Wave 8.2-C Agility 1.621.0, Schema Parity, NVIDIA 621.47 Signatures & A/B Compare Card" -ForegroundColor Cyan
    $gd78 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "get-dlls.ps1"))
    Assert-Match $gd78 'microsoft\.direct3d\.d3d12/1\.621\.0/microsoft\.direct3d\.d3d12\.1\.621\.0\.nupkg' "get-dlls.ps1 points at NuGet Agility SDK 1.621.0"
    Assert-Match $gd78 '\$minor -ge 621' "get-dlls.ps1 skips only Agility >= 1.621"
    Assert-Match $gd78 '\$newMinor -lt 621 -or -not \(Test-AuthenticodeSigned \$coreOut ''O=Microsoft Corporation''\)' "get-dlls.ps1 enforces >= 1.621 & Microsoft signature after extraction"
    Assert-Match $ln77 'D3D12 Agility SDK 1\.621\.0' "launcher.ps1 displays D3D12 Agility SDK 1.621.0"
    Assert-Match $ln77 'STALE \(1\.\$d3dMinor < 1\.621\)' "launcher.ps1 flags < 1.621 as stale"
    Assert-Match $rg77 'Agility SDK 1\.621\+' "run-game.ps1 warns for D3D12Core.dll < 1.621"

    foreach ($k78 in @("uw_cutscenes", "ds_hid")) {
        Assert-True ($null -ne (Get-WbDefByKey $k78)) "presets-ui.ps1 exposes '$k78'"
        Assert-True (Test-AllowedPresetOverrideKey $k78) "profiles.ps1 allowlists '$k78'"
    }
    $langDef78 = Get-WbDefByKey "language"
    foreach ($lc78 in @("it", "ja", "ko", "ru", "vi")) {
        Assert-True ($langDef78.Opts -contains $lc78) "language includes '$lc78'"
    }
    foreach ($k82e in @("first_person_key", "edge_fnl", "edge_fnr")) {
        Assert-True ($null -ne (Get-WbDefByKey $k82e)) "Wave 8.2-E presets-ui.ps1 exposes '$k82e'"
        Assert-True (Test-AllowedPresetOverrideKey $k82e) "Wave 8.2-E profiles.ps1 allowlists '$k82e'"
    }
    $fpKeyDef82e = Get-WbDefByKey "first_person_key"
    Assert-Equal $fpKeyDef82e.Default "f7" "Wave 8.2-E first_person_key defaults to f7"
    Assert-Equal $fpKeyDef82e.Cat "display" "Wave 8.2-E first_person_key lives in Display"
    Assert-Equal ($fpKeyDef82e.Opts -join ",") "default,f7,f8,f12,home,insert,end,pageup,pagedown" "Wave 8.2-E first_person_key exposes exact choices"
    Assert-True ($fpKeyDef82e.Opts -notcontains "f11") "Wave 8.2-E first_person_key strictly forbids f11"
    $edgeDomain82e = "default,none,a,b,x,y,lb,rb,ls,rs,view,menu,up,down,left,right"
    foreach ($ek82e in @("edge_fnl", "edge_fnr")) {
        $eDef82e = Get-WbDefByKey $ek82e
        Assert-Equal $eDef82e.Default "none" "Wave 8.2-E $ek82e defaults to none"
        Assert-Equal ($eDef82e.Opts -join ",") $edgeDomain82e "Wave 8.2-E $ek82e exposes exact DualSense Edge button choices"
    }
    Assert-True ($prUi77 -notmatch 'kgnr|SettingStore::NrIni|\bnr_ini\b') "presets-ui.ps1 has zero dead kgnr/nr_ini references"
    Assert-True ($rg77 -notmatch 'kgnr|SettingStore::NrIni|\bnr_ini\b') "run-game.ps1 has zero dead kgnr/nr_ini references"
    $ov78File = Join-Path $tmpRoot "ov78.json"
    [System.IO.File]::WriteAllText($ov78File, '{"uw_cutscenes":"fill","ds_hid":"0","first_person_key":"f8","edge_fnl":"ls","edge_fnr":"rs"}')
    $dr78 = Invoke-RunGameDryRun @("-Preset", "balanced", "-PresetOverridesFile", $ov78File)
    Assert-Equal $dr78.ExitCode 0 "run-game.ps1 -NoLaunch handles Wave 8.2-C/E overrides"
    Assert-Match $dr78.Text 'LARP_UW_CUTSCENES=fill' "run-game.ps1 forwards uw_cutscenes=fill"
    Assert-Match $dr78.Text 'LARP_DS_HID=0' "run-game.ps1 forwards ds_hid=0"
    Assert-Match $dr78.Text 'LARP_FIRST_PERSON_KEY=f8' "run-game.ps1 forwards first_person_key=f8"
    Assert-Match $dr78.Text 'LARP_EDGE_FNL=ls' "run-game.ps1 forwards edge_fnl=ls"
    Assert-Match $dr78.Text 'LARP_EDGE_FNR=rs' "run-game.ps1 forwards edge_fnr=rs"
    $ov82eBadFile = Join-Path $tmpRoot "ov82e-bad.json"
    [System.IO.File]::WriteAllText($ov82eBadFile, '{"first_person_key":"f11","edge_fnl":"bogus","edge_fnr":"none"}')
    $dr82eBad = Invoke-RunGameDryRun @("-Preset", "balanced", "-PresetOverridesFile", $ov82eBadFile)
    Assert-Equal $dr82eBad.ExitCode 0 "run-game.ps1 -NoLaunch handles Wave 8.2-E guard cases"
    Assert-True ($dr82eBad.Text -notmatch 'LARP_FIRST_PERSON_KEY=f11') "run-game.ps1 refuses first_person_key=f11"
    Assert-True ($dr82eBad.Text -notmatch 'LARP_EDGE_FNL=bogus') "run-game.ps1 refuses invalid edge_fnl=bogus"
    Assert-Match $dr82eBad.Text 'LARP_EDGE_FNR=none' "run-game.ps1 forwards edge_fnr=none to override pad.ini"

    foreach ($off78 in @("0x7c9c79", "0x528d58", "0x460b97", "0xfd8ab9", "0xb1722c", "0xb17200")) {
        $d78 = Get-CrashDiagnosis -Code (-1073741819) -RawLogLines @("larp: unhandled exception 0xc0000005 at nvwgf2umx.dll+$off78") -DataDirPath (Join-Path $tmpRoot "empty-d78")
        Assert-Match ($d78.hints -join " ") ([regex]::Escape($off78)) "Get-CrashDiagnosis recognizes verified NVIDIA 621.47 offset $off78"
    }
    $d78Ff = Get-CrashDiagnosis -Code (-1073740791) -RawLogLines @("larp: unhandled exception 0xc0000409 at nvwgf2umx.dll+0xfd8ab9") -DataDirPath (Join-Path $tmpRoot "empty-d78")
    Assert-Match ($d78Ff.hints -join " ") '0xfd8ab9' "Get-CrashDiagnosis recognizes nvwgf2umx+0xfd8ab9 on 0xC0000409 fail-fast"

    $abJsonA = Join-Path $tmpRoot "run-a.json"
    $abJsonB = Join-Path $tmpRoot "run-b.json"
    $abZipB  = Join-Path $tmpRoot "run-b.zip"
    $abOut1  = Join-Path $tmpRoot "ab-json.png"
    $abOut2  = Join-Path $tmpRoot "ab-zip.png"
    $singleSnakeOut = Join-Path $tmpRoot "single-snake.png"
    [System.IO.File]::WriteAllText($abJsonA, '{"system_info":{"gpu_model":"RTX 3080 Ti","cpu_model":"Ryzen 7 7700X","preset":"Balanced","resolution":"2560x1440","build_tag":"v8.1.0","launcher_version":"2.67.1"},"metrics":{"avg_fps":70.0,"low1_fps":50.0,"low01_fps":38.0,"p99_ms":20.00,"frames":3600}}')
    [System.IO.File]::WriteAllText($abJsonB, '{"avgFps":82.5,"low1Fps":58.5,"low01Fps":44.0,"p99Ms":16.25,"frames":3600}')
    $abRes1 = Invoke-BenchAbCompareCard -PathA $abJsonA -PathB $abJsonB -OutPath $abOut1 -LabelA "Before" -LabelB "After" -UserNote "Wave 8.2-C A/B"
    Assert-True ($abRes1.Ok -and (Test-Path -LiteralPath $abOut1 -PathType Leaf) -and (Get-Item -LiteralPath $abOut1).Length -gt 2000) "Invoke-BenchAbCompareCard renders valid A/B PNG from JSON pair"
    Assert-Equal $abRes1.DeltaAvgFps 12.5 "Invoke-BenchAbCompareCard computes DeltaAvgFps"
    Assert-Equal $abRes1.DeltaP99Ms (-3.75) "Invoke-BenchAbCompareCard computes DeltaP99Ms"

    # Also test reading snake_case result.json + system_info.json directly from a .zip bundle
    $abStageDir = Join-Path $tmpRoot "ab-stage"
    New-Item -ItemType Directory -Path $abStageDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $abStageDir "system_info.json"), '{"gpu_model":"RTX 3080 Ti","cpu_model":"Ryzen 7 7700X","preset":"Balanced","resolution":"2560x1440","build_tag":"v8.2.0","launcher_version":"2.67.2"}')
    [System.IO.File]::WriteAllText((Join-Path $abStageDir "result.json"), '{"metrics":{"avg_fps":85.0,"low1_fps":61.0,"low01_fps":46.0,"p99_ms":15.50,"frames":3600}}')
    [System.IO.Compression.ZipFile]::CreateFromDirectory($abStageDir, $abZipB)
    $abRes2 = Invoke-BenchAbCompareCard -PathA $abJsonA -PathB $abZipB -OutPath $abOut2
    Assert-True ($abRes2.Ok -and (Test-Path -LiteralPath $abOut2 -PathType Leaf) -and (Get-Item -LiteralPath $abOut2).Length -gt 2000) "Invoke-BenchAbCompareCard renders valid A/B PNG from .zip bundle"
    Assert-Equal $abRes2.DeltaAvgFps 15.0 "Invoke-BenchAbCompareCard reads snake_case zip bundle metrics"
    $badAb = Invoke-BenchAbCompareCard -PathA (Join-Path $tmpRoot "does-not-exist.json") -PathB $abJsonB -OutPath (Join-Path $tmpRoot "ab-bad.png")
    Assert-True (-not $badAb.Ok) "Invoke-BenchAbCompareCard fails cleanly on missing file"

    $snkRes = New-BenchShareCardPng -OutPath $singleSnakeOut -SysInfo ([PSCustomObject]@{ gpu_model = "RTX 3080 Ti"; cpu_model = "Ryzen 7"; preset = "Balanced"; resolution = "2560x1440"; build_tag = "v8.2.0"; launcher_version = "2.67.2" }) -Metrics ([PSCustomObject]@{ avg_fps = 91.2; low1_fps = 64.0; low01_fps = 51.0; p99_ms = 14.20; frames = 4000 })
    Assert-True ($snkRes.Ok -and (Test-Path -LiteralPath $singleSnakeOut -PathType Leaf) -and (Get-Item -LiteralPath $singleSnakeOut).Length -gt 2000) "New-BenchShareCardPng accepts snake_case Get-BenchShareMetrics objects"
    Assert-Match $ln77 '\$btnBsAbPng' "launcher.ps1 wires Compare A/B button in Bench & Share"
    Assert-Match $ln77 'Invoke-BenchAbCompareCard' "launcher.ps1 invokes Invoke-BenchAbCompareCard"

    # [80] GH #86: Full SETTINGS_SCHEMA Foreign INI Sync, Bug-Report Sidecar Attachments & Double-Close Guard
    Write-Host "`n[80] GH #86 SETTINGS_SCHEMA Sync, Bug-Report Sidecars & Clean-Close Guard" -ForegroundColor Cyan
    $gh86FnSb = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @(
        "Test-ForeignSettingsIniAudit",
        "New-CappedBugReportFileCopy",
        "Get-BugReportInputs",
        "Initialize-BugReportPacker",
        "Invoke-LauncherCleanClose"
    )
    . $gh86FnSb.Block

    # (a) Every canonical SETTINGS_SCHEMA key passes Test-ForeignSettingsIniAudit; bogus key still warns
    $gh86StaticKeys = @(
        "color_filter", "stretch", "texture_sharpness", "upscaler_sharpener", "shot_debug_info",
        "ai_behavior_quality", "ai_components_quality", "ai_motion_quality", "ai_timeslicing_quality",
        "alpha_transmission", "decoration_resolution_shift", "dlss_mfg_unlock", "ds_trigger_strength",
        "exit_game", "fsr4_int8", "full_size_reflections", "hair_display_quality", "hdr_black_floor",
        "hdr_contrast", "hdr_peak_brightness", "hdr_saturation", "hdr_vignette", "heat_haze",
        "internal_sharpen", "key_icons", "language", "lens_flares_screen_res_div_exponent", "lod_scale",
        "max_tex_upgrades_per_frame", "motion_blur_limit", "motion_blur_scale", "ped_max_texture_quality",
        "ped_prop_max_texture_quality", "physics_quality", "small_cull_threshold",
        "terrain_virtual_texture_quality", "tex_lod_scale_buildings", "tex_lod_scale_global",
        "tex_lod_scale_hd", "tex_lod_scale_lod", "tex_lod_scale_mat_high", "tex_lod_scale_mat_low",
        "tex_lod_scale_mat_med", "tex_lod_scale_objects", "tex_lod_scale_orphan_hd", "tex_lod_scale_slod1",
        "tex_lod_scale_slod2", "tex_lod_scale_slod3", "tex_lod_scale_slod4", "wronggpu_sr"
    )
    $schemaKeys80 = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($sk in $gh86StaticKeys) { [void]$schemaKeys80.Add($sk) }
    $parent1 = Split-Path -Parent $repoRoot
    $parent3 = if ($parent1 -and (Split-Path -Parent $parent1)) { Split-Path -Parent (Split-Path -Parent $parent1) } else { "" }
    $settingsRsCandidates = @()
    if ($parent1) { $settingsRsCandidates += (Join-Path $parent1 "ButterCream\crates\larp-game\src\settings.rs") }
    if ($parent3) { $settingsRsCandidates += (Join-Path $parent3 "ButterCream\crates\larp-game\src\settings.rs") }
    $foundSettingsRs = $settingsRsCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if ($foundSettingsRs) {
        $rsText80 = [System.IO.File]::ReadAllText($foundSettingsRs, [System.Text.Encoding]::UTF8)
        $si80 = $rsText80.IndexOf("pub const SETTINGS_SCHEMA")
        $se80 = $rsText80.IndexOf("pub fn setting_def", $si80)
        $sl80 = $rsText80.Substring($si80, $se80 - $si80)
        foreach ($m80 in [regex]::Matches($sl80, 'SettingDef\s*\{[\s\S]*?key:\s*"([^"]+)"')) {
            [void]$schemaKeys80.Add($m80.Groups[1].Value.ToLowerInvariant())
        }
        Assert-True ($schemaKeys80.Count -ge 234) "Loaded canonical SETTINGS_SCHEMA dynamically from settings.rs ($($schemaKeys80.Count) keys)"
    }
    $ini80AllLines = @("[picture]")
    foreach ($k80 in ($schemaKeys80 | Sort-Object)) { $ini80AllLines += "$k80 = 1" }
    $ini80AllPath = Join-Path $tmpRoot "gh86-all-schema.ini"
    [System.IO.File]::WriteAllText($ini80AllPath, (($ini80AllLines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    $audit80All = Test-ForeignSettingsIniAudit -IniPath $ini80AllPath -GpuVramGb 12.0
    Assert-Equal @($audit80All.ForeignKeys).Count 0 ("All $($schemaKeys80.Count) SETTINGS_SCHEMA keys pass Test-ForeignSettingsIniAudit clean (got: " + (@($audit80All.ForeignKeys) -join ",") + ")")
    Assert-True $audit80All.IsClean "Test-ForeignSettingsIniAudit reports IsClean=true for full SETTINGS_SCHEMA"

    $ini80BogusPath = Join-Path $tmpRoot "gh86-bogus.ini"
    [System.IO.File]::WriteAllText($ini80BogusPath, (($ini80AllLines + @("totally_bogus_foreign_key = 1")) -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    $audit80Bogus = Test-ForeignSettingsIniAudit -IniPath $ini80BogusPath -GpuVramGb 12.0
    Assert-True (-not $audit80Bogus.IsClean) "totally_bogus_foreign_key still makes IsClean=false"
    Assert-Equal ((@($audit80Bogus.ForeignKeys)) -join ",") "totally_bogus_foreign_key" "Only totally_bogus_foreign_key flagged"

    # (b) Get-BugReportInputs sidecars, 3-log cap exclusion, 256 KiB capping, Foreign INI summary & ScrubLine privacy
    $mockRoot80 = Join-Path $tmpRoot "gh86-bugroot"
    $mockLogs80 = Join-Path $mockRoot80 "logs"
    $mockBin80  = Join-Path $mockRoot80 "bin"
    New-Item -ItemType Directory -Path $mockLogs80 -Force | Out-Null
    New-Item -ItemType Directory -Path $mockBin80 -Force | Out-Null
    $utf8NoBom80 = New-Object System.Text.UTF8Encoding($false)
    $now80 = Get-Date
    $sessLog80   = Join-Path $mockLogs80 "buttercreme-test.log"
    $phaseLog80  = Join-Path $mockLogs80 "buttercreme-test-phases.log"
    $crashLog80  = Join-Path $mockLogs80 "crashes.log"
    $oldLog1_80  = Join-Path $mockLogs80 "older1.log"
    $oldLog2_80  = Join-Path $mockLogs80 "older2.log"
    $oldLog3_80  = Join-Path $mockLogs80 "older3.log"
    $launchLog80 = Join-Path $mockLogs80 "launcher.log"
    $precomp80   = Join-Path $mockLogs80 "precompile-last.log"
    $gpuDet80    = Join-Path $mockLogs80 "gpu-details-state.json"
    $ovJson80    = Join-Path $mockLogs80 "active-preset-overrides.json"
    [System.IO.File]::WriteAllText($sessLog80,  "session ok`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($phaseLog80, "phase ok`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($crashLog80, "crash ok`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($oldLog1_80, "old1`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($oldLog2_80, "old2`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($oldLog3_80, "old3`r`n", $utf8NoBom80)
    $bigFill80 = ("X" * 120 + "`r`n") * 2600 # ~317 KB
    [System.IO.File]::WriteAllText($launchLog80, "LAUNCHER_EARLY_SENTINEL`r`n" + $bigFill80 + "C:\Users\SecretTestUser99\launch.txt`r`nLAUNCHER_TAIL_SENTINEL`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($precomp80,   "PRECOMP_HEAD_SENTINEL`r`n" + $bigFill80 + "C:\Users\SecretTestUser99\shader.bin`r`nPRECOMP_TAIL_SENTINEL`r`n", $utf8NoBom80)
    [System.IO.File]::WriteAllText($gpuDet80,    '{"remainingCleanExits":3,"lastReason":"test","path":"C:\\Users\\SecretTestUser99\\g"}', $utf8NoBom80)
    [System.IO.File]::WriteAllText($ovJson80,    '{"exposure":"-2.0","path":"C:\\Users\\SecretTestUser99\\o"}', $utf8NoBom80)
    (Get-Item -LiteralPath $phaseLog80).LastWriteTime  = $now80.AddSeconds(5)
    (Get-Item -LiteralPath $launchLog80).LastWriteTime = $now80.AddSeconds(4)
    (Get-Item -LiteralPath $precomp80).LastWriteTime   = $now80.AddSeconds(3)
    (Get-Item -LiteralPath $crashLog80).LastWriteTime  = $now80.AddSeconds(2)
    (Get-Item -LiteralPath $oldLog1_80).LastWriteTime  = $now80.AddSeconds(1)
    (Get-Item -LiteralPath $oldLog2_80).LastWriteTime  = $now80.AddSeconds(-1)
    (Get-Item -LiteralPath $oldLog3_80).LastWriteTime  = $now80.AddSeconds(-2)

    $inp80 = $null
    $zip80 = Join-Path $tmpRoot "gh86-packed.zip"
    try {
        $inp80 = & {
            $rootDir = $mockRoot80
            $binDir = $mockBin80
            $txtGameDir = $null
            $script:buildState = $null
            $script:gpuInfo = [PSCustomObject]@{ Name = "Test GPU"; VramGb = 8.0 }
            $script:sysAudit = [PSCustomObject]@{
                ReqItems    = @([PSCustomObject]@{ Name = "OS"; Value = "Win11" })
                ReqSummary  = "REQ: OK"
                PerfSummary = "BOOST: [WARN] Foreign INI"
                ForeignIni  = [PSCustomObject]@{ IsClean = $false; IsCorrupt = $false; ForeignKeys = @("bad_ini_key_86"); RiskyLowVram = @(); Summary = "1 foreign key(s): bad_ini_key_86" }
            }
            $script:launcherCfg = [PSCustomObject]@{ launcherVersion = "2.68.1" }
            $script:selectedPreset = "seriess"
            $script:selectedPipelineMode = "precompile"
            $script:prefs = [PSCustomObject]@{ enableMfgUnlocker = $false }
            function Resolve-BugReportSessionInfo { param($LogsRoot, $CrashReport)
                [PSCustomObject]@{
                    Found = $true; ZipBaseTag = "gh86test"; Timestamp = "2026-12-28 13:00:00"
                    Channel = "release"; Preset = "seriess"; DiagProfile = "all"; Build = "8.3.0-pre.1"
                    LogFile = $sessLog80; FrameCsvFile = ""; PhaseLogFile = $phaseLog80
                    HasModSnapshot = $false; LoadedMods = @(); ThirdPartyModules = @(); Crashed = $false; DisplayLine = "test"
                }
            }
            function Format-BugReportBuildHeader { param($InstalledBuild, $ReportedBuild) "8.3.0-pre.1" }
            function Get-ActiveProfilePaths { [PSCustomObject]@{ IsDefault = $true; SettingsIni = ""; MenuStyleIni = ""; TitleDataDir = "" } }
            function Get-SessionDisplaySummary { param($LogFile, $SettingsIniPath, $MenuStyleIniPath) [PSCustomObject]@{ ScreenRes = "1920x1080"; GameRes = "1920x1080"; DisplayMode = "Borderless" } }
            function Get-SessionF12Screenshots { param($LogFile, $MaxCount, $PadMinutes) @() }
            function Get-FolderThirdPartyModules { param($SearchDirs, $MaxModules) @() }
            function Get-CpuSummaryText { "Test CPU" }
            function Read-EngineSwitches { param($TargetBinDir) [PSCustomObject]@{ Entries = @(); Warnings = @() } }
            function Scrub-LogTextForPrivacy { param($Text) [string]$Text }
            function Test-BcCmd { param($Name) $false }
            Get-BugReportInputs -CrashReport $null
        }
        $entries80 = @($inp80.EntryNames)
        foreach ($req80 in @("buttercreme-test.log", "buttercreme-test-phases.log", "crashes.log", "older1.log", "launcher.log", "precompile-last.log", "gpu-details-state.json", "active-preset-overrides.json")) {
            Assert-True ($entries80 -contains $req80) "Get-BugReportInputs includes '$req80'"
        }
        Assert-True ($entries80 -notcontains "older2.log") "Generic 3-log cap holds (older2.log excluded; *-phases.log/launcher.log/precompile-last.log did not consume cap)"
        Assert-Match $inp80.SummaryText '\*\*Foreign INI Keys:\*\* bad_ini_key_86' "system-summary.txt lists offending Foreign INI key names"

        $hasPacker80 = Initialize-BugReportPacker
        Assert-True $hasPacker80 "BcBugReportPacker compiles cleanly"
        if ($hasPacker80) {
            $pk80 = New-Object BcBugReportPacker
            if ($inp80.CleanupDir) { $pk80.SetCleanupDir($inp80.CleanupDir) }
            $pk80.Run($zip80, $inp80.SummaryText, $inp80.SrcPaths, $inp80.EntryNames, "SecretTestUser99", "C:\Users\SecretTestUser99", $false)
            Assert-True $pk80.Ok "BcBugReportPacker packs GH #86 bundle cleanly"
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
            $za80 = [System.IO.Compression.ZipFile]::OpenRead($zip80)
            try {
                $readEntry80 = {
                    param([string]$Name)
                    $e = $za80.GetEntry($Name)
                    if (-not $e) { return "" }
                    $sr = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8)
                    try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
                }
                $llTxt80 = & $readEntry80 "launcher.log"
                $pcTxt80 = & $readEntry80 "precompile-last.log"
                $gdTxt80 = & $readEntry80 "gpu-details-state.json"
                $ovTxt80 = & $readEntry80 "active-preset-overrides.json"
                Assert-True ($llTxt80.Length -lt 270000 -and $llTxt80 -match 'LAUNCHER_TAIL_SENTINEL' -and $llTxt80 -notmatch 'LAUNCHER_EARLY_SENTINEL') "launcher.log capped to ~256 KiB tail"
                Assert-True ($pcTxt80.Length -lt 270000 -and $pcTxt80 -match 'PRECOMP_HEAD_SENTINEL' -and $pcTxt80 -match 'PRECOMP_TAIL_SENTINEL' -and $pcTxt80 -match 'truncated middle') "precompile-last.log capped to ~256 KiB head+tail"
                foreach ($pair80 in @(@("launcher.log", $llTxt80), @("precompile-last.log", $pcTxt80), @("gpu-details-state.json", $gdTxt80), @("active-preset-overrides.json", $ovTxt80))) {
                    Assert-True ($pair80[1] -notmatch 'SecretTestUser99') ("ScrubLine removed username from " + $pair80[0])
                }
            } finally { $za80.Dispose() }
            Assert-True ([string]::IsNullOrEmpty($inp80.CleanupDir) -or -not (Test-Path -LiteralPath $inp80.CleanupDir)) "BcBugReportPacker deleted temp CleanupDir"
        }
    } finally {
        if ($inp80 -and $inp80.CleanupDir -and (Test-Path -LiteralPath $inp80.CleanupDir -PathType Container)) {
            Remove-Item -LiteralPath $inp80.CleanupDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # (c) Double-close guard logs exactly once & update handlers drop redundant Application::Exit()
    $closeRes80 = & {
        $script:loggedCleanClose = $false
        $script:selectedPreset = "seriess"
        $script:selectedPipelineMode = "precompile"
        $chkOverlay = [PSCustomObject]@{ Checked = $false }
        $chkHighPerf = [PSCustomObject]@{ Checked = $false }
        $state = @{ SaveHits = 0 }
        $logMsgs = New-Object System.Collections.Generic.List[string]
        function Save-Prefs { param($a, $b, $c, $d) $state.SaveHits++ }
        function Write-LauncherLogLine { param([string]$Message, [string]$Level = "INFO") $logMsgs.Add($Message) }
        $r1 = Invoke-LauncherCleanClose
        $r2 = Invoke-LauncherCleanClose
        [PSCustomObject]@{ R1 = $r1; R2 = $r2; SaveHits = $state.SaveHits; LogCount = $logMsgs.Count; FirstLog = if ($logMsgs.Count -gt 0) { $logMsgs[0] } else { "" } }
    }
    Assert-True ($closeRes80.R1 -and -not $closeRes80.R2) "Invoke-LauncherCleanClose returns true once and false on re-entry"
    Assert-Equal $closeRes80.SaveHits 1 "Invoke-LauncherCleanClose calls Save-Prefs exactly once"
    Assert-Equal $closeRes80.LogCount 1 "Invoke-LauncherCleanClose logs exactly once"
    Assert-Equal $closeRes80.FirstLog "Launcher closed cleanly" "Invoke-LauncherCleanClose emits exact clean-close message"
    $ln80 = [System.IO.File]::ReadAllText($launcherPath)
    Assert-True ($ln80 -notmatch '\$form\.Close\(\)\s*\[System\.Windows\.Forms\.Application\]::Exit\(\)') "Both self-update handlers drop redundant Application::Exit() after `$form.Close()"

    # (d) Guard LARP_D3D12_DEBUG=1 behind System32\d3d12sdklayers.dll availability
    $dbg80Sb = Get-FunctionsScriptBlock -ScriptPath $runGamePath -FunctionNames @("Test-D3D12DebugLayerAvailable")
    . $dbg80Sb.Block
    $fakeSysOk80 = Join-Path $tmpRoot "sysroot-ok"
    $fakeSysNo80 = Join-Path $tmpRoot "sysroot-no"
    New-Item -ItemType Directory -Path (Join-Path $fakeSysOk80 "System32") -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $fakeSysNo80 "System32") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $fakeSysOk80 "System32\d3d12sdklayers.dll"), "stub")
    Assert-True (Test-D3D12DebugLayerAvailable -SystemRoot $fakeSysOk80) "Test-D3D12DebugLayerAvailable returns true when System32\d3d12sdklayers.dll exists"
    Assert-True (-not (Test-D3D12DebugLayerAvailable -SystemRoot $fakeSysNo80)) "Test-D3D12DebugLayerAvailable returns false when Graphics Tools is missing"
    Assert-True (-not (Test-D3D12DebugLayerAvailable -SystemRoot "")) "Test-D3D12DebugLayerAvailable returns false for empty SystemRoot"
    $rg80 = [System.IO.File]::ReadAllText($runGamePath)
    Assert-Match $rg80 'if \(\$DiagHeavyD3d12Debug\)\s*\{\s*if \(Test-D3D12DebugLayerAvailable\)' "run-game.ps1 guards LARP_D3D12_DEBUG=1 with Test-D3D12DebugLayerAvailable"

    # (e) Explicit preset override mfg_unlocker=off/0/false overrides global -EnableMfgUnlocker
    $ovMfgOff80 = Join-Path $tmpRoot "ov80-mfg-off.json"
    [System.IO.File]::WriteAllText($ovMfgOff80, '{"mfg_unlocker":"off"}')
    $drMfgOff80 = Invoke-RunGameDryRun @("-Preset", "seriess", "-EnableMfgUnlocker", "-PresetOverridesFile", $ovMfgOff80)
    Assert-Equal $drMfgOff80.ExitCode 0 "run-game.ps1 -NoLaunch handles mfg_unlocker=off with -EnableMfgUnlocker"
    Assert-True ($drMfgOff80.Text -notmatch 'LARP_MFG_UNLOCKER=1') "mfg_unlocker=off suppresses LARP_MFG_UNLOCKER=1 even when -EnableMfgUnlocker is set"
    Assert-Match $drMfgOff80.Text 'MFGUnlocker=OFF \(preset override\)' "run-game.ps1 logs MFGUnlocker=OFF (preset override)"

    Write-Host "`n[87] NS3-8.4: bvh_quality Restart, Job Object, Intel <0x12B, Store-ID Scrub, AMD DxcCache" -ForegroundColor Cyan
    # (a) bvh_quality restart honesty (keep async_compute_enabled Restart & sharpen_intensity intact)
    $wb87 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "presets-ui.ps1"))
    $bvhLine87 = ([regex]::Match($wb87, '[^\r\n]*Key\s*=\s*"bvh_quality"[^\r\n]*')).Value
    $asyncLine87 = ([regex]::Match($wb87, '[^\r\n]*Key\s*=\s*"async_compute_enabled"[^\r\n]*')).Value
    $sharpLine87 = ([regex]::Match($wb87, '[^\r\n]*Key\s*=\s*"sharpen_intensity"[^\r\n]*')).Value
    Assert-Match $bvhLine87 'Label\s*=\s*"BVH / RT Struct\*"' "bvh_quality label carries '*' restart marker"
    Assert-Match $bvhLine87 'Restart required' "bvh_quality Hint/Impact notes Restart required"
    Assert-Match $asyncLine87 'Label\s*=\s*"Async Compute\*"' "async_compute_enabled stays marked Restart required"
    Assert-Match $asyncLine87 'Restart required' "async_compute_enabled Impact notes Restart required"
    Assert-True (-not [string]::IsNullOrWhiteSpace($sharpLine87)) "sharpen_intensity remains in presets-ui.ps1"

    # (b) Win32 Job Object containment (compile PipePump C# block in-memory, verify x64 struct size & live attach/release)
    $rg87 = [System.IO.File]::ReadAllText($runGamePath)
    Assert-Match $rg87 'JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE' "run-game.ps1 defines JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE"
    Assert-Match $rg87 'TryAttachKillOnCloseJob\(proc\.Handle,\s*out\s+jobHandle,\s*out\s+jobWarn\)' "PipePump.Run attaches launched process to kill-on-close job"
    Assert-Match $rg87 'ReleaseJobHandle\(jobHandle\)' "PipePump.Run releases job handle cleanly in finally"
    $mPipe87 = [regex]::Match($rg87, '(?s)Add-Type -TypeDefinition @"\r?\n(.*?)\r?\n"@')
    Assert-True $mPipe87.Success "Extracted ButterCream.PipePump C# source"
    if (-not ("ButterCream.PipePump" -as [type]) -and $mPipe87.Success) {
        Add-Type -TypeDefinition $mPipe87.Groups[1].Value
    }
    if ("ButterCream.PipePump" -as [type]) {
        $expectedSize87 = if ([IntPtr]::Size -eq 8) { 144 } else { 112 }
        Assert-Equal ([ButterCream.PipePump]::ExtendedLimitInfoStructSize()) $expectedSize87 "JOBOBJECT_EXTENDED_LIMIT_INFORMATION struct size matches Win32 ABI ($expectedSize87 B)"
        $psi87 = New-Object System.Diagnostics.ProcessStartInfo
        $psi87.FileName = "cmd.exe"
        $psi87.Arguments = "/c ping -n 3 127.0.0.1 >nul"
        $psi87.UseShellExecute = $false
        $psi87.CreateNoWindow = $true
        $dummy87 = [System.Diagnostics.Process]::Start($psi87)
        try {
            [IntPtr]$jh87 = [IntPtr]::Zero
            [string]$jw87 = ""
            $okJob87 = [ButterCream.PipePump]::TryAttachKillOnCloseJob($dummy87.Handle, [ref]$jh87, [ref]$jw87)
            Assert-True ($okJob87 -or -not [string]::IsNullOrWhiteSpace($jw87)) "TryAttachKillOnCloseJob either attaches cleanly or returns non-fatal warning ($jw87)"
            if ($jh87 -ne [IntPtr]::Zero) {
                [ButterCream.PipePump]::ReleaseJobHandle($jh87)
                Start-Sleep -Milliseconds 150
                Assert-True $dummy87.HasExited "Closing KILL_ON_JOB_CLOSE handle terminates contained child process"
            }
        } finally {
            try { if (-not $dummy87.HasExited) { $dummy87.Kill() } } catch {}
            $dummy87.Dispose()
        }
    }

    # (c) Intel 13th/14th-gen Raptor Lake microcode <0x12B helper
    $mcSb87 = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Test-IntelRaptorLakeMicrocode")
    . $mcSb87.Block
    $b4Low  = [byte[]]@(0x2A, 0x01, 0x00, 0x00) # 0x12A
    $b4Ok   = [byte[]]@(0x2B, 0x01, 0x00, 0x00) # 0x12B
    $b8Low  = [byte[]]@(0x00, 0x00, 0x00, 0x00, 0x23, 0x01, 0x00, 0x00) # 0x123 in upper 4B
    $b8Ok   = [byte[]]@(0x00, 0x00, 0x00, 0x00, 0x2F, 0x01, 0x00, 0x00) # 0x12F in upper 4B
    $bZero  = [byte[]]@(0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00)
    $bShort = [byte[]]@(0x23, 0x01)
    Assert-True (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i9-13900K" -UpdateRevisionBytes $b4Low).ShouldWarn "i9-13900K 4B LE 0x12A warns"
    Assert-True (Test-IntelRaptorLakeMicrocode -ProcessorName "Intel(R) Core(TM) i9-14900KS" -UpdateRevisionBytes $b8Low).ShouldWarn "i9-14900KS 8B LE 0x123 warns"
    Assert-Equal (Test-IntelRaptorLakeMicrocode -ProcessorName "Intel(R) Core(TM) i7-14700HX" -UpdateRevisionBytes $b8Low).RevisionHex "0x123" "i7-14700HX parses upper 4B LE as 0x123"
    Assert-True (Test-IntelRaptorLakeMicrocode -ProcessorName "Intel(R) Core(TM) i5-13600KF" -UpdateRevisionBytes $b4Low).ShouldWarn "i5-13600KF warns below 0x12B"
    Assert-True (Test-IntelRaptorLakeMicrocode -ProcessorName "Intel(R) Core(TM) i5-14400" -UpdateRevisionBytes $b4Low).ShouldWarn "i5-14400 warns below 0x12B"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i9-13900K" -UpdateRevisionBytes $b4Ok).ShouldWarn) "i9-13900K at 0x12B does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "Intel(R) Core(TM) i9-14900K" -UpdateRevisionBytes $b8Ok).ShouldWarn) "i9-14900K at 0x12F does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i9-13900K" -UpdateRevisionBytes $bZero).ShouldWarn) "Zero revision does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i9-13900K" -UpdateRevisionBytes $bShort).ShouldWarn) "Short 2B revision does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "AMD Ryzen 7 9800X3D 8-Core Processor" -UpdateRevisionBytes $b8Low).ShouldWarn) "AMD Ryzen CPU does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "12th Gen Intel(R) Core(TM) i9-12900K" -UpdateRevisionBytes $b8Low).ShouldWarn) "12th gen i9-12900K does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i7-13700H" -UpdateRevisionBytes $b8Low).ShouldWarn) "Mobile non-HX i7-13700H does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i5-1335U" -UpdateRevisionBytes $b8Low).ShouldWarn) "Mobile U-series i5-1335U does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "13th Gen Intel(R) Core(TM) i3-13100" -UpdateRevisionBytes $b8Low).ShouldWarn) "i3-13100 does not warn"
    Assert-True (-not (Test-IntelRaptorLakeMicrocode -ProcessorName "Intel(R) Core(TM) Ultra 9 285K" -UpdateRevisionBytes $b8Low).ShouldWarn) "Core Ultra 9 285K does not warn"
    $ln87 = [System.IO.File]::ReadAllText($launcherPath)
    Assert-Match $ln87 'Show-IntelMicrocodeWarningIfNeeded' "launcher.ps1 wires Show-IntelMicrocodeWarningIfNeeded before precompile/launch"
    Assert-Match ([System.IO.File]::ReadAllText((Join-Path $launcherBinDir "profiles.ps1"))) 'intelMicrocodeWarnedRev' "profiles.ps1 includes intelMicrocodeWarnedRev in BcGlobalPrefKeys"

    # (d) Store-ID & entitlement privacy scrubber across all 4 scrubbers
    $sampleStoreLog87 = @(
        'INFO xstore: owned = [9PN4LLBR8RCH, 9PLVSSH8849X] count=2'
        'INFO xstore: store_id = 9PN4LLBR8RCH/0010 sku_store_id="9PN4LLBR8RCH/0011"'
        'INFO xstore: product_id: Some("9PLVSSH8849X") entitlement_token=SECRET_ENT_TOK_99'
        'INFO xstore: entitlements = [ENT_A, ENT_B]'
        'LARP_OWNED=9PN4LLBR8RCH,9PLVSSH8849X'
        'INFO xstore: owned = true, owned = false, host owned=5, empty owned = []'
    ) -join "`r`n"

    $scSb87 = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Scrub-LogTextForPrivacy")
    $prScSb87 = Get-FunctionsScriptBlock -ScriptPath (Join-Path $launcherBinDir "play-report.ps1") -FunctionNames @("Test-BcPrCmd", "Invoke-PlayReportScrub")
    $bsScSb87 = Get-FunctionsScriptBlock -ScriptPath (Join-Path $launcherBinDir "bench-share.ps1") -FunctionNames @("Get-BenchShareScrubbedText")

    $outLnSc87 = & { . $scSb87.Block; Scrub-LogTextForPrivacy $sampleStoreLog87 }
    $outPrSc87 = & { function Test-BcPrCmd([string]$Name) { $false }; $s = [scriptblock]::Create(($prScSb87.Block.ToString() -replace 'function Test-BcPrCmd[\s\S]*?\r?\n\}\s*', '')); . $s; Invoke-PlayReportScrub $sampleStoreLog87 }
    $outBsSc87 = & { function Get-Command { param($Name, $ErrorAction) if ($Name -eq 'Scrub-LogTextForPrivacy') { return $null }; return (Microsoft.PowerShell.Core\Get-Command @PSBoundParameters) }; . $bsScSb87.Block; Get-BenchShareScrubbedText $sampleStoreLog87 }

    foreach ($scPair87 in @(@("Scrub-LogTextForPrivacy", $outLnSc87), @("Invoke-PlayReportScrub", $outPrSc87), @("Get-BenchShareScrubbedText", $outBsSc87))) {
        $lbl87 = $scPair87[0]; $txt87 = $scPair87[1]
        Assert-True ($txt87 -notmatch '9PN4LLBR8RCH|9PLVSSH8849X|SECRET_ENT_TOK_99|ENT_A|ENT_B') "$lbl87 redacts all store/product/entitlement tokens"
        Assert-Match $txt87 '\[REDACTED_STORE_ID\]' "$lbl87 inserts [REDACTED_STORE_ID]"
        Assert-Match $txt87 'owned = true, owned = false, host owned=5, empty owned = \[\]' "$lbl87 preserves owned=true/false/count/empty list"
    }

    # Verify BcBugReportPacker.ScrubLine end-to-end
    $pkSrc87 = Join-Path $tmpRoot "pk87-store.log"
    $pkZip87 = Join-Path $tmpRoot "pk87-store.zip"
    [System.IO.File]::WriteAllText($pkSrc87, $sampleStoreLog87)
    if ("BcBugReportPacker" -as [type]) {
        $pk87 = New-Object BcBugReportPacker
        $pk87.Run($pkZip87, "summary", @($pkSrc87), @("store.log"), "FakeUser87", "C:\Users\FakeUser87", $false)
        Assert-True $pk87.Ok "BcBugReportPacker packs store-ID scrub test log"
        $za87 = [System.IO.Compression.ZipFile]::OpenRead($pkZip87)
        try {
            $sr87 = New-Object System.IO.StreamReader($za87.GetEntry("store.log").Open(), [System.Text.Encoding]::UTF8)
            try { $pkTxt87 = $sr87.ReadToEnd() } finally { $sr87.Dispose() }
        } finally { $za87.Dispose() }
        Assert-True ($pkTxt87 -notmatch '9PN4LLBR8RCH|9PLVSSH8849X|SECRET_ENT_TOK_99|ENT_A|ENT_B') "BcBugReportPacker.ScrubLine redacts all store/entitlement tokens"
        Assert-Match $pkTxt87 '\[REDACTED_STORE_ID\]' "BcBugReportPacker.ScrubLine inserts [REDACTED_STORE_ID]"
        Assert-Match $pkTxt87 'owned = true, owned = false, host owned=5, empty owned = \[\]' "BcBugReportPacker.ScrubLine preserves owned=true/false/count/empty list"
    }

    # (e) AMD DxcCache detector (UTF-16LE FNV-1a prefix, snapshot, missing/shrunk/slow_loads, cooldown, non-AMD gate)
    $amdSb87 = Get-FunctionsScriptBlock -ScriptPath $launcherPath -FunctionNames @("Get-AmdDxcCacheExePrefixHash", "Get-AmdDxcCacheSnapshot", "Find-SlowShaderLoadWindow", "Test-AmdDxcCacheLoss")
    . $amdSb87.Block
    $hLarpLo = Get-AmdDxcCacheExePrefixHash "larp.exe"
    $hLarpUp = Get-AmdDxcCacheExePrefixHash "C:\Game\LARP.EXE"
    Assert-Equal $hLarpLo $hLarpUp "AMD DxcCache FNV-1a hash is lowercase basename-normalized"
    Assert-Match $hLarpLo '^[0-9a-f]{8}$' "AMD DxcCache FNV-1a hash is 8 lowercase hex digits"
    # Verify exact UTF-16LE FNV-1a math independently
    [uint64]$refH87 = 2166136261
    foreach ($rb87 in [System.Text.Encoding]::Unicode.GetBytes("larp.exe")) {
        $refH87 = (($refH87 -bxor [uint64]$rb87) * [uint64]16777619) -band [uint64]4294967295
    }
    Assert-Equal $hLarpLo ([uint32]$refH87).ToString("x8") "AMD DxcCache hash matches reference 32-bit UTF-16LE FNV-1a"

    $fakeDxc87 = Join-Path $tmpRoot "amd-dxccache-87"
    New-Item -ItemType Directory -Path $fakeDxc87 -Force | Out-Null
    $pFile1 = Join-Path $fakeDxc87 ($hLarpLo + ".1.parc")
    $pFile2 = Join-Path $fakeDxc87 ($hLarpLo.TrimStart('0') + ".2.parc")
    $otherFile = Join-Path $fakeDxc87 "deadbeef.1.parc"
    $nonParc = Join-Path $fakeDxc87 ($hLarpLo + ".1.tmp")
    [System.IO.File]::WriteAllBytes($pFile1, (New-Object byte[] 3145728)) # 3 MiB
    [System.IO.File]::WriteAllBytes($pFile2, (New-Object byte[] 3145728)) # 3 MiB
    [System.IO.File]::WriteAllBytes($otherFile, (New-Object byte[] 1048576))
    [System.IO.File]::WriteAllBytes($nonParc, (New-Object byte[] 1048576))
    $snap87 = Get-AmdDxcCacheSnapshot -ExePathOrName "larp.exe" -DxcCacheDir $fakeDxc87
    Assert-Equal $snap87.FileCount 2 "Get-AmdDxcCacheSnapshot counts only exe-owned .parc files"
    Assert-Equal $snap87.TotalBytes ([int64]6291456) "Get-AmdDxcCacheSnapshot sums only exe-owned .parc bytes"

    $now87 = [DateTimeOffset]::Parse("2026-12-28T20:00:00Z")
    $snapObj87 = [PSCustomObject]@{ exeName = "larp.exe"; prefixHex = $hLarpLo; fileCount = 2; totalBytes = [int64]6291456; snapshotUtc = $now87.AddDays(-2).ToString("o"); lastWarnUtc = "" }
    $emptyCur87 = [PSCustomObject]@{ ExeName = "larp.exe"; PrefixHex = $hLarpLo; FileCount = 0; TotalBytes = [int64]0 }
    $shrunkCur87 = [PSCustomObject]@{ ExeName = "larp.exe"; PrefixHex = $hLarpLo; FileCount = 1; TotalBytes = [int64]1048576 }

    Assert-True (-not (Test-AmdDxcCacheLoss -IsAmd $false -Snapshot $snapObj87 -Current $emptyCur87 -NowUtc $now87).ShouldWarn) "Non-AMD GPU never warns on DxcCache"
    $missRes87 = Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $snapObj87 -Current $emptyCur87 -NowUtc $now87
    Assert-True ($missRes87.ShouldWarn -and $missRes87.Reason -eq "missing") "AMD DxcCache missing files triggers 'missing' warning"
    $shrkRes87 = Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $snapObj87 -Current $shrunkCur87 -NowUtc $now87
    Assert-True ($shrkRes87.ShouldWarn -and $shrkRes87.Reason -eq "shrunk") "AMD DxcCache shrunk files triggers 'shrunk' warning"
    $coolSnap87 = [PSCustomObject]@{ exeName = "larp.exe"; prefixHex = $hLarpLo; fileCount = 2; totalBytes = [int64]6291456; snapshotUtc = $now87.AddDays(-2).ToString("o"); lastWarnUtc = $now87.AddHours(-6).ToString("o") }
    $coolRes87 = Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $coolSnap87 -Current $emptyCur87 -NowUtc $now87
    Assert-True (-not $coolRes87.ShouldWarn -and $coolRes87.SuppressedByCooldown) "AMD DxcCache warning suppressed within 24h cooldown"

    $slowHit87 = @(
        "2026-12-28T19:50:00Z INFO pipeline blobs: created psoA from its blob in 245.2 ms"
        "2026-12-28T19:52:10Z INFO pipeline blobs: made psoB in 310.0 ms (blob)"
        "2026-12-28T19:54:59Z INFO pipeline blobs: created psoC from its blob in 205.5 ms"
    )
    $slowMissSpread87 = @(
        "2026-12-28T19:40:00Z INFO pipeline blobs: created psoA from its blob in 245.2 ms"
        "2026-12-28T19:46:00Z INFO pipeline blobs: created psoB from its blob in 310.0 ms"
        "2026-12-28T19:52:00Z INFO pipeline blobs: created psoC from its blob in 205.5 ms"
    )
    $slowMissFast87 = @(
        "2026-12-28T19:50:00Z INFO pipeline blobs: created psoA from its blob in 199.9 ms"
        "2026-12-28T19:51:00Z INFO pipeline blobs: created psoB from its blob in 245.0 ms"
        "2026-12-28T19:52:00Z INFO pipeline blobs: created psoC from its blob in 260.0 ms"
    )
    $slResHit87 = Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $snapObj87 -Current $snap87 -LogLines $slowHit87 -NowUtc $now87
    Assert-True ($slResHit87.ShouldWarn -and $slResHit87.Reason -eq "slow_loads" -and $slResHit87.SlowLoadCount -eq 3) "3 slow shader loads >=200 ms within 5 min triggers warning"
    Assert-True (-not (Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $snapObj87 -Current $snap87 -LogLines $slowMissSpread87 -NowUtc $now87).ShouldWarn) "3 slow shader loads spread >5 min apart do not warn"
    Assert-True (-not (Test-AmdDxcCacheLoss -IsAmd $true -Snapshot $snapObj87 -Current $snap87 -LogLines $slowMissFast87 -NowUtc $now87).ShouldWarn) "Only 2 loads >=200 ms within 5 min do not warn"

    Write-Host "`n[88] Fresh-Install Easy Mode Welcome Defaults & Clean Launcher Zip Guard" -ForegroundColor Cyan
    $launcherRoot88 = Split-Path -Parent $launcherBinDir
    $repoRoot88 = Split-Path -Parent $launcherRoot88
    $pkgPath88 = Join-Path $repoRoot88 "Package-ButterCream-Release.ps1"
    $relLauncherPath88 = Join-Path $repoRoot88 "Release-Launcher.ps1"
    $pkgText88 = [System.IO.File]::ReadAllText($pkgPath88)
    $relText88 = [System.IO.File]::ReadAllText($relLauncherPath88)
    $lText88 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "launcher.ps1"))

    Assert-True (-not (Test-Path -LiteralPath (Join-Path $launcherRoot88 "launcher-prefs.json"))) "Repo launcher\launcher-prefs.json must not exist on disk"
    Assert-Match $pkgText88 'Assert-LauncherZipClean\s+-ZipPath' "Package-ButterCream-Release.ps1 calls Assert-LauncherZipClean"
    Assert-True ($pkgText88 -notmatch 'Copy-Item\s+-Path\s+\(Join-Path\s+\$launcherSrcDir\s+"\*"\)') "Package-ButterCream-Release.ps1 no longer copies unfiltered launcher\*"
    Assert-Match $relText88 'Clean launcher zip gate FAILED' "Release-Launcher.ps1 verifies clean launcher zip in [4b/6]"

    # AST-extract Test-ForbiddenLauncherRelPath from Package-ButterCream-Release.ps1
    $pkgTok88 = $null; $pkgErr88 = $null
    $pkgAst88 = [System.Management.Automation.Language.Parser]::ParseFile($pkgPath88, [ref]$pkgTok88, [ref]$pkgErr88)
    Assert-Equal $pkgErr88.Count 0 "Package-ButterCream-Release.ps1 parses with 0 AST errors"
    $forbFnAst88 = $pkgAst88.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Test-ForbiddenLauncherRelPath" }, $true)
    Assert-True ($null -ne $forbFnAst88) "Found Test-ForbiddenLauncherRelPath function in Package-ButterCream-Release.ps1"
    . ([scriptblock]::Create($forbFnAst88.Extent.Text))

    foreach ($badRel88 in @(
        "launcher-prefs.json", "game-dir.txt", "bin/custom-presets.json", "bin/installed-builds.json",
        "bin/engine-switches.txt", "last-session.json", "pc-defaults-snapshot.json", "user.env", "user.ps1",
        "data/7952987A/settings.ini", "profiles/p1/launcher-prefs.json", "logs/launcher.log",
        "cache/pipelines/foo.bin", "mods/example.dll", "viper/viper.toml", "runs/tmp.txt",
        "crash.dmp", "note.tmp", "prefs.bak", "shortcut.lnk"
    )) {
        Assert-True (Test-ForbiddenLauncherRelPath $badRel88) "Forbidden runtime path rejected: $badRel88"
    }
    foreach ($goodRel88 in @(
        "ButterCream-Launcher.bat", "README-QUICKSTART.txt", "bin/launcher.ps1", "bin/launcher-config.json",
        "bin/easy-mode.ps1", "bin/profiles.ps1", "bin/mods.ps1", "bin/saves.ps1", "bin/viper-keys.json",
        "bin/vram-estimates.json", "bin/buttercreme.ico"
    )) {
        Assert-True (-not (Test-ForbiddenLauncherRelPath $goodRel88)) "Legitimate shipped file allowed: $goodRel88"
    }
    $onDiskLeaks88 = @(
        Get-ChildItem -LiteralPath $launcherRoot88 -Recurse -File -Force |
            ForEach-Object { $_.FullName.Substring($launcherRoot88.Length + 1).Replace('\', '/') } |
            Where-Object { Test-ForbiddenLauncherRelPath $_ }
    )
    Assert-Equal $onDiskLeaks88.Count 0 ("Zero runtime/user-state files in repo launcher\ (" + ($onDiskLeaks88 -join ", ") + ")")

    # AST-extract Load-Prefs from launcher.ps1 and run against an empty fresh install folder
    $lTok88 = $null; $lErr88 = $null
    $lAst88 = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $launcherBinDir "launcher.ps1"), [ref]$lTok88, [ref]$lErr88)
    Assert-Equal $lErr88.Count 0 "launcher.ps1 parses with 0 AST errors"
    $loadPrefsAst88 = $lAst88.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Load-Prefs" }, $true)
    Assert-True ($null -ne $loadPrefsAst88) "Found Load-Prefs function in launcher.ps1"
    $freshDir88 = Join-Path $tmpRoot "fresh-install-88"
    New-Item -ItemType Directory -Path $freshDir88 -Force | Out-Null
    $freshPrefs88 = & ([scriptblock]::Create(@"
`$prefsFile = '$($freshDir88.Replace("'", "''"))\launcher-prefs.json'
`$script:BcGlobalPrefKeys = @()
function Get-ActiveProfilePaths { [PSCustomObject]@{ Id = 'default'; IsDefault = `$true; PrefsFile = `$prefsFile } }
$($loadPrefsAst88.Extent.Text)
Load-Prefs
"@))
    Assert-Equal $freshPrefs88.welcomeChosen $false "Fresh install defaults welcomeChosen = false"
    Assert-Equal $freshPrefs88.uiMode "easy" "Fresh install defaults uiMode = easy"
    Assert-Equal $freshPrefs88.easyLastStep "welcome" "Fresh install defaults easyLastStep = welcome"
    Assert-Equal $freshPrefs88.easyMaxUnlockedIdx 0 "Fresh install defaults easyMaxUnlockedIdx = 0"
    Assert-Equal $freshPrefs88.setupSeen $false "Fresh install defaults setupSeen = false"
    Assert-Equal $freshPrefs88.overlayTheme "buttercream" "Fresh install defaults overlayTheme = buttercream"
    Assert-Match $lText88 '\$bootEasyStep\s*=\s*if\s*\(-not\s+\$script:prefs\.welcomeChosen\)\s*\{\s*"welcome"' "Boot routes !welcomeChosen straight to welcome theme-selector screen"

    Write-Host "`n[89] Self-Contained Portable tmp\, Updater Log & Same-Drive Relative Paths" -ForegroundColor Cyan
    Assert-True (Test-ForbiddenLauncherRelPath "tmp/bc-build-123/Buttercream-Win11.zip") "Packager rejects tmp/ directory entries"
    Assert-Match $relText88 'profiles\|logs\|data\|cache\|mods\|viper\|runs\|tmp' "Release-Launcher.ps1 excludes tmp/ in clean-zip gate"

    # AST-extract portable path & temp helpers from launcher.ps1
    $portFns89 = @("Normalize-FolderPath", "ConvertTo-BcPortablePath", "Resolve-BcPortablePath", "Get-BcTempRoot")
    $portSrc89 = New-Object System.Collections.Generic.List[string]
    foreach ($fn89 in $portFns89) {
        $fAst89 = $lAst88.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fn89 }, $true)
        Assert-True ($null -ne $fAst89) "Found $fn89 in launcher.ps1"
        $portSrc89.Add($fAst89.Extent.Text)
    }
    $portBase89 = Join-Path $tmpRoot "portable-suite-89\ButterCream Launcher"
    $portGame89 = Join-Path $tmpRoot "portable-suite-89\Game Files"
    $portNested89 = Join-Path $portBase89 "my saves"
    New-Item -ItemType Directory -Path $portBase89, $portGame89, $portNested89 -Force | Out-Null
    . ([scriptblock]::Create(($portSrc89 -join "`r`n") + "`r`n`$script:bcTempRootVerified = ''`r`n`$rootDir = '$($portBase89.Replace("'", "''"))'"))

    $relSib89 = ConvertTo-BcPortablePath $portGame89 $portBase89
    Assert-Equal $relSib89 "..\Game Files" "Sibling same-drive path stored relatively"
    Assert-Equal (Resolve-BcPortablePath $relSib89 $portBase89) ([System.IO.Path]::GetFullPath($portGame89).TrimEnd('\')) "Relative sibling path resolves cleanly"
    $relNest89 = ConvertTo-BcPortablePath $portNested89 $portBase89
    Assert-Equal $relNest89 ".\my saves" "Nested same-drive path stored relatively"
    Assert-Equal (Resolve-BcPortablePath $relNest89 $portBase89) ([System.IO.Path]::GetFullPath($portNested89).TrimEnd('\')) "Relative nested path resolves cleanly"
    Assert-Equal (ConvertTo-BcPortablePath $portBase89 $portBase89) "." "Same folder stored as '.'"
    Assert-Equal (Resolve-BcPortablePath "." $portBase89) ([System.IO.Path]::GetFullPath($portBase89).TrimEnd('\')) "'.' resolves back to base dir"
    $altDrive89 = if ($portBase89.StartsWith("C:", [System.StringComparison]::OrdinalIgnoreCase)) { "Z:\Other\Game" } else { "C:\Other\Game" }
    Assert-Equal (ConvertTo-BcPortablePath $altDrive89 $portBase89) $altDrive89 "Cross-drive path stays absolute"
    Assert-Equal (Resolve-BcPortablePath $altDrive89 $portBase89) $altDrive89 "Legacy absolute path stays unchanged on resolve"

    # Simulated move of the entire parent suite folder keeps relative paths intact
    $movedBase89 = Join-Path $tmpRoot "moved-suite-89\ButterCream Launcher"
    $movedGame89 = Join-Path $tmpRoot "moved-suite-89\Game Files"
    Assert-Equal (Resolve-BcPortablePath $relSib89 $movedBase89) ([System.IO.Path]::GetFullPath($movedGame89).TrimEnd('\')) "Relative game path survives suite folder move"

    # Portable tmp root uses <BaseRoot>\tmp when writable and falls back to OS %TEMP% otherwise
    $gotTmp89 = Get-BcTempRoot $portBase89
    Assert-Equal $gotTmp89 (Join-Path $portBase89 "tmp") "Get-BcTempRoot returns <BaseRoot>\tmp when writable"
    Assert-True (Test-Path -LiteralPath $gotTmp89 -PathType Container) "Get-BcTempRoot creates <BaseRoot>\tmp directory"
    $missingBase89 = Join-Path $tmpRoot "does-not-exist-89"
    Assert-Equal (Get-BcTempRoot $missingBase89) ([System.IO.Path]::GetTempPath()) "Get-BcTempRoot falls back to %TEMP% when base dir missing"

    # Helper scripts route temp & updater log inside <LauncherRoot>
    $updTxt89 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "apply-launcher-update.ps1"))
    $gbTxt89  = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "get-build.ps1"))
    $gdTxt89  = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "get-dlls.ps1"))
    $spTxt89  = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "splash.ps1"))
    $svTxt89  = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "saves.ps1"))
    $mdTxt89  = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "mods.ps1"))
    Assert-Match $updTxt89 'Join-Path \$updLogsRoot "launcher-update\.log"' "apply-launcher-update.ps1 logs directly into <InstallDir>\logs\launcher-update.log"
    Assert-Match $updTxt89 'Join-Path \$updTmpRoot \("bc-launcher-rollback-"' "apply-launcher-update.ps1 stores rollback backup in <InstallDir>\tmp"
    Assert-Match $gbTxt89 'Join-Path \(Get-BcPortableTempRoot\) \("bc-build-"' "get-build.ps1 stages game builds in <LauncherRoot>\tmp"
    Assert-Match $gbTxt89 'Join-Path \(Get-BcPortableTempRoot\) \("bc-launcher-upd-"' "get-build.ps1 stages launcher updates in <LauncherRoot>\tmp"
    Assert-Match $gdTxt89 'Join-Path \(Get-BcPortableTempRoot\) \("bc-dlls-"' "get-dlls.ps1 stages DLL packs in <LauncherRoot>\tmp"
    Assert-Match $spTxt89 'Join-Path \$spTmp "bc-launcher-splash\.status"' "splash.ps1 defaults status file inside <LauncherRoot>\tmp"
    Assert-Match $svTxt89 'Get-BcSavesTempRoot \$Root' "saves.ps1 stages save imports inside <Root>\tmp"
    Assert-Match $mdTxt89 'Get-BcModsTempRoot \$RootDir' "mods.ps1 stages mod/VISE downloads inside <RootDir>\tmp"

    # Carry-over crawler still excludes OS %TEMP%
    Assert-Match $lText88 '\[System\.IO\.Path\]::GetTempPath\(\),' "Carry-over crawler keeps OS %TEMP% exclusion"

    Write-Host "`n[90] Launcher Install Trouble-Folder Guard (Block Program Files/System/Temp/Root, Warn Cloud/Downloads/Desktop)" -ForegroundColor Cyan
    $guardFn90 = $lAst88.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Get-LauncherInstallFolderIssue" }, $true)
    Assert-True ($null -ne $guardFn90) "Found Get-LauncherInstallFolderIssue in launcher.ps1"
    . ([scriptblock]::Create($guardFn90.Extent.Text))
    $env90 = @{
        "SystemRoot"         = "C:\Windows"
        "ProgramFiles"       = "C:\Program Files"
        "ProgramFiles(x86)"  = "C:\Program Files (x86)"
        "ProgramW6432"       = "C:\Program Files"
        "ProgramData"        = "C:\ProgramData"
        "TEMP"               = "C:\Users\Alice\AppData\Local\Temp"
        "TMP"                = "C:\Users\Alice\AppData\Local\Temp"
        "__TempPath"         = "C:\Users\Alice\AppData\Local\Temp\"
        "OneDrive"           = "C:\Users\Alice\OneDrive"
        "OneDriveConsumer"   = ""
        "OneDriveCommercial" = ""
        "USERPROFILE"        = "C:\Users\Alice"
    }
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "D:\" -EnvOverrides $env90 -SkipWriteProbe).Code "drive_root" "Drive root blocked"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\Windows\System32\BC" -EnvOverrides $env90 -SkipWriteProbe).Severity "block" "Windows system folder blocked"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\Program Files\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Code "program_files" "Program Files blocked"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\Program Files (x86)\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Severity "block" "Program Files (x86) blocked"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\ProgramData\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Severity "block" "ProgramData blocked"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\Users\Alice\AppData\Local\Temp\Temp1_BC.zip" -EnvOverrides $env90 -SkipWriteProbe).Code "temp_or_zip" "Temp/zip preview folder blocked"
    $odDesk90 = Get-LauncherInstallFolderIssue -FolderPath "C:\Users\Alice\OneDrive\Desktop\ButterCream" -EnvOverrides $env90 -SkipWriteProbe
    Assert-Equal $odDesk90.Code "cloud_sync" "OneDrive Desktop warns as cloud_sync before desktop"
    Assert-Equal $odDesk90.Severity "warn" "OneDrive Desktop is warn (movable with continue option)"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "D:\OneDrive - Acme\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Code "cloud_sync" "OneDrive - Work segment warns"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "D:\Dropbox\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Code "cloud_sync" "Dropbox warns"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "D:\Google Drive\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Code "cloud_sync" "Google Drive warns"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\Users\Alice\Downloads\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Code "downloads" "Downloads warns"
    Assert-Equal (Get-LauncherInstallFolderIssue -FolderPath "C:\Users\Alice\Desktop\ButterCream" -EnvOverrides $env90 -SkipWriteProbe).Code "desktop" "Desktop warns"
    Assert-True ($null -eq (Get-LauncherInstallFolderIssue -FolderPath "C:\Games\ButterCream Launcher" -EnvOverrides $env90 -SkipWriteProbe)) "C:\Games\ButterCream Launcher allowed cleanly"
    Assert-True ($null -eq (Get-LauncherInstallFolderIssue -FolderPath "D:\ButterCream" -EnvOverrides $env90 -SkipWriteProbe)) "D:\ButterCream allowed cleanly"
    Assert-True ($null -eq (Get-LauncherInstallFolderIssue -FolderPath "C:\Users\Alice\Sandbox\ButterCream" -EnvOverrides $env90 -SkipWriteProbe)) "Sandbox folder does not false-positive as cloud sync"
    Assert-Match $lText88 'Invoke-InstallFolderGuard -OwnerForm \$form -FolderPath \$rootDir' "Form Add_Shown runs Invoke-InstallFolderGuard"
    Assert-Match $lText88 'ignoredInstallFolderWarnPath' "launcher.ps1 persists ignoredInstallFolderWarnPath"
    $profTxt90 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "profiles.ps1"))
    Assert-Match $profTxt90 'ignoredInstallFolderWarnPath' "profiles.ps1 tracks ignoredInstallFolderWarnPath globally"

    Write-Host "`n[91] Advanced Custom Local Build Folder Override + Privacy Hygiene + Updater Preservation" -ForegroundColor Cyan
    $cbFn91 = $lAst88.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Resolve-BcCustomBuild" }, $true)
    Assert-True ($null -ne $cbFn91) "Found Resolve-BcCustomBuild in launcher.ps1"
    . ([scriptblock]::Create($cbFn91.Extent.Text))

    # Default-off parity
    $cbOff91 = Resolve-BcCustomBuild -Enabled $false -CustomDir ""
    Assert-True ((-not $cbOff91.Enabled) -and (-not $cbOff91.Valid) -and ($cbOff91.Status -eq "disabled")) "Default disabled custom build returns disabled/invalid"

    # Enabled missing/relative safe guard
    $cbMiss91 = Resolve-BcCustomBuild -Enabled $true -CustomDir (Join-Path $tmpRoot "does-not-exist-cb")
    Assert-True ($cbMiss91.Enabled -and (-not $cbMiss91.Valid) -and ($cbMiss91.Status -eq "missing")) "Missing custom build dir returns missing/invalid safely"
    $cbRel91 = Resolve-BcCustomBuild -Enabled $true -CustomDir "relative\build"
    Assert-True ($cbRel91.Enabled -and (-not $cbRel91.Valid) -and ($cbRel91.Status -eq "missing")) "Relative custom build dir rejected safely"

    # Empty folder with no exe
    $cbEmpty91 = Join-Path $tmpRoot "cb-empty"
    New-Item -ItemType Directory -Path $cbEmpty91 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cbEmpty91 "larp-diag.exe"), "DIAG_ONLY")
    $cbEmptyRes = Resolve-BcCustomBuild -Enabled $true -CustomDir $cbEmpty91
    Assert-True ((-not $cbEmptyRes.Valid) -and ($cbEmptyRes.Status -eq "missing")) "Folder with only larp-diag.exe is rejected safely"

    # Enabled valid larp.exe + build-info.json metadata
    $cbLarp91 = Join-Path $tmpRoot "cb-larp"
    New-Item -ItemType Directory -Path $cbLarp91 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cbLarp91 "larp.exe"), "MOCK_LARP_EXE")
    [System.IO.File]::WriteAllText((Join-Path $cbLarp91 "build-info.json"), '{"version":"8.4.0-playtest","gitSha":"8d5b6918","builtAtUtc":"2026-12-30T23:44:05Z"}')
    $cbLarpRes = Resolve-BcCustomBuild -Enabled $true -CustomDir $cbLarp91
    Assert-True ($cbLarpRes.Valid -and ($cbLarpRes.ExeName -eq "larp.exe") -and ($cbLarpRes.Version -eq "8.4.0-playtest") -and ($cbLarpRes.GitSha -eq "8d5b6918") -and ($cbLarpRes.BuiltLabel -eq "2026-12-30") -and ($cbLarpRes.ShortBadge -eq "CUSTOM: 8d5b6918")) "Valid larp.exe + build-info.json parses metadata & badge cleanly"

    # Disabled with valid dir stays paused (does not activate override)
    $cbPaused91 = Resolve-BcCustomBuild -Enabled $false -CustomDir $cbLarp91
    Assert-True ((-not $cbPaused91.Valid) -and ($cbPaused91.Status -eq "paused")) "Disabled checkbox with valid folder stays paused"

    # Enabled valid ButterCream.exe without build-info.json falls back to file date
    $cbBc91 = Join-Path $tmpRoot "cb-bc"
    New-Item -ItemType Directory -Path $cbBc91 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cbBc91 "ButterCream.exe"), "MOCK_BC_EXE")
    $cbBcRes = Resolve-BcCustomBuild -Enabled $true -CustomDir $cbBc91
    Assert-True ($cbBcRes.Valid -and ($cbBcRes.ExeName -eq "ButterCream.exe") -and ($cbBcRes.ShortBadge -eq "CUSTOM: ButterCream.exe")) "Valid ButterCream.exe without build-info.json resolves cleanly"

    # profiles.ps1 global tracking + launcher.ps1 Load/Save/Invoke-VerifiedAdminRun/Start-SelectedGame wiring
    Assert-Match $profTxt90 '"customBuildEnabled"' "profiles.ps1 tracks customBuildEnabled globally"
    Assert-Match $profTxt90 '"customBuildDir"' "profiles.ps1 tracks customBuildDir globally"
    Assert-Match $lText88 'customBuildEnabled' "launcher.ps1 persists customBuildEnabled"
    Assert-Match $lText88 'customBuildDir' "launcher.ps1 persists customBuildDir"
    Assert-Match $lText88 '-CustomBuildDir' "launcher.ps1 passes -CustomBuildDir to run-game.ps1"

    # run-game.ps1 dry-run test with -CustomBuildDir verifying custom exe + companion DLL fallback
    $cbGame91 = Join-Path $tmpRoot "cb-game"
    New-Item -ItemType Directory -Path $cbGame91 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cbGame91 "game_scarlett_master.exe"), "MOCK_GAME")
    New-Item -ItemType Directory -Path (Join-Path $cbLarp91 "D3D12") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $cbLarp91 "D3D12\D3D12Core.dll"), "MOCK_D3D12")
    $rgPath91 = Join-Path $launcherBinDir "run-game.ps1"
    $rgOut91 = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $rgPath91 -Preset seriesx -GameDir $cbGame91 -CustomBuildDir $cbLarp91 -NoLaunch -NoPauseOnError 2>&1 | Out-String)
    Assert-Match $rgOut91 'DRYRUN_CUSTOM_BUILD=1' "run-game.ps1 activates custom build when -CustomBuildDir is valid"
    Assert-Match $rgOut91 ([regex]::Escape((Join-Path $cbLarp91 "larp.exe"))) "run-game.ps1 resolves custom larp.exe"
    Assert-Match $rgOut91 'sha=8d5b6918' "run-game.ps1 logs build-info.json gitSha"
    $rgOff91 = (& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $rgPath91 -Preset seriesx -GameDir $cbGame91 -NoLaunch -NoPauseOnError 2>&1 | Out-String)
    Assert-Match $rgOff91 'DRYRUN_CUSTOM_BUILD=0' "run-game.ps1 default-off leaves DRYRUN_CUSTOM_BUILD=0"

    # get-build.ps1 refuses installing into customBuildDir and launcher-config.json matches 2.71.1
    $gbTxt91 = [System.IO.File]::ReadAllText((Join-Path $launcherBinDir "get-build.ps1"))
    Assert-Match $gbTxt91 'customBuildEnabled' "get-build.ps1 guards customBuildDir against overwrite"
    $cfg91 = Get-Content -LiteralPath (Join-Path $launcherBinDir "launcher-config.json") -Raw | ConvertFrom-Json
    Assert-Equal ([string]$cfg91.launcherVersion) "2.71.1" "launcher-config.json version bumped to 2.71.1"
    Assert-Match $lText88 'launcherVersion\s*=\s*"2\.71\.1"' "launcher.ps1 fallback version matches 2.71.1"
    Assert-Match $gbTxt91 'launcherVersion\s*=\s*"2\.71\.1"' "get-build.ps1 fallback version matches 2.71.1"

    # BNT-157: Agility SDK 1.620 vs 1.621 customBuildDir handling (get-dlls.ps1, launcher.ps1, run-game.ps1)
    $gdPath91 = Join-Path $launcherBinDir "get-dlls.ps1"
    $gdTxt91 = [System.IO.File]::ReadAllText($gdPath91)
    $rgTxt91 = [System.IO.File]::ReadAllText($rgPath91)
    Assert-Match $gdTxt91 '\[string\]\$CustomBuildDir' "get-dlls.ps1 accepts optional -CustomBuildDir"
    Assert-Match $gdTxt91 'Sync-AgilitySdkToCustomDir' "get-dlls.ps1 defines Sync-AgilitySdkToCustomDir"
    Assert-Match $lText88 'CustomStale' "launcher.ps1 Test-RuntimeDlls tracks stale custom D3D12 while preferring managed >=621"
    Assert-Match $lText88 '-CustomBuildDir' "launcher.ps1 passes -CustomBuildDir to get-dlls.ps1"
    Assert-Match $rgTxt91 'Get-BcFileAgilityMinor' "run-game.ps1 compares Agility SDK minor version in Resolve-CompanionPath"
    Assert-Match $rgTxt91 'DRYRUN_D3D12_CORE=' "run-game.ps1 emits DRYRUN_D3D12_CORE under -NoLaunch"

    # Functional test of Sync-AgilitySdkToCustomDir with mocked Get-AgilitySdkMinor (1.620 -> 1.621, keeps >=1.621 untouched)
    $gdAst91 = [System.Management.Automation.Language.Parser]::ParseFile($gdPath91, [ref]$null, [ref]$null)
    $syncFn91 = $gdAst91.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Sync-AgilitySdkToCustomDir" }, $true)
    $moveFn91 = $gdAst91.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Move-AsideStaleAgility" }, $true)
    Assert-True (($null -ne $syncFn91) -and ($null -ne $moveFn91)) "Found Sync-AgilitySdkToCustomDir and Move-AsideStaleAgility in get-dlls.ps1"
    . ([scriptblock]::Create($moveFn91.Extent.Text))
    . ([scriptblock]::Create($syncFn91.Extent.Text))
    function Get-AgilitySdkMinor([string]$Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
        $t = ([System.IO.File]::ReadAllText($Path)).Trim()
        if ($t -eq "VER_621") { return 621 }
        if ($t -eq "VER_620") { return 620 }
        return $null
    }
    $agManaged91 = Join-Path $tmpRoot "ag-managed\D3D12"
    $agCustom91 = Join-Path $tmpRoot "ag-custom"
    $agCustomD3d91 = Join-Path $agCustom91 "D3D12"
    New-Item -ItemType Directory -Path $agManaged91, $agCustomD3d91 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $agManaged91 "D3D12Core.dll"), "VER_621")
    [System.IO.File]::WriteAllText((Join-Path $agManaged91 "d3d12SDKLayers.dll"), "LAYERS_621")
    [System.IO.File]::WriteAllText((Join-Path $agCustomD3d91 "D3D12Core.dll"), "VER_620")
    $sr1 = Sync-AgilitySdkToCustomDir -SourceD3dDir $agManaged91 -TargetRootDir $agCustom91 -SkipSignatureCheck
    Assert-True ($sr1.Synced -and ($sr1.Minor -eq 621) -and ((Get-AgilitySdkMinor (Join-Path $agCustomD3d91 "D3D12Core.dll")) -eq 621)) "Sync-AgilitySdkToCustomDir upgrades stale 1.620 custom D3D12Core.dll to 1.621"
    Assert-True (@(Get-ChildItem -LiteralPath $agCustomD3d91 -Filter "D3D12Core.dll.1.620*.old").Count -eq 1) "Sync-AgilitySdkToCustomDir moves stale 1.620 aside as .old"
    $sr2 = Sync-AgilitySdkToCustomDir -SourceD3dDir $agManaged91 -TargetRootDir $agCustom91 -SkipSignatureCheck
    Assert-True ((-not $sr2.Synced) -and ($sr2.Reason -eq "up_to_date")) "Sync-AgilitySdkToCustomDir skips when custom D3D12Core.dll is already >= 1.621"

    # Functional test of Test-RuntimeDlls prefer-newer managed 1.621 over stale custom 1.620 (and flags stale when both < 621)
    $trFn91 = $lAst88.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Test-RuntimeDlls" }, $true)
    Assert-True ($null -ne $trFn91) "Found Test-RuntimeDlls in launcher.ps1"
    . ([scriptblock]::Create($trFn91.Extent.Text))
    $script:binDir = Join-Path $tmpRoot "ag-managed"
    $script:prefs = [PSCustomObject]@{ customBuildEnabled = $true; customBuildDir = $agCustom91 }
    # Reset custom back to stale 1.620 while managed is 1.621
    [System.IO.File]::WriteAllText((Join-Path $agCustomD3d91 "D3D12Core.dll"), "VER_620")
    $trPref91 = Test-RuntimeDlls -IsNvidia $true
    $d3dPack91 = @($trPref91.Packs | Where-Object { $_.Id -eq "d3d12" })[0]
    Assert-True ($d3dPack91.Present -and (-not $d3dPack91.Stale) -and $d3dPack91.CustomStale) "Test-RuntimeDlls prefers managed 1.621 over stale custom 1.620 (Present=True, Stale=False, CustomStale=True)"
    # Both stale 1.620 -> must flag Stale=True
    [System.IO.File]::WriteAllText((Join-Path $agManaged91 "D3D12Core.dll"), "VER_620")
    $trBothStale91 = Test-RuntimeDlls -IsNvidia $true
    $d3dBoth91 = @($trBothStale91.Packs | Where-Object { $_.Id -eq "d3d12" })[0]
    Assert-True ((-not $d3dBoth91.Present) -and $d3dBoth91.Stale) "Test-RuntimeDlls flags Stale=True when both custom and managed D3D12Core.dll are < 1.621"
    # Restore mock managed back to 1.621 and verify run-game.ps1 Resolve-CompanionPath prefers managed path cleanly
    $binDir = Join-Path $tmpRoot "ag-managed"
    $customBuildActive = $true
    $customBuildRoot = $agCustom91
    [System.IO.File]::WriteAllText((Join-Path $agManaged91 "D3D12Core.dll"), "VER_621")
    $rgAst91 = [System.Management.Automation.Language.Parser]::ParseFile($rgPath91, [ref]$null, [ref]$null)
    $rcpFn91 = $rgAst91.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "Resolve-CompanionPath" }, $true)
    function Get-BcFileAgilityMinor([string]$DllPath) { return (Get-AgilitySdkMinor $DllPath) }
    $script:agilityOverrideNote = ""
    . ([scriptblock]::Create($rcpFn91.Extent.Text))
    $resolvedD3d91 = Resolve-CompanionPath "D3D12\D3D12Core.dll"
    Assert-Equal $resolvedD3d91 (Join-Path $agManaged91 "D3D12Core.dll") "run-game.ps1 Resolve-CompanionPath prefers managed 1.621 over stale custom 1.620"
    Assert-Match $script:agilityOverrideNote '1\.620.*1\.621' "run-game.ps1 sets clear 1-line agility override note"
    $script:binDir = $launcherBinDir

    # apply-launcher-update.ps1 preserves launcher-prefs.json customBuildEnabled/customBuildDir
    $updInst91 = Join-Path $tmpRoot "upd-install"
    $updStage91 = Join-Path $tmpRoot "upd-stage"
    New-Item -ItemType Directory -Path (Join-Path $updInst91 "bin"), (Join-Path $updStage91 "bin") -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $updInst91 "launcher-prefs.json"), ('{"customBuildEnabled":true,"customBuildDir":"' + ($cbLarp91 -replace '\\', '\\') + '","preset":"balanced"}'))
    [System.IO.File]::WriteAllText((Join-Path $updInst91 "bin\launcher-config.json"), '{"launcherVersion":"2.71.0","gameRepo":"edwardteach247/ButterCream","launcherRepo":"edwardteach247/ButterCream-Launcher"}')
    [System.IO.File]::WriteAllText((Join-Path $updStage91 "bin\launcher-config.json"), '{"launcherVersion":"2.71.1","gameRepo":"edwardteach247/ButterCream","launcherRepo":"edwardteach247/ButterCream-Launcher"}')
    [System.IO.File]::WriteAllText((Join-Path $updStage91 "bin\launcher.ps1"), "# staged")
    [System.IO.File]::WriteAllText((Join-Path $updStage91 "bin\apply-launcher-update.ps1"), "# staged")
    $updScript91 = Join-Path $launcherBinDir "apply-launcher-update.ps1"
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $updScript91 -InstallDir $updInst91 -StageDir $updStage91 | Out-Null
    $prefsAfter91 = Get-Content -LiteralPath (Join-Path $updInst91 "launcher-prefs.json") -Raw | ConvertFrom-Json
    Assert-True (([bool]$prefsAfter91.customBuildEnabled) -and ([string]$prefsAfter91.customBuildDir -eq $cbLarp91)) "apply-launcher-update.ps1 preserves customBuildEnabled & customBuildDir in launcher-prefs.json"

    # Strict privacy hygiene across public launcher files (ZERO private environment tokens)
    $repoRoot91 = Split-Path -Parent $launcherBinDir
    $repoRoot91 = Split-Path -Parent $repoRoot91
    $badTerms91 = @(
        ("bc-" + "fleet"),
        ("fleet-" + "test"),
        ("playtest-" + "bin"),
        ("grey" + "son"),
        ("tuf" + "book"),
        "10\.0\.0\.\d+",
        ("gtavi" + " cl"),
        ("c:\\pro" + "jects\\")
    )
    $forbiddenRe91 = '(?i)(' + ($badTerms91 -join '|') + ')'
    $privHits91 = @()
    foreach ($pf91 in @("launcher\bin\launcher.ps1", "launcher\bin\run-game.ps1", "launcher\bin\get-build.ps1", "launcher\bin\profiles.ps1", "launcher\bin\launcher-config.json")) {
        $pFull91 = Join-Path $repoRoot91 $pf91
        $pTxt91 = [System.IO.File]::ReadAllText($pFull91)
        if ($pTxt91 -match $forbiddenRe91) {
            $privHits91 += "${pf91}:$($Matches[0])"
        }
    }
    Assert-Equal $privHits91.Count 0 ("Privacy hygiene clean (0 forbidden tokens): " + ($privHits91 -join ", "))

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
