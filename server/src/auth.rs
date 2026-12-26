use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::Argon2;
use std::net::SocketAddr;

use axum::extract::{ConnectInfo, FromRequestParts, State};
use axum::http::request::Parts;
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::db;
use crate::error::AppJson;
use crate::paths::{self, validate_share_name};
use crate::{error::ApiError, AppState};

const COOKIE: &str = "pocket_nas_session";

#[derive(Debug, Clone, Serialize)]
pub struct UserOut {
    pub id: i64,
    pub username: String,
    /// `owner`, `admin` or `member`.
    pub role: String,
}

#[derive(Debug, Deserialize)]
pub struct SetupRequest {
    pub username: String,
    pub password: String,
    #[serde(default)]
    pub device_name: Option<String>,
    pub shares: Vec<SetupShare>,
    pub backup: SetupBackup,
    /// Opt in to the sample folder as one more share. See `sample.rs`.
    #[serde(default)]
    pub sample_files: bool,
}

#[derive(Debug, Deserialize)]
pub struct SetupShare {
    pub name: String,
    pub path: String,
    pub writable: bool,
}

#[derive(Debug, Deserialize)]
pub struct SetupBackup {
    pub share_path: String,
    pub folder: String,
}

#[derive(Debug, Deserialize)]
pub struct LoginRequest {
    pub username: String,
    pub password: String,
    #[serde(default)]
    pub device_name: Option<String>,
}

#[derive(Serialize)]
pub(crate) struct SetupStatus {
    setup_required: bool,
}

pub fn random_hex(nbytes: usize) -> String {
    let mut buf = vec![0u8; nbytes];
    getrandom::getrandom(&mut buf).expect("getrandom");
    hex::encode(buf)
}

pub fn token_hash(token: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(token.as_bytes());
    hex::encode(hasher.finalize())
}

pub fn hash_password(password: &str) -> Result<String, ApiError> {
    let salt = SaltString::generate(&mut argon2::password_hash::rand_core::OsRng);
    let hash = Argon2::default()
        .hash_password(password.as_bytes(), &salt)
        .map_err(|_| ApiError::internal())?;
    Ok(hash.to_string())
}

pub fn verify_password(password: &str, encoded: &str) -> bool {
    let Ok(parsed) = PasswordHash::new(encoded) else {
        return false;
    };
    Argon2::default()
        .verify_password(password.as_bytes(), &parsed)
        .is_ok()
}

pub fn validate_username(username: &str) -> Result<String, ApiError> {
    let username = username.trim();
    let len = username.chars().count();
    if !(1..=64).contains(&len) || username.chars().any(|ch| ch.is_control()) {
        return Err(ApiError::bad("invalid username"));
    }
    Ok(username.to_string())
}

pub fn validate_password(password: &str) -> Result<(), ApiError> {
    let len = password.chars().count();
    if !(8..=200).contains(&len) {
        return Err(ApiError::bad("invalid password"));
    }
    Ok(())
}

fn set_cookie(token: &str, secure: bool) -> String {
    let secure = if secure { "; Secure" } else { "" };
    format!("{COOKIE}={token}; HttpOnly; SameSite=Lax; Path=/; Max-Age=2592000{secure}")
}

fn clear_cookie(secure: bool) -> String {
    let secure = if secure { "; Secure" } else { "" };
    format!("{COOKIE}=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0{secure}")
}

/// The session cookie is `Secure` only when the request arrived over HTTPS
/// through a trusted proxy (`POCKET_NAS_TRUST_PROXY=1`, or the built-in tunnel's
/// `cloudflared`, see `AppState::proxy_trusted_for`) and the last
/// `X-Forwarded-Proto` value is `https`. Plain-HTTP LAN access keeps working
/// without it.
pub(crate) fn should_mark_secure_cookie(headers: &HeaderMap, trust_proxy: bool) -> bool {
    if !trust_proxy {
        return false;
    }
    headers
        .get_all("x-forwarded-proto")
        .iter()
        .next_back()
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.rsplit(',').next())
        .map(|v| v.trim())
        .is_some_and(|proto| proto.eq_ignore_ascii_case("https"))
}

