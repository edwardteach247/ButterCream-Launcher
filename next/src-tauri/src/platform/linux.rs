use super::{BackdropMode, GpuAdapterInfo, SystemSnapshot};
use crate::core::diagnostics::evaluate_intel_raptor_lake_microcode;
use crate::core::folder_guard::check_portable_folder;
use crate::core::portable::load_prefs_readonly;
use crate::core::vram::estimate_all_presets;
use std::path::PathBuf;
use tauri::WebviewWindow;

pub fn detect_system_snapshot() -> SystemSnapshot {
    let portable_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."));
    let portable_root = portable_dir.to_string_lossy().to_string();
    let prefs = load_prefs_readonly(&portable_dir);
    let folder_issue = check_portable_folder(&portable_root, &prefs.ignored_install_folder_warn_path);
    let logical_threads = std::thread::available_parallelism()
        .map(|n| n.get() as u32)
        .unwrap_or(0);

    SystemSnapshot {
        launcher_version: env!("CARGO_PKG_VERSION").to_string(),
        os_family: std::env::consts::OS.to_string(),
        os_label: format!("{} ({})", std::env::consts::OS, std::env::consts::ARCH),
        os_build: 0,
        supports_native_mica: false,
        supports_native_acrylic: false,
        recommended_backdrop: BackdropMode::Frosted,
        cpu_name: "Linux CPU probe pending".to_string(),
        logical_threads,
        ram_total_gb: 0.0,
        dev_mode_enabled: false,
        intel_microcode: evaluate_intel_raptor_lake_microcode("", None, 0x12B),
        amd_dxc_cache: None,
        gpu: GpuAdapterInfo {
            name: "GPU probe pending Linux backend".to_string(),
            vendor: "Vulkan/DXVK".to_string(),
            vendor_id: 0,
            dedicated_vram_mb: 0,
            shared_vram_mb: 0,
            dx12_tier_note: "Linux preview stub".to_string(),
        },
        all_gpus: Vec::new(),
        recommended_preset: "seriess".to_string(),
        vram_estimates: estimate_all_presets(0),
        portable_root,
        folder_issue,
        prefs,
        rebar_enabled: None,
        monitor_width: 0,
        monitor_height: 0,
        monitor_refresh_hz: 0,
        pc_health_checks: Vec::new(),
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
