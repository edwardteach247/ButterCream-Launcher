use serde::Serialize;
use std::io::Read;
use std::path::Path;
use zip::ZipArchive;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct NextReleaseCheck {
    pub current_version: String,
    pub latest_next_tag: String,
    pub stable_latest_tag: String,
    pub update_available: bool,
    pub asset_url: String,
    pub release_url: String,
}

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .user_agent("ButterCream-Launcher-Next/3.0")
        .build()
        .map_err(|e| e.to_string())
}

pub fn cleanup_old_exe() {
    if let Ok(exe) = std::env::current_exe() {
        let old = exe.with_extension("exe.old");
        if old.is_file() {
            let _ = std::fs::remove_file(&old);
        }
    }
}

/// Checks GitHub releases for newest `v3.0.0-*` prerelease AND current stable `latest` tag.
pub async fn check_next_prerelease() -> Result<NextReleaseCheck, String> {
    let cur = env!("CARGO_PKG_VERSION").to_string();
    let c = client()?;
    let rels: serde_json::Value = c
        .get("https://api.github.com/repos/edwardteach247/ButterCream-Launcher/releases?per_page=15")
        .send()
        .await
        .map_err(|e| e.to_string())?
        .json()
        .await
        .map_err(|e| e.to_string())?;

    let mut latest_next_tag = String::new();
    let mut stable_latest_tag = String::new();
    let mut asset_url = String::new();
    let mut release_url = String::new();

    if let Some(arr) = rels.as_array() {
        for r in arr {
            let tag = r.get("tag_name").and_then(|x| x.as_str()).unwrap_or("");
            let is_pre = r.get("prerelease").and_then(|x| x.as_bool()).unwrap_or(false);
            if !is_pre && stable_latest_tag.is_empty() && tag.starts_with('v') {
                stable_latest_tag = tag.to_string();
            }
            if is_pre && tag.starts_with("v3.") && latest_next_tag.is_empty() {
                latest_next_tag = tag.to_string();
                release_url = r
                    .get("html_url")
                    .and_then(|x| x.as_str())
                    .unwrap_or("")
                    .to_string();
                if let Some(assets) = r.get("assets").and_then(|a| a.as_array()) {
                    for a in assets {
                        let name = a.get("name").and_then(|n| n.as_str()).unwrap_or("");
                        let dl = a
                            .get("browser_download_url")
                            .and_then(|u| u.as_str())
                            .unwrap_or("");
                        if name.to_ascii_lowercase().ends_with("-win64-preview.zip")
                            && dl.starts_with("https://")
                        {
                            asset_url = dl.to_string();
                        }
                    }
                }
            }
        }
    }

    let cur_tag = format!("v{cur}");
    Ok(NextReleaseCheck {
        current_version: cur,
        update_available: !latest_next_tag.is_empty()
            && latest_next_tag != cur_tag
            && !asset_url.is_empty(),
        latest_next_tag,
        stable_latest_tag,
        asset_url,
        release_url,
    })
}

/// Atomic script-free self-update swap on Windows (downloads zip, extracts new EXE, renames current `.exe` -> `.exe.old`).
pub async fn apply_next_self_update(root: &Path, asset_url: &str) -> Result<String, String> {
    if !asset_url.starts_with("https://") {
        return Err("Refusing non-HTTPS update URL.".to_string());
    }
    let c = client()?;
    let bytes = c
        .get(asset_url)
        .send()
        .await
        .map_err(|e| e.to_string())?
        .bytes()
        .await
        .map_err(|e| e.to_string())?;
    let mut za = ZipArchive::new(std::io::Cursor::new(bytes.to_vec())).map_err(|e| e.to_string())?;
    let mut new_exe_bytes = None;
    for i in 0..za.len() {
        let mut ent = za.by_index(i).map_err(|e| e.to_string())?;
        if ent.name().to_ascii_lowercase().ends_with(".exe") {
            let mut b = Vec::new();
            ent.read_to_end(&mut b).map_err(|e| e.to_string())?;
            if b.len() > 500_000 && &b[0..2] == b"MZ" {
                new_exe_bytes = Some(b);
                break;
            }
        }
    }
    let new_bytes = new_exe_bytes.ok_or_else(|| "Update zip missing valid .exe.".to_string())?;
    let cur_exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let staged = root.join("tmp").join("ButterCream-Launcher-Next.new.exe");
    if let Some(p) = staged.parent() {
        std::fs::create_dir_all(p).map_err(|e| e.to_string())?;
    }
    std::fs::write(&staged, &new_bytes).map_err(|e| e.to_string())?;
    let old_exe = cur_exe.with_extension("exe.old");
    let _ = std::fs::remove_file(&old_exe);
    std::fs::rename(&cur_exe, &old_exe).map_err(|e| format!("Could not move running EXE aside: {e}"))?;
    if let Err(e) = std::fs::rename(&staged, &cur_exe) {
        if let Err(ce) = std::fs::copy(&staged, &cur_exe) {
            let _ = std::fs::rename(&old_exe, &cur_exe);
            return Err(format!("Failed placing new EXE (rolled back): {e} / {ce}"));
        }
        let _ = std::fs::remove_file(&staged);
    }
    Ok("Update installed atomically — close and reopen ButterCream Launcher Next!".to_string())
}
