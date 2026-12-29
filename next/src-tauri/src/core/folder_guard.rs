use serde::Serialize;
use std::collections::HashMap;
use std::path::Path;

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct FolderIssue {
    pub code: String,
    pub severity: String, // "block" | "warn"
    pub title: String,
    pub path: String,
    pub message: String,
}

fn norm_clean(path: &str) -> String {
    let trimmed = path.trim().trim_end_matches(['\\', '/']);
    trimmed.replace('/', "\\")
}

fn is_under(candidate: &str, base: &str) -> bool {
    let b = norm_clean(base);
    if b.is_empty() {
        return false;
    }
    let c_low = candidate.to_ascii_lowercase();
    let b_low = b.to_ascii_lowercase();
    c_low == b_low || c_low.starts_with(&(b_low + "\\"))
}

fn is_cloud_segment(seg: &str) -> bool {
    let l = seg.to_ascii_lowercase();
    l == "onedrive"
        || l.starts_with("onedrive -")
        || matches!(
            l.as_str(),
            "dropbox"
                | "google drive"
                | "my drive"
                | "iclouddrive"
                | "icloud drive"
                | "nextcloud"
                | "owncloud"
                | "pcloud"
                | "megasync"
                | "box sync"
        )
}

fn is_drive_root(full: &str) -> bool {
    let b = full.as_bytes();
    (b.len() == 2 && b[0].is_ascii_alphabetic() && b[1] == b':') || full.len() < 4
}

/// Pure parity port of `launcher.ps1::Get-LauncherInstallFolderIssue`.
pub fn check_portable_folder_with_env(
    folder: &str,
    env_map: &HashMap<String, String>,
    skip_write_probe: bool,
) -> Option<FolderIssue> {
    let full = norm_clean(folder);
    if full.is_empty() {
        return None;
    }
    let get_ev = |name: &str| -> String { env_map.get(name).cloned().unwrap_or_default() };

    if is_drive_root(&full) {
        let drive = &full[..full.len().min(2)];
        return Some(FolderIssue {
            code: "drive_root".to_string(),
            severity: "block".to_string(),
            title: "Drive Root Folder Blocked".to_string(),
            path: full.clone(),
            message: format!(
                "ButterCream Launcher should not run directly from a drive root ({full}). Move it into a dedicated subfolder such as {drive}\\Games\\ButterCream Launcher\\."
            ),
        });
    }

    let sys_root = get_ev("SystemRoot");
    if is_under(&full, &sys_root) {
        return Some(FolderIssue {
            code: "windows_system".to_string(),
            severity: "block".to_string(),
            title: "Windows System Folder Blocked".to_string(),
            path: full,
            message: "Cannot run inside Windows system folders. Move to C:\\Games\\ButterCream Launcher\\ or D:\\ButterCream Launcher\\.".to_string(),
        });
    }

    for pf_var in ["ProgramFiles", "ProgramFiles(x86)", "ProgramW6432", "ProgramData"] {
        let pf = get_ev(pf_var);
        if is_under(&full, &pf) {
            return Some(FolderIssue {
                code: "program_files".to_string(),
                severity: "block".to_string(),
                title: "Protected Windows Folder Blocked".to_string(),
                path: full,
                message: format!(
                    "Protected folder '{pf}' is read-only for portable saves, caches, and updates. Move to C:\\Games\\ButterCream Launcher\\ or D:\\ButterCream Launcher\\."
                ),
            });
        }
    }

    for t_var in ["TEMP", "TMP", "__TempPath"] {
        let tr = get_ev(t_var);
        if is_under(&full, &tr) {
            return Some(FolderIssue {
                code: "temp_or_zip".to_string(),
                severity: "block".to_string(),
                title: "Temporary / Zip Preview Folder Blocked".to_string(),
                path: full,
                message: "Extract the full archive to a permanent folder like C:\\Games\\ButterCream Launcher\\ or D:\\ButterCream Launcher\\ instead of running from Temp/zip preview.".to_string(),
            });
        }
    }

    for ce in ["OneDrive", "OneDriveConsumer", "OneDriveCommercial"] {
        let cp = get_ev(ce);
        if is_under(&full, &cp) {
            return Some(FolderIssue {
                code: "cloud_sync".to_string(),
                severity: "warn".to_string(),
                title: "Cloud-Synced Folder Detected (OneDrive)".to_string(),
                path: full,
                message: "Cloud sync can lock saves mid-write and upload gigabytes of shader caches. Recommended: move outside OneDrive.".to_string(),
            });
        }
    }

    for seg in full.split('\\').filter(|s| !s.is_empty()) {
        if is_cloud_segment(seg) {
            let seg = seg.to_string();
            return Some(FolderIssue {
                code: "cloud_sync".to_string(),
                severity: "warn".to_string(),
                title: format!("Cloud-Synced Folder Detected ({seg})"),
                path: full,
                message: format!(
                    "Cloud sync app ({seg}) can lock saves mid-write and upload gigabytes of shader caches. Recommended: move to a local Games folder."
                ),
            });
        }
    }

    let user_prof = get_ev("USERPROFILE");
    if !user_prof.is_empty() {
        let dl = format!("{}\\Downloads", norm_clean(&user_prof));
        if is_under(&full, &dl) {
            return Some(FolderIssue {
                code: "downloads".to_string(),
                severity: "warn".to_string(),
                title: "Downloads Folder Warning".to_string(),
                path: full,
                message: "Storage Sense or clearing Downloads can wipe saves, mods, and caches. Recommended: move to C:\\Games\\ButterCream Launcher\\.".to_string(),
            });
        }
        let desk = format!("{}\\Desktop", norm_clean(&user_prof));
        if is_under(&full, &desk) {
            return Some(FolderIssue {
                code: "desktop".to_string(),
                severity: "warn".to_string(),
                title: "Desktop Folder Warning".to_string(),
                path: full,
                message: "Desktop folders easily clutter or auto-sync to OneDrive. Keep only a shortcut on Desktop and store the launcher in a Games folder.".to_string(),
            });
        }
    }

    if !skip_write_probe && Path::new(&full).is_dir() {
        let probe_path = Path::new(&full).join(format!(".bc-rw-{}", std::process::id()));
        match std::fs::write(&probe_path, b"") {
            Ok(()) => {
                let _ = std::fs::remove_file(&probe_path);
            }
            Err(_) => {
                return Some(FolderIssue {
                    code: "read_only".to_string(),
                    severity: "block".to_string(),
                    title: "Read-Only Launcher Folder Blocked".to_string(),
                    path: full,
                    message: "No write permission for portable saves, mods, caches, and updates. Move to a writable folder like C:\\Games\\ButterCream Launcher\\.".to_string(),
                });
            }
        }
    }

    None
}

