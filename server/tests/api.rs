use std::path::{Path, PathBuf};

use pocket_nas_server::{build_app, build_app_with_ffmpeg};

struct Running {
    base: String,
    client: reqwest::Client,
}

async fn start_with_ffmpeg(data: &Path, ffmpeg: Option<PathBuf>) -> Running {
    let app = build_app_with_ffmpeg(data.to_path_buf(), ffmpeg);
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
    let stored = share
        .join("Camera")
        .join("escape")
        .join("2026")
        .join("05")
        .join("IMG.jpg");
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
        assert_eq!(
            login_as(&server, "ada", "wrong-password").await.status(),
            401
        );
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
        assert_eq!(
            login_as(&server, "ada", "wrong-password").await.status(),
            401
        );
    }
    assert_eq!(
        login_as(&server, "ada", "correct horse").await.status(),
        200
    );
    for _ in 0..4 {
        assert_eq!(
            login_as(&server, "ada", "wrong-password").await.status(),
            401
        );
    }
}

#[tokio::test]
async fn lockout_is_per_username() {
    let (_dir, server) = fresh_server().await;
    for _ in 0..5 {
        login_as(&server, "ada", "wrong-password").await;
    }
    assert_eq!(
        login_as(&server, "bob", "whatever-pass").await.status(),
        401
    );
}

#[tokio::test]
async fn unknown_username_failures_lock_too() {
    let (_dir, server) = fresh_server().await;
    for _ in 0..5 {
        assert_eq!(
            login_as(&server, "ghost", "whatever-pass").await.status(),
            401
        );
    }
    assert_eq!(
        login_as(&server, "ghost", "whatever-pass").await.status(),
        429
    );
}

#[tokio::test]
async fn ip_cap_blocks_new_usernames() {
    let (_dir, server) = fresh_server().await;
    for i in 0..20 {
        assert_eq!(
            login_as(&server, &format!("user{i}"), "whatever-pass")
                .await
                .status(),
            401
        );
    }
    assert_eq!(
        login_as(&server, "brand-new", "whatever-pass")
            .await
            .status(),
        429
    );
}

#[tokio::test]
async fn existing_login_still_works() {
    let (_dir, server) = fresh_server().await;
    let ok = login_as(&server, "ada", "correct horse").await;
    assert_eq!(ok.status(), 200);
    assert!(
        ok.json::<serde_json::Value>().await.unwrap()["token"]
            .as_str()
            .unwrap()
            .len()
            == 64
    );
}

#[tokio::test]
async fn parallel_wrong_logins_cannot_beat_the_lock() {
    let (_dir, server) = fresh_server().await;
    let server = std::sync::Arc::new(server);
    let mut tasks = Vec::new();
    for _ in 0..30 {
        let server = server.clone();
        tasks.push(tokio::spawn(async move {
            login_as(&server, "ada", "wrong-password")
                .await
                .status()
                .as_u16()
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

const MAC_CHROME: &str = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

fn client_with_agent(agent: Option<&str>) -> reqwest::Client {
    let mut builder = reqwest::Client::builder().cookie_store(true);
    if let Some(agent) = agent {
        builder = builder.user_agent(agent);
    }
    builder.build().unwrap()
}

async fn sign_in(server: &Running, client: &reqwest::Client, device_name: Option<&str>) -> String {
    let response = client
        .post(format!("{}/api/v1/login", server.base))
        .json(&serde_json::json!({
            "username": "ada",
            "password": "correct horse",
            "device_name": device_name,
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    response.json::<serde_json::Value>().await.unwrap()["token"]
        .as_str()
        .unwrap()
        .to_string()
}

async fn sessions_of(server: &Running, client: &reqwest::Client) -> Vec<serde_json::Value> {
    let response = client
        .get(format!("{}/api/v1/sessions", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    response.json::<serde_json::Value>().await.unwrap()["sessions"]
        .as_array()
        .unwrap()
        .clone()
}

async fn status_of_me(server: &Running, client: &reqwest::Client) -> u16 {
    client
        .get(format!("{}/api/v1/me", server.base))
        .send()
        .await
        .unwrap()
        .status()
        .as_u16()
}

#[tokio::test]
async fn sessions_list_marks_current_and_shows_device_name() {
    let (_dir, server) = fresh_server().await;
    let phone = client_with_agent(None);
    sign_in(&server, &phone, Some("  Pixel 8 ")).await;
    let list = sessions_of(&server, &phone).await;
    assert_eq!(list.len(), 2);
    let current: Vec<_> = list.iter().filter(|s| s["current"] == true).collect();
    assert_eq!(current.len(), 1);
    assert_eq!(current[0]["device_name"], "Pixel 8");
    let other = list.iter().find(|s| s["current"] == false).unwrap();
    assert_eq!(other["device_name"], "Unknown device");
    for s in &list {
        assert_eq!(s["id"].as_str().unwrap().len(), 16);
        assert!(s["created_at"].as_str().unwrap().ends_with('Z'));
        assert!(s["last_seen_at"].as_str().unwrap().ends_with('Z'));
        assert!(s["ip"].is_string());
    }
}

#[tokio::test]
async fn login_without_device_name_uses_user_agent() {
    let (_dir, server) = fresh_server().await;
    let mac = client_with_agent(Some(MAC_CHROME));
    sign_in(&server, &mac, None).await;
    let list = sessions_of(&server, &mac).await;
    let current = list.iter().find(|s| s["current"] == true).unwrap();
    assert_eq!(current["device_name"], "Chrome on macOS");
}

#[tokio::test]
async fn revoke_other_session_signs_it_out() {
    let (_dir, server) = fresh_server().await;
    let b = client_with_agent(None);
    sign_in(&server, &b, Some("B")).await;
    let list = sessions_of(&server, &server.client).await;
    let b_id = list.iter().find(|s| s["device_name"] == "B").unwrap()["id"]
        .as_str()
        .unwrap()
        .to_string();
    let response = server
        .client
        .delete(format!("{}/api/v1/sessions/{b_id}", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 204);
    assert_eq!(status_of_me(&server, &b).await, 401);
    assert_eq!(status_of_me(&server, &server.client).await, 200);
    assert_eq!(sessions_of(&server, &server.client).await.len(), 1);
}

#[tokio::test]
async fn revoke_unknown_id_is_404() {
    let (_dir, server) = fresh_server().await;
    let response = server
        .client
        .delete(format!("{}/api/v1/sessions/0123456789abcdef", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 404);
}

#[tokio::test]
async fn revoke_current_session_clears_cookie_and_signs_out() {
    let (_dir, server) = fresh_server().await;
    let list = sessions_of(&server, &server.client).await;
    let id = list[0]["id"].as_str().unwrap().to_string();
    let response = server
        .client
        .delete(format!("{}/api/v1/sessions/{id}", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 204);
    let cookies: Vec<_> = response
        .headers()
        .get_all("set-cookie")
        .iter()
        .map(|v| v.to_str().unwrap().to_string())
        .collect();
    assert!(
        cookies
            .iter()
            .any(|c| c.starts_with("pocket_nas_session=;") && c.contains("Max-Age=0")),
        "{cookies:?}"
    );
    assert_eq!(status_of_me(&server, &server.client).await, 401);
}

#[tokio::test]
async fn revoke_others_keeps_current() {
    let (_dir, server) = fresh_server().await;
    let b = client_with_agent(None);
    let c = client_with_agent(None);
    sign_in(&server, &b, Some("B")).await;
    sign_in(&server, &c, Some("C")).await;
    let response = server
        .client
        .post(format!("{}/api/v1/sessions/revoke-others", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(
        response.json::<serde_json::Value>().await.unwrap()["revoked"],
        2
    );
    assert_eq!(status_of_me(&server, &server.client).await, 200);
    assert_eq!(status_of_me(&server, &b).await, 401);
    assert_eq!(status_of_me(&server, &c).await, 401);
}

#[tokio::test]
async fn session_id_cannot_authenticate() {
    let (_dir, server) = fresh_server().await;
    let list = sessions_of(&server, &server.client).await;
    let id = list[0]["id"].as_str().unwrap();
    let response = reqwest::Client::new()
        .get(format!("{}/api/v1/me", server.base))
        .bearer_auth(id)
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 401);
}

#[tokio::test]
async fn sessions_require_login() {
    let (_dir, server) = fresh_server().await;
    let anon = reqwest::Client::new();
    for (method, path) in [
        ("GET", "sessions"),
        ("DELETE", "sessions/0123456789abcdef"),
        ("POST", "sessions/revoke-others"),
        ("GET", "backup/devices"),
    ] {
        let response = anon
            .request(
                method.parse().unwrap(),
                format!("{}/api/v1/{path}", server.base),
            )
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 401, "{method} {path}");
    }
}

#[tokio::test]
async fn backup_devices_aggregates_assets() {
    let (_dir, server) = fresh_server().await;
    for (asset, device, name, taken) in [
        ("A1", "phone-1", "Pixel", "2026-05-01T12:00:00Z"),
        ("A2", "phone-1", "Pixel", "2026-05-02T12:00:00Z"),
        ("B1", "tablet-1", "Tab", "2026-04-01T12:00:00Z"),
    ] {
        let form = reqwest::multipart::Form::new()
            .text("asset_id", asset)
            .text("device_id", device)
            .text("device_name", name)
            .text("filename", format!("{asset}.jpg"))
            .text("taken_at", taken)
            .part(
                "file",
                reqwest::multipart::Part::bytes(vec![7u8; 10]).file_name(format!("{asset}.jpg")),
            );
        let response = server
            .client
            .post(format!("{}/api/v1/backup/upload", server.base))
            .multipart(form)
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 201, "{}", response.text().await.unwrap());
    }
    let response = server
        .client
        .get(format!("{}/api/v1/backup/devices", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    let devices = response.json::<serde_json::Value>().await.unwrap()["devices"]
        .as_array()
        .unwrap()
        .clone();
    assert_eq!(devices.len(), 2);
    let phone = devices
        .iter()
        .find(|d| d["device_id"] == "phone-1")
        .unwrap();
    assert_eq!(phone["device_name"], "Pixel");
    assert_eq!(phone["photos"], 2);
    assert_eq!(phone["bytes"], 20);
    assert!(phone["last_backup_at"].as_str().unwrap().ends_with('Z'));
    let tablet = devices
        .iter()
        .find(|d| d["device_id"] == "tablet-1")
        .unwrap();
    assert_eq!(tablet["photos"], 1);
}

#[tokio::test]
async fn backup_devices_is_empty_before_any_backup() {
    let (_dir, server) = fresh_server().await;
    let response = server
        .client
        .get(format!("{}/api/v1/backup/devices", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(
        response.json::<serde_json::Value>().await.unwrap()["devices"]
            .as_array()
            .unwrap()
            .len(),
        0
    );
}

#[tokio::test]
async fn logout_clears_the_session_cookie() {
    let (_dir, server) = fresh_server().await;
    let response = server
        .client
        .post(format!("{}/api/v1/logout", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 204);
    let cookies: Vec<_> = response
        .headers()
        .get_all("set-cookie")
        .iter()
        .map(|v| v.to_str().unwrap().to_string())
        .collect();
    assert!(
        cookies
            .iter()
            .any(|c| c.starts_with("pocket_nas_session=;") && c.contains("Max-Age=0")),
        "{cookies:?}"
    );
    assert!(
        cookies.iter().any(|c| c.starts_with("hearth_session=;")),
        "{cookies:?}"
    );
    assert!(
        cookies.iter().any(|c| c.starts_with("nas_session=;")),
        "{cookies:?}"
    );
    assert_eq!(status_of_me(&server, &server.client).await, 401);
}

fn share_dir(dir: &tempfile::TempDir) -> std::path::PathBuf {
    dir.path().join("share")
}

async fn delete_path(server: &Running, path: &str) -> reqwest::Response {
    server
        .client
        .delete(format!("{}/api/v1/shares/1/files", server.base))
        .query(&[("path", path)])
        .send()
        .await
        .unwrap()
}

async fn listing_names(server: &Running, path: &str) -> Vec<String> {
    let response = server
        .client
        .get(format!("{}/api/v1/shares/1/files", server.base))
        .query(&[("path", path)])
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    response.json::<serde_json::Value>().await.unwrap()["entries"]
        .as_array()
        .unwrap()
        .iter()
        .map(|e| e["name"].as_str().unwrap().to_string())
        .collect()
}

fn trash_entries(share: &std::path::Path) -> Vec<std::path::PathBuf> {
    match std::fs::read_dir(share.join(".hearth-trash")) {
        Ok(rd) => rd.map(|e| e.unwrap().path()).collect(),
        Err(_) => Vec::new(),
    }
}

#[tokio::test]
async fn delete_moves_file_to_trash_instead_of_removing() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"hello").unwrap();
    assert_eq!(delete_path(&server, "a.txt").await.status(), 204);
    assert!(!share.join("a.txt").exists());
    assert!(!listing_names(&server, "")
        .await
        .contains(&"a.txt".to_string()));
    let kept = trash_entries(&share);
    assert_eq!(kept.len(), 1);
    let name = kept[0].file_name().unwrap().to_string_lossy().into_owned();
    assert_eq!(name.len(), 16);
    assert!(name.chars().all(|c| c.is_ascii_hexdigit()));
    assert_eq!(std::fs::read(&kept[0]).unwrap(), b"hello");
}

#[tokio::test]
async fn delete_folder_moves_the_whole_folder() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join("d/sub")).unwrap();
    std::fs::write(share.join("d/sub/x.txt"), b"x").unwrap();
    assert_eq!(delete_path(&server, "d").await.status(), 204);
    assert!(!share.join("d").exists());
    let kept = trash_entries(&share);
    assert_eq!(kept.len(), 1);
    assert_eq!(std::fs::read(kept[0].join("sub/x.txt")).unwrap(), b"x");
}

#[tokio::test]
async fn trash_folder_is_hidden_from_root_listing() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"hello").unwrap();
    delete_path(&server, "a.txt").await;
    assert!(share.join(".hearth-trash").is_dir());
    assert!(!listing_names(&server, "")
        .await
        .iter()
        .any(|n| n.starts_with(".hearth-trash")));
}

#[tokio::test]
async fn reserved_name_rejected_by_every_operation() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.txt"), b"hello").unwrap();
    let base = format!("{}/api/v1/shares/1", server.base);
    let c = &server.client;
    let reserved = ".hearth-trash";
    let results = vec![
        (
            "list",
            c.get(format!("{base}/files"))
                .query(&[("path", reserved)])
                .send()
                .await
                .unwrap(),
        ),
        (
            "download",
            c.get(format!("{base}/download"))
                .query(&[("path", format!("{reserved}/x"))])
                .send()
                .await
                .unwrap(),
        ),
        (
            "mkdir",
            c.post(format!("{base}/mkdir"))
                .json(&serde_json::json!({ "path": reserved }))
                .send()
                .await
                .unwrap(),
        ),
        (
            "rename from",
            c.post(format!("{base}/rename"))
                .json(&serde_json::json!({ "from": reserved, "to": "x" }))
                .send()
                .await
                .unwrap(),
        ),
        (
            "rename to",
            c.post(format!("{base}/rename"))
                .json(&serde_json::json!({ "from": "a.txt", "to": format!("{reserved}/a.txt") }))
                .send()
                .await
                .unwrap(),
        ),
        ("delete", delete_path(&server, reserved).await),
        (
            "upload",
            c.post(format!("{base}/upload"))
                .query(&[("path", reserved)])
                .multipart(reqwest::multipart::Form::new().part(
                    "file",
                    reqwest::multipart::Part::bytes(vec![1]).file_name("x.txt"),
                ))
                .send()
                .await
                .unwrap(),
        ),
        (
            "backup folder",
            c.put(format!("{}/api/v1/settings/backup", server.base))
                .json(&serde_json::json!({ "share_id": 1, "folder": reserved }))
                .send()
                .await
                .unwrap(),
        ),
    ];
    for (what, response) in results {
        assert_eq!(response.status(), 400, "{what}");
    }
}

#[tokio::test]
async fn read_only_share_still_rejects_delete() {
    let dir = tempfile::tempdir().unwrap();
    let share = share_dir(&dir);
    std::fs::create_dir(&share).unwrap();
    std::fs::write(share.join("a.txt"), b"hello").unwrap();
    let server = start(&dir.path().join("data")).await;
    setup(&server, &share, true).await;
    assert_eq!(delete_path(&server, "a.txt").await.status(), 403);
    assert!(share.join("a.txt").exists());
}

#[tokio::test]
async fn offline_share_delete_is_503() {
    let (dir, server) = fresh_server().await;
    std::fs::rename(share_dir(&dir), dir.path().join("moved-away")).unwrap();
    assert_eq!(delete_path(&server, "a.txt").await.status(), 503);
}

#[tokio::test]
async fn delete_share_root_is_still_rejected() {
    let (_dir, server) = fresh_server().await;
    assert_eq!(delete_path(&server, "").await.status(), 400);
}

async fn get_trash(server: &Running) -> serde_json::Value {
    let response = server
        .client
        .get(format!("{}/api/v1/trash", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    response.json().await.unwrap()
}

async fn restore(server: &Running, id: &str) -> reqwest::Response {
    server
        .client
        .post(format!("{}/api/v1/trash/{id}/restore", server.base))
        .send()
        .await
        .unwrap()
}

fn first_trash_id(trash: &serde_json::Value) -> String {
    trash["items"][0]["id"].as_str().unwrap().to_string()
}

async fn set_writable(server: &Running, writable: bool) {
    let response = server
        .client
        .patch(format!("{}/api/v1/shares/1", server.base))
        .json(&serde_json::json!({ "writable": writable }))
        .send()
        .await
        .unwrap();
    assert!(response.status().is_success(), "{}", response.status());
}

#[tokio::test]
async fn trash_lists_deleted_items_newest_first() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"12345").unwrap();
    std::fs::create_dir(share.join("folder")).unwrap();
    std::fs::write(share.join("folder/inner.txt"), b"123").unwrap();
    delete_path(&server, "a.txt").await;
    tokio::time::sleep(std::time::Duration::from_millis(1100)).await;
    delete_path(&server, "folder").await;
    let trash = get_trash(&server).await;
    assert_eq!(trash["retention_days"], 30);
    let items = trash["items"].as_array().unwrap();
    assert_eq!(items.len(), 2);
    assert_eq!(items[0]["name"], "folder");
    assert_eq!(items[0]["is_dir"], true);
    assert_eq!(items[0]["size"], 3);
    assert_eq!(items[1]["name"], "a.txt");
    assert_eq!(items[1]["original_path"], "a.txt");
    assert_eq!(items[1]["size"], 5);
    assert_eq!(items[1]["share_id"], 1);
    assert_eq!(items[1]["share_name"], "Media");
    let deleted =
        chrono::DateTime::parse_from_rfc3339(items[1]["deleted_at"].as_str().unwrap()).unwrap();
    let expires =
        chrono::DateTime::parse_from_rfc3339(items[1]["expires_at"].as_str().unwrap()).unwrap();
    assert_eq!(expires - deleted, chrono::Duration::days(30));
}

#[tokio::test]
async fn restore_puts_file_back_at_original_path() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"hello").unwrap();
    delete_path(&server, "a.txt").await;
    let id = first_trash_id(&get_trash(&server).await);
    let response = restore(&server, &id).await;
    assert_eq!(response.status(), 200);
    assert_eq!(
        response.json::<serde_json::Value>().await.unwrap()["path"],
        "a.txt"
    );
    assert_eq!(std::fs::read(share.join("a.txt")).unwrap(), b"hello");
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        0
    );
    assert!(trash_entries(&share).is_empty());
}

#[tokio::test]
async fn restore_same_name_twice_uses_keep_both_rule() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"one").unwrap();
    delete_path(&server, "a.txt").await;
    std::fs::write(share.join("a.txt"), b"two").unwrap();
    delete_path(&server, "a.txt").await;
    let ids: Vec<String> = get_trash(&server).await["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| i["id"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(ids.len(), 2);
    let mut paths = Vec::new();
    for id in &ids {
        let response = restore(&server, id).await;
        assert_eq!(response.status(), 200);
        paths.push(
            response.json::<serde_json::Value>().await.unwrap()["path"]
                .as_str()
                .unwrap()
                .to_string(),
        );
    }
    paths.sort();
    assert_eq!(paths, ["a (2).txt", "a.txt"]);
    let contents: std::collections::BTreeSet<Vec<u8>> =
        [share.join("a.txt"), share.join("a (2).txt")]
            .iter()
            .map(|p| std::fs::read(p).unwrap())
            .collect();
    assert_eq!(
        contents,
        [b"one".to_vec(), b"two".to_vec()].into_iter().collect()
    );
}

#[tokio::test]
async fn restore_recreates_missing_parent() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir(share.join("d")).unwrap();
    std::fs::write(share.join("d/a.txt"), b"x").unwrap();
    delete_path(&server, "d/a.txt").await;
    delete_path(&server, "d").await;
    let items = get_trash(&server).await["items"]
        .as_array()
        .unwrap()
        .clone();
    let file = items.iter().find(|i| i["name"] == "a.txt").unwrap();
    let response = restore(&server, file["id"].as_str().unwrap()).await;
    assert_eq!(response.status(), 200);
    assert_eq!(
        response.json::<serde_json::Value>().await.unwrap()["path"],
        "d/a.txt"
    );
    assert_eq!(std::fs::read(share.join("d/a.txt")).unwrap(), b"x");
}

#[tokio::test]
async fn restore_conflicts_when_parent_became_a_file() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir(share.join("d")).unwrap();
    std::fs::write(share.join("d/a.txt"), b"x").unwrap();
    delete_path(&server, "d/a.txt").await;
    delete_path(&server, "d").await;
    std::fs::write(share.join("d"), b"now a file").unwrap();
    let items = get_trash(&server).await["items"]
        .as_array()
        .unwrap()
        .clone();
    let file = items.iter().find(|i| i["name"] == "a.txt").unwrap();
    assert_eq!(
        restore(&server, file["id"].as_str().unwrap())
            .await
            .status(),
        409
    );
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        2,
        "nothing was lost"
    );
}

#[tokio::test]
async fn restore_unknown_id_is_404() {
    let (_dir, server) = fresh_server().await;
    assert_eq!(restore(&server, "0123456789abcdef").await.status(), 404);
}

#[tokio::test]
async fn restore_on_read_only_share_is_403() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.txt"), b"x").unwrap();
    delete_path(&server, "a.txt").await;
    set_writable(&server, false).await;
    let id = first_trash_id(&get_trash(&server).await);
    assert_eq!(restore(&server, &id).await.status(), 403);
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        1
    );
    assert_eq!(trash_entries(&share_dir(&dir)).len(), 1);
}

#[tokio::test]
async fn restore_on_offline_share_is_503() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.txt"), b"x").unwrap();
    delete_path(&server, "a.txt").await;
    let id = first_trash_id(&get_trash(&server).await);
    std::fs::rename(share_dir(&dir), dir.path().join("moved-away")).unwrap();
    assert_eq!(restore(&server, &id).await.status(), 503);
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        1,
        "listing still works offline"
    );
}

