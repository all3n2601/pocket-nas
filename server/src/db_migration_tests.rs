//! Schema versioning: fresh install, legacy (unversioned) database, current, and newer-than-known.

use super::*;

fn temp_path() -> (tempfile::TempDir, std::path::PathBuf) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("hearth.db");
    (dir, path)
}

/// A database as the earliest builds made it: no `user_version`, `sessions` without the device
/// columns and `users` without a role. Written by hand, not through `open`.
fn make_legacy_db(path: &Path) {
    let conn = Connection::open(path).unwrap();
    conn.execute_batch(
        "CREATE TABLE users (
           id INTEGER PRIMARY KEY, username TEXT NOT NULL UNIQUE,
           password_hash TEXT NOT NULL, created_at TEXT NOT NULL);
         CREATE TABLE sessions (
           token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL,
           created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
         CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
         INSERT INTO users (id, username, password_hash, created_at) VALUES (1, 'ada', 'hash', '2025-01-01T00:00:00Z');
         INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES ('t1', 1, '2025-01-01T00:00:00Z', '2099-01-01T00:00:00Z');
         INSERT INTO settings (key, value) VALUES ('keep', 'me');",
    )
    .unwrap();
    assert_eq!(schema_version(&conn).unwrap(), 0);
}

fn columns(conn: &Connection, table: &str) -> Vec<String> {
    conn.prepare(&format!("PRAGMA table_info({table})"))
        .unwrap()
        .query_map([], |r| r.get::<_, String>(1))
        .unwrap()
        .map(Result::unwrap)
        .collect()
}

#[test]
fn migration_numbers_are_sequential_from_one() {
    for (index, migration) in MIGRATIONS.iter().enumerate() {
        assert_eq!(
            migration.version,
            index as i64 + 1,
            "migration {} is out of order",
            migration.name
        );
    }
    assert_eq!(latest_schema_version(), MIGRATIONS.len() as i64);
    assert!(latest_schema_version() >= 1);
}

#[test]
fn fresh_install_is_stamped_with_the_latest_version() {
    let (_dir, path) = temp_path();
    let conn = open(&path).unwrap();
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
    assert!(columns(&conn, "sessions").contains(&"device_name".to_string()));
    assert!(columns(&conn, "users").contains(&"role".to_string()));
}

