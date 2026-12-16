//! Device naming for sessions. Endpoints are added alongside in a later change.

/// A short, human label such as "Chrome on macOS" taken from a `User-Agent`.
pub fn label_from_user_agent(ua: &str) -> String {
    let os = if ua.contains("iPhone") {
        Some("iPhone")
    } else if ua.contains("iPad") {
        Some("iPad")
    } else if ua.contains("Android") {
        Some("Android")
    } else if ua.contains("Windows") {
        Some("Windows")
    } else if ua.contains("CrOS") {
        Some("ChromeOS")
    } else if ua.contains("Macintosh") || ua.contains("Mac OS X") {
        Some("macOS")
    } else if ua.contains("Linux") {
        Some("Linux")
    } else {
        None
    };
    // Order matters: Edge and Opera also say "Chrome", Chrome also says "Safari".
    let browser = if ua.contains("Edg/") || ua.contains("Edge/") || ua.contains("EdgA/") || ua.contains("EdgiOS/") {
        Some("Edge")
    } else if ua.contains("OPR/") || ua.contains("Opera") {
        Some("Opera")
    } else if ua.contains("Firefox/") || ua.contains("FxiOS/") {
        Some("Firefox")
    } else if ua.contains("Chrome/") || ua.contains("CriOS/") {
        Some("Chrome")
    } else if ua.contains("Safari/") {
        Some("Safari")
    } else {
        None
    };
    match (browser, os) {
        (Some(b), Some(o)) => format!("{b} on {o}"),
        (Some(b), None) => b.to_string(),
        _ => "Unknown device".to_string(),
    }
}

/// A device name sent by a client: trimmed, 1 to 64 characters, no control characters.
pub fn clean_device_name(raw: Option<&str>) -> Option<String> {
    let name = raw?.trim();
    let len = name.chars().count();
    if len == 0 || len > 64 || name.chars().any(|c| c.is_control()) {
        return None;
    }
    Some(name.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    const MAC_CHROME: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
    const WIN_FIREFOX: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0";
    const WIN_EDGE: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36 Edg/126.0.0.0";
    const IPHONE_SAFARI: &str = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1";
    const ANDROID_CHROME: &str = "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";

    #[test]
    fn labels_common_browsers() {
        assert_eq!(label_from_user_agent(MAC_CHROME), "Chrome on macOS");
        assert_eq!(label_from_user_agent(WIN_FIREFOX), "Firefox on Windows");
        assert_eq!(label_from_user_agent(WIN_EDGE), "Edge on Windows");
        assert_eq!(label_from_user_agent(IPHONE_SAFARI), "Safari on iPhone");
        assert_eq!(label_from_user_agent(ANDROID_CHROME), "Chrome on Android");
    }

    #[test]
    fn unknown_agents_get_a_generic_label() {
        assert_eq!(label_from_user_agent(""), "Unknown device");
        assert_eq!(label_from_user_agent("curl/8.0"), "Unknown device");
        assert_eq!(label_from_user_agent("Dart/3.5 (dart:io)"), "Unknown device");
    }

    #[test]
    fn device_names_are_trimmed_and_validated() {
        assert_eq!(clean_device_name(Some("  Pixel 8 ")), Some("Pixel 8".to_string()));
        assert_eq!(clean_device_name(Some("")), None);
        assert_eq!(clean_device_name(Some("   ")), None);
        assert_eq!(clean_device_name(Some(&"x".repeat(65))), None);
        assert_eq!(clean_device_name(Some(&"x".repeat(64))), Some("x".repeat(64)));
        assert_eq!(clean_device_name(Some("a\nb")), None);
        assert_eq!(clean_device_name(None), None);
    }
}