#[tokio::test]
async fn permanent_delete_removes_file_and_row() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"x").unwrap();
    delete_path(&server, "a.txt").await;
    let id = first_trash_id(&get_trash(&server).await);
    let url = format!("{}/api/v1/trash/{id}", server.base);
    assert_eq!(
        server.client.delete(&url).send().await.unwrap().status(),
        204
    );
    assert!(trash_entries(&share).is_empty());
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        0
    );
    assert_eq!(
        server.client.delete(&url).send().await.unwrap().status(),
        404
    );
}

#[tokio::test]
async fn permanent_delete_on_read_only_share_is_403() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.txt"), b"x").unwrap();
    delete_path(&server, "a.txt").await;
    set_writable(&server, false).await;
    let id = first_trash_id(&get_trash(&server).await);
    let response = server
        .client
        .delete(format!("{}/api/v1/trash/{id}", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 403);
    assert_eq!(trash_entries(&share_dir(&dir)).len(), 1);
}

#[tokio::test]
async fn empty_trash_returns_count_and_clears_disk() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for name in ["a.txt", "b.txt", "c.txt"] {
        std::fs::write(share.join(name), b"x").unwrap();
        delete_path(&server, name).await;
    }
    let response = server
        .client
        .delete(format!("{}/api/v1/trash", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(
        response.json::<serde_json::Value>().await.unwrap()["deleted"],
        3
    );
    assert!(trash_entries(&share).is_empty());
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        0
    );
}

#[tokio::test]
async fn trash_requires_login() {
    let (_dir, server) = fresh_server().await;
    let anon = reqwest::Client::new();
    for (method, path) in [
        ("GET", "trash"),
        ("POST", "trash/0123456789abcdef/restore"),
        ("DELETE", "trash/0123456789abcdef"),
        ("DELETE", "trash"),
    ] {
        let response = anon
            .request(
                method.parse().unwrap(),
                format!("{}/api/v1/{path}", server.base),
            )
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 401, "{method} {path}");
    }
}

#[cfg(unix)]
#[tokio::test]
async fn a_symlink_cannot_reach_the_trash_by_another_name() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"secret").unwrap();
    delete_path(&server, "a.txt").await;
    let id = trash_entries(&share)[0]
        .file_name()
        .unwrap()
        .to_string_lossy()
        .into_owned();
    std::os::unix::fs::symlink(&share, share.join("link")).unwrap();
    let base = format!("{}/api/v1/shares/1", server.base);
    let via = format!("link/.hearth-trash/{id}");
    let listed = server
        .client
        .get(format!("{base}/files"))
        .query(&[("path", "link/.hearth-trash")])
        .send()
        .await
        .unwrap();
    assert_eq!(listed.status(), 400, "listing the trash through a link");
    let download = server
        .client
        .get(format!("{base}/download"))
        .query(&[("path", via.as_str())])
        .send()
        .await
        .unwrap();
    assert_eq!(download.status(), 400, "downloading through a link");
    assert_eq!(
        delete_path(&server, &via).await.status(),
        400,
        "deleting through a link"
    );
    assert_eq!(
        trash_entries(&share).len(),
        1,
        "the trashed file is untouched"
    );
}

#[tokio::test]
async fn restore_and_delete_keep_the_row_when_the_trash_folder_is_gone() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.txt"), b"x").unwrap();
    delete_path(&server, "a.txt").await;
    let id = first_trash_id(&get_trash(&server).await);
    // Looks like a disk that is not mounted: the share folder exists, the trash inside it does not.
    let hidden = dir.path().join("trash-parked");
    std::fs::rename(share.join(".hearth-trash"), &hidden).unwrap();
    assert_eq!(restore(&server, &id).await.status(), 503);
    let delete = server
        .client
        .delete(format!("{}/api/v1/trash/{id}", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(delete.status(), 503);
    assert_eq!(
        get_trash(&server).await["items"].as_array().unwrap().len(),
        1,
        "the row survives"
    );
    std::fs::rename(&hidden, share.join(".hearth-trash")).unwrap();
    assert_eq!(
        restore(&server, &id).await.status(),
        200,
        "and works once the disk is back"
    );
    assert_eq!(std::fs::read(share.join("a.txt")).unwrap(), b"x");
}

#[tokio::test]
async fn concurrent_restores_of_the_same_name_never_overwrite_each_other() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for n in 0..8 {
        std::fs::write(share.join("a.txt"), format!("file-{n}")).unwrap();
        delete_path(&server, "a.txt").await;
    }
    let ids: Vec<String> = get_trash(&server).await["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| i["id"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(ids.len(), 8);
    let server = std::sync::Arc::new(server);
    let mut tasks = Vec::new();
    for id in ids {
        let server = server.clone();
        tasks.push(tokio::spawn(async move {
            restore(&server, &id).await.status().as_u16()
        }));
    }
    for task in tasks {
        assert_eq!(task.await.unwrap(), 200);
    }
    let mut contents: Vec<String> = std::fs::read_dir(&share)
        .unwrap()
        .map(|e| e.unwrap())
        .filter(|e| e.file_name().to_string_lossy().starts_with('a'))
        .map(|e| std::fs::read_to_string(e.path()).unwrap())
        .collect();
    contents.sort();
    let expected: Vec<String> = (0..8).map(|n| format!("file-{n}")).collect();
    assert_eq!(contents, expected, "every restored file must survive");
}

// ---- Range requests on download ----

const CLIP_LEN: usize = 2 * 1024 * 1024;

fn clip_bytes() -> Vec<u8> {
    (0..CLIP_LEN).map(|i| (i % 251) as u8).collect()
}

async fn clip_server() -> (tempfile::TempDir, Running) {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("clip.mp4"), clip_bytes()).unwrap();
    (dir, server)
}

async fn get_clip(
    server: &Running,
    range: Option<&str>,
    extra: &[(&str, &str)],
    query_path: &str,
) -> reqwest::Response {
    let mut request = server
        .client
        .get(format!("{}/api/v1/shares/1/download", server.base))
        .query(&[("path", query_path)]);
    if let Some(range) = range {
        request = request.header("Range", range);
    }
    for (name, value) in extra {
        request = request.header(*name, *value);
    }
    request.send().await.unwrap()
}

fn header(response: &reqwest::Response, name: &str) -> String {
    response
        .headers()
        .get(name)
        .map(|v| v.to_str().unwrap().to_string())
        .unwrap_or_default()
}

#[tokio::test]
async fn download_advertises_ranges() {
    let (_dir, server) = clip_server().await;
    let response = get_clip(&server, None, &[], "clip.mp4").await;
    assert_eq!(response.status(), 200);
    assert_eq!(header(&response, "accept-ranges"), "bytes");
    assert_eq!(header(&response, "content-length"), CLIP_LEN.to_string());
    assert_eq!(response.bytes().await.unwrap().to_vec(), clip_bytes());
}

#[tokio::test]
async fn range_returns_partial_content() {
    let (_dir, server) = clip_server().await;
    let response = get_clip(&server, Some("bytes=100-199"), &[], "clip.mp4").await;
    assert_eq!(response.status(), 206);
    assert_eq!(
        header(&response, "content-range"),
        format!("bytes 100-199/{CLIP_LEN}")
    );
    assert_eq!(header(&response, "content-length"), "100");
    assert_eq!(header(&response, "accept-ranges"), "bytes");
    assert_eq!(
        response.bytes().await.unwrap().to_vec(),
        clip_bytes()[100..=199].to_vec()
    );
}

#[tokio::test]
async fn open_ended_and_suffix_ranges() {
    let (_dir, server) = clip_server().await;
    let tail = get_clip(&server, Some("bytes=2097000-"), &[], "clip.mp4").await;
    assert_eq!(tail.status(), 206);
    assert_eq!(
        tail.bytes().await.unwrap().to_vec(),
        clip_bytes()[2_097_000..].to_vec()
    );
    let last = get_clip(&server, Some("bytes=-10"), &[], "clip.mp4").await;
    assert_eq!(last.status(), 206);
    assert_eq!(
        header(&last, "content-range"),
        format!("bytes {}-{}/{CLIP_LEN}", CLIP_LEN - 10, CLIP_LEN - 1)
    );
    assert_eq!(
        last.bytes().await.unwrap().to_vec(),
        clip_bytes()[CLIP_LEN - 10..].to_vec()
    );
}

#[tokio::test]
async fn probe_range_returns_two_bytes() {
    let (_dir, server) = clip_server().await;
    let response = get_clip(&server, Some("bytes=0-1"), &[], "clip.mp4").await;
    assert_eq!(response.status(), 206);
    assert_eq!(
        header(&response, "content-range"),
        format!("bytes 0-1/{CLIP_LEN}")
    );
    assert_eq!(response.bytes().await.unwrap().len(), 2);
}

#[tokio::test]
async fn range_end_is_clamped() {
    let (_dir, server) = clip_server().await;
    let response = get_clip(&server, Some("bytes=2097100-9999999"), &[], "clip.mp4").await;
    assert_eq!(response.status(), 206);
    assert_eq!(
        header(&response, "content-range"),
        format!("bytes 2097100-{}/{CLIP_LEN}", CLIP_LEN - 1)
    );
    assert_eq!(response.bytes().await.unwrap().len(), CLIP_LEN - 2_097_100);
}

#[tokio::test]
async fn range_past_end_is_416() {
    let (_dir, server) = clip_server().await;
    let response = get_clip(&server, Some("bytes=3000000-"), &[], "clip.mp4").await;
    assert_eq!(response.status(), 416);
    assert_eq!(
        header(&response, "content-range"),
        format!("bytes */{CLIP_LEN}")
    );
    let body: serde_json::Value = response.json().await.unwrap();
    assert!(body["error"].is_string());
}

#[tokio::test]
async fn malformed_and_multi_range_fall_back_to_full() {
    let (_dir, server) = clip_server().await;
    for range in ["bytes=9-5", "bytes=0-1,5-6", "items=0-1"] {
        let response = get_clip(&server, Some(range), &[], "clip.mp4").await;
        assert_eq!(response.status(), 200, "{range}");
        assert_eq!(
            header(&response, "content-length"),
            CLIP_LEN.to_string(),
            "{range}"
        );
    }
}

#[tokio::test]
async fn if_range_falls_back_to_full() {
    let (_dir, server) = clip_server().await;
    let response = get_clip(
        &server,
        Some("bytes=0-9"),
        &[("If-Range", "\"x\"")],
        "clip.mp4",
    )
    .await;
    assert_eq!(response.status(), 200);
    assert_eq!(header(&response, "content-length"), CLIP_LEN.to_string());
}

#[tokio::test]
async fn empty_file_range_is_416() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("empty.mp4"), b"").unwrap();
    let plain = get_clip(&server, None, &[], "empty.mp4").await;
    assert_eq!(plain.status(), 200);
    assert_eq!(header(&plain, "content-length"), "0");
    let ranged = get_clip(&server, Some("bytes=0-"), &[], "empty.mp4").await;
    assert_eq!(ranged.status(), 416);
    assert_eq!(header(&ranged, "content-range"), "bytes */0");
}

#[tokio::test]
async fn range_keeps_headers() {
    let (_dir, server) = clip_server().await;
    let response = server
        .client
        .get(format!("{}/api/v1/shares/1/download", server.base))
        .query(&[("path", "clip.mp4"), ("inline", "true")])
        .header("Range", "bytes=0-9")
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 206);
    assert_eq!(header(&response, "content-type"), "video/mp4");
    assert!(header(&response, "content-disposition").starts_with("inline"));
}

#[tokio::test]
async fn range_requires_login() {
    let (_dir, server) = clip_server().await;
    let response = reqwest::Client::new()
        .get(format!("{}/api/v1/shares/1/download", server.base))
        .query(&[("path", "clip.mp4")])
        .header("Range", "bytes=0-9")
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 401);
}

#[tokio::test]
async fn range_cannot_reach_the_trash_folder() {
    let (_dir, server) = clip_server().await;
    let plain = get_clip(&server, None, &[], ".hearth-trash/x").await;
    let ranged = get_clip(&server, Some("bytes=0-9"), &[], ".hearth-trash/x").await;
    assert_eq!(plain.status(), 400);
    assert_eq!(ranged.status(), 400);
}

#[tokio::test]
async fn webm_and_m4v_have_video_types() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.webm"), b"x").unwrap();
    std::fs::write(share_dir(&dir).join("b.m4v"), b"x").unwrap();
    assert_eq!(
        header(
            &get_clip(&server, None, &[], "a.webm").await,
            "content-type"
        ),
        "video/webm"
    );
    assert_eq!(
        header(&get_clip(&server, None, &[], "b.m4v").await, "content-type"),
        "video/x-m4v"
    );
}

// ---- Video conversion (optional ffmpeg) ----

