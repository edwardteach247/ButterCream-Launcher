[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("list", "manifest", "install", "remove-diag", "check-launcher-update", "update-launcher", "check-game-update")]
    [string]$Action,

    [ValidateSet("release", "diag")]
    [string]$Channel = "release",

    [string]$Tag = "latest",
    [string]$GameRepo = "",
    [string]$LauncherRepo = "",
    [string]$LocalSource = "",
    [int]$WaitPid = 0,
    [switch]$Relaunch,
    [switch]$Force,
    [switch]$Json,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression.FileSystem

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$configPath = Join-Path $binDir "launcher-config.json"
$installedPath = Join-Path $binDir "installed-builds.json"
$versionTxtPath = Join-Path $binDir "version.txt"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Load defaults from bin\launcher-config.json
$cfg = [PSCustomObject]@{
    launcherVersion     = "2.41.0"
    gameRepo            = "edwardteach247/ButterCream"
    launcherRepo        = "edwardteach247/ButterCream-Launcher"
    launcherManifestUrl = ""
    manifestPublicKey   = ""
}
if (Test-Path -LiteralPath $configPath -PathType Leaf) {
    try {
        $loaded = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
        if ($loaded.launcherVersion) { $cfg.launcherVersion = [string]$loaded.launcherVersion }
        if ($loaded.gameRepo) { $cfg.gameRepo = [string]$loaded.gameRepo }
        if ($null -ne $loaded.launcherRepo) { $cfg.launcherRepo = [string]$loaded.launcherRepo }
        if ($null -ne $loaded.launcherManifestUrl) { $cfg.launcherManifestUrl = [string]$loaded.launcherManifestUrl }
        if ($null -ne $loaded.manifestPublicKey) { $cfg.manifestPublicKey = [string]$loaded.manifestPublicKey }
    } catch {}
}

function Assert-SafePathNoReparse([string]$PathToCheck) {
    if (-not (Test-Path -LiteralPath $PathToCheck)) { return }
    # Reject only true symbolic links / NTFS junctions (allow OneDrive Cloud Files benign reparse points)
    try {
        $item = Get-Item -LiteralPath $PathToCheck -Force -ErrorAction Stop
        if ($item.LinkType -in @("SymbolicLink", "Junction")) {
            throw "Refusing to read or write through $($item.LinkType): $PathToCheck"
        }
    } catch {
        if ($_.Exception.Message -like "Refusing to read or write*") { throw }
    }
}

function Test-ManifestSignature([byte[]]$ManifestBytes, [string]$SigBase64, [string]$PubKeyBase64) {
    # Zero-dependency Windows CNG ECDSA P-256 verification (native in .NET 4.8 / PS 5.1).
    if ([string]::IsNullOrWhiteSpace($PubKeyBase64)) {
        return [PSCustomObject]@{ Verified = $false; Enforced = $false; Message = "unsigned (no manifestPublicKey pinned)" }
    }
    if ([string]::IsNullOrWhiteSpace($SigBase64)) {
        return [PSCustomObject]@{ Verified = $false; Enforced = $true; Message = "manifest.json.sig missing while manifestPublicKey is pinned" }
    }
    try {
        $pubBytes = [System.Convert]::FromBase64String($PubKeyBase64.Trim())
        $sigBytes = [System.Convert]::FromBase64String($SigBase64.Trim())
        $cngKey = [System.Security.Cryptography.CngKey]::Import($pubBytes, [System.Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob)
        if ($cngKey.Algorithm -ne [System.Security.Cryptography.CngAlgorithm]::ECDsaP256) {
            $cngKey.Dispose()
            return [PSCustomObject]@{ Verified = $false; Enforced = $true; Message = "Unsupported signing key algorithm (expected ECDSA-P256)" }
        }
        $ecdsa = New-Object System.Security.Cryptography.ECDsaCng($cngKey)
        try {
            $ecdsa.HashAlgorithm = [System.Security.Cryptography.CngAlgorithm]::Sha256
            $ok = $ecdsa.VerifyData($ManifestBytes, $sigBytes)
            return [PSCustomObject]@{
                Verified = $ok
                Enforced = $true
                Message  = if ($ok) { "ECDSA-P256 signature verified" } else { "ECDSA-P256 signature INVALID" }
            }
        } finally {
            $ecdsa.Dispose()
            $cngKey.Dispose()
        }
    } catch {
        return [PSCustomObject]@{ Verified = $false; Enforced = $true; Message = "Signature verification error: $($_.Exception.Message)" }
    }
}
if (-not [string]::IsNullOrWhiteSpace($GameRepo)) { $cfg.gameRepo = $GameRepo.Trim() }
if (-not [string]::IsNullOrWhiteSpace($LauncherRepo)) { $cfg.launcherRepo = $LauncherRepo.Trim() }

$userAgent = "ButterCream-Launcher/" + $cfg.launcherVersion

function Write-Log([string]$Msg, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    if (-not $Json) {
        Write-Host $Msg -ForegroundColor $Color
    }
}

function Compare-SemVer([string]$A, [string]$B) {
    # Returns 1 if A > B, -1 if A < B, 0 if equal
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

function Invoke-HttpText([string]$Url, [int]$TimeoutSec = 15) {
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.UserAgent = $userAgent
    $req.Timeout = $TimeoutSec * 1000
    $req.ReadWriteTimeout = $TimeoutSec * 1000
    $req.AllowAutoRedirect = $true
    try {
        $resp = $req.GetResponse()
        try {
            $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            try {
                return [PSCustomObject]@{
                    StatusCode  = [int]$resp.StatusCode
                    FinalUri    = $resp.ResponseUri.AbsoluteUri
                    Content     = $sr.ReadToEnd()
                }
            } finally { $sr.Dispose() }
        } finally { $resp.Dispose() }
    } catch [System.Net.WebException] {
        $code = 0
        if ($_.Exception.Response) {
            try { $code = [int]$_.Exception.Response.StatusCode } catch {}
            try { $_.Exception.Response.Dispose() } catch {}
        }
        return [PSCustomObject]@{
            StatusCode = $code
            FinalUri   = $Url
            Content    = ""
            Error      = $_.Exception.Message
        }
    }
}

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

function Resolve-HttpsRedirectResponse([string]$Url, [int64]$RangeOffset) {
    $currentUri = New-Object System.Uri($Url)
    for ($hop = 0; $hop -lt 6; $hop++) {
        if ($currentUri.Scheme -ne "https") {
            throw "Refusing non-HTTPS download URL: $($currentUri.AbsoluteUri)"
        }
        $req = [System.Net.HttpWebRequest]::Create($currentUri)
        $req.Method = "GET"
        $req.UserAgent = $userAgent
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

function Invoke-DownloadFile([string]$Url, [string]$DestPath, [string]$Label = "", [string]$ExpectedSha256 = "") {
    $partialDir = Join-Path $rootDir "cache\downloads"
    New-Item -ItemType Directory -Path $partialDir -Force | Out-Null
    try {
        $cutoff = (Get-Date).AddDays(-3)
        Get-ChildItem -LiteralPath $partialDir -Filter "partial-*.part" -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $cutoff } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    } catch {}

    $partPath = Join-Path $partialDir ("partial-" + (Get-UrlKey $Url) + ".part")
    Write-Log ("  Downloading $Label...") Cyan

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
                [int64]$total = -1
                if ($offset -gt 0 -and $code -eq 206) {
                    $cr = [string]$resp.Headers["Content-Range"]
                    if ($cr -match ("^bytes\s+" + $offset + "-(\d+)/(\d+|\*)")) {
                        $appendMode = $true
                        if ($Matches[2] -ne "*") { $total = [int64]$Matches[2] }
                        Write-Log ("    Resuming from {0:N2} MB..." -f ($offset / 1MB)) Yellow
                    }
                }
                if (-not $appendMode) {
                    $offset = 0
                    if ($resp.ContentLength -gt 0) { $total = [int64]$resp.ContentLength }
                }

                $inStream = $resp.GetResponseStream()
                $fileMode = if ($appendMode) { [System.IO.FileMode]::Append } else { [System.IO.FileMode]::Create }
                $outStream = New-Object System.IO.FileStream($partPath, $fileMode, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)

                $buf = New-Object byte[] 131072
                [int64]$readTotal = $offset
                $lastPct = -1
                $lastMbReport = [int][Math]::Floor($readTotal / 5MB)
                while (($n = $inStream.Read($buf, 0, $buf.Length)) -gt 0) {
                    $outStream.Write($buf, 0, $n)
                    $readTotal += $n
                    $sessionBytes += $n
                    if (-not $Json) {
                        if ($total -gt 0) {
                            $pct = [int][Math]::Floor(($readTotal * 100.0) / $total)
                            if ($pct -ge ($lastPct + 10) -or $pct -eq 100) {
                                $lastPct = $pct
                                Write-Host ("    {0,3}% ({1:N1} / {2:N1} MB)" -f $pct, ($readTotal / 1MB), ($total / 1MB)) -ForegroundColor DarkGray
                            }
                        } else {
                            $mb = [int][Math]::Floor($readTotal / 5MB)
                            if ($mb -gt $lastMbReport) {
                                $lastMbReport = $mb
                                Write-Host ("    Downloaded {0:N1} MB..." -f ($readTotal / 1MB)) -ForegroundColor DarkGray
                            }
                        }
                    }
                }
                $outStream.Flush()
                $outStream.Dispose()
                $outStream = $null

                if ($total -gt 0 -and $readTotal -lt $total) {
                    throw "Truncated response ($readTotal of $total bytes)."
                }
                if ($readTotal -le 0) {
                    throw "Downloaded file is empty."
                }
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
                    throw "Download failed after $maxFailures zero-progress errors ($Url): $($_.Exception.Message)"
                }
                $delayMs = [Math]::Min(5000, 1000 * [Math]::Max(1, $zeroProgressFailures))
                Write-Log ("  Download interrupted ($($_.Exception.Message)); retrying in $([math]::Round($delayMs / 1000.0, 1))s...") Yellow
                Start-Sleep -Milliseconds $delayMs
            } finally {
                if ($outStream) { $outStream.Dispose() }
                if ($inStream) { $inStream.Dispose() }
                if ($resp) { $resp.Close() }
            }
        }

        if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
            $actualHash = (Get-FileHash -LiteralPath $partPath -Algorithm SHA256).Hash.ToLowerInvariant()
            $wantHash = $ExpectedSha256.Trim().ToLowerInvariant()
            if ($actualHash -ne $wantHash) {
                Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
                if ($startedWithPartial -and -not $cleanRetried) {
                    $cleanRetried = $true
                    Write-Log "  SHA-256 mismatch on resumed partial; retrying clean download from 0..." Yellow
                    continue
                }
                throw "SHA-256 mismatch for $Label! Expected $wantHash, got $actualHash."
            }
        }

        if (Test-Path -LiteralPath $DestPath) { Remove-Item -LiteralPath $DestPath -Force }
        Move-Item -LiteralPath $partPath -Destination $DestPath -Force
        return
    }
}

