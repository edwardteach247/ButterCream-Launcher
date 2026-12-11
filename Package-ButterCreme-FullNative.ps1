[CmdletBinding()]
param(
    [string]$RepoDir = "",
    [string]$OutDir = "",
    [switch]$Build,
    [switch]$Full,
    [switch]$Clean,
    [switch]$Zip,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"

$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$workspaceRoot = $scriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $workspaceRoot "ButterCreme-FullNative") -PathType Container)) {
    $parentDir = Split-Path -Parent $scriptRoot
    if ($parentDir -and (Test-Path -LiteralPath (Join-Path $parentDir "ButterCreme-FullNative") -PathType Container)) {
        $workspaceRoot = $parentDir
    }
}
if ([string]::IsNullOrWhiteSpace($RepoDir)) { $RepoDir = Join-Path $workspaceRoot "ButterCreme-FullNative" }
if ([string]::IsNullOrWhiteSpace($OutDir)) { $OutDir = Join-Path $workspaceRoot "ButterCreme-FullNative-Release" }

function Resolve-FullPath([string]$PathValue) {
    return [System.IO.Path]::GetFullPath($PathValue).TrimEnd('\', '/')
}

function Write-Utf8File([string]$Path, [string]$Content, [switch]$CrLf) {
    $text = $Content
    if ($CrLf) {
        $text = $text -replace "`r`n", "`n"
        $text = $text -replace "`r", "`n"
        $text = $text -replace "`n", "`r`n"
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $text, $utf8NoBom)
}

function Sync-DirectoryReal([string]$Source, [string]$Dest) {
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) {
        return $false
    }
    if (Test-Path -LiteralPath $Dest) {
        Remove-Item -LiteralPath $Dest -Recurse -Force
    }
    New-Item -ItemType Directory -Path $Dest -Force | Out-Null
    $srcResolved = (Get-Item -LiteralPath $Source).FullName
    Copy-Item -Path (Join-Path $srcResolved "*") -Destination $Dest -Recurse -Force
    return $true
}

function Find-WindowsKitDll([string]$DllName, [string]$ReleaseDir) {
    $local = Join-Path $ReleaseDir $DllName
    if (Test-Path -LiteralPath $local -PathType Leaf) {
        return $local
    }
    $kitsRoot = "C:\Program Files (x86)\Windows Kits\10\bin"
    if (Test-Path -LiteralPath $kitsRoot -PathType Container) {
        $candidates = Get-ChildItem -LiteralPath $kitsRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { Join-Path $_.FullName ("x64\" + $DllName) } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
        $first = $candidates | Select-Object -First 1
        if ($first) { return $first }
    }
    $dxcCmd = Get-Command dxc.exe -ErrorAction SilentlyContinue
    if ($dxcCmd) {
        $beside = Join-Path (Split-Path -Parent $dxcCmd.Source) $DllName
        if (Test-Path -LiteralPath $beside -PathType Leaf) {
            return $beside
        }
    }
    return $null
}

function Find-VcRedistCrtDir {
    $roots = @(
        "C:\Program Files\Microsoft Visual Studio",
        "C:\Program Files (x86)\Microsoft Visual Studio"
    )
    $crtDirs = New-Object System.Collections.Generic.List[object]
    foreach ($vsRoot in $roots) {
        if (-not (Test-Path -LiteralPath $vsRoot -PathType Container)) { continue }
        $editions = Get-ChildItem -LiteralPath $vsRoot -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory -ErrorAction SilentlyContinue }
        foreach ($ed in $editions) {
            $msvcRedist = Join-Path $ed.FullName "VC\Redist\MSVC"
            if (-not (Test-Path -LiteralPath $msvcRedist -PathType Container)) { continue }
            $vers = Get-ChildItem -LiteralPath $msvcRedist -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending
            foreach ($ver in $vers) {
                $x64 = Join-Path $ver.FullName "x64"
                if (-not (Test-Path -LiteralPath $x64 -PathType Container)) { continue }
                $crts = Get-ChildItem -LiteralPath $x64 -Directory -Filter "Microsoft.VC*.CRT" -ErrorAction SilentlyContinue |
                    Sort-Object Name -Descending
                foreach ($c in $crts) {
                    if (Test-Path -LiteralPath (Join-Path $c.FullName "vcruntime140.dll") -PathType Leaf) {
                        $crtDirs.Add([PSCustomObject]@{ Ver = $ver.Name; Path = $c.FullName })
                    }
                }
            }
        }
    }
    $best = $crtDirs | Sort-Object Ver -Descending | Select-Object -First 1
    if ($best) { return $best.Path }
    return $null
}

function Get-FileVersionTag([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return "-" }
    try {
        $v = (Get-Item -LiteralPath $Path).VersionInfo.FileVersion
        if ([string]::IsNullOrWhiteSpace($v)) { return "-" }
        return ($v.Trim() -split ' ')[0]
    } catch {
        return "-"
    }
}

$repoFull = Resolve-FullPath $RepoDir
$outFull = Resolve-FullPath $OutDir
$fallbackRepo = Resolve-FullPath (Join-Path $workspaceRoot "ButterCreme")
$modeLabel = if ($Full) { "FULL Offline Bundle (includes D3D12/DXC/DLSS/FSR DLLs)" } else { "SLIM Release (~43 MB; launcher fetches SDK DLLs on demand)" }

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "  ButterCreme FullNative - Release Packager" -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "  Package Mode : $modeLabel"
Write-Host "  Source Repo  : $repoFull"
Write-Host "  Release Dir  : $outFull"
Write-Host ""

if (-not (Test-Path -LiteralPath $repoFull -PathType Container)) {
    throw "ButterCreme-FullNative repo not found: $repoFull"
}

if ($outFull.Equals($repoFull, [System.StringComparison]::OrdinalIgnoreCase) -or
    $outFull.StartsWith($repoFull + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "OutDir ($outFull) must be outside the ButterCreme-FullNative repo ($repoFull) so policy.rs permits data/ and cache/ inside it."
}

$releaseDir = Join-Path $repoFull "target\release"
$fallbackReleaseDir = Join-Path $fallbackRepo "target\release"
$larpExe = Join-Path $releaseDir "larp.exe"

if ($Build -or -not (Test-Path -LiteralPath $larpExe -PathType Leaf)) {
    Write-Host "[1/6] Building ButterCreme-FullNative (full fat-LTO: cargo build --release -p larp)..." -ForegroundColor Cyan
    Push-Location -LiteralPath $repoFull
    try {
        & cargo build --release -p larp
        if ($LASTEXITCODE -ne 0) {
            throw "cargo build --release -p larp failed with exit code $LASTEXITCODE"
        }
    } finally {
        Pop-Location
    }
} else {
    Write-Host "[1/6] Using existing release binary: $larpExe" -ForegroundColor Cyan
    $exeTime = (Get-Item -LiteralPath $larpExe).LastWriteTime
    $newerSrc = @(Get-ChildItem -Path (Join-Path $repoFull "apps"), (Join-Path $repoFull "crates"), (Join-Path $repoFull "shaders") -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -gt $exeTime })
    if ($newerSrc.Count -gt 0) {
        Write-Warning "$($newerSrc.Count) source/shader file(s) are newer than target\release\larp.exe. Re-run with -Build to rebuild before shipping!"
    }
}

if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf)) {
    throw "Missing built executable: $larpExe"
}

$gitCommit = "unknown"
$gitBranch = "fullnative"
$prevEapGit = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    $rev = & git -c safe.directory=* -C $repoFull rev-parse --short HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $rev) { $gitCommit = $rev.Trim() }
    $br = & git -c safe.directory=* -C $repoFull rev-parse --abbrev-ref HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $br) { $gitBranch = $br.Trim() }
} catch {} finally {
    $ErrorActionPreference = $prevEapGit
}

if ($Clean -and (Test-Path -LiteralPath $outFull)) {
    Write-Host "[2/6] Cleaning existing release folder (-Clean)..." -ForegroundColor Yellow
    Remove-Item -LiteralPath $outFull -Recurse -Force
} else {
    Write-Host "[2/6] Preparing release folder layout (preserving data/cache/logs/mods if present)..." -ForegroundColor Cyan
}

