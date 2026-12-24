======================================================================
  ButterCream - Portable Launcher Quick Start
======================================================================

This tiny portable launcher downloads ButterCream builds directly from
GitHub, manages versions and rollback, fetches official SDK DLLs on
demand, handles player profiles and saves, runs optional mods via
VIper, and packages diagnostics when troubleshooting.

FIRST-TIME SETUP (FRESH PC)
----------------------------------------------------------------------
1. Unzip this folder anywhere on your PC (avoid C:\Program Files).
2. Double-click:
     ButterCream-Launcher.bat
   (Existing installs updating in-place keep working automatically;
   use the green "Update" button or Desktop shortcut to stay current.)
3. Tab 1 - Setup & Req:
     - Step 1 (Game Build): Click "Versions & Download...", choose a
       release (Latest recommended), and click "Install Normal Build".
       ("Prewarm pipelines after update?" is ON by default.)
     - Step 2 (Game Files): Click "Browse Folder..." and point to your
       unpacked v1.0.2.1 game files containing:
         - game_scarlett_master.exe
         - data\ttdb\graphics\ttdb_graphics.ttpf
     - Step 3 (Runtime DLLs): Click "Download / Manage DLLs..." to
       fetch D3D12 Agility SDK, DXC, NVIDIA DLSS, and AMD FSR/XeSS from
       official public sources (or place them in bin\ and click
       "Check Again").
     - System Checks & Boosts: Click "System Check & 1-Click Fixes..."
       for Resizable BAR/SAM, Developer Mode, HAGS, Pagefile, TDR,
       Xbox Game Bar, and "Restore PC Defaults" (returns PC settings
       changed by the launcher back to your saved baseline / defaults).
       NOTE (Windows 10 / pre-24H2): Turn ON Windows Developer Mode
       (1-click, no reboot) so ButterCream can unlock ReBAR GPU_UPLOAD
       direct VRAM heaps via Agility SDK 1.620 - massive boost!
     - NVIDIA GPUs (first time): Click "Fix NVIDIA Heap" in the
       launcher to raise the shader heap and isolate DXCache (helps
       prevent 0x887A0005 crashes).
4. Optional: Check "Always open directly to Play & Settings" at the
   bottom of Tab 1 once setup is complete.
5. Go to Tab 2 (Play & Settings), pick a preset + shader mode, and
   click LAUNCH GAME!

LAUNCHER LAYOUT (4 TABS + TOP BAR + FOOTER)
----------------------------------------------------------------------
  Top Bar:
    - Support Us (Ko-fi) : Optional donation link.
    - Play Report        : Quick no-zip GitHub report (FPS / frame times).
    - Join Fluxer        : Community invite for bug reports & new feature ideas.
    - Saves & Import     : Active saves folder, automatic backups,
                           named save sets, and cross-repo / prior-
                           install save importer.
    - Diag & Fixes       : Unified Diagnostics Hub (Lite Diag flags,
                           Deep Diag install/launch, Safe Mode status
                           & Clear Safe Mode, Common Fixes, Live Logs,
                           and GitHub Bug Reporter with auto-zipping).
    - Get Game Build...  : Install, switch, rollback game builds, and
                           set post-update prewarm / auto-boot options.
    - Launcher Update... : Self-update in place while keeping your
                           game path, builds, DLLs, saves, and prefs.

  Tabs:
    1. Setup & Req        : Build, game files, DLLs, system checks,
                            and first-time save migration card.
    2. Play & Settings    : Scrollable preset picker, live VRAM meter,
                            shader pipeline mode & precompile scope,
                            overlay / GPU / auto-minimize toggles.
    3. Advanced & In-Game : Pre-boot editor for F10 settings.ini,
                            controls editor, HDR calibrator, cache
                            folder & shader cleaner, user.env, and
                            engine-switches.txt.
    4. Mods               : Optional VIper mod manager (privacy ON by
                            default), mod store/local drag-and-drop,
                            and Hotkeys... viewer.

  Footer:
    - PLAYER PROFILE dropdown + Profiles... : Separate saves, keybinds,
      and launcher settings per player (existing saves stay in Default).
    - LAUNCH GAME | v split button          : Launch Normal, Diag Lite,
      or Deep Diag (greyed out when larp-diag.exe is not installed).
      Note: Launcher warns before launching on battery power and shows
      a Safe Mode notice when a previous run exited uncleanly.

