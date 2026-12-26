//! Duplicate finder: groups byte-identical files using a cached two-stage hash.

use std::collections::{HashMap, HashSet};
use std::io::{self, Read};
use std::path::Path;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;

use axum::extract::State;
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::error::{db_err, ApiError};
use crate::{auth, db, index, AppState};

/// Files smaller than this are never offered as duplicates.
pub const MIN_SIZE: u64 = 1024;
/// How much of the start of a file the first hash stage reads.
const PARTIAL_BYTES: usize = 64 * 1024;
const MAX_GROUPS: usize = 200;

/// Shared progress for the one duplicate scan that may run at a time.
pub struct DupesRuntime {
    pub(crate) running: AtomicBool,
    pub(crate) done: AtomicU64,
    pub(crate) total: AtomicU64,
    pub(crate) scanned_at: Mutex<Option<String>>,
    /// How many hashes were really computed (not served from the cache).
    pub(crate) hashed: AtomicU64,
}

impl DupesRuntime {
    pub fn new() -> Self {
        Self {
            running: AtomicBool::new(false),
            done: AtomicU64::new(0),
            total: AtomicU64::new(0),
            scanned_at: Mutex::new(None),
            hashed: AtomicU64::new(0),
        }
    }
}

/// SHA-256 of the file size (8 bytes, little endian) and the first 64 KiB.
pub fn partial_hash(path: &Path, size: u64) -> io::Result<String> {
    let file = index::open_plain_file(path)?;
    let mut head = Vec::with_capacity(PARTIAL_BYTES);
    file.take(PARTIAL_BYTES as u64).read_to_end(&mut head)?;
    let mut hasher = Sha256::new();
    hasher.update(size.to_le_bytes());
    hasher.update(&head);
    Ok(hex::encode(hasher.finalize()))
}

/// SHA-256 of the whole file, read in 1 MiB chunks.
pub fn full_hash(path: &Path) -> io::Result<String> {
    let mut file = index::open_plain_file(path)?;
    let mut hasher = Sha256::new();
    let mut chunk = vec![0u8; 1024 * 1024];
    loop {
        let n = file.read(&mut chunk)?;
        if n == 0 {
            break;
        }
        hasher.update(&chunk[..n]);
    }
    Ok(hex::encode(hasher.finalize()))
}

/// Identifies the physical file behind `root/path`, so one file seen through two shares (or two
/// hard links to it) is recognised as one. Falls back to a per-share identity when the file
/// cannot be inspected.
fn file_identity(root: &str, path: &str, share_id: i64) -> String {
    let full = Path::new(root).join(path);
    #[cfg(unix)]
    if let Ok(meta) = std::fs::symlink_metadata(&full) {
        use std::os::unix::fs::MetadataExt;
        return format!("{}:{}", meta.dev(), meta.ino());
    }
    #[cfg(not(unix))]
    if let Ok(canonical) = dunce::canonicalize(&full) {
        return canonical.to_string_lossy().to_lowercase();
    }
    format!("share{share_id}:{path}")
}

/// Clears the "running" flag when a scan ends, however it ends.
struct RunningGuard<'a>(&'a AtomicBool);

impl Drop for RunningGuard<'_> {
    fn drop(&mut self) {
        self.0.store(false, Ordering::SeqCst);
    }
}

/// Starts a scan unless one is already running; true when this call started it.
pub fn start(state: &AppState) -> bool {
    if state
        .dupes
        .running
        .compare_exchange(false, true, Ordering::SeqCst, Ordering::SeqCst)
        .is_err()
    {
        return false;
    }
    let worker = state.clone();
    tokio::task::spawn_blocking(move || {
        let _flag = RunningGuard(&worker.dupes.running);
        if let Err(err) = run_scan(&worker) {
            tracing::error!(error = err.message, "duplicate scan failed");
        }
    });
    true
}

struct Candidate {
    share_id: i64,
    path: String,
    size: u64,
    modified_at: String,
    root: String,
}

impl Candidate {
    fn key(&self) -> (i64, String) {
        (self.share_id, self.path.clone())
    }
    fn on_disk(&self) -> std::path::PathBuf {
        Path::new(&self.root).join(&self.path)
    }
}

