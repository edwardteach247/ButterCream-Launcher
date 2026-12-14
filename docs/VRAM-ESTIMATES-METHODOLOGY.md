# ButterCreme Launcher — VRAM Budget Estimates Methodology & Recalibration Guide

> **For AI Agents & Maintainers:** This document explains exactly how the Launcher's live VRAM progress bar (`launcher\bin\vram-estimates.json` + `Get-PresetVramEstimate` in `launcher\bin\launcher.ps1`) was derived from real `runs/` telemetry and `ButterCreme-FullNative` engine memory pools, and how to update the numbers cleanly as the engine's VRAM footprint evolves.

---

## 1. Where the Numbers Live (Single Source of Truth)

1. **Primary editable config (shipped in `ButterCreme-Launcher.zip`):**
   - `ButterCreme-Launcher\launcher\bin\vram-estimates.json`
2. **Embedded fallback (kept in sync inside `launcher.ps1`):**
   - `$fallbackJson` inside `Get-VramEstimateModel` in `ButterCreme-Launcher\launcher\bin\launcher.ps1` (used only if `vram-estimates.json` is missing or malformed).
3. **Auto-updater delivery:**
   - `bin\vram-estimates.json` is listed in `$allowedRelFiles` inside `launcher\bin\apply-launcher-update.ps1`, so existing launchers pick up recalibrated estimates automatically on self-update.

---

## 2. Crucial Measurement Rule: Always Subtract Idle Desktop VRAM (`gamePeak = rawPeak - start`)

`nvidia-smi` inside `gpu_samples.csv` logs **total system-wide VRAM across all processes on the GPU** (Windows DWM + browsers + IDE + ButterCreme).

- On our dev RTX 3080 Ti (12 GB), `gpu_samples.csv` starts at **`~2,090 MiB`** before `larp.exe` initializes D3D12 and returns to **`~2,090 MiB`** immediately after `larp.exe` exits.
- **Never use raw `Peak VRAM` from `report.md` directly as the game's footprint** — that includes ~2.1 GiB of dev-machine desktop/browser/IDE apps!
- Instead, always extract **game-only peak VRAM**:
  $$\text{gamePeak} = \max(\text{vram\_used\_mib}) - \text{vram\_used\_mib}[0]$$
- Then add a realistic **typical Windows 11 clean-gaming OS/DWM reserve (`osReserveMb = 700 MiB`, ~0.7 GiB)** when comparing against a user's physical GPU VRAM.
  - **Empirical proof for `osReserveMb`:** In `buttercreme.log` (`larp_gpu::host`), DXGI reports `12084 MiB own memory` and `budget_mb=11316` at startup (`12084 - 11316 = 768 MiB` reserved by Win11/WDDM). Using `700 MiB` matches both 8 GB (~7.3 GB usable DXGI budget) and 12 GB (~11.3 GB usable) Windows 11 systems accurately.

---

## 3. Empirical Anchors Used for Calibration (`v2.1.0`, `2026-12-14`, Commit `88d0ef7`)

All baseline anchors come from **`Tour-Explosion`** runs (Keys + Downtown Vice City 16-car/14-wave explosion chaos + Vice Beach night rain/explosion glide + Brickell glide + panorama) on RTX 3080 Ti (12 GB, where `<10 GB` auto-throttling is inactive):

