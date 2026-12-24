//! Easy reach & discovery: LAN IP detection, hostname/mDNS `.local`, Tailscale detection,
//! and WebDAV connection instructions.

use std::fs;
use std::net::{IpAddr, UdpSocket};
use std::path::{Path, PathBuf};
use std::process::Command;

use axum::extract::{Query, State};
use axum::http::HeaderMap;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError};
use crate::{auth, db, disks, paths, AppState};

#[derive(Deserialize)]
pub struct BrowseQuery {
    #[serde(default)]
    pub path: String,
}

fn require_auth_or_setup(state: &AppState, headers: &HeaderMap) -> Result<(), ApiError> {
    let setup_required = state.with_conn(|conn| {
        let count: i64 = conn.query_row("SELECT count(*) FROM users", [], |r| r.get(0)).map_err(db_err)?;
        Ok(count == 0)
    })?;
    if setup_required {
        return Ok(());
    }
    auth::require(state, headers)?;
    Ok(())
}

/// Host directory browser for picking share paths without typing raw paths.
/// Allowed during initial setup or while authenticated; returns directory names only.
pub async fn browse(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<BrowseQuery>,
) -> Result<Json<Value>, ApiError> {
    require_auth_or_setup(&state, &headers)?;
    let raw = query.path.trim();
    if raw.is_empty() {
        let roots: Vec<Value> = disks::local_disks()
            .into_iter()
            .filter(|d| d.online)
            .map(|d| json!({ "name": format!("{} ({})", d.name, d.path), "path": d.path, "kind": d.kind }))
            .collect();
        return Ok(Json(json!({ "path": "", "parent": null, "entries": roots })));
    }

    let canon = dunce::canonicalize(Path::new(raw))
        .map_err(|_| ApiError::not_found("folder not found"))?;
    if !canon.is_dir() {
        return Err(ApiError::bad("path is not a folder"));
    }

    let parent: Option<String> = canon.parent().map(|p| p.to_string_lossy().to_string());
    let mut entries: Vec<(String, String)> = Vec::new();
    let rd = fs::read_dir(&canon).map_err(|_| ApiError::forbidden("cannot read folder"))?;
    for item in rd.flatten() {
        let name = item.file_name().to_string_lossy().to_string();
        if name == paths::TRASH_DIR || name.starts_with('$') || name.eq_ignore_ascii_case("System Volume Information") {
            continue;
        }
        let Ok(ft) = item.file_type() else { continue };
        if !ft.is_dir() {
            continue;
        }
        let full = item.path();
        entries.push((name, full.to_string_lossy().to_string()));
    }
    entries.sort_by(|a, b| a.0.to_ascii_lowercase().cmp(&b.0.to_ascii_lowercase()));
    let json_entries: Vec<Value> = entries
        .into_iter()
        .take(500)
        .map(|(name, path)| json!({ "name": name, "path": path }))
        .collect();

    Ok(Json(json!({
        "path": canon.to_string_lossy().to_string(),
        "parent": parent.unwrap_or_default(),
        "entries": json_entries,
    })))
}

/// Unauthenticated liveness/readiness endpoint for Docker, systemd, or reverse proxies.
pub async fn healthz(State(state): State<AppState>) -> Json<Value> {
    let db_ok = state
        .with_conn(|conn| {
            let _: i64 = conn.query_row("SELECT 1", [], |r| r.get(0)).map_err(db_err)?;
            Ok(())
        })
        .is_ok();
    Json(json!({
        "status": if db_ok { "ok" } else { "degraded" },
        "version": env!("CARGO_PKG_VERSION"),
        "db": if db_ok { "ok" } else { "error" },
    }))
}

