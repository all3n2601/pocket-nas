use super::*;
use chrono::TimeZone;
use std::fs;

fn at(y: i32, m: u32, d: u32, h: u32) -> DateTime<Utc> {
    Utc.with_ymd_and_hms(y, m, d, h, 0, 0).unwrap()
}

struct Fixture {
    dir: tempfile::TempDir,
    db_path: PathBuf,
    conn: Connection,
}

impl Fixture {
    fn data(&self) -> &Path {
        self.dir.path()
    }
}

/// A live database as the server keeps it (WAL mode), with a user, a login session, a stored
/// assistant key, an index row and an unfinished upload.
fn fixture() -> Fixture {
    let dir = tempfile::tempdir().unwrap();
    let db_path = dir.path().join("hearth.db");
    let conn = db::open_checked(&db_path).unwrap();
    db::insert_user(
        &conn,
        "ada",
        "$argon2id$secret-hash",
        "2026-01-01T00:00:00Z",
    )
    .unwrap();
    conn.execute(
        "INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES ('SESSION-TOKEN-HASH', 1, '2026-01-01T00:00:00Z', '2099-01-01T00:00:00Z')",
        [],
    )
    .unwrap();
    db::set_setting(&conn, AI_KEY_SETTING, "ENCRYPTED-ASSISTANT-KEY-BLOB").unwrap();
    db::set_setting(&conn, "ai_provider", "openai").unwrap();
    conn.execute(
        "INSERT INTO file_index (share_id, path, name, parent, is_dir, size, modified_at, kind) VALUES (1, 'secret-name.txt', 'secret-name.txt', '', 0, 1, '2026-01-01T00:00:00Z', 'doc')",
        [],
    )
    .unwrap();
    conn.execute("INSERT INTO file_fts (rowid, name, body) VALUES (1, 'secret-name.txt', 'CONTENT-OF-A-PRIVATE-FILE')", []).unwrap();
    db::insert_upload(
        &conn,
        &db::NewUpload {
            id: &"a".repeat(32),
            share_id: 1,
            directory: "",
            filename: "x.bin",
            total_size: 10,
            temp_path: "/tmp/x",
            created_at: "2026-01-01T00:00:00Z",
        },
    )
    .unwrap();
    Fixture { dir, db_path, conn }
}

fn count(conn: &Connection, table: &str) -> i64 {
    conn.query_row(&format!("SELECT count(*) FROM {table}"), [], |r| r.get(0))
        .unwrap()
}

fn setting(conn: &Connection, key: &str) -> Option<String> {
    use rusqlite::OptionalExtension;
    conn.query_row("SELECT value FROM settings WHERE key = ?1", [key], |r| {
        r.get(0)
    })
    .optional()
    .unwrap()
}

fn contains(haystack: &[u8], needle: &str) -> bool {
    haystack
        .windows(needle.len())
        .any(|w| w == needle.as_bytes())
}

// ---------------------------------------------------------------- snapshots

