use chrono::{DateTime, Local, Utc};
use serde::Serialize;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use zip::write::SimpleFileOptions;
use zip::{ZipArchive, ZipWriter};

pub const SAVE_TITLE_ID: &str = "7952987A";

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

fn find_blob0(container_dir: &Path) -> Option<PathBuf> {
    if let Ok(rd) = std::fs::read_dir(container_dir) {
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

pub fn import_saves_zip(root: &Path, configured_saves_dir: &str, src_zip: &Path) -> Result<u32, String> {
    let sdir = default_saves_dir(root, configured_saves_dir);
    if sdir.is_dir() {
        let _ = create_backup(root, configured_saves_dir);
    }
    std::fs::create_dir_all(&sdir).map_err(|e| e.to_string())?;
    let f = std::fs::File::open(src_zip).map_err(|e| e.to_string())?;
    let mut za = ZipArchive::new(f).map_err(|e| e.to_string())?;
    let mut count = 0u32;
    for i in 0..za.len() {
        let mut entry = za.by_index(i).map_err(|e| e.to_string())?;
        if entry.is_dir() {
            continue;
        }
        let Some(rel) = entry.enclosed_name() else {
            return Err("Refusing zip entry with unsafe path traversal.".to_string());
        };
        let rel_str = rel.to_string_lossy();
        if rel_str.contains("SettingsProfileSettings") || rel_str.ends_with("settings.ini") {
            continue;
        }
        let out_path = sdir.join(rel);
        if let Some(parent) = out_path.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let mut buf = Vec::new();
        entry.read_to_end(&mut buf).map_err(|e| e.to_string())?;
        std::fs::write(&out_path, &buf).map_err(|e| e.to_string())?;
        count += 1;
    }
    Ok(count)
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
}
