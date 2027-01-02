import { invoke } from "@tauri-apps/api/core";
import { listen, UnlistenFn } from "@tauri-apps/api/event";
import {
  BackdropMode,
  BenchRunSummary,
  CustomBuildStatus,
  DEFAULT_CONFIG,
  DlssNrStatus,
  DllPackStatus,
  DownloadProgressEvent,
  ExternalSaveSource,
  FeedbackPackResult,
  FALLBACK_PRESETS,
  FALLBACK_SNAPSHOT,
  GameReleaseInfo,
  GameReleaseSummary,
  HdrPreviewOutput,
  HdrRenderParams,
  LauncherNextConfig,
  LauncherUpdateInfo,
  LhdrFileInfo,
  LogTailInfo,
  ModItemInfo,
  ModsOverview,
  NextReleaseCheck,
  PresetDefinition,
  PresetVramEstimate,
  ProcessLogEvent,
  RuntimeReadiness,
  SavesOverview,
  SettingsSchemaPayload,
  ShaderAbiInfo,
  SystemSnapshot,
  ViseCatalogInfo,
} from "./types";

export function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export async function fetchSystemSnapshot(): Promise<SystemSnapshot> {
  if (!isTauriRuntime()) return FALLBACK_SNAPSHOT;
  try {
    return await invoke<SystemSnapshot>("get_system_snapshot");
  } catch {
    return FALLBACK_SNAPSHOT;
  }
}

export async function fetchReadiness(): Promise<RuntimeReadiness> {
  if (!isTauriRuntime()) {
    return {
      portableRoot: "",
      gameDirValid: false,
      gameExeInstalled: false,
      installedExeName: "",
      installedTag: "",
      coreDllsReady: false,
      runningPid: null,
      runningMode: null,
      customBuildActive: false,
      customBuildStatus: null,
    };
  }
  return invoke<RuntimeReadiness>("get_runtime_readiness");
}

export async function fetchConfig(): Promise<LauncherNextConfig> {
  if (!isTauriRuntime()) return DEFAULT_CONFIG;
  try {
    return await invoke<LauncherNextConfig>("get_config");
  } catch {
    return DEFAULT_CONFIG;
  }
}

export async function persistConfig(cfg: LauncherNextConfig): Promise<LauncherNextConfig> {
  if (!isTauriRuntime()) return cfg;
  return invoke<LauncherNextConfig>("save_config", { cfg });
}

export async function fetchPresets(): Promise<PresetDefinition[]> {
  if (!isTauriRuntime()) return FALLBACK_PRESETS;
  try {
    return await invoke<PresetDefinition[]>("get_presets");
  } catch {
    return FALLBACK_PRESETS;
  }
}

export async function setPresetOverride(presetId: string, key: string, value: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("set_preset_override", { presetId, key, value });
}

export async function resetPresetOverride(presetId: string, key: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("reset_preset_override", { presetId, key });
}

export async function resetAllPresetOverrides(presetId: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("reset_all_preset_overrides", { presetId });
}

export async function createCustomPreset(name: string, basePreset: string, overrides: Record<string, string>): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("create_custom_preset", { name, basePreset, overrides });
}

export async function deleteCustomPreset(customId: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("delete_custom_preset", { customId });
}

export async function exportBc1Code(): Promise<string> {
  return invoke<string>("export_bc1_code");
}

export async function importBc1Code(code: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("import_bc1_code", { code });
}

export async function createProfile(name: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("create_profile", { name });
}

export async function switchProfile(profileId: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("switch_profile", { profileId });
}

export async function deleteProfile(profileId: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("delete_profile", { profileId });
}

export async function dismissFolderWarning(folderPath: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("dismiss_folder_warning", { folderPath });
}

export async function checkShaderAbi(): Promise<ShaderAbiInfo> {
  return invoke<ShaderAbiInfo>("check_shader_abi");
}

export async function fetchCustomBuildStatus(
  enabled: boolean,
  customDir: string
): Promise<CustomBuildStatus> {
  return invoke<CustomBuildStatus>("get_custom_build_status", { enabled, customDir });
}

export async function syncCustomBuildAgility(customDir: string): Promise<string> {
  return invoke<string>("sync_custom_build_agility", { customDir });
}

export async function checkLauncherUpdate(): Promise<LauncherUpdateInfo> {
  return invoke<LauncherUpdateInfo>("check_launcher_update");
}

export async function installViperFramework(): Promise<string> {
  return invoke<string>("install_viper_framework");
}

