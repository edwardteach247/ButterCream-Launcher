use chrono::{DateTime, Local, Utc};
use serde::Serialize;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use zip::write::SimpleFileOptions;
use zip::{ZipArchive, ZipWriter};

pub const SAVE_TITLE_ID: &str = "7952987A";
pub const SAVE_USER_ID: &str = "0009000000000001";
pub const SAVE_SCID: &str = "00000000-0000-0000-0000-00007952987a";

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ExternalSaveSource {
    pub label: String,
    pub source_path: String,
    pub saves_dir: String,
    pub slot_count: u32,
    pub latest_mission: String,
    pub latest_pct: Option<f32>,
    pub latest_saved_local: String,
    pub has_storage: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveSlotInfo {
    pub container_name: String,
    pub path: String,
    pub mission: String,
    pub is_manual: Option<bool>,
    pub completion_pct: Option<f32>,
    pub saved_local: String,
    pub size_bytes: u64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveBackupInfo {
    pub name: String,
    pub path: String,
    pub modified_local: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SavesOverview {
    pub saves_dir: String,
    pub backups_dir: String,
    pub slots: Vec<SaveSlotInfo>,
    pub backups: Vec<SaveBackupInfo>,
}

pub fn default_saves_dir(root: &Path, configured: &str) -> PathBuf {
    if !configured.trim().is_empty() {
        PathBuf::from(configured)
    } else {
        root.join("data").join(SAVE_TITLE_ID).join("saves")
    }
}

pub fn backups_dir(root: &Path) -> PathBuf {
    root.join("data").join(SAVE_TITLE_ID).join("save-backups")
}

/// Parses unencrypted `ASAV` header of blob 0 (matching `saves.ps1::Read-AsavHeader`).
pub fn parse_asav_header(blob0: &[u8]) -> Option<(String, Option<bool>, Option<f32>, String)> {
    if blob0.len() < 0x15C || &blob0[0..4] != b"ASAV" {
        return None;
    }
    let unix_ts = u32::from_le_bytes([blob0[0x20], blob0[0x21], blob0[0x22], blob0[0x23]]);
    let saved_local = if unix_ts > 1_500_000_000 {
        DateTime::from_timestamp(unix_ts as i64, 0)
            .map(|dt| dt.with_timezone(&Local).format("%Y-%m-%d %H:%M").to_string())
            .unwrap_or_default()
    } else {
        String::new()
    };
    let end = (0x28 + 0x128).min(blob0.len());
    let u16_iter = blob0[0x28..end]
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .take_while(|&u| u != 0);
    let mission = String::from_utf16_lossy(&u16_iter.collect::<Vec<_>>())
        .trim()
        .to_string();
    let m_flag = u16::from_le_bytes([blob0[0x152], blob0[0x153]]);
    let is_manual = match m_flag {
        0 => Some(true),
        1 => Some(false),
        _ => None,
    };
    let raw_pct = f32::from_le_bytes([blob0[0x158], blob0[0x159], blob0[0x15A], blob0[0x15B]]);
    let completion_pct = if raw_pct.is_finite() && (0.0..=100.0).contains(&raw_pct) {
        Some((raw_pct * 10.0).round() / 10.0)
    } else {
        None
    };
    Some((mission, is_manual, completion_pct, saved_local))
}

fn dir_size(path: &Path) -> u64 {
    let mut total = 0u64;
    if let Ok(rd) = std::fs::read_dir(path) {
        for e in rd.flatten() {
            let p = e.path();
            if p.is_dir() {
                total += dir_size(&p);
            } else if let Ok(m) = p.metadata() {
                total += m.len();
            }
        }
    }
    total
}

fn is_hex_str(s: &str, len: usize) -> bool {
    s.len() == len && s.bytes().all(|b| b.is_ascii_hexdigit())
}

fn is_settings_container(name: &str) -> bool {
    name.starts_with("SettingsProfileSettings")
}

fn is_hashed_container_name(name: &str) -> bool {
    if let Some((left, right)) = name.rsplit_once('~') {
        !left.is_empty() && is_hex_str(right, 16)
    } else {
        false
    }
}

fn is_save_container_dir(dir: &Path) -> bool {
    if !dir.is_dir() {
        return false;
    }
    let Some(name) = dir.file_name().and_then(|s| s.to_str()) else {
        return false;
    };
    if is_hashed_container_name(name) {
        return true;
    }
    if name.contains('.') {
        return false;
    }
    if let Some(rest) = name.strip_prefix('v') {
        if !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_digit()) {
            return false;
        }
    }
    if dir.join(".display").is_file() {
        return true;
    }
    let is_legacy_name = name == "Player"
        || name == "SettingsProfileSettings"
        || name
            .strip_prefix("SARC")
            .map(|d| !d.is_empty() && d.bytes().all(|b| b.is_ascii_digit()))
            .unwrap_or(false);
    if is_legacy_name {
        if let Ok(rd) = std::fs::read_dir(dir) {
            for e in rd.flatten() {
                let p = e.path();
                if p.is_file() {
                    return true;
                }
                if p.is_dir() {
                    let sub = e.file_name().to_string_lossy().to_string();
                    if sub
                        .strip_prefix('v')
                        .map(|d| !d.is_empty() && d.bytes().all(|b| b.is_ascii_digit()))
                        .unwrap_or(false)
                    {
                        return true;
                    }
                }
            }
        }
    }
    false
}

fn newest_version_dir(container_dir: &Path) -> Option<PathBuf> {
    let mut best: Option<(u32, PathBuf)> = None;
    for e in std::fs::read_dir(container_dir).ok()?.flatten() {
        let p = e.path();
        if !p.is_dir() {
            continue;
        }
        let n = e.file_name().to_string_lossy().to_string();
        if let Some(d) = n.strip_prefix('v') {
            if let Ok(ver) = d.parse::<u32>() {
                if best.as_ref().map(|(bv, _)| ver > *bv).unwrap_or(true) {
                    best = Some((ver, p));
                }
            }
        }
    }
    best.map(|(_, p)| p)
}

fn find_blob0(container_dir: &Path) -> Option<PathBuf> {
    let check_dir = newest_version_dir(container_dir).unwrap_or_else(|| container_dir.to_path_buf());
    let zero = check_dir.join("0");
    if zero.is_file() {
        return Some(zero);
    }
    if let Ok(rd) = std::fs::read_dir(&check_dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.is_file() {
                let nl = e.file_name().to_string_lossy().to_ascii_lowercase();
                if nl == "data" || nl.ends_with(".dat") || nl == "0" || nl.contains("blob") {
                    return Some(p);
                }
            } else if p.is_dir() {
                if let Some(sub) = find_blob0(&p) {
                    return Some(sub);
                }
            }
        }
    }
    None
}

fn copy_dir_recursive(src: &Path, dst: &Path, skip_settings: bool) -> Result<(), String> {
    std::fs::create_dir_all(dst).map_err(|e| e.to_string())?;
    for entry in std::fs::read_dir(src).map_err(|e| e.to_string())?.flatten() {
        let name = entry.file_name().to_string_lossy().to_string();
        if skip_settings && name.starts_with("SettingsProfileSettings") {
            continue;
        }
        let sp = entry.path();
        let dp = dst.join(&name);
        if sp.is_dir() {
            copy_dir_recursive(&sp, &dp, skip_settings)?;
        } else {
            std::fs::copy(&sp, &dp).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

pub fn list_saves(root: &Path, configured_saves_dir: &str) -> SavesOverview {
    let sdir = default_saves_dir(root, configured_saves_dir);
    let bdir = backups_dir(root);
    let mut slots = Vec::new();

    if sdir.is_dir() {
        if let Ok(users) = std::fs::read_dir(&sdir) {
            for u in users.flatten() {
                let up = u.path();
                if !up.is_dir() {
                    continue;
                }
                if let Ok(scids) = std::fs::read_dir(&up) {
                    for sc in scids.flatten() {
                        let scp = sc.path();
                        if !scp.is_dir() {
                            continue;
                        }
                        if let Ok(conts) = std::fs::read_dir(&scp) {
                            for c in conts.flatten() {
                                let cp = c.path();
                                if !cp.is_dir() {
                                    continue;
                                }
                                let cname = c.file_name().to_string_lossy().to_string();
                                if cname.starts_with("SettingsProfileSettings") {
                                    continue;
                                }
                                let size_bytes = dir_size(&cp);
                                let mut mission = String::new();
                                let mut is_manual = None;
                                let mut completion_pct = None;
                                let mut saved_local = String::new();
                                if let Some(b0) = find_blob0(&cp) {
                                    if let Ok(mut f) = std::fs::File::open(&b0) {
                                        let mut buf = vec![0u8; 0x180];
                                        let n = f.read(&mut buf).unwrap_or(0);
                                        if let Some((m, man, pct, ts)) = parse_asav_header(&buf[..n]) {
                                            mission = m;
                                            is_manual = man;
                                            completion_pct = pct;
                                            saved_local = ts;
                                        }
                                    }
                                }
                                if saved_local.is_empty() {
                                    if let Ok(meta) = cp.metadata().and_then(|m| m.modified()) {
                                        let dt: DateTime<Local> = meta.into();
                                        saved_local = dt.format("%Y-%m-%d %H:%M").to_string();
                                    }
                                }
                                slots.push(SaveSlotInfo {
                                    container_name: cname,
                                    path: cp.to_string_lossy().to_string(),
                                    mission,
                                    is_manual,
                                    completion_pct,
                                    saved_local,
                                    size_bytes,
                                });
                            }
                        }
                    }
                }
            }
        }
    }
    slots.sort_by(|a, b| b.saved_local.cmp(&a.saved_local));

    let mut backups = Vec::new();
    if bdir.is_dir() {
        if let Ok(rd) = std::fs::read_dir(&bdir) {
            for e in rd.flatten() {
                let p = e.path();
                if !p.is_dir() {
                    continue;
                }
                let modified_local = p
                    .metadata()
                    .and_then(|m| m.modified())
                    .map(|st| {
                        let dt: DateTime<Local> = st.into();
                        dt.format("%Y-%m-%d %H:%M").to_string()
                    })
                    .unwrap_or_default();
                backups.push(SaveBackupInfo {
                    name: e.file_name().to_string_lossy().to_string(),
                    path: p.to_string_lossy().to_string(),
                    modified_local,
                });
            }
        }
    }
    backups.sort_by(|a, b| b.name.cmp(&a.name));

    SavesOverview {
        saves_dir: sdir.to_string_lossy().to_string(),
        backups_dir: bdir.to_string_lossy().to_string(),
        slots,
        backups,
    }
}

pub fn create_backup(root: &Path, configured_saves_dir: &str) -> Result<String, String> {
    let sdir = default_saves_dir(root, configured_saves_dir);
    if !sdir.is_dir() {
        return Err(format!("Saves folder not found: {}", sdir.display()));
    }
    let stamp = Utc::now().format("%Y%m%d-%H%M%S").to_string();
    let dst = backups_dir(root).join(stamp);
    copy_dir_recursive(&sdir, &dst, false)?;
    Ok(dst.to_string_lossy().to_string())
}

pub fn restore_backup(root: &Path, configured_saves_dir: &str, backup_name: &str) -> Result<(), String> {
    if backup_name.contains(['\\', '/']) || backup_name.contains("..") {
        return Err("Invalid backup name.".to_string());
    }
    let src = backups_dir(root).join(backup_name);
    if !src.is_dir() {
        return Err(format!("Backup not found: {}", src.display()));
    }
    let dst = default_saves_dir(root, configured_saves_dir);
    if dst.is_dir() {
        let _ = create_backup(root, configured_saves_dir);
    }
    copy_dir_recursive(&src, &dst, true)
}

fn add_dir_to_zip<W: Write + std::io::Seek>(
    zip: &mut ZipWriter<W>,
    base: &Path,
    cur: &Path,
    opts: SimpleFileOptions,
) -> Result<(), String> {
    for e in std::fs::read_dir(cur).map_err(|e| e.to_string())?.flatten() {
        let p = e.path();
        let rel = p
            .strip_prefix(base)
            .map_err(|e| e.to_string())?
            .to_string_lossy()
            .replace('\\', "/");
        if p.is_dir() {
            add_dir_to_zip(zip, base, &p, opts)?;
        } else {
            zip.start_file(&rel, opts).map_err(|e| e.to_string())?;
            let data = std::fs::read(&p).map_err(|e| e.to_string())?;
            zip.write_all(&data).map_err(|e| e.to_string())?;
        }
    }
    Ok(())
}

pub fn export_saves_zip(root: &Path, configured_saves_dir: &str, dest_zip: &Path) -> Result<String, String> {
    let sdir = default_saves_dir(root, configured_saves_dir);
    if !sdir.is_dir() {
        return Err("No saves folder found to export.".to_string());
    }
    let f = std::fs::File::create(dest_zip).map_err(|e| e.to_string())?;
    let mut zw = ZipWriter::new(f);
    let opts = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
    add_dir_to_zip(&mut zw, &sdir, &sdir, opts)?;
    zw.finish().map_err(|e| e.to_string())?;
    Ok(dest_zip.to_string_lossy().to_string())
}

fn find_save_user_dir(saves_dir: &Path) -> Option<PathBuf> {
    if !saves_dir.is_dir() {
        return None;
    }
    let mut cands = Vec::new();
    let preferred = saves_dir.join(SAVE_USER_ID);
    if preferred.is_dir() {
        cands.push(preferred);
    }
    if let Ok(rd) = std::fs::read_dir(saves_dir) {
        for e in rd.flatten() {
            let p = e.path();
            if !p.is_dir() {
                continue;
            }
            let n = e.file_name().to_string_lossy().to_string();
            if is_hex_str(&n, 16) && !n.eq_ignore_ascii_case(SAVE_USER_ID) {
                cands.push(p);
            }
        }
    }
    for cand in cands {
        if user_dir_has_game_saves(&cand) {
            return Some(cand);
        }
    }
    None
}

fn user_dir_has_game_saves(user_dir: &Path) -> bool {
    let Ok(scids) = std::fs::read_dir(user_dir) else {
        return false;
    };
    for sc in scids.flatten() {
        let scp = sc.path();
        if !scp.is_dir() {
            continue;
        }
        if let Ok(conts) = std::fs::read_dir(&scp) {
            for c in conts.flatten() {
                let cp = c.path();
                let cname = c.file_name().to_string_lossy().to_string();
                if is_save_container_dir(&cp) && !is_settings_container(&cname) {
                    return true;
                }
            }
        }
    }
    false
}

fn summarize_saves_dir(saves_dir: &Path) -> Option<(u32, String, Option<f32>, String)> {
    let user_dir = find_save_user_dir(saves_dir)?;
    let mut slots: Vec<(String, String, Option<f32>, bool)> = Vec::new();
    let mut non_settings = 0u32;
    let Ok(scids) = std::fs::read_dir(&user_dir) else {
        return None;
    };
    for sc in scids.flatten() {
        let scp = sc.path();
        if !scp.is_dir() {
            continue;
        }
        let Ok(conts) = std::fs::read_dir(&scp) else {
            continue;
        };
        for c in conts.flatten() {
            let cp = c.path();
            let cname = c.file_name().to_string_lossy().to_string();
            if !is_save_container_dir(&cp) || is_settings_container(&cname) {
                continue;
            }
            non_settings += 1;
            let mut mission = String::new();
            let mut pct = None;
            let mut saved_local = String::new();
            if let Some(b0) = find_blob0(&cp) {
                if let Ok(mut f) = std::fs::File::open(&b0) {
                    let mut buf = vec![0u8; 0x180];
                    let n = f.read(&mut buf).unwrap_or(0);
                    if let Some((m, _, p, ts)) = parse_asav_header(&buf[..n]) {
                        mission = m;
                        pct = p;
                        saved_local = ts;
                    }
                }
            }
            if saved_local.is_empty() {
                if let Ok(meta) = cp.metadata().and_then(|m| m.modified()) {
                    let dt: DateTime<Local> = meta.into();
                    saved_local = dt.format("%Y-%m-%d %H:%M").to_string();
                }
            }
            let is_sarc = cname.starts_with("SARC");
            slots.push((saved_local, mission, pct, is_sarc));
        }
    }
    if non_settings == 0 {
        return None;
    }
    let sarc_count = slots.iter().filter(|s| s.3).count() as u32;
    let count = if sarc_count > 0 { sarc_count } else { non_settings };
    slots.sort_by(|a, b| b.0.cmp(&a.0));
    let top = &slots[0];
    Some((count, top.1.clone(), top.2, top.0.clone()))
}

fn canonical_norm(p: &Path) -> String {
    let resolved = std::fs::canonicalize(p).unwrap_or_else(|_| p.to_path_buf());
    let s = resolved.to_string_lossy().to_string();
    s.strip_prefix("\\\\?\\")
        .unwrap_or(&s)
        .trim_end_matches(['\\', '/'])
        .to_ascii_lowercase()
}

fn is_fork_folder_name(name: &str) -> bool {
    let n = name.to_ascii_lowercase();
    [
        "larp",
        "buttercream",
        "vodka",
        "lmb",
        "frontier",
        "victory",
        "revictory",
        "darner",
        "whiskey",
        "leonida",
        "tequila",
        "mandy",
        "hyperport",
        "jinx",
        "cal",
        "lowtide",
        "oceandrive",
        "americas",
        "mangrove",
        "foxhound",
    ]
    .iter()
    .any(|kw| n.contains(kw))
}

fn walk_find_save_sources(
    root_dir: &Path,
    label: &str,
    max_depth: usize,
    max_dirs: usize,
    own_saves_norm: &str,
    seen: &mut std::collections::HashSet<String>,
    out: &mut Vec<ExternalSaveSource>,
) {
    if !root_dir.is_dir() {
        return;
    }
    let mut stack: Vec<(PathBuf, usize)> = vec![(root_dir.to_path_buf(), 0)];
    let mut visited = 0usize;
    while let Some((dir, depth)) = stack.pop() {
        if visited >= max_dirs {
            break;
        }
        visited += 1;
        let leaf = dir
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        if leaf.eq_ignore_ascii_case("save-backups")
            || leaf.eq_ignore_ascii_case("node_modules")
            || leaf.eq_ignore_ascii_case(".git")
            || leaf.eq_ignore_ascii_case("cache")
            || leaf.eq_ignore_ascii_case("tmp")
        {
            continue;
        }
        let cand_saves = dir.join("saves");
        if cand_saves.is_dir() {
            let norm = canonical_norm(&cand_saves);
            if norm != own_saves_norm && seen.insert(norm) {
                if let Some((slot_count, latest_mission, latest_pct, latest_saved_local)) =
                    summarize_saves_dir(&cand_saves)
                {
                    let has_storage = dir.join("storage").is_dir();
                    out.push(ExternalSaveSource {
                        label: label.to_string(),
                        source_path: dir.to_string_lossy().to_string(),
                        saves_dir: cand_saves.to_string_lossy().to_string(),
                        slot_count,
                        latest_mission,
                        latest_pct,
                        latest_saved_local,
                        has_storage,
                    });
                    continue;
                }
            }
        }
        if leaf.eq_ignore_ascii_case("saves") {
            let norm = canonical_norm(&dir);
            if norm != own_saves_norm && seen.insert(norm) {
                if let Some((slot_count, latest_mission, latest_pct, latest_saved_local)) =
                    summarize_saves_dir(&dir)
                {
                    let parent = dir.parent();
                    let src_path = parent.unwrap_or(&dir);
                    let has_storage = parent.map(|p| p.join("storage").is_dir()).unwrap_or(false);
                    out.push(ExternalSaveSource {
                        label: label.to_string(),
                        source_path: src_path.to_string_lossy().to_string(),
                        saves_dir: dir.to_string_lossy().to_string(),
                        slot_count,
                        latest_mission,
                        latest_pct,
                        latest_saved_local,
                        has_storage,
                    });
                    continue;
                }
            }
        }
        if depth < max_depth {
            if let Ok(rd) = std::fs::read_dir(&dir) {
                for e in rd.flatten() {
                    let p = e.path();
                    if p.is_dir() {
                        stack.push((p, depth + 1));
                    }
                }
            }
        }
    }
}

/// Scans known LARP, VODKA, LMB/Frontier, and sibling install folders for importable saves.
pub fn scan_external_save_sources(root: &Path, configured_saves_dir: &str) -> Vec<ExternalSaveSource> {
    let own_saves = default_saves_dir(root, configured_saves_dir);
    let own_norm = canonical_norm(&own_saves);
    let mut seen = std::collections::HashSet::new();
    let mut out = Vec::new();

    let local_app = std::env::var_os("LOCALAPPDATA").map(PathBuf::from);
    let roam_app = std::env::var_os("APPDATA").map(PathBuf::from);
    let user_prof = std::env::var_os("USERPROFILE").map(PathBuf::from);
    let local_low = user_prof.as_ref().map(|u| u.join("AppData").join("LocalLow"));

    let mut known: Vec<(&str, PathBuf)> = Vec::new();
    if let Some(la) = &local_app {
        known.push(("LARP / ButterCream AppData", la.join("larp").join("data")));
        known.push(("LARP-More-Better / Frontier", la.join("larp-more-better").join("data")));
        known.push(("Frontier Launcher", la.join("frontier").join("data")));
        known.push(("Victory AppData", la.join("victory").join("data")));
        known.push(("Darner AppData", la.join("darner").join("data")));
        known.push(("ReVictory AppData", la.join("revictory").join("data")));
        known.push(("VictoryX Launcher", la.join("VictoryX").join("game").join("data")));
        known.push(("VictoryX Standalone", la.join("VictoryX").join("data")));
        known.push(("Leonida Launcher", la.join("Leonida").join("d3d12").join("data")));
        known.push(("Leonida Standalone", la.join("leonida").join("data")));
    }
    if let Some(ra) = &roam_app {
        known.push(("VODKA AppData", ra.join("app.skuza.vodka").join("data")));
        known.push(("VODKA-RDNA Launcher", ra.join("app.vglalala.vodka-rdna").join("data")));
        known.push(("VODKA-Slim Launcher", ra.join("app.pitxyqq.vodka-slim").join("data")));
        known.push(("Manu VODKA", ra.join("local.manu.vodka").join("data")));
        known.push(("LARP-More-Better AppData", ra.join("larp-more-better").join("data")));
        known.push(("Whiskey Launcher", ra.join("app.whiskey.launcher").join("data")));
        known.push(("Tequila Launcher", ra.join("app.tequila.launcher").join("data")));
        known.push(("Mandy Launcher", ra.join("app.mandy.launcher").join("data")));
        known.push(("Hyperport Launcher", ra.join("com.zetra.hyperport").join("data")));
        known.push(("Jinx Launcher", ra.join("dev.jinx.launcher").join("data")));
        known.push(("Cal Launcher", ra.join("io.github.jamescicada.cal").join("data")));
    }
    if let Some(ll) = &local_low {
        known.push(("Victory LocalLow", ll.join("victory").join("data")));
        known.push(("Darner LocalLow", ll.join("darner").join("data")));
    }
    for (label, path) in known {
        walk_find_save_sources(&path, label, 3, 200, &own_norm, &mut seen, &mut out);
    }

    for (label, var) in [
        ("Env LARP_SAVES_DIR", "LARP_SAVES_DIR"),
        ("Env LARP_DATA_DIR", "LARP_DATA_DIR"),
        ("Env VICTORY_DATA_DIR", "VICTORY_DATA_DIR"),
        ("Env DARNER_DATA_DIR", "DARNER_DATA_DIR"),
        ("Env LEONIDA_DATA_DIR", "LEONIDA_DATA_DIR"),
    ] {
        if let Some(val) = std::env::var_os(var) {
            walk_find_save_sources(&PathBuf::from(val), label, 3, 200, &own_norm, &mut seen, &mut out);
        }
    }

    // Dynamic scan of %LOCALAPPDATA% and %APPDATA% for sibling fork folders (incl. custom vodka / lmb / larp builds).
    for base in [local_app.as_ref(), roam_app.as_ref()].into_iter().flatten() {
        if let Ok(rd) = std::fs::read_dir(base) {
            for e in rd.flatten() {
                let p = e.path();
                if !p.is_dir() {
                    continue;
                }
                let name = e.file_name().to_string_lossy().to_string();
                if is_fork_folder_name(&name) {
                    walk_find_save_sources(&p, &name, 3, 180, &own_norm, &mut seen, &mut out);
                }
            }
        }
    }

    // Safe sibling scan of parent folder only (never crawl broad user/OS roots).
    if let Some(parent) = root.parent() {
        let mut broad = std::collections::HashSet::new();
        for b in [
            user_prof.as_ref().cloned(),
            local_app.clone(),
            roam_app.clone(),
            local_low.clone(),
            user_prof.as_ref().map(|u| u.join("Desktop")),
            user_prof.as_ref().map(|u| u.join("Downloads")),
            user_prof.as_ref().map(|u| u.join("Documents")),
            user_prof.as_ref().map(|u| u.join("OneDrive")),
            Some(std::env::temp_dir()),
        ]
        .into_iter()
        .flatten()
        {
            broad.insert(canonical_norm(&b));
        }
        let parent_norm = canonical_norm(parent);
        let is_drive_root = parent_norm.len() <= 3 && parent_norm.ends_with(':');
        if !is_drive_root && !broad.contains(&parent_norm) {
            if let Ok(rd) = std::fs::read_dir(parent) {
                let self_norm = canonical_norm(root);
                for e in rd.flatten() {
                    let p = e.path();
                    if !p.is_dir() || canonical_norm(&p) == self_norm {
                        continue;
                    }
                    let name = e.file_name().to_string_lossy().to_string();
                    let has_marker = is_fork_folder_name(&name)
                        || p.join("data").join(SAVE_TITLE_ID).join("saves").is_dir()
                        || p.join("bin").join("larp.exe").is_file()
                        || p.join("bin").join("ButterCream.exe").is_file();
                    if has_marker {
                        walk_find_save_sources(&p, &format!("Nearby: {name}"), 3, 180, &own_norm, &mut seen, &mut out);
                    }
                }
            }
        }
    }

    out.sort_by(|a, b| b.latest_saved_local.cmp(&a.latest_saved_local));
    out
}

fn copy_normalized_saves(src_saves: &Path, dst_saves: &Path) -> Result<(), String> {
    let Some(user_dir) = find_save_user_dir(src_saves) else {
        return Err(format!("No readable game saves found in {}", src_saves.display()));
    };
    let leaf = user_dir
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_default();
    if leaf.eq_ignore_ascii_case(SAVE_USER_ID) {
        copy_dir_recursive(src_saves, dst_saves, false)
    } else {
        let dst_user = dst_saves.join(SAVE_USER_ID);
        copy_dir_recursive(&user_dir, &dst_user, false)
    }
}

/// Resolves ANY fork save directory layout (LARP, VODKA, LMB/Frontier, bare user ID, SCID, or SARC* container)
/// into a normalized staging `<stage>/title/{saves,storage}` directory.
fn resolve_and_stage_save_source(src_dir: &Path, stage_title: &Path) -> Result<(bool, u32), String> {
    let mut candidates: Vec<PathBuf> = Vec::new();
    let mut stack: Vec<(PathBuf, usize)> = vec![(src_dir.to_path_buf(), 0)];
    let mut visited = 0usize;
    while let Some((d, depth)) = stack.pop() {
        if visited >= 400 {
            break;
        }
        visited += 1;
        candidates.push(d.clone());
        if depth < 5 {
            if let Ok(rd) = std::fs::read_dir(&d) {
                for e in rd.flatten() {
                    let p = e.path();
                    if p.is_dir() {
                        stack.push((p, depth + 1));
                    }
                }
            }
        }
    }
    candidates.sort_by_key(|p| p.as_os_str().len());

    for d in candidates {
        let leaf = d
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        let nested_saves = d.join("saves");
        if nested_saves.is_dir() && summarize_saves_dir(&nested_saves).is_some() {
            let _ = std::fs::remove_dir_all(stage_title);
            std::fs::create_dir_all(stage_title).map_err(|e| e.to_string())?;
            copy_normalized_saves(&nested_saves, &stage_title.join("saves"))?;
            let sib_storage = d.join("storage");
            let has_storage = sib_storage.is_dir();
            if has_storage {
                copy_dir_recursive(&sib_storage, &stage_title.join("storage"), false)?;
            }
            let count = summarize_saves_dir(&stage_title.join("saves"))
                .map(|s| s.0)
                .unwrap_or(0);
            return Ok((has_storage, count));
        }
        if leaf.eq_ignore_ascii_case("saves") && summarize_saves_dir(&d).is_some() {
            let _ = std::fs::remove_dir_all(stage_title);
            std::fs::create_dir_all(stage_title).map_err(|e| e.to_string())?;
            copy_normalized_saves(&d, &stage_title.join("saves"))?;
            let has_storage = d
                .parent()
                .map(|p| p.join("storage").is_dir())
                .unwrap_or(false);
            if let Some(parent) = d.parent() {
                if has_storage {
                    copy_dir_recursive(&parent.join("storage"), &stage_title.join("storage"), false)?;
                }
            }
            let count = summarize_saves_dir(&stage_title.join("saves"))
                .map(|s| s.0)
                .unwrap_or(0);
            return Ok((has_storage, count));
        }
        if is_hex_str(&leaf, 16) && user_dir_has_game_saves(&d) {
            let _ = std::fs::remove_dir_all(stage_title);
            copy_dir_recursive(&d, &stage_title.join("saves").join(SAVE_USER_ID), false)?;
            if let Some((count, _, _, _)) = summarize_saves_dir(&stage_title.join("saves")) {
                return Ok((false, count));
            }
        }
        if leaf.eq_ignore_ascii_case(SAVE_SCID) {
            let _ = std::fs::remove_dir_all(stage_title);
            let dst = stage_title.join("saves").join(SAVE_USER_ID).join(&leaf);
            copy_dir_recursive(&d, &dst, false)?;
            if let Some((count, _, _, _)) = summarize_saves_dir(&stage_title.join("saves")) {
                return Ok((false, count));
            }
        }
        if is_save_container_dir(&d) && !is_settings_container(&leaf) {
            let _ = std::fs::remove_dir_all(stage_title);
            let dst = stage_title.join("saves").join(SAVE_USER_ID).join(SAVE_SCID).join(&leaf);
            copy_dir_recursive(&d, &dst, false)?;
            if let Some((count, _, _, _)) = summarize_saves_dir(&stage_title.join("saves")) {
                return Ok((false, count));
            }
        }
        if let Ok(rd) = std::fs::read_dir(&d) {
            let children: Vec<PathBuf> = rd
                .flatten()
                .map(|e| e.path())
                .filter(|p| is_save_container_dir(p))
                .collect();
            let has_non_settings = children.iter().any(|p| {
                p.file_name()
                    .and_then(|s| s.to_str())
                    .map(|n| !is_settings_container(n))
                    .unwrap_or(false)
            });
            if has_non_settings {
                let _ = std::fs::remove_dir_all(stage_title);
                let to_scid = stage_title.join("saves").join(SAVE_USER_ID).join(SAVE_SCID);
                for c in children {
                    let cname = c.file_name().unwrap_or_default().to_string_lossy().to_string();
                    copy_dir_recursive(&c, &to_scid.join(cname), false)?;
                }
                if let Some((count, _, _, _)) = summarize_saves_dir(&stage_title.join("saves")) {
                    return Ok((false, count));
                }
            }
        }
    }
    Err(format!(
        "No readable saves found in {} (expected LARP/VODKA/LMB saves\\ or SARC* containers).",
        src_dir.display()
    ))
}

fn find_settings_containers(saves_root: &Path) -> Vec<(PathBuf, PathBuf)> {
    let mut found = Vec::new();
    let mut stack = vec![saves_root.to_path_buf()];
    while let Some(d) = stack.pop() {
        if let Ok(rd) = std::fs::read_dir(&d) {
            for e in rd.flatten() {
                let p = e.path();
                if !p.is_dir() {
                    continue;
                }
                let n = e.file_name().to_string_lossy().to_string();
                if is_settings_container(&n) {
                    if let Ok(rel) = p.strip_prefix(saves_root) {
                        found.push((p.clone(), rel.to_path_buf()));
                    }
                } else {
                    stack.push(p);
                }
            }
        }
    }
    found
}

fn apply_staged_saves(
    root: &Path,
    configured_saves_dir: &str,
    stage_title: &Path,
    has_storage: bool,
    slot_count: u32,
    src_label: &str,
) -> Result<String, String> {
    let dst_saves = default_saves_dir(root, configured_saves_dir);
    let dst_title = dst_saves
        .parent()
        .map(|p| p.to_path_buf())
        .unwrap_or_else(|| root.join("data").join(SAVE_TITLE_ID));
    let dst_storage = dst_title.join("storage");
    let backup_root = backups_dir(root).join(Utc::now().format("%Y%m%d-%H%M%S").to_string());
    let mut backed_up_saves = false;
    if dst_saves.is_dir() {
        copy_dir_recursive(&dst_saves, &backup_root.join("saves"), false)?;
        backed_up_saves = true;
    }
    if has_storage && dst_storage.is_dir() {
        copy_dir_recursive(&dst_storage, &backup_root.join("storage"), false)?;
    }

    let local_settings = if backed_up_saves {
        find_settings_containers(&backup_root.join("saves"))
    } else {
        Vec::new()
    };

    if dst_saves.is_dir() {
        let _ = std::fs::remove_dir_all(&dst_saves);
    }
    copy_dir_recursive(&stage_title.join("saves"), &dst_saves, false)?;
    if has_storage && stage_title.join("storage").is_dir() {
        if dst_storage.is_dir() {
            let _ = std::fs::remove_dir_all(&dst_storage);
        }
        copy_dir_recursive(&stage_title.join("storage"), &dst_storage, false)?;
    }

    // Preserve local SettingsProfileSettings* (never touches settings.ini!).
    if !local_settings.is_empty() {
        for (p, _) in find_settings_containers(&dst_saves) {
            let _ = std::fs::remove_dir_all(&p);
        }
        for (src_set, rel) in local_settings {
            let dst_set = dst_saves.join(rel);
            copy_dir_recursive(&src_set, &dst_set, false)?;
        }
    }

    let bnote = if backed_up_saves {
        " (backup saved, SettingsProfileSettings & settings.ini protected)"
    } else {
        " (settings.ini untouched)"
    };
    Ok(format!(
        "Imported {slot_count} save slot(s) from {src_label}{}{bnote}.",
        if has_storage { " + storage" } else { "" }
    ))
}

/// Safely imports saves from ANY LARP, VODKA, LMB/Frontier, or container folder layout.
pub fn import_saves_from_folder(
    root: &Path,
    configured_saves_dir: &str,
    src_path: &Path,
) -> Result<String, String> {
    if !src_path.is_dir() {
        return Err(format!("Save folder not found: {}", src_path.display()));
    }
    let own_saves = default_saves_dir(root, configured_saves_dir);
    let own_norm = canonical_norm(&own_saves);
    let src_norm = canonical_norm(src_path);
    if src_norm == own_norm
        || canonical_norm(&src_path.join("saves")) == own_norm
        || own_saves
            .parent()
            .map(|p| canonical_norm(p) == src_norm)
            .unwrap_or(false)
    {
        return Err("Selected folder is already this install's active saves folder.".to_string());
    }
    let stage = root
        .join("tmp")
        .join(format!("save-imp-{}", Utc::now().timestamp_millis()));
    let stage_title = stage.join("title");
    let res = (|| {
        let (has_storage, slot_count) = resolve_and_stage_save_source(src_path, &stage_title)?;
        apply_staged_saves(
            root,
            configured_saves_dir,
            &stage_title,
            has_storage,
            slot_count,
            &src_path.file_name().unwrap_or_default().to_string_lossy(),
        )
    })();
    let _ = std::fs::remove_dir_all(&stage);
    res
}

pub fn import_saves_zip(root: &Path, configured_saves_dir: &str, src_zip: &Path) -> Result<u32, String> {
    let stage = root
        .join("tmp")
        .join(format!("save-zip-{}", Utc::now().timestamp_millis()));
    let unzipped = stage.join("unzipped");
    let stage_title = stage.join("title");
    std::fs::create_dir_all(&unzipped).map_err(|e| e.to_string())?;
    let res = (|| {
        let f = std::fs::File::open(src_zip).map_err(|e| e.to_string())?;
        let mut za = ZipArchive::new(f).map_err(|e| e.to_string())?;
        for i in 0..za.len() {
            let mut entry = za.by_index(i).map_err(|e| e.to_string())?;
            if entry.is_dir() {
                continue;
            }
            let Some(rel) = entry.enclosed_name() else {
                return Err("Refusing zip entry with unsafe path traversal.".to_string());
            };
            let rel_str = rel.to_string_lossy();
            if rel_str.ends_with("settings.ini") {
                continue;
            }
            let out_path = unzipped.join(rel);
            if let Some(parent) = out_path.parent() {
                std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            let mut buf = Vec::new();
            entry.read_to_end(&mut buf).map_err(|e| e.to_string())?;
            std::fs::write(&out_path, &buf).map_err(|e| e.to_string())?;
        }
        let (has_storage, slot_count) = resolve_and_stage_save_source(&unzipped, &stage_title)?;
        let _ = apply_staged_saves(
            root,
            configured_saves_dir,
            &stage_title,
            has_storage,
            slot_count,
            &src_zip.file_name().unwrap_or_default().to_string_lossy(),
        )?;
        Ok(slot_count)
    })();
    let _ = std::fs::remove_dir_all(&stage);
    res
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_asav_header_accurately() {
        let mut b = vec![0u8; 0x180];
        b[0..4].copy_from_slice(b"ASAV");
        b[0x20..0x24].copy_from_slice(&1_735_000_000u32.to_le_bytes());
        let name_u16: Vec<u16> = "Vice Beach".encode_utf16().collect();
        for (i, u) in name_u16.iter().enumerate() {
            b[0x28 + i * 2..0x2A + i * 2].copy_from_slice(&u.to_le_bytes());
        }
        b[0x152..0x154].copy_from_slice(&0u16.to_le_bytes()); // manual
        b[0x158..0x15C].copy_from_slice(&42.5f32.to_le_bytes());
        let (mission, manual, pct, ts) = parse_asav_header(&b).unwrap();
        assert_eq!(mission, "Vice Beach");
        assert_eq!(manual, Some(true));
        assert_eq!(pct, Some(42.5));
        assert!(!ts.is_empty());
    }

    #[test]
    fn imports_cross_fork_vodka_lmb_saves_safely() {
        let base = std::env::temp_dir().join(format!("bc-save-imp-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let root = base.join("bc");
        let own_set = root
            .join("data")
            .join(SAVE_TITLE_ID)
            .join("saves")
            .join(SAVE_USER_ID)
            .join(SAVE_SCID)
            .join("SettingsProfileSettings~0123456789ABCDEF");
        std::fs::create_dir_all(&own_set).unwrap();
        std::fs::write(own_set.join("0"), b"LOCAL_SETTINGS").unwrap();
        let ini_path = root.join("data").join(SAVE_TITLE_ID).join("settings.ini");
        std::fs::write(&ini_path, b"keep=1").unwrap();

        // Foreign 16-hex user ID (e.g. VODKA / LMB) + sibling storage + foreign SettingsProfileSettings
        let ext = base.join("vodka");
        let ext_slot = ext
            .join("data")
            .join(SAVE_TITLE_ID)
            .join("saves")
            .join("0009000000000099")
            .join(SAVE_SCID)
            .join("SARC0000~ABCDEF0123456789")
            .join("v1");
        std::fs::create_dir_all(&ext_slot).unwrap();
        let mut hdr = vec![0u8; 0x180];
        hdr[0..4].copy_from_slice(b"ASAV");
        hdr[0x20..0x24].copy_from_slice(&1_735_000_000u32.to_le_bytes());
        hdr[0x158..0x15C].copy_from_slice(&55.0f32.to_le_bytes());
        std::fs::write(ext_slot.join("0"), &hdr).unwrap();
        let ext_set = ext
            .join("data")
            .join(SAVE_TITLE_ID)
            .join("saves")
            .join("0009000000000099")
            .join(SAVE_SCID)
            .join("SettingsProfileSettings~0123456789ABCDEF");
        std::fs::create_dir_all(&ext_set).unwrap();
        std::fs::write(ext_set.join("0"), b"FOREIGN_SETTINGS").unwrap();
        std::fs::create_dir_all(ext.join("data").join(SAVE_TITLE_ID).join("storage")).unwrap();
        std::fs::write(ext.join("data").join(SAVE_TITLE_ID).join("storage").join("s.bin"), b"ST").unwrap();

        // Self-import must be refused.
        assert!(import_saves_from_folder(&root, "", &root.join("data").join(SAVE_TITLE_ID).join("saves")).is_err());

        // Import from VODKA folder normalizes user ID, preserves local SettingsProfileSettings, keeps settings.ini, copies storage.
        let msg = import_saves_from_folder(&root, "", &ext).unwrap();
        assert!(msg.contains("1 save slot"), "got: {msg}");
        assert_eq!(std::fs::read(own_set.join("0")).unwrap(), b"LOCAL_SETTINGS");
        assert_eq!(std::fs::read(&ini_path).unwrap(), b"keep=1");
        assert!(root
            .join("data")
            .join(SAVE_TITLE_ID)
            .join("saves")
            .join(SAVE_USER_ID)
            .join(SAVE_SCID)
            .join("SARC0000~ABCDEF0123456789")
            .join("v1")
            .join("0")
            .is_file());
        assert!(root.join("data").join(SAVE_TITLE_ID).join("storage").join("s.bin").is_file());

        let _ = std::fs::remove_dir_all(&base);
    }
}
