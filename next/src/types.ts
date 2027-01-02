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
  | "setup"
  | "mods"
  | "tools";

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
  showPrereleases: boolean;
  customBuildEnabled: boolean;
  customBuildDir: string;
}

export interface PcHealthCheck {
  id: string;
  name: string;
  status: "pass" | "warn" | "fail" | "info";
  value: string;
  detail: string;
  fixOp: string | null;
  fixLabel: string | null;
}

export interface BenchRunSummary {
  id: string;
  label: string;
  source: string;
  modifiedLocal: string;
  frames: number;
  durationS: number;
  avgFps: number;
  low1Fps: number;
  low01Fps: number;
  medMs: number;
  p99Ms: number;
  peakVramMb: number | null;
  cpuPrepMs: number | null;
}

export interface FeedbackPackResult {
  zipPath: string;
  issueUrl: string;
  markdownBody: string;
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
  rebarEnabled: boolean | null;
  monitorWidth: number;
  monitorHeight: number;
  monitorRefreshHz: number;
  pcHealthChecks: PcHealthCheck[];
}

export interface CustomPreset {
  id: string;
  name: string;
  basePreset: string;
  overrides: Record<string, string>;
}

export interface PlayerProfile {
  id: string;
  name: string;
  preset: string;
  activeCustomPresetId: string;
  theme: string;
  savesDir: string;
  customBuildEnabled?: boolean;
  customBuildDir?: string;
}

export interface LauncherNextConfig {
  schemaVersion: number;
  theme: ThemeId;
  backdropMode: BackdropMode;
  activePreset: string;
  activeCustomPresetId: string;
  pipelineMode: "precompile" | "fast";
  precompileScope: "used" | "all";
  perfOverlay: boolean;
  highPerfGpu: boolean;
  gameDir: string;
  savesDir: string;
  cacheDir: string;
  ignoredFolderWarnPath: string;
  easyModeDone: boolean;
  presetOverrides: Record<string, Record<string, string>>;
  customPresets: CustomPreset[];
  profiles: PlayerProfile[];
  activeProfileId: string;
  gameRepo: string;
  fallbackGameRepos: string[];
  showPrereleases: boolean;
  runDefaultOnce: boolean;
  liteDiagStutter: boolean;
  liteDiagGpuCrash: boolean;
  liteDiagHang: boolean;
  liteDiagCardTimesAll: boolean;
  liteDiagHeavyD3d12: boolean;
  advancedMode: boolean;
  themePicked: boolean;
  savesPromptSeen: boolean;
  upscalerPromptSeen: boolean;
  customBuildEnabled: boolean;
  customBuildDir: string;
  uiScale: string;
}

export function recommendedUpscalerId(
  vendor: string,
  vendorId: number
): "dlss" | "fsr" | "xess" | null {
  const v = vendor.toLowerCase();
  if (vendorId === 0x10de || v.includes("nvidia")) return "dlss";
  if (vendorId === 0x1002 || vendorId === 0x1022 || v.includes("amd")) return "fsr";
  if (vendorId === 0x8086 || v.includes("intel")) return "xess";
  return null;
}

export interface CustomBuildStatus {
  enabled: boolean;
  valid: boolean;
  pointsToManagedBin: boolean;
  dir: string;
  exePath: string;
  exeName: string;
  version: string;
  gitSha: string;
  builtUtc: string;
  builtLabel: string;
  sizeMb: number;
  status: "disabled" | "paused" | "missing" | "ready";
  shortBadge: string;
  message: string;
  agilityMinor: number | null;
  managedAgilityMinor: number | null;
  agilityMismatchNote: string;
}

export interface RuntimeReadiness {
  portableRoot: string;
  gameDirValid: boolean;
  gameExeInstalled: boolean;
  installedExeName: string;
  installedTag: string;
  coreDllsReady: boolean;
  runningPid: number | null;
  runningMode: string | null;
  customBuildActive: boolean;
  customBuildStatus: CustomBuildStatus | null;
}

