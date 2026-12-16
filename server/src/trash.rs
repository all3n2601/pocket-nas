//! Recycle bin. Deleted items move into `.hearth-trash` at the root of their own share,
//! so a delete is a same-disk rename, and a table remembers where each item came from.

use std::path::Path;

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
    let trash_dir = Path::new(&share.path).join(paths::TRASH_DIR);
    std::fs::create_dir_all(&trash_dir)?;
    let meta = std::fs::symlink_metadata(lexical)?;
    let is_dir = meta.is_dir() && !meta.file_type().is_symlink();
    let size = if is_dir { dir_size(lexical) } else { meta.len() };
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dir_size_sums_nested_files() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::create_dir_all(dir.path().join("a/b")).unwrap();
        std::fs::write(dir.path().join("a/one.txt"), b"123").unwrap();
        std::fs::write(dir.path().join("a/b/two.txt"), b"45678").unwrap();
        assert_eq!(dir_size(dir.path()), 8);
    }
}
