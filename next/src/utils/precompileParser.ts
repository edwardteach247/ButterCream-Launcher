// Pure precompile stdout/stderr parser mirroring launcher/bin/buildview.ps1
// and ButterCream apps/larp/src/precompile.rs (--progress format).

export type PrecompilePhase =
  | "starting"
  | "checking"
  | "translating"
  | "compiling"
  | "merging"
  | "rewarming"
  | "done"
  | "error";

export interface PrecompileState {
  active: boolean;
  finished: boolean;
  phase: PrecompilePhase;
  phaseTitle: string;
  status: string;
  detail: string;
  fraction: number; // 0..1
  indeterminate: boolean;
  pctLabel: string;
  rateLabel: string;
  etaSec: number | null;
  startedAtMs: number;
  compileStartMs: number | null;
  compileBaseDone: number;
  maxWorkDone: number;
  planSeen: boolean;
  listed: number;
  selected: number;
  cached: number;
  toCompile: number;
  workersNote: string;
  summary: string;
  lastError: string;
  exitCode: number | null;
}

export function createInitialPrecompileState(nowMs = Date.now()): PrecompileState {
  return {
    active: true,
    finished: false,
    phase: "starting",
    phaseTitle: "STARTING PRECOMPILER",
    status: "Checking pipeline catalog…",
    detail: "Preparing offline D3D12 shader & pipeline compilation",
    fraction: 0,
    indeterminate: true,
    pctLabel: "…",
    rateLabel: "",
    etaSec: null,
    startedAtMs: nowMs,
    compileStartMs: null,
    compileBaseDone: 0,
    maxWorkDone: 0,
    planSeen: false,
    listed: 0,
    selected: 0,
    cached: 0,
    toCompile: 0,
    workersNote: "",
    summary: "",
    lastError: "",
    exitCode: null,
  };
}

export function formatDuration(seconds: number): string {
  const safe = Math.max(0, Math.floor(seconds));
  const mins = Math.floor(safe / 60);
  const secs = safe % 60;
  return `${mins}:${secs.toString().padStart(2, "0")}`;
}

function fmtNum(n: number): string {
  return n.toLocaleString("en-US");
}

function fmtPct(frac: number): string {
  const pct = Math.max(0, Math.min(99, frac * 100));
  return pct > 0 && pct < 10 ? `${pct.toFixed(1)}%` : `${Math.round(pct)}%`;
}

