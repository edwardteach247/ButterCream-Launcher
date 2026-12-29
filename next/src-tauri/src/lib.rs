mod platform;

use platform::{BackdropMode, SystemSnapshot};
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
            set_backdrop_mode,
            minimize_window,
            toggle_maximize_window,
            close_window,
            open_external_url,
        ])
        .run(tauri::generate_context!())
        .expect("error while running ButterCream Launcher Next");
}
