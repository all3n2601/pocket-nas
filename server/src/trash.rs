//! Recycle bin. Deleted items move into `.hearth-trash` at the root of their own share,
//! so a delete is a same-disk rename, and a table remembers where each item came from.

use std::path::Path;

use axum::extract::{Path as AxumPath, State};
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use serde_json::json;

use crate::{auth, db, error::ApiError, paths, AppState};

/// Total size in bytes of everything under `path`. Unreadable entries count as zero.
pub(crate) fn dir_size(path: &Path) -> u64 {
    let Ok(entries) = std::fs::read_dir(path) else {
        return 0;
    };
    entries
        .flatten()
        .map(|entry| match entry.file_type() {
            Ok(t) if t.is_dir() => dir_size(&entry.path()),
            Ok(t) if t.is_file() => entry.metadata().map(|m| m.len()).unwrap_or(0),
            _ => 0,
        })
        .sum()
}

/// Moves `lexical` (the item at `relative` inside `share`) into the share's trash and records it.
/// If recording fails the item is moved back, so nothing is lost or orphaned.
pub fn move_to_trash(
    state: &AppState,
    share: &db::ShareRecord,
    relative: &str,
    lexical: &Path,
) -> Result<(), ApiError> {
    // Trashing the server's data folder, or a folder that holds it, would let retention delete
    // the account database.
    if dunce::canonicalize(lexical).is_ok_and(|real| paths::holds_data_dir(&real)) {
        return Err(ApiError::bad("cannot delete the server's data folder"));
    }
    let trash_dir = Path::new(&share.path).join(paths::TRASH_DIR);
    std::fs::create_dir_all(&trash_dir)?;
    let meta = std::fs::symlink_metadata(lexical)?;
    let is_dir = meta.is_dir() && !meta.file_type().is_symlink();
    let size = if is_dir {
        dir_size(lexical)
    } else {
        meta.len()
    };
    let id = auth::random_hex(8);
    let stored = trash_dir.join(&id);
    std::fs::rename(lexical, &stored)?;
    let item = db::TrashRecord {
        id,
        share_id: share.id,
        original_path: relative.to_string(),
        name: relative.rsplit('/').next().unwrap_or(relative).to_string(),
        is_dir,
        size: size as i64,
        deleted_at: db::now_rfc3339(),
    };
    if let Err(err) = state.with_conn(|conn| db::insert_trash(conn, &item)) {
        let _ = std::fs::rename(&stored, lexical);
        return Err(err);
    }
    Ok(())
}

pub const RETENTION_DAYS: i64 = 30;

fn expires_at(deleted_at: &str) -> String {
    chrono::DateTime::parse_from_rfc3339(deleted_at)
        .map(|t| {
            (t + chrono::Duration::days(RETENTION_DAYS))
                .to_rfc3339_opts(chrono::SecondsFormat::Secs, true)
        })
        .unwrap_or_default()
}

fn stored_path(share: &db::ShareRecord, id: &str) -> std::path::PathBuf {
    Path::new(&share.path).join(paths::TRASH_DIR).join(id)
}

/// True when the share's trash folder is really there. An unmounted disk can leave an empty
/// mount-point folder that passes the "share is online" test; without this check a restore or
/// a purge would conclude the stored items were gone and forget them.
fn trash_mounted(share: &db::ShareRecord) -> bool {
    Path::new(&share.path).join(paths::TRASH_DIR).is_dir()
}

fn find_item(state: &AppState, id: &str) -> Result<db::TrashRecord, ApiError> {
    state
        .with_conn(|conn| db::get_trash(conn, id))?
        .ok_or_else(|| ApiError::not_found("not found"))
}