export async function applyControlsPreset(mode: "classic" | "modern"): Promise<Record<string, string>> {
  return invoke<Record<string, string>>("apply_controls_preset", { mode });
}

export async function exportBc2Code(name: string, basePreset: string, overrides: Record<string, string>): Promise<string> {
  return invoke<string>("export_bc2_code", { name, basePreset, overrides });
}

export async function importBc2Code(code: string): Promise<LauncherNextConfig> {
  return invoke<LauncherNextConfig>("import_bc2_code", { code });
}

export async function applyActivePresetToIni(): Promise<string> {
  return invoke<string>("apply_active_preset_to_ini");
}

export async function fetchSettingsSchema(): Promise<SettingsSchemaPayload | null> {
  if (!isTauriRuntime()) return null;
  try {
    return await invoke<SettingsSchemaPayload>("get_settings_schema");
  } catch {
    return null;
  }
}

export async function estimateEffectiveVram(
  presetId: string,
  overrides: Record<string, string>,
  gpuVramMb: number
): Promise<PresetVramEstimate> {
  return invoke<PresetVramEstimate>("estimate_effective_vram", {
    presetId,
    overrides,
    gpuVramMb,
  });
}

export async function pickFolder(title: string): Promise<string | null> {
  if (!isTauriRuntime()) return null;
  return invoke<string | null>("pick_folder", { title });
}

export async function pickFile(title: string, extensions: string[]): Promise<string | null> {
  if (!isTauriRuntime()) return null;
  return invoke<string | null>("pick_file", { title, extensions });
}

export async function saveFileDialog(title: string, defaultName: string, extension: string): Promise<string | null> {
  if (!isTauriRuntime()) return null;
  return invoke<string | null>("save_file_dialog", { title, defaultName, extension });
}

export async function fetchDllPacks(): Promise<DllPackStatus[]> {
  if (!isTauriRuntime()) return [];
  return invoke<DllPackStatus[]>("get_dll_packs");
}

export async function installDllPack(packId: string): Promise<string> {
  return invoke<string>("install_dll_pack", { packId });
}

export async function listGameReleases(): Promise<GameReleaseSummary[]> {
  return invoke<GameReleaseSummary[]>("list_game_releases");
}

export async function checkGameRelease(tag?: string): Promise<GameReleaseInfo> {
  return invoke<GameReleaseInfo>("check_game_release", { tag: tag ?? null });
}

export async function installGameRelease(info: GameReleaseInfo): Promise<string> {
  return invoke<string>("install_game_release", { info });
}

export async function launchGameOrPrecompile(mode: "game" | "precompile" | "diag"): Promise<number> {
  return invoke<number>("launch_game_or_precompile", { mode });
}

export async function stopRunningProcess(): Promise<void> {
  return invoke<void>("stop_running_process");
}

export async function listenDownloadProgress(cb: (ev: DownloadProgressEvent) => void): Promise<UnlistenFn> {
  if (!isTauriRuntime()) return () => {};
  return listen<DownloadProgressEvent>("download-progress", (e) => cb(e.payload));
}

export async function listenProcessLog(cb: (ev: ProcessLogEvent) => void): Promise<UnlistenFn> {
  if (!isTauriRuntime()) return () => {};
  return listen<ProcessLogEvent>("process-log", (e) => cb(e.payload));
}

export async function fetchSaves(): Promise<SavesOverview> {
  return invoke<SavesOverview>("list_saves");
}

export async function backupSaves(): Promise<string> {
  return invoke<string>("backup_saves");
}

export async function restoreSaveBackup(backupName: string): Promise<void> {
  return invoke<void>("restore_save_backup", { backupName });
}

export async function exportSavesZip(destZip: string): Promise<string> {
  return invoke<string>("export_saves_zip", { destZip });
}

export async function importSavesZip(srcZip: string): Promise<number> {
  return invoke<number>("import_saves_zip", { srcZip });
}

export async function scanExternalSaves(): Promise<ExternalSaveSource[]> {
  return invoke<ExternalSaveSource[]>("scan_external_saves");
}

export async function importSavesFolder(srcPath: string): Promise<string> {
  return invoke<string>("import_saves_folder", { srcPath });
}

export async function fetchMods(): Promise<ModsOverview> {
  return invoke<ModsOverview>("list_mods");
}

export async function setViperEnabled(enabled: boolean): Promise<void> {
  return invoke<void>("set_viper_enabled", { enabled });
}