pub fn session_cookie(headers: &HeaderMap) -> Option<String> {
    let raw = headers.get(header::COOKIE)?.to_str().ok()?;
    let mut legacy = None;
    for part in raw.split(';') {
        let part = part.trim();
        if let Some(value) = part.strip_prefix("pocket_nas_session=") {
            if !value.is_empty() {
                return Some(value.to_string());
            }
        }
        if let Some(value) = part
            .strip_prefix("hearth_session=")
            .or_else(|| part.strip_prefix("nas_session="))
        {
            if !value.is_empty() {
                legacy = Some(value.to_string());
            }
        }
    }
    legacy
}

pub fn bearer_token(headers: &HeaderMap) -> Option<String> {
    let value = headers.get(header::AUTHORIZATION)?.to_str().ok()?;
    let (scheme, token) = value.split_once(' ')?;
    let token = token.trim();
    if scheme.eq_ignore_ascii_case("bearer") && !token.is_empty() {
        Some(token.to_string())
    } else {
        None
    }
}

pub fn require(state: &AppState, headers: &HeaderMap) -> Result<UserOut, ApiError> {
    require_session(state, headers).map(|(user, _)| user)
}

/// Like [`require`], also returning the hash of the session token that was presented.
pub fn require_session(
    state: &AppState,
    headers: &HeaderMap,
) -> Result<(UserOut, String), ApiError> {
    let cookie = session_cookie(headers);
    let bearer = bearer_token(headers);
    if cookie.is_none() && bearer.is_none() {
        return Err(ApiError::unauthorized());
    }
    let found = state.with_conn(|conn| {
        let now = db::now_rfc3339();
        for token in bearer.iter().chain(cookie.iter()) {
            let hash = token_hash(token);
            if let Some((id, username, role)) = db::find_session_user(conn, &hash, &now)? {
                let _ = db::touch_session(conn, &hash, &now);
                return Ok(Some((UserOut { id, username, role }, hash)));
            }
        }
        Ok(None)
    })?;
    found.ok_or_else(ApiError::unauthorized)
}

fn auth_response(status: StatusCode, token: &str, user: UserOut, secure: bool) -> Response {
    let body = serde_json::json!({
        "token": token,
        "user": { "id": user.id, "username": user.username, "role": user.role }
    });
    (
        status,
        [(header::SET_COOKIE, set_cookie(token, secure))],
        Json(body),
    )
        .into_response()
}

/// Name, user agent and address for a new session. A usable `device_name` from the
/// client wins; otherwise the label comes from the `User-Agent`.
struct NewSession {
    device_name: String,
    user_agent: String,
    ip: String,
}

fn new_session_info(device_name: Option<&str>, headers: &HeaderMap, ip: String) -> NewSession {
    let user_agent: String = headers
        .get(header::USER_AGENT)
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .chars()
        .take(300)
        .collect();
    let device_name = crate::sessions::clean_device_name(device_name)
        .unwrap_or_else(|| crate::sessions::label_from_user_agent(&user_agent));
    NewSession {
        device_name,
        user_agent,
        ip,
    }
}

fn issue_session(
    conn: &rusqlite::Connection,
    user_id: i64,
    info: &NewSession,
) -> Result<String, ApiError> {
    let token = random_hex(32);
    let now = db::now_rfc3339();
    let meta = db::SessionMeta {
        device_name: &info.device_name,
        user_agent: &info.user_agent,
        ip: &info.ip,
    };
    db::insert_session(
        conn,
        &token_hash(&token),
        user_id,
        &now,
        &db::expires_rfc3339(),
        &meta,
    )?;
    Ok(token)
}

pub async fn setup_status(State(state): State<AppState>) -> Result<Json<SetupStatus>, ApiError> {
    let required = state.with_conn(|conn| Ok(db::user_count(conn)? == 0))?;
    Ok(Json(SetupStatus {
        setup_required: required,
    }))
}

struct PreparedShare {
    name: String,
    path: std::path::PathBuf,
    writable: bool,
}

