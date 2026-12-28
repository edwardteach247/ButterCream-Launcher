# ButterCream Community Bench & Share Module (launcher\bin\bench-share.ps1)
# Builds a 100% local, user-approved, privacy-scrubbed compatibility & performance
# bundle (.zip) containing ONLY hardware/driver specs, frametime metrics, instant
# PC tuning tips, optional scrubbed settings/log excerpt, and optional opt-in screenshots.
# Zero inbound access, zero background network uploads, zero save files or credentials.
#
# Windows PowerShell 5.1 compatible.

function Get-BenchShareScrubbedText([string]$Text) {
    if ([string]::IsNullOrEmpty($Text)) { return "" }
    $out = $Text
    if (Get-Command Scrub-LogTextForPrivacy -ErrorAction SilentlyContinue) {
        $out = Scrub-LogTextForPrivacy $out
    }
    try {
        # Strip ANSI escape sequences
        if ($out.IndexOf([char]27) -ge 0) {
            $out = [Regex]::Replace($out, '\x1b\[[0-9;]*m', '')
        }
        $uName = $env:USERNAME
        if (-not [string]::IsNullOrWhiteSpace($uName)) {
            $escU = [Regex]::Escape($uName)
            $out = [Regex]::Replace($out, "(?i)([A-Za-z]:[\\/]Users[\\/])$escU([\\/])", '${1}<USER>${2}')
            $out = [Regex]::Replace($out, "(?i)\b$escU\b", "<USER>")
        }
        $uProf = $env:USERPROFILE
        if (-not [string]::IsNullOrWhiteSpace($uProf)) {
            $out = [Regex]::Replace($out, "(?i)$([Regex]::Escape($uProf))", "C:\Users\<USER>")
        }
        # Redact any other Users profile directory segment
        $out = [Regex]::Replace($out, "(?i)([A-Za-z]:[\\/]Users[\\/])[^\\/\r\n`"'<>|]+([\\/])", '${1}<USER>${2}')
        $cName = $env:COMPUTERNAME
        if (-not [string]::IsNullOrWhiteSpace($cName) -and $cName.Length -ge 2) {
            $out = [Regex]::Replace($out, "(?i)\b$([Regex]::Escape($cName))\b", "<HOST>")
        }
        $uDom = $env:USERDOMAIN
        if (-not [string]::IsNullOrWhiteSpace($uDom) -and $uDom.Length -ge 2 -and $uDom -notmatch '^(?i)(NT AUTHORITY|BUILTIN|WORKGROUP)$') {
            $out = [Regex]::Replace($out, "(?i)\b$([Regex]::Escape($uDom))\\", "<DOMAIN>\")
        }
        # Redact UNC share host/share names
        $out = [Regex]::Replace($out, '\\\\[A-Za-z0-9._-]+\\[A-Za-z0-9.$_-]+', '\\<HOST>\<SHARE>')
        # Redact common token/key query parameters or headers if ever logged
        $out = [Regex]::Replace($out, '(?i)(token|api[_-]?key|authorization|bearer|secret|password)(\s*[:=]\s*)([^\s,;]+)', '${1}${2}<REDACTED>')
        # Redact LARP_OWNED, xstore owned lists, store IDs, product IDs, and entitlements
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

function Format-BenchShareNumber([double]$Value, [int]$Decimals = 1) {
    $fmt = if ($Decimals -gt 0) { "0." + ("0" * $Decimals) } else { "0" }
    return $Value.ToString($fmt, [System.Globalization.CultureInfo]::InvariantCulture)
}

function ConvertTo-BenchShareSlug([string]$Raw) {
    if ([string]::IsNullOrWhiteSpace($Raw)) { return "pc" }
    $s = $Raw.ToLowerInvariant()
    $s = $s -replace 'nvidia\s+geforce\s+', ''
    $s = $s -replace 'amd\s+radeon\s+', ''
    $s = $s -replace 'intel\(r\)\s+arc\(tm\)\s+', 'arc-'
    $s = $s -replace '[^a-z0-9]+', '-'
    $s = $s.Trim('-')
    if ($s.Length -gt 28) { $s = $s.Substring(0, 28).TrimEnd('-') }
    if (-not $s) { return "pc" }
    return $s
}

function Get-BenchShareGpuVendorBucket([string]$GpuName) {
    if ([string]::IsNullOrWhiteSpace($GpuName)) { return "unknown" }
    if ($GpuName -match '(?i)RTX\s*50\d\d') { return "nvidia-blackwell" }
    if ($GpuName -match '(?i)RTX\s*40\d\d') { return "nvidia-ada" }
    if ($GpuName -match '(?i)RTX\s*30\d\d') { return "nvidia-ampere" }
    if ($GpuName -match '(?i)RTX\s*20\d\d|GTX\s*16\d\d') { return "nvidia-turing" }
    if ($GpuName -match '(?i)GTX\s*10\d\d') { return "nvidia-pascal" }
    if ($GpuName -match '(?i)RX\s*9\d\d\d') { return "amd-rdna4" }
    if ($GpuName -match '(?i)RX\s*7\d\d\d') { return "amd-rdna3" }
    if ($GpuName -match '(?i)RX\s*6\d\d\d') { return "amd-rdna2" }
    if ($GpuName -match '(?i)RX\s*(5\d\d|VEGA|5\d\d\d)') { return "amd-legacy" }
    if ($GpuName -match '(?i)Arc\s*B\d\d\d') { return "intel-battlemage" }
    if ($GpuName -match '(?i)Arc\s*A\d\d\d') { return "intel-alchemist" }
    if ($GpuName -match '(?i)NVIDIA|GeForce') { return "nvidia-other" }
    if ($GpuName -match '(?i)AMD|Radeon') { return "amd-other" }
    if ($GpuName -match '(?i)Intel') { return "intel-other" }
    return "unknown"
}

function Get-BenchShareSystemSummary {
    param(
        [string]$RootDir = "",
        $GpuInfo = $null,
        $SysAudit = $null,
        [string]$Preset = "",
        [string]$PipelineMode = "",
        [string]$Resolution = "",
        [string]$BuildTag = "",
        [string]$LauncherVersion = ""
    )

    $cpuModel = "Unknown"
    $cpuVendor = "Unknown"
    $cpuCores = 0
    $cpuThreads = [Environment]::ProcessorCount
    $cpuHybrid = $false
    $ramGb = 0.0
    $osLabel = "Windows"
    $osBuild = [Environment]::OSVersion.Version.Build

    try {
        $cpu = Get-CimInstance -ClassName "Win32_Processor" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cpu) {
            if ($cpu.Name) { $cpuModel = ([string]$cpu.Name).Trim() }
            if ($cpu.NumberOfCores) { $cpuCores = [int]$cpu.NumberOfCores }
            if ($cpu.NumberOfLogicalProcessors) { $cpuThreads = [int]$cpu.NumberOfLogicalProcessors }
            $mfg = if ($cpu.Manufacturer) { [string]$cpu.Manufacturer } else { "" }
            if ($mfg -match '(?i)AMD' -or $cpuModel -match '(?i)Ryzen|AMD') { $cpuVendor = "AMD" }
            elseif ($mfg -match '(?i)Intel' -or $cpuModel -match '(?i)Intel|Core\(TM\)') { $cpuVendor = "Intel" }
            elseif ($mfg) { $cpuVendor = $mfg.Trim() }
            $cpuHybrid = ($cpuVendor -eq "Intel") -and ($cpuModel -match 'i[3579]-1[234]\d{2,3}|Core\(TM\)\s+Ultra')
        }
    } catch {}

    try {
        $osCim = Get-CimInstance -ClassName "Win32_OperatingSystem" -ErrorAction SilentlyContinue
        if ($osCim -and $osCim.TotalVisibleMemorySize) {
            $ramGb = [Math]::Round(([double]$osCim.TotalVisibleMemorySize) / 1MB, 1)
        }
    } catch {}

    try {
        $cv = Get-ItemProperty -LiteralPath "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion" -ErrorAction SilentlyContinue
        if ($cv.CurrentBuildNumber) { $osBuild = [int]$cv.CurrentBuildNumber }
        $dispVer = if ($cv.DisplayVersion) { ([string]$cv.DisplayVersion).Trim() } else { "" }
        $osShort = if ($osBuild -ge 22000) { "Win11" } else { "Win10" }
        $osLabel = if ($dispVer) { "$osShort $dispVer (Build $osBuild)" } else { "$osShort (Build $osBuild)" }
    } catch {}

    $gpuName = "Unknown"
    $vramGb = 0.0
    $driverVer = ""
    if ($GpuInfo) {
        if ($GpuInfo.PSObject.Properties['Name'] -and $GpuInfo.Name) { $gpuName = [string]$GpuInfo.Name }
        if ($GpuInfo.PSObject.Properties['VramGb'] -and $GpuInfo.VramGb) { $vramGb = [Math]::Round([double]$GpuInfo.VramGb, 1) }
        if ($GpuInfo.PSObject.Properties['DriverVersion'] -and $GpuInfo.DriverVersion) { $driverVer = [string]$GpuInfo.DriverVersion }
    }
    if (-not $driverVer -and $gpuName -ne "Unknown") {
        try {
            $vc = Get-CimInstance -ClassName "Win32_VideoController" -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -and $_.Name.Trim() -eq $gpuName.Trim() } | Select-Object -First 1
            if ($vc -and $vc.DriverVersion) { $driverVer = [string]$vc.DriverVersion }
        } catch {}
    }

    $rebarState = "UNKNOWN"
    $hagsState = "UNKNOWN"
    $devModeState = "UNKNOWN"
    $pagefileState = "UNKNOWN"
    $nvHeapMb = $null
    $onBattery = $false

    if ($SysAudit) {
        if ($SysAudit.PSObject.Properties['RebarState'] -and $SysAudit.RebarState) { $rebarState = [string]$SysAudit.RebarState }
        $allItems = @()
        if ($SysAudit.PSObject.Properties['ReqItems'] -and $SysAudit.ReqItems) { $allItems += @($SysAudit.ReqItems) }
        if ($SysAudit.PSObject.Properties['PerfItems'] -and $SysAudit.PerfItems) { $allItems += @($SysAudit.PerfItems) }
        foreach ($it in $allItems) {
            if (-not $it -or -not $it.PSObject.Properties['Name']) { continue }
            $nm = [string]$it.Name
            $val = if ($it.PSObject.Properties['Value']) { [string]$it.Value } else { "" }
            if ($nm -match '(?i)Pagefile') { $pagefileState = $val }
            elseif ($nm -match '(?i)Developer Mode') { $devModeState = $val }
            elseif ($nm -match '(?i)HAGS|Hardware-Accelerated GPU Scheduling') { $hagsState = $val }
            elseif ($nm -match '(?i)Resizable BAR' -and $rebarState -eq "UNKNOWN") { $rebarState = $val }
            elseif ($nm -match '(?i)NVIDIA.*Heap|Shader Heap') {
                if ($val -match '(\d{3,5})\s*MiB') { $nvHeapMb = [int]$Matches[1] }
            }
        }
    }
    if (Get-Command Get-BatteryPowerStatus -ErrorAction SilentlyContinue) {
        try {
            $bat = Get-BatteryPowerStatus
            if ($bat -and $bat.PSObject.Properties['OnBattery']) { $onBattery = [bool]$bat.OnBattery }
        } catch {}
    }

    if (-not $BuildTag -and $RootDir) {
        $verTxt = Join-Path $RootDir "bin\version.txt"
        if (Test-Path -LiteralPath $verTxt -PathType Leaf) {
            try { $BuildTag = ([System.IO.File]::ReadAllText($verTxt)).Trim() } catch {}
        }
    }

    return [PSCustomObject]@{
        schema_version   = 1
        bundle_kind      = "community-compat-bench"
        generated_utc    = [DateTime]::UtcNow.ToString("o")
        launcher_version = $LauncherVersion
        build_tag        = $BuildTag
        preset           = $Preset
        pipeline_mode    = $PipelineMode
        resolution       = $Resolution
        os               = $osLabel
        os_build         = $osBuild
        cpu_vendor       = $cpuVendor
        cpu_model        = (Get-BenchShareScrubbedText $cpuModel)
        cpu_cores        = $cpuCores
        cpu_threads      = $cpuThreads
        cpu_hybrid       = $cpuHybrid
        ram_gb           = $ramGb
        gpu_model        = $gpuName
        gpu_arch_bucket  = (Get-BenchShareGpuVendorBucket $gpuName)
        vram_gb          = $vramGb
        driver_version   = $driverVer
        rebar_state      = $rebarState
        hags_state       = $hagsState
        dev_mode         = $devModeState
        pagefile         = $pagefileState
        nv_shader_heap_mb = $nvHeapMb
        on_battery       = $onBattery
    }
}

function Find-LatestBenchShareSession([string]$RootDir) {
    $res = [PSCustomObject]@{
        Found    = $false
        LogPath  = ""
        CsvPath  = ""
        Name     = ""
        Modified = [DateTime]::MinValue
        Preset   = ""
        Channel  = "release"
        IsCsv    = $false
    }
    if ([string]::IsNullOrWhiteSpace($RootDir)) { return $res }
    $logsDir = Join-Path $RootDir "logs"
    if (-not (Test-Path -LiteralPath $logsDir -PathType Container)) { return $res }
    $logs = @(Get-ChildItem -LiteralPath $logsDir -Filter "buttercre*.log" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notmatch '-phases\.log$' } |
        Sort-Object LastWriteTime -Descending)
    if ($logs.Count -eq 0) { return $res }

    # Prefer the newest session that has a sibling frametimes CSV if within the latest 10 logs, else newest log.
    $pick = $logs[0]
    $bestCsv = ""
    foreach ($lf in ($logs | Select-Object -First 10)) {
        $csvCand = Join-Path $logsDir ([System.IO.Path]::GetFileNameWithoutExtension($lf.Name) + "-frametimes.csv")
        if (Test-Path -LiteralPath $csvCand -PathType Leaf) {
            $fiCsv = Get-Item -LiteralPath $csvCand -ErrorAction SilentlyContinue
            if ($fiCsv -and $fiCsv.Length -gt 100) {
                $pick = $lf
                $bestCsv = $csvCand
                break
            }
        }
    }
    $res.Found = $true
    $res.LogPath = $pick.FullName
    $res.CsvPath = $bestCsv
    $res.Name = $pick.Name
    $res.Modified = $pick.LastWriteTime
    $res.IsCsv = (-not [string]::IsNullOrWhiteSpace($bestCsv))
    if ($pick.Name -match '^buttercre(?:am|me)-LITE-[a-z0-9-]+-([a-z0-9]+)-') {
        $res.Preset = $Matches[1]
        $res.Channel = "release"
    } elseif ($pick.Name -match '^buttercre(?:am|me)-DIAG-([a-z0-9]+)-') {
        $res.Preset = $Matches[1]
        $res.Channel = "diag"
    } elseif ($pick.Name -match '^buttercre(?:am|me)-([a-z0-9]+)-') {
        $res.Preset = $Matches[1]
        $res.Channel = "release"
    }
    return $res
}

function Get-BenchShareMetrics {
    param(
        [string]$LogPath = "",
        [string]$CsvPath = "",
        [int]$MinDraws = 100
    )
    $m = [PSCustomObject]@{
        source             = "none"
        frames             = 0
        duration_s         = 0.0
        avg_fps            = 0.0
        med_fps            = 0.0
        low1_fps           = 0.0
        low01_fps          = 0.0
        med_ms             = 0.0
        p95_ms             = 0.0
        p99_ms             = 0.0
        worst_ms           = 0.0
        hitches_33ms       = 0
        hitch_threshold_ms = 33
        hitches_100ms      = 0
        dropped_pso_count  = 0
        d3d12_error_count  = 0
        oom_pso_count      = 0
        crashed            = $false
        exit_code          = ""
    }

    # 1. Parse frametimes CSV directly (exact per-frame intervals, draws >= MinDraws to skip menus)
    if (-not [string]::IsNullOrWhiteSpace($CsvPath) -and (Test-Path -LiteralPath $CsvPath -PathType Leaf)) {
        try {
            $fs = [System.IO.File]::Open($CsvPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 32768)
            try {
                $header = $sr.ReadLine()
                if ($header) {
                    $cols = $header -split ","
                    $idxMs = -1; $idxDraws = -1; $idxTs = -1
                    for ($i = 0; $i -lt $cols.Length; $i++) {
                        $h = $cols[$i].Trim().ToLowerInvariant()
                        if ($h -in @("frame_ms", "ms", "frametime_ms", "dt_ms")) { $idxMs = $i }
                        elseif ($h -in @("draws", "draw_count")) { $idxDraws = $i }
                        elseif ($h -in @("t_ms", "time_ms", "elapsed_ms")) { $idxTs = $i }
                    }
                    if ($idxMs -ge 0) {
                        $vals = New-Object System.Collections.Generic.List[double]
                        $firstT = $null; $lastT = $null
                        while (-not $sr.EndOfStream) {
                            $ln = $sr.ReadLine()
                            if (-not $ln) { continue }
                            $parts = $ln -split ","
                            if ($parts.Length -le $idxMs) { continue }
                            if ($idxDraws -ge 0 -and $parts.Length -gt $idxDraws) {
                                $dv = 0
                                if ([int]::TryParse($parts[$idxDraws].Trim(), [ref]$dv) -and $dv -lt $MinDraws) { continue }
                            }
                            $fv = 0.0
                            if ([double]::TryParse($parts[$idxMs].Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$fv)) {
                                if ($fv -gt 0.1 -and $fv -lt 60000.0) {
                                    $vals.Add($fv)
                                    if ($idxTs -ge 0 -and $parts.Length -gt $idxTs) {
                                        $tv = 0.0
                                        if ([double]::TryParse($parts[$idxTs].Trim(), [System.Globalization.NumberStyles]::Float, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$tv)) {
                                            if ($null -eq $firstT) { $firstT = $tv }
                                            $lastT = $tv
                                        }
                                    }
                                }
                            }
                        }
                        if ($vals.Count -ge 10) {
                            $arr = $vals.ToArray()
                            [Array]::Sort($arr)
                            $n = $arr.Length
                            $sumMs = 0.0; $o33 = 0; $o100 = 0
                            foreach ($x in $arr) {
                                $sumMs += $x
                                if ($x -ge 33.0) { $o33++ }
                                if ($x -ge 100.0) { $o100++ }
                            }
                            $m.source = "frametimes_csv"
                            $m.frames = $n
                            $m.duration_s = if ($null -ne $firstT -and $null -ne $lastT -and $lastT -gt $firstT) { [Math]::Round(($lastT - $firstT) / 1000.0, 1) } else { [Math]::Round($sumMs / 1000.0, 1) }
                            $m.avg_fps = if ($sumMs -gt 0) { [Math]::Round((1000.0 * $n) / $sumMs, 1) } else { 0.0 }
                            $med = $arr[[int][Math]::Floor($n * 0.5)]
                            $m.med_ms = [Math]::Round($med, 2)
                            $m.med_fps = if ($med -gt 0) { [Math]::Round(1000.0 / $med, 1) } else { 0.0 }
                            $m.p95_ms = [Math]::Round($arr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.95))], 2)
                            $m.p99_ms = [Math]::Round($arr[[int][Math]::Min($n - 1, [Math]::Floor($n * 0.99))], 2)
                            $m.worst_ms = [Math]::Round($arr[$n - 1], 2)
                            $cnt1 = [Math]::Max(1, [int][Math]::Ceiling($n * 0.01))
                            $sum1 = 0.0; for ($i = $n - $cnt1; $i -lt $n; $i++) { $sum1 += $arr[$i] }
                            $m.low1_fps = if ($sum1 -gt 0) { [Math]::Round((1000.0 * $cnt1) / $sum1, 1) } else { 0.0 }
                            $cnt01 = [Math]::Max(1, [int][Math]::Ceiling($n * 0.001))
                            $sum01 = 0.0; for ($i = $n - $cnt01; $i -lt $n; $i++) { $sum01 += $arr[$i] }
                            $m.low01_fps = if ($sum01 -gt 0) { [Math]::Round((1000.0 * $cnt01) / $sum01, 1) } else { 0.0 }
                            $m.hitches_33ms = $o33
                            $m.hitch_threshold_ms = 33
                            $m.hitches_100ms = $o100
                        }
                    }
                }
            } finally {
                $sr.Dispose()
                $fs.Dispose()
            }
        } catch {}
    }

    # 2. Scan log for crashes, dropped PSOs, D3D12 errors, OOM, and fallback FPS intervals if no CSV
    if (-not [string]::IsNullOrWhiteSpace($LogPath) -and (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
        try {
            $fs = [System.IO.File]::Open($LogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true, 32768)
            $logAvgs = New-Object System.Collections.Generic.List[double]
            $logMeds = New-Object System.Collections.Generic.List[double]
            $logP95s = New-Object System.Collections.Generic.List[double]
            $logP99s = New-Object System.Collections.Generic.List[double]
            $logLow1s = New-Object System.Collections.Generic.List[double]
            $logWorst = 0.0
            $logO33 = 0; $logO50 = 0; $logO100 = 0
            $logSaw33 = $false; $logSaw50 = $false
            try {
                while (-not $sr.EndOfStream) {
                    $ln = $sr.ReadLine()
                    if (-not $ln) { continue }
                    if ($ln -match 'without a host pipeline' -and $ln -match 'dropped per frame:\s*(\d+)') {
                        $dp = [int]$Matches[1]
                        if ($dp -gt 0) { $m.dropped_pso_count += $dp }
                    }
                    if ($ln -match 'D3D12\s+ERROR|DXGI_ERROR_DEVICE_REMOVED|DXGI_ERROR_DEVICE_HUNG|0x887A0005|0x887A0006') {
                        $m.d3d12_error_count++
                    }
                    if ($ln -match '0x8007000[eE]|E_OUTOFMEMORY') {
                        $m.oom_pso_count++
                    }
                    if ($ln -match 'exited with code\s+(-?\d+)\s*\((0x[0-9A-Fa-f]+)\)') {
                        $codeVal = 0; [void][int]::TryParse($Matches[1], [ref]$codeVal)
                        $m.exit_code = $Matches[2].ToUpperInvariant()
                        if ($codeVal -ne 0 -and $codeVal -ne -1073741510) { $m.crashed = $true }
                    }
                    if ($ln -match 'thread\s+.*\s+panicked|FATAL\s+') { $m.crashed = $true }
                    if ($m.source -eq "none" -and $ln -match 'frames=(\d+)\s+avg_fps=([0-9.]+)\s+med_ms=([0-9.]+)\s+p95_ms=([0-9.]+)\s+p99_ms=([0-9.]+)\s+low1_fps=([0-9.]+).*?worst_ms=([0-9.]+)\s+over(33|50)=(\d+)\s+over100=(\d+)') {
                        $inv = [System.Globalization.CultureInfo]::InvariantCulture
                        $fCnt = [int]$Matches[1]
                        $aFps = [double]::Parse($Matches[2], $inv)
                        $md = [double]::Parse($Matches[3], $inv)
                        if ($fCnt -ge 20 -and $aFps -gt 1.0 -and $md -gt 0.5) {
                            $logAvgs.Add($aFps)
                            $logMeds.Add($md)
                            $logP95s.Add([double]::Parse($Matches[4], $inv))
                            $logP99s.Add([double]::Parse($Matches[5], $inv))
                            $logLow1s.Add([double]::Parse($Matches[6], $inv))
                            $wMs = [double]::Parse($Matches[7], $inv)
                            if ($wMs -gt $logWorst) { $logWorst = $wMs }
                            if ($Matches[8] -eq "33") {
                                $logSaw33 = $true
                                $logO33 += [int]$Matches[9]
                            } else {
                                $logSaw50 = $true
                                $logO50 += [int]$Matches[9]
                            }
                            $logO100 += [int]$Matches[10]
                        }
                    }
                }
            } finally {
                $sr.Dispose()
                $fs.Dispose()
            }
            if ($m.source -eq "none" -and $logAvgs.Count -gt 0) {
                $m.source = "log_intervals"
                $m.frames = $logAvgs.Count
                $m.avg_fps = [Math]::Round((($logAvgs | Measure-Object -Average).Average), 1)
                $sortedMeds = @($logMeds | Sort-Object)
                $mdVal = $sortedMeds[[int][Math]::Floor($sortedMeds.Length * 0.5)]
                $m.med_ms = [Math]::Round($mdVal, 2)
                $m.med_fps = if ($mdVal -gt 0) { [Math]::Round(1000.0 / $mdVal, 1) } else { 0.0 }
                $sortedP95 = @($logP95s | Sort-Object)
                $sortedP99 = @($logP99s | Sort-Object)
                $sortedLow = @($logLow1s | Sort-Object)
                $m.p95_ms = [Math]::Round($sortedP95[[int][Math]::Floor($sortedP95.Length * 0.5)], 2)
                $m.p99_ms = [Math]::Round($sortedP99[[int][Math]::Floor($sortedP99.Length * 0.5)], 2)
                $m.low1_fps = [Math]::Round($sortedLow[[int][Math]::Floor($sortedLow.Length * 0.5)], 1)
                $m.worst_ms = [Math]::Round($logWorst, 2)
                if ($logSaw33 -or -not $logSaw50) {
                    $m.hitch_threshold_ms = 33
                    $m.hitches_33ms = $logO33
                } else {
                    $m.hitch_threshold_ms = 50
                    $m.hitches_33ms = $null
                    $m | Add-Member -NotePropertyName hitches_50ms -NotePropertyValue $logO50 -Force
                }
                $m.hitches_100ms = $logO100
            }
        } catch {}
    }

    return $m
}

