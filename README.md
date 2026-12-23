<p align="center">
  <img src="assets/buttercream-cupcake.svg" alt="ButterCream Launcher Cupcake" width="128" height="128" />
</p>
<h1 align="center">ButterCream Launcher</h1>
<p align="center">
  <strong>Portable WinForms launcher, updater, VRAM budget meter, system checker &amp; unified release packager for ButterCream</strong>
</p>
<p align="center">
  <a href="https://github.com/edwardteach247/ButterCream-Launcher/releases/latest"><img src="https://img.shields.io/github/v/release/edwardteach247/ButterCream-Launcher?label=Launcher&labelColor=1B1512&color=F4C97A&style=for-the-badge" alt="Latest Launcher" /></a>
  <a href="https://github.com/edwardteach247/ButterCream/releases/latest"><img src="https://img.shields.io/github/v/release/edwardteach247/ButterCream?label=Runtime&labelColor=1B1512&color=F06E9C&style=for-the-badge" alt="Latest Runtime" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--or--later-6EE7A8?labelColor=1B1512&style=for-the-badge" alt="GPL-3.0" /></a>
  <a href="https://fluxer.gg/umf5T7Qd"><img src="https://img.shields.io/badge/Community-Fluxer-F4C97A?labelColor=1B1512&style=for-the-badge" alt="Join ButterCream on Fluxer" /></a>
  <a href="https://ko-fi.com/edwardteach247"><img src="https://img.shields.io/badge/Support-Ko--fi-F06E9C?logo=kofi&logoColor=F4C97A&labelColor=1B1512&style=for-the-badge" alt="Support on Ko-fi" /></a>
</p>