fn prepare_shares(shares: &[SetupShare]) -> Result<Vec<PreparedShare>, ApiError> {
    if shares.is_empty() {
        return Err(ApiError::bad("at least one share is required"));
    }
    let mut prepared = Vec::with_capacity(shares.len());
    for share in shares {
        let name = validate_share_name(&share.name)?;
        let path = paths::prepare_share_dir(&share.path)?;
        if prepared
            .iter()
            .any(|existing: &PreparedShare| paths::same_path(&existing.path, &path))
        {
            return Err(ApiError::conflict("duplicate share path"));
        }
        prepared.push(PreparedShare {
            name,
            path,
            writable: share.writable,
        });
    }
    Ok(prepared)
}

pub async fn setup(
    State(state): State<AppState>,
    Peer(peer): Peer,
    headers: HeaderMap,
    AppJson(mut body): AppJson<SetupRequest>,
) -> Result<Response, ApiError> {
    let info = new_session_info(
        body.device_name.as_deref(),
        &headers,
        request_ip(&state, &headers, peer),
    );
    let username = validate_username(&body.username)?;
    validate_password(&body.password)?;
    if body.sample_files {
        let path = crate::sample::prepare_for_setup(&state)?;
        if body.backup.share_path.trim().is_empty() {
            body.backup.share_path = path.clone();
        }
        body.shares.push(SetupShare {
            name: crate::sample::SHARE_NAME.to_string(),
            path,
            writable: true,
        });
    }
    let shares = prepare_shares(&body.shares)?;
    for share in &shares {
        crate::files::reject_data_dir(&state, &share.path)?;
    }
    let backup_path = paths::prepare_share_dir(&body.backup.share_path)?;
    if !shares
        .iter()
        .any(|share| paths::same_path(&share.path, &backup_path))
    {
        return Err(ApiError::bad("backup share must be one of the shares"));
    }
    let folder = paths::normalize_folder(&body.backup.folder)?;
    // Hash before taking the database lock.
    let password = body.password.clone();
    let password_hash = tokio::task::spawn_blocking(move || hash_password(&password))
        .await
        .map_err(|_| ApiError::internal())??;

    let (token, user) = state.with_conn(|conn| {
        let tx = db::begin_immediate(conn)?;
        if db::user_count(&tx)? > 0 {
            return Err(ApiError::forbidden("setup already completed"));
        }
        let now = db::now_rfc3339();
        let user_id = db::insert_user(&tx, &username, &password_hash, &now)?;
        for share in &shares {
            db::insert_share(
                &tx,
                &share.name,
                &share.path.to_string_lossy(),
                share.writable,
                &now,
            )?;
        }
        let backup_share = shares
            .iter()
            .find(|share| paths::same_path(&share.path, &backup_path))
            .ok_or_else(|| ApiError::bad("backup share must be one of the shares"))?;
        // The row id is assigned in insert order. Re-read by canonical path.
        let stored = db::list_shares(&tx)?;
        let share_id = stored
            .iter()
            .find(|share| paths::same_path(std::path::Path::new(&share.path), &backup_share.path))
            .map(|share| share.id)
            .ok_or_else(ApiError::internal)?;
        db::set_setting(&tx, "backup_share_id", &share_id.to_string())?;
        db::set_setting(&tx, "backup_folder", &folder)?;
        let token = issue_session(&tx, user_id, &info)?;
        tx.commit().map_err(crate::error::db_err)?;
        Ok((
            token,
            UserOut {
                id: user_id,
                username,
                role: "owner".to_string(),
            },
        ))
    })?;
    if body.sample_files {
        crate::sample::finish_setup(&state).await;
    }
    let secure = should_mark_secure_cookie(&headers, state.proxy_trusted_for(peer));
    Ok(auth_response(StatusCode::CREATED, &token, user, secure))
}

/// The TCP peer address, when the server was started with connect info.
/// Tests that serve the router directly have none.
pub(crate) struct Peer(pub Option<SocketAddr>);

impl<S: Send + Sync> FromRequestParts<S> for Peer {
    type Rejection = std::convert::Infallible;

    async fn from_request_parts(parts: &mut Parts, _state: &S) -> Result<Self, Self::Rejection> {
        Ok(Peer(
            parts
                .extensions
                .get::<ConnectInfo<SocketAddr>>()
                .map(|c| c.0),
        ))
    }
}

