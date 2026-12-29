use futures_util::StreamExt;
use serde::Serialize;
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use tauri::{AppHandle, Emitter};
use zip::ZipArchive;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadProgressEvent {
    pub id: String,
    pub label: String,
    pub downloaded_bytes: u64,
    pub total_bytes: Option<u64>,
    pub stage: String, // "downloading" | "verifying" | "extracting" | "done" | "error"
    pub message: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DllPackStatus {
    pub id: String,
    pub name: String,
    pub description: String,
    pub required: bool,
    pub installed: bool,
    pub files_present: Vec<String>,
    pub files_missing: Vec<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ShaderAbiInfo {
    pub ok: bool,
    pub fingerprint: String,
    pub summary: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LauncherUpdateInfo {
    pub current_version: String,
    pub latest_version: String,
    pub update_available: bool,
    pub url: String,
}

/// Calls `larp.exe shader-abi --json` cleanly without console window.
pub fn check_shader_abi(root: &Path) -> ShaderAbiInfo {
    let Some(exe) = installed_game_exe(root) else {
        return ShaderAbiInfo {
            ok: false,
            fingerprint: String::new(),
            summary: "No game executable installed".to_string(),
        };
    };
    let mut cmd = std::process::Command::new(&exe);
    cmd.args(["shader-abi", "--json"]);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        cmd.creation_flags(0x0800_0000);
    }
    match cmd.output() {
        Ok(out) if out.status.success() => {
            if let Ok(v) = serde_json::from_slice::<serde_json::Value>(&out.stdout) {
                let fp = v
                    .get("fingerprint")
                    .or_else(|| v.get("abi"))
                    .or_else(|| v.get("hash"))
                    .and_then(|x| x.as_str())
                    .unwrap_or("")
                    .to_string();
                return ShaderAbiInfo {
                    ok: true,
                    fingerprint: fp.chars().take(16).collect(),
                    summary: if fp.is_empty() {
                        "ABI query OK".to_string()
                    } else {
                        format!("ABI {}", fp.chars().take(12).collect::<String>())
                    },
                };
            }
            ShaderAbiInfo {
                ok: true,
                fingerprint: String::new(),
                summary: "ABI OK".to_string(),
            }
        }
        _ => ShaderAbiInfo {
            ok: false,
            fingerprint: String::new(),
            summary: "Unavailable".to_string(),
        },
    }
}

pub async fn check_launcher_update() -> Result<LauncherUpdateInfo, String> {
    let client = http_client()?;
    let cur = env!("CARGO_PKG_VERSION").to_string();
    let url = "https://github.com/edwardteach247/ButterCream-Launcher/releases/latest/download/launcher-manifest.json";
    let resp = client.get(url).send().await.map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("HTTP {}", resp.status()));
    }
    let v: serde_json::Value = resp.json().await.map_err(|e| e.to_string())?;
    let latest = v
        .get("launcherVersion")
        .or_else(|| v.get("version"))
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .to_string();
    Ok(LauncherUpdateInfo {
        update_available: !latest.is_empty() && latest != cur,
        current_version: cur,
        latest_version: latest,
        url: "https://github.com/edwardteach247/ButterCream-Launcher/releases/latest".to_string(),
    })
}

#[derive(Debug, Clone, Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct GameReleaseInfo {
    pub tag: String,
    pub source: String,
    pub installed_tag: String,
    pub installed_exe: String,
    pub asset_file: String,
    pub asset_sha256: String,
    pub asset_size_mb: f64,
    pub download_url: String,
}

fn emit_progress(
    app: &AppHandle,
    id: &str,
    label: &str,
    downloaded: u64,
    total: Option<u64>,
    stage: &str,
    message: &str,
) {
    let _ = app.emit(
        "download-progress",
        DownloadProgressEvent {
            id: id.to_string(),
            label: label.to_string(),
            downloaded_bytes: downloaded,
            total_bytes: total,
            stage: stage.to_string(),
            message: message.to_string(),
        },
    );
}

fn http_client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .user_agent("ButterCream-Launcher-Next/3.0")
        .build()
        .map_err(|e| e.to_string())
}

