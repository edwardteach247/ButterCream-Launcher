# ButterCream Multi-User Profiles & Portable User Settings Engine (launcher\bin\profiles.ps1)
# Dot-sourced by launcher.ps1. Pure PowerShell 5.1 (.NET Framework 4.8), 7-bit ASCII.
# Clean-room design inspired by multi-player profile separation (topicohunt/vodka-players, GPL-3.0).

$script:BcMaxProfiles = 24
$script:BcGlobalPrefKeys = @(
    "localReleaseSource",
    "showPrereleases",
    "bypassSetupTab",
    "setupSeen",
    "desktopShortcutAsked",
    "rebarWarningShown",
    "precompileHandledBuild",
    "firstLaunchPrecompileInfoShown",
    "skipNewBuildPrecompilePrompt",
    "ignoredDiagMismatchPair",
    "autoLiteDiagAfterCrash",
    "pendingLiteDiagProfile",
    "lastLiteDiagProfile",
    "liteDiagStutter",
    "liteDiagGpuCrash",
    "liteDiagHang",
    "autoOpenBugReportAfterDiag",
    "carryOverAsk"
)

$script:BcAllowedPictureKeys = @(
    "resolution", "monitor", "hdr", "hdr_tonemap",
    "upscaler", "upscaler_mode", "upscaler_sharpening",
    "frame_rate", "frame_cap", "frame_pacing",
    "frame_generation", "frame_generator", "reflex", "anti_lag2",
    "graphics", "ray_tracing", "reflection_resolution", "distant_rt_shadows",
    "texture_detail", "texture_cache",
    "first_person", "motion_blur",
    "fov_third_on_foot", "fov_third_vehicle", "fov_first_on_foot", "fov_first_vehicle",
    "draw_scale", "crowd_density", "traffic_density",
    "hud_placement", "hud_scale"
)

$script:BcAllowedUntestedKeys = @(
    "directional_shadow_quality", "global_illumination_quality",
    "reflection_quality", "volumetrics_quality",
    "ambient_lighting_quality", "particle_lighting_quality",
    "volumetrics_raymarch_quality", "volumetrics_raymarch_resolution_unclamped",
    "rt_local_shadows"
)

$script:BcAllowedMenuKeys = @(
    "console", "display_mode", "overlay_theme",
    "panel_style", "panel_corner", "prompts"
)

function Write-ProfileTextAtomic([string]$FilePath, [string]$Content) {
    $dir = Split-Path -Parent $FilePath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    if (Get-Command Write-TextFileAtomicWithRetry -ErrorAction SilentlyContinue) {
        [void](Write-TextFileAtomicWithRetry -FilePath $FilePath -Content $Content -MaxWaitMs 2000)
        return
    }
    $tmp = "$FilePath.tmp." + [guid]::NewGuid().ToString("N").Substring(0, 8)
    try {
        [System.IO.File]::WriteAllText($tmp, $Content, $utf8NoBom)
        Move-Item -LiteralPath $tmp -Destination $FilePath -Force -ErrorAction Stop
    } catch {
        if (Test-Path -LiteralPath $tmp -PathType Leaf) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        throw
    }
}

function Test-ValidProfileId([string]$ProfileId) {
    if ([string]::IsNullOrWhiteSpace($ProfileId)) { return $false }
    if ($ProfileId -eq "default") { return $true }
    return ($ProfileId -match '^[a-z0-9][a-z0-9\-_]{0,39}$' -and $ProfileId -notmatch '^(con|prn|aux|nul|com\d|lpt\d|_deleted)$')
}

