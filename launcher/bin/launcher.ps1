[CmdletBinding()]
param(
    [ValidateSet("", "maxfps", "seriesx", "maxsettings")]
    [string]$Preset = "",
    [ValidateSet("", "precompile", "fast")]
    [string]$PipelineMode = "",
    [ValidateSet("release", "diag")]
    [string]$Channel = "release",
    [string]$GameDir = "",
    [switch]$Text,
    [switch]$NoLaunch,
    [switch]$SelfTest,
    [string]$CaptureDir = ""
)

$ErrorActionPreference = "Stop"

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$larpExe = Join-Path $binDir "larp.exe"
$larpDiagExe = Join-Path $binDir "larp-diag.exe"
$runGameScript = Join-Path $binDir "run-game.ps1"
$getDllsScript = Join-Path $binDir "get-dlls.ps1"
$getBuildScript = Join-Path $binDir "get-build.ps1"
$configFile = Join-Path $binDir "launcher-config.json"
$installedFile = Join-Path $binDir "installed-builds.json"
$gameDirFile = Join-Path $rootDir "game-dir.txt"
$prefsFile = Join-Path $rootDir "launcher-prefs.json"
$versionFile = Join-Path $binDir "version.txt"

function Load-LauncherConfig {
    $c = [PSCustomObject]@{
        launcherVersion     = "2.0.0"
        gameRepo            = "edwardteach247/ButterCream"
        launcherRepo        = ""
        launcherManifestUrl = ""
    }
    if (Test-Path -LiteralPath $configFile -PathType Leaf) {
        try {
            $parsed = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            if ($parsed.launcherVersion) { $c.launcherVersion = [string]$parsed.launcherVersion }
            if ($parsed.gameRepo) { $c.gameRepo = [string]$parsed.gameRepo }
            if ($null -ne $parsed.launcherRepo) { $c.launcherRepo = [string]$parsed.launcherRepo }
            if ($null -ne $parsed.launcherManifestUrl) { $c.launcherManifestUrl = [string]$parsed.launcherManifestUrl }
        } catch {}
    }
    return $c
}

function Save-LauncherConfig($CfgObj) {
    try {
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($configFile, ($CfgObj | ConvertTo-Json -Depth 4), $utf8NoBom)
    } catch {}
}

$script:launcherCfg = Load-LauncherConfig

function Get-InstalledBuildState {
    $hasNormal = Test-Path -LiteralPath $larpExe -PathType Leaf
    $hasDiag = Test-Path -LiteralPath $larpDiagExe -PathType Leaf
    $hasProfiler = Test-Path -LiteralPath (Join-Path $rootDir "scripts\profile\buttercreme-profile.ps1") -PathType Leaf

    $relMeta = $null
    $diagMeta = $null
    if (Test-Path -LiteralPath $installedFile -PathType Leaf) {
        try {
            $ib = Get-Content -LiteralPath $installedFile -Raw | ConvertFrom-Json
            $relMeta = $ib.release
            $diagMeta = $ib.diag
        } catch {}
    }

    $normalLabel = "Not installed"
    if ($hasNormal) {
        if ($relMeta -and $relMeta.tag) {
            $cPart = if ($relMeta.commit) { " ($($relMeta.commit))" } else { "" }
            $normalLabel = "$($relMeta.tag)$cPart"
        } elseif (Test-Path -LiteralPath $versionFile -PathType Leaf) {
            $vp = ((Get-Content -LiteralPath $versionFile -TotalCount 1 -ErrorAction SilentlyContinue) -split '\|')
            $normalLabel = if ($vp.Count -ge 1 -and $vp[0]) { "local ($($vp[0].Trim()))" } else { "Installed (local)" }
        } else {
            $normalLabel = "Installed (local)"
        }
    }

    $diagLabel = "Not installed"
    if ($hasDiag) {
        if ($diagMeta -and $diagMeta.tag) {
            $cPart = if ($diagMeta.commit) { " ($($diagMeta.commit))" } else { "" }
            $diagLabel = "$($diagMeta.tag)$cPart"
        } else {
            $diagLabel = "Installed (local)"
        }
    }

    return [PSCustomObject]@{
        HasNormal   = $hasNormal
        HasDiag     = $hasDiag
        HasProfiler = $hasProfiler
        NormalMeta  = $relMeta
        DiagMeta    = $diagMeta
        NormalLabel = $normalLabel
        DiagLabel   = $diagLabel
    }
}

$buildCommit = "v" + $script:launcherCfg.launcherVersion
if (Test-Path -LiteralPath $versionFile -PathType Leaf) {
    $vParts = ((Get-Content -LiteralPath $versionFile -TotalCount 1 -ErrorAction SilentlyContinue) -split '\|')
    if ($vParts.Count -ge 1 -and -not [string]::IsNullOrWhiteSpace($vParts[0])) {
        $buildCommit = $vParts[0].Trim()
    }
}

function Normalize-FolderPath([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return "" }
    return $Raw.Trim().Trim('"').TrimEnd('\', '/')
}

function Test-GameFolder([string]$FolderPath) {
    $p = Normalize-FolderPath $FolderPath
    if ([string]::IsNullOrWhiteSpace($p)) {
        return [PSCustomObject]@{
            State   = "Empty"
            Valid   = $false
            Path    = ""
            Message = "REQUIRED: point to your v1.0.2.1 game files (containing game_scarlett_master.exe)."
        }
    }
    if (-not (Test-Path -LiteralPath $p -PathType Container)) {
        return [PSCustomObject]@{
            State   = "MissingDir"
            Valid   = $false
            Path    = $p
            Message = "Folder does not exist. Click 'Browse Folder...' to select your game files folder."
        }
    }
    $exe = Join-Path $p "game_scarlett_master.exe"
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
        return [PSCustomObject]@{
            State   = "MissingExe"
            Valid   = $false
            Path    = $p
            Message = "game_scarlett_master.exe was not found in this folder. Select the folder containing your unpacked game files."
        }
    }
    $ttdb = Join-Path $p "data\ttdb\graphics\ttdb_graphics.ttpf"
    if (-not (Test-Path -LiteralPath $ttdb -PathType Leaf)) {
        return [PSCustomObject]@{
            State   = "WarningTtdb"
            Valid   = $true
            Path    = $p
            Message = "WARNING: game_scarlett_master.exe found, but data\ttdb\graphics\ttdb_graphics.ttpf is missing (game may crash after title screen)."
        }
    }
    return [PSCustomObject]@{
        State   = "Ok"
        Valid   = $true
        Path    = $p
        Message = "Game files verified (game_scarlett_master.exe & texture DB found)."
    }
}

function Get-SavedGameDir {
    if (-not [string]::IsNullOrWhiteSpace($GameDir)) {
        return (Normalize-FolderPath $GameDir)
    }
    if (Test-Path -LiteralPath $gameDirFile -PathType Leaf) {
        $line = Get-Content -LiteralPath $gameDirFile -TotalCount 1 -ErrorAction SilentlyContinue
        $norm = Normalize-FolderPath $line
        if (-not [string]::IsNullOrWhiteSpace($norm)) { return $norm }
    }
    foreach ($localCand in @((Join-Path $rootDir "game"), $rootDir)) {
        if (Test-Path -LiteralPath (Join-Path $localCand "game_scarlett_master.exe") -PathType Leaf) {
            return $localCand
        }
    }
    return ""
}

function Save-GameDir([string]$PathValue) {
    $norm = Normalize-FolderPath $PathValue
    if (-not [string]::IsNullOrWhiteSpace($norm)) {
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($gameDirFile, $norm + "`r`n", $utf8NoBom)
    }
}

function Load-Prefs {
    $defaults = [PSCustomObject]@{
        preset             = "seriesx"
        pipelineMode       = "precompile"
        perfOverlay        = $true
        setHighPerfGpu     = $true
        localReleaseSource = ""
    }
    if (Test-Path -LiteralPath $prefsFile -PathType Leaf) {
        try {
            $parsed = Get-Content -LiteralPath $prefsFile -Raw | ConvertFrom-Json
            if ($parsed.preset -in @("maxfps", "seriesx", "maxsettings")) { $defaults.preset = $parsed.preset }
            if ($parsed.pipelineMode -in @("precompile", "fast")) { $defaults.pipelineMode = $parsed.pipelineMode }
            if ($null -ne $parsed.perfOverlay) { $defaults.perfOverlay = [bool]$parsed.perfOverlay }
            if ($null -ne $parsed.setHighPerfGpu) { $defaults.setHighPerfGpu = [bool]$parsed.setHighPerfGpu }
            if ($null -ne $parsed.localReleaseSource) { $defaults.localReleaseSource = [string]$parsed.localReleaseSource }
        } catch {}
    }
    return $defaults
}

function Save-Prefs([string]$SelectedPreset, [string]$SelectedPipelineMode, [bool]$PerfOverlay, [bool]$SetHighPerfGpu, [string]$LocalReleaseSource = $null) {
    try {
        $curLocal = if ($null -ne $LocalReleaseSource) { $LocalReleaseSource } elseif ($script:prefs) { [string]$script:prefs.localReleaseSource } else { "" }
        $obj = [PSCustomObject]@{
            preset             = $SelectedPreset
            pipelineMode       = $SelectedPipelineMode
            perfOverlay        = $PerfOverlay
            setHighPerfGpu     = $SetHighPerfGpu
            localReleaseSource = $curLocal
        }
        $json = $obj | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($prefsFile, $json, $utf8NoBom)
        if ($script:prefs) { $script:prefs.localReleaseSource = $curLocal }
    } catch {}
}

function Ensure-NativeProbe {
    if (-not ("BcNativeProbe" -as [type])) {
        try {
            Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class BcNativeProbe {
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    [DllImport("kernel32.dll")]
    public static extern bool IsProcessorFeaturePresent(uint feature);

    const uint CR_SUCCESS = 0;
    const uint CM_LOCATE_DEVNODE_NORMAL = 0;
    const uint ALLOC_LOG_CONF = 0x00000002;
    const uint ResType_Mem = 0x00000001;
    const uint ResType_MemLarge = 0x00000007;

    [DllImport("cfgmgr32.dll", CharSet = CharSet.Unicode)]
    static extern uint CM_Locate_DevNodeW(out uint devInst, string deviceId, uint flags);

    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Get_First_Log_Conf(out IntPtr logConf, uint devInst, uint flags);

    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Free_Log_Conf_Handle(IntPtr logConf);

    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Get_Next_Res_Des(out IntPtr resDes, IntPtr current, uint forResource, out uint resourceId, uint flags);

    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Free_Res_Des_Handle(IntPtr resDes);

    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Get_Res_Des_Data_Size(out uint dataSize, IntPtr resDes, uint flags);

    [DllImport("cfgmgr32.dll")]
    static extern uint CM_Get_Res_Des_Data(IntPtr resDes, byte[] buffer, uint bufferLen, uint flags);

    public static ulong GetMaxPciBarBytes(string pnpDeviceId) {
        if (string.IsNullOrEmpty(pnpDeviceId)) return 0;
        uint devInst;
        if (CM_Locate_DevNodeW(out devInst, pnpDeviceId, CM_LOCATE_DEVNODE_NORMAL) != CR_SUCCESS) return 0;
        IntPtr logConf;
        if (CM_Get_First_Log_Conf(out logConf, devInst, ALLOC_LOG_CONF) != CR_SUCCESS) return 0;
        ulong maxBytes = 0;
        try {
            foreach (uint resType in new uint[] { ResType_MemLarge, ResType_Mem }) {
                IntPtr cur = logConf;
                bool isFirst = true;
                while (true) {
                    IntPtr next;
                    uint gotType;
                    uint cr = CM_Get_Next_Res_Des(out next, cur, resType, out gotType, 0);
                    if (!isFirst) CM_Free_Res_Des_Handle(cur);
                    if (cr != CR_SUCCESS) break;
                    isFirst = false;
                    cur = next;
                    uint sz;
                    if (CM_Get_Res_Des_Data_Size(out sz, cur, 0) == CR_SUCCESS && sz >= 24) {
                        byte[] buf = new byte[sz];
                        if (CM_Get_Res_Des_Data(cur, buf, sz, 0) == CR_SUCCESS) {
                            ulong start = BitConverter.ToUInt64(buf, 8);
                            ulong end = BitConverter.ToUInt64(buf, 16);
                            if (end >= start) {
                                ulong len = (end - start) + 1;
                                if (len > maxBytes) maxBytes = len;
                            }
                        }
                    }
                }
            }
        } finally {
            CM_Free_Log_Conf_Handle(logConf);
        }
        return maxBytes;
    }
}
"@ -ErrorAction SilentlyContinue
        } catch {}
    }
}

function Get-DriveStorageInfo([string]$TargetPath) {
    $result = [PSCustomObject]@{ Drive = "?"; FreeGb = -1.0; Kind = "Unknown"; IsHdd = $false; IsNvme = $false; IsSsd = $false }
    try {
        $rootP = [System.IO.Path]::GetPathRoot($TargetPath)
        if ([string]::IsNullOrWhiteSpace($rootP)) { return $result }
        $letter = $rootP.Substring(0, 1).ToUpperInvariant()
        $result.Drive = $letter + ":"
        $di = New-Object System.IO.DriveInfo($letter)
        if ($di.IsReady) {
            $result.FreeGb = [math]::Round($di.AvailableFreeSpace / 1GB, 1)
        }
        $part = Get-CimInstance -Namespace "root\Microsoft\Windows\Storage" -ClassName "MSFT_Partition" -Filter ("DriveLetter='" + $letter + "'") -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($part -and $null -ne $part.DiskNumber) {
            $disk = Get-CimInstance -Namespace "root\Microsoft\Windows\Storage" -ClassName "MSFT_PhysicalDisk" -ErrorAction SilentlyContinue |
                Where-Object { [string]$_.DeviceId -eq [string]$part.DiskNumber } | Select-Object -First 1
            if ($disk) {
                if ($disk.MediaType -eq 3) {
                    $result.Kind = "HDD"
                    $result.IsHdd = $true
                } elseif ($disk.MediaType -eq 4 -or $disk.MediaType -eq 5) {
                    $result.IsSsd = $true
                    if ($disk.BusType -eq 17) {
                        $result.Kind = "NVMe SSD"
                        $result.IsNvme = $true
                    } else {
                        $result.Kind = "SSD"
                    }
                }
            }
        }
    } catch {}
    return $result
}