fn find_test_ffmpeg() -> Option<PathBuf> {
    if let Ok(raw) = std::env::var("POCKET_NAS_FFMPEG") {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            let path = PathBuf::from(trimmed);
            return path.is_file().then_some(path);
        }
    }
    let names: &[&str] = if cfg!(windows) {
        &["ffmpeg.exe", "ffmpeg"]
    } else {
        &["ffmpeg"]
    };
    for dir in std::env::split_paths(&std::env::var_os("PATH")?) {
        for name in names {
            let candidate = dir.join(name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

async fn server_with_ffmpeg(ffmpeg: Option<PathBuf>) -> (tempfile::TempDir, Running) {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let server = start_with_ffmpeg(&dir.path().join("data"), ffmpeg).await;
    setup(&server, &share, false).await;
    (dir, server)
}

fn share_names(share: &Path) -> Vec<String> {
    let mut names: Vec<String> = std::fs::read_dir(share)
        .unwrap()
        .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
        .collect();
    names.sort();
    names
}

fn mp4_files(dir: &Path) -> Vec<PathBuf> {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return Vec::new();
    };
    let mut files: Vec<PathBuf> = entries
        .filter_map(|entry| entry.ok().map(|entry| entry.path()))
        .filter(|path| path.extension().map(|ext| ext == "mp4").unwrap_or(false))
        .collect();
    files.sort();
    files
}

fn make_clip(ffmpeg: &Path, dest: &Path, codec_args: &[&str]) {
    let output = std::process::Command::new(ffmpeg)
        .args([
            "-hide_banner",
            "-loglevel",
            "error",
            "-y",
            "-f",
            "lavfi",
            "-i",
            "testsrc=size=64x64:rate=5",
            "-f",
            "lavfi",
            "-i",
            "sine=frequency=440:sample_rate=44100",
            "-t",
            "0.4",
        ])
        .args(codec_args)
        .arg(dest)
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "ffmpeg fixture failed: {}",
        String::from_utf8_lossy(&output.stderr)
    );
}

fn probe_media(ffmpeg: &Path, path: &Path) -> String {
    let output = std::process::Command::new(ffmpeg)
        .args(["-hide_banner", "-nostdin", "-i"])
        .arg(path)
        .output()
        .unwrap();
    String::from_utf8_lossy(&output.stderr).into_owned()
}

#[tokio::test]
async fn capabilities_require_login_and_report_whether_ffmpeg_is_available() {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    let server = start_with_ffmpeg(&dir.path().join("data"), None).await;
    let url = format!("{}/api/v1/system/capabilities", server.base);
    let anon = server.client.get(&url).send().await.unwrap();
    assert_eq!(anon.status(), 401);

    setup(&server, &share, false).await;
    let response = server.client.get(&url).send().await.unwrap();
    assert_eq!(response.status(), 200);
    let body: serde_json::Value = response.json().await.unwrap();
    assert_eq!(body["video_transcoding"], false);

    if let Some(ffmpeg) = find_test_ffmpeg() {
        let (_dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
        let body: serde_json::Value = server
            .client
            .get(format!("{}/api/v1/system/capabilities", server.base))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(body["video_transcoding"], true);
    } else {
        eprintln!("skipping available-ffmpeg capability check: ffmpeg not found");
    }
}

#[tokio::test]
async fn missing_ffmpeg_keeps_downloads_and_reports_stream_unavailable() {
    let (dir, server) = server_with_ffmpeg(None).await;
    let share = share_dir(&dir);
    let raw = b"not really a video yet";
    std::fs::write(share.join("clip.mkv"), raw).unwrap();

    let download = server
        .client
        .get(format!("{}/api/v1/shares/1/download", server.base))
        .query(&[("path", "clip.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(download.status(), 200);
    assert_eq!(
        header(&download, "content-type"),
        "application/octet-stream"
    );
    assert!(header(&download, "content-disposition").starts_with("attachment"));
    assert_eq!(download.bytes().await.unwrap().as_ref(), raw);

    let stream = server
        .client
        .get(format!("{}/api/v1/shares/1/stream", server.base))
        .query(&[("path", "clip.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(stream.status(), 503);
    let body: serde_json::Value = stream.json().await.unwrap();
    assert_eq!(body["error"], "video conversion is not available");
    assert!(
        !dir.path().join("data").join("transcode").exists(),
        "no cache directory is created without a conversion"
    );
}

#[tokio::test]
async fn stream_enforces_login_path_jail_and_trash_rules() {
    let (dir, server) = server_with_ffmpeg(None).await;
    let share = share_dir(&dir);
    std::fs::write(share.join("ok.mkv"), b"x").unwrap();
    std::fs::create_dir(share.join("folder")).unwrap();
    std::fs::write(dir.path().join("outside.mkv"), b"secret").unwrap();

    let url = format!("{}/api/v1/shares/1/stream", server.base);
    let anon = reqwest::Client::new()
        .get(&url)
        .query(&[("path", "ok.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(anon.status(), 401);

    for path in [
        "../outside.mkv",
        "folder/../../outside.mkv",
        ".hearth-trash/anything.mkv",
    ] {
        let response = server
            .client
            .get(&url)
            .query(&[("path", path)])
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 400, "{path}");
    }
    for path in ["", "folder"] {
        let response = server
            .client
            .get(&url)
            .query(&[("path", path)])
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 400, "{path}");
    }
    let missing = server
        .client
        .get(&url)
        .query(&[("path", "nope.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(missing.status(), 404);
    let no_path = server.client.get(&url).send().await.unwrap();
    assert_eq!(no_path.status(), 400);
    let unknown_share = server
        .client
        .get(format!("{}/api/v1/shares/99/stream", server.base))
        .query(&[("path", "ok.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(unknown_share.status(), 404);
}

#[tokio::test]
async fn ffmpeg_refuses_playlists_disguised_as_video_files() {
    let Some(ffmpeg) = find_test_ffmpeg() else {
        eprintln!("skipping video conversion test: ffmpeg not found");
        return;
    };
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
    let share = share_dir(&dir);
    // A text file that ffmpeg would treat as an HLS playlist pointing at another local file.
    let secret = dir.path().join("secret.txt");
    std::fs::write(&secret, "do not leak").unwrap();
    std::fs::write(
        share.join("evil.mkv"),
        format!(
            "#EXTM3U\n#EXT-X-TARGETDURATION:1\n#EXTINF:1,\nfile:{}\n#EXT-X-ENDLIST\n",
            secret.display()
        ),
    )
    .unwrap();
    let response = server
        .client
        .get(format!("{}/api/v1/shares/1/stream", server.base))
        .query(&[("path", "evil.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 422);
    assert!(mp4_files(&dir.path().join("data").join("transcode")).is_empty());
}

#[tokio::test]
async fn ffmpeg_remuxes_mkv_and_transcodes_avi_in_cached_mp4() {
    let Some(ffmpeg) = find_test_ffmpeg() else {
        eprintln!("skipping video conversion test: ffmpeg not found");
        return;
    };
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg.clone())).await;
    let share = share_dir(&dir);
    make_clip(
        &ffmpeg,
        &share.join("clip.mkv"),
        &[
            "-c:v",
            "libx264",
            "-preset",
            "ultrafast",
            "-pix_fmt",
            "yuv420p",
            "-c:a",
            "aac",
        ],
    );
    make_clip(
        &ffmpeg,
        &share.join("clip.avi"),
        &["-c:v", "mpeg4", "-q:v", "5", "-c:a", "pcm_s16le"],
    );
    let before = share_names(&share);
    assert_eq!(before, vec!["clip.avi".to_string(), "clip.mkv".to_string()]);

    let caps: serde_json::Value = server
        .client
        .get(format!("{}/api/v1/system/capabilities", server.base))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(caps["video_transcoding"], true);

    let stream_url = format!("{}/api/v1/shares/1/stream", server.base);
    let mkv = server
        .client
        .get(&stream_url)
        .query(&[("path", "clip.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(mkv.status(), 200);
    assert_eq!(header(&mkv, "content-type"), "video/mp4");
    assert!(header(&mkv, "content-disposition").starts_with("inline"));
    assert_eq!(header(&mkv, "accept-ranges"), "bytes");
    let len: u64 = header(&mkv, "content-length").parse().unwrap();
    let mkv_bytes = mkv.bytes().await.unwrap();
    assert_eq!(mkv_bytes.len() as u64, len);
    assert_eq!(&mkv_bytes[4..8], b"ftyp");
    let moov = mkv_bytes
        .windows(4)
        .position(|window| window == b"moov")
        .expect("moov atom");
    let mdat = mkv_bytes
        .windows(4)
        .position(|window| window == b"mdat")
        .expect("mdat atom");
    assert!(moov < mdat, "the index should be at the front for seeking");

    let ranged = server
        .client
        .get(&stream_url)
        .query(&[("path", "clip.mkv")])
        .header("Range", "bytes=0-9")
        .send()
        .await
        .unwrap();
    assert_eq!(ranged.status(), 206);
    assert_eq!(header(&ranged, "content-range"), format!("bytes 0-9/{len}"));
    assert_eq!(header(&ranged, "content-length"), "10");
    assert_eq!(header(&ranged, "content-type"), "video/mp4");
    assert!(header(&ranged, "content-disposition").starts_with("inline"));
    assert_eq!(ranged.bytes().await.unwrap().as_ref(), &mkv_bytes[..10]);

    let past = server
        .client
        .get(&stream_url)
        .query(&[("path", "clip.mkv")])
        .header("Range", format!("bytes={len}-"))
        .send()
        .await
        .unwrap();
    assert_eq!(past.status(), 416);
    assert_eq!(header(&past, "content-range"), format!("bytes */{len}"));
    let past_body: serde_json::Value = past.json().await.unwrap();
    assert!(past_body["error"].is_string());

    let cache_dir = dir.path().join("data").join("transcode");
    let mkv_cache = mp4_files(&cache_dir);
    assert_eq!(mkv_cache.len(), 1, "one cached file for the mkv");
    let mkv_probe = probe_media(&ffmpeg, &mkv_cache[0]);
    assert!(mkv_probe.contains("Video: h264"), "{mkv_probe}");
    assert!(mkv_probe.contains("Audio: aac"), "{mkv_probe}");

    let again = server
        .client
        .get(&stream_url)
        .query(&[("path", "clip.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(again.status(), 200);
    assert_eq!(mp4_files(&cache_dir).len(), 1, "the cached file is reused");

    let avi = server
        .client
        .get(&stream_url)
        .query(&[("path", "clip.avi")])
        .send()
        .await
        .unwrap();
    assert_eq!(avi.status(), 200);
    assert_eq!(header(&avi, "content-type"), "video/mp4");
    assert!(header(&avi, "content-disposition").starts_with("inline"));
    let avi_bytes = avi.bytes().await.unwrap();
    assert_eq!(&avi_bytes[4..8], b"ftyp");
    let all_cache = mp4_files(&cache_dir);
    assert_eq!(all_cache.len(), 2, "the avi gets its own cache entry");
    let avi_cache = all_cache
        .iter()
        .find(|path| **path != mkv_cache[0])
        .expect("avi cache file");
    let avi_probe = probe_media(&ffmpeg, avi_cache);
    assert!(avi_probe.contains("Video: h264"), "{avi_probe}");
    assert!(avi_probe.contains("Audio: aac"), "{avi_probe}");

    assert_eq!(
        share_names(&share),
        before,
        "conversion never writes into the share"
    );
    assert!(!share.join("transcode").exists());

    std::fs::write(share.join("broken.mkv"), b"this is not a video").unwrap();
    let broken = server
        .client
        .get(&stream_url)
        .query(&[("path", "broken.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(broken.status(), 422);
    let broken_body: serde_json::Value = broken.json().await.unwrap();
    assert_eq!(broken_body["error"], "could not convert video");
    assert_eq!(mp4_files(&cache_dir).len(), 2);
    let leftovers: Vec<String> = std::fs::read_dir(&cache_dir)
        .unwrap()
        .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
        .filter(|name| name.ends_with(".part"))
        .collect();
    assert!(
        leftovers.is_empty(),
        "partial outputs are cleaned up: {leftovers:?}"
    );
}

// ---- Video conversion jobs: start, progress, cancel ----

/// A shell script that behaves like ffmpeg for these tests: the probe call prints a ten
/// second banner, the conversion call prints `steps` progress blocks `delay` seconds
/// apart and then writes a small output file, or exits with an error when `fail` is set.
#[cfg(unix)]
fn fake_convert_ffmpeg(dir: &Path, steps: u32, delay: &str, fail: bool) -> PathBuf {
    use std::os::unix::fs::PermissionsExt;
    let finish = if fail {
        "echo 'boom' >&2\nexit 1"
    } else {
        "printf 'fake mp4 data' > \"$last\"\necho progress=end\nexit 0"
    };
    let script = format!(
        "#!/bin/sh\nlast=\"\"\nprog=\"\"\nfor a in \"$@\"; do\n  if [ \"$a\" = \"-progress\" ]; then prog=1; fi\n  last=\"$a\"\ndone\nif [ -z \"$prog\" ]; then\n  echo '  Duration: 00:00:10.00, start: 0.000000' >&2\n  echo '  Stream #0:0: Video: mpeg4, yuv420p, 64x64' >&2\n  exit 1\nfi\nprintf partial > \"$last\"\ni=1\nwhile [ $i -le {steps} ]; do\n  echo out_time_us=$((i * 1000000))\n  echo speed=2.0x\n  echo progress=continue\n  sleep {delay}\n  i=$((i + 1))\ndone\n{finish}\n"
    );
    let path = dir.join("fake-ffmpeg.sh");
    std::fs::write(&path, script).unwrap();
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
    path
}

async fn convert_call(
    server: &Running,
    method: reqwest::Method,
    route: &str,
    path: &str,
) -> reqwest::Response {
    server
        .client
        .request(method, format!("{}/api/v1/shares/1/{route}", server.base))
        .query(&[("path", path)])
        .send()
        .await
        .unwrap()
}

async fn convert_status_of(server: &Running, path: &str) -> serde_json::Value {
    let response = convert_call(server, reqwest::Method::GET, "convert-status", path).await;
    assert_eq!(response.status(), 200);
    response.json().await.unwrap()
}

/// Polls `convert-status` until `done` is true, returning every distinct status seen.
async fn poll_status(
    server: &Running,
    path: &str,
    done: impl Fn(&serde_json::Value) -> bool,
) -> Vec<serde_json::Value> {
    let mut seen: Vec<serde_json::Value> = Vec::new();
    for _ in 0..600 {
        let body = convert_status_of(server, path).await;
        if seen.last() != Some(&body) {
            seen.push(body.clone());
        }
        if done(&body) {
            return seen;
        }
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
    panic!("conversion status never reached the wanted state: {seen:?}");
}

#[tokio::test]
async fn convert_routes_require_login_and_enforce_the_path_jail() {
    let (dir, server) = server_with_ffmpeg(None).await;
    let share = share_dir(&dir);
    std::fs::write(share.join("ok.mkv"), b"x").unwrap();
    std::fs::create_dir(share.join("folder")).unwrap();
    std::fs::write(dir.path().join("outside.mkv"), b"secret").unwrap();

    let anon = reqwest::Client::new();
    for (method, route) in [
        (reqwest::Method::GET, "convert-status"),
        (reqwest::Method::POST, "convert"),
        (reqwest::Method::DELETE, "convert"),
    ] {
        let response = anon
            .request(
                method.clone(),
                format!("{}/api/v1/shares/1/{route}", server.base),
            )
            .query(&[("path", "ok.mkv")])
            .send()
            .await
            .unwrap();
        assert_eq!(response.status(), 401, "{method} {route}");

        for path in [
            "../outside.mkv",
            "folder/../../outside.mkv",
            ".hearth-trash/x.mkv",
            "",
            "folder",
        ] {
            let response = convert_call(&server, method.clone(), route, path).await;
            assert_eq!(response.status(), 400, "{method} {route} {path:?}");
        }
        let missing = convert_call(&server, method.clone(), route, "nope.mkv").await;
        assert_eq!(missing.status(), 404, "{method} {route}");
        let no_path = server
            .client
            .request(
                method.clone(),
                format!("{}/api/v1/shares/1/{route}", server.base),
            )
            .send()
            .await
            .unwrap();
        assert_eq!(no_path.status(), 400, "{method} {route}");
        let unknown_share = server
            .client
            .request(
                method.clone(),
                format!("{}/api/v1/shares/99/{route}", server.base),
            )
            .query(&[("path", "ok.mkv")])
            .send()
            .await
            .unwrap();
        assert_eq!(unknown_share.status(), 404, "{method} {route}");
    }
    assert!(!dir.path().join("data").join("transcode").exists());
}

#[tokio::test]
async fn convert_status_reports_unsupported_without_ffmpeg() {
    let (dir, server) = server_with_ffmpeg(None).await;
    std::fs::write(share_dir(&dir).join("clip.mkv"), b"x").unwrap();
    for (method, route, code) in [
        (reqwest::Method::GET, "convert-status", 200),
        (reqwest::Method::POST, "convert", 200),
        (reqwest::Method::DELETE, "convert", 200),
    ] {
        let response = convert_call(&server, method, route, "clip.mkv").await;
        assert_eq!(response.status(), code);
        let body: serde_json::Value = response.json().await.unwrap();
        assert_eq!(body["state"], "unsupported");
        assert_eq!(body["error"], "video conversion is not available");
        assert!(body["percent"].is_null() && body["eta_seconds"].is_null());
    }
    assert!(!dir.path().join("data").join("transcode").exists());
}

#[cfg(unix)]
#[tokio::test]
async fn convert_status_reports_unsupported_for_files_that_are_not_videos() {
    let tools = tempfile::tempdir().unwrap();
    let ffmpeg = fake_convert_ffmpeg(tools.path(), 3, "0.05", false);
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
    std::fs::write(share_dir(&dir).join("notes.txt"), b"hello").unwrap();
    std::fs::write(share_dir(&dir).join("noextension"), b"hello").unwrap();
    for name in ["notes.txt", "noextension"] {
        for (method, route) in [
            (reqwest::Method::GET, "convert-status"),
            (reqwest::Method::POST, "convert"),
            (reqwest::Method::DELETE, "convert"),
        ] {
            let response = convert_call(&server, method, route, name).await;
            assert_eq!(response.status(), 200, "{name} {route}");
            let body: serde_json::Value = response.json().await.unwrap();
            assert_eq!(body["state"], "unsupported", "{name} {route}");
            assert_eq!(body["error"], "not a video file");
        }
    }
    assert!(
        !dir.path().join("data").join("transcode").exists(),
        "an unsupported file never starts a job"
    );
}

#[cfg(unix)]
#[tokio::test]
async fn conversion_runs_in_the_background_and_is_served_only_when_complete() {
    let tools = tempfile::tempdir().unwrap();
    let ffmpeg = fake_convert_ffmpeg(tools.path(), 12, "0.1", false);
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
    std::fs::write(share_dir(&dir).join("clip.mkv"), b"pretend video").unwrap();
    let cache = dir.path().join("data").join("transcode");

    let idle = convert_status_of(&server, "clip.mkv").await;
    assert_eq!(
        idle,
        serde_json::json!({"state":"idle","percent":null,"eta_seconds":null,"error":null})
    );

    let started = convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    assert_eq!(started.status(), 202);
    let body: serde_json::Value = started.json().await.unwrap();
    assert!(
        ["queued", "converting"].contains(&body["state"].as_str().unwrap()),
        "{body}"
    );

    // Starting again joins the same job.
    let again = convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    assert_eq!(again.status(), 202);

    let seen = poll_status(&server, "clip.mkv", |s| s["state"] == "ready").await;
    let percents: Vec<u64> = seen.iter().filter_map(|s| s["percent"].as_u64()).collect();
    assert!(percents.windows(2).all(|w| w[0] <= w[1]), "{seen:?}");
    assert!(
        seen.iter().any(|s| s["state"] == "converting"
            && s["percent"].as_u64().is_some_and(|p| p > 0 && p < 100)),
        "never saw real progress: {seen:?}"
    );
    assert!(
        seen.iter()
            .any(|s| s["state"] == "converting" && s["eta_seconds"].is_u64()),
        "never saw an estimate: {seen:?}"
    );
    for status in &seen {
        assert!(status["error"].is_null(), "{status}");
        if status["state"] == "converting" {
            // `null` is fine until the first progress line arrives.
            assert!(status["percent"].as_u64().is_none_or(|p| p <= 99));
        }
    }
    let ready = seen.last().unwrap();
    assert_eq!(ready["percent"], 100);
    assert_eq!(ready["eta_seconds"], 0);

    // The playable file exists only now, and nothing half-written is left over.
    assert_eq!(mp4_files(&cache).len(), 1);
    let leftovers: Vec<_> = std::fs::read_dir(&cache)
        .unwrap()
        .map(|e| e.unwrap().file_name().to_string_lossy().into_owned())
        .filter(|n| n.ends_with(".part"))
        .collect();
    assert!(leftovers.is_empty(), "{leftovers:?}");

    // A plain stream request now behaves exactly like a cached file.
    let stream = server
        .client
        .get(format!("{}/api/v1/shares/1/stream", server.base))
        .query(&[("path", "clip.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(stream.status(), 200);
    assert_eq!(header(&stream, "content-type"), "video/mp4");
    assert_eq!(stream.bytes().await.unwrap().as_ref(), b"fake mp4 data");
    let ranged = server
        .client
        .get(format!("{}/api/v1/shares/1/stream", server.base))
        .query(&[("path", "clip.mkv")])
        .header("Range", "bytes=0-3")
        .send()
        .await
        .unwrap();
    assert_eq!(ranged.status(), 206);
    assert_eq!(ranged.bytes().await.unwrap().as_ref(), b"fake");

    // Asking to convert something already converted answers at once.
    let done = convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    assert_eq!(done.status(), 200);
    assert_eq!(
        done.json::<serde_json::Value>().await.unwrap()["state"],
        "ready"
    );
    // And there is nothing to cancel.
    let cancel = convert_call(&server, reqwest::Method::DELETE, "convert", "clip.mkv").await;
    assert_eq!(cancel.status(), 200);
    assert_eq!(
        cancel.json::<serde_json::Value>().await.unwrap()["state"],
        "ready"
    );
    assert_eq!(
        mp4_files(&cache).len(),
        1,
        "cancelling never removes a finished conversion"
    );
}

#[cfg(unix)]
#[tokio::test]
async fn a_conversion_can_be_cancelled_and_started_again() {
    let tools = tempfile::tempdir().unwrap();
    let ffmpeg = fake_convert_ffmpeg(tools.path(), 400, "0.05", false);
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
    std::fs::write(share_dir(&dir).join("clip.mkv"), b"pretend video").unwrap();
    let cache = dir.path().join("data").join("transcode");
    let parts = || -> usize {
        std::fs::read_dir(&cache)
            .map(|rd| {
                rd.flatten()
                    .filter(|e| e.file_name().to_string_lossy().ends_with(".part"))
                    .count()
            })
            .unwrap_or(0)
    };

    let started = convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    assert_eq!(started.status(), 202);
    poll_status(&server, "clip.mkv", |s| {
        s["state"] == "converting" && s["percent"].as_u64().is_some_and(|p| p > 0)
    })
    .await;
    assert_eq!(parts(), 1);

    let cancel = convert_call(&server, reqwest::Method::DELETE, "convert", "clip.mkv").await;
    assert_eq!(cancel.status(), 200);
    let body: serde_json::Value = cancel.json().await.unwrap();
    assert_eq!(body["state"], "idle");
    assert_eq!(
        convert_status_of(&server, "clip.mkv").await["state"],
        "idle"
    );
    for _ in 0..100 {
        if parts() == 0 {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    assert_eq!(parts(), 0, "the partial output is removed");
    assert!(mp4_files(&cache).is_empty());

    // Cancelling again is fine, and the file can be converted again afterwards.
    let again = convert_call(&server, reqwest::Method::DELETE, "convert", "clip.mkv").await;
    assert_eq!(
        again.json::<serde_json::Value>().await.unwrap()["state"],
        "idle"
    );
    let restarted = convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    assert_eq!(restarted.status(), 202);
    convert_call(&server, reqwest::Method::DELETE, "convert", "clip.mkv").await;
}

#[cfg(unix)]
#[tokio::test]
async fn a_stream_request_still_waits_for_the_conversion_and_blocks_cancel() {
    let tools = tempfile::tempdir().unwrap();
    let ffmpeg = fake_convert_ffmpeg(tools.path(), 15, "0.1", false);
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
    std::fs::write(share_dir(&dir).join("clip.mkv"), b"pretend video").unwrap();

    // An older client that knows nothing about progress just asks for the stream.
    let waiting = {
        let client = server.client.clone();
        let url = format!("{}/api/v1/shares/1/stream", server.base);
        tokio::spawn(async move {
            client
                .get(url)
                .query(&[("path", "clip.mkv")])
                .send()
                .await
                .unwrap()
        })
    };
    poll_status(&server, "clip.mkv", |s| s["state"] == "converting").await;

    // Somebody is waiting for the bytes, so a cancel from elsewhere does not pull the rug.
    let cancel = convert_call(&server, reqwest::Method::DELETE, "convert", "clip.mkv").await;
    assert_eq!(cancel.status(), 200);
    assert_eq!(
        cancel.json::<serde_json::Value>().await.unwrap()["state"],
        "converting"
    );

    let response = waiting.await.unwrap();
    assert_eq!(response.status(), 200);
    assert_eq!(header(&response, "content-type"), "video/mp4");
    assert_eq!(response.bytes().await.unwrap().as_ref(), b"fake mp4 data");
}

#[cfg(unix)]
#[tokio::test]
async fn a_failed_conversion_is_visible_and_can_be_retried() {
    let tools = tempfile::tempdir().unwrap();
    let ffmpeg = fake_convert_ffmpeg(tools.path(), 2, "0.05", true);
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg)).await;
    std::fs::write(share_dir(&dir).join("clip.mkv"), b"pretend video").unwrap();
    let cache = dir.path().join("data").join("transcode");

    convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    let seen = poll_status(&server, "clip.mkv", |s| s["state"] == "failed").await;
    let failed = seen.last().unwrap();
    assert_eq!(failed["error"], "could not convert video");
    assert!(failed["percent"].is_null());
    assert!(
        std::fs::read_dir(&cache).unwrap().next().is_none(),
        "no partial or cached output is left"
    );

    // The old blocking route reports the same failure the way it always has.
    let stream = server
        .client
        .get(format!("{}/api/v1/shares/1/stream", server.base))
        .query(&[("path", "clip.mkv")])
        .send()
        .await
        .unwrap();
    assert_eq!(stream.status(), 422);
    assert_eq!(
        stream.json::<serde_json::Value>().await.unwrap()["error"],
        "could not convert video"
    );

    // Starting again is a retry, not a stuck failure.
    let retry = convert_call(&server, reqwest::Method::POST, "convert", "clip.mkv").await;
    assert_eq!(retry.status(), 202);
    // Cancelling a failed job just clears the message.
    poll_status(&server, "clip.mkv", |s| s["state"] == "failed").await;
    let cleared = convert_call(&server, reqwest::Method::DELETE, "convert", "clip.mkv").await;
    assert_eq!(
        cleared.json::<serde_json::Value>().await.unwrap()["state"],
        "idle"
    );
}

#[tokio::test]
async fn real_ffmpeg_background_conversion_end_to_end() {
    let Some(ffmpeg) = find_test_ffmpeg() else {
        eprintln!("skipping real conversion test: ffmpeg not found");
        return;
    };
    let (dir, server) = server_with_ffmpeg(Some(ffmpeg.clone())).await;
    let share = share_dir(&dir);
    make_clip(
        &ffmpeg,
        &share.join("clip.avi"),
        &["-c:v", "mpeg4", "-q:v", "5", "-c:a", "pcm_s16le"],
    );
    let started = convert_call(&server, reqwest::Method::POST, "convert", "clip.avi").await;
    assert!([200, 202].contains(&started.status().as_u16()));
    let seen = poll_status(&server, "clip.avi", |s| s["state"] == "ready").await;
    let percents: Vec<u64> = seen.iter().filter_map(|s| s["percent"].as_u64()).collect();
    assert!(percents.windows(2).all(|w| w[0] <= w[1]), "{seen:?}");
    let stream = server
        .client
        .get(format!("{}/api/v1/shares/1/stream", server.base))
        .query(&[("path", "clip.avi")])
        .send()
        .await
        .unwrap();
    assert_eq!(stream.status(), 200);
    let bytes = stream.bytes().await.unwrap();
    assert_eq!(&bytes[4..8], b"ftyp");
    let cache = mp4_files(&dir.path().join("data").join("transcode"));
    assert_eq!(cache.len(), 1);
    let probe = probe_media(&ffmpeg, &cache[0]);
    assert!(probe.contains("Video: h264"), "{probe}");
}

// ---- Search and index ----

async fn rescan(server: &Running) -> serde_json::Value {
    let response = server
        .client
        .post(format!("{}/api/v1/index/rescan", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200);
    response.json().await.unwrap()
}

async fn search_raw(server: &Running, params: &[(&str, &str)]) -> reqwest::Response {
    server
        .client
        .get(format!("{}/api/v1/search", server.base))
        .query(params)
        .send()
        .await
        .unwrap()
}

async fn search(server: &Running, params: &[(&str, &str)]) -> serde_json::Value {
    let response = search_raw(server, params).await;
    assert_eq!(response.status(), 200, "{params:?}");
    response.json().await.unwrap()
}

fn names(body: &serde_json::Value) -> Vec<String> {
    body["results"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["name"].as_str().unwrap().to_string())
        .collect()
}

fn set_mtime(path: &std::path::Path, secs_since_epoch: u64) {
    let file = std::fs::OpenOptions::new().write(true).open(path).unwrap();
    file.set_modified(std::time::UNIX_EPOCH + std::time::Duration::from_secs(secs_since_epoch))
        .unwrap();
}

/// A share with a few known files, already indexed.
async fn indexed_server() -> (tempfile::TempDir, Running) {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join("Reports")).unwrap();
    std::fs::create_dir_all(share.join("Notes")).unwrap();
    std::fs::write(
        share.join("Reports/budget-2023.csv"),
        "item,cost\nrent,1200\n",
    )
    .unwrap();
    std::fs::write(
        share.join("Notes/ideas.md"),
        "the quarterly budget review is on friday",
    )
    .unwrap();
    std::fs::write(share.join("photo.png"), b"not really a png").unwrap();
    rescan(&server).await;
    (dir, server)
}

#[tokio::test]
async fn search_finds_by_name_prefix() {
    let (_dir, server) = indexed_server().await;
    let body = search(&server, &[("q", "budg")]).await;
    let found = names(&body);
    assert!(
        found.contains(&"budget-2023.csv".to_string()) && found.contains(&"ideas.md".to_string()),
        "{found:?}"
    );
    let hit = body["results"]
        .as_array()
        .unwrap()
        .iter()
        .find(|r| r["name"] == "budget-2023.csv")
        .unwrap();
    assert_eq!(hit["path"], "Reports/budget-2023.csv");
    assert_eq!(hit["share_id"], 1);
    assert_eq!(hit["share_name"], "Media");
    assert_eq!(hit["kind"], "sheet");
    assert_eq!(hit["is_dir"], false);
    assert!(hit["size"].as_u64().unwrap() > 0);
    assert!(hit["modified_at"].as_str().unwrap().ends_with('Z'));
}

#[tokio::test]
async fn search_finds_content_with_snippet() {
    let (_dir, server) = indexed_server().await;
    let body = search(&server, &[("q", "quarterly")]).await;
    assert_eq!(names(&body), vec!["ideas.md"]);
    let snippet = body["results"][0]["snippet"].as_str().unwrap();
    assert!(snippet.contains("\u{2}quarterly\u{3}"), "{snippet:?}");
}

#[tokio::test]
async fn a_name_only_match_has_no_snippet() {
    let (_dir, server) = indexed_server().await;
    let body = search(&server, &[("q", "photo")]).await;
    assert_eq!(names(&body), vec!["photo.png"]);
    assert!(body["results"][0]["snippet"].is_null());
}

#[tokio::test]
async fn name_match_outranks_content_match() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(
        share.join("notes.txt"),
        "budget budget budget budget budget",
    )
    .unwrap();
    std::fs::write(share.join("budget.txt"), "x").unwrap();
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[("q", "budget")]).await),
        vec!["budget.txt", "notes.txt"]
    );
}

#[tokio::test]
async fn type_filter() {
    let (_dir, server) = indexed_server().await;
    assert_eq!(
        names(&search(&server, &[("q", "photo"), ("type", "image")]).await),
        vec!["photo.png"]
    );
    assert!(names(&search(&server, &[("q", "photo"), ("type", "doc")]).await).is_empty());
    let folders = names(&search(&server, &[("type", "folder")]).await);
    assert!(folders.contains(&"Reports".to_string()) && folders.contains(&"Notes".to_string()));
    assert!(search_raw(&server, &[("type", "nonsense")]).await.status() == 400);
}

#[tokio::test]
async fn share_filter() {
    let (dir, server) = indexed_server().await;
    let second = dir.path().join("share2");
    std::fs::create_dir_all(&second).unwrap();
    std::fs::write(second.join("budget-second.txt"), "x").unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "Second", "path": second, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201, "{}", created.text().await.unwrap());
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[("q", "budget-second")]).await),
        vec!["budget-second.txt"]
    );
    let only_first = names(&search(&server, &[("q", "budg"), ("share_id", "1")]).await);
    assert!(!only_first.contains(&"budget-second.txt".to_string()));
    assert_eq!(
        names(&search(&server, &[("q", "budg"), ("share_id", "2")]).await),
        vec!["budget-second.txt"]
    );
}

#[tokio::test]
async fn date_filters() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("old.txt"), "x").unwrap();
    std::fs::write(share.join("new.txt"), "x").unwrap();
    set_mtime(&share.join("old.txt"), 1_578_657_600); // 2020-01-10T12:00:00Z
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[("after", "2025-01-01")]).await),
        vec!["new.txt"]
    );
    assert_eq!(
        names(&search(&server, &[("before", "2025-01-01")]).await),
        vec!["old.txt"]
    );
    assert_eq!(
        names(
            &search(
                &server,
                &[("after", "2020-01-10"), ("before", "2020-01-11")]
            )
            .await
        ),
        vec!["old.txt"]
    );
    assert!(names(&search(&server, &[("before", "2020-01-10")]).await).is_empty());
    assert!(names(
        &search(
            &server,
            &[("after", "2020-01-11"), ("before", "2025-01-01")]
        )
        .await
    )
    .is_empty());
    for bad in ["yesterday", "2020-13-01", "2020/01/01", ""] {
        if bad.is_empty() {
            continue;
        }
        assert_eq!(
            search_raw(&server, &[("after", bad)]).await.status(),
            400,
            "{bad}"
        );
        assert_eq!(
            search_raw(&server, &[("before", bad)]).await.status(),
            400,
            "{bad}"
        );
    }
}

#[tokio::test]
async fn empty_query_is_recent_files_only_newest_first() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join("folder")).unwrap();
    for (name, secs) in [
        ("a.txt", 1_600_000_000u64),
        ("b.txt", 1_700_000_000),
        ("c.txt", 1_650_000_000),
    ] {
        std::fs::write(share.join(name), "x").unwrap();
        set_mtime(&share.join(name), secs);
    }
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[]).await),
        vec!["b.txt", "c.txt", "a.txt"]
    );
    assert_eq!(
        names(&search(&server, &[("q", "   ")]).await),
        vec!["b.txt", "c.txt", "a.txt"]
    );
}

#[tokio::test]
async fn pagination_has_more_is_exact() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for i in 0..5 {
        std::fs::write(share.join(format!("f{i}.txt")), "x").unwrap();
    }
    rescan(&server).await;
    let full = search(&server, &[("limit", "5")]).await;
    assert_eq!(
        (
            full["results"].as_array().unwrap().len(),
            full["has_more"].as_bool().unwrap()
        ),
        (5, false)
    );
    let part = search(&server, &[("limit", "4")]).await;
    assert_eq!(
        (
            part["results"].as_array().unwrap().len(),
            part["has_more"].as_bool().unwrap()
        ),
        (4, true)
    );
    let rest = search(&server, &[("limit", "4"), ("offset", "4")]).await;
    assert_eq!(
        (
            rest["results"].as_array().unwrap().len(),
            rest["has_more"].as_bool().unwrap()
        ),
        (1, false)
    );
}

#[tokio::test]
async fn limit_is_capped_at_200() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for i in 0..230 {
        std::fs::write(share.join(format!("n{i:03}.txt")), "x").unwrap();
    }
    rescan(&server).await;
    let body = search(&server, &[("limit", "5000")]).await;
    assert_eq!(body["results"].as_array().unwrap().len(), 200);
    assert_eq!(body["has_more"], true);
}

#[tokio::test]
async fn hostile_queries_are_safe() {
    let (_dir, server) = indexed_server().await;
    let long = "a".repeat(5000);
    for q in [
        "\"",
        "*",
        "NEAR(",
        ")",
        "a OR",
        "\"unterminated",
        "😀",
        long.as_str(),
        "budget AND",
        "col:budget",
        "- budget",
        "^budget",
    ] {
        let response = search_raw(&server, &[("q", q)]).await;
        assert_eq!(response.status(), 200, "{q:?}");
    }
    // An operator-looking word is just a word.
    assert_eq!(
        names(&search(&server, &[("q", "budget OR zzzz")]).await),
        Vec::<String>::new()
    );
}

#[tokio::test]
async fn search_requires_login() {
    let (_dir, server) = indexed_server().await;
    let anon = reqwest::Client::new();
    assert_eq!(
        anon.get(format!("{}/api/v1/search", server.base))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
    assert_eq!(
        anon.get(format!("{}/api/v1/index/status", server.base))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
    assert_eq!(
        anon.post(format!("{}/api/v1/index/rescan", server.base))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
}

#[tokio::test]
async fn deleted_file_disappears_after_rescan() {
    let (_dir, server) = indexed_server().await;
    assert_eq!(delete_path(&server, "photo.png").await.status(), 204);
    rescan(&server).await;
    assert!(names(&search(&server, &[("q", "photo")]).await).is_empty());
}

#[tokio::test]
async fn status_and_rescan() {
    let (dir, server) = fresh_server().await;
    let before: serde_json::Value = server
        .client
        .get(format!("{}/api/v1/index/status", server.base))
        .send()
        .await
        .unwrap()
        .json()
        .await
        .unwrap();
    assert_eq!(before["files"], 0);
    assert!(before["scanned_at"].is_null());
    assert_eq!(before["scanning"], false);
    std::fs::write(share_dir(&dir).join("a.txt"), "x").unwrap();
    let after = rescan(&server).await;
    assert_eq!(after["files"], 1);
    assert!(after["scanned_at"].is_string());
    assert_eq!(after["scanning"], false);
}

#[tokio::test]
async fn rescan_picks_up_outside_changes() {
    let (dir, server) = indexed_server().await;
    std::fs::write(share_dir(&dir).join("brand-new.txt"), "hello").unwrap();
    assert!(
        names(&search(&server, &[("q", "brand")]).await).is_empty(),
        "not indexed until a scan runs"
    );
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[("q", "brand")]).await),
        vec!["brand-new.txt"]
    );
}

#[tokio::test]
async fn index_survives_missing_share_root() {
    let (dir, server) = indexed_server().await;
    let away = dir.path().join("share-away");
    std::fs::rename(share_dir(&dir), &away).unwrap();
    rescan(&server).await;
    assert!(
        names(&search(&server, &[("q", "budg")]).await).contains(&"budget-2023.csv".to_string())
    );
}

#[tokio::test]
async fn search_after_api_changes_matches_disk() {
    let (_dir, server) = indexed_server().await;
    let base = format!("{}/api/v1/shares/1", server.base);
    let made = server
        .client
        .post(format!("{base}/mkdir"))
        .json(&serde_json::json!({ "path": "Archive" }))
        .send()
        .await
        .unwrap();
    assert_eq!(made.status(), 201);
    let renamed = server
        .client
        .post(format!("{base}/rename"))
        .json(&serde_json::json!({ "from": "photo.png", "to": "Archive/holiday.png" }))
        .send()
        .await
        .unwrap();
    assert_eq!(renamed.status(), 200);
    rescan(&server).await;
    assert!(names(&search(&server, &[("q", "photo")]).await).is_empty());
    let moved = search(&server, &[("q", "holiday")]).await;
    assert_eq!(names(&moved), vec!["holiday.png"]);
    assert_eq!(moved["results"][0]["path"], "Archive/holiday.png");
    assert_eq!(
        names(&search(&server, &[("q", "archive"), ("type", "folder")]).await),
        vec!["Archive"]
    );
}

#[tokio::test]
async fn deleting_a_share_removes_it_from_search_at_once() {
    let (dir, server) = indexed_server().await;
    let second = dir.path().join("share2");
    std::fs::create_dir_all(&second).unwrap();
    std::fs::write(second.join("only-in-second.txt"), "x").unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "Second", "path": second, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[("q", "only-in-second")]).await),
        vec!["only-in-second.txt"]
    );
    let deleted = server
        .client
        .delete(format!("{}/api/v1/shares/2", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(deleted.status(), 204);
    // No rescan: a new share that reuses id 2 must not inherit the old rows.
    assert!(names(&search(&server, &[("q", "only-in-second")]).await).is_empty());
}

// ---- Housekeeping ----

/// A share with known sizes, junk and empty folders, already indexed.
async fn tidy_server() -> (tempfile::TempDir, Running) {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for (path, size) in [
        ("a.jpg", 100usize),
        ("b.mp4", 5000),
        ("Docs/c.txt", 10),
        ("Docs/d.csv", 20),
        ("Photos/e.png", 300),
        (".DS_Store", 7),
        ("Docs/~$c.docx", 4),
        ("zero.txt", 0),
    ] {
        let full = share.join(path);
        std::fs::create_dir_all(full.parent().unwrap()).unwrap();
        std::fs::write(full, vec![b'x'; size]).unwrap();
    }
    std::fs::create_dir_all(share.join("EmptyDir")).unwrap();
    std::fs::create_dir_all(share.join("Docs/Nested")).unwrap();
    rescan(&server).await;
    (dir, server)
}

async fn get_json(server: &Running, path: &str) -> serde_json::Value {
    let response = server
        .client
        .get(format!("{}{path}", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 200, "{path}");
    response.json().await.unwrap()
}

#[tokio::test]
async fn summary_totals_and_kinds() {
    let (_dir, server) = tidy_server().await;
    let body = get_json(&server, "/api/v1/housekeeping/summary").await;
    assert_eq!(body["files"], 8);
    assert_eq!(body["bytes"], 5441);
    let kinds: Vec<(String, u64, u64)> = body["by_kind"]
        .as_array()
        .unwrap()
        .iter()
        .map(|k| {
            (
                k["kind"].as_str().unwrap().to_string(),
                k["files"].as_u64().unwrap(),
                k["bytes"].as_u64().unwrap(),
            )
        })
        .collect();
    assert_eq!(
        kinds,
        vec![
            ("video".to_string(), 1, 5000),
            ("image".to_string(), 2, 400),
            ("sheet".to_string(), 1, 20),
            ("doc".to_string(), 3, 14),
            ("other".to_string(), 1, 7),
        ]
    );
}

#[tokio::test]
async fn summary_top_folders() {
    let (_dir, server) = tidy_server().await;
    let body = get_json(&server, "/api/v1/housekeeping/summary").await;
    let share = &body["shares"][0];
    assert_eq!(share["share_id"], 1);
    assert_eq!(share["share_name"], "Media");
    assert_eq!(share["files"], 8);
    assert_eq!(share["bytes"], 5441);
    let folders: Vec<(String, u64, u64)> = share["folders"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| {
            (
                f["name"].as_str().unwrap().to_string(),
                f["files"].as_u64().unwrap(),
                f["bytes"].as_u64().unwrap(),
            )
        })
        .collect();
    assert_eq!(
        folders,
        vec![("Photos".to_string(), 1, 300), ("Docs".to_string(), 3, 34)]
    );
}

#[tokio::test]
async fn junk_groups() {
    let (_dir, server) = tidy_server().await;
    let body = get_json(&server, "/api/v1/housekeeping/junk").await;
    let groups = body["groups"].as_array().unwrap();
    let ids: Vec<&str> = groups.iter().map(|g| g["id"].as_str().unwrap()).collect();
    assert_eq!(ids, vec!["os-junk", "temp", "empty-files", "empty-folders"]);
    let items = |id: &str| -> Vec<String> {
        groups.iter().find(|g| g["id"] == id).unwrap()["items"]
            .as_array()
            .unwrap()
            .iter()
            .map(|i| i["path"].as_str().unwrap().to_string())
            .collect()
    };
    assert_eq!(items("os-junk"), vec![".DS_Store"]);
    assert_eq!(items("temp"), vec!["Docs/~$c.docx"]);
    assert_eq!(items("empty-files"), vec!["zero.txt"]);
    assert_eq!(items("empty-folders"), vec!["Docs/Nested", "EmptyDir"]);
    let totals: Vec<u64> = groups
        .iter()
        .map(|g| g["total_bytes"].as_u64().unwrap())
        .collect();
    assert_eq!(totals, vec![7, 4, 0, 0]);
    assert!(groups.iter().all(|g| g["truncated"] == false));
    let first = &groups[0]["items"][0];
    assert_eq!(
        (
            first["share_id"].as_i64(),
            first["share_name"].as_str(),
            first["is_dir"].as_bool(),
            first["size"].as_u64()
        ),
        (Some(1), Some("Media"), Some(false), Some(7))
    );
    assert!(
        groups[0]["label"].as_str().unwrap().len() > 2
            && groups[0]["description"].as_str().unwrap().len() > 2
    );
}

#[tokio::test]
async fn groups_without_items_are_omitted() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.tmp"), "xyz").unwrap();
    rescan(&server).await;
    let body = get_json(&server, "/api/v1/housekeeping/junk").await;
    let ids: Vec<&str> = body["groups"]
        .as_array()
        .unwrap()
        .iter()
        .map(|g| g["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, vec!["temp"]);
}

#[tokio::test]
async fn junk_truncates_at_500() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for i in 0..600 {
        std::fs::write(share.join(format!("t{i:03}.tmp")), "abc").unwrap();
    }
    rescan(&server).await;
    let body = get_json(&server, "/api/v1/housekeeping/junk").await;
    let group = &body["groups"][0];
    assert_eq!(group["items"].as_array().unwrap().len(), 500);
    assert_eq!(group["truncated"], true);
    assert_eq!(group["total_bytes"], 1800);
}

#[tokio::test]
async fn search_sort_size() {
    let (_dir, server) = tidy_server().await;
    let found = names(&search(&server, &[("sort", "size")]).await);
    assert_eq!(
        found,
        vec![
            "b.mp4",
            "e.png",
            "a.jpg",
            "d.csv",
            "c.txt",
            ".DS_Store",
            "~$c.docx",
            "zero.txt"
        ]
    );
}

#[tokio::test]
async fn search_sort_oldest() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for (name, secs) in [
        ("mid.txt", 1_650_000_000u64),
        ("old.txt", 1_600_000_000),
        ("new.txt", 1_700_000_000),
    ] {
        std::fs::write(share.join(name), "x").unwrap();
        set_mtime(&share.join(name), secs);
    }
    rescan(&server).await;
    assert_eq!(
        names(&search(&server, &[("sort", "oldest")]).await),
        vec!["old.txt", "mid.txt", "new.txt"]
    );
    assert_eq!(
        names(&search(&server, &[("sort", "modified")]).await),
        vec!["new.txt", "mid.txt", "old.txt"]
    );
}

#[tokio::test]
async fn search_min_size() {
    let (_dir, server) = tidy_server().await;
    assert_eq!(
        names(&search(&server, &[("min_size", "1000")]).await),
        vec!["b.mp4"]
    );
    assert_eq!(
        names(&search(&server, &[("min_size", "300"), ("sort", "size")]).await),
        vec!["b.mp4", "e.png"]
    );
    assert!(names(&search(&server, &[("min_size", "999999")]).await).is_empty());
}

#[tokio::test]
async fn search_bad_sort_and_min_size_are_400() {
    let (_dir, server) = tidy_server().await;
    assert_eq!(
        search_raw(&server, &[("sort", "random")]).await.status(),
        400
    );
    assert_eq!(
        search_raw(&server, &[("min_size", "big")]).await.status(),
        400
    );
    assert_eq!(
        search_raw(&server, &[("min_size", "-5")]).await.status(),
        400
    );
}

#[tokio::test]
async fn housekeeping_reads_require_login() {
    let (_dir, server) = tidy_server().await;
    let anon = reqwest::Client::new();
    for path in ["/api/v1/housekeeping/summary", "/api/v1/housekeeping/junk"] {
        assert_eq!(
            anon.get(format!("{}{path}", server.base))
                .send()
                .await
                .unwrap()
                .status(),
            401,
            "{path}"
        );
    }
}

// ---- Space map ----

/// A library with known nested sizes, indexed. Sizes: Photos 560, Docs 150, big.mkv 5000, Empty 0.
async fn space_server(read_only: bool) -> (tempfile::TempDir, Running) {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("share");
    std::fs::create_dir(&share).unwrap();
    for (path, size) in [
        ("big.mkv", 5000usize),
        ("Photos/2019/Trip/a.jpg", 300),
        ("Photos/2019/Trip/b.png", 200),
        ("Photos/2019/c.jpg", 50),
        ("Photos/2020/d.jpg", 10),
        ("Docs/r.pdf", 40),
        ("Docs/n.txt", 40),
        ("Docs/Deep/x/y/z.zip", 70),
        // Siblings whose names start like "Photos" must never leak into it.
        ("Photos 2/leak.bin", 9),
        ("Photos0/leak.bin", 9),
        ("Photos-old/leak.bin", 9),
    ] {
        let full = share.join(path);
        std::fs::create_dir_all(full.parent().unwrap()).unwrap();
        std::fs::write(full, vec![b'x'; size]).unwrap();
    }
    std::fs::create_dir_all(share.join("Empty")).unwrap();
    let server = start(&dir.path().join("data")).await;
    setup(&server, &share, read_only).await;
    rescan(&server).await;
    (dir, server)
}

async fn space_raw(server: &Running, query: &[(&str, &str)]) -> reqwest::Response {
    server
        .client
        .get(format!("{}/api/v1/housekeeping/space", server.base))
        .query(query)
        .send()
        .await
        .unwrap()
}

async fn space_of(server: &Running, path: &str) -> serde_json::Value {
    let response = space_raw(server, &[("share_id", "1"), ("path", path)]).await;
    assert_eq!(response.status(), 200, "{path}");
    response.json().await.unwrap()
}

fn space_rows(body: &serde_json::Value) -> Vec<(String, bool, u64, u64, String)> {
    body["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| {
            (
                i["name"].as_str().unwrap().to_string(),
                i["is_dir"].as_bool().unwrap(),
                i["size"].as_u64().unwrap(),
                i["files"].as_u64().unwrap(),
                i["category"].as_str().unwrap().to_string(),
            )
        })
        .collect()
}

#[tokio::test]
async fn space_root_lists_children_biggest_first_with_recursive_sizes() {
    let (_dir, server) = space_server(false).await;
    let body = space_of(&server, "").await;
    assert_eq!(body["share_id"], 1);
    assert_eq!(body["share_name"], "Media");
    assert_eq!(body["path"], "");
    assert!(body["parent"].is_null());
    assert_eq!(body["total_bytes"], 5000 + 560 + 150 + 27);
    assert_eq!(body["total_files"], 1 + 4 + 3 + 3);
    assert_eq!(body["truncated"], false);
    assert_eq!(
        body["other"],
        serde_json::json!({ "items": 0, "bytes": 0, "files": 0 })
    );
    assert_eq!(body["indexed"], true);
    assert_eq!(body["online"], true);
    assert_eq!(body["read_only"], false);
    assert_eq!(
        space_rows(&body),
        vec![
            ("big.mkv".to_string(), false, 5000, 1, "video".to_string()),
            ("Photos".to_string(), true, 560, 4, "image".to_string()),
            // Documents (80 bytes) outweigh the one archive (70) in Docs.
            ("Docs".to_string(), true, 150, 3, "doc".to_string()),
            ("Photos 2".to_string(), true, 9, 1, "other".to_string()),
            ("Photos-old".to_string(), true, 9, 1, "other".to_string()),
            ("Photos0".to_string(), true, 9, 1, "other".to_string()),
            ("Empty".to_string(), true, 0, 0, "other".to_string()),
        ]
    );
    let photos = &body["items"][1];
    assert_eq!(photos["path"], "Photos");
    assert!(photos["modified_at"].as_str().unwrap().ends_with('Z'));
    assert!(body["items"][0]["modified_at"]
        .as_str()
        .unwrap()
        .ends_with('Z'));
}

#[tokio::test]
async fn space_drills_into_nested_folders() {
    let (_dir, server) = space_server(false).await;
    let body = space_of(&server, "Photos").await;
    assert_eq!(body["path"], "Photos");
    assert_eq!(body["parent"], "");
    assert_eq!(body["total_bytes"], 560);
    assert_eq!(body["total_files"], 4);
    assert_eq!(
        space_rows(&body),
        vec![
            ("2019".to_string(), true, 550, 3, "image".to_string()),
            ("2020".to_string(), true, 10, 1, "image".to_string())
        ]
    );
    assert_eq!(body["items"][0]["path"], "Photos/2019");

    let body = space_of(&server, "Photos/2019").await;
    assert_eq!(body["parent"], "Photos");
    assert_eq!(
        space_rows(&body),
        vec![
            ("Trip".to_string(), true, 500, 2, "image".to_string()),
            ("c.jpg".to_string(), false, 50, 1, "image".to_string())
        ]
    );

    let body = space_of(&server, "Photos/2019/Trip").await;
    assert_eq!(body["parent"], "Photos/2019");
    assert_eq!(body["items"][0]["path"], "Photos/2019/Trip/a.jpg");
    assert_eq!(body["items"][0]["name"], "a.jpg");

    // Deeper than one level: the folder's own total counts everything below it.
    let body = space_of(&server, "Docs").await;
    assert_eq!(body["total_bytes"], 150);
    assert_eq!(
        space_rows(&body)[0],
        ("Deep".to_string(), true, 70, 1, "archive".to_string())
    );
}

#[tokio::test]
async fn space_accepts_untidy_but_safe_paths() {
    let (_dir, server) = space_server(false).await;
    for (path, normal) in [
        ("Photos/", "Photos"),
        ("./Photos", "Photos"),
        ("Photos//2019", "Photos/2019"),
    ] {
        assert_eq!(space_of(&server, path).await["path"], normal, "{path}");
    }
    let body = space_of(&server, "Photos\\2019").await;
    assert_eq!(body["path"], "Photos/2019");
    // No path at all is the share root.
    let response = space_raw(&server, &[("share_id", "1")]).await;
    assert_eq!(response.status(), 200);
    assert_eq!(
        response.json::<serde_json::Value>().await.unwrap()["path"],
        ""
    );
}

#[tokio::test]
async fn space_of_an_empty_folder_and_an_empty_share() {
    let (_dir, server) = space_server(false).await;
    let body = space_of(&server, "Empty").await;
    assert_eq!(body["items"], serde_json::json!([]));
    assert_eq!(body["total_bytes"], 0);
    assert_eq!(body["total_files"], 0);
    assert_eq!(body["indexed"], true);
    assert_eq!(body["parent"], "");

    let (_dir, server) = fresh_server().await;
    rescan(&server).await;
    let body = space_of(&server, "").await;
    assert_eq!(body["items"], serde_json::json!([]));
    assert_eq!(
        body["indexed"], true,
        "a finished scan of an empty share is still a scan"
    );
    assert_eq!(body["truncated"], false);
}

#[tokio::test]
async fn space_says_when_nothing_was_indexed_yet() {
    // Straight after setup the first scan may or may not have run. Either way the call
    // succeeds, and while it says "not indexed" it never invents entries.
    let (_dir, server) = fresh_server().await;
    let body = space_of(&server, "").await;
    if body["indexed"] == false {
        assert_eq!(body["items"], serde_json::json!([]));
        assert!(body["scanned_at"].is_null());
    }
    assert!(body["indexed"].is_boolean());
}

#[tokio::test]
async fn space_caps_the_list_and_folds_the_tail_into_other() {
    let (dir, server) = fresh_server().await;
    let many = share_dir(&dir).join("many");
    std::fs::create_dir(&many).unwrap();
    for i in 1..=205usize {
        std::fs::write(many.join(format!("f{i:03}.bin")), vec![b'x'; i * 10]).unwrap();
    }
    rescan(&server).await;
    let body = space_of(&server, "many").await;
    let items = body["items"].as_array().unwrap();
    assert_eq!(items.len(), 200);
    assert_eq!(body["truncated"], true);
    // The five smallest files (10..50 bytes) are the tail.
    assert_eq!(
        body["other"],
        serde_json::json!({ "items": 5, "bytes": 150, "files": 5 })
    );
    assert_eq!(items[0]["name"], "f205.bin");
    assert_eq!(items[0]["size"], 2050);
    assert_eq!(items[199]["size"], 60);
    // The totals cover the whole folder, not only what is listed.
    assert_eq!(body["total_files"], 205);
    assert_eq!(body["total_bytes"], (1..=205u64).sum::<u64>() * 10);
    let sizes: Vec<u64> = items.iter().map(|i| i["size"].as_u64().unwrap()).collect();
    assert!(
        sizes.windows(2).all(|w| w[0] >= w[1]),
        "sorted biggest first"
    );
}

#[tokio::test]
async fn space_breaks_size_ties_by_name() {
    let (dir, server) = fresh_server().await;
    for name in ["b.txt", "A.txt", "c.txt"] {
        std::fs::write(share_dir(&dir).join(name), b"same").unwrap();
    }
    rescan(&server).await;
    let names: Vec<String> = space_rows(&space_of(&server, "").await)
        .into_iter()
        .map(|r| r.0)
        .collect();
    assert_eq!(names, vec!["A.txt", "b.txt", "c.txt"]);
}

#[tokio::test]
async fn space_refuses_paths_that_leave_the_share() {
    let (_dir, server) = space_server(false).await;
    for path in [
        "..",
        "../x",
        "Photos/../..",
        "/etc",
        "/",
        "C:/Windows",
        "C:\\Windows",
        "a\\..\\..\\b",
        "Photos/%2e%2e",
        "\\\\host\\share",
    ] {
        let response = space_raw(&server, &[("share_id", "1"), ("path", path)]).await;
        let status = response.status();
        // A name that merely looks odd but stays inside is just "not found"; escaping is a 400.
        if path == "Photos/%2e%2e" {
            assert_eq!(status, 404, "{path}");
        } else {
            assert_eq!(status, 400, "{path}");
        }
    }
    let nul = space_raw(&server, &[("share_id", "1"), ("path", "a\0b")]).await;
    assert_eq!(nul.status(), 400);
    let trash = space_raw(&server, &[("share_id", "1"), ("path", ".hearth-trash")]).await;
    assert_eq!(
        trash.status(),
        400,
        "the reserved trash folder is never shown"
    );
    let long = "a/".repeat(200);
    assert_eq!(
        space_raw(&server, &[("share_id", "1"), ("path", long.as_str())])
            .await
            .status(),
        400
    );
}

#[tokio::test]
async fn space_never_lists_the_trash_folder() {
    let (_dir, server) = space_server(false).await;
    clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "big.mkv" }]),
    )
    .await;
    rescan(&server).await;
    let body = space_of(&server, "").await;
    assert!(space_rows(&body)
        .iter()
        .all(|r| r.0 != ".hearth-trash" && r.0 != "big.mkv"));
    assert_eq!(body["total_bytes"], 560 + 150 + 27);
}

#[tokio::test]
async fn space_unknown_things_are_404_and_a_file_is_not_a_folder() {
    let (_dir, server) = space_server(false).await;
    assert_eq!(
        space_raw(&server, &[("share_id", "99"), ("path", "")])
            .await
            .status(),
        404
    );
    assert_eq!(
        space_raw(&server, &[("share_id", "1"), ("path", "Nope")])
            .await
            .status(),
        404
    );
    assert_eq!(
        space_raw(
            &server,
            &[("share_id", "1"), ("path", "Photos/Nope/deeper")]
        )
        .await
        .status(),
        404
    );
    let file = space_raw(&server, &[("share_id", "1"), ("path", "big.mkv")]).await;
    assert_eq!(file.status(), 400);
    assert_eq!(
        file.json::<serde_json::Value>().await.unwrap()["error"],
        "not a folder"
    );
    assert_eq!(
        space_raw(&server, &[("path", "Photos")]).await.status(),
        400,
        "share_id is required"
    );
    assert_eq!(
        space_raw(&server, &[("share_id", "abc")]).await.status(),
        400
    );
}

#[tokio::test]
async fn space_requires_login() {
    let (_dir, server) = space_server(false).await;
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
    assert_eq!(
        anon.get(&url).send().await.unwrap().status(),
        401,
        "login is checked before the query"
    );
    assert_eq!(
        anon.get(&url)
            .query(&[("share_id", "1"), ("path", "../x")])
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
}

#[tokio::test]
async fn space_reads_a_read_only_share_and_says_so() {
    let (_dir, server) = space_server(true).await;
    let body = space_of(&server, "Photos").await;
    assert_eq!(body["read_only"], true);
    assert_eq!(body["total_bytes"], 560);
    // Looking is allowed; moving things to the trash is not.
    let cleaned = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "Photos" }]),
    )
    .await;
    assert_eq!(cleaned["trashed"], 0);
    assert_eq!(
        failed_paths(&cleaned),
        vec![("Photos".to_string(), "share is read-only".to_string())]
    );
}

