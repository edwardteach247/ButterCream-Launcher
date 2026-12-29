import { useEffect, useState } from "react";
import {
  CheckCircle2,
  Download,
  FolderOpen,
  PackageCheck,
  RefreshCw,
  ShieldCheck,
} from "lucide-react";
import {
  applyNextUpdate,
  checkGameRelease,
  checkNextUpdate,
  checkShaderAbi,
  fetchDllPacks,
  importDlssNr,
  installDllPack,
  installGameRelease,
  isTauriRuntime,
  listenDownloadProgress,
  openFolderNative,
  openSafeExternal,
  persistConfig,
  pickFile,
  pickFolder,
  scanDlssNr,
} from "../bridge";
import {
  DlssNrStatus,
  DllPackStatus,
  DownloadProgressEvent,
  GameReleaseInfo,
  LauncherNextConfig,
  NextReleaseCheck,
  RuntimeReadiness,
  ShaderAbiInfo,
} from "../types";

interface SetupViewProps {
  cfg: LauncherNextConfig;
  readiness: RuntimeReadiness;
  onConfigChange: (next: LauncherNextConfig) => void;
  onRefreshReadiness: () => void;
  onToast: (msg: string) => void;
}

export function SetupView({
  cfg,
  readiness,
  onConfigChange,
  onRefreshReadiness,
  onToast,
}: SetupViewProps) {
  const [dlls, setDlls] = useState<DllPackStatus[]>([]);
  const [releaseInfo, setReleaseInfo] = useState<GameReleaseInfo | null>(null);
  const [checkingRel, setCheckingRel] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [progress, setProgress] = useState<DownloadProgressEvent | null>(null);
  const [abiInfo, setAbiInfo] = useState<ShaderAbiInfo | null>(null);
  const [nextUpd, setNextUpd] = useState<NextReleaseCheck | null>(null);
  const [dlss5, setDlss5] = useState<DlssNrStatus | null>(null);

  const loadDlls = () => {
    if (isTauriRuntime()) {
      fetchDllPacks().then(setDlls).catch(() => {});
      checkShaderAbi().then(setAbiInfo).catch(() => {});
      scanDlssNr().then(setDlss5).catch(() => {});
    }
  };

  useEffect(() => {
    loadDlls();
    let unsub: (() => void) | undefined;
    listenDownloadProgress((ev) => {
      setProgress(ev);
      if (ev.stage === "done" || ev.stage === "error") {
        setBusyId(null);
        loadDlls();
        onRefreshReadiness();
      }
    }).then((fn) => {
      unsub = fn;
    });
    return () => {
      if (unsub) unsub();
    };
  }, []);

  const handleBrowse = async (field: "gameDir" | "savesDir" | "cacheDir", title: string) => {
    const picked = await pickFolder(title);
    if (!picked) return;
    try {
      const saved = await persistConfig({ ...cfg, [field]: picked });
      onConfigChange(saved);
      onRefreshReadiness();
      onToast(`Saved ${field}.`);
    } catch (e) {
      onToast(`Failed saving path: ${String(e)}`);
    }
  };

  const handleCheckRelease = async () => {
    setCheckingRel(true);
    try {
      const info = await checkGameRelease();
      setReleaseInfo(info);
      onToast(`Latest release: ${info.tag} (${info.source})`);
    } catch (e) {
      onToast(`Check failed: ${String(e)}`);
    } finally {
      setCheckingRel(false);
    }
  };

  const handleInstallRelease = async () => {
    if (!releaseInfo) return;
    setBusyId("game-build");
    try {
      const msg = await installGameRelease(releaseInfo);
      onToast(msg);
    } catch (e) {
      onToast(`Install failed: ${String(e)}`);
      setBusyId(null);
    }
  };

  const handleInstallDll = async (packId: string) => {
    setBusyId(packId);
    try {
      const msg = await installDllPack(packId);
      onToast(msg);
    } catch (e) {
      onToast(`DLL install failed: ${String(e)}`);
      setBusyId(null);
    }
  };

  const pct =
    progress && progress.totalBytes && progress.totalBytes > 0
      ? Math.min(100, Math.round((progress.downloadedBytes / progress.totalBytes) * 100))
      : null;

  return (
    <div className="space-y-4 bc-view-enter">
      {/* Live Download Progress Banner */}
      {progress && (
        <div className="bc-glass rounded-xl p-3.5 border-[rgba(var(--accent-rgb),0.45)] space-y-2">
          <div className="flex items-center justify-between text-xs">
            <span className="font-bold">
              {progress.label}{" "}
              <span className="font-mono font-normal text-[var(--fg-muted)]">
                · {progress.stage}
              </span>
            </span>
            <span className="font-mono text-[11px] text-[var(--accent)]">
              {pct !== null ? `${pct}%` : progress.message}
            </span>
          </div>
          <div className="h-2 rounded-full bg-[var(--surface)] overflow-hidden">
            <div
              className="h-full rounded-full transition-all"
              style={{
                width: `${pct ?? (progress.stage === "done" ? 100 : 35)}%`,
                background:
                  progress.stage === "error"
                    ? "var(--danger)"
                    : "linear-gradient(90deg, var(--accent), var(--accent-2))",
              }}
            />
          </div>
          <div className="text-[11px] text-[var(--fg-subtle)]">{progress.message}</div>
        </div>
      )}

      {/* Game Release & Paths */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <section className="bc-glass rounded-2xl p-5 space-y-3.5">
          <div className="flex items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">ButterCream Release Build</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                GitHub + <span className="font-mono">git.gtahub.st</span> failover · deep diag zip intentionally cut
              </p>
            </div>
            <button
              disabled={checkingRel || !!busyId || !isTauriRuntime()}
              onClick={() => void handleCheckRelease()}
              className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
            >
              <RefreshCw className={`w-3.5 h-3.5 ${checkingRel ? "animate-spin" : ""}`} />
              Check Latest
            </button>
          </div>

          <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between text-xs">
            <span className="text-[var(--fg-muted)]">Installed</span>
            <span className="font-mono font-bold text-[var(--fg)]">
              {readiness.gameExeInstalled
                ? `${readiness.installedTag || "installed"} (${readiness.installedExeName})`
                : "Not installed yet"}
            </span>
          </div>

          <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] font-mono">
            <span className="text-[var(--fg-subtle)]">
              Shader ABI:{" "}
              <span className={abiInfo?.ok ? "text-[var(--ok)]" : "text-[var(--fg-muted)]"}>
                {abiInfo?.summary ?? "—"}
              </span>
            </span>
            <button
              disabled={!isTauriRuntime()}
              onClick={() =>
                void checkNextUpdate()
                  .then((u) => {
                    setNextUpd(u);
                    onToast(
                      u.updateAvailable
                        ? `Launcher Next ${u.latestNextTag} available!`
                        : `Next v${u.currentVersion} is current (stable: ${u.stableLatestTag || "?"}).`
                    );
                  })
                  .catch((e) => onToast(`Update check failed: ${String(e)}`))
              }
              className="text-[var(--accent)] hover:underline cursor-pointer disabled:opacity-50"
            >
              {nextUpd?.latestNextTag
                ? `Next: ${nextUpd.latestNextTag} · Stable: ${nextUpd.stableLatestTag || "?"}`
                : "Check Launcher Updates"}
            </button>
            {nextUpd?.updateAvailable && (
              <button
                onClick={() =>
                  void applyNextUpdate(nextUpd.assetUrl)
                    .then((m) => onToast(m))
                    .catch((e) => onToast(`Self-update failed: ${String(e)}`))
                }
                className="px-2 py-0.5 rounded bg-[var(--accent)] text-[var(--accent-fg)] font-bold cursor-pointer"
              >
                Update Now
              </button>
            )}
            {nextUpd?.releaseUrl && (
              <button
                onClick={() => void openSafeExternal(nextUpd.releaseUrl)}
                className="text-[var(--accent-2)] hover:underline cursor-pointer"
              >
                Notes
              </button>
            )}
          </div>

          {releaseInfo && (
            <div className="rounded-xl p-3.5 bg-[rgba(var(--accent-rgb),0.1)] border border-[rgba(var(--accent-rgb),0.35)] space-y-2">
              <div className="flex items-center justify-between text-xs">
                <span className="font-bold text-[var(--accent)]">
                  Latest: {releaseInfo.tag}
                </span>
                <span className="font-mono text-[10px] text-[var(--fg-muted)]">
                  {releaseInfo.assetSizeMb > 0 ? `${releaseInfo.assetSizeMb.toFixed(1)} MB` : ""} · {releaseInfo.source}
                </span>
              </div>
              <button
                disabled={!!busyId}
                onClick={() => void handleInstallRelease()}
                className="w-full h-9 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-extrabold flex items-center justify-center gap-2 cursor-pointer disabled:opacity-50"
              >
                <Download className="w-4 h-4" />
                {busyId === "game-build" ? "Installing..." : `Install ${releaseInfo.tag}`}
              </button>
            </div>
          )}
        </section>

        {/* Portable Folders */}
        <section className="bc-glass rounded-2xl p-5 space-y-3">
          <div className="flex items-center justify-between">
            <div>
              <h2 className="text-base font-extrabold">Folders (Portable Relative Paths)</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                Same-drive folders save relative so moving your folder stays wired up.
              </p>
            </div>
            {readiness.portableRoot && (
              <button
                onClick={() => void openFolderNative(readiness.portableRoot)}
                className="h-8 px-2.5 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1 cursor-pointer"
              >
                <FolderOpen className="w-3.5 h-3.5" />
                Open Root
              </button>
            )}
          </div>

          {[
            {
              field: "gameDir" as const,
              label: "Game Files (game_scarlett_master.exe)",
              val: cfg.gameDir,
              ok: readiness.gameDirValid,
            },
            {
              field: "savesDir" as const,
              label: "Saves Folder (optional override)",
              val: cfg.savesDir || "(default: data\\7952987A\\saves)",
              ok: true,
            },
            {
              field: "cacheDir" as const,
              label: "Shader Cache Folder (optional override)",
              val: cfg.cacheDir || "(default: cache\\)",
              ok: true,
            },
          ].map((row) => (
            <div
              key={row.field}
              className="rounded-xl p-2.5 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-2"
            >
              <div className="min-w-0">
                <div className="text-[10.5px] font-semibold text-[var(--fg-muted)] flex items-center gap-1.5">
                  {row.ok && row.field === "gameDir" && (
                    <CheckCircle2 className="w-3 h-3 text-[var(--ok)]" />
                  )}
                  {row.label}
                </div>
                <div className="font-mono text-[10.5px] text-[var(--fg)] truncate" title={row.val}>
                  {row.val || "Not set"}
                </div>
              </div>
              <button
                onClick={() => void handleBrowse(row.field, `Choose ${row.label}`)}
                className="h-7 px-2.5 shrink-0 rounded-lg bc-btn-soft text-[10.5px] font-semibold cursor-pointer"
              >
                Browse
              </button>
            </div>
          ))}
        </section>
      </div>

      {/* DLL Pack Manager */}
      <section className="bc-glass rounded-2xl p-5 space-y-3">
        <div className="flex items-center justify-between">
          <div>
            <h2 className="text-base font-extrabold flex items-center gap-2">
              <PackageCheck className="w-4 h-4 text-[var(--accent)]" />
              Runtime DLL Packs
            </h2>
            <p className="text-[11px] text-[var(--fg-muted)]">
              Direct HTTPS streaming downloads with PE checks &amp; SHA-256 verification (SDL3 &amp; MFG-Unlocker).
            </p>
          </div>
          <span className="font-mono text-[10px] text-[var(--ok)] inline-flex items-center gap-1">
            <ShieldCheck className="w-3.5 h-3.5" />
            Core Ready: {readiness.coreDllsReady ? "YES" : "NO"}
          </span>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-2.5">
          {dlls.map((d) => (
            <div
              key={d.id}
              className="rounded-xl p-3 bg-[var(--surface)]/65 border border-[var(--glass-edge)] flex flex-col justify-between gap-2.5"
            >
              <div>
                <div className="flex items-center justify-between gap-2">
                  <span className="font-bold text-xs truncate">{d.name}</span>
                  <span
                    className={`font-mono text-[9px] font-bold px-1.5 py-0.5 rounded-full shrink-0 ${
                      d.installed
                        ? "bg-[var(--ok)]/15 text-[var(--ok)]"
                        : d.required
                        ? "bg-[var(--danger)]/15 text-[var(--danger)]"
                        : "bg-[var(--surface)] text-[var(--fg-subtle)] border border-[var(--border)]"
                    }`}
                  >
                    {d.installed ? "OK" : d.required ? "REQ" : "OPT"}
                  </span>
                </div>
                <p className="text-[10.5px] text-[var(--fg-muted)] mt-1">{d.description}</p>
              </div>
              <button
                disabled={!!busyId}
                onClick={() => void handleInstallDll(d.id)}
                className={`h-8 rounded-lg text-[11px] font-bold cursor-pointer disabled:opacity-50 ${
                  d.installed
                    ? "bc-btn-soft"
                    : "bg-[var(--accent)] text-[var(--accent-fg)] hover:brightness-105"
                }`}
              >
                {busyId === d.id
                  ? "Downloading..."
                  : d.installed
                  ? "Re-download / Repair"
                  : "Download"}
              </button>
            </div>
          ))}
        </div>
      </section>

      {/* DLSS 5 Neural Rendering Scanner & Importer */}
      <section className="bc-glass rounded-2xl p-5 space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div>
            <h2 className="text-base font-extrabold">Optional DLSS 5 NR (nvngx_dlssnr.dll)</h2>
            <p className="text-[11px] text-[var(--fg-muted)]">
              Not hosted on GitHub. Scans local Steam / Epic / Xbox libraries or lets you import a signed copy (RTX 50, default OFF).
            </p>
          </div>
          <button
            disabled={!isTauriRuntime()}
            onClick={async () => {
              const p = await pickFile("Select signed nvngx_dlssnr.dll", ["dll"]);
              if (!p) return;
              importDlssNr(p)
                .then((m) => { loadDlls(); onToast(m); })
                .catch((e) => onToast(`DLSS 5 import failed: ${String(e)}`));
            }}
            className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-bold cursor-pointer disabled:opacity-50"
          >
            Import nvngx_dlssnr.dll...
          </button>
        </div>
        <div className="text-xs font-mono text-[var(--fg-muted)]">
          Status:{" "}
          <span className={dlss5?.installed ? "text-[var(--ok)] font-bold" : "text-[var(--fg-subtle)]"}>
            {dlss5?.installed
              ? `Installed (${dlss5.sizeMb.toFixed(1)} MB · PE sig dir: ${dlss5.hasPeSecurityDir ? "YES" : "NO"})`
              : "Not installed (0 B VRAM when disabled)"}
          </span>
        </div>
        {dlss5 && dlss5.candidates.length > 0 && (
          <div className="space-y-1.5">
            {dlss5.candidates.slice(0, 5).map((c) => (
              <div
                key={c.path}
                className="rounded-xl p-2.5 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-2"
              >
                <div className="min-w-0">
                  <div className="font-mono text-[10.5px] truncate">{c.path}</div>
                  <div className="font-mono text-[9.5px] text-[var(--fg-subtle)]">
                    {c.sizeMb.toFixed(1)} MB · PE sig dir: {c.hasPeSecurityDir ? "YES" : "NO"}
                  </div>
                </div>
                <button
                  disabled={!c.hasPeSecurityDir}
                  onClick={() =>
                    void importDlssNr(c.path)
                      .then((m) => { loadDlls(); onToast(m); })
                      .catch((e) => onToast(String(e)))
                  }
                  className="h-7 px-2.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[10.5px] font-bold cursor-pointer disabled:opacity-40"
                >
                  Import
                </button>
              </div>
            ))}
          </div>
        )}
      </section>
    </div>
  );
}
