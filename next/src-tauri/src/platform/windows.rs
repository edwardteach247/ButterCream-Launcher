use super::{pick_recommended_preset, vendor_name_from_id, BackdropMode, GpuAdapterInfo, SystemSnapshot};
use crate::core::diagnostics::{evaluate_intel_raptor_lake_microcode, scan_amd_dxccache};
use crate::core::folder_guard::check_portable_folder;
use crate::core::portable::load_prefs_readonly;
use crate::core::vram::estimate_all_presets;
use std::path::PathBuf;
use tauri::WebviewWindow;
use windows::core::PCWSTR;
use windows::Win32::Foundation::{BOOL, HWND};
use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWCP_ROUND, DWMWA_USE_IMMERSIVE_DARK_MODE,
    DWMWA_WINDOW_CORNER_PREFERENCE,
};
use windows::Win32::Graphics::Dxgi::{
    CreateDXGIFactory1, IDXGIFactory1, DXGI_ADAPTER_DESC1, DXGI_ADAPTER_FLAG_SOFTWARE,
};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
use winreg::enums::HKEY_LOCAL_MACHINE;
use winreg::RegKey;

#[repr(C)]
struct OsVersionInfoW {
    dw_os_version_info_size: u32,
    dw_major_version: u32,
    dw_minor_version: u32,
    dw_build_number: u32,
    dw_platform_id: u32,
    sz_csd_version: [u16; 128],
}

#[repr(C)]
struct MemoryStatusEx {
    dw_length: u32,
    dw_memory_load: u32,
    ull_total_phys: u64,
    ull_avail_phys: u64,
    ull_total_page_file: u64,
    ull_avail_page_file: u64,
    ull_total_virtual: u64,
    ull_avail_virtual: u64,
    ull_avail_extended_virtual: u64,
}

#[link(name = "ntdll")]
extern "system" {
    fn RtlGetVersion(lp_version_information: *mut OsVersionInfoW) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GlobalMemoryStatusEx(lp_buffer: *mut MemoryStatusEx) -> i32;
}

fn query_windows_version() -> (u32, u32, u32) {
    let mut info = OsVersionInfoW {
        dw_os_version_info_size: std::mem::size_of::<OsVersionInfoW>() as u32,
        dw_major_version: 0,
        dw_minor_version: 0,
        dw_build_number: 0,
        dw_platform_id: 0,
        sz_csd_version: [0; 128],
    };
    unsafe {
        let status = RtlGetVersion(&mut info);
        if status == 0 {
            (info.dw_major_version, info.dw_minor_version, info.dw_build_number)
        } else {
            (10, 0, 19045)
        }
    }
}

fn query_total_ram_gb() -> f64 {
    let mut ms = MemoryStatusEx {
        dw_length: std::mem::size_of::<MemoryStatusEx>() as u32,
        dw_memory_load: 0,
        ull_total_phys: 0,
        ull_avail_phys: 0,
        ull_total_page_file: 0,
        ull_avail_page_file: 0,
        ull_total_virtual: 0,
        ull_avail_virtual: 0,
        ull_avail_extended_virtual: 0,
    };
    unsafe {
        if GlobalMemoryStatusEx(&mut ms) != 0 {
            ((ms.ull_total_phys as f64 / (1024.0 * 1024.0 * 1024.0)) * 10.0).round() / 10.0
        } else {
            0.0
        }
    }
}

fn query_cpu_and_dev_mode() -> (String, Option<Vec<u8>>, bool) {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let (cpu_name, rev_bytes) = match hklm.open_subkey("HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0") {
        Ok(k) => {
            let name = k
                .get_value::<String, _>("ProcessorNameString")
                .unwrap_or_else(|_| "Unknown CPU".to_string());
            let rev = k.get_raw_value("Update Revision").ok().map(|v| v.bytes.into_owned());
            (name.split_whitespace().collect::<Vec<_>>().join(" "), rev)
        }
        Err(_) => ("Unknown CPU".to_string(), None),
    };
    let dev_mode = hklm
        .open_subkey("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\AppModelUnlock")
        .and_then(|k| k.get_value::<u32, _>("AllowDevelopmentWithoutDevLicense"))
        .map(|v| v != 0)
        .unwrap_or(false);
    (cpu_name, rev_bytes, dev_mode)
}

