export type ThemeId =
  | "buttercream"
  | "buttercream_bright"
  | "buttercream_dark"
  | "tokyo_hc"
  | "vice_city"
  | "matrix"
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

export interface ThemeDef {
  id: ThemeId;
  label: string;
  desc: string;
  group: "current" | "classic";
  bg: string;
  accent: string;
  accent2: string;
  dark: boolean;
}

export interface GpuAdapterInfo {
  name: string;
  vendor: string;
  vendorId: number;
  dedicatedVramMb: number;
  sharedVramMb: number;
  dx12TierNote: string;
}

export interface IntelMicrocodeStatus {
  isIntelRaptorLake: boolean;
  processorName: string;
  revision: number;
  revisionHex: string;
  minSafeHex: string;
  shouldWarn: boolean;
  message: string;
}

export interface AmdDxcCacheSnapshot {
  exeName: string;
  prefixHex: string;
  cacheDir: string;
  dirExists: boolean;
  fileCount: number;
  totalBytes: number;
}

export interface PresetVramEstimate {
  presetId: string;
  gamePeakMb: number;
  osReserveMb: number;
  totalPeakMb: number;
  gpuVramMb: number;
  ratio: number;
  status: string;
  calibratedDate: string;
}

export interface FolderIssue {
  code: string;
  severity: "block" | "warn";
  title: string;
  path: string;
  message: string;
}

export interface LauncherPrefsSummary {
  found: boolean;
  prefsPath: string;
  overlayTheme: ThemeId;
  preset: string;
  pipelineMode: string;
  gameDir: string;
  savesDir: string;
  cacheDir: string;
  ignoredInstallFolderWarnPath: string;
}

export interface SystemSnapshot {
  launcherVersion: string;
  osFamily: string;
  osLabel: string;
  osBuild: number;
  supportsNativeMica: boolean;
  supportsNativeAcrylic: boolean;
  recommendedBackdrop: BackdropMode;
  cpuName: string;
  logicalThreads: number;
  ramTotalGb: number;
  devModeEnabled: boolean;
  intelMicrocode: IntelMicrocodeStatus;
  amdDxcCache: AmdDxcCacheSnapshot | null;
  gpu: GpuAdapterInfo;
  allGpus: GpuAdapterInfo[];
  recommendedPreset: string;
  vramEstimates: PresetVramEstimate[];
  portableRoot: string;
  folderIssue: FolderIssue | null;
  prefs: LauncherPrefsSummary;
}

export interface SettingSchemaEntry {
  key: string;
  env: string;
  store: string;
  default: string;
  domain: string;
  when: string;
  affects_shader_cache: boolean;
  f10_page: string;
  consumer_id: string;
}

export interface SettingsSchemaPayload {
  source: "live" | "bundled";
  schemaVersion: number;
  count: number;
  settings: SettingSchemaEntry[];
}

export interface PresetCardDef {
  id: string;
  name: string;
  tagline: string;
  target: string;
  fallbackVramGb: number;
  badge?: string;
  spanWide?: boolean;
}

