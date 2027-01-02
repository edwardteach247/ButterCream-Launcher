mod core;
mod platform;

use core::dlss5::{
    import_dlss_nr as core_import_dlss_nr, scan_dlss_nr as core_scan_dlss_nr, DlssNrStatus,
};
use core::downloader::{
    check_dll_packs, check_game_release_by_tag, check_launcher_update as dl_check_launcher_update,
    check_shader_abi as dl_check_shader_abi, install_dll_pack as dl_install_pack,
    install_game_release as dl_install_game, installed_build_tag, installed_game_exe,
    list_game_releases as dl_list_game_releases, DllPackStatus, GameReleaseInfo,
    GameReleaseSummary, LauncherUpdateInfo, ShaderAbiInfo,
};
use core::hdr::{render_hdr_preview as core_render_hdr, HdrPreviewOutput, HdrRenderParams};
use core::folder_guard::{check_portable_folder, FolderIssue};
use core::launcher::{
    prepare_ini_and_env, resolve_custom_build, spawn_managed_process, stop_managed_process,
    sync_agility_sdk_to_custom_dir, CustomBuildStatus, RunningProcessState,
};
use core::mods::{
    check_viper_latest_tag, check_vise_catalog as core_check_vise, import_mod_file,
    install_viper_framework as core_install_viper, list_mods as core_list_mods,
    remove_mod as core_remove_mod, set_viper_enabled_with_stage, toggle_mod as core_toggle_mod,
    ModsOverview, ModItemInfo, ViseCatalogInfo,
};
use core::presets::{builtin_presets, PresetDefinition};
use core::saves::{
    create_backup, export_saves_zip as core_export_saves,
    import_saves_from_folder as core_import_saves_folder, import_saves_zip as core_import_saves,
    list_saves as core_list_saves, restore_backup,
    scan_external_save_sources as core_scan_external_saves, ExternalSaveSource, SavesOverview,
};
use core::schema::{load_settings_schema, SettingsSchemaPayload};
use core::state::{
    decode_bc1, decode_bc2, encode_bc1, encode_bc2, load_config as core_load_config,
    save_config as core_save_config, CustomPreset, LauncherNextConfig, PlayerProfile,
};
use core::tools::{
    create_lightweight_bug_report, default_controls, list_bench_runs as core_list_bench_runs,
    list_lhdr_files as core_list_lhdr, modern_controls_patch, pack_feedback_and_build_issue,
    read_controls as core_read_controls, read_log_tail as core_read_log_tail,
    save_controls as core_save_controls, save_hdr_settings as core_save_hdr,
    trigger_self_elevated_admin_task, BenchRunSummary, FeedbackPackResult, LhdrFileInfo,
    LogTailInfo,
};
use core::updater::{
    apply_next_self_update as core_apply_next_update,
    check_next_prerelease as core_check_next_prerelease, cleanup_old_exe, NextReleaseCheck,
};
use core::vram::{
    estimate_effective_vram as calc_effective_vram, estimate_preset_vram as calc_preset_vram,
    PresetVramEstimate,
};
use platform::{BackdropMode, SystemSnapshot};
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::PathBuf;
use tauri::{AppHandle, Manager, State, WebviewWindow};

const ALLOWED_EXTERNAL_PREFIXES: &[&str] = &[
    "https://github.com/edwardteach247/ButterCream",
    "https://git.gtahub.st/edwearteach247/ButterCream",
    "https://www.bitdefender.com/consumer/support/answer/40683/",
    "https://github.com/viper-community/viper",
    "https://viper-mods.com",
    "https://github.com/letilav0/VISE",
];

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RuntimeReadiness {
    pub portable_root: String,
    pub game_dir_valid: bool,
    pub game_exe_installed: bool,
    pub installed_exe_name: String,
    pub installed_tag: String,
    pub core_dlls_ready: bool,
    pub running_pid: Option<u32>,
    pub running_mode: Option<String>,
    pub custom_build_active: bool,
    pub custom_build_status: Option<CustomBuildStatus>,
}

fn portable_root() -> PathBuf {
    std::env::current_exe()
        .ok()
        .and_then(|p| p.parent().map(|d| d.to_path_buf()))
        .unwrap_or_else(|| PathBuf::from("."))
}

