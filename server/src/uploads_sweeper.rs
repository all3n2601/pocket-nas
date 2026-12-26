//! Cleans up uploads that were started and never finished.
//!
//! An interrupted resumable upload leaves a `<id>.partial` file in `<data dir>/uploads` and a row
//! in the `uploads` table. Without this sweeper both stay forever. It runs at start-up and then
//! every hour and removes:
//!
//! * upload sessions (row and partial file) with no activity for the time-to-live (24 hours, or
//!   `POCKET_NAS_UPLOAD_TTL_HOURS`);
//! * `.partial` files that no row refers to (a crash between creating the file and the row, or a
//!   row that was removed by hand);
//! * rows whose partial file is gone.
//!
//! Safety rules, each covered by a test:
//!
//! * "Activity" is the later of the row's `created_at` and the partial file's modification time.
//!   Every accepted chunk appends to the file, so a resumed upload is always recent.
//! * A request that is working on an upload registers it as active ([`ActiveUpload`]); the sweeper
//!   skips those, and decides and deletes under the same lock a request registers with, so it can
//!   never pull a file out from under a chunk that is being written.
//! * Files are only ever deleted at `<uploads dir>/<32 hex digits>.partial`, a path built here
//!   from the id, never from the stored `temp_path`. Anything that is a symlink or not a regular
//!   file is left alone. Nothing outside the uploads folder is touched.
//! * A file with no row, or a row with no file, is only treated as orphaned once it is an hour old,
//!   because a new upload creates the file just before it inserts the row.

use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::Duration;

use chrono::{DateTime, Utc};
use rusqlite::Connection;

use crate::error::{db_err, ApiError};
use crate::AppState;

pub const DEFAULT_TTL_HOURS: u64 = 24;
const SWEEP_EVERY: Duration = Duration::from_secs(60 * 60);
/// How old an orphan (file without row, or row without file) must be before it is removed.
const ORPHAN_GRACE_SECS: i64 = 60 * 60;
const PARTIAL_SUFFIX: &str = ".partial";

/// Ids of uploads a request is working on right now, with a count per id.
static ACTIVE: Mutex<BTreeMap<String, usize>> = Mutex::new(BTreeMap::new());

fn active() -> std::sync::MutexGuard<'static, BTreeMap<String, usize>> {
    ACTIVE
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Marks an upload as in use until dropped. Hold it for the whole request.
pub(crate) struct ActiveUpload(String);

impl ActiveUpload {
    pub(crate) fn begin(id: &str) -> Self {
        *active().entry(id.to_string()).or_insert(0) += 1;
        Self(id.to_string())
    }
}

impl Drop for ActiveUpload {
    fn drop(&mut self) {
        let mut map = active();
        if let Some(count) = map.get_mut(&self.0) {
            *count -= 1;
            if *count == 0 {
                map.remove(&self.0);
            }
        }
    }
}

/// `POCKET_NAS_UPLOAD_TTL_HOURS`: whole hours, at least 1. Anything else means the default.
pub fn ttl_hours_from(value: Option<&str>) -> u64 {
    match value.map(str::trim).filter(|v| !v.is_empty()) {
        None => DEFAULT_TTL_HOURS,
        Some(raw) => match raw.parse::<u64>() {
            Ok(hours) if hours >= 1 => hours,
            _ => {
                tracing::warn!(value = raw, "POCKET_NAS_UPLOAD_TTL_HOURS must be a whole number of hours, 1 or more; using {DEFAULT_TTL_HOURS}");
                DEFAULT_TTL_HOURS
            }
        },
    }
}

fn ttl_from_env() -> chrono::Duration {
    let hours = ttl_hours_from(std::env::var("POCKET_NAS_UPLOAD_TTL_HOURS").ok().as_deref());
    chrono::Duration::hours(hours.min(24 * 365 * 100) as i64)
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct SweepReport {
    /// Expired sessions removed (row, and its partial file when there was one).
    pub expired: usize,
    /// `.partial` files with no row.
    pub orphan_files: usize,
    /// Rows whose partial file was missing.
    pub orphan_rows: usize,
}

/// `<uploads dir>/<id>.partial` for a well-formed id, else `None`.
fn partial_path(uploads_dir: &Path, id: &str) -> Option<PathBuf> {
    super::parse_upload_id(id)
        .ok()
        .filter(|clean| clean == id)
        .map(|clean| uploads_dir.join(format!("{clean}{PARTIAL_SUFFIX}")))
}

/// Modification time of a regular file, not following symlinks. `None` for anything else.
fn regular_file_mtime(path: &Path) -> Option<Result<DateTime<Utc>, ()>> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_file() => {
            Some(meta.modified().map(DateTime::<Utc>::from).map_err(|_| ()))
        }
        Ok(_) => Some(Err(())),
        Err(_) => None,
    }
}