fn sha256_hex_file(path: &Path) -> Result<String, String> {
    let mut f = std::fs::File::open(path).map_err(|e| e.to_string())?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 65_536];
    loop {
        let n = f.read(&mut buf).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(hasher
        .finalize()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect::<String>())
}

fn has_pe_magic(path: &Path) -> bool {
    let Ok(mut f) = std::fs::File::open(path) else {
        return false;
    };
    let mut m = [0u8; 2];
    f.read_exact(&mut m).is_ok() && &m == b"MZ"
}

pub fn check_dll_packs(root: &Path) -> Vec<DllPackStatus> {
    let bin = root.join("bin");
    let specs: Vec<(&str, &str, &str, bool, Vec<PathBuf>)> = vec![
        (
            "d3d12",
            "D3D12 Agility SDK 1.621.0",
            "Core DirectX 12 runtime (required on Win10/11)",
            true,
            vec![bin.join("D3D12").join("D3D12Core.dll")],
        ),
        (
            "dxc",
            "Microsoft DXC Optimizer",
            "dxcompiler.dll + dxil.dll shader compiler",
            true,
            vec![bin.join("dxcompiler.dll"), bin.join("dxil.dll")],
        ),
        (
            "dlss",
            "NVIDIA DLSS / FG / RR",
            "nvngx_dlss, nvngx_dlssg & nvngx_dlssd (RTX GPUs)",
            false,
            vec![
                bin.join("dlss").join("nvngx_dlss.dll"),
                bin.join("dlss").join("nvngx_dlssg.dll"),
                bin.join("dlss").join("nvngx_dlssd.dll"),
            ],
        ),
        (
            "fsr",
            "AMD FidelityFX FSR 3.1/4",
            "Upscaler, Frame Gen & Ray Regeneration denoiser",
            false,
            vec![
                bin.join("fsr").join("amd_fidelityfx_loader_dx12.dll"),
                bin.join("fsr").join("amd_fidelityfx_upscaler_dx12.dll"),
                bin.join("fsr").join("amd_fidelityfx_framegeneration_dx12.dll"),
                bin.join("fsr").join("amd_fidelityfx_denoiser_dx12.dll"),
            ],
        ),
        (
            "skodar",
            "NVIDIA Streamline (Skodar FG)",
            "sl.interposer, sl.common, sl.dlss_g, sl.reflex, sl.pcl",
            false,
            vec![
                bin.join("streamline").join("sl.interposer.dll"),
                bin.join("streamline").join("sl.dlss_g.dll"),
            ],
        ),
        (
            "xess",
            "Intel XeSS SDK",
            "libxess, libxess_fg & libxell (any DX12 GPU)",
            false,
            vec![
                bin.join("xess").join("libxess.dll"),
                bin.join("xess").join("libxess_fg.dll"),
                bin.join("xess").join("libxell.dll"),
            ],
        ),
        (
            "dittosr",
            "DittoSR (3rd-party)",
            "Alternative upscaler & Frame Gen for any DX12 GPU",
            false,
            vec![
                bin.join("dittosr").join("amd_fidelityfx_dx12.dll"),
                bin.join("dittosr").join("dittosr.ini"),
            ],
        ),
        (
            "sdl3",
            "SDL3 3.4.22 (Pinned SHA-256)",
            "DualSense, DualShock 4 & gamepad runtime",
            false,
            vec![bin.join("SDL3.dll")],
        ),
        (
            "mfg",
            "MFG-Unlocker (Opt-in MIT)",
            "Verified via SHA256SUMS.txt (MFGUnlocker.dll only)",
            false,
            vec![bin.join("mfg").join("MFGUnlocker.dll")],
        ),
    ];

    specs
        .into_iter()
        .map(|(id, name, desc, req, files)| {
            let mut present = Vec::new();
            let mut missing = Vec::new();
            for f in files {
                let leaf = f
                    .file_name()
                    .map(|s| s.to_string_lossy().to_string())
                    .unwrap_or_default();
                if f.is_file() && f.metadata().map(|m| m.len() > 256).unwrap_or(false) {
                    present.push(leaf);
                } else {
                    missing.push(leaf);
                }
            }
            let installed = missing.is_empty();
            DllPackStatus {
                id: id.to_string(),
                name: name.to_string(),
                description: desc.to_string(),
                required: req,
                installed,
                files_present: present,
                files_missing: missing,
            }
        })
        .collect()
}