function Get-LocalReleaseEntries([string]$DirPath) {
    $clean = $DirPath.Trim().Trim('"').TrimEnd('\', '/')
    $entries = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $clean -PathType Container)) {
        return $entries
    }
    $directManifest = Join-Path $clean "manifest.json"
    if (Test-Path -LiteralPath $directManifest -PathType Leaf) {
        try {
            $m = Get-Content -LiteralPath $directManifest -Raw | ConvertFrom-Json
            $entries.Add([PSCustomObject]@{
                tag          = [string]$m.tag
                title        = if ($m.title) { [string]$m.title } else { [string]$m.tag }
                updated      = [string]$m.releasedAt
                commit       = [string]$m.commit
                notes        = [string]$m.notes
                isPrerelease = (([string]$m.tag) -match '-(alpha|beta|rc|pre|dev)') -or ($m.prerelease -eq $true)
                hasManifest  = $true
                source       = "local"
                localDir     = $clean
                url          = $clean
            })
        } catch {}
        return $entries
    }
    # Scan immediate subdirectories for <tag>\manifest.json
    $dirs = Get-ChildItem -LiteralPath $clean -Directory -ErrorAction SilentlyContinue
    foreach ($d in $dirs) {
        $mf = Join-Path $d.FullName "manifest.json"
        if (-not (Test-Path -LiteralPath $mf -PathType Leaf)) { continue }
        try {
            $m = Get-Content -LiteralPath $mf -Raw | ConvertFrom-Json
            $tagVal = if ($m.tag) { [string]$m.tag } else { $d.Name }
            $entries.Add([PSCustomObject]@{
                tag          = $tagVal
                title        = if ($m.title) { [string]$m.title } else { $tagVal }
                updated      = if ($m.releasedAt) { [string]$m.releasedAt } else { $d.LastWriteTimeUtc.ToString("yyyy-MM-ddTHH:mm:ssZ") }
                commit       = [string]$m.commit
                notes        = [string]$m.notes
                isPrerelease = ($tagVal -match '-(alpha|beta|rc|pre|dev)') -or ($m.prerelease -eq $true)
                hasManifest  = $true
                source       = "local"
                localDir     = $d.FullName
                url          = $d.FullName
            })
        } catch {}
    }
    $sorted = $entries | Sort-Object -Property @{Expression = { $_.updated }; Descending = $true}, @{Expression = { $_.tag }; Descending = $true}
    $outList = New-Object System.Collections.Generic.List[object]
    foreach ($x in $sorted) { $outList.Add($x) }
    return $outList
}

