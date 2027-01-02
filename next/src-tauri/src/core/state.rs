use crate::core::portable::resolve_portable_path;
use crate::core::themes::resolve_theme_id;
use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CustomPreset {
    pub id: String,
    pub name: String,
    pub base_preset: String,
    pub overrides: BTreeMap<String, String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerProfile {
    pub id: String,
    pub name: String,
    pub preset: String,
    pub active_custom_preset_id: String,
    pub theme: String,
    pub saves_dir: String,
    #[serde(default)]
    pub custom_build_enabled: bool,
    #[serde(default)]
    pub custom_build_dir: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LauncherNextConfig {
    pub schema_version: u32,
    pub theme: String,
    pub backdrop_mode: String, // "auto" | "mica" | "acrylic" | "frosted" | "lite"
    pub active_preset: String,
    pub active_custom_preset_id: String,
    pub pipeline_mode: String,    // "precompile" | "fast"
    pub precompile_scope: String, // "used" | "all"
    pub perf_overlay: bool,
    pub high_perf_gpu: bool,
    pub game_dir: String,
    pub saves_dir: String,
    pub cache_dir: String,
    pub ignored_folder_warn_path: String,
    pub easy_mode_done: bool,
    pub preset_overrides: BTreeMap<String, BTreeMap<String, String>>,
    pub custom_presets: Vec<CustomPreset>,
    pub profiles: Vec<PlayerProfile>,
    pub active_profile_id: String,
    pub game_repo: String,
    pub fallback_game_repos: Vec<String>,
    #[serde(default)]
    pub show_prereleases: bool,
    #[serde(default)]
    pub run_default_once: bool,
    #[serde(default = "default_true")]
    pub lite_diag_stutter: bool,
    #[serde(default = "default_true")]
    pub lite_diag_gpu_crash: bool,
    #[serde(default = "default_true")]
    pub lite_diag_hang: bool,
    #[serde(default)]
    pub lite_diag_card_times_all: bool,
    #[serde(default)]
    pub lite_diag_heavy_d3d12: bool,
    #[serde(default)]
    pub advanced_mode: bool,
    #[serde(default)]
    pub theme_picked: bool,
    #[serde(default)]
    pub saves_prompt_seen: bool,
    #[serde(default)]
    pub upscaler_prompt_seen: bool,
    #[serde(default)]
    pub custom_build_enabled: bool,
    #[serde(default)]
    pub custom_build_dir: String,
    #[serde(default = "default_ui_scale")]
    pub ui_scale: String, // "auto" | "0.80" | "0.85" | "0.90" | "1.00" | "1.10" | "1.25"
}

fn default_true() -> bool {
    true
}

fn default_ui_scale() -> String {
    "auto".to_string()
}

impl Default for LauncherNextConfig {
    fn default() -> Self {
        Self {
            schema_version: 1,
            theme: "buttercream".to_string(),
            backdrop_mode: "auto".to_string(),
            active_preset: "seriesx".to_string(),
            active_custom_preset_id: String::new(),
            pipeline_mode: "precompile".to_string(),
            precompile_scope: "used".to_string(),
            perf_overlay: true,
            high_perf_gpu: true,
            game_dir: String::new(),
            saves_dir: String::new(),
            cache_dir: String::new(),
            ignored_folder_warn_path: String::new(),
            easy_mode_done: false,
            preset_overrides: BTreeMap::new(),
            custom_presets: Vec::new(),
            profiles: Vec::new(),
            active_profile_id: String::new(),
            game_repo: "edwardteach247/ButterCream".to_string(),
            fallback_game_repos: vec!["https://git.gtahub.st/edwearteach247/ButterCream".to_string()],
            show_prereleases: false,
            run_default_once: false,
            lite_diag_stutter: true,
            lite_diag_gpu_crash: true,
            lite_diag_hang: true,
            lite_diag_card_times_all: false,
            lite_diag_heavy_d3d12: false,
            advanced_mode: false,
            theme_picked: false,
            saves_prompt_seen: false,
            upscaler_prompt_seen: false,
            custom_build_enabled: false,
            custom_build_dir: String::new(),
            ui_scale: default_ui_scale(),
        }
    }
}

pub fn config_file_path(root: &Path) -> PathBuf {
    root.join("launcher-next-config.json")
}

/// Converts a path on the same drive/root into a portable relative path when possible (matching v2.70.0).
pub fn to_portable_path(target: &str, root: &Path) -> String {
    let trimmed = target.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let tp = Path::new(trimmed);
    if !tp.is_absolute() {
        return trimmed.to_string();
    }
    if let (Ok(tc), Ok(rc)) = (std::fs::canonicalize(tp), std::fs::canonicalize(root)) {
        if let Ok(rel) = tc.strip_prefix(&rc) {
            let s = rel.to_string_lossy().to_string();
            return if s.is_empty() { ".".to_string() } else { s };
        }
        // Try simple relative prefix using parent components on same drive prefix.
        let ts = tc.to_string_lossy();
        let rs = rc.to_string_lossy();
        let ts = ts.strip_prefix("\\\\?\\").unwrap_or(&ts);
        let rs = rs.strip_prefix("\\\\?\\").unwrap_or(&rs);
        let t_parts: Vec<&str> = ts.split(['\\', '/']).filter(|s| !s.is_empty()).collect();
        let r_parts: Vec<&str> = rs.split(['\\', '/']).filter(|s| !s.is_empty()).collect();
        if !t_parts.is_empty()
            && !r_parts.is_empty()
            && t_parts[0].eq_ignore_ascii_case(r_parts[0])
        {
            let mut common = 0usize;
            while common < t_parts.len()
                && common < r_parts.len()
                && t_parts[common].eq_ignore_ascii_case(r_parts[common])
            {
                common += 1;
            }
            if common >= 1 {
                let mut parts: Vec<&str> = Vec::new();
                for _ in common..r_parts.len() {
                    parts.push("..");
                }
                parts.extend_from_slice(&t_parts[common..]);
                return parts.join("\\");
            }
        }
    }
    trimmed.to_string()
}

pub fn load_config(root: &Path) -> LauncherNextConfig {
    let path = config_file_path(root);
    let mut cfg = if let Ok(raw) = std::fs::read_to_string(&path) {
        let cleaned = raw.strip_prefix('\u{feff}').unwrap_or(&raw);
        serde_json::from_str::<LauncherNextConfig>(cleaned).unwrap_or_default()
    } else {
        // First boot beside a v2.70.x launcher: seed read-only defaults from launcher-prefs.json + game-dir.txt.
        let mut c = LauncherNextConfig::default();
        let legacy = crate::core::portable::load_prefs_readonly(root);
        if legacy.found {
            c.theme = legacy.overlay_theme;
            if !legacy.preset.is_empty() {
                c.active_preset = legacy.preset;
            }
            c.pipeline_mode = if legacy.pipeline_mode == "fast" {
                "fast".to_string()
            } else {
                "precompile".to_string()
            };
            c.saves_dir = legacy.saves_dir;
            c.cache_dir = legacy.cache_dir;
            c.ignored_folder_warn_path = legacy.ignored_install_folder_warn_path;
            c.show_prereleases = legacy.show_prereleases;
            c.custom_build_enabled = legacy.custom_build_enabled;
            c.custom_build_dir = legacy.custom_build_dir;
        }
        if !legacy.game_dir.is_empty() {
            c.game_dir = legacy.game_dir;
        }
        c
    };

    cfg.theme = resolve_theme_id(&cfg.theme).to_string();
    if !cfg.game_dir.is_empty() {
        cfg.game_dir = resolve_portable_path(&cfg.game_dir, root);
    }
    if !cfg.saves_dir.is_empty() {
        cfg.saves_dir = resolve_portable_path(&cfg.saves_dir, root);
    }
    if !cfg.cache_dir.is_empty() {
        cfg.cache_dir = resolve_portable_path(&cfg.cache_dir, root);
    }
    cfg.custom_build_dir = cfg.custom_build_dir.trim().trim_matches('"').to_string();
    if cfg.ui_scale.trim().is_empty() {
        cfg.ui_scale = default_ui_scale();
    }
    cfg
}

pub fn save_config(root: &Path, cfg: &LauncherNextConfig) -> Result<(), String> {
    let mut to_store = cfg.clone();
    to_store.theme = resolve_theme_id(&to_store.theme).to_string();
    to_store.game_dir = to_portable_path(&to_store.game_dir, root);
    to_store.saves_dir = to_portable_path(&to_store.saves_dir, root);
    to_store.cache_dir = to_portable_path(&to_store.cache_dir, root);
    to_store.custom_build_dir = to_store.custom_build_dir.trim().trim_matches('"').to_string();

    let json = serde_json::to_string_pretty(&to_store)
        .map_err(|e| format!("Failed serializing config: {e}"))?;
    let path = config_file_path(root);
    let tmp = path.with_extension("json.tmp");
    std::fs::write(&tmp, format!("{json}\r\n"))
        .map_err(|e| format!("Failed writing {}: {e}", tmp.display()))?;
    std::fs::rename(&tmp, &path).or_else(|_| {
        let res = std::fs::copy(&tmp, &path);
        let _ = std::fs::remove_file(&tmp);
        res.map(|_| ()).map_err(|e| format!("Failed saving {}: {e}", path.display()))
    })?;

    if !to_store.game_dir.is_empty() {
        let _ = std::fs::write(root.join("game-dir.txt"), format!("{}\r\n", to_store.game_dir));
    }
    Ok(())
}

/// Encodes a BC1 compact profile code (`BC1:<base64url>` compatible 1:1 with `launcher.ps1`).
pub fn encode_bc1(cfg: &LauncherNextConfig) -> String {
    let kv = format!(
        "p={};pm={};th={};ov={}",
        cfg.active_preset.trim().to_ascii_lowercase(),
        cfg.pipeline_mode.trim().to_ascii_lowercase(),
        resolve_theme_id(&cfg.theme),
        if cfg.perf_overlay { "1" } else { "0" }
    );
    format!("BC1:{}", URL_SAFE_NO_PAD.encode(kv.as_bytes()))
}

/// Decodes a BC1 compact profile share code safely.
pub fn decode_bc1(raw: &str) -> Result<BTreeMap<String, String>, String> {
    let t = raw.trim();
    let Some(rest) = t.strip_prefix("BC1:").or_else(|| t.strip_prefix("bc1:")) else {
        return Err("Expected BC1:<base64url> format.".to_string());
    };
    let clean = rest.trim().replace('-', "+").replace('_', "/");
    let pad = match clean.len() % 4 {
        2 => "==",
        3 => "=",
        1 => return Err("Malformed BC1 base64 length.".to_string()),
        _ => "",
    };
    let bytes = STANDARD
        .decode(format!("{clean}{pad}"))
        .map_err(|_| "Invalid base64 in BC1 code.".to_string())?;
    let payload = String::from_utf8(bytes).map_err(|_| "Invalid UTF-8 in BC1 code.".to_string())?;
    let mut out = BTreeMap::new();
    for pair in payload.split(';') {
        if let Some((k, v)) = pair.split_once('=') {
            out.insert(k.trim().to_ascii_lowercase(), v.trim().to_string());
        }
    }
    Ok(out)
}

/// Encodes a BC2 share code (compatible 1:1 with `profiles.ps1` `BC2:<base64url>`).
pub fn encode_bc2(name: &str, base_preset: &str, overrides: &BTreeMap<String, String>) -> Result<String, String> {
    let payload = serde_json::json!({
        "name": name.trim(),
        "base": base_preset.trim().to_ascii_lowercase(),
        "ov": overrides,
    });
    let bytes = serde_json::to_vec(&payload).map_err(|e| e.to_string())?;
    Ok(format!("BC2:{}", URL_SAFE_NO_PAD.encode(bytes)))
}

/// Decodes a BC2 share code (or plain JSON preset bundle) safely.
pub fn decode_bc2(raw: &str) -> Result<(String, String, BTreeMap<String, String>), String> {
    let t = raw.trim();
    if t.is_empty() || t.len() > 65_536 {
        return Err("Preset share code is empty or too large.".to_string());
    }
    let json_bytes = if let Some(rest) = t.strip_prefix("BC2:").or_else(|| t.strip_prefix("bc2:")) {
        let clean = rest.trim().replace('-', "+").replace('_', "/");
        let pad = match clean.len() % 4 {
            2 => "==",
            3 => "=",
            1 => return Err("Malformed BC2 base64 length.".to_string()),
            _ => "",
        };
        STANDARD
            .decode(format!("{clean}{pad}"))
            .map_err(|_| "Invalid base64 in BC2 share code.".to_string())?
    } else {
        t.as_bytes().to_vec()
    };

    let val: serde_json::Value =
        serde_json::from_slice(&json_bytes).map_err(|e| format!("Invalid preset JSON: {e}"))?;
    let name = val
        .get("name")
        .and_then(|v| v.as_str())
        .unwrap_or("Imported Preset")
        .trim()
        .to_string();
    let base = val
        .get("base")
        .or_else(|| val.get("basePreset"))
        .and_then(|v| v.as_str())
        .unwrap_or("seriesx")
        .trim()
        .to_ascii_lowercase();
    let mut ov = BTreeMap::new();
    if let Some(obj) = val
        .get("ov")
        .or_else(|| val.get("overrides"))
        .and_then(|v| v.as_object())
    {
        for (k, v) in obj {
            let s = if let Some(sv) = v.as_str() {
                sv.to_string()
            } else {
                v.to_string()
            };
            ov.insert(k.trim().to_ascii_lowercase(), s);
        }
    }
    Ok((name, base, ov))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bc2_roundtrip_matches_v270_format() {
        let mut ov = BTreeMap::new();
        ov.insert("upscaler_mode".to_string(), "quality".to_string());
        ov.insert("draw_scale".to_string(), "85%".to_string());
        let code = encode_bc2("My Vice", "balanced", &ov).unwrap();
        assert!(code.starts_with("BC2:"));
        let (name, base, got) = decode_bc2(&code).unwrap();
        assert_eq!(name, "My Vice");
        assert_eq!(base, "balanced");
        assert_eq!(got["upscaler_mode"], "quality");
        assert_eq!(got["draw_scale"], "85%");
    }

    #[test]
    fn bc1_roundtrip_matches_v270_format() {
        let cfg = LauncherNextConfig::default();
        let code = encode_bc1(&cfg);
        assert!(code.starts_with("BC1:"));
        let decoded = decode_bc1(&code).unwrap();
        assert_eq!(decoded["p"], "seriesx");
        assert_eq!(decoded["th"], "buttercream");
        assert_eq!(decoded["ov"], "1");
    }
}