async fn download_to_file(
    app: &AppHandle,
    id: &str,
    label: &str,
    url: &str,
    dest: &Path,
    expected_sha256: Option<&str>,
) -> Result<(), String> {
    if !url.starts_with("https://") {
        return Err(format!("Refusing non-HTTPS URL: {url}"));
    }
    if let Some(parent) = dest.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let client = http_client()?;
    let resp = client.get(url).send().await.map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("Download HTTP {} for {label}", resp.status()));
    }
    let total = resp.content_length();
    let part = dest.with_extension("part");
    let mut file = std::fs::File::create(&part).map_err(|e| e.to_string())?;
    let mut stream = resp.bytes_stream();
    let mut got = 0u64;
    let mut last_emit = 0u64;

    while let Some(chunk) = stream.next().await {
        let bytes = chunk.map_err(|e| e.to_string())?;
        file.write_all(&bytes).map_err(|e| e.to_string())?;
        got += bytes.len() as u64;
        if got - last_emit >= 256 * 1024 || total == Some(got) {
            last_emit = got;
            emit_progress(app, id, label, got, total, "downloading", "Downloading...");
        }
    }
    file.flush().map_err(|e| e.to_string())?;
    drop(file);

    if let Some(want) = expected_sha256.filter(|s| !s.trim().is_empty()) {
        emit_progress(app, id, label, got, total, "verifying", "Verifying SHA-256...");
        let actual = sha256_hex_file(&part)?;
        if !actual.eq_ignore_ascii_case(want.trim()) {
            let _ = std::fs::remove_file(&part);
            return Err(format!("SHA-256 mismatch for {label}: expected {want}, got {actual}"));
        }
    }

    std::fs::rename(&part, dest).or_else(|_| {
        let c = std::fs::copy(&part, dest);
        let _ = std::fs::remove_file(&part);
        c.map(|_| ()).map_err(|e| e.to_string())
    })
}

fn extract_mapped_entries(zip_path: &Path, map: &[(&str, PathBuf)]) -> Result<usize, String> {
    let f = std::fs::File::open(zip_path).map_err(|e| e.to_string())?;
    let mut za = ZipArchive::new(f).map_err(|e| e.to_string())?;
    let mut extracted = 0usize;
    for i in 0..za.len() {
        let mut ent = za.by_index(i).map_err(|e| e.to_string())?;
        let norm = ent.name().replace('\\', "/");
        for (want_suffix, dst) in map {
            if norm.eq_ignore_ascii_case(want_suffix)
                || norm
                    .to_ascii_lowercase()
                    .ends_with(&format!("/{}", want_suffix.to_ascii_lowercase()))
            {
                if let Some(parent) = dst.parent() {
                    std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
                }
                let mut buf = Vec::new();
                ent.read_to_end(&mut buf).map_err(|e| e.to_string())?;
                std::fs::write(dst, &buf).map_err(|e| e.to_string())?;
                extracted += 1;
            }
        }
    }
    Ok(extracted)
}

async fn latest_github_asset(repo: &str, suffix: &str, fallback: &str) -> String {
    let Ok(client) = http_client() else {
        return fallback.to_string();
    };
    let url = format!("https://api.github.com/repos/{repo}/releases/latest");
    if let Ok(resp) = client.get(&url).send().await {
        if let Ok(v) = resp.json::<serde_json::Value>().await {
            if let Some(assets) = v.get("assets").and_then(|a| a.as_array()) {
                for a in assets {
                    let name = a.get("name").and_then(|n| n.as_str()).unwrap_or("");
                    let dl = a
                        .get("browser_download_url")
                        .and_then(|u| u.as_str())
                        .unwrap_or("");
                    if name.to_ascii_lowercase().ends_with(suffix) && dl.starts_with("https://") {
                        return dl.to_string();
                    }
                }
            }
        }
    }
    fallback.to_string()
}

