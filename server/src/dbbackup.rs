//! Backing up and restoring Pocket NAS's own database (`hearth.db`).
//!
//! This is about the server's *settings and accounts* (users, shares, tags, share links, activity
//! and so on). It is not the phone photo backup feature (see `backup.rs`), and it does not contain
//! any of the files on the shares.
//!
//! * A snapshot is made with `VACUUM INTO` on a separate connection. SQLite takes a consistent
//!   read of the live (WAL) database, so a half-written page can never end up in the copy, and
//!   the running server is not blocked while it works.
//! * Before a snapshot leaves the live database it is scrubbed: sign-in sessions, the search
//!   index, the duplicate-hash cache and unfinished uploads are emptied (they are rebuilt or
//!   re-created on their own), and so, for a *download*, is the stored assistant API key.
//! * Restore is an offline command: `pocket-nas-server --restore-db <file>`.

use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::task::{Context, Poll};
use std::time::{Duration, Instant};

use axum::body::Body;
use axum::extract::State;
use axum::http::{header, HeaderMap, HeaderValue, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use chrono::{DateTime, NaiveDateTime, SecondsFormat, Utc};
use rusqlite::{Connection, OpenFlags};
use serde::Serialize;
use tokio::io::{AsyncRead, ReadBuf};
use tokio_util::io::ReaderStream;

use crate::error::ApiError;
use crate::{auth, db, sharing, AppState};

/// Folder inside the data directory that holds the automatic backups.
pub const BACKUP_DIR: &str = "backups";
const FILE_PREFIX: &str = "pocket-nas-backup-";
const FILE_SUFFIX: &str = ".db";
const STAMP_FORMAT: &str = "%Y%m%dT%H%M%SZ";
/// Backups kept when `POCKET_NAS_BACKUP_KEEP` is not set.
pub const DEFAULT_KEEP: usize = 7;
const AUTO_INTERVAL_HOURS: i64 = 24;
/// How long the background task waits after start before it looks at the backups folder.
const STARTUP_DELAY: Duration = Duration::from_secs(30);
const CHECK_EVERY: Duration = Duration::from_secs(60 * 60);
/// One download at a time, and at most one every 30 seconds, so the endpoint cannot be used to
/// fill the disk with snapshot copies.
const DOWNLOAD_COOLDOWN: Duration = Duration::from_secs(30);
/// The settings key where the assistant stores its encrypted API key.
const AI_KEY_SETTING: &str = "ai_api_key_enc";

/// Tables whose rows are rebuilt by the server itself, or that only make sense on the machine
/// that wrote them. They are emptied in every snapshot. Tables missing from the database are
/// skipped, so a newer build can add its own here without breaking an older file.
///
/// Anything that holds a credential for *signing in* belongs here too (a snapshot is meant to
/// restore settings and accounts, not live logins).
const SCRUBBED_TABLES: &[&str] = &[
    "sessions",   // sign-in tokens (hashed): restoring must not resurrect logins
    "mcp_tokens", // agent access tokens (hashed): a backup must never carry a working agent login
    "uploads",    // unfinished uploads: their `.partial` files are not in the backup
    "file_fts",   // search index text, rebuilt by the scanner
    "file_index", // search index, rebuilt by the scanner
    "file_hash",  // duplicate finder cache, rebuilt on demand
];

/// Tables that are emptied only in a snapshot that leaves the machine (the download). A share
/// link is a bearer secret: its token in the URL is the whole credential for a download, and
/// the table stores it as is. A backup that stays in the data folder keeps them.
const DOWNLOAD_SCRUBBED_TABLES: &[&str] = &["share_links"];

/// Tables emptied in the private copy installed by a restore, whatever file it came from. A
/// hand-copied live database has not been through [`scrub_snapshot`]. Link tokens are not in
/// this list: restoring a backup made on this machine should keep its share links.
const RESTORE_CLEARED_TABLES: &[&str] = &["sessions", "uploads", "mcp_tokens"];

/// How much to strip from a snapshot.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scrub {
    /// Stays on this machine, next to the key file: keeps the stored assistant key.
    Local,
    /// Leaves the machine: also drops the stored assistant API key and every share link token.
    Download,
}

// ---------------------------------------------------------------- snapshot