function Get-SystemAudit($GpuInfo, [string]$GamePath = "") {
    Ensure-NativeProbe
    $hasNative = ($null -ne ("BcNativeProbe" -as [type]))

    # 1. OS & Build
    $is64 = [Environment]::Is64BitOperatingSystem
    $buildNum = [Environment]::OSVersion.Version.Build
    $dispVer = ""
    try {
        $cv = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
        if ($cv.CurrentBuildNumber) { $buildNum = [int]$cv.CurrentBuildNumber }
        if ($cv.DisplayVersion) { $dispVer = $cv.DisplayVersion.ToString().Trim() }
    } catch {}
    $osShort = if ($buildNum -ge 22000) { "Win11" } else { "Win10" }
    $osLabel = if ($dispVer) { "$osShort $dispVer (Build $buildNum)" } else { "$osShort (Build $buildNum)" }
    $osOk = ($is64 -and $buildNum -ge 19041)

    # 2. CPU ISA (x86-64-v3 required: SSE4.1, SSE4.2, AVX, AVX2; AVX-512 nice-to-have)
    $hasSse41 = $true; $hasSse42 = $true; $hasAvx = $true; $hasAvx2 = $true; $hasAvx512 = $false
    if ($hasNative) {
        $hasSse41  = [BcNativeProbe]::IsProcessorFeaturePresent(37)
        $hasSse42  = [BcNativeProbe]::IsProcessorFeaturePresent(38)
        $hasAvx    = [BcNativeProbe]::IsProcessorFeaturePresent(39)
        $hasAvx2   = [BcNativeProbe]::IsProcessorFeaturePresent(40)
        $hasAvx512 = [BcNativeProbe]::IsProcessorFeaturePresent(41)
    }
    $missingIsa = @()
    if (-not $hasSse41) { $missingIsa += "SSE4.1" }
    if (-not $hasSse42) { $missingIsa += "SSE4.2" }
    if (-not $hasAvx)   { $missingIsa += "AVX" }
    if (-not $hasAvx2)  { $missingIsa += "AVX2" }
    $cpuIsaOk = ($missingIsa.Count -eq 0)
    $threads = [Environment]::ProcessorCount

    # 3. System RAM & XMP/EXPO
    $ramGb = 0.0
    try {
        $osCim = Get-CimInstance -ClassName "Win32_OperatingSystem" -ErrorAction SilentlyContinue
        if ($osCim -and $osCim.TotalVisibleMemorySize) {
            $ramGb = [math]::Round(([double]$osCim.TotalVisibleMemorySize) / 1MB, 1)
        }
    } catch {}
    $ramState = if ($ramGb -ge 24) { "PASS" } elseif ($ramGb -ge 15.0) { "WARN" } elseif ($ramGb -gt 0) { "FAIL" } else { "INFO" }

    $ramCfgMhz = 0; $ramRatedMhz = 0; $xmpSlow = $false
    try {
        $dimms = @(Get-CimInstance -ClassName "Win32_PhysicalMemory" -ErrorAction SilentlyContinue | Where-Object { $_.Capacity -gt 0 })
        foreach ($d in $dimms) {
            $r = if ($d.Speed) { [int]$d.Speed } else { 0 }
            $c = if ($d.ConfiguredClockSpeed) { [int]$d.ConfiguredClockSpeed } else { 0 }
            if ($c -gt $ramCfgMhz) { $ramCfgMhz = $c }
            if ($r -gt $ramRatedMhz) { $ramRatedMhz = $r }
            if ($r -ge 2400 -and $c -ge 1600 -and ($c + 200) -lt $r) { $xmpSlow = $true }
        }
    } catch {}

    # 4. GPU & Resizable BAR (Cross-vendor cfgmgr32 Large Memory Range + nvidia-smi BAR1 fallback)
    $gpuOk = ($GpuInfo.Name -notmatch 'Microsoft Basic|Detecting' -and ($GpuInfo.VramGb -eq 0 -or $GpuInfo.VramGb -ge 6.0))
    $gpuState = if (-not $gpuOk) { "FAIL" } elseif ($GpuInfo.VramGb -gt 0 -and $GpuInfo.VramGb -lt 8.0) { "WARN" } else { "PASS" }

    $rebarState = "UNKNOWN"
    $barGb = 0.0
    $barMb = 0
    if ($hasNative) {
        try {
            $vcs = @(Get-CimInstance -ClassName "Win32_VideoController" -ErrorAction SilentlyContinue |
                Where-Object { $_.PNPDeviceID -match '^PCI\\VEN_(10DE|1002|8086)' })
            # Prefer discrete GPU (NVIDIA/AMD) or name match, taking largest BAR across matching PCI adapters
            $preferred = @($vcs | Where-Object {
                ($GpuInfo.IsNvidia -and $_.PNPDeviceID -match 'VEN_10DE') -or
                ($GpuInfo.Name -and $_.Name -and $_.Name.Trim().Equals($GpuInfo.Name.Trim(), [System.StringComparison]::OrdinalIgnoreCase))
            })
            if ($preferred.Count -eq 0) { $preferred = $vcs }
            [uint64]$bestBytes = 0
            foreach ($vc in $preferred) {
                $b = [BcNativeProbe]::GetMaxPciBarBytes($vc.PNPDeviceID)
                if ($b -gt $bestBytes) { $bestBytes = $b }
            }
            if ($bestBytes -gt 0) {
                $barMb = [int][math]::Round($bestBytes / 1MB, 0)
                $barGb = [math]::Round($bestBytes / 1GB, 1)
                $rebarState = if ($bestBytes -gt (256MB)) { "ON" } else { "OFF" }
            }
        } catch {}
    }
    if ($rebarState -eq "UNKNOWN" -and $GpuInfo.IsNvidia) {
        $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
        if (-not $smi) {
            $fb = Join-Path $env:SystemRoot "System32\nvidia-smi.exe"
            if (Test-Path -LiteralPath $fb -PathType Leaf) { $smi = $fb }
        }
        if ($smi) {
            try {
                $exe = if ($smi -is [string]) { $smi } else { $smi.Source }
                $q = & $exe -q -d MEMORY 2>$null
                $inBar1 = $false
                foreach ($line in $q) {
                    if ($line -match 'BAR1 Memory Usage') { $inBar1 = $true; continue }
                    if ($inBar1 -and $line -match '^\s*Total\s*:\s*(\d+)\s*MiB') {
                        $barMb = [int]$Matches[1]
                        $barGb = [math]::Round($barMb / 1024.0, 1)
                        $rebarState = if ($barMb -gt 256) { "ON" } else { "OFF" }
                        break
                    }
                }
            } catch {}
        }
    }

    # 5. HAGS, Power Plan, Game Mode
    $hagsOn = $false
    try {
        $hwSch = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name "HwSchMode" -ErrorAction SilentlyContinue).HwSchMode
        $hagsOn = ($hwSch -eq 2)
    } catch {}

    $gameModeOn = $true
    try {
        $gm = (Get-ItemProperty -LiteralPath "HKCU:\Software\Microsoft\GameBar" -Name "AutoGameModeEnabled" -ErrorAction SilentlyContinue).AutoGameModeEnabled
        if ($null -ne $gm -and [int]$gm -eq 0) { $gameModeOn = $false }
    } catch {}

    $powerPlan = "Balanced"
    $powerSaver = $false
    try {
        $psRaw = (& powercfg /getactivescheme 2>$null) -join " "
        if ($psRaw -match '\(([^)]+)\)') {
            $powerPlan = $Matches[1].Trim()
            if ($powerPlan -match 'Power saver') { $powerSaver = $true }
        }
    } catch {}

    # 6. Storage (Release/Cache drive & Game drive if configured)
    $cacheStore = Get-DriveStorageInfo $rootDir
    $storageWarn = ($cacheStore.IsHdd -or ($cacheStore.FreeGb -ge 0 -and $cacheStore.FreeGb -lt 10.0))
    $gameStore = $null
    if (-not [string]::IsNullOrWhiteSpace($GamePath) -and (Test-Path -LiteralPath $GamePath -PathType Container)) {
        $gs = Get-DriveStorageInfo $GamePath
        if ($gs.Drive -ne $cacheStore.Drive) { $gameStore = $gs }
        if ($gs.IsHdd) { $storageWarn = $true }
    }

    # Build structured Requirement & Nice-to-Have rows
    $reqItems = @(
        [PSCustomObject]@{
            Name   = "64-bit Windows 10/11"
            Status = if ($osOk) { "PASS" } else { "FAIL" }
            Value  = if ($is64) { $osLabel } else { "32-bit OS ($osLabel)" }
            Note   = if ($osOk) { "Supported DirectX 12 x64 host OS." } else { "64-bit Windows 10 (2004+) or Windows 11 is required." }
        },
        [PSCustomObject]@{
            Name   = "CPU Instructions (AVX2 & SSE4.2)"
            Status = if ($cpuIsaOk) { "PASS" } else { "FAIL" }
            Value  = if ($cpuIsaOk) { "x86-64-v3 Ready (SSE4.1/4.2 + AVX + AVX2)" } else { "MISSING: " + ($missingIsa -join ", ") }
            Note   = if ($cpuIsaOk) { "Meets ButterCreme FullNative x86-64-v3 binary requirement." } else { "Required! Binary is compiled for x86-64-v3 (AVX2/SSE4.2) and will crash on CPUs lacking it." }
        },
        [PSCustomObject]@{
            Name   = "DirectX 12 GPU & VRAM"
            Status = $gpuState
            Value  = if ($GpuInfo.VramGb -gt 0) { "$($GpuInfo.Name) ($($GpuInfo.VramGb) GB VRAM)" } else { $GpuInfo.Name }
            Note   = if ($gpuState -eq "FAIL") { "A dedicated DX12 GPU (8 GB+ VRAM recommended) is required." } elseif ($gpuState -eq "WARN") { "Under 8 GB VRAM is very tight - use Max FPS preset and lower Texture Detail in F10." } elseif ($GpuInfo.VramGb -lt 11.5) { "8-10 GB VRAM: Max FPS / Series S preset recommended." } else { "12 GB+ VRAM: Ready for Series X & 1440p->4K Max Settings." }
        },
        [PSCustomObject]@{
            Name   = "System Memory (RAM)"
            Status = $ramState
            Value  = if ($ramGb -gt 0) { "$ramGb GB RAM" } else { "Unknown" }
            Note   = if ($ramState -eq "PASS") { "32 GB+ class memory - ample headroom for shader precompile & world streaming." } elseif ($ramState -eq "WARN") { "16 GB meets minimum; close browsers/apps before launching (32 GB recommended)." } else { "Under 16 GB RAM will likely run out of memory during shader compilation." }
        }
    )

    $rebarValue = switch ($rebarState) {
        "ON"      { if ($barGb -ge 1) { "Enabled ($barGb GB BAR1)" } else { "Enabled ($barMb MiB BAR1)" } }
        "OFF"     { "Disabled ($barMb MiB BAR1)" }
        default   { "Could not detect" }
    }
    $rebarNote = if ($rebarState -eq "ON") {
        if ($buildNum -ge 26100) {
            "Active! Unlocks direct ReBAR GPU_UPLOAD heaps (-87% GPU copy-queue stalls)."
        } elseif ($GpuInfo.IsNvidia) {
            "Enabled in BIOS! Enable 'nvapi_cvv' in F10 (or Win11 24H2+) for direct VRAM uploads."
        } else {
            "Enabled in BIOS! Upgrade to Win11 24H2+ to unlock native D3D12 GPU_UPLOAD heaps."
        }
    } elseif ($rebarState -eq "OFF") {
        "Not required, but strongly recommended! Enable 'Above 4G Decoding' + 'Resizable BAR / SAM' in BIOS to cut upload hitches."
    } else {
        "Not required, but recommended if your GPU/motherboard supports Resizable BAR / AMD SAM."
    }

    $storageText = "$($cacheStore.Drive) $($cacheStore.Kind)"
    if ($cacheStore.FreeGb -ge 0) { $storageText += " ($($cacheStore.FreeGb) GB free)" }
    if ($gameStore) { $storageText += " | Game $($gameStore.Drive) $($gameStore.Kind)" }

    $perfItems = @(
        [PSCustomObject]@{
            Name   = "Resizable BAR / AMD SAM"
            Status = if ($rebarState -eq "ON") { "OK" } elseif ($rebarState -eq "OFF") { "TIP" } else { "INFO" }
            Value  = $rebarValue
            Note   = $rebarNote
        },
        [PSCustomObject]@{
            Name   = "Windows 11 I/O & GPU_UPLOAD"
            Status = if ($buildNum -ge 26100) { "OK" } elseif ($buildNum -ge 22621) { "OK" } else { "TIP" }
            Value  = if ($buildNum -ge 26100) { "Win11 24H2+ (GPU_UPLOAD + IoRing v3)" } elseif ($buildNum -ge 22621) { "Win11 22H2+ (IoRing v3)" } else { "Windows 10 (Fallback I/O)" }
            Note   = if ($buildNum -ge 26100) { "Unlocks both native D3D12 GPU_UPLOAD ReBAR heaps and kernel IoRing v3 DirectStorage." } elseif ($buildNum -ge 22621) { "Unlocks kernel IoRing v3 DirectStorage (Win11 24H2+ also adds native GPU_UPLOAD)." } else { "Works fine on Win10; Win11 24H2+ unlocks faster IoRing v3 streaming & GPU_UPLOAD." }
        },
        [PSCustomObject]@{
            Name   = "NVIDIA Shader Heap (0x001ABC0F)"
            Status = if (-not $GpuInfo.IsNvidia) { "INFO" } elseif ($GpuInfo.HeapOk) { "OK" } else { "TIP" }
            Value  = $GpuInfo.HeapLabel
            Note   = if (-not $GpuInfo.IsNvidia) { "AMD/Intel GPUs do not need the NVIDIA shader heap profile." } elseif ($GpuInfo.HeapOk) { "Configured cleanly - prevents 0x887A0005 Device Removed crashes." } else { "Strongly recommended! Click 'Fix NVIDIA Shader Heap' to avoid 0x887A0005 crashes." }
        },
        [PSCustomObject]@{
            Name   = "Hardware GPU Scheduling (HAGS)"
            Status = if ($hagsOn) { "OK" } else { "TIP" }
            Value  = if ($hagsOn) { "Enabled" } else { "Disabled" }
            Note   = if ($hagsOn) { "Ready for DLSS Frame Generation and lower present latency." } else { "Enable in Windows Settings > System > Display > Graphics > Default graphics settings (needed for DLSS Frame Gen)." }
        },
        [PSCustomObject]@{
            Name   = "RAM Speed (XMP / EXPO)"
            Status = if ($xmpSlow) { "TIP" } elseif ($ramCfgMhz -gt 0) { "OK" } else { "INFO" }
            Value  = if ($xmpSlow) { "$ramCfgMhz MT/s (rated $ramRatedMhz MT/s)" } elseif ($ramCfgMhz -gt 0) { "$ramCfgMhz MT/s" } else { "Not reported" }
            Note   = if ($xmpSlow) { "RAM is running below rated speed! Enable XMP/EXPO in BIOS for higher 1% / 0.1% lows." } else { "No under-clocked memory detected." }
        },
        [PSCustomObject]@{
            Name   = "Storage (SSD / NVMe & Space)"
            Status = if ($storageWarn) { "TIP" } elseif ($cacheStore.IsSsd) { "OK" } else { "INFO" }
            Value  = $storageText
            Note   = if ($cacheStore.IsHdd -or ($gameStore -and $gameStore.IsHdd)) { "HDD detected! Move game files and cache to an NVMe/SATA SSD to avoid severe streaming stutters." } elseif ($cacheStore.FreeGb -ge 0 -and $cacheStore.FreeGb -lt 10.0) { "Less than 10 GB free on $($cacheStore.Drive) - shader & DirectStorage cache needs ~6-8 GB." } else { "Fast SSD storage with healthy free space for DirectStorage & PSO cache." }
        },
        [PSCustomObject]@{
            Name   = "CPU Threads, AVX-512 & Power"
            Status = if ($powerSaver -or $threads -lt 8 -or -not $gameModeOn) { "TIP" } else { "OK" }
            Value  = ("$threads threads" + $(if ($hasAvx512) { " + AVX-512" } else { "" }) + " | $powerPlan" + $(if (-not $gameModeOn) { " | Game Mode OFF" } else { "" }))
            Note   = if ($powerSaver) { "Power Saver plan throttles CPU clocks - switch to Balanced or High Performance!" } elseif ($threads -lt 8) { "8+ CPU threads recommended for faster shader precompilation and command recording." } elseif ($hasAvx512) { "Great CPU! AVX-512 accelerates BCPack texture decompression (LARP_BCPACK_FAST)." } else { "Good thread count & power plan for smooth recording and streaming." }
        }
    )

    $reqFailed = @($reqItems | Where-Object { $_.Status -eq "FAIL" })
    $perfTips  = @($perfItems | Where-Object { $_.Status -eq "TIP" })

    # At-a-glance compact summary lines for the main window
    $reqBadgeParts = @(
        ($(if ($osOk) { "[OK]" } else { "[FAIL]" }) + " $osShort x64"),
        ($(if ($cpuIsaOk) { "[OK]" } else { "[FAIL]" }) + " AVX2+SSE4.2"),
        ($(if ($ramState -eq "PASS") { "[OK]" } elseif ($ramState -eq "WARN") { "[TIGHT]" } else { "[LOW]" }) + " $([int][math]::Round($ramGb))GB RAM"),
        ($(if ($gpuState -eq "PASS") { "[OK]" } elseif ($gpuState -eq "WARN") { "[TIGHT]" } else { "[FAIL]" }) + $(if ($GpuInfo.VramGb -gt 0) { " $($GpuInfo.VramGb)GB VRAM" } else { " GPU" }))
    )
    $perfBadgeParts = @(
        ($(if ($rebarState -eq "ON") { "[ON]" } elseif ($rebarState -eq "OFF") { "[OFF]" } else { "[?]" }) + " ReBAR" + $(if ($rebarState -eq "ON" -and $barGb -ge 1) { " ($([int][math]::Round($barGb))GB)" } else { "" })),
        ($(if ($hagsOn) { "[ON]" } else { "[OFF]" }) + " HAGS"),
        ($(if ($cacheStore.IsNvme) { "[OK] NVMe" } elseif ($cacheStore.IsSsd) { "[OK] SSD" } elseif ($cacheStore.IsHdd) { "[SLOW] HDD" } else { "[?] Disk" })),
        ($(if ($buildNum -ge 26100) { "[OK] GPU_UPLOAD" } elseif ($buildNum -ge 22621) { "[OK] IoRing" } else { "[Win10]" })),
        ($(if ($hasAvx512) { "[ON] AVX-512" } else { "${threads}T CPU" }))
    )
    if ($xmpSlow) { $perfBadgeParts += "[SLOW] XMP Off" }
    if ($powerSaver) { $perfBadgeParts += "[TIP] Power Saver" }

    return [PSCustomObject]@{
        ReqItems       = $reqItems
        PerfItems      = $perfItems
        ReqFailed      = $reqFailed
        PerfTips       = $perfTips
        AllReqsOk      = ($reqFailed.Count -eq 0)
        ReqSummary     = "REQ:   " + ($reqBadgeParts -join "   ")
        PerfSummary    = "BOOST: " + ($perfBadgeParts -join "   ")
        RebarState     = $rebarState
        CpuIsaOk       = $cpuIsaOk
        MissingIsa     = $missingIsa
    }
}

function Get-GpuSummary {
    $isNvidia = $false
    $gpuName = "Detecting GPU..."
    $vramGb = 0.0

    $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    if (-not $smi) {
        $fallback = Join-Path $env:SystemRoot "System32\nvidia-smi.exe"
        if (Test-Path -LiteralPath $fallback -PathType Leaf) { $smi = $fallback }
    }
    if ($smi) {
        try {
            $exe = if ($smi -is [string]) { $smi } else { $smi.Source }
            $raw = & $exe --query-gpu=name,memory.total --format=csv,noheader,nounits 2>$null
            if ($LASTEXITCODE -eq 0 -and $raw) {
                $first = ($raw | Select-Object -First 1).ToString().Trim()
                $parts = $first -split ','
                if ($parts.Count -ge 2) {
                    $isNvidia = $true
                    $gpuName = $parts[0].Trim()
                    $vramGb = [math]::Round(([double]($parts[1].Trim())) / 1024.0, 1)
                }
            }
        } catch {}
    }

    if (-not $isNvidia) {
        try {
            $regPath = "HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*"
            $adapters = @(Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue |
                Where-Object { $_.DriverDesc -and $_.DriverDesc -notmatch 'Microsoft Basic|Parsec|Virtual' })
            $best = $adapters | Sort-Object {
                $b = 0.0
                if ($_.'HardwareInformation.qwMemorySize') { $b = [double]$_.'HardwareInformation.qwMemorySize' }
                $b
            } -Descending | Select-Object -First 1
            if ($best) {
                $gpuName = $best.DriverDesc.Trim()
                if ($gpuName -match 'NVIDIA') { $isNvidia = $true }
                if ($best.'HardwareInformation.qwMemorySize') {
                    $vramGb = [math]::Round(([double]$best.'HardwareInformation.qwMemorySize') / 1GB, 1)
                }
            }
        } catch {}
    }

    $recHeapMb = if ($vramGb -gt 0 -and $vramGb -lt 11.5) { 1024 } else { 2048 }
    $heapOk = $true
    $heapLabel = "Not needed (AMD/Intel GPU)"
    if ($isNvidia) {
        $heapOk = $false
        $probeExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
        $heapLabel = if ($probeExe) { "Needs Setup (default 512 MiB)" } else { "Download Game Build first to check" }
        if ($probeExe) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                $outText = ((& $probeExe nv-profile 2>&1) | ForEach-Object { $_.ToString() }) -join "`n"
                if ($outText -match '(\d+)\s*MiB') {
                    $mb = [int]$Matches[1]
                    if ($mb -ge 1024) {
                        $heapOk = $true
                        $heapLabel = "Shader Heap OK ($mb MiB)"
                    } else {
                        $heapOk = $false
                        $heapLabel = "Shader Heap $mb MiB (Fix Recommended)"
                    }
                }
            } catch {} finally {
                $ErrorActionPreference = $prevEap
            }
        }
    }

    return [PSCustomObject]@{
        IsNvidia  = $isNvidia
        Name      = $gpuName
        VramGb    = $vramGb
        RecHeapMb = $recHeapMb
        HeapOk    = $heapOk
        HeapLabel = $heapLabel
    }
}

