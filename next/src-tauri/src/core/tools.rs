use crate::core::ini::{read_ini_sections, write_ini_updates_atomic};
use crate::core::saves::SAVE_TITLE_ID;
use chrono::Utc;
use serde::Serialize;
use std::collections::BTreeMap;
use std::io::Write;
use std::path::{Path, PathBuf};
use zip::write::SimpleFileOptions;
use zip::ZipWriter;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LhdrFileInfo {
    pub name: String,
    pub path: String,
    pub size_bytes: u64,
    pub width: u32,
    pub height: u32,
    pub game_nits: f32,
    pub peak_nits: f32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LogTailInfo {
    pub name: String,
    pub path: String,
    pub exists: bool,
    pub lines: Vec<String>,
}

pub fn controls_ini_path(root: &Path) -> std::path::PathBuf {
    if let Ok(p) = std::env::var("LARP_CONTROLS_INI") {
        if !p.trim().is_empty() {
            return std::path::PathBuf::from(p);
        }
    }
    root.join("controls.ini")
}

/// Exact Classic defaults matching `launcher/bin/controls-editor.ps1`.
pub fn default_controls() -> BTreeMap<String, String> {
    [
        ("profile", "classic"),
        ("sensitivity", "1.0"),
        ("ads_sensitivity", "1.0"),
        ("walk_scale", "0.4"),
        ("stick_drag_range", "400"),
        ("invert_y", "0"),
        ("wheel_invert", "0"),
        ("vehicle_auto_center", "1"),
        ("keyboard_driving", "1"),
        ("lmb_melee", "0"),
        ("flight_mouse", "0"),
        ("move_up", "W"),
        ("move_down", "S"),
        ("move_left", "A"),
        ("move_right", "D"),
        ("sprint", "SPACE"),
        ("confirm", "ENTER"),
        ("jump", "B"),
        ("reload", "CTRL"),
        ("cancel", "BACKSPACE"),
        ("enter_vehicle", "F, E"),
        ("interact", "none"),
        ("weapon_wheel", "TAB"),
        ("cover", "Q, MOUSE3"),
        ("crouch", "SHIFT"),
        ("look_behind", "C"),
        ("focus", "CAPSLOCK"),
        ("view", "V, M"),
        ("menu", "ESC"),
        ("pause", "P"),
        ("map", "none"),
        ("right_stick_mouse", "ALT"),
        ("handbrake", "SPACE"),
        ("aim_key", "Z"),
        ("shoot_key", "X"),
        ("dpad_up", "UP, T"),
        ("dpad_down", "DOWN"),
        ("dpad_left", "LEFT"),
        ("dpad_right", "RIGHT"),
        ("horn", "G"),
        ("radio_wheel", "Q"),
        ("headlights", "H"),
        ("walk", "G"),
        ("left_stick_drag", "MOUSE4"),
        ("right_stick_drag", "R, MOUSE5"),
        ("flight_throttle_up", "NUMADD"),
        ("flight_throttle_down", "NUMSUBTRACT"),
        ("flight_yaw_left", "Q, NUM7"),
        ("flight_yaw_right", "E, NUM9"),
        ("flight_pitch_down", "W, NUM8"),
        ("flight_pitch_up", "S, NUM5"),
        ("flight_roll_left", "A, NUM4"),
        ("flight_roll_right", "D, NUM6"),
        ("flight_fire", "SPACE, NUM0"),
        ("flight_gear", "G"),
    ]
    .iter()
    .map(|(k, v)| ((*k).to_string(), (*v).to_string()))
    .collect()
}

/// Modern override patch matching `controls-editor.ps1::$ControlsModernDefaults`.
pub fn modern_controls_patch() -> BTreeMap<String, String> {
    [
        ("profile", "modern"),
        ("sprint", "SHIFT"),
        ("jump", "SPACE"),
        ("crouch", "CTRL"),
        ("reload", "R"),
        ("enter_vehicle", "F"),
        ("interact", "E"),
        ("cover", "Q, MOUSE3"),
        ("weapon_wheel", "TAB"),
        ("handbrake", "SPACE"),
    ]
    .iter()
    .map(|(k, v)| ((*k).to_string(), (*v).to_string()))
    .collect()
}

pub fn read_controls(root: &Path) -> Result<BTreeMap<String, String>, String> {
    let mut vals = default_controls();
    let sections = read_ini_sections(&controls_ini_path(root))?;
    if let Some(flat) = sections.get("") {
        for (k, v) in flat {
            vals.insert(k.clone(), v.clone());
        }
    }
    Ok(vals)
}

pub fn save_controls(root: &Path, updates: BTreeMap<String, String>) -> Result<(), String> {
    // Enforce F11 reservation (profiling/HDR capture only).
    for key in ["menu_key", "panel_key"] {
        if let Some(val) = updates.get(key) {
            if val.trim().eq_ignore_ascii_case("f11") {
                return Err("F11 is reserved for screenshots & HDR (.lhdr) captures.".to_string());
            }
        }
    }
    write_ini_updates_atomic(&controls_ini_path(root), "", &updates)
}

pub fn read_log_tail(root: &Path, file_name: &str, max_lines: usize) -> LogTailInfo {
    let safe_leaf = match file_name {
        "play.log" | "precompile-last.log" => file_name,
        _ => "play.log",
    };
    let path = root.join("logs").join(safe_leaf);
    if !path.is_file() {
        return LogTailInfo {
            name: safe_leaf.to_string(),
            path: path.to_string_lossy().to_string(),
            exists: false,
            lines: Vec::new(),
        };
    }
    let text = std::fs::read_to_string(&path).unwrap_or_default();
    let all: Vec<&str> = text.lines().collect();
    let start = all.len().saturating_sub(max_lines);
    LogTailInfo {
        name: safe_leaf.to_string(),
        path: path.to_string_lossy().to_string(),
        exists: true,
        lines: all[start..].iter().map(|s| redact_privacy(s)).collect(),
    }
}

pub fn redact_privacy(text: &str) -> String {
    let mut out = text.to_string();
    if let Ok(prof) = std::env::var("USERPROFILE") {
        if !prof.is_empty() {
            out = out.replace(&prof, "C:\\Users\\<USER>");
            out = out.replace(&prof.replace('\\', "/"), "C:/Users/<USER>");
        }
    }
    if let Ok(user) = std::env::var("USERNAME") {
        if user.len() >= 3 {
            out = out.replace(&format!("\\Users\\{user}\\"), "\\Users\\<USER>\\");
            out = out.replace(&format!("/Users/{user}/"), "/Users/<USER>/");
        }
    }
    if let Ok(host) = std::env::var("COMPUTERNAME") {
        if host.len() >= 3 {
            out = out.replace(&host, "<HOST>");
        }
    }
    let mut cleaned_lines = Vec::new();
    for line in out.lines() {
        let low = line.to_ascii_lowercase();
        if low.contains("larp_owned")
            || low.contains("store_id")
            || low.contains("product_id")
            || low.contains("entitlement")
            || low.contains("api_key=")
            || low.contains("authorization:")
            || low.contains("bearer ")
        {
            if let Some((k, _)) = line.split_once('=') {
                cleaned_lines.push(format!("{k}=[REDACTED]"));
            } else if let Some((k, _)) = line.split_once(':') {
                cleaned_lines.push(format!("{k}: [REDACTED]"));
            } else {
                cleaned_lines.push("[REDACTED]".to_string());
            }
        } else {
            cleaned_lines.push(line.to_string());
        }
    }
    cleaned_lines.join("\n")
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BenchRunSummary {
    pub id: String,
    pub label: String,
    pub source: String, // "frametimes_csv" | "log"
    pub modified_local: String,
    pub frames: u32,
    pub duration_s: f64,
    pub avg_fps: f64,
    pub low1_fps: f64,
    pub low01_fps: f64,
    pub med_ms: f64,
    pub p99_ms: f64,
    pub peak_vram_mb: Option<f64>,
    pub cpu_prep_ms: Option<f64>,
}

fn parse_frametimes_csv(path: &Path, min_draws: u32) -> Option<BenchRunSummary> {
    let text = std::fs::read_to_string(path).ok()?;
    let mut lines = text.lines();
    let header = lines.next()?;
    let cols: Vec<String> = header.split(',').map(|s| s.trim().to_ascii_lowercase()).collect();
    let idx_ms = cols
        .iter()
        .position(|h| matches!(h.as_str(), "frame_ms" | "ms" | "frametime_ms" | "dt_ms"))?;
    let idx_draws = cols
        .iter()
        .position(|h| matches!(h.as_str(), "draws" | "draw_count"));
    let idx_ts = cols
        .iter()
        .position(|h| matches!(h.as_str(), "t_ms" | "time_ms" | "elapsed_ms"));
    let idx_vram = cols
        .iter()
        .position(|h| matches!(h.as_str(), "vram_mb" | "peak_vram_mb" | "gpu_mem_mb"));
    let idx_cpu = cols
        .iter()
        .position(|h| matches!(h.as_str(), "cpu_ms" | "cpu_prep_ms" | "prep_ms"));

    let mut vals: Vec<f64> = Vec::new();
    let mut first_t: Option<f64> = None;
    let mut last_t: Option<f64> = None;
    let mut peak_vram: Option<f64> = None;
    let mut cpu_vals: Vec<f64> = Vec::new();

    for ln in lines {
        if ln.trim().is_empty() {
            continue;
        }
        let parts: Vec<&str> = ln.split(',').collect();
        if parts.len() <= idx_ms {
            continue;
        }
        if let Some(id_d) = idx_draws {
            if let Some(s) = parts.get(id_d) {
                if let Ok(dv) = s.trim().parse::<u32>() {
                    if dv < min_draws {
                        continue;
                    }
                }
            }
        }
        if let Ok(fv) = parts[idx_ms].trim().parse::<f64>() {
            if fv.is_finite() && fv > 0.1 && fv < 60_000.0 {
                vals.push(fv);
                if let Some(id_t) = idx_ts {
                    if let Some(tv) = parts.get(id_t).and_then(|s| s.trim().parse::<f64>().ok()) {
                        if first_t.is_none() {
                            first_t = Some(tv);
                        }
                        last_t = Some(tv);
                    }
                }
                if let Some(id_v) = idx_vram {
                    if let Some(vv) = parts.get(id_v).and_then(|s| s.trim().parse::<f64>().ok()) {
                        if vv.is_finite() && vv > 0.0 {
                            peak_vram = Some(peak_vram.map_or(vv, |cur| cur.max(vv)));
                        }
                    }
                }
                if let Some(id_c) = idx_cpu {
                    if let Some(cv) = parts.get(id_c).and_then(|s| s.trim().parse::<f64>().ok()) {
                        if cv.is_finite() && cv > 0.0 {
                            cpu_vals.push(cv);
                        }
                    }
                }
            }
        }
    }
    if vals.len() < 10 {
        return None;
    }
    vals.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let n = vals.len();
    let sum_ms: f64 = vals.iter().sum();
    let avg_fps = if sum_ms > 0.0 {
        ((1000.0 * n as f64) / sum_ms * 10.0).round() / 10.0
    } else {
        0.0
    };
    let med = vals[n / 2];
    let p99 = vals[((n as f64 * 0.99) as usize).min(n - 1)];
    let cnt1 = ((n as f64 * 0.01).ceil() as usize).max(1);
    let sum1: f64 = vals[n - cnt1..].iter().sum();
    let low1_fps = if sum1 > 0.0 {
        ((1000.0 * cnt1 as f64) / sum1 * 10.0).round() / 10.0
    } else {
        0.0
    };
    let cnt01 = ((n as f64 * 0.001).ceil() as usize).max(1);
    let sum01: f64 = vals[n - cnt01..].iter().sum();
    let low01_fps = if sum01 > 0.0 {
        ((1000.0 * cnt01 as f64) / sum01 * 10.0).round() / 10.0
    } else {
        0.0
    };
    let duration_s = match (first_t, last_t) {
        (Some(ft), Some(lt)) if lt > ft => ((lt - ft) / 100.0).round() / 10.0,
        _ => (sum_ms / 100.0).round() / 10.0,
    };
    let cpu_prep_ms = if !cpu_vals.is_empty() {
        let s: f64 = cpu_vals.iter().sum();
        Some((s / cpu_vals.len() as f64 * 10.0).round() / 10.0)
    } else {
        None
    };

    let file_name = path
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "run".to_string());
    let label = file_name
        .strip_suffix("-frametimes")
        .unwrap_or(&file_name)
        .to_string();
    let modified_local = path
        .metadata()
        .and_then(|m| m.modified())
        .map(|t| {
            let dt: chrono::DateTime<chrono::Local> = t.into();
            dt.format("%Y-%m-%d %H:%M").to_string()
        })
        .unwrap_or_default();

    Some(BenchRunSummary {
        id: path.to_string_lossy().to_string(),
        label,
        source: "frametimes_csv".to_string(),
        modified_local,
        frames: n as u32,
        duration_s,
        avg_fps,
        low1_fps,
        low01_fps,
        med_ms: (med * 100.0).round() / 100.0,
        p99_ms: (p99 * 100.0).round() / 100.0,
        peak_vram_mb: peak_vram.map(|v| (v * 10.0).round() / 10.0),
        cpu_prep_ms,
    })
}

/// Scans `<root>\logs\` for real recorded `*-frametimes.csv` files (matching `bench-share.ps1`),
/// newest first. Returns empty vec if no real bench data exists (zero fabricated numbers!).
pub fn list_bench_runs(root: &Path) -> Vec<BenchRunSummary> {
    let logs_dir = root.join("logs");
    let mut entries: Vec<(std::time::SystemTime, PathBuf)> = Vec::new();
    if let Ok(rd) = std::fs::read_dir(&logs_dir) {
        for e in rd.flatten() {
            let p = e.path();
            if !p.is_file() {
                continue;
            }
            let nl = e.file_name().to_string_lossy().to_ascii_lowercase();
            if nl.ends_with(".csv") && (nl.contains("frametime") || nl.contains("bench")) {
                let mt = p
                    .metadata()
                    .and_then(|m| m.modified())
                    .unwrap_or(std::time::SystemTime::UNIX_EPOCH);
                entries.push((mt, p));
            }
        }
    }
    entries.sort_by(|a, b| b.0.cmp(&a.0));
    entries
        .into_iter()
        .take(25)
        .filter_map(|(_, p)| parse_frametimes_csv(&p, 100))
        .collect()
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FeedbackPackResult {
    pub zip_path: String,
    pub issue_url: String,
    pub markdown_body: String,
}

fn percent_encode_query(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

fn truncate_utf8_bytes(s: &str, max_bytes: usize) -> &str {
    if s.len() <= max_bytes {
        return s;
    }
    let mut end = max_bytes;
    while end > 0 && !s.is_char_boundary(end) {
        end -= 1;
    }
    &s[..end]
}

fn format_explorer_select_arg(path: &Path) -> String {
    let resolved = std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    let s = resolved.to_string_lossy().to_string();
    let clean = s.strip_prefix("\\\\?\\").unwrap_or(&s).replace('/', "\\");
    format!("/select,\"{clean}\"")
}

fn open_explorer_select(path: &Path) {
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        // CRITICAL: use raw_arg so Rust does NOT wrap `/select,<path with spaces>` in outer quotes
        // (which makes explorer.exe silently fall back to opening Documents!).
        let _ = std::process::Command::new("explorer.exe")
            .raw_arg(format_explorer_select_arg(path))
            .spawn();
    }
    #[cfg(not(windows))]
    {
        if let Some(parent) = path.parent() {
            let _ = std::process::Command::new("xdg-open").arg(parent).spawn();
        }
    }
}

/// Unified friction-free Feedback / Bug Report pack:
/// packs privacy-redacted logs + diagnostics zip, highlights it in Explorer,
/// and builds a pre-filled GitHub Issue URL with auto-pasted diagnostics.
pub fn pack_feedback_and_build_issue(
    root: &Path,
    user_message: &str,
    hw_json: &str,
    summary_markdown: &str,
) -> Result<FeedbackPackResult, String> {
    let out_dir = root.join("tmp");
    std::fs::create_dir_all(&out_dir).map_err(|e| e.to_string())?;
    let stamp = Utc::now().format("%Y%m%d-%H%M%S");
    let zip_name = format!("buttercream-feedback-{stamp}.zip");
    let zip_path = out_dir.join(&zip_name);
    let f = std::fs::File::create(&zip_path).map_err(|e| e.to_string())?;
    let mut zw = ZipWriter::new(f);
    let opts = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);

    zw.start_file("hardware.json", opts).map_err(|e| e.to_string())?;
    zw.write_all(redact_privacy(hw_json).as_bytes())
        .map_err(|e| e.to_string())?;

    for (zname, p) in [
        ("play.log", root.join("logs").join("play.log")),
        ("precompile-last.log", root.join("logs").join("precompile-last.log")),
        ("settings.ini", root.join("data").join(SAVE_TITLE_ID).join("settings.ini")),
        ("menu_style.ini", root.join("data").join(SAVE_TITLE_ID).join("menu_style.ini")),
        ("launcher-next-config.json", root.join("launcher-next-config.json")),
    ] {
        if p.is_file() {
            if let Ok(raw) = std::fs::read_to_string(&p) {
                let slice = if raw.len() > 2_000_000 {
                    &raw[raw.len() - 2_000_000..]
                } else {
                    raw.as_str()
                };
                zw.start_file(zname, opts).map_err(|e| e.to_string())?;
                zw.write_all(redact_privacy(slice).as_bytes())
                    .map_err(|e| e.to_string())?;
            }
        }
    }
    zw.finish().map_err(|e| e.to_string())?;

    let clean_msg = redact_privacy(user_message.trim());
    let first_line = clean_msg
        .lines()
        .map(|l| l.trim())
        .find(|l| !l.is_empty())
        .unwrap_or("User Feedback");
    let title = format!("Feedback: {}", truncate_utf8_bytes(first_line, 90));
    let clean_summary = redact_privacy(summary_markdown.trim());

    let markdown_body = format!(
        "### What I wanted to share / report\n{}\n\n### Diagnostics (auto-filled, privacy-scrubbed)\n{}\n\n### Logs\n> Please **drag and drop** `{zip_name}` (opened & selected in Explorer) into this comment before submitting.\n",
        if clean_msg.is_empty() { "(Describe what happened or what you'd like to share)" } else { &clean_msg },
        clean_summary
    );

    let safe_body = truncate_utf8_bytes(&markdown_body, 3800);
    let issue_url = format!(
        "https://github.com/edwardteach247/ButterCream/issues/new?title={}&body={}",
        percent_encode_query(&title),
        percent_encode_query(safe_body)
    );

    open_explorer_select(&zip_path);

    Ok(FeedbackPackResult {
        zip_path: zip_path.to_string_lossy().to_string(),
        issue_url,
        markdown_body,
    })
}

/// Lightweight privacy-scrubbed bug-report zip (NO deep diagnostic traces / DMPs).
pub fn create_lightweight_bug_report(root: &Path, hw_json: &str) -> Result<String, String> {
    let out_dir = root.join("tmp");
    std::fs::create_dir_all(&out_dir).map_err(|e| e.to_string())?;
    let stamp = Utc::now().format("%Y%m%d-%H%M%S");
    let zip_path = out_dir.join(format!("buttercream-bugreport-{stamp}.zip"));
    let f = std::fs::File::create(&zip_path).map_err(|e| e.to_string())?;
    let mut zw = ZipWriter::new(f);
    let opts = SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);

    zw.start_file("hardware.json", opts).map_err(|e| e.to_string())?;
    zw.write_all(redact_privacy(hw_json).as_bytes()).map_err(|e| e.to_string())?;

    for (zip_name, p) in [
        ("play.log", root.join("logs").join("play.log")),
        ("precompile-last.log", root.join("logs").join("precompile-last.log")),
        (
            "settings.ini",
            root.join("data").join(SAVE_TITLE_ID).join("settings.ini"),
        ),
        (
            "menu_style.ini",
            root.join("data").join(SAVE_TITLE_ID).join("menu_style.ini"),
        ),
    ] {
        if p.is_file() {
            if let Ok(raw) = std::fs::read_to_string(&p) {
                // Keep log sizes lean (< 2 MB tail)
                let slice = if raw.len() > 2_000_000 {
                    &raw[raw.len() - 2_000_000..]
                } else {
                    raw.as_str()
                };
                zw.start_file(zip_name, opts).map_err(|e| e.to_string())?;
                zw.write_all(redact_privacy(slice).as_bytes())
                    .map_err(|e| e.to_string())?;
            }
        }
    }
    zw.finish().map_err(|e| e.to_string())?;
    Ok(zip_path.to_string_lossy().to_string())
}