/// Writes a consistent, scrubbed copy of the database at `db_path` to `dest`, which must not
/// exist yet. On any failure `dest` is removed again.
pub fn write_snapshot(db_path: &Path, dest: &Path, scrub: Scrub) -> Result<(), String> {
    // Checked here, before anything is created, so the cleanup below only ever removes our own file.
    if fs::symlink_metadata(dest).is_ok() {
        return Err("backup file already exists".into());
    }
    let result = write_snapshot_inner(db_path, dest, scrub);
    if result.is_err() {
        let _ = fs::remove_file(dest);
        remove_sidecars(dest);
    }
    result
}

fn write_snapshot_inner(db_path: &Path, dest: &Path, scrub: Scrub) -> Result<(), String> {
    let dest_str = dest.to_str().ok_or("backup path is not valid UTF-8")?;
    {
        // Plain READ_WRITE (not CREATE): never invent an empty database if the path is wrong.
        let src = Connection::open_with_flags(
            db_path,
            OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
        )
        .map_err(|e| format!("open database: {e}"))?;
        src.busy_timeout(Duration::from_secs(30))
            .map_err(|e| e.to_string())?;
        src.execute("VACUUM INTO ?1", [dest_str])
            .map_err(|e| format!("snapshot: {e}"))?;
    }
    restrict_permissions(dest);

    let snap = Connection::open_with_flags(
        dest,
        OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX,
    )
    .map_err(|e| format!("open snapshot: {e}"))?;
    // One self-contained file, and freed pages are overwritten rather than left behind.
    let _: String = snap
        .query_row("PRAGMA journal_mode = DELETE", [], |r| r.get(0))
        .map_err(|e| e.to_string())?;
    snap.pragma_update(None, "secure_delete", "ON")
        .map_err(|e| e.to_string())?;
    scrub_snapshot(&snap, scrub).map_err(|e| format!("scrub snapshot: {e}"))?;
    // VACUUM rebuilds the file, so nothing deleted above survives in unused pages.
    snap.execute_batch("VACUUM")
        .map_err(|e| format!("compact snapshot: {e}"))?;
    let check: String = snap
        .query_row("PRAGMA quick_check", [], |r| r.get(0))
        .map_err(|e| format!("verify snapshot: {e}"))?;
    if check != "ok" {
        return Err(format!("snapshot failed its integrity check: {check}"));
    }
    drop(snap);
    remove_sidecars(dest);
    Ok(())
}

fn table_exists(conn: &Connection, table: &str) -> rusqlite::Result<bool> {
    let found: i64 = conn.query_row(
        "SELECT count(*) FROM sqlite_master WHERE name = ?1 AND type IN ('table')",
        [table],
        |r| r.get(0),
    )?;
    Ok(found > 0)
}

fn scrub_snapshot(snap: &Connection, scrub: Scrub) -> rusqlite::Result<()> {
    let tx = snap.unchecked_transaction()?;
    let download = if scrub == Scrub::Download {
        DOWNLOAD_SCRUBBED_TABLES
    } else {
        &[]
    };
    for table in SCRUBBED_TABLES.iter().chain(download) {
        if table_exists(&tx, table)? {
            // Names come from the constant lists above, never from a request.
            tx.execute(&format!("DELETE FROM \"{table}\""), [])?;
        }
    }
    if scrub == Scrub::Download && table_exists(&tx, "settings")? {
        tx.execute(
            "UPDATE settings SET value = '' WHERE key = ?1",
            [AI_KEY_SETTING],
        )?;
    }
    tx.commit()
}

fn remove_sidecars(path: &Path) {
    for suffix in ["-wal", "-shm", "-journal"] {
        let mut name = path.as_os_str().to_os_string();
        name.push(suffix);
        let _ = fs::remove_file(PathBuf::from(name));
    }
}

#[cfg(unix)]
fn restrict_permissions(path: &Path) {
    use std::os::unix::fs::PermissionsExt;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o600));
}
#[cfg(not(unix))]
fn restrict_permissions(_path: &Path) {}

#[cfg(unix)]
fn restrict_dir_permissions(path: &Path) {
    use std::os::unix::fs::PermissionsExt;
    let _ = fs::set_permissions(path, fs::Permissions::from_mode(0o700));
}
#[cfg(not(unix))]
fn restrict_dir_permissions(_path: &Path) {}