function Get-BenchShareHealthTips($SysInfo, $Metrics = $null) {
    $tips = New-Object System.Collections.Generic.List[string]
    if ($SysInfo) {
        if ($SysInfo.rebar_state -match '(?i)OFF|Disabled') {
            $tips.Add("Resizable BAR / SAM is OFF - enable Above 4G Decoding + ReBAR in BIOS to cut streaming stalls.")
        }
        if ($SysInfo.dev_mode -match '(?i)OFF|Disabled') {
            $tips.Add("Windows Developer Mode is OFF - REQUIRED on Windows 10 / pre-24H2 for ReBAR GPU_UPLOAD (massive boost), plus saves CPU on background shader compiles.")
        }
        if ($null -ne $SysInfo.nv_shader_heap_mb -and $SysInfo.nv_shader_heap_mb -le 512) {
            $tips.Add("NVIDIA shader heap is capped at $($SysInfo.nv_shader_heap_mb) MiB - click 'Fix GPU Heap / TDR' in Common Fixes to lift to 1024 MiB.")
        }
        if ($SysInfo.on_battery) {
            $tips.Add("PC is on battery - plug in AC power before benchmarking for accurate FPS.")
        }
        if ($SysInfo.ram_gb -gt 0 -and $SysInfo.ram_gb -lt 16.5) {
            $tips.Add("16 GB RAM or less detected - close browsers/overlays before testing to reduce streaming hitches.")
        }
        if ($SysInfo.pagefile -match '(?i)Disabled|No Pagefile|below') {
            $tips.Add("Windows Pagefile needs attention - use 'Fix Pagefile (Admin)' in Common Fixes to avoid OOM crashes.")
        }
    }
    if ($Metrics) {
        if ($Metrics.oom_pso_count -gt 0) {
            $tips.Add("Log showed $($Metrics.oom_pso_count) E_OUTOFMEMORY (0x8007000E) event(s) - lift NVIDIA shader heap or lower preset.")
        }
        if ($Metrics.d3d12_error_count -gt 0) {
            $tips.Add("Log showed $($Metrics.d3d12_error_count) D3D12/device-removed error line(s) - include this bundle when reporting.")
        }
        if ($Metrics.hitches_100ms -ge 5) {
            $tips.Add("Detected $($Metrics.hitches_100ms) heavy hitch(es) (>=100 ms) - try Full Catalog (~94k) shader precompile if you used Used Only.")
        }
    }
    if ($tips.Count -eq 0) {
        $tips.Add("System checks look healthy - great baseline for sharing!")
    }
    return @($tips)
}