/** Exact 10-theme registry from launcher/bin/themes.ps1 (6 current + 4 classic/legacy). */
export const THEMES: ThemeDef[] = [
  // Current 6 (BcThemeOrder)
  {
    id: "buttercream",
    label: "ButterCream",
    desc: "Warm espresso, gold & berry",
    group: "current",
    bg: "#120E0C",
    accent: "#F4C97A",
    accent2: "#F06E9C",
    dark: true,
  },
  {
    id: "buttercream_bright",
    label: "Bright ButterCream",
    desc: "Light warm cream & caramel",
    group: "current",
    bg: "#FBF5EB",
    accent: "#9F6510",
    accent2: "#C84B7A",
    dark: false,
  },
  {
    id: "buttercream_dark",
    label: "Dark ButterCream",
    desc: "Ultra-dark obsidian cocoa",
    group: "current",
    bg: "#0A0807",
    accent: "#E6B863",
    accent2: "#D95C88",
    dark: true,
  },
  {
    id: "tokyo_hc",
    label: "Tokyo HC",
    desc: "Indigo, cyan & sakura",
    group: "current",
    bg: "#090B12",
    accent: "#4EE1FF",
    accent2: "#FF5CA8",
    dark: true,
  },
  {
    id: "vice_city",
    label: "Vice City",
    desc: "Miami twilight blue & purple",
    group: "current",
    bg: "#0D091B",
    accent: "#38BDF8",
    accent2: "#C06BFF",
    dark: true,
  },
  {
    id: "matrix",
    label: "Matrix Green",
    desc: "CRT black & phosphor green",
    group: "current",
    bg: "#040A05",
    accent: "#00E65A",
    accent2: "#10B981",
    dark: true,
  },
  // Classic / Legacy 4 (full v2.70.x / F10 compatibility)
  {
    id: "velvet",
    label: "Red Velvet",
    desc: "Dark cocoa & berry rose",
    group: "classic",
    bg: "#140C0F",
    accent: "#F06E9C",
    accent2: "#F4C97A",
    dark: true,
  },
  {
    id: "midnight",
    label: "Vice Night",
    desc: "Deep night blue & gold",
    group: "classic",
    bg: "#0E111B",
    accent: "#F4C97A",
    accent2: "#F06E9C",
    dark: true,
  },
  {
    id: "obsidian",
    label: "Obsidian",
    desc: "Minimal charcoal & white",
    group: "classic",
    bg: "#0C0C0C",
    accent: "#F5F5F5",
    accent2: "#A3A3A3",
    dark: true,
  },
  {
    id: "frosting",
    label: "Light Frosting",
    desc: "Classic warm light cream",
    group: "classic",
    bg: "#FAF4EC",
    accent: "#9F6510",
    accent2: "#C84B7A",
    dark: false,
  },
];

export const PRESET_CARDS: PresetCardDef[] = [
  {
    id: "vram4gb",
    name: "4–6 GB Rescue",
    tagline: "Tight VRAM budgets & older DX12 GPUs",
    target: "1080p",
    fallbackVramGb: 3.0,
  },
  {
    id: "maxfps",
    name: "Max FPS",
    tagline: "Fastest frame pacing, lean overhead",
    target: "1080p+",
    fallbackVramGb: 6.3,
  },
  {
    id: "balanced",
    name: "Balanced (1440p)",
    tagline: "Sweet spot for 8–10 GB cards",
    target: "1440p",
    fallbackVramGb: 7.9,
  },
  {
    id: "seriess",
    name: "Standard Series S",
    tagline: "Console-baseline visuals & smoothness",
    target: "1080p",
    fallbackVramGb: 6.8,
  },
  {
    id: "seriesx",
    name: "Standard Series X",
    tagline: "High fidelity console target",
    target: "1440p",
    fallbackVramGb: 8.1,
    badge: "Popular",
  },
  {
    id: "maxsettings",
    name: "Max Settings",
    tagline: "Full RT, textures & reflections",
    target: "1440p → 4K",
    fallbackVramGb: 10.6,
  },
  {
    id: "ingame",
    name: "Use In-Game Menu Selections",
    tagline: "Zero launcher locks — F10 owns every setting across restarts",
    target: "Unlocked",
    fallbackVramGb: 0,
    badge: "F10 Free",
    spanWide: true,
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
  cpuName: "Run native EXE for live CPU probe",
  logicalThreads: 0,
  ramTotalGb: 0,
  devModeEnabled: false,
  intelMicrocode: {
    isIntelRaptorLake: false,
    processorName: "",
    revision: 0,
    revisionHex: "",
    minSafeHex: "0x12B",
    shouldWarn: false,
    message: "",
  },
  amdDxcCache: null,
  gpu: {
    name: "Run native EXE for live DXGI probe",
    vendor: "Preview",
    vendorId: 0,
    dedicatedVramMb: 12288,
    sharedVramMb: 0,
    dx12TierNote: "Preview fallback (12 GB)",
  },
  allGpus: [],
  recommendedPreset: "seriesx",
  vramEstimates: [],
  portableRoot: "",
  folderIssue: null,
  prefs: {
    found: false,
    prefsPath: "",
    overlayTheme: "buttercream",
    preset: "",
    pipelineMode: "precompile",
    gameDir: "",
    savesDir: "",
    cacheDir: "",
    ignoredInstallFolderWarnPath: "",
  },
};