fn ensure_backup_dir(data_dir: &Path) -> io::Result<PathBuf> {
    let dir = data_dir.join(BACKUP_DIR);
    fs::create_dir_all(&dir)?;
    restrict_dir_permissions(&dir);
    Ok(dir)
}

// ------------------------------------------------------------ automatic backups

/// `POCKET_NAS_BACKUP_KEEP`: how many automatic backups to keep. `0` turns them off.
pub fn keep_from(value: Option<&str>) -> usize {
    match value.map(str::trim).filter(|v| !v.is_empty()) {
        None => DEFAULT_KEEP,
        Some(raw) => raw.parse::<usize>().unwrap_or_else(|_| {
            tracing::warn!(
                value = raw,
                "POCKET_NAS_BACKUP_KEEP is not a whole number; using {DEFAULT_KEEP}"
            );
            DEFAULT_KEEP
        }),
    }
}

pub fn keep_from_env() -> usize {
    keep_from(std::env::var("POCKET_NAS_BACKUP_KEEP").ok().as_deref())
}

pub fn backup_file_name(at: DateTime<Utc>) -> String {
    format!("{FILE_PREFIX}{}{FILE_SUFFIX}", at.format(STAMP_FORMAT))
}

/// The time written into an automatic backup's name, or `None` for any other file.
pub fn parse_backup_time(name: &str) -> Option<DateTime<Utc>> {
    let stamp = name.strip_prefix(FILE_PREFIX)?.strip_suffix(FILE_SUFFIX)?;
    NaiveDateTime::parse_from_str(stamp, STAMP_FORMAT)
        .ok()
        .map(|naive| naive.and_utc())
}

/// Automatic backups in `dir`, newest first. Anything else in the folder is ignored.
pub fn list_backups(dir: &Path) -> Vec<(PathBuf, DateTime<Utc>)> {
    let mut found: Vec<(PathBuf, DateTime<Utc>)> = fs::read_dir(dir)
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| {
            let at = parse_backup_time(entry.file_name().to_str()?)?;
            // A symlink or folder with a matching name is not ours: never count or delete it.
            entry
                .file_type()
                .ok()?
                .is_file()
                .then(|| (entry.path(), at))
        })
        .collect();
    found.sort_by_key(|a| std::cmp::Reverse(a.1));
    found
}

/// True when no backup exists or the newest is at least a day old.
pub fn is_due(last: Option<DateTime<Utc>>, now: DateTime<Utc>) -> bool {
    match last {
        None => true,
        Some(last) => now - last >= chrono::Duration::hours(AUTO_INTERVAL_HOURS),
    }
}

/// Deletes all but the newest `keep` automatic backups. `keep == 0` means "feature off" and
/// removes nothing. Returns how many files were removed.
pub fn rotate(dir: &Path, keep: usize) -> usize {
    if keep == 0 {
        return 0;
    }
    list_backups(dir)
        .into_iter()
        .skip(keep)
        .filter(|(path, _)| fs::remove_file(path).is_ok())
        .count()
}

/// Removes half-written snapshots (`.xxx.tmp`) left behind by a crash.
pub fn clean_stale_temp_files(dir: &Path) {
    for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        if name.starts_with('.')
            && name.ends_with(".tmp")
            && entry.file_type().map(|t| t.is_file()).unwrap_or(false)
        {
            let _ = fs::remove_file(entry.path());
        }
    }
}

/// Writes one automatic backup now and rotates. Atomic: the file appears under its final name
/// only when complete.
pub fn create_local_backup(
    db_path: &Path,
    data_dir: &Path,
    now: DateTime<Utc>,
    keep: usize,
) -> Result<PathBuf, String> {
    let dir = ensure_backup_dir(data_dir).map_err(|e| format!("create backup folder: {e}"))?;
    let final_path = dir.join(backup_file_name(now));
    if final_path.exists() {
        return Ok(final_path);
    }
    let tmp = dir.join(format!(".{}.tmp", backup_file_name(now)));
    let _ = fs::remove_file(&tmp);
    write_snapshot(db_path, &tmp, Scrub::Local)?;
    if let Err(err) = fs::rename(&tmp, &final_path) {
        let _ = fs::remove_file(&tmp);
        return Err(format!("save backup: {err}"));
    }
    rotate(&dir, keep);
    Ok(final_path)
}