$binDir = Join-Path $outFull "bin"
$d3d12Dest = Join-Path $binDir "D3D12"
$dlssDest = Join-Path $binDir "dlss"
$fsrDest = Join-Path $binDir "fsr"
$shaderDest = Join-Path $binDir "shader-replace"
$scriptsDest = Join-Path $outFull "scripts"
$dataDir = Join-Path $outFull "data"
$cacheDir = Join-Path $outFull "cache"
$logsDir = Join-Path $outFull "logs"
$modsDir = Join-Path $outFull "mods"

New-Item -ItemType Directory -Path $outFull, $binDir, $d3d12Dest, $dlssDest, $fsrDest, $scriptsDest, $dataDir, $cacheDir, $logsDir, $modsDir -Force | Out-Null

# Remove any stale machine-specific shortcuts or personal user config so the folder is 100% portable when zipped
foreach ($staleRootFile in @(
    "ButterCreme FullNative Launcher.lnk",
    "Launch-ButterCreme.bat",
    "game-dir.txt",
    "launcher-prefs.json"
)) {
    $sf = Join-Path $outFull $staleRootFile
    if (Test-Path -LiteralPath $sf) { Remove-Item -LiteralPath $sf -Force }
}

# In SLIM mode, clear any previously bundled heavy SDK DLLs so the output stays slim (~43 MB)
if (-not $Full) {
    foreach ($cleanDir in @($d3d12Dest, $dlssDest, $fsrDest, (Join-Path $binDir "zrox"))) {
        if (Test-Path -LiteralPath $cleanDir) {
            Remove-Item -LiteralPath $cleanDir -Recurse -Force
        }
    }
    New-Item -ItemType Directory -Path $d3d12Dest, $dlssDest, $fsrDest -Force | Out-Null
    foreach ($cleanFile in @("dxcompiler.dll", "dxil.dll", "SDL3.dll")) {
        $cf = Join-Path $binDir $cleanFile
        if (Test-Path -LiteralPath $cf) { Remove-Item -LiteralPath $cf -Force }
    }
}

Write-Host "[3/6] Gathering core executable, VC++ x64 CRT, and compiled replacement shaders..." -ForegroundColor Cyan

# 3a. Main executable
Copy-Item -LiteralPath $larpExe -Destination (Join-Path $binDir "larp.exe") -Force

# 3b. Visual C++ x64 App-Local Runtime DLLs (~1.3 MB total - lets larp.exe boot on a fresh Windows PC with zero VC++ Redist install!)
$vcRedistDir = Find-VcRedistCrtDir
$vcRequired = @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll")
$vcExtras = @("msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll", "msvcp140_codecvt_ids.dll", "concrt140.dll")
$vcCopied = New-Object System.Collections.Generic.List[string]
foreach ($dll in ($vcRequired + $vcExtras)) {
    $src = $null
    if ($vcRedistDir) {
        $cand = Join-Path $vcRedistDir $dll
        if (Test-Path -LiteralPath $cand -PathType Leaf) { $src = $cand }
    }
    if (-not $src) {
        $sys = Join-Path $env:SystemRoot ("System32\" + $dll)
        if (Test-Path -LiteralPath $sys -PathType Leaf) { $src = $sys }
    }
    if ($src) {
        Copy-Item -LiteralPath $src -Destination (Join-Path $binDir $dll) -Force
        $vcCopied.Add($dll)
    } elseif ($vcRequired -contains $dll) {
        throw "Missing required Visual C++ runtime DLL: $dll"
    }
}
$vcSourceLabel = if ($vcRedistDir) { $vcRedistDir } else { "$env:SystemRoot\System32" }
Write-Host "  + VC++ x64 CRT    <- $vcSourceLabel ($($vcCopied.Count) DLLs, ~1.3 MB)" -ForegroundColor Gray

# 3c. Compiled replacement shaders (built from this repo's HLSL; ~0.5 MB)
$shaderSrc = Join-Path $repoFull "target\shader-replace"
if (-not (Test-Path -LiteralPath $shaderSrc -PathType Container)) {
    $shaderSrc = Join-Path $releaseDir "shader-replace"
}
if (-not (Sync-DirectoryReal $shaderSrc $shaderDest)) {
    throw "Missing compiled replacement shaders at $shaderSrc (build ButterCreme-FullNative first)."
}
$dxilCount = @(Get-ChildItem -LiteralPath $shaderDest -Recurse -Filter "*.dxil" -File).Count
if ($dxilCount -eq 0) {
    throw "No .dxil replacement shaders found inside $shaderDest"
}
Write-Host "  + shader-replace  <- $shaderSrc ($dxilCount .dxil shaders)" -ForegroundColor Gray

# 3d. Heavy third-party SDK DLLs (only pre-bundled when -Full is passed; otherwise downloaded on demand by launcher)
if ($Full) {
    Write-Host "  (-Full mode: bundling D3D12 Agility SDK, DXC Optimizer, DLSS, and FSR locally...)" -ForegroundColor Yellow

    $d3d12Src = Join-Path $releaseDir "D3D12"
    if (-not (Test-Path -LiteralPath (Join-Path $d3d12Src "D3D12Core.dll") -PathType Leaf)) {
        $d3d12Src = Join-Path $fallbackReleaseDir "D3D12"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $d3d12Src "D3D12Core.dll") -PathType Leaf)) {
        throw "Missing D3D12 Agility SDK (D3D12\D3D12Core.dll)."
    }
    [void](Sync-DirectoryReal $d3d12Src $d3d12Dest)

    $dxcDll = Find-WindowsKitDll "dxcompiler.dll" $releaseDir
    if (-not $dxcDll) {
        throw "Could not find x64 dxcompiler.dll."
    }
    Copy-Item -LiteralPath $dxcDll -Destination (Join-Path $binDir "dxcompiler.dll") -Force
    $dxilDll = Find-WindowsKitDll "dxil.dll" $releaseDir
    if ($dxilDll) {
        Copy-Item -LiteralPath $dxilDll -Destination (Join-Path $binDir "dxil.dll") -Force
    }

    $fsrSrc = Join-Path $releaseDir "fsr"
    if (-not (Test-Path -LiteralPath (Join-Path $fsrSrc "amd_fidelityfx_loader_dx12.dll") -PathType Leaf)) {
        $fsrSrc = Join-Path $fallbackReleaseDir "fsr"
    }
    if (-not (Sync-DirectoryReal $fsrSrc $fsrDest)) {
        throw "Missing AMD FidelityFX (fsr\) DLLs at $fsrSrc"
    }

    if (Test-Path -LiteralPath $dlssDest) { Remove-Item -LiteralPath $dlssDest -Recurse -Force }
    New-Item -ItemType Directory -Path $dlssDest -Force | Out-Null
    foreach ($searchDir in @($releaseDir, (Join-Path $releaseDir "dlss"), $fallbackReleaseDir, (Join-Path $fallbackReleaseDir "dlss"))) {
        if (-not (Test-Path -LiteralPath $searchDir -PathType Container)) { continue }
        foreach ($pattern in @("nvngx_*.dll", "sl.*.dll")) {
            Get-ChildItem -LiteralPath $searchDir -Filter $pattern -File -ErrorAction SilentlyContinue | ForEach-Object {
                $dstFile = Join-Path $dlssDest $_.Name
                if (-not (Test-Path -LiteralPath $dstFile -PathType Leaf)) {
                    Copy-Item -LiteralPath $_.FullName -Destination $dstFile -Force
                }
            }
        }
    }

    $zroxSrc = Join-Path $releaseDir "zrox\zrox_bench.dll"
    if (Test-Path -LiteralPath $zroxSrc -PathType Leaf) {
        $zroxDest = Join-Path $binDir "zrox"
        New-Item -ItemType Directory -Path $zroxDest -Force | Out-Null
        Copy-Item -LiteralPath $zroxSrc -Destination (Join-Path $zroxDest "zrox_bench.dll") -Force
    }
    foreach ($sdlCand in @((Join-Path $releaseDir "SDL3.dll"), (Join-Path $fallbackReleaseDir "SDL3.dll"))) {
        if (Test-Path -LiteralPath $sdlCand -PathType Leaf) {
            Copy-Item -LiteralPath $sdlCand -Destination (Join-Path $binDir "SDL3.dll") -Force
            break
        }
    }
} else {
    Write-Host "  + Slim mode: skipping ~184 MB of third-party SDK DLLs (D3D12, DXC, DLSS, FSR)." -ForegroundColor Green
    Write-Host "    The launcher detects missing DLLs and lets users Check Again or Download from official public sources." -ForegroundColor Gray
}

