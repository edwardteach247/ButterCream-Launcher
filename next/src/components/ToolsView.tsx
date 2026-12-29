import { useEffect, useRef, useState } from "react";
import {
  Archive,
  BarChart3,
  Bug,
  Copy,
  Download,
  FileText,
  Keyboard,
  Loader2,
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
  createProfile,
  deleteProfile,
  exportBc1Code,
  exportSavesZip,
  fetchControls,
  fetchLhdrFiles,
  fetchLogTail,
  fetchSaves,
  importBc1Code,
  importSavesFolder,
  importSavesZip,
  isTauriRuntime,
  listBenchRuns,
  openSafeExternal,
  persistConfig,
  persistControls,
  persistHdrSettings,
  pickFile,
  pickFolder,
  renderHdrPreview,
  restoreSaveBackup,
  runPcFix,
  saveFileDialog,
  scanExternalSaves,
  submitFeedback,
  switchProfile,
} from "../bridge";
import {
  BenchRunSummary,
  ExternalSaveSource,
  HdrPreviewOutput,
  LauncherNextConfig,
  LhdrFileInfo,
  LogTailInfo,
  SavesOverview,
  SystemSnapshot,
} from "../types";

type SubTab = "saves" | "profiles" | "controls" | "hdr" | "bench" | "logs" | "fixes";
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

const TM_NAMES = ["game", "renodrt", "aces", "dice", "reinhard"] as const;

interface ToolsViewProps {
  cfg: LauncherNextConfig;
  snapshot: SystemSnapshot;
  advancedMode: boolean;
  onConfigChange: (next: LauncherNextConfig) => void;
  onRefreshSnapshot: () => void;
  onToast: (msg: string) => void;
}