export interface PresetDefinition {
  id: string;
  name: string;
  tagline: string;
  target: string;
  consoleArg: string | null;
  badge: string | null;
  spanWide: boolean;
  envVars: Record<string, string>;
  pictureIni: Record<string, string>;
  untestedIni: Record<string, string>;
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

export interface DllPackStatus {
  id: string;
  name: string;
  description: string;
  required: boolean;
  installed: boolean;
  filesPresent: string[];
  filesMissing: string[];
}

export interface GameReleaseSummary {
  tag: string;
  title: string;
  publishedAt: string;
  isPrerelease: boolean;
  isLatest: boolean;
  hasManifest: boolean | null;
  source: string;
  releaseUrl: string;
}

export interface GameReleaseInfo {
  tag: string;
  source: string;
  installedTag: string;
  installedExe: string;
  assetFile: string;
  assetSha256: string;
  assetSizeMb: number;
  downloadUrl: string;
  isPrerelease: boolean;
  releaseUrl: string;
}

export interface DownloadProgressEvent {
  id: string;
  label: string;
  downloadedBytes: number;
  totalBytes: number | null;
  stage: "downloading" | "verifying" | "extracting" | "done" | "error";
  message: string;
}

export interface ProcessLogEvent {
  mode: string;
  line: string;
  done: boolean;
  exitCode: number | null;
}

export interface SaveSlotInfo {
  containerName: string;
  path: string;
  mission: string;
  isManual: boolean | null;
  completionPct: number | null;
  savedLocal: string;
  sizeBytes: number;
}

export interface SaveBackupInfo {
  name: string;
  path: string;
  modifiedLocal: string;
}

export interface ExternalSaveSource {
  label: string;
  sourcePath: string;
  savesDir: string;
  slotCount: number;
  latestMission: string;
  latestPct: number | null;
  latestSavedLocal: string;
  hasStorage: boolean;
}

export interface SavesOverview {
  savesDir: string;
  backupsDir: string;
  slots: SaveSlotInfo[];
  backups: SaveBackupInfo[];
}

export interface PeExportAudit {
  isValidPe: boolean;
  hasViperHomeDir: boolean;
  hasViperLink: boolean;
  hasViperInputHook: boolean;
  hasLegacyPadHost: boolean;
  exports: string[];
}

export interface ModItemInfo {
  fileName: string;
  path: string;
  sizeBytes: number;
  enabled: boolean;
  audit: PeExportAudit;
}

export interface ModsOverview {
  viperDir: string;
  modsDir: string;
  frameworkInstalled: boolean;
  frameworkVersion: string;
  frameworkAudit: PeExportAudit | null;
  enabled: boolean;
  hasLegacyTrap: boolean;
  mods: ModItemInfo[];
}

export interface LogTailInfo {
  name: string;
  path: string;
  exists: boolean;
  lines: string[];
}

export interface LhdrFileInfo {
  name: string;
  path: string;
  sizeBytes: number;
  width: number;
  height: number;
  gameNits: number;
  peakNits: number;
}

export interface ShaderAbiInfo {
  ok: boolean;
  fingerprint: string;
  summary: string;
}

export interface LauncherUpdateInfo {
  currentVersion: string;
  latestVersion: string;
  updateAvailable: boolean;
  url: string;
}

export interface HdrRenderParams {
  path: string | null;
  tonemapper: number;
  peakNits: number;
  paperWhiteNits: number;
  exposure: number;
  highlights: number;
  shadows: number;
  contrast: number;
  saturation: number;
  blowout: number;
  hueCorrection: number;
  gradeStrength: number;
  outWidth: number;
}

export interface HdrPreviewOutput {
  width: number;
  height: number;
  sourceLabel: string;
  sourcePeakNits: number;
  sourceGameNits: number;
  bmpDataUrl: string;
}

export interface DlssNrCandidate {
  path: string;
  source: string;
  sizeMb: number;
  hasPeSecurityDir: boolean;
}

export interface DlssNrStatus {
  installed: boolean;
  installedPath: string;
  sizeMb: number;
  hasPeSecurityDir: boolean;
  candidates: DlssNrCandidate[];
}

export interface ViseCatalogInfo {
  latestVersion: string;
  source: string;
  downloadUrl: string;
  notes: string;
}

export interface NextReleaseCheck {
  currentVersion: string;
  latestNextTag: string;
  stableLatestTag: string;
  updateAvailable: boolean;
  assetUrl: string;
  releaseUrl: string;
}

export const THEMES: ThemeDef[] = [
  { id: "buttercream", label: "ButterCream", desc: "Warm espresso, gold & berry", group: "current", bg: "#120E0C", accent: "#F4C97A", accent2: "#F06E9C", dark: true },
  { id: "buttercream_bright", label: "Bright ButterCream", desc: "Light warm cream & caramel", group: "current", bg: "#FBF5EB", accent: "#9F6510", accent2: "#C84B7A", dark: false },
  { id: "buttercream_dark", label: "Dark ButterCream", desc: "Ultra-dark obsidian cocoa", group: "current", bg: "#0A0807", accent: "#E6B863", accent2: "#D95C88", dark: true },
  { id: "tokyo_hc", label: "Tokyo HC", desc: "Indigo, cyan & sakura", group: "current", bg: "#090B12", accent: "#4EE1FF", accent2: "#FF5CA8", dark: true },
  { id: "vice_city", label: "Vice City", desc: "Miami twilight blue & purple", group: "current", bg: "#0D091B", accent: "#38BDF8", accent2: "#C06BFF", dark: true },
  { id: "matrix", label: "Matrix Green", desc: "CRT black & phosphor green", group: "current", bg: "#040A05", accent: "#00E65A", accent2: "#10B981", dark: true },
  { id: "velvet", label: "Red Velvet", desc: "Dark cocoa & berry rose", group: "classic", bg: "#140C0F", accent: "#F06E9C", accent2: "#F4C97A", dark: true },
  { id: "midnight", label: "Vice Night", desc: "Deep night blue & gold", group: "classic", bg: "#0E111B", accent: "#F4C97A", accent2: "#F06E9C", dark: true },
  { id: "obsidian", label: "Obsidian", desc: "Minimal charcoal & white", group: "classic", bg: "#0C0C0C", accent: "#F5F5F5", accent2: "#A3A3A3", dark: true },
  { id: "frosting", label: "Light Frosting", desc: "Classic warm light cream", group: "classic", bg: "#FAF4EC", accent: "#9F6510", accent2: "#C84B7A", dark: false },
];

export const DEFAULT_CONFIG: LauncherNextConfig = {
  schemaVersion: 1,
  theme: "buttercream",
  backdropMode: "auto",
  activePreset: "seriesx",
  activeCustomPresetId: "",
  pipelineMode: "precompile",
  precompileScope: "used",
  perfOverlay: true,
  highPerfGpu: true,
  gameDir: "",
  savesDir: "",
  cacheDir: "",
  ignoredFolderWarnPath: "",
  easyModeDone: false,
  presetOverrides: {},
  customPresets: [],
  profiles: [],
  activeProfileId: "",
  gameRepo: "edwardteach247/ButterCream",
  fallbackGameRepos: ["https://git.gtahub.st/edwearteach247/ButterCream"],
  showPrereleases: false,
  runDefaultOnce: false,
  liteDiagStutter: true,
  liteDiagGpuCrash: true,
  liteDiagHang: true,
  liteDiagCardTimesAll: false,
  liteDiagHeavyD3d12: false,
  advancedMode: false,
  themePicked: false,
  savesPromptSeen: false,
  upscalerPromptSeen: false,
  customBuildEnabled: false,
  customBuildDir: "",
  uiScale: "auto",
};

export const FALLBACK_PRESETS: PresetDefinition[] = [
  { id: "vram4gb", name: "3–4 GB Rescue", tagline: "960×540 Ultra-Perf, RT off, Tex -3, 30 FPS", target: "540p · 30", consoleArg: "series-s", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "uma", name: "UMA / Handheld", tagline: "720p Perf, RT reduced + MinMem, Tex -1, 60 FPS", target: "720p · 60", consoleArg: "series-s", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "gtx1080", name: "GTX 1080 / Legacy", tagline: "1080p FSR 0.333x, Tex -1 / 512mb, 30 FPS", target: "1080p · 30", consoleArg: "series-s", badge: "8 GB", spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "maxfps", name: "Max FPS", tagline: "720p Ultra-Performance, half-res reflections, 144 cap", target: "720p · 144", consoleArg: "series-s", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "performance", name: "Performance", tagline: "1080p Balanced, 70% draw, 50% crowd/traffic", target: "1080p · 144", consoleArg: "series-s", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "seriess", name: "Standard Series S", tagline: "1080p console-baseline visuals", target: "1080p", consoleArg: "series-s", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "balanced", name: "Balanced (1440p)", tagline: "1440p Quality, 80% draw, 75% crowd/traffic, 60 FPS", target: "1440p · 60", consoleArg: "series-x", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "seriesx", name: "Standard Series X", tagline: "High-fidelity console target", target: "1440p–4K", consoleArg: "series-x", badge: "Popular", spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "ps5pro", name: "PS5 Pro Profile", tagline: "4K Quality, 60 FPS, FG off, high GI", target: "4K · 60", consoleArg: "series-x", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "ultra", name: "Ultra (1440p → 4K)", tagline: "4K Quality, full RT, 144 cap", target: "4K · 144", consoleArg: "series-x", badge: null, spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "maxsettings", name: "Max Settings", tagline: "4K native, full RT, BVH Ultra+, 150% densities", target: "4K Native", consoleArg: "series-x", badge: "Heavy", spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
  { id: "ingame", name: "Use In-Game Menu Selections", tagline: "Zero launcher locks — F10 owns every setting", target: "Unlocked", consoleArg: null, badge: "F10 Free", spanWide: false, envVars: {}, pictureIni: {}, untestedIni: {} },
];

export const FALLBACK_SNAPSHOT: SystemSnapshot = {
  launcherVersion: "3.0.0-alpha.17",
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
    showPrereleases: false,
    customBuildEnabled: false,
    customBuildDir: "",
  },
  rebarEnabled: null,
  monitorWidth: 0,
  monitorHeight: 0,
  monitorRefreshHz: 0,
  pcHealthChecks: [],
};
