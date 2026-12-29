use crate::core::downloader::installed_game_exe;
use crate::core::ini::{write_ini_updates_atomic, write_menu_style_theme};
use crate::core::presets::find_preset;
use crate::core::saves::SAVE_TITLE_ID;
use crate::core::schema::load_settings_schema;
use crate::core::state::LauncherNextConfig;
use serde::Serialize;
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, Emitter};
use tokio::io::{AsyncBufReadExt, BufReader};
use tokio::process::Command;

#[derive(Default, Clone)]
pub struct RunningProcessState {
    pub pid: Arc<Mutex<Option<u32>>>,
    pub mode: Arc<Mutex<Option<String>>>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ProcessLogEvent {
    pub mode: String, // "game" | "precompile"
    pub line: String,
    pub done: bool,
    pub exit_code: Option<i32>,
}

pub fn active_overrides(cfg: &LauncherNextConfig) -> BTreeMap<String, String> {
    if !cfg.active_custom_preset_id.is_empty() {
        if let Some(cp) = cfg
            .custom_presets
            .iter()
            .find(|c| c.id == cfg.active_custom_preset_id)
        {
            return cp.overrides.clone();
        }
    }
    cfg.preset_overrides
        .get(&cfg.active_preset)
        .cloned()
        .unwrap_or_default()
}

pub fn effective_base_preset_id(cfg: &LauncherNextConfig) -> String {
    if !cfg.active_custom_preset_id.is_empty() {
        if let Some(cp) = cfg
            .custom_presets
            .iter()
            .find(|c| c.id == cfg.active_custom_preset_id)
        {
            return cp.base_preset.clone();
        }
    }
    cfg.active_preset.clone()
}

/// Applies the selected preset + overrides into `settings.ini` and `menu_style.ini`,
/// respecting unlocked `ingame` mode (never writes graphics locks in `ingame` mode!).
pub fn prepare_ini_and_env(root: &Path, cfg: &LauncherNextConfig) -> Result<(Vec<String>, BTreeMap<String, String>), String> {
    let data_dir = root.join("data");
    let title_dir = data_dir.join(SAVE_TITLE_ID);
    let cache_dir = if cfg.cache_dir.trim().is_empty() {
        root.join("cache")
    } else {
        PathBuf::from(&cfg.cache_dir)
    };
    let bin_dir = root.join("bin");
    std::fs::create_dir_all(&title_dir).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&cache_dir).map_err(|e| e.to_string())?;

    let _ = write_menu_style_theme(&title_dir, &cfg.theme);

    let mut env_map = BTreeMap::new();
    env_map.insert("LARP_GAME_DIR".to_string(), cfg.game_dir.clone());
    env_map.insert("LARP_DATA_DIR".to_string(), data_dir.to_string_lossy().to_string());
    env_map.insert("LARP_CACHE_DIR".to_string(), cache_dir.to_string_lossy().to_string());
    env_map.insert(
        "LARP_SHADER_REPLACE".to_string(),
        bin_dir.join("shader-replace").to_string_lossy().to_string(),
    );
    env_map.insert("LARP_OVERLAY_THEME".to_string(), cfg.theme.clone());
    env_map.insert(
        "LARP_PERF_OVERLAY".to_string(),
        if cfg.perf_overlay { "1" } else { "0" }.to_string(),
    );

    let dxc_path = bin_dir.join("dxcompiler.dll");
    if dxc_path.is_file() {
        env_map.insert("LARP_DXC_DLL".to_string(), dxc_path.to_string_lossy().to_string());
    }

    let base_id = effective_base_preset_id(cfg);
    let Some(preset) = find_preset(&base_id) else {
        return Err(format!("Unknown preset '{base_id}'."));
    };

    let mut args = Vec::new();
    if let Some(c_arg) = &preset.console_arg {
        args.push("--console".to_string());
        args.push(c_arg.clone());
        for (k, v) in &preset.env_vars {
            env_map.insert(k.clone(), v.clone());
        }
        let mut pic = preset.picture_ini.clone();
        let mut unt = preset.untested_ini.clone();
        let overrides = active_overrides(cfg);
        if !overrides.is_empty() {
            let schema = load_settings_schema(root);
            for (k, v) in overrides {
                if let Some(def) = schema.settings.iter().find(|s| s.key.eq_ignore_ascii_case(&k)) {
                    if !def.env.is_empty() && def.env.starts_with("LARP_") {
                        env_map.insert(def.env.clone(), v.clone());
                    }
                    if def.f10_page.eq_ignore_ascii_case("Advanced")
                        || def.f10_page.eq_ignore_ascii_case("Ray Tracing")
                        || def.f10_page.eq_ignore_ascii_case("Shadows")
                        || def.f10_page.eq_ignore_ascii_case("Water")
                    {
                        unt.insert(k, v);
                    } else {
                        pic.insert(k, v);
                    }
                } else {
                    pic.insert(k, v);
                }
            }
        }
        let settings_ini = title_dir.join("settings.ini");
        if !pic.is_empty() {
            write_ini_updates_atomic(&settings_ini, "picture", &pic)?;
        }
        if !unt.is_empty() {
            write_ini_updates_atomic(&settings_ini, "untested", &unt)?;
        }
    }
    Ok((args, env_map))
}

