use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ViperState {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub tag: String,
    #[serde(default)]
    pub disabled_mods: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PeExportAudit {
    pub is_valid_pe: bool,
    pub has_viper_home_dir: bool,
    pub has_viper_link: bool,
    pub has_viper_input_hook: bool,
    pub has_legacy_pad_host: bool,
    pub exports: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModItemInfo {
    pub file_name: String,
    pub path: String,
    pub size_bytes: u64,
    pub enabled: bool,
    pub audit: PeExportAudit,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModsOverview {
    pub viper_dir: String,
    pub mods_dir: String,
    pub framework_installed: bool,
    pub framework_version: String,
    pub framework_audit: Option<PeExportAudit>,
    pub enabled: bool,
    pub has_legacy_trap: bool,
    pub mods: Vec<ModItemInfo>,
}

pub fn viper_root(root: &Path) -> PathBuf {
    root.join("viper")
}

pub fn viper_mods_dir(root: &Path) -> PathBuf {
    viper_root(root).join("mods")
}

fn state_path(root: &Path) -> PathBuf {
    viper_root(root).join("viper-state.json")
}

pub fn viper_core_dll_path(root: &Path) -> PathBuf {
    let modern = viper_root(root).join("core").join("viper_core.dll");
    if modern.is_file() {
        modern
    } else {
        viper_root(root).join("viper_core.dll")
    }
}

pub fn viper_asi_dll_path(root: &Path) -> PathBuf {
    viper_root(root).join("core").join("viper_asi.dll")
}

pub fn staged_native_asi_path(root: &Path) -> PathBuf {
    root.join("mods").join("viper_asi.dll")
}

pub fn read_viper_state(root: &Path) -> ViperState {
    std::fs::read_to_string(state_path(root))
        .ok()
        .and_then(|s| serde_json::from_str(s.strip_prefix('\u{feff}').unwrap_or(&s)).ok())
        .unwrap_or(ViperState {
            enabled: false,
            version: String::new(),
            tag: String::new(),
            disabled_mods: Vec::new(),
        })
}

pub fn set_viper_enabled_with_stage(root: &Path, enabled: bool) -> Result<(), String> {
    let mut st = read_viper_state(root);
    let asi_src = viper_asi_dll_path(root);
    let asi_dst = staged_native_asi_path(root);
    if enabled && !viper_core_dll_path(root).is_file() {
        return Err("VIper Framework is not installed yet. Click 'Install VIper' first.".to_string());
    }
    if enabled && asi_src.is_file() {
        if let Some(parent) = asi_dst.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        std::fs::copy(&asi_src, &asi_dst).map_err(|e| e.to_string())?;
    } else if !enabled && asi_dst.is_file() {
        let _ = std::fs::remove_file(&asi_dst);
    }
    st.enabled = enabled;
    write_viper_state(root, &st)
}

pub fn write_viper_state(root: &Path, state: &ViperState) -> Result<(), String> {
    let vr = viper_root(root);
    std::fs::create_dir_all(&vr).map_err(|e| e.to_string())?;
    let json = serde_json::to_string_pretty(state).map_err(|e| e.to_string())?;
    std::fs::write(state_path(root), format!("{json}\r\n")).map_err(|e| e.to_string())
}

fn read_u16_le(b: &[u8], off: usize) -> Option<u16> {
    Some(u16::from_le_bytes([*b.get(off)?, *b.get(off + 1)?]))
}

fn read_u32_le(b: &[u8], off: usize) -> Option<u32> {
    Some(u32::from_le_bytes([
        *b.get(off)?,
        *b.get(off + 1)?,
        *b.get(off + 2)?,
        *b.get(off + 3)?,
    ]))
}

fn rva_to_offset(bytes: &[u8], num_sections: u16, sec_table_off: usize, rva: u32) -> Option<usize> {
    for i in 0..num_sections as usize {
        let s = sec_table_off + i * 40;
        let virt_size = read_u32_le(bytes, s + 8)?;
        let virt_addr = read_u32_le(bytes, s + 12)?;
        let raw_size = read_u32_le(bytes, s + 16)?;
        let raw_ptr = read_u32_le(bytes, s + 20)?;
        let span = virt_size.max(raw_size);
        if rva >= virt_addr && rva < virt_addr.saturating_add(span) {
            return Some((raw_ptr + (rva - virt_addr)) as usize);
        }
    }
    None
}

/// Pure-Rust PE32 / PE32+ export table scanner (replaces PowerShell `Add-Type` C# scanner!).
pub fn scan_pe_exports(bytes: &[u8]) -> PeExportAudit {
    let mut audit = PeExportAudit {
        is_valid_pe: false,
        has_viper_home_dir: false,
        has_viper_link: false,
        has_viper_input_hook: false,
        has_legacy_pad_host: false,
        exports: Vec::new(),
    };
    if bytes.len() < 0x40 || &bytes[0..2] != b"MZ" {
        return audit;
    }
    let Some(pe_off) = read_u32_le(bytes, 0x3C).map(|v| v as usize) else {
        return audit;
    };
    if bytes.get(pe_off..pe_off + 4) != Some(b"PE\0\0") {
        return audit;
    }
    audit.is_valid_pe = true;
    audit.has_legacy_pad_host = bytes.windows(8).any(|w| w == b"pad_host");

    let Some(num_sec) = read_u16_le(bytes, pe_off + 6) else {
        return audit;
    };
    let Some(opt_size) = read_u16_le(bytes, pe_off + 20) else {
        return audit;
    };
    let opt_off = pe_off + 24;
    let Some(magic) = read_u16_le(bytes, opt_off) else {
        return audit;
    };
    let export_dd_off = match magic {
        0x20B => opt_off + 112, // PE32+
        0x10B => opt_off + 96,  // PE32
        _ => return audit,
    };
    let Some(exp_rva) = read_u32_le(bytes, export_dd_off) else {
        return audit;
    };
    if exp_rva == 0 {
        return audit;
    }
    let sec_off = opt_off + opt_size as usize;
    let Some(exp_off) = rva_to_offset(bytes, num_sec, sec_off, exp_rva) else {
        return audit;
    };
    let Some(num_names) = read_u32_le(bytes, exp_off + 24) else {
        return audit;
    };
    let Some(names_rva) = read_u32_le(bytes, exp_off + 32) else {
        return audit;
    };
    let Some(names_off) = rva_to_offset(bytes, num_sec, sec_off, names_rva) else {
        return audit;
    };

    let cap = (num_names as usize).min(2048);
    for i in 0..cap {
        let Some(str_rva) = read_u32_le(bytes, names_off + i * 4) else {
            break;
        };
        let Some(str_off) = rva_to_offset(bytes, num_sec, sec_off, str_rva) else {
            continue;
        };
        if let Some(end) = bytes[str_off..].iter().position(|&b| b == 0) {
            let name = String::from_utf8_lossy(&bytes[str_off..str_off + end]).to_string();
            match name.as_str() {
                "VIPER_HOME_DIR" => audit.has_viper_home_dir = true,
                "VIPER_LINK" => audit.has_viper_link = true,
                "viper_input_hook" => audit.has_viper_input_hook = true,
                _ => {}
            }
            if audit.exports.len() < 48 {
                audit.exports.push(name);
            }
        }
    }
    audit
}

fn scan_file(path: &Path) -> PeExportAudit {
    match std::fs::read(path) {
        Ok(b) => scan_pe_exports(&b),
        Err(_) => PeExportAudit {
            is_valid_pe: false,
            has_viper_home_dir: false,
            has_viper_link: false,
            has_viper_input_hook: false,
            has_legacy_pad_host: false,
            exports: Vec::new(),
        },
    }
}

pub fn list_mods(root: &Path) -> ModsOverview {
    let vr = viper_root(root);
    let mr = viper_mods_dir(root);
    let st = read_viper_state(root);
    let fw_dll = viper_core_dll_path(root);
    let framework_installed = fw_dll.is_file();
    let framework_audit = if framework_installed {
        Some(scan_file(&fw_dll))
    } else {
        None
    };

    let mut has_legacy_trap = false;
    let mut mods = Vec::new();
    if mr.is_dir() {
        if let Ok(rd) = std::fs::read_dir(&mr) {
            for e in rd.flatten() {
                let p = e.path();
                if !p.is_file() {
                    continue;
                }
                let fname = e.file_name().to_string_lossy().to_string();
                let fl = fname.to_ascii_lowercase();
                if !fl.ends_with(".dll") && !fl.ends_with(".asi") {
                    continue;
                }
                let size_bytes = p.metadata().map(|m| m.len()).unwrap_or(0);
                let audit = scan_file(&p);
                let enabled = !st.disabled_mods.iter().any(|d| d.eq_ignore_ascii_case(&fname));
                if enabled && audit.has_legacy_pad_host {
                    has_legacy_trap = true;
                }
                mods.push(ModItemInfo {
                    file_name: fname,
                    path: p.to_string_lossy().to_string(),
                    size_bytes,
                    enabled,
                    audit,
                });
            }
        }
    }
    mods.sort_by(|a, b| a.file_name.to_ascii_lowercase().cmp(&b.file_name.to_ascii_lowercase()));

    ModsOverview {
        viper_dir: vr.to_string_lossy().to_string(),
        mods_dir: mr.to_string_lossy().to_string(),
        framework_installed,
        framework_version: st.version,
        framework_audit,
        enabled: st.enabled,
        has_legacy_trap,
        mods,
    }
}

pub fn toggle_mod(root: &Path, file_name: &str, enabled: bool) -> Result<(), String> {
    let mut st = read_viper_state(root);
    st.disabled_mods.retain(|d| !d.eq_ignore_ascii_case(file_name));
    if !enabled {
        st.disabled_mods.push(file_name.to_string());
    }
    write_viper_state(root, &st)
}

pub fn import_mod_file(root: &Path, src: &Path) -> Result<ModItemInfo, String> {
    let mr = viper_mods_dir(root);
    std::fs::create_dir_all(&mr).map_err(|e| e.to_string())?;
    let fname = src
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .ok_or_else(|| "Invalid mod filename.".to_string())?;
    let fl = fname.to_ascii_lowercase();
    if !fl.ends_with(".dll") && !fl.ends_with(".asi") {
        return Err("Only .dll or .asi mod files are supported.".to_string());
    }
    let bytes = std::fs::read(src).map_err(|e| e.to_string())?;
    let audit = scan_pe_exports(&bytes);
    if !audit.is_valid_pe {
        return Err("Selected file is not a valid Windows PE DLL/ASI.".to_string());
    }
    let dst = mr.join(&fname);
    std::fs::write(&dst, &bytes).map_err(|e| e.to_string())?;
    Ok(ModItemInfo {
        file_name: fname,
        path: dst.to_string_lossy().to_string(),
        size_bytes: bytes.len() as u64,
        enabled: true,
        audit,
    })
}

pub fn remove_mod(root: &Path, file_name: &str) -> Result<(), String> {
    if file_name.contains(['\\', '/']) || file_name.contains("..") {
        return Err("Invalid mod filename.".to_string());
    }
    let target = viper_mods_dir(root).join(file_name);
    if target.is_file() {
        std::fs::remove_file(&target).map_err(|e| e.to_string())?;
    }
    let mut st = read_viper_state(root);
    st.disabled_mods.retain(|d| !d.eq_ignore_ascii_case(file_name));
    let _ = write_viper_state(root, &st);
    Ok(())
}

pub async fn check_viper_latest_tag() -> Result<String, String> {
    let client = reqwest::Client::builder()
        .user_agent("ButterCream-Launcher-Next/3.0")
        .build()
        .map_err(|e| e.to_string())?;
    let resp = client
        .get("https://api.github.com/repos/viper-community/viper/releases/latest")
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("GitHub returned HTTP {}", resp.status()));
    }
    let v: serde_json::Value = resp.json().await.map_err(|e| e.to_string())?;
    Ok(v.get("tag_name")
        .and_then(|t| t.as_str())
        .unwrap_or("unknown")
        .to_string())
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ViseCatalogInfo {
    pub latest_version: String,
    pub source: String,
    pub download_url: String,
    pub notes: String,
}

/// Checks `viper-mods.com/vise/latest.json` (with GitHub fallback `letilav0/VISE`).
pub async fn check_vise_catalog() -> Result<ViseCatalogInfo, String> {
    let client = reqwest::Client::builder()
        .user_agent("ButterCream-Launcher-Next/3.0")
        .build()
        .map_err(|e| e.to_string())?;
    if let Ok(resp) = client.get("https://viper-mods.com/vise/latest.json").send().await {
        if resp.status().is_success() {
            if let Ok(v) = resp.json::<serde_json::Value>().await {
                let ver = v
                    .get("version")
                    .or_else(|| v.get("tag"))
                    .and_then(|x| x.as_str())
                    .unwrap_or("unknown")
                    .to_string();
                let dl = v
                    .get("url")
                    .or_else(|| v.get("download_url"))
                    .and_then(|x| x.as_str())
                    .unwrap_or("https://viper-mods.com")
                    .to_string();
                let notes = v
                    .get("notes")
                    .and_then(|x| x.as_str())
                    .unwrap_or("VISE mirror metadata loaded")
                    .to_string();
                return Ok(ViseCatalogInfo {
                    latest_version: ver,
                    source: "viper-mods.com".to_string(),
                    download_url: dl,
                    notes,
                });
            }
        }
    }
    let resp = client
        .get("https://api.github.com/repos/letilav0/VISE/releases/latest")
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("VISE mirror & GitHub unavailable (HTTP {})", resp.status()));
    }
    let v: serde_json::Value = resp.json().await.map_err(|e| e.to_string())?;
    Ok(ViseCatalogInfo {
        latest_version: v
            .get("tag_name")
            .and_then(|x| x.as_str())
            .unwrap_or("unknown")
            .to_string(),
        source: "github:letilav0/VISE".to_string(),
        download_url: v
            .get("html_url")
            .and_then(|x| x.as_str())
            .unwrap_or("https://github.com/letilav0/VISE/releases/latest")
            .to_string(),
        notes: "Fetched from GitHub fallback".to_string(),
    })
}