#[tokio::test]
async fn space_of_an_offline_share_uses_the_last_known_index() {
    let (dir, server) = space_server(false).await;
    let moved = dir.path().join("share-away");
    std::fs::rename(share_dir(&dir), &moved).unwrap();
    let body = space_of(&server, "Photos").await;
    assert_eq!(body["online"], false);
    assert_eq!(body["total_bytes"], 560);
}

#[tokio::test]
async fn space_matches_what_clean_moves_to_the_trash() {
    let (dir, server) = space_server(false).await;
    // A whole folder with contents plus a single file, exactly what the Space map sends.
    let body = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "Photos/2019", "allow_non_empty": true }, { "share_id": 1, "path": "Docs/r.pdf" }]),
    )
    .await;
    assert_eq!(body["trashed"], 2);
    assert!(!share_dir(&dir).join("Photos/2019").exists());
    assert!(share_dir(&dir).join("Photos/2020/d.jpg").exists());
    assert_eq!(trash_names(&server).await, vec!["2019", "r.pdf"]);
    rescan(&server).await;
    let root = space_of(&server, "").await;
    assert_eq!(root["total_bytes"], 5000 + 10 + 110 + 27);
    let photos = space_of(&server, "Photos").await;
    assert_eq!(
        space_rows(&photos),
        vec![("2020".to_string(), true, 10, 1, "image".to_string())]
    );
    // A folder with contents still needs the explicit flag.
    let refused = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "Docs" }]),
    )
    .await;
    assert_eq!(
        failed_paths(&refused),
        vec![("Docs".to_string(), "folder is not empty".to_string())]
    );
}

