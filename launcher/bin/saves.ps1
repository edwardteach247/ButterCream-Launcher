# ButterCream Cross-Fork Safe Save Importer (launcher\bin\saves.ps1)
# Adapted from larp-more-better / Frontier Launcher (GPL-3.0-or-later) for ButterCream Launcher.
#
# Recognizes both modern versioned containers (<name>~<16 hex>) and legacy un-hashed containers
# (e.g. SARC0000, Player, SettingsProfileSettings). Always creates a timestamped backup in
# <root>\data\<title_id>\save-backups\<stamp> before replacing saves, and protects existing
# local SettingsProfileSettings* (and never touches settings.ini).

$script:SaveTitle = "7952987A"
$script:SaveUser  = "0009000000000001"
$script:SaveScid  = "00000000-0000-0000-0000-00007952987a"

function Get-SaveTitleId([string]$RootDir = "", [string]$GameDir = "") {
    if ($script:SaveTitle -and $script:SaveTitle -ne "00000000") { return $script:SaveTitle }
    return "7952987A"
}

function Get-SaveScid([string]$TitleId = "") {
    if ([string]::IsNullOrWhiteSpace($TitleId)) { $TitleId = Get-SaveTitleId }
    return ("00000000-0000-0000-0000-" + $TitleId.ToLowerInvariant().PadLeft(12, '0'))
}

function Test-SaveContainerName([string]$Name) {
    return ($Name -match '^[^~]+~[0-9A-Fa-f]{16}$')
}

function Test-SettingsContainer([string]$Name) {
    return ($Name -like 'SettingsProfileSettings*')
}

function Test-SaveContainerDir($Dir) {
    if (-not $Dir) { return $false }
    $info = if ($Dir -is [System.IO.DirectoryInfo]) { $Dir } else { Get-Item -LiteralPath ([string]$Dir) -ErrorAction SilentlyContinue }
    if (-not ($info -is [System.IO.DirectoryInfo])) { return $false }
    if (Test-SaveContainerName $info.Name) { return $true }
    if ($info.Name -match '\.' -or $info.Name -match '^v\d+$') { return $false }
    if (Test-Path -LiteralPath (Join-Path $info.FullName ".display") -PathType Leaf) { return $true }
    if ($info.Name -match '^(SARC\d+|Player|SettingsProfileSettings)$') {
        $hasFiles = @(Get-ChildItem -LiteralPath $info.FullName -File -ErrorAction SilentlyContinue | Select-Object -First 1).Count -gt 0
        $hasVer = @(Get-ChildItem -LiteralPath $info.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^v\d+$' } | Select-Object -First 1).Count -gt 0
        return ($hasFiles -or $hasVer)
    }
    return $false
}

function Get-SaveUserDir([string]$SavesPath) {
    if ([string]::IsNullOrWhiteSpace($SavesPath) -or -not (Test-Path -LiteralPath $SavesPath -PathType Container)) { return $null }
    $preferred = Join-Path $SavesPath $script:SaveUser
    $candidates = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $preferred -PathType Container) { $candidates.Add($preferred) }
    foreach ($u in @(Get-ChildItem -LiteralPath $SavesPath -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^[0-9A-Fa-f]{16}$' -and $_.Name -ine $script:SaveUser })) {
        $candidates.Add($u.FullName)
    }
    foreach ($cand in $candidates) {
        $containers = @(Get-ChildItem -LiteralPath $cand -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue } |
            Where-Object { (Test-SaveContainerDir $_) -and -not (Test-SettingsContainer $_.Name) })
        if ($containers.Count -gt 0) { return $cand }
    }
    return $null
}

function Get-SaveSummary([string]$SavesPath) {
    $user = Get-SaveUserDir $SavesPath
    if (-not $user) { return $null }
    $containers = @(Get-ChildItem -LiteralPath $user -Directory -ErrorAction SilentlyContinue |
        ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue } |
        Where-Object { (Test-SaveContainerDir $_) -and -not (Test-SettingsContainer $_.Name) })
    if (-not $containers.Count) { return $null }
    $slots = @($containers | Where-Object { $_.Name -like 'SARC*' })
    if ($slots.Count) { $containers = $slots }
    $newest = Get-ChildItem -LiteralPath $user -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    return [PSCustomObject]@{
        Count    = $containers.Count
        Modified = $(if ($newest) { $newest.LastWriteTime } else { $null })
    }
}

