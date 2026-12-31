# ButterCream Multi-User Profiles & Portable User Settings Engine (launcher\bin\profiles.ps1)
# Dot-sourced by launcher.ps1. Pure PowerShell 5.1 (.NET Framework 4.8), 7-bit ASCII.
# Clean-room design inspired by multi-player profile separation (topicohunt/vodka-players, GPL-3.0).

$script:BcMaxProfiles = 24
$script:BcGlobalPrefKeys = @(
    "localReleaseSource", "showPrereleases", "bypassSetupTab", "welcomeChosen", "uiMode", "easyLastStep", "easyMaxUnlockedIdx", "setupSeen",
    "desktopShortcutAsked", "rebarWarningShown", "win10DevModeRebarWarningShown", "intelMicrocodeWarnedRev", "precompileHandledBuild",
    "firstLaunchPrecompileInfoShown", "skipNewBuildPrecompilePrompt",
    "ignoredDiagMismatchPair", "ignoredLauncherUpdateVersion", "ignoredInstallFolderWarnPath", "ignoredViperUpdateKeys", "autoLiteDiagAfterCrash", "pendingLiteDiagProfile",
    "lastLiteDiagProfile", "liteDiagStutter", "liteDiagGpuCrash", "liteDiagHang",
    "liteDiagCardTimesAll", "liteDiagHeavyD3d12", "diagTraceAdminEtw",
    "autoOpenBugReportAfterDiag", "carryOverAsk",
    "prewarmAfterUpdate", "bootAfterUpdatePrecompile",
    "precompileScope", "precompileScopeChosen", "precompileHandledScope",
    "showBenchmarkMaxFps",
    "customBuildEnabled", "customBuildDir"
)

$script:BcAllowedPictureKeys = @(
    "resolution", "monitor", "language", "hdr", "hdr_tonemap",
    "hdr_peak_brightness", "hdr_black_level", "hdr_brightness",
    "hdr_paper_white", "hdr_max_nits", "hdr_full_frame_nits", "hdr_min_nits",
    "hdr_peak_nits", "hdr_game_nits", "hdr_black_floor",
    "hdr_highlights", "hdr_shadows", "hdr_contrast", "hdr_saturation", "hdr_vignette",
    "exposure", "gamma",
    "upscaler", "fsr_version", "upscaler_mode", "upscaler_sharpening",
    "scaling_mode", "taa", "sync_interval",
    "frame_rate", "frame_cap", "frame_pacing",
    "frame_generation", "frame_generator", "dlss_mfg_unlock", "reflex", "anti_lag2",
    "graphics", "ray_tracing", "reflection_resolution", "full_size_reflections", "distant_rt_shadows",
    "fsr4_int8", "ray_reconstruction", "wronggpu_sr", "nvapi_cvv",
    "texture_detail", "texture_cache", "heat_haze",
    "first_person", "motion_blur", "motion_blur_limit", "motion_blur_scale",
    "fov_third_on_foot", "fov_third_vehicle", "fov_first_on_foot", "fov_first_vehicle",
    "draw_scale", "crowd_density", "traffic_density",
    "hud_placement", "hud_scale", "key_icons", "exit_game", "ds_trigger_strength"
)

$script:BcAllowedUntestedKeys = @(
    "directional_shadow_quality", "global_illumination_quality",
    "reflection_quality", "volumetrics_quality",
    "ambient_lighting_quality", "particle_lighting_quality",
    "volumetrics_lighting_quality", "volumetrics_raymarch_quality",
    "volumetrics_raymarch_resolution_unclamped",
    "rt_local_shadows", "rt_directional_shadows", "rt_lod_light_shadows", "rt_dynamic_shadows",
    "bvh_quality", "full_reflections", "raw_reflections", "mirror_quality",
    "local_shadow_quality", "shadow_soft_shadows", "shadow_long_shadows",
    "shadow_grass_shadows", "shadow_particle_shadows",
    "shadow_alpha_shadow_quality", "shadow_alpha_tinted_shadows",
    "directional_screen_space_shadow_quality", "world_height_shadow_quality",
    "lighting_quality", "particle_quality", "subsurface_scatter_quality",
    "alpha_transmission", "decoration_resolution_shift", "terrain_virtual_texture_quality",
    "lens_flares_screen_res_div_exponent",
    "tessellation", "texture_quality", "texture_streaming_quality", "max_tex_upgrades_per_frame",
    "tex_lod_scale_global", "tex_lod_scale_buildings", "tex_lod_scale_objects",
    "tex_lod_scale_hd", "tex_lod_scale_lod",
    "water_quality", "water_lighting_quality", "water_simulation_quality",
    "water_surface_wave_sim_quality", "water_tessellation_quality",
    "water_reflection_res_x", "water_reflection_res_y", "water_reflection_ssr",
    "decal_quality", "deepsurface_quality", "damage_models_enabled",
    "fur_display_quality", "hair_display_quality", "hair_simulation_quality", "hair_gpu_memory_budget",
    "tree_quality", "tree_tessellation_enabled", "imposter_quality",
    "grass_lod", "lod_scale", "small_cull_threshold", "pom_quality", "ssro_sample_count",
    "ped_max_texture_quality", "ped_prop_max_texture_quality",
    "vehicle_max_texture_quality", "vehicle_lod_bias", "vehicle_hd_count", "weapon_max_texture_quality",
    "map_msaa", "vrs_enabled", "timecycle_quality", "manual_mip_bias",
    "internal_sharpen", "sharpen_intensity",
    "async_compute_enabled", "transfer_queues_enabled",
    "ai_behavior_quality", "ai_components_quality", "ai_motion_quality", "ai_timeslicing_quality",
    "physics_quality"
)

