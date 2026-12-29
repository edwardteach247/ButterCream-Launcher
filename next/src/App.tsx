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
  StopCircle,
  Wrench,
  X,
  Zap,
} from "lucide-react";
import cupcakeSvg from "./assets/buttercream-cupcake.svg";
import {
  applyBackdropMode,
  dismissFolderWarning,
  fetchConfig,
  fetchPresets,
  fetchReadiness,
  fetchSystemSnapshot,
  isTauriRuntime,
  launchGameOrPrecompile,
  listenProcessLog,
  openFolderNative,
  openSafeExternal,
  persistConfig,
  stopRunningProcess,
  windowClose,
  windowMinimize,
  windowToggleMaximize,
} from "./bridge";
import { EasyModeView } from "./components/EasyModeView";
import { ModsView } from "./components/ModsView";
import { PresetWorkbench } from "./components/PresetWorkbench";
import { SetupView } from "./components/SetupView";
import { ThemePicker } from "./components/ThemePicker";
import { ToolsView } from "./components/ToolsView";
import {
  BackdropMode,
  DEFAULT_CONFIG,
  FALLBACK_PRESETS,
  FALLBACK_SNAPSHOT,
  LauncherNextConfig,
  NavTabId,
  PresetDefinition,
  RuntimeReadiness,
  SystemSnapshot,
  THEMES,
  ThemeId,
} from "./types";

const NAV_ITEMS: { id: NavTabId; label: string; icon: typeof Play }[] = [
  { id: "play", label: "Play", icon: Play },
  { id: "presets", label: "Presets", icon: SlidersHorizontal },
  { id: "setup", label: "Setup", icon: Download },
  { id: "mods", label: "Mods", icon: Puzzle },
  { id: "tools", label: "Tools", icon: Wrench },
  { id: "easymode", label: "Easy Mode", icon: Sparkles },
];

