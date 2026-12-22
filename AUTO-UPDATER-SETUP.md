# ButterCream Launcher — Auto-Updater & Release Publishing Guide

The portable launcher is configured out of the box to check for self-updates at:

- **Launcher Repository (primary):** `https://github.com/edwardteach247/ButterCream-Launcher`
- **Launcher Mirror (auto-failover on 404):** `https://git.gtahub.st/edwearteach247/ButterCream_Launcher`
- **Auto-Update Manifest URL (zero-rate-limit):**
  `https://github.com/edwardteach247/ButterCream-Launcher/releases/latest/download/launcher-manifest.json`
- **Game Releases Repository (primary):** `https://github.com/edwardteach247/ButterCream`
- **Game Releases Mirror (auto-failover on 404):** `https://git.gtahub.st/edwearteach247/ButterCream`

If GitHub returns `404` or is unreachable, the launcher automatically fails over to the Forgejo mirror (`fallbackLauncherRepos` / `fallbackGameRepos` in `launcher\bin\launcher-config.json`), including Forgejo REST API fallback if direct `/releases/latest/download/` is unavailable. Signature failures (`manifestPublicKey` mismatch) fail closed and **never** fall over. If no standalone launcher release exists, the launcher also falls back to the game repo's latest `manifest.json` (`assets.launcher`).

---

## 1. One-Time Setup Checklist (Right Now)

To make the auto-updater live for users on `https://github.com/edwardteach247/ButterCream-Launcher`:

1. **Keep the GitHub repository Public.**
   The launcher downloads from public GitHub Release URLs without requiring users to log in or provide a GitHub token (and avoids the 60 req/hr GitHub REST API rate limit).
2. **Publish your initial baseline release (`v2.2.0`)** using the steps in Section 2 below.
   - Until at least one **non-prerelease** GitHub Release exists on `edwardteach247/ButterCream-Launcher`, `/releases/latest/download/launcher-manifest.json` returns HTTP `404`.
3. **Share `ButterCreme-Launcher.zip`** (~90 KB) from that release (or from your game release on `edwardteach247/ButterCream`) with users.

---

## 2. How to Publish a Launcher Update (1 Command — Recommended)

Whenever you change files under `launcher\` and want existing users to auto-update, run **`Release-Launcher.cmd`** from `<WORKSPACE>\ButterCream-Launcher\`:

```powershell
# Auto-bumps SemVer if current version is already released, AST-checks all scripts,
# runs launcher.ps1 -SelfTest, commits, tags vX.Y.Z, packages ButterCreme-Launcher.zip + launcher-manifest.json,
# pushes main --follow-tags, and publishes the --latest GitHub Release via gh:
.\Release-Launcher.cmd -Highlights "Summary of UI/QoL change 1; Fix 2"

# Minor bump (e.g. 2.2.0 -> 2.3.0) or explicit version:
.\Release-Launcher.cmd -Bump minor -Highlights "New feature" -Credits "repo/author"

