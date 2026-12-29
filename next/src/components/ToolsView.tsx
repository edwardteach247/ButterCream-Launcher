import { useEffect, useRef, useState } from "react";
import {
  Archive,
  Bug,
  Copy,
  FileText,
  Keyboard,
  Plus,
  RotateCcw,
  Save,
  Shield,
  SunMedium,
  Trash2,
  Upload,
  Users,
} from "lucide-react";
import {
  applyControlsPreset,
  backupSaves,
  createBugReport,
  createProfile,
  deleteProfile,
  exportBc1Code,
  exportSavesZip,
  fetchControls,
  fetchLhdrFiles,
  fetchLogTail,
  fetchSaves,
  importBc1Code,
  importSavesZip,
  isTauriRuntime,
  openFolderNative,
  persistControls,
  persistHdrSettings,
  pickFile,
  restoreSaveBackup,
  runPcFix,
  saveFileDialog,
  switchProfile,
} from "../bridge";
import { LauncherNextConfig, LhdrFileInfo, LogTailInfo, SavesOverview } from "../types";

type SubTab = "saves" | "profiles" | "controls" | "hdr" | "logs" | "fixes";
type CtrlGroup = "foot" | "vehicle" | "flight" | "menus" | "tuning";

const CTRL_GROUPS: Record<CtrlGroup, { label: string; keys: string[] }> = {
  foot: {
    label: "On Foot",
    keys: [
      "move_up", "move_down", "move_left", "move_right", "sprint", "jump",
      "crouch", "walk", "reload", "cover", "weapon_wheel", "enter_vehicle",
      "interact", "focus", "aim_key", "shoot_key", "look_behind",
      "left_stick_drag", "right_stick_drag",
    ],
  },
  vehicle: {
    label: "Vehicle",
    keys: ["handbrake", "horn", "radio_wheel", "headlights", "look_behind", "enter_vehicle", "view"],
  },
  flight: {
    label: "Flight",
    keys: [
      "flight_throttle_up", "flight_throttle_down", "flight_yaw_left",
      "flight_yaw_right", "flight_pitch_down", "flight_pitch_up",
      "flight_roll_left", "flight_roll_right", "flight_fire", "flight_gear",
    ],
  },
  menus: {
    label: "Menus & D-Pad",
    keys: [
      "confirm", "cancel", "menu", "pause", "map", "view",
      "right_stick_mouse", "dpad_up", "dpad_down", "dpad_left", "dpad_right",
    ],
  },
  tuning: {
    label: "Sensitivity & Toggles",
    keys: [
      "profile", "sensitivity", "ads_sensitivity", "walk_scale",
      "stick_drag_range", "invert_y", "wheel_invert",
      "vehicle_auto_center", "keyboard_driving", "lmb_melee", "flight_mouse",
    ],
  },
};

interface ToolsViewProps {
  cfg: LauncherNextConfig;
  onConfigChange: (next: LauncherNextConfig) => void;
  onToast: (msg: string) => void;
}

