//! A searchable index of every share's files, kept fresh by size/mtime-diff rescans.

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;
use std::time::Duration;

use axum::extract::{Request, State};
use axum::http::{Method, StatusCode};
use axum::middleware::Next;
use axum::response::Response;

use serde::Serialize;

use crate::error::ApiError;
use crate::{db, paths, AppState};

/// State shared by the scanner, the background task and the status endpoint.
pub struct IndexRuntime {
    scan_lock: Mutex<()>,
    scanning: AtomicBool,
    scanned_at: Mutex<Option<String>>,
    touched: AtomicBool,
    wake: tokio::sync::Notify,
}

impl IndexRuntime {
    pub fn new() -> Self {
        Self {
            scan_lock: Mutex::new(()),
            scanning: AtomicBool::new(false),
            scanned_at: Mutex::new(None),
            touched: AtomicBool::new(false),
            wake: tokio::sync::Notify::new(),
        }
    }

    pub fn touch(&self) {
        self.touched.store(true, Ordering::SeqCst);
        self.wake.notify_one();
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct IndexStatus {
    pub files: u64,
    pub scanned_at: Option<String>,
    pub scanning: bool,
}

/// One directory entry as the walker saw it.
#[derive(Debug, Clone)]
struct WalkItem {
    path: String,
    name: String,
    parent: String,
    is_dir: bool,
    size: u64,
    modified_at: String,
}

/// Reads one entry without following links; `None` when it is a link, a special file
/// (pipe, device, socket), vanished, or unreadable.
fn entry_item(entry: &std::fs::DirEntry, parent: &str) -> Option<WalkItem> {
    let file_type = entry.file_type().ok()?;
    if file_type.is_symlink() || !(file_type.is_dir() || file_type.is_file()) {
        return None;
    }
    let meta = entry.metadata().ok()?;
    let name = entry.file_name().to_string_lossy().into_owned();
    if name.is_empty() || name.contains('\0') {
        return None;
    }
    let is_dir = file_type.is_dir();
    Some(WalkItem {
        path: paths::join_rel(parent, &name),
        name,
        parent: parent.to_string(),
        is_dir,
        size: if is_dir { 0 } else { meta.len() },
        modified_at: db::format_system_time(meta.modified().unwrap_or(std::time::UNIX_EPOCH)),
    })
}

/// What a walk found, and the folders it could not read.
struct Walk {
    items: Vec<WalkItem>,
    /// Folders whose listing failed: nothing under them may be treated as deleted.
    unreadable: Vec<String>,
}

/// Every file and folder under `root`, without touching the database. `None` when the root
/// itself cannot be listed (permissions, a drive that went away): that is not an empty share.
fn walk_share(root: &Path) -> Option<Walk> {
    let mut walk = Walk {
        items: Vec::new(),
        unreadable: Vec::new(),
    };
    let mut stack = vec![(root.to_path_buf(), String::new())];
    while let Some((dir, rel)) = stack.pop() {
        // A folder swapped for a symlink since it was listed must not be followed. This check and
        // the listing below are two steps, so a swap in the gap can still slip through; closing
        // it fully means walking with directory file descriptors. That needs a writer inside the
        // share, who can already read those files directly, and results only go to the signed-in
        // owner, so it is accepted for now and revisited with multiple users.
        if !rel.is_empty() && !is_plain_dir(&dir) {
            walk.unreadable.push(rel);
            continue;
        }
        let read = match std::fs::read_dir(&dir) {
            Ok(read) => read,
            Err(_) if rel.is_empty() => return None,
            Err(_) => {
                walk.unreadable.push(rel);
                continue;
            }
        };
        for entry in read.flatten() {
            let Some(item) = entry_item(&entry, &rel) else {
                continue;
            };
            // The share's own trash, and the trash of any share nested inside this one.
            if item.name.eq_ignore_ascii_case(paths::TRASH_DIR) || paths::in_data_dir(&entry.path())
            {
                continue;
            }
            if item.is_dir {
                stack.push((entry.path(), item.path.clone()));
            }
            walk.items.push(item);
        }
    }
    Some(walk)
}

const IMAGE: &[&str] = &[
    "jpg", "jpeg", "png", "gif", "webp", "heic", "bmp", "svg", "tif", "tiff",
];
const VIDEO: &[&str] = &["mp4", "mov", "m4v", "webm", "mkv", "avi", "wmv"];
const AUDIO: &[&str] = &["mp3", "wav", "flac", "m4a", "ogg", "aac"];
const DOC: &[&str] = &["pdf", "doc", "docx", "txt", "md", "rtf", "odt"];
const SHEET: &[&str] = &["xls", "xlsx", "csv", "numbers", "ods"];
const ARCHIVE: &[&str] = &["zip", "rar", "7z", "tar", "gz", "tgz", "bz2"];
const CODE: &[&str] = &[
    "rs", "js", "ts", "py", "html", "css", "json", "xml", "yaml", "yml", "toml", "sh", "c", "cpp",
    "h", "java", "go", "rb", "php", "swift", "kt",
];
const TEXT: &[&str] = &[
    "txt", "md", "csv", "json", "log", "rs", "js", "ts", "py", "html", "css", "xml", "yaml", "yml",
    "toml", "ini", "sh",
];

fn extension(name: &str) -> Option<String> {
    let dot = name.rfind('.')?;
    if dot == 0 {
        return None;
    }
    Some(name[dot + 1..].to_ascii_lowercase())
}

pub fn kind_for(name: &str, is_dir: bool) -> &'static str {
    if is_dir {
        return "folder";
    }
    let Some(ext) = extension(name) else {
        return "other";
    };
    let ext = ext.as_str();
    if IMAGE.contains(&ext) {
        "image"
    } else if VIDEO.contains(&ext) {
        "video"
    } else if AUDIO.contains(&ext) {
        "audio"
    } else if DOC.contains(&ext) {
        "doc"
    } else if SHEET.contains(&ext) {
        "sheet"
    } else if ARCHIVE.contains(&ext) {
        "archive"
    } else if CODE.contains(&ext) {
        "code"
    } else {
        "other"
    }
}

pub fn is_text_like(name: &str) -> bool {
    extension(name).is_some_and(|ext| TEXT.contains(&ext.as_str()))
}

const BATCH: usize = 500;
const MAX_TEXT_FILE: u64 = 1024 * 1024;
const MAX_TEXT_READ: usize = 256 * 1024;

/// Opens `path` read-only without following a symlink in the last component and without
/// blocking on a pipe, atomically in the one system call (unix). Elsewhere it is a plain open.
pub(crate) fn open_nofollow(path: &Path) -> std::io::Result<std::fs::File> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        std::fs::OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK)
            .open(path)
    }
    #[cfg(not(unix))]
    {
        std::fs::File::open(path)
    }
}

