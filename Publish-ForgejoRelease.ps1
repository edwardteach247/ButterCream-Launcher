<#
.SYNOPSIS
    Publishes a release and attaches release assets to a Forgejo / Gitea repository
    (e.g. https://git.gtahub.st/edwearteach247/ButterCream or ButterCream_Launcher).

.DESCRIPTION
    Authenticates without ever printing or storing credentials:
      1. Uses $env:FORGEJO_TOKEN / $env:GTAHUB_TOKEN if set, else
      2. Queries 'git credential fill' for the target HTTPS host (reusing Git Credential Manager).
    Uploads assets via streaming .NET HttpClient multipart/form-data so 100+ MB game zips
    stream cleanly in PowerShell 5.1 with zero memory spikes.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$RepoUrl,

    [Parameter(Mandatory = $true)]
    [string]$Tag,

    [string]$Title = "",
    [string]$NotesFile = "",
    [string]$Notes = "",
    [string[]]$AssetPaths = @(),
    [switch]$Prerelease,
    [switch]$UpdateExisting,
    [switch]$VerifyLatestDownload,
    [string]$TokenEnvVar = "",
    [switch]$DryRun,
    [switch]$Json
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.Net.Http

function Write-FLog([string]$Msg, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    if (-not $Json) {
        Write-Host $Msg -ForegroundColor $Color
    }
}

function Parse-ForgejoRepoUrl([string]$RawUrl) {
    $clean = $RawUrl.Trim().TrimEnd('/')
    if ($clean -match '\.git$') {
        $clean = $clean.Substring(0, $clean.Length - 4)
    }
    if ($clean -notmatch '^(https?)://([^/]+)/([^/\s]+/[^/\s]+)$') {
        throw "Invalid Forgejo/Gitea RepoUrl '$RawUrl' - expected https://<host>/<owner>/<repo>."
    }
    $scheme = $Matches[1].ToLowerInvariant()
    $hostName = $Matches[2].ToLowerInvariant()
    $slug = $Matches[3]
    $parts = $slug -split '/', 2
    $escSlug = [System.Uri]::EscapeDataString($parts[0]) + "/" + [System.Uri]::EscapeDataString($parts[1])
    return [PSCustomObject]@{
        Scheme  = $scheme
        Host    = $hostName
        Slug    = $slug
        WebBase = "$scheme`://$hostName/$slug"
        ApiBase = "$scheme`://$hostName/api/v1/repos/$escSlug"
    }
}

function Get-ForgejoToken([string]$HostName, [string]$PreferredEnvVar) {
    foreach ($varName in @($PreferredEnvVar, "FORGEJO_TOKEN", "GTAHUB_TOKEN")) {
        if ([string]::IsNullOrWhiteSpace($varName)) { continue }
        $val = [Environment]::GetEnvironmentVariable($varName, "Process")
        if (-not [string]::IsNullOrWhiteSpace($val)) { return $val.Trim() }
    }
    $prevEap = $ErrorActionPreference
    $prevPrompt = $env:GIT_TERMINAL_PROMPT
    $prevGcm = $env:GCM_INTERACTIVE
    $ErrorActionPreference = "Continue"
    try {
        $env:GIT_TERMINAL_PROMPT = "0"
        $env:GCM_INTERACTIVE = "never"
        $query = "protocol=https`nhost=$HostName`n`n"
        $out = @($query | & git credential fill 2>$null)
        foreach ($line in $out) {
            if ($line -match '^password=(.+)$') {
                return $Matches[1].Trim()
            }
        }
    } finally {
        $ErrorActionPreference = $prevEap
        $env:GIT_TERMINAL_PROMPT = $prevPrompt
        $env:GCM_INTERACTIVE = $prevGcm
    }
    return ""
}

function Invoke-ForgejoApiJson(
    [string]$Method,
    [string]$Url,
    [string]$Token,
    $BodyObj = $null,
    [int]$TimeoutSec = 30
) {
    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = $Method
    $req.UserAgent = "ButterCream-ReleasePublisher/1.0"
    $req.Accept = "application/json"
    $req.Timeout = $TimeoutSec * 1000
    $req.ReadWriteTimeout = $TimeoutSec * 1000
    if (-not [string]::IsNullOrWhiteSpace($Token)) {
        $req.Headers["Authorization"] = "token $Token"
    }
    if ($null -ne $BodyObj) {
        $jsonStr = $BodyObj | ConvertTo-Json -Depth 5 -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($jsonStr)
        $req.ContentType = "application/json; charset=utf-8"
        $req.ContentLength = $bytes.Length
        $rs = $req.GetRequestStream()
        try {
            $rs.Write($bytes, 0, $bytes.Length)
        } finally {
            $rs.Dispose()
        }
    }
    try {
        $resp = $req.GetResponse()
        try {
            $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
            try {
                $txt = $sr.ReadToEnd()
                $parsed = if (-not [string]::IsNullOrWhiteSpace($txt)) { $txt | ConvertFrom-Json } else { $null }
                return [PSCustomObject]@{ StatusCode = [int]$resp.StatusCode; Data = $parsed; Raw = $txt; Error = "" }
            } finally { $sr.Dispose() }
        } finally { $resp.Dispose() }
    } catch [System.Net.WebException] {
        $code = 0
        $errBody = ""
        if ($_.Exception.Response) {
            try { $code = [int]$_.Exception.Response.StatusCode } catch {}
            try {
                $sr2 = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream(), [System.Text.Encoding]::UTF8)
                try { $errBody = $sr2.ReadToEnd() } finally { $sr2.Dispose() }
            } catch {}
            try { $_.Exception.Response.Dispose() } catch {}
        }
        return [PSCustomObject]@{ StatusCode = $code; Data = $null; Raw = $errBody; Error = $_.Exception.Message }
    }
}

