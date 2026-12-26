//! Favorites (starred files/folders) and color-coded tags.

use std::collections::HashMap;

use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use rusqlite::{params, OptionalExtension};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, is_constraint, ApiError, AppJson};
use crate::{auth, db, paths, AppState};

const ALLOWED_COLORS: [&str; 7] = [
    "cobalt", "sky", "violet", "emerald", "rose", "amber", "slate",
];
const MAX_TAG_NAME: usize = 40;

fn normalize_item_path(raw: &str) -> Result<String, ApiError> {
    let parts = paths::normalize_relative(raw)?;
    if parts.is_empty() {
        return Err(ApiError::bad("path is required"));
    }
    Ok(parts.join("/"))
}

fn normalize_dir_path(raw: &str) -> Result<String, ApiError> {
    let parts = paths::normalize_relative(raw)?;
    Ok(parts.join("/"))
}

fn normalize_tag_name(raw: &str) -> Result<String, ApiError> {
    let name = raw.trim().to_string();
    if name.is_empty() {
        return Err(ApiError::bad("tag name is required"));
    }
    if name.chars().count() > MAX_TAG_NAME {
        return Err(ApiError::bad("tag name is too long"));
    }
    Ok(name)
}

fn normalize_tag_color(raw: Option<&str>) -> Result<String, ApiError> {
    match raw.map(str::trim).filter(|s| !s.is_empty()) {
        None => Ok("cobalt".to_string()),
        Some(c) => {
            let lower = c.to_ascii_lowercase();
            if ALLOWED_COLORS.contains(&lower.as_str()) {
                Ok(lower)
            } else {
                Err(ApiError::bad("unsupported tag color"))
            }
        }
    }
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

fn item_name(path: &str) -> &str {
    path.rsplit('/').next().unwrap_or(path)
}

#[derive(Deserialize)]
pub struct ItemBody {
    share_id: i64,
    path: String,
}

#[derive(Deserialize)]
pub struct ItemQuery {
    share_id: i64,
    path: String,
}

#[derive(Deserialize)]
pub struct FolderQuery {
    share_id: i64,
    #[serde(default)]
    directory: String,
}

#[derive(Deserialize)]
pub struct CreateTagBody {
    name: String,
    color: Option<String>,
}

#[derive(Deserialize)]
pub struct PatchTagBody {
    name: Option<String>,
    color: Option<String>,
}

pub async fn list_favorites(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT f.share_id, s.name, f.path, f.created_at,
                        fi.is_dir, fi.size, fi.modified_at
                 FROM favorites f
                 JOIN shares s ON s.id = f.share_id
                 LEFT JOIN file_index fi ON fi.share_id = f.share_id AND fi.path = f.path
                 ORDER BY f.created_at DESC, f.path ASC",
            )
            .map_err(db_err)?;
        let rows = stmt
            .query_map([], |r| {
                let path: String = r.get(2)?;
                let name = item_name(&path).to_string();
                let is_dir: i64 = r.get::<_, Option<i64>>(4)?.unwrap_or(0);
                let size: i64 = r.get::<_, Option<i64>>(5)?.unwrap_or(0);
                let modified_at: Option<String> = r.get(6)?;
                Ok(json!({
                    "share_id": r.get::<_, i64>(0)?,
                    "share_name": r.get::<_, String>(1)?,
                    "path": path,
                    "name": name,
                    "is_dir": is_dir != 0,
                    "size": size,
                    "modified_at": modified_at.unwrap_or_default(),
                    "created_at": r.get::<_, String>(3)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "items": rows }))
    })?;
    Ok(Json(body))
}

pub async fn add_favorite(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<ItemBody>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    let rel = normalize_item_path(&body.path)?;
    let now = db::now_rfc3339();
    state.with_conn(|conn| {
        ensure_share(conn, body.share_id)?;
        conn.execute(
            "INSERT OR IGNORE INTO favorites (share_id, path, created_at) VALUES (?1, ?2, ?3)",
            params![body.share_id, rel, now],
        )
        .map_err(db_err)?;
        Ok(())
    })?;
    Ok((
        StatusCode::OK,
        Json(json!({ "ok": true, "share_id": body.share_id, "path": rel })),
    )
        .into_response())
}