/// Adds a second share, a folder with a recognisable absolute path, and rescans.
async fn add_second_share(dir: &tempfile::TempDir, server: &Running) -> std::path::PathBuf {
    let second = dir.path().join("second-share-secret-location");
    std::fs::create_dir_all(second.join("Photos")).unwrap();
    std::fs::write(second.join("Photos/only-in-second.jpg"), vec![b'x'; 777]).unwrap();
    std::fs::write(second.join("Private.txt"), b"private").unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "Second", "path": second, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201, "{}", created.text().await.unwrap());
    rescan(server).await;
    second
}

#[tokio::test]
async fn space_keeps_shares_apart_and_never_shows_a_disk_path() {
    let (dir, server) = space_server(false).await;
    let second = add_second_share(&dir, &server).await;

    // Each share answers only for its own index rows, even where folder names are the same.
    let first_photos = space_of(&server, "Photos").await;
    assert_eq!(first_photos["total_bytes"], 560);
    let other = space_raw(&server, &[("share_id", "2"), ("path", "Photos")]).await;
    assert_eq!(other.status(), 200);
    let other: serde_json::Value = other.json().await.unwrap();
    assert_eq!(other["share_name"], "Second");
    assert_eq!(other["total_bytes"], 777);
    assert_eq!(
        space_rows(&other),
        vec![(
            "only-in-second.jpg".to_string(),
            false,
            777,
            1,
            "image".to_string()
        )]
    );

    // A folder that exists in share 2 only is not found in share 1, and the reverse.
    assert_eq!(
        space_raw(
            &server,
            &[("share_id", "1"), ("path", "Photos/only-in-second.jpg")]
        )
        .await
        .status(),
        404
    );
    assert_eq!(
        space_raw(&server, &[("share_id", "2"), ("path", "Docs")])
            .await
            .status(),
        404
    );
    let root = space_raw(&server, &[("share_id", "2")])
        .await
        .json::<serde_json::Value>()
        .await
        .unwrap();
    assert_eq!(root["total_bytes"], 777 + 7);
    let first_root = space_of(&server, "").await;
    assert!(space_rows(&first_root).iter().all(|r| r.0 != "Private.txt"));

    // No answer, error or success, carries an absolute path of any share or of the data folder.
    let mut bodies = vec![
        serde_json::to_string(&first_root).unwrap(),
        serde_json::to_string(&root).unwrap(),
    ];
    for query in [
        vec![("share_id", "1"), ("path", "Nope")],
        vec![("share_id", "99")],
        vec![("share_id", "1"), ("path", "big.mkv")],
        vec![
            ("share_id", "1"),
            ("path", "../second-share-secret-location"),
        ],
    ] {
        bodies.push(space_raw(&server, &query).await.text().await.unwrap());
    }
    let secrets = [
        second.to_string_lossy().to_string(),
        share_dir(&dir).to_string_lossy().to_string(),
        dir.path().to_string_lossy().to_string(),
    ];
    for body in bodies {
        for secret in &secrets {
            assert!(!body.contains(secret.as_str()), "{body} leaks {secret}");
        }
    }
}

#[tokio::test]
async fn space_handles_names_with_multibyte_characters() {
    let (dir, server) = fresh_server().await;
    let folder = share_dir(&dir).join("Fotos é日本");
    std::fs::create_dir_all(folder.join("Ünï")).unwrap();
    std::fs::write(folder.join("Ünï/ß.jpg"), vec![b'x'; 30]).unwrap();
    std::fs::write(folder.join("日本.txt"), vec![b'x'; 20]).unwrap();
    rescan(&server).await;
    let body = space_of(&server, "Fotos é日本").await;
    assert_eq!(body["total_bytes"], 50);
    assert_eq!(
        space_rows(&body),
        vec![
            ("Ünï".to_string(), true, 30, 1, "image".to_string()),
            ("日本.txt".to_string(), false, 20, 1, "doc".to_string())
        ]
    );
    assert_eq!(body["items"][0]["path"], "Fotos é日本/Ünï");
    assert_eq!(
        space_of(&server, "Fotos é日本/Ünï").await["items"][0]["name"],
        "ß.jpg"
    );
}

#[cfg(unix)]
#[tokio::test]
async fn space_does_not_follow_a_symlink_out_of_the_share() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    let outside = dir.path().join("outside");
    std::fs::create_dir_all(outside.join("deep")).unwrap();
    std::fs::write(outside.join("secret.bin"), vec![b'x'; 4096]).unwrap();
    std::fs::write(outside.join("deep/more.bin"), vec![b'x'; 4096]).unwrap();
    std::fs::write(share.join("real.txt"), b"hello").unwrap();
    std::fs::create_dir(share.join("inside")).unwrap();
    std::fs::write(share.join("inside/f.txt"), b"abc").unwrap();
    std::os::unix::fs::symlink(&outside, share.join("up")).unwrap();
    std::os::unix::fs::symlink(outside.join("secret.bin"), share.join("link.bin")).unwrap();
    // A link that stays inside the share is not followed either: its target is counted once, where it lives.
    std::os::unix::fs::symlink(share.join("inside"), share.join("again")).unwrap();
    rescan(&server).await;

    let root = space_of(&server, "").await;
    assert_eq!(root["total_bytes"], 5 + 3, "only real files are counted");
    assert_eq!(root["total_files"], 2);
    let names: Vec<String> = space_rows(&root).into_iter().map(|r| r.0).collect();
    assert!(
        names
            .iter()
            .all(|n| n != "up" && n != "link.bin" && n != "again"),
        "{names:?}"
    );
    // The links cannot be drilled into: they are not in the index, so they are plain "not found".
    for path in ["up", "up/deep", "again", "again/f.txt"] {
        assert_eq!(
            space_raw(&server, &[("share_id", "1"), ("path", path)])
                .await
                .status(),
            404,
            "{path}"
        );
    }
}

#[tokio::test]
async fn space_runs_side_by_side_without_stalling_the_server() {
    // The sums run on the blocking pool, so a slow map must not stop quick calls from being answered.
    let (dir, server) = fresh_server().await;
    let many = share_dir(&dir).join("many");
    std::fs::create_dir(&many).unwrap();
    for i in 0..600usize {
        std::fs::write(many.join(format!("f{i}.bin")), b"x").unwrap();
    }
    rescan(&server).await;
    let slow = space_in_parallel(&server, 12).await;
    assert!(slow.iter().all(|b| b["total_files"] == 600));
    let health = server
        .client
        .get(format!("{}/healthz", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(health.status(), 200);
}

async fn space_in_parallel(server: &Running, copies: usize) -> Vec<serde_json::Value> {
    let mut tasks = Vec::new();
    for _ in 0..copies {
        let client = server.client.clone();
        let url = format!("{}/api/v1/housekeeping/space", server.base);
        tasks.push(tokio::spawn(async move {
            client
                .get(url)
                .query(&[("share_id", "1"), ("path", "many")])
                .send()
                .await
                .unwrap()
                .json::<serde_json::Value>()
                .await
                .unwrap()
        }));
    }
    let mut out = Vec::new();
    for task in tasks {
        out.push(task.await.unwrap());
    }
    out
}

// ---- Duplicate finder ----

fn pattern(len: usize, seed: u8) -> Vec<u8> {
    (0..len)
        .map(|i| ((i as u32 * 31 + seed as u32) % 251) as u8)
        .collect()
}

async fn find_dupes(server: &Running) -> serde_json::Value {
    let started = server
        .client
        .post(format!(
            "{}/api/v1/housekeeping/duplicates/scan",
            server.base
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(started.status(), 202);
    for _ in 0..400 {
        let body = get_json(server, "/api/v1/housekeeping/duplicates").await;
        if body["scanning"] == false && body["scanned_at"].is_string() {
            return body;
        }
        tokio::time::sleep(std::time::Duration::from_millis(25)).await;
    }
    panic!("the duplicate scan did not finish");
}

fn group_paths(body: &serde_json::Value) -> Vec<Vec<String>> {
    body["groups"]
        .as_array()
        .unwrap()
        .iter()
        .map(|g| {
            g["files"]
                .as_array()
                .unwrap()
                .iter()
                .map(|f| f["path"].as_str().unwrap().to_string())
                .collect()
        })
        .collect()
}

#[tokio::test]
async fn status_without_a_scan_is_empty() {
    let (_dir, server) = fresh_server().await;
    let body = get_json(&server, "/api/v1/housekeeping/duplicates").await;
    assert_eq!(body["scanning"], false);
    assert!(body["scanned_at"].is_null());
    assert_eq!(body["groups"].as_array().unwrap().len(), 0);
    assert_eq!(body["wasted_bytes"], 0);
}

#[tokio::test]
async fn finds_identical_files_newest_first() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join("one")).unwrap();
    std::fs::create_dir_all(share.join("two")).unwrap();
    std::fs::write(share.join("one/old.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(share.join("two/new.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(share.join("unique.bin"), pattern(2048, 2)).unwrap();
    set_mtime(&share.join("one/old.bin"), 1_600_000_000);
    set_mtime(&share.join("two/new.bin"), 1_700_000_000);
    let body = find_dupes(&server).await;
    assert_eq!(group_paths(&body), vec![vec!["two/new.bin", "one/old.bin"]]);
    let group = &body["groups"][0];
    assert_eq!(group["size"], 2048);
    assert_eq!(group["wasted"], 2048);
    assert_eq!(body["wasted_bytes"], 2048);
    let first = &group["files"][0];
    assert_eq!(
        (
            first["share_id"].as_i64(),
            first["share_name"].as_str(),
            first["name"].as_str()
        ),
        (Some(1), Some("Media"), Some("new.bin"))
    );
    assert!(first["modified_at"].as_str().unwrap().ends_with('Z'));
    assert_eq!(body["scanning"], false);
    assert_eq!(body["done"], body["total"]);
}

#[tokio::test]
async fn three_copies_waste_two() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for name in ["a.bin", "b.bin", "c.bin"] {
        std::fs::write(share.join(name), pattern(5000, 4)).unwrap();
    }
    let body = find_dupes(&server).await;
    assert_eq!(body["groups"][0]["files"].as_array().unwrap().len(), 3);
    assert_eq!(body["groups"][0]["wasted"], 10_000);
}

#[tokio::test]
async fn duplicates_across_shares_are_found() {
    let (dir, server) = fresh_server().await;
    let second = dir.path().join("share2");
    std::fs::create_dir_all(&second).unwrap();
    std::fs::write(share_dir(&dir).join("a.bin"), pattern(3000, 6)).unwrap();
    std::fs::write(second.join("b.bin"), pattern(3000, 6)).unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "Second", "path": second, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let body = find_dupes(&server).await;
    let files = body["groups"][0]["files"].as_array().unwrap();
    let mut shares: Vec<i64> = files
        .iter()
        .map(|f| f["share_id"].as_i64().unwrap())
        .collect();
    shares.sort();
    assert_eq!(shares, vec![1, 2]);
}

#[tokio::test]
async fn not_duplicates_when_content_differs() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.bin"), pattern(4096, 1)).unwrap();
    std::fs::write(share.join("b.bin"), pattern(4096, 2)).unwrap();
    let one = pattern(100 * 1024, 5);
    let mut two = one.clone();
    two[70_000] ^= 0xff;
    std::fs::write(share.join("big1.bin"), &one).unwrap();
    std::fs::write(share.join("big2.bin"), &two).unwrap();
    assert!(group_paths(&find_dupes(&server).await).is_empty());
}

#[tokio::test]
async fn small_and_empty_files_are_never_duplicates() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("s1.bin"), pattern(1023, 1)).unwrap();
    std::fs::write(share.join("s2.bin"), pattern(1023, 1)).unwrap();
    std::fs::write(share.join("z1"), b"").unwrap();
    std::fs::write(share.join("z2"), b"").unwrap();
    assert!(group_paths(&find_dupes(&server).await).is_empty());
}