pub fn check_portable_folder(folder: &str, ignored_warn_path: &str) -> Option<FolderIssue> {
    let mut env_map = HashMap::new();
    for key in [
        "SystemRoot",
        "ProgramFiles",
        "ProgramFiles(x86)",
        "ProgramW6432",
        "ProgramData",
        "TEMP",
        "TMP",
        "OneDrive",
        "OneDriveConsumer",
        "OneDriveCommercial",
        "USERPROFILE",
    ] {
        if let Ok(val) = std::env::var(key) {
            env_map.insert(key.to_string(), val);
        }
    }
    env_map.insert(
        "__TempPath".to_string(),
        std::env::temp_dir().to_string_lossy().to_string(),
    );

    let issue = check_portable_folder_with_env(folder, &env_map, false)?;
    if issue.severity == "warn"
        && !ignored_warn_path.trim().is_empty()
        && norm_clean(ignored_warn_path).eq_ignore_ascii_case(&norm_clean(folder))
    {
        return None;
    }
    Some(issue)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_env() -> HashMap<String, String> {
        HashMap::from([
            ("SystemRoot".to_string(), "C:\\Windows".to_string()),
            ("ProgramFiles".to_string(), "C:\\Program Files".to_string()),
            ("ProgramData".to_string(), "C:\\ProgramData".to_string()),
            ("TEMP".to_string(), "C:\\Users\\Alice\\AppData\\Local\\Temp".to_string()),
            ("OneDrive".to_string(), "C:\\Users\\Alice\\OneDrive".to_string()),
            ("USERPROFILE".to_string(), "C:\\Users\\Alice".to_string()),
        ])
    }

    #[test]
    fn blocks_unsafe_portable_paths() {
        let env = test_env();
        assert_eq!(check_portable_folder_with_env("C:\\", &env, true).unwrap().code, "drive_root");
        assert_eq!(check_portable_folder_with_env("C:\\Windows\\System32\\BC", &env, true).unwrap().code, "windows_system");
        assert_eq!(check_portable_folder_with_env("C:\\Program Files\\ButterCream", &env, true).unwrap().code, "program_files");
        assert_eq!(check_portable_folder_with_env("C:\\Users\\Alice\\AppData\\Local\\Temp\\zip1", &env, true).unwrap().code, "temp_or_zip");
    }

    #[test]
    fn warns_cloud_downloads_desktop_and_allows_games() {
        let env = test_env();
        assert_eq!(check_portable_folder_with_env("C:\\Users\\Alice\\OneDrive\\BC", &env, true).unwrap().code, "cloud_sync");
        assert_eq!(check_portable_folder_with_env("D:\\Dropbox\\BC", &env, true).unwrap().code, "cloud_sync");
        assert_eq!(check_portable_folder_with_env("C:\\Users\\Alice\\Downloads\\BC", &env, true).unwrap().code, "downloads");
        assert_eq!(check_portable_folder_with_env("C:\\Users\\Alice\\Desktop\\BC", &env, true).unwrap().code, "desktop");
        assert!(check_portable_folder_with_env("D:\\Games\\ButterCream Launcher", &env, true).is_none());
    }
}