function Upload-ForgejoAsset(
    [string]$ApiBase,
    [int64]$ReleaseId,
    [string]$FilePath,
    [string]$Token
) {
    $fi = Get-Item -LiteralPath $FilePath -ErrorAction Stop
    $fileName = $fi.Name
    $escName = [System.Uri]::EscapeDataString($fileName)
    $uploadUrl = "$ApiBase/releases/$ReleaseId/assets?name=$escName"

    $handler = New-Object System.Net.Http.HttpClientHandler
    $client = New-Object System.Net.Http.HttpClient($handler)
    $client.Timeout = [TimeSpan]::FromMinutes(15)
    $client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", "ButterCream-ReleasePublisher/1.0") | Out-Null
    $client.DefaultRequestHeaders.TryAddWithoutValidation("Authorization", "token $Token") | Out-Null
    $client.DefaultRequestHeaders.TryAddWithoutValidation("Accept", "application/json") | Out-Null

    $fs = $null
    $mp = $null
    $sc = $null
    $resp = $null
    try {
        $fs = [System.IO.File]::OpenRead($fi.FullName)
        $sc = New-Object System.Net.Http.StreamContent($fs)
        $sc.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream")
        $mp = New-Object System.Net.Http.MultipartFormDataContent
        $mp.Add($sc, "attachment", $fileName)

        $resp = $client.PostAsync($uploadUrl, $mp).GetAwaiter().GetResult()
        $respBody = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $code = [int]$resp.StatusCode
        if ($code -lt 200 -or $code -ge 300) {
            throw "Asset upload failed for '$fileName' (HTTP $code): $respBody"
        }
        $assetObj = if (-not [string]::IsNullOrWhiteSpace($respBody)) { $respBody | ConvertFrom-Json } else { $null }
        return [PSCustomObject]@{
            name                = if ($assetObj -and $assetObj.name) { [string]$assetObj.name } else { $fileName }
            size                = if ($assetObj -and $null -ne $assetObj.size) { [int64]$assetObj.size } else { [int64]$fi.Length }
            browserDownloadUrl  = if ($assetObj -and $assetObj.browser_download_url) { [string]$assetObj.browser_download_url } else { "" }
        }
    } finally {
        if ($resp) { $resp.Dispose() }
        if ($mp) { $mp.Dispose() }
        if ($sc) { $sc.Dispose() }
        if ($fs) { $fs.Dispose() }
        $client.Dispose()
        $handler.Dispose()
    }
}

$ep = Parse-ForgejoRepoUrl $RepoUrl
$resolvedTitle = if ([string]::IsNullOrWhiteSpace($Title)) { $Tag } else { $Title.Trim() }
$bodyText = ""
if (-not [string]::IsNullOrWhiteSpace($NotesFile)) {
    if (-not (Test-Path -LiteralPath $NotesFile -PathType Leaf)) {
        throw "NotesFile not found: $NotesFile"
    }
    $bodyText = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $NotesFile).Path, [System.Text.Encoding]::UTF8)
} elseif (-not [string]::IsNullOrWhiteSpace($Notes)) {
    $bodyText = $Notes
}

