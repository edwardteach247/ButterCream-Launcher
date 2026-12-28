# ButterCream Play Report Analyzer & GitHub Issue Composer (launcher\bin\play-report.ps1)
# Builds lightweight, privacy-scrubbed session summaries (FPS, frame times, VRAM/RAM,
# settings, crash frequency across recent sessions, satisfaction, and checklist status)
# directly from local PC logs without creating or uploading .zip bundles.
#
# Windows PowerShell 5.1 compatible.

$script:bcPrCmdOk = @{}
function Test-BcPrCmd([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($script:bcPrCmdOk.ContainsKey($Name)) { return $true }
    if ($null -ne (Get-Command $Name -CommandType Function,Cmdlet -ErrorAction SilentlyContinue)) {
        $script:bcPrCmdOk[$Name] = $true
        return $true
    }
    return $false
}

function Invoke-PlayReportScrub([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    if (Test-BcPrCmd "Scrub-LogTextForPrivacy") {
        return (Scrub-LogTextForPrivacy $Text)
    }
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
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])(LARP_OWNED\s*[:=]\s*)([^\r\n]+)', '${1}[REDACTED_STORE_ID]')
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])(owned\s*[:=]\s*)\[(?:\s*[^\s\]]+[^\r\n\]]*)\]', '${1}[REDACTED_STORE_ID]')
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])((?:sku_)?store_id|product_id|entitlement(?:s|_id|_token)?)(\s*[:=]\s*)\[(?:\s*[^\s\]]+[^\r\n\]]*)\]', '${1}${2}[REDACTED_STORE_ID]')
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])((?:sku_)?store_id|product_id|entitlement(?:s|_id|_token)?)(\s*[:=]\s*)Some\(\s*(?:"[^"\r\n]*"|''[^''\r\n]*''|[^\s\)\r\n]+)\s*\)', '${1}${2}Some([REDACTED_STORE_ID])')
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])((?:sku_)?store_id|product_id|entitlement(?:s|_id|_token)?)(\s*[:=]\s*)"[^"\r\n]+"', '${1}${2}"[REDACTED_STORE_ID]"')
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])((?:sku_)?store_id|product_id|entitlement(?:s|_id|_token)?)(\s*[:=]\s*)''[^''\r\n]+''', '${1}${2}''[REDACTED_STORE_ID]''')
        $out = [Regex]::Replace($out, '(?i)(?<![A-Za-z0-9_])((?:sku_)?store_id|product_id|entitlement(?:s|_id|_token)?)(\s*[:=]\s*)(?!\[REDACTED_STORE_ID\]|Some\(|"|''|\s)([^\s,;\]\)}]+)', '${1}${2}[REDACTED_STORE_ID]')
    } catch {}
    return $out
}

function Limit-PlayReportUtf8Bytes([string]$Text, [int]$MaxBytes) {
    if (Test-BcPrCmd "Limit-Utf8Bytes") {
        return (Limit-Utf8Bytes $Text $MaxBytes)
    }
    if ([string]::IsNullOrEmpty($Text) -or $MaxBytes -le 0) { return "" }
    $utf8 = [System.Text.Encoding]::UTF8
    if ($utf8.GetByteCount($Text) -le $MaxBytes) { return $Text }
    $ell = "..."
    $budget = [Math]::Max(0, $MaxBytes - $utf8.GetByteCount($ell))
    $sb = New-Object System.Text.StringBuilder
    $used = 0
    for ($i = 0; $i -lt $Text.Length; $i++) {
        $ch = $Text.Substring($i, 1)
        $cb = $utf8.GetByteCount($ch)
        if (($used + $cb) -gt $budget) { break }
        [void]$sb.Append($ch)
        $used += $cb
    }
    return ($sb.ToString() + $ell)
}

function Format-PlayReportNumber([double]$Value, [int]$Decimals = 1) {
    $fmt = "0"
    if ($Decimals -gt 0) { $fmt = "0." + ("0" * $Decimals) }
    return $Value.ToString($fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

function Get-PlayReportPerfQualityName([string]$Code) {
    switch ($Code.Trim()) {
        "0" { return "Performance" }
        "1" { return "Balanced" }
        "2" { return "Quality" }
        "3" { return "Ultra Performance" }
        "4" { return "Ultra Quality" }
        "5" { return "Native / DLAA" }
        default { return "" }
    }
}

function ConvertFrom-PlayReportLogName([string]$FileName) {
    $meta = [PSCustomObject]@{
        SessionId   = ""
        Timestamp   = ""
        Preset      = ""
        Channel     = "release"
        DiagProfile = "none"
    }
    if ($FileName -match '^buttercre(?:am|me)-LITE-([a-z0-9-]+)-([a-z0-9]+)-(\d{8}-\d{6})\.log$') {
        $meta.DiagProfile = $Matches[1].Replace("-", "+")
        $meta.Preset = $Matches[2]
        $meta.SessionId = $Matches[3]
        $meta.Channel = "release"
    } elseif ($FileName -match '^buttercre(?:am|me)-DIAG-([a-z0-9]+)-(\d{8}-\d{6})\.log$') {
        $meta.DiagProfile = "full"
        $meta.Preset = $Matches[1]
        $meta.SessionId = $Matches[2]
        $meta.Channel = "diag"
    } elseif ($FileName -match '^buttercre(?:am|me)-([a-z0-9]+)-(\d{8}-\d{6})\.log$') {
        $meta.Preset = $Matches[1]
        $meta.SessionId = $Matches[2]
        $meta.Channel = "release"
    }
    if ($meta.SessionId -match '^(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})$') {
        $meta.Timestamp = "$($Matches[1])-$($Matches[2])-$($Matches[3]) $($Matches[4]):$($Matches[5]):$($Matches[6])"
    }
    return $meta
}

function Test-PlayReportHeaderHasCrash([string]$LogPath) {
    # Quick scan of the tail of a log to detect non-zero exit / panic / device loss when no history row exists.
    $res = [PSCustomObject]@{
        Crashed  = $false
        Clean    = $false
        ExitHex  = ""
        Build    = ""
        Duration = 0.0
    }
    if ([string]::IsNullOrWhiteSpace($LogPath) -or -not (Test-Path -LiteralPath $LogPath -PathType Leaf)) { return $res }
    $fs = $null
    $sr = $null
    try {
        $fi = Get-Item -LiteralPath $LogPath -ErrorAction Stop
        $fs = [System.IO.File]::Open($LogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 16384)
        $firstTs = $null
        $lastTs = $null
        for ($i = 0; $i -lt 25; $i++) {
            $ln = $sr.ReadLine()
            if ($null -eq $ln) { break }
            if ($ln.IndexOf([char]27) -ge 0) { $ln = [Regex]::Replace($ln, '\x1b\[[0-9;]*m', '') }
            if (-not $res.Build -and $ln -match 'Build\s*:\s*tag=([^\s]+)(?:\s+commit=([^\s]+))?') {
                $t = $Matches[1].Trim()
                $c = if ($Matches.Count -gt 2 -and $Matches[2]) { $Matches[2].Trim() } else { "" }
                $res.Build = if ($c -and $c -notmatch '^(?i)unknown$') { "$t ($c)" } else { $t }
            }
            if ($ln -match '^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z)') {
                try { $firstTs = [DateTimeOffset]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture) } catch {}
                if ($null -ne $firstTs) { break }
            }
        }
        $tailStart = [Math]::Max([int64]0, ($fi.Length - 24576))
        $fs.Position = $tailStart
        $tailText = $sr.ReadToEnd()
        $tailLines = $tailText -split "\r?\n"
        for ($ti = $tailLines.Length - 1; $ti -ge 0; $ti--) {
            $tl = $tailLines[$ti]
            if ($tl.IndexOf([char]27) -ge 0) { $tl = [Regex]::Replace($tl, '\x1b\[[0-9;]*m', '') }
            if ($null -eq $lastTs -and $tl -match '^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z)') {
                try { $lastTs = [DateTimeOffset]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture) } catch {}
            }
            if (-not $res.ExitHex -and $tl -match 'exited with code\s+(-?\d+)\s*\((0x[0-9A-Fa-f]+)\)') {
                $codeVal = 0
                try { $codeVal = [int]$Matches[1] } catch {}
                $res.ExitHex = $Matches[2].ToUpperInvariant()
                if ($codeVal -eq 0) { $res.Clean = $true }
                elseif ($codeVal -ne -1073741510) { $res.Crashed = $true }
            }
            if (-not $res.Crashed -and $tl -match 'DXGI_ERROR_DEVICE_REMOVED|DXGI_ERROR_DEVICE_HUNG|0x887A0005|0x887A0006|0x8007000E|thread\s+.*\s+panicked|FATAL\s+') {
                $res.Crashed = $true
                if (-not $res.ExitHex -and $tl -match '(0x[0-9A-Fa-f]{8})') {
                    $res.ExitHex = $Matches[1].ToUpperInvariant()
                }
            }
            if (-not $res.Clean -and -not $res.Crashed -and $tl -match 'title:\s*ending\s*\(suspended\)|tour finished.*closing cleanly') {
                $res.Clean = $true
            }
        }
        if ($null -ne $firstTs -and $null -ne $lastTs -and $lastTs -gt $firstTs) {
            $res.Duration = ($lastTs - $firstTs).TotalMinutes
        }
    } catch {} finally {
        if ($sr) { try { $sr.Dispose() } catch {} }
        if ($fs) { try { $fs.Dispose() } catch {} }
    }
    return $res
}