pub fn run_admin_task_cli(op: &str) -> i32 {
    match core::tools::run_admin_task(op) {
        Ok(_) => 0,
        Err(_) => 1,
    }
}

#[tauri::command]
fn get_system_snapshot() -> SystemSnapshot {
    platform::detect_system_snapshot()
}

#[tauri::command]
fn get_runtime_readiness(proc_state: State<RunningProcessState>) -> RuntimeReadiness {
    let root = portable_root();
    let cfg = core_load_config(&root);
    let game_dir_valid = !cfg.game_dir.trim().is_empty()
        && PathBuf::from(&cfg.game_dir)
            .join("game_scarlett_master.exe")
            .is_file();
    let (game_exe_installed, installed_exe_name, installed_tag, custom_build_active, custom_build_status) =
        if cfg.custom_build_enabled {
            let cb = resolve_custom_build(&root, true, &cfg.custom_build_dir);
            let valid = cb.valid;
            let ename = cb.exe_name.clone();
            let tag = if valid {
                cb.short_badge.clone()
            } else {
                String::new()
            };
            (valid, ename, tag, true, Some(cb))
        } else {
            let exe_opt = installed_game_exe(&root);
            let ename = exe_opt
                .as_ref()
                .and_then(|p| p.file_name().map(|s| s.to_string_lossy().to_string()))
                .unwrap_or_default();
            (exe_opt.is_some(), ename, installed_build_tag(&root), false, None)
        };
    let dlls = check_dll_packs(&root);
    let core_dlls_ready = dlls
        .iter()
        .filter(|d| d.required)
        .all(|d| d.installed);
    RuntimeReadiness {
        portable_root: root.to_string_lossy().to_string(),
        game_dir_valid,
        game_exe_installed,
        installed_exe_name,
        installed_tag,
        core_dlls_ready,
        running_pid: *proc_state.pid.lock().unwrap(),
        running_mode: proc_state.mode.lock().unwrap().clone(),
        custom_build_active,
        custom_build_status,
    }
}

#[tauri::command]
fn get_config() -> LauncherNextConfig {
    core_load_config(&portable_root())
}

#[tauri::command]
fn save_config(cfg: LauncherNextConfig) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    core_save_config(&root, &cfg)?;
    // Sync theme to menu_style.ini whenever saved.
    let _ = core::ini::write_menu_style_theme(
        &root.join("data").join(core::saves::SAVE_TITLE_ID),
        &cfg.theme,
    );
    Ok(core_load_config(&root))
}

#[tauri::command]
fn get_presets() -> Vec<PresetDefinition> {
    builtin_presets()
}

