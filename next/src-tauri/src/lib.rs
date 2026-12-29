mod core;
mod platform;

use core::folder_guard::{check_portable_folder, FolderIssue};
use core::schema::{load_settings_schema, SettingsSchemaPayload};
use core::vram::{estimate_preset_vram as calc_preset_vram, PresetVramEstimate};
use platform::{BackdropMode, SystemSnapshot};
use std::path::PathBuf;
use tauri::{AppHandle, Manager, WebviewWindow};

const ALLOWED_EXTERNAL_PREFIXES: &[&str] = &[
    "https://github.com/edwardteach247/ButterCream",
    "https://git.gtahub.st/edwearteach247/ButterCream",
    "https://www.bitdefender.com/consumer/support/answer/40683/",
];

#[tauri::command]
fn get_system_snapshot() -> SystemSnapshot {
    platform::detect_system_snapshot()
}

#[tauri::command]
fn get_settings_schema() -> SettingsSchemaPayload {
    let root = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."));
    load_settings_schema(&root)
}

#[tauri::command]
fn estimate_preset_vram(preset_id: String, gpu_vram_mb: u64) -> PresetVramEstimate {
    calc_preset_vram(&preset_id, gpu_vram_mb)
}

#[tauri::command]
fn check_folder_safety(folder_path: String) -> Option<FolderIssue> {
    check_portable_folder(&folder_path, "")
}

#[tauri::command]
fn set_backdrop_mode(window: WebviewWindow, mode: BackdropMode, dark: bool) -> Result<String, String> {
    let applied = platform::apply_window_surface(&window, mode, dark)?;
    Ok(applied.as_str().to_string())
}

#[tauri::command]
fn minimize_window(window: WebviewWindow) -> Result<(), String> {
    window.minimize().map_err(|e| e.to_string())
}

#[tauri::command]
fn toggle_maximize_window(window: WebviewWindow) -> Result<bool, String> {
    let max = window.is_maximized().map_err(|e| e.to_string())?;
    if max {
        window.unmaximize().map_err(|e| e.to_string())?;
        Ok(false)
    } else {
        window.maximize().map_err(|e| e.to_string())?;
        Ok(true)
    }
}

#[tauri::command]
fn close_window(app: AppHandle) {
    app.exit(0);
}

#[tauri::command]
fn open_external_url(url: String) -> Result<(), String> {
    let trimmed = url.trim();
    if !ALLOWED_EXTERNAL_PREFIXES
        .iter()
        .any(|prefix| trimmed.starts_with(prefix))
    {
        return Err("URL is outside the ButterCream allowlist.".to_string());
    }
    platform::open_url_native(trimmed)
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .setup(|app| {
            if let Some(window) = app.get_webview_window("main") {
                let _ = platform::apply_window_surface(&window, BackdropMode::Auto, true);
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_system_snapshot,
            get_settings_schema,
            estimate_preset_vram,
            check_folder_safety,
            set_backdrop_mode,
            minimize_window,
            toggle_maximize_window,
            close_window,
            open_external_url,
        ])
        .run(tauri::generate_context!())
        .expect("error while running ButterCream Launcher Next");
}
