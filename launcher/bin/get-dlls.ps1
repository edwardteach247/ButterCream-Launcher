[CmdletBinding()]
param(
    [string[]]$Packs = @("auto"),
    [string]$CustomBuildDir = "",
    [switch]$Force,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression.FileSystem

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$d3d12Dir = Join-Path $binDir "D3D12"
$dlssDir = Join-Path $binDir "dlss"
$fsrDir = Join-Path $binDir "fsr"
$xessDir = Join-Path $binDir "xess"
$streamlineDir = Join-Path $binDir "streamline"
$dittosrDir = Join-Path $binDir "dittosr"
$mfgDir = Join-Path $binDir "mfg"
$partialDir = Join-Path $rootDir "cache\downloads"
New-Item -ItemType Directory -Path $d3d12Dir, $dlssDir, $fsrDir, $xessDir, $streamlineDir, $dittosrDir, $partialDir -Force | Out-Null

function Get-BcPortableTempRoot {
    if (-not [string]::IsNullOrWhiteSpace($rootDir) -and (Test-Path -LiteralPath $rootDir -PathType Container)) {
        try {
            $cand = Join-Path $rootDir "tmp"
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

# Prune stale interrupted download partials older than 3 days
try {
    $cutoff = (Get-Date).AddDays(-3)
    Get-ChildItem -LiteralPath $partialDir -Filter "partial-*.part" -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $cutoff } |
        Remove-Item -Force -ErrorAction SilentlyContinue
} catch {}

function Get-UrlKey([string]$Url) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Url)
        $hash = $sha.ComputeHash($bytes)
        return ([System.BitConverter]::ToString($hash).Replace("-", "").ToLowerInvariant().Substring(0, 16))
    } finally {
        $sha.Dispose()
    }
}

function Test-IsNvidiaGpu {
    $smi = Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue
    if (-not $smi) {
        $fb = Join-Path $env:SystemRoot "System32\nvidia-smi.exe"
        if (Test-Path -LiteralPath $fb -PathType Leaf) { $smi = $fb }
    }
    if ($smi) {
        try {
            $exe = if ($smi -is [string]) { $smi } else { $smi.Source }
            $raw = & $exe --query-gpu=name --format=csv,noheader 2>$null
            if ($LASTEXITCODE -eq 0 -and $raw) { return $true }
        } catch {}
    }
    try {
        $regPath = "HKLM:\SYSTEM\ControlSet001\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*"
        $hit = Get-ItemProperty -Path $regPath -ErrorAction SilentlyContinue | Where-Object { $_.DriverDesc -match 'NVIDIA' } | Select-Object -First 1
        if ($hit) { return $true }
    } catch {}
    return $false
}

function Test-FileMagic([string]$Path, [string]$ExpectedTwoChars) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $len = (Get-Item -LiteralPath $Path).Length
    if ($len -lt 1024) { return $false }
    $fs = [System.IO.File]::OpenRead($Path)
    try {
        $b0 = $fs.ReadByte()
        $b1 = $fs.ReadByte()
        $got = [char]$b0 + [char]$b1
        return ($got -eq $ExpectedTwoChars)
    } finally {
        $fs.Dispose()
    }
}

function Test-AuthenticodeSigned([string]$Path, [string]$PublisherPattern) {
    if (-not (Test-FileMagic $Path "MZ")) { return $false }
    try {
        $sig = Get-AuthenticodeSignature -LiteralPath $Path
        if ($null -eq $sig -or $sig.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
            return $false
        }
        if ($null -eq $sig.SignerCertificate) { return $false }
        return ($sig.SignerCertificate.Subject -match $PublisherPattern)
    } catch {
        return $false
    }
}

function Assert-AuthenticodeSigned([string]$Path, [string]$PublisherPattern, [string]$Label) {
    if (-not (Test-FileMagic $Path "MZ")) {
        throw "$Label failed PE header (MZ) verification."
    }
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($null -eq $sig -or $sig.Status -ne [System.Management.Automation.SignatureStatus]::Valid) {
        $st = if ($sig) { $sig.Status.ToString() } else { "Unknown" }
        throw "$Label failed Authenticode signature verification (status: $st)."
    }
    $subj = if ($sig.SignerCertificate) { [string]$sig.SignerCertificate.Subject } else { "" }
    if ($subj -notmatch $PublisherPattern) {
        throw "$Label signer '$subj' does not match expected publisher '$PublisherPattern'."
    }
    Write-Host ("     [OK] Authenticode verified: {0}" -f $Label) -ForegroundColor DarkGreen
}

function Write-DlssNrStatusHint([string]$TargetDlssDir) {
    $nrPath = Join-Path $TargetDlssDir "nvngx_dlssnr.dll"
    if (Test-Path -LiteralPath $nrPath -PathType Leaf) {
        if (Test-AuthenticodeSigned $nrPath 'O=NVIDIA Corporation') {
            Write-Host "  [INFO] Optional DLSS 5 NR (RTX 50): signed nvngx_dlssnr.dll detected in bin\dlss\." -ForegroundColor DarkGreen
        } else {
            Write-Host "  [WARN] Optional DLSS 5 NR (RTX 50): bin\dlss\nvngx_dlssnr.dll failed NVIDIA signature check - replace via Launcher's 'DLSS 5 DLL...' setup modal." -ForegroundColor Yellow
        }
    } else {
        Write-Host "  [INFO] Optional DLSS 5 NR (RTX 50): nvngx_dlssnr.dll is not hosted on NVIDIA/DLSS GitHub. Use the Launcher's 'DLSS 5 DLL...' setup modal to scan installed games or import a signed copy." -ForegroundColor DarkGray
    }
}

function Get-AgilitySdkMinor([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $vi = (Get-Item -LiteralPath $Path).VersionInfo
        if ($vi.FileMajorPart -eq 1 -and $vi.FileMinorPart -ge 600) {
            return [int]$vi.FileMinorPart
        }
    } catch {}
    return $null
}