function ConvertTo-ProfileSlug([string]$DisplayName) {
    $raw = ([string]$DisplayName).Trim().ToLowerInvariant()
    $slug = ($raw -replace '[^a-z0-9]+', '-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($slug)) { $slug = "player" }
    if ($slug.Length -gt 20) { $slug = $slug.Substring(0, 20).Trim('-') }
    $suffix = [guid]::NewGuid().ToString("N").Substring(0, 6)
    return "p-$slug-$suffix"
}

function Normalize-ProfileDisplayName([string]$RawName) {
    $clean = ([string]$RawName -replace '[\r\n\t\x00-\x1F\x7F]', ' ').Trim()
    $clean = ($clean -replace '\s+', ' ')
    if ($clean.Length -gt 32) { $clean = $clean.Substring(0, 32).Trim() }
    return $clean
}

function Get-ProfileRegistryPath([string]$RootDir) {
    return (Join-Path $RootDir "profiles.json")
}

function Get-ProfileRegistry([string]$RootDir) {
    $regPath = Get-ProfileRegistryPath $RootDir
    $nowIso = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    $defEntry = [PSCustomObject]@{
        id        = "default"
        name      = "Default"
        isDefault = $true
        createdAt = $nowIso
    }
    $reg = [PSCustomObject]@{
        schemaVersion   = 1
        activeProfileId = "default"
        profiles        = @($defEntry)
    }
    if (Test-Path -LiteralPath $regPath -PathType Leaf) {
        try {
            $parsed = ([System.IO.File]::ReadAllText($regPath)) | ConvertFrom-Json
            if ($parsed -and $parsed.profiles) {
                $list = New-Object System.Collections.Generic.List[object]
                $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($p in @($parsed.profiles)) {
                    $pidVal = if ($p.id) { ([string]$p.id).Trim().ToLowerInvariant() } else { "" }
                    if (-not (Test-ValidProfileId $pidVal)) { continue }
                    if (-not $seen.Add($pidVal)) { continue }
                    $nm = Normalize-ProfileDisplayName ([string]$p.name)
                    if ([string]::IsNullOrWhiteSpace($nm)) { $nm = if ($pidVal -eq "default") { "Default" } else { $pidVal } }
                    $list.Add([PSCustomObject]@{
                        id        = $pidVal
                        name      = $nm
                        isDefault = ($pidVal -eq "default" -or [bool]$p.isDefault)
                        createdAt = if ($p.createdAt) { [string]$p.createdAt } else { $nowIso }
                    })
                }
                if ($list.Count -gt 0) {
                    $act = if ($parsed.activeProfileId) { ([string]$parsed.activeProfileId).Trim().ToLowerInvariant() } else { "" }
                    $foundAct = $false
                    foreach ($it in $list) { if ($it.id -eq $act) { $foundAct = $true; break } }
                    if (-not $foundAct) { $act = $list[0].id }
                    $reg = [PSCustomObject]@{
                        schemaVersion   = 1
                        activeProfileId = $act
                        profiles        = $list.ToArray()
                    }
                }
            }
        } catch {}
    }
    return $reg
}

function Save-ProfileRegistry([string]$RootDir, $Registry) {
    $regPath = Get-ProfileRegistryPath $RootDir
    $json = $Registry | ConvertTo-Json -Depth 4
    Write-ProfileTextAtomic -FilePath $regPath -Content $json
}

function Get-ProfilePaths {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [string]$ProfileId = ""
    )
    $reg = Get-ProfileRegistry $RootDir
    $targetId = if (-not [string]::IsNullOrWhiteSpace($ProfileId)) { $ProfileId.Trim().ToLowerInvariant() } else { [string]$reg.activeProfileId }
    if (-not (Test-ValidProfileId $targetId)) { $targetId = "default" }
    $entry = $null
    foreach ($p in @($reg.profiles)) {
        if ($p.id -eq $targetId) { $entry = $p; break }
    }
    if (-not $entry) {
        $entry = @($reg.profiles)[0]
        $targetId = [string]$entry.id
    }
    $isDef = ($targetId -eq "default" -or [bool]$entry.isDefault)
    if ($isDef) {
        $profRoot = $RootDir
        $dataDir = Join-Path $RootDir "data"
        $titleDir = Join-Path $dataDir "7952987A"
        $prefsPath = Join-Path $RootDir "launcher-prefs.json"
        $ctrlPath = Join-Path $RootDir "controls.ini"
    } else {
        $profRoot = Join-Path $RootDir ("profiles\" + $targetId)
        $dataDir = Join-Path $profRoot "data"
        $titleDir = Join-Path $dataDir "7952987A"
        $prefsPath = Join-Path $profRoot "launcher-prefs.json"
        $ctrlPath = Join-Path $profRoot "controls.ini"
    }
    return [PSCustomObject]@{
        Id           = $targetId
        Name         = [string]$entry.name
        IsDefault    = $isDef
        ProfileRoot  = $profRoot
        DataDir      = $dataDir
        TitleDataDir = $titleDir
        SavesDir     = Join-Path $titleDir "saves"
        StorageDir   = Join-Path $titleDir "storage"
        SettingsIni  = Join-Path $titleDir "settings.ini"
        MenuStyleIni = Join-Path $titleDir "menu_style.ini"
        F10SyncFile  = Join-Path $dataDir "f10-sync.json"
        ControlsIni  = $ctrlPath
        PrefsFile    = $prefsPath
    }
}

function New-LauncherProfile {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$Name,
        [string]$CopySettingsFromId = ""
    )
    $cleanName = Normalize-ProfileDisplayName $Name
    if ([string]::IsNullOrWhiteSpace($cleanName)) {
        return [PSCustomObject]@{ Ok = $false; Error = "Profile name cannot be empty."; Profile = $null; Paths = $null }
    }
    $reg = Get-ProfileRegistry $RootDir
    if (@($reg.profiles).Count -ge $script:BcMaxProfiles) {
        return [PSCustomObject]@{ Ok = $false; Error = "Maximum of $($script:BcMaxProfiles) profiles reached."; Profile = $null; Paths = $null }
    }
    foreach ($ex in @($reg.profiles)) {
        if ($ex.name.Equals($cleanName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [PSCustomObject]@{ Ok = $false; Error = "A profile named '$cleanName' already exists."; Profile = $null; Paths = $null }
        }
    }
    $newId = ConvertTo-ProfileSlug $cleanName
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($ex in @($reg.profiles)) { $list.Add($ex) }
    $entry = [PSCustomObject]@{
        id        = $newId
        name      = $cleanName
        isDefault = $false
        createdAt = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    }
    $list.Add($entry)
    $reg.profiles = $list.ToArray()

    $profRoot = Join-Path $RootDir ("profiles\" + $newId)
    $dataDir = Join-Path $profRoot "data"
    $titleDir = Join-Path $dataDir "7952987A"
    $savesDir = Join-Path $titleDir "saves"
    $storageDir = Join-Path $titleDir "storage"
    New-Item -ItemType Directory -Path $savesDir, $storageDir -Force | Out-Null

    # Optionally copy ONLY settings & keybinds once (NEVER copy story saves or storage!)
    if (-not [string]::IsNullOrWhiteSpace($CopySettingsFromId)) {
        $srcPaths = Get-ProfilePaths -RootDir $RootDir -ProfileId $CopySettingsFromId
        if (Test-Path -LiteralPath $srcPaths.SettingsIni -PathType Leaf) {
            Copy-Item -LiteralPath $srcPaths.SettingsIni -Destination (Join-Path $titleDir "settings.ini") -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $srcPaths.MenuStyleIni -PathType Leaf) {
            Copy-Item -LiteralPath $srcPaths.MenuStyleIni -Destination (Join-Path $titleDir "menu_style.ini") -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $srcPaths.ControlsIni -PathType Leaf) {
            Copy-Item -LiteralPath $srcPaths.ControlsIni -Destination (Join-Path $profRoot "controls.ini") -Force -ErrorAction SilentlyContinue
        }
        if (Test-Path -LiteralPath $srcPaths.PrefsFile -PathType Leaf) {
            try {
                $srcPrefs = ([System.IO.File]::ReadAllText($srcPaths.PrefsFile)) | ConvertFrom-Json
                if ($srcPrefs) {
                    # Always clear custom savesDir so the new player starts with isolated saves!
                    if ($srcPrefs.PSObject.Properties['savesDir']) { $srcPrefs.savesDir = "" }
                    Write-ProfileTextAtomic -FilePath (Join-Path $profRoot "launcher-prefs.json") -Content ($srcPrefs | ConvertTo-Json -Depth 3)
                }
            } catch {}
        }
    }

    Save-ProfileRegistry -RootDir $RootDir -Registry $reg
    $newPaths = Get-ProfilePaths -RootDir $RootDir -ProfileId $newId
    return [PSCustomObject]@{ Ok = $true; Error = ""; Profile = $entry; Paths = $newPaths }
}

function Rename-LauncherProfile {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$ProfileId,
        [Parameter(Mandatory = $true)][string]$NewName
    )
    $cleanName = Normalize-ProfileDisplayName $NewName
    if ([string]::IsNullOrWhiteSpace($cleanName)) {
        return [PSCustomObject]@{ Ok = $false; Error = "Profile name cannot be empty." }
    }
    $reg = Get-ProfileRegistry $RootDir
    $target = $null
    foreach ($p in @($reg.profiles)) {
        if ($p.id -eq $ProfileId) { $target = $p; continue }
        if ($p.name.Equals($cleanName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [PSCustomObject]@{ Ok = $false; Error = "Another profile named '$cleanName' already exists." }
        }
    }
    if (-not $target) {
        return [PSCustomObject]@{ Ok = $false; Error = "Profile not found." }
    }
    # Renaming only updates the label in profiles.json - never moves saves or files!
    $target.name = $cleanName
    Save-ProfileRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = "" }
}

function Set-ActiveLauncherProfile {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$ProfileId
    )
    $reg = Get-ProfileRegistry $RootDir
    $found = $false
    foreach ($p in @($reg.profiles)) {
        if ($p.id -eq $ProfileId) { $found = $true; break }
    }
    if (-not $found) {
        return [PSCustomObject]@{ Ok = $false; Error = "Profile '$ProfileId' not found."; Paths = $null }
    }
    $reg.activeProfileId = $ProfileId
    Save-ProfileRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = ""; Paths = (Get-ProfilePaths -RootDir $RootDir -ProfileId $ProfileId) }
}

