# ButterCream Preset Workbench V2 (launcher\bin\presets-ui.ps1)
# Dot-sourced by launcher.ps1. Pure PowerShell 5.1 (.NET Framework 4.8), 7-bit ASCII.
# Full 8-tab Profile Builder: Standard Presets + Auto-Fork Custom Presets ("<Name> - new(1)")
# + All 24 aspect-filtered resolutions + F10 Graphics/World/AI/HUD/Audio + Vendor/HW + Advanced Boot
# + Impact Hover Tooltips + BC2/JSON-v3 Import/Export.

# Initialized lazily inside Initialize-PresetWorkbenchV2 so CLI mode never loads System.Drawing early.
$script:colWbSubtle = $null
$script:wbAspectFilter = "all"
$script:wbSkipAutoPrompt = $false

function Get-WbResOptsForAspect([string]$Aspect = "all") {
    $all24 = @(
        "5120x2160", "5120x1440", "3840x2400", "3840x2160", "3840x1600", "3840x1080",
        "3440x1440", "2880x1920", "2880x1800", "2560x1600", "2560x1440", "2560x1080",
        "2160x1440", "1920x1200", "1920x1080", "1680x1050", "1664x936", "1600x1200",
        "1600x900", "1440x1080", "1440x900", "1280x960", "1280x800", "1280x720",
        "1024x576", "960x540"
    )
    if (Test-BcWbCmd "Get-FilteredResolutions") {
        return @(Get-FilteredResolutions -Aspect $Aspect)
    }
    return @("default") + $all24
}

$script:BcQualityOpts = @("default", "low", "medium", "high", "ultra")
$script:BcQualityHighOpts = @("default", "low", "medium", "high")
$script:BcSwitchOpts = @("default", "off", "on")
$script:BcLodScaleOpts = @("default", "0.25", "0.5", "0.75", "1", "1.5", "2", "4")
$script:BcRes24Opts = @(
    "default", "5120x2160", "5120x1440", "3840x2400", "3840x2160", "3840x1600", "3840x1080",
    "3440x1440", "2880x1920", "2880x1800", "2560x1600", "2560x1440", "2560x1080",
    "2160x1440", "1920x1200", "1920x1080", "1680x1050", "1664x936", "1600x1200",
    "1600x900", "1440x1080", "1440x900", "1280x960", "1280x800", "1280x720",
    "1024x576", "960x540"
)
$script:BcFovOpts = @("default", "70", "75", "80", "85", "90", "95", "100", "105", "110", "115", "120")