#[test]
fn download_snapshot_is_a_valid_database_without_sessions_index_or_assistant_key() {
    let f = fixture();
    let out = f.data().join("snap.db");
    write_snapshot(&f.db_path, &out, Scrub::Download).unwrap();

    let snap = Connection::open_with_flags(&out, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    let check: String = snap
        .query_row("PRAGMA integrity_check", [], |r| r.get(0))
        .unwrap();
    assert_eq!(check, "ok");
    assert_eq!(
        db::schema_version(&snap).unwrap(),
        db::latest_schema_version()
    );
    assert_eq!(count(&snap, "users"), 1);
    let hash: String = snap
        .query_row("SELECT password_hash FROM users", [], |r| r.get(0))
        .unwrap();
    assert_eq!(
        hash, "$argon2id$secret-hash",
        "accounts are what a backup is for"
    );
    assert_eq!(setting(&snap, "ai_provider").as_deref(), Some("openai"));
    assert_eq!(
        setting(&snap, AI_KEY_SETTING).as_deref(),
        Some(""),
        "the stored assistant key is dropped from a download"
    );
    for table in ["sessions", "uploads", "file_index", "file_fts", "file_hash"] {
        assert_eq!(count(&snap, table), 0, "{table}");
    }
    drop(snap);

    // Not just deleted: no trace is left in unused pages of the file.
    let bytes = fs::read(&out).unwrap();
    for secret in [
        "ENCRYPTED-ASSISTANT-KEY-BLOB",
        "SESSION-TOKEN-HASH",
        "CONTENT-OF-A-PRIVATE-FILE",
        "secret-name.txt",
    ] {
        assert!(
            !contains(&bytes, secret),
            "{secret} leaked into the snapshot file"
        );
    }
    // One self-contained file.
    for suffix in ["-wal", "-shm", "-journal"] {
        assert!(
            !f.data().join(format!("snap.db{suffix}")).exists(),
            "{suffix} left behind"
        );
    }
}

#[test]
fn local_snapshot_keeps_the_assistant_key_but_not_sessions() {
    let f = fixture();
    let out = f.data().join("local.db");
    write_snapshot(&f.db_path, &out, Scrub::Local).unwrap();
    let snap = Connection::open_with_flags(&out, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    assert_eq!(
        setting(&snap, AI_KEY_SETTING).as_deref(),
        Some("ENCRYPTED-ASSISTANT-KEY-BLOB")
    );
    assert_eq!(count(&snap, "sessions"), 0);
    assert_eq!(count(&snap, "users"), 1);
}

#[test]
fn snapshot_leaves_the_live_database_alone() {
    let f = fixture();
    write_snapshot(&f.db_path, &f.data().join("snap.db"), Scrub::Download).unwrap();
    assert_eq!(count(&f.conn, "sessions"), 1);
    assert_eq!(
        setting(&f.conn, AI_KEY_SETTING).as_deref(),
        Some("ENCRYPTED-ASSISTANT-KEY-BLOB")
    );
    assert_eq!(count(&f.conn, "file_index"), 1);
}

#[test]
fn snapshot_includes_writes_that_are_still_only_in_the_wal() {
    let f = fixture();
    // The fixture's writes sit in hearth.db-wal; copying hearth.db alone would miss them.
    assert!(f.data().join("hearth.db-wal").exists());
    let out = f.data().join("snap.db");
    write_snapshot(&f.db_path, &out, Scrub::Download).unwrap();
    let snap = Connection::open_with_flags(&out, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    assert_eq!(count(&snap, "users"), 1);
}

#[test]
fn snapshot_refuses_to_overwrite_and_cleans_up_after_a_failure() {
    let f = fixture();
    let out = f.data().join("snap.db");
    fs::write(&out, b"already here").unwrap();
    assert!(write_snapshot(&f.db_path, &out, Scrub::Download).is_err());
    assert_eq!(
        fs::read(&out).unwrap(),
        b"already here",
        "an existing file is not clobbered"
    );

    let missing = f.data().join("nope.db");
    let out2 = f.data().join("snap2.db");
    assert!(write_snapshot(&missing, &out2, Scrub::Download).is_err());
    assert!(!out2.exists());
    assert!(
        !missing.exists(),
        "a wrong path must not create an empty database"
    );
}

#[cfg(unix)]
#[test]
fn snapshot_files_are_private() {
    use std::os::unix::fs::PermissionsExt;
    let f = fixture();
    let out = f.data().join("snap.db");
    write_snapshot(&f.db_path, &out, Scrub::Local).unwrap();
    assert_eq!(
        fs::metadata(&out).unwrap().permissions().mode() & 0o777,
        0o600
    );
}

// ------------------------------------------------------ automatic backups

#[test]
fn keep_setting_parsing() {
    assert_eq!(keep_from(None), 7);
    assert_eq!(keep_from(Some("")), 7);
    assert_eq!(keep_from(Some("3")), 3);
    assert_eq!(keep_from(Some(" 14 ")), 14);
    assert_eq!(keep_from(Some("0")), 0);
    assert_eq!(keep_from(Some("many")), 7);
    assert_eq!(keep_from(Some("-1")), 7);
}

#[test]
fn backup_names_round_trip_and_foreign_names_are_rejected() {
    let when = at(2026, 12, 26, 3);
    let name = backup_file_name(when);
    assert_eq!(name, "pocket-nas-backup-20261226T030000Z.db");
    assert_eq!(parse_backup_time(&name), Some(when));
    for other in [
        "hearth.db",
        "pocket-nas-backup-.db",
        "pocket-nas-backup-garbage.db",
        "pocket-nas-backup-20261226T030000Z.db.tmp",
        ".pocket-nas-backup-20261226T030000Z.db.tmp",
    ] {
        assert_eq!(parse_backup_time(other), None, "{other}");
    }
}

#[test]
fn a_backup_is_due_when_none_exists_or_the_newest_is_a_day_old() {
    let now = at(2026, 12, 26, 12);
    assert!(is_due(None, now));
    assert!(!is_due(Some(now - chrono::Duration::hours(23)), now));
    assert!(is_due(Some(now - chrono::Duration::hours(24)), now));
    assert!(is_due(Some(now - chrono::Duration::days(9)), now));
}

#[test]
fn rotation_keeps_the_newest_n_and_ignores_other_files() {
    let dir = tempfile::tempdir().unwrap();
    for day in 1..=10 {
        fs::write(
            dir.path().join(backup_file_name(at(2026, 12, day, 3))),
            b"x",
        )
        .unwrap();
    }
    fs::write(dir.path().join("notes.txt"), b"mine").unwrap();
    fs::write(dir.path().join("pocket-nas-backup-old.db"), b"mine too").unwrap();

    assert_eq!(rotate(dir.path(), 0), 0, "0 means off: nothing is deleted");
    assert_eq!(list_backups(dir.path()).len(), 10);

    assert_eq!(rotate(dir.path(), 7), 3);
    let left = list_backups(dir.path());
    assert_eq!(left.len(), 7);
    assert_eq!(left.first().unwrap().1, at(2026, 12, 10, 3));
    assert_eq!(left.last().unwrap().1, at(2026, 12, 4, 3));
    assert!(dir.path().join("notes.txt").exists());
    assert!(dir.path().join("pocket-nas-backup-old.db").exists());

    assert_eq!(rotate(dir.path(), 7), 0);
    assert_eq!(rotate(dir.path(), 1), 6);
    assert_eq!(list_backups(dir.path()).len(), 1);
}

#[cfg(unix)]
#[test]
fn rotation_never_deletes_through_a_symlink_or_a_folder() {
    let dir = tempfile::tempdir().unwrap();
    let target = dir.path().join("target.txt");
    fs::write(&target, b"keep").unwrap();
    std::os::unix::fs::symlink(
        &target,
        dir.path().join(backup_file_name(at(2020, 1, 1, 0))),
    )
    .unwrap();
    fs::create_dir(dir.path().join(backup_file_name(at(2020, 1, 2, 0)))).unwrap();
    fs::write(dir.path().join(backup_file_name(at(2026, 1, 1, 0))), b"x").unwrap();
    assert_eq!(rotate(dir.path(), 1), 0);
    assert!(target.exists());
    assert!(dir
        .path()
        .join(backup_file_name(at(2020, 1, 2, 0)))
        .is_dir());
}

#[test]
fn local_backups_are_written_on_a_schedule_and_rotated() {
    let f = fixture();
    let keep = 3;
    let mut written = 0;
    for day in 1..=6 {
        let now = at(2026, 12, day, 3);
        let dir = f.data().join(BACKUP_DIR);
        let last = list_backups(&dir).first().map(|(_, t)| *t);
        assert!(is_due(last, now));
        create_local_backup(&f.db_path, f.data(), now, keep).unwrap();
        written += 1;
        // Same day again: not due.
        let last = list_backups(&dir).first().map(|(_, t)| *t);
        assert!(!is_due(last, now + chrono::Duration::hours(2)));
    }
    assert_eq!(written, 6);
    let backups = list_backups(&f.data().join(BACKUP_DIR));
    assert_eq!(backups.len(), keep);
    assert_eq!(backups[0].1, at(2026, 12, 6, 3));
    validate_backup_file(&backups[0].0).unwrap();
    // No half-written files remain.
    let stray: Vec<_> = fs::read_dir(f.data().join(BACKUP_DIR))
        .unwrap()
        .flatten()
        .filter(|e| e.file_name().to_string_lossy().starts_with('.'))
        .collect();
    assert!(stray.is_empty());
}

#[cfg(unix)]
#[test]
fn backup_folder_and_files_are_private() {
    use std::os::unix::fs::PermissionsExt;
    let f = fixture();
    let path = create_local_backup(&f.db_path, f.data(), at(2026, 12, 1, 3), 7).unwrap();
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o777,
        0o600
    );
    assert_eq!(
        fs::metadata(f.data().join(BACKUP_DIR))
            .unwrap()
            .permissions()
            .mode()
            & 0o777,
        0o700
    );
}

#[test]
fn stale_half_written_snapshots_are_cleaned_up() {
    let dir = tempfile::tempdir().unwrap();
    fs::write(dir.path().join(".download-abc.tmp"), b"x").unwrap();
    fs::write(
        dir.path()
            .join(".pocket-nas-backup-20261226T030000Z.db.tmp"),
        b"x",
    )
    .unwrap();
    fs::write(
        dir.path().join(backup_file_name(at(2026, 12, 26, 3))),
        b"real",
    )
    .unwrap();
    fs::write(dir.path().join("keep.tmp"), b"x").unwrap();
    clean_stale_temp_files(dir.path());
    assert!(!dir.path().join(".download-abc.tmp").exists());
    assert!(!dir
        .path()
        .join(".pocket-nas-backup-20261226T030000Z.db.tmp")
        .exists());
    assert!(dir
        .path()
        .join(backup_file_name(at(2026, 12, 26, 3)))
        .exists());
    assert!(dir.path().join("keep.tmp").exists());
}

// ------------------------------------------------------------ download limits

#[test]
fn downloads_are_serialized_and_rate_limited() {
    let runtime = Arc::new(Runtime::new());
    let t0 = Instant::now();
    let first = runtime.begin_download(t0).unwrap();
    // A second one while the first is still streaming.
    let busy = runtime
        .begin_download(t0 + Duration::from_secs(1))
        .unwrap_err();
    assert_eq!(busy.status, StatusCode::TOO_MANY_REQUESTS);
    drop(first);
    // The slot is free again but the cooldown has not passed.
    let early = runtime
        .begin_download(t0 + Duration::from_secs(5))
        .unwrap_err();
    assert_eq!(early.status, StatusCode::TOO_MANY_REQUESTS);
    assert!(early.retry_after.unwrap() >= 1 && early.retry_after.unwrap() <= 30);
    // A refused request does not push the cooldown back or leak the slot.
    let later = runtime.begin_download(t0 + DOWNLOAD_COOLDOWN + Duration::from_secs(1));
    assert!(later.is_ok());
}

// ------------------------------------------------------------------ restore

fn write_backup_of(f: &Fixture, name: &str) -> PathBuf {
    let out = f.data().join(name);
    write_snapshot(&f.db_path, &out, Scrub::Download).unwrap();
    out
}

#[test]
fn validation_accepts_a_real_backup_and_rejects_everything_else() {
    let f = fixture();
    let good = write_backup_of(&f, "good.db");
    validate_backup_file(&good).unwrap();

    let text = f.data().join("notes.db");
    fs::write(
        &text,
        "this is not a database, just a long enough text file",
    )
    .unwrap();
    assert!(validate_backup_file(&text)
        .unwrap_err()
        .contains("not a SQLite"));

    let tiny = f.data().join("tiny.db");
    fs::write(&tiny, "hi").unwrap();
    assert!(validate_backup_file(&tiny).is_err());

    // A real SQLite file that is somebody else's database.
    let other = f.data().join("other.db");
    Connection::open(&other)
        .unwrap()
        .execute_batch("CREATE TABLE photos (id INTEGER)")
        .unwrap();
    assert!(validate_backup_file(&other)
        .unwrap_err()
        .contains("does not look like"));

    // Newer schema than this build knows.
    let newer = write_backup_of(&f, "newer.db");
    Connection::open(&newer)
        .unwrap()
        .pragma_update(None, "user_version", db::latest_schema_version() + 1)
        .unwrap();
    let err = validate_backup_file(&newer).unwrap_err();
    assert!(
        err.contains("schema version") && err.contains("Update Pocket NAS"),
        "{err}"
    );

    // A damaged file.
    let damaged = f.data().join("damaged.db");
    let mut bytes = fs::read(&good).unwrap();
    let len = bytes.len();
    for b in &mut bytes[len / 2..] {
        *b = 0xAB;
    }
    fs::write(&damaged, bytes).unwrap();
    assert!(validate_backup_file(&damaged).is_err());
}

#[test]
fn a_backup_from_before_versioning_is_accepted() {
    let f = fixture();
    let old = write_backup_of(&f, "old.db");
    Connection::open(&old)
        .unwrap()
        .pragma_update(None, "user_version", 0)
        .unwrap();
    validate_backup_file(&old).unwrap();
}

#[test]
fn restore_moves_the_old_database_aside_and_installs_the_backup() {
    let source = fixture();
    let backup = write_backup_of(&source, "backup.db");

    // A different data folder with its own, newer data.
    let target = tempfile::tempdir().unwrap();
    {
        let conn = db::open_checked(target.path().join("hearth.db")).unwrap();
        db::insert_user(&conn, "grace", "h", "2026-02-02T00:00:00Z").unwrap();
        db::insert_user(&conn, "linus", "h", "2026-02-02T00:00:00Z").unwrap();
    }
    let now = at(2026, 12, 26, 9);
    let restored = restore_database(target.path(), &backup, now).unwrap();

    let aside = restored.moved_aside.expect("old database kept");
    assert_eq!(
        aside.file_name().unwrap(),
        "hearth.db.before-restore-20261226T090000Z"
    );
    assert_eq!(
        count(&Connection::open(&aside).unwrap(), "users"),
        2,
        "the old data is intact"
    );
    let live = db::open_checked(target.path().join("hearth.db")).unwrap();
    assert_eq!(count(&live, "users"), 1);
    assert!(db::find_user(&live, "ada").unwrap().is_some());
    assert!(db::find_user(&live, "grace").unwrap().is_none());
    assert!(
        !fs::read_dir(target.path()).unwrap().flatten().any(|e| e
            .file_name()
            .to_string_lossy()
            .contains("restore-")
            && e.file_name().to_string_lossy().ends_with(".tmp")),
        "staging copy removed"
    );
    assert!(backup.exists(), "the backup file you gave is left alone");
}

#[test]
fn restore_into_an_empty_data_folder_works() {
    let source = fixture();
    let backup = write_backup_of(&source, "backup.db");
    let target = tempfile::tempdir().unwrap();
    let restored =
        restore_database(&target.path().join("fresh"), &backup, at(2026, 12, 26, 9)).unwrap();
    assert!(restored.moved_aside.is_none());
    assert!(db::open_checked(target.path().join("fresh").join("hearth.db")).is_ok());
}

#[test]
fn an_invalid_file_changes_nothing() {
    let target = tempfile::tempdir().unwrap();
    {
        let conn = db::open_checked(target.path().join("hearth.db")).unwrap();
        db::insert_user(&conn, "grace", "h", "2026-02-02T00:00:00Z").unwrap();
    }
    let junk = target.path().join("junk.db");
    fs::write(
        &junk,
        "definitely not sqlite, but long enough to read a header from",
    )
    .unwrap();
    assert!(restore_database(target.path(), &junk, at(2026, 12, 26, 9)).is_err());
    let live = db::open_checked(target.path().join("hearth.db")).unwrap();
    assert!(db::find_user(&live, "grace").unwrap().is_some());
    let names: Vec<String> = fs::read_dir(target.path())
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .collect();
    assert!(
        !names
            .iter()
            .any(|n| n.contains("before-restore") || n.ends_with(".tmp")),
        "{names:?}"
    );
}

#[test]
fn restore_refuses_while_the_database_is_open_elsewhere() {
    let source = fixture();
    let backup = write_backup_of(&source, "backup.db");
    let target = tempfile::tempdir().unwrap();
    // This connection plays the running server.
    let running = db::open_checked(target.path().join("hearth.db")).unwrap();
    db::insert_user(&running, "grace", "h", "2026-02-02T00:00:00Z").unwrap();

    let err = restore_database(target.path(), &backup, at(2026, 12, 26, 9)).unwrap_err();
    assert!(err.contains("Stop the server"), "{err}");
    assert_eq!(
        count(&running, "users"),
        1,
        "the running database is untouched"
    );
    assert!(target.path().join("hearth.db").exists());
    drop(running);

    restore_database(target.path(), &backup, at(2026, 12, 26, 9)).unwrap();
}

#[test]
fn restoring_the_live_file_onto_itself_is_refused() {
    let f = fixture();
    let Fixture { dir, db_path, conn } = f;
    drop(conn);
    let err = restore_database(dir.path(), &db_path, at(2026, 12, 26, 9)).unwrap_err();
    assert!(err.contains("live database"), "{err}");
}

#[test]
fn restore_drops_sign_in_tokens_even_from_a_hand_copied_file() {
    let source = fixture();
    // A raw copy of a live database (not one of our scrubbed snapshots) holds a session.
    source
        .conn
        .execute_batch("PRAGMA wal_checkpoint(TRUNCATE)")
        .unwrap();
    let raw = source.data().join("raw-copy.db");
    fs::copy(&source.db_path, &raw).unwrap();
    assert_eq!(count(&Connection::open(&raw).unwrap(), "sessions"), 1);

    let target = tempfile::tempdir().unwrap();
    restore_database(target.path(), &raw, at(2026, 12, 26, 9)).unwrap();
    let live = Connection::open(target.path().join("hearth.db")).unwrap();
    assert_eq!(count(&live, "sessions"), 0);
    assert_eq!(count(&live, "uploads"), 0);
    assert_eq!(count(&live, "users"), 1);
    assert!(
        raw.exists() && count(&Connection::open(&raw).unwrap(), "sessions") == 1,
        "the file you passed in is not modified"
    );
}

// ------------------------------------------------- agent tokens and share links

/// Adds an agent (MCP) token and a share link to the fixture's live database.
fn add_agent_token_and_share_link(f: &Fixture) {
    f.conn
        .execute(
            "INSERT INTO mcp_tokens (id, name, token_hash, access, share_ids, created_by, created_at)
             VALUES ('t1', 'AGENT-NAME', 'MCP-TOKEN-HASH-SECRET', 'read', '[]', 'ada', '2026-01-01T00:00:00Z')",
            [],
        )
        .unwrap();
    f.conn
        .execute(
            "INSERT INTO share_links (token, share_id, path, mode, created_at)
             VALUES ('SHARE-LINK-TOKEN-SECRET', 1, 'a.txt', 'download', '2026-01-01T00:00:00Z')",
            [],
        )
        .unwrap();
}

#[test]
fn the_scrub_list_covers_every_sign_in_credential_table() {
    for table in ["sessions", "mcp_tokens"] {
        assert!(
            SCRUBBED_TABLES.contains(&table),
            "{table} must be scrubbed from every snapshot"
        );
    }
    assert!(DOWNLOAD_SCRUBBED_TABLES.contains(&"share_links"));
    assert!(RESTORE_CLEARED_TABLES.contains(&"mcp_tokens"));
}

#[test]
fn download_snapshot_has_no_agent_tokens_and_no_share_link_tokens() {
    let f = fixture();
    add_agent_token_and_share_link(&f);
    let out = f.data().join("snap.db");
    write_snapshot(&f.db_path, &out, Scrub::Download).unwrap();

    let snap = Connection::open_with_flags(&out, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    assert_eq!(count(&snap, "mcp_tokens"), 0);
    assert_eq!(count(&snap, "share_links"), 0);
    drop(snap);
    let bytes = fs::read(&out).unwrap();
    for secret in ["MCP-TOKEN-HASH-SECRET", "SHARE-LINK-TOKEN-SECRET"] {
        assert!(
            !contains(&bytes, secret),
            "{secret} leaked into the snapshot file"
        );
    }
}

#[test]
fn local_snapshot_has_no_agent_tokens_but_keeps_share_links() {
    let f = fixture();
    add_agent_token_and_share_link(&f);
    let out = f.data().join("local.db");
    write_snapshot(&f.db_path, &out, Scrub::Local).unwrap();
    let snap = Connection::open_with_flags(&out, OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap();
    assert_eq!(
        count(&snap, "mcp_tokens"),
        0,
        "agent tokens are never kept, even in a local backup"
    );
    assert_eq!(count(&snap, "share_links"), 1);
}

#[test]
fn restore_drops_agent_tokens_even_from_a_hand_copied_file() {
    let source = fixture();
    add_agent_token_and_share_link(&source);
    source
        .conn
        .execute_batch("PRAGMA wal_checkpoint(TRUNCATE)")
        .unwrap();
    let raw = source.data().join("raw-copy.db");
    fs::copy(&source.db_path, &raw).unwrap();
    assert_eq!(count(&Connection::open(&raw).unwrap(), "mcp_tokens"), 1);

    let target = tempfile::tempdir().unwrap();
    restore_database(target.path(), &raw, at(2026, 12, 26, 9)).unwrap();
    let live = Connection::open(target.path().join("hearth.db")).unwrap();
    assert_eq!(count(&live, "mcp_tokens"), 0);
    assert_eq!(
        count(&live, "share_links"),
        1,
        "a backup made on this machine keeps its share links"
    );
    let bytes = fs::read(target.path().join("hearth.db")).unwrap();
    assert!(
        !contains(&bytes, "MCP-TOKEN-HASH-SECRET"),
        "the token hash must not survive in unused pages"
    );
}

// ------------------------------------------------------ the single-server lock

#[test]
fn restore_refuses_while_a_server_holds_the_data_folder_lock() {
    let source = fixture();
    let backup = write_backup_of(&source, "backup.db");
    let target = tempfile::tempdir().unwrap();
    // The server's database is idle (nothing has it open), but the server holds its lock:
    // exactly the moment the database probe alone cannot see.
    drop(db::open_checked(target.path().join("hearth.db")).unwrap());
    let before = fs::read(target.path().join("hearth.db")).unwrap();
    let server = crate::instance::acquire(target.path()).unwrap();
    server.record_port(8787);

    let err = restore_database_locked(target.path(), &backup, at(2026, 12, 26, 9)).unwrap_err();
    assert!(
        err.contains("is running") && err.contains("8787") && err.contains("Quit"),
        "{err}"
    );
    assert_eq!(
        fs::read(target.path().join("hearth.db")).unwrap(),
        before,
        "the database is untouched"
    );
    let leftovers: Vec<_> = fs::read_dir(target.path())
        .unwrap()
        .flatten()
        .map(|e| e.file_name().to_string_lossy().into_owned())
        .filter(|n| n.contains("before-restore") || n.contains("restore-"))
        .collect();
    assert!(leftovers.is_empty(), "{leftovers:?}");
    drop(server);

    restore_database_locked(target.path(), &backup, at(2026, 12, 26, 9)).unwrap();
}

#[test]
fn the_restore_holds_the_lock_so_a_server_cannot_start_in_the_middle() {
    // After a restore the lock is free again for the server that is started next.
    let source = fixture();
    let backup = write_backup_of(&source, "backup.db");
    let target = tempfile::tempdir().unwrap();
    restore_database_locked(target.path(), &backup, at(2026, 12, 26, 9)).unwrap();
    crate::instance::acquire(target.path()).expect("the lock is released when the restore is done");
}