pub async fn install_dll_pack(app: AppHandle, root: PathBuf, pack_id: String) -> Result<String, String> {
    let bin = root.join("bin");
    let tmp = root.join("tmp").join("dll-dl");
    std::fs::create_dir_all(&tmp).map_err(|e| e.to_string())?;
    let pid = pack_id.trim().to_ascii_lowercase();

    let res: Result<String, String> = match pid.as_str() {
        "d3d12" => {
            let z = tmp.join("agility-1.621.0.nupkg");
            download_to_file(
                &app,
                "d3d12",
                "D3D12 Agility SDK 1.621.0",
                "https://api.nuget.org/v3-flatcontainer/microsoft.direct3d.d3d12/1.621.0/microsoft.direct3d.d3d12.1.621.0.nupkg",
                &z,
                None,
            )
            .await?;
            emit_progress(&app, "d3d12", "D3D12 Agility SDK 1.621.0", 0, None, "extracting", "Extracting...");
            let core_dst = bin.join("D3D12").join("D3D12Core.dll");
            let n = extract_mapped_entries(
                &z,
                &[
                    ("build/native/bin/x64/D3D12Core.dll", core_dst.clone()),
                    ("build/native/bin/x64/d3d12SDKLayers.dll", bin.join("D3D12").join("d3d12SDKLayers.dll")),
                    ("LICENSE.txt", bin.join("D3D12").join("microsoft-d3d12-license.txt")),
                ],
            )?;
            let _ = std::fs::remove_file(&z);
            if n == 0 || !has_pe_magic(&core_dst) {
                return Err("D3D12Core.dll failed PE verification after extract.".to_string());
            }
            Ok("Installed D3D12 Agility SDK 1.621.0.".to_string())
        }
        "dxc" => {
            let url = latest_github_asset(
                "microsoft/DirectXShaderCompiler",
                ".zip",
                "https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.10.2611/dxc_2026_11_26.zip",
            )
            .await;
            let z = tmp.join("dxc.zip");
            download_to_file(&app, "dxc", "Microsoft DXC", &url, &z, None).await?;
            emit_progress(&app, "dxc", "Microsoft DXC", 0, None, "extracting", "Extracting...");
            let dst = bin.join("dxcompiler.dll");
            extract_mapped_entries(
                &z,
                &[
                    ("bin/x64/dxcompiler.dll", dst.clone()),
                    ("bin/x64/dxil.dll", bin.join("dxil.dll")),
                ],
            )?;
            let _ = std::fs::remove_file(&z);
            if !has_pe_magic(&dst) {
                return Err("dxcompiler.dll failed PE check.".to_string());
            }
            Ok("Installed Microsoft DXC.".to_string())
        }
        "dlss" => {
            let dlss_dir = bin.join("dlss");
            for (name, label) in [
                ("nvngx_dlss.dll", "DLSS Super Resolution"),
                ("nvngx_dlssg.dll", "DLSS Frame Generation"),
                ("nvngx_dlssd.dll", "DLSS Ray Reconstruction"),
            ] {
                let dst = dlss_dir.join(name);
                let url = format!("https://github.com/NVIDIA/DLSS/raw/main/lib/Windows_x86_64/rel/{name}");
                download_to_file(&app, "dlss", label, &url, &dst, None).await?;
                if !has_pe_magic(&dst) {
                    return Err(format!("{name} failed PE header check."));
                }
            }
            Ok("Installed NVIDIA DLSS / FG / RR DLLs.".to_string())
        }
        "fsr" => {
            let fsr_dir = bin.join("fsr");
            let base = "https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/raw/main/Kits/FidelityFX/signedbin/";
            for name in [
                "amd_fidelityfx_loader_dx12.dll",
                "amd_fidelityfx_upscaler_dx12.dll",
                "amd_fidelityfx_framegeneration_dx12.dll",
                "amd_fidelityfx_denoiser_dx12.dll",
            ] {
                let dst = fsr_dir.join(name);
                download_to_file(&app, "fsr", name, &format!("{base}{name}"), &dst, None).await?;
                if !has_pe_magic(&dst) {
                    return Err(format!("{name} failed PE header check."));
                }
            }
            Ok("Installed AMD FidelityFX FSR 3.1/4 DLLs.".to_string())
        }
        "skodar" => {
            let url = latest_github_asset(
                "NVIDIA-RTX/Streamline",
                ".zip",
                "https://github.com/NVIDIA-RTX/Streamline/releases/download/v2.14.16/streamline-sdk-v2.14.16.zip",
            )
            .await;
            let z = tmp.join("streamline.zip");
            download_to_file(&app, "skodar", "NVIDIA Streamline SDK", &url, &z, None).await?;
            emit_progress(&app, "skodar", "NVIDIA Streamline SDK", 0, None, "extracting", "Extracting...");
            let sld = bin.join("streamline");
            extract_mapped_entries(
                &z,
                &[
                    ("bin/x64/sl.interposer.dll", sld.join("sl.interposer.dll")),
                    ("bin/x64/sl.common.dll", sld.join("sl.common.dll")),
                    ("bin/x64/sl.dlss_g.dll", sld.join("sl.dlss_g.dll")),
                    ("bin/x64/sl.reflex.dll", sld.join("sl.reflex.dll")),
                    ("bin/x64/sl.pcl.dll", sld.join("sl.pcl.dll")),
                ],
            )?;
            let _ = std::fs::remove_file(&z);
            Ok("Installed NVIDIA Streamline (Skodar FG).".to_string())
        }
        "xess" => {
            let url = latest_github_asset(
                "intel/xess",
                ".zip",
                "https://github.com/intel/xess/releases/download/v3.0.2/XeSS_SDK_3.0.2.zip",
            )
            .await;
            let z = tmp.join("xess.zip");
            download_to_file(&app, "xess", "Intel XeSS SDK", &url, &z, None).await?;
            emit_progress(&app, "xess", "Intel XeSS SDK", 0, None, "extracting", "Extracting...");
            let xd = bin.join("xess");
            extract_mapped_entries(
                &z,
                &[
                    ("bin/libxess.dll", xd.join("libxess.dll")),
                    ("bin/libxess_fg.dll", xd.join("libxess_fg.dll")),
                    ("bin/libxell.dll", xd.join("libxell.dll")),
                ],
            )?;
            let _ = std::fs::remove_file(&z);
            Ok("Installed Intel XeSS SDK.".to_string())
        }
        "dittosr" => {
            let url = latest_github_asset(
                "Vancete/DittoSR",
                ".zip",
                "https://github.com/Vancete/DittoSR/releases/download/v0.7.1/DittoSR.zip",
            )
            .await;
            let z = tmp.join("dittosr.zip");
            download_to_file(&app, "dittosr", "DittoSR", &url, &z, None).await?;
            let dd = bin.join("dittosr");
            extract_mapped_entries(
                &z,
                &[
                    ("DittoSR/build/amd_fidelityfx_dx12.dll", dd.join("amd_fidelityfx_dx12.dll")),
                    ("DittoSR/dittosr.ini", dd.join("dittosr.ini")),
                ],
            )?;
            let _ = std::fs::remove_file(&z);
            Ok("Installed DittoSR.".to_string())
        }
        "sdl3" => {
            let z = tmp.join("SDL3-3.4.22-win32-x64.zip");
            download_to_file(
                &app,
                "sdl3",
                "SDL3 3.4.22",
                "https://github.com/libsdl-org/SDL/releases/download/release-3.4.22/SDL3-3.4.22-win32-x64.zip",
                &z,
                Some("274a51d063f1e66dc4a529af80e52e5f9de382be3f045b84f0560d76b277f417"),
            )
            .await?;
            let dst = bin.join("SDL3.dll");
            extract_mapped_entries(&z, &[("SDL3.dll", dst.clone())])?;
            let _ = std::fs::remove_file(&z);
            if !has_pe_magic(&dst) {
                return Err("SDL3.dll failed PE check.".to_string());
            }
            Ok("Installed SDL3 3.4.22 (SHA-256 verified).".to_string())
        }
        "mfg" => {
            let sums_path = tmp.join("mfg-SHA256SUMS.txt");
            download_to_file(
                &app,
                "mfg",
                "MFG-Unlocker SHA256SUMS",
                "https://github.com/dashdogy/MFG-Unlocker/releases/latest/download/SHA256SUMS.txt",
                &sums_path,
                None,
            )
            .await?;
            let sums = std::fs::read_to_string(&sums_path).map_err(|e| e.to_string())?;
            let _ = std::fs::remove_file(&sums_path);
            let mut zip_name = String::new();
            let mut zip_sha = String::new();
            for line in sums.lines() {
                let parts: Vec<&str> = line.split_whitespace().collect();
                if parts.len() >= 2 && parts[0].len() == 64 {
                    let fname = parts[1].trim_start_matches('*');
                    if fname.starts_with("MFGUnlocker-") && fname.ends_with(".zip") {
                        zip_sha = parts[0].to_string();
                        zip_name = fname.to_string();
                    }
                }
            }
            if zip_name.is_empty() {
                return Err("SHA256SUMS.txt did not list a MFGUnlocker-*.zip checksum.".to_string());
            }
            let z = tmp.join(&zip_name);
            let url = format!("https://github.com/dashdogy/MFG-Unlocker/releases/latest/download/{zip_name}");
            download_to_file(&app, "mfg", &zip_name, &url, &z, Some(&zip_sha)).await?;
            let dst = bin.join("mfg").join("MFGUnlocker.dll");
            extract_mapped_entries(&z, &[("MFGUnlocker.dll", dst.clone())])?;
            let _ = std::fs::remove_file(&z);
            if !has_pe_magic(&dst) {
                return Err("MFGUnlocker.dll failed PE check.".to_string());
            }
            Ok("Installed MFGUnlocker.dll (SHA-256 verified, no winmm.dll dual-load).".to_string())
        }
        other => Err(format!("Unknown DLL pack: {other}")),
    };

    match &res {
        Ok(msg) => emit_progress(&app, &pid, &pid, 1, Some(1), "done", msg),
        Err(msg) => emit_progress(&app, &pid, &pid, 0, None, "error", msg),
    }
    res
}

