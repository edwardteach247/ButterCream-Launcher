import { CSSProperties, useEffect, useMemo, useRef, useState } from "react";
import {
  AlertTriangle,
  Bug,
  CheckCircle2,
  ChevronDown,
  Cpu,
  Download,
  ExternalLink,
  Flame,
  FolderCheck,
  Layers,
  MessageSquarePlus,
  Minus,
  Monitor,
  Play,
  Puzzle,
  ShieldCheck,
  SlidersHorizontal,
  Sparkles,
  Square,
  StopCircle,
  Wand2,
  Wrench,
  X,
  Zap,
} from "lucide-react";
import { CupcakeLogo } from "./components/CupcakeLogo";
import {
  applyBackdropMode,
  applyUiScale,
  dismissFolderWarning,
  estimateEffectiveVram,
  fetchConfig,
  fetchDllPacks,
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
  submitFeedback,
  windowClose,
  windowMinimize,
  windowToggleMaximize,
} from "./bridge";
import { ModsView } from "./components/ModsView";
import { PresetWorkbench } from "./components/PresetWorkbench";
import { SetupFocusStep, SetupView } from "./components/SetupView";
import { ThemePicker } from "./components/ThemePicker";
import { ToolsView } from "./components/ToolsView";
import {
  PrecompileState,
  applyPrecompileExit,
  applyPrecompileLine,
  createInitialPrecompileState,
  formatDuration,
} from "./utils/precompileParser";
import {
  BackdropMode,
  DEFAULT_CONFIG,
  FALLBACK_PRESETS,
  FALLBACK_SNAPSHOT,
  LauncherNextConfig,
  NavTabId,
  PresetDefinition,
  PresetVramEstimate,
  RuntimeReadiness,
  SystemSnapshot,
  THEMES,
  ThemeId,
  recommendedUpscalerId,
} from "./types";

