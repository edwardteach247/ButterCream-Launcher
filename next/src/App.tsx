import { useEffect, useMemo, useState } from "react";
import {
  AlertTriangle,
  CheckCircle2,
  Cpu,
  Download,
  ExternalLink,
  Flame,
  FolderCheck,
  Layers,
  Minus,
  Monitor,
  Play,
  Puzzle,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Square,
  Wrench,
  X,
  Zap,
} from "lucide-react";
import cupcakeSvg from "./assets/buttercream-cupcake.svg";
import {
  applyBackdropMode,
  fetchSystemSnapshot,
  openSafeExternal,
  windowClose,
  windowMinimize,
  windowToggleMaximize,
} from "./bridge";
import { SchemaBrowser } from "./components/SchemaBrowser";
import { ThemePicker } from "./components/ThemePicker";
import {
  BackdropMode,
  FALLBACK_SNAPSHOT,
  NavTabId,
  PRESET_CARDS,
  SystemSnapshot,
  THEMES,
  ThemeId,
} from "./types";

const NAV_ITEMS: { id: NavTabId; label: string; icon: typeof Play; phase?: string }[] = [
  { id: "play", label: "Play", icon: Play },
  { id: "presets", label: "Presets", icon: SlidersHorizontal, phase: "Live" },
  { id: "mods", label: "Mods", icon: Puzzle, phase: "P4" },
  { id: "setup", label: "Setup", icon: Download, phase: "P2" },
  { id: "tools", label: "Tools", icon: Wrench, phase: "P4" },
  { id: "easymode", label: "Easy Mode", icon: Sparkles, phase: "P2" },
];

const ROADMAP_BY_TAB: Record<
  Exclude<NavTabId, "play" | "presets">,
  { title: string; subtitle: string; phase: string; bullets: string[] }
> = {
  mods: {
    title: "VIper / VISE Mod Manager",
    subtitle: "Native Rust PE export scanning and contained mod profiles",
    phase: "Phase 4",
    bullets: [
      "Native PE export scanner replaces PowerShell Add-Type C# compilation.",
      "Automated VIper freshness gate checking VIPER_HOME_DIR & legacy pad_host traps.",
      "Drag-and-drop mod install, profile switching, and conflict indicators.",
      "Zero execution of untrusted scripts during inspection.",
    ],
  },
  setup: {
    title: "Setup, Builds & DLLs",
    subtitle: "Failover downloader across GitHub and git.gtahub.st with ECDSA checks",
    phase: "Phase 2",
    bullets: [
      "Native reqwest + rustls streaming downloads with progress bars & SHA-256 verification.",
      "Pinned CNG ECDSA manifest signature verification + zip-slip protection.",
      "DLSS / FSR / Agility SDK DLL manager with clean side-by-side install state.",
      "Portable relative paths (game-dir, saves, cache) compatible with v2.70.x folders.",
    ],
  },
  tools: {
    title: "Diagnostics & Native Tools",
    subtitle: "Zero PowerShell, zero -EncodedCommand, zero flashing consoles",
    phase: "Phase 4",
    bullets: [
      "Native Win32 Job Object containment for game and offline shader precompiler.",
      "WebGL2/Canvas2D offline HDR (.lhdr) calibrator & interactive Controls Editor.",
      "Compare A/B benchmark PNG card generator & privacy-scrubbed Bug Report bundler.",
      "Single-UAC self-elevation (--admin-task) for pagefile, TDR, Huge Pages, NVDRS & Restore.",
    ],
  },
  easymode: {
    title: "Guided Easy Mode",
    subtitle: "Glossy first-run wizard for fresh PCs & newcomers",
    phase: "Phase 2",
    bullets: [
      "Step 1: Live theme preview across all 10 current & classic ButterCream palettes.",
      "Step 2: Safe portable folder guard (blocks Program Files / Temp / zip previews).",
      "Step 3: Game files + DLLs + GPU-matched preset + optional VIper mods.",
      "Step 4: Streaming shader precompile right into a warm, hitch-free first launch.",
    ],
  },
};

