# ButterCream Unified Theme Engine (launcher\bin\themes.ps1)
# Single source of truth for Launcher + In-Game (menu_style.ini / LARP_OVERLAY_THEME) themes.
# Default: "buttercream" (Whipped ButterCream & Berry Espresso).
# Windows PowerShell 5.1 compatible; 7-bit ASCII.

Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue

$script:BcThemeOrder = @(
    "buttercream",
    "buttercream_bright",
    "buttercream_dark",
    "tokyo_hc",
    "vice_city",
    "matrix"
)

$script:BcAllThemeKeys = @(
    "buttercream",
    "buttercream_bright",
    "buttercream_dark",
    "tokyo_hc",
    "vice_city",
    "matrix",
    "velvet",
    "midnight",
    "obsidian",
    "frosting",
    "ingame"
)

$script:BcOverlayOnlyKeys = @(
    "buttercream",
    "buttercream_bright",
    "buttercream_dark",
    "tokyo_hc",
    "vice_city",
    "matrix",
    "velvet",
    "midnight",
    "obsidian",
    "frosting"
)

function New-BcColor([int]$R, [int]$G, [int]$B) {
    return [System.Drawing.Color]::FromArgb($R, $G, $B)
}

function ConvertFrom-BcHex([string]$Hex) {
    $h = $Hex.Trim().TrimStart('#')
    if ($h.Length -ne 6) { return [System.Drawing.Color]::FromArgb(18, 14, 12) }
    $r = [Convert]::ToInt32($h.Substring(0, 2), 16)
    $g = [Convert]::ToInt32($h.Substring(2, 2), 16)
    $b = [Convert]::ToInt32($h.Substring(4, 2), 16)
    return [System.Drawing.Color]::FromArgb($r, $g, $b)
}

function New-BcThemeObject {
    param(
        [string]$Id, [string]$Label, [string]$ShortLabel, [string]$Desc, [bool]$IsLight,
        [string]$Bg, [string]$BgMid, [string]$Card, [string]$CardSel,
        [string]$Surface, [string]$SurfaceHi, [string]$Border, [string]$BorderHi,
        [string]$Accent, [string]$AccentBright, [string]$Accent2, [string]$Accent2Deep,
        [string]$Ink, [string]$InkOnAccent, [string]$Muted, [string]$Subtle,
        [string]$BtnPri, [string]$InputBg,
        [string]$Ok, [string]$OkBg, [string]$Warn, [string]$WarnBg, [string]$Danger, [string]$DangerBg
    )
    $okCol = ConvertFrom-BcHex $Ok
    $okHov = [System.Drawing.Color]::FromArgb(
        [Math]::Max(0, [Math]::Min(255, [int]$okCol.R + $(if ($IsLight) { -18 } else { 28 }))),
        [Math]::Max(0, [Math]::Min(255, [int]$okCol.G + $(if ($IsLight) { -18 } else { 20 }))),
        [Math]::Max(0, [Math]::Min(255, [int]$okCol.B + $(if ($IsLight) { -18 } else { 20 })))
    )
    $warnCard = if ($IsLight) { ConvertFrom-BcHex $WarnBg } else {
        $wc = ConvertFrom-BcHex $WarnBg
        [System.Drawing.Color]::FromArgb([Math]::Max(0, $wc.R - 14), [Math]::Max(0, $wc.G - 10), [Math]::Max(0, $wc.B - 4))
    }
    return [PSCustomObject]@{
        Id           = $Id
        Label        = $Label
        ShortLabel   = $ShortLabel
        Desc         = $Desc
        IsLight      = $IsLight
        Bg           = ConvertFrom-BcHex $Bg
        BgMid        = ConvertFrom-BcHex $BgMid
        Card         = ConvertFrom-BcHex $Card
        CardSel      = ConvertFrom-BcHex $CardSel
        Surface      = ConvertFrom-BcHex $Surface
        SurfaceHi    = ConvertFrom-BcHex $SurfaceHi
        Border       = ConvertFrom-BcHex $Border
        BorderHi     = ConvertFrom-BcHex $BorderHi
        Accent       = ConvertFrom-BcHex $Accent
        AccentBright = ConvertFrom-BcHex $AccentBright
        Accent2      = ConvertFrom-BcHex $Accent2
        Accent2Deep  = ConvertFrom-BcHex $Accent2Deep
        Ink          = ConvertFrom-BcHex $Ink
        InkOnAccent  = ConvertFrom-BcHex $InkOnAccent
        Muted        = ConvertFrom-BcHex $Muted
        Subtle       = ConvertFrom-BcHex $Subtle
        BtnPri       = ConvertFrom-BcHex $BtnPri
        InputBg      = ConvertFrom-BcHex $InputBg
        Ok           = $okCol
        OkHover      = $okHov
        OkBg         = ConvertFrom-BcHex $OkBg
        Warn         = ConvertFrom-BcHex $Warn
        WarnBg       = ConvertFrom-BcHex $WarnBg
        WarnCard     = $warnCard
        Danger       = ConvertFrom-BcHex $Danger
        DangerBg     = ConvertFrom-BcHex $DangerBg
    }
}

