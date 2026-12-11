[CmdletBinding()]
param(
    [string[]]$Packs = @("auto"),
    [switch]$Force,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
Add-Type -AssemblyName System.IO.Compression.FileSystem

$binDir = $PSScriptRoot
$d3d12Dir = Join-Path $binDir "D3D12"
$dlssDir = Join-Path $binDir "dlss"
$fsrDir = Join-Path $binDir "fsr"
New-Item -ItemType Directory -Path $d3d12Dir, $dlssDir, $fsrDir -Force | Out-Null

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

function Invoke-StreamDownload([string]$Url, [string]$DestPath, [string]$Label, [string]$ExpectedMagic) {
    $partPath = $DestPath + ".part"
    if (Test-Path -LiteralPath $partPath) { Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue }

    Write-Host ("  -> Downloading {0}" -f $Label) -ForegroundColor Cyan
    Write-Host ("     Source: {0}" -f $Url) -ForegroundColor DarkGray

    $req = [System.Net.HttpWebRequest]::Create($Url)
    $req.Method = "GET"
    $req.UserAgent = "ButterCreme-FullNative-Launcher/1.0"
    $req.AllowAutoRedirect = $true
    $req.Timeout = 30000
    $req.ReadWriteTimeout = 60000

    $resp = $null
    $inStream = $null
    $outStream = $null
    try {
        $resp = $req.GetResponse()
        $totalBytes = $resp.ContentLength
        $inStream = $resp.GetResponseStream()
        $outStream = [System.IO.File]::Create($partPath)

        $buf = New-Object byte[] 131072
        [long]$received = 0
        $lastReport = [Environment]::TickCount

        while ($true) {
            $n = $inStream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $outStream.Write($buf, 0, $n)
            $received += $n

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

        $finalMb = [math]::Round($received / 1MB, 2)
        Write-Host ("`r     Downloaded: {0:N2} MB (100%)          " -f $finalMb) -ForegroundColor Green

        if ($ExpectedMagic -and -not (Test-FileMagic $partPath $ExpectedMagic)) {
            throw "Downloaded file failed integrity header check (expected '$ExpectedMagic') from $Url"
        }

        if (Test-Path -LiteralPath $DestPath) { Remove-Item -LiteralPath $DestPath -Force }
        Move-Item -LiteralPath $partPath -Destination $DestPath -Force
    } catch {
        if ($outStream) { $outStream.Dispose(); $outStream = $null }
        if (Test-Path -LiteralPath $partPath) { Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue }
        throw
    } finally {
        if ($outStream) { $outStream.Dispose() }
        if ($inStream) { $inStream.Dispose() }
        if ($resp) { $resp.Close() }
    }
}

function Extract-ZipEntries([string]$ZipPath, [hashtable]$FileMap) {
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        foreach ($entry in $zip.Entries) {
            $norm = $entry.FullName.Replace('\', '/')
            foreach ($suffix in $FileMap.Keys) {
                if ($norm.EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) {
                    $dst = $FileMap[$suffix]
                    $parent = Split-Path -Parent $dst
                    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
                        New-Item -ItemType Directory -Path $parent -Force | Out-Null
                    }
                    $tmpDst = $dst + ".extract"
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $tmpDst, $true)
                    if (Test-Path -LiteralPath $dst) { Remove-Item -LiteralPath $dst -Force }
                    Move-Item -LiteralPath $tmpDst -Destination $dst -Force
                    $szMb = [math]::Round((Get-Item -LiteralPath $dst).Length / 1MB, 2)
                    Write-Host ("     Extracted -> {0} ({1:N2} MB)" -f $dst, $szMb) -ForegroundColor Green
                }
            }
        }
    } finally {
        $zip.Dispose()
    }
}

function Get-LatestDxcZipUrl {
    $fallback = "https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.10.2611/dxc_2026_11_26.zip"
    try {
        $ua = @{ "User-Agent" = "ButterCreme-FullNative-Launcher/1.0" }
        $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/microsoft/DirectXShaderCompiler/releases/latest" -Headers $ua -TimeoutSec 10
        $asset = $rel.assets | Where-Object { $_.name -match '^dxc_.*\.zip$' } | Select-Object -First 1
        if ($asset -and $asset.browser_download_url) {
            return $asset.browser_download_url
        }
    } catch {
        # Fallback cleanly if GitHub API is rate-limited
    }
    return $fallback
}

# Expand comma-separated or shortcut pack arguments
$requested = New-Object System.Collections.Generic.List[string]
foreach ($p in $Packs) {
    foreach ($tok in ($p -split ',')) {
        $t = $tok.Trim().ToLowerInvariant()
        if ($t) { $requested.Add($t) }
    }
}

$resolved = New-Object System.Collections.Generic.List[string]
if ($requested.Contains("all")) {
    foreach ($x in @("d3d12", "dxc", "dlss", "fsr")) { $resolved.Add($x) }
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
        if ($x -in @("d3d12", "dxc", "dlss", "fsr") -and -not $resolved.Contains($x)) {
            $resolved.Add($x)
        }
    }
}

try { $Host.UI.RawUI.WindowTitle = "ButterCreme FullNative - Official Runtime DLL Downloader" } catch {}

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "  ButterCreme FullNative - Official Public Runtime DLL Downloader" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host ("  Target bin\ : " + $binDir)
Write-Host ("  Packs       : " + ($resolved -join ", "))
Write-Host ""

$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-dlls-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

