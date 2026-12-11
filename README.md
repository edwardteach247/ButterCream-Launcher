# ButterCreme FullNative Launcher & Release Packager

Portable Windows GUI launcher, hardware/readiness checker, on-demand official SDK DLL downloader, and release packager for **ButterCreme FullNative**.

## Usage

Run from this directory (or via the workspace root wrapper):

```bat
:: Default SLIM portable release (~45 MB; launcher fetches SDK DLLs on demand)
Package-ButterCreme-FullNative.bat

:: Create a clean fresh-PC shareable .zip archive
Package-ButterCreme-FullNative.bat -Zip

:: FULL offline bundle (~215 MB; includes Agility SDK, DXC, DLSS, FSR DLLs)
Package-ButterCreme-FullNative.bat -Full -Zip

:: Rebuild fat-LTO release binary before packaging
Package-ButterCreme-FullNative.bat -Build -Zip

:: Non-interactive (skip pause)
Package-ButterCreme-FullNative.bat -NoPause
```

By default, when placed as a sibling of `ButterCreme-FullNative`, the packager reads `..\ButterCreme-FullNative` and outputs to `..\ButterCreme-FullNative-Release` (override with `-RepoDir` and `-OutDir`).

## Features Included in the Generated Launcher

- **Portable zero-install launcher** (`ButterCreme-FullNative-Launcher.bat`) with automated zero-leak portability audit.
- **Game files folder picker** (`game_scarlett_master.exe` + `ttdb_graphics.ttpf` validation).
- **Graphics presets**: Max FPS (720p Series S), Standard Series X, Max Settings (1440p upscaled to 4K + full RT/textures).
- **Shader pipeline mode**: Pre-compile at boot (Recommended) vs Fast Mode (`LARP_FAST_PLAY=1`).
- **On-demand SDK DLL downloader** (`bin\get-dlls.ps1`) fetching official Microsoft Agility SDK, DXC, NVIDIA DLSS, and AMD FidelityFX DLLs.
- **System Readiness & Performance Boosts check**: Required hardware (`Win10/11 x64`, `x86-64-v3` `SSE4.1/4.2 + AVX + AVX2`, DX12 GPU, RAM) and Nice-to-Haves (`Resizable BAR / AMD SAM`, `Win11 24H2+ GPU_UPLOAD / IoRing v3`, `NVIDIA Shader Heap`, `HAGS`, `RAM XMP/EXPO`, `NVMe/SSD`, `CPU / AVX-512 / Power Plan / Game Mode`).