# 3e. Helper scripts, docs, licenses (sanitized so zero dev-machine paths ever enter the release)
$nvScriptSrc = Join-Path $repoFull "scripts\fix-nvidia-shader-heap.ps1"
if (Test-Path -LiteralPath $nvScriptSrc -PathType Leaf) {
    $nvText = [System.IO.File]::ReadAllText($nvScriptSrc)
    $nvText = [regex]::Replace(
        $nvText,
        'function Find-LarpExe\s*\{[\s\S]*?\r?\n\}',
        @"
function Find-LarpExe {
    `$c = Join-Path `$RepoRoot 'bin\larp.exe'
    if (Test-Path -LiteralPath `$c -PathType Leaf) { return `$c }
    return `$null
}
"@
    )
    Write-Utf8File -Path (Join-Path $scriptsDest "fix-nvidia-shader-heap.ps1") -Content $nvText
}
$fixNvCmdSrc = Join-Path $repoFull "Fix-NvidiaShaderHeap.cmd"
if (Test-Path -LiteralPath $fixNvCmdSrc -PathType Leaf) {
    Copy-Item -LiteralPath $fixNvCmdSrc -Destination (Join-Path $outFull "Fix-NvidiaShaderHeap.cmd") -Force
}
$controlsEx = Join-Path $repoFull "docs\controls.example.ini"
if (Test-Path -LiteralPath $controlsEx -PathType Leaf) {
    Copy-Item -LiteralPath $controlsEx -Destination (Join-Path $outFull "controls.example.ini") -Force
}
foreach ($docFile in @("LICENSE", "NOTICE-ZROX.md")) {
    $srcDoc = Join-Path $repoFull $docFile
    if (Test-Path -LiteralPath $srcDoc -PathType Leaf) {
        Copy-Item -LiteralPath $srcDoc -Destination (Join-Path $outFull $docFile) -Force
    }
}

# ==============================================================================
# [4/6] Generate Launcher Suite + Official Public DLL Downloader
# ==============================================================================
Write-Host "[4/6] Generating Launcher GUI, Preset Runner, and Official Public DLL Downloader..." -ForegroundColor Cyan

$packagedAt = Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"
$modeTag = if ($Full) { "Full" } else { "Slim" }
Write-Utf8File -Path (Join-Path $binDir "version.txt") -Content "$gitCommit|$gitBranch|$packagedAt|$modeTag"

# --- bin\get-dlls.ps1 ---
$getDllsPs1 = @'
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
'@
Write-Utf8File -Path (Join-Path $binDir "get-dlls.ps1") -Content $getDllsPs1

# --- bin\run-game.ps1 ---
$runGamePs1 = @'
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet("maxfps", "seriesx", "maxsettings")]
    [string]$Preset,

    [Parameter(Mandatory = $true)]
    [string]$GameDir,

    [ValidateSet("precompile", "fast")]
    [string]$PipelineMode = "precompile",

    [int]$PerfOverlay = 1,
    [switch]$SetHighPerfGpu,
    [switch]$NoPauseOnError,

    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs
)

$ErrorActionPreference = "Continue"

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$larpExe = Join-Path $binDir "larp.exe"
$cleanGameDir = $GameDir.Trim().Trim('"').TrimEnd('\', '/')
$gameExe = Join-Path $cleanGameDir "game_scarlett_master.exe"

if (-not (Test-Path -LiteralPath $larpExe -PathType Leaf)) {
    Write-Host "[ERROR] Missing executable: $larpExe" -ForegroundColor Red
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 1
}

if (-not (Test-Path -LiteralPath $gameExe -PathType Leaf)) {
    Write-Host "[ERROR] Missing game executable: $gameExe" -ForegroundColor Red
    Write-Host "        Point the launcher to your v1.0.2.1 game files folder containing game_scarlett_master.exe." -ForegroundColor Yellow
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 2
}

$d3d12Core = Join-Path $binDir "D3D12\D3D12Core.dll"
if (-not (Test-Path -LiteralPath $d3d12Core -PathType Leaf)) {
    Write-Host "[ERROR] Missing D3D12 Agility SDK: $d3d12Core" -ForegroundColor Red
    Write-Host "        Use the launcher's 'Download DLLs...' button (or copy D3D12Core.dll into bin\D3D12\)." -ForegroundColor Yellow
    if (-not $NoPauseOnError) { Read-Host "Press Enter to close" }
    exit 1
}

if ($SetHighPerfGpu) {
    try {
        $regPath = "HKCU:\Software\Microsoft\DirectX\UserGpuPreferences"
        if (-not (Test-Path -LiteralPath $regPath)) {
            New-Item -Path $regPath -Force | Out-Null
        }
        $currentVal = (Get-ItemProperty -LiteralPath $regPath -Name $larpExe -ErrorAction SilentlyContinue).$larpExe
        if ($currentVal -ne "GpuPreference=2;") {
            Set-ItemProperty -LiteralPath $regPath -Name $larpExe -Value "GpuPreference=2;" -Type String
        }
    } catch {}
}

$dataDir = Join-Path $rootDir "data"
$cacheDir = Join-Path $rootDir "cache"
$logsDir = Join-Path $rootDir "logs"
$modsDir = Join-Path $rootDir "mods"
New-Item -ItemType Directory -Path $dataDir, $cacheDir, $logsDir, $modsDir -Force | Out-Null

# Clear preset-specific and external path env vars first so dev/other-install env vars never leak in
foreach ($varName in @(
    "LARP_GAME_DIR",
    "LARP_DATA_DIR",
    "LARP_CACHE_DIR",
    "LARP_SHADER_REPLACE",
    "LARP_RESOLUTION",
    "LARP_FRAME_RATE",
    "LARP_UPSCALER",
    "LARP_UPSCALER_SCALE",
    "LARP_RAY_TRACING",
    "LARP_TEXTURE_DETAIL",
    "LARP_REFLEX",
    "LARP_MAX_SETTINGS",
    "LARP_FAST_PLAY",
    "LARP_FAST_PLAY_BASE",
    "LARP_FSR_PATH",
    "LARP_DLSS_PATH",
    "LARP_DXC_DLL",
    "LARP_SDL_PATH",
    "LARP_STREAMLINE_DIR",
    "LARP_DITTOSR_PATH",
    "LARP_BENCH",
    "LARP_ZROX"
)) {
    [Environment]::SetEnvironmentVariable($varName, $null, "Process")
}

# Core portable runtime paths
$env:LARP_GAME_DIR = $cleanGameDir
$env:LARP_DATA_DIR = $dataDir
$env:LARP_CACHE_DIR = $cacheDir
$env:LARP_SHADER_REPLACE = Join-Path $binDir "shader-replace"

$fsrDir = Join-Path $binDir "fsr"
if (Test-Path -LiteralPath (Join-Path $fsrDir "amd_fidelityfx_loader_dx12.dll") -PathType Leaf) {
    $env:LARP_FSR_PATH = $fsrDir
}
$dlssDir = Join-Path $binDir "dlss"
if (Test-Path -LiteralPath (Join-Path $dlssDir "nvngx_dlss.dll") -PathType Leaf) {
    $env:LARP_DLSS_PATH = $dlssDir
}
$dxcPath = Join-Path $binDir "dxcompiler.dll"
if (Test-Path -LiteralPath $dxcPath -PathType Leaf) {
    $env:LARP_DXC_DLL = $dxcPath
}
$env:LARP_PERF_OVERLAY = if ($PerfOverlay -ne 0) { "1" } else { "0" }

$pipelineSummary = "Pre-compile at boot (Recommended)"
if ($PipelineMode -eq "fast") {
    $env:LARP_FAST_PLAY = "1"
    $env:LARP_FAST_PLAY_BASE = "512"
    $pipelineSummary = "Fast Mode (LARP_FAST_PLAY=1, base=512) - faster boot, stutters while compiling"
}

$consoleArg = "series-x"
$presetTitle = ""
$presetSummary = ""

switch ($Preset) {
    "maxfps" {
        $consoleArg = "series-s"
        $env:LARP_RESOLUTION = "1280x720"
        $env:LARP_FRAME_RATE = "144"
        $env:LARP_UPSCALER_SCALE = "0.333"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Max FPS (Series S / 720p Ultra-Performance)"
        $presetSummary = "--console series-s | 1280x720 | scale=0.333 (DLSS/FSR) | 144 FPS cap | Reflex=off"
    }
    "seriesx" {
        $consoleArg = "series-x"
        $presetTitle = "Standard Series X"
        $presetSummary = "--console series-x | Standard Series X console defaults | Auto DLSS / FSR"
    }
    "maxsettings" {
        $consoleArg = "series-x"
        $env:LARP_RESOLUTION = "3840x2160"
        $env:LARP_UPSCALER_SCALE = "0.6667"
        $env:LARP_RAY_TRACING = "full"
        $env:LARP_TEXTURE_DETAIL = "full"
        $env:LARP_MAX_SETTINGS = "1"
        $env:LARP_FRAME_RATE = "144"
        $env:LARP_REFLEX = "off"
        $presetTitle = "Max Settings (1440p Upscaled to 4K / Full RT / Ultra Everything)"
        $presetSummary = "--console series-x | 3840x2160 output (2560x1440 render, scale=0.6667 Quality DLSS/FSR) | RT=full | MaxSettings=1 | 144 FPS cap"
    }
}

$ts = Get-Date -Format "yyyyMMdd-HHmmss"
$logFile = Join-Path $logsDir ("buttercreme-" + $Preset + "-" + $ts + ".log")

try {
    $Host.UI.RawUI.WindowTitle = "ButterCreme FullNative - $presetTitle"
} catch {}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$writer = New-Object System.IO.StreamWriter($logFile, $false, $utf8NoBom)
$writer.AutoFlush = $true

function Write-Both([string]$Line, [ConsoleColor]$Color = [ConsoleColor]::Gray) {
    Write-Host $Line -ForegroundColor $Color
    $writer.WriteLine($Line)
}

Write-Both "======================================================================" Cyan
Write-Both ("  ButterCreme FullNative | " + (Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz")) Cyan
Write-Both "======================================================================" Cyan
Write-Both ("  Preset : " + $presetTitle) White
Write-Both ("  Mode   : " + $presetSummary) Gray
Write-Both ("  Shaders: " + $pipelineSummary) $(if ($PipelineMode -eq "fast") { [ConsoleColor]::Yellow } else { [ConsoleColor]::Gray })
Write-Both ("  Game   : " + $gameExe) Gray
Write-Both ("  Data   : " + $dataDir) Gray
Write-Both ("  Cache  : " + $cacheDir) Gray
Write-Both ("  Log    : " + $logFile) Gray
Write-Both "  Keys   : F9 = Perf Overlay | F10 = Settings Menu | F7 = First Person" Yellow
if ($PipelineMode -eq "fast") {
    Write-Both "  Note   : Fast Mode active - boots faster, but expect stutters as shaders compile in-game." Yellow
} else {
    Write-Both "  Note   : On first launch, wait for the top shader compilation bar to reach 100%." Yellow
}
Write-Both "======================================================================" Cyan
Write-Both "" Gray

$exitCode = 0
try {
    $runArgs = @("run", $gameExe, "--execute", "--console", $consoleArg)
    if ($ExtraArgs) {
        $runArgs += $ExtraArgs
    }

    & $larpExe @runArgs 2>&1 | ForEach-Object {
        $line = if ($null -eq $_) { "" } else { $_.ToString() }
        [Console]::Out.WriteLine($line)
        $writer.WriteLine($line)
    }
    $exitCode = $LASTEXITCODE
} finally {
    $writer.Flush()
    $writer.Dispose()
}

Write-Host ""
Write-Host "Session log saved to: $logFile" -ForegroundColor Cyan

if ($exitCode -ne 0) {
    Write-Host ""
    Write-Host "ButterCreme FullNative exited with code $exitCode." -ForegroundColor Red
    switch ($exitCode) {
        -2005270523 {
            Write-Host "  HINT (0x887A0005 GPU Device Removed):" -ForegroundColor Yellow
            Write-Host "    - NVIDIA GPU: Click 'Fix NVIDIA Shader Heap' in the launcher (or run Fix-NvidiaShaderHeap.cmd as Administrator)." -ForegroundColor Yellow
            Write-Host "    - 8-12 GB VRAM GPU: Try the 'Max FPS' preset or lower Ray Tracing in F10." -ForegroundColor Yellow
        }
        -1073740791 {
            Write-Host "  HINT (WaterTarget / Wrong GPU or Out of VRAM):" -ForegroundColor Yellow
            Write-Host "    - On laptops/iGPU systems, verify Windows Graphics Settings -> High Performance for bin\larp.exe." -ForegroundColor Yellow
            Write-Host "    - Try the 'Max FPS' preset if VRAM is under 12 GB." -ForegroundColor Yellow
        }
        -2147483645 {
            Write-Host "  HINT (Missing Asset / Title Assert):" -ForegroundColor Yellow
            Write-Host "    - Verify '<game_dir>\data\ttdb\graphics\ttdb_graphics.ttpf' exists (34,411,776 bytes)." -ForegroundColor Yellow
        }
    }
    if (-not $NoPauseOnError) {
        Write-Host ""
        Read-Host "Press Enter to close"
    }
}

exit $exitCode
'@
Write-Utf8File -Path (Join-Path $binDir "run-game.ps1") -Content $runGamePs1

# --- bin\launcher.ps1 ---
$launcherPs1 = @'
[CmdletBinding()]
param(
    [ValidateSet("", "maxfps", "seriesx", "maxsettings")]
    [string]$Preset = "",
    [ValidateSet("", "precompile", "fast")]
    [string]$PipelineMode = "",
    [string]$GameDir = "",
    [switch]$Text,
    [switch]$NoLaunch,
    [switch]$SelfTest
)

$ErrorActionPreference = "Stop"

$binDir = $PSScriptRoot
$rootDir = Split-Path -Parent $binDir
$larpExe = Join-Path $binDir "larp.exe"
$runGameScript = Join-Path $binDir "run-game.ps1"
$getDllsScript = Join-Path $binDir "get-dlls.ps1"
$gameDirFile = Join-Path $rootDir "game-dir.txt"
$prefsFile = Join-Path $rootDir "launcher-prefs.json"
$versionFile = Join-Path $binDir "version.txt"

$buildCommit = "FullNative"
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
        preset         = "seriesx"
        pipelineMode   = "precompile"
        perfOverlay    = $true
        setHighPerfGpu = $true
    }
    if (Test-Path -LiteralPath $prefsFile -PathType Leaf) {
        try {
            $parsed = Get-Content -LiteralPath $prefsFile -Raw | ConvertFrom-Json
            if ($parsed.preset -in @("maxfps", "seriesx", "maxsettings")) { $defaults.preset = $parsed.preset }
            if ($parsed.pipelineMode -in @("precompile", "fast")) { $defaults.pipelineMode = $parsed.pipelineMode }
            if ($null -ne $parsed.perfOverlay) { $defaults.perfOverlay = [bool]$parsed.perfOverlay }
            if ($null -ne $parsed.setHighPerfGpu) { $defaults.setHighPerfGpu = [bool]$parsed.setHighPerfGpu }
        } catch {}
    }
    return $defaults
}

function Save-Prefs([string]$SelectedPreset, [string]$SelectedPipelineMode, [bool]$PerfOverlay, [bool]$SetHighPerfGpu) {
    try {
        $obj = [PSCustomObject]@{
            preset         = $SelectedPreset
            pipelineMode   = $SelectedPipelineMode
            perfOverlay    = $PerfOverlay
            setHighPerfGpu = $SetHighPerfGpu
        }
        $json = $obj | ConvertTo-Json -Depth 3
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($prefsFile, $json, $utf8NoBom)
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
        $heapLabel = "Needs Setup (default 512 MiB)"
        if (Test-Path -LiteralPath $larpExe -PathType Leaf) {
            $prevEap = $ErrorActionPreference
            $ErrorActionPreference = "Continue"
            try {
                $outText = ((& $larpExe nv-profile 2>&1) | ForEach-Object { $_.ToString() }) -join "`n"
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

function Invoke-NvidiaHeapFix([int]$TargetMb) {
    $psCmd = "& `"$larpExe`" nv-profile --mb $TargetMb; Write-Host ''; Write-Host 'Updated NVIDIA profile status:'; & `"$larpExe`" nv-profile; Write-Host ''; Start-Sleep -Milliseconds 900"
    try {
        $proc = Start-Process -FilePath "powershell.exe" -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$psCmd`"" -PassThru
        if ($proc) { $proc.WaitForExit() }
        return $true
    } catch {
        return $false
    }
}

function Start-SelectedGame([string]$SelectedPreset, [string]$SelectedPipelineMode, [string]$SelectedGameDir, [bool]$PerfOverlay, [bool]$SetHighPerfGpu) {
    Save-GameDir $SelectedGameDir
    Save-Prefs $SelectedPreset $SelectedPipelineMode $PerfOverlay $SetHighPerfGpu
    if ($NoLaunch) {
        Write-Host "NO-LAUNCH DRY RUN: Preset=$SelectedPreset | PipelineMode=$SelectedPipelineMode | GameDir=$SelectedGameDir | PerfOverlay=$PerfOverlay | HighPerfGpu=$SetHighPerfGpu"
        return
    }
    $argList = @(
        "-NoProfile",
        "-ExecutionPolicy", "Bypass",
        "-File", "`"$runGameScript`"",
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

$form = New-Object System.Windows.Forms.Form
$form.Text = "ButterCreme FullNative Launcher"
$form.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
$form.ClientSize = New-Object System.Drawing.Size(760, 862)
$form.MinimumSize = New-Object System.Drawing.Size(760, 862)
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
$lblTitle.Location = New-Object System.Drawing.Point(24, 10)
$lblTitle.AutoSize = $true
$form.Controls.Add($lblTitle)

$gpuText = $script:gpuInfo.Name
if ($script:gpuInfo.VramGb -gt 0) { $gpuText += (" (" + $script:gpuInfo.VramGb + " GB VRAM)") }
$lblSub = New-Object System.Windows.Forms.Label
$lblSub.UseMnemonic = $false
$lblSub.Text = "Build $buildCommit  |  Slim Portable Release  |  GPU: $gpuText"
$lblSub.Font = $fontSubHdr
$lblSub.ForeColor = $colMuted
$lblSub.Location = New-Object System.Drawing.Point(26, 40)
$lblSub.Size = New-Object System.Drawing.Size(708, 18)
$form.Controls.Add($lblSub)

# ==============================================================================
# SYSTEM READINESS AT A GLANCE (Requirements + ReBAR / Performance Boosts)
# ==============================================================================
$pnlSys = New-Object System.Windows.Forms.Panel
$pnlSys.Location = New-Object System.Drawing.Point(24, 62)
$pnlSys.Size = New-Object System.Drawing.Size(712, 58)
$pnlSys.BackColor = $colCard
$pnlSys.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlSys)

$lblSysReq = New-Object System.Windows.Forms.Label
$lblSysReq.UseMnemonic = $false
$lblSysReq.Location = New-Object System.Drawing.Point(14, 8)
$lblSysReq.Size = New-Object System.Drawing.Size(554, 18)
$lblSysReq.Font = $fontCardTag
$pnlSys.Controls.Add($lblSysReq)

$lblSysPerf = New-Object System.Windows.Forms.Label
$lblSysPerf.UseMnemonic = $false
$lblSysPerf.Location = New-Object System.Drawing.Point(14, 31)
$lblSysPerf.Size = New-Object System.Drawing.Size(554, 18)
$lblSysPerf.Font = $fontSmall
$pnlSys.Controls.Add($lblSysPerf)

$btnSysCheck = New-Object System.Windows.Forms.Button
$btnSysCheck.Text = "System Check..."
$btnSysCheck.Font = $fontBtn
$btnSysCheck.Location = New-Object System.Drawing.Point(578, 13)
$btnSysCheck.Size = New-Object System.Drawing.Size(120, 30)
$btnSysCheck.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnSysCheck.FlatAppearance.BorderColor = $colBorder
$btnSysCheck.BackColor = $colBtnSec
$btnSysCheck.ForeColor = $colText
$btnSysCheck.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlSys.Controls.Add($btnSysCheck)

# ==============================================================================
# STEP 1: Game Files Folder Panel (Required)
# ==============================================================================
$pnlGame = New-Object System.Windows.Forms.Panel
$pnlGame.Location = New-Object System.Drawing.Point(24, 128)
$pnlGame.Size = New-Object System.Drawing.Size(712, 112)
$pnlGame.BackColor = $colCard
$pnlGame.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlGame)

$lblGameHeader = New-Object System.Windows.Forms.Label
$lblGameHeader.UseMnemonic = $false
$lblGameHeader.Text = "STEP 1: POINT TO YOUR GAME FILES FOLDER (REQUIRED)"
$lblGameHeader.Font = $fontSecTitle
$lblGameHeader.ForeColor = $colAccent
$lblGameHeader.Location = New-Object System.Drawing.Point(14, 7)
$lblGameHeader.AutoSize = $true
$pnlGame.Controls.Add($lblGameHeader)

$lblGameHint = New-Object System.Windows.Forms.Label
$lblGameHint.UseMnemonic = $false
$lblGameHint.Text = "Select your unpacked v1.0.2.1 game files containing game_scarlett_master.exe (and data\ttdb\graphics\ttdb_graphics.ttpf). Game files are not included."
$lblGameHint.Font = $fontSmall
$lblGameHint.ForeColor = $colMuted
$lblGameHint.Location = New-Object System.Drawing.Point(14, 26)
$lblGameHint.Size = New-Object System.Drawing.Size(684, 28)
$pnlGame.Controls.Add($lblGameHint)

$txtGameDir = New-Object System.Windows.Forms.TextBox
$txtGameDir.Location = New-Object System.Drawing.Point(14, 57)
$txtGameDir.Size = New-Object System.Drawing.Size(556, 25)
$txtGameDir.Font = $fontBody
$txtGameDir.BackColor = $colInputBg
$txtGameDir.ForeColor = $colText
$txtGameDir.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$txtGameDir.Text = $initialDir
$pnlGame.Controls.Add($txtGameDir)

$btnBrowse = New-Object System.Windows.Forms.Button
$btnBrowse.Text = "Browse Folder..."
$btnBrowse.Font = $fontBtn
$btnBrowse.Location = New-Object System.Drawing.Point(578, 55)
$btnBrowse.Size = New-Object System.Drawing.Size(120, 28)
$btnBrowse.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnBrowse.FlatAppearance.BorderColor = $colAccent
$btnBrowse.BackColor = $colBtnBlue
$btnBrowse.ForeColor = $colText
$btnBrowse.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlGame.Controls.Add($btnBrowse)

$lblGameStatus = New-Object System.Windows.Forms.Label
$lblGameStatus.UseMnemonic = $false
$lblGameStatus.Location = New-Object System.Drawing.Point(14, 87)
$lblGameStatus.Size = New-Object System.Drawing.Size(684, 20)
$lblGameStatus.Font = $fontSmall
$pnlGame.Controls.Add($lblGameStatus)

# ==============================================================================
# STEP 2: Runtime DLLs Card (Slim Release Check + Check Again + Public Download)
# ==============================================================================
$pnlDlls = New-Object System.Windows.Forms.Panel
$pnlDlls.Location = New-Object System.Drawing.Point(24, 248)
$pnlDlls.Size = New-Object System.Drawing.Size(712, 80)
$pnlDlls.BackColor = $colCard
$pnlDlls.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlDlls)

$lblDllHeader = New-Object System.Windows.Forms.Label
$lblDllHeader.UseMnemonic = $false
$lblDllHeader.Text = "STEP 2: RUNTIME DLLs (D3D12 AGILITY SDK, DXC OPTIMIZER, DLSS / FSR)"
$lblDllHeader.Font = $fontSecTitle
$lblDllHeader.ForeColor = $colAccent
$lblDllHeader.Location = New-Object System.Drawing.Point(14, 7)
$lblDllHeader.AutoSize = $true
$pnlDlls.Controls.Add($lblDllHeader)

$lblDllSummary = New-Object System.Windows.Forms.Label
$lblDllSummary.UseMnemonic = $false
$lblDllSummary.Location = New-Object System.Drawing.Point(14, 26)
$lblDllSummary.Size = New-Object System.Drawing.Size(446, 48)
$lblDllSummary.Font = $fontSmall
$pnlDlls.Controls.Add($lblDllSummary)

$btnCheckDlls = New-Object System.Windows.Forms.Button
$btnCheckDlls.Text = "Check Again"
$btnCheckDlls.Font = $fontBtn
$btnCheckDlls.Location = New-Object System.Drawing.Point(468, 39)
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
$btnGetDlls.Location = New-Object System.Drawing.Point(572, 39)
$btnGetDlls.Size = New-Object System.Drawing.Size(126, 30)
$btnGetDlls.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnGetDlls.FlatAppearance.BorderColor = $colAccent
$btnGetDlls.BackColor = $colBtnBlue
$btnGetDlls.ForeColor = $colText
$btnGetDlls.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlDlls.Controls.Add($btnGetDlls)

# ==============================================================================
# STEP 3: Graphics Preset Cards
# ==============================================================================
$lblPresetHeader = New-Object System.Windows.Forms.Label
$lblPresetHeader.UseMnemonic = $false
$lblPresetHeader.Text = "STEP 3: SELECT GRAPHICS PRESET"
$lblPresetHeader.Font = $fontSecTitle
$lblPresetHeader.ForeColor = $colAccent
$lblPresetHeader.Location = New-Object System.Drawing.Point(24, 336)
$lblPresetHeader.AutoSize = $true
$form.Controls.Add($lblPresetHeader)

$presetDefs = @(
    [PSCustomObject]@{
        Id    = "maxfps"
        Title = "Max FPS"
        Tag   = "SERIES S  |  720p ULTRA-PERF (0.333x)  |  144 FPS CAP"
        Desc  = "Lighter Series S RT/GI/shadow budgets at 1280x720 with 0.333x DLSS/FSR upscaling and Reflex off. Built for maximum framerate and lowest GPU load."
    },
    [PSCustomObject]@{
        Id    = "seriesx"
        Title = "Standard Series X"
        Tag   = "SERIES X  |  STANDARD CONSOLE PROFILE  |  AUTO DLSS / FSR"
        Desc  = "Standard Xbox Series X visual profile and default resolution with automatic NVIDIA DLSS or AMD FSR upscaling. Recommended baseline experience."
    },
    [PSCustomObject]@{
        Id    = "maxsettings"
        Title = "Max Settings (1440p Upscaled to 4K)"
        Tag   = "SERIES X  |  2560x1440 -> 3840x2160 4K (0.667x QUALITY)  |  FULL RT & ULTRA"
        Desc  = "Renders internally at 2560x1440 and upscales to 4K (3840x2160) via DLSS/FSR Quality with Full Ray Tracing, Full Textures, and Ultra Everything."
    }
)

$script:selectedPreset = $prefs.preset
$script:selectedPipelineMode = if (-not [string]::IsNullOrWhiteSpace($PipelineMode)) { $PipelineMode } else { $prefs.pipelineMode }
$script:cardMap = @{}

$cardY = 356
foreach ($pDef in $presetDefs) {
    $card = New-Object System.Windows.Forms.Panel
    $card.Location = New-Object System.Drawing.Point(24, $cardY)
    $card.Size = New-Object System.Drawing.Size(712, 77)
    $card.BackColor = $colCard
    $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $card.Cursor = [System.Windows.Forms.Cursors]::Hand
    $card.Tag = $pDef.Id

    $rb = New-Object System.Windows.Forms.RadioButton
    $rb.Location = New-Object System.Drawing.Point(14, 10)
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
    $tLbl.Location = New-Object System.Drawing.Point(40, 6)
    $tLbl.AutoSize = $true
    $tLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tLbl.Tag = $pDef.Id
    $card.Controls.Add($tLbl)

    $tagLbl = New-Object System.Windows.Forms.Label
    $tagLbl.UseMnemonic = $false
    $tagLbl.Text = $pDef.Tag
    $tagLbl.Font = $fontCardTag
    $tagLbl.ForeColor = $colAccent
    $tagLbl.Location = New-Object System.Drawing.Point(40, 27)
    $tagLbl.Size = New-Object System.Drawing.Size(656, 15)
    $tagLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $tagLbl.Tag = $pDef.Id
    $card.Controls.Add($tagLbl)

    $dLbl = New-Object System.Windows.Forms.Label
    $dLbl.UseMnemonic = $false
    $dLbl.Text = $pDef.Desc
    $dLbl.Font = $fontSmall
    $dLbl.ForeColor = $colMuted
    $dLbl.Location = New-Object System.Drawing.Point(40, 44)
    $dLbl.Size = New-Object System.Drawing.Size(656, 30)
    $dLbl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dLbl.Tag = $pDef.Id
    $card.Controls.Add($dLbl)

    $form.Controls.Add($card)
    $script:cardMap[$pDef.Id] = [PSCustomObject]@{ Panel = $card; Radio = $rb; Title = $tLbl; Tag = $tagLbl }
    $cardY += 84
}

# ==============================================================================
# STEP 4: Shader Pipeline Compilation Mode (Pre-compile at boot vs Fast Mode)
# ==============================================================================
$pnlPipe = New-Object System.Windows.Forms.Panel
$pnlPipe.Location = New-Object System.Drawing.Point(24, 616)
$pnlPipe.Size = New-Object System.Drawing.Size(712, 98)
$pnlPipe.BackColor = $colCard
$pnlPipe.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlPipe)

$lblPipeHeader = New-Object System.Windows.Forms.Label
$lblPipeHeader.UseMnemonic = $false
$lblPipeHeader.Text = "STEP 4: SHADER PIPELINE COMPILATION"
$lblPipeHeader.Font = $fontSecTitle
$lblPipeHeader.ForeColor = $colAccent
$lblPipeHeader.Location = New-Object System.Drawing.Point(14, 7)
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
        X     = 360
        Title = "Fast Mode"
        Desc  = "Boots much faster, but will stutter as shaders are compiled in-game."
    }
)
$script:pipeMap = @{}
foreach ($pm in $pipeDefs) {
    $sub = New-Object System.Windows.Forms.Panel
    $sub.Location = New-Object System.Drawing.Point($pm.X, 28)
    $sub.Size = New-Object System.Drawing.Size(338, 61)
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
    $pt.Location = New-Object System.Drawing.Point(32, 6)
    $pt.Size = New-Object System.Drawing.Size(298, 18)
    $pt.Cursor = [System.Windows.Forms.Cursors]::Hand
    $pt.Tag = $pm.Id
    $sub.Controls.Add($pt)

    $pd = New-Object System.Windows.Forms.Label
    $pd.UseMnemonic = $false
    $pd.Text = $pm.Desc
    $pd.Font = $fontSmall
    $pd.ForeColor = $colMuted
    $pd.Location = New-Object System.Drawing.Point(32, 24)
    $pd.Size = New-Object System.Drawing.Size(298, 32)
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
$pnlOpts.Location = New-Object System.Drawing.Point(24, 722)
$pnlOpts.Size = New-Object System.Drawing.Size(712, 64)
$pnlOpts.BackColor = $colCard
$pnlOpts.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
$form.Controls.Add($pnlOpts)

$chkOverlay = New-Object System.Windows.Forms.CheckBox
$chkOverlay.Text = "Show Performance Overlay (F9)"
$chkOverlay.Font = $fontBody
$chkOverlay.ForeColor = $colText
$chkOverlay.Location = New-Object System.Drawing.Point(14, 8)
$chkOverlay.AutoSize = $true
$chkOverlay.Checked = $prefs.perfOverlay
$pnlOpts.Controls.Add($chkOverlay)

$chkHighPerf = New-Object System.Windows.Forms.CheckBox
$chkHighPerf.Text = "Auto-force High-Performance GPU (recommended for laptops)"
$chkHighPerf.Font = $fontBody
$chkHighPerf.ForeColor = $colText
$chkHighPerf.Location = New-Object System.Drawing.Point(260, 8)
$chkHighPerf.AutoSize = $true
$chkHighPerf.Checked = $prefs.setHighPerfGpu
$pnlOpts.Controls.Add($chkHighPerf)

$lblNvStatus = New-Object System.Windows.Forms.Label
$lblNvStatus.UseMnemonic = $false
$lblNvStatus.Location = New-Object System.Drawing.Point(14, 37)
$lblNvStatus.Size = New-Object System.Drawing.Size(340, 20)
$lblNvStatus.Font = $fontSmall
$pnlOpts.Controls.Add($lblNvStatus)

$btnNvFix = New-Object System.Windows.Forms.Button
$btnNvFix.Text = "Fix NVIDIA Shader Heap"
$btnNvFix.Font = $fontSmall
$btnNvFix.Location = New-Object System.Drawing.Point(362, 33)
$btnNvFix.Size = New-Object System.Drawing.Size(166, 25)
$btnNvFix.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
$btnNvFix.Cursor = [System.Windows.Forms.Cursors]::Hand
$pnlOpts.Controls.Add($btnNvFix)

$btnDesktop = New-Object System.Windows.Forms.Button
$btnDesktop.Text = "Desktop Shortcut"
$btnDesktop.Font = $fontSmall
$btnDesktop.Location = New-Object System.Drawing.Point(536, 33)
$btnDesktop.Size = New-Object System.Drawing.Size(162, 25)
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
$lblKeys.Location = New-Object System.Drawing.Point(24, 802)
$lblKeys.Size = New-Object System.Drawing.Size(486, 40)
$form.Controls.Add($lblKeys)

$btnLaunch = New-Object System.Windows.Forms.Button
$btnLaunch.Text = "LAUNCH GAME"
$btnLaunch.Font = $fontLaunch
$btnLaunch.Location = New-Object System.Drawing.Point(520, 798)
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

    Start-SelectedGame -SelectedPreset $script:selectedPreset -SelectedPipelineMode $script:selectedPipelineMode -SelectedGameDir $status.Path -PerfOverlay $chkOverlay.Checked -SetHighPerfGpu $chkHighPerf.Checked
    $form.Close()
})