export function ToolsView({
  cfg,
  snapshot,
  advancedMode,
  onConfigChange,
  onRefreshSnapshot,
  onToast,
}: ToolsViewProps) {
  const [sub, setSub] = useState<SubTab>("saves");
  const [ctrlGroup, setCtrlGroup] = useState<CtrlGroup>("foot");
  const [saves, setSaves] = useState<SavesOverview | null>(null);
  const [extSaves, setExtSaves] = useState<ExternalSaveSource[]>([]);
  const [scanningExt, setScanningExt] = useState(false);
  const [importingSaveId, setImportingSaveId] = useState<string | null>(null);
  const [controls, setControls] = useState<Record<string, string>>({});
  const [capturingKey, setCapturingKey] = useState<string | null>(null);
  const [logName, setLogName] = useState<"play.log" | "precompile-last.log">("play.log");
  const [logTail, setLogTail] = useState<LogTailInfo | null>(null);

  // HDR rasterizer state
  const [lhdrFiles, setLhdrFiles] = useState<LhdrFileInfo[]>([]);
  const [selectedLhdr, setSelectedLhdr] = useState<string>("");
  const [tmIdx, setTmIdx] = useState(1); // 1 = RenoDRT
  const [peakNits, setPeakNits] = useState(1000);
  const [paperWhite, setPaperWhite] = useState(203);
  const [exposure, setExposure] = useState(1.0);
  const [highlights, setHighlights] = useState(1.0);
  const [shadows, setShadows] = useState(1.0);
  const [contrast, setContrast] = useState(1.0);
  const [saturation, setSaturation] = useState(1.0);
  const [hdrPreview, setHdrPreview] = useState<HdrPreviewOutput | null>(null);

  // Profiles & BC1
  const [newProfName, setNewProfName] = useState("");
  const [bc1Input, setBc1Input] = useState("");

  // Bench Compare A/B PNG Card state — strictly populated from real logs/frametimes CSVs (zero fake defaults!)
  const [benchRuns, setBenchRuns] = useState<BenchRunSummary[]>([]);
  const [baseRunId, setBaseRunId] = useState("");
  const [candRunId, setCandRunId] = useState("");
  const [showManualBench, setShowManualBench] = useState(false);
  const [benchTitle, setBenchTitle] = useState("ButterCream A/B Comparison");
  const [baseLabel, setBaseLabel] = useState("");
  const [candLabel, setCandLabel] = useState("");
  const [bAvg, setBAvg] = useState("");
  const [cAvg, setCAvg] = useState("");
  const [b1Low, setB1Low] = useState("");
  const [c1Low, setC1Low] = useState("");
  const [b01Low, setB01Low] = useState("");
  const [c01Low, setC01Low] = useState("");
  const [bVram, setBVram] = useState("");
  const [cVram, setCVram] = useState("");
  const [bCpu, setBCpu] = useState("");
  const [cCpu, setCCpu] = useState("");
  const [feedbackText, setFeedbackText] = useState("");
  const [sendingFeedback, setSendingFeedback] = useState(false);
  const benchCanvasRef = useRef<HTMLCanvasElement>(null);

  const applyRunToFields = (run: BenchRunSummary | undefined, slot: "base" | "cand") => {
    const lbl = run?.label ?? "";
    const avg = run ? String(run.avgFps) : "";
    const l1 = run ? String(run.low1Fps) : "";
    const l01 = run ? String(run.low01Fps) : "";
    const vram = run && run.peakVramMb !== null ? String(run.peakVramMb) : "";
    const cpu = run && run.cpuPrepMs !== null ? String(run.cpuPrepMs) : "";
    if (slot === "base") {
      setBaseLabel(lbl); setBAvg(avg); setB1Low(l1); setB01Low(l01); setBVram(vram); setBCpu(cpu);
    } else {
      setCandLabel(lbl); setCAvg(avg); setC1Low(l1); setC01Low(l01); setCVram(vram); setCCpu(cpu);
    }
  };

  const loadBench = (notify = false) => {
    if (!isTauriRuntime()) return;
    listBenchRuns()
      .then((runs) => {
        setBenchRuns(runs);
        if (runs.length >= 2) {
          setBaseRunId(runs[1].id);
          setCandRunId(runs[0].id);
          applyRunToFields(runs[1], "base");
          applyRunToFields(runs[0], "cand");
        } else if (runs.length === 1) {
          setBaseRunId("");
          setCandRunId(runs[0].id);
          applyRunToFields(undefined, "base");
          applyRunToFields(runs[0], "cand");
        }
        if (notify) {
          onToast(
            runs.length > 0
              ? `Loaded ${runs.length} recorded run(s) from logs\\.`
              : "No recorded frametime CSVs found in logs\\ yet."
          );
        }
      })
      .catch(() => {});
  };

  const loadSaves = () => {
    if (isTauriRuntime()) fetchSaves().then(setSaves).catch(() => {});
  };
  const scanForkSaves = (notify = false) => {
    if (!isTauriRuntime()) return;
    setScanningExt(true);
    scanExternalSaves()
      .then((found) => {
        setExtSaves(found);
        if (notify) {
          onToast(
            found.length > 0
              ? `Found ${found.length} LARP / VODKA / LMB save source(s).`
              : "No external fork saves detected automatically — use Import Folder."
          );
        }
      })
      .catch(() => {})
      .finally(() => setScanningExt(false));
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
          if (files.length > 0 && !selectedLhdr) {
            setSelectedLhdr(files[0].path);
            if (files[0].peakNits >= 200) setPeakNits(Math.round(files[0].peakNits));
            if (files[0].gameNits >= 80) setPaperWhite(Math.round(files[0].gameNits));
          }
        })
        .catch(() => {});
    }
  };

  useEffect(() => {
    if (!advancedMode && ["profiles", "controls", "hdr", "bench"].includes(sub)) {
      setSub("saves");
    }
  }, [advancedMode, sub]);

  useEffect(() => {
    if (sub === "saves") {
      loadSaves();
      scanForkSaves(false);
    }
    if (sub === "controls") loadControls();
    if (sub === "logs") loadLogs(logName);
    if (sub === "hdr") loadHdr();
    if (sub === "bench") loadBench(false);
    if (sub === "fixes") onRefreshSnapshot();
  }, [sub, logName]);

  // Live pixel-by-pixel Rust .lhdr BMP preview
  useEffect(() => {
    if (sub !== "hdr" || !isTauriRuntime()) return;
    const t = window.setTimeout(() => {
      renderHdrPreview({
        path: selectedLhdr || null,
        tonemapper: tmIdx,
        peakNits,
        paperWhiteNits: paperWhite,
        exposure,
        highlights,
        shadows,
        contrast,
        saturation,
        blowout: 0,
        hueCorrection: 0.5,
        gradeStrength: 1.0,
        outWidth: 512,
      })
        .then(setHdrPreview)
        .catch(() => {});
    }, 60);
    return () => window.clearTimeout(t);
  }, [sub, selectedLhdr, tmIdx, peakNits, paperWhite, exposure, highlights, shadows, contrast, saturation]);

  // Render Whipped ButterCream & Berry Espresso 1200x630 A/B Bench Card
  useEffect(() => {
    if (sub !== "bench" || !benchCanvasRef.current) return;
    const canvas = benchCanvasRef.current;
    const ctx = canvas.getContext("2d");
    if (!ctx) return;
    const W = 1200;
    const H = 630;
    ctx.clearRect(0, 0, W, H);

    // Espresso backdrop gradient
    const bg = ctx.createLinearGradient(0, 0, W, H);
    bg.addColorStop(0, "#120E0C");
    bg.addColorStop(0.55, "#1B1512");
    bg.addColorStop(1, "#261E19");
    ctx.fillStyle = bg;
    ctx.fillRect(0, 0, W, H);

    // Signature Gold -> Berry top accent bar
    const topBar = ctx.createLinearGradient(0, 0, W, 0);
    topBar.addColorStop(0, "#F4C97A");
    topBar.addColorStop(0.5, "#FFDE9E");
    topBar.addColorStop(1, "#F06E9C");
    ctx.fillStyle = topBar;
    ctx.fillRect(0, 0, W, 8);

    // Title
    ctx.fillStyle = "#F4C97A";
    ctx.font = "bold 40px 'Segoe UI', system-ui, sans-serif";
    ctx.fillText(benchTitle || "ButterCream A/B Comparison", 56, 82);
    ctx.fillStyle = "#CBB9A6";
    ctx.font = "22px 'Segoe UI', system-ui, sans-serif";
    ctx.fillText(`${baseLabel}  vs  ${candLabel}`, 56, 118);

    const rows = [
      { label: "Avg FPS", a: parseFloat(bAvg), b: parseFloat(cAvg), unit: "FPS", higherBetter: true },
      { label: "1% Low", a: parseFloat(b1Low), b: parseFloat(c1Low), unit: "FPS", higherBetter: true },
      { label: "0.1% Low", a: parseFloat(b01Low), b: parseFloat(c01Low), unit: "FPS", higherBetter: true },
      { label: "Peak VRAM", a: parseFloat(bVram), b: parseFloat(cVram), unit: "MiB", higherBetter: false },
      { label: "CPU Prep", a: parseFloat(bCpu), b: parseFloat(cCpu), unit: "ms", higherBetter: false },
    ];

    // Column headers
    ctx.fillStyle = "#8C7868";
    ctx.font = "bold 18px Consolas, monospace";
    ctx.fillText("METRIC", 56, 182);
    ctx.fillText(baseLabel.toUpperCase(), 380, 182);
    ctx.fillText(candLabel.toUpperCase(), 620, 182);
    ctx.fillText("DELTA", 920, 182);

    rows.forEach((r, idx) => {
      const y = 210 + idx * 72;
      ctx.fillStyle = "#1B1512";
      ctx.strokeStyle = "#3E3129";
      ctx.lineWidth = 1.5;
      ctx.beginPath();
      ctx.roundRect(48, y, W - 96, 58, 12);
      ctx.fill();
      ctx.stroke();

      ctx.fillStyle = "#FFF5E4";
      ctx.font = "bold 24px 'Segoe UI', system-ui, sans-serif";
      ctx.fillText(r.label, 72, y + 37);

      ctx.fillStyle = "#CBB9A6";
      ctx.font = "22px Consolas, monospace";
      ctx.fillText(isFinite(r.a) ? `${r.a.toFixed(1)} ${r.unit}` : "—", 380, y + 37);
      ctx.fillStyle = "#FFF5E4";
      ctx.fillText(isFinite(r.b) ? `${r.b.toFixed(1)} ${r.unit}` : "—", 620, y + 37);

      if (isFinite(r.a) && isFinite(r.b) && r.a !== 0) {
        const pct = ((r.b - r.a) / r.a) * 100;
        const good = r.higherBetter ? pct >= 0 : pct <= 0;
        ctx.fillStyle = good ? "#6EE7A8" : "#F26D7D";
        ctx.font = "bold 23px Consolas, monospace";
        ctx.fillText(`${pct >= 0 ? "+" : ""}${pct.toFixed(1)}%`, 920, y + 37);
      } else {
        ctx.fillStyle = "#8C7868";
        ctx.font = "20px Consolas, monospace";
        ctx.fillText("—", 920, y + 37);
      }
    });

    ctx.fillStyle = "#8C7868";
    ctx.font = "16px Consolas, monospace";
    ctx.fillText("Generated locally by ButterCream Launcher Next · zero telemetry", 56, H - 24);
  }, [sub, benchTitle, baseLabel, candLabel, bAvg, cAvg, b1Low, c1Low, b01Low, c01Low, bVram, cVram, bCpu, cCpu]);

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

  const handleSaveBenchPng = async () => {
    if (!benchCanvasRef.current) return;
    const dataUrl = benchCanvasRef.current.toDataURL("image/png");
    const a = document.createElement("a");
    a.href = dataUrl;
    a.download = "buttercream-bench-compare.png";
    a.click();
    onToast("Saved buttercream-bench-compare.png!");
  };

  return (
    <div className="space-y-4 bc-view-enter">
      <div className="flex flex-wrap gap-1.5">
        {[
          { id: "saves" as SubTab, label: "Saves", icon: Archive, adv: false },
          { id: "fixes" as SubTab, label: "PC Health & Fixes", icon: Shield, adv: false },
          { id: "logs" as SubTab, label: advancedMode ? "Logs & Feedback" : "Feedback", icon: FileText, adv: false },
          { id: "profiles" as SubTab, label: "Profiles & BC1", icon: Users, adv: true },
          { id: "controls" as SubTab, label: "Controls", icon: Keyboard, adv: true },
          { id: "hdr" as SubTab, label: "HDR Calibrator", icon: SunMedium, adv: true },
          { id: "bench" as SubTab, label: "Bench Card", icon: BarChart3, adv: true },
        ].filter((t) => advancedMode || !t.adv).map((t) => {
          const Icon = t.icon;
          const sel = sub === t.id;
          return (
            <button
              key={t.id}
              onClick={() => setSub(t.id)}
              className={`h-9 px-3 rounded-xl text-xs font-semibold flex items-center gap-1.5 cursor-pointer border transition ${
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
                    .then((p) => { loadSaves(); onToast(`Backup created: ${p}`); })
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
                  exportSavesZip(dest).then((p) => onToast(`Exported: ${p}`)).catch((e) => onToast(String(e)));
                }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
              >
                Export Zip
              </button>
              <button
                disabled={!!importingSaveId}
                onClick={async () => {
                  const src = await pickFolder("Select LARP, VODKA, LMB, or save folder");
                  if (!src) return;
                  setImportingSaveId("__manual__");
                  importSavesFolder(src)
                    .then((msg) => { loadSaves(); onToast(msg); })
                    .catch((e) => onToast(String(e)))
                    .finally(() => setImportingSaveId(null));
                }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1 cursor-pointer disabled:opacity-55"
              >
                {importingSaveId === "__manual__" ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Upload className="w-3.5 h-3.5" />}
                {importingSaveId === "__manual__" ? "Importing..." : "Import Folder (LARP / VODKA / LMB)"}
              </button>
              <button
                disabled={!!importingSaveId}
                onClick={async () => {
                  const src = await pickFile("Import Saves Zip", ["zip"]);
                  if (!src) return;
                  setImportingSaveId("__zip__");
                  importSavesZip(src)
                    .then((n) => { loadSaves(); onToast(`Imported ${n} file(s).`); })
                    .catch((e) => onToast(String(e)))
                    .finally(() => setImportingSaveId(null));
                }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold flex items-center gap-1 cursor-pointer disabled:opacity-55"
              >
                {importingSaveId === "__zip__" ? <Loader2 className="w-3.5 h-3.5 animate-spin" /> : <Upload className="w-3.5 h-3.5" />}
                {importingSaveId === "__zip__" ? "Importing..." : "Import Zip"}
              </button>
            </div>
          </div>

          {importingSaveId && (
            <div className="rounded-xl p-3 bg-[rgba(var(--accent-rgb),0.1)] border border-[rgba(var(--accent-rgb),0.35)] space-y-1.5">
              <div className="flex items-center gap-2 text-xs font-bold text-[var(--accent)]">
                <Loader2 className="w-4 h-4 animate-spin" />
                Backing up existing saves &amp; importing (running in background)...
              </div>
              <div className="h-1.5 rounded-full bg-[var(--bg)] overflow-hidden">
                <div
                  className="h-full w-2/5 rounded-full animate-pulse"
                  style={{ background: "linear-gradient(90deg, var(--accent), var(--accent-2))" }}
                />
              </div>
            </div>
          )}

          {/* Detected external fork saves (LARP / VODKA / LMB / Frontier) */}
          <div className="rounded-xl p-3.5 bg-[var(--surface)]/55 border border-[var(--glass-edge)] space-y-2.5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div>
                <div className="text-[11px] font-mono font-bold text-[var(--accent)]">
                  DETECTED FORK SAVES (LARP · VODKA · LMB / FRONTIER)
                </div>
                <p className="text-[10.5px] text-[var(--fg-muted)]">
                  One-click import normalizes user IDs, auto-backs up your current saves, and never touches local <span className="font-mono">SettingsProfileSettings</span> or <span className="font-mono">settings.ini</span>.
                </p>
              </div>
              <button
                disabled={scanningExt || !isTauriRuntime()}
                onClick={() => scanForkSaves(true)}
                className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-semibold cursor-pointer disabled:opacity-50"
              >
                {scanningExt ? "Scanning..." : "Re-scan Forks"}
              </button>
            </div>
            {!isTauriRuntime() ? (
              <p className="text-[11px] text-[var(--fg-subtle)]">
                Run native EXE to auto-scan LARP, VODKA, and LMB installs on this PC.
              </p>
            ) : extSaves.length === 0 ? (
              <p className="text-[11px] text-[var(--fg-subtle)]">
                No other LARP, VODKA, or LMB save folders detected automatically. Click <span className="font-semibold text-[var(--fg)]">Import Folder</span> above to pick any install or <span className="font-mono">SARC*</span> folder manually.
              </p>
            ) : (
              <div className="grid grid-cols-1 md:grid-cols-2 gap-2">
                {extSaves.map((src) => (
                  <div
                    key={src.savesDir}
                    className="rounded-xl p-2.5 bg-[var(--bg)]/60 border border-[var(--glass-edge)] flex items-center justify-between gap-2.5"
                  >
                    <div className="min-w-0">
                      <div className="text-xs font-bold truncate">
                        {src.label}{" "}
                        <span className="font-mono font-normal text-[10px] text-[var(--accent)]">
                          · {src.slotCount} slot{src.slotCount === 1 ? "" : "s"}
                          {src.latestPct !== null ? ` · ${src.latestPct}%` : ""}
                        </span>
                      </div>
                      <div className="font-mono text-[10px] text-[var(--fg-subtle)] truncate" title={src.sourcePath}>
                        {src.latestMission ? `${src.latestMission} · ` : ""}
                        {src.latestSavedLocal || src.sourcePath}
                      </div>
                    </div>
                    <button
                      disabled={!!importingSaveId}
                      onClick={() => {
                        setImportingSaveId(src.savesDir);
                        void importSavesFolder(src.sourcePath)
                          .then((msg) => { loadSaves(); onToast(msg); })
                          .catch((e) => onToast(`Import failed: ${String(e)}`))
                          .finally(() => setImportingSaveId(null));
                      }}
                      className="h-7 px-3 shrink-0 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[10.5px] font-bold flex items-center gap-1 cursor-pointer disabled:opacity-55"
                    >
                      {importingSaveId === src.savesDir && <Loader2 className="w-3 h-3 animate-spin" />}
                      {importingSaveId === src.savesDir ? "Importing..." : "Import"}
                    </button>
                  </div>
                ))}
              </div>
            )}
          </div>

          {!saves ? (
            <p className="text-xs text-[var(--fg-muted)]">Run native EXE to inspect saves.</p>
          ) : (
            <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
              <div className="space-y-2">
                <div className="text-[11px] font-mono font-bold text-[var(--fg-subtle)]">SAVE SLOTS ({saves.slots.length})</div>
                {saves.slots.length === 0 ? (
                  <p className="text-xs text-[var(--fg-muted)]">No saves found yet.</p>
                ) : (
                  saves.slots.map((s) => (
                    <div key={s.path} className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)]">
                      <div className="flex items-center justify-between text-xs font-bold">
                        <span>{s.mission || s.containerName}</span>
                        {s.completionPct !== null && <span className="font-mono text-[var(--accent)]">{s.completionPct}%</span>}
                      </div>
                      <div className="font-mono text-[10px] text-[var(--fg-subtle)] mt-1 flex justify-between">
                        <span>{s.containerName} · {s.isManual === true ? "Manual" : s.isManual === false ? "Auto" : "Slot"}</span>
                        <span>{s.savedLocal}</span>
                      </div>
                    </div>
                  ))
                )}
              </div>
              <div className="space-y-2">
                <div className="text-[11px] font-mono font-bold text-[var(--fg-subtle)]">BACKUPS ({saves.backups.length})</div>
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
                        onClick={() => void restoreSaveBackup(b.name).then(() => { loadSaves(); onToast(`Restored ${b.name}`); }).catch((e) => onToast(String(e)))}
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

      {/* PROFILES & BC1 */}
      {sub === "profiles" && (
        <section className="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div className="bc-glass rounded-2xl p-5 space-y-3.5">
            <h2 className="text-base font-extrabold">Player Profiles ({cfg.profiles.length})</h2>
            <div className="flex gap-2">
              <input
                value={newProfName}
                onChange={(e) => setNewProfName(e.target.value)}
                placeholder="Profile name..."
                className="flex-1 h-9 px-3 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)]"
              />
              <button
                onClick={() => void createProfile(newProfName).then((next) => { onConfigChange(next); setNewProfName(""); onToast("Saved profile."); }).catch((e) => onToast(String(e)))}
                className="h-9 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold flex items-center gap-1 cursor-pointer"
              >
                <Plus className="w-3.5 h-3.5" /> Save
              </button>
            </div>
            <div className="space-y-2">
              {cfg.profiles.length === 0 ? (
                <p className="text-xs text-[var(--fg-muted)]">No saved profiles yet.</p>
              ) : (
                cfg.profiles.map((p) => (
                  <div key={p.id} className={`rounded-xl p-3 flex items-center justify-between border ${cfg.activeProfileId === p.id ? "bg-[var(--card-sel)] border-[rgba(var(--accent-rgb),0.55)]" : "bg-[var(--surface)]/70 border-[var(--glass-edge)]"}`}>
                    <div>
                      <div className="text-xs font-bold">{p.name}</div>
                      <div className="font-mono text-[10px] text-[var(--fg-subtle)]">{p.preset} · {p.theme}</div>
                    </div>
                    <div className="flex items-center gap-1.5">
                      <button onClick={() => void switchProfile(p.id).then((next) => { onConfigChange(next); onToast(`Loaded '${p.name}'.`); }).catch((e) => onToast(String(e)))} className="h-7 px-2.5 rounded-lg bc-btn-soft text-[10.5px] font-bold cursor-pointer">Load</button>
                      <button aria-label="Delete profile" onClick={() => void deleteProfile(p.id).then((next) => { onConfigChange(next); onToast(`Deleted '${p.name}'.`); }).catch((e) => onToast(String(e)))} className="p-1.5 text-[var(--fg-subtle)] hover:text-[var(--danger)] cursor-pointer"><Trash2 className="w-3.5 h-3.5" /></button>
                    </div>
                  </div>
                ))
              )}
            </div>
          </div>

          <div className="bc-glass rounded-2xl p-5 space-y-3.5">
            <h2 className="text-base font-extrabold">Compact BC1 Share Code</h2>
            <button onClick={() => void exportBc1Code().then(async (code) => { await navigator.clipboard.writeText(code); setBc1Input(code); onToast("Copied BC1 code!"); }).catch((e) => onToast(String(e)))} className="w-full h-9 rounded-lg bc-btn-soft text-xs font-bold flex items-center justify-center gap-1.5 cursor-pointer">
              <Copy className="w-3.5 h-3.5" /> Copy Current BC1 Code
            </button>
            <textarea value={bc1Input} onChange={(e) => setBc1Input(e.target.value)} rows={2} placeholder="Paste BC1:... code" className="w-full p-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] font-mono text-xs text-[var(--fg)]" />
            <button onClick={() => void importBc1Code(bc1Input).then((next) => { onConfigChange(next); onToast("Applied BC1 code!"); }).catch((e) => onToast(String(e)))} className="w-full h-9 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-bold cursor-pointer">Apply BC1 Code</button>
          </div>
        </section>
      )}

      {/* CONTROLS */}
      {sub === "controls" && (
        <section className="bc-glass rounded-2xl p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">Visual Controls Editor (controls.ini)</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">Exact v2.70.2 keys · F11 reserved for screenshots &amp; HDR.</p>
            </div>
            <div className="flex flex-wrap gap-2">
              <button onClick={() => void applyControlsPreset("classic").then((v) => { setControls(v); onToast("Loaded Classic defaults."); })} className="h-8 px-2.5 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer">Classic</button>
              <button onClick={() => void applyControlsPreset("modern").then((v) => { setControls(v); onToast("Loaded Modern defaults."); })} className="h-8 px-2.5 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer">Modern</button>
              <button onClick={() => void persistControls(controls).then(() => onToast("Saved controls.ini!")).catch((e) => onToast(String(e)))} className="h-8 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer"><Save className="w-3.5 h-3.5" /> Save controls.ini</button>
            </div>
          </div>
          <div className="flex flex-wrap gap-1.5">
            {(Object.keys(CTRL_GROUPS) as CtrlGroup[]).map((g) => (
              <button key={g} onClick={() => setCtrlGroup(g)} className={`px-2.5 py-1 rounded-full text-[11px] font-semibold border cursor-pointer ${ctrlGroup === g ? "bg-[var(--accent)] text-[var(--accent-fg)] border-transparent" : "bg-[var(--surface)] text-[var(--fg-muted)] border-[var(--border)]"}`}>
                {CTRL_GROUPS[g].label}
              </button>
            ))}
          </div>
          <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-2.5">
            {CTRL_GROUPS[ctrlGroup].keys.map((k) => {
              const v = controls[k] ?? "";
              return (
                <div key={k} className="rounded-xl p-2.5 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-2">
                  <span className="font-mono text-[11px] text-[var(--fg-muted)] truncate">{k}</span>
                  {ctrlGroup === "tuning" ? (
                    <input value={v} onChange={(e) => setControls((prev) => ({ ...prev, [k]: e.target.value }))} className="w-24 h-7 px-2 rounded bg-[var(--bg)] border border-[var(--border)] text-xs font-mono text-[var(--fg)] text-right" />
                  ) : (
                    <button onClick={() => setCapturingKey(capturingKey === k ? null : k)} className={`h-7 px-2.5 rounded-lg font-mono text-[11px] font-bold cursor-pointer ${capturingKey === k ? "bg-[var(--accent-2)] text-[#1a110c]" : "bc-btn-soft"}`}>
                      {capturingKey === k ? "Press key..." : v || "none"}
                    </button>
                  )}
                </div>
              );
            })}
          </div>
        </section>
      )}

      {/* HDR PIXEL RASTERIZER */}
      {sub === "hdr" && (
        <section className="bc-glass rounded-2xl p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">Offline HDR (.lhdr) Calibrator</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                {hdrPreview ? `${hdrPreview.sourceLabel} (${hdrPreview.width}×${hdrPreview.height})` : "Full FP16 pixel-by-pixel PQ rasterizer in Rust"}
                {" · "}Writes <span className="font-mono">hdr, hdr_tonemap, hdr_max_nits, hdr_paper_white</span>.
              </p>
            </div>
            <div className="flex flex-wrap gap-2">
              {lhdrFiles.length > 0 && (
                <select value={selectedLhdr} onChange={(e) => setSelectedLhdr(e.target.value)} className="h-8 px-2 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs font-mono">
                  <option value="">Built-in Test Ramp</option>
                  {lhdrFiles.map((f) => <option key={f.path} value={f.path}>{f.name}</option>)}
                </select>
              )}
              <button onClick={() => void persistHdrSettings(TM_NAMES[tmIdx], peakNits, paperWhite).then(() => onToast(`Saved HDR (${TM_NAMES[tmIdx]}, ${peakNits} / ${paperWhite} nits)!`)).catch((e) => onToast(String(e)))} className="h-8 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer">
                <Save className="w-3.5 h-3.5" /> Save HDR
              </button>
            </div>
          </div>

          {hdrPreview?.bmpDataUrl ? (
            <img src={hdrPreview.bmpDataUrl} alt="HDR Preview" className="w-full rounded-xl border border-[var(--border)] max-h-60 object-cover" />
          ) : (
            <div className="h-36 rounded-xl bg-[var(--bg)] border border-[var(--border)] flex items-center justify-center text-xs text-[var(--fg-muted)]">
              Run native EXE to rasterize live FP16 .lhdr captures &amp; ButterCream HDR ramp.
            </div>
          )}

          {/* HDR Calibration Quick Guide */}
          <div className="rounded-xl p-3.5 bg-[rgba(var(--accent-rgb),0.08)] border border-[rgba(var(--accent-rgb),0.28)] space-y-2">
            <div className="text-[11px] font-mono font-bold text-[var(--accent)]">
              WHAT TO LOOK FOR WHEN CALIBRATING HDR
            </div>
            <ul className="grid grid-cols-1 md:grid-cols-2 gap-x-5 gap-y-1.5 text-[11px] text-[var(--fg-muted)] leading-snug">
              <li>
                <span className="font-bold text-[var(--fg)]">1. Pick a test shot:</span> Press{" "}
                <span className="font-mono text-[var(--fg)]">F11</span> in-game on a bright sky or neon night scene to save an <span className="font-mono">.lhdr</span> capture (or use the built-in ramp).
              </li>
              <li>
                <span className="font-bold text-[var(--fg)]">2. Tonemapper:</span>{" "}
                <span className="font-semibold text-[var(--fg)]">RenoDRT</span> (recommended) keeps neon/sky colors rich; <span className="font-semibold text-[var(--fg)]">ACES</span> adds contrast; <span className="font-semibold text-[var(--fg)]">DICE</span> rolls off bright peaks smoothly.
              </li>
              <li>
                <span className="font-bold text-[var(--fg)]">3. Max Nits (Peak):</span> Match your display peak (400–600 DisplayHDR, ~1000 OLED/Mini-LED). Check clouds, streetlights &amp; sun reflections — raise if flat white/clipped, lower if dull.
              </li>
              <li>
                <span className="font-bold text-[var(--fg)]">4. Paper White:</span> Sets overall brightness &amp; UI comfort (~100–203 nits dark room, 203–300 bright room). Whites should feel crisp, not blinding or gray.
              </li>
              <li>
                <span className="font-bold text-[var(--fg)]">5. Shadows &amp; Highlights:</span> Keep dark alleys detailed without turning milky gray; keep bright gradients smooth without harsh color bands.
              </li>
              <li>
                <span className="font-bold text-[var(--fg)]">6. Saturation &amp; Save:</span> Keep gold/skin natural (avoid glowing oranges/neons), then click <span className="font-semibold text-[var(--fg)]">Save HDR</span> to write to <span className="font-mono">settings.ini</span>.
              </li>
            </ul>
          </div>

          <div className="grid grid-cols-1 md:grid-cols-3 lg:grid-cols-4 gap-3 text-xs">
            <label className="space-y-1">
              <span className="text-[var(--fg-muted)] font-semibold">Tonemapper</span>
              <select value={tmIdx} onChange={(e) => setTmIdx(Number(e.target.value))} className="w-full h-8 px-2 rounded-lg bg-[var(--surface)] border border-[var(--border)] font-mono">
                <option value={1}>RenoDRT</option>
                <option value={2}>ACES</option>
                <option value={3}>DICE</option>
                <option value={4}>Reinhard</option>
                <option value={0}>Game Default</option>
              </select>
            </label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Max Nits: {peakNits}</span><input type="range" min={200} max={4000} step={50} value={peakNits} onChange={(e) => setPeakNits(Number(e.target.value))} className="w-full accent-[var(--accent)]" /></label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Paper White: {paperWhite}</span><input type="range" min={80} max={500} step={5} value={paperWhite} onChange={(e) => setPaperWhite(Number(e.target.value))} className="w-full accent-[var(--accent-2)]" /></label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Exposure: {exposure.toFixed(2)}</span><input type="range" min={0.4} max={2.5} step={0.05} value={exposure} onChange={(e) => setExposure(Number(e.target.value))} className="w-full accent-[var(--accent)]" /></label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Highlights: {highlights.toFixed(2)}</span><input type="range" min={0.5} max={1.5} step={0.05} value={highlights} onChange={(e) => setHighlights(Number(e.target.value))} className="w-full accent-[var(--accent)]" /></label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Shadows: {shadows.toFixed(2)}</span><input type="range" min={0.5} max={1.5} step={0.05} value={shadows} onChange={(e) => setShadows(Number(e.target.value))} className="w-full accent-[var(--accent-2)]" /></label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Contrast: {contrast.toFixed(2)}</span><input type="range" min={0.6} max={1.6} step={0.05} value={contrast} onChange={(e) => setContrast(Number(e.target.value))} className="w-full accent-[var(--accent)]" /></label>
            <label className="space-y-1"><span className="text-[var(--fg-muted)] font-semibold">Saturation: {saturation.toFixed(2)}</span><input type="range" min={0.0} max={1.8} step={0.05} value={saturation} onChange={(e) => setSaturation(Number(e.target.value))} className="w-full accent-[var(--accent-2)]" /></label>
          </div>
        </section>
      )}

      {/* BENCH COMPARE A/B PNG CARD (real recorded logs only!) */}
      {sub === "bench" && (
        <section className="bc-glass rounded-2xl p-5 space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="text-base font-extrabold">Compare A/B Bench Card (1200×630 PNG)</h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                Auto-loads real frametime logs from <span className="font-mono">logs\*-frametimes.csv</span> (zero made-up defaults).
              </p>
            </div>
            <div className="flex flex-wrap gap-2">
              <button
                onClick={() => loadBench(true)}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
              >
                Re-scan logs\
              </button>
              <button
                onClick={() => setShowManualBench((v) => !v)}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer"
              >
                {showManualBench ? "Hide Manual Edit" : "Edit Values Manually"}
              </button>
              <button
                disabled={!bAvg && !cAvg}
                onClick={() => void handleSaveBenchPng()}
                className="h-8 px-3.5 rounded-lg bg-[var(--accent)] text-[var(--accent-fg)] text-[11px] font-bold flex items-center gap-1.5 cursor-pointer disabled:opacity-45"
              >
                <Download className="w-3.5 h-3.5" /> Export PNG
              </button>
            </div>
          </div>

          {benchRuns.length === 0 ? (
            <div className="rounded-xl p-4 bg-[var(--surface)]/65 border border-[var(--glass-edge)] text-xs text-[var(--fg-muted)] space-y-1">
              <div className="font-bold text-[var(--fg)]">No recorded benchmark logs found yet.</div>
              <p>
                Launch ButterCream via the <strong>Launch ▾ → Run Diagnostic ButterCream</strong> menu with <strong>Stutter / Hitch</strong> checked (or copy a <span className="font-mono">*-frametimes.csv</span> into <span className="font-mono">logs\</span>) to populate real FPS, 1% Low, and 0.1% Low comparisons automatically.
              </p>
            </div>
          ) : (
            <div className="grid grid-cols-1 md:grid-cols-2 gap-3 text-xs">
              <label className="space-y-1">
                <span className="text-[var(--fg-muted)] font-semibold">Baseline Run</span>
                <select
                  value={baseRunId}
                  onChange={(e) => {
                    const id = e.target.value;
                    setBaseRunId(id);
                    applyRunToFields(benchRuns.find((r) => r.id === id), "base");
                  }}
                  className="w-full h-9 px-2.5 rounded-xl bg-[var(--surface)] border border-[var(--border)] font-mono text-[11px]"
                >
                  <option value="">(None / single-run card)</option>
                  {benchRuns.map((r) => (
                    <option key={r.id} value={r.id}>
                      {r.label} — {r.avgFps} FPS ({r.frames}f · {r.modifiedLocal})
                    </option>
                  ))}
                </select>
              </label>
              <label className="space-y-1">
                <span className="text-[var(--fg-muted)] font-semibold">Candidate Run</span>
                <select
                  value={candRunId}
                  onChange={(e) => {
                    const id = e.target.value;
                    setCandRunId(id);
                    applyRunToFields(benchRuns.find((r) => r.id === id), "cand");
                  }}
                  className="w-full h-9 px-2.5 rounded-xl bg-[var(--surface)] border border-[var(--border)] font-mono text-[11px]"
                >
                  <option value="">Select run...</option>
                  {benchRuns.map((r) => (
                    <option key={r.id} value={r.id}>
                      {r.label} — {r.avgFps} FPS ({r.frames}f · {r.modifiedLocal})
                    </option>
                  ))}
                </select>
              </label>
            </div>
          )}

          {showManualBench && (
            <div className="grid grid-cols-2 md:grid-cols-3 lg:grid-cols-6 gap-2 text-[11px] pt-1">
              <label className="col-span-2 space-y-1"><span className="text-[var(--fg-muted)]">Title</span><input value={benchTitle} onChange={(e) => setBenchTitle(e.target.value)} className="w-full h-8 px-2 rounded bg-[var(--surface)] border border-[var(--border)]" /></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">Base Label</span><input value={baseLabel} onChange={(e) => setBaseLabel(e.target.value)} className="w-full h-8 px-2 rounded bg-[var(--surface)] border border-[var(--border)]" /></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">Cand Label</span><input value={candLabel} onChange={(e) => setCandLabel(e.target.value)} className="w-full h-8 px-2 rounded bg-[var(--surface)] border border-[var(--border)]" /></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">Avg FPS (A/B)</span><div className="flex gap-1"><input value={bAvg} onChange={(e) => setBAvg(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /><input value={cAvg} onChange={(e) => setCAvg(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /></div></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">1% Low (A/B)</span><div className="flex gap-1"><input value={b1Low} onChange={(e) => setB1Low(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /><input value={c1Low} onChange={(e) => setC1Low(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /></div></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">0.1% Low (A/B)</span><div className="flex gap-1"><input value={b01Low} onChange={(e) => setB01Low(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /><input value={c01Low} onChange={(e) => setC01Low(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /></div></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">VRAM MiB (A/B)</span><div className="flex gap-1"><input value={bVram} onChange={(e) => setBVram(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /><input value={cVram} onChange={(e) => setCVram(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /></div></label>
              <label className="space-y-1"><span className="text-[var(--fg-muted)]">CPU ms (A/B)</span><div className="flex gap-1"><input value={bCpu} onChange={(e) => setBCpu(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /><input value={cCpu} onChange={(e) => setCCpu(e.target.value)} className="w-1/2 h-8 px-1.5 rounded bg-[var(--surface)] border border-[var(--border)] font-mono" /></div></label>
            </div>
          )}

          {(bAvg || cAvg || showManualBench) && (
            <canvas ref={benchCanvasRef} width={1200} height={630} className="w-full rounded-xl border border-[var(--border-strong)]" />
          )}
        </section>
      )}

      {/* LOGS, DIAGNOSTICS LITE & UNIFIED GIVE FEEDBACK */}
      {sub === "logs" && (
        <section className="space-y-4">
          <div className="bc-glass rounded-2xl p-5 space-y-3">
            <div>
              <h2 className="text-base font-extrabold flex items-center gap-2">
                <Bug className="w-4 h-4 text-[var(--accent)]" />
                Give Feedback / Report a Bug
              </h2>
              <p className="text-[11px] text-[var(--fg-muted)]">
                One step: packs your privacy-scrubbed logs, opens Explorer with the <span className="font-mono">.zip</span> selected, and pre-fills your PC diagnostics into a GitHub issue. Just drag &amp; drop the highlighted zip!
              </p>
            </div>
            <textarea
              value={feedbackText}
              onChange={(e) => setFeedbackText(e.target.value)}
              rows={3}
              placeholder="What would you like to share or report?"
              className="w-full p-3 rounded-xl bg-[var(--surface)] border border-[var(--border)] text-xs text-[var(--fg)] focus:outline-none focus:border-[var(--accent)]"
            />
            <button
              disabled={sendingFeedback || !isTauriRuntime()}
              onClick={() => {
                setSendingFeedback(true);
                submitFeedback(feedbackText)
                  .then(async (res) => {
                    try { await navigator.clipboard.writeText(res.markdownBody); } catch {}
                    await openSafeExternal(res.issueUrl);
                    onToast("Packed logs & selected zip in Explorer — drag & drop it into the GitHub issue!");
                  })
                  .catch((e) => onToast(`Feedback pack failed: ${String(e)}`))
                  .finally(() => setSendingFeedback(false));
              }}
              className="h-9 px-4 rounded-xl bg-[var(--accent)] text-[var(--accent-fg)] text-xs font-extrabold cursor-pointer disabled:opacity-50"
            >
              {sendingFeedback ? "Packing logs..." : "Pack Logs & Open GitHub Issue"}
            </button>
          </div>

          {advancedMode && (
          <>
          <div className="bc-glass rounded-2xl p-5 space-y-3">
            <div>
              <h3 className="text-sm font-extrabold">Diagnostics Lite Checks (used by Launch ▾ → Run Diagnostic ButterCream)</h3>
              <p className="text-[11px] text-[var(--fg-muted)]">Runs on your normal release build — zero separate diag download needed.</p>
            </div>
            <div className="grid grid-cols-1 md:grid-cols-2 gap-2 text-xs">
              {[
                { key: "liteDiagStutter" as const, title: "Stutter / Hitch Profiler", desc: "Logs >40ms hitches, CardTimes & perf overlay." },
                { key: "liteDiagGpuCrash" as const, title: "GPU Crash (DRED + Dump)", desc: "Full DRED breadcrumbs, sync log & small crash dump." },
                { key: "liteDiagHang" as const, title: "Hang / Freeze Watchdog", desc: "Tracks sync stalls & page-fault breadcrumbs." },
                { key: "liteDiagCardTimesAll" as const, title: "CardTimes All Passes", desc: "Heavier per-pass GPU timing (requires Stutter)." },
                { key: "liteDiagHeavyD3d12" as const, title: "Heavy D3D12 Debug Layer", desc: "Validation errors (requires GPU Crash + Graphics Tools)." },
              ].map((item) => (
                <label
                  key={item.key}
                  className="rounded-xl p-2.5 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-start gap-2.5 cursor-pointer"
                >
                  <input
                    type="checkbox"
                    checked={Boolean(cfg[item.key])}
                    onChange={(e) => {
                      const next = { ...cfg, [item.key]: e.target.checked };
                      onConfigChange(next);
                      if (isTauriRuntime()) {
                        void persistConfig(next).then(onConfigChange).catch(() => {});
                      }
                    }}
                    className="accent-[var(--accent)] mt-0.5 w-3.5 h-3.5 cursor-pointer"
                  />
                  <div>
                    <div className="font-bold">{item.title}</div>
                    <div className="text-[10.5px] text-[var(--fg-muted)]">{item.desc}</div>
                  </div>
                </label>
              ))}
            </div>
          </div>

          <div className="bc-glass rounded-2xl p-5 space-y-3">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="text-sm font-extrabold">Log Viewer</h3>
              <select value={logName} onChange={(e) => setLogName(e.target.value as "play.log" | "precompile-last.log")} className="h-8 px-2.5 rounded-lg bg-[var(--surface)] border border-[var(--border)] text-xs font-mono">
                <option value="play.log">play.log</option>
                <option value="precompile-last.log">precompile-last.log</option>
              </select>
            </div>
            <pre className="p-3 rounded-xl bg-[var(--bg)] border border-[var(--border)] font-mono text-[10.5px] text-[var(--fg-muted)] max-h-72 overflow-auto bc-scroll whitespace-pre-wrap">
              {logTail?.exists ? logTail.lines.join("\n") : "No log lines recorded yet — launch or precompile once."}
            </pre>
          </div>
          </>
          )}
        </section>
      )}

      {/* PC HEALTH CHECKS & ONE-CLICK FIXES */}
      {sub === "fixes" && (
        <section className="space-y-4">
          <div className="bc-glass rounded-2xl p-5 space-y-3">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div>
                <h2 className="text-base font-extrabold">PC Health Checks (Live D3D12 ReBAR, Dev Mode, HAGS, Pagefile &amp; More)</h2>
                <p className="text-[11px] text-[var(--fg-muted)]">
                  Detects real Windows &amp; GPU readiness directly via D3D12 <span className="font-mono">OPTIONS16</span> and registry checks — zero PowerShell.
                </p>
              </div>
              <button
                disabled={!isTauriRuntime()}
                onClick={() => { onRefreshSnapshot(); onToast("Re-scanned PC health checks."); }}
                className="h-8 px-3 rounded-lg bc-btn-soft text-[11px] font-semibold cursor-pointer disabled:opacity-50"
              >
                Re-check Health
              </button>
            </div>

            {snapshot.pcHealthChecks.length === 0 ? (
              <p className="text-xs text-[var(--fg-muted)]">Run native EXE to probe ReBAR, Developer Mode, HAGS, Pagefile, TDR, Huge Pages, and microcode.</p>
            ) : (
              <div className="space-y-2">
                {snapshot.pcHealthChecks.map((c) => {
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
                      className={`rounded-xl p-3 border flex flex-wrap items-center justify-between gap-3 ${
                        c.id === "rebar" && (c.status === "warn" || c.status === "fail")
                          ? "bg-[var(--warn)]/10 border-[var(--warn)]/45"
                          : "bg-[var(--surface)]/70 border-[var(--glass-edge)]"
                      }`}
                    >
                      <div className="min-w-0 flex-1">
                        <div className="text-xs font-bold flex flex-wrap items-center gap-2">
                          {c.name}
                          <span className={`font-mono text-[9px] font-extrabold px-1.5 py-0.5 rounded-full border uppercase ${tone}`}>
                            {c.status}
                          </span>
                          <span className="font-mono text-[10.5px] font-normal text-[var(--fg-subtle)]">
                            {c.value}
                          </span>
                        </div>
                        <div className="text-[10.5px] text-[var(--fg-muted)] mt-0.5">{c.detail}</div>
                      </div>
                      {c.fixOp && (
                        <button
                          onClick={() =>
                            void runPcFix(c.fixOp as Parameters<typeof runPcFix>[0])
                              .then((m) => { onToast(m); onRefreshSnapshot(); })
                              .catch((e) => onToast(String(e)))
                          }
                          className="h-8 px-3 shrink-0 rounded-lg bc-btn-soft text-[11px] font-bold cursor-pointer"
                        >
                          {c.fixLabel || "Apply (UAC)"}
                        </button>
                      )}
                    </div>
                  );
                })}
              </div>
            )}
          </div>

          {advancedMode && (
          <div className="bc-glass rounded-2xl p-5 space-y-3">
            <div>
              <h3 className="text-sm font-extrabold">Advanced Tuning &amp; Restore Defaults (Native UAC)</h3>
              <p className="text-[11px] text-[var(--fg-muted)]">Closed <span className="font-mono">--admin-task</span> allowlist, zero PowerShell, zero <span className="font-mono">-EncodedCommand</span>.</p>
            </div>
            <div className="grid grid-cols-1 md:grid-cols-2 gap-2.5">
              {[
                { op: "nv-heap-1024" as const, title: "NVIDIA Shader Heap 1024 MiB", desc: "Sets 0x001ABC0F + isolates DXCache (unlimited)." },
                { op: "nv-heap-2048" as const, title: "NVIDIA Shader Heap 2048 MiB", desc: "Sets 0x001ABC0F to 2048 MiB + isolates DXCache." },
                { op: "nv-heap-remove" as const, title: "Remove NVIDIA Profile", desc: "Deletes ButterCream's custom NVIDIA DRS profile." },
                { op: "restore-defaults" as const, title: "Restore All PC Defaults", desc: "Resets Dev Mode, TDR, Huge Pages & NV profile in one UAC prompt." },
              ].map((fx) => (
                <div key={fx.op} className="rounded-xl p-3 bg-[var(--surface)]/70 border border-[var(--glass-edge)] flex items-center justify-between gap-3">
                  <div>
                    <div className="text-xs font-bold">{fx.title}</div>
                    <div className="text-[10.5px] text-[var(--fg-muted)] mt-0.5">{fx.desc}</div>
                  </div>
                  <button onClick={() => void runPcFix(fx.op).then((m) => { onToast(m); onRefreshSnapshot(); }).catch((e) => onToast(String(e)))} className="h-8 px-3 shrink-0 rounded-lg bc-btn-soft text-[11px] font-bold cursor-pointer">
                    Apply (UAC)
                  </button>
                </div>
              ))}
            </div>
          </div>
          )}
        </section>
      )}
    </div>
  );
}
