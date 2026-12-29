import { invoke } from "@tauri-apps/api/core";
import {
  BackdropMode,
  FALLBACK_SNAPSHOT,
  SettingsSchemaPayload,
  SystemSnapshot,
} from "./types";

function isTauriRuntime(): boolean {
  return typeof window !== "undefined" && "__TAURI_INTERNALS__" in window;
}

export async function fetchSystemSnapshot(): Promise<SystemSnapshot> {
  if (!isTauriRuntime()) {
    return FALLBACK_SNAPSHOT;
  }
  try {
    return await invoke<SystemSnapshot>("get_system_snapshot");
  } catch {
    return FALLBACK_SNAPSHOT;
  }
}

export async function fetchSettingsSchema(): Promise<SettingsSchemaPayload | null> {
  if (!isTauriRuntime()) {
    return null;
  }
  try {
    return await invoke<SettingsSchemaPayload>("get_settings_schema");
  } catch {
    return null;
  }
}

export async function applyBackdropMode(
  mode: BackdropMode,
  dark: boolean
): Promise<BackdropMode> {
  if (!isTauriRuntime()) {
    return mode === "auto" ? "frosted" : mode;
  }
  try {
    const applied = await invoke<string>("set_backdrop_mode", { mode, dark });
    return (applied as BackdropMode) || "frosted";
  } catch {
    return "frosted";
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