GRAPHICS PRESETS (TAB 2 - USER-DEFINED FIRST, LOWEST -> HIGHEST VRAM)
----------------------------------------------------------------------
  1. User-Defined (In-Game Menu Selections)
       No --console or preset graphics env locks; edit every F10 option
       pre-boot in Tab 3 or live in-game via F10 (all choices persist).
  2. UMA Auto Mode (APU / Handheld ONLY)
       For Strix Halo / ROG Ally / Legion Go - not for discrete GPUs.
  3. GTX 1080 / Legacy 1080p (30 FPS)
       Live-profiled GTX 1060/1070/1080 preset: 1920x1080 FSR 0.333x
       Ultra-Perf, Tex -1, 512mb cache, 20% draw, 25% crowd/traffic,
       RT off, low geometry/shadows/grass (use Series S or User-Defined
       for full rendering).
  4. Performance
       Series S, 1920x1080, 0.58x Balanced DLSS/FSR, full textures,
       70% draw, 50% crowd/traffic, half-res refl, 144 FPS cap (matches
       Vodka 'performance' tier without forced Frame Gen).
  5. Standard Series S
       Series S 1080p console profile, Auto DLSS / FSR (great for 8-10 GB).
  6. Balanced (1440p)
       Series X, 2560x1440, 0.667x Quality DLSS/FSR, 80% draw, 75%
       crowd/traffic, full-res refl, 60 FPS cap (matches Vodka 'balanced'
       tier without forced Frame Gen).
  7. Standard Series X
       Series X default profile, Auto DLSS / FSR (12 GB+ baseline).
  8. PS5 Pro Look (50-Option Profile)
       Curated 50-option quality profile (4K Quality on 10+ GB; auto
       1440p + Tex Drop 1 on 8 GB) with unlocked F10 scale.
  9. LARP Ultra (1440p -> 4K)
       Simpler LARP_GRAPHICS=ultra mode: 2560x1440 -> 3840x2160 Quality
       DLSS / FSR, Full RT & reflections, flexible cache & densities.
 10. PCMR Max Settings (4K Native)
       Native 3840x2160, LARP_MAX_SETTINGS=1, BVH ultra+, 150% densities,
       uncapped FPS, no-cap texture cache, Full RT & every tier maxed.
  *  Max FPS (Benchmark): 720p 0.333x Ultra-Perf preset used for
       benchmarking; hidden by default (toggle in Tab 3 -> Tools &
       System, or launch via -Preset maxfps).

SHADER PIPELINE MODES & OFFLINE PRECOMPILE
----------------------------------------------------------------------
  - Pre-compile at boot (Recommended) : Warms drawn graphics + compute
    so gameplay stays smooth (wait for the top bar to reach 100%).
  - Fast Mode                         : Faster boot, stutters in-game.
  - Scope: Full Catalog (~94k, Recommended - fastest way to smooth,
    stutter-free play) vs Used Only (~7k, quicker up front, may hitch
    in new areas). "Precompile Shaders..." warms pipelines offline.

DIAGNOSTICS & DEBUGGING (ONLY WHEN NEEDED)
----------------------------------------------------------------------
  - Diag Lite (recommended first): Uses the normal build with optional
    stutter / GPU crash / hang toggles saved in Diag & Fixes.
  - Deep Diag (only if requested): Install bin\larp-diag.exe from
    Get Game Build... / Diag & Fixes (~35-45% extra CPU overhead;
    always switch back to Normal for regular play & FPS benchmarks).
  - Every Lite/Deep Diag run auto-zips logs in the background (split
    under 25 MB if large, with your Windows username scrubbed) and can
    open a pre-filled GitHub issue directly from the Bug Reporter.

IN-GAME HOTKEYS
----------------------------------------------------------------------
  F9   Toggle Performance / VRAM / Upscaler Overlay
  F10  Open live Settings Menu (also Xbox/PS/Home or LB+RB+Select)
  F7   Toggle First-Person Mode
  Start+Select (View+Menu)  VIper Mod Menu (when VIper is enabled)

UPDATE-SAFE CUSTOM OVERRIDES
----------------------------------------------------------------------
  - user.env                : KEY=VALUE overrides in launcher root
                              (# comments; empty value unsets a var).
  - bin\engine-switches.txt : Persistent KEY=VALUE / KEY=0 switches
                              for Play, Precompile, GPU pin & Diag.
  - user.ps1                : Optional PowerShell hook dot-sourced
                              right before launching larp.

COMMUNITY & FEEDBACK (FLUXER)
----------------------------------------------------------------------
  Join us on Fluxer with bug reports or to discuss new features:
    https://fluxer.gg/umf5T7Qd

COMMAND-LINE USAGE
----------------------------------------------------------------------
  ButterCream-Launcher.bat -Preset seriesx
  ButterCream-Launcher.bat -Preset maxfps -PipelineMode fast
  ButterCream-Launcher.bat -Text
  powershell -File bin\get-build.ps1 -Action list
  powershell -File bin\get-build.ps1 -Action install -Channel release -Tag latest
  powershell -File bin\get-dlls.ps1 -Packs auto