/// Opens `path` only if it is a regular file right now and the handle really is that file.
/// A path swapped for a symlink (or a pipe, or another file) between listing and opening is
/// refused, so the scanner never reads outside the share through a link planted mid-scan.
pub(crate) fn open_plain_file(path: &Path) -> std::io::Result<std::fs::File> {
    let not_plain = || std::io::Error::new(std::io::ErrorKind::InvalidInput, "not a regular file");
    // symlink_metadata does not follow links: a symlink, pipe, device or folder is not `is_file()`.
    let before = std::fs::symlink_metadata(path)?;
    if !before.is_file() {
        return Err(not_plain());
    }
    let file = open_nofollow(path)?;
    let opened = file.metadata()?;
    if !opened.is_file() {
        return Err(not_plain());
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        // The handle must be the very file we checked, not one swapped in since.
        if opened.dev() != before.dev() || opened.ino() != before.ino() {
            return Err(not_plain());
        }
    }
    Ok(file)
}

/// True when `path` is a real directory, not a symlink to one.
fn is_plain_dir(path: &Path) -> bool {
    std::fs::symlink_metadata(path)
        .is_ok_and(|meta| meta.is_dir() && !meta.file_type().is_symlink())
}

/// The first 256 KiB of a text file as UTF-8, or `None` when it is not valid text.
fn read_text(path: &Path) -> Option<String> {
    use std::io::Read;
    let file = open_plain_file(path).ok()?;
    let mut buf = Vec::new();
    file.take(MAX_TEXT_READ as u64).read_to_end(&mut buf).ok()?;
    match std::str::from_utf8(&buf) {
        Ok(text) => Some(text.to_string()),
        // A multi-byte character cut by the read limit is fine; genuinely bad bytes are not.
        Err(err) if err.error_len().is_none() && buf.len() == MAX_TEXT_READ => {
            Some(String::from_utf8_lossy(&buf[..err.valid_up_to()]).into_owned())
        }
        Err(_) => None,
    }
}

/// Stop collecting a batch once it holds this much text, so one write never tokenizes a huge pile.
const MAX_BATCH_BYTES: usize = 8 * 1024 * 1024;