function Format-BenchShareScorecardMarkdown($SysInfo, $Metrics, [string[]]$Tips, [string]$UserNote = "") {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("# ButterCream Community Compat & Perf Scorecard")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("> Privacy-scrubbed locally: NO saves, NO Windows username/hostname, NO full user paths, NO IP or tokens.")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("## Hardware & Build")
    [void]$sb.AppendLine("| Field | Value |")
    [void]$sb.AppendLine("| --- | --- |")
    [void]$sb.AppendLine("| GPU | $($SysInfo.gpu_model) ($($SysInfo.vram_gb) GB, ``$($SysInfo.gpu_arch_bucket)``) |")
    [void]$sb.AppendLine("| Driver | ``$($SysInfo.driver_version)`` |")
    [void]$sb.AppendLine("| CPU | $($SysInfo.cpu_model) ($($SysInfo.cpu_cores)C / $($SysInfo.cpu_threads)T, $($SysInfo.cpu_vendor)) |")
    [void]$sb.AppendLine("| RAM / OS | $($SysInfo.ram_gb) GB RAM · $($SysInfo.os) |")
    [void]$sb.AppendLine("| Tuning | ReBAR: ``$($SysInfo.rebar_state)`` · HAGS: ``$($SysInfo.hags_state)`` · DevMode: ``$($SysInfo.dev_mode)`` |")
    $buildDisp = if (-not [string]::IsNullOrWhiteSpace($SysInfo.build_tag)) { "``$($SysInfo.build_tag)``" } else { "``local/none``" }
    $presetDisp = if (-not [string]::IsNullOrWhiteSpace($SysInfo.preset)) { "``$($SysInfo.preset)``" } else { "``default``" }
    $resDisp = if (-not [string]::IsNullOrWhiteSpace($SysInfo.resolution) -and $SysInfo.resolution -ne "default") { " · ``$($SysInfo.resolution)``" } else { "" }
    [void]$sb.AppendLine("| Build / Preset | $buildDisp (Launcher ``v$($SysInfo.launcher_version)``) · $presetDisp$resDisp |")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("## Performance Summary (``$($Metrics.source)``)")
    [void]$sb.AppendLine("| Metric | Value |")
    [void]$sb.AppendLine("| --- | ---: |")
    [void]$sb.AppendLine("| Avg FPS / Median FPS | $(Format-BenchShareNumber $Metrics.avg_fps 1) / $(Format-BenchShareNumber $Metrics.med_fps 1) |")
    [void]$sb.AppendLine("| 1% Low / 0.1% Low | $(Format-BenchShareNumber $Metrics.low1_fps 1) / $(Format-BenchShareNumber $Metrics.low01_fps 1) |")
    [void]$sb.AppendLine("| Frame Time (med / p95 / p99 / worst) | $(Format-BenchShareNumber $Metrics.med_ms 2) / $(Format-BenchShareNumber $Metrics.p95_ms 2) / $(Format-BenchShareNumber $Metrics.p99_ms 2) / $(Format-BenchShareNumber $Metrics.worst_ms 2) ms |")
    $hThresh = if ($Metrics.PSObject.Properties['hitch_threshold_ms'] -and $Metrics.hitch_threshold_ms) { [int]$Metrics.hitch_threshold_ms } else { 33 }
    $hCount = if ($hThresh -eq 50 -and $Metrics.PSObject.Properties['hitches_50ms']) { $Metrics.hitches_50ms } else { $Metrics.hitches_33ms }
    [void]$sb.AppendLine("| Hitches (>=$hThresh ms / >=100 ms) | $hCount / $($Metrics.hitches_100ms) |")
    [void]$sb.AppendLine("| Dropped PSOs / D3D12 Err / OOM | $($Metrics.dropped_pso_count) / $($Metrics.d3d12_error_count) / $($Metrics.oom_pso_count) |")
    [void]$sb.AppendLine("| Crashed / Exit Code | $($Metrics.crashed) / ``$($Metrics.exit_code)`` |")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("## PC Health & Tuning Notes")
    foreach ($t in @($Tips)) {
        [void]$sb.AppendLine("- $t")
    }
    if (-not [string]::IsNullOrWhiteSpace($UserNote)) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("## Tester Notes")
        [void]$sb.AppendLine((Get-BenchShareScrubbedText $UserNote.Trim()))
    }
    return $sb.ToString()
}

