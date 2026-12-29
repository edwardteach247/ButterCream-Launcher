import { useState } from "react";
import { CheckCircle2, FolderOpen, Play, Sparkles } from "lucide-react";
import { persistConfig, pickFolder } from "../bridge";
import {
  LauncherNextConfig,
  RuntimeReadiness,
  SystemSnapshot,
  THEMES,
  ThemeId,
} from "../types";

interface EasyModeViewProps {
  cfg: LauncherNextConfig;
  snapshot: SystemSnapshot;
  readiness: RuntimeReadiness;
  onThemeSelect: (id: ThemeId) => void;
  onConfigChange: (next: LauncherNextConfig) => void;
  onNavigate: (tab: "setup" | "play") => void;
  onLaunch: (mode: "precompile" | "game") => void;
  onToast: (msg: string) => void;
}

export function EasyModeView({
  cfg,
  snapshot,
  readiness,
  onThemeSelect,
  onConfigChange,
  onNavigate,
  onLaunch,
  onToast,
}: EasyModeViewProps) {
  const [step, setStep] = useState(1);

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
      <div className="flex items-center gap-2">
        {[1, 2, 3, 4].map((n) => (
          <button
            key={n}
            onClick={() => setStep(n)}
            className={`h-8 px-3.5 rounded-full text-xs font-bold cursor-pointer border transition ${
              step === n
                ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                : n < step
                ? "bg-[var(--ok)]/15 text-[var(--ok)] border-[var(--ok)]/30"
                : "bc-glass text-[var(--fg-muted)]"
            }`}
          >
            Step {n}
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
            onClick={() => setStep((s) => Math.max(1, s - 1))}
            className="h-8 px-4 rounded-lg bc-btn-soft text-xs font-semibold cursor-pointer disabled:opacity-40"
          >
            Back
          </button>
          {step < 4 && (
            <button
              onClick={() => setStep((s) => Math.min(4, s + 1))}
              className="h-8 px-4 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold cursor-pointer"
            >
              Next →
            </button>
          )}
        </div>
      </section>
    </div>
  );
}