$script:BcThemeRegistry = @{
    "buttercream" = (New-BcThemeObject `
        -Id "buttercream" -Label "ButterCream (Espresso + Gold + Berry - Default)" -ShortLabel "ButterCream" `
        -Desc "Warm espresso, gold & berry" -IsLight $false `
        -Bg "#120E0C" -BgMid "#1B1512" -Card "#1B1512" -CardSel "#30241D" `
        -Surface "#261E19" -SurfaceHi "#342922" -Border "#3E3129" -BorderHi "#665142" `
        -Accent "#F4C97A" -AccentBright "#FFDE9E" -Accent2 "#F06E9C" -Accent2Deep "#C84B7A" `
        -Ink "#FFF5E4" -InkOnAccent "#1A110C" -Muted "#CBB9A6" -Subtle "#8C7868" `
        -BtnPri "#402E23" -InputBg "#16110E" `
        -Ok "#6EE7A8" -OkBg "#142E24" -Warn "#F5B942" -WarnBg "#423016" -Danger "#F26D7D" -DangerBg "#30161C")

    "buttercream_bright" = (New-BcThemeObject `
        -Id "buttercream_bright" -Label "Bright ButterCream (Warm Cream + Caramel + Berry)" -ShortLabel "Bright ButterC" `
        -Desc "Light warm cream & caramel" -IsLight $true `
        -Bg "#FBF5EB" -BgMid "#F5ECDE" -Card "#FFFBF4" -CardSel "#EAD9C0" `
        -Surface "#F2E7D6" -SurfaceHi "#E5D4BB" -Border "#D4C0A6" -BorderHi "#A98B68" `
        -Accent "#9F6510" -AccentBright "#B8781A" -Accent2 "#C84B7A" -Accent2Deep "#9E345C" `
        -Ink "#1C120D" -InkOnAccent "#FFFBF4" -Muted "#5A4638" -Subtle "#806958" `
        -BtnPri "#EAD9C0" -InputBg "#FFFFFF" `
        -Ok "#1E7A4D" -OkBg "#DCF5E7" -Warn "#9C620C" -WarnBg "#FCEFD4" -Danger "#B82D42" -DangerBg "#FCE2E6")

    "buttercream_dark" = (New-BcThemeObject `
        -Id "buttercream_dark" -Label "Dark ButterCream (Deep Cocoa + Amber Gold)" -ShortLabel "Dark ButterCream" `
        -Desc "Ultra-dark obsidian cocoa" -IsLight $false `
        -Bg "#0A0807" -BgMid "#100C0A" -Card "#100C0A" -CardSel "#211915" `
        -Surface "#17120F" -SurfaceHi "#261D18" -Border "#2B221D" -BorderHi "#4B3B31" `
        -Accent "#E6B863" -AccentBright "#F4CE84" -Accent2 "#D95C88" -Accent2Deep "#A83E64" `
        -Ink "#F5E9D6" -InkOnAccent "#120C08" -Muted "#AE9B88" -Subtle "#766454" `
        -BtnPri "#2E221A" -InputBg "#0D0A08" `
        -Ok "#5BD496" -OkBg "#10291F" -Warn "#E6A93B" -WarnBg "#2E2110" -Danger "#E65C6E" -DangerBg "#2D1419")

    "tokyo_hc" = (New-BcThemeObject `
        -Id "tokyo_hc" -Label "Tokyo High Contrast (Indigo + Cyan + Sakura)" -ShortLabel "Tokyo HC" `
        -Desc "Sharp neon contrast & white ink" -IsLight $false `
        -Bg "#090B12" -BgMid "#101420" -Card "#101420" -CardSel "#222B45" `
        -Surface "#171D2E" -SurfaceHi "#27314F" -Border "#3A4668" -BorderHi "#6C82B5" `
        -Accent "#4EE1FF" -AccentBright "#8CF0FF" -Accent2 "#FF5CA8" -Accent2Deep "#CC3B7F" `
        -Ink "#FFFFFF" -InkOnAccent "#061018" -Muted "#CBD5EE" -Subtle "#8E9FC4" `
        -BtnPri "#1E2D4A" -InputBg "#0C0F18" `
        -Ok "#4EFFA1" -OkBg "#0D2F20" -Warn "#FFD152" -WarnBg "#352A0A" -Danger "#FF5C72" -DangerBg "#3B1219")

    "vice_city" = (New-BcThemeObject `
        -Id "vice_city" -Label "Vice City (Miami Blue + Synthwave Purple)" -ShortLabel "Vice City" `
        -Desc "Miami twilight blue & purple" -IsLight $false `
        -Bg "#0D091B" -BgMid "#150E2A" -Card "#150E2A" -CardSel "#2D1D57" `
        -Surface "#1F143D" -SurfaceHi "#352266" -Border "#432B78" -BorderHi "#7A52C7" `
        -Accent "#38BDF8" -AccentBright "#7DD3FC" -Accent2 "#C06BFF" -Accent2Deep "#9333EA" `
        -Ink "#F4F2FF" -InkOnAccent "#0B0718" -Muted "#C4B8EA" -Subtle "#8B7BB8" `
        -BtnPri "#291E54" -InputBg "#100B22" `
        -Ok "#5EEAD4" -OkBg "#102E33" -Warn "#FBBF24" -WarnBg "#362712" -Danger "#FB7185" -DangerBg "#3A1527")

    "matrix" = (New-BcThemeObject `
        -Id "matrix" -Label "Matrix Green (CRT Black + Phosphor Green)" -ShortLabel "Matrix Green" `
        -Desc "Void black & phosphor green" -IsLight $false `
        -Bg "#040A05" -BgMid "#08120A" -Card "#08120A" -CardSel "#132B18" `
        -Surface "#0D1D10" -SurfaceHi "#18351E" -Border "#1B4022" -BorderHi "#2F753B" `
        -Accent "#00E65A" -AccentBright "#4DFF91" -Accent2 "#10B981" -Accent2Deep "#047857" `
        -Ink "#DCFFE8" -InkOnAccent "#031006" -Muted "#85C99A" -Subtle "#4E8A61" `
        -BtnPri "#113019" -InputBg "#050D07" `
        -Ok "#4DFF91" -OkBg "#0B2914" -Warn "#C4F042" -WarnBg "#222E09" -Danger "#FF6B6B" -DangerBg "#331212")

    # Legacy presets kept for compatibility with existing configs & F10
    "velvet" = (New-BcThemeObject `
        -Id "velvet" -Label "Red Velvet (Dark Cocoa + Berry + Gold)" -ShortLabel "Red Velvet" `
        -Desc "Dark cocoa & berry rose" -IsLight $false `
        -Bg "#140C0F" -BgMid "#1E1217" -Card "#1E1217" -CardSel "#351F28" `
        -Surface "#2B1921" -SurfaceHi "#3A222C" -Border "#482B38" -BorderHi "#75455A" `
        -Accent "#F06E9C" -AccentBright "#FF98BD" -Accent2 "#F4C97A" -Accent2Deep "#C89B48" `
        -Ink "#FFF5E4" -InkOnAccent "#1A110C" -Muted "#D2B8C2" -Subtle "#967B86" `
        -BtnPri "#402230" -InputBg "#180F13" `
        -Ok "#6EE7A8" -OkBg "#142E24" -Warn "#F5B942" -WarnBg "#423016" -Danger "#F26D7D" -DangerBg "#30161C")

    "midnight" = (New-BcThemeObject `
        -Id "midnight" -Label "Vice Night (Deep Night + Gold + Neon Berry)" -ShortLabel "Vice Night" `
        -Desc "Deep night blue & gold" -IsLight $false `
        -Bg "#0E111B" -BgMid "#161B2B" -Card "#161B2B" -CardSel "#26304B" `
        -Surface "#1F263C" -SurfaceHi "#2B3452" -Border "#343F61" -BorderHi "#576799" `
        -Accent "#F4C97A" -AccentBright "#FFDE9E" -Accent2 "#F06E9C" -Accent2Deep "#C84B7A" `
        -Ink "#F4F7FF" -InkOnAccent "#1A110C" -Muted "#B4C0DE" -Subtle "#7A86A6" `
        -BtnPri "#283454" -InputBg "#121624" `
        -Ok "#6EE7A8" -OkBg "#142E24" -Warn "#F5B942" -WarnBg "#423016" -Danger "#F26D7D" -DangerBg "#30161C")

    "obsidian" = (New-BcThemeObject `
        -Id "obsidian" -Label "Obsidian (Minimal Charcoal + White)" -ShortLabel "Obsidian" `
        -Desc "Minimal monochrome dark" -IsLight $false `
        -Bg "#0C0C0C" -BgMid "#121212" -Card "#121212" -CardSel "#222222" `
        -Surface "#181818" -SurfaceHi "#222222" -Border "#262626" -BorderHi "#3E3E3E" `
        -Accent "#F5F5F5" -AccentBright "#FFFFFF" -Accent2 "#A3A3A3" -Accent2Deep "#737373" `
        -Ink "#F2F2F2" -InkOnAccent "#0C0C0C" -Muted "#A3A3A3" -Subtle "#6E6E6E" `
        -BtnPri "#2B2B2B" -InputBg "#0F0F0F" `
        -Ok "#7FA68A" -OkBg "#16241B" -Warn "#BFA06C" -WarnBg "#2A2216" -Danger "#BF7575" -DangerBg "#2A1717")

    "frosting" = (New-BcThemeObject `
        -Id "frosting" -Label "Light Frosting (Warm Cream + Caramel)" -ShortLabel "Frosting" `
        -Desc "Classic warm light cream" -IsLight $true `
        -Bg "#FAF4EC" -BgMid "#F5ECE0" -Card "#FFFBF5" -CardSel "#EADBC8" `
        -Surface "#F0E6D8" -SurfaceHi "#E6D7C3" -Border "#D8C7B2" -BorderHi "#B39B80" `
        -Accent "#9F6510" -AccentBright "#B87A1E" -Accent2 "#C84B7A" -Accent2Deep "#9E345C" `
        -Ink "#1A110C" -InkOnAccent "#FFFBF5" -Muted "#5C493C" -Subtle "#8C7766" `
        -BtnPri "#EADBC8" -InputBg "#FFFFFF" `
        -Ok "#2D7A50" -OkBg "#DCF2E5" -Warn "#A66A14" -WarnBg "#FAECD2" -Danger "#B8384A" -DangerBg "#FBE2E6")
}

