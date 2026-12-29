use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::sync::OnceLock;

const EMBEDDED_VRAM_MODEL_JSON: &str =
    include_str!("../../../../launcher/bin/vram-estimates.json");

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VramThresholds {
    pub safe_ratio: f64,
    pub warn_ratio: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PixelModel {
    pub fixed_frame_overhead_mb: f64,
    pub output_mb_per_mp: f64,
    pub render_mb_per_mp: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RayTracingDelta {
    pub off: f64,
    pub reduced: f64,
    pub default: f64,
    pub full: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GraphicsTierDelta {
    pub max_settings_preset_mb: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SmallGpuAutoTrim {
    pub under95_gb_normal: f64,
    pub under95_gb_max_settings: f64,
    pub under70_gb_normal: f64,
    pub under70_gb_max_settings: f64,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct VramEstimateModel {
    pub calibrated_date: String,
    pub os_reserve_mb: u64,
    pub thresholds: VramThresholds,
    pub preset_min_game_mb: HashMap<String, u64>,
    pub console_base_mb: HashMap<String, f64>,
    pub pixel_model: PixelModel,
    pub upscaler_mode_scales: HashMap<String, f64>,
    pub upscaler_overhead_mb: HashMap<String, f64>,
    pub ray_tracing_delta_mb: RayTracingDelta,
    pub texture_detail_delta_mb: HashMap<String, f64>,
    pub kept_mips_delta_mb: HashMap<String, f64>,
    pub graphics_tier_delta_mb: GraphicsTierDelta,
    #[serde(default)]
    pub frame_gen_delta_mb: HashMap<String, f64>,
    #[serde(default)]
    pub dlss_nr_delta_mb: f64,
    #[serde(default)]
    pub density_per_pct_mb: HashMap<String, f64>,
    pub small_gpu_auto_trim_mb: SmallGpuAutoTrim,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PresetVramEstimate {
    pub preset_id: String,
    pub game_peak_mb: u64,
    pub os_reserve_mb: u64,
    pub total_peak_mb: u64,
    pub gpu_vram_mb: u64,
    pub ratio: f64,
    pub status: String,
    pub calibrated_date: String,
}

pub fn load_vram_model() -> &'static VramEstimateModel {
    static MODEL: OnceLock<VramEstimateModel> = OnceLock::new();
    MODEL.get_or_init(|| {
        serde_json::from_str(EMBEDDED_VRAM_MODEL_JSON)
            .expect("embedded launcher/bin/vram-estimates.json must be valid JSON")
    })
}

fn mp_for_res(w: f64, h: f64) -> f64 {
    (w * h) / 1_000_000.0
}

fn pixel_cost_mb(model: &VramEstimateModel, w: f64, h: f64, scale: f64) -> f64 {
    let out_mp = mp_for_res(w, h);
    let ren_mp = out_mp * scale * scale;
    model.pixel_model.fixed_frame_overhead_mb
        + out_mp * model.pixel_model.output_mb_per_mp
        + ren_mp * model.pixel_model.render_mb_per_mp
}

pub fn estimate_preset_vram(preset_id: &str, gpu_vram_mb: u64) -> PresetVramEstimate {
    estimate_effective_vram(preset_id, &std::collections::BTreeMap::new(), gpu_vram_mb)
}

fn parse_res_pair(raw: &str) -> Option<(f64, f64)> {
    let clean = raw.trim().to_ascii_lowercase();
    let (lw, lh) = clean.split_once('x')?;
    let w = lw.trim().parse::<f64>().ok()?;
    let h = lh.trim().parse::<f64>().ok()?;
    if w >= 320.0 && h >= 240.0 && w <= 16384.0 && h <= 8640.0 {
        Some((w, h))
    } else {
        None
    }
}

fn parse_pct_val(raw: &str) -> Option<f64> {
    let clean = raw.trim().trim_end_matches('%');
    let v = clean.parse::<f64>().ok()?;
    if v.is_finite() && (0.0..=300.0).contains(&v) {
        Some(v)
    } else {
        None
    }
}

/// Computes live effective VRAM estimate for a preset + any active user overrides
/// (mirroring `launcher/bin/vram-estimates.json` so Presets Workbench shows real-time usage as features change).
pub fn estimate_effective_vram(
    preset_id: &str,
    overrides: &std::collections::BTreeMap<String, String>,
    gpu_vram_mb: u64,
) -> PresetVramEstimate {
    let model = load_vram_model();
    let pid = preset_id.trim().to_ascii_lowercase();
    if pid == "ingame" && overrides.is_empty() {
        return PresetVramEstimate {
            preset_id: pid,
            game_peak_mb: 0,
            os_reserve_mb: model.os_reserve_mb,
            total_peak_mb: 0,
            gpu_vram_mb,
            ratio: 0.0,
            status: "unlocked".to_string(),
            calibrated_date: model.calibrated_date.clone(),
        };
    }

    let ss_base = *model.console_base_mb.get("series-s").unwrap_or(&6045.0);
    let sx_base = *model.console_base_mb.get("series-x").unwrap_or(&7284.0);
    let ss_ref_px = pixel_cost_mb(model, 1920.0, 1080.0, 0.6667);
    let sx_ref_px = pixel_cost_mb(model, 3840.0, 2160.0, 0.58);
    let gpu_gb = gpu_vram_mb as f64 / 1024.0;

    let (base_mb, ref_px, mut w, mut h, mut scale, mut rt_delta, mut tex_key, mut kept_key, tier_extra, is_max) =
        match pid.as_str() {
            "vram4gb" => (
                ss_base, ss_ref_px, 960.0, 540.0, 0.333, model.ray_tracing_delta_mb.off, "3".to_string(), "64".to_string(), 0.0, false,
            ),
            "gtx1080" => (
                ss_base, ss_ref_px, 1920.0, 1080.0, 0.333, model.ray_tracing_delta_mb.off, "1".to_string(), "512".to_string(), 0.0, false,
            ),
            "uma" => (
                ss_base, ss_ref_px, 1280.0, 720.0, 0.50, model.ray_tracing_delta_mb.reduced, "1".to_string(), "auto".to_string(), 0.0, false,
            ),
            "performance" => (
                ss_base, ss_ref_px, 1920.0, 1080.0, 0.58, model.ray_tracing_delta_mb.off, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
            "ps5pro" => (
                sx_base, sx_ref_px, 3840.0, 2160.0, 0.6667, model.ray_tracing_delta_mb.default, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
            "ultra" => (
                sx_base, sx_ref_px, 3840.0, 2160.0, 0.6667, model.ray_tracing_delta_mb.full, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
            "maxfps" => (
                ss_base, ss_ref_px, 1920.0, 1080.0, 0.50, model.ray_tracing_delta_mb.off, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
            "balanced" => (
                sx_base, sx_ref_px, 2560.0, 1440.0, 0.58, model.ray_tracing_delta_mb.reduced, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
            "seriess" => (
                ss_base, ss_ref_px, 1920.0, 1080.0, 0.6667, model.ray_tracing_delta_mb.default, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
            "maxsettings" => (
                sx_base, sx_ref_px, 2560.0, 1440.0, 0.6667, model.ray_tracing_delta_mb.full, "default".to_string(), "auto".to_string(), model.graphics_tier_delta_mb.max_settings_preset_mb, true,
            ),
            _ => (
                sx_base, sx_ref_px, 3840.0, 2160.0, 0.58, model.ray_tracing_delta_mb.default, "default".to_string(), "auto".to_string(), 0.0, false,
            ),
        };

    // Apply live user overrides from Presets Workbench
    let get_ov = |keys: &[&str]| -> Option<String> {
        for want in keys {
            for (k, v) in overrides {
                if k.eq_ignore_ascii_case(want) && !v.trim().is_empty() {
                    return Some(v.trim().to_ascii_lowercase());
                }
            }
        }
        None
    };

    if let Some(res) = get_ov(&["resolution", "larp_resolution"]) {
        if let Some((nw, nh)) = parse_res_pair(&res) {
            w = nw;
            h = nh;
        }
    }
    if let Some(um) = get_ov(&["upscaler_mode"]) {
        if let Some(&s) = model.upscaler_mode_scales.get(um.as_str()) {
            scale = s;
        }
    }
    if let Some(sc) = get_ov(&["larp_upscaler_scale"]) {
        if let Ok(sv) = sc.parse::<f64>() {
            if sv.is_finite() && (0.25..=1.0).contains(&sv) {
                scale = sv;
            }
        }
    }
    let mut upsc_mb = *model.upscaler_overhead_mb.get("dlss").unwrap_or(&90.0);
    if let Some(u) = get_ov(&["upscaler"]) {
        if let Some(&val) = model.upscaler_overhead_mb.get(u.as_str()) {
            upsc_mb = val;
        }
    }
    if let Some(rt) = get_ov(&["ray_tracing", "larp_ray_tracing"]) {
        rt_delta = match rt.as_str() {
            "off" | "0" | "false" => model.ray_tracing_delta_mb.off,
            "reduced" => model.ray_tracing_delta_mb.reduced,
            "full" | "ultra" => model.ray_tracing_delta_mb.full,
            _ => model.ray_tracing_delta_mb.default,
        };
    }
    if let Some(td) = get_ov(&["texture_detail", "larp_texture_detail"]) {
        tex_key = td;
    }
    if let Some(km) = get_ov(&["texture_cache", "kept_mips_mb", "larp_kept_mips_mb"]) {
        kept_key = km;
    }

    let mut extra_mb = 0.0;
    if let Some(fg) = get_ov(&["frame_generation", "larp_frame_generation"]) {
        extra_mb += *model.frame_gen_delta_mb.get(fg.as_str()).unwrap_or(&0.0);
    }
    if let Some(nr) = get_ov(&["dlss_nr", "larp_dlss_nr"]) {
        if matches!(nr.as_str(), "on" | "1" | "true") {
            extra_mb += model.dlss_nr_delta_mb;
        }
    }
    if let Some(ref_res) = get_ov(&["reflection_resolution"]) {
        if ref_res == "full" && !matches!(pid.as_str(), "seriess" | "seriesx" | "balanced" | "ps5pro" | "ultra" | "maxsettings") {
            extra_mb += 320.0;
        } else if ref_res == "half" && matches!(pid.as_str(), "seriess" | "seriesx" | "balanced" | "ps5pro" | "ultra" | "maxsettings") {
            extra_mb -= 320.0;
        }
    }
    if let Some(ds) = get_ov(&["draw_scale"]) {
        if let Some(pct) = parse_pct_val(&ds) {
            let base_pct = match pid.as_str() {
                "vram4gb" | "gtx1080" => 20.0,
                "performance" => 70.0,
                "balanced" => 80.0,
                "maxsettings" => 150.0,
                _ => 100.0,
            };
            extra_mb += (pct - base_pct) * *model.density_per_pct_mb.get("drawScale").unwrap_or(&8.0);
        }
    }
    if let Some(cd) = get_ov(&["crowd_density"]) {
        if let Some(pct) = parse_pct_val(&cd) {
            let base_pct = match pid.as_str() {
                "vram4gb" => 0.0,
                "gtx1080" => 25.0,
                "performance" => 50.0,
                "balanced" => 75.0,
                "maxsettings" => 150.0,
                _ => 100.0,
            };
            extra_mb += (pct - base_pct) * *model.density_per_pct_mb.get("crowdDensity").unwrap_or(&3.0);
        }
    }
    if let Some(td) = get_ov(&["traffic_density"]) {
        if let Some(pct) = parse_pct_val(&td) {
            let base_pct = match pid.as_str() {
                "vram4gb" => 0.0,
                "gtx1080" => 25.0,
                "performance" => 50.0,
                "balanced" => 75.0,
                "maxsettings" => 150.0,
                _ => 100.0,
            };
            extra_mb += (pct - base_pct) * *model.density_per_pct_mb.get("trafficDensity").unwrap_or(&4.0);
        }
    }

    let px_delta = pixel_cost_mb(model, w, h, scale) - ref_px;
    let tex_delta = *model.texture_detail_delta_mb.get(tex_key.as_str()).unwrap_or(&0.0);
    let kept_delta = *model.kept_mips_delta_mb.get(kept_key.as_str()).unwrap_or(&0.0);
    let trim_delta = if gpu_vram_mb > 0 && gpu_gb < 7.0 {
        if is_max {
            model.small_gpu_auto_trim_mb.under70_gb_max_settings
        } else {
            model.small_gpu_auto_trim_mb.under70_gb_normal
        }
    } else if gpu_vram_mb > 0 && gpu_gb < 9.5 {
        if is_max {
            model.small_gpu_auto_trim_mb.under95_gb_max_settings
        } else {
            model.small_gpu_auto_trim_mb.under95_gb_normal
        }
    } else {
        0.0
    };

    let mut game_mb =
        (base_mb + px_delta + rt_delta + tex_delta + kept_delta + upsc_mb + tier_extra + trim_delta + extra_mb)
            .max(1200.0);
    if overrides.is_empty() {
        if let Some(&floor_mb) = model.preset_min_game_mb.get(&pid) {
            if game_mb < floor_mb as f64 {
                game_mb = floor_mb as f64;
            }
        }
    }

    let game_peak_mb = game_mb.round() as u64;
    let total_peak_mb = game_peak_mb + model.os_reserve_mb;
    let ratio = if gpu_vram_mb > 0 {
        total_peak_mb as f64 / gpu_vram_mb as f64
    } else {
        0.0
    };
    let status = if gpu_vram_mb == 0 {
        "unknown"
    } else if ratio <= model.thresholds.safe_ratio {
        "ok"
    } else if ratio <= model.thresholds.warn_ratio {
        "warn"
    } else {
        "over"
    };

    PresetVramEstimate {
        preset_id: pid,
        game_peak_mb,
        os_reserve_mb: model.os_reserve_mb,
        total_peak_mb,
        gpu_vram_mb,
        ratio: (ratio * 1000.0).round() / 1000.0,
        status: status.to_string(),
        calibrated_date: model.calibrated_date.clone(),
    }
}

pub fn estimate_all_presets(gpu_vram_mb: u64) -> Vec<PresetVramEstimate> {
    [
        "vram4gb",
        "gtx1080",
        "uma",
        "maxfps",
        "performance",
        "balanced",
        "seriess",
        "seriesx",
        "ps5pro",
        "ultra",
        "maxsettings",
        "ingame",
    ]
    .iter()
    .map(|id| estimate_preset_vram(id, gpu_vram_mb))
    .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn honors_vram4gb_and_gtx1080_floors() {
        let low = estimate_preset_vram("vram4gb", 3072);
        assert!(low.game_peak_mb >= 2200, "got {}", low.game_peak_mb);
        let g1080 = estimate_preset_vram("gtx1080", 8192);
        assert!(g1080.game_peak_mb >= 5013, "got {}", g1080.game_peak_mb);
    }

    #[test]
    fn orders_presets_and_keeps_ingame_unlocked() {
        let maxfps = estimate_preset_vram("maxfps", 12288);
        let sx = estimate_preset_vram("seriesx", 12288);
        let ms = estimate_preset_vram("maxsettings", 12288);
        let ig = estimate_preset_vram("ingame", 12288);
        assert!(maxfps.total_peak_mb < sx.total_peak_mb);
        assert!(sx.total_peak_mb < ms.total_peak_mb);
        assert_eq!(ig.status, "unlocked");
        assert_eq!(ig.total_peak_mb, 0);
    }

    #[test]
    fn live_vram_responds_to_feature_overrides() {
        let base = estimate_preset_vram("balanced", 12288);
        let mut ov = std::collections::BTreeMap::new();
        ov.insert("resolution".to_string(), "3840x2160".to_string());
        ov.insert("frame_generation".to_string(), "4x".to_string());
        ov.insert("texture_cache".to_string(), "2gb".to_string());
        let bumped = estimate_effective_vram("balanced", &ov, 12288);
        assert!(bumped.total_peak_mb > base.total_peak_mb + 1500, "base={} bumped={}", base.total_peak_mb, bumped.total_peak_mb);

        let mut down = std::collections::BTreeMap::new();
        down.insert("texture_detail".to_string(), "3 levels down".to_string());
        down.insert("ray_tracing".to_string(), "off".to_string());
        let lighter = estimate_effective_vram("balanced", &down, 12288);
        assert!(lighter.total_peak_mb + 1500 < base.total_peak_mb, "base={} lighter={}", base.total_peak_mb, lighter.total_peak_mb);
    }
}
