<#
.SYNOPSIS
    Automated Packaging & GitHub Release Publisher for ButterCream Launcher.
    Run this whenever files under ButterCream-Launcher\launcher\ are updated:
      1. Validates PowerShell 5.1 AST syntax across all launcher scripts + runs launcher.ps1 -SelfTest
      2. Resolves/auto-bumps SemVer launcherVersion (if current version is already released) across
         launcher-config.json, launcher.ps1, and get-build.ps1
      3. Commits pending changes in ButterCream Launcher and creates annotated tag v<Version>
      4. Packages ButterCreme-Launcher.zip + launcher-manifest.json via Package-ButterCream-Release.ps1 -LauncherOnly
         and verifies the local manifest with get-build.ps1 -Action check-launcher-update
      5. Generates user-facing RELEASE-NOTES.md
      6. Pushes main --follow-tags to origin + backup-gtahub (+ local-backup/backup-d if configured) and publishes the --latest
         release identically to BOTH GitHub (edwardteach247/ButterCream-Launcher) and Forgejo mirror (git.gtahub.st)

.EXAMPLE
    # Auto-resolve version (uses current launcherVersion if unreleased, else bumps patch) and publish:
    .\Release-Launcher.ps1 -Highlights "ButterCream Espresso/Gold theme; 6 presets + Unlocked F10 mode; Save Manager & auto-backups"

    # Explicit minor bump (e.g. 2.2.0 -> 2.3.0) with credits:
    .\Release-Launcher.ps1 -Bump minor -Highlights "New feature A; Fixed issue B" -Credits "repoA/author"

    # Dry-run preview (modifies nothing; shows resolved version, steps, and RELEASE-NOTES.md preview):
    .\Release-Launcher.ps1 -Highlights "Preview item 1; Preview item 2" -DryRun
#>
[CmdletBinding()]
param(
    [string]$Version = "",

    [ValidateSet("patch", "minor", "major")]
    [string]$Bump = "patch",

    [string]$Notes = "",
    [string[]]$Highlights = @(),
    [string[]]$Credits = @(),
    [string]$ReleaseBodyFile = "",

    [string]$LauncherRepo = "edwardteach247/ButterCream-Launcher",
    [string]$GameRepo = "edwardteach247/ButterCream",
    [string]$MirrorRemote = "backup-gtahub",
    [string]$MirrorLauncherRepoUrl = "https://git.gtahub.st/edwearteach247/ButterCream_Launcher",
    [string]$MirrorGameRepoUrl = "https://git.gtahub.st/edwearteach247/ButterCream",
    [string]$OutRoot = "",
    [string]$SigningKeyPath = "",
    [string]$GenerateSigningKeyDir = "",

    [switch]$SkipSelfTest,
    [switch]$SkipViperGate,
    [switch]$SkipCommit,
    [switch]$SkipTag,
    [switch]$SkipPublish,
    [switch]$SkipMirror,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"
$swTotal = [System.Diagnostics.Stopwatch]::StartNew()
$repoRoot = (Resolve-Path $PSScriptRoot).Path
$workspaceRoot = Split-Path -Parent $repoRoot
if ([string]::IsNullOrWhiteSpace($OutRoot)) {
    $OutRoot = Join-Path $workspaceRoot "ButterCream-Release-Packages"
}
$packagerPs1 = Join-Path $repoRoot "Package-ButterCream-Release.ps1"
$mirrorPublishPs1 = Join-Path $repoRoot "Publish-ForgejoRelease.ps1"
$cfgPath = Join-Path $repoRoot "launcher\bin\launcher-config.json"
$launcherPs1 = Join-Path $repoRoot "launcher\bin\launcher.ps1"
$getBuildPs1 = Join-Path $repoRoot "launcher\bin\get-build.ps1"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Find-GitHubCli {
    $cmd = Get-Command gh -ErrorAction SilentlyContinue
    if ($cmd -and $cmd.Source) { return $cmd.Source }
    $candidates = @(
        "C:\Program Files\GitHub CLI\gh.exe",
        "C:\Program Files (x86)\GitHub CLI\gh.exe"
    )
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA "Programs\GitHub CLI\gh.exe")
    }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
            return $candidate
        }
    }
    return $null
}

function Expand-ListArg([string[]]$Items, [switch]$SplitComma) {
    $out = New-Object System.Collections.Generic.List[string]
    $sepPattern = if ($SplitComma) { '[;|,]' } else { '[;|]' }
    foreach ($raw in $Items) {
        if ([string]::IsNullOrWhiteSpace($raw)) { continue }
        foreach ($piece in ($raw -split $sepPattern)) {
            $trimmed = $piece.Trim()
            if (-not [string]::IsNullOrWhiteSpace($trimmed)) {
                [void]$out.Add($trimmed)
            }
        }
    }
    return $out.ToArray()
}

function Normalize-SemVer([string]$Raw) {
    $clean = $Raw.Trim()
    if ($clean.StartsWith("v") -or $clean.StartsWith("V")) {
        $clean = $clean.Substring(1)
    }
    if ($clean -notmatch '^(\d+)\.(\d+)\.(\d+)$') {
        throw "Invalid SemVer '$Raw' - expected MAJOR.MINOR.PATCH (e.g. 2.2.0 or v2.2.1)."
    }
    return $clean
}

