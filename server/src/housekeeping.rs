//! Storage overview and junk finder, answered from the file index.

use std::collections::HashMap;
use std::path::Path;

use axum::extract::State;
use axum::http::HeaderMap;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError, AppJson};
use crate::{auth, paths, trash, AppState};

pub const OS_JUNK: &str = "os-junk";
pub const TEMP: &str = "temp";
pub const EMPTY_FILES: &str = "empty-files";
pub const EMPTY_FOLDERS: &str = "empty-folders";

/// Which junk group a file or folder name belongs to, judging by name and size alone.
/// Empty folders are decided from the index, not here.
pub fn junk_group(name: &str, is_dir: bool, size: u64) -> Option<&'static str> {
    if is_dir {
        return (name == "__MACOSX").then_some(OS_JUNK);
    }
    let lower = name.to_ascii_lowercase();
    if matches!(lower.as_str(), ".ds_store" | "thumbs.db" | "desktop.ini") || name.starts_with("._") {
        return Some(OS_JUNK);
    }
    if name.starts_with("~$") || [".tmp", ".temp", ".part", ".partial", ".crdownload"].iter().any(|ext| lower.ends_with(ext)) {
        return Some(TEMP);
    }
    (size == 0).then_some(EMPTY_FILES)
}

const GROUPS: [(&str, &str, &str); 4] = [
    (OS_JUNK, "System clutter", "Hidden files macOS and Windows leave behind, such as .DS_Store and Thumbs.db."),
    (TEMP, "Temporary and partial files", "Office lock files and unfinished downloads."),
    (EMPTY_FILES, "Empty files", "Files with no content. Some programs create these on purpose, so check before removing."),
    (EMPTY_FOLDERS, "Empty folders", "Folders with nothing inside."),
];

const MAX_JUNK_ITEMS: usize = 500;
const TOP_FOLDERS: usize = 8;

pub async fn summary(State(state): State<AppState>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let body = state.with_conn(|conn| {
        let (files, bytes): (i64, i64) = conn
            .query_row("SELECT count(*), coalesce(sum(size), 0) FROM file_index WHERE is_dir = 0", [], |r| Ok((r.get(0)?, r.get(1)?)))
            .map_err(db_err)?;
        let mut stmt = conn
            .prepare("SELECT kind, count(*), sum(size) FROM file_index WHERE is_dir = 0 GROUP BY kind ORDER BY sum(size) DESC, kind")
            .map_err(db_err)?;
        let by_kind = stmt
            .query_map([], |r| Ok(json!({ "kind": r.get::<_, String>(0)?, "files": r.get::<_, i64>(1)?, "bytes": r.get::<_, i64>(2)? })))
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;

        let mut folders: HashMap<i64, Vec<Value>> = HashMap::new();
        let mut stmt = conn
            .prepare(
                "SELECT share_id, substr(path, 1, instr(path, '/') - 1) AS top, count(*), sum(size)
                 FROM file_index WHERE is_dir = 0 AND instr(path, '/') > 0
                 GROUP BY share_id, top ORDER BY share_id, sum(size) DESC, top",
            )
            .map_err(db_err)?;
        let rows = stmt
            .query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?, r.get::<_, i64>(3)?)))
            .map_err(db_err)?;
        for row in rows {
            let (share_id, name, count, size) = row.map_err(db_err)?;
            let list = folders.entry(share_id).or_default();
            if list.len() < TOP_FOLDERS {
                list.push(json!({ "name": name, "files": count, "bytes": size }));
            }
        }

        let mut stmt = conn
            .prepare(
                "SELECT s.id, s.name, count(i.id), coalesce(sum(i.size), 0)
                 FROM shares s LEFT JOIN file_index i ON i.share_id = s.id AND i.is_dir = 0
                 GROUP BY s.id ORDER BY s.id",
            )
            .map_err(db_err)?;
        let shares = stmt
            .query_map([], |r| Ok((r.get::<_, i64>(0)?, r.get::<_, String>(1)?, r.get::<_, i64>(2)?, r.get::<_, i64>(3)?)))
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?
            .into_iter()
            .map(|(id, name, files, bytes)| {
                json!({ "share_id": id, "share_name": name, "files": files, "bytes": bytes, "folders": folders.remove(&id).unwrap_or_default() })
            })
            .collect::<Vec<_>>();
        Ok(json!({ "files": files, "bytes": bytes, "by_kind": by_kind, "shares": shares }))
    })?;
    Ok(Json(body))
}

#[derive(Debug, Deserialize)]
pub struct CleanItem {
    share_id: i64,
    path: String,
    /// Trash a folder even if it has contents. Left unset for folders from the empty-folders group.
    #[serde(default)]
    allow_non_empty: bool,
}

#[derive(Debug, Deserialize)]
pub struct CleanBody {
    items: Vec<CleanItem>,
}

const MAX_CLEAN_ITEMS: usize = 500;

/// Moves one item to its share's trash through the same checks as an ordinary delete.
fn clean_one(state: &AppState, item: &CleanItem) -> Result<(), ApiError> {
    let share = state.open_share(item.share_id, true)?;
    if item.path.is_empty() || paths::normalize_relative(&item.path)?.is_empty() {
        return Err(ApiError::bad("cannot clean share root"));
    }
    let resolved = paths::resolve_in_share(Path::new(&share.path), &item.path, true)?;
    if resolved.relative.is_empty() {
        return Err(ApiError::bad("cannot clean share root"));
    }
    // The index may be minutes old: a folder that was empty then can hold something now.
    let meta = std::fs::symlink_metadata(&resolved.lexical)?;
    if meta.is_dir() && !item.allow_non_empty && std::fs::read_dir(&resolved.lexical)?.next().is_some() {
        return Err(ApiError::conflict("folder is not empty"));
    }
    trash::move_to_trash(state, &share, &resolved.relative, &resolved.lexical)
}