# Preview without modifying anything:
.\Release-Launcher.cmd -Highlights "Preview" -DryRun
```

*(Need to do it manually instead of via `Release-Launcher.cmd`? Follow Steps A–D below.)*

### Manual Fallback — Step A: Bump `launcherVersion`
Edit `launcher\bin\launcher-config.json` and increment `launcherVersion` using Semantic Versioning (`MAJOR.MINOR.PATCH`), for example `"2.2.0"` -> `"2.2.1"` or `"2.3.0"`:

```json
{
  "launcherVersion": "2.2.1",
  "gameRepo": "edwardteach247/ButterCream",
  "launcherRepo": "edwardteach247/ButterCream-Launcher",
  "fallbackGameRepos": ["https://git.gtahub.st/edwearteach247/ButterCream"],
  "fallbackLauncherRepos": ["https://git.gtahub.st/edwearteach247/ButterCream_Launcher"],
  "launcherManifestUrl": "",
  "manifestPublicKey": ""
}
```

> **Important:** The auto-updater only prompts/enables **Update & Restart Launcher** when `launcherVersion` in the published `launcher-manifest.json` is **strictly higher** (SemVer) than the user's installed `launcherVersion`.

### Step B — Commit & Push Your Changes
```powershell
git add -A
git commit -m "chore(launcher): bump to v2.2.1"
git tag -a v2.2.1 -m "ButterCream Launcher v2.2.1"
git push origin main --follow-tags
```

### Step C — Package the Standalone Launcher Update (~1 second)
Run `Package-Launcher-Update.bat` from this repo:

```powershell
.\Package-Launcher-Update.bat -Tag v2.2.1 -Notes "Short summary of what changed in v2.2.1" -NoPause
```

*(If you are doing a full game + launcher release, `Package-ButterCream-Release.bat -Tag 1.5.0` ALSO produces the exact same `launcher-manifest.json` and `ButterCreme-Launcher.zip` inside `ButterCream-Release-Packages\1.5.0\`.)*

This creates `<WORKSPACE>\ButterCream-Release-Packages\launcher-v2.2.1\` containing:
- `ButterCreme-Launcher.zip`
- `launcher-manifest.json` (contains `launcherVersion`, `file`, `sizeBytes`, `sha256`, and `notes`)
- `launcher-manifest.json.sig` *(only if you pass `-SigningKeyPath`; see Section 4)*
- `UPLOAD-LAUNCHER-TO-GITHUB.txt`
- `launcher-unpacked\` *(ready-to-run copy for local testing)*

### Step D — Create the GitHub Release on `ButterCream-Launcher`
1. Open: `https://github.com/edwardteach247/ButterCream-Launcher/releases/new?tag=v2.2.1`
2. Enter Release Title (e.g. `ButterCream Launcher v2.2.1`) and paste your notes.
3. **Drag and drop BOTH of these files (do NOT rename them!):**
   - `launcher-manifest.json`
   - `ButterCreme-Launcher.zip`
   - *(Plus `launcher-manifest.json.sig` if using ECDSA manifest signing.)*
4. **CRITICAL:** Make sure **"Set as the latest release"** is **CHECKED** and **"Set as a pre-release"** is **UNCHECKED**.
   GitHub's `/releases/latest/download/...` endpoint **ignores** Drafts and Pre-releases.
5. Click **Publish release**.