/// A valid argon2 hash of a throwaway password. Unknown usernames are verified
/// against it so response time does not reveal whether an account exists.
fn dummy_hash() -> &'static str {
    static HASH: std::sync::OnceLock<String> = std::sync::OnceLock::new();
    HASH.get_or_init(|| hash_password("pocket-nas-dummy-password").unwrap_or_default())
}

pub(crate) fn unix_now() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// The address used for rate limiting. Behind a proxy the operator trusts
/// (`POCKET_NAS_TRUST_PROXY=1`) it is the last `X-Forwarded-For` entry, the one that proxy
/// appended; anything earlier is client-controlled. Otherwise it is the TCP peer.
/// IPv6 addresses are grouped by their /48 prefix (a customer's usual allocation) so one site cannot
/// dodge the limit, or fill the tracker, by rotating through its own /64s.
pub(crate) fn client_ip(
    headers: &HeaderMap,
    peer: Option<SocketAddr>,
    trust_proxy: bool,
) -> String {
    let forwarded = trust_proxy.then(|| last_forwarded_for(headers)).flatten();
    rate_limit_key(forwarded.or_else(|| peer.map(|p| p.ip())))
}

/// The last `X-Forwarded-For` address. Several header lines count as one list in order;
/// the proxy's entry is the last.
fn last_forwarded_for(headers: &HeaderMap) -> Option<std::net::IpAddr> {
    headers
        .get_all("x-forwarded-for")
        .iter()
        .next_back()
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.rsplit(',').next())
        .and_then(|v| v.trim().parse::<std::net::IpAddr>().ok())
}

fn rate_limit_key(ip: Option<std::net::IpAddr>) -> String {
    match ip {
        // Dual-stack sockets report IPv4 clients as ::ffff:a.b.c.d; key those by the IPv4 address.
        Some(std::net::IpAddr::V6(v6)) => match v6.to_ipv4_mapped() {
            Some(v4) => v4.to_string(),
            None => {
                let s = v6.segments();
                format!("{:x}:{:x}:{:x}::/48", s[0], s[1], s[2])
            }
        },
        Some(ip) => ip.to_string(),
        None => "unknown".to_string(),
    }
}

/// [`client_ip`] for a request to this server. Without `POCKET_NAS_TRUST_PROXY`, a request from
/// a loopback peer while the built-in Cloudflare tunnel is on came through `cloudflared`: the
/// real client is `CF-Connecting-IP` (falling back to the last `X-Forwarded-For` entry). That
/// header is only believed in this case, never from other peers or behind an operator's own proxy.
pub(crate) fn request_ip(
    state: &AppState,
    headers: &HeaderMap,
    peer: Option<SocketAddr>,
) -> String {
    if !state.trust_proxy && state.tunnel_peer(peer) {
        let real = headers
            .get("cf-connecting-ip")
            .and_then(|v| v.to_str().ok())
            .and_then(|v| v.trim().parse::<std::net::IpAddr>().ok())
            .or_else(|| last_forwarded_for(headers));
        return rate_limit_key(real.or_else(|| peer.map(|p| p.ip())));
    }
    client_ip(headers, peer, state.trust_proxy)
}

/// A request that carries `X-Forwarded-For` from a loopback or private address, while proxy
/// trust is off, almost certainly came through a reverse proxy or tunnel: every client then
/// shares that one address and one person's mistakes lock everyone out.
pub(crate) fn should_warn_about_proxy(
    headers: &HeaderMap,
    peer: Option<SocketAddr>,
    trust_proxy: bool,
) -> bool {
    if trust_proxy || !headers.contains_key("x-forwarded-for") {
        return false;
    }
    match peer.map(|p| p.ip()) {
        Some(std::net::IpAddr::V4(ip)) => ip.is_loopback() || ip.is_private() || ip.is_link_local(),
        Some(std::net::IpAddr::V6(ip)) => ip.is_loopback() || (ip.segments()[0] & 0xfe00) == 0xfc00,
        None => false,
    }
}

