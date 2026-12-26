//! Storage overview and junk finder, answered from the file index.

use std::collections::HashMap;
use std::path::Path;

use axum::extract::{Query, State};
use axum::http::HeaderMap;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{db_err, ApiError, AppJson};
use crate::{auth, db, index, paths, trash, AppState};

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
    if matches!(lower.as_str(), ".ds_store" | "thumbs.db" | "desktop.ini") || name.starts_with("._")
    {
        return Some(OS_JUNK);
    }
    if name.starts_with("~$")
        || [".tmp", ".temp", ".part", ".partial", ".crdownload"]
            .iter()
            .any(|ext| lower.ends_with(ext))
    {
        return Some(TEMP);
    }
    (size == 0).then_some(EMPTY_FILES)
}

const GROUPS: [(&str, &str, &str); 4] = [
    (
        OS_JUNK,
        "System clutter",
        "Hidden files macOS and Windows leave behind, such as .DS_Store and Thumbs.db.",
    ),
    (
        TEMP,
        "Temporary and partial files",
        "Office lock files and unfinished downloads.",
    ),
    (
        EMPTY_FILES,
        "Empty files",
        "Files with no content. Some programs create these on purpose, so check before removing.",
    ),
    (
        EMPTY_FOLDERS,
        "Empty folders",
        "Folders with nothing inside.",
    ),
];

const MAX_JUNK_ITEMS: usize = 500;
const TOP_FOLDERS: usize = 8;