export async function toggleMod(fileName: string, enabled: boolean): Promise<void> {
  return invoke<void>("toggle_mod", { fileName, enabled });
}

export async function importModDll(srcPath: string): Promise<ModItemInfo> {
  return invoke<ModItemInfo>("import_mod_dll", { srcPath });
}

export async function removeMod(fileName: string): Promise<void> {
  return invoke<void>("remove_mod", { fileName });
}

export async function checkViperLatest(): Promise<string> {
  return invoke<string>("check_viper_latest");
}

export async function fetchControls(): Promise<Record<string, string>> {
  return invoke<Record<string, string>>("read_controls");
}

export async function persistControls(updates: Record<string, string>): Promise<void> {
  return invoke<void>("save_controls", { updates });
}

export async function fetchLogTail(fileName: "play.log" | "precompile-last.log", maxLines = 200): Promise<LogTailInfo> {
  return invoke<LogTailInfo>("read_log_tail", { fileName, maxLines });
}

export async function createBugReport(): Promise<string> {
  return invoke<string>("create_bug_report");
}

export async function listBenchRuns(): Promise<BenchRunSummary[]> {
  return invoke<BenchRunSummary[]>("list_bench_runs");
}

export async function submitFeedback(message: string): Promise<FeedbackPackResult> {
  return invoke<FeedbackPackResult>("submit_feedback", { message });
}

export async function fetchLhdrFiles(): Promise<LhdrFileInfo[]> {
  return invoke<LhdrFileInfo[]>("list_lhdr_files");
}

export async function persistHdrSettings(tonemap: string, peakNits: number, paperWhiteNits: number): Promise<void> {
  return invoke<void>("save_hdr_settings", { tonemap, peakNits, paperWhiteNits });
}

export async function renderHdrPreview(params: HdrRenderParams): Promise<HdrPreviewOutput> {
  return invoke<HdrPreviewOutput>("render_hdr_preview", { params });
}

export async function scanDlssNr(): Promise<DlssNrStatus> {
  return invoke<DlssNrStatus>("scan_dlss_nr");
}

export async function importDlssNr(srcPath: string): Promise<string> {
  return invoke<string>("import_dlss_nr", { srcPath });
}

export async function checkViseCatalog(): Promise<ViseCatalogInfo> {
  return invoke<ViseCatalogInfo>("check_vise_catalog");
}

export async function checkNextUpdate(): Promise<NextReleaseCheck> {
  return invoke<NextReleaseCheck>("check_next_update");
}

export async function applyNextUpdate(assetUrl: string): Promise<string> {
  return invoke<string>("apply_next_update", { assetUrl });
}

export async function runPcFix(
  op:
    | "devmode-on"
    | "devmode-off"
    | "tdr-raise"
    | "tdr-reset"
    | "hags-on"
    | "hags-off"
    | "pagefile-managed"
    | "hugepages-grant"
    | "hugepages-revoke"
    | "nv-heap-512"
    | "nv-heap-1024"
    | "nv-heap-2048"
    | "nv-heap-remove"
    | "restore-defaults"
): Promise<string> {
  return invoke<string>("run_pc_fix", { op });
}

export async function openFolderNative(path: string): Promise<void> {
  return invoke<void>("open_folder_native", { path });
}

export async function applyBackdropMode(mode: BackdropMode, dark: boolean): Promise<BackdropMode> {
  if (!isTauriRuntime()) return mode === "auto" ? "frosted" : mode;
  try {
    const applied = await invoke<string>("set_backdrop_mode", { mode, dark });
    return (applied as BackdropMode) || "frosted";
  } catch {
    return "frosted";
  }
}

export async function applyUiScale(mode: string): Promise<number> {
  if (!isTauriRuntime()) return 1.0;
  try {
    return await invoke<number>("set_ui_scale", { mode });
  } catch {
    return 1.0;
  }
}

export async function windowMinimize(): Promise<void> {
  if (isTauriRuntime()) await invoke("minimize_window");
}

export async function windowToggleMaximize(): Promise<boolean> {
  if (isTauriRuntime()) return await invoke<boolean>("toggle_maximize_window");
  return false;
}

export async function windowClose(): Promise<void> {
  if (isTauriRuntime()) await invoke("close_window");
}

export async function openSafeExternal(url: string): Promise<void> {
  if (isTauriRuntime()) {
    await invoke("open_external_url", { url });
  } else {
    window.open(url, "_blank", "noopener,noreferrer");
  }
}