$script:BcActiveThemeId = "buttercream"

function Resolve-BcThemeId([string]$ThemeId) {
    if ([string]::IsNullOrWhiteSpace($ThemeId)) { return "buttercream" }
    $k = $ThemeId.Trim().ToLowerInvariant()
    switch ($k) {
        "default"            { return "buttercream" }
        "ingame"             { return "buttercream" }
        "bright"             { return "buttercream_bright" }
        "buttercream-bright" { return "buttercream_bright" }
        "bright_buttercream" { return "buttercream_bright" }
        "bright-buttercream" { return "buttercream_bright" }
        "butterc_bright"     { return "buttercream_bright" }
        "dark"               { return "buttercream_dark" }
        "buttercream-dark"   { return "buttercream_dark" }
        "dark_buttercream"   { return "buttercream_dark" }
        "dark-buttercream"   { return "buttercream_dark" }
        "tokyo"              { return "tokyo_hc" }
        "tokyo-hc"           { return "tokyo_hc" }
        "tokyo_high_contrast" { return "tokyo_hc" }
        "vice-city"          { return "vice_city" }
        "vicecity"           { return "vice_city" }
        "matrix_green"       { return "matrix" }
        "matrix-green"       { return "matrix" }
    }
    if ($script:BcThemeRegistry.ContainsKey($k)) { return $k }
    return "buttercream"
}