const NAV_ITEMS: { id: NavTabId; label: string; icon: typeof Play }[] = [
  { id: "play", label: "Play", icon: Play },
  { id: "presets", label: "Presets", icon: SlidersHorizontal },
  { id: "setup", label: "Setup", icon: Download },
  { id: "mods", label: "Mods", icon: Puzzle },
  { id: "tools", label: "Tools", icon: Wrench },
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
    customBuildActive: false,
    customBuildStatus: null,
  });
  const [activeTab, setActiveTab] = useState<NavTabId>("play");
  const [effectiveSurface, setEffectiveSurface] = useState<BackdropMode>("frosted");
  const [isIdle, setIsIdle] = useState(false);
  const [isMaximized, setIsMaximized] = useState(false);
  const [statusToast, setStatusToast] = useState<string | null>(null);
  const [liveLines, setLiveLines] = useState<string[]>([]);
  const [showLiveDrawer, setShowLiveDrawer] = useState(false);
  const [showLaunchMenu, setShowLaunchMenu] = useState(false);
  const [showFeedbackModal, setShowFeedbackModal] = useState(false);
  const [feedbackMsg, setFeedbackMsg] = useState("");
  const [sendingFeedback, setSendingFeedback] = useState(false);
  const [livePlayVram, setLivePlayVram] = useState<PresetVramEstimate | null>(null);
  const [showFirstBootThemes, setShowFirstBootThemes] = useState(true);
  const [setupFocusStep, setSetupFocusStep] = useState<SetupFocusStep>(null);
  const [precompileState, setPrecompileState] = useState<PrecompileState | null>(null);
  const [precompileTickNow, setPrecompileTickNow] = useState(() => Date.now());
  const [launchShimmer, setLaunchShimmer] = useState(false);
  const [dllInstalledIds, setDllInstalledIds] = useState<string[]>([]);
  const setupInitRef = useRef(false);
  const prevAllReadyRef = useRef(false);

  const refreshSnapshot = () => {
    fetchSystemSnapshot().then(setSnapshot).catch(() => {});
  };

  const diagCount =
    (cfg.liteDiagStutter ? 1 : 0) +
    (cfg.liteDiagGpuCrash ? 1 : 0) +
    (cfg.liteDiagHang ? 1 : 0) +
    (cfg.liteDiagCardTimesAll ? 1 : 0) +
    (cfg.liteDiagHeavyD3d12 ? 1 : 0);

  const healthWarnings = snapshot.pcHealthChecks.filter(
    (c) => (c.status === "warn" || c.status === "fail") && ["rebar", "devmode", "pagefile", "tdr", "ram", "ucode"].includes(c.id)
  );

  const activeTheme = useMemo(
    () => THEMES.find((t) => t.id === cfg.theme) ?? THEMES[0],
    [cfg.theme]
  );

  const refreshReadiness = () => {
    fetchReadiness().then(setReadiness).catch(() => {});
    if (isTauriRuntime()) {
      fetchDllPacks()
        .then((list) =>
          setDllInstalledIds(list.filter((d) => d.installed).map((d) => d.id))
        )
        .catch(() => {});
    }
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
      isTauriRuntime() ? fetchDllPacks().catch(() => []) : Promise.resolve([]),
    ]).then(([snap, loadedCfg, loadedPresets, ready, dllList]) => {
      setSnapshot(snap);
      setPresets(loadedPresets);
      setReadiness(ready);
      const installedIds = dllList.filter((d) => d.installed).map((d) => d.id);
      setDllInstalledIds(installedIds);
      const nextCfg: LauncherNextConfig = {
        ...loadedCfg,
        backdropMode: prefersReduced ? "lite" : loadedCfg.backdropMode,
      };
      setCfg(nextCfg);
      setShowFirstBootThemes(!nextCfg.themePicked);
      const initRecId = recommendedUpscalerId(snap.gpu.vendor, snap.gpu.vendorId);
      const initUpscalerDone =
        !isTauriRuntime() ||
        !initRecId ||
        nextCfg.upscalerPromptSeen ||
        installedIds.includes(initRecId);
      prevAllReadyRef.current =
        ready.gameDirValid &&
        ready.gameExeInstalled &&
        ready.coreDllsReady &&
        initUpscalerDone &&
        nextCfg.savesPromptSeen;
      setupInitRef.current = true;
      setEffectiveSurface(
        prefersReduced ? "lite" : snap.recommendedBackdrop
      );
      if (isTauriRuntime() && !loadedCfg.easyModeDone && !loadedCfg.activeCustomPresetId && snap.recommendedPreset && snap.gpu.dedicatedVramMb > 0) {
        setCfg({ ...nextCfg, activePreset: snap.recommendedPreset });
      }
    });

    let unsub: (() => void) | undefined;
    listenProcessLog((ev) => {
      setLiveLines((prev) => [...prev.slice(-149), ev.line]);
      if (ev.mode === "precompile") {
        setPrecompileState((cur) => {
          const base = cur ?? createInitialPrecompileState();
          return ev.done
            ? applyPrecompileExit(applyPrecompileLine(base, ev.line), ev.exitCode)
            : applyPrecompileLine(base, ev.line);
        });
      }
      if (ev.done) {
        refreshReadiness();
        if (ev.mode === "diag") {
          setShowLaunchMenu(false);
          setShowFeedbackModal(true);
          flashToast(
            `Diagnostic ButterCream exited (code ${ev.exitCode ?? "?"}) — ready to send feedback!`
          );
        } else {
          flashToast(
            `${ev.mode === "precompile" ? "Precompile" : "Game"} exited (code ${ev.exitCode ?? "?"}).`
          );
        }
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
    if (!isTauriRuntime()) return;
    void applyUiScale(cfg.uiScale || "auto");
  }, [cfg.uiScale]);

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

  const switchTab = (next: NavTabId) => {
    if (activeTab === "play" && next !== "play" && cfg.themePicked) {
      setShowFirstBootThemes(false);
    }
    setActiveTab(next);
  };

  const handleSelectTheme = (id: ThemeId) => {
    const def = THEMES.find((t) => t.id === id);
    void updateCfg({ theme: id, themePicked: true }, def ? `Theme: ${def.label}` : undefined);
  };

  const goToNextIncompleteSetup = () => {
    const nextStep: SetupFocusStep = !readiness.gameDirValid
      ? "folder"
      : !readiness.gameExeInstalled
      ? "build"
      : !dllsStepOk
      ? "dlls"
      : !cfg.savesPromptSeen
      ? "saves"
      : "folder";
    setSetupFocusStep(nextStep);
    switchTab("setup");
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

  useEffect(() => {
    if (!precompileState?.active) return;
    setPrecompileTickNow(Date.now());
    const id = window.setInterval(() => setPrecompileTickNow(Date.now()), 1000);
    return () => window.clearInterval(id);
  }, [precompileState?.active]);

  const handleLaunch = async (mode: "game" | "precompile" | "diag") => {
    if (!isTauriRuntime()) {
      flashToast("Run ButterCream-Launcher-Next.exe to launch or precompile.");
      return;
    }
    setShowLaunchMenu(false);
    if (mode === "game" || mode === "diag") {
      setLaunchShimmer(false);
    }
    try {
      setLiveLines([]);
      if (mode === "precompile") {
        setPrecompileState(createInitialPrecompileState());
        setPrecompileTickNow(Date.now());
        setShowLiveDrawer(false);
      } else {
        setShowLiveDrawer(true);
      }
      const pid = await launchGameOrPrecompile(mode);
      refreshReadiness();
      if (cfg.runDefaultOnce) {
        fetchConfig().then(setCfg).catch(() => {});
      }
      flashToast(
        mode === "diag"
          ? `Started Diagnostic ButterCream (PID ${pid}, ${diagCount}/5 checks).`
          : `Started ${mode} (PID ${pid}).`
      );
    } catch (e) {
      if (mode === "precompile") {
        setPrecompileState((cur) =>
          cur ? applyPrecompileExit(cur, -1) : null
        );
      }
      flashToast(String(e));
    }
  };

  const handleSubmitFeedback = async () => {
    if (!isTauriRuntime()) {
      flashToast("Run native EXE to pack logs and open a GitHub issue.");
      return;
    }
    setSendingFeedback(true);
    try {
      const res = await submitFeedback(feedbackMsg);
      try {
        await navigator.clipboard.writeText(res.markdownBody);
      } catch {}
      await openSafeExternal(res.issueUrl);
      setShowFeedbackModal(false);
      setFeedbackMsg("");
      flashToast("Logs packed & selected in Explorer — drag & drop the zip into the GitHub issue!");
    } catch (e) {
      flashToast(`Feedback failed: ${String(e)}`);
    } finally {
      setSendingFeedback(false);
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
  const activeOverridesMap = activeCustom
    ? activeCustom.overrides
    : cfg.presetOverrides[cfg.activePreset] || {};
  const activeOvCount = Object.keys(activeOverridesMap).length;

  useEffect(() => {
    if (!isTauriRuntime() || activeOvCount === 0 || cfg.runDefaultOnce) {
      setLivePlayVram(null);
      return;
    }
    estimateEffectiveVram(activePresetObj.id, activeOverridesMap, snapshot.gpu.dedicatedVramMb)
      .then(setLivePlayVram)
      .catch(() => setLivePlayVram(null));
  }, [activePresetObj.id, activeOvCount, cfg.runDefaultOnce, snapshot.gpu.dedicatedVramMb, JSON.stringify(activeOverridesMap)]);

  const gpuVramGb = snapshot.gpu.dedicatedVramMb / 1024;
  const vramByPreset = useMemo(() => {
    const m = new Map<string, number>();
    for (const est of snapshot.vramEstimates) {
      m.set(est.presetId, est.totalPeakMb / 1024);
    }
    return m;
  }, [snapshot.vramEstimates]);

  const activeEstObj =
    livePlayVram ??
    snapshot.vramEstimates.find((e) => e.presetId === activePresetObj.id);
  const activeEstGb =
    activePresetObj.id === "ingame" && !livePlayVram
      ? 0
      : livePlayVram
      ? livePlayVram.totalPeakMb / 1024
      : vramByPreset.get(activePresetObj.id) ?? 8.1;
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
  const recUpscalerId = recommendedUpscalerId(
    snapshot.gpu.vendor,
    snapshot.gpu.vendorId
  );
  const upscalerPromptDone =
    !isTauriRuntime() ||
    !recUpscalerId ||
    cfg.upscalerPromptSeen ||
    dllInstalledIds.includes(recUpscalerId);
  const dllsStepOk = readiness.coreDllsReady && upscalerPromptDone;
  const allRequiredReady =
    readiness.gameDirValid &&
    readiness.gameExeInstalled &&
    dllsStepOk &&
    cfg.savesPromptSeen;

  useEffect(() => {
    if (!setupInitRef.current) return;
    if (!prevAllReadyRef.current && allRequiredReady) {
      setShowLaunchMenu(false);
      setActiveTab("play");
      setLaunchShimmer(true);
      flashToast("All required setup steps complete — press Launch ButterCream!");
    }
    prevAllReadyRef.current = allRequiredReady;
  }, [allRequiredReady]);

  const precompileElapsedSec = precompileState
    ? Math.max(0, (precompileTickNow - precompileState.startedAtMs) / 1000)
    : 0;

  return (
    <div
      className="bc-shell"
      data-surface={effectiveSurface}
      data-idle={isIdle ? "true" : "false"}
    >
      <div className="bc-top-stripe" />

      <header
        data-tauri-drag-region
        className="bc-header flex items-center justify-between px-4 h-12 shrink-0 border-b border-[var(--glass-edge)] relative z-30"
      >
        <div className="flex items-center gap-2.5 min-w-0" data-tauri-drag-region>
          <CupcakeLogo
            themeId={cfg.theme}
            className="w-6 h-6 shrink-0 pointer-events-none"
          />
          <span className="font-bold text-sm tracking-tight truncate pointer-events-none">
            ButterCream <span className="text-[var(--accent)] bc-header-subtitle">Launcher Next</span>
          </span>
          <span className="font-mono text-[10px] font-semibold px-2 py-0.5 rounded-full bg-[rgba(var(--accent-2-rgb),0.18)] text-[var(--accent-2)] border border-[rgba(var(--accent-2-rgb),0.34)] pointer-events-none shrink-0">
            v{snapshot.launcherVersion}
          </span>
          <span className="hidden xl:inline-flex items-center gap-1 font-mono text-[10px] px-2 py-0.5 rounded-full bg-[var(--surface)] text-[var(--fg-muted)] border border-[var(--border)] pointer-events-none shrink-0">
            <Layers className="w-3 h-3 text-[var(--accent)]" />
            {surfaceBadgeText}
          </span>
        </div>

        <div className="flex items-center gap-1.5">
          <label
            title="Switch every tab between clean EZ Mode and full Advanced controls"
            className={`px-2.5 h-7 rounded-lg text-[11px] font-bold flex items-center gap-1.5 border cursor-pointer select-none transition ${
              cfg.advancedMode
                ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.55)] hover:text-[var(--fg)]"
            }`}
          >
            <input
              type="checkbox"
              checked={cfg.advancedMode}
              onChange={(e) =>
                void updateCfg(
                  { advancedMode: e.target.checked },
                  e.target.checked
                    ? "Advanced mode enabled across all tabs."
                    : "EZ mode enabled (clean essentials view)."
                )
              }
              className="accent-[#1a110c] w-3 h-3 cursor-pointer"
            />
            Advanced
          </label>

          <button
            onClick={() => setShowFeedbackModal(true)}
            className="px-2.5 h-7 rounded-lg text-[11px] font-semibold flex items-center gap-1.5 border cursor-pointer transition bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-2-rgb),0.55)] hover:text-[var(--fg)] shrink-0"
          >
            <MessageSquarePlus className="w-3.5 h-3.5 text-[var(--accent-2)] shrink-0" />
            <span><span className="bc-compact-hide">Give </span>Feedback</span>
          </button>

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
        <aside className="bc-sidebar w-[180px] shrink-0 p-3 flex flex-col justify-between border-r border-[var(--glass-edge)]">
          <nav className="flex flex-col gap-1">
            {NAV_ITEMS.map((item) => {
              const Icon = item.icon;
              const selected = activeTab === item.id;
              return (
                <button
                  key={item.id}
                  title={item.label}
                  onClick={() => switchTab(item.id)}
                  className={`bc-nav-btn w-full px-3 py-2.5 rounded-xl flex items-center gap-2.5 text-xs font-semibold cursor-pointer transition border ${
                    selected
                      ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent shadow-sm"
                      : "bg-transparent text-[var(--fg-muted)] border-transparent hover:bg-[var(--surface)] hover:text-[var(--fg)]"
                  }`}
                >
                  <Icon className="w-4 h-4 shrink-0" />
                  <span className="bc-sidebar-label flex-1 text-left">{item.label}</span>
                </button>
              );
            })}
          </nav>

          <div className="bc-sidebar-card bc-glass rounded-xl p-3 space-y-2">
            <div className="bc-sidebar-meta flex items-center gap-1.5 text-[11px] font-bold text-[var(--ok)]">
              <ShieldCheck className="w-3.5 h-3.5 shrink-0" />
              Native Rust · 0 PS1
            </div>
            <p className="bc-sidebar-meta text-[10.5px] leading-relaxed text-[var(--fg-muted)]">
              Game: <span className={readiness.gameDirValid ? "text-[var(--ok)]" : "text-[var(--warn)]"}>{readiness.gameDirValid ? "OK" : "Set"}</span>{" "}
              · Build: <span className={readiness.gameExeInstalled ? "text-[var(--ok)]" : "text-[var(--warn)]"}>{readiness.gameExeInstalled ? "OK" : "Get"}</span>{" "}
              · DLLs: <span className={readiness.coreDllsReady ? "text-[var(--ok)]" : "text-[var(--warn)]"}>{readiness.coreDllsReady ? "OK" : "Get"}</span>
            </p>
            <button
              title="Give Feedback"
              onClick={() => setShowFeedbackModal(true)}
              className="w-full py-1.5 rounded-lg text-[10.5px] font-semibold flex items-center justify-center gap-1 bc-btn-soft cursor-pointer"
            >
              <Bug className="w-3 h-3 text-[var(--accent-2)] shrink-0" />
              <span className="bc-sidebar-label">Give Feedback</span>
            </button>
            <button
              title="Releases"
              onClick={() =>
                void openSafeExternal(
                  "https://github.com/edwardteach247/ButterCream-Launcher/releases"
                )
              }
              className="w-full py-1.5 rounded-lg text-[10.5px] font-semibold flex items-center justify-center gap-1 bc-btn-soft cursor-pointer"
            >
              <span className="bc-sidebar-label">Releases </span><ExternalLink className="w-3 h-3 shrink-0" />
            </button>
          </div>
        </aside>

        <main className="bc-main flex-1 min-w-0 overflow-y-auto bc-scroll p-5">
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
              <section className="bc-hero bc-glass rounded-2xl p-5 flex flex-col lg:flex-row lg:items-center justify-between gap-5">
                <div className="space-y-2.5 max-w-2xl">
                  <div className="inline-flex items-center gap-2 px-2.5 py-1 rounded-full text-[11px] font-semibold bg-[rgba(var(--accent-rgb),0.14)] text-[var(--accent)] border border-[rgba(var(--accent-rgb),0.3)]">
                    <Sparkles className="w-3.5 h-3.5" />
                    {cfg.advancedMode ? "Advanced View · Full v2.70.2 Parity" : "EZ View · Toggle Advanced (top right) for all knobs"}
                  </div>
                  <h1 className="bc-hero-title text-3xl font-extrabold tracking-tight leading-tight">
                    Whipped <span className="text-[var(--accent)]">ButterCream</span>{" "}
                    for <span className="text-[var(--accent-2)]">Vice City</span>
                  </h1>
                  {(cfg.advancedMode || showFirstBootThemes) && (
                    <div
                      className={`rounded-xl transition ${
                        !cfg.themePicked ? "bc-theme-shimmer-rail p-2.5 space-y-2" : "pt-0.5"
                      }`}
                    >
                      {!cfg.themePicked && (
                        <div className="relative z-10 flex items-center gap-1.5 text-[10.5px] font-extrabold tracking-wide uppercase text-[var(--accent)]">
                          <Sparkles className="w-3.5 h-3.5 shrink-0 text-[var(--accent-2)]" />
                          <span>Pick your theme first</span>
                          <span className="font-normal normal-case tracking-normal text-[var(--fg-muted)]">
                            — click one to style the launcher (hides after setup)
                          </span>
                        </div>
                      )}
                      <div className="relative z-10 flex flex-wrap gap-1.5">
                        {THEMES.map((t, idx) => (
                          <button
                            key={t.id}
                            onClick={() => handleSelectTheme(t.id)}
                            style={
                              !cfg.themePicked
                                ? ({ "--glint-delay": `${(idx * 0.14).toFixed(2)}s` } as CSSProperties)
                                : undefined
                            }
                            className={`px-2 py-1 rounded-full text-[10.5px] font-semibold flex items-center gap-1.5 border cursor-pointer transition ${
                              t.id === cfg.theme
                                ? "bc-theme-pill-active bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                                : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.5)]"
                            } ${!cfg.themePicked ? "bc-theme-pill-shimmer hover:scale-[1.03]" : ""}`}
                          >
                            <span
                              className="w-2 h-2 rounded-full border border-black/30 shrink-0"
                              style={{ backgroundColor: t.accent }}
                            />
                            {t.label}
                          </button>
                        ))}
                      </div>
                    </div>
                  )}
                  {!allRequiredReady && (
                    <div className="flex flex-wrap items-center gap-2 pt-1 text-[11px]">
                      <span className="font-mono font-extrabold text-[12px] tracking-wide text-[var(--danger)] mr-0.5">
                        START HERE →
                      </span>
                      {[
                        { label: "1. Game Folder", ok: readiness.gameDirValid, step: "folder" as SetupFocusStep },
                        { label: "2. Release Build", ok: readiness.gameExeInstalled, step: "build" as SetupFocusStep },
                        {
                          label: recUpscalerId && !upscalerPromptDone ? "3. DLLs + Upscaler" : "3. Core DLLs",
                          ok: dllsStepOk,
                          step: "dlls" as SetupFocusStep,
                        },
                        { label: "4. Saves (or Skip)", ok: cfg.savesPromptSeen, step: "saves" as SetupFocusStep },
                      ].map((step) => (
                        <button
                          key={step.label}
                          onClick={() => {
                            setSetupFocusStep(step.step);
                            switchTab("setup");
                          }}
                          className={`px-2.5 py-1.5 rounded-lg font-extrabold border cursor-pointer flex items-center gap-1.5 transition ${
                            step.ok
                              ? "bg-[var(--ok)]/16 text-[var(--ok)] border-[var(--ok)]/50"
                              : "bg-[var(--danger)]/20 text-[var(--danger)] border-[var(--danger)]/75 hover:bg-[var(--danger)]/30"
                          }`}
                        >
                          {step.ok && <CheckCircle2 className="w-3.5 h-3.5" />}
                          {step.label}
                        </button>
                      ))}
                    </div>
                  )}
                </div>

                <div className="flex flex-col items-center shrink-0">
                  <div className="bc-mascot-halo">
                    <CupcakeLogo
                      themeId={cfg.theme}
                      className="bc-hero-logo relative z-10 w-28 h-28 transition-transform duration-300 hover:scale-105"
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

              {healthWarnings.length > 0 && (
                <div className="rounded-xl px-4 py-2.5 flex flex-wrap items-center justify-between gap-2 border bg-[var(--warn)]/12 border-[var(--warn)]/40 text-xs">
                  <div className="flex items-center gap-2 min-w-0">
                    <AlertTriangle className="w-4 h-4 text-[var(--warn)] shrink-0" />
                    <span className="truncate">
                      <strong>PC Health Alert:</strong>{" "}
                      {healthWarnings.map((w) => `${w.name} (${w.value})`).join(" · ")}
                    </span>
                  </div>
                  <button
                    onClick={() => switchTab("tools")}
                    className="h-7 px-2.5 shrink-0 rounded-lg bc-btn-soft text-[10.5px] font-bold cursor-pointer"
                  >
                    Review in PC Fixes →
                  </button>
                </div>
              )}

              {/* All 12 Presets ordered by VRAM & visual quality + Quick Customize */}
              <section className="space-y-2.5">
                <div className="flex items-center justify-between flex-wrap gap-2">
                  <h2 className="text-sm font-bold tracking-tight">
                    Graphics Presets{" "}
                    <span className="font-normal text-xs text-[var(--fg-muted)]">
                      ({presets.length} built-in · VRAM &amp; quality ↑ · {cfg.customPresets.length} custom)
                    </span>
                  </h2>
                  <div className="flex items-center gap-2.5">
                    <button
                      onClick={() => {
                        handleSelectPreset(snapshot.recommendedPreset, false);
                        flashToast(`Auto-tuned to ${presets.find((p) => p.id === snapshot.recommendedPreset)?.name ?? snapshot.recommendedPreset}`);
                      }}
                      className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-bold flex items-center gap-1 cursor-pointer"
                    >
                      <Wand2 className="w-3 h-3 text-[var(--accent)]" />
                      Auto-Tune
                    </button>
                    {activeOvCount > 0 && activePresetObj.id !== "ingame" && (
                      <button
                        onClick={() =>
                          void updateCfg(
                            { runDefaultOnce: !cfg.runDefaultOnce },
                            !cfg.runDefaultOnce
                              ? "Next run will use clean preset defaults (edits stay saved)."
                              : "Next run will apply your saved overrides."
                          )
                        }
                        className={`h-7 px-2.5 rounded-lg text-[10.5px] font-bold border cursor-pointer transition ${
                          cfg.runDefaultOnce
                            ? "bg-[var(--ok)]/20 text-[var(--ok)] border-[var(--ok)]/45"
                            : "bc-btn-soft border-transparent"
                        }`}
                      >
                        {cfg.runDefaultOnce ? "Default Next Run ✓" : "Run with Default"}
                      </button>
                    )}
                    <button
                      onClick={() => switchTab("presets")}
                      className="font-mono text-[10.5px] font-bold text-[var(--accent)] hover:underline cursor-pointer"
                    >
                      Customize Active Preset →
                    </button>
                  </div>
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

              {/* Live Console Output Drawer (when running game/diag; precompile log sits above footer) */}
              {showLiveDrawer && !precompileState && liveLines.length > 0 && (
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
              snapshot={snapshot}
              advancedMode={cfg.advancedMode}
              onConfigChange={setCfg}
              onSelectPreset={handleSelectPreset}
              onToast={flashToast}
            />
          )}

          {activeTab === "setup" && (
            <SetupView
              cfg={cfg}
              readiness={readiness}
              advancedMode={cfg.advancedMode}
              gpuVendor={snapshot.gpu.vendor}
              gpuVendorId={snapshot.gpu.vendorId}
              focusStep={setupFocusStep}
              onFocusHandled={() => setSetupFocusStep(null)}
              onConfigChange={setCfg}
              onRefreshReadiness={refreshReadiness}
              onToast={flashToast}
            />
          )}

          {activeTab === "mods" && <ModsView advancedMode={cfg.advancedMode} onToast={flashToast} />}

          {activeTab === "tools" && (
            <ToolsView
              cfg={cfg}
              snapshot={snapshot}
              advancedMode={cfg.advancedMode}
              onConfigChange={setCfg}
              onRefreshSnapshot={refreshSnapshot}
              onToast={flashToast}
            />
          )}
        </main>
      </div>

      {/* Bottom Precompile Progress Readout Bar (docked right above the launch bar on all tabs) */}
      {precompileState && (
        <div className="shrink-0 px-5 py-2.5 border-t border-[rgba(var(--accent-rgb),0.45)] bg-[rgba(var(--bg-elevated-rgb),0.92)] space-y-1.5">
          {showLiveDrawer && liveLines.length > 0 && (
            <pre className="p-2.5 rounded-lg bg-[var(--bg)] border border-[var(--border)] font-mono text-[10px] text-[var(--fg-muted)] max-h-36 overflow-auto bc-scroll whitespace-pre-wrap mb-1.5">
              {liveLines.join("\n")}
            </pre>
          )}
          <div className="flex flex-wrap items-center justify-between gap-2 text-[11px]">
            <div className="flex items-center gap-2 min-w-0">
              <span
                className={`font-mono text-[9.5px] font-extrabold px-2 py-0.5 rounded-full shrink-0 tracking-wide ${
                  precompileState.phase === "error"
                    ? "bg-[var(--danger)] text-[#1a110c]"
                    : precompileState.phase === "done"
                    ? "bg-[var(--ok)] text-[#1a110c]"
                    : "bg-[var(--accent)] text-[var(--accent-fg)]"
                }`}
              >
                {precompileState.phaseTitle}
              </span>
              <span className="font-bold text-[var(--fg)] truncate">
                {precompileState.status}
              </span>
            </div>
            <div className="flex items-center gap-2.5 font-mono text-[10.5px] shrink-0">
              <span
                className={`font-extrabold ${
                  precompileState.phase === "error"
                    ? "text-[var(--danger)]"
                    : precompileState.phase === "done"
                    ? "text-[var(--ok)]"
                    : "text-[var(--accent)]"
                }`}
              >
                {precompileState.pctLabel}
              </span>
              {precompileState.rateLabel && (
                <span className="text-[var(--fg-muted)]">{precompileState.rateLabel}</span>
              )}
              <span className="text-[var(--fg-subtle)]">
                Elapsed {formatDuration(precompileElapsedSec)}
                {precompileState.etaSec !== null
                  ? ` · ETA ${formatDuration(precompileState.etaSec)}`
                  : ""}
              </span>
              <button
                onClick={() => setShowLiveDrawer((v) => !v)}
                className="text-[var(--accent)] hover:underline cursor-pointer"
              >
                {showLiveDrawer ? "Hide Log" : "Show Log"}
              </button>
              {precompileState.finished && (
                <button
                  onClick={() => {
                    setPrecompileState(null);
                    setShowLiveDrawer(false);
                  }}
                  className="text-[var(--fg-subtle)] hover:text-[var(--fg)] cursor-pointer"
                >
                  Dismiss
                </button>
              )}
            </div>
          </div>

          <div className="h-2.5 w-full rounded-full bg-[var(--bg)] border border-[var(--glass-edge)] overflow-hidden relative">
            {precompileState.indeterminate ? (
              <div
                className="h-full rounded-full bc-bar-indeterminate"
                style={{
                  background: "linear-gradient(90deg, var(--accent), var(--accent-2))",
                }}
              />
            ) : (
              <div
                className="h-full rounded-full transition-all duration-300"
                style={{
                  width: `${Math.min(100, Math.max(precompileState.phase === "error" ? 100 : 2, precompileState.fraction * 100))}%`,
                  background:
                    precompileState.phase === "error"
                      ? "var(--danger)"
                      : precompileState.phase === "done"
                      ? "var(--ok)"
                      : "linear-gradient(90deg, var(--accent), var(--accent-2))",
                }}
              />
            )}
          </div>

          <div className="flex items-center justify-between gap-2 text-[10.5px] font-mono text-[var(--fg-muted)] truncate">
            <span className="truncate">{precompileState.detail}</span>
            {precompileState.workersNote && (
              <span className="text-[var(--fg-subtle)] shrink-0">{precompileState.workersNote}</span>
            )}
          </div>
        </div>
      )}

      {/* Sticky Bottom Launch Dock */}
      <footer className="bc-footer h-[72px] shrink-0 px-5 flex items-center justify-between gap-3 border-t border-[var(--glass-edge)] bg-[rgba(var(--bg-elevated-rgb),0.78)]">
        <div className="flex items-center gap-3 min-w-0">
          <div
            className={`w-2.5 h-2.5 rounded-full shrink-0 ${
              readiness.runningMode === "precompile"
                ? "bg-[var(--accent)] animate-pulse"
                : canLaunch
                ? "bg-[var(--ok)]"
                : "bg-[var(--accent)]"
            }`}
          />
          <div className="min-w-0">
            <div className="text-xs font-bold truncate flex items-center gap-1.5">
              <span className="truncate">
                {activeCustom ? activeCustom.name : activePresetObj.name}{" "}
                <span className="font-mono text-[10px] font-normal text-[var(--fg-muted)]">
                  · {activePresetObj.target}{activeOvCount > 0 ? ` · +${activeOvCount} edits` : ""}
                </span>
              </span>
              {readiness.customBuildActive && (
                <span
                  title={readiness.customBuildStatus?.message || "Custom local build override active"}
                  className={`font-mono text-[9px] font-extrabold px-1.5 py-0.5 rounded-full shrink-0 ${
                    readiness.gameExeInstalled
                      ? "bg-[var(--ok)]/18 text-[var(--ok)] border border-[var(--ok)]/40"
                      : "bg-[var(--danger)] text-[#1a110c]"
                  }`}
                >
                  {readiness.customBuildStatus?.shortBadge || "CUSTOM"}
                </span>
              )}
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
          <select
            aria-label="UI Scale"
            title="Launcher UI Scale (Auto adjusts for <1080p screens and 125%–150% Windows DPI)"
            value={cfg.uiScale || "auto"}
            onChange={(e) => {
              const mode = e.target.value;
              const label = mode === "auto" ? "Auto" : `${Math.round(parseFloat(mode) * 100)}%`;
              void updateCfg({ uiScale: mode }, `UI Scale: ${label}`);
            }}
            className="h-7 px-1.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-[10.5px] font-mono font-semibold text-[var(--fg-muted)] hover:border-[rgba(var(--accent-rgb),0.55)] hover:text-[var(--fg)] focus:outline-none focus:border-[var(--accent)] cursor-pointer"
          >
            <option value="auto">Scale: Auto</option>
            <option value="0.80">80%</option>
            <option value="0.85">85%</option>
            <option value="0.90">90%</option>
            <option value="1.00">100%</option>
            <option value="1.10">110%</option>
            <option value="1.25">125%</option>
          </select>

          <div className="hidden lg:flex items-center rounded-xl p-0.5 bg-[var(--surface)] border border-[var(--border)] text-[10px] font-semibold">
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
                onClick={() => void (canLaunch ? handleLaunch("precompile") : goToNextIncompleteSetup())}
                className="h-11 px-4 rounded-xl bc-btn-soft font-bold text-xs flex items-center gap-1.5 cursor-pointer"
              >
                <Sparkles className="w-3.5 h-3.5 text-[var(--accent)]" />
                Precompile
              </button>
              <div className="relative">
                <div className={`flex items-stretch rounded-xl ${launchShimmer && canLaunch ? "bc-cta-shimmer relative overflow-hidden" : ""}`}>
                  <button
                    onClick={() => void (canLaunch ? handleLaunch("game") : goToNextIncompleteSetup())}
                    className="bc-cta pl-5 pr-4 h-11 rounded-l-xl font-extrabold text-xs tracking-wide flex items-center gap-2 cursor-pointer"
                  >
                    <Play className="w-4 h-4 fill-current" />
                    {canLaunch
                      ? cfg.runDefaultOnce
                        ? "LAUNCH (DEFAULT)"
                        : "LAUNCH BUTTERCREAM"
                      : "FINISH SETUP"}
                  </button>
                  <button
                    aria-label="Launch options and Diagnostics Lite"
                    onClick={() => setShowLaunchMenu((v) => !v)}
                    className="bc-cta px-2.5 h-11 rounded-r-xl border-l border-black/20 flex items-center justify-center cursor-pointer"
                  >
                    <ChevronDown className="w-4 h-4" />
                  </button>
                </div>

                {showLaunchMenu && (
                  <div className="absolute right-0 bottom-13 w-80 bc-glass rounded-2xl p-3 space-y-2 z-50 shadow-2xl border border-[rgba(var(--accent-rgb),0.45)]">
                    <button
                      onClick={() => void (canLaunch ? handleLaunch("game") : goToNextIncompleteSetup())}
                      className="w-full px-3 py-2 rounded-xl text-left text-xs font-bold hover:bg-[var(--surface)] cursor-pointer flex items-center justify-between"
                    >
                      <span>Launch ButterCream</span>
                      <span className="font-mono text-[10px] text-[var(--fg-subtle)]">Normal</span>
                    </button>
                    {activeOvCount > 0 && activePresetObj.id !== "ingame" && (
                      <button
                        onClick={() =>
                          void updateCfg(
                            { runDefaultOnce: !cfg.runDefaultOnce },
                            !cfg.runDefaultOnce
                              ? "Armed clean default preset for next run."
                              : "Cancelled one-shot default."
                          )
                        }
                        className="w-full px-3 py-2 rounded-xl text-left text-xs font-semibold hover:bg-[var(--surface)] cursor-pointer flex items-center justify-between"
                      >
                        <span>Run with Default (next run)</span>
                        <span className={`font-mono text-[10px] ${cfg.runDefaultOnce ? "text-[var(--ok)] font-bold" : "text-[var(--fg-subtle)]"}`}>
                          {cfg.runDefaultOnce ? "ON" : "OFF"}
                        </span>
                      </button>
                    )}
                    <button
                      onClick={() => void (canLaunch ? handleLaunch("diag") : goToNextIncompleteSetup())}
                      className="w-full px-3 py-2 rounded-xl text-left text-xs font-bold bg-[rgba(var(--accent-2-rgb),0.15)] hover:bg-[rgba(var(--accent-2-rgb),0.24)] border border-[rgba(var(--accent-2-rgb),0.35)] cursor-pointer flex items-center justify-between"
                    >
                      <span className="flex items-center gap-1.5">
                        <Bug className="w-3.5 h-3.5 text-[var(--accent-2)]" />
                        Run Diagnostic ButterCream
                      </span>
                      <span className="font-mono text-[10px] text-[var(--accent-2)]">{diagCount}/5</span>
                    </button>

                    <div className="pt-1.5 border-t border-[var(--glass-edge)] space-y-1">
                      <div className="px-1 font-mono text-[9.5px] font-bold uppercase text-[var(--fg-subtle)]">
                        Diagnostics Lite Checks (5)
                      </div>
                      {[
                        { key: "liteDiagStutter" as const, label: "Stutter / Hitch Profiler" },
                        { key: "liteDiagGpuCrash" as const, label: "GPU Crash (DRED + Dump)" },
                        { key: "liteDiagHang" as const, label: "Hang / Freeze Watchdog" },
                        { key: "liteDiagCardTimesAll" as const, label: "CardTimes All Passes (Stutter)" },
                        { key: "liteDiagHeavyD3d12" as const, label: "Heavy D3D12 Debug Layer (Crash)" },
                      ].map((item) => (
                        <label
                          key={item.key}
                          className="flex items-center gap-2 px-1.5 py-1 rounded-lg hover:bg-[var(--surface)] text-[11px] cursor-pointer"
                        >
                          <input
                            type="checkbox"
                            checked={Boolean(cfg[item.key])}
                            onChange={(e) => void updateCfg({ [item.key]: e.target.checked })}
                            className="accent-[var(--accent)] w-3.5 h-3.5 cursor-pointer"
                          />
                          <span>{item.label}</span>
                        </label>
                      ))}
                    </div>
                  </div>
                )}
              </div>
            </>
          )}
        </div>
      </footer>

      {/* Unified Simplified Feedback Modal */}
      {showFeedbackModal && (
        <div className="fixed inset-0 z-50 bg-black/60 flex items-center justify-center p-4">
          <div className="bc-glass rounded-2xl w-full max-w-lg p-5 space-y-3.5 border border-[rgba(var(--accent-rgb),0.45)] shadow-2xl">
            <div className="flex items-start justify-between gap-2">
              <div>
                <h2 className="text-base font-extrabold flex items-center gap-2">
                  <MessageSquarePlus className="w-4 h-4 text-[var(--accent-2)]" />
                  Give Feedback / Report a Bug
                </h2>
                <p className="text-[11px] text-[var(--fg-muted)] mt-0.5">
                  Always packs privacy-scrubbed logs, opens Explorer with the zip highlighted, and auto-fills your PC diagnostics into a GitHub issue. Just drag &amp; drop the zip!
                </p>
              </div>
              <button
                aria-label="Close feedback"
                onClick={() => setShowFeedbackModal(false)}
                className="p-1 text-[var(--fg-subtle)] hover:text-[var(--fg)] cursor-pointer"
              >
                <X className="w-4 h-4" />
              </button>
            </div>
            <textarea
              autoFocus
              value={feedbackMsg}
              onChange={(e) => setFeedbackMsg(e.target.value)}
              rows={4}
              placeholder="What would you like to share or report?"
              className="w-full p-3 rounded-xl bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
            />
            <div className="flex items-center justify-end gap-2">
              <button
                onClick={() => setShowFeedbackModal(false)}
                className="h-9 px-3.5 rounded-xl bc-btn-soft text-xs font-semibold cursor-pointer"
              >
                Cancel
              </button>
              <button
                disabled={sendingFeedback}
                onClick={() => void handleSubmitFeedback()}
                className="h-9 px-4 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-extrabold cursor-pointer disabled:opacity-50"
              >
                {sendingFeedback ? "Packing logs..." : "Pack Logs & Open GitHub Issue"}
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
