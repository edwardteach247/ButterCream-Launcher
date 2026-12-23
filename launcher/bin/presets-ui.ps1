# ButterCream Preset Workbench V2 (launcher\bin\presets-ui.ps1)
# Dot-sourced by launcher.ps1. Pure PowerShell 5.1 (.NET Framework 4.8), 7-bit ASCII.
# Master-detail Preset Library + Live Diff Inspector + Named Custom Presets + BC2/JSON Import/Export.

# Initialized lazily inside Initialize-PresetWorkbenchV2 so CLI mode never loads System.Drawing early.
$script:colWbSubtle = $null

$script:BcWorkbenchSettingsSchema = @(
    # Display & Upscaling
    @{ Key = "console";       Cat = "display"; Quick = $true;  Label = "Console Profile";   Hint = "Base title memory pools";        Opts = @("series-x", "series-s") },
    @{ Key = "resolution";    Cat = "display"; Quick = $true;  Label = "Output Resolution"; Hint = "Swapchain target";               Opts = @("default", "1280x720", "1600x900", "1920x1080", "2560x1440", "3440x1440", "3840x2160") },
    @{ Key = "upscaler";      Cat = "display"; Quick = $true;  Label = "Upscaler";          Hint = "Spatial / temporal upscaler";    Opts = @("default", "off", "dlss", "fsr", "xess", "dlss-rr", "dittosr") },
    @{ Key = "upscaler_mode"; Cat = "display"; Quick = $true;  Label = "Upscaler Mode";     Hint = "Internal render scale";          Opts = @("default", "native", "ultra quality", "quality", "balanced", "performance", "ultra performance") },
    @{ Key = "frame_rate";    Cat = "display"; Quick = $true;  Label = "Frame Rate Cap";    Hint = "FPS target / pacing";            Opts = @("default", "30", "40", "60", "72", "90", "120", "144", "uncapped") },
    @{ Key = "display_mode";  Cat = "display"; Quick = $false; Label = "Display Mode";      Hint = "Windowed or borderless";         Opts = @("windowed", "borderless") },
    @{ Key = "hdr";           Cat = "display"; Quick = $false; Label = "HDR Output";        Hint = "Requires HDR monitor";           Opts = @("default", "off", "on") },
    @{ Key = "frame_generation"; Cat = "display"; Quick = $false; Label = "Frame Generation"; Hint = "Interpolated frames";           Opts = @("default", "off", "2x", "3x", "4x") },
    @{ Key = "frame_generator";  Cat = "display"; Quick = $false; Label = "Frame Generator";  Hint = "FG backend";                    Opts = @("default", "dlss", "fsr", "mvfg", "ditto", "skodar", "xess") },
    @{ Key = "reflex";        Cat = "display"; Quick = $false; Label = "NVIDIA Reflex";     Hint = "RTX GPUs only";                  Opts = @("default", "off", "on", "boost") },
    @{ Key = "anti_lag2";     Cat = "display"; Quick = $false; Label = "AMD Anti-Lag 2";    Hint = "Radeon GPUs only";               Opts = @("default", "off", "on") },

    # Graphics & RT
    @{ Key = "ray_tracing";        Cat = "graphics"; Quick = $true;  Label = "Ray Tracing";        Hint = "RT shadows & GI";                 Opts = @("default", "off", "reduced", "full") },
    @{ Key = "texture_detail";     Cat = "graphics"; Quick = $true;  Label = "Texture Detail";     Hint = "Each drop cuts ~75% near tex";    Opts = @("default", "full", "1 level down", "2 levels down") },
    @{ Key = "texture_cache";      Cat = "graphics"; Quick = $true;  Label = "Texture Cache Cap";  Hint = "LARP_KEPT_MIPS_MB";               Opts = @("default", "256mb", "512mb", "1gb", "2gb", "4gb", "no cap") },
    @{ Key = "rt_minimize_memory"; Cat = "graphics"; Quick = $true;  Label = "RT Min-Memory";      Hint = "LARP_RT_MINIMIZE_MEMORY";         Opts = @("off", "on") },
    @{ Key = "low_vram_mode";      Cat = "graphics"; Quick = $true;  Label = "Low-VRAM Limits";    Hint = "LARP_LOW_VRAM=1";                 Opts = @("auto", "on") },
    @{ Key = "graphics";           Cat = "graphics"; Quick = $false; Label = "Graphics Tier";      Hint = "Console default or ultra";        Opts = @("default", "ultra") },
    @{ Key = "reflection_resolution"; Cat = "graphics"; Quick = $false; Label = "Reflection Res";  Hint = "Half or full resolution";         Opts = @("default", "half", "full") },
    @{ Key = "distant_rt_shadows"; Cat = "graphics"; Quick = $false; Label = "Distant RT Shadows"; Hint = "4 distant RT shadow passes";      Opts = @("default", "off", "on") },
    @{ Key = "directional_shadow_quality"; Cat = "graphics"; Quick = $false; Label = "Sun Shadows"; Hint = "Shadow map quality";             Opts = @("default", "low", "medium", "high", "ultra") },
    @{ Key = "global_illumination_quality"; Cat = "graphics"; Quick = $false; Label = "Global Illum."; Hint = "GI quality";                   Opts = @("default", "low", "medium", "high", "ultra") },
    @{ Key = "reflection_quality"; Cat = "graphics"; Quick = $false; Label = "Reflection Quality"; Hint = "Environment reflections";         Opts = @("default", "low", "medium", "high", "ultra") },
    @{ Key = "volumetrics_quality"; Cat = "graphics"; Quick = $false; Label = "Volumetrics";       Hint = "Fog & clouds";                    Opts = @("default", "low", "medium", "high", "ultra") },
    @{ Key = "volumetrics_raymarch_quality"; Cat = "graphics"; Quick = $false; Label = "Vol. Raymarch"; Hint = "Raymarch steps";             Opts = @("default", "low", "medium", "high", "ultra") },
    @{ Key = "volumetrics_raymarch_resolution_unclamped"; Cat = "graphics"; Quick = $false; Label = "Vol. Full Res*"; Hint = "Restart required"; Opts = @("default", "off", "on") },
    @{ Key = "ambient_lighting_quality"; Cat = "graphics"; Quick = $false; Label = "Ambient Lighting"; Hint = "Ambient shading";             Opts = @("default", "low", "medium", "high", "ultra") },
    @{ Key = "particle_lighting_quality"; Cat = "graphics"; Quick = $false; Label = "Particle Light"; Hint = "VFX lighting";                 Opts = @("default", "low", "medium", "high", "ultra") },

    # World & Density
    @{ Key = "draw_scale";       Cat = "world"; Quick = $false; Label = "Draw Distance";      Hint = "Geometry & LOD scale";      Opts = @("default", "20%", "30%", "40%", "50%", "60%", "70%", "80%", "90%", "100%", "125%", "150%") },
    @{ Key = "crowd_density";    Cat = "world"; Quick = $false; Label = "Crowd Density";      Hint = "Pedestrian spawn scale";    Opts = @("default", "0%", "10%", "25%", "40%", "50%", "65%", "75%", "85%", "100%", "125%", "150%") },
    @{ Key = "traffic_density";  Cat = "world"; Quick = $false; Label = "Traffic Density";    Hint = "Vehicle spawn scale";       Opts = @("default", "0%", "10%", "25%", "40%", "50%", "65%", "75%", "85%", "100%", "125%", "150%") },
    @{ Key = "stream_budget_mb"; Cat = "world"; Quick = $false; Label = "Stream Budget (MB)"; Hint = "0 = automatic";             Opts = @("0", "1024", "1536", "2048", "3072", "4096", "6144", "8192") },
    @{ Key = "motion_blur";      Cat = "world"; Quick = $false; Label = "Motion Blur";        Hint = "Camera motion blur";        Opts = @("default", "off", "on") },
    @{ Key = "first_person";     Cat = "world"; Quick = $false; Label = "First Person";       Hint = "Camera mode";               Opts = @("default", "off", "on") },

    # HUD & Theme
    @{ Key = "hud_placement"; Cat = "hud"; Quick = $false; Label = "HUD Placement";   Hint = "Centered or screen edges"; Opts = @("default", "centered", "screen edges") },
    @{ Key = "hud_scale";     Cat = "hud"; Quick = $false; Label = "HUD Scale";       Hint = "Interface scale";          Opts = @("default", "50%", "75%", "100%", "125%", "150%") },
    @{ Key = "overlay_theme"; Cat = "hud"; Quick = $false; Label = "Overlay Theme";   Hint = "In-game F9/F10 palette";   Opts = @("buttercream", "velvet", "midnight", "obsidian", "frosting") },
    @{ Key = "panel_style";   Cat = "hud"; Quick = $false; Label = "F9 Panel Style";  Hint = "Sleek pill or classic";    Opts = @("sleek", "classic") },
    @{ Key = "panel_corner";  Cat = "hud"; Quick = $false; Label = "F9 Corner";       Hint = "Screen placement";         Opts = @("top-left", "top-right", "bottom-left", "bottom-right") },
    @{ Key = "prompts";       Cat = "hud"; Quick = $false; Label = "Button Prompts";  Hint = "Controller glyphs";        Opts = @("auto", "xbox", "playstation", "nintendo", "keys") }
)