pub async fn clean(State(state): State<AppState>, headers: HeaderMap, AppJson(body): AppJson<CleanBody>) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    if body.items.is_empty() || body.items.len() > MAX_CLEAN_ITEMS {
        return Err(ApiError::bad("send between 1 and 500 items"));
    }
    let mut trashed = 0usize;
    let mut failed = Vec::new();
    for item in &body.items {
        match clean_one(&state, item) {
            Ok(()) => trashed += 1,
            Err(err) => failed.push(json!({ "share_id": item.share_id, "path": item.path, "error": err.message })),
        }
    }
    Ok(Json(json!({ "trashed": trashed, "failed": failed })))
}

pub async fn junk(State(state): State<AppState>, headers: HeaderMap) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let groups = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT i.share_id, s.name, i.path, i.name, i.is_dir, i.size,
                        (i.is_dir = 1 AND NOT EXISTS (SELECT 1 FROM file_index c WHERE c.share_id = i.share_id AND c.parent = i.path))
                 FROM file_index i JOIN shares s ON s.id = i.share_id
                 WHERE (i.is_dir = 0 AND (lower(i.name) IN ('.ds_store', 'thumbs.db', 'desktop.ini')
                                          OR substr(i.name, 1, 2) IN ('._', '~$')
                                          OR lower(i.name) LIKE '%.tmp' OR lower(i.name) LIKE '%.temp'
                                          OR lower(i.name) LIKE '%.part' OR lower(i.name) LIKE '%.partial'
                                          OR lower(i.name) LIKE '%.crdownload' OR i.size = 0))
                    OR (i.is_dir = 1 AND (i.name = '__MACOSX'
                                          OR NOT EXISTS (SELECT 1 FROM file_index c WHERE c.share_id = i.share_id AND c.parent = i.path)))
                 ORDER BY i.share_id, i.path",
            )
            .map_err(db_err)?;
        let rows = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, i64>(4)? != 0,
                    r.get::<_, i64>(5)?,
                    r.get::<_, i64>(6)? != 0,
                ))
            })
            .map_err(db_err)?;

        // id -> (items kept, total bytes, total count)
        let mut found: HashMap<&'static str, (Vec<Value>, i64, usize)> = HashMap::new();
        for row in rows {
            let (share_id, share_name, path, name, is_dir, size, empty_dir) = row.map_err(db_err)?;
            let group = if is_dir {
                junk_group(&name, true, 0).or(empty_dir.then_some(EMPTY_FOLDERS))
            } else {
                junk_group(&name, false, size as u64)
            };
            let Some(group) = group else { continue };
            let entry = found.entry(group).or_default();
            entry.1 += size;
            entry.2 += 1;
            if entry.0.len() < MAX_JUNK_ITEMS {
                entry.0.push(json!({ "share_id": share_id, "share_name": share_name, "path": path, "name": name, "is_dir": is_dir, "size": size }));
            }
        }
        let groups: Vec<Value> = GROUPS
            .iter()
            .filter_map(|(id, label, description)| {
                let (items, total, count) = found.remove(id)?;
                Some(json!({
                    "id": id, "label": label, "description": description,
                    "items": items, "total_bytes": total, "truncated": count > MAX_JUNK_ITEMS,
                }))
            })
            .collect();
        Ok(groups)
    })?;
    Ok(Json(json!({ "groups": groups })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn operating_system_clutter() {
        for name in [".DS_Store", "Thumbs.db", "thumbs.db", "desktop.ini", "Desktop.INI", "._photo.jpg"] {
            assert_eq!(junk_group(name, false, 10), Some(OS_JUNK), "{name}");
        }
        assert_eq!(junk_group("__MACOSX", true, 0), Some(OS_JUNK));
        assert_eq!(junk_group("__MACOSX", false, 10), None, "only the folder is junk");
    }

    #[test]
    fn temporary_and_partial_files() {
        for name in ["~$report.docx", "a.tmp", "a.TEMP", "video.part", "x.partial", "y.crdownload", "Z.CRDOWNLOAD"] {
            assert_eq!(junk_group(name, false, 10), Some(TEMP), "{name}");
        }
    }

    #[test]
    fn zero_byte_files_that_are_not_already_junk() {
        assert_eq!(junk_group("empty.txt", false, 0), Some(EMPTY_FILES));
        assert_eq!(junk_group("empty.txt", false, 5), None);
        assert_eq!(junk_group(".DS_Store", false, 0), Some(OS_JUNK), "not repeated as an empty file");
        assert_eq!(junk_group("a.tmp", false, 0), Some(TEMP));
    }

    #[test]
    fn ordinary_names_are_not_junk() {
        for name in ["report.docx", "tmp", "temp", "part", "notes.partial.txt", "photo.jpg", "my.ini.bak"] {
            assert_eq!(junk_group(name, false, 10), None, "{name}");
        }
        assert_eq!(junk_group("Docs", true, 0), None, "folders are judged by the index");
    }
}