fn scan_share(state: &AppState, share: &db::ShareRecord) -> Result<(), ApiError> {
    let root = Path::new(&share.path);
    if !root.is_dir() {
        return Ok(()); // offline: keep what we know
    }
    let Some(walk) = walk_share(root) else {
        return Ok(()); // the root cannot be listed: keep what we know
    };
    let mut known = state.with_conn(|conn| db::index_rows(conn, share.id))?;

    let mut batch: Vec<db::IndexEntry> = Vec::new();
    let mut batch_bytes = 0usize;
    let flush =
        |batch: &mut Vec<db::IndexEntry>, batch_bytes: &mut usize| -> Result<(), ApiError> {
            if !batch.is_empty() {
                state.with_conn(|conn| db::index_apply(conn, share.id, batch, &[]))?;
                batch.clear();
            }
            *batch_bytes = 0;
            Ok(())
        };

    for item in walk.items {
        if let Some((_, size, modified)) = known.remove(&item.path) {
            if size == item.size && modified == item.modified_at {
                continue;
            }
        }
        let body = if !item.is_dir && is_text_like(&item.name) && item.size <= MAX_TEXT_FILE {
            read_text(&root.join(&item.path))
        } else {
            None
        };
        batch_bytes += body.as_ref().map_or(0, String::len);
        batch.push(db::IndexEntry {
            kind: kind_for(&item.name, item.is_dir).to_string(),
            path: item.path,
            name: item.name,
            parent: item.parent,
            is_dir: item.is_dir,
            size: item.size,
            modified_at: item.modified_at,
            body,
        });
        if batch.len() >= BATCH || batch_bytes >= MAX_BATCH_BYTES {
            flush(&mut batch, &mut batch_bytes)?;
        }
    }
    flush(&mut batch, &mut batch_bytes)?;

    // Whatever was not seen is gone, except under folders we could not read.
    let gone: Vec<i64> = known
        .iter()
        .filter(|(path, _)| {
            !walk
                .unreadable
                .iter()
                .any(|dir| path.starts_with(&format!("{dir}/")))
        })
        .map(|(_, (id, _, _))| *id)
        .collect();
    for chunk in gone.chunks(BATCH) {
        state.with_conn(|conn| db::index_apply(conn, share.id, &[], chunk))?;
    }
    Ok(())
}

/// Clears the "scanning" flag when a scan ends, however it ends.
struct ScanningGuard<'a>(&'a AtomicBool);

impl Drop for ScanningGuard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

pub fn scan_all(state: &AppState) -> Result<IndexStatus, ApiError> {
    let _serial = state
        .index
        .scan_lock
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    state.index.scanning.store(true, Ordering::SeqCst);
    let _flag = ScanningGuard(&state.index.scanning);

    state.with_conn(db::index_drop_missing_shares)?;
    let shares = state.with_conn(|conn| db::list_shares(conn))?;
    for share in &shares {
        if let Err(err) = scan_share(state, share) {
            tracing::error!(share = share.id, error = err.message, "index scan failed");
        }
    }
    if let Ok(mut at) = state.index.scanned_at.lock() {
        *at = Some(db::now_rfc3339());
    }
    drop(_flag);
    status(state)
}

/// True when a finished request changed files, so the index should refresh soon.
pub fn should_touch(method: &Method, path: &str, status: StatusCode) -> bool {
    if !status.is_success() {
        return false;
    }
    let changes = *method == Method::POST || *method == Method::PATCH || *method == Method::DELETE;
    if !changes {
        return false;
    }
    if path == "/api/v1/shares" || path.starts_with("/api/v1/shares/") {
        return true;
    }
    if *method == Method::POST
        && path.starts_with("/api/v1/uploads/")
        && path.ends_with("/complete")
    {
        return true;
    }
    if *method == Method::POST && path.starts_with("/api/v1/trash/") && path.ends_with("/restore") {
        return true;
    }
    // First-run setup creates the first shares.
    *method == Method::POST
        && matches!(
            path,
            "/api/v1/backup/upload" | "/api/v1/setup" | "/api/v1/housekeeping/clean"
        )
}

/// Middleware: tells the indexer after every successful file-changing request.
pub async fn touch_after_change(
    State(state): State<AppState>,
    request: Request,
    next: Next,
) -> Response {
    let method = request.method().clone();
    let path = request.uri().path().to_string();
    let response = next.run(request).await;
    if should_touch(&method, &path, response.status()) {
        state.index_touch();
    }
    response
}

/// Returns after `interval`, or once a change was reported and `debounce` passed with no
/// further change.
pub async fn wait_for_work(state: &AppState, interval: Duration, debounce: Duration) {
    let runtime = &state.index;
    let deadline = tokio::time::sleep(interval);
    tokio::pin!(deadline);
    tokio::select! {
        _ = &mut deadline => return,
        _ = runtime.wake.notified() => {}
    }
    loop {
        runtime.touched.store(false, Ordering::SeqCst);
        tokio::select! {
            _ = tokio::time::sleep(debounce) => {
                if !runtime.touched.load(Ordering::SeqCst) {
                    return;
                }
            }
            _ = runtime.wake.notified() => {}
        }
    }
}

const RESCAN_EVERY: Duration = Duration::from_secs(10 * 60);
const QUIET_BEFORE_RESCAN: Duration = Duration::from_secs(2);

/// Starts the background loop: scan everything, wait for work, repeat. Needs a Tokio runtime.
pub fn spawn_index_task(state: AppState) {
    tokio::spawn(async move {
        loop {
            let worker = state.clone();
            let _ = tokio::task::spawn_blocking(move || scan_all(&worker)).await;
            wait_for_work(&state, RESCAN_EVERY, QUIET_BEFORE_RESCAN).await;
        }
    });
}

