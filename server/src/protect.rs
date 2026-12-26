//! Protection features: Disk health & alerts + file version snapshots.

use std::fs;
use std::path::PathBuf;

use axum::extract::{Path as AxumPath, Query, State};
use axum::http::HeaderMap;
use axum::Json;
use rusqlite::{params, OptionalExtension};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError, AppJson};
use crate::{auth, db, disks, paths, AppState};

const MAX_VERSIONS_PER_FILE: usize = 20;

#[derive(Deserialize)]
pub struct VersionQuery {
    pub share_id: i64,
    pub path: String,
}

#[derive(Deserialize)]
pub struct SnapshotBody {
    pub share_id: i64,
    pub path: String,
    #[serde(default)]
    pub note: String,
}

pub async fn health(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let disk_list = disks::local_disks();
    let (shares, trash_bytes, trash_count, versions_count) = state.with_conn(|conn| {
        let shares = db::list_shares(conn)?;
        let (trash_count, trash_bytes): (i64, i64) = conn
            .query_row(
                "SELECT count(*), coalesce(sum(size), 0) FROM trash_items",
                [],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .map_err(db_err)?;
        let versions_count: i64 = conn
            .query_row("SELECT count(*) FROM file_versions", [], |r| r.get(0))
            .map_err(db_err)?;
        Ok((shares, trash_bytes, trash_count, versions_count))
    })?;

    let mut alerts: Vec<Value> = Vec::new();
    for d in &disk_list {
        if d.total_bytes > 0 {
            let used = d.total_bytes.saturating_sub(d.free_bytes);
            let pct = (used as f64 / d.total_bytes as f64) * 100.0;
            if pct >= 90.0 {
                alerts.push(json!({
                    "level": "critical",
                    "kind": "disk_space",
                    "title": format!("{} is {:.0}% full", d.name, pct),
                    "detail": format!("{} remaining on {}", format_bytes(d.free_bytes), d.path),
                }));
            } else if pct >= 80.0 {
                alerts.push(json!({
                    "level": "warning",
                    "kind": "disk_space",
                    "title": format!("{} is {:.0}% full", d.name, pct),
                    "detail": format!("{} remaining on {}", format_bytes(d.free_bytes), d.path),
                }));
            }
        }
        if !d.online {
            alerts.push(json!({
                "level": "critical",
                "kind": "disk_offline",
                "title": format!("Disk {} is offline", d.name),
                "detail": d.path,
            }));
        }
    }
    for s in &shares {
        if !PathBuf::from(&s.path).is_dir() {
            alerts.push(json!({
                "level": "critical",
                "kind": "share_offline",
                "title": format!("Share \"{}\" is offline", s.name),
                "detail": s.path,
            }));
        }
    }
    if trash_bytes > 1024 * 1024 * 1024 {
        alerts.push(json!({
            "level": "info",
            "kind": "trash_large",
            "title": format!("Trash holds {}", format_bytes(trash_bytes as u64)),
            "detail": format!("{trash_count} items waiting to be emptied."),
        }));
    }

    let status = if alerts.iter().any(|a| a["level"] == "critical") {
        "critical"
    } else if alerts.iter().any(|a| a["level"] == "warning") {
        "warning"
    } else {
        "healthy"
    };

    Ok(Json(json!({
        "status": status,
        "alerts": alerts,
        "summary": {
            "disks_total": disk_list.len(),
            "disks_online": disk_list.iter().filter(|d| d.online).count(),
            "shares_total": shares.len(),
            "shares_online": shares.iter().filter(|s| PathBuf::from(&s.path).is_dir()).count(),
            "trash_items": trash_count,
            "trash_bytes": trash_bytes,
            "version_snapshots": versions_count,
        }
    })))
}

fn format_bytes(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut val = bytes as f64;
    let mut idx = 0;
    while val >= 1024.0 && idx < UNITS.len() - 1 {
        val /= 1024.0;
        idx += 1;
    }
    if idx == 0 {
        format!("{bytes} B")
    } else {
        format!("{val:.1} {}", UNITS[idx])
    }
}

pub async fn list_versions(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<VersionQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let rel = paths::normalize_relative(&query.path)?.join("/");
    let body = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT id, share_id, path, size, note, created_at
                 FROM file_versions
                 WHERE share_id = ?1 AND path = ?2
                 ORDER BY created_at DESC",
            )
            .map_err(db_err)?;
        let versions = stmt
            .query_map(params![query.share_id, rel], |r| {
                Ok(json!({
                    "id": r.get::<_, String>(0)?,
                    "share_id": r.get::<_, i64>(1)?,
                    "path": r.get::<_, String>(2)?,
                    "size": r.get::<_, i64>(3)?,
                    "note": r.get::<_, String>(4)?,
                    "created_at": r.get::<_, String>(5)?,
                }))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(json!({ "versions": versions }))
    })?;
    Ok(Json(body))
}

