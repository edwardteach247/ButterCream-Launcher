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
    pub upscaler_overhead_mb: HashMap<String, f64>,
    pub ray_tracing_delta_mb: RayTracingDelta,
    pub texture_detail_delta_mb: HashMap<String, f64>,
    pub kept_mips_delta_mb: HashMap<String, f64>,
    pub graphics_tier_delta_mb: GraphicsTierDelta,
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
    let model = load_vram_model();
    let pid = preset_id.trim().to_ascii_lowercase();
    if pid == "ingame" {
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
    let upsc_dlss = *model.upscaler_overhead_mb.get("dlss").unwrap_or(&90.0);
    let gpu_gb = gpu_vram_mb as f64 / 1024.0;

    let (base_mb, ref_px, w, h, scale, rt_delta, tex_key, kept_key, tier_extra, is_max) =
        match pid.as_str() {
            "vram4gb" => (
                ss_base,
                ss_ref_px,
                960.0,
                540.0,
                0.333,
                model.ray_tracing_delta_mb.off,
                "3",
                "64",
                0.0,
                false,
            ),
            "gtx1080" => (
                ss_base,
                ss_ref_px,
                1920.0,
                1080.0,
                0.333,
                model.ray_tracing_delta_mb.off,
                "1",
                "512",
                0.0,
                false,
            ),
            "uma" => (
                ss_base,
                ss_ref_px,
                1280.0,
                720.0,
                0.50,
                model.ray_tracing_delta_mb.reduced,
                "1",
                "auto",
                0.0,
                false,
            ),
            "performance" => (
                ss_base,
                ss_ref_px,
                1920.0,
                1080.0,
                0.58,
                model.ray_tracing_delta_mb.off,
                "default",
                "auto",
                0.0,
                false,
            ),
            "ps5pro" => (
                sx_base,
                sx_ref_px,
                3840.0,
                2160.0,
                0.6667,
                model.ray_tracing_delta_mb.default,
                "default",
                "auto",
                0.0,
                false,
            ),
            "ultra" => (
                sx_base,
                sx_ref_px,
                3840.0,
                2160.0,
                0.6667,
                model.ray_tracing_delta_mb.full,
                "default",
                "auto",
                0.0,
                false,
            ),
            "maxfps" => (
                ss_base,
                ss_ref_px,
                1920.0,
                1080.0,
                0.50,
                model.ray_tracing_delta_mb.off,
                "default",
                "auto",
                0.0,
                false,
            ),
            "balanced" => (
                sx_base,
                sx_ref_px,
                2560.0,
                1440.0,
                0.58,
                model.ray_tracing_delta_mb.reduced,
                "default",
                "auto",
                0.0,
                false,
            ),
            "seriess" => (
                ss_base,
                ss_ref_px,
                1920.0,
                1080.0,
                0.6667,
                model.ray_tracing_delta_mb.default,
                "default",
                "auto",
                0.0,
                false,
            ),
            "maxsettings" => (
                sx_base,
                sx_ref_px,
                2560.0,
                1440.0,
                0.6667,
                model.ray_tracing_delta_mb.full,
                "default",
                "auto",
                model.graphics_tier_delta_mb.max_settings_preset_mb,
                true,
            ),
            _ => (
                sx_base,
                sx_ref_px,
                3840.0,
                2160.0,
                0.58,
                model.ray_tracing_delta_mb.default,
                "default",
                "auto",
                0.0,
                false,
            ),
        };

    let px_delta = pixel_cost_mb(model, w, h, scale) - ref_px;
    let tex_delta = *model.texture_detail_delta_mb.get(tex_key).unwrap_or(&0.0);
    let kept_delta = *model.kept_mips_delta_mb.get(kept_key).unwrap_or(&0.0);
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
        (base_mb + px_delta + rt_delta + tex_delta + kept_delta + upsc_dlss + tier_extra + trim_delta)
            .max(1200.0);
    if let Some(&floor_mb) = model.preset_min_game_mb.get(&pid) {
        if game_mb < floor_mb as f64 {
            game_mb = floor_mb as f64;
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
}