export function ToolsView({ cfg, onConfigChange, onToast }: ToolsViewProps) {
  const [sub, setSub] = useState<SubTab>("saves");
  const [ctrlGroup, setCtrlGroup] = useState<CtrlGroup>("foot");
  const [saves, setSaves] = useState<SavesOverview | null>(null);
  const [controls, setControls] = useState<Record<string, string>>({});
  const [capturingKey, setCapturingKey] = useState<string | null>(null);
  const [logName, setLogName] = useState<"play.log" | "precompile-last.log">("play.log");
  const [logTail, setLogTail] = useState<LogTailInfo | null>(null);
  const [lhdrFiles, setLhdrFiles] = useState<LhdrFileInfo[]>([]);
  const [tonemap, setTonemap] = useState("renodrt");
  const [peakNits, setPeakNits] = useState(1000);
  const [paperWhite, setPaperWhite] = useState(203);
  const [newProfName, setNewProfName] = useState("");
  const [bc1Input, setBc1Input] = useState("");
  const canvasRef = useRef<HTMLCanvasElement>(null);

  const loadSaves = () => {
    if (isTauriRuntime()) fetchSaves().then(setSaves).catch(() => {});
  };
  const loadControls = () => {
    if (isTauriRuntime()) fetchControls().then(setControls).catch(() => {});
  };
  const loadLogs = (name: "play.log" | "precompile-last.log") => {
    if (isTauriRuntime()) fetchLogTail(name, 200).then(setLogTail).catch(() => {});
  };
  const loadHdr = () => {
    if (isTauriRuntime()) {
      fetchLhdrFiles()
        .then((files) => {
          setLhdrFiles(files);
          if (files.length > 0 && files[0].peakNits >= 200) {
            setPeakNits(Math.round(files[0].peakNits));
            setPaperWhite(Math.round(files[0].gameNits));
          }
        })
        .catch(() => {});
    }
  };

  useEffect(() => {
    if (sub === "saves") loadSaves();
    if (sub === "controls") loadControls();
    if (sub === "logs") loadLogs(logName);
    if (sub === "hdr") loadHdr();
  }, [sub, logName]);

  useEffect(() => {
    if (sub !== "hdr" || !canvasRef.current) return;
    const ctx = canvasRef.current.getContext("2d");
    if (!ctx) return;
    const w = canvasRef.current.width;
    const h = canvasRef.current.height;
    ctx.clearRect(0, 0, w, h);
    ctx.fillStyle = "#120E0C";
    ctx.fillRect(0, 0, w, h);

    ctx.strokeStyle = "#3E3129";
    ctx.lineWidth = 1;
    for (let i = 1; i < 4; i++) {
      ctx.beginPath();
      ctx.moveTo(0, (h * i) / 4);
      ctx.lineTo(w, (h * i) / 4);
      ctx.stroke();
    }

    const mapTone = (x: number): number => {
      const k = peakNits / Math.max(80, paperWhite);
      if (tonemap === "reinhard") return (x * k) / (1 + x * k);
      if (tonemap === "aces") {
        const v = x * 1.4;
        return Math.min(1, (v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14));
      }
      if (tonemap === "dice") return Math.min(1, 1 - Math.exp(-x * 1.25));
      if (tonemap === "game") return Math.min(1, x / 2.2);
      return Math.min(1, Math.pow((x * 1.15) / (0.65 + x), 0.92));
    };

    const grad = ctx.createLinearGradient(0, 0, w, 0);
    grad.addColorStop(0, "#120E0C");
    grad.addColorStop(0.5, "#F4C97A");
    grad.addColorStop(0.8, "#F06E9C");
    grad.addColorStop(1, "#FFF5E4");
    ctx.fillStyle = grad;
    ctx.fillRect(0, h - 22, w, 22);

    ctx.strokeStyle = "#F4C97A";
    ctx.lineWidth = 2.5;
    ctx.beginPath();
    for (let px = 0; px < w; px++) {
      const x = (px / (w - 1)) * 4.0;
      const y = mapTone(x);
      const py = h - 30 - y * (h - 46);
      if (px === 0) ctx.moveTo(px, py);
      else ctx.lineTo(px, py);
    }
    ctx.stroke();
  }, [sub, tonemap, peakNits, paperWhite]);

  useEffect(() => {
    if (!capturingKey) return;
    const onKey = (ev: KeyboardEvent) => {
      ev.preventDefault();
      const raw = ev.key === " " ? "SPACE" : ev.key.toUpperCase();
      setControls((prev) => ({ ...prev, [capturingKey]: raw }));
      setCapturingKey(null);
    };
    window.addEventListener("keydown", onKey, true);
    return () => window.removeEventListener("keydown", onKey, true);
  }, [capturingKey]);

  const handleControlsPreset = async (mode: "classic" | "modern") => {
    try {
      const vals = await applyControlsPreset(mode);
      setControls(vals);
      onToast(`Loaded ${mode} controls defaults (click Save controls.ini to write).`);
    } catch (e) {
      onToast(String(e));
    }
  };

  return (
    <div className="space-y-4 bc-view-enter">
      <div className="flex flex-wrap gap-1.5">
        {[
          { id: "saves" as SubTab, label: "Saves", icon: Archive },
          { id: "profiles" as SubTab, label: "Profiles & BC1", icon: Users },
          { id: "controls" as SubTab, label: "Controls", icon: Keyboard },
          { id: "hdr" as SubTab, label: "HDR Preview", icon: SunMedium },
          { id: "logs" as SubTab, label: "Logs & Bug Report", icon: FileText },
          { id: "fixes" as SubTab, label: "PC Fixes", icon: Shield },
        ].map((t) => {
          const Icon = t.icon;
          const sel = sub === t.id;
          return (
            <button
              key={t.id}
              onClick={() => setSub(t.id)}
              className={`h-9 px-3.5 rounded-xl text-xs font-semibold flex items-center gap-1.5 cursor-pointer border transition ${
                sel
                  ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                  : "bc-glass text-[var(--fg-muted)] hover:text-[var(--fg)]"
              }`}
            >
              <Icon className="w-3.5 h-3.5" />
              {t.label}
            </button>
          );
        })}
      </div>

      {/* SAVES */}
      {sub === "saves" && (
        <section className="bc-glass rounded-2xl p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">Save Manager &amp; ASAV Backups</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                Parses real <span className="font-mono">ASAV</span> headers · protects SettingsProfileSettings &amp; settings.ini.
              </p>
            </div>
            <div className="flex flex-wrap gap-2">
              <button
                onClick={() =>
                  void backupSaves()
                    .then((p) => {
                      loadSaves();
                      onToast(`Backup created: ${p}`);
                    })
                    .catch((e) => onToast(`Backup failed: ${String(e)}`))
                }
                className="h-8 px-3 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold cursor-pointer"
              >
                Backup Now
              </button>
              <button
                onClick={async () => {
                  const dest = await saveFileDialog("Export Saves Zip", "buttercream-saves.zip", "zip");
                  if (!dest) return;
                  exportSavesZip(dest)
                    .then((p) => onToast(`Exported: ${p}`))
                    .catch((e) => onToast(`Export failed: ${String(e)}`));
                }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
              >
                Export Zip
              </button>
              <button
                onClick={async () => {
                  const src = await pickFile("Import Saves Zip", ["zip"]);
                  if (!src) return;
                  importSavesZip(src)
                    .then((n) => {
                      loadSaves();
                      onToast(`Imported ${n} save file(s) (auto-backed up existing).`);
                    })
                    .catch((e) => onToast(`Import failed: ${String(e)}`));
                }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1 cursor-pointer"
              >
                <Upload className="w-3.5 h-3.5" />
                Import Zip
              </button>
            </div>
          </div>

          {!saves ? (
            <p className="text-xs text-[var(--fg-muted)]">Run native EXE to inspect saves.</p>
          ) : (
            <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
              <div className="space-y-2">
                <div className="text-[11px] font-mono font-bold text-[var(--fg-subtle)]">
                  SAVE SLOTS ({saves.slots.length})
                </div>
                {saves.slots.length === 0 ? (
                  <p className="text-xs text-[var(--fg-muted)]">No saves found yet.</p>
                ) : (
                  saves.slots.map((s) => (
                    <div key={s.path} className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)]">
                      <div className="flex items-center justify-between text-xs font-bold">
                        <span>{s.mission || s.containerName}</span>
                        {s.completionPct !== null && (
                          <span className="font-mono text-[var(--accent)]">{s.completionPct}%</span>
                        )}
                      </div>
                      <div className="font-mono text-[10px] text-[var(--fg-subtle)] mt-1 flex justify-between">
                        <span>
                          {s.containerName} · {s.isManual === true ? "Manual" : s.isManual === false ? "Auto" : "Slot"}
                        </span>
                        <span>{s.savedLocal}</span>
                      </div>
                    </div>
                  ))
                )}
              </div>

              <div className="space-y-2">
                <div className="text-[11px] font-mono font-bold text-[var(--fg-subtle)]">
                  BACKUPS ({saves.backups.length})
                </div>
                {saves.backups.length === 0 ? (
                  <p className="text-xs text-[var(--fg-muted)]">No backups created yet.</p>
                ) : (
                  saves.backups.map((b) => (
                    <div key={b.name} className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between">
                      <div>
                        <div className="font-mono text-xs font-bold">{b.name}</div>
                        <div className="font-mono text-[10px] text-[var(--fg-subtle)]">{b.modifiedLocal}</div>
                      </div>
                      <button
                        onClick={() =>
                          void restoreSaveBackup(b.name)
                            .then(() => {
                              loadSaves();
                              onToast(`Restored backup ${b.name}`);
                            })
                            .catch((e) => onToast(`Restore failed: ${String(e)}`))
                        }
                        className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold flex items-center gap-1 cursor-pointer"
                      >
                        <RotateCcw className="w-3 h-3" />
                        Restore
                      </button>
                    </div>
                  ))
                )}
              </div>
            </div>
          )}
        </section>
      )}

      {/* PROFILES & BC1 SHARE CODES */}
      {sub === "profiles" && (
        <section className="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div className="bc-glass rounded-2xl p-5 space-y-3.5">
            <div>
              <h2 className="text-base font-extrabold">Player Profiles ({cfg.profiles.length})</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                Save snapshots of your active preset, custom preset, theme, and saves folder.
              </p>
            </div>
            <div className="flex gap-2">
              <input
                value={newProfName}
                onChange={(e) => setNewProfName(e.target.value)}
                placeholder="Profile name (e.g. Living Room TV)..."
                className="flex-1 h-9 px-3 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)]"
              />
              <button
                onClick={() =>
                  void createProfile(newProfName)
                    .then((next) => {
                      onConfigChange(next);
                      setNewProfName("");
                      onToast("Saved player profile.");
                    })
                    .catch((e) => onToast(String(e)))
                }
                className="h-9 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold flex items-center gap-1 cursor-pointer"
              >
                <Plus className="w-3.5 h-3.5" />
                Save
              </button>
            </div>
            <div className="space-y-2">
              {cfg.profiles.length === 0 ? (
                <p className="text-xs text-[var(--fg-muted)]">No saved profiles yet.</p>
              ) : (
                cfg.profiles.map((p) => (
                  <div
                    key={p.id}
                    className={`rounded-xl p-3 flex items-center justify-between border ${
                      cfg.activeProfileId === p.id
                        ? "bg-[var(--card-sel)] border-[rgba(var(--accent-rgb),0.55)]"
                        : "bg-[var(--surface)]/70 border-[var(--glass-edge)]"
                    }`}
                  >
                    <div>
                      <div className="text-xs font-bold">{p.name}</div>
                      <div className="font-mono text-[10px] text-[var(--fg-subtle)]">
                        {p.preset} · {p.theme}
                      </div>
                    </div>
                    <div className="flex items-center gap-1.5">
                      <button
                        onClick={() =>
                          void switchProfile(p.id)
                            .then((next) => {
                              onConfigChange(next);
                              onToast(`Switched to profile '${p.name}'.`);
                            })
                            .catch((e) => onToast(String(e)))
                        }
                        className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-bold cursor-pointer"
                      >
                        Load
                      </button>
                      <button
                        aria-label="Delete profile"
                        onClick={() =>
                          void deleteProfile(p.id)
                            .then((next) => {
                              onConfigChange(next);
                              onToast(`Deleted profile '${p.name}'.`);
                            })
                            .catch((e) => onToast(String(e)))
                        }
                        className="p-1.5 text-[var(--fg-subtle)] hover:text-[var(--danger)] cursor-pointer"
                      >
                        <Trash2 className="w-3.5 h-3.5" />
                      </button>
                    </div>
                  </div>
                ))
              )}
            </div>
          </div>

          <div className="bc-glass rounded-2xl p-5 space-y-3.5">
            <div>
              <h2 className="text-base font-extrabold">Compact BC1 Share Code</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                1-line <span className="font-mono">BC1:...</span> preset/mode/theme/overlay code compatible with v2.70.x.
              </p>
            </div>
            <button
              onClick={() =>
                void exportBc1Code()
                  .then(async (code) => {
                    await navigator.clipboard.writeText(code);
                    setBc1Input(code);
                    onToast("Copied BC1 code to clipboard!");
                  })
                  .catch((e) => onToast(String(e)))
              }
              className="w-full h-9 rounded-lg bc-btn-soft text-xs font-bold flex items-center justify-center gap-1.5 cursor-pointer"
            >
              <Copy className="w-3.5 h-3.5" />
              Copy Current BC1 Code
            </button>
            <textarea
              value={bc1Input}
              onChange={(e) => setBc1Input(e.target.value)}
              rows={2}
              placeholder="Paste BC1:... code here"
              className="w-full p-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] font-mono text-xs text-[var(--fg)]"
            />
            <button
              onClick={() =>
                void importBc1Code(bc1Input)
                  .then((next) => {
                    onConfigChange(next);
                    onToast("Applied BC1 share code!");
                  })
                  .catch((e) => onToast(String(e)))
              }
              className="w-full h-9 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold cursor-pointer"
            >
              Apply BC1 Code
            </button>
          </div>
        </section>
      )}

      {/* CONTROLS */}
      {sub === "controls" && (
        <section className="bc-glass rounded-2xl p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">Visual Controls Editor (controls.ini)</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                Exact v2.70.2 <span className="font-mono">controls.ini</span> keys across On Foot, Vehicle, Flight, Menus &amp; Sensitivity.
              </p>
            </div>
            <div className="flex flex-wrap gap-2">
              <button
                onClick={() => void handleControlsPreset("classic")}
                className="h-8 px-2.5 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
              >
                Classic Defaults
              </button>
              <button
                onClick={() => void handleControlsPreset("modern")}
                className="h-8 px-2.5 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
              >
                Modern Defaults
              </button>
              <button
                onClick={() =>
                  void persistControls(controls)
                    .then(() => onToast("Saved controls.ini!"))
                    .catch((e) => onToast(`Save failed: ${String(e)}`))
                }
                className="h-8 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer"
              >
                <Save className="w-3.5 h-3.5" />
                Save controls.ini
              </button>
            </div>
          </div>

          <div className="flex flex-wrap gap-1.5">
            {(Object.keys(CTRL_GROUPS) as CtrlGroup[]).map((g) => (
              <button
                key={g}
                onClick={() => setCtrlGroup(g)}
                className={`px-2.5 py-1 rounded-full text-[11px] font-semibold border cursor-pointer ${
                  ctrlGroup === g
                    ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent"
                    : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)]"
                }`}
              >
                {CTRL_GROUPS[g].label}
              </button>
            ))}
          </div>

          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-2.5">
            {CTRL_GROUPS[ctrlGroup].keys.map((k) => {
              const v = controls[k] ?? "";
              const isText = ctrlGroup === "tuning";
              return (
                <div
                  key={k}
                  className="rounded-xl p-2.5 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-2"
                >
                  <span className="font-mono text-[11px] text-[var(--fg-muted)] truncate">{k}</span>
                  {isText ? (
                    <input
                      value={v}
                      onChange={(e) => setControls((prev) => ({ ...prev, [k]: e.target.value }))}
                      className="w-24 h-7 px-2 rounded bg-[var(--bg)] border border-[var(--border)] text-xs font-mono text-[var(--fg)] text-right"
                    />
                  ) : (
                    <button
                      onClick={() => setCapturingKey(capturingKey === k ? null : k)}
                      className={`h-7 px-2.5 rounded-lg font-mono text-[11px] font-bold cursor-pointer ${
                        capturingKey === k
                          ? "bg-[var(--accent-2)] text-[#1a110c]"
                          : "bc-btn-soft"
                      }`}
                    >
                      {capturingKey === k ? "Press key..." : v || "none"}
                    </button>
                  )}
                </div>
              );
            })}
          </div>
        </section>
      )}

      {/* HDR PREVIEW */}
      {sub === "hdr" && (
        <section className="bc-glass rounded-2xl p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">HDR Tonemapping Curve Calibrator</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                {lhdrFiles.length > 0
                  ? `Latest .lhdr: ${lhdrFiles[0].name} (${lhdrFiles[0].width}×${lhdrFiles[0].height}, ${Math.round(lhdrFiles[0].peakNits)} / ${Math.round(lhdrFiles[0].gameNits)} nits)`
                  : "No F11 .lhdr captures found yet — showing built-in HDR test curve."}
                {" "}Writes <span className="font-mono">hdr, hdr_tonemap, hdr_max_nits, hdr_paper_white</span>.
              </p>
            </div>
            <button
              onClick={() =>
                void persistHdrSettings(tonemap, peakNits, paperWhite)
                  .then(() => onToast(`Saved HDR (${tonemap}, ${peakNits} / ${paperWhite} nits) to settings.ini!`))
                  .catch((e) => onToast(`Save failed: ${String(e)}`))
              }
              className="h-8 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer"
            >
              <Save className="w-3.5 h-3.5" />
              Save HDR to settings.ini
            </button>
          </div>
          <canvas ref={canvasRef} width={760} height={180} className="w-full rounded-xl border border-[var(--border)]" />
          <div className="grid grid-cols-1 md:grid-cols-3 gap-3 text-xs">
            <label className="space-y-1">
              <span className="text-[var(--fg-muted)] font-semibold">Tonemapper</span>
              <select
                value={tonemap}
                onChange={(e) => setTonemap(e.target.value)}
                className="w-full h-9 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] font-mono"
              >
                <option value="renodrt">RenoDRT</option>
                <option value="aces">ACES</option>
                <option value="dice">DICE</option>
                <option value="reinhard">Reinhard</option>
                <option value="game">Game Default</option>
              </select>
            </label>
            <label className="space-y-1">
              <span className="text-[var(--fg-muted)] font-semibold">Max Nits (hdr_max_nits): {peakNits}</span>
              <input
                type="range"
                min={200}
                max={4000}
                step={50}
                value={peakNits}
                onChange={(e) => setPeakNits(Number(e.target.value))}
                className="w-full accent-[var(--accent)]"
              />
            </label>
            <label className="space-y-1">
              <span className="text-[var(--fg-muted)] font-semibold">Paper White: {paperWhite}</span>
              <input
                type="range"
                min={80}
                max={500}
                step={5}
                value={paperWhite}
                onChange={(e) => setPaperWhite(Number(e.target.value))}
                className="w-full accent-[var(--accent-2)]"
              />
            </label>
          </div>
        </section>
      )}

      {/* LOGS & LIGHTWEIGHT BUG REPORT */}
      {sub === "logs" && (
        <section className="bc-glass rounded-2xl p-5 space-y-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">Lightweight Logs &amp; Bug Report</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                Deep trace / ETW / diag-build downloads are intentionally cut to keep Launcher Next lean.
              </p>
            </div>
            <div className="flex gap-2">
              <select
                value={logName}
                onChange={(e) => setLogName(e.target.value as "play.log" | "precompile-last.log")}
                className="h-8 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs font-mono"
              >
                <option value="play.log">play.log</option>
                <option value="precompile-last.log">precompile-last.log</option>
              </select>
              <button
                onClick={() =>
                  void createBugReport()
                    .then((zp) => {
                      onToast(`Created privacy-scrubbed report: ${zp}`);
                      void openFolderNative(zp);
                    })
                    .catch((e) => onToast(`Bug report failed: ${String(e)}`))
                }
                className="h-8 px-3 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer"
              >
                <Bug className="w-3.5 h-3.5" />
                Pack Bug Report Zip
              </button>
            </div>
          </div>
          <pre className="p-3 rounded-xl bg-[var(--bg)] border border-[var(--border)] font-mono text-[10.5px] text-[var(--fg-muted)] max-h-72 overflow-auto bc-scroll whitespace-pre-wrap">
            {logTail?.exists
              ? logTail.lines.join("\n")
              : "No log lines recorded yet — launch or precompile once to populate logs."}
          </pre>
        </section>
      )}

      {/* PC FIXES */}
      {sub === "fixes" && (
        <section className="bc-glass rounded-2xl p-5 space-y-3">
          <div>
            <h2 className="text-base font-extrabold">One-Click PC Fixes (Native UAC)</h2>
            <p className="text-[11px] text-[var(--fg-muted)]">
              Re-launches this EXE with <span className="font-mono">--admin-task</span> (closed allowlist, zero PowerShell, zero <span className="font-mono">-EncodedCommand</span>).
            </p>
          </div>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            {[
              { op: "devmode-on" as const, title: "Enable Windows Developer Mode", desc: "Unlocks Win10 ReBAR GPU_UPLOAD & Win11 background shader compile mode." },
              { op: "devmode-off" as const, title: "Disable Windows Developer Mode", desc: "Restores Windows default Developer Mode Off." },
              { op: "tdr-raise" as const, title: "Raise GPU TDR Delay to 10s", desc: "Helps prevent false driver timeouts during heavy compiles (reboot required)." },
              { op: "tdr-reset" as const, title: "Reset GPU TDR Delay", desc: "Removes custom TdrDelay/TdrDdiDelay values (reboot required)." },
              { op: "pagefile-managed" as const, title: "Set Pagefile to System Managed", desc: "Prevents OOM crashes from undersized fixed pagefiles (reboot required)." },
            ].map((fx) => (
              <div key={fx.op} className="rounded-xl p-3.5 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-3">
                <div>
                  <div className="text-xs font-bold">{fx.title}</div>
                  <div className="text-[10.5px] text-[var(--fg-muted)] mt-0.5">{fx.desc}</div>
                </div>
                <button
                  onClick={() =>
                    void runPcFix(fx.op)
                      .then((m) => onToast(m))
                      .catch((e) => onToast(`Fix failed: ${String(e)}`))
                  }
                  className="h-8 px-3 shrink-0 rounded-lg bc-btn-soft text-[11px] font-bold cursor-pointer"
                >
                  Apply (UAC)
                </button>
              </div>
            ))}
          </div>
        </section>
      )}
    </div>
  );
}
