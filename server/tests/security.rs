//! Regression tests for the security audit (see docs/security-audit.md).
//! Each test names the problem it guards against.

use std::sync::{Arc, Mutex};

use pocket_nas_server::build_app;
use serde_json::{json, Value};

struct Running {
    base: String,
    /// Signed in as the owner, `ada`.
    client: reqwest::Client,
    data: std::path::PathBuf,
}

async fn serve(app: axum::Router) -> String {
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
    format!("http://{addr}")
}

fn cookie_client() -> reqwest::Client {
    reqwest::Client::builder()
        .cookie_store(true)
        .build()
        .unwrap()
}

/// A server with one writable share called `Media` (the `share` folder) and owner `ada`.
async fn fresh() -> (tempfile::TempDir, Running) {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let data = dir.path().join("data");
    let base = serve(build_app(data.clone())).await;
    let client = cookie_client();
    let response = client
        .post(format!("{base}/api/v1/setup"))
        .json(&json!({
            "username": "ada",
            "password": "correct horse",
            "shares": [{ "name": "Media", "path": &share, "writable": true }],
            "backup": { "share_path": &share, "folder": "Camera" }
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 201);
    (dir, Running { base, client, data })
}

/// Creates `bob` as a member and returns a client signed in as him.
async fn member(server: &Running) -> reqwest::Client {
    let made = server
        .client
        .post(format!("{}/api/v1/users", server.base))
        .json(&json!({ "username": "bob", "password": "password123", "role": "member" }))
        .send()
        .await
        .unwrap();
    assert_eq!(made.status(), 201);
    let bob = cookie_client();
    let login = bob
        .post(format!("{}/api/v1/login", server.base))
        .json(&json!({ "username": "bob", "password": "password123" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    bob
}

async fn put_ai(client: &reqwest::Client, server: &Running, body: Value) -> reqwest::Response {
    client
        .put(format!("{}/api/v1/ai/settings", server.base))
        .json(&body)
        .send()
        .await
        .unwrap()
}

async fn ai_settings(client: &reqwest::Client, server: &Running) -> Value {
    let response = client
        .get(format!("{}/api/v1/ai/settings", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    response.json().await.unwrap()
}

/// A stand-in model server that records the headers of every request it gets.
#[derive(Clone, Default)]
struct Recorded(Arc<Mutex<Vec<String>>>);

async fn mock_model(record: Recorded, redirect_to: Option<String>) -> String {
    use axum::http::{header, HeaderMap, StatusCode};
    use axum::response::IntoResponse;
    let app = axum::Router::new().fallback(move |headers: HeaderMap| {
        let record = record.clone();
        let redirect_to = redirect_to.clone();
        async move {
            let auth = headers
                .get(header::AUTHORIZATION)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("")
                .to_string();
            record.0.lock().unwrap().push(auth);
            match redirect_to {
                Some(target) => (StatusCode::FOUND, [(header::LOCATION, target)]).into_response(),
                None => {
                    axum::Json(json!({ "choices": [{ "message": { "content": "mock reply" } }] }))
                        .into_response()
                }
            }
        }
    });
    serve(app).await
}

#[tokio::test]
async fn member_cannot_change_assistant_settings() {
    let (_dir, server) = fresh().await;
    let bob = member(&server).await;

    // The owner saves a key for OpenAI.
    let saved = put_ai(
        &server.client,
        &server,
        json!({ "provider": "openai", "model": "gpt-4o-mini", "api_key": "sk-owner-key", "allowed_share_ids": [1] }),
    )
    .await;
    assert_eq!(saved.status(), 200);

    // A member could previously point the stored key at their own URL. Now: 403, nothing changes.
    let attack = put_ai(
        &bob,
        &server,
        json!({ "provider": "compatible", "base_url": "http://127.0.0.1:9", "allowed_share_ids": [1] }),
    )
    .await;
    assert_eq!(attack.status(), 403);
    let after = ai_settings(&server.client, &server).await;
    assert_eq!(after["provider"], "openai");
    assert_eq!(after["base_url"], "");
    assert_eq!(after["has_api_key"], true);

    // Members can still read the settings (the page needs the provider list), without the key.
    let seen = ai_settings(&bob, &server).await;
    assert_eq!(seen["has_api_key"], true);
    assert!(!seen.to_string().contains("sk-owner-key"));

    // Signed out is 401.
    let anon = reqwest::Client::new();
    assert_eq!(
        put_ai(&anon, &server, json!({ "provider": "openai" }))
            .await
            .status(),
        401
    );
}

#[tokio::test]
async fn changing_provider_or_base_url_needs_a_new_key_or_a_clear() {
    let (_dir, server) = fresh().await;
    put_ai(
        &server.client,
        &server,
        json!({ "provider": "openai", "api_key": "sk-owner-key" }),
    )
    .await;

    // Switching provider with the key kept is refused, and nothing is saved.
    let switch = put_ai(&server.client, &server, json!({ "provider": "anthropic" })).await;
    assert_eq!(switch.status(), 400);
    assert_eq!(
        ai_settings(&server.client, &server).await["provider"],
        "openai"
    );

    // Redirecting to another base URL with the key kept is refused too.
    let redirect = put_ai(
        &server.client,
        &server,
        json!({ "provider": "compatible", "base_url": "http://192.168.1.50:11434/v1" }),
    )
    .await;
    assert_eq!(redirect.status(), 400);

    // Unchanged target: other fields can be edited without re-entering the key.
    let same = put_ai(
        &server.client,
        &server,
        json!({ "provider": "openai", "model": "gpt-4o", "allowed_share_ids": [1] }),
    )
    .await;
    assert_eq!(same.status(), 200);
    let kept = ai_settings(&server.client, &server).await;
    assert_eq!(kept["has_api_key"], true);
    assert_eq!(kept["model"], "gpt-4o");

    // A new key makes the change fine ...
    let with_key = put_ai(
        &server.client,
        &server,
        json!({ "provider": "anthropic", "api_key": "sk-ant-new" }),
    )
    .await;
    assert_eq!(with_key.status(), 200);
    assert_eq!(
        ai_settings(&server.client, &server).await["provider"],
        "anthropic"
    );

    // ... and so does an explicit clear.
    let cleared = put_ai(&server.client, &server, json!({ "provider": "compatible", "base_url": "http://192.168.1.50:11434/v1", "clear_key": true })).await;
    assert_eq!(cleared.status(), 200);
    let now = ai_settings(&server.client, &server).await;
    assert_eq!(now["has_api_key"], false);
    assert_eq!(now["base_url"], "http://192.168.1.50:11434/v1");
}

#[tokio::test]
async fn base_urls_are_checked() {
    let (_dir, server) = fresh().await;
    for bad in [
        "file:///etc/passwd",
        "ftp://example.com",
        "not a url",
        "http://169.254.169.254/latest/meta-data",
        "http://[fe80::1]/",
        "http://[::ffff:169.254.169.254]/",
        "http://metadata.google.internal/computeMetadata/v1",
        "http://0.0.0.0:11434",
        "http://user:pass@127.0.0.1:11434",
    ] {
        let response = put_ai(
            &server.client,
            &server,
            json!({ "provider": "compatible", "base_url": bad }),
        )
        .await;
        assert_eq!(response.status(), 400, "{bad} must be rejected");
    }
    // Home-network and loopback addresses are the point of the compatible provider.
    for good in [
        "http://127.0.0.1:11434/v1",
        "http://192.168.1.20:1234/v1",
        "https://llm.example.com/v1",
    ] {
        let response = put_ai(
            &server.client,
            &server,
            json!({ "provider": "compatible", "base_url": good }),
        )
        .await;
        assert_eq!(response.status(), 200, "{good} should be accepted");
    }
    // Providers with a fixed endpoint ignore (and do not store) a base URL.
    let fixed = put_ai(
        &server.client,
        &server,
        json!({ "provider": "openai", "base_url": "http://169.254.169.254" }),
    )
    .await;
    assert_eq!(fixed.status(), 200);
    assert_eq!(ai_settings(&server.client, &server).await["base_url"], "");
    // Model names cannot smuggle path or query characters into provider URLs.
    for bad in ["a?b=c", "x y", "../../admin"] {
        let response = put_ai(
            &server.client,
            &server,
            json!({ "provider": "openai", "model": bad }),
        )
        .await;
        assert_eq!(response.status(), 400, "model {bad:?} must be rejected");
    }
    let gemini = put_ai(
        &server.client,
        &server,
        json!({ "provider": "gemini", "model": "a/b", "clear_key": true }),
    )
    .await;
    assert_eq!(gemini.status(), 400);
}

#[tokio::test]
async fn the_key_goes_only_to_its_provider_and_redirects_are_not_followed() {
    let (_dir, server) = fresh().await;
    let seen = Recorded::default();
    let model = mock_model(seen.clone(), None).await;
    let saved = put_ai(
        &server.client,
        &server,
        json!({ "provider": "compatible", "base_url": format!("{model}/v1"), "api_key": "sk-bound", "allowed_share_ids": [1] }),
    )
    .await;
    assert_eq!(saved.status(), 200);
    let chat = |client: reqwest::Client, base: String| async move {
        let r = client
            .post(format!("{base}/api/v1/ai/chat"))
            .json(&json!({ "prompt": "hello there" }))
            .send()
            .await
            .unwrap();
        assert_eq!(r.status(), 200);
        r.json::<Value>().await.unwrap()
    };
    let reply = chat(server.client.clone(), server.base.clone()).await;
    assert_eq!(reply["reply"], "mock reply");
    assert_eq!(seen.0.lock().unwrap().as_slice(), ["Bearer sk-bound"]);

    // A model server that redirects somewhere else must not receive a second request.
    let elsewhere = Recorded::default();
    let target = mock_model(elsewhere.clone(), None).await;
    let redirecting = Recorded::default();
    let bouncer = mock_model(redirecting.clone(), Some(format!("{target}/stolen"))).await;
    let again = put_ai(
        &server.client,
        &server,
        json!({ "provider": "compatible", "base_url": format!("{bouncer}/v1"), "api_key": "sk-two", "allowed_share_ids": [1] }),
    )
    .await;
    assert_eq!(again.status(), 200);
    let reply = chat(server.client.clone(), server.base.clone()).await;
    assert_ne!(reply["reply"], "mock reply");
    assert_eq!(redirecting.0.lock().unwrap().len(), 1);
    assert!(
        elsewhere.0.lock().unwrap().is_empty(),
        "the redirect target must never be contacted"
    );
}

#[tokio::test]
async fn the_api_key_is_encrypted_at_rest_and_its_file_is_private() {
    let (_dir, server) = fresh().await;
    put_ai(
        &server.client,
        &server,
        json!({ "provider": "openai", "api_key": "sk-visible-if-plain" }),
    )
    .await;
    let key_file = server.data.join(".hearth-ai-key");
    assert!(key_file.is_file());
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let mode = std::fs::metadata(&key_file).unwrap().permissions().mode() & 0o777;
        assert_eq!(
            mode, 0o600,
            "the key file must be readable by the server user only"
        );
    }
    // The key is not in the database file in clear text.
    for name in ["hearth.db", "hearth.db-wal"] {
        if let Ok(bytes) = std::fs::read(server.data.join(name)) {
            assert!(
                !String::from_utf8_lossy(&bytes).contains("sk-visible-if-plain"),
                "{name} holds the key in clear text"
            );
        }
    }
}

#[tokio::test]
async fn ai_batches_do_not_overwrite_files_and_cannot_be_undone_twice() {
    let (dir, server) = fresh().await;
    let share = dir.path().join("share");
    std::fs::write(share.join("a.txt"), b"A").unwrap();
    std::fs::write(share.join("b.txt"), b"B").unwrap();
    assert_eq!(
        put_ai(
            &server.client,
            &server,
            json!({ "provider": "openai", "allowed_share_ids": [1] })
        )
        .await
        .status(),
        200
    );
    let apply = |ops: Value| {
        let client = server.client.clone();
        let url = format!("{}/api/v1/ai/batches/apply", server.base);
        async move {
            client
                .post(url)
                .json(&json!({ "summary": "t", "ops": ops }))
                .send()
                .await
                .unwrap()
        }
    };
    // Renaming onto an existing file used to replace it silently.
    let clash =
        apply(json!([{ "op": "rename", "share_id": 1, "path": "a.txt", "to": "b.txt" }])).await;
    assert_eq!(clash.status(), 409);
    assert_eq!(std::fs::read(share.join("b.txt")).unwrap(), b"B");

    let ok =
        apply(json!([{ "op": "rename", "share_id": 1, "path": "a.txt", "to": "c.txt" }])).await;
    assert_eq!(ok.status(), 200);
    let id = ok.json::<Value>().await.unwrap()["id"]
        .as_str()
        .unwrap()
        .to_string();
    let undo = |id: String| {
        let client = server.client.clone();
        let url = format!("{}/api/v1/ai/batches/{id}/undo", server.base);
        async move { client.post(url).send().await.unwrap() }
    };
    assert_eq!(undo(id.clone()).await.status(), 200);
    assert!(share.join("a.txt").exists());
    // New file now sits at the old destination; a replayed undo must not touch it.
    std::fs::write(share.join("c.txt"), b"new").unwrap();
    assert_eq!(undo(id).await.status(), 409);
    assert_eq!(std::fs::read(share.join("c.txt")).unwrap(), b"new");

    // Size caps.
    let many: Vec<Value> = (0..201)
        .map(|i| json!({ "op": "mkdir", "share_id": 1, "path": format!("d{i}") }))
        .collect();
    assert_eq!(apply(Value::Array(many)).await.status(), 400);
}

#[tokio::test]
async fn ai_batches_only_touch_shares_the_admin_enabled() {
    let (dir, server) = fresh().await;
    let share = dir.path().join("share");
    let other = dir.path().join("other");
    std::fs::create_dir(&other).unwrap();
    std::fs::write(share.join("a.txt"), b"A").unwrap();
    std::fs::write(other.join("o.txt"), b"O").unwrap();
    let added = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&json!({ "name": "Other", "path": &other, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(added.status(), 201);
    let apply = |ops: Value| {
        let client = server.client.clone();
        let url = format!("{}/api/v1/ai/batches/apply", server.base);
        async move {
            client
                .post(url)
                .json(&json!({ "summary": "t", "ops": ops }))
                .send()
                .await
                .unwrap()
        }
    };
    let undo = |id: String| {
        let client = server.client.clone();
        let url = format!("{}/api/v1/ai/batches/{id}/undo", server.base);
        async move { client.post(url).send().await.unwrap() }
    };
    let allow = |ids: Value| {
        put_ai(
            &server.client,
            &server,
            json!({ "provider": "openai", "allowed_share_ids": ids }),
        )
    };

    // Nothing is enabled by default: the assistant may not change anything.
    let off = apply(json!([{ "op": "mkdir", "share_id": 1, "path": "nope" }])).await;
    assert_eq!(off.status(), 403);
    assert!(!share.join("nope").exists());

    // Share 1 only. A batch that also names share 2 is refused whole, even for ops on share 1.
    assert_eq!(allow(json!([1])).await.status(), 200);
    let mixed = apply(json!([
        { "op": "mkdir", "share_id": 1, "path": "first" },
        { "op": "rename", "share_id": 2, "path": "o.txt", "to": "moved.txt" },
        { "op": "trash", "share_id": 2, "path": "o.txt" }
    ]))
    .await;
    assert_eq!(mixed.status(), 403);
    assert_eq!(
        mixed.json::<Value>().await.unwrap()["error"],
        "share is not enabled for the assistant"
    );
    assert!(
        !share.join("first").exists(),
        "no op of a refused batch may run"
    );
    assert!(other.join("o.txt").exists() && !other.join("moved.txt").exists());
    // A share that does not exist is simply not allowed either.
    assert_eq!(
        apply(json!([{ "op": "mkdir", "share_id": 99, "path": "x" }]))
            .await
            .status(),
        403
    );

    // The allowed share works, and the batch can be undone while it stays allowed.
    let ok =
        apply(json!([{ "op": "rename", "share_id": 1, "path": "a.txt", "to": "b.txt" }])).await;
    assert_eq!(ok.status(), 200);
    let id = ok.json::<Value>().await.unwrap()["id"]
        .as_str()
        .unwrap()
        .to_string();
    assert!(share.join("b.txt").exists());

    // The admin switches the share off after the batch ran: undo is refused and changes nothing.
    assert_eq!(allow(json!([])).await.status(), 200);
    assert_eq!(undo(id.clone()).await.status(), 403);
    assert!(share.join("b.txt").exists() && !share.join("a.txt").exists());
    // ...and a batch that was valid when it was proposed is re-checked when it is applied.
    let late =
        apply(json!([{ "op": "rename", "share_id": 1, "path": "b.txt", "to": "c.txt" }])).await;
    assert_eq!(late.status(), 403);
    assert!(share.join("b.txt").exists());

    // Switching it back on makes the undo work once; the refusal did not use it up.
    assert_eq!(allow(json!([1])).await.status(), 200);
    assert_eq!(undo(id.clone()).await.status(), 200);
    assert!(share.join("a.txt").exists());
    assert_eq!(undo(id).await.status(), 409);
}

#[tokio::test]
async fn system_info_shows_the_data_folder_to_admins_only() {
    let (_dir, server) = fresh().await;
    let bob = member(&server).await;
    let url = format!("{}/api/v1/system/info", server.base);

    let admin: Value = server
        .client
        .get(&url)
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(admin["data_dir"], server.data.to_string_lossy().as_ref());

    let response = bob.get(&url).send().await.unwrap();
    assert_eq!(response.status(), 200);
    let text = response.text().await.unwrap();
    assert!(
        !text.contains(server.data.to_string_lossy().as_ref()),
        "a member must not see the data folder: {text}"
    );
    let seen: Value = serde_json::from_str(&text).unwrap();
    assert!(seen.get("data_dir").is_none());
    // Everything else keeps its documented shape.
    for key in [
        "version",
        "os",
        "arch",
        "db_bytes",
        "shares",
        "users",
        "indexed_entries",
        "trash_items",
    ] {
        assert!(seen.get(key).is_some(), "missing {key}");
    }
}

#[tokio::test]
async fn member_cannot_mount_host_folders_or_browse_the_host() {
    let (dir, server) = fresh().await;
    let bob = member(&server).await;
    let extra = dir.path().join("extra");
    std::fs::create_dir(&extra).unwrap();

    // Adding a share would let a member read any folder the server user can (home, ssh keys, ...).
    let create = bob
        .post(format!("{}/api/v1/shares", server.base))
        .json(&json!({ "name": "Evil", "path": &extra, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(create.status(), 403);
    let patch = bob
        .patch(format!("{}/api/v1/shares/1", server.base))
        .json(&json!({ "path": &extra }))
        .send()
        .await
        .unwrap();
    assert_eq!(patch.status(), 403);
    let remove = bob
        .delete(format!("{}/api/v1/shares/1", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(remove.status(), 403);
    let browse = bob
        .get(format!("{}/api/v1/system/browse?path=/", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(browse.status(), 403);
    let backup = bob
        .put(format!("{}/api/v1/settings/backup", server.base))
        .json(&json!({ "share_id": 1, "folder": "Camera" }))
        .send()
        .await
        .unwrap();
    assert_eq!(backup.status(), 403);

    // Nothing changed, and members still list shares and files as before.
    let shares: Value = bob
        .get(format!("{}/api/v1/shares", server.base))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(shares.as_array().unwrap().len(), 1);
    assert_eq!(shares[0]["name"], "Media");

    // The owner still can.
    let ok = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&json!({ "name": "Extra", "path": &extra, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(ok.status(), 201);
    let browse = server
        .client
        .get(format!("{}/api/v1/system/browse?path=/", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(browse.status(), 200);
}

#[tokio::test]
async fn a_share_cannot_expose_the_servers_data_folder() {
    let (dir, server) = fresh().await;
    let post = |path: std::path::PathBuf| {
        let client = server.client.clone();
        let url = format!("{}/api/v1/shares", server.base);
        async move {
            client
                .post(url)
                .json(&json!({ "name": "Data", "path": path, "writable": false }))
                .send()
                .await
                .unwrap()
        }
    };
    // The data folder itself, a folder inside it, and a parent that contains it.
    assert_eq!(post(server.data.clone()).await.status(), 400);
    std::fs::create_dir_all(server.data.join("uploads")).unwrap();
    assert_eq!(post(server.data.join("uploads")).await.status(), 400);
    assert_eq!(post(dir.path().to_path_buf()).await.status(), 400);
}

#[tokio::test]
async fn a_compatible_key_without_a_binding_is_not_sent_and_names_are_pinned() {
    let (_dir, server) = fresh().await;
    let seen = Recorded::default();
    let model = mock_model(seen.clone(), None).await;
    // The mock listens on 127.0.0.1; reach it by name so the pinned-resolution path runs.
    let by_name = model.replace("127.0.0.1", "localhost");
    let saved = put_ai(
        &server.client,
        &server,
        json!({ "provider": "compatible", "base_url": format!("{by_name}/v1"), "api_key": "sk-legacy", "allowed_share_ids": [1] }),
    )
    .await;
    assert_eq!(saved.status(), 200);
    let chat = || async {
        let r = server
            .client
            .post(format!("{}/api/v1/ai/chat", server.base))
            .json(&json!({ "prompt": "hello there" }))
            .send()
            .await
            .unwrap();
        r.json::<Value>().await.unwrap()
    };
    assert_eq!(chat().await["reply"], "mock reply");
    assert_eq!(seen.0.lock().unwrap().as_slice(), ["Bearer sk-legacy"]);

    // A database from before bindings existed has a key and no binding row.
    let db = rusqlite::Connection::open(server.data.join("hearth.db")).unwrap();
    db.execute("DELETE FROM settings WHERE key = 'ai_api_key_binding'", [])
        .unwrap();
    assert_eq!(chat().await["reply"], "mock reply");
    let log = seen.0.lock().unwrap().clone();
    assert_eq!(log.len(), 2);
    assert_eq!(
        log[1], "",
        "an unbound key must not be sent to a compatible base URL"
    );
}

#[tokio::test]
async fn an_old_share_that_contains_the_data_folder_cannot_reach_the_database() {
    // Shares made before the data-folder check can still overlap it. Simulate one straight in
    // the database, then try to read the account database and key file through it.
    let (dir, server) = fresh().await;
    put_ai(
        &server.client,
        &server,
        json!({ "provider": "openai", "api_key": "sk-x" }),
    )
    .await;
    let db = rusqlite::Connection::open(server.data.join("hearth.db")).unwrap();
    db.execute(
        "INSERT INTO shares (name, path, writable, created_at) VALUES ('Old', ?1, 1, '2026-01-01T00:00:00Z')",
        [dir.path().to_string_lossy().to_string()],
    )
    .unwrap();
    let id = db.last_insert_rowid();
    for file in ["data/hearth.db", "data/.hearth-ai-key", "data/HEARTH.DB"] {
        let r = server
            .client
            .get(format!("{}/api/v1/shares/{id}/download", server.base))
            .query(&[("path", file)])
            .send()
            .await
            .unwrap();
        assert!(
            r.status() == 400 || r.status() == 404,
            "{file} must not be readable, got {}",
            r.status()
        );
    }
    // Neither can the rest of the data folder be listed, zipped, copied, renamed, trashed or planted into.
    let files = server
        .client
        .get(format!("{}/api/v1/shares/{id}/files", server.base))
        .query(&[("path", "data")])
        .send()
        .await
        .unwrap();
    assert_eq!(files.status(), 400);
    let zip = server
        .client
        .get(format!("{}/api/v1/shares/{id}/zip", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(zip.status(), 200);
    let bytes = zip.bytes().await.unwrap();
    for secret in ["hearth.db", ".hearth-ai-key"] {
        assert!(
            !bytes.windows(secret.len()).any(|w| w == secret.as_bytes()),
            "zip of the share contains {secret}"
        );
    }
    let copy = server
        .client
        .post(format!("{}/api/v1/shares/{id}/copy", server.base))
        .json(&json!({ "paths": [""], "dest_dir": "" }))
        .send()
        .await
        .unwrap();
    assert_ne!(copy.status(), 500);
    let rename = server
        .client
        .post(format!("{}/api/v1/shares/{id}/rename", server.base))
        .json(&json!({ "from": "data", "to": "moved" }))
        .send()
        .await
        .unwrap();
    assert_eq!(rename.status(), 400);
    let trash = server
        .client
        .delete(format!("{}/api/v1/shares/{id}/files", server.base))
        .query(&[("path", "data")])
        .send()
        .await
        .unwrap();
    assert_eq!(trash.status(), 400);
    assert!(server.data.join("hearth.db").is_file());
    let plant = server
        .client
        .post(format!("{}/api/v1/shares/{id}/upload", server.base))
        .query(&[("path", "data")])
        .multipart(reqwest::multipart::Form::new().part(
            "file",
            reqwest::multipart::Part::bytes(b"x".to_vec()).file_name("evil.bin"),
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(plant.status(), 400);
    assert!(!server.data.join("evil.bin").exists());

    // Ordinary files elsewhere in that share still work.
    std::fs::write(dir.path().join("share").join("ok.txt"), b"fine").unwrap();
    let r = server
        .client
        .get(format!("{}/api/v1/shares/{id}/download", server.base))
        .query(&[("path", "share/ok.txt")])
        .send()
        .await
        .unwrap();
    assert_eq!(r.status(), 200);
}

#[tokio::test]
async fn responses_carry_security_headers() {
    let (dir, server) = fresh().await;
    std::fs::write(
        dir.path().join("share").join("page.html"),
        b"<script>alert(1)</script>",
    )
    .unwrap();
    std::fs::write(
        dir.path().join("share").join("pic.svg"),
        b"<svg xmlns='http://www.w3.org/2000/svg' onload='alert(1)'/>",
    )
    .unwrap();

    let json = server
        .client
        .get(format!("{}/api/v1/me", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(json.headers()["x-content-type-options"], "nosniff");
    assert_eq!(json.headers()["x-frame-options"], "DENY");
    assert_eq!(json.headers()["referrer-policy"], "no-referrer");
    assert_eq!(json.headers()["cache-control"], "no-store");
    assert!(json.headers()["content-security-policy"]
        .to_str()
        .unwrap()
        .contains("default-src 'none'"));

    // Uploaded HTML and SVG are served as inert downloads, never as a page on this origin,
    // even when the client asks for inline preview.
    for name in ["page.html", "pic.svg"] {
        let r = server
            .client
            .get(format!("{}/api/v1/shares/1/download", server.base))
            .query(&[("path", name), ("inline", "true")])
            .send()
            .await
            .unwrap();
        assert_eq!(r.status(), 200);
        assert_eq!(
            r.headers()["content-type"],
            "application/octet-stream",
            "{name}"
        );
        assert!(
            r.headers()["content-disposition"]
                .to_str()
                .unwrap()
                .starts_with("attachment"),
            "{name}"
        );
        assert_eq!(r.headers()["x-content-type-options"], "nosniff", "{name}");
    }

    // Whatever the fallback answers (the UI page when web/dist is built, a bare 404 when it is
    // not), it carries the basic headers; the page policy is checked only when it is a page.
    let page = server
        .client
        .get(format!("{}/some/ui/route", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(page.headers()["x-content-type-options"], "nosniff");
    assert_eq!(page.headers()["x-frame-options"], "DENY");
    let is_page = page
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("text/html"));
    if is_page {
        let csp = page.headers()["content-security-policy"]
            .to_str()
            .unwrap()
            .to_string();
        assert!(
            csp.contains("script-src 'self';") && csp.contains("frame-ancestors 'none'"),
            "{csp}"
        );
    }
    // An unknown API route is a JSON 404 with the API policy.
    let missing = server
        .client
        .get(format!("{}/api/v1/nope", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(missing.status(), 404);
    assert_eq!(missing.headers()["x-content-type-options"], "nosniff");
    assert!(missing.headers()["content-security-policy"]
        .to_str()
        .unwrap()
        .contains("default-src 'none'"));
}

#[tokio::test]
async fn cross_origin_writes_with_a_session_cookie_are_refused() {
    let (_dir, server) = fresh().await;
    let host = server.base.trim_start_matches("http://").to_string();
    let url = format!("{}/api/v1/shares/1/mkdir", server.base);
    let post = |origin: Option<&str>, extra: Option<(&str, &str)>| {
        let mut req = server.client.post(&url).json(&json!({ "path": "made" }));
        if let Some(o) = origin {
            req = req.header("Origin", o);
        }
        if let Some((k, v)) = extra {
            req = req.header(k, v);
        }
        async move { req.send().await.unwrap() }
    };
    // Another site, another port on the same host, and the opaque "null" origin.
    assert_eq!(post(Some("https://evil.example"), None).await.status(), 403);
    assert_eq!(post(Some("http://127.0.0.1:1"), None).await.status(), 403);
    assert_eq!(post(Some("null"), None).await.status(), 403);
    let refused: Value = post(Some("https://evil.example"), None)
        .await
        .json()
        .await
        .unwrap();
    assert_eq!(refused["error"], "cross-origin request refused");
    assert!(!_dir.path().join("share").join("made").exists());

    // The real UI (same origin), a proxy that rewrites Host, and apps that send no Origin all work.
    assert_eq!(
        post(Some(&format!("http://{host}")), None).await.status(),
        201
    );
    assert_eq!(
        post(
            Some("https://nas.example.com"),
            Some(("X-Forwarded-Host", "nas.example.com"))
        )
        .await
        .status(),
        409
    );
    assert_eq!(post(None, None).await.status(), 409);

    // Reads are not affected, and a bearer-token app is not either.
    let me = server
        .client
        .get(format!("{}/api/v1/me", server.base))
        .header("Origin", "https://evil.example")
        .send()
        .await
        .unwrap();
    assert_eq!(me.status(), 200);
    let login: Value = reqwest::Client::new()
        .post(format!("{}/api/v1/login", server.base))
        .json(&json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let token = login["token"].as_str().unwrap();
    let app = reqwest::Client::new()
        .post(format!("{}/api/v1/shares/1/mkdir", server.base))
        .bearer_auth(token)
        .json(&json!({ "path": "from-app" }))
        .send()
        .await
        .unwrap();
    assert_eq!(app.status(), 201);
}

#[tokio::test]
async fn share_link_passwords_cannot_be_guessed_without_limit() {
    let (dir, server) = fresh().await;
    std::fs::write(dir.path().join("share").join("secret.txt"), b"top secret").unwrap();
    let made: Value = server
        .client
        .post(format!("{}/api/v1/share-links", server.base))
        .json(&json!({ "share_id": 1, "path": "secret.txt", "mode": "download", "password": "open-sesame" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let token = made["token"].as_str().unwrap().to_string();
    let anon = reqwest::Client::new();
    let try_password = |pw: String| {
        let anon = anon.clone();
        let url = format!("{}/api/v1/public/links/{token}/download", server.base);
        async move {
            anon.get(url)
                .header("x-link-password", pw)
                .send()
                .await
                .unwrap()
        }
    };
    for guess in ["a", "b", "c", "d", "e"] {
        assert_eq!(try_password(guess.to_string()).await.status(), 401);
    }
    // The link is now locked, even for the right password, and tells the caller how long.
    let locked = try_password("open-sesame".to_string()).await;
    assert_eq!(locked.status(), 429);
    assert!(locked.headers().contains_key("retry-after"));
    // The query-string form counts too.
    let via_query = anon
        .get(format!(
            "{}/api/v1/public/links/{token}/download?password=open-sesame",
            server.base
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(via_query.status(), 429);

    // A different link is not affected by that lock (the address has not hit its own cap).
    let other: Value = server
        .client
        .post(format!("{}/api/v1/share-links", server.base))
        .json(&json!({ "share_id": 1, "path": "secret.txt", "mode": "download", "password": "another-one" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let ok = anon
        .get(format!(
            "{}/api/v1/public/links/{}/download",
            server.base,
            other["token"].as_str().unwrap()
        ))
        .header("x-link-password", "another-one")
        .send()
        .await
        .unwrap();
    assert_eq!(ok.status(), 200);
    assert_eq!(ok.bytes().await.unwrap().as_ref(), b"top secret");
}

#[tokio::test]
async fn zip_entry_names_are_plain_even_when_a_file_name_holds_backslashes() {
    let (dir, server) = fresh().await;
    // Legal on Linux and macOS; extracting on Windows would treat the backslashes as folders.
    let name = r"..\..\evil.dll";
    if std::fs::write(dir.path().join("share").join(name), b"x").is_err() {
        return; // this file system cannot hold the name, so there is nothing to test
    }
    let zip = server
        .client
        .get(format!("{}/api/v1/shares/1/zip", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(zip.status(), 200);
    let bytes = zip.bytes().await.unwrap();
    let text = String::from_utf8_lossy(&bytes);
    assert!(
        !text.contains(r"..\"),
        "the entry name must not keep backslashes"
    );
    assert!(text.contains(".._.._evil.dll"));
}

#[tokio::test]
async fn upload_chunks_over_the_limit_are_refused_while_reading() {
    let (_dir, server) = fresh().await;
    let created: Value = server
        .client
        .post(format!("{}/api/v1/uploads", server.base))
        .json(&json!({ "share_id": 1, "directory": "", "filename": "big.bin", "total_size": 100u64 * 1024 * 1024 }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let id = created["id"].as_str().unwrap();
    let too_big = server
        .client
        .patch(format!("{}/api/v1/uploads/{id}", server.base))
        .header("upload-offset", "0")
        .body(vec![0u8; 33 * 1024 * 1024])
        .send()
        .await
        .unwrap();
    assert_eq!(too_big.status(), 413);
    let fine = server
        .client
        .patch(format!("{}/api/v1/uploads/{id}", server.base))
        .header("upload-offset", "0")
        .body(vec![0u8; 1024])
        .send()
        .await
        .unwrap();
    assert_eq!(fine.status(), 200);
}

#[cfg(unix)]
#[tokio::test]
async fn a_new_data_folder_is_private_to_the_server_user() {
    use std::os::unix::fs::PermissionsExt;
    let (_dir, server) = fresh().await;
    let mode = std::fs::metadata(&server.data)
        .unwrap()
        .permissions()
        .mode()
        & 0o777;
    assert_eq!(mode, 0o700);
}

/// Reverse proxies and tunnels (Cloudflare, Tailscale Serve, nginx, Caddy) put a public name in
/// `Origin` while the server sees its own address in `Host`. Those must keep working with the
/// session cookie, while a page on any other site must still be refused.
#[tokio::test]
async fn writes_through_a_reverse_proxy_or_tunnel_work_and_other_sites_are_still_refused() {
    let (dir, server) = fresh().await;
    let url = format!("{}/api/v1/shares/1/mkdir", server.base);
    let mut n = 0;
    let mut write = |headers: &[(&str, &str)]| {
        n += 1;
        let mut req = server
            .client
            .post(&url)
            .json(&json!({ "path": format!("dir{n}") }));
        for (k, v) in headers {
            req = req.header(*k, *v);
        }
        async move { req.send().await.unwrap().status().as_u16() }
    };

    // Cloudflare Tunnel / nginx / Caddy: Host rewritten to the local address, public name forwarded.
    let tunnel = [
        ("Origin", "https://nas.example.com"),
        ("X-Forwarded-Host", "nas.example.com"),
        ("X-Forwarded-Proto", "https"),
        ("X-Forwarded-For", "203.0.113.9"),
    ];
    assert_eq!(write(&tunnel).await, 201, "tunnel with X-Forwarded-Host");
    // A trycloudflare.com quick tunnel name, and a chain of two proxies.
    assert_eq!(
        write(&[
            ("Origin", "https://random-words.trycloudflare.com"),
            ("X-Forwarded-Host", "random-words.trycloudflare.com")
        ])
        .await,
        201
    );
    assert_eq!(
        write(&[
            ("Origin", "https://nas.example.com"),
            ("X-Forwarded-Host", "nas.example.com, 10.0.0.2:8080")
        ])
        .await,
        201,
        "proxy chain"
    );
    // A proxy that rewrites Host and sends no forwarded host: the browser's own Sec-Fetch-Site says same-origin.
    assert_eq!(
        write(&[
            ("Origin", "https://nas.example.com"),
            ("Sec-Fetch-Site", "same-origin")
        ])
        .await,
        201
    );
    // The host the browser used, with a Tailscale name or a `.local` name, arrives in Host.
    for host in ["mac.tail1234.ts.net", "mac-mini.local:8787"] {
        let origin = format!("http://{host}");
        assert_eq!(
            write(&[("Host", host), ("Origin", &origin)]).await,
            201,
            "{host}"
        );
    }

    // Another site, even through the same tunnel, is refused: it cannot forge the forwarded host
    // or Sec-Fetch-Site, so the Origin it sends does not match.
    let mut refused = 0;
    for headers in [
        vec![
            ("Origin", "https://evil.example"),
            ("X-Forwarded-Host", "nas.example.com"),
        ],
        vec![
            ("Origin", "https://evil.example"),
            ("Sec-Fetch-Site", "cross-site"),
        ],
        vec![
            ("Origin", "https://nas.example.com.evil.example"),
            ("X-Forwarded-Host", "nas.example.com"),
        ],
        vec![
            ("Origin", "https://nas.example.com"),
            ("Sec-Fetch-Site", "same-site"),
        ],
    ] {
        assert_eq!(write(&headers).await, 403, "{headers:?}");
        refused += 1;
    }
    assert_eq!(refused, 4);
    for name in ["dir1", "dir2", "dir3", "dir4", "dir5", "dir6"] {
        assert!(
            dir.path().join("share").join(name).is_dir(),
            "{name} was created"
        );
    }
    for n in 7..=10 {
        assert!(
            !dir.path().join("share").join(format!("dir{n}")).exists(),
            "refused write {n} must not create anything"
        );
    }
}

/// The phone and Mac app send a bearer token and no cookie. A cross-site `Origin` header, or none,
/// must not matter for them, including through a proxy.
#[tokio::test]
async fn the_app_with_a_bearer_token_is_not_subject_to_the_origin_check() {
    let (dir, server) = fresh().await;
    let login: Value = reqwest::Client::new()
        .post(format!("{}/api/v1/login", server.base))
        .json(&json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    let token = login["token"].as_str().unwrap();
    for (n, origin) in [
        None,
        Some("https://nas.example.com"),
        Some("https://evil.example"),
    ]
    .into_iter()
    .enumerate()
    {
        let mut req = reqwest::Client::new()
            .post(format!("{}/api/v1/shares/1/mkdir", server.base))
            .bearer_auth(token)
            .json(&json!({ "path": format!("app{n}") }));
        if let Some(origin) = origin {
            req = req
                .header("Origin", origin)
                .header("X-Forwarded-Host", "nas.example.com");
        }
        assert_eq!(req.send().await.unwrap().status(), 201, "{origin:?}");
        assert!(dir.path().join("share").join(format!("app{n}")).is_dir());
    }
}

/// The routes added by the thumbnail, backup, sample-files, conversion and MCP features follow the
/// same rules as the rest (docs/security-audit.md, "Who can call what"): no session is a `401`,
/// and the server-wide ones answer a member with `403`.
#[tokio::test]
async fn new_feature_routes_follow_the_audit_role_table() {
    use reqwest::Method;
    let (_dir, server) = fresh().await;
    let bob = member(&server).await;
    let anon = reqwest::Client::new();

    // (method, path, member may call it)
    let routes: [(Method, &str, bool); 13] = [
        (Method::GET, "/api/v1/shares/1/thumb?path=a.png", true),
        (
            Method::GET,
            "/api/v1/shares/1/convert-status?path=a.mkv",
            true,
        ),
        (Method::POST, "/api/v1/shares/1/convert", true),
        (Method::DELETE, "/api/v1/shares/1/convert", true),
        (Method::GET, "/api/v1/sample", true),
        (Method::POST, "/api/v1/sample", false),
        (Method::DELETE, "/api/v1/sample", false),
        (Method::GET, "/api/v1/system/backup", false),
        (Method::GET, "/api/v1/system/backup/status", false),
        (Method::GET, "/api/v1/mcp/settings", false),
        (Method::PUT, "/api/v1/mcp/settings", false),
        (Method::GET, "/api/v1/mcp/tokens", false),
        (Method::POST, "/api/v1/mcp/tokens", false),
    ];
    for (method, path, member_ok) in routes {
        let url = format!("{}{}", server.base, path);
        // The body must be valid for the route: a malformed one is rejected before the session is read.
        let body = match path {
            "/api/v1/mcp/settings" => json!({ "enabled": true }),
            "/api/v1/mcp/tokens" => json!({ "name": "x", "share_ids": [], "access": "read" }),
            _ => json!({ "path": "a.mkv" }),
        };
        let no_session = anon
            .request(method.clone(), &url)
            .json(&body)
            .send()
            .await
            .unwrap();
        assert_eq!(
            no_session.status(),
            401,
            "{method} {path} without a session"
        );
        let as_member = bob
            .request(method.clone(), &url)
            .json(&body)
            .send()
            .await
            .unwrap();
        if member_ok {
            assert_ne!(
                as_member.status(),
                403,
                "{method} {path} should be open to a member"
            );
        } else {
            assert_eq!(
                as_member.status(),
                403,
                "{method} {path} should be admin only"
            );
        }
    }
    let revoke = bob
        .delete(format!("{}/api/v1/mcp/tokens/abc", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(revoke.status(), 403);
    // The MCP endpoint itself is off by default (404) and, once on, takes only its own tokens (401).
    assert_eq!(
        anon.post(format!("{}/mcp", server.base))
            .json(&json!({}))
            .send()
            .await
            .unwrap()
            .status(),
        404
    );
}

/// The Space map is open to every signed-in account (one household pool of shares, like the rest of
/// housekeeping) and to nobody else. It reads the index only, so a share's real path is never in an answer.
#[tokio::test]
async fn space_map_follows_the_audit_role_table() {
    let (dir, server) = fresh().await;
    std::fs::write(dir.path().join("share").join("a.txt"), b"hello").unwrap();
    let bob = member(&server).await;
    let anon = reqwest::Client::new();
    let url = format!("{}/api/v1/housekeeping/space", server.base);

    assert_eq!(
        anon.get(&url)
            .query(&[("share_id", "1")])
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
    for client in [&server.client, &bob] {
        let response = client
            .get(&url)
            .query(&[("share_id", "1")])
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 200);
        let text = response.text().await.unwrap();
        assert!(
            !text.contains(dir.path().to_str().unwrap()),
            "the answer must not show where the share lives: {text}"
        );
    }
    // A share that does not exist is 404 for a member too, and the share's folder is never read from the client's path.
    let missing = bob
        .get(&url)
        .query(&[("share_id", "7")])
        .send()
        .await
        .unwrap();
    assert_eq!(missing.status(), 404);
    let escape = bob
        .get(&url)
        .query(&[("share_id", "1"), ("path", "../data")])
        .send()
        .await
        .unwrap();
    assert_eq!(escape.status(), 400);
}