#[tauri::command]
fn set_preset_override(preset_id: String, key: String, value: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    let clean_key = key.trim().to_ascii_lowercase();
    if let Some(cp) = cfg.custom_presets.iter_mut().find(|c| c.id == preset_id) {
        cp.overrides.insert(clean_key, value);
    } else {
        cfg.preset_overrides
            .entry(preset_id.trim().to_ascii_lowercase())
            .or_default()
            .insert(clean_key, value);
    }
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn reset_preset_override(preset_id: String, key: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    let clean_key = key.trim().to_ascii_lowercase();
    if let Some(cp) = cfg.custom_presets.iter_mut().find(|c| c.id == preset_id) {
        cp.overrides.remove(&clean_key);
    } else if let Some(map) = cfg.preset_overrides.get_mut(&preset_id.trim().to_ascii_lowercase()) {
        map.remove(&clean_key);
    }
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn reset_all_preset_overrides(preset_id: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    if let Some(cp) = cfg.custom_presets.iter_mut().find(|c| c.id == preset_id) {
        cp.overrides.clear();
    } else {
        cfg.preset_overrides.remove(&preset_id.trim().to_ascii_lowercase());
    }
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn create_custom_preset(name: String, base_preset: String, overrides: BTreeMap<String, String>) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    let clean_name = name.trim().to_string();
    if clean_name.is_empty() {
        return Err("Custom preset name cannot be empty.".to_string());
    }
    let id = format!(
        "custom_{}",
        chrono::Utc::now().timestamp_millis()
    );
    cfg.custom_presets.push(CustomPreset {
        id: id.clone(),
        name: clean_name,
        base_preset: base_preset.trim().to_ascii_lowercase(),
        overrides,
    });
    cfg.active_custom_preset_id = id;
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn delete_custom_preset(custom_id: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    cfg.custom_presets.retain(|c| c.id != custom_id);
    if cfg.active_custom_preset_id == custom_id {
        cfg.active_custom_preset_id.clear();
    }
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn export_bc1_code() -> String {
    encode_bc1(&core_load_config(&portable_root()))
}

#[tauri::command]
fn import_bc1_code(code: String) -> Result<LauncherNextConfig, String> {
    let kv = decode_bc1(&code)?;
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    if let Some(p) = kv.get("p") {
        if core::presets::find_preset(p).is_some() {
            cfg.active_preset = p.to_ascii_lowercase();
            cfg.active_custom_preset_id.clear();
        }
    }
    if let Some(pm) = kv.get("pm") {
        if pm == "fast" || pm == "precompile" {
            cfg.pipeline_mode = pm.clone();
        }
    }
    if let Some(th) = kv.get("th") {
        cfg.theme = core::themes::resolve_theme_id(th).to_string();
    }
    if let Some(ov) = kv.get("ov") {
        cfg.perf_overlay = ov == "1" || ov.eq_ignore_ascii_case("true");
    }
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn create_profile(name: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    let clean = name.trim().to_string();
    if clean.is_empty() {
        return Err("Profile name cannot be empty.".to_string());
    }
    let id = format!("prof_{}", chrono::Utc::now().timestamp_millis());
    cfg.profiles.push(PlayerProfile {
        id: id.clone(),
        name: clean,
        preset: cfg.active_preset.clone(),
        active_custom_preset_id: cfg.active_custom_preset_id.clone(),
        theme: cfg.theme.clone(),
        saves_dir: cfg.saves_dir.clone(),
        custom_build_enabled: cfg.custom_build_enabled,
        custom_build_dir: cfg.custom_build_dir.clone(),
    });
    cfg.active_profile_id = id;
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn switch_profile(profile_id: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    let Some(prof) = cfg.profiles.iter().find(|p| p.id == profile_id).cloned() else {
        return Err("Profile not found.".to_string());
    };
    cfg.active_profile_id = prof.id;
    cfg.active_preset = prof.preset;
    cfg.active_custom_preset_id = prof.active_custom_preset_id;
    cfg.theme = core::themes::resolve_theme_id(&prof.theme).to_string();
    cfg.saves_dir = prof.saves_dir;
    cfg.custom_build_enabled = prof.custom_build_enabled;
    cfg.custom_build_dir = prof.custom_build_dir;
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn delete_profile(profile_id: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    cfg.profiles.retain(|p| p.id != profile_id);
    if cfg.active_profile_id == profile_id {
        cfg.active_profile_id.clear();
    }
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn dismiss_folder_warning(folder_path: String) -> Result<LauncherNextConfig, String> {
    let root = portable_root();
    let mut cfg = core_load_config(&root);
    cfg.ignored_folder_warn_path = folder_path.trim().to_string();
    core_save_config(&root, &cfg)?;
    Ok(cfg)
}

#[tauri::command]
fn check_shader_abi() -> ShaderAbiInfo {
    let root = portable_root();
    let cfg = core_load_config(&root);
    let custom_exe = if cfg.custom_build_enabled {
        let cb = resolve_custom_build(&root, true, &cfg.custom_build_dir);
        if cb.valid {
            Some(PathBuf::from(cb.exe_path))
        } else {
            None
        }
    } else {
        None
    };
    dl_check_shader_abi(&root, custom_exe.as_deref())
}

#[tauri::command]
fn get_custom_build_status(enabled: bool, custom_dir: String) -> CustomBuildStatus {
    resolve_custom_build(&portable_root(), enabled, &custom_dir)
}

#[tauri::command]
fn sync_custom_build_agility(custom_dir: String) -> Result<String, String> {
    sync_agility_sdk_to_custom_dir(&portable_root(), &custom_dir)
}

#[tauri::command]
async fn check_launcher_update() -> Result<LauncherUpdateInfo, String> {
    dl_check_launcher_update().await
}

#[tauri::command]
async fn install_viper_framework() -> Result<String, String> {
    core_install_viper(&portable_root()).await
}

#[tauri::command]
fn apply_controls_preset(mode: String) -> Result<BTreeMap<String, String>, String> {
    let mut vals = default_controls();
    if mode.eq_ignore_ascii_case("modern") {
        for (k, v) in modern_controls_patch() {
            vals.insert(k, v);
        }
    }
    Ok(vals)
}

#[tauri::command]
fn export_bc2_code(name: String, base_preset: String, overrides: BTreeMap<String, String>) -> Result<String, String> {
    encode_bc2(&name, &base_preset, &overrides)
}

#[tauri::command]
fn import_bc2_code(code: String) -> Result<LauncherNextConfig, String> {
    let (name, base, ov) = decode_bc2(&code)?;
    create_custom_preset(name, base, ov)
}

#[tauri::command]
fn apply_active_preset_to_ini() -> Result<String, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    let (console_arg, _env) = prepare_ini_and_env(&root, &cfg)?;
    if console_arg.is_none() {
        Ok("Unlocked F10 mode active — cleared launcher locks and synced menu_style.ini theme.".to_string())
    } else {
        Ok("Applied preset & overrides to data\\7952987A\\settings.ini and menu_style.ini.".to_string())
    }
}

#[tauri::command]
fn get_settings_schema() -> SettingsSchemaPayload {
    load_settings_schema(&portable_root())
}

#[tauri::command]
fn estimate_preset_vram(preset_id: String, gpu_vram_mb: u64) -> PresetVramEstimate {
    calc_preset_vram(&preset_id, gpu_vram_mb)
}

#[tauri::command]
fn estimate_effective_vram(
    preset_id: String,
    overrides: BTreeMap<String, String>,
    gpu_vram_mb: u64,
) -> PresetVramEstimate {
    calc_effective_vram(&preset_id, &overrides, gpu_vram_mb)
}

#[tauri::command]
fn check_folder_safety(folder_path: String) -> Option<FolderIssue> {
    check_portable_folder(&folder_path, "")
}

#[tauri::command]
fn pick_folder(title: String) -> Option<String> {
    rfd::FileDialog::new()
        .set_title(&title)
        .pick_folder()
        .map(|p| p.to_string_lossy().to_string())
}

#[tauri::command]
fn pick_file(title: String, extensions: Vec<String>) -> Option<String> {
    let ext_refs: Vec<&str> = extensions.iter().map(|s| s.as_str()).collect();
    let mut dlg = rfd::FileDialog::new().set_title(&title);
    if !ext_refs.is_empty() {
        dlg = dlg.add_filter("Supported Files", &ext_refs);
    }
    dlg.pick_file().map(|p| p.to_string_lossy().to_string())
}

#[tauri::command]
fn save_file_dialog(title: String, default_name: String, extension: String) -> Option<String> {
    rfd::FileDialog::new()
        .set_title(&title)
        .set_file_name(&default_name)
        .add_filter("Archive", &[extension.as_str()])
        .save_file()
        .map(|p| p.to_string_lossy().to_string())
}

#[tauri::command]
fn get_dll_packs() -> Vec<DllPackStatus> {
    check_dll_packs(&portable_root())
}

#[tauri::command]
async fn install_dll_pack(app: AppHandle, pack_id: String) -> Result<String, String> {
    dl_install_pack(app, portable_root(), pack_id).await
}

#[tauri::command]
async fn list_game_releases() -> Result<Vec<GameReleaseSummary>, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    dl_list_game_releases(&cfg.game_repo, &cfg.fallback_game_repos).await
}

#[tauri::command]
async fn check_game_release(tag: Option<String>) -> Result<GameReleaseInfo, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    check_game_release_by_tag(&root, &cfg.game_repo, &cfg.fallback_game_repos, tag.as_deref()).await
}

#[tauri::command]
async fn install_game_release(app: AppHandle, info: GameReleaseInfo) -> Result<String, String> {
    dl_install_game(app, portable_root(), info).await
}

#[tauri::command]
async fn launch_game_or_precompile(
    app: AppHandle,
    proc_state: State<'_, RunningProcessState>,
    mode: String,
) -> Result<u32, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    spawn_managed_process(app, proc_state.inner().clone(), root, cfg, mode).await
}

#[tauri::command]
fn stop_running_process(proc_state: State<RunningProcessState>) -> Result<(), String> {
    stop_managed_process(proc_state.inner())
}

#[tauri::command]
fn list_saves() -> SavesOverview {
    let root = portable_root();
    let cfg = core_load_config(&root);
    core_list_saves(&root, &cfg.saves_dir)
}

#[tauri::command]
async fn backup_saves() -> Result<String, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    tauri::async_runtime::spawn_blocking(move || create_backup(&root, &cfg.saves_dir))
        .await
        .map_err(|e| format!("Backup worker failed: {e}"))?
}

#[tauri::command]
fn restore_save_backup(backup_name: String) -> Result<(), String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    restore_backup(&root, &cfg.saves_dir, &backup_name)
}

#[tauri::command]
fn export_saves_zip(dest_zip: String) -> Result<String, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    core_export_saves(&root, &cfg.saves_dir, &PathBuf::from(dest_zip))
}

#[tauri::command]
async fn import_saves_zip(src_zip: String) -> Result<u32, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    tauri::async_runtime::spawn_blocking(move || {
        core_import_saves(&root, &cfg.saves_dir, &PathBuf::from(src_zip))
    })
    .await
    .map_err(|e| format!("Save import worker failed: {e}"))?
}