pub async fn remove_favorite(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<ItemQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rel = normalize_item_path(&query.path)?;
    state.with_conn(|conn| {
        conn.execute(
            "DELETE FROM favorites WHERE share_id = ?1 AND path = ?2",
            params![query.share_id, rel],
        )
        .map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn list_tags(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT t.id, t.name, t.color, count(it.path)
                 FROM tags t
                 LEFT JOIN item_tags it ON it.tag_id = t.id
                 GROUP BY t.id
                 ORDER BY lower(t.name), t.id",
            )
            .map_err(db_err)?;
        let tags = stmt
            .query_map([], |r| {
                Ok(json!({
                    "id": r.get::<_, i64>(0)?,
                    "name": r.get::<_, String>(1)?,
                    "color": r.get::<_, String>(2)?,
                    "count": r.get::<_, i64>(3)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "tags": tags }))
    })?;
    Ok(Json(body))
}

pub async fn create_tag(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<CreateTagBody>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    let name = normalize_tag_name(&body.name)?;
    let color = normalize_tag_color(body.color.as_deref())?;
    let now = db::now_rfc3339();
    let tag = state.with_conn(|conn| {
        let res = conn.execute(
            "INSERT INTO tags (name, color, created_at) VALUES (?1, ?2, ?3)",
            params![name, color, now],
        );
        if let Err(err) = res {
            if is_constraint(&err) {
                return Err(ApiError::conflict("a tag with that name already exists"));
            }
            return Err(db_err(err));
        }
        let id = conn.last_insert_rowid();
        Ok(json!({ "id": id, "name": name, "color": color, "count": 0 }))
    })?;
    Ok((StatusCode::CREATED, Json(tag)).into_response())
}

pub async fn patch_tag(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
    AppJson(body): AppJson<PatchTagBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let new_name = match body.name.as_deref() {
        Some(raw) => Some(normalize_tag_name(raw)?),
        None => None,
    };
    let new_color = match body.color.as_deref() {
        Some(raw) => Some(normalize_tag_color(Some(raw))?),
        None => None,
    };
    let updated = state.with_conn(|conn| {
        let current: Option<(String, String)> = conn
            .query_row(
                "SELECT name, color FROM tags WHERE id = ?1",
                params![id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()
            .map_err(db_err)?;
        let Some((cur_name, cur_color)) = current else {
            return Err(ApiError::not_found("tag not found"));
        };
        let name = new_name.unwrap_or(cur_name);
        let color = new_color.unwrap_or(cur_color);
        let res = conn.execute(
            "UPDATE tags SET name = ?1, color = ?2 WHERE id = ?3",
            params![name, color, id],
        );
        if let Err(err) = res {
            if is_constraint(&err) {
                return Err(ApiError::conflict("a tag with that name already exists"));
            }
            return Err(db_err(err));
        }
        let count: i64 = conn
            .query_row(
                "SELECT count(*) FROM item_tags WHERE tag_id = ?1",
                params![id],
                |r| r.get(0),
            )
            .map_err(db_err)?;
        Ok(json!({ "id": id, "name": name, "color": color, "count": count }))
    })?;
    Ok(Json(updated))
}

pub async fn delete_tag(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    state.with_conn(|conn| {
        let tx = conn.unchecked_transaction().map_err(db_err)?;
        tx.execute("DELETE FROM item_tags WHERE tag_id = ?1", params![id])
            .map_err(db_err)?;
        let changed = tx
            .execute("DELETE FROM tags WHERE id = ?1", params![id])
            .map_err(db_err)?;
        if changed == 0 {
            return Err(ApiError::not_found("tag not found"));
        }
        tx.commit().map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn list_tag_items(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let tag: Option<(String, String)> = conn
            .query_row(
                "SELECT name, color FROM tags WHERE id = ?1",
                params![id],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()
            .map_err(db_err)?;
        let Some((name, color)) = tag else {
            return Err(ApiError::not_found("tag not found"));
        };
        let mut stmt = conn
            .prepare(
                "SELECT it.share_id, s.name, it.path, it.created_at,
                        fi.is_dir, fi.size, fi.modified_at
                 FROM item_tags it
                 JOIN shares s ON s.id = it.share_id
                 LEFT JOIN file_index fi ON fi.share_id = it.share_id AND fi.path = it.path
                 WHERE it.tag_id = ?1
                 ORDER BY it.created_at DESC, it.path ASC",
            )
            .map_err(db_err)?;
        let items = stmt
            .query_map(params![id], |r| {
                let path: String = r.get(2)?;
                let item_n = item_name(&path).to_string();
                let is_dir: i64 = r.get::<_, Option<i64>>(4)?.unwrap_or(0);
                let size: i64 = r.get::<_, Option<i64>>(5)?.unwrap_or(0);
                let modified_at: Option<String> = r.get(6)?;
                Ok(json!({
                    "share_id": r.get::<_, i64>(0)?,
                    "share_name": r.get::<_, String>(1)?,
                    "path": path,
                    "name": item_n,
                    "is_dir": is_dir != 0,
                    "size": size,
                    "modified_at": modified_at.unwrap_or_default(),
                    "created_at": r.get::<_, String>(3)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({
            "tag": { "id": id, "name": name, "color": color, "count": items.len() },
            "items": items,
        }))
    })?;
    Ok(Json(body))
}

pub async fn tag_item(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
    AppJson(body): AppJson<ItemBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rel = normalize_item_path(&body.path)?;
    let now = db::now_rfc3339();
    state.with_conn(|conn| {
        ensure_share(conn, body.share_id)?;
        let exists: Option<i64> = conn
            .query_row("SELECT id FROM tags WHERE id = ?1", params![id], |r| r.get(0))
            .optional()
            .map_err(db_err)?;
        if exists.is_none() {
            return Err(ApiError::not_found("tag not found"));
        }
        conn.execute(
            "INSERT OR IGNORE INTO item_tags (tag_id, share_id, path, created_at) VALUES (?1, ?2, ?3, ?4)",
            params![id, body.share_id, rel, now],
        )
        .map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn untag_item(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<i64>,
    Query(query): Query<ItemQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rel = normalize_item_path(&query.path)?;
    state.with_conn(|conn| {
        conn.execute(
            "DELETE FROM item_tags WHERE tag_id = ?1 AND share_id = ?2 AND path = ?3",
            params![id, query.share_id, rel],
        )
        .map_err(db_err)?;
        Ok(())
    })?;
    Ok(Json(json!({ "ok": true })))
}

pub async fn folder_meta(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<FolderQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let dir = normalize_dir_path(&query.directory)?;
    let prefix = if dir.is_empty() {
        String::new()
    } else {
        format!("{dir}/")
    };
    let body = state.with_conn(|conn| {
        let mut fav_stmt = conn
            .prepare("SELECT path FROM favorites WHERE share_id = ?1")
            .map_err(db_err)?;
        let favorites: Vec<String> = fav_stmt
            .query_map(params![query.share_id], |r| r.get::<_, String>(0))
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?
            .into_iter()
            .filter(|p| is_direct_child(&prefix, p))
            .collect();

        let mut tag_stmt = conn
            .prepare(
                "SELECT it.path, t.id, t.name, t.color
                 FROM item_tags it
                 JOIN tags t ON t.id = it.tag_id
                 WHERE it.share_id = ?1
                 ORDER BY lower(t.name), t.id",
            )
            .map_err(db_err)?;
        let mut item_tags: HashMap<String, Vec<Value>> = HashMap::new();
        let rows = tag_stmt
            .query_map(params![query.share_id], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, i64>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                ))
            })
            .map_err(db_err)?;
        for row in rows {
            let (path, tid, tname, tcolor) = row.map_err(db_err)?;
            if is_direct_child(&prefix, &path) {
                item_tags
                    .entry(path)
                    .or_default()
                    .push(json!({ "id": tid, "name": tname, "color": tcolor }));
            }
        }
        Ok(json!({ "favorites": favorites, "item_tags": item_tags }))
    })?;
    Ok(Json(body))
}

fn is_direct_child(prefix: &str, path: &str) -> bool {
    if prefix.is_empty() {
        !path.contains('/')
    } else if let Some(rest) = path.strip_prefix(prefix) {
        !rest.is_empty() && !rest.contains('/')
    } else {
        false
    }
}