export function App() {
  const [snapshot, setSnapshot] = useState<SystemSnapshot>(FALLBACK_SNAPSHOT);
  const [activeTab, setActiveTab] = useState<NavTabId>("play");
  const [themeId, setThemeId] = useState<ThemeId>("buttercream");
  const [selectedPreset, setSelectedPreset] = useState<string>("seriesx");
  const [requestedSurface, setRequestedSurface] = useState<BackdropMode>("auto");
  const [effectiveSurface, setEffectiveSurface] = useState<BackdropMode>("frosted");
  const [isIdle, setIsIdle] = useState(false);
  const [isMaximized, setIsMaximized] = useState(false);
  const [statusToast, setStatusToast] = useState<string | null>(null);

  const activeTheme = useMemo(
    () => THEMES.find((t) => t.id === themeId) ?? THEMES[0],
    [themeId]
  );

  useEffect(() => {
    document.documentElement.dataset.theme = themeId;
  }, [themeId]);

  useEffect(() => {
    const prefersReduced =
      typeof window !== "undefined" &&
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
    if (prefersReduced) {
      setRequestedSurface("lite");
    }

    fetchSystemSnapshot().then((snap) => {
      setSnapshot(snap);
      if (snap.prefs.found && snap.prefs.overlayTheme) {
        setThemeId(snap.prefs.overlayTheme);
      }
      if (snap.prefs.found && snap.prefs.preset) {
        setSelectedPreset(snap.prefs.preset);
      } else if (snap.recommendedPreset) {
        setSelectedPreset(snap.recommendedPreset);
      }
      setEffectiveSurface(prefersReduced ? "lite" : snap.recommendedBackdrop);
    });
  }, []);

  useEffect(() => {
    applyBackdropMode(requestedSurface, activeTheme.dark).then((applied) => {
      setEffectiveSurface(applied);
    });
  }, [requestedSurface, activeTheme.dark]);

  useEffect(() => {
    const syncIdle = () => {
      setIsIdle(document.hidden || !document.hasFocus());
    };
    syncIdle();
    window.addEventListener("blur", syncIdle);
    window.addEventListener("focus", syncIdle);
    document.addEventListener("visibilitychange", syncIdle);
    return () => {
      window.removeEventListener("blur", syncIdle);
      window.removeEventListener("focus", syncIdle);
      document.removeEventListener("visibilitychange", syncIdle);
    };
  }, []);

  const flashToast = (msg: string) => {
    setStatusToast(msg);
    window.setTimeout(() => {
      setStatusToast((cur) => (cur === msg ? null : cur));
    }, 3200);
  };

  const handleSelectTheme = (id: ThemeId) => {
    const def = THEMES.find((t) => t.id === id);
    setThemeId(id);
    if (def) flashToast(`Theme: ${def.label}`);
  };

  const gpuVramGb = snapshot.gpu.dedicatedVramMb / 1024;
  const activePresetObj =
    PRESET_CARDS.find((p) => p.id === selectedPreset) ?? PRESET_CARDS[4];

  const vramByPreset = useMemo(() => {
    const m = new Map<string, number>();
    for (const est of snapshot.vramEstimates) {
      m.set(est.presetId, est.totalPeakMb / 1024);
    }
    return m;
  }, [snapshot.vramEstimates]);

  const activeEstObj = snapshot.vramEstimates.find(
    (e) => e.presetId === activePresetObj.id
  );
  const activeEstGb =
    activePresetObj.id === "ingame"
      ? 0
      : vramByPreset.get(activePresetObj.id) ?? activePresetObj.fallbackVramGb;
  const vramRatio =
    activeEstGb > 0 && gpuVramGb > 0 ? Math.min(1.25, activeEstGb / gpuVramGb) : 0;
  const vramTone =
    activePresetObj.id === "ingame"
      ? "var(--ok)"
      : activeEstObj?.status === "ok" || (!activeEstObj && vramRatio <= 0.82)
      ? "var(--ok)"
      : activeEstObj?.status === "warn" || (!activeEstObj && vramRatio <= 0.96)
      ? "var(--warn)"
      : "var(--danger)";
  const vramStatusLabel =
    activePresetObj.id === "ingame"
      ? "In-game F10 controls VRAM budget"
      : gpuVramGb <= 0
      ? `Est. ${activeEstGb.toFixed(1)} GB`
      : `${activeEstGb.toFixed(1)} / ${gpuVramGb.toFixed(1)} GB`;

  const toggleLiteSurface = () => {
    const next: BackdropMode = requestedSurface === "lite" ? "auto" : "lite";
    setRequestedSurface(next);
    flashToast(
      next === "lite"
        ? "Lite Surface enabled (blur & ambient animations off)"
        : "Glossy surface enabled (auto Win10/11 backdrop)"
    );
  };

  const handleMaximize = async () => {
    const maxed = await windowToggleMaximize();
    setIsMaximized(maxed);
  };

  const surfaceBadgeText =
    effectiveSurface === "mica"
      ? "Win11 Mica"
      : effectiveSurface === "acrylic"
      ? "Win11 Acrylic"
      : effectiveSurface === "lite"
      ? "Lite Surface"
      : "Frosted Espresso";

  return (
    <div
      className="bc-shell"
      data-surface={effectiveSurface}
      data-idle={isIdle ? "true" : "false"}
    >
      <div className="bc-top-stripe" />

      <header
        data-tauri-drag-region
        className="flex items-center justify-between px-4 h-12 shrink-0 border-b border-[var(--glass-edge)] relative z-30"
      >
        <div className="flex items-center gap-2.5 min-w-0" data-tauri-drag-region>
          <img
            src={cupcakeSvg}
            alt="ButterCream Cupcake"
            className="w-6 h-6 shrink-0 pointer-events-none"
          />
          <span className="font-bold text-sm tracking-tight truncate pointer-events-none">
            ButterCream <span className="text-[var(--accent)]">Launcher Next</span>
          </span>
          <span className="font-mono text-[10px] font-semibold px-2 py-0.5 rounded-full bg-[rgba(var(--accent-2-rgb),0.18)] text-[var(--accent-2)] border border-[rgba(var(--accent-2-rgb),0.34)] pointer-events-none">
            v{snapshot.launcherVersion} · P1
          </span>
          <span className="hidden md:inline-flex items-center gap-1 font-mono text-[10px] px-2 py-0.5 rounded-full bg-[var(--surface)] text-[var(--fg-muted)] border border-[var(--border)] pointer-events-none">
            <Layers className="w-3 h-3 text-[var(--accent)]" />
            {surfaceBadgeText}
          </span>
        </div>

        <div className="flex items-center gap-1.5">
          <button
            onClick={toggleLiteSurface}
            title="Toggle Lite Surface (disables blur & ambient animation for older GPUs)"
            className={`px-2.5 h-7 rounded-lg text-[11px] font-semibold flex items-center gap-1.5 border cursor-pointer transition ${
              requestedSurface === "lite"
                ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.55)] hover:text-[var(--fg)]"
            }`}
          >
            <Zap className="w-3.5 h-3.5" />
            {requestedSurface === "lite" ? "Lite ON" : "Gloss"}
          </button>

          <ThemePicker themeId={themeId} onSelect={handleSelectTheme} />

          <div className="w-px h-4 bg-[var(--border)] mx-1" />

          <button
            aria-label="Minimize"
            onClick={() => void windowMinimize()}
            className="w-8 h-7 rounded-lg flex items-center justify-center text-[var(--fg-muted)] hover:bg-[var(--surface-hover)] hover:text-[var(--fg)] cursor-pointer transition"
          >
            <Minus className="w-3.5 h-3.5" />
          </button>
          <button
            aria-label={isMaximized ? "Restore" : "Maximize"}
            onClick={() => void handleMaximize()}
            className="w-8 h-7 rounded-lg flex items-center justify-center text-[var(--fg-muted)] hover:bg-[var(--surface-hover)] hover:text-[var(--fg)] cursor-pointer transition"
          >
            <Square className="w-3 h-3" />
          </button>
          <button
            aria-label="Close"
            onClick={() => void windowClose()}
            className="w-8 h-7 rounded-lg flex items-center justify-center text-[var(--fg-muted)] hover:bg-[var(--danger)] hover:text-[#1a110c] cursor-pointer transition"
          >
            <X className="w-3.5 h-3.5" />
          </button>
        </div>
      </header>

      <div className="flex flex-1 min-h-0">
        <aside className="w-[184px] shrink-0 p-3 flex flex-col justify-between border-r border-[var(--glass-edge)]">
          <nav className="flex flex-col gap-1">
            {NAV_ITEMS.map((item) => {
              const Icon = item.icon;
              const selected = activeTab === item.id;
              return (
                <button
                  key={item.id}
                  onClick={() => setActiveTab(item.id)}
                  className={`w-full px-3 py-2.5 rounded-xl flex items-center justify-between text-xs font-semibold cursor-pointer transition border ${
                    selected
                      ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent shadow-sm"
                      : "bg-transparent text-[var(--fg-muted)] border-transparent hover:bg-[var(--surface)] hover:text-[var(--fg)]"
                  }`}
                >
                  <span className="flex items-center gap-2.5">
                    <Icon className="w-4 h-4" />
                    {item.label}
                  </span>
                  {item.phase && !selected && (
                    <span
                      className={`font-mono text-[9px] px-1.5 py-0.5 rounded border ${
                        item.phase === "Live"
                          ? "bg-[var(--ok)]/12 text-[var(--ok)] border-[var(--ok)]/30"
                          : "bg-[var(--surface)] text-[var(--fg-subtle)] border-[var(--border)]"
                      }`}
                    >
                      {item.phase}
                    </span>
                  )}
                </button>
              );
            })}
          </nav>

          <div className="bc-glass rounded-xl p-3 space-y-2">
            <div className="flex items-center gap-1.5 text-[11px] font-bold text-[var(--ok)]">
              <ShieldCheck className="w-3.5 h-3.5 shrink-0" />
              Native Rust · 0 PS1
            </div>
            <p className="text-[10.5px] leading-relaxed text-[var(--fg-muted)]">
              Read-only beside <span className="font-mono text-[var(--fg)]">v2.70.2</span>
              {" "}— never clobbers your existing prefs.
            </p>
            <button
              onClick={() =>
                void openSafeExternal(
                  "https://github.com/edwardteach247/ButterCream-Launcher/releases"
                )
              }
              className="w-full py-1.5 rounded-lg text-[10.5px] font-semibold flex items-center justify-center gap-1 bc-btn-soft cursor-pointer"
            >
              Releases <ExternalLink className="w-3 h-3" />
            </button>
          </div>
        </aside>

        <main className="flex-1 min-w-0 overflow-y-auto bc-scroll p-6">
          {activeTab === "play" ? (
            <div className="space-y-4 bc-view-enter">
              {/* Conditional Real Safety Alerts */}
              {snapshot.folderIssue && (
                <div
                  className={`rounded-xl px-4 py-3 flex items-start gap-3 border text-xs ${
                    snapshot.folderIssue.severity === "block"
                      ? "bg-[var(--danger)]/15 border-[var(--danger)]/45 text-[var(--fg)]"
                      : "bg-[var(--warn)]/12 border-[var(--warn)]/40 text-[var(--fg)]"
                  }`}
                >
                  <AlertTriangle
                    className={`w-4 h-4 shrink-0 mt-0.5 ${
                      snapshot.folderIssue.severity === "block"
                        ? "text-[var(--danger)]"
                        : "text-[var(--warn)]"
                    }`}
                  />
                  <div>
                    <div className="font-bold">{snapshot.folderIssue.title}</div>
                    <div className="text-[var(--fg-muted)] mt-0.5">
                      {snapshot.folderIssue.message}
                    </div>
                  </div>
                </div>
              )}

              {snapshot.intelMicrocode.shouldWarn && (
                <div className="rounded-xl px-4 py-3 flex items-start gap-3 border bg-[var(--warn)]/12 border-[var(--warn)]/40 text-xs">
                  <AlertTriangle className="w-4 h-4 shrink-0 mt-0.5 text-[var(--warn)]" />
                  <div>
                    <div className="font-bold">
                      Intel Microcode Update Recommended ({snapshot.intelMicrocode.minSafeHex}+)
                    </div>
                    <div className="text-[var(--fg-muted)] mt-0.5">
                      {snapshot.intelMicrocode.message}
                    </div>
                  </div>
                </div>
              )}

              {/* Hero Stage */}
              <section className="bc-glass rounded-2xl p-5 relative overflow-hidden">
                <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-5">
                  <div className="space-y-3 max-w-2xl">
                    <div className="inline-flex items-center gap-2 px-2.5 py-1 rounded-full text-[11px] font-semibold bg-[rgba(var(--accent-rgb),0.14)] text-[var(--accent)] border border-[rgba(var(--accent-rgb),0.3)]">
                      <Sparkles className="w-3.5 h-3.5" />
                      Phase 1 Core Live · All 10 Themes · 235-Key Schema Parity
                    </div>
                    <h1 className="text-3xl font-extrabold tracking-tight leading-tight">
                      Whipped{" "}
                      <span className="text-[var(--accent)]">ButterCream</span>{" "}
                      for{" "}
                      <span className="text-[var(--accent-2)]">Vice City</span>
                    </h1>
                    <p className="text-xs sm:text-sm text-[var(--fg-muted)] leading-relaxed">
                      Full native Rust probes, calibrated VRAM model, portable
                      folder guard, and read-only <span className="font-mono">v2.70.x</span>{" "}
                      config compatibility — zero PowerShell, zero batch files.
                    </p>
                    <div className="flex flex-wrap gap-1.5 pt-0.5">
                      {THEMES.map((t) => (
                        <button
                          key={t.id}
                          onClick={() => handleSelectTheme(t.id)}
                          className={`px-2 py-1 rounded-full text-[10.5px] font-semibold flex items-center gap-1.5 border cursor-pointer transition ${
                            t.id === themeId
                              ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                              : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.5)]"
                          }`}
                        >
                          <span
                            className="w-2 h-2 rounded-full border border-black/30"
                            style={{ backgroundColor: t.accent }}
                          />
                          {t.label}
                        </button>
                      ))}
                    </div>
                  </div>

                  <div className="flex flex-col items-center shrink-0">
                    <div className="bc-mascot-halo">
                      <img
                        src={cupcakeSvg}
                        alt="ButterCream Cupcake Emblem"
                        className="relative z-10 w-32 h-32 transition-transform duration-300 hover:scale-105"
                      />
                    </div>
                    <span className="mt-1.5 font-mono text-[10px] text-[var(--fg-subtle)]">
                      unsigned preview · signpath in P5
                    </span>
                  </div>
                </div>
              </section>

              {/* Enriched Live Hardware & Readiness Readouts */}
              <section className="grid grid-cols-1 md:grid-cols-3 gap-3.5">
                <div className="bc-glass rounded-xl p-4 space-y-1.5">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-1.5">
                      <Cpu className="w-4 h-4 text-[var(--accent)]" />
                      GPU &amp; CPU
                    </span>
                    <span className="font-mono text-[10px] text-[var(--ok)]">
                      {gpuVramGb > 0 ? `${gpuVramGb.toFixed(1)} GB VRAM` : "N/A"}
                    </span>
                  </div>
                  <div className="font-bold text-xs truncate" title={snapshot.gpu.name}>
                    {snapshot.gpu.name}
                  </div>
                  <div
                    className="text-[10.5px] font-mono text-[var(--fg-subtle)] truncate"
                    title={snapshot.cpuName}
                  >
                    {snapshot.cpuName}
                    {snapshot.logicalThreads > 0 ? ` · ${snapshot.logicalThreads}T` : ""}
                    {snapshot.ramTotalGb > 0 ? ` · ${snapshot.ramTotalGb.toFixed(0)} GB` : ""}
                  </div>
                </div>

                <div className="bc-glass rounded-xl p-4 space-y-1.5">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-1.5">
                      <Monitor className="w-4 h-4 text-[var(--accent-2)]" />
                      Platform &amp; Health
                    </span>
                    <span
                      className={`inline-flex items-center gap-1 font-mono text-[10px] ${
                        snapshot.folderIssue ? "text-[var(--warn)]" : "text-[var(--ok)]"
                      }`}
                    >
                      {snapshot.folderIssue ? (
                        <AlertTriangle className="w-3 h-3" />
                      ) : (
                        <FolderCheck className="w-3 h-3" />
                      )}
                      {snapshot.folderIssue ? snapshot.folderIssue.code : "Folder OK"}
                    </span>
                  </div>
                  <div className="font-bold text-xs truncate">{snapshot.osLabel}</div>
                  <div className="flex items-center justify-between text-[10.5px] font-mono text-[var(--fg-subtle)]">
                    <span className="inline-flex items-center gap-1">
                      <CheckCircle2
                        className={`w-3 h-3 ${
                          snapshot.devModeEnabled ? "text-[var(--ok)]" : "text-[var(--fg-subtle)]"
                        }`}
                      />
                      Dev Mode {snapshot.devModeEnabled ? "ON" : "OFF"}
                    </span>
                    <span className="text-[var(--accent)]">
                      {snapshot.amdDxcCache
                        ? `DxcCache ${snapshot.amdDxcCache.fileCount} .parc`
                        : surfaceBadgeText}
                    </span>
                  </div>
                </div>

                <div className="bc-glass rounded-xl p-4 space-y-2">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-1.5">
                      <Flame className="w-4 h-4 text-[var(--accent)]" />
                      Preset VRAM Budget
                    </span>
                    <span className="font-mono text-[10.5px]" style={{ color: vramTone }}>
                      {vramStatusLabel}
                    </span>
                  </div>
                  <div className="h-2.5 w-full rounded-full bg-[var(--surface)] border border-[var(--border)] overflow-hidden">
                    <div
                      className="h-full rounded-full transition-all duration-300"
                      style={{
                        width:
                          activePresetObj.id === "ingame"
                            ? "100%"
                            : `${Math.min(100, Math.max(8, vramRatio * 100))}%`,
                        background:
                          activePresetObj.id === "ingame"
                            ? "linear-gradient(90deg, var(--accent), var(--ok))"
                            : vramTone,
                      }}
                    />
                  </div>
                  <div className="flex items-center justify-between text-[10.5px] text-[var(--fg-subtle)] font-mono">
                    <span>
                      Rec: <span className="text-[var(--fg)]">{snapshot.recommendedPreset}</span>
                    </span>
                    <span>
                      {snapshot.prefs.found ? "v2.70 prefs synced" : "clean preview"}
                    </span>
                  </div>
                </div>
              </section>

              {/* Balanced 4+4 Preset Grid (wide unlocked F10 card fills row 2 cleanly) */}
              <section className="space-y-2.5">
                <div className="flex items-center justify-between">
                  <h2 className="text-sm font-bold tracking-tight">
                    Graphics Presets{" "}
                    <span className="font-normal text-xs text-[var(--fg-muted)]">
                      (calibrated vram-estimates.json model · includes unlocked F10 mode)
                    </span>
                  </h2>
                  <button
                    onClick={() => setActiveTab("presets")}
                    className="font-mono text-[10px] text-[var(--accent)] hover:underline cursor-pointer"
                  >
                    Inspect 235 schema keys →
                  </button>
                </div>
                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-3">
                  {PRESET_CARDS.map((preset) => {
                    const isSelected = preset.id === selectedPreset;
                    const isRec = preset.id === snapshot.recommendedPreset;
                    const estGb =
                      preset.id === "ingame"
                        ? 0
                        : vramByPreset.get(preset.id) ?? preset.fallbackVramGb;
                    return (
                      <button
                        key={preset.id}
                        onClick={() => setSelectedPreset(preset.id)}
                        className={`text-left rounded-xl p-3.5 bc-glass bc-glass-interactive cursor-pointer flex flex-col justify-between gap-2 ${
                          preset.spanWide ? "sm:col-span-2 lg:col-span-2" : ""
                        } ${isSelected ? "bc-preset-selected" : ""}`}
                      >
                        <div className="flex items-start justify-between gap-2">
                          <span className="font-bold text-xs leading-snug">
                            {preset.name}
                          </span>
                          {(preset.badge || isRec) && (
                            <span
                              className={`shrink-0 font-mono text-[9px] font-bold px-1.5 py-0.5 rounded-full ${
                                isRec
                                  ? "bg-[var(--accent)] text-[var(--accent-fg)]"
                                  : "bg-[rgba(var(--accent-2-rgb),0.18)] text-[var(--accent-2)] border border-[rgba(var(--accent-2-rgb),0.3)]"
                              }`}
                            >
                              {isRec ? "REC" : preset.badge}
                            </span>
                          )}
                        </div>
                        <p className="text-[11px] text-[var(--fg-muted)] leading-snug">
                          {preset.tagline}
                        </p>
                        <div className="flex items-center justify-between pt-1 border-t border-[var(--glass-edge)] font-mono text-[10px]">
                          <span className="text-[var(--accent)]">{preset.target}</span>
                          <span className="text-[var(--fg-subtle)]">
                            {estGb > 0 ? `~${estGb.toFixed(1)} GB total` : "F10 Free"}
                          </span>
                        </div>
                      </button>
                    );
                  })}
                </div>
              </section>
            </div>
          ) : activeTab === "presets" ? (
            <SchemaBrowser />
          ) : (
            <section className="bc-glass rounded-2xl p-6 space-y-5 bc-view-enter max-w-3xl">
              <div>
                <span className="font-mono text-[10px] font-bold px-2 py-0.5 rounded-full bg-[rgba(var(--accent-2-rgb),0.18)] text-[var(--accent-2)] border border-[rgba(var(--accent-2-rgb),0.34)]">
                  {ROADMAP_BY_TAB[activeTab].phase}
                </span>
                <h2 className="mt-2 text-2xl font-extrabold tracking-tight">
                  {ROADMAP_BY_TAB[activeTab].title}
                </h2>
                <p className="text-sm text-[var(--fg-muted)] mt-1">
                  {ROADMAP_BY_TAB[activeTab].subtitle}
                </p>
              </div>
              <ul className="space-y-2.5">
                {ROADMAP_BY_TAB[activeTab].bullets.map((line) => (
                  <li
                    key={line}
                    className="flex items-start gap-2.5 text-sm text-[var(--fg)] bg-[var(--surface)]/60 border border-[var(--glass-edge)] rounded-xl px-4 py-3"
                  >
                    <span className="w-2 h-2 rounded-full bg-[var(--accent)] mt-1.5 shrink-0" />
                    <span>{line}</span>
                  </li>
                ))}
              </ul>
              <p className="text-xs text-[var(--fg-subtle)]">
                Unimplemented tabs remain explicitly labeled until their phase
                lands. Use <strong className="text-[var(--fg)]">ButterCream Launcher v2.70.2</strong>{" "}
                side-by-side for gameplay until Phase 2.
              </p>
            </section>
          )}
        </main>
      </div>

      <footer className="h-[72px] shrink-0 px-5 flex items-center justify-between gap-4 border-t border-[var(--glass-edge)] bg-[rgba(var(--bg-elevated-rgb),0.74)]">
        <div className="flex items-center gap-3 min-w-0">
          <div className="w-2.5 h-2.5 rounded-full bg-[var(--accent)] shrink-0" />
          <div className="min-w-0">
            <div className="text-xs font-bold truncate">
              {activePresetObj.name}{" "}
              <span className="font-mono text-[10px] font-normal text-[var(--fg-muted)]">
                · {activePresetObj.target}
              </span>
            </div>
            <div className="text-[11px] text-[var(--fg-subtle)] truncate">
              {statusToast ??
                `${snapshot.osLabel} · Backdrop: ${surfaceBadgeText} · ${THEMES.length} themes loaded`}
            </div>
          </div>
        </div>

        <div className="flex items-center gap-2.5 shrink-0">
          <div className="hidden sm:flex items-center rounded-xl p-0.5 bg-[var(--surface)] border border-[var(--border)] text-[10px] font-semibold">
            {(["auto", "frosted", "lite"] as BackdropMode[]).map((m) => (
              <button
                key={m}
                onClick={() => {
                  setRequestedSurface(m);
                  flashToast(`Surface mode: ${m}`);
                }}
                className={`px-2.5 py-1 rounded-lg capitalize cursor-pointer transition ${
                  requestedSurface === m
                    ? "bg-[var(--accent)] text-[var(--accent-fg)]"
                    : "text-[var(--fg-muted)] hover:text-[var(--fg)]"
                }`}
              >
                {m}
              </button>
            ))}
          </div>

          <button
            onClick={() =>
              flashToast(
                "Phase 1 preview — game launch & failover downloads wire up in Phase 2!"
              )
            }
            className="bc-cta px-6 h-11 rounded-xl font-extrabold text-xs tracking-wide flex items-center gap-2 cursor-pointer"
          >
            <Play className="w-4 h-4 fill-current" />
            PREVIEW LAUNCH (P2)
          </button>
        </div>
      </footer>
    </div>
  );
}