$script:BcAllowedMenuKeys = @(
    "console", "display_mode", "stretch", "overlay_theme",
    "perf_overlay", "panel_style", "panel_corner", "panel_scale", "panel_opacity", "panel_color", "panel_small_detail",
    "prompts", "advisor", "ds_triggers", "upscaler_sharpener", "texture_sharpness", "color_filter",
    "native_input", "phone_touch",
    "dark_edges", "depth_of_field", "no_aim_vignette",
    "screenfx_vignette", "screenfx_grain", "screenfx_flares", "screenfx_ca",
    "luma_sharpen", "vibrance",
    "vsync", "present_vsync", "no_tearing",
    "ds_hid", "ds_speaker", "ds_speaker_route", "ds_haptics", "ds_bt_haptics", "controls_mode",
    "dlss_rr_preset", "dlss_rr_scale", "aniso_16",
    "rain_fix", "weather_fix",
    "frame_warp", "frame_warp_max_deg", "no_letterbox", "uw_cutscenes", "uw_map", "gamepad_hide_cursor",
    "kb_throttle_ramp", "mnk_enabled", "ds_wanted_lightbar", "xbox_view_tap_hold", "auto_sprint",
    "menu_key", "panel_key", "first_person_key", "edge_fnl", "edge_fnr", "menu_scale", "hide_pipeline_banner"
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
        [ValidateSet("vram4gb", "maxfps", "performance", "balanced", "seriess", "seriesx", "portwatch", "ps5pro", "ultra", "maxsettings", "uma", "gtx1080")]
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
        "vram4gb" {
            $menu.console = "series-s"
            $pic.resolution = "960x540"
            $pic.upscaler = "fsr"
            $pic.upscaler_mode = "ultra performance"
            $pic.frame_rate = "30"
            $pic.frame_cap = "30"
            $pic.frame_generation = "off"
            $pic.ray_tracing = "off"
            $pic.reflection_resolution = "half"
            $pic.distant_rt_shadows = "off"
            $pic.texture_detail = "3 levels down"
            $pic.texture_cache = "64mb"
            $pic.draw_scale = "20%"
            $pic.crowd_density = "0%"
            $pic.traffic_density = "0%"
            $pic.heat_haze = "off"
            $pic.motion_blur = "off"
            $vram4Unt = @{
                ped_max_texture_quality                   = "low"
                ped_prop_max_texture_quality              = "low"
                vehicle_max_texture_quality               = "low"
                weapon_max_texture_quality                = "low"
                terrain_virtual_texture_quality           = "low"
                texture_quality                           = "low"
                texture_streaming_quality                 = "low"
                max_tex_upgrades_per_frame                = "2"
                directional_shadow_quality                = "low"
                local_shadow_quality                      = "low"
                shadow_grass_shadows                      = "low"
                shadow_long_shadows                       = "off"
                shadow_particle_shadows                   = "off"
                shadow_alpha_shadow_quality               = "low"
                shadow_alpha_tinted_shadows               = "off"
                shadow_soft_shadows                       = "low"
                directional_screen_space_shadow_quality   = "0"
                world_height_shadow_quality               = "0"
                tree_quality                              = "low"
                tree_tessellation_enabled                 = "off"
                imposter_quality                          = "low"
                tessellation                              = "low"
                water_tessellation_quality                = "low"
                vehicle_hd_count                          = "0"
                vehicle_lod_bias                          = "1"
                grass_lod                                 = "0.25"
                lod_scale                                 = "0.25"
                small_cull_threshold                      = "4"
                ambient_lighting_quality                  = "low"
                global_illumination_quality               = "low"
                lighting_quality                          = "low"
                reflection_quality                        = "low"
                mirror_quality                            = "low"
                volumetrics_quality                       = "low"
                volumetrics_lighting_quality              = "low"
                volumetrics_raymarch_quality              = "low"
                volumetrics_raymarch_resolution_unclamped = "off"
                water_quality                             = "low"
                water_lighting_quality                    = "low"
                water_simulation_quality                  = "low"
                water_surface_wave_sim_quality            = "low"
                water_reflection_res_x                    = "256"
                water_reflection_res_y                    = "128"
                water_reflection_ssr                      = "off"
                particle_quality                          = "low"
                particle_lighting_quality                 = "low"
                subsurface_scatter_quality                = "low"
                alpha_transmission                        = "low"
                decal_quality                             = "low"
                deepsurface_quality                       = "low"
                damage_models_enabled                     = "off"
                fur_display_quality                       = "low"
                hair_display_quality                      = "low"
                hair_simulation_quality                   = "low"
                hair_gpu_memory_budget                    = "low"
                pom_quality                               = "low"
                ssro_sample_count                         = "1"
                decoration_resolution_shift               = "3"
                lens_flares_screen_res_div_exponent       = "4"
                timecycle_quality                         = "low"
                map_msaa                                  = "off"
                tex_lod_scale_global                      = "0.25"
                tex_lod_scale_buildings                   = "0.25"
                tex_lod_scale_objects                     = "0.25"
                tex_lod_scale_hd                          = "0.25"
                tex_lod_scale_lod                         = "0.5"
            }
            foreach ($vk in $vram4Unt.Keys) { $unt[$vk] = $vram4Unt[$vk] }
            $ov.resolution = "960x540"
            $ov.keptMipsMb = "64"
            $ov.drawScale = 20
            $ov.crowdDensity = 0
            $ov.trafficDensity = 0
            $ov.compact6Gb = $true
        }
        "maxfps" {
            $menu.console = "series-s"
            $pic.resolution = "1280x720"
            $pic.upscaler_mode = "ultra performance"
            $pic.reflection_resolution = "half"
            $pic.frame_rate = "144"
            $pic.reflex = "off"
            $unt.rt_directional_shadows = "medium"
            $ov.resolution = "1280x720"
        }
        "performance" {
            $menu.console = "series-s"
            $pic.resolution = "1920x1080"
            $pic.upscaler_mode = "balanced"
            $pic.texture_detail = "full"
            $pic.draw_scale = "70%"
            $pic.crowd_density = "50%"
            $pic.traffic_density = "50%"
            $pic.reflection_resolution = "half"
            $pic.frame_rate = "144"
            $pic.reflex = "off"
            $unt.rt_directional_shadows = "medium"
            $ov.resolution = "1920x1080"
            $ov.drawScale = 70
            $ov.crowdDensity = 50
            $ov.trafficDensity = 50
        }
        "balanced" {
            $menu.console = "series-x"
            $pic.resolution = "2560x1440"
            $pic.upscaler_mode = "quality"
            $pic.texture_detail = "full"
            $pic.draw_scale = "80%"
            $pic.crowd_density = "75%"
            $pic.traffic_density = "75%"
            $pic.reflection_resolution = "full"
            $pic.frame_rate = "60"
            $pic.reflex = "off"
            $unt.rt_directional_shadows = "medium"
            $ov.resolution = "2560x1440"
            $ov.drawScale = 80
            $ov.crowdDensity = 75
            $ov.trafficDensity = 75
        }
        "seriess" {
            $menu.console = "series-s"
            $pic.resolution = "1920x1080"
            $pic.reflection_resolution = "full"
            $unt.rt_directional_shadows = "medium"
        }
        "seriesx" {
            $menu.console = "series-x"
            $pic.resolution = "3840x2160"
            $pic.reflection_resolution = "full"
            $unt.rt_directional_shadows = "medium"
        }
        "portwatch" {
            $menu.console = "series-x"
            $menu.display_mode = "borderless"
            $pic.resolution = "3840x2160"
            $pic.upscaler = "dlss"
            $pic.upscaler_mode = "quality"
            $pic.frame_generation = "off"
            $ov.resolution = "3840x2160"
        }
        "ps5pro" {
            $menu.console = "series-x"
            $pic.resolution = "3840x2160"
            $pic.upscaler_mode = "quality"
            $pic.frame_rate = "60"
            $pic.frame_generation = "off"
            $pic.motion_blur = "off"
            $pic.texture_detail = "full"
            $pic.reflection_resolution = "full"
            $pic.full_size_reflections = "on"
            $unt.bvh_quality = "ultra"
            $unt.rt_directional_shadows = "medium"
            $unt.rt_lod_light_shadows = "on"
            $unt.rt_dynamic_shadows = "on"
            $unt.global_illumination_quality = "high"
            $unt.reflection_quality = "ultra"
            $unt.mirror_quality = "high"
            $unt.directional_shadow_quality = "medium"
            $unt.local_shadow_quality = "low"
            $unt.shadow_soft_shadows = "low"
            $unt.directional_screen_space_shadow_quality = "1"
            $unt.desired_fps = "60"
            $unt.graphics_quality_preset = "3"
            $unt.lighting_quality = "high"
            $unt.particle_quality = "high"
            $unt.subsurface_scatter_quality = "high"
            $unt.tessellation = "high"
            $unt.texture_quality = "high"
            $unt.volumetrics_quality = "high"
            $unt.water_quality = "high"
            $unt.async_compute_enabled = "on"
            $unt.damage_models_enabled = "on"
            $unt.decal_quality = "high"
            $unt.decoration_resolution_shift = "0"
            $unt.deepsurface_quality = "high"
            $unt.fur_display_quality = "high"
            $unt.hair_gpu_memory_budget = "high"
            $unt.hair_simulation_quality = "high"
            $unt.texture_streaming_quality = "high"
            $unt.ped_max_texture_quality = "ultra"
            $unt.ped_prop_max_texture_quality = "ultra"
            $unt.pom_quality = "high"
            $unt.shadow_alpha_shadow_quality = "high"
            $unt.shadow_alpha_tinted_shadows = "on"
            $unt.shadow_grass_shadows = "high"
            $unt.shadow_long_shadows = "on"
            $unt.shadow_particle_shadows = "on"
            $unt.tree_tessellation_enabled = "on"
            $unt.vehicle_max_texture_quality = "ultra"
            $unt.vehicle_hd_count = "2"
            $unt.volumetrics_lighting_quality = "medium"
            $unt.volumetrics_raymarch_resolution_unclamped = "on"
            $unt.water_lighting_quality = "high"
            $unt.water_simulation_quality = "high"
            $unt.water_surface_wave_sim_quality = "high"
            $unt.weapon_max_texture_quality = "high"
            $unt.map_msaa = "on"
            $unt.vrs_enabled = "off"
            $unt.timecycle_quality = "medium"
            $ov.resolution = "3840x2160"
        }
        "ultra" {
            $menu.console = "series-x"
            $pic.resolution = "3840x2160"
            $pic.upscaler_mode = "quality"
            $pic.frame_rate = "144"
            $pic.reflex = "off"
            $pic.graphics = "ultra"
            $pic.ray_tracing = "full"
            $pic.reflection_resolution = "full"
            $pic.distant_rt_shadows = "on"
            $pic.texture_detail = "full"
            $unt.directional_shadow_quality = "low"
            $unt.local_shadow_quality = "low"
            $unt.global_illumination_quality = "ultra"
            $unt.reflection_quality = "ultra"
            $unt.volumetrics_quality = "ultra"
            $unt.ambient_lighting_quality = "ultra"
            $unt.particle_lighting_quality = "ultra"
            $unt.volumetrics_raymarch_quality = "ultra"
            $unt.hair_display_quality = "ultra"
            $unt.bvh_quality = "ultra"
            $unt.shadow_alpha_shadow_quality = "high"
            $unt.terrain_virtual_texture_quality = "high"
            $ov.resolution = "3840x2160"
        }
        "maxsettings" {
            $menu.console = "series-x"
            $pic.resolution = "3840x2160"
            $pic.upscaler_mode = "native"
            $pic.frame_rate = "uncapped"
            $pic.reflex = "off"
            $pic.ray_tracing = "full"
            $pic.reflection_resolution = "full"
            $pic.distant_rt_shadows = "on"
            $pic.texture_detail = "full"
            $pic.texture_cache = "no cap"
            $pic.draw_scale = "150%"
            $pic.crowd_density = "150%"
            $pic.traffic_density = "150%"
            $pic.scaling_mode = "1/1"
            $unt.directional_shadow_quality = "low"
            $unt.local_shadow_quality = "low"
            $unt.shadow_alpha_shadow_quality = "high"
            $unt.terrain_virtual_texture_quality = "high"
            $unt.bvh_quality = "ultra+"
            $unt.global_illumination_quality = "ultra"
            $unt.reflection_quality = "ultra"
            $unt.volumetrics_quality = "ultra"
            $unt.ambient_lighting_quality = "ultra"
            $unt.particle_lighting_quality = "ultra"
            $unt.volumetrics_raymarch_quality = "ultra"
            $unt.hair_display_quality = "ultra"
            $unt.lighting_quality = "ultra"
            $unt.mirror_quality = "ultra"
            $unt.particle_quality = "ultra"
            $unt.subsurface_scatter_quality = "ultra"
            $unt.tessellation = "ultra"
            $unt.texture_quality = "ultra"
            $unt.water_quality = "ultra"
            $unt.alpha_transmission = "ultra"
            $unt.decal_quality = "ultra"
            $unt.deepsurface_quality = "ultra"
            $unt.fur_display_quality = "ultra"
            $unt.hair_gpu_memory_budget = "ultra"
            $unt.hair_simulation_quality = "ultra"
            $unt.texture_streaming_quality = "ultra"
            $unt.ped_max_texture_quality = "ultra"
            $unt.ped_prop_max_texture_quality = "ultra"
            $unt.pom_quality = "ultra"
            $unt.rt_directional_shadows = "ultra"
            $unt.rt_local_shadows = "ultra"
            $unt.shadow_grass_shadows = "ultra"
            $unt.shadow_soft_shadows = "ultra"
            $unt.tree_quality = "ultra"
            $unt.imposter_quality = "ultra"
            $unt.vehicle_max_texture_quality = "ultra"
            $unt.volumetrics_lighting_quality = "ultra"
            $unt.water_lighting_quality = "ultra"
            $unt.water_simulation_quality = "ultra"
            $unt.water_surface_wave_sim_quality = "ultra"
            $unt.water_tessellation_quality = "ultra"
            $unt.weapon_max_texture_quality = "ultra"
            $unt.timecycle_quality = "ultra"
            $unt.ai_behavior_quality = "ultra"
            $unt.ai_components_quality = "ultra"
            $unt.ai_motion_quality = "ultra"
            $unt.ai_timeslicing_quality = "ultra"
            $unt.physics_quality = "ultra"
            $unt.graphics_quality_preset = "3"
            $unt.desired_fps = "144"
            $unt.directional_screen_space_shadow_quality = "1"
            $unt.world_height_shadow_quality = "1"
            $unt.async_compute_enabled = "on"
            $unt.damage_models_enabled = "on"
            $unt.rt_lod_light_shadows = "on"
            $unt.rt_dynamic_shadows = "on"
            $unt.shadow_alpha_tinted_shadows = "on"
            $unt.shadow_long_shadows = "on"
            $unt.shadow_particle_shadows = "on"
            $unt.transfer_queues_enabled = "on"
            $unt.tree_tessellation_enabled = "on"
            $unt.volumetrics_raymarch_resolution_unclamped = "on"
            $unt.water_reflection_ssr = "on"
            $unt.map_msaa = "on"
            $unt.vrs_enabled = "off"
            $unt.decoration_resolution_shift = "0"
            $unt.lens_flares_screen_res_div_exponent = "0"
            $unt.small_cull_threshold = "0"
            $unt.vehicle_lod_bias = "-1"
            $unt.grass_lod = "4"
            $unt.lod_scale = "4"
            $unt.max_tex_upgrades_per_frame = "40"
            $unt.ssro_sample_count = "8"
            $unt.vehicle_hd_count = "8"
            $unt.water_reflection_res_x = "2048"
            $unt.water_reflection_res_y = "1024"
            $ov.resolution = "3840x2160"
            $ov.keptMipsMb = "-1"
            $ov.drawScale = 150
            $ov.crowdDensity = 150
            $ov.trafficDensity = 150
        }
        "uma" {
            $menu.console = "series-s"
            $pic.resolution = "1280x720"
            $pic.upscaler = "fsr"
            $pic.upscaler_mode = "performance"
            $pic.ray_tracing = "reduced"
            $pic.reflection_resolution = "half"
            $pic.texture_detail = "1 level down"
            $pic.texture_cache = "512mb"
            $ov.resolution = "1280x720"
            $ov.keptMipsMb = "512"
            $ov.compact6Gb = $true
        }
        "gtx1080" {
            $menu.console = "series-s"
            $pic.resolution = "1920x1080"
            $pic.upscaler = "fsr"
            $pic.upscaler_mode = "ultra performance"
            $pic.upscaler_sharpening = "0.3"
            $pic.sync_interval = "1"
            $pic.reflex = "on"
            $pic.frame_rate = "30"
            $pic.frame_cap = "30"
            $pic.ray_tracing = "off"
            $pic.distant_rt_shadows = "off"
            $pic.reflection_resolution = "half"
            $pic.full_size_reflections = "off"
            $pic.texture_detail = "1 level down"
            $pic.texture_cache = "512mb"
            $pic.draw_scale = "20%"
            $pic.crowd_density = "25%"
            $pic.traffic_density = "25%"
            $pic.heat_haze = "off"
            $pic.motion_blur = "off"
            $gtxUnt = @{
                ped_max_texture_quality                   = "medium"
                ped_prop_max_texture_quality              = "medium"
                vehicle_max_texture_quality               = "medium"
                weapon_max_texture_quality                = "medium"
                terrain_virtual_texture_quality           = "low"
                directional_shadow_quality                = "low"
                local_shadow_quality                      = "low"
                shadow_grass_shadows                      = "low"
                shadow_long_shadows                       = "off"
                shadow_particle_shadows                   = "off"
                shadow_alpha_shadow_quality               = "low"
                shadow_alpha_tinted_shadows               = "off"
                shadow_soft_shadows                       = "low"
                directional_screen_space_shadow_quality   = "0"
                world_height_shadow_quality               = "0"
                tree_quality                              = "low"
                tree_tessellation_enabled                 = "off"
                imposter_quality                          = "low"
                tessellation                              = "low"
                water_tessellation_quality                = "low"
                vehicle_hd_count                          = "0"
                vehicle_lod_bias                          = "1"
                grass_lod                                 = "0.25"
                lod_scale                                 = "0.25"
                small_cull_threshold                      = "4"
                ambient_lighting_quality                  = "low"
                global_illumination_quality               = "low"
                lighting_quality                          = "low"
                reflection_quality                        = "low"
                mirror_quality                            = "low"
                volumetrics_quality                       = "low"
                volumetrics_lighting_quality              = "low"
                volumetrics_raymarch_quality              = "low"
                volumetrics_raymarch_resolution_unclamped = "off"
                water_quality                             = "low"
                water_lighting_quality                    = "low"
                water_simulation_quality                  = "low"
                water_surface_wave_sim_quality            = "low"
                water_reflection_res_x                    = "256"
                water_reflection_res_y                    = "128"
                water_reflection_ssr                      = "off"
                particle_quality                          = "low"
                particle_lighting_quality                 = "low"
                subsurface_scatter_quality                = "low"
                alpha_transmission                        = "low"
                decal_quality                             = "low"
                deepsurface_quality                       = "low"
                damage_models_enabled                     = "off"
                fur_display_quality                       = "low"
                hair_display_quality                      = "low"
                hair_simulation_quality                   = "low"
                hair_gpu_memory_budget                    = "low"
                pom_quality                               = "low"
                ssro_sample_count                         = "1"
                decoration_resolution_shift               = "3"
                lens_flares_screen_res_div_exponent       = "4"
                timecycle_quality                         = "low"
                map_msaa                                  = "off"
            }
            foreach ($gk in $gtxUnt.Keys) { $unt[$gk] = $gtxUnt[$gk] }
            $ov.resolution = "1920x1080"
            $ov.keptMipsMb = "512"
            $ov.drawScale = 20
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
            drawScale         = [Math]::Max(20, [Math]::Min(200, [int](& $getP "drawScale" 100)))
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
            compact6Gb        = [bool](& $getP "compact6Gb" $false)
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
    $validPresets = @("vram4gb", "maxfps", "performance", "balanced", "seriess", "seriesx", "portwatch", "ultra", "maxsettings", "ps5pro", "uma", "gtx1080", "ingame")
    $validPipes   = @("precompile", "fast")
    $validThemes  = if ($script:BcAllThemeKeys) { $script:BcAllThemeKeys } else { @("buttercream", "buttercream_bright", "buttercream_dark", "tokyo_hc", "vice_city", "matrix", "velvet", "midnight", "obsidian", "frosting", "ingame") }
    $validMips    = @("auto", "default", "64", "256", "512", "1024", "2048", "4096", "-1")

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
        if ($null -ne $ov.drawScale) { $prefsOut["drawScale"] = [Math]::Max(20, [Math]::Min(200, [int]$ov.drawScale)) }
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
        foreach ($bk in @("ultimateEdition", "viceCityPack", "ultrawideEdgeHud", "enableMfgUnlocker", "compact8GbAmd", "compact6Gb")) {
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

# ==============================================================================
# Custom Graphics Presets, Sparse Draft Overrides & BC2 Share Codes (V2)
# Standard presets are immutable; user tweaks are stored sparsely against a base.
# ==============================================================================
$script:BcMaxCustomPresets = 32
$script:BcStandardPresetIds = @("vram4gb", "uma", "gtx1080", "maxfps", "performance", "seriess", "balanced", "seriesx", "portwatch", "ps5pro", "ultra", "maxsettings")
$script:BcAllowedExtraPresetKeys = @(
    "rt_minimize_memory", "low_vram_mode", "uma_mode", "slim_vram_reserve", "vram_trim",
    "stream_budget_mb", "ram_budget_mb",
    "dlss_preset", "rr_raw", "dlss_nr", "dlss_nr_scale", "dlss_nr_style", "dlss_nr_intensity", "mfg_unlocker", "compact_8gb_amd",
    "fg_backend", "fg_hudless", "fg_pace_made", "amd_glass_prepass",
    "legacy_bary", "skip_shadow_mesh", "legacy_skip_grass", "nan_scrub",
    "keep_game_taa", "frame_warp", "audio_buffer_ms", "audio_mmcss",
    "mouse_thread", "game_language", "shader_cache_max_gb",
    "preload_threads", "dstorage_workers", "dstorage_staging_mb", "pipeline_wait_ms",
    "skip_intro", "skip_bink", "motion_blur_zero",
    "vehicle_auto_center", "keyboard_driving", "map_mouse", "mouse_camera_direct",
    "fast_play", "d3d12_dred", "max_settings", "larp_fov"
)

function Get-NextCustomPresetName {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BaseName
    )
    $reg = Get-CustomPresetsRegistry $RootDir
    $taken = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($cp in @($reg.presets)) { [void]$taken.Add([string]$cp.name) }
    $cleanBase = (Normalize-ProfileDisplayName $BaseName)
    if ($cleanBase.Length -gt 22) { $cleanBase = $cleanBase.Substring(0, 22).Trim() }
    for ($n = 1; $n -le 99; $n++) {
        $cand = "$cleanBase - new($n)"
        if (-not $taken.Contains($cand)) { return $cand }
    }
    return "$cleanBase - new"
}

function Get-CustomPresetsPath([string]$RootDir) {
    return (Join-Path $RootDir "custom-presets.json")
}

function ConvertTo-CustomPresetSlug([string]$DisplayName) {
    $raw = ([string]$DisplayName).Trim().ToLowerInvariant()
    $slug = ($raw -replace '[^a-z0-9]+', '-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($slug)) { $slug = "custom" }
    if ($slug.Length -gt 20) { $slug = $slug.Substring(0, 20).Trim('-') }
    $suffix = [guid]::NewGuid().ToString("N").Substring(0, 6)
    return "cp-$slug-$suffix"
}

function Test-AllowedPresetOverrideKey([string]$Key) {
    if ([string]::IsNullOrWhiteSpace($Key)) { return $false }
    $k = $Key.Trim().ToLowerInvariant()
    return ($script:BcAllowedPictureKeys -contains $k) -or ($script:BcAllowedUntestedKeys -contains $k) -or ($script:BcAllowedMenuKeys -contains $k) -or ($script:BcAllowedExtraPresetKeys -contains $k)
}

function ConvertTo-CleanOverrideHashtable($RawObj) {
    $out = [ordered]@{}
    if ($null -eq $RawObj) { return $out }
    $pairs = @()
    if ($RawObj -is [System.Collections.IDictionary]) {
        foreach ($k in $RawObj.Keys) { $pairs += @{ K = [string]$k; V = [string]$RawObj[$k] } }
    } elseif ($RawObj.PSObject -and $RawObj.PSObject.Properties) {
        foreach ($p in $RawObj.PSObject.Properties) { $pairs += @{ K = [string]$p.Name; V = [string]$p.Value } }
    }
    foreach ($pr in $pairs) {
        $k = $pr.K.Trim().ToLowerInvariant()
        $v = $pr.V.Trim()
        if ((Test-AllowedPresetOverrideKey $k) -and (Test-SafeIniValue $v)) {
            $out[$k] = $v
        }
    }
    return $out
}

function Get-CustomPresetsRegistry([string]$RootDir) {
    $path = Get-CustomPresetsPath $RootDir
    $empty = [PSCustomObject]@{ schemaVersion = 1; presets = @() }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $empty }
    try {
        $parsed = ([System.IO.File]::ReadAllText($path)) | ConvertFrom-Json
        if (-not $parsed -or -not $parsed.presets) { return $empty }
        $list = New-Object System.Collections.Generic.List[object]
        $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($cp in @($parsed.presets)) {
            $id = if ($cp.id) { ([string]$cp.id).Trim().ToLowerInvariant() } else { "" }
            if ([string]::IsNullOrWhiteSpace($id) -or $id -notmatch '^cp-[a-z0-9\-_]{1,40}$') { continue }
            if (-not $seen.Add($id)) { continue }
            $baseId = if ($cp.basePreset) { ([string]$cp.basePreset).Trim().ToLowerInvariant() } else { "seriess" }
            if ($script:BcStandardPresetIds -notcontains $baseId) { $baseId = "seriess" }
            $nm = Normalize-ProfileDisplayName ([string]$cp.name)
            if ([string]::IsNullOrWhiteSpace($nm)) { $nm = "Custom Preset" }
            $ov = ConvertTo-CleanOverrideHashtable $cp.overrides
            $list.Add([PSCustomObject]@{
                id         = $id
                name       = $nm
                basePreset = $baseId
                overrides  = $ov
                updatedAt  = if ($cp.updatedAt) { [string]$cp.updatedAt } else { (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ") }
            })
        }
        return [PSCustomObject]@{ schemaVersion = 1; presets = $list.ToArray() }
    } catch {
        return $empty
    }
}

function Save-CustomPresetsRegistry([string]$RootDir, $Registry) {
    $path = Get-CustomPresetsPath $RootDir
    $json = $Registry | ConvertTo-Json -Depth 6
    Write-ProfileTextAtomic -FilePath $path -Content $json
}

function New-CustomPreset {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$BasePreset,
        $Overrides = @{}
    )
    $cleanName = Normalize-ProfileDisplayName $Name
    if ([string]::IsNullOrWhiteSpace($cleanName)) {
        return [PSCustomObject]@{ Ok = $false; Error = "Preset name cannot be empty."; Preset = $null }
    }
    $bId = $BasePreset.Trim().ToLowerInvariant()
    if ($script:BcStandardPresetIds -notcontains $bId) {
        return [PSCustomObject]@{ Ok = $false; Error = "Invalid base preset '$bId'."; Preset = $null }
    }
    $reg = Get-CustomPresetsRegistry $RootDir
    if (@($reg.presets).Count -ge $script:BcMaxCustomPresets) {
        return [PSCustomObject]@{ Ok = $false; Error = "Maximum of $($script:BcMaxCustomPresets) custom presets reached."; Preset = $null }
    }
    foreach ($ex in @($reg.presets)) {
        if ($ex.name.Equals($cleanName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [PSCustomObject]@{ Ok = $false; Error = "A custom preset named '$cleanName' already exists."; Preset = $null }
        }
    }
    $cleanOv = ConvertTo-CleanOverrideHashtable $Overrides
    $entry = [PSCustomObject]@{
        id         = ConvertTo-CustomPresetSlug $cleanName
        name       = $cleanName
        basePreset = $bId
        overrides  = $cleanOv
        updatedAt  = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($ex in @($reg.presets)) { $list.Add($ex) }
    $list.Add($entry)
    $reg.presets = $list.ToArray()
    Save-CustomPresetsRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = ""; Preset = $entry }
}

function Update-CustomPresetOverrides {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$PresetId,
        $Overrides = @{}
    )
    $reg = Get-CustomPresetsRegistry $RootDir
    $found = $null
    foreach ($cp in @($reg.presets)) {
        if ($cp.id -eq $PresetId) { $found = $cp; break }
    }
    if (-not $found) { return [PSCustomObject]@{ Ok = $false; Error = "Custom preset not found." } }
    $found.overrides = ConvertTo-CleanOverrideHashtable $Overrides
    $found.updatedAt = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Save-CustomPresetsRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = ""; Preset = $found }
}

function Rename-CustomPreset {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$PresetId,
        [Parameter(Mandatory = $true)][string]$NewName
    )
    $cleanName = Normalize-ProfileDisplayName $NewName
    if ([string]::IsNullOrWhiteSpace($cleanName)) {
        return [PSCustomObject]@{ Ok = $false; Error = "Preset name cannot be empty." }
    }
    $reg = Get-CustomPresetsRegistry $RootDir
    $target = $null
    foreach ($cp in @($reg.presets)) {
        if ($cp.id -eq $PresetId) { $target = $cp; continue }
        if ($cp.name.Equals($cleanName, [System.StringComparison]::OrdinalIgnoreCase)) {
            return [PSCustomObject]@{ Ok = $false; Error = "Another custom preset named '$cleanName' already exists." }
        }
    }
    if (-not $target) { return [PSCustomObject]@{ Ok = $false; Error = "Custom preset not found." } }
    $target.name = $cleanName
    $target.updatedAt = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    Save-CustomPresetsRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = "" }
}