function Remove-LauncherProfile {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$ProfileId,
        [switch]$DeleteData
    )
    $reg = Get-ProfileRegistry $RootDir
    $all = @($reg.profiles)
    if ($all.Count -le 1) {
        return [PSCustomObject]@{ Ok = $false; Error = "Cannot delete the last remaining profile."; NextActiveId = [string]$reg.activeProfileId }
    }
    $target = $null
    $remaining = New-Object System.Collections.Generic.List[object]
    foreach ($p in $all) {
        if ($p.id -eq $ProfileId) { $target = $p } else { $remaining.Add($p) }
    }
    if (-not $target) {
        return [PSCustomObject]@{ Ok = $false; Error = "Profile not found."; NextActiveId = [string]$reg.activeProfileId }
    }
    if ($target.id -eq "default" -or [bool]$target.isDefault) {
        return [PSCustomObject]@{ Ok = $false; Error = "Cannot delete the Default profile (keeps existing saves safe). Rename it instead."; NextActiveId = [string]$reg.activeProfileId }
    }
    $profRoot = Join-Path $RootDir ("profiles\" + $target.id)
    $resolvedRoot = [System.IO.Path]::GetFullPath((Join-Path $RootDir "profiles")).TrimEnd('\', '/') + "\"
    $resolvedProf = [System.IO.Path]::GetFullPath($profRoot)
    if ($resolvedProf.StartsWith($resolvedRoot, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $profRoot -PathType Container)) {
        if ($DeleteData) {
            Remove-Item -LiteralPath $profRoot -Recurse -Force -ErrorAction SilentlyContinue
        } else {
            $archRoot = Join-Path $RootDir "profiles\_deleted"
            New-Item -ItemType Directory -Path $archRoot -Force | Out-Null
            $ts = Get-Date -Format "yyyyMMdd-HHmmss"
            $archDst = Join-Path $archRoot ($target.id + "-" + $ts)
            Move-Item -LiteralPath $profRoot -Destination $archDst -Force -ErrorAction SilentlyContinue
        }
    }
    $reg.profiles = $remaining.ToArray()
    if ($reg.activeProfileId -eq $target.id) {
        $reg.activeProfileId = [string]$remaining[0].id
    }
    Save-ProfileRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = ""; NextActiveId = [string]$reg.activeProfileId }
}

