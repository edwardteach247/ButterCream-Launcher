======================================================================
  ButterCreme FullNative - Portable Launcher Quick Start
======================================================================

This tiny portable launcher downloads ButterCreme FullNative releases
directly from GitHub, lets you pick between release versions, fetches
required official SDK DLLs on demand, and optionally installs the full
Diagnostic & Trace package when helping us debug.

FIRST-TIME SETUP (FRESH PC)
----------------------------------------------------------------------
1. Unzip this folder anywhere on your PC (avoid C:\Program Files).
2. Double-click:
     ButterCreme-FullNative-Launcher.bat
3. Step 1 - Download Game Build:
     Click "Download / Change Version...", choose a release (Latest is
     recommended), and click "Install Normal Build".
4. Step 2 - Point to Your Game Files:
     Click "Browse Folder..." and select your unpacked the v1.0.2.1 game folder
     containing:
       - game_scarlett_master.exe
       - data\ttdb\graphics\ttdb_graphics.ttpf
5. Step 3 - Runtime DLLs:
     Click "Download DLLs..." to download D3D12 Agility SDK, DXC,
     NVIDIA DLSS, and AMD FSR directly from official Microsoft,
     NVIDIA, and AMD public sources (or place them in bin\ and click
     "Check Again").
6. NVIDIA GPUs ONLY (first time on a PC):
     Click "Fix NVIDIA Shader Heap" in the launcher (or right-click
     Fix-NvidiaShaderHeap.cmd -> Run as Administrator) to avoid
     0x887A0005 crashes.
7. Pick a Graphics Preset & Shader Mode and click LAUNCH GAME!

DIAGNOSTIC / DEBUGGING PACKAGE (ONLY WHEN INSTRUCTED)
----------------------------------------------------------------------
If a developer asks for a debug log or performance trace:
  1. Click "Diagnostics / Debug..." in Step 1.
  2. Click "Download Diagnostic Package" for the requested release.
     (Installs bin\larp-diag.exe side-by-side without overwriting your
     Normal build or re-downloading SDK DLLs.)
  3. Either click "Launch Diagnostic Build" or "Collect Perf Trace"
     to generate a single sanitized .zip report ready to share.
  Note: Diagnostic builds have ~35-45% extra CPU instrumentation
  overhead - always use Normal mode for regular play & FPS benchmarks.

GRAPHICS PRESETS
----------------------------------------------------------------------
  1. Max FPS
       Series S profile, 1280x720, 0.333x upscaling, 144 FPS cap.
  2. Standard Series X
       Standard Xbox Series X defaults with automatic DLSS / FSR.
  3. Max Settings (1440p Upscaled to 4K)
       Renders internally at 2560x1440 and upscales to 3840x2160 4K
       (0.6667x Quality DLSS/FSR) with Full Ray Tracing & Ultra assets.

IN-GAME HOTKEYS
----------------------------------------------------------------------
  F9   Toggle Performance / VRAM / Upscaler Overlay
  F10  Open live Settings Menu (Upscaler, Frame Gen, Ray Tracing, FPS)
  F7   Toggle First-Person Mode

COMMAND-LINE USAGE
----------------------------------------------------------------------
  ButterCreme-FullNative-Launcher.bat -Preset seriesx
  ButterCreme-FullNative-Launcher.bat -Preset maxfps -PipelineMode fast
  ButterCreme-FullNative-Launcher.bat -Text
  powershell -File bin\get-build.ps1 -Action list
  powershell -File bin\get-build.ps1 -Action install -Channel release -Tag latest
  powershell -File bin\get-dlls.ps1 -Packs auto