pub async fn summary(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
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

// ---- Space map: where the space goes, one folder at a time ----

/// Most children listed by one `space` call; the long tail is folded into `other`.
const MAX_SPACE_ITEMS: usize = 200;

#[derive(Debug, Deserialize)]
pub struct SpaceQuery {
    share_id: Option<i64>,
    path: Option<String>,
}

/// One immediate child of the folder being looked at, with everything below it added up.
struct Child {
    name: String,
    path: String,
    is_dir: bool,
    modified_at: String,
    bytes: i64,
    files: i64,
    /// Bytes per file kind below this folder (a file counts only itself).
    kinds: HashMap<String, i64>,
}

impl Child {
    /// A file's own kind, or the kind holding the most bytes in a folder. Ties go to the
    /// alphabetically first kind so the answer never flips between calls.
    fn category(&self) -> &str {
        self.kinds
            .iter()
            .max_by(|a, b| a.1.cmp(b.1).then_with(|| b.0.cmp(a.0)))
            .map_or("other", |(kind, _)| kind.as_str())
    }

    fn to_json(&self) -> Value {
        json!({
            "name": self.name, "path": self.path, "is_dir": self.is_dir, "size": self.bytes, "files": self.files,
            "category": self.category(), "modified_at": self.modified_at,
        })
    }
}

/// The exclusive upper bound for every path below `prefix/`: `/` is followed by `0` in byte order.
fn below(prefix: &str) -> (String, String) {
    (format!("{prefix}/"), format!("{prefix}0"))
}

/// True when the share folder holds anything besides the reserved trash folder.
fn has_files_on_disk(root: &Path) -> bool {
    let Ok(entries) = std::fs::read_dir(root) else {
        return false;
    };
    entries
        .flatten()
        .any(|entry| entry.file_name() != paths::TRASH_DIR)
}

pub async fn space(
    State(state): State<AppState>,
    headers: HeaderMap,
    Query(query): Query<SpaceQuery>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    let share_id = query
        .share_id
        .ok_or_else(|| ApiError::bad("share_id is required"))?;
    let parts = paths::normalize_relative(query.path.as_deref().unwrap_or(""))?;
    // The folder is only ever compared against the index. The client's path never reaches the disk.
    let folder = parts.join("/");
    let parent = (!parts.is_empty()).then(|| parts[..parts.len() - 1].join("/"));

    // Adding up a big share is real work, and it holds the database lock: keep it off the async workers.
    let worker = state.clone();
    let body =
        tokio::task::spawn_blocking(move || space_blocking(&worker, share_id, &folder, parent))
            .await
            .map_err(|_| ApiError::internal())??;
    Ok(Json(body))
}

fn space_blocking(
    state: &AppState,
    share_id: i64,
    folder: &str,
    parent: Option<String>,
) -> Result<Value, ApiError> {
    let share = state.with_conn(|conn| {
        db::get_share(conn, share_id)?.ok_or_else(|| ApiError::not_found("share not found"))
    })?;
    let online = Path::new(&share.path).is_dir();
    let scanned_at = index::status(state)?.scanned_at;

    let mut body = state.with_conn(|conn| {
        if !folder.is_empty() {
            let is_dir: Option<i64> = conn
                .query_row("SELECT is_dir FROM file_index WHERE share_id = ?1 AND path = ?2", rusqlite::params![share_id, folder], |r| r.get(0))
                .map(Some)
                .or_else(|err| if matches!(err, rusqlite::Error::QueryReturnedNoRows) { Ok(None) } else { Err(err) })
                .map_err(db_err)?;
            match is_dir {
                None => return Err(ApiError::not_found("not found")),
                Some(0) => return Err(ApiError::bad("not a folder")),
                Some(_) => {}
            }
        }
        let has_rows: bool = conn
            .query_row("SELECT EXISTS (SELECT 1 FROM file_index WHERE share_id = ?1)", [share_id], |r| r.get(0))
            .map_err(db_err)?;

        // SQLite adds up every row below the folder and hands back one row per immediate child,
        // biggest first. Only the first MAX_SPACE_ITEMS are kept, so memory stays flat however many
        // files the folder holds. `substr` counts characters, not bytes, so the offset must too.
        let skip = if folder.is_empty() { 1 } else { folder.chars().count() as i64 + 2 };
        let (range, low, high) = if folder.is_empty() {
            ("path >= ?2".to_string(), String::new(), None)
        } else {
            let (low, high) = below(folder);
            ("path >= ?2 AND path < ?4".to_string(), low, Some(high))
        };
        let sql = format!(
            "SELECT child, max(CASE WHEN direct THEN is_dir ELSE 1 END), coalesce(max(CASE WHEN direct THEN modified_at END), ''),
                    coalesce(sum(CASE WHEN is_dir = 0 THEN size END), 0), count(CASE WHEN is_dir = 0 THEN 1 END)
             FROM (SELECT CASE WHEN instr(rest, '/') > 0 THEN substr(rest, 1, instr(rest, '/') - 1) ELSE rest END AS child,
                          instr(rest, '/') = 0 AS direct, is_dir, size, modified_at
                   FROM (SELECT substr(path, ?3) AS rest, is_dir, size, modified_at FROM file_index WHERE share_id = ?1 AND {range}))
             GROUP BY child ORDER BY coalesce(sum(CASE WHEN is_dir = 0 THEN size END), 0) DESC, lower(child), child"
        );
        let mut stmt = conn.prepare(&sql).map_err(db_err)?;
        let map = |r: &rusqlite::Row<'_>| -> rusqlite::Result<(String, bool, String, i64, i64)> {
            Ok((r.get(0)?, r.get::<_, i64>(1)? != 0, r.get(2)?, r.get(3)?, r.get(4)?))
        };
        let rows = match &high {
            Some(high) => stmt.query_map(rusqlite::params![share_id, low, skip, high], map),
            None => stmt.query_map(rusqlite::params![share_id, low, skip], map),
        }
        .map_err(db_err)?;

        let (mut total_bytes, mut total_files) = (0i64, 0i64);
        let mut kept: Vec<Child> = Vec::new();
        let (mut tail_items, mut tail_bytes, mut tail_files) = (0i64, 0i64, 0i64);
        for row in rows {
            let (name, is_dir, modified_at, bytes, files) = row.map_err(db_err)?;
            total_bytes += bytes;
            total_files += files;
            if kept.len() < MAX_SPACE_ITEMS {
                let path = if folder.is_empty() { name.clone() } else { format!("{folder}/{name}") };
                kept.push(Child { name, path, is_dir, modified_at, bytes, files, kinds: HashMap::new() });
            } else {
                tail_items += 1;
                tail_bytes += bytes;
                tail_files += files;
            }
        }
        drop(stmt);

        fill_kinds(conn, share_id, skip, &low, high.as_deref(), &mut kept)?;
        // SQLite's lower() only folds ASCII; settle name ties with the same rule the clients use.
        kept.sort_by(|a, b| b.bytes.cmp(&a.bytes).then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase())).then_with(|| a.name.cmp(&b.name)));
        Ok(json!({
            "total_bytes": total_bytes, "total_files": total_files,
            "items": kept.iter().map(Child::to_json).collect::<Vec<_>>(),
            "truncated": tail_items > 0,
            "other": { "items": tail_items, "bytes": tail_bytes, "files": tail_files },
            "has_rows": has_rows,
        }))
    })?;

    let has_rows = body["has_rows"].as_bool().unwrap_or(false);
    let object = body.as_object_mut().ok_or_else(ApiError::internal)?;
    object.remove("has_rows");
    object.insert("share_id".into(), json!(share.id));
    object.insert("share_name".into(), json!(share.name));
    object.insert("path".into(), json!(folder));
    object.insert("parent".into(), json!(parent));
    object.insert("read_only".into(), json!(!share.writable));
    object.insert("online".into(), json!(online));
    // A share added after the last scan has no rows yet even though the index has been through
    // a pass, so "scanned" only counts when the folder is genuinely empty on disk.
    let indexed = has_rows || (scanned_at.is_some() && !has_files_on_disk(Path::new(&share.path)));
    object.insert("indexed".into(), json!(indexed));
    object.insert("scanned_at".into(), json!(scanned_at));
    Ok(body)
}

