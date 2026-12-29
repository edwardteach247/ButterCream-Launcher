import { useEffect, useMemo, useState } from "react";
import {
  Check,
  Copy,
  Download,
  Flame,
  Plus,
  RotateCcw,
  Save,
  Search,
  SlidersHorizontal,
  Trash2,
  Wand2,
} from "lucide-react";
import {
  applyActivePresetToIni,
  createCustomPreset,
  deleteCustomPreset,
  estimateEffectiveVram,
  exportBc2Code,
  fetchSettingsSchema,
  importBc2Code,
  isTauriRuntime,
  persistConfig,
  resetAllPresetOverrides,
  resetPresetOverride,
  setPresetOverride,
} from "../bridge";
import {
  LauncherNextConfig,
  PresetDefinition,
  PresetVramEstimate,
  SettingSchemaEntry,
  SettingsSchemaPayload,
  SystemSnapshot,
} from "../types";

const EZ_ESSENTIAL_KEYS: { key: string; label: string }[] = [
  { key: "resolution", label: "Game Resolution" },
  { key: "display_mode", label: "Window / Borderless" },
  { key: "frame_rate", label: "Frame Rate Cap" },
  { key: "upscaler", label: "Upscaler" },
  { key: "upscaler_mode", label: "Upscaler Quality" },
  { key: "frame_generation", label: "Frame Generation" },
  { key: "ray_tracing", label: "Ray Tracing" },
  { key: "reflection_resolution", label: "Reflections" },
  { key: "texture_detail", label: "Texture Detail" },
  { key: "texture_cache", label: "Texture Cache" },
  { key: "draw_scale", label: "Draw Distance" },
  { key: "crowd_density", label: "Crowd Density" },
  { key: "traffic_density", label: "Traffic Density" },
  { key: "hdr", label: "HDR" },
];

interface PresetWorkbenchProps {
  presets: PresetDefinition[];
  cfg: LauncherNextConfig;
  snapshot: SystemSnapshot;
  advancedMode: boolean;
  onConfigChange: (next: LauncherNextConfig) => void;
  onSelectPreset: (id: string, isCustom: boolean) => void;
  onToast: (msg: string) => void;
}

function parseDomainOptions(domain: string): string[] | null {
  const d = domain.trim();
  if (!d || d.includes("..") || d.includes("<") || d.includes("free")) return null;
  if (d.includes("|")) {
    const parts = d
      .split("|")
      .map((s) => s.trim())
      .filter(Boolean);
    if (parts.length >= 2 && parts.length <= 28) return parts;
  }
  return null;
}