#[cfg(windows)]
fn attach_kill_on_close_job(pid: u32) -> Option<windows::Win32::Foundation::HANDLE> {
    use windows::Win32::System::JobObjects::{
        AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation,
        SetInformationJobObject, JOBOBJECT_EXTENDED_LIMIT_INFORMATION,
        JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
    };
    use windows::Win32::System::Threading::{OpenProcess, PROCESS_SET_QUOTA, PROCESS_TERMINATE};
    unsafe {
        let job = CreateJobObjectW(None, None).ok()?;
        let mut info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        let _ = SetInformationJobObject(
            job,
            JobObjectExtendedLimitInformation,
            std::ptr::addr_of!(info).cast(),
            std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32,
        );
        if let Ok(proc_h) = OpenProcess(PROCESS_SET_QUOTA | PROCESS_TERMINATE, false, pid) {
            let _ = AssignProcessToJobObject(job, proc_h);
            let _ = windows::Win32::Foundation::CloseHandle(proc_h);
        }
        Some(job)
    }
}

pub async fn spawn_managed_process(
    app: AppHandle,
    state: RunningProcessState,
    root: PathBuf,
    cfg: LauncherNextConfig,
    mode: String, // "game" | "precompile"
) -> Result<u32, String> {
    if state.pid.lock().unwrap().is_some() {
        return Err("A ButterCream process is already running.".to_string());
    }
    if cfg.game_dir.trim().is_empty()
        || !Path::new(&cfg.game_dir).join("game_scarlett_master.exe").is_file()
    {
        return Err("Game files not configured (missing game_scarlett_master.exe). Set it in Setup.".to_string());
    }
    let Some(exe) = installed_game_exe(&root) else {
        return Err("No ButterCream.exe / larp.exe installed in bin\\. Download a build in Setup.".to_string());
    };

    let (mut args, env_map) = prepare_ini_and_env(&root, &cfg)?;
    if mode == "precompile" {
        args.push("--warm".to_string());
        args.push(if cfg.precompile_scope == "all" {
            "all".to_string()
        } else {
            "used_only".to_string()
        });
    }

    let logs_dir = root.join("logs");
    let _ = std::fs::create_dir_all(&logs_dir);
    let log_file_path = logs_dir.join(if mode == "precompile" {
        "precompile-last.log"
    } else {
        "play.log"
    });

    let mut cmd = Command::new(&exe);
    cmd.current_dir(exe.parent().unwrap_or(&root));
    cmd.args(&args);
    for (k, v) in env_map {
        cmd.env(k, v);
    }
    cmd.stdout(Stdio::piped()).stderr(Stdio::piped());
    #[cfg(windows)]
    {
        cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }

    let mut child = cmd.spawn().map_err(|e| format!("Failed launching {}: {e}", exe.display()))?;
    let pid = child.id().unwrap_or(0);
    *state.pid.lock().unwrap() = Some(pid);
    *state.mode.lock().unwrap() = Some(mode.clone());

    let _ = app.emit(
        "process-log",
        ProcessLogEvent {
            mode: mode.clone(),
            line: format!("Started {} (PID {pid}) {}", exe.display(), args.join(" ")),
            done: false,
            exit_code: None,
        },
    );

    let app_clone = app.clone();
    let state_clone = state.clone();
    let mode_clone = mode.clone();
    tokio::spawn(async move {
        #[cfg(windows)]
        let _job = attach_kill_on_close_job(pid);

        let mut log_buf = String::new();
        let stdout = child.stdout.take();
        let stderr = child.stderr.take();

        if let Some(out) = stdout {
            let mut lines = BufReader::new(out).lines();
            let app_o = app_clone.clone();
            let mode_o = mode_clone.clone();
            let log_p = log_file_path.clone();
            tokio::spawn(async move {
                let mut acc = String::new();
                while let Ok(Some(line)) = lines.next_line().await {
                    acc.push_str(&line);
                    acc.push('\n');
                    let _ = app_o.emit(
                        "process-log",
                        ProcessLogEvent {
                            mode: mode_o.clone(),
                            line,
                            done: false,
                            exit_code: None,
                        },
                    );
                }
                let _ = std::fs::write(&log_p, acc);
            });
        }
        if let Some(err) = stderr {
            let mut lines = BufReader::new(err).lines();
            let app_e = app_clone.clone();
            let mode_e = mode_clone.clone();
            tokio::spawn(async move {
                while let Ok(Some(line)) = lines.next_line().await {
                    let _ = app_e.emit(
                        "process-log",
                        ProcessLogEvent {
                            mode: mode_e.clone(),
                            line: format!("[stderr] {line}"),
                            done: false,
                            exit_code: None,
                        },
                    );
                }
            });
        }

        let status = child.wait().await.ok().and_then(|s| s.code());
        log_buf.push_str(&format!("Exited with code {:?}", status));
        *state_clone.pid.lock().unwrap() = None;
        *state_clone.mode.lock().unwrap() = None;
        let _ = app_clone.emit(
            "process-log",
            ProcessLogEvent {
                mode: mode_clone,
                line: log_buf,
                done: true,
                exit_code: status,
            },
        );
    });

    Ok(pid)
}

pub fn stop_managed_process(state: &RunningProcessState) -> Result<(), String> {
    let pid_opt = *state.pid.lock().unwrap();
    let Some(pid) = pid_opt else {
        return Ok(());
    };
    #[cfg(windows)]
    unsafe {
        use windows::Win32::System::Threading::{OpenProcess, TerminateProcess, PROCESS_TERMINATE};
        if let Ok(h) = OpenProcess(PROCESS_TERMINATE, false, pid) {
            let _ = TerminateProcess(h, 1);
            let _ = windows::Win32::Foundation::CloseHandle(h);
        }
    }
    #[cfg(not(windows))]
    {
        let _ = std::process::Command::new("kill").arg(pid.to_string()).status();
    }
    *state.pid.lock().unwrap() = None;
    *state.mode.lock().unwrap() = None;
    Ok(())
}