#[tauri::command]
async fn scan_external_saves() -> Result<Vec<ExternalSaveSource>, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    tauri::async_runtime::spawn_blocking(move || {
        core_scan_external_saves(&root, &cfg.saves_dir)
    })
    .await
    .map_err(|e| format!("Save scan worker failed: {e}"))
}

#[tauri::command]
async fn import_saves_folder(src_path: String) -> Result<String, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    tauri::async_runtime::spawn_blocking(move || {
        core_import_saves_folder(&root, &cfg.saves_dir, &PathBuf::from(src_path))
    })
    .await
    .map_err(|e| format!("Save import worker failed: {e}"))?
}

#[tauri::command]
fn list_mods() -> ModsOverview {
    core_list_mods(&portable_root())
}

#[tauri::command]
fn set_viper_enabled(enabled: bool) -> Result<(), String> {
    set_viper_enabled_with_stage(&portable_root(), enabled)
}

#[tauri::command]
fn toggle_mod(file_name: String, enabled: bool) -> Result<(), String> {
    core_toggle_mod(&portable_root(), &file_name, enabled)
}

#[tauri::command]
fn import_mod_dll(src_path: String) -> Result<ModItemInfo, String> {
    import_mod_file(&portable_root(), &PathBuf::from(src_path))
}

