[CmdletBinding()]
param(
    [ValidateSet("", "maxfps", "balanced", "seriess", "seriesx", "maxsettings", "ingame")]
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
        launcherVersion     = "2.2.0"
        gameRepo            = "edwardteach247/ButterCream"
        launcherRepo        = "edwardteach247/ButterCream-Launcher"
        launcherManifestUrl = ""
        manifestPublicKey   = ""
    }
    if (Test-Path -LiteralPath $configFile -PathType Leaf) {
        try {
            $parsed = Get-Content -LiteralPath $configFile -Raw | ConvertFrom-Json
            if ($parsed.launcherVersion) { $c.launcherVersion = [string]$parsed.launcherVersion }
            if ($parsed.gameRepo) { $c.gameRepo = [string]$parsed.gameRepo }
            if ($null -ne $parsed.launcherRepo) { $c.launcherRepo = [string]$parsed.launcherRepo }
            if ($null -ne $parsed.launcherManifestUrl) { $c.launcherManifestUrl = [string]$parsed.launcherManifestUrl }
            if ($null -ne $parsed.manifestPublicKey) { $c.manifestPublicKey = [string]$parsed.manifestPublicKey }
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
    $prevRelMeta = $null
    $prevDiagMeta = $null
    if (Test-Path -LiteralPath $installedFile -PathType Leaf) {
        try {
            $ib = Get-Content -LiteralPath $installedFile -Raw | ConvertFrom-Json
            $relMeta = $ib.release
            $diagMeta = $ib.diag
            if ($ib.PSObject.Properties['previousRelease']) { $prevRelMeta = $ib.previousRelease }
            if ($ib.PSObject.Properties['previousDiag']) { $prevDiagMeta = $ib.previousDiag }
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
        HasNormal      = $hasNormal
        HasDiag        = $hasDiag
        HasProfiler    = $hasProfiler
        NormalMeta     = $relMeta
        DiagMeta       = $diagMeta
        PrevReleaseTag = if ($prevRelMeta -and $prevRelMeta.tag) { [string]$prevRelMeta.tag } else { "" }
        PrevDiagTag    = if ($prevDiagMeta -and $prevDiagMeta.tag) { [string]$prevDiagMeta.tag } else { "" }
        NormalLabel    = $normalLabel
        DiagLabel      = $diagLabel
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
        resolution         = "default"
        keptMipsMb         = "auto"
        drawScale          = 100
        crowdDensity       = 100
        trafficDensity     = 100
        fov                = 0
        ultimateEdition    = $false
        enableMfgUnlocker  = $false
        autoMinimize       = $true
        carryOverAsk       = ""
        savesDir           = ""
        streamBudgetMb     = 0
        compact8GbAmd      = $false
        showPrereleases    = $false
        overlayTheme       = "buttercreme"
    }
    if (Test-Path -LiteralPath $prefsFile -PathType Leaf) {
        try {
            $parsed = Get-Content -LiteralPath $prefsFile -Raw | ConvertFrom-Json
            if ($parsed.preset -in @("maxfps", "balanced", "seriess", "seriesx", "maxsettings", "ingame")) { $defaults.preset = $parsed.preset }
            if ($parsed.pipelineMode -in @("precompile", "fast")) { $defaults.pipelineMode = $parsed.pipelineMode }
            if ($null -ne $parsed.perfOverlay) { $defaults.perfOverlay = [bool]$parsed.perfOverlay }
            if ($null -ne $parsed.setHighPerfGpu) { $defaults.setHighPerfGpu = [bool]$parsed.setHighPerfGpu }
            if ($null -ne $parsed.localReleaseSource) { $defaults.localReleaseSource = [string]$parsed.localReleaseSource }
            if (-not [string]::IsNullOrWhiteSpace($parsed.resolution)) { $defaults.resolution = [string]$parsed.resolution }
            if (-not [string]::IsNullOrWhiteSpace($parsed.keptMipsMb)) { $defaults.keptMipsMb = [string]$parsed.keptMipsMb }
            if ($null -ne $parsed.drawScale) { $defaults.drawScale = [Math]::Max(50, [Math]::Min(200, [int]$parsed.drawScale)) }
            if ($null -ne $parsed.crowdDensity) { $defaults.crowdDensity = [Math]::Max(0, [Math]::Min(150, [int]$parsed.crowdDensity)) }
            if ($null -ne $parsed.trafficDensity) { $defaults.trafficDensity = [Math]::Max(0, [Math]::Min(150, [int]$parsed.trafficDensity)) }
            if ($null -ne $parsed.fov) { $defaults.fov = [int]$parsed.fov }
            if ($null -ne $parsed.ultimateEdition) { $defaults.ultimateEdition = [bool]$parsed.ultimateEdition }
            if ($null -ne $parsed.enableMfgUnlocker) { $defaults.enableMfgUnlocker = [bool]$parsed.enableMfgUnlocker }
            if ($null -ne $parsed.autoMinimize) { $defaults.autoMinimize = [bool]$parsed.autoMinimize }
            if ($null -ne $parsed.carryOverAsk) { $defaults.carryOverAsk = [string]$parsed.carryOverAsk }
            if ($null -ne $parsed.savesDir) { $defaults.savesDir = [string]$parsed.savesDir }
            if ($null -ne $parsed.streamBudgetMb) { $defaults.streamBudgetMb = [Math]::Max(0, [int]$parsed.streamBudgetMb) }
            if ($null -ne $parsed.compact8GbAmd) { $defaults.compact8GbAmd = [bool]$parsed.compact8GbAmd }
            if ($null -ne $parsed.showPrereleases) { $defaults.showPrereleases = [bool]$parsed.showPrereleases }
            if ($parsed.overlayTheme -in @("buttercreme", "velvet", "midnight", "obsidian", "frosting", "ingame")) { $defaults.overlayTheme = [string]$parsed.overlayTheme }
        } catch {}
    }
    return $defaults
}

function Save-Prefs([string]$SelectedPreset, [string]$SelectedPipelineMode, [bool]$PerfOverlay, [bool]$SetHighPerfGpu, [string]$LocalReleaseSource = $null) {
    try {
        $p = if ($script:prefs) { $script:prefs } else { Load-Prefs }
        $curLocal = if ($null -ne $LocalReleaseSource) { $LocalReleaseSource } else { [string]$p.localReleaseSource }
        $curTheme = if ($p.PSObject.Properties['overlayTheme'] -and $p.overlayTheme) { [string]$p.overlayTheme } else { "buttercreme" }
        $obj = [PSCustomObject]@{
            preset             = $SelectedPreset
            pipelineMode       = $SelectedPipelineMode
            perfOverlay        = $PerfOverlay
            setHighPerfGpu     = $SetHighPerfGpu
            localReleaseSource = $curLocal
            resolution         = [string]$p.resolution
            keptMipsMb         = [string]$p.keptMipsMb
            drawScale          = [int]$p.drawScale
            crowdDensity       = [int]$p.crowdDensity
            trafficDensity     = [int]$p.trafficDensity
            fov                = [int]$p.fov
            ultimateEdition    = [bool]$p.ultimateEdition
            enableMfgUnlocker  = [bool]$p.enableMfgUnlocker
            autoMinimize       = [bool]$p.autoMinimize
            carryOverAsk       = [string]$p.carryOverAsk
            savesDir           = [string]$p.savesDir
            streamBudgetMb     = [int]$p.streamBudgetMb
            compact8GbAmd      = [bool]$p.compact8GbAmd
            showPrereleases    = [bool]$p.showPrereleases
            overlayTheme       = $curTheme
        }
        $json = $obj | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($prefsFile, $json, $utf8NoBom)
        if ($script:prefs) {
            $script:prefs.preset = $SelectedPreset
            $script:prefs.pipelineMode = $SelectedPipelineMode
            $script:prefs.perfOverlay = $PerfOverlay
            $script:prefs.setHighPerfGpu = $SetHighPerfGpu
            $script:prefs.localReleaseSource = $curLocal
        }
    } catch {}
}

function Backup-SettingsIniOnce {
    $iniDir = Join-Path $rootDir "data\7952987A"
    $iniPath = Join-Path $iniDir "settings.ini"
    $bakPath = Join-Path $iniDir "settings.before-launcher.ini"
    if ((Test-Path -LiteralPath $iniPath -PathType Leaf) -and -not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
        try { Copy-Item -LiteralPath $iniPath -Destination $bakPath -Force } catch {}
    }
}

function Set-IniKeyAtomic([string]$Key, [string]$Value) {
    $iniDir = Join-Path $rootDir "data\7952987A"
    $iniPath = Join-Path $iniDir "settings.ini"
    if (-not (Test-Path -LiteralPath $iniDir -PathType Container)) {
        New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
    }
    Backup-SettingsIniOnce
    $lines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $iniPath -PathType Leaf) {
        foreach ($ln in (Get-Content -LiteralPath $iniPath -ErrorAction SilentlyContinue)) {
            $lines.Add($ln)
        }
    }
    $found = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match ('^\s*' + [regex]::Escape($Key) + '\s*=')) {
            $lines[$i] = "$Key = $Value"
            $found = $true
            break
        }
    }
    if (-not $found) { $lines.Add("$Key = $Value") }
    $tmp = $iniPath + ".tmp"
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmp, (($lines -join "`r`n") + "`r`n"), $utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $iniPath -Force
}

function Get-AgilitySdkMinor([string]$DllPath) {
    if (-not (Test-Path -LiteralPath $DllPath -PathType Leaf)) { return $null }
    try {
        $vi = (Get-Item -LiteralPath $DllPath).VersionInfo
        if ($vi.FileMajorPart -eq 1 -and $vi.FileMinorPart -ge 600) {
            return [int]$vi.FileMinorPart
        }
    } catch {}
    return $null
}

function Test-LarpProcessRunning {
    $procs = @(Get-Process -Name "larp", "larp-diag" -ErrorAction SilentlyContinue)
    return ($procs.Count -gt 0)
}

function Get-DirectorySizeBytes([string]$DirPath) {
    if (-not (Test-Path -LiteralPath $DirPath -PathType Container)) { return [int64]0 }
    [int64]$sum = 0
    try {
        Get-ChildItem -LiteralPath $DirPath -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $sum += $_.Length }
    } catch {}
    return $sum
}

