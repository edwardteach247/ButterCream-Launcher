[CmdletBinding()]
param(
    [string]$Tag = "",
    [string]$Notes = "",
    [string]$RepoDir = "",
    [string]$OutRoot = "",
    [string]$GameRepo = "edwardteach247/ButterCream",
    [string]$LauncherRepo = "edwardteach247/ButterCream-Launcher",
    [string[]]$FallbackGameRepos = @(),
    [string[]]$FallbackLauncherRepos = @(),
    [string]$LauncherVersion = "",
    [string]$SigningKeyPath = "",
    [switch]$Build,
    [switch]$IncludeDiag,
    [switch]$IncludeSymbols,
    [switch]$SkipDiag,
    [switch]$LauncherOnly,
    [switch]$NoPause
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$launcherSrcDir = Join-Path $scriptRoot "launcher"
if (-not (Test-Path -LiteralPath (Join-Path $launcherSrcDir "bin\launcher.ps1") -PathType Leaf)) {
    throw "Missing launcher source directory: $launcherSrcDir"
}

$workspaceRoot = $scriptRoot
$repoDirCandidates = @("ButterCream", "ButterCreme-FullNative")
$foundRepoInRoot = $false
foreach ($rc in $repoDirCandidates) {
    if (Test-Path -LiteralPath (Join-Path $workspaceRoot $rc) -PathType Container) { $foundRepoInRoot = $true; break }
}
if (-not $foundRepoInRoot) {
    $parentDir = Split-Path -Parent $scriptRoot
    if ($parentDir) {
        foreach ($rc in $repoDirCandidates) {
            if (Test-Path -LiteralPath (Join-Path $parentDir $rc) -PathType Container) { $workspaceRoot = $parentDir; break }
        }
    }
}
if ([string]::IsNullOrWhiteSpace($RepoDir)) {
    $RepoDir = Join-Path $workspaceRoot "ButterCream"
    if (-not (Test-Path -LiteralPath $RepoDir -PathType Container)) {
        $RepoDir = Join-Path $workspaceRoot "ButterCreme-FullNative"
    }
}
if ([string]::IsNullOrWhiteSpace($OutRoot)) {
    $OutRoot = Join-Path $workspaceRoot "ButterCream-Release-Packages"
    if (-not (Test-Path -LiteralPath $OutRoot -PathType Container) -and (Test-Path -LiteralPath (Join-Path $workspaceRoot "ButterCreme-Release-Packages") -PathType Container)) {
        $OutRoot = Join-Path $workspaceRoot "ButterCreme-Release-Packages"
    }
}

function Resolve-FullPath([string]$PathValue) {
    return [System.IO.Path]::GetFullPath($PathValue).TrimEnd('\', '/')
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function Write-Utf8File([string]$Path, [string]$Content, [switch]$CrLf) {
    $text = $Content
    if ($CrLf) {
        $text = $text -replace "`r`n", "`n"
        $text = $text -replace "`r", "`n"
        $text = $text -replace "`n", "`r`n"
    }
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllText($Path, $text, $utf8NoBom)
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
            $vers = Get-ChildItem -LiteralPath $msvcRedist -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
            foreach ($ver in $vers) {
                $x64 = Join-Path $ver.FullName "x64"
                if (-not (Test-Path -LiteralPath $x64 -PathType Container)) { continue }
                $crts = Get-ChildItem -LiteralPath $x64 -Directory -Filter "Microsoft.VC*.CRT" -ErrorAction SilentlyContinue | Sort-Object Name -Descending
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

function Get-PePdbSignature([string]$ExePath) {
    # Parses PE Debug Directory (CodeView RSDS) to return exact PDB GUID+Age signature & PDB filename
    $res = [PSCustomObject]@{ Signature = ""; Guid = ""; Age = 0; PdbName = "" }
    if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { return $res }
    try {
        $fs = [System.IO.File]::OpenRead($ExePath)
        $br = New-Object System.IO.BinaryReader($fs)
        try {
            if ($br.ReadUInt16() -ne 0x5A4D) { return $res } # MZ
            $fs.Position = 0x3C
            $peOff = $br.ReadInt32()
            $fs.Position = $peOff
            if ($br.ReadUInt32() -ne 0x00004550) { return $res } # PE\0\0
            $null = $br.ReadUInt16() # Machine
            $numSec = $br.ReadUInt16()
            $fs.Position += 12 # TimeDateStamp, PtrSym, NumSym
            $optSize = $br.ReadUInt16()
            $fs.Position += 2 # Characteristics
            $optStart = $fs.Position
            $magic = $br.ReadUInt16()
            $isPe32Plus = ($magic -eq 0x20B)
            $ddOffset = if ($isPe32Plus) { $optStart + 112 } else { $optStart + 96 }
            # Debug directory is DataDirectory[6] (each entry 8 bytes)
            $fs.Position = $ddOffset + (6 * 8)
            $dbgRva = $br.ReadUInt32()
            $dbgSize = $br.ReadUInt32()
            if ($dbgRva -eq 0 -or $dbgSize -lt 28) { return $res }

            # Read section headers to convert RVA -> FileOffset
            $fs.Position = $optStart + $optSize
            $sections = @()
            for ($i = 0; $i -lt $numSec; $i++) {
                $fs.Position += 8 # Name
                $vSize = $br.ReadUInt32()
                $vAddr = $br.ReadUInt32()
                $rawSz = $br.ReadUInt32()
                $rawPtr = $br.ReadUInt32()
                $fs.Position += 16
                $sections += [PSCustomObject]@{ VAddr = $vAddr; VEnd = $vAddr + [Math]::Max($vSize, $rawSz); RawPtr = $rawPtr }
            }
            $rvaToOff = {
                param([uint32]$rva)
                foreach ($s in $sections) {
                    if ($rva -ge $s.VAddr -and $rva -lt $s.VEnd) { return [int64]($s.RawPtr + ($rva - $s.VAddr)) }
                }
                return [int64]-1
            }
            $dbgOff = & $rvaToOff $dbgRva
            if ($dbgOff -lt 0) { return $res }
            $count = [int]($dbgSize / 28)
            for ($i = 0; $i -lt $count; $i++) {
                $fs.Position = $dbgOff + ($i * 28)
                $fs.Position += 12 # Characteristics, TimeDateStamp, Major, Minor
                $type = $br.ReadUInt32()
                $sizeOfData = $br.ReadUInt32()
                $null = $br.ReadUInt32() # AddressOfRawData
                $ptrRaw = $br.ReadUInt32()
                if ($type -eq 2 -and $sizeOfData -ge 25 -and $ptrRaw -gt 0) { # IMAGE_DEBUG_TYPE_CODEVIEW
                    $fs.Position = $ptrRaw
                    $sig = $br.ReadUInt32()
                    if ($sig -eq 0x53445352) { # 'RSDS'
                        $guidBytes = $br.ReadBytes(16)
                        $guid = New-Object System.Guid(,$guidBytes)
                        $age = $br.ReadUInt32()
                        $nameBytes = $br.ReadBytes($sizeOfData - 24)
                        $pdbStr = ([System.Text.Encoding]::UTF8.GetString($nameBytes)).TrimEnd([char]0)
                        $res.Guid = $guid.ToString("N").ToUpperInvariant()
                        $res.Age = $age
                        $res.Signature = ($res.Guid + $age.ToString("X"))
                        $res.PdbName = Split-Path -Leaf $pdbStr
                        return $res
                    }
                }
            }
        } finally {
            $br.Dispose()
            $fs.Dispose()
        }
    } catch {}
    return $res
}

function Test-ForbiddenLauncherRelPath([string]$RelPath) {
    if ([string]::IsNullOrWhiteSpace($RelPath)) { return $false }
    $norm = $RelPath.Replace('\', '/').TrimStart('/')
    if ($norm -match '(?i)(?:^|/)(?:profiles|logs|data|cache|mods|viper|runs|tmp)(?:/|$)') { return $true }
    $leaf = [System.IO.Path]::GetFileName($norm)
    if ($leaf -match '(?i)^(?:launcher-prefs\.json|game-dir\.txt|custom-presets\.json|installed-builds\.json|engine-switches\.txt|last-session\.json|pc-defaults-snapshot\.json|user\.env|user\.ps1|settings\.ini|menu_style\.ini|controls\.ini|f10-sync\.json)$') {
        return $true
    }
    if ($leaf -match '(?i)\.(?:log|dmp|etl|tmp|bak|lnk)$') { return $true }
    return $false
}

function Repair-StagedPs1Utf8Bom([string]$StageDir) {
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    $fixed = New-Object System.Collections.Generic.List[string]
    foreach ($ps1 in (Get-ChildItem -LiteralPath $StageDir -Recurse -Filter "*.ps1" -File -ErrorAction SilentlyContinue)) {
        $bytes = [System.IO.File]::ReadAllBytes($ps1.FullName)
        if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { continue }
        $hasNonAscii = $false
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if ($bytes[$i] -ge 0x80) { $hasNonAscii = $true; break }
        }
        if ($hasNonAscii) {
            $text = [System.Text.Encoding]::UTF8.GetString($bytes)
            [System.IO.File]::WriteAllText($ps1.FullName, $text, $utf8Bom)
            $fixed.Add($ps1.Name)
        }
    }
    return $fixed.ToArray()
}

function Assert-LauncherZipClean([string]$ZipPath) {
    if (-not (Test-Path -LiteralPath $ZipPath -PathType Leaf)) {
        throw "Missing launcher zip for clean-package verification: $ZipPath"
    }
    $z = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    try {
        $leaks = New-Object System.Collections.Generic.List[string]
        $missingBom = New-Object System.Collections.Generic.List[string]
        foreach ($entry in $z.Entries) {
            $ef = $entry.FullName.Replace('\', '/')
            if (Test-ForbiddenLauncherRelPath $ef) {
                $leaks.Add($ef)
            }
            if ($ef -match '(?i)\.ps1$') {
                $ms = New-Object System.IO.MemoryStream
                $es = $entry.Open()
                try { $es.CopyTo($ms) } finally { $es.Dispose() }
                $bytes = $ms.ToArray()
                $ms.Dispose()
                $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
                if (-not $hasBom) {
                    for ($i = 0; $i -lt $bytes.Length; $i++) {
                        if ($bytes[$i] -ge 0x80) { $missingBom.Add($ef); break }
                    }
                }
            }
        }
        if ($leaks.Count -gt 0) {
            throw ("Clean launcher zip audit FAILED for $ZipPath - forbidden runtime/user-state entry(ies) found: " + ($leaks -join ", "))
        }
        if ($missingBom.Count -gt 0) {
            throw ("Clean launcher zip audit FAILED for $ZipPath - non-ASCII .ps1 missing UTF-8 BOM: " + ($missingBom -join ", "))
        }
    } finally {
        $z.Dispose()
    }
}

function Assert-PortabilityClean([string]$StageDir, [string]$PackageName) {
    $leaks = New-Object System.Collections.Generic.List[string]
    Get-ChildItem -LiteralPath $StageDir -Recurse -Filter "*.lnk" -File -ErrorAction SilentlyContinue | ForEach-Object {
        $leaks.Add("Machine-specific .lnk found: " + $_.FullName.Substring($StageDir.Length + 1))
    }
    Get-ChildItem -LiteralPath $StageDir -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in @(".ps1", ".bat", ".cmd", ".txt", ".json", ".ini", ".md") } |
        ForEach-Object {
            $hits = Select-String -LiteralPath $_.FullName -Pattern ('C:\\projects|' + ('GT' + 'AVI CL') + '|' + ('CYBER' + 'LEEK') + '|larp-main|C:\\Users\\(?!<USER>)') -CaseSensitive:$false
            foreach ($h in $hits) {
                $leaks.Add(("{0}:{1}: {2}" -f $_.FullName.Substring($StageDir.Length + 1), $h.LineNumber, $h.Line.Trim()))
            }
        }
    if ($leaks.Count -gt 0) {
        throw ("Portability audit FAILED for $PackageName - dev-machine path(s) leaked:`n" + ($leaks -join "`n"))
    }
}

function Assert-BinaryPrivacyClean([string]$ExePath, [string]$Label) {
    if (-not (Test-Path -LiteralPath $ExePath -PathType Leaf)) {
        throw "Privacy audit FAILED: missing binary $ExePath"
    }
    $bytes = [System.IO.File]::ReadAllBytes($ExePath)
    $ascii = [System.Text.Encoding]::ASCII.GetString($bytes)
    $patterns = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        $patterns.Add([regex]::Escape($env:USERPROFILE))
        $patterns.Add([regex]::Escape($env:USERPROFILE.Replace('\', '/')))
    }
    # Catch any real Windows user-profile path (C:\Users\<name>\...) while ignoring ziplogs.rs literal C:\Users\<user>
    $patterns.Add('[A-Za-z]:\\Users\\(?!<user>\\)[A-Za-z0-9._ -]+\\')
    $patterns.Add('[A-Za-z]:/Users/(?!<user>/)[A-Za-z0-9._ -]+/')
    $hits = New-Object System.Collections.Generic.List[string]
    foreach ($pat in $patterns) {
        $m = [regex]::Match($ascii, $pat, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        if ($m.Success) {
            $start = [Math]::Max(0, $m.Index - 16)
            $len = [Math]::Min(120, $ascii.Length - $start)
            $snip = ($ascii.Substring($start, $len) -replace '[^\x20-\x7E]', '.')
            $hits.Add("Matched '$pat': $snip")
        }
    }
    if ($hits.Count -gt 0) {
        throw ("Binary privacy audit FAILED for $Label ($ExePath) - rebuild with --remap-path-prefix:`n  " + ($hits -join "`n  "))
    }
}

function New-CleanZip([string]$SourceDir, [string]$DestZip) {
    if (Test-Path -LiteralPath $DestZip) { Remove-Item -LiteralPath $DestZip -Force }
    [System.IO.Compression.ZipFile]::CreateFromDirectory($SourceDir, $DestZip, [System.IO.Compression.CompressionLevel]::Optimal, $false)
    $fi = Get-Item -LiteralPath $DestZip
    $hash = (Get-FileHash -LiteralPath $DestZip -Algorithm SHA256).Hash.ToLowerInvariant()
    return [PSCustomObject]@{
        file      = $fi.Name
        sizeBytes = $fi.Length
        sizeMb    = [Math]::Round($fi.Length / 1MB, 2)
        sha256    = $hash
    }
}

function Patch-ProfilerScriptForRelease([string]$SrcPath, [string]$DestPath) {
    $text = [System.IO.File]::ReadAllText($SrcPath)
    # 1. Strip hardcoded dev game path & local tool paths (preserving valid array commas)
    $text = [regex]::Replace($text, '(?m)^\s*\$candidates\.Add\("C:\\projects[^"]*"\)\s*\r?\n', '')
    $text = [regex]::Replace($text, '(?m),\s*\r?\n\s*"C:\\projects[^"]*"(?=\s*\r?\n\s*\))', '')
    $text = [regex]::Replace($text, '(?m)^\s*"C:\\projects[^"]*",?\s*\r?\n', '')
    # Sanitize any dev-workspace hints in installer/error strings so portability audit stays clean
    $text = [regex]::Replace($text, ('C:\\projects\\' + ('GT' + 'AVI CL') + '\\tools\\'), 'tools\')

    # 2. Check root game-dir.txt in addition to bin\game-dir.txt
    $text = $text.Replace(
        '$gameDirTxt = Join-Path $RootDir "bin\game-dir.txt"',
        'foreach ($gdCand in @((Join-Path $RootDir "game-dir.txt"), (Join-Path $RootDir "bin\game-dir.txt"))) { if (Test-Path -LiteralPath $gdCand) { $sv = (Get-Content -LiteralPath $gdCand -TotalCount 1 -ErrorAction SilentlyContinue); if (-not [string]::IsNullOrWhiteSpace($sv)) { $candidates.Add($sv.Trim().Trim(''"'').TrimEnd(''\'', ''/'')) } } }; $gameDirTxt = Join-Path $RootDir "game-dir.txt"'
    )

    # 3. Prefer diagnostic exe (ButterCream-diag.exe / larp-diag.exe) in packaged releases when present, falling back to normal exe
    $text = $text.Replace(
        '    $pkgBin = Join-Path $RootDir "bin"' + "`r`n" + '    if (Test-Path -LiteralPath (Join-Path $pkgBin "larp.exe") -PathType Leaf) {' + "`r`n" + '        return $pkgBin' + "`r`n" + '    }',
        '    $pkgBin = Join-Path $RootDir "bin"' + "`r`n" + '    if ((Test-Path -LiteralPath (Join-Path $pkgBin "ButterCream-diag.exe") -PathType Leaf) -or (Test-Path -LiteralPath (Join-Path $pkgBin "larp-diag.exe") -PathType Leaf) -or (Test-Path -LiteralPath (Join-Path $pkgBin "ButterCream.exe") -PathType Leaf) -or (Test-Path -LiteralPath (Join-Path $pkgBin "larp.exe") -PathType Leaf)) {' + "`r`n" + '        return $pkgBin' + "`r`n" + '    }'
    )
    $text = $text.Replace(
        '$exePath = Join-Path $binDir "larp.exe"',
        '$exePath = foreach ($ce in @("ButterCream-diag.exe","larp-diag.exe","ButterCream.exe","larp.exe")) { $cp = Join-Path $binDir $ce; if (Test-Path -LiteralPath $cp -PathType Leaf) { $cp; break } }; if (-not $exePath) { $exePath = Join-Path $binDir "larp.exe" }'
    )

    # 4. Include installed release tag + PDB ID inside system_info.txt for exact dev symbol lookup
    $text = $text.Replace(
        '    $buildTxt = Join-Path $RootDir "BUILD.txt"',
        '    $diagVerTxt = Join-Path $RootDir "bin\diag-version.txt"; if (Test-Path -LiteralPath $diagVerTxt) { $buildInfo = (Get-Content -LiteralPath $diagVerTxt -Raw).Trim() }; $buildTxt = Join-Path $RootDir "BUILD.txt"'
    )
    $text = $text.Replace(
        '    if (Test-Path -LiteralPath $buildTxt) {' + "`r`n" + '        $buildInfo = (Get-Content -LiteralPath $buildTxt -Raw).Trim()',
        '    if ($buildInfo -eq "unknown" -and (Test-Path -LiteralPath $buildTxt)) {' + "`r`n" + '        $buildInfo = (Get-Content -LiteralPath $buildTxt -Raw).Trim()'
    )

    # 5. Also wire portable data/cache/dxc paths if present
    $text = $text.Replace(
        '    "LARP_PERF_OVERLAY"     = "1"' + "`r`n" + '}',
        '    "LARP_PERF_OVERLAY"     = "1"' + "`r`n" + '    "LARP_DATA_DIR"         = (Join-Path $repoRoot "data")' + "`r`n" + '    "LARP_CACHE_DIR"        = (Join-Path $repoRoot "cache")' + "`r`n" + '}'
    )

    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    [System.IO.File]::WriteAllText($DestPath, $text, $utf8Bom)
    $tok = $null; $errs = $null
    [System.Management.Automation.Language.Parser]::ParseFile($DestPath, [ref]$tok, [ref]$errs) | Out-Null
    if ($errs.Count -gt 0) {
        throw ("Patched buttercream-profile.ps1 has syntax errors: " + (($errs | ForEach-Object { $_.Message }) -join "; "))
    }
}

$repoFull = Resolve-FullPath $RepoDir
$outRootFull = Resolve-FullPath $OutRoot
if (-not $LauncherOnly) {
    if (-not (Test-Path -LiteralPath $repoFull -PathType Container)) {
        throw "Source repo not found: $repoFull"
    }
    if ($outRootFull.Equals($repoFull, [System.StringComparison]::OrdinalIgnoreCase) -or
        $outRootFull.StartsWith($repoFull + "\", [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "OutRoot ($outRootFull) must be outside the ButterCream repo ($repoFull)."
    }
}

# Read default launcherVersion / manifestPublicKey from launcher\bin\launcher-config.json
$cfgSrcPath = Join-Path $launcherSrcDir "bin\launcher-config.json"
$defaultCfg = Get-Content -LiteralPath $cfgSrcPath -Raw | ConvertFrom-Json
if ([string]::IsNullOrWhiteSpace($LauncherVersion)) {
    $LauncherVersion = [string]$defaultCfg.launcherVersion
}
$pinnedPubKey = if ($defaultCfg.PSObject.Properties.Name -contains 'manifestPublicKey' -and $defaultCfg.manifestPublicKey) {
    [string]$defaultCfg.manifestPublicKey
} else {
    ""
}
if (-not $FallbackGameRepos -or $FallbackGameRepos.Count -eq 0) {
    if ($defaultCfg.PSObject.Properties.Name -contains 'fallbackGameRepos' -and $defaultCfg.fallbackGameRepos) {
        $FallbackGameRepos = @($defaultCfg.fallbackGameRepos | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    } else {
        $FallbackGameRepos = @("https://git.gtahub.st/edwearteach247/ButterCream")
    }
}
if (-not $FallbackLauncherRepos -or $FallbackLauncherRepos.Count -eq 0) {
    if ($defaultCfg.PSObject.Properties.Name -contains 'fallbackLauncherRepos' -and $defaultCfg.fallbackLauncherRepos) {
        $FallbackLauncherRepos = @($defaultCfg.fallbackLauncherRepos | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
    } else {
        $FallbackLauncherRepos = @("https://git.gtahub.st/edwearteach247/ButterCream_Launcher")
    }
}

# Resolve git commit & branch safely
$gitCommit = "unknown"
$gitBranch = "unknown"
$gitQueryDir = if ($LauncherOnly) { $scriptRoot } else { $repoFull }
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    $rev = & git -c safe.directory=* -C $gitQueryDir rev-parse --short HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $rev) { $gitCommit = ($rev | Select-Object -First 1).ToString().Trim() }
    $br = & git -c safe.directory=* -C $gitQueryDir rev-parse --abbrev-ref HEAD 2>$null
    if ($LASTEXITCODE -eq 0 -and $br) { $gitBranch = ($br | Select-Object -First 1).ToString().Trim() }
} catch {} finally {
    $ErrorActionPreference = $prevEap
}

# Prompt/default release tag
if ([string]::IsNullOrWhiteSpace($Tag)) {
    $suggested = if ($LauncherOnly) { "v$LauncherVersion" } else { (Get-Date -Format "yyyy.MM.dd") + "-" + $gitCommit }
    if (-not $NoPause) {
        Write-Host ""
        $enteredTag = Read-Host "Enter Release Tag (e.g. $(if ($LauncherOnly) { "v$LauncherVersion" } else { '1.5.0' })) [default: $suggested]"
        $Tag = if ([string]::IsNullOrWhiteSpace($enteredTag)) { $suggested } else { $enteredTag.Trim() }
    } else {
        $Tag = $suggested
    }
}
$safeTagDir = ($Tag -replace '[<>:"/\\|?*]', '_')
$releaseOutDir = if ($LauncherOnly) { Join-Path $outRootFull ("launcher-" + $safeTagDir) } else { Join-Path $outRootFull $safeTagDir }

Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host ("  ButterCream - " + $(if ($LauncherOnly) { "Standalone Launcher Update Builder" } else { "Unified Release Package Builder" })) -ForegroundColor Cyan
Write-Host "======================================================================" -ForegroundColor Cyan
Write-Host "  Release Tag     : $Tag" -ForegroundColor White
if (-not $LauncherOnly) {
    Write-Host "  Source Repo     : $repoFull ($gitCommit / $gitBranch)" -ForegroundColor Gray
}
Write-Host "  Game GitHub Repo: $GameRepo" -ForegroundColor Gray
Write-Host "  Launcher Ver    : v$LauncherVersion (remote: $(if ($LauncherRepo) { $LauncherRepo } else { 'unset' }))" -ForegroundColor Gray
Write-Host "  Output Folder   : $releaseOutDir" -ForegroundColor White
Write-Host ""

# ==============================================================================
# [1/6] Build or Verify Fat-LTO Release Binary (Diag & PDBs are opt-in only)
# ==============================================================================
$wantDiag = $IncludeDiag.IsPresent -and (-not $SkipDiag.IsPresent)
$wantSymbols = $IncludeSymbols.IsPresent
$relBinDir = Join-Path $repoFull "target\release"
$relExe = if (Test-Path -LiteralPath (Join-Path $relBinDir "ButterCream.exe") -PathType Leaf) { Join-Path $relBinDir "ButterCream.exe" } else { Join-Path $relBinDir "larp.exe" }
$relExeLeaf = [System.IO.Path]::GetFileName($relExe)
$relPdb = Join-Path $relBinDir ([System.IO.Path]::GetFileNameWithoutExtension($relExeLeaf) + ".pdb")
$diagBinDir = Join-Path $repoFull "target\diag"
$diagExe = if (Test-Path -LiteralPath (Join-Path $diagBinDir "ButterCream.exe") -PathType Leaf) { Join-Path $diagBinDir "ButterCream.exe" } else { Join-Path $diagBinDir "larp.exe" }
$diagSrcLeaf = [System.IO.Path]::GetFileName($diagExe)
$diagOutLeaf = if ($diagSrcLeaf -ieq "ButterCream.exe") { "ButterCream-diag.exe" } else { "larp-diag.exe" }
$diagPdb = Join-Path $diagBinDir ([System.IO.Path]::GetFileNameWithoutExtension($diagSrcLeaf) + ".pdb")
$hasDiag = $false
$relSig = [PSCustomObject]@{ Signature = ""; Guid = ""; Age = 0; PdbName = "" }
$diagSig = [PSCustomObject]@{ Signature = ""; Guid = ""; Age = 0; PdbName = "" }

if (-not $LauncherOnly) {
    if ($Build) {
        Write-Host ("[1/6] Building fat-LTO release" + $(if ($wantDiag) { " & diagnostic" } else { "" }) + " binary (with path-prefix privacy remapping)...") -ForegroundColor Cyan
        $prevEncodedFlags = [Environment]::GetEnvironmentVariable("CARGO_ENCODED_RUSTFLAGS", "Process")
        $prevDxc = [Environment]::GetEnvironmentVariable("DXC", "Process")
        $sep = [char]0x1f
        Push-Location $repoFull
        try {
            [Environment]::SetEnvironmentVariable("DXC", $null, "Process")
            $encodedFlags = @(
                "-C", "target-cpu=x86-64-v3",
                "--remap-path-prefix=$($env:USERPROFILE)=~",
                "--remap-path-prefix=$repoFull=/src"
            ) -join $sep
            [Environment]::SetEnvironmentVariable("CARGO_ENCODED_RUSTFLAGS", $encodedFlags, "Process")
            & cargo build --release -p larp
            if ($LASTEXITCODE -ne 0) { throw "cargo build --release -p larp failed (exit $LASTEXITCODE)" }
            if ($wantDiag) {
                & cargo build --profile diag -p larp --features diagnostics
                if ($LASTEXITCODE -ne 0) { throw "cargo build --profile diag -p larp --features diagnostics failed (exit $LASTEXITCODE)" }
            }
        } finally {
            [Environment]::SetEnvironmentVariable("CARGO_ENCODED_RUSTFLAGS", $prevEncodedFlags, "Process")
            [Environment]::SetEnvironmentVariable("DXC", $prevDxc, "Process")
            Pop-Location
        }
    } else {
        Write-Host "[1/6] Checking existing built release binary (pass -Build to rebuild fat-LTO first)..." -ForegroundColor Cyan
    }

    if (-not (Test-Path -LiteralPath $relExe -PathType Leaf)) {
        throw "Missing release binary: $relExe (run with -Build or 'cargo build --release -p larp')"
    }
    $hasDiag = $wantDiag -and (Test-Path -LiteralPath $diagExe -PathType Leaf)
    if ($wantDiag -and -not $hasDiag) {
        Write-Warning "Diagnostic binary not found at $diagExe; skipping diag package (run with -Build -IncludeDiag to compile both)."
    }

    # Check source staleness warning
    $relMtime = (Get-Item -LiteralPath $relExe).LastWriteTimeUtc
    $newerSrc = @(Get-ChildItem -LiteralPath (Join-Path $repoFull "crates") -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in @(".rs", ".hlsl", ".toml") -and $_.LastWriteTimeUtc -gt $relMtime })
    if ($newerSrc.Count -gt 0) {
        Write-Warning "$($newerSrc.Count) source/shader file(s) are newer than target\release\larp.exe. Re-run with -Build before public release!"
    }

    $relSig = Get-PePdbSignature $relExe
    $diagSig = if ($hasDiag) { Get-PePdbSignature $diagExe } else { [PSCustomObject]@{ Signature = ""; Guid = ""; Age = 0; PdbName = "" } }
    Write-Host ("  [OK] Release exe : {0:N2} MB  (PDB ID: {1})" -f ((Get-Item $relExe).Length / 1MB), $(if ($relSig.Signature) { $relSig.Signature } else { "none" })) -ForegroundColor Green
    if ($hasDiag) {
        Write-Host ("  [OK] Diag exe    : {0:N2} MB  (PDB ID: {1})" -f ((Get-Item $diagExe).Length / 1MB), $(if ($diagSig.Signature) { $diagSig.Signature } else { "none" })) -ForegroundColor Green
    }
} else {
    Write-Host "[1/2] Launcher-only mode: skipping game binary packaging." -ForegroundColor Cyan
}

# Prepare output & staging folders
New-Item -ItemType Directory -Path $releaseOutDir -Force | Out-Null
$stageBase = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-release-stage-" + [Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $stageBase -Force | Out-Null
$releasedAtIso = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
$packagedLocal = Get-Date -Format "yyyy-MM-dd HH:mm:ss zzz"

try {
    # ==========================================================================
    # [2/6] Package 1: Tiny Portable Launcher (~50 KB) -> ButterCreme-Launcher.zip
    # ==========================================================================
    Write-Host "[2/6] Packaging ButterCreme-Launcher.zip (tiny standalone launcher)..." -ForegroundColor Cyan
    $stLauncher = Join-Path $stageBase "launcher"
    New-Item -ItemType Directory -Path $stLauncher -Force | Out-Null
    $launcherSrcFull = (Get-Item -LiteralPath $launcherSrcDir).FullName.TrimEnd('\', '/')
    $skippedLauncherFiles = New-Object System.Collections.Generic.List[string]
    foreach ($srcFile in (Get-ChildItem -LiteralPath $launcherSrcFull -Recurse -File -Force)) {
        $relPath = $srcFile.FullName.Substring($launcherSrcFull.Length + 1)
        if (Test-ForbiddenLauncherRelPath $relPath) {
            $skippedLauncherFiles.Add($relPath.Replace('\', '/'))
            continue
        }
        $dstFile = Join-Path $stLauncher $relPath
        $dstParent = Split-Path -Parent $dstFile
        if ($dstParent -and -not (Test-Path -LiteralPath $dstParent -PathType Container)) {
            New-Item -ItemType Directory -Path $dstParent -Force | Out-Null
        }
        Copy-Item -LiteralPath $srcFile.FullName -Destination $dstFile -Force
    }
    if ($skippedLauncherFiles.Count -gt 0) {
        Write-Warning ("Excluded $($skippedLauncherFiles.Count) runtime/user-state file(s) from ButterCreme-Launcher.zip: " + ($skippedLauncherFiles -join ", "))
    }

    # Inject clean launcher-config.json with requested GameRepo / LauncherRepo / Fallback Mirrors / LauncherVersion / manifestPublicKey
    $outCfg = [ordered]@{
        launcherVersion       = $LauncherVersion
        gameRepo              = $GameRepo
        launcherRepo          = $LauncherRepo
        fallbackGameRepos     = @($FallbackGameRepos)
        fallbackLauncherRepos = @($FallbackLauncherRepos)
        launcherManifestUrl   = ""
        manifestPublicKey     = $pinnedPubKey
    }
    Write-Utf8File -Path (Join-Path $stLauncher "bin\launcher-config.json") -Content ($outCfg | ConvertTo-Json -Depth 4)
    # Create empty standard folders inside launcher-unpacked (not needed inside zip, created on first run)
    Assert-PortabilityClean -StageDir $stLauncher -PackageName "ButterCreme-Launcher.zip"
    $bomFixed = @(Repair-StagedPs1Utf8Bom -StageDir $stLauncher)
    if ($bomFixed.Count -gt 0) {
        Write-Host ("  [BOM] Restored UTF-8 BOM on staged non-ASCII script(s): " + ($bomFixed -join ", ")) -ForegroundColor Yellow
    }
    foreach ($stPs1 in (Get-ChildItem -LiteralPath $stLauncher -Recurse -Filter "*.ps1" -File -ErrorAction SilentlyContinue)) {
        $pTok = $null; $pErr = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($stPs1.FullName, [ref]$pTok, [ref]$pErr)
        if ($pErr.Count -gt 0) {
            throw ("PowerShell 5.1 AST syntax check FAILED on staged $($stPs1.Name): " + (($pErr | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join "; "))
        }
    }

    $launcherZipPath = Join-Path $releaseOutDir "ButterCreme-Launcher.zip"
    $launcherAsset = New-CleanZip -SourceDir $stLauncher -DestZip $launcherZipPath
    Assert-LauncherZipClean -ZipPath $launcherZipPath
    $launcherAsset | Add-Member -NotePropertyName "launcherVersion" -NotePropertyValue $LauncherVersion

    # Also drop a ready-to-run unpacked launcher copy for immediate local testing
    $unpackedDir = Join-Path $releaseOutDir "launcher-unpacked"
    if (Test-Path -LiteralPath $unpackedDir) { Remove-Item -LiteralPath $unpackedDir -Recurse -Force }
    Copy-Item -LiteralPath $stLauncher -Destination $unpackedDir -Recurse -Force
    Write-Host ("  [OK] {0,-34} {1,6:N2} MB  SHA256: {2}..." -f $launcherAsset.file, $launcherAsset.sizeMb, $launcherAsset.sha256.Substring(0, 16)) -ForegroundColor Green

    $signKeyFile = if (-not [string]::IsNullOrWhiteSpace($SigningKeyPath)) {
        $SigningKeyPath
    } elseif (-not [string]::IsNullOrWhiteSpace($env:BUTTERCREAM_MANIFEST_SIGN_KEY)) {
        [string]$env:BUTTERCREAM_MANIFEST_SIGN_KEY
    } else {
        [string]$env:BUTTERCREME_MANIFEST_SIGN_KEY
    }
    $signJsonFile = {
        param([string]$JsonPath, [string]$LabelName)
        if (-not [string]::IsNullOrWhiteSpace($signKeyFile) -and (Test-Path -LiteralPath $signKeyFile -PathType Leaf)) {
            try {
                $privBytes = [System.Convert]::FromBase64String((Get-Content -LiteralPath $signKeyFile -Raw).Trim())
                $cngKey = [System.Security.Cryptography.CngKey]::Import($privBytes, [System.Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob)
                $ecdsa = New-Object System.Security.Cryptography.ECDsaCng($cngKey)
                try {
                    $ecdsa.HashAlgorithm = [System.Security.Cryptography.CngAlgorithm]::Sha256
                    $mfBytes = [System.IO.File]::ReadAllBytes($JsonPath)
                    $sigBytes = $ecdsa.SignData($mfBytes)
                    Write-Utf8File -Path ($JsonPath + ".sig") -Content ([System.Convert]::ToBase64String($sigBytes))
                    Write-Host "  [OK] Signed $LabelName -> $LabelName.sig (CNG ECDSA-P256)" -ForegroundColor Green
                } finally {
                    $ecdsa.Dispose()
                    $cngKey.Dispose()
                }
            } catch {
                Write-Warning "Could not sign $LabelName with '$signKeyFile': $($_.Exception.Message)"
            }
        }
    }

    $launcherManifestObj = [ordered]@{
        schemaVersion   = 1
        launcherVersion = $LauncherVersion
        releasedAt      = $releasedAtIso
        file            = $launcherAsset.file
        sizeBytes       = $launcherAsset.sizeBytes
        sizeMb          = $launcherAsset.sizeMb
        sha256          = $launcherAsset.sha256
        notes           = if ($Notes) { $Notes } else { "ButterCream Portable Launcher v$LauncherVersion." }
    }
    $launcherManifestPath = Join-Path $releaseOutDir "launcher-manifest.json"
    Write-Utf8File -Path $launcherManifestPath -Content ($launcherManifestObj | ConvertTo-Json -Depth 4)
    & $signJsonFile $launcherManifestPath "launcher-manifest.json"

    if ($LauncherOnly) {
        $luLines = @(
            "======================================================================",
            "  ButterCream Launcher v$LauncherVersion - GitHub Auto-Update Checklist",
            "======================================================================",
            "Target Repo : https://github.com/$LauncherRepo/releases/new?tag=$Tag",
            "Git Commit  : $gitCommit ($gitBranch)",
            "Packaged    : $packagedLocal",
            "",
            "FILES TO DRAG-AND-DROP ONTO GITHUB RELEASE '$Tag' (DO NOT RENAME!):",
            "  1. launcher-manifest.json       (required for auto-updater version check & SHA-256)",
            "  2. ButterCreme-Launcher.zip     (~$([Math]::Round($launcherAsset.sizeBytes / 1KB, 0)) KB portable launcher zip)",
            $(if (Test-Path -LiteralPath ($launcherManifestPath + ".sig")) { "  3. launcher-manifest.json.sig   (ECDSA-P256 detached signature)" } else { "  (Optional: pass -SigningKeyPath to generate launcher-manifest.json.sig)" }),
            "",
            "IMPORTANT:",
            "  - Keep 'Set as the latest release' CHECKED (do NOT mark as Pre-release).",
            "  - The launcher checks: https://github.com/$LauncherRepo/releases/latest/download/launcher-manifest.json",
            "",
            "SHA-256 CHECKSUM:",
            ("  {0}  {1} ({2:N2} MB)" -f $launcherAsset.sha256, $launcherAsset.file, $launcherAsset.sizeMb)
        )
        Write-Utf8File -Path (Join-Path $releaseOutDir "UPLOAD-LAUNCHER-TO-GITHUB.txt") -Content ($luLines -join "`r`n") -CrLf
        Write-Host ""
        Write-Host "======================================================================" -ForegroundColor Green
        Write-Host "  SUCCESS! Standalone launcher update folder ready:" -ForegroundColor Green
        Write-Host "    $releaseOutDir" -ForegroundColor White
        Write-Host "  Upload 'launcher-manifest.json' + 'ButterCreme-Launcher.zip' to:" -ForegroundColor Cyan
        Write-Host "    https://github.com/$LauncherRepo/releases/new?tag=$Tag" -ForegroundColor White
        Write-Host "======================================================================" -ForegroundColor Green
        return
    }

    # ==========================================================================
    # [3/6] Package 2: Normal Release Build -> Buttercream-Win11.zip
    # ==========================================================================
    Write-Host "[3/6] Packaging Buttercream-Win11.zip (Normal fat-LTO + shaders + VC++ CRT)..." -ForegroundColor Cyan
    $stRel = Join-Path $stageBase "release"
    $stRelBin = Join-Path $stRel "bin"
    New-Item -ItemType Directory -Path $stRelBin -Force | Out-Null

    Copy-Item -LiteralPath $relExe -Destination (Join-Path $stRelBin $relExeLeaf) -Force

    # VC++ x64 CRT DLLs (~1.3 MB) so fresh PCs need zero redistributable installs
    $vcDir = Find-VcRedistCrtDir
    if (-not $vcDir) { throw "Visual C++ x64 Redistributable CRT directory not found on build machine." }
    $vcCount = 0
    foreach ($dll in @("vcruntime140.dll", "vcruntime140_1.dll", "msvcp140.dll", "msvcp140_1.dll", "msvcp140_2.dll", "msvcp140_atomic_wait.dll", "msvcp140_codecvt_ids.dll", "concrt140.dll")) {
        $src = Join-Path $vcDir $dll
        if (Test-Path -LiteralPath $src -PathType Leaf) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $stRelBin $dll) -Force
            $vcCount++
        }
    }

    # Compiled replacement shaders (.dxil)
    $shaderSrc = Join-Path $repoFull "target\shader-replace"
    if (-not (Test-Path -LiteralPath $shaderSrc -PathType Container)) { $shaderSrc = Join-Path $relBinDir "shader-replace" }
    if (-not (Test-Path -LiteralPath $shaderSrc -PathType Container)) { throw "Missing compiled shader-replace folder at $shaderSrc" }
    $stShaderDest = Join-Path $stRelBin "shader-replace"
    New-Item -ItemType Directory -Path $stShaderDest -Force | Out-Null
    Copy-Item -Path (Join-Path (Get-Item -LiteralPath $shaderSrc).FullName "*") -Destination $stShaderDest -Recurse -Force
    # Drop raw generated .hlsl sidecars (e.g. *.pixel.quad.hlsl) - runtime loads compiled .dxil and .quad markers only
    Get-ChildItem -LiteralPath $stShaderDest -Recurse -File -Filter "*.hlsl" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
    $shippedShaders = @(
        Get-ChildItem -LiteralPath $stShaderDest -Recurse -File |
            Where-Object { $_.Extension -in @(".dxil", ".views", ".interface") } |
            ForEach-Object { $_.FullName.Substring($stShaderDest.Length + 1).Replace('\', '/').ToLowerInvariant() } |
            Sort-Object -Unique
    )
    Write-Utf8File -Path (Join-Path $stShaderDest "shipped-shaders.txt") -Content (($shippedShaders -join "`r`n") + "`r`n") -CrLf
    $dxilCount = @(Get-ChildItem -LiteralPath $stShaderDest -Recurse -Filter "*.dxil" -File).Count

    # Docs & licenses
    $controlsSrc = Join-Path $repoFull "docs\controls.example.ini"
    if (Test-Path -LiteralPath $controlsSrc -PathType Leaf) { Copy-Item -LiteralPath $controlsSrc -Destination (Join-Path $stRel "controls.example.ini") -Force }
    foreach ($doc in @("LICENSE", "NOTICE-ZROX.md", "CREDITS.md", "README.md")) {
        $dSrc = Join-Path $repoFull $doc
        if (Test-Path -LiteralPath $dSrc -PathType Leaf) { Copy-Item -LiteralPath $dSrc -Destination (Join-Path $stRel $doc) -Force }
    }

    $buildTxt = @(
        "ButterCream Release $Tag ($gitCommit / branch $gitBranch)",
        "Packaged: $packagedLocal",
        "Channel: Normal (Release fat-LTO)",
        "PDB ID: $($relSig.Signature)",
        "Replacement Shaders: $dxilCount .dxil files | VC++ CRT: $vcCount DLLs"
    ) -join "`r`n"
    Write-Utf8File -Path (Join-Path $stRel "BUILD.txt") -Content $buildTxt -CrLf
    Write-Utf8File -Path (Join-Path $stRelBin "version.txt") -Content "$gitCommit|$Tag|$packagedLocal|Release"

    Assert-PortabilityClean -StageDir $stRel -PackageName "Buttercream-Win11.zip"
    Assert-BinaryPrivacyClean -ExePath (Join-Path $stRelBin $relExeLeaf) -Label "Buttercream-Win11.zip (bin\$relExeLeaf)"
    $relZipPath = Join-Path $releaseOutDir "Buttercream-Win11.zip"
    $releaseAsset = New-CleanZip -SourceDir $stRel -DestZip $relZipPath
    $releaseAsset | Add-Member -NotePropertyName "pdbGuid" -NotePropertyValue $relSig.Signature
    Write-Host ("  [OK] {0,-34} {1,6:N2} MB  SHA256: {2}... ({3} shaders, {4} CRT DLLs)" -f $releaseAsset.file, $releaseAsset.sizeMb, $releaseAsset.sha256.Substring(0, 16), $dxilCount, $vcCount) -ForegroundColor Green

    # ==========================================================================
    # [4/6] Package 3 (Opt-in -IncludeDiag): Diagnostic Package -> buttercreme-diag.zip
    # ==========================================================================
    $diagAsset = $null
    if ($hasDiag) {
        Write-Host "[4/6] Packaging buttercreme-diag.zip (bin\$diagOutLeaf + profiler; NO .pdb inside)..." -ForegroundColor Cyan
        $stDiag = Join-Path $stageBase "diag"
        $stDiagBin = Join-Path $stDiag "bin"
        $stDiagProf = Join-Path $stDiag "scripts\profile"
        New-Item -ItemType Directory -Path $stDiagBin, $stDiagProf -Force | Out-Null

        # Named bin\<diagOutLeaf> so it sits beside bin\$relExeLeaf and shares ALL SDK DLLs & shader-replace!
        Copy-Item -LiteralPath $diagExe -Destination (Join-Path $stDiagBin $diagOutLeaf) -Force

        $diagVerTxt = @(
            "ButterCream DIAGNOSTIC $Tag ($gitCommit / branch $gitBranch)",
            "Packaged: $packagedLocal",
            "PDB ID: $($diagSig.Signature)",
            "Dev Symbols Archive: buttercreme-symbols-diag.zip (GitHub Release $Tag)"
        ) -join "`r`n"
        Write-Utf8File -Path (Join-Path $stDiagBin "diag-version.txt") -Content $diagVerTxt -CrLf

        $collectSrc = Join-Path $repoFull "Collect-Perf-Trace.cmd"
        if (Test-Path -LiteralPath $collectSrc -PathType Leaf) {
            Copy-Item -LiteralPath $collectSrc -Destination (Join-Path $stDiag "Collect-Perf-Trace.cmd") -Force
        }
        $guideSrc = Join-Path $repoFull "docs\profiling-for-testers.md"
        if (Test-Path -LiteralPath $guideSrc -PathType Leaf) {
            $guideTxt = [System.IO.File]::ReadAllText($guideSrc)
            # Strip dev-machine absolute path example in the dev-notes footer so portability audit stays 100% clean
            $guideTxt = $guideTxt.Replace(('C:\projects\' + ('GT' + 'AVI CL') + '\ButterCream\target\release'), '<path-to-extracted-buttercreme-symbols-diag>')
            Write-Utf8File -Path (Join-Path $stDiag "PROFILING-FOR-TESTERS.md") -Content $guideTxt -CrLf
        }
        $profPs1Src = Join-Path $repoFull "scripts\profile\buttercream-profile.ps1"
        if (-not (Test-Path -LiteralPath $profPs1Src -PathType Leaf)) {
            $profPs1Src = Join-Path $repoFull "scripts\profile\buttercreme-profile.ps1"
        }
        if (Test-Path -LiteralPath $profPs1Src -PathType Leaf) {
            $profLeaf = [System.IO.Path]::GetFileName($profPs1Src)
            Patch-ProfilerScriptForRelease -SrcPath $profPs1Src -DestPath (Join-Path $stDiagProf $profLeaf)
        }
        $analyzePySrc = Join-Path $repoFull "scripts\profile\analyze_profile.py"
        if (Test-Path -LiteralPath $analyzePySrc -PathType Leaf) {
            Copy-Item -LiteralPath $analyzePySrc -Destination (Join-Path $stDiagProf "analyze_profile.py") -Force
        }

        # Double-check NO .pdb accidentally entered buttercreme-diag.zip!
        $strayPdbs = @(Get-ChildItem -LiteralPath $stDiag -Recurse -Filter "*.pdb" -File -ErrorAction SilentlyContinue)
        if ($strayPdbs.Count -gt 0) { throw "PDB leaked into buttercreme-diag.zip!" }

        Assert-PortabilityClean -StageDir $stDiag -PackageName "buttercreme-diag.zip"
        Assert-BinaryPrivacyClean -ExePath (Join-Path $stDiagBin "larp-diag.exe") -Label "buttercreme-diag.zip (bin\larp-diag.exe)"
        $diagZipPath = Join-Path $releaseOutDir "buttercreme-diag.zip"
        $diagAsset = New-CleanZip -SourceDir $stDiag -DestZip $diagZipPath
        $diagAsset | Add-Member -NotePropertyName "pdbGuid" -NotePropertyValue $diagSig.Signature
        Write-Host ("  [OK] {0,-34} {1,6:N2} MB  SHA256: {2}..." -f $diagAsset.file, $diagAsset.sizeMb, $diagAsset.sha256.Substring(0, 16)) -ForegroundColor Green
    } else {
        Write-Host "[4/6] Skipping buttercreme-diag.zip (slim release default; pass -IncludeDiag to bundle)." -ForegroundColor DarkGray
    }

    # ==========================================================================
    # [5/6] Package 4 & 5 (Opt-in -IncludeSymbols): Dev-Only Symbol PDB Archives
    # ==========================================================================
    $symbolsDiagAsset = $null
    $symbolsRelAsset = $null
    if ($wantSymbols) {
        Write-Host "[5/6] Packaging dev-only PDB symbol archive(s) (-IncludeSymbols)..." -ForegroundColor Cyan

        if ($hasDiag -and (Test-Path -LiteralPath $diagPdb -PathType Leaf)) {
            if ((Get-Item -LiteralPath $diagPdb).LastWriteTimeUtc -lt (Get-Item -LiteralPath $diagExe).LastWriteTimeUtc.AddSeconds(-5)) {
                Write-Warning "target\diag\larp.pdb is older than target\diag\larp.exe! Rebuild with -Build -IncludeDiag to guarantee symbol match."
            }
            $stSymD = Join-Path $stageBase "symbols-diag"
            New-Item -ItemType Directory -Path $stSymD -Force | Out-Null
            Copy-Item -LiteralPath $diagPdb -Destination (Join-Path $stSymD "larp.pdb") -Force
            $symInfo = @"
ButterCream - Diagnostic Symbols (Developer Use Only)
======================================================================
Release Tag : $Tag
Git Commit  : $gitCommit (branch: $gitBranch)
Packaged    : $packagedLocal
Binary      : bin\larp-diag.exe (from buttercreme-diag.zip)
PDB File    : larp.pdb
PDB ID      : $($diagSig.Signature)  (GUID: $($diagSig.Guid)  Age: $($diagSig.Age))

HOW TO SYMBOLIZE A TESTER'S ETW TRACE (trace.etl) FROM RELEASE ${Tag}:
----------------------------------------------------------------------
1. Extract this zip to a folder (e.g. C:\Symbols\ButterCream-$Tag-diag).
2. Extract the tester's ButterCream-PerfTrace-*.zip to <trace-dir>.
3. Run in PowerShell:

   `$env:_NT_SYMBOL_PATH = "C:\Symbols\ButterCream-$Tag-diag;srv*C:\Symbols*https://msdl.microsoft.com/download/symbols"
   & "C:\Program Files (x86)\Windows Kits\10\Windows Performance Toolkit\xperf.exe" -i "<trace-dir>\trace.etl" -symbols -o "<trace-dir>\etw_cpu.txt" -a profile -detail

(Or open <trace-dir>\trace.etl in Windows Performance Analyzer with the same _NT_SYMBOL_PATH.)
"@
            Write-Utf8File -Path (Join-Path $stSymD "symbol-info.txt") -Content $symInfo -CrLf
            $symDiagZip = Join-Path $releaseOutDir "buttercreme-symbols-diag.zip"
            $symbolsDiagAsset = New-CleanZip -SourceDir $stSymD -DestZip $symDiagZip
            $symbolsDiagAsset | Add-Member -NotePropertyName "pdbGuid" -NotePropertyValue $diagSig.Signature
            Write-Host ("  [OK] {0,-34} {1,6:N2} MB  SHA256: {2}... (PDB ID: {3})" -f $symbolsDiagAsset.file, $symbolsDiagAsset.sizeMb, $symbolsDiagAsset.sha256.Substring(0, 16), $diagSig.Signature) -ForegroundColor Green
        }

        if (Test-Path -LiteralPath $relPdb -PathType Leaf) {
            if ((Get-Item -LiteralPath $relPdb).LastWriteTimeUtc -lt (Get-Item -LiteralPath $relExe).LastWriteTimeUtc.AddSeconds(-5)) {
                Write-Warning "target\release\larp.pdb is older than target\release\larp.exe! Rebuild with -Build to guarantee symbol match."
            }
            $stSymR = Join-Path $stageBase "symbols-release"
            New-Item -ItemType Directory -Path $stSymR -Force | Out-Null
            Copy-Item -LiteralPath $relPdb -Destination (Join-Path $stSymR "larp.pdb") -Force
            $symInfoR = @"
ButterCream - Normal Release Symbols (Developer Use Only)
======================================================================
Release Tag : $Tag
Git Commit  : $gitCommit (branch: $gitBranch)
Packaged    : $packagedLocal
Binary      : bin\larp.exe (from Buttercream-Win11.zip)
PDB File    : larp.pdb
PDB ID      : $($relSig.Signature)  (GUID: $($relSig.Guid)  Age: $($relSig.Age))

Use _NT_SYMBOL_PATH="<extracted-dir>;srv*C:\Symbols*https://msdl.microsoft.com/download/symbols"
in xperf.exe, WPA, or WinDbg to symbolize crash dumps or ETW traces from Release $Tag.
"@
            Write-Utf8File -Path (Join-Path $stSymR "symbol-info.txt") -Content $symInfoR -CrLf
            $symRelZip = Join-Path $releaseOutDir "buttercreme-symbols-release.zip"
            $symbolsRelAsset = New-CleanZip -SourceDir $stSymR -DestZip $symRelZip
            $symbolsRelAsset | Add-Member -NotePropertyName "pdbGuid" -NotePropertyValue $relSig.Signature
            Write-Host ("  [OK] {0,-34} {1,6:N2} MB  SHA256: {2}... (PDB ID: {3})" -f $symbolsRelAsset.file, $symbolsRelAsset.sizeMb, $symbolsRelAsset.sha256.Substring(0, 16), $relSig.Signature) -ForegroundColor Green
        }
    } else {
        Write-Host "[5/6] Skipping dev PDB symbol zips (slim release default; pass -IncludeSymbols to bundle)." -ForegroundColor DarkGray
    }

    # ==========================================================================
    # [6/6] Write manifest.json, launcher-manifest.json, and UPLOAD-TO-GITHUB.txt
    # ==========================================================================
    Write-Host "[6/6] Generating manifest.json, launcher-manifest.json, and upload checklist..." -ForegroundColor Cyan

    $manifestObj = [ordered]@{
        schemaVersion   = 2
        tag             = $Tag
        version         = $Tag
        title           = "ButterCream $Tag"
        commit          = $gitCommit
        branch          = $gitBranch
        releasedAt      = $releasedAtIso
        notes           = if ($Notes) { $Notes } else { "ButterCream release $Tag ($gitCommit)." }
        launcherVersion = $LauncherVersion
        gameRepo        = $GameRepo
        assets          = [ordered]@{
            release        = $releaseAsset
            diag           = $diagAsset
            launcher       = $launcherAsset
            symbolsDiag    = $symbolsDiagAsset
            symbolsRelease = $symbolsRelAsset
        }
    }
    $manifestPath = Join-Path $releaseOutDir "manifest.json"
    Write-Utf8File -Path $manifestPath -Content ($manifestObj | ConvertTo-Json -Depth 6)
    & $signJsonFile $manifestPath "manifest.json"

    $uploadLines = New-Object System.Collections.Generic.List[string]
    $uploadLines.Add("======================================================================")
    $uploadLines.Add("  ButterCream Release $Tag - GitHub Release Upload Checklist")
    $uploadLines.Add("======================================================================")
    $uploadLines.Add("Target Repo : https://github.com/$GameRepo/releases/new?tag=$Tag")
    $uploadLines.Add("Git Commit  : $gitCommit ($gitBranch)")
    $uploadLines.Add("Packaged    : $packagedLocal")
    $uploadLines.Add("")
    $uploadLines.Add("FILES TO DRAG-AND-DROP ONTO GITHUB RELEASE '$Tag':")
    $uploadLines.Add("  1. manifest.json                      (required for launcher version picker & SHA-256)")
    $uploadLines.Add("  2. ButterCreme-Launcher.zip           (tiny ~$($launcherAsset.sizeMb) MB launcher to pass out to users)")
    $uploadLines.Add("  3. Buttercream-Win11.zip              ($($releaseAsset.sizeMb) MB - Normal release build)")
    if ($diagAsset) {
        $uploadLines.Add("  4. buttercreme-diag.zip               ($($diagAsset.sizeMb) MB - Opt-in diagnostic build + profiler, NO PDB)")
    }
    if ($symbolsDiagAsset) {
        $uploadLines.Add("  5. buttercreme-symbols-diag.zip       ($($symbolsDiagAsset.sizeMb) MB - Opt-in dev diag larp.pdb, ID $($diagSig.Signature))")
    }
    if ($symbolsRelAsset) {
        $uploadLines.Add("  6. buttercreme-symbols-release.zip    ($($symbolsRelAsset.sizeMb) MB - Opt-in dev release larp.pdb, ID $($relSig.Signature))")
    }
    $uploadLines.Add("")
    $uploadLines.Add("FOR LAUNCHER AUTO-UPDATES (https://github.com/$LauncherRepo/releases/new?tag=v$LauncherVersion):")
    $uploadLines.Add("  Upload 'launcher-manifest.json' + 'ButterCreme-Launcher.zip' (+ optional 'launcher-manifest.json.sig')")
    $uploadLines.Add("  to $LauncherRepo Releases (keep 'Set as the latest release' checked, NOT Pre-release)")
    if ($FallbackLauncherRepos -and $FallbackLauncherRepos.Count -gt 0) {
        $uploadLines.Add("  AND mirror identically to: $($FallbackLauncherRepos -join ', ')")
    }
    if ($FallbackGameRepos -and $FallbackGameRepos.Count -gt 0) {
        $uploadLines.Add("  GAME MIRROR(S): $($FallbackGameRepos -join ', ')")
    }
    $uploadLines.Add("")
    $uploadLines.Add("SHA-256 CHECKSUMS:")
    foreach ($a in @($launcherAsset, $releaseAsset, $diagAsset, $symbolsDiagAsset, $symbolsRelAsset)) {
        if ($a) {
            $uploadLines.Add(("  {0}  {1} ({2:N2} MB)" -f $a.sha256, $a.file, $a.sizeMb))
        }
    }
    Write-Utf8File -Path (Join-Path $releaseOutDir "UPLOAD-TO-GITHUB.txt") -Content ($uploadLines -join "`r`n") -CrLf

    Write-Host ""
    Write-Host "======================================================================" -ForegroundColor Green
    Write-Host "  SUCCESS! Release folder ready for upload:" -ForegroundColor Green
    Write-Host "    $releaseOutDir" -ForegroundColor White
    Write-Host ""
    Write-Host "  Share ONLY ButterCreme-Launcher.zip (~$([Math]::Round($launcherAsset.sizeBytes / 1KB, 0)) KB) with users," -ForegroundColor Cyan
    Write-Host "  and upload the zips + manifest.json to GitHub Release '$Tag'." -ForegroundColor Cyan
    Write-Host "  (All portability audits passed: 0 dev paths, 0 .lnk files, 0 PDBs in diag zip.)" -ForegroundColor Green
    Write-Host "======================================================================" -ForegroundColor Green
} finally {
    if (Test-Path -LiteralPath $stageBase) {
        Remove-Item -LiteralPath $stageBase -Recurse -Force -ErrorAction SilentlyContinue
    }
}
