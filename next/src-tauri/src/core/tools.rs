use crate::core::ini::{read_ini_sections, write_ini_updates_atomic};
use crate::core::saves::SAVE_TITLE_ID;
use chrono::Utc;
use serde::Serialize;
use std::collections::BTreeMap;
use std::io::Write;
use std::path::Path;
use zip::write::SimpleFileOptions;
use zip::ZipWriter;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LhdrFileInfo {
    pub name: String,
    pub path: String,
    pub size_bytes: u64,
    pub width: u32,
    pub height: u32,
    pub game_nits: f32,
    pub peak_nits: f32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LogTailInfo {
    pub name: String,
    pub path: String,
    pub exists: bool,
    pub lines: Vec<String>,
}

pub fn controls_ini_path(root: &Path) -> std::path::PathBuf {
    if let Ok(p) = std::env::var("LARP_CONTROLS_INI") {
        if !p.trim().is_empty() {
            return std::path::PathBuf::from(p);
        }
    }
    root.join("controls.ini")
}

/// Exact Classic defaults matching `launcher/bin/controls-editor.ps1`.
pub fn default_controls() -> BTreeMap<String, String> {
    [
        ("profile", "classic"),
        ("sensitivity", "1.0"),
        ("ads_sensitivity", "1.0"),
        ("walk_scale", "0.4"),
        ("stick_drag_range", "400"),
        ("invert_y", "0"),
        ("wheel_invert", "0"),
        ("vehicle_auto_center", "1"),
        ("keyboard_driving", "1"),
        ("lmb_melee", "0"),
        ("flight_mouse", "0"),
        ("move_up", "W"),
        ("move_down", "S"),
        ("move_left", "A"),
        ("move_right", "D"),
        ("sprint", "SPACE"),
        ("confirm", "ENTER"),
        ("jump", "B"),
        ("reload", "CTRL"),
        ("cancel", "BACKSPACE"),
        ("enter_vehicle", "F, E"),
        ("interact", "none"),
        ("weapon_wheel", "TAB"),
        ("cover", "Q, MOUSE3"),
        ("crouch", "SHIFT"),
        ("look_behind", "C"),
        ("focus", "CAPSLOCK"),
        ("view", "V, M"),
        ("menu", "ESC"),
        ("pause", "P"),
        ("map", "none"),
        ("right_stick_mouse", "ALT"),
        ("handbrake", "SPACE"),
        ("aim_key", "Z"),
        ("shoot_key", "X"),
        ("dpad_up", "UP, T"),
        ("dpad_down", "DOWN"),
        ("dpad_left", "LEFT"),
        ("dpad_right", "RIGHT"),
        ("horn", "G"),
        ("radio_wheel", "Q"),
        ("headlights", "H"),
        ("walk", "G"),
        ("left_stick_drag", "MOUSE4"),
        ("right_stick_drag", "R, MOUSE5"),
        ("flight_throttle_up", "NUMADD"),
        ("flight_throttle_down", "NUMSUBTRACT"),
        ("flight_yaw_left", "Q, NUM7"),
        ("flight_yaw_right", "E, NUM9"),
        ("flight_pitch_down", "W, NUM8"),
        ("flight_pitch_up", "S, NUM5"),
        ("flight_roll_left", "A, NUM4"),
        ("flight_roll_right", "D, NUM6"),
        ("flight_fire", "SPACE, NUM0"),
        ("flight_gear", "G"),
    ]
    .iter()
    .map(|(k, v)| ((*k).to_string(), (*v).to_string()))
    .collect()
}

/// Modern override patch matching `controls-editor.ps1::$ControlsModernDefaults`.
pub fn modern_controls_patch() -> BTreeMap<String, String> {
    [
        ("profile", "modern"),
        ("sprint", "SHIFT"),
        ("jump", "SPACE"),
        ("crouch", "CTRL"),
        ("reload", "R"),
        ("enter_vehicle", "F"),
        ("interact", "E"),
        ("cover", "Q, MOUSE3"),
        ("weapon_wheel", "TAB"),
        ("handbrake", "SPACE"),
    ]
    .iter()
    .map(|(k, v)| ((*k).to_string(), (*v).to_string()))
    .collect()
}

pub fn read_controls(root: &Path) -> Result<BTreeMap<String, String>, String> {
    let mut vals = default_controls();
    let sections = read_ini_sections(&controls_ini_path(root))?;
    if let Some(flat) = sections.get("") {
        for (k, v) in flat {
            vals.insert(k.clone(), v.clone());
        }
    }
    Ok(vals)
}

pub fn save_controls(root: &Path, updates: BTreeMap<String, String>) -> Result<(), String> {
    // Enforce F11 reservation (profiling/HDR capture only).
    for key in ["menu_key", "panel_key"] {
        if let Some(val) = updates.get(key) {
            if val.trim().eq_ignore_ascii_case("f11") {
                return Err("F11 is reserved for screenshots & HDR (.lhdr) captures.".to_string());
            }
        }
    }
    write_ini_updates_atomic(&controls_ini_path(root), "", &updates)
}

pub fn read_log_tail(root: &Path, file_name: &str, max_lines: usize) -> LogTailInfo {
    let safe_leaf = match file_name {
        "play.log" | "precompile-last.log" => file_name,
        _ => "play.log",
    };
    let path = root.join("logs").join(safe_leaf);
    if !path.is_file() {
        return LogTailInfo {
            name: safe_leaf.to_string(),
            path: path.to_string_lossy().to_string(),
            exists: false,
            lines: Vec::new(),
        };
    }
    let text = std::fs::read_to_string(&path).unwrap_or_default();
    let all: Vec<&str> = text.lines().collect();
    let start = all.len().saturating_sub(max_lines);
    LogTailInfo {
        name: safe_leaf.to_string(),
        path: path.to_string_lossy().to_string(),
        exists: true,
        lines: all[start..].iter().map(|s| redact_privacy(s)).collect(),
    }
}

pub fn redact_privacy(text: &str) -> String {
    let mut out = text.to_string();
    if let Ok(prof) = std::env::var("USERPROFILE") {
        if !prof.is_empty() {
            out = out.replace(&prof, "C:\\Users\\<USER>");
            out = out.replace(&prof.replace('\\', "/"), "C:/Users/<USER>");
        }
    }
    if let Ok(user) = std::env::var("USERNAME") {
        if user.len() >= 3 {
            out = out.replace(&format!("\\Users\\{user}\\"), "\\Users\\<USER>\\");
            out = out.replace(&format!("/Users/{user}/"), "/Users/<USER>/");
        }
    }
    if let Ok(host) = std::env::var("COMPUTERNAME") {
        if host.len() >= 3 {
            out = out.replace(&host, "<HOST>");
        }
    }
    let mut cleaned_lines = Vec::new();
    for line in out.lines() {
        let low = line.to_ascii_lowercase();
        if low.contains("larp_owned")
            || low.contains("store_id")
            || low.contains("product_id")
            || low.contains("entitlement")
            || low.contains("api_key=")
            || low.contains("authorization:")
            || low.contains("bearer ")
        {
            if let Some((k, _)) = line.split_once('=') {
                cleaned_lines.push(format!("{k}=[REDACTED]"));
            } else if let Some((k, _)) = line.split_once(':') {
                cleaned_lines.push(format!("{k}: [REDACTED]"));
            } else {
                cleaned_lines.push("[REDACTED]".to_string());
            }
        } else {
            cleaned_lines.push(line.to_string());
        }
    }
    cleaned_lines.join("\n")
}

/// Lightweight privacy-scrubbed bug-report zip (NO deep diagnostic traces / DMPs).
pub fn create_lightweight_bug_report(root: &Path, hw_json: &str) -> Result<String, String> {
    let out_dir = root.join("tmp");
    std::fs::create_dir_all(&out_dir).map_err(|e| e.to_string())?;
    let stamp = Utc::now().format("%Y%m%d-%H%M%S");
    let zip_path = out_dir.join(format!("buttercream-bugreport-{stamp}.zip"));
    let f = std::fs::File::create(&zip_path).map_err(|e| e.to_string())?;
    let mut zw = ZipWriter::new(f);
    let opts = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);

    zw.start_file("hardware.json", opts).map_err(|e| e.to_string())?;
    zw.write_all(redact_privacy(hw_json).as_bytes()).map_err(|e| e.to_string())?;

    for (zip_name, p) in [
        ("play.log", root.join("logs").join("play.log")),
        ("precompile-last.log", root.join("logs").join("precompile-last.log")),
        (
            "settings.ini",
            root.join("data").join(SAVE_TITLE_ID).join("settings.ini"),
        ),
        (
            "menu_style.ini",
            root.join("data").join(SAVE_TITLE_ID).join("menu_style.ini"),
        ),
    ] {
        if p.is_file() {
            if let Ok(raw) = std::fs::read_to_string(&p) {
                // Keep log sizes lean (< 2 MB tail)
                let slice = if raw.len() > 2_000_000 {
                    &raw[raw.len() - 2_000_000..]
                } else {
                    raw.as_str()
                };
                zw.start_file(zip_name, opts).map_err(|e| e.to_string())?;
                zw.write_all(redact_privacy(slice).as_bytes())
                    .map_err(|e| e.to_string())?;
            }
        }
    }
    zw.finish().map_err(|e| e.to_string())?;
    Ok(zip_path.to_string_lossy().to_string())
}