pub async fn login(
    State(state): State<AppState>,
    Peer(peer): Peer,
    headers: HeaderMap,
    AppJson(body): AppJson<LoginRequest>,
) -> Result<Response, ApiError> {
    let username = body.username.trim().to_string();
    let password = body.password.clone();
    let ip = request_ip(&state, &headers, peer);
    if should_warn_about_proxy(&headers, peer, state.proxy_trusted_for(peer))
        && !state
            .proxy_warned
            .swap(true, std::sync::atomic::Ordering::Relaxed)
    {
        tracing::warn!(
            "login arrived through a proxy but POCKET_NAS_TRUST_PROXY is not set: all clients share one address for \
             lockout purposes. Set POCKET_NAS_TRUST_PROXY=1 if that proxy is yours."
        );
    }
    // Counts this attempt before the slow password check so parallel guesses cannot
    // all pass the lock; a successful login hands the count back below.
    if let Err(retry_after) = state.limiter.begin_attempt(&username, &ip, unix_now()) {
        return Err(ApiError::too_many(retry_after));
    }
    let user = state.with_conn(|conn| db::find_user(conn, &username))?;
    let (hash, known) = match &user {
        Some(user) => (user.password_hash.clone(), true),
        None => (dummy_hash().to_string(), false),
    };
    let ok = tokio::task::spawn_blocking(move || verify_password(&password, &hash))
        .await
        .map_err(|_| ApiError::internal())?;
    let Some(user) = user.filter(|_| known && ok) else {
        return Err(ApiError::invalid_credentials());
    };
    state.limiter.finish_success(&username, &ip);
    let info = new_session_info(body.device_name.as_deref(), &headers, ip);
    let token = state.with_conn(|conn| issue_session(conn, user.id, &info))?;
    let secure = should_mark_secure_cookie(&headers, state.proxy_trusted_for(peer));
    Ok(auth_response(
        StatusCode::OK,
        &token,
        UserOut {
            id: user.id,
            username: user.username,
            role: user.role,
        },
        secure,
    ))
}

/// `Set-Cookie` headers that remove the session cookie (and the pre-rename ones).
pub(crate) fn clear_cookies(
    secure: bool,
) -> axum::response::AppendHeaders<[(header::HeaderName, String); 3]> {
    // AppendHeaders, not a plain array: a plain array would keep only the last Set-Cookie.
    let secure_suffix = if secure { "; Secure" } else { "" };
    axum::response::AppendHeaders([
        (header::SET_COOKIE, clear_cookie(secure)),
        (
            header::SET_COOKIE,
            format!("hearth_session=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0{secure_suffix}"),
        ),
        (
            header::SET_COOKIE,
            format!("nas_session=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0{secure_suffix}"),
        ),
    ])
}

pub async fn logout(
    State(state): State<AppState>,
    Peer(peer): Peer,
    headers: HeaderMap,
) -> Response {
    let cookie = session_cookie(&headers);
    let bearer = bearer_token(&headers);
    let _ = state.with_conn(|conn| {
        if let Some(token) = &cookie {
            db::delete_session(conn, &token_hash(token))?;
        }
        if let Some(token) = &bearer {
            if cookie.as_deref() != Some(token.as_str()) {
                db::delete_session(conn, &token_hash(token))?;
            }
        }
        Ok(())
    });
    let secure = should_mark_secure_cookie(&headers, state.proxy_trusted_for(peer));
    (StatusCode::NO_CONTENT, clear_cookies(secure)).into_response()
}