function Get-InGameBasePresetValues {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet("maxfps", "balanced", "seriess", "seriesx", "ps5pro", "maxsettings", "uma", "gtx1080")]
        [string]$PresetId
    )
    $pic = @{
        resolution            = "default"
        upscaler              = "default"
        upscaler_mode         = "default"
        frame_rate            = "default"
        frame_cap             = "default"
        frame_pacing          = "default"
        frame_generation      = "default"
        reflex                = "default"
        graphics              = "default"
        ray_tracing           = "default"
        reflection_resolution = "default"
        distant_rt_shadows    = "default"
        texture_detail        = "default"
        texture_cache         = "default"
        draw_scale            = "default"
        crowd_density         = "default"
        traffic_density       = "default"
    }
    $unt = @{
        directional_shadow_quality   = "default"
        global_illumination_quality  = "default"
        reflection_quality           = "default"
        volumetrics_quality          = "default"
        ambient_lighting_quality     = "default"
        particle_lighting_quality    = "default"
        volumetrics_raymarch_quality = "default"
        volumetrics_raymarch_resolution_unclamped = "default"
    }
    $menu = @{
        console      = "series-x"
        display_mode = "windowed"
    }
    $ov = @{
        resolution     = "default"
        keptMipsMb     = "auto"
        drawScale      = 100
        crowdDensity   = 100
        trafficDensity = 100
        streamBudgetMb = 0
        compact8GbAmd  = $false
        compact6Gb     = $false
    }

    switch ($PresetId) {
        "maxfps" {
            $menu.console = "series-s"
            $pic.resolution = "1280x720"
            $pic.upscaler_mode = "ultra performance"
            $pic.frame_rate = "144"
            $pic.reflex = "off"
            $ov.resolution = "1280x720"
        }
        "balanced" {
            $menu.console = "series-x"
            $pic.resolution = "2560x1440"
            $pic.upscaler_mode = "balanced"
            $pic.frame_rate = "144"
            $pic.reflex = "off"
            $ov.resolution = "2560x1440"
        }
        "seriess" {
            $menu.console = "series-s"
            $pic.resolution = "1920x1080"
        }
        "seriesx" {
            $menu.console = "series-x"
            $pic.resolution = "2560x1440"
        }
        "ps5pro" {
            $menu.console = "series-x"
            $pic.resolution = "3840x2160"
            $pic.upscaler_mode = "quality"
            $pic.frame_rate = "60"
            $pic.texture_detail = "full"
            $unt.reflection_quality = "ultra"
            $unt.full_reflections = "on"
            $unt.volumetrics_quality = "high"
            $unt.texture_streaming_quality = "high"
            $unt.ped_max_texture_quality = "ultra"
            $unt.ped_prop_max_texture_quality = "ultra"
            $unt.weapon_max_texture_quality = "high"
            $unt.vrs_enabled = "off"
            $ov.resolution = "3840x2160"
        }
        "maxsettings" {
            $menu.console = "series-x"
            $pic.resolution = "3840x2160"
            $pic.upscaler_mode = "quality"
            $pic.graphics = "ultra"
            $pic.ray_tracing = "full"
            $pic.reflection_resolution = "full"
            $pic.distant_rt_shadows = "on"
            $pic.texture_detail = "full"
            $unt.directional_shadow_quality = "ultra"
            $unt.global_illumination_quality = "ultra"
            $unt.reflection_quality = "ultra"
            $unt.volumetrics_quality = "ultra"
            $unt.ambient_lighting_quality = "ultra"
            $unt.particle_lighting_quality = "ultra"
            $unt.volumetrics_raymarch_quality = "ultra"
            $ov.resolution = "3840x2160"
        }
        "uma" {
            $menu.console = "series-s"
            $pic.resolution = "1280x720"
            $pic.upscaler = "fsr"
            $pic.upscaler_mode = "performance"
            $pic.ray_tracing = "reduced"
            $pic.texture_detail = "1 level down"
            $pic.texture_cache = "512mb"
            $ov.resolution = "1280x720"
            $ov.keptMipsMb = "512"
            $ov.compact6Gb = $true
        }
        "gtx1080" {
            $menu.console = "series-s"
            $pic.resolution = "1280x720"
            $pic.upscaler = "fsr"
            $pic.upscaler_mode = "performance"
            $pic.frame_rate = "30"
            $pic.ray_tracing = "off"
            $pic.texture_detail = "full"
            $pic.texture_cache = "1gb"
            $pic.draw_scale = "30%"
            $pic.crowd_density = "25%"
            $pic.traffic_density = "25%"
            $unt.directional_shadow_quality = "low"
            $unt.global_illumination_quality = "low"
            $unt.reflection_quality = "low"
            $unt.volumetrics_quality = "low"
            $unt.ambient_lighting_quality = "low"
            $unt.particle_lighting_quality = "low"
            $unt.volumetrics_raymarch_quality = "low"
            $unt.volumetrics_raymarch_resolution_unclamped = "off"
            $ov.resolution = "1280x720"
            $ov.keptMipsMb = "1024"
            $ov.drawScale = 50
            $ov.crowdDensity = 25
            $ov.trafficDensity = 25
        }
    }

    return [PSCustomObject]@{
        PresetId  = $PresetId
        Picture   = $pic
        Untested  = $unt
        Menu      = $menu
        Overrides = $ov
    }
}