#[tauri::command]
fn remove_mod(file_name: String) -> Result<(), String> {
    core_remove_mod(&portable_root(), &file_name)
}

#[tauri::command]
async fn check_viper_latest() -> Result<String, String> {
    check_viper_latest_tag().await
}

#[tauri::command]
fn read_controls() -> Result<BTreeMap<String, String>, String> {
    core_read_controls(&portable_root())
}

#[tauri::command]
fn save_controls(updates: BTreeMap<String, String>) -> Result<(), String> {
    core_save_controls(&portable_root(), updates)
}

#[tauri::command]
fn read_log_tail(file_name: String, max_lines: Option<usize>) -> LogTailInfo {
    core_read_log_tail(&portable_root(), &file_name, max_lines.unwrap_or(200))
}

#[tauri::command]
fn create_bug_report() -> Result<String, String> {
    let snap = platform::detect_system_snapshot();
    let hw_json = serde_json::to_string_pretty(&snap).unwrap_or_else(|_| "{}".to_string());
    create_lightweight_bug_report(&portable_root(), &hw_json)
}

#[tauri::command]
fn list_bench_runs() -> Vec<BenchRunSummary> {
    core_list_bench_runs(&portable_root())
}

#[tauri::command]
fn submit_feedback(message: String) -> Result<FeedbackPackResult, String> {
    let root = portable_root();
    let cfg = core_load_config(&root);
    let snap = platform::detect_system_snapshot();
    let installed_tag = installed_build_tag(&root);
    let ov_map = core::launcher::active_overrides(&cfg);
    let ov_count = ov_map.len();
    let hw_json = serde_json::to_string_pretty(&snap).unwrap_or_else(|_| "{}".to_string());

    // Resolve effective display mode (windowed / borderless / fullscreen) and game resolution.
    let title_dir = root.join("data").join(core::saves::SAVE_TITLE_ID);
    let ini_secs = core::ini::read_ini_sections(&title_dir.join("settings.ini")).unwrap_or_default();
    let menu_secs = core::ini::read_ini_sections(&title_dir.join("menu_style.ini")).unwrap_or_default();
    let get_ini = |k: &str| -> Option<String> {
        ov_map
            .get(k)
            .cloned()
            .or_else(|| ini_secs.get("picture").and_then(|s| s.get(k)).cloned())
            .or_else(|| ini_secs.get("").and_then(|s| s.get(k)).cloned())
            .or_else(|| menu_secs.get("").and_then(|s| s.get(k)).cloned())
    };
    let display_mode = if let Some(wm) = get_ini("window_mode") {
        wm
    } else if let Some(dm) = get_ini("display_mode") {
        dm
    } else if get_ini("fullscreen")
        .map(|f| matches!(f.to_ascii_lowercase().as_str(), "on" | "1" | "true"))
        .unwrap_or(false)
    {
        "fullscreen".to_string()
    } else {
        "windowed (default)".to_string()
    };
    let game_res = get_ini("resolution").unwrap_or_else(|| {
        core::presets::find_preset(&cfg.active_preset)
            .and_then(|p| p.env_vars.get("LARP_RESOLUTION").cloned())
            .unwrap_or_else(|| "auto / preset default".to_string())
    });
    let monitor_str = if snap.monitor_width > 0 && snap.monitor_height > 0 {
        if snap.monitor_refresh_hz > 0 {
            format!("{}x{} @ {} Hz", snap.monitor_width, snap.monitor_height, snap.monitor_refresh_hz)
        } else {
            format!("{}x{}", snap.monitor_width, snap.monitor_height)
        }
    } else {
        "Unknown".to_string()
    };

    let mut lines = vec![
        format!("- **Launcher Next:** v{}", snap.launcher_version),
        format!(
            "- **ButterCream Build:** {}",
            if installed_tag.is_empty() { "not installed" } else { &installed_tag }
        ),
        format!("- **Active Preset:** `{}` (+{} overrides)", cfg.active_preset, ov_count),
        format!("- **Monitor:** {monitor_str}"),
        format!("- **Display Mode:** {display_mode} | **Game Resolution:** {game_res}"),
        format!("- **OS:** {}", snap.os_label),
        format!("- **CPU:** {} ({} threads)", snap.cpu_name, snap.logical_threads),
        format!(
            "- **GPU:** {} ({:.1} GB VRAM)",
            snap.gpu.name,
            snap.gpu.dedicated_vram_mb as f64 / 1024.0
        ),
        format!("- **RAM:** {:.1} GB", snap.ram_total_gb),
    ];
    for c in &snap.pc_health_checks {
        lines.push(format!("- **{}:** [{}] {}", c.name, c.status.to_ascii_uppercase(), c.value));
    }
    if cfg.custom_build_enabled {
        let cb = resolve_custom_build(&root, true, &cfg.custom_build_dir);
        lines.push(format!("- **Custom Local Build:** {} ({})", cb.short_badge, cb.message));
        if !cb.agility_mismatch_note.is_empty() {
            lines.push(format!("- **Custom Agility SDK Note:** {}", cb.agility_mismatch_note));
        }
    }
    let summary_md = lines.join("\n");
    pack_feedback_and_build_issue(&root, &message, &hw_json, &summary_md)
}

