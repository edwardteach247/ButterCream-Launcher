use super::{pick_recommended_preset, vendor_name_from_id, BackdropMode, GpuAdapterInfo, SystemSnapshot};
use crate::core::diagnostics::{evaluate_intel_raptor_lake_microcode, scan_amd_dxccache, PcHealthCheck};
use crate::core::folder_guard::check_portable_folder;
use crate::core::portable::load_prefs_readonly;
use crate::core::vram::estimate_all_presets;
use std::path::PathBuf;
use tauri::WebviewWindow;
use windows::core::{Interface, IUnknown, PCWSTR};
use windows::Win32::Foundation::{BOOL, HWND};
use windows::Win32::Graphics::Direct3D::D3D_FEATURE_LEVEL_11_0;
use windows::Win32::Graphics::Direct3D12::{
    D3D12CreateDevice, ID3D12Device, D3D12_FEATURE_D3D12_OPTIONS16,
    D3D12_FEATURE_DATA_D3D12_OPTIONS16,
};
use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWCP_ROUND, DWMWA_USE_IMMERSIVE_DARK_MODE,
    DWMWA_WINDOW_CORNER_PREFERENCE,
};
use windows::Win32::Graphics::Dxgi::{
    CreateDXGIFactory1, IDXGIFactory1, DXGI_ADAPTER_DESC1, DXGI_ADAPTER_FLAG_SOFTWARE,
};
use windows::Win32::Graphics::Gdi::{EnumDisplaySettingsW, DEVMODEW, ENUM_CURRENT_SETTINGS};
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

fn query_primary_monitor_mode() -> (u32, u32, u32) {
    let mut dm = DEVMODEW {
        dmSize: std::mem::size_of::<DEVMODEW>() as u16,
        ..Default::default()
    };
    unsafe {
        if EnumDisplaySettingsW(None, ENUM_CURRENT_SETTINGS, &mut dm).as_bool() {
            (dm.dmPelsWidth, dm.dmPelsHeight, dm.dmDisplayFrequency)
        } else {
            (0, 0, 0)
        }
    }
}

fn probe_primary_d3d12_rebar() -> Option<bool> {
    let factory: IDXGIFactory1 = unsafe { CreateDXGIFactory1() }.ok()?;
    let mut best_adapter = None;
    let mut best_vram = 0usize;
    let mut idx = 0u32;
    while let Ok(adapter) = unsafe { factory.EnumAdapters1(idx) } {
        idx += 1;
        let Ok(desc) = (unsafe { adapter.GetDesc1() }) else {
            continue;
        };
        if (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32) != 0 {
            continue;
        }
        if desc.DedicatedVideoMemory >= best_vram {
            best_vram = desc.DedicatedVideoMemory;
            best_adapter = Some(adapter);
        }
    }
    let adapter = best_adapter?;
    let unk: IUnknown = adapter.cast().ok()?;
    let mut dev: Option<ID3D12Device> = None;
    unsafe {
        if D3D12CreateDevice(&unk, D3D_FEATURE_LEVEL_11_0, &mut dev).is_err() {
            return None;
        }
        let device = dev?;
        let mut opts16 = D3D12_FEATURE_DATA_D3D12_OPTIONS16::default();
        let hr = device.CheckFeatureSupport(
            D3D12_FEATURE_D3D12_OPTIONS16,
            std::ptr::addr_of_mut!(opts16).cast(),
            std::mem::size_of::<D3D12_FEATURE_DATA_D3D12_OPTIONS16>() as u32,
        );
        if hr.is_ok() {
            Some(opts16.GPUUploadHeapSupported.as_bool())
        } else {
            None
        }
    }
}

fn query_huge_pages_held() -> bool {
    use std::os::windows::process::CommandExt;
    std::process::Command::new("whoami")
        .args(["/priv"])
        .creation_flags(0x0800_0000)
        .output()
        .map(|o| {
            String::from_utf8_lossy(&o.stdout)
                .to_ascii_lowercase()
                .contains("selockmemoryprivilege")
        })
        .unwrap_or(false)
}