function Test-SafeIniValue([string]$Val) {
    if ($null -eq $Val) { return $false }
    if ($Val.Length -gt 48) { return $false }
    if ($Val -match '[\r\n\t\x00-\x1F\x7F;=<>|&`$]') { return $false }
    return ($Val -match '^[A-Za-z0-9._%+\- ]*$')
}

function Export-UserSettingsBundle {
    param(
        [Parameter(Mandatory = $true)]$PrefsObj,
        [hashtable]$PictureMap = @{},
        [hashtable]$UntestedMap = @{},
        [hashtable]$MenuMap = @{}
    )
    # Strictly path-free & user-name-free portable JSON bundle (schemaVersion 2)
    $getP = {
        param([string]$K, $Fallback)
        if ($PrefsObj -and $PrefsObj.PSObject.Properties[$K] -and $null -ne $PrefsObj.$K) { return $PrefsObj.$K }
        return $Fallback
    }
    $picOut = [ordered]@{}
    foreach ($k in $script:BcAllowedPictureKeys) {
        if ($PictureMap -and $PictureMap.ContainsKey($k)) {
            $v = ([string]$PictureMap[$k]).Trim()
            if (-not [string]::IsNullOrWhiteSpace($v) -and $v -ine "default" -and (Test-SafeIniValue $v)) {
                $picOut[$k] = $v
            }
        }
    }
    $untOut = [ordered]@{}
    foreach ($k in $script:BcAllowedUntestedKeys) {
        if ($UntestedMap -and $UntestedMap.ContainsKey($k)) {
            $v = ([string]$UntestedMap[$k]).Trim()
            if (-not [string]::IsNullOrWhiteSpace($v) -and $v -ine "default" -and (Test-SafeIniValue $v)) {
                $untOut[$k] = $v
            }
        }
    }
    $menuOut = [ordered]@{}
    foreach ($k in $script:BcAllowedMenuKeys) {
        if ($MenuMap -and $MenuMap.ContainsKey($k)) {
            $v = ([string]$MenuMap[$k]).Trim()
            if (-not [string]::IsNullOrWhiteSpace($v) -and $v -ine "default" -and (Test-SafeIniValue $v)) {
                $menuOut[$k] = $v
            }
        }
    }
    $bundle = [ordered]@{
        schemaVersion = 2
        format        = "buttercream-user-settings"
        preset        = [string](& $getP "preset" "ingame")
        pipelineMode  = [string](& $getP "pipelineMode" "precompile")
        perfOverlay   = [bool](& $getP "perfOverlay" $true)
        overrides     = [ordered]@{
            resolution        = [string](& $getP "resolution" "default")
            keptMipsMb        = [string](& $getP "keptMipsMb" "auto")
            drawScale         = [Math]::Max(50, [Math]::Min(200, [int](& $getP "drawScale" 100)))
            crowdDensity      = [Math]::Max(0, [Math]::Min(150, [int](& $getP "crowdDensity" 100)))
            trafficDensity    = [Math]::Max(0, [Math]::Min(150, [int](& $getP "trafficDensity" 100)))
            fov               = [int](& $getP "fov" 0)
            streamBudgetMb    = [Math]::Max(0, [Math]::Min(16384, [int](& $getP "streamBudgetMb" 0)))
            overlayTheme      = [string](& $getP "overlayTheme" "buttercream")
            ultimateEdition   = [bool](& $getP "ultimateEdition" $false)
            viceCityPack      = [bool](& $getP "viceCityPack" $false)
            ultrawideEdgeHud  = [bool](& $getP "ultrawideEdgeHud" $false)
            enableMfgUnlocker = [bool](& $getP "enableMfgUnlocker" $false)
            compact8GbAmd     = [bool](& $getP "compact8GbAmd" $false)
        }
        inGame        = [ordered]@{
            picture  = $picOut
            untested = $untOut
            menu     = $menuOut
        }
    }
    return ($bundle | ConvertTo-Json -Depth 4)
}