fn remove_regular_file(path: &Path) -> bool {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_file() => fs::remove_file(path).is_ok(),
        _ => false,
    }
}

fn parse_time(text: &str) -> Option<DateTime<Utc>> {
    DateTime::parse_from_rfc3339(text)
        .ok()
        .map(|t| t.with_timezone(&Utc))
}

/// One pass. `now` and `ttl` are parameters so tests can move the clock.
pub fn sweep(
    conn: &Connection,
    uploads_dir: &Path,
    now: DateTime<Utc>,
    ttl: chrono::Duration,
) -> Result<SweepReport, ApiError> {
    let grace = chrono::Duration::seconds(ORPHAN_GRACE_SECS);
    let mut report = SweepReport::default();

    let rows: Vec<(String, String)> = conn
        .prepare("SELECT id, created_at FROM uploads")
        .map_err(db_err)?
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))
        .map_err(db_err)?
        .collect::<Result<_, _>>()
        .map_err(db_err)?;

    for (id, created_at) in &rows {
        let created = parse_time(created_at);
        let path = partial_path(uploads_dir, id);
        let file_time = path.as_deref().and_then(regular_file_mtime);
        let last_activity = match (created, &file_time) {
            (Some(c), Some(Ok(m))) => Some(c.max(*m)),
            (Some(c), _) => Some(c),
            (None, Some(Ok(m))) => Some(*m),
            (None, _) => None,
        };
        let age = last_activity.map(|t| now - t);
        let file_exists = file_time.is_some();
        let remove = match (file_exists, age) {
            (true, Some(age)) => age >= ttl,
            (true, None) => true,
            // No file: the upload cannot be resumed. Give a new upload a moment first.
            (false, Some(age)) => age >= grace,
            (false, None) => true,
        };
        if !remove {
            continue;
        }
        // Decide and delete while holding the lock requests register under.
        let guard = active();
        if guard.contains_key(id) {
            continue;
        }
        conn.execute("DELETE FROM uploads WHERE id = ?1", [id])
            .map_err(db_err)?;
        if let Some(path) = &path {
            remove_regular_file(path);
        }
        drop(guard);
        if file_exists {
            report.expired += 1;
        } else {
            report.orphan_rows += 1;
        }
    }

    // Partial files that no row refers to.
    let known: HashSet<String> = conn
        .prepare("SELECT id FROM uploads")
        .map_err(db_err)?
        .query_map([], |r| r.get::<_, String>(0))
        .map_err(db_err)?
        .collect::<Result<_, _>>()
        .map_err(db_err)?;
    let Ok(entries) = fs::read_dir(uploads_dir) else {
        return Ok(report);
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        let Some(id) = name.strip_suffix(PARTIAL_SUFFIX) else {
            continue;
        };
        let Some(path) = partial_path(uploads_dir, id) else {
            continue;
        };
        if known.contains(id) {
            continue;
        }
        // `file_type` does not follow symlinks.
        if !entry.file_type().map(|t| t.is_file()).unwrap_or(false) {
            continue;
        }
        let Some(Ok(modified)) = regular_file_mtime(&path) else {
            continue;
        };
        if now - modified < grace {
            continue;
        }
        let guard = active();
        if guard.contains_key(id) {
            continue;
        }
        // A row may have appeared since the list was read: only delete if still unknown.
        let has_row: bool = conn
            .query_row("SELECT count(*) FROM uploads WHERE id = ?1", [id], |r| {
                r.get::<_, i64>(0)
            })
            .map_err(db_err)?
            > 0;
        if !has_row && remove_regular_file(&path) {
            report.orphan_files += 1;
        }
        drop(guard);
    }
    Ok(report)
}

/// Runs [`sweep`] on the real clock and logs what it did.
pub fn sweep_now(state: &AppState) {
    let dir = state.data_dir.join("uploads");
    match state.with_conn(|conn| sweep(conn, &dir, Utc::now(), ttl_from_env())) {
        Ok(report) if report != SweepReport::default() => tracing::info!(
            expired = report.expired,
            orphan_files = report.orphan_files,
            orphan_rows = report.orphan_rows,
            "removed abandoned uploads"
        ),
        Ok(_) => {}
        Err(err) => tracing::error!(error = err.message, "upload sweep failed"),
    }
}

