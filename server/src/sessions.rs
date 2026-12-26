//! Signed-in devices: naming helpers and the session endpoints.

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
    let browser = if ua.contains("Edg/")
        || ua.contains("Edge/")
        || ua.contains("EdgA/")
        || ua.contains("EdgiOS/")
    {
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

use axum::extract::{Path as AxumPath, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::json;

use crate::auth::Peer;
use crate::{auth, db, error::ApiError, AppState};

pub async fn list(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, ApiError> {
    let (user, current) = auth::require_session(&state, &headers)?;
    let rows = state.with_conn(|conn| db::list_sessions(conn, user.id, &db::now_rfc3339()))?;
    let sessions: Vec<_> = rows
        .into_iter()
        .map(|s| {
            json!({
                "id": s.id,
                "device_name": s.device_name,
                "ip": s.ip,
                "created_at": s.created_at,
                "last_seen_at": s.last_seen_at,
                "current": s.token_hash == current,
            })
        })
        .collect();
    Ok(Json(json!({ "sessions": sessions })))
}

pub async fn revoke(
    State(state): State<AppState>,
    Peer(peer): Peer,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<Response, ApiError> {
    let (user, current) = auth::require_session(&state, &headers)?;
    let removed = state.with_conn(|conn| db::delete_session_by_id(conn, user.id, &id))?;
    match removed {
        None => Err(ApiError::not_found("not found")),
        Some(hash) if hash == current => {
            let secure = auth::should_mark_secure_cookie(&headers, state.proxy_trusted_for(peer));
            Ok((StatusCode::NO_CONTENT, auth::clear_cookies(secure)).into_response())
        }
        Some(_) => Ok(StatusCode::NO_CONTENT.into_response()),
    }
}

pub async fn revoke_others(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, ApiError> {
    let (user, current) = auth::require_session(&state, &headers)?;
    let revoked = state.with_conn(|conn| db::delete_other_sessions(conn, user.id, &current))?;
    Ok(Json(json!({ "revoked": revoked })))
}

pub async fn backup_devices(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rows = state.with_conn(|conn| db::backup_devices(conn))?;
    let devices: Vec<_> = rows
        .into_iter()
        .map(|d| {
            json!({
                "device_id": d.device_id,
                "device_name": d.device_name,
                "photos": d.photos,
                "bytes": d.bytes,
                "last_backup_at": d.last_backup_at,
            })
        })
        .collect();
    Ok(Json(json!({ "devices": devices })))
}

#[cfg(test)]
mod tests {
    use super::*;

    const MAC_CHROME: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";
    const WIN_FIREFOX: &str =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:128.0) Gecko/20100101 Firefox/128.0";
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
        assert_eq!(
            label_from_user_agent("Dart/3.5 (dart:io)"),
            "Unknown device"
        );
    }

    #[test]
    fn device_names_are_trimmed_and_validated() {
        assert_eq!(
            clean_device_name(Some("  Pixel 8 ")),
            Some("Pixel 8".to_string())
        );
        assert_eq!(clean_device_name(Some("")), None);
        assert_eq!(clean_device_name(Some("   ")), None);
        assert_eq!(clean_device_name(Some(&"x".repeat(65))), None);
        assert_eq!(
            clean_device_name(Some(&"x".repeat(64))),
            Some("x".repeat(64))
        );
        assert_eq!(clean_device_name(Some("a\nb")), None);
        assert_eq!(clean_device_name(None), None);
    }
}