#[test]
fn legacy_database_without_a_version_is_upgraded_and_keeps_its_data() {
    let (_dir, path) = temp_path();
    make_legacy_db(&path);

    let conn = open(&path).unwrap();
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
    for column in ["id", "device_name", "user_agent", "ip", "last_seen_at"] {
        assert!(
            columns(&conn, "sessions").contains(&column.to_string()),
            "sessions.{column}"
        );
    }
    let (id, device, seen): (String, String, String) = conn
        .query_row(
            "SELECT id, device_name, last_seen_at FROM sessions WHERE token_hash = 't1'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .unwrap();
    assert!(!id.is_empty(), "existing sessions get an id");
    assert_eq!(device, "Unknown device");
    assert_eq!(seen, "2025-01-01T00:00:00Z");
    let role: String = conn
        .query_row("SELECT role FROM users WHERE id = 1", [], |r| r.get(0))
        .unwrap();
    assert_eq!(
        role, "owner",
        "the first account of an old install stays the owner"
    );
    let kept: String = conn
        .query_row("SELECT value FROM settings WHERE key = 'keep'", [], |r| {
            r.get(0)
        })
        .unwrap();
    assert_eq!(kept, "me");
}

#[test]
fn legacy_database_that_an_older_build_already_upgraded_is_stamped_safely() {
    // Columns exist already (the old probe-based migrate ran), but there is still no version.
    let (_dir, path) = temp_path();
    drop(open(&path).unwrap());
    let conn = Connection::open(&path).unwrap();
    conn.pragma_update(None, "user_version", 0).unwrap();
    drop(conn);

    let conn = open(&path).unwrap();
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
}

#[test]
fn reopening_a_current_database_changes_nothing() {
    let (_dir, path) = temp_path();
    let first = open(&path).unwrap();
    insert_user(&first, "ada", "hash", "2026-01-01T00:00:00Z").unwrap();
    drop(first);
    let second = open(&path).unwrap();
    assert_eq!(schema_version(&second).unwrap(), latest_schema_version());
    assert_eq!(user_count(&second).unwrap(), 1);
}

#[test]
fn a_database_from_a_newer_build_is_refused_and_left_untouched() {
    let (_dir, path) = temp_path();
    let newer = latest_schema_version() + 1;
    {
        let conn = Connection::open(&path).unwrap();
        conn.execute_batch("CREATE TABLE from_the_future (x INTEGER)")
            .unwrap();
        conn.pragma_update(None, "user_version", newer).unwrap();
    }

    let err = open_checked(&path).unwrap_err();
    assert!(matches!(err, OpenError::NewerSchema { found, .. } if found == newer));
    let text = err.to_string();
    assert!(
        text.contains(&newer.to_string()) && text.contains("newer"),
        "{text}"
    );
    assert!(open(&path).is_err());

    let conn = Connection::open(&path).unwrap();
    assert_eq!(
        schema_version(&conn).unwrap(),
        newer,
        "version must not be downgraded"
    );
    let tables: Vec<String> = conn
        .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
        .unwrap()
        .query_map([], |r| r.get(0))
        .unwrap()
        .map(Result::unwrap)
        .collect();
    assert_eq!(
        tables,
        vec!["from_the_future".to_string()],
        "no table was created in a newer database"
    );
}

#[test]
fn a_failing_migration_rolls_back_and_does_not_bump_the_version() {
    fn good(tx: &Transaction) -> Result<(), ApiError> {
        tx.execute_batch("CREATE TABLE step_one (x INTEGER)")
            .map_err(db_err)
    }
    fn broken(tx: &Transaction) -> Result<(), ApiError> {
        tx.execute_batch("CREATE TABLE half_done (x INTEGER)")
            .map_err(db_err)?;
        tx.execute("INSERT INTO missing_table VALUES (1)", [])
            .map_err(db_err)?;
        Ok(())
    }
    let list = [
        Migration {
            version: 1,
            name: "good",
            apply: good,
        },
        Migration {
            version: 2,
            name: "broken",
            apply: broken,
        },
    ];
    let (_dir, path) = temp_path();
    let mut conn = Connection::open(&path).unwrap();
    let err = run_migration_list(&mut conn, &list).unwrap_err();
    assert!(matches!(err, OpenError::Migration { version: 2, .. }));
    assert_eq!(
        schema_version(&conn).unwrap(),
        1,
        "step one stays, step two is rolled back"
    );
    let half: i64 = conn
        .query_row(
            "SELECT count(*) FROM sqlite_master WHERE name = 'half_done'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(half, 0, "a failed step leaves no partial schema behind");
}

fn table_exists(conn: &Connection, name: &str) -> bool {
    conn.query_row(
        "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?1",
        [name],
        |r| r.get::<_, i64>(0),
    )
    .unwrap()
        > 0
}

#[test]
fn migrations_after_the_baseline_are_numbered_and_named() {
    let names: Vec<_> = MIGRATIONS.iter().map(|m| (m.version, m.name)).collect();
    assert!(
        names
            .iter()
            .any(|(v, n)| *v >= 2 && n.contains("mcp_tokens")),
        "{names:?}"
    );
}

#[test]
fn fresh_install_has_the_agent_token_table() {
    let (_dir, path) = temp_path();
    let conn = open(&path).unwrap();
    assert!(table_exists(&conn, "mcp_tokens"));
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
}

#[test]
fn legacy_database_gets_the_agent_token_table_too() {
    let (_dir, path) = temp_path();
    make_legacy_db(&path);
    let conn = open(&path).unwrap();
    assert!(table_exists(&conn, "mcp_tokens"));
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
}

/// A database made by the `main` branch before schema versions existed: current columns, every
/// table, `user_version` still 0, and no `mcp_tokens` table. Upgrading it must keep every row.
#[test]
fn database_from_main_before_schema_versions_upgrades_and_keeps_its_data() {
    let (_dir, path) = temp_path();
    {
        let conn = open(&path).unwrap();
        insert_user(&conn, "ada", "hash", "2026-01-01T00:00:00Z").unwrap();
        conn.execute("DROP TABLE mcp_tokens", []).unwrap();
        conn.pragma_update(None, "user_version", 0).unwrap();
    }
    let conn = open(&path).unwrap();
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
    assert!(table_exists(&conn, "mcp_tokens"));
    assert_eq!(user_count(&conn).unwrap(), 1);
}

/// A database stamped version 1 by a build that had schema versions but no agent access yet.
#[test]
fn version_one_database_is_upgraded_to_the_latest_version() {
    let (_dir, path) = temp_path();
    {
        let conn = open(&path).unwrap();
        conn.execute("DROP TABLE mcp_tokens", []).unwrap();
        conn.pragma_update(None, "user_version", 1).unwrap();
    }
    let conn = open(&path).unwrap();
    assert!(table_exists(&conn, "mcp_tokens"));
    assert_eq!(schema_version(&conn).unwrap(), latest_schema_version());
}
