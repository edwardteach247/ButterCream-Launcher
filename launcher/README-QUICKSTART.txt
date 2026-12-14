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

GRAPHICS PRESETS (SCROLLABLE IN STEP 4)
----------------------------------------------------------------------
  1. Max FPS
       Series S profile, 1280x720, 0.333x upscaling, 144 FPS cap.
  2. Balanced (1440p)
       Series X profile, 2560x1440, 0.58x Balanced DLSS/FSR, 60 FPS cap.
  3. Standard Series S
       Standard Xbox Series S profile (lighter RT/GI/shadows, Auto DLSS/FSR).
  4. Standard Series X
       Standard Xbox Series X defaults with automatic DLSS / FSR.
  5. Max Settings (1440p Upscaled to 4K)
       Renders internally at 2560x1440 and upscales to 3840x2160 4K
       (0.6667x Quality DLSS/FSR) with Full Ray Tracing & Ultra assets.
  6. Use In-Game Menu Selections (Unlocked F10)
       Launches with NO --console lock and NO preset graphics env locks!
       Every F10 option (including Console Profile Series X / Series S,
       resolution, upscaler, RT, and themes) is editable inside F10 and
       remembered automatically across F10 -> System -> Restart and
       future Launcher sessions via data\7952987A\settings.ini.

IN-GAME HOTKEYS
----------------------------------------------------------------------
  F9   Toggle Performance / VRAM / Upscaler Overlay
  F10  Open live Settings Menu (Upscaler, Frame Gen, Ray Tracing, FPS, Population)
  F7   Toggle First-Person Mode

CUSTOM ENVIRONMENT OVERRIDES (UPDATE-SAFE)
----------------------------------------------------------------------
Create either file in the launcher root folder (next to this readme)
to apply custom tweaks that survive all launcher and build updates:
  - user.env  : KEY=VALUE lines (put # or ; comments on their own line;
                leave value empty like LARP_REFLEX= to unset a preset var)
  - user.ps1  : PowerShell script dot-sourced right before launching larp

OFFLINE SHADER PRECOMPILATION & PRIOR-INSTALL CARRY-OVER
----------------------------------------------------------------------
  - Use "Precompile Shaders..." in Step 5 to warm used pipelines offline
    before launching (`larp.exe precompile --used-only --progress`).
  - Use "Advanced / Tuning..." -> "Carry Over Prior Install..." to
    migrate saves, shader cache, controls, and user overrides from an
    older ButterCreme folder without losing anything.

COMMAND-LINE USAGE
----------------------------------------------------------------------
  ButterCreme-FullNative-Launcher.bat -Preset seriesx
  ButterCreme-FullNative-Launcher.bat -Preset maxfps -PipelineMode fast
  ButterCreme-FullNative-Launcher.bat -Text
  powershell -File bin\get-build.ps1 -Action list
  powershell -File bin\get-build.ps1 -Action install -Channel release -Tag latest
  powershell -File bin\get-dlls.ps1 -Packs auto
