use crate::core::diagnostics::{AmdDxcCacheSnapshot, IntelMicrocodeStatus, PcHealthCheck};
use crate::core::folder_guard::FolderIssue;
use crate::core::portable::LauncherPrefsSummary;
use crate::core::vram::PresetVramEstimate;
use serde::{Deserialize, Serialize};
use tauri::WebviewWindow;

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum BackdropMode {
    Auto,
    Mica,
    Acrylic,
    Frosted,
    Lite,
}

impl BackdropMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Auto => "auto",
            Self::Mica => "mica",
            Self::Acrylic => "acrylic",
            Self::Frosted => "frosted",
            Self::Lite => "lite",
        }
    }
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GpuAdapterInfo {
    pub name: String,
    pub vendor: String,
    pub vendor_id: u32,
    pub dedicated_vram_mb: u64,
    pub shared_vram_mb: u64,
    pub dx12_tier_note: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemSnapshot {
    pub launcher_version: String,
    pub os_family: String,
    pub os_label: String,
    pub os_build: u32,
    pub supports_native_mica: bool,
    pub supports_native_acrylic: bool,
    pub recommended_backdrop: BackdropMode,
    pub cpu_name: String,
    pub logical_threads: u32,
    pub ram_total_gb: f64,
    pub dev_mode_enabled: bool,
    pub intel_microcode: IntelMicrocodeStatus,
    pub amd_dxc_cache: Option<AmdDxcCacheSnapshot>,
    pub gpu: GpuAdapterInfo,
    pub all_gpus: Vec<GpuAdapterInfo>,
    pub recommended_preset: String,
    pub vram_estimates: Vec<PresetVramEstimate>,
    pub portable_root: String,
    pub folder_issue: Option<FolderIssue>,
    pub prefs: LauncherPrefsSummary,
    pub rebar_enabled: Option<bool>,
    pub monitor_width: u32,
    pub monitor_height: u32,
    pub monitor_refresh_hz: u32,
    pub pc_health_checks: Vec<PcHealthCheck>,
}

#[cfg(windows)]
mod windows;
#[cfg(windows)]
pub use self::windows::{apply_window_surface, detect_system_snapshot, open_url_native};

#[cfg(not(windows))]
mod linux;
#[cfg(not(windows))]
pub use self::linux::{apply_window_surface, detect_system_snapshot, open_url_native};

pub fn vendor_name_from_id(vendor_id: u32) -> &'static str {
    match vendor_id {
        0x10DE => "NVIDIA",
        0x1002 | 0x1022 => "AMD",
        0x8086 => "Intel",
        _ => "Unknown",
    }
}

pub fn pick_recommended_preset(vram_mb: u64, vendor_id: u32) -> &'static str {
    let vram_gb = vram_mb as f64 / 1024.0;
    if vram_gb >= 15.0 {
        "maxsettings"
    } else if vram_gb >= 11.0 {
        "seriesx"
    } else if vram_gb >= 7.5 {
        if vendor_id == 0x1002 {
            "balanced"
        } else {
            "seriess"
        }
    } else if vram_gb >= 5.5 {
        "maxfps"
    } else {
        "vram4gb"
    }
}

#[allow(dead_code)]
pub fn _touch_window_type(_: &WebviewWindow) {}