function Step-SemVer([string]$Ver, [string]$BumpKind) {
    if ($Ver -notmatch '^(\d+)\.(\d+)\.(\d+)$') {
        throw "Cannot bump non-SemVer '$Ver'."
    }
    $maj = [int]$Matches[1]
    $min = [int]$Matches[2]
    $pat = [int]$Matches[3]
    switch ($BumpKind) {
        "major" { return ("{0}.0.0" -f ($maj + 1)) }
        "minor" { return ("{0}.{1}.0" -f $maj, ($min + 1)) }
        default { return ("{0}.{1}.{2}" -f $maj, $min, ($pat + 1)) }
    }
}

function Test-LocalGitTag([string]$TagName) {
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $hit = & git -c safe.directory=* -C $repoRoot tag -l $TagName 2>$null
        return (-not [string]::IsNullOrWhiteSpace(($hit -join "")))
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Test-GitHubReleaseExists([string]$GhPath, [string]$RepoSlug, [string]$TagName) {
    if (-not $GhPath) { return $false }
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        & $GhPath release view $TagName --repo $RepoSlug *> $null
        return ($LASTEXITCODE -eq 0)
    } finally {
        $ErrorActionPreference = $prevEap
    }
}

function Build-LauncherReleaseNotesMarkdown(
    [string]$ReleaseTag,
    [string]$VerNum,
    [string]$SummaryNotes,
    [string[]]$HighlightList,
    [string[]]$CreditList,
    [string]$LauncherRepoSlug,
    [string]$GameRepoSlug,
    [string]$MirrorLauncherUrl = "",
    [string]$MirrorGameUrl = ""
) {
    $sb = New-Object System.Text.StringBuilder

    [void]$sb.AppendLine('> **Heads up:** ButterCream is a **performance-focused** repo, not a visual-accuracy repo - expect graphical glitches in-game.')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('## What''s New in Launcher {0}' -f $ReleaseTag))
    [void]$sb.AppendLine('')
    if ($HighlightList -and $HighlightList.Count -gt 0) {
        foreach ($h in $HighlightList) {
            [void]$sb.AppendLine(('- {0}' -f $h))
        }
    } else {
        [void]$sb.AppendLine(('- {0}' -f $SummaryNotes))
    }
    [void]$sb.AppendLine('')

    [void]$sb.AppendLine('## Quickest Way to Get Started / Update')
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine(('- **Already have the launcher?** Open it and click the green **`Update {0}!`** button (or **Launcher Update...**) to auto-update in place while keeping your game path, builds, DLLs, and settings.' -f $ReleaseTag))
    [void]$sb.AppendLine(('- **Fresh install:** Download **`ButterCreme-Launcher.zip`** from the assets below (or [Latest Launcher Release](https://github.com/{0}/releases/latest)), extract anywhere, run **`ButterCream-Launcher.bat`**, install the latest game build from [{1}](https://github.com/{1}/releases/latest), point to your v1.0.2.1 game files, click **Download DLLs**, and hit **Launch**.' -f $LauncherRepoSlug, $GameRepoSlug))
    if (-not [string]::IsNullOrWhiteSpace($MirrorLauncherUrl)) {
        $mGamePart = if (-not [string]::IsNullOrWhiteSpace($MirrorGameUrl)) { (' | Game mirror: [{0}]({0}/releases)' -f $MirrorGameUrl.TrimEnd('/')) } else { '' }
        [void]$sb.AppendLine(('- **Backup mirror:** [{0}]({0}/releases){1}' -f $MirrorLauncherUrl.TrimEnd('/'), $mGamePart))
    }
    [void]$sb.AppendLine('')

    if ($CreditList -and $CreditList.Count -gt 0) {
        [void]$sb.AppendLine('## Credits')
        [void]$sb.AppendLine('')
        foreach ($c in $CreditList) {
            [void]$sb.AppendLine(('- {0}' -f $c))
        }
        [void]$sb.AppendLine('')
    }

    return $sb.ToString()
}

function Set-LauncherVersionInFiles([string]$NewVer) {
    # 1. launcher\bin\launcher-config.json
    $cfgRaw = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8
    $cfgObj = $cfgRaw | ConvertFrom-Json
    $changed = New-Object System.Collections.Generic.List[string]
    if ([string]$cfgObj.launcherVersion -ne $NewVer) {
        $cfgObj.launcherVersion = $NewVer
        $jsonOut = ($cfgObj | ConvertTo-Json -Depth 4) + "`r`n"
        [System.IO.File]::WriteAllText($cfgPath, $jsonOut, $utf8NoBom)
        [void]$changed.Add("launcher\bin\launcher-config.json")
    }

    # 2. Fallback default strings in launcher.ps1 and get-build.ps1 (ALWAYS preserve UTF-8 BOM for PS 5.1 safety!)
    $utf8Bom = New-Object System.Text.UTF8Encoding($true)
    foreach ($scriptPath in @($launcherPs1, $getBuildPs1)) {
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) { continue }
        $txt = [System.IO.File]::ReadAllText($scriptPath)
        $updated = [regex]::Replace($txt, '(launcherVersion\s*=\s*")\d+\.\d+\.\d+(")', ('${1}' + $NewVer + '${2}'), 1)
        if ($updated -ne $txt) {
            [System.IO.File]::WriteAllText($scriptPath, $updated, $utf8Bom)
            [void]$changed.Add($scriptPath.Substring($repoRoot.Length + 1))
        }
    }
    return $changed.ToArray()
}