#[tauri::command]
fn render_hdr_preview(params: HdrRenderParams) -> HdrPreviewOutput {
    core_render_hdr(&params)
}

#[tauri::command]
fn scan_dlss_nr() -> DlssNrStatus {
    core_scan_dlss_nr(&portable_root())
}

#[tauri::command]
fn import_dlss_nr(src_path: String) -> Result<String, String> {
    core_import_dlss_nr(&portable_root(), &PathBuf::from(src_path))
}

#[tauri::command]
async fn check_vise_catalog() -> Result<ViseCatalogInfo, String> {
    core_check_vise().await
}

#[tauri::command]
async fn check_next_update() -> Result<NextReleaseCheck, String> {
    core_check_next_prerelease().await
}

#[tauri::command]
async fn apply_next_update(asset_url: String) -> Result<String, String> {
    core_apply_next_update(&portable_root(), &asset_url).await
}

#[tauri::command]
fn list_lhdr_files() -> Vec<LhdrFileInfo> {
    core_list_lhdr(&portable_root())
}

#[tauri::command]
fn save_hdr_settings(tonemap: String, peak_nits: u32, paper_white_nits: u32) -> Result<(), String> {
    core_save_hdr(&portable_root(), &tonemap, peak_nits, paper_white_nits)
}

#[tauri::command]
fn run_pc_fix(op: String) -> Result<String, String> {
    trigger_self_elevated_admin_task(&op)
}