/// Makes a backup when one is due (none yet, or the newest is 24 hours old). Returns the new
/// file, or `None` when nothing was needed or the feature is off.
pub fn backup_if_due(
    state: &AppState,
    now: DateTime<Utc>,
    keep: usize,
) -> Option<Result<PathBuf, String>> {
    if keep == 0 {
        return None;
    }
    let _serial = state
        .dbbackup
        .auto_lock
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let dir = state.data_dir.join(BACKUP_DIR);
    let last = list_backups(&dir).first().map(|(_, at)| *at);
    if !is_due(last, now) {
        return None;
    }
    let db_path = crate::database_file(&state.data_dir);
    Some(create_local_backup(&db_path, &state.data_dir, now, keep))
}

/// Daily automatic backups. Needs a Tokio runtime.
pub fn spawn_auto_backup(state: AppState) {
    register_for_shutdown(&state);
    tokio::spawn(async move {
        let dir = state.data_dir.join(BACKUP_DIR);
        clean_stale_temp_files(&dir);
        tokio::time::sleep(STARTUP_DELAY).await;
        loop {
            let worker = state.clone();
            let outcome = tokio::task::spawn_blocking(move || {
                backup_if_due(&worker, Utc::now(), keep_from_env())
            })
            .await;
            match outcome {
                Ok(Some(Ok(path))) => {
                    tracing::info!(file = %path.display(), "automatic database backup written")
                }
                Ok(Some(Err(err))) => {
                    tracing::error!(error = err, "automatic database backup failed")
                }
                _ => {}
            }
            tokio::time::sleep(CHECK_EVERY).await;
        }
    });
}

static SHUTDOWN_STATE: OnceLock<AppState> = OnceLock::new();

fn register_for_shutdown(state: &AppState) {
    let _ = SHUTDOWN_STATE.set(state.clone());
}

/// Call once after the server has stopped serving. Makes a final backup if the newest is older
/// than 24 hours (so a machine that is only on for short sessions still gets one).
pub fn backup_on_shutdown() {
    let Some(state) = SHUTDOWN_STATE.get() else {
        return;
    };
    match backup_if_due(state, Utc::now(), keep_from_env()) {
        Some(Ok(path)) => {
            tracing::info!(file = %path.display(), "database backup written on shutdown")
        }
        Some(Err(err)) => tracing::error!(error = err, "database backup on shutdown failed"),
        None => {}
    }
}

// ------------------------------------------------------------------ runtime

/// Shared state for the backup endpoints.
#[derive(Debug)]
pub struct Runtime {
    downloading: AtomicBool,
    last_download: Mutex<Option<Instant>>,
    auto_lock: Mutex<()>,
}

impl Runtime {
    pub fn new() -> Self {
        Self {
            downloading: AtomicBool::new(false),
            last_download: Mutex::new(None),
            auto_lock: Mutex::new(()),
        }
    }

    /// Claims the single download slot, or says how long to wait.
    fn begin_download(self: &Arc<Self>, now: Instant) -> Result<DownloadSlot, ApiError> {
        if self.downloading.swap(true, Ordering::SeqCst) {
            return Err(ApiError::too_many(5));
        }
        let slot = DownloadSlot {
            runtime: self.clone(),
        };
        let mut last = self.last_download.lock().unwrap_or_else(|p| p.into_inner());
        if let Some(at) = *last {
            let since = now.saturating_duration_since(at);
            if since < DOWNLOAD_COOLDOWN {
                return Err(ApiError::too_many(
                    (DOWNLOAD_COOLDOWN - since).as_secs().max(1),
                ));
            }
        }
        *last = Some(now);
        Ok(slot)
    }
}

impl Default for Runtime {
    fn default() -> Self {
        Self::new()
    }
}

/// Held for as long as a snapshot copy exists on disk.
#[derive(Debug)]
struct DownloadSlot {
    runtime: Arc<Runtime>,
}

impl Drop for DownloadSlot {
    fn drop(&mut self) {
        self.runtime.downloading.store(false, Ordering::SeqCst);
    }
}

/// Streams a temporary file and removes it (and frees the download slot) when the response
/// ends, is cancelled, or fails.
struct TempFileReader {
    file: tokio::fs::File,
    _cleanup: TempCleanup,
}

struct TempCleanup {
    path: PathBuf,
    _slot: DownloadSlot,
}