export function PresetWorkbench({
  presets,
  cfg,
  snapshot,
  advancedMode,
  onConfigChange,
  onSelectPreset,
  onToast,
}: PresetWorkbenchProps) {
  const [schema, setSchema] = useState<SettingsSchemaPayload | null>(null);
  const [liveVram, setLiveVram] = useState<PresetVramEstimate | null>(null);
  const [query, setQuery] = useState("");
  const [pageFilter, setPageFilter] = useState("All");
  const [whenFilter, setWhenFilter] = useState("all");
  const [onlyModified, setOnlyModified] = useState(false);
  const [newName, setNewName] = useState("");
  const [importCode, setImportCode] = useState("");
  const [showShareModal, setShowShareModal] = useState(false);

  useEffect(() => {
    fetchSettingsSchema().then(setSchema);
  }, []);

  const activeCustom = useMemo(
    () => cfg.customPresets.find((c) => c.id === cfg.activeCustomPresetId) ?? null,
    [cfg.customPresets, cfg.activeCustomPresetId]
  );

  const editTargetId = activeCustom ? activeCustom.id : cfg.activePreset;
  const basePresetId = activeCustom ? activeCustom.basePreset : cfg.activePreset;
  const basePresetObj = useMemo(
    () => presets.find((p) => p.id === basePresetId) ?? presets[0],
    [presets, basePresetId]
  );
  const isUnlockedIngame = basePresetId === "ingame";

  const activeOverrides: Record<string, string> = useMemo(() => {
    if (activeCustom) return activeCustom.overrides || {};
    return cfg.presetOverrides[cfg.activePreset] || {};
  }, [activeCustom, cfg.presetOverrides, cfg.activePreset]);

  const modifiedCount = Object.keys(activeOverrides).length;
  const vramByPreset = useMemo(() => {
    const m = new Map<string, number>();
    for (const est of snapshot.vramEstimates) {
      m.set(est.presetId, est.totalPeakMb / 1024);
    }
    return m;
  }, [snapshot.vramEstimates]);

  useEffect(() => {
    if (!isTauriRuntime()) return;
    const t = window.setTimeout(() => {
      estimateEffectiveVram(
        basePresetId,
        cfg.runDefaultOnce ? {} : activeOverrides,
        snapshot.gpu.dedicatedVramMb
      )
        .then(setLiveVram)
        .catch(() => {});
    }, 60);
    return () => window.clearTimeout(t);
  }, [basePresetId, activeOverrides, cfg.runDefaultOnce, snapshot.gpu.dedicatedVramMb]);

  const baseEstMb =
    snapshot.vramEstimates.find((e) => e.presetId === basePresetId)?.totalPeakMb ?? 0;
  const effEstMb = liveVram?.totalPeakMb ?? baseEstMb;
  const effEstGb = effEstMb / 1024;
  const gpuVramGb = snapshot.gpu.dedicatedVramMb / 1024;
  const vramDeltaMb = baseEstMb > 0 && effEstMb > 0 ? effEstMb - baseEstMb : 0;
  const vramPct = gpuVramGb > 0 && effEstGb > 0 ? Math.round((effEstGb / gpuVramGb) * 100) : 0;
  const vramStatus =
    isUnlockedIngame && modifiedCount === 0
      ? "unlocked"
      : liveVram?.status ??
        (gpuVramGb <= 0
          ? "unknown"
          : effEstGb / gpuVramGb <= 0.82
          ? "ok"
          : effEstGb / gpuVramGb <= 0.96
          ? "warn"
          : "over");
  const vramColor =
    vramStatus === "ok" || vramStatus === "unlocked"
      ? "var(--ok)"
      : vramStatus === "warn"
      ? "var(--warn)"
      : vramStatus === "over"
      ? "var(--danger)"
      : "var(--accent)";

  const pages = useMemo(() => {
    if (!schema) return ["All"];
    const uniq = Array.from(
      new Set(schema.settings.map((s) => s.f10_page || "Other"))
    ).sort();
    return ["All", ...uniq];
  }, [schema]);

  const filtered = useMemo(() => {
    if (!schema) return [];
    if (!advancedMode) {
      const order = new Map(EZ_ESSENTIAL_KEYS.map((item, i) => [item.key, i]));
      return schema.settings
        .filter((s) => order.has(s.key.toLowerCase()))
        .sort((a, b) => (order.get(a.key.toLowerCase()) ?? 99) - (order.get(b.key.toLowerCase()) ?? 99));
    }
    const q = query.trim().toLowerCase();
    return schema.settings.filter((s) => {
      if (onlyModified && !(s.key.toLowerCase() in activeOverrides)) return false;
      if (pageFilter !== "All" && (s.f10_page || "Other") !== pageFilter) return false;
      if (whenFilter !== "all" && s.when !== whenFilter) return false;
      if (!q) return true;
      return (
        s.key.toLowerCase().includes(q) ||
        s.env.toLowerCase().includes(q) ||
        s.f10_page.toLowerCase().includes(q) ||
        s.domain.toLowerCase().includes(q)
      );
    });
  }, [schema, advancedMode, query, pageFilter, whenFilter, onlyModified, activeOverrides]);

  const getEffectiveValue = (s: SettingSchemaEntry): string => {
    const k = s.key.toLowerCase();
    if (k in activeOverrides) return activeOverrides[k];
    if (basePresetObj) {
      if (k in basePresetObj.pictureIni) return basePresetObj.pictureIni[k];
      if (k in basePresetObj.untestedIni) return basePresetObj.untestedIni[k];
      if (s.env && s.env in basePresetObj.envVars) return basePresetObj.envVars[s.env];
    }
    return s.default;
  };

  const handleEdit = async (key: string, val: string) => {
    if (!isTauriRuntime()) {
      onToast("Run the native EXE to persist preset edits.");
      return;
    }
    try {
      const updated = await setPresetOverride(editTargetId, key, val);
      onConfigChange(updated);
    } catch (e) {
      onToast(`Edit failed: ${String(e)}`);
    }
  };

  const handleResetKey = async (key: string) => {
    try {
      const updated = await resetPresetOverride(editTargetId, key);
      onConfigChange(updated);
    } catch (e) {
      onToast(`Reset failed: ${String(e)}`);
    }
  };

  const handleResetAll = async () => {
    try {
      const updated = await resetAllPresetOverrides(editTargetId);
      onConfigChange(updated);
      onToast("Cleared all overrides for this preset.");
    } catch (e) {
      onToast(`Reset failed: ${String(e)}`);
    }
  };

  const handleSaveCustom = async () => {
    const name = newName.trim();
    if (!name) return onToast("Enter a name for the custom preset first.");
    try {
      const updated = await createCustomPreset(name, basePresetId, activeOverrides);
      onConfigChange(updated);
      setNewName("");
      onToast(`Saved custom preset '${name}'.`);
    } catch (e) {
      onToast(`Create failed: ${String(e)}`);
    }
  };

  const handleDeleteCustom = async (id: string, name: string) => {
    try {
      const updated = await deleteCustomPreset(id);
      onConfigChange(updated);
      onToast(`Deleted custom preset '${name}'.`);
    } catch (e) {
      onToast(`Delete failed: ${String(e)}`);
    }
  };

  const handleExportBc2 = async () => {
    try {
      const title = activeCustom ? activeCustom.name : `${basePresetObj?.name ?? basePresetId} Custom`;
      const code = await exportBc2Code(title, basePresetId, activeOverrides);
      await navigator.clipboard.writeText(code);
      onToast(`Copied BC2 share code (${code.length} chars) to clipboard!`);
    } catch (e) {
      onToast(`Export failed: ${String(e)}`);
    }
  };

  const handleImportBc2 = async () => {
    try {
      const updated = await importBc2Code(importCode);
      onConfigChange(updated);
      setImportCode("");
      setShowShareModal(false);
      onToast("Imported BC2 preset code!");
    } catch (e) {
      onToast(`Import failed: ${String(e)}`);
    }
  };

  const handleApplyIni = async () => {
    try {
      const msg = await applyActivePresetToIni();
      onToast(msg);
    } catch (e) {
      onToast(`Apply failed: ${String(e)}`);
    }
  };

  return (
    <div className="grid grid-cols-1 xl:grid-cols-[260px_1fr] gap-4 bc-view-enter">
      {/* Left Sidebar: Presets & Custom Presets */}
      <div className="space-y-3">
        <div className="bc-glass rounded-2xl p-3.5 space-y-2">
          <div className="text-[10.5px] font-mono font-bold uppercase tracking-wider text-[var(--fg-subtle)] px-1 flex items-center justify-between">
            <span>Presets ({presets.length})</span>
            <span className="text-[9px] text-[var(--accent)]">VRAM &amp; Quality ↑</span>
          </div>
          <div className="space-y-1 max-h-[340px] overflow-y-auto bc-scroll pr-1">
            {presets.map((p) => {
              const sel = !activeCustom && cfg.activePreset === p.id;
              const ovCount = Object.keys(cfg.presetOverrides[p.id] || {}).length;
              return (
                <button
                  key={p.id}
                  onClick={() => onSelectPreset(p.id, false)}
                  className={`w-full px-2.5 py-2 rounded-lg text-left cursor-pointer border transition flex items-center justify-between gap-2 ${
                    sel
                      ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent font-bold"
                      : "bg-transparent border-transparent text-[var(--fg-muted)] hover:bg-[var(--surface)] hover:text-[var(--fg)]"
                  }`}
                >
                  <span className="text-xs truncate">{p.name}</span>
                  <span className="flex items-center gap-1 shrink-0">
                    {p.id !== "ingame" && (vramByPreset.get(p.id) ?? 0) > 0 && (
                      <span
                        className={`font-mono text-[9px] ${
                          sel ? "text-[var(--accent-fg)]/80" : "text-[var(--fg-subtle)]"
                        }`}
                      >
                        {(vramByPreset.get(p.id) ?? 0).toFixed(1)}G
                      </span>
                    )}
                    {ovCount > 0 && (
                      <span
                        className={`font-mono text-[9px] px-1.5 py-0.5 rounded-full ${
                          sel
                            ? "bg-black/20 text-[var(--accent-fg)]"
                            : "bg-[rgba(var(--accent-2-rgb),0.2)] text-[var(--accent-2)]"
                        }`}
                      >
                        +{ovCount}
                      </span>
                    )}
                  </span>
                </button>
              );
            })}
          </div>
        </div>

        {/* Custom Presets (Advanced mode, or if user already created any) */}
        {(advancedMode || cfg.customPresets.length > 0) && (
        <div className="bc-glass rounded-2xl p-3.5 space-y-2.5">
          <div className="flex items-center justify-between px-1">
            <span className="text-[10.5px] font-mono font-bold uppercase tracking-wider text-[var(--fg-subtle)]">
              Custom ({cfg.customPresets.length})
            </span>
            {advancedMode && (
              <button
                onClick={() => setShowShareModal((v) => !v)}
                className="text-[10px] font-semibold text-[var(--accent)] hover:underline cursor-pointer"
              >
                BC2 Share
              </button>
            )}
          </div>

          {cfg.customPresets.length > 0 ? (
            <div className="space-y-1">
              {cfg.customPresets.map((cp) => {
                const sel = cfg.activeCustomPresetId === cp.id;
                return (
                  <div
                    key={cp.id}
                    className={`rounded-lg px-2 py-1.5 flex items-center justify-between gap-1 border ${
                      sel
                        ? "bg-[var(--card-sel)] border-[rgba(var(--accent-rgb),0.6)]"
                        : "border-transparent hover:bg-[var(--surface)]"
                    }`}
                  >
                    <button
                      onClick={() => onSelectPreset(cp.id, true)}
                      className="text-left flex-1 min-w-0 cursor-pointer"
                    >
                      <div className="text-xs font-semibold truncate">{cp.name}</div>
                      <div className="text-[10px] font-mono text-[var(--fg-subtle)]">
                        base: {cp.basePreset} · {Object.keys(cp.overrides).length} edits
                      </div>
                    </button>
                    <button
                      aria-label="Delete custom preset"
                      onClick={() => void handleDeleteCustom(cp.id, cp.name)}
                      className="p-1 rounded text-[var(--fg-subtle)] hover:text-[var(--danger)] cursor-pointer"
                    >
                      <Trash2 className="w-3.5 h-3.5" />
                    </button>
                  </div>
                );
              })}
            </div>
          ) : (
            <p className="text-[11px] text-[var(--fg-subtle)] px-1">
              Edit any setting on the right, then save it as a reusable custom preset.
            </p>
          )}

          <div className="flex gap-1.5 pt-1">
            <input
              value={newName}
              onChange={(e) => setNewName(e.target.value)}
              placeholder="New preset name..."
              className="flex-1 min-w-0 h-8 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-[11px] text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
            />
            <button
              onClick={() => void handleSaveCustom()}
              className="h-8 px-2.5 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1 cursor-pointer"
            >
              <Plus className="w-3.5 h-3.5" />
              Save
            </button>
          </div>

          {showShareModal && (
            <div className="pt-2 border-t border-[var(--glass-edge)] space-y-2">
              <button
                onClick={() => void handleExportBc2()}
                className="w-full h-8 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center justify-center gap-1.5 cursor-pointer"
              >
                <Copy className="w-3.5 h-3.5" />
                Copy BC2 Share Code
              </button>
              <textarea
                value={importCode}
                onChange={(e) => setImportCode(e.target.value)}
                rows={2}
                placeholder="Paste BC2:... or JSON preset"
                className="w-full p-2 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-[10.5px] font-mono text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
              />
              <button
                onClick={() => void handleImportBc2()}
                className="w-full h-8 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center justify-center gap-1.5 cursor-pointer"
              >
                <Download className="w-3.5 h-3.5" />
                Import Preset
              </button>
            </div>
          )}
        </div>
        )}
      </div>

      {/* Right Column: Editable 235-Key SETTINGS_SCHEMA Workbench */}
      <div className="space-y-3 min-w-0">
        <div className="bc-glass rounded-2xl p-4 space-y-3">
          <div className="flex flex-wrap items-center justify-between gap-2.5">
            <div className="min-w-0">
              <div className="flex items-center gap-2 flex-wrap">
                <SlidersHorizontal className="w-4 h-4 text-[var(--accent)]" />
                <h2 className="text-lg font-extrabold tracking-tight truncate">
                  {activeCustom ? activeCustom.name : basePresetObj?.name ?? "Preset"}
                </h2>
                <span className="font-mono text-[10px] font-bold px-2 py-0.5 rounded-full bg-[rgba(var(--accent-2-rgb),0.18)] text-[var(--accent-2)] border border-[rgba(var(--accent-2-rgb),0.3)]">
                  {modifiedCount} override{modifiedCount === 1 ? "" : "s"}
                </span>
                {schema && (
                  <span className="font-mono text-[10px] px-2 py-0.5 rounded-full bg-[var(--surface)] border border-[var(--border)] text-[var(--ok)]">
                    {advancedMode ? `${schema.count} keys · ${schema.source}` : `${filtered.length} EZ essentials`}
                  </span>
                )}
              </div>
              <p className="text-[11.5px] text-[var(--fg-muted)] mt-0.5">
                {isUnlockedIngame
                  ? "Unlocked F10 mode: launcher writes zero graphics locks so in-game F10 owns everything. Pick another preset on the left to customize overrides."
                  : advancedMode
                  ? "Advanced mode: edit all 235 engine keys. Edits auto-save and apply on Launch."
                  : "EZ essentials: tune the core settings here, or toggle Advanced (top right) for all 235 keys & BC2 sharing."}
              </p>
            </div>
            <div className="flex flex-wrap items-center gap-2">
              <button
                onClick={() => {
                  onSelectPreset(snapshot.recommendedPreset, false);
                  const nm = presets.find((p) => p.id === snapshot.recommendedPreset)?.name ?? snapshot.recommendedPreset;
                  onToast(`Auto-tuned to best preset: ${nm}`);
                }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-bold flex items-center gap-1.5 cursor-pointer"
              >
                <Wand2 className="w-3.5 h-3.5 text-[var(--accent)]" />
                Auto-Tune
              </button>
              {modifiedCount > 0 && !isUnlockedIngame && (
                <>
                  <button
                    onClick={() => {
                      const nextVal = !cfg.runDefaultOnce;
                      const next = { ...cfg, runDefaultOnce: nextVal };
                      onConfigChange(next);
                      if (isTauriRuntime()) {
                        void persistConfig(next).then(onConfigChange).catch(() => {});
                      }
                      onToast(
                        nextVal
                          ? "Next launch will use clean preset defaults (edits kept saved)."
                          : "Next launch will use your saved overrides again."
                      );
                    }}
                    className={`h-8 px-3 rounded-lg text-[11px] font-bold flex items-center gap-1.5 cursor-pointer border transition ${
                      cfg.runDefaultOnce
                        ? "bg-[var(--ok)]/20 text-[var(--ok)] border-[var(--ok)]/45"
                        : "bc-btn-soft border-transparent"
                    }`}
                  >
                    <Check className="w-3.5 h-3.5" />
                    {cfg.runDefaultOnce ? "Default Next Run ✓" : "Run with Default"}
                  </button>
                  <button
                    onClick={() => void handleResetAll()}
                    className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1.5 cursor-pointer"
                  >
                    <RotateCcw className="w-3.5 h-3.5" />
                    Reset All
                  </button>
                </>
              )}
              <button
                onClick={() => void handleApplyIni()}
                className="h-8 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer hover:brightness-105"
              >
                <Save className="w-3.5 h-3.5" />
                Apply to settings.ini
              </button>
            </div>
          </div>

          {/* Live Dynamic VRAM Meter (updates as presets & features change) */}
          <div className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] space-y-1.5">
            <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] font-mono">
              <span className="font-bold text-[var(--fg)]">
                Estimated Peak VRAM{" "}
                {vramDeltaMb !== 0 && !cfg.runDefaultOnce && (
                  <span className={vramDeltaMb > 0 ? "text-[var(--warn)]" : "text-[var(--ok)]"}>
                    ({vramDeltaMb > 0 ? "+" : ""}
                    {(vramDeltaMb / 1024).toFixed(2)} GB from edits)
                  </span>
                )}
              </span>
              <span className="font-bold" style={{ color: vramColor }}>
                {vramStatus === "unlocked"
                  ? "F10 owns VRAM"
                  : gpuVramGb > 0
                  ? `${effEstGb.toFixed(2)} / ${gpuVramGb.toFixed(1)} GB (${vramPct}% · ${vramStatus.toUpperCase()})`
                  : `~${effEstGb.toFixed(2)} GB`}
              </span>
            </div>
            {vramStatus !== "unlocked" && (
              <div className="h-2 rounded-full bg-[var(--bg)] overflow-hidden">
                <div
                  className="h-full rounded-full transition-all"
                  style={{
                    width: `${gpuVramGb > 0 ? Math.min(100, Math.max(4, vramPct)) : 40}%`,
                    background: vramColor,
                  }}
                />
              </div>
            )}
          </div>

          {advancedMode && (
          <>
          <div className="flex flex-wrap gap-2 items-center">
            <div className="relative flex-1 min-w-[200px]">
              <Search className="w-3.5 h-3.5 absolute left-3 top-1/2 -translate-y-1/2 text-[var(--fg-subtle)]" />
              <input
                type="text"
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder="Search key, LARP_ env, page, or value..."
                className="w-full h-8 pl-9 pr-3 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
              />
            </div>

            <select
              value={whenFilter}
              onChange={(e) => setWhenFilter(e.target.value)}
              className="h-8 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-[11px] text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
            >
              <option value="all">All apply modes</option>
              <option value="live">Live</option>
              <option value="frame_reset">Frame Reset</option>
              <option value="restart">Restart</option>
            </select>

            <button
              onClick={() => setOnlyModified((v) => !v)}
              className={`h-8 px-2.5 rounded-lg text-[11px] font-semibold border cursor-pointer flex items-center gap-1 ${
                onlyModified
                  ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                  : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)]"
              }`}
            >
              <Check className="w-3.5 h-3.5" />
              Modified Only
            </button>
          </div>

          <div className="flex flex-wrap gap-1.5">
            {pages.map((pg) => (
              <button
                key={pg}
                onClick={() => setPageFilter(pg)}
                className={`px-2 py-0.5 rounded-full text-[10.5px] font-semibold border cursor-pointer transition ${
                  pageFilter === pg
                    ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                    : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)] hover:border-[rgba(var(--accent-rgb),0.5)]"
                }`}
              >
                {pg}
              </button>
            ))}
          </div>
          </>
          )}
        </div>

        {!schema ? (
          <div className="bc-glass rounded-xl p-6 text-sm text-[var(--fg-muted)]">
            Run the native <span className="font-mono text-[var(--fg)]">ButterCream-Launcher-Next.exe</span>{" "}
            to edit all 235 live/bundled engine settings.
          </div>
        ) : (
          <div className="grid grid-cols-1 2xl:grid-cols-2 gap-2.5">
            {filtered.map((s) => {
              const k = s.key.toLowerCase();
              const isMod = k in activeOverrides;
              const val = getEffectiveValue(s);
              const opts = parseDomainOptions(s.domain);
              const whenTone =
                s.when === "live"
                  ? "text-[var(--ok)] border-[var(--ok)]/30 bg-[var(--ok)]/10"
                  : s.when === "frame_reset"
                  ? "text-[var(--accent)] border-[rgba(var(--accent-rgb),0.35)] bg-[rgba(var(--accent-rgb),0.12)]"
                  : "text-[var(--warn)] border-[var(--warn)]/30 bg-[var(--warn)]/10";
              const ezLabel = EZ_ESSENTIAL_KEYS.find((e) => e.key === k)?.label;
              return (
                <div
                  key={s.key}
                  className={`bc-glass rounded-xl p-3 space-y-2 ${
                    isMod ? "border-[rgba(var(--accent-2-rgb),0.6)]" : ""
                  }`}
                >
                  <div className="flex items-start justify-between gap-2">
                    <div className="min-w-0">
                      <div className="flex items-center gap-1.5">
                        <span className={`font-bold text-xs truncate ${advancedMode ? "font-mono" : ""}`}>
                          {advancedMode ? s.key : ezLabel ?? s.key}
                        </span>
                        {isMod && (
                          <span className="font-mono text-[8.5px] font-bold px-1.5 py-0.5 rounded bg-[rgba(var(--accent-2-rgb),0.22)] text-[var(--accent-2)]">
                            MOD
                          </span>
                        )}
                      </div>
                      <div className="font-mono text-[9.5px] text-[var(--fg-subtle)] truncate">
                        {advancedMode ? `${s.f10_page} · ${s.env}` : s.key}
                      </div>
                    </div>
                    <div className="flex items-center gap-1 shrink-0">
                      {s.affects_shader_cache && (
                        <span className="inline-flex items-center gap-0.5 font-mono text-[8.5px] font-bold px-1.5 py-0.5 rounded bg-[var(--danger)]/15 text-[var(--danger)] border border-[var(--danger)]/30">
                          <Flame className="w-2.5 h-2.5" />
                          Cache
                        </span>
                      )}
                      <span
                        className={`font-mono text-[8.5px] font-bold px-1.5 py-0.5 rounded border ${whenTone}`}
                      >
                        {s.when}
                      </span>
                    </div>
                  </div>

                  <div className="flex items-center gap-2">
                    {opts ? (
                      <select
                        disabled={isUnlockedIngame}
                        value={opts.includes(val) ? val : opts[0]}
                        onChange={(e) => void handleEdit(s.key, e.target.value)}
                        className="flex-1 h-8 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs font-mono text-[var(--fg)] disabled:opacity-50 focus:outline-none focus:border-[var(--accent)]"
                      >
                        {!opts.includes(val) && <option value={val}>{val}</option>}
                        {opts.map((o) => (
                          <option key={o} value={o}>
                            {o}
                          </option>
                        ))}
                      </select>
                    ) : (
                      <input
                        disabled={isUnlockedIngame}
                        type="text"
                        defaultValue={val}
                        key={`${editTargetId}-${s.key}-${val}`}
                        onBlur={(e) => {
                          if (e.target.value !== val) void handleEdit(s.key, e.target.value);
                        }}
                        onKeyDown={(e) => {
                          if (e.key === "Enter") {
                            const tgt = e.target as HTMLInputElement;
                            if (tgt.value !== val) void handleEdit(s.key, tgt.value);
                          }
                        }}
                        className="flex-1 h-8 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs font-mono text-[var(--fg)] disabled:opacity-50 focus:outline-none focus:border-[var(--accent)]"
                      />
                    )}
                    {isMod && !isUnlockedIngame && (
                      <button
                        title="Reset to preset default"
                        onClick={() => void handleResetKey(s.key)}
                        className="h-8 px-2 rounded-lg bc-btn-soft text-[var(--fg-muted)] hover:text-[var(--fg)] cursor-pointer"
                      >
                        <RotateCcw className="w-3.5 h-3.5" />
                      </button>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}
