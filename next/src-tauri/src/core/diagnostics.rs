use serde::Serialize;
use std::path::Path;

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PcHealthCheck {
    pub id: String,
    pub name: String,
    pub status: String, // "pass" | "warn" | "fail" | "info"
    pub value: String,
    pub detail: String,
    pub fix_op: Option<String>,
    pub fix_label: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct IntelMicrocodeStatus {
    pub is_intel_raptor_lake: bool,
    pub processor_name: String,
    pub revision: u32,
    pub revision_hex: String,
    pub min_safe_hex: String,
    pub should_warn: bool,
    pub message: String,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AmdDxcCacheSnapshot {
    pub exe_name: String,
    pub prefix_hex: String,
    pub cache_dir: String,
    pub dir_exists: bool,
    pub file_count: u32,
    pub total_bytes: u64,
}

/// Exact parity port of `launcher.ps1::Test-IntelRaptorLakeMicrocode` (0x12B threshold).
pub fn evaluate_intel_raptor_lake_microcode(
    processor_name: &str,
    update_revision_bytes: Option<&[u8]>,
    min_safe_revision: u32,
) -> IntelMicrocodeStatus {
    let clean = processor_name
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    let low = clean.to_ascii_lowercase();
    let is_raptor = low.contains("intel")
        && (low.contains("i5-13")
            || low.contains("i7-13")
            || low.contains("i9-13")
            || low.contains("i5-14")
            || low.contains("i7-14")
            || low.contains("i9-14"));

    let rev = match update_revision_bytes {
        Some(b) if b.len() == 4 => u32::from_le_bytes([b[0], b[1], b[2], b[3]]),
        Some(b) if b.len() >= 8 => {
            let n = b.len();
            u32::from_le_bytes([b[n - 4], b[n - 3], b[n - 2], b[n - 1]])
        }
        _ => 0,
    };
    let revision_hex = if rev > 0 {
        format!("0x{rev:X}")
    } else {
        String::new()
    };
    let min_safe_hex = format!("0x{min_safe_revision:X}");
    let should_warn = is_raptor && rev > 0 && rev < min_safe_revision;
    let message = if should_warn {
        format!(
            "Detected {clean} running microcode {revision_hex} (< {min_safe_hex}). Update motherboard BIOS to {min_safe_hex}+ to prevent voltage instability during heavy shader compilation."
        )
    } else {
        String::new()
    };

    IntelMicrocodeStatus {
        is_intel_raptor_lake: is_raptor,
        processor_name: clean,
        revision: rev,
        revision_hex,
        min_safe_hex,
        should_warn,
        message,
    }
}

/// Exact parity port of `launcher.ps1::Get-AmdDxcCacheExePrefixHash` (FNV-1a 32-bit over lowercased UTF-16LE basename).
pub fn amd_dxccache_exe_prefix_hash(exe_path_or_name: &str) -> String {
    let trimmed = exe_path_or_name.trim();
    if trimmed.is_empty() {
        return String::new();
    }
    let base = Path::new(trimmed)
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| trimmed.to_string())
        .to_ascii_lowercase();
    if base.is_empty() {
        return String::new();
    }
    let mut h: u32 = 2_166_136_261;
    for unit in base.encode_utf16() {
        for byte in unit.to_le_bytes() {
            h ^= byte as u32;
            h = h.wrapping_mul(16_777_619);
        }
    }
    format!("{h:08x}")
}

pub fn scan_amd_dxccache(exe_name: &str, cache_dir: &Path) -> AmdDxcCacheSnapshot {
    let prefix = amd_dxccache_exe_prefix_hash(exe_name);
    let unpadded = {
        let s = prefix.trim_start_matches('0');
        if s.is_empty() && !prefix.is_empty() {
            "0"
        } else {
            s
        }
    };
    let mut file_count = 0u32;
    let mut total_bytes = 0u64;
    let dir_exists = cache_dir.is_dir();

    if dir_exists && !prefix.is_empty() {
        let p_dot = format!("{prefix}.");
        let u_dot = format!("{unpadded}.");
        if let Ok(entries) = std::fs::read_dir(cache_dir) {
            for ent in entries.flatten() {
                if let Ok(meta) = ent.metadata() {
                    if !meta.is_file() {
                        continue;
                    }
                    let nl = ent.file_name().to_string_lossy().to_ascii_lowercase();
                    if nl.ends_with(".parc") && (nl.starts_with(&p_dot) || nl.starts_with(&u_dot)) {
                        file_count += 1;
                        total_bytes += meta.len();
                    }
                }
            }
        }
    }

    AmdDxcCacheSnapshot {
        exe_name: exe_name.to_string(),
        prefix_hex: prefix,
        cache_dir: cache_dir.to_string_lossy().to_string(),
        dir_exists,
        file_count,
        total_bytes,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn matches_powershell_amd_dxccache_fnv1a_vector() {
        assert_eq!(amd_dxccache_exe_prefix_hash("larp.exe"), "66eda424");
        assert_eq!(
            amd_dxccache_exe_prefix_hash("C:\\Games\\BC\\bin\\LARP.EXE"),
            "66eda424"
        );
    }

    #[test]
    fn warns_only_old_raptor_lake_microcode() {
        let old = evaluate_intel_raptor_lake_microcode(
            "Intel(R) Core(TM) i9-14900K",
            Some(&[0, 0, 0, 0, 0x23, 0x01, 0, 0]),
            0x12B,
        );
        assert!(old.is_intel_raptor_lake && old.should_warn);
        assert_eq!(old.revision_hex, "0x123");

        let safe = evaluate_intel_raptor_lake_microcode(
            "Intel(R) Core(TM) i9-14900K",
            Some(&[0, 0, 0, 0, 0x2B, 0x01, 0, 0]),
            0x12B,
        );
        assert!(safe.is_intel_raptor_lake && !safe.should_warn);

        let amd = evaluate_intel_raptor_lake_microcode(
            "AMD Ryzen 7 7800X3D 8-Core Processor",
            Some(&[0x10, 0x01, 0, 0]),
            0x12B,
        );
        assert!(!amd.is_intel_raptor_lake && !amd.should_warn);
    }
}