pub fn list_lhdr_files(root: &Path) -> Vec<LhdrFileInfo> {
    use std::io::Read;
    let dir = root.join("hdrcalibration");
    let mut out = Vec::new();
    if let Ok(rd) = std::fs::read_dir(&dir) {
        for e in rd.flatten() {
            let p = e.path();
            if p.is_file()
                && p.extension()
                    .map(|x| x.eq_ignore_ascii_case("lhdr"))
                    .unwrap_or(false)
            {
                let mut width = 0u32;
                let mut height = 0u32;
                let mut game_nits = 203.0f32;
                let mut peak_nits = 1000.0f32;
                if let Ok(mut f) = std::fs::File::open(&p) {
                    let mut hdr = [0u8; 24];
                    if f.read_exact(&mut hdr).is_ok() && &hdr[0..4] == b"LHDR" {
                        width = u32::from_le_bytes([hdr[8], hdr[9], hdr[10], hdr[11]]);
                        height = u32::from_le_bytes([hdr[12], hdr[13], hdr[14], hdr[15]]);
                        game_nits = f32::from_le_bytes([hdr[16], hdr[17], hdr[18], hdr[19]]);
                        peak_nits = f32::from_le_bytes([hdr[20], hdr[21], hdr[22], hdr[23]]);
                    }
                }
                out.push(LhdrFileInfo {
                    name: e.file_name().to_string_lossy().to_string(),
                    path: p.to_string_lossy().to_string(),
                    size_bytes: p.metadata().map(|m| m.len()).unwrap_or(0),
                    width,
                    height,
                    game_nits,
                    peak_nits,
                });
            }
        }
    }
    out.sort_by(|a, b| b.name.cmp(&a.name));
    out
}