function Get-GitHubReleaseEntries([string]$RepoSlug) {
    $entries = New-Object System.Collections.Generic.List[object]
    $atomUrl = "https://github.com/$RepoSlug/releases.atom"
    $res = Invoke-HttpText -Url $atomUrl -TimeoutSec 15
    if ($res.StatusCode -eq 200 -and -not [string]::IsNullOrWhiteSpace($res.Content)) {
        try {
            [xml]$xml = $res.Content
            foreach ($e in $xml.feed.entry) {
                $href = ""
                if ($e.link -is [System.Array]) {
                    $href = [string]$e.link[0].href
                } elseif ($e.link) {
                    $href = [string]$e.link.href
                }
                $tagName = ""
                if ($href -match '/releases/tag/([^/?#]+)$') {
                    $tagName = [System.Uri]::UnescapeDataString($Matches[1])
                } elseif ($e.id -match '/([^/]+)$') {
                    $tagName = [System.Uri]::UnescapeDataString($Matches[1])
                }
                if ([string]::IsNullOrWhiteSpace($tagName)) { continue }
                $titleStr = if ($e.title) { [string]$e.title } else { $tagName }
                $entries.Add([PSCustomObject]@{
                    tag          = $tagName
                    title        = $titleStr.Trim()
                    updated      = [string]$e.updated
                    commit       = ""
                    notes        = ""
                    isPrerelease = ($tagName -match '-(alpha|beta|rc|pre|dev)') -or ($titleStr -match '\b(pre-?release|rc|beta|alpha)\b')
                    hasManifest  = $null
                    source       = "github"
                    localDir     = ""
                    url          = if ($href) { $href } else { "https://github.com/$RepoSlug/releases/tag/$tagName" }
                })
            }
        } catch {}
    }

    # Fallback: follow /releases/latest redirect if Atom feed returned nothing
    if ($entries.Count -eq 0) {
        $latestRes = Invoke-HttpText -Url "https://github.com/$RepoSlug/releases/latest" -TimeoutSec 15
        if ($latestRes.FinalUri -match '/releases/tag/([^/?#]+)$') {
            $tagName = [System.Uri]::UnescapeDataString($Matches[1])
            $entries.Add([PSCustomObject]@{
                tag         = $tagName
                title       = $tagName
                updated     = ""
                commit      = ""
                notes       = ""
                hasManifest = $null
                source      = "github"
                localDir    = ""
                url         = $latestRes.FinalUri
            })
        }
    }
    return $entries
}

function Get-ReleaseManifest([string]$RequestedTag) {
    $useLocal = -not [string]::IsNullOrWhiteSpace($LocalSource)
    if ($useLocal) {
        $all = Get-LocalReleaseEntries $LocalSource
        if ($all.Count -eq 0) {
            return [PSCustomObject]@{
                found      = $false
                legacy     = $false
                tag        = $RequestedTag
                source     = "local"
                localDir   = $LocalSource
                releaseUrl = $LocalSource
                manifest   = $null
                error      = "No manifest.json found in local folder: $LocalSource"
            }
        }
        $picked = $null
        if ([string]::IsNullOrWhiteSpace($RequestedTag) -or $RequestedTag -eq "latest") {
            $picked = $all[0]
        } else {
            $picked = $all | Where-Object { $_.tag -eq $RequestedTag } | Select-Object -First 1
        }
        if (-not $picked) {
            return [PSCustomObject]@{
                found      = $false
                legacy     = $false
                tag        = $RequestedTag
                source     = "local"
                localDir   = $LocalSource
                releaseUrl = $LocalSource
                manifest   = $null
                error      = "Release tag '$RequestedTag' was not found in local folder: $LocalSource"
            }
        }
        $mfPath = Join-Path $picked.localDir "manifest.json"
        $mfBytes = [System.IO.File]::ReadAllBytes($mfPath)
        $sigPath = Join-Path $picked.localDir "manifest.json.sig"
        $sigText = if (Test-Path -LiteralPath $sigPath -PathType Leaf) { (Get-Content -LiteralPath $sigPath -Raw).Trim() } else { "" }
        $sigCheck = Test-ManifestSignature $mfBytes $sigText $cfg.manifestPublicKey
        if ($sigCheck.Enforced -and -not $sigCheck.Verified) {
            return [PSCustomObject]@{
                found      = $false
                legacy     = $false
                tag        = $RequestedTag
                source     = "local"
                localDir   = $picked.localDir
                releaseUrl = $picked.localDir
                manifest   = $null
                error      = "Refusing unverified local manifest.json: $($sigCheck.Message)"
            }
        }
        $mf = ([System.Text.Encoding]::UTF8.GetString($mfBytes)) | ConvertFrom-Json
        return [PSCustomObject]@{
            found      = $true
            legacy     = $false
            tag        = [string]$mf.tag
            source     = "local"
            localDir   = $picked.localDir
            releaseUrl = $picked.localDir
            manifest   = $mf
            signature  = $sigCheck.Message
            error      = ""
        }
    }

    $isLatest = ([string]::IsNullOrWhiteSpace($RequestedTag) -or $RequestedTag -eq "latest")
    $manifestUrl = if ($isLatest) {
        "https://github.com/$($cfg.gameRepo)/releases/latest/download/manifest.json"
    } else {
        $esc = [System.Uri]::EscapeDataString($RequestedTag)
        "https://github.com/$($cfg.gameRepo)/releases/download/$esc/manifest.json"
    }
    $res = Invoke-HttpText -Url $manifestUrl -TimeoutSec 15
    if ($res.StatusCode -eq 200 -and -not [string]::IsNullOrWhiteSpace($res.Content)) {
        try {
            $mfBytes = [System.Text.Encoding]::UTF8.GetBytes($res.Content)
            $sigCheck = [PSCustomObject]@{ Verified = $false; Enforced = $false; Message = "unsigned" }
            if (-not [string]::IsNullOrWhiteSpace($cfg.manifestPublicKey)) {
                $sigUrl = $manifestUrl + ".sig"
                $sigRes = Invoke-HttpText -Url $sigUrl -TimeoutSec 10
                $sigText = if ($sigRes.StatusCode -eq 200) { $sigRes.Content.Trim() } else { "" }
                $sigCheck = Test-ManifestSignature $mfBytes $sigText $cfg.manifestPublicKey
                if (-not $sigCheck.Verified) {
                    return [PSCustomObject]@{
                        found      = $false
                        legacy     = $false
                        tag        = $RequestedTag
                        source     = "github"
                        localDir   = ""
                        releaseUrl = "https://github.com/$($cfg.gameRepo)/releases"
                        manifest   = $null
                        error      = "Refusing unverified manifest.json from GitHub: $($sigCheck.Message)"
                    }
                }
            }
            $mf = $res.Content | ConvertFrom-Json
            $actualTag = if ($mf.tag) { [string]$mf.tag } else { $RequestedTag }
            return [PSCustomObject]@{
                found      = $true
                legacy     = $false
                tag        = $actualTag
                source     = "github"
                localDir   = ""
                releaseUrl = "https://github.com/$($cfg.gameRepo)/releases/tag/$([System.Uri]::EscapeDataString($actualTag))"
                manifest   = $mf
                signature  = $sigCheck.Message
                error      = ""
            }
        } catch {
            return [PSCustomObject]@{
                found      = $false
                legacy     = $false
                tag        = $RequestedTag
                source     = "github"
                localDir   = ""
                releaseUrl = "https://github.com/$($cfg.gameRepo)/releases"
                manifest   = $null
                error      = "Invalid manifest.json from GitHub: $($_.Exception.Message)"
            }
        }
    }

    $relUrl = if ($isLatest) {
        "https://github.com/$($cfg.gameRepo)/releases/latest"
    } else {
        "https://github.com/$($cfg.gameRepo)/releases/tag/$([System.Uri]::EscapeDataString($RequestedTag))"
    }
    $is404 = ($res.StatusCode -eq 404)
    return [PSCustomObject]@{
        found      = $false
        legacy     = $is404
        tag        = $RequestedTag
        source     = "github"
        localDir   = ""
        releaseUrl = $relUrl
        manifest   = $null
        error      = if ($is404) {
            "Release '$RequestedTag' does not include a launcher manifest.json (pre-v2 release). Use 'Open on GitHub' to download manually, or select a newer release."
        } else {
            "Could not reach GitHub ($($res.Error)). Check internet connection or use a Local Release Folder."
        }
    }
}