function Remove-CustomPreset {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$PresetId
    )
    $reg = Get-CustomPresetsRegistry $RootDir
    $remaining = New-Object System.Collections.Generic.List[object]
    $removed = $null
    foreach ($cp in @($reg.presets)) {
        if ($cp.id -eq $PresetId) { $removed = $cp } else { $remaining.Add($cp) }
    }
    if (-not $removed) { return [PSCustomObject]@{ Ok = $false; Error = "Custom preset not found." } }
    $reg.presets = $remaining.ToArray()
    Save-CustomPresetsRegistry -RootDir $RootDir -Registry $reg
    return [PSCustomObject]@{ Ok = $true; Error = ""; BasePreset = $removed.basePreset }
}

function Get-FlatPresetDefaultMap([string]$BasePresetId) {
    $effId = if ($script:BcStandardPresetIds -contains $BasePresetId) { $BasePresetId } else { "seriesx" }
    $bp = Get-InGameBasePresetValues -PresetId $effId
    $flat = @{}
    foreach ($k in $bp.Picture.Keys)  { $flat[$k] = [string]$bp.Picture[$k] }
    foreach ($k in $bp.Untested.Keys) { $flat[$k] = [string]$bp.Untested[$k] }
    foreach ($k in $bp.Menu.Keys)     { $flat[$k] = [string]$bp.Menu[$k] }
    $flat["rt_minimize_memory"] = if ($effId -in @("vram4gb", "uma")) { "on" } else { "off" }
    $flat["low_vram_mode"]      = if ($effId -eq "vram4gb") { "on" } else { "auto" }
    $flat["skip_shadow_mesh"]   = if ($effId -in @("vram4gb", "gtx1080")) { "mid" } else { "default" }
    $flat["legacy_skip_grass"]  = if ($effId -in @("vram4gb", "gtx1080")) { "on" } else { "default" }
    $flat["stream_budget_mb"]   = "0"
    if (-not $flat.ContainsKey("overlay_theme")) { $flat["overlay_theme"] = "buttercream" }
    if (-not $flat.ContainsKey("panel_style"))   { $flat["panel_style"] = "sleek" }
    if (-not $flat.ContainsKey("panel_corner"))  { $flat["panel_corner"] = "top-left" }
    if (-not $flat.ContainsKey("prompts"))       { $flat["prompts"] = "auto" }
    if (-not $flat.ContainsKey("motion_blur"))   { $flat["motion_blur"] = "default" }
    if (-not $flat.ContainsKey("first_person"))  { $flat["first_person"] = "default" }
    if (-not $flat.ContainsKey("hdr"))           { $flat["hdr"] = "default" }
    if (-not $flat.ContainsKey("hud_placement")) { $flat["hud_placement"] = "default" }
    if (-not $flat.ContainsKey("hud_scale"))     { $flat["hud_scale"] = "default" }
    if (-not $flat.ContainsKey("anti_lag2"))     { $flat["anti_lag2"] = "default" }
    if (-not $flat.ContainsKey("frame_generator")) { $flat["frame_generator"] = "default" }
    if (-not $flat.ContainsKey("dlss_nr"))           { $flat["dlss_nr"] = "off" }
    if (-not $flat.ContainsKey("dlss_nr_scale"))     { $flat["dlss_nr_scale"] = "67" }
    if (-not $flat.ContainsKey("dlss_nr_style"))     { $flat["dlss_nr_style"] = "natural" }
    if (-not $flat.ContainsKey("dlss_nr_intensity")) { $flat["dlss_nr_intensity"] = "1.00" }
    return $flat
}