$resolvedAssets = New-Object System.Collections.Generic.List[string]
foreach ($ap in $AssetPaths) {
    if ([string]::IsNullOrWhiteSpace($ap)) { continue }
    if (-not (Test-Path -LiteralPath $ap -PathType Leaf)) {
        throw "Release asset not found: $ap"
    }
    $resolvedAssets.Add((Resolve-Path -LiteralPath $ap).Path)
}

if ($DryRun) {
    $dryRes = [PSCustomObject]@{
        ok         = $true
        dryRun     = $true
        host       = $ep.Host
        repo       = $ep.Slug
        tag        = $Tag
        title      = $resolvedTitle
        prerelease = [bool]$Prerelease
        assets     = @($resolvedAssets | ForEach-Object { Split-Path -Leaf $_ })
        releaseUrl = "$($ep.WebBase)/releases/tag/$([System.Uri]::EscapeDataString($Tag))"
    }
    if ($Json) {
        Write-Output ($dryRes | ConvertTo-Json -Depth 4)
    } else {
        Write-FLog ("[DRY-RUN] Forgejo release: $($ep.WebBase) tag=$Tag title='$resolvedTitle' assets=$($dryRes.assets.Count) prerelease=$($Prerelease.IsPresent)") Yellow
        foreach ($an in $dryRes.assets) { Write-FLog ("  - $an") DarkGray }
    }
    exit 0
}