function Get-BcThemeSpec([string]$ThemeId = "") {
    $id = if ([string]::IsNullOrWhiteSpace($ThemeId)) { $script:BcActiveThemeId } else { Resolve-BcThemeId $ThemeId }
    if ($script:BcThemeRegistry.ContainsKey($id)) { return $script:BcThemeRegistry[$id] }
    return $script:BcThemeRegistry["buttercream"]
}

function Get-BcLauncherThemeChoices {
    $out = New-Object System.Collections.Generic.List[object]
    foreach ($id in $script:BcThemeOrder) {
        $out.Add($script:BcThemeRegistry[$id])
    }
    return $out.ToArray()
}

function Get-BcThemeKeysForDropdown([switch]$IncludeInGame) {
    $keys = New-Object System.Collections.Generic.List[string]
    foreach ($k in $script:BcOverlayOnlyKeys) { $keys.Add($k) }
    if ($IncludeInGame) { $keys.Add("ingame") }
    return [string[]]$keys.ToArray()
}

function Get-BcThemeLabelsForDropdown([switch]$IncludeInGame) {
    $labels = New-Object System.Collections.Generic.List[string]
    foreach ($k in $script:BcOverlayOnlyKeys) {
        $labels.Add([string]$script:BcThemeRegistry[$k].Label)
    }
    if ($IncludeInGame) {
        $labels.Add("In-Game F10 (Unlocked - use menu_style.ini)")
    }
    return [string[]]$labels.ToArray()
}

