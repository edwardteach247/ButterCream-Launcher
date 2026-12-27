# ButterCream Visual controls.ini Editor (launcher\bin\controls-editor.ps1)
# Inspired by 17-revive (#156) and styled strictly in the official ButterCream
# Whipped ButterCream & Berry Espresso palette:
#   Canvas #120E0C | Elevated #1B1512 | Interactive #261E19 | Selected #30241D
#   Gold #F4C97A   | Berry #F06E9C    | Vanilla #FFF5E4     | Ink on Gold #1A110C
#
# Preserves comments and unknown lines in controls.ini, uses atomic retry writes,
# refuses edits while larp.exe is running, and visualizes bound keys on an interactive
# keyboard + mouse map.

$script:ControlsClassicDefaults = [ordered]@{
    profile             = "classic"
    sensitivity         = "1.0"
    ads_sensitivity     = "1.0"
    walk_scale          = "0.4"
    stick_drag_range    = "400"
    invert_y            = "0"
    wheel_invert        = "0"
    vehicle_auto_center = "1"
    keyboard_driving    = "1"
    lmb_melee           = "0"
    flight_mouse        = "0"
    move_up             = "W"
    move_down           = "S"
    move_left           = "A"
    move_right          = "D"
    sprint              = "SPACE"
    confirm             = "ENTER"
    jump                = "B"
    reload              = "CTRL"
    cancel              = "BACKSPACE"
    enter_vehicle       = "F, E"
    interact            = "none"
    weapon_wheel        = "TAB"
    cover               = "Q, MOUSE3"
    crouch              = "SHIFT"
    look_behind         = "C"
    focus               = "CAPSLOCK"
    view                = "V, M"
    menu                = "ESC"
    pause               = "P"
    map                 = "none"
    right_stick_mouse   = "ALT"
    handbrake           = "SPACE"
    aim_key             = "Z"
    shoot_key           = "X"
    dpad_up             = "UP, T"
    dpad_down           = "DOWN"
    dpad_left           = "LEFT"
    dpad_right          = "RIGHT"
    horn                = "G"
    radio_wheel         = "Q"
    headlights          = "H"
    walk                = "G"
    left_stick_drag     = "MOUSE4"
    right_stick_drag    = "R, MOUSE5"
    flight_throttle_up  = "NUMADD"
    flight_throttle_down = "NUMSUBTRACT"
    flight_yaw_left     = "Q, NUM7"
    flight_yaw_right    = "E, NUM9"
    flight_pitch_down   = "W, NUM8"
    flight_pitch_up     = "S, NUM5"
    flight_roll_left    = "A, NUM4"
    flight_roll_right   = "D, NUM6"
    flight_fire         = "SPACE, NUM0"
    flight_gear         = "G"
}

$script:ControlsModernDefaults = [ordered]@{
    profile             = "modern"
    sprint              = "SHIFT"
    jump                = "SPACE"
    crouch              = "CTRL"
    reload              = "R"
    enter_vehicle       = "F"
    interact            = "E"
    cover               = "Q, MOUSE3"
    weapon_wheel        = "TAB"
    handbrake           = "SPACE"
}

$script:ControlsTabs = @(
    [PSCustomObject]@{
        Id    = "foot"
        Title = "On Foot"
        Items = @(
            @{ Key = "move_up";           Label = "Move Forward" },
            @{ Key = "move_down";         Label = "Move Backward" },
            @{ Key = "move_left";         Label = "Move Left" },
            @{ Key = "move_right";        Label = "Move Right" },
            @{ Key = "sprint";            Label = "Sprint" },
            @{ Key = "jump";              Label = "Jump / Climb" },
            @{ Key = "crouch";            Label = "Crouch / Stealth" },
            @{ Key = "walk";              Label = "Slow Walk" },
            @{ Key = "reload";            Label = "Reload" },
            @{ Key = "cover";             Label = "Take Cover" },
            @{ Key = "weapon_wheel";      Label = "Weapon Wheel" },
            @{ Key = "enter_vehicle";     Label = "Enter / Exit Vehicle" },
            @{ Key = "interact";          Label = "Interact" },
            @{ Key = "focus";             Label = "Focus / Special" },
            @{ Key = "aim_key";           Label = "Aim (Key Alt)" },
            @{ Key = "shoot_key";         Label = "Shoot (Key Alt)" },
            @{ Key = "look_behind";       Label = "Look Behind" },
            @{ Key = "left_stick_drag";   Label = "Left Stick Drag" },
            @{ Key = "right_stick_drag";  Label = "Right Stick Drag" }
        )
    },
    [PSCustomObject]@{
        Id    = "vehicle"
        Title = "Vehicle"
        Items = @(
            @{ Key = "handbrake";         Label = "Handbrake" },
            @{ Key = "horn";              Label = "Horn" },
            @{ Key = "radio_wheel";       Label = "Radio / Vehicle Menu" },
            @{ Key = "headlights";        Label = "Headlights" },
            @{ Key = "look_behind";       Label = "Look Behind" },
            @{ Key = "enter_vehicle";     Label = "Enter / Exit Vehicle" },
            @{ Key = "view";              Label = "Change Camera View" }
        )
    },
    [PSCustomObject]@{
        Id    = "flight"
        Title = "Flight"
        Items = @(
            @{ Key = "flight_throttle_up";   Label = "Throttle Up" },
            @{ Key = "flight_throttle_down"; Label = "Throttle Down" },
            @{ Key = "flight_yaw_left";      Label = "Yaw Left" },
            @{ Key = "flight_yaw_right";     Label = "Yaw Right" },
            @{ Key = "flight_pitch_down";    Label = "Pitch Down (Nose Down)" },
            @{ Key = "flight_pitch_up";      Label = "Pitch Up (Nose Up)" },
            @{ Key = "flight_roll_left";     Label = "Roll Left" },
            @{ Key = "flight_roll_right";    Label = "Roll Right" },
            @{ Key = "flight_fire";          Label = "Aircraft Weapons" },
            @{ Key = "flight_gear";          Label = "Landing Gear" }
        )
    },
    [PSCustomObject]@{
        Id    = "menus"
        Title = "Menus & D-Pad"
        Items = @(
            @{ Key = "confirm";           Label = "Confirm" },
            @{ Key = "cancel";            Label = "Cancel / Back" },
            @{ Key = "menu";              Label = "Menu / Esc" },
            @{ Key = "pause";             Label = "Pause" },
            @{ Key = "map";               Label = "World Map" },
            @{ Key = "view";              Label = "View / Camera" },
            @{ Key = "right_stick_mouse"; Label = "Right Stick Mouse" },
            @{ Key = "dpad_up";           Label = "D-Pad Up" },
            @{ Key = "dpad_down";         Label = "D-Pad Down" },
            @{ Key = "dpad_left";         Label = "D-Pad Left" },
            @{ Key = "dpad_right";        Label = "D-Pad Right" }
        )
    }
)