function Load-InstalledBuilds {
    if (Test-Path -LiteralPath $installedPath -PathType Leaf) {
        try {
            $j = Get-Content -LiteralPath $installedPath -Raw | ConvertFrom-Json
            return [PSCustomObject]@{
                release         = $j.release
                diag            = $j.diag
                previousRelease = if ($j.PSObject.Properties.Name -contains 'previousRelease') { $j.previousRelease } else { $null }
                previousDiag    = if ($j.PSObject.Properties.Name -contains 'previousDiag') { $j.previousDiag } else { $null }
            }
        } catch {}
    }
    return [PSCustomObject]@{ release = $null; diag = $null; previousRelease = $null; previousDiag = $null }
}

function Save-InstalledBuilds($Obj) {
    [System.IO.File]::WriteAllText($installedPath, ($Obj | ConvertTo-Json -Depth 6), $utf8NoBom)
    if ($Obj.release) {
        $r = $Obj.release
        [System.IO.File]::WriteAllText($versionTxtPath, "$($r.commit)|$($r.tag)|$($r.installedAt)|LauncherManaged", $utf8NoBom)
    }
}

function Test-LarpRunning([string]$ExeFileName) {
    $base = [System.IO.Path]::GetFileNameWithoutExtension($ExeFileName)
    $targetPath = [System.IO.Path]::GetFullPath((Join-Path $binDir $ExeFileName))
    $procs = Get-Process -Name $base -ErrorAction SilentlyContinue
    foreach ($p in $procs) {
        try {
            if ($p.Path -and ([System.IO.Path]::GetFullPath($p.Path).Equals($targetPath, [System.StringComparison]::OrdinalIgnoreCase))) {
                return $true
            }
        } catch {
            return $true
        }
    }
    return $false
}

function Check-GameUpdateInfo {
    $hasNormal = Test-Path -LiteralPath (Join-Path $binDir "larp.exe") -PathType Leaf
    $installed = Load-InstalledBuilds
    $curTag = ""
    $curCommit = ""
    if ($installed -and $installed.release -and $installed.release.tag) {
        $curTag = [string]$installed.release.tag
        if ($installed.release.commit) { $curCommit = [string]$installed.release.commit }
    } elseif ($hasNormal -and (Test-Path -LiteralPath $versionTxtPath -PathType Leaf)) {
        try {
            $vp = ((Get-Content -LiteralPath $versionTxtPath -TotalCount 1 -ErrorAction SilentlyContinue) -split '\|')
            if ($vp.Count -ge 1 -and $vp[0] -match '\d+\.\d+') { $curTag = $vp[0].Trim() }
        } catch {}
    }

    $latTag = ""
    $latNotes = ""
    $latUrl = ""
    $latDate = ""
    $srcUsed = ""
    $errMsg = ""

    # 1. Local source mode if explicitly provided
    if (-not [string]::IsNullOrWhiteSpace($LocalSource)) {
        try {
            $localEntries = @(Get-LocalReleaseEntries $LocalSource)
            if ($localEntries.Count -gt 0) {
                $best = $localEntries | Sort-Object { $_.tag } -Descending | Select-Object -First 1
                $latTag = [string]$best.tag
                $latNotes = [string]$best.notes
                $srcUsed = "local"
            }
        } catch {
            $errMsg = $_.Exception.Message
        }
    }

    # 2. Primary GitHub check via /releases/latest/download/manifest.json (zero GitHub API rate limit!)
    if ([string]::IsNullOrWhiteSpace($latTag) -and -not [string]::IsNullOrWhiteSpace($cfg.gameRepo)) {
        $mfUrl = "https://github.com/$($cfg.gameRepo)/releases/latest/download/manifest.json"
        $res = Invoke-HttpText -Url $mfUrl -TimeoutSec 10
        if ($res.StatusCode -eq 200 -and -not [string]::IsNullOrWhiteSpace($res.Content)) {
            try {
                $mf = $res.Content | ConvertFrom-Json
                if ($mf.tag) { $latTag = [string]$mf.tag } elseif ($mf.version) { $latTag = [string]$mf.version }
                if ($mf.notes) { $latNotes = [string]$mf.notes }
                if ($mf.builtAt) { $latDate = [string]$mf.builtAt }
                if ($latTag) {
                    $latUrl = "https://github.com/$($cfg.gameRepo)/releases/tag/$latTag"
                    $srcUsed = "github-manifest"
                }
            } catch {}
        }
        # 3. Fallback to GitHub Releases API latest endpoint
        if ([string]::IsNullOrWhiteSpace($latTag)) {
            $apiUrl = "https://api.github.com/repos/$($cfg.gameRepo)/releases/latest"
            $apiRes = Invoke-HttpText -Url $apiUrl -TimeoutSec 10
            if ($apiRes.StatusCode -eq 200 -and -not [string]::IsNullOrWhiteSpace($apiRes.Content)) {
                try {
                    $rel = $apiRes.Content | ConvertFrom-Json
                    if ($rel.tag_name) {
                        $latTag = [string]$rel.tag_name
                        $latUrl = if ($rel.html_url) { [string]$rel.html_url } else { "https://github.com/$($cfg.gameRepo)/releases/tag/$latTag" }
                        if ($rel.published_at) { $latDate = [string]$rel.published_at }
                        $srcUsed = "github-api"
                    }
                } catch {}
            } elseif (-not $errMsg) {
                $errMsg = "Could not reach $($cfg.gameRepo) releases ($($apiRes.Error))"
            }
        }
    }

    $updAvail = $false
    if ($hasNormal -and -not [string]::IsNullOrWhiteSpace($latTag) -and -not [string]::IsNullOrWhiteSpace($curTag)) {
        $cmp = Compare-SemVer $latTag $curTag
        if ($cmp -gt 0) {
            $updAvail = $true
        }
    }

    return [PSCustomObject]@{
        hasNormal       = $hasNormal
        currentTag      = $curTag
        currentCommit   = $curCommit
        latestTag       = $latTag
        updateAvailable = $updAvail
        releaseUrl      = $latUrl
        publishedAt     = $latDate
        notes           = $latNotes
        source          = $srcUsed
        error           = $errMsg
    }
}