$script:BcStandardPresetMeta = @(
    [PSCustomObject]@{ Id = "vram4gb";     Title = "4 GB VRAM Survival";  Sub = "<=4 GB - 720p FSR - Tex -2";    Exp = $true;  Desc = "Best-effort for 3-4 GB discrete GPUs (unmeasured on 4 GB HW). Uses RT off, MinMem, LowVRAM, Tex -2, 256mb cache, 30 FPS." },
    [PSCustomObject]@{ Id = "uma";         Title = "UMA Auto (APU)";      Sub = "APU/Handheld - RT Reduced";     Exp = $false; Desc = "Shared-memory APUs & handhelds (Strix Halo, ROG Ally, Legion Go). Not for discrete GPUs." },
    [PSCustomObject]@{ Id = "gtx1080";     Title = "GTX 1080 / Legacy";   Sub = "Legacy 30 FPS - High Tex";      Exp = $false; Desc = "Optional GTX 1060/1070/1080 preset: keeps textures high for 8 GB while lowering geo/shadows/foliage." },
    [PSCustomObject]@{ Id = "maxfps";      Title = "Max FPS";             Sub = "Series S - 720p Ultra-Perf";    Exp = $false; Desc = "Lighter Series S pools at 720p with 0.333x upscaling for maximum framerate." },
    [PSCustomObject]@{ Id = "seriess";     Title = "Standard Series S";   Sub = "Series S - 1080p Console";      Exp = $false; Desc = "Clean Xbox Series S baseline with lighter RT/GI/shadow budgets. Great for 6-10 GB GPUs." },
    [PSCustomObject]@{ Id = "balanced";    Title = "Balanced (1440p)";    Sub = "Series X - 1440p - 60 FPS";     Exp = $false; Desc = "Series X visuals at 2560x1440 Balanced DLSS/FSR with a smooth 60 FPS cap." },
    [PSCustomObject]@{ Id = "seriesx";     Title = "Standard Series X";   Sub = "Series X - Console Default";    Exp = $false; Desc = "Standard Xbox Series X visual baseline. Recommended 12 GB+ starting point." },
    [PSCustomObject]@{ Id = "ps5pro";      Title = "PS5 Pro Look";        Sub = "Series X - 4K Qual - 60 FPS";   Exp = $false; Desc = "Curated 50-option quality profile (4K Quality on 10+ GB, 1440p + Tex -1 on 8 GB)." },
    [PSCustomObject]@{ Id = "maxsettings"; Title = "PC Max Settings";     Sub = "1440p->4K - Full RT + Ultra";   Exp = $false; Desc = "Full Ray Tracing and Ultra everything. Intended for 16 GB+ GPUs." }
)