function Move-AsideStaleAgility([string]$Dir, [string]$Tag) {
    foreach ($name in @("D3D12Core.dll", "d3d12SDKLayers.dll")) {
        $p = Join-Path $Dir $name
        if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
        $dst = Join-Path $Dir ("{0}.{1}.old" -f $name, $Tag)
        if (Test-Path -LiteralPath $dst) {
            $dst = Join-Path $Dir ("{0}.{1}.{2}.old" -f $name, $Tag, $PID)
        }
        try {
            Move-Item -LiteralPath $p -Destination $dst -Force
            Write-Host ("     Moved aside stale {0} -> {1}" -f $name, (Split-Path -Leaf $dst)) -ForegroundColor Yellow
        } catch {
            Write-Host ("     [WARN] Could not move aside {0}: {1}" -f $name, $_.Exception.Message) -ForegroundColor Yellow
        }
    }
}

function Sync-AgilitySdkToCustomDir {
    param(
        [Parameter(Mandatory = $true)][string]$SourceD3dDir,
        [Parameter(Mandatory = $true)][string]$TargetRootDir,
        [switch]$SkipSignatureCheck
    )
    $cleanTarget = if ([string]::IsNullOrWhiteSpace($TargetRootDir)) { "" } else { $TargetRootDir.Trim().Trim('"').TrimEnd('\', '/') }
    if (-not $cleanTarget -or -not [System.IO.Path]::IsPathRooted($cleanTarget) -or -not (Test-Path -LiteralPath $cleanTarget -PathType Container)) {
        return [PSCustomObject]@{ Synced = $false; Skipped = $true; Reason = "target_invalid" }
    }
    $srcCore = Join-Path $SourceD3dDir "D3D12Core.dll"
    if (-not (Test-Path -LiteralPath $srcCore -PathType Leaf)) {
        return [PSCustomObject]@{ Synced = $false; Skipped = $true; Reason = "source_missing" }
    }
    $srcFull = [System.IO.Path]::GetFullPath($SourceD3dDir).TrimEnd('\', '/')
    $dstD3dDir = Join-Path $cleanTarget "D3D12"
    $dstFull = [System.IO.Path]::GetFullPath($dstD3dDir).TrimEnd('\', '/')
    if ($srcFull -ieq $dstFull) {
        return [PSCustomObject]@{ Synced = $false; Skipped = $true; Reason = "same_dir" }
    }
    $srcMinor = Get-AgilitySdkMinor $srcCore
    $dstCore = Join-Path $dstD3dDir "D3D12Core.dll"
    $dstMinor = Get-AgilitySdkMinor $dstCore
    if ($null -ne $dstMinor -and $null -ne $srcMinor -and $dstMinor -ge $srcMinor) {
        return [PSCustomObject]@{ Synced = $false; Skipped = $true; Reason = "up_to_date"; Minor = $dstMinor }
    }
    # Never overwrite DLLs while a process is actively executing from TargetRootDir.
    $tgtPrefix = [System.IO.Path]::GetFullPath($cleanTarget).TrimEnd('\', '/').ToLowerInvariant() + '\'
    $lockedPids = @()
    try {
        $lockedPids = @(Get-CimInstance Win32_Process -Filter "Name='larp.exe' OR Name='ButterCream.exe' OR Name='ButterCreme.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.ExecutablePath -and ([string]$_.ExecutablePath).ToLowerInvariant().StartsWith($tgtPrefix) } |
            ForEach-Object { [int]$_.ProcessId })
    } catch {}
    if ($lockedPids.Count -gt 0) {
        Write-Host ("  [WARN] Custom build folder is in use (PID=$($lockedPids -join ',')); close the game and re-run Download DLLs to sync Agility SDK 1.$srcMinor into $dstD3dDir.") -ForegroundColor Yellow
        return [PSCustomObject]@{ Synced = $false; Skipped = $true; Reason = "in_use"; Pids = $lockedPids }
    }
    if (-not (Test-Path -LiteralPath $dstD3dDir -PathType Container)) {
        New-Item -ItemType Directory -Path $dstD3dDir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $dstCore -PathType Leaf) {
        $oldTag = if ($null -ne $dstMinor) { "1.$dstMinor" } else { "stale" }
        Move-AsideStaleAgility -Dir $dstD3dDir -Tag $oldTag
    }
    foreach ($fn in @("D3D12Core.dll", "d3d12SDKLayers.dll", "microsoft-d3d12-license.txt")) {
        $sp = Join-Path $SourceD3dDir $fn
        if (Test-Path -LiteralPath $sp -PathType Leaf) {
            Copy-Item -LiteralPath $sp -Destination (Join-Path $dstD3dDir $fn) -Force -ErrorAction Stop
        }
    }
    $afterMinor = Get-AgilitySdkMinor $dstCore
    if ($null -eq $afterMinor -or ($null -ne $srcMinor -and $afterMinor -lt $srcMinor)) {
        throw "Custom folder D3D12Core.dll sync failed (expected >= 1.$srcMinor, got 1.$afterMinor)."
    }
    if (-not $SkipSignatureCheck -and -not (Test-AuthenticodeSigned $dstCore 'O=Microsoft Corporation')) {
        throw "Custom folder D3D12Core.dll failed Microsoft Authenticode check after sync."
    }
    Write-Host ("  [OK] Synced D3D12 Agility SDK 1.$afterMinor -> $dstD3dDir") -ForegroundColor Green
    return [PSCustomObject]@{ Synced = $true; Skipped = $false; Reason = "synced"; Minor = $afterMinor }
}

function Resolve-HttpsRedirectResponse([string]$Url, [int64]$RangeOffset) {
    $currentUri = New-Object System.Uri($Url)
    for ($hop = 0; $hop -lt 6; $hop++) {
        if ($currentUri.Scheme -ne "https") {
            throw "Refusing non-HTTPS download URL: $($currentUri.AbsoluteUri)"
        }
        $req = [System.Net.HttpWebRequest]::Create($currentUri)
        $req.Method = "GET"
        $req.UserAgent = if ($userAgent) { $userAgent } else { "ButterCream-Launcher/2.6" }
        $req.AllowAutoRedirect = $false
        $req.Timeout = 30000
        $req.ReadWriteTimeout = 60000
        if ($RangeOffset -gt 0) {
            $req.AddRange([int64]$RangeOffset)
        }
        $resp = $null
        try {
            $resp = $req.GetResponse()
        } catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                $resp = $_.Exception.Response
            } else {
                throw
            }
        }
        $code = [int]$resp.StatusCode
        if ($code -in @(301, 302, 303, 307, 308)) {
            $loc = $resp.Headers["Location"]
            $resp.Close()
            if ([string]::IsNullOrWhiteSpace($loc)) {
                throw "HTTP $code redirect missing Location header from $($currentUri.AbsoluteUri)"
            }
            $currentUri = New-Object System.Uri($currentUri, $loc)
            continue
        }
        return $resp
    }
    throw "Too many HTTPS redirects (>6) for $Url"
}

function Invoke-StreamDownload(
    [string]$Url,
    [string]$DestPath,
    [string]$Label,
    [string]$ExpectedMagic = "",
    [string]$PublisherPattern = "",
    [string]$ExpectedSha256 = ""
) {
    $partPath = Join-Path $partialDir ("partial-" + (Get-UrlKey $Url) + ".part")

    Write-Host ("  -> Downloading {0}" -f $Label) -ForegroundColor Cyan
    Write-Host ("     Source: {0}" -f $Url) -ForegroundColor DarkGray

    $cleanRetried = $false
    while ($true) {
        $startedWithPartial = (Test-Path -LiteralPath $partPath -PathType Leaf) -and ((Get-Item -LiteralPath $partPath).Length -gt 0)
        $zeroProgressFailures = 0
        $maxFailures = 12

        while ($true) {
            [int64]$offset = 0
            if (Test-Path -LiteralPath $partPath -PathType Leaf) {
                $offset = (Get-Item -LiteralPath $partPath).Length
            }

            $resp = $null
            $inStream = $null
            $outStream = $null
            [int64]$sessionBytes = 0
            try {
                $resp = Resolve-HttpsRedirectResponse -Url $Url -RangeOffset $offset
                $code = [int]$resp.StatusCode

                if ($code -eq 416) {
                    $resp.Close()
                    $resp = $null
                    if (Test-Path -LiteralPath $partPath) { Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue }
                    $startedWithPartial = $false
                    continue
                }

                if ($code -ne 200 -and $code -ne 206) {
                    throw "HTTP error $code downloading $Url"
                }

                $appendMode = $false
                [int64]$totalBytes = -1
                if ($offset -gt 0 -and $code -eq 206) {
                    $cr = [string]$resp.Headers["Content-Range"]
                    if ($cr -match ("^bytes\s+" + $offset + "-(\d+)/(\d+|\*)")) {
                        $appendMode = $true
                        if ($Matches[2] -ne "*") { $totalBytes = [int64]$Matches[2] }
                        Write-Host ("     Resuming from {0:N2} MB..." -f ($offset / 1MB)) -ForegroundColor Yellow
                    }
                }
                if (-not $appendMode) {
                    $offset = 0
                    if ($resp.ContentLength -gt 0) { $totalBytes = [int64]$resp.ContentLength }
                }

                $inStream = $resp.GetResponseStream()
                $fileMode = if ($appendMode) { [System.IO.FileMode]::Append } else { [System.IO.FileMode]::Create }
                $outStream = New-Object System.IO.FileStream($partPath, $fileMode, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)

                $buf = New-Object byte[] 131072
                [int64]$received = $offset
                $lastReport = [Environment]::TickCount

                while ($true) {
                    $n = $inStream.Read($buf, 0, $buf.Length)
                    if ($n -le 0) { break }
                    $outStream.Write($buf, 0, $n)
                    $received += $n
                    $sessionBytes += $n

                    $now = [Environment]::TickCount
                    if (($now - $lastReport) -ge 400) {
                        $lastReport = $now
                        $recMb = [math]::Round($received / 1MB, 1)
                        if ($totalBytes -gt 0) {
                            $totMb = [math]::Round($totalBytes / 1MB, 1)
                            $pct = [math]::Min(100, [math]::Floor(($received * 100.0) / $totalBytes))
                            Write-Host ("`r     Progress: {0,5:N1} / {1:N1} MB ({2,3}%)" -f $recMb, $totMb, $pct) -NoNewline -ForegroundColor Gray
                        } else {
                            Write-Host ("`r     Progress: {0,5:N1} MB..." -f $recMb) -NoNewline -ForegroundColor Gray
                        }
                    }
                }
                $outStream.Flush()
                $outStream.Dispose()
                $outStream = $null

                if ($totalBytes -gt 0 -and $received -lt $totalBytes) {
                    throw "Truncated response ($received of $totalBytes bytes)."
                }

                $finalMb = [math]::Round($received / 1MB, 2)
                Write-Host ("`r     Downloaded: {0:N2} MB (100%)          " -f $finalMb) -ForegroundColor Green
                break
            } catch {
                if ($outStream) { $outStream.Dispose(); $outStream = $null }
                if ($inStream) { $inStream.Dispose(); $inStream = $null }
                if ($resp) { $resp.Close(); $resp = $null }

                if ($sessionBytes -gt 0) {
                    $zeroProgressFailures = 0
                } else {
                    $zeroProgressFailures++
                }
                if ($zeroProgressFailures -ge $maxFailures) {
                    throw "Download failed after $maxFailures consecutive zero-progress errors ($Url): $($_.Exception.Message)"
                }
                $delayMs = [Math]::Min(5000, 1000 * [Math]::Max(1, $zeroProgressFailures))
                Write-Host ("`r     Interrupted ($($_.Exception.Message)); retrying in $([math]::Round($delayMs / 1000.0, 1))s..." ) -ForegroundColor Yellow
                Start-Sleep -Milliseconds $delayMs
            } finally {
                if ($outStream) { $outStream.Dispose() }
                if ($inStream) { $inStream.Dispose() }
                if ($resp) { $resp.Close() }
            }
        }

        # Verify magic / SHA-256 / Authenticode on the .part BEFORE atomic move
        if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
            $actual = (Get-FileHash -LiteralPath $partPath -Algorithm SHA256).Hash.ToLowerInvariant()
            $want = $ExpectedSha256.Trim().ToLowerInvariant()
            if ($actual -ne $want) {
                Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                if ($startedWithPartial -and -not $cleanRetried) {
                    $cleanRetried = $true
                    Write-Host "     SHA-256 mismatch on resumed partial; retrying clean download from 0..." -ForegroundColor Yellow
                    continue
                }
                throw "SHA-256 mismatch for $Label! Expected $want, got $actual."
            }
            Write-Host ("     [OK] SHA-256 verified: {0}..." -f $actual.Substring(0, 16)) -ForegroundColor DarkGreen
        }

        if ($ExpectedMagic -and -not (Test-FileMagic $partPath $ExpectedMagic)) {
            Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
            if ($startedWithPartial -and -not $cleanRetried) {
                $cleanRetried = $true
                Write-Host "     Header check failed on resumed partial; retrying clean download from 0..." -ForegroundColor Yellow
                continue
            }
            throw "Downloaded file failed integrity header check (expected '$ExpectedMagic') from $Url"
        }

        if (-not [string]::IsNullOrWhiteSpace($PublisherPattern)) {
            try {
                Assert-AuthenticodeSigned -Path $partPath -PublisherPattern $PublisherPattern -Label $Label
            } catch {
                Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                throw
            }
        }

        $destParent = Split-Path -Parent $DestPath
        if ($destParent -and -not (Test-Path -LiteralPath $destParent -PathType Container)) {
            New-Item -ItemType Directory -Path $destParent -Force | Out-Null
        }
        if (Test-Path -LiteralPath $DestPath) { Remove-Item -LiteralPath $DestPath -Force }
        Move-Item -LiteralPath $partPath -Destination $DestPath -Force
        return
    }
}

function Extract-ZipEntries([string]$ZipPath, [hashtable]$FileMap, [string]$DllPublisherPattern = "") {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            $norm = $entry.FullName.Replace('\', '/').TrimStart('/')
            foreach ($suffix in $FileMap.Keys) {
                $clean = $suffix.Replace('\', '/').TrimStart('/')
                if ($norm.Equals($clean, [System.StringComparison]::OrdinalIgnoreCase) -or
                    $norm.EndsWith("/" + $clean, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $dst = $FileMap[$suffix]
                    $parent = Split-Path -Parent $dst
                    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                        New-Item -ItemType Directory -Path $parent -Force | Out-Null
                    }
                    $tmpDst = $dst + ".extract"
                    if (Test-Path -LiteralPath $tmpDst) { Remove-Item -LiteralPath $tmpDst -Force -ErrorAction SilentlyContinue }
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $tmpDst, $true)
                    try {
                        if (-not [string]::IsNullOrWhiteSpace($DllPublisherPattern) -and $dst.EndsWith(".dll", [System.StringComparison]::OrdinalIgnoreCase)) {
                            Assert-AuthenticodeSigned -Path $tmpDst -PublisherPattern $DllPublisherPattern -Label (Split-Path -Leaf $dst)
                        }
                        if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Force }
                        Move-Item -LiteralPath $tmpDst -Destination $dst -Force
                    } catch {
                        if (Test-Path -LiteralPath $tmpDst) { Remove-Item -LiteralPath $tmpDst -Force -ErrorAction SilentlyContinue }
                        throw
                    }
                    $szMb = [math]::Round((Get-Item -LiteralPath $dst).Length / 1MB, 2)
                    Write-Host ("     Extracted -> {0} ({1:N2} MB)" -f $dst, $szMb) -ForegroundColor Green
                }
            }
        }
    } finally {
        $zip.Dispose()
    }
}