| Anchor Run (`C:\projects\GTAVI CL\runs\...`) | Preset / Config | `start` (OS+apps) | `rawPeak` | **Game Steady (p50)** | **Game Peak (`rawPeak - start`)** |
| --- | --- | ---: | ---: | ---: | ---: |
| `buttercreme-bench\cycle5-tour-explosion-post200-2.1.0-maxfps-20261214-124542` | **Max FPS** (`series-s`, `1280x720`, `0.333x` -> `426x240`, DLSS, default RT) | 2,090 MiB | 8,897 MiB | 6,607 MiB (6.45 GiB) | **6,807 MiB (6.65 GiB)** |
| `buttercreme-fast-iter\cycle0-tour-explosion-loop8-cpu-fast-rel-20261214-141812` | Max FPS verify (`series-s`, `1280x720`, `0.333x`) | 2,090 MiB | 8,825 MiB | 6,471 MiB (6.32 GiB) | **6,735 MiB (6.58 GiB)** |
| `buttercreme-bench\cycle5-tour-explosion-post200-2.1.0-1440p-20261214-124841` | **Balanced (1440p)** (`series-x`, `2560x1440`, `0.58x` -> `1485x835`, DLSS, default RT) | 2,090 MiB | 10,535 MiB | 8,158 MiB (7.97 GiB) | **8,445 MiB (8.25 GiB)** |
| `buttercreme-bench\cycle5-tour-explosion-post200-2.1.0-1440p-visual-20261214-125420` | Balanced 1440p verify w/ captures | 2,062 MiB | 10,502 MiB | 8,141 MiB (7.95 GiB) | **8,440 MiB (8.24 GiB)** |
| `buttercreme-bench\cycle5-tour-explosion-post200-2.1.0-infgpu-20261214-125131` | `infgpu` (`series-s`, `1280x720`, upscaler off, `rt=reduced`) | 2,090 MiB | 8,538 MiB | 6,025 MiB (5.88 GiB) | **6,448 MiB (6.30 GiB)** |
| `buttercreme-fast-iter\cycle0-tour-shadow_repro_v2-shadow-bisect4b-rt-off-fast-rel-20261214-150626` | `shadow_repro_v2` (`series-x`, `2560x1440`, `0.58x`, RT off) | 2,064 MiB | 10,235 MiB | 7,856 MiB (7.67 GiB) | **8,171 MiB (7.98 GiB)** |
| `buttercreme-fast-iter\cycle0-tour-shadow_repro_v2-shadow-probe-rt-reduced-fast-rel-20261214-152908` | `shadow_repro_v2` (`series-x`, `2560x1440`, `0.58x`, `rt=reduced`) | 2,088 MiB | 10,484 MiB | 7,727 MiB (7.55 GiB) | **8,396 MiB (8.20 GiB)** |

**Key empirical delta:** `Balanced (1440p)` (`8,445 MiB`) minus `Max FPS` (`6,807 MiB`) = **`+1,638 MiB` (`+1.60 GiB`)**, split between:
- Series X vs Series S console pools (`+1,085 MiB`: `7,445 - 6,360 MiB`), and
- Higher output & internal render targets (`+553 MiB`: `1440p/0.58x` vs `720p/0.333x`).

---

## 4. Composite Model Formula & Engine Source Citations

The launcher computes:

$$\text{TotalMiB} = \max\Big(3200,\; \text{ConsoleBase} + \text{RenderTargets} + \text{Upscaler} + \Delta\text{Tier/RT} + \Delta\text{TexDetail} + \Delta\text{KeptMips} + \Delta\text{FrameGen} + \Delta\text{Density} + \Delta\text{Stream/SmallGpu}\Big) + \text{OsReserve}$$