$token = Get-ForgejoToken -HostName $ep.Host -PreferredEnvVar $TokenEnvVar
try {
    if ([string]::IsNullOrWhiteSpace($token)) {
        throw "No Forgejo API token found for '$($ep.Host)'. Sign in via Git Credential Manager or set FORGEJO_TOKEN / GTAHUB_TOKEN."
    }

    $escTag = [System.Uri]::EscapeDataString($Tag)
    $existingRes = Invoke-ForgejoApiJson -Method "GET" -Url "$($ep.ApiBase)/releases/tags/$escTag" -Token $token
    $relObj = $null
    if ($existingRes.StatusCode -eq 200 -and $existingRes.Data) {
        if (-not $UpdateExisting) {
            throw "Forgejo release '$Tag' already exists on $($ep.WebBase). Pass -UpdateExisting to replace matching assets."
        }
        $relObj = $existingRes.Data
        Write-FLog "  Updating existing Forgejo release '$Tag' (id=$($relObj.id)) on $($ep.Host)..." Cyan
        $patchRes = Invoke-ForgejoApiJson -Method "PATCH" -Url "$($ep.ApiBase)/releases/$($relObj.id)" -Token $token -BodyObj @{
            tag_name   = $Tag
            name       = $resolvedTitle
            body       = $bodyText
            draft      = $false
            prerelease = [bool]$Prerelease
        }
        if ($patchRes.StatusCode -ge 200 -and $patchRes.StatusCode -lt 300 -and $patchRes.Data) {
            $relObj = $patchRes.Data
        }
    } elseif ($existingRes.StatusCode -eq 404 -or $existingRes.StatusCode -eq 0) {
        if ($existingRes.StatusCode -eq 0) {
            throw "Could not reach $($ep.Host): $($existingRes.Error)"
        }
        Write-FLog "  Creating Forgejo release '$Tag' on $($ep.WebBase)..." Cyan
        $createRes = Invoke-ForgejoApiJson -Method "POST" -Url "$($ep.ApiBase)/releases" -Token $token -BodyObj @{
            tag_name   = $Tag
            name       = $resolvedTitle
            body       = $bodyText
            draft      = $false
            prerelease = [bool]$Prerelease
        }
        if ($createRes.StatusCode -lt 200 -or $createRes.StatusCode -ge 300 -or -not $createRes.Data) {
            throw "Failed creating Forgejo release '$Tag' (HTTP $($createRes.StatusCode)): $($createRes.Raw) $($createRes.Error)"
        }
        $relObj = $createRes.Data
    } else {
        throw "Unexpected response checking Forgejo release '$Tag' (HTTP $($existingRes.StatusCode)): $($existingRes.Raw) $($existingRes.Error)"
    }

    $relId = [int64]$relObj.id
    $existingAssets = @()
    if ($relObj.assets) { $existingAssets = @($relObj.assets) }

    $uploaded = New-Object System.Collections.Generic.List[object]
    foreach ($assetPath in $resolvedAssets) {
        $leaf = Split-Path -Leaf $assetPath
        $dup = $existingAssets | Where-Object { [string]$_.name -eq $leaf } | Select-Object -First 1
        if ($dup -and $UpdateExisting) {
            $delRes = Invoke-ForgejoApiJson -Method "DELETE" -Url "$($ep.ApiBase)/releases/$relId/assets/$($dup.id)" -Token $token
            if ($delRes.StatusCode -lt 200 -or $delRes.StatusCode -ge 300) {
                throw "Failed removing existing Forgejo asset '$leaf' (HTTP $($delRes.StatusCode)): $($delRes.Raw)"
            }
        }
        $mb = [Math]::Round(((Get-Item -LiteralPath $assetPath).Length / 1MB), 2)
        Write-FLog ("  Uploading mirror asset: {0} ({1:N2} MB)..." -f $leaf, $mb) Gray
        $up = Upload-ForgejoAsset -ApiBase $ep.ApiBase -ReleaseId $relId -FilePath $assetPath -Token $token
        $uploaded.Add($up)
    }

    $releaseUrl = if ($relObj.html_url) { [string]$relObj.html_url } else { "$($ep.WebBase)/releases/tag/$escTag" }
    $latestVerifyOk = $null
    $latestVerifyUrl = ""
    if ($VerifyLatestDownload -and -not $Prerelease -and $resolvedAssets.Count -gt 0) {
        $probeLeaf = ($resolvedAssets | ForEach-Object { Split-Path -Leaf $_ } | Where-Object { $_ -in @("launcher-manifest.json", "manifest.json") } | Select-Object -First 1)
        if (-not $probeLeaf) { $probeLeaf = Split-Path -Leaf $resolvedAssets[0] }
        # Forgejo 17.x serves release assets at /releases/download/<tag>/<file> (not /releases/latest/download/).
        $latestApi = Invoke-ForgejoApiJson -Method "GET" -Url "$($ep.ApiBase)/releases/latest" -Token ""
        if ($latestApi.StatusCode -eq 200 -and $latestApi.Data -and $latestApi.Data.assets) {
            $probeAsset = @($latestApi.Data.assets) | Where-Object { [string]$_.name -eq $probeLeaf } | Select-Object -First 1
            if ($probeAsset -and $probeAsset.browser_download_url) {
                $latestVerifyUrl = [string]$probeAsset.browser_download_url
            }
        }
        if (-not $latestVerifyUrl) {
            $latestVerifyUrl = "$($ep.WebBase)/releases/download/$escTag/$([System.Uri]::EscapeDataString($probeLeaf))"
        }
        try {
            $probeReq = [System.Net.HttpWebRequest]::Create($latestVerifyUrl)
            $probeReq.Method = "GET"
            $probeReq.UserAgent = "ButterCream-ReleasePublisher/1.0"
            $probeReq.Timeout = 12000
            $probeReq.AllowAutoRedirect = $true
            $probeResp = $probeReq.GetResponse()
            try {
                $latestVerifyOk = ([int]$probeResp.StatusCode -eq 200)
            } finally { $probeResp.Dispose() }
        } catch {
            $latestVerifyOk = $false
        }
    }

    $resultProps = [ordered]@{
        ok              = $true
        host            = $ep.Host
        repo            = $ep.Slug
        tag             = $Tag
        releaseId       = $relId
        releaseUrl      = $releaseUrl
        uploadedAssets  = $uploaded.ToArray()
        latestVerifyUrl = $latestVerifyUrl
        latestVerifyOk  = $latestVerifyOk
    }
    $result = New-Object -TypeName PSObject -Property $resultProps
    if ($Json) {
        Write-Output ($result | ConvertTo-Json -Depth 6)
    } else {
        Write-FLog "  [OK] Forgejo mirror published: $releaseUrl ($($uploaded.Count) asset(s))" Green
        if ($null -ne $latestVerifyOk) {
            if ($latestVerifyOk) {
                Write-FLog "  [OK] Verified anonymous download: $latestVerifyUrl" Green
            } else {
                Write-FLog "  [WARN] /releases/latest/download probe did not return 200 ($latestVerifyUrl) — API fallback in launcher handles this." Yellow
            }
        }
    }
    exit 0
} finally {
    $token = $null
}
