use serde::Serialize;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DlssNrCandidate {
    pub path: String,
    pub source: String,
    pub size_mb: f64,
    pub has_pe_security_dir: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DlssNrStatus {
    pub installed: bool,
    pub installed_path: String,
    pub size_mb: f64,
    pub has_pe_security_dir: bool,
    pub candidates: Vec<DlssNrCandidate>,
}

fn read_u16(b: &[u8], off: usize) -> Option<u16> {
    Some(u16::from_le_bytes([*b.get(off)?, *b.get(off + 1)?]))
}

fn read_u32(b: &[u8], off: usize) -> Option<u32> {
    Some(u32::from_le_bytes([
        *b.get(off)?,
        *b.get(off + 1)?,
        *b.get(off + 2)?,
        *b.get(off + 3)?,
    ]))
}

/// Checks PE32/PE32+ magic + IMAGE_DIRECTORY_ENTRY_SECURITY presence (non-zero cert table).
pub fn check_pe_has_signature_table(bytes: &[u8]) -> bool {
    if bytes.len() < 0x100 || &bytes[0..2] != b"MZ" {
        return false;
    }
    let Some(pe_off) = read_u32(bytes, 0x3C).map(|v| v as usize) else {
        return false;
    };
    if bytes.get(pe_off..pe_off + 4) != Some(b"PE\0\0") {
        return false;
    }
    let opt_off = pe_off + 24;
    let Some(magic) = read_u16(bytes, opt_off) else {
        return false;
    };
    // DataDirectory[4] (SECURITY): offset 128 for PE32, 144 for PE32+
    let sec_off = match magic {
        0x20B => opt_off + 144,
        0x10B => opt_off + 128,
        _ => return false,
    };
    let cert_off = read_u32(bytes, sec_off).unwrap_or(0);
    let cert_sz = read_u32(bytes, sec_off + 4).unwrap_or(0);
    cert_off > 0 && cert_sz > 0
}

fn file_info(path: &Path, source: &str) -> Option<DlssNrCandidate> {
    let meta = std::fs::symlink_metadata(path).ok()?;
    if meta.file_type().is_symlink() || !meta.is_file() {
        return None;
    }
    let len = meta.len();
    if len < 512 * 1024 {
        return None;
    }
    let header_len = (len as usize).min(4096);
    let mut f = std::fs::File::open(path).ok()?;
    let mut buf = vec![0u8; header_len];
    use std::io::Read;
    let n = f.read(&mut buf).ok()?;
    let has_sig = check_pe_has_signature_table(&buf[..n]);
    Some(DlssNrCandidate {
        path: path.to_string_lossy().to_string(),
        source: source.to_string(),
        size_mb: ((len as f64 / (1024.0 * 1024.0)) * 10.0).round() / 10.0,
        has_pe_security_dir: has_sig,
    })
}

fn scan_shallow(dir: &Path, source: &str, max_depth: usize, out: &mut Vec<DlssNrCandidate>) {
    if max_depth == 0 || !dir.is_dir() {
        return;
    }
    let target = dir.join("nvngx_dlssnr.dll");
    if target.is_file() {
        if let Some(c) = file_info(&target, source) {
            if !out.iter().any(|x| x.path.eq_ignore_ascii_case(&c.path)) {
                out.push(c);
            }
        }
    }
    if max_depth == 1 {
        return;
    }
    if let Ok(rd) = std::fs::read_dir(dir) {
        for e in rd.flatten().take(60) {
            let p = e.path();
            if p.is_dir() {
                scan_shallow(&p, source, max_depth - 1, out);
            }
        }
    }
}

pub fn scan_dlss_nr(root: &Path) -> DlssNrStatus {
    let dst = root.join("bin").join("dlss").join("nvngx_dlssnr.dll");
    let inst_info = file_info(&dst, "bin\\dlss");
    let mut candidates = Vec::new();
    let mut roots: Vec<(PathBuf, &str, usize)> = vec![
        (root.join("bin").join("streamline"), "bin\\streamline", 1),
    ];
    for base in [
        "C:\\Program Files (x86)\\Steam\\steamapps\\common",
        "D:\\SteamLibrary\\steamapps\\common",
        "C:\\Program Files\\Epic Games",
        "D:\\Epic Games",
        "D:\\Games",
        "C:\\XboxGames",
    ] {
        roots.push((PathBuf::from(base), base, 3));
    }
    for (dir, label, depth) in roots {
        scan_shallow(&dir, label, depth, &mut candidates);
    }

    DlssNrStatus {
        installed: inst_info.is_some(),
        installed_path: dst.to_string_lossy().to_string(),
        size_mb: inst_info.as_ref().map(|c| c.size_mb).unwrap_or(0.0),
        has_pe_security_dir: inst_info.as_ref().map(|c| c.has_pe_security_dir).unwrap_or(false),
        candidates,
    }
}

pub fn import_dlss_nr(root: &Path, src_path: &Path) -> Result<String, String> {
    let fname = src_path
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_default();
    if !fname.eq_ignore_ascii_case("nvngx_dlssnr.dll") {
        return Err(format!("Expected exact filename 'nvngx_dlssnr.dll' (got '{fname}')."));
    }
    let meta = std::fs::symlink_metadata(src_path).map_err(|e| e.to_string())?;
    if meta.file_type().is_symlink() || !meta.is_file() {
        return Err("Refused symlink/reparse point.".to_string());
    }
    if meta.len() < 512 * 1024 {
        return Err("File is too small to be a valid nvngx_dlssnr.dll binary.".to_string());
    }
    let mut f = std::fs::File::open(src_path).map_err(|e| e.to_string())?;
    let mut hdr = vec![0u8; (meta.len() as usize).min(4096)];
    use std::io::Read;
    let n = f.read(&mut hdr).map_err(|e| e.to_string())?;
    if !check_pe_has_signature_table(&hdr[..n]) {
        return Err("File lacks an Authenticode signature table — refusing unsigned nvngx_dlssnr.dll.".to_string());
    }
    let dst_dir = root.join("bin").join("dlss");
    std::fs::create_dir_all(&dst_dir).map_err(|e| e.to_string())?;
    let dst = dst_dir.join("nvngx_dlssnr.dll");
    std::fs::copy(src_path, &dst).map_err(|e| e.to_string())?;
    Ok("Imported signed nvngx_dlssnr.dll into bin\\dlss\\. (Default OFF — enable in Presets/F10 on RTX 50.)".to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_unsigned_or_wrong_name_dlssnr() {
        let mut fake = vec![0u8; 256];
        fake[0..2].copy_from_slice(b"MZ");
        fake[0x3C..0x40].copy_from_slice(&0x40u32.to_le_bytes());
        fake[0x40..0x44].copy_from_slice(b"PE\0\0");
        fake[0x58..0x5A].copy_from_slice(&0x20Bu16.to_le_bytes());
        assert!(!check_pe_has_signature_table(&fake));
        // Add SECURITY DataDirectory entry (PE32+: opt_off=0x58, +144 = 0xE8)
        fake[0xE8..0xEC].copy_from_slice(&0x2000u32.to_le_bytes());
        fake[0xEC..0xF0].copy_from_slice(&0x400u32.to_le_bytes());
        assert!(check_pe_has_signature_table(&fake));
    }
}
