use std::collections::HashMap;
use std::path::Path;
use std::time::Duration;

use chrono::{DateTime, SecondsFormat, Utc};
use rusqlite::{params, Connection, OptionalExtension, Transaction, TransactionBehavior};

use crate::error::{db_err, is_constraint, ApiError};

const SCHEMA: &str = r#"
CREATE TABLE IF NOT EXISTS users (
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS shares (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  path TEXT NOT NULL,
  writable INTEGER NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS uploads (
  id TEXT PRIMARY KEY,
  share_id INTEGER NOT NULL,
  directory TEXT NOT NULL,
  filename TEXT NOT NULL,
  total_size INTEGER NOT NULL,
  received INTEGER NOT NULL,
  temp_path TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS backup_assets (
  id INTEGER PRIMARY KEY,
  device_id TEXT NOT NULL,
  device_name TEXT NOT NULL,
  asset_id TEXT NOT NULL,
  filename TEXT NOT NULL,
  size INTEGER NOT NULL,
  taken_at TEXT NOT NULL,
  relative_path TEXT NOT NULL,
  share_id INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (device_id, asset_id)
);

CREATE TABLE IF NOT EXISTS trash_items (
  id TEXT PRIMARY KEY,
  share_id INTEGER NOT NULL,
  original_path TEXT NOT NULL,
  name TEXT NOT NULL,
  is_dir INTEGER NOT NULL,
  size INTEGER NOT NULL,
  deleted_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS file_index (
  id INTEGER PRIMARY KEY,
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  name TEXT NOT NULL,
  parent TEXT NOT NULL,
  is_dir INTEGER NOT NULL,
  size INTEGER NOT NULL,
  modified_at TEXT NOT NULL,
  kind TEXT NOT NULL,
  UNIQUE(share_id, path)
);
CREATE INDEX IF NOT EXISTS idx_file_index_modified ON file_index(share_id, modified_at);
CREATE INDEX IF NOT EXISTS idx_file_index_parent ON file_index(share_id, parent);
CREATE TABLE IF NOT EXISTS file_hash (
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  size INTEGER NOT NULL,
  modified_at TEXT NOT NULL,
  partial TEXT,
  full TEXT,
  PRIMARY KEY (share_id, path)
);
CREATE VIRTUAL TABLE IF NOT EXISTS file_fts USING fts5(name, body, tokenize='unicode61');

CREATE TABLE IF NOT EXISTS favorites (
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (share_id, path)
);

CREATE TABLE IF NOT EXISTS tags (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE COLLATE NOCASE,
  color TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS item_tags (
  tag_id INTEGER NOT NULL,
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (tag_id, share_id, path)
);
CREATE INDEX IF NOT EXISTS idx_item_tags_item ON item_tags(share_id, path);

CREATE TABLE IF NOT EXISTS albums (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS album_items (
  album_id INTEGER NOT NULL,
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  added_at TEXT NOT NULL,
  PRIMARY KEY (album_id, share_id, path)
);

CREATE TABLE IF NOT EXISTS playlists (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS playlist_items (
  id INTEGER PRIMARY KEY,
  playlist_id INTEGER NOT NULL,
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  position INTEGER NOT NULL,
  added_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS share_links (
  token TEXT PRIMARY KEY,
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  mode TEXT NOT NULL DEFAULT 'download',
  password_hash TEXT,
  expires_at TEXT,
  downloads INTEGER NOT NULL DEFAULT 0,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS activity_log (
  id INTEGER PRIMARY KEY,
  actor TEXT NOT NULL,
  action TEXT NOT NULL,
  target TEXT NOT NULL,
  detail TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_activity_created ON activity_log(created_at DESC);

CREATE TABLE IF NOT EXISTS ai_batches (
  id TEXT PRIMARY KEY,
  summary TEXT NOT NULL,
  ops_json TEXT NOT NULL,
  undo_json TEXT NOT NULL,
  status TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS file_versions (
  id TEXT PRIMARY KEY,
  share_id INTEGER NOT NULL,
  path TEXT NOT NULL,
  size INTEGER NOT NULL,
  stored_path TEXT NOT NULL,
  note TEXT NOT NULL DEFAULT '',
  created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_file_versions_item ON file_versions(share_id, path, created_at DESC);
"#;

pub fn now_rfc3339() -> String {
    Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn expires_rfc3339() -> String {
    (Utc::now() + chrono::Duration::days(30)).to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn format_system_time(time: std::time::SystemTime) -> String {
    // Go through whole seconds ourselves: `DateTime::from(SystemTime)` panics on times chrono
    // cannot represent, and a corrupt file time must never take the server down.
    let (secs, nanos) = match time.duration_since(std::time::UNIX_EPOCH) {
        Ok(after) => (i64::try_from(after.as_secs()).ok(), after.subsec_nanos()),
        Err(before) => {
            let back = before.duration();
            let whole = i64::try_from(back.as_secs()).ok().map(|s| -s);
            if back.subsec_nanos() == 0 {
                (whole, 0)
            } else {
                (whole.map(|s| s - 1), 1_000_000_000 - back.subsec_nanos())
            }
        }
    };
    secs.and_then(|secs| DateTime::<Utc>::from_timestamp(secs, nanos))
        .unwrap_or(DateTime::<Utc>::UNIX_EPOCH)
        .to_rfc3339_opts(SecondsFormat::Secs, true)
}

/// One numbered, forward-only schema step. Each runs inside its own transaction together with
/// the `PRAGMA user_version` bump, so a step either lands completely or not at all.
struct Migration {
    version: i64,
    name: &'static str,
    apply: fn(&Transaction) -> Result<(), ApiError>,
}

/// Ordered, append-only list of schema migrations. To add one: write the function, append a row
/// with the next number, never edit or reorder a row that has shipped.
///
/// New *tables* may still be added to [`SCHEMA`] as `CREATE TABLE IF NOT EXISTS` (they are
/// additive and run on every start). Use a numbered migration for anything that is not: a new
/// column, a data rewrite, an index on existing data.
const MIGRATIONS: &[Migration] = &[
    Migration {
        version: 1,
        name: "baseline: session and user columns of older builds",
        apply: migrate_v1_baseline,
    },
    Migration {
        version: 2,
        name: "agent access: mcp_tokens table",
        apply: migrate_v2_mcp_tokens,
    },
];

/// The schema version this build writes, and the newest one it can read.
pub fn latest_schema_version() -> i64 {
    MIGRATIONS.last().map(|m| m.version).unwrap_or(0)
}

/// `PRAGMA user_version` of an open database (0 for a database no build has stamped).
pub fn schema_version(conn: &Connection) -> Result<i64, rusqlite::Error> {
    conn.query_row("PRAGMA user_version", [], |row| row.get(0))
}

/// Migration 1. Every database made before versions existed is "version 0": it may lack any of
/// these columns. Each step only acts when the column is missing, so it is safe on a database
/// that already has them (a fresh install, or an old one that was upgraded by a previous build).
fn migrate_v1_baseline(conn: &Transaction) -> Result<(), ApiError> {
    let columns: Vec<String> = conn
        .prepare("PRAGMA table_info(sessions)")
        .map_err(db_err)?
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(db_err)?
        .collect::<Result<_, _>>()
        .map_err(db_err)?;
    for (name, ddl) in [
        ("id", "ALTER TABLE sessions ADD COLUMN id TEXT"),
        (
            "device_name",
            "ALTER TABLE sessions ADD COLUMN device_name TEXT NOT NULL DEFAULT 'Unknown device'",
        ),
        (
            "user_agent",
            "ALTER TABLE sessions ADD COLUMN user_agent TEXT NOT NULL DEFAULT ''",
        ),
        (
            "ip",
            "ALTER TABLE sessions ADD COLUMN ip TEXT NOT NULL DEFAULT ''",
        ),
        (
            "last_seen_at",
            "ALTER TABLE sessions ADD COLUMN last_seen_at TEXT",
        ),
    ] {
        if !columns.iter().any(|c| c == name) {
            conn.execute(ddl, []).map_err(db_err)?;
        }
    }
    conn.execute(
        "UPDATE sessions SET id = lower(hex(randomblob(8))) WHERE id IS NULL OR id = ''",
        [],
    )
    .map_err(db_err)?;
    conn.execute(
        "UPDATE sessions SET last_seen_at = created_at WHERE last_seen_at IS NULL",
        [],
    )
    .map_err(db_err)?;
    conn.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_sessions_id ON sessions(id)",
        [],
    )
    .map_err(db_err)?;

    let user_cols: Vec<String> = conn
        .prepare("PRAGMA table_info(users)")
        .map_err(db_err)?
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(db_err)?
        .collect::<Result<_, _>>()
        .map_err(db_err)?;
    if !user_cols.iter().any(|c| c == "role") {
        conn.execute(
            "ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'owner'",
            [],
        )
        .map_err(db_err)?;
    }
    Ok(())
}

/// Migration 2. Agent access (MCP): API tokens that work only on `/mcp`. Only the SHA-256 hash
/// is stored. Written as `IF NOT EXISTS` so it is also safe on a database that already has it.
fn migrate_v2_mcp_tokens(conn: &Transaction) -> Result<(), ApiError> {
    conn.execute_batch(
        "CREATE TABLE IF NOT EXISTS mcp_tokens (
           id TEXT PRIMARY KEY,
           name TEXT NOT NULL,
           token_hash TEXT NOT NULL UNIQUE,
           access TEXT NOT NULL,
           share_ids TEXT NOT NULL,
           created_by TEXT NOT NULL,
           created_at TEXT NOT NULL,
           expires_at TEXT,
           last_used_at TEXT,
           last_used_ip TEXT
         );",
    )
    .map_err(db_err)?;
    Ok(())
}

/// Why a database could not be opened. `Display` is the text an operator reads in the log.
#[derive(Debug)]
pub enum OpenError {
    /// The file was written by a newer build. Opening it would risk silent damage.
    NewerSchema {
        found: i64,
        supported: i64,
    },
    Sqlite(rusqlite::Error),
    Migration {
        version: i64,
        name: &'static str,
        message: &'static str,
    },
}

impl std::fmt::Display for OpenError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            OpenError::NewerSchema { found, supported } => write!(
                f,
                "this database has schema version {found}, but this build of Pocket NAS only understands up to version {supported}. \
                 It was written by a newer version. Update Pocket NAS, or restore an older backup. \
                 Nothing was changed."
            ),
            OpenError::Sqlite(err) => write!(f, "{err}"),
            OpenError::Migration { version, name, message } => {
                write!(f, "schema migration {version} ({name}) failed: {message}. The database was left as it was.")
            }
        }
    }
}

impl std::error::Error for OpenError {}

impl From<rusqlite::Error> for OpenError {
    fn from(err: rusqlite::Error) -> Self {
        OpenError::Sqlite(err)
    }
}

/// Applies every migration newer than the database's `user_version`, each in its own
/// transaction. Idempotent: on a current database it does nothing.
fn run_migrations(conn: &mut Connection) -> Result<(), OpenError> {
    run_migration_list(conn, MIGRATIONS)
}

fn run_migration_list(conn: &mut Connection, migrations: &[Migration]) -> Result<(), OpenError> {
    for migration in migrations {
        // IMMEDIATE takes the write lock first, so a second process starting at the same
        // moment waits instead of running the same step twice.
        let tx = conn.transaction_with_behavior(TransactionBehavior::Immediate)?;
        if schema_version(&tx)? >= migration.version {
            continue;
        }
        (migration.apply)(&tx).map_err(|err| OpenError::Migration {
            version: migration.version,
            name: migration.name,
            message: err.message,
        })?;
        tx.pragma_update(None, "user_version", migration.version)?;
        tx.commit()?;
        tracing::info!(
            version = migration.version,
            name = migration.name,
            "applied schema migration"
        );
    }
    Ok(())
}

/// Opens (creating if needed) the database and brings it to the current schema.
///
/// A database stamped by a newer build is refused before anything is written to it.
pub fn open_checked(path: impl AsRef<Path>) -> Result<Connection, OpenError> {
    let mut conn = Connection::open(path)?;
    conn.busy_timeout(Duration::from_secs(5))?;
    let found = schema_version(&conn)?;
    let supported = latest_schema_version();
    if found > supported {
        return Err(OpenError::NewerSchema { found, supported });
    }
    conn.pragma_update(None, "journal_mode", "WAL")?;
    conn.pragma_update(None, "foreign_keys", "ON")?;
    conn.execute_batch(SCHEMA)?;
    run_migrations(&mut conn)?;
    Ok(conn)
}

#[cfg_attr(not(test), allow(dead_code))]
pub fn open(path: impl AsRef<Path>) -> Result<Connection, ApiError> {
    open_checked(path).map_err(|err| {
        tracing::error!("{err}");
        match err {
            OpenError::NewerSchema { .. } => {
                ApiError::new(axum::http::StatusCode::INTERNAL_SERVER_ERROR, "database was created by a newer version of Pocket NAS; update it or restore an older backup")
            }
            _ => ApiError::internal(),
        }
    })
}

#[cfg(test)]
#[path = "db_migration_tests.rs"]
mod migration_tests;

#[derive(Debug, Clone)]
pub struct UserRecord {
    pub id: i64,
    pub username: String,
    pub password_hash: String,
    pub role: String,
}

#[derive(Debug, Clone)]
pub struct ShareRecord {
    pub id: i64,
    pub name: String,
    pub path: String,
    pub writable: bool,
    pub created_at: String,
}

#[derive(Debug, Clone)]
pub struct UploadRecord {
    #[allow(dead_code)]
    pub id: String,
    pub share_id: i64,
    pub directory: String,
    pub filename: String,
    pub total_size: i64,
    pub received: i64,
    pub temp_path: String,
}

#[derive(Debug, Clone, serde::Serialize)]
pub struct BackupAsset {
    pub asset_id: String,
    pub device_id: String,
    pub device_name: String,
    pub filename: String,
    pub size: u64,
    pub taken_at: String,
    pub relative_path: String,
}

pub fn user_count(conn: &Connection) -> Result<i64, ApiError> {
    conn.query_row("SELECT COUNT(*) FROM users", [], |row| row.get(0))
        .map_err(db_err)
}

pub fn insert_user(
    conn: &Connection,
    username: &str,
    password_hash: &str,
    created_at: &str,
) -> Result<i64, ApiError> {
    conn.execute(
        "INSERT INTO users (username, password_hash, created_at) VALUES (?1, ?2, ?3)",
        params![username, password_hash, created_at],
    )
    .map_err(db_err)?;
    Ok(conn.last_insert_rowid())
}

pub fn find_user(conn: &Connection, username: &str) -> Result<Option<UserRecord>, ApiError> {
    conn.query_row(
        "SELECT id, username, password_hash, role FROM users WHERE username = ?1",
        params![username],
        |row| {
            Ok(UserRecord {
                id: row.get(0)?,
                username: row.get(1)?,
                password_hash: row.get(2)?,
                role: row.get(3)?,
            })
        },
    )
    .optional()
    .map_err(db_err)
}

/// Who and where a session was opened from.
pub struct SessionMeta<'a> {
    pub device_name: &'a str,
    pub user_agent: &'a str,
    pub ip: &'a str,
}

pub fn insert_session(
    conn: &Connection,
    token_hash: &str,
    user_id: i64,
    created_at: &str,
    expires_at: &str,
    meta: &SessionMeta,
) -> Result<(), ApiError> {
    let mut id = [0u8; 8];
    getrandom::getrandom(&mut id).map_err(|_| ApiError::internal())?;
    conn.execute(
        "INSERT INTO sessions (token_hash, user_id, created_at, expires_at, id, device_name, user_agent, ip, last_seen_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?3)",
        params![token_hash, user_id, created_at, expires_at, hex::encode(id), meta.device_name, meta.user_agent, meta.ip],
    )
    .map_err(db_err)?;
    Ok(())
}

/// Records activity, at most once a minute per session.
pub fn touch_session(conn: &Connection, token_hash: &str, now: &str) -> Result<(), ApiError> {
    let Ok(parsed) = DateTime::parse_from_rfc3339(now) else {
        return Ok(());
    };
    let cutoff =
        (parsed - chrono::Duration::seconds(60)).to_rfc3339_opts(SecondsFormat::Secs, true);
    conn.execute(
        "UPDATE sessions SET last_seen_at = ?1 WHERE token_hash = ?2 AND (last_seen_at IS NULL OR last_seen_at <= ?3)",
        params![now, token_hash, cutoff],
    )
    .map_err(db_err)?;
    Ok(())
}

#[derive(Debug, Clone)]
pub struct SessionRecord {
    pub id: String,
    pub token_hash: String,
    pub device_name: String,
    pub ip: String,
    pub created_at: String,
    pub last_seen_at: String,
}

/// Live sessions for a user, most recently seen first.
pub fn list_sessions(
    conn: &Connection,
    user_id: i64,
    now: &str,
) -> Result<Vec<SessionRecord>, ApiError> {
    let mut stmt = conn
        .prepare(
            "SELECT id, token_hash, device_name, ip, created_at, COALESCE(last_seen_at, created_at)
             FROM sessions WHERE user_id = ?1 AND expires_at > ?2
             ORDER BY COALESCE(last_seen_at, created_at) DESC, created_at DESC",
        )
        .map_err(db_err)?;
    let rows = stmt
        .query_map(params![user_id, now], |row| {
            Ok(SessionRecord {
                id: row.get(0)?,
                token_hash: row.get(1)?,
                device_name: row.get(2)?,
                ip: row.get(3)?,
                created_at: row.get(4)?,
                last_seen_at: row.get(5)?,
            })
        })
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

/// Removes one of the user's sessions by its public id and returns that session's token hash.
pub fn delete_session_by_id(
    conn: &Connection,
    user_id: i64,
    id: &str,
) -> Result<Option<String>, ApiError> {
    let hash: Option<String> = conn
        .query_row(
            "SELECT token_hash FROM sessions WHERE id = ?1 AND user_id = ?2",
            params![id, user_id],
            |row| row.get(0),
        )
        .optional()
        .map_err(db_err)?;
    if let Some(hash) = &hash {
        conn.execute("DELETE FROM sessions WHERE token_hash = ?1", params![hash])
            .map_err(db_err)?;
    }
    Ok(hash)
}

pub fn delete_other_sessions(
    conn: &Connection,
    user_id: i64,
    keep_token_hash: &str,
) -> Result<usize, ApiError> {
    conn.execute(
        "DELETE FROM sessions WHERE user_id = ?1 AND token_hash != ?2",
        params![user_id, keep_token_hash],
    )
    .map_err(db_err)
}

#[derive(Debug, Clone)]
pub struct BackupDeviceRecord {
    pub device_id: String,
    pub device_name: String,
    pub photos: i64,
    pub bytes: i64,
    pub last_backup_at: String,
}

pub fn backup_devices(conn: &Connection) -> Result<Vec<BackupDeviceRecord>, ApiError> {
    let mut stmt = conn
        .prepare(
            "SELECT b.device_id,
                    (SELECT n.device_name FROM backup_assets n WHERE n.device_id = b.device_id
                     ORDER BY n.created_at DESC, n.id DESC LIMIT 1),
                    COUNT(*), COALESCE(SUM(b.size), 0), MAX(b.created_at)
             FROM backup_assets b GROUP BY b.device_id
             ORDER BY MAX(b.created_at) DESC, b.device_id",
        )
        .map_err(db_err)?;
    let rows = stmt
        .query_map([], |row| {
            Ok(BackupDeviceRecord {
                device_id: row.get(0)?,
                device_name: row.get(1)?,
                photos: row.get(2)?,
                bytes: row.get(3)?,
                last_backup_at: row.get(4)?,
            })
        })
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

pub fn delete_session(conn: &Connection, token_hash: &str) -> Result<(), ApiError> {
    conn.execute(
        "DELETE FROM sessions WHERE token_hash = ?1",
        params![token_hash],
    )
    .map_err(db_err)?;
    Ok(())
}

pub fn find_session_user(
    conn: &Connection,
    token_hash: &str,
    now: &str,
) -> Result<Option<(i64, String, String)>, ApiError> {
    conn.query_row(
        "SELECT u.id, u.username, u.role
         FROM sessions s
         JOIN users u ON u.id = s.user_id
         WHERE s.token_hash = ?1 AND s.expires_at > ?2",
        params![token_hash, now],
        |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
    )
    .optional()
    .map_err(db_err)
}

pub fn insert_share(
    conn: &Connection,
    name: &str,
    path: &str,
    writable: bool,
    created_at: &str,
) -> Result<i64, ApiError> {
    conn.execute(
        "INSERT INTO shares (name, path, writable, created_at) VALUES (?1, ?2, ?3, ?4)",
        params![name, path, if writable { 1 } else { 0 }, created_at],
    )
    .map_err(db_err)?;
    Ok(conn.last_insert_rowid())
}

fn map_share(row: &rusqlite::Row<'_>) -> rusqlite::Result<ShareRecord> {
    let writable: i64 = row.get(3)?;
    Ok(ShareRecord {
        id: row.get(0)?,
        name: row.get(1)?,
        path: row.get(2)?,
        writable: writable != 0,
        created_at: row.get(4)?,
    })
}

pub fn list_shares(conn: &Connection) -> Result<Vec<ShareRecord>, ApiError> {
    let mut stmt = conn
        .prepare("SELECT id, name, path, writable, created_at FROM shares ORDER BY id ASC")
        .map_err(db_err)?;
    let rows = stmt
        .query_map([], map_share)
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

pub fn get_share(conn: &Connection, id: i64) -> Result<Option<ShareRecord>, ApiError> {
    conn.query_row(
        "SELECT id, name, path, writable, created_at FROM shares WHERE id = ?1",
        params![id],
        map_share,
    )
    .optional()
    .map_err(db_err)
}

pub fn update_share(
    conn: &Connection,
    id: i64,
    name: Option<&str>,
    path: Option<&str>,
    writable: Option<bool>,
) -> Result<(), ApiError> {
    if let Some(name) = name {
        conn.execute(
            "UPDATE shares SET name = ?1 WHERE id = ?2",
            params![name, id],
        )
        .map_err(db_err)?;
    }
    if let Some(path) = path {
        conn.execute(
            "UPDATE shares SET path = ?1 WHERE id = ?2",
            params![path, id],
        )
        .map_err(db_err)?;
    }
    if let Some(writable) = writable {
        conn.execute(
            "UPDATE shares SET writable = ?1 WHERE id = ?2",
            params![if writable { 1 } else { 0 }, id],
        )
        .map_err(db_err)?;
    }
    Ok(())
}

pub fn log_activity(conn: &Connection, actor: &str, action: &str, target: &str, detail: &str) {
    let _ = conn.execute(
        "INSERT INTO activity_log (actor, action, target, detail, created_at) VALUES (?1, ?2, ?3, ?4, ?5)",
        params![actor, action, target, detail, now_rfc3339()],
    );
}

pub fn delete_share(conn: &Connection, id: i64) -> Result<bool, ApiError> {
    // The index rows go with the share, so a later share that reuses this id never inherits them.
    let tx = conn.unchecked_transaction().map_err(db_err)?;
    tx.execute(
        "DELETE FROM file_fts WHERE rowid IN (SELECT id FROM file_index WHERE share_id = ?1)",
        params![id],
    )
    .map_err(db_err)?;
    tx.execute("DELETE FROM file_index WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    tx.execute("DELETE FROM file_hash WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    tx.execute("DELETE FROM favorites WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    tx.execute("DELETE FROM item_tags WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    tx.execute("DELETE FROM album_items WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    tx.execute(
        "DELETE FROM playlist_items WHERE share_id = ?1",
        params![id],
    )
    .map_err(db_err)?;
    tx.execute("DELETE FROM share_links WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    // An agent token must not keep a deleted share on its list: a later share can reuse the id.
    tx.execute(
        "UPDATE mcp_tokens SET share_ids = (SELECT coalesce(json_group_array(value), '[]') FROM json_each(share_ids) WHERE value != ?1)",
        params![id],
    )
    .map_err(db_err)?;
    tx.execute("DELETE FROM file_versions WHERE share_id = ?1", params![id])
        .map_err(db_err)?;
    let n = tx
        .execute("DELETE FROM shares WHERE id = ?1", params![id])
        .map_err(db_err)?;
    tx.commit().map_err(db_err)?;
    Ok(n > 0)
}

/// One file or folder as the scanner saw it. `body` is the searchable text, when there is any.
#[derive(Debug, Clone)]
pub struct IndexEntry {
    pub path: String,
    pub name: String,
    pub parent: String,
    pub is_dir: bool,
    pub size: u64,
    pub modified_at: String,
    pub kind: String,
    pub body: Option<String>,
}

/// Stored rows of one share: path -> (id, size, modified_at).
pub fn index_rows(
    conn: &Connection,
    share_id: i64,
) -> Result<HashMap<String, (i64, u64, String)>, ApiError> {
    let mut stmt = conn
        .prepare("SELECT path, id, size, modified_at FROM file_index WHERE share_id = ?1")
        .map_err(db_err)?;
    let rows = stmt
        .query_map(params![share_id], |r| {
            Ok((
                r.get::<_, String>(0)?,
                (
                    r.get::<_, i64>(1)?,
                    r.get::<_, i64>(2)? as u64,
                    r.get::<_, String>(3)?,
                ),
            ))
        })
        .map_err(db_err)?
        .collect::<Result<HashMap<_, _>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

/// Inserts or updates `upserts` and removes the rows `deletes` (and their text) in one transaction.
pub fn index_apply(
    conn: &mut Connection,
    share_id: i64,
    upserts: &[IndexEntry],
    deletes: &[i64],
) -> Result<(), ApiError> {
    let tx = conn.transaction().map_err(db_err)?;
    for entry in upserts {
        tx.execute(
            "INSERT INTO file_index (share_id, path, name, parent, is_dir, size, modified_at, kind)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
             ON CONFLICT(share_id, path) DO UPDATE SET
               name = excluded.name, parent = excluded.parent, is_dir = excluded.is_dir,
               size = excluded.size, modified_at = excluded.modified_at, kind = excluded.kind",
            params![
                share_id,
                entry.path,
                entry.name,
                entry.parent,
                entry.is_dir as i64,
                entry.size as i64,
                entry.modified_at,
                entry.kind
            ],
        )
        .map_err(db_err)?;
        let id: i64 = tx
            .query_row(
                "SELECT id FROM file_index WHERE share_id = ?1 AND path = ?2",
                params![share_id, entry.path],
                |r| r.get(0),
            )
            .map_err(db_err)?;
        tx.execute("DELETE FROM file_fts WHERE rowid = ?1", params![id])
            .map_err(db_err)?;
        tx.execute(
            "INSERT INTO file_fts (rowid, name, body) VALUES (?1, ?2, ?3)",
            params![id, entry.name, entry.body.as_deref().unwrap_or("")],
        )
        .map_err(db_err)?;
    }
    for id in deletes {
        tx.execute("DELETE FROM file_fts WHERE rowid = ?1", params![id])
            .map_err(db_err)?;
        tx.execute("DELETE FROM file_index WHERE id = ?1", params![id])
            .map_err(db_err)?;
    }
    tx.commit().map_err(db_err)
}

/// Removes the index rows of shares that no longer exist.
pub fn index_drop_missing_shares(conn: &mut Connection) -> Result<(), ApiError> {
    let tx = conn.transaction().map_err(db_err)?;
    tx.execute(
        "DELETE FROM file_fts WHERE rowid IN (SELECT id FROM file_index WHERE share_id NOT IN (SELECT id FROM shares))",
        [],
    )
    .map_err(db_err)?;
    tx.execute(
        "DELETE FROM file_index WHERE share_id NOT IN (SELECT id FROM shares)",
        [],
    )
    .map_err(db_err)?;
    tx.commit().map_err(db_err)
}

pub fn index_count(conn: &Connection) -> Result<u64, ApiError> {
    let n: i64 = conn
        .query_row("SELECT count(*) FROM file_index", [], |r| r.get(0))
        .map_err(db_err)?;
    Ok(n as u64)
}

/// One cached hash result for a file, valid while `size` and `modified_at` match the index.
#[derive(Debug, Clone)]
pub struct HashRow {
    pub share_id: i64,
    pub path: String,
    pub size: u64,
    pub modified_at: String,
    pub partial: Option<String>,
    pub full: Option<String>,
}

pub fn hash_upsert(conn: &mut Connection, rows: &[HashRow]) -> Result<(), ApiError> {
    let tx = conn.transaction().map_err(db_err)?;
    for row in rows {
        tx.execute(
            "INSERT INTO file_hash (share_id, path, size, modified_at, partial, full) VALUES (?1, ?2, ?3, ?4, ?5, ?6)
             ON CONFLICT(share_id, path) DO UPDATE SET
               size = excluded.size, modified_at = excluded.modified_at, partial = excluded.partial, full = excluded.full",
            params![row.share_id, row.path, row.size as i64, row.modified_at, row.partial, row.full],
        )
        .map_err(db_err)?;
    }
    tx.commit().map_err(db_err)
}

pub fn hash_delete(conn: &mut Connection, keys: &[(i64, String)]) -> Result<(), ApiError> {
    let tx = conn.transaction().map_err(db_err)?;
    for (share_id, path) in keys {
        tx.execute(
            "DELETE FROM file_hash WHERE share_id = ?1 AND path = ?2",
            params![share_id, path],
        )
        .map_err(db_err)?;
    }
    tx.commit().map_err(db_err)
}

pub fn get_setting(conn: &Connection, key: &str) -> Result<Option<String>, ApiError> {
    conn.query_row(
        "SELECT value FROM settings WHERE key = ?1",
        params![key],
        |row| row.get(0),
    )
    .optional()
    .map_err(db_err)
}

pub fn set_setting(conn: &Connection, key: &str, value: &str) -> Result<(), ApiError> {
    conn.execute(
        "INSERT INTO settings (key, value) VALUES (?1, ?2)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value",
        params![key, value],
    )
    .map_err(db_err)?;
    Ok(())
}

pub fn backup_settings(conn: &Connection) -> Result<(Option<i64>, Option<String>), ApiError> {
    let share = get_setting(conn, "backup_share_id")?;
    let folder = get_setting(conn, "backup_folder")?;
    let share_id = match share {
        Some(value) => Some(value.parse::<i64>().map_err(|_| ApiError::internal())?),
        None => None,
    };
    Ok((share_id, folder))
}

/// The columns of a new resumable upload row.
pub struct NewUpload<'a> {
    pub id: &'a str,
    pub share_id: i64,
    pub directory: &'a str,
    pub filename: &'a str,
    pub total_size: i64,
    pub temp_path: &'a str,
    pub created_at: &'a str,
}

pub fn insert_upload(conn: &Connection, upload: &NewUpload<'_>) -> Result<(), ApiError> {
    conn.execute(
        "INSERT INTO uploads (id, share_id, directory, filename, total_size, received, temp_path, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, 0, ?6, ?7)",
        params![
            upload.id,
            upload.share_id,
            upload.directory,
            upload.filename,
            upload.total_size,
            upload.temp_path,
            upload.created_at
        ],
    )
    .map_err(db_err)?;
    Ok(())
}

pub fn get_upload(conn: &Connection, id: &str) -> Result<Option<UploadRecord>, ApiError> {
    conn.query_row(
        "SELECT id, share_id, directory, filename, total_size, received, temp_path
         FROM uploads WHERE id = ?1",
        params![id],
        |row| {
            Ok(UploadRecord {
                id: row.get(0)?,
                share_id: row.get(1)?,
                directory: row.get(2)?,
                filename: row.get(3)?,
                total_size: row.get(4)?,
                received: row.get(5)?,
                temp_path: row.get(6)?,
            })
        },
    )
    .optional()
    .map_err(db_err)
}

pub fn set_upload_received(conn: &Connection, id: &str, received: i64) -> Result<(), ApiError> {
    conn.execute(
        "UPDATE uploads SET received = ?1 WHERE id = ?2",
        params![received, id],
    )
    .map_err(db_err)?;
    Ok(())
}

pub fn delete_upload(conn: &Connection, id: &str) -> Result<(), ApiError> {
    conn.execute("DELETE FROM uploads WHERE id = ?1", params![id])
        .map_err(db_err)?;
    Ok(())
}

pub fn asset_path(
    conn: &Connection,
    device_id: &str,
    asset_id: &str,
) -> Result<Option<String>, ApiError> {
    conn.query_row(
        "SELECT relative_path FROM backup_assets WHERE device_id = ?1 AND asset_id = ?2",
        params![device_id, asset_id],
        |row| row.get(0),
    )
    .optional()
    .map_err(db_err)
}

pub enum AssetInsert {
    Created,
    Duplicate,
}

/// The columns of a new phone-backup asset row.
pub struct NewAsset<'a> {
    pub device_id: &'a str,
    pub device_name: &'a str,
    pub asset_id: &'a str,
    pub filename: &'a str,
    pub size: i64,
    pub taken_at: &'a str,
    pub relative_path: &'a str,
    pub share_id: i64,
    pub created_at: &'a str,
}

pub fn insert_asset(conn: &Connection, asset: &NewAsset<'_>) -> Result<AssetInsert, ApiError> {
    match conn.execute(
        "INSERT INTO backup_assets (
            device_id, device_name, asset_id, filename, size, taken_at, relative_path, share_id, created_at
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
        params![
            asset.device_id,
            asset.device_name,
            asset.asset_id,
            asset.filename,
            asset.size,
            asset.taken_at,
            asset.relative_path,
            asset.share_id,
            asset.created_at
        ],
    ) {
        Ok(_) => Ok(AssetInsert::Created),
        Err(err) if is_constraint(&err) => Ok(AssetInsert::Duplicate),
        Err(err) => Err(db_err(err)),
    }
}

pub fn list_assets(conn: &Connection) -> Result<Vec<BackupAsset>, ApiError> {
    let mut stmt = conn
        .prepare(
            "SELECT asset_id, device_id, device_name, filename, size, taken_at, relative_path
             FROM backup_assets
             ORDER BY taken_at DESC, id DESC",
        )
        .map_err(db_err)?;
    let rows = stmt
        .query_map([], |row| {
            let size: i64 = row.get(4)?;
            Ok(BackupAsset {
                asset_id: row.get(0)?,
                device_id: row.get(1)?,
                device_name: row.get(2)?,
                filename: row.get(3)?,
                size: size.max(0) as u64,
                taken_at: row.get(5)?,
                relative_path: row.get(6)?,
            })
        })
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

#[derive(Debug, Clone)]
pub struct TrashRecord {
    pub id: String,
    pub share_id: i64,
    pub original_path: String,
    pub name: String,
    pub is_dir: bool,
    pub size: i64,
    pub deleted_at: String,
}

fn trash_row(row: &rusqlite::Row) -> rusqlite::Result<TrashRecord> {
    Ok(TrashRecord {
        id: row.get(0)?,
        share_id: row.get(1)?,
        original_path: row.get(2)?,
        name: row.get(3)?,
        is_dir: row.get::<_, i64>(4)? != 0,
        size: row.get(5)?,
        deleted_at: row.get(6)?,
    })
}

const TRASH_COLUMNS: &str = "id, share_id, original_path, name, is_dir, size, deleted_at";

pub fn insert_trash(conn: &Connection, item: &TrashRecord) -> Result<(), ApiError> {
    conn.execute(
        "INSERT INTO trash_items (id, share_id, original_path, name, is_dir, size, deleted_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
        params![
            item.id,
            item.share_id,
            item.original_path,
            item.name,
            item.is_dir as i64,
            item.size,
            item.deleted_at
        ],
    )
    .map_err(db_err)?;
    Ok(())
}

pub fn get_trash(conn: &Connection, id: &str) -> Result<Option<TrashRecord>, ApiError> {
    conn.query_row(
        &format!("SELECT {TRASH_COLUMNS} FROM trash_items WHERE id = ?1"),
        params![id],
        trash_row,
    )
    .optional()
    .map_err(db_err)
}

/// Newest first.
pub fn list_trash(conn: &Connection) -> Result<Vec<TrashRecord>, ApiError> {
    let mut stmt = conn
        .prepare(&format!(
            "SELECT {TRASH_COLUMNS} FROM trash_items ORDER BY deleted_at DESC, id"
        ))
        .map_err(db_err)?;
    let rows = stmt
        .query_map([], trash_row)
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

pub fn delete_trash(conn: &Connection, id: &str) -> Result<bool, ApiError> {
    let changed = conn
        .execute("DELETE FROM trash_items WHERE id = ?1", params![id])
        .map_err(db_err)?;
    Ok(changed > 0)
}

/// Items deleted at or before `cutoff` (an RFC 3339 UTC string).
pub fn list_trash_before(conn: &Connection, cutoff: &str) -> Result<Vec<TrashRecord>, ApiError> {
    let mut stmt = conn
        .prepare(&format!(
            "SELECT {TRASH_COLUMNS} FROM trash_items WHERE deleted_at <= ?1 ORDER BY deleted_at"
        ))
        .map_err(db_err)?;
    let rows = stmt
        .query_map(params![cutoff], trash_row)
        .map_err(db_err)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(db_err)?;
    Ok(rows)
}

pub fn begin_immediate(conn: &mut Connection) -> Result<rusqlite::Transaction<'_>, ApiError> {
    conn.transaction_with_behavior(TransactionBehavior::Immediate)
        .map_err(db_err)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_db() -> (tempfile::TempDir, std::path::PathBuf) {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("hearth.db");
        (dir, path)
    }

    #[test]
    fn migrate_upgrades_an_old_database() {
        let (_dir, path) = temp_db();
        {
            let conn = Connection::open(&path).unwrap();
            conn.execute_batch(
                "CREATE TABLE users (id INTEGER PRIMARY KEY, username TEXT NOT NULL UNIQUE, password_hash TEXT NOT NULL, created_at TEXT NOT NULL);
                 CREATE TABLE sessions (token_hash TEXT PRIMARY KEY, user_id INTEGER NOT NULL, created_at TEXT NOT NULL, expires_at TEXT NOT NULL);
                 INSERT INTO users VALUES (1, 'ada', 'x', '2026-01-01T00:00:00Z');
                 INSERT INTO sessions VALUES ('old-hash', 1, '2026-01-01T00:00:00Z', '2099-01-01T00:00:00Z');
                 INSERT INTO sessions VALUES ('old-hash-2', 1, '2026-01-02T00:00:00Z', '2099-01-01T00:00:00Z');",
            )
            .unwrap();
        }
        let conn = open(&path).unwrap();
        let rows: Vec<(String, String, String)> = conn
            .prepare("SELECT id, device_name, last_seen_at FROM sessions ORDER BY created_at")
            .unwrap()
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(rows.len(), 2);
        for (id, name, seen) in &rows {
            assert_eq!(id.len(), 16);
            assert!(id.chars().all(|c| c.is_ascii_hexdigit()));
            assert_eq!(name, "Unknown device");
            assert!(!seen.is_empty());
        }
        assert_ne!(rows[0].0, rows[1].0, "ids must be unique");
        assert_eq!(
            find_session_user(&conn, "old-hash", "2026-06-01T00:00:00Z").unwrap(),
            Some((1, "ada".to_string(), "owner".to_string()))
        );
    }

    #[test]
    fn open_twice_is_harmless() {
        let (_dir, path) = temp_db();
        drop(open(&path).unwrap());
        drop(open(&path).unwrap());
    }

    fn last_seen(conn: &Connection, hash: &str) -> String {
        conn.query_row(
            "SELECT last_seen_at FROM sessions WHERE token_hash = ?1",
            [hash],
            |r| r.get(0),
        )
        .unwrap()
    }

    #[test]
    fn touch_session_is_throttled_to_once_a_minute() {
        let (_dir, path) = temp_db();
        let conn = open(&path).unwrap();
        insert_user(&conn, "ada", "x", "2026-01-01T00:00:00Z").unwrap();
        let meta = SessionMeta {
            device_name: "Pixel 8",
            user_agent: "ua",
            ip: "10.0.0.2",
        };
        insert_session(
            &conn,
            "h1",
            1,
            "2026-01-01T00:00:00Z",
            "2099-01-01T00:00:00Z",
            &meta,
        )
        .unwrap();
        assert_eq!(last_seen(&conn, "h1"), "2026-01-01T00:00:00Z");
        touch_session(&conn, "h1", "2026-01-01T00:00:10Z").unwrap();
        assert_eq!(
            last_seen(&conn, "h1"),
            "2026-01-01T00:00:00Z",
            "10 seconds later must not write"
        );
        touch_session(&conn, "h1", "2026-01-01T00:01:01Z").unwrap();
        assert_eq!(last_seen(&conn, "h1"), "2026-01-01T00:01:01Z");
    }

    #[test]
    fn new_sessions_store_their_metadata() {
        let (_dir, path) = temp_db();
        let conn = open(&path).unwrap();
        insert_user(&conn, "ada", "x", "2026-01-01T00:00:00Z").unwrap();
        let meta = SessionMeta {
            device_name: "Pixel 8",
            user_agent: "agent",
            ip: "10.0.0.2",
        };
        insert_session(
            &conn,
            "h1",
            1,
            "2026-01-01T00:00:00Z",
            "2099-01-01T00:00:00Z",
            &meta,
        )
        .unwrap();
        let (id, name, ua, ip): (String, String, String, String) = conn
            .query_row(
                "SELECT id, device_name, user_agent, ip FROM sessions WHERE token_hash = 'h1'",
                [],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)),
            )
            .unwrap();
        assert_eq!(id.len(), 16);
        assert_eq!(
            (name.as_str(), ua.as_str(), ip.as_str()),
            ("Pixel 8", "agent", "10.0.0.2")
        );
    }

    #[test]
    fn list_sessions_orders_by_last_seen_and_hides_expired() {
        let (_dir, path) = temp_db();
        let conn = open(&path).unwrap();
        insert_user(&conn, "ada", "x", "2026-01-01T00:00:00Z").unwrap();
        let meta = |n: &'static str| SessionMeta {
            device_name: n,
            user_agent: "",
            ip: "",
        };
        insert_session(
            &conn,
            "old",
            1,
            "2026-01-01T00:00:00Z",
            "2099-01-01T00:00:00Z",
            &meta("old"),
        )
        .unwrap();
        insert_session(
            &conn,
            "new",
            1,
            "2026-01-02T00:00:00Z",
            "2099-01-01T00:00:00Z",
            &meta("new"),
        )
        .unwrap();
        insert_session(
            &conn,
            "gone",
            1,
            "2026-01-03T00:00:00Z",
            "2026-02-01T00:00:00Z",
            &meta("gone"),
        )
        .unwrap();
        conn.execute(
            "UPDATE sessions SET last_seen_at = '2026-03-01T00:00:00Z' WHERE token_hash = 'old'",
            [],
        )
        .unwrap();
        let rows = list_sessions(&conn, 1, "2026-06-01T00:00:00Z").unwrap();
        let names: Vec<_> = rows.iter().map(|r| r.device_name.as_str()).collect();
        assert_eq!(
            names,
            ["old", "new"],
            "most recently seen first, expired omitted"
        );
    }

    #[test]
    fn format_system_time_survives_absurd_times() {
        let far = std::time::UNIX_EPOCH + std::time::Duration::from_secs(u64::MAX / 2);
        assert_eq!(format_system_time(far), "1970-01-01T00:00:00Z");
        let normal = std::time::UNIX_EPOCH + std::time::Duration::from_secs(1_578_657_600);
        assert_eq!(format_system_time(normal), "2020-01-10T12:00:00Z");
        let before = std::time::UNIX_EPOCH - std::time::Duration::from_secs(86_400);
        assert_eq!(format_system_time(before), "1969-12-31T00:00:00Z");
    }

    #[test]
    fn deleting_a_share_removes_its_index_rows_at_once() {
        let (_dir, path) = temp_db();
        let mut conn = open(&path).unwrap();
        let id = insert_share(&conn, "Media", "/x", true, "2026-01-01T00:00:00Z").unwrap();
        let entry = IndexEntry {
            path: "a.txt".into(),
            name: "a.txt".into(),
            parent: String::new(),
            is_dir: false,
            size: 1,
            modified_at: "2026-01-01T00:00:00Z".into(),
            kind: "doc".into(),
            body: Some("alpha".into()),
        };
        index_apply(&mut conn, id, &[entry], &[]).unwrap();
        assert_eq!(index_count(&conn).unwrap(), 1);
        assert!(delete_share(&conn, id).unwrap());
        assert_eq!(index_count(&conn).unwrap(), 0);
        let fts: i64 = conn
            .query_row("SELECT count(*) FROM file_fts", [], |r| r.get(0))
            .unwrap();
        assert_eq!(fts, 0);
    }

    #[test]
    fn deleting_a_share_removes_its_cached_hashes() {
        let (_dir, path) = temp_db();
        let mut conn = open(&path).unwrap();
        let id = insert_share(&conn, "Media", "/x", true, "2026-01-01T00:00:00Z").unwrap();
        hash_upsert(
            &mut conn,
            &[HashRow {
                share_id: id,
                path: "a.bin".into(),
                size: 2048,
                modified_at: "2026-01-01T00:00:00Z".into(),
                partial: Some("p".into()),
                full: Some("f".into()),
            }],
        )
        .unwrap();
        assert!(delete_share(&conn, id).unwrap());
        let rows: i64 = conn
            .query_row("SELECT count(*) FROM file_hash", [], |r| r.get(0))
            .unwrap();
        assert_eq!(
            rows, 0,
            "a later share that reuses this id must not inherit cached hashes"
        );
    }
}