/// Bytes per file kind for the listed children, so each folder can be given its dominant category.
/// Only the kept children are asked about, so the result is bounded by `MAX_SPACE_ITEMS` times the
/// number of kinds.
fn fill_kinds(
    conn: &rusqlite::Connection,
    share_id: i64,
    skip: i64,
    low: &str,
    high: Option<&str>,
    kept: &mut [Child],
) -> Result<(), ApiError> {
    if kept.is_empty() {
        return Ok(());
    }
    let range = if high.is_some() {
        "path >= ?2 AND path < ?4"
    } else {
        "path >= ?2"
    };
    let marks = vec!["?"; kept.len()].join(", ");
    let sql = format!(
        "SELECT child, kind, sum(size)
         FROM (SELECT CASE WHEN instr(rest, '/') > 0 THEN substr(rest, 1, instr(rest, '/') - 1) ELSE rest END AS child, kind, size
               FROM (SELECT substr(path, ?3) AS rest, kind, size FROM file_index WHERE share_id = ?1 AND is_dir = 0 AND {range}))
         WHERE child IN ({marks}) GROUP BY child, kind"
    );
    let mut params: Vec<rusqlite::types::Value> =
        vec![share_id.into(), low.to_string().into(), skip.into()];
    if let Some(high) = high {
        params.push(high.to_string().into());
    }
    params.extend(
        kept.iter()
            .map(|c| rusqlite::types::Value::from(c.name.clone())),
    );
    let mut stmt = conn.prepare(&sql).map_err(db_err)?;
    let rows = stmt
        .query_map(rusqlite::params_from_iter(params), |r| {
            Ok((
                r.get::<_, String>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, i64>(2)?,
            ))
        })
        .map_err(db_err)?;
    let index: HashMap<String, usize> = kept
        .iter()
        .enumerate()
        .map(|(i, c)| (c.name.clone(), i))
        .collect();
    for row in rows {
        let (child, kind, bytes) = row.map_err(db_err)?;
        if let Some(&i) = index.get(&child) {
            kept[i].kinds.insert(kind, bytes);
        }
    }
    Ok(())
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
    if meta.is_dir()
        && !item.allow_non_empty
        && std::fs::read_dir(&resolved.lexical)?.next().is_some()
    {
        return Err(ApiError::conflict("folder is not empty"));
    }
    trash::move_to_trash(state, &share, &resolved.relative, &resolved.lexical)
}

pub async fn clean(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<CleanBody>,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    if body.items.is_empty() || body.items.len() > MAX_CLEAN_ITEMS {
        return Err(ApiError::bad("send between 1 and 500 items"));
    }
    let mut trashed = 0usize;
    let mut failed = Vec::new();
    for item in &body.items {
        match clean_one(&state, item) {
            Ok(()) => trashed += 1,
            Err(err) => failed.push(
                json!({ "share_id": item.share_id, "path": item.path, "error": err.message }),
            ),
        }
    }
    Ok(Json(json!({ "trashed": trashed, "failed": failed })))
}

