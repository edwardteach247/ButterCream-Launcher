# ButterCreme FullNative Launcher & Unified Release Packager

Dedicated repository for the portable **ButterCreme FullNative Launcher** (`v2.0.0`) and the single unified **Release Package Builder** (`Package-ButterCreme-Release.bat`).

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