function Get-ControlsIniPath([string]$RootDir) {
    $envPath = [Environment]::GetEnvironmentVariable("LARP_CONTROLS_INI")
    if (-not [string]::IsNullOrWhiteSpace($envPath)) { return $envPath }
    return (Join-Path $RootDir "controls.ini")
}

function Read-ControlsIni([string]$IniPath) {
    $vals = [ordered]@{}
    foreach ($k in $script:ControlsClassicDefaults.Keys) { $vals[$k] = $script:ControlsClassicDefaults[$k] }
    $exists = (Test-Path -LiteralPath $IniPath -PathType Leaf)
    if ($exists) {
        $rawBytes = [System.IO.File]::ReadAllBytes($IniPath)
        foreach ($b in $rawBytes) {
            if ($b -eq 0) { throw "controls.ini appears corrupt (contains NUL bytes): $IniPath" }
        }
        $rawText = [System.Text.Encoding]::UTF8.GetString($rawBytes)
        if ($rawText.Length -gt 0 -and $rawText[0] -eq [char]0xFEFF) { $rawText = $rawText.Substring(1) }
        foreach ($line in ($rawText -split "`r?`n")) {
            $tr = $line.Trim()
            if ([string]::IsNullOrWhiteSpace($tr) -or $tr.StartsWith(";") -or $tr.StartsWith("#")) { continue }
            if ($tr -match '^([^=]+?)\s*=\s*(.*)$') {
                $k = $Matches[1].Trim().ToLowerInvariant()
                $v = $Matches[2].Trim()
                if ($v -match '^([^;#]+)') { $v = $Matches[1].Trim() }
                $vals[$k] = $v
            }
        }
    }
    return [PSCustomObject]@{
        Exists = $exists
        Path   = $IniPath
        Values = $vals
    }
}

function Write-ControlsIniAtomic([string]$IniPath, [System.Collections.IDictionary]$Updates) {
    $dir = Split-Path -Parent $IniPath
    if ($dir -and -not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $existing = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $IniPath -PathType Leaf) {
        $rawBytes = [System.IO.File]::ReadAllBytes($IniPath)
        foreach ($b in $rawBytes) {
            if ($b -eq 0) { throw "Refusing to overwrite corrupt controls.ini containing NUL bytes: $IniPath" }
        }
        $rawText = [System.Text.Encoding]::UTF8.GetString($rawBytes)
        if ($rawText.Length -gt 0 -and $rawText[0] -eq [char]0xFEFF) { $rawText = $rawText.Substring(1) }
        foreach ($ln in ($rawText -split "`r?`n")) { $existing.Add($ln) }
        while ($existing.Count -gt 0 -and $existing[$existing.Count - 1] -eq "") { $existing.RemoveAt($existing.Count - 1) }
    } else {
        $existing.Add("; ButterCream Mouse & Keyboard Configuration (controls.ini)")
        $existing.Add("; Edited via ButterCream Launcher Visual Controls Editor")
        $existing.Add("")
    }

    $upd = New-Object 'System.Collections.Generic.Dictionary[string,string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($k in $Updates.Keys) { $upd[[string]$k] = [string]$Updates[$k] }
    $done = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $out = New-Object System.Collections.Generic.List[string]

    foreach ($ln in $existing) {
        $tr = $ln.Trim()
        if ($tr -match '^([^#;=][^=]*?)\s*=\s*(.*)$') {
            $k = $Matches[1].Trim()
            if ($upd.ContainsKey($k)) {
                $out.Add("$k = $($upd[$k])")
                [void]$done.Add($k)
                continue
            }
        }
        $out.Add($ln)
    }
    foreach ($kv in $upd.GetEnumerator()) {
        if (-not $done.Contains($kv.Key)) {
            $out.Add("$($kv.Key) = $($kv.Value)")
        }
    }

    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $tmp = $IniPath + ".tmp." + $PID
    [System.IO.File]::WriteAllText($tmp, (($out -join "`r`n") + "`r`n"), $utf8NoBom)
    for ($attempt = 0; $attempt -le 20; $attempt++) {
        try {
            Move-Item -LiteralPath $tmp -Destination $IniPath -Force -ErrorAction Stop
            return $true
        } catch {
            $ex = $_.Exception
            if ((($ex -is [System.UnauthorizedAccessException]) -or ($ex -is [System.IO.IOException])) -and $attempt -lt 20) {
                Start-Sleep -Milliseconds 25
                continue
            }
            if (Test-Path -LiteralPath $tmp -PathType Leaf) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            throw
        }
    }
    return $true
}