export function applyPrecompileLine(
  prev: PrecompileState,
  rawLine: string,
  nowMs = Date.now()
): PrecompileState {
  if (!rawLine) return prev;
  // Strip launcher stderr prefix & ANSI escapes
  let tr = rawLine
    .replace(/^\[stderr\]\s*/i, "")
    .replace(/\x1b\[[0-9;]*[A-Za-z]/g, "")
    .trim();
  if (!tr) return prev;

  // Ignore routine tracing INFO/DEBUG/WARN timestamps; keep ERROR/FATAL
  const tsMatch = tr.match(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?\s+(.*)$/);
  if (tsMatch) {
    const errMatch = tsMatch[1].match(/^(?:ERROR|FATAL)\b(?:\s+[\w:]+:)?\s*(.*)$/);
    if (errMatch && errMatch[1].trim()) {
      const text = errMatch[1].trim();
      return { ...prev, lastError: text, detail: `Error: ${text}` };
    }
    return prev;
  }

  // Note lines injected by Launcher Next
  if (tr.startsWith("[note] ")) {
    return { ...prev, detail: tr.slice(7).trim() };
  }

  if (tr.toLowerCase() === "check") {
    return {
      ...prev,
      phase: "checking",
      phaseTitle: "CHECKING PIPELINE CATALOG",
      status: "Checking pipeline catalog",
      indeterminate: true,
      pctLabel: "…",
    };
  }

  if (tr.toLowerCase() === "done" || tr.toLowerCase() === "game") {
    return {
      ...prev,
      phase: "done",
      phaseTitle: "PRECOMPILATION COMPLETE",
      status: "Precompilation complete!",
      fraction: 1,
      indeterminate: false,
      pctLabel: "100%",
      etaSec: null,
    };
  }

  // Native larp.exe `precompile --progress` line:
  // `progress <done>/<total> <phase> [pct] [eta=<N>s] [loaded=.. compiled=.. missing=..]`
  const prog = tr.match(/^progress\s+(\d+)\s*\/\s*(\d+)\s+([^\s]+)(.*)$/i);
  if (prog) {
    const done = Number(prog[1]);
    const tot = Number(prog[2]);
    const phase = prog[3].toLowerCase();
    const tail = prog[4] || "";

    if (phase === "done" || phase === "up-to-date") {
      return {
        ...prev,
        phase: "done",
        phaseTitle: phase === "up-to-date" ? "CACHE UP TO DATE" : "PRECOMPILATION COMPLETE",
        status:
          phase === "up-to-date"
            ? "All pipelines are already up to date!"
            : "Precompilation complete!",
        fraction: 1,
        indeterminate: false,
        pctLabel: "100%",
        etaSec: null,
      };
    }
    if (phase === "checking") {
      return {
        ...prev,
        phase: "checking",
        phaseTitle: "CHECKING PIPELINE CATALOG",
        status: "Checking pipeline catalog…",
        indeterminate: true,
        pctLabel: "…",
      };
    }
    if (phase === "translating") {
      return {
        ...prev,
        phase: "translating",
        phaseTitle: "TRANSLATING SHADERS (CPU)",
        status:
          prev.toCompile > 0
            ? `Translating uncached shaders for ${fmtNum(prev.toCompile)} pipeline(s)`
            : "Translating uncached shaders on CPU threads",
        detail: "Translating Xbox DXIL → D3D12 shaders; bar advances as GPU workers compile.",
        indeterminate: true,
        pctLabel: "…",
      };
    }
    if (phase === "merging") {
      return {
        ...prev,
        phase: "merging",
        phaseTitle: "FINALIZING CACHE",
        status: "Merging compiled pipeline markers into cache",
        detail: "Writing merged pipeline markers to disk cache…",
        fraction: 0.99,
        indeterminate: true,
        pctLabel: "99%",
        etaSec: null,
      };
    }
    if (phase === "rewarming") {
      const loadedM = tail.match(/\bloaded=(\d+)\b/);
      const compiledM = tail.match(/\bcompiled=(\d+)\b/);
      const hasCounts = loadedM && compiledM && tot > 0 && done > 0;
      const frac = tot > 0 && done > 0 ? Math.max(0, Math.min(0.99, done / tot)) : 0.99;
      return {
        ...prev,
        phase: "rewarming",
        phaseTitle: "REWARMING DRIVER CACHE",
        status: hasCounts
          ? `Active set ${fmtNum(done)} / ${fmtNum(tot)} (${fmtNum(Number(loadedM[1]))} cached, ${fmtNum(Number(compiledM[1]))} compiled)`
          : tot > 0 && done > 0
          ? `Loading ${fmtNum(done)} of ${fmtNum(tot)} active pipelines into D3DSCache`
          : "Loading active playing set into Windows D3DSCache",
        detail: "Warming active playing set into Windows D3DSCache…",
        fraction: frac,
        indeterminate: !(tot > 0 && done > 0),
        pctLabel: tot > 0 && done > 0 ? fmtPct(frac) : "99%",
        etaSec: null,
      };
    }
    if (phase !== "compiling" && phase !== "building" && phase !== "pipelines") {
      return prev;
    }

    const etaMatch = tail.match(/\beta=(\d+)s\b/i);
    const explicitEta = etaMatch ? Number(etaMatch[1]) : null;
    return applyWorkProgress(prev, done, tot, "", explicitEta, "pipelines", nowMs);
  }

  // Plan line: `precompile     39664 listed, 12345 selected (12000 cached, 345 to compile, 0 unresolved)`
  const plan = tr.match(
    /^precompile\s+(\d+)\s+listed,\s+(\d+)\s+selected\s+\((\d+)\s+cached,\s+(\d+)\s+to compile,\s+(\d+)\s+unresolved\)/i
  );
  if (plan) {
    const listed = Number(plan[1]);
    const selected = Number(plan[2]);
    const cached = Number(plan[3]);
    const toCompile = Number(plan[4]);
    if (toCompile <= 0) {
      return {
        ...prev,
        planSeen: true,
        listed,
        selected,
        cached,
        toCompile,
        phase: "merging",
        phaseTitle: "FINALIZING CACHE",
        status: `All ${fmtNum(selected)} selected pipelines already cached — verifying`,
        detail: `${fmtNum(listed)} listed | ${fmtNum(selected)} selected | ${fmtNum(cached)} cached`,
        fraction: 0.99,
        indeterminate: true,
        pctLabel: "99%",
      };
    }
    return {
      ...prev,
      planSeen: true,
      listed,
      selected,
      cached,
      toCompile,
      phase: "checking",
      phaseTitle: "PRECOMPILING SHADERS & PIPELINES",
      status: `Found ${fmtNum(toCompile)} pipelines to compile (${fmtNum(cached)} cached)`,
      detail: `${fmtNum(listed)} listed | ${fmtNum(selected)} selected | ${fmtNum(cached)} cached`,
      indeterminate: true,
      pctLabel: "0%",
    };
  }

  if (/^precompile\s+translating\b/i.test(tr)) {
    return {
      ...prev,
      phase: "translating",
      phaseTitle: "TRANSLATING SHADERS (CPU)",
      status:
        prev.toCompile > 0
          ? `Translating uncached shaders for ${fmtNum(prev.toCompile)} pipeline(s)`
          : "Translating uncached shaders on CPU threads",
      detail: "Translating Xbox DXIL → D3D12 shaders; bar advances as GPU workers compile.",
      indeterminate: true,
      pctLabel: "…",
    };
  }

  const translated = tr.match(
    /^precompile\s+translated\s+(\d+)\s*\/\s*(\d+)\s+unique shaders.*in\s+([\d.]+)s/i
  );
  if (translated) {
    return {
      ...prev,
      phase: "translating",
      status: `Translated ${fmtNum(Number(translated[1]))} unique shaders in ${translated[3]}s`,
      detail: `${fmtNum(Number(translated[1]))}/${fmtNum(Number(translated[2]))} shaders ready · starting D3D12 workers…`,
      indeterminate: true,
    };
  }

  const dispatch = tr.match(
    /^precompile\s+dispatching\s+(\d+)\s+recipes?\s+across\s+(\d+)\s+worker process.*x\s+(\d+)\s+thread/i
  );
  if (dispatch) {
    const recipes = Number(dispatch[1]);
    const workersNote = `${dispatch[2]} workers × ${dispatch[3]} threads`;
    return {
      ...prev,
      phase: "compiling",
      phaseTitle: "COMPILING D3D12 PIPELINES",
      compileStartMs: nowMs,
      compileBaseDone: 0,
      maxWorkDone: 0,
      toCompile: prev.toCompile > 0 ? prev.toCompile : recipes,
      workersNote,
      status: `Compiling 0 of ${fmtNum(recipes)} pipelines (${workersNote})`,
      detail: `${fmtNum(recipes)} recipes queued · ${workersNote}`,
      indeterminate: false,
      fraction: 0,
      pctLabel: "0%",
    };
  }

  if (/^precompile\s+rewarming\b/i.test(tr)) {
    return {
      ...prev,
      phase: "rewarming",
      phaseTitle: "REWARMING DRIVER CACHE",
      status: "Loading active playing set into Windows D3DSCache",
      detail: "Re-opening active playing set into Windows D3DSCache…",
      fraction: 0.99,
      indeterminate: true,
      pctLabel: "99%",
    };
  }

  const sumM = tr.match(/^precompile:\s+(.+)$/i);
  if (sumM) {
    const text = sumM[1].trim();
    return { ...prev, summary: text, detail: text };
  }

  const errM = tr.match(/^Error:\s*(.+)$/i);
  if (errM) {
    const text = errM[1].trim();
    return { ...prev, lastError: text, detail: `Error: ${text}` };
  }

  // Tab-delimited LARP_PRECOMPILE_PROGRESS (`what\tdone\ttotal\trate\teta_sec`)
  if (tr.includes("\t")) {
    const f = tr.split("\t");
    if (f.length >= 3 && /^\d+$/.test(f[1]) && /^\d+$/.test(f[2]) && Number(f[2]) > 0) {
      const rate = f[3]?.trim() ?? "";
      const eta = f[4] && /^\d+$/.test(f[4]) ? Number(f[4]) : null;
      return applyWorkProgress(prev, Number(f[1]), Number(f[2]), rate, eta, f[0].trim() || "pipelines", nowMs);
    }
  }

  // Strictly anchored legacy fallback
  const leg = tr.match(/^(?:compiling|compiled|pipelines?)\s+(\d+)\s*\/\s*(\d+)(?:\s+(?:pipelines?|shaders?))?\b/i);
  if (leg && Number(leg[2]) > 0) {
    return applyWorkProgress(prev, Number(leg[1]), Number(leg[2]), "", null, "pipelines", nowMs);
  }

  return prev;
}

function applyWorkProgress(
  prev: PrecompileState,
  done: number,
  tot: number,
  rawRate: string,
  explicitEta: number | null,
  what: string,
  nowMs: number
): PrecompileState {
  if (
    prev.planSeen &&
    prev.selected > 0 &&
    tot > 0 &&
    tot !== prev.selected &&
    tot !== prev.toCompile
  ) {
    return prev;
  }

  const useDelta =
    prev.planSeen && prev.toCompile > 0 && prev.cached > 0 && tot >= prev.cached;
  const workDone = useDelta
    ? Math.max(0, Math.min(prev.toCompile, done - prev.cached))
    : Math.max(0, Math.min(tot, done));
  const workTot = useDelta ? prev.toCompile : Math.max(1, tot);

  const compileStartMs = prev.compileStartMs ?? nowMs;
  const compileBaseDone = prev.compileStartMs === null ? workDone : prev.compileBaseDone;
  if (prev.compileStartMs !== null && workDone < prev.maxWorkDone) {
    return prev;
  }
  const maxWorkDone = Math.max(prev.maxWorkDone, workDone);

  if (workDone >= workTot) {
    return {
      ...prev,
      phase: "merging",
      phaseTitle: "FINALIZING CACHE",
      status: `Finished compiling ${fmtNum(workTot)} pipelines — finalizing cache`,
      detail: "Merging markers and finishing GPU driver cache writes…",
      fraction: 0.99,
      indeterminate: true,
      pctLabel: "99%",
      etaSec: null,
      compileStartMs,
      compileBaseDone,
      maxWorkDone,
    };
  }

  const frac = Math.max(0, Math.min(0.99, workDone / workTot));
  const dt = (nowMs - compileStartMs) / 1000;
  const dd = workDone - compileBaseDone;
  let rateLabel = "";
  let etaSec: number | null = explicitEta;

  if (rawRate) {
    rateLabel = `${rawRate}/s`;
  } else if (dt >= 0.8 && dd > 0) {
    const rate = dd / dt;
    rateLabel = `${rate.toFixed(1)}/s`;
    if (etaSec === null && workTot - workDone > 0 && rate > 0.05) {
      etaSec = Math.ceil((workTot - workDone) / rate);
    }
  }

  const wPart = prev.workersNote ? ` · ${prev.workersNote}` : "";
  const status = useDelta
    ? `${fmtNum(workDone)} of ${fmtNum(workTot)} new pipelines compiled`
    : `${fmtNum(workDone)} of ${fmtNum(workTot)} ${what}`;
  const detail = useDelta
    ? `Total cache: ${fmtNum(done)} / ${fmtNum(tot)} (${fmtNum(prev.cached)} cached)${wPart}`
    : prev.workersNote
    ? `Active: ${prev.workersNote}`
    : prev.detail;

  return {
    ...prev,
    phase: "compiling",
    phaseTitle: "COMPILING D3D12 PIPELINES",
    status,
    detail,
    fraction: frac,
    indeterminate: false,
    pctLabel: fmtPct(frac),
    rateLabel,
    etaSec,
    compileStartMs,
    compileBaseDone,
    maxWorkDone,
  };
}

export function applyPrecompileExit(
  prev: PrecompileState,
  exitCode: number | null
): PrecompileState {
  const ok = exitCode === 0;
  return {
    ...prev,
    active: false,
    finished: true,
    exitCode,
    phase: ok ? "done" : "error",
    phaseTitle: ok ? prev.phaseTitle === "CACHE UP TO DATE" ? "CACHE UP TO DATE" : "PRECOMPILATION COMPLETE" : `PRECOMPILE FAILED (CODE ${exitCode ?? "?"})`,
    status: ok
      ? prev.summary || "Precompilation complete — ready to launch!"
      : prev.lastError || `Exited with code ${exitCode ?? "?"}. Open log for details.`,
    detail: ok
      ? prev.detail || "Shaders & pipelines ready in cache."
      : prev.detail,
    fraction: ok ? 1 : prev.fraction,
    indeterminate: false,
    pctLabel: ok ? "100%" : "ERR",
    etaSec: null,
  };
}