# Complete catalog of real F10 settings + verified ButterCream Vendor/HW & Boot env vars.
# Every item includes an Impact tooltip describing CPU / GPU / VRAM / RAM / latency / restart effects.
$script:BcWorkbenchSettingsSchema = @(
    # --- DISPLAY & UPSCALING ---
    @{ Key = "console";             Cat = "display"; Quick = $true;  Label = "Console Profile";    Hint = "Base title memory pools";        Default = "series-x";   Impact = "High VRAM & GPU: series-s uses smaller RT/GI/shadow/pool budgets (~1.2 GB less VRAM than series-x). Restart/boot option."; Opts = @("series-x", "series-s") },
    @{ Key = "resolution";          Cat = "display"; Quick = $true;  Label = "Output Resolution";  Hint = "26 modes (aspect filterable)";   Default = "title";      DefaultNote = "title default (set per preset)"; Impact = "High GPU & VRAM: controls swapchain & internal render target size. Lowering 1440p -> 720p cuts render-target VRAM & GPU load heavily."; Opts = $script:BcRes24Opts },
    @{ Key = "upscaler";            Cat = "display"; Quick = $true;  Label = "Upscaler";           Hint = "Spatial / temporal upscaler";    Default = "DLSS/FSR";   DefaultNote = "DLSS where the card has it, else FSR"; Impact = "GPU & VRAM: dlss/fsr/xess/dittosr add ~90-120 MB scratch (dlss-rr ~280 MB) but save huge GPU time vs native. dlss requires NVIDIA RTX."; Opts = @("default", "off", "dlss", "fsr", "xess", "dlss-rr", "dittosr") },
    @{ Key = "upscaler_mode";       Cat = "display"; Quick = $true;  Label = "Upscaler Mode";      Hint = "Internal render scale";          Default = "performance"; DefaultNote = "performance (0.5x)"; Impact = "High GPU & moderate VRAM: performance (0.5x) / ultra performance (0.333x) sharply raise FPS & lower render-target VRAM vs native."; Opts = @("default", "native", "ultra quality", "quality", "balanced", "performance", "ultra performance") },
    @{ Key = "frame_rate";          Cat = "display"; Quick = $true;  Label = "Frame Rate Cap";     Hint = "FPS target / pacing";            Default = "title";      DefaultNote = "title default (console target)"; Impact = "CPU/GPU/Thermals: capping to 30 or 60 smooths frame pacing & reduces power/heat; uncapped maximizes throughput."; Opts = @("default", "30", "40", "60", "72", "90", "120", "144", "165", "240", "uncapped") },
    @{ Key = "display_mode";        Cat = "display"; Quick = $false; Label = "Display Mode";       Hint = "Windowed or borderless";         Default = "windowed";   Impact = "Minimal perf impact. Note: HDR + exclusive fullscreen can conflict; borderless is recommended for alt-tab & HDR."; Opts = @("windowed", "borderless") },
    @{ Key = "monitor";             Cat = "display"; Quick = $false; Label = "Monitor";            Hint = "Target display index";           Default = "primary";    Impact = "No performance impact. Selects which connected monitor hosts the game window."; Opts = @("default", "primary", "1", "2", "3", "4") },
    @{ Key = "hdr";                 Cat = "display"; Quick = $false; Label = "HDR Output";         Hint = "Requires Windows HDR";           Default = "off";        Impact = "Low GPU/VRAM impact (~30-60 MB swapchain). Enable only on an HDR-capable display with Windows HDR turned on."; Opts = @("default", "off", "on") },
    @{ Key = "hdr_tonemap";         Cat = "display"; Quick = $false; Label = "HDR Tonemap";        Hint = "Tonemap curve operator";         Default = "off";        Impact = "Negligible GPU cost. Changes HDR highlight roll-off & color curve (renodrt/aces/dice/reinhard/game)."; Opts = @("default", "off", "game", "renodrt", "aces", "dice", "reinhard") },
    @{ Key = "upscaler_sharpening"; Cat = "display"; Quick = $false; Label = "Sharpening";         Hint = "Upscaler sharpen strength";      Default = "off";        Impact = "Negligible GPU cost. Higher values sharpen edges after DLSS/FSR/XeSS; may add ringing above 0.6."; Opts = @("default", "off", "0.1", "0.2", "0.3", "0.4", "0.5", "0.6", "0.7", "0.8", "0.9", "1") },
    @{ Key = "frame_cap";           Cat = "display"; Quick = $false; Label = "Engine Frame Cap";   Hint = "Secondary cap control";          Default = "off";        Impact = "CPU/GPU pacing: locks max FPS to reduce micro-stutter & CPU spikes (20-240 FPS)."; Opts = @("default", "off", "auto", "20", "30", "60", "90", "116", "120", "138", "144", "158", "165", "224", "240") },
    @{ Key = "frame_pacing";        Cat = "display"; Quick = $false; Label = "Frame Pacing";       Hint = "Cap vs smooth queue";            Default = "cap";        Impact = "Latency vs smoothness: smooth buffers frames to reduce visible hitches; cap minimizes input lag."; Opts = @("default", "cap", "smooth") },
    @{ Key = "frame_generation";    Cat = "display"; Quick = $false; Label = "Frame Generation";   Hint = "Interpolated frames";            Default = "off";        Impact = "Moderate-High VRAM (+400-700 MB scaled by res) & slight latency increase. Multiplies displayed FPS when GPU-bound."; Opts = @("default", "off", "2x", "3x", "4x") },
    @{ Key = "frame_generator";     Cat = "display"; Quick = $false; Label = "Frame Generator";    Hint = "FG backend library";             Default = "DLSS/FSR";   DefaultNote = "DLSS where the card has it, else FSR"; Impact = "Backend selection: dlss/skodar require NVIDIA RTX; fsr/xess/mvfg/ditto depend on downloaded bin\\ DLLs."; Opts = @("default", "dlss", "fsr", "mvfg", "ditto", "skodar", "xess") },
    @{ Key = "reflex";              Cat = "display"; Quick = $false; Label = "NVIDIA Reflex";      Hint = "RTX GPUs only";                  Default = "on (NV)";    DefaultNote = "on (NVIDIA GPUs)"; Impact = "Latency: lowers click-to-photon lag when GPU-bound on NVIDIA. Turn off if troubleshooting frame pacing."; Opts = @("default", "off", "on", "boost") },
    @{ Key = "anti_lag2";           Cat = "display"; Quick = $false; Label = "AMD Anti-Lag 2";     Hint = "Radeon GPUs only";               Default = "off";        Impact = "Latency: AMD driver tick pacing. Keep OFF on <=8 GB AMD cards if unstable or using Compact 8 GB AMD."; Opts = @("default", "off", "on") },
    @{ Key = "fsr_version";         Cat = "display"; Quick = $false; Label = "FSR Version";        Hint = "FSR 3.1 / 4 / Cyboman";          Default = "auto";       Impact = "GPU & quality: picks AMD FSR 3.1, FSR 4, Cyboman Exact, or Cyboman Lite Exact (frame reset on change)."; Opts = @("default", "fsr3", "fsr4", "cyboman_exact", "cyboman_lite_exact") },
    @{ Key = "upscaler_sharpener";  Cat = "display"; Quick = $false; Label = "Sharpener Filter*";  Hint = "RCAS / CAS / NIS";               Default = "rcas";       Impact = "Negligible GPU cost. Restart required. Selects sharpening filter (LARP_SHARPEN_MODE)."; Opts = @("default", "rcas", "cas", "nis") },
    @{ Key = "texture_sharpness";   Cat = "display"; Quick = $false; Label = "Texture Sharpness";  Hint = "Upscaler LOD bias";              Default = "sharp";      Impact = "Negligible perf. Sharp keeps full detail; Soft reduces shimmer on grates/fabric by 1 level."; Opts = @("default", "sharp", "soft", "off") },
    @{ Key = "scaling_mode";        Cat = "display"; Quick = $false; Label = "Title Render Scale"; Hint = "Native fallback ratio";          Default = "title";      DefaultNote = "title default (unused when upscaler is active)"; Impact = "High GPU & VRAM when no external upscaler (DLSS/FSR/XeSS) is active."; Opts = @("default", "1/1", "1/2", "2/3", "3/4", "4/5", "5/6", "7/8", "9/10", "11/12", "14/15", "29/30") },
    @{ Key = "taa";                 Cat = "display"; Quick = $false; Label = "Title TAA";          Hint = "Temporal AA pass";               Default = "title";      DefaultNote = "title default (kept ON with upscalers)"; Impact = "Low GPU cost. Stays ON with DLSS/FSR/DittoSR by default to keep camera jitter clean."; Opts = @("default", "0", "1", "2") },
    @{ Key = "sync_interval";       Cat = "display"; Quick = $false; Label = "Sync Interval";      Hint = "VSync divisor (cap=0)";          Default = "title";      DefaultNote = "title default (active only when cap=0)"; Impact = "Display pacing: active only when frame-rate cap is 0 (1=full refresh, 2=half)."; Opts = @("default", "1", "2", "3", "4") },
    @{ Key = "stretch";             Cat = "display"; Quick = $false; Label = "Stretch Fill*";      Hint = "LARP_STRETCH";                   Default = "off";        Impact = "Zero perf impact. Stretches image to fill window instead of letterboxing."; Opts = $script:BcSwitchOpts },
    @{ Key = "exposure";            Cat = "display"; Quick = $false; Label = "Exposure (EV)";      Hint = "Live brightness offset";         Default = "0.0 EV";     Impact = "Zero perf impact. Adjusts finished picture brightness (-2.0 to +2.0 EV)."; Opts = @("default", "-2.0", "-1.5", "-1.0", "-0.75", "-0.5", "-0.25", "0.0", "+0.25", "+0.5", "+0.75", "+1.0", "+1.5", "+2.0") },
    @{ Key = "gamma";               Cat = "display"; Quick = $false; Label = "Gamma";              Hint = "Default 15 (2.4 gamma)";         Default = "15 (2.4)";   Impact = "Zero perf impact. Adjusts SDR display gamma curve."; Opts = @("default", "0", "5", "10", "12", "15", "18", "20", "25", "30") },
    @{ Key = "color_filter";        Cat = "display"; Quick = $false; Label = "Color Filter (%)";   Hint = "Yellow-cast reduction";          Default = "0%";         Impact = "Negligible GPU cost. 0%=unchanged, 100%=max linear-light yellow-cast reduction."; Opts = @("default", "0", "20", "40", "60", "80", "100") },
    @{ Key = "hdr_peak_brightness"; Cat = "display"; Quick = $false; Label = "HDR Game Peak";      Hint = "Game highlight nits";            Default = "1000";       DefaultNote = "1000 nits (title default)"; Impact = "Zero perf impact. Match to your HDR monitor peak luminance (game default 1000)."; Opts = @("default", "400", "600", "800", "1000", "1200", "1500", "2000", "3000", "4000") },
    @{ Key = "hdr_black_level";     Cat = "display"; Quick = $false; Label = "HDR Black Level";    Hint = "Game HDR shadow level";          Default = "50";         DefaultNote = "50 (title default)"; Impact = "Zero perf impact. Lower values deepen shadows (game default 50)."; Opts = @("default", "0", "10", "20", "30", "40", "50", "60", "70", "80", "90", "100") },
    @{ Key = "hdr_brightness";      Cat = "display"; Quick = $false; Label = "HDR Game Bright";    Hint = "Overall HDR intensity";          Default = "50";         DefaultNote = "50 (title default)"; Impact = "Zero perf impact. Shifts overall HDR brightness under peak cap (game default 50)."; Opts = @("default", "0", "10", "20", "30", "40", "50", "60", "70", "80", "90", "100") },
    @{ Key = "hdr_paper_white";     Cat = "display"; Quick = $false; Label = "HDR UI Paper White"; Hint = "HUD nits (80-1000)";             Default = "Win SDR";    DefaultNote = "Windows SDR white"; Impact = "Zero perf impact. Controls SDR HUD/menu brightness when HDR is ON."; Opts = @("default", "80", "100", "120", "150", "180", "200", "240", "300", "400", "500", "600", "800", "1000") },
    @{ Key = "hdr_max_nits";        Cat = "display"; Quick = $false; Label = "HDR Max Nits*";      Hint = "EDID peak override";             Default = "auto";       DefaultNote = "auto (monitor EDID)"; Impact = "Restart required. Zero perf impact. Overrides reported display peak nits."; Opts = @("default", "auto", "400", "600", "800", "1000", "1500", "2000", "4000", "10000") },
    @{ Key = "hdr_full_frame_nits"; Cat = "display"; Quick = $false; Label = "HDR Full-Frame*";    Hint = "Sustained nits override";        Default = "auto";       DefaultNote = "auto (monitor EDID)"; Impact = "Restart required. Zero perf impact. Overrides full-screen sustained HDR nits."; Opts = @("default", "auto", "150", "200", "250", "300", "400", "600", "800", "1000", "1500", "2000") },
    @{ Key = "hdr_min_nits";        Cat = "display"; Quick = $false; Label = "HDR Min Nits*";      Hint = "OLED: 0.0000";                   Default = "auto";       DefaultNote = "auto (monitor EDID)"; Impact = "Restart required. Zero perf impact. Sets HDR minimum black floor metadata."; Opts = @("default", "auto", "0.0000", "0.0001", "0.001", "0.005", "0.01", "0.05", "0.1") },
    @{ Key = "hdr_peak_nits";       Cat = "display"; Quick = $false; Label = "HDR TM Peak";        Hint = "Tonemap peak nits";              Default = "display";    DefaultNote = "display peak"; Impact = "Zero perf impact. Peak highlight luminance for RenoDX pre-HUD HDR tonemapper."; Opts = @("default", "display", "400", "600", "800", "1000", "1500", "2000", "4000") },
    @{ Key = "hdr_game_nits";       Cat = "display"; Quick = $false; Label = "HDR Scene White";    Hint = "203 nits reference";             Default = "203";        DefaultNote = "203 nits"; Impact = "Zero perf impact. Scene paper white for RenoDX pre-HUD HDR tonemapper."; Opts = @("default", "150", "175", "203", "250", "300") },
    @{ Key = "hdr_black_floor";     Cat = "display"; Quick = $false; Label = "HDR Black Floor";    Hint = "OLEDs: 0.05-0.2";                Default = "0";          Impact = "Zero perf impact. Lowers raised blacks without crushing shadows."; Opts = @("default", "0", "0.05", "0.1", "0.15", "0.2", "0.3") },
    @{ Key = "hdr_highlights";      Cat = "display"; Quick = $false; Label = "HDR Highlights";     Hint = "1 = neutral";                    Default = "1";          DefaultNote = "1 (neutral)"; Impact = "Zero perf impact. Highlight gain in HDR tone mapper."; Opts = @("default", "0.5", "0.75", "0.9", "1", "1.1", "1.25", "1.5") },
    @{ Key = "hdr_shadows";         Cat = "display"; Quick = $false; Label = "HDR Shadows";        Hint = "1 = neutral";                    Default = "1";          DefaultNote = "1 (neutral)"; Impact = "Zero perf impact. Shadow lift/depth in HDR tone mapper."; Opts = @("default", "0.5", "0.75", "0.9", "1", "1.1", "1.25", "1.5") },
    @{ Key = "hdr_contrast";        Cat = "display"; Quick = $false; Label = "HDR Contrast";       Hint = "1 = neutral";                    Default = "1";          DefaultNote = "1 (neutral)"; Impact = "Zero perf impact. Mid-grey contrast in HDR tone mapper."; Opts = @("default", "0.75", "0.9", "1", "1.1", "1.25") },
    @{ Key = "hdr_saturation";      Cat = "display"; Quick = $false; Label = "HDR Saturation";     Hint = "1 = neutral";                    Default = "1";          DefaultNote = "1 (neutral)"; Impact = "Zero perf impact. Global color saturation in HDR tone mapper."; Opts = @("default", "0.75", "0.9", "1", "1.1", "1.25") },
    @{ Key = "hdr_vignette";        Cat = "display"; Quick = $false; Label = "HDR Vignette";       Hint = "0=off, 1=game default";          Default = "1";          DefaultNote = "1 (game default)"; Impact = "Zero perf impact. Controls game vignette strength under HDR tone mapper."; Opts = @("default", "0", "0.25", "0.5", "0.75", "1") },
    @{ Key = "vsync";               Cat = "display"; Quick = $false; Label = "VSync*";             Hint = "LARP_VSYNC (restart req)";       Default = "off";        Impact = "Restart required. Zero-cache display sync toggle (caps present pacing to monitor refresh)."; Opts = $script:BcSwitchOpts },
    @{ Key = "present_vsync";       Cat = "display"; Quick = $false; Label = "Present VSync*";     Hint = "LARP_PRESENT_VSYNC";             Default = "off";        Impact = "Restart required. Enables VSync directly at swapchain present."; Opts = $script:BcSwitchOpts },
    @{ Key = "no_tearing";          Cat = "display"; Quick = $false; Label = "Disable Tearing*";   Hint = "LARP_NO_TEARING";                Default = "off";        Impact = "Restart required. Disables DXGI ALLOW_TEARING flag for tear-free windowed/borderless presentation."; Opts = $script:BcSwitchOpts },
    @{ Key = "dark_edges";          Cat = "display"; Quick = $false; Label = "Dark Edges Gradient"; Hint = "Live zero-cache post-FX";       Default = "on";         Impact = "Live toggle, zero cache impact. Controls screen-edge darkening gradient independently from vignette."; Opts = $script:BcSwitchOpts },
    @{ Key = "depth_of_field";      Cat = "display"; Quick = $false; Label = "Depth of Field";     Hint = "Live zero-cache post-FX";        Default = "on";         Impact = "Live toggle, zero cache impact. Disabling keeps distant backgrounds crisp without rebuilding shaders."; Opts = $script:BcSwitchOpts },
    @{ Key = "no_aim_vignette";     Cat = "display"; Quick = $false; Label = "No Aim Vignette*";   Hint = "LARP_NO_AIM_VIGNETTE";           Default = "off";        Impact = "Restart required, zero cache impact. Removes dark vignette while aiming down sights."; Opts = $script:BcSwitchOpts },
    @{ Key = "screenfx_vignette";   Cat = "display"; Quick = $false; Label = "ScreenFX Vignette";  Hint = "Live zero-cache post-FX";        Default = "on";         Impact = "Live toggle, zero cache impact. Controls title ScreenFX vignette pass independently from Dark Edges."; Opts = $script:BcSwitchOpts },
    @{ Key = "screenfx_grain";      Cat = "display"; Quick = $false; Label = "ScreenFX Film Grain"; Hint = "Live zero-cache post-FX";       Default = "on";         Impact = "Live toggle, zero cache impact. Turns film grain on or off without shader rebuilds."; Opts = $script:BcSwitchOpts },
    @{ Key = "screenfx_flares";     Cat = "display"; Quick = $false; Label = "ScreenFX Lens Flares"; Hint = "Live zero-cache post-FX";      Default = "on";         Impact = "Live toggle, zero cache impact. Toggles screen-space lens flare overlays."; Opts = $script:BcSwitchOpts },
    @{ Key = "screenfx_ca";         Cat = "display"; Quick = $false; Label = "Chromatic Aberration"; Hint = "Live zero-cache post-FX";      Default = "on";         Impact = "Live toggle, zero cache impact. Disables ScreenFX RGB color fringing at screen edges."; Opts = $script:BcSwitchOpts },
    @{ Key = "luma_sharpen";        Cat = "display"; Quick = $false; Label = "LumaSharpen*";       Hint = "Opt-in post-FX sharpen";         Default = "0";          Impact = "Restart required, zero cache impact. Opt-in luminance sharpening strength (0=off up to 2)."; Opts = @("default", "0", "0.25", "0.5", "0.75", "1", "1.5", "2") },
    @{ Key = "vibrance";            Cat = "display"; Quick = $false; Label = "Vibrance*";          Hint = "Opt-in color vibrance";          Default = "0";          Impact = "Restart required, zero cache impact. Adjusts subtle saturation boost or muting (-0.5 to +1)."; Opts = @("default", "-0.5", "-0.25", "0", "0.15", "0.25", "0.5", "0.75", "1") },
    @{ Key = "no_letterbox";        Cat = "display"; Quick = $false; Label = "No Letterbox*";      Hint = "Ultrawide cutscenes";            Default = "off";        Impact = "Restart required, zero cache impact. Removes cutscene letterbox bars (supports 32:9 zoom)."; Opts = $script:BcSwitchOpts },
    @{ Key = "uw_cutscenes";        Cat = "display"; Quick = $false; Label = "UW Cutscenes*";      Hint = "LARP_UW_CUTSCENES";              Default = "original";   Impact = "Restart required, zero cache impact. Selects ultrawide cutscene framing (original 16:9 or fill zoom)."; Opts = @("default", "original", "fill") },
    @{ Key = "uw_map";              Cat = "display"; Quick = $false; Label = "Ultrawide Map*";     Hint = "LARP_UW_MAP";                    Default = "off";        Impact = "Restart required, zero cache impact. Fits world map interactions cleanly on ultrawide displays."; Opts = $script:BcSwitchOpts },
    @{ Key = "first_person_key";    Cat = "display"; Quick = $false; Label = "First-Person Hotkey"; Hint = "F11 reserved (profiler)";       Default = "f7";         Impact = "Live toggle. Remaps the first-person camera toggle key (LARP_FIRST_PERSON_KEY). F11 is strictly reserved for profiling/HDR."; Opts = @("default", "f7", "f8", "f12", "home", "insert", "end", "pageup", "pagedown") },

    # --- GRAPHICS & RAY TRACING ---
    @{ Key = "ray_tracing";         Cat = "graphics"; Quick = $true;  Label = "Ray Tracing";        Hint = "RT shadows & GI";                Default = "full";     Impact = "High GPU & VRAM (-450 MB off / -200 MB reduced / +250 MB full). Turning off gives the largest GPU speedup on older/4 GB cards."; Opts = @("default", "off", "reduced", "full") },
    @{ Key = "texture_detail";      Cat = "graphics"; Quick = $true;  Label = "Texture Detail";     Hint = "Each drop cuts ~75% near tex";   Default = "full";     Impact = "Very High VRAM (-950 MB at -1, -1550 MB at -2, -2150 MB at -3). Best single lever for 3-8 GB GPUs with minimal CPU/GPU cost."; Opts = @("default", "full", "1 level down", "2 levels down", "3 levels down") },
    @{ Key = "texture_cache";       Cat = "graphics"; Quick = $true;  Label = "Texture Cache Cap";  Hint = "LARP_KEPT_MIPS_MB";              Default = "auto";     DefaultNote = "auto (target/24, 128-1024 MiB)"; Impact = "High VRAM (-320 MB at 64mb, -150 MB at 256mb up to +2600 MB at 4gb). Higher values reduce streaming pop-in & CPU decompression if you have spare VRAM."; Opts = @("default", "64mb", "256mb", "512mb", "1gb", "2gb", "4gb", "no cap") },
    @{ Key = "graphics";            Cat = "graphics"; Quick = $false; Label = "Graphics Tier";      Hint = "Console default or ultra";       Default = "console";  DefaultNote = "console tier (stock series-x / series-s)"; Impact = "Very High VRAM (+1500 MB ultra) & heavy GPU load across shadows, reflections, volumetrics, and LODs."; Opts = @("default", "ultra") },
    @{ Key = "reflection_resolution"; Cat = "graphics"; Quick = $false; Label = "Reflection Res";   Hint = "Half or full resolution";        Default = "half";     DefaultNote = "half (engine stock; presets may override to full)"; Impact = "High GPU & VRAM (+320 MB full). Keep half on <=8 GB GPUs."; Opts = @("default", "half", "full") },
    @{ Key = "full_size_reflections"; Cat = "graphics"; Quick = $false; Label = "Full-Size Car Refl*"; Hint = "Car paint at GI High";        Default = "off";      Impact = "Restart required. High GPU & VRAM: traces car-paint reflections at full render size (glass/water stay half). Leave off on <=10 GB cards."; Opts = $script:BcSwitchOpts },
    @{ Key = "distant_rt_shadows";  Cat = "graphics"; Quick = $false; Label = "Distant RT Shadows"; Hint = "4 distant RT shadow passes";     Default = "on";       Impact = "Moderate GPU & ~80 MB VRAM (boot-time). Off skips distant RT shadow compute passes without removing close RT shadows."; Opts = $script:BcSwitchOpts },
    @{ Key = "rt_local_shadows";    Cat = "graphics"; Quick = $false; Label = "RT Local Shadows*";  Hint = "Boot-sized pool (1 vs 33)";      Default = "title";    DefaultNote = "title/console default (RX 9000 auto-uses low if unstable)"; Impact = "Restart required. High GPU/VRAM at medium+ (33-slot pool vs 1 at low). RX 9000 auto-uses low when unstable."; Opts = $script:BcQualityOpts },
    @{ Key = "rt_directional_shadows"; Cat = "graphics"; Quick = $false; Label = "RT Sun Shadows";  Hint = "Low=Series X; Medium+ sharper";   Default = "title";    DefaultNote = "title/console default (low on stock Series X)"; Impact = "Moderate-High GPU cost. Low matches stock Series X; built-in RT presets keep medium+ to avoid blocky indoor shadows."; Opts = $script:BcQualityOpts },
    @{ Key = "rt_lod_light_shadows"; Cat = "graphics"; Quick = $false; Label = "RT Distant Lights*"; Hint = "Restart required";              Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Low-Moderate GPU/RT cost for distant light ray-traced shadows."; Opts = $script:BcSwitchOpts },
    @{ Key = "rt_dynamic_shadows";  Cat = "graphics"; Quick = $false; Label = "RT Moving Shadows*"; Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Moderate GPU/CPU BVH cost for moving object ray-traced shadows."; Opts = $script:BcSwitchOpts },
    @{ Key = "bvh_quality";         Cat = "graphics"; Quick = $false; Label = "BVH / RT Struct*";   Hint = "Restart required (incl. ultra+)"; Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Moderate-High CPU, GPU & VRAM for RT acceleration structures. Lowering helps tight 4-8 GB VRAM & CPU-bound scenes."; Opts = @("default", "low", "medium", "high", "ultra", "ultra+") },
    @{ Key = "directional_shadow_quality"; Cat = "graphics"; Quick = $false; Label = "Sun Shadows";   Hint = "1280/1536/2048/4096 maps";       Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU & VRAM: controls shadow map resolution. Low cuts shadow fill cost noticeably."; Opts = $script:BcQualityOpts },
    @{ Key = "local_shadow_quality"; Cat = "graphics"; Quick = $false; Label = "Local Shadows";     Hint = "Point/spot light shadows";       Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU & VRAM in night city scenes with many lamps & headlights."; Opts = $script:BcQualityOpts },
    @{ Key = "shadow_soft_shadows"; Cat = "graphics"; Quick = $false; Label = "Soft Shadows";       Hint = "PCF/PCSS softness";              Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost. Low uses sharper, cheaper shadow filtering."; Opts = $script:BcQualityOpts },
    @{ Key = "shadow_long_shadows"; Cat = "graphics"; Quick = $false; Label = "Long Shadows*";      Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Low-Moderate GPU cost at sunrise/sunset angles."; Opts = $script:BcSwitchOpts },
    @{ Key = "shadow_grass_shadows"; Cat = "graphics"; Quick = $false; Label = "Grass Shadows";     Hint = "Foliage shadow detail";          Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU cost in dense foliage areas (Keys/Everglades)."; Opts = $script:BcQualityOpts },
    @{ Key = "shadow_particle_shadows"; Cat = "graphics"; Quick = $false; Label = "Particle Shadows*"; Hint = "Restart required";             Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Low GPU cost; adds depth to smoke/explosions."; Opts = $script:BcSwitchOpts },
    @{ Key = "shadow_alpha_shadow_quality"; Cat = "graphics"; Quick = $false; Label = "Alpha Shadows"; Hint = "1/4, 1/2, or full res";         Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost for leaves, fences & grated shadows."; Opts = $script:BcQualityHighOpts },
    @{ Key = "shadow_alpha_tinted_shadows"; Cat = "graphics"; Quick = $false; Label = "Tinted Shadows*"; Hint = "Restart required";             Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Small GPU cost for colored glass/transparent shadows."; Opts = $script:BcSwitchOpts },
    @{ Key = "global_illumination_quality"; Cat = "graphics"; Quick = $false; Label = "Global Illum."; Hint = "Bounce lighting quality";       Default = "title";    DefaultNote = "title/console default"; Impact = "High GPU & moderate VRAM. Low saves substantial GPU time in sunlit & neon scenes."; Opts = $script:BcQualityOpts },
    @{ Key = "reflection_quality";  Cat = "graphics"; Quick = $false; Label = "Reflection Quality"; Hint = "Env & specular quality";         Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate-High GPU & VRAM. Lowering trims shader cost on wet roads & glass."; Opts = $script:BcQualityOpts },
    @{ Key = "mirror_quality";      Cat = "graphics"; Quick = $false; Label = "Mirror Quality";     Hint = "Interior & vehicle mirrors";     Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU/CPU cost when mirrors are in view."; Opts = $script:BcQualityOpts },
    @{ Key = "lighting_quality";    Cat = "graphics"; Quick = $false; Label = "Lighting Quality";   Hint = "Shading & light loops";          Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU cost across city interiors and night lighting."; Opts = $script:BcQualityOpts },
    @{ Key = "ambient_lighting_quality"; Cat = "graphics"; Quick = $false; Label = "Ambient Light";   Hint = "AO & ambient fill";              Default = "medium";   DefaultNote = "medium (title default)"; Impact = "Low-Moderate GPU cost. Good win on integrated/older GPUs."; Opts = $script:BcQualityOpts },
    @{ Key = "particle_quality";    Cat = "graphics"; Quick = $false; Label = "Particle Quality";   Hint = "Explosions, rain, sparks";       Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU overdraw during explosions, smoke & storms."; Opts = $script:BcQualityOpts },
    @{ Key = "particle_lighting_quality"; Cat = "graphics"; Quick = $false; Label = "Particle Light"; Hint = "Light on smoke/VFX";            Default = "low";      DefaultNote = "low (title default)"; Impact = "Low-Moderate GPU cost during explosions and heavy weather."; Opts = $script:BcQualityOpts },
    @{ Key = "volumetrics_quality"; Cat = "graphics"; Quick = $false; Label = "Volumetrics";        Hint = "Fog, haze & light shafts";       Default = "title";    DefaultNote = "title/console default"; Impact = "High GPU & moderate VRAM in fog/storm/night scenes. Big win setting to low on weak GPUs."; Opts = $script:BcQualityOpts },
    @{ Key = "volumetrics_lighting_quality"; Cat = "graphics"; Quick = $false; Label = "Vol. Lighting"; Hint = "Light scatter in fog";         Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost in hazy/night lighting."; Opts = $script:BcQualityOpts },
    @{ Key = "volumetrics_raymarch_quality"; Cat = "graphics"; Quick = $false; Label = "Vol. Raymarch"; Hint = "Raymarch step count";          Default = "medium";   DefaultNote = "medium (title default)"; Impact = "Moderate-High GPU cost; fewer steps speeds up volumetric fog/clouds."; Opts = $script:BcQualityOpts },
    @{ Key = "volumetrics_raymarch_resolution_unclamped"; Cat = "graphics"; Quick = $false; Label = "Vol. Full Res*"; Hint = "Restart required!"; Default = "title";  DefaultNote = "title/console default"; Impact = "Restart required! High GPU & VRAM impact. Keep off on <=8 GB GPUs (changing live in-game can cause DXGI device loss)."; Opts = $script:BcSwitchOpts },
    @{ Key = "water_quality";       Cat = "graphics"; Quick = $false; Label = "Water Quality";      Hint = "Ocean & wave shading";           Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU cost along Vice Beach & ocean views."; Opts = $script:BcQualityOpts },
    @{ Key = "water_lighting_quality"; Cat = "graphics"; Quick = $false; Label = "Water Lighting";  Hint = "Caustics & water scatter";       Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost near water."; Opts = $script:BcQualityOpts },
    @{ Key = "water_simulation_quality"; Cat = "graphics"; Quick = $false; Label = "Water Sim";       Hint = "Foam & buoyancy mesh";           Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate CPU/GPU cost near coastline."; Opts = $script:BcQualityOpts },
    @{ Key = "water_surface_wave_sim_quality"; Cat = "graphics"; Quick = $false; Label = "Wave Sim";  Hint = "Surface wave detail";            Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU compute cost near water."; Opts = $script:BcQualityOpts },
    @{ Key = "water_tessellation_quality"; Cat = "graphics"; Quick = $false; Label = "Water Tess.";   Hint = "Wave geometric detail";          Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost (especially on older/NoMesh GPUs)."; Opts = $script:BcQualityOpts },
    @{ Key = "water_reflection_res_x"; Cat = "graphics"; Quick = $false; Label = "Water Refl W*";   Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Moderate VRAM/GPU along oceans. Use 256 for 4 GB VRAM or 512 for UMA."; Opts = @("default", "256", "512", "1024", "2048") },
    @{ Key = "water_reflection_res_y"; Cat = "graphics"; Quick = $false; Label = "Water Refl H*";   Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Moderate VRAM/GPU along oceans. Use 128 for 4 GB VRAM or 256 for UMA."; Opts = @("default", "128", "256", "512", "1024") },
    @{ Key = "water_reflection_ssr"; Cat = "graphics"; Quick = $false; Label = "Water SSR*";        Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Low-Moderate GPU cost; off trims coastal reflection cost."; Opts = $script:BcSwitchOpts },
    @{ Key = "subsurface_scatter_quality"; Cat = "graphics"; Quick = $false; Label = "Subsurface Scat."; Hint = "Skin & organic lighting";     Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost on close-up characters."; Opts = $script:BcQualityOpts },
    @{ Key = "tessellation";        Cat = "graphics"; Quick = $false; Label = "Tessellation";       Hint = "Surface subdivision";            Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU cost on roads/terrain; older GPUs benefit strongly from low."; Opts = $script:BcQualityOpts },
    @{ Key = "tree_quality";        Cat = "graphics"; Quick = $false; Label = "Tree Quality";       Hint = "Canopy density & detail";        Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU/CPU cost in palm & forest areas."; Opts = $script:BcQualityOpts },
    @{ Key = "tree_tessellation_enabled"; Cat = "graphics"; Quick = $false; Label = "Tree Tess.*";    Hint = "Restart required";               Default = "off";      DefaultNote = "off (ButterCream default)"; Impact = "Restart required. Low-Moderate GPU cost; turn off to avoid geometry spikes on older GPUs."; Opts = $script:BcSwitchOpts },
    @{ Key = "decal_quality";       Cat = "graphics"; Quick = $false; Label = "Decal Quality";      Hint = "Bullet holes, tire marks";       Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU/VRAM cost during firefights & chases."; Opts = $script:BcQualityOpts },
    @{ Key = "deepsurface_quality"; Cat = "graphics"; Quick = $false; Label = "Deep Surfaces";      Hint = "Sand/mud deformation";           Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU/VRAM cost on Vice Beach & off-road."; Opts = $script:BcQualityOpts },
    @{ Key = "fur_display_quality"; Cat = "graphics"; Quick = $false; Label = "Fur Quality";        Hint = "Shell-fur shading";              Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU cost on characters/animals."; Opts = $script:BcQualityOpts },
    @{ Key = "hair_display_quality"; Cat = "graphics"; Quick = $false; Label = "Hair Quality";      Hint = "Strand shading detail";          Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU cost during close-up cutscenes/Lucia hair."; Opts = $script:BcQualityOpts },
    @{ Key = "hair_simulation_quality"; Cat = "graphics"; Quick = $false; Label = "Hair Physics";   Hint = "Strand motion solver";           Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate CPU/GPU compute cost."; Opts = $script:BcQualityOpts },
    @{ Key = "hair_gpu_memory_budget"; Cat = "graphics"; Quick = $false; Label = "Hair VRAM Budget"; Hint = "Hair buffer cap";               Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate VRAM saving at low on 4-6 GB GPUs."; Opts = $script:BcQualityOpts },
    @{ Key = "pom_quality";         Cat = "graphics"; Quick = $false; Label = "Parallax (POM)";     Hint = "Surface depth illusion";         Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU pixel-shader cost on cobblestone & brick."; Opts = $script:BcQualityOpts },
    @{ Key = "ssro_sample_count";   Cat = "graphics"; Quick = $false; Label = "SSRO Samples";       Hint = "1/2/4/8 screen samples";         Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost. 1 is fastest for 4 GB / legacy GPUs."; Opts = @("default", "1", "2", "4", "8") },
    @{ Key = "map_msaa";            Cat = "graphics"; Quick = $false; Label = "Map MSAA*";          Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Small GPU/VRAM cost for crisp minimap edges."; Opts = $script:BcSwitchOpts },
    @{ Key = "vrs_enabled";         Cat = "graphics"; Quick = $false; Label = "Variable Rate Shd*"; Hint = "Restart required";               Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. GPU speedup when ON; turn off only for maximum sharpness on 12+ GB cards."; Opts = $script:BcSwitchOpts },
    @{ Key = "timecycle_quality";   Cat = "graphics"; Quick = $false; Label = "Timecycle Quality";  Hint = "Sky & weather effects";          Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU cost for atmospheric transitions."; Opts = $script:BcQualityOpts },
    @{ Key = "texture_quality";     Cat = "graphics"; Quick = $false; Label = "Texture Qual (ini)"; Hint = "Base title knob";                Default = "title";    DefaultNote = "title/console default (no reader found)"; Impact = "No proven standalone VRAM impact (use Texture Detail for real VRAM savings)."; Opts = $script:BcQualityOpts },
    @{ Key = "texture_streaming_quality"; Cat = "graphics"; Quick = $false; Label = "Tex Stream Qual"; Hint = "Streamer priority";             Default = "title";    DefaultNote = "title/console default"; Impact = "CPU/IO/VRAM balance: lower trims streaming queue pressure on tight cards."; Opts = $script:BcQualityOpts },
    @{ Key = "max_tex_upgrades_per_frame"; Cat = "graphics"; Quick = $false; Label = "Tex Upgrades/Fr"; Hint = "Cap mip promotions";          Default = "title";    DefaultNote = "title/console default"; Impact = "CPU/IO hitch control: lower values (2-5) smooth fast driving stutters; higher sharpens textures sooner."; Opts = @("default", "1", "2", "5", "10", "20", "40") },
    @{ Key = "ped_max_texture_quality"; Cat = "graphics"; Quick = $false; Label = "Ped Tex Limit";  Hint = "People texture cap";             Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate VRAM saving on crowds when lowered."; Opts = $script:BcQualityOpts },
    @{ Key = "ped_prop_max_texture_quality"; Cat = "graphics"; Quick = $false; Label = "Ped Prop Tex"; Hint = "Hats/glasses/props";           Default = "title";    DefaultNote = "title/console default"; Impact = "Low VRAM saving on busy sidewalks."; Opts = $script:BcQualityOpts },
    @{ Key = "vehicle_max_texture_quality"; Cat = "graphics"; Quick = $false; Label = "Vehicle Tex";  Hint = "Car paint & interiors";          Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate VRAM saving in heavy traffic."; Opts = $script:BcQualityOpts },
    @{ Key = "weapon_max_texture_quality"; Cat = "graphics"; Quick = $false; Label = "Weapon Tex";    Hint = "First/third-person guns";        Default = "title";    DefaultNote = "title/console default"; Impact = "Low VRAM saving; keep high unless extremely VRAM-starved."; Opts = $script:BcQualityOpts },
    @{ Key = "manual_mip_bias";     Cat = "graphics"; Quick = $false; Label = "Manual Mip Bias";    Hint = "Neg=sharp, Pos=soft";            Default = "title";    DefaultNote = "title/console default"; Impact = "Negligible perf; negative values sharpen distant textures (can shimmer), positive soften."; Opts = @("default", "-2", "-1", "-0.5", "0", "0.5", "1") },
    @{ Key = "internal_sharpen";    Cat = "graphics"; Quick = $false; Label = "Internal Sharpen";   Hint = "Title sharpen pass";             Default = "title";    DefaultNote = "title/console default"; Impact = "Negligible GPU cost. Pairs with Sharpen Strength."; Opts = $script:BcSwitchOpts },
    @{ Key = "sharpen_intensity";   Cat = "graphics"; Quick = $false; Label = "Sharpen Strength";   Hint = "Title sharpen amount";           Default = "title";    DefaultNote = "title/console default"; Impact = "Negligible GPU cost. Adjust 0.25-1.0 when Internal Sharpen is on."; Opts = @("default", "0", "0.25", "0.5", "0.75", "1", "1.25", "1.5", "2") },
    @{ Key = "heat_haze";           Cat = "graphics"; Quick = $false; Label = "Heat Haze";          Hint = "Shimmer distortion";             Default = "on";       Impact = "Low GPU cost. Off removes heat-haze distortion shimmer for sharper distance clarity."; Opts = $script:BcSwitchOpts },
    @{ Key = "alpha_transmission";  Cat = "graphics"; Quick = $false; Label = "Alpha Transm.";      Hint = "Leaves & cloth translucency";    Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate GPU cost in dense palm/foliage scenes."; Opts = $script:BcQualityOpts },
    @{ Key = "decoration_resolution_shift"; Cat = "graphics"; Quick = $false; Label = "Deco Tex Shift"; Hint = "Power-of-2 shift down";      Default = "title";    DefaultNote = "title/console default"; Impact = "VRAM saver: higher shift (1-3) halves/quarters decoration texture size per step."; Opts = @("default", "0", "1", "2", "3") },
    @{ Key = "directional_screen_space_shadow_quality"; Cat = "graphics"; Quick = $false; Label = "Sun Contact Shdw"; Hint = "0..1 screen-space";  Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU cost for crisp close-up sun contact shadows."; Opts = @("default", "0", "0.25", "0.5", "0.75", "1") },
    @{ Key = "world_height_shadow_quality"; Cat = "graphics"; Quick = $false; Label = "Height Shadow Qual"; Hint = "0..1 terrain shadow";      Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU cost for distant terrain height-map shadows."; Opts = @("default", "0", "0.25", "0.5", "0.75", "1") },
    @{ Key = "terrain_virtual_texture_quality"; Cat = "graphics"; Quick = $false; Label = "Terrain VT Qual"; Hint = "Streamed terrain VT";     Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate VRAM & streaming IO cost across open terrain."; Opts = $script:BcQualityHighOpts },
    @{ Key = "lens_flares_screen_res_div_exponent"; Cat = "graphics"; Quick = $false; Label = "Lens Flare Div"; Hint = "Resolution shift";      Default = "title";    DefaultNote = "title/console default"; Impact = "Small GPU savings on bright headlights/sun glare at 2-4."; Opts = @("default", "0", "1", "2", "3", "4") },
    @{ Key = "tex_lod_scale_global"; Cat = "graphics"; Quick = $false; Label = "Tex Dist (Global)"; Hint = "All textures LOD scale";        Default = "title";    DefaultNote = "title/console default"; Impact = "VRAM & streaming IO: lower values reduce high-res texture distance & VRAM pressure."; Opts = $script:BcLodScaleOpts },
    @{ Key = "tex_lod_scale_buildings"; Cat = "graphics"; Quick = $false; Label = "Tex Dist (Bldgs)"; Hint = "Building texture dist";       Default = "title";    DefaultNote = "title/console default"; Impact = "VRAM & streaming IO in Downtown skylines."; Opts = $script:BcLodScaleOpts },
    @{ Key = "tex_lod_scale_objects"; Cat = "graphics"; Quick = $false; Label = "Tex Dist (Props)"; Hint = "Object texture dist";          Default = "title";    DefaultNote = "title/console default"; Impact = "VRAM & streaming IO on street props."; Opts = $script:BcLodScaleOpts },
    @{ Key = "tex_lod_scale_hd";    Cat = "graphics"; Quick = $false; Label = "Tex Dist (HD)";      Hint = "High-detail models";             Default = "title";    DefaultNote = "title/console default"; Impact = "VRAM saver on close-range HD assets."; Opts = $script:BcLodScaleOpts },
    @{ Key = "tex_lod_scale_lod";   Cat = "graphics"; Quick = $false; Label = "Tex Dist (Distant)"; Hint = "Distant LOD textures";           Default = "title";    DefaultNote = "title/console default"; Impact = "Low VRAM/IO impact on far skyline models."; Opts = @("default", "0.5", "1", "1.5", "2", "4", "8") },
    @{ Key = "aniso_16";            Cat = "graphics"; Quick = $false; Label = "16x Anisotropic*";   Hint = "Runtime sampler (no PSO key)";   Default = "off";      Impact = "Restart required. Runtime sampler descriptor override (no shader-cache rebuild required). Sharpens oblique road & ground textures."; Opts = $script:BcSwitchOpts },

    # --- CAMERA, WORLD & AI ---
    @{ Key = "draw_scale";          Cat = "world"; Quick = $false; Label = "Draw Distance";         Hint = "20% to 150% LOD scale";      Default = "100%";     Impact = "High CPU, GPU & VRAM (+8 MB/% from 100%). Lowering to 30-60% boosts FPS & cuts geometry memory strongly."; Opts = @("default", "20%", "30%", "40%", "50%", "60%", "70%", "80%", "90%", "100%", "125%", "150%") },
    @{ Key = "crowd_density";       Cat = "world"; Quick = $false; Label = "Crowd Density";         Hint = "Pedestrian spawn scale";     Default = "100%";     Impact = "High CPU (AI/anim) & moderate VRAM (+3 MB/%). Lowering to 25% helps weak CPUs & 4 GB cards."; Opts = @("default", "0%", "10%", "25%", "40%", "50%", "65%", "75%", "85%", "100%", "125%", "150%") },
    @{ Key = "traffic_density";     Cat = "world"; Quick = $false; Label = "Traffic Density";       Hint = "Vehicle spawn scale";        Default = "100%";     Impact = "High CPU (physics/AI) & moderate VRAM (+4 MB/%). Lowering to 25% helps CPU-bound areas & highway drives."; Opts = @("default", "0%", "10%", "25%", "40%", "50%", "65%", "75%", "85%", "100%", "125%", "150%") },
    @{ Key = "lod_scale";           Cat = "world"; Quick = $false; Label = "Object LOD Dist";       Hint = "Mesh detail distance";       Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate-High CPU & GPU draw-call load. 0.25-0.5 cuts far geometry cost heavily."; Opts = @("default", "0.25", "0.5", "0.75", "1", "1.5", "2", "4") },
    @{ Key = "grass_lod";           Cat = "world"; Quick = $false; Label = "Grass LOD Dist";        Hint = "Foliage draw distance";      Default = "title";    DefaultNote = "title/console default"; Impact = "Moderate GPU/VRAM cost in grassy areas."; Opts = @("default", "0.25", "0.5", "0.75", "1", "1.5", "2", "4") },
    @{ Key = "imposter_quality";    Cat = "world"; Quick = $false; Label = "Imposter Quality";      Hint = "Distant object stand-ins";   Default = "title";    DefaultNote = "title/console default"; Impact = "Low GPU/CPU impact on horizon silhouettes."; Opts = $script:BcQualityOpts },
    @{ Key = "small_cull_threshold"; Cat = "world"; Quick = $false; Label = "Small Cull Size";      Hint = "Hide tiny distant props";    Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate CPU draw-call reduction at 2-4."; Opts = @("default", "0", "0.5", "1", "2", "4") },
    @{ Key = "vehicle_hd_count";    Cat = "world"; Quick = $false; Label = "HD Vehicle Count";      Hint = "Max high-detail cars";       Default = "title";    DefaultNote = "title/console default"; Impact = "Low-Moderate VRAM & CPU/GPU skinning load. 0 recommended on 4 GB / legacy GPUs."; Opts = @("default", "0", "1", "2", "3", "4", "6", "8") },
    @{ Key = "damage_models_enabled"; Cat = "world"; Quick = $false; Label = "Damage Models";       Hint = "Deformation meshes";         Default = "title";    DefaultNote = "title/console default"; Impact = "Low CPU & memory savings when off during big pile-ups/explosions."; Opts = $script:BcSwitchOpts },
    @{ Key = "ai_behavior_quality"; Cat = "world"; Quick = $false; Label = "AI Behavior Qual";      Hint = "Ped/driver decision logic";  Default = "title";    DefaultNote = "title/console default"; Impact = "CPU impact: lowering reduces AI tick cost in dense Downtown traffic/crowds."; Opts = $script:BcQualityOpts },
    @{ Key = "ai_components_quality"; Cat = "world"; Quick = $false; Label = "AI Components";       Hint = "AI subsystem budget";        Default = "title";    DefaultNote = "title/console default"; Impact = "CPU impact: trims background AI subsystem updates."; Opts = $script:BcQualityOpts },
    @{ Key = "ai_motion_quality";   Cat = "world"; Quick = $false; Label = "AI Motion Qual";        Hint = "Locomotion solver";          Default = "title";    DefaultNote = "title/console default"; Impact = "CPU impact: lowers distant NPC animation complexity."; Opts = $script:BcQualityOpts },
    @{ Key = "ai_timeslicing_quality"; Cat = "world"; Quick = $false; Label = "AI Time-Slicing";    Hint = "Distant AI cadence";         Default = "title";    DefaultNote = "title/console default"; Impact = "CPU impact: spreads distant AI work across more frames to reduce frame spikes."; Opts = $script:BcQualityOpts },
    @{ Key = "physics_quality";     Cat = "world"; Quick = $false; Label = "Physics Quality";       Hint = "Rigid-body simulation";      Default = "title";    DefaultNote = "title/console default"; Impact = "CPU impact: reduces collision/physics solver overhead during explosions & crashes."; Opts = $script:BcQualityOpts },
    @{ Key = "first_person";        Cat = "world"; Quick = $false; Label = "First Person";          Hint = "Also toggleable via F7";     Default = "off";      Impact = "Negligible perf impact. Switches camera perspective."; Opts = $script:BcSwitchOpts },
    @{ Key = "motion_blur";         Cat = "world"; Quick = $false; Label = "Motion Blur";           Hint = "Camera velocity blur";       Default = "title";    DefaultNote = "title default (off keeps blur floor unless Zero Blur=on)"; Impact = "Tiny GPU cost; off keeps motion crisper and reduces smearing with upscalers."; Opts = $script:BcSwitchOpts },
    @{ Key = "fov_third_on_foot";   Cat = "world"; Quick = $false; Label = "FOV 3rd Foot";          Hint = "Camera field of view";       Default = "title";    DefaultNote = "title default"; Impact = "Tiny-Low GPU/CPU (wider FOV draws slightly more geometry on screen)."; Opts = $script:BcFovOpts },
    @{ Key = "fov_third_vehicle";   Cat = "world"; Quick = $false; Label = "FOV 3rd Vehicle";       Hint = "Driving field of view";      Default = "title";    DefaultNote = "title default"; Impact = "Tiny-Low GPU/CPU (wider FOV draws more roadside scenery)."; Opts = $script:BcFovOpts },
    @{ Key = "fov_first_on_foot";   Cat = "world"; Quick = $false; Label = "FOV 1st Foot";          Hint = "First-person FOV";           Default = "title";    DefaultNote = "title default"; Impact = "Tiny-Low GPU/CPU impact."; Opts = $script:BcFovOpts },
    @{ Key = "fov_first_vehicle";   Cat = "world"; Quick = $false; Label = "FOV 1st Vehicle";       Hint = "Cockpit FOV";                Default = "title";    DefaultNote = "title default"; Impact = "Tiny-Low GPU/CPU impact."; Opts = $script:BcFovOpts },
    @{ Key = "vehicle_lod_bias";    Cat = "world"; Quick = $false; Label = "Vehicle LOD Bias";      Hint = "-1=sharper, +1=faster";      Default = "title";    DefaultNote = "title/console default"; Impact = "CPU/GPU geometry: higher values lower distant car detail for faster traffic rendering."; Opts = @("default", "-1", "-0.5", "0", "0.5", "1") },
    @{ Key = "motion_blur_limit";   Cat = "world"; Quick = $false; Label = "Blur Max Length";       Hint = "Default 16";                 Default = "16";       DefaultNote = "16 (title default)"; Impact = "Negligible GPU cost. Caps maximum motion blur streak length."; Opts = @("default", "4", "8", "12", "16", "24", "32") },
    @{ Key = "motion_blur_scale";   Cat = "world"; Quick = $false; Label = "Blur Strength";         Hint = "Default 1";                  Default = "1";        DefaultNote = "1 (title default)"; Impact = "Negligible GPU cost. Scales motion blur streak strength."; Opts = @("default", "0.25", "0.5", "0.75", "1", "1.5", "2") },
    @{ Key = "vehicle_auto_center"; Cat = "world"; Quick = $false; Label = "Vehicle Cam Center";    Hint = "LARP_VEHICLE_AUTO_CENTER";   Default = "on";       Impact = "Zero perf impact. off keeps the driving camera where you aimed it."; Opts = @("default", "on", "auto", "off") },
    @{ Key = "keyboard_driving";    Cat = "world"; Quick = $false; Label = "Keyboard Driving*";     Hint = "LARP_KEYBOARD_DRIVING";      Default = "off";      Impact = "Zero perf impact. Restart required. Enables W/S gas/brake & mouse LB/RB while driving."; Opts = $script:BcSwitchOpts },
    @{ Key = "map_mouse";           Cat = "world"; Quick = $false; Label = "Map Mouse Control";     Hint = "LARP_MAP_MOUSE";             Default = "on";       Impact = "Zero perf impact. Click/drag/wheel mouse control on the world map."; Opts = $script:BcSwitchOpts },
    @{ Key = "mouse_camera_direct"; Cat = "world"; Quick = $false; Label = "Direct Mouse Cam*";     Hint = "LARP_MOUSE_CAMERA=direct";   Default = "off";      DefaultNote = "off (right-stick emulation)"; Impact = "Zero perf impact. Opt-in 1:1 mouse camera without stick deadzone/smoothing."; Opts = @("default", "direct", "off") },
    @{ Key = "native_input";        Cat = "world"; Quick = $false; Label = "Native PC Controls*";   Hint = "F2 rebind panel (default ON)"; Default = "on";     Impact = "Restart required. Default ON across all presets (off disables). Zero FPS impact. Native RAGE PC bindings, minigames & F2 panel (Shift+F2 Advisor)."; Opts = $script:BcSwitchOpts },
    @{ Key = "phone_touch";         Cat = "world"; Quick = $false; Label = "Phone Touch Mouse*";    Hint = "Tap/drag phone UI";          Default = "off";      Impact = "Restart required. Zero FPS impact. Standalone mouse touchscreen emulation on phone."; Opts = $script:BcSwitchOpts },
    @{ Key = "rain_fix";            Cat = "world"; Quick = $false; Label = "Rain Fix* (Opt-In)";    Hint = "Default OFF - story weather"; Default = "off";     Impact = "DEFAULT OFF WARNING: May alter Hurricane or story-scripted weather visuals. Restart required, zero cache impact."; Opts = $script:BcSwitchOpts },
    @{ Key = "weather_fix";         Cat = "world"; Quick = $false; Label = "Weather Fix* (Opt-In)"; Hint = "Default OFF - story weather"; Default = "off";     Impact = "DEFAULT OFF WARNING: May alter Hurricane or story-scripted weather transitions. Restart required, zero cache impact."; Opts = $script:BcSwitchOpts },
    @{ Key = "controls_mode";       Cat = "world"; Quick = $false; Label = "Input Mode*";           Hint = "LARP_CONTROLS";              Default = "auto";     Impact = "Restart required. Force controller-only (pad), mouse+keyboard (mnk), or auto-detect."; Opts = @("default", "auto", "pad", "mnk") },
    @{ Key = "gamepad_hide_cursor"; Cat = "world"; Quick = $false; Label = "Hide Cursor on Pad*";   Hint = "LARP_GAMEPAD_HIDE_CURSOR";   Default = "on";       Impact = "Restart required. Hides mouse cursor automatically when playing with a controller."; Opts = $script:BcSwitchOpts },
    @{ Key = "kb_throttle_ramp";    Cat = "world"; Quick = $false; Label = "KB Throttle Ramp*";     Hint = "LARP_KB_THROTTLE_RAMP";      Default = "0";        Impact = "Restart required. Smooths keyboard W/S throttle acceleration (0=instant, smooth, or 80-400 ms)."; Opts = @("default", "0", "smooth", "80", "160", "250", "400") },
    @{ Key = "mnk_enabled";         Cat = "world"; Quick = $false; Label = "Enable Mouse & KB*";    Hint = "LARP_MNK (0=block KB)";      Default = "on";       Impact = "Restart required. Set off to block title keyboard/mouse reads completely for pure controller play."; Opts = $script:BcSwitchOpts },
    @{ Key = "xbox_view_tap_hold";  Cat = "world"; Quick = $false; Label = "Xbox View Tap/Hold";    Hint = "Opt-in tap=map/400ms=menu";  Default = "off";      Impact = "Live toggle, zero perf impact. Opt-in Xbox View button tap for Map / 400 ms hold for Menu."; Opts = $script:BcSwitchOpts },
    @{ Key = "auto_sprint";         Cat = "world"; Quick = $false; Label = "Auto Sprint";           Hint = "LARP_AUTO_SPRINT";           Default = "off";      Impact = "Live toggle, zero perf impact. Automatically sprints on full stick push / movement."; Opts = $script:BcSwitchOpts },
    @{ Key = "edge_fnl";            Cat = "world"; Quick = $false; Label = "DS Edge Fn Left";       Hint = "LARP_EDGE_FNL";              Default = "none";     Impact = "Live toggle, zero perf impact. Maps DualSense Edge Fn Left to a title button (overrides pad.ini when set)."; Opts = @("default", "none", "a", "b", "x", "y", "lb", "rb", "ls", "rs", "view", "menu", "up", "down", "left", "right") },
    @{ Key = "edge_fnr";            Cat = "world"; Quick = $false; Label = "DS Edge Fn Right";      Hint = "LARP_EDGE_FNR";              Default = "none";     Impact = "Live toggle, zero perf impact. Maps DualSense Edge Fn Right to a title button (overrides pad.ini when set)."; Opts = @("default", "none", "a", "b", "x", "y", "lb", "rb", "ls", "rs", "view", "menu", "up", "down", "left", "right") },

    # --- HUD & AUDIO ---
    @{ Key = "hud_placement";       Cat = "hud"; Quick = $false; Label = "HUD Placement";    Hint = "Centered or screen edges";   Default = "centered";    Impact = "Zero perf impact. Choose screen edges for ultrawide monitors."; Opts = @("default", "centered", "screen edges") },
    @{ Key = "hud_scale";           Cat = "hud"; Quick = $false; Label = "HUD Scale";        Hint = "UI size multiplier";         Default = "100%";        Impact = "Zero perf impact. Scales HUD/minimap text readability."; Opts = @("default", "50%", "75%", "100%", "125%", "150%") },
    @{ Key = "overlay_theme";       Cat = "hud"; Quick = $false; Label = "Overlay Theme";    Hint = "In-game F9/F10 palette";     Default = "buttercream"; Impact = "Zero FPS & zero shader-cache impact."; Opts = $(if ($script:BcOverlayOnlyKeys) { $script:BcOverlayOnlyKeys } else { @("buttercream", "buttercream_bright", "buttercream_dark", "tokyo_hc", "vice_city", "matrix", "velvet", "midnight", "obsidian", "frosting") }) },
    @{ Key = "perf_overlay";        Cat = "hud"; Quick = $false; Label = "F9 Perf Overlay";  Hint = "0=Off 1=Compact 2=Full";     Default = "0";           DefaultNote = "0 (Off)"; Impact = "Live toggle, zero overhead when Off. Switches between Off (0), Compact pill (1), and Full panel (2)."; Opts = @("default", "0", "1", "2") },
    @{ Key = "panel_style";         Cat = "hud"; Quick = $false; Label = "F9 Panel Style";   Hint = "Sleek pill or classic";      Default = "sleek";       Impact = "Zero FPS impact when hidden."; Opts = @("sleek", "classic") },
    @{ Key = "panel_corner";        Cat = "hud"; Quick = $false; Label = "F9 Corner";        Hint = "Screen corner";              Default = "top-left";    Impact = "Zero FPS impact."; Opts = @("top-left", "top-right", "bottom-left", "bottom-right") },
    @{ Key = "prompts";             Cat = "hud"; Quick = $false; Label = "Button Prompts";   Hint = "Glyph family";               Default = "auto";        DefaultNote = "auto (matches detected controller/keyboard)"; Impact = "Zero FPS impact. Auto-matches detected controller or keyboard."; Opts = @("auto", "xbox", "playstation", "nintendo", "keys") },
    @{ Key = "audio_buffer_ms";     Cat = "hud"; Quick = $false; Label = "Audio Buffer (ms)"; Hint = "LARP_AUDIO_BUFFER_MS";      Default = "60 ms";       Impact = "Stability vs latency: 150-200 ms stops crackling/dropouts on heavy CPU hitches; 60 ms minimizes latency."; Opts = @("default", "60", "100", "150", "200", "250") },
    @{ Key = "audio_mmcss";         Cat = "hud"; Quick = $false; Label = "Audio MMCSS";      Hint = "LARP_AUDIO_MMCSS";           Default = "unused";      DefaultNote = "unused in current engine (OS default)"; Impact = "Low CPU scheduling priority boost for audio thread; reduces crackle during shader compile spikes."; Opts = @("default", "on", "off") },
    @{ Key = "language";            Cat = "hud"; Quick = $false; Label = "Overlay Language"; Hint = "F10 / F9 / advisor UI";      Default = "auto";        DefaultNote = "auto (Windows locale)"; Impact = "Zero perf impact. Switches menu, overlay & advisor language."; Opts = @("default", "en", "de", "fr", "it", "ja", "ko", "pl", "ru", "tr", "zh-CN", "zh-TW", "es", "pt-BR", "vi") },
    @{ Key = "key_icons";           Cat = "hud"; Quick = $false; Label = "Keyboard Icons";   Hint = "PC key-cap glyphs";          Default = "on";          Impact = "Zero perf impact. Replaces pad glyphs with keyboard keys when supported."; Opts = $script:BcSwitchOpts },
    @{ Key = "panel_scale";         Cat = "hud"; Quick = $false; Label = "F9 Panel Scale";   Hint = "75% to 150%";                Default = "100";         DefaultNote = "100%"; Impact = "Zero FPS impact. Adjusts compact F9 bar size."; Opts = @("default", "75", "100", "125", "150") },
    @{ Key = "panel_opacity";       Cat = "hud"; Quick = $false; Label = "F9 Bar Opacity";   Hint = "Glass backdrop %";           Default = "50";          DefaultNote = "50%"; Impact = "Zero FPS impact. Adjusts F9 dark-glass transparency."; Opts = @("default", "0", "25", "50", "75", "90") },
    @{ Key = "panel_color";         Cat = "hud"; Quick = $false; Label = "F9 Bar Color";     Hint = "Glass tint palette";         Default = "buttercream"; Impact = "Zero FPS impact. Picks painted F9 telemetry bar tint."; Opts = @("default", "buttercream", "black", "plum", "graphite", "navy", "petrol", "forest", "wine", "violet", "brown", "midnight") },
    @{ Key = "panel_small_detail";  Cat = "hud"; Quick = $false; Label = "F9 Bar Detail";    Hint = "Show ms & 1% low";           Default = "on";          Impact = "Zero FPS impact. Shows frame time & 1% low beside FPS."; Opts = $script:BcSwitchOpts },
    @{ Key = "ds_hid";              Cat = "hud"; Quick = $false; Label = "PS Native HID*";     Hint = "LARP_DS_HID";               Default = "on";          Impact = "Restart required, zero FPS impact. Reads PlayStation controllers via native HID when on (off delegates to SDL3)."; Opts = $script:BcSwitchOpts },
    @{ Key = "ds_triggers";         Cat = "hud"; Quick = $false; Label = "DualSense Triggers"; Hint = "USB / BT adaptive";        Default = "off";         Impact = "Zero FPS impact. Enables DualSense adaptive triggers."; Opts = $script:BcSwitchOpts },
    @{ Key = "ds_trigger_strength"; Cat = "hud"; Quick = $false; Label = "Trigger Strength"; Hint = "25% to 100%";                Default = "100%";        Impact = "Zero FPS impact. Scales DualSense trigger resistance live."; Opts = @("default", "25%", "50%", "75%", "100%") },
    @{ Key = "ds_speaker";          Cat = "hud"; Quick = $false; Label = "DualSense Speaker*"; Hint = "Default OFF (W22E-4)";      Default = "off";         Impact = "Restart required. Default OFF so audio stays on your main speakers/headset unless opted in."; Opts = $script:BcSwitchOpts },
    @{ Key = "ds_speaker_route";    Cat = "hud"; Quick = $false; Label = "DS Speaker Route*"; Hint = "both / pad / main";         Default = "both";        Impact = "Restart required. Audio route when DualSense speaker is enabled (both, pad_only, main_only)."; Opts = @("default", "both", "pad_only", "main_only") },
    @{ Key = "ds_haptics";          Cat = "hud"; Quick = $false; Label = "DualSense Haptics*"; Hint = "USB / audio haptics";       Default = "on";          Impact = "Restart required. Zero FPS impact. Enables DualSense voice-coil haptic feedback."; Opts = $script:BcSwitchOpts },
    @{ Key = "ds_bt_haptics";       Cat = "hud"; Quick = $false; Label = "DS BT Haptics";    Hint = "BT 0x32/0x36 Opus audio";    Default = "on";          Impact = "Live toggle, zero FPS impact. Native Bluetooth DualSense/Edge HID 0x32 audio haptics & 0x36 speaker."; Opts = $script:BcSwitchOpts },
    @{ Key = "ds_wanted_lightbar";  Cat = "hud"; Quick = $false; Label = "DS Wanted Lightbar"; Hint = "Flashing police bar";       Default = "off";         Impact = "Live toggle, zero FPS impact. Pulses DualSense lightbar red/blue with wanted stars."; Opts = $script:BcSwitchOpts },
    @{ Key = "menu_key";            Cat = "hud"; Quick = $false; Label = "F10 Menu Hotkey";  Hint = "F11 reserved (profiler)";    Default = "f10";         Impact = "Live toggle. Remaps the in-game settings menu key. F11 is strictly reserved for profiling/HDR."; Opts = @("default", "f10", "f12", "home", "insert", "end", "pageup", "pagedown") },
    @{ Key = "panel_key";           Cat = "hud"; Quick = $false; Label = "F9 Overlay Hotkey"; Hint = "F11 reserved (profiler)";   Default = "f9";          Impact = "Live toggle. Remaps the in-game performance overlay key. F11 is strictly reserved for profiling/HDR."; Opts = @("default", "f9", "f12", "home", "insert", "end", "pageup", "pagedown") },
    @{ Key = "menu_scale";          Cat = "hud"; Quick = $false; Label = "F10 Menu Scale";   Hint = "75% to 150%";                Default = "100";         DefaultNote = "100%"; Impact = "Live toggle, zero FPS impact. Scales the in-game F10 settings panel for 1080p/4K screens."; Opts = @("default", "75", "85", "100", "115", "125", "150") },
    @{ Key = "hide_pipeline_banner"; Cat = "hud"; Quick = $false; Label = "Hide Compile Banner"; Hint = "LARP_HIDE_PIPELINE_BANNER"; Default = "off";       Impact = "Live toggle, zero FPS impact. Hides the top shader-compilation progress banner during gameplay."; Opts = $script:BcSwitchOpts },
    @{ Key = "exit_game";           Cat = "hud"; Quick = $false; Label = "Pause Exit Game*"; Hint = "Clean cache-saving exit";    Default = "off";         Impact = "Restart required. Zero FPS impact. Adds Exit Game item to the in-game pause menu."; Opts = $script:BcSwitchOpts },
    @{ Key = "advisor";             Cat = "hud"; Quick = $false; Label = "Startup Advisor";  Hint = "Heap / XMP tips";            Default = "on";          Impact = "Zero FPS impact. off sets LARP_NO_ADVISOR=1 to silence startup RAM/heap warnings."; Opts = $script:BcSwitchOpts },

    # --- VENDOR / HARDWARE OPT-IN FLAGS ---
    @{ Key = "dlss_preset";         Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS Preset";        Hint = "LARP_DLSS_PRESET";          Default = "K/M/L";  DefaultNote = "K on RTX 20/30; K/M/L per mode on RTX 40/50"; Impact = "NVIDIA RTX only. Legacy SR presets A-E are retired; auto picks K/M/L per mode (F/J/K/L/M available)."; Opts = @("default", "auto", "F", "J", "K", "L", "M") },
    @{ Key = "rr_raw";              Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] Raw Reflections";    Hint = "LARP_RR_RAW";               Default = "on";     DefaultNote = "on (auto-gated to DLSS + Ray Reconstruction)"; Impact = "NVIDIA DLSS + Ray Reconstruction only. Sharper full-res raw reflections; off cuts GPU cost slightly."; Opts = @("default", "on", "off") },
    @{ Key = "dlss_rr_preset";      Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS-RR Preset*";    Hint = "LARP_DLSS_RR_PRESET";       Default = "driver/auto"; DefaultNote = "auto (driver default; RR uses D/E/F)"; Impact = "Restart required. Unified DLSS Ray Reconstruction preset (deprecated SR A-E retired; RR uses D/E/F)."; Opts = @("default", "d", "e", "f") },
    @{ Key = "dlss_rr_scale";       Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS-RR Scale*";     Hint = "LARP_DLSS_RR_SCALE";        Default = "auto";   Impact = "Restart required. Explicit Ray Reconstruction working render scale (auto, 0.5, 0.67, 0.75, 1)."; Opts = @("default", "auto", "0.5", "0.67", "0.75", "1") },
    @{ Key = "dlss_nr";             Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS 5 Neural Rendering"; Hint = "LARP_DLSS_NR (RTX 50 + 610.88+)"; Default = "off";     Impact = "RTX 50 Blackwell + Driver 610.88+ + signed nvngx_dlssnr.dll. Default off (0 B VRAM). Pair with Streamline FG/MFG."; Opts = @("default", "on", "off") },
    @{ Key = "dlss_nr_scale";       Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS 5 Working Scale";    Hint = "LARP_DLSS_NR_SCALE";              Default = "67";      DefaultNote = "67% working res (applies only when DLSS 5=on)"; Impact = "Working resolution for DLSS 5 NR (50%=fastest, 67%=default, 75%=sharp, 100%=native)."; Opts = @("default", "50", "67", "75", "100") },
    @{ Key = "dlss_nr_style";       Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS 5 Style";            Hint = "LARP_DLSS_NR_STYLE";              Default = "natural"; Impact = "DLSS 5 Neural Rendering aesthetic preset (standard, natural, cinematic). Live in F10."; Opts = @("default", "standard", "natural", "cinematic") },
    @{ Key = "dlss_nr_intensity";   Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] DLSS 5 Intensity";        Hint = "LARP_DLSS_NR_INTENSITY";          Default = "1.00";    Impact = "DLSS 5 Neural Rendering blend strength (0.20 to 1.00). Live in F10."; Opts = @("default", "0.20", "0.40", "0.60", "0.80", "1.00") },
    @{ Key = "mfg_unlocker";        Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] MFG-Unlocker";       Hint = "Requires MFGUnlocker.dll";  Default = "off";    Impact = "NVIDIA opt-in Multi-Frame Gen unlocker. Adds ~350 MB VRAM; needs bin\\mfg\\MFGUnlocker.dll."; Opts = @("off", "on") },
    @{ Key = "nvapi_cvv";           Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] NVAPI CVV (ReBAR)*"; Hint = "LARP_CVV=1 (RTX 20/Win10)"; Default = "off";    Impact = "Restart required. Opt-in CPU-visible VRAM for NVIDIA ReBAR GPUs without D3D12 GPU_UPLOAD (RTX 20 or Win10/pre-24H2). May raise CPU upload speed."; Opts = $script:BcSwitchOpts },
    @{ Key = "dlss_mfg_unlock";     Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] RTX 40 MFG Unlock*"; Hint = "LARP_DLSSG_UNLOCK=1";       Default = "off";    Impact = "Restart required. Opt-in RTX 40 unlock allowing Streamline DLSS-G 3x-6x. Adds VRAM for extra frames."; Opts = $script:BcSwitchOpts },
    @{ Key = "fg_backend";          Cat = "vendor"; Quick = $false; Vendor = "NVIDIA";  Label = "[NV] FG Backend*";        Hint = "LARP_FG_BACKEND";           Default = "auto";   DefaultNote = "auto (streamline if present, else ngx)"; Impact = "Restart required. Selects native ngx vs NVIDIA Streamline (sl.interposer.dll) backend for DLSS Frame Gen."; Opts = @("default", "ngx", "streamline") },
    @{ Key = "compact_8gb_amd";     Cat = "vendor"; Quick = $false; Vendor = "AMD";     Label = "[AMD] Compact 8 GB Mode"; Hint = "1080p FSR + Anti-Lag OFF";  Default = "off";    Impact = "AMD <=8 GB safety preset: forces 1080p FSR Performance, Reduced RT, Tex -1 & Anti-Lag 2 OFF to avoid OOM crashes."; Opts = @("off", "on") },
    @{ Key = "fsr4_int8";           Cat = "vendor"; Quick = $false; Vendor = "AMD";     Label = "[AMD] FSR 4 INT8*";       Hint = "Player DLL in fsr4-int8\\"; Default = "off";    Impact = "Restart required. Opt-in loader for player-supplied FSR 4 INT8 DLL (falls back to stock FSR if missing)."; Opts = $script:BcSwitchOpts },
    @{ Key = "ray_reconstruction";  Cat = "vendor"; Quick = $false; Vendor = "AMD";     Label = "[AMD] Ray Regen / WG";    Hint = "LARP_RR denoiser backend";  Default = "off";    Impact = "GPU & VRAM: enables AMD FSR Ray Regeneration or WrongGPU DLSS-RR denoising (falls back to standard FSR if missing)."; Opts = @("default", "off", "auto", "fsr", "wronggpu") },
    @{ Key = "wronggpu_sr";         Cat = "vendor"; Quick = $false; Vendor = "AMD";     Label = "[AMD] WrongGPU Model M";  Hint = "RX 9000 opt-in SR";         Default = "off";    Impact = "AMD RX 9000 opt-in: runs clean-room DLSS Model M SR via your locally converted nvngx_dlss.dll."; Opts = $script:BcSwitchOpts },
    @{ Key = "amd_glass_prepass";   Cat = "vendor"; Quick = $false; Vendor = "AMD";     Label = "[AMD] Glass Prepass*";    Hint = "LARP_AMD_GLASS_PREPASS=1";  Default = "off";    Impact = "AMD workaround override: off by default to avoid amdxc64 crash on cad3ecfdcdcf2a7d; enable only to test newer drivers."; Opts = $script:BcSwitchOpts },
    @{ Key = "legacy_bary";         Cat = "vendor"; Quick = $false; Vendor = "Legacy";  Label = "[Legacy] Barycentrics";   Hint = "LARP_LEGACY_BARY";          Default = "fast";   Impact = "GTX 10 / Polaris / RDNA1 only. fast (Zero-GS) is quicker; exact restores full barycentric accuracy at higher GPU cost."; Opts = @("default", "fast", "exact") },
    @{ Key = "skip_shadow_mesh";    Cat = "vendor"; Quick = $false; Vendor = "Legacy";  Label = "[Legacy] Skip Shadows";   Hint = "LARP_SKIP_SHADOW_MESH";     Default = "off";    Impact = "Legacy GPU opt-in: far/mid skips distant shadow cascades for big GPU speedup at the cost of shorter shadow distance."; Opts = @("default", "far", "mid") },
    @{ Key = "legacy_skip_grass";   Cat = "vendor"; Quick = $false; Vendor = "Legacy";  Label = "[Legacy] Skip Grass";     Hint = "LARP_LEGACY_SKIP_GRASS=1";  Default = "off";    Impact = "Legacy GPU opt-in: skips grass rendering for major GPU/VRAM win in foliage zones."; Opts = @("default", "on", "off") },
    @{ Key = "nan_scrub";           Cat = "vendor"; Quick = $false; Vendor = "Legacy";  Label = "[Legacy] NaN Scrub";      Hint = "LARP_NAN_SCRUB=1";          Default = "off";    Impact = "Pascal opt-in: clamps NaN/Inf shader outputs to prevent black/exploding bloom squares; tiny ALU cost."; Opts = @("default", "on", "off") },
    @{ Key = "rt_minimize_memory";  Cat = "vendor"; Quick = $true;  Vendor = "LowVRAM"; Label = "[VRAM] RT Min-Memory";    Hint = "LARP_RT_MINIMIZE_MEMORY";   Default = "auto";   DefaultNote = "on on small-VRAM GPUs, else off"; Impact = "Saves ~250 MB VRAM by building compact non-TLAS BLASes. Slight BVH build CPU cost; great for 4-6 GB GPUs & APUs."; Opts = @("off", "on") },
    @{ Key = "low_vram_mode";       Cat = "vendor"; Quick = $true;  Vendor = "LowVRAM"; Label = "[VRAM] Low-VRAM Limits";  Hint = "LARP_LOW_VRAM=1";           Default = "auto";   DefaultNote = "on when GPU VRAM budget is tight, else off"; Impact = "Forces tighter engine placement caps & eviction thresholds. Reduces OOM/paging on <=6 GB cards; slightly lower residency."; Opts = @("auto", "on", "off") },
    @{ Key = "uma_mode";            Cat = "vendor"; Quick = $false; Vendor = "APU";     Label = "[APU] UMA Auto Mode";     Hint = "LARP_UMA_MODE";             Default = "auto";   DefaultNote = "on for APU/UMA without --card-budget, else off"; Impact = "APU/Handheld only (Strix Halo, ROG Ally, Legion Go). Scales GPU budget from shared system RAM; ignored on discrete GPUs."; Opts = @("auto", "on", "off") },

    # --- ADVANCED BOOT & ENGINE VARIABLES ---
    @{ Key = "stream_budget_mb";    Cat = "boot"; Quick = $false; Label = "Stream Budget (MB)";    Hint = "--stream-budget (0=auto)";     Default = "0 (auto)"; Impact = "High VRAM & pop-in control. Too low causes blurry textures; too high causes WDDM paging stutter on tight cards."; Opts = @("0", "1024", "1536", "2048", "2560", "3072", "4096", "6144", "8192") },
    @{ Key = "ram_budget_mb";       Cat = "boot"; Quick = $false; Label = "RAM Budget (MB)";       Hint = "LARP_RAM_BUDGET_MB";           Default = "auto";     DefaultNote = "auto (host system RAM)"; Impact = "Host system RAM cap for low-RAM PCs (e.g. 12288 or 16384). Higher lets more copies stay cached in RAM."; Opts = @("default", "8192", "12288", "16384", "24576", "32768") },
    @{ Key = "slim_vram_reserve";   Cat = "boot"; Quick = $false; Label = "Slim VRAM Reserve";     Hint = "LARP_SLIM_VRAM_RESERVE";       Default = "on";       DefaultNote = "on (128 MB reserve on <10 GB GPUs)"; Impact = "Default ON: tighter 128 MB reserve on <10 GB cards so more VRAM stays usable. Turn off only if seeing allocator pressure."; Opts = @("default", "on", "off") },
    @{ Key = "vram_trim";           Cat = "boot"; Quick = $false; Label = "Proactive VRAM Trim";   Hint = "LARP_VRAM_TRIM";               Default = "on";       Impact = "Default ON: proactively trims idle GPU caches before hitting paging cliff. Tiny CPU tick; off may increase peak VRAM."; Opts = @("default", "on", "off") },
    @{ Key = "keep_game_taa";       Cat = "boot"; Quick = $false; Label = "Keep Game TAA";         Hint = "LARP_KEEP_GAME_TAA";           Default = "on";       Impact = "Default ON: keeps upscaler camera jitter intact. off restores legacy TAA bypass (softer/flicker with DLSS/FSR)."; Opts = @("default", "on", "off") },
    @{ Key = "max_settings";        Cat = "boot"; Quick = $false; Label = "Force PCMR Max Settings"; Hint = "LARP_MAX_SETTINGS=1";       Default = "off";      Impact = "Extreme VRAM & heavy GPU/CPU load. Forces native 4K, 150% densities, uncapped FPS, no-cap tex cache, BVH ultra+, full RT & all ultra tiers at boot."; Opts = @("default", "on", "off") },
    @{ Key = "frame_warp";          Cat = "boot"; Quick = $false; Label = "Frame Warp (Exp)";      Hint = "LARP_FRAME_WARP=1";            Default = "off";      Impact = "Opt-in experimental zero-VRAM latency/motion warp experiment. Leave default unless testing."; Opts = @("default", "on", "off") },
    @{ Key = "frame_warp_max_deg";  Cat = "boot"; Quick = $false; Label = "Frame Warp Reach*";     Hint = "LARP_FRAME_WARP_MAX_DEG";      Default = "6";        Impact = "Restart required. Max angular warp reach in degrees when Frame Warp is enabled (2-12 deg)."; Opts = @("default", "2", "4", "6", "8", "12") },
    @{ Key = "mouse_thread";        Cat = "boot"; Quick = $false; Label = "Raw Mouse Thread";      Hint = "LARP_MOUSE_THREAD";            Default = "off";      Impact = "Input responsiveness: moves raw mouse polling onto its own thread for lower camera stutter on CPU hitches."; Opts = @("default", "on", "off") },
    @{ Key = "async_compute_enabled"; Cat = "boot"; Quick = $false; Label = "Async Compute*";      Hint = "Title queue (restart req)";    Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Lets title schedule async compute work; can help or slightly shift frametimes depending on GPU."; Opts = $script:BcSwitchOpts },
    @{ Key = "transfer_queues_enabled"; Cat = "boot"; Quick = $false; Label = "Transfer Queues*";  Hint = "Copy queue (restart req)";     Default = "title";    DefaultNote = "title/console default"; Impact = "Restart required. Uses async copy queues for uploads; default recommended."; Opts = $script:BcSwitchOpts },
    @{ Key = "fast_play";           Cat = "boot"; Quick = $false; Label = "Fast Play Mode";        Hint = "LARP_AUTO_PRECOMPILE=0";       Default = "off";      DefaultNote = "off (auto-precompile when stale)"; Impact = "Skips automatic offline precompile when launching (faster boot, may stutter while shaders compile in-game)."; Opts = @("default", "on", "off") },
    @{ Key = "shader_cache_max_gb"; Cat = "boot"; Quick = $false; Label = "Shader Cache Cap (GB)"; Hint = "LARP_SHADER_CACHE_MAX_GB";     Default = "4 GB";     Impact = "Disk space only (default 4 GB). Raising to 8-16 GB avoids evicting old shaders across big map runs."; Opts = @("default", "4", "8", "12", "16", "32") },
    @{ Key = "d3d12_dred";          Cat = "boot"; Quick = $false; Label = "Light DRED Breadcrumbs"; Hint = "LARP_D3D12_DRED=hw";          Default = "off";      Impact = "Crash forensics: tiny overhead; captures GPU fault breadcrumbs when troubleshooting device removed crashes."; Opts = @("default", "hw", "off") },
    @{ Key = "game_language";       Cat = "boot"; Quick = $false; Label = "Game Language";         Hint = "LARP_GAME_LANGUAGE";           Default = "OS locale"; Impact = "Zero perf impact. Overrides Windows display locale for the game."; Opts = @("default", "en-US", "es-ES", "es-MX", "fr-FR", "de-DE", "pt-BR", "it-IT", "ja-JP", "ko-KR", "pl-PL", "zh-CN", "zh-TW", "ru-RU") },
    @{ Key = "larp_fov";            Cat = "boot"; Quick = $false; Label = "Global FOV Override";   Hint = "LARP_FOV (45-120)";            Default = "title";    DefaultNote = "title default"; Impact = "Tiny GPU/CPU impact. Overrides all camera FOVs globally at boot."; Opts = @("default", "60", "70", "80", "90", "100", "110", "120") },
    @{ Key = "preload_threads";     Cat = "boot"; Quick = $false; Label = "Compile Workers";       Hint = "LARP_PRELOAD_THREADS";         Default = "high";     DefaultNote = "high (~75% logical cores)"; Impact = "CPU vs boot time: higher speeds up shader compile (max=100% cores) but raises CPU heat/usage; low keeps PC responsive."; Opts = @("default", "low", "medium", "high", "max") },
    @{ Key = "dstorage_workers";    Cat = "boot"; Quick = $false; Label = "DirectStorage CPUs";    Hint = "LARP_DSTORAGE_WORKERS";        Default = "auto";     DefaultNote = "auto (logical CPU cores)"; Impact = "CPU & streaming IO: tunes NVMe asset decompression threads (lower reduces CPU spikes on 6-8 core CPUs)."; Opts = @("default", "2", "4", "8", "12", "16") },
    @{ Key = "dstorage_staging_mb"; Cat = "boot"; Quick = $false; Label = "DStorage Staging (MB)"; Hint = "LARP_DSTORAGE_STAGING_MB";     Default = "32 MB";    Impact = "RAM/VRAM & IO: bigger staging (128-256 MB) helps fast NVMe streaming; uses more RAM."; Opts = @("default", "32", "64", "128", "256", "512") },
    @{ Key = "pipeline_wait_ms";    Cat = "boot"; Quick = $false; Label = "Pipeline Wait (ms)";    Hint = "LARP_PIPELINE_WAIT_MS";        Default = "0 (off)";  Impact = "Hitch vs FPS: waiting 4-8 ms per frame for compiling pipelines cuts pop-in & stutter during driving at small FPS dip."; Opts = @("default", "0", "4", "8", "12", "16") },
    @{ Key = "fg_hudless";          Cat = "boot"; Quick = $false; Label = "FG HUD-Less Capture";   Hint = "LARP_FG_HUDLESS";              Default = "on";       Impact = "Default ON: keeps UI crisp during Frame Gen. Turn off only if troubleshooting HUD-less capture issues."; Opts = $script:BcSwitchOpts },
    @{ Key = "fg_pace_made";        Cat = "boot"; Quick = $false; Label = "FG Pace on Made";       Hint = "LARP_FG_PACE_MADE";            Default = "on";       Impact = "Default ON: eliminates alternating short/long Frame Gen judder. Turn off only to compare legacy timing."; Opts = $script:BcSwitchOpts },
    @{ Key = "skip_intro";          Cat = "boot"; Quick = $false; Label = "Skip Intro Movie";      Hint = "LARP_SKIP_INTRO=1";            Default = "off";      Impact = "Faster boot straight to menu (skips only the first 4K intro movie)."; Opts = $script:BcSwitchOpts },
    @{ Key = "skip_bink";           Cat = "boot"; Quick = $false; Label = "Skip Bink Movies";      Hint = "LARP_SKIP_BINK";               Default = "0 (off)";  Impact = "1 skips logos/intros; all also skips looping menu backgrounds (dark menu)."; Opts = @("default", "0", "1", "all") },
    @{ Key = "motion_blur_zero";    Cat = "boot"; Quick = $false; Label = "True Zero Motion Blur"; Hint = "LARP_MOTION_BLUR_ZERO=1";      Default = "off";      Impact = "Zero perf impact. Removes retail minimal blur floor when motion_blur=off (test for black-screen risk)."; Opts = $script:BcSwitchOpts }
)

$script:BcWbDefByKey = @{}
foreach ($__d in $script:BcWorkbenchSettingsSchema) {
    $script:BcWbDefByKey[[string]$__d.Key] = $__d
}

function Get-WbDefByKey([string]$Key) {
    if ($script:BcWbDefByKey -and $script:BcWbDefByKey.ContainsKey($Key)) {
        return $script:BcWbDefByKey[$Key]
    }
    return $null
}

function Get-WbDefaultText {
    param(
        $Def,
        [string]$BaseVal = "default",
        [switch]$Detailed
    )
    $cleanBase = ([string]$BaseVal).Trim()
    if (-not [string]::IsNullOrWhiteSpace($cleanBase) -and -not $cleanBase.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
        if ($Def -and [string]$Def.Key -eq "stream_budget_mb" -and $cleanBase -eq "0") {
            return "0 (auto)"
        }
        return $cleanBase
    }
    if (-not $Def) { return "title" }
    if ($Detailed -and $Def.ContainsKey('DefaultNote') -and -not [string]::IsNullOrWhiteSpace([string]$Def.DefaultNote)) {
        return [string]$Def.DefaultNote
    }
    if ($Def.ContainsKey('Default') -and -not [string]::IsNullOrWhiteSpace([string]$Def.Default)) {
        return [string]$Def.Default
    }
    return "title"
}

function Format-WbOptionLabel($Def, [string]$OptVal) {
    $cv = [string]$OptVal
    if ($cv.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
        $dTxt = Get-WbDefaultText -Def $Def -BaseVal "default"
        return "default: $dTxt"
    }
    if ($Def -and [string]$Def.Key -eq "stream_budget_mb" -and $cv -eq "0") {
        return "0 (auto)"
    }
    if ($Def -and [string]$Def.Key -eq "perf_overlay") {
        switch ($cv) {
            "0" { return "0 (Off)" }
            "1" { return "1 (Compact)" }
            "2" { return "2 (Full)" }
        }
    }
    return $cv
}

function Get-WbTooltipDefaultBlock($Def, [string]$BaseVal) {
    $cleanBase = ([string]$BaseVal).Trim()
    $engDet = Get-WbDefaultText -Def $Def -BaseVal "default" -Detailed
    if ([string]::IsNullOrWhiteSpace($cleanBase) -or $cleanBase.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
        return "Default: $engDet"
    }
    $effBase = Get-WbDefaultText -Def $Def -BaseVal $cleanBase
    if ($effBase.Equals($engDet, [System.StringComparison]::OrdinalIgnoreCase)) {
        return "Default: $effBase"
    }
    return "Default: $effBase (base preset; engine default: $engDet)"
}

function Format-WbDiffDisplayValue([string]$Key, [string]$Val) {
    $cv = ([string]$Val).Trim()
    if ($cv.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)) {
        $def = Get-WbDefByKey $Key
        if ($def) { return "default ($(Get-WbDefaultText -Def $def -BaseVal 'default'))" }
    }
    if ($Key -eq "stream_budget_mb" -and $cv -eq "0") { return "0 (auto)" }
    return $cv
}

# Precomputed lowercase search index (built once at dot-source time for instant multi-word ranked search)
$script:BcWbCatDisplayMap = @{
    display  = "display upscaling hdr"
    graphics = "graphics ray tracing rt"
    world    = "world camera ai physics"
    hud      = "hud audio ui overlay"
    vendor   = "vendor hardware gpu opt-in"
    boot     = "adv boot advanced engine env"
}
$script:BcWbSearchIndex = New-Object System.Collections.Generic.List[object]
for ($__i = 0; $__i -lt $script:BcWorkbenchSettingsSchema.Count; $__i++) {
    $__d = $script:BcWorkbenchSettingsSchema[$__i]
    $__lbl = ([string]$__d.Label).ToLowerInvariant()
    $__key = ([string]$__d.Key).ToLowerInvariant()
    $__hint = if ($__d.ContainsKey('Hint')) { ([string]$__d.Hint).ToLowerInvariant() } else { "" }
    $__cat = ([string]$__d.Cat).ToLowerInvariant()
    $__catDisp = if ($script:BcWbCatDisplayMap.ContainsKey($__cat)) { $script:BcWbCatDisplayMap[$__cat] } else { $__cat }
    $__vnd = if ($__d.ContainsKey('Vendor')) { ([string]$__d.Vendor).ToLowerInvariant() } else { "" }
    $__defTxt = if ($__d.ContainsKey('Default')) { ([string]$__d.Default).ToLowerInvariant() } else { "" }
    $__defNote = if ($__d.ContainsKey('DefaultNote')) { ([string]$__d.DefaultNote).ToLowerInvariant() } else { "" }
    $__imp = if ($__d.ContainsKey('Impact')) { ([string]$__d.Impact).ToLowerInvariant() } else { "" }
    $__defAll = ("$__defTxt $__defNote").Trim()
    $__all = "$__lbl $__key $__hint $__cat $__catDisp $__vnd $__defAll $__imp"
    $script:BcWbSearchIndex.Add([PSCustomObject]@{
        OrderIdx  = $__i
        Def       = $__d
        Label     = $__lbl
        Key       = $__key
        VendorCat = "$__vnd $__cat $__catDisp"
        HintDef   = "$__hint $__defAll"
        Impact    = $__imp
        All       = $__all
    })
}

function Find-WbMatchingSettings {
    param(
        [string]$Query = "",
        [int]$MaxResults = 40
    )
    $rawQ = ([string]$Query).Trim().ToLowerInvariant()
    if ([string]::IsNullOrEmpty($rawQ)) {
        return [PSCustomObject]@{ Matches = @(); Total = 0; Capped = $false; Tokens = @(); Query = "" }
    }
    $tokSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::Ordinal)
    $tokens = New-Object System.Collections.Generic.List[string]
    foreach ($part in ($rawQ -split '\s+')) {
        if ($part -and $tokSet.Add($part)) { $tokens.Add($part) }
    }
    $scored = New-Object System.Collections.Generic.List[object]
    foreach ($entry in $script:BcWbSearchIndex) {
        $all = $entry.All
        $ok = $true
        foreach ($tok in $tokens) {
            if ($all.IndexOf($tok, [System.StringComparison]::Ordinal) -lt 0) { $ok = $false; break }
        }
        if (-not $ok) { continue }
        $score = 0
        if ($entry.Key -eq $rawQ -or $entry.Label -eq $rawQ) { $score += 1000 }
        elseif ($entry.Label.StartsWith($rawQ, [System.StringComparison]::Ordinal) -or $entry.Key.StartsWith($rawQ, [System.StringComparison]::Ordinal)) { $score += 400 }
        foreach ($tok in $tokens) {
            if ($entry.Label.StartsWith($tok, [System.StringComparison]::Ordinal)) { $score += 60 }
            elseif ($entry.Label.IndexOf($tok, [System.StringComparison]::Ordinal) -ge 0) { $score += 40 }
            elseif ($entry.Key.IndexOf($tok, [System.StringComparison]::Ordinal) -ge 0) { $score += 35 }
            elseif ($entry.VendorCat.IndexOf($tok, [System.StringComparison]::Ordinal) -ge 0) { $score += 25 }
            elseif ($entry.HintDef.IndexOf($tok, [System.StringComparison]::Ordinal) -ge 0) { $score += 18 }
            else { $score += 5 }
        }
        $scored.Add([PSCustomObject]@{ Score = $score; OrderIdx = $entry.OrderIdx; Def = $entry.Def })
    }
    $total = $scored.Count
    if ($total -eq 0) {
        return [PSCustomObject]@{ Matches = @(); Total = 0; Capped = $false; Tokens = $tokens.ToArray(); Query = $rawQ }
    }
    $ordered = @($scored | Sort-Object @{ Expression = { $_.Score }; Descending = $true }, @{ Expression = { $_.OrderIdx }; Ascending = $true })
    $take = [Math]::Min($total, $MaxResults)
    $out = New-Object System.Collections.Generic.List[object]
    for ($i = 0; $i -lt $take; $i++) { $out.Add($ordered[$i].Def) }
    return [PSCustomObject]@{
        Matches = $out.ToArray()
        Total   = $total
        Capped  = ($total -gt $MaxResults)
        Tokens  = $tokens.ToArray()
        Query   = $rawQ
    }
}

$script:BcStandardPresetMeta = @(
    [PSCustomObject]@{ Id = "vram4gb";     Title = "3-4 GB / GTX 970M";   Sub = "540p Ultra-Low - 30 FPS";       Exp = $false; Desc = "3 GB 970M: 14.7 Avg/17.7 Med, 3,000 MiB, 0 OOM. 540p 0.333x, Tex -3, 64mb." },
    [PSCustomObject]@{ Id = "uma";         Title = "UMA Auto (APU)";      Sub = "APU/Handheld - RT Reduced";     Exp = $false; Desc = "Shared-memory APUs & handhelds (Strix Halo, ROG Ally, Legion Go). Not for discrete GPUs." },
    [PSCustomObject]@{ Id = "gtx1080";     Title = "GTX 1080 / 1080p";    Sub = "1080p Legacy - 30 FPS";         Exp = $false; Desc = "8 GB GTX 1080: 30.2 Avg FPS (explosion). 1080p FSR 0.333x, Tex -1, 512mb." },
    [PSCustomObject]@{ Id = "maxfps";      Title = "Max FPS (Bench)";     Sub = "Bench - 720p Ultra-Perf";       Exp = $false; Desc = "Internal benchmark preset: Series S at 720p with 0.333x upscaling. Hidden by default under Tools & System." },
    [PSCustomObject]@{ Id = "performance"; Title = "Performance";         Sub = "1080p Bal - 70/50% World";      Exp = $false; Desc = "Vodka-aligned Performance tier: Series S 1080p Balanced (0.58x), full textures, 70% draw, 50% crowd/traffic, half-res refl, 144 FPS cap." },
    [PSCustomObject]@{ Id = "seriess";     Title = "Standard Series S";   Sub = "Series S - 1080p Console";      Exp = $false; Desc = "Clean Xbox Series S baseline with lighter RT/GI/shadow budgets. Great for 6-10 GB GPUs." },
    [PSCustomObject]@{ Id = "balanced";    Title = "Balanced (1440p)";    Sub = "1440p Qual - 80/75% World";     Exp = $false; Desc = "Vodka-aligned Balanced tier: Series X 1440p Quality (0.667x), 80% draw, 75% crowd/traffic, full-res refl, 60 FPS cap." },
    [PSCustomObject]@{ Id = "seriesx";     Title = "Standard Series X";   Sub = "Series X - Console Default";    Exp = $false; Desc = "Standard Xbox Series X visual baseline. Recommended 12 GB+ starting point." },
    [PSCustomObject]@{ Id = "portwatch";   Title = "PortWatch Test";      Sub = "4K Qual - Borderless - No Mods"; Exp = $false; Desc = "Comparison test preset: Series X, 3840x2160 DLSS Quality (0.667x), Borderless, FG off, Perf Overlay on, No Mods, Info log, -skipToIIS." },
    [PSCustomObject]@{ Id = "ps5pro";      Title = "PS5 Pro Look";        Sub = "Series X - 4K Qual - 60 FPS";   Exp = $false; Desc = "Curated 50-option quality profile (4K Quality on 10+ GB, 1440p + Tex -1 on 8 GB)." },
    [PSCustomObject]@{ Id = "ultra";       Title = "LARP Ultra";          Sub = "1440p->4K - Full RT + Ultra";   Exp = $false; Desc = "Simpler built-in LARP_GRAPHICS=ultra mode: 4K Quality (0.667x), Full RT & refl, keeps BVH ultra and densities/cache flexible." },
    [PSCustomObject]@{ Id = "maxsettings"; Title = "PCMR Max Settings";   Sub = "4K Native - Everything Maxed";  Exp = $false; Desc = "Native 4K, BVH ultra+, 150% densities, uncapped FPS, no-cap texture cache & every quality tier maxed. For 24 GB+ GPUs." }
)

$script:wbState = [PSCustomObject]@{
    Initialized   = $false
    Category      = "quick"
    Search        = ""
    Drafts        = @{}   # Kept only for legacy/imported drafts; normal edits on Standard presets auto-fork a Custom Preset!
    CustomList    = @()
    ActiveItemId  = "seriesx"
    SuppressUi    = $false
}

function Load-WbDraftsFromPrefs {
    $d = @{}
    if ($script:prefs -and $script:prefs.PSObject.Properties['presetDrafts'] -and $script:prefs.presetDrafts) {
        foreach ($prop in $script:prefs.presetDrafts.PSObject.Properties) {
            $stdId = ([string]$prop.Name).Trim().ToLowerInvariant()
            if ($script:BcStandardPresetIds -contains $stdId) {
                $clean = ConvertTo-CleanOverrideHashtable $prop.Value
                if ($clean.Count -gt 0) { $d[$stdId] = $clean }
            }
        }
    }
    $script:wbState.Drafts = $d
}

function Save-WbDraftsToPrefs {
    if (-not $script:prefs) { return }
    $out = [ordered]@{}
    foreach ($k in $script:wbState.Drafts.Keys) {
        $ht = $script:wbState.Drafts[$k]
        if ($ht -and $ht.Count -gt 0) { $out[$k] = $ht }
    }
    $psObj = if ($out.Count -gt 0) { [PSCustomObject]$out } else { [PSCustomObject]@{} }
    if ($script:prefs.PSObject.Properties['presetDrafts']) {
        $script:prefs.presetDrafts = $psObj
    } else {
        $script:prefs | Add-Member -NotePropertyName "presetDrafts" -NotePropertyValue $psObj -Force
    }
}

function Refresh-WbCustomList {
    $reg = Get-CustomPresetsRegistry -RootDir $rootDir
    $script:wbState.CustomList = @($reg.presets)
}

function Get-WbVisibleStandardPresetMeta {
    $showBench = ($script:prefs -and $script:prefs.PSObject.Properties['showBenchmarkMaxFps'] -and [bool]$script:prefs.showBenchmarkMaxFps)
    $keepMaxFps = $showBench -or ($script:selectedPreset -eq "maxfps") -or ($script:wbState -and $script:wbState.ActiveItemId -eq "maxfps")
    return @($script:BcStandardPresetMeta | Where-Object { $_.Id -ne "maxfps" -or $keepMaxFps })
}

function Get-WbStdMeta([string]$StdId) {
    foreach ($m in $script:BcStandardPresetMeta) { if ($m.Id -eq $StdId) { return $m } }
    foreach ($m in $script:BcStandardPresetMeta) { if ($m.Id -eq "seriesx") { return $m } }
    return $script:BcStandardPresetMeta[0]
}

function Get-WbVendorTagStatus([string]$Vendor) {
    if (-not $Vendor -or -not $script:gpuInfo) { return "" }
    $isNv = [bool]$script:gpuInfo.IsNvidia
    $isAmd = (-not $isNv -and [string]$script:gpuInfo.Name -match 'AMD|Radeon')
    $isUma = ($script:gpuInfo.PSObject.Properties['IsUma'] -and [bool]$script:gpuInfo.IsUma)
    $isLeg = ($script:gpuInfo.PSObject.Properties['LegacyCompat'] -and $script:gpuInfo.LegacyCompat -and [bool]$script:gpuInfo.LegacyCompat.Applies)
    switch ($Vendor) {
        "NVIDIA"  { if ($isNv)  { return "MATCHES YOUR GPU" } else { return "NVIDIA ONLY (exported safely)" } }
        "AMD"     { if ($isAmd) { return "MATCHES YOUR GPU" } else { return "AMD ONLY (exported safely)" } }
        "Legacy"  { if ($isLeg) { return "APPLIES TO YOUR GPU" } else { return "LEGACY/NOMESH ONLY" } }
        "APU"     { if ($isUma) { return "APPLIES TO YOUR APU" } else { return "APU/HANDHELD ONLY" } }
        "LowVRAM" { if ([double]$script:gpuInfo.VramGb -gt 0 -and [double]$script:gpuInfo.VramGb -le 6.5) { return "RECOMMENDED (<=6 GB)" } else { return "LOW-VRAM OPT-IN" } }
        default   { return "" }
    }
}

function Get-WbActiveMeta {
    $id = $script:wbState.ActiveItemId
    if ($id -eq "ingame") {
        return [PSCustomObject]@{
            Kind = "unlocked"; Id = "ingame"; Name = "In-Game F10 (Unlocked)"; BaseId = "ingame"; BaseName = "In-Game F10"
            Exp = $false; Desc = "Passes no --console or graphics env locks. Whatever you set in F10 persists across restarts."
            Overrides = [ordered]@{}; DiffCount = 0
        }
    }
    foreach ($cp in @($script:wbState.CustomList)) {
        if ($cp.id -eq $id) {
            $bm = Get-WbStdMeta $cp.basePreset
            $ov = ConvertTo-CleanOverrideHashtable $cp.overrides
            $diffs = Get-PresetDiffList -BasePresetId $cp.basePreset -Overrides $ov
            return [PSCustomObject]@{
                Kind = "custom"; Id = $cp.id; Name = $cp.name; BaseId = $cp.basePreset; BaseName = $bm.Title
                Exp = $bm.Exp; Desc = $bm.Desc; Overrides = $ov; DiffCount = $diffs.Count
            }
        }
    }
    $sm = Get-WbStdMeta $id
    $ovS = if ($script:wbState.Drafts.ContainsKey($sm.Id)) { $script:wbState.Drafts[$sm.Id] } else { [ordered]@{} }
    $diffsS = Get-PresetDiffList -BasePresetId $sm.Id -Overrides $ovS
    return [PSCustomObject]@{
        Kind = "standard"; Id = $sm.Id; Name = $sm.Title; BaseId = $sm.Id; BaseName = $sm.Title
        Exp = $sm.Exp; Desc = $sm.Desc; Overrides = $ovS; DiffCount = $diffsS.Count
    }
}

function Get-WbEffectiveValues($Meta) {
    if ($Meta.Kind -eq "unlocked") {
        $live = Get-LiveInGameSelectionMap
        $base = Get-FlatPresetDefaultMap "seriesx"
        foreach ($k in $live.Keys) { $base[$k] = [string]$live[$k] }
        return $base
    }
    $flat = Get-FlatPresetDefaultMap $Meta.BaseId
    foreach ($k in $Meta.Overrides.Keys) { $flat[$k] = [string]$Meta.Overrides[$k] }
    return $flat
}

function Get-WbVramEstimateForMeta($Meta, [double]$GpuVramGb, [switch]$IncludeRecLookup) {
    if ($Meta.Kind -eq "unlocked") {
        return (Get-PresetVramEstimate -PresetId "ingame" -GpuVramGb $GpuVramGb -SkipRecLookup:(-not $IncludeRecLookup))
    }
    $eff = Get-WbEffectiveValues $Meta
    $fakeOv = [PSCustomObject]@{
        resolution        = if ($eff["resolution"]) { [string]$eff["resolution"] } else { "default" }
        keptMipsMb        = switch (([string]$eff["texture_cache"]).ToLowerInvariant()) {
            "64mb" { "64" } "256mb" { "256" } "512mb" { "512" } "1gb" { "1024" } "2gb" { "2048" } "4gb" { "4096" } "no cap" { "-1" } default { "auto" }
        }
        drawScale         = if ($eff["draw_scale"] -match '^(\d+)%$') { [int]$Matches[1] } else { 100 }
        crowdDensity      = if ($eff["crowd_density"] -match '^(\d+)%$') { [int]$Matches[1] } else { 100 }
        trafficDensity    = if ($eff["traffic_density"] -match '^(\d+)%$') { [int]$Matches[1] } else { 100 }
        streamBudgetMb    = if ($eff["stream_budget_mb"] -match '^\d+$') { [int]$eff["stream_budget_mb"] } else { 0 }
        enableMfgUnlocker = ($eff["mfg_unlocker"] -eq "on") -or ($script:prefs -and [bool]$script:prefs.enableMfgUnlocker)
        compact8GbAmd     = ($eff["compact_8gb_amd"] -eq "on")
        compact6Gb        = ($eff["rt_minimize_memory"] -eq "on")
        rayTracing        = if ($eff["ray_tracing"]) { [string]$eff["ray_tracing"] } else { "default" }
        textureDetail     = if ($eff["texture_detail"]) { [string]$eff["texture_detail"] } else { "default" }
        upscalerMode      = if ($eff["upscaler_mode"]) { [string]$eff["upscaler_mode"] } else { "default" }
        upscaler          = if ($eff["upscaler"]) { [string]$eff["upscaler"] } else { "default" }
        console           = if ($eff["console"]) { [string]$eff["console"] } else { "" }
        frameGeneration   = if ($eff["frame_generation"]) { [string]$eff["frame_generation"] } else { "default" }
        dlssNr            = if ($eff["dlss_nr"]) { [string]$eff["dlss_nr"] } else { "off" }
    }
    return (Get-PresetVramEstimate -PresetId $Meta.BaseId -GpuVramGb $GpuVramGb -OverridesObj $fakeOv -InGameMap $eff -SkipRecLookup:(-not $IncludeRecLookup))
}

function Get-WbLaunchOverridesForRunGame {
    $m = Get-WbActiveMeta
    if ($m.Kind -eq "unlocked") { return $null }
    return [PSCustomObject]@{
        Kind           = $m.Kind
        Id             = $m.Id
        Name           = $m.Name
        BaseId         = $m.BaseId
        CustomPresetId = if ($m.Kind -eq "custom") { $m.Id } else { "" }
        Overrides      = $m.Overrides
    }
}

function Get-WbFooterLaunchLine {
    if (-not $script:wbState.Initialized) { return "" }
    $m = Get-WbActiveMeta
    if ($m.Kind -eq "unlocked") { return "Launching: In-Game F10 (Unlocked - F10 & settings.ini control graphics)" }
    if ($m.Kind -eq "custom")   { return "Launching: $($m.Name) (custom, based on $($m.BaseName) - $($m.DiffCount) tweak$(if ($m.DiffCount -eq 1) { '' } else { 's' }))" }
    if ($m.DiffCount -gt 0)     { return "Launching: $($m.Name) (MODIFIED - $($m.DiffCount) tweak$(if ($m.DiffCount -eq 1) { '' } else { 's' }) vs default)" }
    return "Launching: $($m.Name) (default - unchanged)"
}

function Prompt-WbTextDialog([string]$Title, [string]$Prompt, [string]$DefaultText = "", $DiffItems = @(), [string]$CaptureTo = "", [string]$OkText = "Save", [string]$CancelText = "Cancel") {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $Title
    $d.ClientSize = New-Object System.Drawing.Size(492, $(if ($DiffItems -and @($DiffItems).Count -gt 0) { 276 } else { 154 }))
    $d.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $d.BackColor = $colBg; $d.ForeColor = $colText
    if ($form.Icon) { $d.Icon = $form.Icon }
    Enable-DarkTitleBar $d
    $d.Add_Paint({
        param($s, $ev)
        $r = New-Object System.Drawing.Rectangle(0, 0, $s.ClientSize.Width, 3)
        $b = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $colAccent, $colAccent2, 0.0)
        try { $ev.Graphics.FillRectangle($b, $r) } finally { $b.Dispose() }
    })
    $lp = New-Object System.Windows.Forms.Label
    $lp.UseMnemonic = $false; $lp.Text = $Prompt; $lp.Font = $fontSmall; $lp.ForeColor = $colMuted
    $lp.Location = New-Object System.Drawing.Point(18, 14); $lp.Size = New-Object System.Drawing.Size(456, 22)
    $d.Controls.Add($lp)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = $DefaultText; $tb.Font = $fontBody; $tb.BackColor = $colInputBg; $tb.ForeColor = $colText
    $tb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tb.Location = New-Object System.Drawing.Point(18, 40); $tb.Size = New-Object System.Drawing.Size(456, 26)
    $d.Controls.Add($tb)
    $by = 82
    if ($DiffItems -and @($DiffItems).Count -gt 0) {
        $lb = New-Object System.Windows.Forms.ListBox
        $lb.Location = New-Object System.Drawing.Point(18, 76); $lb.Size = New-Object System.Drawing.Size(456, 134)
        $lb.Font = $fontSmall; $lb.BackColor = $colCard; $lb.ForeColor = $colWarnFg
        $lb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        foreach ($di in @($DiffItems)) {
            $bDisp = Format-WbDiffDisplayValue -Key ([string]$di.Key) -Val ([string]$di.BaseValue)
            $nDisp = Format-WbDiffDisplayValue -Key ([string]$di.Key) -Val ([string]$di.Value)
            [void]$lb.Items.Add("$($di.Key):  $bDisp  ->  $nDisp")
        }
        $d.Controls.Add($lb)
        $by = 224
    }
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = $OkText; $ok.Font = $fontBtn; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Location = New-Object System.Drawing.Point(214, $by); $ok.Size = New-Object System.Drawing.Size(154, 34)
    $ok.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $ok.FlatAppearance.BorderSize = 0
    $ok.BackColor = $colLaunch; $ok.ForeColor = $colAccentFg; $ok.Cursor = [System.Windows.Forms.Cursors]::Hand
    $d.Controls.Add($ok); $d.AcceptButton = $ok
    $cn = New-Object System.Windows.Forms.Button
    $cn.Text = $CancelText; $cn.Font = $fontBtn; $cn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $cn.Location = New-Object System.Drawing.Point(376, $by); $cn.Size = New-Object System.Drawing.Size(98, 34)
    $cn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $cn.FlatAppearance.BorderColor = $colBorder
    $cn.BackColor = $colBtnSec; $cn.ForeColor = $colText; $cn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $d.Controls.Add($cn); $d.CancelButton = $cn
    if ($CaptureTo) {
        $d.Add_Shown({
            $tb.SelectionStart = 0; $tb.SelectionLength = 0; [void]$ok.Focus()
            [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100
            $bmp = New-Object System.Drawing.Bitmap($d.Width, $d.Height)
            $d.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $d.Width, $d.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $d.Close()
        })
    }
    $dr = $d.ShowDialog($form)
    $val = $tb.Text.Trim()
    $d.Dispose()
    if ($dr -eq [System.Windows.Forms.DialogResult]::OK -and $val) { return $val }
    return $null
}

function Show-WbExportDialog([string]$CaptureTo = "") {
    $m = Get-WbActiveMeta
    $baseForExp = if ($m.Kind -eq "unlocked") { "seriess" } else { $m.BaseId }
    $ovForExp = if ($m.Kind -eq "unlocked") { [ordered]@{} } else { $m.Overrides }
    $code = Export-PresetShareCode -Name $m.Name -BasePreset $baseForExp -Overrides $ovForExp
    $jsonTxt = Export-CustomPresetJsonBundle -Name $m.Name -BasePreset $baseForExp -Overrides $ovForExp

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Export Preset - $($m.Name)"
    $dlg.ClientSize = New-Object System.Drawing.Size(580, 340)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg; $dlg.ForeColor = $colText
    if ($form.Icon) { $dlg.Icon = $form.Icon }
    Enable-DarkTitleBar $dlg
    $dlg.Add_Paint({
        param($s, $ev)
        $r = New-Object System.Drawing.Rectangle(0, 0, $s.ClientSize.Width, 3)
        $b = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $colAccent, $colAccent2, 0.0)
        try { $ev.Graphics.FillRectangle($b, $r) } finally { $b.Dispose() }
    })
    $l1 = New-Object System.Windows.Forms.Label; $l1.UseMnemonic = $false
    $l1.Text = "Share '$($m.Name)' (based on $($m.BaseName), $($m.DiffCount) tweaks)"
    $l1.Font = $fontCardTit; $l1.ForeColor = $colAccent
    $l1.Location = New-Object System.Drawing.Point(20, 14); $l1.Size = New-Object System.Drawing.Size(540, 22)
    $dlg.Controls.Add($l1)
    $l2 = New-Object System.Windows.Forms.Label; $l2.UseMnemonic = $false
    $l2.Text = "Zero local paths, save folders, or usernames are ever included."
    $l2.Font = $fontSmall; $l2.ForeColor = $colMuted
    $l2.Location = New-Object System.Drawing.Point(20, 38); $l2.Size = New-Object System.Drawing.Size(540, 18)
    $dlg.Controls.Add($l2)
    $l3 = New-Object System.Windows.Forms.Label; $l3.UseMnemonic = $false
    $l3.Text = "1-LINE SHARE CODE (BC2):"
    $l3.Font = $fontCardTag; $l3.ForeColor = $colAccent
    $l3.Location = New-Object System.Drawing.Point(20, 64); $l3.AutoSize = $true
    $dlg.Controls.Add($l3)
    $tCode = New-Object System.Windows.Forms.TextBox; $tCode.ReadOnly = $true; $tCode.Text = $code
    $tCode.Font = New-Object System.Drawing.Font("Consolas", 8.5); $tCode.BackColor = $colInputBg; $tCode.ForeColor = $colText
    $tCode.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tCode.Location = New-Object System.Drawing.Point(20, 84); $tCode.Size = New-Object System.Drawing.Size(540, 24)
    $dlg.Controls.Add($tCode)
    $l4 = New-Object System.Windows.Forms.Label; $l4.UseMnemonic = $false
    $l4.Text = "JSON BUNDLE PREVIEW (schemaVersion 3):"
    $l4.Font = $fontCardTag; $l4.ForeColor = $colMuted
    $l4.Location = New-Object System.Drawing.Point(20, 118); $l4.AutoSize = $true
    $dlg.Controls.Add($l4)
    $tJson = New-Object System.Windows.Forms.TextBox; $tJson.ReadOnly = $true; $tJson.Multiline = $true
    $tJson.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical; $tJson.Text = $jsonTxt
    $tJson.Font = New-Object System.Drawing.Font("Consolas", 8.5); $tJson.BackColor = $colCard; $tJson.ForeColor = $colText
    $tJson.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tJson.Location = New-Object System.Drawing.Point(20, 138); $tJson.Size = New-Object System.Drawing.Size(540, 136)
    $dlg.Controls.Add($tJson)
    $lStat = New-Object System.Windows.Forms.Label; $lStat.UseMnemonic = $false; $lStat.Text = ""
    $lStat.Font = $fontSmall; $lStat.ForeColor = $colOkFg
    $lStat.Location = New-Object System.Drawing.Point(20, 280); $lStat.Size = New-Object System.Drawing.Size(540, 16)
    $dlg.Controls.Add($lStat)

    $bCopy = New-Object System.Windows.Forms.Button; $bCopy.Text = "Copy BC2 Code"; $bCopy.Font = $fontBtn
    $bCopy.Location = New-Object System.Drawing.Point(20, 298); $bCopy.Size = New-Object System.Drawing.Size(156, 32)
    $bCopy.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bCopy.FlatAppearance.BorderSize = 0
    $bCopy.BackColor = $colLaunch; $bCopy.ForeColor = $colAccentFg; $bCopy.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bCopy.Add_Click({ try { [System.Windows.Forms.Clipboard]::SetText($code) } catch {}; $lStat.Text = "Copied BC2 code to clipboard!" })
    $dlg.Controls.Add($bCopy)

    $bSave = New-Object System.Windows.Forms.Button; $bSave.Text = "Save .json File..."; $bSave.Font = $fontBtn
    $bSave.Location = New-Object System.Drawing.Point(186, 298); $bSave.Size = New-Object System.Drawing.Size(166, 32)
    $bSave.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bSave.FlatAppearance.BorderColor = $colAccent2
    $bSave.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40); $bSave.ForeColor = $colText; $bSave.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bSave.Add_Click({
        $sfd = New-Object System.Windows.Forms.SaveFileDialog
        $sfd.Title = "Save ButterCream Preset (.json)"
        $sfd.Filter = "ButterCream Preset (*.json)|*.json"
        $sfd.FileName = (($m.Name -replace '[^A-Za-z0-9\-_]+', '-').Trim('-') + ".json").ToLowerInvariant()
        if ($sfd.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            [System.IO.File]::WriteAllText($sfd.FileName, $jsonTxt, [System.Text.UTF8Encoding]::new($false))
            $lStat.Text = "Saved: $([System.IO.Path]::GetFileName($sfd.FileName))"
        }
        $sfd.Dispose()
    })
    $dlg.Controls.Add($bSave)

    $bClose = New-Object System.Windows.Forms.Button; $bClose.Text = "Close"; $bClose.Font = $fontBtn
    $bClose.Location = New-Object System.Drawing.Point(460, 298); $bClose.Size = New-Object System.Drawing.Size(100, 32)
    $bClose.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bClose.FlatAppearance.BorderColor = $colBorder
    $bClose.BackColor = $colBtnSec; $bClose.ForeColor = $colText; $bClose.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bClose.Add_Click({ $dlg.Close() }); $dlg.Controls.Add($bClose); $dlg.CancelButton = $bClose

    if ($CaptureTo) {
        $dlg.Add_Shown({
            $tCode.SelectionStart = 0; $tCode.SelectionLength = 0; [void]$bCopy.Focus()
            [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $dlg.Close()
        })
    }
    [void]$dlg.ShowDialog($form); $dlg.Dispose()
}

function Show-WbImportDialog([string]$PrefillText = "", [string]$CaptureTo = "") {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "Import Preset (BC2: Code or .json)"
    $dlg.ClientSize = New-Object System.Drawing.Size(580, 356)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false; $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $colBg; $dlg.ForeColor = $colText
    if ($form.Icon) { $dlg.Icon = $form.Icon }
    Enable-DarkTitleBar $dlg
    $dlg.Add_Paint({
        param($s, $ev)
        $r = New-Object System.Drawing.Rectangle(0, 0, $s.ClientSize.Width, 3)
        $b = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $colAccent, $colAccent2, 0.0)
        try { $ev.Graphics.FillRectangle($b, $r) } finally { $b.Dispose() }
    })
    $l1 = New-Object System.Windows.Forms.Label; $l1.UseMnemonic = $false
    $l1.Text = "Import as a New Custom Preset"
    $l1.Font = $fontCardTit; $l1.ForeColor = $colAccent
    $l1.Location = New-Object System.Drawing.Point(20, 14); $l1.AutoSize = $true
    $dlg.Controls.Add($l1)
    $l2 = New-Object System.Windows.Forms.Label; $l2.UseMnemonic = $false
    $l2.Text = "Never overwrites standard presets or your active settings. Strictly validated allowlist."
    $l2.Font = $fontSmall; $l2.ForeColor = $colMuted
    $l2.Location = New-Object System.Drawing.Point(20, 38); $l2.Size = New-Object System.Drawing.Size(540, 18)
    $dlg.Controls.Add($l2)
    $tIn = New-Object System.Windows.Forms.TextBox; $tIn.Multiline = $true; $tIn.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
    $tIn.Font = New-Object System.Drawing.Font("Consolas", 8.5); $tIn.BackColor = $colInputBg; $tIn.ForeColor = $colText
    $tIn.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tIn.Location = New-Object System.Drawing.Point(20, 62); $tIn.Size = New-Object System.Drawing.Size(540, 86)
    $dlg.Controls.Add($tIn)
    $lPrev = New-Object System.Windows.Forms.Label; $lPrev.UseMnemonic = $false
    $lPrev.Text = "Paste a BC2:... code or load a .json file to preview diffs against its base preset."
    $lPrev.Font = $fontSmall; $lPrev.ForeColor = $colMuted
    $lPrev.Location = New-Object System.Drawing.Point(20, 156); $lPrev.Size = New-Object System.Drawing.Size(540, 18)
    $dlg.Controls.Add($lPrev)
    $lbDiff = New-Object System.Windows.Forms.ListBox
    $lbDiff.Location = New-Object System.Drawing.Point(20, 178); $lbDiff.Size = New-Object System.Drawing.Size(540, 120)
    $lbDiff.Font = $fontSmall; $lbDiff.BackColor = $colCard; $lbDiff.ForeColor = $colWarnFg
    $lbDiff.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $dlg.Controls.Add($lbDiff)

    $bLoad = New-Object System.Windows.Forms.Button; $bLoad.Text = "Load .json..."; $bLoad.Font = $fontSmall
    $bLoad.Location = New-Object System.Drawing.Point(20, 310); $bLoad.Size = New-Object System.Drawing.Size(128, 32)
    $bLoad.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bLoad.FlatAppearance.BorderColor = $colAccent2
    $bLoad.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40); $bLoad.ForeColor = $colText; $bLoad.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($bLoad)

    $bImp = New-Object System.Windows.Forms.Button; $bImp.Text = "Import as Custom"; $bImp.Font = $fontBtn; $bImp.Enabled = $false
    $bImp.Location = New-Object System.Drawing.Point(280, 310); $bImp.Size = New-Object System.Drawing.Size(174, 32)
    $bImp.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bImp.FlatAppearance.BorderSize = 0
    $bImp.BackColor = $colLaunch; $bImp.ForeColor = $colAccentFg; $bImp.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($bImp)

    $bCan = New-Object System.Windows.Forms.Button; $bCan.Text = "Cancel"; $bCan.Font = $fontBtn
    $bCan.Location = New-Object System.Drawing.Point(462, 310); $bCan.Size = New-Object System.Drawing.Size(98, 32)
    $bCan.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bCan.FlatAppearance.BorderColor = $colBorder
    $bCan.BackColor = $colBtnSec; $bCan.ForeColor = $colText; $bCan.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bCan.Add_Click({ $dlg.Close() }); $dlg.Controls.Add($bCan); $dlg.CancelButton = $bCan

    $script:wbPendingImport = $null
    $updatePrev = {
        $lbDiff.Items.Clear()
        $res = Import-PresetAnyFormat -RawText $tIn.Text
        if ($res.Ok) {
            $script:wbPendingImport = $res
            $bm = Get-WbStdMeta $res.BasePreset
            $lPrev.ForeColor = $colOkFg
            $lPrev.Text = "[VALID $($res.Format)] '$($res.Name)' - based on $($bm.Title) ($($res.Diffs.Count) tweaks)"
            foreach ($di in @($res.Diffs)) {
                $bDisp = Format-WbDiffDisplayValue -Key ([string]$di.Key) -Val ([string]$di.BaseValue)
                $nDisp = Format-WbDiffDisplayValue -Key ([string]$di.Key) -Val ([string]$di.Value)
                [void]$lbDiff.Items.Add("$($di.Key):  $bDisp  ->  $nDisp")
            }
            if ($res.Diffs.Count -eq 0) { [void]$lbDiff.Items.Add("(Matches base preset exactly - 0 overrides)") }
            $bImp.Enabled = $true
        } else {
            $script:wbPendingImport = $null
            $lPrev.ForeColor = if ([string]::IsNullOrWhiteSpace($tIn.Text)) { $colMuted } else { $colErrFg }
            $lPrev.Text = if ([string]::IsNullOrWhiteSpace($tIn.Text)) { "Paste a BC2:... code or load a .json file." } else { "[INVALID] $($res.Error)" }
            $bImp.Enabled = $false
        }
    }
    $tIn.Add_TextChanged($updatePrev)
    $bLoad.Add_Click({
        $ofd = New-Object System.Windows.Forms.OpenFileDialog
        $ofd.Title = "Import ButterCream Preset (.json)"
        $ofd.Filter = "ButterCream Preset (*.json)|*.json|All Files (*.*)|*.*"
        if ($ofd.ShowDialog($dlg) -eq [System.Windows.Forms.DialogResult]::OK) {
            $tIn.Text = [System.IO.File]::ReadAllText($ofd.FileName)
        }
        $ofd.Dispose()
    })
    $bImp.Add_Click({
        $pi = $script:wbPendingImport
        if (-not $pi -or -not $pi.Ok) { return }
        $tryName = $pi.Name
        $created = New-CustomPreset -RootDir $rootDir -Name $tryName -BasePreset $pi.BasePreset -Overrides $pi.Overrides
        if (-not $created.Ok) {
            $tryName = Get-NextCustomPresetName -RootDir $rootDir -BaseName $pi.Name
            $created = New-CustomPreset -RootDir $rootDir -Name $tryName -BasePreset $pi.BasePreset -Overrides $pi.Overrides
        }
        if ($created.Ok) {
            Refresh-WbCustomList
            Select-WbPreset -ItemId $created.Preset.id
            $dlg.Close()
        } else {
            [System.Windows.Forms.MessageBox]::Show($dlg, $created.Error, "Import Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
    })

    if ($PrefillText) { $tIn.Text = $PrefillText; & $updatePrev }
    if ($CaptureTo) {
        $dlg.Add_Shown({
            $tIn.SelectionStart = 0; $tIn.SelectionLength = 0; [void]$bImp.Focus()
            [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose(); $dlg.Close()
        })
    }
    [void]$dlg.ShowDialog($form); $dlg.Dispose()
}

function Dispose-WbChildControls($Container) {
    if (-not $Container) { return }
    while ($Container.Controls.Count -gt 0) {
        $c = $Container.Controls[0]
        $Container.Controls.RemoveAt(0)
        if ($script:wbImpactMap) { [void]$script:wbImpactMap.Remove($c) }
        if ($c.Controls -and $c.Controls.Count -gt 0) {
            Dispose-WbChildControls $c
        }
        try { $c.Dispose() } catch {}
    }
}

function Set-WbImpactBinding($Control, [string]$ImpactText, [string]$TooltipText = "") {
    if (-not $Control) { return }
    if ($script:wbImpactMap) {
        $already = $script:wbImpactMap.ContainsKey($Control)
        $script:wbImpactMap[$Control] = $ImpactText
        if (-not $already) {
            $Control.Add_MouseEnter($script:wbOnHoverEnter)
            if ($Control -is [System.Windows.Forms.ComboBox]) {
                $Control.Add_Enter($script:wbOnHoverEnter)
            }
        }
    }
    if ($script:wbToolTip -and -not [string]::IsNullOrEmpty($TooltipText)) {
        $script:wbToolTip.SetToolTip($Control, $TooltipText)
    }
}

function Get-WbOverrideSig($Overrides) {
    if (-not $Overrides -or $Overrides.Count -eq 0) { return "" }
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($k in ($Overrides.Keys | Sort-Object)) {
        $parts.Add("$k=$($Overrides[$k])")
    }
    return ($parts -join "|")
}

function Get-WbCardVramCached($Meta, [string]$ItemId, [double]$GpuGb) {
    if (-not $script:wbVramCardCache) { $script:wbVramCardCache = @{} }
    $ovSig = Get-WbOverrideSig $Meta.Overrides
    $cacheKey = "$ItemId|$($Meta.BaseId)|$GpuGb|$ovSig"
    if ($script:wbVramCardCache.ContainsKey($cacheKey)) {
        return $script:wbVramCardCache[$cacheKey]
    }
    $est = Get-WbVramEstimateForMeta $Meta $GpuGb
    $script:wbVramCardCache[$cacheKey] = $est
    return $est
}

function Get-WbMetaForItemId([string]$ItemId) {
    if ($ItemId -eq "ingame") {
        return [PSCustomObject]@{ Kind = "unlocked"; Id = "ingame"; Name = "In-Game F10 (Unlocked)"; BaseId = "ingame"; Overrides = [ordered]@{} }
    }
    foreach ($cpx in @($script:wbState.CustomList)) {
        if ($cpx.id -eq $ItemId) {
            return [PSCustomObject]@{ Kind = "custom"; Id = $cpx.id; Name = $cpx.name; BaseId = $cpx.basePreset; Overrides = (ConvertTo-CleanOverrideHashtable $cpx.overrides) }
        }
    }
    $ovX = if ($script:wbState.Drafts.ContainsKey($ItemId)) { $script:wbState.Drafts[$ItemId] } else { [ordered]@{} }
    return [PSCustomObject]@{ Kind = "standard"; Id = $ItemId; Name = (Get-WbStdMeta $ItemId).Title; BaseId = $ItemId; Overrides = $ovX }
}

function Get-WbCardListSignature {
    $parts = New-Object System.Collections.Generic.List[string]
    foreach ($sm in (Get-WbVisibleStandardPresetMeta)) { $parts.Add("s:$($sm.Id)") }
    foreach ($cp in @($script:wbState.CustomList)) { $parts.Add("c:$($cp.id):$($cp.name):$($cp.basePreset)") }
    $parts.Add("u:ingame")
    return ($parts -join ";")
}

function Update-WbCardEntry($Entry, [bool]$IsSelected, [double]$GpuGb, [bool]$RefreshVram = $false) {
    if (-not $Entry) { return }
    $itemId = $Entry.ItemId
    $pillText = $Entry.DefaultPill
    $pillCol = $Entry.DefaultPillCol
    $kind = $Entry.BaseKind
    $sub = $Entry.DefaultSub
    $ovCnt = 0

    if ($itemId -eq "ingame") {
        $kind = "unlocked"
    } elseif ($Entry.BaseKind -eq "custom") {
        $cpMatch = $null
        foreach ($cpx in @($script:wbState.CustomList)) { if ($cpx.id -eq $itemId) { $cpMatch = $cpx; break } }
        if ($cpMatch) {
            $bm = Get-WbStdMeta $cpMatch.basePreset
            $ovH = ConvertTo-CleanOverrideHashtable $cpMatch.overrides
            $ovCnt = $ovH.Count
            $sub = "Base: $($bm.Title) - $ovCnt tweak$(if ($ovCnt -eq 1) { '' } else { 's' })"
            if ($Entry.Title.Text -ne $cpMatch.name) { $Entry.Title.Text = $cpMatch.name }
        }
    } else {
        $ovCnt = if ($script:wbState.Drafts.ContainsKey($itemId)) { $script:wbState.Drafts[$itemId].Count } else { 0 }
        if ($ovCnt -gt 0) {
            $pillText = "MOD ($ovCnt)"
            $pillCol = $colWarnFg
            $kind = "mod"
        } else {
            $pillText = "DEFAULT"
            $pillCol = $colOkFg
            $kind = "default"
        }
    }

    $bg = if ($IsSelected) { $colCardSel } else { $colCard }
    if ($Entry.Card.BackColor -ne $bg) { $Entry.Card.BackColor = $bg }
    $barVis = ($IsSelected -or $kind -eq "mod")
    $barCol = if ($kind -eq "custom") { $colAccent2 } elseif ($kind -eq "mod") { $colWarnFg } else { $colAccent }
    if ($Entry.Bar.Visible -ne $barVis) { $Entry.Bar.Visible = $barVis }
    if ($barVis -and $Entry.Bar.BackColor -ne $barCol) { $Entry.Bar.BackColor = $barCol }
    $titCol = if ($IsSelected) { $(if ($kind -eq "custom") { $script:colWbCustomTit } else { $colAccent }) } else { $colText }
    if ($Entry.Title.ForeColor -ne $titCol) { $Entry.Title.ForeColor = $titCol }

    if ($Entry.Pill.Text -ne $pillText) {
        $Entry.Pill.Text = $pillText
        $pw = [Math]::Max(58, [Math]::Min(88, ($pillText.Length * 7 + 12)))
        $Entry.Pill.Location = New-Object System.Drawing.Point(($Entry.CardWidth - $pw - 6), 5)
        $Entry.Pill.Size = New-Object System.Drawing.Size($pw, 16)
        $Entry.Title.Size = New-Object System.Drawing.Size(($Entry.CardWidth - $pw - 18), 18)
    }
    if ($Entry.Pill.ForeColor -ne $pillCol) { $Entry.Pill.ForeColor = $pillCol }
    if ($Entry.Sub.Text -ne $sub) { $Entry.Sub.Text = $sub }

    if ($RefreshVram -or -not $Entry.HasVram) {
        $tmpMeta = Get-WbMetaForItemId $itemId
        $est = Get-WbCardVramCached $tmpMeta $itemId $GpuGb
        $vTxt = "~$($est.TotalGb) GB"
        $vCol = switch ($est.Severity) { "ok" { $colOkFg } "warn" { $colWarnFg } "over" { $colErrFg } default { $colMuted } }
        if ($Entry.Vram.Text -ne $vTxt) { $Entry.Vram.Text = $vTxt }
        if ($Entry.Vram.ForeColor -ne $vCol) { $Entry.Vram.ForeColor = $vCol }
        $Entry.HasVram = $true
    }
}

function Format-RenderResPreview([string]$OutputRes = "", [string]$UpscalerMode = "", [string]$UpscalerName = "") {
    $res = ([string]$OutputRes).Trim().ToLowerInvariant()
    if ($res -notmatch '^(\d{3,5})x(\d{3,5})$') { return "" }
    $ow = [int]$Matches[1]; $oh = [int]$Matches[2]
    $up = ([string]$UpscalerName).Trim().ToLowerInvariant()
    if ($up -eq "off") { return "Render: ${ow}x${oh} (native)" }
    $mode = ([string]$UpscalerMode).Trim().ToLowerInvariant()
    $scale = switch ($mode) {
        "native"            { 1.0 }
        "ultra quality"     { 0.769 }
        "quality"           { 0.6667 }
        "balanced"          { 0.5882 }
        "performance"       { 0.5 }
        "ultra performance" { 0.3333 }
        default             { 1.0 }
    }
    $rw = [Math]::Max(320, [int][Math]::Round($ow * $scale))
    $rh = [Math]::Max(180, [int][Math]::Round($oh * $scale))
    $scTxt = ("{0:0.00}x" -f $scale)
    if ($scale -ge 0.999) { return "Render: ${ow}x${oh} (1.00x native)" }
    return "Render: ${rw}x${rh} ($scTxt) -> ${ow}x${oh}"
}

$script:wbRecommendUndoState = $null

$script:bcWbCmdOk = @{}
function Test-BcWbCmd([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    if ($script:bcWbCmdOk.ContainsKey($Name)) { return $true }
    if ($null -ne (Get-Command $Name -CommandType Function,Cmdlet -ErrorAction SilentlyContinue)) {
        $script:bcWbCmdOk[$Name] = $true
        return $true
    }
    return $false
}

function Get-RecommendedWbOverrides($GpuInfo) {
    if ((Get-Command Get-RecommendedPresetProfile -CommandType Function -ErrorAction SilentlyContinue)) {
        $aud = if ($script:sysAudit) { $script:sysAudit } else { $null }
        $rp = Get-RecommendedPresetProfile -GpuInfo $GpuInfo -SysAudit $aud
        if ($rp -and $rp.RecommendedOverrides) { return $rp.RecommendedOverrides }
    }
    $vram = if ($GpuInfo -and $GpuInfo.PSObject.Properties['VramGb']) { [double]$GpuInfo.VramGb } else { 0.0 }
    $isNv = if ($GpuInfo -and $GpuInfo.PSObject.Properties['IsNvidia']) { [bool]$GpuInfo.IsNvidia } else { $false }
    $isAmd = (-not $isNv) -and ($GpuInfo -and $GpuInfo.PSObject.Properties['Name'] -and ([string]$GpuInfo.Name -match '(?i)AMD|Radeon'))
    $ov = [ordered]@{}
    if ($vram -gt 0 -and $vram -lt 6.5) {
        $ov["console"] = "series-s"
        $ov["resolution"] = "1920x1080"
        $ov["upscaler"] = if ($isNv) { "dlss" } else { "fsr" }
        $ov["upscaler_mode"] = "performance"
        $ov["ray_tracing"] = "off"
        $ov["texture_detail"] = "2 levels down"
        $ov["texture_cache"] = "256mb"
        $ov["frame_generation"] = "off"
        $ov["rt_minimize_memory"] = "on"
        $ov["low_vram_mode"] = "on"
    } elseif ($vram -gt 0 -and $vram -lt 10.5) {
        $ov["console"] = "series-s"
        $ov["resolution"] = "1920x1080"
        $ov["upscaler"] = if ($isNv) { "dlss" } else { "fsr" }
        $ov["upscaler_mode"] = "quality"
        $ov["ray_tracing"] = "reduced"
        $ov["texture_detail"] = "1 level down"
        $ov["texture_cache"] = "512mb"
        $ov["frame_generation"] = "off"
        if ($isAmd) { $ov["anti_lag2"] = "off" }
    } elseif ($vram -ge 15.5) {
        $ov["console"] = "series-x"
        $ov["resolution"] = "3840x2160"
        $ov["upscaler"] = if ($isNv) { "dlss" } else { "fsr" }
        $ov["upscaler_mode"] = "quality"
        $ov["ray_tracing"] = "full"
        $ov["texture_detail"] = "full"
        $ov["texture_cache"] = "1gb"
    } else {
        $ov["console"] = "series-x"
        $ov["resolution"] = "2560x1440"
        $ov["upscaler"] = if ($isNv) { "dlss" } else { "fsr" }
        $ov["upscaler_mode"] = "quality"
        $ov["ray_tracing"] = "full"
        $ov["texture_detail"] = "full"
        $ov["texture_cache"] = "512mb"
    }
    return $ov
}

function Invoke-WbRetuneFromLastRun {
    if (-not (Test-BcWbCmd "Get-LastRunPresetAdvice")) { return $false }
    $m = Get-WbActiveMeta
    $curId = if ($m -and $m.Kind -ne "unlocked") { if ($m.Kind -eq "custom") { [string]$m.BaseId } else { [string]$m.Id } } else { [string]$script:selectedPreset }
    $adv = Get-LastRunPresetAdvice -RootDir $rootDir -CurrentPreset $curId
    if (-not $adv.HasData -or $adv.Action -eq "keep") {
        [System.Windows.Forms.MessageBox]::Show($form, $adv.Reason, "Re-tune from Last Run", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
        return $false
    }
    $ans = [System.Windows.Forms.MessageBox]::Show($form, "$($adv.Reason)`r`n`r`nSwitch to '$($adv.SuggestedPreset)' now?", "Re-tune from Last Run", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes -and $adv.SuggestedPreset) {
        Select-WbPreset -ItemId $adv.SuggestedPreset
        return $true
    }
    return $false
}

function Invoke-WbApplyRecommended {
    $m = Get-WbActiveMeta
    if (-not $m -or $m.Kind -eq "unlocked") { return $false }
    $snapOv = [ordered]@{}
    if ($m.Overrides) {
        foreach ($k in $m.Overrides.Keys) { $snapOv[[string]$k] = [string]$m.Overrides[$k] }
    }
    $script:wbRecommendUndoState = [PSCustomObject]@{
        ItemId    = [string]$m.Id
        Kind      = [string]$m.Kind
        Overrides = $snapOv
    }
    $rec = Get-RecommendedWbOverrides -GpuInfo $script:gpuInfo
    $nextOv = [ordered]@{}
    if ($m.Overrides) {
        foreach ($k in $m.Overrides.Keys) { $nextOv[[string]$k] = [string]$m.Overrides[$k] }
    }
    foreach ($k in $rec.Keys) { $nextOv[[string]$k] = [string]$rec[$k] }
    if ($m.Kind -eq "custom") {
        [void](Update-CustomPresetOverrides -RootDir $rootDir -PresetId $m.Id -Overrides $nextOv)
        Refresh-WbCustomList
    } else {
        $script:wbState.Drafts[$m.Id] = $nextOv
        Save-WbDraftsToPrefs
        Save-Prefs $m.Id $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    Render-WbAll
    if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
    return $true
}

function Invoke-WbUndoRecommended {
    $snap = $script:wbRecommendUndoState
    if (-not $snap) { return $false }
    $script:wbRecommendUndoState = $null
    if ($snap.Kind -eq "custom") {
        [void](Update-CustomPresetOverrides -RootDir $rootDir -PresetId $snap.ItemId -Overrides $snap.Overrides)
        Refresh-WbCustomList
    } else {
        if ($snap.Overrides -and $snap.Overrides.Count -gt 0) {
            $script:wbState.Drafts[$snap.ItemId] = $snap.Overrides
        } else {
            if ($script:wbState.Drafts.ContainsKey($snap.ItemId)) { $script:wbState.Drafts.Remove($snap.ItemId) }
        }
        Save-WbDraftsToPrefs
        Save-Prefs $snap.ItemId $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    Render-WbAll
    if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
    return $true
}

function Update-WbHeaderChrome($Meta) {
    $script:wbInspTitle.Text = $Meta.Name
    $script:wbInspTitle.ForeColor = if ($Meta.Kind -eq "custom") { $script:colWbCustomTit } else { $colAccent }

    $rPrev = ""
    if ($Meta.Kind -ne "unlocked") {
        try {
            $effNow = Get-WbEffectiveValues $Meta
            $rPrev = Format-RenderResPreview -OutputRes ([string]$effNow["resolution"]) -UpscalerMode ([string]$effNow["upscaler_mode"]) -UpscalerName ([string]$effNow["upscaler"])
        } catch {}
    }
    $rPrefix = if ($rPrev) { "$rPrev  |  " } else { "" }

    if ($Meta.Kind -eq "unlocked") {
        $script:wbInspBadge.Text = "UNLOCKED F10"
        $script:wbInspBadge.ForeColor = $colMuted
        $script:wbInspLineage.Text = $Meta.Desc
    } elseif ($Meta.Kind -eq "custom") {
        $script:wbInspBadge.Text = "CUSTOM ($($Meta.DiffCount))"
        $script:wbInspBadge.ForeColor = $colAccent2
        $script:wbInspLineage.Text = "$rPrefix`Based on $($Meta.BaseName) - $($Meta.DiffCount) tweak(s)"
    } elseif ($Meta.DiffCount -gt 0) {
        $script:wbInspBadge.Text = "MODIFIED ($($Meta.DiffCount))"
        $script:wbInspBadge.ForeColor = $colWarnFg
        $script:wbInspLineage.Text = "$rPrefix$($Meta.DiffCount) tweak(s) active"
    } else {
        $script:wbInspBadge.Text = "DEFAULT"
        $script:wbInspBadge.ForeColor = $colOkFg
        $script:wbInspLineage.Text = "$rPrefix$($Meta.Desc)"
    }
    $script:wbInspExp.Visible = ($Meta.Exp -and $Meta.Kind -ne "unlocked")

    $script:wbBtnReset.Visible      = ($Meta.Kind -ne "unlocked")
    $script:wbBtnReset.Enabled      = ($Meta.DiffCount -gt 0)
    $script:wbBtnReset.Text         = if ($Meta.Kind -eq "custom") { "Reset to Base" } else { "Reset Default" }
    $script:wbBtnSaveCustom.Visible = ($Meta.Kind -eq "standard")
    $script:wbBtnRename.Visible     = ($Meta.Kind -eq "custom")
    $script:wbBtnDelete.Visible     = ($Meta.Kind -eq "custom")
    if ($script:wbBtnApplyRec) {
        $script:wbBtnApplyRec.Visible = ($Meta.Kind -ne "unlocked")
        $script:wbBtnApplyRec.Enabled = ($Meta.Kind -ne "unlocked")
    }
    if ($script:wbBtnUndoRec) {
        $hasUndo = ($null -ne $script:wbRecommendUndoState)
        $script:wbBtnUndoRec.Visible = ($Meta.Kind -ne "unlocked")
        $script:wbBtnUndoRec.Enabled = $hasUndo
        $script:wbBtnUndoRec.ForeColor = if ($hasUndo) { $colAccent2 } else { $script:colWbSubtle }
        $script:wbBtnUndoRec.FlatAppearance.BorderColor = if ($hasUndo) { $colAccent2 } else { $colBorder }
    }

    $script:wbChipModified.Text = "Diff ($($Meta.DiffCount))"
    foreach ($cPair in $script:wbCatChips) {
        $isAct = ($cPair.Cat -eq $script:wbState.Category)
        if ($isAct) {
            $bg = if ($cPair.Cat -eq "modified") { $colWarnCard } else { $colBtnBlue }
            $fg = if ($cPair.Cat -eq "modified") { $colWarnFg } else { $colAccent }
            $bd = if ($cPair.Cat -eq "modified") { $colWarnFg } else { $colAccent }
        } else {
            $bg = $colBtnSec
            $fg = if ($cPair.Cat -eq "modified" -and $Meta.DiffCount -gt 0) { $colWarnFg } else { $colMuted }
            $bd = if ($cPair.Cat -eq "modified" -and $Meta.DiffCount -gt 0) { $colWarnFg } else { $colBorder }
        }
        if ($cPair.Btn.BackColor -ne $bg) { $cPair.Btn.BackColor = $bg }
        if ($cPair.Btn.ForeColor -ne $fg) { $cPair.Btn.ForeColor = $fg }
        if ($cPair.Btn.FlatAppearance.BorderColor -ne $bd) { $cPair.Btn.FlatAppearance.BorderColor = $bd }
    }
}

function Update-WbQuickBanner($BannerObj, $Meta) {
    if (-not $BannerObj) { return }
    $noticeTxt = ""; $noticeBg = $colCard; $noticeFg = $colMuted
    if ($Meta.Id -eq "vram4gb") {
        $noticeTxt = "3-4 GB VRAM / GTX 970M (30 FPS Ultra-Low): 960x540 FSR 0.333x, RT off, Tex -3, 64mb, HardCap (3 GB live: 14.7 Avg / 17.7 Med, 3,000 MiB PeakVRAM)."
        $noticeBg = $colWarnCard; $noticeFg = $colWarnFg
    } elseif ($Meta.Id -eq "gtx1080") {
        $noticeTxt = "GTX 1080 / Legacy 1080p (30 FPS): 1920x1080 FSR 0.333x, Tex -1, 512mb, 20% draw, low geo/shdw/grass (8 GB: 30.2 Avg FPS explosion)."
        $noticeBg = $colCard; $noticeFg = $colMuted
    } elseif ($Meta.Id -eq "portwatch") {
        $noticeTxt = "PortWatch Test preset: Series X, 3840x2160 DLSS Quality (0.667x), Borderless, FG off, Perf Overlay on, No Mods (VIper off), Info log, -skipToIIS."
        $noticeBg = $colCard; $noticeFg = $colAccent
    } elseif ($Meta.Kind -eq "custom") {
        $noticeTxt = "Editing custom preset '$($Meta.Name)' (based on $($Meta.BaseName)). Changes auto-save here without touching standard presets."
        $noticeBg = $script:colWbCustomBannerBg; $noticeFg = $script:colWbCustomBannerFg
    } elseif ($Meta.Kind -eq "unlocked") {
        $noticeTxt = "In-Game F10 (Unlocked): launcher passes no graphics locks. Changes write straight to settings.ini."
        $noticeBg = $colCard; $noticeFg = $colMuted
    } else {
        $noticeTxt = "Standard preset '$($Meta.Name)' stays untouched. Editing any option prompts to create '$($Meta.Name) - new(1)'."
        $noticeBg = $colCard; $noticeFg = $colMuted
    }
    if ($BannerObj.Panel.BackColor -ne $noticeBg) { $BannerObj.Panel.BackColor = $noticeBg }
    if ($BannerObj.Label.ForeColor -ne $noticeFg) { $BannerObj.Label.ForeColor = $noticeFg }
    if ($BannerObj.Label.Text -ne $noticeTxt) { $BannerObj.Label.Text = $noticeTxt }
}

function Update-WbAspectBarButtons($AspButtons) {
    if (-not $AspButtons) { return }
    foreach ($abItem in $AspButtons) {
        $isAsp = ($script:wbAspectFilter -eq $abItem.Asp)
        $bg = if ($isAsp) { $colAccent } else { $colBtnSec }
        $fg = if ($isAsp) { $colAccentFg } else { $colMuted }
        $bd = if ($isAsp) { $colAccent } else { $colBorder }
        if ($abItem.Btn.BackColor -ne $bg) { $abItem.Btn.BackColor = $bg }
        if ($abItem.Btn.ForeColor -ne $fg) { $abItem.Btn.ForeColor = $fg }
        if ($abItem.Btn.FlatAppearance.BorderColor -ne $bd) { $abItem.Btn.FlatAppearance.BorderColor = $bd }
    }
}

function Sync-WbRowObject($Row, $Meta, $Eff, $BaseFlat, [bool]$ForceResItems = $false) {
    if (-not $Row) { return }
    $def = $Row.Def
    $isMod = $Meta.Overrides.Contains($def.Key)
    $baseVal = if ($BaseFlat.ContainsKey($def.Key)) { [string]$BaseFlat[$def.Key] } else { [string]$def.Opts[0] }
    $curVal = if ($Eff.ContainsKey($def.Key)) { [string]$eff[$def.Key] } else { $baseVal }
    $Row.BaseVal = $baseVal
    $baseIsDef = [string]::IsNullOrWhiteSpace($baseVal) -or $baseVal.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)
    $baseShort = Get-WbDefaultText -Def $def -BaseVal $baseVal
    $defBlock = Get-WbTooltipDefaultBlock -Def $def -BaseVal $baseVal

    $optValues = $Row.OptValues
    $idxExisting = -1
    for ($oi = 0; $oi -lt $optValues.Count; $oi++) {
        if (([string]$optValues[$oi]).Equals($curVal, [System.StringComparison]::OrdinalIgnoreCase)) { $idxExisting = $oi; break }
    }
    $needResRebuild = $false
    if ($def.Key -eq "resolution") {
        $needResRebuild = $ForceResItems -or ($Row.LastAspect -ne $script:wbAspectFilter) -or ($Row.HasExtraVal -and $idxExisting -lt 0) -or ($idxExisting -lt 0)
    }

    if ($Row.LastCurVal -eq $curVal -and $Row.LastBaseVal -eq $baseVal -and $Row.LastIsMod -eq $isMod -and -not $needResRebuild) {
        return
    }

    if ($Row.LastIsMod -ne $isMod) {
        $Row.Panel.BackColor = if ($isMod) { $script:colWbModRowBg } else { $colBg }
        $Row.ModBar.Visible = $isMod
        $Row.Label.Font = if ($isMod) { $script:wbFontRowBold } else { $script:wbFontRow }
        $Row.Combo.ForeColor = if ($isMod) { $colAccent } else { $colText }
        $Row.ResetBtn.Enabled = $isMod
        $Row.ResetBtn.BackColor = if ($isMod) { $colWarnCard } else { $colBg }
        $Row.ResetBtn.ForeColor = if ($isMod) { $colWarnFg } else { $script:colWbSubtle }
        $Row.ResetBtn.FlatAppearance.BorderColor = if ($isMod) { $colWarnFg } else { $colBorder }
        $Row.ResetBtn.Cursor = if ($isMod) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
    }

    $capTxt = if ($isMod) {
        if ($baseIsDef) { "default: $baseShort" } else { "base: $baseShort" }
    } elseif ($Row.VendorStatus) {
        $Row.VendorStatus
    } else {
        [string]$def.Hint
    }
    if ($Row.Cap.Text -ne $capTxt) { $Row.Cap.Text = $capTxt }
    $capCol = if ($isMod) { $colWarnFg } elseif ($Row.VendorIsMatch) { $colOkFg } else { $script:colWbSubtle }
    if ($Row.Cap.ForeColor -ne $capCol) { $Row.Cap.ForeColor = $capCol }

    $prevSup = $script:wbState.SuppressUi
    $script:wbState.SuppressUi = $true
    try {
        if ($needResRebuild) {
            $effOpts = Get-WbResOptsForAspect $script:wbAspectFilter
            $newVals = New-Object System.Collections.Generic.List[string]
            $Row.Combo.BeginUpdate()
            try {
                $Row.Combo.Items.Clear()
                $selIdx = 0
                $hasExtra = $false
                for ($oi = 0; $oi -lt $effOpts.Count; $oi++) {
                    $cv = [string]$effOpts[$oi]
                    [void]$newVals.Add($cv)
                    [void]$Row.Combo.Items.Add((Format-WbOptionLabel -Def $def -OptVal $cv))
                    if ($cv.Equals($curVal, [System.StringComparison]::OrdinalIgnoreCase)) { $selIdx = $oi }
                }
                $foundExtra = $false
                foreach ($nv in $newVals) {
                    if ($nv.Equals($curVal, [System.StringComparison]::OrdinalIgnoreCase)) { $foundExtra = $true; break }
                }
                if (-not $foundExtra -and -not [string]::IsNullOrWhiteSpace($curVal)) {
                    [void]$newVals.Add($curVal)
                    [void]$Row.Combo.Items.Add((Format-WbOptionLabel -Def $def -OptVal $curVal))
                    $selIdx = $newVals.Count - 1
                    $hasExtra = $true
                }
                $Row.OptValues = $newVals
                $Row.Combo.Tag = @{ Key = $def.Key; Values = $newVals }
                $Row.Combo.SelectedIndex = $selIdx
                $Row.LastAspect = $script:wbAspectFilter
                $Row.HasExtraVal = $hasExtra
            } finally {
                $Row.Combo.EndUpdate()
            }
        } else {
            $foundIdx = $idxExisting
            if ($foundIdx -lt 0 -and -not [string]::IsNullOrWhiteSpace($curVal)) {
                [void]$Row.OptValues.Add($curVal)
                [void]$Row.Combo.Items.Add((Format-WbOptionLabel -Def $def -OptVal $curVal))
                $foundIdx = $Row.OptValues.Count - 1
                $Row.HasExtraVal = $true
            }
            if ($foundIdx -ge 0 -and $Row.Combo.SelectedIndex -ne $foundIdx) {
                $Row.Combo.SelectedIndex = $foundIdx
            }
        }
    } finally {
        $script:wbState.SuppressUi = $prevSup
    }

    $impactLine = "$($def.Label) [$($def.Key)] ($defBlock)  --  $($def.Impact)"
    $tipTxt = "$($def.Label) [$($def.Key)]`r`n$defBlock`r`n$($def.Impact)"
    if ($Row.LastTipText -ne $tipTxt) {
        $Row.LastTipText = $tipTxt
        $Row.ImpactLine = $impactLine
        foreach ($rc in $Row.HoverControls) {
            $script:wbImpactMap[$rc] = $impactLine
            if ($script:wbToolTip) { $script:wbToolTip.SetToolTip($rc, $tipTxt) }
        }
    }
    $rstBaseDesc = if ($baseIsDef) { "default ($baseShort)" } else { "'$baseShort'" }
    $rstTip = if ($isMod) { "Reset $($def.Label) back to $rstBaseDesc" } else { "$($def.Label) already matches $rstBaseDesc" }
    $rstImpact = if ($isMod) { "Click to reset $($def.Label) back to $rstBaseDesc.  --  $($def.Impact)" } else { $impactLine }
    if ($Row.LastRstTip -ne $rstTip) {
        $Row.LastRstTip = $rstTip
        $script:wbImpactMap[$Row.ResetBtn] = $rstImpact
        if ($script:wbToolTip) { $script:wbToolTip.SetToolTip($Row.ResetBtn, $rstTip) }
    }

    $Row.LastCurVal = $curVal
    $Row.LastBaseVal = $baseVal
    $Row.LastIsMod = $isMod
}

function New-WbSettingRowObject {
    param(
        [string]$TabKey,
        $Def,
        [int]$Rx,
        [int]$Y,
        [int]$ColW,
        $Meta,
        $Eff,
        $BaseFlat,
        $ParentPanel
    )
    $vStat = if ($Def.ContainsKey('Vendor')) { Get-WbVendorTagStatus ([string]$Def.Vendor) } else { "" }
    $vMatch = ($vStat -match 'MATCH|APPLIES|RECOMMENDED')
    $baseVal = if ($BaseFlat.ContainsKey($Def.Key)) { [string]$BaseFlat[$Def.Key] } else { [string]$Def.Opts[0] }
    $curVal = if ($Eff.ContainsKey($Def.Key)) { [string]$Eff[$Def.Key] } else { $baseVal }
    $isMod = $Meta.Overrides.Contains($Def.Key)

    $baseIsDef = [string]::IsNullOrWhiteSpace($baseVal) -or $baseVal.Equals("default", [System.StringComparison]::OrdinalIgnoreCase)
    $baseShort = Get-WbDefaultText -Def $Def -BaseVal $baseVal
    $defBlock = Get-WbTooltipDefaultBlock -Def $Def -BaseVal $baseVal

    $rp = New-Object System.Windows.Forms.Panel
    $rp.Location = New-Object System.Drawing.Point($Rx, $Y)
    $rp.Size = New-Object System.Drawing.Size($ColW, 42)
    $rp.BackColor = if ($isMod) { $script:colWbModRowBg } else { $colBg }
    $rp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $rp.Add_MouseWheel($script:wbSettingsWheel)

    $mb = New-Object System.Windows.Forms.Panel
    $mb.Location = New-Object System.Drawing.Point(0, 0); $mb.Size = New-Object System.Drawing.Size(3, 42)
    $mb.BackColor = $colWarnFg; $mb.Visible = $isMod
    $rp.Controls.Add($mb)

    $rl = New-Object System.Windows.Forms.Label
    $rl.UseMnemonic = $false; $rl.AutoEllipsis = $true; $rl.Text = $Def.Label
    $rl.Font = if ($isMod) { $script:wbFontRowBold } else { $script:wbFontRow }
    $rl.ForeColor = $colText
    $rl.Location = New-Object System.Drawing.Point(9, 4)
    $rl.Size = New-Object System.Drawing.Size(($ColW - 194), 17)
    $rl.Add_MouseWheel($script:wbSettingsWheel)
    $rp.Controls.Add($rl)

    $rcap = New-Object System.Windows.Forms.Label
    $rcap.UseMnemonic = $false; $rcap.AutoEllipsis = $true
    $rcap.Text = if ($isMod) {
        if ($baseIsDef) { "default: $baseShort" } else { "base: $baseShort" }
    } elseif ($vStat) {
        $vStat
    } else {
        [string]$Def.Hint
    }
    $rcap.Font = $script:wbFontCap
    $rcap.ForeColor = if ($isMod) { $colWarnFg } elseif ($vMatch) { $colOkFg } else { $script:colWbSubtle }
    $rcap.Location = New-Object System.Drawing.Point(9, 22)
    $rcap.Size = New-Object System.Drawing.Size(($ColW - 194), 15)
    $rcap.Add_MouseWheel($script:wbSettingsWheel)
    $rp.Controls.Add($rcap)

    $effOpts = if ($Def.Key -eq "resolution") { Get-WbResOptsForAspect $script:wbAspectFilter } else { @($Def.Opts) }
    $optVals = New-Object System.Collections.Generic.List[string]
    $cb = New-Object System.Windows.Forms.ComboBox
    $cb.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cb.Font = $script:wbFontCombo
    $cb.BackColor = $colInputBg
    $cb.ForeColor = if ($isMod) { $colAccent } else { $colText }
    $cb.Location = New-Object System.Drawing.Point(($ColW - 180), 9)
    $cb.Size = New-Object System.Drawing.Size(148, 22)
    $cb.DropDownWidth = 200
    $selIdx = 0
    $hasExtra = $false
    for ($oi = 0; $oi -lt $effOpts.Count; $oi++) {
        $cv = [string]$effOpts[$oi]
        [void]$optVals.Add($cv)
        [void]$cb.Items.Add((Format-WbOptionLabel -Def $Def -OptVal $cv))
        if ($cv.Equals($curVal, [System.StringComparison]::OrdinalIgnoreCase)) { $selIdx = $oi }
    }
    $foundInList = $false
    foreach ($ovItem in $optVals) {
        if ($ovItem.Equals($curVal, [System.StringComparison]::OrdinalIgnoreCase)) { $foundInList = $true; break }
    }
    if (-not $foundInList -and -not [string]::IsNullOrWhiteSpace($curVal)) {
        [void]$optVals.Add($curVal)
        [void]$cb.Items.Add((Format-WbOptionLabel -Def $Def -OptVal $curVal))
        $selIdx = $optVals.Count - 1
        $hasExtra = $true
    }
    $cb.Tag = @{ Key = $Def.Key; Values = $optVals }
    $cb.SelectedIndex = $selIdx
    $cb.Add_MouseWheel($script:wbSettingsWheel)
    $cb.Add_SelectedIndexChanged({
        if ($script:wbState.SuppressUi) { return }
        $tagObj = $this.Tag
        $idx = $this.SelectedIndex
        if ($tagObj -and $idx -ge 0 -and $idx -lt $tagObj.Values.Count) {
            Apply-WbSettingValue -Key ([string]$tagObj.Key) -Value ([string]$tagObj.Values[$idx])
        }
    })
    $rp.Controls.Add($cb)

    $rb = New-Object System.Windows.Forms.Button
    $rb.UseMnemonic = $false; $rb.Text = [string][char]0x21B6
    $rb.Font = $script:wbFontRst
    $rb.Location = New-Object System.Drawing.Point(($ColW - 28), 9)
    $rb.Size = New-Object System.Drawing.Size(22, 23)
    $rb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $rb.Enabled = $isMod
    $rb.BackColor = if ($isMod) { $colWarnCard } else { $colBg }
    $rb.ForeColor = if ($isMod) { $colWarnFg } else { $script:colWbSubtle }
    $rb.FlatAppearance.BorderColor = if ($isMod) { $colWarnFg } else { $colBorder }
    $rb.Cursor = if ($isMod) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
    $rb.Add_Click({
        $r = $this.Tag
        Apply-WbSettingValue -Key ([string]$r.Key) -Value ([string]$r.BaseVal)
    })
    $rp.Controls.Add($rb)

    $impactLine = "$($Def.Label) [$($Def.Key)] ($defBlock)  --  $($Def.Impact)"
    $tipTxt = "$($Def.Label) [$($Def.Key)]`r`n$defBlock`r`n$($Def.Impact)"
    $hoverCtls = @($rp, $rl, $rcap, $cb)
    foreach ($hc in $hoverCtls) { Set-WbImpactBinding -Control $hc -ImpactText $impactLine -TooltipText $tipTxt }
    $rstBaseDesc = if ($baseIsDef) { "default ($baseShort)" } else { "'$baseShort'" }
    $rstTip = if ($isMod) { "Reset $($Def.Label) back to $rstBaseDesc" } else { "$($Def.Label) already matches $rstBaseDesc" }
    $rstImpact = if ($isMod) { "Click to reset $($Def.Label) back to $rstBaseDesc.  --  $($Def.Impact)" } else { $impactLine }
    Set-WbImpactBinding -Control $rb -ImpactText $rstImpact -TooltipText $rstTip

    $rowObj = [PSCustomObject]@{
        TabKey        = $TabKey
        Key           = $Def.Key
        Def           = $Def
        Panel         = $rp
        ModBar        = $mb
        Label         = $rl
        Cap           = $rcap
        Combo         = $cb
        OptValues     = $optVals
        ResetBtn      = $rb
        HoverControls = $hoverCtls
        VendorStatus  = $vStat
        VendorIsMatch = $vMatch
        BaseVal       = $baseVal
        LastCurVal    = $curVal
        LastBaseVal   = $baseVal
        LastIsMod     = $isMod
        LastAspect    = if ($Def.Key -eq "resolution") { $script:wbAspectFilter } else { "" }
        HasExtraVal   = $hasExtra
        LastTipText   = $tipTxt
        LastRstTip    = $rstTip
        ImpactLine    = $impactLine
    }
    $rb.Tag = $rowObj

    if ($TabKey -ne "__modified") {
        if (-not $script:wbRowsByKey.ContainsKey($Def.Key)) {
            $script:wbRowsByKey[$Def.Key] = New-Object System.Collections.Generic.List[object]
        }
        $script:wbRowsByKey[$Def.Key].Add($rowObj)
    }

    $ParentPanel.Controls.Add($rp)
    return $rowObj
}

function Ensure-WbSearchPanel {
    if ($script:wbTabCache.ContainsKey("__search")) { return $script:wbTabCache["__search"] }
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Location = New-Object System.Drawing.Point(0, 94)
    $panel.Size = New-Object System.Drawing.Size(806, 298)
    $panel.BackColor = $colCard
    $panel.AutoScroll = $true
    $panel.HorizontalScroll.Enabled = $false; $panel.HorizontalScroll.Visible = $false
    $panel.Visible = $false
    Set-DoubleBuffered $panel
    $panel.Add_MouseWheel($script:wbSettingsWheel)

    $sw = 768
    $nb = New-Object System.Windows.Forms.Panel
    $nb.Location = New-Object System.Drawing.Point(8, 6); $nb.Size = New-Object System.Drawing.Size($sw, 28)
    $nb.BackColor = $colBtnBlue; $nb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $nl = New-Object System.Windows.Forms.Label
    $nl.UseMnemonic = $false; $nl.AutoEllipsis = $true
    $nl.Font = $script:wbFontBanner; $nl.ForeColor = $colAccent
    $nl.Location = New-Object System.Drawing.Point(10, 5); $nl.Size = New-Object System.Drawing.Size(($sw - 20), 17)
    $nb.Controls.Add($nl); $nb.Add_MouseWheel($script:wbSettingsWheel)
    $panel.Controls.Add($nb)

    $em = New-Object System.Windows.Forms.Label
    $em.UseMnemonic = $false; $em.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $em.Font = $fontSmall; $em.ForeColor = $script:colWbSubtle
    $em.Location = New-Object System.Drawing.Point(8, 64); $em.Size = New-Object System.Drawing.Size($sw, 28)
    $em.Visible = $false
    $panel.Controls.Add($em)

    $script:wbRightPane.Controls.Add($panel)
    $script:wbSearchRowPool = @{}
    $script:wbSearchVisibleRows = @()
    $script:wbSearchBannerLbl = $nl
    $script:wbSearchEmptyLbl = $em

    $tabObj = [PSCustomObject]@{
        TabKey     = "__search"
        Panel      = $panel
        Banner     = [PSCustomObject]@{ Panel = $nb; Label = $nl }
        AspButtons = $null
        Rows       = @()
        Dirty      = $false
        Sig        = ""
    }
    $script:wbTabCache["__search"] = $tabObj
    return $tabObj
}

function Update-WbSearchPanel([string]$Query, $Meta, $Eff, $BaseFlat, [bool]$QueryChanged) {
    $tabObj = Ensure-WbSearchPanel
    $panel = $tabObj.Panel
    $sw = 768
    $colW = [int][Math]::Floor(($sw - 10) / 2)
    $res = Find-WbMatchingSettings -Query $Query -MaxResults 40

    if ($res.Total -eq 0) {
        $script:wbSearchBannerLbl.Text = "No matches for '$($res.Query)' across $($script:BcWorkbenchSettingsSchema.Count) settings  |  Try: shadow, rt, vram, nvidia, off, restart"
        $script:wbSearchEmptyLbl.Text = "No matching settings. Press Esc or click x to clear search."
    } elseif ($res.Capped) {
        $script:wbSearchBannerLbl.Text = "Showing top $($res.Matches.Count) of $($res.Total) matches for '$($res.Query)'  |  Add another word to narrow  |  Esc to clear"
    } else {
        $word = if ($res.Total -eq 1) { "match" } else { "matches" }
        $script:wbSearchBannerLbl.Text = "$($res.Total) $word for '$($res.Query)' (multi-word search across names, keys, env, defaults & impact)  |  Esc to clear"
    }

    $doUpdate = {
        $panel.SuspendLayout()
        try {
            if ($QueryChanged) {
                $panel.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
            }
            $prevSup = $script:wbState.SuppressUi
            $script:wbState.SuppressUi = $true
            try {
                $wantedKeys = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($def in $res.Matches) { [void]$wantedKeys.Add([string]$def.Key) }

                foreach ($oldRow in $script:wbSearchVisibleRows) {
                    if (-not $wantedKeys.Contains([string]$oldRow.Key) -and $oldRow.Panel.Visible) {
                        $oldRow.Panel.Visible = $false
                    }
                }

                $script:wbSearchEmptyLbl.Visible = ($res.Total -eq 0)
                $visList = New-Object System.Collections.Generic.List[object]
                $y = 40
                for ($i = 0; $i -lt $res.Matches.Count; $i++) {
                    $def = $res.Matches[$i]
                    $colIdx = $i % 2
                    $rx = 8 + ($colIdx * ($colW + 10))
                    $key = [string]$def.Key
                    if ($script:wbSearchRowPool.ContainsKey($key)) {
                        $rObj = $script:wbSearchRowPool[$key]
                        if ($rObj.Panel.Location.X -ne $rx -or $rObj.Panel.Location.Y -ne $y) {
                            $rObj.Panel.Location = New-Object System.Drawing.Point($rx, $y)
                        }
                        Sync-WbRowObject -Row $rObj -Meta $Meta -Eff $Eff -BaseFlat $BaseFlat
                        if (-not $rObj.Panel.Visible) { $rObj.Panel.Visible = $true }
                    } else {
                        $rObj = New-WbSettingRowObject -TabKey "__search" -Def $def -Rx $rx -Y $y -ColW $colW -Meta $Meta -Eff $Eff -BaseFlat $BaseFlat -ParentPanel $panel
                        $script:wbSearchRowPool[$key] = $rObj
                    }
                    $visList.Add($rObj)
                    if ($colIdx -eq 1 -or $i -eq ($res.Matches.Count - 1)) { $y += 48 }
                }
                $script:wbSearchVisibleRows = $visList.ToArray()
                $tabObj.Rows = $script:wbSearchVisibleRows
            } finally {
                $script:wbState.SuppressUi = $prevSup
            }
        } finally {
            $panel.ResumeLayout($true)
        }
    }

    if ($panel.IsHandleCreated -and (Test-BcWbCmd "Invoke-LockedRedraw")) {
        Invoke-LockedRedraw $panel $doUpdate
    } else {
        & $doUpdate
    }
    return $tabObj
}

function Build-WbTabPanel([string]$TabKey, $RowsDef, $Meta, $Eff, $BaseFlat) {
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Location = New-Object System.Drawing.Point(0, 94)
    $panel.Size = New-Object System.Drawing.Size(806, 298)
    $panel.BackColor = $colCard
    $panel.AutoScroll = $true
    $panel.HorizontalScroll.Enabled = $false; $panel.HorizontalScroll.Visible = $false
    $panel.Visible = $false
    Set-DoubleBuffered $panel
    $panel.Add_MouseWheel($script:wbSettingsWheel)

    $sw = 768
    $y = 6
    $bannerObj = $null
    $aspButtons = $null
    $panel.SuspendLayout()

    if ($TabKey -in @("quick", "vendor", "boot")) {
        $nb = New-Object System.Windows.Forms.Panel
        $nb.Location = New-Object System.Drawing.Point(8, $y); $nb.Size = New-Object System.Drawing.Size($sw, 28)
        $nb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $nl = New-Object System.Windows.Forms.Label
        $nl.UseMnemonic = $false; $nl.AutoEllipsis = $true
        $nl.Font = $script:wbFontBanner
        $nl.Location = New-Object System.Drawing.Point(10, 5); $nl.Size = New-Object System.Drawing.Size(($sw - 20), 17)
        if ($TabKey -eq "vendor") {
            $nb.BackColor = $colBtnBlue; $nl.ForeColor = $colAccent
            $nl.Text = "Hardware / Vendor Opt-In Flags: hover each row for GPU/VRAM/CPU impact. Non-matching vendor flags are still exportable for other PCs."
        } elseif ($TabKey -eq "boot") {
            $nb.BackColor = $colCard; $nl.ForeColor = $colMuted
            $nl.Text = "Advanced Boot Variables: optional real engine env flags passed only at launch (engine-switches.txt / user.env still take priority)."
        } else {
            $nb.BackColor = $colCard; $nl.ForeColor = $colMuted
        }
        $nb.Controls.Add($nl); $nb.Add_MouseWheel($script:wbSettingsWheel)
        $panel.Controls.Add($nb)
        $bannerObj = [PSCustomObject]@{ Panel = $nb; Label = $nl }
        if ($TabKey -eq "quick") { Update-WbQuickBanner $bannerObj $Meta }
        $y += 34
    }

    if ($TabKey -in @("quick", "display")) {
        $ab = New-Object System.Windows.Forms.Panel
        $ab.Location = New-Object System.Drawing.Point(8, $y); $ab.Size = New-Object System.Drawing.Size($sw, 26)
        $ab.BackColor = $colBg; $ab.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        $al = New-Object System.Windows.Forms.Label
        $al.UseMnemonic = $false; $al.Text = "Resolution Aspect Filter (26 modes):"
        $al.Font = $script:wbFontBanner; $al.ForeColor = $colMuted
        $al.Location = New-Object System.Drawing.Point(10, 5); $al.AutoSize = $true
        $ab.Controls.Add($al)
        $ax = 210
        $aspList = @()
        foreach ($asp in @("all", "16:9", "16:10", "21:9", "32:9", "4:3", "3:2")) {
            $apBtn = New-Object System.Windows.Forms.Button; $apBtn.UseMnemonic = $false
            $apBtn.Text = if ($asp -eq "all") { "All (26)" } else { $asp }
            $apBtn.Font = $script:wbFontAsp
            $apBtn.Tag = $asp; $apBtn.Location = New-Object System.Drawing.Point($ax, 3)
            $apBtn.Size = New-Object System.Drawing.Size($(if ($asp -eq "all") { 62 } else { 52 }), 19)
            $apBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $apBtn.Cursor = [System.Windows.Forms.Cursors]::Hand
            $apBtn.Add_Click({
                $script:wbAspectFilter = [string]$this.Tag
                foreach ($tk in @("quick", "display")) {
                    if ($script:wbTabCache.ContainsKey($tk)) {
                        Update-WbAspectBarButtons $script:wbTabCache[$tk].AspButtons
                    }
                }
                if ($script:wbRowsByKey.ContainsKey("resolution")) {
                    $mNow = Get-WbActiveMeta
                    $eNow = Get-WbEffectiveValues $mNow
                    $bNow = if ($mNow.Kind -eq "unlocked") { $eNow } else { Get-FlatPresetDefaultMap $mNow.BaseId }
                    foreach ($rObj in $script:wbRowsByKey["resolution"]) {
                        Sync-WbRowObject -Row $rObj -Meta $mNow -Eff $eNow -BaseFlat $bNow -ForceResItems $true
                    }
                }
            })
            $ab.Controls.Add($apBtn)
            $aspList += [PSCustomObject]@{ Asp = $asp; Btn = $apBtn }
            $ax += $(if ($asp -eq "all") { 66 } else { 56 })
        }
        Update-WbAspectBarButtons $aspList
        $aspButtons = $aspList
        $ab.Add_MouseWheel($script:wbSettingsWheel)
        $panel.Controls.Add($ab)
        $y += 32
    }

    $rowObjects = New-Object System.Collections.Generic.List[object]
    if (-not $RowsDef -or $RowsDef.Count -eq 0) {
        $em = New-Object System.Windows.Forms.Label
        $em.UseMnemonic = $false; $em.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $em.Text = if ($TabKey -eq "__modified") { "Unchanged - matches base preset 100%!" } else { "No matching settings." }
        $em.Font = $fontSmall; $em.ForeColor = $script:colWbSubtle
        $em.Location = New-Object System.Drawing.Point(8, ($y + 24)); $em.Size = New-Object System.Drawing.Size($sw, 28)
        $panel.Controls.Add($em)
    } else {
        $colW = [int][Math]::Floor(($sw - 10) / 2)
        for ($i = 0; $i -lt $RowsDef.Count; $i++) {
            $def = $RowsDef[$i]
            $colIdx = $i % 2
            $rx = 8 + ($colIdx * ($colW + 10))
            $rowObj = New-WbSettingRowObject -TabKey $TabKey -Def $def -Rx $rx -Y $y -ColW $colW -Meta $Meta -Eff $Eff -BaseFlat $BaseFlat -ParentPanel $panel
            $rowObjects.Add($rowObj)
            if ($colIdx -eq 1 -or $i -eq ($RowsDef.Count - 1)) { $y += 48 }
        }
    }

    $panel.ResumeLayout($true)
    $script:wbRightPane.Controls.Add($panel)

    return [PSCustomObject]@{
        TabKey     = $TabKey
        Panel      = $panel
        Banner     = $bannerObj
        AspButtons = $aspButtons
        Rows       = $rowObjects.ToArray()
        Dirty      = $false
        Sig        = ""
    }
}

function Apply-WbSettingValue([string]$Key, [string]$Value) {
    $m = Get-WbActiveMeta
    if ($m.Kind -eq "unlocked") {
        Set-InGameControlValue -Key $Key -Value $Value
        [void](Save-InGameSettingsFromControls -SwitchToInGamePreset -SilentError)
        $mNow = Get-WbActiveMeta
        $eNow = Get-WbEffectiveValues $mNow
        if ($script:wbRowsByKey.ContainsKey($Key)) {
            foreach ($rObj in $script:wbRowsByKey[$Key]) {
                Sync-WbRowObject -Row $rObj -Meta $mNow -Eff $eNow -BaseFlat $eNow
            }
        }
        Update-WbHeaderChrome $mNow
        if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
        $fl = Get-WbFooterLaunchLine
        if ($lblFooterStatus -and $fl) { $lblFooterStatus.Text = $fl }
        return
    }
    $baseFlat = Get-FlatPresetDefaultMap $m.BaseId
    $baseVal = if ($baseFlat.ContainsKey($Key)) { [string]$baseFlat[$Key] } else { "default" }
    $ov = [ordered]@{}
    foreach ($ek in $m.Overrides.Keys) { $ov[$ek] = $m.Overrides[$ek] }
    if ($baseVal.Equals($Value, [System.StringComparison]::OrdinalIgnoreCase)) {
        if ($ov.Contains($Key)) { $ov.Remove($Key) }
    } else {
        $ov[$Key] = $Value
    }
    if ($m.Kind -eq "custom") {
        [void](Update-CustomPresetOverrides -RootDir $rootDir -PresetId $m.Id -Overrides $ov)
        Refresh-WbCustomList
        $mNow = Get-WbActiveMeta
        $eNow = Get-WbEffectiveValues $mNow
        $bNow = Get-FlatPresetDefaultMap $mNow.BaseId
        if ($script:wbRowsByKey.ContainsKey($Key)) {
            foreach ($rObj in $script:wbRowsByKey[$Key]) {
                Sync-WbRowObject -Row $rObj -Meta $mNow -Eff $eNow -BaseFlat $bNow
            }
        }
        if ($script:wbCardPool -and $script:wbCardPool.ContainsKey($mNow.Id)) {
            $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
            Update-WbCardEntry -Entry $script:wbCardPool[$mNow.Id] -IsSelected $true -GpuGb $gpuGb -RefreshVram $true
        }
        Update-WbHeaderChrome $mNow
        if ($script:wbState.Category -eq "modified" -or -not [string]::IsNullOrWhiteSpace([string]$script:wbState.Search)) {
            Render-WbInspector
        }
        if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
        $fl = Get-WbFooterLaunchLine
        if ($lblFooterStatus -and $fl) { $lblFooterStatus.Text = $fl }
        return
    }
    # Editing a Standard Preset auto-prompts to fork into a new Custom Preset ("<Base Name> - new(1)")!
    if (-not $script:wbSkipAutoPrompt -and -not $baseVal.Equals($Value, [System.StringComparison]::OrdinalIgnoreCase)) {
        $defName = Get-NextCustomPresetName -RootDir $rootDir -BaseName $m.Name
        $diffPreview = @([PSCustomObject]@{ Key = $Key; BaseValue = $baseVal; Value = $Value })
        $pickedName = Prompt-WbTextDialog `
            -Title "Save as New Custom Preset" `
            -Prompt "Standard '$($m.Name)' stays unchanged. Name your new custom preset:" `
            -DefaultText $defName `
            -DiffItems $diffPreview `
            -OkText "Create Custom Preset"
        if (-not $pickedName) {
            # Cancelled -> revert ONLY this row cleanly without rebuilding the pane!
            $eNow = Get-WbEffectiveValues $m
            if ($script:wbRowsByKey.ContainsKey($Key)) {
                foreach ($rObj in $script:wbRowsByKey[$Key]) {
                    Sync-WbRowObject -Row $rObj -Meta $m -Eff $eNow -BaseFlat $baseFlat
                }
            }
            return
        }
        $created = New-CustomPreset -RootDir $rootDir -Name $pickedName -BasePreset $m.Id -Overrides $ov
        if ($created.Ok) {
            if ($script:wbState.Drafts.ContainsKey($m.Id)) {
                $script:wbState.Drafts.Remove($m.Id)
                Save-WbDraftsToPrefs
            }
            Refresh-WbCustomList
            Select-WbPreset -ItemId $created.Preset.id
        } else {
            [System.Windows.Forms.MessageBox]::Show($form, $created.Error, "Create Custom Preset", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            $eNow = Get-WbEffectiveValues $m
            if ($script:wbRowsByKey.ContainsKey($Key)) {
                foreach ($rObj in $script:wbRowsByKey[$Key]) {
                    Sync-WbRowObject -Row $rObj -Meta $m -Eff $eNow -BaseFlat $baseFlat
                }
            }
        }
        return
    }
    if ($ov.Count -gt 0) { $script:wbState.Drafts[$m.Id] = $ov }
    else { if ($script:wbState.Drafts.ContainsKey($m.Id)) { $script:wbState.Drafts.Remove($m.Id) } }
    Save-WbDraftsToPrefs
    Save-Prefs $m.Id $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    $mNow = Get-WbActiveMeta
    $eNow = Get-WbEffectiveValues $mNow
    if ($script:wbRowsByKey.ContainsKey($Key)) {
        foreach ($rObj in $script:wbRowsByKey[$Key]) {
            Sync-WbRowObject -Row $rObj -Meta $mNow -Eff $eNow -BaseFlat $baseFlat
        }
    }
    if ($script:wbCardPool -and $script:wbCardPool.ContainsKey($mNow.Id)) {
        $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
        Update-WbCardEntry -Entry $script:wbCardPool[$mNow.Id] -IsSelected $true -GpuGb $gpuGb -RefreshVram $true
    }
    Update-WbHeaderChrome $mNow
    if ($script:wbState.Category -eq "modified" -or -not [string]::IsNullOrWhiteSpace([string]$script:wbState.Search)) {
        Render-WbInspector
    }
    if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
    $fl = Get-WbFooterLaunchLine
    if ($lblFooterStatus -and $fl) { $lblFooterStatus.Text = $fl }
}

function Select-WbPreset([string]$ItemId) {
    $prevId = $script:wbState.ActiveItemId
    $script:wbState.ActiveItemId = $ItemId
    $m = Get-WbActiveMeta
    $baseIdForPrefs = if ($m.Kind -eq "unlocked") { "ingame" } else { $m.BaseId }
    $script:selectedPreset = $baseIdForPrefs
    if ($script:prefs) {
        if ($script:prefs.PSObject.Properties['activeCustomPresetId']) {
            $script:prefs.activeCustomPresetId = if ($m.Kind -eq "custom") { $m.Id } else { "" }
        } else {
            $script:prefs | Add-Member -NotePropertyName "activeCustomPresetId" -NotePropertyValue $(if ($m.Kind -eq "custom") { $m.Id } else { "" }) -Force
        }
    }
    Save-Prefs $baseIdForPrefs $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    if (Test-BcWbCmd "Sync-BcEasyPresetSelection") {
        Sync-BcEasyPresetSelection $baseIdForPrefs
    }
    $sigNow = Get-WbCardListSignature
    if ($script:wbCardPool -and $script:wbCardListSig -eq $sigNow) {
        $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
        if ($prevId -and $prevId -ne $ItemId -and $script:wbCardPool.ContainsKey($prevId)) {
            Update-WbCardEntry -Entry $script:wbCardPool[$prevId] -IsSelected $false -GpuGb $gpuGb -RefreshVram $false
        }
        if ($script:wbCardPool.ContainsKey($ItemId)) {
            Update-WbCardEntry -Entry $script:wbCardPool[$ItemId] -IsSelected $true -GpuGb $gpuGb -RefreshVram $false
            $script:wbSelectedCard = $script:wbCardPool[$ItemId].Card
            if ($script:wbLastScrolledItemId -ne $ItemId -and $script:wbListScroll.IsHandleCreated) {
                $script:wbLastScrolledItemId = $ItemId
                try { $script:wbListScroll.ScrollControlIntoView($script:wbSelectedCard) } catch {}
            }
        }
        $prevSup = $script:wbState.SuppressUi
        $script:wbState.SuppressUi = $true
        try { Render-WbInspector } finally { $script:wbState.SuppressUi = $prevSup }
        if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
        $fl = Get-WbFooterLaunchLine
        if ($lblFooterStatus -and $fl) { $lblFooterStatus.Text = $fl }
        return
    }
    Render-WbAll
}

function Render-WbPresetList {
    if (-not $script:wbListScroll) { return }
    $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
    $sigNow = Get-WbCardListSignature

    if ($script:wbCardPool -and $script:wbCardListSig -eq $sigNow) {
        $script:wbSelectedCard = $null
        foreach ($idKey in $script:wbCardPool.Keys) {
            $isSel = ($script:wbState.ActiveItemId -eq $idKey)
            Update-WbCardEntry -Entry $script:wbCardPool[$idKey] -IsSelected $isSel -GpuGb $gpuGb -RefreshVram $true
            if ($isSel) { $script:wbSelectedCard = $script:wbCardPool[$idKey].Card }
        }
        $totalCnt = @(Get-WbVisibleStandardPresetMeta).Count + @($script:wbState.CustomList).Count + 1
        $script:wbListCountLbl.Text = "$totalCnt presets"
        if ($null -ne $script:wbSelectedCard -and $script:wbLastScrolledItemId -ne $script:wbState.ActiveItemId -and $script:wbListScroll.IsHandleCreated) {
            $script:wbLastScrolledItemId = $script:wbState.ActiveItemId
            try { $script:wbListScroll.ScrollControlIntoView($script:wbSelectedCard) } catch {}
        }
        return
    }

    $script:wbListScroll.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
    $script:wbListScroll.SuspendLayout()
    try {
        Dispose-WbChildControls $script:wbListScroll
        $script:wbCardPool = @{}
        $script:wbListY = 6
        $script:wbSelectedCard = $null
        $sbW = [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
        $cw = [Math]::Max(280, ($script:wbListScroll.ClientSize.Width - $sbW - 10))
        if ($script:wbListScroll.ClientSize.Width -le 0) { $cw = 342 }

        $addGroup = {
            param([string]$Txt, [string]$Cnt)
            $gh = New-Object System.Windows.Forms.Label
            $gh.UseMnemonic = $false; $gh.Text = "$Txt ($Cnt)"
            $gh.Font = $script:wbFontGroup
            $gh.ForeColor = $script:colWbSubtle; $gh.Location = New-Object System.Drawing.Point(8, $script:wbListY)
            $gh.Size = New-Object System.Drawing.Size(($cw - 4), 16)
            $gh.Add_MouseWheel($script:wbListWheel)
            $script:wbListScroll.Controls.Add($gh)
            $script:wbListY += 18
        }

        $addCard = {
            param([string]$ItemId, [string]$Title, [string]$Sub, [string]$PillText, $PillColor, [string]$BaseKind)
            $card = New-Object System.Windows.Forms.Panel
            $card.Location = New-Object System.Drawing.Point(6, $script:wbListY)
            $card.Size = New-Object System.Drawing.Size($cw, 45)
            $card.BackColor = $colCard
            $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
            $card.Cursor = [System.Windows.Forms.Cursors]::Hand
            $card.Tag = $ItemId
            Set-DoubleBuffered $card
            $card.Add_MouseWheel($script:wbListWheel)

            $bar = New-Object System.Windows.Forms.Panel
            $bar.Location = New-Object System.Drawing.Point(0, 0)
            $bar.Size = New-Object System.Drawing.Size(3, 45)
            $bar.BackColor = $colAccent; $bar.Visible = $false
            $bar.Tag = $ItemId
            $card.Controls.Add($bar)

            $pw = [Math]::Max(58, [Math]::Min(88, ($PillText.Length * 7 + 12)))
            $lt = New-Object System.Windows.Forms.Label
            $lt.UseMnemonic = $false; $lt.AutoEllipsis = $true; $lt.Text = $Title
            $lt.Font = $script:wbFontCardTit
            $lt.ForeColor = $colText
            $lt.Location = New-Object System.Drawing.Point(9, 4)
            $lt.Size = New-Object System.Drawing.Size(($cw - $pw - 18), 18)
            $lt.Tag = $ItemId; $lt.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lt.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($lt)

            $lp = New-Object System.Windows.Forms.Label
            $lp.UseMnemonic = $false; $lp.Text = $PillText; $lp.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $lp.Font = $script:wbFontPill
            $lp.ForeColor = $PillColor
            $lp.BackColor = $script:colWbPillBg
            $lp.Location = New-Object System.Drawing.Point(($cw - $pw - 6), 5)
            $lp.Size = New-Object System.Drawing.Size($pw, 16)
            $lp.Tag = $ItemId; $lp.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lp.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($lp)

            $lv = New-Object System.Windows.Forms.Label
            $lv.UseMnemonic = $false; $lv.Text = "-- GB"
            $lv.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
            $lv.Font = $script:wbFontVram
            $lv.ForeColor = $colMuted
            $lv.Location = New-Object System.Drawing.Point(($cw - 74), 24)
            $lv.Size = New-Object System.Drawing.Size(68, 16)
            $lv.Tag = $ItemId; $lv.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lv.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($lv)

            $ls = New-Object System.Windows.Forms.Label
            $ls.UseMnemonic = $false; $ls.AutoEllipsis = $true; $ls.Text = $Sub
            $ls.Font = $script:wbFontCardSub
            $ls.ForeColor = $colMuted
            $ls.Location = New-Object System.Drawing.Point(9, 24)
            $ls.Size = New-Object System.Drawing.Size(($cw - 84), 16)
            $ls.Tag = $ItemId; $ls.Cursor = [System.Windows.Forms.Cursors]::Hand
            $ls.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($ls)

            $onPick = { Select-WbPreset -ItemId ([string]$this.Tag) }
            $card.Add_Click($onPick)
            foreach ($ch in $card.Controls) { $ch.Add_Click($onPick) }

            $entry = [PSCustomObject]@{
                ItemId         = $ItemId
                BaseKind       = $BaseKind
                DefaultPill    = $PillText
                DefaultPillCol = $PillColor
                DefaultSub     = $Sub
                CardWidth      = $cw
                Card           = $card
                Bar            = $bar
                Title          = $lt
                Pill           = $lp
                Vram           = $lv
                Sub            = $ls
                HasVram        = $false
            }
            Update-WbCardEntry -Entry $entry -IsSelected ($script:wbState.ActiveItemId -eq $ItemId) -GpuGb $gpuGb -RefreshVram $true
            $script:wbCardPool[$ItemId] = $entry
            $script:wbListScroll.Controls.Add($card)
            if ($script:wbState.ActiveItemId -eq $ItemId) { $script:wbSelectedCard = $card }
            $script:wbListY += 50
        }

        $visStd = @(Get-WbVisibleStandardPresetMeta)
        & $addGroup "STANDARD PRESETS" $visStd.Count
        foreach ($sm in $visStd) {
            & $addCard $sm.Id $sm.Title $sm.Sub "DEFAULT" $colOkFg "default"
        }

        $script:wbListY += 4
        & $addGroup "CUSTOM PRESETS" @($script:wbState.CustomList).Count
        if (@($script:wbState.CustomList).Count -eq 0) {
            $em = New-Object System.Windows.Forms.Label
            $em.UseMnemonic = $false; $em.Text = "Edit any Standard preset to auto-create '<Name> - new(1)'"
            $em.Font = $script:wbFontCardSubItalic
            $em.ForeColor = $script:colWbSubtle; $em.Location = New-Object System.Drawing.Point(10, $script:wbListY)
            $em.Size = New-Object System.Drawing.Size(($cw - 12), 28)
            $script:wbListScroll.Controls.Add($em)
            $script:wbListY += 30
        } else {
            foreach ($cp in @($script:wbState.CustomList)) {
                $bm = Get-WbStdMeta $cp.basePreset
                $ovH = ConvertTo-CleanOverrideHashtable $cp.overrides
                $subC = "Base: $($bm.Title) - $($ovH.Count) tweak$(if ($ovH.Count -eq 1) { '' } else { 's' })"
                & $addCard $cp.id $cp.name $subC "CUSTOM" $colAccent2 "custom"
            }
        }

        $script:wbListY += 4
        & $addGroup "MANUAL MODE" "1"
        & $addCard "ingame" "In-Game F10 (Unlocked)" "Hands off - settings.ini persists" "UNLOCKED" $colMuted "unlocked"

        $script:wbCardListSig = $sigNow
        $totalCnt = $visStd.Count + @($script:wbState.CustomList).Count + 1
        $script:wbListCountLbl.Text = "$totalCnt presets"
    } finally {
        $script:wbListScroll.ResumeLayout($true)
        $script:wbListScroll.PerformLayout()
    }
    if ($null -ne $script:wbSelectedCard -and $script:wbListScroll.IsHandleCreated) {
        $script:wbLastScrolledItemId = $script:wbState.ActiveItemId
        try { $script:wbListScroll.ScrollControlIntoView($script:wbSelectedCard) } catch {}
    }
}

function Render-WbInspector {
    param([switch]$SearchOnly)
    if (-not $script:wbRightPane -or -not $script:wbTabCache) { return }
    $q = ([string]$script:wbState.Search).Trim().ToLowerInvariant()
    $targetKey = if ($q) { "__search" } elseif ($script:wbState.Category -eq "modified") { "__modified" } else { [string]$script:wbState.Category }

    if ($SearchOnly -and $script:wbPresetCtxCache) {
        $m = $script:wbPresetCtxCache.Meta
        $eff = $script:wbPresetCtxCache.Eff
        $baseFlat = $script:wbPresetCtxCache.BaseFlat
        $presetSig = $script:wbPresetCtxCache.PresetSig
    } else {
        $m = Get-WbActiveMeta
        $eff = Get-WbEffectiveValues $m
        $baseFlat = if ($m.Kind -eq "unlocked") { $eff } else { Get-FlatPresetDefaultMap $m.BaseId }
        $presetSig = "$($m.Id)|$($m.BaseId)|$(Get-WbOverrideSig $m.Overrides)|$($m.DiffCount)"
        $script:wbPresetCtxCache = [PSCustomObject]@{ Meta = $m; Eff = $eff; BaseFlat = $baseFlat; PresetSig = $presetSig }
        Update-WbHeaderChrome $m
    }

    $ctxSig = if ($targetKey -eq "__search") { "$presetSig|q:$q" } else { $presetSig }

    # Mark cached static tabs dirty when the active preset context changed
    if ($script:wbLastPresetSig -ne $presetSig) {
        $script:wbLastPresetSig = $presetSig
        foreach ($tk in @($script:wbTabCache.Keys)) {
            if ($tk -notin @("__modified", "__search")) {
                $script:wbTabCache[$tk].Dirty = $true
            }
        }
    }

    $tabObj = $null
    if ($targetKey -eq "__search") {
        $prevSearchSig = if ($script:wbTabCache.ContainsKey("__search")) { $script:wbTabCache["__search"].Sig } else { "" }
        if ($prevSearchSig -ne $ctxSig) {
            $queryChanged = ($script:wbLastSearchQuery -ne $q)
            $script:wbLastSearchQuery = $q
            $tabObj = Update-WbSearchPanel -Query $q -Meta $m -Eff $eff -BaseFlat $baseFlat -QueryChanged $queryChanged
            $tabObj.Sig = $ctxSig
        } else {
            $tabObj = $script:wbTabCache["__search"]
        }
    } elseif ($targetKey -eq "__modified") {
        $needRebuild = (-not $script:wbTabCache.ContainsKey($targetKey)) -or ($script:wbTabCache[$targetKey].Sig -ne $ctxSig)
        if ($needRebuild) {
            if ($script:wbTabCache.ContainsKey($targetKey)) {
                $oldDyn = $script:wbTabCache[$targetKey].Panel
                $script:wbRightPane.Controls.Remove($oldDyn)
                Dispose-WbChildControls $oldDyn
                try { $oldDyn.Dispose() } catch {}
                $script:wbTabCache.Remove($targetKey)
            }
            $rowsDef = @($script:BcWorkbenchSettingsSchema | Where-Object { $m.Overrides.Contains($_.Key) })
            $tabObj = Build-WbTabPanel -TabKey $targetKey -RowsDef $rowsDef -Meta $m -Eff $eff -BaseFlat $baseFlat
            $tabObj.Sig = $ctxSig
            $script:wbTabCache[$targetKey] = $tabObj
        } else {
            $tabObj = $script:wbTabCache[$targetKey]
        }
    } elseif (-not $script:wbTabCache.ContainsKey($targetKey)) {
        $rowsDef = @($script:BcWorkbenchSettingsSchema | Where-Object {
            if ($targetKey -eq "quick") { return [bool]$_.Quick }
            return ($_.Cat -eq $targetKey)
        })
        $tabObj = Build-WbTabPanel -TabKey $targetKey -RowsDef $rowsDef -Meta $m -Eff $eff -BaseFlat $baseFlat
        $tabObj.Sig = $ctxSig
        $script:wbTabCache[$targetKey] = $tabObj
    } else {
        $tabObj = $script:wbTabCache[$targetKey]
        if ($tabObj.Dirty) {
            $prevSup = $script:wbState.SuppressUi
            $script:wbState.SuppressUi = $true
            try {
                if ($targetKey -eq "quick") { Update-WbQuickBanner $tabObj.Banner $m }
                if ($tabObj.AspButtons) { Update-WbAspectBarButtons $tabObj.AspButtons }
                foreach ($rObj in $tabObj.Rows) {
                    Sync-WbRowObject -Row $rObj -Meta $m -Eff $eff -BaseFlat $baseFlat
                }
            } finally {
                $script:wbState.SuppressUi = $prevSup
            }
            $tabObj.Dirty = $false
            $tabObj.Sig = $ctxSig
        }
    }

    if ($script:wbActiveTabKey -ne $targetKey) {
        if ($script:wbActiveTabKey -and $script:wbTabCache.ContainsKey($script:wbActiveTabKey)) {
            $script:wbTabCache[$script:wbActiveTabKey].Panel.Visible = $false
        }
        $tabObj.Panel.Visible = $true
        $script:wbActiveTabKey = $targetKey
    } elseif (-not $tabObj.Panel.Visible) {
        $tabObj.Panel.Visible = $true
    }
    $script:wbSettingsScroll = $tabObj.Panel

    if ($script:wbImpactText) {
        if ($tabObj.Rows -and $tabObj.Rows.Count -gt 0 -and [string]::IsNullOrEmpty($script:wbLastHoverKey)) {
            $script:wbImpactText.Text = "Hover or focus any option to inspect CPU / GPU / VRAM / RAM impact."
        }
    }
}

function Render-WbAll {
    if (-not $script:wbState.Initialized) { return }
    $prevSup = $script:wbState.SuppressUi
    $script:wbState.SuppressUi = $true
    try {
        Render-WbPresetList
        Render-WbInspector
    } finally {
        $script:wbState.SuppressUi = $prevSup
    }
    if (Test-BcWbCmd "Update-VramBudgetUi") { Update-VramBudgetUi }
    $fl = Get-WbFooterLaunchLine
    if ($lblFooterStatus -and $fl) { $lblFooterStatus.Text = $fl }
}

function Clear-LegacyV1GlobalOverrides {
    param([object]$PrefsObj)
    if (-not $PrefsObj) { return $false }
    $changed = $false
    if ($PrefsObj.PSObject.Properties['resolution'] -and [string]$PrefsObj.resolution -ne "default") { $PrefsObj.resolution = "default"; $changed = $true }
    if ($PrefsObj.PSObject.Properties['keptMipsMb'] -and [string]$PrefsObj.keptMipsMb -ne "auto") { $PrefsObj.keptMipsMb = "auto"; $changed = $true }
    if ($PrefsObj.PSObject.Properties['drawScale'] -and [int]$PrefsObj.drawScale -ne 100) { $PrefsObj.drawScale = 100; $changed = $true }
    if ($PrefsObj.PSObject.Properties['crowdDensity'] -and [int]$PrefsObj.crowdDensity -ne 100) { $PrefsObj.crowdDensity = 100; $changed = $true }
    if ($PrefsObj.PSObject.Properties['trafficDensity'] -and [int]$PrefsObj.trafficDensity -ne 100) { $PrefsObj.trafficDensity = 100; $changed = $true }
    if ($PrefsObj.PSObject.Properties['fov'] -and [int]$PrefsObj.fov -ne 0) { $PrefsObj.fov = 0; $changed = $true }
    if ($PrefsObj.PSObject.Properties['streamBudgetMb'] -and [int]$PrefsObj.streamBudgetMb -ne 0) { $PrefsObj.streamBudgetMb = 0; $changed = $true }
    return $changed
}

function Initialize-PresetWorkbenchV2 {
    if ($script:wbState.Initialized) { return }
    if ($null -eq $script:colWbSubtle) {
        $script:colWbSubtle = [System.Drawing.Color]::FromArgb(140, 120, 104) # #8C7868 Cinnamon Mist
        $script:colWbModRowBg = [System.Drawing.Color]::FromArgb(30, 23, 16)
        $script:colWbPillBg = [System.Drawing.Color]::FromArgb(20, 15, 13)
        $script:colWbCustomTit = [System.Drawing.Color]::FromArgb(255, 168, 200)
        $script:colWbCustomBannerBg = [System.Drawing.Color]::FromArgb(44, 21, 31)
        $script:colWbCustomBannerFg = [System.Drawing.Color]::FromArgb(255, 199, 218)
        $script:colWbImpactBg = [System.Drawing.Color]::FromArgb(20, 15, 13)
    }

    # Shared GDI+ fonts allocated ONCE (never per-row/per-render)
    $script:wbFontRow           = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Regular)
    $script:wbFontRowBold       = New-Object System.Drawing.Font("Segoe UI", 8.5, [System.Drawing.FontStyle]::Bold)
    $script:wbFontCap           = New-Object System.Drawing.Font("Segoe UI", 7.0, [System.Drawing.FontStyle]::Regular)
    $script:wbFontCombo         = New-Object System.Drawing.Font("Segoe UI", 8.0, [System.Drawing.FontStyle]::Regular)
    $script:wbFontRst           = New-Object System.Drawing.Font("Segoe UI", 9.0, [System.Drawing.FontStyle]::Bold)
    $script:wbFontGroup         = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Bold)
    $script:wbFontCardTit       = New-Object System.Drawing.Font("Segoe UI", 9.0, [System.Drawing.FontStyle]::Bold)
    $script:wbFontCardSub       = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Regular)
    $script:wbFontCardSubItalic = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Italic)
    $script:wbFontPill          = New-Object System.Drawing.Font("Segoe UI", 6.75, [System.Drawing.FontStyle]::Bold)
    $script:wbFontVram          = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Bold)
    $script:wbFontChip          = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Bold)
    $script:wbFontBanner        = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Regular)
    $script:wbFontAsp           = New-Object System.Drawing.Font("Segoe UI", 7.0, [System.Drawing.FontStyle]::Bold)
    $script:wbFontInspTitle     = New-Object System.Drawing.Font("Segoe UI", 12.0, [System.Drawing.FontStyle]::Bold)
    $script:wbFontImpactTag     = New-Object System.Drawing.Font("Segoe UI", 6.75, [System.Drawing.FontStyle]::Bold)
    $script:wbFontImpact        = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Regular)

    # Dedicated snappy native ToolTip (attached once per pooled control, zero fading/animation lag)
    $script:wbToolTip = New-Object System.Windows.Forms.ToolTip
    $script:wbToolTip.Active = $true
    $script:wbToolTip.ShowAlways = $true
    $script:wbToolTip.InitialDelay = 120
    $script:wbToolTip.ReshowDelay = 30
    $script:wbToolTip.AutoPopDelay = 18000
    $script:wbToolTip.UseFading = $false
    $script:wbToolTip.UseAnimation = $false

    $script:wbImpactMap = New-Object 'System.Collections.Generic.Dictionary[System.Windows.Forms.Control, string]'
    $script:wbOnHoverEnter = {
        $txt = $null
        if ($script:wbImpactMap -and $script:wbImpactMap.TryGetValue($this, [ref]$txt) -and $script:wbImpactText) {
            if ($script:wbImpactText.Text -ne $txt) { $script:wbImpactText.Text = $txt }
        }
    }
    $script:wbTabCache = @{}
    $script:wbRowsByKey = @{}
    $script:wbCardPool = $null
    $script:wbCardListSig = ""
    $script:wbVramCardCache = @{}
    $script:wbActiveTabKey = ""
    $script:wbLastPresetSig = ""
    $script:wbLastSearchQuery = ""
    $script:wbPresetCtxCache = $null
    $script:wbSearchRowPool = @{}
    $script:wbSearchVisibleRows = @()
    $script:wbLastScrolledItemId = ""
    $script:wbLastHoverKey = ""

    if ($form) {
        $form.Add_FormClosed({
            if ($script:wbSearchTimer) { try { $script:wbSearchTimer.Stop(); $script:wbSearchTimer.Dispose() } catch {}; $script:wbSearchTimer = $null }
            if ($script:wbToolTip) { try { $script:wbToolTip.Dispose() } catch {}; $script:wbToolTip = $null }
            foreach ($fObj in @(
                $script:wbFontRow, $script:wbFontRowBold, $script:wbFontCap, $script:wbFontCombo, $script:wbFontRst,
                $script:wbFontGroup, $script:wbFontCardTit, $script:wbFontCardSub, $script:wbFontCardSubItalic,
                $script:wbFontPill, $script:wbFontVram, $script:wbFontChip, $script:wbFontBanner, $script:wbFontAsp,
                $script:wbFontInspTitle, $script:wbFontImpactTag, $script:wbFontImpact
            )) {
                if ($fObj) { try { $fObj.Dispose() } catch {} }
            }
        })
    }

    Load-WbDraftsFromPrefs
    Refresh-WbCustomList

    $wantCustom = if ($script:prefs -and $script:prefs.PSObject.Properties['activeCustomPresetId']) { [string]$script:prefs.activeCustomPresetId } else { "" }
    $foundC = $false
    if ($wantCustom) {
        foreach ($cp in @($script:wbState.CustomList)) {
            if ($cp.id -eq $wantCustom) {
                $curPrefPreset = if ($script:selectedPreset) { [string]$script:selectedPreset } else { "" }
                $cpBase = if ($cp.PSObject.Properties['basePreset'] -and $cp.basePreset) { [string]$cp.basePreset } else { "" }
                if (-not $curPrefPreset -or $curPrefPreset -eq $cpBase) {
                    $script:wbState.ActiveItemId = $cp.id
                    $foundC = $true
                } else {
                    # Stale custom preset from an earlier choice (e.g. Easy Mode switched to ps5pro/seriesx)
                    $script:prefs.activeCustomPresetId = ""
                    if (Test-BcWbCmd "Save-Prefs") {
                        Save-Prefs $curPrefPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
                    }
                }
                break
            }
        }
    }
    if (-not $foundC) { $script:wbState.ActiveItemId = if ($script:selectedPreset) { $script:selectedPreset } else { "seriesx" } }

    # Left Pane: Preset Library (372 x 426)
    $script:wbLeftPane = New-Object System.Windows.Forms.Panel
    $script:wbLeftPane.Location = New-Object System.Drawing.Point(0, 4)
    $script:wbLeftPane.Size = New-Object System.Drawing.Size(372, 426)
    $script:wbLeftPane.BackColor = $colCard
    $script:wbLeftPane.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    Set-DoubleBuffered $script:wbLeftPane
    $tabPlay.Controls.Add($script:wbLeftPane)

    $lh = New-Object System.Windows.Forms.Panel
    $lh.Location = New-Object System.Drawing.Point(0, 0); $lh.Size = New-Object System.Drawing.Size(370, 28)
    $lh.BackColor = $script:colWbPillBg
    $script:wbLeftPane.Controls.Add($lh)
    $ltit = New-Object System.Windows.Forms.Label; $ltit.UseMnemonic = $false; $ltit.Text = "PRESETS"
    $ltit.Font = $fontSecTitle; $ltit.ForeColor = $colAccent; $ltit.Location = New-Object System.Drawing.Point(10, 6); $ltit.AutoSize = $true
    $lh.Controls.Add($ltit)
    $script:wbListCountLbl = New-Object System.Windows.Forms.Label; $script:wbListCountLbl.UseMnemonic = $false
    $script:wbListCountLbl.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
    $script:wbListCountLbl.Font = $fontSmall; $script:wbListCountLbl.ForeColor = $colMuted
    $script:wbListCountLbl.Location = New-Object System.Drawing.Point(220, 6); $script:wbListCountLbl.Size = New-Object System.Drawing.Size(140, 16)
    $lh.Controls.Add($script:wbListCountLbl)

    $script:wbListScroll = New-Object System.Windows.Forms.Panel
    $script:wbListScroll.Location = New-Object System.Drawing.Point(0, 28)
    $script:wbListScroll.Size = New-Object System.Drawing.Size(370, 358)
    $script:wbListScroll.BackColor = $colBg
    $script:wbListScroll.AutoScroll = $true
    $script:wbListScroll.HorizontalScroll.Enabled = $false; $script:wbListScroll.HorizontalScroll.Visible = $false
    Set-DoubleBuffered $script:wbListScroll
    $script:wbListWheel = {
        param($s, $e)
        try {
            $step = -([int]($e.Delta / 120) * 52)
            $maxV = [Math]::Max(0, $script:wbListScroll.VerticalScroll.Maximum - $script:wbListScroll.VerticalScroll.LargeChange + 1)
            $nextV = [Math]::Max(0, [Math]::Min($maxV, $script:wbListScroll.VerticalScroll.Value + $step))
            $script:wbListScroll.AutoScrollPosition = New-Object System.Drawing.Point(0, $nextV)
        } catch {}
    }
    $script:wbListScroll.Add_MouseWheel($script:wbListWheel)
    $script:wbLeftPane.Controls.Add($script:wbListScroll)

    $lf = New-Object System.Windows.Forms.Panel
    $lf.Location = New-Object System.Drawing.Point(0, 386); $lf.Size = New-Object System.Drawing.Size(370, 38)
    $lf.BackColor = $script:colWbPillBg
    $script:wbLeftPane.Controls.Add($lf)

    $bNew = New-Object System.Windows.Forms.Button; $bNew.Text = "+ New"; $bNew.Font = $fontCardTag
    $bNew.Location = New-Object System.Drawing.Point(8, 6); $bNew.Size = New-Object System.Drawing.Size(110, 26)
    $bNew.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bNew.FlatAppearance.BorderColor = $colAccent
    $bNew.BackColor = $colBtnBlue; $bNew.ForeColor = $colText; $bNew.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bNew.Add_Click({
        $m = Get-WbActiveMeta
        $bId = if ($m.Kind -eq "unlocked") { "seriess" } else { $m.BaseId }
        $baseTitle = (Get-WbStdMeta $bId).Title
        $defNm = Get-NextCustomPresetName -RootDir $rootDir -BaseName $baseTitle
        $diffs = Get-PresetDiffList -BasePresetId $bId -Overrides $m.Overrides
        $nm = Prompt-WbTextDialog -Title "New Custom Preset" -Prompt "Name for your new custom preset (based on $baseTitle):" -DefaultText $defNm -DiffItems $diffs -OkText "Create Custom Preset"
        if ($nm) {
            $res = New-CustomPreset -RootDir $rootDir -Name $nm -BasePreset $bId -Overrides $m.Overrides
            if ($res.Ok) { Refresh-WbCustomList; Select-WbPreset $res.Preset.id }
            else { [System.Windows.Forms.MessageBox]::Show($form, $res.Error, "Custom Preset", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null }
        }
    })
    $lf.Controls.Add($bNew)

    $bDup = New-Object System.Windows.Forms.Button; $bDup.Text = "Duplicate"; $bDup.Font = $fontCardTag
    $bDup.Location = New-Object System.Drawing.Point(126, 6); $bDup.Size = New-Object System.Drawing.Size(112, 26)
    $bDup.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bDup.FlatAppearance.BorderColor = $colBorder
    $bDup.BackColor = $colBtnSec; $bDup.ForeColor = $colText; $bDup.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bDup.Add_Click({
        $m = Get-WbActiveMeta
        $bId = if ($m.Kind -eq "unlocked") { "seriess" } else { $m.BaseId }
        $dupName = Get-NextCustomPresetName -RootDir $rootDir -BaseName $m.Name
        $res = New-CustomPreset -RootDir $rootDir -Name $dupName -BasePreset $bId -Overrides $m.Overrides
        if ($res.Ok) { Refresh-WbCustomList; Select-WbPreset $res.Preset.id }
        else { [System.Windows.Forms.MessageBox]::Show($form, $res.Error, "Duplicate Preset", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null }
    })
    $lf.Controls.Add($bDup)

    $bImp = New-Object System.Windows.Forms.Button; $bImp.Text = "Import..."; $bImp.Font = $fontCardTag
    $bImp.Location = New-Object System.Drawing.Point(246, 6); $bImp.Size = New-Object System.Drawing.Size(116, 26)
    $bImp.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bImp.FlatAppearance.BorderColor = $colAccent2
    $bImp.BackColor = [System.Drawing.Color]::FromArgb(62, 26, 40); $bImp.ForeColor = $colText; $bImp.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bImp.Add_Click({ Show-WbImportDialog })
    $lf.Controls.Add($bImp)

    # Right Pane: Full 8-Tab Profile Builder (808 x 426)
    $script:wbRightPane = New-Object System.Windows.Forms.Panel
    $script:wbRightPane.Location = New-Object System.Drawing.Point(384, 4)
    $script:wbRightPane.Size = New-Object System.Drawing.Size(808, 426)
    $script:wbRightPane.BackColor = $colCard
    $script:wbRightPane.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    Set-DoubleBuffered $script:wbRightPane
    $tabPlay.Controls.Add($script:wbRightPane)

    $rh = New-Object System.Windows.Forms.Panel
    $rh.Location = New-Object System.Drawing.Point(0, 0); $rh.Size = New-Object System.Drawing.Size(806, 58)
    $rh.BackColor = $script:colWbPillBg
    $script:wbRightPane.Controls.Add($rh)

    $script:wbInspTitle = New-Object System.Windows.Forms.Label; $script:wbInspTitle.UseMnemonic = $false
    $script:wbInspTitle.AutoEllipsis = $true
    $script:wbInspTitle.Font = $script:wbFontInspTitle
    $script:wbInspTitle.ForeColor = $colAccent
    $script:wbInspTitle.Location = New-Object System.Drawing.Point(14, 7); $script:wbInspTitle.Size = New-Object System.Drawing.Size(250, 24)
    $rh.Controls.Add($script:wbInspTitle)

    $script:wbInspBadge = New-Object System.Windows.Forms.Label; $script:wbInspBadge.UseMnemonic = $false
    $script:wbInspBadge.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $script:wbInspBadge.Font = $script:wbFontChip
    $script:wbInspBadge.BackColor = $colCard; $script:wbInspBadge.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:wbInspBadge.Location = New-Object System.Drawing.Point(268, 9); $script:wbInspBadge.Size = New-Object System.Drawing.Size(104, 20)
    $rh.Controls.Add($script:wbInspBadge)

    $script:wbInspExp = New-Object System.Windows.Forms.Label; $script:wbInspExp.UseMnemonic = $false
    $script:wbInspExp.Text = "EXPERIMENTAL"; $script:wbInspExp.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $script:wbInspExp.Font = $script:wbFontPill
    $script:wbInspExp.ForeColor = $colWarnFg; $script:wbInspExp.BackColor = $colWarnCard
    $script:wbInspExp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:wbInspExp.Location = New-Object System.Drawing.Point(378, 9); $script:wbInspExp.Size = New-Object System.Drawing.Size(86, 20)
    $script:wbInspExp.Visible = $false
    $rh.Controls.Add($script:wbInspExp)

    $script:wbBtnReset = New-Object System.Windows.Forms.Button; $script:wbBtnReset.Text = "Reset Default"; $script:wbBtnReset.Font = $fontCardTag
    $script:wbBtnReset.Location = New-Object System.Drawing.Point(478, 7); $script:wbBtnReset.Size = New-Object System.Drawing.Size(100, 24)
    $script:wbBtnReset.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnReset.FlatAppearance.BorderColor = $colBorder
    $script:wbBtnReset.BackColor = $colBtnSec; $script:wbBtnReset.ForeColor = $colText; $script:wbBtnReset.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnReset.Add_Click({
        $m = Get-WbActiveMeta
        if ($m.Kind -eq "custom") {
            [void](Update-CustomPresetOverrides -RootDir $rootDir -PresetId $m.Id -Overrides @{})
            Refresh-WbCustomList
        } elseif ($m.Kind -eq "standard" -and $script:wbState.Drafts.ContainsKey($m.Id)) {
            $script:wbState.Drafts.Remove($m.Id)
            Save-WbDraftsToPrefs
            Save-Prefs $m.Id $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
        }
        Render-WbAll
    })
    $rh.Controls.Add($script:wbBtnReset)

    $script:wbBtnSaveCustom = New-Object System.Windows.Forms.Button; $script:wbBtnSaveCustom.Text = "Save as Custom..."; $script:wbBtnSaveCustom.Font = $fontCardTag
    $script:wbBtnSaveCustom.Location = New-Object System.Drawing.Point(584, 7); $script:wbBtnSaveCustom.Size = New-Object System.Drawing.Size(128, 24)
    $script:wbBtnSaveCustom.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnSaveCustom.FlatAppearance.BorderSize = 0
    $script:wbBtnSaveCustom.BackColor = $colLaunch; $script:wbBtnSaveCustom.ForeColor = $colAccentFg; $script:wbBtnSaveCustom.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnSaveCustom.Add_Click({
        $m = Get-WbActiveMeta
        $diffs = Get-PresetDiffList -BasePresetId $m.BaseId -Overrides $m.Overrides
        $defNm = Get-NextCustomPresetName -RootDir $rootDir -BaseName $m.BaseName
        $nm = Prompt-WbTextDialog -Title "Save as Custom Preset" -Prompt "Save these tweaks as a reusable Custom Preset (leaves $($m.BaseName) unchanged):" -DefaultText $defNm -DiffItems $diffs -OkText "Create Custom Preset"
        if ($nm) {
            $res = New-CustomPreset -RootDir $rootDir -Name $nm -BasePreset $m.BaseId -Overrides $m.Overrides
            if ($res.Ok) {
                if ($m.Kind -eq "standard" -and $script:wbState.Drafts.ContainsKey($m.Id)) {
                    $script:wbState.Drafts.Remove($m.Id)
                    Save-WbDraftsToPrefs
                }
                Refresh-WbCustomList
                Select-WbPreset $res.Preset.id
            } else {
                [System.Windows.Forms.MessageBox]::Show($form, $res.Error, "Save Custom Preset", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            }
        }
    })
    $rh.Controls.Add($script:wbBtnSaveCustom)

    $script:wbBtnRename = New-Object System.Windows.Forms.Button; $script:wbBtnRename.Text = "Rename"; $script:wbBtnRename.Font = $fontCardTag
    $script:wbBtnRename.Location = New-Object System.Drawing.Point(584, 7); $script:wbBtnRename.Size = New-Object System.Drawing.Size(64, 24)
    $script:wbBtnRename.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnRename.FlatAppearance.BorderColor = $colBorder
    $script:wbBtnRename.BackColor = $colBtnSec; $script:wbBtnRename.ForeColor = $colText; $script:wbBtnRename.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnRename.Visible = $false
    $script:wbBtnRename.Add_Click({
        $m = Get-WbActiveMeta
        if ($m.Kind -ne "custom") { return }
        $nm = Prompt-WbTextDialog -Title "Rename Custom Preset" -Prompt "New name (based on $($m.BaseName)):" -DefaultText $m.Name -OkText "Rename"
        if ($nm) {
            $rn = Rename-CustomPreset -RootDir $rootDir -PresetId $m.Id -NewName $nm
            if ($rn.Ok) { Refresh-WbCustomList; Render-WbAll }
            else { [System.Windows.Forms.MessageBox]::Show($form, $rn.Error, "Rename", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null }
        }
    })
    $rh.Controls.Add($script:wbBtnRename)

    $script:wbBtnDelete = New-Object System.Windows.Forms.Button; $script:wbBtnDelete.Text = "Delete"; $script:wbBtnDelete.Font = $fontCardTag
    $script:wbBtnDelete.Location = New-Object System.Drawing.Point(652, 7); $script:wbBtnDelete.Size = New-Object System.Drawing.Size(60, 24)
    $script:wbBtnDelete.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnDelete.FlatAppearance.BorderColor = $colErrFg
    $script:wbBtnDelete.BackColor = $colErrCard; $script:wbBtnDelete.ForeColor = $colErrFg; $script:wbBtnDelete.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnDelete.Visible = $false
    $script:wbBtnDelete.Add_Click({
        $m = Get-WbActiveMeta
        if ($m.Kind -ne "custom") { return }
        $ans = [System.Windows.Forms.MessageBox]::Show($form, "Delete custom preset '$($m.Name)'?", "Delete Custom Preset", [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
        if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
            $rm = Remove-CustomPreset -RootDir $rootDir -PresetId $m.Id
            if ($rm.Ok) { Refresh-WbCustomList; Select-WbPreset $rm.BasePreset }
        }
    })
    $rh.Controls.Add($script:wbBtnDelete)

    $bExp = New-Object System.Windows.Forms.Button; $bExp.Text = "Export..."; $bExp.Font = $fontCardTag
    $bExp.Location = New-Object System.Drawing.Point(718, 7); $bExp.Size = New-Object System.Drawing.Size(78, 24)
    $bExp.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bExp.FlatAppearance.BorderColor = $colAccent
    $bExp.BackColor = $colBtnBlue; $bExp.ForeColor = $colText; $bExp.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bExp.Add_Click({ Show-WbExportDialog })
    $rh.Controls.Add($bExp)

    $script:wbInspLineage = New-Object System.Windows.Forms.Label; $script:wbInspLineage.UseMnemonic = $false
    $script:wbInspLineage.AutoEllipsis = $true; $script:wbInspLineage.Font = $fontSmall; $script:wbInspLineage.ForeColor = $colMuted
    $script:wbInspLineage.Location = New-Object System.Drawing.Point(14, 34); $script:wbInspLineage.Size = New-Object System.Drawing.Size(470, 18)
    $rh.Controls.Add($script:wbInspLineage)

    $script:wbBtnRetuneLog = New-Object System.Windows.Forms.Button; $script:wbBtnRetuneLog.UseMnemonic = $false
    $script:wbBtnRetuneLog.Text = "Re-tune Log"; $script:wbBtnRetuneLog.Font = $script:wbFontChip
    $script:wbBtnRetuneLog.Location = New-Object System.Drawing.Point(490, 33); $script:wbBtnRetuneLog.Size = New-Object System.Drawing.Size(98, 21)
    $script:wbBtnRetuneLog.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnRetuneLog.FlatAppearance.BorderColor = $colBorderHi
    $script:wbBtnRetuneLog.BackColor = $colBtnSec; $script:wbBtnRetuneLog.ForeColor = $colText; $script:wbBtnRetuneLog.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnRetuneLog.Add_Click({ [void](Invoke-WbRetuneFromLastRun) })
    $rh.Controls.Add($script:wbBtnRetuneLog)

    $script:wbBtnApplyRec = New-Object System.Windows.Forms.Button; $script:wbBtnApplyRec.UseMnemonic = $false
    $script:wbBtnApplyRec.Text = "Apply Recommended"; $script:wbBtnApplyRec.Font = $script:wbFontChip
    $script:wbBtnApplyRec.Location = New-Object System.Drawing.Point(594, 33); $script:wbBtnApplyRec.Size = New-Object System.Drawing.Size(134, 21)
    $script:wbBtnApplyRec.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnApplyRec.FlatAppearance.BorderColor = $colAccent
    $script:wbBtnApplyRec.BackColor = $colBtnBlue; $script:wbBtnApplyRec.ForeColor = $colText; $script:wbBtnApplyRec.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnApplyRec.Add_Click({ [void](Invoke-WbApplyRecommended) })
    if ($script:wbToolTip) {
        $script:wbToolTip.SetToolTip($script:wbBtnRetuneLog, "Check your latest play.log peak VRAM and FPS to suggest stepping up or down a preset.")
        $script:wbToolTip.SetToolTip($script:wbBtnApplyRec, "Apply unified GPU tier, VRAM headroom, display, and system-balanced overrides.")
    }
    $rh.Controls.Add($script:wbBtnApplyRec)

    $script:wbBtnUndoRec = New-Object System.Windows.Forms.Button; $script:wbBtnUndoRec.UseMnemonic = $false
    $script:wbBtnUndoRec.Text = "Undo"; $script:wbBtnUndoRec.Font = $script:wbFontChip
    $script:wbBtnUndoRec.Location = New-Object System.Drawing.Point(732, 33); $script:wbBtnUndoRec.Size = New-Object System.Drawing.Size(64, 21)
    $script:wbBtnUndoRec.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $script:wbBtnUndoRec.FlatAppearance.BorderColor = $colBorder
    $script:wbBtnUndoRec.BackColor = $colBtnSec; $script:wbBtnUndoRec.ForeColor = $script:colWbSubtle; $script:wbBtnUndoRec.Enabled = $false; $script:wbBtnUndoRec.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbBtnUndoRec.Add_Click({ [void](Invoke-WbUndoRecommended) })
    $rh.Controls.Add($script:wbBtnUndoRec)

    # Single crisp row: 8 Category Chips + Live Search Box (total width = 806px)
    $cbBar = New-Object System.Windows.Forms.Panel
    $cbBar.Location = New-Object System.Drawing.Point(0, 58); $cbBar.Size = New-Object System.Drawing.Size(806, 36)
    $cbBar.BackColor = $colCard
    $script:wbRightPane.Controls.Add($cbBar)

    $script:wbCatChips = @()
    $cx = 8
    foreach ($catDef in @(
        @{ Cat = "quick";    Text = "Quick";       W = 54 },
        @{ Cat = "display";  Text = "Display";     W = 60 },
        @{ Cat = "graphics"; Text = "Graphics";    W = 68 },
        @{ Cat = "world";    Text = "World & AI";  W = 78 },
        @{ Cat = "hud";      Text = "HUD & Audio"; W = 88 },
        @{ Cat = "vendor";   Text = "Vendor/HW";   W = 82 },
        @{ Cat = "boot";     Text = "Adv. Boot";   W = 74 },
        @{ Cat = "modified"; Text = "Diff (0)";    W = 62 }
    )) {
        $ch = New-Object System.Windows.Forms.Button; $ch.UseMnemonic = $false
        $ch.Text = $catDef.Text; $ch.Tag = $catDef.Cat
        $ch.Font = $script:wbFontChip
        $ch.Location = New-Object System.Drawing.Point($cx, 6); $ch.Size = New-Object System.Drawing.Size($catDef.W, 24)
        $ch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $ch.Cursor = [System.Windows.Forms.Cursors]::Hand
        $ch.Add_Click({
            if ($script:wbSearchTimer) { $script:wbSearchTimer.Stop() }
            $script:wbState.Category = [string]$this.Tag
            $script:wbState.Search = ""
            if ($script:wbSearchBox -and $script:wbSearchBox.Text -ne "") { $script:wbSearchBox.Text = "" }
            if ($script:wbSearchClearBtn) { $script:wbSearchClearBtn.Enabled = $false; $script:wbSearchClearBtn.ForeColor = $script:colWbSubtle }
            Render-WbInspector
        })
        $cbBar.Controls.Add($ch)
        $script:wbCatChips += [PSCustomObject]@{ Cat = $catDef.Cat; Btn = $ch }
        if ($catDef.Cat -eq "modified") { $script:wbChipModified = $ch }
        $cx += ($catDef.W + 4)
    }
    $script:wbSearchBox = New-Object System.Windows.Forms.TextBox
    $script:wbSearchBox.Location = New-Object System.Drawing.Point(($cx + 4), 7)
    $script:wbSearchBox.Size = New-Object System.Drawing.Size([Math]::Max(96, (774 - $cx - 6)), 22)
    $script:wbSearchBox.Font = $fontSmall; $script:wbSearchBox.BackColor = $colInputBg; $script:wbSearchBox.ForeColor = $colText
    $script:wbSearchBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle

    $script:wbSearchClearBtn = New-Object System.Windows.Forms.Button
    $script:wbSearchClearBtn.UseMnemonic = $false
    $script:wbSearchClearBtn.Text = "x"
    $script:wbSearchClearBtn.Font = $script:wbFontChip
    $script:wbSearchClearBtn.Location = New-Object System.Drawing.Point(774, 7)
    $script:wbSearchClearBtn.Size = New-Object System.Drawing.Size(24, 22)
    $script:wbSearchClearBtn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $script:wbSearchClearBtn.FlatAppearance.BorderColor = $colBorder
    $script:wbSearchClearBtn.BackColor = $colBtnSec
    $script:wbSearchClearBtn.ForeColor = $script:colWbSubtle
    $script:wbSearchClearBtn.Enabled = $false
    $script:wbSearchClearBtn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $script:wbSearchClearBtn.Add_Click({
        if ($script:wbSearchTimer) { $script:wbSearchTimer.Stop() }
        $script:wbSearchBox.Text = ""
        $script:wbState.Search = ""
        $this.Enabled = $false; $this.ForeColor = $script:colWbSubtle
        Render-WbInspector -SearchOnly
        [void]$script:wbSearchBox.Focus()
    })

    $script:wbSearchTimer = New-Object System.Windows.Forms.Timer
    $script:wbSearchTimer.Interval = 120
    $script:wbSearchTimer.Add_Tick({
        $script:wbSearchTimer.Stop()
        $script:wbState.Search = if ($script:wbSearchBox) { $script:wbSearchBox.Text } else { "" }
        Render-WbInspector -SearchOnly
    })

    $script:wbSearchBox.Add_TextChanged({
        $hasTxt = -not [string]::IsNullOrWhiteSpace($this.Text)
        if ($script:wbSearchClearBtn) {
            $script:wbSearchClearBtn.Enabled = $hasTxt
            $script:wbSearchClearBtn.ForeColor = if ($hasTxt) { $colAccent2 } else { $script:colWbSubtle }
        }
        if (-not $hasTxt) {
            if ($script:wbSearchTimer) { $script:wbSearchTimer.Stop() }
            if ($script:wbState.Search -ne "") {
                $script:wbState.Search = ""
                Render-WbInspector -SearchOnly
            }
            return
        }
        if ($script:wbSearchTimer) {
            $script:wbSearchTimer.Stop()
            $script:wbSearchTimer.Start()
        }
    })
    $script:wbSearchBox.Add_KeyDown({
        param($s, $e)
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $e.SuppressKeyPress = $true
            if ($script:wbSearchTimer) { $script:wbSearchTimer.Stop() }
            $this.Text = ""
            $script:wbState.Search = ""
            if ($script:wbSearchClearBtn) { $script:wbSearchClearBtn.Enabled = $false; $script:wbSearchClearBtn.ForeColor = $script:colWbSubtle }
            Render-WbInspector -SearchOnly
        } elseif ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter) {
            $e.SuppressKeyPress = $true
            if ($script:wbSearchTimer) { $script:wbSearchTimer.Stop() }
            $script:wbState.Search = $this.Text
            Render-WbInspector -SearchOnly
        }
    })
    $script:wbSearchBox.Add_HandleCreated({
        try {
            if ('BcNativeProbe' -as [type]) {
                $ptr = [System.Runtime.InteropServices.Marshal]::StringToHGlobalUni("Search settings...")
                try {
                    [void][BcNativeProbe]::SendMessage($this.Handle, 0x1501, [IntPtr]1, $ptr)
                } finally {
                    [System.Runtime.InteropServices.Marshal]::FreeHGlobal($ptr)
                }
            }
        } catch {}
    })
    $cbBar.Controls.Add($script:wbSearchBox)
    $cbBar.Controls.Add($script:wbSearchClearBtn)
    if ($script:wbToolTip) {
        $script:wbToolTip.SetToolTip($script:wbSearchBox, "Instant multi-word search across all $($script:BcWorkbenchSettingsSchema.Count) settings (names, keys, env vars, defaults & impact). Enter = now, Esc = clear.")
        $script:wbToolTip.SetToolTip($script:wbSearchClearBtn, "Clear search (Esc)")
    }

    # Shared mousewheel handler (scrolls whichever cached tab panel is currently active)
    $script:wbSettingsScroll = $null
    $script:wbSettingsWheel = {
        param($s, $e)
        try {
            if ($s -is [System.Windows.Forms.ComboBox] -and $s.DroppedDown) { return }
            $activeP = $script:wbSettingsScroll
            if (-not $activeP) { return }
            $step = -([int]($e.Delta / 120) * 48)
            $maxV = [Math]::Max(0, $activeP.VerticalScroll.Maximum - $activeP.VerticalScroll.LargeChange + 1)
            $nextV = [Math]::Max(0, [Math]::Min($maxV, $activeP.VerticalScroll.Value + $step))
            $activeP.AutoScrollPosition = New-Object System.Drawing.Point(0, $nextV)
        } catch {}
    }

    # Bottom 0-ms IMPACT readout bar inside Right Pane (Y=392, H=32 -> exact fit with 94+298=392, 392+32=424)
    $script:wbImpactBar = New-Object System.Windows.Forms.Panel
    $script:wbImpactBar.Location = New-Object System.Drawing.Point(0, 392)
    $script:wbImpactBar.Size = New-Object System.Drawing.Size(806, 32)
    $script:wbImpactBar.BackColor = $script:colWbImpactBg
    Set-DoubleBuffered $script:wbImpactBar
    $impRule = New-Object System.Windows.Forms.Panel
    $impRule.Location = New-Object System.Drawing.Point(0, 0)
    $impRule.Size = New-Object System.Drawing.Size(806, 1)
    $impRule.BackColor = $colBorder
    $script:wbImpactBar.Controls.Add($impRule)

    $impTag = New-Object System.Windows.Forms.Label
    $impTag.UseMnemonic = $false; $impTag.Text = "IMPACT"
    $impTag.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $impTag.Font = $script:wbFontImpactTag
    $impTag.ForeColor = $colAccent
    $impTag.BackColor = $colCardSel
    $impTag.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $impTag.Location = New-Object System.Drawing.Point(8, 8)
    $impTag.Size = New-Object System.Drawing.Size(50, 17)
    $script:wbImpactBar.Controls.Add($impTag)

    $script:wbImpactText = New-Object System.Windows.Forms.Label
    $script:wbImpactText.UseMnemonic = $false
    $script:wbImpactText.AutoEllipsis = $true
    $script:wbImpactText.Text = "Hover or focus any option to inspect CPU / GPU / VRAM / RAM impact."
    $script:wbImpactText.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $script:wbImpactText.Font = $script:wbFontImpact
    $script:wbImpactText.ForeColor = $colText
    $script:wbImpactText.BackColor = $script:colWbImpactBg
    $script:wbImpactText.Location = New-Object System.Drawing.Point(66, 2)
    $script:wbImpactText.Size = New-Object System.Drawing.Size(732, 28)
    $script:wbImpactBar.Controls.Add($script:wbImpactText)
    $script:wbRightPane.Controls.Add($script:wbImpactBar)

    # Compact existing Pipeline + Quick Options rows beneath the split workbench
    $pnlPipe.Location = New-Object System.Drawing.Point(0, 438)
    $pnlPipe.Size = New-Object System.Drawing.Size(1192, 68)
    foreach ($pmKey in $script:pipeMap.Keys) {
        $pmObj = $script:pipeMap[$pmKey]
        $pmObj.Panel.Location = New-Object System.Drawing.Point($pmObj.Panel.Location.X, 36)
        $pmObj.Panel.Size = New-Object System.Drawing.Size(568, 26)
        $pmObj.Radio.Location = New-Object System.Drawing.Point(10, 5)
        $pmObj.Title.Location = New-Object System.Drawing.Point(34, 4)
        $pmObj.Title.Size = New-Object System.Drawing.Size(260, 18)
        $pmObj.Desc.Visible = $false
    }
    $pnlOpts.Location = New-Object System.Drawing.Point(0, 512)
    $pnlOpts.Size = New-Object System.Drawing.Size(1192, 42)
    $chkOverlay.Location = New-Object System.Drawing.Point(14, 11)
    $chkHighPerf.Location = New-Object System.Drawing.Point(242, 11)
    $chkAutoMinPlay.Location = New-Object System.Drawing.Point(520, 11)
    $lblNvStatus.Visible = $false
    $btnPerfBoostsPlay.Location = New-Object System.Drawing.Point(816, 7); $btnPerfBoostsPlay.Size = New-Object System.Drawing.Size(232, 28)
    $btnAdvanced.Text = "Tools & System ->"
    $btnAdvanced.Location = New-Object System.Drawing.Point(1054, 7); $btnAdvanced.Size = New-Object System.Drawing.Size(128, 28)
    $btnDesktop.Visible = $false; $btnOpenRoot.Visible = $false

    if ($btnTabAdv) { $btnTabAdv.Text = "3. Tools & System" }
    if ($lblFooterProfile) { $lblFooterProfile.Text = "PLAYER (SAVES & KEYS)" }
    if ((Clear-LegacyV1GlobalOverrides -PrefsObj $script:prefs) -and (Test-BcWbCmd "Save-Prefs")) {
        Save-Prefs $script:selectedPreset $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    if ($pnlAdvBeh) {
        $pnlAdvBeh.Location = New-Object System.Drawing.Point(0, 12)
        $pnlAdvBeh.Size = New-Object System.Drawing.Size(584, 340)
    }
    if ($pnlAdvTools) {
        $pnlAdvTools.Location = New-Object System.Drawing.Point(604, 12)
        $pnlAdvTools.Size = New-Object System.Drawing.Size(588, 340)
    }

    $script:wbState.Initialized = $true
    Render-WbAll
}