/// Exact keys written by `launcher/bin/hdrshots.ps1` (`hdr`, `hdr_tonemap`, `hdr_max_nits`, `hdr_paper_white`).
pub fn save_hdr_settings(
    root: &Path,
    tonemap: &str,
    max_nits: u32,
    paper_white_nits: u32,
) -> Result<(), String> {
    let mut upd = BTreeMap::new();
    upd.insert("hdr".to_string(), "on".to_string());
    upd.insert("hdr_tonemap".to_string(), tonemap.trim().to_ascii_lowercase());
    upd.insert("hdr_max_nits".to_string(), max_nits.clamp(200, 4000).to_string());
    upd.insert(
        "hdr_paper_white".to_string(),
        paper_white_nits.clamp(80, 500).to_string(),
    );
    write_ini_updates_atomic(
        &root.join("data").join(SAVE_TITLE_ID).join("settings.ini"),
        "picture",
        &upd,
    )
}

#[cfg(windows)]
fn run_secedit_hugepages(grant: bool) -> Result<String, String> {
    let sid_out = std::process::Command::new("whoami")
        .args(["/user", "/fo", "csv", "/nh"])
        .output()
        .map_err(|e| e.to_string())?;
    let sid_text = String::from_utf8_lossy(&sid_out.stdout);
    let sid = sid_text
        .split('"')
        .find(|s| s.starts_with("S-1-"))
        .ok_or_else(|| "Could not resolve current Windows user SID.".to_string())?
        .to_string();

    let tmp_dir = std::env::temp_dir().join(format!("bc-hp-{}", std::process::id()));
    let _ = std::fs::create_dir_all(&tmp_dir);
    let exp_cfg = tmp_dir.join("exp.inf");
    let app_cfg = tmp_dir.join("apply.inf");
    let sdb = tmp_dir.join("secpol.sdb");

    let rc = std::process::Command::new("secedit.exe")
        .args(["/export", "/areas", "USER_RIGHTS", "/cfg"])
        .arg(&exp_cfg)
        .status()
        .map_err(|e| e.to_string())?;
    if !rc.success() {
        let _ = std::fs::remove_dir_all(&tmp_dir);
        return Err(format!("secedit /export failed ({rc})"));
    }

    let raw = std::fs::read(&exp_cfg).unwrap_or_default();
    let utf16: Vec<u16> = raw
        .chunks_exact(2)
        .map(|c| u16::from_le_bytes([c[0], c[1]]))
        .collect();
    let content = String::from_utf16_lossy(&utf16);
    let mut members: Vec<String> = Vec::new();
    for line in content.lines() {
        if let Some((_, rhs)) = line.split_once('=') {
            if line.trim_start().starts_with("SeLockMemoryPrivilege") {
                for tok in rhs.split(',').map(|s| s.trim()).filter(|s| !s.is_empty()) {
                    if !tok.eq_ignore_ascii_case(&format!("*{sid}")) {
                        members.push(tok.to_string());
                    }
                }
            }
        }
    }
    if grant {
        members.push(format!("*{sid}"));
    }
    let inf = format!(
        "[Unicode]\r\nUnicode=yes\r\n[Version]\r\nsignature=\"$CHICAGO$\"\r\nRevision=1\r\n[Privilege Rights]\r\nSeLockMemoryPrivilege = {}\r\n",
        members.join(",")
    );
    let mut bytes_u16 = vec![0xFFu8, 0xFEu8];
    for u in inf.encode_utf16() {
        bytes_u16.extend_from_slice(&u.to_le_bytes());
    }
    std::fs::write(&app_cfg, bytes_u16).map_err(|e| e.to_string())?;
    let cfg_rc = std::process::Command::new("secedit.exe")
        .args(["/configure", "/db"])
        .arg(&sdb)
        .arg("/cfg")
        .arg(&app_cfg)
        .args(["/areas", "USER_RIGHTS", "/quiet"])
        .status()
        .map_err(|e| e.to_string())?;
    let _ = std::fs::remove_dir_all(&tmp_dir);
    if !cfg_rc.success() {
        return Err(format!("secedit /configure failed ({cfg_rc})"));
    }
    Ok(if grant {
        "Granted SeLockMemoryPrivilege (sign out/reboot to apply).".to_string()
    } else {
        "Revoked SeLockMemoryPrivilege (sign out/reboot to apply).".to_string()
    })
}