#[tauri::command]
fn open_folder_native(path: String) -> Result<(), String> {
    let p = PathBuf::from(&path);
    if !p.is_dir() && !p.is_file() {
        return Err(format!("Path does not exist: {path}"));
    }
    #[cfg(windows)]
    {
        use windows::core::PCWSTR;
        use windows::Win32::UI::Shell::ShellExecuteW;
        use windows::Win32::UI::WindowsAndMessaging::SW_SHOWNORMAL;
        let verb: Vec<u16> = "open\0".encode_utf16().collect();
        let target: Vec<u16> = path.encode_utf16().chain(std::iter::once(0)).collect();
        unsafe {
            ShellExecuteW(
                None,
                PCWSTR(verb.as_ptr()),
                PCWSTR(target.as_ptr()),
                PCWSTR::null(),
                PCWSTR::null(),
                SW_SHOWNORMAL,
            );
        }
        Ok(())
    }
    #[cfg(not(windows))]
    {
        std::process::Command::new("xdg-open")
            .arg(&path)
            .spawn()
            .map(|_| ())
            .map_err(|e| e.to_string())
    }
}

pub fn compute_auto_ui_scale(work_w: f64, work_h: f64) -> f64 {
    if work_w <= 0.0 || work_h <= 0.0 {
        return 1.0;
    }
    if work_w < 1300.0 || work_h < 720.0 {
        0.80
    } else if work_w < 1400.0 || work_h < 810.0 {
        0.85
    } else if work_w < 1560.0 || work_h < 920.0 {
        0.90
    } else {
        1.0
    }
}

pub fn resolve_ui_scale(mode: &str, work_w: f64, work_h: f64) -> f64 {
    let clean = mode.trim().to_ascii_lowercase();
    if clean.is_empty() || clean == "auto" {
        return compute_auto_ui_scale(work_w, work_h);
    }
    match clean.parse::<f64>() {
        Ok(v) if v.is_finite() => v.clamp(0.70, 1.50),
        _ => compute_auto_ui_scale(work_w, work_h),
    }
}

pub fn compute_fitted_window_rect(work_x: f64, work_y: f64, work_w: f64, work_h: f64) -> (f64, f64, f64, f64) {
    if work_w <= 0.0 || work_h <= 0.0 {
        return (work_x, work_y, 1440.0, 920.0);
    }
    let w = (work_w - 16.0).max(work_w.min(860.0)).clamp(work_w.min(860.0), 1440.0).min(work_w);
    let h = (work_h - 16.0).max(work_h.min(540.0)).clamp(work_h.min(540.0), 920.0).min(work_h);
    let x = work_x + ((work_w - w) * 0.5).max(0.0);
    let y = work_y + ((work_h - h) * 0.5).max(0.0);
    (x.round(), y.round(), w.round(), h.round())
}

fn monitor_work_area_logical(window: &WebviewWindow) -> Option<(f64, f64, f64, f64)> {
    let mon = window.current_monitor().ok()??;
    let scale = mon.scale_factor();
    if scale <= 0.0 {
        return None;
    }
    let wa = mon.work_area();
    Some((
        wa.position.x as f64 / scale,
        wa.position.y as f64 / scale,
        wa.size.width as f64 / scale,
        wa.size.height as f64 / scale,
    ))
}