$errors = New-Object System.Collections.Generic.List[string]
try {
    foreach ($pack in $resolved) {
        switch ($pack) {
            "d3d12" {
                $coreOut = Join-Path $d3d12Dir "D3D12Core.dll"
                if (-not $Force -and (Test-FileMagic $coreOut "MZ")) {
                    Write-Host "[SKIP] D3D12 Agility SDK already present." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[1] Microsoft D3D12 Agility SDK 1.620.2 (Official NuGet.org)" -ForegroundColor Yellow
                try {
                    $nupkg = Join-Path $tempDir "microsoft.direct3d.d3d12.1.620.2.nupkg"
                    Invoke-StreamDownload `
                        -Url "https://api.nuget.org/v3-flatcontainer/microsoft.direct3d.d3d12/1.620.2/microsoft.direct3d.d3d12.1.620.2.nupkg" `
                        -DestPath $nupkg `
                        -Label "Microsoft.Direct3D.D3D12 1.620.2 (.nupkg)" `
                        -ExpectedMagic "PK"
                    Extract-ZipEntries -ZipPath $nupkg -FileMap @{
                        "build/native/bin/x64/D3D12Core.dll"      = (Join-Path $d3d12Dir "D3D12Core.dll")
                        "build/native/bin/x64/d3d12SDKLayers.dll" = (Join-Path $d3d12Dir "d3d12SDKLayers.dll")
                        "LICENSE.txt"                             = (Join-Path $d3d12Dir "microsoft-d3d12-license.txt")
                    }
                    if (-not (Test-FileMagic $coreOut "MZ")) {
                        throw "D3D12Core.dll was not extracted cleanly."
                    }
                } catch {
                    $errors.Add("D3D12 Agility SDK: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "dxc" {
                $dxcOut = Join-Path $binDir "dxcompiler.dll"
                if (-not $Force -and (Test-FileMagic $dxcOut "MZ")) {
                    Write-Host "[SKIP] DXC Shader Optimizer (dxcompiler.dll) already present." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[2] Microsoft DirectX Shader Compiler (Official GitHub Releases)" -ForegroundColor Yellow
                try {
                    $dxcUrl = Get-LatestDxcZipUrl
                    $dxcZip = Join-Path $tempDir "dxc.zip"
                    Invoke-StreamDownload `
                        -Url $dxcUrl `
                        -DestPath $dxcZip `
                        -Label "DirectXShaderCompiler (x64 dxcompiler.dll + dxil.dll)" `
                        -ExpectedMagic "PK"
                    Extract-ZipEntries -ZipPath $dxcZip -FileMap @{
                        "bin/x64/dxcompiler.dll" = (Join-Path $binDir "dxcompiler.dll")
                        "bin/x64/dxil.dll"       = (Join-Path $binDir "dxil.dll")
                    }
                    if (-not (Test-FileMagic $dxcOut "MZ")) {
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
                if (-not $Force -and (Test-FileMagic $dlssOut "MZ") -and (Test-FileMagic $dlssgOut "MZ")) {
                    Write-Host "[SKIP] NVIDIA DLSS & Frame Gen already present." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[3] NVIDIA DLSS Super Resolution & Frame Generation (Official NVIDIA/DLSS GitHub)" -ForegroundColor Yellow
                try {
                    if ($Force -or -not (Test-FileMagic $dlssOut "MZ")) {
                        Invoke-StreamDownload `
                            -Url "https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/nvngx_dlss.dll" `
                            -DestPath $dlssOut `
                            -Label "nvngx_dlss.dll (DLSS Super Resolution)" `
                            -ExpectedMagic "MZ"
                    }
                    if ($Force -or -not (Test-FileMagic $dlssgOut "MZ")) {
                        Invoke-StreamDownload `
                            -Url "https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/nvngx_dlssg.dll" `
                            -DestPath $dlssgOut `
                            -Label "nvngx_dlssg.dll (DLSS Frame Generation)" `
                            -ExpectedMagic "MZ"
                    }
                } catch {
                    $errors.Add("NVIDIA DLSS: $($_.Exception.Message)")
                    Write-Host ("  [ERROR] " + $_.Exception.Message) -ForegroundColor Red
                }
                Write-Host ""
            }

            "fsr" {
                $fsrLoader = Join-Path $fsrDir "amd_fidelityfx_loader_dx12.dll"
                $fsrUp = Join-Path $fsrDir "amd_fidelityfx_upscaler_dx12.dll"
                $fsrFg = Join-Path $fsrDir "amd_fidelityfx_framegeneration_dx12.dll"
                if (-not $Force -and (Test-FileMagic $fsrLoader "MZ") -and (Test-FileMagic $fsrUp "MZ") -and (Test-FileMagic $fsrFg "MZ")) {
                    Write-Host "[SKIP] AMD FidelityFX FSR 3.1/4 already present." -ForegroundColor DarkGray
                    continue
                }
                Write-Host "[4] AMD FidelityFX SDK Signed DX12 DLLs (Official GPUOpen GitHub)" -ForegroundColor Yellow
                try {
                    $base = "https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/raw/main/Kits/FidelityFX/signedbin/"
                    foreach ($item in @(
                        @{ Name = "amd_fidelityfx_loader_dx12.dll"; Path = $fsrLoader },
                        @{ Name = "amd_fidelityfx_upscaler_dx12.dll"; Path = $fsrUp },
                        @{ Name = "amd_fidelityfx_framegeneration_dx12.dll"; Path = $fsrFg }
                    )) {
                        if ($Force -or -not (Test-FileMagic $item.Path "MZ")) {
                            Invoke-StreamDownload `
                                -Url ($base + $item.Name) `
                                -DestPath $item.Path `
                                -Label $item.Name `
                                -ExpectedMagic "MZ"
                        }
                    }
                } catch {
                    $errors.Add("AMD FidelityFX FSR: $($_.Exception.Message)")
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