pub async fn create_version(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<SnapshotBody>,
) -> Result<Json<Value>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let share = state
        .with_conn(|conn| db::get_share(conn, body.share_id))?
        .ok_or_else(|| ApiError::not_found("share not found"))?;
    let root = PathBuf::from(&share.path);
    if !root.is_dir() {
        return Err(ApiError::offline());
    }
    let resolved = paths::resolve_existing_file(&root, &body.path)?;
    snapshot_file(&state, &share, &resolved, &body.note, &user.username).map(Json)
}

/// Copies an existing file (already resolved inside `share`) into the versions folder,
/// records it, logs it under `actor` and prunes the oldest copies beyond the cap.
pub(crate) fn snapshot_file(
    state: &AppState,
    share: &db::ShareRecord,
    resolved: &paths::Resolved,
    note: &str,
    actor: &str,
) -> Result<Value, ApiError> {
    let versions_dir = state.data_dir.join("versions");
    fs::create_dir_all(&versions_dir)?;
    let id = auth::random_hex(10);
    let stored = versions_dir.join(&id);
    let size = fs::copy(&resolved.absolute, &stored)? as i64;
    let now = db::now_rfc3339();
    let note = note.trim().to_string();
    state.with_conn(|conn| {
        conn.execute(
            "INSERT INTO file_versions (id, share_id, path, size, stored_path, note, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![id, share.id, resolved.relative, size, stored.to_string_lossy().to_string(), note, now],
        )
        .map_err(db_err)?;
        db::log_activity(conn, actor, "snapshot", &format!("{}/{}", share.name, resolved.relative), &note);
        // Prune oldest snapshots beyond retention cap
        let mut stmt = conn
            .prepare("SELECT id, stored_path FROM file_versions WHERE share_id = ?1 AND path = ?2 ORDER BY created_at DESC, rowid DESC")
            .map_err(db_err)?;
        let all: Vec<(String, String)> = stmt
            .query_map(params![share.id, resolved.relative], |r| Ok((r.get(0)?, r.get(1)?)))
            .map_err(db_err)?
            .collect::<Result<_, _>>()
            .map_err(db_err)?;
        for (old_id, old_path) in all.into_iter().skip(MAX_VERSIONS_PER_FILE) {
            let _ = conn.execute("DELETE FROM file_versions WHERE id = ?1", params![old_id]);
            let _ = fs::remove_file(old_path);
        }
        Ok(())
    })?;
    Ok(json!({
        "id": id,
        "share_id": share.id,
        "path": resolved.relative,
        "size": size,
        "note": note,
        "created_at": now,
    }))
}

pub async fn restore_version(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<Json<Value>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let (share_id, rel, stored_path) = state.with_conn(|conn| {
        let row: Option<(i64, String, String)> = conn
            .query_row(
                "SELECT share_id, path, stored_path FROM file_versions WHERE id = ?1",
                params![id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()
            .map_err(db_err)?;
        row.ok_or_else(|| ApiError::not_found("version not found"))
    })?;
    let share = state
        .with_conn(|conn| db::get_share(conn, share_id))?
        .ok_or_else(|| ApiError::not_found("share not found"))?;
    if !share.writable {
        return Err(ApiError::read_only());
    }
    let root = PathBuf::from(&share.path);
    if !root.is_dir() {
        return Err(ApiError::offline());
    }
    let target = paths::resolve_in_share(&root, &rel, false)?;
    if let Some(parent) = target.lexical.parent() {
        fs::create_dir_all(parent)?;
    }
    let versions_dir = dunce::canonicalize(state.data_dir.join("versions"))
        .map_err(|_| ApiError::not_found("version not found"))?;
    let stored_canon = dunce::canonicalize(&stored_path)
        .map_err(|_| ApiError::not_found("version file missing"))?;
    if !paths::is_inside(&versions_dir, &stored_canon) {
        return Err(ApiError::escape());
    }
    fs::copy(&stored_canon, &target.lexical)?;
    state.with_conn(|conn| {
        db::log_activity(
            conn,
            &user.username,
            "version_restore",
            &format!("{}/{}", share.name, rel),
            &id,
        );
        Ok(())
    })?;
    state.index_touch();
    Ok(Json(json!({ "ok": true, "path": rel })))
}