/// The scan itself: refresh the index, hash candidates in two stages, cache the results.
pub fn run_scan(state: &AppState) -> Result<(), ApiError> {
    let d = &state.dupes;
    d.done.store(0, Ordering::SeqCst);
    d.total.store(0, Ordering::SeqCst);
    index::scan_all(state)?;

    let (candidates, cache) = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT i.share_id, i.path, i.size, i.modified_at, s.path
                 FROM file_index i JOIN shares s ON s.id = i.share_id
                 WHERE i.is_dir = 0 AND i.size >= ?1
                   AND i.size IN (SELECT size FROM file_index WHERE is_dir = 0 AND size >= ?1 GROUP BY size HAVING count(*) > 1)
                 ORDER BY i.size, i.share_id, i.path",
            )
            .map_err(db_err)?;
        let candidates = stmt
            .query_map([MIN_SIZE as i64], |r| {
                Ok(Candidate { share_id: r.get(0)?, path: r.get(1)?, size: r.get::<_, i64>(2)? as u64, modified_at: r.get(3)?, root: r.get(4)? })
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        let mut stmt = conn
            .prepare("SELECT share_id, path, size, modified_at, partial, full FROM file_hash")
            .map_err(db_err)?;
        let cache = stmt
            .query_map([], |r| {
                Ok(db::HashRow {
                    share_id: r.get(0)?,
                    path: r.get(1)?,
                    size: r.get::<_, i64>(2)? as u64,
                    modified_at: r.get(3)?,
                    partial: r.get(4)?,
                    full: r.get(5)?,
                })
            })
            .map_err(db_err)?
            .map(|row| row.map(|row| ((row.share_id, row.path.clone()), row)))
            .collect::<Result<HashMap<_, _>, _>>()
            .map_err(db_err)?;
        Ok((candidates, cache))
    })?;
    d.total.store(candidates.len() as u64, Ordering::SeqCst);

    // A cached row only counts while the file still has the size and time it was hashed at.
    let valid = |c: &Candidate| {
        cache
            .get(&c.key())
            .filter(|row| row.size == c.size && row.modified_at == c.modified_at)
    };

    let mut pending: Vec<db::HashRow> = Vec::new();
    let flush = |pending: &mut Vec<db::HashRow>| -> Result<(), ApiError> {
        if !pending.is_empty() {
            state.with_conn(|conn| db::hash_upsert(conn, pending))?;
            pending.clear();
        }
        Ok(())
    };

    // Stage 1: a cheap hash of the start of every file that shares its size with another.
    let mut partials: Vec<Option<String>> = Vec::with_capacity(candidates.len());
    for c in &candidates {
        let known = valid(c).and_then(|row| row.partial.clone());
        let hash = match known {
            Some(hash) => Some(hash),
            None => match partial_hash(&c.on_disk(), c.size) {
                Ok(hash) => {
                    d.hashed.fetch_add(1, Ordering::SeqCst);
                    pending.push(db::HashRow {
                        share_id: c.share_id,
                        path: c.path.clone(),
                        size: c.size,
                        modified_at: c.modified_at.clone(),
                        partial: Some(hash.clone()),
                        full: None,
                    });
                    Some(hash)
                }
                Err(_) => None, // unreadable or gone: leave it out
            },
        };
        partials.push(hash);
        d.done.fetch_add(1, Ordering::SeqCst);
        if pending.len() >= 100 {
            flush(&mut pending)?;
        }
    }
    flush(&mut pending)?;

    // Stage 2: the whole file, only where size and start already match.
    let mut by_start: HashMap<(u64, &str), Vec<usize>> = HashMap::new();
    for (i, c) in candidates.iter().enumerate() {
        if let Some(hash) = &partials[i] {
            by_start.entry((c.size, hash.as_str())).or_default().push(i);
        }
    }
    let needs_full: Vec<usize> = by_start
        .values()
        .filter(|members| members.len() > 1)
        .flatten()
        .copied()
        .filter(|&i| {
            valid(&candidates[i])
                .and_then(|row| row.full.as_ref())
                .is_none()
        })
        .collect();
    d.total.fetch_add(needs_full.len() as u64, Ordering::SeqCst);
    for i in needs_full {
        let c = &candidates[i];
        if let Ok(full) = full_hash(&c.on_disk()) {
            d.hashed.fetch_add(1, Ordering::SeqCst);
            pending.push(db::HashRow {
                share_id: c.share_id,
                path: c.path.clone(),
                size: c.size,
                modified_at: c.modified_at.clone(),
                partial: partials[i].clone(),
                full: Some(full),
            });
        }
        d.done.fetch_add(1, Ordering::SeqCst);
        if pending.len() >= 100 {
            flush(&mut pending)?;
        }
    }
    flush(&mut pending)?;

    // Forget files that are gone or no longer share their size with another.
    let current: HashSet<(i64, String)> = candidates.iter().map(Candidate::key).collect();
    let stale: Vec<(i64, String)> = cache
        .keys()
        .filter(|key| !current.contains(*key))
        .cloned()
        .collect();
    for chunk in stale.chunks(500) {
        state.with_conn(|conn| db::hash_delete(conn, chunk))?;
    }

    if let Ok(mut at) = d.scanned_at.lock() {
        *at = Some(db::now_rfc3339());
    }
    Ok(())
}