function Get-PresetDiffList {
    param(
        [Parameter(Mandatory = $true)][string]$BasePresetId,
        $Overrides = @{}
    )
    $baseFlat = Get-FlatPresetDefaultMap -BasePresetId $BasePresetId
    $cleanOv = ConvertTo-CleanOverrideHashtable $Overrides
    $items = New-Object System.Collections.Generic.List[object]
    foreach ($k in $cleanOv.Keys) {
        $baseVal = if ($baseFlat.ContainsKey($k)) { [string]$baseFlat[$k] } else { "default" }
        $newVal = [string]$cleanOv[$k]
        if (-not $baseVal.Equals($newVal, [System.StringComparison]::OrdinalIgnoreCase)) {
            $items.Add([PSCustomObject]@{ Key = $k; BaseValue = $baseVal; Value = $newVal })
        }
    }
    return $items.ToArray()
}

function Export-PresetShareCode {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$BasePreset,
        $Overrides = @{}
    )
    $bId = $BasePreset.Trim().ToLowerInvariant()
    if ($script:BcStandardPresetIds -notcontains $bId) { $bId = "seriess" }
    $cleanName = Normalize-ProfileDisplayName $Name
    if ([string]::IsNullOrWhiteSpace($cleanName)) { $cleanName = "Shared Preset" }
    $cleanOv = ConvertTo-CleanOverrideHashtable $Overrides
    $payload = [ordered]@{
        v    = 3
        name = $cleanName
        base = $bId
        ov   = $cleanOv
    }
    $json = $payload | ConvertTo-Json -Compress -Depth 4
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $b64 = [System.Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    return "BC2:$b64"
}

function Export-CustomPresetJsonBundle {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$BasePreset,
        $Overrides = @{}
    )
    $bId = $BasePreset.Trim().ToLowerInvariant()
    if ($script:BcStandardPresetIds -notcontains $bId) { $bId = "seriess" }
    $cleanName = Normalize-ProfileDisplayName $Name
    if ([string]::IsNullOrWhiteSpace($cleanName)) { $cleanName = "Shared Preset" }
    $cleanOv = ConvertTo-CleanOverrideHashtable $Overrides
    $bundle = [ordered]@{
        schemaVersion = 3
        format        = "buttercream-preset"
        name          = $cleanName
        basePreset    = $bId
        overrides     = $cleanOv
    }
    return ($bundle | ConvertTo-Json -Depth 4)
}

function Import-PresetAnyFormat([string]$RawText) {
    $fail = { param([string]$Msg) [PSCustomObject]@{ Ok = $false; Error = $Msg; Format = ""; Name = ""; BasePreset = ""; Overrides = [ordered]@{}; Diffs = @() } }
    if ([string]::IsNullOrWhiteSpace($RawText)) { return (& $fail "Input is empty.") }
    $t = $RawText.Trim()
    if ($t.Length -gt 65536) { return (& $fail "Preset data too large (max 64 KB).") }

    if ($t.StartsWith("BC2:", [System.StringComparison]::OrdinalIgnoreCase)) {
        $b64 = $t.Substring(4).Trim().Replace('-', '+').Replace('_', '/')
        switch ($b64.Length % 4) { 2 { $b64 += "==" }; 3 { $b64 += "=" }; 1 { return (& $fail "Malformed BC2 base64 length.") } }
        try {
            $json = [System.Text.Encoding]::UTF8.GetString([System.Convert]::FromBase64String($b64))
            $obj = $json | ConvertFrom-Json -ErrorAction Stop
        } catch {
            return (& $fail "Invalid BC2 share code payload.")
        }
        $bId = if ($obj.base) { ([string]$obj.base).Trim().ToLowerInvariant() } else { "" }
        if ($script:BcStandardPresetIds -notcontains $bId) { return (& $fail "Unknown base preset '$bId'.") }
        $nm = Normalize-ProfileDisplayName ([string]$obj.name)
        if ([string]::IsNullOrWhiteSpace($nm)) { $nm = "Imported Preset" }
        $ov = ConvertTo-CleanOverrideHashtable $obj.ov
        $diffs = Get-PresetDiffList -BasePresetId $bId -Overrides $ov
        return [PSCustomObject]@{ Ok = $true; Error = ""; Format = "BC2"; Name = $nm; BasePreset = $bId; Overrides = $ov; Diffs = $diffs }
    }

    if ($t.StartsWith("{")) {
        try {
            $obj = $t | ConvertFrom-Json -ErrorAction Stop
        } catch {
            return (& $fail "Invalid JSON syntax.")
        }
        if ([string]$obj.format -eq "buttercream-preset") {
            $bId = if ($obj.basePreset) { ([string]$obj.basePreset).Trim().ToLowerInvariant() } else { "" }
            if ($script:BcStandardPresetIds -notcontains $bId) { return (& $fail "Unknown basePreset '$bId'.") }
            $nm = Normalize-ProfileDisplayName ([string]$obj.name)
            if ([string]::IsNullOrWhiteSpace($nm)) { $nm = "Imported Preset" }
            $ov = ConvertTo-CleanOverrideHashtable $obj.overrides
            $diffs = Get-PresetDiffList -BasePresetId $bId -Overrides $ov
            return [PSCustomObject]@{ Ok = $true; Error = ""; Format = "JSON-v3"; Name = $nm; BasePreset = $bId; Overrides = $ov; Diffs = $diffs }
        }
        if ([string]$obj.format -eq "buttercream-user-settings") {
            $bRes = Import-UserSettingsBundle -JsonText $t
            if (-not $bRes.Ok) { return (& $fail $bRes.Error) }
            $bId = if ($bRes.Prefs.ContainsKey("preset") -and ($script:BcStandardPresetIds -contains $bRes.Prefs["preset"])) { $bRes.Prefs["preset"] } else { "seriess" }
            $ov = [ordered]@{}
            foreach ($k in $bRes.Picture.Keys)  { $ov[$k] = [string]$bRes.Picture[$k] }
            foreach ($k in $bRes.Untested.Keys) { $ov[$k] = [string]$bRes.Untested[$k] }
            foreach ($k in $bRes.Menu.Keys)     { $ov[$k] = [string]$bRes.Menu[$k] }
            if ($bRes.Prefs.ContainsKey("compact6Gb") -and $bRes.Prefs["compact6Gb"]) { $ov["rt_minimize_memory"] = "on" }
            if ($bRes.Prefs.ContainsKey("streamBudgetMb") -and [int]$bRes.Prefs["streamBudgetMb"] -gt 0) { $ov["stream_budget_mb"] = [string]$bRes.Prefs["streamBudgetMb"] }
            $cleanOv = ConvertTo-CleanOverrideHashtable $ov
            $diffs = Get-PresetDiffList -BasePresetId $bId -Overrides $cleanOv
            return [PSCustomObject]@{ Ok = $true; Error = ""; Format = "JSON-v2"; Name = "Imported v2 Settings"; BasePreset = $bId; Overrides = $cleanOv; Diffs = $diffs }
        }
        return (& $fail "Unrecognized JSON format (expected buttercream-preset or buttercream-user-settings).")
    }

    return (& $fail "Paste a BC2:... code or load a ButterCream preset .json file.")
}

# --- Isolated Per-Preset settings.ini & Full 210-Key F10 Sync / Pending Queue ---
# Non-graphics global preferences that should not spawn a new graphics Custom Preset when tweaked in F10.
$script:BcF10GlobalIgnoreKeys = @(
    "perf_overlay", "language", "exit_game", "ds_trigger_strength",
    "hdr_peak_brightness", "hdr_black_level", "hdr_brightness", "hdr_paper_white",
    "hdr_max_nits", "hdr_full_frame_nits", "hdr_min_nits", "monitor"
)
$script:BcSettingsPathProbeCache = @{}
$script:BcAutoPrecompileProbeCache = @{}

function Get-PendingF10SyncPath([string]$DataDir) {
    return (Join-Path $DataDir "pending-f10-sync.json")
}

function Get-PresetRuntimeIniPath([string]$DataDir, [string]$PresetId, [string]$CustomPresetId = "") {
    $rawSlug = if (-not [string]::IsNullOrWhiteSpace($CustomPresetId)) {
        $CustomPresetId.Trim().ToLowerInvariant()
    } else {
        "std-" + $PresetId.Trim().ToLowerInvariant()
    }
    $safeSlug = ($rawSlug -replace '[^a-z0-9\-_]+', '-').Trim('-')
    if ([string]::IsNullOrWhiteSpace($safeSlug)) { $safeSlug = "std-default" }
    if ($safeSlug.Length -gt 48) { $safeSlug = $safeSlug.Substring(0, 48).Trim('-') }
    return (Join-Path (Join-Path (Join-Path $DataDir "runtime") $safeSlug) "settings.ini")
}