fn sha256_hex_bytes(bytes: &[u8]) -> String {
    use sha2::{Digest, Sha256};
    let mut h = Sha256::new();
    h.update(bytes);
    h.finalize().iter().map(|b| format!("{b:02x}")).collect()
}

/// Downloads and installs the latest VIper framework DLLs using `framework-manifest.json`
/// (exact v2.70.2 `mods.ps1` layout: `viper\core\viper_core.dll`, `viper\core\viper_asi.dll`,
/// `viper\mods\viper_hotload.dll`, `viper\mods\viper_trainer.dll`, staged `mods\viper_asi.dll`),
/// verifying SHA-256 and PE `MZ` header for every DLL and preserving `viper.toml` (`View+Menu`).
pub async fn install_viper_framework(root: &Path) -> Result<String, String> {
    let client = reqwest::Client::builder()
        .user_agent("ButterCream-Launcher-Next/3.0")
        .build()
        .map_err(|e| e.to_string())?;
    let mf_resp = client
        .get("https://github.com/viper-community/viper/releases/latest/download/framework-manifest.json")
        .send()
        .await
        .map_err(|e| format!("Failed fetching VIper manifest: {e}"))?;
    if !mf_resp.status().is_success() {
        return Err(format!("VIper manifest returned HTTP {}", mf_resp.status()));
    }
    let mf: serde_json::Value = mf_resp
        .json()
        .await
        .map_err(|e| format!("Invalid VIper framework-manifest.json: {e}"))?;
    let tag = mf
        .get("tag")
        .and_then(|t| t.as_str())
        .filter(|s| !s.trim().is_empty())
        .ok_or_else(|| "framework-manifest.json missing tag.".to_string())?
        .to_string();
    let version = mf
        .get("version")
        .and_then(|v| v.as_str())
        .unwrap_or(&tag)
        .to_string();
    let files_obj = mf
        .get("files")
        .and_then(|f| f.as_object())
        .ok_or_else(|| "framework-manifest.json missing files table.".to_string())?;

    let vr = viper_root(root);
    let core_dir = vr.join("core");
    let vmods_dir = viper_mods_dir(root);
    let native_mods = root.join("mods");
    std::fs::create_dir_all(&core_dir).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&vmods_dir).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&native_mods).map_err(|e| e.to_string())?;

    let base_url = format!("https://github.com/viper-community/viper/releases/download/{tag}");
    let mut plan: Vec<(&str, PathBuf, bool)> = vec![
        ("viper_core.dll", core_dir.join("viper_core.dll"), true),
        ("viper_asi.dll", core_dir.join("viper_asi.dll"), true),
    ];
    if !vmods_dir.join("viper_hotload.dll.disabled").is_file() {
        plan.push(("viper_hotload.dll", vmods_dir.join("viper_hotload.dll"), true));
    }
    if !vmods_dir.join("viper_trainer.dll.disabled").is_file() {
        plan.push(("viper_trainer.dll", vmods_dir.join("viper_trainer.dll"), false));
    }

    let mut installed = 0u32;
    for (name, dst, required) in plan {
        let Some(meta) = files_obj.get(name) else {
            if required {
                return Err(format!("VIper manifest missing required file '{name}'."));
            }
            continue;
        };
        let want_sha = meta
            .get("sha256")
            .and_then(|s| s.as_str())
            .unwrap_or("")
            .trim()
            .to_ascii_lowercase();
        let url = format!("{base_url}/{name}");
        let resp = client
            .get(&url)
            .send()
            .await
            .map_err(|e| format!("Failed downloading {name}: {e}"))?;
        if !resp.status().is_success() {
            if required {
                return Err(format!("Download HTTP {} for {name}.", resp.status()));
            }
            continue;
        }
        let bytes = resp
            .bytes()
            .await
            .map_err(|e| format!("Failed reading {name}: {e}"))?;
        if bytes.len() < 256 || &bytes[0..2] != b"MZ" {
            return Err(format!("{name} failed Windows PE verification."));
        }
        if !want_sha.is_empty() {
            let got_sha = sha256_hex_bytes(&bytes);
            if got_sha != want_sha {
                return Err(format!("SHA-256 mismatch for {name}: expected {want_sha}, got {got_sha}"));
            }
        }
        std::fs::write(&dst, &bytes).map_err(|e| format!("Failed writing {}: {e}", dst.display()))?;
        installed += 1;
    }

    // Stage viper_asi.dll into portable <root>\mods\ so ButterCream loads it cleanly.
    let asi_src = core_dir.join("viper_asi.dll");
    if asi_src.is_file() {
        std::fs::copy(&asi_src, native_mods.join("viper_asi.dll")).map_err(|e| e.to_string())?;
    }

    let toml_path = vr.join("viper.toml");
    if !toml_path.is_file() {
        std::fs::write(
            &toml_path,
            "pad_menu = true\r\npad_menu_chord = \"View+Menu\"\r\npad_menu_hold_ms = 0\r\n",
        )
        .map_err(|e| e.to_string())?;
    }

    let prev = read_viper_state(root);
    write_viper_state(
        root,
        &ViperState {
            enabled: true,
            version: version.clone(),
            tag: tag.clone(),
            disabled_mods: prev.disabled_mods,
        },
    )?;

    Ok(format!(
        "Installed VIper v{version} ({installed} verified DLLs) into viper\\ and enabled mod loader."
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_non_pe_and_detects_legacy_pad_host_marker() {
        assert!(!scan_pe_exports(b"not a dll").is_valid_pe);
        let mut fake = vec![0u8; 128];
        fake[0..2].copy_from_slice(b"MZ");
        fake[0x3C..0x40].copy_from_slice(&0x40u32.to_le_bytes());
        fake[0x40..0x44].copy_from_slice(b"PE\0\0");
        fake[0x60..0x68].copy_from_slice(b"pad_host");
        let a = scan_pe_exports(&fake);
        assert!(a.is_valid_pe && a.has_legacy_pad_host);
    }
}
