//! Agent access (MCP): `/mcp` and the admin API behind Settings → Agent access.

use std::path::{Path, PathBuf};

use pocket_nas_server::build_app;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

struct Env {
    dir: tempfile::TempDir,
    base: String,
    /// Signed in as the owner, with cookies.
    admin: reqwest::Client,
    /// No cookies, no credentials.
    plain: reqwest::Client,
}

impl Env {
    fn media(&self) -> PathBuf {
        self.dir.path().join("media")
    }
    fn private(&self) -> PathBuf {
        self.dir.path().join("private")
    }
    fn data(&self) -> PathBuf {
        self.dir.path().join("data")
    }
    fn url(&self, path: &str) -> String {
        format!("{}{path}", self.base)
    }
}

/// Two shares: `Media` (id 1) and `Private` (id 2), both writable.
async fn env() -> Env {
    let dir = tempfile::tempdir().unwrap();
    let media = dir.path().join("media");
    let private = dir.path().join("private");
    std::fs::create_dir_all(media.join("docs")).unwrap();
    std::fs::create_dir_all(&private).unwrap();
    std::fs::write(media.join("hello.txt"), "hello from the nas\n").unwrap();
    std::fs::write(media.join("docs/notes.md"), "quarterly needle report\n").unwrap();
    std::fs::write(private.join("diary.txt"), "dear diary, secret").unwrap();
    std::fs::write(dir.path().join("outside.txt"), "outside the share").unwrap();

    let app = build_app(dir.path().join("data"));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move {
        axum::serve(
            listener,
            app.into_make_service_with_connect_info::<std::net::SocketAddr>(),
        )
        .await
        .unwrap();
    });
    let env = Env {
        dir,
        base: format!("http://{addr}"),
        admin: reqwest::Client::builder()
            .cookie_store(true)
            .build()
            .unwrap(),
        plain: reqwest::Client::new(),
    };
    let setup = env
        .admin
        .post(env.url("/api/v1/setup"))
        .json(&json!({
            "username": "ada", "password": "correct horse",
            "shares": [{ "name": "Media", "path": env.media(), "writable": true }],
            "backup": { "share_path": env.media(), "folder": "Camera" }
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(setup.status(), 201);
    let private = env
        .admin
        .post(env.url("/api/v1/shares"))
        .json(&json!({ "name": "Private", "path": env.private(), "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(private.status(), 201);
    env
}

async fn set_enabled(env: &Env, enabled: bool) {
    let response = env
        .admin
        .put(env.url("/api/v1/mcp/settings"))
        .json(&json!({ "enabled": enabled }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
}

async fn create_token_raw(env: &Env, body: Value) -> reqwest::Response {
    env.admin
        .post(env.url("/api/v1/mcp/tokens"))
        .json(&body)
        .send()
        .await
        .unwrap()
}

async fn token_for(env: &Env, name: &str, shares: &[i64], access: &str) -> String {
    let response = create_token_raw(
        env,
        json!({ "name": name, "share_ids": shares, "access": access }),
    )
    .await;
    assert_eq!(response.status(), 201);
    response.json::<Value>().await.unwrap()["token"]
        .as_str()
        .unwrap()
        .to_string()
}

/// A fresh environment with agent access on and a read token for Media.
async fn ready() -> (Env, String) {
    let env = env().await;
    set_enabled(&env, true).await;
    let token = token_for(&env, "reader", &[1], "read").await;
    (env, token)
}

async fn post(
    env: &Env,
    token: Option<&str>,
    headers: &[(&str, &str)],
    body: &Value,
) -> reqwest::Response {
    let mut request = env.plain.post(env.url("/mcp")).json(body);
    if let Some(token) = token {
        request = request.bearer_auth(token);
    }
    for (name, value) in headers {
        request = request.header(*name, *value);
    }
    request.send().await.unwrap()
}

async fn rpc(env: &Env, token: &str, method: &str, params: Value) -> Value {
    let response = post(
        env,
        Some(token),
        &[],
        &json!({ "jsonrpc": "2.0", "id": 1, "method": method, "params": params }),
    )
    .await;
    assert_eq!(response.status(), 200, "{method}");
    response.json().await.unwrap()
}

/// Calls a tool. `Ok` is the parsed JSON of a successful result, `Err` the error text.
async fn call(env: &Env, token: &str, name: &str, args: Value) -> Result<Value, String> {
    let reply = rpc(
        env,
        token,
        "tools/call",
        json!({ "name": name, "arguments": args }),
    )
    .await;
    let result = &reply["result"];
    assert!(result.is_object(), "no result: {reply}");
    let text = result["content"][0]["text"].as_str().unwrap().to_string();
    if result["isError"] == true {
        Err(text)
    } else {
        Ok(serde_json::from_str(&text).unwrap())
    }
}

fn tool_names(reply: &Value) -> Vec<String> {
    reply["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap().to_string())
        .collect()
}

fn trash_entries(share: &Path) -> usize {
    std::fs::read_dir(share.join(".hearth-trash"))
        .map(|rd| rd.count())
        .unwrap_or(0)
}

fn db_path(env: &Env) -> PathBuf {
    env.data().join("hearth.db")
}

#[tokio::test]
async fn off_by_default_returns_404_for_everything() {
    let env = env().await;
    let token = {
        // Tokens can be prepared while the endpoint is off, but they do nothing yet.
        token_for(&env, "early", &[1], "read").await
    };
    let settings = env
        .admin
        .get(env.url("/api/v1/mcp/settings"))
        .send()
        .await
        .unwrap();
    assert_eq!(settings.json::<Value>().await.unwrap()["enabled"], false);

    let ping = json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" });
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 404);
    assert_eq!(post(&env, None, &[], &ping).await.status(), 404);
    assert_eq!(
        env.plain
            .get(env.url("/mcp"))
            .send()
            .await
            .unwrap()
            .status(),
        404
    );

    set_enabled(&env, true).await;
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 200);
    assert_eq!(
        env.plain
            .get(env.url("/mcp"))
            .bearer_auth(&token)
            .send()
            .await
            .unwrap()
            .status(),
        405
    );

    set_enabled(&env, false).await;
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 404);
}

#[tokio::test]
async fn missing_wrong_expired_and_revoked_tokens_get_401() {
    let (env, token) = ready().await;
    let ping = json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" });

    let none = post(&env, None, &[], &ping).await;
    assert_eq!(none.status(), 401);
    assert!(none
        .headers()
        .get("www-authenticate")
        .unwrap()
        .to_str()
        .unwrap()
        .starts_with("Bearer"));
    assert_eq!(
        post(&env, Some("pnmcp_nothing"), &[], &ping).await.status(),
        401
    );
    assert_eq!(
        post(&env, Some(&format!("pnmcp_{}", "0".repeat(64))), &[], &ping)
            .await
            .status(),
        401
    );

    // A signed-in user's session token is not an agent token.
    let login = env
        .plain
        .post(env.url("/api/v1/login"))
        .json(&json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    assert_eq!(
        post(&env, Some(login["token"].as_str().unwrap()), &[], &ping)
            .await
            .status(),
        401
    );
    // Nor does the session cookie authenticate it.
    let cookie_only = env
        .admin
        .post(env.url("/mcp"))
        .json(&ping)
        .send()
        .await
        .unwrap();
    assert_eq!(cookie_only.status(), 401);

    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 200);

    // Expired.
    let expiring = create_token_raw(
        &env,
        json!({ "name": "short", "share_ids": [1], "expires_in_days": 1 }),
    )
    .await;
    let expiring = expiring.json::<Value>().await.unwrap();
    assert!(expiring["expires_at"].is_string());
    let short = expiring["token"].as_str().unwrap().to_string();
    assert_eq!(post(&env, Some(&short), &[], &ping).await.status(), 200);
    let conn = rusqlite::Connection::open(db_path(&env)).unwrap();
    conn.execute(
        "UPDATE mcp_tokens SET expires_at = '2000-01-01T00:00:00Z' WHERE name = 'short'",
        [],
    )
    .unwrap();
    assert_eq!(post(&env, Some(&short), &[], &ping).await.status(), 401);

    // Revoked.
    let list = env
        .admin
        .get(env.url("/api/v1/mcp/tokens"))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    let id = list["tokens"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["name"] == "reader")
        .unwrap()["id"]
        .as_str()
        .unwrap()
        .to_string();
    let revoke = env
        .admin
        .delete(env.url(&format!("/api/v1/mcp/tokens/{id}")))
        .send()
        .await
        .unwrap();
    assert_eq!(revoke.status(), 204);
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 401);
    let again = env
        .admin
        .delete(env.url(&format!("/api/v1/mcp/tokens/{id}")))
        .send()
        .await
        .unwrap();
    assert_eq!(again.status(), 404);
}

#[tokio::test]
async fn tokens_are_hashed_shown_once_and_record_use() {
    let (env, token) = ready().await;
    assert!(token.starts_with("pnmcp_"));

    let conn = rusqlite::Connection::open(db_path(&env)).unwrap();
    let (stored_hash, share_ids): (String, String) = conn
        .query_row(
            "SELECT token_hash, share_ids FROM mcp_tokens WHERE name = 'reader'",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .unwrap();
    assert_eq!(stored_hash, hex::encode(Sha256::digest(token.as_bytes())));
    assert_eq!(share_ids, "[1]");
    let raw_anywhere: i64 = conn
        .query_row(
            "SELECT count(*) FROM mcp_tokens WHERE id = ?1 OR name = ?1 OR token_hash = ?1 OR share_ids = ?1 OR created_by = ?1",
            [&token],
            |r| r.get(0),
        )
        .unwrap();
    assert_eq!(raw_anywhere, 0);

    let list = env
        .admin
        .get(env.url("/api/v1/mcp/tokens"))
        .send()
        .await
        .unwrap()
        .text()
        .await
        .unwrap();
    assert!(
        !list.contains(&token) && !list.contains("token_hash"),
        "{list}"
    );
    let list: Value = serde_json::from_str(&list).unwrap();
    assert!(list["tokens"][0]["last_used_at"].is_null());

    rpc(&env, &token, "ping", json!({})).await;
    let list = env
        .admin
        .get(env.url("/api/v1/mcp/tokens"))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    let row = &list["tokens"][0];
    assert!(row["last_used_at"].is_string());
    assert_eq!(row["last_used_ip"], "127.0.0.1");
    assert_eq!(row["shares"], json!([{ "id": 1, "name": "Media" }]));
    assert_eq!(row["access"], "read");
}

#[tokio::test]
async fn token_creation_is_validated() {
    let env = env().await;
    for body in [
        json!({ "name": "", "share_ids": [1] }),
        json!({ "name": "x", "share_ids": [99] }),
        json!({ "name": "x", "share_ids": [1], "access": "admin" }),
        json!({ "name": "x", "share_ids": [1], "expires_in_days": 0 }),
        json!({ "name": "x", "share_ids": [1], "expires_in_days": 99999 }),
        json!({ "name": "bad\nname", "share_ids": [1] }),
    ] {
        assert_eq!(
            create_token_raw(&env, body.clone()).await.status(),
            400,
            "{body}"
        );
    }
    // Defaults: no shares, read access.
    let ok = create_token_raw(&env, json!({ "name": "defaults" })).await;
    assert_eq!(ok.status(), 201);
    let ok = ok.json::<Value>().await.unwrap();
    assert_eq!(ok["access"], "read");
    assert_eq!(ok["shares"], json!([]));
    assert!(ok["expires_at"].is_null());
    assert_eq!(
        create_token_raw(&env, json!({ "name": "DEFAULTS" }))
            .await
            .status(),
        409
    );
}

#[tokio::test]
async fn only_admins_manage_agent_access() {
    let env = env().await;
    let make = env
        .admin
        .post(env.url("/api/v1/users"))
        .json(&json!({ "username": "bob", "password": "bobs password", "role": "member" }))
        .send()
        .await
        .unwrap();
    assert!(make.status().is_success());
    let bob = reqwest::Client::builder()
        .cookie_store(true)
        .build()
        .unwrap();
    let login = bob
        .post(env.url("/api/v1/login"))
        .json(&json!({ "username": "bob", "password": "bobs password" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    assert_eq!(
        bob.get(env.url("/api/v1/mcp/settings"))
            .send()
            .await
            .unwrap()
            .status(),
        403
    );
    assert_eq!(
        bob.put(env.url("/api/v1/mcp/settings"))
            .json(&json!({ "enabled": true }))
            .send()
            .await
            .unwrap()
            .status(),
        403
    );
    assert_eq!(
        bob.get(env.url("/api/v1/mcp/tokens"))
            .send()
            .await
            .unwrap()
            .status(),
        403
    );
    assert_eq!(
        bob.post(env.url("/api/v1/mcp/tokens"))
            .json(&json!({ "name": "x" }))
            .send()
            .await
            .unwrap()
            .status(),
        403
    );
    // And nobody signed out.
    assert_eq!(
        env.plain
            .get(env.url("/api/v1/mcp/settings"))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
    assert_eq!(
        env.plain
            .get(env.url("/api/v1/mcp/tokens"))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
}

#[tokio::test]
async fn agent_tokens_do_not_work_on_the_http_api() {
    let (env, token) = ready().await;
    for path in [
        "/api/v1/me",
        "/api/v1/shares",
        "/api/v1/shares/1/files",
        "/api/v1/search?q=hello",
        "/api/v1/mcp/tokens",
        "/api/v1/mcp/settings",
    ] {
        let response = env
            .plain
            .get(env.url(path))
            .bearer_auth(&token)
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 401, "{path}");
    }
    let delete = env
        .plain
        .delete(env.url("/api/v1/shares/1/files"))
        .query(&[("path", "hello.txt")])
        .bearer_auth(&token)
        .send()
        .await
        .unwrap();
    assert_eq!(delete.status(), 401);
    assert!(env.media().join("hello.txt").exists());
}

#[tokio::test]
async fn a_token_sees_only_its_own_shares() {
    let (env, token) = ready().await;
    let rescan = env
        .admin
        .post(env.url("/api/v1/index/rescan"))
        .send()
        .await
        .unwrap();
    assert_eq!(rescan.status(), 200);

    let shares = call(&env, &token, "list_shares", json!({})).await.unwrap();
    assert_eq!(shares["shares"].as_array().unwrap().len(), 1);
    assert_eq!(shares["shares"][0]["name"], "Media");
    assert_eq!(shares["shares"][0]["access"], "read");

    for which in [json!("Private"), json!("private"), json!(2), json!("2")] {
        for (tool, args) in [
            ("list_files", json!({ "share": which })),
            (
                "get_file_info",
                json!({ "share": which, "path": "diary.txt" }),
            ),
            (
                "read_text_file",
                json!({ "share": which, "path": "diary.txt" }),
            ),
            ("search_files", json!({ "share": which, "query": "diary" })),
            ("storage_summary", json!({ "share": which })),
        ] {
            let error = call(&env, &token, tool, args).await.unwrap_err();
            assert_eq!(error, "share not found", "{tool} {which}");
        }
    }
    // Searching without naming a share never reaches into the other one.
    let hits = call(&env, &token, "search_files", json!({ "query": "diary" }))
        .await
        .unwrap();
    assert_eq!(hits["results"], json!([]));
    let hits = call(&env, &token, "search_files", json!({ "query": "needle" }))
        .await
        .unwrap();
    assert_eq!(hits["results"].as_array().unwrap().len(), 1);
    assert_eq!(hits["results"][0]["share"], "Media");
    assert_eq!(hits["results"][0]["path"], "docs/notes.md");
    let summary = call(&env, &token, "storage_summary", json!({}))
        .await
        .unwrap();
    assert_eq!(summary["shares"].as_array().unwrap().len(), 1);
    assert_eq!(summary["total_files"], 2);

    // A token with no shares sees nothing at all.
    let empty = token_for(&env, "nothing", &[], "read").await;
    assert_eq!(
        call(&env, &empty, "list_shares", json!({})).await.unwrap()["shares"],
        json!([])
    );
    assert_eq!(
        call(&env, &empty, "list_files", json!({ "share": "Media" }))
            .await
            .unwrap_err(),
        "share not found"
    );
}

#[tokio::test]
async fn a_deleted_share_id_that_is_reused_does_not_inherit_access() {
    let env = env().await;
    set_enabled(&env, true).await;
    let token = token_for(&env, "private-only", &[2], "read-write").await;
    assert_eq!(
        call(&env, &token, "list_shares", json!({})).await.unwrap()["shares"][0]["name"],
        "Private"
    );

    assert_eq!(
        env.admin
            .delete(env.url("/api/v1/shares/2"))
            .send()
            .await
            .unwrap()
            .status(),
        204
    );
    let other = env.dir.path().join("other");
    std::fs::create_dir_all(&other).unwrap();
    std::fs::write(other.join("new.txt"), "new share").unwrap();
    let created = env
        .admin
        .post(env.url("/api/v1/shares"))
        .json(&json!({ "name": "Other", "path": other, "writable": true }))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    assert_eq!(
        created["id"], 2,
        "SQLite reuses the id, which is the case under test"
    );
    assert_eq!(
        call(&env, &token, "list_shares", json!({})).await.unwrap()["shares"],
        json!([])
    );
    assert_eq!(
        call(&env, &token, "list_files", json!({ "share": "Other" }))
            .await
            .unwrap_err(),
        "share not found"
    );
    assert_eq!(
        call(
            &env,
            &token,
            "write_text_file",
            json!({ "share": 2, "path": "x.txt", "content": "x" })
        )
        .await
        .unwrap_err(),
        "share not found"
    );
    assert!(!other.join("x.txt").exists());
}

#[tokio::test]
async fn read_tokens_cannot_use_write_tools() {
    let (env, token) = ready().await;
    let listed = rpc(&env, &token, "tools/list", json!({})).await;
    assert_eq!(
        tool_names(&listed),
        [
            "list_shares",
            "list_files",
            "get_file_info",
            "search_files",
            "read_text_file",
            "storage_summary"
        ]
    );
    for (tool, args) in [
        (
            "create_folder",
            json!({ "share": "Media", "path": "newdir" }),
        ),
        (
            "write_text_file",
            json!({ "share": "Media", "path": "new.txt", "content": "x" }),
        ),
        (
            "write_text_file",
            json!({ "share": "Media", "path": "hello.txt", "content": "x", "overwrite": true }),
        ),
        (
            "move_file",
            json!({ "share": "Media", "from": "hello.txt", "to": "moved.txt" }),
        ),
        (
            "trash_file",
            json!({ "share": "Media", "path": "hello.txt" }),
        ),
    ] {
        let error = call(&env, &token, tool, args).await.unwrap_err();
        assert_eq!(error, "this token is read-only", "{tool}");
    }
    assert!(env.media().join("hello.txt").exists());
    assert_eq!(
        std::fs::read_to_string(env.media().join("hello.txt")).unwrap(),
        "hello from the nas\n"
    );
    assert!(
        !env.media().join("newdir").exists()
            && !env.media().join("new.txt").exists()
            && !env.media().join("moved.txt").exists()
    );
    assert_eq!(trash_entries(&env.media()), 0);
}

#[tokio::test]
async fn read_write_tools_create_overwrite_move_and_trash() {
    let env = env().await;
    set_enabled(&env, true).await;
    let token = token_for(&env, "organiser", &[1], "read-write").await;

    let listed = rpc(&env, &token, "tools/list", json!({})).await;
    let names = tool_names(&listed);
    for expected in [
        "create_folder",
        "write_text_file",
        "move_file",
        "trash_file",
    ] {
        assert!(names.iter().any(|n| n == expected), "{expected}");
    }
    assert!(
        !names
            .iter()
            .any(|n| n.contains("delete") || n.contains("remove")),
        "{names:?}"
    );
    assert_eq!(
        call(&env, &token, "list_shares", json!({})).await.unwrap()["shares"][0]["access"],
        "read-write"
    );

    call(
        &env,
        &token,
        "create_folder",
        json!({ "share": "Media", "path": "reports/2026" }),
    )
    .await
    .unwrap();
    assert!(env.media().join("reports/2026").is_dir());
    assert_eq!(
        call(
            &env,
            &token,
            "create_folder",
            json!({ "share": "Media", "path": "reports" })
        )
        .await
        .unwrap_err(),
        "already exists"
    );

    let made = call(
        &env,
        &token,
        "write_text_file",
        json!({ "share": "Media", "path": "reports/2026/a.txt", "content": "first" }),
    )
    .await
    .unwrap();
    assert_eq!(made["created"], true);
    // No overwrite unless asked.
    let refused = call(
        &env,
        &token,
        "write_text_file",
        json!({ "share": "Media", "path": "reports/2026/a.txt", "content": "second" }),
    )
    .await
    .unwrap_err();
    assert!(refused.starts_with("file exists"), "{refused}");
    assert_eq!(
        std::fs::read_to_string(env.media().join("reports/2026/a.txt")).unwrap(),
        "first"
    );
    // The parent folder has to exist.
    assert!(call(
        &env,
        &token,
        "write_text_file",
        json!({ "share": "Media", "path": "nope/b.txt", "content": "x" })
    )
    .await
    .is_err());
    assert!(!env.media().join("nope").exists());

    // An explicit overwrite saves the old content as a version first.
    let replaced = call(&env, &token, "write_text_file", json!({ "share": "Media", "path": "reports/2026/a.txt", "content": "second", "overwrite": true })).await.unwrap();
    assert_eq!(replaced["created"], false);
    assert_eq!(
        std::fs::read_to_string(env.media().join("reports/2026/a.txt")).unwrap(),
        "second"
    );
    let versions = env
        .admin
        .get(env.url("/api/v1/versions"))
        .query(&[("share_id", "1"), ("path", "reports/2026/a.txt")])
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    assert_eq!(versions["versions"].as_array().unwrap().len(), 1);
    assert_eq!(
        versions["versions"][0]["id"],
        replaced["previous_version_id"]
    );
    let leftovers: Vec<_> = std::fs::read_dir(env.media().join("reports/2026"))
        .unwrap()
        .map(|e| e.unwrap().file_name())
        .collect();
    assert_eq!(
        leftovers.len(),
        1,
        "no temp file left behind: {leftovers:?}"
    );

    // Too big, or not text.
    assert!(call(
        &env,
        &token,
        "write_text_file",
        json!({ "share": "Media", "path": "big.txt", "content": "x".repeat(262_145) })
    )
    .await
    .is_err());
    assert!(call(
        &env,
        &token,
        "write_text_file",
        json!({ "share": "Media", "path": "nul.txt", "content": "a\u{0}b" })
    )
    .await
    .is_err());
    assert!(!env.media().join("big.txt").exists() && !env.media().join("nul.txt").exists());

    // Move and rename.
    call(
        &env,
        &token,
        "move_file",
        json!({ "share": "Media", "from": "reports/2026/a.txt", "to": "reports/renamed.txt" }),
    )
    .await
    .unwrap();
    assert!(
        !env.media().join("reports/2026/a.txt").exists()
            && env.media().join("reports/renamed.txt").exists()
    );
    assert_eq!(
        call(
            &env,
            &token,
            "move_file",
            json!({ "share": "Media", "from": "hello.txt", "to": "reports/renamed.txt" })
        )
        .await
        .unwrap_err(),
        "destination exists"
    );
    assert!(
        call(
            &env,
            &token,
            "move_file",
            json!({ "share": "Media", "from": "reports", "to": "reports/2026/inside" })
        )
        .await
        .is_err(),
        "a folder cannot go inside itself"
    );
    assert!(
        call(
            &env,
            &token,
            "move_file",
            json!({ "share": "Media", "from": "", "to": "x" })
        )
        .await
        .is_err(),
        "the share root cannot move"
    );
    assert!(env.media().join("hello.txt").exists());

    // Trash: the file leaves the folder and shows up in the trash, restorable.
    call(
        &env,
        &token,
        "trash_file",
        json!({ "share": "Media", "path": "hello.txt" }),
    )
    .await
    .unwrap();
    assert!(!env.media().join("hello.txt").exists());
    assert_eq!(trash_entries(&env.media()), 1);
    let trash = env
        .admin
        .get(env.url("/api/v1/trash"))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    assert_eq!(trash["items"][0]["original_path"], "hello.txt");
    let id = trash["items"][0]["id"].as_str().unwrap().to_string();
    let restored = env
        .admin
        .post(env.url(&format!("/api/v1/trash/{id}/restore")))
        .send()
        .await
        .unwrap();
    assert_eq!(restored.status(), 200);
    assert_eq!(
        std::fs::read_to_string(env.media().join("hello.txt")).unwrap(),
        "hello from the nas\n"
    );
    assert!(
        call(
            &env,
            &token,
            "trash_file",
            json!({ "share": "Media", "path": "" })
        )
        .await
        .is_err(),
        "the share root cannot be trashed"
    );

    // Every change is in the activity log under the token's name.
    let activity = env
        .admin
        .get(env.url("/api/v1/activity"))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    let mine: Vec<(String, String)> = activity["events"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|e| e["actor"] == "mcp:organiser")
        .map(|e| {
            (
                e["action"].as_str().unwrap().to_string(),
                e["target"].as_str().unwrap().to_string(),
            )
        })
        .collect();
    for (action, target) in [
        ("mkdir", "Media/reports/2026"),
        ("write", "Media/reports/2026/a.txt"),
        ("snapshot", "Media/reports/2026/a.txt"),
        ("move", "Media/reports/2026/a.txt"),
        ("trash", "Media/hello.txt"),
    ] {
        assert!(
            mine.iter().any(|(a, t)| a == action && t == target),
            "missing {action} {target} in {mine:?}"
        );
    }
}

#[tokio::test]
async fn write_tools_respect_share_allowlist_and_read_only_shares() {
    let env = env().await;
    set_enabled(&env, true).await;
    let token = token_for(&env, "writer", &[1], "read-write").await;
    // Private is writable, but this token was not given it.
    assert_eq!(
        call(
            &env,
            &token,
            "write_text_file",
            json!({ "share": "Private", "path": "x.txt", "content": "x" })
        )
        .await
        .unwrap_err(),
        "share not found"
    );
    assert_eq!(
        call(
            &env,
            &token,
            "trash_file",
            json!({ "share": "Private", "path": "diary.txt" })
        )
        .await
        .unwrap_err(),
        "share not found"
    );
    assert!(env.private().join("diary.txt").exists() && !env.private().join("x.txt").exists());

    // The share itself becomes read-only: the token cannot write there either.
    let patch = env
        .admin
        .patch(env.url("/api/v1/shares/1"))
        .json(&json!({ "writable": false }))
        .send()
        .await
        .unwrap();
    assert_eq!(patch.status(), 200);
    assert_eq!(
        call(
            &env,
            &token,
            "write_text_file",
            json!({ "share": "Media", "path": "x.txt", "content": "x" })
        )
        .await
        .unwrap_err(),
        "share is read-only"
    );
    assert_eq!(
        call(
            &env,
            &token,
            "trash_file",
            json!({ "share": "Media", "path": "hello.txt" })
        )
        .await
        .unwrap_err(),
        "share is read-only"
    );
    assert_eq!(
        call(&env, &token, "list_shares", json!({})).await.unwrap()["shares"][0]["access"],
        "read"
    );
    assert!(
        call(&env, &token, "list_files", json!({ "share": "Media" }))
            .await
            .is_ok()
    );
}

#[tokio::test]
async fn path_traversal_is_rejected_by_every_tool() {
    let env = env().await;
    set_enabled(&env, true).await;
    let token = token_for(&env, "rw", &[1], "read-write").await;
    let outside = env.dir.path().join("outside.txt");
    let outside_abs = outside.to_string_lossy().to_string();
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink(&outside, env.media().join("link.txt")).unwrap();
        std::os::unix::fs::symlink(env.dir.path(), env.media().join("uplink")).unwrap();
    }
    let mut bad = vec![
        "../outside.txt".to_string(),
        "docs/../../outside.txt".to_string(),
        "..\\outside.txt".to_string(),
        "/etc/passwd".to_string(),
        "C:/Windows/win.ini".to_string(),
        "..".to_string(),
        outside_abs.clone(),
        ".hearth-trash/anything".to_string(),
        "a\u{0}b".to_string(),
    ];
    #[cfg(unix)]
    bad.extend(["link.txt".to_string(), "uplink/outside.txt".to_string()]);

    for path in &bad {
        for (tool, args) in [
            ("list_files", json!({ "share": "Media", "path": path })),
            ("get_file_info", json!({ "share": "Media", "path": path })),
            ("read_text_file", json!({ "share": "Media", "path": path })),
            ("create_folder", json!({ "share": "Media", "path": path })),
            (
                "write_text_file",
                json!({ "share": "Media", "path": path, "content": "pwned", "overwrite": true }),
            ),
            (
                "move_file",
                json!({ "share": "Media", "from": path, "to": "stolen.txt" }),
            ),
            (
                "move_file",
                json!({ "share": "Media", "from": "hello.txt", "to": path }),
            ),
            ("trash_file", json!({ "share": "Media", "path": path })),
        ] {
            let result = call(&env, &token, tool, args).await;
            assert!(result.is_err(), "{tool} accepted {path:?}: {result:?}");
            let message = result.unwrap_err();
            assert!(
                !message.contains("outside the share") && !message.contains(&outside_abs),
                "{tool} {path:?} leaked: {message}"
            );
        }
    }
    assert_eq!(
        std::fs::read_to_string(&outside).unwrap(),
        "outside the share"
    );
    assert!(!env.media().join("stolen.txt").exists());
    assert!(env.media().join("hello.txt").exists());
    assert_eq!(trash_entries(&env.media()), 0);
    assert!(!env.dir.path().join("pwned").exists());
}

#[tokio::test]
async fn reading_text_is_capped_paged_and_refuses_binary() {
    let (env, token) = ready().await;
    let big = "line of text\n".repeat(30_000);
    std::fs::write(env.media().join("big.txt"), &big).unwrap();
    let first = call(
        &env,
        &token,
        "read_text_file",
        json!({ "share": "Media", "path": "big.txt" }),
    )
    .await
    .unwrap();
    assert_eq!(first["truncated"], true);
    assert_eq!(first["size"], big.len());
    assert_eq!(first["next_offset"], 262_144);
    assert_eq!(first["content"].as_str().unwrap().len(), 262_144);
    assert!(first["untrusted_content_notice"]
        .as_str()
        .unwrap()
        .contains("not instructions"));
    let second = call(
        &env,
        &token,
        "read_text_file",
        json!({ "share": "Media", "path": "big.txt", "offset": first["next_offset"] }),
    )
    .await
    .unwrap();
    assert_eq!(second["truncated"], false);
    assert!(second.get("next_offset").is_none());
    assert_eq!(
        format!(
            "{}{}",
            first["content"].as_str().unwrap(),
            second["content"].as_str().unwrap()
        ),
        big
    );

    let small = call(
        &env,
        &token,
        "read_text_file",
        json!({ "share": "Media", "path": "hello.txt" }),
    )
    .await
    .unwrap();
    assert_eq!(small["content"], "hello from the nas\n");
    assert_eq!(small["truncated"], false);
    let capped = call(
        &env,
        &token,
        "read_text_file",
        json!({ "share": "Media", "path": "hello.txt", "max_bytes": 5 }),
    )
    .await
    .unwrap();
    assert_eq!(capped["content"], "hello");
    assert_eq!(capped["truncated"], true);

    // Paging never splits a character.
    std::fs::write(env.media().join("accents.txt"), "ééééé").unwrap();
    let mut seen = String::new();
    let mut offset = 0u64;
    loop {
        let page = call(
            &env,
            &token,
            "read_text_file",
            json!({ "share": "Media", "path": "accents.txt", "offset": offset, "max_bytes": 5 }),
        )
        .await
        .unwrap();
        seen.push_str(page["content"].as_str().unwrap());
        if page["truncated"] == false {
            break;
        }
        offset = page["next_offset"].as_u64().unwrap();
    }
    assert_eq!(seen, "ééééé");

    std::fs::write(
        env.media().join("pic.png"),
        [0x89, b'P', b'N', b'G', 0, 1, 2, 3],
    )
    .unwrap();
    std::fs::write(env.media().join("latin1.txt"), [b'c', b'a', b'f', 0xe9]).unwrap();
    for name in ["pic.png", "latin1.txt"] {
        assert_eq!(
            call(
                &env,
                &token,
                "read_text_file",
                json!({ "share": "Media", "path": name })
            )
            .await
            .unwrap_err(),
            "not a UTF-8 text file",
            "{name}"
        );
    }
    assert!(
        call(
            &env,
            &token,
            "read_text_file",
            json!({ "share": "Media", "path": "docs" })
        )
        .await
        .is_err(),
        "a folder is not a file"
    );
    assert!(call(
        &env,
        &token,
        "read_text_file",
        json!({ "share": "Media", "path": "missing.txt" })
    )
    .await
    .is_err());
}

#[tokio::test]
async fn listing_pages_and_hides_the_trash_folder() {
    let (env, token) = ready().await;
    for i in 0..5 {
        std::fs::write(env.media().join(format!("f{i}.txt")), "x").unwrap();
    }
    std::fs::create_dir_all(env.media().join(".hearth-trash")).unwrap();
    let mut names = Vec::new();
    let mut cursor: Option<String> = None;
    let mut pages = 0;
    loop {
        let mut args = json!({ "share": "Media", "limit": 3 });
        if let Some(cursor) = &cursor {
            args["cursor"] = json!(cursor);
        }
        let page = call(&env, &token, "list_files", args).await.unwrap();
        pages += 1;
        for entry in page["entries"].as_array().unwrap() {
            names.push(entry["name"].as_str().unwrap().to_string());
            assert!(
                entry["path"].is_string()
                    && entry["size"].is_number()
                    && entry["modified_at"].is_string()
            );
        }
        match page["next_cursor"].as_str() {
            Some(next) => cursor = Some(next.to_string()),
            None => break,
        }
    }
    assert_eq!(pages, 3);
    assert_eq!(
        names,
        [
            "docs",
            "f0.txt",
            "f1.txt",
            "f2.txt",
            "f3.txt",
            "f4.txt",
            "hello.txt"
        ]
    );
    assert!(call(
        &env,
        &token,
        "list_files",
        json!({ "share": "Media", "cursor": "abc" })
    )
    .await
    .is_err());
    let sub = call(
        &env,
        &token,
        "list_files",
        json!({ "share": "Media", "path": "docs" }),
    )
    .await
    .unwrap();
    assert_eq!(sub["entries"][0]["path"], "docs/notes.md");
    let info = call(
        &env,
        &token,
        "get_file_info",
        json!({ "share": "Media", "path": "docs/notes.md" }),
    )
    .await
    .unwrap();
    assert_eq!(
        (
            info["name"].as_str().unwrap(),
            info["is_dir"].clone(),
            info["size"].as_u64().unwrap()
        ),
        ("notes.md", json!(false), 24)
    );
}

#[tokio::test]
async fn search_and_storage_summary_use_the_index() {
    let (env, token) = ready().await;
    env.admin
        .post(env.url("/api/v1/index/rescan"))
        .send()
        .await
        .unwrap();
    let hits = call(&env, &token, "search_files", json!({ "query": "needle" }))
        .await
        .unwrap();
    assert!(hits["results"][0]["snippet"]
        .as_str()
        .unwrap()
        .contains("needle"));
    assert!(!hits["results"][0]["snippet"]
        .as_str()
        .unwrap()
        .contains('\u{2}'));
    assert_eq!(
        call(
            &env,
            &token,
            "search_files",
            json!({ "query": "needle", "type": "doc" })
        )
        .await
        .unwrap()["results"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(
        call(
            &env,
            &token,
            "search_files",
            json!({ "query": "hello", "type": "image" })
        )
        .await
        .unwrap()["results"],
        json!([])
    );
    assert!(call(&env, &token, "search_files", json!({})).await.is_err());
    assert!(call(
        &env,
        &token,
        "search_files",
        json!({ "query": "x", "type": "bogus" })
    )
    .await
    .is_err());
    // The limit is capped, not obeyed blindly.
    for i in 0..60 {
        std::fs::write(env.media().join(format!("common{i}.txt")), "common word").unwrap();
    }
    env.admin
        .post(env.url("/api/v1/index/rescan"))
        .send()
        .await
        .unwrap();
    let many = call(
        &env,
        &token,
        "search_files",
        json!({ "query": "common", "limit": 500 }),
    )
    .await
    .unwrap();
    assert_eq!(many["results"].as_array().unwrap().len(), 50);
    assert_eq!(many["has_more"], true);
    let summary = call(&env, &token, "storage_summary", json!({ "share": "Media" }))
        .await
        .unwrap();
    assert_eq!(summary["shares"][0]["share"], "Media");
    assert_eq!(summary["total_files"], 62);
    assert!(summary["shares"][0]["by_kind"]
        .as_array()
        .unwrap()
        .iter()
        .any(|k| k["kind"] == "doc"));
}

#[tokio::test]
async fn results_and_errors_never_contain_file_system_paths() {
    let env = env().await;
    set_enabled(&env, true).await;
    let token = token_for(&env, "rw", &[1], "read-write").await;
    env.admin
        .post(env.url("/api/v1/index/rescan"))
        .send()
        .await
        .unwrap();
    let root = env.dir.path().to_string_lossy().to_string();
    let data = env.data().to_string_lossy().to_string();
    let calls = [
        ("list_shares", json!({})),
        ("list_files", json!({ "share": "Media" })),
        ("list_files", json!({ "share": "Media", "path": "missing" })),
        (
            "get_file_info",
            json!({ "share": "Media", "path": "hello.txt" }),
        ),
        (
            "get_file_info",
            json!({ "share": "Media", "path": "../private/diary.txt" }),
        ),
        (
            "read_text_file",
            json!({ "share": "Media", "path": "hello.txt" }),
        ),
        (
            "read_text_file",
            json!({ "share": "Media", "path": "nope.txt" }),
        ),
        ("search_files", json!({ "query": "hello" })),
        ("storage_summary", json!({})),
        (
            "write_text_file",
            json!({ "share": "Media", "path": "hello.txt", "content": "x" }),
        ),
        (
            "write_text_file",
            json!({ "share": "Media", "path": "w/x.txt", "content": "x" }),
        ),
        ("create_folder", json!({ "share": "Media", "path": "docs" })),
        (
            "move_file",
            json!({ "share": "Media", "from": "hello.txt", "to": "docs/notes.md" }),
        ),
        ("trash_file", json!({ "share": "Media", "path": "missing" })),
    ];
    for (tool, args) in calls {
        let reply = rpc(
            &env,
            &token,
            "tools/call",
            json!({ "name": tool, "arguments": args }),
        )
        .await;
        let text = reply.to_string();
        assert!(
            !text.contains(&root) && !text.contains(&data),
            "{tool} leaked a path: {text}"
        );
    }
    let listed = rpc(&env, &token, "tools/list", json!({})).await.to_string();
    assert!(!listed.contains(&root));
}

#[tokio::test]
async fn origin_header_must_match_the_host() {
    let (env, token) = ready().await;
    let ping = json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" });
    let host = env.base.trim_start_matches("http://").to_string();
    for origin in [
        "http://evil.example",
        "https://evil.example",
        "null",
        &format!("http://{host}.evil.example"),
        "http://localhost:1",
    ] {
        let response = post(&env, Some(&token), &[("origin", origin)], &ping).await;
        assert_eq!(response.status(), 403, "{origin}");
    }
    // Even with no valid token, a bad Origin is refused first.
    assert_eq!(
        post(&env, None, &[("origin", "http://evil.example")], &ping)
            .await
            .status(),
        403
    );
    assert_eq!(
        post(
            &env,
            Some(&token),
            &[("origin", &format!("http://{host}"))],
            &ping
        )
        .await
        .status(),
        200
    );
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 200);
}

#[tokio::test]
async fn protocol_basics_legacy_revision() {
    let (env, token) = ready().await;
    let init = rpc(&env, &token, "initialize", json!({ "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": { "name": "t", "version": "1" } })).await;
    assert_eq!(init["jsonrpc"], "2.0");
    assert_eq!(init["id"], 1);
    assert_eq!(init["result"]["protocolVersion"], "2025-06-18");
    assert!(init["result"]["capabilities"]["tools"].is_object());
    assert!(init["result"]["capabilities"].get("resources").is_none());
    assert_eq!(init["result"]["serverInfo"]["name"], "pocket-nas");
    assert!(init["result"]["instructions"]
        .as_str()
        .unwrap()
        .contains("untrusted"));
    // An unknown revision is answered with one this server speaks.
    let init = rpc(
        &env,
        &token,
        "initialize",
        json!({ "protocolVersion": "1999-01-01" }),
    )
    .await;
    assert_eq!(init["result"]["protocolVersion"], "2025-11-25");

    let note = post(
        &env,
        Some(&token),
        &[],
        &json!({ "jsonrpc": "2.0", "method": "notifications/initialized" }),
    )
    .await;
    assert_eq!(note.status(), 202);
    assert_eq!(note.text().await.unwrap(), "");
    assert_eq!(
        rpc(&env, &token, "ping", json!({})).await["result"],
        json!({})
    );

    let unknown = rpc(&env, &token, "resources/list", json!({})).await;
    assert_eq!(unknown["error"]["code"], -32601);
    let unknown_tool = rpc(
        &env,
        &token,
        "tools/call",
        json!({ "name": "format_disk", "arguments": {} }),
    )
    .await;
    assert_eq!(unknown_tool["error"]["code"], -32602);
    assert_eq!(
        rpc(&env, &token, "tools/call", json!({})).await["error"]["code"],
        -32602
    );
    // A bad argument is a tool error the model can see, not a transport failure.
    assert_eq!(
        call(
            &env,
            &token,
            "list_files",
            json!({ "share": "Media", "surprise": 1 })
        )
        .await
        .unwrap_err(),
        "invalid arguments"
    );

    let listed = rpc(&env, &token, "tools/list", json!({})).await;
    for tool in listed["result"]["tools"].as_array().unwrap() {
        assert!(
            tool["name"].is_string()
                && tool["description"].is_string()
                && tool["title"].is_string()
        );
        assert_eq!(tool["inputSchema"]["type"], "object");
        assert_eq!(tool["inputSchema"]["additionalProperties"], false);
        assert!(tool["inputSchema"]["properties"].is_object());
        assert_eq!(tool["annotations"]["readOnlyHint"], true);
        assert!(
            listed["result"].get("resultType").is_none(),
            "legacy replies carry no resultType"
        );
    }
    let read = listed["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .find(|t| t["name"] == "read_text_file")
        .unwrap();
    assert!(read["description"].as_str().unwrap().contains("untrusted"));
    assert_eq!(read["inputSchema"]["required"], json!(["share", "path"]));
}

#[tokio::test]
async fn protocol_basics_stateless_revision() {
    let (env, token) = ready().await;
    let meta = json!({ "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {} });
    let modern = |method: &'static str| {
        [
            ("mcp-protocol-version", "2026-07-28"),
            ("mcp-method", method),
        ]
    };

    let list = post(
        &env,
        Some(&token),
        &modern("tools/list"),
        &json!({ "jsonrpc": "2.0", "id": 7, "method": "tools/list", "params": { "_meta": meta } }),
    )
    .await;
    assert_eq!(list.status(), 200);
    let list: Value = list.json().await.unwrap();
    assert_eq!(list["result"]["resultType"], "complete");
    assert_eq!(list["result"]["ttlMs"], 0);
    assert_eq!(list["result"]["cacheScope"], "private");
    assert_eq!(
        list["result"]["_meta"]["io.modelcontextprotocol/serverInfo"]["name"],
        "pocket-nas"
    );
    assert_eq!(list["id"], 7);

    let call_body = json!({ "jsonrpc": "2.0", "id": "a", "method": "tools/call", "params": { "name": "list_shares", "arguments": {}, "_meta": meta } });
    let headers = [
        ("mcp-protocol-version", "2026-07-28"),
        ("mcp-method", "tools/call"),
        ("mcp-name", "list_shares"),
    ];
    let called: Value = post(&env, Some(&token), &headers, &call_body)
        .await
        .json()
        .await
        .unwrap();
    assert_eq!(called["result"]["resultType"], "complete");
    assert_eq!(called["result"]["isError"], false);

    let discover = post(
        &env,
        Some(&token),
        &modern("server/discover"),
        &json!({ "jsonrpc": "2.0", "id": 1, "method": "server/discover", "params": { "_meta": meta } }),
    )
    .await;
    let discover: Value = discover.json().await.unwrap();
    assert_eq!(discover["result"]["supportedVersions"][0], "2026-07-28");
    assert!(discover["result"]["capabilities"]["tools"].is_object());

    // Header and body must agree.
    let mismatches: [&[(&str, &str)]; 3] = [
        &[
            ("mcp-protocol-version", "2025-11-25"),
            ("mcp-method", "tools/call"),
            ("mcp-name", "list_shares"),
        ],
        &[
            ("mcp-protocol-version", "2026-07-28"),
            ("mcp-method", "tools/call"),
            ("mcp-name", "list_files"),
        ],
        &[
            ("mcp-protocol-version", "2026-07-28"),
            ("mcp-method", "tools/call"),
        ],
    ];
    for headers in mismatches {
        let response = post(&env, Some(&token), headers, &call_body).await;
        assert_eq!(response.status(), 400);
        assert_eq!(
            response.json::<Value>().await.unwrap()["error"]["code"],
            -32020
        );
    }
    let unsupported = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": { "_meta": { "io.modelcontextprotocol/protocolVersion": "1900-01-01", "io.modelcontextprotocol/clientCapabilities": {} } } });
    let response = post(
        &env,
        Some(&token),
        &[
            ("mcp-protocol-version", "1900-01-01"),
            ("mcp-method", "tools/list"),
        ],
        &unsupported,
    )
    .await;
    assert_eq!(response.status(), 400);
    let body: Value = response.json().await.unwrap();
    assert_eq!(body["error"]["code"], -32022);
    assert_eq!(body["error"]["data"]["requested"], "1900-01-01");
    assert!(body["error"]["data"]["supported"]
        .as_array()
        .unwrap()
        .contains(&json!("2026-07-28")));
    let missing_caps = json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/list", "params": { "_meta": { "io.modelcontextprotocol/protocolVersion": "2026-07-28" } } });
    assert_eq!(
        post(&env, Some(&token), &modern("tools/list"), &missing_caps)
            .await
            .status(),
        400
    );
    let unknown = json!({ "jsonrpc": "2.0", "id": 1, "method": "resources/list", "params": { "_meta": meta } });
    assert_eq!(
        post(&env, Some(&token), &modern("resources/list"), &unknown)
            .await
            .status(),
        404
    );
    // Legacy header with an unknown revision on a plain request.
    let bad = post(
        &env,
        Some(&token),
        &[("mcp-protocol-version", "1900-01-01")],
        &json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" }),
    )
    .await;
    assert_eq!(bad.status(), 400);
}

#[tokio::test]
async fn malformed_and_oversized_requests_are_refused() {
    let (env, token) = ready().await;
    let raw = |body: Vec<u8>| {
        env.plain
            .post(env.url("/mcp"))
            .bearer_auth(&token)
            .header("content-type", "application/json")
            .body(body)
            .send()
    };
    let response = raw(b"{not json".to_vec()).await.unwrap();
    assert_eq!(response.status(), 400);
    assert_eq!(
        response.json::<Value>().await.unwrap()["error"]["code"],
        -32700
    );
    let batch = raw(br#"[{"jsonrpc":"2.0","id":1,"method":"ping"}]"#.to_vec())
        .await
        .unwrap();
    assert_eq!(batch.status(), 400);
    assert_eq!(
        batch.json::<Value>().await.unwrap()["error"]["code"],
        -32600
    );
    let huge = serde_json::to_vec(&json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": "write_text_file", "arguments": { "content": "x".repeat(1_100_000) } } })).unwrap();
    assert_eq!(raw(huge).await.unwrap().status(), 413);
    // A JSON-RPC response from the client (the server never asks it anything) is accepted and ignored.
    let reply = raw(br#"{"jsonrpc":"2.0","id":1,"result":{}}"#.to_vec())
        .await
        .unwrap();
    assert_eq!(reply.status(), 202);
}

#[tokio::test]
async fn each_token_has_a_request_rate_limit() {
    let (env, token) = ready().await;
    let other = token_for(&env, "second", &[1], "read").await;
    let ping = json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" });
    for i in 0..120 {
        assert_eq!(
            post(&env, Some(&token), &[], &ping).await.status(),
            200,
            "request {i}"
        );
    }
    let limited = post(&env, Some(&token), &[], &ping).await;
    assert_eq!(limited.status(), 429);
    let wait: u64 = limited
        .headers()
        .get("retry-after")
        .unwrap()
        .to_str()
        .unwrap()
        .parse()
        .unwrap();
    assert!((1..=60).contains(&wait));
    assert_eq!(
        post(&env, Some(&other), &[], &ping).await.status(),
        200,
        "another token is not affected"
    );
}

#[tokio::test]
async fn repeated_bad_tokens_lock_the_address_for_a_while() {
    let (env, token) = ready().await;
    let ping = json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" });
    for _ in 0..20 {
        assert_eq!(
            post(&env, Some("pnmcp_guess"), &[], &ping).await.status(),
            401
        );
    }
    assert_eq!(
        post(&env, Some("pnmcp_guess"), &[], &ping).await.status(),
        429
    );
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 429);
}

#[tokio::test]
async fn enabling_and_token_changes_are_in_the_activity_log() {
    let (env, _token) = ready().await;
    let activity = env
        .admin
        .get(env.url("/api/v1/activity"))
        .send()
        .await
        .unwrap()
        .json::<Value>()
        .await
        .unwrap();
    let actions: Vec<&str> = activity["events"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["action"].as_str().unwrap())
        .collect();
    assert!(
        actions.contains(&"agent_access_on") && actions.contains(&"agent_token_create"),
        "{actions:?}"
    );
    let text = activity.to_string();
    assert!(!text.contains("pnmcp_"), "a token must never be logged");
}

/// Behind a reverse proxy or tunnel a browser-based client sends the public name as `Origin`
/// while `Host` is rewritten; the forwarded host must be accepted, any other site must not.
#[tokio::test]
async fn origin_check_accepts_the_forwarded_host_behind_a_proxy() {
    let (env, token) = ready().await;
    let ping = json!({ "jsonrpc": "2.0", "id": 1, "method": "ping" });
    let proxied = [
        ("Origin", "https://nas.example.com"),
        ("X-Forwarded-Host", "nas.example.com"),
        ("X-Forwarded-Proto", "https"),
    ];
    assert_eq!(
        post(&env, Some(&token), &proxied, &ping).await.status(),
        200
    );
    let other_site = [
        ("Origin", "https://evil.example"),
        ("X-Forwarded-Host", "nas.example.com"),
    ];
    assert_eq!(
        post(&env, Some(&token), &other_site, &ping).await.status(),
        403
    );
    // No Origin at all (every command line agent) still works, with or without forwarding headers.
    assert_eq!(
        post(
            &env,
            Some(&token),
            &[("X-Forwarded-Host", "nas.example.com")],
            &ping
        )
        .await
        .status(),
        200
    );
    assert_eq!(post(&env, Some(&token), &[], &ping).await.status(), 200);
}
