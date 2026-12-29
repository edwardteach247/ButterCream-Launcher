pub const ALL_THEME_IDS: &[&str] = &[
    "buttercream",
    "buttercream_bright",
    "buttercream_dark",
    "tokyo_hc",
    "vice_city",
    "matrix",
    "velvet",
    "midnight",
    "obsidian",
    "frosting",
];

/// Exact parity port of `launcher/bin/themes.ps1::Resolve-BcThemeId`.
pub fn resolve_theme_id(raw: &str) -> &'static str {
    let k = raw.trim().to_ascii_lowercase();
    if k.is_empty() {
        return "buttercream";
    }
    match k.as_str() {
        "default" | "ingame" => "buttercream",
        "bright"
        | "buttercream-bright"
        | "bright_buttercream"
        | "bright-buttercream"
        | "butterc_bright" => "buttercream_bright",
        "dark" | "buttercream-dark" | "dark_buttercream" | "dark-buttercream" => "buttercream_dark",
        "tokyo" | "tokyo-hc" | "tokyo_high_contrast" => "tokyo_hc",
        "vice-city" | "vicecity" => "vice_city",
        "matrix_green" | "matrix-green" => "matrix",
        other => ALL_THEME_IDS
            .iter()
            .copied()
            .find(|&id| id == other)
            .unwrap_or("buttercream"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_aliases_and_legacy_themes() {
        assert_eq!(resolve_theme_id(""), "buttercream");
        assert_eq!(resolve_theme_id("ingame"), "buttercream");
        assert_eq!(resolve_theme_id("bright"), "buttercream_bright");
        assert_eq!(resolve_theme_id("dark-buttercream"), "buttercream_dark");
        assert_eq!(resolve_theme_id("TOKYO"), "tokyo_hc");
        assert_eq!(resolve_theme_id("vice-city"), "vice_city");
        assert_eq!(resolve_theme_id("matrix-green"), "matrix");
        assert_eq!(resolve_theme_id("velvet"), "velvet");
        assert_eq!(resolve_theme_id("midnight"), "midnight");
        assert_eq!(resolve_theme_id("obsidian"), "obsidian");
        assert_eq!(resolve_theme_id("frosting"), "frosting");
        assert_eq!(resolve_theme_id("unknown-theme"), "buttercream");
    }
}