function Check-LauncherUpdateInfo {
    $curVer = $cfg.launcherVersion
    $hasRemoteRepo = (-not [string]::IsNullOrWhiteSpace($cfg.launcherRepo)) -or (-not [string]::IsNullOrWhiteSpace($cfg.launcherManifestUrl))

    # 1. Local source mode (great for testing & offline distribution)
    if (-not [string]::IsNullOrWhiteSpace($LocalSource)) {
        $candidates = New-Object System.Collections.Generic.List[string]
        $direct = Join-Path $LocalSource "launcher-manifest.json"
        if (Test-Path -LiteralPath $direct -PathType Leaf) { $candidates.Add($direct) }
        $all = Get-LocalReleaseEntries $LocalSource
        foreach ($entry in $all) {
            $lm = Join-Path $entry.localDir "launcher-manifest.json"
            if (Test-Path -LiteralPath $lm -PathType Leaf) { $candidates.Add($lm) }
        }
        foreach ($candPath in $candidates) {
            try {
                $mfBytes = [System.IO.File]::ReadAllBytes($candPath)
                $sigPath = $candPath + ".sig"
                $sigText = if (Test-Path -LiteralPath $sigPath -PathType Leaf) { (Get-Content -LiteralPath $sigPath -Raw).Trim() } else { "" }
                $sigRes = Test-ManifestSignature -ManifestBytes $mfBytes -SigBase64 $sigText -PubKeyBase64 $cfg.manifestPublicKey
                if ($sigRes.Enforced -and -not $sigRes.Verified) {
                    return [PSCustomObject]@{
                        currentVersion         = $curVer
                        latestVersion          = ""
                        updateAvailable        = $false
                        launcherRepoConfigured = $true
                        source                 = "local"
                        localZipPath           = ""
                        downloadUrl            = ""
                        sha256                 = ""
                        notes                  = ""
                        error                  = "Refusing unverified local launcher-manifest.json: $($sigRes.Message)"
                    }
                }
                $lm = ([System.Text.Encoding]::UTF8.GetString($mfBytes)) | ConvertFrom-Json
                $latVer = [string]$lm.launcherVersion
                $isNewer = (Compare-SemVer $latVer $curVer) -gt 0
                $zipPath = Join-Path (Split-Path -Parent $candPath) ([string]$lm.file)
                return [PSCustomObject]@{
                    currentVersion         = $curVer
                    latestVersion          = $latVer
                    updateAvailable        = $isNewer
                    launcherRepoConfigured = $true
                    source                 = "local"
                    localZipPath           = $zipPath
                    file                   = [string]$lm.file
                    downloadUrl            = $zipPath
                    sha256                 = [string]$lm.sha256
                    notes                  = [string]$lm.notes
                    error                  = ""
                }
            } catch {}
        }
        return [PSCustomObject]@{
            currentVersion         = $curVer
            latestVersion          = ""
            updateAvailable        = $false
            launcherRepoConfigured = $hasRemoteRepo
            source                 = "local"
            localZipPath           = ""
            downloadUrl            = ""
            sha256                 = ""
            notes                  = ""
            error                  = "No launcher-manifest.json found in local folder: $LocalSource"
        }
    }

    # 2. Dedicated launcher remote repo (https://github.com/edwardteach247/ButterCream-Launcher)
    $manifestUrl = ""
    $baseDl = ""
    if (-not [string]::IsNullOrWhiteSpace($cfg.launcherManifestUrl)) {
        $manifestUrl = $cfg.launcherManifestUrl.Trim()
        $baseDl = $manifestUrl.Substring(0, $manifestUrl.LastIndexOf('/') + 1)
    } elseif (-not [string]::IsNullOrWhiteSpace($cfg.launcherRepo)) {
        $manifestUrl = "https://github.com/$($cfg.launcherRepo)/releases/latest/download/launcher-manifest.json"
        $baseDl = "https://github.com/$($cfg.launcherRepo)/releases/latest/download/"
    }

    $launcherRepoErr = ""
    if ($manifestUrl) {
        $res = Invoke-HttpText -Url $manifestUrl -TimeoutSec 12
        if ($res.StatusCode -eq 200 -and -not [string]::IsNullOrWhiteSpace($res.Content)) {
            $sigRes = $null
            if (-not [string]::IsNullOrWhiteSpace($cfg.manifestPublicKey)) {
                $sigUrl = $manifestUrl + ".sig"
                $sigHttp = Invoke-HttpText -Url $sigUrl -TimeoutSec 10
                $sigText = if ($sigHttp.StatusCode -eq 200) { $sigHttp.Content.Trim() } else { "" }
                $mfBytes = [System.Text.Encoding]::UTF8.GetBytes($res.Content)
                $sigRes = Test-ManifestSignature -ManifestBytes $mfBytes -SigBase64 $sigText -PubKeyBase64 $cfg.manifestPublicKey
                if ($sigRes.Enforced -and -not $sigRes.Verified) {
                    return [PSCustomObject]@{
                        currentVersion         = $curVer
                        latestVersion          = ""
                        updateAvailable        = $false
                        launcherRepoConfigured = $true
                        source                 = "launcher-repo"
                        localZipPath           = ""
                        downloadUrl            = ""
                        sha256                 = ""
                        notes                  = ""
                        error                  = "Launcher manifest signature verification FAILED: $($sigRes.Message)"
                    }
                }
            }
            try {
                $lm = $res.Content | ConvertFrom-Json
                $latVer = [string]$lm.launcherVersion
                $dl = if ($lm.url) { [string]$lm.url } else { $baseDl + ([string]$lm.file) }
                return [PSCustomObject]@{
                    currentVersion         = $curVer
                    latestVersion          = $latVer
                    updateAvailable        = ((Compare-SemVer $latVer $curVer) -gt 0)
                    launcherRepoConfigured = $true
                    source                 = "launcher-repo"
                    localZipPath           = ""
                    file                   = [string]$lm.file
                    downloadUrl            = $dl
                    sha256                 = [string]$lm.sha256
                    notes                  = [string]$lm.notes
                    error                  = ""
                }
            } catch {}
        }
        $launcherRepoErr = if ($res.StatusCode -eq 404) {
            "No published launcher release with launcher-manifest.json on $($cfg.launcherRepo) yet."
        } else {
            "Could not fetch launcher-manifest.json from $manifestUrl ($($res.Error))"
        }
    }

    # 3. Fallback if launcher repo has no standalone release yet: check game repo's latest manifest.json for assets.launcher
    $gameMf = Get-ReleaseManifest -RequestedTag "latest"
    if ($gameMf.found -and $gameMf.manifest.assets -and $gameMf.manifest.assets.launcher) {
        $la = $gameMf.manifest.assets.launcher
        $latVer = if ($la.launcherVersion) { [string]$la.launcherVersion } elseif ($gameMf.manifest.launcherVersion) { [string]$gameMf.manifest.launcherVersion } else { $curVer }
        $escTag = [System.Uri]::EscapeDataString([string]$gameMf.tag)
        $dl = "https://github.com/$($cfg.gameRepo)/releases/download/$escTag/$($la.file)"
        return [PSCustomObject]@{
            currentVersion         = $curVer
            latestVersion          = $latVer
            updateAvailable        = ((Compare-SemVer $latVer $curVer) -gt 0)
            launcherRepoConfigured = $hasRemoteRepo
            source                 = "game-release"
            localZipPath           = ""
            file                   = [string]$la.file
            downloadUrl            = $dl
            sha256                 = [string]$la.sha256
            notes                  = [string]$gameMf.manifest.notes
            error                  = ""
        }
    }

    return [PSCustomObject]@{
        currentVersion         = $curVer
        latestVersion          = ""
        updateAvailable        = $false
        launcherRepoConfigured = $hasRemoteRepo
        source                 = if ($hasRemoteRepo) { "launcher-repo" } else { "none" }
        localZipPath           = ""
        downloadUrl            = ""
        sha256                 = ""
        notes                  = ""
        error                  = if ($launcherRepoErr) {
            "$launcherRepoErr (And latest $($cfg.gameRepo) release has no manifest.json yet.)"
        } else {
            "Launcher remote repository is not configured (set launcherRepo in bin\launcher-config.json to edwardteach247/ButterCream-Launcher)."
        }
    }
}

