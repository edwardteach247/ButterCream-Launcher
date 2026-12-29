use std::collections::BTreeMap;
use std::path::Path;

/// Reads a flat or sectioned INI file safely (rejecting corrupt NUL bytes).
/// Section names are lowercased; `""` represents top-level keys before any `[section]`.
pub fn read_ini_sections(path: &Path) -> Result<BTreeMap<String, BTreeMap<String, String>>, String> {
    let mut sections: BTreeMap<String, BTreeMap<String, String>> = BTreeMap::new();
    if !path.is_file() {
        return Ok(sections);
    }
    let bytes = std::fs::read(path).map_err(|e| format!("Failed reading {}: {e}", path.display()))?;
    if bytes.contains(&0) {
        return Err(format!("Refusing corrupt INI containing NUL bytes: {}", path.display()));
    }
    let text = String::from_utf8_lossy(&bytes);
    let cleaned = text.strip_prefix('\u{feff}').unwrap_or(&text);
    let mut cur_section = String::new();

    for raw_line in cleaned.lines() {
        let tr = raw_line.trim();
        if tr.is_empty() || tr.starts_with(';') || tr.starts_with('#') {
            continue;
        }
        if tr.starts_with('[') && tr.ends_with(']') && tr.len() >= 2 {
            cur_section = tr[1..tr.len() - 1].trim().to_ascii_lowercase();
            sections.entry(cur_section.clone()).or_default();
            continue;
        }
        if let Some((k, v)) = tr.split_once('=') {
            let key = k.trim().to_ascii_lowercase();
            let val_raw = v.trim();
            let val = val_raw
                .split([';', '#'])
                .next()
                .unwrap_or("")
                .trim()
                .to_string();
            sections.entry(cur_section.clone()).or_default().insert(key, val);
        }
    }
    Ok(sections)
}

/// Atomically updates keys in a single INI section (or `""` for flat INIs like `controls.ini` / `menu_style.ini`),
/// preserving comments, blank lines, and all untouched keys/sections.
pub fn write_ini_updates_atomic(
    path: &Path,
    target_section: &str,
    updates: &BTreeMap<String, String>,
) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("Failed creating {}: {e}", parent.display()))?;
        }
    }
    let mut lines: Vec<String> = Vec::new();
    if path.is_file() {
        let bytes = std::fs::read(path).map_err(|e| format!("Failed reading {}: {e}", path.display()))?;
        if bytes.contains(&0) {
            return Err(format!("Refusing to overwrite corrupt INI containing NUL bytes: {}", path.display()));
        }
        let text = String::from_utf8_lossy(&bytes);
        let cleaned = text.strip_prefix('\u{feff}').unwrap_or(&text);
        lines = cleaned.lines().map(|s| s.to_string()).collect();
    }

    let want_sec = target_section.trim().to_ascii_lowercase();
    let lower_updates: BTreeMap<String, (String, String)> = updates
        .iter()
        .map(|(k, v)| (k.trim().to_ascii_lowercase(), (k.trim().to_string(), v.trim().to_string())))
        .collect();
    let mut written: std::collections::HashSet<String> = std::collections::HashSet::new();
    let mut cur_sec = String::new();
    let mut out: Vec<String> = Vec::with_capacity(lines.len() + lower_updates.len() + 2);
    let mut saw_target_section = want_sec.is_empty();
    let mut insert_at_idx: Option<usize> = None;

    for ln in &lines {
        let tr = ln.trim();
        if tr.starts_with('[') && tr.ends_with(']') && tr.len() >= 2 {
            if cur_sec == want_sec && !want_sec.is_empty() && insert_at_idx.is_none() {
                insert_at_idx = Some(out.len());
            }
            cur_sec = tr[1..tr.len() - 1].trim().to_ascii_lowercase();
            if cur_sec == want_sec {
                saw_target_section = true;
            }
            out.push(ln.clone());
            continue;
        }
        if cur_sec == want_sec && !tr.is_empty() && !tr.starts_with(';') && !tr.starts_with('#') {
            if let Some((k, _)) = tr.split_once('=') {
                let kl = k.trim().to_ascii_lowercase();
                if let Some((orig_k, new_v)) = lower_updates.get(&kl) {
                    out.push(format!("{orig_k} = {new_v}"));
                    written.insert(kl);
                    continue;
                }
            }
        }
        out.push(ln.clone());
    }

    let pending: Vec<String> = lower_updates
        .iter()
        .filter(|(kl, _)| !written.contains(*kl))
        .map(|(_, (orig_k, new_v))| format!("{orig_k} = {new_v}"))
        .collect();

    if !pending.is_empty() {
        if want_sec.is_empty() {
            for p in pending {
                out.push(p);
            }
        } else if saw_target_section {
            let idx = insert_at_idx.unwrap_or(out.len());
            for (offset, p) in pending.into_iter().enumerate() {
                out.insert(idx + offset, p);
            }
        } else {
            if !out.is_empty() && !out.last().map(|s| s.is_empty()).unwrap_or(true) {
                out.push(String::new());
            }
            out.push(format!("[{target_section}]"));
            for p in pending {
                out.push(p);
            }
        }
    }

    let content = out.join("\r\n") + "\r\n";
    let tmp = path.with_extension(format!("tmp.{}", std::process::id()));
    std::fs::write(&tmp, content.as_bytes())
        .map_err(|e| format!("Failed writing temp INI {}: {e}", tmp.display()))?;
    std::fs::rename(&tmp, path).or_else(|_| {
        let copy_res = std::fs::copy(&tmp, path);
        let _ = std::fs::remove_file(&tmp);
        copy_res.map(|_| ()).map_err(|e| format!("Failed replacing {}: {e}", path.display()))
    })
}

pub fn write_menu_style_theme(data_dir: &Path, theme_id: &str) -> Result<(), String> {
    let mut upd = BTreeMap::new();
    upd.insert("overlay_theme".to_string(), theme_id.to_string());
    write_ini_updates_atomic(&data_dir.join("menu_style.ini"), "", &upd)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserves_comments_and_other_sections_atomically() {
        let tmp = std::env::temp_dir().join(format!("bc-ini-test-{}.ini", std::process::id()));
        std::fs::write(
            &tmp,
            "; top comment\r\n[picture]\r\nupscaler = dlss\r\n[audio]\r\nvolume = 80\r\n",
        )
        .unwrap();

        let mut upd = BTreeMap::new();
        upd.insert("upscaler".to_string(), "fsr".to_string());
        upd.insert("reflection_resolution".to_string(), "full".to_string());
        write_ini_updates_atomic(&tmp, "picture", &upd).unwrap();

        let parsed = read_ini_sections(&tmp).unwrap();
        assert_eq!(parsed["picture"]["upscaler"], "fsr");
        assert_eq!(parsed["picture"]["reflection_resolution"], "full");
        assert_eq!(parsed["audio"]["volume"], "80");
        let raw = std::fs::read_to_string(&tmp).unwrap();
        assert!(raw.contains("; top comment"));
        let _ = std::fs::remove_file(&tmp);
    }
}