function Test-ExeSupportsSettingsPath([string]$ExePath) {
    if ([string]::IsNullOrWhiteSpace($ExePath) -or -not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { return $false }
    try {
        $fi = Get-Item -LiteralPath $ExePath -ErrorAction Stop
        if ($fi.Length -lt 16 -or $fi.Length -gt 250MB) { return $false }
        $cacheKey = "$ExePath|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
        if ($script:BcSettingsPathProbeCache.ContainsKey($cacheKey)) {
            return [bool]$script:BcSettingsPathProbeCache[$cacheKey]
        }
        # ISO-8859-1 maps raw bytes 1:1; native String.IndexOf scans ~60 MB in ~15 ms.
        $enc = [System.Text.Encoding]::GetEncoding(28591)
        $text = [System.IO.File]::ReadAllText($ExePath, $enc)
        $found = ($text.IndexOf("LARP_SETTINGS_PATH", [System.StringComparison]::Ordinal) -ge 0)
        $script:BcSettingsPathProbeCache[$cacheKey] = $found
        return $found
    } catch {
        return $false
    }
}

function Test-ExeSupportsAutoPrecompile([string]$ExePath) {
    if ([string]::IsNullOrWhiteSpace($ExePath) -or -not (Test-Path -LiteralPath $ExePath -PathType Leaf)) { return $false }
    try {
        $fi = Get-Item -LiteralPath $ExePath -ErrorAction Stop
        if ($fi.Length -lt 16 -or $fi.Length -gt 250MB) { return $false }
        $cacheKey = "$ExePath|$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
        if ($script:BcAutoPrecompileProbeCache.ContainsKey($cacheKey)) {
            return [bool]$script:BcAutoPrecompileProbeCache[$cacheKey]
        }
        $enc = [System.Text.Encoding]::GetEncoding(28591)
        $text = [System.IO.File]::ReadAllText($ExePath, $enc)
        $found = ($text.IndexOf("LARP_AUTO_PRECOMPILE", [System.StringComparison]::Ordinal) -ge 0)
        $script:BcAutoPrecompileProbeCache[$cacheKey] = $found
        return $found
    } catch {
        return $false
    }
}

function Write-CleanPresetSettingsIni {
    param(
        [Parameter(Mandatory = $true)][string]$IniPath,
        [hashtable]$PictureUpdates = @{},
        [hashtable]$UntestedUpdates = @{}
    )
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# ButterCream isolated preset settings (managed by launcher - do not edit by hand)")
    if ($PictureUpdates -and $PictureUpdates.Count -gt 0) {
        $picKeys = @($PictureUpdates.Keys | Sort-Object)
        $picAdded = $false
        foreach ($k in $picKeys) {
            $v = ([string]$PictureUpdates[$k]).Trim()
            if (-not [string]::IsNullOrWhiteSpace($v) -and -not $v.Equals("default", [System.StringComparison]::OrdinalIgnoreCase) -and (Test-SafeIniValue $v)) {
                if (-not $picAdded) { $lines.Add(""); $lines.Add("[picture]"); $picAdded = $true }
                $lines.Add("$k = $v")
            }
        }
    }
    if ($UntestedUpdates -and $UntestedUpdates.Count -gt 0) {
        $untKeys = @($UntestedUpdates.Keys | Sort-Object)
        $untAdded = $false
        foreach ($k in $untKeys) {
            $v = ([string]$UntestedUpdates[$k]).Trim()
            if (-not [string]::IsNullOrWhiteSpace($v) -and -not $v.Equals("default", [System.StringComparison]::OrdinalIgnoreCase) -and (Test-SafeIniValue $v)) {
                if (-not $untAdded) { $lines.Add(""); $lines.Add("[untested]"); $untAdded = $true }
                $lines.Add("$k = $v")
            }
        }
    }
    $content = ($lines -join "`r`n") + "`r`n"
    Write-ProfileTextAtomic -FilePath $IniPath -Content $content
    return $true
}

function Backup-LegacySharedSettingsIni([string]$SettingsIniPath) {
    if ([string]::IsNullOrWhiteSpace($SettingsIniPath)) { return $false }
    $bakPath = "$SettingsIniPath.ingame-bak"
    $absentPath = "$SettingsIniPath.ingame-bak.absent"
    # Never overwrite an existing recovery backup/sentinel (protects against chained crash runs).
    if ((Test-Path -LiteralPath $bakPath -PathType Leaf) -or (Test-Path -LiteralPath $absentPath -PathType Leaf)) {
        return $true
    }
    $dir = Split-Path -Parent $SettingsIniPath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    if (Test-Path -LiteralPath $SettingsIniPath -PathType Leaf) {
        Copy-Item -LiteralPath $SettingsIniPath -Destination $bakPath -Force
    } else {
        Write-ProfileTextAtomic -FilePath $absentPath -Content "1"
    }
    return $true
}

function Restore-LegacySharedSettingsIni([string]$SettingsIniPath) {
    if ([string]::IsNullOrWhiteSpace($SettingsIniPath)) { return $false }
    $bakPath = "$SettingsIniPath.ingame-bak"
    $absentPath = "$SettingsIniPath.ingame-bak.absent"
    if (Test-Path -LiteralPath $bakPath -PathType Leaf) {
        Move-Item -LiteralPath $bakPath -Destination $SettingsIniPath -Force
        if (Test-Path -LiteralPath $absentPath -PathType Leaf) { Remove-Item -LiteralPath $absentPath -Force -ErrorAction SilentlyContinue }
        return $true
    }
    if (Test-Path -LiteralPath $absentPath -PathType Leaf) {
        if (Test-Path -LiteralPath $SettingsIniPath -PathType Leaf) { Remove-Item -LiteralPath $SettingsIniPath -Force -ErrorAction SilentlyContinue }
        Remove-Item -LiteralPath $absentPath -Force -ErrorAction SilentlyContinue
        return $true
    }
    return $false
}

# ==============================================================================
# Unified Scored Default Preset Advisor & Last-Run Telemetry Re-Tuner (v2.66.0)
# Single source of truth for Easy Mode, Workbench V2, Guard 3, and Guard 4.
# ==============================================================================
function Get-GpuComputeTier($GpuInfo) {
    $name = if ($GpuInfo -and $GpuInfo.PSObject.Properties['Name'] -and $GpuInfo.Name) { [string]$GpuInfo.Name } else { "" }
    $vram = if ($GpuInfo -and $GpuInfo.PSObject.Properties['VramGb'] -and $GpuInfo.VramGb) { [double]$GpuInfo.VramGb } else { 0.0 }
    $isNv = [bool]($GpuInfo -and $GpuInfo.PSObject.Properties['IsNvidia'] -and $GpuInfo.IsNvidia)
    $isAmd = (-not $isNv) -and ([bool]($GpuInfo -and (($GpuInfo.PSObject.Properties['IsAmd'] -and $GpuInfo.IsAmd) -or ($name -match '(?i)\b(AMD|Radeon)\b'))))
    $isIntel = (-not $isNv) -and (-not $isAmd) -and ($name -match '(?i)\bIntel\b|\bArc\b')
    $isUma = [bool]($GpuInfo -and $GpuInfo.PSObject.Properties['IsUma'] -and $GpuInfo.IsUma)
    if ($name -match '(?i)\b(radeon\s+graphics|radeon\(tm\)\s+8\d{2}m|780m|760m|8060s|8050s|8040s|strix\s+halo|z1\s+extreme|z2\s+extreme|ryzen\s+ai|vega\s+\d+|uhd|iris\s+xe|arc\s+\d{3}v)\b') {
        $isUma = $true
    }
    $isLegacyNv = [bool]($GpuInfo -and $GpuInfo.PSObject.Properties['IsNonRtxNvidia'] -and $GpuInfo.IsNonRtxNvidia)
    if ($GpuInfo -and $GpuInfo.PSObject.Properties['LegacyCompat'] -and $GpuInfo.LegacyCompat -and $GpuInfo.LegacyCompat.PSObject.Properties['Applies'] -and [bool]$GpuInfo.LegacyCompat.Applies) {
        $isLegacyNv = $true
    }
    $isLegacy = ($isLegacyNv -or ($name -match '(?i)\bGTX\s*(9|10|16)\d{2}\b'))
    $isLaptop = ($name -match '(?i)\b(laptop(\s+gpu)?|mobile|max-q)\b|\b(gtx|rtx|rx)\s*\d{3,4}m\b')
    $vendor = if ($isNv) { "nvidia" } elseif ($isAmd) { "amd" } elseif ($isIntel) { "intel" } else { "unknown" }

    $tierName = "mid"
    $tierScore = 2
    if ($isUma) {
        $tierName = "uma"; $tierScore = 1
    } elseif ($isLegacy) {
        $tierName = "legacy"; $tierScore = 1
    } elseif ($isNv -or $name -match '(?i)\bRTX\b') {
        if ($name -match '(?i)\b(5090|4090|3090\s*ti|pro\s*6000|ada\s*6000)\b') { $tierScore = 4 }
        elseif ($name -match '(?i)\b(5080|5070\s*ti|4080|4070\s*ti|3090|3080\s*ti|3080|5000\s*ada|4500\s*ada|a6000|a5500)\b') { $tierScore = 3 }
        elseif ($name -match '(?i)\b(5070|5060\s*ti|5060|4070|4060\s*ti|4060|3070\s*ti|3070|3060\s*ti|3060|2080\s*ti|2080|2070)\b') { $tierScore = 2 }
        elseif ($name -match '(?i)\b(4050|3050|2060|2050)\b') { $tierScore = 1 }
        else { $tierScore = if ($vram -ge 20) { 4 } elseif ($vram -ge 15) { 3 } elseif ($vram -ge 10) { 2 } else { 1 } }
        if ($isLaptop -and $tierScore -gt 1) { $tierScore-- }
        $tierName = switch ($tierScore) { 4 { "enthusiast" } 3 { "high" } 2 { "mid" } default { "entry" } }
    } elseif ($isAmd) {
        if ($name -match '(?i)\b(7900\s*xtx)\b') { $tierScore = 4 }
        elseif ($name -match '(?i)\b(7900\s*xt|9070\s*xt|9070|6950\s*xt|6900\s*xt)\b') { $tierScore = 3 }
        elseif ($name -match '(?i)\b(9060\s*xt|7800\s*xt|7700\s*xt|6800\s*xt|6800|6750\s*xt|6700\s*xt)\b') { $tierScore = 2 }
        elseif ($name -match '(?i)\b(7600|6650\s*xt|6600|6500|6400)\b') { $tierScore = 1 }
        else { $tierScore = if ($vram -ge 20) { 4 } elseif ($vram -ge 15) { 3 } elseif ($vram -ge 10) { 2 } else { 1 } }
        if ($isLaptop -and $tierScore -gt 1) { $tierScore-- }
        $tierName = switch ($tierScore) { 4 { "enthusiast" } 3 { "high" } 2 { "mid" } default { "entry" } }
    } elseif ($isIntel) {
        if ($name -match '(?i)\b(b580|b570|a770|a750)\b') { $tierScore = 2 }
        elseif ($name -match '(?i)\b(a580|a380|a310)\b') { $tierScore = 1 }
        else { $tierScore = if ($vram -ge 11) { 2 } else { 1 } }
        $tierName = switch ($tierScore) { 4 { "enthusiast" } 3 { "high" } 2 { "mid" } default { "entry" } }
    } else {
        $tierScore = if ($vram -ge 20) { 4 } elseif ($vram -ge 15) { 3 } elseif ($vram -ge 10) { 2 } else { 1 }
        $tierName = switch ($tierScore) { 4 { "enthusiast" } 3 { "high" } 2 { "mid" } default { "entry" } }
    }

    return [PSCustomObject]@{
        TierName  = $tierName
        TierScore = $tierScore
        Vendor    = $vendor
        IsNvidia  = $isNv
        IsAmd     = $isAmd
        IsIntel   = $isIntel
        IsUma     = $isUma
        IsLegacy  = $isLegacy
        IsLaptop  = $isLaptop
    }
}

function Get-PrimaryDisplayInfo {
    $w = 0; $h = 0; $hz = 60
    try {
        if ("BcNativeProbe" -as [type]) {
            $dw = 0; $dh = 0; $dhz = 0
            if ([BcNativeProbe]::GetPrimaryDisplayMode([ref]$dw, [ref]$dh, [ref]$dhz) -and $dw -gt 0 -and $dh -gt 0) {
                $w = [int]$dw; $h = [int]$dh
                if ($dhz -ge 30 -and $dhz -le 540) { $hz = [int]$dhz }
            }
        }
    } catch {}
    if ($w -le 0 -or $h -le 0) {
        try {
            $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
            if ($b -and $b.Width -gt 0 -and $b.Height -gt 0) {
                $w = [int]$b.Width; $h = [int]$b.Height
            }
        } catch {}
    }
    $lbl = if ($w -gt 0 -and $h -gt 0) { "${w}x${h}@${hz}Hz" } else { "unknown display" }
    return [PSCustomObject]@{ Width = $w; Height = $h; RefreshHz = $hz; Label = $lbl }
}

function Get-RecommendedPresetProfile {
    param(
        $GpuInfo = $null,
        [double]$GpuVramGb = -1.0,
        $SysAudit = $null,
        [int]$MonitorWidth = 0,
        [int]$MonitorHeight = 0,
        [int]$MonitorRefreshHz = 0,
        [object[]]$PresetDefs = @(),
        [hashtable]$PresetVramMap = $null,
        [double]$HeadroomRatio = 0.0,
        [switch]$IgnorePlatformBias,
        [switch]$ShowBenchMaxFps
    )

    if ($GpuVramGb -lt 0) {
        $GpuVramGb = if ($GpuInfo -and $GpuInfo.PSObject.Properties['VramGb'] -and $GpuInfo.VramGb) { [double]$GpuInfo.VramGb } else { 0.0 }
    }
    $gpuTier = Get-GpuComputeTier $GpuInfo
    $isUma = [bool]$gpuTier.IsUma
    $isLegacyNv = [bool]$gpuTier.IsLegacy
    $isAmd = [bool]$gpuTier.IsAmd
    $isNv = [bool]$gpuTier.IsNvidia
    $isLaptop = [bool]$gpuTier.IsLaptop

    if ($MonitorWidth -le 0 -or $MonitorHeight -le 0) {
        if (-not $IgnorePlatformBias) {
            $disp = Get-PrimaryDisplayInfo
            if ($MonitorWidth -le 0) { $MonitorWidth = $disp.Width }
            if ($MonitorHeight -le 0) { $MonitorHeight = $disp.Height }
            if ($MonitorRefreshHz -le 0) { $MonitorRefreshHz = $disp.RefreshHz }
        }
    }
    if ($MonitorRefreshHz -le 0) { $MonitorRefreshHz = 60 }

    $ramGb = 0.0; $xmpSlow = $false; $threads = 0; $isHdd = $false; $onBattery = $false
    $rebarOff = $false; $rebarNeedsDm = $false
    if ($SysAudit -and -not $IgnorePlatformBias) {
        if ($SysAudit.PSObject.Properties['RamGb']) { $ramGb = [double]$SysAudit.RamGb }
        if ($SysAudit.PSObject.Properties['XmpSlow']) { $xmpSlow = [bool]$SysAudit.XmpSlow }
        if ($SysAudit.PSObject.Properties['Threads']) { $threads = [int]$SysAudit.Threads }
        if ($SysAudit.PSObject.Properties['IsHdd']) { $isHdd = [bool]$SysAudit.IsHdd }
        if ($SysAudit.PSObject.Properties['RebarState'] -and ([string]$SysAudit.RebarState -eq "OFF")) { $rebarOff = $true }
        if ($SysAudit.PSObject.Properties['RebarNeedsDevMode']) { $rebarNeedsDm = [bool]$SysAudit.RebarNeedsDevMode }
        if ($SysAudit.PSObject.Properties['Battery'] -and $SysAudit.Battery -and $SysAudit.Battery.PSObject.Properties['OnBattery']) {
            $onBattery = [bool]$SysAudit.Battery.OnBattery
        }
    }

    # Safe VRAM ceiling ratio (never 100% in live mode; leaves headroom for spikes/fragmentation)
    $capRatio = if ($HeadroomRatio -gt 0.0) {
        [Math]::Max(0.50, [Math]::Min(1.05, $HeadroomRatio))
    } else {
        $r = 0.85
        if ($GpuVramGb -gt 0 -and $GpuVramGb -le 8.5) { $r -= 0.03 }
        if ($rebarOff -or $rebarNeedsDm) { $r -= 0.03 }
        if ($isLaptop) { $r -= 0.02 }
        [Math]::Max(0.76, [Math]::Min(0.90, $r))
    }
    $maxSafeGb = if ($GpuVramGb -gt 0) { [Math]::Round(($GpuVramGb * $capRatio), 2) } else { 999.0 }

    $emptyOv = [PSCustomObject]@{
        resolution = "default"; keptMipsMb = "auto"; drawScale = 100; crowdDensity = 100; trafficDensity = 100
        streamBudgetMb = 0; compact8GbAmd = $false; compact6Gb = $false
    }
    $defaultOrder = @("vram4gb", "uma", "gtx1080", "maxfps", "performance", "seriess", "balanced", "seriesx", "ps5pro", "ultra", "maxsettings")
    $defMap = @{}
    foreach ($pd in @($PresetDefs)) {
        if ($pd -and $pd.Id) { $defMap[[string]$pd.Id] = $pd }
    }

    $maxTierAllowed = 10
    $notes = New-Object System.Collections.Generic.List[string]
    if (-not $IgnorePlatformBias) {
        # Compute tier caps (prevents slow high-VRAM cards from defaulting to 4K Ultra)
        switch ($gpuTier.TierScore) {
            1 { $maxTierAllowed = 5 } # up to seriess (or gtx1080/uma/performance/vram4gb)
            2 { $maxTierAllowed = 7 } # up to seriesx (12GB mid like RX 6700 XT / RTX 3060 / 4060 Ti 16GB)
            3 { $maxTierAllowed = 9 } # up to ultra
            default { $maxTierAllowed = 10 } # enthusiast -> maxsettings
        }
        # Display resolution cap: don't default a 1080p monitor into 4K ultra/maxsettings overhead
        if ($MonitorWidth -gt 0 -and $MonitorHeight -gt 0 -and ($MonitorWidth * $MonitorHeight) -le (1920 * 1200)) {
            if ($maxTierAllowed -gt 8) {
                $maxTierAllowed = 8
                $notes.Add("1080p monitor caps default below 4K Ultra")
            }
        }
        # Platform bottleneck bias (steps down gently)
        $biasDrop = 0.0
        if ($ramGb -gt 0 -and $ramGb -le 16.5) { $biasDrop += 0.5; $notes.Add("$([int][Math]::Round($ramGb))GB RAM") }
        if ($xmpSlow) { $biasDrop += 0.25; $notes.Add("XMP off") }
        if ($threads -gt 0 -and $threads -lt 12) { $biasDrop += 0.5; $notes.Add("${threads}T CPU") }
        if ($isHdd) { $biasDrop += 0.75; $notes.Add("HDD storage") }
        if ($onBattery) { $biasDrop += 0.75; $notes.Add("on battery") }
        if ($rebarOff -or $rebarNeedsDm) { $notes.Add("ReBAR limited") }
        if ($isLaptop) { $notes.Add("laptop GPU") }
        if ($biasDrop -ge 1.5) { $maxTierAllowed = [Math]::Max(4, $maxTierAllowed - 2) }
        elseif ($biasDrop -ge 0.75) { $maxTierAllowed = [Math]::Max(4, $maxTierAllowed - 1) }
    }

    $canonicalTier = @{
        vram4gb = 0; uma = 1; gtx1080 = 2; maxfps = 3; performance = 4
        seriess = 5; balanced = 6; seriesx = 7; ps5pro = 8; ultra = 9; maxsettings = 10
    }
    $candidates = New-Object System.Collections.Generic.List[object]
    $hasEstSource = ($null -ne $PresetVramMap) -or ($null -ne (Get-Command Get-PresetVramEstimate -ErrorAction SilentlyContinue))
    $fallbackEst = @{
        vram4gb = 2.8; uma = 5.8; gtx1080 = 5.6; maxfps = 6.3; performance = 6.7
        seriess = 7.7; balanced = 8.9; seriesx = 9.9; ps5pro = 10.2; ultra = 11.9; maxsettings = 14.4
    }

    foreach ($presetKey in $defaultOrder) {
        if ($presetKey -eq "maxfps" -and -not $ShowBenchMaxFps) { continue }
        if ($presetKey -eq "uma" -and -not $isUma) { continue }
        if ($presetKey -eq "gtx1080" -and -not $isLegacyNv) { continue }
        $tierIdx = if ($canonicalTier.ContainsKey($presetKey)) { [int]$canonicalTier[$presetKey] } else { 5 }

        $estGb = 0.0
        $sev = "ok"
        if ($PresetVramMap -and $PresetVramMap.ContainsKey($presetKey)) {
            $estGb = [double]$PresetVramMap[$presetKey]
        } elseif ($hasEstSource -and (Get-Command Get-PresetVramEstimate -ErrorAction SilentlyContinue)) {
            $ve = Get-PresetVramEstimate -PresetId $presetKey -GpuVramGb $GpuVramGb -OverridesObj $emptyOv -InGameMap @{} -SkipRecLookup
            if ($ve) {
                $estGb = [double]$ve.TotalGb
                $sev = [string]$ve.Severity
            }
        } elseif ($fallbackEst.ContainsKey($presetKey)) {
            $estGb = [double]$fallbackEst[$presetKey]
        } else {
            continue
        }

        if ($GpuVramGb -gt 0) {
            if ($IgnorePlatformBias) {
                $fits = ($estGb -le ($GpuVramGb + 0.001))
                $sev = if ($fits) { "ok" } else { "over" }
            } else {
                $fits = ($estGb -le ($maxSafeGb + 0.001) -and $sev -ne "over")
                if ($estGb -le ($maxSafeGb + 0.001)) { $sev = "ok" }
                elseif ($estGb -le ($GpuVramGb * 0.96 + 0.001)) { $sev = "tight" }
                else { $sev = "over" }
            }
        } else {
            $fits = $true
        }

        $score = [double]$tierIdx
        if (-not $IgnorePlatformBias) {
            if ($presetKey -eq "uma" -and $isUma) { $score += 100.0 }
            elseif ($presetKey -eq "gtx1080" -and $isLegacyNv -and $GpuVramGb -gt 4.5) { $score += 90.0 }
            elseif ($presetKey -eq "vram4gb" -and $GpuVramGb -gt 0 -and $GpuVramGb -le 4.5) { $score += 95.0 }
            elseif ($tierIdx -gt $maxTierAllowed) { $score -= 10.0 }
            # High-refresh displays slightly favor balanced/performance over heavy native on ties
            if ($MonitorRefreshHz -ge 120 -and $presetKey -in @("balanced", "performance")) { $score += 0.3 }
            if ($onBattery -and $presetKey -eq "balanced") { $score += 0.25 }
            # Keep modern mid-tier 8 GB cards from collapsing to 540p Ultra-Low
            if ($presetKey -eq "performance" -and $GpuVramGb -ge 7.5 -and $GpuVramGb -le 8.5 -and $gpuTier.TierScore -ge 1 -and -not $isLegacyNv -and -not $isUma) {
                $score += 4.0
            }
        }

        $pdObj = if ($defMap.ContainsKey($presetKey)) { $defMap[$presetKey] } else { $null }
        $candidates.Add([PSCustomObject]@{
            Id          = $presetKey
            Tier        = $tierIdx
            Title       = if ($pdObj) { [string]$pdObj.Title } else { $presetKey }
            ShortTitle  = switch ($presetKey) {
                "vram4gb"     { "3-4 GB Ultra-Low" }
                "uma"         { "UMA Auto" }
                "gtx1080"     { "GTX 1080 1080p" }
                "maxfps"      { "Max FPS" }
                "performance" { "Performance" }
                "seriess"     { "Series S" }
                "balanced"    { "Balanced 1440p" }
                "seriesx"     { "Series X" }
                "ps5pro"      { "PS5 Pro Look" }
                "ultra"       { "Ultra (1440p->4K)" }
                "maxsettings" { "Max Settings (4K)" }
                default       { if ($pdObj) { [string]$pdObj.Title } else { $presetKey } }
            }
            Desc        = if ($pdObj) { [string]$pdObj.Desc } else { "" }
            EstGb       = [Math]::Round($estGb, 1)
            Fits        = $fits
            Severity    = $sev
            Score       = [Math]::Round($score, 2)
            Recommended = $false
        })
    }

    $recId = "seriess"
    $recEstGb = 0.0
    if ($candidates.Count -gt 0) {
        if ($GpuVramGb -le 0) {
            $hasSs = @($candidates | Where-Object { $_.Id -eq "seriess" })
            $recId = if ($hasSs.Count -gt 0) { "seriess" } else { [string]$candidates[0].Id }
        } elseif ($IgnorePlatformBias) {
            $fitting = @($candidates | Where-Object { $_.Fits })
            if ($fitting.Count -gt 0) {
                $best = $fitting | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $true }, @{ Expression = { $_.Tier }; Descending = $true } | Select-Object -First 1
                $recId = [string]$best.Id
            } else {
                $lowest = $candidates | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $false }, @{ Expression = { $_.Tier }; Descending = $false } | Select-Object -First 1
                $recId = [string]$lowest.Id
            }
        } else {
            $fitting = @($candidates | Where-Object { $_.Fits })
            if ($isUma -and @($candidates | Where-Object { $_.Id -eq "uma" }).Count -gt 0) {
                $recId = "uma"
            } elseif ($GpuVramGb -le 4.5 -and @($candidates | Where-Object { $_.Id -eq "vram4gb" }).Count -gt 0) {
                $recId = "vram4gb"
            } elseif ($isLegacyNv -and $GpuVramGb -gt 4.5 -and @($candidates | Where-Object { $_.Id -eq "gtx1080" }).Count -gt 0) {
                $recId = "gtx1080"
            } else {
                # Modern 8 GB cards should never drop all the way to 540p Ultra-Low vram4gb when 'performance' is safe (<=94% VRAM)
                $modernFitting = @($fitting | Where-Object { -not ($GpuVramGb -ge 7.5 -and -not $isLegacyNv -and $_.Id -eq "vram4gb") })
                $perfCand = @($candidates | Where-Object { $_.Id -eq "performance" -and $_.EstGb -le ($GpuVramGb * 0.94 + 0.001) })
                if ($modernFitting.Count -gt 0) {
                    $best = $modernFitting | Sort-Object -Property @{ Expression = { $_.Score }; Descending = $true }, @{ Expression = { $_.EstGb }; Descending = $true } | Select-Object -First 1
                    $recId = [string]$best.Id
                } elseif ($perfCand.Count -gt 0 -and $GpuVramGb -ge 7.5 -and -not $isLegacyNv) {
                    $recId = "performance"
                } elseif ($fitting.Count -gt 0) {
                    $best = $fitting | Sort-Object -Property @{ Expression = { $_.Score }; Descending = $true }, @{ Expression = { $_.EstGb }; Descending = $true } | Select-Object -First 1
                    $recId = [string]$best.Id
                } else {
                    $lowest = $candidates | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $false }, @{ Expression = { $_.Tier }; Descending = $false } | Select-Object -First 1
                    $recId = [string]$lowest.Id
                }
            }
        }
        foreach ($c in $candidates) {
            if ($c.Id -eq $recId) { $c.Recommended = $true; $recEstGb = [double]$c.EstGb }
        }
    }

    # Build Workbench override recommendations from the unified hardware/display profile
    $ov = [ordered]@{}
    $upName = if ($isNv -and -not $isLegacyNv) { "dlss" } else { "fsr" }
    $dispCap1080 = ($MonitorWidth -gt 0 -and $MonitorHeight -gt 0 -and ($MonitorWidth * $MonitorHeight) -le (1920 * 1200))
    if ($isUma) {
        $ov["console"] = "series-s"; $ov["resolution"] = "1920x1080"; $ov["upscaler"] = $upName
        $ov["upscaler_mode"] = "performance"; $ov["ray_tracing"] = "reduced"; $ov["texture_detail"] = "1 level down"
        $ov["rt_minimize_memory"] = "on"; $ov["frame_generation"] = "off"
    } elseif ($GpuVramGb -gt 0 -and $GpuVramGb -lt 6.5) {
        $ov["console"] = "series-s"; $ov["resolution"] = "1920x1080"; $ov["upscaler"] = $upName
        $ov["upscaler_mode"] = "performance"; $ov["ray_tracing"] = "off"; $ov["texture_detail"] = "2 levels down"
        $ov["texture_cache"] = "256mb"; $ov["frame_generation"] = "off"; $ov["rt_minimize_memory"] = "on"; $ov["low_vram_mode"] = "on"
    } elseif ($GpuVramGb -gt 0 -and $GpuVramGb -lt 10.5) {
        $ov["console"] = "series-s"; $ov["resolution"] = "1920x1080"; $ov["upscaler"] = $upName
        $ov["upscaler_mode"] = "quality"; $ov["ray_tracing"] = "reduced"; $ov["texture_detail"] = "1 level down"
        $ov["texture_cache"] = "512mb"; $ov["frame_generation"] = "off"
        if ($isAmd) { $ov["anti_lag2"] = "off" }
    } elseif ($GpuVramGb -ge 15.5 -and $gpuTier.TierScore -ge 3 -and -not $dispCap1080 -and -not $onBattery) {
        $ov["console"] = "series-x"; $ov["resolution"] = "3840x2160"; $ov["upscaler"] = $upName
        $ov["upscaler_mode"] = if ($MonitorRefreshHz -ge 120) { "balanced" } else { "quality" }
        $ov["ray_tracing"] = "full"; $ov["texture_detail"] = "full"; $ov["texture_cache"] = "1gb"
    } else {
        $ov["console"] = "series-x"
        $ov["resolution"] = if ($dispCap1080) { "1920x1080" } else { "2560x1440" }
        $ov["upscaler"] = $upName; $ov["upscaler_mode"] = "quality"
        $ov["ray_tracing"] = if ($gpuTier.TierScore -ge 3) { "full" } else { "default" }
        $ov["texture_detail"] = "full"; $ov["texture_cache"] = "512mb"
        if ($onBattery) { $ov["frame_generation"] = "off" }
    }

    $compact8GbAmd = ($isAmd -and $GpuVramGb -gt 0 -and $GpuVramGb -le 8.5)
    $compact6Gb = ($GpuVramGb -gt 0 -and $GpuVramGb -le 6.5)

    $gpuLabel = if ($GpuInfo -and $GpuInfo.PSObject.Properties['Name'] -and $GpuInfo.Name) {
        ([string]$GpuInfo.Name -replace '\s*\[Simulated[^\]]+\]', '').Trim()
    } else { "Detected GPU" }
    $headroomGb = if ($GpuVramGb -gt 0 -and $recEstGb -gt 0) { [Math]::Round(($GpuVramGb - $recEstGb), 1) } else { 0.0 }
    $dispPart = if ($MonitorWidth -gt 0 -and $MonitorHeight -gt 0) { "${MonitorWidth}x${MonitorHeight}@${MonitorRefreshHz}Hz" } else { "" }
    $reasonParts = New-Object System.Collections.Generic.List[string]
    if ($GpuVramGb -gt 0) { $reasonParts.Add("$GpuVramGb GB $gpuLabel ($($gpuTier.TierName) tier)") } else { $reasonParts.Add("$gpuLabel ($($gpuTier.TierName) tier)") }
    if ($dispPart) { $reasonParts.Add($dispPart) }
    if ($notes.Count -gt 0) { $reasonParts.Add(($notes -join ", ")) }
    $tailTxt = if ($GpuVramGb -gt 0 -and $recEstGb -gt 0) {
        if ($headroomGb -ge 0) { "~$recEstGb GB est, ~$headroomGb GB headroom (cap $([int][Math]::Round($capRatio * 100))%)" }
        else { "~$recEstGb GB est (tight on $GpuVramGb GB)" }
    } else { "safe default" }
    $reason = ($reasonParts -join " | ") + " -> $recId ($tailTxt)"

    return [PSCustomObject]@{
        RecommendedId        = $recId
        Preset               = $recId
        GpuVramGb            = $GpuVramGb
        GpuTier              = $gpuTier.TierName
        TierScore            = $gpuTier.TierScore
        IsLaptop             = $isLaptop
        IsUma                = $isUma
        HeadroomRatio        = [Math]::Round($capRatio, 2)
        MaxSafeVramGb        = $maxSafeGb
        MonitorWidth         = $MonitorWidth
        MonitorHeight        = $MonitorHeight
        MonitorRefreshHz     = $MonitorRefreshHz
        Compact8GbAmd        = $compact8GbAmd
        Compact6Gb           = $compact6Gb
        RecommendedOverrides = $ov
        Reason               = $reason
        Note                 = $reason
        Presets              = @($candidates | Sort-Object -Property @{ Expression = { $_.EstGb }; Descending = $false }, @{ Expression = { $_.Tier }; Descending = $false })
    }
}

