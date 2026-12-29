use serde::{Deserialize, Serialize};
use std::path::Path;
use std::process::Command;

const BUNDLED_SCHEMA_JSON: &str = include_str!("../../resources/settings-schema.json");

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SettingSchemaEntry {
    pub key: String,
    pub env: String,
    pub store: String,
    pub default: String,
    pub domain: String,
    pub when: String,
    pub affects_shader_cache: bool,
    pub f10_page: String,
    pub consumer_id: String,
}

#[derive(Debug, Clone, Deserialize)]
struct RawSettingsSchema {
    schema_version: u32,
    count: usize,
    settings: Vec<SettingSchemaEntry>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SettingsSchemaPayload {
    pub source: String, // "live" | "bundled"
    pub schema_version: u32,
    pub count: usize,
    pub settings: Vec<SettingSchemaEntry>,
}

pub fn load_settings_schema(portable_root: &Path) -> SettingsSchemaPayload {
    // Try live engine dump if a packaged ButterCream.exe / larp.exe exists right beside the launcher.
    for cand in [
        portable_root.join("bin").join("ButterCream.exe"),
        portable_root.join("bin").join("larp.exe"),
    ] {
        if cand.is_file() {
            let mut cmd = Command::new(&cand);
            cmd.arg("--dump-settings-schema");
            #[cfg(windows)]
            {
                use std::os::windows::process::CommandExt;
                cmd.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
            }
            if let Ok(out) = cmd.output() {
                if out.status.success() {
                    if let Ok(parsed) = serde_json::from_slice::<RawSettingsSchema>(&out.stdout) {
                        return SettingsSchemaPayload {
                            source: "live".to_string(),
                            schema_version: parsed.schema_version,
                            count: parsed.count,
                            settings: parsed.settings,
                        };
                    }
                }
            }
        }
    }

    let parsed: RawSettingsSchema = serde_json::from_str(BUNDLED_SCHEMA_JSON)
        .expect("bundled resources/settings-schema.json must be valid JSON");
    SettingsSchemaPayload {
        source: "bundled".to_string(),
        schema_version: parsed.schema_version,
        count: parsed.count,
        settings: parsed.settings,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bundled_schema_has_expected_entries() {
        let p = load_settings_schema(Path::new("."));
        assert_eq!(p.source, "bundled");
        assert!(p.count >= 200, "expected >=200 keys, got {}", p.count);
        assert!(p.settings.iter().any(|s| s.key == "bvh_quality"));
        assert!(p.settings.iter().any(|s| s.key == "uw_cutscenes"));
        assert!(p.settings.iter().any(|s| s.key == "first_person_key"));
    }
}