function Get-LatestGitHubReleaseAsset([string]$Repo, [string]$AssetRegex, [string]$FallbackUrl) {
    try {
        $ua = @{ "User-Agent" = "ButterCream-Launcher/2.6" }
        $rel = Invoke-RestMethod -Uri ("https://api.github.com/repos/" + $Repo + "/releases/latest") -Headers $ua -TimeoutSec 10
        $asset = $rel.assets | Where-Object { $_.name -match $AssetRegex } | Select-Object -First 1
        if ($asset -and $asset.browser_download_url) {
            return [string]$asset.browser_download_url
        }
    } catch {
        # Fallback cleanly if GitHub API is rate-limited
    }
    return $FallbackUrl
}

# Expand comma-separated or shortcut pack arguments
$requested = New-Object System.Collections.Generic.List[string]
foreach ($p in $Packs) {
    foreach ($tok in ($p -split ',')) {
        $t = $tok.Trim().ToLowerInvariant()
        if ($t) { $requested.Add($t) }
    }
}

$supportedPacks = @("d3d12", "dxc", "dlss", "skodar", "fsr", "xess", "dittosr", "sdl3", "mfg")
$resolved = New-Object System.Collections.Generic.List[string]
if ($requested.Contains("all")) {
    foreach ($x in @("d3d12", "dxc", "dlss", "skodar", "fsr", "xess")) { $resolved.Add($x) }
} elseif ($requested.Contains("auto") -or $requested.Count -eq 0) {
    $resolved.Add("d3d12")
    $resolved.Add("dxc")
    if (Test-IsNvidiaGpu) {
        $resolved.Add("dlss")
    } else {
        $resolved.Add("fsr")
    }
} else {
    foreach ($x in $requested) {
        $norm = if ($x -eq "dlssg") { "skodar" } else { $x }
        if ($norm -in $supportedPacks -and -not $resolved.Contains($norm)) {
            $resolved.Add($norm)
        }
    }
}