#[tokio::test]
async fn a_copy_moved_to_the_trash_is_no_longer_a_duplicate() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(share.join("b.bin"), pattern(2048, 1)).unwrap();
    assert_eq!(group_paths(&find_dupes(&server).await).len(), 1);
    assert_eq!(delete_path(&server, "b.bin").await.status(), 204);
    assert!(group_paths(&find_dupes(&server).await).is_empty());
}

#[tokio::test]
async fn files_in_the_trash_folder_are_never_candidates() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join(".hearth-trash/abc")).unwrap();
    std::fs::write(share.join(".hearth-trash/abc/x.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(share.join(".hearth-trash/abc/y.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(share.join("real.bin"), pattern(2048, 1)).unwrap();
    assert!(group_paths(&find_dupes(&server).await).is_empty());
}

#[tokio::test]
async fn groups_are_sorted_by_wasted_space() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for name in ["s1.bin", "s2.bin", "s3.bin"] {
        std::fs::write(share.join(name), pattern(2048, 1)).unwrap(); // wastes 4096
    }
    for name in ["l1.bin", "l2.bin"] {
        std::fs::write(share.join(name), pattern(8192, 2)).unwrap(); // wastes 8192
    }
    let body = find_dupes(&server).await;
    let wasted: Vec<u64> = body["groups"]
        .as_array()
        .unwrap()
        .iter()
        .map(|g| g["wasted"].as_u64().unwrap())
        .collect();
    assert_eq!(wasted, vec![8192, 4096]);
    assert_eq!(body["wasted_bytes"], 12_288);
}

#[tokio::test]
async fn at_most_200_groups_but_the_total_counts_all() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    for i in 0..210u32 {
        let content: Vec<u8> = format!("{i:05}").bytes().cycle().take(1024).collect();
        std::fs::write(share.join(format!("p{i:03}-a.bin")), &content).unwrap();
        std::fs::write(share.join(format!("p{i:03}-b.bin")), &content).unwrap();
    }
    let body = find_dupes(&server).await;
    assert_eq!(body["groups"].as_array().unwrap().len(), 200);
    assert_eq!(body["wasted_bytes"], 210 * 1024);
}

#[tokio::test]
async fn two_quick_scan_requests_are_both_accepted() {
    let (dir, server) = fresh_server().await;
    std::fs::write(share_dir(&dir).join("a.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(share_dir(&dir).join("b.bin"), pattern(2048, 1)).unwrap();
    let url = format!("{}/api/v1/housekeeping/duplicates/scan", server.base);
    let first = server.client.post(&url).send().await.unwrap();
    let second = server.client.post(&url).send().await.unwrap();
    assert_eq!(
        (first.status().as_u16(), second.status().as_u16()),
        (202, 202)
    );
    assert_eq!(
        first.json::<serde_json::Value>().await.unwrap()["scanning"],
        true
    );
    let body = find_dupes(&server).await;
    assert_eq!(body["groups"].as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn duplicate_endpoints_require_login() {
    let (_dir, server) = fresh_server().await;
    let anon = reqwest::Client::new();
    assert_eq!(
        anon.get(format!("{}/api/v1/housekeeping/duplicates", server.base))
            .send()
            .await
            .unwrap()
            .status(),
        401
    );
    assert_eq!(
        anon.post(format!(
            "{}/api/v1/housekeeping/duplicates/scan",
            server.base
        ))
        .send()
        .await
        .unwrap()
        .status(),
        401
    );
}

// ---- Clean up ----

async fn clean(server: &Running, items: serde_json::Value) -> reqwest::Response {
    server
        .client
        .post(format!("{}/api/v1/housekeeping/clean", server.base))
        .json(&serde_json::json!({ "items": items }))
        .send()
        .await
        .unwrap()
}

async fn clean_ok(server: &Running, items: serde_json::Value) -> serde_json::Value {
    let response = clean(server, items).await;
    assert_eq!(response.status(), 200);
    response.json().await.unwrap()
}

fn failed_paths(body: &serde_json::Value) -> Vec<(String, String)> {
    body["failed"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| {
            (
                f["path"].as_str().unwrap().to_string(),
                f["error"].as_str().unwrap().to_string(),
            )
        })
        .collect()
}

async fn trash_names(server: &Running) -> Vec<String> {
    let body = get_json(server, "/api/v1/trash").await;
    let mut names: Vec<String> = body["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| i["name"].as_str().unwrap().to_string())
        .collect();
    names.sort();
    names
}

#[tokio::test]
async fn clean_moves_items_to_the_trash() {
    let (dir, server) = tidy_server().await;
    let body = clean_ok(&server, serde_json::json!([{ "share_id": 1, "path": "a.jpg" }, { "share_id": 1, "path": "Docs/c.txt" }])).await;
    assert_eq!(body["trashed"], 2);
    assert!(body["failed"].as_array().unwrap().is_empty());
    assert!(!share_dir(&dir).join("a.jpg").exists());
    assert!(!share_dir(&dir).join("Docs/c.txt").exists());
    assert!(share_dir(&dir).join("b.mp4").exists());
    assert_eq!(trash_names(&server).await, vec!["a.jpg", "c.txt"]);
}

#[tokio::test]
async fn cleaned_items_can_be_restored() {
    let (dir, server) = tidy_server().await;
    clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "a.jpg" }]),
    )
    .await;
    let trash = get_json(&server, "/api/v1/trash").await;
    let id = trash["items"][0]["id"].as_str().unwrap().to_string();
    let restored = server
        .client
        .post(format!("{}/api/v1/trash/{id}/restore", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(restored.status(), 200);
    assert!(share_dir(&dir).join("a.jpg").exists());
}

#[tokio::test]
async fn clean_trashes_a_root_level_office_lock_file() {
    let (dir, server) = tidy_server().await;
    std::fs::write(share_dir(&dir).join("~$root.docx"), b"lock").unwrap();
    let body = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "~$root.docx" }]),
    )
    .await;
    assert_eq!(body["trashed"], 1);
    assert!(body["failed"].as_array().unwrap().is_empty());
    assert!(!share_dir(&dir).join("~$root.docx").exists());
    assert!(trash_names(&server)
        .await
        .contains(&"~$root.docx".to_string()));
    // Other escape shapes are still refused.
    let refused = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "~/../a.jpg" }]),
    )
    .await;
    assert_eq!(refused["trashed"], 0);
    assert!(share_dir(&dir).join("a.jpg").exists());
}

#[tokio::test]
async fn clean_requires_login() {
    let (_dir, server) = tidy_server().await;
    let response = reqwest::Client::new()
        .post(format!("{}/api/v1/housekeeping/clean", server.base))
        .json(&serde_json::json!({ "items": [{ "share_id": 1, "path": "a.jpg" }] }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 401);
}

#[tokio::test]
async fn empty_and_oversized_item_lists_are_400() {
    let (_dir, server) = tidy_server().await;
    assert_eq!(clean(&server, serde_json::json!([])).await.status(), 400);
    let many: Vec<_> = (0..501)
        .map(|i| serde_json::json!({ "share_id": 1, "path": format!("x{i}") }))
        .collect();
    assert_eq!(clean(&server, serde_json::json!(many)).await.status(), 400);
    let exactly: Vec<_> = (0..500)
        .map(|i| serde_json::json!({ "share_id": 1, "path": format!("x{i}") }))
        .collect();
    let body = clean_ok(&server, serde_json::json!(exactly)).await;
    assert_eq!(
        body["failed"].as_array().unwrap().len(),
        500,
        "500 is allowed; each missing file is reported"
    );
}

#[tokio::test]
async fn read_only_share_item_fails_but_others_succeed() {
    let (dir, server) = tidy_server().await;
    let second = dir.path().join("ro");
    std::fs::create_dir_all(&second).unwrap();
    std::fs::write(second.join("keep.txt"), "x").unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "ReadOnly", "path": second, "writable": false }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let body = clean_ok(&server, serde_json::json!([{ "share_id": 2, "path": "keep.txt" }, { "share_id": 1, "path": "a.jpg" }])).await;
    assert_eq!(body["trashed"], 1);
    assert_eq!(
        failed_paths(&body),
        vec![("keep.txt".to_string(), "share is read-only".to_string())]
    );
    assert!(second.join("keep.txt").exists());
}

#[tokio::test]
async fn unknown_share_and_missing_path_are_reported() {
    let (_dir, server) = tidy_server().await;
    let body = clean_ok(&server, serde_json::json!([{ "share_id": 99, "path": "a.jpg" }, { "share_id": 1, "path": "nope.txt" }])).await;
    assert_eq!(body["trashed"], 0);
    let failed = failed_paths(&body);
    assert_eq!(failed.len(), 2);
    assert!(failed.iter().all(|(_, error)| !error.is_empty()));
}

#[tokio::test]
async fn unsafe_paths_are_refused() {
    let (dir, server) = tidy_server().await;
    std::fs::create_dir_all(share_dir(&dir).join(".hearth-trash/abc")).unwrap();
    std::fs::write(share_dir(&dir).join(".hearth-trash/abc/x"), "x").unwrap();
    let outside = dir.path().join("outside.txt");
    std::fs::write(&outside, "keep me").unwrap();
    let body = clean_ok(
        &server,
        serde_json::json!([
            { "share_id": 1, "path": "" },
            { "share_id": 1, "path": ".hearth-trash/abc/x" },
            { "share_id": 1, "path": "../outside.txt" },
            { "share_id": 1, "path": "Docs/../../outside.txt" }
        ]),
    )
    .await;
    assert_eq!(body["trashed"], 0);
    assert_eq!(body["failed"].as_array().unwrap().len(), 4);
    assert!(outside.exists());
    assert!(share_dir(&dir).join(".hearth-trash/abc/x").exists());
}

#[tokio::test]
async fn partial_failure_still_trashes_the_rest() {
    let (dir, server) = tidy_server().await;
    let body = clean_ok(
        &server,
        serde_json::json!([
            { "share_id": 1, "path": "a.jpg" },
            { "share_id": 1, "path": "missing.txt" },
            { "share_id": 1, "path": "" },
            { "share_id": 1, "path": "b.mp4" }
        ]),
    )
    .await;
    assert_eq!(body["trashed"], 2);
    let failed: Vec<String> = failed_paths(&body).into_iter().map(|(p, _)| p).collect();
    assert_eq!(failed, vec!["missing.txt", ""]);
    assert!(!share_dir(&dir).join("a.jpg").exists() && !share_dir(&dir).join("b.mp4").exists());
}

#[tokio::test]
async fn an_empty_folder_is_trashed() {
    let (dir, server) = tidy_server().await;
    let body = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "EmptyDir" }]),
    )
    .await;
    assert_eq!(body["trashed"], 1);
    assert!(!share_dir(&dir).join("EmptyDir").exists());
    assert_eq!(trash_names(&server).await, vec!["EmptyDir"]);
}

#[tokio::test]
async fn empty_folder_that_filled_up_is_refused() {
    let (dir, server) = tidy_server().await;
    // It was empty when the index last looked; now it holds a file.
    std::fs::write(share_dir(&dir).join("EmptyDir/new.txt"), "precious").unwrap();
    let body = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "EmptyDir" }]),
    )
    .await;
    assert_eq!(body["trashed"], 0);
    assert_eq!(
        failed_paths(&body),
        vec![("EmptyDir".to_string(), "folder is not empty".to_string())]
    );
    assert_eq!(
        std::fs::read_to_string(share_dir(&dir).join("EmptyDir/new.txt")).unwrap(),
        "precious"
    );
}

#[tokio::test]
async fn allow_non_empty_trashes_a_folder_with_its_contents() {
    let (dir, server) = tidy_server().await;
    let body = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "Docs", "allow_non_empty": true }]),
    )
    .await;
    assert_eq!(body["trashed"], 1);
    assert!(!share_dir(&dir).join("Docs").exists());
    assert_eq!(trash_names(&server).await, vec!["Docs"]);
}

#[tokio::test]
async fn the_same_item_twice_is_trashed_once() {
    let (_dir, server) = tidy_server().await;
    let body = clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "a.jpg" }, { "share_id": 1, "path": "a.jpg" }]),
    )
    .await;
    assert_eq!(body["trashed"], 1);
    assert_eq!(body["failed"].as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn cleaned_files_leave_search_after_a_rescan() {
    let (_dir, server) = tidy_server().await;
    assert!(names(&search(&server, &[("q", "b")]).await).contains(&"b.mp4".to_string()));
    clean_ok(
        &server,
        serde_json::json!([{ "share_id": 1, "path": "b.mp4" }]),
    )
    .await;
    rescan(&server).await;
    assert!(!names(&search(&server, &[("q", "b")]).await).contains(&"b.mp4".to_string()));
}

#[tokio::test]
async fn overlapping_shares_do_not_make_a_file_its_own_duplicate() {
    let (dir, server) = fresh_server().await;
    let inner = share_dir(&dir).join("inner");
    std::fs::create_dir_all(&inner).unwrap();
    std::fs::write(inner.join("a.bin"), pattern(2048, 1)).unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "Inner", "path": inner, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    // The same physical file is now listed twice, once per share.
    assert!(group_paths(&find_dupes(&server).await).is_empty());
}

#[tokio::test]
async fn overlapping_shares_still_report_real_duplicates_once_each() {
    let (dir, server) = fresh_server().await;
    let inner = share_dir(&dir).join("inner");
    std::fs::create_dir_all(&inner).unwrap();
    std::fs::write(inner.join("a.bin"), pattern(2048, 1)).unwrap();
    std::fs::write(inner.join("b.bin"), pattern(2048, 1)).unwrap();
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&serde_json::json!({ "name": "Inner", "path": inner, "writable": true }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let body = find_dupes(&server).await;
    let groups = body["groups"].as_array().unwrap();
    assert_eq!(groups.len(), 1);
    let mut names: Vec<&str> = groups[0]["files"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| f["name"].as_str().unwrap())
        .collect();
    names.sort();
    assert_eq!(
        names,
        vec!["a.bin", "b.bin"],
        "each real file once, not once per share"
    );
    assert_eq!(groups[0]["wasted"], 2048);
}

#[cfg(unix)]
#[tokio::test]
async fn hard_links_are_not_duplicates() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("a.bin"), pattern(4096, 3)).unwrap();
    std::fs::hard_link(share.join("a.bin"), share.join("linked.bin")).unwrap();
    assert!(
        group_paths(&find_dupes(&server).await).is_empty(),
        "two names for one file waste nothing"
    );
}

#[tokio::test]
async fn favorites_round_trip_and_reject_traversal() {
    let (_dir, server) = fresh_server().await;
    let added = server
        .client
        .post(format!("{}/api/v1/favorites", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "docs/report.pdf" }))
        .send()
        .await
        .unwrap();
    assert_eq!(added.status(), 200);

    // Idempotent duplicate add
    let dup = server
        .client
        .post(format!("{}/api/v1/favorites", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "docs/report.pdf" }))
        .send()
        .await
        .unwrap();
    assert_eq!(dup.status(), 200);

    // Traversal rejected
    let bad = server
        .client
        .post(format!("{}/api/v1/favorites", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "../secret" }))
        .send()
        .await
        .unwrap();
    assert_eq!(bad.status(), 400);

    let list = get_json(&server, "/api/v1/favorites").await;
    let items = list["items"].as_array().unwrap();
    assert_eq!(items.len(), 1);
    assert_eq!(items[0]["path"], "docs/report.pdf");
    assert_eq!(items[0]["name"], "report.pdf");

    let meta = get_json(&server, "/api/v1/organize/folder?share_id=1&directory=docs").await;
    assert_eq!(meta["favorites"], serde_json::json!(["docs/report.pdf"]));

    let removed = server
        .client
        .delete(format!(
            "{}/api/v1/favorites?share_id=1&path=docs%2Freport.pdf",
            server.base
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(removed.status(), 200);

    let after = get_json(&server, "/api/v1/favorites").await;
    assert_eq!(after["items"].as_array().unwrap().len(), 0);
}

#[tokio::test]
async fn tags_crud_and_item_assignment() {
    let (_dir, server) = fresh_server().await;
    let created = server
        .client
        .post(format!("{}/api/v1/tags", server.base))
        .json(&serde_json::json!({ "name": "Taxes", "color": "emerald" }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let tag: serde_json::Value = created.json().await.unwrap();
    let tag_id = tag["id"].as_i64().unwrap();
    assert_eq!(tag["name"], "Taxes");
    assert_eq!(tag["color"], "emerald");

    // Duplicate name (case-insensitive) rejected
    let dup = server
        .client
        .post(format!("{}/api/v1/tags", server.base))
        .json(&serde_json::json!({ "name": "taxes" }))
        .send()
        .await
        .unwrap();
    assert_eq!(dup.status(), 409);

    // Invalid color rejected
    let bad_color = server
        .client
        .post(format!("{}/api/v1/tags", server.base))
        .json(&serde_json::json!({ "name": "Trip", "color": "neon-pink" }))
        .send()
        .await
        .unwrap();
    assert_eq!(bad_color.status(), 400);

    // Attach to item
    let attach = server
        .client
        .post(format!("{}/api/v1/tags/{tag_id}/items", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "2026/w2.pdf" }))
        .send()
        .await
        .unwrap();
    assert_eq!(attach.status(), 200);

    let tags = get_json(&server, "/api/v1/tags").await;
    assert_eq!(tags["tags"][0]["count"], 1);

    let folder_meta = get_json(&server, "/api/v1/organize/folder?share_id=1&directory=2026").await;
    assert_eq!(folder_meta["item_tags"]["2026/w2.pdf"][0]["name"], "Taxes");

    let by_tag = get_json(&server, &format!("/api/v1/tags/{tag_id}/items")).await;
    assert_eq!(by_tag["items"].as_array().unwrap().len(), 1);
    assert_eq!(by_tag["items"][0]["path"], "2026/w2.pdf");

    // Rename & recolor
    let patched = server
        .client
        .patch(format!("{}/api/v1/tags/{tag_id}", server.base))
        .json(&serde_json::json!({ "name": "Finance", "color": "cobalt" }))
        .send()
        .await
        .unwrap();
    assert_eq!(patched.status(), 200);
    let patched_body: serde_json::Value = patched.json().await.unwrap();
    assert_eq!(patched_body["name"], "Finance");
    assert_eq!(patched_body["color"], "cobalt");

    // Delete cleans up item_tags too
    let deleted = server
        .client
        .delete(format!("{}/api/v1/tags/{tag_id}", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(deleted.status(), 200);

    let after_tags = get_json(&server, "/api/v1/tags").await;
    assert_eq!(after_tags["tags"].as_array().unwrap().len(), 0);
}

#[tokio::test]
async fn bulk_zip_deduplicates_and_has_valid_eocd() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join("folder")).unwrap();
    std::fs::write(share.join("folder/a.txt"), b"hello world").unwrap();

    let res = server
        .client
        .post(format!("{}/api/v1/shares/1/zip", server.base))
        .json(&serde_json::json!({ "paths": ["folder", "folder/a.txt"], "name": "bundle" }))
        .send()
        .await
        .unwrap();
    assert_eq!(res.status(), 200);
    assert_eq!(
        res.headers().get("content-type").unwrap(),
        "application/zip"
    );
    let bytes = res.bytes().await.unwrap();
    assert!(bytes.len() >= 22);
    // Verify EOCD signature and entry count == 1 (deduplicated)
    let eocd = bytes.len() - 22;
    assert_eq!(&bytes[eocd..eocd + 4], &[0x50, 0x4b, 0x05, 0x06]);
    let entry_count = u16::from_le_bytes([bytes[eocd + 10], bytes[eocd + 11]]);
    assert_eq!(entry_count, 1);
}

#[tokio::test]
async fn bulk_delete_move_copy_and_safety() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::create_dir_all(share.join("dest")).unwrap();
    std::fs::write(share.join("doc.txt"), b"important").unwrap();

    // Copy doc.txt into dest/
    let cp = server
        .client
        .post(format!("{}/api/v1/shares/1/copy", server.base))
        .json(&serde_json::json!({ "paths": ["doc.txt"], "dest_dir": "dest" }))
        .send()
        .await
        .unwrap();
    assert_eq!(cp.status(), 200);
    let cp_body: serde_json::Value = cp.json().await.unwrap();
    assert_eq!(cp_body["succeeded"].as_array().unwrap().len(), 1);
    assert!(share.join("doc.txt").exists());
    assert!(share.join("dest/doc.txt").exists());

    // Self-nesting folder move rejected
    let self_mv = server
        .client
        .post(format!("{}/api/v1/shares/1/move", server.base))
        .json(&serde_json::json!({ "paths": ["dest"], "dest_dir": "dest" }))
        .send()
        .await
        .unwrap();
    let self_body: serde_json::Value = self_mv.json().await.unwrap();
    assert_eq!(self_body["failed"].as_array().unwrap().len(), 1);

    // Bulk delete rejects root and trashes doc.txt
    let del = server
        .client
        .post(format!("{}/api/v1/shares/1/bulk-delete", server.base))
        .json(&serde_json::json!({ "paths": ["", "doc.txt"] }))
        .send()
        .await
        .unwrap();
    let del_body: serde_json::Value = del.json().await.unwrap();
    assert_eq!(del_body["trashed"], 1);
    assert_eq!(del_body["failed"].as_array().unwrap().len(), 1);
    assert!(!share.join("doc.txt").exists());
}

#[tokio::test]
async fn share_links_stream_password_and_role_checks() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("secret.txt"), b"top-secret-data").unwrap();

    // Missing file rejected at creation time
    let missing = server
        .client
        .post(format!("{}/api/v1/share-links", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "nope.txt", "mode": "download" }))
        .send()
        .await
        .unwrap();
    assert_eq!(missing.status(), 404);

    // Create password-protected download link
    let created = server
        .client
        .post(format!("{}/api/v1/share-links", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "secret.txt", "mode": "download", "password": "open-sesame", "expires_in_hours": 1 }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let link: serde_json::Value = created.json().await.unwrap();
    let token = link["token"].as_str().unwrap();

    // Wrong password -> 401
    let anon = reqwest::Client::new();
    let bad = anon
        .get(format!(
            "{}/api/v1/public/links/{token}/download",
            server.base
        ))
        .header("x-link-password", "wrong")
        .send()
        .await
        .unwrap();
    assert_eq!(bad.status(), 401);

    // Correct password via header -> 200 streamed with Content-Length
    let ok = anon
        .get(format!(
            "{}/api/v1/public/links/{token}/download",
            server.base
        ))
        .header("x-link-password", "open-sesame")
        .send()
        .await
        .unwrap();
    assert_eq!(ok.status(), 200);
    assert_eq!(ok.headers().get("content-length").unwrap(), "15");
    assert_eq!(ok.bytes().await.unwrap().as_ref(), b"top-secret-data");

    // Create a member account and verify it cannot create/delete users
    let mk_member = server
        .client
        .post(format!("{}/api/v1/users", server.base))
        .json(
            &serde_json::json!({ "username": "bob", "password": "password123", "role": "member" }),
        )
        .send()
        .await
        .unwrap();
    assert_eq!(mk_member.status(), 201);

    let bob_client = reqwest::Client::builder()
        .cookie_store(true)
        .build()
        .unwrap();
    let bob_login = bob_client
        .post(format!("{}/api/v1/login", server.base))
        .json(&serde_json::json!({ "username": "bob", "password": "password123" }))
        .send()
        .await
        .unwrap();
    assert_eq!(bob_login.status(), 200);

    let forbidden = bob_client
        .post(format!("{}/api/v1/users", server.base))
        .json(&serde_json::json!({ "username": "eve", "password": "password123", "role": "admin" }))
        .send()
        .await
        .unwrap();
    assert_eq!(forbidden.status(), 403);
}