$script:wbState = [PSCustomObject]@{
    Initialized   = $false
    Category      = "quick"
    Search        = ""
    Drafts        = @{}   # standardId -> ordered hashtable of sparse overrides
    CustomList    = @()
    ActiveItemId  = "seriesx"  # standardId, cp-*, or "ingame"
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

function Get-WbStdMeta([string]$StdId) {
    foreach ($m in $script:BcStandardPresetMeta) { if ($m.Id -eq $StdId) { return $m } }
    return $script:BcStandardPresetMeta[6] # seriesx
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

function Get-WbVramEstimateForMeta($Meta, [double]$GpuVramGb) {
    if ($Meta.Kind -eq "unlocked") {
        return (Get-PresetVramEstimate -PresetId "ingame" -GpuVramGb $GpuVramGb -SkipRecLookup)
    }
    $eff = Get-WbEffectiveValues $Meta
    $fakeOv = [PSCustomObject]@{
        resolution        = if ($eff["resolution"]) { [string]$eff["resolution"] } else { "default" }
        keptMipsMb        = switch (([string]$eff["texture_cache"]).ToLowerInvariant()) {
            "256mb" { "256" } "512mb" { "512" } "1gb" { "1024" } "2gb" { "2048" } "4gb" { "4096" } "no cap" { "-1" } default { "auto" }
        }
        drawScale         = if ($eff["draw_scale"] -match '^(\d+)%$') { [int]$Matches[1] } else { 100 }
        crowdDensity      = if ($eff["crowd_density"] -match '^(\d+)%$') { [int]$Matches[1] } else { 100 }
        trafficDensity    = if ($eff["traffic_density"] -match '^(\d+)%$') { [int]$Matches[1] } else { 100 }
        streamBudgetMb    = if ($eff["stream_budget_mb"] -match '^\d+$') { [int]$eff["stream_budget_mb"] } else { 0 }
        enableMfgUnlocker = ($script:prefs -and [bool]$script:prefs.enableMfgUnlocker)
        compact8GbAmd     = $false
        compact6Gb        = ($eff["rt_minimize_memory"] -eq "on")
        rayTracing        = if ($eff["ray_tracing"]) { [string]$eff["ray_tracing"] } else { "default" }
        textureDetail     = if ($eff["texture_detail"]) { [string]$eff["texture_detail"] } else { "default" }
        upscalerMode      = if ($eff["upscaler_mode"]) { [string]$eff["upscaler_mode"] } else { "default" }
        upscaler          = if ($eff["upscaler"]) { [string]$eff["upscaler"] } else { "default" }
        console           = if ($eff["console"]) { [string]$eff["console"] } else { "" }
        frameGeneration   = if ($eff["frame_generation"]) { [string]$eff["frame_generation"] } else { "default" }
    }
    return (Get-PresetVramEstimate -PresetId $Meta.BaseId -GpuVramGb $GpuVramGb -OverridesObj $fakeOv -InGameMap $eff -SkipRecLookup)
}

function Get-WbLaunchOverridesForRunGame {
    $m = Get-WbActiveMeta
    if ($m.Kind -eq "unlocked" -or $m.Overrides.Count -eq 0) { return $null }
    return [PSCustomObject]@{
        Name      = $m.Name
        BaseId    = $m.BaseId
        Overrides = $m.Overrides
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

function Prompt-WbTextDialog([string]$Title, [string]$Prompt, [string]$DefaultText = "", $DiffItems = @(), [string]$CaptureTo = "") {
    $d = New-Object System.Windows.Forms.Form
    $d.Text = $Title
    $d.ClientSize = New-Object System.Drawing.Size(480, $(if ($DiffItems -and @($DiffItems).Count -gt 0) { 276 } else { 154 }))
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
    $lp.Location = New-Object System.Drawing.Point(18, 16); $lp.Size = New-Object System.Drawing.Size(444, 20)
    $d.Controls.Add($lp)
    $tb = New-Object System.Windows.Forms.TextBox
    $tb.Text = $DefaultText; $tb.Font = $fontBody; $tb.BackColor = $colInputBg; $tb.ForeColor = $colText
    $tb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $tb.Location = New-Object System.Drawing.Point(18, 42); $tb.Size = New-Object System.Drawing.Size(444, 26)
    $d.Controls.Add($tb)
    $by = 82
    if ($DiffItems -and @($DiffItems).Count -gt 0) {
        $lb = New-Object System.Windows.Forms.ListBox
        $lb.Location = New-Object System.Drawing.Point(18, 76); $lb.Size = New-Object System.Drawing.Size(444, 136)
        $lb.Font = $fontSmall; $lb.BackColor = $colCard; $lb.ForeColor = $colWarnFg
        $lb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
        foreach ($di in @($DiffItems)) {
            [void]$lb.Items.Add("$($di.Key):  $($di.BaseValue)  ->  $($di.Value)")
        }
        $d.Controls.Add($lb)
        $by = 224
    }
    $ok = New-Object System.Windows.Forms.Button
    $ok.Text = "Save"; $ok.Font = $fontBtn; $ok.DialogResult = [System.Windows.Forms.DialogResult]::OK
    $ok.Location = New-Object System.Drawing.Point(254, $by); $ok.Size = New-Object System.Drawing.Size(102, 34)
    $ok.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $ok.FlatAppearance.BorderSize = 0
    $ok.BackColor = $colLaunch; $ok.ForeColor = $colAccentFg; $ok.Cursor = [System.Windows.Forms.Cursors]::Hand
    $d.Controls.Add($ok); $d.AcceptButton = $ok
    $cn = New-Object System.Windows.Forms.Button
    $cn.Text = "Cancel"; $cn.Font = $fontBtn; $cn.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $cn.Location = New-Object System.Drawing.Point(364, $by); $cn.Size = New-Object System.Drawing.Size(98, 34)
    $cn.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $cn.FlatAppearance.BorderColor = $colBorder
    $cn.BackColor = $colBtnSec; $cn.ForeColor = $colText; $cn.Cursor = [System.Windows.Forms.Cursors]::Hand
    $d.Controls.Add($cn); $d.CancelButton = $cn
    if ($CaptureTo) {
        $d.Add_Shown({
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
                [void]$lbDiff.Items.Add("$($di.Key):  $($di.BaseValue)  ->  $($di.Value)")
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
            $tryName = "$($pi.Name) (Imp)"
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

function Apply-WbSettingValue([string]$Key, [string]$Value) {
    $m = Get-WbActiveMeta
    if ($m.Kind -eq "unlocked") {
        Set-InGameControlValue -Key $Key -Value $Value
        [void](Save-InGameSettingsFromControls -SwitchToInGamePreset -SilentError)
        Render-WbAll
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
    } else {
        if ($ov.Count -gt 0) { $script:wbState.Drafts[$m.Id] = $ov }
        else { if ($script:wbState.Drafts.ContainsKey($m.Id)) { $script:wbState.Drafts.Remove($m.Id) } }
        Save-WbDraftsToPrefs
        Save-Prefs $m.Id $script:selectedPipelineMode $chkOverlay.Checked $chkHighPerf.Checked
    }
    Render-WbAll
}

function Select-WbPreset([string]$ItemId) {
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
    Render-WbAll
}

function Render-WbPresetList {
    if (-not $script:wbListScroll) { return }
    $gpuGb = if ($script:gpuInfo) { [double]$script:gpuInfo.VramGb } else { 0.0 }
    $script:wbListScroll.AutoScrollPosition = New-Object System.Drawing.Point(0, 0)
    $script:wbListScroll.SuspendLayout()
    Invoke-LockedRedraw $script:wbListScroll {
        $script:wbListScroll.Controls.Clear()
        $script:wbListY = 6
        $script:wbSelectedCard = $null
        $sbW = [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth
        $cw = [Math]::Max(280, ($script:wbListScroll.ClientSize.Width - $sbW - 10))
        if ($script:wbListScroll.ClientSize.Width -le 0) { $cw = 342 }

        $addGroup = {
            param([string]$Txt, [string]$Cnt)
            $gh = New-Object System.Windows.Forms.Label
            $gh.UseMnemonic = $false; $gh.Text = "$Txt ($Cnt)"
            $gh.Font = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Bold)
            $gh.ForeColor = $script:colWbSubtle; $gh.Location = New-Object System.Drawing.Point(8, $script:wbListY)
            $gh.Size = New-Object System.Drawing.Size(($cw - 4), 16)
            $gh.Add_MouseWheel($script:wbListWheel)
            $script:wbListScroll.Controls.Add($gh)
            $script:wbListY += 18
        }

        $addCard = {
            param([string]$ItemId, [string]$Title, [string]$Sub, [string]$PillText, $PillColor, [string]$Kind)
            $isSel = ($script:wbState.ActiveItemId -eq $ItemId)
            $bg = if ($isSel) { $colCardSel } else { $colCard }
            $barCol = if ($Kind -eq "custom") { $colAccent2 } elseif ($Kind -eq "mod") { $colWarnFg } else { $colAccent }

            $tmpMeta = $null
            if ($ItemId -eq "ingame") {
                $tmpMeta = [PSCustomObject]@{ Kind = "unlocked"; BaseId = "ingame"; Overrides = [ordered]@{} }
            } else {
                $foundC = $null
                foreach ($cpx in @($script:wbState.CustomList)) { if ($cpx.id -eq $ItemId) { $foundC = $cpx; break } }
                if ($foundC) {
                    $tmpMeta = [PSCustomObject]@{ Kind = "custom"; BaseId = $foundC.basePreset; Overrides = (ConvertTo-CleanOverrideHashtable $foundC.overrides) }
                } else {
                    $ovX = if ($script:wbState.Drafts.ContainsKey($ItemId)) { $script:wbState.Drafts[$ItemId] } else { [ordered]@{} }
                    $tmpMeta = [PSCustomObject]@{ Kind = "standard"; BaseId = $ItemId; Overrides = $ovX }
                }
            }
            $est = Get-WbVramEstimateForMeta $tmpMeta $gpuGb
            $vCol = switch ($est.Severity) { "ok" { $colOkFg } "warn" { $colWarnFg } "over" { $colErrFg } default { $colMuted } }

            $card = New-Object System.Windows.Forms.Panel
            $card.Location = New-Object System.Drawing.Point(6, $script:wbListY)
            $card.Size = New-Object System.Drawing.Size($cw, 45)
            $card.BackColor = $bg
            $card.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
            $card.Cursor = [System.Windows.Forms.Cursors]::Hand
            $card.Tag = $ItemId
            Set-DoubleBuffered $card
            $card.Add_MouseWheel($script:wbListWheel)

            if ($isSel -or $Kind -eq "mod") {
                $bar = New-Object System.Windows.Forms.Panel
                $bar.Location = New-Object System.Drawing.Point(0, 0)
                $bar.Size = New-Object System.Drawing.Size(3, 45)
                $bar.BackColor = $barCol
                $bar.Tag = $ItemId
                $card.Controls.Add($bar)
            }

            $pw = [Math]::Max(58, [Math]::Min(88, ($PillText.Length * 7 + 12)))
            $lt = New-Object System.Windows.Forms.Label
            $lt.UseMnemonic = $false; $lt.AutoEllipsis = $true; $lt.Text = $Title
            $lt.Font = New-Object System.Drawing.Font("Segoe UI", 9.0, [System.Drawing.FontStyle]::Bold)
            $lt.ForeColor = if ($isSel) { $(if ($Kind -eq "custom") { [System.Drawing.Color]::FromArgb(255, 168, 200) } else { $colAccent }) } else { $colText }
            $lt.Location = New-Object System.Drawing.Point(9, 4)
            $lt.Size = New-Object System.Drawing.Size(($cw - $pw - 18), 18)
            $lt.Tag = $ItemId; $lt.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lt.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($lt)

            $lp = New-Object System.Windows.Forms.Label
            $lp.UseMnemonic = $false; $lp.Text = $PillText; $lp.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $lp.Font = New-Object System.Drawing.Font("Segoe UI", 6.75, [System.Drawing.FontStyle]::Bold)
            $lp.ForeColor = $PillColor
            $lp.BackColor = [System.Drawing.Color]::FromArgb(20, 15, 13)
            $lp.Location = New-Object System.Drawing.Point(($cw - $pw - 6), 5)
            $lp.Size = New-Object System.Drawing.Size($pw, 16)
            $lp.Tag = $ItemId; $lp.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lp.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($lp)

            $lv = New-Object System.Windows.Forms.Label
            $lv.UseMnemonic = $false; $lv.Text = "~$($est.TotalGb) GB"
            $lv.TextAlign = [System.Drawing.ContentAlignment]::MiddleRight
            $lv.Font = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Bold)
            $lv.ForeColor = $vCol
            $lv.Location = New-Object System.Drawing.Point(($cw - 74), 24)
            $lv.Size = New-Object System.Drawing.Size(68, 16)
            $lv.Tag = $ItemId; $lv.Cursor = [System.Windows.Forms.Cursors]::Hand
            $lv.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($lv)

            $ls = New-Object System.Windows.Forms.Label
            $ls.UseMnemonic = $false; $ls.AutoEllipsis = $true; $ls.Text = $Sub
            $ls.Font = New-Object System.Drawing.Font("Segoe UI", 7.5)
            $ls.ForeColor = $colMuted
            $ls.Location = New-Object System.Drawing.Point(9, 24)
            $ls.Size = New-Object System.Drawing.Size(($cw - 84), 16)
            $ls.Tag = $ItemId; $ls.Cursor = [System.Windows.Forms.Cursors]::Hand
            $ls.Add_MouseWheel($script:wbListWheel)
            $card.Controls.Add($ls)

            $onPick = { Select-WbPreset -ItemId ([string]$this.Tag) }
            $card.Add_Click($onPick)
            foreach ($ch in $card.Controls) { $ch.Add_Click($onPick) }
            $script:wbListScroll.Controls.Add($card)
            if ($isSel) { $script:wbSelectedCard = $card }
            $script:wbListY += 50
        }

        & $addGroup "STANDARD PRESETS" $script:BcStandardPresetMeta.Count
        foreach ($sm in $script:BcStandardPresetMeta) {
            $ovCnt = if ($script:wbState.Drafts.ContainsKey($sm.Id)) { $script:wbState.Drafts[$sm.Id].Count } else { 0 }
            if ($ovCnt -gt 0) {
                & $addCard $sm.Id $sm.Title $sm.Sub "MOD ($ovCnt)" $colWarnFg "mod"
            } else {
                & $addCard $sm.Id $sm.Title $sm.Sub "DEFAULT" $colOkFg "default"
            }
        }

        $script:wbListY += 4
        & $addGroup "CUSTOM PRESETS" @($script:wbState.CustomList).Count
        if (@($script:wbState.CustomList).Count -eq 0) {
            $em = New-Object System.Windows.Forms.Label
            $em.UseMnemonic = $false; $em.Text = "None yet - tweak any preset & click Save as Custom..."
            $em.Font = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Italic)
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

        $totalCnt = $script:BcStandardPresetMeta.Count + @($script:wbState.CustomList).Count + 1
        $script:wbListCountLbl.Text = "$totalCnt presets"
    }
    $script:wbListScroll.ResumeLayout($true)
    $script:wbListScroll.PerformLayout()
    if ($null -ne $script:wbSelectedCard -and $script:wbListScroll.IsHandleCreated) {
        try { $script:wbListScroll.ScrollControlIntoView($script:wbSelectedCard) } catch {}
    }
}

function Render-WbInspector {
    if (-not $script:wbSettingsScroll) { return }
    $m = Get-WbActiveMeta
    $eff = Get-WbEffectiveValues $m
    $baseFlat = if ($m.Kind -eq "unlocked") { $eff } else { Get-FlatPresetDefaultMap $m.BaseId }

    $script:wbInspTitle.Text = $m.Name
    $script:wbInspTitle.ForeColor = if ($m.Kind -eq "custom") { [System.Drawing.Color]::FromArgb(255, 168, 200) } else { $colAccent }

    if ($m.Kind -eq "unlocked") {
        $script:wbInspBadge.Text = "UNLOCKED F10"
        $script:wbInspBadge.ForeColor = $colMuted
        $script:wbInspLineage.Text = $m.Desc
    } elseif ($m.Kind -eq "custom") {
        $script:wbInspBadge.Text = "CUSTOM ($($m.DiffCount))"
        $script:wbInspBadge.ForeColor = $colAccent2
        $script:wbInspLineage.Text = "Based on $($m.BaseName) - $($m.DiffCount) override$(if ($m.DiffCount -eq 1) { '' } else { 's' }) stored in custom-presets.json"
    } elseif ($m.DiffCount -gt 0) {
        $script:wbInspBadge.Text = "MODIFIED ($($m.DiffCount))"
        $script:wbInspBadge.ForeColor = $colWarnFg
        $script:wbInspLineage.Text = "Standard recipe untouched on disk - $($m.DiffCount) tweak$(if ($m.DiffCount -eq 1) { '' } else { 's' }) active. Save as Custom to keep permanently!"
    } else {
        $script:wbInspBadge.Text = "DEFAULT"
        $script:wbInspBadge.ForeColor = $colOkFg
        $script:wbInspLineage.Text = $m.Desc
    }
    $script:wbInspExp.Visible = ($m.Exp -and $m.Kind -ne "unlocked")

    # Action buttons state
    $script:wbBtnReset.Visible  = ($m.Kind -ne "unlocked")
    $script:wbBtnReset.Enabled  = ($m.DiffCount -gt 0)
    $script:wbBtnReset.Text     = if ($m.Kind -eq "custom") { "Reset to Base" } else { "Reset Default" }
    $script:wbBtnSaveCustom.Visible = ($m.Kind -eq "standard")
    $script:wbBtnRename.Visible = ($m.Kind -eq "custom")
    $script:wbBtnDelete.Visible = ($m.Kind -eq "custom")

    # Category chips
    $script:wbChipModified.Text = "Modified ($($m.DiffCount))"
    foreach ($cPair in $script:wbCatChips) {
        $isAct = ($cPair.Cat -eq $script:wbState.Category)
        if ($isAct) {
            $cPair.Btn.BackColor = if ($cPair.Cat -eq "modified") { $colWarnCard } else { $colBtnBlue }
            $cPair.Btn.ForeColor = if ($cPair.Cat -eq "modified") { $colWarnFg } else { $colAccent }
            $cPair.Btn.FlatAppearance.BorderColor = if ($cPair.Cat -eq "modified") { $colWarnFg } else { $colAccent }
        } else {
            $cPair.Btn.BackColor = $colBtnSec
            $cPair.Btn.ForeColor = if ($cPair.Cat -eq "modified" -and $m.DiffCount -gt 0) { $colWarnFg } else { $colMuted }
            $cPair.Btn.FlatAppearance.BorderColor = if ($cPair.Cat -eq "modified" -and $m.DiffCount -gt 0) { $colWarnFg } else { $colBorder }
        }
    }

    Invoke-LockedRedraw $script:wbSettingsScroll {
        $script:wbSettingsScroll.Controls.Clear()
        $y = 6
        $sw = [Math]::Max(700, ($script:wbSettingsScroll.ClientSize.Width - [System.Windows.Forms.SystemInformation]::VerticalScrollBarWidth - 16))
        if ($script:wbSettingsScroll.ClientSize.Width -le 0) { $sw = 768 }

        # Contextual banner
        $noticeTxt = ""; $noticeBg = $colCard; $noticeFg = $colMuted
        if ($m.Id -eq "vram4gb") {
            $noticeTxt = "4 GB VRAM Survival (Experimental): RT off, MinMem, LowVRAM=1, Tex -2, 256mb cache, 30% draw, 30 FPS. Not yet benchmarked on real 4 GB hardware."
            $noticeBg = $colWarnCard; $noticeFg = $colWarnFg
        } elseif ($m.Kind -eq "standard" -and $m.DiffCount -gt 0) {
            $noticeTxt = "Showing $($m.DiffCount) live tweak(s) over '$($m.Name)' default. Click 'Save as Custom...' to name & keep, or 'Reset Default' to restore."
            $noticeBg = $colWarnCard; $noticeFg = $colWarnFg
        } elseif ($m.Kind -eq "custom") {
            $noticeTxt = "Editing custom preset '$($m.Name)' (based on $($m.BaseName)). Changes auto-save here without touching standard presets."
            $noticeBg = [System.Drawing.Color]::FromArgb(44, 21, 31); $noticeFg = [System.Drawing.Color]::FromArgb(255, 199, 218)
        }
        if ($noticeTxt) {
            $nb = New-Object System.Windows.Forms.Panel
            $nb.Location = New-Object System.Drawing.Point(8, $y); $nb.Size = New-Object System.Drawing.Size($sw, 30)
            $nb.BackColor = $noticeBg; $nb.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
            $nl = New-Object System.Windows.Forms.Label
            $nl.UseMnemonic = $false; $nl.Text = $noticeTxt; $nl.AutoEllipsis = $true
            $nl.Font = New-Object System.Drawing.Font("Segoe UI", 7.75); $nl.ForeColor = $noticeFg
            $nl.Location = New-Object System.Drawing.Point(10, 6); $nl.Size = New-Object System.Drawing.Size(($sw - 20), 18)
            $nb.Controls.Add($nl); $nb.Add_MouseWheel($script:wbSettingsWheel)
            $script:wbSettingsScroll.Controls.Add($nb)
            $y += 38
        }

        $q = ([string]$script:wbState.Search).Trim().ToLowerInvariant()
        $rows = @($script:BcWorkbenchSettingsSchema | Where-Object {
            if ($q) { return ($_.Label.ToLowerInvariant().Contains($q) -or $_.Key.ToLowerInvariant().Contains($q)) }
            if ($script:wbState.Category -eq "quick") { return [bool]$_.Quick }
            if ($script:wbState.Category -eq "modified") { return $m.Overrides.Contains($_.Key) }
            return ($_.Cat -eq $script:wbState.Category)
        })

        if ($rows.Count -eq 0) {
            $em = New-Object System.Windows.Forms.Label
            $em.UseMnemonic = $false; $em.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
            $em.Text = if ($script:wbState.Category -eq "modified") { "Unchanged - matches base preset 100%!" } else { "No matching settings." }
            $em.Font = $fontSmall; $em.ForeColor = $script:colWbSubtle
            $em.Location = New-Object System.Drawing.Point(8, ($y + 30)); $em.Size = New-Object System.Drawing.Size($sw, 30)
            $script:wbSettingsScroll.Controls.Add($em)
            return
        }

        $colW = [int][Math]::Floor(($sw - 10) / 2)
        for ($i = 0; $i -lt $rows.Count; $i++) {
            $def = $rows[$i]
            $colIdx = $i % 2
            $rx = 8 + ($colIdx * ($colW + 10))
            $isMod = $m.Overrides.Contains($def.Key)
            $baseVal = if ($baseFlat.ContainsKey($def.Key)) { [string]$baseFlat[$def.Key] } else { [string]$def.Opts[0] }
            $curVal = if ($eff.ContainsKey($def.Key)) { [string]$eff[$def.Key] } else { $baseVal }

            $rp = New-Object System.Windows.Forms.Panel
            $rp.Location = New-Object System.Drawing.Point($rx, $y)
            $rp.Size = New-Object System.Drawing.Size($colW, 42)
            $rp.BackColor = if ($isMod) { [System.Drawing.Color]::FromArgb(30, 23, 16) } else { $colBg }
            $rp.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
            $rp.Add_MouseWheel($script:wbSettingsWheel)

            if ($isMod) {
                $mb = New-Object System.Windows.Forms.Panel
                $mb.Location = New-Object System.Drawing.Point(0, 0); $mb.Size = New-Object System.Drawing.Size(3, 42)
                $mb.BackColor = $colWarnFg; $rp.Controls.Add($mb)
            }

            $rl = New-Object System.Windows.Forms.Label
            $rl.UseMnemonic = $false; $rl.AutoEllipsis = $true; $rl.Text = $def.Label
            $rl.Font = New-Object System.Drawing.Font("Segoe UI", 8.5, $(if ($isMod) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }))
            $rl.ForeColor = $colText
            $rl.Location = New-Object System.Drawing.Point(9, 4)
            $rl.Size = New-Object System.Drawing.Size(($colW - 180), 17)
            $rl.Add_MouseWheel($script:wbSettingsWheel)
            $rp.Controls.Add($rl)

            $rcap = New-Object System.Windows.Forms.Label
            $rcap.UseMnemonic = $false; $rcap.AutoEllipsis = $true
            $rcap.Text = if ($isMod) { "base: $baseVal" } else { [string]$def.Hint }
            $rcap.Font = New-Object System.Drawing.Font("Segoe UI", 7.0)
            $rcap.ForeColor = if ($isMod) { $colWarnFg } else { $script:colWbSubtle }
            $rcap.Location = New-Object System.Drawing.Point(9, 22)
            $rcap.Size = New-Object System.Drawing.Size(($colW - 180), 15)
            $rcap.Add_MouseWheel($script:wbSettingsWheel)
            $rp.Controls.Add($rcap)

            $cb = New-Object System.Windows.Forms.ComboBox
            $cb.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
            $cb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $cb.Font = New-Object System.Drawing.Font("Segoe UI", 8.0)
            $cb.BackColor = $colInputBg
            $cb.ForeColor = if ($isMod) { $colAccent } else { $colText }
            $cb.Location = New-Object System.Drawing.Point(($colW - 166), 9)
            $cb.Size = New-Object System.Drawing.Size(134, 22)
            $cb.Tag = $def.Key
            $selIdx = 0
            for ($oi = 0; $oi -lt $def.Opts.Count; $oi++) {
                [void]$cb.Items.Add([string]$def.Opts[$oi])
                if (([string]$def.Opts[$oi]).Equals($curVal, [System.StringComparison]::OrdinalIgnoreCase)) { $selIdx = $oi }
            }
            if ($cb.Items.IndexOf($curVal) -lt 0 -and -not [string]::IsNullOrWhiteSpace($curVal)) {
                [void]$cb.Items.Add($curVal)
                $selIdx = $cb.Items.Count - 1
            }
            $cb.SelectedIndex = $selIdx
            $cb.Add_MouseWheel($script:wbSettingsWheel)
            $cb.Add_SelectedIndexChanged({
                if ($script:wbState.SuppressUi) { return }
                Apply-WbSettingValue -Key ([string]$this.Tag) -Value ([string]$this.SelectedItem)
            })
            $rp.Controls.Add($cb)

            $rb = New-Object System.Windows.Forms.Button
            $rb.UseMnemonic = $false; $rb.Text = [string][char]0x21B6
            $rb.Font = New-Object System.Drawing.Font("Segoe UI", 9.0, [System.Drawing.FontStyle]::Bold)
            $rb.Location = New-Object System.Drawing.Point(($colW - 28), 9)
            $rb.Size = New-Object System.Drawing.Size(22, 23)
            $rb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            $rb.Enabled = $isMod
            $rb.BackColor = if ($isMod) { $colWarnCard } else { $colBg }
            $rb.ForeColor = if ($isMod) { $colWarnFg } else { $script:colWbSubtle }
            $rb.FlatAppearance.BorderColor = if ($isMod) { $colWarnFg } else { $colBorder }
            $rb.Tag = @{ Key = $def.Key; BaseVal = $baseVal }
            $rb.Cursor = if ($isMod) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
            $rb.Add_Click({
                $t = $this.Tag
                Apply-WbSettingValue -Key ([string]$t.Key) -Value ([string]$t.BaseVal)
            })
            $rp.Controls.Add($rb)

            $script:wbSettingsScroll.Controls.Add($rp)
            if ($colIdx -eq 1 -or $i -eq ($rows.Count - 1)) { $y += 48 }
        }
    }
}

function Render-WbAll {
    if (-not $script:wbState.Initialized) { return }
    $script:wbState.SuppressUi = $true
    try {
        Render-WbPresetList
        Render-WbInspector
    } finally {
        $script:wbState.SuppressUi = $false
    }
    if (Get-Command Update-VramBudgetUi -ErrorAction SilentlyContinue) { Update-VramBudgetUi }
    $fl = Get-WbFooterLaunchLine
    if ($lblFooterStatus -and $fl) { $lblFooterStatus.Text = $fl }
}

function Initialize-PresetWorkbenchV2 {
    if ($script:wbState.Initialized) { return }
    if ($null -eq $script:colWbSubtle) {
        $script:colWbSubtle = [System.Drawing.Color]::FromArgb(140, 120, 104) # #8C7868 Cinnamon Mist
    }
    Load-WbDraftsFromPrefs
    Refresh-WbCustomList

    # Restore active selection (custom preset id wins if still exists)
    $wantCustom = if ($script:prefs -and $script:prefs.PSObject.Properties['activeCustomPresetId']) { [string]$script:prefs.activeCustomPresetId } else { "" }
    $foundC = $false
    if ($wantCustom) {
        foreach ($cp in @($script:wbState.CustomList)) {
            if ($cp.id -eq $wantCustom) { $script:wbState.ActiveItemId = $cp.id; $foundC = $true; break }
        }
    }
    if (-not $foundC) { $script:wbState.ActiveItemId = if ($script:selectedPreset) { $script:selectedPreset } else { "seriesx" } }

    # Hide legacy stacked Tab 2 preset widgets (kept alive off-layout so legacy refs never throw)
    foreach ($oldCtl in @($lblPresetHeader, $lblPresetScrollHint, $btnCopyProfile, $btnImportProfile, $pnlPresets)) {
        if ($oldCtl) { $oldCtl.Visible = $false }
    }

    # Build Left Pane: Preset Library (372 x 426)
    $script:wbLeftPane = New-Object System.Windows.Forms.Panel
    $script:wbLeftPane.Location = New-Object System.Drawing.Point(0, 4)
    $script:wbLeftPane.Size = New-Object System.Drawing.Size(372, 426)
    $script:wbLeftPane.BackColor = $colCard
    $script:wbLeftPane.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    Set-DoubleBuffered $script:wbLeftPane
    $tabPlay.Controls.Add($script:wbLeftPane)

    $lh = New-Object System.Windows.Forms.Panel
    $lh.Location = New-Object System.Drawing.Point(0, 0); $lh.Size = New-Object System.Drawing.Size(370, 28)
    $lh.BackColor = [System.Drawing.Color]::FromArgb(20, 15, 13)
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
    $lf.BackColor = [System.Drawing.Color]::FromArgb(20, 15, 13)
    $script:wbLeftPane.Controls.Add($lf)

    $bNew = New-Object System.Windows.Forms.Button; $bNew.Text = "+ New"; $bNew.Font = $fontCardTag
    $bNew.Location = New-Object System.Drawing.Point(8, 6); $bNew.Size = New-Object System.Drawing.Size(110, 26)
    $bNew.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $bNew.FlatAppearance.BorderColor = $colAccent
    $bNew.BackColor = $colBtnBlue; $bNew.ForeColor = $colText; $bNew.Cursor = [System.Windows.Forms.Cursors]::Hand
    $bNew.Add_Click({
        $m = Get-WbActiveMeta
        $bId = if ($m.Kind -eq "unlocked") { "seriess" } else { $m.BaseId }
        $diffs = Get-PresetDiffList -BasePresetId $bId -Overrides $m.Overrides
        $nm = Prompt-WbTextDialog -Title "New Custom Preset" -Prompt "Name for your new custom preset (based on $(Get-WbStdMeta $bId | Select-Object -ExpandProperty Title)):" -DefaultText "$((Get-WbStdMeta $bId).Title) Custom" -DiffItems $diffs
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
        $res = New-CustomPreset -RootDir $rootDir -Name "$($m.Name) Copy" -BasePreset $bId -Overrides $m.Overrides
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

    # Build Right Pane: Live Preset Inspector (808 x 426)
    $script:wbRightPane = New-Object System.Windows.Forms.Panel
    $script:wbRightPane.Location = New-Object System.Drawing.Point(384, 4)
    $script:wbRightPane.Size = New-Object System.Drawing.Size(808, 426)
    $script:wbRightPane.BackColor = $colCard
    $script:wbRightPane.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    Set-DoubleBuffered $script:wbRightPane
    $tabPlay.Controls.Add($script:wbRightPane)

    $rh = New-Object System.Windows.Forms.Panel
    $rh.Location = New-Object System.Drawing.Point(0, 0); $rh.Size = New-Object System.Drawing.Size(806, 58)
    $rh.BackColor = [System.Drawing.Color]::FromArgb(20, 15, 13)
    $script:wbRightPane.Controls.Add($rh)

    $script:wbInspTitle = New-Object System.Windows.Forms.Label; $script:wbInspTitle.UseMnemonic = $false
    $script:wbInspTitle.AutoEllipsis = $true
    $script:wbInspTitle.Font = New-Object System.Drawing.Font("Segoe UI", 12.0, [System.Drawing.FontStyle]::Bold)
    $script:wbInspTitle.ForeColor = $colAccent
    $script:wbInspTitle.Location = New-Object System.Drawing.Point(14, 7); $script:wbInspTitle.Size = New-Object System.Drawing.Size(250, 24)
    $rh.Controls.Add($script:wbInspTitle)

    $script:wbInspBadge = New-Object System.Windows.Forms.Label; $script:wbInspBadge.UseMnemonic = $false
    $script:wbInspBadge.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $script:wbInspBadge.Font = New-Object System.Drawing.Font("Segoe UI", 7.25, [System.Drawing.FontStyle]::Bold)
    $script:wbInspBadge.BackColor = $colCard; $script:wbInspBadge.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:wbInspBadge.Location = New-Object System.Drawing.Point(268, 9); $script:wbInspBadge.Size = New-Object System.Drawing.Size(104, 20)
    $rh.Controls.Add($script:wbInspBadge)

    $script:wbInspExp = New-Object System.Windows.Forms.Label; $script:wbInspExp.UseMnemonic = $false
    $script:wbInspExp.Text = "EXPERIMENTAL"; $script:wbInspExp.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
    $script:wbInspExp.Font = New-Object System.Drawing.Font("Segoe UI", 6.75, [System.Drawing.FontStyle]::Bold)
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
        $nm = Prompt-WbTextDialog -Title "Save as Custom Preset" -Prompt "Save these tweaks as a reusable Custom Preset (leaves $($m.BaseName) unchanged):" -DefaultText "$($m.BaseName) Custom" -DiffItems $diffs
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
        $nm = Prompt-WbTextDialog -Title "Rename Custom Preset" -Prompt "New name (based on $($m.BaseName)):" -DefaultText $m.Name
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
    $script:wbInspLineage.Location = New-Object System.Drawing.Point(14, 34); $script:wbInspLineage.Size = New-Object System.Drawing.Size(780, 18)
    $rh.Controls.Add($script:wbInspLineage)

    # Category Chip Bar
    $cbBar = New-Object System.Windows.Forms.Panel
    $cbBar.Location = New-Object System.Drawing.Point(0, 58); $cbBar.Size = New-Object System.Drawing.Size(806, 36)
    $cbBar.BackColor = $colCard
    $script:wbRightPane.Controls.Add($cbBar)

    $script:wbCatChips = @()
    $cx = 10
    foreach ($catDef in @(
        @{ Cat = "quick";    Text = "Quick";          W = 64 },
        @{ Cat = "display";  Text = "Display";        W = 72 },
        @{ Cat = "graphics"; Text = "Graphics & RT";  W = 108 },
        @{ Cat = "world";    Text = "World & Density";W = 114 },
        @{ Cat = "hud";      Text = "HUD & Theme";    W = 102 },
        @{ Cat = "modified"; Text = "Modified (0)";   W = 98 }
    )) {
        $ch = New-Object System.Windows.Forms.Button; $ch.UseMnemonic = $false
        $ch.Text = $catDef.Text; $ch.Font = $fontCardTag; $ch.Tag = $catDef.Cat
        $ch.Location = New-Object System.Drawing.Point($cx, 6); $ch.Size = New-Object System.Drawing.Size($catDef.W, 24)
        $ch.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat; $ch.Cursor = [System.Windows.Forms.Cursors]::Hand
        $ch.Add_Click({
            $script:wbState.Category = [string]$this.Tag
            $script:wbState.Search = ""
            if ($script:wbSearchBox) { $script:wbSearchBox.Text = "" }
            Render-WbInspector
        })
        $cbBar.Controls.Add($ch)
        $script:wbCatChips += [PSCustomObject]@{ Cat = $catDef.Cat; Btn = $ch }
        if ($catDef.Cat -eq "modified") { $script:wbChipModified = $ch }
        $cx += ($catDef.W + 6)
    }
    $script:wbSearchBox = New-Object System.Windows.Forms.TextBox
    $script:wbSearchBox.Location = New-Object System.Drawing.Point(604, 7); $script:wbSearchBox.Size = New-Object System.Drawing.Size(190, 22)
    $script:wbSearchBox.Font = $fontSmall; $script:wbSearchBox.BackColor = $colInputBg; $script:wbSearchBox.ForeColor = $colText
    $script:wbSearchBox.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:wbSearchBox.Add_TextChanged({
        $script:wbState.Search = $this.Text
        Render-WbInspector
    })
    $cbBar.Controls.Add($script:wbSearchBox)
    if ($script:advToolTip) { $script:advToolTip.SetToolTip($script:wbSearchBox, "Type to filter all 39 preset settings instantly.") }

    # Settings Scroll Panel
    $script:wbSettingsScroll = New-Object System.Windows.Forms.Panel
    $script:wbSettingsScroll.Location = New-Object System.Drawing.Point(0, 94)
    $script:wbSettingsScroll.Size = New-Object System.Drawing.Size(806, 330)
    $script:wbSettingsScroll.BackColor = $colCard
    $script:wbSettingsScroll.AutoScroll = $true
    $script:wbSettingsScroll.HorizontalScroll.Enabled = $false; $script:wbSettingsScroll.HorizontalScroll.Visible = $false
    Set-DoubleBuffered $script:wbSettingsScroll
    $script:wbSettingsWheel = {
        param($s, $e)
        try {
            if ($s -is [System.Windows.Forms.ComboBox] -and $s.DroppedDown) { return }
            $step = -([int]($e.Delta / 120) * 48)
            $maxV = [Math]::Max(0, $script:wbSettingsScroll.VerticalScroll.Maximum - $script:wbSettingsScroll.VerticalScroll.LargeChange + 1)
            $nextV = [Math]::Max(0, [Math]::Min($maxV, $script:wbSettingsScroll.VerticalScroll.Value + $step))
            $script:wbSettingsScroll.AutoScrollPosition = New-Object System.Drawing.Point(0, $nextV)
        } catch {}
    }
    $script:wbSettingsScroll.Add_MouseWheel($script:wbSettingsWheel)
    $script:wbRightPane.Controls.Add($script:wbSettingsScroll)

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
    $btnNvFix.Location = New-Object System.Drawing.Point(770, 7); $btnNvFix.Size = New-Object System.Drawing.Size(124, 28)
    $btnPerfBoostsPlay.Location = New-Object System.Drawing.Point(900, 7); $btnPerfBoostsPlay.Size = New-Object System.Drawing.Size(148, 28)
    $btnAdvanced.Text = "Tools & System ->"
    $btnAdvanced.Location = New-Object System.Drawing.Point(1054, 7); $btnAdvanced.Size = New-Object System.Drawing.Size(128, 28)
    $btnDesktop.Visible = $false; $btnOpenRoot.Visible = $false

    # Clean up Tab 3 -> "3. Tools & System" (no duplicate Quick Tuning Overrides / split settings.ini!)
    if ($btnTabAdv) { $btnTabAdv.Text = "3. Tools & System" }
    if ($lblFooterProfile) { $lblFooterProfile.Text = "PLAYER (SAVES & KEYS)" }
    if ($pnlInGame) { $pnlInGame.Visible = $false }
    if ($pnlAdvOv)  { $pnlAdvOv.Visible = $false }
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
