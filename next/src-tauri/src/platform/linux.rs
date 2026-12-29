use super::{BackdropMode, GpuAdapterInfo, SystemSnapshot};
use tauri::WebviewWindow;

pub fn detect_system_snapshot() -> SystemSnapshot {
    let portable_root = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_string_lossy().to_string()))
        .unwrap_or_default();

    SystemSnapshot {
        launcher_version: env!("CARGO_PKG_VERSION").to_string(),
        os_family: std::env::consts::OS.to_string(),
        os_label: format!("{} ({})", std::env::consts::OS, std::env::consts::ARCH),
        os_build: 0,
        supports_native_mica: false,
        supports_native_acrylic: false,
        recommended_backdrop: BackdropMode::Frosted,
        gpu: GpuAdapterInfo {
            name: "GPU probe pending Linux backend (Phase 1)".to_string(),
            vendor: "Vulkan/DXVK".to_string(),
            vendor_id: 0,
            dedicated_vram_mb: 0,
            shared_vram_mb: 0,
            dx12_tier_note: "Linux preview stub".to_string(),
        },
        all_gpus: Vec::new(),
        recommended_preset: "seriess".to_string(),
        portable_root,
    }
}

pub fn apply_window_surface(
    _window: &WebviewWindow,
    requested: BackdropMode,
    _dark: bool,
) -> Result<BackdropMode, String> {
    Ok(match requested {
        BackdropMode::Lite => BackdropMode::Lite,
        _ => BackdropMode::Frosted,
    })
}

pub fn open_url_native(url: &str) -> Result<(), String> {
    std::process::Command::new("xdg-open")
        .arg(url)
        .spawn()
        .map(|_| ())
        .map_err(|e| e.to_string())
}