pub async fn list(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, ApiError> {
    auth::require(&state, &headers)?;
    let (items, shares) =
        state.with_conn(|conn| Ok((db::list_trash(conn)?, db::list_shares(conn)?)))?;
    let items: Vec<_> = items
        .into_iter()
        .filter_map(|item| {
            let share = shares.iter().find(|s| s.id == item.share_id)?;
            Some(json!({
                "id": item.id,
                "share_id": item.share_id,
                "share_name": share.name,
                "name": item.name,
                "original_path": item.original_path,
                "is_dir": item.is_dir,
                "size": item.size.max(0),
                "expires_at": expires_at(&item.deleted_at),
                "deleted_at": item.deleted_at,
            }))
        })
        .collect();
    Ok(Json(
        json!({ "retention_days": RETENTION_DAYS, "items": items }),
    ))
}

pub async fn restore(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<Json<serde_json::Value>, ApiError> {
    auth::require(&state, &headers)?;
    let item = find_item(&state, &id)?;
    let share = state.open_share(item.share_id, true)?;
    if !trash_mounted(&share) {
        return Err(ApiError::offline());
    }
    let stored = stored_path(&share, &item.id);
    if std::fs::symlink_metadata(&stored).is_err() {
        state.with_conn(|conn| db::delete_trash(conn, &item.id))?;
        return Err(ApiError::not_found("not found"));
    }
    let root = Path::new(&share.path);
    // The stored path is re-validated like any client path, so a bad row cannot escape the share.
    let mut parts = paths::normalize_relative(&item.original_path)?;
    let name = parts.pop().ok_or_else(|| ApiError::bad("invalid path"))?;
    let parent_rel = parts.join("/");
    let parent = match paths::resolve_in_share(root, &parent_rel, false) {
        Ok(parent) => parent,
        Err(err) if err.message == "not a directory" => {
            return Err(ApiError::conflict("parent is not a folder"))
        }
        Err(err) => return Err(err),
    };
    if parent.absolute.exists() && !parent.absolute.is_dir() {
        return Err(ApiError::conflict("parent is not a folder"));
    }
    std::fs::create_dir_all(&parent.absolute)?;
    let parent = paths::resolve_existing_dir(root, &parent_rel)?;
    // One restore at a time, so two restores of the same name cannot both pick it and overwrite.
    let _one_at_a_time = state.restore_lock.lock().unwrap_or_else(|e| e.into_inner());
    let mut n = 1u32;
    let (final_name, dest) = loop {
        if n > 100_000 {
            return Err(ApiError::conflict("too many files"));
        }
        let candidate = paths::collision_candidate(&name, n);
        let dest = parent.absolute.join(&candidate);
        if std::fs::symlink_metadata(&dest).is_err() {
            break (candidate, dest);
        }
        n += 1;
    };
    std::fs::rename(&stored, &dest)?;
    state.with_conn(|conn| db::delete_trash(conn, &item.id))?;
    Ok(Json(
        json!({ "path": paths::join_rel(&parent.relative, &final_name) }),
    ))
}

pub async fn delete_one(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<StatusCode, ApiError> {
    auth::require(&state, &headers)?;
    let item = find_item(&state, &id)?;
    let share = state.open_share(item.share_id, true)?;
    if !trash_mounted(&share) {
        return Err(ApiError::offline());
    }
    remove_item(&state, &share, &item)?;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn empty(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<serde_json::Value>, ApiError> {
    auth::require(&state, &headers)?;
    let items = state.with_conn(|conn| db::list_trash(conn))?;
    let mut deleted = 0;
    for item in items {
        // Items on read-only or offline shares stay put; they cannot be changed right now.
        let Ok(share) = state.open_share(item.share_id, true) else {
            continue;
        };
        if !trash_mounted(&share) {
            continue;
        }
        if remove_item(&state, &share, &item).is_ok() {
            deleted += 1;
        }
    }
    Ok(Json(json!({ "deleted": deleted })))
}

/// Deletes the stored item (if still there) and its row.
fn remove_item(
    state: &AppState,
    share: &db::ShareRecord,
    item: &db::TrashRecord,
) -> Result<(), ApiError> {
    let stored = stored_path(share, &item.id);
    if std::fs::symlink_metadata(&stored).is_ok() {
        paths::remove_path(&stored)?;
    }
    state.with_conn(|conn| db::delete_trash(conn, &item.id))?;
    Ok(())
}

/// Permanently removes items older than [`RETENTION_DAYS`] at `now`. Items on shares that are
/// offline are left for later. Rows pointing at nothing are dropped. Returns how many were removed.
pub fn purge_expired(state: &AppState, now: chrono::DateTime<chrono::Utc>) -> usize {
    let cutoff = (now - chrono::Duration::days(RETENTION_DAYS))
        .to_rfc3339_opts(chrono::SecondsFormat::Secs, true);
    let Ok(items) = state.with_conn(|conn| db::list_trash_before(conn, &cutoff)) else {
        return 0;
    };
    let mut removed = 0;
    for item in items {
        let share = state
            .with_conn(|conn| db::get_share(conn, item.share_id))
            .ok()
            .flatten();
        let Some(share) = share else {
            // The share was removed from Pocket NAS; the row has nothing left to manage.
            let _ = state.with_conn(|conn| db::delete_trash(conn, &item.id));
            continue;
        };
        // Offline, read-only, or trash not mounted: leave everything for later.
        if !Path::new(&share.path).is_dir() || !share.writable || !trash_mounted(&share) {
            continue;
        }
        if remove_item(state, &share, &item).is_ok() {
            removed += 1;
        }
    }
    removed
}

/// Runs [`purge_expired`] now and then every six hours. Needs a Tokio runtime.
pub fn spawn_retention_task(state: AppState) {
    tokio::spawn(async move {
        loop {
            let worker = state.clone();
            let _ = tokio::task::spawn_blocking(move || purge_expired(&worker, chrono::Utc::now()))
                .await;
            tokio::time::sleep(std::time::Duration::from_secs(6 * 60 * 60)).await;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{Duration, Utc};

    /// A state with one writable share and `count` trashed items, `ages` days old each.
    fn state_with_items(
        ages_days: &[i64],
        online: bool,
    ) -> (tempfile::TempDir, AppState, Vec<String>) {
        state_with_share(ages_days, online, true)
    }

    fn state_with_share(
        ages_days: &[i64],
        online: bool,
        writable: bool,
    ) -> (tempfile::TempDir, AppState, Vec<String>) {
        let dir = tempfile::tempdir().unwrap();
        let share_root = dir.path().join("share");
        std::fs::create_dir_all(share_root.join(paths::TRASH_DIR)).unwrap();
        let state = crate::new_state(dir.path().join("data"));
        let path = if online {
            share_root.clone()
        } else {
            dir.path().join("missing-share")
        };
        let mut ids = Vec::new();
        state
            .with_conn(|conn| {
                db::insert_share(
                    conn,
                    "Media",
                    &path.to_string_lossy(),
                    writable,
                    &db::now_rfc3339(),
                )?;
                for (i, age) in ages_days.iter().enumerate() {
                    let id = format!("{:016x}", i + 1);
                    std::fs::write(share_root.join(paths::TRASH_DIR).join(&id), b"x").unwrap();
                    db::insert_trash(
                        conn,
                        &db::TrashRecord {
                            id: id.clone(),
                            share_id: 1,
                            original_path: format!("f{i}.txt"),
                            name: format!("f{i}.txt"),
                            is_dir: false,
                            size: 1,
                            deleted_at: (Utc::now() - Duration::days(*age))
                                .to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
                        },
                    )?;
                    ids.push(id);
                }
                Ok(())
            })
            .unwrap();
        (dir, state, ids)
    }

    fn remaining(state: &AppState) -> Vec<String> {
        state
            .with_conn(|c| db::list_trash(c))
            .unwrap()
            .into_iter()
            .map(|t| t.id)
            .collect()
    }

    #[test]
    fn purge_expired_removes_only_items_older_than_30_days() {
        let (dir, state, ids) = state_with_items(&[31, 29], true);
        assert_eq!(purge_expired(&state, Utc::now()), 1);
        assert_eq!(remaining(&state), [ids[1].clone()]);
        let trash = dir.path().join("share").join(paths::TRASH_DIR);
        assert!(!trash.join(&ids[0]).exists());
        assert!(trash.join(&ids[1]).exists());
    }

    #[test]
    fn purge_expired_skips_offline_shares() {
        let (_dir, state, ids) = state_with_items(&[60], false);
        assert_eq!(purge_expired(&state, Utc::now()), 0);
        assert_eq!(
            remaining(&state),
            ids,
            "the row must wait for the disk to come back"
        );
    }

    #[test]
    fn purge_expired_leaves_read_only_shares_alone() {
        let (dir, state, ids) = state_with_share(&[60], true, false);
        assert_eq!(purge_expired(&state, Utc::now()), 0);
        assert_eq!(remaining(&state), ids);
        assert!(dir
            .path()
            .join("share")
            .join(paths::TRASH_DIR)
            .join(&ids[0])
            .exists());
    }

    #[test]
    fn purge_expired_keeps_rows_when_the_trash_folder_is_missing() {
        // An unmounted disk can leave an empty mount-point folder behind: the share looks online
        // but its trash is not there. Nothing may be forgotten in that state.
        let (dir, state, ids) = state_with_items(&[60], true);
        std::fs::remove_dir_all(dir.path().join("share").join(paths::TRASH_DIR)).unwrap();
        assert_eq!(purge_expired(&state, Utc::now()), 0);
        assert_eq!(remaining(&state), ids);
    }

    #[test]
    fn purge_expired_drops_rows_whose_file_is_missing() {
        let (dir, state, ids) = state_with_items(&[60], true);
        std::fs::remove_file(
            dir.path()
                .join("share")
                .join(paths::TRASH_DIR)
                .join(&ids[0]),
        )
        .unwrap();
        assert_eq!(purge_expired(&state, Utc::now()), 1);
        assert!(remaining(&state).is_empty());
    }

    #[test]
    fn purge_expired_uses_the_time_it_is_given() {
        let (_dir, state, ids) = state_with_items(&[1], true);
        assert_eq!(purge_expired(&state, Utc::now()), 0);
        assert_eq!(purge_expired(&state, Utc::now() + Duration::days(40)), 1);
        assert!(remaining(&state).is_empty());
        assert_eq!(ids.len(), 1);
    }

    #[test]
    fn dir_size_sums_nested_files() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(dir.path().join("a/b")).unwrap();
        std::fs::write(dir.path().join("a/one.txt"), b"123").unwrap();
        std::fs::write(dir.path().join("a/b/two.txt"), b"45678").unwrap();
        assert_eq!(dir_size(dir.path()), 8);
    }
}