pub fn list_lhdr_files(root: &Path) -> Vec<LhdrFileInfo> {
    use std::io::Read;
    let dir = root.join("hdrcalibration");
    let mut out = Vec::new();
    if let Ok(rd) = std::fs::read_dir(&dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.is_file()
                && p.extension()
                    .map(|x| x.eq_ignore_ascii_case("lhdr"))
                    .unwrap_or(false)
            {
                let mut width = 0u32;
                let mut height = 0u32;
                let mut game_nits = 203.0f32;
                let mut peak_nits = 1000.0f32;
                if let Ok(mut f) = std::fs::File::open(&p) {
                    let mut hdr = [0u8; 24];
                    if f.read_exact(&mut hdr).is_ok() && &hdr[0..4] == b"LHDR" {
                        width = u32::from_le_bytes([hdr[8], hdr[9], hdr[10], hdr[11]]);
                        height = u32::from_le_bytes([hdr[12], hdr[13], hdr[14], hdr[15]]);
                        game_nits = f32::from_le_bytes([hdr[16], hdr[17], hdr[18], hdr[19]]);
                        peak_nits = f32::from_le_bytes([hdr[20], hdr[21], hdr[22], hdr[23]]);
                    }
                }
                out.push(LhdrFileInfo {
                    name: e.file_name().to_string_lossy().to_string(),
                    path: p.to_string_lossy().to_string(),
                    size_bytes: p.metadata().map(|m| m.len()).unwrap_or(0),
                    width,
                    height,
                    game_nits,
                    peak_nits,
                });
            }
        }
    }
    out.sort_by(|a, b| b.name.cmp(&a.name));
    out
}