| Component | JSON Key | Current Value(s) | Engine Source / Rationale |
| --- | --- | --- | --- |
| **Console Base Pool** | `consoleBaseMb` | `series-s = 6360`, `series-x = 7445` | `crates/larp-gpu/src/console.rs` (`SeriesS` 7,776 MiB vs `SeriesX` 10+3.5 GiB title pools); solved so `Max FPS` hits exact `6,807 MiB` and `Balanced 1440p` hits exact `8,445 MiB`. |
| **Render Targets & UI Pool** | `pixelModel` | `fixed = 260`, `output = 72 MiB/MP`, `render = 310 MiB/MP` | `apps/larp/src/hooks.rs:471-477` (UI pool 64–106 MiB) + triple-buffered swapchain/HDR/tonemap at output res + GBuffer/Hi-Z/RTGI/RT-refl/denoiser/volumetrics at internal render res (`MP_render = MP_out * scale^2`). |
| **Upscaler Scratch** | `upscalerOverheadMb` | `off=0`, `dlss/fsr=90`, `xess=95`, `dlss-rr=280`, `dittosr=120` | Temporal history & neural network scratch (`dlss.rs`, `skodar.rs`); DLSS-RR transformer weights add ~280 MiB. |
| **Max Settings / Ultra Tier** | `graphicsTierDeltaMb` | `maxSettingsPresetMb = +2150`, `inGameUltraTierMb = +1500` | `crates/larp-hle/src/settings.rs:427-501` (`LARP_MAX_SETTINGS=1` forces full-res reflections, `rt_dynamic_shadows=on`, `bvh_quality=ultra`, `tex_lod_scale=4/8`, ultra shadows/volumetrics/hair/water/MSAA). Yields ~`11.5 GiB` game / `12.1 GiB` total (verified against real-world 8 GB laptop observation of ~12 GB used on Max Settings). |
| **Ray Tracing** | `rayTracingDeltaMb` | `off=-450`, `reduced=-200`, `default=0`, `full=+250`, `reflFull=+320`, `distOff=-80`, `minMem=-250` | `crates/larp-game/src/settings.rs:72,887` & `crates/larp-gpu/src/rt.rs:4775` (`MINIMIZE_MEMORY` BLAS flag) + `shadow_repro_v2` & `infgpu` runs. |
| **Texture Detail** | `textureDetailDeltaMb` | `full=0`, `1 level down=-950`, `2 levels down=-1550` | `crates/larp-game/src/settings.rs:863` (each mip level down trims ~75% of nearest streamed texture memory). |
| **Texture Cache (`LARP_KEPT_MIPS_MB`)** | `keptMipsDeltaMb` | `auto=0`, `256=-150`, `512=+100`, `1024=+450`, `2048=+1200`, `4096=+2600`, `-1=+1800` | `crates/larp-gpu/src/mips.rs:2485-2515` (auto holds `192–320 MiB` under tight 1440p VRAM, expands up to `640 MiB` with headroom). |
| **Frame Generation** | `frameGenDeltaMb` | `2x=+400`, `3x=+550`, `4x=+700` (scaled by `MP_out / 3.69`), `mfg=+350` | `crates/larp-gpu/src/slfg.rs` / `skodar.rs` interpolated backbuffers & optical-flow buffers. |
| **World Density & Draw** | `densityPerPctMb` | `draw=8`, `crowd=3`, `traffic=4` MiB per % from 100% | Linear approximation of extra resident geometry/ped/vehicle textures & BLAS instances. |
| **Stream Budget & Auto `<10 GB` Trim** | `streamBudgetModel`, `smallGpuAutoTrimMb` | `<9.5 GB`: `-600` (`-350` max), `<7.0 GB`: `-1000` (`-500` max); manual scale factor `0.75` | `crates/larp-gpu/src/pager.rs:231-295` (`auto_stream_budget` activates on `<10 GiB` cards with 2560 MiB reserve / 2500 MiB floor, non-texture categories floored at 62%) + `crates/larp-gpu/src/rt.rs:2494` (`small_vram_gpu()` `<9 GiB` auto-enables `MINIMIZE_MEMORY`). |
| **Severity Thresholds** | `thresholds` | `safeRatio=0.82`, `warnRatio=0.96`, `popupGuardRatio=0.98` | Green (`[OK]`) `<=82%`, Gold/Amber (`[TIGHT]`) `82–96%`, Cherry Red (`[OVER VRAM]`) `>96%`, Launch popup guard `>98%`. |

---

## 5. Resulting Composite Estimates (`v2.1.0` Calibration)