function Get-BcThemeArgbMap($Spec) {
    return @{
        "Bg"          = $Spec.Bg.ToArgb()
        "BgMid"       = $Spec.BgMid.ToArgb()
        "Card"        = $Spec.Card.ToArgb()
        "CardSel"     = $Spec.CardSel.ToArgb()
        "Surface"     = $Spec.Surface.ToArgb()
        "SurfaceHi"   = $Spec.SurfaceHi.ToArgb()
        "Border"      = $Spec.Border.ToArgb()
        "BorderHi"    = $Spec.BorderHi.ToArgb()
        "Accent"      = $Spec.Accent.ToArgb()
        "AccentBright" = $Spec.AccentBright.ToArgb()
        "Accent2"     = $Spec.Accent2.ToArgb()
        "Accent2Deep" = $Spec.Accent2Deep.ToArgb()
        "Ink"         = $Spec.Ink.ToArgb()
        "InkOnAccent" = $Spec.InkOnAccent.ToArgb()
        "Muted"       = $Spec.Muted.ToArgb()
        "Subtle"      = $Spec.Subtle.ToArgb()
        "BtnPri"      = $Spec.BtnPri.ToArgb()
        "InputBg"     = $Spec.InputBg.ToArgb()
        "Ok"          = $Spec.Ok.ToArgb()
        "OkBg"        = $Spec.OkBg.ToArgb()
        "Warn"        = $Spec.Warn.ToArgb()
        "WarnBg"      = $Spec.WarnBg.ToArgb()
        "WarnCard"    = $Spec.WarnCard.ToArgb()
        "Danger"      = $Spec.Danger.ToArgb()
        "DangerBg"    = $Spec.DangerBg.ToArgb()
    }
}