/// Authenticated runtime diagnostics for developers and operators.
pub async fn system_info(State(state): State<AppState>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let (shares, users, indexed, trash_items) = state.with_conn(|conn| {
        let shares: i64 = conn.query_row("SELECT count(*) FROM shares", [], |r| r.get(0)).map_err(db_err)?;
        let users: i64 = conn.query_row("SELECT count(*) FROM users", [], |r| r.get(0)).map_err(db_err)?;
        let indexed: i64 = conn.query_row("SELECT count(*) FROM file_index", [], |r| r.get(0)).map_err(db_err)?;
        let trash_items: i64 = conn.query_row("SELECT count(*) FROM trash_items", [], |r| r.get(0)).map_err(db_err)?;
        Ok((shares, users, indexed, trash_items))
    })?;
    let db_bytes = fs::metadata(state.data_dir.join("hearth.db")).map(|m| m.len()).unwrap_or(0);
    let data_dir: PathBuf = state.data_dir.clone();
    Ok(Json(json!({
        "version": env!("CARGO_PKG_VERSION"),
        "os": std::env::consts::OS,
        "arch": std::env::consts::ARCH,
        "data_dir": data_dir.to_string_lossy().to_string(),
        "db_bytes": db_bytes,
        "shares": shares,
        "users": users,
        "indexed_entries": indexed,
        "trash_items": trash_items,
    })))
}

fn detect_lan_ip() -> Option<String> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect("192.0.2.1:80").ok()?;
    match sock.local_addr().ok()?.ip() {
        IpAddr::V4(v4) if !v4.is_loopback() => Some(v4.to_string()),
        IpAddr::V6(v6) if !v6.is_loopback() => Some(v6.to_string()),
        _ => None,
    }
}

fn detect_hostname() -> String {
    std::env::var("COMPUTERNAME")
        .or_else(|_| std::env::var("HOSTNAME"))
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "pocket-nas".to_string())
}

fn detect_tailscale_ip() -> Option<String> {
    let output = Command::new("tailscale").args(["ip", "-4"]).output().ok()?;
    if !output.status.success() {
        return None;
    }
    String::from_utf8_lossy(&output.stdout)
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .map(str::to_string)
}

fn server_port() -> u16 {
    ["POCKET_NAS_BIND", "HEARTH_BIND", "NAS_BIND"]
        .into_iter()
        .find_map(|key| std::env::var(key).ok())
        .and_then(|bind| bind.rsplit(':').next()?.parse::<u16>().ok())
        .unwrap_or(8787)
}

pub async fn info(State(state): State<AppState>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let port = server_port();
    let lan_ip = detect_lan_ip();
    let hostname = detect_hostname();
    let mdns = format!("{}.local", hostname.to_ascii_lowercase());
    let tailscale_ip = tokio::task::spawn_blocking(detect_tailscale_ip)
        .await
        .ok()
        .flatten();
    let primary_url = lan_ip
        .as_deref()
        .map(|ip| format!("http://{ip}:{port}"))
        .unwrap_or_else(|| format!("http://127.0.0.1:{port}"));
    let share_count = state.with_conn(|conn| Ok(db::list_shares(conn)?.len()))?;

    let mut urls = vec![json!({
        "label": "This computer",
        "kind": "local",
        "url": format!("http://127.0.0.1:{port}"),
    })];
    if let Some(ip) = &lan_ip {
        urls.push(json!({
            "label": "Home Wi-Fi (LAN)",
            "kind": "lan",
            "url": format!("http://{ip}:{port}"),
        }));
    }
    urls.push(json!({
        "label": "Hostname (mDNS)",
        "kind": "mdns",
        "url": format!("http://{mdns}:{port}"),
    }));
    if let Some(ts) = &tailscale_ip {
        urls.push(json!({
            "label": "Tailscale (Anywhere)",
            "kind": "tailscale",
            "url": format!("http://{ts}:{port}"),
        }));
    }

    Ok(Json(json!({
        "primary_url": primary_url,
        "port": port,
        "hostname": hostname,
        "mdns": mdns,
        "lan_ip": lan_ip,
        "tailscale": {
            "installed": tailscale_ip.is_some(),
            "ip": tailscale_ip,
            "url": tailscale_ip.as_deref().map(|ip| format!("http://{ip}:{port}")),
        },
        "webdav": {
            "enabled": true,
            "url": format!("{primary_url}/webdav/"),
        },
        "shares": share_count,
        "urls": urls,
    })))
}