pub async fn start_scan(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    auth::require(&state, &headers)?;
    start(&state);
    Ok((StatusCode::ACCEPTED, Json(json!({ "scanning": true }))))
}

pub async fn report(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    // Sampled before the groups are read: a scan that ends while we read must not look finished.
    let running_before = state.dupes.running.load(Ordering::SeqCst);
    Ok(Json(build_report(&state, running_before)?))
}

fn build_report(state: &AppState, running_before: bool) -> Result<Value, ApiError> {
    let rows = state.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT h.size, h.full, i.share_id, s.name, i.path, i.name, i.modified_at, s.path
                 FROM file_hash h
                 JOIN file_index i ON i.share_id = h.share_id AND i.path = h.path AND i.size = h.size AND i.modified_at = h.modified_at
                 JOIN shares s ON s.id = i.share_id
                 WHERE h.full IS NOT NULL
                 ORDER BY h.size, h.full, i.modified_at DESC, i.path",
            )
            .map_err(db_err)?;
        let rows = stmt
            .query_map([], |r| {
                let share_id = r.get::<_, i64>(2)?;
                let path = r.get::<_, String>(4)?;
                let root = r.get::<_, String>(7)?;
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    (
                        json!({
                            "share_id": share_id,
                            "share_name": r.get::<_, String>(3)?,
                            "path": path,
                            "name": r.get::<_, String>(5)?,
                            "modified_at": r.get::<_, String>(6)?,
                        }),
                        file_identity(&root, &path, share_id),
                    ),
                ))
            })
            .map_err(db_err)?
            .collect::<Result<Vec<_>, _>>()
            .map_err(db_err)?;
        Ok(rows)
    })?;

    // Rows arrive grouped by (size, full hash), newest first within a group.
    let mut groups: Vec<(i64, Vec<Value>)> = Vec::new();
    let mut seen: HashSet<String> = HashSet::new();
    let mut last: Option<(i64, String)> = None;
    for (size, full, (file, identity)) in rows {
        let same_group = last.as_ref().is_some_and(|(s, f)| *s == size && *f == full);
        if !same_group {
            seen.clear();
            groups.push((size, Vec::new()));
            last = Some((size, full));
        }
        // Two shares that overlap list one physical file twice, and hard links are one file
        // with two names: neither wastes any space, so each real file counts once.
        if seen.insert(identity) {
            groups.last_mut().expect("a group was started").1.push(file);
        }
    }
    groups.retain(|(_, files)| files.len() > 1);
    let wasted = |(size, files): &(i64, Vec<Value>)| size * (files.len() as i64 - 1);
    groups.sort_by_key(|group| std::cmp::Reverse(wasted(group)));
    let wasted_total: i64 = groups.iter().map(wasted).sum();
    let groups: Vec<Value> = groups
        .into_iter()
        .take(MAX_GROUPS)
        .map(|group| {
            let w = wasted(&group);
            json!({ "size": group.0, "wasted": w, "files": group.1 })
        })
        .collect();

    let d = &state.dupes;
    let scanned_at = d
        .scanned_at
        .lock()
        .map_err(|_| ApiError::internal())?
        .clone();
    Ok(json!({
        "scanning": running_before || d.running.load(Ordering::SeqCst),
        "done": d.done.load(Ordering::SeqCst),
        "total": d.total.load(Ordering::SeqCst),
        "scanned_at": scanned_at,
        "wasted_bytes": wasted_total,
        "groups": groups,
    }))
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

    fn bytes(len: usize, seed: u8) -> Vec<u8> {
        (0..len)
            .map(|i| ((i as u32 * 31 + seed as u32) % 251) as u8)
            .collect()
    }

    fn hex_sha(data: &[u8]) -> String {
        hex::encode(Sha256::digest(data))
    }

    /// The groups a scan found, as sorted lists of paths.
    fn groups(f: &Fixture) -> Vec<Vec<String>> {
        tokio_free_report(&f.state)
    }

    fn tokio_free_report(state: &AppState) -> Vec<Vec<String>> {
        let rows: Vec<(i64, String, String)> = state
            .with_conn(|c| {
                let mut stmt = c
                    .prepare(
                        "SELECT h.size, h.full, i.path FROM file_hash h
                         JOIN file_index i ON i.share_id = h.share_id AND i.path = h.path AND i.size = h.size AND i.modified_at = h.modified_at
                         WHERE h.full IS NOT NULL ORDER BY h.size, h.full, i.path",
                    )
                    .unwrap();
                Ok(stmt.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?))).unwrap().map(|r| r.unwrap()).collect())
            })
            .unwrap();
        let mut out: Vec<Vec<String>> = Vec::new();
        let mut last: Option<(i64, String)> = None;
        for (size, full, path) in rows {
            if last.as_ref() == Some(&(size, full.clone())) {
                out.last_mut().unwrap().push(path);
            } else {
                out.push(vec![path]);
                last = Some((size, full));
            }
        }
        out.into_iter().filter(|g| g.len() > 1).collect()
    }

    #[test]
    fn partial_hash_depends_on_size_and_first_64k() {
        let dir = tempfile::tempdir().unwrap();
        fs::write(dir.path().join("a"), bytes(2000, 1)).unwrap();
        fs::write(dir.path().join("b"), bytes(2000, 1)).unwrap();
        fs::write(dir.path().join("c"), bytes(2000, 2)).unwrap();
        let a = partial_hash(&dir.path().join("a"), 2000).unwrap();
        assert_eq!(a, partial_hash(&dir.path().join("b"), 2000).unwrap());
        assert_ne!(a, partial_hash(&dir.path().join("c"), 2000).unwrap());
        assert_ne!(
            a,
            partial_hash(&dir.path().join("a"), 2001).unwrap(),
            "the size is part of the hash"
        );
    }

    #[test]
    fn full_hash_sees_the_tail() {
        let dir = tempfile::tempdir().unwrap();
        let mut one = bytes(100 * 1024, 7);
        let mut two = one.clone();
        two[70_000] ^= 0xff;
        fs::write(dir.path().join("one"), &one).unwrap();
        fs::write(dir.path().join("two"), &two).unwrap();
        assert_eq!(
            partial_hash(&dir.path().join("one"), one.len() as u64).unwrap(),
            partial_hash(&dir.path().join("two"), two.len() as u64).unwrap()
        );
        assert_ne!(
            full_hash(&dir.path().join("one")).unwrap(),
            full_hash(&dir.path().join("two")).unwrap()
        );
        one[0] = 0;
    }

    #[test]
    fn hashes_read_large_files_in_chunks() {
        let dir = tempfile::tempdir().unwrap();
        let data = bytes(3 * 1024 * 1024 + 17, 3);
        fs::write(dir.path().join("big"), &data).unwrap();
        assert_eq!(full_hash(&dir.path().join("big")).unwrap(), hex_sha(&data));
    }

    #[test]
    fn identical_files_form_a_group_and_small_ones_are_ignored() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(2048, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(2048, 1)).unwrap();
        fs::write(f.root.join("small1.bin"), bytes(1023, 1)).unwrap();
        fs::write(f.root.join("small2.bin"), bytes(1023, 1)).unwrap();
        fs::write(f.root.join("empty1"), b"").unwrap();
        fs::write(f.root.join("empty2"), b"").unwrap();
        run_scan(&f.state).unwrap();
        assert_eq!(
            groups(&f),
            vec![vec!["a.bin".to_string(), "b.bin".to_string()]]
        );
    }

    #[test]
    fn same_size_different_content_is_not_a_duplicate() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(4096, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(4096, 2)).unwrap();
        run_scan(&f.state).unwrap();
        assert!(groups(&f).is_empty());
    }

    #[test]
    fn same_prefix_different_tail_is_not_a_duplicate() {
        let f = fixture();
        let one = bytes(100 * 1024, 5);
        let mut two = one.clone();
        two[70_000] ^= 0xff;
        fs::write(f.root.join("one.bin"), &one).unwrap();
        fs::write(f.root.join("two.bin"), &two).unwrap();
        run_scan(&f.state).unwrap();
        assert!(groups(&f).is_empty());
    }

    #[test]
    fn unique_sizes_are_never_hashed() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(2000, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(3000, 1)).unwrap();
        run_scan(&f.state).unwrap();
        assert_eq!(f.state.dupes.hashed.load(Ordering::SeqCst), 0);
    }

    #[test]
    fn cache_is_reused_on_the_next_scan() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(2048, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(2048, 1)).unwrap();
        run_scan(&f.state).unwrap();
        let first = f.state.dupes.hashed.load(Ordering::SeqCst);
        assert_eq!(first, 4, "two partial hashes and two full hashes");
        run_scan(&f.state).unwrap();
        assert_eq!(
            f.state.dupes.hashed.load(Ordering::SeqCst),
            first,
            "nothing re-read"
        );
        assert_eq!(groups(&f).len(), 1);
    }

    #[test]
    fn changed_file_is_rehashed() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(2048, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(2048, 1)).unwrap();
        run_scan(&f.state).unwrap();
        assert_eq!(groups(&f).len(), 1);
        // Same size, different content, and a new modified time.
        fs::write(f.root.join("b.bin"), bytes(2048, 9)).unwrap();
        let file = fs::OpenOptions::new()
            .write(true)
            .open(f.root.join("b.bin"))
            .unwrap();
        file.set_modified(std::time::SystemTime::now() + std::time::Duration::from_secs(120))
            .unwrap();
        drop(file);
        run_scan(&f.state).unwrap();
        assert!(
            groups(&f).is_empty(),
            "the old match must not survive an edit"
        );
    }

    #[test]
    fn rows_of_vanished_files_are_dropped() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(2048, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(2048, 1)).unwrap();
        run_scan(&f.state).unwrap();
        fs::remove_file(f.root.join("b.bin")).unwrap();
        run_scan(&f.state).unwrap();
        let rows: i64 = f
            .state
            .with_conn(|c| {
                Ok(
                    c.query_row("SELECT count(*) FROM file_hash", [], |r| r.get(0))
                        .unwrap(),
                )
            })
            .unwrap();
        assert_eq!(
            rows, 0,
            "the survivor has a unique size now, and the gone file's row is deleted"
        );
        assert!(groups(&f).is_empty());
    }

    #[test]
    fn only_one_scan_runs_at_a_time() {
        let f = fixture();
        f.state.dupes.running.store(true, Ordering::SeqCst);
        assert!(!start(&f.state), "already running");
        f.state.dupes.running.store(false, Ordering::SeqCst);
    }

    #[test]
    fn scan_finishes_with_progress_complete() {
        let f = fixture();
        fs::write(f.root.join("a.bin"), bytes(2048, 1)).unwrap();
        fs::write(f.root.join("b.bin"), bytes(2048, 1)).unwrap();
        run_scan(&f.state).unwrap();
        let d = &f.state.dupes;
        assert_eq!(
            d.done.load(Ordering::SeqCst),
            d.total.load(Ordering::SeqCst)
        );
        assert!(d.total.load(Ordering::SeqCst) > 0);
        assert!(d.scanned_at.lock().unwrap().is_some());
        let _ = index::status(&f.state).unwrap();
    }

    #[test]
    fn a_scan_that_was_running_when_the_report_began_still_counts_as_scanning() {
        let f = fixture();
        assert!(!f.state.dupes.running.load(Ordering::SeqCst));
        let report = build_report(&f.state, true).unwrap();
        assert_eq!(
            report["scanning"], true,
            "the flag was set before the groups were read"
        );
        let idle = build_report(&f.state, false).unwrap();
        assert_eq!(idle["scanning"], false);
    }
}
