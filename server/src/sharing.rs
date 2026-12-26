//! Sharing & people: Expiring share/upload links (optional password), activity log,
//! and multi-user management.

use std::path::PathBuf;

use axum::body::Body;
use axum::extract::{Multipart, Path as AxumPath, Query, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use chrono::{DateTime, Duration, SecondsFormat, Utc};
use rusqlite::{params, OptionalExtension};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::io::AsyncWriteExt;
use tokio_util::io::ReaderStream;

use crate::auth::Peer;
use crate::error::{db_err, is_constraint, ApiError, AppJson};
use crate::{auth, db, paths, AppState};

const MAX_PUBLIC_UPLOAD_BYTES: u64 = 256 * 1024 * 1024;
const MAX_PUBLIC_UPLOAD_FILES: usize = 50;

fn link_password<'a>(headers: &'a HeaderMap, query: &'a LinkAccessQuery) -> Option<&'a str> {
    headers
        .get("x-link-password")
        .and_then(|v| v.to_str().ok())
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .or(query.password.as_deref())
}

pub(crate) fn require_admin(state: &AppState, user_id: i64) -> Result<(), ApiError> {
    let role: String = state.with_conn(|conn| {
        conn.query_row(
            "SELECT role FROM users WHERE id = ?1",
            params![user_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(db_err)?
        .ok_or_else(ApiError::unauthorized)
    })?;
    if role == "owner" || role == "admin" {
        Ok(())
    } else {
        Err(ApiError::forbidden("admin role required"))
    }
}

#[derive(Deserialize)]
pub struct CreateLinkBody {
    pub share_id: i64,
    pub path: String,
    #[serde(default = "default_mode")]
    pub mode: String,
    pub password: Option<String>,
    pub expires_in_hours: Option<i64>,
}

fn default_mode() -> String {
    "download".to_string()
}

#[derive(Deserialize)]
pub struct LinkAccessQuery {
    pub password: Option<String>,
}

#[derive(Deserialize)]
pub struct CreateUserBody {
    pub username: String,
    pub password: String,
    #[serde(default = "default_role")]
    pub role: String,
}

fn default_role() -> String {
    "member".to_string()
}

pub async fn list_links(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT l.token, l.share_id, s.name, l.path, l.mode, l.password_hash IS NOT NULL,
                        l.expires_at, l.downloads, l.created_at
                 FROM share_links l
                 JOIN shares s ON s.id = l.share_id
                 ORDER BY l.created_at DESC",
            )
            .map_err(db_err)?;
        let links = stmt
            .query_map([], |r| {
                Ok(json!({
                    "token": r.get::<_, String>(0)?,
                    "share_id": r.get::<_, i64>(1)?,
                    "share_name": r.get::<_, String>(2)?,
                    "path": r.get::<_, String>(3)?,
                    "mode": r.get::<_, String>(4)?,
                    "has_password": r.get::<_, bool>(5)?,
                    "expires_at": r.get::<_, Option<String>>(6)?,
                    "downloads": r.get::<_, i64>(7)?,
                    "created_at": r.get::<_, String>(8)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "links": links }))
    })?;
    Ok(Json(body))
}

pub async fn create_link(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<CreateLinkBody>,
) -> Result<Response, ApiError> {
    let user = auth::require(&state, &headers)?;
    let mode = match body.mode.as_str() {
        "download" | "upload" => body.mode.clone(),
        _ => return Err(ApiError::bad("mode must be download or upload")),
    };
    let rel = paths::normalize_relative(&body.path)?.join("/");
    let password_hash = match body
        .password
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        Some(pw) => Some(auth::hash_password(pw)?),
        None => None,
    };
    let expires_at = body.expires_in_hours.filter(|&h| h > 0).map(|h| {
        (Utc::now() + Duration::hours(h.min(24 * 365))).to_rfc3339_opts(SecondsFormat::Secs, true)
    });
    let token = auth::random_hex(16);
    let now = db::now_rfc3339();
    let share_name = state.with_conn(|conn| {
        let share = db::get_share(conn, body.share_id)?.ok_or_else(|| ApiError::not_found("share not found"))?;
        let root = PathBuf::from(&share.path);
        if !root.is_dir() {
            return Err(ApiError::offline());
        }
        if mode == "upload" {
            if !share.writable {
                return Err(ApiError::read_only());
            }
            paths::resolve_existing_dir(&root, &rel)?;
        } else {
            paths::resolve_existing_file(&root, &rel)?;
        }
        conn.execute(
            "INSERT INTO share_links (token, share_id, path, mode, password_hash, expires_at, downloads, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, 0, ?7)",
            params![token, body.share_id, rel, mode, password_hash, expires_at, now],
        )
        .map_err(db_err)?;
        db::log_activity(conn, &user.username, "share_link", &format!("{}/{}", share.name, rel), &mode);
        Ok(share.name)
    })?;

    Ok((
        StatusCode::CREATED,
        Json(json!({
            "token": token,
            "share_id": body.share_id,
            "share_name": share_name,
            "path": rel,
            "mode": mode,
            "has_password": password_hash.is_some(),
            "expires_at": expires_at,
            "downloads": 0,
            "created_at": now,
        })),
    )
        .into_response())
}

pub async fn delete_link(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(token): AxumPath<String>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    state.with_conn(|conn| {
        let n = conn
            .execute("DELETE FROM share_links WHERE token = ?1", params![token])
            .map_err(db_err)?;
        if n == 0 {
            return Err(ApiError::not_found("share link not found"));
        }
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

/// A `share_links` row: share id, path, mode, password hash, expiry.
type LinkRow = (i64, String, String, Option<String>, Option<String>);

/// Finds a live link and checks its password. Guessing a link password is rate limited per link
/// and per client address with the same limiter as sign-in (5 wrong guesses lock the link for
/// 15 minutes, 20 from one address lock that address), and the slow hash runs off the async
/// runtime and outside the database lock.
async fn load_valid_link(
    state: &AppState,
    token: &str,
    supplied_password: Option<&str>,
    ip: &str,
) -> Result<(i64, String, String, db::ShareRecord), ApiError> {
    let (share_id, path, mode, pw_hash) = state.with_conn(|conn| {
        let row: Option<LinkRow> = conn
            .query_row(
                "SELECT share_id, path, mode, password_hash, expires_at FROM share_links WHERE token = ?1",
                params![token],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
            )
            .optional()
            .map_err(db_err)?;
        let Some((share_id, path, mode, pw_hash, expires_at)) = row else {
            return Err(ApiError::not_found("link not found"));
        };
        if let Some(exp) = expires_at {
            if let Ok(dt) = DateTime::parse_from_rfc3339(&exp) {
                if dt < Utc::now() {
                    return Err(ApiError::forbidden("link has expired"));
                }
            }
        }
        Ok((share_id, path, mode, pw_hash))
    })?;
    if let Some(hash) = pw_hash {
        let candidate = supplied_password.unwrap_or("").to_string();
        if candidate.is_empty() {
            return Err(ApiError::unauthorized());
        }
        let key = format!("link:{token}");
        if let Err(retry_after) = state.limiter.begin_attempt(&key, ip, auth::unix_now()) {
            return Err(ApiError::too_many(retry_after));
        }
        let ok = tokio::task::spawn_blocking(move || auth::verify_password(&candidate, &hash))
            .await
            .map_err(|_| ApiError::internal())?;
        if !ok {
            return Err(ApiError::unauthorized());
        }
        state.limiter.finish_success(&key, ip);
    }
    let share = state.with_conn(|conn| {
        db::get_share(conn, share_id)?.ok_or_else(|| ApiError::not_found("share not found"))
    })?;
    Ok((share_id, path, mode, share))
}

pub async fn public_link_meta(
    State(state): State<AppState>,
    AxumPath(token): AxumPath<String>,
) -> Result<Json<Value>, ApiError> {
    let body = state.with_conn(|conn| {
        let row: Option<(String, String, bool, Option<String>, String)> = conn
            .query_row(
                "SELECT l.path, l.mode, l.password_hash IS NOT NULL, l.expires_at, s.name
                 FROM share_links l
                 JOIN shares s ON s.id = l.share_id
                 WHERE l.token = ?1",
                params![token],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?)),
            )
            .optional()
            .map_err(db_err)?;
        let Some((path, mode, has_password, expires_at, share_name)) = row else {
            return Err(ApiError::not_found("link not found"));
        };
        let expired = expires_at
            .as_deref()
            .and_then(|s| DateTime::parse_from_rfc3339(s).ok())
            .map(|dt| dt < Utc::now())
            .unwrap_or(false);
        let name = path.rsplit('/').next().unwrap_or(&share_name).to_string();
        Ok(json!({
            "name": name,
            "share_name": share_name,
            "mode": mode,
            "has_password": has_password,
            "expired": expired,
            "expires_at": expires_at,
        }))
    })?;
    Ok(Json(body))
}

pub async fn public_link_download(
    State(state): State<AppState>,
    Peer(peer): Peer,
    headers: HeaderMap,
    AxumPath(token): AxumPath<String>,
    Query(query): Query<LinkAccessQuery>,
) -> Result<Response, ApiError> {
    let ip = auth::request_ip(&state, &headers, peer);
    let (_share_id, path, mode, share) =
        load_valid_link(&state, &token, link_password(&headers, &query), &ip).await?;
    if mode != "download" {
        return Err(ApiError::forbidden("this link is for uploads only"));
    }
    let root = PathBuf::from(&share.path);
    if !root.is_dir() {
        return Err(ApiError::offline());
    }
    let resolved = paths::resolve_existing_file(&root, &path)?;
    let file = tokio::fs::File::open(&resolved.absolute).await?;
    let size = file.metadata().await?.len();
    let name = resolved.relative.rsplit('/').next().unwrap_or("download");
    let _ = state.with_conn(|conn| {
        conn.execute(
            "UPDATE share_links SET downloads = downloads + 1 WHERE token = ?1",
            params![token],
        )
        .map_err(db_err)?;
        Ok(())
    });
    let stream = ReaderStream::new(file);
    Ok((
        StatusCode::OK,
        [
            (
                header::CONTENT_TYPE,
                paths::content_type_for(name).to_string(),
            ),
            (
                header::CONTENT_DISPOSITION,
                paths::content_disposition(name),
            ),
            (header::CONTENT_LENGTH, size.to_string()),
        ],
        Body::from_stream(stream),
    )
        .into_response())
}

pub async fn public_link_upload(
    State(state): State<AppState>,
    Peer(peer): Peer,
    headers: HeaderMap,
    AxumPath(token): AxumPath<String>,
    Query(query): Query<LinkAccessQuery>,
    mut multipart: Multipart,
) -> Result<Json<Value>, ApiError> {
    let ip = auth::request_ip(&state, &headers, peer);
    let (_share_id, path, mode, share) =
        load_valid_link(&state, &token, link_password(&headers, &query), &ip).await?;
    if mode != "upload" {
        return Err(ApiError::forbidden("this link is read-only"));
    }
    if !share.writable {
        return Err(ApiError::read_only());
    }
    let root = PathBuf::from(&share.path);
    if !root.is_dir() {
        return Err(ApiError::offline());
    }
    let dir = paths::resolve_existing_dir(&root, &path)?;
    let mut uploaded = Vec::new();
    // The limit is for the whole request, not per file, so one request cannot add up to more.
    let mut request_total: u64 = 0;
    while let Some(mut field) = multipart
        .next_field()
        .await
        .map_err(|_| ApiError::bad("invalid upload"))?
    {
        if uploaded.len() >= MAX_PUBLIC_UPLOAD_FILES {
            return Err(ApiError::bad("too many files in one upload"));
        }
        let raw_name = field.file_name().unwrap_or("upload.bin").to_string();
        let safe = paths::safe_filename(&raw_name)?;
        let (final_name, std_file, dest) = paths::allocate_new_file(&dir.absolute, &safe)?;
        let mut file = tokio::fs::File::from_std(std_file);
        let write_result: Result<(), ApiError> = async {
            while let Some(chunk) = field
                .chunk()
                .await
                .map_err(|_| ApiError::bad("failed to read upload"))?
            {
                request_total = request_total.saturating_add(chunk.len() as u64);
                if request_total > MAX_PUBLIC_UPLOAD_BYTES {
                    return Err(ApiError::bad("upload exceeds 256 MB link limit"));
                }
                file.write_all(&chunk).await?;
            }
            file.flush().await?;
            Ok(())
        }
        .await;
        if let Err(err) = write_result {
            drop(file);
            let _ = tokio::fs::remove_file(&dest).await;
            return Err(err);
        }
        uploaded.push(final_name);
    }
    state.index_touch();
    Ok(Json(json!({ "uploaded": uploaded })))
}

// --- Activity Log ---

pub async fn list_activity(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT id, actor, action, target, detail, created_at
                 FROM activity_log
                 ORDER BY id DESC
                 LIMIT 100",
            )
            .map_err(db_err)?;
        let events = stmt
            .query_map([], |r| {
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "actor": r.get::<_, String>(1)?,
                    "action": r.get::<_, String>(2)?,
                    "target": r.get::<_, String>(3)?,
                    "detail": r.get::<_, String>(4)?,
                    "created_at": r.get::<_, String>(5)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "events": events }))
    })?;
    Ok(Json(body))
}