| Launcher Preset | Effective Profile | Game Peak (12 GB+ ref) | Total w/ OS (12 GB+) | Total w/ OS on **8.0 GB** GPU | Status on **8.0 GB** | Status on **12.0 GB** |
| --- | --- | ---: | ---: | ---: | --- | --- |
| **Max FPS** | Series S, `1280x720`, `0.333x`, DLSS/FSR | **6.65 GB** *(measured)* | **7.3 GB** | **6.7 GB / 8.0 GB** (`84%`) | `[TIGHT]` (playable) | `[OK]` (`61%`) |
| **Standard Series S** | Series S, `1920x1080`, `0.667x`, Auto | **7.01 GB** | **7.7 GB** | **7.1 GB / 8.0 GB** (`89%`) | `[TIGHT]` (close browsers) | `[OK]` (`64%`) |
| **Balanced (1440p)** | Series X, `2560x1440`, `0.58x`, DLSS/FSR | **8.25 GB** *(measured)* | **8.9 GB** | **8.3 GB / 8.0 GB** (`104%`) | `[OVER]` (`+0.3 GB`) | `[OK]` (`74%`) |
| **Standard Series X** | Series X, `3840x2160`, `0.58x`, Auto | **9.03 GB** | **9.7 GB** | **9.1 GB / 8.0 GB** (`114%`) | `[OVER]` (`+1.1 GB`) | `[OK]` (`81%`) |
| **Max Settings (1440p -> 4K)** | Series X, `3840x2160`, `0.667x`, Full RT + Ultra | **11.46 GB** | **12.1 GB** | **11.8 GB / 8.0 GB** (`148%`) | `[OVER]` (`+3.8 GB` + Popup!) | `[OVER]` (`101%`) |
| **Use In-Game Menu Selections** | Live from Tab 3 (`settings.ini` + `menu_style.ini`) | *Dynamic* | *Dynamic* | *Updates per dropdown!* | *Live* | *Live* |

---

## 6. How Future Agents Should Recalibrate as ButterCreme Evolves

Whenever a `ButterCreme-FullNative` release changes VRAM usage meaningfully (e.g., `Peak VRAM` delta `>= 300 MiB` in `handoff_deltas.md`, new BVH/texture compaction, new render passes, or new F10 quality options):

1. **Extract the new `gamePeak` (`rawPeak - start`) from the newest release `Tour-Explosion` runs:**
   ```powershell
   foreach ($run in @(
       'C:\projects\GTAVI CL\runs\buttercreme-bench\<NEW_MAXFPS_RUN>',
       'C:\projects\GTAVI CL\runs\buttercreme-bench\<NEW_1440P_RUN>'
   )) {
       $v = @(Get-Content (Join-Path $run 'gpu_samples.csv') | ForEach-Object {
           $p = $_ -split ','; if ($p.Count -ge 4 -and $p[3].Trim() -match '^\d+$') { [int]$p[3].Trim() }
       })
       $start = $v[0]; $peak = ($v | Measure-Object -Maximum).Maximum
       Write-Host ("{0}: start={1} peak={2} gamePeak={3} MiB ({4:N2} GiB)" -f (Split-Path -Leaf $run), $start, $peak, ($peak - $start), (($peak - $start) / 1024.0))
   }
   ```
2. **Solve the updated `consoleBaseMb` anchors:**
   - `series-s` base = `new_maxfps_gamePeak_MiB - 447` *(where `447 MiB` = `260 fixed + 66 out + 31 render + 90 upscaler` for `1280x720 @ 0.333x`)*.
   - `series-x` base = `new_1440p_gamePeak_MiB - 1000` *(where `1000 MiB` = `260 fixed + 266 out + 384 render + 90 upscaler` for `2560x1440 @ 0.58x`)*.
3. **If you also ran A/B probes** (e.g. `LARP_MAX_SETTINGS=1`, `LARP_RAY_TRACING=off`, `LARP_TEXTURE_DETAIL=1`, `LARP_RT_MINIMIZE_MEMORY=1`, or Frame Gen `2x`):
   - Subtract the matched baseline run's `gamePeak` to update the corresponding delta in `vram-estimates.json` (`graphicsTierDeltaMb`, `rayTracingDeltaMb`, `textureDetailDeltaMb`, `frameGenDeltaMb`, etc.).
4. **Update both copies & metadata:**
   - Update `launcher\bin\vram-estimates.json` (`calibratedAgainstBuild`, `calibratedDate`, and changed numbers).
   - Mirror the same numbers into `$fallbackJson` inside `Get-VramEstimateModel` in `launcher\bin\launcher.ps1`.
5. **Verify visually & publish:**
   - Test both 8 GB and 12 GB views:
     ```powershell
     powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\launcher\bin\launcher.ps1 -SelfTest -MockVramGb 8
     powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\launcher\bin\launcher.ps1 -SelfTest -MockVramGb 12
     ```
   - Ship the update via `.\Release-Launcher.cmd -Highlights "Recalibrated VRAM budget estimates for ButterCreme <version>"`.
