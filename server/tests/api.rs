use std::path::Path;

use hearth_server::build_app;

struct Running {
    base: String,
    client: reqwest::Client,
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
        client: reqwest::Client::builder()
            .cookie_store(true)
            .build()
            .unwrap(),
    }
}

async fn setup(server: &Running, share: &Path, read_only: bool) {
    let response = server
        .client
        .post(format!("{}/api/v1/setup", server.base))
        .json(&serde_json::json!({
            "username": "ada",
            "password": "correct horse",
            "shares": [{
                "name": "Media",
                "path": share,
                "writable": !read_only
            }],
            "backup": {
                "share_path": share,
                "folder": "Camera"
            }
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 201, "{}", response.text().await.unwrap());
}

#[tokio::test]
async fn setup_once_and_login() {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let data = dir.path().join("data");
    let server = start(&data).await;

    let status = server
        .client
        .get(format!("{}/api/v1/setup/status", server.base))
        .send()
        .await
        .unwrap()
        .json::<serde_json::Value>()
        .await
        .unwrap();
    assert_eq!(status["setup_required"], true);

    setup(&server, &share, false).await;

    let status = server
        .client
        .get(format!("{}/api/v1/setup/status", server.base))
        .send()
        .await
        .unwrap()
        .json::<serde_json::Value>()
        .await
        .unwrap();
    assert_eq!(status["setup_required"], false);

    let again = server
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
    assert_eq!(again.status(), 403);

    let bad = server
        .client
        .post(format!("{}/api/v1/login", server.base))
        .json(&serde_json::json!({ "username": "ada", "password": "wrong-password" }))
        .send()
        .await
        .unwrap();
    assert_eq!(bad.status(), 401);

    let good = server
        .client
        .post(format!("{}/api/v1/login", server.base))
        .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_eq!(good.status(), 200);
}

#[tokio::test]
async fn path_escape_is_rejected() {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    let sibling = dir.path().join("share2");
    std::fs::create_dir(&share).unwrap();
    std::fs::create_dir(&sibling).unwrap();
    std::fs::write(dir.path().join("outside.txt"), b"secret").unwrap();
    std::fs::write(sibling.join("secret.txt"), b"secret").unwrap();
    std::fs::write(share.join("ok.txt"), b"ok").unwrap();
    let data = dir.path().join("data");
    let server = start(&data).await;
    setup(&server, &share, false).await;

    let files = format!("{}/api/v1/shares/1/files", server.base);
    for path in ["../outside.txt", r"..\outside.txt", "../share2/secret.txt"] {
        let response = server
            .client
            .get(&files)
            .query(&[("path", path)])
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 400, "{path}");
    }

    let encoded = server
        .client
        .get(format!("{files}?path=%2e%2e%2foutside.txt"))
        .send()
        .await
        .unwrap();
    assert_eq!(encoded.status(), 400);

    let absolute = server
        .client
        .get(&files)
        .query(&[("path", sibling.join("secret.txt").to_str().unwrap())])
        .send()
        .await
        .unwrap();
    assert_eq!(absolute.status(), 400);

    let root_delete = server
        .client
        .delete(format!("{}/api/v1/shares/1/files?path=", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(root_delete.status(), 400);
}

#[tokio::test]
async fn upload_keeps_both_names() {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let data = dir.path().join("data");
    let server = start(&data).await;
    setup(&server, &share, false).await;

    for _ in 0..2 {
        let form = reqwest::multipart::Form::new().part(
            "file",
            reqwest::multipart::Part::bytes(b"hello".to_vec()).file_name("photo.jpg"),
        );
        let response = server
            .client
            .post(format!("{}/api/v1/shares/1/upload", server.base))
            .multipart(form)
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 201, "{}", response.text().await.unwrap());
    }
    assert!(share.join("photo.jpg").is_file());
    assert!(share.join("photo (2).jpg").is_file());

    let created = server
        .client
        .post(format!("{}/api/v1/uploads", server.base))
        .json(&serde_json::json!({
            "share_id": 1,
            "directory": "",
            "filename": "photo.jpg",
            "total_size": 4
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let body = created.json::<serde_json::Value>().await.unwrap();
    let id = body["id"].as_str().unwrap();
    let patched = server
        .client
        .patch(format!("{}/api/v1/uploads/{id}", server.base))
        .header("Upload-Offset", "0")
        .body(b"clip".to_vec())
        .send()
        .await
        .unwrap();
    assert_eq!(patched.status(), 200, "{}", patched.text().await.unwrap());
    let finished = server
        .client
        .post(format!("{}/api/v1/uploads/{id}/complete", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(finished.status(), 200, "{}", finished.text().await.unwrap());
    let stored = finished.json::<serde_json::Value>().await.unwrap();
    assert_eq!(stored["name"], "photo (3).jpg");
}

#[tokio::test]
async fn backup_skips_duplicates_and_stays_inside_share() {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let data = dir.path().join("data");
    let server = start(&data).await;
    setup(&server, &share, false).await;

    let check = server
        .client
        .post(format!("{}/api/v1/backup/check", server.base))
        .json(&serde_json::json!({
            "device_id": "phone-1",
            "device_name": "Pixel",
            "items": [{
                "asset_id": "A1",
                "filename": "IMG.jpg",
                "size": 4,
                "taken_at": "2026-05-01T12:00:00Z"
            }]
        }))
        .send()
        .await
        .unwrap()
        .json::<serde_json::Value>()
        .await
        .unwrap();
    assert_eq!(check["missing"], serde_json::json!(["A1"]));

    let form = reqwest::multipart::Form::new()
        .text("asset_id", "A1")
        .text("device_id", "phone-1")
        .text("device_name", "../escape")
        .text("filename", "IMG.jpg")
        .text("taken_at", "2026-05-01T12:00:00Z")
        .part(
            "file",
            reqwest::multipart::Part::bytes(b"jpeg".to_vec()).file_name("IMG.jpg"),
        );
    let uploaded = server
        .client
        .post(format!("{}/api/v1/backup/upload", server.base))
        .multipart(form)
        .send()
        .await
        .unwrap();
    assert_eq!(uploaded.status(), 201, "{}", uploaded.text().await.unwrap());
    let stored = share.join("Camera").join("escape").join("2026").join("05").join("IMG.jpg");
    assert!(stored.is_file(), "{}", stored.display());
    assert!(!dir.path().join("escape").exists());

    let check = server
        .client
        .post(format!("{}/api/v1/backup/check", server.base))
        .json(&serde_json::json!({
            "device_id": "phone-1",
            "device_name": "Pixel",
            "items": [{
                "asset_id": "A1",
                "filename": "IMG.jpg",
                "size": 4,
                "taken_at": "2026-05-01T12:00:00Z"
            }]
        }))
        .send()
        .await
        .unwrap()
        .json::<serde_json::Value>()
        .await
        .unwrap();
    assert_eq!(check["missing"], serde_json::json!([]));

    let form = reqwest::multipart::Form::new()
        .text("asset_id", "A1")
        .text("device_id", "phone-1")
        .text("device_name", "Pixel")
        .text("filename", "IMG.jpg")
        .text("taken_at", "2026-05-01T12:00:00Z")
        .part(
            "file",
            reqwest::multipart::Part::bytes(b"jpeg".to_vec()).file_name("IMG.jpg"),
        );
    let again = server
        .client
        .post(format!("{}/api/v1/backup/upload", server.base))
        .multipart(form)
        .send()
        .await
        .unwrap();
    let status = again.status();
    let body = again.json::<serde_json::Value>().await.unwrap();
    assert_eq!(status, 200, "{body}");
    assert_eq!(body["skipped"], true);
}

#[tokio::test]
async fn read_only_share_rejects_writes() {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    std::fs::write(share.join("keep.txt"), b"keep").unwrap();
    let data = dir.path().join("data");
    let server = start(&data).await;
    setup(&server, &share, true).await;

    let form = reqwest::multipart::Form::new().part(
        "file",
        reqwest::multipart::Part::bytes(b"no".to_vec()).file_name("no.txt"),
    );
    let upload = server
        .client
        .post(format!("{}/api/v1/shares/1/upload", server.base))
        .multipart(form)
        .send()
        .await
        .unwrap();
    assert_eq!(upload.status(), 403);

    let mkdir = server
        .client
        .post(format!("{}/api/v1/shares/1/mkdir", server.base))
        .json(&serde_json::json!({ "path": "new" }))
        .send()
        .await
        .unwrap();
    assert_eq!(mkdir.status(), 403);

    let rename = server
        .client
        .post(format!("{}/api/v1/shares/1/rename", server.base))
        .json(&serde_json::json!({ "from": "keep.txt", "to": "gone.txt" }))
        .send()
        .await
        .unwrap();
    assert_eq!(rename.status(), 403);

    let delete = server
        .client
        .delete(format!("{}/api/v1/shares/1/files", server.base))
        .query(&[("path", "keep.txt")])
        .send()
        .await
        .unwrap();
    assert_eq!(delete.status(), 403);
    assert!(share.join("keep.txt").is_file());
}

async fn login_as(server: &Running, username: &str, password: &str) -> reqwest::Response {
    server
        .client
        .post(format!("{}/api/v1/login", server.base))
        .json(&serde_json::json!({ "username": username, "password": password }))
        .send()
        .await
        .unwrap()
}

async fn fresh_server() -> (tempfile::TempDir, Running) {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let server = start(&dir.path().join("data")).await;
    setup(&server, &share, false).await;
    (dir, server)
}

#[tokio::test]
async fn login_locks_after_five_failures() {
    let (_dir, server) = fresh_server().await;
    for _ in 0..5 {
        assert_eq!(login_as(&server, "ada", "wrong-password").await.status(), 401);
    }
    let locked = login_as(&server, "ada", "correct horse").await;
    assert_eq!(locked.status(), 429);
    let header: u64 = locked
        .headers()
        .get("retry-after")
        .expect("retry-after header")
        .to_str()
        .unwrap()
        .parse()
        .unwrap();
    assert!((1..=900).contains(&header));
    let body = locked.json::<serde_json::Value>().await.unwrap();
    assert_eq!(body["error"], "too many attempts");
    assert!((1..=900).contains(&body["retry_after_seconds"].as_u64().unwrap()));
}

#[tokio::test]
async fn successful_login_resets_username_counter() {
    let (_dir, server) = fresh_server().await;
    for _ in 0..4 {
        assert_eq!(login_as(&server, "ada", "wrong-password").await.status(), 401);
    }
    assert_eq!(login_as(&server, "ada", "correct horse").await.status(), 200);
    for _ in 0..4 {
        assert_eq!(login_as(&server, "ada", "wrong-password").await.status(), 401);
    }
}

#[tokio::test]
async fn lockout_is_per_username() {
    let (_dir, server) = fresh_server().await;
    for _ in 0..5 {
        login_as(&server, "ada", "wrong-password").await;
    }
    assert_eq!(login_as(&server, "bob", "whatever-pass").await.status(), 401);
}

#[tokio::test]
async fn unknown_username_failures_lock_too() {
    let (_dir, server) = fresh_server().await;
    for _ in 0..5 {
        assert_eq!(login_as(&server, "ghost", "whatever-pass").await.status(), 401);
    }
    assert_eq!(login_as(&server, "ghost", "whatever-pass").await.status(), 429);
}

#[tokio::test]
async fn ip_cap_blocks_new_usernames() {
    let (_dir, server) = fresh_server().await;
    for i in 0..20 {
        assert_eq!(login_as(&server, &format!("user{i}"), "whatever-pass").await.status(), 401);
    }
    assert_eq!(login_as(&server, "brand-new", "whatever-pass").await.status(), 429);
}

#[tokio::test]
async fn existing_login_still_works() {
    let (_dir, server) = fresh_server().await;
    let ok = login_as(&server, "ada", "correct horse").await;
    assert_eq!(ok.status(), 200);
    assert!(ok.json::<serde_json::Value>().await.unwrap()["token"].as_str().unwrap().len() == 64);
}

#[tokio::test]
async fn parallel_wrong_logins_cannot_beat_the_lock() {
    let (_dir, server) = fresh_server().await;
    let server = std::sync::Arc::new(server);
    let mut tasks = Vec::new();
    for _ in 0..30 {
        let server = server.clone();
        tasks.push(tokio::spawn(async move {
            login_as(&server, "ada", "wrong-password").await.status().as_u16()
        }));
    }
    let mut unauthorized = 0;
    let mut locked = 0;
    for task in tasks {
        match task.await.unwrap() {
            401 => unauthorized += 1,
            429 => locked += 1,
            other => panic!("unexpected status {other}"),
        }
    }
    assert!(unauthorized <= 5, "{unauthorized} guesses got through");
    assert_eq!(unauthorized + locked, 30);
}