function Format-ByteSize([int64]$Bytes) {
    if ($Bytes -ge 1GB) { return ("{0:N2} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N1} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N0} KB" -f ($Bytes / 1KB)) }
    return "$Bytes B"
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

    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, int msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool DestroyIcon(IntPtr hIcon);

    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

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

function Get-PagefileAudit([double]$RamGb) {
    $res = [PSCustomObject]@{
        Status      = "OK"
        Mode        = "Managed"
        Value       = "System Managed"
        Note        = "Windows manages virtual memory automatically."
        NeedsFix    = $false
        BestFreeGb  = -1.0
    }
    try {
        $mm = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management" -ErrorAction SilentlyContinue
        $pfRaw = @()
        if ($mm -and $mm.PagingFiles) {
            $pfRaw = @($mm.PagingFiles | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        if ($pfRaw.Count -eq 0) {
            $res.Status = "FAIL"
            $res.Mode = "None"
            $res.Value = "Disabled (No Pagefile)"
            $res.Note = "No Windows pagefile configured! Shader compilation & world streaming will crash with OOM (error 1455). Click 'Set Pagefile System Managed (Admin)'."
            $res.NeedsFix = $true
            return $res
        }

        $isManaged = $false
        $customMaxMb = 0
        $managedDrives = New-Object System.Collections.Generic.List[string]
        foreach ($entry in $pfRaw) {
            $parts = ($entry.Trim() -split '\s+')
            $pathPart = if ($parts.Count -ge 1) { $parts[0] } else { "" }
            $initMb = if ($parts.Count -ge 2 -and $parts[1] -match '^\d+$') { [int]$parts[1] } else { 0 }
            $maxMb  = if ($parts.Count -ge 3 -and $parts[2] -match '^\d+$') { [int]$parts[2] } else { 0 }
            if ($initMb -eq 0 -and $maxMb -eq 0) {
                $isManaged = $true
                if ($pathPart -match '^([A-Za-z]):') {
                    $d = $Matches[1].ToUpperInvariant()
                    if (-not $managedDrives.Contains($d)) { $managedDrives.Add($d) }
                } elseif ($pathPart -match '^\?:') {
                    if ($mm.ExistingPageFiles) {
                        foreach ($ep in @($mm.ExistingPageFiles)) {
                            $cleanEp = ($ep -replace '^\\\?\?\\', '')
                            if ($cleanEp -match '^([A-Za-z]):') {
                                $d = $Matches[1].ToUpperInvariant()
                                if (-not $managedDrives.Contains($d)) { $managedDrives.Add($d) }
                            }
                        }
                    }
                }
            } else {
                $customMaxMb += [Math]::Max($initMb, $maxMb)
            }
        }

        if ($isManaged) {
            if ($managedDrives.Count -eq 0 -and $env:SystemDrive -match '^([A-Za-z]):') {
                $managedDrives.Add($Matches[1].ToUpperInvariant())
            }
            $bestFree = -1.0
            $drvLabels = @()
            foreach ($dl in $managedDrives) {
                try {
                    $di = New-Object System.IO.DriveInfo($dl)
                    if ($di.IsReady) {
                        $fg = [math]::Round($di.AvailableFreeSpace / 1GB, 1)
                        if ($fg -gt $bestFree) { $bestFree = $fg }
                        $drvLabels += "${dl}: (${fg} GB free)"
                    }
                } catch {}
            }
            $res.BestFreeGb = $bestFree
            $res.Mode = "Managed"
            $res.Value = "System Managed on " + $(if ($drvLabels.Count -gt 0) { $drvLabels -join ", " } else { $env:SystemDrive })
            if ($bestFree -ge 0 -and $bestFree -lt 20.0) {
                $res.Status = "WARN"
                $res.Note = "Less than 20 GB free on the managed pagefile drive - free up space so Windows can grow pagefile.sys during shader compilation."
            } else {
                $res.Status = "PASS"
                $res.Note = "System-managed pagefile with healthy drive headroom."
            }
            return $res
        }

        $ramMb = [int][math]::Round($RamGb * 1024.0)
        $minRecMb = [Math]::Max(16384, (36864 - $ramMb))
        $res.Mode = "Custom"
        $res.Value = ("Custom Max {0:N1} GB ({1} MiB)" -f ($customMaxMb / 1024.0), $customMaxMb)
        if ($customMaxMb -lt $minRecMb) {
            $res.Status = if ($customMaxMb -lt 8192) { "FAIL" } else { "WARN" }
            $res.Note = ("Custom pagefile cap ({0} MiB) is below recommended {1} MiB for {2} GB RAM! Click 'Set Pagefile System Managed (Admin)'." -f $customMaxMb, $minRecMb, $RamGb)
            $res.NeedsFix = $true
        } else {
            $res.Status = "PASS"
            $res.Note = "Custom pagefile size meets recommended commit headroom."
        }
    } catch {}
    return $res
}

function Get-TdrStatus {
    $res = [PSCustomObject]@{
        TdrLevel    = $null
        TdrDelay    = $null
        TdrDdiDelay = $null
        Status      = "OK"
        Value       = "Default (2s)"
        Note        = "Default Windows 2s GPU timeout. Raise to 10s if heavy RT shaders trigger 0x887A0006/0x887A0005 timeouts."
        NeedsRaise  = $true
        IsCustom    = $false
    }
    try {
        $gd = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -ErrorAction SilentlyContinue
        if ($gd) {
            if ($null -ne $gd.TdrLevel) { $res.TdrLevel = [int]$gd.TdrLevel }
            if ($null -ne $gd.TdrDelay) { $res.TdrDelay = [int]$gd.TdrDelay }
            if ($null -ne $gd.TdrDdiDelay) { $res.TdrDdiDelay = [int]$gd.TdrDdiDelay }
        }
        $effDelay = if ($null -ne $res.TdrDelay) { $res.TdrDelay } else { 2 }
        $effDdi = if ($null -ne $res.TdrDdiDelay) { $res.TdrDdiDelay } else { 5 }
        $res.IsCustom = ($null -ne $res.TdrDelay -or $null -ne $res.TdrDdiDelay)
        if ($null -ne $res.TdrLevel -and ($res.TdrLevel -eq 0 -or $res.TdrLevel -eq 1)) {
            $res.Status = "TIP"
            $res.Value = "TdrLevel=$($res.TdrLevel) (Recovery Disabled!)"
            $res.Note = "WARNING: TdrLevel is $($res.TdrLevel), which disables GPU hang recovery and can BSOD on driver hangs."
            $res.NeedsRaise = $false
        } elseif ($effDelay -ge 10) {
            $res.Status = "OK"
            $res.Value = "TdrDelay=${effDelay}s / TdrDdiDelay=${effDdi}s"
            $res.Note = "Roomy GPU timeout configured - prevents false TDR resets during heavy shader/RT spikes."
            $res.NeedsRaise = $false
        } else {
            $res.Status = "INFO"
            $res.Value = "TdrDelay=${effDelay}s / TdrDdiDelay=${effDdi}s (Windows Default)"
            $res.NeedsRaise = $true
        }
    } catch {}
    return $res
}

function Get-ConflictProcesses {
    $overlayNames = @("MSIAfterburner", "RTSS", "obs64", "obs32")
    $remapperNames = @("DS4Windows", "DSX", "reWASD", "reWASDEngine", "x360ce", "JoyToKey", "antimicrox")
    $overlays = @()
    $remappers = @()
    try {
        $running = @(Get-Process -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
        $overlays = @($overlayNames | Where-Object { $running -contains $_ })
        $remappers = @($remapperNames | Where-Object { $running -contains $_ })
    } catch {}
    return [PSCustomObject]@{
        Overlays  = $overlays
        Remappers = $remappers
        HasAny    = ($overlays.Count -gt 0 -or $remappers.Count -gt 0)
    }
}

function Test-ShaderReplaceAudit {
    $srDir = Join-Path $binDir "shader-replace"
    $manifestPath = Join-Path $srDir "shipped-shaders.txt"
    $markerPath = Join-Path $srDir ".shader-pack-version"
    $foreign = New-Object System.Collections.Generic.List[string]
    $hasMarker = (Test-Path -LiteralPath $markerPath -PathType Leaf)
    $hasManifest = (Test-Path -LiteralPath $manifestPath -PathType Leaf)
    if ($hasMarker) { $foreign.Add($markerPath) }
    if ((Test-Path -LiteralPath $srDir -PathType Container) -and $hasManifest) {
        $shipped = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($ln in (Get-Content -LiteralPath $manifestPath -ErrorAction SilentlyContinue)) {
            $t = $ln.Trim().Replace('\', '/')
            if ($t) { [void]$shipped.Add($t) }
        }
        Get-ChildItem -LiteralPath $srDir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in @(".dxil", ".views", ".interface") } |
            ForEach-Object {
                $rel = $_.FullName.Substring($srDir.Length + 1).Replace('\', '/')
                if (-not $shipped.Contains($rel)) { $foreign.Add($_.FullName) }
            }
    }
    return [PSCustomObject]@{
        HasManifest  = $hasManifest
        HasPackMark  = $hasMarker
        ForeignFiles = $foreign.ToArray()
        ForeignCount = $foreign.Count
        IsClean      = ($foreign.Count -eq 0)
    }
}

function Invoke-VerifiedAdminRun {
    <#
    .SYNOPSIS
        TOCTOU-hardened UAC elevation helper (`05-larp-dilih` AdminRun pattern).
        Opens the target executable/script with FileShare.Read before hashing,
        verifies its SHA-256 against installed-builds.json (when known) or rejects
        reparse points, and holds the read-only FileStream lock open until the
        elevated child process starts so no unprivileged process can swap the file
        during the UAC prompt window.
    #>
    param(
        [string]$TargetFilePath = "",
        [string]$ExpectedSha256 = "",
        [Parameter(Mandatory = $true)]
        [string]$FilePath,
        [Parameter(Mandatory = $true)]
        [string]$ArgumentList,
        [string]$WorkingDirectory = "",
        [switch]$Wait
    )
    $lockStream = $null
    try {
        if (-not [string]::IsNullOrWhiteSpace($TargetFilePath)) {
            if (-not (Test-Path -LiteralPath $TargetFilePath -PathType Leaf)) {
                throw "Admin target missing: $TargetFilePath"
            }
            $attr = [System.IO.File]::GetAttributes($TargetFilePath)
            if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Refusing to elevate through symlink/reparse point: $TargetFilePath"
            }
            # Hold FileShare.Read lock across hash check + UAC spawn to prevent TOCTOU swap
            $lockStream = [System.IO.File]::Open(
                $TargetFilePath,
                [System.IO.FileMode]::Open,
                [System.IO.FileAccess]::Read,
                [System.IO.FileShare]::Read
            )
            $sha = [System.Security.Cryptography.SHA256]::Create()
            try {
                $actual = ([System.BitConverter]::ToString($sha.ComputeHash($lockStream)).Replace("-", "").ToLowerInvariant())
            } finally {
                $sha.Dispose()
            }
            $want = $ExpectedSha256.Trim().ToLowerInvariant()
            if ([string]::IsNullOrWhiteSpace($want)) {
                # Cross-check against installed-builds.json exeSha256 for larp.exe / larp-diag.exe if recorded
                $instPath = Join-Path $binDir "installed-builds.json"
                if (Test-Path -LiteralPath $instPath -PathType Leaf) {
                    try {
                        $ib = Get-Content -LiteralPath $instPath -Raw | ConvertFrom-Json
                        $leaf = [System.IO.Path]::GetFileName($TargetFilePath)
                        if ($leaf -ieq "larp.exe" -and $ib.release -and $ib.release.exeSha256) {
                            $want = ([string]$ib.release.exeSha256).Trim().ToLowerInvariant()
                        } elseif ($leaf -ieq "larp-diag.exe" -and $ib.diag -and $ib.diag.exeSha256) {
                            $want = ([string]$ib.diag.exeSha256).Trim().ToLowerInvariant()
                        }
                    } catch {}
                }
            }
            if (-not [string]::IsNullOrWhiteSpace($want) -and $actual -ne $want) {
                throw "Pre-elevation SHA-256 mismatch for '$TargetFilePath'! Expected $want, got $actual."
            }
        }
        $spArgs = @{
            FilePath     = $FilePath
            Verb         = "RunAs"
            ArgumentList = $ArgumentList
            PassThru     = $true
        }
        if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
            $spArgs.WorkingDirectory = $WorkingDirectory
        }
        $proc = Start-Process @spArgs
        if ($Wait -and $proc) { $proc.WaitForExit() }
        return $proc
    } finally {
        if ($lockStream) { try { $lockStream.Dispose() } catch {} }
    }
}

function Invoke-SetPagefileSystemManaged {
    $psCmd = "Set-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'PagingFiles' -Type MultiString -Value (`$env:SystemDrive + '\pagefile.sys 0 0'); Write-Host 'Pagefile set to System Managed on ' + `$env:SystemDrive + '. Reboot Windows for this change to take effect.' -ForegroundColor Green; Start-Sleep -Milliseconds 1200"
    try {
        $proc = Invoke-VerifiedAdminRun -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$psCmd`"" -Wait
        if ($proc) { return ($proc.ExitCode -eq 0) }
    } catch {}
    return $false
}

function Invoke-TdrAction([ValidateSet("raise", "reset")][string]$Mode) {
    $toolExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    $psCmd = ""
    if ($toolExe) {
        $arg = if ($Mode -eq "raise") { "tdr --delay 10" } else { "tdr --reset" }
        $psCmd = "& `"$toolExe`" $arg; Write-Host ''; Start-Sleep -Milliseconds 1200"
    } elseif ($Mode -eq "raise") {
        $psCmd = "`$p = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; `$cur = Get-ItemProperty -LiteralPath `$p -ErrorAction SilentlyContinue; `$d = if (`$cur.TdrDelay -and [int]`$cur.TdrDelay -gt 10) { [int]`$cur.TdrDelay } else { 10 }; `$ddi = if (`$cur.TdrDdiDelay -and [int]`$cur.TdrDdiDelay -gt 10) { [int]`$cur.TdrDdiDelay } else { 10 }; Set-ItemProperty -LiteralPath `$p -Name TdrDelay -Type DWord -Value `$d; Set-ItemProperty -LiteralPath `$p -Name TdrDdiDelay -Type DWord -Value `$ddi; Write-Host 'Raised TdrDelay/TdrDdiDelay to 10s+. Reboot Windows to apply.' -ForegroundColor Green; Start-Sleep -Milliseconds 1200"
    } else {
        $psCmd = "`$p = 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers'; Remove-ItemProperty -LiteralPath `$p -Name TdrDelay -ErrorAction SilentlyContinue; Remove-ItemProperty -LiteralPath `$p -Name TdrDdiDelay -ErrorAction SilentlyContinue; Write-Host 'Reset TdrDelay/TdrDdiDelay to Windows defaults. Reboot Windows to apply.' -ForegroundColor Green; Start-Sleep -Milliseconds 1200"
    }
    try {
        $proc = Invoke-VerifiedAdminRun -TargetFilePath $(if ($toolExe) { $toolExe } else { "" }) -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$psCmd`"" -Wait
        if ($proc) { return ($proc.ExitCode -eq 0) }
    } catch {}
    return $false
}

function Get-WinDevModeStatus {
    $enabled = $false
    try {
        $val = (Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" -Name "AllowDevelopmentWithoutDevLicense" -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense
        if ($null -ne $val -and [int]$val -ne 0) { $enabled = $true }
    } catch {}
    return [PSCustomObject]@{
        Enabled = $enabled
        Status  = if ($enabled) { "OK" } else { "TIP" }
        Value   = if ($enabled) { "Enabled (D3D12 SetBackgroundProcessingMode unlocked)" } else { "Disabled (D3D background threads may contend with CPU)" }
        Note    = if ($enabled) { "Windows Developer Mode lets ButterCreme disable driver background recompilation threads." } else { "Enable Developer Mode (1-click Admin fix below, or Windows Settings > System > For developers) to stop background shader CPU contention." }
    }
}

function Invoke-EnableWinDevMode {
    $toolExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if ($toolExe) {
        $psCmd = "& `"$toolExe`" windows-dev-mode; Write-Host ''; Start-Sleep -Milliseconds 1200"
    } else {
        $psCmd = "`$p = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'; if (-not (Test-Path `$p)) { New-Item -Path `$p -Force | Out-Null }; Set-ItemProperty -LiteralPath `$p -Name 'AllowDevelopmentWithoutDevLicense' -Type DWord -Value 1; Write-Host 'Windows Developer Mode enabled. Undo anytime in Windows Settings > System > For developers.' -ForegroundColor Green; Start-Sleep -Milliseconds 1200"
    }
    try {
        $proc = Invoke-VerifiedAdminRun -TargetFilePath $(if ($toolExe) { $toolExe } else { "" }) -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$psCmd`"" -Wait
        if ($proc) { return ($proc.ExitCode -eq 0) }
    } catch {}
    return $false
}

function Get-HighPerfGpuStatus {
    $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
    $targets = @()
    if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $targets += $larpExe }
    if (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $targets += $larpDiagExe }
    if ($targets.Count -eq 0) {
        return [PSCustomObject]@{ AllSet = $true; Status = "INFO"; Value = "No build installed yet"; Note = "High-Performance GPU preference will be registered automatically for bin\larp.exe & bin\larp-diag.exe." }
    }
    $missing = @()
    foreach ($t in $targets) {
        $cur = $null
        try { $cur = (Get-ItemProperty -LiteralPath $regPath -Name $t -ErrorAction SilentlyContinue).$t } catch {}
        if ($cur -ne "GpuPreference=2;") { $missing += ([System.IO.Path]::GetFileName($t)) }
    }
    $ok = ($missing.Count -eq 0)
    return [PSCustomObject]@{
        AllSet = $ok
        Status = if ($ok) { "OK" } else { "TIP" }
        Value  = if ($ok) { "Registered for " + (($targets | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join " + ") } else { "Not yet set for: " + ($missing -join ", ") }
        Note   = if ($ok) { "Windows Graphics Settings pins ButterCreme binaries to your dedicated High-Performance GPU." } else { "Click 'Fix High-Perf GPU' (or leave checkbox enabled) to register both larp.exe & larp-diag.exe." }
    }
}

function Set-HighPerfGpuBothExes {
    try {
        $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path -LiteralPath $regPath)) { New-Item -Path $regPath -Force | Out-Null }
        $count = 0
        foreach ($cand in @($larpExe, $larpDiagExe)) {
            if (Test-Path -LiteralPath $cand -PathType Leaf) {
                Set-ItemProperty -LiteralPath $regPath -Name $cand -Value "GpuPreference=2;" -Type String
                $count++
            }
        }
        return ($count -gt 0)
    } catch { return $false }
}

function Get-BatteryPowerStatus {
    $onBattery = $false
    $pct = 100
    try {
        $bat = @(Get-CimInstance -ClassName "Win32_Battery" -ErrorAction SilentlyContinue)
        if ($bat.Count -gt 0) {
            if ($bat[0].BatteryStatus -eq 1) { $onBattery = $true }
            if ($null -ne $bat[0].EstimatedChargeRemaining) { $pct = [int]$bat[0].EstimatedChargeRemaining }
        }
    } catch {}
    return [PSCustomObject]@{
        OnBattery = $onBattery
        Percent   = $pct
        Status    = if ($onBattery) { "TIP" } else { "OK" }
        Value     = if ($onBattery) { "Running on Battery ($pct%)" } else { "AC Power / Desktop" }
        Note      = if ($onBattery) { "Plug in AC power! Gaming laptops heavily throttle GPU/CPU TDP on battery." } else { "No battery throttling detected." }
    }
}

function Test-SafeDataDir([string]$PathToCheck) {
    if ([string]::IsNullOrWhiteSpace($PathToCheck)) { return $false }
    $norm = Normalize-FolderPath $PathToCheck
    $leaf = [System.IO.Path]::GetFileName($norm)
    if ($leaf -ieq "7952987A" -or $leaf -ieq "saves") { return $false }
    return $true
}

function Import-F10SyncChanges {
    $syncFile = Join-Path $rootDir "data\f10-sync.json"
    if (-not (Test-Path -LiteralPath $syncFile -PathType Leaf)) { return 0 }
    if ($script:selectedPreset -eq "ingame") {
        # In-game menu mode uses larp's own settings.ini + menu.ini directly; never trap F10 changes as Launcher locks.
        Remove-Item -LiteralPath $syncFile -Force -ErrorAction SilentlyContinue
        return 0
    }
    $applied = 0
    try {
        $j = Get-Content -LiteralPath $syncFile -Raw | ConvertFrom-Json
        if ($j -and $j.changes -and $script:prefs) {
            $ch = $j.changes
            foreach ($prop in $ch.PSObject.Properties) {
                $k = [string]$prop.Name
                $v = [string]$prop.Value
                switch ($k) {
                    "resolution" {
                        if ($v -eq "" -or $v -eq "default") { $script:prefs.resolution = "default"; $applied++ }
                        elseif ($v -match '^\d+x\d+$') { $script:prefs.resolution = $v; $applied++ }
                    }
                    "fov_third_on_foot" {
                        if ($v -match '^\d+$') { $script:prefs.fov = [int]$v; $applied++ }
                    }
                    "draw_scale" {
                        if ($v -match '^(\d+)%?$') { $script:prefs.drawScale = [Math]::Max(50, [Math]::Min(200, [int]$Matches[1])); $applied++ }
                    }
                    "crowd_density" {
                        if ($v -match '^(\d+)%?$') { $script:prefs.crowdDensity = [Math]::Max(0, [Math]::Min(150, [int]$Matches[1])); $applied++ }
                    }
                    "traffic_density" {
                        if ($v -match '^(\d+)%?$') { $script:prefs.trafficDensity = [Math]::Max(0, [Math]::Min(150, [int]$Matches[1])); $applied++ }
                    }
                    "texture_cache" {
                        if ($v -eq "" -or $v -eq "default" -or $v -eq "auto") { $script:prefs.keptMipsMb = "auto"; $applied++ }
                        elseif ($v -match '^(\d+)') { $script:prefs.keptMipsMb = $Matches[1]; $applied++ }
                    }
                    "mfg_unlocker" {
                        $script:prefs.enableMfgUnlocker = ($v -in @("1", "on", "true"))
                        $applied++
                    }
                    "perf_overlay" {
                        $on = ($v -in @("1", "on", "true"))
                        $script:prefs.perfOverlay = $on
                        if ($chkOverlay) { $chkOverlay.Checked = $on }
                        $applied++
                    }
                }
            }
            if ($applied -gt 0) {
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $script:prefs.perfOverlay $script:prefs.setHighPerfGpu
            }
        }
    } catch {}
    Remove-Item -LiteralPath $syncFile -Force -ErrorAction SilentlyContinue
    return $applied
}

function Get-HardwareAutoProfile($GpuInfo) {
    $isAmd = ($GpuInfo -and -not $GpuInfo.IsNvidia -and $GpuInfo.Name -match 'AMD|Radeon')
    $isStrixHalo = ($isAmd -and $GpuInfo.Name -match '8060S|8050S|8040S|Strix Halo|DEV_1586')
    $vram = if ($GpuInfo) { [double]$GpuInfo.VramGb } else { 0.0 }
    if ($isStrixHalo) {
        return [PSCustomObject]@{
            Preset        = "seriesx"
            Compact8GbAmd = $false
            Compact6Gb    = $false
            Note          = "Recommended for AMD Strix Halo APU (UMA unified memory): Standard Series X with UMA engine enabled."
        }
    }
    if ($vram -gt 0 -and $vram -le 6.5) {
        return [PSCustomObject]@{
            Preset        = "maxfps"
            Compact8GbAmd = $isAmd
            Compact6Gb    = $true
            Note          = "Recommended for <=6 GB GPU: Max FPS + RT Minimize Memory + Auto DLSS Preset (Anti-Lag 2 OFF)."
        }
    }
    if ($isAmd -and $vram -gt 0 -and $vram -le 8.5) {
        return [PSCustomObject]@{
            Preset        = "maxfps"
            Compact8GbAmd = $true
            Compact6Gb    = $false
            Note          = "Recommended for <=8 GB AMD GPU: Compact 1080p FSR Performance, Reduced RT, Texture Drop 1, Anti-Lag 2 OFF."
        }
    }
    if ($vram -gt 0 -and $vram -lt 10.0) {
        return [PSCustomObject]@{
            Preset        = "maxfps"
            Compact8GbAmd = $false
            Compact6Gb    = $false
            Note          = "Recommended for <=8 GB VRAM GPU: Max FPS (Series S) with Anti-Lag 2 OFF."
        }
    }
    if ($vram -ge 16.0) {
        return [PSCustomObject]@{
            Preset        = "maxsettings"
            Compact8GbAmd = $false
            Compact6Gb    = $false
            Note          = "Recommended for 16+ GB VRAM GPU: Max Settings (1440p->4K Full RT), Anti-Lag 2 OFF."
        }
    }
    return [PSCustomObject]@{
        Preset        = "seriesx"
        Compact8GbAmd = $false
        Compact6Gb    = $false
        Note          = "Recommended balanced profile: Standard Series X, Anti-Lag 2 OFF."
    }
}

function Invoke-PrecompileShaders([string]$SelectedGameDir, [switch]$AllPipelines) {
    $toolExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if (-not $toolExe) { return $false }
    $gameExe = Join-Path (Normalize-FolderPath $SelectedGameDir) "game_scarlett_master.exe"
    $modeFlag = if ($AllPipelines) { "--progress" } else { "--used-only --progress" }
    $dataDir = Join-Path $rootDir "data"
    $cacheDir = Join-Path $rootDir "cache"
    $srDir = Join-Path $binDir "shader-replace"
    $dxcPath = Join-Path $binDir "dxcompiler.dll"
    $psCmd = @"
`$env:LARP_GAME_DIR = '$($SelectedGameDir.Replace("'", "''"))'
`$env:LARP_DATA_DIR = '$($dataDir.Replace("'", "''"))'
`$env:LARP_CACHE_DIR = '$($cacheDir.Replace("'", "''"))'
`$env:LARP_SHADER_REPLACE = '$($srDir.Replace("'", "''"))'
if (Test-Path -LiteralPath '$($dxcPath.Replace("'", "''"))') { `$env:LARP_DXC_DLL = '$($dxcPath.Replace("'", "''"))' }
Write-Host '=== ButterCreme FullNative Offline Pipeline Precompiler ===' -ForegroundColor Cyan
& '$($toolExe.Replace("'", "''"))' precompile '$($gameExe.Replace("'", "''"))' $modeFlag
Write-Host ''
Read-Host 'Precompilation finished. Press Enter to close'
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psCmd))
    Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $enc) -WorkingDirectory $rootDir | Out-Null
    return $true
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

    # 7. Pagefile, TDR, Conflicting Processes, Foreign Shader-Replace Audit
    $pagefile = Get-PagefileAudit $ramGb
    $tdr = Get-TdrStatus
    $conflicts = Get-ConflictProcesses
    $shaderAudit = Test-ShaderReplaceAudit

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
        },
        [PSCustomObject]@{
            Name   = "Windows Pagefile (Virtual Memory)"
            Status = $pagefile.Status
            Value  = $pagefile.Value
            Note   = $pagefile.Note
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

    $devMode = Get-WinDevModeStatus
    $highPerfGpu = Get-HighPerfGpuStatus
    $batPower = Get-BatteryPowerStatus
    $hdrActive = $false
    try {
        $monKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\VideoSettings"
        if (Test-Path -LiteralPath $monKey) {
            $vProp = Get-ItemProperty -LiteralPath $monKey -ErrorAction SilentlyContinue
            if ($vProp -and $vProp.EnableHDRForPlayback -eq 1) { $hdrActive = $true }
        }
    } catch {}

    $perfItems = @(
        [PSCustomObject]@{
            Name   = "Windows Developer Mode (BG Shaders)"
            Status = $devMode.Status
            Value  = $devMode.Value
            Note   = $devMode.Note
        },
        [PSCustomObject]@{
            Name   = "High-Performance GPU Preference"
            Status = $highPerfGpu.Status
            Value  = $highPerfGpu.Value
            Note   = $highPerfGpu.Note
        },
        [PSCustomObject]@{
            Name   = "Power Source (AC / Battery)"
            Status = $batPower.Status
            Value  = $batPower.Value
            Note   = $batPower.Note
        },
        [PSCustomObject]@{
            Name   = "HDR & Driver VSync Override"
            Status = "INFO"
            Value  = if ($hdrActive) { "Windows HDR detected (enable HDR10 in F10 > Display)" } else { "SDR active (keep driver VSync = Application Controlled)" }
            Note   = "Forced driver VSync or frame caps can conflict with frame generation pacing; keep Anti-Lag 2 OFF for best stability."
        },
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
        },
        [PSCustomObject]@{
            Name   = "GPU Timeout (Windows TDR)"
            Status = $tdr.Status
            Value  = $tdr.Value
            Note   = $tdr.Note
        },
        [PSCustomObject]@{
            Name   = "Overlays & Controller Remappers"
            Status = if ($conflicts.HasAny) { "TIP" } else { "OK" }
            Value  = if ($conflicts.HasAny) { (@($conflicts.Overlays + $conflicts.Remappers) -join ", ") } else { "None detected" }
            Note   = if ($conflicts.HasAny) { "Active overlay/remapper process(es) can cause DX12 hook crashes or duplicate controller inputs. Close them if you hit issues." } else { "No conflicting overlays (Afterburner/RTSS/OBS) or remappers (DS4Windows/reWASD) running." }
        },
        [PSCustomObject]@{
            Name   = "Replacement Shaders Integrity"
            Status = if (-not $shaderAudit.IsClean) { "TIP" } elseif ($shaderAudit.HasManifest) { "OK" } else { "INFO" }
            Value  = if (-not $shaderAudit.IsClean) { "$($shaderAudit.ForeignCount) foreign file(s) in bin\shader-replace\" } elseif ($shaderAudit.HasManifest) { "Clean (matches shipped manifest)" } else { "Local / unverified manifest" }
            Note   = if (-not $shaderAudit.IsClean) { "Foreign or third-party shader pack files detected! Use 'Remove Foreign Shaders' below to avoid visual glitches/crashes." } else { "bin\shader-replace\ contains only official ButterCreme replacement shaders." }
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
    if ($pagefile.Status -eq "FAIL") { $reqBadgeParts += "[FAIL] Pagefile" } elseif ($pagefile.Status -eq "WARN") { $reqBadgeParts += "[WARN] Pagefile" }
    $perfBadgeParts = @(
        ($(if ($rebarState -eq "ON") { "[ON]" } elseif ($rebarState -eq "OFF") { "[OFF]" } else { "[?]" }) + " ReBAR" + $(if ($rebarState -eq "ON" -and $barGb -ge 1) { " ($([int][math]::Round($barGb))GB)" } else { "" })),
        ($(if ($hagsOn) { "[ON]" } else { "[OFF]" }) + " HAGS"),
        ($(if ($cacheStore.IsNvme) { "[OK] NVMe" } elseif ($cacheStore.IsSsd) { "[OK] SSD" } elseif ($cacheStore.IsHdd) { "[SLOW] HDD" } else { "[?] Disk" })),
        ($(if ($buildNum -ge 26100) { "[OK] GPU_UPLOAD" } elseif ($buildNum -ge 22621) { "[OK] IoRing" } else { "[Win10]" })),
        ($(if ($hasAvx512) { "[ON] AVX-512" } else { "${threads}T CPU" }))
    )
    if (-not $devMode.Enabled) { $perfBadgeParts += "[TIP] DevMode Off" }
    if ($batPower.OnBattery) { $perfBadgeParts += "[WARN] Battery" }
    if ($xmpSlow) { $perfBadgeParts += "[SLOW] XMP Off" }
    if ($powerSaver) { $perfBadgeParts += "[TIP] Power Saver" }
    if ($conflicts.HasAny) { $perfBadgeParts += "[TIP] Overlay" }
    if (-not $shaderAudit.IsClean) { $perfBadgeParts += "[WARN] Foreign Shaders" }

    return [PSCustomObject]@{
        ReqItems       = $reqItems
        PerfItems      = $perfItems
        ReqFailed      = $reqFailed
        PerfTips       = $perfTips
        AllReqsOk      = ($reqFailed.Count -eq 0)
        ReqSummary     = "REQ:   " + ($reqBadgeParts -join "  ")
        PerfSummary    = "BOOST: " + ($perfBadgeParts -join "  ")
        RebarState     = $rebarState
        CpuIsaOk       = $cpuIsaOk
        MissingIsa     = $missingIsa
        Pagefile       = $pagefile
        Tdr            = $tdr
        Conflicts      = $conflicts
        ShaderAudit    = $shaderAudit
        DevMode        = $devMode
        HighPerfGpu    = $highPerfGpu
        Battery        = $batPower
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
    $dxCacheIsolated = $false
    if ($isNvidia) {
        $heapOk = $false
        $probeExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
        $heapLabel = if ($probeExe) { "Needs Setup (default 512 MiB)" } else { "Download Game Build first to check" }
        if ($probeExe) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                $outText = ((& $probeExe nv-profile 2>&1) | ForEach-Object { $_.ToString() }) -join "`n"
                if ($outText -match '(?i)dxcache.*(isolated|unlimited|custom)') {
                    $dxCacheIsolated = $true
                }
                if ($outText -match '(\d+)\s*MiB') {
                    $mb = [int]$Matches[1]
                    if ($mb -ge 1024) {
                        $heapOk = $true
                        $heapLabel = "Shader Heap OK ($mb MiB" + $(if ($dxCacheIsolated) { " + DXCache)" } else { ")" })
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
        IsNvidia        = $isNvidia
        Name            = $gpuName
        VramGb          = $vramGb
        RecHeapMb       = $recHeapMb
        HeapOk          = $heapOk
        HeapLabel       = $heapLabel
        DxCacheIsolated = $dxCacheIsolated
    }
}

function Test-RuntimeDlls([bool]$IsNvidia) {
    $d3dCorePath = Join-Path $binDir "D3D12\D3D12Core.dll"
    $d3dMinor = Get-AgilitySdkMinor $d3dCorePath
    $d3dExists = (Test-Path -LiteralPath $d3dCorePath -PathType Leaf)
    $d3dStale = ($d3dExists -and ($null -eq $d3dMinor -or $d3dMinor -lt 620))
    $hasD3D12 = ($d3dExists -and -not $d3dStale)
    $hasDxc   = (Test-Path -LiteralPath (Join-Path $binDir "dxcompiler.dll") -PathType Leaf)
    $hasDlss  = (Test-Path -LiteralPath (Join-Path $binDir "dlss\nvngx_dlss.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "dlss\nvngx_dlssg.dll") -PathType Leaf)
    $hasDlssRr = (Test-Path -LiteralPath (Join-Path $binDir "dlss\nvngx_dlssd.dll") -PathType Leaf)
    $hasFsr   = (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_loader_dx12.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_upscaler_dx12.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_framegeneration_dx12.dll") -PathType Leaf)
    $hasFsrRr = (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_denoiser_dx12.dll") -PathType Leaf)
    $hasMfg   = (Test-Path -LiteralPath (Join-Path $binDir "mfg\MFGUnlocker.dll") -PathType Leaf)

    $d3dStaleMsg = if ($d3dStale) {
        if ($null -ne $d3dMinor) { "STALE (1.$d3dMinor < 1.620)" } else { "STALE (< 1.620)" }
    } else { "" }

    $packs = @(
        [PSCustomObject]@{
            Id           = "d3d12"
            Name         = if ($d3dStale) { "D3D12 Agility SDK 1.620.2 ($d3dStaleMsg)" } else { "D3D12 Agility SDK 1.620.2" }
            Files        = "bin\D3D12\D3D12Core.dll"
            Source       = "Official Microsoft NuGet (api.nuget.org)"
            SizeHint     = "~33 MB download"
            Present      = $hasD3D12
            Stale        = $d3dStale
            StaleMessage = $d3dStaleMsg
            Required     = $true
        },
        [PSCustomObject]@{
            Id           = "dxc"
            Name         = "DXC Shader Optimizer (Phase 2 -O3)"
            Files        = "bin\dxcompiler.dll + dxil.dll"
            Source       = "Official Microsoft DirectXShaderCompiler GitHub"
            SizeHint     = "~31 MB download"
            Present      = $hasDxc
            Stale        = $false
            StaleMessage = ""
            Required     = $true
        },
        [PSCustomObject]@{
            Id           = "dlss"
            Name         = if ($hasDlss -and -not $hasDlssRr) { "NVIDIA DLSS + FG (missing Ray Recon nvngx_dlssd.dll)" } else { "NVIDIA DLSS, Frame Gen & Ray Reconstruction" }
            Files        = "bin\dlss\nvngx_dlss.dll + nvngx_dlssg.dll + nvngx_dlssd.dll"
            Source       = "Official NVIDIA/DLSS GitHub"
            SizeHint     = "~115 MB download"
            Present      = ($hasDlss -and $hasDlssRr)
            Stale        = ($hasDlss -and -not $hasDlssRr)
            StaleMessage = if ($hasDlss -and -not $hasDlssRr) { "Missing nvngx_dlssd.dll (Ray Reconstruction)" } else { "" }
            Required     = $IsNvidia
        },
        [PSCustomObject]@{
            Id           = "fsr"
            Name         = if ($hasFsr -and -not $hasFsrRr) { "AMD FidelityFX FSR + FG (missing Ray Regen denoiser)" } else { "AMD FidelityFX FSR 3.1/4, Frame Gen & Ray Regen" }
            Files        = "bin\fsr\amd_fidelityfx_{loader,upscaler,fg,denoiser}_dx12.dll"
            Source       = "Official AMD GPUOpen FidelityFX-SDK GitHub"
            SizeHint     = "~95 MB download"
            Present      = ($hasFsr -and $hasFsrRr)
            Stale        = ($hasFsr -and -not $hasFsrRr)
            StaleMessage = if ($hasFsr -and -not $hasFsrRr) { "Missing amd_fidelityfx_denoiser_dx12.dll (FSR-RR)" } else { "" }
            Required     = (-not $IsNvidia)
        }
    )

    $missingReq = @($packs | Where-Object { $_.Required -and -not $_.Present })
    $missingAny = @($packs | Where-Object { -not $_.Present })
    $hasUpscaler = ($hasDlss -or $hasFsr)

    return [PSCustomObject]@{
        Packs           = $packs
        HasD3D12        = $hasD3D12
        D3D12Stale      = $d3dStale
        D3D12StaleMsg   = $d3dStaleMsg
        HasDxc          = $hasDxc
        HasDlss         = $hasDlss
        HasFsr          = $hasFsr
        HasMfg          = $hasMfg
        HasUpscaler     = $hasUpscaler
        MissingRequired = $missingReq
        MissingAny      = $missingAny
        AllRequiredOk   = ($missingReq.Count -eq 0)
    }
}

function Find-LocalDlssGames([string]$ExtraRoot = "") {
    $roots = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($ExtraRoot) -and (Test-Path -LiteralPath $ExtraRoot -PathType Container)) {
        $roots.Add((Normalize-FolderPath $ExtraRoot))
    } else {
        # Discover Steam libraries via Registry + libraryfolders.vdf
        $steamCandidates = New-Object System.Collections.Generic.List[string]
        foreach ($rk in @("HKCU:\Software\Valve\Steam", "HKLM:\SOFTWARE\WOW6432Node\Valve\Steam", "HKLM:\SOFTWARE\Valve\Steam")) {
            try {
                $p = (Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue).SteamPath
                if (-not $p) { $p = (Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue).InstallPath }
                if ($p) {
                    $norm = Normalize-FolderPath ($p -replace '/', '\')
                    if ((Test-Path -LiteralPath $norm -PathType Container) -and -not $steamCandidates.Contains($norm)) {
                        $steamCandidates.Add($norm)
                    }
                }
            } catch {}
        }
        foreach ($sp in $steamCandidates) {
            $common = Join-Path $sp "steamapps\common"
            if ((Test-Path -LiteralPath $common -PathType Container) -and -not $roots.Contains($common)) { $roots.Add($common) }
            $vdf = Join-Path $sp "steamapps\libraryfolders.vdf"
            if (Test-Path -LiteralPath $vdf -PathType Leaf) {
                try {
                    $raw = Get-Content -LiteralPath $vdf -Raw -ErrorAction SilentlyContinue
                    foreach ($m in [regex]::Matches($raw, '"path"\s+"([^"]+)"')) {
                        $lib = Normalize-FolderPath ($m.Groups[1].Value -replace '\\\\', '\')
                        $libCommon = Join-Path $lib "steamapps\common"
                        if ((Test-Path -LiteralPath $libCommon -PathType Container) -and -not $roots.Contains($libCommon)) {
                            $roots.Add($libCommon)
                        }
                    }
                } catch {}
            }
        }
    }

    $targets = @("nvngx_dlss.dll", "nvngx_dlssd.dll", "nvngx_dlssg.dll")
    $bestByName = @{}
    $maxDepth = 6
    $maxDirsVisited = 3000
    $visited = 0

    foreach ($r in $roots) {
        $queue = New-Object System.Collections.Queue
        $queue.Enqueue(@($r, 0))
        while ($queue.Count -gt 0 -and $visited -lt $maxDirsVisited) {
            $item = $queue.Dequeue()
            $curDir = [string]$item[0]
            $depth = [int]$item[1]
            $visited++
            try {
                $di = New-Object System.IO.DirectoryInfo($curDir)
                if (($di.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                foreach ($t in $targets) {
                    $fp = Join-Path $curDir $t
                    if (Test-Path -LiteralPath $fp -PathType Leaf) {
                        try {
                            $fi = Get-Item -LiteralPath $fp -ErrorAction Stop
                            if (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                            $sig = Get-AuthenticodeSignature -LiteralPath $fp -ErrorAction SilentlyContinue
                            if ($sig -and $sig.Status -eq 'Valid' -and $sig.SignerCertificate -and $sig.SignerCertificate.Subject -match 'NVIDIA') {
                                $fvi = $fi.VersionInfo
                                $ver = try { [version]"$($fvi.FileMajorPart).$($fvi.FileMinorPart).$($fvi.FileBuildPart).$($fvi.FilePrivatePart)" } catch { [version]"0.0.0.0" }
                                if (-not $bestByName.ContainsKey($t) -or $ver -gt $bestByName[$t].Version) {
                                    $bestByName[$t] = [PSCustomObject]@{
                                        Name    = $t
                                        Path    = $fp
                                        Version = $ver
                                        VerText = $ver.ToString()
                                        SizeMb  = [math]::Round($fi.Length / 1MB, 1)
                                    }
                                }
                            }
                        } catch {}
                    }
                }
                if ($depth -lt $maxDepth) {
                    foreach ($sub in $di.GetDirectories()) {
                        if (($sub.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
                            $queue.Enqueue(@($sub.FullName, ($depth + 1)))
                        }
                    }
                }
            } catch {}
        }
    }
    return $bestByName
}

function Import-LocalDlssDlls($FoundMap) {
    $copied = New-Object System.Collections.Generic.List[string]
    if (-not $FoundMap -or $FoundMap.Count -eq 0) { return @() }
    foreach ($k in $FoundMap.Keys) {
        $entry = $FoundMap[$k]
        $dst = Join-Path $binDir $entry.Name
        try {
            Copy-Item -LiteralPath $entry.Path -Destination $dst -Force -ErrorAction Stop
            $copied.Add("$($entry.Name) (v$($entry.VerText))")
        } catch {}
    }
    return $copied.ToArray()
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

function Invoke-NvidiaHeapFix([int]$TargetMb, [switch]$IsolateDxCache) {
    $fixExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if (-not $fixExe) { return $false }
    $cacheDir = Join-Path $rootDir "cache"
    $nvArgs = "nv-profile --mb $TargetMb"
    if ($IsolateDxCache) {
        $nvArgs += " --isolate-dxcache --dxcache-mb unlimited"
    }
    if ((Test-Path -LiteralPath $larpDiagExe -PathType Leaf) -and -not $fixExe.EndsWith("larp-diag.exe", [System.StringComparison]::OrdinalIgnoreCase)) {
        $nvArgs += " --exe larp-diag.exe"
    }
    $psCmd = "`$env:LARP_CACHE_DIR = `"$cacheDir`"; & `"$fixExe`" $nvArgs; Write-Host ''; Write-Host 'Updated NVIDIA profile status:'; & `"$fixExe`" nv-profile; Write-Host ''; Start-Sleep -Milliseconds 1000"
    try {
        [void](Invoke-VerifiedAdminRun -TargetFilePath $fixExe -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$psCmd`"" -Wait)
        return $true
    } catch {
        return $false
    }
}

function Start-SelectedGame(
    [string]$SelectedPreset,
    [string]$SelectedPipelineMode,
    [string]$SelectedGameDir,
    [bool]$PerfOverlay,
    [bool]$SetHighPerfGpu,
    [string]$SelectedChannel = "release",
    [switch]$PassThru
) {
    Save-GameDir $SelectedGameDir
    Save-Prefs $SelectedPreset $SelectedPipelineMode $PerfOverlay $SetHighPerfGpu
    $p = if ($script:prefs) { $script:prefs } else { Load-Prefs }
    $themeChoice = if ($p.PSObject.Properties['overlayTheme'] -and $p.overlayTheme) { [string]$p.overlayTheme } else { "buttercreme" }
    if ($NoLaunch) {
        Write-Host "NO-LAUNCH DRY RUN: Channel=$SelectedChannel | Preset=$SelectedPreset | PipelineMode=$SelectedPipelineMode | GameDir=$SelectedGameDir | PerfOverlay=$PerfOverlay | HighPerfGpu=$SetHighPerfGpu | Theme=$themeChoice | Res=$($p.resolution) | KeptMips=$($p.keptMipsMb) | Draw=$($p.drawScale) | Crowd=$($p.crowdDensity) | Traffic=$($p.trafficDensity) | FOV=$($p.fov) | Ultimate=$($p.ultimateEdition)"
        return $null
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
    if ($SetHighPerfGpu) { $argList += "-SetHighPerfGpu" }
    if ($SelectedPreset -eq "ingame") {
        $argList += "-NoLauncherSync"
        if ($themeChoice -and $themeChoice -notin @("default", "ingame")) {
            $argList += @("-OverlayTheme", "`"$themeChoice`"")
        }
    } else {
        if ($p.resolution -and $p.resolution -ne "default") { $argList += @("-Resolution", "`"$($p.resolution)`"") }
        if ($p.keptMipsMb -and $p.keptMipsMb -ne "auto") { $argList += @("-KeptMipsMb", "`"$($p.keptMipsMb)`"") }
        if ($p.drawScale -ne 100) { $argList += @("-DrawScale", "$($p.drawScale)") }
        if ($p.crowdDensity -ne 100) { $argList += @("-CrowdDensity", "$($p.crowdDensity)") }
        if ($p.trafficDensity -ne 100) { $argList += @("-TrafficDensity", "$($p.trafficDensity)") }
        if ($p.fov -ge 45 -and $p.fov -le 120) { $argList += @("-Fov", "$($p.fov)") }
        if ($p.streamBudgetMb -gt 0) { $argList += @("-StreamBudgetMb", "$($p.streamBudgetMb)") }
        if ($p.compact8GbAmd) { $argList += "-Compact8GbAmd" }
        if ($p.PSObject.Properties['compact6Gb'] -and $p.compact6Gb) { $argList += "-Compact6Gb" }
        if ($themeChoice -and $themeChoice -notin @("default", "ingame")) {
            $argList += @("-OverlayTheme", "`"$themeChoice`"")
        }
    }
    if ($p.ultimateEdition) { $argList += "-UltimateEdition" }
    if ($p.enableMfgUnlocker) { $argList += "-EnableMfgUnlocker" }
    if (-not [string]::IsNullOrWhiteSpace($p.savesDir) -and (Test-SafeDataDir $p.savesDir)) {
        $argList += @("-SavesDir", "`"$($p.savesDir)`"")
    }

    if ($PassThru) {
        return (Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -WorkingDirectory $rootDir -PassThru)
    }
    Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -WorkingDirectory $rootDir
    return $null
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
        Write-Host "DRY-RUN OK: Preset=$Preset | PipelineMode=$activePipe | GameDir=$($chk.Path) | Theme=$($prefs.overlayTheme) | AllRequiredDllsOk=$($dlls.AllRequiredOk)"
        exit 0
    }
    & $runGameScript -Preset $Preset -PipelineMode $activePipe -GameDir $chk.Path -PerfOverlay $(if ($prefs.perfOverlay) { 1 } else { 0 }) -SetHighPerfGpu:$prefs.setHighPerfGpu -OverlayTheme $prefs.overlayTheme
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
        Write-Host "======================================================================" -ForegroundColor Yellow
        Write-Host "  ButterCreme FullNative Launcher ($buildCommit)" -ForegroundColor Yellow
        Write-Host "======================================================================" -ForegroundColor Yellow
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
        Write-Host "    [2] Balanced (1440p)          (Series X | 1440p 0.58x Balanced | 60 FPS cap)"
        Write-Host "    [3] Standard Series S         (Series S | Lighter RT/GI/shadows | Auto DLSS/FSR)"
        Write-Host "    [4] Standard Series X         (Series X | Standard console defaults)"
        Write-Host "    [5] Max Settings (1440p->4K)  (Series X | 1440p upscaled to 4K | Full RT & Ultra)"
        Write-Host "    [6] Use In-Game Menu          (Unlocked F10 | Remembers all F10 choices & reboots)"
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
            "2" { "balanced" }
            "3" { "seriess" }
            "4" { "seriesx" }
            "5" { "maxsettings" }
            "6" { "ingame" }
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
            & $runGameScript -Preset $chosenPreset -PipelineMode $textPipe -GameDir $chk.Path -PerfOverlay $(if ($prefs.perfOverlay) { 1 } else { 0 }) -SetHighPerfGpu:$prefs.setHighPerfGpu -OverlayTheme $prefs.overlayTheme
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

# Official ButterCreme Brand Palette (Dark Espresso + Whipped Buttercreme Gold + Berry Frosting Rose)
$colBg        = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C Dark Espresso
$colCard      = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512 Mocha Roast
$colCardSel   = [System.Drawing.Color]::FromArgb(48, 36, 29)     # #30241D Warm Selected Cocoa
$colBorder    = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129 Toasted Cocoa
$colBorderHi  = [System.Drawing.Color]::FromArgb(102, 81, 66)    # #665142 Caramel Edge
$colAccent    = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A Whipped Buttercreme Gold (Main)
$colAccent2   = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C Berry Frosting Rose (Accent)
$colAccentFg  = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C Deep Espresso Ink (on Gold)
$colBtnSec    = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19 Cocoa Velvet
$colBtnBlue   = [System.Drawing.Color]::FromArgb(64, 46, 35)     # #402E23 Caramel Mocha (Secondary CTA)
$colLaunch    = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A Buttercreme Gold CTA
$colLaunchHov = [System.Drawing.Color]::FromArgb(255, 222, 158)  # #FFDE9E Vanilla Cream Hover
$colWarnCard  = [System.Drawing.Color]::FromArgb(46, 35, 20)     # #2E2314 Warm Amber Card
$colWarnBg    = [System.Drawing.Color]::FromArgb(66, 48, 22)     # #423016
$colWarnFg    = [System.Drawing.Color]::FromArgb(245, 185, 66)   # #F5B942 Salted Caramel
$colErrCard   = [System.Drawing.Color]::FromArgb(48, 22, 28)     # #30161C Dark Cherry Card
$colErrFg     = [System.Drawing.Color]::FromArgb(242, 109, 125)  # #F26D7D Cherry Glaze
$colOkFg      = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8 Mint Cream
$colText      = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4 Vanilla Frosting
$colMuted     = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6 Warm Oat
$colInputBg   = [System.Drawing.Color]::FromArgb(22, 17, 14)     # #16110E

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

function Enable-DarkTitleBar($WinForm) {
    if (-not ("BcNativeProbe" -as [type])) { return }
    $apply = {
        param($s, $e)
        try {
            $val = 1
            $hr = [BcNativeProbe]::DwmSetWindowAttribute($s.Handle, 20, [ref]$val, 4)
            if ($hr -ne 0) {
                [void][BcNativeProbe]::DwmSetWindowAttribute($s.Handle, 19, [ref]$val, 4)
            }
        } catch {}
    }
    if ($WinForm.IsHandleCreated) {
        & $apply $WinForm $null
    } else {
        $WinForm.Add_HandleCreated($apply)
    }
}

function Set-DoubleBuffered($Ctrl) {
    try {
        $prop = [System.Windows.Forms.Control].GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"NonPublic,Instance")
        if ($prop) { $prop.SetValue($Ctrl, $true, $null) }
    } catch {}
}

function Invoke-LockedRedraw($Ctrl, [scriptblock]$Body) {
    $locked = $false
    try {
        if ($Ctrl -and $Ctrl.IsHandleCreated -and ("BcNativeProbe" -as [type])) {
            [void][BcNativeProbe]::SendMessage($Ctrl.Handle, 0x000B, [IntPtr]::Zero, [IntPtr]::Zero)
            $locked = $true
        }
        if ($Ctrl) { $Ctrl.SuspendLayout() }
        & $Body
    } finally {
        if ($Ctrl) { $Ctrl.ResumeLayout($true) }
        if ($locked) {
            try {
                [void][BcNativeProbe]::SendMessage($Ctrl.Handle, 0x000B, [IntPtr]1, [IntPtr]::Zero)
                $Ctrl.Invalidate($true)
                $Ctrl.Update()
            } catch {}
        }
    }
}

# Anti-aliased GDI+ ButterCreme Cupcake badge renderer (zero external image files)
function Draw-ButterCremeCupcake([System.Drawing.Graphics]$G, [float]$X, [float]$Y, [float]$Size) {
    $prevSmooth = $G.SmoothingMode
    $G.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    try {
        $s = $Size / 36.0
        $bgRect = New-Object System.Drawing.RectangleF(($X + 1.0 * $s), ($Y + 1.0 * $s), (34.0 * $s), (34.0 * $s))
        $bBg = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(27, 21, 18))
        $ringBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $bgRect, $colAccent, $colAccent2, [System.Drawing.Drawing2D.LinearGradientMode]::ForwardDiagonal
        )
        $ringPen = New-Object System.Drawing.Pen($ringBrush, [Math]::Max(1.4, (1.8 * $s)))
        try {
            $G.FillEllipse($bBg, $bgRect)
            $G.DrawEllipse($ringPen, $bgRect)
        } finally {
            $ringPen.Dispose(); $ringBrush.Dispose(); $bBg.Dispose()
        }

        # Fluted cocoa wrapper trapezoid
        $cupPts = [System.Drawing.PointF[]]@(
            (New-Object System.Drawing.PointF(($X + 10.5 * $s), ($Y + 20.0 * $s))),
            (New-Object System.Drawing.PointF(($X + 25.5 * $s), ($Y + 20.0 * $s))),
            (New-Object System.Drawing.PointF(($X + 23.0 * $s), ($Y + 29.5 * $s))),
            (New-Object System.Drawing.PointF(($X + 13.0 * $s), ($Y + 29.5 * $s)))
        )
        $bCup = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(98, 70, 52))
        $pRib = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(148, 108, 82), [Math]::Max(1.0, (1.1 * $s)))
        try {
            $G.FillPolygon($bCup, $cupPts)
            $G.DrawLine($pRib, ($X + 14.0 * $s), ($Y + 21.0 * $s), ($X + 15.2 * $s), ($Y + 28.8 * $s))
            $G.DrawLine($pRib, ($X + 18.0 * $s), ($Y + 21.0 * $s), ($X + 18.0 * $s), ($Y + 28.8 * $s))
            $G.DrawLine($pRib, ($X + 22.0 * $s), ($Y + 21.0 * $s), ($X + 20.8 * $s), ($Y + 28.8 * $s))
        } finally {
            $pRib.Dispose(); $bCup.Dispose()
        }

        # Whipped Buttercreme 3-tier frosting swirls
        $bGold = New-Object System.Drawing.SolidBrush($colAccent)
        $bCream = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(252, 226, 168))
        $bVan = New-Object System.Drawing.SolidBrush($colText)
        try {
            $G.FillEllipse($bGold,  ($X + 8.5 * $s),  ($Y + 14.5 * $s), (19.0 * $s), (7.6 * $s))
            $G.FillEllipse($bCream, ($X + 10.6 * $s), ($Y + 11.2 * $s), (14.8 * $s), (6.4 * $s))
            $G.FillEllipse($bVan,   ($X + 13.2 * $s), ($Y + 8.8 * $s),  (9.6 * $s),  (5.0 * $s))
        } finally {
            $bVan.Dispose(); $bCream.Dispose(); $bGold.Dispose()
        }

        # Glossy Berry Frosting cherry + specular glint + stem
        $bBerry = New-Object System.Drawing.SolidBrush($colAccent2)
        $bSpec = New-Object System.Drawing.SolidBrush($colText)
        $pStem = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(148, 108, 82), [Math]::Max(1.0, (1.1 * $s)))
        try {
            $G.DrawArc($pStem, ($X + 17.8 * $s), ($Y + 3.6 * $s), (6.4 * $s), (6.0 * $s), 185, 95)
            $G.FillEllipse($bBerry, ($X + 15.2 * $s), ($Y + 5.6 * $s), (5.6 * $s), (5.6 * $s))
            $G.FillEllipse($bSpec,  ($X + 16.4 * $s), ($Y + 6.7 * $s), (1.7 * $s), (1.5 * $s))
        } finally {
            $pStem.Dispose(); $bSpec.Dispose(); $bBerry.Dispose()
        }
    } finally {
        $G.SmoothingMode = $prevSmooth
    }
}

$script:CupcakeHIcon = [IntPtr]::Zero
$script:CupcakeIcon = $null
function New-CupcakeWindowIcon {
    try {
        $bmp = New-Object System.Drawing.Bitmap(32, 32, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.Clear([System.Drawing.Color]::Transparent)
            Draw-ButterCremeCupcake $g 0 0 32
        } finally {
            $g.Dispose()
        }
        $hIcon = $bmp.GetHicon()
        $bmp.Dispose()
        $script:CupcakeHIcon = $hIcon
        $script:CupcakeIcon = [System.Drawing.Icon]::FromHandle($hIcon)
        return $script:CupcakeIcon
    } catch {
        return $null
    }
}

$cupcakeWinIcon = New-CupcakeWindowIcon
if ($cupcakeWinIcon) { $form.Icon = $cupcakeWinIcon }

# Cached Format32bppPArgb background decor layer painted only over VisibleClipBounds (zero-flicker)
$script:DecorBmp = $null
$script:DecorKey = ""
function Ensure-FormDecorBitmap([int]$W, [int]$H) {
    if ($W -le 0 -or $H -le 0) { return $null }
    $key = "$W,$H"
    if ($script:DecorBmp -and $script:DecorKey -eq $key) { return $script:DecorBmp }
    if ($script:DecorBmp) { $script:DecorBmp.Dispose(); $script:DecorBmp = $null }
    $bmp = New-Object System.Drawing.Bitmap($W, $H, [System.Drawing.Imaging.PixelFormat]::Format32bppPArgb)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.Clear($colBg)
        $barRect = New-Object System.Drawing.Rectangle(0, 0, $W, 3)
        $barBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $barRect,
            $colAccent,
            $colAccent2,
            [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal
        )
        try { $g.FillRectangle($barBrush, $barRect) } finally { $barBrush.Dispose() }
        Draw-ButterCremeCupcake $g 24 10 36
    } finally {
        $g.Dispose()
    }
    $script:DecorBmp = $bmp
    $script:DecorKey = $key
    return $script:DecorBmp
}

Enable-DarkTitleBar $form
Set-DoubleBuffered $form
$form.Add_Paint({
    param($s, $ev)
    try {
        $bmp = Ensure-FormDecorBitmap $s.ClientSize.Width $s.ClientSize.Height
        if ($bmp) {
            $clip = [System.Drawing.Rectangle]::Ceiling($ev.Graphics.VisibleClipBounds)
            $clip.Intersect((New-Object System.Drawing.Rectangle(0, 0, $bmp.Width, $bmp.Height)))
            if ($clip.Width -gt 0 -and $clip.Height -gt 0) {
                $ev.Graphics.DrawImage($bmp, $clip, $clip, [System.Drawing.GraphicsUnit]::Pixel)
            }
        }
    } catch {}
})
$form.Add_FormClosed({
    if ($script:DecorBmp) { $script:DecorBmp.Dispose(); $script:DecorBmp = $null }
    if ($script:CupcakeIcon) { $script:CupcakeIcon.Dispose(); $script:CupcakeIcon = $null }
    if ($script:CupcakeHIcon -ne [IntPtr]::Zero -and ("BcNativeProbe" -as [type])) {
        try { [void][BcNativeProbe]::DestroyIcon($script:CupcakeHIcon) } catch {}
        $script:CupcakeHIcon = [IntPtr]::Zero
    }
})

# Header (shifted right beside the 36x36 GDI+ Cupcake badge at X=24, Y=10)
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.UseMnemonic = $false
$lblTitle.Text = "ButterCreme FullNative"
$lblTitle.Font = $fontHeader
$lblTitle.ForeColor = $colAccent
$lblTitle.Location = New-Object System.Drawing.Point(68, 8)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$gpuText = $script:gpuInfo.Name
if ($script:gpuInfo.VramGb -gt 0) { $gpuText += (" (" + $script:gpuInfo.VramGb + " GB VRAM)") }
$lblSub = New-Object System.Windows.Forms.Label
$lblSub.UseMnemonic = $false
$lblSub.AutoEllipsis = $true
$lblSub.Text = "Launcher v$($script:launcherCfg.launcherVersion)  |  GPU: $gpuText"
$lblSub.Font = $fontSubHdr
$lblSub.ForeColor = $colMuted
$lblSub.Location = New-Object System.Drawing.Point(70, 36)
$lblSub.Size = New-Object System.Drawing.Size(356, 18)
$form.Controls.Add($lblSub)

$btnSaves = New-Object System.Windows.Forms.Button
$btnSaves.Text = "Saves..."
$btnSaves.Font = $fontSmall
$btnSaves.Location = New-Object System.Drawing.Point(434, 14)
$btnSaves.Size = New-Object System.Drawing.Size(76, 30)
$btnSaves.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSaves.FlatAppearance.BorderColor = $colBorder
$btnSaves.BackColor = $colBtnSec
$btnSaves.ForeColor = $colText
$btnSaves.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnSaves)

$btnFixLogs = New-Object System.Windows.Forms.Button
$btnFixLogs.Text = "Fix / Logs..."
$btnFixLogs.Font = $fontSmall
$btnFixLogs.Location = New-Object System.Drawing.Point(516, 14)
$btnFixLogs.Size = New-Object System.Drawing.Size(98, 30)
$btnFixLogs.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnFixLogs.FlatAppearance.BorderColor = $colBorder
$btnFixLogs.BackColor = $colBtnSec
$btnFixLogs.ForeColor = $colText
$btnFixLogs.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnFixLogs)

$btnLauncherUpd = New-Object System.Windows.Forms.Button
$btnLauncherUpd.Text = "Launcher Update..."
$btnLauncherUpd.Font = $fontSmall
$btnLauncherUpd.Location = New-Object System.Drawing.Point(620, 14)
$btnLauncherUpd.Size = New-Object System.Drawing.Size(136, 30)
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
$lblSysPerf.AutoEllipsis = $true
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
# STEP 4: Scrollable Graphics Preset Cards (6 Presets incl. Unlocked F10 Mode)
# ==============================================================================
$lblPresetHeader = New-Object System.Windows.Forms.Label
$lblPresetHeader.UseMnemonic = $false
$lblPresetHeader.Text = "STEP 4: SELECT GRAPHICS PRESET"
$lblPresetHeader.Font = $fontSecTitle
$lblPresetHeader.ForeColor = $colAccent
$lblPresetHeader.Location = New-Object System.Drawing.Point(24, 394)
$lblPresetHeader.AutoSize = $true
$form.Controls.Add($lblPresetHeader)

$lblPresetScrollHint = New-Object System.Windows.Forms.Label
$lblPresetScrollHint.UseMnemonic = $false
$lblPresetScrollHint.Text = "Scroll for all 6 presets"
$lblPresetScrollHint.Font = $fontSmall
$lblPresetScrollHint.ForeColor = $colMuted
$lblPresetScrollHint.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblPresetScrollHint.Location = New-Object System.Drawing.Point(566, 395)
$lblPresetScrollHint.Size = New-Object System.Drawing.Size(190, 16)
$form.Controls.Add($lblPresetScrollHint)

$savedSettingsIniPath = Join-Path $rootDir "data\7952987A\settings.ini"
$ingameDesc = if (Test-Path -LiteralPath $savedSettingsIniPath -PathType Leaf) {
    "Uses your saved F10 settings & console profile (settings.ini found). Reboot via F10 -> System -> Restart anytime."
} else {
    "Starts on Series X defaults with every F10 option unlocked; press F10 in-game to customize anything & restart — all choices are remembered."
}

$presetDefs = @(
    [PSCustomObject]@{
        Id    = "maxfps"
        Title = "Max FPS"
        Tag   = "SERIES S  |  720p ULTRA-PERF (0.333x)  |  144 FPS CAP"
        Desc  = "Lighter Series S RT/GI/shadow budgets at 1280x720 with 0.333x DLSS/FSR upscaling and Reflex off. Built for maximum framerate."
    },
    [PSCustomObject]@{
        Id    = "balanced"
        Title = "Balanced (1440p)"
        Tag   = "SERIES X  |  1440p BALANCED (0.58x DLSS/FSR)  |  60 FPS CAP"
        Desc  = "Series X visuals at 2560x1440 with 0.58x Balanced DLSS/FSR upscaling and a smooth 60 FPS cap (matches Play-ButterCreme-Balanced)."
    },
    [PSCustomObject]@{
        Id    = "seriess"
        Title = "Standard Series S"
        Tag   = "SERIES S  |  STANDARD CONSOLE PROFILE (1080p)  |  AUTO DLSS / FSR"
        Desc  = "Standard Xbox Series S profile with lighter RT/GI/shadow budgets and unlocked resolution/upscaler defaults. Great for 8-10 GB GPUs."
    },
    [PSCustomObject]@{
        Id    = "seriesx"
        Title = "Standard Series X"
        Tag   = "SERIES X  |  STANDARD CONSOLE PROFILE  |  AUTO DLSS / FSR"
        Desc  = "Standard Xbox Series X visual profile & default resolution with automatic DLSS/FSR upscaling. Recommended 12 GB+ baseline."
    },
    [PSCustomObject]@{
        Id    = "maxsettings"
        Title = "Max Settings (1440p Upscaled to 4K)"
        Tag   = "SERIES X  |  2560x1440 -> 3840x2160 4K (0.667x QUALITY)  |  FULL RT & ULTRA"
        Desc  = "Renders internally at 2560x1440 and upscales to 4K (3840x2160) via DLSS/FSR Quality with Full Ray Tracing & Ultra Everything."
    },
    [PSCustomObject]@{
        Id    = "ingame"
        Title = "Use In-Game Menu Selections"
        Tag   = "UNLOCKED F10 MENU  |  REMEMBERS ALL IN-GAME CHOICES & REBOOTS"
        Desc  = $ingameDesc
    }
)

$pnlPresets = New-Object System.Windows.Forms.Panel
$pnlPresets.Location = New-Object System.Drawing.Point(24, 414)
$pnlPresets.Size = New-Object System.Drawing.Size(732, 218)
$pnlPresets.BackColor = $colBg
$pnlPresets.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlPresets.AutoScroll = $true
$pnlPresets.HorizontalScroll.Enabled = $false
$pnlPresets.HorizontalScroll.Visible = $false
Set-DoubleBuffered $pnlPresets
$form.Controls.Add($pnlPresets)

$onPresetWheel = {
    param($s, $e)
    try {
        $step = -([int]($e.Delta / 120) * 44)
        $maxV = [Math]::Max(0, $pnlPresets.VerticalScroll.Maximum - $pnlPresets.VerticalScroll.LargeChange + 1)
        $nextV = [Math]::Max(0, [Math]::Min($maxV, $pnlPresets.VerticalScroll.Value + $step))
        $pnlPresets.AutoScrollPosition = New-Object System.Drawing.Point(0, $nextV)
    } catch {}
}
$pnlPresets.Add_MouseWheel($onPresetWheel)

$script:selectedPreset = $prefs.preset
$script:selectedPipelineMode = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
$script:cardMap = @{}

$cardY = 4
foreach ($pDef in $presetDefs) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point(6, $cardY)
    $card.Size = New-Object System.Drawing.Size(698, 68)
    $card.BackColor = $colCard
    $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $card.Cursor = [System.Windows.Forms.Cursors]::Hand
    $card.Tag = $pDef.Id
    Set-DoubleBuffered $card

    $rb = New-Object System.Windows.Forms.RadioButton
    $rb.Location = New-Object System.Drawing.Point(12, 8)
    $rb.Size = New-Object System.Drawing.Size(20, 20)
    $rb.Text = ""
    $rb.TabStop = $true
    $rb.Tag = $pDef.Id
    $card.Controls.Add($rb)

    $tLbl = New-Object System.Windows.Forms.Label
    $tLbl.UseMnemonic = $false
    $tLbl.Text = $pDef.Title
    $tLbl.Font = $fontCardTit
    $tLbl.ForeColor = $colText
    $tLbl.Location = New-Object System.Drawing.Point(36, 3)
    $tLbl.AutoSize = $true
    $tLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tLbl.Tag = $pDef.Id
    $card.Controls.Add($tLbl)

    $tagLbl = New-Object System.Windows.Forms.Label
    $tagLbl.UseMnemonic = $false
    $tagLbl.Text = $pDef.Tag
    $tagLbl.Font = $fontCardTag
    $tagLbl.ForeColor = $colAccent
    $tagLbl.Location = New-Object System.Drawing.Point(36, 22)
    $tagLbl.Size = New-Object System.Drawing.Size(648, 15)
    $tagLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tagLbl.Tag = $pDef.Id
    $card.Controls.Add($tagLbl)

    $dLbl = New-Object System.Windows.Forms.Label
    $dLbl.UseMnemonic = $false
    $dLbl.Text = $pDef.Desc
    $dLbl.Font = $fontSmall
    $dLbl.ForeColor = $colMuted
    $dLbl.Location = New-Object System.Drawing.Point(36, 37)
    $dLbl.Size = New-Object System.Drawing.Size(648, 29)
    $dLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dLbl.Tag = $pDef.Id
    $card.Controls.Add($dLbl)

    $card.Add_MouseWheel($onPresetWheel)
    foreach ($ctrl in $card.Controls) { $ctrl.Add_MouseWheel($onPresetWheel) }

    $pnlPresets.Controls.Add($card)
    $script:cardMap[$pDef.Id] = [PSCustomObject]@{ Panel = $card; Radio = $rb; Title = $tLbl; Tag = $tagLbl }
    $cardY += 72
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

$btnPrecompile = New-Object System.Windows.Forms.Button
$btnPrecompile.Text = "Precompile Shaders..."
$btnPrecompile.Font = $fontSmall
$btnPrecompile.Location = New-Object System.Drawing.Point(568, 3)
$btnPrecompile.Size = New-Object System.Drawing.Size(150, 21)
$btnPrecompile.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnPrecompile.FlatAppearance.BorderColor = $colBorder
$btnPrecompile.BackColor = $colBtnSec
$btnPrecompile.ForeColor = $colText
$btnPrecompile.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlPipe.Controls.Add($btnPrecompile)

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
$lblNvStatus.Size = New-Object System.Drawing.Size(276, 20)
$lblNvStatus.Font = $fontSmall
$pnlOpts.Controls.Add($lblNvStatus)

$btnNvFix = New-Object System.Windows.Forms.Button
$btnNvFix.Text = "Fix NVIDIA Heap"
$btnNvFix.Font = $fontSmall
$btnNvFix.Location = New-Object System.Drawing.Point(296, 30)
$btnNvFix.Size = New-Object System.Drawing.Size(134, 24)
$btnNvFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnNvFix.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnNvFix)

$btnAdvanced = New-Object System.Windows.Forms.Button
$btnAdvanced.Text = "Advanced / Tuning..."
$btnAdvanced.Font = $fontSmall
$btnAdvanced.Location = New-Object System.Drawing.Point(438, 30)
$btnAdvanced.Size = New-Object System.Drawing.Size(144, 24)
$btnAdvanced.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvanced.FlatAppearance.BorderColor = $colAccent
$btnAdvanced.BackColor = $colBtnBlue
$btnAdvanced.ForeColor = $colText
$btnAdvanced.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnAdvanced)

$btnDesktop = New-Object System.Windows.Forms.Button
$btnDesktop.Text = "Desktop Shortcut"
$btnDesktop.Font = $fontSmall
$btnDesktop.Location = New-Object System.Drawing.Point(590, 30)
$btnDesktop.Size = New-Object System.Drawing.Size(128, 24)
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
$btnLaunch.ForeColor = $colAccentFg
$btnLaunch.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnLaunch)

# ==============================================================================
# UI State Helpers & Missing DLL Modal Dialog
# ==============================================================================
function Update-PresetCards([string]$ChosenId) {
    if (-not $script:cardMap.ContainsKey($ChosenId)) { $ChosenId = "seriesx" }
    $script:selectedPreset = $ChosenId
    Invoke-LockedRedraw $pnlPresets {
        foreach ($k in $script:cardMap.Keys) {
            $entry = $script:cardMap[$k]
            $isSel = ($k -eq $ChosenId)
            $bg = if ($isSel) { $colCardSel } else { $colCard }
            $entry.Radio.Checked = $isSel
            $entry.Panel.BackColor = $bg
            $entry.Title.ForeColor = if ($isSel) { $colAccent } else { $colText }
            $entry.Tag.ForeColor = if ($isSel) { $colAccent2 } else { $colAccent }
            foreach ($ctrl in $entry.Panel.Controls) {
                $ctrl.BackColor = $bg
            }
        }
    }
    if ($pnlPresets.IsHandleCreated) {
        try { $pnlPresets.ScrollControlIntoView($script:cardMap[$ChosenId].Panel) } catch {}
    }
}

function Update-PipelineCards([string]$ChosenMode) {
    $script:selectedPipelineMode = $ChosenMode
    Invoke-LockedRedraw $pnlPipe {
        foreach ($k in $script:pipeMap.Keys) {
            $entry = $script:pipeMap[$k]
            $isSel = ($k -eq $ChosenMode)
            $entry.Radio.Checked = $isSel
            $bg = if ($isSel -and $k -eq "fast") { $colWarnCard } elseif ($isSel) { $colCardSel } else { $colInputBg }
            $entry.Panel.BackColor = $bg
            foreach ($ctrl in $entry.Panel.Controls) { $ctrl.BackColor = $bg }
            if ($isSel -and $k -eq "fast") {
                $entry.Title.ForeColor = $colWarnFg
                $entry.Desc.ForeColor = $colWarnFg
            } elseif ($isSel) {
                $entry.Title.ForeColor = [System.Drawing.Color]::White
                $entry.Desc.ForeColor = $colText
            } else {
                $entry.Title.ForeColor = $colText
                $entry.Desc.ForeColor = $colMuted
            }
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
    $sdlg.ClientSize = New-Object System.Drawing.Size(700, 660)
    $sdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $sdlg.MaximizeBox = $false
    $sdlg.MinimizeBox = $false
    $sdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $sdlg.BackColor = $colBg
    $sdlg.ForeColor = $colText
    Enable-DarkTitleBar $sdlg
    Set-DoubleBuffered $sdlg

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
    $scroll.Size = New-Object System.Drawing.Size(660, 444)
    $scroll.AutoScroll = $true
    $scroll.BackColor = $colBg
    Set-DoubleBuffered $scroll
    $sdlg.Controls.Add($scroll)

    $populateAudit = {
        Invoke-LockedRedraw $scroll {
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
    }

    # Quick-Fix Action Row (Pagefile, TDR, Foreign Shaders)
    $btnPagefileFix = New-Object System.Windows.Forms.Button
    $btnPagefileFix.Text = "Set Pagefile System Managed (Admin)"
    $btnPagefileFix.Font = $fontSmall
    $btnPagefileFix.Location = New-Object System.Drawing.Point(20, 526)
    $btnPagefileFix.Size = New-Object System.Drawing.Size(222, 32)
    $btnPagefileFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnPagefileFix.FlatAppearance.BorderColor = $colBorder
    $btnPagefileFix.BackColor = $colBtnSec
    $btnPagefileFix.ForeColor = $colText
    $btnPagefileFix.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnPagefileFix)

    $btnTdrRaise = New-Object System.Windows.Forms.Button
    $btnTdrRaise.Text = "Raise TDR (10s)"
    $btnTdrRaise.Font = $fontSmall
    $btnTdrRaise.Location = New-Object System.Drawing.Point(250, 526)
    $btnTdrRaise.Size = New-Object System.Drawing.Size(116, 32)
    $btnTdrRaise.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTdrRaise.FlatAppearance.BorderColor = $colBorder
    $btnTdrRaise.BackColor = $colBtnSec
    $btnTdrRaise.ForeColor = $colText
    $btnTdrRaise.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnTdrRaise)

    $btnTdrReset = New-Object System.Windows.Forms.Button
    $btnTdrReset.Text = "Reset TDR"
    $btnTdrReset.Font = $fontSmall
    $btnTdrReset.Location = New-Object System.Drawing.Point(374, 526)
    $btnTdrReset.Size = New-Object System.Drawing.Size(88, 32)
    $btnTdrReset.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTdrReset.FlatAppearance.BorderColor = $colBorder
    $btnTdrReset.BackColor = $colBtnSec
    $btnTdrReset.ForeColor = $colText
    $btnTdrReset.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnTdrReset)

    $btnRmForeign = New-Object System.Windows.Forms.Button
    $btnRmForeign.Text = "Remove Foreign Shaders"
    $btnRmForeign.Font = $fontSmall
    $btnRmForeign.Location = New-Object System.Drawing.Point(470, 526)
    $btnRmForeign.Size = New-Object System.Drawing.Size(210, 32)
    $btnRmForeign.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRmForeign.FlatAppearance.BorderColor = $colBorder
    $btnRmForeign.BackColor = $colBtnSec
    $btnRmForeign.ForeColor = $colText
    $btnRmForeign.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnRmForeign)

    # Quick-Fix Action Row 2 (Windows Dev Mode, High-Perf GPU for both exes)
    $btnDevModeFix = New-Object System.Windows.Forms.Button
    $btnDevModeFix.Text = "Enable Dev Mode (Admin)"
    $btnDevModeFix.Font = $fontSmall
    $btnDevModeFix.Location = New-Object System.Drawing.Point(20, 566)
    $btnDevModeFix.Size = New-Object System.Drawing.Size(222, 32)
    $btnDevModeFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDevModeFix.FlatAppearance.BorderColor = $colBorder
    $btnDevModeFix.BackColor = $colBtnSec
    $btnDevModeFix.ForeColor = $colText
    $btnDevModeFix.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnDevModeFix)

    $btnHighPerfFix = New-Object System.Windows.Forms.Button
    $btnHighPerfFix.Text = "Fix High-Perf GPU (Both Exes)"
    $btnHighPerfFix.Font = $fontSmall
    $btnHighPerfFix.Location = New-Object System.Drawing.Point(250, 566)
    $btnHighPerfFix.Size = New-Object System.Drawing.Size(212, 32)
    $btnHighPerfFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnHighPerfFix.FlatAppearance.BorderColor = $colBorder
    $btnHighPerfFix.BackColor = $colBtnSec
    $btnHighPerfFix.ForeColor = $colText
    $btnHighPerfFix.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnHighPerfFix)

    $syncToolButtons = {
        $pf = $script:sysAudit.Pagefile
        if ($pf -and $pf.NeedsFix) {
            $btnPagefileFix.BackColor = $colWarnBg
            $btnPagefileFix.ForeColor = $colWarnFg
            $btnPagefileFix.FlatAppearance.BorderColor = $colWarnFg
        } else {
            $btnPagefileFix.BackColor = $colBtnSec
            $btnPagefileFix.ForeColor = $colText
            $btnPagefileFix.FlatAppearance.BorderColor = $colBorder
        }
        $sa = $script:sysAudit.ShaderAudit
        $hasForeign = ($sa -and -not $sa.IsClean)
        $btnRmForeign.Enabled = $hasForeign
        if ($hasForeign) {
            $btnRmForeign.BackColor = $colWarnBg
            $btnRmForeign.ForeColor = $colWarnFg
            $btnRmForeign.FlatAppearance.BorderColor = $colWarnFg
            $btnRmForeign.Text = "Remove Foreign Shaders ($($sa.ForeignCount))"
        } else {
            $btnRmForeign.BackColor = $colBtnSec
            $btnRmForeign.ForeColor = $colMuted
            $btnRmForeign.FlatAppearance.BorderColor = $colBorder
            $btnRmForeign.Text = "No Foreign Shaders"
        }
        $tdrNow = $script:sysAudit.Tdr
        $btnTdrReset.Enabled = ($tdrNow -and $tdrNow.IsCustom)

        $dmNow = Get-WinDevModeStatus
        if ($dmNow -and -not $dmNow.Enabled) {
            $btnDevModeFix.Text = "Enable Dev Mode (Admin)"
            $btnDevModeFix.Enabled = $true
            $btnDevModeFix.BackColor = $colWarnBg
            $btnDevModeFix.ForeColor = $colWarnFg
            $btnDevModeFix.FlatAppearance.BorderColor = $colWarnFg
        } else {
            $btnDevModeFix.Text = "Windows Dev Mode: ON"
            $btnDevModeFix.Enabled = $false
            $btnDevModeFix.BackColor = $colBtnSec
            $btnDevModeFix.ForeColor = $colOkFg
            $btnDevModeFix.FlatAppearance.BorderColor = $colBorder
        }
        $hpNow = Get-HighPerfGpuStatus
        if ($hpNow -and -not $hpNow.AllSet) {
            $btnHighPerfFix.Text = "Fix High-Perf GPU (Both Exes)"
            $btnHighPerfFix.BackColor = $colWarnBg
            $btnHighPerfFix.ForeColor = $colWarnFg
            $btnHighPerfFix.FlatAppearance.BorderColor = $colWarnFg
        } else {
            $btnHighPerfFix.Text = "High-Perf GPU: Both Exes OK"
            $btnHighPerfFix.BackColor = $colBtnSec
            $btnHighPerfFix.ForeColor = $colOkFg
            $btnHighPerfFix.FlatAppearance.BorderColor = $colBorder
        }
    }

    $btnSysRefresh = New-Object System.Windows.Forms.Button
    $btnSysRefresh.Text = "Check Again"
    $btnSysRefresh.Font = $fontBtn
    $btnSysRefresh.Location = New-Object System.Drawing.Point(20, 610)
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
    $btnSysCopy.Location = New-Object System.Drawing.Point(146, 610)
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
    $btnSysClose.Location = New-Object System.Drawing.Point(574, 610)
    $btnSysClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnSysClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSysClose.FlatAppearance.BorderColor = $colBorder
    $btnSysClose.BackColor = $colBtnSec
    $btnSysClose.ForeColor = $colText
    $btnSysClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnSysClose)

    $btnPagefileFix.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Set Windows Pagefile on $($env:SystemDrive) to System Managed (requires Admin UAC and a Windows reboot)?`r`n`r`nThis fixes OOM / paging file too small (error 1455) crashes.", "Set Pagefile System Managed", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            if (Invoke-SetPagefileSystemManaged) {
                Update-SystemBar -Reprobe
                & $populateAudit
                & $syncToolButtons
                [System.Windows.Forms.MessageBox]::Show($sdlg, "Pagefile updated to System Managed. Please reboot Windows for the change to take effect.", "Pagefile Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
    })

    $btnTdrRaise.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Raise Windows GPU timeout (TdrDelay & TdrDdiDelay) to at least 10 seconds?`r`n`r`nRequires Admin UAC and a Windows reboot. Never lowers higher custom values and never modifies TdrLevel.", "Raise GPU TDR Timeout", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            if (Invoke-TdrAction -Mode "raise") {
                Update-SystemBar -Reprobe
                & $populateAudit
                & $syncToolButtons
                [System.Windows.Forms.MessageBox]::Show($sdlg, "TDR timeout raised to 10s+. Please reboot Windows to apply.", "TDR Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
    })

    $btnTdrReset.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Reset TdrDelay and TdrDdiDelay back to Windows defaults (Admin UAC + reboot)?", "Reset GPU TDR Timeout", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            if (Invoke-TdrAction -Mode "reset") {
                Update-SystemBar -Reprobe
                & $populateAudit
                & $syncToolButtons
            }
        }
    })

    $btnRmForeign.Add_Click({
        $sa = Test-ShaderReplaceAudit
        if ($sa.IsClean) { return }
        $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Remove $($sa.ForeignCount) unrecognized foreign file(s) from bin\shader-replace\?`r`n`r`nOfficial shipped ButterCreme shaders will not be touched.", "Remove Foreign Shaders", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            $removed = 0
            foreach ($fp in $sa.ForeignFiles) {
                try { Remove-Item -LiteralPath $fp -Force -ErrorAction Stop; $removed++ } catch {}
            }
            Update-SystemBar -Reprobe
            & $populateAudit
            & $syncToolButtons
            [System.Windows.Forms.MessageBox]::Show($sdlg, "Removed $removed foreign shader file(s).", "Cleanup Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        }
    })

    $btnDevModeFix.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Enable Windows Developer Mode (requires Admin UAC)?`r`n`r`nRequired for D3D12 stable GPU clocks and shader debug/dev features.", "Enable Windows Developer Mode", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            if (Invoke-EnableWinDevMode) {
                Update-SystemBar -Reprobe
                & $populateAudit
                & $syncToolButtons
                [System.Windows.Forms.MessageBox]::Show($sdlg, "Windows Developer Mode enabled!", "Dev Mode Enabled", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
    })

    $btnHighPerfFix.Add_Click({
        if (Set-HighPerfGpuBothExes) {
            Update-SystemBar -Reprobe
            & $populateAudit
            & $syncToolButtons
            [System.Windows.Forms.MessageBox]::Show($sdlg, "Registered both bin\larp.exe and bin\larp-diag.exe as High Performance GPU in Windows Graphics Settings.", "High-Perf GPU Registered", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        }
    })

    $btnSysRefresh.Add_Click({
        $script:gpuInfo = Get-GpuSummary
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
        & $populateAudit
        & $syncToolButtons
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
    & $syncToolButtons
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
        $mark = if ($p.Present) { "[OK]" } elseif ($p.Stale) { "[STALE]" } elseif ($p.Required) { "[MISSING]" } else { "[OPT]" }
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
        $extra = if ($script:dllState.D3D12Stale) { "Stale D3D12Core.dll ($($script:dllState.D3D12StaleMsg))! " } else { "Missing DLLs! " }
        $lblDllSummary.Text = "$badgeLine`r`n${extra}Place them in bin\ and click 'Check Again', or click 'Download DLLs...' to fetch from official public sources."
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
    $dlg.ClientSize = New-Object System.Drawing.Size(650, 540)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg
    $dlg.ForeColor = $colText
    Enable-DarkTitleBar $dlg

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
            } elseif ($p.Stale) {
                $stLbl.Text = $p.StaleMessage
                $stLbl.ForeColor = $colWarnFg
                $chkMap[$p.Id].Checked = $true
            } elseif ($p.Required) {
                $stLbl.Text = "MISSING (REQUIRED)"
                $stLbl.ForeColor = $colWarnFg
            } else {
                $stLbl.Text = "OPTIONAL"
                $stLbl.ForeColor = $colMuted
            }
        }
        $btnDlMfg.Text = if ($s.HasMfg) { "Re-download MFG-Unlocker (Installed)" } else { "Download Optional MFG-Unlocker (MIT)..." }
        return $s
    }

    # Optional third-party MFG-Unlocker row (strictly opt-in)
    $pnlMfgOpt = New-Object System.Windows.Forms.Panel
    $pnlMfgOpt.Location = New-Object System.Drawing.Point(20, 386)
    $pnlMfgOpt.Size = New-Object System.Drawing.Size(610, 44)
    $pnlMfgOpt.BackColor = $colCard
    $pnlMfgOpt.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($pnlMfgOpt)

    $lblMfgOpt = New-Object System.Windows.Forms.Label
    $lblMfgOpt.UseMnemonic = $false
    $lblMfgOpt.Text = "Optional 3rd-party MIT Mod (RTX 40/30 DLSS MFG): SHA-256 verified from dashdogy/MFG-Unlocker"
    $lblMfgOpt.Font = $fontSmall
    $lblMfgOpt.ForeColor = $colMuted
    $lblMfgOpt.Location = New-Object System.Drawing.Point(10, 13)
    $lblMfgOpt.Size = New-Object System.Drawing.Size(340, 18)
    $pnlMfgOpt.Controls.Add($lblMfgOpt)

    $btnDlMfg = New-Object System.Windows.Forms.Button
    $btnDlMfg.Text = "Download Optional MFG-Unlocker (MIT)..."
    $btnDlMfg.Font = $fontSmall
    $btnDlMfg.Location = New-Object System.Drawing.Point(356, 7)
    $btnDlMfg.Size = New-Object System.Drawing.Size(244, 28)
    $btnDlMfg.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDlMfg.FlatAppearance.BorderColor = $colBorder
    $btnDlMfg.BackColor = $colBtnSec
    $btnDlMfg.ForeColor = $colText
    $btnDlMfg.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlMfgOpt.Controls.Add($btnDlMfg)

    # Local DLSS Game Importer row (NVIDIA Authenticode verified, Steam libraryfolders.vdf + custom folder)
    $pnlDlssImp = New-Object System.Windows.Forms.Panel
    $pnlDlssImp.Location = New-Object System.Drawing.Point(20, 438)
    $pnlDlssImp.Size = New-Object System.Drawing.Size(610, 40)
    $pnlDlssImp.BackColor = $colCard
    $pnlDlssImp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($pnlDlssImp)

    $lblDlssImp = New-Object System.Windows.Forms.Label
    $lblDlssImp.UseMnemonic = $false
    $lblDlssImp.Text = "Have DLSS games installed? Import NVIDIA-signed nvngx_dlss/dlssd/dlssg locally:"
    $lblDlssImp.Font = $fontSmall
    $lblDlssImp.ForeColor = $colMuted
    $lblDlssImp.Location = New-Object System.Drawing.Point(10, 11)
    $lblDlssImp.Size = New-Object System.Drawing.Size(392, 18)
    $pnlDlssImp.Controls.Add($lblDlssImp)

    $btnImpLocalDlss = New-Object System.Windows.Forms.Button
    $btnImpLocalDlss.Text = "Import from Installed Games..."
    $btnImpLocalDlss.Font = $fontSmall
    $btnImpLocalDlss.Location = New-Object System.Drawing.Point(406, 5)
    $btnImpLocalDlss.Size = New-Object System.Drawing.Size(194, 28)
    $btnImpLocalDlss.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnImpLocalDlss.FlatAppearance.BorderColor = $colAccent
    $btnImpLocalDlss.BackColor = $colBtnBlue
    $btnImpLocalDlss.ForeColor = $colText
    $btnImpLocalDlss.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlDlssImp.Controls.Add($btnImpLocalDlss)

    $btnOpenBin = New-Object System.Windows.Forms.Button
    $btnOpenBin.Text = "Open bin\ Folder"
    $btnOpenBin.Font = $fontSmall
    $btnOpenBin.Location = New-Object System.Drawing.Point(20, 490)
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
    $btnRecheck.Location = New-Object System.Drawing.Point(154, 490)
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
    $btnDlNow.Location = New-Object System.Drawing.Point(278, 490)
    $btnDlNow.Size = New-Object System.Drawing.Size(236, 34)
    $btnDlNow.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDlNow.FlatAppearance.BorderSize = 0
    $btnDlNow.BackColor = $colLaunch
    $btnDlNow.ForeColor = $colAccentFg
    $btnDlNow.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnDlNow)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = "Close"
    $btnClose.Font = $fontSmall
    $btnClose.Location = New-Object System.Drawing.Point(524, 490)
    $btnClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnClose.FlatAppearance.BorderColor = $colBorder
    $btnClose.BackColor = $colBtnSec
    $btnClose.ForeColor = $colText
    $btnClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnClose)

    $btnDlMfg.Add_Click({
        $ans = [System.Windows.Forms.MessageBox]::Show(
            $dlg,
            "MFG-Unlocker (dashdogy/MFG-Unlocker) is an OPTIONAL third-party MIT-licensed mod, NOT an official NVIDIA file.`r`n`r`nIt will be SHA-256 verified and installed ONLY to bin\mfg\MFGUnlocker.dll (never active unless you enable it in Advanced / Tuning or F10).`r`n`r`nDownload and verify MFG-Unlocker now?",
            "Optional Third-Party Mod (MIT)",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            $ok = Invoke-DllDownload -PackIds @("mfg")
            [void](& $refreshDialog)
            if ($ok) {
                [System.Windows.Forms.MessageBox]::Show($dlg, "MFGUnlocker.dll downloaded and SHA-256 verified into bin\mfg\.", "MFG-Unlocker Installed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
    })

    $btnImpLocalDlss.Add_Click({
        $modeAns = [System.Windows.Forms.MessageBox]::Show(
            $dlg,
            "Scan installed Steam game libraries for newest NVIDIA Authenticode-signed DLSS DLLs (nvngx_dlss.dll, nvngx_dlssd.dll, nvngx_dlssg.dll)?`r`n`r`nYes = Auto-scan Steam libraries`r`nNo  = Pick a custom folder to scan`r`nCancel = Abort",
            "Import DLSS DLLs from Local Games",
            [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        if ($modeAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
        $customRoot = ""
        if ($modeAns -eq [System.Windows.Forms.DialogResult]::No) {
            $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
            $fbd.Description = "Select a game library folder to scan for NVIDIA-signed DLSS DLLs"
            $fbd.ShowNewFolderButton = $false
            if ($fbd.ShowDialog($dlg) -ne [System.Windows.Forms.DialogResult]::OK) { $fbd.Dispose(); return }
            $customRoot = $fbd.SelectedPath
            $fbd.Dispose()
        }
        $btnImpLocalDlss.Enabled = $false
        $btnImpLocalDlss.Text = "Scanning..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $found = Find-LocalDlssGames -ExtraRoot $customRoot
            if (-not $found -or $found.Count -eq 0) {
                [System.Windows.Forms.MessageBox]::Show($dlg, "No valid NVIDIA-signed DLSS DLLs were found in the scanned location(s).", "None Found", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            } else {
                $summary = ($found.Values | ForEach-Object { "  - $($_.Name)  v$($_.VerText)  ($($_.SizeMb) MB)`r`n    $($_.Path)" }) -join "`r`n"
                $cf = [System.Windows.Forms.MessageBox]::Show($dlg, "Found NVIDIA-signed DLSS DLL(s):`r`n`r`n$summary`r`n`r`nCopy these into bin\ now?", "Confirm Local DLSS Import", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($cf -eq [System.Windows.Forms.DialogResult]::Yes) {
                    $copied = Import-LocalDlssDlls $found
                    [void](& $refreshDialog)
                    [System.Windows.Forms.MessageBox]::Show($dlg, "Imported into bin\:`r`n  - " + ($copied -join "`r`n  - "), "DLSS Import Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            }
        } finally {
            $btnImpLocalDlss.Enabled = $true
            $btnImpLocalDlss.Text = "Import from Installed Games..."
        }
    })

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
        $btnVersions.ForeColor = $colAccentFg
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
    Enable-DarkTitleBar $bdlg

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

    $chkPrereleases = New-Object System.Windows.Forms.CheckBox
    $chkPrereleases.UseMnemonic = $false
    $chkPrereleases.Text = "Include Prereleases"
    $chkPrereleases.Font = $fontSmall
    $chkPrereleases.ForeColor = $colMuted
    $chkPrereleases.Location = New-Object System.Drawing.Point(490, 9)
    $chkPrereleases.AutoSize = $true
    $chkPrereleases.Checked = [bool]$script:prefs.showPrereleases
    $pSrc.Controls.Add($chkPrereleases)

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
    $lblCurInstalled.Size = New-Object System.Drawing.Size(462, 34)
    $lblCurInstalled.Font = $fontSmall
    $lblCurInstalled.ForeColor = $colMuted
    $pCur.Controls.Add($lblCurInstalled)

    $btnRollback = New-Object System.Windows.Forms.Button
    $btnRollback.Text = "Rollback (None)"
    $btnRollback.Font = $fontSmall
    $btnRollback.Location = New-Object System.Drawing.Point(480, 8)
    $btnRollback.Size = New-Object System.Drawing.Size(168, 30)
    $btnRollback.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRollback.FlatAppearance.BorderColor = $colBorder
    $btnRollback.BackColor = $colBtnSec
    $btnRollback.ForeColor = $colMuted
    $btnRollback.Enabled = $false
    $btnRollback.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pCur.Controls.Add($btnRollback)

    # Action Buttons
    $btnInstNormal = New-Object System.Windows.Forms.Button
    $btnInstNormal.Text = "Install Normal Build"
    $btnInstNormal.Font = $fontBtn
    $btnInstNormal.Location = New-Object System.Drawing.Point(20, 460)
    $btnInstNormal.Size = New-Object System.Drawing.Size(184, 38)
    $btnInstNormal.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnInstNormal.FlatAppearance.BorderSize = 0
    $btnInstNormal.BackColor = $colLaunch
    $btnInstNormal.ForeColor = $colAccentFg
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
        if ($bs.PrevReleaseTag) {
            $btnRollback.Text = "Rollback to $($bs.PrevReleaseTag)"
            $btnRollback.Enabled = $true
            $btnRollback.BackColor = $colWarnBg
            $btnRollback.ForeColor = $colWarnFg
            $btnRollback.FlatAppearance.BorderColor = $colWarnFg
        } else {
            $btnRollback.Text = "Rollback (None)"
            $btnRollback.Enabled = $false
            $btnRollback.BackColor = $colBtnSec
            $btnRollback.ForeColor = $colMuted
            $btnRollback.FlatAppearance.BorderColor = $colBorder
        }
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
        $rawReleases = @($listRes.releases)
        $incPre = $chkPrereleases.Checked
        $filtered = @($rawReleases | Where-Object { $incPre -or -not ($_.PSObject.Properties['isPrerelease'] -and $_.isPrerelease -eq $true) })
        if ($filtered.Count -eq 0 -and $rawReleases.Count -gt 0) { $filtered = $rawReleases }
        $dlgState.Releases = $filtered
        foreach ($r in $dlgState.Releases) {
            $dt = if ($r.updated -and $r.updated.Length -ge 10) { $r.updated.Substring(0, 10) } else { "" }
            $preTag = if ($r.PSObject.Properties['isPrerelease'] -and $r.isPrerelease -eq $true) { " [PRE]" } else { "" }
            $disp = if ($dt) { "$($r.tag)$preTag  ($dt)" } else { "$($r.tag)$preTag" }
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

    $chkPrereleases.Add_CheckedChanged({
        $script:prefs.showPrereleases = $chkPrereleases.Checked
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        & $loadReleaseList
    })

    $btnRollback.Add_Click({
        $bs = Get-InstalledBuildState
        if ([string]::IsNullOrWhiteSpace($bs.PrevReleaseTag)) { return }
        $prevTag = $bs.PrevReleaseTag
        $ans = [System.Windows.Forms.MessageBox]::Show($bdlg, "Rollback Normal build to previous version '$prevTag'?`r`n`r`nYour game folder, saves, shader cache, and DLLs will not be touched.", "Confirm 1-Click Rollback", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $loc = & $getActiveLocal
        $btnRollback.Enabled = $false
        try {
            $ok = Invoke-BuildInstallConsole -ChannelName "release" -TagName $prevTag -LocalSourceDir $loc
            & $refreshCurInstalled
            Update-NvidiaBadge
            if ($ok) {
                [System.Windows.Forms.MessageBox]::Show($bdlg, "Rolled back Normal build to $prevTag!", "Rollback Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        } finally {
            & $refreshCurInstalled
        }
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
    Enable-DarkTitleBar $ddlg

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
    $btnTrace.ForeColor = $colAccentFg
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
        $modeArg = switch ($script:selectedPreset) { "maxfps" { "maxfps" } "seriess" { "maxfps" } default { "1440p" } }
        $cmdArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$profPs1`" -Tool tester -Mode $modeArg -Label tester -GameDir `"$($gStatus.Path)`""
        try {
            if ($chkAdminEtw.Checked) {
                [void](Invoke-VerifiedAdminRun -TargetFilePath $profPs1 -FilePath "powershell.exe" -ArgumentList $cmdArgs -WorkingDirectory $rootDir)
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
    Enable-DarkTitleBar $udlg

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
    $lblCfgHdr.Text = "LAUNCHER UPDATE REPOSITORY"
    $lblCfgHdr.Font = $fontCardTag
    $lblCfgHdr.ForeColor = $colAccent
    $lblCfgHdr.Location = New-Object System.Drawing.Point(12, 8)
    $lblCfgHdr.AutoSize = $true
    $pCfg.Controls.Add($lblCfgHdr)

    $lblCfgHint = New-Object System.Windows.Forms.Label
    $lblCfgHint.UseMnemonic = $false
    $lblCfgHint.Text = "GitHub owner/repo for self-updates (default: edwardteach247/ButterCream-Launcher). Falls back to the game repo's latest release if no standalone launcher release exists."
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
    $btnUApply.ForeColor = $colAccentFg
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

function Find-PriorInstalls {
    $found = New-Object System.Collections.Generic.List[string]
    $selfFull = [System.IO.Path]::GetFullPath($rootDir).TrimEnd('\', '/')
    $parents = New-Object System.Collections.Generic.List[string]
    $p1 = Split-Path -Parent $selfFull
    if ($p1 -and (Test-Path -LiteralPath $p1 -PathType Container)) { $parents.Add($p1) }
    $p2 = if ($p1) { Split-Path -Parent $p1 } else { $null }
    if ($p2 -and (Test-Path -LiteralPath $p2 -PathType Container) -and -not $parents.Contains($p2)) { $parents.Add($p2) }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    [void]$seen.Add($selfFull)

    foreach ($scanRoot in $parents) {
        try {
            foreach ($dir in (Get-ChildItem -LiteralPath $scanRoot -Directory -ErrorAction SilentlyContinue)) {
                $cand = $dir.FullName.TrimEnd('\', '/')
                if ($seen.Contains($cand)) { continue }
                # Never treat the unpacked v1.0.2.1 game files as a prior launcher install
                if ((Test-Path -LiteralPath (Join-Path $cand "game_scarlett_master.exe") -PathType Leaf) -or
                    (Test-Path -LiteralPath (Join-Path $cand "shaders.rpf") -PathType Leaf)) {
                    continue
                }
                $looksLikeInstall = (Test-Path -LiteralPath (Join-Path $cand "ButterCreme-FullNative-Launcher.bat") -PathType Leaf) -or
                                    (Test-Path -LiteralPath (Join-Path $cand "bin\larp.exe") -PathType Leaf) -or
                                    (Test-Path -LiteralPath (Join-Path $cand "larp-launcher.exe") -PathType Leaf)
                $hasDataOrCache = (Test-Path -LiteralPath (Join-Path $cand "data") -PathType Container) -or
                                  (Test-Path -LiteralPath (Join-Path $cand "cache") -PathType Container) -or
                                  (Test-Path -LiteralPath (Join-Path $cand "game-dir.txt") -PathType Leaf)
                if ($looksLikeInstall -and $hasDataOrCache) {
                    [void]$seen.Add($cand)
                    $found.Add($cand)
                }
            }
        } catch {}
    }
    return $found.ToArray()
}

function Backup-CarryOverTarget([string]$TargetPath) {
    if (-not (Test-Path -LiteralPath $TargetPath)) { return }
    $stamp = Get-Date -Format "yyyyMMdd-HHmm"
    $baseBak = "$TargetPath.before-carry-over-$stamp"
    $bak = $baseBak
    $n = 2
    while (Test-Path -LiteralPath $bak) {
        $bak = "$baseBak-$n"
        $n++
    }
    Move-Item -LiteralPath $TargetPath -Destination $bak -Force
}

function Show-CarryOverDialog([string[]]$DiscoveredSources = @(), [switch]$FirstStartPrompt) {
    if (Test-LarpProcessRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, "Please close running larp.exe / larp-diag.exe before carrying over files from another install.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    if (-not $DiscoveredSources -or $DiscoveredSources.Count -eq 0) {
        $DiscoveredSources = @(Find-PriorInstalls)
    }

    $cdlg = New-Object System.Windows.Forms.Form
    $cdlg.Text = "Carry Over From Prior Install"
    $cdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $cdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $cdlg.ClientSize = New-Object System.Drawing.Size(640, 446)
    $cdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $cdlg.MaximizeBox = $false
    $cdlg.MinimizeBox = $false
    $cdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $cdlg.BackColor = $colBg
    $cdlg.ForeColor = $colText
    Enable-DarkTitleBar $cdlg

    $cTitle = New-Object System.Windows.Forms.Label
    $cTitle.UseMnemonic = $false
    $cTitle.Text = "Carry Over Saves, Shader Cache & Config From a Prior Install"
    $cTitle.Font = $fontCardTit
    $cTitle.ForeColor = $colText
    $cTitle.Location = New-Object System.Drawing.Point(20, 12)
    $cTitle.AutoSize = $true
    $cdlg.Controls.Add($cTitle)

    $cSub = New-Object System.Windows.Forms.Label
    $cSub.UseMnemonic = $false
    $cSub.Text = "Any replaced target here is backed up to *.before-carry-over-<timestamp>. Nothing is deleted from your prior folder (except same-drive cache move if selected)."
    $cSub.Font = $fontSmall
    $cSub.ForeColor = $colMuted
    $cSub.Location = New-Object System.Drawing.Point(20, 36)
    $cSub.Size = New-Object System.Drawing.Size(600, 30)
    $cdlg.Controls.Add($cSub)

    $lblSrc = New-Object System.Windows.Forms.Label
    $lblSrc.UseMnemonic = $false
    $lblSrc.Text = "Prior Install Folder:"
    $lblSrc.Font = $fontBtn
    $lblSrc.ForeColor = $colAccent
    $lblSrc.Location = New-Object System.Drawing.Point(20, 74)
    $lblSrc.AutoSize = $true
    $cdlg.Controls.Add($lblSrc)

    $cmbSrc = New-Object System.Windows.Forms.ComboBox
    $cmbSrc.Location = New-Object System.Drawing.Point(20, 96)
    $cmbSrc.Size = New-Object System.Drawing.Size(496, 25)
    $cmbSrc.Font = $fontSmall
    $cmbSrc.BackColor = $colInputBg
    $cmbSrc.ForeColor = $colText
    $cmbSrc.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    foreach ($s in $DiscoveredSources) { [void]$cmbSrc.Items.Add($s) }
    if ($cmbSrc.Items.Count -gt 0) { $cmbSrc.SelectedIndex = 0 }
    $cdlg.Controls.Add($cmbSrc)

    $btnBrowseSrc = New-Object System.Windows.Forms.Button
    $btnBrowseSrc.Text = "Browse..."
    $btnBrowseSrc.Font = $fontSmall
    $btnBrowseSrc.Location = New-Object System.Drawing.Point(524, 95)
    $btnBrowseSrc.Size = New-Object System.Drawing.Size(96, 26)
    $btnBrowseSrc.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBrowseSrc.FlatAppearance.BorderColor = $colBorder
    $btnBrowseSrc.BackColor = $colBtnSec
    $btnBrowseSrc.ForeColor = $colText
    $btnBrowseSrc.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnBrowseSrc)

    $pnlItems = New-Object System.Windows.Forms.Panel
    $pnlItems.Location = New-Object System.Drawing.Point(20, 132)
    $pnlItems.Size = New-Object System.Drawing.Size(600, 212)
    $pnlItems.BackColor = $colCard
    $pnlItems.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cdlg.Controls.Add($pnlItems)

    $chkData = New-Object System.Windows.Forms.CheckBox
    $chkData.UseMnemonic = $false
    $chkData.Location = New-Object System.Drawing.Point(14, 14)
    $chkData.Size = New-Object System.Drawing.Size(572, 24)
    $chkData.Font = $fontBtn
    $chkData.ForeColor = $colText
    $pnlItems.Controls.Add($chkData)

    $chkCache = New-Object System.Windows.Forms.CheckBox
    $chkCache.UseMnemonic = $false
    $chkCache.Location = New-Object System.Drawing.Point(14, 48)
    $chkCache.Size = New-Object System.Drawing.Size(572, 24)
    $chkCache.Font = $fontBtn
    $chkCache.ForeColor = $colText
    $pnlItems.Controls.Add($chkCache)

    $chkControls = New-Object System.Windows.Forms.CheckBox
    $chkControls.UseMnemonic = $false
    $chkControls.Location = New-Object System.Drawing.Point(14, 82)
    $chkControls.Size = New-Object System.Drawing.Size(572, 24)
    $chkControls.Font = $fontBody
    $chkControls.ForeColor = $colText
    $pnlItems.Controls.Add($chkControls)

    $chkCfg = New-Object System.Windows.Forms.CheckBox
    $chkCfg.UseMnemonic = $false
    $chkCfg.Location = New-Object System.Drawing.Point(14, 116)
    $chkCfg.Size = New-Object System.Drawing.Size(572, 24)
    $chkCfg.Font = $fontBody
    $chkCfg.ForeColor = $colText
    $pnlItems.Controls.Add($chkCfg)

    $chkSdk = New-Object System.Windows.Forms.CheckBox
    $chkSdk.UseMnemonic = $false
    $chkSdk.Location = New-Object System.Drawing.Point(14, 150)
    $chkSdk.Size = New-Object System.Drawing.Size(572, 24)
    $chkSdk.Font = $fontBody
    $chkSdk.ForeColor = $colText
    $pnlItems.Controls.Add($chkSdk)

    $lblCarryNote = New-Object System.Windows.Forms.Label
    $lblCarryNote.UseMnemonic = $false
    $lblCarryNote.Location = New-Object System.Drawing.Point(14, 182)
    $lblCarryNote.Size = New-Object System.Drawing.Size(572, 20)
    $lblCarryNote.Font = $fontSmall
    $lblCarryNote.ForeColor = $colMuted
    $pnlItems.Controls.Add($lblCarryNote)

    $chkDontAsk = New-Object System.Windows.Forms.CheckBox
    $chkDontAsk.UseMnemonic = $false
    $chkDontAsk.Text = "Do not ask automatically on startup"
    $chkDontAsk.Font = $fontSmall
    $chkDontAsk.ForeColor = $colMuted
    $chkDontAsk.Location = New-Object System.Drawing.Point(20, 356)
    $chkDontAsk.AutoSize = $true
    $chkDontAsk.Checked = ($script:prefs.carryOverAsk -eq "never")
    $chkDontAsk.Visible = $FirstStartPrompt
    $cdlg.Controls.Add($chkDontAsk)

    $btnApplyCarry = New-Object System.Windows.Forms.Button
    $btnApplyCarry.Text = "Carry Over Selected"
    $btnApplyCarry.Font = $fontBtn
    $btnApplyCarry.Location = New-Object System.Drawing.Point(20, 392)
    $btnApplyCarry.Size = New-Object System.Drawing.Size(196, 36)
    $btnApplyCarry.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnApplyCarry.FlatAppearance.BorderSize = 0
    $btnApplyCarry.BackColor = $colLaunch
    $btnApplyCarry.ForeColor = $colAccentFg
    $btnApplyCarry.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnApplyCarry)

    $btnCarryClose = New-Object System.Windows.Forms.Button
    $btnCarryClose.Text = "Close"
    $btnCarryClose.Font = $fontBtn
    $btnCarryClose.Location = New-Object System.Drawing.Point(520, 392)
    $btnCarryClose.Size = New-Object System.Drawing.Size(100, 36)
    $btnCarryClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCarryClose.FlatAppearance.BorderColor = $colBorder
    $btnCarryClose.BackColor = $colBtnSec
    $btnCarryClose.ForeColor = $colText
    $btnCarryClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnCarryClose)

    $inspectSource = {
        $src = Normalize-FolderPath $cmbSrc.Text
        $selfFull = [System.IO.Path]::GetFullPath($rootDir).TrimEnd('\', '/')
        $valid = $false
        $reason = "Select or browse to a prior ButterCreme / LARP folder."
        if (-not [string]::IsNullOrWhiteSpace($src) -and (Test-Path -LiteralPath $src -PathType Container)) {
            $srcFull = [System.IO.Path]::GetFullPath($src).TrimEnd('\', '/')
            if ($srcFull.Equals($selfFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                $reason = "Cannot carry over from the current folder itself."
            } elseif ((Test-Path -LiteralPath (Join-Path $srcFull "game_scarlett_master.exe") -PathType Leaf) -or
                      (Test-Path -LiteralPath (Join-Path $srcFull "shaders.rpf") -PathType Leaf)) {
                $reason = "That is your unpacked v1.0.2.1 game files, not a ButterCreme launcher folder."
            } else {
                $valid = $true
            }
        }
        $btnApplyCarry.Enabled = $valid
        if (-not $valid) {
            $chkData.Text = "Saves & settings (data\)" ; $chkData.Checked = $false ; $chkData.Enabled = $false
            $chkCache.Text = "Shader & pipeline cache (cache\)" ; $chkCache.Checked = $false ; $chkCache.Enabled = $false
            $chkControls.Text = "Controls mapping (controls.ini)" ; $chkControls.Checked = $false ; $chkControls.Enabled = $false
            $chkCfg.Text = "Config & overrides (game-dir.txt, user.env, user.ps1)" ; $chkCfg.Checked = $false ; $chkCfg.Enabled = $false
            $chkSdk.Text = "Existing SDK DLLs (bin\D3D12, dlss, fsr, dxcompiler)" ; $chkSdk.Checked = $false ; $chkSdk.Enabled = $false
            $lblCarryNote.Text = $reason
            return
        }

        $dBytes = Get-DirectorySizeBytes (Join-Path $src "data")
        $chkData.Enabled = ($dBytes -gt 0)
        $chkData.Checked = ($dBytes -gt 0)
        $chkData.Text = "Saves & settings (data\)  -  " + $(if ($dBytes -gt 0) { Format-ByteSize $dBytes } else { "empty" })

        $cBytes = Get-DirectorySizeBytes (Join-Path $src "cache")
        $sameDrive = ([System.IO.Path]::GetPathRoot($src).Equals([System.IO.Path]::GetPathRoot($rootDir), [System.StringComparison]::OrdinalIgnoreCase))
        $chkCache.Enabled = ($cBytes -gt 0)
        $chkCache.Checked = ($cBytes -gt 0)
        $cMode = if ($sameDrive) { "instant same-drive move" } else { "cross-drive atomic copy" }
        $chkCache.Text = "Shader cache (cache\)  -  " + $(if ($cBytes -gt 0) { (Format-ByteSize $cBytes) + " ($cMode)" } else { "empty" })

        $srcCtrl = Join-Path $src "controls.ini"
        $dstCtrl = Join-Path $rootDir "controls.ini"
        $hasCtrl = (Test-Path -LiteralPath $srcCtrl -PathType Leaf)
        $ctrlDiff = $hasCtrl
        if ($hasCtrl -and (Test-Path -LiteralPath $dstCtrl -PathType Leaf)) {
            $h1 = (Get-FileHash -LiteralPath $srcCtrl -Algorithm SHA256).Hash
            $h2 = (Get-FileHash -LiteralPath $dstCtrl -Algorithm SHA256).Hash
            $ctrlDiff = ($h1 -ne $h2)
        }
        $chkControls.Enabled = $hasCtrl
        $chkControls.Checked = $ctrlDiff
        $chkControls.Text = "Controls mapping (controls.ini)  -  " + $(if (-not $hasCtrl) { "not found" } elseif ($ctrlDiff) { "differs / ready" } else { "identical" })

        $cfgList = @("game-dir.txt", "user.env", "user.ps1") | Where-Object { Test-Path -LiteralPath (Join-Path $src $_) -PathType Leaf }
        $chkCfg.Enabled = ($cfgList.Count -gt 0)
        $chkCfg.Checked = ($cfgList.Count -gt 0)
        $chkCfg.Text = "Config & overrides  -  " + $(if ($cfgList.Count -gt 0) { $cfgList -join ", " } else { "none found" })

        $sdkItems = @()
        if (Test-Path -LiteralPath (Join-Path $src "bin\D3D12\D3D12Core.dll") -PathType Leaf) { $sdkItems += "D3D12" }
        if (Test-Path -LiteralPath (Join-Path $src "bin\dlss\nvngx_dlss.dll") -PathType Leaf) { $sdkItems += "DLSS" }
        if (Test-Path -LiteralPath (Join-Path $src "bin\fsr\amd_fidelityfx_loader_dx12.dll") -PathType Leaf) { $sdkItems += "FSR" }
        if (Test-Path -LiteralPath (Join-Path $src "bin\dxcompiler.dll") -PathType Leaf) { $sdkItems += "DXC" }
        $chkSdk.Enabled = ($sdkItems.Count -gt 0)
        $chkSdk.Checked = $false
        $chkSdk.Text = "Copy existing SDK DLLs (optional)  -  " + $(if ($sdkItems.Count -gt 0) { $sdkItems -join ", " } else { "none found" })

        $lblCarryNote.Text = "Ready to carry over from: $src"
    }

    $btnBrowseSrc.Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fbd.Description = "Select your prior ButterCreme / LARP install folder"
        $fbd.ShowNewFolderButton = $false
        if ($fbd.ShowDialog($cdlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            $cmbSrc.Text = $fbd.SelectedPath
            & $inspectSource
        }
        $fbd.Dispose()
    })
    $cmbSrc.Add_SelectedIndexChanged({ & $inspectSource })
    $cmbSrc.Add_TextChanged({ & $inspectSource })

    $btnApplyCarry.Add_Click({
        if (Test-LarpProcessRunning) {
            [System.Windows.Forms.MessageBox]::Show($cdlg, "Close running larp.exe / larp-diag.exe first.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $src = Normalize-FolderPath $cmbSrc.Text
        $done = New-Object System.Collections.Generic.List[string]
        try {
            if ($chkData.Checked) {
                $dstData = Join-Path $rootDir "data"
                Backup-CarryOverTarget $dstData
                Copy-Item -LiteralPath (Join-Path $src "data") -Destination $dstData -Recurse -Force
                $done.Add("data\ (copied)")
            }
            if ($chkCache.Checked) {
                $srcCache = Join-Path $src "cache"
                $dstCache = Join-Path $rootDir "cache"
                $sameDrive = ([System.IO.Path]::GetPathRoot($src).Equals([System.IO.Path]::GetPathRoot($rootDir), [System.StringComparison]::OrdinalIgnoreCase))
                Backup-CarryOverTarget $dstCache
                if ($sameDrive) {
                    [System.IO.Directory]::Move($srcCache, $dstCache)
                    $done.Add("cache\ (moved instantly)")
                } else {
                    $tmpCache = Join-Path $rootDir "cache.carrying"
                    if (Test-Path -LiteralPath $tmpCache) { Remove-Item -LiteralPath $tmpCache -Recurse -Force }
                    Copy-Item -LiteralPath $srcCache -Destination $tmpCache -Recurse -Force
                    [System.IO.Directory]::Move($tmpCache, $dstCache)
                    $done.Add("cache\ (copied atomically)")
                }
            }
            if ($chkControls.Checked) {
                $dstCtrl = Join-Path $rootDir "controls.ini"
                Backup-CarryOverTarget $dstCtrl
                Copy-Item -LiteralPath (Join-Path $src "controls.ini") -Destination $dstCtrl -Force
                $done.Add("controls.ini")
            }
            if ($chkCfg.Checked) {
                foreach ($cf in @("game-dir.txt", "user.env", "user.ps1")) {
                    $sFile = Join-Path $src $cf
                    if (Test-Path -LiteralPath $sFile -PathType Leaf) {
                        $dFile = Join-Path $rootDir $cf
                        Backup-CarryOverTarget $dFile
                        Copy-Item -LiteralPath $sFile -Destination $dFile -Force
                        $done.Add($cf)
                    }
                }
                $newGd = Get-SavedGameDir
                if ($newGd) { $txtGameDir.Text = $newGd }
            }
            if ($chkSdk.Checked) {
                foreach ($sub in @("bin\D3D12", "bin\dlss", "bin\fsr")) {
                    $sDir = Join-Path $src $sub
                    if (Test-Path -LiteralPath $sDir -PathType Container) {
                        $dDir = Join-Path $rootDir $sub
                        New-Item -ItemType Directory -Path $dDir -Force | Out-Null
                        Copy-Item -Path (Join-Path $sDir "*") -Destination $dDir -Recurse -Force
                        $done.Add($sub)
                    }
                }
                foreach ($f in @("bin\dxcompiler.dll", "bin\dxil.dll")) {
                    $sF = Join-Path $src $f
                    if (Test-Path -LiteralPath $sF -PathType Leaf) {
                        Copy-Item -LiteralPath $sF -Destination (Join-Path $rootDir $f) -Force
                        $done.Add($f)
                    }
                }
            }
            if ($done.Count -gt 0) {
                [void](Update-GameFolderStatus)
                [void](Update-DllStatus)
                Update-SystemBar -Reprobe
                [System.Windows.Forms.MessageBox]::Show($cdlg, ("Carried over successfully:`r`n  - " + ($done -join "`r`n  - ")), "Carry Over Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                $cdlg.Close()
            }
        } catch {
            [System.Windows.Forms.MessageBox]::Show($cdlg, "Carry over failed: $($_.Exception.Message)", "Carry Over Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
    })

    $btnCarryClose.Add_Click({ $cdlg.Close() })
    & $inspectSource
    [void]$cdlg.ShowDialog($form)
    if ($FirstStartPrompt -and $chkDontAsk.Checked) {
        $script:prefs.carryOverAsk = "never"
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    $cdlg.Dispose()
}

function Show-AdvancedTuningDialog([string]$CaptureTo = "") {
    $adlg = New-Object System.Windows.Forms.Form
    $adlg.Text = "ButterCreme Advanced Tuning & Tools"
    $adlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $adlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $adlg.ClientSize = New-Object System.Drawing.Size(620, 558)
    $adlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $adlg.MaximizeBox = $false
    $adlg.MinimizeBox = $false
    $adlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $adlg.BackColor = $colBg
    $adlg.ForeColor = $colText
    if ($form.Icon) { $adlg.Icon = $form.Icon }
    Enable-DarkTitleBar $adlg

    $aTitle = New-Object System.Windows.Forms.Label
    $aTitle.UseMnemonic = $false
    $aTitle.Text = "Advanced Display, Theme, Population, Memory & Launcher Tools"
    $aTitle.Font = $fontCardTit
    $aTitle.ForeColor = $colAccent
    $aTitle.Location = New-Object System.Drawing.Point(20, 12)
    $aTitle.AutoSize = $true
    $adlg.Controls.Add($aTitle)

    $pDisp = New-Object System.Windows.Forms.Panel
    $pDisp.Location = New-Object System.Drawing.Point(20, 44)
    $pDisp.Size = New-Object System.Drawing.Size(580, 152)
    $pDisp.BackColor = $colCard
    $pDisp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $adlg.Controls.Add($pDisp)

    $lDispHdr = New-Object System.Windows.Forms.Label
    $lDispHdr.UseMnemonic = $false
    $lDispHdr.Text = "DISPLAY, THEME & TEXTURE MEMORY OVERRIDES"
    $lDispHdr.Font = $fontCardTag
    $lDispHdr.ForeColor = $colAccent
    $lDispHdr.Location = New-Object System.Drawing.Point(12, 8)
    $lDispHdr.AutoSize = $true
    $pDisp.Controls.Add($lDispHdr)

    $lRes = New-Object System.Windows.Forms.Label
    $lRes.UseMnemonic = $false
    $lRes.Text = "Resolution (16:9 / UW / 16:10):"
    $lRes.Font = $fontBody
    $lRes.ForeColor = $colText
    $lRes.Location = New-Object System.Drawing.Point(12, 34)
    $lRes.Size = New-Object System.Drawing.Size(210, 22)
    $pDisp.Controls.Add($lRes)

    $cmbRes = New-Object System.Windows.Forms.ComboBox
    $cmbRes.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbRes.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbRes.Location = New-Object System.Drawing.Point(226, 31)
    $cmbRes.Size = New-Object System.Drawing.Size(338, 24)
    $cmbRes.Font = $fontSmall
    $cmbRes.BackColor = $colInputBg
    $cmbRes.ForeColor = $colText
    $resItems = @(
        "default",
        "1280x720", "1664x936", "1920x1080", "2560x1440", "3840x2160",
        "3440x1440",
        "1280x800", "1680x1050", "1920x1200", "2560x1600", "2880x1800", "3840x2400"
    )
    foreach ($r in $resItems) { [void]$cmbRes.Items.Add($r) }
    $resIdx = [Array]::IndexOf($resItems, [string]$script:prefs.resolution)
    $cmbRes.SelectedIndex = if ($resIdx -ge 0) { $resIdx } else { 0 }
    $pDisp.Controls.Add($cmbRes)

    $lMips = New-Object System.Windows.Forms.Label
    $lMips.UseMnemonic = $false
    $lMips.Text = "Kept Texture Mips Cap (MB):"
    $lMips.Font = $fontBody
    $lMips.ForeColor = $colText
    $lMips.Location = New-Object System.Drawing.Point(12, 68)
    $lMips.Size = New-Object System.Drawing.Size(210, 22)
    $pDisp.Controls.Add($lMips)

    $cmbMips = New-Object System.Windows.Forms.ComboBox
    $cmbMips.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbMips.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbMips.Location = New-Object System.Drawing.Point(226, 65)
    $cmbMips.Size = New-Object System.Drawing.Size(170, 24)
    $cmbMips.Font = $fontSmall
    $cmbMips.BackColor = $colInputBg
    $cmbMips.ForeColor = $colText
    $mipsItems = @("auto", "256", "512", "1024", "2048", "4096", "-1")
    foreach ($m in $mipsItems) { [void]$cmbMips.Items.Add($m) }
    $mIdx = [Array]::IndexOf($mipsItems, [string]$script:prefs.keptMipsMb)
    $cmbMips.SelectedIndex = if ($mIdx -ge 0) { $mIdx } else { 0 }
    $pDisp.Controls.Add($cmbMips)

    $lFov = New-Object System.Windows.Forms.Label
    $lFov.UseMnemonic = $false
    $lFov.Text = "FOV (0=Auto):"
    $lFov.Font = $fontBody
    $lFov.ForeColor = $colText
    $lFov.Location = New-Object System.Drawing.Point(406, 68)
    $lFov.Size = New-Object System.Drawing.Size(92, 22)
    $pDisp.Controls.Add($lFov)

    $numFov = New-Object System.Windows.Forms.NumericUpDown
    $numFov.Location = New-Object System.Drawing.Point(500, 65)
    $numFov.Size = New-Object System.Drawing.Size(64, 24)
    $numFov.Minimum = 0
    $numFov.Maximum = 120
    $numFov.Value = [Math]::Max(0, [Math]::Min(120, [int]$script:prefs.fov))
    $numFov.BackColor = $colInputBg
    $numFov.ForeColor = $colText
    $pDisp.Controls.Add($numFov)

    $lTheme = New-Object System.Windows.Forms.Label
    $lTheme.UseMnemonic = $false
    $lTheme.Text = "In-Game Menu & Overlay Theme:"
    $lTheme.Font = $fontBody
    $lTheme.ForeColor = $colText
    $lTheme.Location = New-Object System.Drawing.Point(12, 102)
    $lTheme.Size = New-Object System.Drawing.Size(210, 22)
    $pDisp.Controls.Add($lTheme)

    $cmbTheme = New-Object System.Windows.Forms.ComboBox
    $cmbTheme.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbTheme.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbTheme.Location = New-Object System.Drawing.Point(226, 99)
    $cmbTheme.Size = New-Object System.Drawing.Size(338, 24)
    $cmbTheme.Font = $fontSmall
    $cmbTheme.BackColor = $colInputBg
    $cmbTheme.ForeColor = $colText
    $themeKeys   = @("buttercreme", "velvet", "midnight", "obsidian", "frosting", "ingame")
    $themeLabels = @(
        "ButterCreme (Espresso + Gold + Berry - Default)",
        "Red Velvet (Dark Cocoa + Berry + Gold)",
        "Vice Night (Deep Night + Gold + Neon Berry)",
        "Obsidian (Minimal Charcoal + White)",
        "Light Frosting (Warm Cream + Caramel)",
        "In-Game F10 (Unlocked - use F10 Menu choice)"
    )
    foreach ($tl in $themeLabels) { [void]$cmbTheme.Items.Add($tl) }
    $curThemeKey = if ($script:prefs.PSObject.Properties['overlayTheme'] -and $script:prefs.overlayTheme) { [string]$script:prefs.overlayTheme } else { "buttercreme" }
    $tIdx = [Array]::IndexOf($themeKeys, $curThemeKey)
    $cmbTheme.SelectedIndex = if ($tIdx -ge 0) { $tIdx } else { 0 }
    $pDisp.Controls.Add($cmbTheme)

    $lThemeHint = New-Object System.Windows.Forms.Label
    $lThemeHint.UseMnemonic = $false
    $lThemeHint.Text = "Applies to Painted F10, Classic F10, F9 overlays & compile banner (0% shader cache impact)."
    $lThemeHint.Font = $fontSmall
    $lThemeHint.ForeColor = $colMuted
    $lThemeHint.Location = New-Object System.Drawing.Point(12, 128)
    $lThemeHint.Size = New-Object System.Drawing.Size(556, 18)
    $pDisp.Controls.Add($lThemeHint)

    # Population & Draw Distance Card
    $pPop = New-Object System.Windows.Forms.Panel
    $pPop.Location = New-Object System.Drawing.Point(20, 204)
    $pPop.Size = New-Object System.Drawing.Size(580, 128)
    $pPop.BackColor = $colCard
    $pPop.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $adlg.Controls.Add($pPop)

    $lPopHdr = New-Object System.Windows.Forms.Label
    $lPopHdr.UseMnemonic = $false
    $lPopHdr.Text = "LIVE DRAW DISTANCE & POPULATION DENSITY (100% = STOCK)"
    $lPopHdr.Font = $fontCardTag
    $lPopHdr.ForeColor = $colAccent
    $lPopHdr.Location = New-Object System.Drawing.Point(12, 8)
    $lPopHdr.AutoSize = $true
    $pPop.Controls.Add($lPopHdr)

    $lDraw = New-Object System.Windows.Forms.Label
    $lDraw.Text = "Draw Distance Scale (%):"; $lDraw.Font = $fontBody; $lDraw.ForeColor = $colText; $lDraw.Location = New-Object System.Drawing.Point(12, 34); $lDraw.Size = New-Object System.Drawing.Size(190, 22)
    $pPop.Controls.Add($lDraw)
    $numDraw = New-Object System.Windows.Forms.NumericUpDown
    $numDraw.Location = New-Object System.Drawing.Point(210, 31); $numDraw.Size = New-Object System.Drawing.Size(76, 24); $numDraw.Minimum = 50; $numDraw.Maximum = 200; $numDraw.Increment = 5; $numDraw.Value = [int]$script:prefs.drawScale; $numDraw.BackColor = $colInputBg; $numDraw.ForeColor = $colText
    $pPop.Controls.Add($numDraw)

    $lCrowd = New-Object System.Windows.Forms.Label
    $lCrowd.Text = "Crowd Density (%):"; $lCrowd.Font = $fontBody; $lCrowd.ForeColor = $colText; $lCrowd.Location = New-Object System.Drawing.Point(12, 66); $lCrowd.Size = New-Object System.Drawing.Size(190, 22)
    $pPop.Controls.Add($lCrowd)
    $numCrowd = New-Object System.Windows.Forms.NumericUpDown
    $numCrowd.Location = New-Object System.Drawing.Point(210, 63); $numCrowd.Size = New-Object System.Drawing.Size(76, 24); $numCrowd.Minimum = 0; $numCrowd.Maximum = 150; $numCrowd.Increment = 10; $numCrowd.Value = [int]$script:prefs.crowdDensity; $numCrowd.BackColor = $colInputBg; $numCrowd.ForeColor = $colText
    $pPop.Controls.Add($numCrowd)

    $lTraffic = New-Object System.Windows.Forms.Label
    $lTraffic.Text = "Traffic Density (%):"; $lTraffic.Font = $fontBody; $lTraffic.ForeColor = $colText; $lTraffic.Location = New-Object System.Drawing.Point(12, 98); $lTraffic.Size = New-Object System.Drawing.Size(190, 22)
    $pPop.Controls.Add($lTraffic)
    $numTraffic = New-Object System.Windows.Forms.NumericUpDown
    $numTraffic.Location = New-Object System.Drawing.Point(210, 95); $numTraffic.Size = New-Object System.Drawing.Size(76, 24); $numTraffic.Minimum = 0; $numTraffic.Maximum = 150; $numTraffic.Increment = 10; $numTraffic.Value = [int]$script:prefs.trafficDensity; $numTraffic.BackColor = $colInputBg; $numTraffic.ForeColor = $colText
    $pPop.Controls.Add($numTraffic)

    $lPopTip = New-Object System.Windows.Forms.Label
    $lPopTip.UseMnemonic = $false
    $lPopTip.Text = "Also adjustable live in-game via F10 menu.`r`nLower crowd/traffic on CPU-limited rigs for higher 1% / 0.1% lows."
    $lPopTip.Font = $fontSmall
    $lPopTip.ForeColor = $colMuted
    $lPopTip.Location = New-Object System.Drawing.Point(306, 42)
    $lPopTip.Size = New-Object System.Drawing.Size(260, 60)
    $pPop.Controls.Add($lPopTip)

    # Feature Toggles Card
    $pTog = New-Object System.Windows.Forms.Panel
    $pTog.Location = New-Object System.Drawing.Point(20, 340)
    $pTog.Size = New-Object System.Drawing.Size(580, 98)
    $pTog.BackColor = $colCard
    $pTog.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $adlg.Controls.Add($pTog)

    $chkUltimate = New-Object System.Windows.Forms.CheckBox
    $chkUltimate.UseMnemonic = $false
    $chkUltimate.Text = "Ultimate Edition Entitlement (LARP_OWNED=9PN4LLBR8RCH)"
    $chkUltimate.Font = $fontBody
    $chkUltimate.ForeColor = $colText
    $chkUltimate.Location = New-Object System.Drawing.Point(12, 10)
    $chkUltimate.AutoSize = $true
    $chkUltimate.Checked = [bool]$script:prefs.ultimateEdition
    $pTog.Controls.Add($chkUltimate)

    $chkAutoMin = New-Object System.Windows.Forms.CheckBox
    $chkAutoMin.UseMnemonic = $false
    $chkAutoMin.Text = "Auto-minimize launcher while game runs (restore automatically on exit)"
    $chkAutoMin.Font = $fontBody
    $chkAutoMin.ForeColor = $colText
    $chkAutoMin.Location = New-Object System.Drawing.Point(12, 38)
    $chkAutoMin.AutoSize = $true
    $chkAutoMin.Checked = [bool]$script:prefs.autoMinimize
    $pTog.Controls.Add($chkAutoMin)

    $chkMfgOn = New-Object System.Windows.Forms.CheckBox
    $chkMfgOn.UseMnemonic = $false
    $chkMfgOn.Text = "Enable opt-in MFG-Unlocker (requires bin\mfg\MFGUnlocker.dll via Download DLLs)"
    $chkMfgOn.Font = $fontSmall
    $chkMfgOn.ForeColor = $colMuted
    $chkMfgOn.Location = New-Object System.Drawing.Point(12, 66)
    $chkMfgOn.AutoSize = $true
    $chkMfgOn.Checked = [bool]$script:prefs.enableMfgUnlocker
    $pTog.Controls.Add($chkMfgOn)

    # Utility Tools Row
    $btnCarryOver = New-Object System.Windows.Forms.Button
    $btnCarryOver.Text = "Carry Over Prior Install..."
    $btnCarryOver.Font = $fontSmall
    $btnCarryOver.Location = New-Object System.Drawing.Point(20, 450)
    $btnCarryOver.Size = New-Object System.Drawing.Size(172, 32)
    $btnCarryOver.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCarryOver.FlatAppearance.BorderColor = $colAccent
    $btnCarryOver.BackColor = $colBtnBlue
    $btnCarryOver.ForeColor = $colText
    $btnCarryOver.Cursor = [System.Windows.Forms.Cursors]::Hand
    $adlg.Controls.Add($btnCarryOver)

    $btnEditEnv = New-Object System.Windows.Forms.Button
    $btnEditEnv.Text = "Edit user.env"
    $btnEditEnv.Font = $fontSmall
    $btnEditEnv.Location = New-Object System.Drawing.Point(202, 450)
    $btnEditEnv.Size = New-Object System.Drawing.Size(112, 32)
    $btnEditEnv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnEditEnv.FlatAppearance.BorderColor = $colBorder
    $btnEditEnv.BackColor = $colBtnSec
    $btnEditEnv.ForeColor = $colText
    $btnEditEnv.Cursor = [System.Windows.Forms.Cursors]::Hand
    $adlg.Controls.Add($btnEditEnv)

    $btnNvDxCache = New-Object System.Windows.Forms.Button
    $btnNvDxCache.Text = "NVIDIA Heap + DXCache"
    $btnNvDxCache.Font = $fontSmall
    $btnNvDxCache.Location = New-Object System.Drawing.Point(324, 450)
    $btnNvDxCache.Size = New-Object System.Drawing.Size(158, 32)
    $btnNvDxCache.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnNvDxCache.FlatAppearance.BorderColor = $colBorder
    $btnNvDxCache.BackColor = $colBtnSec
    $btnNvDxCache.ForeColor = $colText
    $btnNvDxCache.Enabled = $script:gpuInfo.IsNvidia
    $btnNvDxCache.Cursor = [System.Windows.Forms.Cursors]::Hand
    $adlg.Controls.Add($btnNvDxCache)

    $btnResetAdv = New-Object System.Windows.Forms.Button
    $btnResetAdv.Text = "Reset Defaults"
    $btnResetAdv.Font = $fontSmall
    $btnResetAdv.Location = New-Object System.Drawing.Point(492, 450)
    $btnResetAdv.Size = New-Object System.Drawing.Size(108, 32)
    $btnResetAdv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnResetAdv.FlatAppearance.BorderColor = $colBorder
    $btnResetAdv.BackColor = $colBtnSec
    $btnResetAdv.ForeColor = $colText
    $btnResetAdv.Cursor = [System.Windows.Forms.Cursors]::Hand
    $adlg.Controls.Add($btnResetAdv)

    $btnSaveAdv = New-Object System.Windows.Forms.Button
    $btnSaveAdv.UseMnemonic = $false
    $btnSaveAdv.Text = "Save & Close"
    $btnSaveAdv.Font = $fontBtn
    $btnSaveAdv.Location = New-Object System.Drawing.Point(456, 502)
    $btnSaveAdv.Size = New-Object System.Drawing.Size(144, 36)
    $btnSaveAdv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSaveAdv.FlatAppearance.BorderSize = 0
    $btnSaveAdv.BackColor = $colLaunch
    $btnSaveAdv.ForeColor = $colAccentFg
    $btnSaveAdv.Cursor = [System.Windows.Forms.Cursors]::Hand
    $adlg.Controls.Add($btnSaveAdv)

    $btnCarryOver.Add_Click({ Show-CarryOverDialog })
    $btnEditEnv.Add_Click({
        $ue = Join-Path $rootDir "user.env"
        if (-not (Test-Path -LiteralPath $ue -PathType Leaf)) {
            $tpl = @(
                "# ButterCreme FullNative update-safe custom environment overrides",
                "# Put comments on their own line (# or ;). Empty value unsets a preset var.",
                "# Examples:",
                "# LARP_GAME_LANGUAGE=en-US",
                "# LARP_OVERLAY_THEME=buttercreme",
                "# LARP_MOUSE_THREAD=1",
                "# LARP_REFLEX="
            ) -join "`r`n"
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($ue, $tpl + "`r`n", $utf8NoBom)
        }
        Start-Process notepad.exe -ArgumentList "`"$ue`""
    })
    $btnNvDxCache.Add_Click({
        $rec = $script:gpuInfo.RecHeapMb
        $ans = [System.Windows.Forms.MessageBox]::Show($adlg, "Apply NVIDIA Shader Heap ($rec MiB) AND isolated unlimited DXCache in .\cache\ (Admin UAC)?", "NVIDIA Profile + DXCache", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            [void](Invoke-NvidiaHeapFix -TargetMb $rec -IsolateDxCache)
            Update-NvidiaBadge
            Update-SystemBar -Reprobe
        }
    })
    $btnResetAdv.Add_Click({
        $cmbRes.SelectedIndex = 0
        $cmbMips.SelectedIndex = 0
        $cmbTheme.SelectedIndex = 0
        $numFov.Value = 0
        $numDraw.Value = 100
        $numCrowd.Value = 100
        $numTraffic.Value = 100
        $chkUltimate.Checked = $false
        $chkAutoMin.Checked = $true
        $chkMfgOn.Checked = $false
    })
    $btnSaveAdv.Add_Click({
        $script:prefs.resolution = [string]$cmbRes.SelectedItem
        $script:prefs.keptMipsMb = [string]$cmbMips.SelectedItem
        $selThemeIdx = if ($cmbTheme.SelectedIndex -ge 0 -and $cmbTheme.SelectedIndex -lt $themeKeys.Count) { $cmbTheme.SelectedIndex } else { 0 }
        $script:prefs.overlayTheme = $themeKeys[$selThemeIdx]
        $script:prefs.fov = [int]$numFov.Value
        $script:prefs.drawScale = [int]$numDraw.Value
        $script:prefs.crowdDensity = [int]$numCrowd.Value
        $script:prefs.trafficDensity = [int]$numTraffic.Value
        $script:prefs.ultimateEdition = $chkUltimate.Checked
        $script:prefs.autoMinimize = $chkAutoMin.Checked
        $script:prefs.enableMfgUnlocker = $chkMfgOn.Checked
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        $adlg.Close()
    })

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $adlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $ab = New-Object System.Drawing.Bitmap($adlg.Width, $adlg.Height)
            $adlg.DrawToBitmap($ab, (New-Object System.Drawing.Rectangle(0, 0, $adlg.Width, $adlg.Height)))
            $ab.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $ab.Dispose()
            $adlg.Close()
        })
    }

    [void]$adlg.ShowDialog($form)
    $adlg.Dispose()
}

function Show-SaveManagerDialog([string]$CaptureTo = "") {
    $svdlg = New-Object System.Windows.Forms.Form
    $svdlg.Text = "ButterCreme Save Manager & Backups"
    $svdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $svdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $svdlg.ClientSize = New-Object System.Drawing.Size(700, 560)
    $svdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $svdlg.MaximizeBox = $false
    $svdlg.MinimizeBox = $false
    $svdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $svdlg.BackColor = $colBg
    $svdlg.ForeColor = $colText
    Enable-DarkTitleBar $svdlg

    $defaultSavesDir = Join-Path $rootDir "data\7952987A\saves"
    $saveSetsRoot = Join-Path $rootDir "save-sets"
    $backupsRoot = Join-Path $rootDir "backups"

    $getActiveSavesDir = {
        if ($script:prefs -and -not [string]::IsNullOrWhiteSpace($script:prefs.savesDir) -and (Test-SafeDataDir $script:prefs.savesDir)) {
            return (Normalize-FolderPath $script:prefs.savesDir)
        }
        return $defaultSavesDir
    }

    $backupActiveSaves = {
        $src = & $getActiveSavesDir
        if (-not (Test-Path -LiteralPath $src -PathType Container)) { return "" }
        $files = @(Get-ChildItem -LiteralPath $src -File -ErrorAction SilentlyContinue)
        if ($files.Count -eq 0) { return "" }
        $ts = Get-Date -Format "yyyyMMdd-HHmmss"
        $dst = Join-Path $backupsRoot "saves-$ts"
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        Copy-Item -Path (Join-Path $src "*") -Destination $dst -Recurse -Force -ErrorAction SilentlyContinue
        return $dst
    }

    $svTitle = New-Object System.Windows.Forms.Label
    $svTitle.UseMnemonic = $false
    $svTitle.Text = "Save Manager, Automatic Backups & Named Save Sets"
    $svTitle.Font = $fontCardTit
    $svTitle.ForeColor = $colText
    $svTitle.Location = New-Object System.Drawing.Point(20, 12)
    $svTitle.AutoSize = $true
    $svdlg.Controls.Add($svTitle)

    # Custom LARP_SAVES_DIR strip
    $pDir = New-Object System.Windows.Forms.Panel
    $pDir.Location = New-Object System.Drawing.Point(20, 42)
    $pDir.Size = New-Object System.Drawing.Size(660, 62)
    $pDir.BackColor = $colCard
    $pDir.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $svdlg.Controls.Add($pDir)

    $lblDirHdr = New-Object System.Windows.Forms.Label
    $lblDirHdr.UseMnemonic = $false
    $lblDirHdr.Text = "ACTIVE SAVES FOLDER (LARP_SAVES_DIR override optional):"
    $lblDirHdr.Font = $fontCardTag
    $lblDirHdr.ForeColor = $colAccent
    $lblDirHdr.Location = New-Object System.Drawing.Point(12, 6)
    $lblDirHdr.AutoSize = $true
    $pDir.Controls.Add($lblDirHdr)

    $txtSavesDir = New-Object System.Windows.Forms.TextBox
    $txtSavesDir.Location = New-Object System.Drawing.Point(12, 27)
    $txtSavesDir.Size = New-Object System.Drawing.Size(440, 24)
    $txtSavesDir.ReadOnly = $true
    $txtSavesDir.TabStop = $false
    $txtSavesDir.Font = $fontSmall
    $txtSavesDir.BackColor = $colInputBg
    $txtSavesDir.ForeColor = $colText
    $txtSavesDir.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pDir.Controls.Add($txtSavesDir)

    $btnPickSaves = New-Object System.Windows.Forms.Button
    $btnPickSaves.Text = "Change..."
    $btnPickSaves.Font = $fontSmall
    $btnPickSaves.Location = New-Object System.Drawing.Point(460, 26)
    $btnPickSaves.Size = New-Object System.Drawing.Size(92, 25)
    $btnPickSaves.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnPickSaves.FlatAppearance.BorderColor = $colBorder
    $btnPickSaves.BackColor = $colBtnSec
    $btnPickSaves.ForeColor = $colText
    $btnPickSaves.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pDir.Controls.Add($btnPickSaves)

    $btnResetSaves = New-Object System.Windows.Forms.Button
    $btnResetSaves.Text = "Default"
    $btnResetSaves.Font = $fontSmall
    $btnResetSaves.Location = New-Object System.Drawing.Point(560, 26)
    $btnResetSaves.Size = New-Object System.Drawing.Size(86, 25)
    $btnResetSaves.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnResetSaves.FlatAppearance.BorderColor = $colBorder
    $btnResetSaves.BackColor = $colBtnSec
    $btnResetSaves.ForeColor = $colText
    $btnResetSaves.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pDir.Controls.Add($btnResetSaves)

    # Current Saves List
    $lblCurSv = New-Object System.Windows.Forms.Label
    $lblCurSv.UseMnemonic = $false
    $lblCurSv.Text = "CURRENT SAVE SLOTS / FILES:"
    $lblCurSv.Font = $fontCardTag
    $lblCurSv.ForeColor = $colAccent
    $lblCurSv.Location = New-Object System.Drawing.Point(20, 114)
    $lblCurSv.AutoSize = $true
    $svdlg.Controls.Add($lblCurSv)

    $lstCurSaves = New-Object System.Windows.Forms.ListBox
    $lstCurSaves.Location = New-Object System.Drawing.Point(20, 134)
    $lstCurSaves.Size = New-Object System.Drawing.Size(660, 148)
    $lstCurSaves.Font = New-Object System.Drawing.Font("Consolas", 9)
    $lstCurSaves.BackColor = $colInputBg
    $lstCurSaves.ForeColor = $colText
    $lstCurSaves.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $svdlg.Controls.Add($lstCurSaves)

    # Named Save Sets & Backups
    $lblSets = New-Object System.Windows.Forms.Label
    $lblSets.UseMnemonic = $false
    $lblSets.Text = "NAMED SAVE SETS (save-sets\) & AUTOMATIC BACKUPS (backups\):"
    $lblSets.Font = $fontCardTag
    $lblSets.ForeColor = $colAccent
    $lblSets.Location = New-Object System.Drawing.Point(20, 292)
    $lblSets.AutoSize = $true
    $svdlg.Controls.Add($lblSets)

    $lstSets = New-Object System.Windows.Forms.ListBox
    $lstSets.Location = New-Object System.Drawing.Point(20, 312)
    $lstSets.Size = New-Object System.Drawing.Size(660, 132)
    $lstSets.Font = New-Object System.Drawing.Font("Consolas", 9)
    $lstSets.BackColor = $colInputBg
    $lstSets.ForeColor = $colText
    $lstSets.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $svdlg.Controls.Add($lstSets)

    $lblSetName = New-Object System.Windows.Forms.Label
    $lblSetName.UseMnemonic = $false
    $lblSetName.Text = "New Set Name:"
    $lblSetName.Font = $fontSmall
    $lblSetName.ForeColor = $colMuted
    $lblSetName.Location = New-Object System.Drawing.Point(20, 456)
    $lblSetName.AutoSize = $true
    $svdlg.Controls.Add($lblSetName)

    $txtSetName = New-Object System.Windows.Forms.TextBox
    $txtSetName.Location = New-Object System.Drawing.Point(116, 453)
    $txtSetName.Size = New-Object System.Drawing.Size(210, 24)
    $txtSetName.Font = $fontSmall
    $txtSetName.BackColor = $colInputBg
    $txtSetName.ForeColor = $colText
    $txtSetName.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtSetName.Text = "save-set-" + (Get-Date -Format "yyyyMMdd")
    $svdlg.Controls.Add($txtSetName)

    $btnSaveSet = New-Object System.Windows.Forms.Button
    $btnSaveSet.Text = "Save Current as Set"
    $btnSaveSet.Font = $fontSmall
    $btnSaveSet.Location = New-Object System.Drawing.Point(334, 451)
    $btnSaveSet.Size = New-Object System.Drawing.Size(148, 28)
    $btnSaveSet.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSaveSet.FlatAppearance.BorderColor = $colAccent
    $btnSaveSet.BackColor = $colBtnBlue
    $btnSaveSet.ForeColor = $colText
    $btnSaveSet.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnSaveSet)

    $btnRestoreSet = New-Object System.Windows.Forms.Button
    $btnRestoreSet.Text = "Restore Selected (Auto-Backup)"
    $btnRestoreSet.Font = $fontSmall
    $btnRestoreSet.Location = New-Object System.Drawing.Point(490, 451)
    $btnRestoreSet.Size = New-Object System.Drawing.Size(190, 28)
    $btnRestoreSet.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRestoreSet.FlatAppearance.BorderColor = $colWarnFg
    $btnRestoreSet.BackColor = $colWarnBg
    $btnRestoreSet.ForeColor = $colWarnFg
    $btnRestoreSet.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnRestoreSet)

    $btnBackupNow = New-Object System.Windows.Forms.Button
    $btnBackupNow.Text = "Backup Now"
    $btnBackupNow.Font = $fontBtn
    $btnBackupNow.Location = New-Object System.Drawing.Point(20, 504)
    $btnBackupNow.Size = New-Object System.Drawing.Size(128, 34)
    $btnBackupNow.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBackupNow.FlatAppearance.BorderColor = $colBorder
    $btnBackupNow.BackColor = $colBtnSec
    $btnBackupNow.ForeColor = $colText
    $btnBackupNow.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnBackupNow)

    $btnOpenSavesDir = New-Object System.Windows.Forms.Button
    $btnOpenSavesDir.Text = "Open Saves Folder"
    $btnOpenSavesDir.Font = $fontSmall
    $btnOpenSavesDir.Location = New-Object System.Drawing.Point(158, 504)
    $btnOpenSavesDir.Size = New-Object System.Drawing.Size(142, 34)
    $btnOpenSavesDir.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenSavesDir.FlatAppearance.BorderColor = $colBorder
    $btnOpenSavesDir.BackColor = $colBtnSec
    $btnOpenSavesDir.ForeColor = $colText
    $btnOpenSavesDir.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnOpenSavesDir)

    $btnSvClose = New-Object System.Windows.Forms.Button
    $btnSvClose.Text = "Close"
    $btnSvClose.Font = $fontBtn
    $btnSvClose.Location = New-Object System.Drawing.Point(574, 504)
    $btnSvClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnSvClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSvClose.FlatAppearance.BorderColor = $colBorder
    $btnSvClose.BackColor = $colBtnSec
    $btnSvClose.ForeColor = $colText
    $btnSvClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnSvClose)

    $setEntries = New-Object System.Collections.Generic.List[object]
    $refreshSavesUi = {
        $activeDir = & $getActiveSavesDir
        $txtSavesDir.Text = $activeDir
        $lstCurSaves.Items.Clear()
        if (Test-Path -LiteralPath $activeDir -PathType Container) {
            $files = @(Get-ChildItem -LiteralPath $activeDir -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
            if ($files.Count -eq 0) {
                [void]$lstCurSaves.Items.Add("(No save files found in active saves folder yet)")
            } else {
                foreach ($f in $files) {
                    $hdr = ""
                    try {
                        $fs = [System.IO.File]::OpenRead($f.FullName)
                        try {
                            $buf = New-Object byte[] 16
                            $n = $fs.Read($buf, 0, 16)
                            if ($n -ge 4) {
                                $tag = [System.Text.Encoding]::ASCII.GetString($buf, 0, 4) -replace '[^\x20-\x7E]', '.'
                                $hdr = " [$tag]"
                            }
                        } finally { $fs.Dispose() }
                    } catch {}
                    $kb = [math]::Round($f.Length / 1KB, 1)
                    [void]$lstCurSaves.Items.Add(("{0,-34} {1,8} KB   {2}{3}" -f $f.Name, $kb, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm"), $hdr))
                }
            }
        } else {
            [void]$lstCurSaves.Items.Add("(Saves folder does not exist yet - will be created when the game saves)")
        }

        $lstSets.Items.Clear()
        $setEntries.Clear()
        foreach ($pair in @(@("SET", $saveSetsRoot), @("BACKUP", $backupsRoot))) {
            $kind = $pair[0]; $base = $pair[1]
            if (Test-Path -LiteralPath $base -PathType Container) {
                foreach ($d in (Get-ChildItem -LiteralPath $base -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
                    $cnt = @(Get-ChildItem -LiteralPath $d.FullName -File -Recurse -ErrorAction SilentlyContinue).Count
                    $setEntries.Add([PSCustomObject]@{ Kind = $kind; Name = $d.Name; Path = $d.FullName; Files = $cnt })
                    [void]$lstSets.Items.Add(("[{0,-6}] {1,-32} ({2} file(s), {3})" -f $kind, $d.Name, $cnt, $d.LastWriteTime.ToString("yyyy-MM-dd HH:mm")))
                }
            }
        }
        if ($lstSets.Items.Count -eq 0) {
            [void]$lstSets.Items.Add("(No named save sets or backups yet - click 'Backup Now' or 'Save Current as Set')")
        }
    }

    $btnPickSaves.Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fbd.Description = "Select custom saves folder (LARP_SAVES_DIR)"
        $fbd.ShowNewFolderButton = $true
        $cur = & $getActiveSavesDir
        if (Test-Path -LiteralPath $cur -PathType Container) { $fbd.SelectedPath = $cur }
        if ($fbd.ShowDialog($svdlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            $cand = Normalize-FolderPath $fbd.SelectedPath
            if (-not (Test-SafeDataDir $cand)) {
                [System.Windows.Forms.MessageBox]::Show($svdlg, "Refused unsafe system/root folder: $cand`r`nPick a dedicated user folder instead.", "Unsafe Folder", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            } else {
                $script:prefs.savesDir = $cand
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                & $refreshSavesUi
            }
        }
        $fbd.Dispose()
    })

    $btnResetSaves.Add_Click({
        $script:prefs.savesDir = ""
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        & $refreshSavesUi
    })

    $btnBackupNow.Add_Click({
        $bk = & $backupActiveSaves
        if ($bk) {
            & $refreshSavesUi
            [System.Windows.Forms.MessageBox]::Show($svdlg, "Saved automatic backup to:`r`n$bk", "Backup Created", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        } else {
            [System.Windows.Forms.MessageBox]::Show($svdlg, "Active saves folder has no files to back up.", "Nothing to Back Up", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        }
    })

    $btnSaveSet.Add_Click({
        $rawName = $txtSetName.Text.Trim()
        $cleanName = ($rawName -replace '[^A-Za-z0-9_\- ]', '').Trim()
        if ([string]::IsNullOrWhiteSpace($cleanName)) {
            [System.Windows.Forms.MessageBox]::Show($svdlg, "Enter a valid name for the save set (letters, digits, dashes, underscores).", "Invalid Name", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $src = & $getActiveSavesDir
        if (-not (Test-Path -LiteralPath $src -PathType Container) -or @(Get-ChildItem -LiteralPath $src -File -ErrorAction SilentlyContinue).Count -eq 0) {
            [System.Windows.Forms.MessageBox]::Show($svdlg, "No files in active saves folder to snapshot.", "No Saves", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            return
        }
        $dst = Join-Path $saveSetsRoot $cleanName
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        Copy-Item -Path (Join-Path $src "*") -Destination $dst -Recurse -Force -ErrorAction SilentlyContinue
        & $refreshSavesUi
        [System.Windows.Forms.MessageBox]::Show($svdlg, "Saved snapshot '$cleanName' into save-sets\.", "Save Set Created", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    })

    $btnRestoreSet.Add_Click({
        if (Test-LarpProcessRunning) {
            [System.Windows.Forms.MessageBox]::Show($svdlg, "Close running larp.exe before restoring saves.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $idx = $lstSets.SelectedIndex
        if ($idx -lt 0 -or $idx -ge $setEntries.Count) {
            [System.Windows.Forms.MessageBox]::Show($svdlg, "Select a save set or backup from the list first.", "Nothing Selected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            return
        }
        $chosen = $setEntries[$idx]
        $ans = [System.Windows.Forms.MessageBox]::Show($svdlg, "Restore '$($chosen.Name)' ($($chosen.Files) file(s)) into your active saves folder?`r`n`r`nYour current saves will be backed up automatically to backups\saves-<timestamp> first.", "Confirm Save Restore", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        $bk = & $backupActiveSaves
        $dst = & $getActiveSavesDir
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        Copy-Item -Path (Join-Path $chosen.Path "*") -Destination $dst -Recurse -Force -ErrorAction SilentlyContinue
        & $refreshSavesUi
        $bkNote = if ($bk) { "`r`nPrevious saves backed up to: $bk" } else { "" }
        [System.Windows.Forms.MessageBox]::Show($svdlg, "Restored '$($chosen.Name)' successfully!$bkNote", "Restore Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    })

    $btnOpenSavesDir.Add_Click({
        $d = & $getActiveSavesDir
        New-Item -ItemType Directory -Path $d -Force | Out-Null
        Start-Process explorer.exe -ArgumentList "`"$d`""
    })
    $btnSvClose.Add_Click({ $svdlg.Close() })

    & $refreshSavesUi
    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $svdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($svdlg.Width, $svdlg.Height)
            $svdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $svdlg.Width, $svdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $svdlg.Close()
        })
    }
    [void]$svdlg.ShowDialog($form)
    $svdlg.Dispose()
}

function Show-FixProblemsDialog([string]$CaptureTo = "") {
    $fdlg = New-Object System.Windows.Forms.Form
    $fdlg.Text = "ButterCreme Fix Problems Wizard & Live Logs"
    $fdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $fdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $fdlg.ClientSize = New-Object System.Drawing.Size(720, 580)
    $fdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $fdlg.MaximizeBox = $false
    $fdlg.MinimizeBox = $false
    $fdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $fdlg.BackColor = $colBg
    $fdlg.ForeColor = $colText
    Enable-DarkTitleBar $fdlg

    # Custom dark-themed tab header bar
    $btnTabFix = New-Object System.Windows.Forms.Button
    $btnTabFix.Text = "Fix Problems (Symptoms)"
    $btnTabFix.Font = $fontBtn
    $btnTabFix.Location = New-Object System.Drawing.Point(20, 14)
    $btnTabFix.Size = New-Object System.Drawing.Size(210, 32)
    $btnTabFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTabFix.FlatAppearance.BorderColor = $colAccent
    $btnTabFix.BackColor = $colBtnBlue
    $btnTabFix.ForeColor = [System.Drawing.Color]::White
    $btnTabFix.Cursor = [System.Windows.Forms.Cursors]::Hand
    $fdlg.Controls.Add($btnTabFix)

    $btnTabLogs = New-Object System.Windows.Forms.Button
    $btnTabLogs.Text = "Live Console / Logs"
    $btnTabLogs.Font = $fontBtn
    $btnTabLogs.Location = New-Object System.Drawing.Point(238, 14)
    $btnTabLogs.Size = New-Object System.Drawing.Size(190, 32)
    $btnTabLogs.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTabLogs.FlatAppearance.BorderColor = $colBorder
    $btnTabLogs.BackColor = $colBtnSec
    $btnTabLogs.ForeColor = $colText
    $btnTabLogs.Cursor = [System.Windows.Forms.Cursors]::Hand
    $fdlg.Controls.Add($btnTabLogs)

    # Panel 1: Symptom Wizard
    $pFix = New-Object System.Windows.Forms.Panel
    $pFix.Location = New-Object System.Drawing.Point(20, 56)
    $pFix.Size = New-Object System.Drawing.Size(680, 464)
    $pFix.BackColor = $colBg
    $fdlg.Controls.Add($pFix)

    $symptoms = @(
        @{ Title = "Crashes after loading / GPU Device Removed (0x887A0005)"; Desc = "Raise NVIDIA Shader Heap + Isolated Unlimited DXCache (or raise Windows TDR to 10s)."; Btn = "Fix GPU Heap / TDR"; Action = "gpu_heap" },
        @{ Title = "Out of memory / Paging file too small (Error 1455)"; Desc = "Set Windows Pagefile on $($env:SystemDrive) to System Managed (requires Admin UAC + reboot)."; Btn = "Fix Pagefile (Admin)"; Action = "pagefile" },
        @{ Title = "Black screen / Wrong GPU / Integrated graphics active"; Desc = "Register both larp.exe & larp-diag.exe as High-Perf GPU and enable Windows Dev Mode."; Btn = "Fix GPU + Dev Mode"; Action = "highperf_dev" },
        @{ Title = "Visual glitches / Broken shadows / Stale shader cache"; Desc = "Remove unrecognized foreign shaders in bin\shader-replace\ or re-warm shaders offline."; Btn = "Audit & Clean Shaders"; Action = "clean_shaders" },
        @{ Title = "Won't start / Missing DLLs / Crash during boot"; Desc = "Verify required SDK DLLs (D3D12 Agility, DXC, DLSS/FSR) or launch Safe Mode."; Btn = "Check Runtime DLLs"; Action = "dlls" }
    )
    $sy = 4
    foreach ($sym in $symptoms) {
        $card = New-Object System.Windows.Forms.Panel
        $card.Location = New-Object System.Drawing.Point(0, $sy)
        $card.Size = New-Object System.Drawing.Size(680, 82)
        $card.BackColor = $colCard
        $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

        $lt = New-Object System.Windows.Forms.Label
        $lt.UseMnemonic = $false
        $lt.Text = $sym.Title
        $lt.Font = $fontBtn
        $lt.ForeColor = $colText
        $lt.Location = New-Object System.Drawing.Point(12, 10)
        $lt.Size = New-Object System.Drawing.Size(478, 22)
        $card.Controls.Add($lt)

        $ld = New-Object System.Windows.Forms.Label
        $ld.UseMnemonic = $false
        $ld.Text = $sym.Desc
        $ld.Font = $fontSmall
        $ld.ForeColor = $colMuted
        $ld.Location = New-Object System.Drawing.Point(12, 34)
        $ld.Size = New-Object System.Drawing.Size(478, 38)
        $card.Controls.Add($ld)

        $ba = New-Object System.Windows.Forms.Button
        $ba.UseMnemonic = $false
        $ba.Text = $sym.Btn
        $ba.Font = $fontSmall
        $ba.Tag = $sym.Action
        $ba.Location = New-Object System.Drawing.Point(500, 24)
        $ba.Size = New-Object System.Drawing.Size(166, 32)
        $ba.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $ba.FlatAppearance.BorderColor = $colAccent
        $ba.BackColor = $colBtnBlue
        $ba.ForeColor = $colText
        $ba.Cursor = [System.Windows.Forms.Cursors]::Hand
        $ba.Add_Click({
            param($s, $e)
            switch ([string]$s.Tag) {
                "gpu_heap" {
                    if ($script:gpuInfo.IsNvidia) {
                        $rec = $script:gpuInfo.RecHeapMb
                        if ([System.Windows.Forms.MessageBox]::Show($fdlg, "Apply NVIDIA Shader Heap ($rec MiB) + Isolated DXCache (Admin UAC)?", "Fix GPU Heap", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                            [void](Invoke-NvidiaHeapFix -TargetMb $rec -IsolateDxCache)
                            Update-NvidiaBadge; Update-SystemBar -Reprobe
                        }
                    } else {
                        if ([System.Windows.Forms.MessageBox]::Show($fdlg, "Raise Windows GPU TDR timeout to 10s+ (Admin UAC + reboot)?", "Raise TDR", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                            [void](Invoke-TdrAction -Mode "raise")
                            Update-SystemBar -Reprobe
                        }
                    }
                }
                "pagefile" {
                    if ([System.Windows.Forms.MessageBox]::Show($fdlg, "Set Windows Pagefile to System Managed (Admin UAC + reboot)?", "Fix Pagefile", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                        if (Invoke-SetPagefileSystemManaged) {
                            Update-SystemBar -Reprobe
                            [System.Windows.Forms.MessageBox]::Show($fdlg, "Pagefile updated. Reboot Windows to apply.", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        }
                    }
                }
                "highperf_dev" {
                    [void](Set-HighPerfGpuBothExes)
                    $dm = Get-WinDevModeStatus
                    if ($dm -and -not $dm.Enabled) {
                        if ([System.Windows.Forms.MessageBox]::Show($fdlg, "High-Perf GPU registered for both exes.`r`n`r`nAlso enable Windows Developer Mode (Admin UAC)?", "Enable Dev Mode", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                            [void](Invoke-EnableWinDevMode)
                        }
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($fdlg, "Both larp.exe and larp-diag.exe registered for High-Perf GPU. Dev Mode is already ON.", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                    Update-SystemBar -Reprobe
                }
                "clean_shaders" {
                    $sa = Test-ShaderReplaceAudit
                    if (-not $sa.IsClean) {
                        if ([System.Windows.Forms.MessageBox]::Show($fdlg, "Found $($sa.ForeignCount) unrecognized foreign file(s) in bin\shader-replace\. Remove them?", "Foreign Shaders Found", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning) -eq [System.Windows.Forms.DialogResult]::Yes) {
                            foreach ($fp in $sa.ForeignFiles) { try { Remove-Item -LiteralPath $fp -Force -ErrorAction SilentlyContinue } catch {} }
                            Update-SystemBar -Reprobe
                            [System.Windows.Forms.MessageBox]::Show($fdlg, "Foreign shaders removed.", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        }
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($fdlg, "bin\shader-replace\ is clean (0 foreign files). You can run 'Pre-Compile...' on the main window to re-warm shaders.", "Shaders Clean", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                }
                "dlls" { [void](Show-RuntimeDllsDialog) }
            }
        })
        $card.Controls.Add($ba)
        $pFix.Controls.Add($card)
        $sy += 90
    }

    # Panel 2: Live Console / Logs Viewer
    $pLogs = New-Object System.Windows.Forms.Panel
    $pLogs.Location = New-Object System.Drawing.Point(20, 56)
    $pLogs.Size = New-Object System.Drawing.Size(680, 464)
    $pLogs.BackColor = $colBg
    $pLogs.Visible = $false
    $fdlg.Controls.Add($pLogs)

    $lblLogPath = New-Object System.Windows.Forms.Label
    $lblLogPath.UseMnemonic = $false
    $lblLogPath.Text = "Latest log file: (scanning...)"
    $lblLogPath.Font = $fontSmall
    $lblLogPath.ForeColor = $colMuted
    $lblLogPath.Location = New-Object System.Drawing.Point(0, 4)
    $lblLogPath.Size = New-Object System.Drawing.Size(510, 20)
    $pLogs.Controls.Add($lblLogPath)

    $chkAutoTail = New-Object System.Windows.Forms.CheckBox
    $chkAutoTail.UseMnemonic = $false
    $chkAutoTail.Text = "Auto-Refresh (2s)"
    $chkAutoTail.Font = $fontSmall
    $chkAutoTail.ForeColor = $colText
    $chkAutoTail.Location = New-Object System.Drawing.Point(520, 3)
    $chkAutoTail.AutoSize = $true
    $chkAutoTail.Checked = $true
    $pLogs.Controls.Add($chkAutoTail)

    $txtLogTail = New-Object System.Windows.Forms.TextBox
    $txtLogTail.Location = New-Object System.Drawing.Point(0, 28)
    $txtLogTail.Size = New-Object System.Drawing.Size(680, 392)
    $txtLogTail.Multiline = $true
    $txtLogTail.ReadOnly = $true
    $txtLogTail.WordWrap = $false
    $txtLogTail.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
    $txtLogTail.Font = New-Object System.Drawing.Font("Consolas", 8.5)
    $txtLogTail.BackColor = $colInputBg
    $txtLogTail.ForeColor = $colText
    $txtLogTail.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pLogs.Controls.Add($txtLogTail)

    $btnLogRefresh = New-Object System.Windows.Forms.Button
    $btnLogRefresh.Text = "Refresh Now"
    $btnLogRefresh.Font = $fontSmall
    $btnLogRefresh.Location = New-Object System.Drawing.Point(0, 428)
    $btnLogRefresh.Size = New-Object System.Drawing.Size(112, 30)
    $btnLogRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLogRefresh.FlatAppearance.BorderColor = $colBorder
    $btnLogRefresh.BackColor = $colBtnSec
    $btnLogRefresh.ForeColor = $colText
    $pLogs.Controls.Add($btnLogRefresh)

    $btnLogCopy = New-Object System.Windows.Forms.Button
    $btnLogCopy.Text = "Copy Log Tail"
    $btnLogCopy.Font = $fontSmall
    $btnLogCopy.Location = New-Object System.Drawing.Point(120, 428)
    $btnLogCopy.Size = New-Object System.Drawing.Size(116, 30)
    $btnLogCopy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLogCopy.FlatAppearance.BorderColor = $colAccent
    $btnLogCopy.BackColor = $colBtnBlue
    $btnLogCopy.ForeColor = $colText
    $pLogs.Controls.Add($btnLogCopy)

    $btnLogOpenDir = New-Object System.Windows.Forms.Button
    $btnLogOpenDir.Text = "Open Logs Folder"
    $btnLogOpenDir.Font = $fontSmall
    $btnLogOpenDir.Location = New-Object System.Drawing.Point(244, 428)
    $btnLogOpenDir.Size = New-Object System.Drawing.Size(134, 30)
    $btnLogOpenDir.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLogOpenDir.FlatAppearance.BorderColor = $colBorder
    $btnLogOpenDir.BackColor = $colBtnSec
    $btnLogOpenDir.ForeColor = $colText
    $pLogs.Controls.Add($btnLogOpenDir)

    $loadLatestLog = {
        $searchDirs = @($rootDir, $binDir, (Join-Path $rootDir "logs"), (Join-Path $rootDir "data\7952987A"))
        $cands = New-Object System.Collections.Generic.List[object]
        foreach ($sd in $searchDirs) {
            if (Test-Path -LiteralPath $sd -PathType Container) {
                foreach ($f in (Get-ChildItem -LiteralPath $sd -Filter "*.log" -File -ErrorAction SilentlyContinue)) {
                    $cands.Add($f)
                }
            }
        }
        $latest = $cands | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $latest) {
            $lblLogPath.Text = "No .log files found yet in launcher/bin/logs directories."
            $txtLogTail.Text = "Launch the game or run a diagnostic capture to generate runtime logs."
            return
        }
        $lblLogPath.Text = "Log: $($latest.FullName)  ($([math]::Round($latest.Length / 1KB, 1)) KB)"
        try {
            $lines = @(Get-Content -LiteralPath $latest.FullName -Tail 140 -ErrorAction Stop)
            $txtLogTail.Text = ($lines -join "`r`n")
            $txtLogTail.SelectionStart = $txtLogTail.Text.Length
            $txtLogTail.ScrollToCaret()
        } catch {
            $txtLogTail.Text = "Could not read log: $($_.Exception.Message)"
        }
    }

    $logTimer = New-Object System.Windows.Forms.Timer
    $logTimer.Interval = 2000
    $logTimer.Add_Tick({
        if ($pLogs.Visible -and $chkAutoTail.Checked) { & $loadLatestLog }
    })

    $btnTabFix.Add_Click({
        $pFix.Visible = $true; $pLogs.Visible = $false
        $btnTabFix.BackColor = $colBtnBlue; $btnTabFix.ForeColor = [System.Drawing.Color]::White; $btnTabFix.FlatAppearance.BorderColor = $colAccent
        $btnTabLogs.BackColor = $colBtnSec; $btnTabLogs.ForeColor = $colText; $btnTabLogs.FlatAppearance.BorderColor = $colBorder
    })
    $btnTabLogs.Add_Click({
        $pFix.Visible = $false; $pLogs.Visible = $true
        $btnTabLogs.BackColor = $colBtnBlue; $btnTabLogs.ForeColor = [System.Drawing.Color]::White; $btnTabLogs.FlatAppearance.BorderColor = $colAccent
        $btnTabFix.BackColor = $colBtnSec; $btnTabFix.ForeColor = $colText; $btnTabFix.FlatAppearance.BorderColor = $colBorder
        & $loadLatestLog
    })
    $btnLogRefresh.Add_Click({ & $loadLatestLog })
    $btnLogCopy.Add_Click({
        try { [System.Windows.Forms.Clipboard]::SetText($txtLogTail.Text) } catch {}
    })
    $btnLogOpenDir.Add_Click({
        $ld = Join-Path $rootDir "logs"
        if (-not (Test-Path -LiteralPath $ld -PathType Container)) { $ld = $rootDir }
        Start-Process explorer.exe -ArgumentList "`"$ld`""
    })

    $btnFixClose = New-Object System.Windows.Forms.Button
    $btnFixClose.Text = "Close"
    $btnFixClose.Font = $fontBtn
    $btnFixClose.Location = New-Object System.Drawing.Point(594, 532)
    $btnFixClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnFixClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnFixClose.FlatAppearance.BorderColor = $colBorder
    $btnFixClose.BackColor = $colBtnSec
    $btnFixClose.ForeColor = $colText
    $btnFixClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnFixClose.Add_Click({ $fdlg.Close() })
    $fdlg.Controls.Add($btnFixClose)

    $fdlg.Add_FormClosed({ $logTimer.Stop(); $logTimer.Dispose() })
    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $fdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($fdlg.Width, $fdlg.Height)
            $fdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $fdlg.Width, $fdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $fdlg.Close()
        })
    } else {
        $logTimer.Start()
    }
    [void]$fdlg.ShowDialog($form)
    $fdlg.Dispose()
}

# Non-blocking background System Audit starter (8s timeout; synchronous in -SelfTest / -CaptureDir)
$script:auditAsyncPs = $null
$script:auditAsyncHandle = $null
$script:auditAsyncWatch = $null
$script:auditAsyncTimer = $null

function Start-SystemAuditAsync {
    if ($SelfTest -or -not [string]::IsNullOrWhiteSpace($CaptureDir)) {
        Update-SystemBar -Reprobe
        return
    }
    $lblSysReq.Text = "Checking hardware & Windows readiness in background..."
    $lblSysReq.ForeColor = $colMuted
    $lblSysPerf.Text = "Probing GPU, ReBAR, Pagefile, TDR, Dev Mode, and storage..."
    $lblSysPerf.ForeColor = $colMuted

    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            $out = @{}
            try { $out.Os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue } catch {}
            try { $out.Cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue } catch {}
            return $out
        })
        $script:auditAsyncPs = $ps
        $script:auditAsyncHandle = $ps.BeginInvoke()
        $script:auditAsyncWatch = [System.Diagnostics.Stopwatch]::StartNew()
        $script:auditAsyncTimer = New-Object System.Windows.Forms.Timer
        $script:auditAsyncTimer.Interval = 120
        $script:auditAsyncTimer.Add_Tick({
            try {
                $done = ($null -eq $script:auditAsyncHandle) -or $script:auditAsyncHandle.IsCompleted
                $timedOut = ($script:auditAsyncWatch -and $script:auditAsyncWatch.ElapsedMilliseconds -ge 8000)
                if ($done -or $timedOut) {
                    $script:auditAsyncTimer.Stop()
                    if ($script:auditAsyncPs) {
                        try {
                            if ($done) { [void]$script:auditAsyncPs.EndInvoke($script:auditAsyncHandle) }
                            else { $script:auditAsyncPs.Stop() }
                        } catch {}
                        try { $script:auditAsyncPs.Dispose() } catch {}
                    }
                    $script:auditAsyncPs = $null
                    $script:auditAsyncHandle = $null
                    if (-not $form.IsDisposed) {
                        Update-SystemBar -Reprobe
                    }
                }
            } catch {
                if ($script:auditAsyncTimer) { $script:auditAsyncTimer.Stop() }
                if (-not $form.IsDisposed) { Update-SystemBar -Reprobe }
            }
        })
        $script:auditAsyncTimer.Start()
    } catch {
        Update-SystemBar -Reprobe
    }
}

$script:updAsyncPs = $null
$script:updAsyncHandle = $null
$script:updAsyncWatch = $null
$script:updAsyncTimer = $null

function Start-LauncherUpdateCheckAsync {
    if ($SelfTest -or -not [string]::IsNullOrWhiteSpace($CaptureDir)) { return }
    if (-not (Test-Path -LiteralPath $getBuildScript -PathType Leaf)) { return }
    try {
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param([string]$BuildScriptPath)
            try {
                $raw = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $BuildScriptPath -Action check-launcher-update -Json -NoPause 2>$null
                $joined = ($raw -join "`n").Trim()
                if (-not [string]::IsNullOrWhiteSpace($joined)) {
                    return ($joined | ConvertFrom-Json)
                }
            } catch {}
            return $null
        }).AddArgument($getBuildScript)
        $script:updAsyncPs = $ps
        $script:updAsyncHandle = $ps.BeginInvoke()
        $script:updAsyncWatch = [System.Diagnostics.Stopwatch]::StartNew()
        $script:updAsyncTimer = New-Object System.Windows.Forms.Timer
        $script:updAsyncTimer.Interval = 250
        $script:updAsyncTimer.Add_Tick({
            try {
                $done = ($null -eq $script:updAsyncHandle) -or $script:updAsyncHandle.IsCompleted
                $timedOut = ($script:updAsyncWatch -and $script:updAsyncWatch.ElapsedMilliseconds -ge 12000)
                if ($done -or $timedOut) {
                    $script:updAsyncTimer.Stop()
                    $info = $null
                    if ($script:updAsyncPs) {
                        try {
                            if ($done) {
                                $res = $script:updAsyncPs.EndInvoke($script:updAsyncHandle)
                                if ($res -and $res.Count -gt 0) { $info = $res[0] }
                            } else {
                                $script:updAsyncPs.Stop()
                            }
                        } catch {}
                        try { $script:updAsyncPs.Dispose() } catch {}
                    }
                    $script:updAsyncPs = $null
                    $script:updAsyncHandle = $null
                    if (-not $form.IsDisposed -and $info -and $info.updateAvailable -and $info.latestVersion) {
                        $btnLauncherUpd.Text = "Update v$($info.latestVersion)!"
                        $btnLauncherUpd.BackColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
                        $btnLauncherUpd.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(74, 222, 128)
                        $btnLauncherUpd.ForeColor = [System.Drawing.Color]::White
                    }
                }
            } catch {
                if ($script:updAsyncTimer) { $script:updAsyncTimer.Stop() }
            }
        })
        $script:updAsyncTimer.Start()
    } catch {}
}

# Active game watcher timer (STA-safe auto-minimize, live CLOSE GAME toggle & F10 sync on exit)
$script:watchedGameProc = $null
$script:gameWatchTimer = New-Object System.Windows.Forms.Timer
$script:gameWatchTimer.Interval = 500
$script:gameWatchTimer.Add_Tick({
    try {
        if ($null -eq $script:watchedGameProc -or $script:watchedGameProc.HasExited) {
            $script:gameWatchTimer.Stop()
            $script:watchedGameProc = $null
            $btnLaunch.Enabled = $true
            $btnLaunch.Text = "LAUNCH GAME"
            $btnLaunch.BackColor = $colLaunch
            $btnLaunch.ForeColor = $colAccentFg
            if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
                $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
            }
            $form.Activate()
            [void](Import-F10SyncChanges)
            Update-NvidiaBadge
            Update-SystemBar -Reprobe
            [void](Update-BuildStatus)
            [void](Update-DllStatus)
        }
    } catch {
        $script:gameWatchTimer.Stop()
        $script:watchedGameProc = $null
        $btnLaunch.Enabled = $true
        $btnLaunch.Text = "LAUNCH GAME"
        $btnLaunch.BackColor = $colLaunch
        $btnLaunch.ForeColor = $colAccentFg
    }
})

function Invoke-LaunchWithAutoMinimize([string]$SelectedChannel, [string]$GamePath, [bool]$OverlayFlag) {
    if ($script:prefs.autoMinimize -and -not $NoLaunch) {
        $proc = Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $GamePath -PerfOverlay $OverlayFlag -SetHighPerfGpu $chkHighPerf.Checked -SelectedChannel $SelectedChannel -PassThru
        if ($proc) {
            $script:watchedGameProc = $proc
            $btnLaunch.Enabled = $true
            $btnLaunch.Text = "CLOSE GAME"
            $btnLaunch.BackColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
            $btnLaunch.ForeColor = $colText
            $form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized
            $script:gameWatchTimer.Start()
            return
        }
    }
    [void](Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $GamePath -PerfOverlay $OverlayFlag -SetHighPerfGpu $chkHighPerf.Checked -SelectedChannel $SelectedChannel)
    $form.Close()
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
$btnSaves.Add_Click({ Show-SaveManagerDialog })
$btnFixLogs.Add_Click({ Show-FixProblemsDialog })
$btnLauncherUpd.Add_Click({ Show-LauncherUpdateDialog })
$btnVersions.Add_Click({
    Show-BuildsDialog
    Update-NvidiaBadge
    Update-SystemBar -Reprobe
})
$btnDiag.Add_Click({ Show-DiagnosticsDialog })
$btnAdvanced.Add_Click({ Show-AdvancedTuningDialog })
$btnPrecompile.Add_Click({
    if (Test-LarpProcessRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe / larp-diag.exe before precompiling shaders.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $bNow = Update-BuildStatus
    if (-not $bNow.HasNormal -and -not $bNow.HasDiag) {
        [System.Windows.Forms.MessageBox]::Show($form, "Download the Normal Game Build in Step 1 first.", "Build Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $gNow = Update-GameFolderStatus
    if (-not $gNow.Valid) {
        [System.Windows.Forms.MessageBox]::Show($form, "Select your v1.0.2.1 game files folder in Step 2 first.", "Game Folder Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $ans = [System.Windows.Forms.MessageBox]::Show($form, "Precompile shaders offline using larp precompile --used-only --progress?`r`n`r`nYes = Fast warm (drawn graphics + all compute pipelines, recommended)`r`nNo  = Full warm (all recorded pipelines)`r`nCancel = Abort", "Offline Shader Precompilation", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
    [void](Invoke-PrecompileShaders -SelectedGameDir $gNow.Path -AllPipelines:($ans -eq [System.Windows.Forms.DialogResult]::No))
})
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
    $msg = "Apply the recommended NVIDIA Driver Shader Heap ($rec MiB) + Isolated Unlimited DXCache?`r`n`r`nYes = Apply Shader Heap ($rec MiB) + DXCache Isolation (recommended)`r`nNo  = Apply Shader Heap ($rec MiB) only`r`nCancel = Abort`r`n`r`nRequires a quick Administrator UAC prompt."
    $ans = [System.Windows.Forms.MessageBox]::Show($form, $msg, "Fix NVIDIA Shader Heap & DXCache", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
        [void](Invoke-NvidiaHeapFix -TargetMb $rec -IsolateDxCache)
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
    } elseif ($ans -eq [System.Windows.Forms.DialogResult]::No) {
        [void](Invoke-NvidiaHeapFix -TargetMb $rec)
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
    }
})

$btnDesktop.Add_Click({
    try {
        $modeAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Choose Desktop Shortcut type:`r`n`r`nYes = ButterCreme FullNative Launcher (opens this window)`r`nNo  = Direct-Play Shortcut (launches '$($script:selectedPreset)' preset directly)`r`nCancel = Abort",
            "Create Desktop Shortcut",
            [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        if ($modeAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
        $desktop = [Environment]::GetFolderPath("Desktop")
        $wsh = New-Object -ComObject WScript.Shell
        if ($modeAns -eq [System.Windows.Forms.DialogResult]::No) {
            $lnkPath = Join-Path $desktop "Play ButterCreme FullNative ($($script:selectedPreset)).lnk"
            $sc = $wsh.CreateShortcut($lnkPath)
            $sc.TargetPath = "powershell.exe"
            $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $binDir 'launcher.ps1')`" -Preset $($script:selectedPreset) -PipelineMode $($script:selectedPipelineMode)"
            $sc.WorkingDirectory = $rootDir
            $sc.WindowStyle = 7
            $sc.IconLocation = "%SystemRoot%\System32\shell32.dll,137"
            $sc.Description = "ButterCreme FullNative Direct Play ($($script:selectedPreset))"
            $sc.Save()
        } else {
            $lnkPath = Join-Path $desktop "ButterCreme FullNative Launcher.lnk"
            $sc = $wsh.CreateShortcut($lnkPath)
            $sc.TargetPath = Join-Path $binDir "launcher.bat"
            $sc.WorkingDirectory = $rootDir
            $sc.WindowStyle = 7
            $sc.IconLocation = "%SystemRoot%\System32\shell32.dll,137"
            $sc.Description = "ButterCreme FullNative Launcher"
            $sc.Save()
        }
        [System.Windows.Forms.MessageBox]::Show($form, "Desktop shortcut created:`r`n$lnkPath", "Shortcut Created", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show($form, "Could not create Desktop shortcut: $($_.Exception.Message)", "Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
})

$btnLaunch.Add_MouseEnter({
    if ($script:watchedGameProc -and -not $script:watchedGameProc.HasExited) {
        $btnLaunch.BackColor = [System.Drawing.Color]::FromArgb(185, 28, 28)
    } else {
        $btnLaunch.BackColor = $colLaunchHov
    }
})
$btnLaunch.Add_MouseLeave({
    if ($script:watchedGameProc -and -not $script:watchedGameProc.HasExited) {
        $btnLaunch.BackColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
    } else {
        $btnLaunch.BackColor = $colLaunch
    }
})

$btnLaunch.Add_Click({
    # Live CLOSE GAME toggle while the game is running
    if ($script:watchedGameProc -and -not $script:watchedGameProc.HasExited) {
        $stopAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "ButterCreme FullNative is currently running. Force-close the game process now?",
            "Close Running Game",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($stopAns -eq [System.Windows.Forms.DialogResult]::Yes) {
            try {
                Get-Process -Name "larp","larp-diag" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
                if (-not $script:watchedGameProc.HasExited) { $script:watchedGameProc.Kill() }
            } catch {}
        }
        return
    }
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

    # Pre-launch Guard 1: Series S >1080p warning (maxfps/seriess use Series S 1080p memory targets)
    if ($script:selectedPreset -in @("maxfps", "seriess") -and $script:prefs.resolution -match '^(\d+)x(\d+)$') {
        $resH = [int]$Matches[2]
        if ($resH -gt 1080) {
            $ssAns = [System.Windows.Forms.MessageBox]::Show(
                $form,
                "Series S Resolution Guard: You selected Max FPS (Series S) with a custom resolution of $($script:prefs.resolution) (>1080p).`r`n`r`nSeries S pools are tuned for <=1080p; running above 1080p can cause UI/render target issues.`r`n  Yes = Switch resolution to 1920x1080 and launch`r`n  No  = Keep $($script:prefs.resolution) and launch anyway`r`n  Cancel = Go back",
                "Series S >1080p Guard",
                [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            )
            if ($ssAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
            if ($ssAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                $script:prefs.resolution = "1920x1080"
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            }
        }
    }

    # Pre-launch Guard 2: Low manual stream-budget warning on 10+ GB VRAM GPUs
    if ($script:gpuInfo.VramGb -ge 10.0 -and $script:prefs.streamBudgetMb -gt 0) {
        $autoBudgetMb = [int]([math]::Round($script:gpuInfo.VramGb * 1024 * 0.70))
        if ($script:prefs.streamBudgetMb -lt ($autoBudgetMb * 0.60) -and ($autoBudgetMb - $script:prefs.streamBudgetMb) -ge 1536) {
            $sbAns = [System.Windows.Forms.MessageBox]::Show(
                $form,
                "Low Stream Budget Warning: Your custom stream budget ($($script:prefs.streamBudgetMb) MiB) is much lower than auto (~$autoBudgetMb MiB for $($script:gpuInfo.VramGb) GB VRAM), which can cause blurry textures.`r`n`r`n  Yes = Use Auto stream budget (recommended)`r`n  No  = Keep $($script:prefs.streamBudgetMb) MiB and launch",
                "Low Stream Budget",
                [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
                [System.Windows.Forms.MessageBoxIcon]::Warning
            )
            if ($sbAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
            if ($sbAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                $script:prefs.streamBudgetMb = 0
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            }
        }
    }

    # Pre-launch Guard 3: <=8 GB AMD GPU compact preset offer (Anti-Lag 2 OFF)
    $hwProf = Get-HardwareAutoProfile $script:gpuInfo
    if ($hwProf.Compact8GbAmd -and -not $script:prefs.compact8GbAmd) {
        $amdAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "<=8 GB AMD GPU Detected ($($script:gpuInfo.Name), $($script:gpuInfo.VramGb) GB VRAM).`r`n`r`nEnable Compact 8 GB AMD Preset (1080p FSR Performance, Reduced RT, Texture Drop 1, Anti-Lag 2 OFF) to prevent VRAM OOM crashes?`r`n  Yes = Enable Compact 8 GB AMD Preset & launch`r`n  No  = Launch without compact preset",
            "8 GB AMD GPU Preset Offer",
            [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
            [System.Windows.Forms.MessageBoxIcon]::Information
        )
        if ($amdAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
        if ($amdAns -eq [System.Windows.Forms.DialogResult]::Yes) {
            $script:prefs.compact8GbAmd = $true
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
    }

    Invoke-LaunchWithAutoMinimize -SelectedChannel "release" -GamePath $status.Path -OverlayFlag $chkOverlay.Checked
})

$form.AcceptButton = $btnLaunch

# Two-way F10 sync whenever launcher regains focus
$form.Add_Activated({
    if (-not $SelfTest -and [string]::IsNullOrWhiteSpace($CaptureDir)) {
        [void](Import-F10SyncChanges)
    }
})

# Apply double-buffering to main container panels for flicker-free repainting
foreach ($pnl in @($pnlSys, $pnlBuild, $pnlGame, $pnlDlls, $pnlPipe, $pnlOpts)) {
    Set-DoubleBuffered $pnl
}

# Initialize visual state
Update-PresetCards $script:selectedPreset
Update-PipelineCards $script:selectedPipelineMode
Update-NvidiaBadge
$initBuild = Update-BuildStatus
$initStatus = Update-GameFolderStatus
$initDlls = Update-DllStatus
Start-SystemAuditAsync
Start-LauncherUpdateCheckAsync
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
    if ($script:cardMap.ContainsKey($script:selectedPreset)) {
        try { $pnlPresets.ScrollControlIntoView($script:cardMap[$script:selectedPreset].Panel) } catch {}
    }

    # Optional first-start CarryOver prompt when saves are empty and a prior sibling install is detected
    if (-not $SelfTest -and [string]::IsNullOrWhiteSpace($CaptureDir) -and $script:prefs.carryOverAsk -ne "never") {
        $savesDir = Join-Path $rootDir "data\7952987A\saves"
        $hasSaves = (Test-Path -LiteralPath $savesDir -PathType Container) -and (@(Get-ChildItem -LiteralPath $savesDir -File -ErrorAction SilentlyContinue).Count -gt 0)
        if (-not $hasSaves) {
            $priors = @(Find-PriorInstalls)
            if ($priors.Count -gt 0) {
                Show-CarryOverDialog -DiscoveredSources $priors -FirstStartPrompt
            }
        }
    }
})

if (-not [string]::IsNullOrWhiteSpace($CaptureDir)) {
    $form.Add_Shown({
        New-Item -ItemType Directory -Path $CaptureDir -Force | Out-Null
        $origPreset = $script:selectedPreset
        Update-PresetCards "maxfps"
        $pnlPresets.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save((Join-Path $CaptureDir "01-main.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp.Dispose()

        # Also capture scrolled-bottom state highlighting 'Use In-Game Menu Selections'
        Update-PresetCards "ingame"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 120
        $bmp2 = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp2, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp2.Save((Join-Path $CaptureDir "01b-main-scrolled.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp2.Dispose()
        Update-PresetCards $origPreset

        Show-BuildsDialog -CaptureTo (Join-Path $CaptureDir "02-builds.png")
        Show-DiagnosticsDialog -CaptureTo (Join-Path $CaptureDir "03-diagnostics.png")
        Show-LauncherUpdateDialog -CaptureTo (Join-Path $CaptureDir "04-selfupdate.png")
        Show-SaveManagerDialog -CaptureTo (Join-Path $CaptureDir "05-saves.png")
        Show-FixProblemsDialog -CaptureTo (Join-Path $CaptureDir "06-fixlogs.png")
        Show-AdvancedTuningDialog -CaptureTo (Join-Path $CaptureDir "07-advanced.png")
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