pub fn installed_game_exe(root: &Path) -> Option<PathBuf> {
    let bin = root.join("bin");
    for name in ["ButterCream.exe", "larp.exe"] {
        let p = bin.join(name);
        if p.is_file() {
            return Some(p);
        }
    }
    None
}

pub fn installed_build_tag(root: &Path) -> String {
    let ib = root.join("bin").join("installed-builds.json");
    if let Ok(raw) = std::fs::read_to_string(&ib) {
        if let Ok(v) = serde_json::from_str::<serde_json::Value>(raw.strip_prefix('\u{feff}').unwrap_or(&raw)) {
            if let Some(tag) = v
                .get("release")
                .and_then(|r| r.get("tag"))
                .and_then(|t| t.as_str())
            {
                return tag.to_string();
            }
        }
    }
    String::new()
}

/// Checks latest ButterCream release manifest from GitHub + git.gtahub.st mirror failover (NO deep diag build offered!).
pub async fn check_latest_game_release(root: &Path, primary_repo: &str, fallbacks: &[String]) -> Result<GameReleaseInfo, String> {
    let client = http_client()?;
    let installed_tag = installed_build_tag(root);
    let installed_exe = installed_game_exe(root)
        .map(|p| p.file_name().unwrap_or_default().to_string_lossy().to_string())
        .unwrap_or_default();

    let mut candidates: Vec<(String, String, String)> = Vec::new();
    let slug = primary_repo.trim().trim_end_matches('/');
    if !slug.is_empty() {
        candidates.push((
            slug.to_string(),
            format!("https://github.com/{slug}/releases/latest/download/manifest.json"),
            format!("https://github.com/{slug}/releases/latest/download/"),
        ));
    }
    for fb in fallbacks {
        let clean = fb.trim().trim_end_matches('/');
        if clean.starts_with("https://") {
            candidates.push((
                format!("mirror:{clean}"),
                format!("{clean}/releases/latest/download/manifest.json"),
                format!("{clean}/releases/latest/download/"),
            ));
        }
    }

    let mut last_err = String::from("No release mirror configured.");
    for (source, mf_url, base_dl) in candidates {
        match client.get(&mf_url).send().await {
            Ok(resp) if resp.status().is_success() => {
                if let Ok(v) = resp.json::<serde_json::Value>().await {
                    let tag = v
                        .get("tag")
                        .or_else(|| v.get("version"))
                        .and_then(|x| x.as_str())
                        .unwrap_or("latest")
                        .to_string();
                    let rel = v.get("assets").and_then(|a| a.get("release")).or_else(|| v.get("release"));
                    let file = rel
                        .and_then(|r| r.get("file"))
                        .and_then(|x| x.as_str())
                        .unwrap_or("Buttercream-Win11.zip")
                        .to_string();
                    let sha256 = rel
                        .and_then(|r| r.get("sha256"))
                        .and_then(|x| x.as_str())
                        .unwrap_or("")
                        .to_string();
                    let size_mb = rel
                        .and_then(|r| r.get("sizeMb"))
                        .and_then(|x| x.as_f64())
                        .unwrap_or(0.0);
                    let dl_url = format!("{base_dl}{file}");
                    return Ok(GameReleaseInfo {
                        tag,
                        source,
                        installed_tag,
                        installed_exe,
                        asset_file: file,
                        asset_sha256: sha256,
                        asset_size_mb: size_mb,
                        download_url: dl_url,
                    });
                }
            }
            Ok(resp) => last_err = format!("{source}: HTTP {}", resp.status()),
            Err(e) => last_err = format!("{source}: {e}"),
        }
    }
    Err(last_err)
}