function Get-LastRunPresetAdvice {
    param(
        $Metrics = $null,
        [string]$RootDir = "",
        [string]$CurrentPreset = ""
    )
    if ($null -eq $Metrics) {
        if (-not [string]::IsNullOrWhiteSpace($RootDir) -and (Get-Command Get-RecentPlaySessions -ErrorAction SilentlyContinue) -and (Get-Command Get-PlayReportMetrics -ErrorAction SilentlyContinue)) {
            $sess = @(Get-RecentPlaySessions -RootDir $RootDir -MaxCount 1)
            if ($sess.Count -gt 0) {
                $Metrics = Get-PlayReportMetrics -Session $sess[0]
            }
        }
    }
    if ($null -eq $Metrics) {
        return [PSCustomObject]@{
            HasData = $false; Action = "none"; CurrentPreset = $CurrentPreset; SuggestedPreset = ""
            VramPct = 0.0; AvgFps = 0.0; Low1Fps = 0.0; SessionLabel = ""
            Reason = "No recent play.log session found yet. Launch once and play briefly to enable telemetry re-tuning."
        }
    }

    $cur = if (-not [string]::IsNullOrWhiteSpace($CurrentPreset)) { $CurrentPreset.Trim().ToLowerInvariant() }
           elseif ($Metrics.PSObject.Properties['Preset'] -and $Metrics.Preset) { ([string]$Metrics.Preset).Trim().ToLowerInvariant() }
           else { "" }
    $vPeak = if ($Metrics.PSObject.Properties['VramPeakMb']) { [double]$Metrics.VramPeakMb } else { 0.0 }
    $vBud = if ($Metrics.PSObject.Properties['VramBudgetMb']) { [double]$Metrics.VramBudgetMb } else { 0.0 }
    $avgFps = if ($Metrics.PSObject.Properties['AvgFps']) { [double]$Metrics.AvgFps } else { 0.0 }
    $low1 = if ($Metrics.PSObject.Properties['Low1Fps']) { [double]$Metrics.Low1Fps } else { 0.0 }
    $sLbl = if ($Metrics.PSObject.Properties['SessionTimestamp'] -and $Metrics.SessionTimestamp) { [string]$Metrics.SessionTimestamp } else { "last run" }
    $vPct = if ($vPeak -gt 0 -and $vBud -gt 0) { [Math]::Round(($vPeak / $vBud) * 100.0, 1) } else { 0.0 }

    if ($vPct -le 0 -and $avgFps -le 0) {
        return [PSCustomObject]@{
            HasData = $false; Action = "none"; CurrentPreset = $cur; SuggestedPreset = ""
            VramPct = 0.0; AvgFps = 0.0; Low1Fps = 0.0; SessionLabel = $sLbl
            Reason = "Last session ($sLbl) had no FPS or VRAM samples yet."
        }
    }

    $ladder = @("vram4gb", "performance", "seriess", "balanced", "seriesx", "ps5pro", "ultra", "maxsettings")
    $idx = [Array]::IndexOf($ladder, $cur)
    $action = "keep"
    $suggested = $cur
    $statPart = @()
    if ($vPct -gt 0) { $statPart += ("VRAM peak {0:0}%" -f $vPct) }
    if ($avgFps -gt 0) { $statPart += ("{0:0.0} FPS avg" -f $avgFps) }
    if ($low1 -gt 0) { $statPart += ("{0:0.0} 1% low" -f $low1) }
    $statStr = $statPart -join ", "

    if ($vPct -ge 95.0) {
        $action = "down"
        if ($idx -gt 0) { $suggested = $ladder[$idx - 1] }
        elseif ($idx -lt 0) { $suggested = "performance" }
        $reason = "Last run (${sLbl}: $statStr) hit near/over VRAM budget - step down to '$suggested' to avoid stutter/paging."
    } elseif ($avgFps -gt 0 -and $avgFps -lt 28.0) {
        $action = "down"
        if ($idx -gt 0) { $suggested = $ladder[$idx - 1] }
        elseif ($idx -lt 0) { $suggested = "performance" }
        $reason = "Last run (${sLbl}: $statStr) ran below 28 FPS - step down to '$suggested' for smoother frame pacing."
    } elseif ($vPct -gt 0 -and $vPct -le 65.0 -and $avgFps -ge 58.0 -and ($low1 -le 0 -or $low1 -ge 40.0)) {
        $action = "up"
        if ($idx -ge 0 -and $idx -lt ($ladder.Length - 1)) { $suggested = $ladder[$idx + 1] }
        elseif ($idx -lt 0) { $suggested = "seriesx" }
        $reason = "Last run (${sLbl}: $statStr) had strong VRAM and FPS headroom - you can step up to '$suggested'."
    } else {
        $reason = "Last run (${sLbl}: $statStr) looks well-balanced on your current preset."
    }

    if ($suggested -eq $cur -and $action -ne "keep") {
        $action = "keep"
        $reason = "Last run (${sLbl}: $statStr) is already at the edge of the preset ladder ('$cur')."
    }

    return [PSCustomObject]@{
        HasData         = $true
        Action          = $action
        CurrentPreset   = $cur
        SuggestedPreset = $suggested
        VramPct         = $vPct
        AvgFps          = [Math]::Round($avgFps, 1)
        Low1Fps         = [Math]::Round($low1, 1)
        SessionLabel    = $sLbl
        Reason          = $reason
    }
}