/// Exact keys written by `launcher/bin/hdrshots.ps1` (`hdr`, `hdr_tonemap`, `hdr_max_nits`, `hdr_paper_white`).
pub fn save_hdr_settings(
    root: &Path,
    tonemap: &str,
    max_nits: u32,
    paper_white_nits: u32,
) -> Result<(), String> {
    let mut upd = BTreeMap::new();
    upd.insert("hdr".to_string(), "on".to_string());
    upd.insert("hdr_tonemap".to_string(), tonemap.trim().to_ascii_lowercase());
    upd.insert("hdr_max_nits".to_string(), max_nits.clamp(200, 4000).to_string());
    upd.insert(
        "hdr_paper_white".to_string(),
        paper_white_nits.clamp(80, 500).to_string(),
    );
    write_ini_updates_atomic(
        &root.join("data").join(SAVE_TITLE_ID).join("settings.ini"),
        "picture",
        &upd,
    )
}

#[cfg(windows)]
fn run_secedit_hugepages(grant: bool) -> Result<String, String> {
    let sid_out = std::process::Command::new("whoami")
        .args(["/user", "/fo", "csv", "/nh"])
        .output()
        .map_err(|e| e.to_string())?;
    let sid_text = String::from_utf8_lossy(&sid_out.stdout);
    let sid = sid_text
        .split('"')
        .find(|s| s.starts_with("S-1-"))
        .ok_or_else(|| "Could not resolve current Windows user SID.".to_string())?
        .to_string();

    let tmp_dir = std::env::temp_dir().join(format!("bc-hp-{}", std::process::id()));
    let _ = std::fs::create_dir_all(&tmp_dir);
    let exp_cfg = tmp_dir.join("exp.inf");
    let app_cfg = tmp_dir.join("apply.inf");
    let sdb = tmp_dir.join("secpol.sdb");

    let rc = std::process::Command::new("secedit.exe")
        .args(["/export", "/areas", "USER_RIGHTS", "/cfg"])
        .arg(&exp_cfg)
        .status()
        .map_err(|e| e.to_string())?;
    if !rc.success() {
        let _ = std::fs::remove_dir_all(&tmp_dir);
        return Err(format!("secedit /export failed ({rc})"));
    }

    let raw = std::fs::read(&exp_cfg).unwrap_or_default();
    let utf16: Vec<u16> = raw
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    let content = String::from_utf16_lossy(&utf16);
    let mut members: Vec<String> = Vec::new();
    for line in content.lines() {
        if let Some((_, rhs)) = line.split_once('=') {
            if line.trim_start().starts_with("SeLockMemoryPrivilege") {
                for tok in rhs.split(',').map(|s| s.trim()).filter(|s| !s.is_empty()) {
                    if !tok.eq_ignore_ascii_case(&format!("*{sid}")) {
                        members.push(tok.to_string());
                    }
                }
            }
        }
    }
    if grant {
        members.push(format!("*{sid}"));
    }
    let inf = format!(
        "[Unicode]\r\nUnicode=yes\r\n[Version]\r\nsignature=\"$CHICAGO$\"\r\nRevision=1\r\n[Privilege Rights]\r\nSeLockMemoryPrivilege = {}\r\n",
        members.join(",")
    );
    let mut bytes_u16 = vec![0xFFu8, 0xFEu8];
    for u in inf.encode_utf16() {
        bytes_u16.extend_from_slice(&u.to_le_bytes());
    }
    std::fs::write(&app_cfg, bytes_u16).map_err(|e| e.to_string())?;
    let cfg_rc = std::process::Command::new("secedit.exe")
        .args(["/configure", "/db"])
        .arg(&sdb)
        .arg("/cfg")
        .arg(&app_cfg)
        .args(["/areas", "USER_RIGHTS", "/quiet"])
        .status()
        .map_err(|e| e.to_string())?;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    if !cfg_rc.success() {
        return Err(format!("secedit /configure failed ({cfg_rc})"));
    }
    Ok(if grant {
        "Granted SeLockMemoryPrivilege (sign out/reboot to apply).".to_string()
    } else {
        "Revoked SeLockMemoryPrivilege (sign out/reboot to apply).".to_string()
    })
}