#[tokio::test]
async fn ai_settings_never_return_api_key_and_batch_rollback() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);

    // Reject non-http base URL for compatible provider
    let bad_url = server
        .client
        .put(format!("{}/api/v1/ai/settings", server.base))
        .json(&serde_json::json!({ "provider": "compatible", "base_url": "file:///etc/passwd", "allowed_share_ids": [] }))
        .send()
        .await
        .unwrap();
    assert_eq!(bad_url.status(), 400);

    // Save secret key and confirm GET never leaks it
    let save = server
        .client
        .put(format!("{}/api/v1/ai/settings", server.base))
        .json(&serde_json::json!({ "provider": "openai", "model": "gpt-4o-mini", "api_key": "sk-super-secret-value", "allowed_share_ids": [1] }))
        .send()
        .await
        .unwrap();
    assert_eq!(save.status(), 200);

    let got = get_json(&server, "/api/v1/ai/settings").await;
    assert_eq!(got["has_api_key"], true);
    assert!(!got.to_string().contains("sk-super-secret-value"));

    // Batch where op #1 succeeds (mkdir) and op #2 fails (rename missing file) rolls back op #1
    let fail = server
        .client
        .post(format!("{}/api/v1/ai/batches/apply", server.base))
        .json(&serde_json::json!({
            "summary": "test rollback",
            "ops": [
                { "op": "mkdir", "share_id": 1, "path": "should_rollback" },
                { "op": "rename", "share_id": 1, "path": "missing.txt", "to": "other.txt" }
            ]
        }))
        .send()
        .await
        .unwrap();
    assert_ne!(fail.status(), 200);
    assert!(!share.join("should_rollback").exists());
}

#[tokio::test]
async fn version_snapshot_and_restore_round_trip() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("notes.txt"), b"v1 content").unwrap();

    let snap = server
        .client
        .post(format!("{}/api/v1/versions", server.base))
        .json(&serde_json::json!({ "share_id": 1, "path": "notes.txt", "note": "first" }))
        .send()
        .await
        .unwrap();
    assert_eq!(snap.status(), 200);
    let snap_body: serde_json::Value = snap.json().await.unwrap();
    let vid = snap_body["id"].as_str().unwrap();

    std::fs::write(share.join("notes.txt"), b"v2 overwritten").unwrap();
    let restore = server
        .client
        .post(format!("{}/api/v1/versions/{vid}/restore", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(restore.status(), 200);
    assert_eq!(
        std::fs::read(share.join("notes.txt")).unwrap(),
        b"v1 content"
    );
}

#[tokio::test]
async fn system_health_and_connect_info() {
    let (_dir, server) = fresh_server().await;
    let health = get_json(&server, "/api/v1/system/health").await;
    assert!(health["status"].is_string());
    assert!(health["summary"]["shares_total"].is_number());

    let connect = get_json(&server, "/api/v1/system/connect").await;
    assert!(connect["primary_url"]
        .as_str()
        .unwrap()
        .starts_with("http://"));
    assert!(!connect["urls"].as_array().unwrap().is_empty());
    // The server does not serve WebDAV, so it must not advertise an address for it.
    assert!(connect.get("webdav").is_none());
    assert!(!connect.to_string().contains("webdav"));

    let healthz = reqwest::get(format!("{}/healthz", server.base))
        .await
        .unwrap();
    assert_eq!(healthz.status(), 200);
    let hz: serde_json::Value = healthz.json().await.unwrap();
    assert_eq!(hz["status"], "ok");

    let info = get_json(&server, "/api/v1/system/info").await;
    assert!(info["version"].is_string());
    assert!(info["shares"].as_i64().unwrap() >= 1);

    let roots = get_json(&server, "/api/v1/system/browse").await;
    assert!(roots["entries"].is_array());
}

// ---- Remote access info and secure cookies behind an HTTPS proxy ----

static REMOTE_ACCESS_ENV_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

/// Saves the env vars remote-access tests touch and restores them on drop,
/// so parallel tests never see a half-set environment.
struct RemoteAccessEnv {
    saved: Vec<(&'static str, Option<String>)>,
}

impl RemoteAccessEnv {
    fn capture() -> Self {
        let saved = [
            "POCKET_NAS_PUBLIC_URL",
            "POCKET_NAS_TRUST_PROXY",
            "HEARTH_TRUST_PROXY",
            "POCKET_NAS_BIND",
            "HEARTH_BIND",
            "NAS_BIND",
            "POCKET_NAS_CLOUDFLARED",
            "POCKET_NAS_TUNNEL_TIMEOUT_MS",
        ]
        .into_iter()
        .map(|key| (key, std::env::var(key).ok()))
        .collect();
        Self { saved }
    }

    fn set(&self, key: &str, value: Option<&str>) {
        match value {
            Some(value) => std::env::set_var(key, value),
            None => std::env::remove_var(key),
        }
    }
}

impl Drop for RemoteAccessEnv {
    fn drop(&mut self) {
        for (key, value) in &self.saved {
            match value {
                Some(value) => std::env::set_var(key, value.clone()),
                None => std::env::remove_var(key),
            }
        }
    }
}

fn set_cookie_headers(response: &reqwest::Response) -> Vec<String> {
    response
        .headers()
        .get_all("set-cookie")
        .iter()
        .map(|v| v.to_str().unwrap().to_string())
        .collect()
}

#[tokio::test]
async fn connect_remote_access_fields_and_secure_cookies() {
    let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
    let env = RemoteAccessEnv::capture();
    // Start untrusted, wildcard-bound, with no public address.
    env.set("POCKET_NAS_PUBLIC_URL", None);
    env.set("POCKET_NAS_TRUST_PROXY", None);
    env.set("HEARTH_TRUST_PROXY", None);
    env.set("POCKET_NAS_BIND", Some("0.0.0.0:8787"));
    env.set("HEARTH_BIND", None);
    env.set("NAS_BIND", None);
    let (_dir, server) = fresh_server().await;

    let connect = get_json(&server, "/api/v1/system/connect").await;
    assert!(connect["public_url"].is_null(), "{connect}");
    assert_eq!(connect["trust_proxy"], false);
    assert!(
        connect["cloudflared"]["installed"].is_boolean(),
        "{connect}"
    );
    assert!(connect["tailscale"]["installed"].is_boolean(), "{connect}");
    assert!(connect["tailscale"]["ip"].is_null() || connect["tailscale"]["ip"].is_string());
    assert_eq!(connect["remote_warnings"], serde_json::json!([]));
    let urls = connect["urls"].as_array().unwrap();
    assert!(!urls.iter().any(|u| u["kind"] == "public"), "{urls:?}");

    // Plain-HTTP LAN login never gets Secure, even with a spoofed proto header,
    // because the proxy is not trusted.
    let anon = reqwest::Client::new();
    let login = anon
        .post(format!("{}/api/v1/login", server.base))
        .header("x-forwarded-proto", "https")
        .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    let cookies = set_cookie_headers(&login);
    assert!(
        cookies.iter().any(|c| c.starts_with("pocket_nas_session=")),
        "{cookies:?}"
    );
    assert!(!cookies.iter().any(|c| c.contains("Secure")), "{cookies:?}");

    // A valid public URL is reported without its trailing slash, gains a
    // "public" url entry last, and warns about trust-proxy and wildcard bind.
    env.set("POCKET_NAS_PUBLIC_URL", Some("https://nas.example.com/"));
    let connect = get_json(&server, "/api/v1/system/connect").await;
    assert_eq!(connect["public_url"], "https://nas.example.com");
    let urls = connect["urls"].as_array().unwrap();
    assert_eq!(urls.last().unwrap()["kind"], "public");
    assert_eq!(urls.last().unwrap()["label"], "Public address");
    assert_eq!(urls.last().unwrap()["url"], "https://nas.example.com");
    let warnings = connect["remote_warnings"].as_array().unwrap();
    assert_eq!(warnings.len(), 2, "{warnings:?}");
    assert!(warnings
        .iter()
        .any(|w| w.as_str().unwrap().contains("POCKET_NAS_TRUST_PROXY=1")));
    assert!(warnings
        .iter()
        .any(|w| w.as_str().unwrap().contains("127.0.0.1")));

    // Binding to loopback removes only the bind warning.
    env.set("POCKET_NAS_BIND", Some("127.0.0.1:8787"));
    let connect = get_json(&server, "/api/v1/system/connect").await;
    let warnings = connect["remote_warnings"].as_array().unwrap();
    assert_eq!(warnings.len(), 1, "{warnings:?}");
    assert!(warnings[0]
        .as_str()
        .unwrap()
        .contains("POCKET_NAS_TRUST_PROXY=1"));

    // An invalid public URL is ignored (null, no public entry, no warnings).
    env.set("POCKET_NAS_PUBLIC_URL", Some("ftp://nas.example.com"));
    let connect = get_json(&server, "/api/v1/system/connect").await;
    assert!(connect["public_url"].is_null(), "{connect}");
    assert_eq!(connect["remote_warnings"], serde_json::json!([]));

    // Behind a trusted HTTPS proxy the session cookie is Secure on login and
    // on logout clearing, and trust_proxy is reported.
    env.set("POCKET_NAS_TRUST_PROXY", Some("1"));
    env.set("POCKET_NAS_PUBLIC_URL", Some("https://nas.example.com"));
    let (_dir2, proxied) = fresh_server().await;
    let connect = get_json(&proxied, "/api/v1/system/connect").await;
    assert_eq!(connect["trust_proxy"], true);
    assert_eq!(connect["public_url"], "https://nas.example.com");
    // Trusted proxy: only the loopback-bind warning may remain (bind is loopback here).
    assert_eq!(
        connect["remote_warnings"],
        serde_json::json!([]),
        "{connect}"
    );

    let login = anon
        .post(format!("{}/api/v1/login", proxied.base))
        .header("x-forwarded-proto", "https")
        .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    let cookies = set_cookie_headers(&login);
    assert!(
        cookies
            .iter()
            .any(|c| c.starts_with("pocket_nas_session=") && c.contains("Secure")),
        "{cookies:?}"
    );

    // No https proto (plain HTTP through the trusted proxy): no Secure.
    let login = anon
        .post(format!("{}/api/v1/login", proxied.base))
        .header("x-forwarded-proto", "http")
        .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    let cookies = set_cookie_headers(&login);
    assert!(!cookies.iter().any(|c| c.contains("Secure")), "{cookies:?}");

    // Logout clearing over trusted https also carries Secure.
    let logout = anon
        .post(format!("{}/api/v1/logout", proxied.base))
        .header("x-forwarded-proto", "https")
        .send()
        .await
        .unwrap();
    assert_eq!(logout.status(), 204);
    let cookies = set_cookie_headers(&logout);
    assert!(
        cookies
            .iter()
            .any(|c| c.starts_with("pocket_nas_session=;") && c.contains("Secure")),
        "{cookies:?}"
    );
}

// ---- One-click Cloudflare quick tunnel (fake `cloudflared` scripts, Unix only) ----

#[cfg(unix)]
mod tunnel {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    const TUNNEL_URL: &str = "https://fake-quick-tunnel.trycloudflare.com";

    /// Like `fresh_server`, but serves with connect info so the server sees the TCP peer
    /// (`127.0.0.1` here, as for the real `cloudflared`).
    async fn tunnel_server() -> (tempfile::TempDir, Running) {
        let dir = tempfile::tempdir().unwrap();
        let share = dir.path().join("share");
        std::fs::create_dir(&share).unwrap();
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
        let server = Running {
            base: format!("http://{addr}"),
            client: reqwest::Client::builder()
                .cookie_store(true)
                .build()
                .unwrap(),
        };
        setup(&server, &share, false).await;
        (dir, server)
    }

    fn script(dir: &Path, name: &str, body: &str) -> PathBuf {
        let path = dir.join(name);
        std::fs::write(&path, format!("#!/bin/sh\n{body}\n")).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        path
    }

    /// Records its pid, arguments and number of launches, prints the link, then idles.
    fn working_script(dir: &Path) -> PathBuf {
        script(
            dir,
            "cloudflared-ok",
            &format!(
                "echo $$ > '{d}/pid'\necho \"$@\" >> '{d}/args'\necho started >> '{d}/starts'\n\
                 echo 'INF Requesting new quick Tunnel on trycloudflare.com...' >&2\n\
                 echo 'INF |  {TUNNEL_URL}  |' >&2\nexec sleep 300",
                d = dir.display()
            ),
        )
    }

    fn pid_alive(pid: &str) -> bool {
        std::process::Command::new("kill")
            .args(["-0", pid])
            .stderr(std::process::Stdio::null())
            .status()
            .map(|status| status.success())
            .unwrap_or(false)
    }

    fn read_pid(dir: &Path) -> String {
        std::fs::read_to_string(dir.join("pid"))
            .unwrap()
            .trim()
            .to_string()
    }

    async fn wait_until_gone(pid: &str) {
        for _ in 0..60 {
            if !pid_alive(pid) {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        panic!("process {pid} is still running");
    }

    async fn post_tunnel(
        client: &reqwest::Client,
        server: &Running,
        action: &str,
    ) -> reqwest::Response {
        client
            .post(format!("{}/api/v1/system/tunnel/{action}", server.base))
            .send()
            .await
            .unwrap()
    }

    async fn tunnel_json(server: &Running, action: &str) -> serde_json::Value {
        let response = post_tunnel(&server.client, server, action).await;
        assert_eq!(response.status(), 200, "{action}");
        response.json().await.unwrap()
    }

    async fn wait_for_state(server: &Running, want: &str) -> serde_json::Value {
        for _ in 0..100 {
            let value = get_json(server, "/api/v1/system/tunnel").await;
            if value["state"] == want {
                return value;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        panic!(
            "tunnel never reached {want}: {}",
            get_json(server, "/api/v1/system/tunnel").await
        );
    }

    fn env_for(program: Option<&Path>) -> RemoteAccessEnv {
        let env = RemoteAccessEnv::capture();
        env.set("POCKET_NAS_CLOUDFLARED", program.and_then(Path::to_str));
        env.set("POCKET_NAS_TUNNEL_TIMEOUT_MS", None);
        env.set("POCKET_NAS_PUBLIC_URL", None);
        env.set("POCKET_NAS_TRUST_PROXY", None);
        env.set("HEARTH_TRUST_PROXY", None);
        env.set("POCKET_NAS_BIND", Some("127.0.0.1:18787"));
        env.set("HEARTH_BIND", None);
        env.set("NAS_BIND", None);
        env
    }

    async fn login_from(server: &Running, headers: &[(&str, &str)]) -> reqwest::Response {
        let mut request = reqwest::Client::new()
            .post(format!("{}/api/v1/login", server.base))
            .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }));
        for (name, value) in headers {
            request = request.header(*name, *value);
        }
        request.send().await.unwrap()
    }

    #[tokio::test]
    async fn only_admins_control_the_tunnel() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let ok = working_script(dir.path());
        let _env = env_for(Some(&ok));
        let (_data, server) = tunnel_server().await;

        let anon = reqwest::Client::new();
        assert_eq!(
            anon.get(format!("{}/api/v1/system/tunnel", server.base))
                .send()
                .await
                .unwrap()
                .status(),
            401
        );
        assert_eq!(post_tunnel(&anon, &server, "start").await.status(), 401);
        assert_eq!(post_tunnel(&anon, &server, "stop").await.status(), 401);

        let made = server
            .client
            .post(format!("{}/api/v1/users", server.base))
            .json(&serde_json::json!({ "username": "bob", "password": "password123", "role": "member" }))
            .send()
            .await
            .unwrap();
        assert_eq!(made.status(), 201);
        let bob = reqwest::Client::builder()
            .cookie_store(true)
            .build()
            .unwrap();
        let login = bob
            .post(format!("{}/api/v1/login", server.base))
            .json(&serde_json::json!({ "username": "bob", "password": "password123" }))
            .send()
            .await
            .unwrap();
        assert_eq!(login.status(), 200);

        // A member can read the state but not change it.
        let seen: serde_json::Value = bob
            .get(format!("{}/api/v1/system/tunnel", server.base))
            .send()
            .await
            .unwrap()
            .json()
            .await
            .unwrap();
        assert_eq!(seen["state"], "off");
        assert_eq!(seen["cloudflared_installed"], true);
        assert_eq!(post_tunnel(&bob, &server, "start").await.status(), 403);
        assert_eq!(post_tunnel(&bob, &server, "stop").await.status(), 403);
        assert!(
            !dir.path().join("starts").exists(),
            "a member must not start cloudflared"
        );
        assert_eq!(
            get_json(&server, "/api/v1/system/tunnel").await["state"],
            "off"
        );
    }

    #[tokio::test]
    async fn start_reports_the_link_is_idempotent_and_stop_kills_the_process() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let ok = working_script(dir.path());
        let _env = env_for(Some(&ok));
        let (_data, server) = tunnel_server().await;

        let off = get_json(&server, "/api/v1/system/tunnel").await;
        assert_eq!(
            off,
            serde_json::json!({ "state": "off", "url": null, "error": null, "cloudflared_installed": true })
        );

        // Returns at once, before the link is known.
        let started = tunnel_json(&server, "start").await;
        assert_eq!(started["state"], "starting", "{started}");
        assert!(
            started["url"].is_null() && started["error"].is_null(),
            "{started}"
        );
        let on = wait_for_state(&server, "on").await;
        assert_eq!(on["url"], TUNNEL_URL);
        assert!(on["error"].is_null());

        // Pointed at this server's port, without the self-updater.
        let args = std::fs::read_to_string(dir.path().join("args")).unwrap();
        assert_eq!(
            args.trim(),
            "tunnel --no-autoupdate --url http://127.0.0.1:18787"
        );

        // Starting again changes nothing and launches nothing.
        let again = tunnel_json(&server, "start").await;
        assert_eq!(again["state"], "on");
        assert_eq!(again["url"], TUNNEL_URL);
        assert_eq!(
            std::fs::read_to_string(dir.path().join("starts"))
                .unwrap()
                .lines()
                .count(),
            1
        );

        // The connect info carries the link.
        let connect = get_json(&server, "/api/v1/system/connect").await;
        assert_eq!(connect["public_url"], TUNNEL_URL);
        assert_eq!(connect["tunnel"], on);
        assert_eq!(connect["cloudflared"]["installed"], true);
        let urls = connect["urls"].as_array().unwrap();
        let public: Vec<_> = urls.iter().filter(|u| u["kind"] == "public").collect();
        assert_eq!(public.len(), 1, "{urls:?}");
        assert_eq!(public[0]["url"], TUNNEL_URL);
        assert_eq!(
            connect["remote_warnings"],
            serde_json::json!([]),
            "{connect}"
        );

        // A configured public address still wins.
        std::env::set_var("POCKET_NAS_PUBLIC_URL", "https://nas.example.com/");
        let connect = get_json(&server, "/api/v1/system/connect").await;
        assert_eq!(connect["public_url"], "https://nas.example.com");
        assert_eq!(connect["tunnel"]["url"], TUNNEL_URL);
        std::env::remove_var("POCKET_NAS_PUBLIC_URL");

        // Stop kills the child and reports off.
        let pid = read_pid(dir.path());
        assert!(pid_alive(&pid));
        let stopped = tunnel_json(&server, "stop").await;
        assert_eq!(stopped["state"], "off");
        assert!(stopped["url"].is_null() && stopped["error"].is_null());
        assert!(
            !pid_alive(&pid),
            "cloudflared must be dead once stop returns"
        );
        let connect = get_json(&server, "/api/v1/system/connect").await;
        assert!(connect["public_url"].is_null(), "{connect}");
        assert_eq!(connect["tunnel"]["state"], "off");
        assert!(!connect["urls"]
            .as_array()
            .unwrap()
            .iter()
            .any(|u| u["kind"] == "public"));

        // Stopping again is harmless, and the tunnel can be started again.
        assert_eq!(tunnel_json(&server, "stop").await["state"], "off");
        assert_eq!(tunnel_json(&server, "start").await["state"], "starting");
        assert_eq!(wait_for_state(&server, "on").await["url"], TUNNEL_URL);
        assert_eq!(tunnel_json(&server, "stop").await["state"], "off");

        // Start and stop are in the activity log.
        let activity = get_json(&server, "/api/v1/activity").await.to_string();
        assert!(
            activity.contains("tunnel_start") && activity.contains("tunnel_stop"),
            "{activity}"
        );
    }

    #[tokio::test]
    async fn missing_cloudflared_is_a_clear_error() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let _env = env_for(Some(&dir.path().join("no-such-cloudflared")));
        let (_data, server) = tunnel_server().await;

        let off = get_json(&server, "/api/v1/system/tunnel").await;
        assert_eq!(off["cloudflared_installed"], false);
        let started = tunnel_json(&server, "start").await;
        assert_eq!(started["state"], "error");
        assert_eq!(started["error"], "cloudflared is not installed");
        assert!(started["url"].is_null());
        assert_eq!(started["cloudflared_installed"], false);
        assert_eq!(
            get_json(&server, "/api/v1/system/tunnel").await["state"],
            "error"
        );
        let connect = get_json(&server, "/api/v1/system/connect").await;
        assert_eq!(connect["cloudflared"]["installed"], false);
        assert_eq!(connect["tunnel"]["state"], "error");
        assert!(connect["public_url"].is_null());

        // Stop clears the error.
        let stopped = tunnel_json(&server, "stop").await;
        assert_eq!(stopped["state"], "off");
        assert!(stopped["error"].is_null());
    }

    #[tokio::test]
    async fn no_link_in_time_is_an_error_and_leaves_no_process() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let silent = script(
            dir.path(),
            "cloudflared-silent",
            &format!("echo $$ > '{}/pid'\nexec sleep 300", dir.path().display()),
        );
        let env = env_for(Some(&silent));
        env.set("POCKET_NAS_TUNNEL_TIMEOUT_MS", Some("600"));
        let (_data, server) = tunnel_server().await;

        assert_eq!(tunnel_json(&server, "start").await["state"], "starting");
        let failed = wait_for_state(&server, "error").await;
        assert!(failed["url"].is_null());
        assert!(
            failed["error"]
                .as_str()
                .unwrap()
                .contains("did not report a public address"),
            "{failed}"
        );
        wait_until_gone(&read_pid(dir.path())).await;
        // Not running any more, so the public link is gone and a retry is allowed.
        assert!(get_json(&server, "/api/v1/system/connect").await["public_url"].is_null());
        assert_eq!(tunnel_json(&server, "start").await["state"], "starting");
        assert_eq!(tunnel_json(&server, "stop").await["state"], "off");
    }

    #[tokio::test]
    async fn exiting_early_reports_the_last_stderr_line() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let failing = script(
            dir.path(),
            "cloudflared-fail",
            "echo 'starting up' >&2\necho 'ERR failed to reach the edge' >&2\nexit 1",
        );
        let _env = env_for(Some(&failing));
        let (_data, server) = tunnel_server().await;

        assert_eq!(tunnel_json(&server, "start").await["state"], "starting");
        let failed = wait_for_state(&server, "error").await;
        assert!(failed["url"].is_null());
        let message = failed["error"].as_str().unwrap();
        assert!(
            message.contains("exited") && message.contains("ERR failed to reach the edge"),
            "{message}"
        );
        assert_eq!(tunnel_json(&server, "stop").await["state"], "off");
    }

    #[tokio::test]
    async fn a_tunnel_that_dies_later_becomes_an_error() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let dying = script(
            dir.path(),
            "cloudflared-dying",
            &format!("echo 'INF |  {TUNNEL_URL}  |' >&2\nsleep 1\necho 'ERR connection lost' >&2\nexit 1"),
        );
        let _env = env_for(Some(&dying));
        let (_data, server) = tunnel_server().await;

        assert_eq!(tunnel_json(&server, "start").await["state"], "starting");
        assert_eq!(wait_for_state(&server, "on").await["url"], TUNNEL_URL);
        let failed = wait_for_state(&server, "error").await;
        assert!(failed["url"].is_null(), "{failed}");
        assert!(
            failed["error"]
                .as_str()
                .unwrap()
                .contains("connection lost"),
            "{failed}"
        );
        assert!(get_json(&server, "/api/v1/system/connect").await["public_url"].is_null());
    }

    #[tokio::test]
    async fn loopback_peers_are_trusted_as_the_proxy_only_while_the_tunnel_is_on() {
        let _lock = REMOTE_ACCESS_ENV_LOCK.lock().await;
        let dir = tempfile::tempdir().unwrap();
        let ok = working_script(dir.path());
        let _env = env_for(Some(&ok));
        let (_data, server) = tunnel_server().await;
        let spoof = [
            ("cf-connecting-ip", "198.51.100.23"),
            ("x-forwarded-for", "192.0.2.1, 198.51.100.24"),
            ("x-forwarded-proto", "https"),
        ];

        // Tunnel off: the headers mean nothing, even from a loopback peer.
        let login = login_from(&server, &spoof).await;
        assert_eq!(login.status(), 200);
        assert!(!set_cookie_headers(&login)
            .iter()
            .any(|c| c.contains("Secure")));
        let probe = reqwest::Client::builder()
            .cookie_store(true)
            .build()
            .unwrap();
        let signed_in = probe
            .post(format!("{}/api/v1/login", server.base))
            .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
            .send()
            .await
            .unwrap();
        assert_eq!(signed_in.status(), 200);
        assert!(sessions_of(&server, &probe)
            .await
            .iter()
            .all(|s| s["ip"] == "127.0.0.1"));

        // Tunnel on: cloudflared (loopback) is trusted for the real address and https.
        assert_eq!(tunnel_json(&server, "start").await["state"], "starting");
        wait_for_state(&server, "on").await;
        let via_tunnel = reqwest::Client::builder()
            .cookie_store(true)
            .build()
            .unwrap();
        let login = via_tunnel
            .post(format!("{}/api/v1/login", server.base))
            .header("cf-connecting-ip", "198.51.100.23")
            .header("x-forwarded-proto", "https")
            .json(&serde_json::json!({ "username": "ada", "password": "correct horse" }))
            .send()
            .await
            .unwrap();
        assert_eq!(login.status(), 200);
        assert!(set_cookie_headers(&login)
            .iter()
            .any(|c| c.starts_with("pocket_nas_session=") && c.contains("Secure")));
        let mine = sessions_of(&server, &via_tunnel).await;
        assert!(mine.iter().any(|s| s["ip"] == "198.51.100.23"), "{mine:?}");

        // No CF-Connecting-IP: the last X-Forwarded-For entry; plain http stays non-Secure.
        let login = login_from(
            &server,
            &[
                ("x-forwarded-for", "192.0.2.1, 198.51.100.24"),
                ("x-forwarded-proto", "http"),
            ],
        )
        .await;
        assert!(!set_cookie_headers(&login)
            .iter()
            .any(|c| c.contains("Secure")));
        let logout = reqwest::Client::new()
            .post(format!("{}/api/v1/logout", server.base))
            .header("x-forwarded-proto", "https")
            .send()
            .await
            .unwrap();
        assert!(set_cookie_headers(&logout)
            .iter()
            .any(|c| c.starts_with("pocket_nas_session=;") && c.contains("Secure")));

        // Lockout counts the real client address, not cloudflared's: one visitor filling its
        // address budget never locks out another visitor behind the same tunnel.
        let guess = |ip: &'static str, name: String| {
            let url = format!("{}/api/v1/login", server.base);
            async move {
                reqwest::Client::new()
                    .post(url)
                    .header("cf-connecting-ip", ip)
                    .json(&serde_json::json!({ "username": name, "password": "wrong password" }))
                    .send()
                    .await
                    .unwrap()
                    .status()
                    .as_u16()
            }
        };
        for i in 0..20 {
            assert_eq!(guess("198.51.100.50", format!("guest{i}")).await, 401);
        }
        assert_eq!(guess("198.51.100.50", "one-more".into()).await, 429);
        assert_eq!(guess("198.51.100.51", "someone-else".into()).await, 401);

        // Stopped again: untrusted.
        assert_eq!(tunnel_json(&server, "stop").await["state"], "off");
        let login = login_from(&server, &spoof).await;
        assert!(!set_cookie_headers(&login)
            .iter()
            .any(|c| c.contains("Secure")));
    }
}