function Convert-KeyEventToIniToken([System.Windows.Forms.Keys]$KeyCode) {
    switch ($KeyCode) {
        ([System.Windows.Forms.Keys]::Space)      { return "SPACE" }
        ([System.Windows.Forms.Keys]::Return)     { return "ENTER" }
        ([System.Windows.Forms.Keys]::Back)       { return "BACKSPACE" }
        ([System.Windows.Forms.Keys]::Tab)        { return "TAB" }
        ([System.Windows.Forms.Keys]::Escape)     { return "ESC" }
        ([System.Windows.Forms.Keys]::Capital)    { return "CAPSLOCK" }
        ([System.Windows.Forms.Keys]::ShiftKey)   { return "SHIFT" }
        ([System.Windows.Forms.Keys]::LShiftKey)  { return "SHIFT" }
        ([System.Windows.Forms.Keys]::RShiftKey)  { return "SHIFT" }
        ([System.Windows.Forms.Keys]::ControlKey) { return "CTRL" }
        ([System.Windows.Forms.Keys]::LControlKey){ return "CTRL" }
        ([System.Windows.Forms.Keys]::RControlKey){ return "CTRL" }
        ([System.Windows.Forms.Keys]::Menu)       { return "ALT" }
        ([System.Windows.Forms.Keys]::LMenu)      { return "ALT" }
        ([System.Windows.Forms.Keys]::RMenu)      { return "ALT" }
        ([System.Windows.Forms.Keys]::Up)         { return "UP" }
        ([System.Windows.Forms.Keys]::Down)       { return "DOWN" }
        ([System.Windows.Forms.Keys]::Left)       { return "LEFT" }
        ([System.Windows.Forms.Keys]::Right)      { return "RIGHT" }
        ([System.Windows.Forms.Keys]::Add)        { return "NUMADD" }
        ([System.Windows.Forms.Keys]::Subtract)   { return "NUMSUBTRACT" }
        default {
            $s = $KeyCode.ToString().ToUpperInvariant()
            if ($s -match '^D(\d)$') { return $Matches[1] }
            if ($s -match '^NUMPAD(\d)$') { return ("NUM" + $Matches[1]) }
            return $s
        }
    }
}

function Split-BindingSlots([string]$RawVal) {
    if ([string]::IsNullOrWhiteSpace($RawVal) -or $RawVal.Trim().Equals("none", [System.StringComparison]::OrdinalIgnoreCase)) {
        return @("", "")
    }
    $parts = @($RawVal -split ',' | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ -and $_ -ne "NONE" })
    $s1 = if ($parts.Count -ge 1) { $parts[0] } else { "" }
    $s2 = if ($parts.Count -ge 2) { $parts[1] } else { "" }
    return @($s1, $s2)
}

function Test-ValidOverlayHotkey([string]$Token, [ValidateSet("menu", "panel")][string]$Role = "menu") {
    if ([string]::IsNullOrWhiteSpace($Token)) { return $false }
    $t = $Token.Trim().ToLowerInvariant()
    # F11 is strictly reserved for profiling/HDR (.lhdr) captures.
    if ($t -eq "f11") { return $false }
    $allowed = if ($Role -eq "panel") {
        @("f9", "f12", "home", "insert", "end", "pageup", "pagedown")
    } else {
        @("f10", "f12", "home", "insert", "end", "pageup", "pagedown")
    }
    return ($allowed -contains $t)
}

function Join-BindingSlots([string]$Slot1, [string]$Slot2) {
    $list = @()
    if (-not [string]::IsNullOrWhiteSpace($Slot1)) { $list += $Slot1.Trim().ToUpperInvariant() }
    if (-not [string]::IsNullOrWhiteSpace($Slot2) -and ($list -notcontains $Slot2.Trim().ToUpperInvariant())) { $list += $Slot2.Trim().ToUpperInvariant() }
    if ($list.Count -eq 0) { return "none" }
    return ($list -join ", ")
}