### What Users See Automatically
- On startup, the launcher performs a silent, non-blocking background check against `https://github.com/edwardteach247/ButterCream-Launcher/releases/latest/download/launcher-manifest.json`.
- If a newer version is published, the top-right **`Launcher Update...`** button turns green and changes to **`Update v2.2.1!`**.
- Clicking it opens the Self-Update dialog showing release notes and **Update & Restart Launcher**.
- The updater downloads `ButterCreme-Launcher.zip`, verifies its **SHA-256** (and optional ECDSA signature), stages an unlocked helper in `%TEMP%`, atomically swaps only launcher-owned files (with full rollback on error), preserves all user state (`game-dir.txt`, `launcher-prefs.json`, `user.env`, `user.ps1`, `bin\larp.exe`, `bin\larp-diag.exe`, SDK DLLs, `data\`, `cache\`, `logs\`), and relaunches cleanly.

---

## 3. Testing an Auto-Update Locally Before Uploading

Before publishing to GitHub, you can test the entire update flow offline using a local packaged folder:

```powershell
# 1. Check what the updater sees in your freshly packaged folder:
powershell -NoProfile -ExecutionPolicy Bypass -File .\launcher\bin\get-build.ps1 `
  -Action check-launcher-update `
  -LocalSource "<WORKSPACE>\ButterCream-Release-Packages\launcher-v2.2.1"

# 2. Or test an unpacked older copy directly via GUI:
#    Open the older launcher -> Launcher Update... (or Versions -> Check Launcher Update)
#    or run:
powershell -NoProfile -ExecutionPolicy Bypass -File <older-launcher>\bin\get-build.ps1 `
  -Action update-launcher `
  -LocalSource "<WORKSPACE>\ButterCream-Release-Packages\launcher-v2.2.1"
```

---

## 4. Optional: Enabling Cryptographic Manifest Signing (Windows CNG ECDSA-P256)

By default, updates are verified by **HTTPS + SHA-256 checksum** from `launcher-manifest.json` / `manifest.json`. If you also want tamper-proof cryptographic signing so the launcher **rejects** any unsigned or modified manifest:

### One-Time Keypair Generation (Keep Private Key OUT of Git!)
Run once in PowerShell on your private build machine:

```powershell
$keyDir = "$env:USERPROFILE\.buttercreme-keys"
New-Item -ItemType Directory -Path $keyDir -Force | Out-Null

$p = New-Object System.Security.Cryptography.CngKeyCreationParameters
$p.ExportPolicy = [System.Security.Cryptography.CngExportPolicies]::AllowPlaintextExport
$k = [System.Security.Cryptography.CngKey]::Create([System.Security.Cryptography.CngAlgorithm]::ECDsaP256, $null, $p)

$privB64 = [System.Convert]::ToBase64String($k.Export([System.Security.Cryptography.CngKeyBlobFormat]::EccPrivateBlob))
$pubB64  = [System.Convert]::ToBase64String($k.Export([System.Security.Cryptography.CngKeyBlobFormat]::EccPublicBlob))
$k.Dispose()

[System.IO.File]::WriteAllText("$keyDir\manifest-sign-private.b64", $privB64)
[System.IO.File]::WriteAllText("$keyDir\manifest-sign-public.b64",  $pubB64)
Write-Host "Public key (paste into launcher\bin\launcher-config.json -> manifestPublicKey):"
Write-Host $pubB64
```

1. **NEVER commit `manifest-sign-private.b64` to git** — store it safely outside the repo (and back it up offline).
2. Paste the public key string into `"manifestPublicKey"` in `launcher\bin\launcher-config.json`.
3. Set `$env:BUTTERCREME_MANIFEST_SIGN_KEY = "$env:USERPROFILE\.buttercreme-keys\manifest-sign-private.b64"` (or pass `-SigningKeyPath`) whenever you run `Package-Launcher-Update.bat` or `Package-ButterCream-Release.bat`.
4. Upload the generated `.sig` files (`launcher-manifest.json.sig` / `manifest.json.sig`) alongside the JSON manifests on every GitHub Release.

---

## 5. Troubleshooting Quick Reference

| Symptom | Cause & Fix |
| --- | --- |
| `No published launcher release with launcher-manifest.json on edwardteach247/ButterCream-Launcher yet` | No non-prerelease GitHub Release exists yet, OR `launcher-manifest.json` was not attached to the latest release. Publish a release with **Set as the latest release** checked and both files attached. |
| Auto-updater says **"Your launcher is up to date"** after publishing | You forgot to bump `"launcherVersion"` in `launcher\bin\launcher-config.json` before packaging, OR the new release was marked as a **Pre-release** / **Draft**. |
| `Launcher update SHA-256 mismatch!` | You re-zipped `ButterCreme-Launcher.zip` manually after generating `launcher-manifest.json`, or uploaded an older `launcher-manifest.json` with a newer zip. Always upload the pair generated together in the same output folder. |
| `404` when downloading the zip | The zip asset on GitHub was renamed. It must match `"file": "ButterCreme-Launcher.zip"` inside `launcher-manifest.json` exactly. |
| Users on older v2.0–v2.2.0 copies had `launcherRepo: ""` | Those older copies automatically fall back to `edwardteach247/ButterCream`'s latest release `manifest.json` (`assets.launcher`). Once they update to a build with `launcherRepo: "edwardteach247/ButterCream-Launcher"` stamped in `launcher-config.json`, they switch permanently to `ButterCream-Launcher` for all future updates! |