# ==============================================================================
# Dispatch Actions
# ==============================================================================
try {
    switch ($Action) {
        "list" {
            $items = if (-not [string]::IsNullOrWhiteSpace($LocalSource)) {
                Get-LocalReleaseEntries $LocalSource
            } else {
                Get-GitHubReleaseEntries $cfg.gameRepo
            }
            if ($Json) {
                $payload = [PSCustomObject]@{
                    source   = if (-not [string]::IsNullOrWhiteSpace($LocalSource)) { "local" } else { "github" }
                    repo     = $cfg.gameRepo
                    releases = @($items)
                }
                Write-Output ($payload | ConvertTo-Json -Depth 6)
            } else {
                Write-Host "Available ButterCream Releases ($($items.Count)):" -ForegroundColor Cyan
                foreach ($it in $items) {
                    Write-Host ("  {0,-16} {1,-24} {2}" -f $it.tag, $it.updated, $it.title)
                }
            }
            exit 0
        }

        "manifest" {
            $mfRes = Get-ReleaseManifest -RequestedTag $Tag
            if ($Json) {
                Write-Output ($mfRes | ConvertTo-Json -Depth 8)
            } else {
                if ($mfRes.found) {
                    Write-Host ("Manifest found: tag=$($mfRes.tag) commit=$($mfRes.manifest.commit)") -ForegroundColor Green
                    Write-Host ($mfRes.manifest | ConvertTo-Json -Depth 6)
                } else {
                    Write-Host $mfRes.error -ForegroundColor Yellow
                }
            }
            if (-not $Json -and -not $mfRes.found) { exit 2 }
            exit 0
        }

        "install" {
            $targetExe = if ($Channel -eq "diag") { "larp-diag.exe" } else { "larp.exe" }
            if (Test-LarpRunning $targetExe) {
                throw "ButterCream ($targetExe) is currently running. Please close the game before installing/switching builds."
            }

            Write-Log "======================================================================" Cyan
            Write-Log ("  ButterCream - Installing [$($Channel.ToUpper())] Build (Tag: $Tag)") Cyan
            Write-Log "======================================================================" Cyan

            $mfRes = Get-ReleaseManifest -RequestedTag $Tag
            if (-not $mfRes.found) {
                throw $mfRes.error
            }
            $mf = $mfRes.manifest
            $actualTag = [string]$mf.tag
            $asset = if ($Channel -eq "diag") { $mf.assets.diag } else { $mf.assets.release }
            if (-not $asset -or [string]::IsNullOrWhiteSpace($asset.file)) {
                throw "Release '$actualTag' does not contain a '$Channel' package in manifest.json."
            }

            $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-build-" + [Guid]::NewGuid().ToString("N"))
            New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
            try {
                $zipFile = Join-Path $tempRoot ([string]$asset.file)
                if ($mfRes.source -eq "local") {
                    $srcZip = Join-Path $mfRes.localDir ([string]$asset.file)
                    if (-not (Test-Path -LiteralPath $srcZip -PathType Leaf)) {
                        throw "Missing local archive: $srcZip"
                    }
                    Write-Log "  Copying local package: $($asset.file)..." Cyan
                    Copy-Item -LiteralPath $srcZip -Destination $zipFile -Force
                } else {
                    $escTag = [System.Uri]::EscapeDataString($actualTag)
                    $dlUrl = if ($asset.url) { [string]$asset.url } else { "https://github.com/$($cfg.gameRepo)/releases/download/$escTag/$($asset.file)" }
                    $expHash = if ($asset.sha256) { [string]$asset.sha256 } else { "" }
                    Invoke-DownloadFile -Url $dlUrl -DestPath $zipFile -Label ("$($asset.file) ($($asset.sizeMb) MB)") -ExpectedSha256 $expHash
                }

                # Verify SHA-256 checksum
                if (-not [string]::IsNullOrWhiteSpace($asset.sha256)) {
                    Write-Log "  Verifying SHA-256 checksum..." Cyan
                    $actualHash = (Get-FileHash -LiteralPath $zipFile -Algorithm SHA256).Hash.ToLowerInvariant()
                    $expectedHash = ([string]$asset.sha256).Trim().ToLowerInvariant()
                    if ($actualHash -ne $expectedHash) {
                        throw "SHA-256 mismatch for $($asset.file)! Expected $expectedHash, got $actualHash."
                    }
                    Write-Log ("  [OK] SHA-256 verified: " + $actualHash.Substring(0, 16) + "...") Green
                }

                $extractDir = Join-Path $tempRoot "extracted"
                Write-Log "  Extracting package..." Cyan
                [System.IO.Compression.ZipFile]::ExtractToDirectory($zipFile, $extractDir)

                # Validate expected binary exists in archive and reject any symlink/reparse points
                $expectedBinRel = if ($Channel -eq "diag") { "bin\larp-diag.exe" } else { "bin\larp.exe" }
                $expectedSrcBin = Join-Path $extractDir $expectedBinRel
                if (-not (Test-Path -LiteralPath $expectedSrcBin -PathType Leaf)) {
                    throw "Package archive '$($asset.file)' is missing $expectedBinRel!"
                }
                Assert-SafePathNoReparse $rootDir
                Assert-SafePathNoReparse $binDir

                # Copy extracted files into $rootDir atomically with pre-flight backup & rollback
                # while NEVER overwriting user config or launcher scripts.
                $protectedFiles = @(
                    "game-dir.txt",
                    "launcher-prefs.json",
                    "user.env",
                    "user.ps1",
                    "bin\engine-switches.txt",
                    "bin\launcher-config.json",
                    "bin\installed-builds.json"
                )
                $rollbackDir = Join-Path $tempRoot "rollback"
                New-Item -ItemType Directory -Path $rollbackDir -Force | Out-Null
                $backedUpFiles = New-Object System.Collections.Generic.List[string]
                $createdFiles = New-Object System.Collections.Generic.List[string]
                $replacedDirRel = if ($Channel -eq "release") { "bin\shader-replace" } else { "scripts\profile" }
                $hadReplacedDir = $false

                # Build ordered install file list with core exe FIRST so a locked exe aborts cleanly before any writes
                $allExtracted = @(Get-ChildItem -LiteralPath $extractDir -Recurse -File | ForEach-Object {
                    Assert-SafePathNoReparse $_.FullName
                    $_.FullName.Substring($extractDir.Length + 1)
                } | Where-Object { $protectedFiles -notcontains $_ })
                $orderedRels = New-Object System.Collections.Generic.List[string]
                if ($allExtracted -contains $expectedBinRel) { $orderedRels.Add($expectedBinRel) }
                foreach ($r in $allExtracted) {
                    if ($r -ne $expectedBinRel) { $orderedRels.Add($r) }
                }

                # Back up existing replaced directory & files before touching anything
                $targetSubDir = Join-Path $rootDir $replacedDirRel
                if ((Test-Path -LiteralPath (Join-Path $extractDir $replacedDirRel) -PathType Container) -and (Test-Path -LiteralPath $targetSubDir -PathType Container)) {
                    Assert-SafePathNoReparse $targetSubDir
                    $bakSub = Join-Path $rollbackDir $replacedDirRel
                    New-Item -ItemType Directory -Path (Split-Path -Parent $bakSub) -Force | Out-Null
                    Copy-Item -LiteralPath $targetSubDir -Destination $bakSub -Recurse -Force
                    $hadReplacedDir = $true
                }
                foreach ($rel in $orderedRels) {
                    $dst = Join-Path $rootDir $rel
                    Assert-SafePathNoReparse $dst
                    if (Test-Path -LiteralPath $dst -PathType Leaf) {
                        $bak = Join-Path $rollbackDir $rel
                        $bakParent = Split-Path -Parent $bak
                        if (-not (Test-Path -LiteralPath $bakParent -PathType Container)) {
                            New-Item -ItemType Directory -Path $bakParent -Force | Out-Null
                        }
                        Copy-Item -LiteralPath $dst -Destination $bak -Force
                        $backedUpFiles.Add($rel)
                    }
                }

                $copiedCount = 0
                try {
                    # Swap core binary FIRST; if locked, throws cleanly before any subdir deletion
                    $firstRel = $orderedRels[0]
                    if ($firstRel -eq $expectedBinRel) {
                        $dstBin = Join-Path $rootDir $firstRel
                        $dstBinParent = Split-Path -Parent $dstBin
                        if (-not (Test-Path -LiteralPath $dstBinParent -PathType Container)) {
                            New-Item -ItemType Directory -Path $dstBinParent -Force | Out-Null
                        }
                        $existedBin = Test-Path -LiteralPath $dstBin -PathType Leaf
                        Copy-Item -LiteralPath (Join-Path $extractDir $firstRel) -Destination $dstBin -Force
                        if (-not $existedBin) { $createdFiles.Add($firstRel) }
                        $copiedCount++
                    }

                    # Clean channel-owned replaceable subdir now that binary swap succeeded
                    if ($hadReplacedDir -and (Test-Path -LiteralPath $targetSubDir -PathType Container)) {
                        Remove-Item -LiteralPath $targetSubDir -Recurse -Force
                    }

                    foreach ($rel in $orderedRels) {
                        if ($rel -eq $expectedBinRel) { continue }
                        $dst = Join-Path $rootDir $rel
                        $dstParent = Split-Path -Parent $dst
                        if (-not (Test-Path -LiteralPath $dstParent -PathType Container)) {
                            New-Item -ItemType Directory -Path $dstParent -Force | Out-Null
                        }
                        $existed = Test-Path -LiteralPath $dst -PathType Leaf
                        Copy-Item -LiteralPath (Join-Path $extractDir $rel) -Destination $dst -Force
                        if (-not $existed) { $createdFiles.Add($rel) }
                        $copiedCount++
                    }
                } catch {
                    Write-Log "  [ROLLBACK] Install error detected; restoring previous build cleanly..." Yellow
                    foreach ($rel in $createdFiles) {
                        $p = Join-Path $rootDir $rel
                        if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
                    }
                    if ($hadReplacedDir) {
                        if (Test-Path -LiteralPath $targetSubDir) { Remove-Item -LiteralPath $targetSubDir -Recurse -Force -ErrorAction SilentlyContinue }
                        $bakSub = Join-Path $rollbackDir $replacedDirRel
                        if (Test-Path -LiteralPath $bakSub -PathType Container) {
                            Copy-Item -LiteralPath $bakSub -Destination $targetSubDir -Recurse -Force -ErrorAction SilentlyContinue
                        }
                    }
                    foreach ($rel in $backedUpFiles) {
                        $bak = Join-Path $rollbackDir $rel
                        $dst = Join-Path $rootDir $rel
                        if (Test-Path -LiteralPath $bak -PathType Leaf) {
                            Copy-Item -LiteralPath $bak -Destination $dst -Force -ErrorAction SilentlyContinue
                        }
                    }
                    throw "Install aborted and rolled back cleanly: $($_.Exception.Message)"
                }

                # Ensure standard portable folders exist
                New-Item -ItemType Directory -Path (Join-Path $rootDir "data"), (Join-Path $rootDir "cache"), (Join-Path $rootDir "logs"), (Join-Path $rootDir "mods") -Force | Out-Null

                # Record exact installed metadata (+ binary SHA-256 for verified UAC AdminRun + previousRelease for 1-click Rollback!)
                $installed = Load-InstalledBuilds
                $symbolsEntry = if ($Channel -eq "diag") { $mf.assets.symbolsDiag } else { $mf.assets.symbolsRelease }
                $installedBinPath = Join-Path $rootDir $expectedBinRel
                $exeSha = ""
                if (Test-Path -LiteralPath $installedBinPath -PathType Leaf) {
                    try { $exeSha = (Get-FileHash -LiteralPath $installedBinPath -Algorithm SHA256).Hash.ToLowerInvariant() } catch {}
                }
                $rec = [PSCustomObject]@{
                    tag         = $actualTag
                    version     = if ($mf.version) { [string]$mf.version } else { $actualTag }
                    commit      = [string]$mf.commit
                    branch      = [string]$mf.branch
                    installedAt = (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz")
                    sha256      = [string]$asset.sha256
                    exeSha256   = $exeSha
                    pdbGuid     = if ($asset.pdbGuid) { [string]$asset.pdbGuid } else { "" }
                    symbolsFile = if ($symbolsEntry -and $symbolsEntry.file) { [string]$symbolsEntry.file } else { "" }
                    source      = $mfRes.source
                    localDir    = if ($mfRes.localDir) { [string]$mfRes.localDir } else { "" }
                    notes       = if ($mf.notes) { [string]$mf.notes } else { "" }
                }
                if ($Channel -eq "diag") {
                    if ($installed.diag -and $installed.diag.tag -and $installed.diag.tag -ne $actualTag) {
                        $installed.previousDiag = $installed.diag
                    }
                    $installed.diag = $rec
                } else {
                    if ($installed.release -and $installed.release.tag -and $installed.release.tag -ne $actualTag) {
                        $installed.previousRelease = $installed.release
                    }
                    $installed.release = $rec
                }
                Save-InstalledBuilds $installed

                Write-Log "" Gray
                Write-Log ("  [OK] Installed [$($Channel.ToUpper())] $actualTag (commit $($mf.commit), $copiedCount files)!") Green
                if ($Channel -eq "diag") {
                    Write-Log "       Diagnostic exe: bin\larp-diag.exe (shares all SDK DLLs & shader cache with Normal)." Gray
                    Write-Log "       Remember: Diagnostic builds have ~35-45% CPU overhead (debugging only)." Yellow
                }

                if ($Json) {
                    Write-Output ([PSCustomObject]@{ ok = $true; channel = $Channel; tag = $actualTag; commit = [string]$mf.commit; files = $copiedCount } | ConvertTo-Json -Depth 4)
                }
            } finally {
                if (Test-Path -LiteralPath $tempRoot) {
                    Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
            if (-not $Json -and -not $NoPause) { Start-Sleep -Milliseconds 900 }
            exit 0
        }

        "remove-diag" {
            if (Test-LarpRunning "larp-diag.exe") {
                throw "Diagnostic build (larp-diag.exe) is currently running. Close it first."
            }
            foreach ($rel in @("bin\larp-diag.exe", "bin\diag-version.txt", "Collect-Perf-Trace.cmd", "PROFILING-FOR-TESTERS.md")) {
                $p = Join-Path $rootDir $rel
                if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
            }
            $profDir = Join-Path $rootDir "scripts\profile"
            if (Test-Path -LiteralPath $profDir -PathType Container) {
                Remove-Item -LiteralPath $profDir -Recurse -Force
            }
            $installed = Load-InstalledBuilds
            $installed.diag = $null
            Save-InstalledBuilds $installed
            Write-Log "  [OK] Diagnostic package removed. Normal build & SDK DLLs untouched." Green
            if ($Json) { Write-Output '{"ok":true}' }
            exit 0
        }

        "check-game-update" {
            $gInfo = Check-GameUpdateInfo
            if ($Json) {
                Write-Output ($gInfo | ConvertTo-Json -Depth 5)
            } else {
                Write-Host ("Installed Game   : " + $(if (-not $gInfo.hasNormal) { "(not installed)" } elseif ($gInfo.currentTag) { $gInfo.currentTag } else { "(local)" }))
                Write-Host ("Latest Release   : " + $(if ($gInfo.latestTag) { $gInfo.latestTag } else { "(unavailable)" }))
                Write-Host ("Update Available : " + $gInfo.updateAvailable)
                if ($gInfo.error) { Write-Host ("Note             : " + $gInfo.error) -ForegroundColor Yellow }
            }
            exit 0
        }

        "check-launcher-update" {
            $info = Check-LauncherUpdateInfo
            if ($Json) {
                Write-Output ($info | ConvertTo-Json -Depth 5)
            } else {
                Write-Host ("Current Launcher : v" + $info.currentVersion)
                Write-Host ("Latest Launcher  : " + $(if ($info.latestVersion) { "v" + $info.latestVersion } else { "(unavailable)" }))
                Write-Host ("Update Available : " + $info.updateAvailable)
                if ($info.error) { Write-Host ("Note             : " + $info.error) -ForegroundColor Yellow }
            }
            exit 0
        }

        "update-launcher" {
            $info = Check-LauncherUpdateInfo
            if (-not $info.updateAvailable -and -not $Force) {
                if ($info.error) { throw $info.error }
                Write-Log ("Launcher is already up to date (v$($info.currentVersion)).") Green
                if ($Json) { Write-Output ([PSCustomObject]@{ ok = $true; updated = $false; version = $info.currentVersion } | ConvertTo-Json) }
                exit 0
            }
            if ([string]::IsNullOrWhiteSpace($info.downloadUrl)) {
                throw "No launcher update download URL available. $($info.error)"
            }

            $tempRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-launcher-upd-" + [Guid]::NewGuid().ToString("N"))
            New-Item -ItemType Directory -Path $tempRoot -Force | Out-Null
            $dlLeaf = ""
            if ($info.PSObject.Properties['file'] -and -not [string]::IsNullOrWhiteSpace($info.file)) {
                $dlLeaf = [System.IO.Path]::GetFileName([string]$info.file)
            }
            if ([string]::IsNullOrWhiteSpace($dlLeaf) -or -not $dlLeaf.EndsWith(".zip", [System.StringComparison]::OrdinalIgnoreCase)) {
                $dlLeaf = "ButterCream-Launcher.zip"
            }
            $zipFile = Join-Path $tempRoot $dlLeaf
            if ($info.source -eq "local") {
                if (-not (Test-Path -LiteralPath $info.localZipPath -PathType Leaf)) {
                    throw "Missing local launcher zip: $($info.localZipPath)"
                }
                Copy-Item -LiteralPath $info.localZipPath -Destination $zipFile -Force
            } else {
                $expHash = if ($info.sha256) { [string]$info.sha256 } else { "" }
                Invoke-DownloadFile -Url $info.downloadUrl -DestPath $zipFile -Label ("ButterCream Launcher v$($info.latestVersion)") -ExpectedSha256 $expHash
            }

            if (-not [string]::IsNullOrWhiteSpace($info.sha256)) {
                $actualHash = (Get-FileHash -LiteralPath $zipFile -Algorithm SHA256).Hash.ToLowerInvariant()
                $expectedHash = ([string]$info.sha256).Trim().ToLowerInvariant()
                if ($actualHash -ne $expectedHash) {
                    throw "Launcher update SHA-256 mismatch! Expected $expectedHash, got $actualHash."
                }
            }

            $stageDir = Join-Path $tempRoot "stage"
            [System.IO.Compression.ZipFile]::ExtractToDirectory($zipFile, $stageDir)
            if (-not (Test-Path -LiteralPath (Join-Path $stageDir "bin\launcher.ps1") -PathType Leaf)) {
                throw "Downloaded launcher zip is missing bin\launcher.ps1."
            }

            # Copy updater script into temp so no script in $rootDir is held open during overwrite
            $srcApply = Join-Path $stageDir "bin\apply-launcher-update.ps1"
            if (-not (Test-Path -LiteralPath $srcApply -PathType Leaf)) {
                $srcApply = Join-Path $binDir "apply-launcher-update.ps1"
            }
            $tempApply = Join-Path $tempRoot "apply.ps1"
            Copy-Item -LiteralPath $srcApply -Destination $tempApply -Force

            $applyArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $tempApply, "-InstallDir", $rootDir, "-StageDir", $stageDir, "-WaitPid", "$WaitPid")
            if ($Relaunch) { $applyArgs += "-Relaunch" }

            if ($WaitPid -gt 0) {
                # Build an explicitly quoted argument string so Start-Process never splits spaces in %TEMP% or $rootDir
                $applyArgLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -InstallDir "{1}" -StageDir "{2}" -WaitPid {3}' -f $tempApply, $rootDir, $stageDir, $WaitPid
                if ($Relaunch) { $applyArgLine += " -Relaunch" }
                $conhostExe = Join-Path $env:SystemRoot "System32\conhost.exe"
                if (Test-Path -LiteralPath $conhostExe -PathType Leaf) {
                    Start-Process -FilePath $conhostExe -ArgumentList ("--headless powershell.exe " + $applyArgLine) -WorkingDirectory $tempRoot
                } else {
                    Start-Process -FilePath "powershell.exe" -ArgumentList $applyArgLine -WorkingDirectory $tempRoot -WindowStyle Hidden
                }
                Write-Log ("Launcher self-update staged (v$($info.currentVersion) -> v$($info.latestVersion)). Restarting...") Green
            } else {
                & powershell.exe @applyArgs
                if ($LASTEXITCODE -ne 0) { throw "apply-launcher-update failed with exit code $LASTEXITCODE" }
                Remove-Item -LiteralPath $tempRoot -Recurse -Force -ErrorAction SilentlyContinue
                Write-Log ("Launcher updated cleanly (v$($info.currentVersion) -> v$($info.latestVersion))!") Green
            }

            if ($Json) {
                Write-Output ([PSCustomObject]@{ ok = $true; updated = $true; fromVersion = $info.currentVersion; toVersion = $info.latestVersion } | ConvertTo-Json)
            }
            exit 0
        }
    }
} catch {
    $msg = $_.Exception.Message
    if ($Json) {
        Write-Output ([PSCustomObject]@{ ok = $false; error = $msg } | ConvertTo-Json -Depth 4)
    } else {
        Write-Host ""
        Write-Host "[ERROR] $msg" -ForegroundColor Red
        if (-not $NoPause) { Read-Host "Press Enter to close" }
    }
    exit 1
}