try { $Host.UI.RawUI.WindowTitle = "ButterCream - Official Runtime DLL Downloader" } catch {}

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "  ButterCream - Official Public Runtime DLL Downloader" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host ("  Target bin\ : " + $binDir)
Write-Host ("  Packs       : " + ($resolved -join ", "))
Write-Host ""

$tempDir = Join-Path (Get-BcPortableTempRoot) ("bc-dlls-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

$errors = New-Object System.Collections.Generic.List[string]
try {
    foreach ($pack in $resolved) {
        switch ($pack) {
            "d3d12" {
                $coreOut = Join-Path $d3d12Dir "D3D12Core.dll"
                $minor = Get-AgilitySdkMinor $coreOut
                if (-not $Force -and $null -ne $minor -and $minor -ge 621 -and (Test-AuthenticodeSigned $coreOut 'O=Microsoft Corporation')) {
                    Write-Host ("[SKIP] D3D12 Agility SDK 1.{0} already present & Microsoft-signed." -f $minor) -ForegroundColor DarkGray
                    if (-not [string]::IsNullOrWhiteSpace($CustomBuildDir)) {
                        try {
                            [void](Sync-AgilitySdkToCustomDir -SourceD3dDir $d3d12Dir -TargetRootDir $CustomBuildDir)
                        } catch {
                            $errors.Add("Custom folder D3D12 sync: $($_.Exception.Message)")
                            Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                        }
                    }
                    continue
                }
                if (Test-Path -LiteralPath $coreOut -PathType Leaf) {
                    $staleTag = if ($null -ne $minor) { "1.$minor" } else { "stale" }
                    Write-Host ("  [!] Existing D3D12Core.dll ({0}) is below 1.621 or unsigned; moving aside..." -f $staleTag) -ForegroundColor Yellow
                    Move-AsideStaleAgility -Dir $d3d12Dir -Tag $staleTag
                }
                Write-Host "[1] Microsoft D3D12 Agility SDK 1.621.0 (Official NuGet.org)" -ForegroundColor Yellow
                try {
                    $nupkg = Join-Path $tempDir "microsoft.direct3d.d3d12.1.621.0.nupkg"
                    Invoke-StreamDownload `
                        -Url "https://api.nuget.org/v3-flatcontainer/microsoft.direct3d.d3d12/1.621.0/microsoft.direct3d.d3d12.1.621.0.nupkg" `
                        -DestPath $nupkg `
                        -Label "Microsoft.Direct3D.D3D12 1.621.0 (.nupkg)" `
                        -ExpectedMagic "PK"
                    Extract-ZipEntries -ZipPath $nupkg -DllPublisherPattern 'O=Microsoft Corporation' -FileMap @{
                        "build/native/bin/x64/D3D12Core.dll"      = (Join-Path $d3d12Dir "D3D12Core.dll")
                        "build/native/bin/x64/d3d12SDKLayers.dll" = (Join-Path $d3d12Dir "d3d12SDKLayers.dll")
                        "LICENSE.txt"                             = (Join-Path $d3d12Dir "microsoft-d3d12-license.txt")
                    }
                    $newMinor = Get-AgilitySdkMinor $coreOut
                    if ($null -eq $newMinor -or $newMinor -lt 621 -or -not (Test-AuthenticodeSigned $coreOut 'O=Microsoft Corporation')) {
                        throw "D3D12Core.dll was not extracted cleanly (expected >= 1.621 & Microsoft-signed)."
                    }
                    if (-not [string]::IsNullOrWhiteSpace($CustomBuildDir)) {
                        [void](Sync-AgilitySdkToCustomDir -SourceD3dDir $d3d12Dir -TargetRootDir $CustomBuildDir)
                    }
                } catch {
                    $errors.Add("D3D12 Agility SDK: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "dxc" {
                $dxcOut = Join-Path $binDir "dxcompiler.dll"
                if (-not $Force -and (Test-AuthenticodeSigned $dxcOut 'O=Microsoft Corporation')) {
                    Write-Host "[SKIP] DXC Shader Optimizer (dxcompiler.dll) already present & Microsoft-signed." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[2] Microsoft DirectX Shader Compiler (Official GitHub Releases)" -ForegroundColor Yellow
                try {
                    $dxcUrl = Get-LatestGitHubReleaseAsset -Repo "microsoft/DirectXShaderCompiler" -AssetRegex '^dxc_.*\.zip$' -FallbackUrl "https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.10.2611/dxc_2026_11_26.zip"
                    $dxcZip = Join-Path $tempDir "dxc.zip"
                    Invoke-StreamDownload `
                        -Url $dxcUrl `
                        -DestPath $dxcZip `
                        -Label "DirectXShaderCompiler (x64 dxcompiler.dll + dxil.dll)" `
                        -ExpectedMagic "PK"
                    Extract-ZipEntries -ZipPath $dxcZip -DllPublisherPattern 'O=Microsoft Corporation' -FileMap @{
                        "bin/x64/dxcompiler.dll" = (Join-Path $binDir "dxcompiler.dll")
                        "bin/x64/dxil.dll"       = (Join-Path $binDir "dxil.dll")
                    }
                    if (-not (Test-AuthenticodeSigned $dxcOut 'O=Microsoft Corporation')) {
                        throw "dxcompiler.dll was not extracted cleanly."
                    }
                } catch {
                    $errors.Add("DXC Optimizer: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "dlss" {
                $dlssOut = Join-Path $dlssDir "nvngx_dlss.dll"
                $dlssgOut = Join-Path $dlssDir "nvngx_dlssg.dll"
                $dlssdOut = Join-Path $dlssDir "nvngx_dlssd.dll"
                if (-not $Force -and (Test-AuthenticodeSigned $dlssOut 'O=NVIDIA Corporation') -and (Test-AuthenticodeSigned $dlssgOut 'O=NVIDIA Corporation') -and (Test-AuthenticodeSigned $dlssdOut 'O=NVIDIA Corporation')) {
                    Write-Host "[SKIP] NVIDIA DLSS SR, Frame Gen & Ray Reconstruction already present & NVIDIA-signed." -ForegroundColor DarkGray
                    Write-DlssNrStatusHint -TargetDlssDir $dlssDir
                    continue
                }
                Write-Host "[3] NVIDIA DLSS Super Resolution, Frame Generation & Ray Reconstruction (Official NVIDIA/DLSS GitHub)" -ForegroundColor Yellow
                try {
                    if ($Force -or -not (Test-AuthenticodeSigned $dlssOut 'O=NVIDIA Corporation')) {
                        Invoke-StreamDownload `
                            -Url "https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/nvngx_dlss.dll" `
                            -DestPath $dlssOut `
                            -Label "nvngx_dlss.dll (DLSS Super Resolution)" `
                            -ExpectedMagic "MZ" `
                            -PublisherPattern 'O=NVIDIA Corporation'
                    }
                    if ($Force -or -not (Test-AuthenticodeSigned $dlssgOut 'O=NVIDIA Corporation')) {
                        Invoke-StreamDownload `
                            -Url "https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/nvngx_dlssg.dll" `
                            -DestPath $dlssgOut `
                            -Label "nvngx_dlssg.dll (DLSS Frame Generation)" `
                            -ExpectedMagic "MZ" `
                            -PublisherPattern 'O=NVIDIA Corporation'
                    }
                    if ($Force -or -not (Test-AuthenticodeSigned $dlssdOut 'O=NVIDIA Corporation')) {
                        Invoke-StreamDownload `
                            -Url "https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/nvngx_dlssd.dll" `
                            -DestPath $dlssdOut `
                            -Label "nvngx_dlssd.dll (DLSS Ray Reconstruction)" `
                            -ExpectedMagic "MZ" `
                            -PublisherPattern 'O=NVIDIA Corporation'
                    }
                } catch {
                    $errors.Add("NVIDIA DLSS: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-DlssNrStatusHint -TargetDlssDir $dlssDir
                Write-Host ""
            }

            "fsr" {
                $fsrLoader = Join-Path $fsrDir "amd_fidelityfx_loader_dx12.dll"
                $fsrUp = Join-Path $fsrDir "amd_fidelityfx_upscaler_dx12.dll"
                $fsrFg = Join-Path $fsrDir "amd_fidelityfx_framegeneration_dx12.dll"
                $fsrDenoiser = Join-Path $fsrDir "amd_fidelityfx_denoiser_dx12.dll"
                if (-not $Force -and (Test-AuthenticodeSigned $fsrLoader 'O=Advanced Micro Devices') -and (Test-AuthenticodeSigned $fsrUp 'O=Advanced Micro Devices') -and (Test-AuthenticodeSigned $fsrFg 'O=Advanced Micro Devices') -and (Test-AuthenticodeSigned $fsrDenoiser 'O=Advanced Micro Devices')) {
                    Write-Host "[SKIP] AMD FidelityFX FSR 3.1/4, Frame Gen & Ray Regeneration already present & AMD-signed." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[4] AMD FidelityFX SDK Signed DX12 DLLs (FSR + FG + Ray Regeneration Denoiser)" -ForegroundColor Yellow
                try {
                    $base = "https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/raw/main/Kits/FidelityFX/signedbin/"
                    foreach ($item in @(
                        @{ Name = "amd_fidelityfx_loader_dx12.dll"; Path = $fsrLoader },
                        @{ Name = "amd_fidelityfx_upscaler_dx12.dll"; Path = $fsrUp },
                        @{ Name = "amd_fidelityfx_framegeneration_dx12.dll"; Path = $fsrFg },
                        @{ Name = "amd_fidelityfx_denoiser_dx12.dll"; Path = $fsrDenoiser }
                    )) {
                        if ($Force -or -not (Test-AuthenticodeSigned $item.Path 'O=Advanced Micro Devices')) {
                            Invoke-StreamDownload `
                                -Url ($base + $item.Name) `
                                -DestPath $item.Path `
                                -Label $item.Name `
                                -ExpectedMagic "MZ" `
                                -PublisherPattern 'O=Advanced Micro Devices'
                        }
                    }
                } catch {
                    $errors.Add("AMD FidelityFX FSR: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "skodar" {
                $slFiles = @("sl.interposer.dll", "sl.common.dll", "sl.dlss_g.dll", "sl.reflex.dll", "sl.pcl.dll")
                $allSlSigned = $true
                foreach ($f in $slFiles) {
                    if (-not (Test-AuthenticodeSigned (Join-Path $streamlineDir $f) 'O=NVIDIA Corporation')) {
                        $allSlSigned = $false; break
                    }
                }
                $dlssgOut = Join-Path $dlssDir "nvngx_dlssg.dll"
                if (-not $Force -and $allSlSigned -and (Test-AuthenticodeSigned $dlssgOut 'O=NVIDIA Corporation')) {
                    Write-Host "[SKIP] NVIDIA Streamline SDK (Skodar FG) + nvngx_dlssg.dll already present & NVIDIA-signed." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[OPT] NVIDIA Streamline Frame Gen (Skodar) - GPU Lock: NVIDIA RTX GPU only" -ForegroundColor Yellow
                try {
                    $slUrl = Get-LatestGitHubReleaseAsset -Repo "NVIDIA-RTX/Streamline" -AssetRegex '^streamline-sdk-v[0-9.]+\.zip$' -FallbackUrl "https://github.com/NVIDIA-RTX/Streamline/releases/download/v2.14.16/streamline-sdk-v2.14.16.zip"
                    $slZip = Join-Path $tempDir "streamline-sdk.zip"
                    Invoke-StreamDownload `
                        -Url $slUrl `
                        -DestPath $slZip `
                        -Label "NVIDIA Streamline SDK (bin/x64)" `
                        -ExpectedMagic "PK"
                    $slMap = @{}
                    foreach ($f in $slFiles) {
                        $slMap["bin/x64/" + $f] = (Join-Path $streamlineDir $f)
                    }
                    Extract-ZipEntries -ZipPath $slZip -DllPublisherPattern 'O=NVIDIA Corporation' -FileMap $slMap
                    if ($Force -or -not (Test-AuthenticodeSigned $dlssgOut 'O=NVIDIA Corporation')) {
                        Invoke-StreamDownload `
                            -Url "https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/nvngx_dlssg.dll" `
                            -DestPath $dlssgOut `
                            -Label "nvngx_dlssg.dll (DLSS Frame Generation)" `
                            -ExpectedMagic "MZ" `
                            -PublisherPattern 'O=NVIDIA Corporation'
                    }
                } catch {
                    $errors.Add("NVIDIA Streamline (Skodar): $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "xess" {
                $xessOut = Join-Path $xessDir "libxess.dll"
                $xefgOut = Join-Path $xessDir "libxess_fg.dll"
                $xellOut = Join-Path $xessDir "libxell.dll"
                if (-not $Force -and (Test-AuthenticodeSigned $xessOut 'O=Intel Corporation') -and (Test-AuthenticodeSigned $xefgOut 'O=Intel Corporation') -and (Test-AuthenticodeSigned $xellOut 'O=Intel Corporation')) {
                    Write-Host "[SKIP] Intel XeSS Upscaler, Frame Gen & XeLL already present & Intel-signed." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[OPT] Intel XeSS SDK (Upscaler + Frame Gen + XeLL) - Any DX12 GPU (XMX on Intel Arc)" -ForegroundColor Yellow
                try {
                    $xessUrl = Get-LatestGitHubReleaseAsset -Repo "intel/xess" -AssetRegex '^XeSS_SDK_.*\.zip$' -FallbackUrl "https://github.com/intel/xess/releases/download/v3.0.2/XeSS_SDK_3.0.2.zip"
                    $xessZip = Join-Path $tempDir "xess-sdk.zip"
                    Invoke-StreamDownload `
                        -Url $xessUrl `
                        -DestPath $xessZip `
                        -Label "Intel XeSS SDK (libxess + libxess_fg + libxell)" `
                        -ExpectedMagic "PK"
                    Extract-ZipEntries -ZipPath $xessZip -DllPublisherPattern 'O=Intel Corporation' -FileMap @{
                        "bin/libxess.dll"    = $xessOut
                        "bin/libxess_fg.dll" = $xefgOut
                        "bin/libxell.dll"    = $xellOut
                    }
                    if (-not (Test-AuthenticodeSigned $xessOut 'O=Intel Corporation')) {
                        throw "libxess.dll was not extracted cleanly."
                    }
                } catch {
                    $errors.Add("Intel XeSS: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "dittosr" {
                $dittoDll = Join-Path $dittosrDir "amd_fidelityfx_dx12.dll"
                $dittoIni = Join-Path $dittosrDir "dittosr.ini"
                if (-not $Force -and (Test-FileMagic $dittoDll "MZ") -and (Test-Path -LiteralPath $dittoIni -PathType Leaf)) {
                    Write-Host "[SKIP] DittoSR (amd_fidelityfx_dx12.dll + dittosr.ini) already present." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[OPT] DittoSR Upscaler & Frame Gen (3rd-party Vancete/DittoSR) - Any DX12 GPU" -ForegroundColor Yellow
                try {
                    $dittoUrl = Get-LatestGitHubReleaseAsset -Repo "Vancete/DittoSR" -AssetRegex '^DittoSR.*\.zip$' -FallbackUrl "https://github.com/Vancete/DittoSR/releases/download/v0.7.1/DittoSR.zip"
                    $dittoZip = Join-Path $tempDir "dittosr.zip"
                    Invoke-StreamDownload `
                        -Url $dittoUrl `
                        -DestPath $dittoZip `
                        -Label "DittoSR (amd_fidelityfx_dx12.dll + dittosr.ini)" `
                        -ExpectedMagic "PK"
                    Extract-ZipEntries -ZipPath $dittoZip -FileMap @{
                        "DittoSR/build/amd_fidelityfx_dx12.dll" = $dittoDll
                        "DittoSR/dittosr.ini"                   = $dittoIni
                    }
                    if (-not (Test-FileMagic $dittoDll "MZ")) {
                        throw "DittoSR amd_fidelityfx_dx12.dll failed PE header (MZ) verification."
                    }
                } catch {
                    $errors.Add("DittoSR: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "sdl3" {
                $sdlOut = Join-Path $binDir "SDL3.dll"
                $sdlZipSha = "274a51d063f1e66dc4a529af80e52e5f9de382be3f045b84f0560d76b277f417"
                if (-not $Force -and (Test-FileMagic $sdlOut "MZ")) {
                    Write-Host "[SKIP] SDL3.dll (DualSense / DualShock 4 / Gamepad runtime) already present in bin\." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[OPT] SDL3 3.4.22 (zlib license, pinned SHA-256) - DualSense / DualShock 4 / Gamepad support" -ForegroundColor Yellow
                try {
                    $sdlZip = Join-Path $tempDir "SDL3-3.4.22-win32-x64.zip"
                    Invoke-StreamDownload `
                        -Url "https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22-win32-x64.zip" `
                        -DestPath $sdlZip `
                        -Label "SDL3-3.4.22-win32-x64.zip (Official libsdl-org/SDL)" `
                        -ExpectedMagic "PK" `
                        -ExpectedSha256 $sdlZipSha
                    Extract-ZipEntries -ZipPath $sdlZip -FileMap @{
                        "SDL3.dll" = $sdlOut
                    }
                    if (-not (Test-FileMagic $sdlOut "MZ")) {
                        throw "SDL3.dll failed PE header (MZ) verification after extraction."
                    }
                } catch {
                    $errors.Add("SDL3 3.4.22: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "mfg" {
                Write-Host "[OPT] MFG-Unlocker (Third-Party MIT Mod: dashdogy/MFG-Unlocker)" -ForegroundColor Yellow
                Write-Host "      Opt-in only (not loaded unless LARP_MFG_UNLOCKER=1 or enabled in F10)." -ForegroundColor DarkGray
                try {
                    New-Item -ItemType Directory -Path $mfgDir -Force | Out-Null
                    $sumsUrl = "https://github.com/dashdogy/MFG-Unlocker/releases/latest/download/SHA256SUMS.txt"
                    $sumsPath = Join-Path $tempDir "SHA256SUMS.txt"
                    Invoke-StreamDownload -Url $sumsUrl -DestPath $sumsPath -Label "MFG-Unlocker SHA256SUMS.txt"
                    $sumsLines = Get-Content -LiteralPath $sumsPath -ErrorAction Stop

                    $zipName = $null
                    $zipSha = $null
                    $dllSha = $null
                    foreach ($line in $sumsLines) {
                        if ($line -match '^\s*([0-9a-fA-F]{64})\s+\*?([^\s]+)\s*$') {
                            $h = $Matches[1].ToLowerInvariant()
                            $n = $Matches[2].Trim()
                            if ($n -match '^MFGUnlocker-[A-Za-z0-9._-]+\.zip$') {
                                $zipName = $n
                                $zipSha = $h
                            } elseif ($n -match '(^|[/\\])MFGUnlocker\.dll$') {
                                $dllSha = $h
                            }
                        }
                    }
                    if (-not $zipName -or -not $zipSha) {
                        throw "SHA256SUMS.txt did not list a valid MFGUnlocker-*.zip checksum."
                    }

                    $mfgZip = Join-Path $tempDir $zipName
                    $zipUrl = "https://github.com/dashdogy/MFG-Unlocker/releases/latest/download/" + $zipName
                    Invoke-StreamDownload -Url $zipUrl -DestPath $mfgZip -Label $zipName -ExpectedMagic "PK" -ExpectedSha256 $zipSha

                    # Extract ONLY MFGUnlocker.dll (NEVER winmm.dll, which would dual-load with mods.rs!)
                    $mfgDst = Join-Path $mfgDir "MFGUnlocker.dll"
                    $mfgTmp = $mfgDst + ".extract"
                    if (Test-Path -LiteralPath $mfgTmp) { Remove-Item -LiteralPath $mfgTmp -Force -ErrorAction SilentlyContinue }
                    $foundEntry = $false
                    $z = [System.IO.Compression.ZipFile]::OpenRead($mfgZip)
                    try {
                        foreach ($ent in $z.Entries) {
                            $leaf = [System.IO.Path]::GetFileName($ent.FullName)
                            if ($leaf.Equals("MFGUnlocker.dll", [System.StringComparison]::OrdinalIgnoreCase)) {
                                [System.IO.Compression.ZipFileExtensions]::ExtractToFile($ent, $mfgTmp, $true)
                                $foundEntry = $true
                                break
                            }
                        }
                    } finally {
                        $z.Dispose()
                    }
                    if (-not $foundEntry -or -not (Test-FileMagic $mfgTmp "MZ")) {
                        if (Test-Path -LiteralPath $mfgTmp) { Remove-Item -LiteralPath $mfgTmp -Force -ErrorAction SilentlyContinue }
                        throw "MFGUnlocker.dll not found or invalid PE inside $zipName."
                    }
                    if ($dllSha) {
                        $gotDllSha = (Get-FileHash -LiteralPath $mfgTmp -Algorithm SHA256).Hash.ToLowerInvariant()
                        if ($gotDllSha -ne $dllSha) {
                            Remove-Item -LiteralPath $mfgTmp -Force -ErrorAction SilentlyContinue
                            throw "MFGUnlocker.dll SHA-256 mismatch! Expected $dllSha, got $gotDllSha."
                        }
                        Write-Host ("     [OK] MFGUnlocker.dll SHA-256 verified: {0}..." -f $gotDllSha.Substring(0, 16)) -ForegroundColor DarkGreen
                    }
                    if (Test-Path -LiteralPath $mfgDst) { Remove-Item -LiteralPath $mfgDst -Force }
                    Move-Item -LiteralPath $mfgTmp -Destination $mfgDst -Force

                    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
                    $verText = ($zipName -replace '\.zip$', '') + " | sha256=" + $zipSha + "`r`n"
                    [System.IO.File]::WriteAllText((Join-Path $mfgDir "MFGUnlocker-version.txt"), $verText, $utf8NoBom)
                    Write-Host ("     Installed -> {0}" -f $mfgDst) -ForegroundColor Green
                } catch {
                    $errors.Add("MFG-Unlocker: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }
        }
    }
} finally {
    if (Test-Path -LiteralPath $tempDir) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host "======================================================================" -ForegroundColor Cyan
if ($errors.Count -eq 0) {
    Write-Host "  ALL REQUESTED RUNTIME DLLs DOWNLOADED & VERIFIED!" -ForegroundColor Green
    Write-Host "======================================================================" -ForegroundColor Cyan
    if (-not $NoPause) {
        Start-Sleep -Milliseconds 900
    }
    exit 0
} else {
    Write-Host "  COMPLETED WITH $($errors.Count) ERROR(S):" -ForegroundColor Red
    foreach ($e in $errors) { Write-Host ("    - " + $e) -ForegroundColor Red }
    Write-Host "======================================================================" -ForegroundColor Cyan
    if (-not $NoPause) {
        Write-Host ""
        Read-Host "Press Enter to close"
    }
    exit 1
}
