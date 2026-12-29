import { useEffect, useMemo, useState } from "react";
import {
  Cpu,
  Download,
  ExternalLink,
  Flame,
  Layers,
  Minus,
  Monitor,
  Palette,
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
  { id: "presets", label: "Presets", icon: SlidersHorizontal, phase: "P3" },
  { id: "mods", label: "Mods", icon: Puzzle, phase: "P4" },
  { id: "setup", label: "Setup", icon: Download, phase: "P2" },
  { id: "tools", label: "Tools", icon: Wrench, phase: "P4" },
  { id: "easymode", label: "Easy Mode", icon: Sparkles, phase: "P2" },
];

const ROADMAP_BY_TAB: Record<
  Exclude<NavTabId, "play">,
  { title: string; subtitle: string; phase: string; bullets: string[] }
> = {
  presets: {
    title: "Preset Workbench V2",
    subtitle: "Single-source SETTINGS_SCHEMA parity directly from ButterCream",
    phase: "Phase 3",
    bullets: [
      "Zero key drift — schema JSON generated straight from ButterCream at release time.",
      "Searchable controls with instant Live / Restart / Env badges matching F10 1:1.",
      "BC1:/BC2: share codes, Player Profiles, and visual diffs from any base preset.",
      "Unlocked 'Use In-Game Menu Selections' stays completely free of launcher locks.",
    ],
  },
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
      "Step 1: Live theme preview across all 5 official ButterCream palettes.",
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
      if (snap.recommendedPreset) {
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

  const gpuVramGb = snapshot.gpu.dedicatedVramMb / 1024;
  const activePresetObj =
    PRESET_CARDS.find((p) => p.id === selectedPreset) ?? PRESET_CARDS[4];
  const vramRatio =
    activePresetObj.estVramGb > 0 && gpuVramGb > 0
      ? Math.min(1.25, activePresetObj.estVramGb / gpuVramGb)
      : 0;
  const vramTone =
    activePresetObj.id === "ingame"
      ? "var(--ok)"
      : vramRatio <= 0.78
      ? "var(--ok)"
      : vramRatio <= 0.94
      ? "var(--warn)"
      : "var(--danger)";
  const vramStatusLabel =
    activePresetObj.id === "ingame"
      ? "In-game F10 controls VRAM budget"
      : gpuVramGb <= 0
      ? `Est. ${activePresetObj.estVramGb.toFixed(1)} GB`
      : `${activePresetObj.estVramGb.toFixed(1)} / ${gpuVramGb.toFixed(1)} GB`;

  const cycleTheme = () => {
    const idx = THEMES.findIndex((t) => t.id === themeId);
    const next = THEMES[(idx + 1) % THEMES.length];
    setThemeId(next.id);
    flashToast(`Theme: ${next.label}`);
  };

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
      {/* Signature 3px Gold -> Berry Rose animated shimmer bar */}
      <div className="bc-top-stripe" />

      {/* Custom Frameless Title Bar */}
      <header
        data-tauri-drag-region
        className="flex items-center justify-between px-4 h-12 shrink-0 border-b border-[var(--glass-edge)]"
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
            v{snapshot.launcherVersion}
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

          <button
            onClick={cycleTheme}
            title="Cycle ButterCream theme"
            className="px-2.5 h-7 rounded-lg text-[11px] font-semibold flex items-center gap-1.5 bg-[var(--surface)] text-[var(--fg-muted)] border border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.55)] hover:text-[var(--fg)] cursor-pointer transition"
          >
            <span
              className="w-2.5 h-2.5 rounded-full border border-black/30"
              style={{ backgroundColor: activeTheme.swatch }}
            />
            <Palette className="w-3.5 h-3.5" />
            <span className="hidden sm:inline">{activeTheme.label}</span>
          </button>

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

      {/* Main Split Workspace */}
      <div className="flex flex-1 min-h-0">
        {/* Slim Frosted Navigation Rail */}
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
                    <span className="font-mono text-[9px] px-1.5 py-0.5 rounded bg-[var(--surface)] text-[var(--fg-subtle)] border border-[var(--border)]">
                      {item.phase}
                    </span>
                  )}
                </button>
              );
            })}
          </nav>

          {/* Compact Side-by-Side Preview Info Card */}
          <div className="bc-glass rounded-xl p-3 space-y-2">
            <div className="flex items-center gap-1.5 text-[11px] font-bold text-[var(--ok)]">
              <ShieldCheck className="w-3.5 h-3.5 shrink-0" />
              Native Rust · 0 PS1
            </div>
            <p className="text-[10.5px] leading-relaxed text-[var(--fg-muted)]">
              Preview runs side-by-side. Stable{" "}
              <span className="font-mono text-[var(--fg)]">v2.70.x</span> stays{" "}
              <span className="font-mono text-[var(--accent)]">latest</span> until
              Phase 5 parity.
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

        {/* Scrollable Content Viewport */}
        <main className="flex-1 min-w-0 overflow-y-auto bc-scroll p-6">
          {activeTab === "play" ? (
            <div className="space-y-5 bc-view-enter">
              {/* Hero Stage */}
              <section className="bc-glass rounded-2xl p-6 relative overflow-hidden">
                <div className="flex flex-col lg:flex-row lg:items-center justify-between gap-6">
                  <div className="space-y-3 max-w-2xl">
                    <div className="inline-flex items-center gap-2 px-2.5 py-1 rounded-full text-[11px] font-semibold bg-[rgba(var(--accent-rgb),0.14)] text-[var(--accent)] border border-[rgba(var(--accent-rgb),0.3)]">
                      <Sparkles className="w-3.5 h-3.5" />
                      Phase 0 Native Shell · Live DXGI Hardware Probe
                    </div>
                    <h1 className="text-3xl font-extrabold tracking-tight leading-tight">
                      Whipped{" "}
                      <span className="text-[var(--accent)]">ButterCream</span>{" "}
                      for{" "}
                      <span className="text-[var(--accent-2)]">Vice City</span>
                    </h1>
                    <p className="text-sm text-[var(--fg-muted)] leading-relaxed">
                      Zero batch shims. Zero PowerShell loaders. Native Rust +
                      WebView2 built for Windows 10 &amp; 11 across every DX12
                      GPU — with cross-platform Linux WebKitGTK hooks ready from
                      day one.
                    </p>
                    <div className="flex flex-wrap gap-2 pt-1">
                      {THEMES.map((t) => (
                        <button
                          key={t.id}
                          onClick={() => {
                            setThemeId(t.id);
                            flashToast(`Theme: ${t.label}`);
                          }}
                          className={`px-2.5 py-1 rounded-full text-[11px] font-semibold flex items-center gap-1.5 border cursor-pointer transition ${
                            t.id === themeId
                              ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                              : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.5)]"
                          }`}
                        >
                          <span
                            className="w-2 h-2 rounded-full border border-black/30"
                            style={{ backgroundColor: t.swatch }}
                          />
                          {t.label}
                        </button>
                      ))}
                    </div>
                  </div>

                  {/* Authentic Cupcake Mascot Hero */}
                  <div className="flex flex-col items-center shrink-0">
                    <div className="bc-mascot-halo">
                      <img
                        src={cupcakeSvg}
                        alt="ButterCream Cupcake Emblem"
                        className="relative z-10 w-36 h-36 transition-transform duration-300 hover:scale-105"
                      />
                    </div>
                    <span className="mt-2 font-mono text-[10px] text-[var(--fg-subtle)]">
                      unsigned preview · signpath in P5
                    </span>
                  </div>
                </div>
              </section>

              {/* Live Hardware Readout Cards */}
              <section className="grid grid-cols-1 md:grid-cols-3 gap-3.5">
                <div className="bc-glass rounded-xl p-4 space-y-1.5">
                  <div className="flex items-center gap-2 text-xs font-semibold text-[var(--fg-muted)]">
                    <Cpu className="w-4 h-4 text-[var(--accent)]" />
                    Primary DXGI Adapter
                  </div>
                  <div className="font-bold text-sm truncate" title={snapshot.gpu.name}>
                    {snapshot.gpu.name}
                  </div>
                  <div className="flex items-center justify-between text-[11px] font-mono text-[var(--fg-subtle)]">
                    <span>{snapshot.gpu.vendor}</span>
                    <span className="text-[var(--ok)]">
                      {gpuVramGb > 0 ? `${gpuVramGb.toFixed(1)} GB VRAM` : "N/A"}
                    </span>
                  </div>
                </div>

                <div className="bc-glass rounded-xl p-4 space-y-1.5">
                  <div className="flex items-center gap-2 text-xs font-semibold text-[var(--fg-muted)]">
                    <Monitor className="w-4 h-4 text-[var(--accent-2)]" />
                    Platform &amp; Surface
                  </div>
                  <div className="font-bold text-sm truncate">{snapshot.osLabel}</div>
                  <div className="flex items-center justify-between text-[11px] font-mono text-[var(--fg-subtle)]">
                    <span>{snapshot.gpu.dx12TierNote}</span>
                    <span className="text-[var(--accent)]">{surfaceBadgeText}</span>
                  </div>
                </div>

                <div className="bc-glass rounded-xl p-4 space-y-2">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-2">
                      <Flame className="w-4 h-4 text-[var(--accent)]" />
                      Preset VRAM Budget
                    </span>
                    <span className="font-mono text-[11px]" style={{ color: vramTone }}>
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
                  <div className="text-[11px] text-[var(--fg-subtle)]">
                    Recommended for this GPU:{" "}
                    <span className="font-mono text-[var(--fg)]">
                      {snapshot.recommendedPreset}
                    </span>
                  </div>
                </div>
              </section>

              {/* Scrollable Glossy Preset Selector */}
              <section className="space-y-2.5">
                <div className="flex items-center justify-between">
                  <h2 className="text-sm font-bold tracking-tight">
                    Graphics Presets{" "}
                    <span className="font-normal text-xs text-[var(--fg-muted)]">
                      (progression order · includes unlocked F10 mode)
                    </span>
                  </h2>
                  <span className="font-mono text-[10px] text-[var(--fg-subtle)]">
                    {PRESET_CARDS.length} presets
                  </span>
                </div>
                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-3">
                  {PRESET_CARDS.map((preset) => {
                    const isSelected = preset.id === selectedPreset;
                    const isRec = preset.id === snapshot.recommendedPreset;
                    return (
                      <button
                        key={preset.id}
                        onClick={() => setSelectedPreset(preset.id)}
                        className={`text-left rounded-xl p-3.5 bc-glass bc-glass-interactive cursor-pointer flex flex-col justify-between gap-2 ${
                          isSelected ? "bc-preset-selected" : ""
                        }`}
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
                            {preset.estVramGb > 0
                              ? `~${preset.estVramGb.toFixed(1)} GB`
                              : "F10 Free"}
                          </span>
                        </div>
                      </button>
                    );
                  })}
                </div>
              </section>
            </div>
          ) : (
            <section className="bc-glass rounded-2xl p-6 space-y-5 bc-view-enter max-w-3xl">
              <div className="flex items-center justify-between gap-3">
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
                Phase 0 keeps unimplemented tabs explicitly labeled instead of
                exposing fake buttons. Use{" "}
                <strong className="text-[var(--fg)]">ButterCream Launcher v2.70.2</strong>{" "}
                side-by-side for gameplay until Phase 2 ships.
              </p>
            </section>
          )}
        </main>
      </div>

      {/* Sticky Bottom Glossy Launch Dock */}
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
                `${snapshot.osLabel} · Backdrop: ${surfaceBadgeText} · Side-by-side preview`}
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
                "Phase 0 preview shell — game launch & precompile wire up in Phase 2!"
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
