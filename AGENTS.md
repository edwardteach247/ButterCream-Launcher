# ButterCream Launcher — Contributor & Coding-Agent Guidelines

Guidelines for human contributors and coding agents working in `edwardteach247/ButterCream-Launcher` (the portable WinForms launcher, updater, VRAM budget meter, and release packager for **ButterCream**).

---

## 1. Branches & Repository Scope

- **Active branch:** **`main`** — branch from and open pull requests targeting **`main`**.
- **Engine repository:** The runtime lives in [`edwardteach247/ButterCream`](https://github.com/edwardteach247/ButterCream) (active branch: **`highfps`**).
- **Portability first:** The `launcher\` directory is packaged directly into `ButterCreme-Launcher.zip` for end users. Never hardcode developer machine paths (`C:\projects\...`, local user directories) or workstation-only assumptions inside `launcher\`.

---

## 2. Shell Compatibility & Code Hygiene

- **Windows PowerShell 5.1 target:** End users run inbox Windows 10/11 PowerShell 5.1 (`powershell.exe`), not PowerShell 7+.
  - Use `;` and check `$LASTEXITCODE` / `$?` — never use `&&`, `||`, ternary `?:`, or `??` operators.
  - Watch string quoting carefully (no unescaped single backticks inside double-quoted strings).
  - Do not assume POSIX tools or third-party modules are installed.
- **Line endings:** Keep all `.cmd` and `.bat` files **CRLF** (`\r\n`).
- **Keep `launcher\` clean:** Never commit game files, proprietary redistributables, unsigned binary loaders, or debug logs.

---

## 3. Required Verification Before Opening a PR

Run these checks from the repository root after any edit under `launcher\`:

1. **PowerShell AST syntax check** on modified `.ps1` files (ensure zero parser errors under PowerShell 5.1).
2. **Launcher UI & VRAM self-test:**
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\launcher\bin\launcher.ps1 -SelfTest
   # When changing layout, presets, or VRAM estimates, also verify 8 GB and 12 GB views:
   powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\launcher\bin\launcher.ps1 -SelfTest -MockVramGb 8
   powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\launcher\bin\launcher.ps1 -SelfTest -MockVramGb 12
   ```
3. **Unit & dry-run suite:** Run `.\tests\launch-options.Tests.ps1` and verify all assertions pass.
4. **Visual check for UI changes:** Capture and inspect rendered `DrawToBitmap` screenshots whenever modifying WinForms layout, tabs, typography, colors, or badges.

---

## 4. Brand & UI Consistency ("Whipped ButterCream & Berry Espresso")

All launcher windows, banners, panels, icons, and documentation follow the official ButterCream palette:

- **Primary Accent (ButterCream Gold):** `#F4C97A` (hover `#FFDE9E`)
- **Secondary Accent (Berry Frosting Rose):** `#F06E9C`
- **Dark Surfaces (Espresso):** `#120E0C` → `#30241D` (borders `#3E3129` / `#665142`)
- **Text Ink:** `#FFF5E4` on dark surfaces · **`#1A110C` (Deep Espresso) on Gold buttons/tabs — never white text on gold**
- **Status Colors:** Pass `#6EE7A8` · Warn `#F5B942` · Danger `#F26D7D`

Preserve the `#F4C97A → #F06E9C` top gradient bar, anti-aliased GDI+ Cupcake icon, flicker-free WinForms rendering (`WM_SETREDRAW` + double buffering), scrollable preset list, and unlocked `"Use In-Game Menu Selections"` (`ingame`) mode (do not pass `--console` or graphics `LARP_*` env locks when `ingame` is active).

---

## 5. VRAM Budget Estimates & Auto-Updater Contract

- **VRAM model calibration ([`docs/VRAM-ESTIMATES-METHODOLOGY.md`](docs/VRAM-ESTIMATES-METHODOLOGY.md)):**
  - Keep `launcher\bin\vram-estimates.json` and `$fallbackJson` inside `Get-VramEstimateModel` (`launcher\bin\launcher.ps1`) synchronized whenever presets or engine VRAM footprints change meaningfully (`>= 300 MiB`).
  - Always subtract idle desktop VRAM (`gamePeak = rawPeak - start`) when calibrating from `gpu_samples.csv`.
- **Auto-updater compatibility ([`AUTO-UPDATER-SETUP.md`](AUTO-UPDATER-SETUP.md)):**
  - Keep `launcherVersion` strictly synchronized across `launcher\bin\launcher-config.json`, `launcher\bin\launcher.ps1`, and `launcher\bin\get-build.ps1`.
  - Any newly shipped files under `launcher\bin\` must be listed in `$allowedRelFiles` inside `launcher\bin\apply-launcher-update.ps1` so in-place self-updates deliver them.
  - Preserve release asset names (`launcher-manifest.json` and `ButterCreme-Launcher.zip`) so existing installations auto-update cleanly.

---

## 6. Licensing & Attribution

This repository is licensed under **GPL-3.0-or-later**. Credit upstream forks and contributors in commit messages and [`README.md`](README.md) whenever porting or adapting code or fixes.