function Apply-BcThemeToGlobals([string]$ThemeId) {
    $spec = Get-BcThemeSpec $ThemeId
    $script:BcActiveThemeId = $spec.Id

    $script:colBg        = $spec.Bg
    $script:colCard      = $spec.Card
    $script:colCardSel   = $spec.CardSel
    $script:colBorder    = $spec.Border
    $script:colBorderHi  = $spec.BorderHi
    $script:colAccent    = $spec.Accent
    $script:colAccent2   = $spec.Accent2
    $script:colAccentFg  = $spec.InkOnAccent
    $script:colBtnSec    = $spec.Surface
    $script:colBtnBlue   = $spec.BtnPri
    $script:colLaunch    = $spec.Accent
    $script:colLaunchHov = $spec.AccentBright
    $script:colWarnCard  = $spec.WarnCard
    $script:colWarnBg    = $spec.WarnBg
    $script:colWarnFg    = $spec.Warn
    $script:colErrCard   = $spec.DangerBg
    $script:colErrFg     = $spec.Danger
    $script:colOkBg      = $spec.OkBg
    $script:colOkFg      = $spec.Ok
    $script:colText      = $spec.Ink
    $script:colMuted     = $spec.Muted
    $script:colInputBg   = $spec.InputBg

    # Also update caller-scope variables when dot-sourced inside launcher.ps1
    foreach ($pair in @(
        @("colBg", $spec.Bg), @("colCard", $spec.Card), @("colCardSel", $spec.CardSel),
        @("colBorder", $spec.Border), @("colBorderHi", $spec.BorderHi),
        @("colAccent", $spec.Accent), @("colAccent2", $spec.Accent2), @("colAccentFg", $spec.InkOnAccent),
        @("colBtnSec", $spec.Surface), @("colBtnBlue", $spec.BtnPri),
        @("colLaunch", $spec.Accent), @("colLaunchHov", $spec.AccentBright),
        @("colWarnCard", $spec.WarnCard), @("colWarnBg", $spec.WarnBg), @("colWarnFg", $spec.Warn),
        @("colErrCard", $spec.DangerBg), @("colErrFg", $spec.Danger),
        @("colOkBg", $spec.OkBg), @("colOkFg", $spec.Ok),
        @("colText", $spec.Ink), @("colMuted", $spec.Muted), @("colInputBg", $spec.InputBg)
    )) {
        Set-Variable -Scope 1 -Name $pair[0] -Value $pair[1] -ErrorAction SilentlyContinue
    }

    if ($null -ne $script:BcEasyTheme) {
        $script:BcEasyTheme.Bg         = $spec.Bg
        $script:BcEasyTheme.BgMid      = $spec.BgMid
        $script:BcEasyTheme.Card       = $spec.Card
        $script:BcEasyTheme.CardSel    = $spec.CardSel
        $script:BcEasyTheme.Surface    = $spec.Surface
        $script:BcEasyTheme.SurfaceHi  = $spec.SurfaceHi
        $script:BcEasyTheme.Border     = $spec.Border
        $script:BcEasyTheme.BorderHi   = $spec.BorderHi
        $script:BcEasyTheme.Gold       = $spec.Accent
        $script:BcEasyTheme.GoldBright = $spec.AccentBright
        $script:BcEasyTheme.Berry      = $spec.Accent2
        $script:BcEasyTheme.BerryDeep  = $spec.Accent2Deep
        $script:BcEasyTheme.Ink        = $spec.Ink
        $script:BcEasyTheme.InkOnGold  = $spec.InkOnAccent
        $script:BcEasyTheme.Muted      = $spec.Muted
        $script:BcEasyTheme.Subtle     = $spec.Subtle
        $script:BcEasyTheme.Ok         = $spec.Ok
        $script:BcEasyTheme.OkHover    = $spec.OkHover
        $script:BcEasyTheme.OkBg       = $spec.OkBg
        $script:BcEasyTheme.Warn       = $spec.Warn
        $script:BcEasyTheme.WarnBg     = $spec.WarnBg
        $script:BcEasyTheme.Danger     = $spec.Danger
        $script:BcEasyTheme.DangerBg   = $spec.DangerBg
    }

    if ($null -ne $script:BcBvTheme) {
        $script:BcBvTheme.Bg        = $spec.Bg
        $script:BcBvTheme.Elevated  = $spec.Card
        $script:BcBvTheme.Surface   = $spec.Surface
        $script:BcBvTheme.Selected  = $spec.CardSel
        $script:BcBvTheme.Border    = $spec.Border
        $script:BcBvTheme.BorderHi  = $spec.BorderHi
        $script:BcBvTheme.Gold      = $spec.Accent
        $script:BcBvTheme.Cream     = $spec.AccentBright
        $script:BcBvTheme.Berry     = $spec.Accent2
        $script:BcBvTheme.BerryDeep = $spec.Accent2Deep
        $script:BcBvTheme.Ink       = $spec.Ink
        $script:BcBvTheme.Muted     = $spec.Muted
        $script:BcBvTheme.InkOnGold = $spec.InkOnAccent
        $script:BcBvTheme.Ok        = $spec.Ok
        $script:BcBvTheme.Warn      = $spec.Warn
    }

    $script:colWbSubtle         = $spec.Subtle
    $script:colWbModRowBg       = if ($spec.IsLight) { $spec.CardSel } else { [System.Drawing.Color]::FromArgb([Math]::Min(255, $spec.Card.R + 4), [Math]::Min(255, $spec.Card.G + 3), [Math]::Min(255, $spec.Card.B + 2)) }
    $script:colWbPillBg         = $spec.InputBg
    $script:colWbCustomTit      = $spec.Accent2
    $script:colWbCustomBannerBg = $spec.DangerBg
    $script:colWbCustomBannerFg = $spec.Ink
    $script:colWbImpactBg       = $spec.InputBg

    return $spec
}

