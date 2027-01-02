use crate::core::downloader::installed_game_exe;
use crate::core::ini::{write_ini_updates_atomic, write_menu_style_theme};
use crate::core::presets::find_preset;
use crate::core::saves::SAVE_TITLE_ID;
use crate::core::schema::load_settings_schema;
use crate::core::state::LauncherNextConfig;
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, Emitter, Manager};
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;

#[derive(Default, Clone)]
pub struct RunningProcessState {
    pub pid: Arc<Mutex<Option<u32>>>,
    pub mode: Arc<Mutex<Option<String>>>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProcessLogEvent {
    pub mode: String, // "game" | "diag" | "precompile"
    pub line: String,
    pub done: bool,
    pub exit_code: Option<i32>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CustomBuildStatus {
    pub enabled: bool,
    pub valid: bool,
    pub points_to_managed_bin: bool,
    pub dir: String,
    pub exe_path: String,
    pub exe_name: String,
    pub version: String,
    pub git_sha: String,
    pub built_utc: String,
    pub built_label: String,
    pub size_mb: f64,
    pub status: String, // "disabled" | "paused" | "missing" | "ready"
    pub short_badge: String,
    pub message: String,
    pub agility_minor: Option<u32>,
    pub managed_agility_minor: Option<u32>,
    pub agility_mismatch_note: String,
}

fn clean_dir_str(raw: &str) -> String {
    raw.trim()
        .trim_matches('"')
        .trim_end_matches(['\\', '/'])
        .to_string()
}

fn is_rooted_dir_str(raw: &str) -> bool {
    if Path::new(raw).is_absolute() {
        return true;
    }
    let b = raw.as_bytes();
    (b.len() >= 3 && b[0].is_ascii_alphabetic() && b[1] == b':' && (b[2] == b'\\' || b[2] == b'/'))
        || raw.starts_with("\\\\")
}

fn normalize_dir_key(path: &Path) -> String {
    let raw = std::fs::canonicalize(path)
        .map(|c| c.to_string_lossy().to_string())
        .unwrap_or_else(|_| path.to_string_lossy().to_string());
    let stripped = raw.strip_prefix("\\\\?\\").unwrap_or(&raw);
    stripped
        .replace('/', "\\")
        .trim_end_matches('\\')
        .to_ascii_lowercase()
}

pub fn paths_equal(a: &Path, b: &Path) -> bool {
    normalize_dir_key(a) == normalize_dir_key(b)
}

fn read_u16_le(buf: &[u8], off: usize) -> Option<u16> {
    let s = buf.get(off..off + 2)?;
    Some(u16::from_le_bytes([s[0], s[1]]))
}

fn read_u32_le(buf: &[u8], off: usize) -> Option<u32> {
    let s = buf.get(off..off + 4)?;
    Some(u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

/// Pure-Rust PE `.rsrc` `RT_VERSION` (`VS_FIXEDFILEINFO`) parser returning the Agility SDK minor version (e.g. `620`, `621`).
pub fn read_agility_sdk_minor_from_bytes(buf: &[u8]) -> Option<u32> {
    if buf.len() < 0x40 || &buf[0..2] != b"MZ" {
        return None;
    }
    let pe_off = read_u32_le(buf, 0x3C)? as usize;
    if buf.get(pe_off..pe_off + 4)? != b"PE\0\0" {
        return None;
    }
    let coff_off = pe_off + 4;
    let num_sections = read_u16_le(buf, coff_off + 2)? as usize;
    let opt_size = read_u16_le(buf, coff_off + 16)? as usize;
    let opt_off = coff_off + 20;
    let magic = read_u16_le(buf, opt_off)?;
    let (data_dir_off, num_dirs_off) = match magic {
        0x20B => (opt_off + 112, opt_off + 108), // PE32+
        0x10B => (opt_off + 96, opt_off + 92),   // PE32
        _ => return None,
    };
    let num_dirs = read_u32_le(buf, num_dirs_off)? as usize;
    if num_dirs <= 2 {
        return None;
    }
    let rsrc_rva = read_u32_le(buf, data_dir_off + 2 * 8)?;
    let rsrc_size = read_u32_le(buf, data_dir_off + 2 * 8 + 4)?;
    if rsrc_rva == 0 || rsrc_size == 0 {
        return None;
    }
    let sec_table_off = opt_off + opt_size;
    let mut sections = Vec::with_capacity(num_sections);
    for i in 0..num_sections {
        let so = sec_table_off + i * 40;
        let virt_size = read_u32_le(buf, so + 8)?;
        let virt_addr = read_u32_le(buf, so + 12)?;
        let raw_size = read_u32_le(buf, so + 16)?;
        let raw_ptr = read_u32_le(buf, so + 20)?;
        sections.push((virt_addr, virt_size.max(raw_size), raw_ptr, raw_size));
    }
    let rva_to_off = |rva: u32| -> Option<usize> {
        for &(va, vs, rp, rs) in &sections {
            if rva >= va && rva < va.saturating_add(vs) {
                let delta = rva - va;
                if delta < rs {
                    return Some(rp.checked_add(delta)? as usize);
                }
            }
        }
        None
    };
    let rsrc_base = rva_to_off(rsrc_rva)?;

    // Level 1: RT_VERSION (type ID 16)
    let find_dir_entry = |dir_off: usize, want_id: Option<u32>| -> Option<(bool, usize)> {
        let named = read_u16_le(buf, dir_off + 12)? as usize;
        let id_count = read_u16_le(buf, dir_off + 14)? as usize;
        let entries_off = dir_off + 16;
        let start = if want_id.is_some() { named } else { 0 };
        let total = named + id_count;
        for i in start..total {
            let eo = entries_off + i * 8;
            let name_or_id = read_u32_le(buf, eo)?;
            let data_or_sub = read_u32_le(buf, eo + 4)?;
            let matches = match want_id {
                Some(id) => (name_or_id & 0x8000_0000) == 0 && name_or_id == id,
                None => true,
            };
            if matches {
                let is_dir = (data_or_sub & 0x8000_0000) != 0;
                let rel = (data_or_sub & 0x7FFF_FFFF) as usize;
                return Some((is_dir, rsrc_base.checked_add(rel)?));
            }
        }
        None
    };

    let (is_dir1, type_dir) = find_dir_entry(rsrc_base, Some(16))?;
    if !is_dir1 {
        return None;
    }
    let (is_dir2, name_dir) = find_dir_entry(type_dir, None)?;
    if !is_dir2 {
        return None;
    }
    let (is_dir3, data_entry_off) = find_dir_entry(name_dir, None)?;
    if is_dir3 {
        return None;
    }
    let res_rva = read_u32_le(buf, data_entry_off)?;
    let res_size = read_u32_le(buf, data_entry_off + 4)? as usize;
    let res_off = rva_to_off(res_rva)?;
    let res_slice = buf.get(res_off..res_off.checked_add(res_size)?)?;

    // Locate VS_FIXEDFILEINFO signature 0xFEEF04BD (little-endian).
    let sig = 0xFEEF_04BDu32.to_le_bytes();
    let pos = res_slice.windows(4).position(|w| w == sig)?;
    let ver_ms = read_u32_le(res_slice, pos + 8)?;
    let major = ver_ms >> 16;
    let minor = ver_ms & 0xFFFF;
    if major == 1 && minor >= 600 {
        Some(minor)
    } else {
        None
    }
}

pub fn read_agility_sdk_minor(dll_path: &Path) -> Option<u32> {
    let bytes = std::fs::read(dll_path).ok()?;
    read_agility_sdk_minor_from_bytes(&bytes)
}

fn format_utc_timestamp(ts: chrono::DateTime<chrono::Utc>) -> (String, String) {
    (
        ts.format("%Y-%m-%d %H:%M UTC").to_string(),
        ts.format("%Y-%m-%d").to_string(),
    )
}

pub fn resolve_custom_build(root: &Path, enabled: bool, custom_dir: &str) -> CustomBuildStatus {
    let dir = clean_dir_str(custom_dir);
    let managed_bin = root.join("bin");
    let managed_agility_minor =
        read_agility_sdk_minor(&managed_bin.join("D3D12").join("D3D12Core.dll"));

    let mut out = CustomBuildStatus {
        enabled,
        valid: false,
        points_to_managed_bin: false,
        dir: dir.clone(),
        exe_path: String::new(),
        exe_name: String::new(),
        version: String::new(),
        git_sha: String::new(),
        built_utc: String::new(),
        built_label: String::new(),
        size_mb: 0.0,
        status: "disabled".to_string(),
        short_badge: String::new(),
        message: "Disabled (using managed bin\\ build).".to_string(),
        agility_minor: None,
        managed_agility_minor,
        agility_mismatch_note: String::new(),
    };

    if dir.is_empty() {
        if enabled {
            out.status = "missing".to_string();
            out.short_badge = "CUSTOM: NO FOLDER".to_string();
            out.message = "[MISSING] Select a custom local build folder containing ButterCream.exe or larp.exe.".to_string();
        }
        return out;
    }

    let dir_path = Path::new(&dir);
    if !is_rooted_dir_str(&dir) || !dir_path.is_dir() {
        if enabled {
            out.status = "missing".to_string();
            out.short_badge = "CUSTOM: MISSING".to_string();
            out.message = format!("[MISSING] Folder not found or not an absolute path: {dir}");
        } else {
            out.status = "paused".to_string();
            out.message = format!("Paused (checkbox unchecked) — folder not found: {dir}");
        }
        return out;
    }

    if paths_equal(dir_path, &managed_bin) {
        out.points_to_managed_bin = true;
        if enabled {
            out.status = "missing".to_string();
            out.short_badge = "CUSTOM: MANAGED BIN".to_string();
            out.message = "[INVALID] Custom build folder points to managed bin\\. Choose a separate folder or disable the custom build override.".to_string();
        } else {
            out.status = "paused".to_string();
            out.message = "Paused — points to managed bin\\. Pick a separate folder before enabling.".to_string();
        }
        return out;
    }

    let mut found_exe: Option<(PathBuf, String)> = None;
    for nm in ["ButterCream.exe", "larp.exe"] {
        let cand = dir_path.join(nm);
        if cand.is_file() {
            found_exe = Some((cand, nm.to_string()));
            break;
        }
    }
    let Some((exe_path, exe_name)) = found_exe else {
        if enabled {
            out.status = "missing".to_string();
            out.short_badge = "CUSTOM: MISSING".to_string();
            out.message = "[MISSING] No ButterCream.exe / larp.exe found in folder.".to_string();
        } else {
            out.status = "paused".to_string();
            out.message = "Paused (checkbox unchecked) — no ButterCream.exe / larp.exe found in folder.".to_string();
        }
        return out;
    };

    out.exe_path = exe_path.to_string_lossy().to_string();
    out.exe_name = exe_name.clone();
    if let Ok(meta) = std::fs::metadata(&exe_path) {
        out.size_mb = ((meta.len() as f64 / (1024.0 * 1024.0)) * 10.0).round() / 10.0;
        if let Ok(mt) = meta.modified() {
            let dt: chrono::DateTime<chrono::Utc> = mt.into();
            let (utc_s, lbl_s) = format_utc_timestamp(dt);
            out.built_utc = utc_s;
            out.built_label = lbl_s;
        }
    }

    let bi_path = dir_path.join("build-info.json");
    if let Ok(raw) = std::fs::read_to_string(&bi_path) {
        let clean = raw.strip_prefix('\u{feff}').unwrap_or(&raw);
        if let Ok(bi) = serde_json::from_str::<serde_json::Value>(clean) {
            if let Some(v) = bi.get("version").and_then(|x| x.as_str()) {
                out.version = v.trim().to_string();
            }
            if let Some(s) = bi.get("gitSha").and_then(|x| x.as_str()) {
                out.git_sha = s.trim().to_string();
            }
            for ts_key in ["builtAtUtc", "pushedAtUtc", "timestamp"] {
                if let Some(ts_raw) = bi.get(ts_key).and_then(|x| x.as_str()) {
                    if let Ok(dt) = chrono::DateTime::parse_from_rfc3339(ts_raw.trim()) {
                        let (utc_s, lbl_s) = format_utc_timestamp(dt.with_timezone(&chrono::Utc));
                        out.built_utc = utc_s;
                        out.built_label = lbl_s;
                    } else {
                        out.built_label = ts_raw.trim().to_string();
                    }
                    break;
                }
            }
        }
    }

    let mut details = Vec::new();
    if !out.version.is_empty() {
        details.push(out.version.clone());
    }
    if !out.git_sha.is_empty() {
        details.push(out.git_sha.clone());
    }
    if !out.built_label.is_empty() {
        details.push(out.built_label.clone());
    }
    if out.size_mb > 0.0 {
        details.push(format!("{:.1} MB", out.size_mb));
    }
    let detail_str = if details.is_empty() {
        String::new()
    } else {
        format!(" ({})", details.join(" | "))
    };
    let badge_id = if !out.git_sha.is_empty() {
        out.git_sha.as_str()
    } else if !out.version.is_empty() {
        out.version.as_str()
    } else {
        exe_name.as_str()
    };
    out.short_badge = format!("CUSTOM: {badge_id}");

    out.agility_minor = read_agility_sdk_minor(&dir_path.join("D3D12").join("D3D12Core.dll"));
    if let Some(m_minor) = managed_agility_minor {
        if m_minor >= 621 && out.agility_minor.map(|c| c < m_minor).unwrap_or(true) {
            let c_label = match out.agility_minor {
                Some(c) => format!("1.{c}"),
                None => "missing".to_string(),
            };
            out.agility_mismatch_note = format!(
                "Custom folder D3D12\\D3D12Core.dll is {c_label} while managed bin\\ has 1.{m_minor}. Click Sync Agility SDK so exe-relative D3D12 loading matches."
            );
        }
    }

    if enabled {
        out.valid = true;
        out.status = "ready".to_string();
        out.message = format!("[READY] Custom build ready: {exe_name}{detail_str}");
    } else {
        out.status = "paused".to_string();
        out.message = format!("Paused (checkbox unchecked) — found {exe_name}{detail_str}");
    }
    out
}

pub fn active_game_exe(root: &Path, cfg: &LauncherNextConfig) -> Result<(PathBuf, Option<CustomBuildStatus>), String> {
    if cfg.custom_build_enabled {
        let st = resolve_custom_build(root, true, &cfg.custom_build_dir);
        if !st.valid {
            return Err(st.message);
        }
        return Ok((PathBuf::from(&st.exe_path), Some(st)));
    }
    match installed_game_exe(root) {
        Some(exe) => Ok((exe, None)),
        None => Err("No ButterCream.exe / larp.exe installed in bin\\. Download a build in Setup.".to_string()),
    }
}

fn running_pids_in_dir(target_dir: &Path) -> Vec<u32> {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        let prefix = format!("{}\\", normalize_dir_key(target_dir));
        let mut cmd = std::process::Command::new("powershell.exe");
        cmd.creation_flags(0x0800_0000);
        cmd.env("BC_CHECK_PREFIX", prefix);
        cmd.args([
            "-NoProfile",
            "-NonInteractive",
            "-Command",
            "Get-CimInstance Win32_Process -Filter \"Name='larp.exe' OR Name='ButterCream.exe' OR Name='ButterCreme.exe'\" -ErrorAction SilentlyContinue | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.ToLowerInvariant().StartsWith($env:BC_CHECK_PREFIX) } | ForEach-Object { $_.ProcessId }",
        ]);
        if let Ok(out) = cmd.output() {
            if out.status.success() {
                return String::from_utf8_lossy(&out.stdout)
                    .lines()
                    .filter_map(|l| l.trim().parse::<u32>().ok())
                    .collect();
            }
        }
        Vec::new()
    }
    #[cfg(not(windows))]
    {
        let _ = target_dir;
        Vec::new()
    }
}

/// Syncs managed `bin\D3D12\{D3D12Core.dll,d3d12SDKLayers.dll,microsoft-d3d12-license.txt}`
/// into `<target_dir>\D3D12\` (BNT-157 parity with v2.71.1 `Sync-AgilitySdkToCustomDir`).
pub fn sync_agility_sdk_to_custom_dir(root: &Path, target_dir: &str) -> Result<String, String> {
    let clean = clean_dir_str(target_dir);
    if clean.is_empty() || !is_rooted_dir_str(&clean) || !Path::new(&clean).is_dir() {
        return Err("Custom local build folder does not exist or is not an absolute path.".to_string());
    }
    let managed_bin = root.join("bin");
    let src_d3d = managed_bin.join("D3D12");
    let src_core = src_d3d.join("D3D12Core.dll");
    if !src_core.is_file() {
        return Err("Managed bin\\D3D12\\D3D12Core.dll is missing. Download D3D12 Agility SDK first.".to_string());
    }
    let target_path = Path::new(&clean);
    let dst_d3d = target_path.join("D3D12");
    if paths_equal(target_path, &managed_bin) || paths_equal(&src_d3d, &dst_d3d) {
        return Err("Custom build folder points to managed bin\\ — refusing to overwrite managed Agility SDK.".to_string());
    }
    let src_minor = read_agility_sdk_minor(&src_core);
    let dst_core = dst_d3d.join("D3D12Core.dll");
    let dst_minor = read_agility_sdk_minor(&dst_core);
    if let (Some(dm), Some(sm)) = (dst_minor, src_minor) {
        if dm >= sm {
            return Ok(format!(
                "Custom folder D3D12\\D3D12Core.dll is already up to date (1.{dm})."
            ));
        }
    }
    let locked_pids = running_pids_in_dir(target_path);
    if !locked_pids.is_empty() {
        let pid_str = locked_pids
            .iter()
            .map(|p| p.to_string())
            .collect::<Vec<_>>()
            .join(", ");
        return Err(format!(
            "Custom build folder is in use (PID {pid_str}). Close the game before syncing Agility SDK."
        ));
    }
    std::fs::create_dir_all(&dst_d3d).map_err(|e| format!("Failed creating {}: {e}", dst_d3d.display()))?;
    if dst_core.is_file() {
        let old_tag = dst_minor
            .map(|m| format!("1.{m}"))
            .unwrap_or_else(|| "stale".to_string());
        let backup = dst_d3d.join(format!("D3D12Core.dll.{old_tag}.bak"));
        let _ = std::fs::remove_file(&backup);
        std::fs::rename(&dst_core, &backup)
            .map_err(|e| format!("Could not move aside stale D3D12Core.dll: {e}"))?;
    }
    for fn_name in [
        "D3D12Core.dll",
        "d3d12SDKLayers.dll",
        "microsoft-d3d12-license.txt",
    ] {
        let sp = src_d3d.join(fn_name);
        if sp.is_file() {
            let dp = dst_d3d.join(fn_name);
            std::fs::copy(&sp, &dp)
                .map_err(|e| format!("Failed copying {fn_name} to {}: {e}", dp.display()))?;
        }
    }
    let after_minor = read_agility_sdk_minor(&dst_core);
    if let Some(sm) = src_minor {
        if after_minor.map(|a| a < sm).unwrap_or(true) {
            return Err(format!(
                "Custom folder D3D12Core.dll sync failed verification (expected >= 1.{sm}, got {:?}).",
                after_minor
            ));
        }
    }
    let ver_label = after_minor
        .or(src_minor)
        .map(|m| format!("1.{m}"))
        .unwrap_or_else(|| "copied".to_string());
    Ok(format!(
        "Synced D3D12 Agility SDK ({ver_label}) into {}.",
        dst_d3d.display()
    ))
}

pub fn active_overrides(cfg: &LauncherNextConfig) -> BTreeMap<String, String> {
    if !cfg.active_custom_preset_id.is_empty() {
        if let Some(cp) = cfg
            .custom_presets
            .iter()
            .find(|c| c.id == cfg.active_custom_preset_id)
        {
            return cp.overrides.clone();
        }
    }
    cfg.preset_overrides
        .get(&cfg.active_preset)
        .cloned()
        .unwrap_or_default()
}

pub fn effective_base_preset_id(cfg: &LauncherNextConfig) -> String {
    if !cfg.active_custom_preset_id.is_empty() {
        if let Some(cp) = cfg
            .custom_presets
            .iter()
            .find(|c| c.id == cfg.active_custom_preset_id)
        {
            return cp.base_preset.clone();
        }
    }
    cfg.active_preset.clone()
}

/// Applies the selected preset + overrides into `settings.ini` and `menu_style.ini`,
/// returning `(console_arg, env_map)`. Respects unlocked `ingame` mode (never writes graphics locks!).
pub fn prepare_ini_and_env(root: &Path, cfg: &LauncherNextConfig) -> Result<(Option<String>, BTreeMap<String, String>), String> {
    let data_dir = root.join("data");
    let title_dir = data_dir.join(SAVE_TITLE_ID);
    let cache_dir = if cfg.cache_dir.trim().is_empty() {
        root.join("cache")
    } else {
        PathBuf::from(&cfg.cache_dir)
    };
    let bin_dir = root.join("bin");
    let custom_root = if cfg.custom_build_enabled {
        let st = resolve_custom_build(root, true, &cfg.custom_build_dir);
        if st.valid {
            Some(PathBuf::from(&st.dir))
        } else {
            None
        }
    } else {
        None
    };
    let resolve_companion = |rel: &str| -> PathBuf {
        if let Some(ref cr) = custom_root {
            let cand = cr.join(rel);
            if cand.exists() {
                return cand;
            }
        }
        bin_dir.join(rel)
    };
    std::fs::create_dir_all(&title_dir).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&cache_dir).map_err(|e| e.to_string())?;

    let _ = write_menu_style_theme(&title_dir, &cfg.theme);

    let mut env_map = BTreeMap::new();
    env_map.insert("LARP_GAME_DIR".to_string(), cfg.game_dir.clone());
    env_map.insert("LARP_DATA_DIR".to_string(), data_dir.to_string_lossy().to_string());
    env_map.insert("LARP_CACHE_DIR".to_string(), cache_dir.to_string_lossy().to_string());
    env_map.insert(
        "LARP_SHADER_REPLACE".to_string(),
        resolve_companion("shader-replace").to_string_lossy().to_string(),
    );
    env_map.insert("LARP_OVERLAY_THEME".to_string(), cfg.theme.clone());
    env_map.insert(
        "LARP_PERF_OVERLAY".to_string(),
        if cfg.perf_overlay { "1" } else { "0" }.to_string(),
    );

    let dxc_path = resolve_companion("dxcompiler.dll");
    if dxc_path.is_file() {
        env_map.insert("LARP_DXC_DLL".to_string(), dxc_path.to_string_lossy().to_string());
    }

    let base_id = effective_base_preset_id(cfg);
    let Some(preset) = find_preset(&base_id) else {
        return Err(format!("Unknown preset '{base_id}'."));
    };

    let console_arg = preset.console_arg.clone();
    if console_arg.is_some() {
        for (k, v) in &preset.env_vars {
            env_map.insert(k.clone(), v.clone());
        }
        let mut pic = preset.picture_ini.clone();
        let mut unt = preset.untested_ini.clone();
        let overrides = if cfg.run_default_once {
            BTreeMap::new()
        } else {
            active_overrides(cfg)
        };
        if !overrides.is_empty() {
            let schema = load_settings_schema(root);
            for (k, v) in overrides {
                if let Some(def) = schema.settings.iter().find(|s| s.key.eq_ignore_ascii_case(&k)) {
                    if !def.env.is_empty() && def.env.starts_with("LARP_") {
                        env_map.insert(def.env.clone(), v.clone());
                    }
                    if def.f10_page.eq_ignore_ascii_case("Advanced")
                        || def.f10_page.eq_ignore_ascii_case("Ray Tracing")
                        || def.f10_page.eq_ignore_ascii_case("Shadows")
                        || def.f10_page.eq_ignore_ascii_case("Water")
                    {
                        unt.insert(k, v);
                    } else {
                        pic.insert(k, v);
                    }
                } else {
                    pic.insert(k, v);
                }
            }
        }
        let settings_ini = title_dir.join("settings.ini");
        if !pic.is_empty() {
            write_ini_updates_atomic(&settings_ini, "picture", &pic)?;
        }
        if !unt.is_empty() {
            write_ini_updates_atomic(&settings_ini, "untested", &unt)?;
        }
    }
    Ok((console_arg, env_map))
}

/// Exact `larp.exe` CLI subcommand builder matching `launcher/bin/run-game.ps1` & `larp.exe --help`.
pub fn build_larp_args(
    mode: &str,
    game_exe: &Path,
    console_arg: Option<&str>,
    pipeline_mode: &str,
    precompile_scope: &str,
) -> Vec<String> {
    if mode == "precompile" {
        let mut args = vec!["precompile".to_string(), "--progress".to_string()];
        if precompile_scope != "all" {
            args.push("--used-only".to_string());
        }
        return args;
    }
    let mut args = vec![
        "run".to_string(),
        game_exe.to_string_lossy().to_string(),
        "--execute".to_string(),
    ];
    if let Some(c_arg) = console_arg {
        args.push("--console".to_string());
        args.push(c_arg.to_string());
    }
    if pipeline_mode == "fast" {
        args.push("--no-precompile".to_string());
    }
    args
}

#[cfg(windows)]
fn attach_kill_on_close_job(pid: u32) -> Option<windows::Win32::Foundation::HANDLE> {
    use windows::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation,
        SetInformationJobObject, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
    };
    use windows::Win32::System::Threading::{OpenProcess, PROCESS_SET_QUOTA, PROCESS_TERMINATE};
    unsafe {
        let job = CreateJobObjectW(None, None).ok()?;
        let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        let _ = SetInformationJobObject(
            job,
            JobObjectExtendedLimitInformation,
            std::ptr::addr_of!(info).cast(),
            std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
        );
        if let Ok(proc_h) = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, false, pid) {
            let _ = AssignProcessToJobObject(job, proc_h);
            let _ = windows::Win32::Foundation::CloseHandle(proc_h);
        }
        Some(job)
    }
}