function Get-PendingF10SyncData([string]$DataDir) {
    $path = Get-PendingF10SyncPath $DataDir
    $empty = [PSCustomObject]@{
        schemaVersion = 1
        globalChanges = [ordered]@{}
        entries       = [ordered]@{}
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $empty }
    try {
        $raw = [System.IO.File]::ReadAllText($path) | ConvertFrom-Json -ErrorAction Stop
        $gOut = [ordered]@{}
        if ($raw -and $raw.PSObject.Properties['globalChanges'] -and $raw.globalChanges) {
            foreach ($gp in $raw.globalChanges.PSObject.Properties) {
                $gk = ([string]$gp.Name).Trim().ToLowerInvariant()
                $gv = ([string]$gp.Value).Trim()
                if ($gk -and (Test-SafeIniValue $gv)) { $gOut[$gk] = $gv }
            }
        }
        $eOut = [ordered]@{}
        if ($raw -and $raw.PSObject.Properties['entries'] -and $raw.entries) {
            foreach ($ep in $raw.entries.PSObject.Properties) {
                $sk = [string]$ep.Name
                $ev = $ep.Value
                if (-not $ev) { continue }
                $cleanCh = ConvertTo-CleanOverrideHashtable $ev.changes
                if ($cleanCh.Count -eq 0) { continue }
                $eOut[$sk] = [PSCustomObject]@{
                    presetId       = [string]$ev.presetId
                    customPresetId = [string]$ev.customPresetId
                    autoCreatedId  = if ($ev.PSObject.Properties['autoCreatedId']) { [string]$ev.autoCreatedId } else { "" }
                    updatedUtc     = if ($ev.PSObject.Properties['updatedUtc']) { [string]$ev.updatedUtc } else { "" }
                    changes        = $cleanCh
                }
            }
        }
        return [PSCustomObject]@{ schemaVersion = 1; globalChanges = $gOut; entries = $eOut }
    } catch {
        return $empty
    }
}