function Update-BcTitleBarMode($WinForm, [bool]$IsLight) {
    if (-not $WinForm -or -not ("BcNativeProbe" -as [type])) { return }
    try {
        if ($WinForm.IsHandleCreated) {
            $val = if ($IsLight) { 0 } else { 1 }
            $hr = [BcNativeProbe]::DwmSetWindowAttribute($WinForm.Handle, 20, [ref]$val, 4)
            if ($hr -ne 0) {
                [void][BcNativeProbe]::DwmSetWindowAttribute($WinForm.Handle, 19, [ref]$val, 4)
            }
        }
    } catch {}
}

function Invoke-BcRemapControlColors {
    param(
        [System.Windows.Forms.Control]$Ctrl,
        [hashtable]$RemapTable,
        [object]$SkipNode = $null
    )
    if (-not $Ctrl) { return }
    if ($SkipNode -and $Ctrl -eq $SkipNode) { return }

    try {
        if ($Ctrl.BackColor -ne [System.Drawing.Color]::Transparent) {
            $k = $Ctrl.BackColor.ToArgb()
            if ($RemapTable.ContainsKey($k)) { $Ctrl.BackColor = $RemapTable[$k] }
        }
    } catch {}
    try {
        $kf = $Ctrl.ForeColor.ToArgb()
        if ($RemapTable.ContainsKey($kf)) { $Ctrl.ForeColor = $RemapTable[$kf] }
    } catch {}

    if ($Ctrl -is [System.Windows.Forms.Button]) {
        try {
            $fa = $Ctrl.FlatAppearance
            if ($fa) {
                $kb = $fa.BorderColor.ToArgb()
                if ($RemapTable.ContainsKey($kb)) { $fa.BorderColor = $RemapTable[$kb] }
                $km = $fa.MouseOverBackColor.ToArgb()
                if ($RemapTable.ContainsKey($km)) { $fa.MouseOverBackColor = $RemapTable[$km] }
                $kd = $fa.MouseDownBackColor.ToArgb()
                if ($RemapTable.ContainsKey($kd)) { $fa.MouseDownBackColor = $RemapTable[$kd] }
            }
        } catch {}
    } elseif ($Ctrl -is [System.Windows.Forms.LinkLabel]) {
        try {
            $kl = $Ctrl.LinkColor.ToArgb()
            if ($RemapTable.ContainsKey($kl)) { $Ctrl.LinkColor = $RemapTable[$kl] }
            $ka = $Ctrl.ActiveLinkColor.ToArgb()
            if ($RemapTable.ContainsKey($ka)) { $Ctrl.ActiveLinkColor = $RemapTable[$ka] }
        } catch {}
    }

    if ($Ctrl.Controls -and $Ctrl.Controls.Count -gt 0) {
        foreach ($child in $Ctrl.Controls) {
            Invoke-BcRemapControlColors -Ctrl $child -RemapTable $RemapTable -SkipNode $SkipNode
        }
    }
}