// --- Image thumbnails ---

fn write_photo(path: &Path, width: u32, height: u32) -> u64 {
    let img = image::RgbImage::from_fn(width, height, |x, y| {
        image::Rgb([
            (x * 255 / width) as u8,
            (y * 255 / height) as u8,
            ((x ^ y) & 0xff) as u8,
        ])
    });
    img.save(path).unwrap();
    std::fs::metadata(path).unwrap().len()
}

async fn get_thumb(server: &Running, query: &[(&str, &str)]) -> reqwest::Response {
    server
        .client
        .get(format!("{}/api/v1/shares/1/thumb", server.base))
        .query(query)
        .send()
        .await
        .unwrap()
}

#[tokio::test]
async fn thumb_requires_login() {
    let (dir, server) = fresh_server().await;
    write_photo(&share_dir(&dir).join("a.jpg"), 64, 64);
    let anon = reqwest::Client::new()
        .get(format!("{}/api/v1/shares/1/thumb", server.base))
        .query(&[("path", "a.jpg")])
        .send()
        .await
        .unwrap();
    assert_eq!(anon.status(), 401);
}

#[tokio::test]
async fn thumb_is_a_small_cached_square_with_validators() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    let original = write_photo(&share.join("IMG_1.jpg"), 1600, 1200);

    let response = get_thumb(&server, &[("path", "IMG_1.jpg")]).await;
    assert_eq!(response.status(), 200);
    assert_eq!(header(&response, "content-type"), "image/jpeg");
    assert_eq!(header(&response, "cache-control"), "private, max-age=3600");
    assert!(!header(&response, "last-modified").is_empty());
    let etag = header(&response, "etag");
    assert!(etag.starts_with('"') && etag.ends_with('"'), "{etag}");
    let first = response.bytes().await.unwrap();
    let decoded = image::load_from_memory(&first).unwrap();
    assert_eq!((decoded.width(), decoded.height()), (256, 256));
    assert!(
        (first.len() as u64) * 5 < original,
        "thumb {} vs original {original}",
        first.len()
    );

    // The second request is a cache hit with identical bytes and validators.
    let again = get_thumb(&server, &[("path", "IMG_1.jpg")]).await;
    assert_eq!(header(&again, "etag"), etag);
    assert_eq!(again.bytes().await.unwrap(), first);
    let cached: Vec<_> = std::fs::read_dir(dir.path().join("data/thumbs/1"))
        .unwrap()
        .collect();
    assert_eq!(cached.len(), 1);

    // Other allowed sizes are separate thumbnails with their own ETag.
    let small = get_thumb(
        &server,
        &[("path", "IMG_1.jpg"), ("size", "128"), ("v", "123")],
    )
    .await;
    assert_eq!(small.status(), 200);
    assert_ne!(header(&small, "etag"), etag);
    let decoded = image::load_from_memory(&small.bytes().await.unwrap()).unwrap();
    assert_eq!((decoded.width(), decoded.height()), (128, 128));
}

#[tokio::test]
async fn thumb_answers_304_for_a_matching_etag_or_date() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    write_photo(&share.join("a.jpg"), 300, 200);
    let url = format!("{}/api/v1/shares/1/thumb", server.base);

    let first = get_thumb(&server, &[("path", "a.jpg")]).await;
    let etag = header(&first, "etag");
    let last_modified = header(&first, "last-modified");

    let by_etag = server
        .client
        .get(&url)
        .query(&[("path", "a.jpg")])
        .header("if-none-match", &etag)
        .send()
        .await
        .unwrap();
    assert_eq!(by_etag.status(), 304);
    assert_eq!(header(&by_etag, "etag"), etag);
    assert_eq!(header(&by_etag, "cache-control"), "private, max-age=3600");
    assert!(by_etag.bytes().await.unwrap().is_empty());

    let by_date = server
        .client
        .get(&url)
        .query(&[("path", "a.jpg")])
        .header("if-modified-since", &last_modified)
        .send()
        .await
        .unwrap();
    assert_eq!(by_date.status(), 304);

    let stale = server
        .client
        .get(&url)
        .query(&[("path", "a.jpg")])
        .header("if-none-match", "\"something-else\"")
        .send()
        .await
        .unwrap();
    assert_eq!(stale.status(), 200);

    // The file changes: the old validator no longer matches and the new thumbnail differs.
    write_photo(&share.join("a.jpg"), 320, 240);
    let changed = server
        .client
        .get(&url)
        .query(&[("path", "a.jpg")])
        .header("if-none-match", &etag)
        .send()
        .await
        .unwrap();
    assert_eq!(changed.status(), 200);
    assert_ne!(header(&changed, "etag"), etag);

    // Conditional requests still need a login and a valid path.
    let anon = reqwest::Client::new()
        .get(&url)
        .query(&[("path", "a.jpg")])
        .header("if-none-match", &etag)
        .send()
        .await
        .unwrap();
    assert_eq!(anon.status(), 401);
    let missing = server
        .client
        .get(&url)
        .query(&[("path", "gone.jpg")])
        .header("if-none-match", "*")
        .send()
        .await
        .unwrap();
    assert_eq!(missing.status(), 404);
}

#[tokio::test]
async fn thumb_rejects_bad_sizes() {
    let (dir, server) = fresh_server().await;
    write_photo(&share_dir(&dir).join("a.jpg"), 64, 64);
    for size in ["0", "64", "100", "1024", "-1", "big", "", "256.0"] {
        let response = get_thumb(&server, &[("path", "a.jpg"), ("size", size)]).await;
        assert_eq!(response.status(), 400, "size {size:?}");
    }
    for size in ["128", "256", "512"] {
        let response = get_thumb(&server, &[("path", "a.jpg"), ("size", size)]).await;
        assert_eq!(response.status(), 200, "size {size}");
    }
}

#[tokio::test]
async fn thumb_enforces_the_path_jail() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    write_photo(&dir.path().join("outside.jpg"), 64, 64);
    write_photo(&share.join("ok.jpg"), 64, 64);
    std::fs::create_dir(share.join("folder")).unwrap();

    // Prime the cache, then try to reach the cache file by its path instead of by key.
    let primed = get_thumb(&server, &[("path", "ok.jpg")]).await;
    assert_eq!(primed.status(), 200);
    let cache_file = std::fs::read_dir(dir.path().join("data/thumbs/1"))
        .unwrap()
        .next()
        .unwrap()
        .unwrap()
        .file_name()
        .to_string_lossy()
        .into_owned();
    let via_cache = format!("../data/thumbs/1/{cache_file}");

    for path in [
        "../outside.jpg",
        "folder/../../outside.jpg",
        "..\\outside.jpg",
        ".hearth-trash/anything.jpg",
        via_cache.as_str(),
    ] {
        let response = get_thumb(&server, &[("path", path)]).await;
        assert_eq!(response.status(), 400, "{path}");
    }
    // The same escape, percent-encoded on the wire.
    let encoded = server
        .client
        .get(format!(
            "{}/api/v1/shares/1/thumb?path=%2e%2e%2foutside.jpg",
            server.base
        ))
        .send()
        .await
        .unwrap();
    assert_eq!(encoded.status(), 400, "encoded ..");
    let absolute = dir.path().join("outside.jpg");
    let response = get_thumb(&server, &[("path", absolute.to_str().unwrap())]).await;
    assert_eq!(response.status(), 400, "absolute path");
    for path in ["", "folder"] {
        let response = get_thumb(&server, &[("path", path)]).await;
        assert_eq!(response.status(), 400, "{path:?}");
    }
    assert_eq!(
        get_thumb(&server, &[("path", "nope.jpg")]).await.status(),
        404
    );
    assert_eq!(get_thumb(&server, &[]).await.status(), 400);
    let unknown_share = server
        .client
        .get(format!("{}/api/v1/shares/99/thumb", server.base))
        .query(&[("path", "ok.jpg")])
        .send()
        .await
        .unwrap();
    assert_eq!(unknown_share.status(), 404);
}

#[cfg(unix)]
#[tokio::test]
async fn thumb_does_not_follow_a_symlink_out_of_the_share() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    write_photo(&dir.path().join("secret.jpg"), 64, 64);
    std::os::unix::fs::symlink(dir.path().join("secret.jpg"), share.join("link.jpg")).unwrap();
    std::os::unix::fs::symlink(dir.path(), share.join("up")).unwrap();
    assert_eq!(
        get_thumb(&server, &[("path", "link.jpg")]).await.status(),
        400
    );
    assert_eq!(
        get_thumb(&server, &[("path", "up/secret.jpg")])
            .await
            .status(),
        400
    );
    // A link that stays inside the share is fine.
    write_photo(&share.join("real.jpg"), 64, 64);
    std::os::unix::fs::symlink(share.join("real.jpg"), share.join("inside.jpg")).unwrap();
    assert_eq!(
        get_thumb(&server, &[("path", "inside.jpg")]).await.status(),
        200
    );
}

#[tokio::test]
async fn thumb_of_other_types_is_a_client_error_never_a_500() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    std::fs::write(share.join("photo.heic"), b"\0\0\0\x18ftypheic").unwrap();
    std::fs::write(share.join("vector.svg"), b"<svg/>").unwrap();
    std::fs::write(share.join("raw.cr2"), b"II*\0").unwrap();
    std::fs::write(share.join("notes.txt"), b"hello").unwrap();
    std::fs::write(share.join("noext"), b"hello").unwrap();
    std::fs::write(share.join("fake.jpg"), b"this is not a picture").unwrap();
    std::fs::write(share.join("empty.png"), b"").unwrap();
    let good = share.join("good.jpg");
    write_photo(&good, 200, 200);
    let bytes = std::fs::read(&good).unwrap();
    std::fs::write(share.join("cut.jpg"), &bytes[..bytes.len() / 2]).unwrap();

    for name in [
        "photo.heic",
        "vector.svg",
        "raw.cr2",
        "notes.txt",
        "noext",
        "fake.jpg",
    ] {
        let response = get_thumb(&server, &[("path", name)]).await;
        assert_eq!(response.status(), 415, "{name}");
    }
    // Empty files are a client error. A truncated JPEG may still decode as far as it goes.
    let empty = get_thumb(&server, &[("path", "empty.png")])
        .await
        .status()
        .as_u16();
    assert!(empty == 422 || empty == 415, "empty.png: {empty}");
    let cut = get_thumb(&server, &[("path", "cut.jpg")])
        .await
        .status()
        .as_u16();
    assert!(cut == 200 || cut == 422, "cut.jpg: {cut}");
}

#[tokio::test]
async fn thumb_refuses_oversized_files_and_decompression_bombs() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);

    // A sparse file larger than the source size limit is never read.
    let huge = std::fs::File::create(share.join("huge.jpg")).unwrap();
    huge.set_len(65 * 1024 * 1024).unwrap();
    assert_eq!(
        get_thumb(&server, &[("path", "huge.jpg")]).await.status(),
        413
    );

    // A tiny PNG whose header claims 30000x30000 pixels is refused before any pixel memory is allocated.
    let mut png = Vec::new();
    png.extend_from_slice(b"\x89PNG\r\n\x1a\n");
    let mut chunk = b"IHDR".to_vec();
    chunk.extend_from_slice(&30_000u32.to_be_bytes());
    chunk.extend_from_slice(&30_000u32.to_be_bytes());
    chunk.extend_from_slice(&[8, 2, 0, 0, 0]);
    png.extend_from_slice(&13u32.to_be_bytes());
    png.extend_from_slice(&chunk);
    let mut crc = 0xFFFF_FFFFu32;
    for byte in &chunk {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = if crc & 1 == 1 {
                (crc >> 1) ^ 0xEDB8_8320
            } else {
                crc >> 1
            };
        }
    }
    png.extend_from_slice(&(!crc).to_be_bytes());
    std::fs::write(share.join("bomb.png"), png).unwrap();
    assert_eq!(
        get_thumb(&server, &[("path", "bomb.png")]).await.status(),
        413
    );
}

#[tokio::test]
async fn thumb_keeps_transparency_and_removing_the_share_drops_its_cache() {
    let (dir, server) = fresh_server().await;
    let share = share_dir(&dir);
    image::RgbaImage::from_fn(50, 50, |x, _| {
        image::Rgba([0, 128, 255, if x < 25 { 0 } else { 255 }])
    })
    .save(share.join("logo.png"))
    .unwrap();
    let response = get_thumb(&server, &[("path", "logo.png")]).await;
    assert_eq!(response.status(), 200);
    assert_eq!(header(&response, "content-type"), "image/webp");
    let decoded = image::load_from_memory(&response.bytes().await.unwrap())
        .unwrap()
        .to_rgba8();
    assert_eq!(decoded.get_pixel(1, 1).0[3], 0);

    let cache = dir.path().join("data/thumbs/1");
    assert!(cache.is_dir());
    let removed = server
        .client
        .delete(format!("{}/api/v1/shares/1", server.base))
        .send()
        .await
        .unwrap();
    assert_eq!(removed.status(), 204);
    assert!(
        !cache.exists(),
        "the share's thumbnails are removed with it"
    );
}