pub fn has_d3d12_debug_layer() -> bool {
    #[cfg(windows)]
    {
        if let Some(sr) = std::env::var_os("SystemRoot") {
            return PathBuf::from(sr)
                .join("System32")
                .join("d3d12sdklayers.dll")
                .is_file();
        }
        false
    }
    #[cfg(not(windows))]
    {
        false
    }
}

pub fn apply_lite_diag_env(cfg: &LauncherNextConfig, env_map: &mut BTreeMap<String, String>) -> Vec<String> {
    let mut notes = Vec::new();
    let any = cfg.lite_diag_stutter || cfg.lite_diag_gpu_crash || cfg.lite_diag_hang;
    if !any {
        notes.push("No Diagnostics Lite checks selected — running normal flags.".to_string());
        return notes;
    }
    env_map.insert("LARP_LITE_DIAG".to_string(), "1".to_string());
    if cfg.lite_diag_stutter {
        env_map.insert("LARP_PERF_OVERLAY".to_string(), "1".to_string());
        env_map.insert("LARP_HITCH_MS".to_string(), "40".to_string());
        env_map.insert(
            "LARP_CARD_TIMES".to_string(),
            if cfg.lite_diag_card_times_all { "all" } else { "1" }.to_string(),
        );
    }
    if cfg.lite_diag_hang {
        env_map.insert("LARP_HITCH_MS".to_string(), "40".to_string());
        env_map.insert("LARP_SYNC_LOG".to_string(), "1".to_string());
        env_map.insert("LARP_D3D12_DRED".to_string(), "auto".to_string());
    }
    if cfg.lite_diag_gpu_crash {
        // Full DRED breadcrumbs supersede page-fault-only ("auto").
        env_map.insert("LARP_D3D12_DRED".to_string(), "1".to_string());
        env_map.insert("LARP_SYNC_LOG".to_string(), "1".to_string());
        env_map.insert("LARP_CRASH_DUMP".to_string(), "small".to_string());
        if cfg.lite_diag_heavy_d3d12 {
            if has_d3d12_debug_layer() {
                env_map.insert("LARP_D3D12_DEBUG".to_string(), "1".to_string());
            } else {
                notes.push("Skipped LARP_D3D12_DEBUG=1: Windows Graphics Tools (System32\\d3d12sdklayers.dll) is not installed.".to_string());
            }
        }
    }
    notes
}

