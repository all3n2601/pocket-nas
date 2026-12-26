//! Media enhancements: Photo albums, music playlists, and safe text/code preview.

use std::fs::File;
use std::io::Read;
use std::path::PathBuf;

use axum::extract::{Path as AxumPath, Query, State};
use axum::http::HeaderMap;
use axum::Json;
use rusqlite::{params, OptionalExtension};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError, AppJson};
use crate::{auth, db, paths, AppState};

const MAX_PREVIEW_BYTES: usize = 256 * 1024;

#[derive(Deserialize)]
pub struct AlbumBody {
    pub name: String,
    #[serde(default)]
    pub description: String,
}

#[derive(Deserialize)]
pub struct MediaItemBody {
    pub share_id: i64,
    pub path: String,
}

#[derive(Deserialize)]
pub struct PlaylistBody {
    pub name: String,
}

#[derive(Deserialize)]
pub struct PreviewQuery {
    pub share_id: i64,
    pub path: String,
}

fn ensure_share(conn: &rusqlite::Connection, share_id: i64) -> Result<(), ApiError> {
    let exists: Option<i64> = conn
        .query_row(
            "SELECT id FROM shares WHERE id = ?1",
            params![share_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(db_err)?;
    if exists.is_none() {
        return Err(ApiError::not_found("share not found"));
    }
    Ok(())
}

// --- Photo Albums ---

pub async fn list_albums(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT a.id, a.name, a.description, a.created_at, count(ai.path)
                 FROM albums a
                 LEFT JOIN album_items ai ON ai.album_id = a.id
                 GROUP BY a.id
                 ORDER BY lower(a.name), a.id",
            )
            .map_err(db_err)?;
        let albums = stmt
            .query_map([], |r| {
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "name": r.get::<_, String>(1)?,
                    "description": r.get::<_, String>(2)?,
                    "created_at": r.get::<_, String>(3)?,
                    "count": r.get::<_, i64>(4)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "albums": albums }))
    })?;
    Ok(Json(body))
}

pub async fn create_album(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<AlbumBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let name = body.name.trim().to_string();
    if name.is_empty() || name.chars().count() > 80 {
        return Err(ApiError::bad("album name is required"));
    }
    let description = body.description.trim().to_string();
    let now = db::now_rfc3339();
    let album = state.with_conn(|conn| {
        conn.execute(
            "INSERT INTO albums (name, description, created_at) VALUES (?1, ?2, ?3)",
            params![name, description, now],
        )
        .map_err(db_err)?;
        Ok(json!({
            "id": conn.last_insert_rowid(),
            "name": name,
            "description": description,
            "created_at": now,
            "count": 0,
        }))
    })?;
    Ok(Json(album))
}