fn enum_dxgi_gpus() -> Vec<GpuAdapterInfo> {
    let mut out = Vec::new();
    let factory: IDXGIFactory1 = match unsafe { CreateDXGIFactory1() } {
        Ok(f) => f,
        Err(_) => return out,
    };

    let mut idx = 0u32;
    while let Ok(adapter) = unsafe { factory.EnumAdapters1(idx) } {
        idx += 1;
        let desc: DXGI_ADAPTER_DESC1 = match unsafe { adapter.GetDesc1() } {
            Ok(d) => d,
            Err(_) => continue,
        };
        if (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32) != 0 {
            continue;
        }
        let end = desc
            .Description
            .iter()
            .position(|&c| c == 0)
            .unwrap_or(desc.Description.len());
        let name = String::from_utf16_lossy(&desc.Description[..end])
            .trim()
            .to_string();
        if name.is_empty() {
            continue;
        }
        let dedicated_vram_mb = (desc.DedicatedVideoMemory as u64) / (1024 * 1024);
        let shared_vram_mb = (desc.SharedSystemMemory as u64) / (1024 * 1024);
        let vendor = vendor_name_from_id(desc.VendorId).to_string();
        let dx12_tier_note = if dedicated_vram_mb >= 11_000 {
            "DX12 Ready (High VRAM)".to_string()
        } else if dedicated_vram_mb >= 7_500 {
            "DX12 Ready (8–10 GB class)".to_string()
        } else if dedicated_vram_mb >= 5_500 {
            "DX12 Ready (Tight VRAM)".to_string()
        } else {
            "DX12 Low-VRAM / iGPU".to_string()
        };
        out.push(GpuAdapterInfo {
            name,
            vendor,
            vendor_id: desc.VendorId,
            dedicated_vram_mb,
            shared_vram_mb,
            dx12_tier_note,
        });
    }
    out.sort_by(|a, b| b.dedicated_vram_mb.cmp(&a.dedicated_vram_mb));
    out
}

pub fn detect_system_snapshot() -> SystemSnapshot {
    let (_major, _minor, build) = query_windows_version();
    let is_win11 = build >= 22000;
    let supports_native_mica = build >= 22621;
    let supports_native_acrylic = build >= 22000;

    let os_label = if is_win11 {
        format!("Windows 11 (Build {build})")
    } else {
        format!("Windows 10 (Build {build})")
    };

    let (cpu_name, rev_bytes, dev_mode_enabled) = query_cpu_and_dev_mode();
    let logical_threads = std::thread::available_parallelism()
        .map(|n| n.get() as u32)
        .unwrap_or(0);
    let ram_total_gb = query_total_ram_gb();
    let intel_microcode =
        evaluate_intel_raptor_lake_microcode(&cpu_name, rev_bytes.as_deref(), 0x12B);

    let all_gpus = enum_dxgi_gpus();
    let gpu = all_gpus.first().cloned().unwrap_or(GpuAdapterInfo {
        name: "No hardware DXGI adapter found".to_string(),
        vendor: "Unknown".to_string(),
        vendor_id: 0,
        dedicated_vram_mb: 0,
        shared_vram_mb: 0,
        dx12_tier_note: "Fallback software surface".to_string(),
    });

    let is_amd = gpu.vendor_id == 0x1002
        || gpu.vendor_id == 0x1022
        || gpu.name.to_ascii_lowercase().contains("radeon")
        || gpu.name.to_ascii_lowercase().contains("amd");
    let amd_dxc_cache = if is_amd {
        std::env::var("LOCALAPPDATA").ok().map(|la| {
            let dir = PathBuf::from(la).join("AMD").join("DxcCache");
            scan_amd_dxccache("larp.exe", &dir)
        })
    } else {
        None
    };

    let recommended_backdrop = if supports_native_mica {
        BackdropMode::Mica
    } else if supports_native_acrylic {
        BackdropMode::Acrylic
    } else {
        BackdropMode::Frosted
    };

    let recommended_preset = pick_recommended_preset(gpu.dedicated_vram_mb, gpu.vendor_id).to_string();
    let vram_estimates = estimate_all_presets(gpu.dedicated_vram_mb);

    let portable_dir = std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."));
    let portable_root = portable_dir.to_string_lossy().to_string();
    let prefs = load_prefs_readonly(&portable_dir);
    let folder_issue = check_portable_folder(&portable_root, &prefs.ignored_install_folder_warn_path);

    SystemSnapshot {
        launcher_version: env!("CARGO_PKG_VERSION").to_string(),
        os_family: "windows".to_string(),
        os_label,
        os_build: build,
        supports_native_mica,
        supports_native_acrylic,
        recommended_backdrop,
        cpu_name,
        logical_threads,
        ram_total_gb,
        dev_mode_enabled,
        intel_microcode,
        amd_dxc_cache,
        gpu,
        all_gpus,
        recommended_preset,
        vram_estimates,
        portable_root,
        folder_issue,
        prefs,
    }
}

