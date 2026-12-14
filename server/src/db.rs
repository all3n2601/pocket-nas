use std::path::Path;
use std::time::Duration;

use chrono::{DateTime, SecondsFormat, Utc};
use rusqlite::{params, Connection, OptionalExtension, TransactionBehavior};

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
"#;

pub fn now_rfc3339() -> String {
    Utc::now().to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn expires_rfc3339() -> String {
    (Utc::now() + chrono::Duration::days(30)).to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn format_system_time(time: std::time::SystemTime) -> String {
    let dt: DateTime<Utc> = time.into();
    dt.to_rfc3339_opts(SecondsFormat::Secs, true)
}

pub fn open(path: impl AsRef<Path>) -> Result<Connection, ApiError> {
    let conn = Connection::open(path).map_err(db_err)?;
    conn.busy_timeout(Duration::from_secs(5)).map_err(db_err)?;
    conn.pragma_update(None, "journal_mode", "WAL")
        .map_err(db_err)?;
    conn.pragma_update(None, "foreign_keys", "ON")
        .map_err(db_err)?;
    conn.execute_batch(SCHEMA).map_err(db_err)?;
    Ok(conn)
}

#[derive(Debug, Clone)]
pub struct UserRecord {
    pub id: i64,
    pub username: String,
    pub password_hash: String,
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
        "SELECT id, username, password_hash FROM users WHERE username = ?1",
        params![username],
        |row| {
            Ok(UserRecord {
                id: row.get(0)?,
                username: row.get(1)?,
                password_hash: row.get(2)?,
            })
        },
    )
    .optional()
    .map_err(db_err)
}

pub fn insert_session(
    conn: &Connection,
    token_hash: &str,
    user_id: i64,
    created_at: &str,
    expires_at: &str,
) -> Result<(), ApiError> {
    conn.execute(
        "INSERT INTO sessions (token_hash, user_id, created_at, expires_at) VALUES (?1, ?2, ?3, ?4)",
        params![token_hash, user_id, created_at, expires_at],
    )
    .map_err(db_err)?;
    Ok(())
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
) -> Result<Option<(i64, String)>, ApiError> {
    conn.query_row(
        "SELECT u.id, u.username
         FROM sessions s
         JOIN users u ON u.id = s.user_id
         WHERE s.token_hash = ?1 AND s.expires_at > ?2",
        params![token_hash, now],
        |row| Ok((row.get(0)?, row.get(1)?)),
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
        .prepare(
            "SELECT id, name, path, writable, created_at FROM shares ORDER BY id ASC",
        )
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

pub fn delete_share(conn: &Connection, id: i64) -> Result<bool, ApiError> {
    let n = conn
        .execute("DELETE FROM shares WHERE id = ?1", params![id])
        .map_err(db_err)?;
    Ok(n > 0)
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
        Some(value) => Some(
            value
                .parse::<i64>()
                .map_err(|_| ApiError::internal())?,
        ),
        None => None,
    };
    Ok((share_id, folder))
}

pub fn insert_upload(
    conn: &Connection,
    id: &str,
    share_id: i64,
    directory: &str,
    filename: &str,
    total_size: i64,
    temp_path: &str,
    created_at: &str,
) -> Result<(), ApiError> {
    conn.execute(
        "INSERT INTO uploads (id, share_id, directory, filename, total_size, received, temp_path, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, 0, ?6, ?7)",
        params![id, share_id, directory, filename, total_size, temp_path, created_at],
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

pub fn insert_asset(
    conn: &Connection,
    device_id: &str,
    device_name: &str,
    asset_id: &str,
    filename: &str,
    size: i64,
    taken_at: &str,
    relative_path: &str,
    share_id: i64,
    created_at: &str,
) -> Result<AssetInsert, ApiError> {
    match conn.execute(
        "INSERT INTO backup_assets (
            device_id, device_name, asset_id, filename, size, taken_at, relative_path, share_id, created_at
         ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
        params![
            device_id,
            device_name,
            asset_id,
            filename,
            size,
            taken_at,
            relative_path,
            share_id,
            created_at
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

pub fn begin_immediate(conn: &mut Connection) -> Result<rusqlite::Transaction<'_>, ApiError> {
    conn.transaction_with_behavior(TransactionBehavior::Immediate)
        .map_err(db_err)
}
