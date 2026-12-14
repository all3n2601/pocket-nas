use argon2::password_hash::{PasswordHash, PasswordHasher, PasswordVerifier, SaltString};
use argon2::Argon2;
use axum::extract::State;
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::db;
use crate::error::AppJson;
use crate::paths::{self, validate_share_name};
use crate::{error::ApiError, AppState};

const COOKIE: &str = "hearth_session";

#[derive(Debug, Clone, Serialize)]
pub struct UserOut {
    pub id: i64,
    pub username: String,
}

#[derive(Debug, Deserialize)]
pub struct SetupRequest {
    pub username: String,
    pub password: String,
    pub shares: Vec<SetupShare>,
    pub backup: SetupBackup,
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

fn set_cookie(token: &str) -> String {
    format!("{COOKIE}={token}; HttpOnly; SameSite=Lax; Path=/; Max-Age=2592000")
}

fn clear_cookie() -> String {
    format!("{COOKIE}=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0")
}

pub fn session_cookie(headers: &HeaderMap) -> Option<String> {
    let raw = headers.get(header::COOKIE)?.to_str().ok()?;
    let mut legacy = None;
    for part in raw.split(';') {
        let part = part.trim();
        if let Some(value) = part.strip_prefix("hearth_session=") {
            if !value.is_empty() {
                return Some(value.to_string());
            }
        }
        if let Some(value) = part.strip_prefix("nas_session=") {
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
    let cookie = session_cookie(headers);
    let bearer = bearer_token(headers);
    if cookie.is_none() && bearer.is_none() {
        return Err(ApiError::unauthorized());
    }
    let user = state.with_conn(|conn| {
        let now = db::now_rfc3339();
        if let Some(token) = &bearer {
            if let Some((id, username)) = db::find_session_user(conn, &token_hash(token), &now)? {
                return Ok(Some(UserOut { id, username }));
            }
        }
        if let Some(token) = &cookie {
            if let Some((id, username)) = db::find_session_user(conn, &token_hash(token), &now)? {
                return Ok(Some(UserOut { id, username }));
            }
        }
        Ok(None)
    })?;
    user.ok_or_else(ApiError::unauthorized)
}

fn auth_response(status: StatusCode, token: &str, user: UserOut) -> Response {
    let body = serde_json::json!({
        "token": token,
        "user": { "id": user.id, "username": user.username }
    });
    (
        status,
        [(header::SET_COOKIE, set_cookie(token))],
        Json(body),
    )
        .into_response()
}

fn issue_session(conn: &rusqlite::Connection, user_id: i64) -> Result<String, ApiError> {
    let token = random_hex(32);
    let now = db::now_rfc3339();
    db::insert_session(conn, &token_hash(&token), user_id, &now, &db::expires_rfc3339())?;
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
    AppJson(body): AppJson<SetupRequest>,
) -> Result<Response, ApiError> {
    let username = validate_username(&body.username)?;
    validate_password(&body.password)?;
    let shares = prepare_shares(&body.shares)?;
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
        let token = issue_session(&tx, user_id)?;
        tx.commit().map_err(crate::error::db_err)?;
        Ok((
            token,
            UserOut {
                id: user_id,
                username,
            },
        ))
    })?;
    Ok(auth_response(StatusCode::CREATED, &token, user))
}

pub async fn login(
    State(state): State<AppState>,
    AppJson(body): AppJson<LoginRequest>,
) -> Result<Response, ApiError> {
    let username = body.username.trim().to_string();
    let password = body.password;
    let user = state.with_conn(|conn| db::find_user(conn, &username))?;
    let Some(user) = user else {
        return Err(ApiError::invalid_credentials());
    };
    let hash = user.password_hash.clone();
    let ok = tokio::task::spawn_blocking(move || verify_password(&password, &hash))
        .await
        .map_err(|_| ApiError::internal())?;
    if !ok {
        return Err(ApiError::invalid_credentials());
    }
    let token = state.with_conn(|conn| issue_session(conn, user.id))?;
    Ok(auth_response(
        StatusCode::OK,
        &token,
        UserOut {
            id: user.id,
            username: user.username,
        },
    ))
}

pub async fn logout(State(state): State<AppState>, headers: HeaderMap) -> Response {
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
    (
        StatusCode::NO_CONTENT,
        [
            (header::SET_COOKIE, clear_cookie()),
            (
                header::SET_COOKIE,
                "nas_session=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0".to_string(),
            ),
        ],
    )
        .into_response()
}

pub async fn me(State(state): State<AppState>, headers: HeaderMap) -> Result<Json<UserOut>, ApiError> {
    Ok(Json(require(&state, &headers)?))
}