impl Drop for TempCleanup {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
    }
}

impl AsyncRead for TempFileReader {
    fn poll_read(
        mut self: Pin<&mut Self>,
        cx: &mut Context<'_>,
        buf: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        Pin::new(&mut self.file).poll_read(cx, buf)
    }
}

// ---------------------------------------------------------------- endpoints

/// `GET /api/v1/system/backup` (admin): the database as a downloadable SQLite file.
pub async fn download(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    let actor = auth::require(&state, &headers)?;
    sharing::require_admin(&state, actor.id)?;
    let slot = state.dbbackup.begin_download(Instant::now())?;

    let now = Utc::now();
    let dir = ensure_backup_dir(&state.data_dir)?;
    let temp = dir.join(format!(".download-{}.tmp", auth::random_hex(8)));
    let db_path = crate::database_file(&state.data_dir);
    let cleanup = TempCleanup {
        path: temp.clone(),
        _slot: slot,
    };
    let made = {
        let temp = temp.clone();
        tokio::task::spawn_blocking(move || write_snapshot(&db_path, &temp, Scrub::Download)).await
    };
    match made {
        Ok(Ok(())) => {}
        Ok(Err(err)) => {
            tracing::error!(error = err, "database backup download failed");
            return Err(ApiError::internal());
        }
        Err(_) => return Err(ApiError::internal()),
    }
    let file = tokio::fs::File::open(&temp).await?;
    let length = file.metadata().await?.len();
    let _ = state.with_conn(|conn| {
        db::log_activity(conn, &actor.username, "db_backup_download", "database", "");
        Ok(())
    });

    let filename = format!("pocket-nas-backup-{}.db", now.format("%Y%m%d-%H%M%S"));
    let body = Body::from_stream(ReaderStream::new(TempFileReader {
        file,
        _cleanup: cleanup,
    }));
    let mut response = Response::new(body);
    let h = response.headers_mut();
    h.insert(
        header::CONTENT_TYPE,
        HeaderValue::from_static("application/vnd.sqlite3"),
    );
    h.insert(header::CONTENT_LENGTH, HeaderValue::from(length));
    h.insert(
        header::CONTENT_DISPOSITION,
        HeaderValue::from_str(&format!("attachment; filename=\"{filename}\""))
            .map_err(|_| ApiError::internal())?,
    );
    h.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    h.insert(
        "x-content-type-options",
        HeaderValue::from_static("nosniff"),
    );
    Ok(response)
}

#[derive(Serialize)]
pub struct BackupStatus {
    pub automatic_enabled: bool,
    pub keep: usize,
    pub last_automatic_at: Option<String>,
    pub automatic_count: usize,
    pub directory: String,
}