function Read-AsavHeader([string]$Blob0Path) {
    if ([string]::IsNullOrWhiteSpace($Blob0Path) -or -not (Test-Path -LiteralPath $Blob0Path -PathType Leaf)) { return $null }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($Blob0Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $take = [Math]::Min(0x180, [int][Math]::Min([int64]0x180, $fs.Length))
        if ($take -lt 0x15C) { return $null }
        $b = New-Object byte[] $take
        $readTotal = 0
        while ($readTotal -lt $take) {
            $n = $fs.Read($b, $readTotal, ($take - $readTotal))
            if ($n -le 0) { break }
            $readTotal += $n
        }
        if ($readTotal -lt 0x15C) { return $null }
        # Unencrypted ASAV header of blob 0: magic at 0x00, UTC u32 unix at 0x20, UTF-16LE mission at 0x28,
        # u16 manual flag at 0x152 (0=manual, 1=autosave), f32 completion percent at 0x158.
        if ($b[0] -ne 0x41 -or $b[1] -ne 0x53 -or $b[2] -ne 0x41 -or $b[3] -ne 0x56) { return $null }
        $saved = $null
        $uTime = [System.BitConverter]::ToUInt32($b, 0x20)
        if ($uTime -gt 1500000000) {
            $saved = [System.DateTimeOffset]::FromUnixTimeSeconds($uTime).LocalDateTime
        }
        $mLen = [Math]::Min(0x128, $readTotal - 0x28)
        $mission = ""
        if ($mLen -ge 2) {
            $mission = [System.Text.Encoding]::Unicode.GetString($b, 0x28, $mLen).Split([char]0)[0].Trim()
        }
        $manual = $null
        $mFlag = [System.BitConverter]::ToUInt16($b, 0x152)
        if ($mFlag -eq 0) { $manual = $true } elseif ($mFlag -eq 1) { $manual = $false }
        $pct = $null
        $rawPct = [System.BitConverter]::ToSingle($b, 0x158)
        if (-not [double]::IsNaN($rawPct) -and -not [double]::IsInfinity($rawPct) -and $rawPct -ge 0.0 -and $rawPct -le 100.0) {
            $pct = [Math]::Round([double]$rawPct, 1)
        }
        return [PSCustomObject]@{
            Saved   = $saved
            Mission = $mission
            Manual  = $manual
            Percent = $pct
        }
    } catch {
        return $null
    } finally {
        if ($fs) { try { $fs.Dispose() } catch {} }
    }
}

function Get-SaveSlots([string]$SavesPath) {
    $user = Get-SaveUserDir $SavesPath
    if (-not $user) { return @() }
    $out = foreach ($c in @(Get-ChildItem -LiteralPath $user -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue } |
            Where-Object { (Test-SaveContainerDir $_) -and $_.Name -like 'SARC*' })) {
        $v = Get-ChildItem -LiteralPath $c.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^v(\d+)$' } |
            Sort-Object { [int]($_.Name.Substring(1)) } -Descending | Select-Object -First 1
        $mission = ""
        $saved = $null
        $manual = $null
        $percent = $null
        $hdrDir = if ($v) { $v.FullName } else { $c.FullName }
        $asav = Read-AsavHeader (Join-Path $hdrDir "0")
        if ($asav) {
            $saved = $asav.Saved
            $mission = $asav.Mission
            $manual = $asav.Manual
            $percent = $asav.Percent
        }
        if ($v -and (-not $saved -or -not $mission)) {
            $h = Join-Path $v.FullName "1"
            if (Test-Path -LiteralPath $h -PathType Leaf) {
                try {
                    $b = [System.IO.File]::ReadAllBytes($h)
                    if ($b.Length -ge 38) {
                        if (-not $saved) {
                            $t = [System.BitConverter]::ToUInt32($b, 16)
                            if ($t -gt 1500000000) { $saved = [System.DateTimeOffset]::FromUnixTimeSeconds($t).LocalDateTime }
                        }
                        if (-not $mission) {
                            $mission = [System.Text.Encoding]::Unicode.GetString($b, 36, [Math]::Min(256, $b.Length - 36)).Split([char]0)[0].Trim()
                        }
                    }
                } catch {}
            }
        }
        if (-not $mission -and -not $v) {
            $disp = Join-Path $c.FullName ".display"
            if (Test-Path -LiteralPath $disp -PathType Leaf) {
                try { $mission = ([System.IO.File]::ReadAllText($disp)).Trim() } catch {}
            }
        }
        if (-not $saved) {
            $f = Get-ChildItem -LiteralPath $hdrDir -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($f) { $saved = $f.LastWriteTime }
        }
        $num = -1
        if ($c.Name -match '^SARC(\d+)(?:~|$)') { $num = [int]$Matches[1] }
        $isAuto = if ($null -ne $manual) { (-not [bool]$manual) } else { ($mission -like '(Autosave)*') }
        [PSCustomObject]@{
            Slot      = $num
            Container = $c.Name
            Path      = $c.FullName
            Mission   = $(if ($mission) { $mission } else { "(no name)" })
            Saved     = $saved
            Manual    = $manual
            Percent   = $percent
            Autosave  = $isAuto
        }
    }
    return @($out | Sort-Object { if ($_.Saved) { $_.Saved } else { [datetime]::MinValue } } -Descending)
}

function Get-LatestSaveInfo([string]$SavesPath) {
    $slots = @(Get-SaveSlots $SavesPath)
    if ($slots.Count -eq 0) { return $null }
    $top = $slots[0]
    $parts = New-Object System.Collections.Generic.List[string]
    if ($null -ne $top.Percent) {
        $parts.Add(("{0:0.0}% complete" -f [double]$top.Percent))
    }
    if (-not [string]::IsNullOrWhiteSpace($top.Mission) -and $top.Mission -ne "(no name)") {
        $parts.Add([string]$top.Mission)
    }
    if ($top.Saved) {
        $parts.Add($top.Saved.ToString("MMM d, yyyy h:mm tt"))
    }
    return [PSCustomObject]@{
        SlotCount   = $slots.Count
        Latest      = $top
        SummaryLine = ($parts -join "  |  ")
    }
}