#[tauri::command]
fn set_ui_scale(window: WebviewWindow, mode: String) -> Result<f64, String> {
    let (ww, wh) = monitor_work_area_logical(&window)
        .map(|(_, _, w, h)| (w, h))
        .unwrap_or((1920.0, 1080.0));
    let factor = resolve_ui_scale(&mode, ww, wh);
    window.set_zoom(factor).map_err(|e| e.to_string())?;
    Ok(factor)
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
    cleanup_old_exe();
    tauri::Builder::default()
        .manage(RunningProcessState::default())
        .setup(|app| {
            if let Some(window) = app.get_webview_window("main") {
                let cfg = core_load_config(&portable_root());
                if let Some((wx, wy, ww, wh)) = monitor_work_area_logical(&window) {
                    if ww < 1480.0 || wh < 960.0 {
                        let (x, y, w, h) = compute_fitted_window_rect(wx, wy, ww, wh);
                        let _ = window.set_size(tauri::LogicalSize::new(w, h));
                        let _ = window.set_position(tauri::LogicalPosition::new(x, y));
                    }
                    let zoom = resolve_ui_scale(&cfg.ui_scale, ww, wh);
                    let _ = window.set_zoom(zoom);
                } else {
                    let zoom = resolve_ui_scale(&cfg.ui_scale, 1920.0, 1080.0);
                    let _ = window.set_zoom(zoom);
                }
                let _ = platform::apply_window_surface(&window, BackdropMode::Auto, true);
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            get_system_snapshot,
            get_runtime_readiness,
            get_config,
            save_config,
            get_presets,
            set_preset_override,
            reset_preset_override,
            reset_all_preset_overrides,
            create_custom_preset,
            delete_custom_preset,
            export_bc1_code,
            import_bc1_code,
            create_profile,
            switch_profile,
            delete_profile,
            dismiss_folder_warning,
            check_shader_abi,
            get_custom_build_status,
            sync_custom_build_agility,
            check_launcher_update,
            install_viper_framework,
            apply_controls_preset,
            export_bc2_code,
            import_bc2_code,
            apply_active_preset_to_ini,
            get_settings_schema,
            estimate_preset_vram,
            estimate_effective_vram,
            check_folder_safety,
            pick_folder,
            pick_file,
            save_file_dialog,
            get_dll_packs,
            install_dll_pack,
            list_game_releases,
            check_game_release,
            install_game_release,
            launch_game_or_precompile,
            stop_running_process,
            list_saves,
            backup_saves,
            restore_save_backup,
            export_saves_zip,
            import_saves_zip,
            scan_external_saves,
            import_saves_folder,
            list_mods,
            set_viper_enabled,
            toggle_mod,
            import_mod_dll,
            remove_mod,
            check_viper_latest,
            read_controls,
            save_controls,
            read_log_tail,
            list_bench_runs,
            create_bug_report,
            submit_feedback,
            render_hdr_preview,
            scan_dlss_nr,
            import_dlss_nr,
            check_vise_catalog,
            check_next_update,
            apply_next_update,
            list_lhdr_files,
            save_hdr_settings,
            run_pc_fix,
            open_folder_native,
            set_backdrop_mode,
            set_ui_scale,
            minimize_window,
            toggle_maximize_window,
            close_window,
            open_external_url,
        ])
        .run(tauri::generate_context!())
        .expect("error while running ButterCream Launcher Next");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn computes_work_area_window_fit_and_ui_scale() {
        // 1080p @ 100% with 40px taskbar
        assert_eq!(compute_auto_ui_scale(1920.0, 1040.0), 1.0);
        // 1080p @ 125% (1536x824 work area)
        assert_eq!(compute_auto_ui_scale(1536.0, 824.0), 0.90);
        let (_, _, w125, h125) = compute_fitted_window_rect(0.0, 0.0, 1536.0, 824.0);
        assert!(w125 <= 1440.0 && h125 <= 808.0, "got {w125}x{h125}");
        // 1366x768 laptop (728px work height)
        assert_eq!(compute_auto_ui_scale(1366.0, 728.0), 0.85);
        // 1280x720 / 1080p @ 150% (680px work height)
        assert_eq!(compute_auto_ui_scale(1280.0, 680.0), 0.80);
        let (x720, y720, w720, h720) = compute_fitted_window_rect(0.0, 40.0, 1280.0, 680.0);
        assert!(w720 <= 1264.0 && h720 <= 664.0 && y720 >= 40.0, "got ({x720},{y720}) {w720}x{h720}");
        // Manual override + clamp
        assert_eq!(resolve_ui_scale("0.90", 1920.0, 1040.0), 0.90);
        assert_eq!(resolve_ui_scale("9.9", 1920.0, 1040.0), 1.50);
        assert_eq!(resolve_ui_scale("bad", 1280.0, 680.0), 0.80);
    }
}