fn build_pc_health_checks(
    build: u32,
    dev_mode_enabled: bool,
    ram_total_gb: f64,
    gpu: &GpuAdapterInfo,
    rebar_upload_ok: Option<bool>,
    intel_ucode: &crate::core::diagnostics::IntelMicrocodeStatus,
    amd_cache: Option<&crate::core::diagnostics::AmdDxcCacheSnapshot>,
    folder_issue: Option<&crate::core::folder_guard::FolderIssue>,
) -> Vec<PcHealthCheck> {
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    let mut checks = Vec::new();

    // 1. Resizable BAR / AMD SAM
    let is_uma = gpu.dedicated_vram_mb <= 1024 && gpu.shared_vram_mb > gpu.dedicated_vram_mb;
    let rebar_check = if is_uma {
        PcHealthCheck {
            id: "rebar".to_string(),
            name: "Resizable BAR / AMD SAM".to_string(),
            status: "info".to_string(),
            value: "Integrated GPU (UMA)".to_string(),
            detail: "Integrated GPU shares system RAM; BIOS Resizable BAR toggle does not apply.".to_string(),
            fix_op: None,
            fix_label: None,
        }
    } else if rebar_upload_ok == Some(true) {
        PcHealthCheck {
            id: "rebar".to_string(),
            name: "Resizable BAR / AMD SAM".to_string(),
            status: "pass".to_string(),
            value: "Enabled (GPU_UPLOAD Active)".to_string(),
            detail: "Direct D3D12 ReBAR GPU_UPLOAD heaps are supported and active.".to_string(),
            fix_op: None,
            fix_label: None,
        }
    } else if build < 26100 && !dev_mode_enabled {
        PcHealthCheck {
            id: "rebar".to_string(),
            name: "Resizable BAR / AMD SAM".to_string(),
            status: "warn".to_string(),
            value: "Needs Developer Mode (Win10 / pre-24H2)".to_string(),
            detail: "CRITICAL: On Windows 10 and pre-24H2 Windows 11, Developer Mode is REQUIRED for direct ReBAR GPU_UPLOAD heaps. Enable Dev Mode here, and verify 'Above 4G Decoding' + 'Resizable BAR / SAM' are ON in BIOS.".to_string(),
            fix_op: Some("devmode-on".to_string()),
            fix_label: Some("Enable Dev Mode".to_string()),
        }
    } else if build >= 26100 && rebar_upload_ok == Some(false) {
        PcHealthCheck {
            id: "rebar".to_string(),
            name: "Resizable BAR / AMD SAM".to_string(),
            status: "warn".to_string(),
            value: "Disabled (GPU_UPLOAD = FALSE)".to_string(),
            detail: "CRITICAL PERFORMANCE BOOST: ReBAR / AMD SAM appears OFF. Reboot into BIOS and enable 'Above 4G Decoding' + 'Resizable BAR' (or 'AMD SAM') to prevent upload stalls.".to_string(),
            fix_op: None,
            fix_label: None,
        }
    } else {
        PcHealthCheck {
            id: "rebar".to_string(),
            name: "Resizable BAR / AMD SAM".to_string(),
            status: "info".to_string(),
            value: "Unverified (check BIOS / Device Manager)".to_string(),
            detail: "Could not confirm direct ReBAR via D3D12 OPTIONS16. Check Device Manager -> GPU -> Resources for a multi-GB Large Memory Range.".to_string(),
            fix_op: None,
            fix_label: None,
        }
    };
    checks.push(rebar_check);

    // 2. Windows Developer Mode
    checks.push(PcHealthCheck {
        id: "devmode".to_string(),
        name: "Windows Developer Mode".to_string(),
        status: if dev_mode_enabled { "pass" } else { "warn" }.to_string(),
        value: if dev_mode_enabled { "Enabled" } else { "Disabled" }.to_string(),
        detail: if build < 26100 {
            "Unlocks ReBAR GPU_UPLOAD heaps and faster background shader compilation on Win10 / pre-24H2.".to_string()
        } else {
            "Enables ~3–4% faster CPU shader compilation / background work on Win11 24H2+.".to_string()
        },
        fix_op: Some(if dev_mode_enabled { "devmode-off" } else { "devmode-on" }.to_string()),
        fix_label: Some(if dev_mode_enabled { "Disable" } else { "Enable (UAC)" }.to_string()),
    });

    // 3. Hardware GPU Scheduling (HAGS)
    let hags_mode = hklm
        .open_subkey("SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers")
        .and_then(|k| k.get_value::<u32, _>("HwSchMode"))
        .ok();
    checks.push(PcHealthCheck {
        id: "hags".to_string(),
        name: "Hardware GPU Scheduling (HAGS)".to_string(),
        status: match hags_mode {
            Some(2) => "pass",
            Some(1) => "warn",
            _ => "info",
        }
        .to_string(),
        value: match hags_mode {
            Some(2) => "Enabled (HwSchMode=2)".to_string(),
            Some(1) => "Disabled (HwSchMode=1)".to_string(),
            _ => "OS Default (unset)".to_string(),
        },
        detail: "Required for DLSS Frame Generation and lower presentation latency (reboot required to change).".to_string(),
        fix_op: Some(if hags_mode == Some(2) { "hags-off" } else { "hags-on" }.to_string()),
        fix_label: Some(if hags_mode == Some(2) { "Disable (UAC)" } else { "Enable (UAC)" }.to_string()),
    });

    // 4. Windows Pagefile (Virtual Memory)
    let paging_vals = hklm
        .open_subkey("SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Memory Management")
        .and_then(|k| k.get_value::<Vec<String>, _>("PagingFiles"))
        .unwrap_or_default();
    let is_managed = paging_vals
        .iter()
        .any(|s| s.trim().ends_with(" 0 0") || s.trim().starts_with("?:\\pagefile.sys"));
    let is_disabled = paging_vals.is_empty() || paging_vals.iter().all(|s| s.trim().is_empty());
    checks.push(PcHealthCheck {
        id: "pagefile".to_string(),
        name: "Windows Pagefile (Virtual Memory)".to_string(),
        status: if is_managed {
            "pass"
        } else if is_disabled {
            "fail"
        } else {
            "warn"
        }
        .to_string(),
        value: if is_managed {
            "System Managed".to_string()
        } else if is_disabled {
            "Disabled / Empty".to_string()
        } else {
            paging_vals.join("; ")
        },
        detail: if is_managed {
            "Windows automatically grows virtual memory during heavy shader compiles.".to_string()
        } else {
            "Fixed or disabled pagefiles frequently cause out-of-memory crashes during shader compilation (reboot after changing).".to_string()
        },
        fix_op: if is_managed { None } else { Some("pagefile-managed".to_string()) },
        fix_label: if is_managed { None } else { Some("Set Managed (UAC)".to_string()) },
    });

    // 5. GPU TDR Delay
    let gd = hklm.open_subkey("SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers").ok();
    let tdr_delay = gd.as_ref().and_then(|k| k.get_value::<u32, _>("TdrDelay").ok()).unwrap_or(2);
    let tdr_ddi = gd.as_ref().and_then(|k| k.get_value::<u32, _>("TdrDdiDelay").ok()).unwrap_or(5);
    let tdr_ok = tdr_delay >= 10;
    checks.push(PcHealthCheck {
        id: "tdr".to_string(),
        name: "GPU TDR Timeout Delay".to_string(),
        status: if tdr_ok { "pass" } else { "warn" }.to_string(),
        value: format!("TdrDelay={tdr_delay}s / Ddi={tdr_ddi}s"),
        detail: if tdr_ok {
            "Raised GPU watchdog timeout prevents false resets during heavy shader compilation.".to_string()
        } else {
            "Default 2s Windows timeout can kill the GPU driver during heavy shader compiles. Raising to 10s improves stability (reboot).".to_string()
        },
        fix_op: Some(if tdr_ok { "tdr-reset" } else { "tdr-raise" }.to_string()),
        fix_label: Some(if tdr_ok { "Reset (UAC)" } else { "Raise to 10s (UAC)" }.to_string()),
    });

    // 6. 2 MiB Huge Pages
    let hp_on = query_huge_pages_held();
    checks.push(PcHealthCheck {
        id: "hugepages".to_string(),
        name: "2 MiB Huge Pages (SeLockMemoryPrivilege)".to_string(),
        status: if hp_on { "pass" } else { "info" }.to_string(),
        value: if hp_on { "Granted" } else { "Not Granted" }.to_string(),
        detail: "Optional memory tweak for 16+ GB RAM PCs to reduce TLB overhead and micro-stutter (sign out/reboot).".to_string(),
        fix_op: Some(if hp_on { "hugepages-revoke" } else { "hugepages-grant" }.to_string()),
        fix_label: Some(if hp_on { "Revoke (UAC)" } else { "Grant (UAC)" }.to_string()),
    });

    // 7. System RAM
    checks.push(PcHealthCheck {
        id: "ram".to_string(),
        name: "System Memory (RAM)".to_string(),
        status: if ram_total_gb >= 28.0 {
            "pass"
        } else if ram_total_gb >= 15.0 {
            "warn"
        } else {
            "fail"
        }
        .to_string(),
        value: format!("{ram_total_gb:.1} GB RAM"),
        detail: if ram_total_gb >= 28.0 {
            "32 GB+ class memory — plenty of headroom for shader compile & world streaming.".to_string()
        } else if ram_total_gb >= 15.0 {
            "16 GB meets minimum; close browsers/apps before compiling shaders (32 GB recommended).".to_string()
        } else {
            "Under 16 GB RAM risks out-of-memory crashes during shader compilation.".to_string()
        },
        fix_op: None,
        fix_label: None,
    });

    // 8. Intel Raptor Lake Microcode
    if intel_ucode.is_intel_raptor_lake {
        checks.push(PcHealthCheck {
            id: "ucode".to_string(),
            name: "Intel 13th/14th Gen Microcode".to_string(),
            status: if intel_ucode.should_warn { "warn" } else { "pass" }.to_string(),
            value: if intel_ucode.revision_hex.is_empty() {
                "Unknown".to_string()
            } else {
                format!("{} (min {})", intel_ucode.revision_hex, intel_ucode.min_safe_hex)
            },
            detail: if intel_ucode.should_warn {
                intel_ucode.message.clone()
            } else {
                "BIOS microcode meets safe stability threshold.".to_string()
            },
            fix_op: None,
            fix_label: None,
        });
    }

    // 9. AMD DxcCache
    if let Some(ac) = amd_cache {
        checks.push(PcHealthCheck {
            id: "amd-dxccache".to_string(),
            name: "AMD Driver DxcCache (.parc)".to_string(),
            status: "info".to_string(),
            value: format!(
                "{} file(s) · {:.1} MB",
                ac.file_count,
                ac.total_bytes as f64 / (1024.0 * 1024.0)
            ),
            detail: format!("Prefix hash {} for {}.", ac.prefix_hex, ac.exe_name),
            fix_op: None,
            fix_label: None,
        });
    }

    // 10. Install Folder Safety
    checks.push(PcHealthCheck {
        id: "folder".to_string(),
        name: "Launcher Folder Safety".to_string(),
        status: match folder_issue {
            Some(fi) if fi.severity == "block" => "fail",
            Some(_) => "warn",
            None => "pass",
        }
        .to_string(),
        value: folder_issue
            .map(|fi| fi.title.clone())
            .unwrap_or_else(|| "Writable portable folder".to_string()),
        detail: folder_issue
            .map(|fi| fi.message.clone())
            .unwrap_or_else(|| "Safe path outside OneDrive, Program Files, Downloads, or Desktop.".to_string()),
        fix_op: None,
        fix_label: None,
    });

    checks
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
    let rebar_enabled = probe_primary_d3d12_rebar();
    let (monitor_width, monitor_height, monitor_refresh_hz) = query_primary_monitor_mode();
    let pc_health_checks = build_pc_health_checks(
        build,
        dev_mode_enabled,
        ram_total_gb,
        &gpu,
        rebar_enabled,
        &intel_microcode,
        amd_dxc_cache.as_ref(),
        folder_issue.as_ref(),
    );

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
        rebar_enabled,
        monitor_width,
        monitor_height,
        monitor_refresh_hz,
        pc_health_checks,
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