pub async fn install_game_release(app: AppHandle, root: PathBuf, info: GameReleaseInfo) -> Result<String, String> {
    let tmp = root.join("tmp").join("build-dl");
    std::fs::create_dir_all(&tmp).map_err(|e| e.to_string())?;
    let zip_path = tmp.join(&info.asset_file);
    let expected = if info.asset_sha256.trim().is_empty() {
        None
    } else {
        Some(info.asset_sha256.as_str())
    };
    download_to_file(&app, "game-build", &info.tag, &info.download_url, &zip_path, expected).await?;

    emit_progress(&app, "game-build", &info.tag, 0, None, "extracting", "Extracting build into bin\\...");
    let f = std::fs::File::open(&zip_path).map_err(|e| e.to_string())?;
    let mut za = ZipArchive::new(f).map_err(|e| e.to_string())?;
    let mut exe_sha = String::new();
    for i in 0..za.len() {
        let mut ent = za.by_index(i).map_err(|e| e.to_string())?;
        if ent.is_dir() {
            continue;
        }
        let Some(rel) = ent.enclosed_name() else {
            return Err("Refusing unsafe path traversal in release zip.".to_string());
        };
        let dst = root.join(rel);
        if let Some(parent) = dst.parent() {
            std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
        }
        let mut buf = Vec::new();
        ent.read_to_end(&mut buf).map_err(|e| e.to_string())?;
        std::fs::write(&dst, &buf).map_err(|e| e.to_string())?;
        let leaf = dst.file_name().unwrap_or_default().to_string_lossy();
        if leaf.eq_ignore_ascii_case("ButterCream.exe") || leaf.eq_ignore_ascii_case("larp.exe") {
            exe_sha = sha256_hex_file(&dst).unwrap_or_default();
        }
    }
    let _ = std::fs::remove_file(&zip_path);

    let bin = root.join("bin");
    std::fs::create_dir_all(&bin).map_err(|e| e.to_string())?;
    let record = serde_json::json!({
        "release": {
            "tag": info.tag,
            "file": info.asset_file,
            "exeSha256": exe_sha,
            "installedAtUtc": chrono::Utc::now().to_rfc3339(),
        }
    });
    std::fs::write(
        bin.join("installed-builds.json"),
        serde_json::to_string_pretty(&record).unwrap_or_default(),
    )
    .map_err(|e| e.to_string())?;

    let msg = format!("Installed ButterCream {} cleanly.", info.tag);
    emit_progress(&app, "game-build", &info.tag, 1, Some(1), "done", &msg);
    Ok(msg)
}