function Test-RuntimeDlls([bool]$IsNvidia) {
    $hasD3D12 = (Test-Path -LiteralPath (Join-Path $binDir "D3D12\D3D12Core.dll") -PathType Leaf)
    $hasDxc   = (Test-Path -LiteralPath (Join-Path $binDir "dxcompiler.dll") -PathType Leaf)
    $hasDlss  = (Test-Path -LiteralPath (Join-Path $binDir "dlss\nvngx_dlss.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "dlss\nvngx_dlssg.dll") -PathType Leaf)
    $hasFsr   = (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_loader_dx12.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_upscaler_dx12.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_framegeneration_dx12.dll") -PathType Leaf)

    $packs = @(
        [PSCustomObject]@{
            Id       = "d3d12"
            Name     = "D3D12 Agility SDK 1.620.2"
            Files    = "bin\D3D12\D3D12Core.dll"
            Source   = "Official Microsoft NuGet (api.nuget.org)"
            SizeHint = "~33 MB download"
            Present  = $hasD3D12
            Required = $true
        },
        [PSCustomObject]@{
            Id       = "dxc"
            Name     = "DXC Shader Optimizer (Phase 2 -O3)"
            Files    = "bin\dxcompiler.dll + dxil.dll"
            Source   = "Official Microsoft DirectXShaderCompiler GitHub"
            SizeHint = "~31 MB download"
            Present  = $hasDxc
            Required = $true
        },
        [PSCustomObject]@{
            Id       = "dlss"
            Name     = "NVIDIA DLSS & Frame Generation"
            Files    = "bin\dlss\nvngx_dlss.dll + nvngx_dlssg.dll"
            Source   = "Official NVIDIA/DLSS GitHub"
            SizeHint = "~63 MB download"
            Present  = $hasDlss
            Required = $IsNvidia
        },
        [PSCustomObject]@{
            Id       = "fsr"
            Name     = "AMD FidelityFX FSR 3.1/4 & Frame Gen"
            Files    = "bin\fsr\amd_fidelityfx_*_dx12.dll"
            Source   = "Official AMD GPUOpen FidelityFX-SDK GitHub"
            SizeHint = "~83 MB download"
            Present  = $hasFsr
            Required = (-not $IsNvidia)
        }
    )

    $missingReq = @($packs | Where-Object { $_.Required -and -not $_.Present })
    $missingAny = @($packs | Where-Object { -not $_.Present })
    $hasUpscaler = ($hasDlss -or $hasFsr)

    return [PSCustomObject]@{
        Packs           = $packs
        HasD3D12        = $hasD3D12
        HasDxc          = $hasDxc
        HasDlss         = $hasDlss
        HasFsr          = $hasFsr
        HasUpscaler     = $hasUpscaler
        MissingRequired = $missingReq
        MissingAny      = $missingAny
        AllRequiredOk   = ($missingReq.Count -eq 0)
    }
}

function Invoke-DllDownload([string[]]$PackIds) {
    if (-not $PackIds -or $PackIds.Count -eq 0) { return $true }
    $packArg = ($PackIds -join ",")
    $argStr = "-NoProfile -ExecutionPolicy Bypass -File `"$getDllsScript`" -Packs $packArg"
    $proc = Start-Process -FilePath "powershell.exe" -ArgumentList $argStr -WorkingDirectory $rootDir -PassThru
    if ($proc) {
        $proc.WaitForExit()
        return ($proc.ExitCode -eq 0)
    }
    return $false
}

function Invoke-BuildJson([string[]]$ExtraArgs) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $raw = ((& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $getBuildScript @ExtraArgs -Json 2>$null) -join "`n").Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return ($raw | ConvertFrom-Json)
    } catch {
        return $null
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Invoke-BuildInstallConsole([string]$ChannelName, [string]$TagName, [string]$LocalSourceDir = "") {
    $argParts = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", "`"$getBuildScript`"",
        "-Action", "install",
        "-Channel", $ChannelName,
        "-Tag", "`"$TagName`""
    )
    if (-not [string]::IsNullOrWhiteSpace($LocalSourceDir)) {
        $argParts += @("-LocalSource", "`"$LocalSourceDir`"")
    }
    $proc = Start-Process -FilePath "powershell.exe" -ArgumentList ($argParts -join " ") -WorkingDirectory $rootDir -PassThru
    if ($proc) {
        $proc.WaitForExit()
        return ($proc.ExitCode -eq 0)
    }
    return $false
}

function Invoke-NvidiaHeapFix([int]$TargetMb) {
    $fixExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if (-not $fixExe) { return $false }
    $psCmd = "& `"$fixExe`" nv-profile --mb $TargetMb; Write-Host ''; Write-Host 'Updated NVIDIA profile status:'; & `"$fixExe`" nv-profile; Write-Host ''; Start-Sleep -Milliseconds 900"
    try {
        $proc = Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$psCmd`"" -PassThru
        if ($proc) { $proc.WaitForExit() }
        return $true
    } catch {
        return $false
    }
}

function Start-SelectedGame([string]$SelectedPreset, [string]$SelectedPipelineMode, [string]$SelectedGameDir, [bool]$PerfOverlay, [bool]$SetHighPerfGpu, [string]$SelectedChannel = "release") {
    Save-GameDir $SelectedGameDir
    Save-Prefs $SelectedPreset $SelectedPipelineMode $PerfOverlay $SetHighPerfGpu
    if ($NoLaunch) {
        Write-Host "NO-LAUNCH DRY RUN: Channel=$SelectedChannel | Preset=$SelectedPreset | PipelineMode=$SelectedPipelineMode | GameDir=$SelectedGameDir | PerfOverlay=$PerfOverlay | HighPerfGpu=$SetHighPerfGpu"
        return
    }
    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", "`"$runGameScript`"",
        "-Channel", $SelectedChannel,
        "-Preset", $SelectedPreset,
        "-PipelineMode", $SelectedPipelineMode,
        "-GameDir", "`"$SelectedGameDir`"",
        "-PerfOverlay", $(if ($PerfOverlay) { "1" } else { "0" })
    )
    if ($SetHighPerfGpu) {
        $argList += "-SetHighPerfGpu"
    }
    Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -WorkingDirectory $rootDir
}

# --- Direct CLI preset launch ---
if (-not [string]::IsNullOrWhiteSpace($Preset)) {
    $gpu = Get-GpuSummary
    $dlls = Test-RuntimeDlls $gpu.IsNvidia
    if (-not $dlls.AllRequiredOk) {
        Write-Host "======================================================================" -ForegroundColor Yellow
        Write-Host "  Required Runtime DLLs are missing from bin\:" -ForegroundColor Yellow
        foreach ($m in $dlls.MissingRequired) {
            Write-Host ("    - {0} ({1})" -f $m.Name, $m.Files) -ForegroundColor Yellow
        }
        Write-Host "======================================================================" -ForegroundColor Yellow
        if (-not $NoLaunch) {
            $ans = (Read-Host "Download missing DLLs from official public sources now? [Y/n]").Trim().ToUpperInvariant()
            if ([string]::IsNullOrWhiteSpace($ans) -or $ans -eq "Y") {
                $ids = @($dlls.MissingRequired | ForEach-Object { $_.Id })
                & $getDllsScript -Packs $ids -NoPause
                $dlls = Test-RuntimeDlls $gpu.IsNvidia
                if (-not $dlls.AllRequiredOk) {
                    Write-Host "[ERROR] Required DLLs are still missing." -ForegroundColor Red
                    exit 3
                }
            } else {
                Write-Host "Place the required DLLs into bin\ and re-run." -ForegroundColor Yellow
                exit 3
            }
        }
    }
    $dir = Get-SavedGameDir
    $chk = Test-GameFolder $dir
    if (-not $chk.Valid) {
        Write-Host "======================================================================" -ForegroundColor Yellow
        Write-Host "  Game files folder is not configured yet!" -ForegroundColor Yellow
        Write-Host "  point to your v1.0.2.1 game files containing game_scarlett_master.exe." -ForegroundColor Yellow
        Write-Host "======================================================================" -ForegroundColor Yellow
        while (-not $chk.Valid) {
            $entered = Read-Host "Enter path to your v1.0.2.1 game files folder"
            $chk = Test-GameFolder $entered
            if (-not $chk.Valid) { Write-Host ("  [!] " + $chk.Message) -ForegroundColor Red }
        }
    }
    $prefs = Load-Prefs
    $activePipe = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
    Save-GameDir $chk.Path
    Save-Prefs $Preset $activePipe $prefs.perfOverlay $prefs.setHighPerfGpu
    if ($NoLaunch) {
        Write-Host "DRY-RUN OK: Preset=$Preset | PipelineMode=$activePipe | GameDir=$($chk.Path) | AllRequiredDllsOk=$($dlls.AllRequiredOk)"
        exit 0
    }
    & $runGameScript -Preset $Preset -PipelineMode $activePipe -GameDir $chk.Path -PerfOverlay $(if ($prefs.perfOverlay) { 1 } else { 0 }) -SetHighPerfGpu:$prefs.setHighPerfGpu
    exit $LASTEXITCODE
}

# --- Text-mode fallback menu (-Text) ---
if ($Text) {
    $prefs = Load-Prefs
    $textPipe = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
    $currentDir = Get-SavedGameDir
    while ($true) {
        Clear-Host
        $chk = Test-GameFolder $currentDir
        $gpu = Get-GpuSummary
        $sys = Get-SystemAudit $gpu $currentDir
        $dlls = Test-RuntimeDlls $gpu.IsNvidia
        $pipeDesc = if ($textPipe -eq "fast") { "Fast Mode (boots faster, stutters while shaders compile)" } else { "Pre-compile at boot (Recommended)" }
        Write-Host "======================================================================" -ForegroundColor Cyan
        Write-Host "  ButterCreme FullNative Launcher ($buildCommit)" -ForegroundColor Cyan
        Write-Host "======================================================================" -ForegroundColor Cyan
        Write-Host ("  GPU           : " + $gpu.Name + $(if ($gpu.VramGb -gt 0) { " ($($gpu.VramGb) GB VRAM)" } else { "" }))
        Write-Host ("  System Check  : " + $sys.ReqSummary) -ForegroundColor $(if ($sys.AllReqsOk) { "Green" } else { "Red" })
        Write-Host ("  Perf Boosts   : " + $sys.PerfSummary) -ForegroundColor $(if ($sys.PerfTips.Count -eq 0) { "Green" } else { "Yellow" })
        Write-Host ("  NVIDIA Heap   : " + $gpu.HeapLabel) -ForegroundColor $(if ($gpu.HeapOk) { "Green" } else { "Yellow" })
        Write-Host ("  Game Folder   : " + $(if ($chk.Valid) { $chk.Path } else { "[NOT SET - REQUIRED]" })) -ForegroundColor $(if ($chk.Valid) { "Green" } else { "Red" })
        Write-Host ("  Runtime DLLs  : " + $(if ($dlls.AllRequiredOk) { "READY" } else { "MISSING: " + (($dlls.MissingRequired | ForEach-Object { $_.Name }) -join ", ") })) -ForegroundColor $(if ($dlls.AllRequiredOk) { "Green" } else { "Yellow" })
        Write-Host ("  Pipelines     : " + $pipeDesc) -ForegroundColor $(if ($textPipe -eq "fast") { "Yellow" } else { "Green" })
        Write-Host ""
        Write-Host "  Select a preset to launch:" -ForegroundColor White
        Write-Host "    [1] Max FPS                   (Series S | 720p 0.333x | 144 FPS cap)"
        Write-Host "    [2] Standard Series X         (Series X | Standard console defaults)"
        Write-Host "    [3] Max Settings (1440p->4K)  (Series X | 1440p upscaled to 4K | Full RT & Ultra)"
        Write-Host ""
        Write-Host "    [S] View Full System Requirements & Performance Boosts Report"
        Write-Host "    [P] Toggle Pipelines (Pre-compile at boot [Recommended] / Fast Mode)"
        Write-Host "    [G] Point to / Change Game Files Folder"
        Write-Host "    [D] Download Missing Runtime DLLs from Official Public Sources"
        Write-Host "    [R] Check Runtime DLLs Again"
        if ($gpu.IsNvidia) {
            Write-Host "    [N] Fix NVIDIA Shader Heap ($($gpu.RecHeapMb) MiB - requires Admin UAC)"
        }
        Write-Host "    [Q] Quit"
        Write-Host ""
        $pick = (Read-Host "Choose an option").Trim().ToUpperInvariant()
        if ($pick -eq "Q") { exit 0 }
        if ($pick -eq "R") { continue }
        if ($pick -eq "S") {
            Clear-Host
            Write-Host "=== REQUIREMENTS ===" -ForegroundColor Cyan
            foreach ($r in $sys.ReqItems) {
                $c = if ($r.Status -eq "PASS") { "Green" } elseif ($r.Status -eq "WARN") { "Yellow" } else { "Red" }
                Write-Host ("  [{0,-4}] {1,-32} : {2}" -f $r.Status, $r.Name, $r.Value) -ForegroundColor $c
                Write-Host ("         " + $r.Note) -ForegroundColor Gray
            }
            Write-Host ""
            Write-Host "=== PERFORMANCE BOOSTS (NICE TO HAVES) ===" -ForegroundColor Cyan
            foreach ($p in $sys.PerfItems) {
                $c = if ($p.Status -eq "OK") { "Green" } elseif ($p.Status -eq "TIP") { "Yellow" } else { "Gray" }
                Write-Host ("  [{0,-4}] {1,-32} : {2}" -f $p.Status, $p.Name, $p.Value) -ForegroundColor $c
                Write-Host ("         " + $p.Note) -ForegroundColor Gray
            }
            Write-Host ""
            Read-Host "Press Enter to return"
            continue
        }
        if ($pick -eq "P") {
            $textPipe = if ($textPipe -eq "fast") { "precompile" } else { "fast" }
            Save-Prefs $prefs.preset $textPipe $prefs.perfOverlay $prefs.setHighPerfGpu
            continue
        }
        if ($pick -eq "D") {
            $ids = if ($dlls.MissingRequired.Count -gt 0) { @($dlls.MissingRequired | ForEach-Object { $_.Id }) } else { @("all") }
            & $getDllsScript -Packs $ids
            continue
        }
        if ($pick -eq "G") {
            $entered = Read-Host "Enter full path to folder containing game_scarlett_master.exe"
            $testEntered = Test-GameFolder $entered
            if ($testEntered.Valid) {
                $currentDir = $testEntered.Path
                Save-GameDir $currentDir
            } else {
                Write-Host ("  [!] " + $testEntered.Message) -ForegroundColor Red
                Read-Host "Press Enter to continue"
            }
            continue
        }
        if ($pick -eq "N" -and $gpu.IsNvidia) {
            [void](Invoke-NvidiaHeapFix $gpu.RecHeapMb)
            continue
        }
        $chosenPreset = switch ($pick) {
            "1" { "maxfps" }
            "2" { "seriesx" }
            "3" { "maxsettings" }
            default { "" }
        }
        if ($chosenPreset) {
            if (-not $chk.Valid) {
                Write-Host "  [!] Please press [G] and point to your game files folder first!" -ForegroundColor Red
                Read-Host "Press Enter to continue"
                continue
            }
            if (-not $dlls.AllRequiredOk) {
                Write-Host "  [!] Required DLLs are missing. Press [D] to download them or copy them into bin\ and press [R]." -ForegroundColor Yellow
                Read-Host "Press Enter to continue"
                continue
            }
            Save-Prefs $chosenPreset $textPipe $prefs.perfOverlay $prefs.setHighPerfGpu
            & $runGameScript -Preset $chosenPreset -PipelineMode $textPipe -GameDir $chk.Path -PerfOverlay $(if ($prefs.perfOverlay) { 1 } else { 0 }) -SetHighPerfGpu:$prefs.setHighPerfGpu
            exit $LASTEXITCODE
        }
    }
}

# ==============================================================================
# Native Windows Dark-Theme GUI Launcher
# ==============================================================================
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Ensure-NativeProbe
try {
    if ("BcNativeProbe" -as [type]) { [void][BcNativeProbe]::SetProcessDPIAware() }
} catch {}

[System.Windows.Forms.Application]::EnableVisualStyles()

$prefs = Load-Prefs
$initialDir = Get-SavedGameDir
$script:gpuInfo = Get-GpuSummary
$script:sysAudit = Get-SystemAudit $script:gpuInfo $initialDir

# Colors
$colBg        = [System.Drawing.Color]::FromArgb(18, 20, 26)
$colCard      = [System.Drawing.Color]::FromArgb(28, 31, 41)
$colCardSel   = [System.Drawing.Color]::FromArgb(34, 45, 66)
$colBorder    = [System.Drawing.Color]::FromArgb(56, 62, 78)
$colAccent    = [System.Drawing.Color]::FromArgb(72, 152, 255)
$colBtnSec    = [System.Drawing.Color]::FromArgb(40, 44, 56)
$colBtnBlue   = [System.Drawing.Color]::FromArgb(38, 64, 108)
$colLaunch    = [System.Drawing.Color]::FromArgb(36, 158, 92)
$colLaunchHov = [System.Drawing.Color]::FromArgb(44, 182, 108)
$colWarnCard  = [System.Drawing.Color]::FromArgb(44, 36, 22)
$colWarnBg    = [System.Drawing.Color]::FromArgb(62, 46, 20)
$colWarnFg    = [System.Drawing.Color]::FromArgb(255, 204, 92)
$colErrCard   = [System.Drawing.Color]::FromArgb(46, 24, 28)
$colErrFg     = [System.Drawing.Color]::FromArgb(255, 118, 118)
$colOkFg      = [System.Drawing.Color]::FromArgb(106, 224, 148)
$colText      = [System.Drawing.Color]::FromArgb(240, 243, 250)
$colMuted     = [System.Drawing.Color]::FromArgb(164, 174, 194)
$colInputBg   = [System.Drawing.Color]::FromArgb(20, 23, 30)

# Fonts
$fontHeader   = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
$fontSubHdr   = New-Object System.Drawing.Font("Segoe UI", 9)
$fontSecTitle = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
$fontCardTit  = New-Object System.Drawing.Font("Segoe UI", 10.5, [System.Drawing.FontStyle]::Bold)
$fontCardTag  = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Bold)
$fontBody     = New-Object System.Drawing.Font("Segoe UI", 9)
$fontSmall    = New-Object System.Drawing.Font("Segoe UI", 8.5)
$fontBtn      = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
$fontLaunch   = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)

$script:prefs = $prefs

$form = New-Object System.Windows.Forms.Form
$form.Text = "ButterCreme FullNative Launcher"
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
$form.ClientSize = New-Object System.Drawing.Size(780, 874)
$form.MinimumSize = New-Object System.Drawing.Size(780, 874)
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
$form.MaximizeBox = $false
$form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
$form.BackColor = $colBg
$form.ForeColor = $colText

# Header
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.UseMnemonic = $false
$lblTitle.Text = "ButterCreme FullNative"
$lblTitle.Font = $fontHeader
$lblTitle.ForeColor = $colText
$lblTitle.Location = New-Object System.Drawing.Point(24, 8)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$gpuText = $script:gpuInfo.Name
if ($script:gpuInfo.VramGb -gt 0) { $gpuText += (" (" + $script:gpuInfo.VramGb + " GB VRAM)") }
$lblSub = New-Object System.Windows.Forms.Label
$lblSub.UseMnemonic = $false
$lblSub.Text = "Launcher v$($script:launcherCfg.launcherVersion)  |  Repo: $($script:launcherCfg.gameRepo)  |  GPU: $gpuText"
$lblSub.Font = $fontSubHdr
$lblSub.ForeColor = $colMuted
$lblSub.Location = New-Object System.Drawing.Point(26, 36)
$lblSub.Size = New-Object System.Drawing.Size(586, 18)
$form.Controls.Add($lblSub)

$btnLauncherUpd = New-Object System.Windows.Forms.Button
$btnLauncherUpd.Text = "Launcher Update..."
$btnLauncherUpd.Font = $fontSmall
$btnLauncherUpd.Location = New-Object System.Drawing.Point(622, 14)
$btnLauncherUpd.Size = New-Object System.Drawing.Size(134, 30)
$btnLauncherUpd.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLauncherUpd.FlatAppearance.BorderColor = $colBorder
$btnLauncherUpd.BackColor = $colBtnSec
$btnLauncherUpd.ForeColor = $colText
$btnLauncherUpd.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnLauncherUpd)

# ==============================================================================
# SYSTEM READINESS AT A GLANCE (Requirements + ReBAR / Performance Boosts)
# ==============================================================================
$pnlSys = New-Object System.Windows.Forms.Panel
$pnlSys.Location = New-Object System.Drawing.Point(24, 58)
$pnlSys.Size = New-Object System.Drawing.Size(732, 54)
$pnlSys.BackColor = $colCard
$pnlSys.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlSys)

$lblSysReq = New-Object System.Windows.Forms.Label
$lblSysReq.UseMnemonic = $false
$lblSysReq.Location = New-Object System.Drawing.Point(14, 7)
$lblSysReq.Size = New-Object System.Drawing.Size(574, 18)
$lblSysReq.Font = $fontCardTag
$pnlSys.Controls.Add($lblSysReq)

$lblSysPerf = New-Object System.Windows.Forms.Label
$lblSysPerf.UseMnemonic = $false
$lblSysPerf.Location = New-Object System.Drawing.Point(14, 29)
$lblSysPerf.Size = New-Object System.Drawing.Size(574, 18)
$lblSysPerf.Font = $fontSmall
$pnlSys.Controls.Add($lblSysPerf)

$btnSysCheck = New-Object System.Windows.Forms.Button
$btnSysCheck.Text = "System Check..."
$btnSysCheck.Font = $fontBtn
$btnSysCheck.Location = New-Object System.Drawing.Point(598, 12)
$btnSysCheck.Size = New-Object System.Drawing.Size(120, 30)
$btnSysCheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSysCheck.FlatAppearance.BorderColor = $colBorder
$btnSysCheck.BackColor = $colBtnSec
$btnSysCheck.ForeColor = $colText
$btnSysCheck.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlSys.Controls.Add($btnSysCheck)

# ==============================================================================
# STEP 1: Game Build & Release Version (Normal / Diagnostic)
# ==============================================================================
$pnlBuild = New-Object System.Windows.Forms.Panel
$pnlBuild.Location = New-Object System.Drawing.Point(24, 118)
$pnlBuild.Size = New-Object System.Drawing.Size(732, 86)
$pnlBuild.BackColor = $colCard
$pnlBuild.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlBuild)

$lblBuildHeader = New-Object System.Windows.Forms.Label
$lblBuildHeader.UseMnemonic = $false
$lblBuildHeader.Text = "STEP 1: GAME BUILD & RELEASE VERSION (NORMAL / DIAGNOSTIC)"
$lblBuildHeader.Font = $fontSecTitle
$lblBuildHeader.ForeColor = $colAccent
$lblBuildHeader.Location = New-Object System.Drawing.Point(14, 6)
$lblBuildHeader.AutoSize = $true
$pnlBuild.Controls.Add($lblBuildHeader)

$lblBuildNormal = New-Object System.Windows.Forms.Label
$lblBuildNormal.UseMnemonic = $false
$lblBuildNormal.Location = New-Object System.Drawing.Point(14, 27)
$lblBuildNormal.Size = New-Object System.Drawing.Size(404, 20)
$lblBuildNormal.Font = $fontBtn
$pnlBuild.Controls.Add($lblBuildNormal)

$lblBuildDiag = New-Object System.Windows.Forms.Label
$lblBuildDiag.UseMnemonic = $false
$lblBuildDiag.Location = New-Object System.Drawing.Point(14, 49)
$lblBuildDiag.Size = New-Object System.Drawing.Size(404, 28)
$lblBuildDiag.Font = $fontSmall
$pnlBuild.Controls.Add($lblBuildDiag)

$btnVersions = New-Object System.Windows.Forms.Button
$btnVersions.UseMnemonic = $false
$btnVersions.Text = "Versions & Download..."
$btnVersions.Font = $fontBtn
$btnVersions.Location = New-Object System.Drawing.Point(426, 36)
$btnVersions.Size = New-Object System.Drawing.Size(166, 32)
$btnVersions.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnVersions.FlatAppearance.BorderColor = $colAccent
$btnVersions.BackColor = $colBtnBlue
$btnVersions.ForeColor = $colText
$btnVersions.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlBuild.Controls.Add($btnVersions)

$btnDiag = New-Object System.Windows.Forms.Button
$btnDiag.Text = "Diagnostics..."
$btnDiag.Font = $fontBtn
$btnDiag.Location = New-Object System.Drawing.Point(598, 36)
$btnDiag.Size = New-Object System.Drawing.Size(120, 32)
$btnDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnDiag.FlatAppearance.BorderColor = $colBorder
$btnDiag.BackColor = $colBtnSec
$btnDiag.ForeColor = $colText
$btnDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlBuild.Controls.Add($btnDiag)

# ==============================================================================
# STEP 2: Game Files Folder Panel (Required)
# ==============================================================================
$pnlGame = New-Object System.Windows.Forms.Panel
$pnlGame.Location = New-Object System.Drawing.Point(24, 210)
$pnlGame.Size = New-Object System.Drawing.Size(732, 100)
$pnlGame.BackColor = $colCard
$pnlGame.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlGame)

$lblGameHeader = New-Object System.Windows.Forms.Label
$lblGameHeader.UseMnemonic = $false
$lblGameHeader.Text = "STEP 2: POINT TO YOUR GAME FILES FOLDER (REQUIRED)"
$lblGameHeader.Font = $fontSecTitle
$lblGameHeader.ForeColor = $colAccent
$lblGameHeader.Location = New-Object System.Drawing.Point(14, 6)
$lblGameHeader.AutoSize = $true
$pnlGame.Controls.Add($lblGameHeader)

$lblGameHint = New-Object System.Windows.Forms.Label
$lblGameHint.UseMnemonic = $false
$lblGameHint.Text = "Select your unpacked the v1.0.2.1 game folder containing game_scarlett_master.exe & data\ttdb\graphics\ttdb_graphics.ttpf."
$lblGameHint.Font = $fontSmall
$lblGameHint.ForeColor = $colMuted
$lblGameHint.Location = New-Object System.Drawing.Point(14, 25)
$lblGameHint.Size = New-Object System.Drawing.Size(704, 18)
$pnlGame.Controls.Add($lblGameHint)

$txtGameDir = New-Object System.Windows.Forms.TextBox
$txtGameDir.Location = New-Object System.Drawing.Point(14, 47)
$txtGameDir.Size = New-Object System.Drawing.Size(576, 25)
$txtGameDir.Font = $fontBody
$txtGameDir.BackColor = $colInputBg
$txtGameDir.ForeColor = $colText
$txtGameDir.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$txtGameDir.Text = $initialDir
$pnlGame.Controls.Add($txtGameDir)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = "Browse Folder..."
$btnBrowse.Font = $fontBtn
$btnBrowse.Location = New-Object System.Drawing.Point(598, 45)
$btnBrowse.Size = New-Object System.Drawing.Size(120, 28)
$btnBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnBrowse.FlatAppearance.BorderColor = $colAccent
$btnBrowse.BackColor = $colBtnBlue
$btnBrowse.ForeColor = $colText
$btnBrowse.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlGame.Controls.Add($btnBrowse)

$lblGameStatus = New-Object System.Windows.Forms.Label
$lblGameStatus.UseMnemonic = $false
$lblGameStatus.Location = New-Object System.Drawing.Point(14, 77)
$lblGameStatus.Size = New-Object System.Drawing.Size(704, 18)
$lblGameStatus.Font = $fontSmall
$pnlGame.Controls.Add($lblGameStatus)

# ==============================================================================
# STEP 3: Runtime DLLs Card (Check Again + Official Public Download)
# ==============================================================================
$pnlDlls = New-Object System.Windows.Forms.Panel
$pnlDlls.Location = New-Object System.Drawing.Point(24, 316)
$pnlDlls.Size = New-Object System.Drawing.Size(732, 72)
$pnlDlls.BackColor = $colCard
$pnlDlls.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlDlls)

$lblDllHeader = New-Object System.Windows.Forms.Label
$lblDllHeader.UseMnemonic = $false
$lblDllHeader.Text = "STEP 3: RUNTIME DLLs (D3D12 AGILITY SDK, DXC OPTIMIZER, DLSS / FSR)"
$lblDllHeader.Font = $fontSecTitle
$lblDllHeader.ForeColor = $colAccent
$lblDllHeader.Location = New-Object System.Drawing.Point(14, 6)
$lblDllHeader.AutoSize = $true
$pnlDlls.Controls.Add($lblDllHeader)

$lblDllSummary = New-Object System.Windows.Forms.Label
$lblDllSummary.UseMnemonic = $false
$lblDllSummary.Location = New-Object System.Drawing.Point(14, 25)
$lblDllSummary.Size = New-Object System.Drawing.Size(466, 42)
$lblDllSummary.Font = $fontSmall
$pnlDlls.Controls.Add($lblDllSummary)

$btnCheckDlls = New-Object System.Windows.Forms.Button
$btnCheckDlls.Text = "Check Again"
$btnCheckDlls.Font = $fontBtn
$btnCheckDlls.Location = New-Object System.Drawing.Point(488, 32)
$btnCheckDlls.Size = New-Object System.Drawing.Size(96, 30)
$btnCheckDlls.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnCheckDlls.FlatAppearance.BorderColor = $colBorder
$btnCheckDlls.BackColor = $colBtnSec
$btnCheckDlls.ForeColor = $colText
$btnCheckDlls.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlDlls.Controls.Add($btnCheckDlls)

$btnGetDlls = New-Object System.Windows.Forms.Button
$btnGetDlls.Text = "Download DLLs..."
$btnGetDlls.Font = $fontBtn
$btnGetDlls.Location = New-Object System.Drawing.Point(592, 32)
$btnGetDlls.Size = New-Object System.Drawing.Size(126, 30)
$btnGetDlls.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnGetDlls.FlatAppearance.BorderColor = $colAccent
$btnGetDlls.BackColor = $colBtnBlue
$btnGetDlls.ForeColor = $colText
$btnGetDlls.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlDlls.Controls.Add($btnGetDlls)

# ==============================================================================
# STEP 4: Graphics Preset Cards
# ==============================================================================
$lblPresetHeader = New-Object System.Windows.Forms.Label
$lblPresetHeader.UseMnemonic = $false
$lblPresetHeader.Text = "STEP 4: SELECT GRAPHICS PRESET"
$lblPresetHeader.Font = $fontSecTitle
$lblPresetHeader.ForeColor = $colAccent
$lblPresetHeader.Location = New-Object System.Drawing.Point(24, 394)
$lblPresetHeader.AutoSize = $true
$form.Controls.Add($lblPresetHeader)

$presetDefs = @(
    [PSCustomObject]@{
        Id    = "maxfps"
        Title = "Max FPS"
        Tag   = "SERIES S  |  720p ULTRA-PERF (0.333x)  |  144 FPS CAP"
        Desc  = "Lighter Series S RT/GI/shadow budgets at 1280x720 with 0.333x DLSS/FSR upscaling and Reflex off. Built for maximum framerate."
    },
    [PSCustomObject]@{
        Id    = "seriesx"
        Title = "Standard Series X"
        Tag   = "SERIES X  |  STANDARD CONSOLE PROFILE  |  AUTO DLSS / FSR"
        Desc  = "Standard Xbox Series X visual profile & default resolution with automatic DLSS/FSR upscaling. Recommended baseline."
    },
    [PSCustomObject]@{
        Id    = "maxsettings"
        Title = "Max Settings (1440p Upscaled to 4K)"
        Tag   = "SERIES X  |  2560x1440 -> 3840x2160 4K (0.667x QUALITY)  |  FULL RT & ULTRA"
        Desc  = "Renders internally at 2560x1440 and upscales to 4K (3840x2160) via DLSS/FSR Quality with Full Ray Tracing & Ultra Everything."
    }
)

$script:selectedPreset = $prefs.preset
$script:selectedPipelineMode = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
$script:cardMap = @{}

$cardY = 414
foreach ($pDef in $presetDefs) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point(24, $cardY)
    $card.Size = New-Object System.Drawing.Size(732, 69)
    $card.BackColor = $colCard
    $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $card.Cursor = [System.Windows.Forms.Cursors]::Hand
    $card.Tag = $pDef.Id

    $rb = New-Object System.Windows.Forms.RadioButton
    $rb.Location = New-Object System.Drawing.Point(14, 9)
    $rb.Size = New-Object System.Drawing.Size(22, 22)
    $rb.Text = ""
    $rb.TabStop = $true
    $rb.Tag = $pDef.Id
    $card.Controls.Add($rb)

    $tLbl = New-Object System.Windows.Forms.Label
    $tLbl.UseMnemonic = $false
    $tLbl.Text = $pDef.Title
    $tLbl.Font = $fontCardTit
    $tLbl.ForeColor = $colText
    $tLbl.Location = New-Object System.Drawing.Point(40, 4)
    $tLbl.AutoSize = $true
    $tLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tLbl.Tag = $pDef.Id
    $card.Controls.Add($tLbl)

    $tagLbl = New-Object System.Windows.Forms.Label
    $tagLbl.UseMnemonic = $false
    $tagLbl.Text = $pDef.Tag
    $tagLbl.Font = $fontCardTag
    $tagLbl.ForeColor = $colAccent
    $tagLbl.Location = New-Object System.Drawing.Point(40, 24)
    $tagLbl.Size = New-Object System.Drawing.Size(676, 15)
    $tagLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tagLbl.Tag = $pDef.Id
    $card.Controls.Add($tagLbl)

    $dLbl = New-Object System.Windows.Forms.Label
    $dLbl.UseMnemonic = $false
    $dLbl.Text = $pDef.Desc
    $dLbl.Font = $fontSmall
    $dLbl.ForeColor = $colMuted
    $dLbl.Location = New-Object System.Drawing.Point(40, 40)
    $dLbl.Size = New-Object System.Drawing.Size(676, 26)
    $dLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dLbl.Tag = $pDef.Id
    $card.Controls.Add($dLbl)

    $form.Controls.Add($card)
    $script:cardMap[$pDef.Id] = [PSCustomObject]@{ Panel = $card; Radio = $rb; Title = $tLbl; Tag = $tagLbl }
    $cardY += 74
}

# ==============================================================================
# STEP 5: Shader Pipeline Compilation Mode (Pre-compile at boot vs Fast Mode)
# ==============================================================================
$pnlPipe = New-Object System.Windows.Forms.Panel
$pnlPipe.Location = New-Object System.Drawing.Point(24, 638)
$pnlPipe.Size = New-Object System.Drawing.Size(732, 90)
$pnlPipe.BackColor = $colCard
$pnlPipe.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlPipe)

$lblPipeHeader = New-Object System.Windows.Forms.Label
$lblPipeHeader.UseMnemonic = $false
$lblPipeHeader.Text = "STEP 5: SHADER PIPELINE COMPILATION"
$lblPipeHeader.Font = $fontSecTitle
$lblPipeHeader.ForeColor = $colAccent
$lblPipeHeader.Location = New-Object System.Drawing.Point(14, 6)
$lblPipeHeader.AutoSize = $true
$pnlPipe.Controls.Add($lblPipeHeader)

$pipeDefs = @(
    [PSCustomObject]@{
        Id    = "precompile"
        X     = 14
        Title = "Pre-compile at boot (Recommended)"
        Desc  = "Compiles shaders up front before play for smooth, stutter-free gameplay."
    },
    [PSCustomObject]@{
        Id    = "fast"
        X     = 370
        Title = "Fast Mode"
        Desc  = "Boots much faster, but will stutter as shaders are compiled in-game."
    }
)
$script:pipeMap = @{}
foreach ($pm in $pipeDefs) {
    $sub = New-Object System.Windows.Forms.Panel
    $sub.Location = New-Object System.Drawing.Point($pm.X, 26)
    $sub.Size = New-Object System.Drawing.Size(348, 56)
    $sub.BackColor = $colInputBg
    $sub.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $sub.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sub.Tag = $pm.Id

    $prb = New-Object System.Windows.Forms.RadioButton
    $prb.Location = New-Object System.Drawing.Point(10, 7)
    $prb.Size = New-Object System.Drawing.Size(18, 18)
    $prb.Text = ""
    $prb.TabStop = $true
    $prb.Tag = $pm.Id
    $sub.Controls.Add($prb)

    $pt = New-Object System.Windows.Forms.Label
    $pt.UseMnemonic = $false
    $pt.Text = $pm.Title
    $pt.Font = $fontBtn
    $pt.ForeColor = $colText
    $pt.Location = New-Object System.Drawing.Point(32, 5)
    $pt.Size = New-Object System.Drawing.Size(308, 18)
    $pt.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pt.Tag = $pm.Id
    $sub.Controls.Add($pt)

    $pd = New-Object System.Windows.Forms.Label
    $pd.UseMnemonic = $false
    $pd.Text = $pm.Desc
    $pd.Font = $fontSmall
    $pd.ForeColor = $colMuted
    $pd.Location = New-Object System.Drawing.Point(32, 23)
    $pd.Size = New-Object System.Drawing.Size(308, 30)
    $pd.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pd.Tag = $pm.Id
    $sub.Controls.Add($pd)

    $pnlPipe.Controls.Add($sub)
    $script:pipeMap[$pm.Id] = [PSCustomObject]@{ Panel = $sub; Radio = $prb; Title = $pt; Desc = $pd }
}

# ==============================================================================
# Fresh-PC Options Row
# ==============================================================================
$pnlOpts = New-Object System.Windows.Forms.Panel
$pnlOpts.Location = New-Object System.Drawing.Point(24, 734)
$pnlOpts.Size = New-Object System.Drawing.Size(732, 60)
$pnlOpts.BackColor = $colCard
$pnlOpts.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlOpts)

$chkOverlay = New-Object System.Windows.Forms.CheckBox
$chkOverlay.UseMnemonic = $false
$chkOverlay.Text = "Show Performance Overlay (F9)"
$chkOverlay.Font = $fontBody
$chkOverlay.ForeColor = $colText
$chkOverlay.Location = New-Object System.Drawing.Point(14, 7)
$chkOverlay.AutoSize = $true
$chkOverlay.Checked = $prefs.perfOverlay
$pnlOpts.Controls.Add($chkOverlay)

$chkHighPerf = New-Object System.Windows.Forms.CheckBox
$chkHighPerf.UseMnemonic = $false
$chkHighPerf.Text = "Auto-force High-Performance GPU (recommended for laptops)"
$chkHighPerf.Font = $fontBody
$chkHighPerf.ForeColor = $colText
$chkHighPerf.Location = New-Object System.Drawing.Point(270, 7)
$chkHighPerf.AutoSize = $true
$chkHighPerf.Checked = $prefs.setHighPerfGpu
$pnlOpts.Controls.Add($chkHighPerf)

$lblNvStatus = New-Object System.Windows.Forms.Label
$lblNvStatus.UseMnemonic = $false
$lblNvStatus.Location = New-Object System.Drawing.Point(14, 34)
$lblNvStatus.Size = New-Object System.Drawing.Size(356, 20)
$lblNvStatus.Font = $fontSmall
$pnlOpts.Controls.Add($lblNvStatus)

$btnNvFix = New-Object System.Windows.Forms.Button
$btnNvFix.Text = "Fix NVIDIA Shader Heap"
$btnNvFix.Font = $fontSmall
$btnNvFix.Location = New-Object System.Drawing.Point(378, 30)
$btnNvFix.Size = New-Object System.Drawing.Size(168, 24)
$btnNvFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnNvFix.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnNvFix)

$btnDesktop = New-Object System.Windows.Forms.Button
$btnDesktop.Text = "Desktop Shortcut"
$btnDesktop.Font = $fontSmall
$btnDesktop.Location = New-Object System.Drawing.Point(554, 30)
$btnDesktop.Size = New-Object System.Drawing.Size(164, 24)
$btnDesktop.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnDesktop.FlatAppearance.BorderColor = $colBorder
$btnDesktop.BackColor = $colBtnSec
$btnDesktop.ForeColor = $colText
$btnDesktop.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnDesktop)

# ==============================================================================
# Bottom Action Bar
# ==============================================================================
$lblKeys = New-Object System.Windows.Forms.Label
$lblKeys.UseMnemonic = $false
$lblKeys.Text = "In-Game Keys:  F9 = Perf Overlay   |   F10 = Settings Menu   |   F7 = First Person`r`nPre-compile: Wait for the top shader bar to hit 100% before pressing inputs."
$lblKeys.Font = $fontSmall
$lblKeys.ForeColor = $colMuted
$lblKeys.Location = New-Object System.Drawing.Point(24, 804)
$lblKeys.Size = New-Object System.Drawing.Size(506, 44)
$form.Controls.Add($lblKeys)

$btnLaunch = New-Object System.Windows.Forms.Button
$btnLaunch.Text = "LAUNCH GAME"
$btnLaunch.Font = $fontLaunch
$btnLaunch.Location = New-Object System.Drawing.Point(540, 802)
$btnLaunch.Size = New-Object System.Drawing.Size(216, 48)
$btnLaunch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLaunch.FlatAppearance.BorderSize = 0
$btnLaunch.BackColor = $colLaunch
$btnLaunch.ForeColor = [System.Drawing.Color]::White
$btnLaunch.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnLaunch)

# ==============================================================================
# UI State Helpers & Missing DLL Modal Dialog
# ==============================================================================
function Update-PresetCards([string]$ChosenId) {
    $script:selectedPreset = $ChosenId
    foreach ($k in $script:cardMap.Keys) {
        $entry = $script:cardMap[$k]
        $isSel = ($k -eq $ChosenId)
        $entry.Radio.Checked = $isSel
        $entry.Panel.BackColor = if ($isSel) { $colCardSel } else { $colCard }
        $entry.Title.ForeColor = if ($isSel) { [System.Drawing.Color]::White } else { $colText }
    }
}

function Update-PipelineCards([string]$ChosenMode) {
    $script:selectedPipelineMode = $ChosenMode
    foreach ($k in $script:pipeMap.Keys) {
        $entry = $script:pipeMap[$k]
        $isSel = ($k -eq $ChosenMode)
        $entry.Radio.Checked = $isSel
        if ($isSel -and $k -eq "fast") {
            $entry.Panel.BackColor = $colWarnCard
            $entry.Title.ForeColor = $colWarnFg
            $entry.Desc.ForeColor = $colWarnFg
        } elseif ($isSel) {
            $entry.Panel.BackColor = $colCardSel
            $entry.Title.ForeColor = [System.Drawing.Color]::White
            $entry.Desc.ForeColor = $colText
        } else {
            $entry.Panel.BackColor = $colInputBg
            $entry.Title.ForeColor = $colText
            $entry.Desc.ForeColor = $colMuted
        }
    }
    if ($ChosenMode -eq "fast") {
        $lblKeys.Text = "In-Game Keys:  F9 = Perf Overlay   |   F10 = Settings Menu   |   F7 = First Person`r`nFast Mode: Boots much faster, but expect stutters while shaders compile during play."
    } else {
        $lblKeys.Text = "In-Game Keys:  F9 = Perf Overlay   |   F10 = Settings Menu   |   F7 = First Person`r`nPre-compile: Wait for the top shader bar to hit 100% before pressing inputs."
    }
}

function Update-SystemBar([switch]$Reprobe) {
    if ($Reprobe -or $null -eq $script:sysAudit) {
        $script:sysAudit = Get-SystemAudit $script:gpuInfo $txtGameDir.Text
    }
    $lblSysReq.Text = $script:sysAudit.ReqSummary
    $lblSysPerf.Text = $script:sysAudit.PerfSummary

    if (-not $script:sysAudit.AllReqsOk) {
        $pnlSys.BackColor = $colErrCard
        $lblSysReq.ForeColor = $colErrFg
        $lblSysPerf.ForeColor = $colWarnFg
        $btnSysCheck.BackColor = $colWarnBg
        $btnSysCheck.ForeColor = $colErrFg
        $btnSysCheck.FlatAppearance.BorderColor = $colErrFg
    } elseif ($script:sysAudit.PerfTips.Count -gt 0) {
        $pnlSys.BackColor = $colCard
        $lblSysReq.ForeColor = $colOkFg
        $lblSysPerf.ForeColor = $colWarnFg
        $btnSysCheck.BackColor = $colWarnBg
        $btnSysCheck.ForeColor = $colWarnFg
        $btnSysCheck.FlatAppearance.BorderColor = $colWarnFg
    } else {
        $pnlSys.BackColor = $colCard
        $lblSysReq.ForeColor = $colOkFg
        $lblSysPerf.ForeColor = $colOkFg
        $btnSysCheck.BackColor = $colBtnSec
        $btnSysCheck.ForeColor = $colText
        $btnSysCheck.FlatAppearance.BorderColor = $colBorder
    }
}

function Show-SystemCheckDialog {
    $script:gpuInfo = Get-GpuSummary
    $script:sysAudit = Get-SystemAudit $script:gpuInfo $txtGameDir.Text
    Update-SystemBar

    $sdlg = New-Object System.Windows.Forms.Form
    $sdlg.Text = "System Requirements & Performance Check"
    $sdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $sdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $sdlg.ClientSize = New-Object System.Drawing.Size(700, 620)
    $sdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $sdlg.MaximizeBox = $false
    $sdlg.MinimizeBox = $false
    $sdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $sdlg.BackColor = $colBg
    $sdlg.ForeColor = $colText

    $sTitle = New-Object System.Windows.Forms.Label
    $sTitle.UseMnemonic = $false
    $sTitle.Text = "ButterCreme FullNative - System Readiness & Performance Boosts"
    $sTitle.Font = $fontCardTit
    $sTitle.ForeColor = $colText
    $sTitle.Location = New-Object System.Drawing.Point(20, 14)
    $sTitle.AutoSize = $true
    $sdlg.Controls.Add($sTitle)

    $sSub = New-Object System.Windows.Forms.Label
    $sSub.UseMnemonic = $false
    $sSub.Text = "Checks required hardware (x86-64-v3 AVX2/SSE4.2, 64-bit OS, GPU, RAM) and optional performance boosts (Resizable BAR, HAGS, XMP/EXPO, NVMe, IoRing v3, AVX-512)."
    $sSub.Font = $fontSmall
    $sSub.ForeColor = $colMuted
    $sSub.Location = New-Object System.Drawing.Point(20, 38)
    $sSub.Size = New-Object System.Drawing.Size(660, 32)
    $sdlg.Controls.Add($sSub)

    $scroll = New-Object System.Windows.Forms.Panel
    $scroll.Location = New-Object System.Drawing.Point(20, 74)
    $scroll.Size = New-Object System.Drawing.Size(660, 486)
    $scroll.AutoScroll = $true
    $scroll.BackColor = $colBg
    $sdlg.Controls.Add($scroll)

    $populateAudit = {
        $scroll.Controls.Clear()
        $y = 2

        $h1 = New-Object System.Windows.Forms.Label
        $h1.UseMnemonic = $false
        $h1.Text = "REQUIRED HARDWARE & OS"
        $h1.Font = $fontSecTitle
        $h1.ForeColor = $colAccent
        $h1.Location = New-Object System.Drawing.Point(2, $y)
        $h1.AutoSize = $true
        $scroll.Controls.Add($h1)
        $y += 22

        foreach ($item in $script:sysAudit.ReqItems) {
            $rp = New-Object System.Windows.Forms.Panel
            $rp.Location = New-Object System.Drawing.Point(2, $y)
            $rp.Size = New-Object System.Drawing.Size(634, 48)
            $rp.BackColor = if ($item.Status -eq "FAIL") { $colErrCard } elseif ($item.Status -eq "WARN") { $colWarnCard } else { $colCard }
            $rp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

            $badge = New-Object System.Windows.Forms.Label
            $badge.UseMnemonic = $false
            $badge.Text = "[" + $item.Status + "]"
            $badge.Font = $fontCardTag
            $badge.ForeColor = if ($item.Status -in @("PASS", "OK")) { $colOkFg } elseif ($item.Status -eq "WARN") { $colWarnFg } elseif ($item.Status -eq "INFO") { $colMuted } else { $colErrFg }
            $badge.Location = New-Object System.Drawing.Point(10, 7)
            $badge.Size = New-Object System.Drawing.Size(58, 18)
            $rp.Controls.Add($badge)

            $nm = New-Object System.Windows.Forms.Label
            $nm.UseMnemonic = $false
            $nm.Text = $item.Name + "  -  " + $item.Value
            $nm.Font = $fontBtn
            $nm.ForeColor = $colText
            $nm.Location = New-Object System.Drawing.Point(70, 6)
            $nm.Size = New-Object System.Drawing.Size(554, 18)
            $rp.Controls.Add($nm)

            $nt = New-Object System.Windows.Forms.Label
            $nt.UseMnemonic = $false
            $nt.Text = $item.Note
            $nt.Font = $fontSmall
            $nt.ForeColor = $colMuted
            $nt.Location = New-Object System.Drawing.Point(70, 25)
            $nt.Size = New-Object System.Drawing.Size(554, 18)
            $rp.Controls.Add($nt)

            $scroll.Controls.Add($rp)
            $y += 53
        }

        $y += 8
        $h2 = New-Object System.Windows.Forms.Label
        $h2.UseMnemonic = $false
        $h2.Text = "PERFORMANCE BOOSTS (NICE TO HAVES - NOT REQUIRED)"
        $h2.Font = $fontSecTitle
        $h2.ForeColor = $colAccent
        $h2.Location = New-Object System.Drawing.Point(2, $y)
        $h2.AutoSize = $true
        $scroll.Controls.Add($h2)
        $y += 22

        foreach ($item in $script:sysAudit.PerfItems) {
            $pp = New-Object System.Windows.Forms.Panel
            $pp.Location = New-Object System.Drawing.Point(2, $y)
            $pp.Size = New-Object System.Drawing.Size(634, 52)
            $pp.BackColor = if ($item.Status -eq "TIP") { $colWarnCard } else { $colCard }
            $pp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

            $badge = New-Object System.Windows.Forms.Label
            $badge.UseMnemonic = $false
            $badge.Text = "[" + $item.Status + "]"
            $badge.Font = $fontCardTag
            $badge.ForeColor = if ($item.Status -eq "OK") { $colOkFg } elseif ($item.Status -eq "TIP") { $colWarnFg } else { $colMuted }
            $badge.Location = New-Object System.Drawing.Point(10, 7)
            $badge.Size = New-Object System.Drawing.Size(58, 18)
            $pp.Controls.Add($badge)

            $nm = New-Object System.Windows.Forms.Label
            $nm.UseMnemonic = $false
            $nm.Text = $item.Name + "  -  " + $item.Value
            $nm.Font = $fontBtn
            $nm.ForeColor = $colText
            $nm.Location = New-Object System.Drawing.Point(70, 6)
            $nm.Size = New-Object System.Drawing.Size(554, 18)
            $pp.Controls.Add($nm)

            $nt = New-Object System.Windows.Forms.Label
            $nt.UseMnemonic = $false
            $nt.Text = $item.Note
            $nt.Font = $fontSmall
            $nt.ForeColor = if ($item.Status -eq "TIP") { $colWarnFg } else { $colMuted }
            $nt.Location = New-Object System.Drawing.Point(70, 25)
            $nt.Size = New-Object System.Drawing.Size(554, 24)
            $pp.Controls.Add($nt)

            $scroll.Controls.Add($pp)
            $y += 57
        }
    }

    $btnSysRefresh = New-Object System.Windows.Forms.Button
    $btnSysRefresh.Text = "Check Again"
    $btnSysRefresh.Font = $fontBtn
    $btnSysRefresh.Location = New-Object System.Drawing.Point(20, 572)
    $btnSysRefresh.Size = New-Object System.Drawing.Size(116, 34)
    $btnSysRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSysRefresh.FlatAppearance.BorderColor = $colBorder
    $btnSysRefresh.BackColor = $colBtnSec
    $btnSysRefresh.ForeColor = $colText
    $btnSysRefresh.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnSysRefresh)

    $btnSysCopy = New-Object System.Windows.Forms.Button
    $btnSysCopy.Text = "Copy Report"
    $btnSysCopy.Font = $fontBtn
    $btnSysCopy.Location = New-Object System.Drawing.Point(146, 572)
    $btnSysCopy.Size = New-Object System.Drawing.Size(116, 34)
    $btnSysCopy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSysCopy.FlatAppearance.BorderColor = $colAccent
    $btnSysCopy.BackColor = $colBtnBlue
    $btnSysCopy.ForeColor = $colText
    $btnSysCopy.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnSysCopy)

    $btnSysClose = New-Object System.Windows.Forms.Button
    $btnSysClose.Text = "Close"
    $btnSysClose.Font = $fontBtn
    $btnSysClose.Location = New-Object System.Drawing.Point(574, 572)
    $btnSysClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnSysClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSysClose.FlatAppearance.BorderColor = $colBorder
    $btnSysClose.BackColor = $colBtnSec
    $btnSysClose.ForeColor = $colText
    $btnSysClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnSysClose)

    $btnSysRefresh.Add_Click({
        $script:gpuInfo = Get-GpuSummary
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
        & $populateAudit
    })

    $btnSysCopy.Add_Click({
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("ButterCreme FullNative ($buildCommit) - System Check")
        $lines.Add("=== Requirements ===")
        foreach ($r in $script:sysAudit.ReqItems) { $lines.Add("[$($r.Status)] $($r.Name): $($r.Value)") }
        $lines.Add("=== Performance Boosts ===")
        foreach ($p in $script:sysAudit.PerfItems) { $lines.Add("[$($p.Status)] $($p.Name): $($p.Value) - $($p.Note)") }
        try {
            [System.Windows.Forms.Clipboard]::SetText(($lines -join "`r`n"))
            [System.Windows.Forms.MessageBox]::Show($sdlg, "System report copied to clipboard.", "Copied", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        } catch {}
    })

    $btnSysClose.Add_Click({ $sdlg.Close() })

    & $populateAudit
    [void]$sdlg.ShowDialog($form)
    $sdlg.Dispose()
}

function Update-NvidiaBadge {
    $script:gpuInfo = Get-GpuSummary
    if ($script:gpuInfo.IsNvidia) {
        $btnNvFix.Visible = $true
        if ($script:gpuInfo.HeapOk) {
            $lblNvStatus.Text = "NVIDIA: " + $script:gpuInfo.HeapLabel
            $lblNvStatus.ForeColor = $colOkFg
            $btnNvFix.BackColor = $colBtnSec
            $btnNvFix.ForeColor = $colText
            $btnNvFix.FlatAppearance.BorderColor = $colBorder
        } else {
            $lblNvStatus.Text = "NVIDIA: " + $script:gpuInfo.HeapLabel
            $lblNvStatus.ForeColor = $colWarnFg
            $btnNvFix.BackColor = $colWarnBg
            $btnNvFix.ForeColor = $colWarnFg
            $btnNvFix.FlatAppearance.BorderColor = $colWarnFg
        }
    } else {
        $lblNvStatus.Text = "GPU Ready: " + $script:gpuInfo.HeapLabel
        $lblNvStatus.ForeColor = $colOkFg
        $btnNvFix.Visible = $false
    }
}

function Update-DllStatus {
    $script:dllState = Test-RuntimeDlls $script:gpuInfo.IsNvidia
    $tags = @()
    foreach ($p in $script:dllState.Packs) {
        $mark = if ($p.Present) { "[OK]" } elseif ($p.Required) { "[MISSING]" } else { "[OPT]" }
        $short = switch ($p.Id) { "d3d12" { "D3D12" } "dxc" { "DXC" } "dlss" { "DLSS" } "fsr" { "FSR" } }
        $tags += "$mark $short"
    }
    $badgeLine = ($tags -join "   ")

    if ($script:dllState.AllRequiredOk) {
        $pnlDlls.BackColor = $colCard
        $lblDllSummary.ForeColor = $colOkFg
        $lblDllSummary.Text = "$badgeLine`r`nAll required runtime DLLs are present and ready."
        $btnGetDlls.BackColor = $colBtnSec
        $btnGetDlls.ForeColor = $colText
        $btnGetDlls.FlatAppearance.BorderColor = $colBorder
    } else {
        $pnlDlls.BackColor = $colWarnCard
        $lblDllSummary.ForeColor = $colWarnFg
        $lblDllSummary.Text = "$badgeLine`r`nMissing DLLs! Place them in bin\ and click 'Check Again', or click 'Download DLLs...' to fetch from official public sources."
        $btnGetDlls.BackColor = $colWarnBg
        $btnGetDlls.ForeColor = $colWarnFg
        $btnGetDlls.FlatAppearance.BorderColor = $colWarnFg
    }
    return $script:dllState
}

function Update-GameFolderStatus([switch]$Persist) {
    $res = Test-GameFolder $txtGameDir.Text
    switch ($res.State) {
        "Ok" {
            $lblGameStatus.Text = "OK: " + $res.Message
            $lblGameStatus.ForeColor = $colOkFg
            $pnlGame.BackColor = $colCard
            if ($Persist) { Save-GameDir $res.Path }
        }
        "WarningTtdb" {
            $lblGameStatus.Text = $res.Message
            $lblGameStatus.ForeColor = $colWarnFg
            $pnlGame.BackColor = $colCard
            if ($Persist) { Save-GameDir $res.Path }
        }
        "Empty" {
            $lblGameStatus.Text = "ACTION REQUIRED: Click 'Browse Folder...' to point to your v1.0.2.1 game files."
            $lblGameStatus.ForeColor = $colWarnFg
            $pnlGame.BackColor = $colWarnCard
        }
        default {
            $lblGameStatus.Text = "NOT VALID: " + $res.Message
            $lblGameStatus.ForeColor = $colErrFg
            $pnlGame.BackColor = $colErrCard
        }
    }
    return $res
}

function Show-RuntimeDllsDialog([switch]$TriggeredByLaunch) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = if ($TriggeredByLaunch) { "Missing Required Runtime DLLs" } else { "Runtime DLLs Manager" }
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(650, 456)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg
    $dlg.ForeColor = $colText

    $dTitle = New-Object System.Windows.Forms.Label
    $dTitle.UseMnemonic = $false
    $dTitle.Text = if ($TriggeredByLaunch) { "Required Runtime DLLs Are Missing" } else { "Check or Download Official Runtime DLLs" }
    $dTitle.Font = $fontCardTit
    $dTitle.ForeColor = if ($TriggeredByLaunch) { $colWarnFg } else { $colText }
    $dTitle.Location = New-Object System.Drawing.Point(20, 14)
    $dTitle.AutoSize = $true
    $dlg.Controls.Add($dTitle)

    $dIntro = New-Object System.Windows.Forms.Label
    $dIntro.UseMnemonic = $false
    $dIntro.Text = "To keep this release slim (~43 MB), large third-party SDK DLLs are not pre-bundled. You can either copy the DLLs below into bin\ manually and click 'Check Again', or download them automatically from their official public sources (Microsoft, NVIDIA, AMD)."
    $dIntro.Font = $fontSmall
    $dIntro.ForeColor = $colMuted
    $dIntro.Location = New-Object System.Drawing.Point(20, 40)
    $dIntro.Size = New-Object System.Drawing.Size(610, 48)
    $dlg.Controls.Add($dIntro)

    $chkMap = @{}
    $lblMap = @{}
    $rowY = 98
    $curState = Test-RuntimeDlls $script:gpuInfo.IsNvidia

    foreach ($p in $curState.Packs) {
        $row = New-Object System.Windows.Forms.Panel
        $row.Location = New-Object System.Drawing.Point(20, $rowY)
        $row.Size = New-Object System.Drawing.Size(610, 64)
        $row.BackColor = $colCard
        $row.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.UseMnemonic = $false
        $cb.Location = New-Object System.Drawing.Point(12, 10)
        $cb.Size = New-Object System.Drawing.Size(440, 22)
        $cb.Font = $fontBtn
        $cb.ForeColor = $colText
        $cb.Text = $p.Name
        $cb.Checked = ($p.Required -and -not $p.Present)
        $row.Controls.Add($cb)

        $st = New-Object System.Windows.Forms.Label
        $st.UseMnemonic = $false
        $st.Location = New-Object System.Drawing.Point(456, 11)
        $st.Size = New-Object System.Drawing.Size(142, 20)
        $st.Font = $fontCardTag
        $st.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $row.Controls.Add($st)

        $info = New-Object System.Windows.Forms.Label
        $info.UseMnemonic = $false
        $info.Location = New-Object System.Drawing.Point(32, 34)
        $info.Size = New-Object System.Drawing.Size(566, 22)
        $info.Font = $fontSmall
        $info.ForeColor = $colMuted
        $info.Text = ("Path: " + $p.Files + "   |   " + $p.Source + " (" + $p.SizeHint + ")")
        $row.Controls.Add($info)

        $dlg.Controls.Add($row)
        $chkMap[$p.Id] = $cb
        $lblMap[$p.Id] = $st
        $rowY += 72
    }

    $refreshDialog = {
        $s = Update-DllStatus
        foreach ($p in $s.Packs) {
            $stLbl = $lblMap[$p.Id]
            if ($p.Present) {
                $stLbl.Text = "INSTALLED"
                $stLbl.ForeColor = $colOkFg
                $chkMap[$p.Id].Checked = $false
            } elseif ($p.Required) {
                $stLbl.Text = "MISSING (REQUIRED)"
                $stLbl.ForeColor = $colWarnFg
            } else {
                $stLbl.Text = "OPTIONAL"
                $stLbl.ForeColor = $colMuted
            }
        }
        return $s
    }

    $btnOpenBin = New-Object System.Windows.Forms.Button
    $btnOpenBin.Text = "Open bin\ Folder"
    $btnOpenBin.Font = $fontSmall
    $btnOpenBin.Location = New-Object System.Drawing.Point(20, 400)
    $btnOpenBin.Size = New-Object System.Drawing.Size(124, 34)
    $btnOpenBin.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenBin.FlatAppearance.BorderColor = $colBorder
    $btnOpenBin.BackColor = $colBtnSec
    $btnOpenBin.ForeColor = $colText
    $btnOpenBin.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnOpenBin)

    $btnRecheck = New-Object System.Windows.Forms.Button
    $btnRecheck.Text = "Check Again"
    $btnRecheck.Font = $fontBtn
    $btnRecheck.Location = New-Object System.Drawing.Point(154, 400)
    $btnRecheck.Size = New-Object System.Drawing.Size(114, 34)
    $btnRecheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRecheck.FlatAppearance.BorderColor = $colBorder
    $btnRecheck.BackColor = $colBtnSec
    $btnRecheck.ForeColor = $colText
    $btnRecheck.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnRecheck)

    $btnDlNow = New-Object System.Windows.Forms.Button
    $btnDlNow.Text = "Download from Public Sources"
    $btnDlNow.Font = $fontBtn
    $btnDlNow.Location = New-Object System.Drawing.Point(278, 400)
    $btnDlNow.Size = New-Object System.Drawing.Size(236, 34)
    $btnDlNow.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDlNow.FlatAppearance.BorderSize = 0
    $btnDlNow.BackColor = $colLaunch
    $btnDlNow.ForeColor = [System.Drawing.Color]::White
    $btnDlNow.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnDlNow)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = "Close"
    $btnClose.Font = $fontSmall
    $btnClose.Location = New-Object System.Drawing.Point(524, 400)
    $btnClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnClose.FlatAppearance.BorderColor = $colBorder
    $btnClose.BackColor = $colBtnSec
    $btnClose.ForeColor = $colText
    $btnClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnClose)

    $btnOpenBin.Add_Click({
        Start-Process explorer.exe -ArgumentList "`"$binDir`""
    })

    $btnRecheck.Add_Click({
        $s = & $refreshDialog
        if ($s.AllRequiredOk) {
            [System.Windows.Forms.MessageBox]::Show($dlg, "All required runtime DLLs were found! You are ready to launch.", "Check Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            if ($TriggeredByLaunch) { $dlg.Close() }
        }
    })

    $btnDlNow.Add_Click({
        $picked = @()
        foreach ($id in @("d3d12", "dxc", "dlss", "fsr")) {
            if ($chkMap[$id].Checked) { $picked += $id }
        }
        if ($picked.Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show($dlg, "Check at least one DLL pack above to download, or click 'Check Again' if you placed the DLLs manually.", "Nothing Selected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            return
        }
        $btnDlNow.Enabled = $false
        $btnRecheck.Enabled = $false
        try {
            $ok = Invoke-DllDownload -PackIds $picked
            $s = & $refreshDialog
            if ($ok -and $s.AllRequiredOk) {
                [System.Windows.Forms.MessageBox]::Show($dlg, "Runtime DLLs downloaded and verified! You are ready to launch.", "Download Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                if ($TriggeredByLaunch) { $dlg.Close() }
            }
        } finally {
            $btnDlNow.Enabled = $true
            $btnRecheck.Enabled = $true
        }
    })

    $btnClose.Add_Click({ $dlg.Close() })

    [void](& $refreshDialog)
    [void]$dlg.ShowDialog($form)
    $dlg.Dispose()
    return (Update-DllStatus)
}

function Update-BuildStatus {
    $script:buildState = Get-InstalledBuildState
    if ($script:buildState.HasNormal) {
        $pnlBuild.BackColor = $colCard
        $lblBuildNormal.ForeColor = $colOkFg
        $lblBuildNormal.Text = "[OK] Normal Build: " + $script:buildState.NormalLabel
        $btnVersions.BackColor = $colBtnSec
        $btnVersions.ForeColor = $colText
        $btnVersions.FlatAppearance.BorderColor = $colBorder
    } else {
        $pnlBuild.BackColor = $colWarnCard
        $lblBuildNormal.ForeColor = $colWarnFg
        $lblBuildNormal.Text = "[MISSING] Normal Build: Not installed yet"
        $btnVersions.BackColor = $colLaunch
        $btnVersions.ForeColor = [System.Drawing.Color]::White
        $btnVersions.FlatAppearance.BorderColor = $colLaunch
    }

    if ($script:buildState.HasDiag) {
        $lblBuildDiag.ForeColor = $colWarnFg
        $lblBuildDiag.Text = "Diagnostic Build: " + $script:buildState.DiagLabel + " (bin\larp-diag.exe ready)"
        $btnDiag.BackColor = $colWarnBg
        $btnDiag.ForeColor = $colWarnFg
        $btnDiag.FlatAppearance.BorderColor = $colWarnFg
    } else {
        $lblBuildDiag.ForeColor = $colMuted
        $lblBuildDiag.Text = "Diagnostic Build: Not installed (optional - only download if helping debug)"
        $btnDiag.BackColor = $colBtnSec
        $btnDiag.ForeColor = $colText
        $btnDiag.FlatAppearance.BorderColor = $colBorder
    }
    return $script:buildState
}

function Show-BuildsDialog([switch]$FocusDiag, [string]$CaptureTo = "") {
    $bdlg = New-Object System.Windows.Forms.Form
    $bdlg.Text = "ButterCreme Releases & Version Manager"
    $bdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $bdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $bdlg.ClientSize = New-Object System.Drawing.Size(700, 560)
    $bdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $bdlg.MaximizeBox = $false
    $bdlg.MinimizeBox = $false
    $bdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $bdlg.BackColor = $colBg
    $bdlg.ForeColor = $colText

    $bTitle = New-Object System.Windows.Forms.Label
    $bTitle.UseMnemonic = $false
    $bTitle.Text = if ($FocusDiag) { "Choose a Release Version for Diagnostic / Normal Install" } else { "Download or Switch ButterCreme Release Versions" }
    $bTitle.Font = $fontCardTit
    $bTitle.ForeColor = $colText
    $bTitle.Location = New-Object System.Drawing.Point(20, 12)
    $bTitle.AutoSize = $true
    $bdlg.Controls.Add($bTitle)

    # Source Panel (GitHub Releases vs Local Release Folder)
    $pSrc = New-Object System.Windows.Forms.Panel
    $pSrc.Location = New-Object System.Drawing.Point(20, 42)
    $pSrc.Size = New-Object System.Drawing.Size(660, 74)
    $pSrc.BackColor = $colCard
    $pSrc.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $bdlg.Controls.Add($pSrc)

    $rbGh = New-Object System.Windows.Forms.RadioButton
    $rbGh.UseMnemonic = $false
    $rbGh.Text = "GitHub Releases ($($script:launcherCfg.gameRepo))"
    $rbGh.Font = $fontBtn
    $rbGh.ForeColor = $colText
    $rbGh.Location = New-Object System.Drawing.Point(12, 8)
    $rbGh.AutoSize = $true
    $pSrc.Controls.Add($rbGh)

    $rbLoc = New-Object System.Windows.Forms.RadioButton
    $rbLoc.UseMnemonic = $false
    $rbLoc.Text = "Local Release Folder:"
    $rbLoc.Font = $fontBtn
    $rbLoc.ForeColor = $colText
    $rbLoc.Location = New-Object System.Drawing.Point(12, 38)
    $rbLoc.AutoSize = $true
    $pSrc.Controls.Add($rbLoc)

    $txtLoc = New-Object System.Windows.Forms.TextBox
    $txtLoc.Location = New-Object System.Drawing.Point(174, 37)
    $txtLoc.Size = New-Object System.Drawing.Size(376, 24)
    $txtLoc.Font = $fontSmall
    $txtLoc.BackColor = $colInputBg
    $txtLoc.ForeColor = $colText
    $txtLoc.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtLoc.Text = [string]$script:prefs.localReleaseSource
    $pSrc.Controls.Add($txtLoc)

    $btnLocBrowse = New-Object System.Windows.Forms.Button
    $btnLocBrowse.Text = "Browse..."
    $btnLocBrowse.Font = $fontSmall
    $btnLocBrowse.Location = New-Object System.Drawing.Point(558, 36)
    $btnLocBrowse.Size = New-Object System.Drawing.Size(88, 25)
    $btnLocBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLocBrowse.FlatAppearance.BorderColor = $colBorder
    $btnLocBrowse.BackColor = $colBtnSec
    $btnLocBrowse.ForeColor = $colText
    $btnLocBrowse.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pSrc.Controls.Add($btnLocBrowse)

    $useLocalInit = (-not [string]::IsNullOrWhiteSpace($txtLoc.Text)) -and (Test-Path -LiteralPath $txtLoc.Text -PathType Container)
    $rbLoc.Checked = $useLocalInit
    $rbGh.Checked = (-not $useLocalInit)

    # Release Version Picker
    $pVer = New-Object System.Windows.Forms.Panel
    $pVer.Location = New-Object System.Drawing.Point(20, 124)
    $pVer.Size = New-Object System.Drawing.Size(660, 64)
    $pVer.BackColor = $colCard
    $pVer.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $bdlg.Controls.Add($pVer)

    $lblVerPick = New-Object System.Windows.Forms.Label
    $lblVerPick.UseMnemonic = $false
    $lblVerPick.Text = "SELECT RELEASE VERSION (pick from list or type any tag):"
    $lblVerPick.Font = $fontCardTag
    $lblVerPick.ForeColor = $colAccent
    $lblVerPick.Location = New-Object System.Drawing.Point(12, 6)
    $lblVerPick.AutoSize = $true
    $pVer.Controls.Add($lblVerPick)

    $cmbReleases = New-Object System.Windows.Forms.ComboBox
    $cmbReleases.Location = New-Object System.Drawing.Point(12, 27)
    $cmbReleases.Size = New-Object System.Drawing.Size(374, 26)
    $cmbReleases.Font = $fontBody
    $cmbReleases.BackColor = $colInputBg
    $cmbReleases.ForeColor = $colText
    $cmbReleases.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $pVer.Controls.Add($cmbReleases)

    $btnRefreshList = New-Object System.Windows.Forms.Button
    $btnRefreshList.Text = "Refresh List"
    $btnRefreshList.Font = $fontSmall
    $btnRefreshList.Location = New-Object System.Drawing.Point(394, 26)
    $btnRefreshList.Size = New-Object System.Drawing.Size(102, 26)
    $btnRefreshList.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRefreshList.FlatAppearance.BorderColor = $colBorder
    $btnRefreshList.BackColor = $colBtnSec
    $btnRefreshList.ForeColor = $colText
    $btnRefreshList.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pVer.Controls.Add($btnRefreshList)

    $btnOpenGh = New-Object System.Windows.Forms.Button
    $btnOpenGh.Text = "Open Release Page"
    $btnOpenGh.Font = $fontSmall
    $btnOpenGh.Location = New-Object System.Drawing.Point(504, 26)
    $btnOpenGh.Size = New-Object System.Drawing.Size(142, 26)
    $btnOpenGh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenGh.FlatAppearance.BorderColor = $colBorder
    $btnOpenGh.BackColor = $colBtnSec
    $btnOpenGh.ForeColor = $colText
    $btnOpenGh.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pVer.Controls.Add($btnOpenGh)

    # Details Box
    $txtDetails = New-Object System.Windows.Forms.TextBox
    $txtDetails.Location = New-Object System.Drawing.Point(20, 196)
    $txtDetails.Size = New-Object System.Drawing.Size(660, 198)
    $txtDetails.Multiline = $true
    $txtDetails.ReadOnly = $true
    $txtDetails.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtDetails.Font = New-Object System.Drawing.Font("Consolas", 9)
    $txtDetails.BackColor = $colInputBg
    $txtDetails.ForeColor = $colText
    $txtDetails.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $bdlg.Controls.Add($txtDetails)

    # Installed Status Strip
    $pCur = New-Object System.Windows.Forms.Panel
    $pCur.Location = New-Object System.Drawing.Point(20, 402)
    $pCur.Size = New-Object System.Drawing.Size(660, 46)
    $pCur.BackColor = $colCard
    $pCur.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $bdlg.Controls.Add($pCur)

    $lblCurInstalled = New-Object System.Windows.Forms.Label
    $lblCurInstalled.UseMnemonic = $false
    $lblCurInstalled.Location = New-Object System.Drawing.Point(12, 6)
    $lblCurInstalled.Size = New-Object System.Drawing.Size(636, 34)
    $lblCurInstalled.Font = $fontSmall
    $lblCurInstalled.ForeColor = $colMuted
    $pCur.Controls.Add($lblCurInstalled)

    # Action Buttons
    $btnInstNormal = New-Object System.Windows.Forms.Button
    $btnInstNormal.Text = "Install Normal Build"
    $btnInstNormal.Font = $fontBtn
    $btnInstNormal.Location = New-Object System.Drawing.Point(20, 460)
    $btnInstNormal.Size = New-Object System.Drawing.Size(184, 38)
    $btnInstNormal.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnInstNormal.FlatAppearance.BorderSize = 0
    $btnInstNormal.BackColor = $colLaunch
    $btnInstNormal.ForeColor = [System.Drawing.Color]::White
    $btnInstNormal.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bdlg.Controls.Add($btnInstNormal)

    $btnInstDiag = New-Object System.Windows.Forms.Button
    $btnInstDiag.Text = "Install Diagnostic Package"
    $btnInstDiag.Font = $fontBtn
    $btnInstDiag.Location = New-Object System.Drawing.Point(214, 460)
    $btnInstDiag.Size = New-Object System.Drawing.Size(204, 38)
    $btnInstDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnInstDiag.FlatAppearance.BorderColor = $colWarnFg
    $btnInstDiag.BackColor = $colWarnBg
    $btnInstDiag.ForeColor = $colWarnFg
    $btnInstDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bdlg.Controls.Add($btnInstDiag)

    $btnChkUpd = New-Object System.Windows.Forms.Button
    $btnChkUpd.Text = "Launcher Update..."
    $btnChkUpd.Font = $fontSmall
    $btnChkUpd.Location = New-Object System.Drawing.Point(428, 460)
    $btnChkUpd.Size = New-Object System.Drawing.Size(146, 38)
    $btnChkUpd.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnChkUpd.FlatAppearance.BorderColor = $colBorder
    $btnChkUpd.BackColor = $colBtnSec
    $btnChkUpd.ForeColor = $colText
    $btnChkUpd.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bdlg.Controls.Add($btnChkUpd)

    $btnBClose = New-Object System.Windows.Forms.Button
    $btnBClose.Text = "Close"
    $btnBClose.Font = $fontBtn
    $btnBClose.Location = New-Object System.Drawing.Point(584, 460)
    $btnBClose.Size = New-Object System.Drawing.Size(96, 38)
    $btnBClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBClose.FlatAppearance.BorderColor = $colBorder
    $btnBClose.BackColor = $colBtnSec
    $btnBClose.ForeColor = $colText
    $btnBClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bdlg.Controls.Add($btnBClose)

    $lblSafeNote = New-Object System.Windows.Forms.Label
    $lblSafeNote.UseMnemonic = $false
    $lblSafeNote.Text = "All downloads are SHA-256 verified. Switching versions never deletes your game folder, saves, shader cache, or SDK DLLs."
    $lblSafeNote.Font = $fontSmall
    $lblSafeNote.ForeColor = $colMuted
    $lblSafeNote.Location = New-Object System.Drawing.Point(20, 510)
    $lblSafeNote.Size = New-Object System.Drawing.Size(660, 34)
    $bdlg.Controls.Add($lblSafeNote)

    $dlgState = [PSCustomObject]@{
        Releases        = @()
        CurrentManifest = $null
        CurrentUrl      = "https://github.com/$($script:launcherCfg.gameRepo)/releases"
        SelectedTag     = ""
    }

    $refreshCurInstalled = {
        $bs = Update-BuildStatus
        $lblCurInstalled.Text = "Currently Installed:`r`n  Normal: $($bs.NormalLabel)   |   Diagnostic: $($bs.DiagLabel)"
    }

    $getActiveLocal = {
        if ($rbLoc.Checked) { return (Normalize-FolderPath $txtLoc.Text) }
        return ""
    }

    $loadManifestForTag = {
        param([string]$TagValue)
        $dlgState.SelectedTag = $TagValue
        $dlgState.CurrentManifest = $null
        $btnInstNormal.Enabled = $false
        $btnInstDiag.Enabled = $false
        if ([string]::IsNullOrWhiteSpace($TagValue)) {
            $txtDetails.Text = "Select or type a release tag above."
            return
        }
        $txtDetails.Text = "Loading manifest.json for release '$TagValue'..."
        [System.Windows.Forms.Application]::DoEvents()

        $loc = & $getActiveLocal
        $mArgs = @("-Action", "manifest", "-Tag", $TagValue)
        if ($loc) { $mArgs += @("-LocalSource", $loc) }
        $mfRes = Invoke-BuildJson $mArgs
        if (-not $mfRes) {
            $txtDetails.Text = "Failed to query manifest for '$TagValue'."
            return
        }
        if ($mfRes.releaseUrl) { $dlgState.CurrentUrl = [string]$mfRes.releaseUrl }
        if (-not $mfRes.found) {
            $lines = @(
                "Release Tag : $TagValue",
                "Status      : Not auto-installable via launcher manifest",
                "",
                $mfRes.error,
                "",
                "Release URL : $($dlgState.CurrentUrl)"
            )
            $txtDetails.Text = ($lines -join "`r`n")
            return
        }

        $mf = $mfRes.manifest
        $dlgState.CurrentManifest = $mf
        $hasRelAsset = ($null -ne $mf.assets -and $null -ne $mf.assets.release -and -not [string]::IsNullOrWhiteSpace($mf.assets.release.file))
        $hasDiagAsset = ($null -ne $mf.assets -and $null -ne $mf.assets.diag -and -not [string]::IsNullOrWhiteSpace($mf.assets.diag.file))
        $btnInstNormal.Enabled = $hasRelAsset
        $btnInstDiag.Enabled = $hasDiagAsset

        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("Release Tag  : $($mf.tag)   (Commit: $($mf.commit) / Branch: $($mf.branch))")
        $lines.Add("Released At  : $($mf.releasedAt)")
        if ($mf.notes) { $lines.Add("Notes        : $($mf.notes)") }
        $lines.Add("")
        $lines.Add("Packages in this release:")
        if ($hasRelAsset) {
            $a = $mf.assets.release
            $h = if ($a.sha256) { ([string]$a.sha256).Substring(0, [Math]::Min(16, ([string]$a.sha256).Length)) + "..." } else { "-" }
            $lines.Add("  [Normal]     $($a.file)  ($($a.sizeMb) MB)  SHA256: $h")
        } else {
            $lines.Add("  [Normal]     Not included")
        }
        if ($hasDiagAsset) {
            $a = $mf.assets.diag
            $h = if ($a.sha256) { ([string]$a.sha256).Substring(0, [Math]::Min(16, ([string]$a.sha256).Length)) + "..." } else { "-" }
            $lines.Add("  [Diagnostic] $($a.file)  ($($a.sizeMb) MB)  SHA256: $h  (no PDB - fast download)")
        } else {
            $lines.Add("  [Diagnostic] Not included")
        }
        if ($mf.assets.symbolsDiag) {
            $lines.Add("  [Dev PDBs]   $($mf.assets.symbolsDiag.file) ($($mf.assets.symbolsDiag.sizeMb) MB) archived on release for dev symbolization")
        }
        if ($mf.assets.launcher) {
            $lv = if ($mf.assets.launcher.launcherVersion) { $mf.assets.launcher.launcherVersion } else { $mf.launcherVersion }
            $lines.Add("  [Launcher]   $($mf.assets.launcher.file) (v$lv)")
        }
        $txtDetails.Text = ($lines -join "`r`n")
    }

    $loadReleaseList = {
        $cmbReleases.Items.Clear()
        $txtDetails.Text = "Fetching available releases..."
        [System.Windows.Forms.Application]::DoEvents()
        $loc = & $getActiveLocal
        $lArgs = @("-Action", "list")
        if ($loc) { $lArgs += @("-LocalSource", $loc) }
        $listRes = Invoke-BuildJson $lArgs
        if (-not $listRes -or -not $listRes.releases -or $listRes.releases.Count -eq 0) {
            $txtDetails.Text = if ($loc) {
                "No releases with manifest.json found in local folder:`r`n  $loc`r`n`r`nPoint to a folder created by Package-ButterCreme-Release.bat (either the version folder or its parent Releases folder)."
            } else {
                "Could not load release list from GitHub ($($script:launcherCfg.gameRepo)). Check your internet connection or switch to a Local Release Folder."
            }
            $btnInstNormal.Enabled = $false
            $btnInstDiag.Enabled = $false
            return
        }
        $dlgState.Releases = @($listRes.releases)
        foreach ($r in $dlgState.Releases) {
            $dt = if ($r.updated -and $r.updated.Length -ge 10) { $r.updated.Substring(0, 10) } else { "" }
            $disp = if ($dt) { "$($r.tag)  ($dt)" } else { "$($r.tag)" }
            [void]$cmbReleases.Items.Add($disp)
        }
        if ($cmbReleases.Items.Count -gt 0) {
            $cmbReleases.SelectedIndex = 0
        }
    }

    $getSelectedTag = {
        $idx = $cmbReleases.SelectedIndex
        if ($idx -ge 0 -and $idx -lt $dlgState.Releases.Count) {
            return [string]$dlgState.Releases[$idx].tag
        }
        $typed = $cmbReleases.Text.Trim()
        if ($typed -match '^([^\s]+)') { return $Matches[1] }
        return ""
    }

    $cmbReleases.Add_SelectedIndexChanged({
        $t = & $getSelectedTag
        & $loadManifestForTag $t
    })

    $btnRefreshList.Add_Click({
        if ($rbLoc.Checked) { Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked (Normalize-FolderPath $txtLoc.Text) }
        & $loadReleaseList
    })

    $rbGh.Add_CheckedChanged({
        if ($rbGh.Checked) {
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked ""
            & $loadReleaseList
        }
    })
    $rbLoc.Add_CheckedChanged({
        if ($rbLoc.Checked -and -not [string]::IsNullOrWhiteSpace($txtLoc.Text)) {
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked (Normalize-FolderPath $txtLoc.Text)
            & $loadReleaseList
        }
    })

    $btnLocBrowse.Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fbd.Description = "Select a ButterCreme Release Folder (containing manifest.json or version subfolders)"
        $fbd.ShowNewFolderButton = $false
        if ($txtLoc.Text -and (Test-Path -LiteralPath $txtLoc.Text -PathType Container)) { $fbd.SelectedPath = $txtLoc.Text }
        if ($fbd.ShowDialog($bdlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            $txtLoc.Text = $fbd.SelectedPath
            $rbLoc.Checked = $true
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked $fbd.SelectedPath
            & $loadReleaseList
        }
        $fbd.Dispose()
    })

    $btnOpenGh.Add_Click({
        if ($dlgState.CurrentUrl) {
            try { Start-Process $dlgState.CurrentUrl } catch {}
        }
    })

    $btnInstNormal.Add_Click({
        $t = & $getSelectedTag
        if ([string]::IsNullOrWhiteSpace($t)) { return }
        $loc = & $getActiveLocal
        $btnInstNormal.Enabled = $false
        $btnInstDiag.Enabled = $false
        try {
            $ok = Invoke-BuildInstallConsole -ChannelName "release" -TagName $t -LocalSourceDir $loc
            & $refreshCurInstalled
            Update-NvidiaBadge
            if ($ok) {
                [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal build ($t) installed and SHA-256 verified!", "Install Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        } finally {
            & $loadManifestForTag $t
        }
    })

    $btnInstDiag.Add_Click({
        $t = & $getSelectedTag
        if ([string]::IsNullOrWhiteSpace($t)) { return }
        $loc = & $getActiveLocal
        $btnInstNormal.Enabled = $false
        $btnInstDiag.Enabled = $false
        try {
            $ok = Invoke-BuildInstallConsole -ChannelName "diag" -TagName $t -LocalSourceDir $loc
            & $refreshCurInstalled
            if ($ok) {
                [System.Windows.Forms.MessageBox]::Show($bdlg, "Diagnostic package ($t) installed to bin\larp-diag.exe!`r`n`r`nYour Normal build and SDK DLLs were not modified. Open 'Diagnostics...' from the main launcher to run Diagnostic Mode or collect a perf trace.", "Diagnostic Installed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        } finally {
            & $loadManifestForTag $t
        }
    })

    $btnChkUpd.Add_Click({
        Show-LauncherUpdateDialog -LocalSourceOverride (& $getActiveLocal)
    })

    $btnBClose.Add_Click({ $bdlg.Close() })

    & $refreshCurInstalled
    $bdlg.Add_Shown({
        & $loadReleaseList
        if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 150
            $bmp = New-Object System.Drawing.Bitmap($bdlg.Width, $bdlg.Height)
            $bdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $bdlg.Width, $bdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $bdlg.Close()
        }
    })

    [void]$bdlg.ShowDialog($form)
    $bdlg.Dispose()
    [void](Update-BuildStatus)
}

function Show-DiagnosticsDialog([string]$CaptureTo = "") {
    $ddlg = New-Object System.Windows.Forms.Form
    $ddlg.Text = "ButterCreme Diagnostics & Trace Tools"
    $ddlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $ddlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $ddlg.ClientSize = New-Object System.Drawing.Size(660, 476)
    $ddlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $ddlg.MaximizeBox = $false
    $ddlg.MinimizeBox = $false
    $ddlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $ddlg.BackColor = $colBg
    $ddlg.ForeColor = $colText

    $dTitle = New-Object System.Windows.Forms.Label
    $dTitle.UseMnemonic = $false
    $dTitle.Text = "Diagnostics & Performance Trace Tools (For Debugging)"
    $dTitle.Font = $fontCardTit
    $dTitle.ForeColor = $colText
    $dTitle.Location = New-Object System.Drawing.Point(20, 12)
    $dTitle.AutoSize = $true
    $ddlg.Controls.Add($dTitle)

    # Warning Banner
    $pWarn = New-Object System.Windows.Forms.Panel
    $pWarn.Location = New-Object System.Drawing.Point(20, 42)
    $pWarn.Size = New-Object System.Drawing.Size(620, 56)
    $pWarn.BackColor = $colWarnCard
    $pWarn.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $ddlg.Controls.Add($pWarn)

    $lblWarn = New-Object System.Windows.Forms.Label
    $lblWarn.UseMnemonic = $false
    $lblWarn.Text = "NOTE: Diagnostic builds include extra GPU pass timing & hitch instrumentation (~35-45% extra CPU overhead vs Normal). Use ONLY when helping debug or profile - use Normal mode for regular play & FPS benchmarks."
    $lblWarn.Font = $fontSmall
    $lblWarn.ForeColor = $colWarnFg
    $lblWarn.Location = New-Object System.Drawing.Point(12, 8)
    $lblWarn.Size = New-Object System.Drawing.Size(596, 42)
    $pWarn.Controls.Add($lblWarn)

    # Status Card
    $pStat = New-Object System.Windows.Forms.Panel
    $pStat.Location = New-Object System.Drawing.Point(20, 106)
    $pStat.Size = New-Object System.Drawing.Size(620, 84)
    $pStat.BackColor = $colCard
    $pStat.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $ddlg.Controls.Add($pStat)

    $lblDiagStat = New-Object System.Windows.Forms.Label
    $lblDiagStat.UseMnemonic = $false
    $lblDiagStat.Location = New-Object System.Drawing.Point(12, 8)
    $lblDiagStat.Size = New-Object System.Drawing.Size(596, 68)
    $lblDiagStat.Font = $fontSmall
    $pStat.Controls.Add($lblDiagStat)

    # Section 1: Install / Launch Diagnostic Build
    $pAct1 = New-Object System.Windows.Forms.Panel
    $pAct1.Location = New-Object System.Drawing.Point(20, 198)
    $pAct1.Size = New-Object System.Drawing.Size(620, 82)
    $pAct1.BackColor = $colCard
    $pAct1.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $ddlg.Controls.Add($pAct1)

    $lblA1 = New-Object System.Windows.Forms.Label
    $lblA1.UseMnemonic = $false
    $lblA1.Text = "1. DIAGNOSTIC BUILD (SIDE-BY-SIDE bin\larp-diag.exe - SHARES ALL SDK DLLs & SHADER CACHE)"
    $lblA1.Font = $fontCardTag
    $lblA1.ForeColor = $colAccent
    $lblA1.Location = New-Object System.Drawing.Point(12, 8)
    $lblA1.AutoSize = $true
    $pAct1.Controls.Add($lblA1)

    $btnDlDiag = New-Object System.Windows.Forms.Button
    $btnDlDiag.Text = "Download / Switch Diag..."
    $btnDlDiag.Font = $fontBtn
    $btnDlDiag.Location = New-Object System.Drawing.Point(12, 34)
    $btnDlDiag.Size = New-Object System.Drawing.Size(202, 34)
    $btnDlDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDlDiag.FlatAppearance.BorderColor = $colAccent
    $btnDlDiag.BackColor = $colBtnBlue
    $btnDlDiag.ForeColor = $colText
    $btnDlDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pAct1.Controls.Add($btnDlDiag)

    $btnRunDiag = New-Object System.Windows.Forms.Button
    $btnRunDiag.Text = "Launch Diagnostic Build"
    $btnRunDiag.Font = $fontBtn
    $btnRunDiag.Location = New-Object System.Drawing.Point(224, 34)
    $btnRunDiag.Size = New-Object System.Drawing.Size(208, 34)
    $btnRunDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRunDiag.FlatAppearance.BorderColor = $colWarnFg
    $btnRunDiag.BackColor = $colWarnBg
    $btnRunDiag.ForeColor = $colWarnFg
    $btnRunDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pAct1.Controls.Add($btnRunDiag)

    $btnRmDiag = New-Object System.Windows.Forms.Button
    $btnRmDiag.Text = "Remove Diag Package"
    $btnRmDiag.Font = $fontSmall
    $btnRmDiag.Location = New-Object System.Drawing.Point(442, 34)
    $btnRmDiag.Size = New-Object System.Drawing.Size(164, 34)
    $btnRmDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRmDiag.FlatAppearance.BorderColor = $colBorder
    $btnRmDiag.BackColor = $colBtnSec
    $btnRmDiag.ForeColor = $colText
    $btnRmDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pAct1.Controls.Add($btnRmDiag)

    # Section 2: 1-Click Performance & Stutter Trace Collector
    $pAct2 = New-Object System.Windows.Forms.Panel
    $pAct2.Location = New-Object System.Drawing.Point(20, 288)
    $pAct2.Size = New-Object System.Drawing.Size(620, 126)
    $pAct2.BackColor = $colCard
    $pAct2.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $ddlg.Controls.Add($pAct2)

    $lblA2 = New-Object System.Windows.Forms.Label
    $lblA2.UseMnemonic = $false
    $lblA2.Text = "2. COLLECT SANITIZED PERFORMANCE & STUTTER TRACE (.ZIP)"
    $lblA2.Font = $fontCardTag
    $lblA2.ForeColor = $colAccent
    $lblA2.Location = New-Object System.Drawing.Point(12, 8)
    $lblA2.AutoSize = $true
    $pAct2.Controls.Add($lblA2)

    $lblA2Desc = New-Object System.Windows.Forms.Label
    $lblA2Desc.UseMnemonic = $false
    $lblA2Desc.Text = "Records system_info.txt (exact release tag & PDB ID), CardTimes GPU pass breakdown, hitch culprits, and frametime CSV into one username-redacted .zip ready to send back."
    $lblA2Desc.Font = $fontSmall
    $lblA2Desc.ForeColor = $colMuted
    $lblA2Desc.Location = New-Object System.Drawing.Point(12, 27)
    $lblA2Desc.Size = New-Object System.Drawing.Size(596, 30)
    $pAct2.Controls.Add($lblA2Desc)

    $chkAdminEtw = New-Object System.Windows.Forms.CheckBox
    $chkAdminEtw.UseMnemonic = $false
    $chkAdminEtw.Text = "Run as Administrator (also capture 20s Windows ETW CPU+GPU trace.etl)"
    $chkAdminEtw.Font = $fontSmall
    $chkAdminEtw.ForeColor = $colText
    $chkAdminEtw.Location = New-Object System.Drawing.Point(12, 60)
    $chkAdminEtw.AutoSize = $true
    $pAct2.Controls.Add($chkAdminEtw)

    $btnTrace = New-Object System.Windows.Forms.Button
    $btnTrace.Text = "Collect Perf Trace (.zip)"
    $btnTrace.Font = $fontBtn
    $btnTrace.Location = New-Object System.Drawing.Point(12, 84)
    $btnTrace.Size = New-Object System.Drawing.Size(210, 32)
    $btnTrace.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTrace.FlatAppearance.BorderSize = 0
    $btnTrace.BackColor = $colLaunch
    $btnTrace.ForeColor = [System.Drawing.Color]::White
    $btnTrace.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pAct2.Controls.Add($btnTrace)

    $btnOpenTraces = New-Object System.Windows.Forms.Button
    $btnOpenTraces.Text = "Open Traces Folder"
    $btnOpenTraces.Font = $fontSmall
    $btnOpenTraces.Location = New-Object System.Drawing.Point(232, 84)
    $btnOpenTraces.Size = New-Object System.Drawing.Size(156, 32)
    $btnOpenTraces.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenTraces.FlatAppearance.BorderColor = $colBorder
    $btnOpenTraces.BackColor = $colBtnSec
    $btnOpenTraces.ForeColor = $colText
    $btnOpenTraces.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pAct2.Controls.Add($btnOpenTraces)

    $btnOpenGuide = New-Object System.Windows.Forms.Button
    $btnOpenGuide.Text = "Tester Guide"
    $btnOpenGuide.Font = $fontSmall
    $btnOpenGuide.Location = New-Object System.Drawing.Point(398, 84)
    $btnOpenGuide.Size = New-Object System.Drawing.Size(116, 32)
    $btnOpenGuide.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenGuide.FlatAppearance.BorderColor = $colBorder
    $btnOpenGuide.BackColor = $colBtnSec
    $btnOpenGuide.ForeColor = $colText
    $btnOpenGuide.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pAct2.Controls.Add($btnOpenGuide)

    $btnDClose = New-Object System.Windows.Forms.Button
    $btnDClose.Text = "Close"
    $btnDClose.Font = $fontBtn
    $btnDClose.Location = New-Object System.Drawing.Point(540, 428)
    $btnDClose.Size = New-Object System.Drawing.Size(100, 34)
    $btnDClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDClose.FlatAppearance.BorderColor = $colBorder
    $btnDClose.BackColor = $colBtnSec
    $btnDClose.ForeColor = $colText
    $btnDClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $ddlg.Controls.Add($btnDClose)

    $refreshDiagUi = {
        $bs = Update-BuildStatus
        $symInfo = if ($bs.DiagMeta -and $bs.DiagMeta.symbolsFile) {
            "$($bs.DiagMeta.symbolsFile) on Release $($bs.DiagMeta.tag)" + $(if ($bs.DiagMeta.pdbGuid) { " (PDB $($bs.DiagMeta.pdbGuid))" } else { "" })
        } elseif ($bs.HasDiag) {
            "Archived separately on matching GitHub Release (not needed on tester PC)"
        } else {
            "Not installed"
        }
        $lblDiagStat.Text = "Diagnostic Build : $($bs.DiagLabel)`r`nNormal Build     : $($bs.NormalLabel)`r`nDev Symbols PDB  : $symInfo"
        $lblDiagStat.ForeColor = if ($bs.HasDiag) { $colText } else { $colMuted }
        $btnRunDiag.Enabled = $bs.HasDiag
        $btnRmDiag.Enabled = ($bs.HasDiag -or $bs.HasProfiler)
        $btnTrace.Enabled = ($bs.HasDiag -and $bs.HasProfiler)
        $btnOpenGuide.Enabled = (Test-Path -LiteralPath (Join-Path $rootDir "PROFILING-FOR-TESTERS.md") -PathType Leaf)
    }

    $btnDlDiag.Add_Click({
        Show-BuildsDialog -FocusDiag
        & $refreshDiagUi
    })

    $btnRunDiag.Add_Click({
        $gStatus = Update-GameFolderStatus
        if (-not $gStatus.Valid) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Please select your v1.0.2.1 game files folder in Step 2 first.", "Game Folder Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $dState = Update-DllStatus
        if (-not $dState.AllRequiredOk) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Required runtime DLLs are missing. Use 'Download DLLs...' in Step 3 first.", "DLLs Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $gStatus.Path -PerfOverlay $true -SetHighPerfGpu $chkHighPerf.Checked -SelectedChannel "diag"
        $ddlg.Close()
    })

    $btnRmDiag.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show($ddlg, "Remove the Diagnostic package (bin\larp-diag.exe & profiling scripts)?`r`n`r`nYour Normal build, game folder, shader cache, and SDK DLLs will remain untouched.", "Remove Diagnostic Package", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            $r = Invoke-BuildJson @("-Action", "remove-diag")
            & $refreshDiagUi
        }
    })

    $btnTrace.Add_Click({
        $gStatus = Update-GameFolderStatus
        if (-not $gStatus.Valid) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Please select your v1.0.2.1 game files folder in Step 2 first.", "Game Folder Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $profPs1 = Join-Path $rootDir "scripts\profile\buttercreme-profile.ps1"
        if (-not (Test-Path -LiteralPath $profPs1 -PathType Leaf)) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Profiling script missing. Re-install the Diagnostic Package first.", "Missing Profiler", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $modeArg = switch ($script:selectedPreset) { "maxfps" { "maxfps" } "maxsettings" { "1440p" } default { "1440p" } }
        $cmdArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$profPs1`" -Tool tester -Mode $modeArg -Label tester -GameDir `"$($gStatus.Path)`""
        try {
            if ($chkAdminEtw.Checked) {
                Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList $cmdArgs -WorkingDirectory $rootDir
            } else {
                Start-Process -FilePath "powershell.exe" -ArgumentList $cmdArgs -WorkingDirectory $rootDir
            }
        } catch {}
    })

    $btnOpenTraces.Add_Click({
        $trDir = Join-Path $rootDir "runs\profiles"
        New-Item -ItemType Directory -Path $trDir -Force | Out-Null
        Start-Process explorer.exe -ArgumentList "`"$trDir`""
    })

    $btnOpenGuide.Add_Click({
        $gPath = Join-Path $rootDir "PROFILING-FOR-TESTERS.md"
        if (Test-Path -LiteralPath $gPath -PathType Leaf) { Start-Process notepad.exe -ArgumentList "`"$gPath`"" }
    })

    $btnDClose.Add_Click({ $ddlg.Close() })

    & $refreshDiagUi
    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $ddlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($ddlg.Width, $ddlg.Height)
            $ddlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $ddlg.Width, $ddlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $ddlg.Close()
        })
    }
    [void]$ddlg.ShowDialog($form)
    $ddlg.Dispose()
}

function Show-LauncherUpdateDialog([string]$LocalSourceOverride = "", [string]$CaptureTo = "") {
    $udlg = New-Object System.Windows.Forms.Form
    $udlg.Text = "ButterCreme Launcher Self-Update"
    $udlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $udlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $udlg.ClientSize = New-Object System.Drawing.Size(620, 384)
    $udlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $udlg.MaximizeBox = $false
    $udlg.MinimizeBox = $false
    $udlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $udlg.BackColor = $colBg
    $udlg.ForeColor = $colText

    $uTitle = New-Object System.Windows.Forms.Label
    $uTitle.UseMnemonic = $false
    $uTitle.Text = "Launcher Self-Update (v$($script:launcherCfg.launcherVersion))"
    $uTitle.Font = $fontCardTit
    $uTitle.ForeColor = $colText
    $uTitle.Location = New-Object System.Drawing.Point(20, 12)
    $uTitle.AutoSize = $true
    $udlg.Controls.Add($uTitle)

    $txtUpdStatus = New-Object System.Windows.Forms.TextBox
    $txtUpdStatus.Location = New-Object System.Drawing.Point(20, 44)
    $txtUpdStatus.Size = New-Object System.Drawing.Size(580, 128)
    $txtUpdStatus.Multiline = $true
    $txtUpdStatus.ReadOnly = $true
    $txtUpdStatus.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtUpdStatus.Font = New-Object System.Drawing.Font("Consolas", 9)
    $txtUpdStatus.BackColor = $colInputBg
    $txtUpdStatus.ForeColor = $colText
    $txtUpdStatus.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $udlg.Controls.Add($txtUpdStatus)

    $pCfg = New-Object System.Windows.Forms.Panel
    $pCfg.Location = New-Object System.Drawing.Point(20, 180)
    $pCfg.Size = New-Object System.Drawing.Size(580, 130)
    $pCfg.BackColor = $colCard
    $pCfg.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $udlg.Controls.Add($pCfg)

    $lblCfgHdr = New-Object System.Windows.Forms.Label
    $lblCfgHdr.UseMnemonic = $false
    $lblCfgHdr.Text = "LAUNCHER UPDATE REPOSITORY (SET WHEN PUSHED TO REMOTE GIT)"
    $lblCfgHdr.Font = $fontCardTag
    $lblCfgHdr.ForeColor = $colAccent
    $lblCfgHdr.Location = New-Object System.Drawing.Point(12, 8)
    $lblCfgHdr.AutoSize = $true
    $pCfg.Controls.Add($lblCfgHdr)

    $lblCfgHint = New-Object System.Windows.Forms.Label
    $lblCfgHint.UseMnemonic = $false
    $lblCfgHint.Text = "GitHub owner/repo (e.g. edwardteach247/ButterCreme-Launcher). Leave blank while local-only to check the game repo's latest release or a Local Release Folder."
    $lblCfgHint.Font = $fontSmall
    $lblCfgHint.ForeColor = $colMuted
    $lblCfgHint.Location = New-Object System.Drawing.Point(12, 27)
    $lblCfgHint.Size = New-Object System.Drawing.Size(556, 30)
    $pCfg.Controls.Add($lblCfgHint)

    $txtLRepo = New-Object System.Windows.Forms.TextBox
    $txtLRepo.Location = New-Object System.Drawing.Point(12, 62)
    $txtLRepo.Size = New-Object System.Drawing.Size(442, 25)
    $txtLRepo.Font = $fontBody
    $txtLRepo.BackColor = $colInputBg
    $txtLRepo.ForeColor = $colText
    $txtLRepo.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtLRepo.Text = [string]$script:launcherCfg.launcherRepo
    $pCfg.Controls.Add($txtLRepo)

    $btnSaveRepo = New-Object System.Windows.Forms.Button
    $btnSaveRepo.Text = "Save Repo"
    $btnSaveRepo.Font = $fontSmall
    $btnSaveRepo.Location = New-Object System.Drawing.Point(462, 61)
    $btnSaveRepo.Size = New-Object System.Drawing.Size(104, 26)
    $btnSaveRepo.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSaveRepo.FlatAppearance.BorderColor = $colBorder
    $btnSaveRepo.BackColor = $colBtnSec
    $btnSaveRepo.ForeColor = $colText
    $btnSaveRepo.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pCfg.Controls.Add($btnSaveRepo)

    $lblCfgNote = New-Object System.Windows.Forms.Label
    $lblCfgNote.UseMnemonic = $false
    $lblCfgNote.Text = "Self-update preserves your game folder, installed builds, SDK DLLs, saves, and shader cache."
    $lblCfgNote.Font = $fontSmall
    $lblCfgNote.ForeColor = $colMuted
    $lblCfgNote.Location = New-Object System.Drawing.Point(12, 96)
    $lblCfgNote.Size = New-Object System.Drawing.Size(556, 22)
    $pCfg.Controls.Add($lblCfgNote)

    $btnUCheck = New-Object System.Windows.Forms.Button
    $btnUCheck.Text = "Check Again"
    $btnUCheck.Font = $fontBtn
    $btnUCheck.Location = New-Object System.Drawing.Point(20, 326)
    $btnUCheck.Size = New-Object System.Drawing.Size(116, 38)
    $btnUCheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUCheck.FlatAppearance.BorderColor = $colBorder
    $btnUCheck.BackColor = $colBtnSec
    $btnUCheck.ForeColor = $colText
    $btnUCheck.Cursor = [System.Windows.Forms.Cursors]::Hand
    $udlg.Controls.Add($btnUCheck)

    $btnUApply = New-Object System.Windows.Forms.Button
    $btnUApply.UseMnemonic = $false
    $btnUApply.Text = "Update & Restart Launcher"
    $btnUApply.Font = $fontBtn
    $btnUApply.Location = New-Object System.Drawing.Point(146, 326)
    $btnUApply.Size = New-Object System.Drawing.Size(226, 38)
    $btnUApply.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUApply.FlatAppearance.BorderSize = 0
    $btnUApply.BackColor = $colLaunch
    $btnUApply.ForeColor = [System.Drawing.Color]::White
    $btnUApply.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnUApply.Enabled = $false
    $udlg.Controls.Add($btnUApply)

    $btnUClose = New-Object System.Windows.Forms.Button
    $btnUClose.Text = "Close"
    $btnUClose.Font = $fontBtn
    $btnUClose.Location = New-Object System.Drawing.Point(504, 326)
    $btnUClose.Size = New-Object System.Drawing.Size(96, 38)
    $btnUClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnUClose.FlatAppearance.BorderColor = $colBorder
    $btnUClose.BackColor = $colBtnSec
    $btnUClose.ForeColor = $colText
    $btnUClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $udlg.Controls.Add($btnUClose)

    $uState = [PSCustomObject]@{ Info = $null; LocalSrc = $LocalSourceOverride }
    if ([string]::IsNullOrWhiteSpace($uState.LocalSrc) -and -not [string]::IsNullOrWhiteSpace($script:prefs.localReleaseSource) -and (Test-Path -LiteralPath $script:prefs.localReleaseSource -PathType Container)) {
        $uState.LocalSrc = [string]$script:prefs.localReleaseSource
    }

    $runUpdCheck = {
        $txtUpdStatus.Text = "Checking for launcher updates..."
        $btnUApply.Enabled = $false
        [System.Windows.Forms.Application]::DoEvents()
        $uArgs = @("-Action", "check-launcher-update")
        if (-not [string]::IsNullOrWhiteSpace($uState.LocalSrc)) { $uArgs += @("-LocalSource", $uState.LocalSrc) }
        $info = Invoke-BuildJson $uArgs
        $uState.Info = $info
        if (-not $info) {
            $txtUpdStatus.Text = "Could not check for launcher updates."
            return
        }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add("Current Version  : v$($info.currentVersion)")
        $lines.Add("Latest Version   : " + $(if ($info.latestVersion) { "v$($info.latestVersion)" } else { "(none found)" }))
        $lines.Add("Update Source    : $($info.source)")
        if ($info.updateAvailable) {
            $lines.Add("Status           : UPDATE AVAILABLE! Click 'Update & Restart Launcher' below.")
            $btnUApply.Enabled = $true
        } elseif ($info.error) {
            $lines.Add("Status           : $($info.error)")
        } else {
            $lines.Add("Status           : Your launcher is up to date.")
        }
        if ($info.notes) { $lines.Add("Release Notes    : $($info.notes)") }
        $txtUpdStatus.Text = ($lines -join "`r`n")
    }

    $btnSaveRepo.Add_Click({
        $script:launcherCfg.launcherRepo = $txtLRepo.Text.Trim()
        Save-LauncherConfig $script:launcherCfg
        $uState.LocalSrc = ""
        & $runUpdCheck
    })

    $btnUCheck.Add_Click({ & $runUpdCheck })

    $btnUApply.Add_Click({
        $uArgs = @("-Action", "update-launcher", "-WaitPid", "$PID", "-Relaunch")
        if (-not [string]::IsNullOrWhiteSpace($uState.LocalSrc)) { $uArgs += @("-LocalSource", $uState.LocalSrc) }
        $res = Invoke-BuildJson $uArgs
        if ($res -and $res.ok -and $res.updated) {
            [System.Windows.Forms.MessageBox]::Show($udlg, "Launcher update (v$($res.fromVersion) -> v$($res.toVersion)) downloaded and verified.`r`n`r`nThe launcher will now restart automatically.", "Updating Launcher", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            $udlg.Close()
            $form.Close()
        } else {
            $errMsg = if ($res -and $res.error) { $res.error } else { "Update failed." }
            [System.Windows.Forms.MessageBox]::Show($udlg, $errMsg, "Update Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
    })

    $btnUClose.Add_Click({ $udlg.Close() })

    $udlg.Add_Shown({
        & $runUpdCheck
        if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($udlg.Width, $udlg.Height)
            $udlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $udlg.Width, $udlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $udlg.Close()
        }
    })

    [void]$udlg.ShowDialog($form)
    $udlg.Dispose()
}

function Open-GameFolderBrowser {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select your v1.0.2.1 game files folder (the folder containing game_scarlett_master.exe)"
    $dlg.ShowNewFolderButton = $false
    $cur = Normalize-FolderPath $txtGameDir.Text
    if ($cur -and (Test-Path -LiteralPath $cur -PathType Container)) {
        $dlg.SelectedPath = $cur
    }
    if ($dlg.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        $txtGameDir.Text = $dlg.SelectedPath
        [void](Update-GameFolderStatus -Persist)
    }
    $dlg.Dispose()
}

# Wire preset card click events
foreach ($k in $script:cardMap.Keys) {
    $entry = $script:cardMap[$k]
    $onPick = {
        param($sender, $e)
        if ($sender.Tag) { Update-PresetCards $sender.Tag }
    }
    $entry.Panel.Add_Click($onPick)
    $entry.Radio.Add_Click($onPick)
    $entry.Title.Add_Click($onPick)
    $entry.Tag.Add_Click($onPick)
    foreach ($ctrl in $entry.Panel.Controls) {
        if ($ctrl -is [System.Windows.Forms.Label] -and $ctrl -ne $entry.Title -and $ctrl -ne $entry.Tag) {
            $ctrl.Add_Click($onPick)
        }
    }
}

# Wire pipeline mode card click events
foreach ($k in $script:pipeMap.Keys) {
    $entry = $script:pipeMap[$k]
    $onPipePick = {
        param($sender, $e)
        if ($sender.Tag) { Update-PipelineCards $sender.Tag }
    }
    $entry.Panel.Add_Click($onPipePick)
    $entry.Radio.Add_Click($onPipePick)
    $entry.Title.Add_Click($onPipePick)
    $entry.Desc.Add_Click($onPipePick)
}

$btnSysCheck.Add_Click({ Show-SystemCheckDialog })
$btnLauncherUpd.Add_Click({ Show-LauncherUpdateDialog })
$btnVersions.Add_Click({
    Show-BuildsDialog
    Update-NvidiaBadge
    Update-SystemBar -Reprobe
})
$btnDiag.Add_Click({ Show-DiagnosticsDialog })
$btnBrowse.Add_Click({ Open-GameFolderBrowser })
$txtGameDir.Add_TextChanged({ [void](Update-GameFolderStatus -Persist) })
$btnCheckDlls.Add_Click({
    $s = Update-DllStatus
    if ($s.AllRequiredOk) {
        [System.Windows.Forms.MessageBox]::Show($form, "All required runtime DLLs are present in bin\!", "DLL Check Passed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    }
})
$btnGetDlls.Add_Click({ [void](Show-RuntimeDllsDialog) })

$btnNvFix.Add_Click({
    if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf) -and -not (Test-Path -LiteralPath $larpDiagExe -PathType Leaf)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Please download the Normal Game Build in Step 1 first before running the NVIDIA Shader Heap tool.", "Download Build First", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return
    }
    $rec = $script:gpuInfo.RecHeapMb
    $msg = "Apply the recommended NVIDIA Driver Shader Heap fix ($rec MiB for your GPU)?`r`n`r`nThis prevents 0x887A0005 (GPU Device Removed) crashes on fresh NVIDIA PCs and requires a quick Administrator UAC prompt."
    $ans = [System.Windows.Forms.MessageBox]::Show($form, $msg, "Fix NVIDIA Shader Heap", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
        [void](Invoke-NvidiaHeapFix $rec)
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
    }
})

$btnDesktop.Add_Click({
    try {
        $desktop = [Environment]::GetFolderPath("Desktop")
        $lnkPath = Join-Path $desktop "ButterCreme FullNative Launcher.lnk"
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($lnkPath)
        $sc.TargetPath = Join-Path $binDir "launcher.bat"
        $sc.WorkingDirectory = $rootDir
        $sc.WindowStyle = 7
        $sc.IconLocation = "%SystemRoot%\System32\shell32.dll,137"
        $sc.Description = "ButterCreme FullNative Launcher"
        $sc.Save()
        [System.Windows.Forms.MessageBox]::Show($form, "Desktop shortcut created:`r`n$lnkPath", "Shortcut Created", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, "Could not create Desktop shortcut: $($_.Exception.Message)", "Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
})

$btnLaunch.Add_MouseEnter({ $btnLaunch.BackColor = $colLaunchHov })
$btnLaunch.Add_MouseLeave({ $btnLaunch.BackColor = $colLaunch })

$btnLaunch.Add_Click({
    $bStateNow = Update-BuildStatus
    if (-not $bStateNow.HasNormal) {
        $dlAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "The Normal game build (bin\larp.exe) is not downloaded yet.`r`n`r`nOpen the Releases & Version Manager now to download it?",
            "Download Game Build",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Information
        )
        if ($dlAns -eq [System.Windows.Forms.DialogResult]::Yes) {
            Show-BuildsDialog
            Update-NvidiaBadge
            $bStateNow = Update-BuildStatus
        }
        if (-not $bStateNow.HasNormal) { return }
    }

    if ($script:sysAudit -and -not $script:sysAudit.CpuIsaOk) {
        $miss = ($script:sysAudit.MissingIsa -join ", ")
        $cpuAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "CPU Requirement Warning: This CPU is missing required x86-64-v3 instruction(s): $miss.`r`n`r`nButterCreme FullNative is compiled for AVX2 + SSE4.2 CPUs and will likely exit with an illegal instruction error (0xC000001D).`r`n`r`nAttempt to launch anyway?",
            "Unsupported CPU Instructions",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Error
        )
        if ($cpuAns -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    }

    $status = Update-GameFolderStatus
    if (-not $status.Valid) {
        $resMsg = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Before launching, you need to point to your v1.0.2.1 game files (containing game_scarlett_master.exe).`r`n`r`nWould you like to browse for your game files folder now?",
            "Select Game Files Folder",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($resMsg -eq [System.Windows.Forms.DialogResult]::Yes) {
            Open-GameFolderBrowser
            $status = Update-GameFolderStatus
        }
        if (-not $status.Valid) { return }
    }

    $dllStateNow = Update-DllStatus
    if (-not $dllStateNow.AllRequiredOk) {
        $dllStateNow = Show-RuntimeDllsDialog -TriggeredByLaunch
        if (-not $dllStateNow.AllRequiredOk) { return }
    }

    if ($script:gpuInfo.IsNvidia -and -not $script:gpuInfo.HeapOk) {
        $rec = $script:gpuInfo.RecHeapMb
        $nvAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Fresh PC Check: Your NVIDIA GPU is still using the default 512 MiB D3D12 shader heap, which can cause a GPU Device Removed crash (0x887A0005) after loading.`r`n`r`nApply the recommended $rec MiB fix now (one-time UAC prompt)?`r`n  Yes = Fix now, then launch`r`n  No  = Launch anyway without fixing",
            "Recommended NVIDIA Fix",
            [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($nvAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
        if ($nvAns -eq [System.Windows.Forms.DialogResult]::Yes) {
            [void](Invoke-NvidiaHeapFix $rec)
            Update-NvidiaBadge
        }
    }

    Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $status.Path -PerfOverlay $chkOverlay.Checked -SetHighPerfGpu $chkHighPerf.Checked -SelectedChannel "release"
    $form.Close()
})

$form.AcceptButton = $btnLaunch

# Initialize visual state
Update-PresetCards $script:selectedPreset
Update-PipelineCards $script:selectedPipelineMode
Update-NvidiaBadge
Update-SystemBar
$initBuild = Update-BuildStatus
$initStatus = Update-GameFolderStatus
$initDlls = Update-DllStatus
$form.Add_Shown({
    if (-not $initBuild.HasNormal) {
        [void]$btnVersions.Focus()
    } elseif (-not $initStatus.Valid) {
        [void]$btnBrowse.Focus()
    } elseif (-not $initDlls.AllRequiredOk) {
        [void]$btnGetDlls.Focus()
    } else {
        [void]$btnLaunch.Focus()
    }
})

if (-not [string]::IsNullOrWhiteSpace($CaptureDir)) {
    $form.Add_Shown({
        New-Item -ItemType Directory -Path $CaptureDir -Force | Out-Null
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save((Join-Path $CaptureDir "01-main.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()
        Show-BuildsDialog -CaptureTo (Join-Path $CaptureDir "02-builds.png")
        Show-DiagnosticsDialog -CaptureTo (Join-Path $CaptureDir "03-diagnostics.png")
        Show-LauncherUpdateDialog -CaptureTo (Join-Path $CaptureDir "04-selfupdate.png")
        $form.Close()
    })
} elseif ($SelfTest) {
    $form.Add_Shown({
        Write-Host "GUI_SELFTEST_OK: Launcher=v$($script:launcherCfg.launcherVersion) Normal=$($initBuild.HasNormal) Diag=$($initBuild.HasDiag) Preset=$($script:selectedPreset) PipelineMode=$($script:selectedPipelineMode) DllsReady=$($initDlls.AllRequiredOk) Size=$($form.ClientSize.Width)x$($form.ClientSize.Height)"
        $form.Close()
    })
}

[void]$form.ShowDialog()
$form.Dispose()