function Show-ControlsEditorDialog {
    param(
        $OwnerForm = $null,
        [string]$RootDir = "",
        [string]$ControlsIniPath = "",
        [string]$CaptureTo = ""
    )
    if ([string]::IsNullOrWhiteSpace($RootDir)) { $RootDir = Split-Path -Parent $PSScriptRoot }
    $iniPath = if (-not [string]::IsNullOrWhiteSpace($ControlsIniPath)) { $ControlsIniPath } else { Get-ControlsIniPath $RootDir }
    try {
        $loaded = Read-ControlsIni $iniPath
    } catch {
        [System.Windows.Forms.MessageBox]::Show($OwnerForm, $_.Exception.Message, "controls.ini Read Error", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return
    }
    $state = [ordered]@{}
    foreach ($k in $loaded.Values.Keys) { $state[$k] = $loaded.Values[$k] }

    # Official ButterCream Brand Palette
    $cBg       = [System.Drawing.Color]::FromArgb(18, 14, 12)     # #120E0C
    $cCard     = [System.Drawing.Color]::FromArgb(27, 21, 18)     # #1B1512
    $cSurf     = [System.Drawing.Color]::FromArgb(38, 30, 25)     # #261E19
    $cSel      = [System.Drawing.Color]::FromArgb(48, 36, 29)     # #30241D
    $cBorder   = [System.Drawing.Color]::FromArgb(62, 49, 41)     # #3E3129
    $cBorderHi = [System.Drawing.Color]::FromArgb(102, 81, 66)    # #665142
    $cGold     = [System.Drawing.Color]::FromArgb(244, 201, 122)  # #F4C97A
    $cBerry    = [System.Drawing.Color]::FromArgb(240, 110, 156)  # #F06E9C
    $cInk      = [System.Drawing.Color]::FromArgb(255, 245, 228)  # #FFF5E4
    $cMuted    = [System.Drawing.Color]::FromArgb(203, 185, 166)  # #CBB9A6
    $cInkGold  = [System.Drawing.Color]::FromArgb(26, 17, 12)     # #1A110C
    $cBtnPri   = [System.Drawing.Color]::FromArgb(64, 46, 35)     # #402E23
    $cOk       = [System.Drawing.Color]::FromArgb(110, 231, 168)  # #6EE7A8
    $cWarn     = [System.Drawing.Color]::FromArgb(245, 185, 66)   # #F5B942

    $fTit   = New-Object System.Drawing.Font("Segoe UI", 11, [System.Drawing.FontStyle]::Bold)
    $fBtn   = New-Object System.Drawing.Font("Segoe UI", 9, [System.Drawing.FontStyle]::Bold)
    $fSmall = New-Object System.Drawing.Font("Segoe UI", 8.5)
    $fKey   = New-Object System.Drawing.Font("Segoe UI", 7.5, [System.Drawing.FontStyle]::Bold)

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "ButterCream Visual Controls Editor (controls.ini)"
    $dlg.AutoScaleDimensions = New-Object System.Drawing.SizeF(96, 96)
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
    $dlg.ClientSize = New-Object System.Drawing.Size(920, 660)
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterParent
    $dlg.BackColor = $cBg
    $dlg.ForeColor = $cInk
    $dlg.KeyPreview = $true
    if ($OwnerForm -and $OwnerForm.Icon) { $dlg.Icon = $OwnerForm.Icon }
    if (Get-Command Enable-DarkTitleBar -ErrorAction SilentlyContinue) { Enable-DarkTitleBar $dlg }

    # Signature 3px gradient bar
    $topBar = New-Object System.Windows.Forms.Panel
    $topBar.Location = New-Object System.Drawing.Point(0, 0); $topBar.Size = New-Object System.Drawing.Size(920, 3)
    $topBar.Add_Paint({
        param($s, $e)
        $r = New-Object System.Drawing.Rectangle(0, 0, $s.Width, $s.Height)
        $br = New-Object System.Drawing.Drawing2D.LinearGradientBrush($r, $cGold, $cBerry, 0.0)
        try { $e.Graphics.FillRectangle($br, $r) } finally { $br.Dispose() }
    })
    $dlg.Controls.Add($topBar)

    $lblTit = New-Object System.Windows.Forms.Label
    $lblTit.UseMnemonic = $false
    $lblTit.Text = "VISUAL KEYBOARD & MOUSE BINDINGS (controls.ini)"
    $lblTit.Font = $fTit; $lblTit.ForeColor = $cGold
    $lblTit.Location = New-Object System.Drawing.Point(18, 12); $lblTit.AutoSize = $true
    $dlg.Controls.Add($lblTit)

    $lblProf = New-Object System.Windows.Forms.Label
    $lblProf.Text = "Profile:"; $lblProf.Font = $fBtn; $lblProf.ForeColor = $cMuted
    $lblProf.Location = New-Object System.Drawing.Point(568, 15); $lblProf.Size = New-Object System.Drawing.Size(54, 20)
    $dlg.Controls.Add($lblProf)

    $cmbProfile = New-Object System.Windows.Forms.ComboBox
    $cmbProfile.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $cmbProfile.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $cmbProfile.Location = New-Object System.Drawing.Point(624, 12); $cmbProfile.Size = New-Object System.Drawing.Size(136, 24)
    $cmbProfile.Font = $fSmall; $cmbProfile.BackColor = $cSurf; $cmbProfile.ForeColor = $cInk
    foreach ($pOpt in @("classic", "modern", "custom")) { [void]$cmbProfile.Items.Add($pOpt) }
    $curProf = ([string]$state["profile"]).ToLowerInvariant()
    $cmbProfile.SelectedIndex = [Math]::Max(0, $cmbProfile.Items.IndexOf($curProf))
    $dlg.Controls.Add($cmbProfile)

    $btnResetProf = New-Object System.Windows.Forms.Button
    $btnResetProf.Text = "Reset to Profile"
    $btnResetProf.Font = $fSmall
    $btnResetProf.Location = New-Object System.Drawing.Point(768, 11); $btnResetProf.Size = New-Object System.Drawing.Size(134, 26)
    $btnResetProf.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnResetProf.FlatAppearance.BorderColor = $cBorder
    $btnResetProf.BackColor = $cSurf; $btnResetProf.ForeColor = $cInk
    $btnResetProf.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnResetProf)

    # Visual Keyboard + Mouse Diagram Canvas (Gold = bound on current tab, Berry = bound on another tab)
    $pnlKbd = New-Object System.Windows.Forms.Panel
    $pnlKbd.Location = New-Object System.Drawing.Point(18, 44)
    $pnlKbd.Size = New-Object System.Drawing.Size(884, 198)
    $pnlKbd.BackColor = $cCard
    $pnlKbd.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlKbd.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"Instance,NonPublic").SetValue($pnlKbd, $true)
    $dlg.Controls.Add($pnlKbd)

    $script:ctrlActiveTab = "foot"
    $script:ctrlCapture = $null # @{ Key = ...; Slot = 0|1; Button = ... }

    # Keyboard row geometry (token, label, width units)
    $kbdRows = @(
        @(@("ESC","Esc",1.1), @("1","1",1), @("2","2",1), @("3","3",1), @("4","4",1), @("5","5",1), @("6","6",1), @("7","7",1), @("8","8",1), @("9","9",1), @("0","0",1), @("BACKSPACE","Bksp",2.0)),
        @(@("TAB","Tab",1.5), @("Q","Q",1), @("W","W",1), @("E","E",1), @("R","R",1), @("T","T",1), @("Y","Y",1), @("U","U",1), @("I","I",1), @("O","O",1), @("P","P",1), @("ENTER","Enter",1.6)),
        @(@("CAPSLOCK","Caps",1.8), @("A","A",1), @("S","S",1), @("D","D",1), @("F","F",1), @("G","G",1), @("H","H",1), @("J","J",1), @("K","K",1), @("L","L",1), @("UP","Up",1.1), @("NUM8","N8",1.2)),
        @(@("SHIFT","Shift",2.2), @("Z","Z",1), @("X","X",1), @("C","C",1), @("V","V",1), @("B","B",1), @("N","N",1), @("M","M",1), @("LEFT","Lt",1.0), @("DOWN","Dn",1.0), @("RIGHT","Rt",1.0)),
        @(@("CTRL","Ctrl",1.5), @("ALT","Alt",1.5), @("SPACE","Space",5.6), @("NUM4","N4",1.1), @("NUM5","N5",1.1), @("NUM6","N6",1.1), @("NUM0","N0",1.2))
    )
    $mouseBtns = @(
        @{ Tok = "MOUSE1"; Label = "LMB (Mouse1)"; X = 738; Y = 16;  W = 64; H = 56 },
        @{ Tok = "MOUSE2"; Label = "RMB (Mouse2)"; X = 806; Y = 16;  W = 64; H = 56 },
        @{ Tok = "MOUSE3"; Label = "Wheel (M3)";   X = 772; Y = 78;  W = 64; H = 30 },
        @{ Tok = "MOUSE4"; Label = "Back (M4)";    X = 738; Y = 114; W = 64; H = 34 },
        @{ Tok = "MOUSE5"; Label = "Fwd (M5)";     X = 806; Y = 114; W = 64; H = 34 }
    )

    $getBoundTokenSets = {
        $curSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        $othSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($tab in $script:ControlsTabs) {
            foreach ($it in $tab.Items) {
                $slots = Split-BindingSlots ([string]$state[$it.Key])
                foreach ($tok in $slots) {
                    if ([string]::IsNullOrWhiteSpace($tok)) { continue }
                    if ($tab.Id -eq $script:ctrlActiveTab) { [void]$curSet.Add($tok) } else { [void]$othSet.Add($tok) }
                }
            }
        }
        return [PSCustomObject]@{ Current = $curSet; Other = $othSet }
    }

    $pnlKbd.Add_Paint({
        param($s, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::ClearTypeGridFit
        $sets = & $getBoundTokenSets

        $bSurf = New-Object System.Drawing.SolidBrush($cSurf)
        $bGold = New-Object System.Drawing.SolidBrush($cGold)
        $bSel  = New-Object System.Drawing.SolidBrush($cSel)
        $bInk  = New-Object System.Drawing.SolidBrush($cInk)
        $bInkG = New-Object System.Drawing.SolidBrush($cInkGold)
        $bMut  = New-Object System.Drawing.SolidBrush($cMuted)
        $pBdr  = New-Object System.Drawing.Pen($cBorder, 1)
        $pGold = New-Object System.Drawing.Pen($cGold, 1.5)
        $pBry  = New-Object System.Drawing.Pen($cBerry, 1.5)
        $fmt   = New-Object System.Drawing.StringFormat
        $fmt.Alignment = [System.Drawing.StringAlignment]::Center
        $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
        try {
            $u = 50.0; $kh = 30; $gap = 4; $y0 = 12
            for ($r = 0; $r -lt $kbdRows.Count; $r++) {
                $x = 14.0
                $y = $y0 + ($r * ($kh + $gap))
                foreach ($kdef in $kbdRows[$r]) {
                    $tok = $kdef[0]; $lbl = $kdef[1]; $kw = [int]([double]$kdef[2] * $u)
                    $rect = New-Object System.Drawing.Rectangle([int]$x, $y, $kw, $kh)
                    $rectF = New-Object System.Drawing.RectangleF([single]$rect.X, [single]$rect.Y, [single]$rect.Width, [single]$rect.Height)
                    $inCur = $sets.Current.Contains($tok)
                    $inOth = $sets.Other.Contains($tok)
                    if ($inCur) {
                        $g.FillRectangle($bGold, $rect)
                        $g.DrawRectangle($pGold, $rect)
                        $g.DrawString($lbl, $fKey, $bInkG, $rectF, $fmt)
                    } elseif ($inOth) {
                        $g.FillRectangle($bSel, $rect)
                        $g.DrawRectangle($pBry, $rect)
                        $g.DrawString($lbl, $fKey, $bInk, $rectF, $fmt)
                    } else {
                        $g.FillRectangle($bSurf, $rect)
                        $g.DrawRectangle($pBdr, $rect)
                        $g.DrawString($lbl, $fKey, $bMut, $rectF, $fmt)
                    }
                    $x += ($kw + $gap)
                }
            }
            # Mouse diagram
            foreach ($mb in $mouseBtns) {
                $rect = New-Object System.Drawing.Rectangle($mb.X, $mb.Y, $mb.W, $mb.H)
                $rectF = New-Object System.Drawing.RectangleF([single]$rect.X, [single]$rect.Y, [single]$rect.Width, [single]$rect.Height)
                $inCur = $sets.Current.Contains($mb.Tok)
                $inOth = $sets.Other.Contains($mb.Tok)
                if ($inCur) {
                    $g.FillRectangle($bGold, $rect); $g.DrawRectangle($pGold, $rect)
                    $g.DrawString($mb.Label, $fKey, $bInkG, $rectF, $fmt)
                } elseif ($inOth) {
                    $g.FillRectangle($bSel, $rect); $g.DrawRectangle($pBry, $rect)
                    $g.DrawString($mb.Label, $fKey, $bInk, $rectF, $fmt)
                } else {
                    $g.FillRectangle($bSurf, $rect); $g.DrawRectangle($pBdr, $rect)
                    $g.DrawString($mb.Label, $fKey, $bMut, $rectF, $fmt)
                }
            }
            # Legend
            $g.FillRectangle($bGold, 738, 160, 12, 12)
            $g.DrawString("This Tab", $fSmall, $bInk, 754, 158)
            $g.FillRectangle($bSel, 814, 160, 12, 12); $g.DrawRectangle($pBry, 814, 160, 12, 12)
            $g.DrawString("Other", $fSmall, $bMut, 830, 158)
        } finally {
            $fmt.Dispose(); $pBry.Dispose(); $pGold.Dispose(); $pBdr.Dispose()
            $bMut.Dispose(); $bInkG.Dispose(); $bInk.Dispose(); $bSel.Dispose(); $bGold.Dispose(); $bSurf.Dispose()
        }
    })

    # Category Tab Buttons
    $tabButtons = @{}
    $tabDefs = @(
        @{ Id = "foot";    Label = "On Foot" },
        @{ Id = "vehicle"; Label = "Vehicle" },
        @{ Id = "flight";  Label = "Flight" },
        @{ Id = "menus";   Label = "Menus & D-Pad" },
        @{ Id = "mouse";   Label = "Mouse & Sensitivity" },
        @{ Id = "fixed";   Label = "ButterCream Keys" }
    )
    $tx = 18
    foreach ($td in $tabDefs) {
        $tb = New-Object System.Windows.Forms.Button
        $tb.UseMnemonic = $false
        $tb.Text = $td.Label
        $tb.Font = $fBtn
        $tb.Tag = $td.Id
        $tb.Location = New-Object System.Drawing.Point($tx, 250)
        $tb.Size = New-Object System.Drawing.Size(142, 30)
        $tb.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $tb.Cursor = [System.Windows.Forms.Cursors]::Hand
        $dlg.Controls.Add($tb)
        $tabButtons[$td.Id] = $tb
        $tx += 148
    }

    # Scrollable binding list panel
    $pnlRows = New-Object System.Windows.Forms.Panel
    $pnlRows.Location = New-Object System.Drawing.Point(18, 286)
    $pnlRows.Size = New-Object System.Drawing.Size(884, 308)
    $pnlRows.BackColor = $cCard
    $pnlRows.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $pnlRows.AutoScroll = $true
    $pnlRows.GetType().GetProperty("DoubleBuffered", [System.Reflection.BindingFlags]"Instance,NonPublic").SetValue($pnlRows, $true)
    $dlg.Controls.Add($pnlRows)

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.UseMnemonic = $false
    $lblStatus.Font = $fSmall; $lblStatus.ForeColor = $cMuted
    $lblStatus.Text = "Click any key slot to bind (press any key or mouse button, Backspace to clear, Esc to cancel)."
    $lblStatus.Location = New-Object System.Drawing.Point(18, 602); $lblStatus.Size = New-Object System.Drawing.Size(560, 22)
    $dlg.Controls.Add($lblStatus)

    $btnSaveCtrl = New-Object System.Windows.Forms.Button
    $btnSaveCtrl.Text = "Save controls.ini"
    $btnSaveCtrl.Font = $fBtn
    $btnSaveCtrl.Location = New-Object System.Drawing.Point(614, 608); $btnSaveCtrl.Size = New-Object System.Drawing.Size(166, 36)
    $btnSaveCtrl.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnSaveCtrl.FlatAppearance.BorderSize = 0
    $btnSaveCtrl.BackColor = $cGold; $btnSaveCtrl.ForeColor = $cInkGold
    $btnSaveCtrl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $dlg.Controls.Add($btnSaveCtrl)

    $btnCloseCtrl = New-Object System.Windows.Forms.Button
    $btnCloseCtrl.Text = "Close"
    $btnCloseCtrl.Font = $fBtn
    $btnCloseCtrl.Location = New-Object System.Drawing.Point(790, 608); $btnCloseCtrl.Size = New-Object System.Drawing.Size(112, 36)
    $btnCloseCtrl.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $btnCloseCtrl.FlatAppearance.BorderColor = $cBorder
    $btnCloseCtrl.BackColor = $cSurf; $btnCloseCtrl.ForeColor = $cInk
    $btnCloseCtrl.Cursor = [System.Windows.Forms.Cursors]::Hand
    $btnCloseCtrl.Add_Click({ $dlg.Close() })
    $dlg.Controls.Add($btnCloseCtrl)

    $applyCapturedToken = {
        param([string]$Token)
        if (-not $script:ctrlCapture) { return }
        $cap = $script:ctrlCapture
        $script:ctrlCapture = $null
        $slots = Split-BindingSlots ([string]$state[$cap.Key])

        # Check conflict in same tab
        if (-not [string]::IsNullOrWhiteSpace($Token)) {
            $curTabObj = $script:ControlsTabs | Where-Object { $_.Id -eq $script:ctrlActiveTab } | Select-Object -First 1
            if ($curTabObj) {
                foreach ($other in $curTabObj.Items) {
                    if ($other.Key -eq $cap.Key) { continue }
                    $oSlots = Split-BindingSlots ([string]$state[$other.Key])
                    if ($oSlots -contains $Token) {
                        $swapAns = [System.Windows.Forms.MessageBox]::Show(
                            $dlg,
                            "'$Token' is already bound to '$($other.Label)' in this tab.`r`n`r`nYes = Swap bindings`r`nNo  = Keep both bound to '$Token'",
                            "Duplicate Key Binding",
                            [System.Windows.Forms.MessageBoxButtons]::YesNo,
                            [System.Windows.Forms.MessageBoxIcon]::Question
                        )
                        if ($swapAns -eq [System.Windows.Forms.DialogResult]::Yes) {
                            $oldTok = $slots[$cap.Slot]
                            $newOS0 = if ($oSlots[0] -eq $Token) { $oldTok } else { $oSlots[0] }
                            $newOS1 = if ($oSlots[1] -eq $Token) { $oldTok } else { $oSlots[1] }
                            $state[$other.Key] = Join-BindingSlots $newOS0 $newOS1
                        }
                        break
                    }
                }
            }
        }

        $slots[$cap.Slot] = $Token
        $state[$cap.Key] = Join-BindingSlots $slots[0] $slots[1]
        $state["profile"] = "custom"
        $cmbProfile.SelectedIndex = 2
        $lblStatus.Text = "Updated '$($cap.Key)' = $($state[$cap.Key]) (unsaved - click Save controls.ini)."
        $lblStatus.ForeColor = $cWarn
        & $renderTab $script:ctrlActiveTab
        $pnlKbd.Invalidate()
    }

    $dlg.Add_KeyDown({
        param($s, $e)
        if (-not $script:ctrlCapture) { return }
        $e.Handled = $true; $e.SuppressKeyPress = $true
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Escape) {
            $script:ctrlCapture = $null
            $lblStatus.Text = "Rebind cancelled."
            $lblStatus.ForeColor = $cMuted
            & $renderTab $script:ctrlActiveTab
            return
        }
        if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Back) {
            & $applyCapturedToken ""
            return
        }
        $tok = Convert-KeyEventToIniToken $e.KeyCode
        & $applyCapturedToken $tok
    })

    $renderTab = {
        param([string]$TabId)
        $script:ctrlActiveTab = $TabId
        foreach ($id in $tabButtons.Keys) {
            $b = $tabButtons[$id]
            if ($id -eq $TabId) {
                $b.BackColor = $cGold; $b.ForeColor = $cInkGold; $b.FlatAppearance.BorderColor = $cGold
            } else {
                $b.BackColor = $cSurf; $b.ForeColor = $cMuted; $b.FlatAppearance.BorderColor = $cBorder
            }
        }
        $pnlRows.SuspendLayout()
        try {
            $pnlRows.Controls.Clear()
            if ($TabId -eq "mouse") {
                $my = 12
                $numDefs = @(
                    @{ Key = "sensitivity";      Label = "Look Sensitivity (0.1 - 5.0)";       Min = 0.1; Max = 5.0;  Inc = 0.1; Dec = 2 },
                    @{ Key = "ads_sensitivity";  Label = "Aim (ADS) Sensitivity (0.1 - 2.0)";  Min = 0.1; Max = 2.0;  Inc = 0.1; Dec = 2 },
                    @{ Key = "walk_scale";       Label = "Slow Walk Scale (0.1 - 1.0)";        Min = 0.1; Max = 1.0;  Inc = 0.05; Dec = 2 },
                    @{ Key = "stick_drag_range"; Label = "Puzzle Drag Range (50 - 5000)";      Min = 50;  Max = 5000; Inc = 25;  Dec = 0 }
                )
                foreach ($nd in $numDefs) {
                    $lb = New-Object System.Windows.Forms.Label
                    $lb.Text = $nd.Label; $lb.Font = $fBtn; $lb.ForeColor = $cInk
                    $lb.Location = New-Object System.Drawing.Point(16, ($my + 3)); $lb.Size = New-Object System.Drawing.Size(280, 20)
                    $pnlRows.Controls.Add($lb)

                    $num = New-Object System.Windows.Forms.NumericUpDown
                    $num.DecimalPlaces = $nd.Dec
                    $num.Minimum = [decimal]$nd.Min; $num.Maximum = [decimal]$nd.Max; $num.Increment = [decimal]$nd.Inc
                    $curD = [decimal]$nd.Min
                    try { $curD = [decimal]::Parse([string]$state[$nd.Key], [System.Globalization.CultureInfo]::InvariantCulture) } catch {}
                    $num.Value = [Math]::Max($num.Minimum, [Math]::Min($num.Maximum, $curD))
                    $num.Location = New-Object System.Drawing.Point(304, $my); $num.Size = New-Object System.Drawing.Size(110, 24)
                    $num.BackColor = $cSurf; $num.ForeColor = $cInk
                    $num.Tag = $nd.Key
                    $num.Add_ValueChanged({
                        $k = [string]$this.Tag
                        $state[$k] = $this.Value.ToString([System.Globalization.CultureInfo]::InvariantCulture)
                        $lblStatus.Text = "Updated '$k' = $($state[$k]) (unsaved)."
                        $lblStatus.ForeColor = $cWarn
                    })
                    $pnlRows.Controls.Add($num)
                    $my += 36
                }
                $chkDefs = @(
                    @{ Key = "invert_y";            Label = "Invert Vertical Look (invert_y)" },
                    @{ Key = "wheel_invert";        Label = "Invert Mouse Wheel (wheel_invert)" },
                    @{ Key = "keyboard_driving";    Label = "Keyboard Driving WASD + Space Handbrake (keyboard_driving)" },
                    @{ Key = "vehicle_auto_center"; Label = "Vehicle Camera Auto-Center (vehicle_auto_center)" },
                    @{ Key = "lmb_melee";           Label = "Unarmed Left-Click Melee Punch (lmb_melee)" },
                    @{ Key = "flight_mouse";        Label = "Fly Aircraft with Mouse Pitch/Roll (flight_mouse)" }
                )
                $cy = 14
                foreach ($cd in $chkDefs) {
                    $cb = New-Object System.Windows.Forms.CheckBox
                    $cb.UseMnemonic = $false
                    $cb.Text = $cd.Label; $cb.Font = $fSmall; $cb.ForeColor = $cInk
                    $cb.Location = New-Object System.Drawing.Point(444, $cy); $cb.Size = New-Object System.Drawing.Size(420, 24)
                    $cb.Checked = (([string]$state[$cd.Key]).Trim() -in @("1", "true", "on"))
                    $cb.Tag = $cd.Key
                    $cb.Add_CheckedChanged({
                        $k = [string]$this.Tag
                        $state[$k] = if ($this.Checked) { "1" } else { "0" }
                        $lblStatus.Text = "Updated '$k' = $($state[$k]) (unsaved)."
                        $lblStatus.ForeColor = $cWarn
                    })
                    $pnlRows.Controls.Add($cb)
                    $cy += 34
                }
            } elseif ($TabId -eq "fixed") {
                $fixedList = @(
                    @("F7",          "Toggle First-Person / Third-Person Camera"),
                    @("F9",          "Toggle ButterCream Performance Overlay (Off / Sleek / Full)"),
                    @("F10",         "Open / Close ButterCream In-Game Settings Menu"),
                    @("F11",         "Capture Screenshot (+ .lhdr HDR Calibration Capture when HDR active)"),
                    @("Guide / LB+RB+View", "Toggle F10 Settings Menu (Xbox / PS / Switch Home)"),
                    @("Start + Select", "Toggle VIper Mod Menu (when VIper is active)"),
                    @("Alt + Enter", "Toggle Windowed / Borderless Fullscreen")
                )
                $fy = 14
                foreach ($fx in $fixedList) {
                    $r = New-Object System.Windows.Forms.Panel
                    $r.Location = New-Object System.Drawing.Point(12, $fy); $r.Size = New-Object System.Drawing.Size(840, 34)
                    $r.BackColor = $cSurf
                    $kL = New-Object System.Windows.Forms.Label
                    $kL.Text = $fx[0]; $kL.Font = $fBtn; $kL.ForeColor = $cGold
                    $kL.Location = New-Object System.Drawing.Point(12, 8); $kL.Size = New-Object System.Drawing.Size(140, 18)
                    $dL = New-Object System.Windows.Forms.Label
                    $dL.Text = $fx[1]; $dL.Font = $fSmall; $dL.ForeColor = $cInk
                    $dL.Location = New-Object System.Drawing.Point(160, 8); $dL.Size = New-Object System.Drawing.Size(660, 18)
                    $r.Controls.Add($kL); $r.Controls.Add($dL)
                    $pnlRows.Controls.Add($r)
                    $fy += 40
                }
            } else {
                $tabObj = $script:ControlsTabs | Where-Object { $_.Id -eq $TabId } | Select-Object -First 1
                $ry = 8
                for ($i = 0; $i -lt $tabObj.Items.Count; $i++) {
                    $it = $tabObj.Items[$i]
                    $slots = Split-BindingSlots ([string]$state[$it.Key])
                    $col = $i % 2
                    $rx = if ($col -eq 0) { 10 } else { 442 }

                    $row = New-Object System.Windows.Forms.Panel
                    $row.Location = New-Object System.Drawing.Point($rx, $ry)
                    $row.Size = New-Object System.Drawing.Size(422, 32)
                    $row.BackColor = $cBg

                    $lb = New-Object System.Windows.Forms.Label
                    $lb.UseMnemonic = $false; $lb.AutoEllipsis = $true
                    $lb.Text = $it.Label; $lb.Font = $fSmall; $lb.ForeColor = $cInk
                    $lb.Location = New-Object System.Drawing.Point(8, 7); $lb.Size = New-Object System.Drawing.Size(196, 18)
                    $row.Controls.Add($lb)

                    for ($slotIdx = 0; $slotIdx -lt 2; $slotIdx++) {
                        $b = New-Object System.Windows.Forms.Button
                        $b.UseMnemonic = $false
                        $tokVal = $slots[$slotIdx]
                        $b.Text = if ($tokVal) { $tokVal } else { "--" }
                        $b.Font = $fKey
                        $b.Location = New-Object System.Drawing.Point((208 + ($slotIdx * 104)), 4)
                        $b.Size = New-Object System.Drawing.Size(98, 24)
                        $b.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
                        $b.FlatAppearance.BorderColor = if ($tokVal) { $cBorderHi } else { $cBorder }
                        $b.BackColor = if ($tokVal) { $cSel } else { $cSurf }
                        $b.ForeColor = if ($tokVal) { $cGold } else { $cMuted }
                        $b.Cursor = [System.Windows.Forms.Cursors]::Hand
                        $b.Tag = [PSCustomObject]@{ Key = $it.Key; Slot = $slotIdx }
                        $b.Add_Click({
                            param($sender, $ev)
                            $meta = $sender.Tag
                            $script:ctrlCapture = [PSCustomObject]@{ Key = $meta.Key; Slot = $meta.Slot; Button = $sender }
                            $sender.BackColor = $cBerry
                            $sender.ForeColor = $cInk
                            $sender.Text = "Press key..."
                            $lblStatus.Text = "Listening for '$($meta.Key)' slot $($meta.Slot + 1) - press a key, click M3/M4/M5, Backspace to clear, or Esc to cancel."
                            $lblStatus.ForeColor = $cBerry
                        })
                        $b.Add_MouseUp({
                            param($sender, $ev)
                            if (-not $script:ctrlCapture) { return }
                            $mTok = switch ($ev.Button) {
                                ([System.Windows.Forms.MouseButtons]::Middle)   { "MOUSE3" }
                                ([System.Windows.Forms.MouseButtons]::XButton1) { "MOUSE4" }
                                ([System.Windows.Forms.MouseButtons]::XButton2) { "MOUSE5" }
                                ([System.Windows.Forms.MouseButtons]::Right)    { "MOUSE2" }
                                default { "" }
                            }
                            if ($mTok) { & $applyCapturedToken $mTok }
                        })
                        $row.Controls.Add($b)
                    }
                    $pnlRows.Controls.Add($row)
                    if ($col -eq 1 -or $i -eq ($tabObj.Items.Count - 1)) { $ry += 36 }
                }
            }
        } finally {
            $pnlRows.ResumeLayout($true)
        }
        $pnlKbd.Invalidate()
    }

    foreach ($id in $tabButtons.Keys) {
        $tabButtons[$id].Add_Click({
            param($s, $e)
            $script:ctrlCapture = $null
            & $renderTab ([string]$s.Tag)
        })
    }

    $btnResetProf.Add_Click({
        $picked = [string]$cmbProfile.SelectedItem
        foreach ($k in $script:ControlsClassicDefaults.Keys) { $state[$k] = $script:ControlsClassicDefaults[$k] }
        if ($picked -eq "modern") {
            foreach ($k in $script:ControlsModernDefaults.Keys) { $state[$k] = $script:ControlsModernDefaults[$k] }
        }
        $state["profile"] = if ($picked -eq "modern") { "modern" } else { "classic" }
        $lblStatus.Text = "Reset bindings to '$($state['profile'])' defaults (click Save controls.ini to write)."
        $lblStatus.ForeColor = $cWarn
        & $renderTab $script:ctrlActiveTab
    })

    $btnSaveCtrl.Add_Click({
        $running = @(Get-Process -Name "ButterCream", "ButterCream-diag", "larp", "larp-diag" -ErrorAction SilentlyContinue)
        if ($running.Count -gt 0) {
            [System.Windows.Forms.MessageBox]::Show($dlg, "Close the running game before saving controls.ini from the launcher (or edit live in F10 -> Controls).", "Game Is Running", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
            return
        }
        try {
            [void](Write-ControlsIniAtomic -IniPath $iniPath -Updates $state)
            $lblStatus.Text = "Saved controls.ini ($iniPath)!"
            $lblStatus.ForeColor = $cOk
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dlg, "Could not save controls.ini: $($_.Exception.Message)", "Save Failed", [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        }
    })

    & $renderTab "foot"

    if (-not [string]::IsNullOrWhiteSpace($CaptureTo)) {
        $dlg.Add_Shown({
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 120
            $bmp = New-Object System.Drawing.Bitmap($dlg.Width, $dlg.Height)
            $dlg.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $dlg.Width, $dlg.Height)))
            $bmp.Save($CaptureTo, [System.Drawing.Imaging.ImageFormat]::Png)
            $bmp.Dispose()
            $dlg.Close()
        })
    }
    if ($OwnerForm) { [void]$dlg.ShowDialog($OwnerForm) } else { [void]$dlg.ShowDialog() }
    $dlg.Dispose()
}
