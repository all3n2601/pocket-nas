//! Easy reach & discovery: LAN IP detection, hostname/mDNS `.local`, Tailscale detection
//! and remote-access (public address, tunnel) info.

use std::fs;
use std::net::{IpAddr, UdpSocket};
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

use axum::extract::{Query, State};
use axum::http::HeaderMap;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError};
use crate::{auth, db, disks, paths, sharing, tunnel, AppState};

#[derive(Deserialize)]
pub struct BrowseQuery {
    #[serde(default)]
    pub path: String,
}

fn require_auth_or_setup(state: &AppState, headers: &HeaderMap) -> Result<(), ApiError> {
    let setup_required = state.with_conn(|conn| {
        let count: i64 = conn
            .query_row("SELECT count(*) FROM users", [], |r| r.get(0))
            .map_err(db_err)?;
        Ok(count == 0)
    })?;
    if setup_required {
        return Ok(());
    }
    // The host's folder tree is only for the person adding shares.
    let user = auth::require(state, headers)?;
    crate::sharing::require_admin(state, user.id)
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
        return Ok(Json(
            json!({ "path": "", "parent": null, "entries": roots }),
        ));
    }

    let canon =
        dunce::canonicalize(Path::new(raw)).map_err(|_| ApiError::not_found("folder not found"))?;
    if !canon.is_dir() {
        return Err(ApiError::bad("path is not a folder"));
    }

    let parent: Option<String> = canon.parent().map(|p| p.to_string_lossy().to_string());
    let mut entries: Vec<(String, String)> = Vec::new();
    let rd = fs::read_dir(&canon).map_err(|_| ApiError::forbidden("cannot read folder"))?;
    for item in rd.flatten() {
        let name = item.file_name().to_string_lossy().to_string();
        if name == paths::TRASH_DIR
            || name.starts_with('$')
            || name.eq_ignore_ascii_case("System Volume Information")
        {
            continue;
        }
        let Ok(ft) = item.file_type() else { continue };
        if !ft.is_dir() {
            continue;
        }
        let full = item.path();
        entries.push((name, full.to_string_lossy().to_string()));
    }
    entries.sort_by_key(|a| a.0.to_ascii_lowercase());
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
            let _: i64 = conn
                .query_row("SELECT 1", [], |r| r.get(0))
                .map_err(db_err)?;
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
pub async fn system_info(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let (shares, users, indexed, trash_items) = state.with_conn(|conn| {
        let shares: i64 = conn
            .query_row("SELECT count(*) FROM shares", [], |r| r.get(0))
            .map_err(db_err)?;
        let users: i64 = conn
            .query_row("SELECT count(*) FROM users", [], |r| r.get(0))
            .map_err(db_err)?;
        let indexed: i64 = conn
            .query_row("SELECT count(*) FROM file_index", [], |r| r.get(0))
            .map_err(db_err)?;
        let trash_items: i64 = conn
            .query_row("SELECT count(*) FROM trash_items", [], |r| r.get(0))
            .map_err(db_err)?;
        Ok((shares, users, indexed, trash_items))
    })?;
    let db_bytes = fs::metadata(state.data_dir.join("hearth.db"))
        .map(|m| m.len())
        .unwrap_or(0);
    let mut info = json!({
        "version": env!("CARGO_PKG_VERSION"),
        "os": std::env::consts::OS,
        "arch": std::env::consts::ARCH,
        "db_bytes": db_bytes,
        "shares": shares,
        "users": users,
        "indexed_entries": indexed,
        "trash_items": trash_items,
    });
    // The absolute data folder can contain the operating system user name: admins only.
    if sharing::require_admin(&state, user.id).is_ok() {
        let data_dir: PathBuf = state.data_dir.clone();
        info["data_dir"] = json!(data_dir.to_string_lossy().to_string());
    }
    Ok(Json(info))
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

/// How long a `tailscale` probe may take before it is treated as missing.
const PROBE_TIMEOUT: Duration = Duration::from_secs(3);

/// `installed` is true when the `tailscale` binary runs at all; `ip` is set only when it
/// reports an IPv4 address (not signed in or stopped gives `None`).
fn detect_tailscale() -> (bool, Option<String>) {
    let Ok(output) = Command::new("tailscale").args(["ip", "-4"]).output() else {
        return (false, None);
    };
    if !output.status.success() {
        return (true, None);
    }
    let ip = String::from_utf8_lossy(&output.stdout)
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .map(str::to_string);
    (true, ip)
}

/// Runs a blocking probe off the async runtime, giving up after [`PROBE_TIMEOUT`].
async fn probe<T: Send + 'static>(f: fn() -> T, fallback: T) -> T {
    match tokio::time::timeout(PROBE_TIMEOUT, tokio::task::spawn_blocking(f)).await {
        Ok(Ok(value)) => value,
        _ => fallback,
    }
}

static PUBLIC_URL_WARNED: AtomicBool = AtomicBool::new(false);

