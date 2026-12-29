import { useEffect, useState } from "react";
import {
  AlertTriangle,
  Plus,
  Puzzle,
  RefreshCw,
  ShieldCheck,
  Trash2,
} from "lucide-react";
import {
  checkViperLatest,
  checkViseCatalog,
  fetchMods,
  importModDll,
  installViperFramework,
  isTauriRuntime,
  openFolderNative,
  openSafeExternal,
  pickFile,
  removeMod,
  setViperEnabled,
  toggleMod,
} from "../bridge";
import { ModsOverview, ViseCatalogInfo } from "../types";

interface ModsViewProps {
  advancedMode: boolean;
  onToast: (msg: string) => void;
}

export function ModsView({ advancedMode, onToast }: ModsViewProps) {
  const [data, setData] = useState<ModsOverview | null>(null);
  const [latestTag, setLatestTag] = useState<string | null>(null);
  const [viseInfo, setViseInfo] = useState<ViseCatalogInfo | null>(null);
  const [checking, setChecking] = useState(false);
  const [installingViper, setInstallingViper] = useState(false);
  const [viperErr, setViperErr] = useState<string | null>(null);

  const refresh = () => {
    if (isTauriRuntime()) {
      fetchMods().then(setData).catch(() => {});
    }
  };

  useEffect(() => {
    refresh();
  }, []);

  const handleMasterToggle = async () => {
    if (!data) return;
    await setViperEnabled(!data.enabled);
    refresh();
    onToast(`VIper mods ${!data.enabled ? "enabled" : "disabled"}.`);
  };

  const handleToggleMod = async (fileName: string, next: boolean) => {
    await toggleMod(fileName, next);
    refresh();
  };

  const handleImport = async () => {
    const picked = await pickFile("Import .dll or .asi Mod", ["dll", "asi"]);
    if (!picked) return;
    try {
      const m = await importModDll(picked);
      refresh();
      onToast(
        m.audit.hasLegacyPadHost
          ? `Imported ${m.fileName} (WARNING: legacy pad_host detected!)`
          : `Imported ${m.fileName} (PE verified).`
      );
    } catch (e) {
      onToast(`Import failed: ${String(e)}`);
    }
  };

  const handleRemove = async (fileName: string) => {
    await removeMod(fileName);
    refresh();
    onToast(`Removed ${fileName}.`);
  };

  const handleCheckUpdate = async () => {
    setChecking(true);
    try {
      const tag = await checkViperLatest();
      setLatestTag(tag);
      onToast(`Latest VIper release: ${tag}`);
    } catch (e) {
      onToast(`Check failed: ${String(e)}`);
    } finally {
      setChecking(false);
    }
  };

  if (!data) {
    return (
      <div className="bc-glass rounded-2xl p-6 text-sm text-[var(--fg-muted)]">
        Run the native <span className="font-mono text-[var(--fg)]">ButterCream-Launcher-Next.exe</span>{" "}
        to scan VIper DLL exports in pure Rust and manage mods.
      </div>
    );
  }

  return (
    <div className="space-y-4 bc-view-enter">
      <div className="bc-glass rounded-2xl p-5 space-y-4">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h2 className="text-lg font-extrabold flex items-center gap-2">
              <Puzzle className="w-4 h-4 text-[var(--accent)]" />
              VIper / DLL Mods Manager
            </h2>
            <p className="text-xs text-[var(--fg-muted)] mt-0.5">
              Pure-Rust PE export scanner (zero runtime Add-Type C# compilation) + VISE mirror status.
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {advancedMode && (
              <>
                <button
                  onClick={() =>
                    void checkViseCatalog()
                      .then((v) => {
                        setViseInfo(v);
                        onToast(`VISE ${v.latestVersion} (${v.source})`);
                      })
                      .catch((e) => onToast(`VISE check failed: ${String(e)}`))
                  }
                  className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
                >
                  {viseInfo ? `VISE ${viseInfo.latestVersion}` : "Check VISE Store"}
                </button>
                {viseInfo && (
                  <button
                    onClick={() => void openSafeExternal(viseInfo.downloadUrl)}
                    className="text-[10.5px] font-semibold text-[var(--accent)] hover:underline cursor-pointer"
                  >
                    Open VISE →
                  </button>
                )}
                <button
                  onClick={() => void handleCheckUpdate()}
                  disabled={checking}
                  className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1.5 cursor-pointer"
                >
                  <RefreshCw className={`w-3.5 h-3.5 ${checking ? "animate-spin" : ""}`} />
                  {latestTag ? `VIper ${latestTag}` : "Check VIper"}
                </button>
              </>
            )}
            <button
              onClick={() => void handleImport()}
              className="h-8 px-3 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5" />
              Import .dll/.asi
            </button>
          </div>
        </div>

        <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
          <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between">
            <div>
              <div className="text-xs font-bold">VIper Framework</div>
              <div className="font-mono text-[10px] text-[var(--fg-subtle)]">
                {data.frameworkInstalled
                  ? `viper_core.dll ${data.frameworkVersion ? `v${data.frameworkVersion}` : "present"}`
                  : "Not installed yet"}
              </div>
            </div>
            {data.frameworkInstalled ? (
              <div className="flex items-center gap-2">
                {advancedMode && (
                  <>
                    <span className="font-mono text-[10px] font-bold text-[var(--ok)] inline-flex items-center gap-1">
                      <ShieldCheck className="w-3.5 h-3.5" />
                      {data.frameworkAudit?.hasViperHomeDir ? "VIPER_HOME_DIR" : "Installed"}
                    </span>
                    <button
                      onClick={() => void openFolderNative(data.viperDir)}
                      className="text-[10.5px] font-semibold text-[var(--fg-muted)] hover:underline cursor-pointer"
                    >
                      Open
                    </button>
                  </>
                )}
                <button
                  disabled={installingViper}
                  onClick={() => {
                    setInstallingViper(true);
                    setViperErr(null);
                    installViperFramework()
                      .then((m) => { refresh(); onToast(m); })
                      .catch((e) => {
                        const msg = String(e);
                        setViperErr(msg);
                        onToast(`VIper update failed: ${msg}`);
                      })
                      .finally(() => setInstallingViper(false));
                  }}
                  className="text-[10.5px] font-semibold text-[var(--accent)] hover:underline cursor-pointer disabled:opacity-50"
                >
                  {installingViper ? "Updating..." : "Update"}
                </button>
              </div>
            ) : (
              <div className="flex items-center gap-2">
                <button
                  disabled={installingViper}
                  onClick={() => {
                    setInstallingViper(true);
                    setViperErr(null);
                    installViperFramework()
                      .then((m) => { refresh(); onToast(m); })
                      .catch((e) => {
                        const msg = String(e);
                        setViperErr(msg);
                        onToast(`VIper install failed: ${msg}`);
                      })
                      .finally(() => setInstallingViper(false));
                  }}
                  className="h-7 px-2.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[10.5px] font-bold cursor-pointer disabled:opacity-50"
                >
                  {installingViper ? "Installing..." : "Install VIper"}
                </button>
                <button
                  onClick={() =>
                    void openSafeExternal("https://github.com/viper-community/viper/releases/latest")
                  }
                  className="text-[10.5px] font-semibold text-[var(--fg-muted)] hover:underline cursor-pointer"
                >
                  GitHub
                </button>
              </div>
            )}
          </div>

          <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between">
            <div>
              <div className="text-xs font-bold">Mod Loading Master Switch</div>
              <div className="text-[10.5px] text-[var(--fg-subtle)]">
                Saved in <span className="font-mono">viper\viper-state.json</span>
              </div>
            </div>
            <button
              onClick={() => void handleMasterToggle()}
              className={`h-8 px-3.5 rounded-lg text-[11px] font-bold cursor-pointer ${
                data.enabled
                  ? "bg-[var(--accent)] text-[var(--accent-fg)]"
                  : "bc-btn-soft"
              }`}
            >
              {data.enabled ? "Enabled" : "Disabled"}
            </button>
          </div>
        </div>

        {viperErr && (
          <div className="rounded-xl p-3 bg-[var(--danger)]/12 border border-[var(--danger)]/40 text-xs text-[var(--danger)]">
            {viperErr}
          </div>
        )}

        {data.hasLegacyTrap && (
          <div className="rounded-xl p-3 bg-[var(--warn)]/12 border border-[var(--warn)]/40 flex items-center gap-2.5 text-xs">
            <AlertTriangle className="w-4 h-4 text-[var(--warn)] shrink-0" />
            <span>
              One or more enabled mods contain <span className="font-mono">pad_host</span> —
              legacy mods may hijack <span className="font-mono">Start+Select</span> away from F10.
            </span>
          </div>
        )}
      </div>

      <div className="bc-glass rounded-2xl p-5 space-y-2.5">
        <h3 className="text-sm font-bold">Installed Mods ({data.mods.length})</h3>
        {data.mods.length === 0 ? (
          <p className="text-xs text-[var(--fg-muted)]">
            No <span className="font-mono">.dll</span> / <span className="font-mono">.asi</span> mods in{" "}
            <span className="font-mono">{data.modsDir}</span> yet. Click <strong>Import .dll/.asi</strong> to add one.
          </p>
        ) : (
          <div className="space-y-2">
            {data.mods.map((m) => (
              <div
                key={m.fileName}
                className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-3"
              >
                <div className="min-w-0">
                  <div className="font-mono font-bold text-xs truncate">{m.fileName}</div>
                  <div className="flex items-center gap-2 mt-0.5 text-[10px] font-mono text-[var(--fg-subtle)]">
                    <span>{(m.sizeBytes / 1024).toFixed(0)} KB</span>
                    {m.audit.hasViperHomeDir && (
                      <span className="text-[var(--ok)]">VIPER_HOME_DIR</span>
                    )}
                    {m.audit.hasLegacyPadHost && (
                      <span className="text-[var(--warn)]">pad_host trap</span>
                    )}
                  </div>
                </div>
                <div className="flex items-center gap-2 shrink-0">
                  <button
                    onClick={() => void handleToggleMod(m.fileName, !m.enabled)}
                    className={`h-7 px-2.5 rounded-lg text-[10.5px] font-bold cursor-pointer ${
                      m.enabled
                        ? "bg-[var(--ok)]/15 text-[var(--ok)] border border-[var(--ok)]/30"
                        : "bc-btn-soft"
                    }`}
                  >
                    {m.enabled ? "ON" : "OFF"}
                  </button>
                  <button
                    aria-label="Remove mod"
                    onClick={() => void handleRemove(m.fileName)}
                    className="p-1.5 rounded-lg text-[var(--fg-subtle)] hover:text-[var(--danger)] cursor-pointer"
                  >
                    <Trash2 className="w-3.5 h-3.5" />
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}
