# ButterCreme FullNative Launcher & Unified Release Packager

Dedicated repository for the portable **ButterCreme FullNative Launcher** (`v2.1.0`) and the single unified **Release Package Builder** (`Package-ButterCreme-Release.bat`).

## Repository Layout

```text
ButterCreme-Launcher\
  Package-ButterCreme-Release.bat      # Unified packager entry point (CRLF)
  Package-ButterCreme-Release.ps1      # Builds full GitHub Release upload folder
  launcher\                            # Modular tiny portable launcher (~50 KB zipped)
    ButterCreme-FullNative-Launcher.bat
    Fix-NvidiaShaderHeap.cmd
    README-QUICKSTART.txt
    bin\
      launcher.bat                     # Launches WinForms GUI cleanly
      launcher.ps1                     # Dark-theme GUI (Version picker, Normal/Diag, Self-Update, System Check, DLLs)
      launcher-config.json             # Launcher version, gameRepo, and future launcherRepo remote
      get-build.ps1                    # Zero-rate-limit GitHub Atom + manifest.json downloader & self-updater
      apply-launcher-update.ps1        # Unlocked %TEMP% self-update helper
      get-dlls.ps1                     # Official Microsoft/NVIDIA/AMD SDK DLL downloader
      run-game.ps1                     # Launches Normal (bin\larp.exe) or Diagnostic (bin\larp-diag.exe)
    scripts\
      fix-nvidia-shader-heap.ps1
```

## Packaging a Release (1 Command)

Run from this repo or via the single workspace-root `Package-ButterCreme-Release.bat`:

```bat
:: Package existing built release + diag binaries into ButterCreme-Release-Packages\<Tag>\
Package-ButterCreme-Release.bat -Tag 1.0.1 -Notes "Initial launcher-managed release"

:: Rebuild BOTH fat-LTO release & diag binaries first, then package
Package-ButterCreme-Release.bat -Tag 1.0.1 -Build

:: Future: stamp remote ButterCreme-Launcher GitHub repo for standalone launcher self-updates
Package-ButterCreme-Release.bat -Tag 1.0.2 -LauncherRepo edwardteach247/ButterCreme-Launcher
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