#[cfg(windows)]
fn run_nv_heap(mb: Option<u32>) -> Result<String, String> {
    let exe = std::env::current_exe().map_err(|e| e.to_string())?;
    let root = exe.parent().unwrap_or_else(|| Path::new("."));
    let game_exe = crate::core::downloader::installed_game_exe(root)
        .ok_or_else(|| "No ButterCream.exe / larp.exe installed in bin\\.".to_string())?;
    let mut cmd = std::process::Command::new(&game_exe);
    cmd.env("LARP_CACHE_DIR", root.join("cache"));
    match mb {
        Some(val) => {
            cmd.args(["nv-profile", "--mb", &val.to_string(), "--isolate-dxcache", "--dxcache-mb", "unlimited"]);
        }
        None => {
            cmd.args(["nv-profile", "--remove"]);
        }
    }
    let st = cmd.status().map_err(|e| e.to_string())?;
    if !st.success() {
        return Err(format!("nv-profile exited with code {st}"));
    }
    Ok(match mb {
        Some(val) => format!("Updated NVIDIA Shader Heap (0x001ABC0F) to {val} MiB + isolated DXCache."),
        None => "Removed ButterCream NVIDIA profile.".to_string(),
    })
}

/// Closed typed enum for self-elevated `--admin-task <op>` (zero PowerShell, zero arbitrary shell!).
#[cfg(windows)]
pub fn run_admin_task(op: &str) -> Result<String, String> {
    use winreg::enums::HKEY_LOCAL_MACHINE;
    use winreg::RegKey;
    let hklm = RegKey::predef(HKEY_LOCAL_MACHINE);
    match op {
        "devmode-on" => {
            let (k, _) = hklm
                .create_subkey("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\AppModelUnlock")
                .map_err(|e| e.to_string())?;
            k.set_value("AllowDevelopmentWithoutDevLicense", &1u32)
                .map_err(|e| e.to_string())?;
            Ok("Enabled Windows Developer Mode.".to_string())
        }
        "devmode-off" => {
            let (k, _) = hklm
                .create_subkey("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\AppModelUnlock")
                .map_err(|e| e.to_string())?;
            k.set_value("AllowDevelopmentWithoutDevLicense", &0u32)
                .map_err(|e| e.to_string())?;
            Ok("Disabled Windows Developer Mode.".to_string())
        }
        "tdr-raise" => {
            let (k, _) = hklm
                .create_subkey("SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers")
                .map_err(|e| e.to_string())?;
            k.set_value("TdrDelay", &10u32).map_err(|e| e.to_string())?;
            k.set_value("TdrDdiDelay", &10u32).map_err(|e| e.to_string())?;
            Ok("Set TdrDelay/TdrDdiDelay to 10s (reboot to apply).".to_string())
        }
        "tdr-reset" => {
            if let Ok(k) = hklm.open_subkey_with_flags(
                "SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers",
                winreg::enums::KEY_SET_VALUE,
            ) {
                let _ = k.delete_value("TdrDelay");
                let _ = k.delete_value("TdrDdiDelay");
            }
            Ok("Reset TDR delays to Windows defaults (reboot to apply).".to_string())
        }
        "hags-on" => {
            let (k, _) = hklm
                .create_subkey("SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers")
                .map_err(|e| e.to_string())?;
            k.set_value("HwSchMode", &2u32).map_err(|e| e.to_string())?;
            Ok("Enabled Hardware GPU Scheduling (HAGS) — reboot to apply.".to_string())
        }
        "hags-off" => {
            let (k, _) = hklm
                .create_subkey("SYSTEM\\CurrentControlSet\\Control\\GraphicsDrivers")
                .map_err(|e| e.to_string())?;
            k.set_value("HwSchMode", &1u32).map_err(|e| e.to_string())?;
            Ok("Disabled Hardware GPU Scheduling (HAGS) — reboot to apply.".to_string())
        }
        "pagefile-managed" => {
            let sys_drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".to_string());
            let (k, _) = hklm
                .create_subkey("SYSTEM\\CurrentControlSet\\Control\\Session Manager\\Memory Management")
                .map_err(|e| e.to_string())?;
            k.set_value("PagingFiles", &vec![format!("{sys_drive}\\pagefile.sys 0 0")])
                .map_err(|e| e.to_string())?;
            Ok("Set Pagefile to System Managed (reboot to apply).".to_string())
        }
        "hugepages-grant" => run_secedit_hugepages(true),
        "hugepages-revoke" => run_secedit_hugepages(false),
        "nv-heap-512" => run_nv_heap(Some(512)),
        "nv-heap-1024" => run_nv_heap(Some(1024)),
        "nv-heap-2048" => run_nv_heap(Some(2048)),
        "nv-heap-remove" => run_nv_heap(None),
        "restore-defaults" => {
            let _ = run_admin_task("devmode-off");
            let _ = run_admin_task("tdr-reset");
            let _ = run_secedit_hugepages(false);
            let _ = run_nv_heap(None);
            Ok("Restored Dev Mode, TDR, Huge Pages, and ButterCream NVIDIA profile to defaults (reboot to apply).".to_string())
        }
        other => Err(format!("Unknown admin task: {other}")),
    }
}