pub fn status(state: &AppState) -> Result<IndexStatus, ApiError> {
    Ok(IndexStatus {
        files: state.with_conn(|conn| db::index_count(conn))?,
        scanned_at: state
            .index
            .scanned_at
            .lock()
            .map_err(|_| ApiError::internal())?
            .clone(),
        scanning: state.index.scanning.load(Ordering::SeqCst),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    struct Fixture {
        _dir: tempfile::TempDir,
        root: std::path::PathBuf,
        state: AppState,
    }

    fn fixture() -> Fixture {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("share");
        fs::create_dir_all(&root).unwrap();
        let state = crate::new_state(dir.path().join("data"));
        state
            .with_conn(|c| {
                db::insert_share(c, "Media", root.to_str().unwrap(), true, &db::now_rfc3339())
            })
            .unwrap();
        Fixture {
            _dir: dir,
            root,
            state,
        }
    }

    fn add_share(f: &Fixture, name: &str, path: &Path) -> i64 {
        f.state
            .with_conn(|c| {
                db::insert_share(c, name, path.to_str().unwrap(), true, &db::now_rfc3339())
            })
            .unwrap()
    }

    fn rows(f: &Fixture) -> Vec<(i64, String, String, String, bool, u64, String)> {
        f.state
            .with_conn(|c| {
                let mut stmt = c
                    .prepare("SELECT share_id, path, name, parent, is_dir, size, kind FROM file_index ORDER BY share_id, path")
                    .unwrap();
                Ok(stmt
                    .query_map([], |r| {
                        Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get::<_, i64>(4)? != 0, r.get::<_, i64>(5)? as u64, r.get(6)?))
                    })
                    .unwrap()
                    .map(|r| r.unwrap())
                    .collect())
            })
            .unwrap()
    }

    fn paths(f: &Fixture) -> Vec<String> {
        rows(f).into_iter().map(|r| r.1).collect()
    }

    /// Paths of index rows whose text matches `term`.
    fn found(f: &Fixture, term: &str) -> Vec<String> {
        f.state
            .with_conn(|c| {
                let mut stmt = c
                    .prepare("SELECT i.path FROM file_fts JOIN file_index i ON i.id = file_fts.rowid WHERE file_fts MATCH ?1 ORDER BY i.path")
                    .unwrap();
                Ok(stmt.query_map([format!("\"{term}\"")], |r| r.get::<_, String>(0)).unwrap().map(|r| r.unwrap()).collect())
            })
            .unwrap()
    }

    fn counts(f: &Fixture) -> (u64, u64) {
        f.state
            .with_conn(|c| {
                let idx: i64 = c.query_row("SELECT count(*) FROM file_index", [], |r| r.get(0)).unwrap();
                let fts: i64 = c.query_row("SELECT count(*) FROM file_fts", [], |r| r.get(0)).unwrap();
                let orphans: i64 = c
                    .query_row("SELECT count(*) FROM file_fts WHERE rowid NOT IN (SELECT id FROM file_index)", [], |r| r.get(0))
                    .unwrap();
                assert_eq!(orphans, 0, "orphan FTS rows");
                Ok((idx as u64, fts as u64))
            })
            .unwrap()
    }

    #[test]
    fn fts5_is_available() {
        let conn = rusqlite::Connection::open_in_memory().unwrap();
        conn.execute_batch(
            "CREATE VIRTUAL TABLE t USING fts5(a); INSERT INTO t VALUES ('hello world');",
        )
        .unwrap();
        let n: i64 = conn
            .query_row("SELECT count(*) FROM t WHERE t MATCH 'hel*'", [], |r| {
                r.get(0)
            })
            .unwrap();
        assert_eq!(n, 1);
    }

    #[test]
    fn kind_mapping() {
        for (name, kind) in [
            ("a.JPG", "image"),
            ("v.webm", "video"),
            ("s.flac", "audio"),
            ("r.pdf", "doc"),
            ("t.xlsx", "sheet"),
            ("z.zip", "archive"),
            ("m.rs", "code"),
            ("x.bin", "other"),
            ("noext", "other"),
        ] {
            assert_eq!(kind_for(name, false), kind, "{name}");
        }
        assert_eq!(kind_for("photos.jpg", true), "folder");
    }

    #[test]
    fn text_like_extensions() {
        for ext in [
            "txt", "md", "csv", "json", "log", "rs", "js", "ts", "py", "html", "css", "xml",
            "yaml", "yml", "toml", "ini", "sh", "TXT",
        ] {
            assert!(is_text_like(&format!("a.{ext}")), "{ext}");
        }
        assert!(!is_text_like("a.pdf"));
        assert!(!is_text_like("Makefile"));
    }

    #[test]
    fn scan_indexes_files_and_folders() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "hello").unwrap();
        fs::create_dir(f.root.join("docs")).unwrap();
        fs::write(f.root.join("docs/b.md"), "# title").unwrap();
        fs::write(f.root.join("docs/c.bin"), [0u8, 159, 146, 150]).unwrap();
        scan_all(&f.state).unwrap();
        let r = rows(&f);
        assert_eq!(r.len(), 4);
        assert_eq!(
            r[0],
            (
                1,
                "a.txt".to_string(),
                "a.txt".to_string(),
                String::new(),
                false,
                5,
                "doc".to_string()
            )
        );
        let docs = r.iter().find(|x| x.1 == "docs").unwrap();
        assert!(docs.4 && docs.6 == "folder" && docs.3.is_empty());
        let b = r.iter().find(|x| x.1 == "docs/b.md").unwrap();
        assert_eq!((b.2.as_str(), b.3.as_str(), b.5), ("b.md", "docs", 7));
        let c = r.iter().find(|x| x.1 == "docs/c.bin").unwrap();
        assert_eq!(c.6, "other");
    }

    #[test]
    fn text_content_is_searchable() {
        let f = fixture();
        fs::create_dir(f.root.join("docs")).unwrap();
        fs::write(f.root.join("docs/b.md"), "the quarterly budget review").unwrap();
        fs::write(f.root.join("docs/c.bin"), [0u8, 159, 146, 150]).unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(found(&f, "budget"), vec!["docs/b.md"]);
        assert_eq!(
            found(&f, "c"),
            vec!["docs/c.bin"],
            "name is searchable even without a body"
        );
    }

    #[test]
    fn non_utf8_and_huge_text_are_name_only() {
        let f = fixture();
        fs::write(
            f.root.join("bad.txt"),
            [b'o', b'k', 0xff, 0xfe, b' ', b'z', b'e', b'b', b'r', b'a'],
        )
        .unwrap();
        fs::write(
            f.root.join("big.txt"),
            format!("zebra {}", "x ".repeat(1_100_000)),
        )
        .unwrap();
        scan_all(&f.state).unwrap();
        assert!(found(&f, "zebra").is_empty());
        assert_eq!(found(&f, "bad"), vec!["bad.txt"]);
        assert_eq!(found(&f, "big"), vec!["big.txt"]);
    }

    #[test]
    fn only_the_first_256k_is_indexed() {
        let f = fixture();
        let mut text = String::from("earlyword ");
        text.push_str(&"filler ".repeat(50_000));
        text.push_str("lateword");
        assert!(text.len() > 300_000 && text.len() < 1_000_000);
        fs::write(f.root.join("long.txt"), text).unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(found(&f, "earlyword"), vec!["long.txt"]);
        assert!(found(&f, "lateword").is_empty());
    }

    #[test]
    fn rescan_updates_changed_files() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "oldword").unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(found(&f, "oldword"), vec!["a.txt"]);
        fs::write(f.root.join("a.txt"), "newword with more bytes").unwrap();
        scan_all(&f.state).unwrap();
        assert!(found(&f, "oldword").is_empty());
        assert_eq!(found(&f, "newword"), vec!["a.txt"]);
        let (idx, fts) = counts(&f);
        assert_eq!(idx, fts);
    }

    #[test]
    fn renamed_and_deleted_files_leave_no_trace() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "alpha").unwrap();
        fs::create_dir(f.root.join("docs")).unwrap();
        fs::write(f.root.join("docs/b.md"), "beta").unwrap();
        scan_all(&f.state).unwrap();
        fs::rename(f.root.join("a.txt"), f.root.join("z.txt")).unwrap();
        fs::remove_file(f.root.join("docs/b.md")).unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["docs", "z.txt"]);
        assert!(found(&f, "beta").is_empty());
        assert_eq!(found(&f, "alpha"), vec!["z.txt"]);
        let (idx, fts) = counts(&f);
        assert_eq!(idx, 2);
        assert_eq!(idx, fts);
    }

    #[test]
    fn vanishing_entries_are_skipped() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("gone.txt"), "x").unwrap();
        fs::write(dir.path().join("stays.txt"), "y").unwrap();
        let entries: Vec<_> = fs::read_dir(dir.path())
            .unwrap()
            .map(|e| e.unwrap())
            .collect();
        fs::remove_file(dir.path().join("gone.txt")).unwrap();
        let items: Vec<_> = entries.iter().filter_map(|e| entry_item(e, "")).collect();
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].name, "stays.txt");
    }

    #[cfg(unix)]
    #[test]
    fn symlinks_are_not_followed_or_indexed() {
        let f = fixture();
        let outside = tempfile::tempdir().unwrap();
        fs::write(outside.path().join("secret.txt"), "secret").unwrap();
        std::os::unix::fs::symlink(outside.path(), f.root.join("link")).unwrap();
        std::os::unix::fs::symlink(outside.path().join("secret.txt"), f.root.join("link.txt"))
            .unwrap();
        fs::write(f.root.join("real.txt"), "real").unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["real.txt"]);
    }

    #[test]
    fn trash_folder_is_not_indexed() {
        let f = fixture();
        fs::create_dir_all(f.root.join(".hearth-trash/abc")).unwrap();
        fs::write(f.root.join(".hearth-trash/abc/file.txt"), "trashed").unwrap();
        fs::write(f.root.join("kept.txt"), "kept").unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["kept.txt"]);
        assert!(found(&f, "trashed").is_empty());
    }

    #[test]
    fn offline_share_keeps_its_rows() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "alpha").unwrap();
        scan_all(&f.state).unwrap();
        let away = f.root.with_file_name("share-away");
        fs::rename(&f.root, &away).unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["a.txt"], "offline share keeps its rows");
        fs::rename(&away, &f.root).unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["a.txt"]);
    }

    #[test]
    fn shares_do_not_mix_and_removed_share_is_dropped() {
        let f = fixture();
        let second = f.root.with_file_name("share2");
        fs::create_dir_all(&second).unwrap();
        let second_id = add_share(&f, "Second", &second);
        fs::write(f.root.join("same.txt"), "from one").unwrap();
        fs::write(second.join("same.txt"), "from two").unwrap();
        scan_all(&f.state).unwrap();
        let r = rows(&f);
        assert_eq!(
            r.iter().map(|x| (x.0, x.1.clone())).collect::<Vec<_>>(),
            vec![(1, "same.txt".into()), (second_id, "same.txt".into())]
        );
        f.state
            .with_conn(|c| db::delete_share(c, second_id))
            .unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(rows(&f).len(), 1);
        assert!(found(&f, "two").is_empty());
        let (idx, fts) = counts(&f);
        assert_eq!(idx, fts);
    }

    #[test]
    fn scan_all_reports_status() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "a").unwrap();
        let before = status(&f.state).unwrap();
        assert_eq!(
            (before.files, before.scanned_at.is_none(), before.scanning),
            (0, true, false)
        );
        let after = scan_all(&f.state).unwrap();
        assert_eq!(after.files, 1);
        assert!(after.scanned_at.is_some());
        assert!(!after.scanning);
    }

    // ---- freshness ----

    #[test]
    fn which_requests_touch_the_index() {
        use axum::http::Method as M;
        let yes = [
            (M::POST, "/api/v1/shares", 201),
            (M::PATCH, "/api/v1/shares/2", 200),
            (M::DELETE, "/api/v1/shares/2", 204),
            (M::POST, "/api/v1/shares/1/mkdir", 201),
            (M::POST, "/api/v1/shares/1/rename", 200),
            (M::DELETE, "/api/v1/shares/1/files", 204),
            (M::POST, "/api/v1/shares/1/upload", 201),
            (M::POST, "/api/v1/uploads/abc/complete", 201),
            (M::POST, "/api/v1/trash/abc/restore", 200),
            (M::POST, "/api/v1/backup/upload", 201),
            (M::POST, "/api/v1/setup", 201),
            (M::POST, "/api/v1/housekeeping/clean", 200),
        ];
        for (method, path, status) in yes {
            assert!(
                should_touch(&method, path, StatusCode::from_u16(status).unwrap()),
                "{method} {path}"
            );
        }
        let no = [
            (M::GET, "/api/v1/shares/1/files", 200),
            (M::GET, "/api/v1/search", 200),
            (M::POST, "/api/v1/login", 200),
            (M::POST, "/api/v1/index/rescan", 200),
            (M::PATCH, "/api/v1/uploads/abc", 200),
            (M::POST, "/api/v1/uploads", 201),
            (M::DELETE, "/api/v1/trash/abc", 204),
            (M::DELETE, "/api/v1/trash", 200),
            (M::POST, "/api/v1/shares/1/mkdir", 400),
            (M::POST, "/api/v1/shares/1/mkdir", 409),
            (M::DELETE, "/api/v1/shares/1/files", 500),
        ];
        for (method, path, status) in no {
            assert!(
                !should_touch(&method, path, StatusCode::from_u16(status).unwrap()),
                "{method} {path} {status}"
            );
        }
    }

    fn quiet_state() -> (tempfile::TempDir, AppState) {
        let dir = tempfile::tempdir().unwrap();
        let state = crate::new_state(dir.path().join("data"));
        (dir, state)
    }

    #[test]
    fn index_touch_sets_the_flag() {
        let (_dir, state) = quiet_state();
        assert!(!state.index.touched.load(Ordering::SeqCst));
        state.index_touch();
        assert!(state.index.touched.load(Ordering::SeqCst));
    }

    async fn call(state: &AppState, method: Method, uri: &str) {
        use axum::routing::any;
        use tower::ServiceExt;
        let router = axum::Router::new()
            .route(
                "/api/v1/shares/1/mkdir",
                any(|| async { StatusCode::CREATED }),
            )
            .route(
                "/api/v1/shares/1/rename",
                any(|| async { StatusCode::CONFLICT }),
            )
            .route("/api/v1/shares/1/files", any(|| async { StatusCode::OK }))
            .layer(axum::middleware::from_fn_with_state(
                state.clone(),
                touch_after_change,
            ))
            .with_state(state.clone());
        let request = axum::http::Request::builder()
            .method(method)
            .uri(uri)
            .body(axum::body::Body::empty())
            .unwrap();
        router.oneshot(request).await.unwrap();
    }

    #[tokio::test]
    async fn the_middleware_touches_after_a_successful_change_only() {
        let (_dir, state) = quiet_state();
        call(&state, Method::GET, "/api/v1/shares/1/files").await;
        call(&state, Method::POST, "/api/v1/shares/1/rename").await;
        assert!(
            !state.index.touched.load(Ordering::SeqCst),
            "reads and failed changes do not touch"
        );
        call(&state, Method::POST, "/api/v1/shares/1/mkdir").await;
        assert!(state.index.touched.load(Ordering::SeqCst));
    }

    #[tokio::test(start_paused = true)]
    async fn waits_the_full_interval_without_touches() {
        let (_dir, state) = quiet_state();
        let start = tokio::time::Instant::now();
        wait_for_work(&state, Duration::from_secs(600), Duration::from_secs(2)).await;
        assert_eq!(start.elapsed(), Duration::from_secs(600));
    }

    #[tokio::test(start_paused = true)]
    async fn a_touch_wakes_after_the_debounce() {
        let (_dir, state) = quiet_state();
        let start = tokio::time::Instant::now();
        state.index_touch();
        wait_for_work(&state, Duration::from_secs(600), Duration::from_secs(2)).await;
        assert_eq!(start.elapsed(), Duration::from_secs(2));
    }

    #[tokio::test(start_paused = true)]
    async fn repeated_touches_extend_the_debounce() {
        let (_dir, state) = quiet_state();
        let start = tokio::time::Instant::now();
        state.index_touch();
        let later = state.clone();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_secs(1)).await;
            later.index_touch();
            tokio::time::sleep(Duration::from_secs(1)).await;
            later.index_touch();
        });
        wait_for_work(&state, Duration::from_secs(600), Duration::from_secs(2)).await;
        assert_eq!(start.elapsed(), Duration::from_secs(4));
    }

    #[tokio::test(start_paused = true)]
    async fn firing_clears_the_dirty_flag() {
        let (_dir, state) = quiet_state();
        state.index_touch();
        wait_for_work(&state, Duration::from_secs(600), Duration::from_secs(2)).await;
        assert!(!state.index.touched.load(Ordering::SeqCst));
    }

    // ---- review fixes ----

    #[cfg(unix)]
    fn chmod(path: &Path, mode: u32) {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(path, fs::Permissions::from_mode(mode)).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn unreadable_root_keeps_its_rows() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "alpha").unwrap();
        scan_all(&f.state).unwrap();
        chmod(&f.root, 0o000);
        let result = scan_all(&f.state);
        chmod(&f.root, 0o755);
        result.unwrap();
        assert_eq!(
            paths(&f),
            vec!["a.txt"],
            "a root that cannot be read is not an empty share"
        );
    }

    #[cfg(unix)]
    #[test]
    fn unreadable_subfolder_keeps_its_rows() {
        let f = fixture();
        fs::create_dir(f.root.join("docs")).unwrap();
        fs::write(f.root.join("docs/b.md"), "beta").unwrap();
        fs::write(f.root.join("top.txt"), "top").unwrap();
        scan_all(&f.state).unwrap();
        chmod(&f.root.join("docs"), 0o000);
        fs::remove_file(f.root.join("top.txt")).unwrap();
        let result = scan_all(&f.state);
        chmod(&f.root.join("docs"), 0o755);
        result.unwrap();
        assert_eq!(
            paths(&f),
            vec!["docs", "docs/b.md"],
            "the unreadable folder keeps its contents; the deleted file goes"
        );
    }

    #[test]
    fn scan_handles_more_than_one_batch() {
        let f = fixture();
        for i in 0..1_200 {
            fs::write(f.root.join(format!("f{i:04}.txt")), format!("word{i}")).unwrap();
        }
        let status = scan_all(&f.state).unwrap();
        assert_eq!(status.files, 1_200);
        assert_eq!(found(&f, "word1199"), vec!["f1199.txt"]);
        let (idx, fts) = counts(&f);
        assert_eq!(idx, fts);
    }

    #[test]
    fn large_text_batches_are_all_indexed() {
        let f = fixture();
        let body = "lorem ipsum ".repeat(20_000); // ~240 KB each
        for i in 0..60 {
            fs::write(
                f.root.join(format!("big{i:02}.txt")),
                format!("marker{i:02} {body}"),
            )
            .unwrap();
        }
        scan_all(&f.state).unwrap();
        assert_eq!(found(&f, "marker59"), vec!["big59.txt"]);
        assert_eq!(found(&f, "marker00"), vec!["big00.txt"]);
        assert_eq!(rows(&f).len(), 60);
    }

    #[cfg(unix)]
    #[test]
    fn a_named_pipe_does_not_hang_the_scan() {
        let f = fixture();
        fs::write(f.root.join("real.log"), "real").unwrap();
        let made = std::process::Command::new("mkfifo")
            .arg(f.root.join("pipe.log"))
            .status();
        if !matches!(made, Ok(s) if s.success()) {
            return; // no mkfifo on this machine
        }
        let state = f.state.clone();
        let (tx, rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let _ = tx.send(scan_all(&state).is_ok());
        });
        let finished = rx.recv_timeout(Duration::from_secs(5));
        assert_eq!(finished, Ok(true), "scan must not block on a pipe");
        assert_eq!(paths(&f), vec!["real.log"]);
    }

    #[test]
    fn a_poisoned_scan_lock_does_not_stop_indexing() {
        let f = fixture();
        fs::write(f.root.join("a.txt"), "alpha").unwrap();
        let state = f.state.clone();
        let _ = std::thread::spawn(move || {
            let _held = state.index.scan_lock.lock().unwrap();
            panic!("a scan died");
        })
        .join();
        assert!(f.state.index.scan_lock.is_poisoned());
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["a.txt"]);
    }

    // ---- symlink-swap hardening ----

    #[test]
    fn open_plain_file_accepts_a_regular_file_and_rejects_a_directory() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("a.txt"), "x").unwrap();
        assert!(open_plain_file(&dir.path().join("a.txt")).is_ok());
        assert!(open_plain_file(dir.path()).is_err());
        assert!(open_plain_file(&dir.path().join("missing")).is_err());
    }

    #[cfg(unix)]
    #[test]
    fn open_plain_file_rejects_a_symlink() {
        let dir = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        fs::write(outside.path().join("secret.txt"), "secret").unwrap();
        std::os::unix::fs::symlink(
            outside.path().join("secret.txt"),
            dir.path().join("link.txt"),
        )
        .unwrap();
        assert!(open_plain_file(&dir.path().join("link.txt")).is_err());
    }

    #[cfg(unix)]
    #[test]
    fn read_text_does_not_follow_a_symlink() {
        let dir = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        fs::write(outside.path().join("secret.txt"), "secret").unwrap();
        std::os::unix::fs::symlink(outside.path().join("secret.txt"), dir.path().join("x.txt"))
            .unwrap();
        assert_eq!(read_text(&dir.path().join("x.txt")), None);
        fs::write(dir.path().join("real.txt"), "fine").unwrap();
        assert_eq!(
            read_text(&dir.path().join("real.txt")).as_deref(),
            Some("fine")
        );
    }

    #[cfg(unix)]
    #[test]
    fn is_plain_dir_rejects_a_symlinked_directory() {
        let dir = tempfile::tempdir().unwrap();
        let outside = tempfile::tempdir().unwrap();
        fs::create_dir(dir.path().join("real")).unwrap();
        std::os::unix::fs::symlink(outside.path(), dir.path().join("link")).unwrap();
        assert!(is_plain_dir(&dir.path().join("real")));
        assert!(!is_plain_dir(&dir.path().join("link")));
        assert!(!is_plain_dir(&dir.path().join("missing")));
    }

    #[cfg(unix)]
    #[test]
    fn open_nofollow_refuses_a_symlink_itself() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("real.txt"), "x").unwrap();
        std::os::unix::fs::symlink(dir.path().join("real.txt"), dir.path().join("link.txt"))
            .unwrap();
        assert!(open_nofollow(&dir.path().join("real.txt")).is_ok());
        assert!(
            open_nofollow(&dir.path().join("link.txt")).is_err(),
            "must not follow, even to a file inside the share"
        );
    }

    #[cfg(unix)]
    #[test]
    fn open_nofollow_does_not_block_on_a_pipe() {
        let dir = tempfile::tempdir().unwrap();
        let pipe = dir.path().join("p.log");
        let made = std::process::Command::new("mkfifo").arg(&pipe).status();
        if !matches!(made, Ok(s) if s.success()) {
            return; // no mkfifo here
        }
        let (tx, rx) = std::sync::mpsc::channel();
        let target = pipe.clone();
        std::thread::spawn(move || {
            // The helper itself must return at once; open_plain_file then refuses it as not a file.
            let _ = tx.send(open_nofollow(&target).is_ok());
        });
        assert_eq!(
            rx.recv_timeout(Duration::from_secs(3)),
            Ok(true),
            "opening a pipe must not wait for a writer"
        );
        assert!(open_plain_file(&pipe).is_err());
    }

    #[test]
    fn a_trash_folder_at_any_depth_is_not_indexed() {
        // An outer share that contains another share also contains that share's trash folder.
        let f = fixture();
        fs::create_dir_all(f.root.join("photos/.hearth-trash/abc")).unwrap();
        fs::write(
            f.root.join("photos/.hearth-trash/abc/trashed.txt"),
            "trashed",
        )
        .unwrap();
        fs::write(f.root.join("photos/ok.txt"), "ok").unwrap();
        scan_all(&f.state).unwrap();
        assert_eq!(paths(&f), vec!["photos", "photos/ok.txt"]);
        assert!(found(&f, "trashed").is_empty());
    }
}