pub async fn spawn_managed_process(
    app: AppHandle,
    state: RunningProcessState,
    root: PathBuf,
    cfg: LauncherNextConfig,
    mode: String, // "game" | "precompile" | "diag"
) -> Result<u32, String> {
    if state.pid.lock().unwrap().is_some() {
        return Err("A ButterCream process is already running.".to_string());
    }
    if cfg.game_dir.trim().is_empty()
        || !Path::new(&cfg.game_dir).join("game_scarlett_master.exe").is_file()
    {
        return Err("Game files not configured (missing game_scarlett_master.exe). Set it in Setup.".to_string());
    }
    let (exe, custom_status) = active_game_exe(&root, &cfg)?;

    let (console_arg, mut env_map) = prepare_ini_and_env(&root, &cfg)?;
    let game_exe_path = Path::new(&cfg.game_dir).join("game_scarlett_master.exe");
    let args = build_larp_args(
        &mode,
        &game_exe_path,
        console_arg.as_deref(),
        &cfg.pipeline_mode,
        &cfg.precompile_scope,
    );
    let mut diag_notes = Vec::new();
    if let Some(ref cb) = custom_status {
        diag_notes.push(format!("[custom-build] {} ({})", cb.short_badge, cb.exe_path));
        if !cb.agility_mismatch_note.is_empty() {
            diag_notes.push(format!("[warn] {}", cb.agility_mismatch_note));
        }
    }
    if mode == "diag" {
        diag_notes.extend(apply_lite_diag_env(&cfg, &mut env_map));
    }

    // One-shot "Run with default" clears automatically right after launching.
    if cfg.run_default_once {
        let mut next_cfg = cfg.clone();
        next_cfg.run_default_once = false;
        let _ = crate::core::state::save_config(&root, &next_cfg);
        diag_notes.push("Used clean built-in preset defaults for this run (your saved overrides remain intact).".to_string());
    }

    let logs_dir = root.join("logs");
    let _ = std::fs::create_dir_all(&logs_dir);
    let log_file_path = logs_dir.join(if mode == "precompile" {
        "precompile-last.log"
    } else {
        "play.log"
    });

    let mut cmd = Command::new(&exe);
    cmd.current_dir(exe.parent().unwrap_or(&root));
    cmd.args(&args);
    for (k, v) in env_map {
        cmd.env(k, v);
    }
    cmd.stdout(Stdio::piped()).stderr(Stdio::piped());
    #[cfg(windows)]
    {
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }

    let mut child = cmd.spawn().map_err(|e| format!("Failed launching {}: {e}", exe.display()))?;
    let pid = child.id().unwrap_or(0);
    *state.pid.lock().unwrap() = Some(pid);
    *state.mode.lock().unwrap() = Some(mode.clone());

    let _ = app.emit(
        "process-log",
        ProcessLogEvent {
            mode: mode.clone(),
            line: format!(
                "Started {} (PID {pid}) {}{}",
                exe.display(),
                args.join(" "),
                if mode == "diag" { " [DIAG LITE]" } else { "" }
            ),
            done: false,
            exit_code: None,
        },
    );
    for note in diag_notes {
        let _ = app.emit(
            "process-log",
            ProcessLogEvent {
                mode: mode.clone(),
                line: format!("[note] {note}"),
                done: false,
                exit_code: None,
            },
        );
    }

    let app_clone = app.clone();
    let state_clone = state.clone();
    let mode_clone = mode.clone();
    tokio::spawn(async move {
        #[cfg(windows)]
        let _job = attach_kill_on_close_job(pid);

        let mut log_buf = String::new();
        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        let log_file = std::fs::File::create(&log_file_path)
            .ok()
            .map(|f| Arc::new(Mutex::new(f)));

        let write_log_line = |lf: &Option<Arc<Mutex<std::fs::File>>>, line: &str| {
            if let Some(f_arc) = lf {
                if let Ok(mut f) = f_arc.lock() {
                    use std::io::Write;
                    let _ = writeln!(f, "{line}");
                }
            }
        };

        let mut tasks = Vec::new();
        if let Some(out) = stdout {
            let mut lines = BufReader::new(out).lines();
            let app_o = app_clone.clone();
            let mode_o = mode_clone.clone();
            let lf_o = log_file.clone();
            tasks.push(tokio::spawn(async move {
                while let Ok(Some(line)) = lines.next_line().await {
                    write_log_line(&lf_o, &line);
                    let _ = app_o.emit(
                        "process-log",
                        ProcessLogEvent {
                            mode: mode_o.clone(),
                            line,
                            done: false,
                            exit_code: None,
                        },
                    );
                }
            }));
        }
        if let Some(err) = stderr {
            let mut lines = BufReader::new(err).lines();
            let app_e = app_clone.clone();
            let mode_e = mode_clone.clone();
            let lf_e = log_file.clone();
            tasks.push(tokio::spawn(async move {
                while let Ok(Some(line)) = lines.next_line().await {
                    let formatted = format!("[stderr] {line}");
                    write_log_line(&lf_e, &formatted);
                    let _ = app_e.emit(
                        "process-log",
                        ProcessLogEvent {
                            mode: mode_e.clone(),
                            line: formatted,
                            done: false,
                            exit_code: None,
                        },
                    );
                }
            }));
        }

        let status = child.wait().await.ok().and_then(|s| s.code());
        for t in tasks {
            let _ = t.await;
        }
        log_buf.push_str(&format!("Exited with code {:?}", status));
        write_log_line(&log_file, &log_buf);
        drop(log_file);
        *state_clone.pid.lock().unwrap() = None;
        *state_clone.mode.lock().unwrap() = None;
        if mode_clone == "diag" {
            if let Some(win) = app_clone.get_webview_window("main") {
                let _ = win.unminimize();
                let _ = win.set_focus();
            }
        }
        let _ = app_clone.emit(
            "process-log",
            ProcessLogEvent {
                mode: mode_clone,
                line: log_buf,
                done: true,
                exit_code: status,
            },
        );
    });

    Ok(pid)
}