/// `GET /api/v1/system/backup/status` (admin)
pub async fn status(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Response, ApiError> {
    let actor = auth::require(&state, &headers)?;
    sharing::require_admin(&state, actor.id)?;
    let keep = keep_from_env();
    let dir = state.data_dir.join(BACKUP_DIR);
    let backups = list_backups(&dir);
    let body = BackupStatus {
        automatic_enabled: keep > 0,
        keep,
        last_automatic_at: backups
            .first()
            .map(|(_, at)| at.to_rfc3339_opts(SecondsFormat::Secs, true)),
        automatic_count: backups.len(),
        directory: dir.to_string_lossy().into_owned(),
    };
    Ok((StatusCode::OK, Json(body)).into_response())
}

// ------------------------------------------------------------------ restore

/// Tables a valid Pocket NAS database always has.
const REQUIRED_TABLES: &[&str] = &[
    "users",
    "sessions",
    "shares",
    "settings",
    "uploads",
    "trash_items",
];

#[derive(Debug)]
pub struct Restored {
    /// Where the previous database went, if there was one.
    pub moved_aside: Option<PathBuf>,
    pub installed: PathBuf,
}

/// Checks that `file` looks like a Pocket NAS database this build can use. Opens it read-only.
pub fn validate_backup_file(file: &Path) -> Result<(), String> {
    let mut header = [0u8; 16];
    {
        use std::io::Read;
        let mut f =
            fs::File::open(file).map_err(|e| format!("cannot read {}: {e}", file.display()))?;
        f.read_exact(&mut header)
            .map_err(|_| "this is not a SQLite database file (too short)".to_string())?;
    }
    if &header != b"SQLite format 3\0" {
        return Err("this is not a SQLite database file".into());
    }
    let conn = Connection::open_with_flags(file, OpenFlags::SQLITE_OPEN_READ_ONLY)
        .map_err(|e| format!("cannot open the file: {e}"))?;
    let check: String = conn
        .query_row("PRAGMA integrity_check", [], |r| r.get(0))
        .map_err(|e| format!("the file is damaged: {e}"))?;
    if check != "ok" {
        return Err(format!("the file failed its integrity check ({check})"));
    }
    let version = db::schema_version(&conn).map_err(|e| e.to_string())?;
    let supported = db::latest_schema_version();
    if version > supported {
        return Err(format!(
            "this backup has schema version {version}, but this build only understands up to {supported}. Update Pocket NAS first"
        ));
    }
    for table in REQUIRED_TABLES {
        let found: i64 = conn
            .query_row(
                "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
                [table],
                |r| r.get(0),
            )
            .map_err(|e| e.to_string())?;
        if found == 0 {
            return Err(format!(
                "this does not look like a Pocket NAS backup (no \"{table}\" table)"
            ));
        }
    }
    Ok(())
}

/// Empties the sign-in and agent-token tables in the (private, staged) copy that is about to be installed.
fn clear_logins_in(staged: &Path) -> Result<(), String> {
    let fail = |e: rusqlite::Error| format!("prepare the backup for use: {e}");
    let conn =
        Connection::open_with_flags(staged, OpenFlags::SQLITE_OPEN_READ_WRITE).map_err(fail)?;
    let _: String = conn
        .query_row("PRAGMA journal_mode = DELETE", [], |r| r.get(0))
        .map_err(fail)?;
    conn.pragma_update(None, "secure_delete", "ON")
        .map_err(fail)?;
    let tx = conn.unchecked_transaction().map_err(fail)?;
    for table in RESTORE_CLEARED_TABLES {
        if table_exists(&tx, table).map_err(fail)? {
            tx.execute(&format!("DELETE FROM \"{table}\""), [])
                .map_err(fail)?;
        }
    }
    tx.commit().map_err(fail)?;
    drop(conn);
    remove_sidecars(staged);
    Ok(())
}

/// Errors if another process has the live database open. A running server keeps it open in WAL
/// mode, which an exclusive-locking connection cannot join.
pub fn ensure_database_not_in_use(db_path: &Path) -> Result<(), String> {
    let in_use = "another Pocket NAS (or anything else) has the database open. Stop the server first, then run the restore again";
    let probe = match Connection::open_with_flags(db_path, OpenFlags::SQLITE_OPEN_READ_WRITE) {
        Ok(conn) => conn,
        Err(_) => return Err(in_use.into()),
    };
    probe
        .busy_timeout(Duration::from_millis(0))
        .map_err(|e| e.to_string())?;
    probe
        .query_row("PRAGMA locking_mode = EXCLUSIVE", [], |r| {
            r.get::<_, String>(0)
        })
        .map_err(|_| in_use.to_string())?;
    probe
        .query_row("SELECT count(*) FROM sqlite_master", [], |r| {
            r.get::<_, i64>(0)
        })
        .map_err(|_| in_use.to_string())?;
    // Fold any leftover write-ahead log into the main file, so the file moved aside is complete.
    let _ = probe.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()));
    Ok(())
}

/// Replaces `<data_dir>/hearth.db` with `source`. The server must not be running.
pub fn restore_database(
    data_dir: &Path,
    source: &Path,
    now: DateTime<Utc>,
) -> Result<Restored, String> {
    if !source.is_file() {
        return Err(format!("{} is not a file", source.display()));
    }
    fs::create_dir_all(data_dir).map_err(|e| format!("create data folder: {e}"))?;
    let live = crate::database_file(data_dir);
    let target = data_dir.join("hearth.db");
    if let (Ok(a), Ok(b)) = (fs::canonicalize(source), fs::canonicalize(&live)) {
        if a == b {
            return Err("that is the live database itself. Pick a backup file".into());
        }
    }

    // Work on a private copy on the same disk: the original is never opened for writing, and
    // the final step is a rename.
    let staged = data_dir.join(format!(
        "hearth.db.restore-{}.tmp",
        now.format("%Y%m%dT%H%M%SZ")
    ));
    let _ = fs::remove_file(&staged);
    fs::copy(source, &staged).map_err(|e| format!("copy backup: {e}"))?;
    let outcome = install_staged(data_dir, &live, &target, &staged, now);
    let _ = fs::remove_file(&staged);
    outcome
}

