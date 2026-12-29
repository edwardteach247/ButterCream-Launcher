export type ThemeId =
  | "buttercream"
  | "velvet"
  | "midnight"
  | "obsidian"
  | "frosting";

export type BackdropMode = "auto" | "mica" | "acrylic" | "frosted" | "lite";

export type NavTabId =
  | "play"
  | "presets"
  | "mods"
  | "setup"
  | "tools"
  | "easymode";

export interface GpuAdapterInfo {
  name: string;
  vendor: string;
  vendorId: number;
  dedicatedVramMb: number;
  sharedVramMb: number;
  dx12TierNote: string;
}

export interface SystemSnapshot {
  launcherVersion: string;
  osFamily: string;
  osLabel: string;
  osBuild: number;
  supportsNativeMica: boolean;
  supportsNativeAcrylic: boolean;
  recommendedBackdrop: BackdropMode;
  gpu: GpuAdapterInfo;
  allGpus: GpuAdapterInfo[];
  recommendedPreset: string;
  portableRoot: string;
}

export interface PresetCardDef {
  id: string;
  name: string;
  tagline: string;
  target: string;
  estVramGb: number;
  badge?: string;
}

export const THEMES: { id: ThemeId; label: string; swatch: string; dark: boolean }[] = [
  { id: "buttercream", label: "ButterCream", swatch: "#F4C97A", dark: true },
  { id: "velvet", label: "Red Velvet", swatch: "#F06E9C", dark: true },
  { id: "midnight", label: "Vice Night", swatch: "#1E2538", dark: true },
  { id: "obsidian", label: "Obsidian", swatch: "#F5F5F5", dark: true },
  { id: "frosting", label: "Frosting", swatch: "#FAF4EC", dark: false },
];

export const PRESET_CARDS: PresetCardDef[] = [
  {
    id: "vram4gb",
    name: "4–6 GB Rescue",
    tagline: "Tight VRAM budgets & older DX12 GPUs",
    target: "1080p",
    estVramGb: 5.2,
  },
  {
    id: "maxfps",
    name: "Max FPS",
    tagline: "Fastest frame pacing, lean overhead",
    target: "1080p+",
    estVramGb: 6.8,
  },
  {
    id: "balanced",
    name: "Balanced (1440p)",
    tagline: "Sweet spot for 8–10 GB cards",
    target: "1440p",
    estVramGb: 7.9,
  },
  {
    id: "seriess",
    name: "Standard Series S",
    tagline: "Console-baseline visuals & smoothness",
    target: "1080p",
    estVramGb: 8.4,
  },
  {
    id: "seriesx",
    name: "Standard Series X",
    tagline: "High fidelity console target",
    target: "1440p",
    estVramGb: 9.9,
    badge: "Popular",
  },
  {
    id: "maxsettings",
    name: "Max Settings",
    tagline: "Full RT, textures & reflections",
    target: "1440p → 4K",
    estVramGb: 13.8,
  },
  {
    id: "ingame",
    name: "Use In-Game Menu Selections",
    tagline: "Zero launcher locks — F10 owns everything",
    target: "Unlocked",
    estVramGb: 0,
    badge: "F10 Free",
  },
];

export const FALLBACK_SNAPSHOT: SystemSnapshot = {
  launcherVersion: "3.0.0-alpha.1",
  osFamily: "web-preview",
  osLabel: "Browser Preview (non-Tauri)",
  osBuild: 0,
  supportsNativeMica: false,
  supportsNativeAcrylic: false,
  recommendedBackdrop: "frosted",
  gpu: {
    name: "Run inside Tauri desktop app for live DXGI probe",
    vendor: "Preview",
    vendorId: 0,
    dedicatedVramMb: 12288,
    sharedVramMb: 0,
    dx12TierNote: "Preview fallback (12 GB)",
  },
  allGpus: [],
  recommendedPreset: "seriesx",
  portableRoot: "",
};