Dedicated repository ([github.com/edwardteach247/ButterCream-Launcher](https://github.com/edwardteach247/ButterCream-Launcher)) for the portable **ButterCream Launcher** and the unified **Release Package Builder** (`Package-ButterCream-Release.bat` / `Release-Launcher.cmd`).

> **Auto-Updater Setup & Publishing Guide:** See **[AUTO-UPDATER-SETUP.md](AUTO-UPDATER-SETUP.md)** for step-by-step instructions on publishing launcher self-updates, verifying SHA-256 / optional ECDSA signatures, and local testing.

## Repository Layout

```text
ButterCream-Launcher\
  AGENTS.md                            # Agent mandate: always run Release-Launcher.cmd after launcher updates
  AUTO-UPDATER-SETUP.md                # Step-by-step auto-updater & GitHub Release publishing guide
  Release-Launcher.cmd                 # 1-command launcher verify + version bump + tag + package + push + gh release (CRLF)
  Release-Launcher.ps1                 # Automated launcher release pipeline for edwardteach247/ButterCream-Launcher
  Package-ButterCream-Release.bat      # Unified full game + launcher packager (CRLF)
  Package-Launcher-Update.bat          # Fast local-only standalone launcher packager (CRLF)
  Package-ButterCream-Release.ps1      # Builds GitHub Release upload folders (full or -LauncherOnly)
  launcher\                            # Modular tiny portable launcher
    ButterCream-Launcher.bat           # Entry point (old ButterCreme-Launcher.bat shim retired; in-place updates still work)
    README-QUICKSTART.txt
    bin\
      launcher.bat                     # Launches splash + WinForms GUI cleanly
      launcher.ps1                     # Dark-theme 4-tab GUI (Setup, Play, Advanced, Mods, Saves & Import, Diag & Fixes, Profiles)
      launcher-config.json             # Launcher version, gameRepo, launcherRepo (edwardteach247/ButterCream-Launcher), optional manifestPublicKey
      get-build.ps1                    # Zero-rate-limit GitHub Atom + manifest.json downloader, rollback & self-updater
      apply-launcher-update.ps1        # Unlocked %TEMP% atomic self-update helper with rollback
      get-dlls.ps1                     # Official Microsoft/NVIDIA/AMD SDK DLL downloader + local DLSS importer
      run-game.ps1                     # Launches Normal (bin\larp.exe), Lite Diag, or Deep Diag (bin\larp-diag.exe)
```

## Packaging a Release (1 Command)

Run from this repo or via the workspace-root `Package-ButterCream-Release.bat`:

```bat
:: Package existing built release binary into a slim ButterCream-Release-Packages\<Tag>\ folder
Package-ButterCream-Release.bat -Tag 1.5.0 -Notes "Release summary"

:: Rebuild fat-LTO release binary first, then package (add -IncludeDiag / -IncludeSymbols only if explicitly needed)
Package-ButterCream-Release.bat -Tag 1.5.0 -Build

:: Publish a standalone launcher update (AST check + SelfTest + SemVer bump + tag + package + push + gh release --latest)
Release-Launcher.cmd -Highlights "User-facing change 1; Fix 2"

:: Local-only standalone launcher package (~1 sec, no git tag/push)
Package-Launcher-Update.bat -Tag v2.2.0 -Notes "Launcher update notes"
```

### Generated Release Upload Folder (`ButterCream-Release-Packages\<Tag>\`)

| File | Purpose |
| --- | --- |
| `ButterCreme-Launcher.zip` (~100 KB) | Tiny standalone portable launcher to share with users (and used for launcher self-updates). |
| `Buttercream-Win11.zip` (~26 MB) | Normal PGO / fat-LTO release build (`bin\larp.exe`), compiled `bin\shader-replace\*.dxil`, and VC++ x64 CRT DLLs. |
| `manifest.json` | Machine-readable version metadata, release notes, sizes, PDB ID, and SHA-256 checksums. |
| `launcher-manifest.json` | Standalone self-update manifest for `edwardteach247/ButterCream-Launcher` Releases. |
| `UPLOAD-TO-GITHUB.txt` | Upload checklist & SHA-256 summary. |
| `launcher-unpacked\` | Ready-to-run unpacked copy of the tiny launcher for instant local testing. |
| *(Opt-in `-IncludeDiag`)* `buttercreme-diag.zip` | Diagnostic fat-LTO build (`bin\larp-diag.exe`) + `Collect-Perf-Trace.cmd` + `scripts\profile\` (**skipped by default** to keep GitHub tags slim). |
| *(Opt-in `-IncludeSymbols`)* `buttercreme-symbols-*.zip` | Dev-only `larp.pdb` symbol archives (**skipped by default** to keep GitHub tags slim). |

## What's New in Launcher v2.3.0

- **Widescreen 16:10 Multi-Tab Layout (`1040×676`):** Eliminates cramped vertical scrolling on `1920×1200` / 16:10 laptops by organizing the launcher into three spacious ButterCream-themed tabs: **1. Setup & Requirements** (auto-opens on first run or whenever any required check fails, with a checkbox to bypass directly to Play), **2. Play & Settings** (all 6 graphics presets visible simultaneously in a 2×3 grid + shader pipeline mode + quick options), and **3. Advanced & In-Game Settings**.
- **Pre-Boot In-Game Menu Settings Editor (`Tab 3`):** Directly read and edit your saved F10 menu choices (`data\7952987A\settings.ini` `[picture]` / `[untested]` and `menu_style.ini` — console profile, display mode, resolution, HDR, upscaler/mode/sharpening, FPS cap/pacing, frame gen, Reflex/Anti-Lag 2, ray tracing, shadows/GI/reflections/volumetrics, FOV, crowd/traffic/draw scale, HUD, overlay theme, prompts) before booting, alongside launcher preset overrides and power tools.
- **Cross-Repo Save Auto-Discovery & Recursive Subfolder Scanner:** Automatically scans default save paths across ButterCream, LARP, Victory, ReVictory (`save-profiles`), Darner, VictoryX / ReVIve, Leonida (mandy/kuma), Whiskey, Lowtide, and sibling installs, and recursively scans subfolders (up to depth 4) when browsing to another ButterCream launcher or repo folder. Fixed Save Manager & backups to recursively parse real XGameSave `7952987A\saves` containers (`ASAV` slots) and copy paired `storage\`.
- **Fixed Offline `Precompile Shaders` Button:** Removed the bogus positional `game_scarlett_master.exe` argument so `larp.exe precompile --used-only --progress` / `--progress` runs cleanly via `LARP_GAME_DIR` / `LARP_CACHE_DIR` / `LARP_DATA_DIR`.

## What's New in Launcher v2.2.0

- **Official ButterCream Brand Identity:** Unified Dark Espresso (`#120E0C`), Whipped ButterCream Gold (`#F4C97A`), and Berry Frosting Rose (`#F06E9C`) theme across the entire WinForms GUI, WCAG AAA Deep Espresso ink on all Gold primary CTA buttons, zero-flicker cached `3px` Gold→Berry top gradient bar, and an anti-aliased GDI+ **ButterCream Cupcake** header emblem & window icon.
- **Scrollable 6-Preset Graphics Picker & `"Use In-Game Menu Selections"` Mode:** Choose from **Max FPS**, **Balanced (1440p)**, **Standard Series S**, **Standard Series X**, **Max Settings (1440p → 4K)**, or **Use In-Game Menu Selections** (`-Preset ingame`), which omits `--console` and all graphics env locks so every F10 setting (including Console Profile) persists across **F10 → System → Restart** and future launches.
- **In-Game Menu & Overlay Theme Picker:** Select `ButterCream`, `Red Velvet`, `Vice Night`, `Obsidian`, `Light Frosting`, or `In-Game F10 (Unlocked)` right inside **Advanced / Tuning...** (`LARP_OVERLAY_THEME`, zero shader-cache invalidation).
- **Binary Privacy, Signed Downloads & Reliability Tools (v2.1.0+):** Build path-prefix remapping + `Assert-BinaryPrivacyClean`, Authenticode DLL checks + `D3D12Core.dll` upgrade, Windows `PagingFiles` audit & System Managed fix, `larp tdr` 10s GPU timeout, NVIDIA Shader Heap + isolated DXCache, foreign `shader-replace` detector, crash explainer + `larp zip-logs`, offline `Precompile Shaders`, `Carry Over Prior Install`, `user.env` / `user.ps1`, and 16:10 / population / FOV / Save Manager tools.

## Community & Feedback

Join us on **[Fluxer](https://fluxer.gg/umf5T7Qd)** to share bug reports or discuss new features!

## Support Development

ButterCream Launcher is free and open source under GPL-3.0-or-later. If you'd like to help support ongoing development, you can optionally donate on Ko-fi:

- **[Support ButterCream on Ko-fi](https://ko-fi.com/edwardteach247)**

## License & Upstream Credits (GPL-3.0-or-later)

Licensed under the **GNU General Public License v3.0 or later** ([LICENSE](LICENSE)).

Portions of the launcher tooling, diagnostics, download verification, and release packaging were adapted or ported from the following GPL-3.0-or-later upstream repositories and contributors:

- **skuza-oss/vodka** (`vodka` contributors) — Windows `PagingFiles`/`ExistingPageFiles` audit & System Managed remediation, foreign `shader-replace` manifest detector, overlay/remapper conflict checks, and population/16:10 launcher controls.
- **larpcity/larp** (`larpcity` contributors) — Update-safe `user.env`/`user.ps1` overrides, `larp tdr` GPU timeout tooling, and NVIDIA DXCache isolation workflow.
- **gimzzy/GimzzyLarp** (`gimzzy` contributors) — Conflicting overlay/remapper detection and structured post-exit crash log diagnosis.
- **MrEikka/jaxe** (`MrEikka` / `jaxe` contributors) — Flicker-free WinForms `WM_SETREDRAW`, double-buffering, dark title bar, and cached `Format32bppPArgb` decor layer painting.
- **RicerBoy/DropItLikeItsHot** (`RicerBoy` / `DropItLikeItsHot` contributors) — Prior-install `CarryOver` migrator and SHA-256-verified opt-in MFG-Unlocker downloader.
- **milesahead/CNF-Larp** (`milesahead` / `CNF-Larp` contributors) — Build path-prefix privacy remapping, binary privacy scan, Authenticode DLL signature verification, and one-time `settings.before-launcher.ini` backup.
- **SpaYco/OceanDrive** (`SpaYco` / `OceanDrive` contributors) — Persistent HTTPS `Range` resume downloader, redirect handling, zero-progress retry backoff, and stale partial cleanup.
- **TrustNo1/Darner** (`TrustNo1` / `Darner` contributors) — Stale `D3D12Core.dll` Agility SDK version detection and move-aside handling.