pub fn stop_managed_process(state: &RunningProcessState) -> Result<(), String> {
    let pid_opt = *state.pid.lock().unwrap();
    let Some(pid) = pid_opt else {
        return Ok(());
    };
    #[cfg(windows)]
    unsafe {
        use windows::Win32::System::Threading::{OpenProcess, TerminateProcess, PROCESS_TERMINATE};
        if let Ok(h) = OpenProcess(PROCESS_TERMINATE, false, pid) {
            let _ = TerminateProcess(h, 1);
            let _ = windows::Win32::Foundation::CloseHandle(h);
        }
    }
    #[cfg(not(windows))]
    {
        let _ = std::process::Command::new("kill").arg(pid.to_string()).status();
    }
    *state.pid.lock().unwrap() = None;
    *state.mode.lock().unwrap() = None;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_exact_larp_subcommands_for_game_diag_and_precompile() {
        let gexe = Path::new(r"C:\Games\GTAVI\game_scarlett_master.exe");
        assert_eq!(
            build_larp_args("game", gexe, Some("series-x"), "precompile", "used"),
            vec!["run", r"C:\Games\GTAVI\game_scarlett_master.exe", "--execute", "--console", "series-x"]
        );
        assert_eq!(
            build_larp_args("diag", gexe, Some("series-s"), "fast", "used"),
            vec!["run", r"C:\Games\GTAVI\game_scarlett_master.exe", "--execute", "--console", "series-s", "--no-precompile"]
        );
        assert_eq!(
            build_larp_args("game", gexe, None, "precompile", "used"),
            vec!["run", r"C:\Games\GTAVI\game_scarlett_master.exe", "--execute"]
        );
        assert_eq!(
            build_larp_args("precompile", gexe, Some("series-x"), "precompile", "used"),
            vec!["precompile", "--progress", "--used-only"]
        );
        assert_eq!(
            build_larp_args("precompile", gexe, Some("series-x"), "precompile", "all"),
            vec!["precompile", "--progress"]
        );
    }

    fn build_synthetic_agility_pe(major: u16, minor: u16) -> Vec<u8> {
        let mut buf = vec![0u8; 0x600];
        buf[0..2].copy_from_slice(b"MZ");
        buf[0x3C..0x40].copy_from_slice(&0x80u32.to_le_bytes());
        buf[0x80..0x84].copy_from_slice(b"PE\0\0");
        // COFF: 1 section, SizeOfOptionalHeader = 0xF0 (PE32+)
        buf[0x86..0x88].copy_from_slice(&1u16.to_le_bytes());
        buf[0x94..0x96].copy_from_slice(&0xF0u16.to_le_bytes());
        let opt = 0x98usize;
        buf[opt..opt + 2].copy_from_slice(&0x20Bu16.to_le_bytes()); // PE32+
        buf[opt + 108..opt + 112].copy_from_slice(&16u32.to_le_bytes());
        // Resource data dir (index 2) -> RVA 0x2000, size 0x200
        buf[opt + 112 + 16..opt + 112 + 20].copy_from_slice(&0x2000u32.to_le_bytes());
        buf[opt + 112 + 20..opt + 112 + 24].copy_from_slice(&0x200u32.to_le_bytes());
        // Section 0 (.rsrc): VA 0x2000, VSize 0x200, RawPtr 0x200, RawSize 0x200
        let sec = opt + 0xF0;
        buf[sec + 8..sec + 12].copy_from_slice(&0x200u32.to_le_bytes());
        buf[sec + 12..sec + 16].copy_from_slice(&0x2000u32.to_le_bytes());
        buf[sec + 16..sec + 20].copy_from_slice(&0x200u32.to_le_bytes());
        buf[sec + 20..sec + 24].copy_from_slice(&0x200u32.to_le_bytes());
        // Root dir @ 0x200: 1 ID entry (RT_VERSION=16) -> subdir @ rel 0x20
        buf[0x20E..0x210].copy_from_slice(&1u16.to_le_bytes());
        buf[0x210..0x214].copy_from_slice(&16u32.to_le_bytes());
        buf[0x214..0x218].copy_from_slice(&(0x8000_0000u32 | 0x20).to_le_bytes());
        // Name dir @ 0x220: 1 ID entry (1) -> lang dir @ rel 0x40
        buf[0x22E..0x230].copy_from_slice(&1u16.to_le_bytes());
        buf[0x230..0x234].copy_from_slice(&1u32.to_le_bytes());
        buf[0x234..0x238].copy_from_slice(&(0x8000_0000u32 | 0x40).to_le_bytes());
        // Lang dir @ 0x240: 1 ID entry (1033) -> data entry @ rel 0x60
        buf[0x24E..0x250].copy_from_slice(&1u16.to_le_bytes());
        buf[0x250..0x254].copy_from_slice(&1033u32.to_le_bytes());
        buf[0x254..0x258].copy_from_slice(&0x60u32.to_le_bytes());
        // Data entry @ 0x260: RVA 0x2080, size 0x40
        buf[0x260..0x264].copy_from_slice(&0x2080u32.to_le_bytes());
        buf[0x264..0x268].copy_from_slice(&0x40u32.to_le_bytes());
        // VS_FIXEDFILEINFO @ 0x280
        buf[0x280..0x284].copy_from_slice(&0xFEEF_04BDu32.to_le_bytes());
        let ms = ((major as u32) << 16) | (minor as u32);
        buf[0x288..0x28C].copy_from_slice(&ms.to_le_bytes());
        buf
    }

    #[test]
    fn resolves_custom_build_states_and_syncs_agility_sdk() {
        let tmp = std::env::temp_dir().join(format!("bc-next-custom-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        let managed_bin = tmp.join("bin");
        let managed_d3d = managed_bin.join("D3D12");
        let custom = tmp.join("my-custom");
        std::fs::create_dir_all(&managed_d3d).unwrap();
        std::fs::create_dir_all(&custom).unwrap();
        std::fs::write(managed_d3d.join("D3D12Core.dll"), build_synthetic_agility_pe(1, 621)).unwrap();

        // Disabled & empty
        let st_off = resolve_custom_build(&tmp, false, "");
        assert_eq!(st_off.status, "disabled");
        assert!(!st_off.valid);

        // Enabled & empty
        let st_empty = resolve_custom_build(&tmp, true, "");
        assert_eq!(st_empty.status, "missing");
        assert_eq!(st_empty.short_badge, "CUSTOM: NO FOLDER");

        // Reject managed bin\
        let st_bin = resolve_custom_build(&tmp, true, &managed_bin.to_string_lossy());
        assert_eq!(st_bin.status, "missing");
        assert!(st_bin.points_to_managed_bin);
        assert!(!st_bin.valid);

        // Valid custom dir with build-info.json & stale Agility 1.620
        std::fs::write(custom.join("larp.exe"), b"MZfake").unwrap();
        std::fs::write(
            custom.join("build-info.json"),
            r#"{"version":"8.4.0-dev","gitSha":"abc1234","builtAtUtc":"2026-12-30T12:00:00Z"}"#,
        )
        .unwrap();
        std::fs::create_dir_all(custom.join("D3D12")).unwrap();
        std::fs::write(
            custom.join("D3D12").join("D3D12Core.dll"),
            build_synthetic_agility_pe(1, 620),
        )
        .unwrap();

        let st_ok = resolve_custom_build(&tmp, true, &custom.to_string_lossy());
        assert!(st_ok.valid);
        assert_eq!(st_ok.status, "ready");
        assert_eq!(st_ok.short_badge, "CUSTOM: abc1234");
        assert_eq!(st_ok.agility_minor, Some(620));
        assert_eq!(st_ok.managed_agility_minor, Some(621));
        assert!(!st_ok.agility_mismatch_note.is_empty());

        // Paused when unchecked
        let st_paused = resolve_custom_build(&tmp, false, &custom.to_string_lossy());
        assert!(!st_paused.valid);
        assert_eq!(st_paused.status, "paused");

        // Sync Agility SDK resolves mismatch & backs up 1.620
        let msg = sync_agility_sdk_to_custom_dir(&tmp, &custom.to_string_lossy()).unwrap();
        assert!(msg.contains("1.621"), "got {msg}");
        assert!(custom.join("D3D12").join("D3D12Core.dll.1.620.bak").is_file());
        let st_after = resolve_custom_build(&tmp, true, &custom.to_string_lossy());
        assert_eq!(st_after.agility_minor, Some(621));
        assert!(st_after.agility_mismatch_note.is_empty());

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