pub async fn delete_album(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    state.with_conn(|conn| {
        let tx = conn.unchecked_transaction().map_err(db_err)?;
        tx.execute("DELETE FROM album_items WHERE album_id = ?1", params![id])
            .map_err(db_err)?;
        let n = tx
            .execute("DELETE FROM albums WHERE id = ?1", params![id])
            .map_err(db_err)?;
        if n == 0 {
            return Err(ApiError::not_found("album not found"));
        }
        tx.commit().map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn album_items(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT ai.share_id, s.name, ai.path, ai.added_at
                 FROM album_items ai
                 JOIN shares s ON s.id = ai.share_id
                 WHERE ai.album_id = ?1
                 ORDER BY ai.added_at DESC",
            )
            .map_err(db_err)?;
        let items = stmt
            .query_map(params![id], |r| {
                let path: String = r.get(2)?;
                let name = path.rsplit('/').next().unwrap_or(&path).to_string();
                Ok(json!({
                    "share_id": r.get::<_, i64>(0)?,
                    "share_name": r.get::<_, String>(1)?,
                    "path": path,
                    "name": name,
                    "added_at": r.get::<_, String>(3)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "items": items }))
    })?;
    Ok(Json(body))
}

pub async fn add_album_item(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
    AppJson(body): AppJson<MediaItemBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rel = paths::normalize_relative(&body.path)?.join("/");
    if rel.is_empty() {
        return Err(ApiError::bad("path is required"));
    }
    let now = db::now_rfc3339();
    state.with_conn(|conn| {
        ensure_share(conn, body.share_id)?;
        conn.execute(
            "INSERT OR IGNORE INTO album_items (album_id, share_id, path, added_at) VALUES (?1, ?2, ?3, ?4)",
            params![id, body.share_id, rel, now],
        )
        .map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

// --- Music Playlists ---

pub async fn list_playlists(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT p.id, p.name, p.created_at, count(pi.id)
                 FROM playlists p
                 LEFT JOIN playlist_items pi ON pi.playlist_id = p.id
                 GROUP BY p.id
                 ORDER BY lower(p.name), p.id",
            )
            .map_err(db_err)?;
        let playlists = stmt
            .query_map([], |r| {
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "name": r.get::<_, String>(1)?,
                    "created_at": r.get::<_, String>(2)?,
                    "count": r.get::<_, i64>(3)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "playlists": playlists }))
    })?;
    Ok(Json(body))
}

pub async fn create_playlist(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<PlaylistBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let name = body.name.trim().to_string();
    if name.is_empty() || name.chars().count() > 80 {
        return Err(ApiError::bad("playlist name is required"));
    }
    let now = db::now_rfc3339();
    let pl = state.with_conn(|conn| {
        conn.execute(
            "INSERT INTO playlists (name, created_at) VALUES (?1, ?2)",
            params![name, now],
        )
        .map_err(db_err)?;
        Ok(json!({ "id": conn.last_insert_rowid(), "name": name, "created_at": now, "count": 0 }))
    })?;
    Ok(Json(pl))
}

pub async fn delete_playlist(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    state.with_conn(|conn| {
        let tx = conn.unchecked_transaction().map_err(db_err)?;
        tx.execute(
            "DELETE FROM playlist_items WHERE playlist_id = ?1",
            params![id],
        )
        .map_err(db_err)?;
        let n = tx
            .execute("DELETE FROM playlists WHERE id = ?1", params![id])
            .map_err(db_err)?;
        if n == 0 {
            return Err(ApiError::not_found("playlist not found"));
        }
        tx.commit().map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn playlist_items(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT pi.id, pi.share_id, s.name, pi.path, pi.position
                 FROM playlist_items pi
                 JOIN shares s ON s.id = pi.share_id
                 WHERE pi.playlist_id = ?1
                 ORDER BY pi.position ASC, pi.id ASC",
            )
            .map_err(db_err)?;
        let items = stmt
            .query_map(params![id], |r| {
                let path: String = r.get(3)?;
                let name = path.rsplit('/').next().unwrap_or(&path).to_string();
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "share_id": r.get::<_, i64>(1)?,
                    "share_name": r.get::<_, String>(2)?,
                    "path": path,
                    "name": name,
                    "position": r.get::<_, i64>(4)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "items": items }))
    })?;
    Ok(Json(body))
}

pub async fn add_playlist_item(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
    AppJson(body): AppJson<MediaItemBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rel = paths::normalize_relative(&body.path)?.join("/");
    if rel.is_empty() {
        return Err(ApiError::bad("path is required"));
    }
    let now = db::now_rfc3339();
    state.with_conn(|conn| {
        ensure_share(conn, body.share_id)?;
        let next_pos: i64 = conn
            .query_row(
                "SELECT coalesce(max(position), 0) + 1 FROM playlist_items WHERE playlist_id = ?1",
                params![id],
                |r| r.get(0),
            )
            .map_err(db_err)?;
        conn.execute(
            "INSERT INTO playlist_items (playlist_id, share_id, path, position, added_at) VALUES (?1, ?2, ?3, ?4, ?5)",
            params![id, body.share_id, rel, next_pos, now],
        )
        .map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

// --- Text / Code / Markdown Preview ---

pub async fn preview_text(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<PreviewQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let share = state
        .with_conn(|conn| db::get_share(conn, query.share_id))?
        .ok_or_else(|| ApiError::not_found("share not found"))?;
    let root = PathBuf::from(&share.path);
    if !root.is_dir() {
        return Err(ApiError::offline());
    }
    let resolved = paths::resolve_existing_file(&root, &query.path)?;
    let mut file = File::open(&resolved.absolute)?;
    let total = file.metadata()?.len();
    let mut buf = vec![0u8; MAX_PREVIEW_BYTES.min(total as usize)];
    let n = file.read(&mut buf)?;
    buf.truncate(n);
    if buf.contains(&0) {
        return Err(ApiError::bad("binary file cannot be previewed as text"));
    }
    let content = String::from_utf8_lossy(&buf).to_string();
    Ok(Json(json!({
        "name": resolved.relative.rsplit('/').next().unwrap_or(&resolved.relative),
        "path": resolved.relative,
        "size": total,
        "truncated": total > MAX_PREVIEW_BYTES as u64,
        "content": content,
    })))
}