#[cfg(not(windows))]
pub fn run_admin_task(_op: &str) -> Result<String, String> {
    Err("Windows registry admin tasks are not applicable on Linux.".to_string())
}

pub fn trigger_self_elevated_admin_task(op: &str) -> Result<String, String> {
    const ALLOWED: &[&str] = &[
        "devmode-on",
        "devmode-off",
        "tdr-raise",
        "tdr-reset",
        "hags-on",
        "hags-off",
        "pagefile-managed",
        "hugepages-grant",
        "hugepages-revoke",
        "nv-heap-512",
        "nv-heap-1024",
        "nv-heap-2048",
        "nv-heap-remove",
        "restore-defaults",
    ];
    if !ALLOWED.contains(&op) {
        return Err(format!("Admin op '{op}' is not allowlisted."));
    }
    #[cfg(windows)]
    {
        use windows::core::PCWSTR;
        use windows::Win32::UI::Shell::ShellExecuteW;
        use windows::Win32::UI::WindowsAndMessaging::SW_HIDE;
        let exe = std::env::current_exe().map_err(|e| e.to_string())?;
        let verb: Vec<u16> = "runas\0".encode_utf16().collect();
        let file: Vec<u16> = exe.to_string_lossy().encode_utf16().chain(std::iter::once(0)).collect();
        let params: Vec<u16> = format!("--admin-task {op}")
            .encode_utf16()
            .chain(std::iter::once(0))
            .collect();
        let res = unsafe {
            ShellExecuteW(
                None,
                PCWSTR(verb.as_ptr()),
                PCWSTR(file.as_ptr()),
                PCWSTR(params.as_ptr()),
                PCWSTR::null(),
                SW_HIDE,
            )
        };
        if (res.0 as isize) <= 32 {
            return Err("Administrator prompt cancelled or failed.".to_string());
        }
        Ok(format!("Requested elevated task '{op}'."))
    }
    #[cfg(not(windows))]
    {
        Err("Elevated Windows tasks are not available on Linux.".to_string())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn enforces_f11_ban_on_hotkeys() {
        let tmp = std::env::temp_dir().join(format!("bc-ctrl-test-{}", std::process::id()));
        let mut upd = BTreeMap::new();
        upd.insert("menu_key".to_string(), "F11".to_string());
        assert!(save_controls(&tmp, upd).is_err());
        let mut ok_upd = modern_controls_patch();
        ok_upd.insert("menu_key".to_string(), "F10".to_string());
        save_controls(&tmp, ok_upd).unwrap();
        let read = read_controls(&tmp).unwrap();
        assert_eq!(read["profile"], "modern");
        assert_eq!(read["sprint"], "SHIFT");
        assert_eq!(read["reload"], "R");
        assert_eq!(read["menu_key"], "F10");
        assert_eq!(read["sensitivity"], "1.0");
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn hdr_writes_exact_hdr_max_nits_key() {
        let tmp = std::env::temp_dir().join(format!("bc-hdr-test-{}", std::process::id()));
        save_hdr_settings(&tmp, "renodrt", 1200, 203).unwrap();
        let secs = read_ini_sections(&tmp.join("data").join(SAVE_TITLE_ID).join("settings.ini")).unwrap();
        assert_eq!(secs["picture"]["hdr"], "on");
        assert_eq!(secs["picture"]["hdr_tonemap"], "renodrt");
        assert_eq!(secs["picture"]["hdr_max_nits"], "1200");
        assert_eq!(secs["picture"]["hdr_paper_white"], "203");
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn parses_real_frametimes_csv_without_fabricating_data() {
        let tmp = std::env::temp_dir().join(format!("bc-bench-test-{}", std::process::id()));
        let logs = tmp.join("logs");
        let _ = std::fs::remove_dir_all(&tmp);
        std::fs::create_dir_all(&logs).unwrap();
        assert!(list_bench_runs(&tmp).is_empty());

        let mut csv = String::from("t_ms,frame_ms,draws,vram_mb,cpu_ms\n");
        for i in 0..100 {
            let ms = if i == 99 { 40.0 } else { 16.0 };
            csv.push_str(&format!("{},{},500,8200,9.5\n", i * 16, ms));
        }
        std::fs::write(logs.join("buttercream-seriesx-frametimes.csv"), csv).unwrap();
        let runs = list_bench_runs(&tmp);
        assert_eq!(runs.len(), 1);
        assert_eq!(runs[0].label, "buttercream-seriesx");
        assert_eq!(runs[0].frames, 100);
        assert!(runs[0].avg_fps > 60.0 && runs[0].avg_fps < 63.0);
        assert_eq!(runs[0].peak_vram_mb, Some(8200.0));
        assert_eq!(runs[0].cpu_prep_ms, Some(9.5));
        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn explorer_select_arg_keeps_unquoted_switch_and_strips_verbatim_prefix() {
        let p = Path::new(r"\\?\C:\Games\Butter Cream\tmp\buttercream-feedback-1.zip");
        let arg = format_explorer_select_arg(p);
        assert_eq!(
            arg,
            r#"/select,"C:\Games\Butter Cream\tmp\buttercream-feedback-1.zip""#
        );
    }
}