function Import-UserSettingsBundle([string]$JsonText) {
    $fail = { param([string]$Msg) [PSCustomObject]@{ Ok = $false; Error = $Msg; Prefs = $null; Picture = @{}; Untested = @{}; Menu = @{}; Summary = "" } }
    if ([string]::IsNullOrWhiteSpace($JsonText)) { return (& $fail "Settings JSON is empty.") }
    if ($JsonText.Length -gt 65536) { return (& $fail "Settings file is too large (max 64 KB).") }
    $obj = $null
    try {
        $obj = $JsonText | ConvertFrom-Json -ErrorAction Stop
    } catch {
        return (& $fail "Invalid JSON syntax.")
    }
    if (-not $obj -or [string]$obj.format -ne "buttercream-user-settings") {
        return (& $fail "Not a ButterCream user settings file (expected format='buttercream-user-settings').")
    }
    $validPresets = @("maxfps", "balanced", "seriess", "seriesx", "maxsettings", "ps5pro", "uma", "ingame")
    $validPipes   = @("precompile", "fast")
    $validThemes  = @("buttercream", "velvet", "midnight", "obsidian", "frosting", "ingame")
    $validMips    = @("auto", "default", "256", "512", "1024", "2048", "4096", "-1")

    $prefsOut = @{}
    if ($obj.preset) {
        $pr = ([string]$obj.preset).Trim().ToLowerInvariant()
        if ($validPresets -notcontains $pr) { return (& $fail "Invalid preset '$pr'.") }
        $prefsOut["preset"] = $pr
    }
    if ($obj.pipelineMode) {
        $pm = ([string]$obj.pipelineMode).Trim().ToLowerInvariant()
        if ($validPipes -notcontains $pm) { return (& $fail "Invalid pipelineMode '$pm'.") }
        $prefsOut["pipelineMode"] = $pm
    }
    if ($null -ne $obj.perfOverlay) { $prefsOut["perfOverlay"] = [bool]$obj.perfOverlay }

    if ($obj.overrides) {
        $ov = $obj.overrides
        if ($ov.resolution) {
            $rv = ([string]$ov.resolution).Trim().ToLowerInvariant()
            if ($rv -ne "default" -and $rv -notmatch '^\d{3,4}x\d{3,4}$') { return (& $fail "Invalid resolution '$rv'.") }
            $prefsOut["resolution"] = $rv
        }
        if ($ov.keptMipsMb) {
            $kv = ([string]$ov.keptMipsMb).Trim().ToLowerInvariant()
            if ($validMips -notcontains $kv) { return (& $fail "Invalid keptMipsMb '$kv'.") }
            $prefsOut["keptMipsMb"] = $kv
        }
        if ($null -ne $ov.drawScale) { $prefsOut["drawScale"] = [Math]::Max(50, [Math]::Min(200, [int]$ov.drawScale)) }
        if ($null -ne $ov.crowdDensity) { $prefsOut["crowdDensity"] = [Math]::Max(0, [Math]::Min(150, [int]$ov.crowdDensity)) }
        if ($null -ne $ov.trafficDensity) { $prefsOut["trafficDensity"] = [Math]::Max(0, [Math]::Min(150, [int]$ov.trafficDensity)) }
        if ($null -ne $ov.fov) {
            $fv = [int]$ov.fov
            if ($fv -ne 0) { $fv = [Math]::Max(45, [Math]::Min(120, $fv)) }
            $prefsOut["fov"] = $fv
        }
        if ($null -ne $ov.streamBudgetMb) { $prefsOut["streamBudgetMb"] = [Math]::Max(0, [Math]::Min(16384, [int]$ov.streamBudgetMb)) }
        if ($ov.overlayTheme) {
            $tv = ([string]$ov.overlayTheme).Trim().ToLowerInvariant()
            if ($validThemes -notcontains $tv) { return (& $fail "Invalid overlayTheme '$tv'.") }
            $prefsOut["overlayTheme"] = $tv
        }
        foreach ($bk in @("ultimateEdition", "viceCityPack", "ultrawideEdgeHud", "enableMfgUnlocker", "compact8GbAmd")) {
            if ($null -ne $ov.$bk) { $prefsOut[$bk] = [bool]$ov.$bk }
        }
    }

    $picOut = @{}
    $untOut = @{}
    $menuOut = @{}
    if ($obj.inGame) {
        if ($obj.inGame.picture) {
            foreach ($prop in $obj.inGame.picture.PSObject.Properties) {
                $k = ([string]$prop.Name).Trim().ToLowerInvariant()
                $v = ([string]$prop.Value).Trim()
                if ($script:BcAllowedPictureKeys -contains $k -and (Test-SafeIniValue $v)) { $picOut[$k] = $v }
            }
        }
        if ($obj.inGame.untested) {
            foreach ($prop in $obj.inGame.untested.PSObject.Properties) {
                $k = ([string]$prop.Name).Trim().ToLowerInvariant()
                $v = ([string]$prop.Value).Trim()
                if ($script:BcAllowedUntestedKeys -contains $k -and (Test-SafeIniValue $v)) { $untOut[$k] = $v }
            }
        }
        if ($obj.inGame.menu) {
            foreach ($prop in $obj.inGame.menu.PSObject.Properties) {
                $k = ([string]$prop.Name).Trim().ToLowerInvariant()
                $v = ([string]$prop.Value).Trim()
                if ($script:BcAllowedMenuKeys -contains $k -and (Test-SafeIniValue $v)) { $menuOut[$k] = $v }
            }
        }
    }
    $sumParts = New-Object System.Collections.Generic.List[string]
    if ($prefsOut.ContainsKey("preset")) { $sumParts.Add("Preset: $($prefsOut['preset'])") }
    if ($picOut.Count -gt 0 -or $untOut.Count -gt 0 -or $menuOut.Count -gt 0) {
        $sumParts.Add("In-Game keys: $($picOut.Count + $untOut.Count + $menuOut.Count)")
    }
    if ($prefsOut.ContainsKey("resolution")) { $sumParts.Add("Res: $($prefsOut['resolution'])") }
    if ($prefsOut.ContainsKey("overlayTheme")) { $sumParts.Add("Theme: $($prefsOut['overlayTheme'])") }
    return [PSCustomObject]@{
        Ok       = $true
        Error    = ""
        Prefs    = $prefsOut
        Picture  = $picOut
        Untested = $untOut
        Menu     = $menuOut
        Summary  = ($sumParts -join "  |  ")
    }
}