export function App() {
  const [snapshot, setSnapshot] = useState<SystemSnapshot>(FALLBACK_SNAPSHOT);
  const [cfg, setCfg] = useState<LauncherNextConfig>(DEFAULT_CONFIG);
  const [presets, setPresets] = useState<PresetDefinition[]>(FALLBACK_PRESETS);
  const [readiness, setReadiness] = useState<RuntimeReadiness>({
    portableRoot: "",
    gameDirValid: false,
    gameExeInstalled: false,
    installedExeName: "",
    installedTag: "",
    coreDllsReady: false,
    runningPid: null,
    runningMode: null,
  });
  const [activeTab, setActiveTab] = useState<NavTabId>("play");
  const [effectiveSurface, setEffectiveSurface] = useState<BackdropMode>("frosted");
  const [isIdle, setIsIdle] = useState(false);
  const [isMaximized, setIsMaximized] = useState(false);
  const [statusToast, setStatusToast] = useState<string | null>(null);
  const [liveLines, setLiveLines] = useState<string[]>([]);
  const [showLiveDrawer, setShowLiveDrawer] = useState(false);

  const activeTheme = useMemo(
    () => THEMES.find((t) => t.id === cfg.theme) ?? THEMES[0],
    [cfg.theme]
  );

  const refreshReadiness = () => {
    fetchReadiness().then(setReadiness).catch(() => {});
  };

  useEffect(() => {
    document.documentElement.dataset.theme = cfg.theme;
  }, [cfg.theme]);

  useEffect(() => {
    const prefersReduced =
      typeof window !== "undefined" &&
      window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;

    Promise.all([
      fetchSystemSnapshot(),
      fetchConfig(),
      fetchPresets(),
      fetchReadiness(),
    ]).then(([snap, loadedCfg, loadedPresets, ready]) => {
      setSnapshot(snap);
      setPresets(loadedPresets);
      setReadiness(ready);
      const nextCfg: LauncherNextConfig = {
        ...loadedCfg,
        backdropMode: prefersReduced ? "lite" : loadedCfg.backdropMode,
      };
      setCfg(nextCfg);
      setEffectiveSurface(
        prefersReduced ? "lite" : snap.recommendedBackdrop
      );
      if (isTauriRuntime() && !loadedCfg.easyModeDone && (!ready.gameDirValid || !ready.gameExeInstalled)) {
        setActiveTab("easymode");
      }
    });

    let unsub: (() => void) | undefined;
    listenProcessLog((ev) => {
      setLiveLines((prev) => [...prev.slice(-149), ev.line]);
      if (ev.done) {
        refreshReadiness();
        flashToast(
          `${ev.mode === "precompile" ? "Precompile" : "Game"} exited (code ${ev.exitCode ?? "?"}).`
        );
      }
    }).then((fn) => {
      unsub = fn;
    });
    return () => {
      if (unsub) unsub();
    };
  }, []);

  useEffect(() => {
    applyBackdropMode(cfg.backdropMode, activeTheme.dark).then((applied) => {
      setEffectiveSurface(applied);
    });
  }, [cfg.backdropMode, activeTheme.dark]);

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
    }, 3600);
  };

  const updateCfg = async (patch: Partial<LauncherNextConfig>, toast?: string) => {
    const optimistic = { ...cfg, ...patch };
    setCfg(optimistic);
    if (isTauriRuntime()) {
      try {
        const saved = await persistConfig(optimistic);
        setCfg(saved);
      } catch (e) {
        flashToast(`Save failed: ${String(e)}`);
      }
    }
    if (toast) flashToast(toast);
  };

  const handleSelectTheme = (id: ThemeId) => {
    const def = THEMES.find((t) => t.id === id);
    void updateCfg({ theme: id }, def ? `Theme: ${def.label}` : undefined);
  };

  const handleSelectPreset = (id: string, isCustom: boolean) => {
    if (isCustom) {
      void updateCfg({ activeCustomPresetId: id }, "Selected custom preset.");
    } else {
      void updateCfg(
        { activePreset: id, activeCustomPresetId: "" },
        `Preset: ${presets.find((p) => p.id === id)?.name ?? id}`
      );
    }
  };

  const handleLaunch = async (mode: "game" | "precompile") => {
    if (!isTauriRuntime()) {
      flashToast("Run ButterCream-Launcher-Next.exe to launch or precompile.");
      return;
    }
    try {
      setLiveLines([]);
      setShowLiveDrawer(true);
      const pid = await launchGameOrPrecompile(mode);
      refreshReadiness();
      flashToast(`Started ${mode} (PID ${pid}).`);
    } catch (e) {
      flashToast(String(e));
    }
  };

  const handleStop = async () => {
    try {
      await stopRunningProcess();
      refreshReadiness();
      flashToast("Stopped running process.");
    } catch (e) {
      flashToast(String(e));
    }
  };

  const activeCustom = cfg.customPresets.find(
    (c) => c.id === cfg.activeCustomPresetId
  );
  const activePresetObj =
    presets.find((p) => p.id === (activeCustom ? activeCustom.basePreset : cfg.activePreset)) ??
    presets[5] ??
    presets[0];
  const activeOvCount = Object.keys(
    activeCustom
      ? activeCustom.overrides
      : cfg.presetOverrides[cfg.activePreset] || {}
  ).length;

  const gpuVramGb = snapshot.gpu.dedicatedVramMb / 1024;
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
    activePresetObj.id === "ingame" ? 0 : vramByPreset.get(activePresetObj.id) ?? 8.1;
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
      ? "F10 owns VRAM"
      : gpuVramGb <= 0
      ? `Est. ${activeEstGb.toFixed(1)} GB`
      : `${activeEstGb.toFixed(1)} / ${gpuVramGb.toFixed(1)} GB`;

  const surfaceBadgeText =
    effectiveSurface === "mica"
      ? "Win11 Mica"
      : effectiveSurface === "acrylic"
      ? "Win11 Acrylic"
      : effectiveSurface === "lite"
      ? "Lite Surface"
      : "Frosted Espresso";

  const canLaunch = readiness.gameDirValid && readiness.gameExeInstalled;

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
            v{snapshot.launcherVersion}
          </span>
          <span className="hidden md:inline-flex items-center gap-1 font-mono text-[10px] px-2 py-0.5 rounded-full bg-[var(--surface)] text-[var(--fg-muted)] border border-[var(--border)] pointer-events-none">
            <Layers className="w-3 h-3 text-[var(--accent)]" />
            {surfaceBadgeText}
          </span>
        </div>

        <div className="flex items-center gap-1.5">
          <button
            onClick={() =>
              void updateCfg(
                { backdropMode: cfg.backdropMode === "lite" ? "auto" : "lite" },
                cfg.backdropMode === "lite"
                  ? "Glossy surface enabled."
                  : "Lite Surface enabled (blur & ambient animations off)."
              )
            }
            className={`px-2.5 h-7 rounded-lg text-[11px] font-semibold flex items-center gap-1.5 border cursor-pointer transition ${
              cfg.backdropMode === "lite"
                ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.55)] hover:text-[var(--fg)]"
            }`}
          >
            <Zap className="w-3.5 h-3.5" />
            {cfg.backdropMode === "lite" ? "Lite ON" : "Gloss"}
          </button>

          <ThemePicker themeId={cfg.theme} onSelect={handleSelectTheme} />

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
            onClick={() => void windowToggleMaximize().then(setIsMaximized)}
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
        <aside className="w-[180px] shrink-0 p-3 flex flex-col justify-between border-r border-[var(--glass-edge)]">
          <nav className="flex flex-col gap-1">
            {NAV_ITEMS.map((item) => {
              const Icon = item.icon;
              const selected = activeTab === item.id;
              return (
                <button
                  key={item.id}
                  onClick={() => setActiveTab(item.id)}
                  className={`w-full px-3 py-2.5 rounded-xl flex items-center gap-2.5 text-xs font-semibold cursor-pointer transition border ${
                    selected
                      ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent shadow-sm"
                      : "bg-transparent text-[var(--fg-muted)] border-transparent hover:bg-[var(--surface)] hover:text-[var(--fg)]"
                  }`}
                >
                  <Icon className="w-4 h-4" />
                  {item.label}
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
              Game: <span className={readiness.gameDirValid ? "text-[var(--ok)]" : "text-[var(--warn)]"}>{readiness.gameDirValid ? "OK" : "Set"}</span>{" "}
              · Build: <span className={readiness.gameExeInstalled ? "text-[var(--ok)]" : "text-[var(--warn)]"}>{readiness.gameExeInstalled ? "OK" : "Get"}</span>{" "}
              · DLLs: <span className={readiness.coreDllsReady ? "text-[var(--ok)]" : "text-[var(--warn)]"}>{readiness.coreDllsReady ? "OK" : "Get"}</span>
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

        <main className="flex-1 min-w-0 overflow-y-auto bc-scroll p-5">
          {activeTab === "play" && (
            <div className="space-y-4 bc-view-enter">
              {snapshot.folderIssue && (
                <div
                  className={`rounded-xl px-4 py-3 flex items-start gap-3 border text-xs ${
                    snapshot.folderIssue.severity === "block"
                      ? "bg-[var(--danger)]/15 border-[var(--danger)]/45"
                      : "bg-[var(--warn)]/12 border-[var(--warn)]/40"
                  }`}
                >
                  <AlertTriangle
                    className={`w-4 h-4 shrink-0 mt-0.5 ${
                      snapshot.folderIssue.severity === "block"
                        ? "text-[var(--danger)]"
                        : "text-[var(--warn)]"
                    }`}
                  />
                  <div className="flex-1">
                    <div className="font-bold">{snapshot.folderIssue.title}</div>
                    <div className="text-[var(--fg-muted)] mt-0.5">{snapshot.folderIssue.message}</div>
                    <div className="flex flex-wrap gap-2 mt-2">
                      <button
                        onClick={() => void openFolderNative(snapshot.folderIssue!.path)}
                        className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold cursor-pointer"
                      >
                        Open Folder
                      </button>
                      {snapshot.folderIssue.severity === "warn" && (
                        <button
                          onClick={() =>
                            void dismissFolderWarning(snapshot.folderIssue!.path).then((next) => {
                              setCfg(next);
                              setSnapshot((s) => ({ ...s, folderIssue: null }));
                              flashToast("Dismissed folder warning for this path.");
                            })
                          }
                          className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold cursor-pointer"
                        >
                          Don't warn again for this folder
                        </button>
                      )}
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
                    <div className="text-[var(--fg-muted)] mt-0.5">{snapshot.intelMicrocode.message}</div>
                  </div>
                </div>
              )}

              {/* Hero */}
              <section className="bc-glass rounded-2xl p-5 flex flex-col lg:flex-row lg:items-center justify-between gap-5">
                <div className="space-y-2.5 max-w-2xl">
                  <div className="inline-flex items-center gap-2 px-2.5 py-1 rounded-full text-[11px] font-semibold bg-[rgba(var(--accent-rgb),0.14)] text-[var(--accent)] border border-[rgba(var(--accent-rgb),0.3)]">
                    <Sparkles className="w-3.5 h-3.5" />
                    Full Parity Preview · All 10 Themes · Editable Presets
                  </div>
                  <h1 className="text-3xl font-extrabold tracking-tight leading-tight">
                    Whipped <span className="text-[var(--accent)]">ButterCream</span>{" "}
                    for <span className="text-[var(--accent-2)]">Vice City</span>
                  </h1>
                  <div className="flex flex-wrap gap-1.5 pt-0.5">
                    {THEMES.map((t) => (
                      <button
                        key={t.id}
                        onClick={() => handleSelectTheme(t.id)}
                        className={`px-2 py-1 rounded-full text-[10.5px] font-semibold flex items-center gap-1.5 border cursor-pointer transition ${
                          t.id === cfg.theme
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
                      className="relative z-10 w-28 h-28 transition-transform duration-300 hover:scale-105"
                    />
                  </div>
                </div>
              </section>

              {/* Hardware Cards */}
              <section className="grid grid-cols-1 md:grid-cols-3 gap-3">
                <div className="bc-glass rounded-xl p-3.5 space-y-1">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-1.5"><Cpu className="w-4 h-4 text-[var(--accent)]" /> GPU &amp; CPU</span>
                    <span className="font-mono text-[10px] text-[var(--ok)]">{gpuVramGb > 0 ? `${gpuVramGb.toFixed(1)} GB` : "N/A"}</span>
                  </div>
                  <div className="font-bold text-xs truncate">{snapshot.gpu.name}</div>
                  <div className="text-[10.5px] font-mono text-[var(--fg-subtle)] truncate">
                    {snapshot.cpuName}{snapshot.logicalThreads > 0 ? ` · ${snapshot.logicalThreads}T` : ""}{snapshot.ramTotalGb > 0 ? ` · ${snapshot.ramTotalGb.toFixed(0)} GB` : ""}
                  </div>
                </div>

                <div className="bc-glass rounded-xl p-3.5 space-y-1">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-1.5"><Monitor className="w-4 h-4 text-[var(--accent-2)]" /> Platform</span>
                    <span className={`inline-flex items-center gap-1 font-mono text-[10px] ${snapshot.folderIssue ? "text-[var(--warn)]" : "text-[var(--ok)]"}`}>
                      {snapshot.folderIssue ? <AlertTriangle className="w-3 h-3" /> : <FolderCheck className="w-3 h-3" />}
                      {snapshot.folderIssue ? snapshot.folderIssue.code : "Folder OK"}
                    </span>
                  </div>
                  <div className="font-bold text-xs truncate">{snapshot.osLabel}</div>
                  <div className="flex items-center justify-between text-[10.5px] font-mono text-[var(--fg-subtle)]">
                    <span className="inline-flex items-center gap-1">
                      <CheckCircle2 className={`w-3 h-3 ${snapshot.devModeEnabled ? "text-[var(--ok)]" : "text-[var(--fg-subtle)]"}`} />
                      Dev Mode {snapshot.devModeEnabled ? "ON" : "OFF"}
                    </span>
                    <span className="text-[var(--accent)]">
                      {snapshot.amdDxcCache ? `DxcCache ${snapshot.amdDxcCache.fileCount}` : surfaceBadgeText}
                    </span>
                  </div>
                </div>

                <div className="bc-glass rounded-xl p-3.5 space-y-1.5">
                  <div className="flex items-center justify-between text-xs font-semibold text-[var(--fg-muted)]">
                    <span className="flex items-center gap-1.5"><Flame className="w-4 h-4 text-[var(--accent)]" /> VRAM Budget</span>
                    <span className="font-mono text-[10.5px]" style={{ color: vramTone }}>{vramStatusLabel}</span>
                  </div>
                  <div className="h-2 w-full rounded-full bg-[var(--surface)] border border-[var(--border)] overflow-hidden">
                    <div
                      className="h-full rounded-full transition-all duration-300"
                      style={{
                        width: activePresetObj.id === "ingame" ? "100%" : `${Math.min(100, Math.max(8, vramRatio * 100))}%`,
                        background: activePresetObj.id === "ingame" ? "linear-gradient(90deg, var(--accent), var(--ok))" : vramTone,
                      }}
                    />
                  </div>
                  <div className="flex items-center justify-between text-[10px] font-mono text-[var(--fg-subtle)]">
                    <button onClick={() => void updateCfg({ perfOverlay: !cfg.perfOverlay })} className="cursor-pointer hover:text-[var(--fg)]">
                      Overlay: <span className={cfg.perfOverlay ? "text-[var(--ok)]" : ""}>{cfg.perfOverlay ? "ON" : "OFF"}</span>
                    </button>
                    <button onClick={() => void updateCfg({ precompileScope: cfg.precompileScope === "all" ? "used" : "all" })} className="cursor-pointer hover:text-[var(--fg)]">
                      Scope: <span className="text-[var(--accent)]">{cfg.precompileScope}</span>
                    </button>
                  </div>
                </div>
              </section>

              {/* All 10 Presets + Quick Customize */}
              <section className="space-y-2.5">
                <div className="flex items-center justify-between">
                  <h2 className="text-sm font-bold tracking-tight">
                    Graphics Presets{" "}
                    <span className="font-normal text-xs text-[var(--fg-muted)]">
                      ({presets.length} built-in · {cfg.customPresets.length} custom)
                    </span>
                  </h2>
                  <button
                    onClick={() => setActiveTab("presets")}
                    className="font-mono text-[10.5px] font-bold text-[var(--accent)] hover:underline cursor-pointer"
                  >
                    Customize Active Preset →
                  </button>
                </div>

                <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-2.5">
                  {presets.map((preset) => {
                    const isSel = !activeCustom && cfg.activePreset === preset.id;
                    const isRec = preset.id === snapshot.recommendedPreset;
                    const estGb = preset.id === "ingame" ? 0 : vramByPreset.get(preset.id) ?? 0;
                    const ov = Object.keys(cfg.presetOverrides[preset.id] || {}).length;
                    return (
                      <button
                        key={preset.id}
                        onClick={() => handleSelectPreset(preset.id, false)}
                        className={`text-left rounded-xl p-3 bc-glass bc-glass-interactive cursor-pointer flex flex-col justify-between gap-1.5 ${
                          preset.spanWide ? "sm:col-span-2 lg:col-span-3" : ""
                        } ${isSel ? "bc-preset-selected" : ""}`}
                      >
                        <div className="flex items-start justify-between gap-2">
                          <span className="font-bold text-xs leading-snug">{preset.name}</span>
                          <div className="flex gap-1 shrink-0">
                            {ov > 0 && (
                              <span className="font-mono text-[8.5px] font-bold px-1.5 py-0.5 rounded-full bg-[rgba(var(--accent-2-rgb),0.22)] text-[var(--accent-2)]">
                                +{ov}
                              </span>
                            )}
                            {(preset.badge || isRec) && (
                              <span
                                className={`font-mono text-[8.5px] font-bold px-1.5 py-0.5 rounded-full ${
                                  isRec
                                    ? "bg-[var(--accent)] text-[var(--accent-fg)]"
                                    : "bg-[rgba(var(--accent-2-rgb),0.18)] text-[var(--accent-2)] border border-[rgba(var(--accent-2-rgb),0.3)]"
                                }`}
                              >
                                {isRec ? "REC" : preset.badge}
                              </span>
                            )}
                          </div>
                        </div>
                        <p className="text-[10.5px] text-[var(--fg-muted)] leading-snug">{preset.tagline}</p>
                        <div className="flex items-center justify-between pt-1 border-t border-[var(--glass-edge)] font-mono text-[10px]">
                          <span className="text-[var(--accent)]">{preset.target}</span>
                          <span className="text-[var(--fg-subtle)]">
                            {preset.id === "ingame"
                              ? "F10 Free"
                              : estGb > 0
                              ? `~${estGb.toFixed(1)} GB`
                              : "Auto VRAM"}
                          </span>
                        </div>
                      </button>
                    );
                  })}
                </div>
              </section>

              {/* Live Console Output Drawer (when running precompile / game) */}
              {showLiveDrawer && liveLines.length > 0 && (
                <section className="bc-glass rounded-xl p-3 space-y-2">
                  <div className="flex items-center justify-between text-xs font-bold">
                    <span>Live Output ({readiness.runningMode || "finished"})</span>
                    <button
                      onClick={() => setShowLiveDrawer(false)}
                      className="text-[10px] text-[var(--fg-subtle)] hover:text-[var(--fg)] cursor-pointer"
                    >
                      Hide
                    </button>
                  </div>
                  <pre className="p-2.5 rounded-lg bg-[var(--bg)] border border-[var(--border)] font-mono text-[10px] text-[var(--fg-muted)] max-h-40 overflow-auto bc-scroll whitespace-pre-wrap">
                    {liveLines.join("\n")}
                  </pre>
                </section>
              )}
            </div>
          )}

          {activeTab === "presets" && (
            <PresetWorkbench
              presets={presets}
              cfg={cfg}
              onConfigChange={setCfg}
              onSelectPreset={handleSelectPreset}
              onToast={flashToast}
            />
          )}

          {activeTab === "setup" && (
            <SetupView
              cfg={cfg}
              readiness={readiness}
              onConfigChange={setCfg}
              onRefreshReadiness={refreshReadiness}
              onToast={flashToast}
            />
          )}

          {activeTab === "mods" && <ModsView onToast={flashToast} />}

          {activeTab === "tools" && (
            <ToolsView cfg={cfg} onConfigChange={setCfg} onToast={flashToast} />
          )}

          {activeTab === "easymode" && (
            <EasyModeView
              cfg={cfg}
              snapshot={snapshot}
              readiness={readiness}
              onThemeSelect={handleSelectTheme}
              onConfigChange={setCfg}
              onNavigate={setActiveTab}
              onLaunch={(m) => void handleLaunch(m)}
              onToast={flashToast}
            />
          )}
        </main>
      </div>

      {/* Sticky Bottom Launch Dock */}
      <footer className="h-[72px] shrink-0 px-5 flex items-center justify-between gap-4 border-t border-[var(--glass-edge)] bg-[rgba(var(--bg-elevated-rgb),0.78)]">
        <div className="flex items-center gap-3 min-w-0">
          <div className={`w-2.5 h-2.5 rounded-full shrink-0 ${canLaunch ? "bg-[var(--ok)]" : "bg-[var(--accent)]"}`} />
          <div className="min-w-0">
            <div className="text-xs font-bold truncate">
              {activeCustom ? activeCustom.name : activePresetObj.name}{" "}
              <span className="font-mono text-[10px] font-normal text-[var(--fg-muted)]">
                · {activePresetObj.target}{activeOvCount > 0 ? ` · +${activeOvCount} edits` : ""}
              </span>
            </div>
            <div className="text-[11px] text-[var(--fg-subtle)] truncate">
              {statusToast ??
                (canLaunch
                  ? `${readiness.installedTag || "Ready"} · ${snapshot.osLabel}`
                  : "Finish game path + build in Setup (or Easy Mode) to launch")}
            </div>
          </div>
        </div>

        <div className="flex items-center gap-2 shrink-0">
          <div className="hidden md:flex items-center rounded-xl p-0.5 bg-[var(--surface)] border border-[var(--border)] text-[10px] font-semibold">
            {(["auto", "frosted", "lite"] as BackdropMode[]).map((m) => (
              <button
                key={m}
                onClick={() => void updateCfg({ backdropMode: m }, `Surface: ${m}`)}
                className={`px-2 py-1 rounded-lg capitalize cursor-pointer transition ${
                  cfg.backdropMode === m
                    ? "bg-[var(--accent)] text-[var(--accent-fg)]"
                    : "text-[var(--fg-muted)] hover:text-[var(--fg)]"
                }`}
              >
                {m}
              </button>
            ))}
          </div>

          {readiness.runningPid ? (
            <button
              onClick={() => void handleStop()}
              className="px-5 h-11 rounded-xl bg-[var(--danger)] text-[#1a110c] font-extrabold text-xs flex items-center gap-2 cursor-pointer"
            >
              <StopCircle className="w-4 h-4" />
              STOP ({readiness.runningMode})
            </button>
          ) : (
            <>
              <button
                onClick={() => void (canLaunch ? handleLaunch("precompile") : setActiveTab("setup"))}
                className="h-11 px-4 rounded-xl bc-btn-soft font-bold text-xs flex items-center gap-1.5 cursor-pointer"
              >
                <Sparkles className="w-3.5 h-3.5 text-[var(--accent)]" />
                Precompile
              </button>
              <button
                onClick={() => void (canLaunch ? handleLaunch("game") : setActiveTab("setup"))}
                className="bc-cta px-6 h-11 rounded-xl font-extrabold text-xs tracking-wide flex items-center gap-2 cursor-pointer"
              >
                <Play className="w-4 h-4 fill-current" />
                {canLaunch ? "LAUNCH BUTTERCREAM" : "FINISH SETUP"}
              </button>
            </>
          )}
        </div>
      </footer>
    </div>
  );
}