pub async fn me(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<UserOut>, ApiError> {
    Ok(Json(require(&state, &headers)?))
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    fn peer(ip: &str) -> Option<SocketAddr> {
        Some(format!("{ip}:5000").parse().unwrap())
    }

    fn peer_v6(ip: &str) -> Option<SocketAddr> {
        Some(format!("[{ip}]:5000").parse().unwrap())
    }

    fn forwarded(value: &str) -> HeaderMap {
        let mut h = HeaderMap::new();
        h.insert("x-forwarded-for", HeaderValue::from_str(value).unwrap());
        h
    }

    #[test]
    fn client_ip_uses_peer_by_default() {
        assert_eq!(
            client_ip(&HeaderMap::new(), peer("10.0.0.7"), false),
            "10.0.0.7"
        );
    }

    #[test]
    fn client_ip_ignores_forwarded_header_unless_trusted() {
        assert_eq!(
            client_ip(&forwarded("9.9.9.9"), peer("10.0.0.7"), false),
            "10.0.0.7"
        );
    }

    #[test]
    fn client_ip_uses_the_entry_the_trusted_proxy_appended() {
        // A client can write anything at the start of the header; the proxy adds the real address last.
        assert_eq!(
            client_ip(&forwarded("6.6.6.6, 9.9.9.9"), peer("10.0.0.7"), true),
            "9.9.9.9"
        );
    }

    #[test]
    fn client_ip_reads_the_last_of_several_forwarded_header_lines() {
        let mut h = HeaderMap::new();
        h.append("x-forwarded-for", HeaderValue::from_static("6.6.6.6"));
        h.append(
            "x-forwarded-for",
            HeaderValue::from_static("5.5.5.5, 9.9.9.9"),
        );
        assert_eq!(client_ip(&h, peer("10.0.0.7"), true), "9.9.9.9");
    }

    #[test]
    fn client_ip_keys_ipv4_mapped_addresses_by_their_ipv4_address() {
        assert_eq!(
            client_ip(&HeaderMap::new(), peer_v6("::ffff:192.168.1.20"), false),
            "192.168.1.20"
        );
        assert_eq!(
            client_ip(&HeaderMap::new(), peer_v6("::ffff:192.168.1.21"), false),
            "192.168.1.21"
        );
        assert_eq!(
            client_ip(&forwarded("::ffff:9.9.9.9"), peer("10.0.0.7"), true),
            "9.9.9.9"
        );
    }

    #[test]
    fn client_ip_ignores_an_unparseable_forwarded_value() {
        assert_eq!(
            client_ip(&forwarded("not-an-ip"), peer("10.0.0.7"), true),
            "10.0.0.7"
        );
        assert_eq!(
            client_ip(&forwarded(&"9".repeat(5000)), peer("10.0.0.7"), true),
            "10.0.0.7"
        );
    }

    #[test]
    fn client_ip_groups_ipv6_addresses_by_their_48_bit_prefix() {
        // A customer is usually given a /48 to /56, so rotating through its /64s must not mint new keys.
        let a = client_ip(
            &HeaderMap::new(),
            peer_v6("2001:db8:1:2:aaaa:bbbb:cccc:dddd"),
            false,
        );
        let b = client_ip(
            &HeaderMap::new(),
            peer_v6("2001:db8:1:ffff:1111:2222:3333:4444"),
            false,
        );
        let other = client_ip(&HeaderMap::new(), peer_v6("2001:db8:2:2::1"), false);
        assert_eq!(a, b);
        assert_ne!(a, other);
    }

    #[test]
    fn warns_about_a_proxy_only_when_one_seems_to_be_in_front() {
        let fwd = forwarded("9.9.9.9");
        assert!(should_warn_about_proxy(&fwd, peer("127.0.0.1"), false));
        assert!(should_warn_about_proxy(&fwd, peer("192.168.1.5"), false));
        assert!(
            !should_warn_about_proxy(&fwd, peer("127.0.0.1"), true),
            "already trusted"
        );
        assert!(
            !should_warn_about_proxy(&fwd, peer("8.8.8.8"), false),
            "a public client sending the header is just a client"
        );
        assert!(
            !should_warn_about_proxy(&HeaderMap::new(), peer("127.0.0.1"), false),
            "no header, no proxy"
        );
    }

    #[test]
    fn client_ip_unknown_without_peer() {
        assert_eq!(client_ip(&HeaderMap::new(), None, false), "unknown");
        assert_eq!(client_ip(&HeaderMap::new(), None, true), "unknown");
    }

    #[test]
    fn trusted_proxy_without_header_falls_back_to_peer() {
        assert_eq!(
            client_ip(&HeaderMap::new(), peer("10.0.0.7"), true),
            "10.0.0.7"
        );
    }
}