function Invoke-BcLiveThemeSwitch {
    param(
        [Parameter(Mandatory = $true)][string]$ThemeId,
        [System.Windows.Forms.Form]$RootForm = $null,
        [switch]$SkipEasyRefresh
    )
    $oldSpec = Get-BcThemeSpec $script:BcActiveThemeId
    $oldMap = Get-BcThemeArgbMap $oldSpec
    $newSpec = Apply-BcThemeToGlobals $ThemeId
    $newMap = Get-BcThemeArgbMap $newSpec

    # Build old ARGB -> new Color table (keep exact priority order so duplicate old colors map deterministically)
    $remap = @{}
    foreach ($role in @("Bg", "Card", "CardSel", "Surface", "SurfaceHi", "Border", "BorderHi",
                        "Accent", "AccentBright", "Accent2", "Accent2Deep", "Ink", "InkOnAccent",
                        "Muted", "Subtle", "BtnPri", "InputBg", "Ok", "OkBg", "Warn", "WarnBg", "WarnCard",
                        "Danger", "DangerBg", "BgMid")) {
        $oldArgb = $oldMap[$role]
        if (-not $remap.ContainsKey($oldArgb)) {
            $remap[$oldArgb] = $newSpec.$role
        }
    }

    if ($RootForm) {
        $applyFn = {
            if ($script:DecorBmp) {
                try { $script:DecorBmp.Dispose() } catch {}
                $script:DecorBmp = $null
            }
            $script:DecorKey = ""
            Update-BcTitleBarMode $RootForm ([bool]$newSpec.IsLight)
            $easyHost = if ($script:easyState -and $script:easyState.Host) { $script:easyState.Host } else { $null }
            Invoke-BcRemapControlColors -Ctrl $RootForm -RemapTable $remap -SkipNode $easyHost
            if (-not $SkipEasyRefresh -and $easyHost -and (Get-Command Refresh-BcEasyTheme -ErrorAction SilentlyContinue)) {
                Refresh-BcEasyTheme -OldRemap $remap
            }
            $RootForm.Invalidate($true)
            $RootForm.Update()
        }
        if (Get-Command Invoke-LockedRedraw -ErrorAction SilentlyContinue) {
            Invoke-LockedRedraw $RootForm $applyFn
        } else {
            & $applyFn
        }
    }
    return $newSpec
}

function Set-BcMenuStyleTheme {
    <#
    .SYNOPSIS
      Atomically sets overlay_theme = <ThemeId> in ButterCream's menu_style.ini, preserving all other keys.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$MenuStyleIniPath,
        [Parameter(Mandatory = $true)][string]$ThemeId
    )
    if ([string]::IsNullOrWhiteSpace($MenuStyleIniPath)) { return $false }
    $cleanId = $ThemeId.Trim().ToLowerInvariant()
    if ($cleanId -eq "ingame") { return $true }
    $cleanId = Resolve-BcThemeId $cleanId

    try {
        $parent = Split-Path -Path $MenuStyleIniPath -Parent
        if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        $lines = New-Object System.Collections.Generic.List[string]
        $found = $false
        if (Test-Path -LiteralPath $MenuStyleIniPath -PathType Leaf) {
            $existing = [System.IO.File]::ReadAllText($MenuStyleIniPath, [System.Text.Encoding]::UTF8)
            foreach ($ln in ($existing -split "\r?\n")) {
                if ([string]::IsNullOrWhiteSpace($ln)) { continue }
                if ($ln -match '^\s*overlay_theme\s*=') {
                    if (-not $found) {
                        $lines.Add("overlay_theme = $cleanId")
                        $found = $true
                    }
                } else {
                    $lines.Add($ln.TrimEnd())
                }
            }
        }
        if (-not $found) {
            $lines.Add("overlay_theme = $cleanId")
        }
        $content = ($lines -join "`n") + "`n"
        $tmpPath = "$MenuStyleIniPath.tmp-" + [guid]::NewGuid().ToString("N").Substring(0, 8)
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($tmpPath, $content, $utf8NoBom)
        [System.IO.File]::Copy($tmpPath, $MenuStyleIniPath, $true)
        Remove-Item -LiteralPath $tmpPath -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

function Read-BcThemeIdFromPrefs([string]$PrefsFilePath) {
    if ([string]::IsNullOrWhiteSpace($PrefsFilePath) -or -not (Test-Path -LiteralPath $PrefsFilePath -PathType Leaf)) {
        return "buttercream"
    }
    try {
        $raw = [System.IO.File]::ReadAllText($PrefsFilePath, [System.Text.Encoding]::UTF8)
        if ($raw -match '"overlayTheme"\s*:\s*"([^"]+)"') {
            return (Resolve-BcThemeId $Matches[1])
        }
    } catch {}
    return "buttercream"
}