function Get-RecentPlaySessions {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [int]$MaxSessions = 20,
        [int]$HistoryScanLimit = 30
    )
    $logsRoot = Join-Path $RootDir "logs"
    $histFile = Join-Path $logsRoot "session-history.jsonl"
    $lastSessFile = Join-Path $logsRoot "last-session.json"
    $lastCrashFile = Join-Path $logsRoot "last-crash.json"
    $crashesLogFile = Join-Path $RootDir "data\7952987A\crashes.log"

    $sessions = New-Object System.Collections.Generic.List[object]
    $seenLogPaths = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $seenSessionIds = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    $histRows = New-Object System.Collections.Generic.List[object]
    if (Test-Path -LiteralPath $histFile -PathType Leaf) {
        try {
            $rawLines = @(Get-Content -LiteralPath $histFile -ErrorAction Stop | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
            for ($i = $rawLines.Count - 1; $i -ge 0 -and $histRows.Count -lt $HistoryScanLimit; $i--) {
                try {
                    $obj = $rawLines[$i] | ConvertFrom-Json
                    if ($obj) { $histRows.Add($obj) }
                } catch {}
            }
        } catch {}
    }

    $histByLog = @{}
    $histById = @{}
    foreach ($hr in $histRows) {
        $lf = if ($hr.PSObject.Properties['logFile'] -and $hr.logFile) { [string]$hr.logFile } else { "" }
        $sid = if ($hr.PSObject.Properties['sessionId'] -and $hr.sessionId) { [string]$hr.sessionId } else { "" }
        if ($lf -and -not $histByLog.ContainsKey($lf.ToLowerInvariant())) { $histByLog[$lf.ToLowerInvariant()] = $hr }
        if ($sid -and -not $histById.ContainsKey($sid.ToLowerInvariant())) { $histById[$sid.ToLowerInvariant()] = $hr }
    }

    $lastSessObj = $null
    if (Test-Path -LiteralPath $lastSessFile -PathType Leaf) {
        try { $lastSessObj = Get-Content -LiteralPath $lastSessFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
    }
    $lastCrashObj = $null
    if (Test-Path -LiteralPath $lastCrashFile -PathType Leaf) {
        try { $lastCrashObj = Get-Content -LiteralPath $lastCrashFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch {}
    }

    $crashTotal = 0
    $cleanTotal = 0
    $ctrlCTotal = 0
    $unknownTotal = 0
    $codesCount = @{}
    $totalTracked = 0

    $recordOutcome = {
        param([bool]$Crashed, [bool]$Clean, [bool]$CtrlC, [string]$CodeHex)
        $script:prStatTotal++
        if ($CtrlC) { $script:prStatCtrlC++ }
        elseif ($Crashed) {
            $script:prStatCrash++
            $ck = if ($CodeHex -and $CodeHex -notmatch '^0x0+$') {
                if ($CodeHex -match '^(?i)0x([0-9a-f]+)$') { "0x" + $Matches[1].ToUpperInvariant() } else { $CodeHex }
            } else { "Crash" }
            if (-not $script:prStatCodes.ContainsKey($ck)) { $script:prStatCodes[$ck] = 0 }
            $script:prStatCodes[$ck]++
        } elseif ($Clean) { $script:prStatClean++ }
        else { $script:prStatUnk++ }
    }

    $script:prStatTotal = 0
    $script:prStatCrash = 0
    $script:prStatClean = 0
    $script:prStatCtrlC = 0
    $script:prStatUnk = 0
    $script:prStatCodes = @{}

    # 1. Include session-history.jsonl rows first (most authoritative exit-code source)
    foreach ($hr in $histRows) {
        $lf = if ($hr.PSObject.Properties['logFile'] -and $hr.logFile) { [string]$hr.logFile } else { "" }
        $sid = if ($hr.PSObject.Properties['sessionId'] -and $hr.sessionId) { [string]$hr.sessionId } else { "" }
        $csv = if ($hr.PSObject.Properties['frameCsvFile'] -and $hr.frameCsvFile) { [string]$hr.frameCsvFile } else { "" }
        $exCode = if ($hr.PSObject.Properties['exitCode'] -and $null -ne $hr.exitCode) { [int]$hr.exitCode } else { 0 }
        $exHex = if ($hr.PSObject.Properties['exitHex'] -and $hr.exitHex) { [string]$hr.exitHex } else { "" }
        $isCtrlC = ($exCode -eq -1073741510 -or $exHex -ieq "0xC000013A")
        $isCrash = [bool]($hr.PSObject.Properties['crashed'] -and $hr.crashed) -and (-not $isCtrlC)
        $isClean = (-not $isCrash -and -not $isCtrlC -and $exCode -eq 0)
        $durMin = if ($hr.PSObject.Properties['durationMin'] -and $null -ne $hr.durationMin) { [double]$hr.durationMin } else { 0.0 }
        $bStr = if ($hr.PSObject.Properties['build'] -and $hr.build) { [string]$hr.build } else { "" }
        $tsStr = if ($hr.PSObject.Properties['timestamp'] -and $hr.timestamp) { [string]$hr.timestamp } else { "" }
        $prStr = if ($hr.PSObject.Properties['preset'] -and $hr.preset) { [string]$hr.preset } else { "" }
        $dpStr = if ($hr.PSObject.Properties['diagProfile'] -and $hr.diagProfile) { [string]$hr.diagProfile } else { "none" }
        $chStr = if ($hr.PSObject.Properties['channel'] -and $hr.channel) { [string]$hr.channel } else { "release" }
        $cTitle = if ($hr.PSObject.Properties['crashTitle'] -and $hr.crashTitle) { [string]$hr.crashTitle } else { "" }

        if ($lf) { [void]$seenLogPaths.Add($lf) }
        if ($sid) { [void]$seenSessionIds.Add($sid) }
        & $recordOutcome $isCrash $isClean $isCtrlC $exHex

        if ($sessions.Count -lt $MaxSessions) {
            $statusTxt = if ($isCrash) { if ($exHex) { "CRASH ($exHex)" } else { "CRASH" } } elseif ($isCtrlC) { "Closed (Ctrl+C)" } else { "Clean" }
            $tShort = if ($tsStr.Length -ge 16) { $tsStr.Substring(0, 16) } elseif ($tsStr) { $tsStr } else { $sid }
            $durTag = if ($durMin -gt 0.1) { " | " + (Format-PlayReportNumber $durMin 1) + "m" } else { "" }
            $sessions.Add([PSCustomObject]@{
                SessionId    = $sid
                Timestamp    = $tsStr
                Build        = $bStr
                Preset       = $prStr
                Channel      = $chStr
                DiagProfile  = $dpStr
                ExitCode     = $exCode
                ExitHex      = $exHex
                Crashed      = $isCrash
                Clean        = $isClean
                CtrlC        = $isCtrlC
                CrashTitle   = $cTitle
                DurationMin  = $durMin
                LogFile      = $lf
                FrameCsvFile = $csv
                HasCsv       = [bool]($csv -and (Test-Path -LiteralPath $csv -PathType Leaf))
                HasLog       = [bool]($lf -and (Test-Path -LiteralPath $lf -PathType Leaf))
                Source       = "history"
                Display      = "$tShort | $prStr | $statusTxt$durTag"
            })
        }
    }

    # 2. Scan existing buttercream-*.log and legacy buttercreme-*.log files (fills in pre-history sessions & matches CSVs)
    if (Test-Path -LiteralPath $logsRoot -PathType Container) {
        $logFiles = @(Get-ChildItem -LiteralPath $logsRoot -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^buttercre(?:am|me)-.*\.log$' } |
            Sort-Object LastWriteTime -Descending | Select-Object -First $HistoryScanLimit)
        foreach ($lf in $logFiles) {
            $meta = ConvertFrom-PlayReportLogName $lf.Name
            if ($seenLogPaths.Contains($lf.FullName)) { continue }
            if ($meta.SessionId -and $seenSessionIds.Contains($meta.SessionId)) { continue }
            if ($script:prStatTotal -ge $HistoryScanLimit) { break }

            [void]$seenLogPaths.Add($lf.FullName)
            if ($meta.SessionId) { [void]$seenSessionIds.Add($meta.SessionId) }

            # Match sibling frametimes CSV
            $csvCand = Join-Path $logsRoot ([System.IO.Path]::GetFileNameWithoutExtension($lf.Name) + "-frametimes.csv")
            if (-not (Test-Path -LiteralPath $csvCand -PathType Leaf)) { $csvCand = "" }

            $isLastSess = ($lastSessObj -and $lastSessObj.PSObject.Properties['logFile'] -and ([string]$lastSessObj.logFile -ieq $lf.FullName))
            $quick = Test-PlayReportHeaderHasCrash $lf.FullName
            $exCode = 0
            $exHex = $quick.ExitHex
            $isCrash = $quick.Crashed
            $isClean = $quick.Clean
            $isCtrlC = $false
            $cTitle = ""
            $bStr = $quick.Build
            $tsStr = if ($meta.Timestamp) { $meta.Timestamp } else { $lf.LastWriteTime.ToString("yyyy-MM-dd HH:mm:ss") }
            $prStr = $meta.Preset
            $dpStr = $meta.DiagProfile
            $chStr = $meta.Channel

            if ($isLastSess) {
                $exCode = if ($lastSessObj.PSObject.Properties['exitCode'] -and $null -ne $lastSessObj.exitCode) { [int]$lastSessObj.exitCode } else { 0 }
                if ($lastSessObj.PSObject.Properties['exitHex'] -and $lastSessObj.exitHex) { $exHex = [string]$lastSessObj.exitHex }
                $isCtrlC = ($exCode -eq -1073741510 -or $exHex -ieq "0xC000013A")
                $isCrash = [bool]($lastSessObj.PSObject.Properties['crashed'] -and $lastSessObj.crashed) -and (-not $isCtrlC)
                $isClean = (-not $isCrash -and -not $isCtrlC -and $exCode -eq 0)
                if ($lastSessObj.PSObject.Properties['build'] -and $lastSessObj.build) { $bStr = [string]$lastSessObj.build }
                if ($lastSessObj.PSObject.Properties['timestamp'] -and $lastSessObj.timestamp) { $tsStr = [string]$lastSessObj.timestamp }
                if ($lastSessObj.PSObject.Properties['preset'] -and $lastSessObj.preset) { $prStr = [string]$lastSessObj.preset }
                if ($lastSessObj.PSObject.Properties['diagProfile'] -and $lastSessObj.diagProfile) { $dpStr = [string]$lastSessObj.diagProfile }
                if ($lastSessObj.PSObject.Properties['channel'] -and $lastSessObj.channel) { $chStr = [string]$lastSessObj.channel }
                if (-not $csvCand -and $lastSessObj.PSObject.Properties['frameCsvFile'] -and $lastSessObj.frameCsvFile) {
                    $csvCand = [string]$lastSessObj.frameCsvFile
                }
                if ($isCrash -and $lastCrashObj -and $lastCrashObj.PSObject.Properties['logFile'] -and ([string]$lastCrashObj.logFile -ieq $lf.FullName)) {
                    if ($lastCrashObj.PSObject.Properties['title'] -and $lastCrashObj.title) { $cTitle = [string]$lastCrashObj.title }
                }
            }

            & $recordOutcome $isCrash $isClean $isCtrlC $exHex

            if ($sessions.Count -lt $MaxSessions) {
                $statusTxt = if ($isCrash) { if ($exHex) { "CRASH ($exHex)" } else { "CRASH" } } elseif ($isCtrlC) { "Closed (Ctrl+C)" } elseif ($isClean) { "Clean" } else { "Logged" }
                $tShort = if ($tsStr.Length -ge 16) { $tsStr.Substring(0, 16) } else { $tsStr }
                $durTag = if ($quick.Duration -gt 0.1) { " | " + (Format-PlayReportNumber $quick.Duration 1) + "m" } else { "" }
                $pDisp = if ($prStr) { $prStr } else { "default" }
                $sessions.Add([PSCustomObject]@{
                    SessionId    = $meta.SessionId
                    Timestamp    = $tsStr
                    Build        = $bStr
                    Preset       = $prStr
                    Channel      = $chStr
                    DiagProfile  = $dpStr
                    ExitCode     = $exCode
                    ExitHex      = $exHex
                    Crashed      = $isCrash
                    Clean        = $isClean
                    CtrlC        = $isCtrlC
                    CrashTitle   = $cTitle
                    DurationMin  = $quick.Duration
                    LogFile      = $lf.FullName
                    FrameCsvFile = $csvCand
                    HasCsv       = [bool]($csvCand -and (Test-Path -LiteralPath $csvCand -PathType Leaf))
                    HasLog       = $true
                    Source       = "log-scan"
                    Display      = "$tShort | $pDisp | $statusTxt$durTag"
                })
            }
        }
    }

    # Count structured crash blocks in crashes.log as extra context (never double-counted into session denominator)
    $crashesLogEntries = 0
    if (Test-Path -LiteralPath $crashesLogFile -PathType Leaf) {
        try {
            $fsC = [System.IO.File]::Open($crashesLogFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $srC = New-Object System.IO.StreamReader($fsC, [System.Text.Encoding]::UTF8, $true, 8192)
            try {
                while ($null -ne ($cl = $srC.ReadLine())) {
                    if ($cl -match '^unix time \d+') { $crashesLogEntries++ }
                }
            } finally { $srC.Dispose(); $fsC.Dispose() }
        } catch {}
    }

    $totalTracked = $script:prStatTotal
    $crashTotal = $script:prStatCrash
    $cleanTotal = $script:prStatClean
    $ctrlCTotal = $script:prStatCtrlC
    $unknownTotal = $script:prStatUnk
    $codesCount = $script:prStatCodes

    $sortedCodes = @($codesCount.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Key) x$($_.Value)" })
    $denom = [Math]::Max(0, ($totalTracked - $ctrlCTotal))
    $ratePct = if ($denom -gt 0) { [Math]::Round(($crashTotal * 100.0) / $denom, 1) } else { 0.0 }
    $crashSummary = if ($totalTracked -eq 0) {
        "No recent session logs found yet"
    } elseif ($denom -eq 0) {
        "$totalTracked session(s) closed via Ctrl+C (no crash data)"
    } else {
        $base = if ($crashTotal -eq 0) {
            "0 crashes across $denom recent session(s) (0%)"
        } elseif ($crashTotal -eq 1) {
            "1 crash in $denom recent session(s) (" + (Format-PlayReportNumber $ratePct 1) + "%)"
        } else {
            "$crashTotal crashes in $denom recent session(s) (" + (Format-PlayReportNumber $ratePct 1) + "%)"
        }
        if ($sortedCodes.Count -gt 0) { $base += " - " + ($sortedCodes -join ", ") }
        if ($crashesLogEntries -gt 0 -and $crashTotal -eq 0) {
            $base += " ($crashesLogEntries older entry/entries in crashes.log)"
        }
        $base
    }

    # Sort sessions newest first by timestamp string (ISO yyyy-MM-dd HH:mm:ss)
    $sortedSessions = @($sessions | Sort-Object Timestamp -Descending)

    return [PSCustomObject]@{
        Sessions            = $sortedSessions
        TotalTracked        = $totalTracked
        EvaluatedSessions   = $denom
        CrashCount          = $crashTotal
        CleanCount          = $cleanTotal
        CtrlCCount          = $ctrlCTotal
        UnknownCount        = $unknownTotal
        CrashRatePct        = $ratePct
        CrashesByCode       = @($sortedCodes)
        CrashesLogEntries   = $crashesLogEntries
        CrashSummaryLine    = $crashSummary
        HasHistoryJsonl     = (Test-Path -LiteralPath $histFile -PathType Leaf)
    }
}

function Get-PlayReportMetrics {
    param(
        [object]$Session = $null,
        [object]$CrashStats = $null,
        [object]$GpuInfo = $null,
        [string]$CpuLabel = "",
        [double]$RamGb = 0.0,
        [string]$OsLabel = "",
        [string]$LauncherVersion = "",
        [string]$InstalledBuild = ""
    )
    $m = [PSCustomObject]@{
        Build            = ""
        LauncherVersion  = $LauncherVersion
        SessionTimestamp = ""
        Channel          = "release"
        DiagProfile      = "none"
        Preset           = ""
        ConsoleProfile   = ""
        GpuName          = if ($GpuInfo -and $GpuInfo.Name) { [string]$GpuInfo.Name } else { "Unknown GPU" }
        GpuVramGb        = if ($GpuInfo -and $GpuInfo.VramGb) { [double]$GpuInfo.VramGb } else { 0.0 }
        GpuDriver        = ""
        CpuLabel         = $CpuLabel
        RamGb            = $RamGb
        OsLabel          = $OsLabel
        ScreenRes        = ""
        RenderRes        = ""
        OutputRes        = ""
        SwapChainRes     = ""
        OversizedSwap    = $false
        DisplayMode      = ""
        Upscaler         = ""
        UpscalerMode     = ""
        UpscalerPreset   = ""
        RayRecon         = $false
        FrameGen         = "off"
        RayTracing       = ""
        FrameRateCap     = ""
        ModsText         = "None"
        ShaderCacheNote  = ""
        FirstLaunchGuess = ""
        TotalMin         = 0.0
        GameplayMin      = 0.0
        Crashed          = $false
        CtrlC            = $false
        ExitHex          = ""
        ExitCode         = 0
        CrashTitle       = ""
        FpsSource        = "none"
        SampleCount      = 0
        AvgFps           = 0.0
        MedFps           = 0.0
        Low1Fps          = 0.0
        MedMs            = 0.0
        P95Ms            = 0.0
        P99Ms            = 0.0
        WorstMs          = 0.0
        Hitches33        = 0
        HitchThresholdMs = 33
        Hitches100       = 0
        VramAvgMb        = 0
        VramPeakMb       = 0
        VramBudgetMb     = 0
        SharedPeakMb     = 0
        PrivatePeakMb    = 0
        WorkingPeakMb    = 0
        ErrorLines       = 0
        MipsTrimWarns    = 0
        ShaderHeapWarn   = $false
        DevModeOffWarn   = $false
        DroppedNoPso     = 0
        CrashSummaryLine = if ($CrashStats) { [string]$CrashStats.CrashSummaryLine } else { "" }
        CrashCount       = if ($CrashStats) { [int]$CrashStats.CrashCount } else { 0 }
        EvaluatedCount   = if ($CrashStats) { [int]$CrashStats.EvaluatedSessions } else { 0 }
    }

    if ($Session) {
        $m.SessionTimestamp = [string]$Session.Timestamp
        $m.Channel = [string]$Session.Channel
        $m.DiagProfile = [string]$Session.DiagProfile
        $m.Preset = [string]$Session.Preset
        $m.Crashed = [bool]$Session.Crashed
        $m.CtrlC = [bool]$Session.CtrlC
        $m.ExitCode = [int]$Session.ExitCode
        $m.ExitHex = [string]$Session.ExitHex
        $m.CrashTitle = [string]$Session.CrashTitle
        $m.TotalMin = [double]$Session.DurationMin
        if ($Session.Build) { $m.Build = [string]$Session.Build }
    }
    if (-not $m.Build -and $InstalledBuild) { $m.Build = $InstalledBuild }

    # 1. Stream-parse session .log (memory-safe even for 30+ MB Lite-Diag logs)
    $logPath = if ($Session -and $Session.LogFile) { [string]$Session.LogFile } else { "" }
    $logHostFps = New-Object System.Collections.Generic.List[double]
    $logHostMs = New-Object System.Collections.Generic.List[double]
    $logFtSamples = New-Object System.Collections.Generic.List[object]
    $vramLocals = New-Object System.Collections.Generic.List[int]
    $vramSharedMax = 0
    $privMax = 0
    $wsMax = 0
    $firstTs = $null
    $lastTs = $null
    $modsLoaded = New-Object System.Collections.Generic.List[string]

    if ($logPath -and (Test-Path -LiteralPath $logPath -PathType Leaf)) {
        $fs = $null
        $sr = $null
        try {
            $fs = [System.IO.File]::Open($logPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 65536)
            $lineIdx = 0
            while ($null -ne ($ln = $sr.ReadLine())) {
                $lineIdx++
                if ($ln.IndexOf([char]27) -ge 0) { $ln = [Regex]::Replace($ln, '\x1b\[[0-9;]*m', '') }
                if ($lineIdx -le 45) {
                    if ($ln -match 'Build\s*:\s*tag=([^\s]+)(?:\s+commit=([^\s]+))?') {
                        $t = $Matches[1].Trim()
                        $c = if ($Matches.Count -gt 2 -and $Matches[2]) { $Matches[2].Trim() } else { "" }
                        if ($t -and $t -notmatch '^(?i)unknown$') {
                            $m.Build = if ($c -and $c -notmatch '^(?i)unknown$') { "$t ($c)" } else { $t }
                        }
                    } elseif ($ln -match 'Mode\s*:\s*--console\s+([a-z0-9-]+)') {
                        switch ($Matches[1].ToLowerInvariant()) {
                            "series-x" { $m.ConsoleProfile = "Xbox Series X" }
                            "series-s" { $m.ConsoleProfile = "Xbox Series S" }
                            "ps5-pro"  { $m.ConsoleProfile = "PS5 Pro" }
                            default    { $m.ConsoleProfile = $Matches[1] }
                        }
                    } elseif (-not $m.Preset -and $ln -match 'Preset\s*:\s*(.+)$') {
                        $m.Preset = $Matches[1].Trim()
                    }
                }
                if ($ln -match '^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z)') {
                    if ($null -eq $firstTs) {
                        try { $firstTs = [DateTimeOffset]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture) } catch {}
                    }
                    # Save raw timestamp string cheaply; parse lastTs after loop if needed
                    $lastTsRaw = $Matches[1]
                }
                if ($ln.Contains("host GPU:")) {
                    if ($ln -match 'host GPU:\s*(?:NVIDIA|AMD|Intel)?\s*([^,(]+?)\s*\(vendor\s+0x[0-9a-f]+.*?driver\s+([^;]+);.*?(\d+)\s*MiB own memory') {
                        $m.GpuName = ($Matches[1] -replace '\s+', ' ').Trim()
                        $m.GpuDriver = $Matches[2].Trim()
                        $m.GpuVramGb = [Math]::Round(([double]$Matches[3] / 1024.0), 1)
                    } elseif ($ln -match 'host GPU:\s*(?:NVIDIA|AMD|Intel)?\s*([^,(]+?)\s*\(.*?driver\s+([^;]+);') {
                        $m.GpuName = ($Matches[1] -replace '\s+', ' ').Trim()
                        $m.GpuDriver = $Matches[2].Trim()
                    }
                } elseif ($ln.Contains("console        ")) {
                    if ($ln -match '^console\s+(.+)$') { $m.ConsoleProfile = $Matches[1].Trim() }
                } elseif ($ln.StartsWith("settings       ") -and $ln.Contains("settings.ini:")) {
                    if ($ln -match 'frame_rate=([^\s,]+)') { $m.FrameRateCap = $Matches[1].Trim() }
                    if (-not $m.UpscalerMode -and $ln -match 'upscaler_mode=([^\s,]+)') { $m.UpscalerMode = $Matches[1].Trim() }
                } elseif ($ln.Contains("the title's first settings apply:")) {
                    if ($ln -match 'frame_rate\s+([^\s(]+)') { $m.FrameRateCap = $Matches[1].Trim() }
                } elseif ($ln.Contains("upscaler: the title made its FidelityFX context")) {
                    if ($ln -match 'upscaler="([^"]+)"') { $m.Upscaler = $Matches[1].Trim() }
                    if ($ln -match 'max_render=(\d+x\d+)') { $m.RenderRes = $Matches[1] }
                    if ($ln -match 'max_upscale=(\d+x\d+)') { $m.OutputRes = $Matches[1] }
                } elseif ($ln.Contains("swap chain: presenting to a window")) {
                    if ($ln -match 'width=(\d+).*?height=(\d+)') { $m.SwapChainRes = "$($Matches[1])x$($Matches[2])" }
                    if ($ln -match 'oversized=(true|false)') { $m.OversizedSwap = ($Matches[1] -eq "true") }
                } elseif ($ln.Contains("display mode: window switched")) {
                    if ($ln -match 'to_borderless=(true|false)') {
                        $m.DisplayMode = if ($Matches[1] -eq "true") { "borderless fullscreen" } else { "windowed" }
                    }
                } elseif ($ln.Contains("display mode: borderless fullscreen active over monitor")) {
                    $m.DisplayMode = "borderless fullscreen"
                } elseif ($ln.Contains("display mode: borderless fullscreen queued on window thread") -and -not $m.DisplayMode) {
                    if ($ln -match 'mode=([A-Za-z0-9_-]+)') {
                        $m.DisplayMode = switch -Regex ($Matches[1].Trim().ToLowerInvariant()) {
                            '^(fullscreen|exclusive)$' { "fullscreen (exclusive)" }
                            '^windowed$'               { "windowed" }
                            default                    { "borderless fullscreen" }
                        }
                    } else {
                        $m.DisplayMode = "borderless fullscreen"
                    }
                } elseif ($ln.Contains("display mode: left DXGI exclusive fullscreen")) {
                    $m.DisplayMode = "windowed"
                } elseif ($ln.Contains("DLSS: feature made")) {
                    if ($ln -match 'render=(\d+x\d+)') { $m.RenderRes = $Matches[1] }
                    if ($ln -match 'output=(\d+x\d+)') { $m.OutputRes = $Matches[1] }
                    if ($ln -match 'perf_quality=(\d+)') {
                        $pqName = Get-PlayReportPerfQualityName $Matches[1]
                        if ($pqName) { $m.UpscalerMode = $pqName }
                    }
                    if ($ln -match 'preset="([^"]*)"' -and $Matches[1] -and $Matches[1] -ne "0") {
                        $m.UpscalerPreset = $Matches[1]
                    }
                    if ($ln -match 'ray_reconstruction=(true|false)') {
                        $m.RayRecon = ($Matches[1] -eq "true")
                    }
                    if (-not $m.Upscaler) {
                        $m.Upscaler = if ($m.RayRecon) { "DLSS Ray Reconstruction" } else { "DLSS" }
                    }
                } elseif ($ln.Contains("frame generation: on,")) {
                    if ($ln -match '([A-Za-z0-9]+)\s+frame generation:\s*on,\s*(\d+)\s+generated.*\(([^)]+)\)') {
                        $m.FrameGen = "on ($($Matches[1]) $($Matches[3]))"
                    }
                } elseif ($ln.Contains("host ray tracing: on,")) {
                    $m.RayTracing = "on"
                } elseif ($ln.Contains("host ray tracing: off")) {
                    $m.RayTracing = "off"
                } elseif ($ln.Contains("budget_mb=") -and $m.VramBudgetMb -le 0) {
                    if ($ln -match 'budget_mb=(\d+)') { $m.VramBudgetMb = [int]$Matches[1] }
                } elseif ($ln.Contains("lite-diag vram:")) {
                    if ($ln -match 'local\s+(\d+)\s*MB\s*/\s*budget\s+(\d+)\s*MB.*shared\s+(\d+)\s*MB') {
                        $vramLocals.Add([int]$Matches[1])
                        $m.VramBudgetMb = [int]$Matches[2]
                        $sh = [int]$Matches[3]
                        if ($sh -gt $vramSharedMax) { $vramSharedMax = $sh }
                    }
                } elseif ($ln.Contains("lite-diag memory:")) {
                    if ($ln -match 'private\s+(\d+)\s*MB\s*\(working\s+(\d+)\s*MB') {
                        $pv = [int]$Matches[1]; $ws = [int]$Matches[2]
                        if ($pv -gt $privMax) { $privMax = $pv }
                        if ($ws -gt $wsMax) { $wsMax = $ws }
                    }
                } elseif ($ln.Contains("larp_gpu::frame_times:")) {
                    if ($ln -match 'frames=(\d+)\s+avg_fps=([0-9.]+)\s+med_ms=([0-9.]+)\s+p95_ms=([0-9.]+)\s+p99_ms=([0-9.]+)\s+low1_fps=([0-9.]+).*?worst_ms=([0-9.]+)\s+over(33|50)=(\d+)\s+over100=(\d+)') {
                        $logFtSamples.Add([PSCustomObject]@{
                            Frames  = [int]$Matches[1]
                            AvgFps  = [double]::Parse($Matches[2], [System.Globalization.CultureInfo]::InvariantCulture)
                            MedMs   = [double]::Parse($Matches[3], [System.Globalization.CultureInfo]::InvariantCulture)
                            P95Ms   = [double]::Parse($Matches[4], [System.Globalization.CultureInfo]::InvariantCulture)
                            P99Ms   = [double]::Parse($Matches[5], [System.Globalization.CultureInfo]::InvariantCulture)
                            Low1Fps = [double]::Parse($Matches[6], [System.Globalization.CultureInfo]::InvariantCulture)
                            WorstMs = [double]::Parse($Matches[7], [System.Globalization.CultureInfo]::InvariantCulture)
                            HitchMs = [int]$Matches[8]
                            OverH   = [int]$Matches[9]
                            Over100 = [int]$Matches[10]
                        })
                    }
                } elseif ($ln.Contains("fps,") -and $ln.Contains("draws/frame")) {
                    if ($ln -match '([0-9.]+)\s+fps,\s*([0-9.]+)\s+ms/frame.*?(\d+)\s+draws/frame') {
                        $dr = [int]$Matches[3]
                        if ($dr -ge 100) {
                            $logHostFps.Add([double]::Parse($Matches[1], [System.Globalization.CultureInfo]::InvariantCulture))
                            $logHostMs.Add([double]::Parse($Matches[2], [System.Globalization.CultureInfo]::InvariantCulture))
                        }
                        if ($ln -match 'dropped per frame:\s*(\d+)\s+without a host pipeline') {
                            $dn = [int]$Matches[1]
                            if ($dn -gt $m.DroppedNoPso) { $m.DroppedNoPso = $dn }
                        }
                    }
                } elseif ($ln.Contains("pipeline library:") -and $ln.Contains("session totals")) {
                    if ($ln -match 'lib_hits=(\d+)\s+lib_misses=(\d+)\s+lib_stored=(\d+)') {
                        $hits = [int]$Matches[1]; $misses = [int]$Matches[2]; $stored = [int]$Matches[3]
                        $m.ShaderCacheNote = "$hits pipeline hits, $misses misses, $stored stored"
                        if ($hits -gt 0 -and $misses -le [Math]::Max(20, [int]($hits * 0.05))) {
                            $m.FirstLaunchGuess = "Later launch (warm shader cache: $hits hits, $misses misses)"
                        } elseif ($misses -gt 0 -or $stored -gt 50) {
                            $m.FirstLaunchGuess = "First / rebuilding shader launch ($misses misses, $stored stored)"
                        } else {
                            $m.FirstLaunchGuess = "Later launch"
                        }
                    }
                } elseif ($ln.Contains("mod loaded mod_name=")) {
                    if ($ln -match 'mod_name=([^\s]+)') {
                        $mn = $Matches[1].Trim()
                        if ($mn -and -not $modsLoaded.Contains($mn)) { $modsLoaded.Add($mn) }
                    }
                } elseif ($ln.Contains("mips_send_detail")) {
                    $m.MipsTrimWarns++
                } elseif ($ln.Contains("NVIDIA shader heap is at default")) {
                    $m.ShaderHeapWarn = $true
                } elseif ($ln.Contains("windows_developer_mode=`"off`"")) {
                    $m.DevModeOffWarn = $true
                } elseif ($ln.Contains(" ERROR ") -or $ln.Contains(" FATAL ") -or $ln.Contains("panicked at")) {
                    $m.ErrorLines++
                }
            }
            if ($lastTsRaw) {
                try { $lastTs = [DateTimeOffset]::Parse($lastTsRaw, [System.Globalization.CultureInfo]::InvariantCulture) } catch {}
            }
            if ($null -ne $firstTs -and $null -ne $lastTs -and $lastTs -gt $firstTs) {
                $m.TotalMin = ($lastTs - $firstTs).TotalMinutes
            }
        } catch {} finally {
            if ($sr) { try { $sr.Dispose() } catch {} }
            if ($fs) { try { $fs.Dispose() } catch {} }
        }
    }

    if ($modsLoaded.Count -gt 0) {
        $m.ModsText = ($modsLoaded.ToArray() -join ", ")
    }
    if ($vramLocals.Count -gt 0) {
        $sumV = 0; $maxV = 0
        foreach ($v in $vramLocals) { $sumV += $v; if ($v -gt $maxV) { $maxV = $v } }
        $m.VramAvgMb = [int][Math]::Round($sumV / [double]$vramLocals.Count)
        $m.VramPeakMb = $maxV
    }
    $m.SharedPeakMb = $vramSharedMax
    $m.PrivatePeakMb = $privMax
    $m.WorkingPeakMb = $wsMax

    # 2. Prefer matched Lite-Diag frametimes CSV for exact gameplay FPS, lows & percentiles (draws >= 100)
    $csvPath = if ($Session -and $Session.FrameCsvFile) { [string]$Session.FrameCsvFile } else { "" }
    if ($csvPath -and (Test-Path -LiteralPath $csvPath -PathType Leaf)) {
        $dtList = New-Object System.Collections.Generic.List[double]
        $fsCsv = $null
        $srCsv = $null
        try {
            $fsCsv = [System.IO.File]::Open($csvPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $srCsv = New-Object System.IO.StreamReader($fsCsv, [System.Text.Encoding]::UTF8, $true, 65536)
            $null = $srCsv.ReadLine()
            $firstMs = $null; $lastMs = $null
            while ($null -ne ($row = $srCsv.ReadLine())) {
                $parts = $row.Split(',')
                if ($parts.Length -lt 3) { continue }
                $tMs = 0.0; $dtUs = 0.0; $dr = 0
                if (-not [double]::TryParse($parts[0], [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$tMs)) { continue }
                if (-not [double]::TryParse($parts[1], [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$dtUs)) { continue }
                if (-not [int]::TryParse($parts[2], [ref]$dr)) { continue }
                if ($null -eq $firstMs) { $firstMs = $tMs }
                $lastMs = $tMs
                $dtMs = $dtUs / 1000.0
                if ($dr -ge 100 -and $dtMs -gt 0.0 -and $dtMs -lt 5000.0) {
                    $dtList.Add($dtMs)
                }
            }
            if ($null -ne $firstMs -and $null -ne $lastMs -and $lastMs -gt $firstMs -and $m.TotalMin -le 0.0) {
                $m.TotalMin = ($lastMs - $firstMs) / 60000.0
            }
        } catch {} finally {
            if ($srCsv) { try { $srCsv.Dispose() } catch {} }
            if ($fsCsv) { try { $fsCsv.Dispose() } catch {} }
        }
        if ($dtList.Count -ge 10) {
            $sumMs = 0.0; $h33 = 0; $h100 = 0
            foreach ($d in $dtList) {
                $sumMs += $d
                if ($d -ge 33.0) { $h33++ }
                if ($d -ge 100.0) { $h100++ }
            }
            $arr = $dtList.ToArray()
            [Array]::Sort($arr)
            $n = $arr.Length
            $m.FpsSource = "csv"
            $m.SampleCount = $n
            $m.GameplayMin = $sumMs / 60000.0
            $m.AvgFps = (1000.0 * $n) / $sumMs
            $m.MedMs = $arr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.5))]
            $m.MedFps = if ($m.MedMs -gt 0) { 1000.0 / $m.MedMs } else { 0.0 }
            $m.P95Ms = $arr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.95))]
            $m.P99Ms = $arr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.99))]
            $m.WorstMs = $arr[$n - 1]
            # True 1% low = average of the slowest 1% of frame time
            $slowStart = [Math]::Max(0, $n - [Math]::Max(1, [int][Math]::Ceiling($n * 0.01)))
            $slowSum = 0.0; $slowCnt = 0
            for ($si = $slowStart; $si -lt $n; $si++) { $slowSum += $arr[$si]; $slowCnt++ }
            $m.Low1Fps = if ($slowCnt -gt 0 -and $slowSum -gt 0) { (1000.0 * $slowCnt) / $slowSum } else { 0.0 }
            $m.Hitches33 = $h33
            $m.HitchThresholdMs = 33
            $m.Hitches100 = $h100
        }
    }

    # 3. Fallback to normal release .log metrics when no frametimes CSV was recorded
    if ($m.FpsSource -eq "none" -and $logHostFps.Count -gt 0) {
        $fArr = $logHostFps.ToArray()
        $msArr = $logHostMs.ToArray()
        [Array]::Sort($fArr)
        [Array]::Sort($msArr)
        $n = $fArr.Length
        $sumF = 0.0; foreach ($fv in $fArr) { $sumF += $fv }
        $m.FpsSource = "log-interval"
        $m.SampleCount = $n
        $m.AvgFps = $sumF / $n
        $m.MedFps = $fArr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.5))]
        $m.MedMs = $msArr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.5))]
        $m.P95Ms = $msArr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.95))]
        $m.P99Ms = $msArr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.99))]
        $m.WorstMs = $msArr[$n - 1]
        if ($logFtSamples.Count -gt 0) {
            $lowVals = @($logFtSamples | ForEach-Object { $_.Low1Fps })
            [Array]::Sort($lowVals)
            $m.Low1Fps = $lowVals[[int][Math]::Floor($lowVals.Length * 0.5)]
            $over33Samples = @($logFtSamples | Where-Object { $_.HitchMs -eq 33 })
            if ($over33Samples.Count -gt 0) {
                $m.HitchThresholdMs = 33
                $m.Hitches33 = [int](($over33Samples | Measure-Object -Property OverH -Sum).Sum)
            } else {
                $m.HitchThresholdMs = 50
                $m.Hitches33 = $null
                $m | Add-Member -NotePropertyName Hitches50 -NotePropertyValue ([int](($logFtSamples | Measure-Object -Property OverH -Sum).Sum)) -Force
            }
            $m.Hitches100 = [int](($logFtSamples | Measure-Object -Property Over100 -Sum).Sum)
        }
    }

    if (-not $m.ScreenRes) {
        try {
            if (Test-BcPrCmd "Get-PrimaryDisplayInfo") {
                $dpPr = Get-PrimaryDisplayInfo
                if ($dpPr -and $dpPr.Width -gt 0 -and $dpPr.Height -gt 0) {
                    $m.ScreenRes = "$($dpPr.Width)x$($dpPr.Height)@$($dpPr.RefreshHz)Hz"
                }
            }
        } catch {}
    }
    return $m
}

function Format-PlayReportMarkdown {
    param(
        [Parameter(Mandatory = $true)][object]$Metrics,
        [string]$Satisfaction = "",
        [hashtable]$Checklist = $null,
        [string]$UserNotes = "",
        [string]$AttachedNote = ""
    )
    $m = $Metrics

    $buildTxt = if ($m.Build) { $m.Build } else { "unknown" }
    if ($m.LauncherVersion) { $buildTxt += ", Launcher v$($m.LauncherVersion)" }

    $gpuParts = $m.GpuName
    if ($m.GpuVramGb -gt 0) { $gpuParts += " (" + (Format-PlayReportNumber $m.GpuVramGb 1) + " GiB" }
    if ($m.GpuDriver) {
        if ($m.GpuVramGb -gt 0) { $gpuParts += ", driver $($m.GpuDriver))" }
        else { $gpuParts += " (driver $($m.GpuDriver))" }
    } elseif ($m.GpuVramGb -gt 0) { $gpuParts += ")" }

    $pcParts = New-Object System.Collections.Generic.List[string]
    $pcParts.Add($gpuParts)
    if ($m.CpuLabel) { $pcParts.Add($m.CpuLabel) }
    if ($m.RamGb -gt 0) { $pcParts.Add((Format-PlayReportNumber $m.RamGb 1) + " GB RAM") }
    if ($m.OsLabel) { $pcParts.Add($m.OsLabel) }
    if ($m.ScreenRes) { $pcParts.Add("screen $($m.ScreenRes)") }

    $setParts = New-Object System.Collections.Generic.List[string]
    if ($m.ConsoleProfile) { $setParts.Add("$($m.ConsoleProfile) profile") }
    elseif ($m.Preset) { $setParts.Add("$($m.Preset) preset") }
    if ($m.OutputRes -and $m.RenderRes) { $setParts.Add("$($m.OutputRes) output ($($m.RenderRes) render)") }
    elseif ($m.OutputRes) { $setParts.Add($m.OutputRes) }
    elseif ($m.SwapChainRes) { $setParts.Add("$($m.SwapChainRes) swapchain$(if ($m.OversizedSwap) { ' [oversized]' } else { '' })") }
    if ($m.DisplayMode) { $setParts.Add($m.DisplayMode) }
    if ($m.Upscaler) {
        $uTxt = $m.Upscaler
        if ($m.UpscalerMode) { $uTxt += " $($m.UpscalerMode)" }
        if ($m.UpscalerPreset) { $uTxt += " (Preset $($m.UpscalerPreset))" }
        $setParts.Add($uTxt)
    }
    if ($m.FrameGen -and $m.FrameGen -ne "off") { $setParts.Add("frame generation $($m.FrameGen)") }
    else { $setParts.Add("frame generation off") }
    if ($m.RayTracing) { $setParts.Add("ray tracing $($m.RayTracing)") }
    if ($m.FrameRateCap) { $setParts.Add("frame_rate $($m.FrameRateCap)") }
    if ($m.ModsText -and $m.ModsText -ne "None") { $setParts.Add("mods: $($m.ModsText)") } else { $setParts.Add("no mods") }

    $fpsLine = ""
    if ($m.FpsSource -eq "csv") {
        $fpsLine = (Format-PlayReportNumber $m.AvgFps 1) + " fps avg / " + (Format-PlayReportNumber $m.MedFps 1) + " fps median"
        if ($m.Low1Fps -gt 0) { $fpsLine += ", " + (Format-PlayReportNumber $m.Low1Fps 1) + " fps 1% low" }
        $hThresh = if ($m.PSObject.Properties['HitchThresholdMs'] -and $m.HitchThresholdMs) { [int]$m.HitchThresholdMs } else { 33 }
        $hCount = if ($hThresh -eq 50 -and $m.PSObject.Properties['Hitches50']) { $m.Hitches50 } else { $m.Hitches33 }
        $fpsLine += " (med " + (Format-PlayReportNumber $m.MedMs 1) + " ms, p95 " + (Format-PlayReportNumber $m.P95Ms 1) + " ms, p99 " + (Format-PlayReportNumber $m.P99Ms 1) + " ms, >=${hThresh}ms: $hCount, >=100ms: $($m.Hitches100); draws >= 100)"
        if ($m.FrameGen -and $m.FrameGen -ne "off") { $fpsLine += " [base frame times with FG active]" }
    } elseif ($m.FpsSource -eq "log-interval") {
        $fpsLine = "~" + (Format-PlayReportNumber $m.AvgFps 1) + " fps avg / " + (Format-PlayReportNumber $m.MedFps 1) + " fps median across $($m.SampleCount) log intervals (med " + (Format-PlayReportNumber $m.MedMs 1) + " ms, p95 " + (Format-PlayReportNumber $m.P95Ms 1) + " ms, p99 " + (Format-PlayReportNumber $m.P99Ms 1) + " ms; draws >= 100)"
        if ($m.Low1Fps -gt 0) { $fpsLine += "; median 1% low " + (Format-PlayReportNumber $m.Low1Fps 1) + " fps" }
    } else {
        $fpsLine = "not recorded in this log"
    }
    if ($m.FirstLaunchGuess) { $fpsLine += "; $($m.FirstLaunchGuess)" }

    $durTxt = if ($m.TotalMin -ge 0.2) { (Format-PlayReportNumber $m.TotalMin 1) + " minutes" } else { "under 1 minute" }
    if ($m.GameplayMin -ge 0.2 -and $m.GameplayMin -lt ($m.TotalMin - 0.3)) {
        $durTxt += " (" + (Format-PlayReportNumber $m.GameplayMin 1) + " min active gameplay)"
    }
    if ($m.Crashed) {
        $durTxt += "; crashed (" + $(if ($m.ExitHex) { $m.ExitHex } else { "exit $($m.ExitCode)" }) + ")"
    } elseif ($m.CtrlC) {
        $durTxt += "; closed manually (Ctrl+C)"
    } else {
        $durTxt += "; no crash"
    }

    $crashHist = if ($m.CrashSummaryLine) { $m.CrashSummaryLine } else { "no history available" }

    $memTxt = ""
    if ($m.VramPeakMb -gt 0 -and $m.VramBudgetMb -gt 0) {
        $memTxt = "video memory " + (Format-PlayReportNumber ($m.VramAvgMb / 1024.0) 2) + " GiB avg / " + (Format-PlayReportNumber ($m.VramPeakMb / 1024.0) 2) + " GiB peak of " + (Format-PlayReportNumber ($m.VramBudgetMb / 1024.0) 2) + " GiB budget"
        if ($m.SharedPeakMb -gt 0) { $memTxt += " (shared max $($m.SharedPeakMb) MiB)" }
        if ($m.PrivatePeakMb -gt 0) {
            $memTxt += "; process private memory peak " + (Format-PlayReportNumber ($m.PrivatePeakMb / 1024.0) 1) + " GiB (working set " + (Format-PlayReportNumber ($m.WorkingPeakMb / 1024.0) 1) + " GiB)"
        }
    } elseif ($m.VramBudgetMb -gt 0) {
        $memTxt = "VRAM budget " + (Format-PlayReportNumber ($m.VramBudgetMb / 1024.0) 2) + " GiB (peak usage not logged - run Lite Diag to capture VRAM/RAM)"
    } else {
        $memTxt = "not logged (enable Lite Diag for live VRAM/RAM peaks)"
    }

    $worksLines = New-Object System.Collections.Generic.List[string]
    $issueLines = New-Object System.Collections.Generic.List[string]
    if ($Checklist) {
        foreach ($item in @(
            @{ K = "menus";    W = "Menus work";              I = "Menus have an issue" },
            @{ K = "intro";    W = "Intro works";             I = "Intro has an issue" },
            @{ K = "driving";  W = "Driving works";           I = "Driving has an issue" },
            @{ K = "camera";   W = "Camera and HUD work";     I = "Camera and HUD have an issue" },
            @{ K = "textures"; W = "Textures work";           I = "Textures have an issue" },
            @{ K = "lighting"; W = "Lighting and colors work"; I = "Lighting and colors have an issue" },
            @{ K = "rt";       W = "Ray tracing works";       I = "Ray tracing has an issue" },
            @{ K = "saving";   W = "Saving works";            I = "Saving has an issue" },
            @{ K = "audio";    W = "Audio works";             I = "Audio has an issue" },
            @{ K = "cutscenes";W = "Cutscenes work";          I = "Cutscenes have an issue" },
            @{ K = "missions"; W = "Missions work";           I = "Missions have an issue" }
        )) {
            $st = if ($Checklist.ContainsKey($item.K)) { [string]$Checklist[$item.K] } else { "" }
            if ($st -eq "works") { $worksLines.Add("- $($item.W)") }
            elseif ($st -eq "issue") { $issueLines.Add("- $($item.I)") }
        }
    }

    $logFlags = New-Object System.Collections.Generic.List[string]
    if ($m.ErrorLines -gt 0) { $logFlags.Add("$($m.ErrorLines) error/panic line(s) in log") }
    if ($m.DroppedNoPso -gt 0) { $logFlags.Add("peak $($m.DroppedNoPso) dropped draws/frame without host pipeline") }
    if ($m.MipsTrimWarns -ge 5) { $logFlags.Add("$($m.MipsTrimWarns) mips trim slow-submission warnings") }
    if ($m.ShaderHeapWarn) { $logFlags.Add("NVIDIA shader heap at default 512 MiB") }
    if ($m.DevModeOffWarn) { $logFlags.Add("Windows Developer Mode off") }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("**Build:** $buildTxt")
    [void]$sb.AppendLine("**PC:** " + ($pcParts -join ", "))
    [void]$sb.AppendLine("**Settings:** " + ($setParts -join ", "))
    [void]$sb.AppendLine("**Frame rate in play:** $fpsLine")
    [void]$sb.AppendLine("**How long I played:** $durTxt")
    [void]$sb.AppendLine("**Crash history:** $crashHist")
    [void]$sb.AppendLine("**Memory (if your overlay shows it):** $memTxt")
    if (-not [string]::IsNullOrWhiteSpace($Satisfaction)) {
        [void]$sb.AppendLine("**Overall experience:** $Satisfaction")
    }
    [void]$sb.AppendLine("**What works:**")
    if ($worksLines.Count -gt 0) {
        foreach ($wl in $worksLines) { [void]$sb.AppendLine($wl) }
    } else {
        [void]$sb.AppendLine("- (none selected)")
    }
    [void]$sb.AppendLine("**What doesn't:**")
    if ($issueLines.Count -gt 0) {
        foreach ($il in $issueLines) { [void]$sb.AppendLine($il) }
    }
    if ($logFlags.Count -gt 0) {
        [void]$sb.AppendLine("- Log notes: " + ($logFlags -join "; "))
    }
    if ($issueLines.Count -eq 0 -and $logFlags.Count -eq 0) {
        [void]$sb.AppendLine("- None reported")
    }
    if ($m.Crashed) {
        $cTxt = if ($m.ExitHex) { $m.ExitHex } else { "exit $($m.ExitCode)" }
        if ($m.CrashTitle) { $cTxt += " - $($m.CrashTitle)" }
        [void]$sb.AppendLine("**Crash details:** $cTxt")
    } else {
        [void]$sb.AppendLine("**Crash details:** N/A (no crash in this session)")
    }
    $cleanNotes = ($UserNotes -replace "`r`n", "`n").Trim()
    if ($cleanNotes) {
        [void]$sb.AppendLine("**Notes:** $cleanNotes")
    }
    $attLine = if (-not [string]::IsNullOrWhiteSpace($AttachedNote)) {
        $AttachedNote
    } else {
        "None (summary-only feedback; click 'Send Feedback With Logs' to attach scrubbed logs)"
    }
    [void]$sb.Append("**Attached:** $attLine")

    return (Invoke-PlayReportScrub $sb.ToString())
}

function Build-PlayReportGitHubUrl {
    param(
        [string]$RepoSlug = "edwardteach247/ButterCream",
        [Parameter(Mandatory = $true)][string]$Title,
        [Parameter(Mandatory = $true)][string]$Body,
        [int]$MaxEncodedUrlLen = 6000
    )
    if ([string]::IsNullOrWhiteSpace($RepoSlug)) { $RepoSlug = "edwardteach247/ButterCream" }
    $baseUrl = "https://github.com/$RepoSlug/issues/new"
    $cleanTitle = Limit-PlayReportUtf8Bytes (Invoke-PlayReportScrub $Title.Trim()) 180
    $cleanBody = Invoke-PlayReportScrub (($Body -replace "`r`n", "`n").Trim())
    $escTitle = [Uri]::EscapeDataString($cleanTitle)
    $prefix = "$baseUrl`?title=$escTitle&body="
    $budget = [Math]::Max(512, ($MaxEncodedUrlLen - $prefix.Length))
    $urlBody = $cleanBody
    $trimmed = $false
    if ([Uri]::EscapeDataString($urlBody).Length -gt $budget) {
        $trimmed = $true
        $lo = 0
        $hi = [System.Text.Encoding]::UTF8.GetByteCount($cleanBody)
        $best = ""
        while ($lo -le $hi) {
            $mid = [int][Math]::Floor(($lo + $hi) / 2)
            $cand = Limit-PlayReportUtf8Bytes $cleanBody $mid
            if ([Uri]::EscapeDataString($cand).Length -le $budget) {
                $best = $cand
                $lo = $mid + 1
            } else {
                $hi = $mid - 1
            }
        }
        $urlBody = $best
    }
    return [PSCustomObject]@{
        Url       = $prefix + [Uri]::EscapeDataString($urlBody)
        FullBody  = $cleanBody
        Trimmed   = $trimmed
        Title     = $cleanTitle
    }
}

function Show-PlayReportDialog {
    param(
        $OwnerForm = $null,
        [string]$RootDir = "",
        [string]$RepoSlug = "edwardteach247/ButterCream",
        [string]$CaptureTo = "",
        [hashtable]$MockCapture = $null
    )
    if ([string]::IsNullOrWhiteSpace($RootDir)) { $RootDir = $script:rootDir }
    if ([string]::IsNullOrWhiteSpace($RepoSlug) -and $script:launcherCfg -and $script:launcherCfg.PSObject.Properties['gameRepo'] -and $script:launcherCfg.gameRepo) {
        $RepoSlug = [string]$script:launcherCfg.gameRepo
    }
    if ([string]::IsNullOrWhiteSpace($RepoSlug)) { $RepoSlug = "edwardteach247/ButterCream" }

    # Pull Whipped ButterCream & Berry Espresso palette from launcher scope (with exact canonical fallbacks)
    $cBg       = if ($colBg)       { $colBg }       else { [System.Drawing.Color]::FromArgb(18, 14, 12) }
    $cCard     = if ($colCard)     { $colCard }     else { [System.Drawing.Color]::FromArgb(27, 21, 18) }
    $cCardSel  = if ($colCardSel)  { $colCardSel }  else { [System.Drawing.Color]::FromArgb(48, 36, 29) }
    $cBorder   = if ($colBorder)   { $colBorder }   else { [System.Drawing.Color]::FromArgb(62, 49, 41) }
    $cBorderHi = if ($colBorderHi) { $colBorderHi } else { [System.Drawing.Color]::FromArgb(102, 81, 66) }
    $cAccent   = if ($colAccent)   { $colAccent }   else { [System.Drawing.Color]::FromArgb(244, 201, 122) }
    $cAccent2  = if ($colAccent2)  { $colAccent2 }  else { [System.Drawing.Color]::FromArgb(240, 110, 156) }
    $cAccFg    = if ($colAccentFg) { $colAccentFg } else { [System.Drawing.Color]::FromArgb(26, 17, 12) }
    $cBtnSec   = if ($colBtnSec)   { $colBtnSec }   else { [System.Drawing.Color]::FromArgb(38, 30, 25) }
    $cBtnPri   = if ($colBtnBlue)  { $colBtnBlue }  else { [System.Drawing.Color]::FromArgb(64, 46, 35) }
    $cInputBg  = if ($colInputBg)  { $colInputBg }  else { [System.Drawing.Color]::FromArgb(22, 17, 14) }
    $cOkFg     = if ($colOkFg)     { $colOkFg }     else { [System.Drawing.Color]::FromArgb(110, 231, 168) }
    $cOkBg     = if ($colOkBg)     { $colOkBg }     else { [System.Drawing.Color]::FromArgb(20, 46, 36) }
    $cWarnFg   = if ($colWarnFg)   { $colWarnFg }   else { [System.Drawing.Color]::FromArgb(245, 185, 66) }
    $cWarnBg   = if ($colWarnBg)   { $colWarnBg }   else { [System.Drawing.Color]::FromArgb(66, 48, 22) }
    $cErrFg    = if ($colErrFg)    { $colErrFg }    else { [System.Drawing.Color]::FromArgb(242, 109, 125) }
    $cErrBg    = if ($colErrCard)  { $colErrCard }  else { [System.Drawing.Color]::FromArgb(48, 22, 28) }
    $cText     = if ($colText)     { $colText }     else { [System.Drawing.Color]::FromArgb(255, 245, 228) }
    $cMuted    = if ($colMuted)    { $colMuted }    else { [System.Drawing.Color]::FromArgb(203, 185, 166) }

    $fTitle = if ($fontCardTit) { $fontCardTit } else { New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold) }
    $fTag   = if ($fontCardTag) { $fontCardTag } else { New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold) }
    $fBody  = if ($fontBody)    { $fontBody }    else { New-Object System.Drawing.Font("Segoe UI", 9) }
    $fSmall = if ($fontSmall)   { $fontSmall }   else { New-Object System.Drawing.Font("Segoe UI", 8.25) }
    $fBtn   = if ($fontBtn)     { $fontBtn }     else { New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold) }
    $fMono  = New-Object System.Drawing.Font("Consolas", 8.0)

    $cpuLabel = if (Test-BcPrCmd "Get-CpuSummaryText") { Get-CpuSummaryText } else { "" }
    $ramGb = 0.0
    try {
        if ("BcBugReportPacker" -as [type]) { $ramGb = [BcBugReportPacker]::GetTotalRamGb() }
        elseif (Test-BcPrCmd "Initialize-BugReportPacker") {
            if (Initialize-BugReportPacker) { $ramGb = [BcBugReportPacker]::GetTotalRamGb() }
        }
    } catch {}
    $osLabel = if ($script:sysAudit -and $script:sysAudit.ReqItems -and $script:sysAudit.ReqItems.Count -gt 0) {
        [string]$script:sysAudit.ReqItems[0].Value
    } else {
        [Environment]::OSVersion.VersionString
    }
    $instBuild = if ($script:buildState -and $script:buildState.HasNormal) { [string]$script:buildState.NormalLabel } else { "" }
    $launcherVer = if ($script:launcherCfg -and $script:launcherCfg.launcherVersion) { [string]$script:launcherCfg.launcherVersion } else { "" }

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Send Feedback"
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(768, 728)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $cBg
    $dlg.ForeColor = $cText
    if (Test-BcPrCmd "Enable-DarkTitleBar") { Enable-DarkTitleBar $dlg }
    if (Test-BcPrCmd "Set-DoubleBuffered") { Set-DoubleBuffered $dlg }

    # Signature 3px Whipped ButterCream Gold -> Berry Frosting Rose top accent stripe
    $topBar = New-Object System.Windows.Forms.Panel
    $topBar.Location = New-Object System.Drawing.Point(0, 0)
    $topBar.Size = New-Object System.Drawing.Size(768, 3)
    $topBar.Add_Paint({
        param($s, $e)
        $r = New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)
        $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $cAccent, $cAccent2, 0.0)
        try { $e.Graphics.FillRectangle($gb, $r) } finally { $gb.Dispose() }
    })
    $dlg.Controls.Add($topBar)

    $lblHdr = New-Object System.Windows.Forms.Label
    $lblHdr.UseMnemonic = $false
    $lblHdr.Text = "Send Feedback"
    $lblHdr.Font = $fTitle
    $lblHdr.ForeColor = $cAccent
    $lblHdr.Location = New-Object System.Drawing.Point(20, 14)
    $lblHdr.Size = New-Object System.Drawing.Size(560, 24)
    $dlg.Controls.Add($lblHdr)

    $lblSub = New-Object System.Windows.Forms.Label
    $lblSub.UseMnemonic = $false
    $lblSub.Text = "Share FPS, frame times, memory & crash history on GitHub. Choose no-zip or attach scrubbed logs (username removed)."
    $lblSub.Font = $fSmall
    $lblSub.ForeColor = $cMuted
    $lblSub.Location = New-Object System.Drawing.Point(20, 38)
    $lblSub.Size = New-Object System.Drawing.Size(728, 16)
    $dlg.Controls.Add($lblSub)

    # Session picker
    $lblSess = New-Object System.Windows.Forms.Label
    $lblSess.UseMnemonic = $false
    $lblSess.Text = "SESSION"
    $lblSess.Font = $fTag
    $lblSess.ForeColor = $cAccent
    $lblSess.Location = New-Object System.Drawing.Point(20, 62)
    $lblSess.Size = New-Object System.Drawing.Size(70, 16)
    $dlg.Controls.Add($lblSess)

    $cmbSess = New-Object System.Windows.Forms.ComboBox
    $cmbSess.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbSess.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbSess.Font = $fSmall
    $cmbSess.BackColor = $cInputBg
    $cmbSess.ForeColor = $cText
    $cmbSess.Location = New-Object System.Drawing.Point(20, 79)
    $cmbSess.Size = New-Object System.Drawing.Size(634, 24)
    $dlg.Controls.Add($cmbSess)

    $btnRefresh = New-Object System.Windows.Forms.Button
    $btnRefresh.UseMnemonic = $false
    $btnRefresh.Text = "Refresh"
    $btnRefresh.Font = $fSmall
    $btnRefresh.Location = New-Object System.Drawing.Point(662, 78)
    $btnRefresh.Size = New-Object System.Drawing.Size(86, 25)
    $btnRefresh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnRefresh.FlatAppearance.BorderColor = $cBorder
    $btnRefresh.BackColor = $cBtnSec
    $btnRefresh.ForeColor = $cText
    $btnRefresh.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnRefresh)

    # 4 compact stat cards (FPS | Frame Times | Playtime | Crash Rate)
    $cardSpecs = @(
        @{ X = 20;  W = 172; T = "PLAYING FPS" },
        @{ X = 202; W = 188; T = "FRAME TIMES (P95 / P99)" },
        @{ X = 400; W = 154; T = "SESSION TIME" },
        @{ X = 564; W = 184; T = "CRASH HISTORY" }
    )
    $statValLabels = @{}
    $statSubLabels = @{}
    foreach ($cs in $cardSpecs) {
        $p = New-Object System.Windows.Forms.Panel
        $p.Location = New-Object System.Drawing.Point($cs.X, 112)
        $p.Size = New-Object System.Drawing.Size($cs.W, 56)
        $p.BackColor = $cCard
        $p.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $dlg.Controls.Add($p)

        $lt = New-Object System.Windows.Forms.Label
        $lt.UseMnemonic = $false
        $lt.Text = $cs.T
        $lt.Font = $fTag
        $lt.ForeColor = $cMuted
        $lt.Location = New-Object System.Drawing.Point(8, 5)
        $lt.Size = New-Object System.Drawing.Size(($cs.W - 16), 14)
        $p.Controls.Add($lt)

        $lv = New-Object System.Windows.Forms.Label
        $lv.UseMnemonic = $false
        $lv.AutoEllipsis = $true
        $lv.Text = "--"
        $lv.Font = $fTitle
        $lv.ForeColor = $cText
        $lv.Location = New-Object System.Drawing.Point(8, 19)
        $lv.Size = New-Object System.Drawing.Size(($cs.W - 16), 20)
        $p.Controls.Add($lv)

        $ls = New-Object System.Windows.Forms.Label
        $ls.UseMnemonic = $false
        $ls.AutoEllipsis = $true
        $ls.Text = ""
        $ls.Font = $fSmall
        $ls.ForeColor = $cMuted
        $ls.Location = New-Object System.Drawing.Point(8, 39)
        $ls.Size = New-Object System.Drawing.Size(($cs.W - 16), 14)
        $p.Controls.Add($ls)

        $statValLabels[$cs.T] = $lv
        $statSubLabels[$cs.T] = $ls
    }

    # Satisfaction 1-click rating bar
    $lblSat = New-Object System.Windows.Forms.Label
    $lblSat.UseMnemonic = $false
    $lblSat.Text = "HOW WAS THIS RUN?"
    $lblSat.Font = $fTag
    $lblSat.ForeColor = $cAccent
    $lblSat.Location = New-Object System.Drawing.Point(20, 178)
    $lblSat.Size = New-Object System.Drawing.Size(180, 16)
    $dlg.Controls.Add($lblSat)

    $satDefs = @(
        @{ Key = "Great";  Label = "Great";               Col = $cOkFg;   Bg = $cOkBg;   X = 20;  W = 112 },
        @{ Key = "Good";   Label = "Good / Playable";     Col = $cAccent; Bg = $cCardSel; X = 140; W = 152 },
        @{ Key = "Mixed";  Label = "Mixed";               Col = $cWarnFg; Bg = $cWarnBg; X = 300; W = 112 },
        @{ Key = "Rough";  Label = "Rough / Frustrating"; Col = $cErrFg;  Bg = $cErrBg;  X = 420; W = 164 }
    )
    $satButtons = @{}

    # State container for event handlers
    $script:prUi = @{
        CrashStats   = $null
        Metrics      = $null
        Satisfaction = "Good"
        Checklist    = @{}
        SuppressTit  = $false
        SuppressSess = $false
        UserEditedT  = $false
        Packer       = $null
        PackInputs   = $null
        PackCrashRef = $null
        PackActive   = $false
        PackCancel   = $false
        PackFrac     = 0.0
        PackIndet    = $false
        PackReady    = $false
        PackFailed   = $false
        PackShimmer  = 0.0
        PackSessSum  = ""
        PackTitle    = ""
        PackNotes    = ""
    }

    $updateTitleAuto = {
        if ($script:prUi.UserEditedT) { return }
        $mNow = $script:prUi.Metrics
        $bShort = if ($mNow -and $mNow.Build) { ($mNow.Build -replace '\s*\(.*\)$', '').Trim() } else { "ButterCream" }
        $gShort = if ($mNow -and $mNow.GpuName) { ($mNow.GpuName -replace '^(?i)NVIDIA\s+GeForce\s+', '' -replace '^(?i)AMD\s+Radeon\s+', '').Trim() } else { "PC" }
        $fpsTag = if ($mNow -and $mNow.AvgFps -gt 0) { (Format-PlayReportNumber $mNow.AvgFps 0) + " fps" } else { "Feedback" }
        $stWord = if ($mNow -and $mNow.Crashed) { "Crash $($mNow.ExitHex)" } elseif ($script:prUi.Satisfaction) { $script:prUi.Satisfaction } else { "No crash" }
        $script:prUi.SuppressTit = $true
        try { $txtTitle.Text = "Feedback ($bShort, $gShort): $fpsTag - $stWord" } finally { $script:prUi.SuppressTit = $false }
    }

    $updateSatVisuals = {
        foreach ($sd in $satDefs) {
            $b = $satButtons[$sd.Key]
            if ($script:prUi.Satisfaction -eq $sd.Key) {
                $b.BackColor = $sd.Bg
                $b.ForeColor = $sd.Col
                $b.FlatAppearance.BorderColor = $sd.Col
                $b.FlatAppearance.BorderSize = 2
            } else {
                $b.BackColor = $cBtnSec
                $b.ForeColor = $cMuted
                $b.FlatAppearance.BorderColor = $cBorder
                $b.FlatAppearance.BorderSize = 1
            }
        }
    }

    $refreshPreview = {
        if (-not $script:prUi.Metrics) {
            $txtPreview.Text = "(No session log selected yet. Play the game once to generate a log, then click Refresh.)"
            return
        }
        $md = Format-PlayReportMarkdown -Metrics $script:prUi.Metrics -Satisfaction $script:prUi.Satisfaction -Checklist $script:prUi.Checklist -UserNotes $txtNotes.Text
        $txtPreview.Text = ($md -replace "`r?`n", "`r`n")
    }

    foreach ($sd in $satDefs) {
        $sb = New-Object System.Windows.Forms.Button
        $sb.UseMnemonic = $false
        $sb.Text = $sd.Label
        $sb.Font = $fSmall
        $sb.Location = New-Object System.Drawing.Point($sd.X, 196)
        $sb.Size = New-Object System.Drawing.Size($sd.W, 28)
        $sb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $sb.Cursor = [System.Windows.Forms.Cursors]::Hand
        $sb.Tag = $sd.Key
        $sb.Add_Click({
            param($s, $e)
            $script:prUi.Satisfaction = [string]$s.Tag
            & $updateSatVisuals
            & $updateTitleAuto
            & $refreshPreview
        })
        $dlg.Controls.Add($sb)
        $satButtons[$sd.Key] = $sb
    }

    # 3-state checklist chips (Untested -> Works -> Issue -> Untested)
    $lblChk = New-Object System.Windows.Forms.Label
    $lblChk.UseMnemonic = $false
    $lblChk.Text = "QUICK CHECKLIST (CLICK TO CYCLE:  -  /  [OK] WORKS  /  [!] ISSUE)"
    $lblChk.Font = $fTag
    $lblChk.ForeColor = $cAccent
    $lblChk.Location = New-Object System.Drawing.Point(20, 234)
    $lblChk.Size = New-Object System.Drawing.Size(560, 16)
    $dlg.Controls.Add($lblChk)

    $chkDefs = @(
        @{ K = "menus";     L = "Menus" },
        @{ K = "intro";     L = "Intro" },
        @{ K = "driving";   L = "Driving" },
        @{ K = "camera";    L = "Camera/HUD" },
        @{ K = "textures";  L = "Textures" },
        @{ K = "lighting";  L = "Lighting" },
        @{ K = "rt";        L = "Ray Tracing" },
        @{ K = "saving";    L = "Saving" },
        @{ K = "audio";     L = "Audio" },
        @{ K = "cutscenes"; L = "Cutscenes" },
        @{ K = "missions";  L = "Missions" }
    )
    $chkButtons = @{}
    $updateChipVisual = {
        param([string]$Key)
        $b = $chkButtons[$Key]
        if (-not $b) { return }
        $label = [string]$b.Tag.Label
        $st = if ($script:prUi.Checklist.ContainsKey($Key)) { [string]$script:prUi.Checklist[$Key] } else { "" }
        if ($st -eq "works") {
            $b.Text = "[OK] $label"
            $b.BackColor = $cOkBg
            $b.ForeColor = $cOkFg
            $b.FlatAppearance.BorderColor = $cOkFg
        } elseif ($st -eq "issue") {
            $b.Text = "[!] $label"
            $b.BackColor = $cErrBg
            $b.ForeColor = $cErrFg
            $b.FlatAppearance.BorderColor = $cErrFg
        } else {
            $b.Text = "- $label"
            $b.BackColor = $cBtnSec
            $b.ForeColor = $cMuted
            $b.FlatAppearance.BorderColor = $cBorder
        }
    }

    $cx = 20; $cy = 252; $cw = 116; $ch = 26; $gapX = 6; $gapY = 6; $colIdx = 0
    foreach ($cd in $chkDefs) {
        $cb = New-Object System.Windows.Forms.Button
        $cb.UseMnemonic = $false
        $cb.Font = $fSmall
        $cb.Location = New-Object System.Drawing.Point($cx, $cy)
        $cb.Size = New-Object System.Drawing.Size($cw, $ch)
        $cb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $cb.FlatAppearance.BorderSize = 1
        $cb.Cursor = [System.Windows.Forms.Cursors]::Hand
        $cb.Tag = @{ Key = $cd.K; Label = $cd.L }
        $cb.Add_Click({
            param($s, $e)
            $k = [string]$s.Tag.Key
            $cur = if ($script:prUi.Checklist.ContainsKey($k)) { [string]$script:prUi.Checklist[$k] } else { "" }
            $next = if ($cur -eq "") { "works" } elseif ($cur -eq "works") { "issue" } else { "" }
            $script:prUi.Checklist[$k] = $next
            & $updateChipVisual $k
            & $refreshPreview
        })
        $dlg.Controls.Add($cb)
        $chkButtons[$cd.K] = $cb
        & $updateChipVisual $cd.K
        $colIdx++
        if ($colIdx -ge 6) {
            $colIdx = 0; $cx = 20; $cy += ($ch + $gapY)
        } else {
            $cx += ($cw + $gapX)
        }
    }

    # Issue title + optional notes
    $lblTit = New-Object System.Windows.Forms.Label
    $lblTit.UseMnemonic = $false
    $lblTit.Text = "ISSUE TITLE (EDITABLE)"
    $lblTit.Font = $fTag
    $lblTit.ForeColor = $cAccent
    $lblTit.Location = New-Object System.Drawing.Point(20, 322)
    $lblTit.Size = New-Object System.Drawing.Size(260, 15)
    $dlg.Controls.Add($lblTit)

    $txtTitle = New-Object System.Windows.Forms.TextBox
    $txtTitle.Location = New-Object System.Drawing.Point(20, 338)
    $txtTitle.Size = New-Object System.Drawing.Size(728, 23)
    $txtTitle.Font = $fBody
    $txtTitle.BackColor = $cInputBg
    $txtTitle.ForeColor = $cText
    $txtTitle.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtTitle.MaxLength = 180
    $txtTitle.Add_TextChanged({
        if (-not $script:prUi.SuppressTit) { $script:prUi.UserEditedT = $true }
    })
    $dlg.Controls.Add($txtTitle)

    $lblNotes = New-Object System.Windows.Forms.Label
    $lblNotes.UseMnemonic = $false
    $lblNotes.Text = "SHORT NOTES (OPTIONAL - ONE PROBLEM PER ISSUE; MENTION WHAT WORKED OR WHAT GLITCHED)"
    $lblNotes.Font = $fTag
    $lblNotes.ForeColor = $cAccent
    $lblNotes.Location = New-Object System.Drawing.Point(20, 369)
    $lblNotes.Size = New-Object System.Drawing.Size(728, 15)
    $dlg.Controls.Add($lblNotes)

    $txtNotes = New-Object System.Windows.Forms.TextBox
    $txtNotes.Location = New-Object System.Drawing.Point(20, 385)
    $txtNotes.Size = New-Object System.Drawing.Size(728, 52)
    $txtNotes.Multiline = $true
    $txtNotes.AcceptsReturn = $true
    $txtNotes.WordWrap = $true
    $txtNotes.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtNotes.Font = $fBody
    $txtNotes.BackColor = $cInputBg
    $txtNotes.ForeColor = $cText
    $txtNotes.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $txtNotes.Add_TextChanged({ & $refreshPreview })
    $dlg.Controls.Add($txtNotes)

    # Live Markdown preview
    $lblPrev = New-Object System.Windows.Forms.Label
    $lblPrev.UseMnemonic = $false
    $lblPrev.Text = "FEEDBACK PREVIEW (SCRUBBED & COPIED TO CLIPBOARD ON SUBMIT)"
    $lblPrev.Font = $fTag
    $lblPrev.ForeColor = $cAccent
    $lblPrev.Location = New-Object System.Drawing.Point(20, 446)
    $lblPrev.Size = New-Object System.Drawing.Size(600, 15)
    $dlg.Controls.Add($lblPrev)

    $txtPreview = New-Object System.Windows.Forms.TextBox
    $txtPreview.Location = New-Object System.Drawing.Point(20, 462)
    $txtPreview.Size = New-Object System.Drawing.Size(728, 166)
    $txtPreview.Multiline = $true
    $txtPreview.ReadOnly = $true
    $txtPreview.WordWrap = $true
    $txtPreview.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $txtPreview.Font = $fMono
    $txtPreview.BackColor = $cCard
    $txtPreview.ForeColor = $cText
    $txtPreview.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($txtPreview)

    # Inline log-bundle progress strip (used when clicking Send Feedback With Logs)
    $lblPackStep = New-Object System.Windows.Forms.Label
    $lblPackStep.UseMnemonic = $false
    $lblPackStep.AutoEllipsis = $true
    $lblPackStep.Text = "Optional: 'Send Feedback With Logs' packs scrubbed logs here (auto-split under 25 MB) and highlights them in Explorer."
    $lblPackStep.Font = $fSmall
    $lblPackStep.ForeColor = $cMuted
    $lblPackStep.Location = New-Object System.Drawing.Point(20, 635)
    $lblPackStep.Size = New-Object System.Drawing.Size(638, 16)
    $dlg.Controls.Add($lblPackStep)

    $lblPackPct = New-Object System.Windows.Forms.Label
    $lblPackPct.UseMnemonic = $false
    $lblPackPct.Text = ""
    $lblPackPct.Font = $fTag
    $lblPackPct.ForeColor = $cAccent
    $lblPackPct.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $lblPackPct.Location = New-Object System.Drawing.Point(662, 635)
    $lblPackPct.Size = New-Object System.Drawing.Size(86, 16)
    $dlg.Controls.Add($lblPackPct)

    $packBar = New-Object System.Windows.Forms.Panel
    $packBar.Location = New-Object System.Drawing.Point(20, 654)
    $packBar.Size = New-Object System.Drawing.Size(728, 10)
    $packBar.BackColor = $cBtnSec
    if (Test-BcPrCmd "Set-DoubleBuffered") { Set-DoubleBuffered $packBar }
    $packBar.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $bw = $s.ClientSize.Width; $bh = $s.ClientSize.Height
        $innerH = [Math]::Max(2, ($bh - 2))
        $st = $script:prUi
        $bBg = New-Object System.Drawing.SolidBrush($cBtnSec)
        $pBd = New-Object System.Drawing.Pen($cBorder, 1)
        try {
            $g.FillRectangle($bBg, 0, 0, $bw, $bh)
            if ($st.PackFailed) {
                $bErr = New-Object System.Drawing.SolidBrush($cErrFg)
                try { $g.FillRectangle($bErr, 1, 1, [Math]::Max(2, ($bw - 2)), $innerH) } finally { $bErr.Dispose() }
            } elseif ($st.PackIndet) {
                $seg = [Math]::Max(72, [int]($bw * 0.25))
                $pos = [int](($st.PackShimmer * ($bw + $seg)) - $seg)
                $x0 = [Math]::Max(1, $pos); $x1 = [Math]::Min(($bw - 1), ($pos + $seg))
                if (($x1 - $x0) -gt 2) {
                    $gRect = New-Object System.Drawing.Rectangle($pos, 1, $seg, $innerH)
                    $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($gRect, $cAccent, $cAccent2, 0.0)
                    try { $g.FillRectangle($gb, $x0, 1, ($x1 - $x0), $innerH) } finally { $gb.Dispose() }
                }
            } elseif ($st.PackFrac -gt 0.0) {
                $fw = [int](($bw - 2) * [Math]::Max(0.0, [Math]::Min(1.0, [double]$st.PackFrac)))
                if ($fw -gt 2) {
                    $fRect = New-Object System.Drawing.Rectangle(1, 1, $fw, $innerH)
                    $endCol = if ($st.PackReady) { $cOkFg } else { $cAccent2 }
                    $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($fRect, $cAccent, $endCol, 0.0)
                    try { $g.FillRectangle($gb, 1, 1, $fw, $innerH) } finally { $gb.Dispose() }
                }
            }
            $g.DrawRectangle($pBd, 0, 0, ($bw - 1), ($bh - 1))
        } finally {
            $pBd.Dispose(); $bBg.Dispose()
        }
    })
    $dlg.Controls.Add($packBar)

    # Footer actions
    $btnOpenGh = New-Object System.Windows.Forms.Button
    $btnOpenGh.UseMnemonic = $false
    $btnOpenGh.Text = "Send Feedback on GitHub (No Zip)"
    $btnOpenGh.Font = $fBtn
    $btnOpenGh.Location = New-Object System.Drawing.Point(20, 676)
    $btnOpenGh.Size = New-Object System.Drawing.Size(268, 38)
    $btnOpenGh.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnOpenGh.FlatAppearance.BorderSize = 0
    $btnOpenGh.BackColor = $cAccent
    $btnOpenGh.ForeColor = $cAccFg
    $btnOpenGh.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnOpenGh)

    $btnBugZip = New-Object System.Windows.Forms.Button
    $btnBugZip.UseMnemonic = $false
    $btnBugZip.Text = "Send Feedback With Logs"
    $btnBugZip.Font = $fBtn
    $btnBugZip.Location = New-Object System.Drawing.Point(298, 676)
    $btnBugZip.Size = New-Object System.Drawing.Size(216, 38)
    $btnBugZip.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnBugZip.FlatAppearance.BorderSize = 1
    $btnBugZip.FlatAppearance.BorderColor = $cAccent
    $btnBugZip.BackColor = $cBtnPri
    $btnBugZip.ForeColor = $cAccent
    $btnBugZip.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnBugZip)

    $btnCopy = New-Object System.Windows.Forms.Button
    $btnCopy.UseMnemonic = $false
    $btnCopy.Text = "Copy Report"
    $btnCopy.Font = $fBtn
    $btnCopy.Location = New-Object System.Drawing.Point(524, 676)
    $btnCopy.Size = New-Object System.Drawing.Size(122, 38)
    $btnCopy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCopy.FlatAppearance.BorderColor = $cBorderHi
    $btnCopy.BackColor = $cBtnSec
    $btnCopy.ForeColor = $cText
    $btnCopy.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnCopy)

    $btnClose = New-Object System.Windows.Forms.Button
    $btnClose.Text = "Close"
    $btnClose.Font = $fBtn
    $btnClose.Location = New-Object System.Drawing.Point(656, 676)
    $btnClose.Size = New-Object System.Drawing.Size(92, 38)
    $btnClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnClose.FlatAppearance.BorderColor = $cBorder
    $btnClose.BackColor = $cBtnSec
    $btnClose.ForeColor = $cText
    $btnClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnClose.Add_Click({ $dlg.Close() })
    $dlg.Controls.Add($btnClose)
    $dlg.CancelButton = $btnClose

    $applyMetricsToCards = {
        param([object]$mObj, [object]$csObj)
        if ($mObj -and $mObj.FpsSource -ne "none") {
            $statValLabels["PLAYING FPS"].Text = (Format-PlayReportNumber $mObj.AvgFps 1) + " fps"
            $statValLabels["PLAYING FPS"].ForeColor = if ($mObj.AvgFps -ge 45) { $cOkFg } elseif ($mObj.AvgFps -ge 30) { $cAccent } else { $cWarnFg }
            $lowPart = if ($mObj.Low1Fps -gt 0) { "1% low " + (Format-PlayReportNumber $mObj.Low1Fps 1) } else { "med " + (Format-PlayReportNumber $mObj.MedFps 1) }
            $statSubLabels["PLAYING FPS"].Text = "$lowPart ($($mObj.FpsSource))"
        } else {
            $statValLabels["PLAYING FPS"].Text = "No data"
            $statValLabels["PLAYING FPS"].ForeColor = $cMuted
            $statSubLabels["PLAYING FPS"].Text = "No gameplay samples"
        }

        if ($mObj -and $mObj.FpsSource -ne "none") {
            $statValLabels["FRAME TIMES (P95 / P99)"].Text = (Format-PlayReportNumber $mObj.P95Ms 1) + " / " + (Format-PlayReportNumber $mObj.P99Ms 1) + " ms"
            $statValLabels["FRAME TIMES (P95 / P99)"].ForeColor = if ($mObj.P99Ms -le 35) { $cOkFg } elseif ($mObj.P99Ms -le 50) { $cAccent } else { $cWarnFg }
            $hThresh = if ($mObj.PSObject.Properties['HitchThresholdMs'] -and $mObj.HitchThresholdMs) { [int]$mObj.HitchThresholdMs } else { 33 }
            $hCount = if ($hThresh -eq 50 -and $mObj.PSObject.Properties['Hitches50']) { $mObj.Hitches50 } else { $mObj.Hitches33 }
            $statSubLabels["FRAME TIMES (P95 / P99)"].Text = "med " + (Format-PlayReportNumber $mObj.MedMs 1) + " ms | >=${hThresh}ms: $hCount"
        } else {
            $statValLabels["FRAME TIMES (P95 / P99)"].Text = "-- / --"
            $statValLabels["FRAME TIMES (P95 / P99)"].ForeColor = $cMuted
            $statSubLabels["FRAME TIMES (P95 / P99)"].Text = "Not logged"
        }

        if ($mObj) {
            $statValLabels["SESSION TIME"].Text = if ($mObj.TotalMin -ge 0.2) { (Format-PlayReportNumber $mObj.TotalMin 1) + " min" } else { "< 1 min" }
            if ($mObj.Crashed) {
                $statValLabels["SESSION TIME"].ForeColor = $cErrFg
                $statSubLabels["SESSION TIME"].Text = "Crashed " + $(if ($mObj.ExitHex) { $mObj.ExitHex } else { "exit $($mObj.ExitCode)" })
            } elseif ($mObj.CtrlC) {
                $statValLabels["SESSION TIME"].ForeColor = $cWarnFg
                $statSubLabels["SESSION TIME"].Text = "Closed (Ctrl+C)"
            } else {
                $statValLabels["SESSION TIME"].ForeColor = $cOkFg
                $statSubLabels["SESSION TIME"].Text = "No crash"
            }
        } else {
            $statValLabels["SESSION TIME"].Text = "--"
            $statSubLabels["SESSION TIME"].ForeColor = $cMuted
            $statSubLabels["SESSION TIME"].Text = ""
        }

        if ($csObj -and $csObj.EvaluatedSessions -gt 0) {
            $statValLabels["CRASH HISTORY"].Text = "$($csObj.CrashCount) / $($csObj.EvaluatedSessions) (" + (Format-PlayReportNumber $csObj.CrashRatePct 0) + "%)"
            $statValLabels["CRASH HISTORY"].ForeColor = if ($csObj.CrashCount -eq 0) { $cOkFg } elseif ($csObj.CrashRatePct -lt 25) { $cWarnFg } else { $cErrFg }
            $statSubLabels["CRASH HISTORY"].Text = if ($csObj.CrashesByCode.Count -gt 0) { $csObj.CrashesByCode[0] } else { "$($csObj.CleanCount) clean run(s)" }
        } else {
            $statValLabels["CRASH HISTORY"].Text = "0 runs"
            $statValLabels["CRASH HISTORY"].ForeColor = $cMuted
            $statSubLabels["CRASH HISTORY"].Text = "Play once to track"
        }
    }

    $loadSelectedSession = {
        $cs = $script:prUi.CrashStats
        $idx = $cmbSess.SelectedIndex
        if (-not $cs -or $cs.Sessions.Count -eq 0 -or $idx -lt 0 -or $idx -ge $cs.Sessions.Count) {
            $script:prUi.Metrics = $null
            & $applyMetricsToCards $null $cs
            & $refreshPreview
            return
        }
        $sel = $cs.Sessions[$idx]
        $met = Get-PlayReportMetrics -Session $sel -CrashStats $cs -GpuInfo $script:gpuInfo -CpuLabel $cpuLabel -RamGb $ramGb -OsLabel $osLabel -LauncherVersion $launcherVer -InstalledBuild $instBuild
        $script:prUi.Metrics = $met
        if ($met.Crashed) { $script:prUi.Satisfaction = "Rough" }
        & $updateSatVisuals
        & $applyMetricsToCards $met $cs
        & $updateTitleAuto
        & $refreshPreview
    }

    $loadSessionsList = {
        $cs = Get-RecentPlaySessions -RootDir $RootDir -MaxSessions 20 -HistoryScanLimit 30
        $script:prUi.CrashStats = $cs
        $cmbSess.Items.Clear()
        foreach ($s in $cs.Sessions) {
            [void]$cmbSess.Items.Add($s.Display)
        }
        if ($cmbSess.Items.Count -gt 0) {
            $cmbSess.SelectedIndex = 0
        } else {
            [void]$cmbSess.Items.Add("(No buttercreme-*.log sessions found yet)")
            $cmbSess.SelectedIndex = 0
            $script:prUi.Metrics = $null
            & $applyMetricsToCards $null $cs
            & $refreshPreview
        }
    }

    $cmbSess.Add_SelectedIndexChanged({
        if (-not $script:prUi.SuppressSess) { & $loadSelectedSession }
    })
    $btnRefresh.Add_Click({
        $script:prUi.UserEditedT = $false
        & $loadSessionsList
    })

    $btnCopy.Add_Click({
        try {
            $txt = $txtPreview.Text
            if ($txt) {
                [System.Windows.Forms.Clipboard]::SetText($txt)
                $btnCopy.Text = "Copied!"
                $btnCopy.ForeColor = $cOkFg
            }
        } catch {}
    })

    $btnOpenGh.Add_Click({
        if (-not $script:prUi.Metrics) {
            [System.Windows.Forms.MessageBox]::Show($dlg, "No session logs were found yet. Play the game once first so ButterCream can pull your FPS, frame times, and system details.", "No Session Logs", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            return
        }
        $body = $txtPreview.Text
        $title = $txtTitle.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($title)) { $title = "Send Feedback" }
        try { [System.Windows.Forms.Clipboard]::SetText($body) } catch {}
        $built = Build-PlayReportGitHubUrl -RepoSlug $RepoSlug -Title $title -Body $body
        try {
            Start-Process $built.Url | Out-Null
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dlg, "Could not launch your browser automatically. Your scrubbed feedback is copied to the clipboard - open:`r`nhttps://github.com/$RepoSlug/issues/new`r`nand press Ctrl+V.", "Open GitHub Manually", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        $msg = if ($built.Trimmed) {
            "Opened GitHub Issues in your browser!`r`n`r`nBecause the report was long, it was trimmed in the link - press Ctrl+A then Ctrl+V on GitHub to paste the full copy from your clipboard."
        } else {
            "Opened GitHub Issues with your feedback pre-filled (and copied to your clipboard if GitHub asks you to sign in).`r`n`r`nReview the details and click Submit new issue - no .zip upload needed!"
        }
        [System.Windows.Forms.MessageBox]::Show($dlg, $msg, "Feedback Ready", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    })

    $setPackingUiEnabled = {
        param([bool]$Enabled)
        $btnOpenGh.Enabled = $Enabled
        $btnBugZip.Enabled = $Enabled
        $btnCopy.Enabled = $Enabled
        $btnRefresh.Enabled = $Enabled
        $cmbSess.Enabled = $Enabled
        $txtTitle.ReadOnly = (-not $Enabled)
        $txtNotes.ReadOnly = (-not $Enabled)
        $btnBugZip.Text = if ($Enabled) { "Send Feedback With Logs" } else { "Packing Logs..." }
    }

    $finishZipSubmit = {
        param([string[]]$AllZipPaths, [long[]]$AllZipSizes, [long]$TotalBytes, [string]$SessSum)
        $st = $script:prUi
        $partCount = [Math]::Max(1, @($AllZipPaths).Count)
        $attNote = if ($partCount -gt 1) {
            "Split into $partCount standalone .zip parts (GitHub 25 MB limit per file) - please drag and drop all $partCount highlighted files into this issue."
        } else {
            "Log bundle (.zip) - please drag and drop the highlighted file into this issue."
        }
        $body = if ($st.Metrics) {
            Format-PlayReportMarkdown -Metrics $st.Metrics -Satisfaction $st.Satisfaction -Checklist $st.Checklist -UserNotes $st.PackNotes -AttachedNote $attNote
        } else {
            $txtPreview.Text
        }
        $title = if (-not [string]::IsNullOrWhiteSpace($st.PackTitle)) { $st.PackTitle } else { "Send Feedback" }
        try { [System.Windows.Forms.Clipboard]::SetText($body) } catch {}
        $built = Build-PlayReportGitHubUrl -RepoSlug $RepoSlug -Title $title -Body $body
        $firstZip = if (@($AllZipPaths).Count -gt 0) { [string]$AllZipPaths[0] } else { "" }

        if (@($AllZipPaths).Count -gt 0 -and (Test-BcPrCmd "Show-InExplorer")) {
            Show-InExplorer -SelectFiles $AllZipPaths
        }
        try { Start-Process $built.Url | Out-Null } catch {}

        $dlg.Hide()
        try {
            if (Test-BcPrCmd "Show-BugReportReadyDialog") {
                Show-BugReportReadyDialog -OwnerForm $OwnerForm -ZipPath $firstZip -ZipBytes $TotalBytes -ZipPaths $AllZipPaths -ZipSizes $AllZipSizes -UrlTruncated $built.Trimmed -HasUserNotes (-not [string]::IsNullOrWhiteSpace($st.PackNotes)) -SessionSummary $SessSum -DialogTitle "Feedback Ready"
            } else {
                [System.Windows.Forms.MessageBox]::Show($OwnerForm, "Opened GitHub Issues and highlighted your scrubbed feedback .zip file(s) in Explorer.", "Feedback Ready", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            }
        } finally {
            $dlg.Close()
        }
    }

    $packTimer = New-Object System.Windows.Forms.Timer
    $packTimer.Interval = 50
    $packTimer.Add_Tick({
        $st = $script:prUi
        $pk = $st.Packer
        if (-not $pk) { $packTimer.Stop(); return }
        if ($pk.Done) {
            $packTimer.Stop()
            $st.PackActive = $false
            if ($st.PackCancel -or $pk.Cancelled) {
                $st.PackIndet = $false
                $st.Packer = $null
                $dlg.Close()
                return
            }
            if (-not $pk.Ok) {
                $st.PackFailed = $true
                $st.PackIndet = $false
                $lblPackStep.Text = "Could not create zip: $($pk.Error)"
                $lblPackStep.ForeColor = $cErrFg
                $lblPackPct.Text = "Error"
                $lblPackPct.ForeColor = $cErrFg
                $packBar.Invalidate()
                & $setPackingUiEnabled $true
                return
            }
            $st.PackIndet = $false
            $st.PackReady = $true
            $st.PackFrac = 1.0
            $lblPackStep.Text = "Log bundle ready - opening GitHub & Explorer..."
            $lblPackStep.ForeColor = $cOkFg
            $lblPackPct.Text = "Ready"
            $lblPackPct.ForeColor = $cOkFg
            $packBar.Invalidate()
            $zp = [string[]]@($pk.GetZipPaths())
            $zs = [long[]]@($pk.GetZipSizes())
            $zBytes = [long]$pk.ZipBytes
            $sSum = [string]$st.PackSessSum
            & $finishZipSubmit $zp $zs $zBytes $sSum
            return
        }
        $tot = $pk.BytesTotal
        $done = $pk.BytesDone
        if ($pk.Step -eq "Packing" -and $tot -gt 0) {
            $st.PackIndet = $false
            $st.PackFrac = [Math]::Min(0.99, ($done / [double]$tot))
            $lblPackPct.Text = ("{0:0}%" -f ($st.PackFrac * 100.0))
            $tags = New-Object System.Collections.Generic.List[string]
            $tags.Add("$($pk.FileIndex)/$($pk.FileCount)")
            if ($pk.PartCount -gt 1) { $tags.Add("part $($pk.PartCount)") }
            if ($pk.HighCompression) { $tags.Add("high compression") }
            $doneTxt = if (Test-BcPrCmd "Format-CompactBytes") { Format-CompactBytes $done } else { "$done B" }
            $totTxt = if (Test-BcPrCmd "Format-CompactBytes") { Format-CompactBytes $tot } else { "$tot B" }
            $lblPackStep.Text = "Packing $($pk.CurrentFile) ($($tags -join ', ')) - $doneTxt / $totTxt"
            $lblPackStep.ForeColor = $cText
        } else {
            $st.PackIndet = $true
            $st.PackShimmer = ($st.PackShimmer + 0.045)
            if ($st.PackShimmer -gt 1.0) { $st.PackShimmer -= 1.0 }
            $lblPackPct.Text = "..."
            $lblPackStep.Text = $pk.Step
            $lblPackStep.ForeColor = $cText
        }
        $packBar.Invalidate()
    })

    $btnBugZip.Add_Click({
        $st = $script:prUi
        if ($st.PackActive) { return }
        if (-not (Test-BcPrCmd "Get-BugReportInputs")) {
            [System.Windows.Forms.MessageBox]::Show($dlg, "Log bundling helper is unavailable in standalone mode. Run this from ButterCream Launcher.", "Send Feedback With Logs", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            return
        }

        $notesRaw = ($txtNotes.Text -replace "`r`n", "`n").Trim()
        $titleRaw = $txtTitle.Text.Trim()
        if ([string]::IsNullOrWhiteSpace($titleRaw)) { $titleRaw = "Send Feedback" }
        $st.PackTitle = $titleRaw
        $st.PackNotes = $notesRaw
        $st.PackFailed = $false
        $st.PackReady = $false
        $st.PackFrac = 0.0
        $st.PackIndet = $true
        $st.PackCancel = $false
        $st.PackActive = $true

        $fbDocBody = if ($st.Metrics) {
            Format-PlayReportMarkdown -Metrics $st.Metrics -Satisfaction $st.Satisfaction -Checklist $st.Checklist -UserNotes $notesRaw -AttachedNote "Log bundle (.zip) attached with this feedback."
        } else {
            $txtPreview.Text
        }
        $uDoc = "Title: $titleRaw`n`n$fbDocBody"

        $selSess = $null
        $cs = $st.CrashStats
        $sIdx = $cmbSess.SelectedIndex
        if ($cs -and $cs.Sessions.Count -gt 0 -and $sIdx -ge 0 -and $sIdx -lt $cs.Sessions.Count) {
            $selSess = $cs.Sessions[$sIdx]
        }
        $crCtx = $null
        if ($selSess -and $selSess.Crashed) {
            $crCtx = [PSCustomObject]@{
                logFile      = $selSess.LogFile
                frameCsvFile = $selSess.FrameCsvFile
                timestamp    = $selSess.Timestamp
                channel      = $selSess.Channel
                diagProfile  = $selSess.DiagProfile
                preset       = $selSess.Preset
                build        = $selSess.Build
                exitCode     = $selSess.ExitCode
                exitHex      = $selSess.ExitHex
                title        = $selSess.CrashTitle
            }
        }

        & $setPackingUiEnabled $false
        $lblPackStep.Text = "Gathering system info & recent logs..."
        $lblPackStep.ForeColor = $cText
        $lblPackPct.Text = "..."
        $packBar.Invalidate()
        [System.Windows.Forms.Application]::DoEvents()

        $hasPacker = (Test-BcPrCmd "Initialize-BugReportPacker") -and (Initialize-BugReportPacker)
        if ($hasPacker) {
            $selLogOv = if ($selSess -and $selSess.LogFile) { [string]$selSess.LogFile } else { "" }
            $inp = Get-BugReportInputs -CrashReport $crCtx -LogFileOverride $selLogOv
            $srcList = New-Object System.Collections.Generic.List[string]
            $entList = New-Object System.Collections.Generic.List[string]
            $seenP = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            $usedN = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
            [void]$usedN.Add("system-summary.txt")
            [void]$usedN.Add("user-report.txt")
            [void]$usedN.Add("PARTS-INFO.txt")

            if ($selSess) {
                foreach ($sp in @($selSess.LogFile, $selSess.FrameCsvFile)) {
                    if ($sp -and (Test-Path -LiteralPath $sp -PathType Leaf) -and $seenP.Add($sp)) {
                        $leaf = [System.IO.Path]::GetFileName($sp)
                        $base = [System.IO.Path]::GetFileNameWithoutExtension($leaf)
                        $ext = [System.IO.Path]::GetExtension($leaf)
                        $dst = $leaf; $nDup = 1
                        while (-not $usedN.Add($dst)) { $dst = "$base-$nDup$ext"; $nDup++ }
                        $srcList.Add($sp); $entList.Add($dst)
                    }
                }
            }
            for ($pi = 0; $pi -lt $inp.SrcPaths.Count; $pi++) {
                $pCur = [string]$inp.SrcPaths[$pi]
                if ($pCur -and $seenP.Add($pCur)) {
                    $leaf = [string]$inp.EntryNames[$pi]
                    $base = [System.IO.Path]::GetFileNameWithoutExtension($leaf)
                    $ext = [System.IO.Path]::GetExtension($leaf)
                    $dst = $leaf; $nDup = 1
                    while (-not $usedN.Add($dst)) { $dst = "$base-$nDup$ext"; $nDup++ }
                    $srcList.Add($pCur); $entList.Add($dst)
                }
            }
            $zipTarget = $inp.ZipPath
            if ($selSess -and $selSess.SessionId) {
                $zipDir = [System.IO.Path]::GetDirectoryName($inp.ZipPath)
                $zipTarget = Join-Path $zipDir ("buttercreme-feedback-" + $selSess.SessionId + ".zip")
            }
            $st.PackInputs = $inp
            $st.PackSessSum = if ($selSess -and $selSess.Display) { [string]$selSess.Display } else { [string]$inp.SessionSummary }
            $pk = New-Object BcBugReportPacker
            if ($inp.CleanupDir) { $pk.SetCleanupDir([string]$inp.CleanupDir) }
            $st.Packer = $pk
            [void]$pk.StartAsync($zipTarget, $inp.SummaryText, [string[]]$srcList.ToArray(), [string[]]$entList.ToArray(), [string]$env:USERNAME, [string]$env:USERPROFILE, $true)
            $pk.Complete($uDoc)
            $packTimer.Start()
            return
        }

        if (Test-BcPrCmd "New-SanitizedBugReportZip") {
            $lblPackStep.Text = "Packing sanitized logs..."
            $dlg.Refresh()
            [System.Windows.Forms.Application]::DoEvents()
            $fb = New-SanitizedBugReportZip -CrashReport $crCtx -UserReportText $uDoc
            $st.PackActive = $false
            if (-not $fb.Ok) {
                $st.PackFailed = $true
                $st.PackIndet = $false
                $lblPackStep.Text = "Could not create zip: $($fb.Error)"
                $lblPackStep.ForeColor = $cErrFg
                $lblPackPct.Text = "Error"
                $lblPackPct.ForeColor = $cErrFg
                $packBar.Invalidate()
                & $setPackingUiEnabled $true
                return
            }
            $zpFb = if ($fb.PSObject.Properties['ZipPaths'] -and @($fb.ZipPaths).Count -gt 0) { [string[]]@($fb.ZipPaths) } elseif ($fb.ZipPath) { [string[]]@([string]$fb.ZipPath) } else { [string[]]@() }
            $zsFb = if ($fb.PSObject.Properties['ZipSizes'] -and @($fb.ZipSizes).Count -gt 0) { [long[]]@($fb.ZipSizes) } else { [long[]]@([long]$fb.ZipBytes) }
            $sSumFb = if ($selSess -and $selSess.Display) { [string]$selSess.Display } elseif ($fb.PSObject.Properties['SessionSummary']) { [string]$fb.SessionSummary } else { "" }
            & $finishZipSubmit $zpFb $zsFb ([long]$fb.ZipBytes) $sSumFb
        } else {
            $st.PackActive = $false
            & $setPackingUiEnabled $true
        }
    })

    $dlg.Add_FormClosing({
        param($s, $e)
        $st = $script:prUi
        $pk = $st.Packer
        if ($pk -and -not $pk.Done) {
            $st.PackCancel = $true
            $lblPackStep.Text = "Cancelling and cleaning up..."
            $btnClose.Enabled = $false
            $pk.Cancel()
            if (-not $packTimer.Enabled) { $packTimer.Start() }
            $e.Cancel = $true
        }
    })

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo) -and $MockCapture) {
        $dlg.Add_Shown({
            $script:prUi.SuppressSess = $true
            try {
                $cmbSess.Items.Clear()
                [void]$cmbSess.Items.Add([string]$MockCapture.SessionDisplay)
                $cmbSess.SelectedIndex = 0
            } finally {
                $script:prUi.SuppressSess = $false
            }
            $script:prUi.CrashStats = $MockCapture.CrashStats
            $script:prUi.Metrics = $MockCapture.Metrics
            $script:prUi.Satisfaction = if ($MockCapture.Satisfaction) { [string]$MockCapture.Satisfaction } else { "Good" }
            if ($MockCapture.Checklist) { $script:prUi.Checklist = $MockCapture.Checklist }
            if ($MockCapture.Notes) { $txtNotes.Text = [string]$MockCapture.Notes }
            & $updateSatVisuals
            foreach ($cd in $chkDefs) { & $updateChipVisual $cd.K }
            & $applyMetricsToCards $script:prUi.Metrics $script:prUi.CrashStats
            & $updateTitleAuto
            & $refreshPreview
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $dlg.Close()
        })
    } else {
        $dlg.Add_Shown({
            & $updateSatVisuals
            & $loadSessionsList
            [void]$btnOpenGh.Focus()
        })
    }

    if ($OwnerForm) { [void]$dlg.ShowDialog($OwnerForm) } else { [void]$dlg.ShowDialog() }
    try { $packTimer.Stop(); $packTimer.Dispose() } catch {}
    $dlg.Dispose()
}
