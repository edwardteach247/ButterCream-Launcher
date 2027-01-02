import { useEffect, useMemo, useRef, useState } from "react";
import {
  AlertTriangle,
  CheckCircle2,
  Download,
  ExternalLink,
  FolderCog,
  FolderOpen,
  Loader2,
  PackageCheck,
  RefreshCw,
  ShieldCheck,
  Trash2,
  Upload,
} from "lucide-react";
import {
  applyNextUpdate,
  checkGameRelease,
  checkNextUpdate,
  checkShaderAbi,
  fetchCustomBuildStatus,
  fetchDllPacks,
  importDlssNr,
  importSavesFolder,
  installDllPack,
  installGameRelease,
  isTauriRuntime,
  listGameReleases,
  listenDownloadProgress,
  openFolderNative,
  openSafeExternal,
  persistConfig,
  pickFile,
  pickFolder,
  scanDlssNr,
  syncCustomBuildAgility,
} from "../bridge";
import {
  CustomBuildStatus,
  DlssNrStatus,
  DllPackStatus,
  DownloadProgressEvent,
  GameReleaseInfo,
  GameReleaseSummary,
  LauncherNextConfig,
  NextReleaseCheck,
  RuntimeReadiness,
  ShaderAbiInfo,
  recommendedUpscalerId,
} from "../types";

export type SetupFocusStep = "folder" | "saves" | "build" | "dlls" | null;

interface SetupViewProps {
  cfg: LauncherNextConfig;
  readiness: RuntimeReadiness;
  advancedMode: boolean;
  gpuVendor: string;
  gpuVendorId: number;
  focusStep: SetupFocusStep;
  onFocusHandled: () => void;
  onConfigChange: (next: LauncherNextConfig) => void;
  onRefreshReadiness: () => void;
  onToast: (msg: string) => void;
}

