//! Database backup download and restore, end to end.

use std::path::Path;

use pocket_nas_server::build_app;

struct Running {
    base: String,
    client: reqwest::Client,
}

fn new_client() -> reqwest::Client {
    reqwest::Client::builder()
        .cookie_store(true)
        .build()
        .unwrap()
}

async fn start(data: &Path) -> Running {
    let app = build_app(data.to_path_buf());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(listener, app).await.unwrap();
    });
    Running {
        base: format!("http://{addr}"),
        client: new_client(),
    }
}

/// A server with the owner "ada" signed in.
async fn server_with_owner() -> (tempfile::TempDir, Running) {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let server = start(&dir.path().join("data")).await;
    let response = server
        .client
        .post(format!("{}/api/v1/setup", server.base))
        .json(&serde_json::json!({
            "username": "ada",
            "password": "correct horse",
            "shares": [{ "name": "Media", "path": share, "writable": true }],
            "backup": { "share_path": share, "folder": "Camera" }
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 201);
    (dir, server)
}

async fn member_client(server: &Running) -> reqwest::Client {
    let made = server
        .client
        .post(format!("{}/api/v1/users", server.base))
        .json(
            &serde_json::json!({ "username": "bob", "password": "password123", "role": "member" }),
        )
        .send()
        .await
        .unwrap();
    assert_eq!(made.status(), 201);
    let client = new_client();
    let login = client
        .post(format!("{}/api/v1/login", server.base))
        .json(&serde_json::json!({ "username": "bob", "password": "password123" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    client
}

fn backup_url(server: &Running) -> String {
    format!("{}/api/v1/system/backup", server.base)
}

fn contains(haystack: &[u8], needle: &str) -> bool {
    !needle.is_empty()
        && haystack
            .windows(needle.len())
            .any(|w| w == needle.as_bytes())
}

fn open_readonly(path: &Path) -> rusqlite::Connection {
    rusqlite::Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).unwrap()
}

#[tokio::test]
async fn admin_downloads_a_valid_sqlite_snapshot_without_logins_or_the_assistant_key() {
    let (dir, server) = server_with_owner().await;

    // Store an assistant key so the backup has something it must not leak.
    let put = server
        .client
        .put(format!("{}/api/v1/ai/settings", server.base))
        .json(&serde_json::json!({ "provider": "openai", "model": "gpt-4o-mini", "api_key": "sk-test-VERY-SECRET-KEY" }))
        .send()
        .await
        .unwrap();
    assert_eq!(put.status(), 200, "{}", put.text().await.unwrap());
    let live = open_readonly(&dir.path().join("data").join("hearth.db"));
    let stored: String = live
        .query_row(
            "SELECT value FROM settings WHERE key = 'ai_api_key_enc'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert!(!stored.is_empty());
    drop(live);

    let response = server.client.get(backup_url(&server)).send().await.unwrap();
    assert_eq!(response.status(), 200);
    let headers = response.headers().clone();
    assert_eq!(headers["content-type"], "application/vnd.sqlite3");
    assert_eq!(headers["cache-control"], "no-store");
    let disposition = headers["content-disposition"].to_str().unwrap().to_string();
    assert!(
        disposition.starts_with("attachment; filename=\"pocket-nas-backup-")
            && disposition.ends_with(".db\""),
        "{disposition}"
    );
    let length: usize = headers["content-length"].to_str().unwrap().parse().unwrap();
    let bytes = response.bytes().await.unwrap();
    assert_eq!(bytes.len(), length);
    assert!(bytes.starts_with(b"SQLite format 3\0"));

    let file = dir.path().join("downloaded.db");
    std::fs::write(&file, &bytes).unwrap();
    let snap = open_readonly(&file);
    let check: String = snap
        .query_row("PRAGMA integrity_check", [], |r| r.get(0))
        .unwrap();
    assert_eq!(check, "ok");
    let (name, role): (String, String) = snap
        .query_row("SELECT username, role FROM users", [], |r| {
            Ok((r.get(0)?, r.get(1)?))
        })
        .unwrap();
    assert_eq!((name.as_str(), role.as_str()), ("ada", "owner"));
    let shares: i64 = snap
        .query_row("SELECT count(*) FROM shares", [], |r| r.get(0))
        .unwrap();
    assert_eq!(shares, 1);
    let sessions: i64 = snap
        .query_row("SELECT count(*) FROM sessions", [], |r| r.get(0))
        .unwrap();
    assert_eq!(sessions, 0, "no sign-in tokens in a backup");
    let key: String = snap
        .query_row(
            "SELECT value FROM settings WHERE key = 'ai_api_key_enc'",
            [],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(key, "");
    assert!(!contains(&bytes, "sk-test-VERY-SECRET-KEY"));
    assert!(
        !contains(&bytes, &stored),
        "the encrypted assistant key must not be in the download"
    );

    // The key file that decrypts it is not part of the database, and not part of a download.
    assert!(dir.path().join("data").join(".hearth-ai-key").exists());

    // The temporary copy is gone once the response is done.
    let backups = dir.path().join("data").join("backups");
    for _ in 0..40 {
        let leftovers = std::fs::read_dir(&backups)
            .map(|d| d.flatten().count())
            .unwrap_or(0);
        if leftovers == 0 {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    panic!(
        "snapshot temp file was not removed: {:?}",
        std::fs::read_dir(&backups)
            .unwrap()
            .flatten()
            .map(|e| e.path())
            .collect::<Vec<_>>()
    );
}

#[tokio::test]
async fn members_and_strangers_cannot_download_or_inspect_backups() {
    let (_dir, server) = server_with_owner().await;
    let bob = member_client(&server).await;

    assert_eq!(
        bob.get(backup_url(&server)).send().await.unwrap().status(),
        403
    );
    assert_eq!(
        bob.get(format!("{}/status", backup_url(&server)))
            .send()
            .await
            .unwrap()
            .status(),
        403
    );

    let stranger = new_client();
    assert_eq!(
        stranger
            .get(backup_url(&server))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
    assert_eq!(
        stranger
            .get(format!("{}/status", backup_url(&server)))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );

    // Refused requests do not use up the owner's turn.
    assert_eq!(
        server
            .client
            .get(backup_url(&server))
            .send()
            .await
            .unwrap()
            .status(),
        200
    );
}

#[tokio::test]
async fn downloads_are_rate_limited() {
    let (_dir, server) = server_with_owner().await;
    let first = server.client.get(backup_url(&server)).send().await.unwrap();
    assert_eq!(first.status(), 200);
    first.bytes().await.unwrap();

    let second = server.client.get(backup_url(&server)).send().await.unwrap();
    assert_eq!(second.status(), 429);
    let wait: u64 = second.headers()["retry-after"]
        .to_str()
        .unwrap()
        .parse()
        .unwrap();
    assert!((1..=30).contains(&wait));
}

#[tokio::test]
async fn status_reports_the_automatic_backup_setup() {
    let (dir, server) = server_with_owner().await;
    let status: serde_json::Value = server
        .client
        .get(format!("{}/status", backup_url(&server)))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(status["automatic_enabled"], true);
    assert_eq!(status["keep"], 7);
    assert_eq!(status["automatic_count"], 0);
    assert!(status["last_automatic_at"].is_null());
    assert_eq!(
        status["directory"],
        dir.path()
            .join("data")
            .join("backups")
            .to_string_lossy()
            .as_ref()
    );
}

#[tokio::test]
async fn a_downloaded_backup_restores_into_a_working_server() {
    let (_dir, server) = server_with_owner().await;
    let bytes = server
        .client
        .get(backup_url(&server))
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();

    let other = tempfile::tempdir().unwrap();
    let backup_file = other.path().join("downloaded.db");
    std::fs::write(&backup_file, &bytes).unwrap();
    let data = other.path().join("data");
    pocket_nas_server::restore_database(&data, &backup_file, chrono::Utc::now()).unwrap();

    let restored = start(&data).await;
    // The old browser session is not carried over...
    let me = server
        .client
        .get(format!("{}/api/v1/me", restored.base))
        .send()
        .await
        .unwrap();
    assert_eq!(me.status(), 401);
    // ...but the account and its password are.
    let login = restored
        .client
        .post(format!("{}/api/v1/login", restored.base))
        .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    let shares: serde_json::Value = restored
        .client
        .get(format!("{}/api/v1/shares", restored.base))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(shares.as_array().unwrap().len(), 1);
}

/// Agent (MCP) tokens and share link tokens are credentials. A backup is downloaded and often
/// kept in a cloud folder, so neither may be in it.
#[tokio::test]
async fn downloaded_backup_has_no_agent_tokens_and_no_share_link_tokens() {
    let (dir, server) = server_with_owner().await;

    let enable = server
        .client
        .put(format!("{}/api/v1/mcp/settings", server.base))
        .json(&serde_json::json!({ "enabled": true }))
        .send()
        .await
        .unwrap();
    assert!(enable.status().is_success(), "{}", enable.status());
    let created = server
        .client
        .post(format!("{}/api/v1/mcp/tokens", server.base))
        .json(&serde_json::json!({ "name": "agent", "share_ids": [1], "access": "read" }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let agent_token = created.json::<serde_json::Value>().await.unwrap()["token"]
        .as_str()
        .unwrap()
        .to_string();

    std::fs::write(dir.path().join("share").join("a.txt"), "hello").unwrap();
    let link = server
        .client
        .post(format!("{}/api/v1/share-links", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "a.txt", "mode": "download" }))
        .send()
        .await
        .unwrap();
    assert!(link.status().is_success(), "{}", link.status());
    let link_token = link.json::<serde_json::Value>().await.unwrap()["token"]
        .as_str()
        .unwrap()
        .to_string();

    let live = open_readonly(&dir.path().join("data").join("hearth.db"));
    let tokens: i64 = live
        .query_row("SELECT count(*) FROM mcp_tokens", [], |r| r.get(0))
        .unwrap();
    let links: i64 = live
        .query_row("SELECT count(*) FROM share_links", [], |r| r.get(0))
        .unwrap();
    assert_eq!((tokens, links), (1, 1), "the live database has both");
    drop(live);

    let bytes = server
        .client
        .get(backup_url(&server))
        .send()
        .await
        .unwrap()
        .bytes()
        .await
        .unwrap();
    let file = dir.path().join("downloaded.db");
    std::fs::write(&file, &bytes).unwrap();
    let snap = open_readonly(&file);
    let tokens: i64 = snap
        .query_row("SELECT count(*) FROM mcp_tokens", [], |r| r.get(0))
        .unwrap();
    let links: i64 = snap
        .query_row("SELECT count(*) FROM share_links", [], |r| r.get(0))
        .unwrap();
    assert_eq!((tokens, links), (0, 0));
    assert!(
        !contains(&bytes, &link_token),
        "share link token leaked into the download"
    );
    assert!(
        !contains(&bytes, &agent_token),
        "agent token leaked into the download"
    );
}