/// `POCKET_NAS_PUBLIC_URL` when it is an http(s) URL with a host, without a trailing `/`.
fn public_url() -> Option<String> {
    let raw = std::env::var("POCKET_NAS_PUBLIC_URL").ok()?;
    let raw = raw.trim();
    if raw.is_empty() {
        return None;
    }
    let parsed = parse_public_url(raw);
    if parsed.is_none() && !PUBLIC_URL_WARNED.swap(true, Ordering::Relaxed) {
        tracing::warn!(
            "ignoring POCKET_NAS_PUBLIC_URL: expected an http:// or https:// URL with a host"
        );
    }
    parsed
}

fn parse_public_url(raw: &str) -> Option<String> {
    let (scheme, rest) = raw.split_once("://")?;
    if !scheme.eq_ignore_ascii_case("http") && !scheme.eq_ignore_ascii_case("https") {
        return None;
    }
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host_port = authority.rsplit('@').next().unwrap_or("");
    let host = if let Some(v6) = host_port.strip_prefix('[') {
        v6.split(']').next().unwrap_or("")
    } else {
        host_port.split(':').next().unwrap_or("")
    };
    if host.is_empty() || raw.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return None;
    }
    Some(raw.trim_end_matches('/').to_string())
}

/// The configured bind address, in the same precedence order `main` uses.
fn bind_address() -> String {
    ["POCKET_NAS_BIND", "HEARTH_BIND", "NAS_BIND"]
        .into_iter()
        .find_map(|key| {
            std::env::var(key)
                .ok()
                .map(|value| value.trim().to_string())
                .filter(|value| !value.is_empty())
        })
        .unwrap_or_else(|| "0.0.0.0:8787".to_string())
}

fn binds_all_interfaces(bind: &str) -> bool {
    let host = bind.rsplit_once(':').map_or(bind, |(host, _)| host);
    matches!(host.trim_matches(['[', ']']), "0.0.0.0" | "::")
}

fn remote_warnings(public_url: Option<&str>, trust_proxy: bool, bind: &str) -> Vec<&'static str> {
    let mut warnings = Vec::new();
    if public_url.is_some() {
        if !trust_proxy {
            warnings
                .push("Set POCKET_NAS_TRUST_PROXY=1 so login lockout sees real client addresses");
        }
        if binds_all_interfaces(bind) {
            warnings.push("Bind to 127.0.0.1 so only your tunnel can reach the server");
        }
    }
    warnings
}

pub(crate) fn server_port() -> u16 {
    ["POCKET_NAS_BIND", "HEARTH_BIND", "NAS_BIND"]
        .into_iter()
        .find_map(|key| std::env::var(key).ok())
        .and_then(|bind| bind.rsplit(':').next()?.parse::<u16>().ok())
        .unwrap_or(8787)
}

/// The address the Connect page offers first: this computer's LAN address, or loopback when
/// there is none.
fn format_primary_url(lan_ip: Option<&str>, port: u16) -> String {
    match lan_ip {
        Some(ip) => format!("http://{ip}:{port}"),
        None => format!("http://127.0.0.1:{port}"),
    }
}

/// [`format_primary_url`] for this computer right now. The tray icon copies this.
pub(crate) fn primary_url(port: u16) -> String {
    format_primary_url(detect_lan_ip().as_deref(), port)
}

pub async fn info(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let port = server_port();
    let lan_ip = detect_lan_ip();
    let hostname = detect_hostname();
    let mdns = format!("{}.local", hostname.to_ascii_lowercase());
    let (tailscale_installed, tailscale_ip) = probe(detect_tailscale, (false, None)).await;
    let tunnel_value = tunnel::status_value(&state);
    // A configured public address wins over the built-in tunnel's link.
    let configured_public_url = public_url();
    let tunnel_url = state.tunnel.public_url();
    let public_url = configured_public_url.clone().or(tunnel_url);
    // The built-in tunnel needs no environment setup, so only a configured address warns.
    let warnings = remote_warnings(
        configured_public_url.as_deref(),
        state.trust_proxy,
        &bind_address(),
    );
    let primary_url = format_primary_url(lan_ip.as_deref(), port);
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
    if let Some(url) = &public_url {
        let label = if configured_public_url.is_some() {
            "Public address"
        } else {
            "Public link (Cloudflare tunnel)"
        };
        urls.push(json!({
            "label": label,
            "kind": "public",
            "url": url,
        }));
    }

    Ok(Json(json!({
        "primary_url": primary_url,
        "port": port,
        "hostname": hostname,
        "mdns": mdns,
        "lan_ip": lan_ip,
        "tailscale": {
            "installed": tailscale_installed,
            "ip": tailscale_ip,
            "url": tailscale_ip.as_deref().map(|ip| format!("http://{ip}:{port}")),
        },
        "cloudflared": { "installed": tunnel_value["cloudflared_installed"] },
        "public_url": public_url,
        "tunnel": tunnel_value,
        "trust_proxy": state.trust_proxy,
        "remote_warnings": warnings,
        "shares": share_count,
        "urls": urls,
    })))
}

#[cfg(test)]
mod primary_url_tests {
    use super::format_primary_url;

    #[test]
    fn prefers_the_lan_address() {
        assert_eq!(
            format_primary_url(Some("192.168.1.20"), 8787),
            "http://192.168.1.20:8787"
        );
    }

    #[test]
    fn falls_back_to_loopback() {
        assert_eq!(format_primary_url(None, 9000), "http://127.0.0.1:9000");
    }
}