$form.AcceptButton = $btnLaunch

# Initialize visual state
Update-PresetCards $script:selectedPreset
Update-PipelineCards $script:selectedPipelineMode
Update-NvidiaBadge
Update-SystemBar
$initStatus = Update-GameFolderStatus
$initDlls = Update-DllStatus
$form.Add_Shown({
    if (-not $initStatus.Valid) {
        [void]$btnBrowse.Focus()
    } elseif (-not $initDlls.AllRequiredOk) {
        [void]$btnGetDlls.Focus()
    } else {
        [void]$btnLaunch.Focus()
    }
})

if ($SelfTest) {
    $form.Add_Shown({
        Write-Host "GUI_SELFTEST_OK: Preset=$($script:selectedPreset) PipelineMode=$($script:selectedPipelineMode) DllsReady=$($initDlls.AllRequiredOk) Size=$($form.ClientSize.Width)x$($form.ClientSize.Height)"
        $form.Close()
    })
}

[void]$form.ShowDialog()
$form.Dispose()
'@
Write-Utf8File -Path (Join-Path $binDir "launcher.ps1") -Content $launcherPs1

# --- bin\launcher.bat (CRLF) ---
$launcherBat = @'
@echo off
setlocal EnableExtensions

if "%~1"=="" (
  start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -STA -File "%~dp0launcher.ps1"
  exit /b 0
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0launcher.ps1" %*
exit /b %ERRORLEVEL%
'@
Write-Utf8File -Path (Join-Path $binDir "launcher.bat") -Content $launcherBat -CrLf

# --- Root ButterCreme-FullNative-Launcher.bat (CRLF - 100% portable, zero hardcoded paths!) ---
$rootLaunchBat = @'
@echo off
setlocal EnableExtensions
call "%~dp0bin\launcher.bat" %*
exit /b %ERRORLEVEL%
'@
Write-Utf8File -Path (Join-Path $outFull "ButterCreme-FullNative-Launcher.bat") -Content $rootLaunchBat -CrLf

# ==============================================================================
# [5/6] Generate Fresh-PC Documentation (no machine-specific .lnk files in zip!)
# ==============================================================================
Write-Host "[5/6] Generating README-QUICKSTART.txt and BUILD.txt (100% portable, no hardcoded .lnk paths)..." -ForegroundColor Cyan

$readmeTxt = @"
======================================================================
  ButterCreme FullNative - Slim Fresh-PC Portable Release ($gitCommit)
======================================================================

HOW TO PLAY ON A FRESH WINDOWS 10/11 PC
----------------------------------------------------------------------
1. Extract this folder anywhere on your PC (for example, D:\Games\ButterCreme\)
   and double-click:
     ButterCreme-FullNative-Launcher.bat

   (Tip: Once open, click "Desktop Shortcut" inside the launcher to create
    a desktop icon pointing to YOUR extracted folder on this PC!)

2. STEP 1 - POINT TO YOUR GAME FILES FOLDER (REQUIRED):
   This release does NOT contain the v1.0.2.1 game game files.
   Click "Browse Folder..." and select your unpacked the v1.0.2.1 game folder
   containing:
     - game_scarlett_master.exe
     - .rpf archives (common.rpf, levels.rpf, shaders.rpf, etc.)
     - data\ttdb\graphics\ttdb_graphics.ttpf

3. STEP 2 - RUNTIME DLLs (KEPT SLIM ON PURPOSE!):
   To keep this release ~43 MB instead of 215 MB, third-party SDK DLLs
   are NOT pre-bundled by default. When any required DLLs are missing,
   the launcher shows exactly what is needed and lets you either:
     - Copy them into bin\ manually and click "Check Again", OR
     - Click "Download DLLs..." to automatically fetch them directly
       from official public sources:
         * D3D12 Agility SDK 1.620.2 -> api.nuget.org (Microsoft)
           Placed in: bin\D3D12\D3D12Core.dll
         * DXC Shader Optimizer      -> github.com/microsoft/DirectXShaderCompiler
           Placed in: bin\dxcompiler.dll (+ dxil.dll)
         * NVIDIA DLSS & Frame Gen   -> github.com/NVIDIA/DLSS
           Placed in: bin\dlss\nvngx_dlss.dll + nvngx_dlssg.dll
         * AMD FidelityFX FSR 3.1/4  -> github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK
           Placed in: bin\fsr\amd_fidelityfx_*_dx12.dll

   (Visual C++ x64 runtime DLLs ARE already bundled in bin\ so the
    launcher and game boot cleanly on a fresh Windows PC with zero
    VC++ Redistributable installation.)

4. STEP 3 - SELECT YOUR GRAPHICS PRESET:
   - Max FPS
       Xbox Series S | 1280x720 | 0.333x DLSS/FSR | 144 FPS cap | Reflex off
   - Standard Series X
       Standard Xbox Series X profile & defaults | Auto DLSS / FSR
   - Max Settings (1440p Upscaled to 4K)
       Xbox Series X | 2560x1440 render -> 3840x2160 4K output
       (0.667x Quality DLSS/FSR) | Full RT | Full Textures | Ultra Everything

5. STEP 4 - SHADER PIPELINE COMPILATION:
   - Pre-compile at boot (Recommended)
       Compiles pipelines before gameplay for smooth, stutter-free play.
   - Fast Mode (LARP_FAST_PLAY=1)
       Boots much faster, but will stutter as shaders compile in-game.

6. CLICK "LAUNCH GAME"!
   - NVIDIA GPUs: The launcher checks your NVIDIA D3D12 shader heap
     automatically and offers a 1-click fix (2048/1024 MiB) to prevent
     0x887A0005 crashes.
   - Laptops: Auto-registers bin\larp.exe for High-Performance GPU.
   - First Launch: Wait for the top shader compilation bar to hit 100%
     (unless using Fast Mode).

IN-GAME HOTKEYS
----------------------------------------------------------------------
  F9   Toggle live Performance Overlay
  F10  Open live Settings Menu (Upscaler, Frame Gen, Ray Tracing, FPS Cap)
  F7   Toggle First-Person Mode

OPTIONAL COMMAND-LINE USAGE
----------------------------------------------------------------------
  ButterCreme-FullNative-Launcher.bat -Preset maxfps
  ButterCreme-FullNative-Launcher.bat -Preset seriesx
  ButterCreme-FullNative-Launcher.bat -Preset maxsettings
  ButterCreme-FullNative-Launcher.bat -Preset seriesx -PipelineMode fast
  ButterCreme-FullNative-Launcher.bat -Text
  powershell -File bin\get-dlls.ps1 -Packs auto
"@
Write-Utf8File -Path (Join-Path $outFull "README-QUICKSTART.txt") -Content $readmeTxt -CrLf

# Inventory for BUILD.txt & verification
$coreItems = @(
    "bin\larp.exe",
    "bin\vcruntime140.dll",
    "bin\vcruntime140_1.dll",
    "bin\msvcp140.dll"
)
$sdkItems = @(
    "bin\D3D12\D3D12Core.dll",
    "bin\dxcompiler.dll",
    "bin\dxil.dll",
    "bin\dlss\nvngx_dlss.dll",
    "bin\dlss\nvngx_dlssg.dll",
    "bin\fsr\amd_fidelityfx_loader_dx12.dll",
    "bin\fsr\amd_fidelityfx_upscaler_dx12.dll",
    "bin\fsr\amd_fidelityfx_framegeneration_dx12.dll"
)

$buildLines = New-Object System.Collections.Generic.List[string]
$buildLines.Add("ButterCreme FullNative ($gitCommit / branch $gitBranch) - $modeTag Portable Release")
$buildLines.Add("Packaged: $packagedAt")
$buildLines.Add("Replacement Shaders: $dxilCount .dxil files (incl. heap-2097152)")
$buildLines.Add("")
$buildLines.Add("Packaged Core Files:")

Write-Host "[6/6] Verifying packaged release contents..." -ForegroundColor Cyan
foreach ($rel in $coreItems) {
    $fullPath = Join-Path $outFull $rel
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Missing critical core file: $rel"
    }
    $item = Get-Item -LiteralPath $fullPath
    $mb = [math]::Round($item.Length / 1MB, 2)
    $ver = Get-FileVersionTag $fullPath
    $line = ("  [OK]   {0,-48} {1,7:N2} MB   v{2}" -f $rel, $mb, $ver)
    Write-Host $line -ForegroundColor Green
    $buildLines.Add($line)
}