/// Sweeps at start-up and then every hour. Needs a Tokio runtime.
pub fn spawn_sweeper(state: AppState) {
    tokio::spawn(async move {
        loop {
            let worker = state.clone();
            let _ = tokio::task::spawn_blocking(move || sweep_now(&worker)).await;
            tokio::time::sleep(SWEEP_EVERY).await;
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::db;

    struct Fixture {
        _dir: tempfile::TempDir,
        uploads: PathBuf,
        conn: Connection,
    }

    fn fixture() -> Fixture {
        let dir = tempfile::tempdir().unwrap();
        let uploads = dir.path().join("uploads");
        fs::create_dir_all(&uploads).unwrap();
        let conn = db::open(dir.path().join("hearth.db")).unwrap();
        Fixture {
            _dir: dir,
            uploads,
            conn,
        }
    }

    fn id(n: u8) -> String {
        format!("{n:032x}")
    }

    fn add(f: &Fixture, id: &str, created: DateTime<Utc>) -> PathBuf {
        let path = f.uploads.join(format!("{id}.partial"));
        fs::write(&path, b"partial").unwrap();
        add_row(f, id, created, &path);
        path
    }

    fn add_row(f: &Fixture, id: &str, created: DateTime<Utc>, temp: &Path) {
        db::insert_upload(
            &f.conn,
            &db::NewUpload {
                id,
                share_id: 1,
                directory: "",
                filename: "a.bin",
                total_size: 100,
                temp_path: &temp.to_string_lossy(),
                created_at: &created.to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
            },
        )
        .unwrap();
    }

    fn rows(f: &Fixture) -> i64 {
        f.conn
            .query_row("SELECT count(*) FROM uploads", [], |r| r.get(0))
            .unwrap()
    }

    fn ttl() -> chrono::Duration {
        chrono::Duration::hours(24)
    }

    #[test]
    fn expired_session_loses_row_and_file_but_a_fresh_one_stays() {
        let f = fixture();
        let now = Utc::now();
        let old = add(&f, &id(1), now - chrono::Duration::hours(30));
        // The file's own mtime is "now" in real time, so move the clock to test expiry.
        let fresh = add(&f, &id(2), now);
        let report = sweep(
            &f.conn,
            &f.uploads,
            now + chrono::Duration::hours(25),
            ttl(),
        )
        .unwrap();
        assert_eq!(report.expired, 2, "both are older than 24h at that clock");
        assert!(!old.exists() && !fresh.exists());
        assert_eq!(rows(&f), 0);

        let fresh = add(&f, &id(3), now);
        let report = sweep(
            &f.conn,
            &f.uploads,
            now + chrono::Duration::hours(23),
            ttl(),
        )
        .unwrap();
        assert_eq!(report, SweepReport::default());
        assert!(fresh.exists());
        assert_eq!(rows(&f), 1);
    }

    #[test]
    fn recent_chunk_activity_keeps_an_old_session_alive() {
        let f = fixture();
        let now = Utc::now();
        // Created 3 days ago but the file was written just now (a resumed upload).
        let path = add(&f, &id(1), now - chrono::Duration::days(3));
        let report = sweep(&f.conn, &f.uploads, now, ttl()).unwrap();
        assert_eq!(report, SweepReport::default());
        assert!(path.exists());
        assert_eq!(rows(&f), 1);
    }

    #[test]
    fn an_upload_being_written_is_never_swept() {
        let f = fixture();
        let now = Utc::now();
        // An id no other test uses: the active set is process-wide and tests run in parallel.
        let busy_id = format!("{:032x}", 0xfeed_beef_u64);
        let path = add(&f, &busy_id, now - chrono::Duration::days(3));
        let way_later = now + chrono::Duration::days(30);
        {
            let _busy = ActiveUpload::begin(&busy_id);
            let report = sweep(&f.conn, &f.uploads, way_later, ttl()).unwrap();
            assert_eq!(report, SweepReport::default());
            assert!(path.exists());
            assert_eq!(rows(&f), 1);
        }
        let report = sweep(&f.conn, &f.uploads, way_later, ttl()).unwrap();
        assert_eq!(report.expired, 1, "once the request ends it is fair game");
        assert!(!path.exists());
    }

    #[test]
    fn orphan_files_and_rows_are_removed_only_after_the_grace_period() {
        let f = fixture();
        let now = Utc::now();
        let orphan_file = f.uploads.join(format!("{}.partial", id(7)));
        fs::write(&orphan_file, b"x").unwrap();
        // A row whose file is missing.
        add_row(
            &f,
            &id(8),
            now,
            &f.uploads.join(format!("{}.partial", id(8))),
        );

        let report = sweep(
            &f.conn,
            &f.uploads,
            now + chrono::Duration::minutes(5),
            ttl(),
        )
        .unwrap();
        assert_eq!(
            report,
            SweepReport::default(),
            "brand-new orphans may be a request in flight"
        );
        assert!(orphan_file.exists());
        assert_eq!(rows(&f), 1);

        let report = sweep(&f.conn, &f.uploads, now + chrono::Duration::hours(2), ttl()).unwrap();
        assert_eq!(
            report,
            SweepReport {
                expired: 0,
                orphan_files: 1,
                orphan_rows: 1
            }
        );
        assert!(!orphan_file.exists());
        assert_eq!(rows(&f), 0);
    }

    #[test]
    fn only_well_formed_partial_files_are_touched() {
        let f = fixture();
        let later = Utc::now() + chrono::Duration::days(10);
        // Every name uses a different id: on a case-insensitive disk (macOS, Windows) names that
        // differ only in case are the same file, and an id made only of digits has no upper-case
        // form at all. The upper-case id needs letters in it to be a different name on Linux.
        let upper = format!("{:032x}", 0xabc_u64).to_uppercase();
        assert_ne!(upper, upper.to_lowercase());
        let keep = [
            f.uploads.join("notes.txt"),
            f.uploads.join("short.partial"),
            f.uploads.join(format!("{}.PARTIAL", id(1))),
            f.uploads.join(format!("{}.partial.bak", id(3))),
            f.uploads.join(format!("{upper}.partial")),
        ];
        for path in &keep {
            fs::write(path, b"x").unwrap();
        }
        fs::create_dir(f.uploads.join(format!("{}.partial", id(2)))).unwrap();
        sweep(&f.conn, &f.uploads, later, ttl()).unwrap();
        for path in &keep {
            assert!(path.exists(), "{} must survive", path.display());
        }
        assert!(
            f.uploads.join(format!("{}.partial", id(2))).is_dir(),
            "a folder with that name is not ours"
        );
    }

    #[test]
    fn a_stored_temp_path_outside_the_uploads_folder_is_never_deleted() {
        let f = fixture();
        let now = Utc::now();
        let outside = f._dir.path().join("precious.txt");
        fs::write(&outside, b"keep me").unwrap();
        let inside = f.uploads.join(format!("{}.partial", id(1)));
        fs::write(&inside, b"x").unwrap();
        add_row(&f, &id(1), now - chrono::Duration::days(3), &outside);
        let report = sweep(&f.conn, &f.uploads, now + chrono::Duration::days(3), ttl()).unwrap();
        assert_eq!(report.expired, 1);
        assert!(outside.exists(), "temp_path is not trusted for deletes");
        assert!(!inside.exists());
        assert_eq!(rows(&f), 0);
    }

    #[cfg(unix)]
    #[test]
    fn symlinks_are_not_followed() {
        let f = fixture();
        let now = Utc::now();
        let target = f._dir.path().join("target.txt");
        fs::write(&target, b"important").unwrap();
        // An orphan symlink and a session whose partial file is a symlink.
        std::os::unix::fs::symlink(&target, f.uploads.join(format!("{}.partial", id(1)))).unwrap();
        let linked = f.uploads.join(format!("{}.partial", id(2)));
        std::os::unix::fs::symlink(&target, &linked).unwrap();
        add_row(&f, &id(2), now - chrono::Duration::days(3), &linked);

        sweep(&f.conn, &f.uploads, now + chrono::Duration::days(10), ttl()).unwrap();
        assert_eq!(fs::read(&target).unwrap(), b"important");
        assert!(
            fs::symlink_metadata(f.uploads.join(format!("{}.partial", id(1)))).is_ok(),
            "symlinks are left alone"
        );
    }

    #[test]
    fn ttl_setting_parsing() {
        assert_eq!(ttl_hours_from(None), 24);
        assert_eq!(ttl_hours_from(Some("")), 24);
        assert_eq!(ttl_hours_from(Some(" 6 ")), 6);
        assert_eq!(ttl_hours_from(Some("0")), 24);
        assert_eq!(ttl_hours_from(Some("-3")), 24);
        assert_eq!(ttl_hours_from(Some("soon")), 24);
    }

    #[test]
    fn active_registration_is_counted() {
        let a = ActiveUpload::begin("zz-test-id");
        let b = ActiveUpload::begin("zz-test-id");
        drop(a);
        assert!(active().contains_key("zz-test-id"));
        drop(b);
        assert!(!active().contains_key("zz-test-id"));
    }
}
