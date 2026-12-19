[CmdletBinding()]
param(
    [ValidateSet("", "maxfps", "balanced", "seriess", "seriesx", "maxsettings", "ps5pro", "uma", "ingame")]
    [string]$Preset = "",
    [ValidateSet("", "precompile", "fast")]
    [string]$PipelineMode = "",
    [ValidateSet("release", "diag")]
    [string]$Channel = "release",
    [string]$GameDir = "",
    [switch]$Text,
    [switch]$NoLaunch,
    [switch]$SelfTest,
    [string]$CaptureDir = "",
    [double]$MockVramGb = 0.0,
    [string]$MockGameUpdateTag = ""
)

$ErrorActionPreference = "Stop"

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$larpExe = Join-Path $binDir "larp.exe"
$larpDiagExe = Join-Path $binDir "larp-diag.exe"
$runGameScript = Join-Path $binDir "run-game.ps1"
$getDllsScript = Join-Path $binDir "get-dlls.ps1"
$getBuildScript = Join-Path $binDir "get-build.ps1"
$savesHelperScript = Join-Path $binDir "saves.ps1"
$buildViewScript = Join-Path $binDir "buildview.ps1"
$hdrShotsScript = Join-Path $binDir "hdrshots.ps1"
$controlsEditorScript = Join-Path $binDir "controls-editor.ps1"
$modsHelperScript = Join-Path $binDir "mods.ps1"
$configFile = Join-Path $binDir "launcher-config.json"
$vramModelFile = Join-Path $binDir "vram-estimates.json"
$buttercremeIcoFile = Join-Path $binDir "buttercreme.ico"
$installedFile = Join-Path $binDir "installed-builds.json"
$gameDirFile = Join-Path $rootDir "game-dir.txt"
$prefsFile = Join-Path $rootDir "launcher-prefs.json"
$versionFile = Join-Path $binDir "version.txt"
$engineSwitchesFile = Join-Path $binDir "engine-switches.txt"

# Dot-source optional modular helpers if present
foreach ($modScript in @($savesHelperScript, $buildViewScript, $hdrShotsScript, $controlsEditorScript, $modsHelperScript)) {
    if (Test-Path -LiteralPath $modScript -PathType Leaf) {
        try { . $modScript } catch {}
    }
}

function Read-TextFileWithRetry([string]$FilePath, [int]$MaxWaitMs = 2000) {
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            $fs = [System.IO.File]::Open($FilePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
                try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
            } finally {
                $fs.Dispose()
            }
        } catch {
            $ex = $_.Exception
            $isTransient = ($ex -is [System.IO.IOException]) -or ($ex -is [System.UnauthorizedAccessException])
            if ($isTransient -and $sw.ElapsedMilliseconds -lt $MaxWaitMs) {
                Start-Sleep -Milliseconds 25
                continue
            }
            throw
        }
    }
}

function Write-TextFileAtomicWithRetry([string]$FilePath, [string]$Content, [int]$MaxWaitMs = 2000) {
    $parent = Split-Path -Parent $FilePath
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $tmp = $FilePath + ".tmp." + $PID + "." + ([Guid]::NewGuid().ToString("N").Substring(0, 6))
    [System.IO.File]::WriteAllText($tmp, $Content, $utf8NoBom)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            Move-Item -LiteralPath $tmp -Destination $FilePath -Force -ErrorAction Stop
            return $true
        } catch {
            $ex = $_.Exception
            $isTransient = ($ex -is [System.UnauthorizedAccessException]) -or ($ex -is [System.IO.IOException])
            if ($isTransient -and $sw.ElapsedMilliseconds -lt $MaxWaitMs) {
                Start-Sleep -Milliseconds 25
                continue
            }
            if (Test-Path -LiteralPath $tmp -PathType Leaf) {
                Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            }
            throw
        }
    }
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

function Read-EngineSwitches([string]$TargetBinDir = "") {
    $effBin = if (-not [string]::IsNullOrWhiteSpace($TargetBinDir)) { $TargetBinDir } else { $binDir }
    $path = Join-Path $effBin "engine-switches.txt"
    $entries = New-Object 'System.Collections.Specialized.OrderedDictionary' ([System.StringComparer]::OrdinalIgnoreCase)
    $warnings = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return [PSCustomObject]@{ Path = $path; Exists = $false; Entries = @(); Warnings = @() }
    }
    $rawText = $null
    try {
        $rawText = Read-TextFileWithRetry -FilePath $path -MaxWaitMs 1000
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

function Get-EffectiveEngineSwitchValue([string]$Key, [object]$ParsedSwitches = $null, [string]$TargetBinDir = "") {
    $procVal = [Environment]::GetEnvironmentVariable($Key, "Process")
    if (-not [string]::IsNullOrEmpty($procVal)) { return $procVal }
    $sw = if ($null -ne $ParsedSwitches) { $ParsedSwitches } else { Read-EngineSwitches -TargetBinDir $TargetBinDir }
    foreach ($entry in @($sw.Entries)) {
        if ($entry.Key.Equals($Key, [System.StringComparison]::OrdinalIgnoreCase)) {
            if ($entry.IsUnset) { return $null }
            return $entry.Value
        }
    }
    return $null
}

function Test-EngineSwitchDisablesDedicatedGpu([object]$ParsedSwitches = $null, [string]$TargetBinDir = "") {
    $ded = Get-EffectiveEngineSwitchValue -Key "LARP_DEDICATED_GPU" -ParsedSwitches $ParsedSwitches -TargetBinDir $TargetBinDir
    if ($ded -eq "0") { return $true }
    $adp = Get-EffectiveEngineSwitchValue -Key "LARP_ADAPTER" -ParsedSwitches $ParsedSwitches -TargetBinDir $TargetBinDir
    if (-not [string]::IsNullOrWhiteSpace($adp) -and $adp.Trim().Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $false
}

function Apply-EngineSwitchesToStartInfo([System.Diagnostics.ProcessStartInfo]$StartInfo, [object]$ParsedSwitches, [System.Collections.Generic.HashSet[string]]$ExplicitEnv) {
    $applied = New-Object System.Collections.Generic.List[string]
    $skipped = New-Object System.Collections.Generic.List[string]
    if (-not $StartInfo -or -not $ParsedSwitches) {
        return [PSCustomObject]@{ Applied = @(); Skipped = @() }
    }
    foreach ($entry in @($ParsedSwitches.Entries)) {
        if ($ExplicitEnv -and $ExplicitEnv.Contains($entry.Key)) {
            $skipped.Add("$($entry.Key) (kept process env)")
            continue
        }
        if ($entry.IsUnset) {
            if ($StartInfo.EnvironmentVariables.ContainsKey($entry.Key)) {
                $StartInfo.EnvironmentVariables.Remove($entry.Key)
            }
            $applied.Add("$($entry.Key)=<unset>")
        } else {
            $StartInfo.EnvironmentVariables[$entry.Key] = $entry.Value
            $applied.Add((Format-EngineSwitchDisplay -Key $entry.Key -Value $entry.Value -IsUnset:$false))
        }
    }
    return [PSCustomObject]@{ Applied = $applied.ToArray(); Skipped = $skipped.ToArray() }
}

function Get-EngineSwitchScriptLines([object]$ParsedSwitches, [System.Collections.Generic.HashSet[string]]$ExplicitEnv) {
    $lines = New-Object System.Collections.Generic.List[string]
    $applied = New-Object System.Collections.Generic.List[string]
    $skipped = New-Object System.Collections.Generic.List[string]
    if ($ParsedSwitches) {
        foreach ($entry in @($ParsedSwitches.Entries)) {
            if ($ExplicitEnv -and $ExplicitEnv.Contains($entry.Key)) {
                $skipped.Add("$($entry.Key) (kept process env)")
                continue
            }
            $k = $entry.Key
            if ($entry.IsUnset) {
                $lines.Add("[Environment]::SetEnvironmentVariable('$k', `$null, 'Process')")
                $applied.Add("$k=<unset>")
            } else {
                $vB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($entry.Value))
                $lines.Add("[Environment]::SetEnvironmentVariable('$k', [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$vB64')), 'Process')")
                $applied.Add((Format-EngineSwitchDisplay -Key $k -Value $entry.Value -IsUnset:$false))
            }
        }
        foreach ($w in @($ParsedSwitches.Warnings)) {
            $wB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("  [WARN] $w"))
            $lines.Add("Write-Host ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$wB64'))) -ForegroundColor Yellow")
        }
    }
    if ($applied.Count -gt 0) {
        $aB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("  Switches: " + ($applied -join ", ")))
        $lines.Add("Write-Host ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$aB64'))) -ForegroundColor DarkYellow")
    }
    if ($skipped.Count -gt 0) {
        $sB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("  Switches skipped: " + ($skipped -join ", ")))
        $lines.Add("Write-Host ([System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$sB64'))) -ForegroundColor DarkGray")
    }
    return ($lines -join "`r`n")
}

function Load-LauncherConfig([string]$ConfigPathOverride = "") {
    $targetCfg = if ($ConfigPathOverride) { $ConfigPathOverride } else { $configFile }
    $c = [PSCustomObject]@{
        launcherVersion     = "2.21.1"
        gameRepo            = "edwardteach247/ButterCream"
        launcherRepo        = "edwardteach247/ButterCream-Launcher"
        launcherManifestUrl = ""
        manifestPublicKey   = ""
    }
    if (Test-Path -LiteralPath $targetCfg -PathType Leaf) {
        try {
            $raw = Read-TextFileWithRetry -FilePath $targetCfg -MaxWaitMs 2000
            $parsed = $raw | ConvertFrom-Json
            if ($parsed.launcherVersion) { $c.launcherVersion = [string]$parsed.launcherVersion }
            if ($parsed.gameRepo) { $c.gameRepo = [string]$parsed.gameRepo }
            if ($null -ne $parsed.launcherRepo) { $c.launcherRepo = [string]$parsed.launcherRepo }
            if ($null -ne $parsed.launcherManifestUrl) { $c.launcherManifestUrl = [string]$parsed.launcherManifestUrl }
            if ($null -ne $parsed.manifestPublicKey) { $c.manifestPublicKey = [string]$parsed.manifestPublicKey }
        } catch {}
    }
    return $c
}

function Save-LauncherConfig($CfgObj, [string]$ConfigPathOverride = "") {
    $targetCfg = if ($ConfigPathOverride) { $ConfigPathOverride } else { $configFile }
    try {
        [void](Write-TextFileAtomicWithRetry -FilePath $targetCfg -Content ($CfgObj | ConvertTo-Json -Depth 4) -MaxWaitMs 2000)
        return $true
    } catch {
        return $false
    }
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
            $diagVerPath = Join-Path $binDir "diag-version.txt"
            if (Test-Path -LiteralPath $diagVerPath -PathType Leaf) {
                $dvp = ((Get-Content -LiteralPath $diagVerPath -TotalCount 1 -ErrorAction SilentlyContinue) -split '\|')
                $diagLabel = if ($dvp.Count -ge 1 -and $dvp[0]) { "local ($($dvp[0].Trim()))" } else { "Installed (local)" }
            } else {
                $diagLabel = "Installed (local)"
            }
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
            Message = "REQUIRED: Point to your GTA VI game files folder (containing game_scarlett_master.exe)."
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

function Test-GameRpfPackages([string]$FolderPath) {
    # Pre-launch appdata0.rpf / .rpf package check (`47-clancy-larp 58b27f8` / `0781045`, #1018/#967).
    $okObj = [PSCustomObject]@{ Ok = $true; Problem = "None"; Detail = ""; IsCloud = $false; Title = ""; Message = "" }
    $p = Normalize-FolderPath $FolderPath
    if ([string]::IsNullOrWhiteSpace($p) -or -not (Test-Path -LiteralPath $p -PathType Container)) { return $okObj }
    try {
        $rpfFiles = @(Get-ChildItem -LiteralPath $p -File -ErrorAction Stop | Where-Object { $_.Extension -ieq ".rpf" } | Sort-Object Name)
    } catch {
        return $okObj
    }
    $hasAppData = $false
    foreach ($rf in $rpfFiles) {
        if ($rf.Name -ieq "appdata0.rpf") { $hasAppData = $true; break }
    }
    if (-not $hasAppData) {
        foreach ($rf in $rpfFiles) {
            if ($rf.Name.StartsWith("appdata0", [System.StringComparison]::OrdinalIgnoreCase)) {
                return [PSCustomObject]@{
                    Ok      = $false
                    Problem = "Renamed"
                    Detail  = $rf.Name
                    IsCloud = $false
                    Title   = "Renamed Game Package (appdata0.rpf)"
                    Message = "The game folder has '$($rf.Name)', not appdata0.rpf. The game looks for its packages by their exact names and stops within a second of starting if one is renamed (a copy often adds (1)). Rename the file to appdata0.rpf."
                }
            }
        }
        try {
            $subDirs = @(Get-ChildItem -LiteralPath $p -Directory -ErrorAction SilentlyContinue | Sort-Object Name)
            foreach ($sd in $subDirs) {
                if (Test-Path -LiteralPath (Join-Path $sd.FullName "appdata0.rpf") -PathType Leaf) {
                    return [PSCustomObject]@{
                        Ok      = $false
                        Problem = "Elsewhere"
                        Detail  = $sd.Name
                        IsCloud = $false
                        Title   = "Game Package in Subfolder (appdata0.rpf)"
                        Message = "appdata0.rpf is not in the game folder, but in its subfolder '$($sd.Name)'. game_scarlett_master.exe must sit in the same folder as appdata0.rpf and the other .rpf files, or the game stops within a second of starting. Choose that folder in the launcher, or move game_scarlett_master.exe next to them."
                    }
                }
            }
        } catch {}
        return [PSCustomObject]@{
            Ok      = $false
            Problem = "Missing"
            Detail  = ""
            IsCloud = $false
            Title   = "Missing Game Package (appdata0.rpf)"
            Message = "There is no appdata0.rpf in the game folder. Without it the game cannot open its packages and stops within a second of starting. game_scarlett_master.exe must sit in the same folder as appdata0.rpf and the other .rpf files; choose that folder in the launcher."
        }
    }
    # FILE_ATTRIBUTE_OFFLINE (0x1000) | RECALL_ON_OPEN (0x40000) | RECALL_ON_DATA_ACCESS (0x400000)
    $cloudMask = 0x441000
    foreach ($rf in $rpfFiles) {
        $isCloud = (([int]$rf.Attributes -band $cloudMask) -ne 0)
        $isEmpty = $false
        try { $isEmpty = ($rf.Length -eq 0) } catch {}
        if ($isEmpty -or $isCloud) {
            return [PSCustomObject]@{
                Ok      = $false
                Problem = "Empty"
                Detail  = $rf.Name
                IsCloud = $isCloud
                Title   = "Empty or Cloud-Only Game Package"
                Message = "'$($rf.Name)' in the game folder is empty (0 bytes) or is a cloud-only file (OneDrive or similar) that is not stored on this PC: the game was not copied whole. Copy that file again from a complete copy of the game (or right-click and choose 'Always keep on this device')."
            }
        }
    }
    return $okObj
}

function Test-HdrFullscreenConflict([string]$IniPathOverride = "", [string]$WindowModeOverride = $null) {
    # Warn when settings.ini enables HDR alongside Fullscreen window mode (`47-clancy-larp ac3c445`, #1014).
    $noneObj = [PSCustomObject]@{ HasConflict = $false; HdrValue = ""; Source = ""; Message = "" }
    $iniPath = if (-not [string]::IsNullOrWhiteSpace($IniPathOverride)) { $IniPathOverride } else { Join-Path $rootDir "data\7952987A\settings.ini" }
    if (-not (Test-Path -LiteralPath $iniPath -PathType Leaf)) { return $noneObj }
    $rawText = ""
    try { $rawText = Assert-SettingsIniReadableAndValid $iniPath } catch { return $noneObj }
    $hdrVal = ""
    $iniWinMode = ""
    $iniDispMode = ""
    $iniFullscreen = ""
    foreach ($raw in ($rawText -split "`r?`n")) {
        $ln = $raw.Trim()
        if ([string]::IsNullOrWhiteSpace($ln) -or $ln.StartsWith("#") -or $ln.StartsWith(";")) { continue }
        if ($ln.StartsWith("[")) { continue }
        if ($ln -match '^([^=]+?)\s*=\s*(.*)$') {
            $k = $Matches[1].Trim().ToLowerInvariant()
            $v = ($Matches[2] -replace '\s+[;#].*$', '').Trim().Trim('"').Trim("'")
            switch ($k) {
                "hdr"          { $hdrVal = $v }
                "window_mode"  { $iniWinMode = $v }
                "display_mode" { $iniDispMode = $v }
                "fullscreen"   { $iniFullscreen = $v }
            }
        }
    }
    if ($hdrVal -notmatch '^(?i)(on|1|true)$') { return $noneObj }

    $fsSource = ""
    if ($iniWinMode -match '^(?i)(fullscreen|exclusive)$') {
        $fsSource = "settings.ini window_mode=$iniWinMode"
    } elseif ($iniDispMode -match '^(?i)(fullscreen|exclusive)$') {
        $fsSource = "settings.ini display_mode=$iniDispMode"
    } elseif ($iniFullscreen -match '^(?i)(on|1|true)$') {
        $fsSource = "settings.ini fullscreen=$iniFullscreen"
    } elseif ($null -ne $WindowModeOverride) {
        if ($WindowModeOverride.Trim() -match '^(?i)(fullscreen|exclusive)$') {
            $fsSource = "window mode=$($WindowModeOverride.Trim())"
        }
    } else {
        try {
            $mMap = Get-MenuStyleIniMap
            if ($mMap -and $mMap.Values -and $mMap.Values.ContainsKey("display_mode")) {
                $mv = [string]$mMap.Values["display_mode"]
                if ($mv.Trim() -match '^(?i)(fullscreen|exclusive)$') {
                    $fsSource = "menu_style.ini display_mode=$($mv.Trim())"
                }
            }
        } catch {}
        if (-not $fsSource) {
            try {
                $envMode = Get-EffectiveEngineSwitchValue -Key "LARP_DISPLAY_MODE"
                if ($envMode -and $envMode.Trim() -match '^(?i)(fullscreen|exclusive)$') {
                    $fsSource = "LARP_DISPLAY_MODE=$($envMode.Trim())"
                }
            } catch {}
        }
    }
    if (-not $fsSource) { return $noneObj }
    return [PSCustomObject]@{
        HasConflict = $true
        HdrValue    = $hdrVal
        Source      = $fsSource
        Message     = "The game's settings.ini has HDR on (hdr = $hdrVal), while the window mode is Fullscreen ($fsSource). That mix, often from a settings.ini brought over from an older folder, can leave the game stuck at startup. If it does not start, switch the window mode to Borderless, turn HDR off, or rename data\7952987A\settings.ini so it starts from the defaults."
    }
}

function Confirm-PreLaunchGameChecks($OwnerForm, [string]$GamePath) {
    if ($NoLaunch -or $SelfTest -or -not [string]::IsNullOrWhiteSpace($CaptureDir)) { return $true }
    $rpf = Test-GameRpfPackages $GamePath
    if (-not $rpf.Ok) {
        $rpfAns = [System.Windows.Forms.MessageBox]::Show(
            $OwnerForm,
            ($rpf.Message + "`r`n`r`nStart anyway?"),
            $rpf.Title,
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($rpfAns -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }
    }
    $hf = Test-HdrFullscreenConflict
    if ($hf.HasConflict) {
        $hfAns = [System.Windows.Forms.MessageBox]::Show(
            $OwnerForm,
            ($hf.Message + "`r`n`r`nStart anyway?"),
            "HDR + Fullscreen Warning",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($hfAns -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }
    }
    return $true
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
        viceCityPack       = $false
        ultrawideEdgeHud   = $false
        enableMfgUnlocker  = $false
        autoMinimize       = $true
        carryOverAsk         = ""
        savesDir             = ""
        cacheDir             = ""
        streamBudgetMb       = 0
        compact8GbAmd        = $false
        showPrereleases      = $false
        overlayTheme         = "buttercreme"
        bypassSetupTab       = $false
        setupSeen            = $false
        desktopShortcutAsked         = $false
        vramWarningDismissed         = $false
        precompileHandledBuild       = ""
        skipNewBuildPrecompilePrompt = $false
        ignoredDiagMismatchPair      = ""
    }
    if (Test-Path -LiteralPath $prefsFile -PathType Leaf) {
        try {
            $parsed = (Read-TextFileWithRetry -FilePath $prefsFile -MaxWaitMs 2000) | ConvertFrom-Json
            if ($parsed.preset -in @("maxfps", "balanced", "seriess", "seriesx", "maxsettings", "ps5pro", "uma", "ingame")) { $defaults.preset = $parsed.preset }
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
            if ($null -ne $parsed.viceCityPack) { $defaults.viceCityPack = [bool]$parsed.viceCityPack }
            if ($null -ne $parsed.ultrawideEdgeHud) { $defaults.ultrawideEdgeHud = [bool]$parsed.ultrawideEdgeHud }
            if ($null -ne $parsed.enableMfgUnlocker) { $defaults.enableMfgUnlocker = [bool]$parsed.enableMfgUnlocker }
            if ($null -ne $parsed.autoMinimize) { $defaults.autoMinimize = [bool]$parsed.autoMinimize }
            if ($null -ne $parsed.carryOverAsk) { $defaults.carryOverAsk = [string]$parsed.carryOverAsk }
            if ($null -ne $parsed.savesDir) { $defaults.savesDir = [string]$parsed.savesDir }
            if ($null -ne $parsed.cacheDir) { $defaults.cacheDir = [string]$parsed.cacheDir }
            if ($null -ne $parsed.streamBudgetMb) { $defaults.streamBudgetMb = [Math]::Max(0, [int]$parsed.streamBudgetMb) }
            if ($null -ne $parsed.compact8GbAmd) { $defaults.compact8GbAmd = [bool]$parsed.compact8GbAmd }
            if ($null -ne $parsed.showPrereleases) { $defaults.showPrereleases = [bool]$parsed.showPrereleases }
            if ($parsed.overlayTheme -in @("buttercreme", "velvet", "midnight", "obsidian", "frosting", "ingame")) { $defaults.overlayTheme = [string]$parsed.overlayTheme }
            if ($null -ne $parsed.bypassSetupTab) { $defaults.bypassSetupTab = [bool]$parsed.bypassSetupTab }
            if ($null -ne $parsed.setupSeen) { $defaults.setupSeen = [bool]$parsed.setupSeen }
            if ($null -ne $parsed.desktopShortcutAsked) { $defaults.desktopShortcutAsked = [bool]$parsed.desktopShortcutAsked }
            if ($null -ne $parsed.vramWarningDismissed) { $defaults.vramWarningDismissed = [bool]$parsed.vramWarningDismissed }
            if ($null -ne $parsed.precompileHandledBuild) { $defaults.precompileHandledBuild = [string]$parsed.precompileHandledBuild }
            if ($null -ne $parsed.skipNewBuildPrecompilePrompt) { $defaults.skipNewBuildPrecompilePrompt = [bool]$parsed.skipNewBuildPrecompilePrompt }
            if ($null -ne $parsed.ignoredDiagMismatchPair) { $defaults.ignoredDiagMismatchPair = [string]$parsed.ignoredDiagMismatchPair }
        } catch {}
    }
    return $defaults
}

function Save-Prefs([string]$SelectedPreset, [string]$SelectedPipelineMode, [bool]$PerfOverlay, [bool]$SetHighPerfGpu, [string]$LocalReleaseSource = $null) {
    try {
        $p = if ($script:prefs) { $script:prefs } else { Load-Prefs }
        $curLocal = if ($null -ne $LocalReleaseSource) { $LocalReleaseSource } else { [string]$p.localReleaseSource }
        $curTheme = if ($p.PSObject.Properties['overlayTheme'] -and $p.overlayTheme) { [string]$p.overlayTheme } else { "buttercreme" }
        $curBypass = if ($p.PSObject.Properties['bypassSetupTab']) { [bool]$p.bypassSetupTab } else { $false }
        $curSeen = if ($p.PSObject.Properties['setupSeen']) { [bool]$p.setupSeen } else { $false }
        $curDeskAsked = if ($p.PSObject.Properties['desktopShortcutAsked']) { [bool]$p.desktopShortcutAsked } else { $false }
        $curVramWarnDismissed = if ($p.PSObject.Properties['vramWarningDismissed']) { [bool]$p.vramWarningDismissed } else { $false }
        $curPcHandled = if ($p.PSObject.Properties['precompileHandledBuild']) { [string]$p.precompileHandledBuild } else { "" }
        $curSkipPcPrompt = if ($p.PSObject.Properties['skipNewBuildPrecompilePrompt']) { [bool]$p.skipNewBuildPrecompilePrompt } else { $false }
        $curIgnDiagPair = if ($p.PSObject.Properties['ignoredDiagMismatchPair']) { [string]$p.ignoredDiagMismatchPair } else { "" }
        $curCacheDir = if ($p.PSObject.Properties['cacheDir']) { [string]$p.cacheDir } else { "" }
        $curViceCity = if ($p.PSObject.Properties['viceCityPack']) { [bool]$p.viceCityPack } else { $false }
        $curWideHud = if ($p.PSObject.Properties['ultrawideEdgeHud']) { [bool]$p.ultrawideEdgeHud } else { $false }
        $obj = [PSCustomObject]@{
            preset               = $SelectedPreset
            pipelineMode         = $SelectedPipelineMode
            perfOverlay          = $PerfOverlay
            setHighPerfGpu       = $SetHighPerfGpu
            localReleaseSource   = $curLocal
            resolution           = [string]$p.resolution
            keptMipsMb           = [string]$p.keptMipsMb
            drawScale            = [int]$p.drawScale
            crowdDensity         = [int]$p.crowdDensity
            trafficDensity       = [int]$p.trafficDensity
            fov                  = [int]$p.fov
            ultimateEdition      = [bool]$p.ultimateEdition
            viceCityPack         = $curViceCity
            ultrawideEdgeHud     = $curWideHud
            enableMfgUnlocker    = [bool]$p.enableMfgUnlocker
            autoMinimize         = [bool]$p.autoMinimize
            carryOverAsk         = [string]$p.carryOverAsk
            savesDir             = [string]$p.savesDir
            cacheDir             = $curCacheDir
            streamBudgetMb       = [int]$p.streamBudgetMb
            compact8GbAmd        = [bool]$p.compact8GbAmd
            showPrereleases      = [bool]$p.showPrereleases
            overlayTheme         = $curTheme
            bypassSetupTab       = $curBypass
            setupSeen            = $curSeen
            desktopShortcutAsked         = $curDeskAsked
            vramWarningDismissed         = $curVramWarnDismissed
            precompileHandledBuild       = $curPcHandled
            skipNewBuildPrecompilePrompt = $curSkipPcPrompt
            ignoredDiagMismatchPair      = $curIgnDiagPair
        }
        $json = $obj | ConvertTo-Json -Depth 3
        [void](Write-TextFileAtomicWithRetry -FilePath $prefsFile -Content $json -MaxWaitMs 2000)
        if ($script:prefs) {
            $script:prefs.preset = $SelectedPreset
            $script:prefs.pipelineMode = $SelectedPipelineMode
            $script:prefs.perfOverlay = $PerfOverlay
            $script:prefs.setHighPerfGpu = $SetHighPerfGpu
            $script:prefs.localReleaseSource = $curLocal
        }
    } catch {}
}

function Assert-SettingsIniReadableAndValid([string]$IniPath) {
    # Refuse to overwrite unreadable or corrupt config (`18-larpcity-neo ec3880a`)
    if (-not (Test-Path -LiteralPath $IniPath -PathType Leaf)) { return "" }
    $rawBytes = [System.IO.File]::ReadAllBytes($IniPath)
    foreach ($b in $rawBytes) {
        if ($b -eq 0) {
            throw "Refusing to overwrite corrupt config file containing NUL bytes: $IniPath"
        }
    }
    $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
    $txt = $strictUtf8.GetString($rawBytes)
    if ($txt.Length -gt 0 -and $txt[0] -eq [char]0xFEFF) { $txt = $txt.Substring(1) }
    return $txt
}

function Backup-SettingsIniOnce {
    $iniDir = Join-Path $rootDir "data\7952987A"
    $iniPath = Join-Path $iniDir "settings.ini"
    $bakPath = Join-Path $iniDir "settings.before-launcher.ini"
    if ((Test-Path -LiteralPath $iniPath -PathType Leaf) -and -not (Test-Path -LiteralPath $bakPath -PathType Leaf)) {
        try { Copy-Item -LiteralPath $iniPath -Destination $bakPath -Force } catch {}
    }
}

function Set-IniKeyAtomic([string]$Key, [string]$Value, [string]$IniPathOverride = "") {
    $iniPath = if ($IniPathOverride) { $IniPathOverride } else { Join-Path $rootDir "data\7952987A\settings.ini" }
    $iniDir = Split-Path -Parent $iniPath
    if (-not (Test-Path -LiteralPath $iniDir -PathType Container)) {
        New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
    }
    $rawText = Assert-SettingsIniReadableAndValid $iniPath
    if (-not $IniPathOverride) { Backup-SettingsIniOnce }
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrEmpty($rawText)) {
        foreach ($ln in ($rawText -split "`r?`n")) { $lines.Add($ln) }
        while ($lines.Count -gt 0 -and $lines[$lines.Count - 1] -eq "") { $lines.RemoveAt($lines.Count - 1) }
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
    [void](Write-TextFileAtomicWithRetry -FilePath $iniPath -Content (($lines -join "`r`n") + "`r`n") -MaxWaitMs 500)
}

function Get-SettingsIniMap([string]$IniPathOverride = "") {
    $iniPath = if ($IniPathOverride) { $IniPathOverride } else { Join-Path $rootDir "data\7952987A\settings.ini" }
    $pic = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $unt = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $exists = Test-Path -LiteralPath $iniPath -PathType Leaf
    $readError = ""
    if ($exists) {
        try {
            $rawText = Assert-SettingsIniReadableAndValid $iniPath
            $sec = "picture"
            foreach ($raw in ($rawText -split "`r?`n")) {
                $ln = $raw.Trim()
                if ([string]::IsNullOrWhiteSpace($ln) -or $ln.StartsWith("#") -or $ln.StartsWith(";")) { continue }
                if ($ln -match '^\[([^\]]+)\]$') {
                    $sec = $Matches[1].Trim().ToLowerInvariant()
                    continue
                }
                if ($ln -match '^([^=]+?)\s*=\s*(.*)$') {
                    $k = $Matches[1].Trim()
                    $v = $Matches[2].Trim()
                    if ($sec -eq "untested") { $unt[$k] = $v }
                    elseif ($sec -eq "picture") { $pic[$k] = $v }
                }
            }
        } catch {
            $readError = $_.Exception.Message
        }
    }
    return [PSCustomObject]@{
        Exists    = $exists
        Path      = $iniPath
        Picture   = $pic
        Untested  = $unt
        ReadError = $readError
    }
}

function Save-SettingsIniSections([hashtable]$PictureUpdates, [hashtable]$UntestedUpdates, [string]$IniPathOverride = "") {
    $iniPath = if ($IniPathOverride) { $IniPathOverride } else { Join-Path $rootDir "data\7952987A\settings.ini" }
    $iniDir = Split-Path -Parent $iniPath
    if (-not (Test-Path -LiteralPath $iniDir -PathType Container)) {
        New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
    }
    $rawText = Assert-SettingsIniReadableAndValid $iniPath
    if (-not $IniPathOverride) { Backup-SettingsIniOnce }

    $existingLines = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrEmpty($rawText)) {
        foreach ($ln in ($rawText -split "`r?`n")) { $existingLines.Add($ln) }
        while ($existingLines.Count -gt 0 -and $existingLines[$existingLines.Count - 1] -eq "") { $existingLines.RemoveAt($existingLines.Count - 1) }
    }

    # Build lookup maps (case-insensitive) for sections being edited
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
    $flushSection = {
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
            & $flushSection $curSec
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
                    # Omit default key so runtime uses stock title/layer default cleanly
                    continue
                }
                $outLines.Add("$k = $newVal")
                continue
            }
        }
        $outLines.Add($raw)
    }
    & $flushSection $curSec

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

    $textOut = if ($outLines.Count -gt 0) { ($outLines -join "`r`n") + "`r`n" } else { "[picture]`r`n" }
    [void](Write-TextFileAtomicWithRetry -FilePath $iniPath -Content $textOut -MaxWaitMs 500)
}

function Test-ForeignSettingsIniAudit([string]$IniPath = "", [double]$GpuVramGb = 0.0) {
    # Foreign / risky settings.ini detector (`37-legend 3d6253b`)
    if ([string]::IsNullOrWhiteSpace($IniPath)) { $IniPath = Join-Path $rootDir "data\7952987A\settings.ini" }
    $knownKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($k in @(
        "resolution", "monitor", "hdr", "hdr_tonemap", "hdr_max_nits", "hdr_paper_white", "hdr_brightness", "hdr_black_level",
        "upscaler", "upscaler_mode", "upscaler_sharpening", "frame_rate", "frame_cap", "frame_pacing", "frame_generation",
        "frame_generator", "reflex", "anti_lag2", "ray_reconstruction", "neural_rendering", "frame_warp", "graphics",
        "ray_tracing", "reflection_resolution", "distant_rt_shadows", "texture_detail", "texture_cache", "first_person",
        "motion_blur", "fov_third_on_foot", "fov_third_vehicle", "fov_first_on_foot", "fov_first_vehicle", "draw_scale",
        "crowd_density", "traffic_density", "hud_placement", "hud_scale", "scaling_mode", "taa", "gamma", "exposure",
        "ambient_lighting_quality", "particle_lighting_quality", "volumetrics_raymarch_quality",
        "directional_shadow_quality", "global_illumination_quality", "reflection_quality", "volumetrics_quality",
        "bvh_quality", "rt_directional_shadows", "rt_local_shadows", "rt_lod_light_shadows", "rt_dynamic_shadows",
        "mirror_quality", "local_shadow_quality", "shadow_soft_shadows", "directional_screen_space_shadow_quality",
        "desired_fps", "graphics_quality_preset", "lighting_quality", "particle_quality", "subsurface_scatter_quality",
        "tessellation", "texture_quality", "water_quality", "async_compute_enabled", "damage_models_enabled",
        "decal_quality", "decoration_texture_shift", "deepsurface_quality", "fur_display_quality",
        "hair_gpu_memory_budget", "hair_simulation_quality", "texture_streaming_quality", "people_texture_limit",
        "people_props_texture_limit", "pom_quality", "shadow_alpha_shadow_quality", "shadow_alpha_tinted_shadows",
        "shadow_grass_shadows", "shadow_long_shadows", "shadow_particle_shadows", "tree_tessellation_enabled",
        "tree_quality", "imposter_quality", "vehicle_lod_bias", "vehicle_texture_limit", "vehicle_max_texture_quality",
        "vehicle_hd_count", "volumetrics_lighting_quality", "volumetrics_raymarch_resolution_unclamped",
        "water_lighting_quality", "water_reflection_res_x", "water_reflection_res_y", "water_reflection_ssr",
        "water_simulation_quality", "water_surface_wave_sim_quality", "water_tessellation_quality",
        "weapon_texture_limit", "weapon_max_texture_quality", "world_height_shadow_quality", "map_msaa", "vrs_enabled",
        "timecycle_quality", "manual_mip_bias", "sharpen_intensity", "ssro_sample_count", "transfer_queues_enabled",
        "grass_lod", "object_detail_distance", "texture_distance_all", "sync_interval", "rr_mode", "rr_preset",
        "nvapi_cvv", "console", "display_mode", "overlay_theme", "panel_style", "panel_corner", "prompts"
    )) { [void]$knownKeys.Add($k) }

    $riskyLowVram = @(
        "people_texture_limit", "people_props_texture_limit", "vehicle_texture_limit", "vehicle_max_texture_quality",
        "weapon_texture_limit", "weapon_max_texture_quality", "texture_quality", "texture_streaming_quality",
        "manual_mip_bias", "volumetrics_raymarch_resolution_unclamped"
    )

    $foreign = New-Object System.Collections.Generic.List[string]
    $risky = New-Object System.Collections.Generic.List[string]
    $untestedCount = 0
    $exists = (Test-Path -LiteralPath $IniPath -PathType Leaf)
    if ($exists) {
        try {
            $rawText = Assert-SettingsIniReadableAndValid $IniPath
            $sec = "picture"
            foreach ($raw in ($rawText -split "`r?`n")) {
                $tr = $raw.Trim()
                if ([string]::IsNullOrWhiteSpace($tr) -or $tr.StartsWith("#") -or $tr.StartsWith(";")) { continue }
                if ($tr -match '^\[([^\]]+)\]$') { $sec = $Matches[1].Trim().ToLowerInvariant(); continue }
                if ($tr -match '^([^=]+?)\s*=\s*(.*)$') {
                    $k = $Matches[1].Trim()
                    $v = $Matches[2].Trim()
                    if ([string]::IsNullOrWhiteSpace($v) -or $v.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                    if (-not $knownKeys.Contains($k)) {
                        if (-not $foreign.Contains($k)) { $foreign.Add($k) }
                    }
                    if ($sec -eq "untested") {
                        $untestedCount++
                        if ($GpuVramGb -gt 0 -and $GpuVramGb -le 8.5 -and ($riskyLowVram -contains $k.ToLowerInvariant())) {
                            if ($v -match '(?i)^(ultra|high|on|0|-1|-2)$' -and -not $risky.Contains("$k=$v")) {
                                $risky.Add("$k=$v")
                            }
                        }
                    }
                }
            }
        } catch {
            return [PSCustomObject]@{
                Exists = $true; IsClean = $false; IsCorrupt = $true; ForeignKeys = @(); RiskyLowVram = @()
                UntestedCount = 0; Summary = "Corrupt or unreadable settings.ini: $($_.Exception.Message)"
            }
        }
    }

    $isClean = ($foreign.Count -eq 0 -and $risky.Count -eq 0)
    $parts = New-Object System.Collections.Generic.List[string]
    if ($foreign.Count -gt 0) { $parts.Add("$($foreign.Count) foreign key(s): " + (($foreign | Select-Object -First 4) -join ", ")) }
    if ($risky.Count -gt 0) { $parts.Add("$($risky.Count) risky <=8GB override(s): " + (($risky | Select-Object -First 3) -join ", ")) }
    $summary = if ($isClean) { "Clean (all active keys recognized)" } else { ($parts -join " | ") }

    return [PSCustomObject]@{
        Exists        = $exists
        IsClean       = $isClean
        IsCorrupt     = $false
        ForeignKeys   = $foreign.ToArray()
        RiskyLowVram  = $risky.ToArray()
        UntestedCount = $untestedCount
        Summary       = $summary
    }
}

function Invoke-CleanForeignSettingsIniWithBackup([string]$IniPath = "", [string]$BackupBaseDir = "", [double]$GpuVramGb = 0.0) {
    # Byte-verified backup to data\backups\settings-cleanup-<UTC>\ before dropping foreign / risky overrides (`37-legend 3d6253b`)
    if ([string]::IsNullOrWhiteSpace($IniPath)) { $IniPath = Join-Path $rootDir "data\7952987A\settings.ini" }
    if (-not (Test-Path -LiteralPath $IniPath -PathType Leaf)) {
        return [PSCustomObject]@{ Ok = $true; RemovedCount = 0; BackupDir = ""; Message = "settings.ini does not exist." }
    }
    $audit = Test-ForeignSettingsIniAudit -IniPath $IniPath -GpuVramGb $GpuVramGb
    if ($audit.IsCorrupt) {
        throw "Refusing to clean corrupt settings.ini ($IniPath)."
    }
    if ($audit.IsClean) {
        return [PSCustomObject]@{ Ok = $true; RemovedCount = 0; BackupDir = ""; Message = "settings.ini is already clean." }
    }
    if ([string]::IsNullOrWhiteSpace($BackupBaseDir)) { $BackupBaseDir = Join-Path $rootDir "data\backups" }
    $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMdd-HHmmssZ")
    $bakDir = Join-Path $BackupBaseDir ("settings-cleanup-" + $stamp)
    New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
    $bakFile = Join-Path $bakDir "settings.ini"
    Copy-Item -LiteralPath $IniPath -Destination $bakFile -Force -ErrorAction Stop

    # Byte-for-byte SHA-256 verification before touching live file
    $hSrc = (Get-FileHash -LiteralPath $IniPath -Algorithm SHA256).Hash
    $hBak = (Get-FileHash -LiteralPath $bakFile -Algorithm SHA256).Hash
    if ($hSrc -ne $hBak) {
        throw "Backup verification failed (SHA-256 mismatch); settings.ini was left untouched."
    }

    $dropKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($fk in $audit.ForeignKeys) { [void]$dropKeys.Add($fk) }
    foreach ($rk in $audit.RiskyLowVram) {
        $kn = ($rk -split '=', 2)[0].Trim()
        if ($kn) { [void]$dropKeys.Add($kn) }
    }

    $rawText = Assert-SettingsIniReadableAndValid $IniPath
    $kept = New-Object System.Collections.Generic.List[string]
    $removed = New-Object System.Collections.Generic.List[string]
    foreach ($ln in ($rawText -split "`r?`n")) {
        $tr = $ln.Trim()
        if ($tr -match '^([^#;\[=][^=]*?)\s*=\s*(.*)$') {
            $k = $Matches[1].Trim()
            if ($dropKeys.Contains($k)) {
                $removed.Add($tr)
                continue
            }
        }
        $kept.Add($ln)
    }
    while ($kept.Count -gt 0 -and $kept[$kept.Count - 1] -eq "") { $kept.RemoveAt($kept.Count - 1) }
    $manifestText = @(
        "ButterCreme settings.ini Foreign/Risky Cleanup Manifest",
        "Timestamp (UTC): $stamp",
        "Original SHA-256: $hSrc",
        "Removed ($($removed.Count)):",
        ($removed | ForEach-Object { "  - $_" })
    ) -join "`r`n"
    [void](Write-TextFileAtomicWithRetry -FilePath (Join-Path $bakDir "cleanup-manifest.txt") -Content ($manifestText + "`r`n") -MaxWaitMs 500)
    [void](Write-TextFileAtomicWithRetry -FilePath $IniPath -Content (($kept -join "`r`n") + "`r`n") -MaxWaitMs 500)

    return [PSCustomObject]@{
        Ok           = $true
        RemovedCount = $removed.Count
        BackupDir    = $bakDir
        Message      = "Removed $($removed.Count) foreign/risky setting(s). Verified backup saved to $bakDir"
    }
}

function Get-MenuStyleIniMap {
    $msPath = Join-Path $rootDir "data\7952987A\menu_style.ini"
    $vals = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $exists = Test-Path -LiteralPath $msPath -PathType Leaf
    if ($exists) {
        foreach ($raw in (Get-Content -LiteralPath $msPath -ErrorAction SilentlyContinue)) {
            $ln = $raw.Trim()
            if ([string]::IsNullOrWhiteSpace($ln) -or $ln.StartsWith("#") -or $ln.StartsWith(";")) { continue }
            if ($ln -match '^([^=]+?)\s*=\s*(.*)$') {
                $vals[$Matches[1].Trim()] = $Matches[2].Trim()
            }
        }
    }
    return [PSCustomObject]@{
        Exists = $exists
        Path   = $msPath
        Values = $vals
    }
}

function Save-MenuStyleIniValues([hashtable]$Updates) {
    $iniDir = Join-Path $rootDir "data\7952987A"
    $msPath = Join-Path $iniDir "menu_style.ini"
    if (-not (Test-Path -LiteralPath $iniDir -PathType Container)) {
        New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
    }
    $upd = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    if ($Updates) {
        foreach ($k in $Updates.Keys) { $upd[[string]$k] = [string]$Updates[$k] }
    }
    $done = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $outLines = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $msPath -PathType Leaf) {
        foreach ($raw in (Get-Content -LiteralPath $msPath -ErrorAction SilentlyContinue)) {
            $tr = $raw.Trim()
            if ($tr -match '^([^#;=][^=]*?)\s*=\s*(.*)$') {
                $k = $Matches[1].Trim()
                if ($upd.ContainsKey($k)) {
                    $v = $upd[$k].Trim()
                    [void]$done.Add($k)
                    if (-not [string]::IsNullOrWhiteSpace($v) -and -not $v.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
                        $outLines.Add("$k = $v")
                    }
                    continue
                }
            }
            $outLines.Add($raw)
        }
    }
    foreach ($kv in $upd.GetEnumerator()) {
        if (-not $done.Contains($kv.Key)) {
            $v = $kv.Value.Trim()
            if (-not [string]::IsNullOrWhiteSpace($v) -and -not $v.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
                $outLines.Add("$($kv.Key) = $v")
            }
        }
    }
    $textOut = if ($outLines.Count -gt 0) { ($outLines -join "`r`n") + "`r`n" } else { "" }
    [void](Write-TextFileAtomicWithRetry -FilePath $msPath -Content $textOut -MaxWaitMs 500)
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

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern IntPtr LoadImageW(IntPtr hInst, string name, uint type, int cx, int cy, uint fuLoad);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string AppID);

    [DllImport("shell32.dll")]
    static extern int SHGetPropertyStoreForWindow(IntPtr hwnd, ref Guid iid, out IPropertyStore propertyStore);

    [DllImport("ole32.dll")]
    static extern int PropVariantClear(ref PropVariant pvar);

    [StructLayout(LayoutKind.Sequential, Pack = 4)]
    struct PropertyKey {
        public Guid fmtid;
        public uint pid;
        public PropertyKey(string guid, uint id) { fmtid = new Guid(guid); pid = id; }
    }

    [StructLayout(LayoutKind.Explicit)]
    struct PropVariant {
        [FieldOffset(0)] public ushort vt;
        [FieldOffset(8)] public IntPtr ptr;
        [FieldOffset(16)] public IntPtr pad;
    }

    [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IPropertyStore {
        int GetCount(out uint cProps);
        int GetAt(uint iProp, out PropertyKey pkey);
        int GetValue(ref PropertyKey key, out PropVariant pv);
        int SetValue(ref PropertyKey key, ref PropVariant pv);
        int Commit();
    }

    static void SetStrProp(IPropertyStore store, PropertyKey key, string value) {
        PropVariant pv = new PropVariant();
        pv.vt = 31; // VT_LPWSTR
        pv.ptr = Marshal.StringToCoTaskMemUni(value);
        try {
            store.SetValue(ref key, ref pv);
        } finally {
            PropVariantClear(ref pv);
        }
    }

    public static int ApplyWindowAppIdentity(IntPtr hwnd, string appId, string displayName, string iconResource, string relaunchCmd) {
        if (hwnd == IntPtr.Zero) return -1;
        Guid iid = new Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99");
        IPropertyStore store;
        int hr = SHGetPropertyStoreForWindow(hwnd, ref iid, out store);
        if (hr != 0 || store == null) return hr;
        try {
            const string fmt = "9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3";
            if (!string.IsNullOrEmpty(appId)) SetStrProp(store, new PropertyKey(fmt, 5), appId);
            if (!string.IsNullOrEmpty(relaunchCmd)) SetStrProp(store, new PropertyKey(fmt, 2), relaunchCmd);
            if (!string.IsNullOrEmpty(iconResource)) SetStrProp(store, new PropertyKey(fmt, 3), iconResource);
            if (!string.IsNullOrEmpty(displayName)) SetStrProp(store, new PropertyKey(fmt, 4), displayName);
            return store.Commit();
        } finally {
            Marshal.ReleaseComObject(store);
        }
    }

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

    // Multi-GPU D3D12 Feature Check (`37-legend a33bccb`) + Resizable BAR OPTIONS16 (`51-larp-battlemage ee57513`)
    [DllImport("dxgi.dll")]
    static extern int CreateDXGIFactory1(ref Guid riid, out IntPtr ppFactory);

    [DllImport("d3d12.dll")]
    static extern int D3D12CreateDevice(IntPtr pAdapter, uint minFeatureLevel, ref Guid riid, out IntPtr ppDevice);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate uint ReleaseDelegate(IntPtr self);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate int EnumAdapters1Delegate(IntPtr factory, uint index, out IntPtr adapter);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate int GetDesc1Delegate(IntPtr adapter, IntPtr pDesc);

    [UnmanagedFunctionPointer(CallingConvention.StdCall)]
    delegate int CheckFeatureSupportDelegate(IntPtr device, uint feature, IntPtr data, uint dataSize);

    public class D3D12AdapterReport {
        public uint Index;
        public string Name;
        public uint VendorId;
        public uint DeviceId;
        public ulong DedicatedVramBytes;
        public ulong SharedMemBytes;
        public bool DeviceOk;
        public uint ShaderModel;
        public int ResourceBindingTier;
        public bool Barycentrics;
        public int RaytracingTier;
        public int MeshShaderTier;
        public bool EnhancedBarriers;
        public bool GpuUploadHeapSupported;
        public bool IsUma;
        public bool FullyCapable;
        public string MissingFeatures;
        public uint LuidLow;
        public int LuidHigh;
        public int HagsState; // 0=Unavailable, 1=Unsupported, 2=Disabled, 3=Enabled
    }

    // Live WDDM 2.7 HAGS query (01-vodka c00f5ed #3192): D3DKMTQueryAdapterInfo(KMTQAITYPE_WDDM_2_7_CAPS = 70)
    const int KMTQAITYPE_WDDM_2_7_CAPS = 70;

    [StructLayout(LayoutKind.Sequential)]
    struct D3DKMT_LUID {
        public uint LowPart;
        public int HighPart;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct D3DKMT_OPENADAPTERFROMLUID {
        public D3DKMT_LUID AdapterLuid;
        public uint hAdapter;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct D3DKMT_QUERYADAPTERINFO {
        public uint hAdapter;
        public int Type;
        public IntPtr pPrivateDriverData;
        public uint PrivateDriverDataSize;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct D3DKMT_CLOSEADAPTER {
        public uint hAdapter;
    }

    [DllImport("gdi32.dll")]
    static extern int D3DKMTOpenAdapterFromLuid(ref D3DKMT_OPENADAPTERFROMLUID pData);

    [DllImport("gdi32.dll")]
    static extern int D3DKMTQueryAdapterInfo(ref D3DKMT_QUERYADAPTERINFO pData);

    [DllImport("gdi32.dll")]
    static extern int D3DKMTCloseAdapter(ref D3DKMT_CLOSEADAPTER pData);

    public static int QueryHagsByLuid(uint luidLow, int luidHigh) {
        try {
            var open = new D3DKMT_OPENADAPTERFROMLUID();
            open.AdapterLuid.LowPart = luidLow;
            open.AdapterLuid.HighPart = luidHigh;
            open.hAdapter = 0;
            if (D3DKMTOpenAdapterFromLuid(ref open) < 0 || open.hAdapter == 0) return 0;
            IntPtr capsBuf = Marshal.AllocHGlobal(4);
            try {
                Marshal.WriteInt32(capsBuf, 0, 0);
                var q = new D3DKMT_QUERYADAPTERINFO();
                q.hAdapter = open.hAdapter;
                q.Type = KMTQAITYPE_WDDM_2_7_CAPS;
                q.pPrivateDriverData = capsBuf;
                q.PrivateDriverDataSize = 4;
                if (D3DKMTQueryAdapterInfo(ref q) < 0) return 0;
                uint val = (uint)Marshal.ReadInt32(capsBuf, 0);
                uint bits = val & 3u;
                if (bits == 3u) return 3; // HwSchSupported && HwSchEnabled
                if (bits == 1u) return 2; // HwSchSupported only
                return 1;                 // Unsupported
            } finally {
                Marshal.FreeHGlobal(capsBuf);
                var close = new D3DKMT_CLOSEADAPTER();
                close.hAdapter = open.hAdapter;
                D3DKMTCloseAdapter(ref close);
            }
        } catch {
            return 0;
        }
    }

    public static int QueryPrimaryHagsState() {
        IntPtr factory = IntPtr.Zero;
        try {
            Guid iidFactory1 = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
            if (CreateDXGIFactory1(ref iidFactory1, out factory) < 0 || factory == IntPtr.Zero) return 0;
            var enumFn = (EnumAdapters1Delegate)Marshal.GetDelegateForFunctionPointer(GetVtblSlot(factory, 12), typeof(EnumAdapters1Delegate));
            IntPtr descBuf = Marshal.AllocHGlobal(320);
            try {
                bool found = false;
                ulong bestVram = 0;
                uint bestLow = 0;
                int bestHigh = 0;
                bool is64 = (IntPtr.Size == 8);
                int luidOff = is64 ? 296 : 284;
                int flagsOff = is64 ? 304 : 292;
                for (uint i = 0; i < 16; i++) {
                    IntPtr adapter = IntPtr.Zero;
                    if (enumFn(factory, i, out adapter) < 0 || adapter == IntPtr.Zero) break;
                    try {
                        for (int b = 0; b < 320; b++) Marshal.WriteByte(descBuf, b, 0);
                        var descFn = (GetDesc1Delegate)Marshal.GetDelegateForFunctionPointer(GetVtblSlot(adapter, 10), typeof(GetDesc1Delegate));
                        if (descFn(adapter, descBuf) < 0) continue;
                        uint flags = (uint)Marshal.ReadInt32(descBuf, flagsOff);
                        if ((flags & 2u) != 0) continue; // Skip WARP / software adapter
                        ulong vram = is64 ? (ulong)Marshal.ReadInt64(descBuf, 272) : (ulong)(uint)Marshal.ReadInt32(descBuf, 272);
                        if (!found || vram > bestVram) {
                            found = true;
                            bestVram = vram;
                            bestLow = (uint)Marshal.ReadInt32(descBuf, luidOff);
                            bestHigh = Marshal.ReadInt32(descBuf, luidOff + 4);
                        }
                    } finally {
                        SafeRelease(adapter);
                    }
                }
                if (!found) return 0;
                return QueryHagsByLuid(bestLow, bestHigh);
            } finally {
                Marshal.FreeHGlobal(descBuf);
            }
        } catch {
            return 0;
        } finally {
            SafeRelease(factory);
        }
    }

    static IntPtr GetVtblSlot(IntPtr comObj, int slot) {
        IntPtr vtbl = Marshal.ReadIntPtr(comObj);
        return Marshal.ReadIntPtr(vtbl, slot * IntPtr.Size);
    }

    static void SafeRelease(IntPtr comObj) {
        if (comObj == IntPtr.Zero) return;
        try {
            var rel = (ReleaseDelegate)Marshal.GetDelegateForFunctionPointer(GetVtblSlot(comObj, 2), typeof(ReleaseDelegate));
            rel(comObj);
        } catch {}
    }

    public static D3D12AdapterReport[] ProbeD3D12Adapters() {
        var list = new System.Collections.Generic.List<D3D12AdapterReport>();
        IntPtr factory = IntPtr.Zero;
        try {
            Guid iidFactory1 = new Guid("770aae78-f26f-4dba-a829-253c83d1b387");
            if (CreateDXGIFactory1(ref iidFactory1, out factory) < 0 || factory == IntPtr.Zero) return list.ToArray();

            var enumFn = (EnumAdapters1Delegate)Marshal.GetDelegateForFunctionPointer(GetVtblSlot(factory, 12), typeof(EnumAdapters1Delegate));
            Guid iidDevice = new Guid("189819f1-1db6-4b57-be54-1821339b85f7");
            const uint D3D_FEATURE_LEVEL_12_0 = 0xC000;
            const uint D3D_FEATURE_LEVEL_11_0 = 0xB000;

            IntPtr descBuf = Marshal.AllocHGlobal(320);
            IntPtr featBuf = Marshal.AllocHGlobal(128);
            try {
                for (uint i = 0; i < 16; i++) {
                    IntPtr adapter = IntPtr.Zero;
                    if (enumFn(factory, i, out adapter) < 0 || adapter == IntPtr.Zero) break;
                    try {
                        for (int b = 0; b < 320; b++) Marshal.WriteByte(descBuf, b, 0);
                        var descFn = (GetDesc1Delegate)Marshal.GetDelegateForFunctionPointer(GetVtblSlot(adapter, 10), typeof(GetDesc1Delegate));
                        if (descFn(adapter, descBuf) < 0) continue;

                        uint flags = (uint)Marshal.ReadInt32(descBuf, 304);
                        if ((flags & 2u) != 0) continue; // Skip WARP / DXGI_ADAPTER_FLAG_SOFTWARE

                        string name = Marshal.PtrToStringUni(descBuf);
                        if (name == null) name = "";
                        name = name.Trim();
                        uint vid = (uint)Marshal.ReadInt32(descBuf, 256);
                        uint did = (uint)Marshal.ReadInt32(descBuf, 260);
                        ulong vram = (ulong)Marshal.ReadInt64(descBuf, 272);
                        ulong shared = (ulong)Marshal.ReadInt64(descBuf, 288);

                        var rep = new D3D12AdapterReport();
                        rep.Index = i;
                        rep.Name = name;
                        rep.VendorId = vid;
                        rep.DeviceId = did;
                        rep.DedicatedVramBytes = vram;
                        rep.SharedMemBytes = shared;
                        int luidOff = (IntPtr.Size == 8) ? 296 : 284;
                        rep.LuidLow = (uint)Marshal.ReadInt32(descBuf, luidOff);
                        rep.LuidHigh = Marshal.ReadInt32(descBuf, luidOff + 4);
                        rep.HagsState = QueryHagsByLuid(rep.LuidLow, rep.LuidHigh);
                        rep.MissingFeatures = "";

                        IntPtr dev = IntPtr.Zero;
                        int hrDev = D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_12_0, ref iidDevice, out dev);
                        if (hrDev < 0 || dev == IntPtr.Zero) {
                            hrDev = D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, ref iidDevice, out dev);
                        }
                        if (hrDev >= 0 && dev != IntPtr.Zero) {
                            rep.DeviceOk = true;
                            try {
                                var chk = (CheckFeatureSupportDelegate)Marshal.GetDelegateForFunctionPointer(GetVtblSlot(dev, 13), typeof(CheckFeatureSupportDelegate));

                                // OPTIONS (0): ResourceBindingTier at offset 16 (exact sizeof = 60)
                                for (int z = 0; z < 60; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 0, featBuf, 60) >= 0) {
                                    rep.ResourceBindingTier = Marshal.ReadInt32(featBuf, 16);
                                }

                                // SHADER_MODEL (7): probe descending 0x68..0x60 (exact sizeof = 4)
                                uint[] sms = new uint[] { 0x68u, 0x67u, 0x66u, 0x65u, 0x60u };
                                foreach (uint candSm in sms) {
                                    Marshal.WriteInt32(featBuf, 0, (int)candSm);
                                    if (chk(dev, 7, featBuf, 4) >= 0) {
                                        rep.ShaderModel = (uint)Marshal.ReadInt32(featBuf, 0);
                                        break;
                                    }
                                }

                                // ARCHITECTURE1 (18): UMA at offset 8 (exact sizeof = 20)
                                for (int z = 0; z < 20; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 18, featBuf, 20) >= 0) {
                                    rep.IsUma = (Marshal.ReadInt32(featBuf, 8) != 0);
                                }

                                // OPTIONS3 (21): BarycentricsSupported at offset 16 (exact sizeof = 20)
                                for (int z = 0; z < 20; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 21, featBuf, 20) >= 0) {
                                    rep.Barycentrics = (Marshal.ReadInt32(featBuf, 16) != 0);
                                }

                                // OPTIONS5 (27): RaytracingTier at offset 8 (exact sizeof = 12)
                                for (int z = 0; z < 12; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 27, featBuf, 12) >= 0) {
                                    rep.RaytracingTier = Marshal.ReadInt32(featBuf, 8);
                                }

                                // OPTIONS7 (32): MeshShaderTier at offset 0 (size 8)
                                for (int z = 0; z < 8; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 32, featBuf, 8) >= 0) {
                                    rep.MeshShaderTier = Marshal.ReadInt32(featBuf, 0);
                                }

                                // OPTIONS12 (41): EnhancedBarriersSupported at offset 4 (size 12)
                                for (int z = 0; z < 12; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 41, featBuf, 12) >= 0) {
                                    rep.EnhancedBarriers = (Marshal.ReadInt32(featBuf, 4) != 0);
                                }

                                // OPTIONS16 (45): GPUUploadHeapSupported at offset 4 (size 8) - Resizable BAR
                                for (int z = 0; z < 8; z++) Marshal.WriteByte(featBuf, z, 0);
                                if (chk(dev, 45, featBuf, 8) >= 0) {
                                    rep.GpuUploadHeapSupported = (Marshal.ReadInt32(featBuf, 4) != 0);
                                }
                            } finally {
                                SafeRelease(dev);
                            }
                        }

                        var miss = new System.Collections.Generic.List<string>();
                        if (!rep.DeviceOk) { miss.Add("D3D12"); }
                        else {
                            if (rep.ShaderModel < 0x66u) miss.Add("SM 6.6");
                            if (rep.ResourceBindingTier < 3) miss.Add("Tier 3 Binding");
                            if (rep.MeshShaderTier < 10) miss.Add("Mesh Shaders");
                            if (!rep.Barycentrics) miss.Add("Barycentrics");
                            if (rep.RaytracingTier < 11) miss.Add("DXR 1.1");
                            if (!rep.EnhancedBarriers) miss.Add("Enhanced Barriers");
                        }
                        rep.FullyCapable = (miss.Count == 0);
                        rep.MissingFeatures = string.Join(", ", miss.ToArray());
                        list.Add(rep);
                    } finally {
                        SafeRelease(adapter);
                    }
                }
            } finally {
                Marshal.FreeHGlobal(featBuf);
                Marshal.FreeHGlobal(descBuf);
            }
        } catch {
        } finally {
            SafeRelease(factory);
        }
        return list.ToArray();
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

function Get-PagefileAudit([double]$RamGb, [string[]]$PagingFilesOverride = $null) {
    $res = [PSCustomObject]@{
        Status          = "OK"
        Mode            = "Managed"
        Value           = "System Managed"
        Note            = "Windows manages virtual memory automatically."
        NeedsFix        = $false
        BestFreeGb      = -1.0
        IsGrowingManual = $false
        InitialMb       = 0
        MaximumMb       = 0
    }
    try {
        $mm = $null
        $pfRaw = @()
        if ($null -ne $PagingFilesOverride) {
            $pfRaw = @($PagingFilesOverride | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        } else {
            $mm = Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management" -ErrorAction SilentlyContinue
            if ($mm -and $mm.PagingFiles) {
                $pfRaw = @($mm.PagingFiles | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            }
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
        $growingHit = $null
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
                    if ($mm -and $mm.ExistingPageFiles) {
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
                if ($initMb -gt 0 -and $maxMb -gt 0 -and $initMb -lt $maxMb -and $null -eq $growingHit) {
                    $growingHit = [PSCustomObject]@{ InitMb = $initMb; MaxMb = $maxMb; Path = $pathPart }
                }
            }
        }

        # Growing manual pagefile warning on ANY PC (`46-ravana 58de8aa9`):
        # Windows refuses memory commits while growing a manual pagefile (triggers os error 1455 crashes).
        if ($growingHit) {
            $iGb = [math]::Round($growingHit.InitMb / 1024.0, 1)
            $mGb = [math]::Round($growingHit.MaxMb / 1024.0, 1)
            $res.Status = "WARN"
            $res.Mode = "CustomGrowing"
            $res.IsGrowingManual = $true
            $res.InitialMb = $growingHit.InitMb
            $res.MaximumMb = $growingHit.MaxMb
            $res.Value = ("{0:N1} GiB set by hand, growing to {1:N1} GiB" -f $iGb, $mGb)
            $res.Note = ("Windows refuses memory commits while growing a manual pagefile (error 1455 crash)! Set InitialSize to {0:N1} GiB ({1} MiB) or click 'Fix Pagefile (Admin)' for System Managed." -f $mGb, $growingHit.MaxMb)
            $res.NeedsFix = $true
            return $res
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
        $res.InitialMb = $customMaxMb
        $res.MaximumMb = $customMaxMb
        $res.Value = ("Custom Fixed {0:N1} GB ({1} MiB)" -f ($customMaxMb / 1024.0), $customMaxMb)
        if ($customMaxMb -lt $minRecMb) {
            $res.Status = if ($customMaxMb -lt 8192) { "FAIL" } else { "WARN" }
            $res.Note = ("Custom pagefile cap ({0} MiB) is below recommended {1} MiB for {2} GB RAM! Click 'Fix Pagefile (Admin)' on the right." -f $customMaxMb, $minRecMb, $RamGb)
            $res.NeedsFix = $true
        } else {
            $res.Status = "PASS"
            $res.Note = "Fixed custom pagefile size meets recommended commit headroom."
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
        Note    = if ($enabled) { "Enabled - lets ButterCreme stop Windows D3D12 background shader threads from contending with CPU. Click 'Disable Dev Mode' to turn off (Admin UAC, no reboot)." } else { "Disabled - Windows D3D background shader threads may steal CPU time. Click 'Enable Dev Mode' to turn on immediately (Admin UAC, no reboot needed)." }
    }
}

function Invoke-SetWinDevMode([bool]$Enable) {
    $val = if ($Enable) { 1 } else { 0 }
    $regExe = Join-Path $env:SystemRoot "System32\reg.exe"
    $argStr = 'add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" /v AllowDevelopmentWithoutDevLicense /t REG_DWORD /d ' + $val + ' /f'
    try {
        $spArgs = @{
            FilePath     = $regExe
            Verb         = "RunAs"
            ArgumentList = $argStr
            WindowStyle  = "Hidden"
            PassThru     = $true
        }
        $proc = Start-Process @spArgs
        if ($proc) {
            $proc.WaitForExit()
            $after = Get-WinDevModeStatus
            return ($proc.ExitCode -eq 0 -and ($after.Enabled -eq $Enable))
        }
    } catch {}
    return $false
}

function Invoke-EnableWinDevMode {
    return (Invoke-SetWinDevMode -Enable $true)
}

function Get-HagsStatus {
    param($PrimaryAdapter = $null)
    $raw = $null
    $mode = $null
    try {
        $raw = (Get-ItemProperty -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" -Name "HwSchMode" -ErrorAction SilentlyContinue).HwSchMode
        if ($null -ne $raw) { $mode = [int]$raw }
    } catch {}

    # Query live WDDM 2.7 HAGS state via D3DKMTQueryAdapterInfo (`01-vodka c00f5ed` #3192);
    # fall back cleanly to HwSchMode registry intent when the live probe is unavailable.
    $liveCode = 0
    try {
        if ($null -ne $PrimaryAdapter -and $PrimaryAdapter.PSObject.Properties['HagsState']) {
            $liveCode = [int]$PrimaryAdapter.HagsState
        } else {
            Ensure-NativeProbe
            if ("BcNativeProbe" -as [type]) {
                $liveCode = [int][BcNativeProbe]::QueryPrimaryHagsState()
            }
        }
    } catch { $liveCode = 0 }

    $liveState = switch ($liveCode) {
        3 { "Enabled" }
        2 { "Disabled" }
        1 { "Unsupported" }
        default { "Unavailable" }
    }

    $enabled = $false
    $configuredEnabled = ($mode -eq 2)
    $pendingReboot = $false
    $status = "TIP"
    $value = ""
    $note = ""

    switch ($liveState) {
        "Enabled" {
            $enabled = $true
            $pendingReboot = ($null -ne $mode -and $mode -eq 1)
            $configuredEnabled = (-not $pendingReboot)
            $status = "OK"
            $value = if ($pendingReboot) { "Enabled (live; off after reboot)" } else { "Enabled (live, WDDM 2.7)" }
            $note = if ($pendingReboot) {
                "HAGS is currently active on this GPU, but disabled in Windows settings (HwSchMode=1). Restart Windows to finish turning it off."
            } else {
                "Active on this GPU (enables GPU-managed scheduling for DLSS Frame Generation and lower present latency). Click 'Disable HAGS' if you hit driver/overlay stutter (Admin UAC + reboot required)."
            }
        }
        "Unsupported" {
            $enabled = $false
            $configuredEnabled = $false
            $status = "INFO"
            $value = "Not supported by GPU"
            $note = "The primary graphics card/driver does not advertise WDDM 2.7 hardware-accelerated GPU scheduling support."
        }
        "Disabled" {
            $enabled = $false
            if ($mode -eq 2) {
                $pendingReboot = $true
                $configuredEnabled = $true
                $status = "TIP"
                $value = "Pending reboot (HwSchMode=2, inactive)"
                $note = "Enabled in Windows settings (HwSchMode=2), but still inactive on this GPU. Restart Windows to activate HAGS (required for DLSS Frame Generation)."
            } else {
                $configuredEnabled = $false
                $status = "TIP"
                $value = if ($null -eq $mode) { "Disabled (live; HwSchMode unset)" } else { "Disabled (live; HwSchMode=$mode)" }
                $note = "Inactive on this GPU. Enabling HAGS unlocks DLSS Frame Generation and lowers present latency; keeping it off can help some older drivers (Admin UAC + reboot required)."
            }
        }
        default {
            # Unavailable: clean fallback to registry HwSchMode
            if ($mode -eq 2) {
                $enabled = $true
                $configuredEnabled = $true
                $status = "OK"
                $value = "Enabled (HwSchMode=2; live check unavailable)"
                $note = "Enabled in Windows settings; the live WDDM 2.7 state could not be checked. Restart Windows if you just turned it on (Admin UAC + reboot required to change)."
            } elseif ($null -eq $mode) {
                $enabled = $false
                $configuredEnabled = $false
                $status = "TIP"
                $value = "OS Default (HwSchMode unset; live check unavailable)"
                $note = "Registry value unset and the live WDDM 2.7 state could not be checked (Windows 11 often runs HAGS ON by default). Click 'Enable HAGS' to pin HwSchMode=2 explicitly (Admin UAC + reboot required)."
            } else {
                $enabled = $false
                $configuredEnabled = $false
                $status = "TIP"
                $value = "Disabled (HwSchMode=$mode; live check unavailable)"
                $note = "Disabled in Windows settings; the live WDDM 2.7 state could not be checked. Enabling HAGS unlocks DLSS Frame Generation and lowers present latency (Admin UAC + reboot required)."
            }
        }
    }

    return [PSCustomObject]@{
        Enabled           = $enabled
        ConfiguredEnabled = $configuredEnabled
        LiveState         = $liveState
        PendingReboot     = $pendingReboot
        Supported         = ($liveState -ne "Unsupported")
        RawValue          = $raw
        Status            = $status
        Value             = $value
        Note              = $note
    }
}

function Invoke-SetHags([bool]$Enable) {
    $val = if ($Enable) { 2 } else { 1 }
    $regExe = Join-Path $env:SystemRoot "System32\reg.exe"
    $argStr = 'add "HKLM\SYSTEM\CurrentControlSet\Control\GraphicsDrivers" /v HwSchMode /t REG_DWORD /d ' + $val + ' /f'
    try {
        $spArgs = @{
            FilePath     = $regExe
            Verb         = "RunAs"
            ArgumentList = $argStr
            WindowStyle  = "Hidden"
            PassThru     = $true
        }
        $proc = Start-Process @spArgs
        if ($proc) {
            $proc.WaitForExit()
            $after = Get-HagsStatus
            return ($proc.ExitCode -eq 0 -and $null -ne $after.RawValue -and [int]$after.RawValue -eq $val)
        }
    } catch {}
    return $false
}

function Get-LargePagesPrivilegeStatus {
    # Checks whether SeLockMemoryPrivilege ('Lock pages in memory') is held in the current Windows user token (`W8E-5`).
    $granted = $false
    try {
        $privOut = (& whoami.exe /priv 2>$null) -join "`n"
        if ($privOut -match '(?i)SeLockMemoryPrivilege') {
            $granted = $true
        }
    } catch {}
    return [PSCustomObject]@{
        Granted = $granted
        Status  = if ($granted) { "OK" } else { "TIP" }
        Value   = if ($granted) { "Granted (2 MiB MEM_LARGE_PAGES ready)" } else { "Not granted (using 4 KiB pages)" }
        Note    = if ($granted) { "SeLockMemoryPrivilege is active - unlocks ButterCreme's 2 MiB Huge Pages PE loader for near-zero iTLB misses." } else { "Optional CPU boost! Grants 'Lock pages in memory' (SeLockMemoryPrivilege) to your user for ButterCreme's 2 MiB Huge Pages loader (Admin UAC + sign out/in once)." }
    }
}

function Invoke-GrantLargePagesPrivilege {
    # 1-click Admin UAC helper granting SeLockMemoryPrivilege to the current user via secedit (`W8E-5`)
    $curSid = ""
    try {
        $curSid = ([System.Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
    } catch {}
    if ([string]::IsNullOrWhiteSpace($curSid)) { return $false }
    $psCmd = @"
`$ErrorActionPreference = 'Stop'
`$sid = '*$curSid'
`$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ('bc-lockmem-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path `$tmpDir -Force | Out-Null
try {
    `$cfg = Join-Path `$tmpDir 'secpol.inf'
    `$sdb = Join-Path `$tmpDir 'secpol.sdb'
    & secedit.exe /export /areas USER_RIGHTS /cfg `$cfg | Out-Null
    `$lines = [System.IO.File]::ReadAllLines(`$cfg)
    `$out = New-Object System.Collections.Generic.List[string]
    `$found = `$false
    foreach (`$ln in `$lines) {
        if (`$ln -match '^\s*SeLockMemoryPrivilege\s*=\s*(.*)$') {
            `$found = `$true
            `$cur = `$Matches[1].Trim()
            if (`$cur -notmatch [regex]::Escape(`$sid)) {
                `$newVal = if (`$cur) { "`$cur,`$sid" } else { `$sid }
                `$out.Add("SeLockMemoryPrivilege = `$newVal")
            } else {
                `$out.Add(`$ln)
            }
        } else {
            `$out.Add(`$ln)
        }
    }
    if (-not `$found) {
        `$inserted = `$false
        for (`$i = 0; `$i -lt `$out.Count; `$i++) {
            if (`$out[`$i].Trim() -ieq '[Privilege Rights]') {
                `$out.Insert(`$i + 1, "SeLockMemoryPrivilege = `$sid")
                `$inserted = `$true; break
            }
        }
        if (-not `$inserted) { `$out.Add('[Privilege Rights]'); `$out.Add("SeLockMemoryPrivilege = `$sid") }
    }
    [System.IO.File]::WriteAllLines(`$cfg, `$out, [System.Text.Encoding]::Unicode)
    & secedit.exe /configure /db `$sdb /cfg `$cfg /areas USER_RIGHTS /quiet
    if (`$LASTEXITCODE -ne 0) { throw "secedit /configure failed (exit `$LASTEXITCODE)" }
    Write-Host 'Granted SeLockMemoryPrivilege (2 MiB Huge Pages)! Sign out and back in (or reboot) to activate.' -ForegroundColor Green
    Start-Sleep -Milliseconds 1400
} finally {
    Remove-Item -LiteralPath `$tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psCmd))
    try {
        $proc = Invoke-VerifiedAdminRun -FilePath "powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -EncodedCommand $enc" -Wait
        if ($proc) { return ($proc.ExitCode -eq 0) }
    } catch {}
    return $false
}

function Get-OptiScalerStatus([string]$BinFolder = "", [string]$GameFolder = "") {
    # OptiScaler detection & parking audit (`37-legend ae966f0`)
    if ([string]::IsNullOrWhiteSpace($BinFolder)) { $BinFolder = $binDir }
    $proxyNames = @("dxgi.dll", "winmm.dll", "version.dll", "dbghelp.dll", "d3d12.dll", "wininet.dll", "winhttp.dll")
    $iniPath = Join-Path $BinFolder "OptiScaler.ini"
    $hasIni = (Test-Path -LiteralPath $iniPath -PathType Leaf)
    $state = "Absent"
    $proxyFile = ""
    $parkedFile = ""
    $variant = "Official"
    $optiFgOn = $false
    $nrSupported = $false
    $nrEnabled = $false

    $testOptiSig = {
        param([string]$FilePath)
        if (-not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return $false }
        try {
            $bytes = [System.IO.File]::ReadAllBytes($FilePath)
            $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)
            return ($ascii.IndexOf("OptiScaler", [System.StringComparison]::OrdinalIgnoreCase) -ge 0)
        } catch { return $false }
    }

    foreach ($pn in $proxyNames) {
        $cand = Join-Path $BinFolder $pn
        if (Test-Path -LiteralPath $cand -PathType Leaf) {
            if ((& $testOptiSig $cand) -or $hasIni) {
                $state = "Active"
                $proxyFile = $pn
                break
            }
        }
        foreach ($sfx in @(".bc-off", ".legend-off")) {
            $parkCand = Join-Path $BinFolder ($pn + $sfx)
            if (Test-Path -LiteralPath $parkCand -PathType Leaf) {
                if ((& $testOptiSig $parkCand) -or $hasIni) {
                    if ($state -eq "Absent") {
                        $state = "Parked"
                        $proxyFile = $pn
                        $parkedFile = $pn + $sfx
                    }
                }
            }
        }
    }

    if ($hasIni) {
        try {
            $iniTxt = [System.IO.File]::ReadAllText($iniPath)
            if ($iniTxt -match '(?im)^\s*\[DlssNr\]') {
                $variant = "NeuralRendering"
                $nrSupported = $true
            }
            if ($iniTxt -match '(?im)^\s*FGType\s*=\s*(optifg|nukems)') { $optiFgOn = $true }
            if ($iniTxt -match '(?ims)\[DlssNr\][^\[]*^\s*Enabled\s*=\s*true') { $nrEnabled = $true }
        } catch {}
    }

    $foreignRootD3D12 = ""
    $rootCore = Join-Path $BinFolder "D3D12Core.dll"
    if (Test-Path -LiteralPath $rootCore -PathType Leaf) { $foreignRootD3D12 = $rootCore }

    $misplaced = New-Object System.Collections.Generic.List[string]
    foreach ($badDir in @((Join-Path $BinFolder "dlss"), $GameFolder)) {
        if (-not [string]::IsNullOrWhiteSpace($badDir) -and (Test-Path -LiteralPath $badDir -PathType Container)) {
            if (Test-Path -LiteralPath (Join-Path $badDir "OptiScaler.ini") -PathType Leaf) {
                $misplaced.Add($badDir)
            }
        }
    }

    return [PSCustomObject]@{
        State            = $state
        Present          = ($state -ne "Absent")
        ProxyName        = $proxyFile
        ParkedFile       = $parkedFile
        HasIni           = $hasIni
        Variant          = $variant
        OptiFgOn         = $optiFgOn
        NrSupported      = $nrSupported
        NrEnabled        = $nrEnabled
        ForeignRootD3D12 = $foreignRootD3D12
        Misplaced        = $misplaced.ToArray()
        HasConflict      = (-not [string]::IsNullOrWhiteSpace($foreignRootD3D12) -or $misplaced.Count -gt 0)
    }
}

function Invoke-ToggleOptiScalerPark([string]$BinFolder = "", [bool]$Park = $true) {
    if ([string]::IsNullOrWhiteSpace($BinFolder)) { $BinFolder = $binDir }
    $st = Get-OptiScalerStatus -BinFolder $BinFolder
    if (-not $st.Present -or [string]::IsNullOrWhiteSpace($st.ProxyName)) {
        return [PSCustomObject]@{ Ok = $false; Message = "No OptiScaler proxy DLL found in $BinFolder." }
    }
    $activePath = Join-Path $BinFolder $st.ProxyName
    $parkedName = if ($st.ParkedFile) { $st.ParkedFile } else { $st.ProxyName + ".bc-off" }
    $parkedPath = Join-Path $BinFolder $parkedName
    try {
        if ($Park -and $st.State -eq "Active" -and (Test-Path -LiteralPath $activePath -PathType Leaf)) {
            $dst = Join-Path $BinFolder ($st.ProxyName + ".bc-off")
            Move-Item -LiteralPath $activePath -Destination $dst -Force -ErrorAction Stop
            return [PSCustomObject]@{ Ok = $true; Message = "Parked $($st.ProxyName) -> $($st.ProxyName).bc-off (OptiScaler.ini untouched)." }
        }
        if (-not $Park -and $st.State -eq "Parked" -and (Test-Path -LiteralPath $parkedPath -PathType Leaf)) {
            Move-Item -LiteralPath $parkedPath -Destination $activePath -Force -ErrorAction Stop
            return [PSCustomObject]@{ Ok = $true; Message = "Restored $parkedName -> $($st.ProxyName)." }
        }
        return [PSCustomObject]@{ Ok = $false; Message = "OptiScaler is already in state '$($st.State)'." }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Message = "Could not toggle OptiScaler: $($_.Exception.Message)" }
    }
}

function Invoke-ParkForeignRootD3D12([string]$BinFolder = "") {
    if ([string]::IsNullOrWhiteSpace($BinFolder)) { $BinFolder = $binDir }
    $rootCore = Join-Path $BinFolder "D3D12Core.dll"
    if (-not (Test-Path -LiteralPath $rootCore -PathType Leaf)) {
        return [PSCustomObject]@{ Ok = $false; Message = "No foreign root D3D12Core.dll found in $BinFolder." }
    }
    try {
        $parkDir = Join-Path $BinFolder "_bc-parked"
        New-Item -ItemType Directory -Path $parkDir -Force | Out-Null
        $dst = Join-Path $parkDir "D3D12Core.dll"
        Move-Item -LiteralPath $rootCore -Destination $dst -Force -ErrorAction Stop
        return [PSCustomObject]@{ Ok = $true; Message = "Moved foreign root D3D12Core.dll -> _bc-parked\D3D12Core.dll." }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Message = "Could not park foreign root D3D12Core.dll: $($_.Exception.Message)" }
    }
}

function Get-NvidiaGpuClassification([string]$Name = "", [int]$VendorId = 0, [int]$DeviceId = 0, [string]$PnpDeviceId = "") {
    # PCI VEN_10DE/DEV_xxxx RTX/GTX classifier (`26-mandy 910a519c1` + `1e86ea9c6`)
    # + Workstation RTX A / Ada / PRO Blackwell rules (`03-gimzzy 9cde189`)
    # + Unsupported NVIDIA GeForce GTX detection (`47-clancy-larp 977ff3c`).
    $vid = $VendorId
    $did = $DeviceId
    if ($PnpDeviceId) {
        if ($vid -eq 0 -and $PnpDeviceId -match '(?i)VEN_([0-9A-F]{4})') { $vid = [Convert]::ToInt32($Matches[1], 16) }
        if ($did -eq 0 -and $PnpDeviceId -match '(?i)DEV_([0-9A-F]{4})') { $did = [Convert]::ToInt32($Matches[1], 16) }
    }
    $cleanName = if ($Name) { ($Name -replace '\0.*$', '' -replace '\s+', ' ').Trim() } else { "" }
    $upper = $cleanName.ToUpperInvariant()

    $isNvidia = ($vid -eq 0x10DE) -or ($upper -match '\b(NVIDIA|GEFORCE|QUADRO|RTX|GTX|TITAN)\b')
    $series = 0
    $arch = "unknown"
    $isWorkstation = $false
    $isUnsupportedGtx = $false
    $byPciFallback = $false

    if ($isNvidia) {
        # 1. Workstation RTX PRO Blackwell (`03-gimzzy 9cde189`)
        if ($upper -match '^(?:NVIDIA\s+)?RTX\s+PRO\s+(500|1000|2000|3000|4000|4500|5000|6000)\s+BLACKWELL(?:\s+(?:GENERATION|LAPTOP\s+GPU|MOBILE|SFF\s+EDITION|MAX-Q|WORKSTATION\s+EDITION))*$') {
            $series = 50; $arch = "blackwell"; $isWorkstation = $true
        }
        # 2. Workstation RTX Ada Generation (`03-gimzzy 9cde189`)
        elseif ($upper -match '^(?:NVIDIA\s+)?RTX\s+(2000|3000|3500|4000|5000|6000)(?:\s+SFF)?\s+ADA(?:\s+(?:GENERATION|LAPTOP(?:\s+GPU)?|MOBILE(?:\s+GPU)?))*$') {
            $series = 40; $arch = "ada"; $isWorkstation = $true
        }
        # 3. Workstation RTX A-series Ampere (`03-gimzzy 9cde189`)
        elseif ($upper -match '^(?:NVIDIA\s+)?RTX\s+A(400|500|1000|2000|3000|4000|4500|5000|5500|6000)(?:\s+(?:6GB|8GB|12GB|16GB|24GB|48GB|LAPTOP\s+GPU|MOBILE(?:\s+GPU)?))*$') {
            $series = 30; $arch = "ampere"; $isWorkstation = $true
        }
        # 4. Consumer GeForce RTX 20/30/40/50
        elseif ($upper -match '\bRTX\s*(50\d\d)\b') { $series = 50; $arch = "blackwell" }
        elseif ($upper -match '\bRTX\s*(40\d\d)\b') { $series = 40; $arch = "ada" }
        elseif ($upper -match '\bRTX\s*(30\d\d)\b') { $series = 30; $arch = "ampere" }
        elseif ($upper -match '\bRTX\s*(20\d\d)\b') { $series = 20; $arch = "turing" }
        # 5. Unsupported NVIDIA GeForce GTX (GTX 16xx Turing lacks DXR 1.1/DLSS; GTX 10xx Pascal & older lack mesh shaders/DXR 1.1)
        elseif ($upper -match '\bGTX\b' -and $upper -notmatch '\bRTX\b') {
            $isUnsupportedGtx = $true
            if ($upper -match '\bGTX\s*16\d\d\b') { $arch = "turing-gtx" }
            elseif ($upper -match '\bGTX\s*10\d\d\b') { $arch = "pascal" }
            elseif ($upper -match '\bGTX\s*9\d\d\b') { $arch = "maxwell" }
            else { $arch = "legacy-gtx" }
        }
        # 6. PCI VEN_10DE / DEV_xxxx fallback when name is scrambled or omits NVIDIA keywords (`26-mandy 910a519c1`)
        elseif ($vid -eq 0x10DE -and $did -gt 0 -and ($upper -notmatch '\b(RTX|GTX|GEFORCE|QUADRO|TITAN|NVIDIA)\b')) {
            if (($did -ge 0x2B80 -and $did -le 0x2DFF) -or ($did -ge 0x2F00 -and $did -le 0x2F7F)) {
                $series = 50; $arch = "blackwell"; $byPciFallback = $true
            } elseif ($did -ge 0x2680 -and $did -le 0x28FF) {
                $series = 40; $arch = "ada"; $byPciFallback = $true
            } elseif (($did -ge 0x2200 -and $did -le 0x227F) -or ($did -ge 0x2400 -and $did -le 0x25FF)) {
                $series = 30; $arch = "ampere"; $byPciFallback = $true
            } elseif ($did -ge 0x1E00 -and $did -le 0x1F7F) {
                $series = 20; $arch = "turing"; $byPciFallback = $true
            } elseif (($did -ge 0x1F80 -and $did -le 0x1FFF) -or ($did -ge 0x2180 -and $did -le 0x21FF)) {
                $isUnsupportedGtx = $true; $arch = "turing-gtx"; $byPciFallback = $true
            } elseif ($did -ge 0x1B00 -and $did -le 0x1CFF) {
                $isUnsupportedGtx = $true; $arch = "pascal"; $byPciFallback = $true
            }
        }
    }

    $tag = if ($isWorkstation) { "Workstation RTX ($arch)" } elseif ($isUnsupportedGtx) { "Unsupported GTX ($arch)" } elseif ($byPciFallback) { "RTX ${series}-series via PCI ID (0x$($did.ToString('X4')))" } elseif ($series -gt 0) { "RTX ${series}-series ($arch)" } else { "" }

    return [PSCustomObject]@{
        IsNvidia              = $isNvidia
        VendorId              = $vid
        DeviceId              = $did
        Series                = $series
        Arch                  = $arch
        IsWorkstation         = $isWorkstation
        IsUnsupportedGtx      = $isUnsupportedGtx
        DetectedByPciFallback = $byPciFallback
        DisplayTag            = $tag
    }
}

function Test-UnsupportedNvidiaGtxGpu([string]$Name = "", [int]$VendorId = 0, [int]$DeviceId = 0, [string]$PnpDeviceId = "") {
    # Pre-launch unsupported NVIDIA GeForce GTX detector (`47-clancy-larp 977ff3c` / `17249f4`).
    # RTX 20+, Workstation RTX, AMD RDNA 2+ (RX 6000/7000/9000), and Intel Arc are unaffected.
    $cls = Get-NvidiaGpuClassification -Name $Name -VendorId $VendorId -DeviceId $DeviceId -PnpDeviceId $PnpDeviceId
    $cleanName = if ($Name) { ($Name -replace '\0.*$', '' -replace '\s+', ' ').Trim() } else { "" }
    if (-not $cls.IsUnsupportedGtx) {
        return [PSCustomObject]@{
            IsUnsupportedGtx = $false
            GpuName          = $cleanName
            Arch             = $cls.Arch
            Reason           = ""
            ShortWarning     = ""
            Detail           = ""
        }
    }
    $reason = if ($cls.Arch -eq "turing-gtx") {
        "NVIDIA GeForce GTX 16-series (Turing) GPUs lack hardware DXR 1.1 ray tracing and DLSS required for ButterCreme."
    } elseif ($cls.Arch -eq "pascal") {
        "NVIDIA GeForce GTX 10-series (Pascal) GPUs lack hardware Mesh Shaders, SV_Barycentrics, and DXR 1.1 (DirectX 12 Ultimate)."
    } else {
        "NVIDIA GeForce GTX GPUs lack required DirectX 12 Ultimate hardware (Mesh Shaders, SV_Barycentrics, and DXR 1.1)."
    }
    $shortWarn = "Unsupported NVIDIA GTX GPU ($cleanName) - requires RTX 20+, AMD RX 6000+, or Intel Arc."
    $detail = "Your graphics card ($cleanName) is an NVIDIA GeForce GTX, which is not supported. $reason On NVIDIA, ButterCreme supports GeForce RTX 20 or newer (plus AMD Radeon RX 6000 or newer and Intel Arc with a current driver)."
    return [PSCustomObject]@{
        IsUnsupportedGtx = $true
        GpuName          = $cleanName
        Arch             = $cls.Arch
        Reason           = $reason
        ShortWarning     = $shortWarn
        Detail           = $detail
    }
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
    # Clean-room ButterCreme RDNA 4 local-shadow guard (`W11E++-4` / `25-victory-bogdy cd1dd79` concept):
    # When applying an RT-enabled preset on AMD RX 9000 (RDNA 4), auto-set rt_local_shadows = low
    # to avoid blocky/staircase indoor shadow regressions. Never overwrites 'ingame' user selections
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
        Note  = "AMD RX 9000 (RDNA 4): auto-sets rt_local_shadows = low for RT preset '$pLow' to avoid blocky indoor local-shadow regressions."
    }
}

function Parse-RadeonSoftwareVersion([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return $null }
    $clean = $Raw.Trim().Trim('"').Trim("'")
    if ($clean -notmatch '^(\d+)\.(\d+)(?:\.(\d+))?(?:\.(\d+))?$') { return $null }
    try {
        return [PSCustomObject]@{
            Major = [int]$Matches[1]
            Minor = [int]$Matches[2]
            Patch = if ($Matches[3]) { [int]$Matches[3] } else { 0 }
            Build = if ($Matches[4]) { [int]$Matches[4] } else { 0 }
            Raw   = $clean
        }
    } catch { return $null }
}

function Compare-ParsedRadeonVersion($A, $B) {
    if ($null -eq $A -and $null -eq $B) { return 0 }
    if ($null -eq $A) { return -1 }
    if ($null -eq $B) { return 1 }
    foreach ($field in @("Major", "Minor", "Patch", "Build")) {
        $va = [int]$A.$field
        $vb = [int]$B.$field
        if ($va -ne $vb) {
            return $(if ($va -gt $vb) { 1 } else { -1 })
        }
    }
    return 0
}

function Select-HighestRadeonSoftwareVersion([object[]]$Entries, [string]$TargetGpuName = "") {
    # Parses ALL valid RadeonSoftwareVersion entries across display adapter subkeys and picks
    # the highest semantic version (order-independent, avoiding stale iGPU/secondary subkeys;
    # ref `60-vodka-rdna f71a742`). Prefers entries matching TargetGpuName when present.
    if (-not $Entries -or $Entries.Count -eq 0) { return "" }
    $targetClean = if ($TargetGpuName) { $TargetGpuName.Trim() } else { "" }
    $bestMatched = $null
    $bestAny = $null

    foreach ($ent in $Entries) {
        if ($null -eq $ent) { continue }
        $verStr = ""
        $descStr = ""
        if ($ent -is [string]) {
            $verStr = $ent
        } else {
            if ($ent.PSObject.Properties['RadeonSoftwareVersion']) { $verStr = [string]$ent.RadeonSoftwareVersion }
            elseif ($ent.PSObject.Properties['Version']) { $verStr = [string]$ent.Version }
            if ($ent.PSObject.Properties['DriverDesc']) { $descStr = [string]$ent.DriverDesc }
            elseif ($ent.PSObject.Properties['Name']) { $descStr = [string]$ent.Name }
        }
        $parsed = Parse-RadeonSoftwareVersion $verStr
        if ($null -eq $parsed) { continue }

        if ($targetClean -and -not [string]::IsNullOrWhiteSpace($descStr) -and $descStr.Trim().Equals($targetClean, [System.StringComparison]::OrdinalIgnoreCase)) {
            if ((Compare-ParsedRadeonVersion $parsed $bestMatched) -gt 0) {
                $bestMatched = $parsed
            }
        }
        if ((Compare-ParsedRadeonVersion $parsed $bestAny) -gt 0) {
            $bestAny = $parsed
        }
    }

    if ($null -ne $bestMatched) { return $bestMatched.Raw }
    if ($null -ne $bestAny) { return $bestAny.Raw }
    return ""
}

function Get-AmdRadeonDriverVersion([string]$TargetGpuName = "", [object[]]$RegistryEntriesOverride = $null) {
    if ($null -ne $RegistryEntriesOverride) {
        return (Select-HighestRadeonSoftwareVersion -Entries $RegistryEntriesOverride -TargetGpuName $TargetGpuName)
    }
    $entries = New-Object System.Collections.Generic.List[object]
    try {
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*"
        foreach ($sub in @(Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue)) {
            $rv = $null
            if ($sub.PSObject.Properties['RadeonSoftwareVersion']) { $rv = [string]$sub.RadeonSoftwareVersion }
            if ([string]::IsNullOrWhiteSpace($rv)) { continue }
            $dd = if ($sub.PSObject.Properties['DriverDesc']) { [string]$sub.DriverDesc } else { "" }
            $entries.Add([PSCustomObject]@{ DriverDesc = $dd; RadeonSoftwareVersion = $rv })
        }
    } catch {}
    $best = Select-HighestRadeonSoftwareVersion -Entries $entries.ToArray() -TargetGpuName $TargetGpuName
    if (-not [string]::IsNullOrWhiteSpace($best)) { return $best }

    # Fallback: HKLM\SOFTWARE\AMD\CN
    try {
        $cn = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\AMD\CN" -Name "RadeonSoftwareVersion" -ErrorAction SilentlyContinue
        if ($cn -and $cn.RadeonSoftwareVersion) {
            $p = Parse-RadeonSoftwareVersion ([string]$cn.RadeonSoftwareVersion)
            if ($p) { return $p.Raw }
        }
    } catch {}
    return ""
}

function Parse-HardwareFeatureCheckLine([string]$Text) {
    # Parses structured adapter-rejection output from `larp.exe` (`host.rs`):
    #   missing=barycentrics|mesh_tier|shader_model sm=<...> mesh_tier=<...> driver=<...>
    # (tab- or space-separated; comma- or pipe-delimited missing tokens; ref `47-clancy-larp 17249f4`).
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $lines = @($Text -split "`r?`n")
    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        $ln = [string]$lines[$i]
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

        $detailParts = New-Object System.Collections.Generic.List[string]
        if ($smVal) { $detailParts.Add("Shader Model $smVal") }
        if ($meshLabel -ne "Unknown") { $detailParts.Add("Mesh Tier $meshLabel") }
        if ($driverVal) { $detailParts.Add("Driver $driverVal") }
        $capText = if ($detailParts.Count -gt 0) { $detailParts -join ", " } else { "details unavailable" }

        $guidance = if ($likelyOldDriver) {
            "Likely outdated graphics driver: your GPU supports Mesh Shaders ($meshLabel) but only reports Shader Model $smVal. Install the latest NVIDIA, AMD Adrenalin, or Intel Arc driver and relaunch."
        } else {
            "First update to the latest NVIDIA, AMD Adrenalin, or Intel Arc driver, and on dual-GPU laptops pin bin\larp.exe to your dedicated GPU. If it still fails on a current driver, the GPU lacks required DirectX 12 Ultimate hardware (supported: NVIDIA RTX 20+, AMD RX 6000+, Intel Arc; NVIDIA GTX cards are not supported)."
        }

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
            Summary         = "Missing: $($friendly -join ', ') ($capText)"
            Guidance        = $guidance
            RawLine         = $ln.Trim()
        }
    }
    return $null
}

function Get-HighPerfGpuStatus {
    $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
    $targets = @()
    if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $targets += $larpExe }
    if (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $targets += $larpDiagExe }
    if ($targets.Count -eq 0) {
        return [PSCustomObject]@{ AllSet = $true; HasTargets = $false; Status = "INFO"; Value = "No build installed yet"; Note = "High-Performance GPU preference will be registered automatically for bin\larp.exe & bin\larp-diag.exe once downloaded." }
    }
    $missing = @()
    foreach ($t in $targets) {
        $cur = $null
        try { $cur = (Get-ItemProperty -LiteralPath $regPath -Name $t -ErrorAction SilentlyContinue).$t } catch {}
        if ($cur -ne "GpuPreference=2;") { $missing += ([System.IO.Path]::GetFileName($t)) }
    }
    $ok = ($missing.Count -eq 0)
    return [PSCustomObject]@{
        AllSet     = $ok
        HasTargets = $true
        Status     = if ($ok) { "OK" } else { "TIP" }
        Value      = if ($ok) { "Registered for " + (($targets | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join " + ") } else { "Not yet set for: " + ($missing -join ", ") }
        Note       = if ($ok) { "Windows Graphics Settings pins ButterCreme binaries to your dedicated High-Performance GPU." } else { "Pins bin\larp.exe & bin\larp-diag.exe to your dedicated High-Performance GPU in Windows Graphics Settings." }
    }
}

function Set-HighPerfGpuBothExes {
    try {
        $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path -LiteralPath $regPath)) { New-Item -Path $regPath -Force | Out-Null }
        $count = 0
        $larpBenchExe = Join-Path $binDir "larp-bench.exe"
        foreach ($cand in @($larpExe, $larpDiagExe, $larpBenchExe)) {
            if (Test-Path -LiteralPath $cand -PathType Leaf) {
                Set-ItemProperty -LiteralPath $regPath -Name $cand -Value "GpuPreference=2;" -Type String
                $count++
            }
        }
        return ($count -gt 0)
    } catch { return $false }
}

function Get-GameConfigStoreStatus {
    # Read-only status of opt-in HKCU\System\GameConfigStore\Children ("Remember this is a game")
    # registration for Game Mode / dual-CCD X3D parking (`12-funk-larp 47b0184` / `larp-frontier`).
    $gbRoot = "HKCU:\System\GameConfigStore\Children"
    $targets = @()
    if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $targets += $larpExe }
    if (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $targets += $larpDiagExe }
    $storeExists = Test-Path -LiteralPath $gbRoot
    if ($targets.Count -eq 0) {
        return [PSCustomObject]@{ AllSet = $true; HasTargets = $false; StoreExists = $storeExists; Status = "INFO"; Value = "No build installed yet"; Note = "Opt-in: once bin\larp.exe is installed, you can register it under HKCU\System\GameConfigStore\Children for Windows Game Mode / dual-CCD X3D core parking (no Admin required)." }
    }
    if (-not $storeExists) {
        return [PSCustomObject]@{ AllSet = $false; HasTargets = $true; StoreExists = $false; Status = "INFO"; Value = "GameConfigStore unavailable"; Note = "Windows Game Bar registry store (HKCU\System\GameConfigStore\Children) was not found on this OS." }
    }
    $known = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    try {
        foreach ($child in @(Get-ChildItem -LiteralPath $gbRoot -ErrorAction SilentlyContinue)) {
            try {
                $mp = (Get-ItemProperty -LiteralPath $child.PSPath -Name "MatchedExeFullPath" -ErrorAction SilentlyContinue).MatchedExeFullPath
                if (-not [string]::IsNullOrWhiteSpace($mp)) { [void]$known.Add([string]$mp) }
            } catch {}
        }
    } catch {}
    $missing = @()
    foreach ($t in $targets) {
        if (-not $known.Contains($t)) { $missing += ([System.IO.Path]::GetFileName($t)) }
    }
    $ok = ($missing.Count -eq 0)
    return [PSCustomObject]@{
        AllSet      = $ok
        HasTargets  = $true
        StoreExists = $true
        Status      = if ($ok) { "OK" } else { "INFO" }
        Value       = if ($ok) { "Registered for " + (($targets | ForEach-Object { [System.IO.Path]::GetFileName($_) }) -join " + ") } else { "Not registered (opt-in): " + ($missing -join ", ") }
        Note        = if ($ok) { "Registered under HKCU\System\GameConfigStore\Children ('Remember this is a game') so Windows Game Mode and dual-CCD X3D parking recognize this install." } else { "Opt-in (strictly HKCU, no Admin UAC): writes 'Remember this is a game' under HKCU\System\GameConfigStore\Children so Windows Game Mode and dual-CCD Ryzen X3D core parking recognize this install." }
    }
}

function Register-GameConfigStoreExes {
    # Strictly user-triggered HKCU\System\GameConfigStore\Children registration (`12-funk-larp 47b0184`).
    $gbRoot = "HKCU:\System\GameConfigStore\Children"
    if (-not (Test-Path -LiteralPath $gbRoot)) { return $false }
    try {
        Add-Type -AssemblyName System.Security -ErrorAction Stop
        $known = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($child in @(Get-ChildItem -LiteralPath $gbRoot -ErrorAction SilentlyContinue)) {
            try {
                $mp = (Get-ItemProperty -LiteralPath $child.PSPath -Name "MatchedExeFullPath" -ErrorAction SilentlyContinue).MatchedExeFullPath
                if (-not [string]::IsNullOrWhiteSpace($mp)) { [void]$known.Add([string]$mp) }
            } catch {}
        }
        $registered = 0
        foreach ($cand in @($larpExe, $larpDiagExe)) {
            if (-not (Test-Path -LiteralPath $cand -PathType Leaf)) { continue }
            if ($known.Contains($cand)) { $registered++; continue }
            $nameBytes = [System.Text.Encoding]::Unicode.GetBytes([System.IO.Path]::GetFileName($cand))
            $gbParent = [System.Security.Cryptography.ProtectedData]::Protect($nameBytes, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
            $gbKey = Join-Path $gbRoot ([guid]::NewGuid().ToString())
            New-Item -Path $gbKey -Force -ErrorAction Stop | Out-Null
            try {
                New-ItemProperty -LiteralPath $gbKey -Name "Type" -PropertyType DWord -Value 1 -Force | Out-Null
                New-ItemProperty -LiteralPath $gbKey -Name "Revision" -PropertyType DWord -Value 1 -Force | Out-Null
                New-ItemProperty -LiteralPath $gbKey -Name "Flags" -PropertyType DWord -Value 17 -Force | Out-Null
                New-ItemProperty -LiteralPath $gbKey -Name "Parent" -PropertyType Binary -Value $gbParent -Force | Out-Null
                New-ItemProperty -LiteralPath $gbKey -Name "ExeParentDirectory" -PropertyType String -Value (Split-Path -Parent $cand) -Force | Out-Null
                New-ItemProperty -LiteralPath $gbKey -Name "MatchedExeFullPath" -PropertyType String -Value $cand -Force | Out-Null
                $registered++
            } catch {
                Remove-Item -LiteralPath $gbKey -Recurse -Force -ErrorAction SilentlyContinue
                throw
            }
        }
        return ($registered -gt 0)
    } catch {
        return $false
    }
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
    try {
        $full = [System.IO.Path]::GetFullPath($norm).TrimEnd('\', '/')
    } catch { return $false }
    # Reject drive roots (e.g. C:\), system roots, and bare user profile root
    if ($full -match '^[A-Za-z]:$' -or $full.Length -lt 4) { return $false }
    $blocked = @(
        $env:SystemRoot,
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        $env:USERPROFILE,
        $env:LOCALAPPDATA,
        $env:APPDATA
    ) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | ForEach-Object { $_.TrimEnd('\', '/') }
    foreach ($b in $blocked) {
        if ($full.Equals($b, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
        if ($env:SystemRoot -and $full.StartsWith(($env:SystemRoot.TrimEnd('\', '/') + "\"), [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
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
    $isUmaGpu = ($GpuInfo -and $GpuInfo.PSObject.Properties['IsUma'] -and [bool]$GpuInfo.IsUma)
    $vram = if ($GpuInfo) { [double]$GpuInfo.VramGb } else { 0.0 }
    if ($isStrixHalo -or $isUmaGpu) {
        return [PSCustomObject]@{
            Preset        = "uma"
            Compact8GbAmd = $false
            Compact6Gb    = $false
            Note          = "Recommended for Unified Memory APU / Handheld (UMA): UMA Auto Mode (Series S, Reduced RT, RT Minimize Memory, Texture Drop 1)."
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

function Get-ActiveCacheDir {
    if ($script:prefs -and $script:prefs.PSObject.Properties['cacheDir'] -and -not [string]::IsNullOrWhiteSpace($script:prefs.cacheDir)) {
        if (Test-SafeDataDir $script:prefs.cacheDir) {
            return (Normalize-FolderPath $script:prefs.cacheDir)
        }
    }
    return (Join-Path $rootDir "cache")
}

# 32-hop junction/symlink-aware shader & pack cache migration adapted from
# larp-more-better af6892c (packaging/frontier-launcher/bin/tracks.ps1:31-155, 173-234).
function Get-CachePathRoot([string]$PathValue) {
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return "" }
    if ($PathValue -match '^(\\\\\?\\Volume\{[^}]+\})(?:\\|$)') { return ($Matches[1] + '\') }
    if ($PathValue -match '^([A-Za-z]:)(?:$|\\|/)') { return ($Matches[1].ToUpperInvariant() + '\') }
    try { return [System.IO.Path]::GetPathRoot($PathValue) } catch { return "" }
}

function Resolve-RealPath([string]$PathValue) {
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return "" }
    $full = $PathValue.TrimEnd('\', '/')
    if ($full -notmatch '^\\\\\?\\Volume\{') {
        try { $full = [System.IO.Path]::GetFullPath($PathValue).TrimEnd('\', '/') } catch { $full = $PathValue.TrimEnd('\', '/') }
    }
    for ($hop = 0; $hop -lt 32; $hop++) {
        if ($full -match '^\\\\\?\\Volume\{') { return $full }
        $pathRoot = Get-CachePathRoot $full
        if (-not $pathRoot) { return $full }
        $relTail = if ($full.Length -gt $pathRoot.Length) { $full.Substring($pathRoot.Length) } else { "" }
        $parts = @($relTail.Split([char[]]@('\', '/'), [System.StringSplitOptions]::RemoveEmptyEntries))
        $at = $pathRoot
        $linked = $null
        for ($k = 0; $k -lt $parts.Count; $k++) {
            $at = Join-Path $at $parts[$k]
            $item = Get-Item -LiteralPath $at -Force -ErrorAction SilentlyContinue
            if (-not $item) { break }
            $target = @($item.Target | Where-Object { $_ })
            if (-not $item.LinkType -or -not $target.Count) { continue }
            $next = [string]$target[0]
            if ($next.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
                $next = '\\' + $next.Substring(8)
            } elseif ($next -match '^\\\\\?\\[A-Za-z]:') {
                $next = $next.Substring(4)
            } elseif ($next -match '^Volume\{') {
                $next = '\\?\' + $next
            }
            if ($next -match '^[A-Za-z]:$') { $next = $next + '\' }
            if ($next -notmatch '^\\\\\?\\Volume\{' -and -not [System.IO.Path]::IsPathRooted($next)) {
                $next = Join-Path (Split-Path -Parent $at) $next
            }
            foreach ($rest in @($parts | Select-Object -Skip ($k + 1))) {
                $next = Join-Path $next $rest
            }
            $linked = $next
            break
        }
        if (-not $linked) { return $full }
        if ($linked -match '^\\\\\?\\Volume\{') { return $linked.TrimEnd('\', '/') }
        try { $full = [System.IO.Path]::GetFullPath($linked).TrimEnd('\', '/') } catch { return $linked.TrimEnd('\', '/') }
    }
    return $full
}

function Move-CacheItem([string]$From, [string]$To) {
    if (Test-Path -LiteralPath $From -PathType Container) {
        [System.IO.Directory]::Move($From, $To)
    } else {
        [System.IO.File]::Move($From, $To)
    }
}

function Copy-CacheItemToStaging([string]$Item, [string]$Parent, [hashtable]$Stagings) {
    if (-not $Stagings.ContainsKey($Parent)) {
        $Stagings[$Parent] = Join-Path $Parent ('.staging-{0}-{1}' -f $PID, [guid]::NewGuid().ToString('N'))
        [void][System.IO.Directory]::CreateDirectory($Stagings[$Parent])
    }
    $staged = Join-Path $Stagings[$Parent] ([guid]::NewGuid().ToString('N'))
    Copy-Item -LiteralPath $Item -Destination $staged -Recurse -Force -ErrorAction Stop
    return $staged
}

function Publish-CacheItem($Item, [bool]$SameDrive, [hashtable]$Stagings, [string]$Staged = "") {
    if (-not $Staged -and $SameDrive) {
        try {
            Move-CacheItem $Item.From $Item.To
            return $true
        } catch {
            if (Test-Path -LiteralPath $Item.To) { throw }
        }
    }
    if (-not $Staged) { $Staged = Copy-CacheItemToStaging $Item.From (Split-Path -Parent $Item.To) $Stagings }
    Move-CacheItem $Staged $Item.To
    return $false
}

function Test-CompleteCacheGenerationDir([string]$Dir) {
    (-not (Test-Path -LiteralPath (Join-Path $Dir '.compact.incomplete'))) -and
        [bool]@(Get-ChildItem -LiteralPath $Dir -Filter '*.data' -File -Force -ErrorAction SilentlyContinue).Count
}

function Test-CacheDirHasPack([string]$Dir) {
    (Test-Path -LiteralPath $Dir -PathType Container) -and
        [bool]@(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue | Where-Object {
            $_.Name -notlike '.removing-*' -and ($_.Name -match '\.(data|index)$' -or ($_.Name -match '-generation-' -and (Test-CompleteCacheGenerationDir $_.FullName)))
        }).Count
}

function Get-CachePackScopes([string]$Dir, [bool]$WithLocks = $false) {
    $stems = [ordered]@{}
    foreach ($i in @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue)) {
        if ($i.Name -like '.*') { continue }
        if ($i.Name -match '\.(data|index)$|\.shard-|-generation-' -or ($WithLocks -and $i.Name -match '\.lock$')) {
            $stems[($i.Name -replace '(\.data|\.index|\.lock|\.shard-.*|-generation-.*)$', '')] = $true
        } elseif ($i.PSIsContainer -and -not $i.LinkType) {
            Get-CachePackScopes $i.FullName $WithLocks
        }
    }
    foreach ($stem in $stems.Keys) { [PSCustomObject]@{ Dir = $Dir; Stem = $stem } }
}

function Get-MissingCacheItems([string]$From, [string]$To) {
    $packed = Test-CacheDirHasPack $To
    foreach ($i in @(Get-ChildItem -LiteralPath $From -Force -ErrorAction SilentlyContinue)) {
        if ($i.Name -like '.staging-*' -or $i.Name -like '.removing-*' -or $i.Name -match '\.lock$') { continue }
        $loose = $i.Name -like '.*'
        $generation = (-not $loose) -and ($i.Name -match '-generation-')
        if ($generation -and -not (Test-CompleteCacheGenerationDir $i.FullName)) { continue }
        $pack = (-not $loose) -and ($i.Name -match '\.(data|index)$|\.shard-|-generation-')
        if ($packed -and $pack) { continue }
        $dest = Join-Path $To $i.Name
        $exists = Test-Path -LiteralPath $dest
        $replace = $generation -and (Test-Path -LiteralPath $dest -PathType Container) -and -not (Test-CompleteCacheGenerationDir $dest)
        $tree = $i.PSIsContainer -and (-not $i.LinkType) -and (-not $generation) -and (-not $loose)
        if ($tree -and ((Test-Path -LiteralPath $dest -PathType Container) -or ((-not $exists) -and [bool]@(Get-CachePackScopes $i.FullName $true).Count))) {
            Get-MissingCacheItems $i.FullName $dest
        } elseif ((-not $exists) -or $replace) {
            $rank = if ($i.Name -match '\.index$') { 3 } elseif ($i.Name -match '\.data$') { 2 } elseif ($generation) { 1 } else { 0 }
            $stem = $i.Name -replace '(\.data|\.index|\.shard-.*|-generation-.*)$', ''
            [PSCustomObject]@{ From = $i.FullName; To = $dest; Pack = $pack; Rank = $rank; Stem = $stem; Replace = $replace }
        }
    }
}

function Move-LegacyCache([string]$From, [string]$To, $SameDrive = $null, [hashtable]$Outcome = @{}) {
    if ([string]::IsNullOrWhiteSpace($From) -or [string]::IsNullOrWhiteSpace($To)) { return }
    if (-not (Test-Path -LiteralPath $From -PathType Container)) { return }
    $fromFull = [System.IO.Path]::GetFullPath($From).TrimEnd('\', '/')
    $toFull = [System.IO.Path]::GetFullPath($To).TrimEnd('\', '/')
    $fromReal = Resolve-RealPath $fromFull
    $toReal = Resolve-RealPath $toFull
    if ($fromReal -ieq $toReal) {
        $Outcome.SameTarget = $true
        return
    }
    if ($toReal.StartsWith($fromReal + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
        $fromReal.StartsWith($toReal + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
        $Outcome.Refused = $true
        return "shader cache: cannot migrate between nested folders ($fromFull <-> $toFull)"
    }
    $copiedMark = Join-Path $fromFull '.larp-copied'
    if ((Test-Path -LiteralPath $copiedMark -PathType Leaf) -and (([System.IO.File]::ReadAllText($copiedMark)).Trim() -ieq $toReal)) { return }
    $scopes = @(Get-CachePackScopes $fromFull)
    if (-not $scopes.Count -and -not @(Get-MissingCacheItems $fromFull $toFull | Where-Object { $_.From -ine $copiedMark }).Count) { return }
    if ($null -eq $SameDrive) {
        $SameDrive = ((Get-CachePathRoot $fromReal) -ieq (Get-CachePathRoot $toReal))
    }
    $lock = $null
    $packLocks = @()
    $stagings = @{}
    $published = New-Object System.Collections.Generic.List[object]
    $copied = $false
    try {
        [void][System.IO.Directory]::CreateDirectory($toFull)
        try {
            $lock = New-Object System.IO.FileStream((Join-Path $toFull '.larp-migrate.lock'), [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None, 1, [System.IO.FileOptions]::DeleteOnClose)
        } catch {
            $Outcome.Refused = $true
            return "shader cache: another launcher is moving a cache into $toFull, so $fromFull was left untouched"
        }
        foreach ($side in @('source', 'destination')) {
            $busy = @()
            foreach ($s in $scopes) {
                $dir = if ($side -eq 'source') { $s.Dir } else { $toFull + $s.Dir.Substring($fromFull.Length) }
                try {
                    [void][System.IO.Directory]::CreateDirectory($dir)
                    $packLocks += New-Object System.IO.FileStream((Join-Path $dir "$($s.Stem).lock"), [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
                } catch {
                    $busy += $dir
                }
            }
            if ($busy.Count) {
                $Outcome.Refused = $true
                return "shader cache: a running game holds the pack in $(@($busy | Select-Object -Unique) -join ', '), so $fromFull was left untouched"
            }
        }
        $missing = @(Get-MissingCacheItems $fromFull $toFull | Where-Object { $_.From -ine $copiedMark })
        $held = @($scopes | ForEach-Object { Join-Path $_.Dir $_.Stem })
        $unheld = @(Get-CachePackScopes $fromFull | Where-Object { (Join-Path $_.Dir $_.Stem) -notin $held })
        if ($unheld.Count) {
            $Outcome.Refused = $true
            return "shader cache: a game started a pack in $(@($unheld | ForEach-Object { $_.Dir } | Select-Object -Unique) -join ', ') during migration, so $fromFull was left untouched"
        }
        try {
            foreach ($m in @($missing | Where-Object { -not $_.Pack })) {
                [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $m.To))
                $moved = Publish-CacheItem $m ([bool]$SameDrive) $stagings
                $published.Add([PSCustomObject]@{ From = $m.From; To = $m.To; Moved = $moved })
                if (-not $moved) { $copied = $true }
            }
            foreach ($scope in @($missing | Where-Object { $_.Pack } | Group-Object { Join-Path (Split-Path -Parent $_.To) $_.Stem })) {
                $parent = Split-Path -Parent $scope.Name
                if (Test-CacheDirHasPack $parent) { continue }
                $items = @(0..3 | ForEach-Object { $rank = $_; $scope.Group | Where-Object { $_.Rank -eq $rank } })
                $staged = @(foreach ($m in $items) { if ($SameDrive) { "" } else { Copy-CacheItemToStaging $m.From $parent $stagings } })
                $before = $published.Count
                for ($k = 0; $k -lt $items.Count; $k++) {
                    $m = $items[$k]
                    if (-not $m.Rank -and (Test-CacheDirHasPack $parent)) {
                        if ($published.Count -gt $before) { throw "a pack appeared in $parent while its legacy shards were published" }
                        break
                    }
                    if ($m.Replace -and (Test-Path -LiteralPath $m.To -PathType Container) -and -not (Test-CompleteCacheGenerationDir $m.To)) {
                        $removing = Join-Path $parent ('.removing-{0}-{1}' -f $PID, [guid]::NewGuid().ToString('N'))
                        Move-CacheItem $m.To $removing
                        Remove-Item -LiteralPath $removing -Recurse -Force -ErrorAction SilentlyContinue
                    }
                    $moved = Publish-CacheItem $m ([bool]$SameDrive) $stagings $staged[$k]
                    $published.Add([PSCustomObject]@{ From = $m.From; To = $m.To; Moved = $moved })
                    if (-not $moved) { $copied = $true }
                }
            }
        } catch {
            for ($ri = $published.Count - 1; $ri -ge 0; $ri--) {
                $pItem = $published[$ri]
                try {
                    if (-not $pItem.Moved) { Remove-Item -LiteralPath $pItem.To -Recurse -Force -ErrorAction Stop }
                    elseif (Test-Path -LiteralPath $pItem.To -PathType Container) { [System.IO.Directory]::Move($pItem.To, $pItem.From) }
                    else { [System.IO.File]::Move($pItem.To, $pItem.From) }
                } catch {}
            }
            throw
        }
        if ($published.Count -eq 0) { return }
        if (-not $copied) {
            $Outcome.Moved = $true
            return "shader cache: moved $(Split-Path -Leaf $fromFull) into $toFull"
        }
        try {
            $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($copiedMark, $toReal, $utf8NoBom)
        } catch {}
        $Outcome.Copied = $true
        return "shader cache: copied $(Split-Path -Leaf $fromFull) into $toFull (cross-drive; source folder kept until deleted)"
    } catch {
        $Outcome.Failed = $true
        return "shader cache: not moved from $fromFull ($($_.Exception.Message)); shaders will rebuild in $toFull"
    } finally {
        foreach ($staging in $stagings.Values) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
        foreach ($packLock in $packLocks) { try { $packLock.Dispose() } catch {} }
        if ($lock) { try { $lock.Dispose() } catch {} }
    }
}

function Get-InstalledNormalBuildKey {
    $toolExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if (-not $toolExe) { return "" }
    try {
        $fi = Get-Item -LiteralPath $toolExe
        $bState = if ($script:buildState) { $script:buildState } else { Get-InstalledBuildState }
        $tag = if ($bState -and $bState.NormalMeta -and $bState.NormalMeta.tag) { [string]$bState.NormalMeta.tag } else { "local" }
        $commit = if ($bState -and $bState.NormalMeta -and $bState.NormalMeta.commit) { [string]$bState.NormalMeta.commit } else { "" }
        return "$tag|$commit|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
    } catch {
        return ""
    }
}

function Test-PipelineRebuildNeeded([string]$SelectedGameDir, [string]$BuildLabel = "") {
    $toolExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if (-not $toolExe) {
        return [PSCustomObject]@{ HasCatalog = $false; Exact = $false; NeedsRebuild = $false; Listed = 0; Selected = 0; Cached = 0; ToCompile = 0; Unresolved = 0; Reason = "no_exe" }
    }
    $cacheDir = Get-ActiveCacheDir
    $cat1 = Join-Path $cacheDir "pipelines\created-pipelines.bin"
    $cat2 = Join-Path $cacheDir "created-pipelines.bin"
    if (-not (Test-Path -LiteralPath $cat1 -PathType Leaf) -and -not (Test-Path -LiteralPath $cat2 -PathType Leaf)) {
        return [PSCustomObject]@{ HasCatalog = $false; Exact = $false; NeedsRebuild = $false; Listed = 0; Selected = 0; Cached = 0; ToCompile = 0; Unresolved = 0; Reason = "no_catalog" }
    }

    # Try exact read-only ground-truth check (`larp precompile --used-only --check`)
    $cleanGame = Normalize-FolderPath $SelectedGameDir
    $dataDir = Join-Path $rootDir "data"
    $srDir = Join-Path $binDir "shader-replace"
    $dxcPath = Join-Path $binDir "dxcompiler.dll"
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $toolExe
    $psi.Arguments = "precompile --used-only --check"
    $psi.WorkingDirectory = $binDir
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables["PATH"] = "$binDir;$($env:PATH)"
    if ($cleanGame) { $psi.EnvironmentVariables["LARP_GAME_DIR"] = $cleanGame }
    $psi.EnvironmentVariables["LARP_DATA_DIR"] = $dataDir
    $psi.EnvironmentVariables["LARP_CACHE_DIR"] = $cacheDir
    $psi.EnvironmentVariables["LARP_SHADER_REPLACE"] = $srDir
    if (Test-Path -LiteralPath $dxcPath -PathType Leaf) {
        $psi.EnvironmentVariables["LARP_DXC_DLL"] = $dxcPath
    } elseif ($psi.EnvironmentVariables.ContainsKey("LARP_DXC_DLL")) {
        $psi.EnvironmentVariables.Remove("LARP_DXC_DLL")
    }
    $chkSwitches = Read-EngineSwitches -TargetBinDir $binDir
    $chkExplicitEnv = Get-ExplicitProcessEnvNames -ExcludeNames @(
        "LARP_GAME_DIR", "LARP_DATA_DIR", "LARP_CACHE_DIR",
        "LARP_SHADER_REPLACE", "LARP_LOG", "LARP_DXC_DLL"
    )
    [void](Apply-EngineSwitchesToStartInfo -StartInfo $psi -ParsedSwitches $chkSwitches -ExplicitEnv $chkExplicitEnv)
    $psi.EnvironmentVariables["LARP_LOG"] = "error"

    $lines = New-Object System.Collections.Generic.List[string]
    $rc = -1
    $proc = $null
    $pump = $null
    try {
        $proc = New-Object System.Diagnostics.Process
        $proc.StartInfo = $psi
        $started = $false
        if ("BcProcessLinePump" -as [type]) {
            $pump = New-Object BcProcessLinePump
            $started = $pump.Start($proc)
        } else {
            $started = $proc.Start()
        }
        if ($started) {
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            while (-not $proc.HasExited -and $sw.ElapsedMilliseconds -lt 20000) {
                if ($pump) {
                    foreach ($dl in $pump.DrainAll()) { $lines.Add($dl) }
                }
                [System.Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 40
            }
            if (-not $proc.HasExited) {
                try { $proc.Kill() } catch {}
                return [PSCustomObject]@{ HasCatalog = $true; Exact = $false; NeedsRebuild = $false; Listed = 0; Selected = 0; Cached = 0; ToCompile = 0; Unresolved = 0; Reason = "timeout" }
            }
            $proc.WaitForExit()
            if ($pump) {
                $dw = [System.Diagnostics.Stopwatch]::StartNew()
                while ((-not $pump.OutDone -or -not $pump.ErrDone) -and $dw.ElapsedMilliseconds -lt 1000) {
                    Start-Sleep -Milliseconds 10
                }
                foreach ($dl in $pump.DrainAll()) { $lines.Add($dl) }
            } else {
                $so = $proc.StandardOutput.ReadToEnd()
                foreach ($ln in ($so -split "`r?`n")) { $lines.Add($ln) }
            }
            $rc = $proc.ExitCode
        }
    } catch {
        $rc = -1
    } finally {
        if ($pump) { try { $pump.Dispose() } catch {} }
        if ($proc) { try { $proc.Dispose() } catch {} }
    }

    if ($rc -eq 0) {
        foreach ($ln in $lines) {
            if ($ln -match 'PRECOMPILE_CHECK\s+listed=(\d+)\s+selected=(\d+)\s+cached=(\d+)\s+to_compile=(\d+)\s+unresolved=(\d+)\s+needs_rebuild=(true|false)') {
                $listed = [int]$Matches[1]
                $selected = [int]$Matches[2]
                $cached = [int]$Matches[3]
                $toCompile = [int]$Matches[4]
                $unresolved = [int]$Matches[5]
                $needs = ($Matches[6] -eq "true" -and $toCompile -gt 0 -and $listed -gt 0)
                return [PSCustomObject]@{
                    HasCatalog   = ($listed -gt 0)
                    Exact        = $true
                    NeedsRebuild = $needs
                    Listed       = $listed
                    Selected     = $selected
                    Cached       = $cached
                    ToCompile    = $toCompile
                    Unresolved   = $unresolved
                    Reason       = if ($listed -eq 0) { "empty_catalog" } elseif ($needs) { "exact_rebuild" } else { "exact_warm" }
                }
            }
        }
    }

    # Fallback for older larp.exe builds that do not yet expose `--check`
    $bState = if ($script:buildState) { $script:buildState } else { Get-InstalledBuildState }
    $commit = if ($bState -and $bState.NormalMeta -and $bState.NormalMeta.commit) { [string]$bState.NormalMeta.commit } else { "" }
    if ($commit) {
        $stampDir = Join-Path $cacheDir "shaders"
        $shortC = if ($commit.Length -ge 7) { $commit.Substring(0, 7) } else { $commit }
        $hitStamp = @(Get-ChildItem -LiteralPath $stampDir -Filter "precompiled-$shortC*.stamp" -File -ErrorAction SilentlyContinue)
        if ($hitStamp.Count -gt 0) {
            return [PSCustomObject]@{ HasCatalog = $true; Exact = $false; NeedsRebuild = $false; Listed = 0; Selected = 0; Cached = 0; ToCompile = 0; Unresolved = 0; Reason = "stamp_warm" }
        }
    }
    $combined = ($lines -join " ")
    $unsupported = ($rc -eq 2 -or $combined -match '(?i)unexpected argument.*--check')
    return [PSCustomObject]@{
        HasCatalog   = $true
        Exact        = $false
        NeedsRebuild = $unsupported
        Listed       = 0
        Selected     = 0
        Cached       = 0
        ToCompile    = 0
        Unresolved   = 0
        Reason       = if ($unsupported) { "legacy_new_build" } else { "check_error" }
    }
}

function Show-NewBuildPrecompileDialog([string]$BuildLabel, $CheckResult, [string]$CaptureTo = "") {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "New Build - Precompile Shaders?"
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(556, 268)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg
    $dlg.ForeColor = $colText
    Enable-DarkTitleBar $dlg
    Set-DoubleBuffered $dlg

    $hdr = New-Object System.Windows.Forms.Label
    $hdr.UseMnemonic = $false
    $hdr.Text = "New ButterCreme Build Detected - Precompile Shaders?"
    $hdr.Font = $fontCardTit
    $hdr.ForeColor = $colAccent
    $hdr.Location = New-Object System.Drawing.Point(20, 16)
    $hdr.Size = New-Object System.Drawing.Size(516, 22)
    $dlg.Controls.Add($hdr)

    $bodyTxt = if ($CheckResult -and $CheckResult.Exact) {
        "Build '$BuildLabel' is ready for its first launch.`r`n`r`nSmart cache check: {0:N0} of {1:N0} active pipelines need rebuilding ({2:N0} already cached).`r`n`r`nPrecompiling offline now shows live progress and prevents heavy stutter in-game. You can also skip and boot right away." -f $CheckResult.ToCompile, $CheckResult.Selected, $CheckResult.Cached
    } else {
        "Build '$BuildLabel' is ready for its first launch.`r`n`r`nWould you like to precompile shaders offline now instead of compiling in-game? Already-cached pipelines are skipped automatically, and you can skip this step anytime."
    }
    $lblBody = New-Object System.Windows.Forms.Label
    $lblBody.UseMnemonic = $false
    $lblBody.UseCompatibleTextRendering = $false
    $lblBody.Text = $bodyTxt
    $lblBody.Font = $fontBody
    $lblBody.ForeColor = $colText
    $lblBody.Location = New-Object System.Drawing.Point(20, 48)
    $lblBody.Size = New-Object System.Drawing.Size(516, 108)
    $dlg.Controls.Add($lblBody)

    $chkLaunchAfter = New-Object System.Windows.Forms.CheckBox
    $chkLaunchAfter.UseMnemonic = $false
    $chkLaunchAfter.Text = "Launch game automatically when precompilation finishes"
    $chkLaunchAfter.Font = $fontSmall
    $chkLaunchAfter.ForeColor = $colText
    $chkLaunchAfter.Location = New-Object System.Drawing.Point(20, 164)
    $chkLaunchAfter.AutoSize = $true
    $chkLaunchAfter.Checked = $true
    $dlg.Controls.Add($chkLaunchAfter)

    $chkDontAsk = New-Object System.Windows.Forms.CheckBox
    $chkDontAsk.UseMnemonic = $false
    $chkDontAsk.Text = "Don't ask again on future builds (always boot directly)"
    $chkDontAsk.Font = $fontSmall
    $chkDontAsk.ForeColor = $colMuted
    $chkDontAsk.Location = New-Object System.Drawing.Point(20, 187)
    $chkDontAsk.AutoSize = $true
    $chkDontAsk.Checked = $false
    $dlg.Controls.Add($chkDontAsk)

    $script:pcPromptChoice = "cancel"

    $btnPcNow = New-Object System.Windows.Forms.Button
    $btnPcNow.UseMnemonic = $false
    $btnPcNow.Text = "Precompile Now (Recommended)"
    $btnPcNow.Font = $fontBtn
    $btnPcNow.Location = New-Object System.Drawing.Point(20, 218)
    $btnPcNow.Size = New-Object System.Drawing.Size(230, 34)
    $btnPcNow.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnPcNow.FlatAppearance.BorderSize = 0
    $btnPcNow.BackColor = $colLaunch
    $btnPcNow.ForeColor = $colAccentFg
    $btnPcNow.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnPcNow.Add_Click({ $script:pcPromptChoice = "precompile"; $dlg.Close() })
    $dlg.Controls.Add($btnPcNow)

    $btnSkip = New-Object System.Windows.Forms.Button
    $btnSkip.UseMnemonic = $false
    $btnSkip.Text = "Skip & Boot Game"
    $btnSkip.Font = $fontBtn
    $btnSkip.Location = New-Object System.Drawing.Point(260, 218)
    $btnSkip.Size = New-Object System.Drawing.Size(162, 34)
    $btnSkip.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSkip.FlatAppearance.BorderColor = $colAccent
    $btnSkip.BackColor = $colBtnBlue
    $btnSkip.ForeColor = $colText
    $btnSkip.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnSkip.Add_Click({ $script:pcPromptChoice = "skip"; $dlg.Close() })
    $dlg.Controls.Add($btnSkip)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "Cancel"
    $btnCancel.Font = $fontBtn
    $btnCancel.Location = New-Object System.Drawing.Point(432, 218)
    $btnCancel.Size = New-Object System.Drawing.Size(104, 34)
    $btnCancel.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCancel.FlatAppearance.BorderColor = $colBorder
    $btnCancel.BackColor = $colBtnSec
    $btnCancel.ForeColor = $colText
    $btnCancel.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCancel.Add_Click({ $script:pcPromptChoice = "cancel"; $dlg.Close() })
    $dlg.Controls.Add($btnCancel)
    $dlg.AcceptButton = $btnPcNow
    $dlg.CancelButton = $btnCancel

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $dlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $dlg.Close()
        })
    }
    [void]$dlg.ShowDialog($form)
    $res = [PSCustomObject]@{
        Action       = $script:pcPromptChoice
        LaunchAfter  = [bool]$chkLaunchAfter.Checked
        DontAskAgain = [bool]$chkDontAsk.Checked
    }
    $dlg.Dispose()
    return $res
}

function Stop-PrecompileProcessTree($Proc) {
    if (-not $Proc) { return }
    try {
        if (-not $Proc.HasExited) {
            $tk = Start-Process -FilePath "taskkill.exe" -ArgumentList "/PID $($Proc.Id) /T /F" -WindowStyle Hidden -PassThru -ErrorAction SilentlyContinue
            if ($tk) { $tk.WaitForExit(3000) | Out-Null }
        }
    } catch {}
    try { if (-not $Proc.HasExited) { $Proc.Kill() } } catch {}
}

function Invoke-PrecompileShaders([string]$SelectedGameDir, [switch]$AllPipelines, $OwnerForm = $null, [scriptblock]$AfterComplete = $null) {
    $toolExe = if (Test-Path -LiteralPath $larpExe -PathType Leaf) { $larpExe } elseif (Test-Path -LiteralPath $larpDiagExe -PathType Leaf) { $larpDiagExe } else { $null }
    if (-not $toolExe) { return $false }
    $cleanGame = Normalize-FolderPath $SelectedGameDir
    $preArgsList = if ($AllPipelines) { "'precompile', '--progress'" } else { "'precompile', '--used-only', '--progress'" }
    $modeLabel = if ($AllPipelines) { "All recorded pipelines (--progress)" } else { "Used graphics + all compute (--used-only --progress)" }
    $dataDir = Join-Path $rootDir "data"
    $cacheDir = Get-ActiveCacheDir
    $srDir = Join-Path $binDir "shader-replace"
    $dxcPath = Join-Path $binDir "dxcompiler.dll"
    $preSwitches = Read-EngineSwitches -TargetBinDir $binDir
    $preExplicitEnv = Get-ExplicitProcessEnvNames -ExcludeNames @(
        "LARP_GAME_DIR", "LARP_DATA_DIR", "LARP_CACHE_DIR",
        "LARP_SHADER_REPLACE", "LARP_PRECOMPILE_PROGRESS", "LARP_DXC_DLL"
    )

    # When launched from the GUI with buildview.ps1 available, stream stdout/stderr asynchronously
    # into the embedded ButterCreme precompile overlay (larp precompile --progress writes to stdout).
    if ($OwnerForm -and (Get-Command Show-BuildView -ErrorAction SilentlyContinue)) {
        New-Item -ItemType Directory -Path $dataDir, $cacheDir -Force | Out-Null
        $progFile = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-precompile-" + [guid]::NewGuid().ToString("N").Substring(0, 8) + ".progress")
        $outLog = Join-Path $rootDir "logs\precompile-last.log"
        New-Item -ItemType Directory -Path (Split-Path -Parent $outLog) -Force | Out-Null

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $toolExe
        $psi.Arguments = if ($AllPipelines) { "precompile --progress" } else { "precompile --used-only --progress" }
        $psi.WorkingDirectory = $binDir
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.EnvironmentVariables["PATH"] = "$binDir;$($env:PATH)"
        $psi.EnvironmentVariables["LARP_GAME_DIR"] = $cleanGame
        $psi.EnvironmentVariables["LARP_DATA_DIR"] = $dataDir
        $psi.EnvironmentVariables["LARP_CACHE_DIR"] = $cacheDir
        $psi.EnvironmentVariables["LARP_SHADER_REPLACE"] = $srDir
        $psi.EnvironmentVariables["LARP_PRECOMPILE_PROGRESS"] = $progFile
        if (Test-Path -LiteralPath $dxcPath -PathType Leaf) {
            $psi.EnvironmentVariables["LARP_DXC_DLL"] = $dxcPath
        } elseif ($psi.EnvironmentVariables.ContainsKey("LARP_DXC_DLL")) {
            $psi.EnvironmentVariables.Remove("LARP_DXC_DLL")
        }
        [void](Apply-EngineSwitchesToStartInfo -StartInfo $psi -ParsedSwitches $preSwitches -ExplicitEnv $preExplicitEnv)

        try {
            $proc = New-Object System.Diagnostics.Process
            $proc.StartInfo = $psi
            $pump = $null
            if ("BcProcessLinePump" -as [type]) {
                $pump = New-Object BcProcessLinePump
                [void]$pump.Start($proc)
            } else {
                [void]$proc.Start()
            }
            $script:precompileProc = $proc
            $script:precompileProgFile = $progFile
            $script:precompileAfterComplete = $AfterComplete
            Show-BuildView -Parent $OwnerForm -ProgressFile $progFile -LogFile $outLog -LinePump $pump -RootDir $rootDir `
                -IsAlive {
                    return ($null -ne $script:precompileProc -and -not $script:precompileProc.HasExited)
                } `
                -OnComplete {
                    $rc = 0
                    try { if ($script:precompileProc -and $script:precompileProc.HasExited) { $rc = $script:precompileProc.ExitCode } } catch {}
                    $bvRes = $script:bvLastResult
                    Close-BuildView
                    if ($script:precompileProgFile -and (Test-Path -LiteralPath $script:precompileProgFile -PathType Leaf)) {
                        Remove-Item -LiteralPath $script:precompileProgFile -Force -ErrorAction SilentlyContinue
                    }
                    $script:precompileProc = $null
                    $afterCb = $script:precompileAfterComplete
                    $script:precompileAfterComplete = $null
                    if ($rc -ne 0) {
                        $errDet = if ($bvRes -and $bvRes.LastError) { "`r`n`r`nDetails: $($bvRes.LastError)" } else { "" }
                        $msg = "Precompilation exited with code $rc.$errDet`r`n`r`nLog: logs\precompile-last.log"
                        [System.Windows.Forms.MessageBox]::Show($OwnerForm, $msg, "Shader Precompilation", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        return
                    }
                    $bk = Get-InstalledNormalBuildKey
                    if ($bk -and $script:prefs) {
                        $script:prefs.precompileHandledBuild = $bk
                        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                    }
                    if ($afterCb) {
                        & $afterCb
                    } else {
                        $sumLine = if ($bvRes -and $bvRes.Summary) { "`r`n$($bvRes.Summary)" } else { "" }
                        [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Offline shader & pipeline precompilation completed!$sumLine`r`n`r`nCache folder: $cacheDir", "Precompilation Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                } `
                -OnCancel {
                    $script:precompileAfterComplete = $null
                    Stop-PrecompileProcessTree $script:precompileProc
                    if ($script:precompileProgFile -and (Test-Path -LiteralPath $script:precompileProgFile -PathType Leaf)) {
                        Remove-Item -LiteralPath $script:precompileProgFile -Force -ErrorAction SilentlyContinue
                    }
                    $script:precompileProc = $null
                } `
                -OnFail {
                    $rc = -1
                    try { if ($script:precompileProc -and $script:precompileProc.HasExited) { $rc = $script:precompileProc.ExitCode } } catch {}
                    $bvRes = $script:bvLastResult
                    Close-BuildView
                    if ($script:precompileProgFile -and (Test-Path -LiteralPath $script:precompileProgFile -PathType Leaf)) {
                        Remove-Item -LiteralPath $script:precompileProgFile -Force -ErrorAction SilentlyContinue
                    }
                    $script:precompileProc = $null
                    $afterCb = $script:precompileAfterComplete
                    $script:precompileAfterComplete = $null
                    if ($rc -eq 0) {
                        $bk = Get-InstalledNormalBuildKey
                        if ($bk -and $script:prefs) {
                            $script:prefs.precompileHandledBuild = $bk
                            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                        }
                        if ($afterCb) {
                            & $afterCb
                        } else {
                            $sumLine = if ($bvRes -and $bvRes.Summary) { "`r`n$($bvRes.Summary)" } else { "" }
                            [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Precompilation finished (exit 0).$sumLine`r`n`r`nCache folder: $cacheDir", "Shader Precompilation", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        }
                    } else {
                        $errDet = if ($bvRes -and $bvRes.LastError) { "`r`n`r`nDetails: $($bvRes.LastError)" } else { "" }
                        $msg = "Precompilation exited with code $rc.$errDet`r`n`r`nTip: Launch the game once first so ButterCreme records its pipeline catalog - then offline precompile works anytime.`r`nLog: logs\precompile-last.log"
                        [System.Windows.Forms.MessageBox]::Show($OwnerForm, $msg, "Shader Precompilation", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    }
                }
            return $true
        } catch {
            if (Test-Path -LiteralPath $progFile -PathType Leaf) { Remove-Item -LiteralPath $progFile -Force -ErrorAction SilentlyContinue }
        }
    }

    $preSwitchScript = Get-EngineSwitchScriptLines -ParsedSwitches $preSwitches -ExplicitEnv $preExplicitEnv
    $psCmd = @"
`$ErrorActionPreference = 'Continue'
New-Item -ItemType Directory -Path '$($dataDir.Replace("'", "''"))', '$($cacheDir.Replace("'", "''"))' -Force | Out-Null
`$env:PATH = '$($binDir.Replace("'", "''"));' + `$env:PATH
`$env:LARP_GAME_DIR = '$($cleanGame.Replace("'", "''"))'
`$env:LARP_DATA_DIR = '$($dataDir.Replace("'", "''"))'
`$env:LARP_CACHE_DIR = '$($cacheDir.Replace("'", "''"))'
`$env:LARP_SHADER_REPLACE = '$($srDir.Replace("'", "''"))'
if (Test-Path -LiteralPath '$($dxcPath.Replace("'", "''"))') { `$env:LARP_DXC_DLL = '$($dxcPath.Replace("'", "''"))' } else { [Environment]::SetEnvironmentVariable('LARP_DXC_DLL', `$null, 'Process') }
Write-Host '=== ButterCreme Offline Pipeline Precompiler ===' -ForegroundColor Yellow
Write-Host '  Mode  : $modeLabel' -ForegroundColor Gray
Write-Host '  Game  : $($cleanGame.Replace("'", "''"))' -ForegroundColor Gray
Write-Host '  Cache : $($cacheDir.Replace("'", "''"))' -ForegroundColor Gray
$preSwitchScript
Write-Host ''
`$preArgs = @($preArgsList)
& '$($toolExe.Replace("'", "''"))' @preArgs
`$rc = `$LASTEXITCODE
Write-Host ''
if (`$rc -eq 0) {
    Write-Host 'Precompilation completed (exit 0).' -ForegroundColor Green
} else {
    Write-Host "Precompilation exited with code `$rc." -ForegroundColor Yellow
    Write-Host 'Tip: If it says "no recorded pipeline catalog", launch the game once first so ButterCreme records its pipeline catalog - then offline precompile works anytime.' -ForegroundColor Gray
}
Read-Host 'Press Enter to close'
"@
    $enc = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($psCmd))
    Start-Process -FilePath "powershell.exe" -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-EncodedCommand", $enc) -WorkingDirectory $binDir | Out-Null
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

    # 4. GPU, Multi-GPU D3D12 Features (`37-legend a33bccb`) & Resizable BAR (`51-larp-battlemage ee57513` OPTIONS16 + cfgmgr32 fallback)
    $isUnsupportedGtx = ($GpuInfo.PSObject.Properties['IsUnsupportedGtx'] -and [bool]$GpuInfo.IsUnsupportedGtx)
    $gpuOk = (-not $isUnsupportedGtx -and $GpuInfo.Name -notmatch 'Microsoft Basic|Detecting' -and ($GpuInfo.VramGb -eq 0 -or $GpuInfo.VramGb -ge 6.0))
    $gpuState = if (-not $gpuOk) { "FAIL" } elseif ($GpuInfo.VramGb -gt 0 -and $GpuInfo.VramGb -lt 8.0) { "WARN" } else { "PASS" }

    $d3dAdapters = @()
    if ($GpuInfo.PSObject.Properties['D3D12Adapters'] -and $GpuInfo.D3D12Adapters) {
        $d3dAdapters = @($GpuInfo.D3D12Adapters)
    } elseif ($hasNative) {
        try { $d3dAdapters = @([BcNativeProbe]::ProbeD3D12Adapters()) } catch {}
    }

    $capableGpus = @($d3dAdapters | Where-Object { $_.FullyCapable })
    $primaryD3D = if ($capableGpus.Count -gt 0) {
        $capableGpus | Sort-Object DedicatedVramBytes -Descending | Select-Object -First 1
    } elseif ($d3dAdapters.Count -gt 0) {
        $d3dAdapters | Sort-Object DedicatedVramBytes -Descending | Select-Object -First 1
    } else { $null }
    $isMultiGpuOptimus = ($d3dAdapters.Count -ge 2) -and (@($d3dAdapters | Where-Object { $_.IsUma -or $_.VendorId -eq 0x8086 }).Count -gt 0) -and (@($d3dAdapters | Where-Object { -not $_.IsUma -and $_.DedicatedVramBytes -ge 2GB }).Count -gt 0)

    $rebarState = "UNKNOWN"
    $rebarSource = ""
    $barGb = 0.0
    $barMb = 0
    if ($primaryD3D -and $primaryD3D.DeviceOk) {
        $rebarState = if ($primaryD3D.GpuUploadHeapSupported) { "ON" } else { "OFF" }
        $rebarSource = "D3D12 OPTIONS16.GPUUploadHeapSupported"
    }
    if ($hasNative) {
        try {
            $vcs = @(Get-CimInstance -ClassName "Win32_VideoController" -ErrorAction SilentlyContinue |
                Where-Object { $_.PNPDeviceID -match '^PCI\\VEN_(10DE|1002|8086)' })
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
                if ($rebarState -eq "UNKNOWN") {
                    $rebarState = if ($bestBytes -gt (256MB)) { "ON" } else { "OFF" }
                    $rebarSource = "PCI BAR1"
                }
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
                        $rebarSource = "nvidia-smi BAR1"
                        break
                    }
                }
            } catch {}
        }
    }

    # 5. HAGS, Power Plan, Game Mode
    $hags = Get-HagsStatus -PrimaryAdapter $primaryD3D
    $hagsOn = [bool]$hags.Enabled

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

    # 7. Pagefile, TDR, Conflicting Processes, Foreign Shader-Replace, Foreign settings.ini, Huge Pages, OptiScaler
    $pagefile = Get-PagefileAudit $ramGb
    $tdr = Get-TdrStatus
    $conflicts = Get-ConflictProcesses
    $shaderAudit = Test-ShaderReplaceAudit
    $foreignIni = Test-ForeignSettingsIniAudit -GpuVramGb $GpuInfo.VramGb
    $largePages = Get-LargePagesPrivilegeStatus
    $optiScaler = Get-OptiScalerStatus -BinFolder $binDir -GameFolder $GamePath

    # Multi-GPU D3D12 Feature Check summary (`37-legend a33bccb` + `40-delusion larp-gpu-fixer`)
    $d3dFeatStatus = "INFO"
    $d3dFeatVal = "D3D12 adapter check unavailable"
    $d3dFeatNote = "Checks SM 6.6, Resource Binding Tier 3, Mesh Shaders, Barycentrics, DXR 1.1 & Enhanced Barriers per GPU."
    $amdVerTag = if ($GpuInfo.PSObject.Properties['IsAmd'] -and $GpuInfo.IsAmd -and $GpuInfo.PSObject.Properties['AmdDriverVersion'] -and $GpuInfo.AmdDriverVersion) { " | Adrenalin $($GpuInfo.AmdDriverVersion)" } else { "" }
    if ($isUnsupportedGtx) {
        $gtxDetail = if ($GpuInfo.PSObject.Properties['GtxInfo'] -and $GpuInfo.GtxInfo) { $GpuInfo.GtxInfo.Detail } else { "NVIDIA GeForce GTX cards are not supported (requires NVIDIA GeForce RTX 20+, AMD Radeon RX 6000+, or Intel Arc)." }
        $d3dFeatStatus = "FAIL"
        $d3dFeatVal = "Unsupported NVIDIA GeForce GTX (RTX 20+ required)"
        $d3dFeatNote = $gtxDetail
    } elseif ($d3dAdapters.Count -gt 0) {
        if ($capableGpus.Count -gt 0) {
            $d3dFeatStatus = if ($isMultiGpuOptimus -and -not (Get-HighPerfGpuStatus).AllSet) { "WARN" } else { "PASS" }
            $smMaj = ($primaryD3D.ShaderModel -shr 4) -band 0xF
            $smMin = $primaryD3D.ShaderModel -band 0xF
            $d3dFeatVal = "$($capableGpus.Count)/$($d3dAdapters.Count) GPU(s) ready (SM $smMaj.$smMin, Tier $($primaryD3D.ResourceBindingTier), DXR 1.1, Mesh, EB)$amdVerTag"
            if ($isMultiGpuOptimus) {
                $d3dFeatNote = "Multi-GPU / Optimus detected ($($d3dAdapters.Count) GPUs: " + (($d3dAdapters | ForEach-Object { "$($_.Name) [$(if ($_.FullyCapable) { 'OK' } else { 'Missing: ' + $_.MissingFeatures })]" }) -join "; ") + "). Use 'Fix Optimus dGPU' to pin dedicated GPU."
            } else {
                $d3dFeatNote = "All required D3D12 features verified on $($primaryD3D.Name): SM $smMaj.$smMin, Binding Tier $($primaryD3D.ResourceBindingTier), Mesh Shaders, Barycentrics, DXR 1.1, Enhanced Barriers.$amdVerTag"
            }
        } else {
            $d3dFeatStatus = "FAIL"
            $d3dFeatVal = "Missing required D3D12 features on $($d3dAdapters.Count) GPU(s)$amdVerTag"
            $d3dFeatNote = (($d3dAdapters | ForEach-Object { "$($_.Name): missing $($_.MissingFeatures)" }) -join " | ") + " - Update your graphics driver first (or select your dedicated GPU on dual-GPU PCs). Supported: NVIDIA RTX 20+, AMD RX 6000+, or Intel Arc (NVIDIA GTX cards are not supported)."
        }
    } elseif ($amdVerTag) {
        $d3dFeatVal = "D3D12 adapter check unavailable$amdVerTag"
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
            Note   = if ($cpuIsaOk) { "Meets ButterCreme x86-64-v3 binary requirement." } else { "Required! Binary is compiled for x86-64-v3 (AVX2/SSE4.2) and will crash on CPUs lacking it." }
        },
        [PSCustomObject]@{
            Name        = "DirectX 12 GPU & Multi-GPU Features"
            Status      = if ($d3dFeatStatus -eq "FAIL") { "FAIL" } elseif ($gpuState -eq "FAIL") { "FAIL" } elseif ($d3dFeatStatus -eq "WARN" -or $gpuState -eq "WARN") { "WARN" } else { "PASS" }
            Value       = if ($GpuInfo.VramGb -gt 0) { "$($GpuInfo.Name) ($($GpuInfo.VramGb) GB) - $d3dFeatVal" } else { "$($GpuInfo.Name) - $d3dFeatVal" }
            Note        = $d3dFeatNote
            ActionId    = if ($isMultiGpuOptimus) { "optimus_fix" } else { "" }
            ActionLabel = "Fix Optimus dGPU"
            ActionStyle = "enable"
        },
        [PSCustomObject]@{
            Name   = "System Memory (RAM)"
            Status = $ramState
            Value  = if ($ramGb -gt 0) { "$ramGb GB RAM" } else { "Unknown" }
            Note   = if ($ramState -eq "PASS") { "32 GB+ class memory - ample headroom for shader precompile & world streaming." } elseif ($ramState -eq "WARN") { "16 GB meets minimum; close browsers/apps before launching (32 GB recommended)." } else { "Under 16 GB RAM will likely run out of memory during shader compilation." }
        },
        [PSCustomObject]@{
            Name        = "Windows Pagefile (Virtual Memory)"
            Status      = $pagefile.Status
            Value       = $pagefile.Value
            Note        = $pagefile.Note
            ActionId    = "pagefile"
            ActionLabel = if ($pagefile.NeedsFix) { "Fix Pagefile (Admin)" } else { "Set Managed (Admin)" }
            ActionStyle = if ($pagefile.NeedsFix) { "enable" } else { "ok" }
        }
    )

    $rebarValue = switch ($rebarState) {
        "ON"      {
            $szPart = if ($barGb -ge 1) { " ($barGb GB BAR1)" } elseif ($barMb -gt 0) { " ($barMb MiB BAR1)" } else { "" }
            $srcPart = if ($rebarSource) { " [$rebarSource]" } else { "" }
            "Enabled$szPart$srcPart"
        }
        "OFF"     {
            $szPart = if ($barMb -gt 0) { " ($barMb MiB BAR1)" } else { "" }
            "Disabled$szPart"
        }
        default   { "Could not detect" }
    }
    $rebarNote = if ($rebarState -eq "ON") {
        if ($primaryD3D -and $primaryD3D.GpuUploadHeapSupported) {
            "Active! D3D12 OPTIONS16.GPUUploadHeapSupported = TRUE - unlocks direct ReBAR GPU_UPLOAD heaps (-87% GPU copy-queue stalls)."
        } elseif ($GpuInfo.IsNvidia) {
            "Enabled in BIOS! Enable 'nvapi_cvv' in F10 (or Win11 24H2+) for direct VRAM uploads."
        } else {
            "Enabled in BIOS! Upgrade to Win11 24H2+ to unlock native D3D12 GPU_UPLOAD heaps."
        }
    } elseif ($rebarState -eq "OFF") {
        "OPTIONS16.GPUUploadHeapSupported = FALSE. Enable 'Above 4G Decoding' + 'Resizable BAR / SAM' in BIOS to cut upload hitches."
    } else {
        "Not required, but recommended if your GPU/motherboard supports Resizable BAR / AMD SAM."
    }

    $storageText = "$($cacheStore.Drive) $($cacheStore.Kind)"
    if ($cacheStore.FreeGb -ge 0) { $storageText += " ($($cacheStore.FreeGb) GB free)" }
    if ($gameStore) { $storageText += " | Game $($gameStore.Drive) $($gameStore.Kind)" }

    $devMode = Get-WinDevModeStatus
    $highPerfGpu = Get-HighPerfGpuStatus
    $gameConfigStore = Get-GameConfigStoreStatus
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
            Name        = "Windows Developer Mode (BG Shaders)"
            Status      = $devMode.Status
            Value       = $devMode.Value
            Note        = $devMode.Note
            ActionId    = "devmode"
            ActionLabel = if ($devMode.Enabled) { "Disable Dev Mode" } else { "Enable Dev Mode" }
            ActionStyle = if ($devMode.Enabled) { "disable" } else { "enable" }
        },
        [PSCustomObject]@{
            Name        = "Hardware GPU Scheduling (HAGS)"
            Status      = $hags.Status
            Value       = $hags.Value
            Note        = $hags.Note
            ActionId    = if ($hags.Supported -and -not $hags.PendingReboot) { "hags" } else { "" }
            ActionLabel = if ($hags.ConfiguredEnabled) { "Disable HAGS" } else { "Enable HAGS" }
            ActionStyle = if ($hags.ConfiguredEnabled) { "disable" } else { "enable" }
        },
        [PSCustomObject]@{
            Name        = "2 MiB Huge Pages (SeLockMemoryPrivilege)"
            Status      = $largePages.Status
            Value       = $largePages.Value
            Note        = $largePages.Note
            ActionId    = if (-not $largePages.Granted) { "hugepages" } else { "" }
            ActionLabel = "Enable Huge Pages"
            ActionStyle = "enable"
        },
        [PSCustomObject]@{
            Name        = "settings.ini Integrity & Foreign Keys"
            Status      = if (-not $foreignIni.IsClean) { "TIP" } elseif ($foreignIni.Exists) { "OK" } else { "INFO" }
            Value       = if ($foreignIni.Exists) { $foreignIni.Summary } else { "Not created yet (using defaults)" }
            Note        = if (-not $foreignIni.IsClean) { "Foreign fork keys or risky <=8 GB VRAM overrides found in settings.ini! Click 'Clean + Backup' to save a SHA-256 verified backup and strip risky keys." } else { "settings.ini contains only valid ButterCreme keys." }
            ActionId    = if (-not $foreignIni.IsClean -and -not $foreignIni.IsCorrupt) { "clean_foreign_ini" } else { "" }
            ActionLabel = "Clean + Backup"
            ActionStyle = "warn"
        },
        [PSCustomObject]@{
            Name        = "OptiScaler Proxy Detection"
            Status      = if ($optiScaler.HasConflict) { "TIP" } elseif ($optiScaler.State -eq "Active") { "OK" } else { "INFO" }
            Value       = if ($optiScaler.State -eq "Active") { "Active ($($optiScaler.ProxyName), $($optiScaler.Variant)$(if ($optiScaler.OptiFgOn) { ', OptiFG ON' }))" } elseif ($optiScaler.State -eq "Parked") { "Parked ($($optiScaler.ParkedFile))" } elseif ($optiScaler.ForeignRootD3D12) { "Conflict: foreign bin\D3D12Core.dll" } else { "Not installed" }
            Note        = if ($optiScaler.ForeignRootD3D12) { "Foreign D3D12Core.dll sitting directly in bin\ can override bin\D3D12\D3D12Core.dll! Click 'Park Root D3D12' to move it safely." } elseif ($optiScaler.State -eq "Active") { "OptiScaler detected beside bin\larp.exe. Click 'Park OptiScaler' to disable it cleanly without deleting OptiScaler.ini." } elseif ($optiScaler.State -eq "Parked") { "OptiScaler is parked (.bc-off) so native upscalers run cleanly. Click 'Restore OptiScaler' to re-enable." } else { "No OptiScaler proxy DLL detected in bin\." }
            ActionId    = if ($optiScaler.ForeignRootD3D12) { "park_root_d3d12" } elseif ($optiScaler.State -eq "Active") { "optiscaler_park" } elseif ($optiScaler.State -eq "Parked") { "optiscaler_restore" } else { "" }
            ActionLabel = if ($optiScaler.ForeignRootD3D12) { "Park Root D3D12" } elseif ($optiScaler.State -eq "Active") { "Park OptiScaler" } elseif ($optiScaler.State -eq "Parked") { "Restore OptiScaler" } else { "" }
            ActionStyle = if ($optiScaler.ForeignRootD3D12) { "warn" } elseif ($optiScaler.State -eq "Active") { "disable" } else { "enable" }
        },
        [PSCustomObject]@{
            Name        = "High-Performance GPU Preference"
            Status      = $highPerfGpu.Status
            Value       = $highPerfGpu.Value
            Note        = $highPerfGpu.Note
            ActionId    = if ($highPerfGpu.HasTargets) { "highperf" } else { "" }
            ActionLabel = if (-not $highPerfGpu.AllSet) { "Fix High-Perf GPU" } else { "Re-apply GPU Pref" }
            ActionStyle = if (-not $highPerfGpu.AllSet) { "enable" } else { "ok" }
        },
        [PSCustomObject]@{
            Name        = "Windows Game Bar / X3D Registration"
            Status      = $gameConfigStore.Status
            Value       = $gameConfigStore.Value
            Note        = $gameConfigStore.Note
            ActionId    = if ($gameConfigStore.HasTargets -and $gameConfigStore.StoreExists -and -not $gameConfigStore.AllSet) { "gameconfigstore" } else { "" }
            ActionLabel = "Register Game Mode"
            ActionStyle = "enable"
        },
        [PSCustomObject]@{
            Name        = "NVIDIA Shader Heap (0x001ABC0F)"
            Status      = if (-not $GpuInfo.IsNvidia) { "INFO" } elseif ($GpuInfo.HeapOk) { "OK" } else { "TIP" }
            Value       = $GpuInfo.HeapLabel
            Note        = if (-not $GpuInfo.IsNvidia) { "AMD/Intel GPUs do not need the NVIDIA shader heap profile." } elseif ($GpuInfo.HeapOk) { "Configured cleanly - prevents 0x887A0005 Device Removed crashes." } else { "Strongly recommended! Raises NVIDIA shader heap and isolates DXCache to avoid 0x887A0005 crashes." }
            ActionId    = if ($GpuInfo.IsNvidia) { "nvheap" } else { "" }
            ActionLabel = if (-not $GpuInfo.HeapOk) { "Fix NVIDIA Heap" } else { "Re-apply Heap Fix" }
            ActionStyle = if (-not $GpuInfo.HeapOk) { "enable" } else { "ok" }
        },
        [PSCustomObject]@{
            Name        = "GPU Timeout (Windows TDR)"
            Status      = $tdr.Status
            Value       = $tdr.Value
            Note        = $tdr.Note
            ActionId    = "tdr"
            ActionLabel = if ($tdr.IsCustom) { "Reset TDR (2s)" } else { "Raise TDR (10s)" }
            ActionStyle = if ($tdr.IsCustom) { "disable" } else { "enable" }
        },
        [PSCustomObject]@{
            Name        = "Replacement Shaders Integrity"
            Status      = if (-not $shaderAudit.IsClean) { "TIP" } elseif ($shaderAudit.HasManifest) { "OK" } else { "INFO" }
            Value       = if (-not $shaderAudit.IsClean) { "$($shaderAudit.ForeignCount) foreign file(s) in bin\shader-replace\" } elseif ($shaderAudit.HasManifest) { "Clean (matches shipped manifest)" } else { "Local / unverified manifest" }
            Note        = if (-not $shaderAudit.IsClean) { "Foreign or third-party shader pack files detected! Remove them to avoid visual glitches and crashes." } else { "bin\shader-replace\ contains only official ButterCreme replacement shaders." }
            ActionId    = if (-not $shaderAudit.IsClean) { "foreign_shaders" } else { "" }
            ActionLabel = "Clean Foreign ($($shaderAudit.ForeignCount))"
            ActionStyle = "warn"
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
            Name   = "Overlays & Controller Remappers"
            Status = if ($conflicts.HasAny) { "TIP" } else { "OK" }
            Value  = if ($conflicts.HasAny) { (@($conflicts.Overlays + $conflicts.Remappers) -join ", ") } else { "None detected" }
            Note   = if ($conflicts.HasAny) { "Active overlay/remapper process(es) can cause DX12 hook crashes or duplicate controller inputs. Close them if you hit issues." } else { "No conflicting overlays (Afterburner/RTSS/OBS) or remappers (DS4Windows/reWASD) running." }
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
        ($(if (-not $hags.Supported) { "[N/A]" } elseif ($hags.PendingReboot) { "[REBOOT]" } elseif ($hagsOn) { "[ON]" } else { "[OFF]" }) + " HAGS"),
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
    if (-not $foreignIni.IsClean) { $perfBadgeParts += "[WARN] Foreign INI" }
    if ($largePages.Granted) { $perfBadgeParts += "[ON] 2MiB Pages" }
    if ($optiScaler.State -eq "Active") { $perfBadgeParts += "[ON] OptiScaler" }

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
        ForeignIni     = $foreignIni
        LargePages     = $largePages
        OptiScaler     = $optiScaler
        D3D12Adapters  = $d3dAdapters
        DevMode        = $devMode
        Hags            = $hags
        HighPerfGpu     = $highPerfGpu
        GameConfigStore = $gameConfigStore
        Battery         = $batPower
    }
}

function Convert-RegVramToBytes($RawVal) {
    if ($null -eq $RawVal) { return 0.0 }
    try {
        if ($RawVal -is [byte[]]) {
            if ($RawVal.Length -ge 8) { return [double][System.BitConverter]::ToUInt64($RawVal, 0) }
            if ($RawVal.Length -ge 4) { return [double][System.BitConverter]::ToUInt32($RawVal, 0) }
            return 0.0
        }
        $n = [double]$RawVal
        if ($n -lt 0) {
            # Handle signed 32-bit overflow from legacy DWORD/WMI properties
            $n = [double]([uint32]([int64]$RawVal -band 0xFFFFFFFF))
        }
        return $n
    } catch {
        return 0.0
    }
}

function Get-GpuSummary {
    Ensure-NativeProbe
    $isNvidia = $false
    $gpuName = "Detecting GPU..."
    $vramGb = 0.0
    $vendorId = 0
    $deviceId = 0
    $pnpId = ""
    $isUma = $false
    $d3dAdapters = @()

    if ("BcNativeProbe" -as [type]) {
        try { $d3dAdapters = @([BcNativeProbe]::ProbeD3D12Adapters()) } catch {}
    }
    if ($d3dAdapters.Count -gt 0) {
        $bestD3D = $d3dAdapters | Sort-Object @{ Expression = { if ($_.FullyCapable) { 1 } else { 0 } }; Descending = $true }, @{ Expression = { $_.DedicatedVramBytes }; Descending = $true } | Select-Object -First 1
        if ($bestD3D) {
            $gpuName = $bestD3D.Name
            $vendorId = [int]$bestD3D.VendorId
            $deviceId = [int]$bestD3D.DeviceId
            $isUma = [bool]$bestD3D.IsUma
            if ($bestD3D.DedicatedVramBytes -gt 0) {
                $vramGb = [math]::Round(([double]$bestD3D.DedicatedVramBytes / 1GB), 1)
            }
            if ($vendorId -eq 0x10DE) { $isNvidia = $true }
        }
    }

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
                    if ($vendorId -eq 0) { $vendorId = 0x10DE }
                    $gpuName = $parts[0].Trim()
                    $vramGb = [math]::Round(([double]($parts[1].Trim())) / 1024.0, 1)
                }
            }
        } catch {}
    }

    if (-not $isNvidia -or $vramGb -le 0) {
        try {
            $regPath = "HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*"
            $adapters = @(Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue |
                Where-Object { $_.DriverDesc -and $_.DriverDesc -notmatch 'Microsoft Basic|Parsec|Virtual' })
            $best = $adapters | Sort-Object {
                $b = Convert-RegVramToBytes $_.'HardwareInformation.qwMemorySize'
                if ($b -le 0) { $b = Convert-RegVramToBytes $_.'HardwareInformation.MemorySize' }
                $b
            } -Descending | Select-Object -First 1
            if ($best) {
                if ($gpuName -eq "Detecting GPU...") { $gpuName = $best.DriverDesc.Trim() }
                if ($best.MatchingDeviceId) { $pnpId = [string]$best.MatchingDeviceId }
                $bytes = Convert-RegVramToBytes $best.'HardwareInformation.qwMemorySize'
                if ($bytes -le 0) { $bytes = Convert-RegVramToBytes $best.'HardwareInformation.MemorySize' }
                if ($vramGb -le 0 -and $bytes -gt 0) {
                    $vramGb = [math]::Round(($bytes / 1GB), 1)
                }
            }
        } catch {}
    }

    if ($vramGb -le 0 -or $vendorId -eq 0) {
        try {
            $wmiGpus = @(Get-CimInstance -ClassName Win32_VideoController -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -and $_.Name -notmatch 'Microsoft Basic|Parsec|Virtual' })
            $bestWmi = $wmiGpus | Sort-Object { Convert-RegVramToBytes $_.AdapterRAM } -Descending | Select-Object -First 1
            if ($bestWmi) {
                if ($gpuName -eq "Detecting GPU...") { $gpuName = $bestWmi.Name.Trim() }
                if (-not $pnpId -and $bestWmi.PNPDeviceID) { $pnpId = [string]$bestWmi.PNPDeviceID }
                $wBytes = Convert-RegVramToBytes $bestWmi.AdapterRAM
                if ($vramGb -le 0 -and $wBytes -gt 0) { $vramGb = [math]::Round(($wBytes / 1GB), 1) }
            }
        } catch {}
    }

    # Classify NVIDIA via PCI VEN_10DE/DEV_xxxx fallback + Workstation RTX A / Ada / PRO Blackwell + GTX rules
    $nvClass = Get-NvidiaGpuClassification -Name $gpuName -VendorId $vendorId -DeviceId $deviceId -PnpDeviceId $pnpId
    $gtxInfo = Test-UnsupportedNvidiaGtxGpu -Name $gpuName -VendorId $vendorId -DeviceId $deviceId -PnpDeviceId $pnpId
    if ($nvClass.IsNvidia) { $isNvidia = $true }
    if ($nvClass.DetectedByPciFallback -and $nvClass.DisplayTag) {
        $gpuName = "$gpuName [$($nvClass.DisplayTag)]"
    }

    $isAmd = (-not $isNvidia) -and (($nvClass.VendorId -eq 0x1002) -or ($gpuName -match '(?i)\b(AMD|Radeon)\b'))
    $isAmdRx9000 = $isAmd -and (Test-AmdRx9000Gpu -Name $gpuName -VendorId $nvClass.VendorId -DeviceId $nvClass.DeviceId -PnpDeviceId $pnpId)
    $amdDriverVer = if ($isAmd) { Get-AmdRadeonDriverVersion -TargetGpuName $gpuName } else { "" }

    if ($MockVramGb -gt 0) {
        $vramGb = [math]::Round($MockVramGb, 1)
        $gpuName = "$gpuName [Simulated $vramGb GB]"
    }

    $recHeapMb = if ($vramGb -gt 0 -and $vramGb -lt 11.5) { 1024 } else { 2048 }
    $heapOk = $true
    $heapLabel = if ($isAmd -and $amdDriverVer) { "AMD Adrenalin $amdDriverVer (no NVIDIA heap needed)" } else { "Not needed (AMD/Intel GPU)" }
    $dxCacheIsolated = $false
    if ($isNvidia -and $gtxInfo.IsUnsupportedGtx) {
        $heapOk = $false
        $heapLabel = "Unsupported NVIDIA GTX (RTX 20+ required)"
    } elseif ($isNvidia) {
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
        IsNvidia         = $isNvidia
        IsUnsupportedGtx = [bool]$gtxInfo.IsUnsupportedGtx
        GtxInfo          = $gtxInfo
        IsAmd            = $isAmd
        IsAmdRx9000      = $isAmdRx9000
        AmdDriverVersion = $amdDriverVer
        Name             = $gpuName
        VramGb           = $vramGb
        VendorId         = $nvClass.VendorId
        DeviceId         = $nvClass.DeviceId
        RtxSeries        = $nvClass.Series
        Arch             = $nvClass.Arch
        IsWorkstation    = $nvClass.IsWorkstation
        IsUma            = $isUma
        D3D12Adapters    = $d3dAdapters
        RecHeapMb        = $recHeapMb
        HeapOk           = $heapOk
        HeapLabel        = $heapLabel
        DxCacheIsolated  = $dxCacheIsolated
    }
}

# ==============================================================================
# Composite VRAM Budget Estimator (calibrated from Tour-Explosion runs + engine pools)
# Edit bin\vram-estimates.json (see docs\VRAM-ESTIMATES-METHODOLOGY.md) to recalibrate.
# ==============================================================================
$script:vramModelCache = $null

function Get-VramEstimateModel {
    if ($null -ne $script:vramModelCache) { return $script:vramModelCache }
    $fallbackJson = @'
{
  "schemaVersion": 1,
  "calibratedAgainstBuild": "ButterCreme 2.1.0 (commit 88d0ef7)",
  "calibratedDate": "2026-12-14",
  "osReserveMb": 700,
  "thresholds": { "safeRatio": 0.82, "warnRatio": 0.96, "popupGuardRatio": 0.98 },
  "consoleBaseMb": { "series-s": 6360, "series-x": 7445 },
  "defaultResolution": { "series-s": "1920x1080", "series-x": "3840x2160" },
  "defaultUpscalerScale": { "series-s": 0.6667, "series-x": 0.58 },
  "pixelModel": { "fixedFrameOverheadMb": 260, "outputMbPerMp": 72, "renderMbPerMp": 310 },
  "upscalerModeScales": { "native": 1.0, "ultra quality": 0.77, "quality": 0.6667, "balanced": 0.58, "performance": 0.5, "ultra performance": 0.333 },
  "upscalerOverheadMb": { "off": 0, "default": 90, "dlss": 90, "fsr": 90, "xess": 95, "dlss-rr": 280, "dittosr": 120 },
  "rayTracingDeltaMb": { "off": -450, "reduced": -200, "default": 0, "full": 250, "reflectionFullExtraMb": 320, "distantShadowsOffMb": -80, "minimizeMemoryMb": -250 },
  "textureDetailDeltaMb": { "default": 0, "full": 0, "1": -950, "1 level down": -950, "2": -1550, "2 levels down": -1550 },
  "keptMipsDeltaMb": { "auto": 0, "default": 0, "256": -150, "256mb": -150, "512": 100, "512mb": 100, "1024": 450, "1gb": 450, "2048": 1200, "2gb": 1200, "4096": 2600, "4gb": 2600, "-1": 1800, "no cap": 1800 },
  "graphicsTierDeltaMb": { "maxSettingsPresetMb": 2150, "inGameUltraTierMb": 1500 },
  "untestedQualityDeltaMb": { "low": -120, "medium": -50, "default": 0, "high": 0, "ultra": 160 },
  "frameGenDeltaMb": { "off": 0, "default": 0, "2x": 400, "3x": 550, "4x": 700, "mfgUnlockerExtraMb": 350 },
  "densityPerPctMb": { "drawScale": 8.0, "crowdDensity": 3.0, "trafficDensity": 4.0 },
  "streamBudgetModel": { "seriesSDefaultMb": 3000, "seriesXDefaultMb": 3800, "scaleFactor": 0.75, "minSaveMb": -2200, "maxAddMb": 1800 },
  "smallGpuAutoTrimMb": { "under95GbNormal": -600, "under95GbMaxSettings": -350, "under70GbNormal": -1000, "under70GbMaxSettings": -500 }
}
'@
    $model = $fallbackJson | ConvertFrom-Json
    if ($vramModelFile -and (Test-Path -LiteralPath $vramModelFile -PathType Leaf)) {
        try {
            $loaded = Get-Content -LiteralPath $vramModelFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($loaded -and $loaded.consoleBaseMb -and $loaded.pixelModel) {
                $model = $loaded
            }
        } catch {}
    }
    $script:vramModelCache = $model
    return $model
}

function Get-ModelLookupNumber($Obj, [string]$Key, [double]$DefaultVal = 0.0) {
    if ($null -eq $Obj -or [string]::IsNullOrWhiteSpace($Key)) { return $DefaultVal }
    $kLow = $Key.Trim().ToLowerInvariant()
    foreach ($p in $Obj.PSObject.Properties) {
        if ($p.Name.ToLowerInvariant() -eq $kLow) {
            try { return [double]$p.Value } catch { return $DefaultVal }
        }
    }
    return $DefaultVal
}

function Parse-ResolutionSpec([string]$ResText, [string]$FallbackRes = "1920x1080") {
    $use = if (-not [string]::IsNullOrWhiteSpace($ResText) -and $ResText.Trim().ToLowerInvariant() -ne "default") { $ResText.Trim() } else { $FallbackRes }
    if ($use -match '^(\d+)\s*[xX]\s*(\d+)$') {
        $w = [int]$Matches[1]; $h = [int]$Matches[2]
        return [PSCustomObject]@{ Width = $w; Height = $h; Mp = ([double]$w * [double]$h) / 1000000.0; Label = "${w}x${h}" }
    }
    return [PSCustomObject]@{ Width = 1920; Height = 1080; Mp = 2.0736; Label = "1920x1080" }
}

function Get-FriendlyPresetName([string]$PresetId) {
    switch ($PresetId) {
        "maxfps"      { return "Max FPS" }
        "balanced"    { return "Balanced (1440p)" }
        "seriess"     { return "Standard Series S" }
        "seriesx"     { return "Standard Series X" }
        "maxsettings" { return "PC Max Settings (1440p->4K)" }
        "ps5pro"      { return "PS5 Pro Look (50-Option)" }
        "uma"         { return "UMA Auto Mode (APU/iGPU)" }
        "ingame"      { return "User-Defined (In-Game Menu)" }
        default       { return $PresetId }
    }
}

function Get-LiveInGameSelectionMap {
    $map = @{}
    if ($script:inGameControls -and $script:inGameControls.Count -gt 0) {
        foreach ($ctl in $script:inGameControls) {
            $v = if ($ctl.Combo -and $null -ne $ctl.Combo.SelectedItem) { [string]$ctl.Combo.SelectedItem } else { [string]$ctl.Default }
            $map[$ctl.Key] = $v.Trim().ToLowerInvariant()
        }
        return $map
    }
    $sMap = Get-SettingsIniMap
    $mMap = Get-MenuStyleIniMap
    foreach ($k in $mMap.Values.Keys) { $map[$k] = ([string]$mMap.Values[$k]).Trim().ToLowerInvariant() }
    foreach ($k in $sMap.Picture.Keys) { $map[$k] = ([string]$sMap.Picture[$k]).Trim().ToLowerInvariant() }
    foreach ($k in $sMap.Untested.Keys) { $map[$k] = ([string]$sMap.Untested[$k]).Trim().ToLowerInvariant() }
    return $map
}

function Get-LivePresetOverridesObj {
    $p = $script:prefs
    $res = if ($cmbAdvRes -and $null -ne $cmbAdvRes.SelectedItem) { [string]$cmbAdvRes.SelectedItem } elseif ($p) { [string]$p.resolution } else { "default" }
    $mips = if ($cmbAdvMips -and $null -ne $cmbAdvMips.SelectedItem) { [string]$cmbAdvMips.SelectedItem } elseif ($p) { [string]$p.keptMipsMb } else { "auto" }
    $draw = if ($numAdvDraw) { [int]$numAdvDraw.Value } elseif ($p) { [int]$p.drawScale } else { 100 }
    $crowd = if ($numAdvCrowd) { [int]$numAdvCrowd.Value } elseif ($p) { [int]$p.crowdDensity } else { 100 }
    $traffic = if ($numAdvTraffic) { [int]$numAdvTraffic.Value } elseif ($p) { [int]$p.trafficDensity } else { 100 }
    $stream = if ($numAdvStream) { [int]$numAdvStream.Value } elseif ($p) { [int]$p.streamBudgetMb } else { 0 }
    $mfg = if ($chkAdvMfg) { [bool]$chkAdvMfg.Checked } elseif ($p) { [bool]$p.enableMfgUnlocker } else { $false }
    $c8 = if ($p -and $p.PSObject.Properties['compact8GbAmd']) { [bool]$p.compact8GbAmd } else { $false }
    $c6 = if ($p -and $p.PSObject.Properties['compact6Gb']) { [bool]$p.compact6Gb } else { $false }
    return [PSCustomObject]@{
        resolution        = $res
        keptMipsMb        = $mips
        drawScale         = $draw
        crowdDensity      = $crowd
        trafficDensity    = $traffic
        streamBudgetMb    = $stream
        enableMfgUnlocker = $mfg
        compact8GbAmd     = $c8
        compact6Gb        = $c6
    }
}

function Get-PresetVramEstimate {
    param(
        [Parameter(Mandatory = $true)][string]$PresetId,
        [double]$GpuVramGb = 0.0,
        [object]$OverridesObj = $null,
        [hashtable]$InGameMap = $null,
        [switch]$SkipRecLookup
    )
    $m = Get-VramEstimateModel
    $ov = if ($null -ne $OverridesObj) { $OverridesObj } else { Get-LivePresetOverridesObj }
    $ig = if ($null -ne $InGameMap) { $InGameMap } else { Get-LiveInGameSelectionMap }
    $parts = New-Object System.Collections.Generic.List[object]

    $console = "series-x"
    $resStr = "default"
    $upscaler = "default"
    $scale = 0.58
    $rtMode = "default"
    $reflFull = $false
    $distRtOff = $false
    $texDetail = "default"
    $keptMips = "auto"
    $isMaxPreset = $false
    $isInGameUltra = $false
    $fgMode = "off"
    $drawPct = 100
    $crowdPct = 100
    $trafficPct = 100
    $streamBudgetMb = 0
    $compact6 = $false
    $untestedDeltaMb = 0.0

    switch ($PresetId) {
        "maxfps" {
            $console = "series-s"
            $resStr = "1280x720"
            $upscaler = "dlss"
            $scale = 0.333
        }
        "balanced" {
            $console = "series-x"
            $resStr = "2560x1440"
            $upscaler = "dlss"
            $scale = 0.58
        }
        "seriess" {
            $console = "series-s"
            $resStr = [string]$m.defaultResolution.'series-s'
            $upscaler = "default"
            $scale = [double]$m.defaultUpscalerScale.'series-s'
        }
        "seriesx" {
            $console = "series-x"
            $resStr = [string]$m.defaultResolution.'series-x'
            $upscaler = "default"
            $scale = [double]$m.defaultUpscalerScale.'series-x'
        }
        "maxsettings" {
            $console = "series-x"
            $resStr = "3840x2160"
            $upscaler = "dlss"
            $scale = 0.6667
            $rtMode = "full"
            $texDetail = "full"
            $isMaxPreset = $true
        }
        "ps5pro" {
            $console = "series-x"
            $resStr = if ($GpuVramGb -gt 0 -and $GpuVramGb -lt 9.0) { "2560x1440" } else { "3840x2160" }
            $upscaler = "dlss"
            $scale = 0.6667
            $rtMode = "default"
            $texDetail = if ($GpuVramGb -gt 0 -and $GpuVramGb -lt 9.0) { "1" } else { "full" }
        }
        "uma" {
            $console = "series-s"
            $resStr = "1280x720"
            $upscaler = "fsr"
            $scale = 0.5
            $rtMode = "reduced"
            $texDetail = "1"
            $compact6 = $true
        }
        "ingame" {
            $console = if ($ig.ContainsKey("console") -and $ig["console"] -eq "series-s") { "series-s" } else { "series-x" }
            $defRes = if ($console -eq "series-s") { [string]$m.defaultResolution.'series-s' } else { [string]$m.defaultResolution.'series-x' }
            $resStr = if ($ig.ContainsKey("resolution") -and $ig["resolution"] -ne "default") { $ig["resolution"] } else { $defRes }
            $upscaler = if ($ig.ContainsKey("upscaler")) { $ig["upscaler"] } else { "default" }
            $defScale = if ($console -eq "series-s") { [double]$m.defaultUpscalerScale.'series-s' } else { [double]$m.defaultUpscalerScale.'series-x' }
            $uMode = if ($ig.ContainsKey("upscaler_mode")) { $ig["upscaler_mode"] } else { "default" }
            if ($upscaler -eq "off") {
                $scale = 1.0
            } elseif ($uMode -and $uMode -ne "default") {
                $scale = Get-ModelLookupNumber $m.upscalerModeScales $uMode $defScale
            } else {
                $scale = $defScale
            }
            if ($ig.ContainsKey("graphics") -and $ig["graphics"] -eq "ultra") { $isInGameUltra = $true }
            if ($ig.ContainsKey("ray_tracing")) { $rtMode = $ig["ray_tracing"] }
            if ($ig.ContainsKey("reflection_resolution") -and $ig["reflection_resolution"] -eq "full") { $reflFull = $true }
            if ($ig.ContainsKey("distant_rt_shadows") -and $ig["distant_rt_shadows"] -eq "off") { $distRtOff = $true }
            if ($ig.ContainsKey("texture_detail")) { $texDetail = $ig["texture_detail"] }
            if ($ig.ContainsKey("texture_cache")) { $keptMips = $ig["texture_cache"] }
            if ($ig.ContainsKey("frame_generation")) { $fgMode = $ig["frame_generation"] }
            if ($ig.ContainsKey("draw_scale") -and $ig["draw_scale"] -match '^(\d+)%?$') { $drawPct = [int]$Matches[1] }
            if ($ig.ContainsKey("crowd_density") -and $ig["crowd_density"] -match '^(\d+)%?$') { $crowdPct = [int]$Matches[1] }
            if ($ig.ContainsKey("traffic_density") -and $ig["traffic_density"] -match '^(\d+)%?$') { $trafficPct = [int]$Matches[1] }
            foreach ($uKey in @("directional_shadow_quality", "global_illumination_quality", "reflection_quality", "volumetrics_quality", "ambient_lighting_quality", "particle_lighting_quality", "volumetrics_raymarch_quality")) {
                if ($ig.ContainsKey($uKey)) {
                    $untestedDeltaMb += Get-ModelLookupNumber $m.untestedQualityDeltaMb $ig[$uKey] 0.0
                }
            }
        }
    }

    # Apply Tab 3 Preset Overrides for non-ingame presets (exact run-game.ps1 order)
    if ($PresetId -ne "ingame" -and $ov) {
        if (-not [string]::IsNullOrWhiteSpace($ov.resolution) -and $ov.resolution.ToLowerInvariant() -ne "default") {
            $resStr = $ov.resolution
        }
        if (-not [string]::IsNullOrWhiteSpace($ov.keptMipsMb)) { $keptMips = $ov.keptMipsMb }
        $drawPct = [int]$ov.drawScale
        $crowdPct = [int]$ov.crowdDensity
        $trafficPct = [int]$ov.trafficDensity
        $streamBudgetMb = [int]$ov.streamBudgetMb
        if ($ov.compact8GbAmd) {
            $resStr = "1920x1080"
            $scale = 0.5
            $rtMode = "reduced"
            $texDetail = "1"
            $isMaxPreset = $false
        }
        if ($ov.compact6Gb) { $compact6 = $true }
    }

    # 1. Console base memory pool (streamed geo/textures + BVH + shader/driver heaps)
    $baseMb = if ($console -eq "series-s") { [double]$m.consoleBaseMb.'series-s' } else { [double]$m.consoleBaseMb.'series-x' }
    $conFriendly = if ($console -eq "series-s") { "Series S" } else { "Series X" }
    $parts.Add([PSCustomObject]@{ Name = "Console Base ($conFriendly)"; Mb = [int][math]::Round($baseMb); Detail = "Title pools, BVH, streamed baseline & D3D12 heaps" })

    # 2. Output + internal render target buffers + upscaler scratch
    $defResFallback = if ($console -eq "series-s") { [string]$m.defaultResolution.'series-s' } else { [string]$m.defaultResolution.'series-x' }
    $resObj = Parse-ResolutionSpec $resStr $defResFallback
    $renderW = [int][math]::Round($resObj.Width * $scale)
    $renderH = [int][math]::Round($resObj.Height * $scale)
    $renderMp = $resObj.Mp * $scale * $scale
    $pixelMb = [double]$m.pixelModel.fixedFrameOverheadMb + ($resObj.Mp * [double]$m.pixelModel.outputMbPerMp) + ($renderMp * [double]$m.pixelModel.renderMbPerMp)
    $upsMb = Get-ModelLookupNumber $m.upscalerOverheadMb $upscaler 90.0
    $rtTargetsTotal = $pixelMb + $upsMb
    $parts.Add([PSCustomObject]@{ Name = "Render Targets & Upscaler"; Mb = [int][math]::Round($rtTargetsTotal); Detail = "$($resObj.Label) out (${renderW}x${renderH} render, scale $([math]::Round($scale, 2))x, $upscaler)" })

    $gameMb = $baseMb + $rtTargetsTotal

    # 3. Graphics Tier (Max Settings / In-Game Ultra) + Ray Tracing
    if ($isMaxPreset) {
        $maxExtra = [double]$m.graphicsTierDeltaMb.maxSettingsPresetMb
        $gameMb += $maxExtra
        $parts.Add([PSCustomObject]@{ Name = "Max Settings (Full RT + Ultra)"; Mb = [int][math]::Round($maxExtra); Detail = "LARP_MAX_SETTINGS=1: full RT refl/shadows, ultra tex LOD/shadows/volumetrics" })
    } else {
        if ($isInGameUltra) {
            $uExtra = [double]$m.graphicsTierDeltaMb.inGameUltraTierMb
            $gameMb += $uExtra
            $parts.Add([PSCustomObject]@{ Name = "Graphics Tier (Ultra)"; Mb = [int][math]::Round($uExtra); Detail = "In-Game F10 ultra preset pools" })
        }
        $rtMb = Get-ModelLookupNumber $m.rayTracingDeltaMb $rtMode 0.0
        if ($reflFull) { $rtMb += [double]$m.rayTracingDeltaMb.reflectionFullExtraMb }
        if ($distRtOff) { $rtMb += [double]$m.rayTracingDeltaMb.distantShadowsOffMb }
        if ($rtMb -ne 0) {
            $gameMb += $rtMb
            $parts.Add([PSCustomObject]@{ Name = "Ray Tracing ($rtMode)"; Mb = [int][math]::Round($rtMb); Detail = "RT shadows/GI/reflections" + $(if ($reflFull) { " + Full-Res Refl" } else { "" }) })
        }
        if ($untestedDeltaMb -ne 0) {
            $gameMb += $untestedDeltaMb
            $parts.Add([PSCustomObject]@{ Name = "Quality Knobs (F10)"; Mb = [int][math]::Round($untestedDeltaMb); Detail = "Shadows / GI / Reflections / Volumetrics quality overrides" })
        }
    }

    # 4. Texture Detail & Texture Cache (Kept Mips)
    $texMb = Get-ModelLookupNumber $m.textureDetailDeltaMb $texDetail 0.0
    if ($texMb -ne 0) {
        $gameMb += $texMb
        $parts.Add([PSCustomObject]@{ Name = "Texture Detail ($texDetail)"; Mb = [int][math]::Round($texMb); Detail = "Mip-level reduction on streamed nearest textures" })
    }
    $mipsMb = Get-ModelLookupNumber $m.keptMipsDeltaMb $keptMips 0.0
    if ($mipsMb -ne 0) {
        $gameMb += $mipsMb
        $parts.Add([PSCustomObject]@{ Name = "Texture Cache ($keptMips)"; Mb = [int][math]::Round($mipsMb); Detail = "LARP_KEPT_MIPS_MB kept-mip cache ceiling" })
    }

    # 5. Frame Generation / MFG-Unlocker
    $fgMb = Get-ModelLookupNumber $m.frameGenDeltaMb $fgMode 0.0
    if ($fgMb -eq 0 -and $ov -and $ov.enableMfgUnlocker) {
        $fgMb = [double]$m.frameGenDeltaMb.mfgUnlockerExtraMb
        $parts.Add([PSCustomObject]@{ Name = "Frame Gen (MFG-Unlocker)"; Mb = [int][math]::Round($fgMb); Detail = "Interpolated backbuffers + optical flow scratch" })
    } elseif ($fgMb -ne 0) {
        $fgScale = [math]::Max(0.75, [math]::Min(1.6, ($resObj.Mp / 3.6864)))
        $fgMb = $fgMb * $fgScale
        $parts.Add([PSCustomObject]@{ Name = "Frame Generation ($fgMode)"; Mb = [int][math]::Round($fgMb); Detail = "DLSS-G / FSR FG / XeSS FG buffers at $($resObj.Label)" })
    }
    $gameMb += $fgMb

    # 6. Draw Distance / Crowd / Traffic Density
    $densMb = (($drawPct - 100) * [double]$m.densityPerPctMb.drawScale) + (($crowdPct - 100) * [double]$m.densityPerPctMb.crowdDensity) + (($trafficPct - 100) * [double]$m.densityPerPctMb.trafficDensity)
    if ([math]::Abs($densMb) -ge 15) {
        $gameMb += $densMb
        $parts.Add([PSCustomObject]@{ Name = "World Density / Draw"; Mb = [int][math]::Round($densMb); Detail = "Draw $drawPct% | Crowd $crowdPct% | Traffic $trafficPct%" })
    }

    # 7. Explicit Stream Budget OR Automatic <10 GB Small-GPU Trim (pager.rs + rt.rs)
    if ($streamBudgetMb -gt 0) {
        $defStream = if ($console -eq "series-s") { [double]$m.streamBudgetModel.seriesSDefaultMb } else { [double]$m.streamBudgetModel.seriesXDefaultMb }
        $sDelta = ($streamBudgetMb - $defStream) * [double]$m.streamBudgetModel.scaleFactor
        $sDelta = [math]::Max([double]$m.streamBudgetModel.minSaveMb, [math]::Min([double]$m.streamBudgetModel.maxAddMb, $sDelta))
        if ([math]::Abs($sDelta) -ge 20) {
            $gameMb += $sDelta
            $parts.Add([PSCustomObject]@{ Name = "Stream Budget (${streamBudgetMb} MiB)"; Mb = [int][math]::Round($sDelta); Detail = "Explicit --stream-budget vs ${defStream} MiB default" })
        }
    } elseif ($GpuVramGb -gt 0 -and $GpuVramGb -lt 9.5) {
        $autoTrim = if ($GpuVramGb -lt 7.0) {
            if ($isMaxPreset) { [double]$m.smallGpuAutoTrimMb.under70GbMaxSettings } else { [double]$m.smallGpuAutoTrimMb.under70GbNormal }
        } else {
            if ($isMaxPreset) { [double]$m.smallGpuAutoTrimMb.under95GbMaxSettings } else { [double]$m.smallGpuAutoTrimMb.under95GbNormal }
        }
        $gameMb += $autoTrim
        $parts.Add([PSCustomObject]@{ Name = "Auto <10 GB GPU Trim"; Mb = [int][math]::Round($autoTrim); Detail = "Engine auto stream-budget + RT MINIMIZE_MEMORY on $GpuVramGb GB card" })
    }

    if ($compact6 -and ($GpuVramGb -le 0 -or $GpuVramGb -ge 9.5)) {
        $c6Mb = [double]$m.rayTracingDeltaMb.minimizeMemoryMb
        $gameMb += $c6Mb
        $parts.Add([PSCustomObject]@{ Name = "Compact 6 GB (RT MinMem)"; Mb = [int][math]::Round($c6Mb); Detail = "LARP_RT_MINIMIZE_MEMORY=1 on non-TLAS BLASes" })
    }

    $gameMb = [math]::Max(3200.0, $gameMb)
    $osMb = [double]$m.osReserveMb
    $totalMb = $gameMb + $osMb
    $parts.Add([PSCustomObject]@{ Name = "Windows Desktop / DWM"; Mb = [int][math]::Round($osMb); Detail = "Typical Win11 OS & driver VRAM reserve (~0.7 GB)" })

    $gameGb = [math]::Round(($gameMb / 1024.0), 1)
    $osGb = [math]::Round(($osMb / 1024.0), 1)
    $totalGb = [math]::Round(($totalMb / 1024.0), 1)

    $ratio = 0.0; $pct = 0; $overGb = 0.0; $sev = "unknown"
    if ($GpuVramGb -gt 0) {
        $ratio = ($totalMb / 1024.0) / $GpuVramGb
        $pct = [int][math]::Round($ratio * 100.0)
        $overGb = [math]::Round((($totalMb / 1024.0) - $GpuVramGb), 1)
        if ($ratio -gt [double]$m.thresholds.warnRatio) {
            $sev = "over"
        } elseif ($ratio -gt [double]$m.thresholds.safeRatio) {
            $sev = "warn"
        } else {
            $sev = "ok"
        }
    }

    $recPreset = "maxfps"; $recGb = 0.0
    if (-not $SkipRecLookup -and $GpuVramGb -gt 0) {
        $cleanOv = [PSCustomObject]@{
            resolution = "default"; keptMipsMb = "auto"; drawScale = 100; crowdDensity = 100; trafficDensity = 100
            streamBudgetMb = 0; enableMfgUnlocker = $false; compact8GbAmd = $false; compact6Gb = $false
        }
        $picked = $null
        foreach ($cand in @("maxsettings", "seriesx", "balanced", "seriess", "maxfps")) {
            $ce = Get-PresetVramEstimate -PresetId $cand -GpuVramGb $GpuVramGb -OverridesObj $cleanOv -InGameMap $ig -SkipRecLookup
            if ($ce.Ratio -le [double]$m.thresholds.safeRatio) { $picked = $ce; break }
        }
        if (-not $picked) {
            foreach ($cand in @("seriesx", "balanced", "seriess", "maxfps")) {
                $ce = Get-PresetVramEstimate -PresetId $cand -GpuVramGb $GpuVramGb -OverridesObj $cleanOv -InGameMap $ig -SkipRecLookup
                if ($ce.Ratio -le [double]$m.thresholds.warnRatio) { $picked = $ce; break }
            }
        }
        if (-not $picked) {
            $picked = Get-PresetVramEstimate -PresetId "maxfps" -GpuVramGb $GpuVramGb -OverridesObj $cleanOv -InGameMap $ig -SkipRecLookup
        }
        $recPreset = $picked.PresetId
        $recGb = $picked.TotalGb
    }

    $rtTag = if ($isMaxPreset) { "Full RT + Ultra" } elseif ($rtMode -eq "default") { "Default RT" } else { "RT: $rtMode" }
    $summaryLine = "Game ~$gameGb GB + OS ~$osGb GB  |  $conFriendly, $($resObj.Label) ($([math]::Round($scale, 2))x), $rtTag"

    $statusLine = switch ($sev) {
        "ok"      { "[OK] ~$totalGb / $GpuVramGb GB ($pct%) - Good VRAM headroom" }
        "warn"    { "[TIGHT] ~$totalGb / $GpuVramGb GB ($pct%) - Close to limit; close browsers" }
        "over"    {
            $ovTxt = if ($overGb -gt 0) { "+$overGb GB over" } else { "at VRAM cliff" }
            "[OVER VRAM] ~$totalGb / $GpuVramGb GB ($pct%, $ovTxt) - Heavy stutter likely!"
        }
        default   { "[EST] ~$totalGb GB total (GPU VRAM size not detected)" }
    }

    return [PSCustomObject]@{
        PresetId            = $PresetId
        GameMb              = [int][math]::Round($gameMb)
        OsMb                = [int][math]::Round($osMb)
        TotalMb             = [int][math]::Round($totalMb)
        GameGb              = $gameGb
        OsGb                = $osGb
        TotalGb             = $totalGb
        GpuVramGb           = $GpuVramGb
        Ratio               = $ratio
        Pct                 = $pct
        OverflowGb          = $overGb
        Severity            = $sev
        SummaryLine         = $summaryLine
        StatusLine          = $statusLine
        RecommendedPreset   = $recPreset
        RecommendedFriendly = (Get-FriendlyPresetName $recPreset)
        RecommendedTotalGb  = $recGb
        Components          = $parts
        CalibratedAgainst   = [string]$m.calibratedAgainstBuild
        CalibratedDate      = [string]$m.calibratedDate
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
    $hasSkodar = (Test-Path -LiteralPath (Join-Path $binDir "streamline\sl.interposer.dll") -PathType Leaf) -and
                 (Test-Path -LiteralPath (Join-Path $binDir "streamline\sl.dlss_g.dll") -PathType Leaf) -and
                 (Test-Path -LiteralPath (Join-Path $binDir "dlss\nvngx_dlssg.dll") -PathType Leaf)
    $hasFsr   = (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_loader_dx12.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_upscaler_dx12.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_framegeneration_dx12.dll") -PathType Leaf)
    $hasFsrRr = (Test-Path -LiteralPath (Join-Path $binDir "fsr\amd_fidelityfx_denoiser_dx12.dll") -PathType Leaf)
    $hasXess  = (Test-Path -LiteralPath (Join-Path $binDir "xess\libxess.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "xess\libxess_fg.dll") -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $binDir "xess\libxell.dll") -PathType Leaf)
    $hasDitto = (Test-Path -LiteralPath (Join-Path $binDir "dittosr\amd_fidelityfx_dx12.dll") -PathType Leaf)
    $hasMfg   = (Test-Path -LiteralPath (Join-Path $binDir "mfg\MFGUnlocker.dll") -PathType Leaf)
    $hasSdl3  = (Test-Path -LiteralPath (Join-Path $binDir "SDL3.dll") -PathType Leaf)

    $d3dStaleMsg = if ($d3dStale) {
        if ($null -ne $d3dMinor) { "STALE (1.$d3dMinor < 1.620)" } else { "STALE (< 1.620)" }
    } else { "" }

    $packs = @(
        [PSCustomObject]@{
            Id           = "d3d12"
            Name         = if ($d3dStale) { "D3D12 Agility SDK 1.620.2 ($d3dStaleMsg)" } else { "D3D12 Agility SDK 1.620.2" }
            Files        = "bin\D3D12\D3D12Core.dll"
            Source       = "Official Microsoft NuGet (api.nuget.org)"
            SizeHint     = "~33 MB"
            GpuLock      = "All DX12 GPUs"
            VendorLocked = $false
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
            SizeHint     = "~31 MB"
            GpuLock      = "All DX12 GPUs"
            VendorLocked = $false
            Present      = $hasDxc
            Stale        = $false
            StaleMessage = ""
            Required     = $true
        },
        [PSCustomObject]@{
            Id           = "dlss"
            Name         = if ($hasDlss -and -not $hasDlssRr) { "NVIDIA DLSS + FG (missing Ray Recon nvngx_dlssd.dll)" } else { "NVIDIA DLSS Upscaler, Frame Gen & Ray Reconstruction" }
            Files        = "bin\dlss\nvngx_dlss.dll + nvngx_dlssg.dll + nvngx_dlssd.dll"
            Source       = "Official NVIDIA/DLSS GitHub"
            SizeHint     = "~115 MB"
            GpuLock      = "NVIDIA RTX GPU ONLY (Locked)"
            VendorLocked = (-not $IsNvidia)
            Present      = ($hasDlss -and $hasDlssRr)
            Stale        = ($hasDlss -and -not $hasDlssRr)
            StaleMessage = if ($hasDlss -and -not $hasDlssRr) { "Missing nvngx_dlssd.dll (Ray Reconstruction)" } else { "" }
            Required     = $IsNvidia
        },
        [PSCustomObject]@{
            Id           = "skodar"
            Name         = "NVIDIA Streamline Frame Gen (Skodar FG)"
            Files        = "bin\streamline\sl.{interposer,common,dlss_g,reflex,pcl}.dll"
            Source       = "Official NVIDIA-RTX/Streamline GitHub"
            SizeHint     = "~263 MB"
            GpuLock      = "NVIDIA RTX GPU ONLY (Locked)"
            VendorLocked = (-not $IsNvidia)
            Present      = $hasSkodar
            Stale        = $false
            StaleMessage = ""
            Required     = $false
        },
        [PSCustomObject]@{
            Id           = "fsr"
            Name         = if ($hasFsr -and -not $hasFsrRr) { "AMD FidelityFX FSR + FG (missing Ray Regen denoiser)" } else { "AMD FidelityFX FSR 3.1/4 Upscaler, Frame Gen & Ray Regen" }
            Files        = "bin\fsr\amd_fidelityfx_{loader,upscaler,fg,denoiser}_dx12.dll"
            Source       = "Official AMD GPUOpen FidelityFX-SDK GitHub"
            SizeHint     = "~95 MB"
            GpuLock      = "Any DX12 GPU (FSR 4 native on AMD RX 9000)"
            VendorLocked = $false
            Present      = ($hasFsr -and $hasFsrRr)
            Stale        = ($hasFsr -and -not $hasFsrRr)
            StaleMessage = if ($hasFsr -and -not $hasFsrRr) { "Missing amd_fidelityfx_denoiser_dx12.dll (FSR-RR)" } else { "" }
            Required     = (-not $IsNvidia)
        },
        [PSCustomObject]@{
            Id           = "xess"
            Name         = "Intel XeSS Upscaler, Frame Gen (XeSS-FG) & XeLL"
            Files        = "bin\xess\libxess.dll + libxess_fg.dll + libxell.dll"
            Source       = "Official intel/xess GitHub"
            SizeHint     = "~73 MB"
            GpuLock      = "Any DX12 GPU (XMX on Intel Arc)"
            VendorLocked = $false
            Present      = $hasXess
            Stale        = $false
            StaleMessage = ""
            Required     = $false
        },
        [PSCustomObject]@{
            Id           = "dittosr"
            Name         = "DittoSR Upscaler & Frame Gen (3rd-party open-source)"
            Files        = "bin\dittosr\amd_fidelityfx_dx12.dll + dittosr.ini"
            Source       = "Vancete/DittoSR GitHub (3rd-party)"
            SizeHint     = "~4.5 MB"
            GpuLock      = "Any DX12 GPU"
            VendorLocked = $false
            Present      = $hasDitto
            Stale        = $false
            StaleMessage = ""
            Required     = $false
        },
        [PSCustomObject]@{
            Id           = "sdl3"
            Name         = "SDL3 3.4.22 Gamepad Runtime (DualSense / DualShock 4)"
            Files        = "bin\SDL3.dll"
            Source       = "Official libsdl-org/SDL GitHub (Pinned SHA-256)"
            SizeHint     = "~3.2 MB"
            GpuLock      = "All Systems (Optional Controller Runtime)"
            VendorLocked = $false
            Present      = $hasSdl3
            Stale        = $false
            StaleMessage = ""
            Required     = $false
        }
    )

    $missingReq = @($packs | Where-Object { $_.Required -and -not $_.Present })
    $missingAny = @($packs | Where-Object { -not $_.Present })
    $hasUpscaler = ($hasDlss -or $hasFsr -or $hasXess -or $hasDitto)

    return [PSCustomObject]@{
        Packs           = $packs
        HasD3D12        = $hasD3D12
        D3D12Stale      = $d3dStale
        D3D12StaleMsg   = $d3dStaleMsg
        HasDxc          = $hasDxc
        HasDlss         = $hasDlss
        HasSkodar       = $hasSkodar
        HasFsr          = $hasFsr
        HasXess         = $hasXess
        HasDitto        = $hasDitto
        HasMfg          = $hasMfg
        HasSdl3         = $hasSdl3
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
    [switch]$PassThru,
    [switch]$DisableMods
) {
    Save-GameDir $SelectedGameDir
    Save-Prefs $SelectedPreset $SelectedPipelineMode $PerfOverlay $SetHighPerfGpu
    $p = if ($script:prefs) { $script:prefs } else { Load-Prefs }
    $themeChoice = if ($p.PSObject.Properties['overlayTheme'] -and $p.overlayTheme) { [string]$p.overlayTheme } else { "buttercreme" }
    $wantViceCity = ($p.PSObject.Properties['viceCityPack'] -and [bool]$p.viceCityPack)
    $wantWideHud = ($p.PSObject.Properties['ultrawideEdgeHud'] -and [bool]$p.ultrawideEdgeHud)
    if ($NoLaunch) {
        $effHighPerfGpu = $SetHighPerfGpu -and -not (Test-EngineSwitchDisablesDedicatedGpu)
        Write-Host "NO-LAUNCH DRY RUN: Channel=$SelectedChannel | Preset=$SelectedPreset | PipelineMode=$SelectedPipelineMode | GameDir=$SelectedGameDir | PerfOverlay=$PerfOverlay | HighPerfGpu=$effHighPerfGpu | Theme=$themeChoice | Res=$($p.resolution) | KeptMips=$($p.keptMipsMb) | Draw=$($p.drawScale) | Crowd=$($p.crowdDensity) | Traffic=$($p.trafficDensity) | FOV=$($p.fov) | Ultimate=$($p.ultimateEdition) | ViceCity=$wantViceCity | WideHud=$wantWideHud | DisableMods=$DisableMods"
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
    if ($DisableMods) { $argList += "-DisableMods" }
    if ($script:gpuInfo -and $script:gpuInfo.VramGb -gt 0 -and $script:gpuInfo.VramGb -lt 9.0) { $argList += "-LowVramGpu" }
    if ($script:gpuInfo -and $script:gpuInfo.PSObject.Properties['IsAmdRx9000'] -and $script:gpuInfo.IsAmdRx9000) { $argList += "-AmdRx9000" }
    if ($SelectedPreset -eq "ingame") {
        $argList += "-NoLauncherSync"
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
    if ($wantViceCity) { $argList += "-ViceCityPack" }
    if ($wantWideHud) { $argList += "-UltrawideEdgeHud" }
    if ($p.enableMfgUnlocker) { $argList += "-EnableMfgUnlocker" }
    if (-not [string]::IsNullOrWhiteSpace($p.savesDir) -and (Test-SafeDataDir $p.savesDir)) {
        $argList += @("-SavesDir", "`"$($p.savesDir)`"")
    }
    if ($p.PSObject.Properties['cacheDir'] -and -not [string]::IsNullOrWhiteSpace($p.cacheDir) -and (Test-SafeDataDir $p.cacheDir)) {
        $argList += @("-CacheDir", "`"$($p.cacheDir)`"")
    }

    if ($PassThru) {
        $argList += "-LauncherManaged"
        return (Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -WorkingDirectory $rootDir -PassThru)
    }
    Start-Process -FilePath "powershell.exe" -ArgumentList ($argList -join " ") -WorkingDirectory $rootDir
    return $null
}

# --- Direct CLI preset launch ---
if (-not [string]::IsNullOrWhiteSpace($Preset)) {
    $gpu = Get-GpuSummary
    if ($gpu.PSObject.Properties['IsUnsupportedGtx'] -and $gpu.IsUnsupportedGtx) {
        Write-Host "======================================================================" -ForegroundColor Red
        Write-Host ("  [WARNING] " + $gpu.GtxInfo.ShortWarning) -ForegroundColor Red
        Write-Host ("  " + $gpu.GtxInfo.Detail) -ForegroundColor Yellow
        Write-Host "======================================================================" -ForegroundColor Red
    }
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
        Write-Host "  Point to your GTA VI folder containing game_scarlett_master.exe." -ForegroundColor Yellow
        Write-Host "======================================================================" -ForegroundColor Yellow
        while (-not $chk.Valid) {
            $entered = Read-Host "Enter path to your GTA VI game files folder"
            $chk = Test-GameFolder $entered
            if (-not $chk.Valid) { Write-Host ("  [!] " + $chk.Message) -ForegroundColor Red }
        }
    }
    $prefs = Load-Prefs
    $activePipe = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
    Save-GameDir $chk.Path
    Save-Prefs $Preset $activePipe $prefs.perfOverlay $prefs.setHighPerfGpu
    if ($NoLaunch) {
        $rx9000ResCli = Resolve-Rx9000RtLocalShadows -PresetName $Preset -IsRx9000 ([bool]($gpu.PSObject.Properties['IsAmdRx9000'] -and $gpu.IsAmdRx9000))
        Write-Host "DRY-RUN OK: Preset=$Preset | PipelineMode=$activePipe | GameDir=$($chk.Path) | Theme=$($prefs.overlayTheme) | AllRequiredDllsOk=$($dlls.AllRequiredOk) | Rx9000AutoRtLocalShadows=$($rx9000ResCli.Apply)"
        exit 0
    }
    $cliRunArgs = @{
        Preset         = $Preset
        PipelineMode   = $activePipe
        GameDir        = $chk.Path
        PerfOverlay    = $(if ($prefs.perfOverlay) { 1 } else { 0 })
        SetHighPerfGpu = [bool]$prefs.setHighPerfGpu
        OverlayTheme   = $prefs.overlayTheme
    }
    if ($gpu.PSObject.Properties['IsAmdRx9000'] -and $gpu.IsAmdRx9000) { $cliRunArgs["AmdRx9000"] = $true }
    & $runGameScript @cliRunArgs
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
        Write-Host "  ButterCreme Launcher ($buildCommit)" -ForegroundColor Yellow
        Write-Host "======================================================================" -ForegroundColor Yellow
        Write-Host ("  GPU           : " + $gpu.Name + $(if ($gpu.VramGb -gt 0) { " ($($gpu.VramGb) GB VRAM)" } else { "" }))
        Write-Host ("  System Check  : " + $sys.ReqSummary) -ForegroundColor $(if ($sys.AllReqsOk) { "Green" } else { "Red" })
        Write-Host ("  Perf Boosts   : " + $sys.PerfSummary) -ForegroundColor $(if ($sys.PerfTips.Count -eq 0) { "Green" } else { "Yellow" })
        Write-Host ("  NVIDIA Heap   : " + $gpu.HeapLabel) -ForegroundColor $(if ($gpu.HeapOk) { "Green" } else { "Yellow" })
        Write-Host ("  Game Folder   : " + $(if ($chk.Valid) { $chk.Path } else { "[NOT SET - REQUIRED]" })) -ForegroundColor $(if ($chk.Valid) { "Green" } else { "Red" })
        Write-Host ("  Runtime DLLs  : " + $(if ($dlls.AllRequiredOk) { "READY" } else { "MISSING: " + (($dlls.MissingRequired | ForEach-Object { $_.Name }) -join ", ") })) -ForegroundColor $(if ($dlls.AllRequiredOk) { "Green" } else { "Yellow" })
        Write-Host ("  Pipelines     : " + $pipeDesc) -ForegroundColor $(if ($textPipe -eq "fast") { "Yellow" } else { "Green" })
        Write-Host ""
        Write-Host "  Select a preset to launch (User-Defined, then lowest -> highest VRAM):" -ForegroundColor White
        Write-Host "    [1] User-Defined (In-Game)    (Unlocked F10 | Remembers all F10 choices & reboots)"
        Write-Host "    [2] UMA Auto Mode (APU/iGPU)  (Series S | 720p Perf | Reduced RT + MinMem | Lowest VRAM)"
        Write-Host "    [3] Max FPS                   (Series S | 720p 0.333x | 144 FPS cap)"
        Write-Host "    [4] Standard Series S         (Series S | 1080p console defaults | Auto DLSS/FSR)"
        Write-Host "    [5] Balanced (1440p)          (Series X | 1440p 0.58x Balanced | 60 FPS cap)"
        Write-Host "    [6] Standard Series X         (Series X | Standard console defaults | Auto DLSS/FSR)"
        Write-Host "    [7] PS5 Pro Look (50-Option)  (Series X | Curated 50-option 4K Quality profile)"
        Write-Host "    [8] PC Max Settings (1440p->4K) (Series X | 1440p upscaled to 4K | Full RT & Ultra)"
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
            "1" { "ingame" }
            "2" { "uma" }
            "3" { "maxfps" }
            "4" { "seriess" }
            "5" { "balanced" }
            "6" { "seriesx" }
            "7" { "ps5pro" }
            "8" { "maxsettings" }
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
            & $runGameScript -Preset $chosenPreset -PipelineMode $textPipe -GameDir $chk.Path -PerfOverlay $(if ($prefs.perfOverlay) { 1 } else { 0 }) -SetHighPerfGpu:$prefs.setHighPerfGpu -OverlayTheme $prefs.overlayTheme -UltimateEdition:$prefs.ultimateEdition -ViceCityPack:$prefs.viceCityPack -UltrawideEdgeHud:$prefs.ultrawideEdgeHud
            exit $LASTEXITCODE
        }
    }
}

# ==============================================================================
# Native Windows Dark-Theme GUI Launcher
# ==============================================================================
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Single-instance named mutex for interactive GUI launches (`12-funk-larp 47b0184`).
# Skipped for -SelfTest, -CaptureDir, and -NoLaunch so automated checks never block or fail.
$script:launcherGuiMutex = $null
$script:launcherGuiMutexHeld = $false
function Release-LauncherGuiMutex {
    if ($script:launcherGuiMutex) {
        try {
            if ($script:launcherGuiMutexHeld) { $script:launcherGuiMutex.ReleaseMutex() }
        } catch {}
        try { $script:launcherGuiMutex.Dispose() } catch {}
        $script:launcherGuiMutex = $null
        $script:launcherGuiMutexHeld = $false
    }
}
if (-not $SelfTest -and [string]::IsNullOrWhiteSpace($CaptureDir) -and -not $NoLaunch) {
    try {
        $script:launcherGuiMutex = New-Object System.Threading.Mutex($false, "Local\ButterCreme-Launcher-Gui")
        try {
            $script:launcherGuiMutexHeld = $script:launcherGuiMutex.WaitOne(0)
        } catch [System.Threading.AbandonedMutexException] {
            $script:launcherGuiMutexHeld = $true
        }
        if (-not $script:launcherGuiMutexHeld) {
            try { $script:launcherGuiMutex.Dispose() } catch {}
            $script:launcherGuiMutex = $null
            [System.Windows.Forms.MessageBox]::Show(
                "ButterCreme Launcher is already running.`r`n`r`nSwitch to the existing launcher window instead of opening a second copy.",
                "ButterCreme Launcher",
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Information
            ) | Out-Null
            exit 0
        }
    } catch {
        $script:launcherGuiMutex = $null
        $script:launcherGuiMutexHeld = $false
    }
}

Ensure-NativeProbe
try {
    if ("BcNativeProbe" -as [type]) {
        [void][BcNativeProbe]::SetProcessDPIAware()
        [void][BcNativeProbe]::SetCurrentProcessExplicitAppUserModelID("ButterCreme.Launcher")
    }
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
$colOkBg      = [System.Drawing.Color]::FromArgb(20, 46, 36)     # #142E24 Mint Espresso
$colOkFg      = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8 Mint Cream
$colText      = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4 Vanilla Frosting
$colMuted     = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6 Warm Oat
$colInputBg   = [System.Drawing.Color]::FromArgb(22, 17, 14)     # #16110E

# Fonts
$fontHeader   = New-Object System.Drawing.Font("Segoe UI", 14.5, [System.Drawing.FontStyle]::Bold)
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
$form.Text = "ButterCreme Launcher"
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
$form.ClientSize = New-Object System.Drawing.Size(1040, 742)
$form.MinimumSize = New-Object System.Drawing.Size(1040, 742)
$form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
$form.MaximizeBox = $false
$form.ShowIcon = $true
$form.ShowInTaskbar = $true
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

function Ensure-ButterCremeIconFile {
    if ($buttercremeIcoFile -and (Test-Path -LiteralPath $buttercremeIcoFile -PathType Leaf)) {
        try {
            if ((Get-Item -LiteralPath $buttercremeIcoFile).Length -ge 256) {
                return $buttercremeIcoFile
            }
        } catch {}
    }
    try {
        $sizes = @(256, 64, 48, 32, 16)
        $blobs = New-Object System.Collections.Generic.List[object]
        foreach ($sz in $sizes) {
            $bmp = New-Object System.Drawing.Bitmap($sz, $sz, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            try {
                $g.Clear([System.Drawing.Color]::Transparent)
                Draw-ButterCremeCupcake $g 0 0 $sz
            } finally { $g.Dispose() }
            $ms = New-Object System.IO.MemoryStream
            $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $blobs.Add([PSCustomObject]@{ Size = $sz; Bytes = $ms.ToArray() })
            $ms.Dispose()
        }
        $icoMs = New-Object System.IO.MemoryStream
        $bw = New-Object System.IO.BinaryWriter($icoMs)
        $bw.Write([uint16]0)
        $bw.Write([uint16]1)
        $bw.Write([uint16]$blobs.Count)
        $offset = 6 + (16 * $blobs.Count)
        foreach ($b in $blobs) {
            $dByte = if ($b.Size -ge 256) { [byte]0 } else { [byte]$b.Size }
            $bw.Write($dByte)
            $bw.Write($dByte)
            $bw.Write([byte]0)
            $bw.Write([byte]0)
            $bw.Write([uint16]1)
            $bw.Write([uint16]32)
            $bw.Write([uint32]$b.Bytes.Length)
            $bw.Write([uint32]$offset)
            $offset += $b.Bytes.Length
        }
        foreach ($b in $blobs) { $bw.Write($b.Bytes) }
        $bw.Flush()
        [System.IO.File]::WriteAllBytes($buttercremeIcoFile, $icoMs.ToArray())
        $bw.Dispose(); $icoMs.Dispose()
        return $buttercremeIcoFile
    } catch {
        return ""
    }
}

$script:CupcakeHIcon = [IntPtr]::Zero
$script:CupcakeHIconBig = [IntPtr]::Zero
$script:CupcakeHIconSmall = [IntPtr]::Zero
$script:CupcakeIcon = $null
function New-CupcakeWindowIcon {
    $ensuredIco = Ensure-ButterCremeIconFile
    try {
        if ($ensuredIco -and (Test-Path -LiteralPath $ensuredIco -PathType Leaf)) {
            $script:CupcakeIcon = New-Object System.Drawing.Icon($ensuredIco)
            return $script:CupcakeIcon
        }
    } catch {}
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

function Enable-ButterCremeTaskbarIdentity($WinForm) {
    if (-not ("BcNativeProbe" -as [type])) { return }
    $applyId = {
        param($s, $e)
        try {
            $icoPath = Ensure-ButterCremeIconFile
            if (-not [string]::IsNullOrWhiteSpace($icoPath) -and (Test-Path -LiteralPath $icoPath -PathType Leaf)) {
                $conhostPath = Join-Path $env:SystemRoot "System32\conhost.exe"
                $launcherPs1Path = Join-Path $binDir "launcher.ps1"
                $relaunchCmd = if (Test-Path -LiteralPath $conhostPath -PathType Leaf) {
                    "`"$conhostPath`" --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$launcherPs1Path`""
                } else {
                    "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$launcherPs1Path`""
                }
                [void][BcNativeProbe]::ApplyWindowAppIdentity(
                    $s.Handle,
                    "ButterCreme.Launcher",
                    "ButterCreme Launcher",
                    "$icoPath,0",
                    $relaunchCmd
                )
                if ($script:CupcakeHIconBig -eq [IntPtr]::Zero) {
                    $script:CupcakeHIconBig = [BcNativeProbe]::LoadImageW([IntPtr]::Zero, $icoPath, 1, 48, 48, 0x0010)
                }
                if ($script:CupcakeHIconSmall -eq [IntPtr]::Zero) {
                    $script:CupcakeHIconSmall = [BcNativeProbe]::LoadImageW([IntPtr]::Zero, $icoPath, 1, 16, 16, 0x0010)
                }
                if ($script:CupcakeHIconBig -ne [IntPtr]::Zero) {
                    [void][BcNativeProbe]::SendMessage($s.Handle, 0x0080, [IntPtr]1, $script:CupcakeHIconBig)
                }
                if ($script:CupcakeHIconSmall -ne [IntPtr]::Zero) {
                    [void][BcNativeProbe]::SendMessage($s.Handle, 0x0080, [IntPtr]0, $script:CupcakeHIconSmall)
                }
            }
        } catch {}
    }
    if ($WinForm.IsHandleCreated) {
        & $applyId $WinForm $null
    } else {
        $WinForm.Add_HandleCreated($applyId)
    }
    $WinForm.Add_Shown($applyId)
}

Enable-ButterCremeTaskbarIdentity $form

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
        Draw-ButterCremeCupcake $g 20 10 38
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
    $script:precompileAfterComplete = $null
    if ($script:precompileProc) {
        Stop-PrecompileProcessTree $script:precompileProc
        $script:precompileProc = $null
    }
    if ($script:precompileProgFile -and (Test-Path -LiteralPath $script:precompileProgFile -PathType Leaf)) {
        Remove-Item -LiteralPath $script:precompileProgFile -Force -ErrorAction SilentlyContinue
    }
    if (Get-Command Close-BuildView -ErrorAction SilentlyContinue) {
        try { Close-BuildView } catch {}
    }
    if ($script:DecorBmp) { $script:DecorBmp.Dispose(); $script:DecorBmp = $null }
    if ($script:CupcakeIcon) { $script:CupcakeIcon.Dispose(); $script:CupcakeIcon = $null }
    if ("BcNativeProbe" -as [type]) {
        foreach ($hPtr in @($script:CupcakeHIcon, $script:CupcakeHIconBig, $script:CupcakeHIconSmall)) {
            if ($hPtr -ne [IntPtr]::Zero) {
                try { [void][BcNativeProbe]::DestroyIcon($hPtr) } catch {}
            }
        }
        $script:CupcakeHIcon = [IntPtr]::Zero
        $script:CupcakeHIconBig = [IntPtr]::Zero
        $script:CupcakeHIconSmall = [IntPtr]::Zero
    }
})

# Header (shifted right beside the 38x38 GDI+ Cupcake badge at X=20, Y=10)
$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.UseMnemonic = $false
$lblTitle.Text = "ButterCreme"
$lblTitle.Font = $fontHeader
$lblTitle.ForeColor = $colAccent
$lblTitle.Location = New-Object System.Drawing.Point(68, 6)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$script:kofiSupportUrl = "https://ko-fi.com/edwardteach247"
$btnSupportUs = New-Object System.Windows.Forms.Button
$btnSupportUs.UseMnemonic = $false
$btnSupportUs.Text = "Support Us (Ko-fi)"
$btnSupportUs.Font = $fontSmall
$btnSupportUs.Location = New-Object System.Drawing.Point(214, 12)
$btnSupportUs.Size = New-Object System.Drawing.Size(124, 24)
$btnSupportUs.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSupportUs.FlatAppearance.BorderSize = 1
$btnSupportUs.FlatAppearance.BorderColor = $colAccent2
$btnSupportUs.FlatAppearance.MouseOverBackColor = $colCardSel
$btnSupportUs.BackColor = $colBtnSec
$btnSupportUs.ForeColor = $colAccent2
$btnSupportUs.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnSupportUs)

$gpuText = $script:gpuInfo.Name
if ($script:gpuInfo.VramGb -gt 0) { $gpuText += (" (" + $script:gpuInfo.VramGb + " GB VRAM)") }
$lblSub = New-Object System.Windows.Forms.Label
$lblSub.UseMnemonic = $false
$lblSub.AutoEllipsis = $true
$lblSub.Text = "Launcher v$($script:launcherCfg.launcherVersion)  |  GPU: $gpuText"
$lblSub.Font = $fontSubHdr
$lblSub.ForeColor = $colMuted
$lblSub.Location = New-Object System.Drawing.Point(68, 38)
$lblSub.Size = New-Object System.Drawing.Size(402, 20)
$form.Controls.Add($lblSub)

$btnImportTop = New-Object System.Windows.Forms.Button
$btnImportTop.Text = "Import Saves"
$btnImportTop.Font = $fontSmall
$btnImportTop.Location = New-Object System.Drawing.Point(476, 16)
$btnImportTop.Size = New-Object System.Drawing.Size(92, 30)
$btnImportTop.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnImportTop.FlatAppearance.BorderColor = $colBorder
$btnImportTop.BackColor = $colBtnSec
$btnImportTop.ForeColor = $colText
$btnImportTop.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnImportTop)

$btnSaves = New-Object System.Windows.Forms.Button
$btnSaves.Text = "Saves"
$btnSaves.Font = $fontSmall
$btnSaves.Location = New-Object System.Drawing.Point(573, 16)
$btnSaves.Size = New-Object System.Drawing.Size(58, 30)
$btnSaves.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSaves.FlatAppearance.BorderColor = $colBorder
$btnSaves.BackColor = $colBtnSec
$btnSaves.ForeColor = $colText
$btnSaves.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnSaves)

$btnFixLogs = New-Object System.Windows.Forms.Button
$btnFixLogs.Text = "Fix / Logs"
$btnFixLogs.Font = $fontSmall
$btnFixLogs.Location = New-Object System.Drawing.Point(636, 16)
$btnFixLogs.Size = New-Object System.Drawing.Size(76, 30)
$btnFixLogs.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnFixLogs.FlatAppearance.BorderColor = $colBorder
$btnFixLogs.BackColor = $colBtnSec
$btnFixLogs.ForeColor = $colText
$btnFixLogs.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnFixLogs)

$btnGameUpd = New-Object System.Windows.Forms.Button
$btnGameUpd.UseMnemonic = $false
$btnGameUpd.Text = "Game Build..."
$btnGameUpd.Font = $fontSmall
$btnGameUpd.Location = New-Object System.Drawing.Point(717, 16)
$btnGameUpd.Size = New-Object System.Drawing.Size(152, 30)
$btnGameUpd.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnGameUpd.FlatAppearance.BorderColor = $colBorder
$btnGameUpd.BackColor = $colBtnSec
$btnGameUpd.ForeColor = $colText
$btnGameUpd.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnGameUpd)

$btnLauncherUpd = New-Object System.Windows.Forms.Button
$btnLauncherUpd.UseMnemonic = $false
$btnLauncherUpd.Text = "Launcher Update..."
$btnLauncherUpd.Font = $fontSmall
$btnLauncherUpd.Location = New-Object System.Drawing.Point(874, 16)
$btnLauncherUpd.Size = New-Object System.Drawing.Size(146, 30)
$btnLauncherUpd.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLauncherUpd.FlatAppearance.BorderColor = $colBorder
$btnLauncherUpd.BackColor = $colBtnSec
$btnLauncherUpd.ForeColor = $colText
$btnLauncherUpd.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnLauncherUpd)

# ==============================================================================
# Widescreen 3-Tab Navigation Strip (Setup | Play & Settings | Advanced & F10)
# ==============================================================================
$pnlTabBar = New-Object System.Windows.Forms.Panel
$pnlTabBar.Location = New-Object System.Drawing.Point(20, 66)
$pnlTabBar.Size = New-Object System.Drawing.Size(1000, 36)
$pnlTabBar.BackColor = $colBg
Set-DoubleBuffered $pnlTabBar
$form.Controls.Add($pnlTabBar)

$btnTabSetup = New-Object System.Windows.Forms.Button
$btnTabSetup.UseMnemonic = $false
$btnTabSetup.Text = "1. Setup & Req"
$btnTabSetup.Font = $fontBtn
$btnTabSetup.Location = New-Object System.Drawing.Point(0, 0)
$btnTabSetup.Size = New-Object System.Drawing.Size(224, 34)
$btnTabSetup.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnTabSetup.FlatAppearance.BorderSize = 1
$btnTabSetup.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlTabBar.Controls.Add($btnTabSetup)

$btnTabPlay = New-Object System.Windows.Forms.Button
$btnTabPlay.UseMnemonic = $false
$btnTabPlay.Text = "2. Play & Settings"
$btnTabPlay.Font = $fontBtn
$btnTabPlay.Location = New-Object System.Drawing.Point(230, 0)
$btnTabPlay.Size = New-Object System.Drawing.Size(166, 34)
$btnTabPlay.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnTabPlay.FlatAppearance.BorderSize = 1
$btnTabPlay.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlTabBar.Controls.Add($btnTabPlay)

$btnTabAdv = New-Object System.Windows.Forms.Button
$btnTabAdv.UseMnemonic = $false
$btnTabAdv.Text = "3. Advanced & In-Game"
$btnTabAdv.Font = $fontBtn
$btnTabAdv.Location = New-Object System.Drawing.Point(402, 0)
$btnTabAdv.Size = New-Object System.Drawing.Size(228, 34)
$btnTabAdv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnTabAdv.FlatAppearance.BorderSize = 1
$btnTabAdv.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlTabBar.Controls.Add($btnTabAdv)

$btnTabMods = New-Object System.Windows.Forms.Button
$btnTabMods.UseMnemonic = $false
$btnTabMods.Text = "4. Mods"
$btnTabMods.Font = $fontBtn
$btnTabMods.Location = New-Object System.Drawing.Point(636, 0)
$btnTabMods.Size = New-Object System.Drawing.Size(148, 34)
$btnTabMods.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnTabMods.FlatAppearance.BorderSize = 1
$btnTabMods.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlTabBar.Controls.Add($btnTabMods)

$lblReadyPill = New-Object System.Windows.Forms.Label
$lblReadyPill.UseMnemonic = $false
$lblReadyPill.AutoEllipsis = $true
$lblReadyPill.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblReadyPill.Location = New-Object System.Drawing.Point(790, 6)
$lblReadyPill.Size = New-Object System.Drawing.Size(210, 22)
$lblReadyPill.Font = $fontCardTag
$lblReadyPill.ForeColor = $colMuted
$pnlTabBar.Controls.Add($lblReadyPill)

$pnlTabLine = New-Object System.Windows.Forms.Panel
$pnlTabLine.Location = New-Object System.Drawing.Point(0, 34)
$pnlTabLine.Size = New-Object System.Drawing.Size(1000, 2)
$pnlTabLine.BackColor = $colBorder
$pnlTabBar.Controls.Add($pnlTabLine)

# 4 Main Tab Content Containers
$tabSetup = New-Object System.Windows.Forms.Panel
$tabSetup.Location = New-Object System.Drawing.Point(20, 108)
$tabSetup.Size = New-Object System.Drawing.Size(1000, 492)
$tabSetup.BackColor = $colBg
Set-DoubleBuffered $tabSetup
$form.Controls.Add($tabSetup)

$tabPlay = New-Object System.Windows.Forms.Panel
$tabPlay.Location = New-Object System.Drawing.Point(20, 108)
$tabPlay.Size = New-Object System.Drawing.Size(1000, 492)
$tabPlay.BackColor = $colBg
$tabPlay.Visible = $false
Set-DoubleBuffered $tabPlay
$form.Controls.Add($tabPlay)

$tabAdv = New-Object System.Windows.Forms.Panel
$tabAdv.Location = New-Object System.Drawing.Point(20, 108)
$tabAdv.Size = New-Object System.Drawing.Size(1000, 492)
$tabAdv.BackColor = $colBg
$tabAdv.Visible = $false
Set-DoubleBuffered $tabAdv
$form.Controls.Add($tabAdv)

$tabMods = New-Object System.Windows.Forms.Panel
$tabMods.Location = New-Object System.Drawing.Point(20, 108)
$tabMods.Size = New-Object System.Drawing.Size(1000, 492)
$tabMods.BackColor = $colBg
$tabMods.Visible = $false
Set-DoubleBuffered $tabMods
$form.Controls.Add($tabMods)

$script:activeTab = "setup"

# ==============================================================================
# TAB 1: SETUP & REQUIREMENTS (Steps 1-3 + System Audit + Cross-Repo Saves)
# ==============================================================================

# STEP 1: Game Build & Release Version (Left Col Top)
$pnlBuild = New-Object System.Windows.Forms.Panel
$pnlBuild.Location = New-Object System.Drawing.Point(0, 4)
$pnlBuild.Size = New-Object System.Drawing.Size(492, 132)
$pnlBuild.BackColor = $colCard
$pnlBuild.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabSetup.Controls.Add($pnlBuild)

$lblBuildHeader = New-Object System.Windows.Forms.Label
$lblBuildHeader.UseMnemonic = $false
$lblBuildHeader.Text = "STEP 1: GAME BUILD & RELEASE VERSION"
$lblBuildHeader.Font = $fontSecTitle
$lblBuildHeader.ForeColor = $colAccent
$lblBuildHeader.Location = New-Object System.Drawing.Point(14, 8)
$lblBuildHeader.AutoSize = $true
$pnlBuild.Controls.Add($lblBuildHeader)

$lblBuildNormal = New-Object System.Windows.Forms.Label
$lblBuildNormal.UseMnemonic = $false
$lblBuildNormal.AutoEllipsis = $true
$lblBuildNormal.Location = New-Object System.Drawing.Point(14, 31)
$lblBuildNormal.Size = New-Object System.Drawing.Size(464, 20)
$lblBuildNormal.Font = $fontBtn
$pnlBuild.Controls.Add($lblBuildNormal)

$lblBuildDiag = New-Object System.Windows.Forms.Label
$lblBuildDiag.UseMnemonic = $false
$lblBuildDiag.AutoEllipsis = $true
$lblBuildDiag.Location = New-Object System.Drawing.Point(14, 54)
$lblBuildDiag.Size = New-Object System.Drawing.Size(464, 24)
$lblBuildDiag.Font = $fontSmall
$pnlBuild.Controls.Add($lblBuildDiag)

$btnVersions = New-Object System.Windows.Forms.Button
$btnVersions.UseMnemonic = $false
$btnVersions.Text = "Versions & Download..."
$btnVersions.Font = $fontBtn
$btnVersions.Location = New-Object System.Drawing.Point(14, 88)
$btnVersions.Size = New-Object System.Drawing.Size(188, 32)
$btnVersions.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnVersions.FlatAppearance.BorderColor = $colAccent
$btnVersions.BackColor = $colBtnBlue
$btnVersions.ForeColor = $colText
$btnVersions.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlBuild.Controls.Add($btnVersions)

$btnDiag = New-Object System.Windows.Forms.Button
$btnDiag.Text = "Diagnostics..."
$btnDiag.Font = $fontBtn
$btnDiag.Location = New-Object System.Drawing.Point(210, 88)
$btnDiag.Size = New-Object System.Drawing.Size(124, 32)
$btnDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnDiag.FlatAppearance.BorderColor = $colBorder
$btnDiag.BackColor = $colBtnSec
$btnDiag.ForeColor = $colText
$btnDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlBuild.Controls.Add($btnDiag)

$btnSetupCarry = New-Object System.Windows.Forms.Button
$btnSetupCarry.Text = "Carry Over..."
$btnSetupCarry.Font = $fontSmall
$btnSetupCarry.Location = New-Object System.Drawing.Point(342, 88)
$btnSetupCarry.Size = New-Object System.Drawing.Size(136, 32)
$btnSetupCarry.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSetupCarry.FlatAppearance.BorderColor = $colBorder
$btnSetupCarry.BackColor = $colBtnSec
$btnSetupCarry.ForeColor = $colText
$btnSetupCarry.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlBuild.Controls.Add($btnSetupCarry)

# STEP 2: Game Files Folder (Left Col Middle)
$pnlGame = New-Object System.Windows.Forms.Panel
$pnlGame.Location = New-Object System.Drawing.Point(0, 144)
$pnlGame.Size = New-Object System.Drawing.Size(492, 134)
$pnlGame.BackColor = $colCard
$pnlGame.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabSetup.Controls.Add($pnlGame)

$lblGameHeader = New-Object System.Windows.Forms.Label
$lblGameHeader.UseMnemonic = $false
$lblGameHeader.Text = "STEP 2: GTA VI GAME FILES FOLDER (REQUIRED)"
$lblGameHeader.Font = $fontSecTitle
$lblGameHeader.ForeColor = $colAccent
$lblGameHeader.Location = New-Object System.Drawing.Point(14, 8)
$lblGameHeader.AutoSize = $true
$pnlGame.Controls.Add($lblGameHeader)

$lblGameHint = New-Object System.Windows.Forms.Label
$lblGameHint.UseMnemonic = $false
$lblGameHint.Text = "Select your unpacked GTA VI folder containing game_scarlett_master.exe & data\ttdb\graphics\ttdb_graphics.ttpf."
$lblGameHint.Font = $fontSmall
$lblGameHint.ForeColor = $colMuted
$lblGameHint.Location = New-Object System.Drawing.Point(14, 27)
$lblGameHint.Size = New-Object System.Drawing.Size(464, 32)
$pnlGame.Controls.Add($lblGameHint)

$txtGameDir = New-Object System.Windows.Forms.TextBox
$txtGameDir.Location = New-Object System.Drawing.Point(14, 62)
$txtGameDir.Size = New-Object System.Drawing.Size(338, 25)
$txtGameDir.Font = $fontBody
$txtGameDir.BackColor = $colInputBg
$txtGameDir.ForeColor = $colText
$txtGameDir.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$txtGameDir.Text = $initialDir
$pnlGame.Controls.Add($txtGameDir)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = "Browse Folder..."
$btnBrowse.Font = $fontBtn
$btnBrowse.Location = New-Object System.Drawing.Point(360, 60)
$btnBrowse.Size = New-Object System.Drawing.Size(118, 28)
$btnBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnBrowse.FlatAppearance.BorderColor = $colAccent
$btnBrowse.BackColor = $colBtnBlue
$btnBrowse.ForeColor = $colText
$btnBrowse.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlGame.Controls.Add($btnBrowse)

$lblGameStatus = New-Object System.Windows.Forms.Label
$lblGameStatus.UseMnemonic = $false
$lblGameStatus.Location = New-Object System.Drawing.Point(14, 94)
$lblGameStatus.Size = New-Object System.Drawing.Size(464, 34)
$lblGameStatus.Font = $fontSmall
$pnlGame.Controls.Add($lblGameStatus)

# STEP 3: Runtime DLLs Card (Left Col Bottom)
$pnlDlls = New-Object System.Windows.Forms.Panel
$pnlDlls.Location = New-Object System.Drawing.Point(0, 286)
$pnlDlls.Size = New-Object System.Drawing.Size(492, 148)
$pnlDlls.BackColor = $colCard
$pnlDlls.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabSetup.Controls.Add($pnlDlls)

$lblDllHeader = New-Object System.Windows.Forms.Label
$lblDllHeader.UseMnemonic = $false
$lblDllHeader.Text = "STEP 3: RUNTIME DLLs (AGILITY SDK, DXC, DLSS / FSR)"
$lblDllHeader.Font = $fontSecTitle
$lblDllHeader.ForeColor = $colAccent
$lblDllHeader.Location = New-Object System.Drawing.Point(14, 8)
$lblDllHeader.AutoSize = $true
$pnlDlls.Controls.Add($lblDllHeader)

$lblDllSummary = New-Object System.Windows.Forms.Label
$lblDllSummary.UseMnemonic = $false
$lblDllSummary.Location = New-Object System.Drawing.Point(14, 30)
$lblDllSummary.Size = New-Object System.Drawing.Size(464, 62)
$lblDllSummary.Font = $fontSmall
$pnlDlls.Controls.Add($lblDllSummary)

$btnCheckDlls = New-Object System.Windows.Forms.Button
$btnCheckDlls.Text = "Check Again"
$btnCheckDlls.Font = $fontBtn
$btnCheckDlls.Location = New-Object System.Drawing.Point(14, 102)
$btnCheckDlls.Size = New-Object System.Drawing.Size(116, 32)
$btnCheckDlls.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnCheckDlls.FlatAppearance.BorderColor = $colBorder
$btnCheckDlls.BackColor = $colBtnSec
$btnCheckDlls.ForeColor = $colText
$btnCheckDlls.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlDlls.Controls.Add($btnCheckDlls)

$btnGetDlls = New-Object System.Windows.Forms.Button
$btnGetDlls.Text = "Download / Manage DLLs..."
$btnGetDlls.Font = $fontBtn
$btnGetDlls.Location = New-Object System.Drawing.Point(138, 102)
$btnGetDlls.Size = New-Object System.Drawing.Size(192, 32)
$btnGetDlls.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnGetDlls.FlatAppearance.BorderColor = $colAccent
$btnGetDlls.BackColor = $colBtnBlue
$btnGetDlls.ForeColor = $colText
$btnGetDlls.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlDlls.Controls.Add($btnGetDlls)

$btnOpenBinMain = New-Object System.Windows.Forms.Button
$btnOpenBinMain.Text = "Open bin\ Folder"
$btnOpenBinMain.Font = $fontSmall
$btnOpenBinMain.Location = New-Object System.Drawing.Point(338, 102)
$btnOpenBinMain.Size = New-Object System.Drawing.Size(140, 32)
$btnOpenBinMain.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnOpenBinMain.FlatAppearance.BorderColor = $colBorder
$btnOpenBinMain.BackColor = $colBtnSec
$btnOpenBinMain.ForeColor = $colText
$btnOpenBinMain.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlDlls.Controls.Add($btnOpenBinMain)

# SYSTEM READINESS & PERFORMANCE BOOSTS (Right Col Top)
$pnlSys = New-Object System.Windows.Forms.Panel
$pnlSys.Location = New-Object System.Drawing.Point(508, 4)
$pnlSys.Size = New-Object System.Drawing.Size(492, 302)
$pnlSys.BackColor = $colCard
$pnlSys.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabSetup.Controls.Add($pnlSys)

$lblSysHdr = New-Object System.Windows.Forms.Label
$lblSysHdr.UseMnemonic = $false
$lblSysHdr.Text = "SYSTEM REQUIREMENTS & PERFORMANCE CHECKS"
$lblSysHdr.Font = $fontSecTitle
$lblSysHdr.ForeColor = $colAccent
$lblSysHdr.Location = New-Object System.Drawing.Point(14, 8)
$lblSysHdr.AutoSize = $true
$pnlSys.Controls.Add($lblSysHdr)

$lblSysReq = New-Object System.Windows.Forms.Label
$lblSysReq.UseMnemonic = $false
$lblSysReq.AutoEllipsis = $true
$lblSysReq.Location = New-Object System.Drawing.Point(14, 28)
$lblSysReq.Size = New-Object System.Drawing.Size(464, 18)
$lblSysReq.Font = $fontCardTag
$pnlSys.Controls.Add($lblSysReq)

$lblSysPerf = New-Object System.Windows.Forms.Label
$lblSysPerf.UseMnemonic = $false
$lblSysPerf.AutoEllipsis = $true
$lblSysPerf.Location = New-Object System.Drawing.Point(14, 48)
$lblSysPerf.Size = New-Object System.Drawing.Size(464, 18)
$lblSysPerf.Font = $fontSmall
$pnlSys.Controls.Add($lblSysPerf)

$pnlSysList = New-Object System.Windows.Forms.Panel
$pnlSysList.Location = New-Object System.Drawing.Point(12, 70)
$pnlSysList.Size = New-Object System.Drawing.Size(468, 184)
$pnlSysList.BackColor = $colInputBg
$pnlSysList.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlSysList.AutoScroll = $true
$pnlSysList.HorizontalScroll.Enabled = $false
$pnlSysList.HorizontalScroll.Visible = $false
Set-DoubleBuffered $pnlSysList
$pnlSys.Controls.Add($pnlSysList)

$btnSysCheck = New-Object System.Windows.Forms.Button
$btnSysCheck.UseMnemonic = $false
$btnSysCheck.Text = "System Check & 1-Click Fixes..."
$btnSysCheck.Font = $fontBtn
$btnSysCheck.Location = New-Object System.Drawing.Point(14, 262)
$btnSysCheck.Size = New-Object System.Drawing.Size(218, 30)
$btnSysCheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSysCheck.FlatAppearance.BorderColor = $colBorder
$btnSysCheck.BackColor = $colBtnSec
$btnSysCheck.ForeColor = $colText
$btnSysCheck.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlSys.Controls.Add($btnSysCheck)

$btnSysNvQuick = New-Object System.Windows.Forms.Button
$btnSysNvQuick.Text = "Fix NVIDIA Heap"
$btnSysNvQuick.Font = $fontSmall
$btnSysNvQuick.Location = New-Object System.Drawing.Point(240, 262)
$btnSysNvQuick.Size = New-Object System.Drawing.Size(134, 30)
$btnSysNvQuick.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSysNvQuick.FlatAppearance.BorderColor = $colBorder
$btnSysNvQuick.BackColor = $colBtnSec
$btnSysNvQuick.ForeColor = $colText
$btnSysNvQuick.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlSys.Controls.Add($btnSysNvQuick)

$btnSysRefreshInline = New-Object System.Windows.Forms.Button
$btnSysRefreshInline.Text = "Refresh"
$btnSysRefreshInline.Font = $fontSmall
$btnSysRefreshInline.Location = New-Object System.Drawing.Point(382, 262)
$btnSysRefreshInline.Size = New-Object System.Drawing.Size(96, 30)
$btnSysRefreshInline.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSysRefreshInline.FlatAppearance.BorderColor = $colBorder
$btnSysRefreshInline.BackColor = $colBtnSec
$btnSysRefreshInline.ForeColor = $colText
$btnSysRefreshInline.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlSys.Controls.Add($btnSysRefreshInline)

# CROSS-REPO SAVE MIGRATION CARD (Right Col Bottom)
$pnlMig = New-Object System.Windows.Forms.Panel
$pnlMig.Location = New-Object System.Drawing.Point(508, 314)
$pnlMig.Size = New-Object System.Drawing.Size(492, 120)
$pnlMig.BackColor = $colCard
$pnlMig.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabSetup.Controls.Add($pnlMig)

$lblMigHdr = New-Object System.Windows.Forms.Label
$lblMigHdr.UseMnemonic = $false
$lblMigHdr.Text = "PORTING SAVES FROM ANOTHER LAUNCHER OR REPO?"
$lblMigHdr.Font = $fontSecTitle
$lblMigHdr.ForeColor = $colAccent
$lblMigHdr.Location = New-Object System.Drawing.Point(14, 8)
$lblMigHdr.AutoSize = $true
$pnlMig.Controls.Add($lblMigHdr)

$lblMigDesc = New-Object System.Windows.Forms.Label
$lblMigDesc.UseMnemonic = $false
$lblMigDesc.Text = "Auto-checks ButterCreme, LARP, Victory, ReVictory, Darner, VictoryX, Leonida, Whiskey & subfolders for existing GTA VI saves."
$lblMigDesc.Font = $fontSmall
$lblMigDesc.ForeColor = $colMuted
$lblMigDesc.Location = New-Object System.Drawing.Point(14, 28)
$lblMigDesc.Size = New-Object System.Drawing.Size(464, 32)
$pnlMig.Controls.Add($lblMigDesc)

$lblMigStatus = New-Object System.Windows.Forms.Label
$lblMigStatus.UseMnemonic = $false
$lblMigStatus.AutoEllipsis = $true
$lblMigStatus.Text = "Saves live in .\data\7952987A\saves\ (auto-backed up on launch)."
$lblMigStatus.Font = $fontSmall
$lblMigStatus.ForeColor = $colText
$lblMigStatus.Location = New-Object System.Drawing.Point(14, 62)
$lblMigStatus.Size = New-Object System.Drawing.Size(464, 18)
$pnlMig.Controls.Add($lblMigStatus)

$btnMigImport = New-Object System.Windows.Forms.Button
$btnMigImport.Text = "Import Saves / Carry Over..."
$btnMigImport.Font = $fontBtn
$btnMigImport.Location = New-Object System.Drawing.Point(14, 84)
$btnMigImport.Size = New-Object System.Drawing.Size(222, 28)
$btnMigImport.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnMigImport.FlatAppearance.BorderColor = $colAccent
$btnMigImport.BackColor = $colBtnBlue
$btnMigImport.ForeColor = $colText
$btnMigImport.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlMig.Controls.Add($btnMigImport)

$btnMigSaves = New-Object System.Windows.Forms.Button
$btnMigSaves.Text = "Open Save Manager..."
$btnMigSaves.Font = $fontSmall
$btnMigSaves.Location = New-Object System.Drawing.Point(244, 84)
$btnMigSaves.Size = New-Object System.Drawing.Size(172, 28)
$btnMigSaves.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnMigSaves.FlatAppearance.BorderColor = $colBorder
$btnMigSaves.BackColor = $colBtnSec
$btnMigSaves.ForeColor = $colText
$btnMigSaves.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlMig.Controls.Add($btnMigSaves)

# BOTTOM SETUP ROUTING STRIP (Bypass Checkbox + Continue to Play CTA)
$pnlSetupFoot = New-Object System.Windows.Forms.Panel
$pnlSetupFoot.Location = New-Object System.Drawing.Point(0, 444)
$pnlSetupFoot.Size = New-Object System.Drawing.Size(1000, 44)
$pnlSetupFoot.BackColor = $colCard
$pnlSetupFoot.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabSetup.Controls.Add($pnlSetupFoot)

$chkBypassSetup = New-Object System.Windows.Forms.CheckBox
$chkBypassSetup.UseMnemonic = $false
$chkBypassSetup.Text = "Always open directly to Play & Settings (bypass Setup check on startup)"
$chkBypassSetup.Font = $fontBody
$chkBypassSetup.ForeColor = $colText
$chkBypassSetup.Location = New-Object System.Drawing.Point(14, 12)
$chkBypassSetup.AutoSize = $true
$chkBypassSetup.Checked = [bool]$prefs.bypassSetupTab
$pnlSetupFoot.Controls.Add($chkBypassSetup)

$lblSetupReadyMsg = New-Object System.Windows.Forms.Label
$lblSetupReadyMsg.UseMnemonic = $false
$lblSetupReadyMsg.AutoEllipsis = $true
$lblSetupReadyMsg.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblSetupReadyMsg.Location = New-Object System.Drawing.Point(476, 12)
$lblSetupReadyMsg.Size = New-Object System.Drawing.Size(306, 20)
$lblSetupReadyMsg.Font = $fontSmall
$lblSetupReadyMsg.ForeColor = $colMuted
$pnlSetupFoot.Controls.Add($lblSetupReadyMsg)

$btnGoPlay = New-Object System.Windows.Forms.Button
$btnGoPlay.UseMnemonic = $false
$btnGoPlay.Text = "Continue to Play & Settings ->"
$btnGoPlay.Font = $fontBtn
$btnGoPlay.Location = New-Object System.Drawing.Point(790, 7)
$btnGoPlay.Size = New-Object System.Drawing.Size(198, 29)
$btnGoPlay.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnGoPlay.FlatAppearance.BorderColor = $colAccent
$btnGoPlay.BackColor = $colBtnBlue
$btnGoPlay.ForeColor = $colText
$btnGoPlay.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlSetupFoot.Controls.Add($btnGoPlay)

# ==============================================================================
# TAB 2: PLAY & SETTINGS (Single-File Scrollable Preset List + Shaders + Options)
# ==============================================================================
$lblPresetHeader = New-Object System.Windows.Forms.Label
$lblPresetHeader.UseMnemonic = $false
$lblPresetHeader.Text = "GRAPHICS & PERFORMANCE PRESET"
$lblPresetHeader.Font = $fontSecTitle
$lblPresetHeader.ForeColor = $colAccent
$lblPresetHeader.Location = New-Object System.Drawing.Point(0, 4)
$lblPresetHeader.AutoSize = $true
$tabPlay.Controls.Add($lblPresetHeader)

$lblPresetScrollHint = New-Object System.Windows.Forms.Label
$lblPresetScrollHint.UseMnemonic = $false
$lblPresetScrollHint.Text = "Scroll: User-Defined first, then lowest to highest VRAM / graphics (8 presets)"
$lblPresetScrollHint.Font = $fontSmall
$lblPresetScrollHint.ForeColor = $colMuted
$lblPresetScrollHint.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblPresetScrollHint.Location = New-Object System.Drawing.Point(400, 5)
$lblPresetScrollHint.Size = New-Object System.Drawing.Size(600, 16)
$tabPlay.Controls.Add($lblPresetScrollHint)

$savedSettingsIniPath = Join-Path $rootDir "data\7952987A\settings.ini"
$ingameDesc = if (Test-Path -LiteralPath $savedSettingsIniPath -PathType Leaf) {
    "Uses your saved F10 settings & console profile (settings.ini found). Edit before boot in Tab 3 or live in F10."
} else {
    "Starts with every F10 option unlocked - edit settings before boot in Tab 3 or press F10 in-game (all choices persist)."
}

# Ordered: User-Defined first, then strictly lowest -> highest baseline VRAM / graphics tier
$presetDefs = @(
    [PSCustomObject]@{
        Id    = "ingame"
        Title = "User-Defined (In-Game Menu Selections)"
        Tag   = "USER-DEFINED  |  UNLOCKED F10 MENU  |  EDIT PRE-BOOT IN TAB 3 OR IN-GAME F10"
        Desc  = $ingameDesc
    },
    [PSCustomObject]@{
        Id    = "uma"
        Title = "UMA Auto Mode (APU / Handheld ONLY)"
        Tag   = "APU/HANDHELD ONLY  |  SERIES S 720p  |  REDUCED RT + RT MIN-MEM"
        Desc  = "APU/Handheld ONLY (Strix Halo, ROG Ally, Legion Go) - not for discrete GPUs (use Standard Series S or Max FPS on 8 GB discrete GPUs). Enables UMA path, Reduced RT & Texture Drop 1."
    },
    [PSCustomObject]@{
        Id    = "maxfps"
        Title = "Max FPS"
        Tag   = "SERIES S  |  720p ULTRA-PERF (0.333x)  |  144 FPS CAP"
        Desc  = "Lighter Series S RT/GI/shadow budgets at 1280x720 with 0.333x DLSS/FSR upscaling and Reflex off. Built for maximum framerate."
    },
    [PSCustomObject]@{
        Id    = "seriess"
        Title = "Standard Series S"
        Tag   = "SERIES S  |  1080p CONSOLE PROFILE  |  AUTO DLSS / FSR"
        Desc  = "Standard Xbox Series S profile with lighter RT/GI/shadow budgets and unlocked upscaler defaults. Great for 8-10 GB GPUs."
    },
    [PSCustomObject]@{
        Id    = "balanced"
        Title = "Balanced (1440p)"
        Tag   = "SERIES X  |  1440p BALANCED (0.58x DLSS/FSR)  |  60 FPS CAP"
        Desc  = "Series X visuals at 2560x1440 with 0.58x Balanced DLSS/FSR upscaling and a smooth 60 FPS cap."
    },
    [PSCustomObject]@{
        Id    = "seriesx"
        Title = "Standard Series X"
        Tag   = "SERIES X  |  STANDARD CONSOLE PROFILE  |  AUTO DLSS / FSR"
        Desc  = "Standard Xbox Series X visual profile & default resolution with automatic DLSS/FSR upscaling. Recommended 12 GB+ baseline."
    },
    [PSCustomObject]@{
        Id    = "ps5pro"
        Title = "PS5 Pro Look (50-Option Profile)"
        Tag   = "SERIES X  |  CURATED 50-OPTION QUALITY  |  4K QUALITY (AUTO 1440p ON 8 GB)"
        Desc  = "Curated 50-option PS5 Pro profile (4K Quality on 10+ GB GPUs, auto 1440p + Tex Drop 1 on 8 GB GPUs) with unlocked F10 scale."
    },
    [PSCustomObject]@{
        Id    = "maxsettings"
        Title = "PC Max Settings (1440p -> 4K)"
        Tag   = "SERIES X  |  2560x1440 -> 4K (0.667x QUALITY)  |  FULL RT & ULTRA"
        Desc  = "Renders internally at 2560x1440 and upscales to 4K (3840x2160) via DLSS/FSR Quality with Full Ray Tracing & Ultra Everything."
    }
)

$pnlPresets = New-Object System.Windows.Forms.Panel
$pnlPresets.Location = New-Object System.Drawing.Point(0, 24)
$pnlPresets.Size = New-Object System.Drawing.Size(1000, 271)
$pnlPresets.BackColor = $colBg
$pnlPresets.BorderStyle = [System.Windows.Forms.BorderStyle]::None
$pnlPresets.AutoScroll = $true
$pnlPresets.HorizontalScroll.Maximum = 0
$pnlPresets.HorizontalScroll.Enabled = $false
$pnlPresets.HorizontalScroll.Visible = $false
$pnlPresets.AutoScrollMargin = New-Object System.Drawing.Size(0, 0)
Set-DoubleBuffered $pnlPresets
$tabPlay.Controls.Add($pnlPresets)

$onPresetsWheel = {
    param($s, $e)
    try {
        if ($e -is [System.Windows.Forms.HandledMouseEventArgs]) { $e.Handled = $true }
        $step = -([int]($e.Delta / 120) * 69)
        $maxV = [Math]::Max(0, $pnlPresets.VerticalScroll.Maximum - $pnlPresets.VerticalScroll.LargeChange + 1)
        $nextV = [Math]::Max(0, [Math]::Min($maxV, $pnlPresets.VerticalScroll.Value + $step))
        $pnlPresets.AutoScrollPosition = New-Object System.Drawing.Point(0, $nextV)
    } catch {}
}
$pnlPresets.Add_MouseWheel($onPresetsWheel)

$script:selectedPreset = $prefs.preset
$script:selectedPipelineMode = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
$script:cardMap = @{}

$sbW = [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
$presetCardW = [Math]::Max(600, (1000 - $sbW - 9))
$presetCardH = 64
$presetRowPitch = 69

for ($pi = 0; $pi -lt $presetDefs.Count; $pi++) {
    $pDef = $presetDefs[$pi]
    $cy = $pi * $presetRowPitch

    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point(0, $cy)
    $card.Size = New-Object System.Drawing.Size($presetCardW, $presetCardH)
    $card.BackColor = $colCard
    $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $card.Cursor = [System.Windows.Forms.Cursors]::Hand
    $card.Tag = $pDef.Id
    Set-DoubleBuffered $card
    $card.Add_MouseWheel($onPresetsWheel)

    $rb = New-Object System.Windows.Forms.RadioButton
    $rb.Location = New-Object System.Drawing.Point(14, 22)
    $rb.Size = New-Object System.Drawing.Size(20, 20)
    $rb.Text = ""
    $rb.TabStop = $true
    $rb.Tag = $pDef.Id
    $rb.Add_MouseWheel($onPresetsWheel)
    $card.Controls.Add($rb)

    $vramW = 158
    $tLbl = New-Object System.Windows.Forms.Label
    $tLbl.UseMnemonic = $false
    $tLbl.AutoEllipsis = $true
    $tLbl.Text = $pDef.Title
    $tLbl.Font = $fontCardTit
    $tLbl.ForeColor = $colText
    $tLbl.Location = New-Object System.Drawing.Point(40, 5)
    $tLbl.Size = New-Object System.Drawing.Size(($presetCardW - 40 - $vramW - 22), 20)
    $tLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tLbl.Tag = $pDef.Id
    $tLbl.Add_MouseWheel($onPresetsWheel)
    $card.Controls.Add($tLbl)

    $vramLbl = New-Object System.Windows.Forms.Label
    $vramLbl.UseMnemonic = $false
    $vramLbl.Text = ""
    $vramLbl.Font = $fontCardTag
    $vramLbl.ForeColor = $colMuted
    $vramLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $vramLbl.Location = New-Object System.Drawing.Point(($presetCardW - $vramW - 14), 7)
    $vramLbl.Size = New-Object System.Drawing.Size($vramW, 18)
    $vramLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $vramLbl.Tag = $pDef.Id
    $vramLbl.Add_MouseWheel($onPresetsWheel)
    $card.Controls.Add($vramLbl)

    $tagLbl = New-Object System.Windows.Forms.Label
    $tagLbl.UseMnemonic = $false
    $tagLbl.AutoEllipsis = $true
    $tagLbl.Text = $pDef.Tag
    $tagLbl.Font = $fontCardTag
    $tagLbl.ForeColor = $colAccent
    $tagLbl.Location = New-Object System.Drawing.Point(40, 26)
    $tagLbl.Size = New-Object System.Drawing.Size(($presetCardW - 54), 16)
    $tagLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tagLbl.Tag = $pDef.Id
    $tagLbl.Add_MouseWheel($onPresetsWheel)
    $card.Controls.Add($tagLbl)

    $dLbl = New-Object System.Windows.Forms.Label
    $dLbl.UseMnemonic = $false
    $dLbl.AutoEllipsis = $true
    $dLbl.Text = $pDef.Desc
    $dLbl.Font = $fontSmall
    $dLbl.ForeColor = $colMuted
    $dLbl.Location = New-Object System.Drawing.Point(40, 43)
    $dLbl.Size = New-Object System.Drawing.Size(($presetCardW - 54), 16)
    $dLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dLbl.Tag = $pDef.Id
    $dLbl.Add_MouseWheel($onPresetsWheel)
    $card.Controls.Add($dLbl)

    $pnlPresets.Controls.Add($card)
    $script:cardMap[$pDef.Id] = [PSCustomObject]@{ Panel = $card; Radio = $rb; Title = $tLbl; Tag = $tagLbl; Vram = $vramLbl }
}

# SHADER PIPELINE COMPILATION CARD
$pnlPipe = New-Object System.Windows.Forms.Panel
$pnlPipe.Location = New-Object System.Drawing.Point(0, 302)
$pnlPipe.Size = New-Object System.Drawing.Size(1000, 102)
$pnlPipe.BackColor = $colCard
$pnlPipe.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabPlay.Controls.Add($pnlPipe)

$lblPipeHeader = New-Object System.Windows.Forms.Label
$lblPipeHeader.UseMnemonic = $false
$lblPipeHeader.Text = "SHADER PIPELINE COMPILATION"
$lblPipeHeader.Font = $fontSecTitle
$lblPipeHeader.ForeColor = $colAccent
$lblPipeHeader.Location = New-Object System.Drawing.Point(14, 8)
$lblPipeHeader.AutoSize = $true
$pnlPipe.Controls.Add($lblPipeHeader)

$btnPrecompile = New-Object System.Windows.Forms.Button
$btnPrecompile.Text = "Precompile Shaders..."
$btnPrecompile.Font = $fontSmall
$btnPrecompile.Location = New-Object System.Drawing.Point(796, 5)
$btnPrecompile.Size = New-Object System.Drawing.Size(190, 24)
$btnPrecompile.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnPrecompile.FlatAppearance.BorderColor = $colAccent
$btnPrecompile.BackColor = $colBtnBlue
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
        X     = 508
        Title = "Fast Mode"
        Desc  = "Boots much faster, but will stutter as shaders are compiled in-game."
    }
)
$script:pipeMap = @{}
foreach ($pm in $pipeDefs) {
    $sub = New-Object System.Windows.Forms.Panel
    $sub.Location = New-Object System.Drawing.Point($pm.X, 32)
    $sub.Size = New-Object System.Drawing.Size(478, 60)
    $sub.BackColor = $colInputBg
    $sub.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $sub.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sub.Tag = $pm.Id

    $prb = New-Object System.Windows.Forms.RadioButton
    $prb.Location = New-Object System.Drawing.Point(12, 9)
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
    $pt.Location = New-Object System.Drawing.Point(34, 6)
    $pt.Size = New-Object System.Drawing.Size(434, 19)
    $pt.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pt.Tag = $pm.Id
    $sub.Controls.Add($pt)

    $pd = New-Object System.Windows.Forms.Label
    $pd.UseMnemonic = $false
    $pd.Text = $pm.Desc
    $pd.Font = $fontSmall
    $pd.ForeColor = $colMuted
    $pd.Location = New-Object System.Drawing.Point(34, 26)
    $pd.Size = New-Object System.Drawing.Size(434, 30)
    $pd.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pd.Tag = $pm.Id
    $sub.Controls.Add($pd)

    $pnlPipe.Controls.Add($sub)
    $script:pipeMap[$pm.Id] = [PSCustomObject]@{ Panel = $sub; Radio = $prb; Title = $pt; Desc = $pd }
}

# QUICK LAUNCH OPTIONS ROW (Tab 2 Bottom)
$pnlOpts = New-Object System.Windows.Forms.Panel
$pnlOpts.Location = New-Object System.Drawing.Point(0, 412)
$pnlOpts.Size = New-Object System.Drawing.Size(1000, 76)
$pnlOpts.BackColor = $colCard
$pnlOpts.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabPlay.Controls.Add($pnlOpts)

$chkOverlay = New-Object System.Windows.Forms.CheckBox
$chkOverlay.UseMnemonic = $false
$chkOverlay.Text = "Show Performance Overlay (F9)"
$chkOverlay.Font = $fontBody
$chkOverlay.ForeColor = $colText
$chkOverlay.Location = New-Object System.Drawing.Point(14, 10)
$chkOverlay.AutoSize = $true
$chkOverlay.Checked = $prefs.perfOverlay
$pnlOpts.Controls.Add($chkOverlay)

$chkHighPerf = New-Object System.Windows.Forms.CheckBox
$chkHighPerf.UseMnemonic = $false
$chkHighPerf.Text = "Auto-force High-Performance GPU (laptops)"
$chkHighPerf.Font = $fontBody
$chkHighPerf.ForeColor = $colText
$chkHighPerf.Location = New-Object System.Drawing.Point(276, 10)
$chkHighPerf.AutoSize = $true
$chkHighPerf.Checked = $prefs.setHighPerfGpu
$pnlOpts.Controls.Add($chkHighPerf)

$chkAutoMinPlay = New-Object System.Windows.Forms.CheckBox
$chkAutoMinPlay.UseMnemonic = $false
$chkAutoMinPlay.Text = "Auto-minimize launcher while game runs"
$chkAutoMinPlay.Font = $fontBody
$chkAutoMinPlay.ForeColor = $colText
$chkAutoMinPlay.Location = New-Object System.Drawing.Point(626, 10)
$chkAutoMinPlay.AutoSize = $true
$chkAutoMinPlay.Checked = [bool]$prefs.autoMinimize
$pnlOpts.Controls.Add($chkAutoMinPlay)

$lblNvStatus = New-Object System.Windows.Forms.Label
$lblNvStatus.UseMnemonic = $false
$lblNvStatus.AutoEllipsis = $true
$lblNvStatus.Location = New-Object System.Drawing.Point(14, 44)
$lblNvStatus.Size = New-Object System.Drawing.Size(212, 20)
$lblNvStatus.Font = $fontSmall
$pnlOpts.Controls.Add($lblNvStatus)

$btnNvFix = New-Object System.Windows.Forms.Button
$btnNvFix.Text = "Fix NVIDIA Heap"
$btnNvFix.Font = $fontSmall
$btnNvFix.Location = New-Object System.Drawing.Point(232, 40)
$btnNvFix.Size = New-Object System.Drawing.Size(120, 26)
$btnNvFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnNvFix.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnNvFix)

$btnPerfBoostsPlay = New-Object System.Windows.Forms.Button
$btnPerfBoostsPlay.UseMnemonic = $false
$btnPerfBoostsPlay.Text = "Performance Boosts..."
$btnPerfBoostsPlay.Font = $fontSmall
$btnPerfBoostsPlay.Location = New-Object System.Drawing.Point(358, 40)
$btnPerfBoostsPlay.Size = New-Object System.Drawing.Size(170, 26)
$btnPerfBoostsPlay.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnPerfBoostsPlay.FlatAppearance.BorderColor = $colBorder
$btnPerfBoostsPlay.BackColor = $colBtnSec
$btnPerfBoostsPlay.ForeColor = $colText
$btnPerfBoostsPlay.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnPerfBoostsPlay)

$btnAdvanced = New-Object System.Windows.Forms.Button
$btnAdvanced.UseMnemonic = $false
$btnAdvanced.Text = "Edit In-Game Settings ->"
$btnAdvanced.Font = $fontSmall
$btnAdvanced.Location = New-Object System.Drawing.Point(534, 40)
$btnAdvanced.Size = New-Object System.Drawing.Size(176, 26)
$btnAdvanced.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvanced.FlatAppearance.BorderColor = $colAccent
$btnAdvanced.BackColor = $colBtnBlue
$btnAdvanced.ForeColor = $colText
$btnAdvanced.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnAdvanced)

$btnDesktop = New-Object System.Windows.Forms.Button
$btnDesktop.Text = "Desktop Shortcut"
$btnDesktop.Font = $fontSmall
$btnDesktop.Location = New-Object System.Drawing.Point(716, 40)
$btnDesktop.Size = New-Object System.Drawing.Size(136, 26)
$btnDesktop.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnDesktop.FlatAppearance.BorderColor = $colBorder
$btnDesktop.BackColor = $colBtnSec
$btnDesktop.ForeColor = $colText
$btnDesktop.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnDesktop)

$btnOpenRoot = New-Object System.Windows.Forms.Button
$btnOpenRoot.Text = "Open Folder"
$btnOpenRoot.Font = $fontSmall
$btnOpenRoot.Location = New-Object System.Drawing.Point(858, 40)
$btnOpenRoot.Size = New-Object System.Drawing.Size(128, 26)
$btnOpenRoot.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnOpenRoot.FlatAppearance.BorderColor = $colBorder
$btnOpenRoot.BackColor = $colBtnSec
$btnOpenRoot.ForeColor = $colText
$btnOpenRoot.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnOpenRoot)

# ==============================================================================
# TAB 3: ADVANCED & PRE-BOOT IN-GAME MENU SETTINGS (settings.ini + Overrides)
# ==============================================================================
$pnlInGame = New-Object System.Windows.Forms.Panel
$pnlInGame.Location = New-Object System.Drawing.Point(0, 4)
$pnlInGame.Size = New-Object System.Drawing.Size(556, 484)
$pnlInGame.BackColor = $colCard
$pnlInGame.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
Set-DoubleBuffered $pnlInGame
$tabAdv.Controls.Add($pnlInGame)

$lblInGameHdr = New-Object System.Windows.Forms.Label
$lblInGameHdr.UseMnemonic = $false
$lblInGameHdr.Text = "IN-GAME MENU SETTINGS (PRE-BOOT F10 / settings.ini)"
$lblInGameHdr.Font = $fontSecTitle
$lblInGameHdr.ForeColor = $colAccent
$lblInGameHdr.Location = New-Object System.Drawing.Point(14, 8)
$lblInGameHdr.AutoSize = $true
$pnlInGame.Controls.Add($lblInGameHdr)

$lblIniStatus = New-Object System.Windows.Forms.Label
$lblIniStatus.UseMnemonic = $false
$lblIniStatus.AutoEllipsis = $true
$lblIniStatus.Location = New-Object System.Drawing.Point(14, 27)
$lblIniStatus.Size = New-Object System.Drawing.Size(436, 16)
$lblIniStatus.Font = $fontSmall
$lblIniStatus.ForeColor = $colMuted
$pnlInGame.Controls.Add($lblIniStatus)

$btnIniReload = New-Object System.Windows.Forms.Button
$btnIniReload.Text = "Reload"
$btnIniReload.Font = $fontSmall
$btnIniReload.Location = New-Object System.Drawing.Point(460, 8)
$btnIniReload.Size = New-Object System.Drawing.Size(84, 26)
$btnIniReload.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnIniReload.FlatAppearance.BorderColor = $colBorder
$btnIniReload.BackColor = $colBtnSec
$btnIniReload.ForeColor = $colText
$btnIniReload.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlInGame.Controls.Add($btnIniReload)

$pnlInGameScroll = New-Object System.Windows.Forms.Panel
$pnlInGameScroll.Location = New-Object System.Drawing.Point(10, 48)
$pnlInGameScroll.Size = New-Object System.Drawing.Size(536, 386)
$pnlInGameScroll.BackColor = $colBg
$pnlInGameScroll.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlInGameScroll.AutoScroll = $true
$pnlInGameScroll.HorizontalScroll.Enabled = $false
$pnlInGameScroll.HorizontalScroll.Visible = $false
Set-DoubleBuffered $pnlInGameScroll
$pnlInGame.Controls.Add($pnlInGameScroll)

$onInGameWheel = {
    param($s, $e)
    try {
        if ($s -is [System.Windows.Forms.ComboBox] -and $s.DroppedDown) { return }
        $step = -([int]($e.Delta / 120) * 44)
        $maxV = [Math]::Max(0, $pnlInGameScroll.VerticalScroll.Maximum - $pnlInGameScroll.VerticalScroll.LargeChange + 1)
        $nextV = [Math]::Max(0, [Math]::Min($maxV, $pnlInGameScroll.VerticalScroll.Value + $step))
        $pnlInGameScroll.AutoScrollPosition = New-Object System.Drawing.Point(0, $nextV)
    } catch {}
}
$pnlInGameScroll.Add_MouseWheel($onInGameWheel)

$script:advToolTip = New-Object System.Windows.Forms.ToolTip
$script:advToolTip.AutoPopDelay = 12000

# Full pre-boot F10 settings catalog (exact Rust settings.ini [picture]/[untested] & menu_style.ini keys)
$inGameSections = @(
    [PSCustomObject]@{
        Title = "CONSOLE & DISPLAY"
        Items = @(
            @{ Store = "menu";    Key = "console";       Label = "Console Profile";  Default = "series-x";   Opts = @("series-x", "series-s") },
            @{ Store = "menu";    Key = "display_mode";  Label = "Display Mode";     Default = "windowed";   Opts = @("windowed", "borderless") },
            @{ Store = "picture"; Key = "resolution";    Label = "Resolution";       Default = "default";    Opts = @("default", "1280x720", "1280x800", "1664x936", "1680x1050", "1920x1080", "1920x1200", "2560x1440", "2560x1600", "2880x1800", "3440x1440", "3840x2160", "3840x2400") },
            @{ Store = "picture"; Key = "monitor";       Label = "Monitor";          Default = "default";    Opts = @("default", "primary", "1", "2", "3", "4") },
            @{ Store = "picture"; Key = "hdr";           Label = "HDR Output";       Default = "default";    Opts = @("default", "off", "on") },
            @{ Store = "picture"; Key = "hdr_tonemap";   Label = "HDR Tonemap";      Default = "default";    Opts = @("default", "off", "game", "renodrt", "aces", "dice", "reinhard") }
        )
    },
    [PSCustomObject]@{
        Title = "UPSCALING, FRAMES & LATENCY"
        Items = @(
            @{ Store = "picture"; Key = "upscaler";            Label = "Upscaler";        Default = "default"; Opts = @("default", "off", "dlss", "fsr", "xess", "dlss-rr", "dittosr") },
            @{ Store = "picture"; Key = "upscaler_mode";       Label = "Upscaler Mode";   Default = "default"; Opts = @("default", "native", "ultra quality", "quality", "balanced", "performance", "ultra performance") },
            @{ Store = "picture"; Key = "upscaler_sharpening"; Label = "Sharpening";      Default = "default"; Opts = @("default", "off", "0.1", "0.2", "0.3", "0.4", "0.5", "0.6", "0.7", "0.8", "0.9", "1") },
            @{ Store = "picture"; Key = "frame_rate";          Label = "Frame Rate";      Default = "default"; Opts = @("default", "30", "40", "60", "72", "90", "120", "144", "165", "240", "uncapped") },
            @{ Store = "picture"; Key = "frame_cap";           Label = "Frame Cap";       Default = "default"; Opts = @("default", "off", "auto", "60", "90", "120", "144", "165", "240") },
            @{ Store = "picture"; Key = "frame_pacing";        Label = "Frame Pacing";    Default = "default"; Opts = @("default", "cap", "smooth") },
            @{ Store = "picture"; Key = "frame_generation";    Label = "Frame Gen";       Default = "default"; Opts = @("default", "off", "2x", "3x", "4x") },
            @{ Store = "picture"; Key = "frame_generator";     Label = "Frame Generator"; Default = "default"; Opts = @("default", "dlss", "fsr", "mvfg", "ditto", "skodar", "xess") },
            @{ Store = "picture"; Key = "reflex";              Label = "NVIDIA Reflex";   Default = "default"; Opts = @("default", "off", "on", "boost") },
            @{ Store = "picture"; Key = "anti_lag2";           Label = "AMD Anti-Lag 2";  Default = "default"; Opts = @("default", "off", "on") }
        )
    },
    [PSCustomObject]@{
        Title = "GRAPHICS QUALITY & RAY TRACING  (* = restart required)"
        Items = @(
            @{ Store = "picture";  Key = "graphics";                    Label = "Graphics Tier";    Default = "default"; Opts = @("default", "ultra") },
            @{ Store = "picture";  Key = "ray_tracing";                 Label = "Ray Tracing";      Default = "default"; Opts = @("default", "off", "reduced", "full") },
            @{ Store = "picture";  Key = "reflection_resolution";       Label = "Refl. Resolution"; Default = "default"; Opts = @("default", "half", "full") },
            @{ Store = "picture";  Key = "distant_rt_shadows";          Label = "Distant RT Shdw";  Default = "default"; Opts = @("default", "off", "on") },
            @{ Store = "picture";  Key = "texture_detail";              Label = "Texture Detail";   Default = "default"; Opts = @("default", "full", "1 level down", "2 levels down") },
            @{ Store = "picture";  Key = "texture_cache";               Label = "Texture Cache";    Default = "default"; Opts = @("default", "256mb", "512mb", "1gb", "2gb", "4gb", "no cap") },
            @{ Store = "untested"; Key = "directional_shadow_quality";   Label = "Shadows Quality";  Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "global_illumination_quality";  Label = "Global Illum.";    Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "reflection_quality";           Label = "Refl. Quality";    Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "volumetrics_quality";          Label = "Volumetrics";      Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "ambient_lighting_quality";     Label = "Ambient Lighting"; Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "particle_lighting_quality";    Label = "Particle Light";   Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "volumetrics_raymarch_quality"; Label = "Vol. Raymarch";    Default = "default"; Opts = @("default", "low", "medium", "high", "ultra") },
            @{ Store = "untested"; Key = "volumetrics_raymarch_resolution_unclamped"; Label = "Vol. Full Res*"; Default = "default"; Opts = @("default", "off", "on"); RestartRequired = $true; Tooltip = "Volumetric full resolution (volumetrics_raymarch_resolution_unclamped): ray marching of volumetric effects at unclamped resolution. Restart required: changing this setting requires restarting the game (toggling live in-game can trigger DXGI device loss)." }
        )
    },
    [PSCustomObject]@{
        Title = "CAMERA, WORLD DENSITY & HUD / THEME"
        Items = @(
            @{ Store = "picture"; Key = "first_person";      Label = "First Person";    Default = "default";     Opts = @("default", "off", "on") },
            @{ Store = "picture"; Key = "motion_blur";       Label = "Motion Blur";     Default = "default";     Opts = @("default", "off", "on") },
            @{ Store = "picture"; Key = "fov_third_on_foot"; Label = "FOV 3rd Foot";    Default = "default";     Opts = @("default", "80", "85", "90", "95", "100", "105", "110", "115", "120") },
            @{ Store = "picture"; Key = "fov_third_vehicle"; Label = "FOV 3rd Veh.";    Default = "default";     Opts = @("default", "80", "85", "90", "95", "100", "105", "110", "115", "120") },
            @{ Store = "picture"; Key = "fov_first_on_foot"; Label = "FOV 1st Foot";    Default = "default";     Opts = @("default", "80", "85", "90", "95", "100", "105", "110", "115", "120") },
            @{ Store = "picture"; Key = "fov_first_vehicle"; Label = "FOV 1st Veh.";    Default = "default";     Opts = @("default", "80", "85", "90", "95", "100", "105", "110", "115", "120") },
            @{ Store = "picture"; Key = "draw_scale";        Label = "Draw Distance";   Default = "default";     Opts = @("default", "50%", "60%", "70%", "80%", "90%", "100%", "125%", "150%") },
            @{ Store = "picture"; Key = "crowd_density";     Label = "Crowd Density";   Default = "default";     Opts = @("default", "0%", "10%", "25%", "40%", "50%", "65%", "75%", "85%", "100%", "125%", "150%") },
            @{ Store = "picture"; Key = "traffic_density";   Label = "Traffic Density"; Default = "default";     Opts = @("default", "0%", "10%", "25%", "40%", "50%", "65%", "75%", "85%", "100%", "125%", "150%") },
            @{ Store = "picture"; Key = "hud_placement";     Label = "HUD Placement";   Default = "default";     Opts = @("default", "centered", "screen edges") },
            @{ Store = "picture"; Key = "hud_scale";         Label = "HUD Scale";       Default = "default";     Opts = @("default", "50%", "75%", "100%", "125%", "150%") },
            @{ Store = "menu";    Key = "overlay_theme";     Label = "Overlay Theme";   Default = "buttercreme"; Opts = @("buttercreme", "velvet", "midnight", "obsidian", "frosting") },
            @{ Store = "menu";    Key = "panel_style";       Label = "F9 Panel Style";  Default = "sleek";       Opts = @("sleek", "classic") },
            @{ Store = "menu";    Key = "panel_corner";      Label = "F9 Corner";       Default = "top-left";    Opts = @("top-left", "top-right", "bottom-left", "bottom-right") },
            @{ Store = "menu";    Key = "prompts";           Label = "Button Prompts";  Default = "auto";        Opts = @("auto", "xbox", "playstation", "nintendo", "keys") }
        )
    }
)

$script:inGameControls = New-Object System.Collections.Generic.List[object]
$igY = 8
foreach ($sec in $inGameSections) {
    $sh = New-Object System.Windows.Forms.Label
    $sh.UseMnemonic = $false
    $sh.Text = $sec.Title
    $sh.Font = $fontCardTag
    $sh.ForeColor = $colAccent2
    $sh.Location = New-Object System.Drawing.Point(10, $igY)
    $sh.AutoSize = $true
    $sh.Add_MouseWheel($onInGameWheel)
    $pnlInGameScroll.Controls.Add($sh)
    $igY += 20

    for ($ii = 0; $ii -lt $sec.Items.Count; $ii++) {
        $it = $sec.Items[$ii]
        $cIdx = $ii % 2
        $rx = if ($cIdx -eq 0) { 10 } else { 264 }

        $lb = New-Object System.Windows.Forms.Label
        $lb.UseMnemonic = $false
        $lb.AutoEllipsis = $true
        $lb.Text = $it.Label + ":"
        $lb.Font = $fontSmall
        $lb.ForeColor = $colText
        $lb.Location = New-Object System.Drawing.Point($rx, ($igY + 3))
        $lb.Size = New-Object System.Drawing.Size(112, 18)
        $lb.Add_MouseWheel($onInGameWheel)
        $pnlInGameScroll.Controls.Add($lb)

        $cb = New-Object System.Windows.Forms.ComboBox
        $cb.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
        $cb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $cb.Location = New-Object System.Drawing.Point(($rx + 114), $igY)
        $cb.Size = New-Object System.Drawing.Size(130, 22)
        $cb.Font = $fontSmall
        $cb.BackColor = $colInputBg
        $cb.ForeColor = $colText
        foreach ($o in $it.Opts) { [void]$cb.Items.Add($o) }
        $cb.SelectedIndex = 0
        if ($it.ContainsKey('Tooltip') -and $it.Tooltip -and $script:advToolTip) {
            $script:advToolTip.SetToolTip($lb, [string]$it.Tooltip)
            $script:advToolTip.SetToolTip($cb, [string]$it.Tooltip)
        }
        if ($it.Key -in @("upscaler", "frame_generator", "reflex", "anti_lag2")) {
            $cb.Tag = $it.Key
            $cb.Add_SelectedIndexChanged({
                if ($script:suppressVramEvents) { return }
                $kCheck = [string]$this.Tag
                $picked = [string]$this.SelectedItem
                $isNv = [bool]$script:gpuInfo.IsNvidia
                $d = $script:dllState
                $warn = $null
                if ($picked -in @("dlss", "dlss-rr", "skodar") -or ($kCheck -eq "reflex" -and $picked -in @("on", "boost"))) {
                    if (-not $isNv) {
                        $warn = "GPU LOCK: '$picked' requires an NVIDIA RTX GPU (your GPU: $($script:gpuInfo.Name))."
                    } elseif ($d -and (($picked -in @("dlss", "dlss-rr") -and -not $d.HasDlss) -or ($picked -eq "skodar" -and -not $d.HasSkodar))) {
                        $warn = "Missing DLLs for '$picked' (NVIDIA RTX GPU only). Use Setup -> Download DLLs... first."
                    }
                } elseif ($kCheck -eq "anti_lag2" -and $picked -eq "on" -and $isNv) {
                    $warn = "GPU LOCK: AMD Anti-Lag 2 is for AMD Radeon GPUs (use NVIDIA Reflex on NVIDIA)."
                } elseif ($d) {
                    if ($picked -eq "fsr" -and -not $d.HasFsr) {
                        $warn = "Missing AMD FidelityFX FSR DLLs in bin\fsr\. Click Setup -> Download DLLs... to install."
                    } elseif ($picked -eq "xess" -and -not $d.HasXess) {
                        $warn = "Missing Intel XeSS DLLs in bin\xess\. Click Setup -> Download DLLs... to install."
                    } elseif ($picked -in @("dittosr", "ditto") -and -not $d.HasDitto) {
                        $warn = "Missing DittoSR DLL in bin\dittosr\. Click Setup -> Download DLLs... to install."
                    }
                }
                if ($warn) {
                    $lblIniStatus.Text = $warn
                    $lblIniStatus.ForeColor = $colWarnFg
                } else {
                    $lblIniStatus.Text = "Ready (unsaved changes - click Save In-Game Settings to write settings.ini)"
                    $lblIniStatus.ForeColor = $colMuted
                }
            })
        } elseif ($it.ContainsKey('RestartRequired') -and $it.RestartRequired) {
            $cb.Tag = $it.Key
            $cb.Add_SelectedIndexChanged({
                if ($script:suppressVramEvents) { return }
                $lblIniStatus.Text = "Restart required: changing $($this.Tag) takes effect only after restarting the game - click Save In-Game Settings."
                $lblIniStatus.ForeColor = $colWarnFg
            })
        }
        $pnlInGameScroll.Controls.Add($cb)

        $script:inGameControls.Add([PSCustomObject]@{
            Store   = $it.Store
            Key     = $it.Key
            Default = $it.Default
            Opts    = $it.Opts
            Combo   = $cb
        })

        if ($cIdx -eq 1 -or $ii -eq ($sec.Items.Count - 1)) {
            $igY += 28
        }
    }
    $igY += 8
}

$btnSaveInGame = New-Object System.Windows.Forms.Button
$btnSaveInGame.UseMnemonic = $false
$btnSaveInGame.Text = "Save In-Game Settings"
$btnSaveInGame.Font = $fontBtn
$btnSaveInGame.Location = New-Object System.Drawing.Point(10, 442)
$btnSaveInGame.Size = New-Object System.Drawing.Size(178, 32)
$btnSaveInGame.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSaveInGame.FlatAppearance.BorderSize = 0
$btnSaveInGame.BackColor = $colLaunch
$btnSaveInGame.ForeColor = $colAccentFg
$btnSaveInGame.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlInGame.Controls.Add($btnSaveInGame)

$btnSaveUseInGame = New-Object System.Windows.Forms.Button
$btnSaveUseInGame.UseMnemonic = $false
$btnSaveUseInGame.Text = "Save & Use In-Game Preset"
$btnSaveUseInGame.Font = $fontBtn
$btnSaveUseInGame.Location = New-Object System.Drawing.Point(196, 442)
$btnSaveUseInGame.Size = New-Object System.Drawing.Size(222, 32)
$btnSaveUseInGame.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSaveUseInGame.FlatAppearance.BorderColor = $colAccent
$btnSaveUseInGame.BackColor = $colBtnBlue
$btnSaveUseInGame.ForeColor = $colText
$btnSaveUseInGame.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlInGame.Controls.Add($btnSaveUseInGame)

$btnResetInGame = New-Object System.Windows.Forms.Button
$btnResetInGame.Text = "Reset F10"
$btnResetInGame.Font = $fontSmall
$btnResetInGame.Location = New-Object System.Drawing.Point(426, 442)
$btnResetInGame.Size = New-Object System.Drawing.Size(120, 32)
$btnResetInGame.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnResetInGame.FlatAppearance.BorderColor = $colBorder
$btnResetInGame.BackColor = $colBtnSec
$btnResetInGame.ForeColor = $colText
$btnResetInGame.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlInGame.Controls.Add($btnResetInGame)

# Right Column Card A: Launcher Preset Overrides (applies to non-ingame presets)
$pnlAdvOv = New-Object System.Windows.Forms.Panel
$pnlAdvOv.Location = New-Object System.Drawing.Point(570, 4)
$pnlAdvOv.Size = New-Object System.Drawing.Size(430, 198)
$pnlAdvOv.BackColor = $colCard
$pnlAdvOv.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
Set-DoubleBuffered $pnlAdvOv
$tabAdv.Controls.Add($pnlAdvOv)

$lblAdvOvHdr = New-Object System.Windows.Forms.Label
$lblAdvOvHdr.UseMnemonic = $false
$lblAdvOvHdr.Text = "PRESET OVERRIDES (NON-INGAME PRESETS)"
$lblAdvOvHdr.Font = $fontSecTitle
$lblAdvOvHdr.ForeColor = $colAccent
$lblAdvOvHdr.Location = New-Object System.Drawing.Point(14, 6)
$lblAdvOvHdr.AutoSize = $true
$pnlAdvOv.Controls.Add($lblAdvOvHdr)

$lblAdvRes = New-Object System.Windows.Forms.Label
$lblAdvRes.Text = "Resolution (16:9 / 16:10):"; $lblAdvRes.Font = $fontSmall; $lblAdvRes.ForeColor = $colText
$lblAdvRes.Location = New-Object System.Drawing.Point(14, 29); $lblAdvRes.Size = New-Object System.Drawing.Size(156, 20)
$pnlAdvOv.Controls.Add($lblAdvRes)

$cmbAdvRes = New-Object System.Windows.Forms.ComboBox
$cmbAdvRes.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
$cmbAdvRes.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$cmbAdvRes.Location = New-Object System.Drawing.Point(174, 26); $cmbAdvRes.Size = New-Object System.Drawing.Size(240, 22)
$cmbAdvRes.Font = $fontSmall; $cmbAdvRes.BackColor = $colInputBg; $cmbAdvRes.ForeColor = $colText
$script:advResItems = @("default", "1280x720", "1664x936", "1920x1080", "2560x1440", "3840x2160", "3440x1440", "1280x800", "1680x1050", "1920x1200", "2560x1600", "2880x1800", "3840x2400")
foreach ($ri in $script:advResItems) { [void]$cmbAdvRes.Items.Add($ri) }
$pnlAdvOv.Controls.Add($cmbAdvRes)

$lblAdvMips = New-Object System.Windows.Forms.Label
$lblAdvMips.Text = "Kept Mips (MB):"; $lblAdvMips.Font = $fontSmall; $lblAdvMips.ForeColor = $colText
$lblAdvMips.Location = New-Object System.Drawing.Point(14, 55); $lblAdvMips.Size = New-Object System.Drawing.Size(102, 20)
$pnlAdvOv.Controls.Add($lblAdvMips)

$cmbAdvMips = New-Object System.Windows.Forms.ComboBox
$cmbAdvMips.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
$cmbAdvMips.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$cmbAdvMips.Location = New-Object System.Drawing.Point(118, 52); $cmbAdvMips.Size = New-Object System.Drawing.Size(92, 22)
$cmbAdvMips.Font = $fontSmall; $cmbAdvMips.BackColor = $colInputBg; $cmbAdvMips.ForeColor = $colText
$script:advMipsItems = @("auto", "256", "512", "1024", "2048", "4096", "-1")
foreach ($mi in $script:advMipsItems) { [void]$cmbAdvMips.Items.Add($mi) }
$pnlAdvOv.Controls.Add($cmbAdvMips)

$lblAdvStream = New-Object System.Windows.Forms.Label
$lblAdvStream.Text = "Stream MB (0=Auto):"; $lblAdvStream.Font = $fontSmall; $lblAdvStream.ForeColor = $colText
$lblAdvStream.Location = New-Object System.Drawing.Point(220, 55); $lblAdvStream.Size = New-Object System.Drawing.Size(118, 20)
$pnlAdvOv.Controls.Add($lblAdvStream)

$numAdvStream = New-Object System.Windows.Forms.NumericUpDown
$numAdvStream.Location = New-Object System.Drawing.Point(342, 52); $numAdvStream.Size = New-Object System.Drawing.Size(72, 22)
$numAdvStream.Minimum = 0; $numAdvStream.Maximum = 16384; $numAdvStream.Increment = 256
$numAdvStream.BackColor = $colInputBg; $numAdvStream.ForeColor = $colText
$pnlAdvOv.Controls.Add($numAdvStream)

$lblAdvTheme = New-Object System.Windows.Forms.Label
$lblAdvTheme.Text = "Overlay Theme:"; $lblAdvTheme.Font = $fontSmall; $lblAdvTheme.ForeColor = $colText
$lblAdvTheme.Location = New-Object System.Drawing.Point(14, 81); $lblAdvTheme.Size = New-Object System.Drawing.Size(102, 20)
$pnlAdvOv.Controls.Add($lblAdvTheme)

$cmbAdvTheme = New-Object System.Windows.Forms.ComboBox
$cmbAdvTheme.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
$cmbAdvTheme.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$cmbAdvTheme.Location = New-Object System.Drawing.Point(118, 78); $cmbAdvTheme.Size = New-Object System.Drawing.Size(296, 22)
$cmbAdvTheme.Font = $fontSmall; $cmbAdvTheme.BackColor = $colInputBg; $cmbAdvTheme.ForeColor = $colText
$script:advThemeKeys = @("buttercreme", "velvet", "midnight", "obsidian", "frosting", "ingame")
$script:advThemeLabels = @(
    "ButterCreme (Espresso + Gold + Berry)",
    "Red Velvet (Dark Cocoa + Berry + Gold)",
    "Vice Night (Deep Night + Gold + Berry)",
    "Obsidian (Minimal Charcoal + White)",
    "Light Frosting (Warm Cream + Caramel)",
    "In-Game F10 (Unlocked - use menu_style.ini)"
)
foreach ($tl in $script:advThemeLabels) { [void]$cmbAdvTheme.Items.Add($tl) }
$pnlAdvOv.Controls.Add($cmbAdvTheme)

$lblAdvDraw = New-Object System.Windows.Forms.Label
$lblAdvDraw.Text = "Draw %:"; $lblAdvDraw.Font = $fontSmall; $lblAdvDraw.ForeColor = $colText
$lblAdvDraw.Location = New-Object System.Drawing.Point(14, 107); $lblAdvDraw.Size = New-Object System.Drawing.Size(54, 20)
$pnlAdvOv.Controls.Add($lblAdvDraw)

$numAdvDraw = New-Object System.Windows.Forms.NumericUpDown
$numAdvDraw.Location = New-Object System.Drawing.Point(70, 104); $numAdvDraw.Size = New-Object System.Drawing.Size(60, 22)
$numAdvDraw.Minimum = 50; $numAdvDraw.Maximum = 200; $numAdvDraw.Increment = 5
$numAdvDraw.BackColor = $colInputBg; $numAdvDraw.ForeColor = $colText
$pnlAdvOv.Controls.Add($numAdvDraw)

$lblAdvCrowd = New-Object System.Windows.Forms.Label
$lblAdvCrowd.Text = "Crowd %:"; $lblAdvCrowd.Font = $fontSmall; $lblAdvCrowd.ForeColor = $colText
$lblAdvCrowd.Location = New-Object System.Drawing.Point(142, 107); $lblAdvCrowd.Size = New-Object System.Drawing.Size(60, 20)
$pnlAdvOv.Controls.Add($lblAdvCrowd)

$numAdvCrowd = New-Object System.Windows.Forms.NumericUpDown
$numAdvCrowd.Location = New-Object System.Drawing.Point(204, 104); $numAdvCrowd.Size = New-Object System.Drawing.Size(60, 22)
$numAdvCrowd.Minimum = 0; $numAdvCrowd.Maximum = 150; $numAdvCrowd.Increment = 10
$numAdvCrowd.BackColor = $colInputBg; $numAdvCrowd.ForeColor = $colText
$pnlAdvOv.Controls.Add($numAdvCrowd)

$lblAdvTraffic = New-Object System.Windows.Forms.Label
$lblAdvTraffic.Text = "Traffic %:"; $lblAdvTraffic.Font = $fontSmall; $lblAdvTraffic.ForeColor = $colText
$lblAdvTraffic.Location = New-Object System.Drawing.Point(274, 107); $lblAdvTraffic.Size = New-Object System.Drawing.Size(62, 20)
$pnlAdvOv.Controls.Add($lblAdvTraffic)

$numAdvTraffic = New-Object System.Windows.Forms.NumericUpDown
$numAdvTraffic.Location = New-Object System.Drawing.Point(340, 104); $numAdvTraffic.Size = New-Object System.Drawing.Size(60, 22)
$numAdvTraffic.Minimum = 0; $numAdvTraffic.Maximum = 150; $numAdvTraffic.Increment = 10
$numAdvTraffic.BackColor = $colInputBg; $numAdvTraffic.ForeColor = $colText
$pnlAdvOv.Controls.Add($numAdvTraffic)

$lblAdvOvTip = New-Object System.Windows.Forms.Label
$lblAdvOvTip.UseMnemonic = $false
$lblAdvOvTip.Text = "Applies to Max FPS, Balanced, Series S/X & Max Settings presets."
$lblAdvOvTip.Font = $fontSmall; $lblAdvOvTip.ForeColor = $colMuted
$lblAdvOvTip.Location = New-Object System.Drawing.Point(14, 132); $lblAdvOvTip.Size = New-Object System.Drawing.Size(402, 18)
$pnlAdvOv.Controls.Add($lblAdvOvTip)

$btnApplyAdvOv = New-Object System.Windows.Forms.Button
$btnApplyAdvOv.Text = "Save Overrides"
$btnApplyAdvOv.Font = $fontBtn
$btnApplyAdvOv.Location = New-Object System.Drawing.Point(14, 156); $btnApplyAdvOv.Size = New-Object System.Drawing.Size(136, 30)
$btnApplyAdvOv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnApplyAdvOv.FlatAppearance.BorderSize = 0
$btnApplyAdvOv.BackColor = $colLaunch; $btnApplyAdvOv.ForeColor = $colAccentFg
$btnApplyAdvOv.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvOv.Controls.Add($btnApplyAdvOv)

$btnResetAdvOv = New-Object System.Windows.Forms.Button
$btnResetAdvOv.Text = "Reset"
$btnResetAdvOv.Font = $fontSmall
$btnResetAdvOv.Location = New-Object System.Drawing.Point(158, 156); $btnResetAdvOv.Size = New-Object System.Drawing.Size(80, 30)
$btnResetAdvOv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnResetAdvOv.FlatAppearance.BorderColor = $colBorder
$btnResetAdvOv.BackColor = $colBtnSec; $btnResetAdvOv.ForeColor = $colText
$btnResetAdvOv.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvOv.Controls.Add($btnResetAdvOv)

$lblAdvSaved = New-Object System.Windows.Forms.Label
$lblAdvSaved.UseMnemonic = $false
$lblAdvSaved.Location = New-Object System.Drawing.Point(248, 162); $lblAdvSaved.Size = New-Object System.Drawing.Size(168, 18)
$lblAdvSaved.Font = $fontSmall; $lblAdvSaved.ForeColor = $colOkFg
$pnlAdvOv.Controls.Add($lblAdvSaved)

# Right Column Card B: Entitlements & Behavior
$pnlAdvBeh = New-Object System.Windows.Forms.Panel
$pnlAdvBeh.Location = New-Object System.Drawing.Point(570, 206)
$pnlAdvBeh.Size = New-Object System.Drawing.Size(430, 148)
$pnlAdvBeh.BackColor = $colCard
$pnlAdvBeh.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
Set-DoubleBuffered $pnlAdvBeh
$tabAdv.Controls.Add($pnlAdvBeh)

$lblAdvBehHdr = New-Object System.Windows.Forms.Label
$lblAdvBehHdr.UseMnemonic = $false
$lblAdvBehHdr.Text = "ENTITLEMENTS & LAUNCHER BEHAVIOR"
$lblAdvBehHdr.Font = $fontSecTitle
$lblAdvBehHdr.ForeColor = $colAccent
$lblAdvBehHdr.Location = New-Object System.Drawing.Point(14, 6)
$lblAdvBehHdr.AutoSize = $true
$pnlAdvBeh.Controls.Add($lblAdvBehHdr)

$chkAdvUltimate = New-Object System.Windows.Forms.CheckBox
$chkAdvUltimate.UseMnemonic = $false
$chkAdvUltimate.Text = "Ultimate Edition (9PN4LLBR8RCH)"
$chkAdvUltimate.Font = $fontSmall; $chkAdvUltimate.ForeColor = $colText
$chkAdvUltimate.Location = New-Object System.Drawing.Point(14, 24); $chkAdvUltimate.AutoSize = $true
$chkAdvUltimate.Checked = [bool]$prefs.ultimateEdition
$pnlAdvBeh.Controls.Add($chkAdvUltimate)

$chkAdvViceCity = New-Object System.Windows.Forms.CheckBox
$chkAdvViceCity.UseMnemonic = $false
$chkAdvViceCity.Text = "Vice City Pack (9PLVSSH8849X)"
$chkAdvViceCity.Font = $fontSmall; $chkAdvViceCity.ForeColor = $colText
$chkAdvViceCity.Location = New-Object System.Drawing.Point(14, 44); $chkAdvViceCity.AutoSize = $true
$chkAdvViceCity.Checked = [bool]$prefs.viceCityPack
$pnlAdvBeh.Controls.Add($chkAdvViceCity)

$chkAdvWideHud = New-Object System.Windows.Forms.CheckBox
$chkAdvWideHud.UseMnemonic = $false
$chkAdvWideHud.Text = "Ultrawide HUD: Screen edges (>16:9, Series X)"
$chkAdvWideHud.Font = $fontSmall; $chkAdvWideHud.ForeColor = $colText
$chkAdvWideHud.Location = New-Object System.Drawing.Point(14, 64); $chkAdvWideHud.AutoSize = $true
$chkAdvWideHud.Checked = [bool]$prefs.ultrawideEdgeHud
$pnlAdvBeh.Controls.Add($chkAdvWideHud)

$chkAdvMfg = New-Object System.Windows.Forms.CheckBox
$chkAdvMfg.UseMnemonic = $false
$chkAdvMfg.Text = "Enable opt-in MFG-Unlocker (bin\mfg\MFGUnlocker.dll)"
$chkAdvMfg.Font = $fontSmall; $chkAdvMfg.ForeColor = $colText
$chkAdvMfg.Location = New-Object System.Drawing.Point(14, 84); $chkAdvMfg.AutoSize = $true
$chkAdvMfg.Checked = [bool]$prefs.enableMfgUnlocker
$pnlAdvBeh.Controls.Add($chkAdvMfg)

$chkAdvAutoMin = New-Object System.Windows.Forms.CheckBox
$chkAdvAutoMin.UseMnemonic = $false
$chkAdvAutoMin.Text = "Auto-minimize launcher while game runs"
$chkAdvAutoMin.Font = $fontSmall; $chkAdvAutoMin.ForeColor = $colText
$chkAdvAutoMin.Location = New-Object System.Drawing.Point(14, 104); $chkAdvAutoMin.AutoSize = $true
$chkAdvAutoMin.Checked = [bool]$prefs.autoMinimize
$pnlAdvBeh.Controls.Add($chkAdvAutoMin)

$chkAdvBypassSetup = New-Object System.Windows.Forms.CheckBox
$chkAdvBypassSetup.UseMnemonic = $false
$chkAdvBypassSetup.Text = "Always open to Play & Settings (skip Setup tab)"
$chkAdvBypassSetup.Font = $fontSmall; $chkAdvBypassSetup.ForeColor = $colText
$chkAdvBypassSetup.Location = New-Object System.Drawing.Point(14, 124); $chkAdvBypassSetup.AutoSize = $true
$chkAdvBypassSetup.Checked = [bool]$prefs.bypassSetupTab
$pnlAdvBeh.Controls.Add($chkAdvBypassSetup)

# Right Column Card C: Power Tools, Controls, HDR & Cache
$pnlAdvTools = New-Object System.Windows.Forms.Panel
$pnlAdvTools.Location = New-Object System.Drawing.Point(570, 358)
$pnlAdvTools.Size = New-Object System.Drawing.Size(430, 132)
$pnlAdvTools.BackColor = $colCard
$pnlAdvTools.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
Set-DoubleBuffered $pnlAdvTools
$tabAdv.Controls.Add($pnlAdvTools)

$lblAdvToolsHdr = New-Object System.Windows.Forms.Label
$lblAdvToolsHdr.UseMnemonic = $false
$lblAdvToolsHdr.Text = "POWER TOOLS, CONTROLS, HDR & CACHE"
$lblAdvToolsHdr.Font = $fontSecTitle
$lblAdvToolsHdr.ForeColor = $colAccent
$lblAdvToolsHdr.Location = New-Object System.Drawing.Point(12, 6)
$lblAdvToolsHdr.AutoSize = $true
$pnlAdvTools.Controls.Add($lblAdvToolsHdr)

$btnAdvControls = New-Object System.Windows.Forms.Button
$btnAdvControls.UseMnemonic = $false
$btnAdvControls.Text = "Controls Editor..."
$btnAdvControls.Font = $fontSmall
$btnAdvControls.Location = New-Object System.Drawing.Point(12, 25); $btnAdvControls.Size = New-Object System.Drawing.Size(132, 25)
$btnAdvControls.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvControls.FlatAppearance.BorderColor = $colAccent
$btnAdvControls.BackColor = $colBtnBlue; $btnAdvControls.ForeColor = $colText
$btnAdvControls.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvControls)

$btnAdvHdr = New-Object System.Windows.Forms.Button
$btnAdvHdr.UseMnemonic = $false
$btnAdvHdr.Text = "HDR Calibrator..."
$btnAdvHdr.Font = $fontSmall
$btnAdvHdr.Location = New-Object System.Drawing.Point(150, 25); $btnAdvHdr.Size = New-Object System.Drawing.Size(132, 25)
$btnAdvHdr.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvHdr.FlatAppearance.BorderColor = $colAccent2
$btnAdvHdr.BackColor = $colBtnBlue; $btnAdvHdr.ForeColor = $colText
$btnAdvHdr.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvHdr)

$btnAdvCarry = New-Object System.Windows.Forms.Button
$btnAdvCarry.UseMnemonic = $false
$btnAdvCarry.Text = "Import Saves..."
$btnAdvCarry.Font = $fontSmall
$btnAdvCarry.Location = New-Object System.Drawing.Point(288, 25); $btnAdvCarry.Size = New-Object System.Drawing.Size(130, 25)
$btnAdvCarry.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvCarry.FlatAppearance.BorderColor = $colAccent
$btnAdvCarry.BackColor = $colBtnBlue; $btnAdvCarry.ForeColor = $colText
$btnAdvCarry.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvCarry)

$btnAdvCachePick = New-Object System.Windows.Forms.Button
$btnAdvCachePick.UseMnemonic = $false
$btnAdvCachePick.Text = "Cache Folder..."
$btnAdvCachePick.Font = $fontSmall
$btnAdvCachePick.Location = New-Object System.Drawing.Point(12, 55); $btnAdvCachePick.Size = New-Object System.Drawing.Size(132, 25)
$btnAdvCachePick.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvCachePick.FlatAppearance.BorderColor = $colBorder
$btnAdvCachePick.BackColor = $colBtnSec; $btnAdvCachePick.ForeColor = $colText
$btnAdvCachePick.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvCachePick)

$btnAdvClearCache = New-Object System.Windows.Forms.Button
$btnAdvClearCache.UseMnemonic = $false
$btnAdvClearCache.Text = "Clear Shaders"
$btnAdvClearCache.Font = $fontSmall
$btnAdvClearCache.Location = New-Object System.Drawing.Point(150, 55); $btnAdvClearCache.Size = New-Object System.Drawing.Size(132, 25)
$btnAdvClearCache.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvClearCache.FlatAppearance.BorderColor = $colAccent2
$btnAdvClearCache.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40); $btnAdvClearCache.ForeColor = $colText
$btnAdvClearCache.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvClearCache)

$btnAdvNvDx = New-Object System.Windows.Forms.Button
$btnAdvNvDx.UseMnemonic = $false
$btnAdvNvDx.Text = "NVIDIA Heap + DX"
$btnAdvNvDx.Font = $fontSmall
$btnAdvNvDx.Location = New-Object System.Drawing.Point(288, 55); $btnAdvNvDx.Size = New-Object System.Drawing.Size(130, 25)
$btnAdvNvDx.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvNvDx.FlatAppearance.BorderColor = $colBorder
$btnAdvNvDx.BackColor = $colBtnSec; $btnAdvNvDx.ForeColor = $colText
$btnAdvNvDx.Enabled = $script:gpuInfo.IsNvidia
$btnAdvNvDx.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvNvDx)

$btnAdvEditEnv = New-Object System.Windows.Forms.Button
$btnAdvEditEnv.UseMnemonic = $false
$btnAdvEditEnv.Text = "Edit user.env"
$btnAdvEditEnv.Font = $fontSmall
$btnAdvEditEnv.Location = New-Object System.Drawing.Point(12, 85); $btnAdvEditEnv.Size = New-Object System.Drawing.Size(132, 23)
$btnAdvEditEnv.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvEditEnv.FlatAppearance.BorderColor = $colBorder
$btnAdvEditEnv.BackColor = $colBtnSec; $btnAdvEditEnv.ForeColor = $colText
$btnAdvEditEnv.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvEditEnv)

$btnAdvEngineSwitches = New-Object System.Windows.Forms.Button
$btnAdvEngineSwitches.UseMnemonic = $false
$btnAdvEngineSwitches.Text = "engine-switches.txt"
$btnAdvEngineSwitches.Font = $fontSmall
$btnAdvEngineSwitches.Location = New-Object System.Drawing.Point(150, 85); $btnAdvEngineSwitches.Size = New-Object System.Drawing.Size(132, 23)
$btnAdvEngineSwitches.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvEngineSwitches.FlatAppearance.BorderColor = $colBorderHi
$btnAdvEngineSwitches.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(52, 41, 34)
$btnAdvEngineSwitches.BackColor = $colBtnSec; $btnAdvEngineSwitches.ForeColor = $colText
$btnAdvEngineSwitches.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvEngineSwitches)

$script:advToolTip.SetToolTip($btnAdvEngineSwitches, "Open bin\engine-switches.txt (creates a commented template if absent). Persistent KEY=VALUE / KEY=0 overrides for Play, Precompile, GPU auto-pin, and Diagnostics; survives updates.")
$script:advToolTip.SetToolTip($chkAdvUltimate, "Adds 9PN4LLBR8RCH to LARP_OWNED (comma-merged; preserves Vice City Pack and any custom user-set LARP_OWNED entries). Use for installed add-ons you own.")
$script:advToolTip.SetToolTip($chkAdvViceCity, "Adds 9PLVSSH8849X to LARP_OWNED (comma-merged; preserves Ultimate Edition and any custom user-set LARP_OWNED entries). Use for installed add-ons you own.")
$script:advToolTip.SetToolTip($chkAdvWideHud, "Experimental: sets LARP_EXPERIMENTAL_VIRTUAL_HUD=1, LARP_HUD_PLACEMENT='screen edges', and LARP_HUD_SCALE='100%' on supported >16:9 resolutions (outside Series S). Restart required.")

$btnAdvOpenIni = New-Object System.Windows.Forms.Button
$btnAdvOpenIni.UseMnemonic = $false
$btnAdvOpenIni.Text = "Open settings.ini"
$btnAdvOpenIni.Font = $fontSmall
$btnAdvOpenIni.Location = New-Object System.Drawing.Point(288, 85); $btnAdvOpenIni.Size = New-Object System.Drawing.Size(130, 23)
$btnAdvOpenIni.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnAdvOpenIni.FlatAppearance.BorderColor = $colBorder
$btnAdvOpenIni.BackColor = $colBtnSec; $btnAdvOpenIni.ForeColor = $colText
$btnAdvOpenIni.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlAdvTools.Controls.Add($btnAdvOpenIni)

$lblAdvCacheInfo = New-Object System.Windows.Forms.Label
$lblAdvCacheInfo.UseMnemonic = $false
$lblAdvCacheInfo.AutoEllipsis = $true
$lblAdvCacheInfo.Text = if ($prefs.PSObject.Properties['cacheDir'] -and -not [string]::IsNullOrWhiteSpace($prefs.cacheDir)) { "Cache: $($prefs.cacheDir)" } else { "Cache: .\cache\ (default)" }
$lblAdvCacheInfo.Font = $fontSmall
$lblAdvCacheInfo.ForeColor = $colMuted
$lblAdvCacheInfo.Location = New-Object System.Drawing.Point(12, 111); $lblAdvCacheInfo.Size = New-Object System.Drawing.Size(406, 17)
$pnlAdvTools.Controls.Add($lblAdvCacheInfo)

# ==============================================================================
# TAB 4: MODS (Portable VIper Framework + Native mods\ + Privacy & Drag-Drop)
# ==============================================================================
$script:viperLatestManifest = $null
$script:viperStatusCache = $null
$script:modsSubTab = "installed"
$script:viperStoreCache = $null
$script:viperStorePageLimit = 40
$script:viperStoreFilter = "all"

$pnlModsTop = New-Object System.Windows.Forms.Panel
$pnlModsTop.Location = New-Object System.Drawing.Point(0, 4)
$pnlModsTop.Size = New-Object System.Drawing.Size(1000, 124)
$pnlModsTop.BackColor = $colCard
$pnlModsTop.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$tabMods.Controls.Add($pnlModsTop)

$lblModsTopHead = New-Object System.Windows.Forms.Label
$lblModsTopHead.UseMnemonic = $false
$lblModsTopHead.Text = "VIPER MOD LOADER (PORTABLE IN LAUNCHER FOLDER - BASE GAME FILES UNTOUCHED)"
$lblModsTopHead.Font = $fontSecTitle
$lblModsTopHead.ForeColor = $colAccent
$lblModsTopHead.Location = New-Object System.Drawing.Point(14, 8)
$lblModsTopHead.AutoSize = $true
$pnlModsTop.Controls.Add($lblModsTopHead)

$lblViperVerBadge = New-Object System.Windows.Forms.Label
$lblViperVerBadge.UseMnemonic = $false
$lblViperVerBadge.AutoEllipsis = $true
$lblViperVerBadge.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblViperVerBadge.Font = $fontCardTag
$lblViperVerBadge.ForeColor = $colMuted
$lblViperVerBadge.Location = New-Object System.Drawing.Point(710, 8)
$lblViperVerBadge.Size = New-Object System.Drawing.Size(276, 18)
$pnlModsTop.Controls.Add($lblViperVerBadge)

$lblViperStatus = New-Object System.Windows.Forms.Label
$lblViperStatus.UseMnemonic = $false
$lblViperStatus.AutoEllipsis = $true
$lblViperStatus.Font = $fontSmall
$lblViperStatus.ForeColor = $colText
$lblViperStatus.Location = New-Object System.Drawing.Point(14, 29)
$lblViperStatus.Size = New-Object System.Drawing.Size(972, 20)
$pnlModsTop.Controls.Add($lblViperStatus)

$btnViperInstall = New-Object System.Windows.Forms.Button
$btnViperInstall.UseMnemonic = $false
$btnViperInstall.Text = "Install VIper + F4 Trainer"
$btnViperInstall.Font = $fontBtn
$btnViperInstall.Location = New-Object System.Drawing.Point(14, 54)
$btnViperInstall.Size = New-Object System.Drawing.Size(196, 30)
$btnViperInstall.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnViperInstall.FlatAppearance.BorderColor = $colLaunch
$btnViperInstall.BackColor = $colLaunch
$btnViperInstall.ForeColor = $colAccentFg
$btnViperInstall.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnViperInstall)

$btnViperToggle = New-Object System.Windows.Forms.Button
$btnViperToggle.UseMnemonic = $false
$btnViperToggle.Text = "VIper: OFF"
$btnViperToggle.Font = $fontBtn
$btnViperToggle.Location = New-Object System.Drawing.Point(218, 54)
$btnViperToggle.Size = New-Object System.Drawing.Size(112, 30)
$btnViperToggle.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnViperToggle.FlatAppearance.BorderColor = $colBorder
$btnViperToggle.BackColor = $colBtnSec
$btnViperToggle.ForeColor = $colMuted
$btnViperToggle.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnViperToggle)

$btnViperPrivacy = New-Object System.Windows.Forms.Button
$btnViperPrivacy.UseMnemonic = $false
$btnViperPrivacy.Text = "Privacy: OFFLINE (Safe)"
$btnViperPrivacy.Font = $fontSmall
$btnViperPrivacy.Location = New-Object System.Drawing.Point(338, 54)
$btnViperPrivacy.Size = New-Object System.Drawing.Size(208, 30)
$btnViperPrivacy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnViperPrivacy.FlatAppearance.BorderColor = $colOkFg
$btnViperPrivacy.BackColor = $colOkBg
$btnViperPrivacy.ForeColor = $colOkFg
$btnViperPrivacy.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnViperPrivacy)

$btnModAddFile = New-Object System.Windows.Forms.Button
$btnModAddFile.UseMnemonic = $false
$btnModAddFile.Text = "+ Add Mod / ZIP..."
$btnModAddFile.Font = $fontSmall
$btnModAddFile.Location = New-Object System.Drawing.Point(554, 54)
$btnModAddFile.Size = New-Object System.Drawing.Size(134, 30)
$btnModAddFile.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnModAddFile.FlatAppearance.BorderColor = $colAccent2
$btnModAddFile.BackColor = $colBtnSec
$btnModAddFile.ForeColor = $colText
$btnModAddFile.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnModAddFile)

$btnModEditToml = New-Object System.Windows.Forms.Button
$btnModEditToml.UseMnemonic = $false
$btnModEditToml.Text = "Edit Keys (viper.toml)"
$btnModEditToml.Font = $fontSmall
$btnModEditToml.Location = New-Object System.Drawing.Point(696, 54)
$btnModEditToml.Size = New-Object System.Drawing.Size(146, 30)
$btnModEditToml.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnModEditToml.FlatAppearance.BorderColor = $colBorder
$btnModEditToml.BackColor = $colBtnSec
$btnModEditToml.ForeColor = $colText
$btnModEditToml.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnModEditToml)

$btnModOpenDir = New-Object System.Windows.Forms.Button
$btnModOpenDir.UseMnemonic = $false
$btnModOpenDir.Text = "Open Mods Folder"
$btnModOpenDir.Font = $fontSmall
$btnModOpenDir.Location = New-Object System.Drawing.Point(850, 54)
$btnModOpenDir.Size = New-Object System.Drawing.Size(136, 30)
$btnModOpenDir.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnModOpenDir.FlatAppearance.BorderColor = $colBorder
$btnModOpenDir.BackColor = $colBtnSec
$btnModOpenDir.ForeColor = $colText
$btnModOpenDir.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnModOpenDir)

$lblViperBanner = New-Object System.Windows.Forms.Label
$lblViperBanner.UseMnemonic = $false
$lblViperBanner.AutoEllipsis = $true
$lblViperBanner.Font = $fontSmall
$lblViperBanner.ForeColor = $colMuted
$lblViperBanner.Location = New-Object System.Drawing.Point(14, 94)
$lblViperBanner.Size = New-Object System.Drawing.Size(770, 20)
$pnlModsTop.Controls.Add($lblViperBanner)

$btnViperBannerAct = New-Object System.Windows.Forms.Button
$btnViperBannerAct.UseMnemonic = $false
$btnViperBannerAct.Text = "Enable VIper Now"
$btnViperBannerAct.Font = $fontSmall
$btnViperBannerAct.Location = New-Object System.Drawing.Point(792, 91)
$btnViperBannerAct.Size = New-Object System.Drawing.Size(194, 25)
$btnViperBannerAct.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnViperBannerAct.FlatAppearance.BorderColor = $colAccent
$btnViperBannerAct.BackColor = $colAccent
$btnViperBannerAct.ForeColor = $colAccentFg
$btnViperBannerAct.Visible = $false
$btnViperBannerAct.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsTop.Controls.Add($btnViperBannerAct)

# Sub-tab bar: Installed Mods | Browse Verified Store (140+) | Credits: viper-mods.com | VIper Mod Manager (Opt-In)
$btnModsSubInstalled = New-Object System.Windows.Forms.Button
$btnModsSubInstalled.UseMnemonic = $false
$btnModsSubInstalled.Text = "Installed Mods"
$btnModsSubInstalled.Font = $fontBtn
$btnModsSubInstalled.Location = New-Object System.Drawing.Point(0, 133)
$btnModsSubInstalled.Size = New-Object System.Drawing.Size(136, 28)
$btnModsSubInstalled.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnModsSubInstalled.FlatAppearance.BorderColor = $colAccent
$btnModsSubInstalled.BackColor = $colAccent
$btnModsSubInstalled.ForeColor = $colAccentFg
$btnModsSubInstalled.Cursor = [System.Windows.Forms.Cursors]::Hand
$tabMods.Controls.Add($btnModsSubInstalled)

$btnModsSubStore = New-Object System.Windows.Forms.Button
$btnModsSubStore.UseMnemonic = $false
$btnModsSubStore.Text = "Browse Verified Store (140+)"
$btnModsSubStore.Font = $fontBtn
$btnModsSubStore.Location = New-Object System.Drawing.Point(142, 133)
$btnModsSubStore.Size = New-Object System.Drawing.Size(212, 28)
$btnModsSubStore.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnModsSubStore.FlatAppearance.BorderColor = $colBorder
$btnModsSubStore.BackColor = $colBtnSec
$btnModsSubStore.ForeColor = $colText
$btnModsSubStore.Cursor = [System.Windows.Forms.Cursors]::Hand
$tabMods.Controls.Add($btnModsSubStore)

$btnViperSite = New-Object System.Windows.Forms.Button
$btnViperSite.UseMnemonic = $false
$btnViperSite.Text = "Mod loader by viper-mods.com"
$btnViperSite.Font = $fontSmall
$btnViperSite.Location = New-Object System.Drawing.Point(360, 133)
$btnViperSite.Size = New-Object System.Drawing.Size(218, 28)
$btnViperSite.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnViperSite.FlatAppearance.BorderColor = $colAccent2
$btnViperSite.BackColor = $colBtnSec
$btnViperSite.ForeColor = $colAccent
$btnViperSite.Cursor = [System.Windows.Forms.Cursors]::Hand
$tabMods.Controls.Add($btnViperSite)

$lblViseMiniBadge = New-Object System.Windows.Forms.Label
$lblViseMiniBadge.UseMnemonic = $false
$lblViseMiniBadge.AutoEllipsis = $true
$lblViseMiniBadge.Text = "Ed25519 verified catalog"
$lblViseMiniBadge.Font = $fontSmall
$lblViseMiniBadge.ForeColor = $colMuted
$lblViseMiniBadge.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
$lblViseMiniBadge.Location = New-Object System.Drawing.Point(584, 137)
$lblViseMiniBadge.Size = New-Object System.Drawing.Size(164, 20)
$tabMods.Controls.Add($lblViseMiniBadge)

$btnViperManagerDlg = New-Object System.Windows.Forms.Button
$btnViperManagerDlg.UseMnemonic = $false
$btnViperManagerDlg.Text = "VIper Mod Manager (Opt-In)..."
$btnViperManagerDlg.Font = $fontSmall
$btnViperManagerDlg.Location = New-Object System.Drawing.Point(754, 133)
$btnViperManagerDlg.Size = New-Object System.Drawing.Size(246, 28)
$btnViperManagerDlg.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnViperManagerDlg.FlatAppearance.BorderColor = $colBorder
$btnViperManagerDlg.BackColor = $colBtnSec
$btnViperManagerDlg.ForeColor = $colText
$btnViperManagerDlg.Cursor = [System.Windows.Forms.Cursors]::Hand
$tabMods.Controls.Add($btnViperManagerDlg)

# Left Card: VIper & VISE Mods (.\viper\mods\ & .\viper\vise\)
$pnlViperModsCard = New-Object System.Windows.Forms.Panel
$pnlViperModsCard.Location = New-Object System.Drawing.Point(0, 165)
$pnlViperModsCard.Size = New-Object System.Drawing.Size(548, 322)
$pnlViperModsCard.BackColor = $colCard
$pnlViperModsCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlViperModsCard.AllowDrop = $true
$tabMods.Controls.Add($pnlViperModsCard)

$lblViperModsHead = New-Object System.Windows.Forms.Label
$lblViperModsHead.UseMnemonic = $false
$lblViperModsHead.Text = "VIPER & VISE MODS (.\viper\)"
$lblViperModsHead.Font = $fontSecTitle
$lblViperModsHead.ForeColor = $colAccent
$lblViperModsHead.Location = New-Object System.Drawing.Point(14, 8)
$lblViperModsHead.AutoSize = $true
$pnlViperModsCard.Controls.Add($lblViperModsHead)

$lblViperModsSub = New-Object System.Windows.Forms.Label
$lblViperModsSub.UseMnemonic = $false
$lblViperModsSub.Text = "Drag & drop VIper .dll / .zip or .luau scripts here. Press F4 or M in-game for Trainer."
$lblViperModsSub.Font = $fontSmall
$lblViperModsSub.ForeColor = $colMuted
$lblViperModsSub.Location = New-Object System.Drawing.Point(14, 27)
$lblViperModsSub.Size = New-Object System.Drawing.Size(520, 18)
$pnlViperModsCard.Controls.Add($lblViperModsSub)

$pnlViperModsList = New-Object System.Windows.Forms.Panel
$pnlViperModsList.Location = New-Object System.Drawing.Point(12, 47)
$pnlViperModsList.Size = New-Object System.Drawing.Size(524, 263)
$pnlViperModsList.BackColor = $colBg
$pnlViperModsList.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlViperModsList.AutoScroll = $true
$pnlViperModsList.AllowDrop = $true
Set-DoubleBuffered $pnlViperModsList
$pnlViperModsCard.Controls.Add($pnlViperModsList)

# Right Card: Native ButterCreme Mods (.\mods\ & MFG-Unlocker)
$pnlNativeModsCard = New-Object System.Windows.Forms.Panel
$pnlNativeModsCard.Location = New-Object System.Drawing.Point(558, 165)
$pnlNativeModsCard.Size = New-Object System.Drawing.Size(442, 322)
$pnlNativeModsCard.BackColor = $colCard
$pnlNativeModsCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlNativeModsCard.AllowDrop = $true
$tabMods.Controls.Add($pnlNativeModsCard)

$lblNativeModsHead = New-Object System.Windows.Forms.Label
$lblNativeModsHead.UseMnemonic = $false
$lblNativeModsHead.Text = "NATIVE MODS (.\mods\ & MFG-UNLOCKER)"
$lblNativeModsHead.Font = $fontSecTitle
$lblNativeModsHead.ForeColor = $colAccent2
$lblNativeModsHead.Location = New-Object System.Drawing.Point(14, 8)
$lblNativeModsHead.AutoSize = $true
$pnlNativeModsCard.Controls.Add($lblNativeModsHead)

$lblNativeModsSub = New-Object System.Windows.Forms.Label
$lblNativeModsSub.UseMnemonic = $false
$lblNativeModsSub.Text = "Loaded before game start via load-order.txt. Drag & drop .dll / .asi here."
$lblNativeModsSub.Font = $fontSmall
$lblNativeModsSub.ForeColor = $colMuted
$lblNativeModsSub.Location = New-Object System.Drawing.Point(14, 27)
$lblNativeModsSub.Size = New-Object System.Drawing.Size(414, 18)
$pnlNativeModsCard.Controls.Add($lblNativeModsSub)

$pnlNativeModsList = New-Object System.Windows.Forms.Panel
$pnlNativeModsList.Location = New-Object System.Drawing.Point(12, 47)
$pnlNativeModsList.Size = New-Object System.Drawing.Size(418, 242)
$pnlNativeModsList.BackColor = $colBg
$pnlNativeModsList.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlNativeModsList.AutoScroll = $true
$pnlNativeModsList.AllowDrop = $true
Set-DoubleBuffered $pnlNativeModsList
$pnlNativeModsCard.Controls.Add($pnlNativeModsList)

$lblNativeModsFoot = New-Object System.Windows.Forms.Label
$lblNativeModsFoot.UseMnemonic = $false
$lblNativeModsFoot.Text = "Tip: Disable mods (or use Retry Without Mods) before reporting engine crashes."
$lblNativeModsFoot.Font = $fontSmall
$lblNativeModsFoot.ForeColor = $colMuted
$lblNativeModsFoot.Location = New-Object System.Drawing.Point(12, 296)
$lblNativeModsFoot.Size = New-Object System.Drawing.Size(418, 18)
$pnlNativeModsCard.Controls.Add($lblNativeModsFoot)

# Sub-View 2: Ed25519-Verified VIper & VISE Store Browser
$pnlModsStoreView = New-Object System.Windows.Forms.Panel
$pnlModsStoreView.Location = New-Object System.Drawing.Point(0, 165)
$pnlModsStoreView.Size = New-Object System.Drawing.Size(1000, 322)
$pnlModsStoreView.BackColor = $colCard
$pnlModsStoreView.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlModsStoreView.Visible = $false
Set-DoubleBuffered $pnlModsStoreView
$tabMods.Controls.Add($pnlModsStoreView)

$lblStoreSearch = New-Object System.Windows.Forms.Label
$lblStoreSearch.UseMnemonic = $false
$lblStoreSearch.Text = "Search:"
$lblStoreSearch.Font = $fontSmall
$lblStoreSearch.ForeColor = $colMuted
$lblStoreSearch.Location = New-Object System.Drawing.Point(12, 13)
$lblStoreSearch.Size = New-Object System.Drawing.Size(50, 18)
$pnlModsStoreView.Controls.Add($lblStoreSearch)

$txtStoreSearch = New-Object System.Windows.Forms.TextBox
$txtStoreSearch.Font = $fontSmall
$txtStoreSearch.BackColor = $colBg
$txtStoreSearch.ForeColor = $colText
$txtStoreSearch.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$txtStoreSearch.Location = New-Object System.Drawing.Point(64, 10)
$txtStoreSearch.Size = New-Object System.Drawing.Size(184, 22)
$pnlModsStoreView.Controls.Add($txtStoreSearch)

$btnStoreFltAll = New-Object System.Windows.Forms.Button
$btnStoreFltAll.UseMnemonic = $false; $btnStoreFltAll.Text = "All"; $btnStoreFltAll.Font = $fontSmall; $btnStoreFltAll.Tag = "all"
$btnStoreFltAll.Location = New-Object System.Drawing.Point(256, 9); $btnStoreFltAll.Size = New-Object System.Drawing.Size(42, 25)
$btnStoreFltAll.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnStoreFltAll.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnStoreFltAll.BackColor = $colAccent; $btnStoreFltAll.ForeColor = $colAccentFg; $btnStoreFltAll.FlatAppearance.BorderColor = $colAccent
$pnlModsStoreView.Controls.Add($btnStoreFltAll)

$btnStoreFltViper = New-Object System.Windows.Forms.Button
$btnStoreFltViper.UseMnemonic = $false; $btnStoreFltViper.Text = "VIper"; $btnStoreFltViper.Font = $fontSmall; $btnStoreFltViper.Tag = "viper"
$btnStoreFltViper.Location = New-Object System.Drawing.Point(302, 9); $btnStoreFltViper.Size = New-Object System.Drawing.Size(54, 25)
$btnStoreFltViper.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnStoreFltViper.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnStoreFltViper.BackColor = $colBtnSec; $btnStoreFltViper.ForeColor = $colText; $btnStoreFltViper.FlatAppearance.BorderColor = $colBorder
$pnlModsStoreView.Controls.Add($btnStoreFltViper)

$btnStoreFltVise = New-Object System.Windows.Forms.Button
$btnStoreFltVise.UseMnemonic = $false; $btnStoreFltVise.Text = "VISE"; $btnStoreFltVise.Font = $fontSmall; $btnStoreFltVise.Tag = "vise"
$btnStoreFltVise.Location = New-Object System.Drawing.Point(360, 9); $btnStoreFltVise.Size = New-Object System.Drawing.Size(52, 25)
$btnStoreFltVise.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnStoreFltVise.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnStoreFltVise.BackColor = $colBtnSec; $btnStoreFltVise.ForeColor = $colText; $btnStoreFltVise.FlatAppearance.BorderColor = $colBorder
$pnlModsStoreView.Controls.Add($btnStoreFltVise)

$btnStoreFltInst = New-Object System.Windows.Forms.Button
$btnStoreFltInst.UseMnemonic = $false; $btnStoreFltInst.Text = "Installed"; $btnStoreFltInst.Font = $fontSmall; $btnStoreFltInst.Tag = "installed"
$btnStoreFltInst.Location = New-Object System.Drawing.Point(416, 9); $btnStoreFltInst.Size = New-Object System.Drawing.Size(70, 25)
$btnStoreFltInst.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnStoreFltInst.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnStoreFltInst.BackColor = $colBtnSec; $btnStoreFltInst.ForeColor = $colText; $btnStoreFltInst.FlatAppearance.BorderColor = $colBorder
$pnlModsStoreView.Controls.Add($btnStoreFltInst)

$btnStoreRefresh = New-Object System.Windows.Forms.Button
$btnStoreRefresh.UseMnemonic = $false
$btnStoreRefresh.Text = "Refresh"
$btnStoreRefresh.Font = $fontSmall
$btnStoreRefresh.Location = New-Object System.Drawing.Point(494, 9)
$btnStoreRefresh.Size = New-Object System.Drawing.Size(74, 25)
$btnStoreRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnStoreRefresh.FlatAppearance.BorderColor = $colBorder
$btnStoreRefresh.BackColor = $colBtnSec
$btnStoreRefresh.ForeColor = $colText
$btnStoreRefresh.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlModsStoreView.Controls.Add($btnStoreRefresh)

$lblStoreSigStatus = New-Object System.Windows.Forms.Label
$lblStoreSigStatus.UseMnemonic = $false
$lblStoreSigStatus.AutoEllipsis = $true
$lblStoreSigStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblStoreSigStatus.Text = "Click Refresh to load the Ed25519-signed VIper & VISE Store index."
$lblStoreSigStatus.Font = $fontCardTag
$lblStoreSigStatus.ForeColor = $colMuted
$lblStoreSigStatus.Location = New-Object System.Drawing.Point(574, 12)
$lblStoreSigStatus.Size = New-Object System.Drawing.Size(414, 19)
$pnlModsStoreView.Controls.Add($lblStoreSigStatus)

$pnlStoreList = New-Object System.Windows.Forms.Panel
$pnlStoreList.Location = New-Object System.Drawing.Point(12, 42)
$pnlStoreList.Size = New-Object System.Drawing.Size(976, 248)
$pnlStoreList.BackColor = $colBg
$pnlStoreList.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$pnlStoreList.AutoScroll = $true
Set-DoubleBuffered $pnlStoreList
$pnlModsStoreView.Controls.Add($pnlStoreList)

$lblStoreStatus = New-Object System.Windows.Forms.Label
$lblStoreStatus.UseMnemonic = $false
$lblStoreStatus.AutoEllipsis = $true
$lblStoreStatus.Text = "All store downloads are SHA-256 verified against the pinned Ed25519 VIper catalog; VISE runtime is downloaded on demand."
$lblStoreStatus.Font = $fontSmall
$lblStoreStatus.ForeColor = $colMuted
$lblStoreStatus.Location = New-Object System.Drawing.Point(12, 296)
$lblStoreStatus.Size = New-Object System.Drawing.Size(976, 18)
$pnlModsStoreView.Controls.Add($lblStoreStatus)

if ($script:advToolTip) {
    $script:advToolTip.SetToolTip($btnViperPrivacy, "By default ButterCreme sets VIPER_OFFLINE=1 so VIper NEVER uploads logs during play. Click to view privacy details or opt in.")
    $script:advToolTip.SetToolTip($btnViperInstall, "Downloads official SHA-256 verified VIper Framework DLLs from github.com/viper-community/viper directly into .\viper\ (never modifies game files).")
    $script:advToolTip.SetToolTip($btnViperManagerDlg, "Opt-in contained VIper Mod Manager in .\viper\manager\. Only required for .ui.html mod settings panels or Ctrl+R live in-game hot-reload overlay.")
    $script:advToolTip.SetToolTip($btnViperSite, "Credits: VIper Framework, Mod Manager & Verified Store are provided by the VIper community (viper-mods.com). Click to visit and support their efforts.")
}

# ==============================================================================
# Persistent Live VRAM Budget Meter (visible across all tabs right above Launch)
# ==============================================================================
$script:lastVramEst = $null

$pnlVramBar = New-Object System.Windows.Forms.Panel
$pnlVramBar.Location = New-Object System.Drawing.Point(20, 608)
$pnlVramBar.Size = New-Object System.Drawing.Size(1000, 54)
$pnlVramBar.BackColor = $colCard
$pnlVramBar.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
Set-DoubleBuffered $pnlVramBar
$form.Controls.Add($pnlVramBar)

$lblVramTitle = New-Object System.Windows.Forms.Label
$lblVramTitle.UseMnemonic = $false
$lblVramTitle.Text = "ESTIMATED VRAM"
$lblVramTitle.Font = $fontCardTag
$lblVramTitle.ForeColor = $colAccent
$lblVramTitle.Location = New-Object System.Drawing.Point(12, 5)
$lblVramTitle.AutoSize = $true
$pnlVramBar.Controls.Add($lblVramTitle)

$lblVramMeta = New-Object System.Windows.Forms.Label
$lblVramMeta.UseMnemonic = $false
$lblVramMeta.AutoEllipsis = $true
$lblVramMeta.Text = "Calculating VRAM estimate..."
$lblVramMeta.Font = $fontSmall
$lblVramMeta.ForeColor = $colMuted
$lblVramMeta.Location = New-Object System.Drawing.Point(126, 5)
$lblVramMeta.Size = New-Object System.Drawing.Size(418, 17)
$pnlVramBar.Controls.Add($lblVramMeta)

$lblVramStatus = New-Object System.Windows.Forms.Label
$lblVramStatus.UseMnemonic = $false
$lblVramStatus.AutoEllipsis = $true
$lblVramStatus.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
$lblVramStatus.Text = ""
$lblVramStatus.Font = $fontCardTag
$lblVramStatus.ForeColor = $colOkFg
$lblVramStatus.Location = New-Object System.Drawing.Point(548, 5)
$lblVramStatus.Size = New-Object System.Drawing.Size(438, 17)
$pnlVramBar.Controls.Add($lblVramStatus)

$picVramMeter = New-Object System.Windows.Forms.Panel
$picVramMeter.Location = New-Object System.Drawing.Point(12, 27)
$picVramMeter.Size = New-Object System.Drawing.Size(690, 19)
$picVramMeter.BackColor = $colBtnSec
$picVramMeter.Cursor = [System.Windows.Forms.Cursors]::Hand
Set-DoubleBuffered $picVramMeter
$pnlVramBar.Controls.Add($picVramMeter)

$script:vramTrimUndoState = $null

$btnVramTrim = New-Object System.Windows.Forms.Button
$btnVramTrim.UseMnemonic = $false
$btnVramTrim.Text = "Trim to Fit"
$btnVramTrim.Font = $fontSmall
$btnVramTrim.Location = New-Object System.Drawing.Point(710, 24)
$btnVramTrim.Size = New-Object System.Drawing.Size(128, 24)
$btnVramTrim.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnVramTrim.FlatAppearance.BorderSize = 0
$btnVramTrim.BackColor = $colLaunch
$btnVramTrim.ForeColor = $colAccentFg
$btnVramTrim.Cursor = [System.Windows.Forms.Cursors]::Hand
$btnVramTrim.Visible = $false
$pnlVramBar.Controls.Add($btnVramTrim)

$btnVramAction = New-Object System.Windows.Forms.Button
$btnVramAction.UseMnemonic = $false
$btnVramAction.Text = "VRAM Breakdown..."
$btnVramAction.Font = $fontSmall
$btnVramAction.Location = New-Object System.Drawing.Point(844, 24)
$btnVramAction.Size = New-Object System.Drawing.Size(142, 24)
$btnVramAction.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnVramAction.FlatAppearance.BorderColor = $colBorder
$btnVramAction.BackColor = $colBtnSec
$btnVramAction.ForeColor = $colText
$btnVramAction.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlVramBar.Controls.Add($btnVramAction)

$picVramMeter.Add_Paint({
    param($s, $ev)
    $g = $ev.Graphics
    $w = $s.ClientSize.Width
    $h = $s.ClientSize.Height
    if ($w -le 4 -or $h -le 4) { return }
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias

    $bTrack = New-Object System.Drawing.SolidBrush($colBtnSec)
    $pBorder = New-Object System.Drawing.Pen($colBorderHi, 1)
    try {
        $g.FillRectangle($bTrack, 0, 0, $w, $h)
        $est = $script:lastVramEst
        if ($est) {
            $gpuGb = [double]$est.GpuVramGb
            $osGb  = [double]$est.OsMb / 1024.0
            $gameGb = [double]$est.GameMb / 1024.0
            $totGb = [double]$est.TotalMb / 1024.0

            $scaleMaxGb = if ($gpuGb -gt 0) {
                if ($totGb -gt $gpuGb) { $totGb * 1.04 } else { $gpuGb }
            } else {
                [Math]::Max(16.0, ($totGb * 1.15))
            }
            $innerW = $w - 2
            $innerH = $h - 2
            $osPx = [int][Math]::Max(0, [Math]::Min($innerW, [Math]::Round(($osGb / $scaleMaxGb) * $innerW)))
            $totPx = [int][Math]::Max($osPx, [Math]::Min($innerW, [Math]::Round(($totGb / $scaleMaxGb) * $innerW)))
            $gamePx = [Math]::Max(0, ($totPx - $osPx))
            $limitPx = if ($gpuGb -gt 0) { [int][Math]::Max(1, [Math]::Min($innerW, [Math]::Round(($gpuGb / $scaleMaxGb) * $innerW))) } else { -1 }

            # Segment 1: Windows Desktop / DWM reserve
            if ($osPx -gt 0) {
                $bOs = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(90, 70, 58))
                try { $g.FillRectangle($bOs, 1, 1, $osPx, $innerH) } finally { $bOs.Dispose() }
            }

            # Segment 2: Game VRAM fill (gradient by severity; overflow past limit gets hazard stripes)
            if ($gamePx -gt 0) {
                if ($est.Severity -eq "over" -and $limitPx -gt $osPx -and $totPx -gt $limitPx) {
                    $fitW = $limitPx - $osPx
                    if ($fitW -gt 0) {
                        $rFit = New-Object System.Drawing.Rectangle((1 + $osPx), 1, $fitW, $innerH)
                        $bFit = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rFit, $colAccent, $colAccent2, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
                        try { $g.FillRectangle($bFit, $rFit) } finally { $bFit.Dispose() }
                    }
                    $ovW = $totPx - $limitPx
                    if ($ovW -gt 0) {
                        $rOv = New-Object System.Drawing.Rectangle((1 + $limitPx), 1, $ovW, $innerH)
                        $bOv = New-Object System.Drawing.Drawing2D.HatchBrush(
                            [System.Drawing.Drawing2D.HatchStyle]::BackwardDiagonal,
                            [System.Drawing.Color]::FromArgb(130, 26, 44),
                            [System.Drawing.Color]::FromArgb(214, 72, 92)
                        )
                        try { $g.FillRectangle($bOv, $rOv) } finally { $bOv.Dispose() }
                    }
                } else {
                    $c1 = $colOkFg; $c2 = [System.Drawing.Color]::FromArgb(45, 196, 128)
                    if ($est.Severity -eq "warn") {
                        $c1 = $colAccent; $c2 = $colWarnFg
                    } elseif ($est.Severity -eq "over") {
                        $c1 = $colAccent2; $c2 = $colErrFg
                    } elseif ($est.Severity -eq "unknown") {
                        $c1 = $colAccent; $c2 = $colAccent2
                    }
                    $rGame = New-Object System.Drawing.Rectangle((1 + $osPx), 1, $gamePx, $innerH)
                    $bGame = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rGame, $c1, $c2, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal)
                    try { $g.FillRectangle($bGame, $rGame) } finally { $bGame.Dispose() }
                }
            }

            # Separator between OS & Game segments
            if ($osPx -gt 2 -and $osPx -lt ($innerW - 2)) {
                $pSep = New-Object System.Drawing.Pen($colBg, 1)
                try { $g.DrawLine($pSep, (1 + $osPx), 1, (1 + $osPx), ($h - 2)) } finally { $pSep.Dispose() }
            }

            # GPU limit marker (or 90% headroom tick when under limit)
            if ($gpuGb -gt 0) {
                if ($totGb -gt $gpuGb -and $limitPx -gt 2 -and $limitPx -lt ($innerW - 2)) {
                    $pLim = New-Object System.Drawing.Pen($colText, 2)
                    try { $g.DrawLine($pLim, (1 + $limitPx), 1, (1 + $limitPx), ($h - 2)) } finally { $pLim.Dispose() }
                } else {
                    $safe90X = [int][Math]::Round(0.90 * $innerW)
                    $pTick = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(140, 203, 185, 166), 1)
                    $pTick.DashStyle = [System.Drawing.Drawing2D.DashStyle]::Dot
                    try { $g.DrawLine($pTick, (1 + $safe90X), 2, (1 + $safe90X), ($h - 3)) } finally { $pTick.Dispose() }
                }
            }

            # Crisp micro-labels inside bar segments (high-contrast Espresso ink on light fills)
            $barFont = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)
            $bInkDark = New-Object System.Drawing.SolidBrush($colAccentFg)
            $bInkLite = New-Object System.Drawing.SolidBrush($colText)
            try {
                if ($osPx -ge 26) {
                    $g.DrawString("OS", $barFont, $bInkLite, 4, 2)
                }
                if ($gamePx -ge 104) {
                    $lblInside = "~$($est.GameGb) GB Game"
                    $g.DrawString($lblInside, $barFont, $bInkDark, (6 + $osPx), 2)
                }
                if ($est.Severity -eq "over" -and $gpuGb -gt 0 -and ($totPx - $limitPx) -ge 88) {
                    $ovLbl = "+$($est.OverflowGb) GB OVER"
                    $ovSz = $g.MeasureString($ovLbl, $barFont)
                    $bPill = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(185, 24, 14, 16))
                    try {
                        $g.FillRectangle($bPill, (5 + $limitPx), 2, ([int]$ovSz.Width + 4), ($innerH - 2))
                    } finally { $bPill.Dispose() }
                    $g.DrawString($ovLbl, $barFont, $bInkLite, (7 + $limitPx), 2)
                }
            } finally {
                $bInkLite.Dispose(); $bInkDark.Dispose(); $barFont.Dispose()
            }
        }
        $g.DrawRectangle($pBorder, 0, 0, ($w - 1), ($h - 1))
    } finally {
        $pBorder.Dispose(); $bTrack.Dispose()
    }
})

# ==============================================================================
# Persistent Bottom Action Footer (Live Readiness + Keys + Launch CTA)
# ==============================================================================
$pnlFootLine = New-Object System.Windows.Forms.Panel
$pnlFootLine.Location = New-Object System.Drawing.Point(20, 670)
$pnlFootLine.Size = New-Object System.Drawing.Size(1000, 1)
$pnlFootLine.BackColor = $colBorder
$form.Controls.Add($pnlFootLine)

$lblFooterStatus = New-Object System.Windows.Forms.Label
$lblFooterStatus.UseMnemonic = $false
$lblFooterStatus.AutoEllipsis = $true
$lblFooterStatus.Location = New-Object System.Drawing.Point(20, 678)
$lblFooterStatus.Size = New-Object System.Drawing.Size(620, 20)
$lblFooterStatus.Font = $fontBtn
$lblFooterStatus.ForeColor = $colAccent
$form.Controls.Add($lblFooterStatus)

$lblKeys = New-Object System.Windows.Forms.Label
$lblKeys.UseMnemonic = $false
$lblKeys.Text = "In-Game Keys:  F9 = Perf Overlay   |   F10 = Settings Menu   |   F7 = First Person`r`nPre-compile: Wait for the top shader bar to hit 100% before pressing inputs."
$lblKeys.Font = $fontSmall
$lblKeys.ForeColor = $colMuted
$lblKeys.Location = New-Object System.Drawing.Point(20, 700)
$lblKeys.Size = New-Object System.Drawing.Size(620, 34)
$form.Controls.Add($lblKeys)

$btnLaunchDiag = New-Object System.Windows.Forms.Button
$btnLaunchDiag.Text = "LAUNCH DIAG"
$btnLaunchDiag.Font = $fontBtn
$btnLaunchDiag.Location = New-Object System.Drawing.Point(650, 680)
$btnLaunchDiag.Size = New-Object System.Drawing.Size(124, 48)
$btnLaunchDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLaunchDiag.FlatAppearance.BorderColor = $colWarnFg
$btnLaunchDiag.BackColor = $colWarnBg
$btnLaunchDiag.ForeColor = $colWarnFg
$btnLaunchDiag.Visible = $false
$btnLaunchDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnLaunchDiag)

$btnLaunch = New-Object System.Windows.Forms.Button
$btnLaunch.Text = "LAUNCH GAME"
$btnLaunch.Font = $fontLaunch
$btnLaunch.Location = New-Object System.Drawing.Point(784, 680)
$btnLaunch.Size = New-Object System.Drawing.Size(236, 48)
$btnLaunch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnLaunch.FlatAppearance.BorderSize = 0
$btnLaunch.BackColor = $colLaunch
$btnLaunch.ForeColor = $colAccentFg
$btnLaunch.Cursor = [System.Windows.Forms.Cursors]::Hand
$form.Controls.Add($btnLaunch)

# ==============================================================================
# Tab Switching, Readiness Sync & Pre-Boot In-Game Settings Helpers
# ==============================================================================
function Select-LauncherTab([ValidateSet("setup", "play", "advanced", "mods")][string]$TabId, [switch]$UserClicked) {
    $script:activeTab = $TabId
    if ($UserClicked -and $TabId -ne "setup" -and $script:prefs -and -not $script:prefs.setupSeen) {
        $script:prefs.setupSeen = $true
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    Invoke-LockedRedraw $form {
        $tabSetup.Visible = ($TabId -eq "setup")
        $tabPlay.Visible  = ($TabId -eq "play")
        $tabAdv.Visible   = ($TabId -eq "advanced")
        $tabMods.Visible  = ($TabId -eq "mods")

        foreach ($pair in @(
            @{ Id = "setup";    Btn = $btnTabSetup },
            @{ Id = "play";     Btn = $btnTabPlay },
            @{ Id = "advanced"; Btn = $btnTabAdv },
            @{ Id = "mods";     Btn = $btnTabMods }
        )) {
            $isAct = ($pair.Id -eq $TabId)
            if ($isAct) {
                $pair.Btn.BackColor = $colAccent
                $pair.Btn.ForeColor = $colAccentFg
                $pair.Btn.FlatAppearance.BorderColor = $colAccent
            } else {
                $pair.Btn.BackColor = $colBtnSec
                $pair.Btn.ForeColor = $colMuted
                $pair.Btn.FlatAppearance.BorderColor = $colBorder
            }
        }
    }
    if ($TabId -eq "advanced") {
        Reload-InGameSettingsControls
        Sync-AdvOverridesFromPrefs
        if (Get-Command Update-VramBudgetUi -ErrorAction SilentlyContinue) { Update-VramBudgetUi }
    } elseif ($TabId -eq "mods") {
        if (Get-Command Refresh-ModsTabUi -ErrorAction SilentlyContinue) { Refresh-ModsTabUi }
    }
}

$script:suppressVramEvents = $false

function Invoke-VramTrimToFit {
    $est = $script:lastVramEst
    $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
    if ($gpuGb -le 0) { return $false }

    # Snapshot current settings for 1-click Undo (`01-vodka 164d9fa`)
    $curIg = Get-LiveInGameSelectionMap
    $igSnap = @{}
    foreach ($k in @("frame_generation", "upscaler_mode", "texture_detail", "ray_tracing", "resolution", "graphics")) {
        $igSnap[$k] = if ($curIg.ContainsKey($k)) { [string]$curIg[$k] } else { "default" }
    }
    $script:vramTrimUndoState = [PSCustomObject]@{
        Preset            = $script:selectedPreset
        Resolution        = [string]$script:prefs.resolution
        KeptMipsMb        = [string]$script:prefs.keptMipsMb
        DrawScale         = [int]$script:prefs.drawScale
        CrowdDensity      = [int]$script:prefs.crowdDensity
        TrafficDensity    = [int]$script:prefs.trafficDensity
        EnableMfgUnlocker = [bool]$script:prefs.enableMfgUnlocker
        Compact6Gb        = if ($script:prefs.PSObject.Properties['compact6Gb']) { [bool]$script:prefs.compact6Gb } else { $false }
        InGamePicture     = $igSnap
    }

    if ($script:selectedPreset -eq "ingame") {
        $picWork = @{}
        foreach ($k in $igSnap.Keys) { $picWork[$k] = $igSnap[$k] }
        $stepChanges = @(
            @{ Key = "frame_generation"; Val = "off" },
            @{ Key = "graphics";         Val = "default" },
            @{ Key = "upscaler_mode";    Val = "balanced" },
            @{ Key = "texture_detail";   Val = "1 level down" },
            @{ Key = "ray_tracing";      Val = "reduced" },
            @{ Key = "upscaler_mode";    Val = "performance" },
            @{ Key = "texture_detail";   Val = "2 levels down" },
            @{ Key = "resolution";       Val = "1920x1080" },
            @{ Key = "ray_tracing";      Val = "off" }
        )
        $simIg = @{}
        foreach ($k in $curIg.Keys) { $simIg[$k] = $curIg[$k] }
        foreach ($st in $stepChanges) {
            $checkNow = Get-PresetVramEstimate -PresetId "ingame" -GpuVramGb $gpuGb -InGameMap $simIg -SkipRecLookup
            if ($checkNow.Severity -ne "over") { break }
            $simIg[$st.Key] = $st.Val
            $picWork[$st.Key] = $st.Val
        }
        try {
            Save-SettingsIniSections -PictureUpdates $picWork -UntestedUpdates @{}
            Reload-InGameSettingsControls
        } catch {}
    } else {
        $script:prefs.enableMfgUnlocker = $false
        $script:prefs.resolution = "default"
        $script:prefs.keptMipsMb = "auto"
        $script:prefs.drawScale = 100
        $script:prefs.crowdDensity = 100
        $script:prefs.trafficDensity = 100
        Sync-AdvOverridesFromPrefs
        $checkPreset = Get-PresetVramEstimate -PresetId $script:selectedPreset -GpuVramGb $gpuGb
        if ($checkPreset.Severity -eq "over") {
            $nextPreset = if ($checkPreset.RecommendedPreset) { $checkPreset.RecommendedPreset } else { "maxfps" }
            if ($gpuGb -le 6.5) { $script:prefs.compact6Gb = $true }
            Update-PresetCards $nextPreset
        }
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    Update-VramBudgetUi
    return $true
}

function Invoke-VramUndoTrim {
    $snap = $script:vramTrimUndoState
    if (-not $snap) { return $false }
    $script:vramTrimUndoState = $null
    $script:prefs.resolution = $snap.Resolution
    $script:prefs.keptMipsMb = $snap.KeptMipsMb
    $script:prefs.drawScale = $snap.DrawScale
    $script:prefs.crowdDensity = $snap.CrowdDensity
    $script:prefs.trafficDensity = $snap.TrafficDensity
    $script:prefs.enableMfgUnlocker = $snap.EnableMfgUnlocker
    if ($script:prefs.PSObject.Properties['compact6Gb']) { $script:prefs.compact6Gb = $snap.Compact6Gb }
    if ($snap.Preset -eq "ingame" -and $snap.InGamePicture) {
        try {
            Save-SettingsIniSections -PictureUpdates $snap.InGamePicture -UntestedUpdates @{}
            Reload-InGameSettingsControls
        } catch {}
    }
    Sync-AdvOverridesFromPrefs
    Update-PresetCards $snap.Preset
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    Update-VramBudgetUi
    return $true
}

function Update-VramBudgetUi {
    if (-not $pnlVramBar) { return }
    $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
    $ov = Get-LivePresetOverridesObj
    $ig = Get-LiveInGameSelectionMap

    # Update all preset card VRAM pills at once so the user can compare every preset at a glance
    if ($script:cardMap) {
        foreach ($pidKey in $script:cardMap.Keys) {
            $cEntry = $script:cardMap[$pidKey]
            if (-not $cEntry.PSObject.Properties['Vram'] -or -not $cEntry.Vram) { continue }
            $ce = Get-PresetVramEstimate -PresetId $pidKey -GpuVramGb $gpuGb -OverridesObj $ov -InGameMap $ig -SkipRecLookup
            $badgeTxt = switch ($ce.Severity) {
                "ok"      { "~$($ce.TotalGb) GB [OK]" }
                "warn"    { "~$($ce.TotalGb) GB [TIGHT]" }
                "over"    { "~$($ce.TotalGb) GB [OVER]" }
                default   { "~$($ce.TotalGb) GB est" }
            }
            $badgeCol = switch ($ce.Severity) {
                "ok"      { $colOkFg }
                "warn"    { $colWarnFg }
                "over"    { $colErrFg }
                default   { $colMuted }
            }
            $cEntry.Vram.Text = $badgeTxt
            $cEntry.Vram.ForeColor = $badgeCol
        }
    }

    $est = Get-PresetVramEstimate -PresetId $script:selectedPreset -GpuVramGb $gpuGb -OverridesObj $ov -InGameMap $ig
    $script:lastVramEst = $est

    $lblVramMeta.Text = $est.SummaryLine
    $lblVramStatus.Text = $est.StatusLine
    $btnVramAction.Text = "VRAM Breakdown..."
    switch ($est.Severity) {
        "ok" {
            $pnlVramBar.BackColor = $colCard
            $lblVramTitle.ForeColor = $colAccent
            $lblVramStatus.ForeColor = $colOkFg
            $btnVramAction.BackColor = $colBtnSec
            $btnVramAction.ForeColor = $colText
            $btnVramAction.FlatAppearance.BorderColor = $colBorder
        }
        "warn" {
            $pnlVramBar.BackColor = $colWarnCard
            $lblVramTitle.ForeColor = $colWarnFg
            $lblVramStatus.ForeColor = $colWarnFg
            $btnVramAction.BackColor = $colWarnBg
            $btnVramAction.ForeColor = $colWarnFg
            $btnVramAction.FlatAppearance.BorderColor = $colWarnFg
        }
        "over" {
            $pnlVramBar.BackColor = $colErrCard
            $lblVramTitle.ForeColor = $colErrFg
            $lblVramStatus.ForeColor = $colErrFg
            $btnVramAction.BackColor = $colBtnBlue
            $btnVramAction.ForeColor = $colAccent
            $btnVramAction.FlatAppearance.BorderColor = $colErrFg
        }
        default {
            $pnlVramBar.BackColor = $colCard
            $lblVramTitle.ForeColor = $colAccent
            $lblVramStatus.ForeColor = $colMuted
            $btnVramAction.BackColor = $colBtnSec
            $btnVramAction.ForeColor = $colText
            $btnVramAction.FlatAppearance.BorderColor = $colBorder
        }
    }
    if ($btnVramTrim) {
        if ($null -ne $script:vramTrimUndoState) {
            $btnVramTrim.Visible = $true
            $btnVramTrim.Enabled = $true
            $btnVramTrim.Text = "Undo Trim"
            $btnVramTrim.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40)
            $btnVramTrim.ForeColor = $colText
            $btnVramTrim.FlatAppearance.BorderSize = 1
            $btnVramTrim.FlatAppearance.BorderColor = $colAccent2
            $picVramMeter.Size = New-Object System.Drawing.Size(690, 19)
        } elseif ($est.Severity -eq "over" -and $est.GpuVramGb -gt 0) {
            $btnVramTrim.Visible = $true
            $btnVramTrim.Enabled = $true
            $btnVramTrim.Text = "Trim to Fit"
            $btnVramTrim.BackColor = $colLaunch
            $btnVramTrim.ForeColor = $colAccentFg
            $btnVramTrim.FlatAppearance.BorderSize = 0
            $picVramMeter.Size = New-Object System.Drawing.Size(690, 19)
        } else {
            $btnVramTrim.Visible = $false
            $picVramMeter.Size = New-Object System.Drawing.Size(824, 19)
        }
    }
    $lblVramTitle.BackColor = $pnlVramBar.BackColor
    $lblVramMeta.BackColor = $pnlVramBar.BackColor
    $lblVramStatus.BackColor = $pnlVramBar.BackColor
    if ($picVramMeter) { $picVramMeter.Invalidate() }
    if (Get-Command Update-SetupReadinessState -ErrorAction SilentlyContinue) { Update-SetupReadinessState }
}

function Show-VramBreakdownDialog([string]$CaptureTo = "") {
    $est = $script:lastVramEst
    if (-not $est) {
        Update-VramBudgetUi
        $est = $script:lastVramEst
    }
    $vdlg = New-Object System.Windows.Forms.Form
    $vdlg.Text = "Estimated VRAM Breakdown"
    $vdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $vdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $vdlg.ClientSize = New-Object System.Drawing.Size(660, 492)
    $vdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $vdlg.MaximizeBox = $false
    $vdlg.MinimizeBox = $false
    $vdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $vdlg.BackColor = $colBg
    $vdlg.ForeColor = $colText
    Enable-DarkTitleBar $vdlg
    Set-DoubleBuffered $vdlg

    $vTit = New-Object System.Windows.Forms.Label
    $vTit.UseMnemonic = $false
    $vTit.Text = "VRAM Estimate: $(Get-FriendlyPresetName $est.PresetId)"
    $vTit.Font = $fontCardTit
    $vTit.ForeColor = $colAccent
    $vTit.Location = New-Object System.Drawing.Point(18, 14)
    $vTit.AutoSize = $true
    $vdlg.Controls.Add($vTit)

    $vSub = New-Object System.Windows.Forms.Label
    $vSub.UseMnemonic = $false
    $vSub.Text = $est.StatusLine
    $vSub.Font = $fontBtn
    $vSub.ForeColor = if ($est.Severity -eq "over") { $colErrFg } elseif ($est.Severity -eq "warn") { $colWarnFg } elseif ($est.Severity -eq "ok") { $colOkFg } else { $colMuted }
    $vSub.Location = New-Object System.Drawing.Point(18, 40)
    $vSub.Size = New-Object System.Drawing.Size(624, 22)
    $vdlg.Controls.Add($vSub)

    $vBox = New-Object System.Windows.Forms.Panel
    $vBox.Location = New-Object System.Drawing.Point(18, 68)
    $vBox.Size = New-Object System.Drawing.Size(624, 268)
    $vBox.BackColor = $colCard
    $vBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $vBox.AutoScroll = $true
    Set-DoubleBuffered $vBox
    $vdlg.Controls.Add($vBox)

    $vFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak
    $ry = 8
    $rowIdx = 0
    foreach ($comp in $est.Components) {
        $detTxt = [string]$comp.Detail
        $detSz = [System.Windows.Forms.TextRenderer]::MeasureText($detTxt, $fontSmall, (New-Object System.Drawing.Size(458, 0)), $vFlags)
        $detH = [Math]::Max(18, ($detSz.Height + 5))
        $rowH = 6 + 19 + 3 + $detH + 6

        $row = New-Object System.Windows.Forms.Panel
        $row.Location = New-Object System.Drawing.Point(8, $ry)
        $row.Size = New-Object System.Drawing.Size(588, $rowH)
        $row.BackColor = $colInputBg

        $cName = New-Object System.Windows.Forms.Label
        $cName.UseMnemonic = $false
        $cName.UseCompatibleTextRendering = $false
        $cName.Text = $comp.Name
        $cName.Font = $fontBtn
        $cName.ForeColor = $colText
        $cName.Location = New-Object System.Drawing.Point(10, 6)
        $cName.Size = New-Object System.Drawing.Size(466, 19)
        $row.Controls.Add($cName)

        $cDet = New-Object System.Windows.Forms.Label
        $cDet.UseMnemonic = $false
        $cDet.UseCompatibleTextRendering = $false
        $cDet.Text = $detTxt
        $cDet.Font = $fontSmall
        $cDet.ForeColor = $colMuted
        $cDet.Location = New-Object System.Drawing.Point(10, 28)
        $cDet.Size = New-Object System.Drawing.Size(466, $detH)
        $row.Controls.Add($cDet)

        $mbVal = [int]$comp.Mb
        $sign = if ($mbVal -gt 0 -and $rowIdx -gt 0) { "+" } else { "" }
        $cVal = New-Object System.Windows.Forms.Label
        $cVal.UseMnemonic = $false
        $cVal.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $cVal.Text = "$sign$mbVal MiB"
        $cVal.Font = $fontBtn
        $cVal.ForeColor = if ($mbVal -lt 0) { $colOkFg } elseif ($mbVal -ge 1500 -and $rowIdx -gt 0) { $colErrFg } else { $colAccent }
        $cVal.Location = New-Object System.Drawing.Point(480, ([int][Math]::Max(8, [Math]::Floor(($rowH - 20) / 2))))
        $cVal.Size = New-Object System.Drawing.Size(98, 20)
        $row.Controls.Add($cVal)

        $vBox.Controls.Add($row)
        $ry += ($rowH + 6)
        $rowIdx++
    }

    $vNote = New-Object System.Windows.Forms.Label
    $vNote.UseMnemonic = $false
    $vNote.Text = "Composite estimate calibrated against $($est.CalibratedAgainst) ($($est.CalibratedDate)) Tour-Explosion runs (bin\vram-estimates.json). Real peak VRAM varies by city scene, browser/overlay usage, and driver heap."
    $vNote.Font = $fontSmall
    $vNote.ForeColor = $colMuted
    $vNote.Location = New-Object System.Drawing.Point(18, 344)
    $vNote.Size = New-Object System.Drawing.Size(624, 38)
    $vdlg.Controls.Add($vNote)

    $vTip = New-Object System.Windows.Forms.Label
    $vTip.UseMnemonic = $false
    $vTip.Text = if ($est.GpuVramGb -gt 0 -and $est.Severity -ne "ok") {
        "Tip: Recommended fit for your $($est.GpuVramGb) GB GPU is '$($est.RecommendedFriendly)' (~$($est.RecommendedTotalGb) GB), or drop Texture Detail (-1 level saves ~0.9 GB) / Ray Tracing in Tab 3."
    } else {
        "Tip: You can customize Texture Detail, Ray Tracing, Resolution, and Stream Budget in Tab 3 and watch the VRAM bar update live."
    }
    $vTip.Font = $fontSmall
    $vTip.ForeColor = if ($est.Severity -eq "over") { $colWarnFg } else { $colOkFg }
    $vTip.Location = New-Object System.Drawing.Point(18, 388)
    $vTip.Size = New-Object System.Drawing.Size(624, 38)
    $vdlg.Controls.Add($vTip)

    if ($est.GpuVramGb -gt 0 -and $est.Severity -eq "over" -and $est.RecommendedPreset -ne $script:selectedPreset) {
        $btnUseRec = New-Object System.Windows.Forms.Button
        $btnUseRec.UseMnemonic = $false
        $btnUseRec.Text = "Switch to $($est.RecommendedFriendly) (~$($est.RecommendedTotalGb) GB)"
        $btnUseRec.Font = $fontBtn
        $btnUseRec.Location = New-Object System.Drawing.Point(18, 442)
        $btnUseRec.Size = New-Object System.Drawing.Size(348, 32)
        $btnUseRec.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnUseRec.FlatAppearance.BorderSize = 0
        $btnUseRec.BackColor = $colLaunch
        $btnUseRec.ForeColor = $colAccentFg
        $btnUseRec.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnUseRec.Add_Click({
            Update-PresetCards $est.RecommendedPreset
            $vdlg.Close()
        })
        $vdlg.Controls.Add($btnUseRec)
    }

    $btnVClose = New-Object System.Windows.Forms.Button
    $btnVClose.Text = "Close"
    $btnVClose.Font = $fontBtn
    $btnVClose.Location = New-Object System.Drawing.Point(542, 442)
    $btnVClose.Size = New-Object System.Drawing.Size(100, 32)
    $btnVClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnVClose.FlatAppearance.BorderColor = $colBorder
    $btnVClose.BackColor = $colBtnSec
    $btnVClose.ForeColor = $colText
    $btnVClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnVClose.Add_Click({ $vdlg.Close() })
    $vdlg.Controls.Add($btnVClose)
    $vdlg.CancelButton = $btnVClose

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $vdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $vbmp = New-Object System.Drawing.Bitmap($vdlg.Width, $vdlg.Height)
            $vdlg.DrawToBitmap($vbmp, (New-Object System.Drawing.Rectangle(0, 0, $vdlg.Width, $vdlg.Height)))
            $vbmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $vbmp.Dispose()
            $vdlg.Close()
        })
    }

    [void]$vdlg.ShowDialog($form)
    $vdlg.Dispose()
}

function Update-SetupReadinessState {
    $missing = New-Object System.Collections.Generic.List[string]
    if (-not $script:buildState -or -not $script:buildState.HasNormal) { $missing.Add("Game Build") }
    if (-not $script:gameFolderState -or -not $script:gameFolderState.Valid) { $missing.Add("Game Folder") }
    if (-not $script:dllState -or -not $script:dllState.AllRequiredOk) { $missing.Add("Runtime DLLs") }
    if ($script:sysAudit -and -not $script:sysAudit.AllReqsOk) { $missing.Add("System Req") }

    $allReady = ($missing.Count -eq 0)
    $script:setupAllReady = $allReady

    $btnTabSetup.Text = if ($allReady) { "1. Setup & Req  [OK]" } else { "1. Setup & Req  [!]" }
    $hasGameUpd = ($script:gameUpdateInfo -and $script:gameUpdateInfo.updateAvailable -and $script:gameUpdateInfo.latestTag)
    if ($allReady) {
        if ($hasGameUpd) {
            $lblReadyPill.Text = "[UPDATE] Game release $($script:gameUpdateInfo.latestTag) available!"
            $lblReadyPill.ForeColor = $colOkFg
        } else {
            $lblReadyPill.Text = "[READY] All required setup checks passed"
            $lblReadyPill.ForeColor = $colOkFg
        }
        $lblSetupReadyMsg.Text = "All required checks passed - ready to launch!"
        $lblSetupReadyMsg.ForeColor = $colOkFg
        $btnGoPlay.BackColor = $colLaunch
        $btnGoPlay.ForeColor = $colAccentFg
        $btnGoPlay.FlatAppearance.BorderColor = $colLaunch
    } else {
        $missStr = ($missing -join ", ")
        $shortMiss = ($missing | ForEach-Object { $_ -replace '^Game ', '' -replace '^Runtime ', '' }) -join ", "
        $lblReadyPill.Text = "Setup needed: $shortMiss"
        $lblReadyPill.ForeColor = $colWarnFg
        $lblSetupReadyMsg.Text = "Missing: $missStr"
        $lblSetupReadyMsg.ForeColor = $colWarnFg
        $btnGoPlay.BackColor = $colBtnSec
        $btnGoPlay.ForeColor = $colText
        $btnGoPlay.FlatAppearance.BorderColor = $colBorder
    }

    if ($btnLaunchDiag) {
        $hasD = ($null -ne $script:buildState -and $script:buildState.HasDiag)
        $btnLaunchDiag.Visible = $hasD
        if ($hasD) {
            $dMm = if (Get-Command Get-BuildChannelMismatch -ErrorAction SilentlyContinue) { Get-BuildChannelMismatch $script:buildState } else { $null }
            $dShort = if ($script:buildState.DiagMeta -and $script:buildState.DiagMeta.tag) { Format-ShortBuildTag ([string]$script:buildState.DiagMeta.tag) 10 } else { "" }
            if ($dMm -and $dMm.IsMismatch) {
                $subLine = if ($dShort) { "$dShort ($($dMm.Badge))" } else { "local ($($dMm.Badge))" }
                $btnLaunchDiag.Text = "LAUNCH DIAG [!]`r`n$subLine"
                $btnLaunchDiag.Font = $fontCardTag
                if ($dMm.Kind -eq "diag_older") {
                    $btnLaunchDiag.BackColor = [System.Drawing.Color]::FromArgb(62, 24, 32)
                    $btnLaunchDiag.ForeColor = $colErrFg
                    $btnLaunchDiag.FlatAppearance.BorderColor = $colErrFg
                } else {
                    $btnLaunchDiag.BackColor = $colWarnBg
                    $btnLaunchDiag.ForeColor = $colWarnFg
                    $btnLaunchDiag.FlatAppearance.BorderColor = $colWarnFg
                }
                if ($script:advToolTip) {
                    $script:advToolTip.SetToolTip($btnLaunchDiag, "Version mismatch: $($dMm.ShortNote). Click to update Diagnostic or launch anyway.")
                }
            } else {
                $btnLaunchDiag.Text = if ($dShort) { "LAUNCH DIAG`r`n$dShort" } else { "LAUNCH DIAG" }
                $btnLaunchDiag.Font = if ($dShort) { $fontCardTag } else { $fontBtn }
                $btnLaunchDiag.BackColor = $colWarnBg
                $btnLaunchDiag.ForeColor = $colWarnFg
                $btnLaunchDiag.FlatAppearance.BorderColor = $colWarnFg
                if ($script:advToolTip) {
                    $matchTxt = if ($script:buildState.HasNormal) { " (matches Normal build)" } else { "" }
                    $script:advToolTip.SetToolTip($btnLaunchDiag, "Launch Diagnostic build: $($script:buildState.DiagLabel)$matchTxt")
                }
            }
        }
    }

    $presetFriendly = Get-FriendlyPresetName $script:selectedPreset
    $pipeFriendly = if ($script:selectedPipelineMode -eq "fast") { "Fast Mode" } else { "Pre-compile" }
    $vWarnPrefix = ""
    if ($script:lastVramEst -and $script:lastVramEst.Severity -eq "over" -and $script:lastVramEst.GpuVramGb -gt 0) {
        $ovStr = if ($script:lastVramEst.OverflowGb -gt 0) { "+$($script:lastVramEst.OverflowGb) GB" } else { "at cliff" }
        $vWarnPrefix = "[!] OVER VRAM ($ovStr)  |  "
    }
    if ($allReady) {
        $lblFooterStatus.Text = "${vWarnPrefix}Ready  |  Preset: $presetFriendly  |  Shaders: $pipeFriendly"
        $lblFooterStatus.ForeColor = if ($vWarnPrefix) { $colErrFg } else { $colOkFg }
    } else {
        $missDisp = if ($vWarnPrefix) { "Setup incomplete" } else { "Setup incomplete ($($missing -join ', '))" }
        $lblFooterStatus.Text = "${vWarnPrefix}${missDisp}  |  Preset: $presetFriendly"
        $lblFooterStatus.ForeColor = if ($vWarnPrefix) { $colErrFg } else { $colWarnFg }
    }
}

function Sync-AdvOverridesFromPrefs {
    $script:suppressVramEvents = $true
    try {
        $ri = [Array]::IndexOf($script:advResItems, [string]$script:prefs.resolution)
        $cmbAdvRes.SelectedIndex = if ($ri -ge 0) { $ri } else { 0 }
        $mi = [Array]::IndexOf($script:advMipsItems, [string]$script:prefs.keptMipsMb)
        $cmbAdvMips.SelectedIndex = if ($mi -ge 0) { $mi } else { 0 }
        $curTk = if ($script:prefs.PSObject.Properties['overlayTheme'] -and $script:prefs.overlayTheme) { [string]$script:prefs.overlayTheme } else { "buttercreme" }
        $ti = [Array]::IndexOf($script:advThemeKeys, $curTk)
        $cmbAdvTheme.SelectedIndex = if ($ti -ge 0) { $ti } else { 0 }
        $numAdvDraw.Value = [Math]::Max(50, [Math]::Min(200, [int]$script:prefs.drawScale))
        $numAdvCrowd.Value = [Math]::Max(0, [Math]::Min(150, [int]$script:prefs.crowdDensity))
        $numAdvTraffic.Value = [Math]::Max(0, [Math]::Min(150, [int]$script:prefs.trafficDensity))
        $numAdvStream.Value = [Math]::Max(0, [Math]::Min(16384, [int]$script:prefs.streamBudgetMb))
        $chkAdvUltimate.Checked = [bool]$script:prefs.ultimateEdition
        $chkAdvViceCity.Checked = [bool]$script:prefs.viceCityPack
        $chkAdvWideHud.Checked = [bool]$script:prefs.ultrawideEdgeHud
        $chkAdvMfg.Checked = [bool]$script:prefs.enableMfgUnlocker
        $chkAdvAutoMin.Checked = [bool]$script:prefs.autoMinimize
        $chkAdvBypassSetup.Checked = [bool]$script:prefs.bypassSetupTab
    } finally {
        $script:suppressVramEvents = $false
    }
}

function Reload-InGameSettingsControls {
    $script:suppressVramEvents = $true
    try {
        $sMap = Get-SettingsIniMap
        $mMap = Get-MenuStyleIniMap
        if (-not [string]::IsNullOrWhiteSpace($sMap.ReadError)) {
            $lblIniStatus.Text = "ERROR: $($sMap.ReadError)"
            $lblIniStatus.ForeColor = $colErrFg
        } else {
            $lblIniStatus.Text = if ($sMap.Exists) {
                "Loaded settings.ini" + $(if ($mMap.Exists) { " & menu_style.ini" } else { "" }) + " (changes apply before boot)"
            } else {
                "No settings.ini yet - defaults shown; click 'Save In-Game Settings' to create it."
            }
            $lblIniStatus.ForeColor = $colMuted
        }
        foreach ($ctl in $script:inGameControls) {
            $rawVal = $null
            if ($ctl.Store -eq "menu") {
                if ($mMap.Values.ContainsKey($ctl.Key)) { $rawVal = $mMap.Values[$ctl.Key] }
            } elseif ($ctl.Store -eq "untested") {
                if ($sMap.Untested.ContainsKey($ctl.Key)) { $rawVal = $sMap.Untested[$ctl.Key] }
            } else {
                if ($sMap.Picture.ContainsKey($ctl.Key)) { $rawVal = $sMap.Picture[$ctl.Key] }
            }
            $want = if (-not [string]::IsNullOrWhiteSpace($rawVal)) { $rawVal.Trim() } else { $ctl.Default }
            $pickIdx = -1
            for ($i = 0; $i -lt $ctl.Combo.Items.Count; $i++) {
                if (([string]$ctl.Combo.Items[$i]).Equals($want, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $pickIdx = $i; break
                }
            }
            if ($pickIdx -lt 0 -and -not [string]::IsNullOrWhiteSpace($rawVal)) {
                [void]$ctl.Combo.Items.Add($want)
                $pickIdx = $ctl.Combo.Items.Count - 1
            }
            $ctl.Combo.SelectedIndex = if ($pickIdx -ge 0) { $pickIdx } else { 0 }
        }
    } finally {
        $script:suppressVramEvents = $false
    }
}

function Save-InGameSettingsFromControls([switch]$SwitchToInGamePreset) {
    $picUpd = @{}
    $untUpd = @{}
    $menuUpd = @{}
    foreach ($ctl in $script:inGameControls) {
        $val = [string]$ctl.Combo.SelectedItem
        if ($ctl.Store -eq "menu") { $menuUpd[$ctl.Key] = $val }
        elseif ($ctl.Store -eq "untested") { $untUpd[$ctl.Key] = $val }
        else { $picUpd[$ctl.Key] = $val }
    }
    try {
        Save-SettingsIniSections -PictureUpdates $picUpd -UntestedUpdates $untUpd
        Save-MenuStyleIniValues -Updates $menuUpd
    } catch {
        $lblIniStatus.Text = "Save blocked: $($_.Exception.Message)"
        $lblIniStatus.ForeColor = $colErrFg
        [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, "settings.ini Safety Protection", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return
    }
    if ($SwitchToInGamePreset) {
        Update-PresetCards "ingame"
        Save-Prefs "ingame" $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    $lblIniStatus.Text = "Saved to data\7952987A\settings.ini & menu_style.ini" + $(if ($SwitchToInGamePreset) { " (Preset set to In-Game Menu Selections!)" } else { "!" })
    $lblIniStatus.ForeColor = $colOkFg
}

function Update-InlineSystemList {
    if (-not $pnlSysList -or -not $script:sysAudit) { return }
    Invoke-LockedRedraw $pnlSysList {
        $pnlSysList.Controls.Clear()
        $y = 4
        $items = @()
        foreach ($r in $script:sysAudit.ReqItems) { $items += $r }
        foreach ($p in $script:sysAudit.PerfItems) { $items += $p }
        foreach ($it in $items) {
            $row = New-Object System.Windows.Forms.Panel
            $row.Location = New-Object System.Drawing.Point(4, $y)
            $row.Size = New-Object System.Drawing.Size(440, 25)
            $row.BackColor = if ($it.Status -eq "FAIL") { $colErrCard } elseif ($it.Status -in @("WARN", "TIP")) { $colWarnCard } else { $colCard }

            $bdg = New-Object System.Windows.Forms.Label
            $bdg.UseMnemonic = $false
            $bdg.Text = "[" + $it.Status + "]"
            $bdg.Font = $fontCardTag
            $bdg.ForeColor = if ($it.Status -in @("PASS", "OK")) { $colOkFg } elseif ($it.Status -in @("WARN", "TIP")) { $colWarnFg } elseif ($it.Status -eq "INFO") { $colMuted } else { $colErrFg }
            $bdg.Location = New-Object System.Drawing.Point(6, 4)
            $bdg.Size = New-Object System.Drawing.Size(56, 17)
            $row.Controls.Add($bdg)

            $txt = New-Object System.Windows.Forms.Label
            $txt.UseMnemonic = $false
            $txt.AutoEllipsis = $true
            $txt.Text = "$($it.Name): $($it.Value)"
            $txt.Font = $fontSmall
            $txt.ForeColor = $colText
            $txt.Location = New-Object System.Drawing.Point(64, 4)
            $txt.Size = New-Object System.Drawing.Size(370, 17)
            $row.Controls.Add($txt)

            $pnlSysList.Controls.Add($row)
            $y += 27
        }
    }
}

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
    if (Get-Command Update-Rx9000StatusHint -ErrorAction SilentlyContinue) { Update-Rx9000StatusHint }
    if (Get-Command Update-VramBudgetUi -ErrorAction SilentlyContinue) { Update-VramBudgetUi }
    if (Get-Command Update-SetupReadinessState -ErrorAction SilentlyContinue) { Update-SetupReadinessState }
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
    if (Get-Command Update-SetupReadinessState -ErrorAction SilentlyContinue) { Update-SetupReadinessState }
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
    Update-InlineSystemList
    if (Get-Command Update-DevModeButtons -ErrorAction SilentlyContinue) { Update-DevModeButtons }
    if (Get-Command Update-VramBudgetUi -ErrorAction SilentlyContinue) { Update-VramBudgetUi }
    Update-SetupReadinessState
}

function Show-SystemCheckDialog([switch]$FocusBoosts, [string]$CaptureTo = "") {
    $script:gpuInfo = Get-GpuSummary
    $script:sysAudit = Get-SystemAudit $script:gpuInfo $txtGameDir.Text
    Update-SystemBar

    $sdlg = New-Object System.Windows.Forms.Form
    $sdlg.Text = "System Requirements & Performance Check"
    $sdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $sdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $sdlg.ClientSize = New-Object System.Drawing.Size(780, 700)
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
    $sTitle.Text = "ButterCreme - System Readiness & Performance Boosts"
    $sTitle.Font = $fontCardTit
    $sTitle.ForeColor = $colText
    $sTitle.Location = New-Object System.Drawing.Point(20, 14)
    $sTitle.AutoSize = $true
    $sdlg.Controls.Add($sTitle)

    $sSub = New-Object System.Windows.Forms.Label
    $sSub.UseMnemonic = $false
    $sSub.Text = "Checks required hardware (x86-64-v3 AVX2/SSE4.2, 64-bit OS, GPU, RAM) and optional performance boosts. Use the colored button inside any item to toggle or apply it directly."
    $sSub.Font = $fontSmall
    $sSub.ForeColor = $colMuted
    $sSub.Location = New-Object System.Drawing.Point(20, 40)
    $sSub.Size = New-Object System.Drawing.Size(740, 36)
    $sdlg.Controls.Add($sSub)

    $scroll = New-Object System.Windows.Forms.Panel
    $scroll.Location = New-Object System.Drawing.Point(20, 82)
    $scroll.Size = New-Object System.Drawing.Size(740, 548)
    $scroll.AutoScroll = $true
    $scroll.BackColor = $colBg
    Set-DoubleBuffered $scroll
    $sdlg.Controls.Add($scroll)

    $script:sysPerfHeaderY = 0

    $invokeCardAction = {
        param([string]$ActionId)
        $changed = $false
        switch ($ActionId) {
            "pagefile" {
                $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Set Windows Pagefile on $($env:SystemDrive) to System Managed (requires Admin UAC and a Windows reboot)?`r`n`r`nThis fixes OOM / paging file too small (error 1455) crashes.", "Set Pagefile System Managed", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                    if (Invoke-SetPagefileSystemManaged) {
                        $changed = $true
                        [System.Windows.Forms.MessageBox]::Show($sdlg, "Pagefile updated to System Managed. Please reboot Windows for the change to take effect.", "Pagefile Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                }
            }
            "devmode" {
                $dmNow = Get-WinDevModeStatus
                if (Invoke-PromptToggleWinDevMode -OwnerForm $sdlg -CurrentlyEnabled:($dmNow -and $dmNow.Enabled)) {
                    $changed = $true
                }
            }
            "hags" {
                $hNow = Get-HagsStatus
                if ($hNow -and -not $hNow.Supported) {
                    [System.Windows.Forms.MessageBox]::Show($sdlg, $hNow.Note, "Hardware GPU Scheduling (HAGS)", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                } elseif ($hNow -and $hNow.PendingReboot) {
                    [System.Windows.Forms.MessageBox]::Show($sdlg, $hNow.Note, "Hardware GPU Scheduling (HAGS)", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                } elseif (Invoke-PromptToggleHags -OwnerForm $sdlg -CurrentlyEnabled:($hNow -and $hNow.ConfiguredEnabled)) {
                    $changed = $true
                }
            }
            "highperf" {
                if (Set-HighPerfGpuBothExes) {
                    $changed = $true
                    [System.Windows.Forms.MessageBox]::Show($sdlg, "Registered bin\larp.exe, bin\larp-diag.exe (and bin\larp-bench.exe if present) as High Performance GPU in Windows Graphics Settings.", "High-Perf GPU Registered", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            }
            "gameconfigstore" {
                $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Register bin\larp.exe (and bin\larp-diag.exe if installed) as a game under HKCU\System\GameConfigStore\Children ('Remember this is a game')?`r`n`r`nStrictly per-user (HKCU, no Admin UAC). Helps Windows Game Mode and dual-CCD Ryzen X3D V-Cache core parking recognize this install.", "Register Game Mode (Opt-In)", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                    if (Register-GameConfigStoreExes) {
                        $changed = $true
                        [System.Windows.Forms.MessageBox]::Show($sdlg, "Registered ButterCreme under HKCU\System\GameConfigStore\Children for Windows Game Mode / X3D core parking.", "Game Mode Registered", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($sdlg, "Could not register under HKCU\System\GameConfigStore\Children (store unavailable or no game binary installed).", "Game Mode Registration", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    }
                }
            }
            "optimus_fix" {
                if (Set-HighPerfGpuBothExes) {
                    $changed = $true
                    $dgpuName = if ($script:gpuInfo -and $script:gpuInfo.Name) { $script:gpuInfo.Name } else { "your discrete GPU" }
                    [System.Windows.Forms.MessageBox]::Show($sdlg, "Optimus / Multi-GPU Fix applied!`r`n`r`nPinned bin\larp.exe, bin\larp-diag.exe, and bin\larp-bench.exe to High-Performance GPU (GpuPreference=2;) so Windows selects $dgpuName instead of the integrated GPU.", "Optimus GPU Preference Applied", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            }
            "hugepages" {
                $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Grant SeLockMemoryPrivilege ('Lock pages in memory') to your Windows account so ButterCreme can use 2 MiB Huge Pages for lower TLB miss overhead?`r`n`r`nRequires a one-time Administrator UAC prompt and a Windows sign-out / sign-in to take effect.", "Enable 2 MiB Huge Pages", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                    if (Invoke-GrantLargePagesPrivilege) {
                        $changed = $true
                        [System.Windows.Forms.MessageBox]::Show($sdlg, "SeLockMemoryPrivilege granted! Please sign out of Windows and sign back in once for 2 MiB Huge Pages to activate.", "Huge Pages Granted", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($sdlg, "Could not grant SeLockMemoryPrivilege (UAC cancelled or policy blocked).", "Huge Pages", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    }
                }
            }
            "clean_foreign_ini" {
                $fa = Test-ForeignSettingsIniAudit -GpuVramGb $script:gpuInfo.VramGb
                if (-not $fa.IsClean -and -not $fa.IsCorrupt) {
                    $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "$($fa.Summary)`r`n`r`nSave a SHA-256 byte-verified backup to data\backups\ and strip the foreign/risky keys from settings.ini?", "Clean Foreign settings.ini Keys", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                        $res = Invoke-CleanForeignSettingsIniWithBackup -GpuVramGb $script:gpuInfo.VramGb
                        if ($res.Ok) {
                            $changed = $true
                            Reload-InGameSettingsControls
                            Update-VramBudgetUi
                            [System.Windows.Forms.MessageBox]::Show($sdlg, "Removed $($res.RemovedCount) foreign/risky key(s).`r`nSHA-256 verified backup saved to:`r`n$($res.BackupDir)", "settings.ini Cleaned", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        } else {
                            [System.Windows.Forms.MessageBox]::Show($sdlg, "Cleanup aborted (settings.ini untouched): $($res.Message)", "Cleanup Aborted", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
                        }
                    }
                }
            }
            "optiscaler_park" {
                $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Park OptiScaler proxy DLL (.bc-off) so native ButterCreme upscalers run cleanly?`r`n`r`nYour OptiScaler.ini configuration will NOT be touched, and you can restore it anytime with 1 click.", "Park OptiScaler", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                    $res = Invoke-ToggleOptiScalerPark -Park $true
                    if ($res.Ok) {
                        $changed = $true
                        [System.Windows.Forms.MessageBox]::Show($sdlg, $res.Message, "OptiScaler Parked", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($sdlg, $res.Message, "OptiScaler Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    }
                }
            }
            "optiscaler_restore" {
                $res = Invoke-ToggleOptiScalerPark -Park $false
                if ($res.Ok) {
                    $changed = $true
                    [System.Windows.Forms.MessageBox]::Show($sdlg, $res.Message, "OptiScaler Restored", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                } else {
                    [System.Windows.Forms.MessageBox]::Show($sdlg, $res.Message, "OptiScaler Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                }
            }
            "park_root_d3d12" {
                $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Park foreign D3D12Core.dll sitting directly in bin\ to bin\D3D12Core.dll.bc-off so official bin\D3D12\D3D12Core.dll loads cleanly?", "Park Foreign Root D3D12Core.dll", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
                if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                    $res = Invoke-ParkForeignRootD3D12
                    if ($res.Ok) {
                        $changed = $true
                        [System.Windows.Forms.MessageBox]::Show($sdlg, $res.Message, "Foreign D3D12 Parked", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($sdlg, $res.Message, "Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                    }
                }
            }
            "nvheap" {
                if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf) -and -not (Test-Path -LiteralPath $larpDiagExe -PathType Leaf)) {
                    [System.Windows.Forms.MessageBox]::Show($sdlg, "Please download the Normal Game Build in Setup (Step 1) first before running the NVIDIA Shader Heap tool.", "Download Build First", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                } else {
                    $rec = $script:gpuInfo.RecHeapMb
                    $msg = "Apply the recommended NVIDIA Driver Shader Heap ($rec MiB) + Isolated Unlimited DXCache?`r`n`r`nYes = Apply Shader Heap ($rec MiB) + DXCache Isolation (recommended)`r`nNo  = Apply Shader Heap ($rec MiB) only`r`nCancel = Abort`r`n`r`nRequires a quick Administrator UAC prompt."
                    $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, $msg, "Fix NVIDIA Shader Heap & DXCache", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                        [void](Invoke-NvidiaHeapFix -TargetMb $rec -IsolateDxCache)
                        $changed = $true
                    } elseif ($ans -eq [System.Windows.Forms.DialogResult]::No) {
                        [void](Invoke-NvidiaHeapFix -TargetMb $rec)
                        $changed = $true
                    }
                }
            }
            "tdr" {
                $tdrNow = $script:sysAudit.Tdr
                if ($tdrNow -and $tdrNow.IsCustom) {
                    $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Reset TdrDelay and TdrDdiDelay back to Windows defaults (Admin UAC + reboot)?", "Reset GPU TDR Timeout", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                        if (Invoke-TdrAction -Mode "reset") {
                            $changed = $true
                            [System.Windows.Forms.MessageBox]::Show($sdlg, "TDR timeout reset to Windows defaults. Please reboot Windows to apply.", "TDR Reset", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        }
                    }
                } else {
                    $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Raise Windows GPU timeout (TdrDelay & TdrDdiDelay) to at least 10 seconds?`r`n`r`nRequires Admin UAC and a Windows reboot. Never lowers higher custom values and never modifies TdrLevel.", "Raise GPU TDR Timeout", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                        if (Invoke-TdrAction -Mode "raise") {
                            $changed = $true
                            [System.Windows.Forms.MessageBox]::Show($sdlg, "TDR timeout raised to 10s+. Please reboot Windows to apply.", "TDR Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                        }
                    }
                }
            }
            "foreign_shaders" {
                $sa = Test-ShaderReplaceAudit
                if (-not $sa.IsClean) {
                    $ans = [System.Windows.Forms.MessageBox]::Show($sdlg, "Remove $($sa.ForeignCount) unrecognized foreign file(s) from bin\shader-replace\?`r`n`r`nOfficial shipped ButterCreme shaders will not be touched.", "Remove Foreign Shaders", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
                    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                        $removed = 0
                        foreach ($fp in $sa.ForeignFiles) {
                            try { Remove-Item -LiteralPath $fp -Force -ErrorAction Stop; $removed++ } catch {}
                        }
                        $changed = $true
                        [System.Windows.Forms.MessageBox]::Show($sdlg, "Removed $removed foreign shader file(s).", "Cleanup Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                }
            }
        }
        if ($changed) {
            $script:gpuInfo = Get-GpuSummary
            Update-NvidiaBadge
            Update-SystemBar -Reprobe
            & $populateAudit
        }
    }

    $colActDisBg = [System.Drawing.Color]::FromArgb(62, 26, 40)
    $colActOkBg  = [System.Drawing.Color]::FromArgb(20, 46, 36)
    $colActWrnBg = [System.Drawing.Color]::FromArgb(72, 24, 34)

    $addAuditCard = {
        param($Item, [int]$YPos, [bool]$IsPerf)
        $wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak
        $cardW = 712
        $txtX = 76
        $btnW = 154
        $btnH = 30
        $hasAct = ($Item.PSObject.Properties['ActionId'] -and -not [string]::IsNullOrWhiteSpace([string]$Item.ActionId))
        $txtW = if ($hasAct) { 456 } else { 624 }
        $measureW = $txtW - 10

        $nmTxt = [string]($Item.Name + "  -  " + $Item.Value)
        $ntTxt = [string]$Item.Note
        $nmSz = [System.Windows.Forms.TextRenderer]::MeasureText($nmTxt, $fontBtn, (New-Object System.Drawing.Size($measureW, 0)), $wrapFlags)
        $ntSz = [System.Windows.Forms.TextRenderer]::MeasureText($ntTxt, $fontSmall, (New-Object System.Drawing.Size($measureW, 0)), $wrapFlags)
        $nmH = [Math]::Max(20, ($nmSz.Height + 4))
        $ntH = [Math]::Max(18, ($ntSz.Height + 6))
        $cardH = 8 + $nmH + 4 + $ntH + 8
        if ($hasAct) { $cardH = [Math]::Max(58, $cardH) }

        $pCard = New-Object System.Windows.Forms.Panel
        $pCard.Location = New-Object System.Drawing.Point(2, $YPos)
        $pCard.Size = New-Object System.Drawing.Size($cardW, $cardH)
        if ($IsPerf) {
            $pCard.BackColor = if ($Item.Status -eq "TIP") { $colWarnCard } else { $colCard }
        } else {
            $pCard.BackColor = if ($Item.Status -eq "FAIL") { $colErrCard } elseif ($Item.Status -eq "WARN") { $colWarnCard } else { $colCard }
        }
        $pCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

        $badge = New-Object System.Windows.Forms.Label
        $badge.UseMnemonic = $false
        $badge.Text = "[" + $Item.Status + "]"
        $badge.Font = $fontCardTag
        $badge.ForeColor = if ($Item.Status -in @("PASS", "OK")) { $colOkFg } elseif ($Item.Status -in @("WARN", "TIP")) { $colWarnFg } elseif ($Item.Status -eq "INFO") { $colMuted } else { $colErrFg }
        $badge.Location = New-Object System.Drawing.Point(10, 9)
        $badge.Size = New-Object System.Drawing.Size(62, 20)
        $pCard.Controls.Add($badge)

        $nm = New-Object System.Windows.Forms.Label
        $nm.UseMnemonic = $false
        $nm.UseCompatibleTextRendering = $false
        $nm.Text = $nmTxt
        $nm.Font = $fontBtn
        $nm.ForeColor = $colText
        $nm.Location = New-Object System.Drawing.Point($txtX, 8)
        $nm.Size = New-Object System.Drawing.Size($txtW, $nmH)
        $pCard.Controls.Add($nm)

        $nt = New-Object System.Windows.Forms.Label
        $nt.UseMnemonic = $false
        $nt.UseCompatibleTextRendering = $false
        $nt.Text = $ntTxt
        $nt.Font = $fontSmall
        $nt.ForeColor = if ($IsPerf -and $Item.Status -eq "TIP") { $colWarnFg } else { $colMuted }
        $nt.Location = New-Object System.Drawing.Point($txtX, (8 + $nmH + 4))
        $nt.Size = New-Object System.Drawing.Size($txtW, $ntH)
        $pCard.Controls.Add($nt)

        if ($hasAct) {
            $actBtn = New-Object System.Windows.Forms.Button
            $actBtn.UseMnemonic = $false
            $actBtn.Text = [string]$Item.ActionLabel
            $actBtn.Font = $fontCardTag
            $actBtn.Tag = [string]$Item.ActionId
            $actBtn.Location = New-Object System.Drawing.Point(($cardW - $btnW - 12), ([Math]::Max(10, [int][Math]::Floor(($cardH - $btnH) / 2))))
            $actBtn.Size = New-Object System.Drawing.Size($btnW, $btnH)
            $actBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $actBtn.Cursor = [System.Windows.Forms.Cursors]::Hand
            $aStyle = if ($Item.PSObject.Properties['ActionStyle']) { [string]$Item.ActionStyle } else { "enable" }
            switch ($aStyle) {
                "enable" {
                    $actBtn.BackColor = $colLaunch
                    $actBtn.ForeColor = $colAccentFg
                    $actBtn.FlatAppearance.BorderSize = 0
                }
                "disable" {
                    $actBtn.BackColor = $colActDisBg
                    $actBtn.ForeColor = $colText
                    $actBtn.FlatAppearance.BorderColor = $colAccent2
                }
                "ok" {
                    $actBtn.BackColor = $colActOkBg
                    $actBtn.ForeColor = $colOkFg
                    $actBtn.FlatAppearance.BorderColor = $colOkFg
                }
                "warn" {
                    $actBtn.BackColor = $colActWrnBg
                    $actBtn.ForeColor = $colErrFg
                    $actBtn.FlatAppearance.BorderColor = $colErrFg
                }
                default {
                    $actBtn.BackColor = $colBtnBlue
                    $actBtn.ForeColor = $colText
                    $actBtn.FlatAppearance.BorderColor = $colAccent
                }
            }
            $actBtn.Add_Click({
                param($s, $e)
                & $invokeCardAction ([string]$s.Tag)
            })
            $pCard.Controls.Add($actBtn)
        }

        $scroll.Controls.Add($pCard)
        return ($YPos + $cardH + 8)
    }

    $populateAudit = {
        $savedScrollY = 0
        try { $savedScrollY = -[int]$scroll.AutoScrollPosition.Y } catch {}
        Invoke-LockedRedraw $scroll {
            $scroll.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
            $scroll.Controls.Clear()
            $y = 4

            $h1 = New-Object System.Windows.Forms.Label
            $h1.UseMnemonic = $false
            $h1.Text = "REQUIRED HARDWARE & OS"
            $h1.Font = $fontSecTitle
            $h1.ForeColor = $colAccent
            $h1.Location = New-Object System.Drawing.Point(2, $y)
            $h1.AutoSize = $true
            $scroll.Controls.Add($h1)
            $y += 24

            foreach ($item in $script:sysAudit.ReqItems) {
                $y = & $addAuditCard $item $y $false
            }

            $y += 10
            $script:sysPerfHeaderY = [Math]::Max(0, ($y - 6))
            $h2 = New-Object System.Windows.Forms.Label
            $h2.UseMnemonic = $false
            $h2.Text = "PERFORMANCE BOOSTS & 1-CLICK TOGGLES (NOT REQUIRED)"
            $h2.Font = $fontSecTitle
            $h2.ForeColor = $colAccent
            $h2.Location = New-Object System.Drawing.Point(2, $y)
            $h2.AutoSize = $true
            $scroll.Controls.Add($h2)
            $y += 24

            foreach ($item in $script:sysAudit.PerfItems) {
                $y = & $addAuditCard $item $y $true
            }
        }
        if ($savedScrollY -gt 0) {
            try { $scroll.AutoScrollPosition = New-Object System.Drawing.Point(0, $savedScrollY) } catch {}
        }
    }

    $btnSysRefresh = New-Object System.Windows.Forms.Button
    $btnSysRefresh.Text = "Check Again"
    $btnSysRefresh.Font = $fontBtn
    $btnSysRefresh.Location = New-Object System.Drawing.Point(20, 644)
    $btnSysRefresh.Size = New-Object System.Drawing.Size(124, 34)
    $btnSysRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSysRefresh.FlatAppearance.BorderColor = $colBorder
    $btnSysRefresh.BackColor = $colBtnSec
    $btnSysRefresh.ForeColor = $colText
    $btnSysRefresh.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnSysRefresh)

    $btnSysCopy = New-Object System.Windows.Forms.Button
    $btnSysCopy.Text = "Copy Report"
    $btnSysCopy.Font = $fontBtn
    $btnSysCopy.Location = New-Object System.Drawing.Point(152, 644)
    $btnSysCopy.Size = New-Object System.Drawing.Size(124, 34)
    $btnSysCopy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSysCopy.FlatAppearance.BorderColor = $colAccent
    $btnSysCopy.BackColor = $colBtnBlue
    $btnSysCopy.ForeColor = $colText
    $btnSysCopy.Cursor = [System.Windows.Forms.Cursors]::Hand
    $sdlg.Controls.Add($btnSysCopy)

    $btnSysClose = New-Object System.Windows.Forms.Button
    $btnSysClose.Text = "Close"
    $btnSysClose.Font = $fontBtn
    $btnSysClose.Location = New-Object System.Drawing.Point(650, 644)
    $btnSysClose.Size = New-Object System.Drawing.Size(110, 34)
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
        $lines.Add("ButterCreme ($buildCommit) - System Check")
        $lines.Add("=== Requirements ===")
        foreach ($r in $script:sysAudit.ReqItems) { $lines.Add("[$($r.Status)] $($r.Name): $($r.Value)") }
        $lines.Add("=== Performance Boosts ===")
        foreach ($p in $script:sysAudit.PerfItems) { $lines.Add("[$($p.Status)] $($p.Name): $($p.Value) - $($p.Note)") }
        try {
            $esSys = Read-EngineSwitches -TargetBinDir $binDir
            if (@($esSys.Entries).Count -gt 0 -or @($esSys.Warnings).Count -gt 0) {
                $lines.Add("=== Engine Switches (bin\engine-switches.txt) ===")
                foreach ($e in @($esSys.Entries)) { $lines.Add((Format-EngineSwitchDisplay -Key $e.Key -Value $e.Value -IsUnset ([bool]$e.IsUnset))) }
                foreach ($w in @($esSys.Warnings)) { $lines.Add("[WARN] $w") }
            }
        } catch {}
        try {
            [System.Windows.Forms.Clipboard]::SetText(($lines -join "`r`n"))
            [System.Windows.Forms.MessageBox]::Show($sdlg, "System report copied to clipboard.", "Copied", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        } catch {}
    })

    $btnSysClose.Add_Click({ $sdlg.Close() })

    & $populateAudit
    if ($FocusBoosts -and [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $sdlg.Add_Shown({
            if ($script:sysPerfHeaderY -gt 0) {
                $scroll.AutoScrollPosition = New-Object System.Drawing.Point(0, $script:sysPerfHeaderY)
            }
        })
    }
    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $sdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $sbmp = New-Object System.Drawing.Bitmap($sdlg.Width, $sdlg.Height)
            $sdlg.DrawToBitmap($sbmp, (New-Object System.Drawing.Rectangle(0, 0, $sdlg.Width, $sdlg.Height)))
            $sbmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $sbmp.Dispose()

            $scrollY = if ($script:sysPerfHeaderY -gt 0) { $script:sysPerfHeaderY } else { 390 }
            $scroll.AutoScrollPosition = New-Object System.Drawing.Point(0, $scrollY)
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 80
            $sbmp2 = New-Object System.Drawing.Bitmap($sdlg.Width, $sdlg.Height)
            $sdlg.DrawToBitmap($sbmp2, (New-Object System.Drawing.Rectangle(0, 0, $sdlg.Width, $sdlg.Height)))
            $sbmp2.Save(($CaptureTo -replace '\.png$', '-scrolled.png'), [System.Drawing.Imaging.ImageFormat]::Png)
            $sbmp2.Dispose()
            $sdlg.Close()
        })
    }
    [void]$sdlg.ShowDialog($form)
    $sdlg.Dispose()
}

function Update-DevModeButtons {
    if (-not $btnPerfBoostsPlay) { return }
    $tipCount = if ($script:sysAudit -and $script:sysAudit.PerfTips) { @($script:sysAudit.PerfTips).Count } else { 0 }
    if ($tipCount -gt 0) {
        $btnPerfBoostsPlay.Text = "Performance Boosts ($tipCount)"
        $btnPerfBoostsPlay.BackColor = $colWarnBg
        $btnPerfBoostsPlay.ForeColor = $colWarnFg
        $btnPerfBoostsPlay.FlatAppearance.BorderColor = $colWarnFg
    } else {
        $btnPerfBoostsPlay.Text = "Performance Boosts [OK]"
        $btnPerfBoostsPlay.BackColor = $colBtnSec
        $btnPerfBoostsPlay.ForeColor = $colOkFg
        $btnPerfBoostsPlay.FlatAppearance.BorderColor = $colOkFg
    }
}

function Invoke-PromptToggleHags {
    param(
        [System.Windows.Forms.IWin32Window]$OwnerForm = $form,
        [bool]$CurrentlyEnabled = $false
    )
    $wantEnable = (-not $CurrentlyEnabled)
    $title = if ($wantEnable) { "Enable Hardware GPU Scheduling (HAGS)" } else { "Disable Hardware GPU Scheduling (HAGS)" }
    $msg = if ($wantEnable) {
        "Enable Windows Hardware-Accelerated GPU Scheduling (HAGS, HwSchMode=2)?`r`n`r`nUnlocks DLSS Frame Generation and lets the GPU manage its own command scheduling for lower present latency.`r`n`r`nRequires Admin UAC and a Windows reboot to take effect. You can toggle it back off anytime from this same button."
    } else {
        "Disable Windows Hardware-Accelerated GPU Scheduling (HAGS, HwSchMode=1)?`r`n`r`nTurns HAGS OFF (can help troubleshoot driver/overlay stutters on some systems; note DLSS Frame Generation requires HAGS ON).`r`n`r`nRequires Admin UAC and a Windows reboot to take effect. You can re-enable it anytime from this same button."
    }
    $ans = [System.Windows.Forms.MessageBox]::Show($OwnerForm, $msg, $title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }

    if (Invoke-SetHags -Enable $wantEnable) {
        Update-SystemBar -Reprobe
        $doneText = if ($wantEnable) { "Hardware GPU Scheduling (HAGS) is now set to ENABLED (HwSchMode=2).`r`n`r`nPlease reboot Windows for the change to take effect." } else { "Hardware GPU Scheduling (HAGS) is now set to DISABLED (HwSchMode=1).`r`n`r`nPlease reboot Windows for the change to take effect." }
        [System.Windows.Forms.MessageBox]::Show($OwnerForm, $doneText, $title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return $true
    } else {
        [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Hardware GPU Scheduling (HAGS) was not changed (UAC cancelled or permission denied).", $title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $false
    }
}

function Invoke-PromptToggleWinDevMode {
    param(
        [System.Windows.Forms.IWin32Window]$OwnerForm = $form,
        [bool]$CurrentlyEnabled = $false
    )
    $wantEnable = (-not $CurrentlyEnabled)
    $title = if ($wantEnable) { "Enable Windows Developer Mode" } else { "Disable Windows Developer Mode" }
    $msg = if ($wantEnable) {
        "Enable Windows Developer Mode (requires Admin UAC)?`r`n`r`nLets ButterCreme turn off Windows' D3D12 background shader recompilation threads so they stop stealing CPU time during gameplay.`r`n`r`nTakes effect immediately (no reboot needed) and can be turned back off anytime with this same button."
    } else {
        "Disable Windows Developer Mode (requires Admin UAC)?`r`n`r`nTurns Windows Developer Mode back OFF immediately (no reboot needed). You can re-enable it anytime with this same button."
    }
    $ans = [System.Windows.Forms.MessageBox]::Show($OwnerForm, $msg, $title, [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }

    if (Invoke-SetWinDevMode -Enable $wantEnable) {
        Update-DevModeButtons
        Update-SystemBar -Reprobe
        $doneText = if ($wantEnable) { "Windows Developer Mode is now ENABLED! (No reboot needed.)" } else { "Windows Developer Mode is now DISABLED! (No reboot needed.)" }
        [System.Windows.Forms.MessageBox]::Show($OwnerForm, $doneText, $title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return $true
    } else {
        Update-DevModeButtons
        [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Windows Developer Mode was not changed (UAC cancelled or permission denied).", $title, [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $false
    }
}

function Update-Rx9000StatusHint {
    if (-not $script:gpuInfo -or -not ($script:gpuInfo.PSObject.Properties['IsAmdRx9000'] -and $script:gpuInfo.IsAmdRx9000)) { return }
    if (-not $lblNvStatus) { return }
    $rxAdj = Resolve-Rx9000RtLocalShadows -PresetName $script:selectedPreset -IsRx9000 $true
    $drvPart = if ($script:gpuInfo.PSObject.Properties['AmdDriverVersion'] -and $script:gpuInfo.AmdDriverVersion) { " | Adrenalin $($script:gpuInfo.AmdDriverVersion)" } else { "" }
    $lblNvStatus.Width = 336
    if ($rxAdj.Apply) {
        $lblNvStatus.Text = "RX 9000: auto rt_local_shadows=low (RT preset)"
        $lblNvStatus.ForeColor = $colAccent
        if ($script:advToolTip) {
            $script:advToolTip.SetToolTip($lblNvStatus, "$($rxAdj.Note)$drvPart")
        }
    } else {
        $lblNvStatus.Text = "RX 9000 (In-Game): F10 owns rt_local_shadows$drvPart"
        $lblNvStatus.ForeColor = $colOkFg
        if ($script:advToolTip) {
            $script:advToolTip.SetToolTip($lblNvStatus, "AMD RX 9000 (RDNA 4) detected$drvPart. In User-Defined (In-Game) mode, your F10 settings.ini is untouched; if you see blocky indoor shadows, set rt_local_shadows = low via Fix / Logs.")
        }
    }
}

function Update-NvidiaBadge {
    $script:gpuInfo = Get-GpuSummary
    if ($script:gpuInfo.IsNvidia -and $script:gpuInfo.PSObject.Properties['IsUnsupportedGtx'] -and $script:gpuInfo.IsUnsupportedGtx) {
        $lblNvStatus.Width = 336
        $lblNvStatus.Text = "NVIDIA GTX (Unsupported): RTX 20+ required"
        $lblNvStatus.ForeColor = $colErrFg
        $btnNvFix.Visible = $false
        if ($btnSysNvQuick) { $btnSysNvQuick.Visible = $false }
        if ($script:advToolTip -and $script:gpuInfo.GtxInfo) {
            $script:advToolTip.SetToolTip($lblNvStatus, $script:gpuInfo.GtxInfo.Detail)
        }
    } elseif ($script:gpuInfo.IsNvidia) {
        $lblNvStatus.Width = 212
        $btnNvFix.Visible = $true
        if ($btnSysNvQuick) { $btnSysNvQuick.Visible = $true }
        if ($script:gpuInfo.HeapOk) {
            $lblNvStatus.Text = "NVIDIA: " + $script:gpuInfo.HeapLabel
            $lblNvStatus.ForeColor = $colOkFg
            foreach ($nb in @($btnNvFix, $btnSysNvQuick)) {
                if (-not $nb) { continue }
                $nb.BackColor = $colBtnSec
                $nb.ForeColor = $colText
                $nb.FlatAppearance.BorderColor = $colBorder
            }
        } else {
            $lblNvStatus.Text = "NVIDIA: " + $script:gpuInfo.HeapLabel
            $lblNvStatus.ForeColor = $colWarnFg
            foreach ($nb in @($btnNvFix, $btnSysNvQuick)) {
                if (-not $nb) { continue }
                $nb.BackColor = $colWarnBg
                $nb.ForeColor = $colWarnFg
                $nb.FlatAppearance.BorderColor = $colWarnFg
            }
        }
    } elseif ($script:gpuInfo.PSObject.Properties['IsAmdRx9000'] -and $script:gpuInfo.IsAmdRx9000) {
        $btnNvFix.Visible = $false
        if ($btnSysNvQuick) { $btnSysNvQuick.Visible = $false }
        Update-Rx9000StatusHint
    } else {
        $lblNvStatus.Width = 336
        $lblNvStatus.Text = "GPU Ready: " + $script:gpuInfo.HeapLabel
        $lblNvStatus.ForeColor = $colOkFg
        $btnNvFix.Visible = $false
        if ($btnSysNvQuick) { $btnSysNvQuick.Visible = $false }
    }
}

function Update-DllStatus {
    $script:dllState = Test-RuntimeDlls $script:gpuInfo.IsNvidia
    $tags = @()
    foreach ($p in $script:dllState.Packs) {
        $mark = if ($p.Present) { "[OK]" } elseif ($p.Stale) { "[STALE]" } elseif ($p.Required) { "[MISSING]" } elseif ($p.VendorLocked) { "[NV ONLY]" } else { "[OPT]" }
        $short = switch ($p.Id) {
            "d3d12"   { "D3D12" }
            "dxc"     { "DXC" }
            "dlss"    { "DLSS" }
            "skodar"  { "Skodar" }
            "fsr"     { "FSR" }
            "xess"    { "XeSS" }
            "dittosr" { "DittoSR" }
            default   { $p.Id.ToUpperInvariant() }
        }
        $tags += "$mark $short"
    }
    $badgeLine = ($tags -join "  ")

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
    Update-SetupReadinessState
    return $script:dllState
}

function Update-GameFolderStatus([switch]$Persist) {
    $res = Test-GameFolder $txtGameDir.Text
    $script:gameFolderState = $res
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
            $lblGameStatus.Text = "ACTION REQUIRED: Click 'Browse Folder...' to point to your GTA VI game files folder."
            $lblGameStatus.ForeColor = $colWarnFg
            $pnlGame.BackColor = $colWarnCard
        }
        default {
            $lblGameStatus.Text = "NOT VALID: " + $res.Message
            $lblGameStatus.ForeColor = $colErrFg
            $pnlGame.BackColor = $colErrCard
        }
    }
    Update-SetupReadinessState
    return $res
}

function Show-RuntimeDllsDialog([switch]$TriggeredByLaunch) {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = if ($TriggeredByLaunch) { "Missing Required Runtime DLLs" } else { "Runtime DLLs & Upscaler / Frame Gen Manager" }
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(700, 620)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg
    $dlg.ForeColor = $colText
    Enable-DarkTitleBar $dlg

    $dTitle = New-Object System.Windows.Forms.Label
    $dTitle.UseMnemonic = $false
    $dTitle.Text = if ($TriggeredByLaunch) { "Required Runtime DLLs Are Missing" } else { "Download & Manage Upscalers, Frame Generators & Core SDKs" }
    $dTitle.Font = $fontCardTit
    $dTitle.ForeColor = if ($TriggeredByLaunch) { $colWarnFg } else { $colText }
    $dTitle.Location = New-Object System.Drawing.Point(20, 14)
    $dTitle.AutoSize = $true
    $dlg.Controls.Add($dTitle)

    $dIntro = New-Object System.Windows.Forms.Label
    $dIntro.UseMnemonic = $false
    $dIntro.Text = "Select any core SDK, upscaler, or frame generator below to download & verify into bin\. GPU manufacturer locks are noted per option. (Title TAAU and MVFG Frame Gen are built-in and need no download.)"
    $dIntro.Font = $fontSmall
    $dIntro.ForeColor = $colMuted
    $dIntro.Location = New-Object System.Drawing.Point(20, 40)
    $dIntro.Size = New-Object System.Drawing.Size(660, 38)
    $dlg.Controls.Add($dIntro)

    $pnlPacks = New-Object System.Windows.Forms.Panel
    $pnlPacks.Location = New-Object System.Drawing.Point(20, 84)
    $pnlPacks.Size = New-Object System.Drawing.Size(660, 376)
    $pnlPacks.BackColor = $colBg
    $pnlPacks.AutoScroll = $true
    $dlg.Controls.Add($pnlPacks)

    $chkMap = @{}
    $lblMap = @{}
    $rowY = 2
    $curState = Test-RuntimeDlls $script:gpuInfo.IsNvidia

    foreach ($p in $curState.Packs) {
        $row = New-Object System.Windows.Forms.Panel
        $row.Location = New-Object System.Drawing.Point(2, $rowY)
        $row.Size = New-Object System.Drawing.Size(634, 68)
        $row.BackColor = $colCard
        $row.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

        $cb = New-Object System.Windows.Forms.CheckBox
        $cb.UseMnemonic = $false
        $cb.Location = New-Object System.Drawing.Point(10, 8)
        $cb.Size = New-Object System.Drawing.Size(442, 22)
        $cb.Font = $fontBtn
        $cb.ForeColor = if ($p.VendorLocked) { $colMuted } else { $colText }
        $cb.Text = $p.Name
        $cb.Checked = ($p.Required -and -not $p.Present)
        if ($p.VendorLocked) {
            $cb.Tag = $p.Name
            $cb.Add_CheckedChanged({
                if ($this.Checked) {
                    $lockedPackName = [string]$this.Tag
                    [System.Windows.Forms.MessageBox]::Show(
                        $dlg,
                        "$lockedPackName is GPU manufacturer locked to NVIDIA RTX GPUs (detected: $($script:gpuInfo.Name)).`r`n`r`nThe game menu will block selecting NVIDIA-only options on non-NVIDIA GPUs, though you can still pre-stage DLLs if needed.",
                        "NVIDIA GPU Manufacturer Lock",
                        [System.Windows.Forms.MessageBoxButtons]::OK,
                        [System.Windows.Forms.MessageBoxIcon]::Warning
                    ) | Out-Null
                }
            })
        }
        $row.Controls.Add($cb)

        $st = New-Object System.Windows.Forms.Label
        $st.UseMnemonic = $false
        $st.Location = New-Object System.Drawing.Point(454, 9)
        $st.Size = New-Object System.Drawing.Size(170, 20)
        $st.Font = $fontCardTag
        $st.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $row.Controls.Add($st)

        $lockTag = New-Object System.Windows.Forms.Label
        $lockTag.UseMnemonic = $false
        $lockTag.Location = New-Object System.Drawing.Point(28, 30)
        $lockTag.Size = New-Object System.Drawing.Size(596, 16)
        $lockTag.Font = $fontCardTag
        $lockTag.ForeColor = if ($p.VendorLocked) { $colErrFg } elseif ($p.GpuLock -match 'NVIDIA') { $colWarnFg } else { $colAccent }
        $lockTag.Text = "GPU Compatibility: " + $p.GpuLock + "   |   " + $p.Source + " (" + $p.SizeHint + ")"
        $row.Controls.Add($lockTag)

        $info = New-Object System.Windows.Forms.Label
        $info.UseMnemonic = $false
        $info.Location = New-Object System.Drawing.Point(28, 47)
        $info.Size = New-Object System.Drawing.Size(596, 16)
        $info.Font = $fontSmall
        $info.ForeColor = $colMuted
        $info.Text = "Files: " + $p.Files
        $row.Controls.Add($info)

        $pnlPacks.Controls.Add($row)
        $chkMap[$p.Id] = $cb
        $lblMap[$p.Id] = $st
        $rowY += 74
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
            } elseif ($p.VendorLocked) {
                $stLbl.Text = "LOCKED (NVIDIA GPU)"
                $stLbl.ForeColor = $colErrFg
            } elseif ($p.Required) {
                $stLbl.Text = "MISSING (REQUIRED)"
                $stLbl.ForeColor = $colWarnFg
            } else {
                $stLbl.Text = "NOT INSTALLED (OPT)"
                $stLbl.ForeColor = $colMuted
            }
        }
        $btnDlMfg.Text = if ($s.HasMfg) { "Re-download MFG-Unlocker (Installed)" } else { "Download Optional MFG-Unlocker (MIT)..." }
        return $s
    }

    # Optional third-party MFG-Unlocker row (strictly opt-in)
    $pnlMfgOpt = New-Object System.Windows.Forms.Panel
    $pnlMfgOpt.Location = New-Object System.Drawing.Point(20, 468)
    $pnlMfgOpt.Size = New-Object System.Drawing.Size(660, 44)
    $pnlMfgOpt.BackColor = $colCard
    $pnlMfgOpt.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($pnlMfgOpt)

    $lblMfgOpt = New-Object System.Windows.Forms.Label
    $lblMfgOpt.UseMnemonic = $false
    $lblMfgOpt.Text = "Optional 3rd-party MIT Mod (NVIDIA RTX 30/40 ONLY | DLSS MFG): SHA-256 verified from dashdogy/MFG-Unlocker"
    $lblMfgOpt.Font = $fontSmall
    $lblMfgOpt.ForeColor = $colMuted
    $lblMfgOpt.Location = New-Object System.Drawing.Point(10, 6)
    $lblMfgOpt.Size = New-Object System.Drawing.Size(390, 32)
    $pnlMfgOpt.Controls.Add($lblMfgOpt)

    $btnDlMfg = New-Object System.Windows.Forms.Button
    $btnDlMfg.Text = "Download Optional MFG-Unlocker (MIT)..."
    $btnDlMfg.Font = $fontSmall
    $btnDlMfg.Location = New-Object System.Drawing.Point(406, 7)
    $btnDlMfg.Size = New-Object System.Drawing.Size(244, 28)
    $btnDlMfg.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDlMfg.FlatAppearance.BorderColor = $colBorder
    $btnDlMfg.BackColor = $colBtnSec
    $btnDlMfg.ForeColor = $colText
    $btnDlMfg.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlMfgOpt.Controls.Add($btnDlMfg)

    # Local DLSS Game Importer row (NVIDIA Authenticode verified, Steam libraryfolders.vdf + custom folder)
    $pnlDlssImp = New-Object System.Windows.Forms.Panel
    $pnlDlssImp.Location = New-Object System.Drawing.Point(20, 520)
    $pnlDlssImp.Size = New-Object System.Drawing.Size(660, 40)
    $pnlDlssImp.BackColor = $colCard
    $pnlDlssImp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($pnlDlssImp)

    $lblDlssImp = New-Object System.Windows.Forms.Label
    $lblDlssImp.UseMnemonic = $false
    $lblDlssImp.Text = "Have DLSS games installed? Import NVIDIA-signed nvngx_dlss/dlssd/dlssg locally (NVIDIA RTX):"
    $lblDlssImp.Font = $fontSmall
    $lblDlssImp.ForeColor = $colMuted
    $lblDlssImp.Location = New-Object System.Drawing.Point(10, 5)
    $lblDlssImp.Size = New-Object System.Drawing.Size(442, 30)
    $pnlDlssImp.Controls.Add($lblDlssImp)

    $btnImpLocalDlss = New-Object System.Windows.Forms.Button
    $btnImpLocalDlss.Text = "Import from Installed Games..."
    $btnImpLocalDlss.Font = $fontSmall
    $btnImpLocalDlss.Location = New-Object System.Drawing.Point(456, 5)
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
    $btnOpenBin.Location = New-Object System.Drawing.Point(20, 572)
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
    $btnRecheck.Location = New-Object System.Drawing.Point(154, 572)
    $btnRecheck.Size = New-Object System.Drawing.Size(114, 34)
    $btnRecheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRecheck.FlatAppearance.BorderColor = $colBorder
    $btnRecheck.BackColor = $colBtnSec
    $btnRecheck.ForeColor = $colText
    $btnRecheck.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnRecheck)

    $btnDlNow = New-Object System.Windows.Forms.Button
    $btnDlNow.Text = "Download Selected Packs"
    $btnDlNow.Font = $fontBtn
    $btnDlNow.Location = New-Object System.Drawing.Point(278, 572)
    $btnDlNow.Size = New-Object System.Drawing.Size(286, 34)
    $btnDlNow.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnDlNow.FlatAppearance.BorderSize = 0
    $btnDlNow.BackColor = $colLaunch
    $btnDlNow.ForeColor = $colAccentFg
    $btnDlNow.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnDlNow)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = "Close"
    $btnClose.Font = $fontSmall
    $btnClose.Location = New-Object System.Drawing.Point(574, 572)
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
            "MFG-Unlocker (dashdogy/MFG-Unlocker) is an OPTIONAL third-party MIT-licensed mod (NVIDIA RTX 30/40 GPUs ONLY), NOT an official NVIDIA file.`r`n`r`nIt will be SHA-256 verified and installed ONLY to bin\mfg\MFGUnlocker.dll (never active unless you enable it in Advanced / Tuning or F10).`r`n`r`nDownload and verify MFG-Unlocker now?",
            "Optional Third-Party Mod (MIT | NVIDIA RTX 30/40 Only)",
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
        foreach ($id in @("d3d12", "dxc", "dlss", "skodar", "fsr", "xess", "dittosr", "sdl3")) {
            if ($chkMap[$id] -and $chkMap[$id].Checked) { $picked += $id }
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

$script:gameUpdateInfo = $null

function Compare-SimpleSemVer([string]$A, [string]$B) {
    $cleanA = ($A -replace '^[^0-9]*', '') -replace '[^0-9.].*$', ''
    $cleanB = ($B -replace '^[^0-9]*', '') -replace '[^0-9.].*$', ''
    $partsA = @($cleanA -split '\.' | Where-Object { $_ -ne '' } | ForEach-Object { [int]$_ })
    $partsB = @($cleanB -split '\.' | Where-Object { $_ -ne '' } | ForEach-Object { [int]$_ })
    $maxLen = [Math]::Max($partsA.Count, $partsB.Count)
    for ($i = 0; $i -lt $maxLen; $i++) {
        $va = if ($i -lt $partsA.Count) { $partsA[$i] } else { 0 }
        $vb = if ($i -lt $partsB.Count) { $partsB[$i] } else { 0 }
        if ($va -gt $vb) { return 1 }
        if ($va -lt $vb) { return -1 }
    }
    return 0
}

$script:diagAssetCache = @{}

function Format-ShortBuildTag([string]$Tag, [int]$MaxLen = 10) {
    if ([string]::IsNullOrWhiteSpace($Tag)) { return "local" }
    $t = $Tag.Trim()
    if ($t.Length -le $MaxLen) { return $t }
    return ($t.Substring(0, [Math]::Max(3, $MaxLen - 2)) + "..")
}

function Get-BuildChannelMismatch($BuildState = $null) {
    $bs = if ($BuildState) { $BuildState } else { Get-InstalledBuildState }
    $empty = [PSCustomObject]@{
        IsMismatch   = $false
        Kind         = "match"
        Badge        = ""
        NormalTag    = ""
        NormalCommit = ""
        NormalLabel  = if ($bs) { [string]$bs.NormalLabel } else { "Not installed" }
        DiagTag      = ""
        DiagCommit   = ""
        DiagLabel    = if ($bs) { [string]$bs.DiagLabel } else { "Not installed" }
        PairKey      = ""
        ShortNote    = ""
    }
    if (-not $bs -or -not $bs.HasNormal -or -not $bs.HasDiag) { return $empty }

    $nTag = if ($bs.NormalMeta -and $bs.NormalMeta.tag) { ([string]$bs.NormalMeta.tag).Trim() } else { "" }
    $dTag = if ($bs.DiagMeta -and $bs.DiagMeta.tag) { ([string]$bs.DiagMeta.tag).Trim() } else { "" }
    $nCommit = if ($bs.NormalMeta -and $bs.NormalMeta.commit) { ([string]$bs.NormalMeta.commit).Trim() } else { "" }
    $dCommit = if ($bs.DiagMeta -and $bs.DiagMeta.commit) { ([string]$bs.DiagMeta.commit).Trim() } else { "" }
    if (-not $nCommit -and $bs.NormalLabel -match '\(([0-9a-fA-F]{6,40})\)') { $nCommit = $Matches[1] }
    if (-not $dCommit -and $bs.DiagLabel -match '\(([0-9a-fA-F]{6,40})\)') { $dCommit = $Matches[1] }

    $ntKey = ($nTag -replace '^[vV]', '').ToLowerInvariant()
    $dtKey = ($dTag -replace '^[vV]', '').ToLowerInvariant()
    $ncKey = $nCommit.ToLowerInvariant()
    $dcKey = $dCommit.ToLowerInvariant()

    $isMismatch = $false
    $kind = "match"
    if ($ntKey -and $dtKey) {
        if ($ntKey -ne $dtKey) {
            $isMismatch = $true
            $cmp = Compare-SimpleSemVer $ntKey $dtKey
            if ($cmp -gt 0) { $kind = "diag_older" }
            elseif ($cmp -lt 0) { $kind = "diag_newer" }
            else { $kind = "different" }
        } elseif ($ncKey -and $dcKey -and $ncKey -ne $dcKey) {
            $isMismatch = $true
            $kind = "different"
        }
    } elseif ($ntKey -or $dtKey) {
        if (-not ($ncKey -and $dcKey -and $ncKey -eq $dcKey)) {
            $isMismatch = $true
            $kind = "different"
        }
    } elseif ($ncKey -and $dcKey -and $ncKey -ne $dcKey) {
        $isMismatch = $true
        $kind = "different"
    }

    $badge = switch ($kind) {
        "diag_older" { "OLD" }
        "diag_newer" { "NEW" }
        "different"  { "DIFF" }
        default      { "" }
    }
    $nDisp = if ($nTag) { $nTag } elseif ($nCommit) { $nCommit } else { "local" }
    $dDisp = if ($dTag) { $dTag } elseif ($dCommit) { $dCommit } else { "local" }
    $shortNote = switch ($kind) {
        "diag_older" { "Diagnostic ($dDisp) is older than Normal ($nDisp)" }
        "diag_newer" { "Diagnostic ($dDisp) is newer than Normal ($nDisp)" }
        "different"  { "Diagnostic ($dDisp) differs from Normal ($nDisp)" }
        default      { "Matches Normal ($nDisp)" }
    }
    $pairKey = if ($isMismatch) { "$ntKey`:$ncKey|$dtKey`:$dcKey" } else { "" }

    return [PSCustomObject]@{
        IsMismatch   = $isMismatch
        Kind         = $kind
        Badge        = $badge
        NormalTag    = $nTag
        NormalCommit = $nCommit
        NormalLabel  = [string]$bs.NormalLabel
        DiagTag      = $dTag
        DiagCommit   = $dCommit
        DiagLabel    = [string]$bs.DiagLabel
        PairKey      = $pairKey
        ShortNote    = $shortNote
    }
}

function Get-PreferredSourceForNormalBuild($BuildState = $null) {
    $bs = if ($BuildState) { $BuildState } else { $script:buildState }
    if ($bs -and $bs.NormalMeta) {
        $src = if ($bs.NormalMeta.PSObject.Properties['source']) { [string]$bs.NormalMeta.source } else { "" }
        $ld = if ($bs.NormalMeta.PSObject.Properties['localDir']) { Normalize-FolderPath ([string]$bs.NormalMeta.localDir) } else { "" }
        if ($src -eq "local" -and $ld -and (Test-Path -LiteralPath $ld -PathType Container)) { return $ld }
        if ($src -eq "github") { return "" }
    }
    if ($script:prefs -and -not [string]::IsNullOrWhiteSpace($script:prefs.localReleaseSource)) {
        $pLoc = Normalize-FolderPath ([string]$script:prefs.localReleaseSource)
        if ($pLoc -and (Test-Path -LiteralPath $pLoc -PathType Container)) { return $pLoc }
    }
    return ""
}

function Test-TagHasDiagAsset([string]$Tag, [string]$LocalSourceDir = "", [switch]$ForceRefresh) {
    if ([string]::IsNullOrWhiteSpace($Tag)) {
        return [PSCustomObject]@{ Checked = $false; Found = $false; HasDiag = $false; SizeMb = 0; File = ""; Error = "No release tag"; SourceDir = $LocalSourceDir }
    }
    $cacheKey = ($Tag.Trim() + "|" + $LocalSourceDir.Trim()).ToLowerInvariant()
    if (-not $ForceRefresh -and $script:diagAssetCache -and $script:diagAssetCache.ContainsKey($cacheKey)) {
        return $script:diagAssetCache[$cacheKey]
    }
    $mArgs = @("-Action", "manifest", "-Tag", $Tag.Trim())
    if (-not [string]::IsNullOrWhiteSpace($LocalSourceDir)) { $mArgs += @("-LocalSource", $LocalSourceDir.Trim()) }
    $mfRes = Invoke-BuildJson $mArgs
    if (-not $mfRes) {
        return [PSCustomObject]@{ Checked = $false; Found = $false; HasDiag = $false; SizeMb = 0; File = ""; Error = "Could not query manifest.json"; SourceDir = $LocalSourceDir }
    }
    $hasDiag = $false
    $sizeMb = 0
    $file = ""
    if ($mfRes.found -and $mfRes.manifest -and $mfRes.manifest.assets -and $mfRes.manifest.assets.diag -and -not [string]::IsNullOrWhiteSpace($mfRes.manifest.assets.diag.file)) {
        $hasDiag = $true
        $file = [string]$mfRes.manifest.assets.diag.file
        if ($mfRes.manifest.assets.diag.sizeMb) { $sizeMb = [double]$mfRes.manifest.assets.diag.sizeMb }
    }
    $out = [PSCustomObject]@{
        Checked   = $true
        Found     = [bool]$mfRes.found
        HasDiag   = $hasDiag
        SizeMb    = $sizeMb
        File      = $file
        Error     = if ($mfRes.error) { [string]$mfRes.error } else { "" }
        SourceDir = $LocalSourceDir
    }
    if ($script:diagAssetCache) { $script:diagAssetCache[$cacheKey] = $out }
    return $out
}

function Show-DiagVersionMismatchDialog($Mismatch, $DiagAssetInfo = $null, [string]$ActionVerb = "Launch", [switch]$IncludeDontAsk, $Owner = $null, [string]$CaptureTo = "") {
    $isOlder = ($Mismatch.Kind -eq "diag_older")
    $isNewer = ($Mismatch.Kind -eq "diag_newer")
    $hasMatchDiag = ($null -ne $DiagAssetInfo -and [bool]$DiagAssetInfo.HasDiag -and -not [string]::IsNullOrWhiteSpace($Mismatch.NormalTag))
    $shortVerb = if ($ActionVerb -match 'Trace') { "Trace" } else { "Launch" }
    $shortNorm = Format-ShortBuildTag $Mismatch.NormalTag 10
    $shortDiag = Format-ShortBuildTag $Mismatch.DiagTag 10
    $normTitle = if ($Mismatch.NormalTag) { $Mismatch.NormalTag } else { $Mismatch.NormalLabel }
    $badgeWord = if ($isOlder) { "[OLDER]" } elseif ($isNewer) { "[NEWER]" } else { "[DIFFERENT]" }

    $dlgH = if ($IncludeDontAsk) { 306 } else { 278 }
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Diagnostic Build Version Mismatch"
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(564, $dlgH)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg
    $dlg.ForeColor = $colText
    Enable-DarkTitleBar $dlg
    Set-DoubleBuffered $dlg

    $hdr = New-Object System.Windows.Forms.Label
    $hdr.UseMnemonic = $false
    $hdr.AutoEllipsis = $true
    $hdr.Text = if ($isOlder) {
        "Diagnostic Build Is Older Than Your Normal Build"
    } elseif ($isNewer) {
        "Diagnostic Build Is Newer Than Your Normal Build"
    } else {
        "Diagnostic and Normal Builds Do Not Match"
    }
    $hdr.Font = $fontCardTit
    $hdr.ForeColor = if ($isOlder) { $colErrFg } else { $colWarnFg }
    $hdr.Location = New-Object System.Drawing.Point(20, 16)
    $hdr.Size = New-Object System.Drawing.Size(524, 22)
    $dlg.Controls.Add($hdr)

    $box = New-Object System.Windows.Forms.Panel
    $box.Location = New-Object System.Drawing.Point(20, 46)
    $box.Size = New-Object System.Drawing.Size(524, 62)
    $box.BackColor = $colWarnCard
    $box.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($box)

    $lblN = New-Object System.Windows.Forms.Label
    $lblN.UseMnemonic = $false
    $lblN.AutoEllipsis = $true
    $lblN.Text = "Normal Build     :  $($Mismatch.NormalLabel)"
    $lblN.Font = New-Object System.Drawing.Font("Consolas", 9.5)
    $lblN.ForeColor = $colOkFg
    $lblN.Location = New-Object System.Drawing.Point(12, 10)
    $lblN.Size = New-Object System.Drawing.Size(498, 20)
    $box.Controls.Add($lblN)

    $lblD = New-Object System.Windows.Forms.Label
    $lblD.UseMnemonic = $false
    $lblD.AutoEllipsis = $true
    $lblD.Text = "Diagnostic Build :  $($Mismatch.DiagLabel)   $badgeWord"
    $lblD.Font = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
    $lblD.ForeColor = if ($isOlder) { $colErrFg } else { $colWarnFg }
    $lblD.Location = New-Object System.Drawing.Point(12, 34)
    $lblD.Size = New-Object System.Drawing.Size(498, 20)
    $box.Controls.Add($lblD)

    $leadTxt = if ($isOlder) {
        "Normal and Diagnostic builds update independently and are allowed to differ, but launching an older Diagnostic build will not include fixes from $normTitle."
    } elseif ($isNewer) {
        "Normal and Diagnostic builds update independently and are allowed to differ. Double-check this is intentional before comparing runs or collecting bug reports."
    } else {
        "Normal and Diagnostic builds update independently and are allowed to differ. Double-check this is intentional before collecting logs or bug reports."
    }
    $availTxt = if ($hasMatchDiag) {
        $szPart = if ($DiagAssetInfo.SizeMb -gt 0) { " ({0:N1} MB)" -f $DiagAssetInfo.SizeMb } else { "" }
        "A matching Diagnostic package for $($Mismatch.NormalTag) is available$szPart."
    } elseif ($DiagAssetInfo -and $DiagAssetInfo.Checked -and $DiagAssetInfo.Found -and -not $DiagAssetInfo.HasDiag) {
        "Note: Release $($Mismatch.NormalTag) is a slim release and does not include a buttercreme-diag.zip package. You can still continue with $shortDiag or check Versions & Download."
    } elseif (-not [string]::IsNullOrWhiteSpace($Mismatch.NormalTag)) {
        "Could not check whether release $($Mismatch.NormalTag) includes a matching Diagnostic package (offline or unavailable). Open Versions & Download to inspect releases."
    } else {
        "Your Normal build has no release tag (local build). Open Versions & Download if you want to install a different Diagnostic release."
    }

    $lblBody = New-Object System.Windows.Forms.Label
    $lblBody.UseMnemonic = $false
    $lblBody.UseCompatibleTextRendering = $false
    $lblBody.Text = "$leadTxt`r`n`r`n$availTxt"
    $lblBody.Font = $fontBody
    $lblBody.ForeColor = $colText
    $lblBody.Location = New-Object System.Drawing.Point(20, 118)
    $lblBody.Size = New-Object System.Drawing.Size(524, 90)
    $dlg.Controls.Add($lblBody)

    $chkDontAsk = New-Object System.Windows.Forms.CheckBox
    $chkDontAsk.UseMnemonic = $false
    $chkDontAsk.Text = "Don't warn again for this exact version pair (re-alerts after any update)"
    $chkDontAsk.Font = $fontSmall
    $chkDontAsk.ForeColor = $colMuted
    $chkDontAsk.Location = New-Object System.Drawing.Point(20, 214)
    $chkDontAsk.AutoSize = $true
    $chkDontAsk.Checked = $false
    $chkDontAsk.Visible = [bool]$IncludeDontAsk
    $dlg.Controls.Add($chkDontAsk)

    $btnY = $dlgH - 54
    $script:diagMmChoice = "cancel"

    if ($hasMatchDiag) {
        $chgWord = if ($isNewer) { "Switch" } else { "Update" }
        $priTxt = if ($Mismatch.NormalTag.Length -le 9) { "$chgWord Diag to $($Mismatch.NormalTag) & $shortVerb" } else { "$chgWord Diag & $shortVerb" }
        $secTxt = if ($shortDiag -ne "local" -and $shortDiag.Length -le 9) { "$shortVerb $shortDiag Anyway" } else { "$shortVerb Diag Anyway" }

        $btnPri = New-Object System.Windows.Forms.Button
        $btnPri.UseMnemonic = $false
        $btnPri.Text = $priTxt
        $btnPri.Font = $fontBtn
        $btnPri.Location = New-Object System.Drawing.Point(20, $btnY)
        $btnPri.Size = New-Object System.Drawing.Size(244, 34)
        $btnPri.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnPri.FlatAppearance.BorderSize = 0
        $btnPri.BackColor = $colLaunch
        $btnPri.ForeColor = $colAccentFg
        $btnPri.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnPri.Add_Click({ $script:diagMmChoice = "update"; $dlg.Close() })
        $dlg.Controls.Add($btnPri)

        $btnSec = New-Object System.Windows.Forms.Button
        $btnSec.UseMnemonic = $false
        $btnSec.Text = $secTxt
        $btnSec.Font = $fontBtn
        $btnSec.Location = New-Object System.Drawing.Point(274, $btnY)
        $btnSec.Size = New-Object System.Drawing.Size(166, 34)
        $btnSec.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnSec.FlatAppearance.BorderColor = $colAccent
        $btnSec.BackColor = $colBtnBlue
        $btnSec.ForeColor = $colText
        $btnSec.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnSec.Add_Click({ $script:diagMmChoice = "launch"; $dlg.Close() })
        $dlg.Controls.Add($btnSec)

        $btnCan = New-Object System.Windows.Forms.Button
        $btnCan.Text = "Cancel"
        $btnCan.Font = $fontBtn
        $btnCan.Location = New-Object System.Drawing.Point(450, $btnY)
        $btnCan.Size = New-Object System.Drawing.Size(94, 34)
        $btnCan.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnCan.FlatAppearance.BorderColor = $colBorder
        $btnCan.BackColor = $colBtnSec
        $btnCan.ForeColor = $colText
        $btnCan.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnCan.Add_Click({ $script:diagMmChoice = "cancel"; $dlg.Close() })
        $dlg.Controls.Add($btnCan)
        $dlg.AcceptButton = $btnPri
        $dlg.CancelButton = $btnCan
    } else {
        $priTxt = if ($shortDiag -ne "local" -and $shortDiag.Length -le 9) { "$shortVerb $shortDiag Anyway" } else { "$shortVerb Diag Anyway" }

        $btnPri = New-Object System.Windows.Forms.Button
        $btnPri.UseMnemonic = $false
        $btnPri.Text = $priTxt
        $btnPri.Font = $fontBtn
        $btnPri.Location = New-Object System.Drawing.Point(20, $btnY)
        $btnPri.Size = New-Object System.Drawing.Size(196, 34)
        $btnPri.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnPri.FlatAppearance.BorderColor = $colWarnFg
        $btnPri.BackColor = $colWarnBg
        $btnPri.ForeColor = $colWarnFg
        $btnPri.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnPri.Add_Click({ $script:diagMmChoice = "launch"; $dlg.Close() })
        $dlg.Controls.Add($btnPri)

        $btnVer = New-Object System.Windows.Forms.Button
        $btnVer.UseMnemonic = $false
        $btnVer.Text = "Open Versions & Download..."
        $btnVer.Font = $fontBtn
        $btnVer.Location = New-Object System.Drawing.Point(226, $btnY)
        $btnVer.Size = New-Object System.Drawing.Size(214, 34)
        $btnVer.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnVer.FlatAppearance.BorderColor = $colAccent
        $btnVer.BackColor = $colBtnBlue
        $btnVer.ForeColor = $colText
        $btnVer.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnVer.Add_Click({ $script:diagMmChoice = "versions"; $dlg.Close() })
        $dlg.Controls.Add($btnVer)

        $btnCan = New-Object System.Windows.Forms.Button
        $btnCan.Text = "Cancel"
        $btnCan.Font = $fontBtn
        $btnCan.Location = New-Object System.Drawing.Point(450, $btnY)
        $btnCan.Size = New-Object System.Drawing.Size(94, 34)
        $btnCan.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnCan.FlatAppearance.BorderColor = $colBorder
        $btnCan.BackColor = $colBtnSec
        $btnCan.ForeColor = $colText
        $btnCan.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnCan.Add_Click({ $script:diagMmChoice = "cancel"; $dlg.Close() })
        $dlg.Controls.Add($btnCan)
        $dlg.AcceptButton = $btnPri
        $dlg.CancelButton = $btnCan
    }

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $dlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $dlg.Close()
        })
    }
    $parentWin = if ($Owner) { $Owner } else { $form }
    [void]$dlg.ShowDialog($parentWin)
    $res = [PSCustomObject]@{
        Action      = $script:diagMmChoice
        DontAskPair = [bool]$chkDontAsk.Checked
    }
    $dlg.Dispose()
    return $res
}

function Confirm-DiagLaunchVersion($Owner = $null, [string]$ActionVerb = "Launch") {
    if ($NoLaunch -or $SelfTest) { return $true }
    $bs = Update-BuildStatus
    $mm = Get-BuildChannelMismatch $bs
    if (-not $mm.IsMismatch) { return $true }
    if ($script:prefs -and -not [string]::IsNullOrWhiteSpace($mm.PairKey) -and ([string]$script:prefs.ignoredDiagMismatchPair) -eq $mm.PairKey) {
        return $true
    }

    $parentWin = if ($Owner) { $Owner } else { $form }
    $loc = Get-PreferredSourceForNormalBuild $bs
    $da = $null
    if (-not [string]::IsNullOrWhiteSpace($mm.NormalTag)) {
        $prevCur = $parentWin.Cursor
        $prevFoot = if ($lblFooterStatus) { $lblFooterStatus.Text } else { "" }
        $prevFootCol = if ($lblFooterStatus) { $lblFooterStatus.ForeColor } else { $colAccent }
        try {
            $parentWin.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
            if ($lblFooterStatus -and $parentWin -eq $form) {
                $lblFooterStatus.Text = "Checking if release $($mm.NormalTag) has a matching Diagnostic package..."
                $lblFooterStatus.ForeColor = $colAccent
            }
            [System.Windows.Forms.Application]::DoEvents()
            $da = Test-TagHasDiagAsset -Tag $mm.NormalTag -LocalSourceDir $loc
        } finally {
            $parentWin.Cursor = $prevCur
            if ($lblFooterStatus -and $parentWin -eq $form) {
                $lblFooterStatus.Text = $prevFoot
                $lblFooterStatus.ForeColor = $prevFootCol
            }
        }
    }

    $choice = Show-DiagVersionMismatchDialog -Mismatch $mm -DiagAssetInfo $da -ActionVerb $ActionVerb -IncludeDontAsk -Owner $parentWin
    switch ($choice.Action) {
        "launch" {
            if ($choice.DontAskPair -and $script:prefs) {
                $script:prefs.ignoredDiagMismatchPair = $mm.PairKey
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            }
            return $true
        }
        "versions" {
            Show-BuildsDialog -FocusDiag -InitialTag $mm.NormalTag
            [void](Update-BuildStatus)
            return $false
        }
        "update" {
            $ok = Invoke-BuildInstallConsole -ChannelName "diag" -TagName $mm.NormalTag -LocalSourceDir $(if ($da) { $da.SourceDir } else { $loc })
            $bsNow = Update-BuildStatus
            if ($ok) {
                $mmNow = Get-BuildChannelMismatch $bsNow
                if (-not $mmNow.IsMismatch -and $script:prefs -and $script:prefs.ignoredDiagMismatchPair) {
                    $script:prefs.ignoredDiagMismatchPair = ""
                    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                }
                return $true
            }
            [System.Windows.Forms.MessageBox]::Show($parentWin, "Diagnostic update to $($mm.NormalTag) did not complete. Your previous Diagnostic build ($($bsNow.DiagLabel)) was left untouched.", "Diagnostic Update Not Completed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return $false
        }
        default {
            return $false
        }
    }
}

function Update-GameUpdateButton {
    if (-not $btnGameUpd) { return }
    $bs = if ($script:buildState) { $script:buildState } else { Get-InstalledBuildState }
    $curTag = if ($bs -and $bs.NormalMeta -and $bs.NormalMeta.tag) {
        [string]$bs.NormalMeta.tag
    } elseif ($script:gameUpdateInfo -and $script:gameUpdateInfo.currentTag) {
        [string]$script:gameUpdateInfo.currentTag
    } else {
        ""
    }

    # Re-evaluate cached gameUpdateInfo against current installed build so installing clears the badge immediately
    $latTag = ""
    $updAvail = $false
    if (-not [string]::IsNullOrWhiteSpace($MockGameUpdateTag)) {
        $latTag = $MockGameUpdateTag.Trim()
        $updAvail = $true
        $script:gameUpdateInfo = [PSCustomObject]@{
            hasNormal       = $true
            currentTag      = if ($curTag) { $curTag } else { "2.1.0" }
            latestTag       = $latTag
            updateAvailable = $true
            source          = "mock"
        }
    } elseif ($script:gameUpdateInfo -and $script:gameUpdateInfo.latestTag) {
        $latTag = [string]$script:gameUpdateInfo.latestTag
        if ($bs.HasNormal -and -not [string]::IsNullOrWhiteSpace($curTag)) {
            $updAvail = ((Compare-SimpleSemVer $latTag $curTag) -gt 0)
        } else {
            $updAvail = $false
        }
        $script:gameUpdateInfo.updateAvailable = $updAvail
    }

    if ($updAvail -and $latTag) {
        $btnGameUpd.Text = "Game Update $latTag!"
        $btnGameUpd.Font = $fontCardTag
        $btnGameUpd.BackColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
        $btnGameUpd.FlatAppearance.BorderColor = $colOkFg
        $btnGameUpd.ForeColor = $colText
        if ($lblBuildNormal -and $bs.HasNormal) {
            $lblBuildNormal.ForeColor = $colOkFg
            $lblBuildNormal.Text = "[UPDATE] Normal Build: $($bs.NormalLabel) -> $latTag available!"
        }
        if ($btnVersions -and $bs.HasNormal) {
            $btnVersions.Text = "Update to $latTag..."
            $btnVersions.BackColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
            $btnVersions.ForeColor = $colText
            $btnVersions.FlatAppearance.BorderColor = $colOkFg
        }
    } elseif (-not $bs.HasNormal) {
        $btnGameUpd.Text = if ($latTag) { "Get Game $latTag..." } else { "Get Game Build..." }
        $btnGameUpd.Font = $fontSmall
        $btnGameUpd.BackColor = $colBtnBlue
        $btnGameUpd.FlatAppearance.BorderColor = $colAccent
        $btnGameUpd.ForeColor = $colText
        if ($btnVersions) { $btnVersions.Text = "Versions & Download..." }
    } else {
        $btnGameUpd.Text = if ($curTag) { "Game: $curTag" } else { "Game Build..." }
        $btnGameUpd.Font = $fontSmall
        $btnGameUpd.BackColor = $colBtnSec
        $btnGameUpd.FlatAppearance.BorderColor = $colBorder
        $btnGameUpd.ForeColor = $colText
        if ($btnVersions) { $btnVersions.Text = "Versions & Download..." }
    }
}

function Update-BuildStatus {
    $script:buildState = Get-InstalledBuildState
    if ($script:buildState.HasNormal) {
        $pnlBuild.BackColor = $colCard
        $lblBuildNormal.ForeColor = $colOkFg
        $lblBuildNormal.Text = "[OK] Normal Build: " + $script:buildState.NormalLabel
        $btnVersions.Text = "Versions & Download..."
        $btnVersions.BackColor = $colBtnSec
        $btnVersions.ForeColor = $colText
        $btnVersions.FlatAppearance.BorderColor = $colBorder
    } else {
        $pnlBuild.BackColor = $colWarnCard
        $lblBuildNormal.ForeColor = $colWarnFg
        $lblBuildNormal.Text = "[MISSING] Normal Build: Not installed yet"
        $btnVersions.Text = "Versions & Download..."
        $btnVersions.BackColor = $colLaunch
        $btnVersions.ForeColor = $colAccentFg
        $btnVersions.FlatAppearance.BorderColor = $colLaunch
    }

    if ($script:buildState.HasDiag) {
        $dMm = Get-BuildChannelMismatch $script:buildState
        if ($dMm.IsMismatch) {
            $lblBuildDiag.ForeColor = if ($dMm.Kind -eq "diag_older") { $colErrFg } else { $colWarnFg }
            $lblBuildDiag.Text = "[MISMATCH] Diag: $($script:buildState.DiagLabel) - $($dMm.ShortNote)"
            $btnDiag.BackColor = if ($dMm.Kind -eq "diag_older") { [System.Drawing.Color]::FromArgb(62, 24, 32) } else { $colWarnBg }
            $btnDiag.ForeColor = if ($dMm.Kind -eq "diag_older") { $colErrFg } else { $colWarnFg }
            $btnDiag.FlatAppearance.BorderColor = if ($dMm.Kind -eq "diag_older") { $colErrFg } else { $colWarnFg }
        } else {
            $lblBuildDiag.ForeColor = $colWarnFg
            $matchNote = if ($script:buildState.HasNormal) { "matches Normal" } else { "bin\larp-diag.exe ready" }
            $lblBuildDiag.Text = "Diagnostic Build: " + $script:buildState.DiagLabel + " ($matchNote)"
            $btnDiag.BackColor = $colWarnBg
            $btnDiag.ForeColor = $colWarnFg
            $btnDiag.FlatAppearance.BorderColor = $colWarnFg
        }
    } else {
        $lblBuildDiag.ForeColor = $colMuted
        $lblBuildDiag.Text = "Diagnostic Build: Not installed (optional - only download if helping debug)"
        $btnDiag.BackColor = $colBtnSec
        $btnDiag.ForeColor = $colText
        $btnDiag.FlatAppearance.BorderColor = $colBorder
    }
    Update-GameUpdateButton
    Update-SetupReadinessState
    return $script:buildState
}

function Show-BuildsDialog([switch]$FocusDiag, [string]$InitialTag = "", [string]$CaptureTo = "") {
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
        $mmCur = Get-BuildChannelMismatch $bs
        if ($mmCur.IsMismatch) {
            $lblCurInstalled.Text = "Currently Installed [MISMATCH - Diag is $($mmCur.Badge)]:`r`n  Normal: $($bs.NormalLabel)   |   Diagnostic: $($bs.DiagLabel)"
            $lblCurInstalled.ForeColor = if ($mmCur.Kind -eq "diag_older") { $colErrFg } else { $colWarnFg }
        } else {
            $lblCurInstalled.Text = "Currently Installed:`r`n  Normal: $($bs.NormalLabel)   |   Diagnostic: $($bs.DiagLabel)"
            $lblCurInstalled.ForeColor = $colMuted
        }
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
        if ($script:diagAssetCache) {
            $ck = ($TagValue.Trim() + "|" + $loc.Trim()).ToLowerInvariant()
            $script:diagAssetCache[$ck] = [PSCustomObject]@{
                Checked   = $true
                Found     = $true
                HasDiag   = $hasDiagAsset
                SizeMb    = if ($hasDiagAsset -and $mf.assets.diag.sizeMb) { [double]$mf.assets.diag.sizeMb } else { 0 }
                File      = if ($hasDiagAsset) { [string]$mf.assets.diag.file } else { "" }
                Error     = ""
                SourceDir = $loc
            }
        }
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
            $pickIdx = 0
            if (-not [string]::IsNullOrWhiteSpace($InitialTag)) {
                for ($ri = 0; $ri -lt $dlgState.Releases.Count; $ri++) {
                    if (([string]$dlgState.Releases[$ri].tag) -ieq $InitialTag.Trim()) { $pickIdx = $ri; break }
                }
            }
            $cmbReleases.SelectedIndex = $pickIdx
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
                $bsAfterRb = Get-InstalledBuildState
                $mmAfterRb = Get-BuildChannelMismatch $bsAfterRb
                if ($mmAfterRb.IsMismatch) {
                    $daRb = Test-TagHasDiagAsset -Tag $prevTag -LocalSourceDir $loc
                    if ($daRb.HasDiag) {
                        $szRb = if ($daRb.SizeMb -gt 0) { " ({0:N1} MB)" -f $daRb.SizeMb } else { "" }
                        $rbDiagAns = [System.Windows.Forms.MessageBox]::Show($bdlg, "Rolled back Normal build to $prevTag!`r`n`r`nNote: Your installed Diagnostic build is still $($bsAfterRb.DiagLabel). Release $prevTag includes a matching Diagnostic package$szRb.`r`n`r`nSwitch Diagnostic to $prevTag now too? (Choose No to keep them on different versions.)", "Rollback Complete - Update Diagnostic?", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                        if ($rbDiagAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                            $okRbDiag = Invoke-BuildInstallConsole -ChannelName "diag" -TagName $prevTag -LocalSourceDir $loc
                            & $refreshCurInstalled
                            if ($okRbDiag) {
                                [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal and Diagnostic are now both on $prevTag!", "Rollback Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                            }
                        }
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($bdlg, "Rolled back Normal build to $prevTag!`r`n`r`nNote: Your installed Diagnostic build is still $($bsAfterRb.DiagLabel). Release $prevTag does not include a matching Diagnostic package, so your existing Diagnostic build was kept separate.", "Rollback Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                } else {
                    [System.Windows.Forms.MessageBox]::Show($bdlg, "Rolled back Normal build to $prevTag!", "Rollback Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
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
        $curMfSnap = $dlgState.CurrentManifest
        $hasDiagInMf = ($null -ne $curMfSnap -and $null -ne $curMfSnap.assets -and $null -ne $curMfSnap.assets.diag -and -not [string]::IsNullOrWhiteSpace($curMfSnap.assets.diag.file))
        $diagMfSizeMb = if ($hasDiagInMf -and $curMfSnap.assets.diag.sizeMb) { [double]$curMfSnap.assets.diag.sizeMb } else { 0 }
        try {
            $ok = Invoke-BuildInstallConsole -ChannelName "release" -TagName $t -LocalSourceDir $loc
            & $refreshCurInstalled
            Update-NvidiaBadge
            if ($ok) {
                $bsAfter = Get-InstalledBuildState
                $mmAfter = Get-BuildChannelMismatch $bsAfter
                if ($mmAfter.IsMismatch) {
                    if ($hasDiagInMf) {
                        $szStr = if ($diagMfSizeMb -gt 0) { " ({0:N1} MB)" -f $diagMfSizeMb } else { "" }
                        $updDiagAns = [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal build ($t) installed and SHA-256 verified!`r`n`r`nNote: Your installed Diagnostic build is still $($bsAfter.DiagLabel). Release $t includes a matching Diagnostic package$szStr.`r`n`r`nUpdate Diagnostic to $t now too? (Choose No to keep them on different versions.)", "Install Complete - Update Diagnostic?", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                        if ($updDiagAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                            $okDiag = Invoke-BuildInstallConsole -ChannelName "diag" -TagName $t -LocalSourceDir $loc
                            & $refreshCurInstalled
                            if ($okDiag) {
                                if ($script:prefs -and $script:prefs.ignoredDiagMismatchPair) {
                                    $script:prefs.ignoredDiagMismatchPair = ""
                                    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                                }
                                [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal and Diagnostic builds ($t) are now both installed and SHA-256 verified!", "Install Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                            } else {
                                $bsNow = Get-InstalledBuildState
                                [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal build ($t) succeeded, but Diagnostic update did not complete (still $($bsNow.DiagLabel)).", "Diagnostic Update Not Completed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                            }
                        }
                    } else {
                        [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal build ($t) installed and SHA-256 verified!`r`n`r`nNote: Your installed Diagnostic build is still $($bsAfter.DiagLabel). Release $t is a slim release with no matching Diagnostic package, so your existing Diagnostic build was kept separate.", "Install Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                } else {
                    if ($script:prefs -and $script:prefs.ignoredDiagMismatchPair) {
                        $script:prefs.ignoredDiagMismatchPair = ""
                        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                    }
                    [System.Windows.Forms.MessageBox]::Show($bdlg, "Normal build ($t) installed and SHA-256 verified!", "Install Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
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
                $bsAfterD = Get-InstalledBuildState
                $mmAfterD = Get-BuildChannelMismatch $bsAfterD
                $mmNote = if ($mmAfterD.IsMismatch) {
                    "`r`n`r`nNote: $($mmAfterD.ShortNote). That is allowed, and the launcher will remind you when launching Diagnostic."
                } else {
                    if ($script:prefs -and $script:prefs.ignoredDiagMismatchPair) {
                        $script:prefs.ignoredDiagMismatchPair = ""
                        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                    }
                    ""
                }
                [System.Windows.Forms.MessageBox]::Show($bdlg, "Diagnostic package ($t) installed to bin\larp-diag.exe!`r`n`r`nYour Normal build and SDK DLLs were not modified. Open 'Diagnostics...' from the main launcher to run Diagnostic Mode or collect a perf trace.$mmNote", "Diagnostic Installed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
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
        $mmD = Get-BuildChannelMismatch $bs
        $mmSuffix = if ($mmD.IsMismatch) {
            if ($mmD.Kind -eq "diag_older") { "   [OLDER THAN NORMAL - update recommended]" }
            elseif ($mmD.Kind -eq "diag_newer") { "   [NEWER THAN NORMAL]" }
            else { "   [DIFFERS FROM NORMAL]" }
        } elseif ($bs.HasDiag -and $bs.HasNormal) {
            "   [matches Normal]"
        } else { "" }
        $lblDiagStat.Text = "Diagnostic Build : $($bs.DiagLabel)$mmSuffix`r`nNormal Build     : $($bs.NormalLabel)`r`nDev Symbols PDB  : $symInfo"
        $pStat.BackColor = if ($mmD.IsMismatch) { $colWarnCard } else { $colCard }
        $lblDiagStat.ForeColor = if ($mmD.IsMismatch -and $mmD.Kind -eq "diag_older") { $colErrFg } elseif ($mmD.IsMismatch) { $colWarnFg } elseif ($bs.HasDiag) { $colText } else { $colMuted }
        $dShortRun = if ($bs.DiagMeta -and $bs.DiagMeta.tag) { Format-ShortBuildTag ([string]$bs.DiagMeta.tag) 10 } else { "local" }
        $btnRunDiag.Text = if ($mmD.IsMismatch) { "Launch Diag ($dShortRun) [!]" } else { "Launch Diagnostic Build" }
        $btnRunDiag.FlatAppearance.BorderColor = if ($mmD.IsMismatch -and $mmD.Kind -eq "diag_older") { $colErrFg } else { $colWarnFg }
        $btnRunDiag.ForeColor = if ($mmD.IsMismatch -and $mmD.Kind -eq "diag_older") { $colErrFg } else { $colWarnFg }
        $btnRunDiag.BackColor = if ($mmD.IsMismatch -and $mmD.Kind -eq "diag_older") { [System.Drawing.Color]::FromArgb(62, 24, 32) } else { $colWarnBg }
        $btnRunDiag.Enabled = $bs.HasDiag
        $btnRmDiag.Enabled = ($bs.HasDiag -or $bs.HasProfiler)
        $btnTrace.Enabled = ($bs.HasDiag -and $bs.HasProfiler)
        $btnOpenGuide.Enabled = (Test-Path -LiteralPath (Join-Path $rootDir "PROFILING-FOR-TESTERS.md") -PathType Leaf)
    }

    $btnDlDiag.Add_Click({
        $bsPick = Get-InstalledBuildState
        $initTag = if ($bsPick.HasNormal -and $bsPick.NormalMeta -and $bsPick.NormalMeta.tag) { [string]$bsPick.NormalMeta.tag } else { "" }
        Show-BuildsDialog -FocusDiag -InitialTag $initTag
        & $refreshDiagUi
    })

    $btnRunDiag.Add_Click({
        $gStatus = Update-GameFolderStatus
        if (-not $gStatus.Valid) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Please select your GTA VI game files folder in Step 2 first.", "Game Folder Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $dState = Update-DllStatus
        if (-not $dState.AllRequiredOk) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Required runtime DLLs are missing. Use 'Download DLLs...' in Step 3 first.", "DLLs Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        if (-not (Confirm-DiagLaunchVersion -Owner $ddlg -ActionVerb "Launch")) { & $refreshDiagUi; return }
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
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Please select your GTA VI game files folder in Step 2 first.", "Game Folder Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $profPs1 = Join-Path $rootDir "scripts\profile\buttercreme-profile.ps1"
        if (-not (Test-Path -LiteralPath $profPs1 -PathType Leaf)) {
            [System.Windows.Forms.MessageBox]::Show($ddlg, "Profiling script missing. Re-install the Diagnostic Package first.", "Missing Profiler", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        if (-not (Confirm-DiagLaunchVersion -Owner $ddlg -ActionVerb "Run Trace")) { & $refreshDiagUi; return }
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
        $btnUApply.Enabled = $false
        $btnUApply.Text = "Downloading & Verifying..."
        $txtUpdStatus.Text = "Downloading and verifying launcher update from GitHub... Please wait."
        [System.Windows.Forms.Application]::DoEvents()
        $uArgs = @("-Action", "update-launcher", "-WaitPid", "$PID", "-Relaunch")
        if (-not [string]::IsNullOrWhiteSpace($uState.LocalSrc)) { $uArgs += @("-LocalSource", $uState.LocalSrc) }
        $res = Invoke-BuildJson $uArgs
        if ($res -and $res.ok -and $res.updated) {
            [System.Windows.Forms.MessageBox]::Show($udlg, "Launcher update (v$($res.fromVersion) -> v$($res.toVersion)) downloaded and verified.`r`n`r`nClick OK to close this window and restart into v$($res.toVersion).", "Updating Launcher", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            $udlg.Close()
            $form.Close()
            [System.Windows.Forms.Application]::Exit()
            Release-LauncherGuiMutex
            [Environment]::Exit(0)
        } else {
            $btnUApply.Enabled = $true
            $btnUApply.Text = "Update & Restart Launcher"
            $errMsg = if ($res -and $res.error) { $res.error } else { "Update failed (no response from get-build.ps1)." }
            $txtUpdStatus.Text = "Update error: $errMsg"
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

function Get-SaveFolderStats([string]$SavesDirPath) {
    $res = [PSCustomObject]@{
        HasSaves    = $false
        FileCount   = 0
        SlotCount   = 0
        TotalBytes  = [int64]0
        LatestWrite = [datetime]::MinValue
        Summary     = "empty"
        Containers  = @()
    }
    if ([string]::IsNullOrWhiteSpace($SavesDirPath) -or -not (Test-Path -LiteralPath $SavesDirPath -PathType Container)) {
        return $res
    }
    $files = @(Get-ChildItem -LiteralPath $SavesDirPath -Recurse -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) { return $res }

    $totalBytes = [int64]0
    $latest = [datetime]::MinValue
    foreach ($f in $files) {
        $totalBytes += $f.Length
        if ($f.LastWriteTime -gt $latest) { $latest = $f.LastWriteTime }
    }

    # Parse versioned XGameSave containers (<Container~Hash>\v<N>\{manifest, 0, 1}) or legacy containers
    $containers = New-Object System.Collections.Generic.List[object]
    $seenCont = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $slotCount = 0
    $manifests = @($files | Where-Object { $_.Name -ieq "manifest" -or $_.Name -ieq ".display" -or $_.Name -ieq "0" })
    foreach ($mf in $manifests) {
        $vDir = $mf.Directory
        if (-not $vDir) { continue }
        $cDir = if ($vDir.Name -match '^v\d+$' -and $vDir.Parent) { $vDir.Parent } else { $vDir }
        $cKey = $cDir.FullName
        if ($seenCont.Contains($cKey)) { continue }
        [void]$seenCont.Add($cKey)

        $rawName = $cDir.Name
        $cleanName = if ($rawName -match '^([^~]+)~[0-9a-fA-F]+$') { $Matches[1] } else { [System.Uri]::UnescapeDataString($rawName) }
        $verTag = if ($vDir.Name -match '^v\d+$') { $vDir.Name } else { "" }
        $cFiles = @(Get-ChildItem -LiteralPath $vDir.FullName -File -ErrorAction SilentlyContinue)
        $cBytes = [int64]0
        $cLatest = [datetime]::MinValue
        $isAsav = $false
        foreach ($cf in $cFiles) {
            $cBytes += $cf.Length
            if ($cf.LastWriteTime -gt $cLatest) { $cLatest = $cf.LastWriteTime }
            if ($cf.Name -eq "0" -or $cf.Name -ieq "Save%20Game%20Data") {
                try {
                    $fs = [System.IO.File]::OpenRead($cf.FullName)
                    try {
                        $buf = New-Object byte[] 4
                        if ($fs.Read($buf, 0, 4) -eq 4 -and [System.Text.Encoding]::ASCII.GetString($buf) -eq "ASAV") {
                            $isAsav = $true
                        }
                    } finally { $fs.Dispose() }
                } catch {}
            }
        }
        $kind = if ($cleanName -match '^SARC0015$') { "Autosave" }
                elseif ($cleanName -match '^SARC\d+$') { "Story Slot" }
                elseif ($cleanName -match '^Player') { "Profile" }
                elseif ($cleanName -match '^Settings') { "Settings" }
                else { "Save Data" }
        if ($cleanName -match '^SARC\d+$') { $slotCount++ }
        $containers.Add([PSCustomObject]@{
            Name        = $cleanName
            Kind        = $kind
            Version     = $verTag
            IsAsav      = $isAsav
            Bytes       = $cBytes
            LatestWrite = $cLatest
            Path        = $cDir.FullName
        })
    }

    $res.HasSaves = $true
    $res.FileCount = $files.Count
    $res.SlotCount = $slotCount
    $res.TotalBytes = $totalBytes
    $res.LatestWrite = $latest
    $res.Containers = @($containers | Sort-Object LatestWrite -Descending)
    $szText = Format-ByteSize $totalBytes
    $dtText = if ($latest -gt [datetime]::MinValue) { $latest.ToString("yyyy-MM-dd HH:mm") } else { "" }
    $slotPart = if ($slotCount -gt 0) { "$slotCount story slot(s)" } elseif ($containers.Count -gt 0) { "$($containers.Count) container(s)" } else { "$($files.Count) file(s)" }
    $res.Summary = "$slotPart, $szText" + $(if ($dtText) { ", $dtText" } else { "" })
    return $res
}

function Test-LooksLikeDirectSavesDir([string]$DirPath) {
    if (-not (Test-Path -LiteralPath $DirPath -PathType Container)) { return $false }
    if (Test-Path -LiteralPath (Join-Path $DirPath "0009000000000001") -PathType Container) { return $true }
    $children = @(Get-ChildItem -LiteralPath $DirPath -ErrorAction SilentlyContinue)
    foreach ($c in $children) {
        if ($c.PSIsContainer) {
            if ($c.Name -match '^[0-9a-fA-F]{16}$' -or $c.Name -match '^SARC\d+~' -or $c.Name -match '^Player~' -or $c.Name -match '^00000000-0000-0000-0000-00007952987a$') {
                return $true
            }
        } elseif ($c.Name -ieq "manifest" -or $c.Name -ieq ".display") {
            return $true
        }
    }
    return $false
}

function Find-SaveSourcesInFolder(
    [string]$FolderPath,
    [string]$SourceHint = "Folder",
    [int]$MaxDepth = 4,
    [switch]$IncludeEmptyInstalls
) {
    $results = New-Object System.Collections.Generic.List[object]
    $norm = Normalize-FolderPath $FolderPath
    if ([string]::IsNullOrWhiteSpace($norm) -or -not (Test-Path -LiteralPath $norm -PathType Container)) {
        return @()
    }
    $selfRoot = [System.IO.Path]::GetFullPath($rootDir).TrimEnd('\', '/')
    $selfSaves = [System.IO.Path]::GetFullPath((Join-Path $rootDir "data\7952987A\saves")).TrimEnd('\', '/')
    $seenKey = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $skipDirNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($sn in @(".git", "target", "node_modules", "cache", "shader-replace", "shaders", "logs", "D3D12", "dlss", "fsr", "mfg", "temp", "tmp", "assets", "locales", "crates", "third-party", "$RECYCLE.BIN", "System Volume Information")) {
        [void]$skipDirNames.Add($sn)
    }

    $addCandidate = {
        param([string]$Label, [string]$Kind, [string]$SavesDir, [string]$StorageDir, [string]$InstallRoot, [bool]$AllowEmpty)
        $cleanSaves = if ($SavesDir) { [System.IO.Path]::GetFullPath($SavesDir).TrimEnd('\', '/') } else { "" }
        $cleanInst = if ($InstallRoot) { [System.IO.Path]::GetFullPath($InstallRoot).TrimEnd('\', '/') } else { "" }
        if ($cleanSaves -and $cleanSaves.Equals($selfSaves, [System.StringComparison]::OrdinalIgnoreCase)) { return }
        if ($cleanInst -and $cleanInst.Equals($selfRoot, [System.StringComparison]::OrdinalIgnoreCase) -and -not $cleanSaves) { return }
        $dedupKey = if ($cleanSaves) { "S:$cleanSaves" } else { "I:$cleanInst" }
        if ($seenKey.Contains($dedupKey)) { return }

        $stats = if ($cleanSaves) { Get-SaveFolderStats $cleanSaves } else { Get-SaveFolderStats "" }
        if (-not $stats.HasSaves -and -not $AllowEmpty) { return }
        [void]$seenKey.Add($dedupKey)

        $cleanStorage = if ($StorageDir -and (Test-Path -LiteralPath $StorageDir -PathType Container)) {
            [System.IO.Path]::GetFullPath($StorageDir).TrimEnd('\', '/')
        } else { "" }
        $dispPath = if ($cleanInst -and $Kind -eq "ButterCreme/LARP Install") { $cleanInst } elseif ($cleanSaves) { $cleanSaves } else { $cleanInst }
        $infoPart = if ($stats.HasSaves) { $stats.Summary } else { "config/cache only" }
        $results.Add([PSCustomObject]@{
            Label       = $Label
            Kind        = $Kind
            SavesDir    = $cleanSaves
            StorageDir  = $cleanStorage
            InstallRoot = $cleanInst
            HasSaves    = $stats.HasSaves
            SlotCount   = $stats.SlotCount
            FileCount   = $stats.FileCount
            TotalBytes  = $stats.TotalBytes
            LatestWrite = $stats.LatestWrite
            Summary     = $infoPart
            DisplayText = "[$Label] $dispPath  ($infoPart)"
        })
    }

    # BFS queue: (Path, Depth)
    $queue = New-Object 'System.Collections.Generic.Queue[object]'
    $queue.Enqueue([PSCustomObject]@{ Path = [System.IO.Path]::GetFullPath($norm).TrimEnd('\', '/'); Depth = 0 })

    while ($queue.Count -gt 0) {
        $cur = $queue.Dequeue()
        $dPath = $cur.Path
        $depth = $cur.Depth

        # Never treat the unpacked GTA VI game folder root as a launcher install (still check <game_dir>\data\7952987A\saves)
        $isGameDir = (Test-Path -LiteralPath (Join-Path $dPath "game_scarlett_master.exe") -PathType Leaf) -or
                     (Test-Path -LiteralPath (Join-Path $dPath "shaders.rpf") -PathType Leaf)

        # 1. Check if this folder is a full ButterCreme / LARP / Whiskey portable install root
        if (-not $isGameDir -and -not $dPath.Equals($selfRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
            $looksInstall = (Test-Path -LiteralPath (Join-Path $dPath "ButterCreme-Launcher.bat") -PathType Leaf) -or
                            (Test-Path -LiteralPath (Join-Path $dPath "ButterCreme-FullNative-Launcher.bat") -PathType Leaf) -or
                            (Test-Path -LiteralPath (Join-Path $dPath "bin\larp.exe") -PathType Leaf) -or
                            (Test-Path -LiteralPath (Join-Path $dPath "larp-launcher.exe") -PathType Leaf)
            $instSaves = Join-Path $dPath "data\7952987A\saves"
            $instStorage = Join-Path $dPath "data\7952987A\storage"
            if ($looksInstall) {
                $hasAnyData = (Test-Path -LiteralPath $instSaves -PathType Container) -or
                              (Test-Path -LiteralPath (Join-Path $dPath "cache") -PathType Container) -or
                              (Test-Path -LiteralPath (Join-Path $dPath "game-dir.txt") -PathType Leaf)
                if ($hasAnyData) {
                    $lbl = if ($SourceHint -and $SourceHint -ne "Folder") { $SourceHint } else { "ButterCreme / LARP" }
                    & $addCandidate $lbl "ButterCreme/LARP Install" $(if (Test-Path -LiteralPath $instSaves -PathType Container) { $instSaves } else { "" }) $instStorage $dPath ($IncludeEmptyInstalls.IsPresent)
                }
            }
        }

        # 2. Check standard XGameSave title root (<dir>\7952987A\saves) or direct title folder (<dir> == 7952987A)
        $leafName = [System.IO.Path]::GetFileName($dPath)
        if ($leafName -ieq "7952987A") {
            $sv = Join-Path $dPath "saves"
            $st = Join-Path $dPath "storage"
            $parentRoot = Split-Path -Parent (Split-Path -Parent $dPath)
            $parentIsInstall = $parentRoot -and (
                (Test-Path -LiteralPath (Join-Path $parentRoot "ButterCreme-Launcher.bat") -PathType Leaf) -or
                (Test-Path -LiteralPath (Join-Path $parentRoot "ButterCreme-FullNative-Launcher.bat") -PathType Leaf) -or
                (Test-Path -LiteralPath (Join-Path $parentRoot "bin\larp.exe") -PathType Leaf)
            )
            $instR = if ($parentIsInstall) { $parentRoot } else { "" }
            if (Test-Path -LiteralPath $sv -PathType Container) {
                & $addCandidate $SourceHint $(if ($parentIsInstall) { "ButterCreme/LARP Install" } else { "XGameSave" }) $sv $st $instR $false
            }
            # ReVIctory multi-profile saves (7952987A\save-profiles\<Name>)
            $profRoot = Join-Path $dPath "save-profiles"
            if (Test-Path -LiteralPath $profRoot -PathType Container) {
                foreach ($pd in (Get-ChildItem -LiteralPath $profRoot -Directory -ErrorAction SilentlyContinue)) {
                    & $addCandidate "$SourceHint ($($pd.Name))" "ReVictory Profile" $pd.FullName $st "" $false
                }
            }
            continue
        }

        # 3. Check Lowtide-vi Spanish layout (<dir>\escrito\guardados)
        $lowSv = Join-Path $dPath "escrito\guardados"
        if (Test-Path -LiteralPath $lowSv -PathType Container) {
            & $addCandidate "$SourceHint (Lowtide)" "Lowtide XGameSave" $lowSv (Join-Path $dPath "escrito\almacenamiento") "" $false
            continue
        }

        # 4. Check if this folder itself is a direct saves folder (e.g., user picked saves\, a save-set, or a backup folder)
        if ($depth -eq 0 -or $leafName -ieq "saves" -or $leafName -match '^(auto-|saves-)' -or (Split-Path -Leaf (Split-Path -Parent $dPath)) -ieq "save-sets") {
            if (Test-LooksLikeDirectSavesDir $dPath) {
                $parentDir = Split-Path -Parent $dPath
                $sibStorage = if ($parentDir) { Join-Path $parentDir "storage" } else { "" }
                $lbl2 = if ($leafName -match '^(auto-|saves-)') { "$SourceHint Backup ($leafName)" }
                        elseif ((Split-Path -Leaf $parentDir) -ieq "save-sets") { "$SourceHint Save Set ($leafName)" }
                        else { $SourceHint }
                & $addCandidate $lbl2 "XGameSave Folder" $dPath $sibStorage "" $false
                continue
            }
        }

        # 5. Recurse into subfolders up to MaxDepth
        if ($depth -lt $MaxDepth) {
            if ($isGameDir) {
                # Only peek inside <game_dir>\data if present (never walk giant game archives)
                $gdData = Join-Path $dPath "data"
                if (Test-Path -LiteralPath $gdData -PathType Container) {
                    $queue.Enqueue([PSCustomObject]@{ Path = $gdData; Depth = $depth + 1 })
                }
                continue
            }
            foreach ($sub in (Get-ChildItem -LiteralPath $dPath -Directory -ErrorAction SilentlyContinue)) {
                if ($skipDirNames.Contains($sub.Name)) { continue }
                if ($sub.Name.StartsWith(".")) { continue }
                if ($sub.FullName.TrimEnd('\', '/').Equals($selfRoot, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $queue.Enqueue([PSCustomObject]@{ Path = $sub.FullName.TrimEnd('\', '/'); Depth = $depth + 1 })
            }
        }
    }

    return @($results | Sort-Object @{ Expression = { if ($_.HasSaves) { 1 } else { 0 } }; Descending = $true }, @{ Expression = { $_.LatestWrite }; Descending = $true })
}

function Find-CrossRepoSaveSources([string]$CurrentGameDir = "") {
    $all = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $mergeFound = {
        param([array]$Items)
        foreach ($it in $Items) {
            if (-not $it) { continue }
            $k = if ($it.SavesDir) { "S:" + $it.SavesDir } else { "I:" + $it.InstallRoot }
            if ($seen.Contains($k)) { continue }
            [void]$seen.Add($k)
            $all.Add($it)
        }
    }

    $localApp = $env:LOCALAPPDATA
    $roamApp = $env:APPDATA
    $userProf = $env:USERPROFILE
    $localLow = if ($userProf) { Join-Path $userProf "AppData\LocalLow" } else { "" }

    # 1. Known default save locations across ALL ButterCreme & OtherRepos forks
    $knownRoots = @(
        @{ Label = "LARP / ButterCreme AppData";  Path = $(if ($localApp) { Join-Path $localApp "larp\data" } else { "" }); Depth = 2 },
        @{ Label = "Victory AppData";             Path = $(if ($localApp) { Join-Path $localApp "victory\data" } else { "" }); Depth = 2 },
        @{ Label = "Victory LocalLow";            Path = $(if ($localLow) { Join-Path $localLow "victory\data" } else { "" }); Depth = 2 },
        @{ Label = "Darner AppData";              Path = $(if ($localApp) { Join-Path $localApp "darner\data" } else { "" }); Depth = 2 },
        @{ Label = "Darner LocalLow";             Path = $(if ($localLow) { Join-Path $localLow "darner\data" } else { "" }); Depth = 2 },
        @{ Label = "ReVictory AppData";           Path = $(if ($localApp) { Join-Path $localApp "revictory\data" } else { "" }); Depth = 2 },
        @{ Label = "VictoryX / ReVIve Launcher";  Path = $(if ($localApp) { Join-Path $localApp "VictoryX\game\data" } else { "" }); Depth = 2 },
        @{ Label = "VictoryX Standalone";         Path = $(if ($localApp) { Join-Path $localApp "VictoryX\data" } else { "" }); Depth = 2 },
        @{ Label = "Leonida / Mandy / Kuma";      Path = $(if ($localApp) { Join-Path $localApp "Leonida\d3d12\data" } else { "" }); Depth = 2 },
        @{ Label = "Leonida Standalone";          Path = $(if ($localApp) { Join-Path $localApp "leonida\data" } else { "" }); Depth = 2 },
        @{ Label = "Whiskey Launcher";            Path = $(if ($roamApp)  { Join-Path $roamApp  "app.whiskey.launcher\data" } else { "" }); Depth = 2 }
    )
    foreach ($kr in $knownRoots) {
        if ($kr.Path -and (Test-Path -LiteralPath $kr.Path -PathType Container)) {
            & $mergeFound (Find-SaveSourcesInFolder -FolderPath $kr.Path -SourceHint $kr.Label -MaxDepth $kr.Depth)
        }
    }

    # 2. Environment variable roots if defined on user's machine
    foreach ($evPair in @(
        @{ Label = "Env LARP_SAVES_DIR";    Val = $env:LARP_SAVES_DIR },
        @{ Label = "Env LARP_DATA_DIR";     Val = $env:LARP_DATA_DIR },
        @{ Label = "Env VICTORY_DATA_DIR";  Val = $env:VICTORY_DATA_DIR },
        @{ Label = "Env VICTORY_HOME";      Val = $env:VICTORY_HOME },
        @{ Label = "Env DARNER_DATA_DIR";   Val = $env:DARNER_DATA_DIR },
        @{ Label = "Env DARNER_HOME";       Val = $env:DARNER_HOME },
        @{ Label = "Env VICTORYX_DATA_DIR"; Val = $env:VICTORYX_DATA_DIR },
        @{ Label = "Env LEONIDA_DATA_DIR";  Val = $env:LEONIDA_DATA_DIR },
        @{ Label = "Env LOWTIDE_LOCAL";     Val = $env:LOWTIDE_LOCAL }
    )) {
        if ($evPair.Val -and (Test-Path -LiteralPath $evPair.Val -PathType Container)) {
            & $mergeFound (Find-SaveSourcesInFolder -FolderPath $evPair.Val -SourceHint $evPair.Label -MaxDepth 3)
        }
    }

    # 3. Dynamic scan of %LOCALAPPDATA% for any fork/launcher folders (larp, buttercreme, victory, darner, whiskey, etc.)
    if ($localApp -and (Test-Path -LiteralPath $localApp -PathType Container)) {
        $forkRegex = '(?i)(larp|buttercreme|buttercream|victory|revictory|darner|whiskey|leonida|americas|gta|mangrove|foxhound|lowtide|vodka|oceandrive)'
        foreach ($d in (Get-ChildItem -LiteralPath $localApp -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -match $forkRegex) {
                & $mergeFound (Find-SaveSourcesInFolder -FolderPath $d.FullName -SourceHint $d.Name -MaxDepth 3)
            }
        }
    }

    # 4. Sibling & parent folders near this launcher (checks subfolders for other ButterCreme launchers / repos)
    $selfFull = [System.IO.Path]::GetFullPath($rootDir).TrimEnd('\', '/')
    $p1 = Split-Path -Parent $selfFull
    $p2 = if ($p1) { Split-Path -Parent $p1 } else { $null }
    foreach ($parentRoot in @($p1, $p2)) {
        if (-not $parentRoot -or -not (Test-Path -LiteralPath $parentRoot -PathType Container)) { continue }
        # Skip scanning huge root drives (e.g. C:\ directly)
        if ($parentRoot.TrimEnd('\', '/') -match '^[A-Za-z]:$') { continue }
        foreach ($sib in (Get-ChildItem -LiteralPath $parentRoot -Directory -ErrorAction SilentlyContinue)) {
            $sPath = $sib.FullName.TrimEnd('\', '/')
            if ($sPath.Equals($selfFull, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ((Test-Path -LiteralPath (Join-Path $sPath "game_scarlett_master.exe") -PathType Leaf) -or
                (Test-Path -LiteralPath (Join-Path $sPath "shaders.rpf") -PathType Leaf)) { continue }
            $allowEmpty = ($parentRoot -eq $p1)
            & $mergeFound (Find-SaveSourcesInFolder -FolderPath $sPath -SourceHint $sib.Name -MaxDepth 3 -IncludeEmptyInstalls:$allowEmpty)
        }
    }

    # 5. Downloads folder (common place users extract larp-* / ButterCreme-* / Victory* zips)
    $dlDir = if ($userProf) { Join-Path $userProf "Downloads" } else { "" }
    if ($dlDir -and (Test-Path -LiteralPath $dlDir -PathType Container)) {
        $dlRegex = '(?i)(larp|buttercreme|buttercream|victory|revictory|darner|whiskey|leonida)'
        foreach ($d in (Get-ChildItem -LiteralPath $dlDir -Directory -ErrorAction SilentlyContinue)) {
            if ($d.Name -match $dlRegex) {
                & $mergeFound (Find-SaveSourcesInFolder -FolderPath $d.FullName -SourceHint ("Downloads\" + $d.Name) -MaxDepth 3)
            }
        }
    }

    # 6. Game directory data folder (used by some Whiskey portable setups)
    if ($CurrentGameDir -and (Test-Path -LiteralPath (Join-Path $CurrentGameDir "data\7952987A\saves") -PathType Container)) {
        & $mergeFound (Find-SaveSourcesInFolder -FolderPath (Join-Path $CurrentGameDir "data") -SourceHint "Game Folder" -MaxDepth 2)
    }

    return @($all | Sort-Object @{ Expression = { if ($_.HasSaves) { 1 } else { 0 } }; Descending = $true }, @{ Expression = { $_.LatestWrite }; Descending = $true })
}

function Find-PriorInstalls {
    return @(Find-CrossRepoSaveSources -CurrentGameDir $(if ($txtGameDir) { $txtGameDir.Text } else { $initialDir }))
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

function Show-CarryOverDialog([object[]]$DiscoveredSources = @(), [switch]$FirstStartPrompt, [string]$CaptureTo = "") {
    if ([string]::IsNullOrWhiteSpace($CaptureTo) -and (Test-LarpProcessRunning)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Please close running larp.exe / larp-diag.exe before importing saves or carrying over files.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    if (-not $DiscoveredSources -or $DiscoveredSources.Count -eq 0) {
        $DiscoveredSources = @(Find-PriorInstalls)
    }

    $sourceList = New-Object System.Collections.Generic.List[object]
    foreach ($ds in $DiscoveredSources) {
        if ($ds -is [string]) {
            foreach ($resolved in (Find-SaveSourcesInFolder -FolderPath $ds -SourceHint "Prior Folder" -MaxDepth 4 -IncludeEmptyInstalls)) {
                $sourceList.Add($resolved)
            }
        } elseif ($ds) {
            $sourceList.Add($ds)
        }
    }

    $cdlg = New-Object System.Windows.Forms.Form
    $cdlg.Text = "Import Saves & Carry Over From Other Repos / Prior Installs"
    $cdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $cdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $cdlg.ClientSize = New-Object System.Drawing.Size(740, 506)
    $cdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $cdlg.MaximizeBox = $false
    $cdlg.MinimizeBox = $false
    $cdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $cdlg.BackColor = $colBg
    $cdlg.ForeColor = $colText
    if ($form.Icon) { $cdlg.Icon = $form.Icon }
    Enable-DarkTitleBar $cdlg

    $cTitle = New-Object System.Windows.Forms.Label
    $cTitle.UseMnemonic = $false
    $cTitle.Text = "Import GTA VI Saves & Carry Over Prior Install"
    $cTitle.Font = $fontCardTit
    $cTitle.ForeColor = $colAccent
    $cTitle.Location = New-Object System.Drawing.Point(20, 12)
    $cTitle.AutoSize = $true
    $cdlg.Controls.Add($cTitle)

    $cSub = New-Object System.Windows.Forms.Label
    $cSub.UseMnemonic = $false
    $cSub.Text = "Automatically scans ButterCreme, LARP, Victory, ReVictory, Darner, VictoryX, Leonida, Whiskey & subfolders. Existing saves are backed up automatically before importing."
    $cSub.Font = $fontSmall
    $cSub.ForeColor = $colMuted
    $cSub.Location = New-Object System.Drawing.Point(20, 36)
    $cSub.Size = New-Object System.Drawing.Size(700, 32)
    $cdlg.Controls.Add($cSub)

    $lblSrc = New-Object System.Windows.Forms.Label
    $lblSrc.UseMnemonic = $false
    $lblSrc.Text = "Detected Save Locations & Prior Installs ($($sourceList.Count) found):"
    $lblSrc.Font = $fontBtn
    $lblSrc.ForeColor = $colAccent
    $lblSrc.Location = New-Object System.Drawing.Point(20, 74)
    $lblSrc.Size = New-Object System.Drawing.Size(480, 18)
    $cdlg.Controls.Add($lblSrc)

    $cmbSrc = New-Object System.Windows.Forms.ComboBox
    $cmbSrc.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbSrc.Location = New-Object System.Drawing.Point(20, 96)
    $cmbSrc.Size = New-Object System.Drawing.Size(556, 25)
    $cmbSrc.Font = $fontSmall
    $cmbSrc.BackColor = $colInputBg
    $cmbSrc.ForeColor = $colText
    $cmbSrc.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cdlg.Controls.Add($cmbSrc)

    $btnBrowseSrc = New-Object System.Windows.Forms.Button
    $btnBrowseSrc.UseMnemonic = $false
    $btnBrowseSrc.Text = "Browse & Scan..."
    $btnBrowseSrc.Font = $fontSmall
    $btnBrowseSrc.Location = New-Object System.Drawing.Point(584, 95)
    $btnBrowseSrc.Size = New-Object System.Drawing.Size(136, 26)
    $btnBrowseSrc.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBrowseSrc.FlatAppearance.BorderColor = $colAccent
    $btnBrowseSrc.BackColor = $colBtnBlue
    $btnBrowseSrc.ForeColor = $colText
    $btnBrowseSrc.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnBrowseSrc)

    $pnlItems = New-Object System.Windows.Forms.Panel
    $pnlItems.Location = New-Object System.Drawing.Point(20, 132)
    $pnlItems.Size = New-Object System.Drawing.Size(700, 266)
    $pnlItems.BackColor = $colCard
    $pnlItems.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cdlg.Controls.Add($pnlItems)

    $chkSaves = New-Object System.Windows.Forms.CheckBox
    $chkSaves.UseMnemonic = $false
    $chkSaves.Location = New-Object System.Drawing.Point(14, 12)
    $chkSaves.Size = New-Object System.Drawing.Size(672, 24)
    $chkSaves.Font = $fontBtn
    $chkSaves.ForeColor = $colText
    $pnlItems.Controls.Add($chkSaves)

    $chkSkipSettingsSlot = New-Object System.Windows.Forms.CheckBox
    $chkSkipSettingsSlot.UseMnemonic = $false
    $chkSkipSettingsSlot.Text = "Keep my current in-game SettingsProfileSettings slot (check this if importing someone else's save)"
    $chkSkipSettingsSlot.Location = New-Object System.Drawing.Point(34, 38)
    $chkSkipSettingsSlot.Size = New-Object System.Drawing.Size(650, 20)
    $chkSkipSettingsSlot.Font = $fontSmall
    $chkSkipSettingsSlot.ForeColor = $colMuted
    $pnlItems.Controls.Add($chkSkipSettingsSlot)

    $chkCache = New-Object System.Windows.Forms.CheckBox
    $chkCache.UseMnemonic = $false
    $chkCache.Location = New-Object System.Drawing.Point(14, 70)
    $chkCache.Size = New-Object System.Drawing.Size(672, 24)
    $chkCache.Font = $fontBtn
    $chkCache.ForeColor = $colText
    $pnlItems.Controls.Add($chkCache)

    $chkControls = New-Object System.Windows.Forms.CheckBox
    $chkControls.UseMnemonic = $false
    $chkControls.Location = New-Object System.Drawing.Point(14, 102)
    $chkControls.Size = New-Object System.Drawing.Size(672, 24)
    $chkControls.Font = $fontBody
    $chkControls.ForeColor = $colText
    $pnlItems.Controls.Add($chkControls)

    $chkCfg = New-Object System.Windows.Forms.CheckBox
    $chkCfg.UseMnemonic = $false
    $chkCfg.Location = New-Object System.Drawing.Point(14, 134)
    $chkCfg.Size = New-Object System.Drawing.Size(672, 24)
    $chkCfg.Font = $fontBody
    $chkCfg.ForeColor = $colText
    $pnlItems.Controls.Add($chkCfg)

    $chkSdk = New-Object System.Windows.Forms.CheckBox
    $chkSdk.UseMnemonic = $false
    $chkSdk.Location = New-Object System.Drawing.Point(14, 166)
    $chkSdk.Size = New-Object System.Drawing.Size(672, 24)
    $chkSdk.Font = $fontBody
    $chkSdk.ForeColor = $colText
    $pnlItems.Controls.Add($chkSdk)

    $lblCarryNote = New-Object System.Windows.Forms.Label
    $lblCarryNote.UseMnemonic = $false
    $lblCarryNote.Location = New-Object System.Drawing.Point(14, 198)
    $lblCarryNote.Size = New-Object System.Drawing.Size(672, 58)
    $lblCarryNote.Font = $fontSmall
    $lblCarryNote.ForeColor = $colMuted
    $pnlItems.Controls.Add($lblCarryNote)

    $chkDontAsk = New-Object System.Windows.Forms.CheckBox
    $chkDontAsk.UseMnemonic = $false
    $chkDontAsk.Text = "Do not ask automatically on startup"
    $chkDontAsk.Font = $fontSmall
    $chkDontAsk.ForeColor = $colMuted
    $chkDontAsk.Location = New-Object System.Drawing.Point(20, 410)
    $chkDontAsk.AutoSize = $true
    $chkDontAsk.Checked = ($script:prefs.carryOverAsk -eq "never")
    $chkDontAsk.Visible = $FirstStartPrompt
    $cdlg.Controls.Add($chkDontAsk)

    $btnRescan = New-Object System.Windows.Forms.Button
    $btnRescan.Text = "Rescan All Repos"
    $btnRescan.Font = $fontSmall
    $btnRescan.Location = New-Object System.Drawing.Point(20, 448)
    $btnRescan.Size = New-Object System.Drawing.Size(134, 36)
    $btnRescan.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRescan.FlatAppearance.BorderColor = $colBorder
    $btnRescan.BackColor = $colBtnSec
    $btnRescan.ForeColor = $colText
    $btnRescan.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnRescan)

    $btnImportZipSave = New-Object System.Windows.Forms.Button
    $btnImportZipSave.UseMnemonic = $false
    $btnImportZipSave.Text = "Import .zip / Safe Save..."
    $btnImportZipSave.Font = $fontSmall
    $btnImportZipSave.Location = New-Object System.Drawing.Point(162, 448)
    $btnImportZipSave.Size = New-Object System.Drawing.Size(184, 36)
    $btnImportZipSave.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnImportZipSave.FlatAppearance.BorderColor = $colAccent
    $btnImportZipSave.BackColor = $colBtnBlue
    $btnImportZipSave.ForeColor = $colText
    $btnImportZipSave.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnImportZipSave)

    $btnApplyCarry = New-Object System.Windows.Forms.Button
    $btnApplyCarry.Text = "Import Selected"
    $btnApplyCarry.Font = $fontBtn
    $btnApplyCarry.Location = New-Object System.Drawing.Point(404, 448)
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
    $btnCarryClose.Location = New-Object System.Drawing.Point(612, 448)
    $btnCarryClose.Size = New-Object System.Drawing.Size(108, 36)
    $btnCarryClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCarryClose.FlatAppearance.BorderColor = $colBorder
    $btnCarryClose.BackColor = $colBtnSec
    $btnCarryClose.ForeColor = $colText
    $btnCarryClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnCarryClose)

    $script:activeCarryEntry = $null
    $populateCombo = {
        $cmbSrc.Items.Clear()
        foreach ($s in $sourceList) {
            [void]$cmbSrc.Items.Add($s.DisplayText)
        }
        $lblSrc.Text = "Detected Save Locations & Prior Installs ($($sourceList.Count) found):"
        if ($cmbSrc.Items.Count -gt 0) { $cmbSrc.SelectedIndex = 0 }
    }

    $inspectSource = {
        $entry = $null
        if ($cmbSrc.SelectedIndex -ge 0 -and $cmbSrc.SelectedIndex -lt $sourceList.Count) {
            $entry = $sourceList[$cmbSrc.SelectedIndex]
        } else {
            $typed = Normalize-FolderPath $cmbSrc.Text
            if (-not [string]::IsNullOrWhiteSpace($typed) -and (Test-Path -LiteralPath $typed -PathType Container)) {
                $scanned = @(Find-SaveSourcesInFolder -FolderPath $typed -SourceHint "Custom Folder" -MaxDepth 4 -IncludeEmptyInstalls)
                if ($scanned.Count -gt 0) { $entry = $scanned[0] }
            }
        }
        $script:activeCarryEntry = $entry

        if (-not $entry) {
            $btnApplyCarry.Enabled = $false
            $chkSaves.Text = "GTA VI Saves (saves\ + storage\)  -  select a detected source or Browse & Scan a folder" ; $chkSaves.Checked = $false ; $chkSaves.Enabled = $false
            $chkSkipSettingsSlot.Enabled = $false
            $chkCache.Text = "Shader & pipeline cache (cache\)" ; $chkCache.Checked = $false ; $chkCache.Enabled = $false
            $chkControls.Text = "Controls mapping (controls.ini)" ; $chkControls.Checked = $false ; $chkControls.Enabled = $false
            $chkCfg.Text = "Launcher config & overrides (game-dir.txt, user.env, user.ps1, settings.ini)" ; $chkCfg.Checked = $false ; $chkCfg.Enabled = $false
            $chkSdk.Text = "Existing SDK DLLs (bin\D3D12, dlss, fsr, dxcompiler)" ; $chkSdk.Checked = $false ; $chkSdk.Enabled = $false
            $lblCarryNote.Text = "No prior saves selected yet. Click 'Browse & Scan...' and select ANY other ButterCreme launcher folder, repo folder, or saves folder - subfolders are scanned automatically."
            return
        }

        $hasSaves = [bool]$entry.HasSaves
        $chkSaves.Enabled = $hasSaves
        $chkSaves.Checked = $hasSaves
        $stPart = if ($entry.StorageDir) { " + storage\" } else { "" }
        $chkSaves.Text = "GTA VI Saves (7952987A\saves\$stPart)  -  " + $(if ($hasSaves) { $entry.Summary } else { "no save files found" })
        $chkSkipSettingsSlot.Enabled = $hasSaves

        $instRoot = [string]$entry.InstallRoot
        $hasInst = (-not [string]::IsNullOrWhiteSpace($instRoot) -and (Test-Path -LiteralPath $instRoot -PathType Container))

        if ($hasInst) {
            $srcCachePath = Join-Path $instRoot "cache"
            $dstCachePath = Get-ActiveCacheDir
            $cBytes = Get-DirectorySizeBytes $srcCachePath
            $srcCacheReal = Resolve-RealPath $srcCachePath
            $dstCacheReal = Resolve-RealPath $dstCachePath
            $sameCacheTarget = ($srcCacheReal -and $dstCacheReal -and ($srcCacheReal -ieq $dstCacheReal))
            $sameDrive = ((Get-CachePathRoot $srcCacheReal) -ieq (Get-CachePathRoot $dstCacheReal))
            $chkCache.Enabled = ($cBytes -gt 0 -and -not $sameCacheTarget)
            $chkCache.Checked = ($cBytes -gt 0 -and -not $sameCacheTarget)
            $cMode = if ($sameDrive) { "instant same-drive move" } else { "cross-drive copy" }
            $chkCache.Text = "Shader cache (cache\)  -  " + $(if ($sameCacheTarget) { "already points to active cache folder" } elseif ($cBytes -gt 0) { (Format-ByteSize $cBytes) + " ($cMode)" } else { "empty" })

            $srcCtrl = Join-Path $instRoot "controls.ini"
            $hasCtrl = (Test-Path -LiteralPath $srcCtrl -PathType Leaf)
            $chkControls.Enabled = $hasCtrl
            $chkControls.Checked = $hasCtrl
            $chkControls.Text = "Controls mapping (controls.ini)  -  " + $(if ($hasCtrl) { "found" } else { "not found" })

            $cfgList = @("game-dir.txt", "user.env", "user.ps1", "bin\engine-switches.txt", "data\7952987A\settings.ini", "data\7952987A\menu_style.ini") | Where-Object { Test-Path -LiteralPath (Join-Path $instRoot $_) -PathType Leaf }
            $chkCfg.Enabled = ($cfgList.Count -gt 0)
            $chkCfg.Checked = ($cfgList.Count -gt 0)
            $chkCfg.Text = "ButterCreme config & F10 settings  -  " + $(if ($cfgList.Count -gt 0) { ($cfgList | ForEach-Object { Split-Path -Leaf $_ }) -join ", " } else { "none found" })

            $sdkItems = @()
            if (Test-Path -LiteralPath (Join-Path $instRoot "bin\D3D12\D3D12Core.dll") -PathType Leaf) { $sdkItems += "D3D12" }
            if (Test-Path -LiteralPath (Join-Path $instRoot "bin\dlss\nvngx_dlss.dll") -PathType Leaf) { $sdkItems += "DLSS" }
            if (Test-Path -LiteralPath (Join-Path $instRoot "bin\fsr\amd_fidelityfx_loader_dx12.dll") -PathType Leaf) { $sdkItems += "FSR" }
            if (Test-Path -LiteralPath (Join-Path $instRoot "bin\dxcompiler.dll") -PathType Leaf) { $sdkItems += "DXC" }
            $chkSdk.Enabled = ($sdkItems.Count -gt 0)
            $chkSdk.Checked = $false
            $chkSdk.Text = "Copy existing SDK DLLs (optional)  -  " + $(if ($sdkItems.Count -gt 0) { $sdkItems -join ", " } else { "none found" })
        } else {
            $chkCache.Text = "Shader cache (available only for ButterCreme / LARP launcher folders)" ; $chkCache.Checked = $false ; $chkCache.Enabled = $false
            $chkControls.Text = "Controls mapping (available only for ButterCreme / LARP launcher folders)" ; $chkControls.Checked = $false ; $chkControls.Enabled = $false
            $chkCfg.Text = "Config & overrides (skipped automatically for external forks like Victory/Darner)" ; $chkCfg.Checked = $false ; $chkCfg.Enabled = $false
            $chkSdk.Text = "SDK DLLs (available only for ButterCreme / LARP launcher folders)" ; $chkSdk.Checked = $false ; $chkSdk.Enabled = $false
        }

        $btnApplyCarry.Enabled = ($chkSaves.Enabled -or $chkCache.Enabled -or $chkControls.Enabled -or $chkCfg.Enabled -or $chkSdk.Enabled)
        $srcShow = if ($entry.SavesDir) { $entry.SavesDir } else { $instRoot }
        $lblCarryNote.Text = "Source ($($entry.Kind)): $srcShow`r`nCurrent saves in this launcher will be backed up to backups\before-import-<timestamp> before importing."
    }

    $btnBrowseSrc.Add_Click({
        $fbd = New-Object System.Windows.Forms.FolderBrowserDialog
        $fbd.Description = "Select ANY ButterCreme launcher, other repo folder (LARP/Victory/Darner/etc.), or parent folder - subfolders will be scanned automatically"
        $fbd.ShowNewFolderButton = $false
        if ($fbd.ShowDialog($cdlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            $picked = $fbd.SelectedPath
            $scanned = @(Find-SaveSourcesInFolder -FolderPath $picked -SourceHint (Split-Path -Leaf $picked) -MaxDepth 4 -IncludeEmptyInstalls)
            if ($scanned.Count -eq 0) {
                [System.Windows.Forms.MessageBox]::Show($cdlg, "No GTA VI save folders (7952987A\saves, XGameSave slots, or ButterCreme launcher installs) were found inside:`r`n$picked`r`n(scanned up to 4 subfolder levels).", "No Saves Found", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            } else {
                $firstAddedIdx = -1
                foreach ($sc in $scanned) {
                    $dupIdx = -1
                    for ($i = 0; $i -lt $sourceList.Count; $i++) {
                        if (($sc.SavesDir -and $sourceList[$i].SavesDir -ieq $sc.SavesDir) -or (-not $sc.SavesDir -and $sourceList[$i].InstallRoot -ieq $sc.InstallRoot)) {
                            $dupIdx = $i; break
                        }
                    }
                    if ($dupIdx -lt 0) {
                        $sourceList.Insert(0, $sc)
                        if ($firstAddedIdx -lt 0) { $firstAddedIdx = 0 }
                    } elseif ($firstAddedIdx -lt 0) {
                        $firstAddedIdx = $dupIdx
                    }
                }
                & $populateCombo
                if ($firstAddedIdx -ge 0 -and $firstAddedIdx -lt $cmbSrc.Items.Count) {
                    $cmbSrc.SelectedIndex = $firstAddedIdx
                }
                & $inspectSource
            }
        }
        $fbd.Dispose()
    })

    $btnRescan.Add_Click({
        $btnRescan.Enabled = $false
        $btnRescan.Text = "Scanning..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $sourceList.Clear()
            foreach ($ds in (Find-PriorInstalls)) { $sourceList.Add($ds) }
            & $populateCombo
            & $inspectSource
        } finally {
            $btnRescan.Enabled = $true
            $btnRescan.Text = "Rescan All Repos"
        }
    })

    $btnImportZipSave.Add_Click({
        if (Test-LarpProcessRunning) {
            [System.Windows.Forms.MessageBox]::Show($cdlg, "Close running larp.exe / larp-diag.exe before importing saves.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        if (-not (Get-Command Import-LarpSaves -ErrorAction SilentlyContinue)) {
            [System.Windows.Forms.MessageBox]::Show($cdlg, "Cross-fork safe save importer module (bin\saves.ps1) is not loaded.", "Module Missing", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = "Select a GTA VI Save .zip Archive (or Cancel to pick a folder)"
        $ofd.Filter = "Save Archives (*.zip)|*.zip|All Files (*.*)|*.*"
        $pickedSource = ""
        if ($ofd.ShowDialog($cdlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            $pickedSource = $ofd.FileName
        } else {
            $fbdZip = New-Object System.Windows.Forms.FolderBrowserDialog
            $fbdZip.Description = "Select a GTA VI save folder (7952987A, saves\, or another fork's root folder)"
            $fbdZip.ShowNewFolderButton = $false
            if ($fbdZip.ShowDialog($cdlg) -eq [System.Windows.Forms.DialogResult]::OK) {
                $pickedSource = $fbdZip.SelectedPath
            }
            $fbdZip.Dispose()
        }
        $ofd.Dispose()
        if ([string]::IsNullOrWhiteSpace($pickedSource)) { return }
        $impRes = Import-LarpSaves -Root $rootDir -Source $pickedSource -ForceKeepLocalSettings:($chkSkipSettingsSlot.Checked)
        if ($impRes.Ok) {
            $bkNote = if ($impRes.BackupPath) { "`r`nAuto-backup saved to: $($impRes.BackupPath)" } else { "" }
            [System.Windows.Forms.MessageBox]::Show($cdlg, "$($impRes.Message)$bkNote`r`n`r`nYour settings.ini and controls.ini were NOT modified.", "Safe Save Import Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        } else {
            [System.Windows.Forms.MessageBox]::Show($cdlg, $impRes.Message, "Safe Save Import", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
    })

    $cmbSrc.Add_SelectedIndexChanged({ & $inspectSource })

    $btnApplyCarry.Add_Click({
        if (Test-LarpProcessRunning) {
            [System.Windows.Forms.MessageBox]::Show($cdlg, "Close running larp.exe / larp-diag.exe first.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $entry = $script:activeCarryEntry
        if (-not $entry) { return }
        $done = New-Object System.Collections.Generic.List[string]
        try {
            if ($chkSaves.Checked -and $entry.SavesDir -and (Test-Path -LiteralPath $entry.SavesDir -PathType Container)) {
                $dstTitle = Join-Path $rootDir "data\7952987A"
                $dstSaves = if ($script:prefs -and -not [string]::IsNullOrWhiteSpace($script:prefs.savesDir) -and (Test-SafeDataDir $script:prefs.savesDir)) {
                    Normalize-FolderPath $script:prefs.savesDir
                } else {
                    Join-Path $dstTitle "saves"
                }
                # Backup existing active saves into backups\before-import-<ts>
                $existingStats = Get-SaveFolderStats $dstSaves
                if ($existingStats.HasSaves) {
                    $bkDir = Join-Path $rootDir ("backups\before-import-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
                    New-Item -ItemType Directory -Path $bkDir -Force | Out-Null
                    Copy-Item -Path (Join-Path $dstSaves "*") -Destination $bkDir -Recurse -Force -ErrorAction SilentlyContinue
                }
                New-Item -ItemType Directory -Path $dstSaves -Force | Out-Null
                if ($chkSkipSettingsSlot.Checked) {
                    # Copy everything except SettingsProfileSettings* folders
                    $srcRootNorm = $entry.SavesDir.TrimEnd('\', '/')
                    Get-ChildItem -LiteralPath $srcRootNorm -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object {
                        $rel = $_.FullName.Substring($srcRootNorm.Length + 1)
                        if ($rel -match '(?i)(^|\\)SettingsProfileSettings') { return }
                        $outFile = Join-Path $dstSaves $rel
                        $outPar = Split-Path -Parent $outFile
                        if (-not (Test-Path -LiteralPath $outPar -PathType Container)) { New-Item -ItemType Directory -Path $outPar -Force | Out-Null }
                        Copy-Item -LiteralPath $_.FullName -Destination $outFile -Force
                    }
                    $done.Add("saves\ (imported, kept local SettingsProfileSettings)")
                } else {
                    Copy-Item -Path (Join-Path $entry.SavesDir "*") -Destination $dstSaves -Recurse -Force
                    $done.Add("saves\ ($($entry.Summary))")
                }
                if ($entry.StorageDir -and (Test-Path -LiteralPath $entry.StorageDir -PathType Container)) {
                    $dstStorage = Join-Path $dstTitle "storage"
                    if (Test-Path -LiteralPath $dstStorage -PathType Container) { Backup-CarryOverTarget $dstStorage }
                    New-Item -ItemType Directory -Path $dstStorage -Force | Out-Null
                    Copy-Item -Path (Join-Path $entry.StorageDir "*") -Destination $dstStorage -Recurse -Force -ErrorAction SilentlyContinue
                    $done.Add("storage\ (persistent local storage)")
                }
            }

            $src = [string]$entry.InstallRoot
            if ($src -and (Test-Path -LiteralPath $src -PathType Container)) {
                if ($chkCache.Checked) {
                    $srcCache = Join-Path $src "cache"
                    $dstCache = Get-ActiveCacheDir
                    $cacheOutcome = @{}
                    $migMsgs = @(Move-LegacyCache -From $srcCache -To $dstCache -Outcome $cacheOutcome | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
                    if ($migMsgs.Count -gt 0) {
                        foreach ($mm in $migMsgs) { $done.Add($mm) }
                    } elseif ($cacheOutcome.SameTarget) {
                        $done.Add("cache\ (already points to active cache folder)")
                    } else {
                        $done.Add("cache\ (already up to date)")
                    }
                }
                if ($chkControls.Checked) {
                    $dstCtrl = Join-Path $rootDir "controls.ini"
                    Backup-CarryOverTarget $dstCtrl
                    Copy-Item -LiteralPath (Join-Path $src "controls.ini") -Destination $dstCtrl -Force
                    $done.Add("controls.ini")
                }
                if ($chkCfg.Checked) {
                    foreach ($cf in @("game-dir.txt", "user.env", "user.ps1", "bin\engine-switches.txt", "data\7952987A\settings.ini", "data\7952987A\menu_style.ini")) {
                        $sFile = Join-Path $src $cf
                        if (Test-Path -LiteralPath $sFile -PathType Leaf) {
                            $dFile = Join-Path $rootDir $cf
                            $dPar = Split-Path -Parent $dFile
                            if (-not (Test-Path -LiteralPath $dPar -PathType Container)) { New-Item -ItemType Directory -Path $dPar -Force | Out-Null }
                            Backup-CarryOverTarget $dFile
                            Copy-Item -LiteralPath $sFile -Destination $dFile -Force
                            $done.Add((Split-Path -Leaf $cf))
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
            }

            if ($done.Count -gt 0) {
                [void](Update-GameFolderStatus)
                [void](Update-DllStatus)
                Update-SystemBar -Reprobe
                if (Get-Command Reload-InGameSettingsControls -ErrorAction SilentlyContinue) { Reload-InGameSettingsControls }
                [System.Windows.Forms.MessageBox]::Show($cdlg, ("Imported successfully:`r`n  - " + ($done -join "`r`n  - ")), "Import Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                $cdlg.Close()
            }
        } catch {
            [System.Windows.Forms.MessageBox]::Show($cdlg, "Import failed: $($_.Exception.Message)", "Import Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
    })

    $btnCarryClose.Add_Click({ $cdlg.Close() })
    & $populateCombo
    & $inspectSource

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $cdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($cdlg.Width, $cdlg.Height)
            $cdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $cdlg.Width, $cdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $cdlg.Close()
        })
    }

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
    $chkUltimate.Text = "Ultimate Edition (9PN4LLBR8RCH)"
    $chkUltimate.Font = $fontBody
    $chkUltimate.ForeColor = $colText
    $chkUltimate.Location = New-Object System.Drawing.Point(12, 10)
    $chkUltimate.AutoSize = $true
    $chkUltimate.Checked = [bool]$script:prefs.ultimateEdition
    $pTog.Controls.Add($chkUltimate)

    $chkViceCity = New-Object System.Windows.Forms.CheckBox
    $chkViceCity.UseMnemonic = $false
    $chkViceCity.Text = "Vice City Pack (9PLVSSH8849X)"
    $chkViceCity.Font = $fontBody
    $chkViceCity.ForeColor = $colText
    $chkViceCity.Location = New-Object System.Drawing.Point(290, 10)
    $chkViceCity.AutoSize = $true
    $chkViceCity.Checked = ($script:prefs.PSObject.Properties['viceCityPack'] -and [bool]$script:prefs.viceCityPack)
    $pTog.Controls.Add($chkViceCity)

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
                "# ButterCreme update-safe custom environment overrides",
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
        $chkViceCity.Checked = $false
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
        $script:prefs.viceCityPack = $chkViceCity.Checked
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
        $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction SilentlyContinue)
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
    $btnOpenSavesDir.Location = New-Object System.Drawing.Point(156, 504)
    $btnOpenSavesDir.Size = New-Object System.Drawing.Size(134, 34)
    $btnOpenSavesDir.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenSavesDir.FlatAppearance.BorderColor = $colBorder
    $btnOpenSavesDir.BackColor = $colBtnSec
    $btnOpenSavesDir.ForeColor = $colText
    $btnOpenSavesDir.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnOpenSavesDir)

    $btnImportOtherRepo = New-Object System.Windows.Forms.Button
    $btnImportOtherRepo.Text = "Import From Other Repo / Folder..."
    $btnImportOtherRepo.Font = $fontSmall
    $btnImportOtherRepo.Location = New-Object System.Drawing.Point(298, 504)
    $btnImportOtherRepo.Size = New-Object System.Drawing.Size(222, 34)
    $btnImportOtherRepo.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnImportOtherRepo.FlatAppearance.BorderColor = $colAccent
    $btnImportOtherRepo.BackColor = $colBtnBlue
    $btnImportOtherRepo.ForeColor = $colText
    $btnImportOtherRepo.Cursor = [System.Windows.Forms.Cursors]::Hand
    $svdlg.Controls.Add($btnImportOtherRepo)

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
            $stats = Get-SaveFolderStats $activeDir
            if (-not $stats.HasSaves) {
                [void]$lstCurSaves.Items.Add("(No save files found yet - click 'Import From Other Repo / Folder...' to pull existing saves)")
            } elseif ($stats.Containers.Count -gt 0) {
                foreach ($c in $stats.Containers) {
                    $kb = [math]::Round($c.Bytes / 1KB, 1)
                    $vPart = if ($c.Version) { " ($($c.Version))" } else { "" }
                    $asavTag = if ($c.IsAsav) { " [ASAV]" } else { "" }
                    $dt = if ($c.LatestWrite -gt [datetime]::MinValue) { $c.LatestWrite.ToString("yyyy-MM-dd HH:mm") } else { "" }
                    [void]$lstCurSaves.Items.Add(("{0,-26} {1,-11} {2,8} KB   {3}{4}" -f ($c.Name + $vPart), $c.Kind, $kb, $dt, $asavTag))
                }
            } else {
                $files = @(Get-ChildItem -LiteralPath $activeDir -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 40)
                foreach ($f in $files) {
                    $kb = [math]::Round($f.Length / 1KB, 1)
                    [void]$lstCurSaves.Items.Add(("{0,-36} {1,8} KB   {2}" -f $f.Name, $kb, $f.LastWriteTime.ToString("yyyy-MM-dd HH:mm")))
                }
            }
        } else {
            [void]$lstCurSaves.Items.Add("(Saves folder does not exist yet - will be created when the game saves or when you import)")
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
        if (-not (Test-Path -LiteralPath $src -PathType Container) -or @(Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction SilentlyContinue).Count -eq 0) {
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
    $btnImportOtherRepo.Add_Click({
        Show-CarryOverDialog
        & $refreshSavesUi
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

function Scrub-LogTextForPrivacy([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    $out = $Text
    try {
        $uName = $env:USERNAME
        if (-not [string]::IsNullOrWhiteSpace($uName)) {
            $escU = [Regex]::Escape($uName)
            $out = [Regex]::Replace($out, "(?i)([A-Za-z]:[\\/]Users[\\/])$escU([\\/])", '${1}<USER>${2}')
            $out = [Regex]::Replace($out, "(?i)\b$escU\b", "<USER>")
        }
        $uProf = $env:USERPROFILE
        if (-not [string]::IsNullOrWhiteSpace($uProf)) {
            $escP = [Regex]::Escape($uProf)
            $out = [Regex]::Replace($out, "(?i)$escP", "C:\Users\<USER>")
        }
    } catch {}
    return $out
}

function Initialize-BugReportPacker {
    if ("BcBugReportPacker" -as [type]) { return $true }
    try {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
        $src = @'
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

public sealed class BcBugReportPacker {
    private long _bytesTotal;
    private long _bytesDone;
    private long _zipBytes;
    private volatile int _fileIndex;
    private volatile int _fileCount;
    private volatile int _partCount;
    private volatile bool _highCompression;
    private volatile string _step = "Preparing...";
    private volatile string _currentFile = "";
    private volatile bool _logsPacked;
    private volatile bool _done;
    private volatile bool _ok;
    private volatile bool _cancelled;
    private volatile string _error = "";
    private volatile string _userReportText;
    public volatile bool CancelRequested;
    private readonly List<string> _included = new List<string>();
    private readonly List<string> _zipPaths = new List<string>();
    private readonly List<long> _zipSizes = new List<long>();
    private readonly object _incLock = new object();
    private readonly object _evLock = new object();
    private ManualResetEventSlim _submitEvent;
    private bool _evDisposed;

    public const long DefaultMaxPartBytes = 23L * 1024 * 1024;
    public const long HighCompressionThresholdBytes = 40L * 1024 * 1024;

    public long BytesTotal { get { return Interlocked.Read(ref _bytesTotal); } }
    public long BytesDone  { get { return Interlocked.Read(ref _bytesDone); } }
    public long ZipBytes   { get { return Interlocked.Read(ref _zipBytes); } }
    public int FileIndex   { get { return _fileIndex; } }
    public int FileCount   { get { return _fileCount; } }
    public int PartCount   { get { return _partCount; } }
    public bool HighCompression { get { return _highCompression; } }
    public string Step        { get { return _step; } }
    public string CurrentFile { get { return _currentFile; } }
    public bool LogsPacked { get { return _logsPacked; } }
    public bool Done       { get { return _done; } }
    public bool Ok         { get { return _ok; } }
    public bool Cancelled  { get { return _cancelled; } }
    public string Error    { get { return _error; } }

    public string[] GetIncludedFiles() {
        lock (_incLock) { return _included.ToArray(); }
    }

    public string[] GetZipPaths() {
        lock (_incLock) { return _zipPaths.ToArray(); }
    }

    public long[] GetZipSizes() {
        lock (_incLock) { return _zipSizes.ToArray(); }
    }

    public void Complete(string userReportText) {
        _userReportText = userReportText ?? "";
        lock (_evLock) {
            if (!_evDisposed && _submitEvent != null) { _submitEvent.Set(); }
        }
    }

    public void Cancel() {
        CancelRequested = true;
        lock (_evLock) {
            if (!_evDisposed && _submitEvent != null) { _submitEvent.Set(); }
        }
    }

    public Thread StartAsync(string zipPath, string summaryText, string[] srcPaths, string[] entryNames, string userName, string userProfile) {
        return StartAsync(zipPath, summaryText, srcPaths, entryNames, userName, userProfile, false);
    }

    public Thread StartAsync(string zipPath, string summaryText, string[] srcPaths, string[] entryNames, string userName, string userProfile, bool holdForUserReport) {
        return StartAsync(zipPath, summaryText, srcPaths, entryNames, userName, userProfile, holdForUserReport, DefaultMaxPartBytes);
    }

    public Thread StartAsync(string zipPath, string summaryText, string[] srcPaths, string[] entryNames, string userName, string userProfile, bool holdForUserReport, long maxPartBytes) {
        if (holdForUserReport) {
            lock (_evLock) {
                if (_submitEvent == null && !_evDisposed) { _submitEvent = new ManualResetEventSlim(false); }
            }
        }
        var t = new Thread(() => Run(zipPath, summaryText, srcPaths, entryNames, userName, userProfile, holdForUserReport, maxPartBytes));
        t.IsBackground = true;
        t.Priority = ThreadPriority.BelowNormal;
        t.Start();
        return t;
    }

    public void Run(string zipPath, string summaryText, string[] srcPaths, string[] entryNames, string userName, string userProfile) {
        Run(zipPath, summaryText, srcPaths, entryNames, userName, userProfile, false, DefaultMaxPartBytes);
    }

    public void Run(string zipPath, string summaryText, string[] srcPaths, string[] entryNames, string userName, string userProfile, bool holdForUserReport) {
        Run(zipPath, summaryText, srcPaths, entryNames, userName, userProfile, holdForUserReport, DefaultMaxPartBytes);
    }

    private static string ScrubLine(string line, string userName, string userProfile, Regex rxUserPath, Regex rxUserWord, Regex rxUserProf) {
        if (string.IsNullOrEmpty(line)) return line;
        bool maybeUser = !string.IsNullOrEmpty(userName) && line.IndexOf(userName, StringComparison.OrdinalIgnoreCase) >= 0;
        bool maybeProf = !string.IsNullOrEmpty(userProfile) && line.IndexOf(userProfile, StringComparison.OrdinalIgnoreCase) >= 0;
        if (maybeUser || maybeProf) {
            if (rxUserPath != null) line = rxUserPath.Replace(line, "${1}<USER>${2}");
            if (rxUserWord != null) line = rxUserWord.Replace(line, "<USER>");
            if (rxUserProf != null) line = rxUserProf.Replace(line, @"C:\Users\<USER>");
        }
        return line;
    }

    public void Run(string zipPath, string summaryText, string[] srcPaths, string[] entryNames, string userName, string userProfile, bool holdForUserReport, long maxPartBytes) {
        var utf8NoBom = new UTF8Encoding(false);
        Regex rxUserPath = null, rxUserWord = null, rxUserProf = null;
        try {
            if (!string.IsNullOrWhiteSpace(userName)) {
                string escU = Regex.Escape(userName);
                rxUserPath = new Regex(@"([A-Za-z]:[\\/]Users[\\/])" + escU + @"([\\/])", RegexOptions.IgnoreCase | RegexOptions.Compiled);
                rxUserWord = new Regex(@"\b" + escU + @"\b", RegexOptions.IgnoreCase | RegexOptions.Compiled);
            }
            if (!string.IsNullOrWhiteSpace(userProfile)) {
                string escP = Regex.Escape(userProfile);
                rxUserProf = new Regex(escP, RegexOptions.IgnoreCase | RegexOptions.Compiled);
            }
        } catch {}

        if (holdForUserReport) {
            lock (_evLock) {
                if (_submitEvent == null && !_evDisposed) { _submitEvent = new ManualResetEventSlim(false); }
            }
        }

        if (maxPartBytes <= 0) maxPartBytes = DefaultMaxPartBytes;
        if (maxPartBytes < 256L * 1024) maxPartBytes = 256L * 1024;
        long flushMargin = Math.Min(1024L * 1024, Math.Max(64L * 1024, maxPartBytes / 12));
        long softSplit = Math.Max(128L * 1024, maxPartBytes - flushMargin);

        int count = (srcPaths != null) ? srcPaths.Length : 0;
        _fileCount = count;
        long total = 0;
        long[] lengths = new long[count];
        for (int i = 0; i < count; i++) {
            try {
                if (!string.IsNullOrEmpty(srcPaths[i]) && File.Exists(srcPaths[i])) {
                    long len = new FileInfo(srcPaths[i]).Length;
                    lengths[i] = len;
                    total += len;
                }
            } catch {}
        }
        Interlocked.Exchange(ref _bytesTotal, total);

        bool useOptimal = (total > HighCompressionThresholdBytes);
        _highCompression = useOptimal;
        CompressionLevel compLevel = useOptimal ? CompressionLevel.Optimal : CompressionLevel.Fastest;

        string parentDir = Path.GetDirectoryName(zipPath) ?? "";
        string stem = Path.GetFileNameWithoutExtension(zipPath);
        string ext = Path.GetExtension(zipPath);
        if (string.IsNullOrEmpty(ext)) ext = ".zip";

        var partTempPaths = new List<string>();
        var finalPaths = new List<string>();
        var finalSizes = new List<long>();
        long closedPartsBytes = 0;
        FileStream zfs = null;
        ZipArchive zip = null;
        bool removePartial = false;

        Action openNextPart = () => {
            int nextIdx = partTempPaths.Count + 1;
            string pPath = Path.Combine(parentDir, stem + ".p" + nextIdx + ".part");
            if (File.Exists(pPath)) File.Delete(pPath);
            partTempPaths.Add(pPath);
            _partCount = nextIdx;
            zfs = new FileStream(pPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536);
            zip = new ZipArchive(zfs, ZipArchiveMode.Create, false, utf8NoBom);
        };

        Action closeCurrentPart = () => {
            if (zip != null) { zip.Dispose(); zip = null; }
            if (zfs != null) { zfs.Dispose(); zfs = null; }
            if (partTempPaths.Count > 0) {
                string lastP = partTempPaths[partTempPaths.Count - 1];
                try { if (File.Exists(lastP)) closedPartsBytes += new FileInfo(lastP).Length; } catch {}
            }
            Interlocked.Exchange(ref _zipBytes, closedPartsBytes);
        };

        try {
            if (!string.IsNullOrEmpty(parentDir)) Directory.CreateDirectory(parentDir);
            openNextPart();

            _step = "Writing system summary...";
            var sumEntry = zip.CreateEntry("system-summary.txt", compLevel);
            using (var sw = new StreamWriter(sumEntry.Open(), utf8NoBom, 16384)) {
                sw.Write(summaryText ?? "");
            }
            lock (_incLock) { _included.Add("system-summary.txt"); }

            long baseBytes = 0;
            for (int i = 0; i < count; i++) {
                if (CancelRequested) { removePartial = true; _cancelled = true; return; }
                string sp = srcPaths[i];
                string en = (entryNames != null && i < entryNames.Length) ? entryNames[i] : Path.GetFileName(sp);
                string enBase = Path.GetFileNameWithoutExtension(en);
                string enExt = Path.GetExtension(en);
                long fLen = lengths[i];
                _fileIndex = i + 1;
                _currentFile = en;
                _step = "Packing";

                if (zfs.Position >= softSplit) {
                    closeCurrentPart();
                    openNextPart();
                }

                try {
                    using (var fs = new FileStream(sp, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 131072))
                    using (var sr = new StreamReader(fs, Encoding.UTF8, true, 65536)) {
                        int chunkIdx = 1;
                        string curEntryName = en;
                        Stream es = zip.CreateEntry(curEntryName, compLevel).Open();
                        StreamWriter sw = new StreamWriter(es, utf8NoBom, 65536);
                        try {
                            string line;
                            int lineNum = 0;
                            while ((line = sr.ReadLine()) != null) {
                                sw.Write(ScrubLine(line, userName, userProfile, rxUserPath, rxUserWord, rxUserProf));
                                sw.Write('\n');
                                lineNum++;
                                bool checkNow = ((lineNum & 255) == 0) || (zfs.Position >= (softSplit - flushMargin / 2) && (lineNum & 15) == 0);
                                if (checkNow) {
                                    long curPos = baseBytes + fs.Position;
                                    if (curPos > total && total > 0) curPos = total;
                                    Interlocked.Exchange(ref _bytesDone, curPos);
                                    Interlocked.Exchange(ref _zipBytes, closedPartsBytes + zfs.Position);
                                    if (CancelRequested) { removePartial = true; _cancelled = true; return; }
                                    if (zfs.Position >= (softSplit - flushMargin / 2)) {
                                        sw.Flush();
                                    }
                                    if (zfs.Position >= softSplit) {
                                        sw.Dispose(); sw = null;
                                        es.Dispose(); es = null;
                                        lock (_incLock) { _included.Add(curEntryName); }
                                        closeCurrentPart();
                                        openNextPart();
                                        chunkIdx++;
                                        curEntryName = enBase + ".part" + chunkIdx + enExt;
                                        es = zip.CreateEntry(curEntryName, compLevel).Open();
                                        sw = new StreamWriter(es, utf8NoBom, 65536);
                                    }
                                }
                            }
                        } finally {
                            if (sw != null) sw.Dispose();
                            if (es != null) es.Dispose();
                        }
                        lock (_incLock) { _included.Add(curEntryName); }
                    }
                } catch {
                    if (CancelRequested) { removePartial = true; _cancelled = true; return; }
                }
                baseBytes += fLen;
                Interlocked.Exchange(ref _bytesDone, baseBytes);
            }

            if (CancelRequested) { removePartial = true; _cancelled = true; return; }
            try { zfs.Flush(); Interlocked.Exchange(ref _zipBytes, closedPartsBytes + zfs.Position); } catch {}
            _logsPacked = true;

            if (holdForUserReport) {
                _step = "Ready";
                ManualResetEventSlim ev = null;
                lock (_evLock) { ev = _submitEvent; }
                if (ev != null) { ev.Wait(); }
                if (CancelRequested) { removePartial = true; _cancelled = true; return; }
            }

            string cleanRep = null;
            string uRep = _userReportText;
            if (!string.IsNullOrWhiteSpace(uRep)) {
                cleanRep = ScrubLine(uRep, userName, userProfile, rxUserPath, rxUserWord, rxUserProf);
            }

            int totalParts = partTempPaths.Count;
            if (totalParts > 1) {
                var piSb = new StringBuilder();
                piSb.AppendLine("This bug report was automatically split into " + totalParts + " standalone .zip files so each stays under GitHub's 25 MB upload limit.");
                piSb.AppendLine("Parts:");
                for (int k = 1; k <= totalParts; k++) {
                    piSb.AppendLine("  - " + stem + "-part" + k + "of" + totalParts + ext);
                }
                if (cleanRep != null) {
                    piSb.AppendLine();
                    piSb.AppendLine("user-report.txt is included in this part (and in part 1 when space permits).");
                }
                var piEntry = zip.CreateEntry("PARTS-INFO.txt", CompressionLevel.Fastest);
                using (var sw = new StreamWriter(piEntry.Open(), utf8NoBom, 4096)) { sw.Write(piSb.ToString()); }
                lock (_incLock) { _included.Add("PARTS-INFO.txt"); }
            }

            if (cleanRep != null) {
                _step = "Adding your notes...";
                var urEntry = zip.CreateEntry("user-report.txt", CompressionLevel.Fastest);
                using (var sw = new StreamWriter(urEntry.Open(), utf8NoBom, 8192)) {
                    sw.Write(cleanRep);
                    if (!cleanRep.EndsWith("\n")) sw.Write('\n');
                }
                lock (_incLock) { _included.Add("user-report.txt"); }
            }

            if (CancelRequested) { removePartial = true; _cancelled = true; return; }
            _step = "Finalizing zip archive...";
            closeCurrentPart();

            for (int k = 0; k < totalParts; k++) {
                string dst = (totalParts == 1)
                    ? zipPath
                    : Path.Combine(parentDir, stem + "-part" + (k + 1) + "of" + totalParts + ext);
                if (File.Exists(dst)) File.Delete(dst);
                File.Move(partTempPaths[k], dst);
                finalPaths.Add(dst);
            }

            // When split across multiple zips, also place a copy of user-report.txt in part 1 if it fits safely
            if (totalParts > 1 && cleanRep != null && finalPaths.Count > 0) {
                try {
                    long p1Len = new FileInfo(finalPaths[0]).Length;
                    long repBytes = utf8NoBom.GetByteCount(cleanRep);
                    if (p1Len + repBytes + 8192L < maxPartBytes) {
                        using (var z1 = ZipFile.Open(finalPaths[0], ZipArchiveMode.Update)) {
                            var existing = z1.GetEntry("user-report.txt");
                            if (existing != null) existing.Delete();
                            var ur1 = z1.CreateEntry("user-report.txt", CompressionLevel.Fastest);
                            using (var sw1 = new StreamWriter(ur1.Open(), utf8NoBom, 8192)) {
                                sw1.Write(cleanRep);
                                if (!cleanRep.EndsWith("\n")) sw1.Write('\n');
                            }
                        }
                    }
                } catch {}
            }

            long grandTotal = 0;
            for (int k = 0; k < finalPaths.Count; k++) {
                long sz = 0;
                try { sz = new FileInfo(finalPaths[k]).Length; } catch {}
                finalSizes.Add(sz);
                grandTotal += sz;
            }
            lock (_incLock) {
                _zipPaths.Clear(); _zipPaths.AddRange(finalPaths);
                _zipSizes.Clear(); _zipSizes.AddRange(finalSizes);
            }
            Interlocked.Exchange(ref _zipBytes, grandTotal);
            _ok = true;
        } catch (Exception ex) {
            removePartial = true;
            _error = ex.Message;
        } finally {
            try { if (zip != null) zip.Dispose(); } catch {}
            try { if (zfs != null) zfs.Dispose(); } catch {}
            if (removePartial) {
                foreach (string pp in partTempPaths) {
                    try { if (File.Exists(pp)) File.Delete(pp); } catch {}
                }
                foreach (string fp in finalPaths) {
                    try { if (File.Exists(fp)) File.Delete(fp); } catch {}
                }
            }
            lock (_evLock) {
                _evDisposed = true;
                if (_submitEvent != null) {
                    try { _submitEvent.Dispose(); } catch {}
                    _submitEvent = null;
                }
            }
            _done = true;
        }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    private struct MEMORYSTATUSEX {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    private static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);

    public static double GetTotalRamGb() {
        try {
            var ms = new MEMORYSTATUSEX { dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX)) };
            if (GlobalMemoryStatusEx(ref ms) && ms.ullTotalPhys > 0) {
                return Math.Round(ms.ullTotalPhys / (1024.0 * 1024.0 * 1024.0), 1);
            }
        } catch {}
        return 0.0;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHParseDisplayName(string name, IntPtr bindingContext, out IntPtr pidl, uint sfgaoIn, out uint psfgaoOut);

    [DllImport("shell32.dll")]
    private static extern int SHOpenFolderAndSelectItems(IntPtr pidlFolder, uint cidl, [MarshalAs(UnmanagedType.LPArray)] IntPtr[] apidl, uint dwFlags);

    [DllImport("shell32.dll")]
    private static extern void ILFree(IntPtr pidl);

    [DllImport("shell32.dll")]
    private static extern IntPtr ILFindLastID(IntPtr pidl);

    [DllImport("shell32.dll")]
    private static extern IntPtr ILClone(IntPtr pidl);

    [DllImport("shell32.dll")]
    private static extern bool ILRemoveLastID(IntPtr pidl);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern void SHChangeNotify(uint wEventId, uint uFlags, string dwItem1, IntPtr dwItem2);

    private const uint SHCNE_CREATE = 0x00000002;
    private const uint SHCNF_PATHW  = 0x0005;

    public static bool RevealInExplorer(string fullPath, bool selectFile) {
        if (string.IsNullOrWhiteSpace(fullPath)) return false;
        IntPtr fullPidl = IntPtr.Zero;
        IntPtr folderPidl = IntPtr.Zero;
        try {
            if (selectFile) {
                SHChangeNotify(SHCNE_CREATE, SHCNF_PATHW, fullPath, IntPtr.Zero);
            }
            uint sfgao;
            int hr = SHParseDisplayName(fullPath, IntPtr.Zero, out fullPidl, 0, out sfgao);
            if (hr != 0 || fullPidl == IntPtr.Zero) return false;
            if (!selectFile) {
                return SHOpenFolderAndSelectItems(fullPidl, 0, null, 0) == 0;
            }
            folderPidl = ILClone(fullPidl);
            if (folderPidl == IntPtr.Zero || !ILRemoveLastID(folderPidl)) return false;
            IntPtr itemPidl = ILFindLastID(fullPidl);
            return SHOpenFolderAndSelectItems(folderPidl, 1, new[] { itemPidl }, 0) == 0;
        } catch {
            return false;
        } finally {
            if (folderPidl != IntPtr.Zero) ILFree(folderPidl);
            if (fullPidl != IntPtr.Zero) ILFree(fullPidl);
        }
    }

    public static bool RevealFilesInExplorer(string[] fullPaths) {
        if (fullPaths == null || fullPaths.Length == 0) return false;
        if (fullPaths.Length == 1) return RevealInExplorer(fullPaths[0], true);
        var allocPidls = new List<IntPtr>();
        var childPidls = new List<IntPtr>();
        IntPtr folderPidl = IntPtr.Zero;
        try {
            string baseDir = null;
            foreach (string raw in fullPaths) {
                if (string.IsNullOrWhiteSpace(raw) || !File.Exists(raw)) continue;
                string d = Path.GetDirectoryName(raw) ?? "";
                if (baseDir == null) { baseDir = d; }
                else if (!string.Equals(baseDir, d, StringComparison.OrdinalIgnoreCase)) { continue; }
                SHChangeNotify(SHCNE_CREATE, SHCNF_PATHW, raw, IntPtr.Zero);
                IntPtr p; uint sfgao;
                if (SHParseDisplayName(raw, IntPtr.Zero, out p, 0, out sfgao) == 0 && p != IntPtr.Zero) {
                    allocPidls.Add(p);
                    if (folderPidl == IntPtr.Zero) {
                        folderPidl = ILClone(p);
                        if (folderPidl != IntPtr.Zero && !ILRemoveLastID(folderPidl)) {
                            ILFree(folderPidl); folderPidl = IntPtr.Zero;
                        }
                    }
                    IntPtr last = ILFindLastID(p);
                    if (last != IntPtr.Zero) childPidls.Add(last);
                }
            }
            if (folderPidl == IntPtr.Zero || childPidls.Count == 0) return false;
            return SHOpenFolderAndSelectItems(folderPidl, (uint)childPidls.Count, childPidls.ToArray(), 0) == 0;
        } catch {
            return false;
        } finally {
            if (folderPidl != IntPtr.Zero) ILFree(folderPidl);
            foreach (IntPtr p in allocPidls) { try { ILFree(p); } catch {} }
        }
    }
}
'@
        Add-Type -TypeDefinition $src -ReferencedAssemblies @("System.IO.Compression", "System.IO.Compression.FileSystem") -ErrorAction Stop
        return $true
    } catch {
        return $false
    }
}

function Show-InExplorer([string]$TargetPath = "", [switch]$SelectFile, [string[]]$SelectFiles = $null) {
    $multi = @($SelectFiles | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($multi.Count -gt 0) {
        try {
            if ((Initialize-BugReportPacker) -and [BcBugReportPacker]::RevealFilesInExplorer($multi)) {
                return
            }
        } catch {}
        try { Start-Process explorer.exe -ArgumentList ("/select,`"" + $multi[0] + "`"") } catch {}
        return
    }
    if ([string]::IsNullOrWhiteSpace($TargetPath)) { return }
    try {
        if ((Initialize-BugReportPacker) -and [BcBugReportPacker]::RevealInExplorer($TargetPath, [bool]$SelectFile)) {
            return
        }
    } catch {}
    try {
        if ($SelectFile) {
            Start-Process explorer.exe -ArgumentList ("/select,`"" + $TargetPath + "`"")
        } else {
            Start-Process explorer.exe -ArgumentList "`"$TargetPath`""
        }
    } catch {}
}

function Format-CompactBytes([long]$Bytes) {
    if ($Bytes -ge 1GB) { return ("{0:N2} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N1} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N0} KB" -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Get-BugReportInputs($CrashReport = $null) {
    $logsRoot = Join-Path $rootDir "logs"
    New-Item -ItemType Directory -Path $logsRoot -Force | Out-Null
    $ts = Get-Date -Format "yyyyMMdd-HHmmss"
    $zipPath = Join-Path $logsRoot ("buttercreme-bugreport-" + $ts + ".zip")

    $ramGb = 0.0
    if ("BcBugReportPacker" -as [type]) {
        $ramGb = [BcBugReportPacker]::GetTotalRamGb()
    }
    if ($ramGb -le 0 -and $script:sysAudit -and $script:sysAudit.ReqItems) {
        foreach ($ri in $script:sysAudit.ReqItems) {
            if ($ri.Name -like "*Memory*" -and $ri.Value -match '([0-9]+(?:\.[0-9]+)?)\s*GB') {
                $ramGb = [double]$Matches[1]; break
            }
        }
    }

    $summaryLines = New-Object System.Collections.Generic.List[string]
    $bs = if ($script:buildState) { $script:buildState } else { $null }
    $bMeta = if ($bs -and $bs.HasNormal) { $bs.NormalLabel } else { "not installed / local" }
    $gpuLabel = if ($script:gpuInfo) {
        if ($script:gpuInfo.VramGb -gt 0) { "$($script:gpuInfo.Name) ($($script:gpuInfo.VramGb) GB VRAM)" } else { $script:gpuInfo.Name }
    } else { "Unknown" }
    $osLine = if ($script:sysAudit -and $script:sysAudit.ReqItems -and $script:sysAudit.ReqItems.Count -gt 0) { $script:sysAudit.ReqItems[0].Value } else { [Environment]::OSVersion.VersionString }

    $summaryLines.Add("### System & Launcher Info")
    $summaryLines.Add("- **ButterCreme Build:** $bMeta")
    if ($bs -and $bs.HasDiag) {
        $summaryLines.Add("- **Diagnostic Build:** $($bs.DiagLabel)")
    }
    $summaryLines.Add("- **Launcher:** v$($script:launcherCfg.launcherVersion)")
    $summaryLines.Add("- **Preset / Shaders:** $($script:selectedPreset) / $($script:selectedPipelineMode)")
    $summaryLines.Add("- **GPU:** $gpuLabel")
    if ($ramGb -gt 0) { $summaryLines.Add("- **System RAM:** $ramGb GB") }
    $summaryLines.Add("- **OS:** $osLine")
    if ($script:sysAudit) {
        $summaryLines.Add("- **Checks:** $($script:sysAudit.ReqSummary)")
        $summaryLines.Add("- **Boosts:** $($script:sysAudit.PerfSummary)")
    }
    try {
        $esBug = Read-EngineSwitches -TargetBinDir $binDir
        if (@($esBug.Entries).Count -gt 0) {
            $esParts = @($esBug.Entries | ForEach-Object { Format-EngineSwitchDisplay -Key $_.Key -Value $_.Value -IsUnset ([bool]$_.IsUnset) })
            $summaryLines.Add("- **Engine Switches:** " + ($esParts -join ", "))
        }
        if (@($esBug.Warnings).Count -gt 0) {
            $summaryLines.Add("- **Engine Switch Warnings:** " + (@($esBug.Warnings) -join " | "))
        }
    } catch {}
    if (Get-Command Get-ViperFrameworkStatus -ErrorAction SilentlyContinue) {
        try {
            $vsBug = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
            $modTagParts = New-Object System.Collections.Generic.List[string]
            if ($vsBug.Installed) {
                $vEnTxt = if ($vsBug.Enabled) { "ON" } else { "OFF" }
                $vPrivTxt = if ($vsBug.AllowTelemetry) { "telemetry=ON" } else { "privacy=OFFLINE" }
                $modTagParts.Add("VIper v$($vsBug.Version) ($vEnTxt, $vPrivTxt)")
            }
            if ($vsBug.Enabled -and $vsBug.EnabledViperModCount -gt 0) {
                $vNames = @((Get-InstalledViperMods $rootDir) | Where-Object { $_.Enabled -and -not $_.IsFramework } | Select-Object -ExpandProperty FileName)
                if ($vNames.Count -gt 0) { $modTagParts.Add("VIper mods: " + ($vNames -join ", ")) }
            }
            if ($vsBug.Enabled -and $vsBug.EnabledViseModCount -gt 0) {
                $viNames = @((Get-InstalledViseMods $rootDir) | Where-Object { $_.Enabled } | Select-Object -ExpandProperty DisplayName)
                if ($viNames.Count -gt 0) { $modTagParts.Add("VISE mods: " + ($viNames -join ", ")) }
            }
            if ($vsBug.HasManagerExe) {
                $ovTag = if ($vsBug.AllowOverlayHost) { "Ctrl+R=ON" } else { "Ctrl+R=OFF" }
                $modTagParts.Add("ViperMgr v$($vsBug.ManagerVersion) ($ovTag)")
            }
            if ($vsBug.EnabledNativeCount -gt 0) {
                $nNames = @((Get-InstalledNativeMods -RootDir $rootDir -BinDir $binDir) | Where-Object { $_.Enabled } | Select-Object -ExpandProperty FileName)
                if ($nNames.Count -gt 0) { $modTagParts.Add("Native mods: " + ($nNames -join ", ")) }
            }
            if ($script:prefs -and $script:prefs.enableMfgUnlocker) { $modTagParts.Add("MFGUnlocker=ON") }
            if ($modTagParts.Count -gt 0) {
                $summaryLines.Add("- **Mods / VIper:** " + ($modTagParts -join " | "))
            }
        } catch {}
    }
    $crHasCode = $false
    if ($CrashReport) {
        $crExc = if ($CrashReport.PSObject.Properties['exceptionHex'] -and $CrashReport.exceptionHex) { ([string]$CrashReport.exceptionHex).Trim() } else { "" }
        $crHex = if ($CrashReport.PSObject.Properties['exitHex'] -and $CrashReport.exitHex) { ([string]$CrashReport.exitHex).Trim() } else { "" }
        $crExitNonZero = ($CrashReport.PSObject.Properties['exitCode'] -and $null -ne $CrashReport.exitCode -and ([string]$CrashReport.exitCode) -ne "" -and ([string]$CrashReport.exitCode) -ne "0")
        $crHasCode = (($crExc -and $crExc -notmatch '^0x0+$') -or ($crHex -and $crHex -notmatch '^0x0+$') -or $crExitNonZero)
    }
    if ($CrashReport -and $crHasCode) {
        $summaryLines.Add("")
        $summaryLines.Add("### Crash Summary")
        if ($CrashReport.exitCode -ne $null -or $CrashReport.exitHex) {
            $summaryLines.Add("- **Exit Code:** $($CrashReport.exitCode) ($($CrashReport.exitHex))")
        }
        if ($CrashReport.title) { $summaryLines.Add("- **Auto-Diagnosis:** $($CrashReport.title)") }
        if ($CrashReport.channel) { $summaryLines.Add("- **Channel / Preset:** $($CrashReport.channel) / $($CrashReport.preset)") }
        if ($CrashReport.build) { $summaryLines.Add("- **Reported Build:** $($CrashReport.build)") }
    } else {
        $summaryLines.Add("")
        $summaryLines.Add("### Crash Summary")
        $summaryLines.Add("- **Status:** No hard crash or exit code was recorded for this session. The attached logs and user report will need to be descriptive to diagnose this issue.")
        if ($CrashReport) {
            if ($CrashReport.title) { $summaryLines.Add("- **Note:** $($CrashReport.title)") }
            if ($CrashReport.channel) { $summaryLines.Add("- **Channel / Preset:** $($CrashReport.channel) / $($CrashReport.preset)") }
            if ($CrashReport.build) { $summaryLines.Add("- **Reported Build:** $($CrashReport.build)") }
        }
    }
    $summaryText = Scrub-LogTextForPrivacy (($summaryLines -join "`r`n") + "`r`n")

    # Gather up to 3 most recent unique .log files (always prioritizing the crashing log if referenced)
    $seenPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $pickedFiles = New-Object System.Collections.Generic.List[object]
    if ($CrashReport -and $CrashReport.PSObject.Properties['logFile'] -and -not [string]::IsNullOrWhiteSpace([string]$CrashReport.logFile)) {
        $crLog = [string]$CrashReport.logFile
        if ((Test-Path -LiteralPath $crLog -PathType Leaf) -and $seenPaths.Add($crLog)) {
            try { $pickedFiles.Add((Get-Item -LiteralPath $crLog)) } catch {}
        }
    }
    $searchDirs = @($logsRoot, $rootDir, $binDir, (Join-Path $rootDir "data\7952987A"))
    $logCands = New-Object System.Collections.Generic.List[object]
    foreach ($sd in $searchDirs) {
        if (Test-Path -LiteralPath $sd -PathType Container) {
            foreach ($f in (Get-ChildItem -LiteralPath $sd -Filter "*.log" -File -ErrorAction SilentlyContinue)) {
                if ($seenPaths.Add($f.FullName)) { $logCands.Add($f) }
            }
        }
    }
    $needLogs = [Math]::Max(0, (3 - $pickedFiles.Count))
    if ($needLogs -gt 0) {
        foreach ($lf in ($logCands | Sort-Object LastWriteTime -Descending | Select-Object -First $needLogs)) {
            $pickedFiles.Add($lf)
        }
    }
    $lcPath = Join-Path $logsRoot "last-crash.json"
    if (Test-Path -LiteralPath $lcPath -PathType Leaf) {
        try { $pickedFiles.Add((Get-Item -LiteralPath $lcPath)) } catch {}
    }
    if (Get-Command Get-ViperPaths -ErrorAction SilentlyContinue) {
        try {
            $vpBug = Get-ViperPaths $rootDir
            if (Test-Path -LiteralPath $vpBug.CoreLogFile -PathType Leaf) {
                if ($seenPaths.Add($vpBug.CoreLogFile)) { $pickedFiles.Add((Get-Item -LiteralPath $vpBug.CoreLogFile)) }
            }
            if (Test-Path -LiteralPath $vpBug.AsiLogFile -PathType Leaf) {
                if ($seenPaths.Add($vpBug.AsiLogFile)) { $pickedFiles.Add((Get-Item -LiteralPath $vpBug.AsiLogFile)) }
            }
            $stBug = Read-ViperSessionStatus -RootDir $rootDir
            if ($stBug -and $stBug.Found -and $stBug.StatusPath -and (Test-Path -LiteralPath $stBug.StatusPath -PathType Leaf)) {
                if ($seenPaths.Add($stBug.StatusPath)) { $pickedFiles.Add((Get-Item -LiteralPath $stBug.StatusPath)) }
            }
        } catch {}
    }

    $usedNames = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    [void]$usedNames.Add("system-summary.txt")
    [void]$usedNames.Add("user-report.txt")
    [void]$usedNames.Add("PARTS-INFO.txt")
    $srcPaths = New-Object System.Collections.Generic.List[string]
    $entryNames = New-Object System.Collections.Generic.List[string]
    foreach ($pf in $pickedFiles) {
        $dstName = $pf.Name
        $base = [System.IO.Path]::GetFileNameWithoutExtension($pf.Name)
        $ext = [System.IO.Path]::GetExtension($pf.Name)
        $idx = 1
        while (-not $usedNames.Add($dstName)) {
            $dstName = "$base-$idx$ext"
            $idx++
        }
        $srcPaths.Add($pf.FullName)
        $entryNames.Add($dstName)
    }

    return [PSCustomObject]@{
        ZipPath     = $zipPath
        SummaryText = $summaryText
        RamGb       = $ramGb
        SrcPaths    = [string[]]$srcPaths.ToArray()
        EntryNames  = [string[]]$entryNames.ToArray()
    }
}

function New-SanitizedBugReportZip($CrashReport = $null, [string]$UserReportText = "") {
    $hasPacker = Initialize-BugReportPacker
    $inp = Get-BugReportInputs -CrashReport $CrashReport
    if ($hasPacker) {
        $packer = New-Object BcBugReportPacker
        if (-not [string]::IsNullOrWhiteSpace($UserReportText)) { $packer.Complete($UserReportText) }
        $packer.Run($inp.ZipPath, $inp.SummaryText, $inp.SrcPaths, $inp.EntryNames, [string]$env:USERNAME, [string]$env:USERPROFILE, $false)
        $zPaths = if ($packer.Ok) { [string[]]@($packer.GetZipPaths()) } else { [string[]]@() }
        $zSizes = if ($packer.Ok) { [long[]]@($packer.GetZipSizes()) } else { [long[]]@() }
        $firstZip = if ($zPaths.Count -gt 0) { $zPaths[0] } elseif ($packer.Ok) { $inp.ZipPath } else { "" }
        return [PSCustomObject]@{
            Ok        = [bool]$packer.Ok
            Cancelled = [bool]$packer.Cancelled
            ZipPath   = $firstZip
            ZipPaths  = $zPaths
            ZipSizes  = $zSizes
            ZipBytes  = [long]$packer.ZipBytes
            Files     = @($packer.GetIncludedFiles())
            Markdown  = $inp.SummaryText.Trim()
            RamGb     = [double]$inp.RamGb
            Error     = [string]$packer.Error
        }
    }
    # Fallback when C# compilation is unavailable
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $stageDir = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-bugreport-" + (Get-Date -Format "yyyyMMdd-HHmmss") + "-" + [guid]::NewGuid().ToString("N").Substring(0, 6))
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $included = New-Object System.Collections.Generic.List[string]
    try {
        [System.IO.File]::WriteAllText((Join-Path $stageDir "system-summary.txt"), $inp.SummaryText, $utf8NoBom)
        $included.Add("system-summary.txt")
        if (-not [string]::IsNullOrWhiteSpace($UserReportText)) {
            [System.IO.File]::WriteAllText((Join-Path $stageDir "user-report.txt"), ((Scrub-LogTextForPrivacy $UserReportText).TrimEnd() + "`n"), $utf8NoBom)
            $included.Add("user-report.txt")
        }
        for ($i = 0; $i -lt $inp.SrcPaths.Count; $i++) {
            try {
                $raw = Get-Content -LiteralPath $inp.SrcPaths[$i] -Raw -ErrorAction Stop
                [System.IO.File]::WriteAllText((Join-Path $stageDir $inp.EntryNames[$i]), (Scrub-LogTextForPrivacy $raw), $utf8NoBom)
                $included.Add($inp.EntryNames[$i])
            } catch {}
        }
        if (Test-Path -LiteralPath $inp.ZipPath -PathType Leaf) { Remove-Item -LiteralPath $inp.ZipPath -Force -ErrorAction SilentlyContinue }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($stageDir, $inp.ZipPath, [System.IO.Compression.CompressionLevel]::Fastest, $false)
        $zLen = try { (Get-Item -LiteralPath $inp.ZipPath).Length } catch { 0 }
        return [PSCustomObject]@{ Ok = $true; Cancelled = $false; ZipPath = $inp.ZipPath; ZipPaths = [string[]]@($inp.ZipPath); ZipSizes = [long[]]@([long]$zLen); ZipBytes = [long]$zLen; Files = @($included); Markdown = $inp.SummaryText.Trim(); RamGb = [double]$inp.RamGb; Error = "" }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Cancelled = $false; ZipPath = ""; ZipPaths = [string[]]@(); ZipSizes = [long[]]@(); ZipBytes = [long]0; Files = @(); Markdown = ""; RamGb = [double]$inp.RamGb; Error = $_.Exception.Message }
    } finally {
        if (Test-Path -LiteralPath $stageDir -PathType Container) { Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Show-BugReportComposerDialog($OwnerForm = $form, $CrashReport = $null, [string]$CaptureTo = "", [hashtable]$CaptureMock = $null) {
    $hasCrashCode = $false
    $codePart = ""
    if ($CrashReport) {
        $excHex = if ($CrashReport.PSObject.Properties['exceptionHex'] -and $CrashReport.exceptionHex) { ([string]$CrashReport.exceptionHex).Trim() } else { "" }
        $exHex = if ($CrashReport.PSObject.Properties['exitHex'] -and $CrashReport.exitHex) { ([string]$CrashReport.exitHex).Trim() } else { "" }
        if ($excHex -and $excHex -notmatch '^0x0+$') { $codePart = $excHex }
        elseif ($exHex -and $exHex -notmatch '^0x0+$') { $codePart = $exHex }
        $exNonZero = ($CrashReport.PSObject.Properties['exitCode'] -and $null -ne $CrashReport.exitCode -and ([string]$CrashReport.exitCode) -ne "" -and ([string]$CrashReport.exitCode) -ne "0")
        $hasCrashCode = ([bool]$codePart -or $exNonZero)
    }
    $initTitle = ""
    if ($CrashReport -and $CrashReport.title -and -not [string]::IsNullOrWhiteSpace([string]$CrashReport.title)) {
        $tClean = Scrub-LogTextForPrivacy ([string]$CrashReport.title).Trim()
        if ($hasCrashCode) {
            $suffix = if ($codePart) { $codePart } else { "exit $($CrashReport.exitCode)" }
            $initTitle = if ($tClean -notlike "*$suffix*") { "Crash: $tClean ($suffix)" } else { "Crash: $tClean" }
        } else {
            $initTitle = "Bug Report: $tClean (No Crash Code)"
        }
    } elseif ($hasCrashCode) {
        $suffix = if ($codePart) { $codePart } else { "exit $($CrashReport.exitCode)" }
        $initTitle = "Crash: Unexpected Exit ($suffix)"
    } else {
        $bTag = if ($script:buildState -and $script:buildState.HasNormal -and $script:buildState.NormalMeta -and $script:buildState.NormalMeta.tag) {
            ([string]$script:buildState.NormalMeta.tag).Trim()
        } else { "" }
        $initTitle = if ($bTag) { "Bug Report ($bTag - No Crash / Exit Code)" } else { "Bug Report (No Crash / Exit Code)" }
    }
    $initTitle = Limit-Utf8Bytes $initTitle 180

    $cdlg = New-Object System.Windows.Forms.Form
    $cdlg.Text = "Create Bug Report"
    $cdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $cdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $cdlg.ClientSize = New-Object System.Drawing.Size(576, 406)
    $cdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $cdlg.MaximizeBox = $false
    $cdlg.MinimizeBox = $false
    $cdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $cdlg.BackColor = $colBg
    $cdlg.ForeColor = $colText
    Enable-DarkTitleBar $cdlg
    Set-DoubleBuffered $cdlg

    $lblHdr = New-Object System.Windows.Forms.Label
    $lblHdr.UseMnemonic = $false
    $lblHdr.Text = "Create Bug Report"
    $lblHdr.Font = $fontCardTit
    $lblHdr.ForeColor = $colAccent
    $lblHdr.Location = New-Object System.Drawing.Point(20, 16)
    $lblHdr.Size = New-Object System.Drawing.Size(536, 22)
    $cdlg.Controls.Add($lblHdr)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.UseMnemonic = $false
    $lblSub.Text = "Add quick context below while we prepare your sanitized log bundle in the background."
    $lblSub.Font = $fontSmall
    $lblSub.ForeColor = $colMuted
    $lblSub.Location = New-Object System.Drawing.Point(20, 40)
    $lblSub.Size = New-Object System.Drawing.Size(536, 16)
    $cdlg.Controls.Add($lblSub)

    $lblTit = New-Object System.Windows.Forms.Label
    $lblTit.UseMnemonic = $false
    $lblTit.Text = "ISSUE TITLE (EDITABLE - AUTO-FILLED)"
    $lblTit.Font = $fontCardTag
    $lblTit.ForeColor = $colAccent
    $lblTit.Location = New-Object System.Drawing.Point(20, 66)
    $lblTit.Size = New-Object System.Drawing.Size(536, 16)
    $cdlg.Controls.Add($lblTit)

    $txtTitle = New-Object System.Windows.Forms.TextBox
    $txtTitle.Location = New-Object System.Drawing.Point(20, 85)
    $txtTitle.Size = New-Object System.Drawing.Size(536, 24)
    $txtTitle.Font = $fontBody
    $txtTitle.BackColor = $colInputBg
    $txtTitle.ForeColor = $colText
    $txtTitle.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtTitle.MaxLength = 180
    $txtTitle.Text = $initTitle
    $cdlg.Controls.Add($txtTitle)

    $lblNotes = New-Object System.Windows.Forms.Label
    $lblNotes.UseMnemonic = $false
    $lblNotes.Text = if ($hasCrashCode) {
        "WHAT HAPPENED / WHAT DID YOU SEE? (OPTIONAL)"
    } else {
        "WHAT HAPPENED / WHAT DID YOU SEE? (NO CRASH CODE - PLEASE BE DESCRIPTIVE)"
    }
    $lblNotes.Font = $fontCardTag
    $lblNotes.ForeColor = if ($hasCrashCode) { $colAccent } else { $colWarnFg }
    $lblNotes.Location = New-Object System.Drawing.Point(20, 119)
    $lblNotes.Size = New-Object System.Drawing.Size(536, 16)
    $cdlg.Controls.Add($lblNotes)

    $lblNotesHint = New-Object System.Windows.Forms.Label
    $lblNotesHint.UseMnemonic = $false
    $lblNotesHint.Text = if ($hasCrashCode) {
        "e.g., where you were, what triggered it, any stutters or visual glitches, and how long you played."
    } else {
        "No hard crash or exit code was recorded, so detailed steps & what you saw help us diagnose it."
    }
    $lblNotesHint.Font = $fontSmall
    $lblNotesHint.ForeColor = $colMuted
    $lblNotesHint.Location = New-Object System.Drawing.Point(20, 136)
    $lblNotesHint.Size = New-Object System.Drawing.Size(536, 16)
    $cdlg.Controls.Add($lblNotesHint)

    $txtNotes = New-Object System.Windows.Forms.TextBox
    $txtNotes.Location = New-Object System.Drawing.Point(20, 156)
    $txtNotes.Size = New-Object System.Drawing.Size(536, 122)
    $txtNotes.Multiline = $true
    $txtNotes.AcceptsReturn = $true
    $txtNotes.WordWrap = $true
    $txtNotes.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtNotes.Font = $fontBody
    $txtNotes.BackColor = $colInputBg
    $txtNotes.ForeColor = $colText
    $txtNotes.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cdlg.Controls.Add($txtNotes)

    $defaultFitText = "System specs, build info & crash summary are included automatically. (Ctrl+Enter to submit)"
    $lblFitHint = New-Object System.Windows.Forms.Label
    $lblFitHint.UseMnemonic = $false
    $lblFitHint.AutoEllipsis = $true
    $lblFitHint.Text = $defaultFitText
    $lblFitHint.Font = $fontSmall
    $lblFitHint.ForeColor = $colMuted
    $lblFitHint.Location = New-Object System.Drawing.Point(20, 283)
    $lblFitHint.Size = New-Object System.Drawing.Size(536, 18)
    $cdlg.Controls.Add($lblFitHint)

    $lblPackStep = New-Object System.Windows.Forms.Label
    $lblPackStep.UseMnemonic = $false
    $lblPackStep.AutoEllipsis = $true
    $lblPackStep.Text = "Scanning recent logs..."
    $lblPackStep.Font = $fontSmall
    $lblPackStep.ForeColor = $colText
    $lblPackStep.Location = New-Object System.Drawing.Point(20, 310)
    $lblPackStep.Size = New-Object System.Drawing.Size(468, 16)
    $cdlg.Controls.Add($lblPackStep)

    $lblPackPct = New-Object System.Windows.Forms.Label
    $lblPackPct.UseMnemonic = $false
    $lblPackPct.Text = "..."
    $lblPackPct.Font = $fontCardTag
    $lblPackPct.ForeColor = $colAccent
    $lblPackPct.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $lblPackPct.Location = New-Object System.Drawing.Point(492, 309)
    $lblPackPct.Size = New-Object System.Drawing.Size(64, 16)
    $cdlg.Controls.Add($lblPackPct)

    $script:brCompState = @{
        Frac            = 0.0
        Indeterminate   = $true
        Ready           = $false
        Failed          = $false
        Shimmer         = 0.0
        Packer          = $null
        Inputs          = $null
        FallbackMode    = $false
        SubmitRequested = $false
        CancelRequested = $false
        PendingUserDoc  = ""
        UserNotes       = ""
        UserTitle       = ""
        InitTitle       = $initTitle
        Result          = $null
    }

    $bar = New-Object System.Windows.Forms.Panel
    $bar.Location = New-Object System.Drawing.Point(20, 329)
    $bar.Size = New-Object System.Drawing.Size(536, 12)
    $bar.BackColor = $colBtnSec
    Set-DoubleBuffered $bar
    $bar.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $w = $s.ClientSize.Width; $h = $s.ClientSize.Height
        $innerH = [Math]::Max(2, ($h - 2))
        $st = $script:brCompState
        $bBg = New-Object System.Drawing.SolidBrush($colBtnSec)
        $pBd = New-Object System.Drawing.Pen($colBorder, 1)
        try {
            $g.FillRectangle($bBg, 0, 0, $w, $h)
            if ($st.Failed) {
                $bErr = New-Object System.Drawing.SolidBrush($colErrFg)
                try { $g.FillRectangle($bErr, 1, 1, [Math]::Max(2, ($w - 2)), $innerH) } finally { $bErr.Dispose() }
            } elseif ($st.Indeterminate) {
                $seg = [Math]::Max(64, [int]($w * 0.28))
                $pos = [int](($st.Shimmer * ($w + $seg)) - $seg)
                $x0 = [Math]::Max(1, $pos); $x1 = [Math]::Min(($w - 1), ($pos + $seg))
                if (($x1 - $x0) -gt 2) {
                    $gRect = New-Object System.Drawing.Rectangle($pos, 1, $seg, $innerH)
                    $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($gRect, $colAccent, $colAccent2, 0.0)
                    try { $g.FillRectangle($gb, $x0, 1, ($x1 - $x0), $innerH) } finally { $gb.Dispose() }
                }
            } else {
                $fw = [int](($w - 2) * [Math]::Max(0.0, [Math]::Min(1.0, [double]$st.Frac)))
                if ($fw -gt 2) {
                    $fRect = New-Object System.Drawing.Rectangle(1, 1, $fw, $innerH)
                    $endCol = if ($st.Ready) { $colOkFg } else { $colAccent2 }
                    $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($fRect, $colAccent, $endCol, 0.0)
                    try { $g.FillRectangle($gb, 1, 1, $fw, $innerH) } finally { $gb.Dispose() }
                }
            }
            $g.DrawRectangle($pBd, 0, 0, ($w - 1), ($h - 1))
        } finally {
            $pBd.Dispose(); $bBg.Dispose()
        }
    })
    $cdlg.Controls.Add($bar)

    $btnCreate = New-Object System.Windows.Forms.Button
    $btnCreate.UseMnemonic = $false
    $btnCreate.Text = "Create GitHub Issue"
    $btnCreate.Font = $fontBtn
    $btnCreate.Location = New-Object System.Drawing.Point(20, 354)
    $btnCreate.Size = New-Object System.Drawing.Size(216, 34)
    $btnCreate.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCreate.FlatAppearance.BorderSize = 0
    $btnCreate.BackColor = $colLaunch
    $btnCreate.ForeColor = $colAccentFg
    $btnCreate.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnCreate)

    $lblSavedNote = New-Object System.Windows.Forms.Label
    $lblSavedNote.UseMnemonic = $false
    $lblSavedNote.Text = "Saved in .zip & copied to clipboard."
    $lblSavedNote.Font = $fontSmall
    $lblSavedNote.ForeColor = $colMuted
    $lblSavedNote.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $lblSavedNote.Location = New-Object System.Drawing.Point(246, 354)
    $lblSavedNote.Size = New-Object System.Drawing.Size(206, 34)
    $cdlg.Controls.Add($lblSavedNote)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = "Cancel"
    $btnCancel.Font = $fontBtn
    $btnCancel.Location = New-Object System.Drawing.Point(460, 354)
    $btnCancel.Size = New-Object System.Drawing.Size(96, 34)
    $btnCancel.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCancel.FlatAppearance.BorderColor = $colBorder
    $btnCancel.BackColor = $colBtnSec
    $btnCancel.ForeColor = $colText
    $btnCancel.Cursor = [System.Windows.Forms.Cursors]::Hand
    $cdlg.Controls.Add($btnCancel)

    $cdlg.AcceptButton = $btnCreate
    $cdlg.CancelButton = $btnCancel
    $cdlg.ActiveControl = $txtNotes

    $updateFitHint = {
        try {
            $st = $script:brCompState
            $sumMd = if ($st.Inputs) { $st.Inputs.SummaryText.Trim() } else { "" }
            $ramV = if ($st.Inputs) { [double]$st.Inputs.RamGb } else { 0.0 }
            $chk = Build-GitHubIssueUrl -CrashReport $CrashReport -GpuInfo $script:gpuInfo -RamGb $ramV -MaxCrashBytes 1200 -SummaryMarkdown $sumMd -UserNotes $txtNotes.Text -TitleOverride $txtTitle.Text -PassThruInfo
            if ($chk.NotesTrimmed -or $chk.HeaderTrimmed) {
                $lblFitHint.Text = "Very long note - full text will be saved in the .zip & clipboard (press Ctrl+A, Ctrl+V on GitHub)."
                $lblFitHint.ForeColor = $colWarnFg
            } elseif ($chk.ExcerptTrimmed) {
                $lblFitHint.Text = "Long note - inline crash excerpt will be shortened in the link (full logs stay in the .zip & clipboard)."
                $lblFitHint.ForeColor = $colWarnFg
            } else {
                $lblFitHint.Text = $defaultFitText
                $lblFitHint.ForeColor = $colMuted
            }
        } catch {}
    }
    $txtNotes.Add_TextChanged($updateFitHint)
    $txtTitle.Add_TextChanged($updateFitHint)
    $txtNotes.Add_KeyDown({
        param($s, $e)
        if ($e.Control -and $e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $e.SuppressKeyPress = $true
            if ($btnCreate.Enabled) { $btnCreate.PerformClick() }
        }
    })

    $buildFinalResult = {
        $st = $script:brCompState
        $pk = $st.Packer
        $inp = $st.Inputs
        $zp = if ($pk -and $pk.Ok) { [string[]]@($pk.GetZipPaths()) } else { [string[]]@() }
        $zs = if ($pk -and $pk.Ok) { [long[]]@($pk.GetZipSizes()) } else { [long[]]@() }
        $firstZ = if ($zp.Count -gt 0) { $zp[0] } elseif ($pk -and $pk.Ok -and $inp) { $inp.ZipPath } else { "" }
        return [PSCustomObject]@{
            Ok        = [bool]($pk -and $pk.Ok)
            Cancelled = [bool]($st.CancelRequested -or ($pk -and $pk.Cancelled))
            ZipPath   = $firstZ
            ZipPaths  = $zp
            ZipSizes  = $zs
            ZipBytes  = if ($pk) { [long]$pk.ZipBytes } else { [long]0 }
            Files     = if ($pk) { @($pk.GetIncludedFiles()) } else { @() }
            Markdown  = if ($inp) { $inp.SummaryText.Trim() } else { "" }
            RamGb     = if ($inp) { [double]$inp.RamGb } else { 0.0 }
            UserNotes = [string]$st.UserNotes
            UserTitle = [string]$st.UserTitle
            Error     = if ($pk) { [string]$pk.Error } else { "" }
        }
    }

    $tmr = New-Object System.Windows.Forms.Timer
    $tmr.Interval = 50
    $tmr.Add_Tick({
        $st = $script:brCompState
        $pk = $st.Packer
        if (-not $pk) { return }
        if ($pk.Done) {
            $tmr.Stop()
            if ($st.SubmitRequested -or $st.CancelRequested) {
                $st.Result = & $buildFinalResult
                $cdlg.Close()
                return
            }
            if (-not $pk.Ok -and -not $pk.Cancelled) {
                $st.Failed = $true
                $st.Indeterminate = $false
                $lblPackStep.Text = "Could not create zip: $($pk.Error)"
                $lblPackStep.ForeColor = $colErrFg
                $lblPackPct.Text = "Error"
                $lblPackPct.ForeColor = $colErrFg
                $bar.Invalidate()
            }
            return
        }
        if ($pk.LogsPacked -and -not $st.SubmitRequested -and -not $st.CancelRequested) {
            if (-not $st.Ready) {
                $st.Ready = $true
                $st.Indeterminate = $false
                $st.Frac = 1.0
                $szTxt = if ($pk.ZipBytes -gt 0) { Format-CompactBytes $pk.ZipBytes } else { "" }
                if ($pk.PartCount -gt 1) {
                    $szPart = if ($szTxt) { " ($szTxt total, each under 25 MB)" } else { " (each under 25 MB)" }
                    $lblPackStep.Text = "Split into $($pk.PartCount) .zip parts$szPart - username scrubbed"
                    $lblPackStep.ForeColor = $colWarnFg
                    $lblPackPct.Text = "$($pk.PartCount) parts"
                    $lblPackPct.ForeColor = $colWarnFg
                } else {
                    $szPart = if ($szTxt) { " ($szTxt)" } else { "" }
                    $lblPackStep.Text = "Log bundle ready$szPart - username scrubbed"
                    $lblPackStep.ForeColor = $colOkFg
                    $lblPackPct.Text = "Ready"
                    $lblPackPct.ForeColor = $colOkFg
                }
                $bar.Invalidate()
            }
            $tmr.Stop()
            return
        }
        $tot = $pk.BytesTotal
        $done = $pk.BytesDone
        if ($pk.Step -eq "Packing" -and $tot -gt 0) {
            $st.Indeterminate = $false
            $st.Frac = [Math]::Min(0.99, ($done / [double]$tot))
            $lblPackPct.Text = ("{0:0}%" -f ($st.Frac * 100.0))
            $tags = New-Object System.Collections.Generic.List[string]
            $tags.Add("$($pk.FileIndex)/$($pk.FileCount)")
            if ($pk.PartCount -gt 1) { $tags.Add("part $($pk.PartCount)") }
            if ($pk.HighCompression) { $tags.Add("high compression") }
            $lblPackStep.Text = "Packing $($pk.CurrentFile) ($($tags -join ', ')) - $(Format-CompactBytes $done) / $(Format-CompactBytes $tot)"
        } else {
            $st.Indeterminate = $true
            $st.Shimmer = ($st.Shimmer + 0.045)
            if ($st.Shimmer -gt 1.0) { $st.Shimmer -= 1.0 }
            $lblPackPct.Text = "..."
            $lblPackStep.Text = $pk.Step
        }
        $bar.Invalidate()
    })

    $btnCreate.Add_Click({
        $st = $script:brCompState
        if ($st.SubmitRequested -or $st.CancelRequested) { return }
        $notesTrim = ($txtNotes.Text -replace "`r`n", "`n").Trim()
        $titleTrim = $txtTitle.Text.Trim()
        $titleChanged = (-not [string]::IsNullOrWhiteSpace($titleTrim)) -and ($titleTrim -ne $st.InitTitle)
        $uDoc = ""
        if ($notesTrim -or $titleChanged) {
            $docParts = New-Object System.Collections.Generic.List[string]
            if ($titleTrim) { $docParts.Add("Title: $titleTrim") }
            if ($notesTrim) { $docParts.Add("What Happened / What You Saw:`n$notesTrim") }
            $uDoc = ($docParts -join "`n`n")
        }
        $st.UserNotes = $notesTrim
        $st.UserTitle = $titleTrim
        $st.PendingUserDoc = $uDoc
        $st.SubmitRequested = $true
        $btnCreate.Enabled = $false
        $txtTitle.ReadOnly = $true
        $txtNotes.ReadOnly = $true
        $btnCreate.Text = "Finishing zip..."

        if ($st.FallbackMode) {
            $lblPackStep.Text = "Packing sanitized logs..."
            $cdlg.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            $fb = New-SanitizedBugReportZip -CrashReport $CrashReport -UserReportText $uDoc
            $st.Result = [PSCustomObject]@{
                Ok        = [bool]$fb.Ok
                Cancelled = [bool]$fb.Cancelled
                ZipPath   = [string]$fb.ZipPath
                ZipBytes  = [long]$fb.ZipBytes
                Files     = @($fb.Files)
                Markdown  = [string]$fb.Markdown
                RamGb     = [double]$fb.RamGb
                UserNotes = $notesTrim
                UserTitle = $titleTrim
                Error     = [string]$fb.Error
            }
            $cdlg.Close()
            return
        }
        if ($st.Packer) {
            if ($st.Packer.Done) {
                $st.Result = & $buildFinalResult
                $cdlg.Close()
                return
            }
            $st.Packer.Complete($uDoc)
            if (-not $tmr.Enabled) { $tmr.Start() }
        }
    })

    $btnCancel.Add_Click({
        $st = $script:brCompState
        $st.CancelRequested = $true
        $btnCreate.Enabled = $false
        $btnCancel.Enabled = $false
        $btnCancel.Text = "Cancelling..."
        $lblPackStep.Text = "Cancelling and cleaning up..."
        if ($st.Packer -and -not $st.Packer.Done) {
            $st.Packer.Cancel()
            if (-not $tmr.Enabled) { $tmr.Start() }
        } else {
            $cdlg.Close()
        }
    })

    $cdlg.Add_FormClosing({
        param($s, $e)
        $st = $script:brCompState
        $pk = $st.Packer
        if ($pk -and -not $pk.Done) {
            $st.CancelRequested = $true
            $btnCreate.Enabled = $false
            $btnCancel.Enabled = $false
            $btnCancel.Text = "Cancelling..."
            $pk.Cancel()
            if (-not $tmr.Enabled) { $tmr.Start() }
            $e.Cancel = $true
        }
    })

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $cdlg.Add_Shown({
            $st = $script:brCompState
            $st.Indeterminate = $false
            $st.Ready = [bool]($CaptureMock -and $CaptureMock.Ready)
            $st.Frac = if ($CaptureMock -and $null -ne $CaptureMock.Frac) { [double]$CaptureMock.Frac } else { 1.0 }
            $lblPackStep.Text = if ($CaptureMock -and $CaptureMock.Step) { [string]$CaptureMock.Step } else { "Log bundle ready (4.2 MB) - username scrubbed" }
            $lblPackPct.Text = if ($CaptureMock -and $CaptureMock.Pct) { [string]$CaptureMock.Pct } else { "Ready" }
            if ($st.Ready) {
                $lblPackStep.ForeColor = $colOkFg
                $lblPackPct.ForeColor = $colOkFg
            }
            if ($CaptureMock -and $CaptureMock.Notes) {
                $txtNotes.Text = [string]$CaptureMock.Notes
                $txtNotes.SelectionStart = $txtNotes.Text.Length
                $txtNotes.SelectionLength = 0
            }
            $txtTitle.SelectionLength = 0
            [void]$txtNotes.Focus()
            $bar.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($cdlg.Width, $cdlg.Height)
            $cdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $cdlg.Width, $cdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $cdlg.Close()
        })
    } else {
        $cdlg.Add_Shown({
            [void]$txtNotes.Focus()
            $cdlg.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            $st = $script:brCompState
            if ($st.CancelRequested) { $cdlg.Close(); return }
            if (Initialize-BugReportPacker) {
                $lblPackStep.Text = "Gathering system info & recent logs..."
                $cdlg.Refresh()
                [System.Windows.Forms.Application]::DoEvents()
                if ($st.CancelRequested) { $cdlg.Close(); return }
                $inp = Get-BugReportInputs -CrashReport $CrashReport
                $pk = New-Object BcBugReportPacker
                $st.Inputs = $inp
                $st.Packer = $pk
                & $updateFitHint
                [void]$pk.StartAsync($inp.ZipPath, $inp.SummaryText, $inp.SrcPaths, $inp.EntryNames, [string]$env:USERNAME, [string]$env:USERPROFILE, $true)
                if ($st.CancelRequested) {
                    $pk.Cancel()
                } elseif ($st.SubmitRequested) {
                    $pk.Complete($st.PendingUserDoc)
                }
                $tmr.Start()
            } else {
                $st.FallbackMode = $true
                $st.Indeterminate = $false
                $st.Frac = 0.0
                $lblPackStep.Text = "Logs will be packed when you click Create GitHub Issue."
                $lblPackStep.ForeColor = $colMuted
                $lblPackPct.Text = ""
                $bar.Invalidate()
                if ($st.SubmitRequested) {
                    $fb = New-SanitizedBugReportZip -CrashReport $CrashReport -UserReportText $st.PendingUserDoc
                    $st.Result = [PSCustomObject]@{
                        Ok = [bool]$fb.Ok; Cancelled = [bool]$fb.Cancelled; ZipPath = [string]$fb.ZipPath
                        ZipBytes = [long]$fb.ZipBytes; Files = @($fb.Files); Markdown = [string]$fb.Markdown
                        RamGb = [double]$fb.RamGb; UserNotes = [string]$st.UserNotes; UserTitle = [string]$st.UserTitle
                        Error = [string]$fb.Error
                    }
                    $cdlg.Close()
                }
            }
        })
    }

    $parentWin = if ($OwnerForm) { $OwnerForm } else { $form }
    [void]$cdlg.ShowDialog($parentWin)
    try { $tmr.Stop(); $tmr.Dispose() } catch {}
    $outRes = $script:brCompState.Result
    $cdlg.Dispose()
    if (-not $outRes) {
        return [PSCustomObject]@{ Ok = $false; Cancelled = $true; ZipPath = ""; ZipBytes = [long]0; Files = @(); Markdown = ""; RamGb = 0.0; UserNotes = ""; UserTitle = ""; Error = "" }
    }
    return $outRes
}

function Limit-Utf8Bytes([string]$Text, [int]$MaxBytes) {
    if ([string]::IsNullOrEmpty($Text) -or $MaxBytes -le 0) { return "" }
    $utf8 = [System.Text.Encoding]::UTF8
    $bytes = $utf8.GetBytes($Text)
    if ($bytes.Length -le $MaxBytes) { return $Text }
    $ellipsis = "..."
    $ellBytes = $utf8.GetByteCount($ellipsis)
    $budget = [Math]::Max(0, $MaxBytes - $ellBytes)
    $sb = New-Object System.Text.StringBuilder
    $used = 0
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text.Substring($i, 1)
        $cb = $utf8.GetByteCount($ch)
        if (($used + $cb) -gt $budget) { break }
        [void]$sb.Append($ch)
        $used += $cb
    }
    return ($sb.ToString() + $ellipsis)
}

function Build-GitHubIssueUrl {
    param(
        [string]$RepoSlug = "edwardteach247/ButterCream",
        $CrashReport = $null,
        [object]$GpuInfo = $null,
        [double]$RamGb = 0.0,
        [int]$MaxCrashBytes = 1200,
        [string]$SummaryMarkdown = "",
        [string]$UserNotes = "",
        [string]$TitleOverride = "",
        [int]$MaxEncodedUrlLen = 6000,
        [switch]$PassThruInfo
    )
    if ([string]::IsNullOrWhiteSpace($RepoSlug)) { $RepoSlug = "edwardteach247/ButterCream" }
    $baseUrl = "https://github.com/$RepoSlug/issues/new"
    $canScrub = [bool](Get-Command Scrub-LogTextForPrivacy -ErrorAction SilentlyContinue)

    $hasCrashCode = $false
    $codePart = ""
    if ($CrashReport) {
        $excHex = if ($CrashReport.PSObject.Properties['exceptionHex'] -and $CrashReport.exceptionHex) { ([string]$CrashReport.exceptionHex).Trim() } else { "" }
        $exHex = if ($CrashReport.PSObject.Properties['exitHex'] -and $CrashReport.exitHex) { ([string]$CrashReport.exitHex).Trim() } else { "" }
        if ($excHex -and $excHex -notmatch '^0x0+$') { $codePart = $excHex }
        elseif ($exHex -and $exHex -notmatch '^0x0+$') { $codePart = $exHex }
        $exNonZero = ($CrashReport.PSObject.Properties['exitCode'] -and $null -ne $CrashReport.exitCode -and ([string]$CrashReport.exitCode) -ne "" -and ([string]$CrashReport.exitCode) -ne "0")
        $hasCrashCode = ([bool]$codePart -or $exNonZero)
    }

    $rawTitle = ""
    if (-not [string]::IsNullOrWhiteSpace($TitleOverride)) {
        $rawTitle = $TitleOverride.Trim()
        if ($canScrub) { $rawTitle = Scrub-LogTextForPrivacy $rawTitle }
    } elseif ($CrashReport -and $CrashReport.title -and -not [string]::IsNullOrWhiteSpace([string]$CrashReport.title)) {
        $tClean = ([string]$CrashReport.title).Trim()
        if ($canScrub) { $tClean = Scrub-LogTextForPrivacy $tClean }
        if ($hasCrashCode) {
            $suffix = if ($codePart) { $codePart } else { "exit $($CrashReport.exitCode)" }
            $rawTitle = if ($tClean -notlike "*$suffix*") { "Crash: $tClean ($suffix)" } else { "Crash: $tClean" }
        } else {
            $rawTitle = "Bug Report: $tClean (No Crash Code)"
        }
    } elseif ($hasCrashCode) {
        $suffix = if ($codePart) { $codePart } else { "exit $($CrashReport.exitCode)" }
        $rawTitle = "Crash: Unexpected Exit ($suffix)"
    } else {
        $bTagFallback = ""
        if (-not [string]::IsNullOrWhiteSpace($SummaryMarkdown) -and $SummaryMarkdown -match '(?m)^-\s*\*\*ButterCreme Build:\*\*\s*([^\s(]+)') {
            $candTag = $Matches[1].Trim()
            if ($candTag -and $candTag -notmatch '^(?i)(not|installed|local)$') { $bTagFallback = $candTag }
        }
        $rawTitle = if ($bTagFallback) { "Bug Report ($bTagFallback - No Crash / Exit Code)" } else { "Bug Report (No Crash / Exit Code)" }
    }
    $escTitle = if ($rawTitle) { [Uri]::EscapeDataString((Limit-Utf8Bytes $rawTitle 180)) } else { "" }

    $cleanNotes = ""
    if (-not [string]::IsNullOrWhiteSpace($UserNotes)) {
        $cleanNotes = ($UserNotes.Replace("`r`n", "`n")).Trim()
        if ($canScrub) { $cleanNotes = Scrub-LogTextForPrivacy $cleanNotes }
    }

    $headerBlock = ""
    if (-not [string]::IsNullOrWhiteSpace($SummaryMarkdown)) {
        $headerBlock = ($SummaryMarkdown.Replace("`r`n", "`n")).Trim()
        if ($canScrub) { $headerBlock = Scrub-LogTextForPrivacy $headerBlock }
    } else {
        $hwLines = New-Object System.Collections.Generic.List[string]
        if ($GpuInfo -and $GpuInfo.PSObject.Properties['Name'] -and $GpuInfo.Name) {
            $vramPart = if ($GpuInfo.PSObject.Properties['VramGb'] -and [double]$GpuInfo.VramGb -gt 0) { " ($($GpuInfo.VramGb) GB VRAM)" } else { "" }
            $ramPart = if ($RamGb -gt 0) { " | System RAM: $([math]::Round($RamGb, 1)) GB" } else { "" }
            $hwLines.Add("Hardware: GPU: $($GpuInfo.Name)$vramPart$ramPart")
        } elseif ($RamGb -gt 0) {
            $hwLines.Add("Hardware: System RAM: $([math]::Round($RamGb, 1)) GB")
        }
        $headerBlock = ($hwLines -join "`n").Trim()
    }
    if (-not $hasCrashCode -and $headerBlock -notmatch 'No hard crash or exit code') {
        $noCrashNote = "### Crash Summary`n- **Status:** No hard crash or exit code was recorded for this session. The attached logs and user report will need to be descriptive to diagnose this issue."
        $headerBlock = if ([string]::IsNullOrWhiteSpace($headerBlock)) { $noCrashNote } else { "$headerBlock`n`n$noCrashNote" }
    }

    $rawCrashLine = ""
    if ($CrashReport) {
        if ($CrashReport.PSObject.Properties['primaryLine'] -and -not [string]::IsNullOrWhiteSpace([string]$CrashReport.primaryLine)) {
            $rawCrashLine = [string]$CrashReport.primaryLine
        } elseif ($CrashReport.PSObject.Properties['excerpt'] -and -not [string]::IsNullOrWhiteSpace([string]$CrashReport.excerpt)) {
            $rawCrashLine = [string]$CrashReport.excerpt
        }
        if ($rawCrashLine) {
            $rawCrashLine = ($rawCrashLine.Replace("`r`n", "`n")).Trim()
            if ($canScrub) { $rawCrashLine = Scrub-LogTextForPrivacy $rawCrashLine }
        }
    }

    $emptyPromptBlock = @(
        "## What Happened / What You Saw",
        "*(Tell us what you were doing right before it happened, and what you saw or experienced during play and during the crash. Drag & drop the highlighted .zip file here too.)*",
        "",
        ""
    ) -join "`n"

    $composeBody = {
        param([string]$NotesText, [string]$Hdr, [string]$CrashText, [int]$CrashCap, [bool]$IncludeEmptyPrompt)
        $segs = New-Object System.Collections.Generic.List[string]
        if (-not [string]::IsNullOrWhiteSpace($NotesText)) {
            $segs.Add("## What Happened / What You Saw`n$NotesText")
        }
        if (-not [string]::IsNullOrWhiteSpace($Hdr)) { $segs.Add($Hdr) }
        if (-not [string]::IsNullOrWhiteSpace($CrashText) -and $CrashCap -gt 0) {
            $capped = Limit-Utf8Bytes $CrashText $CrashCap
            $segs.Add("### Crash Excerpt`n" + '```' + "`n$capped`n" + '```')
        }
        if ([string]::IsNullOrWhiteSpace($NotesText) -and $IncludeEmptyPrompt) {
            $segs.Add($emptyPromptBlock)
        }
        return ($segs -join "`n`n")
    }

    $hasUserNotes = (-not [string]::IsNullOrWhiteSpace($cleanNotes))
    $fullBody = & $composeBody $cleanNotes $headerBlock $rawCrashLine $MaxCrashBytes (-not $hasUserNotes)
    $prefix = if ($escTitle) { "$baseUrl`?title=$escTitle&body=" } else { "$baseUrl`?body=" }
    $bodyUrlBudget = [Math]::Max(512, ($MaxEncodedUrlLen - $prefix.Length))

    $urlBody = $fullBody
    $excerptTrimmed = $false
    $headerTrimmed = $false
    $notesTrimmed = $false

    if ([Uri]::EscapeDataString($urlBody).Length -gt $bodyUrlBudget) {
        # Priority 1: shrink/drop inline Crash Excerpt first (full logs are already in the .zip)
        if (-not [string]::IsNullOrWhiteSpace($rawCrashLine) -and $MaxCrashBytes -gt 0) {
            $excerptTrimmed = $true
            $lo = 0
            $hi = [Math]::Min($MaxCrashBytes, [System.Text.Encoding]::UTF8.GetByteCount($rawCrashLine))
            $bestCap = 0
            while ($lo -le $hi) {
                $mid = [int][Math]::Floor(($lo + $hi) / 2)
                $cand = & $composeBody $cleanNotes $headerBlock $rawCrashLine $mid (-not $hasUserNotes)
                if ([Uri]::EscapeDataString($cand).Length -le $bodyUrlBudget) {
                    $bestCap = $mid
                    $lo = $mid + 1
                } else {
                    $hi = $mid - 1
                }
            }
            $urlBody = & $composeBody $cleanNotes $headerBlock $rawCrashLine $bestCap (-not $hasUserNotes)
        }
        # Priority 2: shrink header/specs while keeping the user's written explanation intact
        if ([Uri]::EscapeDataString($urlBody).Length -gt $bodyUrlBudget) {
            $headerTrimmed = $true
            $lo = 0
            $hi = [System.Text.Encoding]::UTF8.GetByteCount($headerBlock)
            $bestHdr = ""
            while ($lo -le $hi) {
                $mid = [int][Math]::Floor(($lo + $hi) / 2)
                $hCand = Limit-Utf8Bytes $headerBlock $mid
                $cand = & $composeBody $cleanNotes $hCand "" 0 (-not $hasUserNotes)
                if ([Uri]::EscapeDataString($cand).Length -le $bodyUrlBudget) {
                    $bestHdr = $hCand
                    $lo = $mid + 1
                } else {
                    $hi = $mid - 1
                }
            }
            $urlBody = & $composeBody $cleanNotes $bestHdr "" 0 (-not $hasUserNotes)
        }
        # Priority 3 (last resort): shrink user notes in the URL (full copy stays in clipboard & user-report.txt)
        if ($hasUserNotes -and [Uri]::EscapeDataString($urlBody).Length -gt $bodyUrlBudget) {
            $notesTrimmed = $true
            $lo = 0
            $hi = [System.Text.Encoding]::UTF8.GetByteCount($cleanNotes)
            $bestNotes = ""
            while ($lo -le $hi) {
                $mid = [int][Math]::Floor(($lo + $hi) / 2)
                $nCand = Limit-Utf8Bytes $cleanNotes $mid
                $cand = & $composeBody $nCand "" "" 0 $false
                if ([Uri]::EscapeDataString($cand).Length -le $bodyUrlBudget) {
                    $bestNotes = $nCand
                    $lo = $mid + 1
                } else {
                    $hi = $mid - 1
                }
            }
            $urlBody = & $composeBody $bestNotes "" "" 0 $false
        }
    }

    $urlTruncated = ($excerptTrimmed -or $headerTrimmed -or $notesTrimmed)
    $finalUrl = $prefix + [Uri]::EscapeDataString($urlBody)
    if ($PassThruInfo) {
        return [PSCustomObject]@{
            Url            = $finalUrl
            FullBody       = $fullBody
            UrlBody        = $urlBody
            UrlTruncated   = $urlTruncated
            ExcerptTrimmed = $excerptTrimmed
            HeaderTrimmed  = $headerTrimmed
            NotesTrimmed   = $notesTrimmed
        }
    }
    return $finalUrl
}

function Show-BugReportReadyDialog($OwnerForm = $form, [string]$ZipPath = "", [long]$ZipBytes = 0, [string[]]$ZipPaths = @(), [long[]]$ZipSizes = @(), [bool]$UrlTruncated = $false, [bool]$ExcerptOnlyTrimmed = $false, [bool]$HasUserNotes = $true, [string]$CaptureTo = "") {
    $allPaths = @($ZipPaths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($allPaths.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($ZipPath)) { $allPaths = @($ZipPath) }
    $allSizes = @($ZipSizes)
    if ($allSizes.Count -lt $allPaths.Count) {
        $padded = New-Object System.Collections.Generic.List[long]
        for ($i = 0; $i -lt $allPaths.Count; $i++) {
            if ($i -lt $allSizes.Count) { $padded.Add([long]$allSizes[$i]) }
            elseif ($allPaths.Count -eq 1 -and $ZipBytes -gt 0) { $padded.Add([long]$ZipBytes) }
            else {
                $szF = try { (Get-Item -LiteralPath $allPaths[$i] -ErrorAction Stop).Length } catch { 0 }
                $padded.Add([long]$szF)
            }
        }
        $allSizes = @($padded)
    }
    $partCount = [Math]::Max(1, $allPaths.Count)
    $isSplit = ($allPaths.Count -gt 1)
    [long]$maxPartSz = if ($allSizes.Count -gt 0) { [long](($allSizes | Measure-Object -Maximum).Maximum) } else { [long]$ZipBytes }
    $tooBig = ($maxPartSz -gt 24MB)

    $boxH = if ($isSplit) {
        $visRows = [Math]::Min(5, $partCount)
        (14 + ($visRows * 16) + 26)
    } else { 46 }
    $extraH = 0
    if ($UrlTruncated) { $extraH += 18 }
    if ($tooBig) { $extraH += 18 }
    $dlgH = 44 + $boxH + 12 + 16 + 4 + 38 + 4 + (36 + $extraH) + 8 + 32 + 16

    $rdlg = New-Object System.Windows.Forms.Form
    $rdlg.Text = "Bug Report Ready"
    $rdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $rdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $rdlg.ClientSize = New-Object System.Drawing.Size(520, $dlgH)
    $rdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $rdlg.MaximizeBox = $false
    $rdlg.MinimizeBox = $false
    $rdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $rdlg.BackColor = $colBg
    $rdlg.ForeColor = $colText
    Enable-DarkTitleBar $rdlg
    Set-DoubleBuffered $rdlg

    $contentW = 480
    $lblHdr = New-Object System.Windows.Forms.Label
    $lblHdr.UseMnemonic = $false
    $lblHdr.Text = if ($isSplit) { "Bug Report Ready ($partCount Split .zip Files)" } else { "Bug Report Ready" }
    $lblHdr.Font = $fontCardTit
    $lblHdr.ForeColor = $colOkFg
    $lblHdr.Location = New-Object System.Drawing.Point(20, 16)
    $lblHdr.Size = New-Object System.Drawing.Size($contentW, 22)
    $rdlg.Controls.Add($lblHdr)

    $box = New-Object System.Windows.Forms.Panel
    $box.Location = New-Object System.Drawing.Point(20, 44)
    $box.Size = New-Object System.Drawing.Size($contentW, $boxH)
    $box.BackColor = if ($isSplit) { $colWarnCard } else { $colCard }
    $box.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $rdlg.Controls.Add($box)

    if ($isSplit) {
        $visRows = [Math]::Min(5, $partCount)
        $listLines = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $allPaths.Count; $i++) {
            $nm = [System.IO.Path]::GetFileName($allPaths[$i])
            $szS = if ($allSizes[$i] -gt 0) { "  (" + (Format-CompactBytes $allSizes[$i]) + ")" } else { "" }
            $listLines.Add("$nm$szS")
        }
        $txtParts = New-Object System.Windows.Forms.TextBox
        $txtParts.Location = New-Object System.Drawing.Point(10, 7)
        $txtParts.Size = New-Object System.Drawing.Size(($contentW - 22), ($visRows * 16 + 2))
        $txtParts.Multiline = $true
        $txtParts.ReadOnly = $true
        $txtParts.TabStop = $false
        $txtParts.WordWrap = $false
        $txtParts.BorderStyle = [System.Windows.Forms.BorderStyle]::None
        $txtParts.ScrollBars = if ($partCount -gt 5) { [System.Windows.Forms.ScrollBars]::Vertical } else { [System.Windows.Forms.ScrollBars]::None }
        $txtParts.BackColor = $colWarnCard
        $txtParts.ForeColor = $colText
        $txtParts.Font = New-Object System.Drawing.Font("Consolas", 8.5, [System.Drawing.FontStyle]::Bold)
        $txtParts.Text = ($listLines -join "`r`n")
        $box.Controls.Add($txtParts)

        $lblPriv = New-Object System.Windows.Forms.Label
        $lblPriv.UseMnemonic = $false
        $lblPriv.Text = "Split for GitHub's 25 MB upload limit (each file is under 25 MB). Username scrubbed."
        $lblPriv.Font = $fontSmall
        $lblPriv.ForeColor = $colWarnFg
        $lblPriv.Location = New-Object System.Drawing.Point(10, ($boxH - 22))
        $lblPriv.Size = New-Object System.Drawing.Size(($contentW - 22), 16)
        $box.Controls.Add($lblPriv)
    } else {
        $zipName = if ($allPaths.Count -gt 0) { [System.IO.Path]::GetFileName($allPaths[0]) } else { "buttercreme-bugreport.zip" }
        $sizeStr = if ($maxPartSz -gt 0) { "  (" + (Format-CompactBytes $maxPartSz) + ")" } else { "" }
        $lblZip = New-Object System.Windows.Forms.Label
        $lblZip.UseMnemonic = $false
        $lblZip.AutoEllipsis = $true
        $lblZip.Text = "$zipName$sizeStr"
        $lblZip.Font = New-Object System.Drawing.Font("Consolas", 9.0, [System.Drawing.FontStyle]::Bold)
        $lblZip.ForeColor = $colText
        $lblZip.Location = New-Object System.Drawing.Point(12, 7)
        $lblZip.Size = New-Object System.Drawing.Size(($contentW - 26), 17)
        $box.Controls.Add($lblZip)

        $lblPriv = New-Object System.Windows.Forms.Label
        $lblPriv.UseMnemonic = $false
        $lblPriv.Text = if ($HasUserNotes) {
            "Your notes were saved inside the .zip. Windows username was scrubbed."
        } else {
            "Your Windows username was automatically scrubbed for privacy."
        }
        $lblPriv.Font = $fontSmall
        $lblPriv.ForeColor = $colMuted
        $lblPriv.Location = New-Object System.Drawing.Point(12, 24)
        $lblPriv.Size = New-Object System.Drawing.Size(($contentW - 26), 16)
        $box.Controls.Add($lblPriv)
    }

    $yCur = 44 + $boxH + 12
    $lblNextHdr = New-Object System.Windows.Forms.Label
    $lblNextHdr.UseMnemonic = $false
    $lblNextHdr.Text = "WHAT TO DO NEXT"
    $lblNextHdr.Font = $fontCardTag
    $lblNextHdr.ForeColor = $colAccent
    $lblNextHdr.Location = New-Object System.Drawing.Point(20, $yCur)
    $lblNextHdr.Size = New-Object System.Drawing.Size($contentW, 16)
    $rdlg.Controls.Add($lblNextHdr)

    $yCur += 20
    $step1 = if ($isSplit) {
        "1.  Drag & drop ALL $partCount highlighted .zip files into the GitHub issue box."
    } else {
        "1.  Drag & drop the highlighted .zip into the GitHub issue box."
    }
    $step2 = if ($isSplit) {
        if ($HasUserNotes) { "2.  Wait for all $partCount uploads to finish, then click ""Submit new issue""." }
        else { "2.  Add any extra notes, wait for all $partCount uploads, then submit." }
    } elseif ($HasUserNotes) {
        "2.  Review & click ""Submit new issue"" on GitHub."
    } else {
        "2.  Add any extra notes if needed, then click ""Submit new issue""."
    }
    $lblSteps = New-Object System.Windows.Forms.Label
    $lblSteps.UseMnemonic = $false
    $lblSteps.UseCompatibleTextRendering = $false
    $lblSteps.Text = "$step1`r`n$step2"
    $lblSteps.Font = $fontBody
    $lblSteps.ForeColor = $colText
    $lblSteps.Location = New-Object System.Drawing.Point(20, $yCur)
    $lblSteps.Size = New-Object System.Drawing.Size($contentW, 38)
    $rdlg.Controls.Add($lblSteps)

    $yCur += 42
    $tipLines = New-Object System.Collections.Generic.List[string]
    if ($UrlTruncated -and -not $ExcerptOnlyTrimmed) {
        $tipLines.Add("Note: Report was trimmed for the browser link - press Ctrl+A then Ctrl+V on GitHub for the full copy from your clipboard (also inside the .zip).")
    } elseif ($UrlTruncated -and $ExcerptOnlyTrimmed) {
        $tipLines.Add("Note: Inline crash excerpt was shortened to keep your full note in the link. Full logs are in the .zip, and full text is on your clipboard.")
    } else {
        $tipLines.Add("Tip: Already pre-filled (and copied to clipboard if GitHub asks to sign in).")
    }
    if ($tooBig) {
        $tipLines.Add("Note: A zip part still exceeds GitHub's 25 MB limit - upload it to a file host and paste the link if rejected.")
    }
    $lblTip = New-Object System.Windows.Forms.Label
    $lblTip.UseMnemonic = $false
    $lblTip.UseCompatibleTextRendering = $false
    $lblTip.Text = ($tipLines -join "`r`n")
    $lblTip.Font = $fontSmall
    $lblTip.ForeColor = if ($UrlTruncated -or $tooBig) { $colWarnFg } else { $colMuted }
    $lblTip.Location = New-Object System.Drawing.Point(20, $yCur)
    $lblTip.Size = New-Object System.Drawing.Size($contentW, (36 + $extraH))
    $rdlg.Controls.Add($lblTip)

    $btnY = $rdlg.ClientSize.Height - 48
    $btnShow = New-Object System.Windows.Forms.Button
    $btnShow.UseMnemonic = $false
    $btnShow.Text = if ($isSplit) { "Show all $partCount .zips in Explorer" } else { "Show .zip in Explorer" }
    $btnShow.Font = $fontBtn
    $btnShow.Location = New-Object System.Drawing.Point(20, $btnY)
    $btnShow.Size = New-Object System.Drawing.Size(214, 32)
    $btnShow.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnShow.FlatAppearance.BorderColor = $colBorder
    $btnShow.BackColor = $colBtnSec
    $btnShow.ForeColor = $colText
    $btnShow.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnShow.Enabled = ($allPaths.Count -gt 0)
    $btnShow.Tag = [string[]]$allPaths
    $btnShow.Add_Click({ param($s, $e); if ($s.Tag) { Show-InExplorer -SelectFiles ([string[]]$s.Tag) } })
    $rdlg.Controls.Add($btnShow)

    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = "OK"
    $btnOk.Font = $fontBtn
    $btnOk.Location = New-Object System.Drawing.Point(394, $btnY)
    $btnOk.Size = New-Object System.Drawing.Size(106, 32)
    $btnOk.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOk.FlatAppearance.BorderSize = 0
    $btnOk.BackColor = $colLaunch
    $btnOk.ForeColor = $colAccentFg
    $btnOk.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnOk.Add_Click({ $rdlg.Close() })
    $rdlg.Controls.Add($btnOk)
    $rdlg.AcceptButton = $btnOk
    $rdlg.CancelButton = $btnOk
    $rdlg.ActiveControl = $btnOk

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $rdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($rdlg.Width, $rdlg.Height)
            $rdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $rdlg.Width, $rdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $rdlg.Close()
        })
    }
    $parentWin = if ($OwnerForm) { $OwnerForm } else { $form }
    [void]$rdlg.ShowDialog($parentWin)
    $rdlg.Dispose()
}

function Invoke-ReportBugHelper($OwnerForm = $form, $CrashReport = $null, [switch]$QuietZipOnly) {
    $res = if ($QuietZipOnly) {
        New-SanitizedBugReportZip -CrashReport $CrashReport
    } else {
        Show-BugReportComposerDialog -OwnerForm $OwnerForm -CrashReport $CrashReport
    }
    if ($res.Cancelled) { return $res }
    if (-not $res.Ok) {
        if (-not $QuietZipOnly) {
            [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Could not create bug report zip: $($res.Error)", "Bug Report Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
        return $res
    }
    if ($QuietZipOnly) { return $res }

    $repoSlug = if ($script:launcherCfg -and $script:launcherCfg.PSObject.Properties['gameRepo'] -and $script:launcherCfg.gameRepo) {
        [string]$script:launcherCfg.gameRepo
    } elseif ($script:launcherCfg -and $script:launcherCfg.PSObject.Properties['githubRepo'] -and $script:launcherCfg.githubRepo) {
        [string]$script:launcherCfg.githubRepo
    } else {
        "edwardteach247/ButterCream"
    }
    $allZipPaths = if ($res.PSObject.Properties['ZipPaths'] -and @($res.ZipPaths).Count -gt 0) { [string[]]@($res.ZipPaths) } elseif ($res.ZipPath) { [string[]]@([string]$res.ZipPath) } else { [string[]]@() }
    $allZipSizes = if ($res.PSObject.Properties['ZipSizes'] -and @($res.ZipSizes).Count -gt 0) { [long[]]@($res.ZipSizes) } else { [long[]]@([long]$res.ZipBytes) }
    $sumForIssue = [string]$res.Markdown
    if ($allZipPaths.Count -gt 1) {
        $sumForIssue = $sumForIssue.TrimEnd() + "`r`n- **Log Bundle:** Split into $($allZipPaths.Count) standalone .zip parts (GitHub 25 MB limit per file) - please attach all $($allZipPaths.Count) parts."
    }
    $uNotes = if ($res.PSObject.Properties['UserNotes']) { [string]$res.UserNotes } else { "" }
    $uTitle = if ($res.PSObject.Properties['UserTitle']) { [string]$res.UserTitle } else { "" }
    $issueInfo = Build-GitHubIssueUrl -RepoSlug $repoSlug -CrashReport $CrashReport -GpuInfo $script:gpuInfo -RamGb $res.RamGb -MaxCrashBytes 1200 -SummaryMarkdown $sumForIssue -UserNotes $uNotes -TitleOverride $uTitle -PassThruInfo

    # Always copy the full issue description to clipboard as a backup
    try { [System.Windows.Forms.Clipboard]::SetText($issueInfo.FullBody) } catch {}

    # Highlight the generated .zip file(s) in Explorer (reusing an existing Explorer window/tab at logs\ when open)
    if ($allZipPaths.Count -gt 0) { Show-InExplorer -SelectFiles $allZipPaths }

    try { Start-Process $issueInfo.Url } catch {}

    $excerptOnly = ($issueInfo.ExcerptTrimmed -and -not $issueInfo.HeaderTrimmed -and -not $issueInfo.NotesTrimmed)
    Show-BugReportReadyDialog -OwnerForm $OwnerForm -ZipPath $res.ZipPath -ZipBytes $res.ZipBytes -ZipPaths $allZipPaths -ZipSizes $allZipSizes -UrlTruncated $issueInfo.UrlTruncated -ExcerptOnlyTrimmed $excerptOnly -HasUserNotes (-not [string]::IsNullOrWhiteSpace($uNotes))
    return $res
}

function Invoke-LauncherFixAction([string]$ActionId, $OwnerForm = $form) {
    switch ($ActionId) {
        "gpu_heap" {
            if ($script:gpuInfo.IsNvidia) {
                if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf) -and -not (Test-Path -LiteralPath $larpDiagExe -PathType Leaf)) {
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Please download the Normal Game Build in Setup (Step 1) first before running the NVIDIA Shader Heap tool.", "Download Build First", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    return
                }
                $rec = $script:gpuInfo.RecHeapMb
                if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "Apply NVIDIA Shader Heap ($rec MiB) + Isolated DXCache (Admin UAC)?", "Fix GPU Heap", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                    [void](Invoke-NvidiaHeapFix -TargetMb $rec -IsolateDxCache)
                    Update-NvidiaBadge; Update-SystemBar -Reprobe
                }
            } else {
                if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "Raise Windows GPU TDR timeout to 10s+ (Admin UAC + reboot)?", "Raise TDR", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                    if (Invoke-TdrAction -Mode "raise") {
                        Update-SystemBar -Reprobe
                        [System.Windows.Forms.MessageBox]::Show($OwnerForm, "TDR timeout raised to 10s+. Please reboot Windows to apply.", "TDR Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                    }
                }
            }
        }
        "tdr" {
            if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "Raise Windows GPU timeout (TdrDelay & TdrDdiDelay) to at least 10 seconds (Admin UAC + reboot)?", "Raise GPU TDR Timeout", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                if (Invoke-TdrAction -Mode "raise") {
                    Update-SystemBar -Reprobe
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "TDR timeout raised to 10s+. Please reboot Windows to apply.", "TDR Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            }
        }
        "pagefile" {
            if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "Set Windows Pagefile on $($env:SystemDrive) to System Managed (Admin UAC + reboot)?", "Fix Pagefile", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                if (Invoke-SetPagefileSystemManaged) {
                    Update-SystemBar -Reprobe
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Pagefile updated to System Managed. Reboot Windows to apply.", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            }
        }
        "highperf_dev" {
            [void](Set-HighPerfGpuBothExes)
            $dm = Get-WinDevModeStatus
            if ($dm -and -not $dm.Enabled) {
                if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "High-Performance GPU registered for both exes.`r`n`r`nAlso enable Windows Developer Mode (Admin UAC, no reboot)?", "Enable Dev Mode", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                    [void](Invoke-EnableWinDevMode)
                }
            } else {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Both larp.exe and larp-diag.exe registered for High-Performance GPU. Dev Mode is already ON.", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
            Update-SystemBar -Reprobe
        }
        "clean_shaders" {
            $sa = Test-ShaderReplaceAudit
            if (-not $sa.IsClean) {
                if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "Found $($sa.ForeignCount) unrecognized foreign file(s) in bin\shader-replace\. Remove them?", "Foreign Shaders Found", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning) -eq [System.Windows.Forms.DialogResult]::Yes) {
                    foreach ($fp in $sa.ForeignFiles) { try { Remove-Item -LiteralPath $fp -Force -ErrorAction SilentlyContinue } catch {} }
                    Update-SystemBar -Reprobe
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Foreign shaders removed.", "Done", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            } else {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "bin\shader-replace\ is clean (0 foreign files). If you hit visual glitches, try 'Clear Shader Cache' or 'Precompile Shaders...' on the Play tab.", "Shaders Clean", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
        "clear_cache" {
            if (Test-LarpProcessRunning) {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Close the running game first before clearing the shader cache.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
            $cDir = Get-ActiveCacheDir
            $ans = [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Delete the shader & pipeline cache folder ($cDir) so broken/stale shaders rebuild cleanly on next launch?`r`n`r`nRecommended after AMD amdxc64 crashes or major GPU driver updates. Your saves and settings will NOT be touched.", "Clear Shader Cache", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
            if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                try {
                    if (Test-Path -LiteralPath $cDir -PathType Container) {
                        Remove-Item -LiteralPath $cDir -Recurse -Force -ErrorAction Stop
                    }
                    New-Item -ItemType Directory -Path $cDir -Force | Out-Null
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Shader & pipeline cache cleared ($cDir). Shaders will rebuild cleanly on your next launch.", "Cache Cleared", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                } catch {
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Could not fully clear cache: $($_.Exception.Message)", "Cache Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                }
            }
        }
        "retry_no_mods" {
            $gNow = Update-GameFolderStatus
            if (-not $gNow.Valid) {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Select a valid GTA VI game files folder in Tab 1 first.", "Game Folder Missing", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
            if ($OwnerForm -and $OwnerForm -ne $form) {
                try { $OwnerForm.Close() } catch {}
            }
            Invoke-LaunchWithAutoMinimize -SelectedChannel "release" -GamePath $gNow.Path -OverlayFlag $chkOverlay.Checked -DisableMods
        }
        "optimus_fix" {
            if (Set-HighPerfGpuBothExes) {
                Update-SystemBar -Reprobe
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Optimus / Multi-GPU Fix applied (bin\larp.exe, bin\larp-diag.exe, bin\larp-bench.exe pinned to High-Performance GPU).", "High-Perf GPU Pinned", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
        "hugepages" {
            if ([System.Windows.Forms.MessageBox]::Show($OwnerForm, "Grant SeLockMemoryPrivilege (2 MiB Huge Pages) via Admin UAC?", "Enable Huge Pages", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question) -eq [System.Windows.Forms.DialogResult]::Yes) {
                if (Invoke-GrantLargePagesPrivilege) {
                    Update-SystemBar -Reprobe
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "SeLockMemoryPrivilege granted! Sign out and back in once to activate 2 MiB Huge Pages.", "Huge Pages Granted", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                }
            }
        }
        "clean_foreign_ini" {
            $res = Invoke-CleanForeignSettingsIniWithBackup -GpuVramGb $script:gpuInfo.VramGb
            if ($res.Ok) {
                Reload-InGameSettingsControls; Update-VramBudgetUi; Update-SystemBar -Reprobe
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Cleaned $($res.RemovedCount) key(s). Backup saved to: $($res.BackupDir)", "settings.ini Cleaned", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
        "optiscaler_park" {
            $res = Invoke-ToggleOptiScalerPark -Park $true
            Update-SystemBar -Reprobe
            [System.Windows.Forms.MessageBox]::Show($OwnerForm, $res.Message, "OptiScaler", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        }
        "optiscaler_restore" {
            $res = Invoke-ToggleOptiScalerPark -Park $false
            Update-SystemBar -Reprobe
            [System.Windows.Forms.MessageBox]::Show($OwnerForm, $res.Message, "OptiScaler", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        }
        "park_root_d3d12" {
            $res = Invoke-ParkForeignRootD3D12
            Update-SystemBar -Reprobe
            [System.Windows.Forms.MessageBox]::Show($OwnerForm, $res.Message, "Foreign D3D12", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        }
        "lower_preset" {
            $targetP = if ($script:gpuInfo -and $script:gpuInfo.VramGb -gt 0 -and $script:gpuInfo.VramGb -lt 10.0) { "maxfps" } else { "seriess" }
            $targetFriendly = Get-FriendlyPresetName $targetP
            $ans = [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Switch your launcher preset to '$targetFriendly' to reduce VRAM usage and GPU load?", "Switch to Lighter Preset", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                Update-PresetCards $targetP
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Switched preset to '$targetFriendly'. You can also lower Texture Detail or Ray Tracing in Tab 3.", "Preset Updated", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
        "verify_game" {
            $gDir = Normalize-FolderPath $txtGameDir.Text
            if ([string]::IsNullOrWhiteSpace($gDir) -or -not (Test-Path -LiteralPath $gDir -PathType Container)) {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "No valid GTA VI game files folder is selected yet. Open Tab 1 (Setup) and click 'Browse Folder...'.", "Game Folder Missing", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                return
            }
            $exeOk = Test-Path -LiteralPath (Join-Path $gDir "game_scarlett_master.exe") -PathType Leaf
            $ttdbPath = Join-Path $gDir "data\ttdb\graphics\ttdb_graphics.ttpf"
            $ttdbOk = Test-Path -LiteralPath $ttdbPath -PathType Leaf
            $ttdbLen = if ($ttdbOk) { (Get-Item -LiteralPath $ttdbPath).Length } else { 0 }
            $rpfChk = Test-GameRpfPackages $gDir
            $rpfLine = if ($rpfChk.Ok) { "OK (present and readable)" } else { "WARNING ($($rpfChk.Problem)" + $(if ($rpfChk.Detail) { ": $($rpfChk.Detail)" } else { "" }) + ")" }
            $msg = "Game Folder Check:`r`n  Folder: $gDir`r`n`r`n  game_scarlett_master.exe : " + $(if ($exeOk) { "OK" } else { "MISSING!" }) + "`r`n  appdata0.rpf             : $rpfLine`r`n  ttdb_graphics.ttpf       : " + $(if ($ttdbOk) { "OK ($ttdbLen bytes; expected 34,411,776)" } else { "MISSING! (Causes +0x3e42541 crash after title screen)" })
            if (-not $rpfChk.Ok) { $msg += "`r`n`r`n  Note: $($rpfChk.Message)" }
            $icon = if ($exeOk -and $rpfChk.Ok -and $ttdbOk -and $ttdbLen -eq 34411776) { [System.Windows.Forms.MessageBoxIcon]::Information } else { [System.Windows.Forms.MessageBoxIcon]::Warning }
            [System.Windows.Forms.MessageBox]::Show($OwnerForm, $msg, "Game Folder Verification", [System.Windows.Forms.MessageBoxButtons]::OK, $icon) | Out-Null
        }
        "reset_f10" {
            $ans = [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Reset custom output resolution in settings.ini back to 'default' (fixes +0x247af2d startup asserts)?", "Reset Custom Resolution", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                Save-SettingsIniSections -PictureUpdates @{ resolution = "default" } -UntestedUpdates @{}
                $script:prefs.resolution = "default"
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                Reload-InGameSettingsControls
                Sync-AdvOverridesFromPrefs
                Update-VramBudgetUi
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Custom resolution reset to 'default'.", "Resolution Reset", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
        "check_conflicts" {
            $c = Get-ConflictProcesses
            $steamUp = @(Get-Process -Name "steam" -ErrorAction SilentlyContinue).Count -gt 0
            $found = New-Object System.Collections.Generic.List[string]
            foreach ($o in $c.Overlays) { $found.Add("$o (overlay/hook)") }
            foreach ($r in $c.Remappers) { $found.Add("$r (controller remapper)") }
            if ($steamUp) { $found.Add("steam (can hijack DualSense/Xbox controllers)") }
            if ($found.Count -gt 0) {
                $msg = "Detected running app(s) that commonly conflict with DX12 or controllers:`r`n`r`n  - " + ($found -join "`r`n  - ") + "`r`n`r`nClose these apps and wait for the top shader compilation bar to hit 100% before pressing inputs."
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, $msg, "Conflicting Apps Detected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            } else {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "No conflicting overlays (Afterburner/RTSS/OBS), controller remappers (DS4Windows/reWASD), or Steam detected!`r`n`r`nTip: On first launch, always wait for the top shader compilation bar to reach 100% before pressing inputs.", "No Conflicts Detected", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        }
        "rx9000_local_shadows" {
            $ans = [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Set rt_local_shadows = low in data\7952987A\settings.ini ([untested])?`r`n`r`nWorkaround for blocky, staircase-like indoor shadows on AMD RX 9000 / RX 9070 XT GPUs (sun shadows stay clean at high). Takes effect on your next game launch.", "RX 9000 Local Shadows Workaround", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
                try {
                    Save-SettingsIniSections -PictureUpdates @{} -UntestedUpdates @{ rt_local_shadows = "low" }
                    Reload-InGameSettingsControls
                    Update-VramBudgetUi
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Saved rt_local_shadows = low to data\7952987A\settings.ini. Launch (or restart) the game for it to take effect.", "Setting Saved", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
                } catch {
                    [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Could not update settings.ini: $($_.Exception.Message)", "Save Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
                }
            }
        }
        "dlls"         { [void](Show-RuntimeDllsDialog) }
        "update_build" { Show-BuildsDialog }
        "import_saves" { Show-CarryOverDialog }
        "system_check" { Show-SystemCheckDialog -FocusBoosts }
        "open_setup"   { Select-LauncherTab "setup" }
        "report_bug"   { [void](Invoke-ReportBugHelper -OwnerForm $OwnerForm) }
    }
}

function Get-FixActionButtonMeta([string]$ActionId) {
    switch ($ActionId) {
        "gpu_heap"        { return [PSCustomObject]@{ Text = $(if ($script:gpuInfo.IsNvidia) { "Fix NVIDIA Heap" } else { "Raise TDR (10s)" }); Style = "gold" } }
        "tdr"             { return [PSCustomObject]@{ Text = "Raise TDR (10s)"; Style = "gold" } }
        "pagefile"        { return [PSCustomObject]@{ Text = "Fix Pagefile (Admin)"; Style = "gold" } }
        "highperf_dev"    { return [PSCustomObject]@{ Text = "Fix High-Perf GPU"; Style = "gold" } }
        "clean_shaders"   { return [PSCustomObject]@{ Text = "Clean Foreign Shaders"; Style = "gold" } }
        "clear_cache"     { return [PSCustomObject]@{ Text = "Clear Shader Cache"; Style = "berry" } }
        "lower_preset"    { return [PSCustomObject]@{ Text = "Switch Lighter Preset"; Style = "gold" } }
        "verify_game"     { return [PSCustomObject]@{ Text = "Verify Game Folder"; Style = "gold" } }
        "reset_f10"       { return [PSCustomObject]@{ Text = "Reset Resolution"; Style = "gold" } }
        "check_conflicts" { return [PSCustomObject]@{ Text = "Scan Conflicts"; Style = "gold" } }
        "dlls"            { return [PSCustomObject]@{ Text = "Check Runtime DLLs"; Style = "gold" } }
        "update_build"    { return [PSCustomObject]@{ Text = "Update Game Build"; Style = "gold" } }
        "system_check"       { return [PSCustomObject]@{ Text = "Open System Check"; Style = "gold" } }
        "retry_no_mods"      { return [PSCustomObject]@{ Text = "Retry Without Mods"; Style = "berry" } }
        "optimus_fix"        { return [PSCustomObject]@{ Text = "Fix Optimus dGPU"; Style = "gold" } }
        "hugepages"          { return [PSCustomObject]@{ Text = "Enable Huge Pages"; Style = "gold" } }
        "clean_foreign_ini"  { return [PSCustomObject]@{ Text = "Clean Foreign INI"; Style = "berry" } }
        "optiscaler_park"    { return [PSCustomObject]@{ Text = "Park OptiScaler"; Style = "berry" } }
        "optiscaler_restore" { return [PSCustomObject]@{ Text = "Restore OptiScaler"; Style = "gold" } }
        "park_root_d3d12"    { return [PSCustomObject]@{ Text = "Park Root D3D12"; Style = "berry" } }
        default              { return [PSCustomObject]@{ Text = "Open Fix Helper"; Style = "sec" } }
    }
}

function Show-UnsupportedGtxWarningDialog {
    param(
        $OwnerForm = $form,
        $GtxInfo = $null,
        [string]$CaptureTo = ""
    )
    if (-not $GtxInfo) {
        $GtxInfo = Test-UnsupportedNvidiaGtxGpu -Name $(if ($script:gpuInfo) { $script:gpuInfo.Name } else { "NVIDIA GeForce GTX" })
    }
    $gdlg = New-Object System.Windows.Forms.Form
    $gdlg.Text = "ButterCreme - Unsupported NVIDIA GTX GPU Warning"
    $gdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $gdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $gdlg.ClientSize = New-Object System.Drawing.Size(590, 356)
    $gdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $gdlg.MaximizeBox = $false
    $gdlg.MinimizeBox = $false
    $gdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $gdlg.BackColor = $colBg
    $gdlg.ForeColor = $colText
    try { if ($form.Icon) { $gdlg.Icon = $form.Icon } } catch {}
    Enable-DarkTitleBar $gdlg
    Set-DoubleBuffered $gdlg

    $gdlg.Add_Paint({
        param($s, $ev)
        $barRect = New-Object System.Drawing.Rectangle(0, 0, $s.ClientSize.Width, 3)
        $barBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush(
            $barRect, $colAccent, $colAccent2, [System.Drawing.Drawing2D.LinearGradientMode]::Horizontal
        )
        try { $ev.Graphics.FillRectangle($barBrush, $barRect) } finally { $barBrush.Dispose() }
    })

    # Alert Header Card (Dark Cherry + Cherry Glaze)
    $gHdr = New-Object System.Windows.Forms.Panel
    $gHdr.Location = New-Object System.Drawing.Point(20, 16)
    $gHdr.Size = New-Object System.Drawing.Size(550, 62)
    $gHdr.BackColor = $colErrCard
    $gHdr.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $gdlg.Controls.Add($gHdr)

    $gTitle = New-Object System.Windows.Forms.Label
    $gTitle.UseMnemonic = $false
    $gTitle.Text = "Unsupported NVIDIA GeForce GTX GPU Detected"
    $gTitle.Font = $fontCardTit
    $gTitle.ForeColor = $colErrFg
    $gTitle.Location = New-Object System.Drawing.Point(14, 9)
    $gTitle.Size = New-Object System.Drawing.Size(522, 22)
    $gHdr.Controls.Add($gTitle)

    $gGpuLbl = New-Object System.Windows.Forms.Label
    $gGpuLbl.UseMnemonic = $false
    $gGpuLbl.AutoEllipsis = $true
    $gGpuLbl.Text = "Detected GPU: $($GtxInfo.GpuName)"
    $gGpuLbl.Font = $fontSmall
    $gGpuLbl.ForeColor = $colText
    $gGpuLbl.Location = New-Object System.Drawing.Point(14, 34)
    $gGpuLbl.Size = New-Object System.Drawing.Size(522, 18)
    $gHdr.Controls.Add($gGpuLbl)

    # Explanation Card (Warm Amber + Salted Caramel + Vanilla Frosting ink)
    $gBodyCard = New-Object System.Windows.Forms.Panel
    $gBodyCard.Location = New-Object System.Drawing.Point(20, 88)
    $gBodyCard.Size = New-Object System.Drawing.Size(550, 198)
    $gBodyCard.BackColor = $colWarnCard
    $gBodyCard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $gdlg.Controls.Add($gBodyCard)

    $gSecHdr = New-Object System.Windows.Forms.Label
    $gSecHdr.UseMnemonic = $false
    $gSecHdr.Text = "WHY THIS GPU IS NOT SUPPORTED"
    $gSecHdr.Font = $fontSecTitle
    $gSecHdr.ForeColor = $colWarnFg
    $gSecHdr.Location = New-Object System.Drawing.Point(14, 10)
    $gSecHdr.AutoSize = $true
    $gBodyCard.Controls.Add($gSecHdr)

    $gBody = New-Object System.Windows.Forms.Label
    $gBody.UseMnemonic = $false
    $gBody.UseCompatibleTextRendering = $false
    $gBody.Text = (
        "$($GtxInfo.Reason)`r`n`r`n" +
        "Supported GPUs (DirectX 12 Ultimate):`r`n" +
        "  - NVIDIA GeForce RTX 20 series or newer (GTX cards are not supported)`r`n" +
        "  - AMD Radeon RX 6000 series or newer (RDNA 2 / 3 / 4)`r`n" +
        "  - Intel Arc (with a current graphics driver)`r`n`r`n" +
        "If this PC also has a supported GPU, assign bin\larp.exe to it in Windows Settings > System > Display > Graphics."
    )
    $gBody.Font = $fontBody
    $gBody.ForeColor = $colText
    $gBody.Location = New-Object System.Drawing.Point(14, 34)
    $gBody.Size = New-Object System.Drawing.Size(522, 154)
    $gBodyCard.Controls.Add($gBody)

    # Primary CTA: Buttercreme Gold fill + Deep Espresso ink (NEVER white on gold!)
    $btnGtxBack = New-Object System.Windows.Forms.Button
    $btnGtxBack.UseMnemonic = $false
    $btnGtxBack.Text = "Go Back (Recommended)"
    $btnGtxBack.Font = $fontBtn
    $btnGtxBack.Location = New-Object System.Drawing.Point(20, 302)
    $btnGtxBack.Size = New-Object System.Drawing.Size(230, 36)
    $btnGtxBack.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnGtxBack.FlatAppearance.BorderSize = 0
    $btnGtxBack.BackColor = $colLaunch
    $btnGtxBack.ForeColor = $colAccentFg
    $btnGtxBack.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnGtxBack.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $gdlg.Controls.Add($btnGtxBack)

    # Secondary button: Cocoa Velvet + Berry Rose border
    $btnGtxAnyway = New-Object System.Windows.Forms.Button
    $btnGtxAnyway.UseMnemonic = $false
    $btnGtxAnyway.Text = "Launch Anyway (Unsupported)"
    $btnGtxAnyway.Font = $fontBtn
    $btnGtxAnyway.Location = New-Object System.Drawing.Point(340, 302)
    $btnGtxAnyway.Size = New-Object System.Drawing.Size(230, 36)
    $btnGtxAnyway.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnGtxAnyway.FlatAppearance.BorderColor = $colAccent2
    $btnGtxAnyway.BackColor = $colBtnSec
    $btnGtxAnyway.ForeColor = $colText
    $btnGtxAnyway.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnGtxAnyway.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $gdlg.Controls.Add($btnGtxAnyway)

    $gdlg.AcceptButton = $btnGtxBack
    $gdlg.CancelButton = $btnGtxBack

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $gdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($gdlg.Width, $gdlg.Height)
            $gdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $gdlg.Width, $gdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $gdlg.Close()
        })
    }

    $dr = $gdlg.ShowDialog($OwnerForm)
    $gdlg.Dispose()
    return ($dr -eq [System.Windows.Forms.DialogResult]::OK)
}

function Confirm-PreLaunchGpuWarning($OwnerForm, $GpuInfo) {
    if ($NoLaunch -or $SelfTest -or -not [string]::IsNullOrWhiteSpace($CaptureDir)) { return $true }
    if ($GpuInfo -and $GpuInfo.PSObject.Properties['IsUnsupportedGtx'] -and $GpuInfo.IsUnsupportedGtx) {
        return (Show-UnsupportedGtxWarningDialog -OwnerForm $OwnerForm -GtxInfo $GpuInfo.GtxInfo)
    }
    return $true
}

function Show-CrashHelperDialog($CrashReport, [string]$CaptureTo = "") {
    if (-not $CrashReport) { return }
    $cdlg = New-Object System.Windows.Forms.Form
    $cdlg.Text = "ButterCreme Crash Helper & Diagnosis"
    $cdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $cdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $cdlg.ClientSize = New-Object System.Drawing.Size(760, 628)
    $cdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $cdlg.MaximizeBox = $false
    $cdlg.MinimizeBox = $false
    $cdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $cdlg.BackColor = $colBg
    $cdlg.ForeColor = $colText
    Enable-DarkTitleBar $cdlg
    Set-DoubleBuffered $cdlg

    $cHdr = New-Object System.Windows.Forms.Panel
    $cHdr.Location = New-Object System.Drawing.Point(20, 14)
    $cHdr.Size = New-Object System.Drawing.Size(720, 56)
    $cHdr.BackColor = $colErrCard
    $cHdr.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cdlg.Controls.Add($cHdr)

    $cTitle = New-Object System.Windows.Forms.Label
    $cTitle.UseMnemonic = $false
    $cTitle.Text = "ButterCreme Closed Unexpectedly  -  $($CrashReport.title)"
    $cTitle.Font = $fontCardTit
    $cTitle.ForeColor = $colErrFg
    $cTitle.Location = New-Object System.Drawing.Point(14, 7)
    $cTitle.Size = New-Object System.Drawing.Size(690, 22)
    $cHdr.Controls.Add($cTitle)

    $cMeta = New-Object System.Windows.Forms.Label
    $cMeta.UseMnemonic = $false
    $cMeta.AutoEllipsis = $true
    $cMeta.Text = "Exit Code: $($CrashReport.exitCode) ($($CrashReport.exitHex))  |  Preset: $($CrashReport.preset)  |  Channel: $($CrashReport.channel)  |  $($CrashReport.timestamp)"
    $cMeta.Font = $fontSmall
    $cMeta.ForeColor = $colText
    $cMeta.Location = New-Object System.Drawing.Point(14, 31)
    $cMeta.Size = New-Object System.Drawing.Size(690, 18)
    $cHdr.Controls.Add($cMeta)

    # Auto-Diagnosis Hints Card (dynamically measured so multi-line hints never clip)
    $hintText = ""
    if ($CrashReport.hints -and @($CrashReport.hints).Count -gt 0) {
        $hintText = (@($CrashReport.hints) | ForEach-Object { "- " + $_ }) -join "`r`n"
    } else {
        $hintText = "- No specific crash signature matched. Check the log excerpt below or click Report Bug to zip logs."
    }
    $wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak
    $hSz = [System.Windows.Forms.TextRenderer]::MeasureText($hintText, $fontBody, (New-Object System.Drawing.Size(684, 0)), $wrapFlags)
    $hintH = [Math]::Max(52, [Math]::Min(144, ($hSz.Height + 10)))
    $diagCardH = 30 + $hintH + 10

    $cDiag = New-Object System.Windows.Forms.Panel
    $cDiag.Location = New-Object System.Drawing.Point(20, 80)
    $cDiag.Size = New-Object System.Drawing.Size(720, $diagCardH)
    $cDiag.BackColor = $colWarnCard
    $cDiag.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $cdlg.Controls.Add($cDiag)

    $cDiagHdr = New-Object System.Windows.Forms.Label
    $cDiagHdr.UseMnemonic = $false
    $cDiagHdr.Text = "LIKELY CAUSE & SUGGESTED FIXES"
    $cDiagHdr.Font = $fontSecTitle
    $cDiagHdr.ForeColor = $colAccent
    $cDiagHdr.Location = New-Object System.Drawing.Point(14, 8)
    $cDiagHdr.AutoSize = $true
    $cDiag.Controls.Add($cDiagHdr)

    $cDiagBody = New-Object System.Windows.Forms.Label
    $cDiagBody.UseMnemonic = $false
    $cDiagBody.UseCompatibleTextRendering = $false
    $cDiagBody.Text = $hintText
    $cDiagBody.Font = $fontBody
    $cDiagBody.ForeColor = $colText
    $cDiagBody.Location = New-Object System.Drawing.Point(14, 30)
    $cDiagBody.Size = New-Object System.Drawing.Size(692, $hintH)
    $cDiag.Controls.Add($cDiagBody)

    # Recommended 1-Click Fix Buttons Row
    $curY = 80 + $diagCardH + 10
    $fixList = @($CrashReport.fixes | Where-Object { $_ -and $_ -ne "report_bug" } | Select-Object -First 3)
    if ($fixList.Count -gt 0) {
        $fx = 20
        foreach ($fid in $fixList) {
            $meta = Get-FixActionButtonMeta $fid
            $fb = New-Object System.Windows.Forms.Button
            $fb.UseMnemonic = $false
            $fb.Text = $meta.Text
            $fb.Font = $fontBtn
            $fb.Tag = $fid
            $fb.Location = New-Object System.Drawing.Point($fx, $curY)
            $fb.Size = New-Object System.Drawing.Size(190, 32)
            $fb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            if ($meta.Style -eq "gold") {
                $fb.BackColor = $colLaunch
                $fb.ForeColor = $colAccentFg
                $fb.FlatAppearance.BorderSize = 0
            } elseif ($meta.Style -eq "berry") {
                $fb.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40)
                $fb.ForeColor = $colText
                $fb.FlatAppearance.BorderColor = $colAccent2
            } else {
                $fb.BackColor = $colBtnBlue
                $fb.ForeColor = $colText
                $fb.FlatAppearance.BorderColor = $colAccent
            }
            $fb.Cursor = [System.Windows.Forms.Cursors]::Hand
            $fb.Add_Click({
                param($s, $e)
                Invoke-LauncherFixAction -ActionId ([string]$s.Tag) -OwnerForm $cdlg
            })
            $cdlg.Controls.Add($fb)
            $fx += 200
        }
        $curY += 42
    }

    # Log Excerpt Viewer
    $lblEx = New-Object System.Windows.Forms.Label
    $lblEx.UseMnemonic = $false
    $lblEx.Text = "RECENT LOG / ERROR EXCERPT"
    $lblEx.Font = $fontCardTag
    $lblEx.ForeColor = $colMuted
    $lblEx.Location = New-Object System.Drawing.Point(20, $curY)
    $lblEx.AutoSize = $true
    $cdlg.Controls.Add($lblEx)
    $curY += 20

    $exH = [Math]::Max(130, (568 - $curY))
    $txtEx = New-Object System.Windows.Forms.TextBox
    $txtEx.Location = New-Object System.Drawing.Point(20, $curY)
    $txtEx.Size = New-Object System.Drawing.Size(720, $exH)
    $txtEx.Multiline = $true
    $txtEx.ReadOnly = $true
    $txtEx.WordWrap = $false
    $txtEx.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
    $txtEx.Font = New-Object System.Drawing.Font("Consolas", 8.5)
    $txtEx.BackColor = $colInputBg
    $txtEx.ForeColor = $colText
    $txtEx.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtEx.Text = if ($CrashReport.excerpt) { [string]$CrashReport.excerpt } else { "(No log lines captured. Click 'Report Bug' to zip full logs.)" }
    $cdlg.Controls.Add($txtEx)

    # Bottom Action Bar: Report Bug (Zip Logs + GitHub Issues) | Open Self-Diagnosis | Close
    $btnCrashBug = New-Object System.Windows.Forms.Button
    $btnCrashBug.UseMnemonic = $false
    $btnCrashBug.Text = "Report Bug (Zip Logs + GitHub Issues)"
    $btnCrashBug.Font = $fontBtn
    $btnCrashBug.Location = New-Object System.Drawing.Point(20, 580)
    $btnCrashBug.Size = New-Object System.Drawing.Size(300, 34)
    $btnCrashBug.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCrashBug.FlatAppearance.BorderSize = 0
    $btnCrashBug.BackColor = $colLaunch
    $btnCrashBug.ForeColor = $colAccentFg
    $btnCrashBug.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCrashBug.Add_Click({
        [void](Invoke-ReportBugHelper -OwnerForm $cdlg -CrashReport $CrashReport)
    })
    $cdlg.Controls.Add($btnCrashBug)

    $btnCrashDiag = New-Object System.Windows.Forms.Button
    $btnCrashDiag.UseMnemonic = $false
    $btnCrashDiag.Text = "All Common Fixes..."
    $btnCrashDiag.Font = $fontBtn
    $btnCrashDiag.Location = New-Object System.Drawing.Point(330, 580)
    $btnCrashDiag.Size = New-Object System.Drawing.Size(172, 34)
    $btnCrashDiag.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCrashDiag.FlatAppearance.BorderColor = $colAccent
    $btnCrashDiag.BackColor = $colBtnBlue
    $btnCrashDiag.ForeColor = $colText
    $btnCrashDiag.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCrashDiag.Add_Click({
        $cdlg.Close()
        Show-FixProblemsDialog
    })
    $cdlg.Controls.Add($btnCrashDiag)

    $btnCrashClose = New-Object System.Windows.Forms.Button
    $btnCrashClose.Text = "Close"
    $btnCrashClose.Font = $fontBtn
    $btnCrashClose.Location = New-Object System.Drawing.Point(634, 580)
    $btnCrashClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnCrashClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCrashClose.FlatAppearance.BorderColor = $colBorder
    $btnCrashClose.BackColor = $colBtnSec
    $btnCrashClose.ForeColor = $colText
    $btnCrashClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCrashClose.Add_Click({ $cdlg.Close() })
    $cdlg.Controls.Add($btnCrashClose)
    $cdlg.CancelButton = $btnCrashClose

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $cdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($cdlg.Width, $cdlg.Height)
            $cdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $cdlg.Width, $cdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $cdlg.Close()
        })
    }
    [void]$cdlg.ShowDialog($form)
    $cdlg.Dispose()
}

function Show-FixProblemsDialog([string]$CaptureTo = "") {
    $fdlg = New-Object System.Windows.Forms.Form
    $fdlg.Text = "ButterCreme Fast Self-Diagnosis, Logs & Bug Reporter"
    $fdlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $fdlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $fdlg.ClientSize = New-Object System.Drawing.Size(780, 650)
    $fdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $fdlg.MaximizeBox = $false
    $fdlg.MinimizeBox = $false
    $fdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $fdlg.BackColor = $colBg
    $fdlg.ForeColor = $colText
    Enable-DarkTitleBar $fdlg
    Set-DoubleBuffered $fdlg

    # Custom dark-themed tab header bar
    $btnTabFix = New-Object System.Windows.Forms.Button
    $btnTabFix.Text = "Fast Self-Diagnosis (Common Fixes)"
    $btnTabFix.Font = $fontBtn
    $btnTabFix.Location = New-Object System.Drawing.Point(20, 14)
    $btnTabFix.Size = New-Object System.Drawing.Size(256, 32)
    $btnTabFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTabFix.FlatAppearance.BorderColor = $colAccent
    $btnTabFix.BackColor = $colAccent
    $btnTabFix.ForeColor = $colAccentFg
    $btnTabFix.Cursor = [System.Windows.Forms.Cursors]::Hand
    $fdlg.Controls.Add($btnTabFix)

    $btnTabLogs = New-Object System.Windows.Forms.Button
    $btnTabLogs.Text = "Live Console / Logs"
    $btnTabLogs.Font = $fontBtn
    $btnTabLogs.Location = New-Object System.Drawing.Point(284, 14)
    $btnTabLogs.Size = New-Object System.Drawing.Size(184, 32)
    $btnTabLogs.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnTabLogs.FlatAppearance.BorderColor = $colBorder
    $btnTabLogs.BackColor = $colBtnSec
    $btnTabLogs.ForeColor = $colText
    $btnTabLogs.Cursor = [System.Windows.Forms.Cursors]::Hand
    $fdlg.Controls.Add($btnTabLogs)

    $lastCrashFile = Join-Path $rootDir "logs\last-crash.json"
    if (Test-Path -LiteralPath $lastCrashFile -PathType Leaf) {
        $btnViewLastCrash = New-Object System.Windows.Forms.Button
        $btnViewLastCrash.UseMnemonic = $false
        $btnViewLastCrash.Text = "View Last Crash Helper"
        $btnViewLastCrash.Font = $fontSmall
        $btnViewLastCrash.Location = New-Object System.Drawing.Point(568, 14)
        $btnViewLastCrash.Size = New-Object System.Drawing.Size(192, 32)
        $btnViewLastCrash.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $btnViewLastCrash.FlatAppearance.BorderColor = $colErrFg
        $btnViewLastCrash.BackColor = $colErrCard
        $btnViewLastCrash.ForeColor = $colErrFg
        $btnViewLastCrash.Cursor = [System.Windows.Forms.Cursors]::Hand
        $btnViewLastCrash.Add_Click({
            try {
                $cr = Get-Content -LiteralPath $lastCrashFile -Raw | ConvertFrom-Json
                if ($cr) { Show-CrashHelperDialog -CrashReport $cr }
            } catch {}
        })
        $fdlg.Controls.Add($btnViewLastCrash)
    }

    # Panel 1: Scrollable Fast Self-Diagnosis Symptom Cards (dynamic WordBreak heights)
    $pFix = New-Object System.Windows.Forms.Panel
    $pFix.Location = New-Object System.Drawing.Point(20, 56)
    $pFix.Size = New-Object System.Drawing.Size(740, 526)
    $pFix.AutoScroll = $true
    $pFix.BackColor = $colBg
    Set-DoubleBuffered $pFix
    $fdlg.Controls.Add($pFix)

    $symptoms = @(
        @{ Title = "Crashes after loading / GPU Device Removed (-2005270523 / 0x887A0005 / 0x887A0006)"; Desc = "Apply NVIDIA Shader Heap + Isolated Unlimited DXCache (or raise Windows GPU TDR timeout to 10s). On 8-12 GB cards, also try Max FPS or Series S."; Btn = "Fix GPU Heap / TDR"; Action = "gpu_heap"; Style = "gold" },
        @{ Title = "AMD RX 9060 / 9070 shader compiler crash (-1073741819 / 0xC0000005 / amdxc64)"; Desc = "Update to the latest ButterCreme release and clear the launcher cache\ folder so corrupt cached DXIL shaders rebuild cleanly."; Btn = "Clear Shader Cache"; Action = "clear_cache"; Style = "berry" },
        @{ Title = "AMD RX 9000 / 9070 XT blocky or staircase indoor shadows"; Desc = "RT-enabled launcher presets now auto-apply rt_local_shadows = low on RX 9000 (RDNA 4) GPUs (sun shadows stay clean at high). Use this button if you play in User-Defined (In-Game) mode - takes effect on next game restart."; Btn = "Set Local Shdw Low"; Action = "rx9000_local_shadows"; Style = "berry" },
        @{ Title = "Black screen / Wrong GPU / WaterTarget: no host copy (-1073740791 / 0xC0000409)"; Desc = "Pin both larp.exe & larp-diag.exe to your dedicated High-Performance GPU (fixes laptops/iGPUs) and switch to Max FPS / Series S on 8-12 GB cards."; Btn = "Fix High-Perf GPU"; Action = "highperf_dev"; Style = "gold" },
        @{ Title = "Out of memory / Paging file too small (Error 1455 / 0x8007000E)"; Desc = "Set Windows Pagefile on $($env:SystemDrive) to System Managed (Admin UAC + reboot) and keep 20+ GB free on your system drive."; Btn = "Fix Pagefile (Admin)"; Action = "pagefile"; Style = "gold" },
        @{ Title = "Crash after title screen or Frame 0 assert (-2147483645 / +0x3e42541 / +0x247af2d)"; Desc = "Verify <game_dir>\data\ttdb\graphics\ttdb_graphics.ttpf (34,411,776 bytes) exists for +0x3e42541, or reset custom resolution for +0x247af2d."; Btn = "Verify Game Folder"; Action = "verify_game"; Style = "gold" },
        @{ Title = "Keyboard, Mouse, or Controller doesn't respond at startup"; Desc = "Wait for the top shader compilation bar to reach 100% before pressing inputs! For DualSense/controllers, close Steam, DS4Windows, and reWASD."; Btn = "Scan Conflicts"; Action = "check_conflicts"; Style = "sec" },
        @{ Title = "Visual glitches / Broken shadows / 'no replacement shaders' error"; Desc = "Remove unrecognized foreign shaders in bin\shader-replace\ (or re-download the Normal build if shader-replace\ is missing)."; Btn = "Audit & Clean Shaders"; Action = "clean_shaders"; Style = "gold" },
        @{ Title = "Won't start / Missing DLLs / Agility SDK mismatch (0xC0000135 / 0x887E0003)"; Desc = "Verify or re-download required SDK DLLs (D3D12 Agility 1.620+, DXC, DLSS/FSR) or install Visual C++ 2015-2022 x64 Redistributable."; Btn = "Check Runtime DLLs"; Action = "dlls"; Style = "gold" },
        @{ Title = "Transferring saves from Darner / Victory / LARP or missing phone audio"; Desc = "Use the built-in Save Importer (copies both saves\ and storage\ safely) and update to the latest ButterCreme release for fixed phone-call voice audio."; Btn = "Import Saves..."; Action = "import_saves"; Style = "sec" }
    )
    $wrapFlags = [System.Windows.Forms.TextFormatFlags]::WordBreak
    $cardW = 712
    $txtW = 514
    $measureW = 504
    $btnW = 162
    $btnH = 30
    $sy = 4
    foreach ($sym in $symptoms) {
        $tSz = [System.Windows.Forms.TextRenderer]::MeasureText($sym.Title, $fontBtn, (New-Object System.Drawing.Size($measureW, 0)), $wrapFlags)
        $dSz = [System.Windows.Forms.TextRenderer]::MeasureText($sym.Desc, $fontSmall, (New-Object System.Drawing.Size($measureW, 0)), $wrapFlags)
        $tH = [Math]::Max(20, ($tSz.Height + 4))
        $dH = [Math]::Max(20, ($dSz.Height + 6))
        $cardH = [Math]::Max(68, (10 + $tH + 4 + $dH + 10))

        $card = New-Object System.Windows.Forms.Panel
        $card.Location = New-Object System.Drawing.Point(2, $sy)
        $card.Size = New-Object System.Drawing.Size($cardW, $cardH)
        $card.BackColor = $colCard
        $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

        $lt = New-Object System.Windows.Forms.Label
        $lt.UseMnemonic = $false
        $lt.UseCompatibleTextRendering = $false
        $lt.Text = $sym.Title
        $lt.Font = $fontBtn
        $lt.ForeColor = $colText
        $lt.Location = New-Object System.Drawing.Point(12, 9)
        $lt.Size = New-Object System.Drawing.Size($txtW, $tH)
        $card.Controls.Add($lt)

        $ld = New-Object System.Windows.Forms.Label
        $ld.UseMnemonic = $false
        $ld.UseCompatibleTextRendering = $false
        $ld.Text = $sym.Desc
        $ld.Font = $fontSmall
        $ld.ForeColor = $colMuted
        $ld.Location = New-Object System.Drawing.Point(12, (9 + $tH + 4))
        $ld.Size = New-Object System.Drawing.Size($txtW, $dH)
        $card.Controls.Add($ld)

        $ba = New-Object System.Windows.Forms.Button
        $ba.UseMnemonic = $false
        $ba.Text = $sym.Btn
        $ba.Font = $fontCardTag
        $ba.Tag = $sym.Action
        $ba.Location = New-Object System.Drawing.Point(($cardW - $btnW - 12), ([Math]::Max(12, [int][Math]::Floor(($cardH - $btnH) / 2))))
        $ba.Size = New-Object System.Drawing.Size($btnW, $btnH)
        $ba.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        if ($sym.Style -eq "gold") {
            $ba.BackColor = $colLaunch
            $ba.ForeColor = $colAccentFg
            $ba.FlatAppearance.BorderSize = 0
        } elseif ($sym.Style -eq "berry") {
            $ba.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40)
            $ba.ForeColor = $colText
            $ba.FlatAppearance.BorderColor = $colAccent2
        } else {
            $ba.BackColor = $colBtnBlue
            $ba.ForeColor = $colText
            $ba.FlatAppearance.BorderColor = $colAccent
        }
        $ba.Cursor = [System.Windows.Forms.Cursors]::Hand
        $ba.Add_Click({
            param($s, $e)
            Invoke-LauncherFixAction -ActionId ([string]$s.Tag) -OwnerForm $fdlg
        })
        $card.Controls.Add($ba)
        $pFix.Controls.Add($card)
        $sy += ($cardH + 8)
    }

    # Panel 2: Live Console / Logs Viewer
    $pLogs = New-Object System.Windows.Forms.Panel
    $pLogs.Location = New-Object System.Drawing.Point(20, 56)
    $pLogs.Size = New-Object System.Drawing.Size(740, 526)
    $pLogs.BackColor = $colBg
    $pLogs.Visible = $false
    $fdlg.Controls.Add($pLogs)

    $lblLogPath = New-Object System.Windows.Forms.Label
    $lblLogPath.UseMnemonic = $false
    $lblLogPath.AutoEllipsis = $true
    $lblLogPath.Text = "Latest log file: (scanning...)"
    $lblLogPath.Font = $fontSmall
    $lblLogPath.ForeColor = $colMuted
    $lblLogPath.Location = New-Object System.Drawing.Point(0, 4)
    $lblLogPath.Size = New-Object System.Drawing.Size(570, 20)
    $pLogs.Controls.Add($lblLogPath)

    $chkAutoTail = New-Object System.Windows.Forms.CheckBox
    $chkAutoTail.UseMnemonic = $false
    $chkAutoTail.Text = "Auto-Refresh (2s)"
    $chkAutoTail.Font = $fontSmall
    $chkAutoTail.ForeColor = $colText
    $chkAutoTail.Location = New-Object System.Drawing.Point(584, 3)
    $chkAutoTail.AutoSize = $true
    $chkAutoTail.Checked = $true
    $pLogs.Controls.Add($chkAutoTail)

    $txtLogTail = New-Object System.Windows.Forms.TextBox
    $txtLogTail.Location = New-Object System.Drawing.Point(0, 28)
    $txtLogTail.Size = New-Object System.Drawing.Size(740, 452)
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
    $btnLogRefresh.Location = New-Object System.Drawing.Point(0, 488)
    $btnLogRefresh.Size = New-Object System.Drawing.Size(116, 30)
    $btnLogRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLogRefresh.FlatAppearance.BorderColor = $colBorder
    $btnLogRefresh.BackColor = $colBtnSec
    $btnLogRefresh.ForeColor = $colText
    $pLogs.Controls.Add($btnLogRefresh)

    $btnLogCopy = New-Object System.Windows.Forms.Button
    $btnLogCopy.Text = "Copy Log Tail"
    $btnLogCopy.Font = $fontSmall
    $btnLogCopy.Location = New-Object System.Drawing.Point(124, 488)
    $btnLogCopy.Size = New-Object System.Drawing.Size(120, 30)
    $btnLogCopy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLogCopy.FlatAppearance.BorderColor = $colAccent
    $btnLogCopy.BackColor = $colBtnBlue
    $btnLogCopy.ForeColor = $colText
    $pLogs.Controls.Add($btnLogCopy)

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
        $btnTabFix.BackColor = $colAccent; $btnTabFix.ForeColor = $colAccentFg; $btnTabFix.FlatAppearance.BorderColor = $colAccent
        $btnTabLogs.BackColor = $colBtnSec; $btnTabLogs.ForeColor = $colText; $btnTabLogs.FlatAppearance.BorderColor = $colBorder
    })
    $btnTabLogs.Add_Click({
        $pFix.Visible = $false; $pLogs.Visible = $true
        $btnTabLogs.BackColor = $colAccent; $btnTabLogs.ForeColor = $colAccentFg; $btnTabLogs.FlatAppearance.BorderColor = $colAccent
        $btnTabFix.BackColor = $colBtnSec; $btnTabFix.ForeColor = $colText; $btnTabFix.FlatAppearance.BorderColor = $colBorder
        & $loadLatestLog
    })
    $btnLogRefresh.Add_Click({ & $loadLatestLog })
    $btnLogCopy.Add_Click({
        try { [System.Windows.Forms.Clipboard]::SetText($txtLogTail.Text) } catch {}
    })

    # Persistent Footer: 1-Click Report Bug (Zip Logs + Open GitHub Issues) | Open Logs Folder | Close
    $btnReportBug = New-Object System.Windows.Forms.Button
    $btnReportBug.UseMnemonic = $false
    $btnReportBug.Text = "Report Bug (Zip Logs + GitHub Issues)"
    $btnReportBug.Font = $fontBtn
    $btnReportBug.Location = New-Object System.Drawing.Point(20, 598)
    $btnReportBug.Size = New-Object System.Drawing.Size(304, 34)
    $btnReportBug.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnReportBug.FlatAppearance.BorderSize = 0
    $btnReportBug.BackColor = $colLaunch
    $btnReportBug.ForeColor = $colAccentFg
    $btnReportBug.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnReportBug.Add_Click({
        $crObj = $null
        if (Test-Path -LiteralPath $lastCrashFile -PathType Leaf) {
            try { $crObj = Get-Content -LiteralPath $lastCrashFile -Raw | ConvertFrom-Json } catch {}
        }
        [void](Invoke-ReportBugHelper -OwnerForm $fdlg -CrashReport $crObj)
    })
    $fdlg.Controls.Add($btnReportBug)

    $btnLogOpenDir = New-Object System.Windows.Forms.Button
    $btnLogOpenDir.Text = "Open Logs Folder"
    $btnLogOpenDir.Font = $fontBtn
    $btnLogOpenDir.Location = New-Object System.Drawing.Point(334, 598)
    $btnLogOpenDir.Size = New-Object System.Drawing.Size(156, 34)
    $btnLogOpenDir.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnLogOpenDir.FlatAppearance.BorderColor = $colBorder
    $btnLogOpenDir.BackColor = $colBtnSec
    $btnLogOpenDir.ForeColor = $colText
    $btnLogOpenDir.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnLogOpenDir.Add_Click({
        $ld = Join-Path $rootDir "logs"
        New-Item -ItemType Directory -Path $ld -Force | Out-Null
        Show-InExplorer -TargetPath $ld
    })
    $fdlg.Controls.Add($btnLogOpenDir)

    $btnFixClose = New-Object System.Windows.Forms.Button
    $btnFixClose.Text = "Close"
    $btnFixClose.Font = $fontBtn
    $btnFixClose.Location = New-Object System.Drawing.Point(654, 598)
    $btnFixClose.Size = New-Object System.Drawing.Size(106, 34)
    $btnFixClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnFixClose.FlatAppearance.BorderColor = $colBorder
    $btnFixClose.BackColor = $colBtnSec
    $btnFixClose.ForeColor = $colText
    $btnFixClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnFixClose.Add_Click({ $fdlg.Close() })
    $fdlg.Controls.Add($btnFixClose)
    $fdlg.CancelButton = $btnFixClose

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
                        $btnLauncherUpd.Text = "Launcher v$($info.latestVersion)!"
                        $btnLauncherUpd.Font = $fontCardTag
                        $btnLauncherUpd.BackColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
                        $btnLauncherUpd.FlatAppearance.BorderColor = $colOkFg
                        $btnLauncherUpd.ForeColor = $colText
                    }
                }
            } catch {
                if ($script:updAsyncTimer) { $script:updAsyncTimer.Stop() }
            }
        })
        $script:updAsyncTimer.Start()
    } catch {}
}

# Non-blocking background check for newer ButterCreme game release on GitHub
$script:gameUpdAsyncPs = $null
$script:gameUpdAsyncHandle = $null
$script:gameUpdAsyncTimer = $null
$script:gameUpdAsyncWatch = $null
function Start-GameUpdateCheckAsync {
    if ($SelfTest -or -not [string]::IsNullOrWhiteSpace($CaptureDir)) { return }
    if (-not [string]::IsNullOrWhiteSpace($MockGameUpdateTag)) {
        Update-GameUpdateButton
        Update-SetupReadinessState
        return
    }
    if (-not (Test-Path -LiteralPath $getBuildScript -PathType Leaf)) { return }
    try {
        $localSrc = if ($script:prefs -and $script:prefs.localReleaseSource) { [string]$script:prefs.localReleaseSource } else { "" }
        $ps = [powershell]::Create()
        [void]$ps.AddScript({
            param([string]$ScriptPath, [string]$LocalSrc)
            try {
                $psArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $ScriptPath, "-Action", "check-game-update", "-Json", "-NoPause")
                if (-not [string]::IsNullOrWhiteSpace($LocalSrc)) { $psArgs += @("-LocalSource", $LocalSrc) }
                $raw = & powershell.exe @psArgs 2>$null
                $joined = ($raw -join "`n").Trim()
                if (-not [string]::IsNullOrWhiteSpace($joined) -and $joined.StartsWith("{")) {
                    return ($joined | ConvertFrom-Json)
                }
            } catch {}
            return $null
        }).AddArgument($getBuildScript).AddArgument($localSrc)
        $script:gameUpdAsyncPs = $ps
        $script:gameUpdAsyncHandle = $ps.BeginInvoke()
        $script:gameUpdAsyncWatch = [System.Diagnostics.Stopwatch]::StartNew()
        $script:gameUpdAsyncTimer = New-Object System.Windows.Forms.Timer
        $script:gameUpdAsyncTimer.Interval = 250
        $script:gameUpdAsyncTimer.Add_Tick({
            try {
                $done = ($null -eq $script:gameUpdAsyncHandle) -or $script:gameUpdAsyncHandle.IsCompleted
                $timedOut = ($script:gameUpdAsyncWatch -and $script:gameUpdAsyncWatch.ElapsedMilliseconds -ge 15000)
                if ($done -or $timedOut) {
                    $script:gameUpdAsyncTimer.Stop()
                    $gInfo = $null
                    if ($script:gameUpdAsyncPs) {
                        try {
                            if ($done) {
                                $res = $script:gameUpdAsyncPs.EndInvoke($script:gameUpdAsyncHandle)
                                if ($res -and $res.Count -gt 0) { $gInfo = $res[0] }
                            } else {
                                $script:gameUpdAsyncPs.Stop()
                            }
                        } catch {}
                        try { $script:gameUpdAsyncPs.Dispose() } catch {}
                    }
                    $script:gameUpdAsyncPs = $null
                    $script:gameUpdAsyncHandle = $null
                    if (-not $form.IsDisposed -and $gInfo) {
                        $script:gameUpdateInfo = $gInfo
                        Update-GameUpdateButton
                        Update-SetupReadinessState
                    }
                }
            } catch {
                if ($script:gameUpdAsyncTimer) { $script:gameUpdAsyncTimer.Stop() }
            }
        })
        $script:gameUpdAsyncTimer.Start()
    } catch {}
}

# Active game watcher timer (STA-safe auto-minimize, live CLOSE GAME toggle, F10 sync & Crash Helper on exit)
$script:watchedGameProc = $null
$script:userStoppedGame = $false
$script:watchedLaunchChannel = "release"
$script:gameWatchTimer = New-Object System.Windows.Forms.Timer
$script:gameWatchTimer.Interval = 500
$script:gameWatchTimer.Add_Tick({
    try {
        if ($null -eq $script:watchedGameProc -or $script:watchedGameProc.HasExited) {
            $exitedProc = $script:watchedGameProc
            $wasStopped = $script:userStoppedGame
            $launchChan = $script:watchedLaunchChannel
            $script:gameWatchTimer.Stop()
            $script:watchedGameProc = $null
            $script:userStoppedGame = $false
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

            # Automatic Crash Helper if game exited with an error (and wasn't manually force-closed)
            if (-not $wasStopped) {
                $exitCode = 0
                try { if ($exitedProc) { $exitCode = [int]$exitedProc.ExitCode } } catch {}
                $crashObj = $null
                $lastCrashPath = Join-Path $rootDir "logs\last-crash.json"
                if (Test-Path -LiteralPath $lastCrashPath -PathType Leaf) {
                    try { $crashObj = Get-Content -LiteralPath $lastCrashPath -Raw | ConvertFrom-Json } catch {}
                }
                if ($crashObj) {
                    Show-CrashHelperDialog -CrashReport $crashObj
                } elseif ($exitCode -ne 0 -and $exitCode -ne -1073741510) {
                    $hexStr = ("0x{0:X8}" -f ($exitCode -band 0xFFFFFFFF))
                    $fallbackCrash = [PSCustomObject]@{
                        timestamp = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
                        exitCode  = $exitCode
                        exitHex   = $hexStr
                        channel   = $launchChan
                        preset    = $script:selectedPreset
                        build     = ""
                        title     = "Unexpected Exit ($exitCode / $hexStr)"
                        hints     = @(
                            "ButterCreme closed unexpectedly with exit code $exitCode ($hexStr).",
                            "Check the latest log in Fix / Logs or click Report Bug below to zip your sanitized logs and open GitHub Issues."
                        )
                        fixes     = @("gpu_heap", "dlls", "clean_shaders")
                        logFile   = ""
                        excerpt   = ""
                    }
                    Show-CrashHelperDialog -CrashReport $fallbackCrash
                }
            }
        }
    } catch {
        $script:gameWatchTimer.Stop()
        $script:watchedGameProc = $null
        $script:userStoppedGame = $false
        $btnLaunch.Enabled = $true
        $btnLaunch.Text = "LAUNCH GAME"
        $btnLaunch.BackColor = $colLaunch
        $btnLaunch.ForeColor = $colAccentFg
    }
})

function Invoke-LaunchWithAutoMinimize([string]$SelectedChannel, [string]$GamePath, [bool]$OverlayFlag, [switch]$DisableMods) {
    if (-not $NoLaunch -and -not $DisableMods -and (Get-Command Get-ViperFrameworkStatus -ErrorAction SilentlyContinue)) {
        try {
            $vstLaunch = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
            if ($vstLaunch.OrphanViperMods) {
                $vActionWord = if ($vstLaunch.Installed) { "Enable VIper Framework & Launch" } else { "Install & Enable VIper Framework" }
                $orphanCnt = $vstLaunch.EnabledViperModCount + $vstLaunch.EnabledViseModCount
                $vMsg = "You have $orphanCnt VIper / VISE mod(s) installed in .\viper\, but VIper Framework is currently OFF.`r`n`r`nVIper Framework is MANDATORY for VIper and VISE mods to load in-game.`r`n`r`nYes = $vActionWord`r`nNo  = Launch without VIper / VISE mods`r`nCancel = Abort"
                $vAns = [System.Windows.Forms.MessageBox]::Show($form, $vMsg, "VIper Framework Required for Installed Mods", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Warning)
                if ($vAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
                if ($vAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                    if ($vstLaunch.Installed) {
                        [void](Set-ViperFrameworkEnabled -RootDir $rootDir -BinDir $binDir -Enabled $true)
                        Refresh-ModsTabUi
                    } else {
                        if (-not (Invoke-InstallOrUpdateViperUi -SilentConfirm)) { return }
                    }
                }
            }
        } catch {}
    }
    if (-not $NoLaunch) {
        $script:userStoppedGame = $false
        $script:watchedLaunchChannel = $SelectedChannel
        $proc = Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $GamePath -PerfOverlay $OverlayFlag -SetHighPerfGpu $chkHighPerf.Checked -SelectedChannel $SelectedChannel -PassThru -DisableMods:$DisableMods
        if ($proc) {
            $script:watchedGameProc = $proc
            $btnLaunch.Enabled = $true
            $btnLaunch.Text = "CLOSE GAME"
            $btnLaunch.BackColor = [System.Drawing.Color]::FromArgb(153, 27, 27)
            $btnLaunch.ForeColor = $colText
            $skipMinBySwitch = ((Get-EffectiveEngineSwitchValue -Key "LARP_LAUNCHER_MINIMIZE") -eq "0")
            if ($script:prefs.autoMinimize -and -not $skipMinBySwitch) {
                $form.WindowState = [System.Windows.Forms.FormWindowState]::Minimized
            }
            $script:gameWatchTimer.Start()
            return
        }
    }
    [void](Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $GamePath -PerfOverlay $OverlayFlag -SetHighPerfGpu $chkHighPerf.Checked -SelectedChannel $SelectedChannel -DisableMods:$DisableMods)
    $form.Close()
}

function Open-GameFolderBrowser {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Select your GTA VI game files folder (the folder containing game_scarlett_master.exe)"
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

$btnTabSetup.Add_Click({ Select-LauncherTab "setup" -UserClicked })
$btnTabPlay.Add_Click({ Select-LauncherTab "play" -UserClicked })
$btnTabAdv.Add_Click({ Select-LauncherTab "advanced" -UserClicked })
$btnTabMods.Add_Click({ Select-LauncherTab "mods" -UserClicked })
$btnGoPlay.Add_Click({ Select-LauncherTab "play" -UserClicked })

# ==============================================================================
# TAB 4: MODS UI HELPERS, PRIVACY MODAL & DRAG-AND-DROP HANDLERS
# ==============================================================================
function Show-ViperPrivacyWarningDialog {
    param(
        $OwnerForm = $form,
        [string]$CaptureTo = ""
    )
    $pdlg = New-Object System.Windows.Forms.Form
    $pdlg.Text = "VIper Privacy Warning - Allow Background Log Uploads?"
    $pdlg.ClientSize = New-Object System.Drawing.Size(560, 386)
    $pdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $pdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $pdlg.MaximizeBox = $false
    $pdlg.MinimizeBox = $false
    $pdlg.BackColor = $colBg
    $pdlg.ForeColor = $colText
    try { if ($form.Icon) { $pdlg.Icon = $form.Icon } } catch {}

    $pTopBar = New-Object System.Windows.Forms.Panel
    $pTopBar.Location = New-Object System.Drawing.Point(0, 0)
    $pTopBar.Size = New-Object System.Drawing.Size(560, 4)
    $pTopBar.BackColor = $colWarnFg
    $pdlg.Controls.Add($pTopBar)

    $lblHead = New-Object System.Windows.Forms.Label
    $lblHead.UseMnemonic = $false
    $lblHead.Text = "Allow VIper Background Log Uploads?"
    $lblHead.Font = New-Object System.Drawing.Font("Segoe UI", 12, [System.Drawing.FontStyle]::Bold)
    $lblHead.ForeColor = $colWarnFg
    $lblHead.Location = New-Object System.Drawing.Point(20, 16)
    $lblHead.Size = New-Object System.Drawing.Size(520, 26)
    $pdlg.Controls.Add($lblHead)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.UseMnemonic = $false
    $lblSub.Text = "By default, ButterCreme sets VIPER_OFFLINE=1 so VIper NEVER connects to the internet during gameplay. Only turn privacy off if you intentionally want VIper's beta log uploader active."
    $lblSub.Font = $fontSmall
    $lblSub.ForeColor = $colText
    $lblSub.Location = New-Object System.Drawing.Point(20, 46)
    $lblSub.Size = New-Object System.Drawing.Size(520, 38)
    $pdlg.Controls.Add($lblSub)

    $pnlConseq = New-Object System.Windows.Forms.Panel
    $pnlConseq.Location = New-Object System.Drawing.Point(20, 92)
    $pnlConseq.Size = New-Object System.Drawing.Size(520, 198)
    $pnlConseq.BackColor = $colCard
    $pnlConseq.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pdlg.Controls.Add($pnlConseq)

    $lblCTitle = New-Object System.Windows.Forms.Label
    $lblCTitle.UseMnemonic = $false
    $lblCTitle.Text = "WHAT HAPPENS IF YOU ALLOW VIPER LOGGING:"
    $lblCTitle.Font = $fontSecTitle
    $lblCTitle.ForeColor = $colAccent2
    $lblCTitle.Location = New-Object System.Drawing.Point(14, 10)
    $lblCTitle.Size = New-Object System.Drawing.Size(492, 18)
    $pnlConseq.Controls.Add($lblCTitle)

    $lblCBody = New-Object System.Windows.Forms.Label
    $lblCBody.UseMnemonic = $false
    $lblCBody.Font = $fontSmall
    $lblCBody.ForeColor = $colText
    $lblCBody.Location = New-Object System.Drawing.Point(14, 34)
    $lblCBody.Size = New-Object System.Drawing.Size(492, 154)
    $lblCBody.Text = @(
        "- viper_core.dll runs a 60-second background thread inside larp.exe using Windows winhttp.dll."
        "- If your VIper config (.viper-update-state.toml) has beta/upload_logs enabled, it POSTs snapshots to https://viper-mods.com/api/beta-logs (a third-party server NOT run by ButterCreme)."
        "- Uploaded payloads include redacted VIper & mod logs, your runtime name, active mod list, and a persistent 8-char client ID + session ID."
        "- It checks Windows Credential Manager for a 'VIper/account-session' token (only if you signed into viper-mods.com) and attaches it as a Bearer header."
        "- Keeping Privacy ON (VIPER_OFFLINE=1) blocks all in-game network uploads with zero impact on mods."
    ) -join "`r`n"
    $pnlConseq.Controls.Add($lblCBody)

    $lblFoot = New-Object System.Windows.Forms.Label
    $lblFoot.UseMnemonic = $false
    $lblFoot.Text = "You can switch Privacy back to OFFLINE at any time with 1 click on the Mods tab."
    $lblFoot.Font = $fontSmall
    $lblFoot.ForeColor = $colMuted
    $lblFoot.Location = New-Object System.Drawing.Point(20, 298)
    $lblFoot.Size = New-Object System.Drawing.Size(520, 20)
    $pdlg.Controls.Add($lblFoot)

    $script:privChoice = $false
    $btnKeepSafe = New-Object System.Windows.Forms.Button
    $btnKeepSafe.UseMnemonic = $false
    $btnKeepSafe.Text = "Keep Privacy ON (Recommended)"
    $btnKeepSafe.Font = $fontBtn
    $btnKeepSafe.Location = New-Object System.Drawing.Point(20, 330)
    $btnKeepSafe.Size = New-Object System.Drawing.Size(246, 36)
    $btnKeepSafe.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnKeepSafe.FlatAppearance.BorderColor = $colLaunch
    $btnKeepSafe.BackColor = $colLaunch
    $btnKeepSafe.ForeColor = $colAccentFg
    $btnKeepSafe.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnKeepSafe.Add_Click({ $script:privChoice = $false; $pdlg.Close() })
    $pdlg.Controls.Add($btnKeepSafe)

    $btnAllowLog = New-Object System.Windows.Forms.Button
    $btnAllowLog.UseMnemonic = $false
    $btnAllowLog.Text = "I Understand - Allow VIper Logging"
    $btnAllowLog.Font = $fontBtn
    $btnAllowLog.Location = New-Object System.Drawing.Point(278, 330)
    $btnAllowLog.Size = New-Object System.Drawing.Size(262, 36)
    $btnAllowLog.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnAllowLog.FlatAppearance.BorderColor = $colErrFg
    $btnAllowLog.BackColor = [System.Drawing.Color]::FromArgb(58, 24, 30)
    $btnAllowLog.ForeColor = $colErrFg
    $btnAllowLog.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnAllowLog.Add_Click({ $script:privChoice = $true; $pdlg.Close() })
    $pdlg.Controls.Add($btnAllowLog)

    $pdlg.AcceptButton = $btnKeepSafe
    $pdlg.CancelButton = $btnKeepSafe
    $pdlg.ActiveControl = $btnKeepSafe

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $pdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($pdlg.Width, $pdlg.Height)
            $pdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $pdlg.Width, $pdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $pdlg.Close()
        })
    }
    [void]$pdlg.ShowDialog($OwnerForm)
    $pdlg.Dispose()
    return [bool]$script:privChoice
}

function Show-LocalModPreviewDialog {
    param(
        [Parameter(Mandatory = $true)][object]$Plan,
        $OwnerForm = $form,
        [string]$CaptureTo = ""
    )
    $mdlg = New-Object System.Windows.Forms.Form
    $mdlg.Text = "Install Mod Preview - $($Plan.SourceName)"
    $mdlg.ClientSize = New-Object System.Drawing.Size(650, 470)
    $mdlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $mdlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $mdlg.MaximizeBox = $false
    $mdlg.MinimizeBox = $false
    $mdlg.BackColor = $colBg
    $mdlg.ForeColor = $colText
    try { if ($form.Icon) { $mdlg.Icon = $form.Icon } } catch {}

    $topBar = New-Object System.Windows.Forms.Panel
    $topBar.Location = New-Object System.Drawing.Point(0, 0)
    $topBar.Size = New-Object System.Drawing.Size(650, 4)
    $topBar.BackColor = $colAccent
    $mdlg.Controls.Add($topBar)

    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.UseMnemonic = $false
    $lblTitle.AutoEllipsis = $true
    $lblTitle.Text = "Detected: $($Plan.Summary)"
    $lblTitle.Font = New-Object System.Drawing.Font("Segoe UI", 11.5, [System.Drawing.FontStyle]::Bold)
    $lblTitle.ForeColor = $colAccent
    $lblTitle.Location = New-Object System.Drawing.Point(18, 14)
    $lblTitle.Size = New-Object System.Drawing.Size(614, 24)
    $mdlg.Controls.Add($lblTitle)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.UseMnemonic = $false
    $lblSub.AutoEllipsis = $true
    $lblSub.Text = "Source: $($Plan.SourceName)  |  Installed strictly inside your portable launcher folder (base game untouched)."
    $lblSub.Font = $fontSmall
    $lblSub.ForeColor = $colMuted
    $lblSub.Location = New-Object System.Drawing.Point(18, 40)
    $lblSub.Size = New-Object System.Drawing.Size(614, 18)
    $mdlg.Controls.Add($lblSub)

    $warnLines = New-Object System.Collections.Generic.List[string]
    foreach ($w in @($Plan.Warnings)) { if ($w) { $warnLines.Add($w) } }
    if ($Plan.HasViperMods -and (Get-Command Get-ViperFrameworkStatus -ErrorAction SilentlyContinue)) {
        $vsCheck = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        if (-not $vsCheck.Installed -or -not $vsCheck.Enabled) {
            $warnLines.Insert(0, "MANDATORY: VIper Framework must be installed & enabled to load VIper .dll mods (you will be prompted to enable it after install).")
        }
    }

    $yCur = 64
    if ($warnLines.Count -gt 0) {
        $pnlW = New-Object System.Windows.Forms.Panel
        $pnlW.Location = New-Object System.Drawing.Point(18, $yCur)
        $pnlW.Size = New-Object System.Drawing.Size(614, 54)
        $pnlW.BackColor = $colWarnBg
        $pnlW.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $mdlg.Controls.Add($pnlW)

        $lblW = New-Object System.Windows.Forms.Label
        $lblW.UseMnemonic = $false
        $lblW.Text = ($warnLines -join "`r`n")
        $lblW.Font = $fontSmall
        $lblW.ForeColor = $colWarnFg
        $lblW.Location = New-Object System.Drawing.Point(10, 6)
        $lblW.Size = New-Object System.Drawing.Size(592, 42)
        $pnlW.Controls.Add($lblW)
        $yCur += 62
    }

    $listH = 398 - $yCur
    $pnlRows = New-Object System.Windows.Forms.Panel
    $pnlRows.Location = New-Object System.Drawing.Point(18, $yCur)
    $pnlRows.Size = New-Object System.Drawing.Size(614, $listH)
    $pnlRows.BackColor = $colCard
    $pnlRows.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlRows.AutoScroll = $true
    Set-DoubleBuffered $pnlRows
    $mdlg.Controls.Add($pnlRows)

    $rowCheckMap = New-Object System.Collections.Generic.List[object]
    $ry = 8
    foreach ($r in @($Plan.Rows)) {
        $rowPnl = New-Object System.Windows.Forms.Panel
        $rowPnl.Location = New-Object System.Drawing.Point(8, $ry)
        $rowPnl.Size = New-Object System.Drawing.Size(576, 48)
        $rowPnl.BackColor = $colBg
        $rowPnl.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $pnlRows.Controls.Add($rowPnl)

        $chk = New-Object System.Windows.Forms.CheckBox
        $chk.UseMnemonic = $false
        $chk.Text = ""
        $chk.Checked = [bool]$r.Include
        $chk.Enabled = ($r.Target -ne "Skip")
        $chk.Location = New-Object System.Drawing.Point(10, 14)
        $chk.Size = New-Object System.Drawing.Size(20, 20)
        $rowPnl.Controls.Add($chk)

        $lblF = New-Object System.Windows.Forms.Label
        $lblF.UseMnemonic = $false
        $lblF.AutoEllipsis = $true
        $szKb = [math]::Round($r.SizeBytes / 1KB, 1)
        $lblF.Text = "$($r.RelPath)  ($szKb KB)"
        $lblF.Font = $fontBtn
        $lblF.ForeColor = if ($r.Include) { $colText } else { $colMuted }
        $lblF.Location = New-Object System.Drawing.Point(34, 5)
        $lblF.Size = New-Object System.Drawing.Size(350, 18)
        $rowPnl.Controls.Add($lblF)

        $lblDest = New-Object System.Windows.Forms.Label
        $lblDest.UseMnemonic = $false
        $lblDest.AutoEllipsis = $true
        $lblDest.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
        $lblDest.Text = if ($r.Target -eq "Skip") { "SKIP ($($r.DetectedRole))" } else { "-> $($r.Target)" }
        $lblDest.Font = $fontCardTag
        $lblDest.ForeColor = if ($r.Target -eq "Skip") { $colWarnFg } elseif ($r.Target -like "viper*") { $colAccent } else { $colOkFg }
        $lblDest.Location = New-Object System.Drawing.Point(388, 5)
        $lblDest.Size = New-Object System.Drawing.Size(180, 18)
        $rowPnl.Controls.Add($lblDest)

        $shaShort = if ($r.Sha256 -and $r.Sha256.Length -ge 16) { $r.Sha256.Substring(0, 16) + "..." } else { "" }
        $subTxt = if ($r.Warning) { "$($r.DetectedRole) - $($r.Warning)" } else { "$($r.DetectedRole)  |  SHA-256: $shaShort" }
        $lblS = New-Object System.Windows.Forms.Label
        $lblS.UseMnemonic = $false
        $lblS.AutoEllipsis = $true
        $lblS.Text = $subTxt
        $lblS.Font = $fontSmall
        $lblS.ForeColor = if ($r.Warning) { $colWarnFg } else { $colMuted }
        $lblS.Location = New-Object System.Drawing.Point(34, 26)
        $lblS.Size = New-Object System.Drawing.Size(534, 17)
        $rowPnl.Controls.Add($lblS)

        $rowCheckMap.Add([PSCustomObject]@{ Row = $r; Check = $chk })
        $ry += 54
    }

    $script:modPrevResult = "cancel"
    $btnReadme = New-Object System.Windows.Forms.Button
    $btnReadme.UseMnemonic = $false
    $btnReadme.Text = "View README (Plain Text)"
    $btnReadme.Font = $fontSmall
    $btnReadme.Location = New-Object System.Drawing.Point(18, 414)
    $btnReadme.Size = New-Object System.Drawing.Size(166, 36)
    $btnReadme.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnReadme.FlatAppearance.BorderColor = $colBorder
    $btnReadme.BackColor = $colBtnSec
    $btnReadme.ForeColor = $colText
    $btnReadme.Visible = (-not [string]::IsNullOrWhiteSpace($Plan.ReadmeText))
    $btnReadme.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnReadme.Add_Click({
        $rd = New-Object System.Windows.Forms.Form
        $rd.Text = "Mod README (Read-Only Plain Text)"
        $rd.ClientSize = New-Object System.Drawing.Size(560, 420)
        $rd.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
        $rd.BackColor = $colBg; $rd.ForeColor = $colText
        $tb = New-Object System.Windows.Forms.TextBox
        $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = [System.Windows.Forms.ScrollBars]::Both
        $tb.WordWrap = $true; $tb.Font = New-Object System.Drawing.Font("Consolas", 9)
        $tb.BackColor = $colCard; $tb.ForeColor = $colText
        $tb.Location = New-Object System.Drawing.Point(12, 12); $tb.Size = New-Object System.Drawing.Size(536, 396)
        $tb.Text = $Plan.ReadmeText
        $tb.SelectionLength = 0
        $rd.Controls.Add($tb)
        [void]$rd.ShowDialog($mdlg)
        $rd.Dispose()
    })
    $mdlg.Controls.Add($btnReadme)

    $btnCancelM = New-Object System.Windows.Forms.Button
    $btnCancelM.UseMnemonic = $false
    $btnCancelM.Text = "Cancel"
    $btnCancelM.Font = $fontBtn
    $btnCancelM.Location = New-Object System.Drawing.Point(346, 414)
    $btnCancelM.Size = New-Object System.Drawing.Size(100, 36)
    $btnCancelM.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCancelM.FlatAppearance.BorderColor = $colBorder
    $btnCancelM.BackColor = $colBtnSec
    $btnCancelM.ForeColor = $colText
    $btnCancelM.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCancelM.Add_Click({ $script:modPrevResult = "cancel"; $mdlg.Close() })
    $mdlg.Controls.Add($btnCancelM)

    $anyInstallable = (@($Plan.Rows | Where-Object { $_.Target -ne "Skip" }).Count -gt 0)
    $btnOkM = New-Object System.Windows.Forms.Button
    $btnOkM.UseMnemonic = $false
    $btnOkM.Text = if ($Plan.IsLegacyZrox -and -not $anyInstallable) { "Install VIper + F4 Trainer" } else { "Install Selected" }
    $btnOkM.Font = $fontBtn
    $btnOkM.Location = New-Object System.Drawing.Point(454, 414)
    $btnOkM.Size = New-Object System.Drawing.Size(178, 36)
    $btnOkM.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOkM.FlatAppearance.BorderColor = $colLaunch
    $btnOkM.BackColor = $colLaunch
    $btnOkM.ForeColor = $colAccentFg
    $btnOkM.Enabled = ($anyInstallable -or $Plan.IsLegacyZrox)
    $btnOkM.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnOkM.Add_Click({
        if ($Plan.IsLegacyZrox -and -not $anyInstallable) {
            $script:modPrevResult = "install_viper"
        } else {
            foreach ($rc in $rowCheckMap) { $rc.Row.Include = [bool]$rc.Check.Checked }
            $script:modPrevResult = "install"
        }
        $mdlg.Close()
    })
    $mdlg.Controls.Add($btnOkM)

    $mdlg.CancelButton = $btnCancelM
    $mdlg.ActiveControl = $btnCancelM

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $mdlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($mdlg.Width, $mdlg.Height)
            $mdlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $mdlg.Width, $mdlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $mdlg.Close()
        })
    }
    [void]$mdlg.ShowDialog($OwnerForm)
    $mdlg.Dispose()
    return [string]$script:modPrevResult
}

function Invoke-InstallOrUpdateViperUi([switch]$SilentConfirm) {
    if (-not (Get-Command Install-ViperFramework -ErrorAction SilentlyContinue)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Mod manager helper (bin\mods.ps1) is missing.", "Mods Unavailable", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $false
    }
    if (Test-LarpProcessRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe / larp-diag.exe before installing or updating VIper Framework.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return $false
    }
    $curSt = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
    if (-not $SilentConfirm) {
        $verb = if ($curSt.Installed) { "Update / Reinstall" } else { "Install" }
        $msg = "$verb VIper Framework (official GPL-3.0 release from github.com/viper-community/viper)?`r`n`r`n" +
               "- Downloads & SHA-256 verifies viper_core.dll, viper_asi.dll, viper_hotload.dll, and the F4 VIper Trainer.`r`n" +
               "- Installs 100% portably inside .\viper\ (your GTA VI game folder is NEVER modified).`r`n" +
               "- Privacy stays ON by default (VIPER_OFFLINE=1, zero background log uploads).`r`n" +
               "- Automatically keeps F7/F9/F10/F11 free for ButterCreme and applies ButterCreme compatibility settings."
        $ans = [System.Windows.Forms.MessageBox]::Show($form, $msg, "$verb VIper Framework", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ans -ne [System.Windows.Forms.DialogResult]::Yes) { return $false }
    }

    $btnViperInstall.Enabled = $false
    $btnViperToggle.Enabled = $false
    $lblViperBanner.ForeColor = $colAccent
    $lblViperBanner.Text = "Connecting to github.com/viper-community/viper..."
    [System.Windows.Forms.Application]::DoEvents()
    try {
        [void](Install-ViperFramework -RootDir $rootDir -BinDir $binDir -IncludeTrainer $true -EnableImmediately $true -OnProgress {
            param([string]$stepMsg, [int]$pct)
            $lblViperBanner.Text = "[$pct%] $stepMsg"
            [System.Windows.Forms.Application]::DoEvents()
        })
        $newSt = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        $lblViperBanner.ForeColor = $colOkFg
        $lblViperBanner.Text = "VIper Framework v$($newSt.Version) installed & enabled! Press F4 or M in-game for VIper Trainer."
        Refresh-ModsTabUi
        return $true
    } catch {
        $lblViperBanner.ForeColor = $colErrFg
        $lblViperBanner.Text = "VIper install failed: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show($form, "Could not install VIper Framework:`r`n`r`n$($_.Exception.Message)", "VIper Install Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return $false
    } finally {
        $btnViperInstall.Enabled = $true
        $btnViperToggle.Enabled = $true
        Refresh-ModsTabUi
    }
}

function Invoke-AddLocalModUi([string[]]$Paths) {
    if (-not (Get-Command Inspect-LocalModSource -ErrorAction SilentlyContinue)) { return }
    if (Test-LarpProcessRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe / larp-diag.exe before adding mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    foreach ($p in @($Paths)) {
        if ([string]::IsNullOrWhiteSpace($p) -or -not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        $plan = Inspect-LocalModSource -SourcePath $p -RootDir $rootDir
        try {
            if (-not [string]::IsNullOrWhiteSpace($plan.BlockingError)) {
                [System.Windows.Forms.MessageBox]::Show($form, $plan.BlockingError, "Cannot Install Mod", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                continue
            }
            $act = Show-LocalModPreviewDialog -Plan $plan -OwnerForm $form
            if ($act -eq "install_viper") {
                [void](Invoke-InstallOrUpdateViperUi -SilentConfirm)
                continue
            }
            if ($act -ne "install") { continue }
            $res = Apply-LocalModPlan -Plan $plan -RootDir $rootDir
            if ($res.Installed.Count -gt 0) {
                $lblViperBanner.ForeColor = $colOkFg
                $lblViperBanner.Text = "Installed $($res.Installed.Count) file(s): " + ($res.Installed -join ", ")
            }
            if ($res.InstalledViper) {
                $stNow = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
                if (-not $stNow.Installed) {
                    $q = [System.Windows.Forms.MessageBox]::Show($form, "You just installed a VIper .dll mod, so VIper Framework is MANDATORY to load it in-game.`r`n`r`nInstall & enable VIper Framework now (1-click official download into .\viper\)?", "VIper Framework Required", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Information)
                    if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                        [void](Invoke-InstallOrUpdateViperUi -SilentConfirm)
                    }
                } elseif (-not $stNow.Enabled) {
                    $q = [System.Windows.Forms.MessageBox]::Show($form, "You just installed a VIper .dll mod, but VIper Framework is currently OFF.`r`n`r`nVIper Framework is mandatory to load VIper mods. Enable VIper Framework now?", "Enable VIper Framework?", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                        [void](Set-ViperFrameworkEnabled -RootDir $rootDir -BinDir $binDir -Enabled $true)
                    }
                }
            }
        } finally {
            Cleanup-LocalModPlan $plan
        }
    }
    Refresh-ModsTabUi
}

function Refresh-ModsTabUi {
    if (-not (Get-Command Get-ViperFrameworkStatus -ErrorAction SilentlyContinue)) { return }
    $st = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
    $script:viperStatusCache = $st

    $mfgPath = Join-Path $binDir "mfg\MFGUnlocker.dll"
    $hasMfgDll = Test-Path -LiteralPath $mfgPath -PathType Leaf
    $mfgOn = $hasMfgDll -and [bool]$script:prefs.enableMfgUnlocker
    $totalActive = $st.ActiveTotalCount + $(if ($mfgOn) { 1 } else { 0 })

    # Update Tab 4 button badge
    if ($st.OrphanViperMods) {
        $btnTabMods.Text = "4. Mods [!]"
    } elseif ($totalActive -gt 0) {
        $btnTabMods.Text = "4. Mods ($totalActive)"
    } else {
        $btnTabMods.Text = "4. Mods"
    }

    # Update footer keys hint dynamically when VIper Trainer is active
    $trOn = $st.Enabled -and (Test-Path -LiteralPath (Join-Path $st.ViperHome "mods\viper_trainer.dll") -PathType Leaf)
    if ($trOn) {
        $lblKeys.Text = "In-Game Keys:  F9 = Perf Overlay  |  F10 = Settings  |  F7 = 1st Person  |  F4/M = VIper Trainer`r`nPre-compile: Wait for the top shader bar to hit 100% before pressing inputs."
    } else {
        $lblKeys.Text = "In-Game Keys:  F9 = Perf Overlay   |   F10 = Settings Menu   |   F7 = First Person`r`nPre-compile: Wait for the top shader bar to hit 100% before pressing inputs."
    }

    # Top VIper Framework card state
    $hasUpd = ($script:viperLatestManifest -and $st.Installed -and $st.Version -and ((Compare-BcSemVer $script:viperLatestManifest.Version $st.Version) -gt 0))
    if (-not $st.Installed) {
        $lblViperVerBadge.Text = "Not Installed (Opt-In)"
        $lblViperVerBadge.ForeColor = $colMuted
        $lblViperStatus.Text = "Opt-in in-memory mod loader (github.com/viper-community/viper, GPL-3.0). Click 'Install VIper + F4 Trainer' for 1-click portable setup."
        $lblViperStatus.ForeColor = $colText
        $btnViperInstall.Text = "Install VIper + F4 Trainer"
        $btnViperInstall.BackColor = $colLaunch; $btnViperInstall.ForeColor = $colAccentFg; $btnViperInstall.FlatAppearance.BorderColor = $colLaunch
        $btnViperToggle.Text = "VIper: OFF"; $btnViperToggle.Enabled = $true
        $btnViperToggle.BackColor = $colBtnSec; $btnViperToggle.ForeColor = $colMuted; $btnViperToggle.FlatAppearance.BorderColor = $colBorder
    } else {
        $compatNote = if ($st.NeedsCompatEnv) { "auto compat: TLS_DIRECT=0, LARGE_PAGES=0" } else { "native ButterCreme compat" }
        if ($st.Enabled) {
            $lblViperVerBadge.Text = if ($hasUpd) { "v$($st.Version) -> v$($script:viperLatestManifest.Version) Update!" } else { "v$($st.Version) Active (ABI $($st.Abi))" }
            $lblViperVerBadge.ForeColor = if ($hasUpd) { $colOkFg } else { $colAccent }
            $totActiveV = $st.EnabledViperModCount + $st.EnabledViseModCount
            $lblViperStatus.Text = "VIper v$($st.Version) ENABLED inside .\viper\ ($totActiveV active mod(s) | $compatNote | F10 kept free)."
            $lblViperStatus.ForeColor = $colOkFg
            $btnViperToggle.Text = "VIper: ON"; $btnViperToggle.Enabled = $true
            $btnViperToggle.BackColor = $colOkBg; $btnViperToggle.ForeColor = $colOkFg; $btnViperToggle.FlatAppearance.BorderColor = $colOkFg
        } else {
            $lblViperVerBadge.Text = "v$($st.Version) Paused (OFF)"
            $lblViperVerBadge.ForeColor = $colWarnFg
            $lblViperStatus.Text = "VIper v$($st.Version) is installed in .\viper\ but paused (VIPER_OFF=1). Game launches with zero VIper overhead."
            $lblViperStatus.ForeColor = $colMuted
            $btnViperToggle.Text = "VIper: OFF"; $btnViperToggle.Enabled = $true
            $btnViperToggle.BackColor = $colBtnSec; $btnViperToggle.ForeColor = $colWarnFg; $btnViperToggle.FlatAppearance.BorderColor = $colWarnFg
        }
        if ($hasUpd) {
            $btnViperInstall.Text = "Update VIper (v$($script:viperLatestManifest.Version))"
            $btnViperInstall.BackColor = $colOkBg; $btnViperInstall.ForeColor = $colOkFg; $btnViperInstall.FlatAppearance.BorderColor = $colOkFg
        } else {
            $btnViperInstall.Text = "Reinstall / Check VIper"
            $btnViperInstall.BackColor = $colBtnSec; $btnViperInstall.ForeColor = $colText; $btnViperInstall.FlatAppearance.BorderColor = $colBorder
        }
    }

    # Privacy button (clear & unmistakable)
    if ($st.AllowTelemetry) {
        $btnViperPrivacy.Text = "Privacy: LOGGING ON [!]"
        $btnViperPrivacy.BackColor = $colWarnBg
        $btnViperPrivacy.ForeColor = $colWarnFg
        $btnViperPrivacy.FlatAppearance.BorderColor = $colWarnFg
    } else {
        $btnViperPrivacy.Text = "Privacy: OFFLINE (Safe)"
        $btnViperPrivacy.BackColor = $colOkBg
        $btnViperPrivacy.ForeColor = $colOkFg
        $btnViperPrivacy.FlatAppearance.BorderColor = $colOkFg
    }

    # Banner priority: (1) Mandatory VIper warning if orphan VIper mods exist, (2) Legacy %LOCALAPPDATA%\VIper import, (3) Calm portable note
    $btnViperBannerAct.Visible = $false
    $btnViperBannerAct.Tag = ""
    if ($st.OrphanViperMods) {
        $orphanTot = $st.EnabledViperModCount + $st.EnabledViseModCount
        $lblViperBanner.ForeColor = $colWarnFg
        $lblViperBanner.Text = "[!] $orphanTot VIper / VISE mod(s) are installed - VIper Framework is MANDATORY to load them!"
        $btnViperBannerAct.Text = if ($st.Installed) { "Enable VIper Now" } else { "Install & Enable VIper" }
        $btnViperBannerAct.Tag = if ($st.Installed) { "enable_viper" } else { "install_viper" }
        $btnViperBannerAct.BackColor = $colLaunch; $btnViperBannerAct.ForeColor = $colAccentFg; $btnViperBannerAct.FlatAppearance.BorderColor = $colLaunch
        $btnViperBannerAct.Visible = $true
    } elseif ($st.AnyEnabledUiHtml -and -not $st.AllowOverlayHost) {
        $lblViperBanner.ForeColor = $colWarnFg
        $lblViperBanner.Text = "[!] Mod(s) with visual .ui.html settings detected ($($st.UiHtmlMods -join ', ')) - VIper Mod Manager is required for their UI."
        $btnViperBannerAct.Text = "Open Manager Setup"
        $btnViperBannerAct.Tag = "open_manager_dlg"
        $btnViperBannerAct.BackColor = $colWarnBg; $btnViperBannerAct.ForeColor = $colWarnFg; $btnViperBannerAct.FlatAppearance.BorderColor = $colWarnFg
        $btnViperBannerAct.Visible = $true
    } elseif ($st.LegacyImport -and $st.LegacyImport.Available -and $st.ViperModCount -le 1) {
        $lblViperBanner.ForeColor = $colAccent
        $lblViperBanner.Text = "Found $($st.LegacyImport.ModCount) mod(s) in %LOCALAPPDATA%\VIper\mods - copy them into this portable launcher?"
        $btnViperBannerAct.Text = "Import Legacy Mods"
        $btnViperBannerAct.Tag = "import_legacy"
        $btnViperBannerAct.BackColor = $colBtnSec; $btnViperBannerAct.ForeColor = $colAccent; $btnViperBannerAct.FlatAppearance.BorderColor = $colAccent
        $btnViperBannerAct.Visible = $true
    } else {
        $lblViperBanner.ForeColor = $colMuted
        $lblViperBanner.Text = "All mods live strictly inside .\viper\ & .\mods\. Base game files are untouched; launcher updates preserve all mods."
    }

    # Sub-tab bar badges: VISE mini status + Opt-In Mod Manager button
    if ($st.ViseInstalled) {
        $vTag = if ($st.ViseVersion) { $st.ViseVersion } else { "ready" }
        $bootTxt = if ($st.ViseBootActive) { "$($st.EnabledViseModCount) active" } else { "idle" }
        $lblViseMiniBadge.Text = "VISE $vTag ($bootTxt)"
        $lblViseMiniBadge.ForeColor = if ($st.ViseBootActive) { $colAccent2 } else { $colMuted }
    } elseif ($script:viperStoreCache -and $script:viperStoreCache.Ok) {
        $lblViseMiniBadge.Text = "Catalog ready ($($script:viperStoreCache.Index.mods.Count))"
        $lblViseMiniBadge.ForeColor = $colOkFg
    } else {
        $lblViseMiniBadge.Text = "Ed25519 verified catalog"
        $lblViseMiniBadge.ForeColor = $colMuted
    }

    if ($st.AnyEnabledUiHtml -and -not $st.AllowOverlayHost) {
        $btnViperManagerDlg.Text = "VIper Mod Manager [Needed]..."
        $btnViperManagerDlg.BackColor = $colWarnBg
        $btnViperManagerDlg.ForeColor = $colWarnFg
        $btnViperManagerDlg.FlatAppearance.BorderColor = $colWarnFg
    } elseif ($st.HasManagerExe -and $st.AllowOverlayHost) {
        $btnViperManagerDlg.Text = "VIper Mod Manager (Ctrl+R ON)..."
        $btnViperManagerDlg.BackColor = $colOkBg
        $btnViperManagerDlg.ForeColor = $colOkFg
        $btnViperManagerDlg.FlatAppearance.BorderColor = $colOkFg
    } elseif ($st.HasManagerExe) {
        $mVer = if ($st.ManagerVersion) { " v$($st.ManagerVersion)" } else { "" }
        $btnViperManagerDlg.Text = "VIper Mod Manager$mVer..."
        $btnViperManagerDlg.BackColor = $colBtnSec
        $btnViperManagerDlg.ForeColor = $colAccent
        $btnViperManagerDlg.FlatAppearance.BorderColor = $colAccent
    } else {
        $btnViperManagerDlg.Text = "VIper Mod Manager (Opt-In)..."
        $btnViperManagerDlg.BackColor = $colBtnSec
        $btnViperManagerDlg.ForeColor = $colText
        $btnViperManagerDlg.FlatAppearance.BorderColor = $colBorder
    }

    # Populate Left List: VIper + VISE Mods
    Invoke-LockedRedraw $pnlViperModsList {
        $pnlViperModsList.Controls.Clear()
        $vMods = @(Get-InstalledViperMods $rootDir)
        $viseMods = if (Get-Command Get-InstalledViseMods -ErrorAction SilentlyContinue) { @(Get-InstalledViseMods $rootDir) } else { @() }
        if ($vMods.Count -eq 0 -and $viseMods.Count -eq 0) {
            $lblEmptyV = New-Object System.Windows.Forms.Label
            $lblEmptyV.UseMnemonic = $false
            $lblEmptyV.Text = "No VIper or VISE mods installed yet.`r`n`r`nClick 'Install VIper + F4 Trainer' above, open 'Browse Verified Store (140+)' to install verified mods, or drag & drop any .dll / .zip / .luau file here."
            $lblEmptyV.Font = $fontSmall
            $lblEmptyV.ForeColor = $colMuted
            $lblEmptyV.Location = New-Object System.Drawing.Point(16, 18)
            $lblEmptyV.Size = New-Object System.Drawing.Size(480, 76)
            $pnlViperModsList.Controls.Add($lblEmptyV)
        } else {
            $vy = 6
            foreach ($vm in $vMods) {
                $row = New-Object System.Windows.Forms.Panel
                $row.Location = New-Object System.Drawing.Point(6, $vy)
                $row.Size = New-Object System.Drawing.Size(492, 42)
                $row.BackColor = $colCard
                $row.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
                $pnlViperModsList.Controls.Add($row)

                $chkV = New-Object System.Windows.Forms.CheckBox
                $chkV.UseMnemonic = $false
                $chkV.Text = ""
                $chkV.Checked = [bool]$vm.Enabled
                $chkV.Tag = $vm.FileName
                $chkV.Location = New-Object System.Drawing.Point(10, 11)
                $chkV.Size = New-Object System.Drawing.Size(20, 20)
                $chkV.Add_Click({
                    param($s, $e)
                    if (Test-LarpProcessRunning) {
                        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before toggling mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        Refresh-ModsTabUi; return
                    }
                    try { Set-ViperModEnabled -RootDir $rootDir -FileName ([string]$s.Tag) -Enabled ([bool]$s.Checked) } catch {}
                    Refresh-ModsTabUi
                })
                $row.Controls.Add($chkV)

                $lblVn = New-Object System.Windows.Forms.Label
                $lblVn.UseMnemonic = $false; $lblVn.AutoEllipsis = $true
                $verSuffix = if ($vm.Version) { " v$($vm.Version)" } else { "" }
                $lblVn.Text = "$($vm.DisplayName)$verSuffix"
                $lblVn.Font = $fontBtn
                $lblVn.ForeColor = if ($vm.Enabled) { $colText } else { $colMuted }
                $lblVn.Location = New-Object System.Drawing.Point(34, 4)
                $lblVn.Size = New-Object System.Drawing.Size(316, 18)
                $row.Controls.Add($lblVn)

                $szMb = if ($vm.SizeBytes -ge 1MB) { "$([math]::Round($vm.SizeBytes / 1MB, 2)) MB" } else { "$([math]::Round($vm.SizeBytes / 1KB, 0)) KB" }
                $uiNote = if ($vm.HasUiHtml) { "  |  .ui.html UI" } else { "" }
                $lblVs = New-Object System.Windows.Forms.Label
                $lblVs.UseMnemonic = $false; $lblVs.AutoEllipsis = $true
                $lblVs.Text = "[$($vm.Role)] $($vm.FileName)  ($szMb)$uiNote"
                $lblVs.Font = $fontSmall
                $lblVs.ForeColor = if ($vm.Role -eq "Trainer") { $colAccent } elseif ($vm.HasUiHtml) { $colWarnFg } else { $colMuted }
                $lblVs.Location = New-Object System.Drawing.Point(34, 22)
                $lblVs.Size = New-Object System.Drawing.Size(316, 16)
                $row.Controls.Add($lblVs)

                if (-not [string]::IsNullOrWhiteSpace($vm.ConfigPath)) {
                    $btnCfg = New-Object System.Windows.Forms.Button
                    $btnCfg.UseMnemonic = $false; $btnCfg.Text = "Config"; $btnCfg.Font = $fontSmall
                    $btnCfg.Location = New-Object System.Drawing.Point(356, 8); $btnCfg.Size = New-Object System.Drawing.Size(58, 25)
                    $btnCfg.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnCfg.FlatAppearance.BorderColor = $colBorder
                    $btnCfg.BackColor = $colBtnSec; $btnCfg.ForeColor = $colText; $btnCfg.Cursor = [System.Windows.Forms.Cursors]::Hand
                    $btnCfg.Tag = $vm.ConfigPath
                    $btnCfg.Add_Click({ param($s, $e) try { Start-Process notepad.exe -ArgumentList "`"$($s.Tag)`"" } catch {} })
                    $row.Controls.Add($btnCfg)
                } elseif ($vm.HasUiHtml) {
                    $btnUi = New-Object System.Windows.Forms.Button
                    $btnUi.UseMnemonic = $false; $btnUi.Text = "Mod UI"; $btnUi.Font = $fontSmall
                    $btnUi.Location = New-Object System.Drawing.Point(356, 8); $btnUi.Size = New-Object System.Drawing.Size(58, 25)
                    $btnUi.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnUi.FlatAppearance.BorderColor = $colWarnFg
                    $btnUi.BackColor = $colWarnBg; $btnUi.ForeColor = $colWarnFg; $btnUi.Cursor = [System.Windows.Forms.Cursors]::Hand
                    $btnUi.Add_Click({ Show-ViperManagerDialog -OwnerForm $form })
                    $row.Controls.Add($btnUi)
                }

                if (-not $vm.IsFramework) {
                    $btnDel = New-Object System.Windows.Forms.Button
                    $btnDel.UseMnemonic = $false; $btnDel.Text = "Remove"; $btnDel.Font = $fontSmall
                    $btnDel.Location = New-Object System.Drawing.Point(420, 8); $btnDel.Size = New-Object System.Drawing.Size(64, 25)
                    $btnDel.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnDel.FlatAppearance.BorderColor = $colErrFg
                    $btnDel.BackColor = [System.Drawing.Color]::FromArgb(54, 24, 28); $btnDel.ForeColor = $colErrFg; $btnDel.Cursor = [System.Windows.Forms.Cursors]::Hand
                    $btnDel.Tag = $vm.FileName
                    $btnDel.Add_Click({
                        param($s, $e)
                        if (Test-LarpProcessRunning) {
                            [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before removing mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                            return
                        }
                        $fn = [string]$s.Tag
                        $q = [System.Windows.Forms.MessageBox]::Show($form, "Remove VIper mod '$fn'? (Your .toml config file will be kept.)", "Remove Mod", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                        if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                            try { Remove-ViperMod -RootDir $rootDir -FileName $fn -KeepConfig $true } catch {}
                            Refresh-ModsTabUi
                        }
                    })
                    $row.Controls.Add($btnDel)
                }
                $vy += 47
            }

            foreach ($im in $viseMods) {
                $rowI = New-Object System.Windows.Forms.Panel
                $rowI.Location = New-Object System.Drawing.Point(6, $vy)
                $rowI.Size = New-Object System.Drawing.Size(492, 42)
                $rowI.BackColor = $colCard
                $rowI.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
                $pnlViperModsList.Controls.Add($rowI)

                $chkI = New-Object System.Windows.Forms.CheckBox
                $chkI.UseMnemonic = $false; $chkI.Text = ""
                $chkI.Checked = [bool]$im.Enabled; $chkI.Tag = $im.Id
                $chkI.Location = New-Object System.Drawing.Point(10, 11); $chkI.Size = New-Object System.Drawing.Size(20, 20)
                $chkI.Add_Click({
                    param($s, $e)
                    if (Test-LarpProcessRunning) {
                        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before toggling VISE mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        Refresh-ModsTabUi; return
                    }
                    try { Set-ViseModEnabled -RootDir $rootDir -ModId ([string]$s.Tag) -Enabled ([bool]$s.Checked) } catch {}
                    Refresh-ModsTabUi
                })
                $rowI.Controls.Add($chkI)

                $lblIn = New-Object System.Windows.Forms.Label
                $lblIn.UseMnemonic = $false; $lblIn.AutoEllipsis = $true
                $iVer = if ($im.Version) { " v$($im.Version)" } else { "" }
                $lblIn.Text = "$($im.DisplayName)$iVer"
                $lblIn.Font = $fontBtn; $lblIn.ForeColor = if ($im.Enabled) { $colText } else { $colMuted }
                $lblIn.Location = New-Object System.Drawing.Point(34, 4); $lblIn.Size = New-Object System.Drawing.Size(376, 18)
                $rowI.Controls.Add($lblIn)

                $kindLabel = switch ($im.Kind) {
                    "asi"  { "VISE .asi" }
                    "luau" { "VISE .luau" }
                    "zip"  { "VISE VFS" }
                    default { if ($im.Kind) { $im.Kind } else { "VISE" } }
                }
                $lblIs = New-Object System.Windows.Forms.Label
                $lblIs.UseMnemonic = $false; $lblIs.AutoEllipsis = $true
                $lblIs.Text = "[$kindLabel] $($im.FileName)  (.\viper\vise\)"
                $lblIs.Font = $fontSmall; $lblIs.ForeColor = $colAccent2
                $lblIs.Location = New-Object System.Drawing.Point(34, 22); $lblIs.Size = New-Object System.Drawing.Size(376, 16)
                $rowI.Controls.Add($lblIs)

                $btnDelI = New-Object System.Windows.Forms.Button
                $btnDelI.UseMnemonic = $false; $btnDelI.Text = "Remove"; $btnDelI.Font = $fontSmall
                $btnDelI.Location = New-Object System.Drawing.Point(420, 8); $btnDelI.Size = New-Object System.Drawing.Size(64, 25)
                $btnDelI.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnDelI.FlatAppearance.BorderColor = $colErrFg
                $btnDelI.BackColor = [System.Drawing.Color]::FromArgb(54, 24, 28); $btnDelI.ForeColor = $colErrFg; $btnDelI.Cursor = [System.Windows.Forms.Cursors]::Hand
                $btnDelI.Tag = $im.Id
                $btnDelI.Add_Click({
                    param($s, $e)
                    if (Test-LarpProcessRunning) {
                        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before removing VISE mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        return
                    }
                    $mid = [string]$s.Tag
                    $q = [System.Windows.Forms.MessageBox]::Show($form, "Remove VISE mod '$mid' from .\viper\vise\?", "Remove VISE Mod", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                        try { Remove-ViseMod -RootDir $rootDir -ModId $mid } catch {}
                        Refresh-ModsTabUi
                    }
                })
                $rowI.Controls.Add($btnDelI)
                $vy += 47
            }
        }
    }

    # Populate Right List: MFG-Unlocker + Native Mods (.\mods\)
    Invoke-LockedRedraw $pnlNativeModsList {
        $pnlNativeModsList.Controls.Clear()
        $ny = 6

        # Synced MFG-Unlocker row (mirrors Tab 3 checkbox)
        $mfgRow = New-Object System.Windows.Forms.Panel
        $mfgRow.Location = New-Object System.Drawing.Point(6, $ny)
        $mfgRow.Size = New-Object System.Drawing.Size(386, 42)
        $mfgRow.BackColor = $colCard
        $mfgRow.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $pnlNativeModsList.Controls.Add($mfgRow)

        $chkMfgMod = New-Object System.Windows.Forms.CheckBox
        $chkMfgMod.UseMnemonic = $false; $chkMfgMod.Text = ""
        $chkMfgMod.Checked = $mfgOn; $chkMfgMod.Enabled = $hasMfgDll
        $chkMfgMod.Location = New-Object System.Drawing.Point(10, 11); $chkMfgMod.Size = New-Object System.Drawing.Size(20, 20)
        $chkMfgMod.Add_Click({
            param($s, $e)
            $val = [bool]$s.Checked
            $script:prefs.enableMfgUnlocker = $val
            if ($chkAdvMfg -and $chkAdvMfg.Checked -ne $val) { $chkAdvMfg.Checked = $val }
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            Update-VramBudgetUi
            Refresh-ModsTabUi
        })
        $mfgRow.Controls.Add($chkMfgMod)

        $lblMfgT = New-Object System.Windows.Forms.Label
        $lblMfgT.UseMnemonic = $false; $lblMfgT.Text = "MFG-Unlocker (RTX 30/40 Frame Gen)"
        $lblMfgT.Font = $fontBtn; $lblMfgT.ForeColor = if ($mfgOn) { $colText } else { $colMuted }
        $lblMfgT.Location = New-Object System.Drawing.Point(34, 4); $lblMfgT.Size = New-Object System.Drawing.Size(262, 18)
        $mfgRow.Controls.Add($lblMfgT)

        $lblMfgS = New-Object System.Windows.Forms.Label
        $lblMfgS.UseMnemonic = $false
        $lblMfgS.Text = if ($hasMfgDll) { "[Opt-In] bin\mfg\MFGUnlocker.dll (synced with Tab 3)" } else { "Not downloaded - use Tab 1 -> Download DLLs..." }
        $lblMfgS.Font = $fontSmall; $lblMfgS.ForeColor = $colMuted
        $lblMfgS.Location = New-Object System.Drawing.Point(34, 22); $lblMfgS.Size = New-Object System.Drawing.Size(344, 16)
        $mfgRow.Controls.Add($lblMfgS)
        $ny += 47

        $nMods = @(Get-InstalledNativeMods -RootDir $rootDir -BinDir $binDir)
        if ($nMods.Count -eq 0) {
            $lblEmptyN = New-Object System.Windows.Forms.Label
            $lblEmptyN.UseMnemonic = $false
            $lblEmptyN.Text = "No native .dll / .asi mods in .\mods\ yet.`r`nDrag & drop native ButterCreme mods here."
            $lblEmptyN.Font = $fontSmall; $lblEmptyN.ForeColor = $colMuted
            $lblEmptyN.Location = New-Object System.Drawing.Point(12, ($ny + 8)); $lblEmptyN.Size = New-Object System.Drawing.Size(374, 42)
            $pnlNativeModsList.Controls.Add($lblEmptyN)
        } else {
            foreach ($nm in $nMods) {
                $rowN = New-Object System.Windows.Forms.Panel
                $rowN.Location = New-Object System.Drawing.Point(6, $ny)
                $rowN.Size = New-Object System.Drawing.Size(386, 42)
                $rowN.BackColor = $colCard
                $rowN.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
                $pnlNativeModsList.Controls.Add($rowN)

                $chkN = New-Object System.Windows.Forms.CheckBox
                $chkN.UseMnemonic = $false; $chkN.Text = ""; $chkN.Checked = [bool]$nm.Enabled; $chkN.Tag = $nm.FileName
                $chkN.Location = New-Object System.Drawing.Point(10, 11); $chkN.Size = New-Object System.Drawing.Size(20, 20)
                $chkN.Add_Click({
                    param($s, $e)
                    if (Test-LarpProcessRunning) {
                        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before toggling mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        Refresh-ModsTabUi; return
                    }
                    try { Set-NativeModEnabled -RootDir $rootDir -FileName ([string]$s.Tag) -Enabled ([bool]$s.Checked) } catch {}
                    Refresh-ModsTabUi
                })
                $rowN.Controls.Add($chkN)

                $lblNn = New-Object System.Windows.Forms.Label
                $lblNn.UseMnemonic = $false; $lblNn.AutoEllipsis = $true
                $lblNn.Text = $nm.FileName
                $lblNn.Font = $fontBtn; $lblNn.ForeColor = if ($nm.Enabled) { $colText } else { $colMuted }
                $lblNn.Location = New-Object System.Drawing.Point(34, 4); $lblNn.Size = New-Object System.Drawing.Size(222, 18)
                $rowN.Controls.Add($lblNn)

                $nKb = [math]::Round($nm.SizeBytes / 1KB, 0)
                $lblNs = New-Object System.Windows.Forms.Label
                $lblNs.UseMnemonic = $false; $lblNs.Text = "[$($nm.Kind)] $nKb KB"
                $lblNs.Font = $fontSmall; $lblNs.ForeColor = $colMuted
                $lblNs.Location = New-Object System.Drawing.Point(34, 22); $lblNs.Size = New-Object System.Drawing.Size(222, 16)
                $rowN.Controls.Add($lblNs)

                $btnUp = New-Object System.Windows.Forms.Button
                $btnUp.UseMnemonic = $false; $btnUp.Text = "Up"; $btnUp.Font = $fontSmall; $btnUp.Enabled = [bool]$nm.Enabled
                $btnUp.Location = New-Object System.Drawing.Point(260, 8); $btnUp.Size = New-Object System.Drawing.Size(34, 25)
                $btnUp.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnUp.FlatAppearance.BorderColor = $colBorder
                $btnUp.BackColor = $colBtnSec; $btnUp.ForeColor = $colText; $btnUp.Tag = $nm.FileName
                $btnUp.Add_Click({ param($s, $e) Move-NativeModOrder -RootDir $rootDir -BinDir $binDir -FileName ([string]$s.Tag) -Delta -1; Refresh-ModsTabUi })
                $rowN.Controls.Add($btnUp)

                $btnDn = New-Object System.Windows.Forms.Button
                $btnDn.UseMnemonic = $false; $btnDn.Text = "Dn"; $btnDn.Font = $fontSmall; $btnDn.Enabled = [bool]$nm.Enabled
                $btnDn.Location = New-Object System.Drawing.Point(298, 8); $btnDn.Size = New-Object System.Drawing.Size(34, 25)
                $btnDn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnDn.FlatAppearance.BorderColor = $colBorder
                $btnDn.BackColor = $colBtnSec; $btnDn.ForeColor = $colText; $btnDn.Tag = $nm.FileName
                $btnDn.Add_Click({ param($s, $e) Move-NativeModOrder -RootDir $rootDir -BinDir $binDir -FileName ([string]$s.Tag) -Delta 1; Refresh-ModsTabUi })
                $rowN.Controls.Add($btnDn)

                $btnDelN = New-Object System.Windows.Forms.Button
                $btnDelN.UseMnemonic = $false; $btnDelN.Text = "Del"; $btnDelN.Font = $fontSmall
                $btnDelN.Location = New-Object System.Drawing.Point(336, 8); $btnDelN.Size = New-Object System.Drawing.Size(42, 25)
                $btnDelN.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnDelN.FlatAppearance.BorderColor = $colErrFg
                $btnDelN.BackColor = [System.Drawing.Color]::FromArgb(54, 24, 28); $btnDelN.ForeColor = $colErrFg; $btnDelN.Tag = $nm.FileName
                $btnDelN.Add_Click({
                    param($s, $e)
                    if (Test-LarpProcessRunning) {
                        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before removing mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        return
                    }
                    $fn = [string]$s.Tag
                    $q = [System.Windows.Forms.MessageBox]::Show($form, "Delete native mod '$fn' from .\mods\?", "Remove Native Mod", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                        try { Remove-NativeMod -RootDir $rootDir -FileName $fn } catch {}
                        Refresh-ModsTabUi
                    }
                })
                $rowN.Controls.Add($btnDelN)
                $ny += 47
            }
        }
    }

    if ($script:modsSubTab -eq "store" -and $script:viperStoreCache -and $script:viperStoreCache.Ok) {
        Render-ViperStoreList
    }
}

function Show-ViperManagerDialog {
    param(
        [System.Windows.Forms.Form]$OwnerForm = $null,
        [string]$CaptureTo = ""
    )
    if (-not (Get-Command Get-ViperFrameworkStatus -ErrorAction SilentlyContinue)) { return }
    $dlgM = New-Object System.Windows.Forms.Form
    $dlgM.Text = "VIper Mod Manager (Opt-In Contained Companion)"
    $dlgM.ClientSize = New-Object System.Drawing.Size(616, 488)
    $dlgM.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlgM.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlgM.MaximizeBox = $false; $dlgM.MinimizeBox = $false
    $dlgM.BackColor = $colBg; $dlgM.ForeColor = $colText
    if ($appIcon) { $dlgM.Icon = $appIcon }

    $lblH = New-Object System.Windows.Forms.Label
    $lblH.UseMnemonic = $false
    $lblH.Text = "VIPER MOD MANAGER (OPT-IN PORTABLE COMPANION)"
    $lblH.Font = $fontSecTitle; $lblH.ForeColor = $colAccent
    $lblH.Location = New-Object System.Drawing.Point(18, 14); $lblH.AutoSize = $true
    $dlgM.Controls.Add($lblH)

    $lblSubM = New-Object System.Windows.Forms.Label
    $lblSubM.UseMnemonic = $false
    $lblSubM.Text = "Official upstream companion from github.com/viper-community/viper-mod-manager (GPL-3.0, Ed25519 verified). Installed strictly inside .\viper\manager\."
    $lblSubM.Font = $fontSmall; $lblSubM.ForeColor = $colMuted
    $lblSubM.Location = New-Object System.Drawing.Point(18, 35); $lblSubM.Size = New-Object System.Drawing.Size(580, 32)
    $dlgM.Controls.Add($lblSubM)

    # Containment guarantees card
    $pnlGuard = New-Object System.Windows.Forms.Panel
    $pnlGuard.Location = New-Object System.Drawing.Point(18, 72)
    $pnlGuard.Size = New-Object System.Drawing.Size(580, 108)
    $pnlGuard.BackColor = $colCard; $pnlGuard.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlgM.Controls.Add($pnlGuard)

    $lblGH = New-Object System.Windows.Forms.Label
    $lblGH.UseMnemonic = $false; $lblGH.Text = "PORTABLE CONTAINMENT GUARANTEES"
    $lblGH.Font = $fontCardTag; $lblGH.ForeColor = $colOkFg
    $lblGH.Location = New-Object System.Drawing.Point(12, 8); $lblGH.AutoSize = $true
    $pnlGuard.Controls.Add($lblGH)

    $lblGB = New-Object System.Windows.Forms.Label
    $lblGB.UseMnemonic = $false
    $lblGB.Text = @(
        "- Never touches your GTA VI game files or %LOCALAPPDATA%\VIper."
        "- Pre-seeds share_saves = false (no HKCU\Environment edits) and overlay_hotkey = ""none"" (F10 stays free)."
        "- Inherits ButterCreme Privacy (VIPER_OFFLINE=1 and upload_logs = false whenever Privacy is ON)."
    ) -join "`r`n"
    $lblGB.Font = $fontSmall; $lblGB.ForeColor = $colText
    $lblGB.Location = New-Object System.Drawing.Point(12, 28); $lblGB.Size = New-Object System.Drawing.Size(556, 72)
    $pnlGuard.Controls.Add($lblGB)

    # Mandatory-when-needed card
    $stInit = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
    $pnlNeed = New-Object System.Windows.Forms.Panel
    $pnlNeed.Location = New-Object System.Drawing.Point(18, 188)
    $pnlNeed.Size = New-Object System.Drawing.Size(580, 86)
    $pnlNeed.BackColor = if ($stInit.AnyEnabledUiHtml) { $colWarnBg } else { $colCard }
    $pnlNeed.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlgM.Controls.Add($pnlNeed)

    $lblNH = New-Object System.Windows.Forms.Label
    $lblNH.UseMnemonic = $false
    $lblNH.Text = if ($stInit.AnyEnabledUiHtml) { "[!] MANDATORY FOR YOUR INSTALLED .UI.HTML MOD(S)" } else { "WHEN IS THIS PROCESS MANDATORY?" }
    $lblNH.Font = $fontCardTag; $lblNH.ForeColor = if ($stInit.AnyEnabledUiHtml) { $colWarnFg } else { $colAccent }
    $lblNH.Location = New-Object System.Drawing.Point(12, 8); $lblNH.AutoSize = $true
    $pnlNeed.Controls.Add($lblNH)

    $uiListLine = if ($stInit.AnyEnabledUiHtml) {
        "Detected .ui.html mod(s): " + ($stInit.UiHtmlMods -join ", ") + " - install this companion to configure them."
    } else {
        "Only required if a mod ships a visual .ui.html config UI or if you want the in-game Ctrl+R hot-reload overlay."
    }
    $lblNB = New-Object System.Windows.Forms.Label
    $lblNB.UseMnemonic = $false
    $lblNB.Text = "Standard VIper .dll mods, the F4 Trainer, and VISE mods work cleanly WITHOUT this extra process.`r`n$uiListLine"
    $lblNB.Font = $fontSmall; $lblNB.ForeColor = $colText
    $lblNB.Location = New-Object System.Drawing.Point(12, 28); $lblNB.Size = New-Object System.Drawing.Size(556, 50)
    $pnlNeed.Controls.Add($lblNB)

    # Controls card
    $pnlMgrCtrl = New-Object System.Windows.Forms.Panel
    $pnlMgrCtrl.Location = New-Object System.Drawing.Point(18, 282)
    $pnlMgrCtrl.Size = New-Object System.Drawing.Size(580, 144)
    $pnlMgrCtrl.BackColor = $colCard; $pnlMgrCtrl.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlgM.Controls.Add($pnlMgrCtrl)

    $lblMgrStat = New-Object System.Windows.Forms.Label
    $lblMgrStat.UseMnemonic = $false; $lblMgrStat.AutoEllipsis = $true
    $lblMgrStat.Font = $fontBtn; $lblMgrStat.ForeColor = $colText
    $lblMgrStat.Location = New-Object System.Drawing.Point(12, 10); $lblMgrStat.Size = New-Object System.Drawing.Size(556, 20)
    $pnlMgrCtrl.Controls.Add($lblMgrStat)

    $btnMgrInstall = New-Object System.Windows.Forms.Button
    $btnMgrInstall.UseMnemonic = $false; $btnMgrInstall.Font = $fontBtn
    $btnMgrInstall.Location = New-Object System.Drawing.Point(12, 38); $btnMgrInstall.Size = New-Object System.Drawing.Size(242, 32)
    $btnMgrInstall.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnMgrInstall.FlatAppearance.BorderColor = $colLaunch; $btnMgrInstall.BackColor = $colLaunch; $btnMgrInstall.ForeColor = $colAccentFg
    $btnMgrInstall.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlMgrCtrl.Controls.Add($btnMgrInstall)

    $btnMgrLaunch = New-Object System.Windows.Forms.Button
    $btnMgrLaunch.UseMnemonic = $false; $btnMgrLaunch.Text = "Open VIper Mod Manager"; $btnMgrLaunch.Font = $fontSmall
    $btnMgrLaunch.Location = New-Object System.Drawing.Point(262, 38); $btnMgrLaunch.Size = New-Object System.Drawing.Size(192, 32)
    $btnMgrLaunch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnMgrLaunch.FlatAppearance.BorderColor = $colBorder; $btnMgrLaunch.BackColor = $colBtnSec; $btnMgrLaunch.ForeColor = $colMuted
    $btnMgrLaunch.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlMgrCtrl.Controls.Add($btnMgrLaunch)

    $btnMgrRemove = New-Object System.Windows.Forms.Button
    $btnMgrRemove.UseMnemonic = $false; $btnMgrRemove.Text = "Uninstall"; $btnMgrRemove.Font = $fontSmall
    $btnMgrRemove.Location = New-Object System.Drawing.Point(462, 38); $btnMgrRemove.Size = New-Object System.Drawing.Size(106, 32)
    $btnMgrRemove.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnMgrRemove.FlatAppearance.BorderColor = $colBorder; $btnMgrRemove.BackColor = $colBtnSec; $btnMgrRemove.ForeColor = $colMuted
    $btnMgrRemove.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pnlMgrCtrl.Controls.Add($btnMgrRemove)

    $chkMgrOverlay = New-Object System.Windows.Forms.CheckBox
    $chkMgrOverlay.UseMnemonic = $false
    $chkMgrOverlay.Text = "Allow in-game Ctrl+R live overlay host (writes .\viper\mod-manager.txt - OFF by default)"
    $chkMgrOverlay.Font = $fontSmall; $chkMgrOverlay.ForeColor = $colMuted
    $chkMgrOverlay.Location = New-Object System.Drawing.Point(14, 82); $chkMgrOverlay.Size = New-Object System.Drawing.Size(554, 22)
    $pnlMgrCtrl.Controls.Add($chkMgrOverlay)

    $lblMgrNote = New-Object System.Windows.Forms.Label
    $lblMgrNote.UseMnemonic = $false; $lblMgrNote.AutoEllipsis = $true
    $lblMgrNote.Text = "Ed25519 signature verified against pinned VIper release key before saving viper-mod-manager.exe."
    $lblMgrNote.Font = $fontSmall; $lblMgrNote.ForeColor = $colMuted
    $lblMgrNote.Location = New-Object System.Drawing.Point(12, 112); $lblMgrNote.Size = New-Object System.Drawing.Size(556, 20)
    $pnlMgrCtrl.Controls.Add($lblMgrNote)

    $syncMgrUi = {
        $stM = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        if ($stM.HasManagerExe) {
            $mv = if ($stM.ManagerVersion) { "v$($stM.ManagerVersion)" } else { "installed" }
            $ov = if ($stM.AllowOverlayHost) { "ON" } else { "OFF" }
            $lblMgrStat.Text = "Status: Installed ($mv) in .\viper\manager\  |  Ctrl+R Overlay Host: $ov"
            $lblMgrStat.ForeColor = $colOkFg
            $btnMgrInstall.Text = "Update / Reinstall Manager"
            $btnMgrInstall.BackColor = $colBtnSec; $btnMgrInstall.ForeColor = $colText; $btnMgrInstall.FlatAppearance.BorderColor = $colBorder
            $btnMgrLaunch.ForeColor = $colText; $btnMgrLaunch.FlatAppearance.BorderColor = $colAccent
            $btnMgrRemove.ForeColor = $colErrFg; $btnMgrRemove.BackColor = [System.Drawing.Color]::FromArgb(54, 24, 28); $btnMgrRemove.FlatAppearance.BorderColor = $colErrFg
            $chkMgrOverlay.ForeColor = $colText
            $chkMgrOverlay.Checked = [bool]$stM.AllowOverlayHost
        } else {
            $lblMgrStat.Text = "Status: Not Installed (Opt-In)  |  Ctrl+R Overlay Host: OFF"
            $lblMgrStat.ForeColor = $colMuted
            $btnMgrInstall.Text = "Install Manager (~14.7 MB)"
            $btnMgrInstall.BackColor = $colLaunch; $btnMgrInstall.ForeColor = $colAccentFg; $btnMgrInstall.FlatAppearance.BorderColor = $colLaunch
            $btnMgrLaunch.ForeColor = $colMuted; $btnMgrLaunch.FlatAppearance.BorderColor = $colBorder
            $btnMgrRemove.ForeColor = $colMuted; $btnMgrRemove.BackColor = $colBtnSec; $btnMgrRemove.FlatAppearance.BorderColor = $colBorder
            $chkMgrOverlay.ForeColor = $colMuted
            $chkMgrOverlay.Checked = $false
        }
    }
    & $syncMgrUi

    $btnMgrInstall.Add_Click({
        $btnMgrInstall.Enabled = $false
        $lblMgrNote.ForeColor = $colAccent
        $lblMgrNote.Text = "Starting Ed25519-verified download..."
        [System.Windows.Forms.Application]::DoEvents()
        try {
            $resM = Install-ContainedViperManager -RootDir $rootDir -BinDir $binDir -OnProgress {
                param([string]$msgM, [int]$pctM)
                $lblMgrNote.Text = "[$pctM%] $msgM"
                [System.Windows.Forms.Application]::DoEvents()
            }
            $lblMgrNote.ForeColor = $colOkFg
            $lblMgrNote.Text = "Installed contained VIper Mod Manager v$($resM.Version) into .\viper\manager\."
        } catch {
            $lblMgrNote.ForeColor = $colErrFg
            $lblMgrNote.Text = "Install failed: $($_.Exception.Message)"
            [System.Windows.Forms.MessageBox]::Show($dlgM, "Could not install VIper Mod Manager:`r`n`r`n$($_.Exception.Message)", "Install Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        } finally {
            $btnMgrInstall.Enabled = $true
            & $syncMgrUi
            Refresh-ModsTabUi
        }
    })

    $btnMgrLaunch.Add_Click({
        $stCur = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        if (-not $stCur.HasManagerExe) {
            $lblMgrNote.ForeColor = $colWarnFg
            $lblMgrNote.Text = "Install the Contained Manager first (click the Gold button to the left)."
            return
        }
        try {
            [void](Start-ContainedViperManager -RootDir $rootDir -BinDir $binDir)
            $lblMgrNote.ForeColor = $colOkFg
            $lblMgrNote.Text = "Launched VIper Mod Manager with portable VIPER_HOME=.\viper."
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dlgM, $_.Exception.Message, "Launch Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
    })

    $btnMgrRemove.Add_Click({
        $stCur = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        if (-not $stCur.HasManagerExe) {
            $lblMgrNote.ForeColor = $colMuted
            $lblMgrNote.Text = "Contained VIper Mod Manager is not installed."
            return
        }
        $q = [System.Windows.Forms.MessageBox]::Show($dlgM, "Uninstall contained VIper Mod Manager (.\viper\manager\) and disable Ctrl+R overlay host?`r`n`r`nAll your installed mods and settings in .\viper\mods\ will remain untouched.", "Uninstall Contained Mod Manager", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($q -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        try {
            [void](Remove-ContainedViperManager -RootDir $rootDir -BinDir $binDir)
            $lblMgrNote.ForeColor = $colMuted
            $lblMgrNote.Text = "Removed .\viper\manager\ and disabled .\viper\mod-manager.txt. Mods untouched."
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dlgM, $_.Exception.Message, "Uninstall Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
        & $syncMgrUi
        Refresh-ModsTabUi
    })

    $chkMgrOverlay.Add_Click({
        $stCur = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        if (-not $stCur.HasManagerExe) {
            $chkMgrOverlay.Checked = $false
            $lblMgrNote.ForeColor = $colWarnFg
            $lblMgrNote.Text = "Install the Contained Manager first before enabling the Ctrl+R live overlay host."
            return
        }
        try {
            [void](Set-ViperOverlayHostEnabled -RootDir $rootDir -BinDir $binDir -Enabled ([bool]$chkMgrOverlay.Checked))
            $lblMgrNote.ForeColor = $colOkFg
            $lblMgrNote.Text = if ($chkMgrOverlay.Checked) { "Enabled .\viper\mod-manager.txt (Ctrl+R live overlay host active)." } else { "Removed .\viper\mod-manager.txt (Ctrl+R overlay host OFF)." }
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dlgM, $_.Exception.Message, "Overlay Host", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
        & $syncMgrUi
        Refresh-ModsTabUi
    })

    $btnMgrVisitSite = New-Object System.Windows.Forms.Button
    $btnMgrVisitSite.UseMnemonic = $false; $btnMgrVisitSite.Text = "Powered by viper-mods.com"; $btnMgrVisitSite.Font = $fontSmall
    $btnMgrVisitSite.Location = New-Object System.Drawing.Point(18, 438); $btnMgrVisitSite.Size = New-Object System.Drawing.Size(218, 34)
    $btnMgrVisitSite.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnMgrVisitSite.FlatAppearance.BorderColor = $colAccent2
    $btnMgrVisitSite.BackColor = $colBtnSec; $btnMgrVisitSite.ForeColor = $colAccent; $btnMgrVisitSite.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnMgrVisitSite.Add_Click({ Open-ViperCreditsSite })
    $dlgM.Controls.Add($btnMgrVisitSite)

    $btnCloseM = New-Object System.Windows.Forms.Button
    $btnCloseM.UseMnemonic = $false; $btnCloseM.Text = "Close"; $btnCloseM.Font = $fontBtn
    $btnCloseM.Location = New-Object System.Drawing.Point(488, 438); $btnCloseM.Size = New-Object System.Drawing.Size(110, 34)
    $btnCloseM.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnCloseM.FlatAppearance.BorderColor = $colBorder
    $btnCloseM.BackColor = $colBtnSec; $btnCloseM.ForeColor = $colText; $btnCloseM.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCloseM.Add_Click({ $dlgM.Close() })
    $dlgM.Controls.Add($btnCloseM)
    $dlgM.CancelButton = $btnCloseM

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $dlgM.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($dlgM.Width, $dlgM.Height)
            $dlgM.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlgM.Width, $dlgM.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $dlgM.Close()
        })
    }
    [void]$dlgM.ShowDialog($OwnerForm)
    $dlgM.Dispose()
}

function Select-ModsSubTab([string]$SubTab) {
    $script:modsSubTab = if ($SubTab -eq "store") { "store" } else { "installed" }
    $isStore = ($script:modsSubTab -eq "store")
    $pnlViperModsCard.Visible = (-not $isStore)
    $pnlNativeModsCard.Visible = (-not $isStore)
    $pnlModsStoreView.Visible = $isStore

    if ($isStore) {
        $btnModsSubStore.BackColor = $colAccent; $btnModsSubStore.ForeColor = $colAccentFg; $btnModsSubStore.FlatAppearance.BorderColor = $colAccent
        $btnModsSubInstalled.BackColor = $colBtnSec; $btnModsSubInstalled.ForeColor = $colText; $btnModsSubInstalled.FlatAppearance.BorderColor = $colBorder
        if (-not $script:viperStoreCache -or -not $script:viperStoreCache.Ok) {
            Invoke-LoadViperStoreUi
        } else {
            Render-ViperStoreList
        }
    } else {
        $btnModsSubInstalled.BackColor = $colAccent; $btnModsSubInstalled.ForeColor = $colAccentFg; $btnModsSubInstalled.FlatAppearance.BorderColor = $colAccent
        $btnModsSubStore.BackColor = $colBtnSec; $btnModsSubStore.ForeColor = $colText; $btnModsSubStore.FlatAppearance.BorderColor = $colBorder
        Refresh-ModsTabUi
    }
}

function Invoke-LoadViperStoreUi([switch]$ForceRefresh) {
    if (-not (Get-Command Get-VerifiedViperStoreIndex -ErrorAction SilentlyContinue)) { return }
    $btnStoreRefresh.Enabled = $false
    $lblStoreSigStatus.ForeColor = $colAccent
    $lblStoreSigStatus.Text = "Verifying Ed25519 signature on VIper store-v1.toml..."
    $lblStoreStatus.ForeColor = $colMuted
    $lblStoreStatus.Text = "Fetching signed catalog from github.com/viper-community/viper..."
    [System.Windows.Forms.Application]::DoEvents()
    try {
        $res = Get-VerifiedViperStoreIndex -RootDir $rootDir -BinDir $binDir -ForceRefresh:$ForceRefresh
        $script:viperStoreCache = $res
        if ($res.Ok) {
            $viperCnt = @($res.Index.mods | Where-Object { $_.framework -ne "vise" }).Count
            $viseCnt = @($res.Index.mods | Where-Object { $_.framework -eq "vise" }).Count
            $btnModsSubStore.Text = "Browse Verified Store ($($res.Index.mods.Count))"
            $srcTag = if ($res.FromCache) { "cached" } else { $res.Source }
            $lblStoreSigStatus.ForeColor = $colOkFg
            $lblStoreSigStatus.Text = "[Ed25519 Verified] $viperCnt VIper + $viseCnt VISE  |  #$($res.Index.serial)"
            if ($res.RevokedFound -and $res.RevokedFound.Count -gt 0) {
                $lblStoreStatus.ForeColor = $colErrFg
                $lblStoreStatus.Text = "[!] Revoked mod(s) auto-disabled for safety: " + ($res.RevokedFound -join ", ")
            } elseif ($res.Replacements -and $res.Replacements.Count -gt 0) {
                $repMsgs = @($res.Replacements | ForEach-Object { "$($_.OldName) -> $($_.ReplacedBy)" })
                $lblStoreStatus.ForeColor = $colWarnFg
                $lblStoreStatus.Text = "Notice: Superseded mod(s) detected: " + ($repMsgs -join "; ")
            } else {
                $lblStoreStatus.ForeColor = $colMuted
                $lblStoreStatus.Text = "Loaded verified index ($srcTag). All downloads are SHA-256 + PE verified before install."
            }
            $script:viperStorePageLimit = 40
            Render-ViperStoreList
            Refresh-ModsTabUi
        } else {
            $lblStoreSigStatus.ForeColor = $colErrFg
            $lblStoreSigStatus.Text = "Store verification failed"
            $lblStoreStatus.ForeColor = $colErrFg
            $lblStoreStatus.Text = "Error: $($res.Error)"
            Invoke-LockedRedraw $pnlStoreList {
                $pnlStoreList.Controls.Clear()
                $le = New-Object System.Windows.Forms.Label
                $le.UseMnemonic = $false
                $le.Text = "Could not load the Ed25519-signed VIper Store index.`r`n`r`n$($res.Error)`r`n`r`nClick 'Refresh' to retry."
                $le.Font = $fontSmall; $le.ForeColor = $colWarnFg
                $le.Location = New-Object System.Drawing.Point(16, 18); $le.Size = New-Object System.Drawing.Size(920, 96)
                $pnlStoreList.Controls.Add($le)
            }
        }
    } finally {
        $btnStoreRefresh.Enabled = $true
    }
}

function Invoke-InstallStoreModUi([object]$ModEntry) {
    if (-not $ModEntry) { return }
    if (Test-LarpProcessRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe / larp-diag.exe before installing store mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $st = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
    if (-not $st.StoreConsentSeen) {
        $cMsg = "Community mods in the VIper Store are built by third-party authors and verified by VIper's Ed25519-signed manifest (SHA-256 checked before install).`r`n`r`n" +
                "- Mods install 100% portably inside .\viper\ (your GTA VI game folder is never modified).`r`n" +
                "- If a mod causes a crash, toggle it off on Tab 4 or use 'Retry Without Mods' in the crash dialog.`r`n`r`nContinue installing '$($ModEntry.name)'?"
        $ansC = [System.Windows.Forms.MessageBox]::Show($form, $cMsg, "Install Verified Community Mod", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Information)
        if ($ansC -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        Set-ViperStoreConsentSeen $rootDir
    }
    if ($ModEntry.framework -eq "vise" -and -not $st.ViseInstalled) {
        $vMsg = "'$($ModEntry.name)' is a VISE mod ($($ModEntry.file)).`r`n`r`n" +
                "ButterCreme will automatically download & SHA-256 verify the official VISE runtime (~12.7 MB from github.com/letilav0/VISE) into .\viper\vise\ (never touching your game folder).`r`n`r`nInstall VISE runtime + '$($ModEntry.name)' now?"
        $ansV = [System.Windows.Forms.MessageBox]::Show($form, $vMsg, "Install VISE Runtime + Mod", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($ansV -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    }

    $lblStoreStatus.ForeColor = $colAccent
    $lblStoreStatus.Text = "Preparing to install $($ModEntry.name) v$($ModEntry.version)..."
    [System.Windows.Forms.Application]::DoEvents()
    try {
        [void](Install-ViperStoreMod -RootDir $rootDir -BinDir $binDir -ModEntry $ModEntry -OnProgress {
            param([string]$sMsg, [int]$pct)
            $lblStoreStatus.Text = "[$pct%] $sMsg"
            [System.Windows.Forms.Application]::DoEvents()
        })
        $lblStoreStatus.ForeColor = $colOkFg
        $lblStoreStatus.Text = "Installed $($ModEntry.name) v$($ModEntry.version) cleanly into .\viper\."

        $stNow = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
        if (-not $stNow.Installed) {
            $q = [System.Windows.Forms.MessageBox]::Show($form, "'$($ModEntry.name)' is installed, and VIper Framework is MANDATORY to load it in-game.`r`n`r`nInstall & enable VIper Framework now (1-click official download into .\viper\)?", "VIper Framework Required", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Information)
            if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                [void](Invoke-InstallOrUpdateViperUi -SilentConfirm)
            }
        } elseif (-not $stNow.Enabled) {
            $q = [System.Windows.Forms.MessageBox]::Show($form, "'$($ModEntry.name)' is installed, but VIper Framework is currently OFF.`r`n`r`nVIper Framework is mandatory to load this mod. Enable VIper Framework now?", "Enable VIper Framework?", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($q -eq [System.Windows.Forms.DialogResult]::Yes) {
                [void](Set-ViperFrameworkEnabled -RootDir $rootDir -BinDir $binDir -Enabled $true)
            }
        }
        Refresh-ModsTabUi
    } catch {
        $lblStoreStatus.ForeColor = $colErrFg
        $lblStoreStatus.Text = "Install failed: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show($form, "Could not install '$($ModEntry.name)':`r`n`r`n$($_.Exception.Message)", "Store Install Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
}

function Render-ViperStoreList {
    if (-not $script:viperStoreCache -or -not $script:viperStoreCache.Ok) { return }
    $idx = $script:viperStoreCache.Index
    $localViper = Read-ViperStoreLocalState $rootDir
    $localVise = Read-ViseStoreState $rootDir
    $instViperFiles = @{}
    foreach ($vm in @(Get-InstalledViperMods $rootDir)) { $instViperFiles[$vm.FileName.ToLowerInvariant()] = $vm }

    $q = if ($txtStoreSearch.Text) { $txtStoreSearch.Text.Trim().ToLowerInvariant() } else { "" }
    $flt = if ($script:viperStoreFilter) { $script:viperStoreFilter } else { "all" }

    $filtered = New-Object System.Collections.Generic.List[object]
    foreach ($m in $idx.mods) {
        $isVise = ($m.framework -eq "vise")
        $instVer = ""
        $isInst = $false
        if ($isVise) {
            if ($localVise.ContainsKey($m.id)) {
                $isInst = $true
                $instVer = [string]$localVise[$m.id].version
            }
        } else {
            if ($localViper.installed.ContainsKey($m.id)) {
                $isInst = $true
                $instVer = [string]$localViper.installed[$m.id].version
            } elseif ($m.file -and $instViperFiles.ContainsKey($m.file.ToLowerInvariant())) {
                $isInst = $true
                $instVer = [string]$instViperFiles[$m.file.ToLowerInvariant()].Version
            }
        }
        $hasUpd = $isInst -and $instVer -and $m.version -and ((Compare-BcSemVer $m.version $instVer) -gt 0)

        if ($flt -eq "viper" -and $isVise) { continue }
        if ($flt -eq "vise" -and -not $isVise) { continue }
        if ($flt -eq "installed" -and -not $isInst) { continue }

        if ($q) {
            $hay = ("$($m.name) $($m.id) $($m.author) $($m.description) $($m.file)").ToLowerInvariant()
            if (-not $hay.Contains($q)) { continue }
        }
        $filtered.Add([PSCustomObject]@{ Entry = $m; IsVise = $isVise; Installed = $isInst; InstalledVer = $instVer; HasUpdate = $hasUpd })
    }

    Invoke-LockedRedraw $pnlStoreList {
        $pnlStoreList.Controls.Clear()
        if ($filtered.Count -eq 0) {
            $l0 = New-Object System.Windows.Forms.Label
            $l0.UseMnemonic = $false
            $l0.Text = "No mods match your current search or filter."
            $l0.Font = $fontSmall; $l0.ForeColor = $colMuted
            $l0.Location = New-Object System.Drawing.Point(16, 18); $l0.Size = New-Object System.Drawing.Size(500, 24)
            $pnlStoreList.Controls.Add($l0)
            return
        }
        $showN = [Math]::Min($filtered.Count, $script:viperStorePageLimit)
        $sy = 6
        for ($si = 0; $si -lt $showN; $si++) {
            $rowItem = $filtered[$si]
            $me = $rowItem.Entry

            $card = New-Object System.Windows.Forms.Panel
            $card.Location = New-Object System.Drawing.Point(6, $sy)
            $card.Size = New-Object System.Drawing.Size(942, 64)
            $card.BackColor = $colCard
            $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
            $pnlStoreList.Controls.Add($card)

            $pill = New-Object System.Windows.Forms.Label
            $pill.UseMnemonic = $false
            $pill.Text = if ($rowItem.IsVise) { "VISE" } else { "VIPER" }
            $pill.Font = $fontCardTag
            $pill.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $pill.BackColor = if ($rowItem.IsVise) { $colAccent2 } else { $colAccent }
            $pill.ForeColor = $colAccentFg
            $pill.Location = New-Object System.Drawing.Point(10, 7)
            $pill.Size = New-Object System.Drawing.Size(48, 17)
            $card.Controls.Add($pill)

            $lblN = New-Object System.Windows.Forms.Label
            $lblN.UseMnemonic = $false; $lblN.AutoEllipsis = $true
            $lblN.Text = "$($me.name)  v$($me.version)"
            $lblN.Font = $fontBtn; $lblN.ForeColor = $colText
            $lblN.Location = New-Object System.Drawing.Point(66, 6); $lblN.Size = New-Object System.Drawing.Size(420, 19)
            $card.Controls.Add($lblN)

            $szTxt = if ($me.size -ge 1MB) { "$([math]::Round($me.size / 1MB, 1)) MB" } elseif ($me.size -gt 0) { "$([math]::Round($me.size / 1KB, 0)) KB" } else { "" }
            $metaParts = @()
            if ($me.author) { $metaParts += "by $($me.author)" }
            if ($me.license) { $metaParts += $me.license }
            if ($szTxt) { $metaParts += $szTxt }
            $lblMeta = New-Object System.Windows.Forms.Label
            $lblMeta.UseMnemonic = $false; $lblMeta.AutoEllipsis = $true
            $lblMeta.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
            $lblMeta.Text = ($metaParts -join "  |  ")
            $lblMeta.Font = $fontSmall; $lblMeta.ForeColor = $colMuted
            $lblMeta.Location = New-Object System.Drawing.Point(490, 7); $lblMeta.Size = New-Object System.Drawing.Size(244, 17)
            $card.Controls.Add($lblMeta)

            $lblDesc = New-Object System.Windows.Forms.Label
            $lblDesc.UseMnemonic = $false; $lblDesc.AutoEllipsis = $true
            $lblDesc.Text = if ($me.description) { $me.description } else { $me.file }
            $lblDesc.Font = $fontSmall; $lblDesc.ForeColor = $colMuted
            $lblDesc.Location = New-Object System.Drawing.Point(10, 28); $lblDesc.Size = New-Object System.Drawing.Size(724, 30)
            $card.Controls.Add($lblDesc)

            $btnAct = New-Object System.Windows.Forms.Button
            $btnAct.UseMnemonic = $false; $btnAct.Font = $fontSmall
            $btnAct.Location = New-Object System.Drawing.Point(746, 17); $btnAct.Size = New-Object System.Drawing.Size(112, 29)
            $btnAct.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnAct.Cursor = [System.Windows.Forms.Cursors]::Hand
            $btnAct.Tag = $rowItem
            if ($rowItem.HasUpdate) {
                $btnAct.Text = "Update v$($me.version)"
                $btnAct.BackColor = $colOkBg; $btnAct.ForeColor = $colOkFg; $btnAct.FlatAppearance.BorderColor = $colOkFg
                $btnAct.Add_Click({ param($s, $e) Invoke-InstallStoreModUi -ModEntry $s.Tag.Entry })
            } elseif ($rowItem.Installed) {
                $btnAct.Text = "Remove"
                $btnAct.BackColor = [System.Drawing.Color]::FromArgb(54, 24, 28); $btnAct.ForeColor = $colErrFg; $btnAct.FlatAppearance.BorderColor = $colErrFg
                $btnAct.Add_Click({
                    param($s, $e)
                    if (Test-LarpProcessRunning) {
                        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before removing mods.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
                        return
                    }
                    $ri = $s.Tag
                    $qRm = [System.Windows.Forms.MessageBox]::Show($form, "Remove '$($ri.Entry.name)'?", "Remove Mod", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
                    if ($qRm -ne [System.Windows.Forms.DialogResult]::Yes) { return }
                    try {
                        if ($ri.IsVise) { Remove-ViseMod -RootDir $rootDir -ModId $ri.Entry.id }
                        else { Remove-ViperMod -RootDir $rootDir -FileName $ri.Entry.file -KeepConfig $true }
                        $lblStoreStatus.ForeColor = $colMuted
                        $lblStoreStatus.Text = "Removed $($ri.Entry.name)."
                    } catch {}
                    Refresh-ModsTabUi
                })
            } else {
                $btnAct.Text = "Install"
                $btnAct.BackColor = $colLaunch; $btnAct.ForeColor = $colAccentFg; $btnAct.FlatAppearance.BorderColor = $colLaunch
                $btnAct.Add_Click({ param($s, $e) Invoke-InstallStoreModUi -ModEntry $s.Tag.Entry })
            }
            $card.Controls.Add($btnAct)

            if ($me.source -and $me.source.StartsWith("https://", [System.StringComparison]::OrdinalIgnoreCase)) {
                $btnSrc = New-Object System.Windows.Forms.Button
                $btnSrc.UseMnemonic = $false; $btnSrc.Text = "Source"; $btnSrc.Font = $fontSmall
                $btnSrc.Location = New-Object System.Drawing.Point(864, 17); $btnSrc.Size = New-Object System.Drawing.Size(66, 29)
                $btnSrc.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnSrc.FlatAppearance.BorderColor = $colBorder
                $btnSrc.BackColor = $colBtnSec; $btnSrc.ForeColor = $colText; $btnSrc.Cursor = [System.Windows.Forms.Cursors]::Hand
                $btnSrc.Tag = $me.source
                $btnSrc.Add_Click({ param($s, $e) try { Start-Process ([string]$s.Tag) } catch {} })
                $card.Controls.Add($btnSrc)
            }
            $sy += 69
        }

        if ($filtered.Count -gt $showN) {
            $btnMore = New-Object System.Windows.Forms.Button
            $btnMore.UseMnemonic = $false
            $btnMore.Text = "Show More Mods (showing $showN of $($filtered.Count))..."
            $btnMore.Font = $fontBtn
            $btnMore.Location = New-Object System.Drawing.Point(6, $sy)
            $btnMore.Size = New-Object System.Drawing.Size(942, 32)
            $btnMore.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $btnMore.FlatAppearance.BorderColor = $colAccent
            $btnMore.BackColor = $colBtnSec; $btnMore.ForeColor = $colAccent; $btnMore.Cursor = [System.Windows.Forms.Cursors]::Hand
            $btnMore.Add_Click({
                $script:viperStorePageLimit += 50
                Render-ViperStoreList
            })
            $pnlStoreList.Controls.Add($btnMore)
        }
    }
}

$btnViperInstall.Add_Click({ [void](Invoke-InstallOrUpdateViperUi) })
$btnViperToggle.Add_Click({
    if (-not (Get-Command Set-ViperFrameworkEnabled -ErrorAction SilentlyContinue)) { return }
    if (Test-LarpProcessRunning) {
        [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe before toggling VIper Framework.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $st = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
    try { [void](Set-ViperFrameworkEnabled -RootDir $rootDir -BinDir $binDir -Enabled (-not $st.Enabled)) } catch {
        [System.Windows.Forms.MessageBox]::Show($form, $_.Exception.Message, "VIper Toggle", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
    Refresh-ModsTabUi
})
$btnViperPrivacy.Add_Click({
    if (-not (Get-Command Set-ViperTelemetryAllowed -ErrorAction SilentlyContinue)) { return }
    $st = Get-ViperFrameworkStatus -RootDir $rootDir -BinDir $binDir
    if ($st.AllowTelemetry) {
        [void](Set-ViperTelemetryAllowed -RootDir $rootDir -BinDir $binDir -Allow $false)
        Refresh-ModsTabUi
    } else {
        $allow = Show-ViperPrivacyWarningDialog -OwnerForm $form
        if ($allow) {
            [void](Set-ViperTelemetryAllowed -RootDir $rootDir -BinDir $binDir -Allow $true)
            Refresh-ModsTabUi
        }
    }
})
$btnModAddFile.Add_Click({
    $ofd = New-Object System.Windows.Forms.OpenFileDialog
    $ofd.Title = "Select a Mod File (.zip, .dll, .asi, .luau)"
    $ofd.Filter = "Mod Files (*.zip;*.dll;*.asi;*.luau;*.exe)|*.zip;*.dll;*.asi;*.luau;*.exe|All Files (*.*)|*.*"
    $ofd.Multiselect = $true
    if ($ofd.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        Invoke-AddLocalModUi -Paths $ofd.FileNames
    }
    $ofd.Dispose()
})
$btnModEditToml.Add_Click({
    if (-not (Get-Command Ensure-ViperSafeDefaults -ErrorAction SilentlyContinue)) { return }
    Ensure-ViperSafeDefaults $rootDir
    $vp = Get-ViperPaths $rootDir
    try { Start-Process notepad.exe -ArgumentList "`"$($vp.ViperToml)`"" } catch {}
})
$btnModOpenDir.Add_Click({
    if (-not (Get-Command Get-ViperPaths -ErrorAction SilentlyContinue)) { return }
    $vp = Get-ViperPaths $rootDir
    $targetDir = if (Test-Path -LiteralPath $vp.ViperModsDir -PathType Container) { $vp.ViperModsDir } else {
        New-Item -ItemType Directory -Path $vp.NativeModsDir -Force | Out-Null
        $vp.NativeModsDir
    }
    Show-InExplorer -FolderPath $targetDir
})
$btnViperBannerAct.Add_Click({
    $act = [string]$btnViperBannerAct.Tag
    if ($act -eq "enable_viper") {
        try { [void](Set-ViperFrameworkEnabled -RootDir $rootDir -BinDir $binDir -Enabled $true) } catch {}
        Refresh-ModsTabUi
    } elseif ($act -eq "install_viper") {
        [void](Invoke-InstallOrUpdateViperUi -SilentConfirm)
    } elseif ($act -eq "import_legacy") {
        $imp = Import-LegacyViperMods $rootDir
        [System.Windows.Forms.MessageBox]::Show($form, "Imported $($imp.Copied) VIper mod(s) into .\viper\mods\ ($($imp.Skipped) already present). Original files in %LOCALAPPDATA%\VIper were left untouched.", "Import Complete", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        Refresh-ModsTabUi
    } elseif ($act -eq "open_manager_dlg") {
        Show-ViperManagerDialog -OwnerForm $form
    }
})

function Open-ViperCreditsSite {
    $siteUrl = "https://viper-mods.com"
    if (Get-Command Get-ViperKeyConfig -ErrorAction SilentlyContinue) {
        try {
            $kCfg = Get-ViperKeyConfig $binDir
            if ($kCfg -and $kCfg.mirrorBaseUrl -and ([string]$kCfg.mirrorBaseUrl).StartsWith("https://", [System.StringComparison]::OrdinalIgnoreCase)) {
                $siteUrl = ([string]$kCfg.mirrorBaseUrl).TrimEnd("/")
            }
        } catch {}
    }
    try { Start-Process $siteUrl } catch {}
}

$btnModsSubInstalled.Add_Click({ Select-ModsSubTab "installed" })
$btnModsSubStore.Add_Click({ Select-ModsSubTab "store" })
$btnViperSite.Add_Click({ Open-ViperCreditsSite })
$btnViperManagerDlg.Add_Click({ Show-ViperManagerDialog -OwnerForm $form })
$btnStoreRefresh.Add_Click({ Invoke-LoadViperStoreUi -ForceRefresh })
$txtStoreSearch.Add_TextChanged({
    $script:viperStorePageLimit = 40
    if ($script:viperStoreCache -and $script:viperStoreCache.Ok) { Render-ViperStoreList }
})
$storeFilterBtns = @($btnStoreFltAll, $btnStoreFltViper, $btnStoreFltVise, $btnStoreFltInst)
foreach ($fb in $storeFilterBtns) {
    $fb.Add_Click({
        param($s, $e)
        $script:viperStoreFilter = [string]$s.Tag
        $script:viperStorePageLimit = 40
        foreach ($b in $storeFilterBtns) {
            $active = ($b.Tag -eq $script:viperStoreFilter)
            if ($active) {
                $accentCol = if ($b.Tag -eq "vise") { $colAccent2 } else { $colAccent }
                $b.BackColor = $accentCol; $b.ForeColor = $colAccentFg; $b.FlatAppearance.BorderColor = $accentCol
            } else {
                $b.BackColor = $colBtnSec; $b.ForeColor = $colText; $b.FlatAppearance.BorderColor = $colBorder
            }
        }
        if ($script:viperStoreCache -and $script:viperStoreCache.Ok) { Render-ViperStoreList }
    })
}

$onModsDragEnter = {
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::Copy
    } else {
        $e.Effect = [System.Windows.Forms.DragDropEffects]::None
    }
}
$onModsDragDrop = {
    param($s, $e)
    try {
        $files = [string[]]$e.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop)
        if ($files -and $files.Count -gt 0) { Invoke-AddLocalModUi -Paths $files }
    } catch {}
}
foreach ($dropCtl in @($pnlViperModsCard, $pnlViperModsList, $pnlNativeModsCard, $pnlNativeModsList)) {
    $dropCtl.Add_DragEnter($onModsDragEnter)
    $dropCtl.Add_DragDrop($onModsDragDrop)
}

$btnImportTop.Add_Click({ Show-CarryOverDialog })
$btnSetupCarry.Add_Click({ Show-CarryOverDialog })
$btnMigImport.Add_Click({ Show-CarryOverDialog })
$btnMigSaves.Add_Click({ Show-SaveManagerDialog })
$btnOpenBinMain.Add_Click({
    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Start-Process explorer.exe -ArgumentList "`"$binDir`""
})
$btnOpenRoot.Add_Click({
    Start-Process explorer.exe -ArgumentList "`"$rootDir`""
})
$btnSysRefreshInline.Add_Click({
    $script:gpuInfo = Get-GpuSummary
    Update-NvidiaBadge
    Update-SystemBar -Reprobe
})

$syncBypassChecked = {
    param([bool]$Val)
    $script:prefs.bypassSetupTab = $Val
    if ($chkBypassSetup.Checked -ne $Val) { $chkBypassSetup.Checked = $Val }
    if ($chkAdvBypassSetup.Checked -ne $Val) { $chkAdvBypassSetup.Checked = $Val }
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
}
$chkBypassSetup.Add_Click({ & $syncBypassChecked $chkBypassSetup.Checked })
$chkAdvBypassSetup.Add_Click({ & $syncBypassChecked $chkAdvBypassSetup.Checked })

$syncAutoMinChecked = {
    param([bool]$Val)
    $script:prefs.autoMinimize = $Val
    if ($chkAutoMinPlay.Checked -ne $Val) { $chkAutoMinPlay.Checked = $Val }
    if ($chkAdvAutoMin.Checked -ne $Val) { $chkAdvAutoMin.Checked = $Val }
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
}
$chkAutoMinPlay.Add_Click({ & $syncAutoMinChecked $chkAutoMinPlay.Checked })
$chkAdvAutoMin.Add_Click({ & $syncAutoMinChecked $chkAdvAutoMin.Checked })

$chkAdvUltimate.Add_Click({
    $script:prefs.ultimateEdition = $chkAdvUltimate.Checked
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
})
$chkAdvViceCity.Add_Click({
    $script:prefs.viceCityPack = $chkAdvViceCity.Checked
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
})
$chkAdvWideHud.Add_Click({
    $script:prefs.ultrawideEdgeHud = $chkAdvWideHud.Checked
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
})
$chkAdvMfg.Add_Click({
    $script:prefs.enableMfgUnlocker = $chkAdvMfg.Checked
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    Update-VramBudgetUi
    if (Get-Command Refresh-ModsTabUi -ErrorAction SilentlyContinue) { Refresh-ModsTabUi }
})

# Wire live VRAM bar updates when user tweaks any Tab 3 In-Game setting or Preset Override
$onInGameSettingChanged = {
    if ($script:suppressVramEvents) { return }
    Update-VramBudgetUi
    if ($script:selectedPreset -ne "ingame") {
        $igGpu = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
        $igEst = Get-PresetVramEstimate -PresetId "ingame" -GpuVramGb $igGpu -SkipRecLookup
        $lblIniStatus.Text = "Pre-boot F10 est: ~$($igEst.TotalGb) GB" + $(if ($igGpu -gt 0) { " / $igGpu GB" } else { "" }) + " (click 'Save & Use In-Game Preset' to activate)"
        $lblIniStatus.ForeColor = if ($igEst.Severity -eq "over") { $colErrFg } elseif ($igEst.Severity -eq "warn") { $colWarnFg } else { $colOkFg }
    }
}
foreach ($igCtl in $script:inGameControls) {
    $igCtl.Combo.Add_SelectedIndexChanged($onInGameSettingChanged)
}

$onAdvOverrideChanged = {
    if ($script:suppressVramEvents) { return }
    Update-VramBudgetUi
}
$cmbAdvRes.Add_SelectedIndexChanged($onAdvOverrideChanged)
$cmbAdvMips.Add_SelectedIndexChanged($onAdvOverrideChanged)
$numAdvDraw.Add_ValueChanged($onAdvOverrideChanged)
$numAdvCrowd.Add_ValueChanged($onAdvOverrideChanged)
$numAdvTraffic.Add_ValueChanged($onAdvOverrideChanged)
$numAdvStream.Add_ValueChanged($onAdvOverrideChanged)

$picVramMeter.Add_Click({ Show-VramBreakdownDialog })
$btnVramTrim.Add_Click({
    if ($null -ne $script:vramTrimUndoState) {
        [void](Invoke-VramUndoTrim)
    } else {
        [void](Invoke-VramTrimToFit)
    }
})
$btnVramAction.Add_Click({
    Show-VramBreakdownDialog
})

$btnIniReload.Add_Click({
    $lblIniStatus.ForeColor = $colMuted
    Reload-InGameSettingsControls
    Update-VramBudgetUi
})
$btnSaveInGame.Add_Click({
    Save-InGameSettingsFromControls
    Update-VramBudgetUi
})
$btnSaveUseInGame.Add_Click({
    Save-InGameSettingsFromControls -SwitchToInGamePreset
    Update-VramBudgetUi
})
$btnResetInGame.Add_Click({
    $script:suppressVramEvents = $true
    try {
        foreach ($ctl in $script:inGameControls) {
            $idx = 0
            for ($i = 0; $i -lt $ctl.Combo.Items.Count; $i++) {
                if (([string]$ctl.Combo.Items[$i]).Equals($ctl.Default, [System.StringComparison]::OrdinalIgnoreCase)) { $idx = $i; break }
            }
            $ctl.Combo.SelectedIndex = $idx
        }
    } finally {
        $script:suppressVramEvents = $false
    }
    Update-VramBudgetUi
    $lblIniStatus.Text = "Reset fields to defaults (click 'Save In-Game Settings' to write to disk)."
    $lblIniStatus.ForeColor = $colWarnFg
})

$btnApplyAdvOv.Add_Click({
    $script:prefs.resolution = [string]$cmbAdvRes.SelectedItem
    $script:prefs.keptMipsMb = [string]$cmbAdvMips.SelectedItem
    $tIdx = if ($cmbAdvTheme.SelectedIndex -ge 0 -and $cmbAdvTheme.SelectedIndex -lt $script:advThemeKeys.Count) { $cmbAdvTheme.SelectedIndex } else { 0 }
    $script:prefs.overlayTheme = $script:advThemeKeys[$tIdx]
    $script:prefs.drawScale = [int]$numAdvDraw.Value
    $script:prefs.crowdDensity = [int]$numAdvCrowd.Value
    $script:prefs.trafficDensity = [int]$numAdvTraffic.Value
    $script:prefs.streamBudgetMb = [int]$numAdvStream.Value
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    Update-VramBudgetUi
    $lblAdvSaved.Text = "Saved at " + (Get-Date -Format "HH:mm:ss")
})
$btnResetAdvOv.Add_Click({
    $script:prefs.resolution = "default"
    $script:prefs.keptMipsMb = "auto"
    $script:prefs.overlayTheme = "buttercreme"
    $script:prefs.drawScale = 100
    $script:prefs.crowdDensity = 100
    $script:prefs.trafficDensity = 100
    $script:prefs.streamBudgetMb = 0
    Sync-AdvOverridesFromPrefs
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    Update-VramBudgetUi
    $lblAdvSaved.Text = "Reset to defaults!"
})

$btnAdvEditEnv.Add_Click({
    $ue = Join-Path $rootDir "user.env"
    if (-not (Test-Path -LiteralPath $ue -PathType Leaf)) {
        $tpl = @(
            "# ButterCreme update-safe custom environment overrides",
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
$btnAdvEngineSwitches.Add_Click({
    $es = $engineSwitchesFile
    if (Test-Path -LiteralPath $es -PathType Container) {
        [System.Windows.Forms.MessageBox]::Show($form, "Cannot open bin\engine-switches.txt because a folder with that name exists:`r`n$es", "Engine Switches", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    if (-not (Test-Path -LiteralPath $es -PathType Leaf)) {
        if (-not (Test-Path -LiteralPath $binDir -PathType Container)) {
            New-Item -ItemType Directory -Path $binDir -Force | Out-Null
        }
        $tpl = @(
            "# ButterCreme persistent engine switch overrides (bin\engine-switches.txt)",
            "# Survives launcher and game build updates. Applied across Play, Precompile,",
            "# GPU auto-pin, and Diagnostics modes.",
            "#",
            "# Syntax:",
            "#   KEY=VALUE   Set an environment variable (quotes optional for spaces or #)",
            "#   KEY=0       Disable a switch (overrides launcher/preset defaults)",
            "#   KEY=        Unset a launcher/preset default variable",
            "#   # comment   Full-line or inline (# after whitespace) comment",
            "#",
            "# Precedence (highest to lowest):",
            "#   1. root\user.ps1",
            "#   2. root\user.env",
            "#   3. Explicit process environment variables (excluding isolated preset vars)",
            "#   4. bin\engine-switches.txt  (this file)",
            "#   5. Launcher & preset defaults",
            "#",
            "# Examples (remove leading # to activate):",
            "# LARP_RT_TL_REFIT=0",
            "# LARP_PIPELINE_PRECOMPILE=0",
            "# LARP_DEDICATED_GPU=0        # Skip automatic High-Performance GPU pin",
            "# LARP_LAUNCHER_MINIMIZE=0    # Keep launcher visible while game runs",
            "# LARP_FAST_PLAY=0            # Disable Fast Mode even if selected",
            "# LARP_CARD_TIMES=0           # Disable GPU pass timing in Diagnostics mode"
        ) -join "`r`n"
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($es, $tpl + "`r`n", $utf8NoBom)
    }
    Start-Process notepad.exe -ArgumentList "`"$es`""
})
$btnAdvOpenIni.Add_Click({
    $iniDir = Join-Path $rootDir "data\7952987A"
    $iniFile = Join-Path $iniDir "settings.ini"
    if (-not (Test-Path -LiteralPath $iniFile -PathType Leaf)) {
        New-Item -ItemType Directory -Path $iniDir -Force | Out-Null
        [System.IO.File]::WriteAllText($iniFile, "[picture]`r`n", [System.Text.UTF8Encoding]::new($false))
    }
    Start-Process notepad.exe -ArgumentList "`"$iniFile`""
})
$btnAdvNvDx.Add_Click({
    $rec = $script:gpuInfo.RecHeapMb
    $ans = [System.Windows.Forms.MessageBox]::Show($form, "Apply NVIDIA Shader Heap ($rec MiB) AND isolated unlimited DXCache in .\cache\ (Admin UAC)?", "NVIDIA Profile + DXCache", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
        [void](Invoke-NvidiaHeapFix -TargetMb $rec -IsolateDxCache)
        Update-NvidiaBadge
        Update-SystemBar -Reprobe
    }
})
$btnAdvCarry.Add_Click({ Show-CarryOverDialog })
$btnAdvControls.Add_Click({
    if (Get-Command Show-ControlsEditorDialog -ErrorAction SilentlyContinue) {
        Show-ControlsEditorDialog -OwnerForm $form -RootDir $rootDir
    } else {
        [System.Windows.Forms.MessageBox]::Show($form, "Controls editor module (bin\controls-editor.ps1) is missing.", "Controls Editor", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
})
$btnAdvHdr.Add_Click({
    if (Get-Command Show-HdrCalibratorDialog -ErrorAction SilentlyContinue) {
        Show-HdrCalibratorDialog -OwnerForm $form -RootDir $rootDir -OnSaveHdr {
            param($hdrUpdates)
            try {
                Save-SettingsIniSections -PictureUpdates $hdrUpdates -UntestedUpdates @{}
                Reload-InGameSettingsControls
                Update-VramBudgetUi
            } catch {
                [System.Windows.Forms.MessageBox]::Show($form, "Could not save HDR settings: $($_.Exception.Message)", "HDR Save Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
            }
        }
    } else {
        [System.Windows.Forms.MessageBox]::Show($form, "HDR calibrator module (bin\hdrshots.ps1) is missing.", "HDR Calibrator", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
})
$btnAdvCachePick.Add_Click({
    $offerCacheMigration = {
        param([string]$FromDir, [string]$ToDir)
        if (-not (Test-Path -LiteralPath $FromDir -PathType Container)) { return }
        $fReal = Resolve-RealPath $FromDir
        $tReal = Resolve-RealPath $ToDir
        if ($fReal -ieq $tReal) { return }
        $hasEntries = @(Get-ChildItem -LiteralPath $FromDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne '.larp-copied' -and $_.Name -notmatch '\.lock$' } | Select-Object -First 1).Count -gt 0
        if (-not $hasEntries) { return }
        $mAns = [System.Windows.Forms.MessageBox]::Show($form, "Migrate existing shader & pipeline cache files from:`r`n$FromDir`r`nto:`r`n$ToDir`r`n`r`n(Uses junction-aware atomic move on the same drive, or staged copy across drives.)", "Migrate Shader Cache?", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($mAns -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        if (Test-LarpProcessRunning) {
            [System.Windows.Forms.MessageBox]::Show($form, "Close running larp.exe / larp-diag.exe before migrating the shader cache. The new cache folder preference has been saved.", "Game Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $migOut = @{}
        $migMsgs = @(Move-LegacyCache -From $FromDir -To $ToDir -Outcome $migOut | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($migMsgs.Count -gt 0) {
            $mIcon = if ($migOut.Failed -or $migOut.Refused) { [System.Windows.Forms.MessageBoxIcon]::Warning } else { [System.Windows.Forms.MessageBoxIcon]::Information }
            [System.Windows.Forms.MessageBox]::Show($form, ($migMsgs -join "`r`n"), "Shader Cache Migration", [System.Windows.Forms.MessageBoxButtons]::OK, $mIcon) | Out-Null
        }
    }
    $curCache = Get-ActiveCacheDir
    $isCustom = ($script:prefs.PSObject.Properties['cacheDir'] -and -not [string]::IsNullOrWhiteSpace($script:prefs.cacheDir))
    if ($isCustom) {
        $q = [System.Windows.Forms.MessageBox]::Show($form, "Current custom shader/pipeline cache folder:`r`n$curCache`r`n`r`nYes = Pick a different folder`r`nNo  = Reset back to default (.\cache\)`r`nCancel = Keep current", "Shader & Pipeline Cache Folder", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Question)
        if ($q -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
        if ($q -eq [System.Windows.Forms.DialogResult]::No) {
            $defaultCache = Join-Path $rootDir "cache"
            $script:prefs.cacheDir = ""
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            $lblAdvCacheInfo.Text = "Cache: .\cache\ (default)"
            & $offerCacheMigration $curCache $defaultCache
            return
        }
    }
    $fbdCache = New-Object System.Windows.Forms.FolderBrowserDialog
    $fbdCache.Description = "Select a fast SSD/NVMe folder for ButterCreme shader & DirectStorage caches (LARP_CACHE_DIR)"
    $fbdCache.ShowNewFolderButton = $true
    if (Test-Path -LiteralPath $curCache -PathType Container) { $fbdCache.SelectedPath = $curCache }
    if ($fbdCache.ShowDialog($form) -eq [System.Windows.Forms.DialogResult]::OK) {
        $sel = Normalize-FolderPath $fbdCache.SelectedPath
        if (-not (Test-SafeDataDir $sel)) {
            [System.Windows.Forms.MessageBox]::Show($form, "Please pick a dedicated subfolder (not a drive root, Windows folder, or bare user profile folder).", "Unsafe Cache Folder", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        } else {
            $script:prefs.cacheDir = $sel
            Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            $lblAdvCacheInfo.Text = "Cache: $sel"
            & $offerCacheMigration $curCache $sel
        }
    }
    $fbdCache.Dispose()
})
$btnAdvClearCache.Add_Click({
    Invoke-LauncherFixAction -ActionId "clear_cache" -OwnerForm $form
})

$btnLaunchDiag.Add_Click({
    $gNow = Update-GameFolderStatus
    if (-not $gNow.Valid) { Select-LauncherTab "setup"; [void]$btnBrowse.Focus(); return }
    if (-not (Confirm-PreLaunchGpuWarning -OwnerForm $form -GpuInfo $script:gpuInfo)) { return }
    if (-not (Confirm-PreLaunchGameChecks -OwnerForm $form -GamePath $gNow.Path)) { return }
    $dNow = Update-DllStatus
    if (-not $dNow.AllRequiredOk) { Select-LauncherTab "setup"; [void](Show-RuntimeDllsDialog -TriggeredByLaunch); return }
    if (-not (Confirm-DiagLaunchVersion -Owner $form -ActionVerb "Launch")) { return }
    Invoke-LaunchWithAutoMinimize -SelectedChannel "diag" -GamePath $gNow.Path -OverlayFlag $true
})

$btnSysCheck.Add_Click({ Show-SystemCheckDialog })
$btnSaves.Add_Click({ Show-SaveManagerDialog })
$btnFixLogs.Add_Click({ Show-FixProblemsDialog })
$btnLauncherUpd.Add_Click({ Show-LauncherUpdateDialog })
if ($script:advToolTip) {
    $script:advToolTip.SetToolTip($btnSupportUs, "Support ButterCreme development on Ko-fi ($($script:kofiSupportUrl))")
}
$btnSupportUs.Add_Click({
    try {
        Start-Process $script:kofiSupportUrl | Out-Null
    } catch {
        [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Open this link in your browser to support ButterCreme:`r`n`r`n$($script:kofiSupportUrl)",
            "Support Us on Ko-fi",
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }
})
$onOpenBuildsDialog = {
    Show-BuildsDialog
    Update-NvidiaBadge
    [void](Update-BuildStatus)
    Update-SystemBar -Reprobe
}
$btnGameUpd.Add_Click($onOpenBuildsDialog)
$btnVersions.Add_Click($onOpenBuildsDialog)
$btnDiag.Add_Click({ Show-DiagnosticsDialog })
$btnAdvanced.Add_Click({ Select-LauncherTab "advanced" -UserClicked })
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
        [System.Windows.Forms.MessageBox]::Show($form, "Select your GTA VI game files folder in Step 2 first.", "Game Folder Required", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        return
    }
    $preMsg = "Precompile shaders offline using larp precompile --used-only --progress?`r`n`r`nYes = Fast warm (drawn graphics + all compute pipelines, recommended)`r`nNo  = Full warm (all recorded pipelines)`r`nCancel = Abort"
    if ((Get-EffectiveEngineSwitchValue -Key "LARP_PIPELINE_PRECOMPILE") -eq "0") {
        $preMsg += "`r`n`r`nNote: LARP_PIPELINE_PRECOMPILE=0 is active (via process env or bin\engine-switches.txt) and will be passed to the precompiler."
    }
    $ans = [System.Windows.Forms.MessageBox]::Show($form, $preMsg, "Offline Shader Precompilation", [System.Windows.Forms.MessageBoxButtons]::YesNoCancel, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
    [void](Invoke-PrecompileShaders -SelectedGameDir $gNow.Path -AllPipelines:($ans -eq [System.Windows.Forms.DialogResult]::No) -OwnerForm $form)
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

$onNvFixClick = {
    if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf) -and -not (Test-Path -LiteralPath $larpDiagExe -PathType Leaf)) {
        [System.Windows.Forms.MessageBox]::Show($form, "Please download the Normal Game Build in Setup (Step 1) first before running the NVIDIA Shader Heap tool.", "Download Build First", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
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
}
$btnNvFix.Add_Click($onNvFixClick)
$btnSysNvQuick.Add_Click($onNvFixClick)
$btnPerfBoostsPlay.Add_Click({
    Show-SystemCheckDialog -FocusBoosts
})

function Test-ButterCremeDesktopShortcutExists {
    try {
        $desktop = [Environment]::GetFolderPath("Desktop")
        if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) { return $false }
        if (Test-Path -LiteralPath (Join-Path $desktop "ButterCreme Launcher.lnk") -PathType Leaf) { return $true }
        if (Test-Path -LiteralPath (Join-Path $desktop "ButterCreme FullNative Launcher.lnk") -PathType Leaf) { return $true }
        $direct = @(Get-ChildItem -LiteralPath $desktop -Filter "Play ButterCreme*.lnk" -File -ErrorAction SilentlyContinue)
        return ($direct.Count -gt 0)
    } catch {
        return $false
    }
}

function New-ButterCremeDesktopShortcut {
    param(
        [ValidateSet("launcher", "direct")]
        [string]$Mode = "launcher"
    )
    $desktop = [Environment]::GetFolderPath("Desktop")
    $icoPath = Ensure-ButterCremeIconFile
    $iconLoc = if (-not [string]::IsNullOrWhiteSpace($icoPath) -and (Test-Path -LiteralPath $icoPath -PathType Leaf)) {
        "$icoPath,0"
    } else {
        "%SystemRoot%\System32\shell32.dll,137"
    }
    $conhostExe = Join-Path $env:SystemRoot "System32\conhost.exe"
    $useConhost = Test-Path -LiteralPath $conhostExe -PathType Leaf
    $launcherPs1 = Join-Path $binDir "launcher.ps1"
    $wsh = New-Object -ComObject WScript.Shell
    if ($Mode -eq "direct") {
        $lnkPath = Join-Path $desktop "Play ButterCreme ($($script:selectedPreset)).lnk"
        $sc = $wsh.CreateShortcut($lnkPath)
        if ($useConhost) {
            $sc.TargetPath = $conhostExe
            $sc.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$launcherPs1`" -Preset $($script:selectedPreset) -PipelineMode $($script:selectedPipelineMode)"
            $sc.WindowStyle = 1
        } else {
            $sc.TargetPath = "powershell.exe"
            $sc.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File `"$launcherPs1`" -Preset $($script:selectedPreset) -PipelineMode $($script:selectedPipelineMode)"
            $sc.WindowStyle = 7
        }
        $sc.WorkingDirectory = $rootDir
        $sc.IconLocation = $iconLoc
        $sc.Description = "ButterCreme Direct Play ($($script:selectedPreset))"
        $sc.Save()
    } else {
        $lnkPath = Join-Path $desktop "ButterCreme Launcher.lnk"
        $sc = $wsh.CreateShortcut($lnkPath)
        if ($useConhost) {
            $sc.TargetPath = $conhostExe
            $sc.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$launcherPs1`""
            $sc.WindowStyle = 1
        } else {
            $sc.TargetPath = Join-Path $binDir "launcher.bat"
            $sc.WindowStyle = 7
        }
        $sc.WorkingDirectory = $rootDir
        $sc.IconLocation = $iconLoc
        $sc.Description = "ButterCreme Launcher"
        $sc.Save()
    }
    return $lnkPath
}

function Update-OwnedDesktopShortcuts {
    try {
        $conhostExe = Join-Path $env:SystemRoot "System32\conhost.exe"
        if (-not (Test-Path -LiteralPath $conhostExe -PathType Leaf)) { return }
        $desktop = [Environment]::GetFolderPath("Desktop")
        if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop -PathType Container)) { return }
        $normRoot = $rootDir.TrimEnd('\', '/')
        $launcherPs1 = Join-Path $binDir "launcher.ps1"
        $icoPath = Ensure-ButterCremeIconFile
        $iconLoc = if (-not [string]::IsNullOrWhiteSpace($icoPath) -and (Test-Path -LiteralPath $icoPath -PathType Leaf)) { "$icoPath,0" } else { "" }
        $wsh = New-Object -ComObject WScript.Shell
        $cands = @(Get-ChildItem -LiteralPath $desktop -Filter "*ButterCreme*.lnk" -File -ErrorAction SilentlyContinue)
        foreach ($f in $cands) {
            try {
                $sc = $wsh.CreateShortcut($f.FullName)
                $wd = if ($sc.WorkingDirectory) { $sc.WorkingDirectory.Trim().TrimEnd('\', '/') } else { "" }
                if (-not $wd.Equals($normRoot, [System.StringComparison]::OrdinalIgnoreCase)) { continue }
                $tp = if ($sc.TargetPath) { $sc.TargetPath.Trim() } else { "" }
                if ($tp -match '(?i)conhost\.exe$') { continue }
                if ($tp -match '(?i)(launcher\.bat|ButterCreme.*Launcher\.bat)$') {
                    $sc.TargetPath = $conhostExe
                    $sc.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File `"$launcherPs1`""
                    $sc.WindowStyle = 1
                    if ($iconLoc) { $sc.IconLocation = $iconLoc }
                    $sc.Save()
                } elseif ($tp -match '(?i)powershell\.exe$' -and $sc.Arguments -match '(?i)launcher\.ps1') {
                    $cleanArgs = ($sc.Arguments -replace '(?i)-WindowStyle\s+Hidden\s*', '').Trim()
                    $sc.TargetPath = $conhostExe
                    $sc.Arguments = "--headless powershell.exe $cleanArgs"
                    $sc.WindowStyle = 1
                    if ($iconLoc) { $sc.IconLocation = $iconLoc }
                    $sc.Save()
                }
            } catch {}
        }
    } catch {}
}

$btnDesktop.Add_Click({
    try {
        $modeAns = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Choose Desktop Shortcut type:`r`n`r`nYes = ButterCreme Launcher (opens this window)`r`nNo  = Direct-Play Shortcut (launches '$($script:selectedPreset)' preset directly)`r`nCancel = Abort",
            "Create Desktop Shortcut",
            [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
            [System.Windows.Forms.MessageBoxIcon]::Question
        )
        if ($modeAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
        $scMode = if ($modeAns -eq [System.Windows.Forms.DialogResult]::No) { "direct" } else { "launcher" }
        $lnkPath = New-ButterCremeDesktopShortcut -Mode $scMode
        $script:prefs.desktopShortcutAsked = $true
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        [System.Windows.Forms.MessageBox]::Show($form, "Desktop shortcut created with the ButterCreme icon:`r`n$lnkPath", "Shortcut Created", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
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
            "ButterCreme is currently running. Force-close the game process now?",
            "Close Running Game",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($stopAns -eq [System.Windows.Forms.DialogResult]::Yes) {
            $script:userStoppedGame = $true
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
            "CPU Requirement Warning: This CPU is missing required x86-64-v3 instruction(s): $miss.`r`n`r`nButterCreme is compiled for AVX2 + SSE4.2 CPUs and will likely exit with an illegal instruction error (0xC000001D).`r`n`r`nAttempt to launch anyway?",
            "Unsupported CPU Instructions",
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Error
        )
        if ($cpuAns -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    }

    if (-not (Confirm-PreLaunchGpuWarning -OwnerForm $form -GpuInfo $script:gpuInfo)) { return }

    $status = Update-GameFolderStatus
    if (-not $status.Valid) {
        $resMsg = [System.Windows.Forms.MessageBox]::Show(
            $form,
            "Before launching, you need to point to your GTA VI game files folder (containing game_scarlett_master.exe).`r`n`r`nWould you like to browse for your game files folder now?",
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

    if (-not (Confirm-PreLaunchGameChecks -OwnerForm $form -GamePath $status.Path)) { return }

    $dllStateNow = Update-DllStatus
    if (-not $dllStateNow.AllRequiredOk) {
        $dllStateNow = Show-RuntimeDllsDialog -TriggeredByLaunch
        if (-not $dllStateNow.AllRequiredOk) { return }
    }

    if ($script:gpuInfo.IsNvidia -and -not ($script:gpuInfo.PSObject.Properties['IsUnsupportedGtx'] -and $script:gpuInfo.IsUnsupportedGtx) -and -not $script:gpuInfo.HeapOk) {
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

    # Pre-launch Guard 4: One-time estimated VRAM overflow warning (shown once so user is aware, never nags again)
    if ($script:gpuInfo.VramGb -gt 0 -and -not $script:prefs.vramWarningDismissed) {
        $vModel = Get-VramEstimateModel
        $vCheck = Get-PresetVramEstimate -PresetId $script:selectedPreset -GpuVramGb $script:gpuInfo.VramGb
        if ($vCheck.Ratio -gt [double]$vModel.thresholds.popupGuardRatio) {
            $ovDeltaTxt = if ($vCheck.OverflowGb -gt 0) { "+$($vCheck.OverflowGb) GB over" } else { "at the limit of" }
            $canAutoSwitch = ($vCheck.RecommendedPreset -ne $script:selectedPreset)
            if ($canAutoSwitch) {
                $vMsg = "VRAM Budget Warning: '$(Get-FriendlyPresetName $script:selectedPreset)' is estimated at ~$($vCheck.TotalGb) GB (Game ~$($vCheck.GameGb) GB + OS ~$($vCheck.OsGb) GB), which is $ovDeltaTxt your GPU's $($script:gpuInfo.VramGb) GB VRAM.`r`n`r`nExceeding dedicated VRAM spills textures into slow system RAM and causes severe stuttering and low FPS.`r`n`r`n  Yes = Switch to '$($vCheck.RecommendedFriendly)' (~$($vCheck.RecommendedTotalGb) GB) & launch`r`n  No  = Launch anyway with current settings`r`n  Cancel = Go back to Launcher`r`n`r`n(Shown once - you won't be asked again.)"
                $vAns = [System.Windows.Forms.MessageBox]::Show(
                    $form,
                    $vMsg,
                    "VRAM Budget Exceeded",
                    [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
                $script:prefs.vramWarningDismissed = $true
                if ($vAns -eq [System.Windows.Forms.DialogResult]::Cancel) {
                    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                    return
                }
                if ($vAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                    Update-PresetCards $vCheck.RecommendedPreset
                }
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            } else {
                $vMsg = "VRAM Budget Warning: Your current settings are estimated at ~$($vCheck.TotalGb) GB vs $($script:gpuInfo.VramGb) GB GPU VRAM ($ovDeltaTxt).`r`n`r`nConsider lowering Texture Detail (-1 or -2 levels), Ray Tracing, or Resolution in Tab 3 to avoid stutter.`r`n`r`nLaunch anyway? (Shown once - you won't be asked again.)"
                $vAns = [System.Windows.Forms.MessageBox]::Show(
                    $form,
                    $vMsg,
                    "VRAM Budget Exceeded",
                    [System.Windows.Forms.MessageBoxButtons]::YesNo,
                    [System.Windows.Forms.MessageBoxIcon]::Warning
                )
                $script:prefs.vramWarningDismissed = $true
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                if ($vAns -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            }
        }
    }

    # First-launch automatic Desktop Shortcut prompt (only asked once when no shortcut exists yet)
    if (-not $NoLaunch -and -not $SelfTest -and -not $script:prefs.desktopShortcutAsked) {
        if (Test-ButterCremeDesktopShortcutExists) {
            $script:prefs.desktopShortcutAsked = $true
        } else {
            $deskAns = [System.Windows.Forms.MessageBox]::Show(
                $form,
                "Would you like to create a ButterCreme Launcher shortcut on your Desktop (with the ButterCreme icon) for easy launching next time?`r`n`r`n  Yes = Create Desktop shortcut & launch`r`n  No  = Skip (won't ask again) & launch`r`n  Cancel = Go back",
                "Create Desktop Shortcut?",
                [System.Windows.Forms.MessageBoxButtons]::YesNoCancel,
                [System.Windows.Forms.MessageBoxIcon]::Question
            )
            if ($deskAns -eq [System.Windows.Forms.DialogResult]::Cancel) { return }
            $script:prefs.desktopShortcutAsked = $true
            if ($deskAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                try { [void](New-ButterCremeDesktopShortcut -Mode "launcher") } catch {}
            }
        }
    }

    # Pre-launch Guard 5: Smart new-build pipeline rebuild check (only asks when a new build actually needs precompiling)
    if (-not $NoLaunch -and -not $SelfTest -and -not $script:prefs.skipNewBuildPrecompilePrompt) {
        $curBuildKey = Get-InstalledNormalBuildKey
        if (-not [string]::IsNullOrWhiteSpace($curBuildKey) -and $curBuildKey -ne [string]$script:prefs.precompileHandledBuild) {
            $prevCursor = $form.Cursor
            $prevStatusTxt = $lblFooterStatus.Text
            $prevStatusCol = $lblFooterStatus.ForeColor
            $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
            $btnLaunch.Enabled = $false
            $lblFooterStatus.Text = "Checking if new build needs shader precompilation..."
            $lblFooterStatus.ForeColor = $colAccent
            [System.Windows.Forms.Application]::DoEvents()
            $pcCheck = $null
            try {
                $pcCheck = Test-PipelineRebuildNeeded -SelectedGameDir $status.Path -BuildLabel $bStateNow.NormalLabel
            } finally {
                $form.Cursor = $prevCursor
                $btnLaunch.Enabled = $true
                $lblFooterStatus.Text = $prevStatusTxt
                $lblFooterStatus.ForeColor = $prevStatusCol
            }
            if ($pcCheck -and $pcCheck.NeedsRebuild) {
                $pcChoice = Show-NewBuildPrecompileDialog -BuildLabel $bStateNow.NormalLabel -CheckResult $pcCheck
                if ($pcChoice.Action -eq "cancel") { return }
                if ($pcChoice.DontAskAgain) { $script:prefs.skipNewBuildPrecompilePrompt = $true }
                if ($pcChoice.Action -eq "precompile") {
                    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                    $script:pendingLaunchGamePath = $status.Path
                    $script:pendingLaunchOverlay = [bool]$chkOverlay.Checked
                    $afterBlock = if ($pcChoice.LaunchAfter) {
                        { Invoke-LaunchWithAutoMinimize -SelectedChannel "release" -GamePath $script:pendingLaunchGamePath -OverlayFlag $script:pendingLaunchOverlay }
                    } else { $null }
                    [void](Invoke-PrecompileShaders -SelectedGameDir $status.Path -OwnerForm $form -AfterComplete $afterBlock)
                    return
                }
                # User chose Skip & Boot Game: remember this build so we don't nag again
                $script:prefs.precompileHandledBuild = $curBuildKey
                $script:prefs.setupSeen = $true
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            } elseif ($pcCheck -and $pcCheck.HasCatalog) {
                # Confirmed already warm (or stamp matched) - remember so next launches of this build are instant
                $script:prefs.precompileHandledBuild = $curBuildKey
                Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
            }
        }
    }

    $script:prefs.setupSeen = $true
    Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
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
foreach ($pnl in @($pnlSys, $pnlBuild, $pnlGame, $pnlDlls, $pnlMig, $pnlSetupFoot, $pnlPipe, $pnlOpts, $pnlInGame, $pnlAdvOv, $pnlAdvBeh, $pnlAdvTools, $pnlModsTop, $pnlViperModsCard, $pnlNativeModsCard, $pnlModsStoreView)) {
    Set-DoubleBuffered $pnl
}

# Initialize visual state
Reload-InGameSettingsControls
Sync-AdvOverridesFromPrefs
Update-PresetCards $script:selectedPreset
Update-PipelineCards $script:selectedPipelineMode
Update-NvidiaBadge
$initBuild = Update-BuildStatus
$initStatus = Update-GameFolderStatus
$initDlls = Update-DllStatus
Update-SystemBar
Update-VramBudgetUi
if (Get-Command Refresh-ModsTabUi -ErrorAction SilentlyContinue) { Refresh-ModsTabUi }

# Smart startup tab routing:
# - First time opening the launcher (setupSeen == false) OR any required check fails -> Tab 1 (Setup & Requirements)
# - Unless 'Always open directly to Play & Settings' (bypassSetupTab) is checked -> Tab 2 (Play & Settings)
# - If already set up and all required checks pass -> Tab 2 (Play & Settings)
$needsSetupTab = (-not $script:prefs.setupSeen) -or (-not $script:setupAllReady)
$initialTab = if ($script:prefs.bypassSetupTab -or -not $needsSetupTab) { "play" } else { "setup" }
Select-LauncherTab $initialTab

Start-SystemAuditAsync
Start-LauncherUpdateCheckAsync
Start-GameUpdateCheckAsync
if (-not $SelfTest -and [string]::IsNullOrWhiteSpace($CaptureDir)) {
    Update-OwnedDesktopShortcuts
}
$form.Add_Shown({
    if ($script:activeTab -eq "setup") {
        if (-not $initBuild.HasNormal) {
            [void]$btnVersions.Focus()
        } elseif (-not $initStatus.Valid) {
            [void]$btnBrowse.Focus()
        } elseif (-not $initDlls.AllRequiredOk) {
            [void]$btnGetDlls.Focus()
        } else {
            [void]$btnGoPlay.Focus()
        }
    } else {
        [void]$btnLaunch.Focus()
    }

    # Optional first-start cross-repo Save Importer / CarryOver prompt when active saves are empty
    if (-not $SelfTest -and [string]::IsNullOrWhiteSpace($CaptureDir) -and $script:prefs.carryOverAsk -ne "never") {
        $activeSavesPath = if ($script:prefs.savesDir -and (Test-SafeDataDir $script:prefs.savesDir)) { $script:prefs.savesDir } else { Join-Path $rootDir "data\7952987A\saves" }
        $activeStats = Get-SaveFolderStats $activeSavesPath
        $priors = @(Find-PriorInstalls)
        if ($priors.Count -gt 0) {
            $saveHits = @($priors | Where-Object { $_.HasSaves }).Count
            $lblMigStatus.Text = "Detected $($priors.Count) prior source(s) ($saveHits with GTA VI saves) - click Import!"
            $lblMigStatus.ForeColor = $colOkFg
        }
        if (-not $activeStats.HasSaves -and $priors.Count -gt 0) {
            Show-CarryOverDialog -DiscoveredSources $priors -FirstStartPrompt
        }
    }
})

if (-not [string]::IsNullOrWhiteSpace($CaptureDir)) {
    $form.Add_Shown({
        New-Item -ItemType Directory -Path $CaptureDir -Force | Out-Null
        $origPreset = $script:selectedPreset

        # Capture Tab 1: Setup & Requirements
        Select-LauncherTab "setup"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp1 = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp1, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp1.Save((Join-Path $CaptureDir "01-tab-setup.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp1.Dispose()

        # Capture Tab 2: Play & Settings (top of single-file list + bottom scrolled view)
        Select-LauncherTab "play"
        $pnlPresets.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
        Update-PresetCards "maxfps"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp2 = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp2, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp2.Save((Join-Path $CaptureDir "02-tab-play-maxfps.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp2.Dispose()

        Update-PresetCards "maxsettings"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp2b = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp2b, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp2b.Save((Join-Path $CaptureDir "02b-tab-play-maxsettings.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp2b.Dispose()

        # Capture Tab 3: Advanced & In-Game Settings
        Select-LauncherTab "advanced"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp3 = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp3, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp3.Save((Join-Path $CaptureDir "03-tab-advanced.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp3.Dispose()

        # Capture Tab 4: Mods (VIper Framework + Native mods) + Privacy Modal + Local Preview Modal
        Select-LauncherTab "mods"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp4 = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp4, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp4.Save((Join-Path $CaptureDir "17-tab-mods.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp4.Dispose()

        [void](Show-ViperPrivacyWarningDialog -OwnerForm $form -CaptureTo (Join-Path $CaptureDir "17b-viper-privacy-modal.png"))
        $mockModPlan = [PSCustomObject]@{
            SourcePath    = "C:\Downloads\my-viper-mod.zip"
            SourceName    = "my-viper-mod.zip"
            StagingDir    = ""
            Summary       = "VIper Mod (1 DLL)"
            BlockingError = ""
            Warnings      = @()
            ReadmeText    = "Sample VIper mod README.`r`nPress F8 in-game to open."
            HasViperMods  = $true
            HasNativeMods = $false
            IsLegacyZrox  = $false
            Rows          = @(
                [PSCustomObject]@{ RelPath = "viper_model_replacement.dll"; FullPath = ""; LeafName = "viper_model_replacement.dll"; SizeBytes = 2327040; Sha256 = "598e8c6896c4d16dfbf5ef0dc3ea71dc94cd9be868bbd58942be5c82a05eddb8"; DetectedRole = "VIper Mod (.dll)"; Target = "viper\mods\"; Include = $true; Warning = "" },
                [PSCustomObject]@{ RelPath = "viper_model_replacement.toml"; FullPath = ""; LeafName = "viper_model_replacement.toml"; SizeBytes = 1240; Sha256 = "a1b2c3d4e5f60708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20"; DetectedRole = "Config File"; Target = "viper\mods\"; Include = $true; Warning = "" },
                [PSCustomObject]@{ RelPath = "winmm.dll"; FullPath = ""; LeafName = "winmm.dll"; SizeBytes = 32768; Sha256 = "deadbeef00112233445566778899aabbccddeeff00112233445566778899aabb"; DetectedRole = "System / Proxy DLL"; Target = "Skip"; Include = $false; Warning = "System or hook proxy DLL - skipped by default to avoid breaking ButterCreme." }
            )
        }
        [void](Show-LocalModPreviewDialog -Plan $mockModPlan -OwnerForm $form -CaptureTo (Join-Path $CaptureDir "17c-mod-preview-modal.png"))

        # Capture Store Browser sub-view (offline mock verified index so capture is deterministic)
        $origStoreCache = $script:viperStoreCache
        $mockStoreMods = New-Object System.Collections.Generic.List[object]
        $mockStoreMods.Add([PSCustomObject]@{ id = "viper-trainer"; name = "VIper Trainer (F4 / M)"; version = "0.3.12"; author = "viper-community"; description = "In-memory GTA VI trainer: vehicle spawner, weather/time, teleport, weapons, god mode, camera tools."; file = "viper_trainer.dll"; url = "https://viper-mods.com/mods/viper_trainer.dll"; sha256 = ("a" * 64); size = 188240; abi = 2; framework = "viper"; source = "https://github.com/viper-community/viper"; license = "GPL-3.0" })
        $mockStoreMods.Add([PSCustomObject]@{ id = "model-replacer"; name = "Model Replacement Studio"; version = "1.4.2"; author = "ViceModder"; description = "Swap player and NPC ped models on the fly with persistent presets and hot-reload support."; file = "viper_model_replacement.dll"; url = "https://viper-mods.com/mods/viper_model_replacement.dll"; sha256 = ("b" * 64); size = 2327040; abi = 2; framework = "viper"; source = "https://github.com/viper-community/viper"; license = "MIT" })
        $mockStoreMods.Add([PSCustomObject]@{ id = "vise-neon-vice"; name = "Neon Vice Weather & VFS Pack"; version = "2.1.0"; author = "letilav0"; description = "VISE VFS & Luau atmospheric lighting overhaul with live timecycle presets and zero game-folder writes."; file = "neon_vice.zip"; url = "https://viper-mods.com/vise/neon_vice.zip"; sha256 = ("c" * 64); size = 4718592; abi = 0; framework = "vise"; source = "https://github.com/letilav0/VISE"; license = "MIT" })
        $mockStoreMods.Add([PSCustomObject]@{ id = "vise-speedometer"; name = "Digital HUD Speedometer (Luau)"; version = "1.0.5"; author = "ViceScripts"; description = "Lightweight VISE Luau vehicle speedometer and gear indicator with MPH/KMH toggle."; file = "speedometer.luau"; url = "https://viper-mods.com/vise/speedometer.luau"; sha256 = ("d" * 64); size = 18432; abi = 0; framework = "vise"; source = "https://github.com/letilav0/VISE"; license = "MIT" })
        $script:viperStoreCache = [PSCustomObject]@{
            Ok = $true; FromCache = $true; Source = "verified-demo"; RevokedFound = @(); Replacements = @(); Error = ""
            Index = [PSCustomObject]@{ kind = "viper-store"; format = 1; expires = 1812931231; serial = 1797614842; mods = $mockStoreMods; revoked = @(); replaced = @() }
        }
        $lblStoreSigStatus.ForeColor = $colOkFg
        $lblStoreSigStatus.Text = "[Ed25519 Verified] 82 VIper + 62 VISE  |  #1797614842"
        $btnModsSubStore.Text = "Browse Verified Store (144)"
        Select-ModsSubTab "store"
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
        $bmp4s = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp4s, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp4s.Save((Join-Path $CaptureDir "17d-mods-store.png"), [System.Drawing.Imaging.ImageFormat]::Png)
        $bmp4s.Dispose()
        $script:viperStoreCache = $origStoreCache
        Select-ModsSubTab "installed"

        [void](Show-ViperManagerDialog -OwnerForm $form -CaptureTo (Join-Path $CaptureDir "17e-viper-manager-modal.png"))

        Update-PresetCards $origPreset
        Show-CarryOverDialog -CaptureTo (Join-Path $CaptureDir "04-import-saves.png")
        Show-SaveManagerDialog -CaptureTo (Join-Path $CaptureDir "05-saves.png")
        Show-SystemCheckDialog -CaptureTo (Join-Path $CaptureDir "06-system-check.png")
        Update-PresetCards "maxsettings"
        Show-VramBreakdownDialog -CaptureTo (Join-Path $CaptureDir "07-vram-breakdown.png")
        Update-PresetCards $origPreset
        Show-FixProblemsDialog -CaptureTo (Join-Path $CaptureDir "08-fix-diagnosis.png")
        $mockCrash = [PSCustomObject]@{
            timestamp = "2026-12-15 19:45:00"
            exitCode  = -2005270523
            exitHex   = "0x887A0005"
            channel   = "release"
            preset    = "maxsettings"
            build     = "tag=2.3.0"
            title     = "GPU Device Removed (0x887A0005)"
            hints     = @(
                "NVIDIA GPU: Click 'Fix NVIDIA Heap' to apply Shader Heap + Isolated DXCache.",
                "Raise Windows GPU timeout (TDR 10s) if crashes happen during heavy RT or shader compilation.",
                "On 8-12 GB VRAM GPUs, switch to Max FPS / Standard Series S or lower Ray Tracing / Texture Detail."
            )
            fixes     = @("gpu_heap", "tdr", "lower_preset")
            logFile   = ""
            excerpt   = "ERROR larp_gpu: DXGI_ERROR_DEVICE_REMOVED (0x887A0005)`r`nERROR larp_gpu: DeviceRemovedReason = DXGI_ERROR_DEVICE_HUNG (0x887A0006)`r`n--- Last log lines ---`r`nButterCreme [release] exited with code -2005270523 (0x887A0005)."
        }
        Show-CrashHelperDialog -CrashReport $mockCrash -CaptureTo (Join-Path $CaptureDir "09-crash-helper.png")
        $mockGtx = Test-UnsupportedNvidiaGtxGpu -Name "NVIDIA GeForce GTX 1660 SUPER"
        [void](Show-UnsupportedGtxWarningDialog -OwnerForm $form -GtxInfo $mockGtx -CaptureTo (Join-Path $CaptureDir "18-unsupported-gtx-warning.png"))
        if (Get-Command Show-ControlsEditorDialog -ErrorAction SilentlyContinue) {
            Show-ControlsEditorDialog -OwnerForm $form -RootDir $rootDir -CaptureTo (Join-Path $CaptureDir "10-controls-editor.png")
        }
        if (Get-Command Show-HdrCalibratorDialog -ErrorAction SilentlyContinue) {
            Show-HdrCalibratorDialog -OwnerForm $form -RootDir $rootDir -CaptureTo (Join-Path $CaptureDir "11-hdr-calibrator.png")
        }
        $mockPcCheck = [PSCustomObject]@{ HasCatalog = $true; Exact = $true; NeedsRebuild = $true; Listed = 93868; Selected = 6985; Cached = 6643; ToCompile = 342; Unresolved = 0; Reason = "exact_rebuild" }
        [void](Show-NewBuildPrecompileDialog -BuildLabel "2.5.0 (772276c)" -CheckResult $mockPcCheck -CaptureTo (Join-Path $CaptureDir "12-precompile-prompt.png"))
        $mockBsOldDiag = [PSCustomObject]@{
            HasNormal = $true; HasDiag = $true; HasProfiler = $true
            NormalMeta = [PSCustomObject]@{ tag = "3.6.0"; commit = "ff129b2" }
            DiagMeta   = [PSCustomObject]@{ tag = "3.2.0"; commit = "9671a99" }
            PrevReleaseTag = ""; PrevDiagTag = ""
            NormalLabel = "3.6.0 (ff129b2)"; DiagLabel = "3.2.0 (9671a99)"
        }
        $mockMmUpd = Get-BuildChannelMismatch $mockBsOldDiag
        $mockDaYes = [PSCustomObject]@{ Checked = $true; Found = $true; HasDiag = $true; SizeMb = 18.88; File = "buttercreme-diag.zip"; Error = ""; SourceDir = "" }
        [void](Show-DiagVersionMismatchDialog -Mismatch $mockMmUpd -DiagAssetInfo $mockDaYes -ActionVerb "Launch" -IncludeDontAsk -Owner $form -CaptureTo (Join-Path $CaptureDir "14-diag-mismatch-update.png"))
        $mockBsSlim = [PSCustomObject]@{
            HasNormal = $true; HasDiag = $true; HasProfiler = $true
            NormalMeta = [PSCustomObject]@{ tag = "3.5.0"; commit = "fb325bd" }
            DiagMeta   = [PSCustomObject]@{ tag = "3.2.0"; commit = "9671a99" }
            PrevReleaseTag = ""; PrevDiagTag = ""
            NormalLabel = "3.5.0 (fb325bd)"; DiagLabel = "3.2.0 (9671a99)"
        }
        $mockMmSlim = Get-BuildChannelMismatch $mockBsSlim
        $mockDaNo = [PSCustomObject]@{ Checked = $true; Found = $true; HasDiag = $false; SizeMb = 0; File = ""; Error = ""; SourceDir = "" }
        [void](Show-DiagVersionMismatchDialog -Mismatch $mockMmSlim -DiagAssetInfo $mockDaNo -ActionVerb "Launch" -IncludeDontAsk -Owner $form -CaptureTo (Join-Path $CaptureDir "14b-diag-mismatch-slim.png"))
        [void](Show-BugReportComposerDialog -OwnerForm $form -CrashReport $mockCrash -CaptureTo (Join-Path $CaptureDir "15-bugreport-composer-packing.png") -CaptureMock @{ Ready = $false; Frac = 0.62; Step = "Packing larp-diag-20261217.log (1/3) - 134.2 MB / 216.5 MB"; Pct = "62%"; Notes = "Driving down Vice Beach at night with rain after turning DLSS-FG 2x on. Ran smooth for ~20s, then froze for a couple seconds and closed." })
        [void](Show-BugReportComposerDialog -OwnerForm $form -CrashReport $mockCrash -CaptureTo (Join-Path $CaptureDir "15b-bugreport-composer-ready.png") -CaptureMock @{ Ready = $true; Frac = 1.0; Step = "Log bundle ready (4.2 MB) - username scrubbed"; Pct = "Ready"; Notes = "Driving down Vice Beach at night with rain after turning DLSS-FG 2x on. Ran smooth for ~20s, then froze for a couple seconds and closed." })
        [void](Show-BugReportComposerDialog -OwnerForm $form -CrashReport $null -CaptureTo (Join-Path $CaptureDir "15c-bugreport-composer-nocrash.png") -CaptureMock @{ Ready = $true; Frac = 1.0; Step = "Log bundle ready (1.1 MB) - username scrubbed"; Pct = "Ready"; Notes = "" })
        Show-BugReportReadyDialog -OwnerForm $form -ZipPath "C:\ButterCreme\logs\buttercreme-bugreport-20261217-115200.zip" -ZipBytes 4404019 -UrlTruncated $false -HasUserNotes $true -CaptureTo (Join-Path $CaptureDir "16-bugreport-ready.png")
        Show-BugReportReadyDialog -OwnerForm $form -ZipPaths @("C:\ButterCreme\logs\buttercreme-bugreport-20261217-175900-part1of3.zip","C:\ButterCreme\logs\buttercreme-bugreport-20261217-175900-part2of3.zip","C:\ButterCreme\logs\buttercreme-bugreport-20261217-175900-part3of3.zip") -ZipSizes @([long]23173529,[long]23068672,[long]8808038) -UrlTruncated $false -HasUserNotes $true -CaptureTo (Join-Path $CaptureDir "16b-bugreport-ready-split.png")
        $savedBsCap = $script:buildState
        try {
            $script:buildState = $mockBsOldDiag
            Select-LauncherTab "setup"
            $lblBuildNormal.ForeColor = $colOkFg
            $lblBuildNormal.Text = "[OK] Normal Build: 3.6.0 (ff129b2)"
            $lblBuildDiag.ForeColor = $colErrFg
            $lblBuildDiag.Text = "[MISMATCH] Diag: 3.2.0 (9671a99) - $($mockMmUpd.ShortNote)"
            Update-SetupReadinessState
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $mmBmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
            $form.DrawToBitmap($mmBmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
            $mmBmp.Save((Join-Path $CaptureDir "14c-diag-mismatch-footer.png"), [System.Drawing.Imaging.ImageFormat]::Png)
            $mmBmp.Dispose()
        } finally {
            $script:buildState = $savedBsCap
            [void](Update-BuildStatus)
        }
        if (Get-Command Show-BuildView -ErrorAction SilentlyContinue) {
            Show-BuildView -Parent $form -RootDir $rootDir -IsAlive { $true }
            $script:bv.Watch.Restart()
            Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "precompile     93868 listed, 6985 selected (6643 cached, 342 to compile, 0 unresolved)")
            Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "precompile     dispatching 342 recipes across 4 worker process(es) x 4 thread(s)")
            $script:bv.CompileStartSec = 0.0
            Start-Sleep -Milliseconds 850
            Apply-BcPrecompileEvent (Parse-PrecompileProgressLine "progress 6824/6985 compiling 97")
            $script:bv.DisplayFrac = $script:bv.Fraction
            $script:bv.Canvas.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bvBmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
            $form.DrawToBitmap($bvBmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
            $bvBmp.Save((Join-Path $CaptureDir "13-buildview-compiling.png"), [System.Drawing.Imaging.ImageFormat]::Png)
            $bvBmp.Dispose()
            Close-BuildView
        }
        $form.Close()
    })
} elseif ($SelfTest) {
    $form.Add_Shown({
        $vEstStr = if ($script:lastVramEst) { "$($script:lastVramEst.TotalGb)/$($script:lastVramEst.GpuVramGb)GB($($script:lastVramEst.Severity))" } else { "none" }
        Write-Host "GUI_SELFTEST_OK: Launcher=v$($script:launcherCfg.launcherVersion) Tab=$($script:activeTab) Ready=$($script:setupAllReady) Bypass=$($script:prefs.bypassSetupTab) Normal=$($initBuild.HasNormal) Diag=$($initBuild.HasDiag) Preset=$($script:selectedPreset) PipelineMode=$($script:selectedPipelineMode) DllsReady=$($initDlls.AllRequiredOk) EstVram=$vEstStr Size=$($form.ClientSize.Width)x$($form.ClientSize.Height)"
        $form.Close()
    })
}

try {
    [void]$form.ShowDialog()
} finally {
    if ($script:advToolTip) { try { $script:advToolTip.Dispose() } catch {} }
    try { $form.Dispose() } catch {}
    Release-LauncherGuiMutex
}
