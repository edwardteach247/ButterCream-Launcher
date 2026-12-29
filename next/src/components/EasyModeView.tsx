import { useEffect, useMemo, useRef } from "react";
import { CheckCircle2, FolderOpen, Play, Shield, Sparkles, Wand2 } from "lucide-react";
import { isTauriRuntime, persistConfig, pickFolder, runPcFix } from "../bridge";
import {
  LauncherNextConfig,
  PresetDefinition,
  RuntimeReadiness,
  SystemSnapshot,
  THEMES,
  ThemeId,
} from "../types";

interface EasyModeViewProps {
  cfg: LauncherNextConfig;
  presets: PresetDefinition[];
  snapshot: SystemSnapshot;
  readiness: RuntimeReadiness;
  step: number;
  onStepChange: (step: number) => void;
  onThemeSelect: (id: ThemeId) => void;
  onSelectPreset: (id: string, isCustom: boolean) => void;
  onConfigChange: (next: LauncherNextConfig) => void;
  onNavigate: (tab: "setup" | "play" | "tools") => void;
  onLaunch: (mode: "precompile" | "game") => void;
  onToast: (msg: string) => void;
}

export function EasyModeView({
  cfg,
  presets,
  snapshot,
  readiness,
  step,
  onStepChange,
  onThemeSelect,
  onSelectPreset,
  onConfigChange,
  onNavigate,
  onLaunch,
  onToast,
}: EasyModeViewProps) {
  const isNvidia = snapshot.gpu.vendor.toLowerCase().includes("nvidia");
  const autoSeededRef = useRef(false);

  const vramByPreset = useMemo(() => {
    const m = new Map<string, number>();
    for (const est of snapshot.vramEstimates) {
      m.set(est.presetId, est.totalPeakMb / 1024);
    }
    return m;
  }, [snapshot.vramEstimates]);

  // First-boot auto-tune: preselect recommended preset once when Easy Mode hasn't finished yet.
  useEffect(() => {
    if (
      !autoSeededRef.current &&
      !cfg.easyModeDone &&
      snapshot.recommendedPreset &&
      snapshot.gpu.dedicatedVramMb > 0
    ) {
      autoSeededRef.current = true;
      if (cfg.activePreset !== snapshot.recommendedPreset && !cfg.activeCustomPresetId) {
        onSelectPreset(snapshot.recommendedPreset, false);
      }
    }
  }, [cfg.easyModeDone, cfg.activePreset, cfg.activeCustomPresetId, snapshot.recommendedPreset, snapshot.gpu.dedicatedVramMb]);

  const pickGame = async () => {
    const dir = await pickFolder("Select folder containing game_scarlett_master.exe");
    if (!dir) return;
    const saved = await persistConfig({ ...cfg, gameDir: dir });
    onConfigChange(saved);
    onToast("Saved game folder.");
  };

  const finishWizard = async (mode: "precompile" | "game") => {
    try {
      const saved = await persistConfig({ ...cfg, easyModeDone: true });
      onConfigChange(saved);
      onLaunch(mode);
    } catch (e) {
      onToast(String(e));
    }
  };

  return (
    <div className="max-w-3xl space-y-4 bc-view-enter">
      <div className="flex flex-wrap items-center gap-2">
        {[
          { n: 1, label: "Theme" },
          { n: 2, label: "Game Folder" },
          { n: 3, label: "Build & DLLs" },
          { n: 4, label: "Preset" },
          { n: 5, label: "PC Fixes (Opt.)" },
          { n: 6, label: "Launch" },
        ].map(({ n, label }) => (
          <button
            key={n}
            onClick={() => onStepChange(n)}
            className={`h-8 px-3.5 rounded-full text-xs font-bold cursor-pointer border transition ${
              step === n
                ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                : n < step
                ? "bg-[var(--ok)]/15 text-[var(--ok)] border-[var(--ok)]/30"
                : "bc-glass text-[var(--fg-muted)]"
            }`}
          >
            {n}. {label}
          </button>
        ))}
      </div>

      <section className="bc-glass rounded-2xl p-6 space-y-4">
        {step === 1 && (
          <>
            <h2 className="text-2xl font-extrabold flex items-center gap-2">
              <Sparkles className="w-5 h-5 text-[var(--accent)]" />
              Welcome — Pick Your Theme
            </h2>
            <p className="text-sm text-[var(--fg-muted)]">
              All 10 official and classic ButterCream palettes sync directly to your in-game F10 overlay.
            </p>
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-2.5">
              {THEMES.map((t) => (
                <button
                  key={t.id}
                  onClick={() => onThemeSelect(t.id)}
                  className={`p-3 rounded-xl border text-left cursor-pointer transition flex items-center gap-2.5 ${
                    cfg.theme === t.id
                      ? "bg-[var(--card-sel)] border-[var(--accent)]"
                      : "bg-[var(--surface)]/70 border-[var(--glass-edge)] hover:border-[rgba(var(--accent-rgb),0.45)]"
                  }`}
                >
                  <span
                    className="w-5 h-5 rounded-full border border-black/30 shrink-0"
                    style={{ background: `linear-gradient(135deg, ${t.accent}, ${t.accent2})` }}
                  />
                  <div className="min-w-0">
                    <div className="text-xs font-bold truncate">{t.label}</div>
                    <div className="text-[9.5px] text-[var(--fg-subtle)] truncate">
                      {t.group === "current" ? "Current" : "Classic"} · {t.dark ? "Dark" : "Light"}
                    </div>
                  </div>
                </button>
              ))}
            </div>
          </>
        )}

        {step === 2 && (
          <>
            <h2 className="text-2xl font-extrabold">Point to Your Game Files</h2>
            <p className="text-sm text-[var(--fg-muted)]">
              Folder Guard status:{" "}
              <span className={snapshot.folderIssue ? "text-[var(--warn)] font-bold" : "text-[var(--ok)] font-bold"}>
                {snapshot.folderIssue ? snapshot.folderIssue.title : "Safe writable folder"}
              </span>
            </p>
            <div className="rounded-xl p-4 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-3">
              <div className="min-w-0">
                <div className="text-xs font-bold">game_scarlett_master.exe Folder</div>
                <div className="font-mono text-[11px] text-[var(--fg-muted)] truncate">
                  {cfg.gameDir || "Not selected yet"}
                </div>
              </div>
              <button
                onClick={() => void pickGame()}
                className="h-9 px-3.5 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold flex items-center gap-1.5 cursor-pointer"
              >
                <FolderOpen className="w-4 h-4" />
                Browse
              </button>
            </div>
          </>
        )}

        {step === 3 && (
          <>
            <h2 className="text-2xl font-extrabold">Build &amp; Core DLL Readiness</h2>
            <div className="space-y-2.5 text-xs">
              <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex justify-between items-center">
                <span>ButterCream Release Build</span>
                <span className={readiness.gameExeInstalled ? "text-[var(--ok)] font-bold inline-flex items-center gap-1" : "text-[var(--warn)] font-bold"}>
                  {readiness.gameExeInstalled && <CheckCircle2 className="w-3.5 h-3.5" />}
                  {readiness.gameExeInstalled ? readiness.installedTag || "Installed" : "Needs Setup"}
                </span>
              </div>
              <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex justify-between items-center">
                <span>Core DLLs (Agility 1.621.0 + DXC)</span>
                <span className={readiness.coreDllsReady ? "text-[var(--ok)] font-bold inline-flex items-center gap-1" : "text-[var(--warn)] font-bold"}>
                  {readiness.coreDllsReady && <CheckCircle2 className="w-3.5 h-3.5" />}
                  {readiness.coreDllsReady ? "Ready" : "Download in Setup"}
                </span>
              </div>
              <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex justify-between items-center">
                <span>GPU-Recommended Preset</span>
                <span className="font-mono font-bold text-[var(--accent)]">{snapshot.recommendedPreset}</span>
              </div>
            </div>
            <button
              onClick={() => onNavigate("setup")}
              className="h-9 px-4 rounded-xl bc-btn-soft text-xs font-bold cursor-pointer"
            >
              Open Setup &amp; DLL Downloader →
            </button>
          </>
        )}

        {step === 4 && (
          <>
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div>
                <h2 className="text-2xl font-extrabold">Pick a Graphics Preset</h2>
                <p className="text-xs text-[var(--fg-muted)] mt-0.5">
                  Ordered from lowest to highest VRAM. Your GPU:{" "}
                  <span className="font-mono text-[var(--fg)] font-semibold">
                    {snapshot.gpu.name}
                    {snapshot.gpu.dedicatedVramMb > 0
                      ? ` (${(snapshot.gpu.dedicatedVramMb / 1024).toFixed(1)} GB VRAM)`
                      : ""}
                  </span>
                </p>
              </div>
              <button
                onClick={() => {
                  onSelectPreset(snapshot.recommendedPreset, false);
                  const nm =
                    presets.find((p) => p.id === snapshot.recommendedPreset)?.name ??
                    snapshot.recommendedPreset;
                  onToast(`Auto-tuned to recommended preset: ${nm}`);
                }}
                className="h-9 px-3.5 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-extrabold flex items-center gap-1.5 cursor-pointer"
              >
                <Wand2 className="w-3.5 h-3.5" />
                Auto-Tune / Select Best
              </button>
            </div>
            <div className="space-y-1.5 max-h-[380px] overflow-y-auto bc-scroll pr-1">
              {presets.map((p) => {
                const sel = !cfg.activeCustomPresetId && cfg.activePreset === p.id;
                const isRec = p.id === snapshot.recommendedPreset;
                const recGb = p.id === "ingame" ? 0 : vramByPreset.get(p.id) ?? 0;
                return (
                  <button
                    key={p.id}
                    onClick={() => onSelectPreset(p.id, false)}
                    className={`w-full rounded-xl p-3 border text-left cursor-pointer transition flex items-center justify-between gap-3 ${
                      sel
                        ? "bg-[var(--card-sel)] border-[var(--accent)]"
                        : "bg-[var(--surface)]/70 border-[var(--glass-edge)] hover:border-[rgba(var(--accent-rgb),0.45)]"
                    }`}
                  >
                    <div className="min-w-0">
                      <div className="text-xs font-bold flex flex-wrap items-center gap-2">
                        {p.name}
                        {isRec && (
                          <span className="font-mono text-[9px] font-extrabold px-1.5 py-0.5 rounded-full bg-[var(--accent)] text-[var(--accent-fg)]">
                            BEST FOR YOUR PC
                          </span>
                        )}
                      </div>
                      <div className="text-[10.5px] text-[var(--fg-muted)] mt-0.5 truncate">
                        {p.tagline}
                      </div>
                    </div>
                    <div className="text-right shrink-0 font-mono">
                      <div className="text-[11px] font-bold text-[var(--accent)]">
                        {p.id === "ingame"
                          ? "Unlocked"
                          : recGb > 0
                          ? `~${recGb.toFixed(1)} GB VRAM`
                          : p.target}
                      </div>
                      <div className="text-[9.5px] text-[var(--fg-subtle)]">{p.target}</div>
                    </div>
                  </button>
                );
              })}
            </div>
          </>
        )}

        {step === 5 && (
          <>
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h2 className="text-2xl font-extrabold flex items-center gap-2">
                <Shield className="w-5 h-5 text-[var(--accent)]" />
                PC Fixes
              </h2>
              <span className="font-mono text-[10px] font-bold px-2.5 py-1 rounded-full bg-[var(--warn)]/15 text-[var(--warn)] border border-[var(--warn)]/35">
                Optional · Important for Stability
              </span>
            </div>
            <p className="text-sm text-[var(--fg-muted)]">
              You can skip these and still play, but these checks &amp; one-click fixes catch the biggest causes of shader stalls, ReBAR issues, GPU timeouts, and out-of-memory crashes.
            </p>
            <div className="space-y-2">
              {snapshot.pcHealthChecks.length > 0 ? (
                snapshot.pcHealthChecks
                  .filter((c) => ["rebar", "devmode", "pagefile", "tdr", "hags", "hugepages", "ram", "ucode"].includes(c.id))
                  .map((c) => {
                    const tone =
                      c.status === "pass"
                        ? "bg-[var(--ok)]/15 text-[var(--ok)] border-[var(--ok)]/35"
                        : c.status === "fail"
                        ? "bg-[var(--danger)]/15 text-[var(--danger)] border-[var(--danger)]/35"
                        : c.status === "warn"
                        ? "bg-[var(--warn)]/15 text-[var(--warn)] border-[var(--warn)]/35"
                        : "bg-[var(--surface)] text-[var(--fg-subtle)] border-[var(--border)]";
                    return (
                      <div
                        key={c.id}
                        className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-3"
                      >
                        <div className="min-w-0">
                          <div className="text-xs font-bold flex flex-wrap items-center gap-2">
                            {c.name}
                            <span className={`font-mono text-[9px] font-bold px-1.5 py-0.5 rounded-full border uppercase ${tone}`}>
                              {c.status}
                            </span>
                            <span className="font-mono text-[10px] font-normal text-[var(--fg-subtle)]">{c.value}</span>
                          </div>
                          <div className="text-[10.5px] text-[var(--fg-muted)] mt-0.5">{c.detail}</div>
                        </div>
                        {c.fixOp && (
                          <button
                            disabled={!isTauriRuntime()}
                            onClick={() =>
                              void runPcFix(c.fixOp as Parameters<typeof runPcFix>[0])
                                .then((m) => onToast(m))
                                .catch((e) => onToast(String(e)))
                            }
                            className="h-8 px-3 shrink-0 rounded-lg bc-btn-soft text-[11px] font-bold cursor-pointer disabled:opacity-45"
                          >
                            {c.fixLabel || "Apply (UAC)"}
                          </button>
                        )}
                      </div>
                    );
                  })
              ) : (
                [
                  { op: "devmode-on" as const, title: "Enable Windows Developer Mode", desc: "Unlocks Win10 ReBAR GPU upload & faster Win11 background shader compiles.", done: snapshot.devModeEnabled },
                  { op: "pagefile-managed" as const, title: "Set Pagefile to System Managed", desc: "Prevents out-of-memory crashes from undersized fixed pagefiles (reboot).", done: false },
                  { op: "tdr-raise" as const, title: "Raise GPU TDR Delay (10s)", desc: "Stops false GPU reset crashes during heavy shader compiles (reboot).", done: false },
                  { op: "hugepages-grant" as const, title: "Grant 2 MiB Huge Pages", desc: "Reduces memory stutter on systems with 16+ GB RAM (sign out / reboot).", done: false },
                  ...(isNvidia ? [{ op: "nv-heap-1024" as const, title: "NVIDIA Shader Heap 1024 MiB", desc: "Prevents NVIDIA shader cache eviction hitches and isolates DXCache.", done: false }] : []),
                ].map((fx) => (
                  <div key={fx.op} className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-3">
                    <div>
                      <div className="text-xs font-bold">{fx.title}</div>
                      <div className="text-[10.5px] text-[var(--fg-muted)] mt-0.5">{fx.desc}</div>
                    </div>
                    <button disabled={!isTauriRuntime() || fx.done} onClick={() => void runPcFix(fx.op).then((m) => onToast(m)).catch((e) => onToast(String(e)))} className="h-8 px-3 shrink-0 rounded-lg bc-btn-soft text-[11px] font-bold cursor-pointer disabled:opacity-45">
                      {fx.done ? "Enabled" : "Apply (UAC)"}
                    </button>
                  </div>
                ))
              )}
            </div>
            <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
              <button
                onClick={() => onNavigate("tools")}
                className="text-[11px] font-semibold text-[var(--accent)] hover:underline cursor-pointer"
              >
                All PC Fixes &amp; Restore Defaults in Tools →
              </button>
              <span className="text-[10.5px] text-[var(--fg-subtle)]">
                Optional — click Next to skip anytime.
              </span>
            </div>
          </>
        )}

        {step === 6 && (
          <>
            <h2 className="text-2xl font-extrabold">Ready to Roll!</h2>
            <p className="text-sm text-[var(--fg-muted)]">
              Precompiling shaders first eliminates most first-play hitches, or jump straight in.
            </p>
            <div className="flex flex-wrap gap-3">
              <button
                onClick={() => void finishWizard("precompile")}
                className="bc-cta px-6 h-11 rounded-xl font-extrabold text-xs flex items-center gap-2 cursor-pointer"
              >
                <Sparkles className="w-4 h-4" />
                Precompile Shaders
              </button>
              <button
                onClick={() => void finishWizard("game")}
                className="px-6 h-11 rounded-xl bc-btn-soft font-bold text-xs flex items-center gap-2 cursor-pointer"
              >
                <Play className="w-4 h-4" />
                Launch Game Now
              </button>
            </div>
          </>
        )}

        <div className="flex justify-between pt-3 border-t border-[var(--glass-edge)]">
          <button
            disabled={step === 1}
            onClick={() => onStepChange(Math.max(1, step - 1))}
            className="h-8 px-4 rounded-lg bc-btn-soft text-xs font-semibold cursor-pointer disabled:opacity-40"
          >
            Back
          </button>
          {step < 6 && (
            <button
              onClick={() => onStepChange(Math.min(6, step + 1))}
              className="h-8 px-4 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold cursor-pointer"
            >
              {step === 5 ? "Next / Skip →" : "Next →"}
            </button>
          )}
        </div>
      </section>
    </div>
  );
}
