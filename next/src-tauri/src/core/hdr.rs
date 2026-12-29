use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use serde::{Deserialize, Serialize};
use std::path::Path;

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HdrRenderParams {
    pub path: Option<String>,
    pub tonemapper: u8, // 0=Game, 1=RenoDRT, 2=ACES, 3=DICE, 4=Reinhard
    pub peak_nits: f32,
    pub paper_white_nits: f32,
    pub exposure: f32,
    pub highlights: f32,
    pub shadows: f32,
    pub contrast: f32,
    pub saturation: f32,
    pub blowout: f32,
    pub hue_correction: f32,
    pub grade_strength: f32,
    pub out_width: u32,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HdrPreviewOutput {
    pub width: u32,
    pub height: u32,
    pub source_label: String,
    pub source_peak_nits: f32,
    pub source_game_nits: f32,
    pub bmp_data_url: String,
}

struct HdrFrame {
    width: usize,
    height: usize,
    game_nits: f32,
    peak_nits: f32,
    ungraded: Vec<f32>,
    graded: Vec<f32>,
}

fn f16_to_f32(h: u16) -> f32 {
    let sign = if (h & 0x8000) != 0 { -1.0f32 } else { 1.0f32 };
    let exp = ((h >> 10) & 0x1F) as i32;
    let mant = (h & 0x3FF) as f32;
    let val = if exp == 0 {
        (mant / 1024.0) / 16384.0
    } else if exp == 31 {
        65504.0
    } else {
        (1.0 + mant / 1024.0) * 2.0f32.powi(exp - 15)
    };
    sign * val
}

fn load_lhdr(path: &Path) -> Option<HdrFrame> {
    let b = std::fs::read(path).ok()?;
    if b.len() < 24 || &b[0..4] != b"LHDR" {
        return None;
    }
    let width = i32::from_le_bytes([b[8], b[9], b[10], b[11]]);
    let height = i32::from_le_bytes([b[12], b[13], b[14], b[15]]);
    let game_nits = f32::from_le_bytes([b[16], b[17], b[18], b[19]]);
    let peak_nits = f32::from_le_bytes([b[20], b[21], b[22], b[23]]);
    if width <= 0 || height <= 0 {
        return None;
    }
    let (w, h) = (width as usize, height as usize);
    let n = w.checked_mul(h)?.checked_mul(3)?;
    let need = 24usize.checked_add(n.checked_mul(4)?)?;
    if b.len() < need {
        return None;
    }
    let mut ungraded = Vec::with_capacity(n);
    let mut graded = Vec::with_capacity(n);
    for i in 0..n {
        let u_off = 24 + i * 2;
        let g_off = 24 + n * 2 + i * 2;
        ungraded.push(f16_to_f32(u16::from_le_bytes([b[u_off], b[u_off + 1]])));
        graded.push(f16_to_f32(u16::from_le_bytes([b[g_off], b[g_off + 1]])));
    }
    Some(HdrFrame {
        width: w,
        height: h,
        game_nits,
        peak_nits,
        ungraded,
        graded,
    })
}

fn synthetic_ramp(width: usize, height: usize) -> HdrFrame {
    let n = width * height * 3;
    let mut buf = vec![0.0f32; n];
    for y in 0..height {
        let band = y as f32 / (height.saturating_sub(1).max(1) as f32);
        for x in 0..width {
            let u = x as f32 / (width.saturating_sub(1).max(1) as f32);
            let ev = 2.0f32.powf((u * 10.0) - 4.0);
            let (r, g, b) = if band > 0.33 && band <= 0.66 {
                (ev * 1.15, ev * 0.88, ev * 0.45) // ButterCream Gold sweep
            } else if band > 0.66 {
                (ev * 1.15, ev * 0.38, ev * 0.62) // Berry Rose sweep
            } else {
                (ev, ev, ev)
            };
            let at = (y * width + x) * 3;
            buf[at] = r;
            buf[at + 1] = g;
            buf[at + 2] = b;
        }
    }
    HdrFrame {
        width,
        height,
        game_nits: 203.0,
        peak_nits: 1000.0,
        ungraded: buf.clone(),
        graded: buf,
    }
}

fn luma(r: f32, g: f32, b: f32) -> f32 {
    0.272_228_72 * r + 0.674_081_7 * g + 0.053_689_52 * b
}

fn sat(v: f32) -> f32 {
    v.clamp(0.0, 1.0)
}

fn clean(v: f32) -> f32 {
    if v.is_nan() {
        0.0
    } else {
        v.clamp(0.0, 65504.0)
    }
}

fn smoothstep(a: f32, b: f32, x: f32) -> f32 {
    let t = sat((x - a) / (b - a));
    t * t * (3.0 - 2.0 * t)
}

fn rational_toe(x: f32, sh: f32, peak: f32, wc: f32) -> f32 {
    if x <= sh {
        return x;
    }
    let d = (peak - sh).max(1e-4);
    let t = ((x - sh) / d).max(0.0);
    let w = (wc / d).max(1.0);
    sh + d * (t * (1.0 + t / (w * w)) / (1.0 + t))
}

fn curve(x: f32, peak: f32, tm: u8) -> f32 {
    let xv = x.max(0.0);
    match tm {
        1 => {
            // RenoDRT
            rational_toe(0.18 + (xv - 0.18) * 1.10, peak * 0.45, peak, (peak * 3.0).max(12.0))
        }
        2 => {
            // ACES
            let start = peak * 0.5;
            if xv <= start {
                xv
            } else {
                let d = (peak - start).max(1e-4);
                let t = ((xv - start) / d).max(0.0);
                start + d * (1.0 - (-t).exp())
            }
        }
        3 => {
            // DICE
            rational_toe(xv, (peak * 0.35).min(1.0), peak, (peak * 2.5).max(10.0))
        }
        4 => {
            // Reinhard
            rational_toe(xv, peak * 0.65, peak, (peak * 2.5).max(10.0))
        }
        _ => xv.min(peak),
    }
}

fn pq(nits: f64) -> f64 {
    let n = nits.max(0.0) / 10000.0;
    let p = n.powf(0.159_301_757_812_5);
    ((0.8359375 + 18.8515625 * p) / (1.0 + 18.6875 * p)).powf(78.84375)
}

fn encode_bmp_24(width: u32, height: u32, bgr_topdown: &[u8]) -> Vec<u8> {
    let row_bytes = (width as usize) * 3;
    let pad = (4 - (row_bytes % 4)) % 4;
    let stride = row_bytes + pad;
    let img_size = stride * (height as usize);
    let file_size = 54 + img_size;
    let mut out = Vec::with_capacity(file_size);
    // BITMAPFILEHEADER (14 bytes)
    out.extend_from_slice(b"BM");
    out.extend_from_slice(&(file_size as u32).to_le_bytes());
    out.extend_from_slice(&0u32.to_le_bytes());
    out.extend_from_slice(&54u32.to_le_bytes());
    // BITMAPINFOHEADER (40 bytes) — negative height = top-down!
    out.extend_from_slice(&40u32.to_le_bytes());
    out.extend_from_slice(&(width as i32).to_le_bytes());
    out.extend_from_slice(&(-(height as i32)).to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&24u16.to_le_bytes());
    out.extend_from_slice(&0u32.to_le_bytes());
    out.extend_from_slice(&(img_size as u32).to_le_bytes());
    out.extend_from_slice(&2835u32.to_le_bytes());
    out.extend_from_slice(&2835u32.to_le_bytes());
    out.extend_from_slice(&0u32.to_le_bytes());
    out.extend_from_slice(&0u32.to_le_bytes());
    let zeros = [0u8; 3];
    for y in 0..height as usize {
        let start = y * row_bytes;
        out.extend_from_slice(&bgr_topdown[start..start + row_bytes]);
        if pad > 0 {
            out.extend_from_slice(&zeros[..pad]);
        }
    }
    out
}

pub fn render_hdr_preview(params: &HdrRenderParams) -> HdrPreviewOutput {
    let (frame, label) = if let Some(p) = params.path.as_deref().filter(|s| !s.trim().is_empty()) {
        let fp = Path::new(p);
        match load_lhdr(fp) {
            Some(f) => (
                f,
                fp.file_name()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .to_string(),
            ),
            None => (synthetic_ramp(512, 160), "Built-in HDR Test Ramp".to_string()),
        }
    } else {
        (synthetic_ramp(512, 160), "Built-in HDR Test Ramp".to_string())
    };

    let dst_w = (params.out_width.clamp(64, 640) as usize).min(frame.width);
    let dst_h = (frame.height * dst_w / frame.width.max(1)).max(16);
    let peak_n = params.peak_nits.max(100.0);
    let game_n = params.paper_white_nits.clamp(50.0, peak_n);
    let ratio = (peak_n / game_n).max(1.0);
    let top_pq = pq(peak_n as f64);
    let gs = sat(params.grade_strength);
    let mut bgr = vec![0u8; dst_w * dst_h * 3];

    for y in 0..dst_h {
        let sy = (y * frame.height / dst_h).min(frame.height - 1);
        for x in 0..dst_w {
            let sx = (x * frame.width / dst_w).min(frame.width - 1);
            let at = (sy * frame.width + sx) * 3;
            let mut c = [0.0f32; 3];
            for i in 0..3 {
                let u = clean(frame.ungraded[at + i]);
                let gr = clean(frame.graded[at + i]);
                c[i] = if params.tonemapper == 0 {
                    gr
                } else {
                    u + (gr - u) * gs
                };
                // Exposure + contrast
                c[i] = (c[i] * params.exposure.clamp(0.1, 4.0)).max(0.0);
                c[i] = 0.18 * (c[i] / 0.18).max(1e-6).powf(params.contrast.clamp(0.5, 2.0));
            }
            // Highlights / Shadows
            let y0 = luma(c[0], c[1], c[2]).max(1e-6);
            let hw = smoothstep(0.18, ratio.max(1.0), y0);
            let sw = 1.0 - smoothstep(0.0, 0.35, y0);
            let scale = 1.0
                + hw * (params.highlights - 1.0) * 0.65
                + sw * (params.shadows - 1.0) * 0.65;
            for i in 0..3 {
                c[i] = (c[i] * scale.max(0.1)).max(0.0);
            }
            // Saturation
            let y1 = luma(c[0], c[1], c[2]).max(0.0);
            let s_mul = params.saturation.clamp(0.0, 2.0);
            for i in 0..3 {
                c[i] = (y1 + (c[i] - y1) * s_mul).max(0.0);
            }
            // Tonemap
            if params.tonemapper == 0 {
                for i in 0..3 {
                    c[i] = c[i].clamp(0.0, ratio);
                }
            } else {
                let ym = luma(c[0], c[1], c[2]).max(0.0);
                let ytm = curve(ym, ratio, params.tonemapper);
                let mut bl = [0.0f32; 3];
                let mut bc = [0.0f32; 3];
                for i in 0..3 {
                    bl[i] = if ym > 1e-6 { c[i] * (ytm / ym) } else { 0.0 };
                    bc[i] = curve(c[i], ratio, params.tonemapper).clamp(0.0, ratio);
                }
                let h_corr = sat(params.hue_correction);
                for i in 0..3 {
                    c[i] = bc[i] + (bl[i].clamp(0.0, ratio) - bc[i]) * h_corr;
                }
            }
            // Blowout highlight desaturation
            if params.blowout > 0.001 {
                let yr = luma(c[0], c[1], c[2]).max(0.0);
                let t = sat((yr - 0.18) / (ratio - 0.18).max(0.1));
                let k = sat(params.blowout * t * t);
                for i in 0..3 {
                    c[i] = (c[i] + (yr - c[i]) * k).clamp(0.0, ratio);
                }
            }
            // Rec.2020 -> display linear sRGB approx * paper white -> PQ normalize
            let r = ((1.70505 * c[0] - 0.62179 * c[1] - 0.08326 * c[2]) * game_n).max(0.0);
            let g = ((-0.13026 * c[0] + 1.1408 * c[1] - 0.01055 * c[2]) * game_n).max(0.0);
            let b = ((-0.024 * c[0] - 0.12897 * c[1] + 1.15297 * c[2]) * game_n).max(0.0);
            let px_off = (y * dst_w + x) * 3;
            bgr[px_off + 2] = (255.0 * (pq(r as f64) / top_pq).min(1.0) + 0.5) as u8;
            bgr[px_off + 1] = (255.0 * (pq(g as f64) / top_pq).min(1.0) + 0.5) as u8;
            bgr[px_off] = (255.0 * (pq(b as f64) / top_pq).min(1.0) + 0.5) as u8;
        }
    }

    let bmp = encode_bmp_24(dst_w as u32, dst_h as u32, &bgr);
    HdrPreviewOutput {
        width: dst_w as u32,
        height: dst_h as u32,
        source_label: label,
        source_peak_nits: frame.peak_nits,
        source_game_nits: frame.game_nits,
        bmp_data_url: format!("data:image/bmp;base64,{}", STANDARD.encode(&bmp)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn renders_synthetic_hdr_bmp_data_url() {
        let out = render_hdr_preview(&HdrRenderParams {
            path: None,
            tonemapper: 1,
            peak_nits: 1000.0,
            paper_white_nits: 203.0,
            exposure: 1.0,
            highlights: 1.0,
            shadows: 1.0,
            contrast: 1.0,
            saturation: 1.0,
            blowout: 0.0,
            hue_correction: 0.5,
            grade_strength: 1.0,
            out_width: 128,
        });
        assert_eq!(out.width, 128);
        assert!(out.height >= 16);
        assert!(out.bmp_data_url.starts_with("data:image/bmp;base64,Qk"));
    }
}