fn install_staged(
    data_dir: &Path,
    live: &Path,
    target: &Path,
    staged: &Path,
    now: DateTime<Utc>,
) -> Result<Restored, String> {
    validate_backup_file(staged)?;
    restrict_permissions(staged);
    // A file the operator copied by hand may still hold live sign-in tokens: never carry those
    // over. Our own snapshots are already empty here.
    clear_logins_in(staged)?;

    let mut moved_aside = None;
    if live.exists() {
        ensure_database_not_in_use(live)?;
        let stamp = now.format("%Y%m%dT%H%M%SZ");
        let aside = data_dir.join(format!(
            "{}.before-restore-{stamp}",
            live.file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("hearth.db")
        ));
        if aside.exists() {
            return Err(format!(
                "{} already exists; wait a second and try again",
                aside.display()
            ));
        }
        fs::rename(live, &aside).map_err(|e| format!("move the current database aside: {e}"))?;
        // Keep any write-ahead files with their database, so the copy aside stays usable.
        for suffix in ["-wal", "-shm"] {
            let mut from = live.as_os_str().to_os_string();
            from.push(suffix);
            let mut to = aside.as_os_str().to_os_string();
            to.push(suffix);
            let _ = fs::rename(PathBuf::from(from), PathBuf::from(to));
        }
        moved_aside = Some(aside);
    }
    if let Err(err) = fs::rename(staged, target) {
        // Put things back the way they were.
        if let Some(aside) = &moved_aside {
            let _ = fs::rename(aside, live);
            for suffix in ["-wal", "-shm"] {
                let mut from = aside.as_os_str().to_os_string();
                from.push(suffix);
                let mut to = live.as_os_str().to_os_string();
                to.push(suffix);
                let _ = fs::rename(PathBuf::from(from), PathBuf::from(to));
            }
        }
        return Err(format!("install the backup: {err}"));
    }
    restrict_permissions(target);
    Ok(Restored {
        moved_aside,
        installed: target.to_path_buf(),
    })
}

/// Like [`restore_database`], but first takes the data folder's single-server lock (the one
/// the server holds while it runs, see `instance.rs`) and keeps it until the restore is done.
/// A server that is running, starting, or itself restoring is refused with a message that says
/// so. This is the check that works even when the database file looks idle; the probe in
/// [`ensure_database_not_in_use`] stays as a second line of defence.
pub fn restore_database_locked(
    data_dir: &Path,
    source: &Path,
    now: DateTime<Utc>,
) -> Result<Restored, String> {
    let _lock = match crate::instance::acquire(data_dir) {
        Ok(lock) => Some(lock),
        Err(crate::instance::LockError::AlreadyRunning { port }) => {
            let at = port
                .map(|p| format!(" (it listens on port {p})"))
                .unwrap_or_default();
            return Err(format!(
                "Pocket NAS is running with this data folder{at}. Quit it first (tray menu or Ctrl-C), then run the restore again"
            ));
        }
        // A folder that cannot be locked (read-only, a share without locks): the database probe
        // below still protects a running server.
        Err(crate::instance::LockError::Io(_)) => None,
    };
    restore_database(data_dir, source, now)
}

/// `pocket-nas-server --restore-db <file>`: restores into the normal data folder and returns the
/// text to show the operator.
pub fn restore_cli(file: &Path) -> Result<String, String> {
    let data_dir = crate::default_data_dir();
    let restored = restore_database_locked(&data_dir, file, Utc::now())?;
    let mut text = format!(
        "Restored the database from {}\n  installed: {}\n",
        file.display(),
        restored.installed.display()
    );
    match &restored.moved_aside {
        Some(aside) => text.push_str(&format!(
            "  the previous database was kept as: {}\n",
            aside.display()
        )),
        None => text.push_str("  there was no previous database\n"),
    }
    text.push_str("Start Pocket NAS again. Everyone will need to sign in again, and the assistant API key (if you use one) must be entered again.\n");
    Ok(text)
}

#[cfg(test)]
#[path = "dbbackup_tests.rs"]
mod tests;