pub async fn junk(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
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
    fn files_on_disk_ignore_the_trash_folder() {
        let dir = tempfile::tempdir().unwrap();
        assert!(!has_files_on_disk(dir.path()));
        std::fs::create_dir(dir.path().join(paths::TRASH_DIR)).unwrap();
        assert!(!has_files_on_disk(dir.path()));
        std::fs::write(dir.path().join("a.txt"), "x").unwrap();
        assert!(has_files_on_disk(dir.path()));
        assert!(!has_files_on_disk(&dir.path().join("missing")));
    }

    #[test]
    fn operating_system_clutter() {
        for name in [
            ".DS_Store",
            "Thumbs.db",
            "thumbs.db",
            "desktop.ini",
            "Desktop.INI",
            "._photo.jpg",
        ] {
            assert_eq!(junk_group(name, false, 10), Some(OS_JUNK), "{name}");
        }
        assert_eq!(junk_group("__MACOSX", true, 0), Some(OS_JUNK));
        assert_eq!(
            junk_group("__MACOSX", false, 10),
            None,
            "only the folder is junk"
        );
    }

    #[test]
    fn temporary_and_partial_files() {
        for name in [
            "~$report.docx",
            "a.tmp",
            "a.TEMP",
            "video.part",
            "x.partial",
            "y.crdownload",
            "Z.CRDOWNLOAD",
        ] {
            assert_eq!(junk_group(name, false, 10), Some(TEMP), "{name}");
        }
    }

    #[test]
    fn zero_byte_files_that_are_not_already_junk() {
        assert_eq!(junk_group("empty.txt", false, 0), Some(EMPTY_FILES));
        assert_eq!(junk_group("empty.txt", false, 5), None);
        assert_eq!(
            junk_group(".DS_Store", false, 0),
            Some(OS_JUNK),
            "not repeated as an empty file"
        );
        assert_eq!(junk_group("a.tmp", false, 0), Some(TEMP));
    }

    #[test]
    fn ordinary_names_are_not_junk() {
        for name in [
            "report.docx",
            "tmp",
            "temp",
            "part",
            "notes.partial.txt",
            "photo.jpg",
            "my.ini.bak",
        ] {
            assert_eq!(junk_group(name, false, 10), None, "{name}");
        }
        assert_eq!(
            junk_group("Docs", true, 0),
            None,
            "folders are judged by the index"
        );
    }

    fn child(kinds: &[(&str, i64)]) -> Child {
        Child {
            name: "x".into(),
            path: "x".into(),
            is_dir: true,
            modified_at: String::new(),
            bytes: kinds.iter().map(|k| k.1).sum(),
            files: kinds.len() as i64,
            kinds: kinds.iter().map(|(k, n)| (k.to_string(), *n)).collect(),
        }
    }

    #[test]
    fn a_folders_category_is_the_kind_with_the_most_bytes() {
        assert_eq!(
            child(&[("image", 10), ("video", 500), ("doc", 20)]).category(),
            "video"
        );
        assert_eq!(child(&[("image", 10)]).category(), "image");
        assert_eq!(
            child(&[]).category(),
            "other",
            "an empty folder has no dominant kind"
        );
        assert_eq!(
            child(&[("video", 5), ("audio", 5), ("doc", 5)]).category(),
            "audio",
            "ties go to the first name, always"
        );
    }

    #[test]
    fn everything_below_a_folder_sits_between_its_two_bounds() {
        let (low, high) = below("Photos");
        assert_eq!((low.as_str(), high.as_str()), ("Photos/", "Photos0"));
        for inside in ["Photos/a", "Photos/2019/b.jpg"] {
            assert!(inside >= low.as_str() && inside < high.as_str(), "{inside}");
        }
        for outside in [
            "Photos",
            "Photos 2/a",
            "Photos-old/a",
            "Photos0/a",
            "Photosx/a",
        ] {
            assert!(
                !(outside >= low.as_str() && outside < high.as_str()),
                "{outside}"
            );
        }
    }
}