#[cfg(windows)]
fn run_nv_heap(mb: Option<u32>) -> Result<String, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let root = exe.parent().unwrap_or_else(|| Path::new("."));
    let game_exe = crate::core::downloader::installed_game_exe(root)
        .ok_or_else(|| "No ButterCream.exe / larp.exe installed in bin\\.".to_string())?;
    let mut cmd = std::process::Command::new(&game_exe);
    cmd.env("LARP_CACHE_DIR", root.join("cache"));
    match mb {
        Some(val) => {
            cmd.args(["nv-profile", "--mb", &val.to_string(), "--isolate-dxcache", "--dxcache-mb", "unlimited"]);
        }
        None => {
            cmd.args(["nv-profile", "--remove"]);
        }
    }
    let st = cmd.status().map_err(|e| e.to_string())?;
    if !st.success() {
        return Err(format!("nv-profile exited with code {st}"));
    }
    Ok(match mb {
        Some(val) => format!("Updated NVIDIA Shader Heap (0x001ABC0F) to {val} MiB + isolated DXCache."),
        None => "Removed ButterCream NVIDIA profile.".to_string(),
    })
}

/// Closed typed enum for self-elevated `--admin-task <op>` (zero PowerShell, zero arbitrary shell!).
#[cfg(windows)]
pub fn run_admin_task(op: &str) -> Result<String, String> {
    use winreg::enums::HKEY_LOCAL_MACHINE;
    use winreg::RegKey;
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    match op {
        "devmode-on" => {
            let (k, _) = hklm
                .create_subkey("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\AppModelUnlock")
                .map_err(|e| e.to_string())?;
            k.set_value("AllowDevelopmentWithoutDevLicense", &1u32)
                .map_err(|e| e.to_string())?;
            Ok("Enabled Windows Developer Mode.".to_string())
        }
        "devmode-off" => {
            let (k, _) = hklm
                .create_subkey("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\AppModelUnlock")
                .map_err(|e| e.to_string())?;
            k.set_value("AllowDevelopmentWithoutDevLicense", &0u32)
                .map_err(|e| e.to_string())?;
            Ok("Disabled Windows Developer Mode.".to_string())
        }
        "tdr-raise" => {
            let (k, _) = hklm
                .create_subkey("SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers")
                .map_err(|e| e.to_string())?;
            k.set_value("TdrDelay", &10u32).map_err(|e| e.to_string())?;
            k.set_value("TdrDdiDelay", &10u32).map_err(|e| e.to_string())?;
            Ok("Set TdrDelay/TdrDdiDelay to 10s (reboot to apply).".to_string())
        }
        "tdr-reset" => {
            if let Ok(k) = hklm.open_subkey_with_flags(
                "SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers",
                winreg::enums::KEY_SET_VALUE,
            ) {
                let _ = k.delete_value("TdrDelay");
                let _ = k.delete_value("TdrDdiDelay");
            }
            Ok("Reset TDR delays to Windows defaults (reboot to apply).".to_string())
        }
        "pagefile-managed" => {
            let sys_drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".to_string());
            let (k, _) = hklm
                .create_subkey("SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Memory Management")
                .map_err(|e| e.to_string())?;
            k.set_value("PagingFiles", &vec![format!("{sys_drive}\\pagefile.sys 0 0")])
                .map_err(|e| e.to_string())?;
            Ok("Set Pagefile to System Managed (reboot to apply).".to_string())
        }
        "hugepages-grant" => run_secedit_hugepages(true),
        "hugepages-revoke" => run_secedit_hugepages(false),
        "nv-heap-512" => run_nv_heap(Some(512)),
        "nv-heap-1024" => run_nv_heap(Some(1024)),
        "nv-heap-2048" => run_nv_heap(Some(2048)),
        "nv-heap-remove" => run_nv_heap(None),
        "restore-defaults" => {
            let _ = run_admin_task("devmode-off");
            let _ = run_admin_task("tdr-reset");
            let _ = run_secedit_hugepages(false);
            let _ = run_nv_heap(None);
            Ok("Restored Dev Mode, TDR, Huge Pages, and ButterCream NVIDIA profile to defaults (reboot to apply).".to_string())
        }
        other => Err(format!("Unknown admin task: {other}")),
    }
}