export function SetupView({
  cfg,
  readiness,
  advancedMode,
  gpuVendor,
  gpuVendorId,
  focusStep,
  onFocusHandled,
  onConfigChange,
  onRefreshReadiness,
  onToast,
}: SetupViewProps) {
  const [dlls, setDlls] = useState<DllPackStatus[]>([]);
  const [releases, setReleases] = useState<GameReleaseSummary[]>([]);
  const [selectedTag, setSelectedTag] = useState("");
  const [releaseInfo, setReleaseInfo] = useState<GameReleaseInfo | null>(null);
  const [releaseErr, setReleaseErr] = useState<string | null>(null);
  const [loadingList, setLoadingList] = useState(false);
  const [checkingRel, setCheckingRel] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [progress, setProgress] = useState<DownloadProgressEvent | null>(null);
  const [abiInfo, setAbiInfo] = useState<ShaderAbiInfo | null>(null);
  const [nextUpd, setNextUpd] = useState<NextReleaseCheck | null>(null);
  const [dlss5, setDlss5] = useState<DlssNrStatus | null>(null);
  const [importingSaves, setImportingSaves] = useState(false);
  const [customStatus, setCustomStatus] = useState<CustomBuildStatus | null>(null);
  const [customDirDraft, setCustomDirDraft] = useState(cfg.customBuildDir);
  const [syncingAgility, setSyncingAgility] = useState(false);
  const manifestReqRef = useRef(0);
  const buildRef = useRef<HTMLElement>(null);
  const folderRef = useRef<HTMLElement>(null);
  const savesRef = useRef<HTMLDivElement>(null);
  const dllsRef = useRef<HTMLElement>(null);

  const recommendedDllId = useMemo(
    () => recommendedUpscalerId(gpuVendor, gpuVendorId),
    [gpuVendor, gpuVendorId]
  );

  const upscalerNeedsPrompt = useMemo(
    () =>
      Boolean(
        recommendedDllId &&
          !cfg.upscalerPromptSeen &&
          dlls.some((d) => d.id === recommendedDllId && !d.installed)
      ),
    [recommendedDllId, cfg.upscalerPromptSeen, dlls]
  );

  useEffect(() => {
    if (!focusStep) return;
    const target =
      focusStep === "folder"
        ? folderRef.current
        : focusStep === "saves"
        ? savesRef.current
        : focusStep === "build"
        ? buildRef.current
        : dllsRef.current;
    if (target) {
      target.scrollIntoView({ behavior: "smooth", block: "center" });
    }
    onFocusHandled();
  }, [focusStep]);

  const visibleReleases = useMemo(
    () => (cfg.showPrereleases ? releases : releases.filter((r) => !r.isPrerelease)),
    [releases, cfg.showPrereleases]
  );

  const selectedSummary = useMemo(
    () => visibleReleases.find((r) => r.tag === selectedTag) ?? null,
    [visibleReleases, selectedTag]
  );

  const loadDlls = () => {
    if (isTauriRuntime()) {
      fetchDllPacks().then(setDlls).catch(() => {});
      checkShaderAbi().then(setAbiInfo).catch(() => {});
      scanDlssNr().then(setDlss5).catch(() => {});
    }
  };

  const refreshCustomBuild = (enabled = cfg.customBuildEnabled, dir = cfg.customBuildDir) => {
    if (!isTauriRuntime()) return;
    fetchCustomBuildStatus(enabled, dir).then(setCustomStatus).catch(() => {});
  };

  useEffect(() => {
    setCustomDirDraft(cfg.customBuildDir);
    refreshCustomBuild(cfg.customBuildEnabled, cfg.customBuildDir);
  }, [cfg.customBuildEnabled, cfg.customBuildDir]);

  const applyCustomBuildPatch = async (enabled: boolean, dir: string, toastMsg: string) => {
    const cleanDir = dir.trim().replace(/^"|"$/g, "");
    const optimistic = { ...cfg, customBuildEnabled: enabled, customBuildDir: cleanDir };
    onConfigChange(optimistic);
    setCustomDirDraft(cleanDir);
    if (isTauriRuntime()) {
      try {
        const saved = await persistConfig(optimistic);
        onConfigChange(saved);
        const st = await fetchCustomBuildStatus(saved.customBuildEnabled, saved.customBuildDir);
        setCustomStatus(st);
        checkShaderAbi().then(setAbiInfo).catch(() => {});
        onRefreshReadiness();
      } catch (e) {
        onToast(`Failed saving custom build setting: ${String(e)}`);
        return;
      }
    }
    onToast(toastMsg);
  };

  const handleSyncCustomAgility = async () => {
    if (!isTauriRuntime()) return;
    setSyncingAgility(true);
    try {
      const msg = await syncCustomBuildAgility(cfg.customBuildDir);
      onToast(msg);
      refreshCustomBuild(cfg.customBuildEnabled, cfg.customBuildDir);
      onRefreshReadiness();
    } catch (e) {
      onToast(`Agility SDK sync failed: ${String(e)}`);
    } finally {
      setSyncingAgility(false);
    }
  };

  const resolveReleaseManifest = async (tag: string, notify = false) => {
    const reqId = ++manifestReqRef.current;
    setCheckingRel(true);
    setReleaseErr(null);
    setReleaseInfo(null);
    try {
      const info = await checkGameRelease(tag);
      if (manifestReqRef.current !== reqId) return;
      setReleaseInfo(info);
      if (notify) {
        onToast(
          `Ready: ${info.tag}${info.isPrerelease ? " [PRE]" : ""} (${info.source})`
        );
      }
    } catch (e) {
      if (manifestReqRef.current !== reqId) return;
      const msg = String(e);
      setReleaseErr(msg);
      if (notify) onToast(`Release check failed: ${msg}`);
    } finally {
      if (manifestReqRef.current === reqId) setCheckingRel(false);
    }
  };

  const loadReleaseList = async (notify = false) => {
    if (!isTauriRuntime()) return;
    setLoadingList(true);
    setReleaseErr(null);
    try {
      const list = await listGameReleases();
      setReleases(list);
      if (notify) {
        const preCount = list.filter((r) => r.isPrerelease).length;
        onToast(`Loaded ${list.length} releases (${preCount} prereleases).`);
      }
    } catch (e) {
      const msg = String(e);
      setReleaseErr(msg);
      if (notify) onToast(`Could not load releases: ${msg}`);
    } finally {
      setLoadingList(false);
    }
  };

  useEffect(() => {
    loadDlls();
    void loadReleaseList(false);
    let unsub: (() => void) | undefined;
    listenDownloadProgress((ev) => {
      setProgress(ev);
      if (ev.stage === "done" || ev.stage === "error") {
        setBusyId(null);
        loadDlls();
        refreshCustomBuild();
        onRefreshReadiness();
      }
    }).then((fn) => {
      unsub = fn;
    });
    return () => {
      if (unsub) unsub();
    };
  }, []);

  // Keep selectedTag valid whenever the release list or prerelease toggle changes.
  useEffect(() => {
    if (!isTauriRuntime() || visibleReleases.length === 0) {
      if (releases.length > 0 && visibleReleases.length === 0) {
        setSelectedTag("");
        setReleaseInfo(null);
      }
      return;
    }
    const stillVisible = visibleReleases.some((r) => r.tag === selectedTag);
    if (!stillVisible) {
      const preferred = cfg.showPrereleases
        ? visibleReleases.find((r) => r.isPrerelease)?.tag ??
          visibleReleases.find((r) => r.isLatest)?.tag ??
          visibleReleases[0].tag
        : visibleReleases.find((r) => r.isLatest)?.tag ?? visibleReleases[0].tag;
      setSelectedTag(preferred);
    }
  }, [visibleReleases, releases.length, selectedTag, cfg.showPrereleases]);

  // Fetch manifest details automatically whenever the active selection changes.
  useEffect(() => {
    if (!isTauriRuntime() || !selectedTag) return;
    const summary = visibleReleases.find((r) => r.tag === selectedTag);
    if (summary && summary.hasManifest === false) {
      setReleaseInfo(null);
      setReleaseErr(
        `Release '${summary.tag}' has no launcher manifest.json. Use Open Release to download manually.`
      );
      return;
    }
    void resolveReleaseManifest(selectedTag, false);
  }, [selectedTag]);

  const markSavesPromptSeen = async (msg?: string) => {
    if (!cfg.savesPromptSeen) {
      const next = { ...cfg, savesPromptSeen: true };
      onConfigChange(next);
      if (isTauriRuntime()) {
        try {
          const saved = await persistConfig(next);
          onConfigChange(saved);
        } catch {}
      }
    }
    if (msg) onToast(msg);
  };

  const markUpscalerPromptSeen = async (msg?: string) => {
    if (!cfg.upscalerPromptSeen) {
      const next = { ...cfg, upscalerPromptSeen: true };
      onConfigChange(next);
      if (isTauriRuntime()) {
        try {
          const saved = await persistConfig(next);
          onConfigChange(saved);
        } catch {}
      }
    }
    if (msg) onToast(msg);
  };

  const handleImportSavesClick = async () => {
    const src = await pickFolder("Import saves from LARP, VODKA, or LMB (cancel to skip)");
    if (!src) {
      await markSavesPromptSeen("Skipped save import — step marked complete.");
      return;
    }
    setImportingSaves(true);
    try {
      const msg = await importSavesFolder(src);
      await markSavesPromptSeen(msg);
    } catch (e) {
      await markSavesPromptSeen();
      onToast(`Import failed: ${String(e)}`);
    } finally {
      setImportingSaves(false);
    }
  };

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

  const handleTogglePrereleases = async (checked: boolean) => {
    const optimistic = { ...cfg, showPrereleases: checked };
    onConfigChange(optimistic);
    if (isTauriRuntime()) {
      try {
        const saved = await persistConfig(optimistic);
        onConfigChange(saved);
      } catch (e) {
        onToast(`Failed saving prerelease preference: ${String(e)}`);
      }
      if (checked) {
        setLoadingList(true);
        try {
          const fresh = await listGameReleases();
          setReleases(fresh);
          const newestPre = fresh.find((r) => r.isPrerelease)?.tag;
          if (newestPre) {
            setSelectedTag(newestPre);
            onToast(`Selected latest pre-release: ${newestPre}`);
            return;
          }
          onToast("Pre-releases enabled (none found yet).");
        } catch (e) {
          onToast(`Could not refresh pre-releases: ${String(e)}`);
        } finally {
          setLoadingList(false);
        }
        return;
      }
    }
    onToast(checked ? "Pre-releases enabled in selector." : "Showing stable releases only.");
  };

  const handleRefreshReleases = async () => {
    await loadReleaseList(true);
    if (selectedTag) {
      await resolveReleaseManifest(selectedTag, false);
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

      {/* Compact Custom Build Active Banner when Advanced view is OFF */}
      {readiness.customBuildActive && !advancedMode && (
        <div
          className={`bc-glass rounded-xl p-3.5 flex flex-wrap items-center justify-between gap-2.5 border ${
            readiness.gameExeInstalled
              ? "border-[var(--warn)]/50 bg-[var(--warn)]/10"
              : "border-[var(--danger)]/70 bg-[var(--danger)]/12"
          }`}
        >
          <div className="min-w-0 space-y-0.5">
            <div className="flex items-center gap-2 text-xs font-extrabold">
              <FolderCog className="w-4 h-4 text-[var(--accent)] shrink-0" />
              <span>Custom Local Build Override Active</span>
              <span
                className={`font-mono text-[9.5px] font-extrabold px-1.5 py-0.5 rounded-full ${
                  readiness.gameExeInstalled
                    ? "bg-[var(--ok)]/18 text-[var(--ok)] border border-[var(--ok)]/40"
                    : "bg-[var(--danger)] text-[#1a110c]"
                }`}
              >
                {readiness.customBuildStatus?.shortBadge || "CUSTOM"}
              </span>
            </div>
            <div className="text-[11px] text-[var(--fg-muted)] truncate">
              {readiness.customBuildStatus?.message || "Launching from your custom local folder instead of managed bin\\."}
            </div>
          </div>
          <div className="flex items-center gap-1.5 shrink-0">
            <button
              onClick={() => void applyCustomBuildPatch(false, cfg.customBuildDir, "Disabled custom build override — back to managed bin\\.")}
              className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold cursor-pointer"
            >
              Disable Override
            </button>
            <button
              onClick={() => {
                const next = { ...cfg, advancedMode: true };
                onConfigChange(next);
                if (isTauriRuntime()) void persistConfig(next).then(onConfigChange).catch(() => {});
              }}
              className="h-7 px-2.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[10.5px] font-extrabold cursor-pointer"
            >
              Open Advanced
            </button>
          </div>
        </div>
      )}

      {/* Game Release & Paths */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <section
          ref={buildRef}
          className={`bc-glass rounded-2xl p-5 space-y-3.5 transition ${
            !readiness.gameExeInstalled ? "border-[var(--danger)]/75 bg-[var(--danger)]/8" : ""
          }`}
        >
          <div className="flex items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">ButterCream Release Build</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                GitHub + <span className="font-mono">git.gtahub.st</span> failover · deep diag zip intentionally cut
              </p>
            </div>
            <button
              disabled={loadingList || checkingRel || !!busyId || !isTauriRuntime()}
              onClick={() => void handleRefreshReleases()}
              className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1.5 cursor-pointer disabled:opacity-50"
            >
              <RefreshCw
                className={`w-3.5 h-3.5 ${loadingList || checkingRel ? "animate-spin" : ""}`}
              />
              Refresh
            </button>
          </div>

          <div className="space-y-2">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <label
                htmlFor="bc-release-select"
                className="text-[11px] font-semibold text-[var(--fg-muted)]"
              >
                Select release tag
              </label>
              <label className="inline-flex items-center gap-1.5 text-[11px] font-semibold text-[var(--fg-muted)] cursor-pointer select-none">
                <input
                  type="checkbox"
                  checked={cfg.showPrereleases}
                  onChange={(e) => void handleTogglePrereleases(e.target.checked)}
                  className="accent-[var(--accent)] w-3.5 h-3.5 rounded cursor-pointer"
                />
                Include pre-releases
                {releases.some((r) => r.isPrerelease)
                  ? ` (${releases.filter((r) => r.isPrerelease).length})`
                  : ""}
              </label>
            </div>
            <select
              id="bc-release-select"
              value={selectedTag}
              disabled={loadingList || !!busyId || visibleReleases.length === 0}
              onChange={(e) => setSelectedTag(e.target.value)}
              className="w-full h-9 px-3 rounded-xl bg-[var(--surface)]/85 border border-[var(--glass-edge)] text-xs font-mono text-[var(--fg)] focus:outline-none focus:border-[var(--accent)] disabled:opacity-55"
            >
              {!isTauriRuntime() ? (
                <option value="">Run native EXE to browse releases &amp; pre-releases</option>
              ) : loadingList && visibleReleases.length === 0 ? (
                <option value="">Loading releases from GitHub / Forgejo...</option>
              ) : visibleReleases.length === 0 ? (
                <option value="">No releases match filter (click Refresh)</option>
              ) : (
                visibleReleases.map((r) => {
                  const date = r.publishedAt ? ` · ${r.publishedAt.slice(0, 10)}` : "";
                  const tagBadge = r.isPrerelease
                    ? " [PRE]"
                    : r.isLatest
                    ? " [LATEST]"
                    : "";
                  const instBadge =
                    readiness.installedTag &&
                    readiness.installedTag.toLowerCase() === r.tag.toLowerCase()
                      ? " (installed)"
                      : "";
                  const noMf = r.hasManifest === false ? " (manual)" : "";
                  return (
                    <option key={r.tag} value={r.tag}>
                      {r.tag}
                      {tagBadge}
                      {instBadge}
                      {noMf}
                      {date}
                    </option>
                  );
                })
              )}
            </select>
          </div>

          <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between text-xs">
            <span className="text-[var(--fg-muted)]">
              {readiness.customBuildActive ? "Active Build (Custom)" : "Installed"}
            </span>
            <span className="font-mono font-bold text-[var(--fg)]">
              {readiness.gameExeInstalled
                ? `${readiness.installedTag || "installed"} (${readiness.installedExeName})`
                : readiness.customBuildActive
                ? "Custom build missing/invalid"
                : "Not installed yet"}
            </span>
          </div>
          {readiness.customBuildActive && (
            <div className="text-[10.5px] font-mono text-[var(--warn)]">
              Custom build override active — installing releases writes to managed <span className="underline">bin\</span> only (custom folder untouched).
            </div>
          )}

          <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] font-mono">
            {advancedMode ? (
              <span className="text-[var(--fg-subtle)]">
                Shader ABI:{" "}
                <span className={abiInfo?.ok ? "text-[var(--ok)]" : "text-[var(--fg-muted)]"}>
                  {abiInfo?.summary ?? "—"}
                </span>
              </span>
            ) : (
              <span className="text-[var(--fg-subtle)]">EZ Setup</span>
            )}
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

          {checkingRel && (
            <div className="rounded-xl p-3 bg-[var(--surface)]/55 border border-[var(--glass-edge)] text-[11px] font-mono text-[var(--fg-muted)]">
              Checking manifest for {selectedTag}...
            </div>
          )}

          {!checkingRel && releaseErr && (
            <div className="rounded-xl p-3 bg-[var(--danger)]/10 border border-[var(--danger)]/35 space-y-2">
              <div className="text-[11px] text-[var(--danger)]">{releaseErr}</div>
              {selectedSummary?.releaseUrl && (
                <button
                  onClick={() => void openSafeExternal(selectedSummary.releaseUrl)}
                  className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold inline-flex items-center gap-1 cursor-pointer"
                >
                  <ExternalLink className="w-3 h-3" />
                  Open Release
                </button>
              )}
            </div>
          )}

          {!checkingRel && releaseInfo && (
            <div className="rounded-xl p-3.5 bg-[rgba(var(--accent-rgb),0.1)] border border-[rgba(var(--accent-rgb),0.35)] space-y-2">
              <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
                <span className="font-bold text-[var(--accent)] inline-flex items-center gap-1.5">
                  {releaseInfo.tag}
                  {releaseInfo.isPrerelease && (
                    <span className="font-mono text-[9px] font-extrabold px-1.5 py-0.5 rounded-full bg-[var(--warn)]/20 text-[var(--warn)] border border-[var(--warn)]/40">
                      PRE
                    </span>
                  )}
                  {!releaseInfo.isPrerelease && selectedSummary?.isLatest && (
                    <span className="font-mono text-[9px] font-extrabold px-1.5 py-0.5 rounded-full bg-[var(--ok)]/15 text-[var(--ok)] border border-[var(--ok)]/35">
                      LATEST
                    </span>
                  )}
                </span>
                <span className="font-mono text-[10px] text-[var(--fg-muted)] inline-flex items-center gap-2">
                  {releaseInfo.assetSizeMb > 0 ? `${releaseInfo.assetSizeMb.toFixed(1)} MB · ` : ""}
                  {releaseInfo.assetSha256 ? "SHA-256 · " : ""}
                  {releaseInfo.source}
                  {releaseInfo.releaseUrl && (
                    <button
                      onClick={() => void openSafeExternal(releaseInfo.releaseUrl)}
                      className="text-[var(--accent-2)] hover:underline inline-flex items-center gap-0.5 cursor-pointer"
                    >
                      <ExternalLink className="w-3 h-3" />
                      Notes
                    </button>
                  )}
                </span>
              </div>
              <button
                disabled={!!busyId}
                onClick={() => void handleInstallRelease()}
                className={`w-full h-9 rounded-xl text-xs font-extrabold flex items-center justify-center gap-2 cursor-pointer disabled:opacity-50 ${
                  !readiness.gameExeInstalled
                    ? "bg-[var(--danger)] text-[#1a110c] hover:brightness-105"
                    : "bg-[var(--accent)] text-[var(--accent-fg)]"
                }`}
              >
                <Download className="w-4 h-4" />
                {busyId === "game-build"
                  ? "Installing..."
                  : `Install ${releaseInfo.tag}${releaseInfo.isPrerelease ? " (Pre-release)" : ""}`}
              </button>
            </div>
          )}
        </section>

        {/* Portable Folders */}
        <section
          ref={folderRef}
          className={`bc-glass rounded-2xl p-5 space-y-3 transition ${
            !readiness.gameDirValid || !cfg.savesPromptSeen
              ? "border-[var(--danger)]/75 bg-[var(--danger)]/8"
              : ""
          }`}
        >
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
              req: true,
            },
            {
              field: "savesDir" as const,
              label: "Saves Folder (optional override)",
              val: cfg.savesDir || "(default: data\\7952987A\\saves)",
              ok: true,
              req: false,
            },
            {
              field: "cacheDir" as const,
              label: "Shader Cache Folder (optional override)",
              val: cfg.cacheDir || "(default: cache\\)",
              ok: true,
              req: false,
            },
          ].filter((r) => advancedMode || r.req).map((row) => {
            const needsGame = row.field === "gameDir" && !readiness.gameDirValid;
            return (
              <div
                key={row.field}
                className={`rounded-xl p-2.5 border flex items-center justify-between gap-2 transition ${
                  needsGame
                    ? "bg-[var(--danger)]/14 border-[var(--danger)]/70"
                    : "bg-[var(--surface)]/70 border-[var(--glass-edge)]"
                }`}
              >
                <div className="min-w-0">
                  <div className="text-[10.5px] font-semibold text-[var(--fg-muted)] flex items-center gap-1.5">
                    {row.ok && row.field === "gameDir" && (
                      <CheckCircle2 className="w-3 h-3 text-[var(--ok)]" />
                    )}
                    {row.label}
                    {needsGame && (
                      <span className="font-mono text-[8.5px] font-extrabold px-1.5 py-0.5 rounded bg-[var(--danger)] text-[#1a110c]">
                        REQUIRED
                      </span>
                    )}
                  </div>
                  <div className="font-mono text-[10.5px] text-[var(--fg)] truncate" title={row.val}>
                    {row.val || "Not set"}
                  </div>
                </div>
                <button
                  onClick={() => void handleBrowse(row.field, `Choose ${row.label}`)}
                  className={`h-7 px-3 shrink-0 rounded-lg text-[10.5px] font-extrabold cursor-pointer ${
                    needsGame
                      ? "bg-[var(--danger)] text-[#1a110c] hover:brightness-105"
                      : "bc-btn-soft font-semibold"
                  }`}
                >
                  Browse
                </button>
              </div>
            );
          })}

          {/* Save Import / Skip Prompt right near Game Folder */}
          <div
            ref={savesRef}
            className={`rounded-xl p-2.5 border flex flex-wrap items-center justify-between gap-2 transition ${
              !cfg.savesPromptSeen
                ? "bg-[var(--danger)]/14 border-[var(--danger)]/70"
                : "bg-[var(--surface)]/70 border-[var(--glass-edge)]"
            }`}
          >
            <div className="min-w-0">
              <div className="text-[10.5px] font-semibold text-[var(--fg-muted)] flex items-center gap-1.5">
                {cfg.savesPromptSeen && <CheckCircle2 className="w-3 h-3 text-[var(--ok)]" />}
                Import Existing Saves (LARP / VODKA / LMB)
                {!cfg.savesPromptSeen && (
                  <span className="font-mono text-[8.5px] font-extrabold px-1.5 py-0.5 rounded bg-[var(--danger)] text-[#1a110c]">
                    CLICK OR SKIP
                  </span>
                )}
              </div>
              <div className="text-[10px] text-[var(--fg-subtle)]">
                Optional — import saves now or click Skip to start fresh.
              </div>
            </div>
            <div className="flex items-center gap-1.5 shrink-0">
              <button
                disabled={importingSaves}
                onClick={() => void handleImportSavesClick()}
                className={`h-7 px-2.5 rounded-lg text-[10.5px] font-extrabold flex items-center gap-1 cursor-pointer disabled:opacity-60 ${
                  !cfg.savesPromptSeen
                    ? "bg-[var(--danger)] text-[#1a110c] hover:brightness-105"
                    : "bc-btn-soft font-semibold"
                }`}
              >
                {importingSaves ? (
                  <Loader2 className="w-3 h-3 animate-spin" />
                ) : (
                  <Upload className="w-3 h-3" />
                )}
                {importingSaves ? "Importing..." : "Import Saves"}
              </button>
              {!cfg.savesPromptSeen && !importingSaves && (
                <button
                  onClick={() => void markSavesPromptSeen("Skipped save import — ready to continue.")}
                  className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold cursor-pointer"
                >
                  Skip
                </button>
              )}
            </div>
            {importingSaves && (
              <div className="w-full h-1.5 rounded-full bg-[var(--bg)] overflow-hidden mt-1">
                <div
                  className="h-full w-2/5 rounded-full animate-pulse"
                  style={{ background: "linear-gradient(90deg, var(--accent), var(--accent-2))" }}
                />
              </div>
            )}
          </div>
        </section>
      </div>

      {/* DLL Pack Manager */}
      <section
        ref={dllsRef}
        className={`bc-glass rounded-2xl p-5 space-y-3 transition ${
          !readiness.coreDllsReady || upscalerNeedsPrompt
            ? "border-[var(--danger)]/75 bg-[var(--danger)]/8"
            : ""
        }`}
      >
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
          {dlls.filter((d) => advancedMode || d.required || d.id === recommendedDllId).map((d) => {
            const isRecGpu = d.id === recommendedDllId;
            const showUpscalerSkip = isRecGpu && !d.installed && !cfg.upscalerPromptSeen;
            const needAttention = (d.required && !d.installed) || showUpscalerSkip;
            return (
              <div
                key={d.id}
                className={`rounded-xl p-3 border flex flex-col justify-between gap-2.5 transition ${
                  needAttention
                    ? "bg-[var(--danger)]/14 border-[var(--danger)]/70"
                    : "bg-[var(--surface)]/65 border-[var(--glass-edge)]"
                }`}
              >
                <div>
                  <div className="flex items-center justify-between gap-2">
                    <span className="font-bold text-xs truncate">{d.name}</span>
                    <span
                      className={`font-mono text-[9px] font-bold px-1.5 py-0.5 rounded-full shrink-0 ${
                        d.installed
                          ? "bg-[var(--ok)]/15 text-[var(--ok)]"
                          : showUpscalerSkip
                          ? "bg-[var(--danger)] text-[#1a110c]"
                          : d.required
                          ? "bg-[var(--danger)] text-[#1a110c]"
                          : "bg-[var(--surface)] text-[var(--fg-subtle)] border border-[var(--border)]"
                      }`}
                    >
                      {d.installed ? "OK" : showUpscalerSkip ? "REC / SKIP" : isRecGpu ? "REC" : d.required ? "REQ" : "OPT"}
                    </span>
                  </div>
                  <p className="text-[10.5px] text-[var(--fg-muted)] mt-1">{d.description}</p>
                </div>
                <div className="flex items-center gap-1.5">
                  <button
                    disabled={!!busyId}
                    onClick={() => void handleInstallDll(d.id)}
                    className={`flex-1 h-8 rounded-lg text-[11px] font-extrabold cursor-pointer disabled:opacity-50 ${
                      d.installed
                        ? "bc-btn-soft font-bold"
                        : needAttention
                        ? "bg-[var(--danger)] text-[#1a110c] hover:brightness-105"
                        : "bg-[var(--accent)] text-[var(--accent-fg)] hover:brightness-105"
                    }`}
                  >
                    {busyId === d.id
                      ? "Downloading..."
                      : d.installed
                      ? "Re-download / Repair"
                      : "Download"}
                  </button>
                  {showUpscalerSkip && (
                    <button
                      disabled={busyId === d.id}
                      onClick={() =>
                        void markUpscalerPromptSeen(
                          `Skipped ${d.name} — you can download it anytime in Setup.`
                        )
                      }
                      className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer disabled:opacity-50"
                    >
                      Skip
                    </button>
                  )}
                </div>
              </div>
            );
          })}
        </div>
        {!advancedMode && dlls.some((d) => !d.required) && (
          <p className="text-[11px] text-[var(--fg-subtle)]">
            Showing required runtime packs plus your GPU&apos;s recommended upscaler (optional — download or click Skip). Toggle <strong>Advanced</strong> (top right) for all optional DLL packs and DLSS 5 NR.
          </p>
        )}
      </section>

      {/* Custom Local Build Folder Override (Advanced) */}
      {advancedMode && (
      <section
        className={`bc-glass rounded-2xl p-5 space-y-3.5 transition ${
          cfg.customBuildEnabled && customStatus && !customStatus.valid
            ? "border-[var(--danger)]/75 bg-[var(--danger)]/8"
            : cfg.customBuildEnabled && customStatus?.agilityMismatchNote
            ? "border-[var(--warn)]/60 bg-[var(--warn)]/6"
            : ""
        }`}
      >
        <div className="flex flex-wrap items-start justify-between gap-2">
          <div>
            <h2 className="text-base font-extrabold flex items-center gap-2">
              <FolderCog className="w-4 h-4 text-[var(--accent)]" />
              Custom Local Build Folder (Advanced Override)
            </h2>
            <p className="text-[11px] text-[var(--fg-muted)]">
              Run your own compiled <span className="font-mono">ButterCream.exe</span> / <span className="font-mono">larp.exe</span> for Launch, Precompile &amp; Diagnostics Lite. Managed <span className="font-mono">bin\</span> downloads never overwrite it.
            </p>
          </div>
          <span
            className={`font-mono text-[9.5px] font-extrabold px-2 py-0.5 rounded-full shrink-0 border ${
              customStatus?.status === "ready"
                ? "bg-[var(--ok)]/16 text-[var(--ok)] border-[var(--ok)]/40"
                : customStatus?.status === "missing"
                ? "bg-[var(--danger)] text-[#1a110c] border-transparent"
                : customStatus?.status === "paused"
                ? "bg-[var(--warn)]/16 text-[var(--warn)] border-[var(--warn)]/40"
                : "bg-[var(--surface)] text-[var(--fg-subtle)] border-[var(--border)]"
            }`}
          >
            {customStatus?.status ? customStatus.status.toUpperCase() : cfg.customBuildEnabled ? "CHECKING" : "DISABLED"}
          </span>
        </div>

        <label className="inline-flex items-center gap-2 text-xs font-bold cursor-pointer select-none">
          <input
            type="checkbox"
            checked={cfg.customBuildEnabled}
            onChange={(e) =>
              void applyCustomBuildPatch(
                e.target.checked,
                customDirDraft,
                e.target.checked
                  ? "Custom local build override enabled."
                  : "Custom local build override disabled — using managed bin\\."
              )
            }
            className="accent-[var(--accent)] w-4 h-4 cursor-pointer"
          />
          Use custom local build folder instead of managed <span className="font-mono font-semibold text-[var(--accent)]">bin\</span>
        </label>

        <div className="flex flex-wrap items-center gap-2">
          <input
            type="text"
            value={customDirDraft}
            onChange={(e) => setCustomDirDraft(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter") {
                void applyCustomBuildPatch(cfg.customBuildEnabled, customDirDraft, "Saved custom build folder.");
              }
            }}
            onBlur={() => {
              if (customDirDraft.trim() !== cfg.customBuildDir.trim()) {
                void applyCustomBuildPatch(cfg.customBuildEnabled, customDirDraft, "Saved custom build folder.");
              }
            }}
            placeholder="Absolute path, e.g. D:\builds\buttercream-dev"
            className="flex-1 min-w-[260px] h-9 px-3 rounded-xl bg-[var(--surface)]/85 border border-[var(--glass-edge)] text-xs font-mono text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
          />
          {customDirDraft.trim() !== cfg.customBuildDir.trim() && (
            <button
              onClick={() => void applyCustomBuildPatch(cfg.customBuildEnabled, customDirDraft, "Saved custom build folder.")}
              className="h-9 px-3 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-extrabold cursor-pointer"
            >
              Apply
            </button>
          )}
          <button
            disabled={!isTauriRuntime()}
            onClick={async () => {
              const picked = await pickFolder("Select Custom Local Build Folder (ButterCream.exe / larp.exe)");
              if (!picked) return;
              await applyCustomBuildPatch(true, picked, "Selected & enabled custom local build folder.");
            }}
            className="h-9 px-3 rounded-xl bc-btn-soft text-xs font-semibold cursor-pointer disabled:opacity-50"
          >
            Browse...
          </button>
          {cfg.customBuildDir && (
            <button
              onClick={() => void openFolderNative(cfg.customBuildDir).catch((e) => onToast(String(e)))}
              className="h-9 px-3 rounded-xl bc-btn-soft text-xs font-semibold flex items-center gap-1 cursor-pointer"
            >
              <FolderOpen className="w-3.5 h-3.5" />
              Open
            </button>
          )}
          {(cfg.customBuildDir || cfg.customBuildEnabled) && (
            <button
              onClick={() => void applyCustomBuildPatch(false, "", "Cleared custom local build folder.")}
              className="h-9 px-3 rounded-xl bc-btn-soft text-xs font-semibold flex items-center gap-1 cursor-pointer"
            >
              <Trash2 className="w-3.5 h-3.5" />
              Clear
            </button>
          )}
        </div>

        <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] space-y-1.5 text-xs">
          <div
            className={`font-mono text-[11px] font-bold ${
              customStatus?.status === "ready"
                ? "text-[var(--ok)]"
                : customStatus?.status === "missing"
                ? "text-[var(--danger)]"
                : customStatus?.status === "paused"
                ? "text-[var(--warn)]"
                : "text-[var(--fg-muted)]"
            }`}
          >
            {customStatus?.message || (cfg.customBuildEnabled ? "Validating custom build folder..." : "Disabled (using managed bin\\ build).")}
          </div>
          {customStatus?.exeName && (
            <div className="flex flex-wrap items-center gap-x-4 gap-y-1 font-mono text-[10.5px] text-[var(--fg-subtle)]">
              <span>Exe: <strong className="text-[var(--fg)]">{customStatus.exeName}</strong></span>
              {customStatus.version && <span>Ver: <strong className="text-[var(--fg)]">{customStatus.version}</strong></span>}
              {customStatus.gitSha && <span>SHA: <strong className="text-[var(--accent)]">{customStatus.gitSha}</strong></span>}
              {customStatus.builtUtc && <span>Built: <strong className="text-[var(--fg)]">{customStatus.builtUtc}</strong></span>}
              {customStatus.sizeMb > 0 && <span>Size: <strong className="text-[var(--fg)]">{customStatus.sizeMb.toFixed(1)} MB</strong></span>}
              <span>
                Agility SDK:{" "}
                <strong className={customStatus.agilityMismatchNote ? "text-[var(--warn)]" : "text-[var(--ok)]"}>
                  {customStatus.agilityMinor !== null ? `1.${customStatus.agilityMinor}` : "missing"}
                </strong>
                {customStatus.managedAgilityMinor !== null ? ` (bin\\: 1.${customStatus.managedAgilityMinor})` : ""}
              </span>
            </div>
          )}
        </div>

        {customStatus?.agilityMismatchNote && (
          <div className="rounded-xl p-3 bg-[var(--warn)]/12 border border-[var(--warn)]/45 flex flex-wrap items-center justify-between gap-2">
            <div className="flex items-start gap-2 text-[11px] text-[var(--fg)] min-w-0 flex-1">
              <AlertTriangle className="w-4 h-4 text-[var(--warn)] shrink-0 mt-0.5" />
              <span>{customStatus.agilityMismatchNote}</span>
            </div>
            <button
              disabled={syncingAgility || !isTauriRuntime()}
              onClick={() => void handleSyncCustomAgility()}
              className="h-8 px-3 shrink-0 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-extrabold cursor-pointer disabled:opacity-50"
            >
              {syncingAgility ? "Syncing..." : "Sync Agility SDK"}
            </button>
          </div>
        )}
      </section>
      )}

      {/* DLSS 5 Neural Rendering Scanner & Importer (Advanced) */}
      {advancedMode && (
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
      )}
    </div>
  );
}