function Save-PendingF10SyncData([string]$DataDir, $Data) {
    $path = Get-PendingF10SyncPath $DataDir
    $hasGlobal = ($Data -and $Data.globalChanges -and $Data.globalChanges.Count -gt 0)
    $hasEntries = ($Data -and $Data.entries -and $Data.entries.Count -gt 0)
    if (-not $hasGlobal -and -not $hasEntries) {
        if (Test-Path -LiteralPath $path -PathType Leaf) { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue }
        return
    }
    $outEntries = [ordered]@{}
    if ($Data.entries) {
        foreach ($sk in $Data.entries.Keys) {
            $e = $Data.entries[$sk]
            $outEntries[$sk] = [ordered]@{
                presetId       = [string]$e.presetId
                customPresetId = [string]$e.customPresetId
                autoCreatedId  = [string]$e.autoCreatedId
                updatedUtc     = [string]$e.updatedUtc
                changes        = $e.changes
            }
        }
    }
    $payload = [ordered]@{
        schemaVersion = 1
        globalChanges = if ($Data.globalChanges) { $Data.globalChanges } else { [ordered]@{} }
        entries       = $outEntries
    }
    Write-ProfileTextAtomic -FilePath $path -Content ($payload | ConvertTo-Json -Depth 6)
}

function ConvertTo-NormalizedF10SyncValue([string]$Key, [string]$Value) {
    $k = ([string]$Key).Trim().ToLowerInvariant()
    $v = ([string]$Value).Trim()
    $vl = $v.ToLowerInvariant()
    switch ($k) {
        "dlss_nr" {
            if ($vl -in @("1", "on", "true")) { return "on" }
            if ($vl -in @("0", "off", "false")) { return "off" }
            return $vl
        }
        "dlss_nr_scale" {
            switch ($vl) {
                "2" { return "50" }
                "3" { return "75" }
                "4" { return "100" }
                default { return $vl }
            }
        }
        "dlss_nr_style" {
            return $vl
        }
        "dlss_nr_intensity" {
            if ($v -match '^(?:0?\.\d+|1(?:\.0+)?)$') {
                $parsed = [double]::Parse($v, [System.Globalization.CultureInfo]::InvariantCulture)
                if ($parsed -ge 0.20 -and $parsed -le 1.00) {
                    return $parsed.ToString("0.00", [System.Globalization.CultureInfo]::InvariantCulture)
                }
            }
            return $v
        }
        default { return $v }
    }
}

function ConvertFrom-F10SyncFile([string]$SyncFilePath) {
    $out = [PSCustomObject]@{ Ok = $false; Globals = [ordered]@{}; Changes = [ordered]@{} }
    if ([string]::IsNullOrWhiteSpace($SyncFilePath) -or -not (Test-Path -LiteralPath $SyncFilePath -PathType Leaf)) { return $out }
    try {
        $j = [System.IO.File]::ReadAllText($SyncFilePath) | ConvertFrom-Json -ErrorAction Stop
        if (-not $j -or -not $j.PSObject.Properties['changes'] -or -not $j.changes) { return $out }
        foreach ($prop in $j.changes.PSObject.Properties) {
            $k = ([string]$prop.Name).Trim().ToLowerInvariant()
            $v = ([string]$prop.Value).Trim()
            if (-not $k -or -not (Test-SafeIniValue $v)) { continue }
            $v = ConvertTo-NormalizedF10SyncValue -Key $k -Value $v
            if ($k -eq "perf_overlay") {
                $out.Globals[$k] = $v
            } elseif (Test-AllowedPresetOverrideKey $k) {
                $out.Changes[$k] = $v
            }
        }
        $out.Ok = ($out.Globals.Count -gt 0 -or $out.Changes.Count -gt 0)
        return $out
    } catch {
        return $out
    }
}

function Merge-F10SyncIntoPending {
    param(
        [Parameter(Mandatory = $true)][string]$DataDir,
        [Parameter(Mandatory = $true)][string]$PresetId,
        [string]$CustomPresetId = "",
        [string]$SyncFilePath = "",
        $ParsedGlobals = $null,
        $ParsedChanges = $null
    )
    $globals = [ordered]@{}
    $changes = [ordered]@{}
    if ($null -ne $ParsedGlobals -or $null -ne $ParsedChanges) {
        if ($ParsedGlobals) { foreach ($k in $ParsedGlobals.Keys) { $globals[$k] = [string]$ParsedGlobals[$k] } }
        if ($ParsedChanges) { foreach ($k in $ParsedChanges.Keys) { $changes[$k] = [string]$ParsedChanges[$k] } }
    } elseif ($SyncFilePath) {
        $p = ConvertFrom-F10SyncFile -SyncFilePath $SyncFilePath
        if (-not $p.Ok) { return 0 }
        $globals = $p.Globals
        $changes = $p.Changes
    }
    $data = Get-PendingF10SyncData -DataDir $DataDir
    $added = 0
    foreach ($gk in $globals.Keys) {
        $data.globalChanges[$gk] = [string]$globals[$gk]
        $added++
    }
    if ($changes.Count -gt 0) {
        $scopeKey = if (-not [string]::IsNullOrWhiteSpace($CustomPresetId)) { "custom:$CustomPresetId" } else { "std:$($PresetId.Trim().ToLowerInvariant())" }
        $merged = [ordered]@{}
        if ($data.entries.Contains($scopeKey) -and $data.entries[$scopeKey].changes) {
            foreach ($ek in $data.entries[$scopeKey].changes.Keys) {
                $merged[$ek] = [string]$data.entries[$scopeKey].changes[$ek]
            }
        }
        foreach ($ck in $changes.Keys) {
            $merged[$ck] = [string]$changes[$ck]
            $added++
        }
        $data.entries[$scopeKey] = [PSCustomObject]@{
            presetId       = $PresetId.Trim().ToLowerInvariant()
            customPresetId = $CustomPresetId
            autoCreatedId  = ""
            updatedUtc     = ([DateTime]::UtcNow.ToString("o"))
            changes        = $merged
        }
    }
    Save-PendingF10SyncData -DataDir $DataDir -Data $data
    return $added
}

function Get-PendingF10ScopeChanges([string]$DataDir, [string]$PresetId, [string]$CustomPresetId = "") {
    $data = Get-PendingF10SyncData -DataDir $DataDir
    $scopeKey = if (-not [string]::IsNullOrWhiteSpace($CustomPresetId)) { "custom:$CustomPresetId" } else { "std:$($PresetId.Trim().ToLowerInvariant())" }
    if ($data.entries.Contains($scopeKey) -and $data.entries[$scopeKey].changes) {
        return $data.entries[$scopeKey].changes
    }
    return [ordered]@{}
}

function Clear-PendingF10SyncEntry([string]$DataDir, [string]$ScopeKey) {
    $data = Get-PendingF10SyncData -DataDir $DataDir
    if ($data.entries.Contains($ScopeKey)) {
        $data.entries.Remove($ScopeKey)
        Save-PendingF10SyncData -DataDir $DataDir -Data $data
    }
}

function Clear-PendingF10Globals([string]$DataDir) {
    $data = Get-PendingF10SyncData -DataDir $DataDir
    if ($data.globalChanges.Count -gt 0) {
        $data.globalChanges = [ordered]@{}
        Save-PendingF10SyncData -DataDir $DataDir -Data $data
    }
}

function Apply-F10SyncToCustomPreset([string]$RootDir, [string]$CustomPresetId, $ChangesDict) {
    if ([string]::IsNullOrWhiteSpace($CustomPresetId) -or -not $ChangesDict) {
        return [PSCustomObject]@{ Ok = $false; AppliedCount = 0; PresetName = "" }
    }
    $reg = Get-CustomPresetsRegistry -RootDir $RootDir
    $target = $null
    foreach ($cp in @($reg.presets)) {
        if ($cp.id -eq $CustomPresetId) { $target = $cp; break }
    }
    if (-not $target) {
        return [PSCustomObject]@{ Ok = $false; AppliedCount = 0; PresetName = "" }
    }
    $baseFlat = Get-FlatPresetDefaultMap -BasePresetId $target.basePreset
    $ov = ConvertTo-CleanOverrideHashtable $target.overrides
    $cleanNew = ConvertTo-CleanOverrideHashtable $ChangesDict
    $applied = 0
    foreach ($k in $cleanNew.Keys) {
        if ($script:BcF10GlobalIgnoreKeys -contains $k) { continue }
        $newVal = ConvertTo-NormalizedF10SyncValue -Key $k -Value ([string]$cleanNew[$k])
        $baseVal = if ($baseFlat.ContainsKey($k)) { [string]$baseFlat[$k] } else { "default" }
        if ($baseVal.Equals($newVal, [System.StringComparison]::OrdinalIgnoreCase)) {
            if ($ov.Contains($k)) { $ov.Remove($k); $applied++ }
        } else {
            if (-not $ov.Contains($k) -or [string]$ov[$k] -ne $newVal) {
                $ov[$k] = $newVal
                $applied++
            }
        }
    }
    if ($applied -gt 0) {
        [void](Update-CustomPresetOverrides -RootDir $RootDir -PresetId $CustomPresetId -Overrides $ov)
    }
    return [PSCustomObject]@{ Ok = $true; AppliedCount = $applied; PresetName = [string]$target.name }
}

function Get-StandardPresetDisplayName([string]$PresetId) {
    switch (([string]$PresetId).Trim().ToLowerInvariant()) {
        "vram4gb"     { return "3-4 GB VRAM / GTX 970M" }
        "uma"         { return "UMA Auto (APU)" }
        "gtx1080"     { return "GTX 1080 / Legacy 1080p" }
        "maxfps"      { return "Max FPS (Benchmark)" }
        "performance" { return "Performance" }
        "seriess"     { return "Standard Series S" }
        "balanced"    { return "Balanced (1440p)" }
        "seriesx"     { return "Standard Series X" }
        "portwatch"   { return "PortWatch Test" }
        "ps5pro"      { return "PS5 Pro Look" }
        "ultra"       { return "LARP Ultra" }
        "maxsettings" { return "PCMR Max Settings" }
        "ingame"      { return "In-Game F10 (Unlocked)" }
        default       { return $PresetId }
    }
}

function Get-F10PresetForkDiffs([string]$BasePresetId, $ChangesDict) {
    $cleanNew = ConvertTo-CleanOverrideHashtable $ChangesDict
    $filtered = [ordered]@{}
    foreach ($k in $cleanNew.Keys) {
        if ($script:BcF10GlobalIgnoreKeys -contains $k) { continue }
        $filtered[$k] = [string]$cleanNew[$k]
    }
    if ($filtered.Count -eq 0) { return [PSCustomObject]@{ Filtered = $filtered; Diffs = @() } }
    $diffs = @(Get-PresetDiffList -BasePresetId $BasePresetId -Overrides $filtered)
    return [PSCustomObject]@{ Filtered = $filtered; Diffs = $diffs }
}