#[cfg(not(windows))]
pub fn run_admin_task(_op: &str) -> Result<String, String> {
    Err("Windows registry admin tasks are not applicable on Linux.".to_string())
}

pub fn trigger_self_elevated_admin_task(op: &str) -> Result<String, String> {
    const ALLOWED: &[&str] = &[
        "devmode-on",
        "devmode-off",
        "tdr-raise",
        "tdr-reset",
        "pagefile-managed",
        "hugepages-grant",
        "hugepages-revoke",
        "nv-heap-512",
        "nv-heap-1024",
        "nv-heap-2048",
        "nv-heap-remove",
        "restore-defaults",
    ];
    if !ALLOWED.contains(&op) {
        return Err(format!("Admin op '{op}' is not allowlisted."));
    }
    #[cfg(windows)]
    {
        use windows::core::PCWSTR;
        use windows::Win32::UI::Shell::ShellExecuteW;
        use windows::Win32::UI::WindowsAndMessaging::SW_HIDE;
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let verb: Vec<u16> = "runas\0".encode_utf16().collect();
        let file: Vec<u16> = exe.to_string_lossy().encode_utf16().chain(std::iter::once(0)).collect();
        let params: Vec<u16> = format!("--admin-task {op}")
            .encode_utf16()
            .chain(std::iter::once(0))
            .collect();
        let res = unsafe {
            ShellExecuteW(
                None,
                PCWSTR(verb.as_ptr()),
                PCWSTR(file.as_ptr()),
                PCWSTR(params.as_ptr()),
                PCWSTR::null(),
                SW_HIDE,
            )
        };
        if (res.0 as isize) <= 32 {
            return Err("Administrator prompt cancelled or failed.".to_string());
        }
        Ok(format!("Requested elevated task '{op}'."))
    }
    #[cfg(not(windows))]
    {
        Err("Elevated Windows tasks are not available on Linux.".to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_f11_ban_on_hotkeys() {
        let tmp = std::env::temp_dir().join(format!("bc-ctrl-test-{}", std::process::id()));
        let mut upd = BTreeMap::new();
        upd.insert("menu_key".to_string(), "F11".to_string());
        assert!(save_controls(&tmp, upd).is_err());
        let mut ok_upd = modern_controls_patch();
        ok_upd.insert("menu_key".to_string(), "F10".to_string());
        save_controls(&tmp, ok_upd).unwrap();
        let read = read_controls(&tmp).unwrap();
        assert_eq!(read["profile"], "modern");
        assert_eq!(read["sprint"], "SHIFT");
        assert_eq!(read["reload"], "R");
        assert_eq!(read["menu_key"], "F10");
        assert_eq!(read["sensitivity"], "1.0");
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn hdr_writes_exact_hdr_max_nits_key() {
        let tmp = std::env::temp_dir().join(format!("bc-hdr-test-{}", std::process::id()));
        save_hdr_settings(&tmp, "renodrt", 1200, 203).unwrap();
        let secs = read_ini_sections(&tmp.join("data").join(SAVE_TITLE_ID).join("settings.ini")).unwrap();
        assert_eq!(secs["picture"]["hdr"], "on");
        assert_eq!(secs["picture"]["hdr_tonemap"], "renodrt");
        assert_eq!(secs["picture"]["hdr_max_nits"], "1200");
        assert_eq!(secs["picture"]["hdr_paper_white"], "203");
        let _ = std::fs::remove_dir_all(&tmp);
    }
}
