<p align="center">
  <img src="assets/buttercreme-cupcake.svg" alt="ButterCreme Launcher Cupcake" width="128" height="128" />
</p>
<h1 align="center">ButterCreme FullNative Launcher</h1>
<p align="center">
  <strong>Portable WinForms launcher, updater, system checker &amp; unified release packager for ButterCreme FullNative</strong>
</p>
<p align="center">
  <a href="https://github.com/edwardteach247/ButterCream-Launcher/releases/latest"><img src="https://img.shields.io/github/v/release/edwardteach247/ButterCream-Launcher?label=Launcher&labelColor=1B1512&color=F4C97A&style=for-the-badge" alt="Latest Launcher" /></a>
  <a href="https://github.com/edwardteach247/ButterCream/releases/latest"><img src="https://img.shields.io/github/v/release/edwardteach247/ButterCream?label=Runtime&labelColor=1B1512&color=F06E9C&style=for-the-badge" alt="Latest Runtime" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0--or--later-6EE7A8?labelColor=1B1512&style=for-the-badge" alt="GPL-3.0" /></a>
</p>

Dedicated repository ([github.com/edwardteach247/ButterCream-Launcher](https://github.com/edwardteach247/ButterCream-Launcher)) for the portable **ButterCreme FullNative Launcher** (`v2.2.0`) and the unified **Release Package Builder** (`Package-ButterCreme-Release.bat` / `Package-Launcher-Update.bat`).

> **Auto-Updater Setup & Publishing Guide:** See **[AUTO-UPDATER-SETUP.md](AUTO-UPDATER-SETUP.md)** for step-by-step instructions on publishing launcher self-updates, verifying SHA-256 / optional ECDSA signatures, and local testing.

## Repository Layout

```text
ButterCreme-Launcher\
  AUTO-UPDATER-SETUP.md                # Step-by-step auto-updater & GitHub Release publishing guide
  Package-ButterCreme-Release.bat      # Unified full game + launcher packager (CRLF)
  Package-Launcher-Update.bat          # Fast standalone launcher-only auto-update packager (CRLF)
  Package-ButterCreme-Release.ps1      # Builds GitHub Release upload folders (full or -LauncherOnly)
  launcher\                            # Modular tiny portable launcher (~90 KB zipped)
    ButterCreme-FullNative-Launcher.bat
    Fix-NvidiaShaderHeap.cmd
    README-QUICKSTART.txt
    bin\
      launcher.bat                     # Launches WinForms GUI cleanly
      launcher.ps1                     # Dark-theme GUI (Version picker, Normal/Diag, Self-Update, System Check, Save Manager, Fix/Logs, DLLs)
      launcher-config.json             # Launcher version, gameRepo, launcherRepo (edwardteach247/ButterCream-Launcher), optional manifestPublicKey
      get-build.ps1                    # Zero-rate-limit GitHub Atom + manifest.json downloader, rollback & self-updater
      apply-launcher-update.ps1        # Unlocked %TEMP% atomic self-update helper with rollback
      get-dlls.ps1                     # Official Microsoft/NVIDIA/AMD SDK DLL downloader + local DLSS importer
      run-game.ps1                     # Launches Normal (bin\larp.exe) or Diagnostic (bin\larp-diag.exe)
    scripts\
      fix-nvidia-shader-heap.ps1
```

## Packaging a Release (1 Command)

Run from this repo or via the workspace-root `Package-ButterCreme-Release.bat`:

```bat
:: Package existing built release + diag binaries into ButterCreme-Release-Packages\<Tag>\
Package-ButterCreme-Release.bat -Tag 1.5.0 -Notes "Release summary"

:: Rebuild BOTH fat-LTO release & diag binaries first, then package
Package-ButterCreme-Release.bat -Tag 1.5.0 -Build

:: Package ONLY a standalone launcher auto-update (~1 sec) for edwardteach247/ButterCream-Launcher Releases
Package-Launcher-Update.bat -Tag v2.2.0 -Notes "Launcher update notes"
```

### Generated Release Upload Folder (`ButterCreme-Release-Packages\<Tag>\`)

| File | Purpose |
| --- | --- |
| `ButterCreme-Launcher.zip` (~50 KB) | Tiny standalone portable launcher to share with users (and used for launcher self-updates). |
| `buttercreme-release.zip` (~16 MB) | Normal fat-LTO build (`bin\larp.exe`), compiled `bin\shader-replace\*.dxil`, and VC++ x64 CRT DLLs. |
| `buttercreme-diag.zip` (~18 MB) | Diagnostic fat-LTO build (`bin\larp-diag.exe`) + `Collect-Perf-Trace.cmd` + `scripts\profile\` (**NO `.pdb` inside**). |
| `buttercreme-symbols-diag.zip` (~22 MB) | **Dev-only** matching `larp.pdb` + `symbol-info.txt` (exact PE RSDS PDB ID + `xperf` commands). Upload alongside the release so you always have matching symbols for any tester trace! |
| `buttercreme-symbols-release.zip` (~18 MB) | **Dev-only** matching `larp.pdb` for Normal release crash/ETW symbolization. |
| `manifest.json` | Machine-readable version metadata, release notes, sizes, PDB IDs, and SHA-256 checksums. |
| `launcher-manifest.json` | Standalone self-update manifest for when `ButterCreme-Launcher` gets its own remote GitHub repo. |
| `UPLOAD-TO-GITHUB.txt` | Drag-and-drop upload checklist & SHA-256 summary. |
| `launcher-unpacked\` | Ready-to-run unpacked copy of the tiny launcher for instant local testing. |

## What's New in Launcher v2.1.0

- **Binary Privacy & Signed Downloads:** Packager remaps build paths (`--remap-path-prefix` via `CARGO_ENCODED_RUSTFLAGS` preserving `-C target-cpu=x86-64-v3`) and runs `Assert-BinaryPrivacyClean` on `larp.exe` / `larp-diag.exe`. `get-dlls.ps1` verifies PE headers and Authenticode signers (Microsoft, NVIDIA, AMD), upgrades stale `D3D12Core.dll < 1.620` via move-aside, and supports persistent HTTPS range-resume + retry across redirects.
- **System Check & Reliability Tools:** Actual Windows `PagingFiles` / `ExistingPageFiles` free-space audit with 1-click **Set Pagefile System Managed (Admin)**, **GPU Timeout (TDR)** 10s raise/reset (`larp tdr`), **NVIDIA Shader Heap + Isolated Unlimited DXCache** (`larp nv-profile`), running overlay/remapper conflict detection, **Foreign `shader-replace` Detector** against `shipped-shaders.txt`, and structured post-exit **Crash Log Explainer** + 1-key `larp zip-logs`.
- **UX, Performance & Tuning:** Flicker-free WinForms `WM_SETREDRAW` + dark title bar + cached `Format32bppPArgb` decor painting, **Precompile Shaders** (`larp precompile --used-only --progress`), **Carry Over Prior Install** migrator, update-safe **`user.env` / `user.ps1`** overrides, one-time `settings.before-launcher.ini` backup, **Auto-Minimize** while the game runs, and an **Advanced / Tuning** dialog (16:10 resolutions, `LARP_KEPT_MIPS_MB`, Draw Distance / Crowd / Traffic Density, Global FOV, Ultimate Edition `LARP_OWNED=9PN4LLBR8RCH`, and strictly opt-in SHA-256-verified MFG-Unlocker).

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