function Test-LauncherBatchEntry([string]$LauncherRoot, [string]$Label = "launcher") {
    # 1. Verify all .bat/.cmd files under $LauncherRoot keep CRLF line endings
    $batFiles = @(Get-ChildItem -LiteralPath $LauncherRoot -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @(".bat", ".cmd") })
    foreach ($bf in $batFiles) {
        $raw = [System.IO.File]::ReadAllText($bf.FullName)
        if ($raw -match '(?<!\r)\n') {
            throw "Batch file $($bf.FullName) has bare LF line endings (must be CRLF)."
        }
    }

    # 2. Verify no-arg splash/fallback boot & arg pass-through from a hostile path with spaces, parens, &, and !
    $probeRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("bc-bat-test (1) & !v-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    $probeBin = Join-Path $probeRoot "bin"
    $probeOut = Join-Path $probeRoot "probe.txt"
    try {
        New-Item -ItemType Directory -Path $probeBin -Force | Out-Null
        foreach ($rel in @("ButterCream-Launcher.bat", "bin\launcher.bat")) {
            $src = Join-Path $LauncherRoot $rel
            if (Test-Path -LiteralPath $src -PathType Leaf) {
                Copy-Item -LiteralPath $src -Destination (Join-Path $probeRoot $rel) -Force
            }
        }
        $splashStub = 'param([switch]$LaunchLauncher,[string]$InitialStatus=""); [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $PSScriptRoot) "probe.txt"), ("SPLASH_OK Launch={0} Status={1} CWD={2}" -f $LaunchLauncher, $InitialStatus, (Get-Location).Path))'
        $launcherStub = 'param([switch]$SelfTest); if ($SelfTest) { Write-Output "ARGS_OK" } else { [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $PSScriptRoot) "probe.txt"), ("LAUNCHER_OK CWD={0}" -f (Get-Location).Path)) }'
        [System.IO.File]::WriteAllText((Join-Path $probeBin "splash.ps1"), $splashStub, $utf8NoBom)
        [System.IO.File]::WriteAllText((Join-Path $probeBin "launcher.ps1"), $launcherStub, $utf8NoBom)

        $waitProbe = {
            param([string]$ExpectPrefix)
            $deadline = [DateTime]::UtcNow.AddSeconds(6)
            while ([DateTime]::UtcNow -lt $deadline) {
                if (Test-Path -LiteralPath $probeOut -PathType Leaf) {
                    $txt = ([System.IO.File]::ReadAllText($probeOut)).Trim()
                    if ($txt.StartsWith($ExpectPrefix)) { return $txt }
                }
                Start-Sleep -Milliseconds 100
            }
            $got = if (Test-Path -LiteralPath $probeOut -PathType Leaf) { ([System.IO.File]::ReadAllText($probeOut)).Trim() } else { "<no output>" }
            throw "Batch entry smoke test ($Label) did not produce '$ExpectPrefix' within 6s (got: $got)"
        }

        # Case A: ButterCream-Launcher.bat (no args, splash.ps1 present)
        $entryBat = Join-Path $probeRoot "ButterCream-Launcher.bat"
        $p1 = Start-Process -FilePath $entryBat -WorkingDirectory $env:SystemRoot -PassThru -WindowStyle Hidden
        if (-not $p1.WaitForExit(6000)) { try { Stop-Process -Id $p1.Id -Force -ErrorAction SilentlyContinue } catch {}; throw "ButterCream-Launcher.bat no-arg timed out after 6s" }
        if ($p1.ExitCode -ne 0) { throw "ButterCream-Launcher.bat no-arg exited $($p1.ExitCode)" }
        $r1 = & $waitProbe "SPLASH_OK Launch=True"
        if ($r1 -notmatch [regex]::Escape("CWD=$probeRoot")) {
            throw "ButterCream-Launcher.bat did not set CWD to launcher root ($r1)"
        }
        Remove-Item -LiteralPath $probeOut -Force -ErrorAction SilentlyContinue

        # Case B: ButterCream-Launcher.bat (no args, splash.ps1 absent -> direct launcher.ps1 fallback)
        Remove-Item -LiteralPath (Join-Path $probeBin "splash.ps1") -Force
        $p2 = Start-Process -FilePath $entryBat -WorkingDirectory $env:SystemRoot -PassThru -WindowStyle Hidden
        if (-not $p2.WaitForExit(6000)) { try { Stop-Process -Id $p2.Id -Force -ErrorAction SilentlyContinue } catch {}; throw "ButterCream-Launcher.bat fallback timed out after 6s" }
        if ($p2.ExitCode -ne 0) { throw "ButterCream-Launcher.bat fallback exited $($p2.ExitCode)" }
        $r2 = & $waitProbe "LAUNCHER_OK"
        if ($r2 -notmatch [regex]::Escape("CWD=$probeRoot")) {
            throw "ButterCream-Launcher.bat fallback did not set CWD to launcher root ($r2)"
        }

        # Case C: Argument pass-through (-SelfTest)
        $r3 = (& $entryBat -SelfTest 2>&1 | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or $r3 -notmatch 'ARGS_OK') {
            throw "ButterCream-Launcher.bat -SelfTest arg pass-through failed (exit $LASTEXITCODE): $r3"
        }
    } finally {
        if (Test-Path -LiteralPath $probeRoot) {
            Remove-Item -LiteralPath $probeRoot -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function New-ManifestSigningKeyPair {
    param(
        [Parameter(Mandatory = $true)][string]$OutDir,
        [Parameter(Mandatory = $true)][string]$RepoRootPath
    )
    $resolvedOut = [System.IO.Path]::GetFullPath($OutDir).TrimEnd('\', '/')
    $resolvedRepo = [System.IO.Path]::GetFullPath($RepoRootPath).TrimEnd('\', '/')
    if ($resolvedOut.StartsWith($resolvedRepo, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to write private signing key inside git repository '$resolvedRepo'. Choose a folder outside git (e.g. %USERPROFILE%\\.buttercream-keys)."
    }
    if (-not (Test-Path -LiteralPath $resolvedOut -PathType Container)) {
        New-Item -ItemType Directory -Path $resolvedOut -Force | Out-Null
    }
    $kp = New-Object System.Security.Cryptography.CngKeyCreationParameters
    $kp.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
    $key = [System.Security.Cryptography.CngKey]::Create([System.Security.Cryptography.CngAlgorithm]::ECDsaP256, [NullString]::Value, $kp)
    try {
        $privB64 = [System.Convert]::ToBase64String($key.Export([System.Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob))
        $pubB64 = [System.Convert]::ToBase64String($key.Export([System.Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
        $privPath = Join-Path $resolvedOut "bc-manifest-ecdsa-p256.private.b64"
        $pubPath = Join-Path $resolvedOut "bc-manifest-ecdsa-p256.public.b64"
        [System.IO.File]::WriteAllText($privPath, ($privB64 + "`r`n"), $utf8NoBom)
        [System.IO.File]::WriteAllText($pubPath, ($pubB64 + "`r`n"), $utf8NoBom)
        return [PSCustomObject]@{ PrivateKeyPath = $privPath; PublicKeyPath = $pubPath; PublicKeyBase64 = $pubB64 }
    } finally {
        $key.Dispose()
    }
}

Push-Location -LiteralPath $repoRoot
try {
    if (-not [string]::IsNullOrWhiteSpace($GenerateSigningKeyDir)) {
        $pair = New-ManifestSigningKeyPair -OutDir $GenerateSigningKeyDir -RepoRootPath $repoRoot
        Write-Host "Generated CNG ECDSA-P256 manifest signing keypair OUTSIDE git:" -ForegroundColor Green
        Write-Host "  Private key (KEEP SECRET, NEVER COMMIT): $($pair.PrivateKeyPath)" -ForegroundColor Yellow
        Write-Host "  Public key file                        : $($pair.PublicKeyPath)" -ForegroundColor White
        Write-Host "  Pin into launcher\bin\launcher-config.json -> manifestPublicKey:" -ForegroundColor Cyan
        Write-Host "  $($pair.PublicKeyBase64)" -ForegroundColor Cyan
        Write-Host "  Sign releases with: -SigningKeyPath `"$($pair.PrivateKeyPath)`" (or env BUTTERCREAM_MANIFEST_SIGN_KEY)" -ForegroundColor Gray
        return
    }
    if (-not $SkipViperGate) {
        $modsPs1 = Join-Path $repoRoot "launcher\bin\mods.ps1"
        if (Test-Path -LiteralPath $modsPs1 -PathType Leaf) {
            . $modsPs1
            if (Get-Command Test-ViperFreshnessGate -ErrorAction SilentlyContinue) {
                $vg = Test-ViperFreshnessGate -RootDir (Join-Path $repoRoot "launcher") -BinDir (Join-Path $repoRoot "launcher\bin")
                foreach ($vw in @($vg.Warnings)) { Write-Warning ("[VIper Gate] " + $vw) }
                if (-not $vg.Ok) {
                    throw ("Automated VIper Freshness Gate FAILED: " + ($vg.Errors -join "; ") + " (pass -SkipViperGate only for offline override)")
                }
                Write-Host "  [OK] Automated VIper Freshness Gate passed." -ForegroundColor Green
            }
        }
    }
    if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf)) {
        throw "Missing launcher config: $cfgPath"
    }
    if (-not (Test-Path -LiteralPath $packagerPs1 -PathType Leaf)) {
        throw "Missing packager script: $packagerPs1"
    }
    if (-not [string]::IsNullOrWhiteSpace($ReleaseBodyFile) -and -not (Test-Path -LiteralPath $ReleaseBodyFile -PathType Leaf)) {
        throw "ReleaseBodyFile not found: $ReleaseBodyFile"
    }

    $ghExe = Find-GitHubCli
    $highlightList = Expand-ListArg $Highlights
    $creditList = Expand-ListArg $Credits -SplitComma

    $cfgCurrent = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $curVer = Normalize-SemVer ([string]$cfgCurrent.launcherVersion)

    # Resolve target version + tag (vX.Y.Z)
    $targetVer = ""
    if (-not [string]::IsNullOrWhiteSpace($Version)) {
        $targetVer = Normalize-SemVer $Version
    } else {
        $candTag = "v$curVer"
        $tagExistsLocal = (Test-LocalGitTag $candTag) -or (Test-LocalGitTag $curVer)
        $relExistsRemote = Test-GitHubReleaseExists $ghExe $LauncherRepo $candTag
        if (-not $tagExistsLocal -and -not $relExistsRemote) {
            # Current configured version (e.g. 2.2.0) has not been released yet - ship it!
            $targetVer = $curVer
        } else {
            $nextVer = Step-SemVer $curVer $Bump
            while ((Test-LocalGitTag "v$nextVer") -or (Test-LocalGitTag $nextVer) -or (Test-GitHubReleaseExists $ghExe $LauncherRepo "v$nextVer")) {
                $nextVer = Step-SemVer $nextVer "patch"
            }
            $targetVer = $nextVer
        }
    }
    $targetTag = "v$targetVer"
    $versionNeedsBump = ($targetVer -ne $curVer)

    if (-not $SkipTag -and (Test-LocalGitTag $targetTag)) {
        throw "Local git tag '$targetTag' already exists in $repoRoot! Pass a higher -Version or omit -Version to auto-bump."
    }
    if (-not $SkipPublish -and (Test-GitHubReleaseExists $ghExe $LauncherRepo $targetTag)) {
        throw "GitHub Release '$targetTag' already exists on $LauncherRepo! Pass a higher -Version or omit -Version to auto-bump."
    }

    $summaryNotes = if (-not [string]::IsNullOrWhiteSpace($Notes)) {
        $Notes.Trim()
    } elseif ($highlightList.Count -gt 0) {
        ($highlightList -join "; ")
    } else {
        "ButterCream Portable Launcher $targetTag."
    }

    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $branchName = ((& git -c safe.directory=* -C $repoRoot rev-parse --abbrev-ref HEAD 2>$null) | Select-Object -First 1)
    if ($branchName) { $branchName = $branchName.ToString().Trim() } else { $branchName = "main" }
    $dirtyLines = @(& git -c safe.directory=* -C $repoRoot status --porcelain 2>$null)
    $remotes = @(& git -c safe.directory=* -C $repoRoot remote 2>$null | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $ErrorActionPreference = $prevEap

    $releaseOutDir = Join-Path $OutRoot ("launcher-" + $targetTag)
    $releaseNotesPath = Join-Path $releaseOutDir "RELEASE-NOTES.md"

    Write-Host "======================================================================" -ForegroundColor Cyan
    Write-Host ("  ButterCream Launcher Packaging & Release Publisher" + $(if ($DryRun) { " [DRY-RUN]" } else { "" })) -ForegroundColor Cyan
    Write-Host "======================================================================" -ForegroundColor Cyan
    Write-Host "  Repo Dir    : $repoRoot" -ForegroundColor Gray
    Write-Host "  Branch      : $branchName  (uncommitted paths: $($dirtyLines.Count))" -ForegroundColor Gray
    Write-Host "  Version     : $curVer -> $targetVer  (tag: $targetTag$(if (-not $versionNeedsBump) { ', shipping unreleased current version' } else { ', auto-bumped' }))" -ForegroundColor White
    Write-Host "  Notes       : $summaryNotes" -ForegroundColor Gray
    if ($highlightList.Count -gt 0) {
        Write-Host "  Highlights  : $($highlightList -join ' | ')" -ForegroundColor Gray
    }
    Write-Host "  Credits     : $(if ($creditList.Count -gt 0) { $creditList -join ', ' } else { '(none - pass -Credits if porting from other repos in this tag)' })" -ForegroundColor Gray
    Write-Host "  Output Dir  : $releaseOutDir" -ForegroundColor Gray
    Write-Host "  GitHub Repo : $LauncherRepo  (publish: $(if ($SkipPublish) { 'SKIPPED' } else { 'YES (--latest, non-prerelease)' }))" -ForegroundColor White
    Write-Host "  Mirror Repo : $MirrorLauncherRepoUrl  (remote: $MirrorRemote, publish: $(if ($SkipPublish -or $SkipMirror) { 'SKIPPED' } else { 'YES' }))" -ForegroundColor White
    Write-Host "  GitHub CLI  : $(if ($ghExe) { $ghExe } else { '(NOT FOUND - install GitHub CLI or pass -SkipPublish)' })" -ForegroundColor $(if ($ghExe -or $SkipPublish) { "Gray" } else { "Yellow" })
    Write-Host ""

    if ($DryRun) {
        Write-Host "[DRY-RUN] Planned Steps:" -ForegroundColor Yellow
        Write-Host "  1.  PS 5.1 AST syntax check across all launcher *.ps1 files$(if (-not $SkipSelfTest) { ' + launcher.ps1 -SelfTest' } else { '' })"
        Write-Host "  2.  $(if ($versionNeedsBump) { "Sync launcherVersion -> $targetVer in launcher-config.json, launcher.ps1, get-build.ps1" } else { "launcherVersion already $targetVer (no file edit needed)" })"
        if (-not $SkipCommit) { Write-Host "  3a. git add -A; git commit (if working tree dirty)" }
        if (-not $SkipTag) { Write-Host "  3b. git tag -a $targetTag -m `"ButterCream Launcher $targetTag`"" }
        Write-Host "  4.  Package-ButterCream-Release.ps1 -LauncherOnly -Tag $targetTag -LauncherVersion $targetVer -Notes `"$summaryNotes`" -NoPause + local check-launcher-update test"
        Write-Host "  5.  Write $releaseNotesPath"
        if (-not $SkipPublish) {
            $syncExtras = @($remotes | Where-Object { $_ -in @('local-backup', 'backup-d') }) -join ', '
            Write-Host "  6a. git push origin $branchName --follow-tags$(if (-not $SkipMirror -and ($remotes -contains $MirrorRemote)) { " + $MirrorRemote" } else { '' })$(if ($syncExtras) { " (+ sync $syncExtras)" } else { '' })"
            Write-Host "  6b. gh release create $targetTag launcher-manifest.json ButterCreme-Launcher.zip --repo $LauncherRepo --title `"ButterCream Launcher $targetTag`" --notes-file RELEASE-NOTES.md --latest"
            if (-not $SkipMirror -and $MirrorLauncherRepoUrl) {
                Write-Host "  6c. Publish-ForgejoRelease.ps1 -RepoUrl $MirrorLauncherRepoUrl -Tag $targetTag (launcher-manifest.json + ButterCreme-Launcher.zip)"
            }
        } else {
            Write-Host "  6.  (GitHub + mirror push & release publish skipped via -SkipPublish)"
        }
        Write-Host ""
        Write-Host "[DRY-RUN] Preview of RELEASE-NOTES.md:" -ForegroundColor Yellow
        Write-Host "----------------------------------------------------------------------" -ForegroundColor DarkGray
        if (-not [string]::IsNullOrWhiteSpace($ReleaseBodyFile)) {
            Write-Host (Get-Content -LiteralPath $ReleaseBodyFile -Raw -Encoding UTF8)
        } else {
            Write-Host (Build-LauncherReleaseNotesMarkdown -ReleaseTag $targetTag -VerNum $targetVer -SummaryNotes $summaryNotes -HighlightList $highlightList -CreditList $creditList -LauncherRepoSlug $LauncherRepo -GameRepoSlug $GameRepo -MirrorLauncherUrl $MirrorLauncherRepoUrl -MirrorGameUrl $MirrorGameRepoUrl)
        }
        Write-Host "----------------------------------------------------------------------" -ForegroundColor DarkGray
        Write-Host "DRY-RUN OK." -ForegroundColor Green
        exit 0
    }

    # [1/6] Synchronize / bump launcherVersion FIRST so AST + SelfTest validate the exact files we ship!
    if ($versionNeedsBump) {
        Write-Host "[1/6] Updating launcherVersion to $targetVer..." -ForegroundColor Cyan
        $touched = Set-LauncherVersionInFiles $targetVer
        foreach ($tf in $touched) {
            Write-Host "  Updated: $tf" -ForegroundColor Gray
        }
    } else {
        Write-Host "[1/6] launcherVersion already set to $targetVer." -ForegroundColor Green
    }

    # [2/6] AST syntax check + GUI SelfTest AFTER version bump (ensures exact shipped bytes parse cleanly in PS 5.1)
    Write-Host "[2/6] Checking PowerShell 5.1 AST syntax across all launcher scripts..." -ForegroundColor Cyan
    $psFiles = @(Get-ChildItem -LiteralPath $repoRoot -Recurse -Filter "*.ps1" -File | Where-Object { $_.FullName -notmatch '\\\.git\\' })
    foreach ($pf in $psFiles) {
        $tok = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($pf.FullName, [ref]$tok, [ref]$errs)
        if ($errs.Count -gt 0) {
            $msg = ($errs | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join "; "
            throw "AST syntax error in $($pf.FullName): $msg"
        }
    }
    Write-Host "  [OK] $($psFiles.Count) PowerShell script(s) parsed with 0 syntax errors." -ForegroundColor Green

    if (-not $SkipSelfTest) {
        Write-Host "[2b/6] Running launcher.ps1 -SelfTest (on exact v$targetVer files)..." -ForegroundColor Cyan
        $stOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $launcherPs1 -SelfTest 2>&1
        $stExit = $LASTEXITCODE
        $stText = ($stOut | Out-String).Trim()
        if ($stExit -ne 0 -or $stText -notmatch 'GUI_SELFTEST_OK') {
            throw "launcher.ps1 -SelfTest failed (exit $stExit): $stText"
        }
        Write-Host "  [OK] $stText" -ForegroundColor Green
        Test-LauncherBatchEntry -LauncherRoot (Join-Path $repoRoot "launcher") -Label "source"
        Write-Host "  [OK] Batch entry-point smoke test passed (CRLF, no-arg splash, fallback, special-char path, args)." -ForegroundColor Green
    }

    # [3/6] Commit + annotated tag
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $dirtyNow = @(& git -c safe.directory=* -C $repoRoot status --porcelain 2>$null)
        if (-not $SkipCommit -and $dirtyNow.Count -gt 0) {
            Write-Host "[3a/6] Committing launcher changes ($($dirtyNow.Count) path(s))..." -ForegroundColor Cyan
            & git -c safe.directory=* -C $repoRoot add -A
            if ($LASTEXITCODE -ne 0) { throw "git add failed (exit $LASTEXITCODE)." }
            & git -c safe.directory=* -C $repoRoot commit -m ("release(launcher): $targetTag - $summaryNotes")
            if ($LASTEXITCODE -ne 0) { throw "git commit failed (exit $LASTEXITCODE)." }
        } else {
            Write-Host "[3a/6] Working tree already clean." -ForegroundColor Green
        }

        if (-not $SkipTag) {
            Write-Host "[3b/6] Creating annotated git tag '$targetTag'..." -ForegroundColor Cyan
            & git -c safe.directory=* -C $repoRoot tag -a $targetTag -m ("ButterCream Launcher $targetTag`n`n$summaryNotes")
            if ($LASTEXITCODE -ne 0) { throw "git tag failed (exit $LASTEXITCODE)." }
        }
        $headSha = ((& git -c safe.directory=* -C $repoRoot rev-parse --short HEAD 2>$null) | Select-Object -First 1).ToString().Trim()
    } finally {
        $ErrorActionPreference = $prevEap
    }

    # [4/6] Package standalone launcher update (~1 sec) + verify manifest
    Write-Host "[4/6] Packaging ButterCreme-Launcher.zip + launcher-manifest.json..." -ForegroundColor Cyan
    $pkgArgs = @{
        LauncherOnly    = $true
        Tag             = $targetTag
        LauncherVersion = $targetVer
        Notes           = $summaryNotes
        GameRepo        = $GameRepo
        LauncherRepo    = $LauncherRepo
        OutRoot         = $OutRoot
        NoPause         = $true
    }
    if (-not [string]::IsNullOrWhiteSpace($SigningKeyPath)) {
        $pkgArgs.SigningKeyPath = $SigningKeyPath
    }
    & $packagerPs1 @pkgArgs
    if ($LASTEXITCODE -ne 0) {
        throw "Package-ButterCream-Release.ps1 -LauncherOnly failed (exit $LASTEXITCODE)."
    }

    Write-Host "[4b/6] Verifying clean launcher zip, manifest & unpacked launcher SelfTest..." -ForegroundColor Cyan
    Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
    $launcherZipChk = Join-Path $releaseOutDir "ButterCreme-Launcher.zip"
    if (-not (Test-Path -LiteralPath $launcherZipChk -PathType Leaf)) {
        throw "Missing packaged launcher zip: $launcherZipChk"
    }
    $zipObj = [System.IO.Compression.ZipFile]::OpenRead($launcherZipChk)
    try {
        $zipEntryCount = $zipObj.Entries.Count
        $zipLeaks = New-Object System.Collections.Generic.List[string]
        foreach ($ze in $zipObj.Entries) {
            $zf = $ze.FullName.Replace('\', '/').TrimStart('/')
            $zLeaf = [System.IO.Path]::GetFileName($zf)
            if (($zf -match '(?i)(?:^|/)(?:profiles|logs|data|cache|mods|viper|runs|tmp)(?:/|$)') -or
                ($zLeaf -match '(?i)^(?:launcher-prefs\.json|game-dir\.txt|custom-presets\.json|installed-builds\.json|engine-switches\.txt|last-session\.json|pc-defaults-snapshot\.json|user\.env|user\.ps1|settings\.ini|menu_style\.ini|controls\.ini|f10-sync\.json)$') -or
                ($zLeaf -match '(?i)\.(?:log|dmp|etl|tmp|bak|lnk)$')) {
                $zipLeaks.Add($zf)
            }
        }
        if ($zipLeaks.Count -gt 0) {
            throw ("Clean launcher zip gate FAILED - runtime/user-state entry(ies) found inside ButterCreme-Launcher.zip: " + ($zipLeaks -join ", "))
        }
    } finally {
        $zipObj.Dispose()
    }
    Write-Host "  [OK] Clean launcher zip verified (0 runtime/user-state entries, $zipEntryCount files)." -ForegroundColor Green
    $chkRaw = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $getBuildPs1 -Action check-launcher-update -LocalSource $releaseOutDir 2>&1
    if ($LASTEXITCODE -ne 0) {
        throw "Local check-launcher-update verification failed: $chkRaw"
    }
    $chkText = ($chkRaw | Out-String)
    if ($chkText -notmatch [regex]::Escape($targetVer)) {
        throw "Local check-launcher-update did not report version $targetVer`: $chkText"
    }
    if (-not $SkipSelfTest) {
        $unpackedLauncherPs1 = Join-Path $releaseOutDir "launcher-unpacked\bin\launcher.ps1"
        $upOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File $unpackedLauncherPs1 -SelfTest 2>&1
        $upExit = $LASTEXITCODE
        $upText = ($upOut | Out-String).Trim()
        if ($upExit -ne 0 -or $upText -notmatch 'GUI_SELFTEST_OK') {
            throw "Packaged launcher-unpacked\bin\launcher.ps1 -SelfTest FAILED (exit $upExit): $upText"
        }
        Write-Host "  [OK] Packaged SelfTest: $upText" -ForegroundColor Green
        Test-LauncherBatchEntry -LauncherRoot (Join-Path $releaseOutDir "launcher-unpacked") -Label "packaged"
        Write-Host "  [OK] Packaged batch entry-point smoke test passed." -ForegroundColor Green
    }
    Write-Host "  [OK] Local auto-updater manifest check passed for v$targetVer." -ForegroundColor Green

    # [5/6] Write RELEASE-NOTES.md
    Write-Host "[5/6] Writing GitHub release notes..." -ForegroundColor Cyan
    if (-not [string]::IsNullOrWhiteSpace($ReleaseBodyFile)) {
        $bodyContent = Get-Content -LiteralPath $ReleaseBodyFile -Raw -Encoding UTF8
    } else {
        $bodyContent = Build-LauncherReleaseNotesMarkdown `
            -ReleaseTag $targetTag `
            -VerNum $targetVer `
            -SummaryNotes $summaryNotes `
            -HighlightList $highlightList `
            -CreditList $creditList `
            -LauncherRepoSlug $LauncherRepo `
            -GameRepoSlug $GameRepo `
            -MirrorLauncherUrl $MirrorLauncherRepoUrl `
            -MirrorGameUrl $MirrorGameRepoUrl
    }
    [System.IO.File]::WriteAllText($releaseNotesPath, $bodyContent, $utf8NoBom)
    Write-Host "  Saved: $releaseNotesPath" -ForegroundColor Gray

    # [6/6] Push branch + tag & publish --latest release to BOTH GitHub and Forgejo mirror
    $publishedUrl = ""
    $publishedMirrorUrl = ""
    if (-not $SkipPublish) {
        if (-not $ghExe) {
            throw "GitHub CLI (gh) not found. Install GitHub CLI (winget install GitHub.cli) and run 'gh auth login', or pass -SkipPublish."
        }
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = "Continue"
        try {
            & $ghExe auth status *> $null
            if ($LASTEXITCODE -ne 0) {
                throw "GitHub CLI is not authenticated. Run '& `"$ghExe`" auth login' and retry."
            }

            Write-Host "[6a/6] Pushing '$branchName' and tag '$targetTag' to origin..." -ForegroundColor Cyan
            & git -c safe.directory=* -C $repoRoot push origin $branchName --follow-tags
            if ($LASTEXITCODE -ne 0) {
                throw "git push origin $branchName --follow-tags failed (exit $LASTEXITCODE)."
            }
            if (-not $SkipMirror -and ($remotes -contains $MirrorRemote)) {
                Write-Host "[6a/6] Pushing '$branchName' and tag '$targetTag' to mirror '$MirrorRemote'..." -ForegroundColor Cyan
                & git -c safe.directory=* -C $repoRoot push $MirrorRemote $branchName --follow-tags
                if ($LASTEXITCODE -ne 0) {
                    throw "git push $MirrorRemote $branchName --follow-tags failed (exit $LASTEXITCODE)."
                }
                Write-Host "  [OK] Synced $MirrorRemote remote." -ForegroundColor Green
            }
            foreach ($localRem in @("local-backup", "backup-d")) {
                if ($remotes -contains $localRem) {
                    & git -c safe.directory=* -C $repoRoot push $localRem $branchName --follow-tags 2>$null
                    if ($LASTEXITCODE -eq 0) {
                        Write-Host "  [OK] Synced $localRem remote." -ForegroundColor Gray
                    }
                }
            }

            $assetPaths = @()
            foreach ($name in @("launcher-manifest.json", "ButterCreme-Launcher.zip", "launcher-manifest.json.sig")) {
                $fp = Join-Path $releaseOutDir $name
                if (Test-Path -LiteralPath $fp -PathType Leaf) {
                    $assetPaths += $fp
                }
            }
            if ($assetPaths.Count -lt 2) {
                throw "Expected launcher-manifest.json and ButterCreme-Launcher.zip in '$releaseOutDir'."
            }

            Write-Host "[6b/6] Publishing GitHub Release '$targetTag' on $LauncherRepo ($($assetPaths.Count) assets, --latest)..." -ForegroundColor Cyan
            $ghArgs = @("release", "create", $targetTag) + $assetPaths + @(
                "--repo", $LauncherRepo,
                "--title", "ButterCream Launcher $targetTag",
                "--notes-file", $releaseNotesPath,
                "--latest"
            )
            & $ghExe @ghArgs
            if ($LASTEXITCODE -ne 0) {
                throw "gh release create failed (exit $LASTEXITCODE)."
            }
            $publishedUrl = "https://github.com/$LauncherRepo/releases/tag/$targetTag"

            if (-not $SkipMirror -and -not [string]::IsNullOrWhiteSpace($MirrorLauncherRepoUrl)) {
                if (-not (Test-Path -LiteralPath $mirrorPublishPs1 -PathType Leaf)) {
                    throw "Missing Forgejo publisher helper: $mirrorPublishPs1"
                }
                Write-Host "[6c/6] Publishing Forgejo mirror release '$targetTag' on $MirrorLauncherRepoUrl..." -ForegroundColor Cyan
                & $mirrorPublishPs1 -RepoUrl $MirrorLauncherRepoUrl -Tag $targetTag -Title "ButterCream Launcher $targetTag" -NotesFile $releaseNotesPath -AssetPaths $assetPaths -VerifyLatestDownload
                if ($LASTEXITCODE -ne 0) {
                    throw "Forgejo mirror release publish failed (exit $LASTEXITCODE)."
                }
                $publishedMirrorUrl = "$($MirrorLauncherRepoUrl.TrimEnd('/'))/releases/tag/$targetTag"
            }
        } finally {
            $ErrorActionPreference = $prevEap
        }
    }

    Write-Host ""
    Write-Host "======================================================================" -ForegroundColor Green
    Write-Host ("  LAUNCHER RELEASE COMPLETE in {0:N1} s!" -f $swTotal.Elapsed.TotalSeconds) -ForegroundColor Green
    Write-Host "  Commit   : $headSha ($branchName)" -ForegroundColor White
    Write-Host "  Version  : $targetTag$(if ($publishedUrl) { ' (pushed + published --latest)' } else { ' (packaged locally)' })" -ForegroundColor White
    Write-Host "  Package  : $releaseOutDir" -ForegroundColor White
    if ($publishedUrl) {
        Write-Host "  Release  : $publishedUrl" -ForegroundColor Cyan
        Write-Host "  Manifest : https://github.com/$LauncherRepo/releases/latest/download/launcher-manifest.json" -ForegroundColor Gray
    }
    if ($publishedMirrorUrl) {
        Write-Host "  Mirror   : $publishedMirrorUrl" -ForegroundColor Cyan
        Write-Host "  MirrorMF : $($MirrorLauncherRepoUrl.TrimEnd('/'))/releases/latest/download/launcher-manifest.json" -ForegroundColor Gray
    }
    Write-Host "======================================================================" -ForegroundColor Green
} finally {
    Pop-Location
}
