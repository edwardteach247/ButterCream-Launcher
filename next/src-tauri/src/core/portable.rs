use crate::core::themes::resolve_theme_id;
use serde::Serialize;
use serde_json::Value;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LauncherPrefsSummary {
    pub found: bool,
    pub prefs_path: String,
    pub overlay_theme: String,
    pub preset: String,
    pub pipeline_mode: String,
    pub game_dir: String,
    pub saves_dir: String,
    pub cache_dir: String,
    pub ignored_install_folder_warn_path: String,
    pub show_prereleases: bool,
    pub custom_build_enabled: bool,
    pub custom_build_dir: String,
}

/// Resolves relative paths against `root_dir` identically to v2.70.0 (`Resolve-BcPortablePath`).
pub fn resolve_portable_path(raw: &str, root_dir: &Path) -> String {
    let trimmed = raw.trim().trim_matches('"');
    if trimmed.is_empty() {
        return String::new();
    }
    let p = Path::new(trimmed);
    if p.is_absolute() {
        return trimmed.to_string();
    }
    let joined: PathBuf = root_dir.join(p);
    std::fs::canonicalize(&joined)
        .map(|c| {
            let s = c.to_string_lossy().to_string();
            s.strip_prefix("\\\\?\\").unwrap_or(&s).to_string()
        })
        .unwrap_or_else(|_| joined.to_string_lossy().to_string())
}

/// Read-only loader for v2.70.x `launcher-prefs.json` + `game-dir.txt`.
/// Phase 1 never writes back so side-by-side preview cannot clobber v2.70.x state.
pub fn load_prefs_readonly(root_dir: &Path) -> LauncherPrefsSummary {
    let prefs_path = root_dir.join("launcher-prefs.json");
    let game_dir_file = root_dir.join("game-dir.txt");

    let mut summary = LauncherPrefsSummary {
        found: false,
        prefs_path: prefs_path.to_string_lossy().to_string(),
        overlay_theme: "buttercream".to_string(),
        preset: String::new(),
        pipeline_mode: "precompile".to_string(),
        game_dir: String::new(),
        saves_dir: String::new(),
        cache_dir: String::new(),
        ignored_install_folder_warn_path: String::new(),
        show_prereleases: false,
        custom_build_enabled: false,
        custom_build_dir: String::new(),
    };

    if let Ok(gd_text) = std::fs::read_to_string(&game_dir_file) {
        if let Some(first_line) = gd_text.lines().next() {
            summary.game_dir = resolve_portable_path(first_line, root_dir);
        }
    }
    if summary.game_dir.is_empty() {
        for cand in [root_dir.join("game"), root_dir.to_path_buf()] {
            if cand.join("game_scarlett_master.exe").is_file() {
                summary.game_dir = cand.to_string_lossy().to_string();
                break;
            }
        }
    }

    if let Ok(raw) = std::fs::read_to_string(&prefs_path) {
        let cleaned = raw.strip_prefix('\u{feff}').unwrap_or(&raw);
        if let Ok(val) = serde_json::from_str::<Value>(cleaned) {
            summary.found = true;
            if let Some(t) = val.get("overlayTheme").and_then(|v| v.as_str()) {
                summary.overlay_theme = resolve_theme_id(t).to_string();
            }
            if let Some(p) = val.get("preset").and_then(|v| v.as_str()) {
                summary.preset = p.trim().to_ascii_lowercase();
            }
            if let Some(pm) = val.get("pipelineMode").and_then(|v| v.as_str()) {
                summary.pipeline_mode = pm.trim().to_ascii_lowercase();
            }
            if let Some(sd) = val.get("savesDir").and_then(|v| v.as_str()) {
                summary.saves_dir = resolve_portable_path(sd, root_dir);
            }
            if let Some(cd) = val.get("cacheDir").and_then(|v| v.as_str()) {
                summary.cache_dir = resolve_portable_path(cd, root_dir);
            }
            if let Some(ig) = val
                .get("ignoredInstallFolderWarnPath")
                .and_then(|v| v.as_str())
            {
                summary.ignored_install_folder_warn_path = ig.trim().to_string();
            }
            if let Some(sp) = val.get("showPrereleases").and_then(|v| v.as_bool()) {
                summary.show_prereleases = sp;
            }
            if let Some(cbe) = val.get("customBuildEnabled").and_then(|v| v.as_bool()) {
                summary.custom_build_enabled = cbe;
            }
            if let Some(cbd) = val.get("customBuildDir").and_then(|v| v.as_str()) {
                summary.custom_build_dir = cbd.trim().trim_matches('"').to_string();
            }
        }
    }

    summary
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_relative_and_missing_prefs_cleanly() {
        let tmp = std::env::temp_dir().join(format!("bc-next-port-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&tmp).unwrap();
        std::fs::write(tmp.join("game-dir.txt"), "..\\GTAVI\r\n").unwrap();
        std::fs::write(
            tmp.join("launcher-prefs.json"),
            "\u{feff}{\"overlayTheme\":\"vice-city\",\"preset\":\"balanced\",\"savesDir\":\"saves\"}",
        )
        .unwrap();

        let s = load_prefs_readonly(&tmp);
        assert!(s.found);
        assert_eq!(s.overlay_theme, "vice_city");
        assert_eq!(s.preset, "balanced");
        assert!(s.game_dir.contains("GTAVI"), "got {}", s.game_dir);
        assert!(s.saves_dir.ends_with("saves"), "got {}", s.saves_dir);

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