function Read-BenchShareLogExcerpt([string]$LogPath, [int]$MaxBytes = 524288) {
    if ([string]::IsNullOrWhiteSpace($LogPath) -or -not (Test-Path -LiteralPath $LogPath -PathType Leaf)) { return "" }
    $fs = $null
    try {
        $fs = [System.IO.File]::Open($LogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        if ($fs.Length -le $MaxBytes) {
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
            $txt = $sr.ReadToEnd()
            $sr.Dispose()
            return (Get-BenchShareScrubbedText $txt)
        }
        $headBytes = [Math]::Min(65536, [int]($MaxBytes / 4))
        $tailBytes = $MaxBytes - $headBytes
        $headBuf = New-Object byte[] $headBytes
        $nH = $fs.Read($headBuf, 0, $headBytes)
        $fs.Seek(-$tailBytes, [System.IO.SeekOrigin]::End) | Out-Null
        $tailBuf = New-Object byte[] $tailBytes
        $nT = $fs.Read($tailBuf, 0, $tailBytes)
        $enc = New-Object System.Text.UTF8Encoding($false)
        $headTxt = $enc.GetString($headBuf, 0, $nH)
        $tailTxt = $enc.GetString($tailBuf, 0, $nT)
        $combined = $headTxt + "`r`n`r`n... [truncated middle of log for compact bundle] ...`r`n`r`n" + $tailTxt
        return (Get-BenchShareScrubbedText $combined)
    } catch {
        return ""
    } finally {
        if ($fs) { $fs.Dispose() }
    }
}

function New-BenchShareBundle {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        $SysInfo,
        $Metrics,
        [string[]]$Tips = @(),
        [string]$LogPath = "",
        [string]$CsvPath = "",
        [string]$SettingsIniPath = "",
        [string]$UserNote = "",
        [bool]$IncludeSettings = $true,
        [bool]$IncludeLog = $true,
        [bool]$IncludeScreenshots = $false,
        [string]$OutDir = ""
    )
    Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop

    if ([string]::IsNullOrWhiteSpace($OutDir)) {
        $OutDir = Join-Path $RootDir "runs\bench-share"
    }
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

    $slug = ConvertTo-BenchShareSlug ([string]$SysInfo.gpu_model)
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $zipName = "buttercream-bench-$slug-$stamp.zip"
    $zipPath = Join-Path $OutDir $zipName
    $stageDir = Join-Path $OutDir ("_stage_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $stageDir -Force | Out-Null

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $includedFiles = New-Object System.Collections.Generic.List[string]
    try {
        # 1. system_info.json (scrubbed)
        $sysJson = ($SysInfo | ConvertTo-Json -Depth 6) + "`r`n"
        [System.IO.File]::WriteAllText((Join-Path $stageDir "system_info.json"), $sysJson, $utf8NoBom)
        $includedFiles.Add("system_info.json")

        # 2. result.json (metrics + health tips + optional user note)
        $resPayload = [PSCustomObject]@{
            schema_version = 1
            generated_utc  = [DateTime]::UtcNow.ToString("o")
            metrics        = $Metrics
            health_tips    = @($Tips)
            user_note      = if ($UserNote) { Get-BenchShareScrubbedText $UserNote.Trim() } else { "" }
        }
        $resJson = ($resPayload | ConvertTo-Json -Depth 6) + "`r`n"
        [System.IO.File]::WriteAllText((Join-Path $stageDir "result.json"), $resJson, $utf8NoBom)
        $includedFiles.Add("result.json")

        # 3. SCORECARD.md (human-readable summary ready to paste)
        $scoreMd = Format-BenchShareScorecardMarkdown -SysInfo $SysInfo -Metrics $Metrics -Tips $Tips -UserNote $UserNote
        [System.IO.File]::WriteAllText((Join-Path $stageDir "SCORECARD.md"), $scoreMd, $utf8NoBom)
        $includedFiles.Add("SCORECARD.md")

        # 4. frame_times.csv (numeric frame intervals only, capped at 8 MiB)
        if (-not [string]::IsNullOrWhiteSpace($CsvPath) -and (Test-Path -LiteralPath $CsvPath -PathType Leaf)) {
            $csvFi = Get-Item -LiteralPath $CsvPath -ErrorAction SilentlyContinue
            if ($csvFi -and $csvFi.Length -gt 0 -and $csvFi.Length -le 8388608) {
                Copy-Item -LiteralPath $CsvPath -Destination (Join-Path $stageDir "frame_times.csv") -Force
                $includedFiles.Add("frame_times.csv")
            }
        }

        # 5. buttercreme_scrubbed.log (head + tail excerpt, privacy-scrubbed)
        if ($IncludeLog -and -not [string]::IsNullOrWhiteSpace($LogPath) -and (Test-Path -LiteralPath $LogPath -PathType Leaf)) {
            $logExcerpt = Read-BenchShareLogExcerpt -LogPath $LogPath -MaxBytes 524288
            if ($logExcerpt) {
                [System.IO.File]::WriteAllText((Join-Path $stageDir "buttercreme_scrubbed.log"), $logExcerpt, $utf8NoBom)
                $includedFiles.Add("buttercreme_scrubbed.log")
            }
        }

        # 6. settings_scrubbed.ini (optional, default ON)
        if ($IncludeSettings -and -not [string]::IsNullOrWhiteSpace($SettingsIniPath) -and (Test-Path -LiteralPath $SettingsIniPath -PathType Leaf)) {
            try {
                $iniRaw = [System.IO.File]::ReadAllText($SettingsIniPath, [System.Text.Encoding]::UTF8)
                $iniScrub = Get-BenchShareScrubbedText $iniRaw
                [System.IO.File]::WriteAllText((Join-Path $stageDir "settings_scrubbed.ini"), $iniScrub, $utf8NoBom)
                $includedFiles.Add("settings_scrubbed.ini")
            } catch {}
        }

        # 7. screenshots/*.png (STRICT opt-in, default OFF; max 6 newest, max 12 MiB total)
        if ($IncludeScreenshots) {
            $shotRoots = @(
                (Join-Path $RootDir "screenshots"),
                (Join-Path $RootDir "data\7952987A\screenshots")
            )
            $pngs = @()
            foreach ($srDir in $shotRoots) {
                if (Test-Path -LiteralPath $srDir -PathType Container) {
                    $pngs += @(Get-ChildItem -LiteralPath $srDir -Filter "*.png" -File -ErrorAction SilentlyContinue)
                }
            }
            $pngs = @($pngs | Sort-Object LastWriteTime -Descending | Select-Object -First 6)
            if ($pngs.Count -gt 0) {
                $shotOut = Join-Path $stageDir "screenshots"
                New-Item -ItemType Directory -Path $shotOut -Force | Out-Null
                $totalShotBytes = [int64]0
                foreach ($pf in $pngs) {
                    if (($totalShotBytes + $pf.Length) -gt 12582912) { break }
                    Copy-Item -LiteralPath $pf.FullName -Destination (Join-Path $shotOut $pf.Name) -Force
                    $totalShotBytes += $pf.Length
                    $includedFiles.Add("screenshots/$($pf.Name)")
                }
            }
        }

        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($stageDir, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        $zipFi = Get-Item -LiteralPath $zipPath
        return [PSCustomObject]@{
            Ok             = $true
            ZipPath        = $zipPath
            SizeBytes      = $zipFi.Length
            SizeKb         = [Math]::Round($zipFi.Length / 1KB, 1)
            IncludedFiles  = @($includedFiles)
            ScorecardMd    = $scoreMd
            SystemInfoJson = $sysJson
        }
    } finally {
        if (Test-Path -LiteralPath $stageDir) {
            Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ==============================================================================
# Whipped ButterCream & Berry Espresso PNG Share Card (Single or A/B Variant)
# ==============================================================================
function New-BenchShareCardPng {
    param(
        [Parameter(Mandatory = $true)][string]$OutPath,
        [Parameter(Mandatory = $true)]$SysInfo,
        [Parameter(Mandatory = $true)]$Metrics,
        [object]$CompareSysInfo = $null,
        [object]$CompareMetrics = $null,
        [string]$LabelA = "Run A",
        [string]$LabelB = "Run B",
        [string]$UserNote = ""
    )
    Add-Type -AssemblyName System.Drawing
    $outDir = Split-Path -Parent $OutPath
    if ($outDir -and -not (Test-Path -LiteralPath $outDir -PathType Container)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }
    $w = 960; $h = 540
    $bmp = New-Object System.Drawing.Bitmap($w, $h, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bmp.SetResolution(96, 96)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit

        # Official Whipped ButterCream & Berry Espresso tokens
        $colBg     = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C
        $colCard   = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512
        $colSurf   = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19
        $colBorder = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129
        $colGold   = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A
        $colBerry  = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C
        $colInk    = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4
        $colMuted  = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6
        $colOnGold = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C
        $colOk     = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8
        $colWarn   = [System.Drawing.Color]::FromArgb(245, 185, 66)   # #F5B942
        $colBad    = [System.Drawing.Color]::FromArgb(242, 109, 125)  # #F26D7D

        $g.Clear($colBg)

        # Top dual-stop gradient bar (#F4C97A -> #F06E9C)
        $topRect = New-Object System.Drawing.Rectangle(0, 0, $w, 6)
        $gradBr = New-Object System.Drawing.Drawing2D.LinearGradientBrush($topRect, $colGold, $colBerry, 0.0)
        try { $g.FillRectangle($gradBr, $topRect) } finally { $gradBr.Dispose() }

        $fTitle  = New-Object System.Drawing.Font("Segoe UI", 22, [System.Drawing.FontStyle]::Bold)
        $fSub    = New-Object System.Drawing.Font("Segoe UI", 10.5, [System.Drawing.FontStyle]::Regular)
        $fSec    = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
        $fBigNum = New-Object System.Drawing.Font("Segoe UI", 26, [System.Drawing.FontStyle]::Bold)
        $fMedNum = New-Object System.Drawing.Font("Segoe UI", 16, [System.Drawing.FontStyle]::Bold)
        $fPill   = New-Object System.Drawing.Font("Segoe UI", 9.5, [System.Drawing.FontStyle]::Bold)
        $bGold   = New-Object System.Drawing.SolidBrush($colGold)
        $bBerry  = New-Object System.Drawing.SolidBrush($colBerry)
        $bInk    = New-Object System.Drawing.SolidBrush($colInk)
        $bMuted  = New-Object System.Drawing.SolidBrush($colMuted)
        $bOnGold = New-Object System.Drawing.SolidBrush($colOnGold)
        $bCard   = New-Object System.Drawing.SolidBrush($colCard)
        $bSurf   = New-Object System.Drawing.SolidBrush($colSurf)
        $pBorder = New-Object System.Drawing.Pen($colBorder, 1)
        $pGold   = New-Object System.Drawing.Pen($colGold, 1.5)
        try {
            $g.DrawString("ButterCream Benchmark Card", $fTitle, $bInk, 34, 24)
            $hasAb = ($null -ne $CompareMetrics)
            $pillText = if ($hasAb) { "A/B COMPARE" } else { "BENCH & SHARE" }
            $pillRect = New-Object System.Drawing.Rectangle(788, 30, 138, 30)
            $g.FillRectangle($bGold, $pillRect)
            $sfCenter = New-Object System.Drawing.StringFormat
            $sfCenter.Alignment = [System.Drawing.StringAlignment]::Center
            $sfCenter.LineAlignment = [System.Drawing.StringAlignment]::Center
            $g.DrawString($pillText, $fPill, $bOnGold, (New-Object System.Drawing.RectangleF(788, 30, 138, 30)), $sfCenter)

            $getPropStr = {
                param($Obj, [string[]]$Names, [string]$Def = "")
                if ($null -eq $Obj) { return $Def }
                foreach ($nm in $Names) {
                    if ($Obj.PSObject.Properties[$nm] -and $null -ne $Obj.$nm -and ([string]$Obj.$nm) -ne "") {
                        return [string]$Obj.$nm
                    }
                }
                return $Def
            }
            $gpuLine    = & $getPropStr $SysInfo @("gpu", "gpu_model", "GpuName") "GPU"
            $cpuLine    = & $getPropStr $SysInfo @("cpu", "cpu_model", "CpuModel") "CPU"
            $presetLine = & $getPropStr $SysInfo @("preset") "preset"
            $resLine    = & $getPropStr $SysInfo @("resolution") ""
            $metaStr = Get-BenchShareScrubbedText ("$gpuLine  |  $cpuLine  |  $presetLine" + $(if ($resLine) { " @ $resLine" } else { "" }))
            $g.DrawString($metaStr, $fSub, $bMuted, (New-Object System.Drawing.RectangleF(36, 70, 890, 26)))

            $getMetric = {
                param($M, [string]$Key, [double]$Def = 0.0)
                if ($null -eq $M) { return $Def }
                $aliases = switch ($Key) {
                    "avgFps"   { @("avgFps", "avg_fps") }
                    "low1Fps"  { @("low1Fps", "low1_fps") }
                    "low01Fps" { @("low01Fps", "low01_fps") }
                    "p99Ms"    { @("p99Ms", "p99_ms") }
                    "frames"   { @("frames") }
                    default    { @($Key) }
                }
                foreach ($al in $aliases) {
                    if ($M.PSObject.Properties[$al] -and $null -ne $M.$al) {
                        return [double]$M.$al
                    }
                }
                return $Def
            }
            $avgA = & $getMetric $Metrics "avgFps"
            $p1A  = & $getMetric $Metrics "low1Fps"
            $p01A = & $getMetric $Metrics "low01Fps"
            $p99A = & $getMetric $Metrics "p99Ms"
            $frmA = [int](& $getMetric $Metrics "frames")

            $cards = @(
                @{ Tit = "AVG FPS";  Val = (Format-BenchShareNumber $avgA 1); Key = "avgFps";   HigherBetter = $true },
                @{ Tit = "1% LOW";   Val = (Format-BenchShareNumber $p1A 1);  Key = "low1Fps";  HigherBetter = $true },
                @{ Tit = "0.1% LOW"; Val = (Format-BenchShareNumber $p01A 1); Key = "low01Fps"; HigherBetter = $true },
                @{ Tit = "P99 MS";   Val = (Format-BenchShareNumber $p99A 2); Key = "p99Ms";    HigherBetter = $false }
            )
            $cx = 34
            $cw = 212
            $cy = 114
            $ch = 152
            foreach ($cd in $cards) {
                $g.FillRectangle($bCard, $cx, $cy, $cw, $ch)
                $g.DrawRectangle($pBorder, $cx, $cy, $cw, $ch)
                $g.FillRectangle($(if ($cd.Key -eq "avgFps") { $bGold } else { $bBerry }), $cx, $cy, $cw, 3)
                $g.DrawString($cd.Tit, $fSec, $bMuted, ($cx + 16), ($cy + 16))
                $g.DrawString($cd.Val, $fBigNum, $(if ($cd.Key -eq "avgFps") { $bGold } else { $bInk }), ($cx + 14), ($cy + 44))
                if ($hasAb) {
                    $va = & $getMetric $Metrics $cd.Key
                    $vb = & $getMetric $CompareMetrics $cd.Key
                    $delta = $vb - $va
                    $good = if ($cd.HigherBetter) { $delta -gt 0.05 } else { $delta -lt -0.05 }
                    $bad  = if ($cd.HigherBetter) { $delta -lt -0.05 } else { $delta -gt 0.05 }
                    $dBr = New-Object System.Drawing.SolidBrush($(if ($good) { $colOk } elseif ($bad) { $colBad } else { $colMuted }))
                    try {
                        $sign = if ($delta -gt 0) { "+" } else { "" }
                        $g.DrawString("$LabelB`: $(Format-BenchShareNumber $vb $(if ($cd.Key -eq 'p99Ms') { 2 } else { 1 })) ($sign$(Format-BenchShareNumber $delta $(if ($cd.Key -eq 'p99Ms') { 2 } else { 1 })))", $fSub, $dBr, ($cx + 16), ($cy + 106))
                    } finally {
                        $dBr.Dispose()
                    }
                } else {
                    $g.DrawString("Frames: $frmA", $fSub, $bMuted, ($cx + 16), ($cy + 106))
                }
                $cx += ($cw + 14)
            }

            # Detail panel
            $g.FillRectangle($bCard, 34, 290, 892, 168)
            $g.DrawRectangle($pBorder, 34, 290, 892, 168)
            $g.DrawString("SESSION DETAILS", $fSec, $bGold, 52, 306)
            $bTag = & $getPropStr $SysInfo @("buildTag", "build_tag") ""
            $lVer = & $getPropStr $SysInfo @("launcherVersion", "launcher_version") ""
            $det1 = "Build: $(if ($bTag) { $bTag } else { 'local' })   |   Launcher: v$lVer   |   Variant A: $LabelA ($frmA frames)"
            $det2 = if ($hasAb) { "Variant B: $LabelB ($([int](& $getMetric $CompareMetrics 'frames')) frames)" } else { "Tip: Privacy-scrubbed locally - zero usernames, paths, or save data included." }
            $noteClean = if ([string]::IsNullOrWhiteSpace($UserNote)) { "Whipped ButterCream & Berry Espresso Scorecard" } else { Get-BenchShareScrubbedText $UserNote.Trim() }
            if ($noteClean.Length -gt 120) { $noteClean = $noteClean.Substring(0, 117) + "..." }
            $g.DrawString($det1, $fSub, $bInk, 52, 336)
            $g.DrawString($det2, $fSub, $bMuted, 52, 366)
            $g.DrawString("Note: $noteClean", $fSub, $bMuted, (New-Object System.Drawing.RectangleF(52, 398, 856, 44)))

            # Footer
            $g.DrawLine($pGold, 34, 480, 926, 480)
            $stamp = (Get-Date).ToString("yyyy-MM-dd HH:mm")
            $g.DrawString("ButterCream Performance Project  |  Generated $stamp", $fSub, $bMuted, 34, 492)
            $sfCenter.Dispose()
        } finally {
            $pGold.Dispose(); $pBorder.Dispose()
            $bSurf.Dispose(); $bCard.Dispose(); $bOnGold.Dispose(); $bMuted.Dispose(); $bInk.Dispose(); $bBerry.Dispose(); $bGold.Dispose()
            $fPill.Dispose(); $fMedNum.Dispose(); $fBigNum.Dispose(); $fSec.Dispose(); $fSub.Dispose(); $fTitle.Dispose()
        }
        $bmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $g.Dispose()
        $bmp.Dispose()
    }
    return [PSCustomObject]@{ Ok = $true; Path = $OutPath; Width = $w; Height = $h }
}

function Read-BenchShareSummaryFile {
    param([Parameter(Mandatory = $true)][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [PSCustomObject]@{ Ok = $false; Path = $Path; Label = ""; SysInfo = $null; Metrics = $null; Error = "File not found." }
    }
    try {
        $ext = [System.IO.Path]::GetExtension($Path).ToLowerInvariant()
        $label = [System.IO.Path]::GetFileNameWithoutExtension($Path)
        $sysObj = $null
        $metObj = $null
        if ($ext -eq ".zip") {
            Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction Stop
            $za = [System.IO.Compression.ZipFile]::OpenRead($Path)
            try {
                $resEnt = $za.GetEntry("result.json")
                if (-not $resEnt) {
                    return [PSCustomObject]@{ Ok = $false; Path = $Path; Label = $label; SysInfo = $null; Metrics = $null; Error = "Zip bundle is missing result.json." }
                }
                $srR = New-Object System.IO.StreamReader($resEnt.Open(), [System.Text.Encoding]::UTF8)
                try { $resJson = $srR.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop } finally { $srR.Dispose() }
                $metObj = if ($resJson.PSObject.Properties['metrics'] -and $resJson.metrics) { $resJson.metrics } else { $resJson }
                $sysEnt = $za.GetEntry("system_info.json")
                if ($sysEnt) {
                    $srS = New-Object System.IO.StreamReader($sysEnt.Open(), [System.Text.Encoding]::UTF8)
                    try { $sysObj = $srS.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop } finally { $srS.Dispose() }
                }
            } finally {
                $za.Dispose()
            }
        } else {
            $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
            if ($raw.PSObject.Properties['metrics'] -and $raw.metrics) {
                $metObj = $raw.metrics
            } elseif ($raw.PSObject.Properties['avgFps'] -or $raw.PSObject.Properties['avg_fps']) {
                $metObj = $raw
            } else {
                return [PSCustomObject]@{ Ok = $false; Path = $Path; Label = $label; SysInfo = $null; Metrics = $null; Error = "JSON does not contain bench metrics (avgFps / avg_fps)." }
            }
            if ($raw.PSObject.Properties['system_info'] -and $raw.system_info) {
                $sysObj = $raw.system_info
            } elseif ($raw.PSObject.Properties['sysInfo'] -and $raw.sysInfo) {
                $sysObj = $raw.sysInfo
            } else {
                $sibSys = Join-Path (Split-Path -Parent $Path) "system_info.json"
                if (Test-Path -LiteralPath $sibSys -PathType Leaf) {
                    try { $sysObj = [System.IO.File]::ReadAllText($sibSys, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop } catch {}
                }
            }
            if ($raw.PSObject.Properties['label'] -and $raw.label) {
                $label = [string]$raw.label
            }
        }
        if ($null -eq $sysObj) {
            $sysObj = [PSCustomObject]@{ gpu = "GPU"; cpu = "CPU"; preset = "saved"; resolution = ""; buildTag = ""; launcherVersion = "" }
        }
        if ($label.Length -gt 24) { $label = $label.Substring(0, 24) }
        return [PSCustomObject]@{ Ok = $true; Path = $Path; Label = $label; SysInfo = $sysObj; Metrics = $metObj; Error = "" }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Path = $Path; Label = ""; SysInfo = $null; Metrics = $null; Error = $_.Exception.Message }
    }
}

function Invoke-BenchAbCompareCard {
    param(
        [Parameter(Mandatory = $true)][string]$PathA,
        [Parameter(Mandatory = $true)][string]$PathB,
        [Parameter(Mandatory = $true)][string]$OutPath,
        [string]$LabelA = "",
        [string]$LabelB = "",
        [string]$UserNote = ""
    )
    $a = Read-BenchShareSummaryFile -Path $PathA
    if (-not $a.Ok) {
        return [PSCustomObject]@{ Ok = $false; Path = ""; Width = 0; Height = 0; LabelA = ""; LabelB = ""; Error = "Run A invalid: $($a.Error)" }
    }
    $b = Read-BenchShareSummaryFile -Path $PathB
    if (-not $b.Ok) {
        return [PSCustomObject]@{ Ok = $false; Path = ""; Width = 0; Height = 0; LabelA = ""; LabelB = ""; Error = "Run B invalid: $($b.Error)" }
    }
    $effA = if (-not [string]::IsNullOrWhiteSpace($LabelA)) { $LabelA.Trim() } else { $a.Label }
    $effB = if (-not [string]::IsNullOrWhiteSpace($LabelB)) { $LabelB.Trim() } else { $b.Label }
    if ($effA.Length -gt 24) { $effA = $effA.Substring(0, 24) }
    if ($effB.Length -gt 24) { $effB = $effB.Substring(0, 24) }
    $getNum = {
        param($M, [string[]]$Keys)
        foreach ($k in $Keys) {
            if ($M -and $M.PSObject.Properties[$k] -and $null -ne $M.$k) { return [double]$M.$k }
        }
        return 0.0
    }
    $res = New-BenchShareCardPng -OutPath $OutPath -SysInfo $a.SysInfo -Metrics $a.Metrics -CompareSysInfo $b.SysInfo -CompareMetrics $b.Metrics -LabelA $effA -LabelB $effB -UserNote $UserNote
    return [PSCustomObject]@{
        Ok            = [bool]$res.Ok
        Path          = [string]$res.Path
        Width         = [int]$res.Width
        Height        = [int]$res.Height
        LabelA        = $effA
        LabelB        = $effB
        DeltaAvgFps   = [Math]::Round(((& $getNum $b.Metrics @("avgFps", "avg_fps")) - (& $getNum $a.Metrics @("avgFps", "avg_fps"))), 2)
        DeltaLow1Fps  = [Math]::Round(((& $getNum $b.Metrics @("low1Fps", "low1_fps")) - (& $getNum $a.Metrics @("low1Fps", "low1_fps"))), 2)
        DeltaLow01Fps = [Math]::Round(((& $getNum $b.Metrics @("low01Fps", "low01_fps")) - (& $getNum $a.Metrics @("low01Fps", "low01_fps"))), 2)
        DeltaP99Ms    = [Math]::Round(((& $getNum $b.Metrics @("p99Ms", "p99_ms")) - (& $getNum $a.Metrics @("p99Ms", "p99_ms"))), 2)
        Error         = ""
    }
}