# Resolves Windows NTFS directory junctions / symbolic links to their canonical physical target path.
# Adapted from larp-more-better PR #12 (`62db337` / `9dfa262`, Bole).
function Resolve-SaveRealPath([string]$PathValue) {
    if ([string]::IsNullOrWhiteSpace($PathValue)) { return "" }
    try {
        $cur = [System.IO.Path]::GetFullPath($PathValue).TrimEnd('\', '/')
    } catch {
        return $PathValue.TrimEnd('\', '/')
    }
    if (-not $cur) { return "" }
    for ($hop = 0; $hop -lt 32; $hop++) {
        $probe = $cur
        $tail = @()
        while ($probe -and -not (Test-Path -LiteralPath $probe)) {
            $parent = Split-Path -Parent $probe
            if (-not $parent -or $parent -eq $probe) { $probe = ""; break }
            $tail = @(Split-Path -Leaf $probe) + $tail
            $probe = $parent
        }
        if (-not $probe) { break }
        $redirected = $false
        $check = $probe
        $subTail = @()
        while ($check) {
            $item = Get-Item -LiteralPath $check -Force -ErrorAction SilentlyContinue
            if ($item -and $item.LinkType -and $item.Target) {
                $tgt = @($item.Target | Where-Object { $_ } | Select-Object -First 1) -as [string]
                if ($tgt) {
                    if ($tgt.StartsWith('\\?\UNC\', [System.StringComparison]::OrdinalIgnoreCase)) {
                        $tgt = '\\' + $tgt.Substring(8)
                    } elseif ($tgt -match '^\\\\\?\\[A-Za-z]:') {
                        $tgt = $tgt.Substring(4)
                    } elseif ($tgt.StartsWith('\\?\')) {
                        $tgt = $tgt.Substring(4)
                    }
                    if ($tgt -match '^[A-Za-z]:$') { $tgt = $tgt + '\' }
                    if ($tgt -notmatch '^Volume\{' -and -not [System.IO.Path]::IsPathRooted($tgt)) {
                        $checkParent = Split-Path -Parent $check
                        if ($checkParent) { $tgt = Join-Path $checkParent $tgt }
                    }
                    $parts = @($subTail) + @($tail)
                    $joined = if ($parts.Count) { Join-Path $tgt ($parts -join '\') } else { $tgt }
                    if ($joined -match '^Volume\{') {
                        $cur = ('\\?\' + $joined).TrimEnd('\', '/')
                        break
                    }
                    try {
                        $cur = [System.IO.Path]::GetFullPath($joined).TrimEnd('\', '/')
                    } catch {
                        $cur = $joined.TrimEnd('\', '/')
                    }
                    $redirected = $true
                    break
                }
            }
            $parent = Split-Path -Parent $check
            if (-not $parent -or $parent -eq $check) { break }
            $subTail = @(Split-Path -Leaf $check) + $subTail
            $check = $parent
        }
        if (-not $redirected -or $cur -match '^\\\\\?\\Volume\{') { break }
    }
    return $cur
}

function Find-LarpSaves([string]$Root, [string]$GameDir = "") {
    $tid = Get-SaveTitleId $Root $GameDir
    $mine = [System.IO.Path]::GetFullPath((Join-Path $Root "data\$tid")).TrimEnd('\')
    $mineReal = Resolve-SaveRealPath $mine
    $backupsReal = Resolve-SaveRealPath (Join-Path $mine "save-backups")
    $found = [ordered]@{}
    $add = {
        param([string]$Dir, [string]$BuildLabel, [switch]$AllowBackup)
        if ([string]::IsNullOrWhiteSpace($Dir)) { return }
        try { $full = [System.IO.Path]::GetFullPath($Dir).TrimEnd('\') } catch { return }
        $real = Resolve-SaveRealPath $full
        $realKey = $real.ToLowerInvariant()
        if ($real -ieq $mineReal -or $found.Contains($realKey)) { return }
        if (-not $AllowBackup -and $backupsReal -and ($real -ieq $backupsReal -or $real.StartsWith($backupsReal + '\', [System.StringComparison]::OrdinalIgnoreCase))) { return }
        $s = Get-SaveSummary (Join-Path $full "saves")
        if ($s) {
            $found[$realKey] = [PSCustomObject]@{
                Path     = $full
                Build    = $BuildLabel
                Count    = $s.Count
                Modified = $s.Modified
            }
        }
    }

    $local = $env:LOCALAPPDATA
    $customLauncherDir = if ($env:LARP_LAUNCHER_DIR) { $env:LARP_LAUNCHER_DIR } elseif ($local) { Join-Path $local "larp-launcher" } else { "" }
    if ($customLauncherDir) {
        try {
            $ini = [System.IO.Path]::Combine($customLauncherDir, "launcher.ini")
            if ([System.IO.File]::Exists($ini)) {
                $dataLine = [System.IO.File]::ReadLines($ini) | Where-Object { $_.StartsWith("data_dir=") } | Select-Object -Last 1
                if ($dataLine) {
                    $customData = $dataLine.Substring("data_dir=".Length).Replace("\\", "\")
                    if ([System.IO.Path]::IsPathRooted($customData) -and $customData -notmatch '^[A-Za-z]:(?:$|[^\\/])') {
                        & $add ([System.IO.Path]::Combine($customData, $tid)) "Custom launcher data folder"
                    }
                }
            }
        } catch {}
    }

    if ($local -and (Test-Path -LiteralPath $local -PathType Container)) {
        & $add (Join-Path $local "larp\data\$tid") "larp default folder"
        foreach ($d in @(Get-ChildItem -LiteralPath $local -Directory -ErrorAction SilentlyContinue)) {
            $tag = "$($d.Name) (%LOCALAPPDATA%)"
            & $add (Join-Path $d.FullName "data\$tid") $tag
            & $add (Join-Path $d.FullName $tid) $tag
        }
    }
    if ($env:USERPROFILE) {
        $localLow = Join-Path $env:USERPROFILE "AppData\LocalLow"
        if (Test-Path -LiteralPath $localLow -PathType Container) {
            foreach ($d in @(Get-ChildItem -LiteralPath $localLow -Directory -ErrorAction SilentlyContinue)) {
                & $add (Join-Path $d.FullName "data\$tid") "$($d.Name) (LocalLow)"
                & $add (Join-Path $d.FullName $tid) "$($d.Name) (LocalLow)"
            }
        }
    }
    if ($env:APPDATA -and (Test-Path -LiteralPath $env:APPDATA -PathType Container)) {
        foreach ($d in @(Get-ChildItem -LiteralPath $env:APPDATA -Directory -ErrorAction SilentlyContinue)) {
            & $add (Join-Path $d.FullName "data\$tid") "$($d.Name) (%APPDATA%)"
            & $add (Join-Path $d.FullName $tid) "$($d.Name) (%APPDATA%)"
        }
    }

    $near = @((Split-Path -Parent $Root), [Environment]::GetFolderPath("Desktop"), [Environment]::GetFolderPath("MyDocuments"))
    if ($env:USERPROFILE) { $near += (Join-Path $env:USERPROFILE "Downloads") }
    if ($GameDir) { $near += $GameDir; $near += (Split-Path -Parent $GameDir) }
    foreach ($top in ($near | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique)) {
        $dirs = @(Get-Item -LiteralPath $top) + @(Get-ChildItem -LiteralPath $top -Directory -Recurse -Depth 3 -ErrorAction SilentlyContinue)
        foreach ($d in $dirs) {
            $t = Join-Path $d.FullName "data\$tid"
            if (Test-Path -LiteralPath (Join-Path $t "saves") -PathType Container) {
                & $add $t "Portable install: $($d.Name)"
            } elseif (Test-Path -LiteralPath (Join-Path $d.FullName "saves") -PathType Container) {
                $what = if ($d.Name -ieq $tid -and $d.Parent) { "Saves folder: $($d.Parent.Name)\$($d.Name)" } else { "Saves folder: $($d.Name)" }
                & $add $d.FullName $what
            }
        }
    }

    $backups = Join-Path $mine "save-backups"
    if (Test-Path -LiteralPath $backups -PathType Container) {
        foreach ($b in @(Get-ChildItem -LiteralPath $backups -Directory -ErrorAction SilentlyContinue)) {
            & $add $b.FullName "Backup before import ($($b.Name))" -AllowBackup
        }
    }
    return @($found.Values | Sort-Object { if ($_.Modified) { $_.Modified } else { [datetime]::MinValue } } -Descending)
}

function Remove-SaveDirForce([string]$DirPath) {
    if (-not (Test-Path -LiteralPath $DirPath)) { return }
    try {
        foreach ($item in @(Get-ChildItem -LiteralPath $DirPath -Recurse -Force -ErrorAction SilentlyContinue)) {
            if (($item.Attributes -band [System.IO.FileAttributes]::ReadOnly) -ne 0) {
                $item.Attributes = $item.Attributes -band (-bnot [System.IO.FileAttributes]::ReadOnly)
            }
        }
    } catch {}
    Remove-Item -LiteralPath $DirPath -Recurse -Force
}

function Copy-NormalizedSaves([string]$SrcSaves, [string]$DstSaves) {
    $userDir = Get-SaveUserDir $SrcSaves
    if (-not $userDir) { throw "No game saves found in $SrcSaves" }
    $userLeaf = Split-Path -Leaf $userDir
    if ($userLeaf -ieq $script:SaveUser) {
        Copy-Item -LiteralPath $SrcSaves -Destination $DstSaves -Recurse -Force
    } else {
        $dstUser = Join-Path $DstSaves $script:SaveUser
        New-Item -ItemType Directory -Path $dstUser -Force | Out-Null
        foreach ($child in @(Get-ChildItem -LiteralPath $userDir -Force -ErrorAction SilentlyContinue)) {
            Copy-Item -LiteralPath $child.FullName -Destination $dstUser -Recurse -Force
        }
    }
}

function Resolve-SaveSource([string]$PathValue, [string]$Stage = "") {
    $tid = Get-SaveTitleId
    $scid = Get-SaveScid $tid
    $getStageTitle = {
        if (-not $Stage) { $Stage = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-save-stage-" + [Guid]::NewGuid().ToString("N")) }
        Join-Path $Stage "title"
    }
    $from = $PathValue
    if ((Get-Item -LiteralPath $PathValue) -is [System.IO.FileInfo]) {
        if ([System.IO.Path]::GetExtension($PathValue) -ine ".zip") {
            throw "$([System.IO.Path]::GetFileName($PathValue)): choose a save folder or a .zip archive"
        }
        if (-not $Stage) { $Stage = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-save-stage-" + [Guid]::NewGuid().ToString("N")) }
        $from = Join-Path $Stage "unzipped"
        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $from) { Remove-SaveDirForce $from }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($PathValue, $from)
    }

    $dirs = @(Get-Item -LiteralPath $from) + @(Get-ChildItem -LiteralPath $from -Directory -Recurse -Depth 6 -ErrorAction SilentlyContinue) |
        Sort-Object { $_.FullName.Length }
    foreach ($d in $dirs) {
        $candSaves = Join-Path $d.FullName "saves"
        if ((Test-Path -LiteralPath $candSaves -PathType Container) -and (Get-SaveSummary $candSaves)) {
            $uDir = Get-SaveUserDir $candSaves
            if ($uDir -and ((Split-Path -Leaf $uDir) -ieq $script:SaveUser)) { return $d.FullName }
            $title = & $getStageTitle
            Remove-SaveDirForce $title
            New-Item -ItemType Directory -Path $title -Force | Out-Null
            Copy-NormalizedSaves $candSaves (Join-Path $title "saves")
            $sibStorage = Join-Path $d.FullName "storage"
            if (Test-Path -LiteralPath $sibStorage -PathType Container) {
                Copy-Item -LiteralPath $sibStorage -Destination (Join-Path $title "storage") -Recurse -Force
            }
            return $title
        }
        $into = $null; $what = $null
        if ($d.Name -ieq "saves" -and (Get-SaveSummary $d.FullName)) {
            $title = & $getStageTitle
            Remove-SaveDirForce $title
            New-Item -ItemType Directory -Path $title -Force | Out-Null
            Copy-NormalizedSaves $d.FullName (Join-Path $title "saves")
            if ($d.Parent) {
                $sibStorage = Join-Path $d.Parent.FullName "storage"
                if (Test-Path -LiteralPath $sibStorage -PathType Container) {
                    Copy-Item -LiteralPath $sibStorage -Destination (Join-Path $title "storage") -Recurse -Force
                }
            }
            return $title
        } elseif ($d.Name -match '^[0-9A-Fa-f]{16}$') {
            $hasContainers = @(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue |
                ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue } |
                Where-Object { (Test-SaveContainerDir $_) -and -not (Test-SettingsContainer $_.Name) }).Count -gt 0
            if ($hasContainers) {
                $into = "saves\$($script:SaveUser)"
                $what = @(Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue)
            }
        } elseif ($d.Name -ieq $scid) {
            $hasContainers = @(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue |
                Where-Object { (Test-SaveContainerDir $_) -and -not (Test-SettingsContainer $_.Name) }).Count -gt 0
            if ($hasContainers) { $into = "saves\$($script:SaveUser)"; $what = @($d) }
        } elseif ((Test-SaveContainerDir $d) -and -not (Test-SettingsContainer $d.Name)) {
            $into = "saves\$($script:SaveUser)\$scid"; $what = @($d)
        } else {
            $c = @(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue | Where-Object { Test-SaveContainerDir $_ })
            $nonSettings = @($c | Where-Object { -not (Test-SettingsContainer $_.Name) })
            if ($nonSettings.Count) { $into = "saves\$($script:SaveUser)\$scid"; $what = $c }
        }
        if ($into) {
            $title = & $getStageTitle
            Remove-SaveDirForce $title
            $to = Join-Path $title $into
            New-Item -ItemType Directory -Path $to -Force | Out-Null
            foreach ($w in $what) { Copy-Item -LiteralPath $w.FullName -Destination $to -Recurse -Force }
            if (Get-SaveSummary (Join-Path $title "saves")) { return $title }
        }
    }
    throw "No game saves found in $([System.IO.Path]::GetFileName($PathValue)) (expected saves\$($script:SaveUser) or save containers <name>~<16 hex>)."
}

function Test-GameProcessRunningForSaves {
    $running = @(Get-Process -Name "ButterCream", "ButterCream-diag", "larp", "larp-diag", "larp-bench" -ErrorAction SilentlyContinue)
    return ($running.Count -gt 0)
}

function Import-LarpSaves([string]$Root, [string]$Source, [switch]$ForceKeepLocalSettings) {
    $stage = ""
    try {
        if (Test-GameProcessRunningForSaves) {
            return [PSCustomObject]@{ Ok = $false; BackupPath = ""; Message = "The game is currently running. Close ButterCream before importing saves."; Lines = @() }
        }
        $tid = Get-SaveTitleId $Root
        $resolvedSrc = $Source
        if (-not (Test-Path -LiteralPath $Source)) {
            return [PSCustomObject]@{ Ok = $false; BackupPath = ""; Message = "Save source does not exist: $Source"; Lines = @() }
        }
        $srcItem = Get-Item -LiteralPath $Source -ErrorAction Stop
        if (($srcItem -is [System.IO.FileInfo]) -or -not (Get-SaveSummary (Join-Path $Source "saves"))) {
            $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-save-imp-" + [Guid]::NewGuid().ToString("N"))
            $resolvedSrc = Resolve-SaveSource -PathValue $Source -Stage $stage
        }
        if (-not (Get-SaveSummary (Join-Path $resolvedSrc "saves"))) {
            return [PSCustomObject]@{ Ok = $false; BackupPath = ""; Message = "No readable game saves in $Source"; Lines = @() }
        }

        $mine = Join-Path $Root "data\$tid"
        $mineFull = Resolve-SaveRealPath $mine
        $srcFull = Resolve-SaveRealPath $resolvedSrc
        $rawSrcFull = if ($srcItem -isnot [System.IO.FileInfo]) { Resolve-SaveRealPath $Source } else { "" }
        $mineSavesFull = Resolve-SaveRealPath (Join-Path $mine "saves")
        $srcSavesFull = Resolve-SaveRealPath (Join-Path $resolvedSrc "saves")
        if (($srcFull -ieq $mineFull) -or ($rawSrcFull -and $rawSrcFull -ieq $mineFull) -or ($srcSavesFull -and $srcSavesFull -ieq $mineSavesFull)) {
            return [PSCustomObject]@{ Ok = $false; BackupPath = ""; Message = "Selected folder is already this install's active saves folder."; Lines = @() }
        }

        New-Item -ItemType Directory -Path $mine -Force | Out-Null
        $stamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
        $backup = Join-Path $mine "save-backups\$stamp"
        $backupCreated = ""
        $lines = New-Object System.Collections.Generic.List[string]
        $parts = @("saves")
        if (Test-Path -LiteralPath (Join-Path $resolvedSrc "storage") -PathType Container) { $parts += "storage" }

        # Always back up existing saves before replacing anything
        foreach ($p in $parts) {
            $have = Join-Path $mine $p
            if (Test-Path -LiteralPath $have) {
                New-Item -ItemType Directory -Path $backup -Force | Out-Null
                Copy-Item -LiteralPath $have -Destination (Join-Path $backup $p) -Recurse -Force
            }
        }
        if (Test-Path -LiteralPath $backup -PathType Container) {
            $backupCreated = $backup
            $lines.Add("Backup saved to data\$tid\save-backups\$stamp")
        }

        foreach ($p in $parts) {
            $to = Join-Path $mine $p
            Remove-SaveDirForce $to
            if ($p -eq "saves") {
                Copy-NormalizedSaves (Join-Path $resolvedSrc "saves") $to
            } else {
                Copy-Item -LiteralPath (Join-Path $resolvedSrc $p) -Destination $to -Recurse -Force
            }
        }

        # Protect this install's existing SettingsProfileSettings* (never touches settings.ini)
        $savesDst = Join-Path $mine "saves"
        $oldSaves = Join-Path $backup "saves"
        $localSettings = if (Test-Path -LiteralPath $oldSaves -PathType Container) {
            @(Get-ChildItem -LiteralPath $oldSaves -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { Test-SettingsContainer $_.Name })
        } else { @() }

        if ($localSettings.Count -gt 0 -or $ForceKeepLocalSettings) {
            foreach ($s in @(Get-ChildItem -LiteralPath $savesDst -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { Test-SettingsContainer $_.Name })) {
                Remove-SaveDirForce $s.FullName
            }
            foreach ($s in $localSettings) {
                $rel = $s.FullName.Substring($oldSaves.Length).TrimStart('\')
                $dest = Join-Path $savesDst $rel
                New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
                Copy-Item -LiteralPath $s.FullName -Destination $dest -Recurse -Force
            }
            $lines.Add("Preserved this install's SettingsProfileSettings (settings.ini untouched).")
        } else {
            $importedSettings = @(Get-ChildItem -LiteralPath $savesDst -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { Test-SettingsContainer $_.Name })
            if ($importedSettings.Count -gt 0) {
                $lines.Add("Kept imported initial profile settings (skips first-time setup screens; settings.ini untouched).")
            }
        }

        $sum = Get-SaveSummary $savesDst
        if (-not $sum -or $sum.Count -le 0) {
            return [PSCustomObject]@{ Ok = $false; BackupPath = $backupCreated; Message = "Import finished with no readable saves in $savesDst"; Lines = $lines.ToArray() }
        }
        $lines.Add("Imported $($sum.Count) save slot(s) from $Source" + $(if ("storage" -in $parts) { " (+ local storage)" } else { "" }))
        return [PSCustomObject]@{
            Ok         = $true
            BackupPath = $backupCreated
            Message    = ($lines -join "`r`n")
            Lines      = $lines.ToArray()
        }
    } catch {
        return [PSCustomObject]@{
            Ok         = $false
            BackupPath = ""
            Message    = $_.Exception.Message
            Lines      = @()
        }
    } finally {
        if ($stage -and (Test-Path -LiteralPath $stage)) {
            Remove-SaveDirForce $stage
        }
    }
}

function Import-LarpSaveSlots([string]$Root, [string]$Source, [string[]]$SlotPaths) {
    if (Test-GameProcessRunningForSaves) { throw "The game is currently running. Close ButterCream before importing saves." }
    $tid = Get-SaveTitleId $Root
    $from = Join-Path $Source "saves"
    $srcUserDir = Get-SaveUserDir $from
    $srcUserLeaf = if ($srcUserDir) { Split-Path -Leaf $srcUserDir } else { $script:SaveUser }
    $mine = Join-Path $Root "data\$tid"
    $savesDst = Join-Path $mine "saves"
    if (((Resolve-SaveRealPath $Source) -ieq (Resolve-SaveRealPath $mine)) -or ((Resolve-SaveRealPath $from) -ieq (Resolve-SaveRealPath $savesDst))) {
        throw "Selected folder is already this install's active saves folder."
    }
    $lines = New-Object System.Collections.Generic.List[string]

    if (Test-Path -LiteralPath $savesDst -PathType Container) {
        $stamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
        $backup = Join-Path $mine "save-backups\$stamp"
        New-Item -ItemType Directory -Path $backup -Force | Out-Null
        Copy-Item -LiteralPath $savesDst -Destination (Join-Path $backup "saves") -Recurse -Force
        $lines.Add("Backup saved to data\$tid\save-backups\$stamp")
    }

    $fromFull = [System.IO.Path]::GetFullPath($from).TrimEnd('\')
    $n = 0
    foreach ($p in $SlotPaths) {
        $full = [System.IO.Path]::GetFullPath($p).TrimEnd('\')
        if (-not $full.StartsWith($fromFull + "\", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        $rel = $full.Substring($fromFull.Length + 1)
        if ($srcUserLeaf -ine $script:SaveUser -and $rel.StartsWith($srcUserLeaf + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
            $rel = $script:SaveUser + $rel.Substring($srcUserLeaf.Length)
        }
        $dest = Join-Path $savesDst $rel
        $parent = Split-Path -Parent $dest
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
        $slot = ([System.IO.Path]::GetFileName($full) -split '~', 2)[0]
        foreach ($old in @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue | Where-Object { ($_.Name -split '~', 2)[0] -ieq $slot })) {
            Remove-SaveDirForce $old.FullName
        }
        Copy-Item -LiteralPath $full -Destination $dest -Recurse -Force
        $n++
    }

    if ($srcUserDir) {
        $haveSettings = @(Get-ChildItem -LiteralPath $savesDst -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { Test-SettingsContainer $_.Name }).Count -gt 0
        $havePlayer = @(Get-ChildItem -LiteralPath $savesDst -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'Player*' -and (Test-SaveContainerDir $_) }).Count -gt 0
        foreach ($extra in @(Get-ChildItem -LiteralPath $srcUserDir -Directory -ErrorAction SilentlyContinue |
                ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue })) {
            $wantSettings = (-not $haveSettings) -and (Test-SettingsContainer $extra.Name)
            $wantPlayer = (-not $havePlayer) -and ($extra.Name -like 'Player*') -and (Test-SaveContainerDir $extra)
            if ($wantSettings -or $wantPlayer) {
                $rel = $extra.FullName.Substring($fromFull.Length + 1)
                if ($srcUserLeaf -ine $script:SaveUser -and $rel.StartsWith($srcUserLeaf + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
                    $rel = $script:SaveUser + $rel.Substring($srcUserLeaf.Length)
                }
                $dest = Join-Path $savesDst $rel
                New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null
                Copy-Item -LiteralPath $extra.FullName -Destination $dest -Recurse -Force
            }
        }
    }

    $srcStorage = Join-Path $Source "storage"
    $dstStorage = Join-Path $mine "storage"
    if ((Test-Path -LiteralPath $srcStorage -PathType Container) -and -not (Test-Path -LiteralPath $dstStorage)) {
        Copy-Item -LiteralPath $srcStorage -Destination $dstStorage -Recurse -Force
    }
    $lines.Add("Added $n save slot(s) from $Source while keeping your remaining slots.")
    return $lines.ToArray()
}

function Test-SaveFolderWritable([string]$DirPath) {
    if ([string]::IsNullOrWhiteSpace($DirPath) -or -not (Test-Path -LiteralPath $DirPath -PathType Container)) {
        return $false
    }
    $probe = Join-Path $DirPath (".bc-write-probe-" + [Guid]::NewGuid().ToString("N") + ".tmp")
    try {
        [System.IO.File]::WriteAllText($probe, "ok")
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        try { if (Test-Path -LiteralPath $probe -PathType Leaf) { Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue } } catch {}
        return $false
    }
}

# Non-destructive "Use this folder" adoption: verifies readable saves + writable folder without copying,
# moving, or deleting any existing saves or pre-update save backups.
function Use-ExistingSaveFolder([string]$CandidateDir) {
    if ([string]::IsNullOrWhiteSpace($CandidateDir)) {
        return [PSCustomObject]@{ Ok = $false; Path = ""; Count = 0; Modified = $null; Message = "No folder selected." }
    }
    $full = Resolve-SaveRealPath $CandidateDir
    if (-not $full -or -not (Test-Path -LiteralPath $full -PathType Container)) {
        return [PSCustomObject]@{ Ok = $false; Path = $CandidateDir; Count = 0; Modified = $null; Message = "Folder does not exist: $CandidateDir" }
    }
    $sumDirect = Get-SaveSummary $full
    $nestedSaves = Join-Path $full "saves"
    $sumNested = if (-not $sumDirect -and (Test-Path -LiteralPath $nestedSaves -PathType Container)) { Get-SaveSummary $nestedSaves } else { $null }
    $targetDir = if ($sumDirect) { $full } elseif ($sumNested) { $nestedSaves } else { "" }
    $sum = if ($sumDirect) { $sumDirect } else { $sumNested }
    if (-not $targetDir -or -not $sum -or $sum.Count -le 0) {
        return [PSCustomObject]@{ Ok = $false; Path = $full; Count = 0; Modified = $null; Message = "No readable story saves found in $full (or its saves\ subfolder)." }
    }
    if (-not (Test-SaveFolderWritable $targetDir)) {
        return [PSCustomObject]@{ Ok = $false; Path = $targetDir; Count = $sum.Count; Modified = $sum.Modified; Message = "Folder is not writable (write probe failed): $targetDir" }
    }
    return [PSCustomObject]@{
        Ok       = $true
        Path     = $targetDir
        Count    = $sum.Count
        Modified = $sum.Modified
        Message  = "Validated $($sum.Count) save slot(s) in $targetDir (no files moved or copied; existing backups untouched)."
    }
}

# ==============================================================================
# Auto Pre/Post-Play Save Backups (Q-3.1 / #1432: atomic SHA-256 dedup, max 10)
# ==============================================================================
function Get-SaveTreeDigest([string]$SavesDir) {
    if ([string]::IsNullOrWhiteSpace($SavesDir) -or -not (Test-Path -LiteralPath $SavesDir -PathType Container)) {
        return ""
    }
    $rootFull = [System.IO.Path]::GetFullPath($SavesDir).TrimEnd('\', '/')
    $files = @(Get-ChildItem -LiteralPath $SavesDir -Recurse -File -ErrorAction SilentlyContinue | Sort-Object { $_.FullName.ToLowerInvariant() })
    if ($files.Count -eq 0) { return "" }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $sb = New-Object System.Text.StringBuilder
        foreach ($f in $files) {
            $rel = $f.FullName.Substring($rootFull.Length).TrimStart('\', '/').Replace('\', '/')
            $fBytes = $null
            $fs = [System.IO.File]::Open($f.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                $fhBytes = $sha.ComputeHash($fs)
                $fhHex = ([System.BitConverter]::ToString($fhBytes)).Replace("-", "").ToLowerInvariant()
            } finally {
                $fs.Dispose()
            }
            [void]$sb.Append($rel).Append('|').Append([string]$f.Length).Append('|').Append($fhHex).Append("`n")
        }
        $treeBytes = [System.Text.Encoding]::UTF8.GetBytes($sb.ToString())
        $tHash = $sha.ComputeHash($treeBytes)
        return ([System.BitConverter]::ToString($tHash)).Replace("-", "").ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Invoke-AutoSaveBackup {
    param(
        [Parameter(Mandatory = $true)][string]$SavesDir,
        [Parameter(Mandatory = $true)][string]$BackupsRoot,
        [ValidateSet("pre", "post", "manual")][string]$Label = "pre",
        [int]$MaxAutoBackups = 10
    )
    if ([string]::IsNullOrWhiteSpace($SavesDir) -or -not (Test-Path -LiteralPath $SavesDir -PathType Container)) {
        return [PSCustomObject]@{ Ok = $false; Skipped = $true; Reason = "no_saves_dir"; BackupDir = ""; Digest = ""; PrunedCount = 0 }
    }
    $digest1 = ""
    try {
        $digest1 = Get-SaveTreeDigest -SavesDir $SavesDir
    } catch {
        return [PSCustomObject]@{ Ok = $false; Skipped = $true; Reason = "read_error: $($_.Exception.Message)"; BackupDir = ""; Digest = ""; PrunedCount = 0 }
    }
    if ([string]::IsNullOrWhiteSpace($digest1)) {
        return [PSCustomObject]@{ Ok = $true; Skipped = $true; Reason = "empty_saves"; BackupDir = ""; Digest = ""; PrunedCount = 0 }
    }

    if (-not (Test-Path -LiteralPath $BackupsRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $BackupsRoot -Force | Out-Null
    }

    # Skip duplicate if any existing automatic backup already holds this exact save snapshot
    $existingAuto = @(Get-ChildItem -LiteralPath $BackupsRoot -Directory -Filter "auto-*" -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    foreach ($ex in $existingAuto) {
        $dFile = Join-Path $ex.FullName ".bc-backup-digest"
        if (Test-Path -LiteralPath $dFile -PathType Leaf) {
            try {
                $prevDigest = ([System.IO.File]::ReadAllText($dFile, [System.Text.Encoding]::UTF8)).Trim().ToLowerInvariant()
                if ($prevDigest -eq $digest1) {
                    return [PSCustomObject]@{ Ok = $true; Skipped = $true; Reason = "unchanged"; BackupDir = $ex.FullName; Digest = $digest1; PrunedCount = 0 }
                }
            } catch {}
        }
    }

    $stamp = Get-Date -Format "yyyyMMdd-HHmmss-fff"
    $finalName = "auto-$Label-$stamp"
    $stageDir = Join-Path $BackupsRoot (".tmp-$finalName-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    $finalDir = Join-Path $BackupsRoot $finalName
    try {
        New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
        Copy-Item -Path (Join-Path $SavesDir "*") -Destination $stageDir -Recurse -Force -ErrorAction Stop
        # Re-hash source and staged copy so every retained backup represents one consistent moment
        $digest2 = Get-SaveTreeDigest -SavesDir $SavesDir
        $stageDigest = Get-SaveTreeDigest -SavesDir $stageDir
        if ($digest2 -ne $digest1 -or $stageDigest -ne $digest1) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
            return [PSCustomObject]@{ Ok = $false; Skipped = $true; Reason = "changed_during_copy"; BackupDir = ""; Digest = $digest1; PrunedCount = 0 }
        }
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Join-Path $stageDir ".bc-backup-digest"), ($digest1 + "`r`n"), $utf8NoBom)
        Move-Item -LiteralPath $stageDir -Destination $finalDir -Force -ErrorAction Stop
    } catch {
        if (Test-Path -LiteralPath $stageDir) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        return [PSCustomObject]@{ Ok = $false; Skipped = $false; Reason = "copy_failed: $($_.Exception.Message)"; BackupDir = ""; Digest = $digest1; PrunedCount = 0 }
    }

    # Prune ONLY oldest `auto-*` backups beyond $MaxAutoBackups (manual backups are never touched)
    $pruned = 0
    if ($MaxAutoBackups -gt 0) {
        $allAuto = @(Get-ChildItem -LiteralPath $BackupsRoot -Directory -Filter "auto-*" -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        if ($allAuto.Count -gt $MaxAutoBackups) {
            for ($i = $MaxAutoBackups; $i -lt $allAuto.Count; $i++) {
                try {
                    Remove-Item -LiteralPath $allAuto[$i].FullName -Recurse -Force -ErrorAction Stop
                    $pruned++
                } catch {}
            }
        }
    }

    return [PSCustomObject]@{
        Ok          = $true
        Skipped     = $false
        Reason      = "created"
        BackupDir   = $finalDir
        Digest      = $digest1
        PrunedCount = $pruned
    }
}