// --- Multi-user management ---

pub async fn list_users(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare("SELECT id, username, role, created_at FROM users ORDER BY id ASC")
            .map_err(db_err)?;
        let users = stmt
            .query_map([], |r| {
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "username": r.get::<_, String>(1)?,
                    "role": r.get::<_, String>(2)?,
                    "created_at": r.get::<_, String>(3)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "users": users }))
    })?;
    Ok(Json(body))
}

pub async fn create_user(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<CreateUserBody>,
) -> Result<Response, ApiError> {
    let actor = auth::require(&state, &headers)?;
    require_admin(&state, actor.id)?;
    let username = body.username.trim().to_string();
    if username.is_empty() || username.len() > 64 {
        return Err(ApiError::bad("invalid username"));
    }
    if body.password.len() < 8 {
        return Err(ApiError::bad("password must be at least 8 characters"));
    }
    let role = match body.role.as_str() {
        "owner" | "admin" | "member" => body.role.clone(),
        _ => "member".to_string(),
    };
    let hash = auth::hash_password(&body.password)?;
    let now = db::now_rfc3339();
    let out = state.with_conn(|conn| {
        let res = conn.execute(
            "INSERT INTO users (username, password_hash, role, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![username, hash, role, now],
        );
        if let Err(err) = res {
            if is_constraint(&err) {
                return Err(ApiError::conflict("username already exists"));
            }
            return Err(db_err(err));
        }
        let id = conn.last_insert_rowid();
        db::log_activity(conn, &actor.username, "user_create", &username, &role);
        Ok(json!({ "id": id, "username": username, "role": role, "created_at": now }))
    })?;
    Ok((StatusCode::CREATED, Json(out)).into_response())
}

pub async fn delete_user(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    let actor = auth::require(&state, &headers)?;
    require_admin(&state, actor.id)?;
    if actor.id == id {
        return Err(ApiError::bad("cannot delete your own account"));
    }
    state.with_conn(|conn| {
        let total: i64 = conn
            .query_row("SELECT count(*) FROM users", [], |r| r.get(0))
            .map_err(db_err)?;
        if total <= 1 {
            return Err(ApiError::bad("cannot delete the last account"));
        }
        let tx = conn.unchecked_transaction().map_err(db_err)?;
        tx.execute("DELETE FROM sessions WHERE user_id = ?1", params![id])
            .map_err(db_err)?;
        let n = tx
            .execute("DELETE FROM users WHERE id = ?1", params![id])
            .map_err(db_err)?;
        if n == 0 {
            return Err(ApiError::not_found("user not found"));
        }
        tx.commit().map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}