pub fn apply_window_surface(
    window: &WebviewWindow,
    requested: BackdropMode,
    dark: bool,
) -> Result<BackdropMode, String> {
    let (_major, _minor, build) = query_windows_version();
    let effective = match requested {
        BackdropMode::Auto => {
            if build >= 22621 {
                BackdropMode::Mica
            } else if build >= 22000 {
                BackdropMode::Acrylic
            } else {
                BackdropMode::Frosted
            }
        }
        BackdropMode::Mica if build >= 22621 => BackdropMode::Mica,
        BackdropMode::Acrylic if build >= 22000 => BackdropMode::Acrylic,
        BackdropMode::Lite => BackdropMode::Lite,
        _ => BackdropMode::Frosted,
    };

    if let Ok(raw_hwnd) = window.hwnd() {
        let hwnd = HWND(raw_hwnd.0);
        unsafe {
            let dark_val = BOOL(if dark { 1 } else { 0 });
            let _ = DwmSetWindowAttribute(
                hwnd,
                DWMWA_USE_IMMERSIVE_DARK_MODE,
                (&dark_val as *const BOOL).cast(),
                std::mem::size_of::<BOOL>() as u32,
            );
            if build >= 22000 {
                let corner = DWMWCP_ROUND;
                let _ = DwmSetWindowAttribute(
                    hwnd,
                    DWMWA_WINDOW_CORNER_PREFERENCE,
                    std::ptr::addr_of!(corner).cast(),
                    std::mem::size_of_val(&corner) as u32,
                );
            }
        }
    }

    let _ = window_vibrancy::clear_mica(window);
    let _ = window_vibrancy::clear_acrylic(window);

    let tint = if dark {
        Some((18, 14, 12, 204))
    } else {
        Some((250, 244, 236, 214))
    };

    match effective {
        BackdropMode::Mica => {
            if window_vibrancy::apply_mica(window, Some(dark)).is_err() {
                return Ok(BackdropMode::Frosted);
            }
            Ok(BackdropMode::Mica)
        }
        BackdropMode::Acrylic => {
            if window_vibrancy::apply_acrylic(window, tint).is_err() {
                return Ok(BackdropMode::Frosted);
            }
            Ok(BackdropMode::Acrylic)
        }
        BackdropMode::Frosted => Ok(BackdropMode::Frosted),
        BackdropMode::Lite => Ok(BackdropMode::Lite),
        BackdropMode::Auto => Ok(BackdropMode::Frosted),
    }
}

pub fn open_url_native(url: &str) -> Result<(), String> {
    let verb: Vec<u16> = "open\0".encode_utf16().collect();
    let target: Vec<u16> = url.encode_utf16().chain(std::iter::once(0)).collect();
    let res = unsafe {
        ShellExecuteW(
            None,
            PCWSTR(verb.as_ptr()),
            PCWSTR(target.as_ptr()),
            PCWSTR::null(),
            PCWSTR::null(),
            SW_SHOWNORMAL,
        )
    };
    if (res.0 as isize) <= 32 {
        Err(format!("ShellExecuteW failed with code {}", res.0 as isize))
    } else {
        Ok(())
    }
}