$buildLines.Add("")
$buildLines.Add("External SDK DLLs (fetched on demand by launcher in Slim mode):")
foreach ($rel in $sdkItems) {
    $fullPath = Join-Path $outFull $rel
    if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
        $item = Get-Item -LiteralPath $fullPath
        $mb = [math]::Round($item.Length / 1MB, 2)
        $ver = Get-FileVersionTag $fullPath
        $line = ("  [OK]   {0,-48} {1,7:N2} MB   v{2}" -f $rel, $mb, $ver)
        Write-Host $line -ForegroundColor Green
        $buildLines.Add($line)
    } else {
        $line = ("  [DL]   {0,-48} (downloaded on demand via launcher)" -f $rel)
        Write-Host $line -ForegroundColor DarkGray
        $buildLines.Add($line)
    }
}

Write-Utf8File -Path (Join-Path $outFull "BUILD.txt") -Content ($buildLines -join "`r`n") -CrLf

# Automated portability audit: fail if ANY .lnk or hardcoded dev path leaked into the release folder!
$leaks = New-Object System.Collections.Generic.List[string]
Get-ChildItem -LiteralPath $outFull -Recurse -Filter "*.lnk" -File -ErrorAction SilentlyContinue | ForEach-Object {
    $leaks.Add("Machine-specific shortcut found: " + $_.FullName.Replace($outFull + "\", ""))
}
Get-ChildItem -LiteralPath $outFull -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in @(".ps1", ".bat", ".cmd", ".txt", ".json", ".ini", ".md") } |
    ForEach-Object {
        $hits = Select-String -LiteralPath $_.FullName -Pattern 'C:\\projects|<WORKSPACE>|game-files|larp-main|C:\\Users\\' -CaseSensitive:$false
        foreach ($h in $hits) {
            $leaks.Add(("{0}:{1}: {2}" -f $_.FullName.Replace($outFull + "\", ""), $h.LineNumber, $h.Line.Trim()))
        }
    }
if ($leaks.Count -gt 0) {
    throw ("Portability audit FAILED - dev-machine path(s) leaked into release:`n" + ($leaks -join "`n"))
}
Write-Host "  [OK]   Portability audit passed (0 hardcoded dev paths, 0 machine-specific .lnk files)" -ForegroundColor Green

$totalBytes = (Get-ChildItem -LiteralPath $outFull -Recurse -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
$totalMb = [math]::Round($totalBytes / 1MB, 1)

if ($Zip) {
    $zipSuffix = if ($Full) { "windows-FULL.zip" } else { "windows-SLIM.zip" }
    $zipPath = "$outFull-$zipSuffix"
    if (Test-Path -LiteralPath $zipPath) {
        Remove-Item -LiteralPath $zipPath -Force
    }
    Write-Host ""
    Write-Host "Creating clean fresh-PC archive: $zipPath ..." -ForegroundColor Cyan
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-fullnative-zip-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    try {
        foreach ($topItem in (Get-ChildItem -LiteralPath $outFull -Force)) {
            if ($topItem.Name -in @("game-dir.txt", "launcher-prefs.json", "data", "cache", "logs")) { continue }
            Copy-Item -LiteralPath $topItem.FullName -Destination (Join-Path $stage $topItem.Name) -Recurse -Force
        }
        New-Item -ItemType Directory -Path (Join-Path $stage "data"), (Join-Path $stage "cache"), (Join-Path $stage "logs"), (Join-Path $stage "mods") -Force | Out-Null
        Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $zipPath -CompressionLevel Optimal
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    }
    $zipMb = [math]::Round((Get-Item -LiteralPath $zipPath).Length / 1MB, 1)
    Write-Host "Archive created: $zipPath ($zipMb MB)" -ForegroundColor Green
}

Write-Host ""
Write-Host "======================================================================" -ForegroundColor Green
Write-Host "  SUCCESS! ButterCreme FullNative [$modeTag] packaged ($totalMb MB):" -ForegroundColor Green
Write-Host "    $outFull" -ForegroundColor White
Write-Host ""
Write-Host "  Pass -Full if you ever want an offline 215 MB bundle with all SDK DLLs." -ForegroundColor Gray
Write-Host "  Pass -Zip  to create a ready-to-share .zip archive." -ForegroundColor Gray
Write-Host "======================================================================" -ForegroundColor Green
