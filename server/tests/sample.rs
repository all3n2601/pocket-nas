//! The opt-in sample files: admin only, idempotent, confined to the data folder.

use std::path::Path;

use pocket_nas_server::build_app;
use serde_json::{json, Value};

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

fn new_client() -> reqwest::Client {
    reqwest::Client::builder()
        .cookie_store(true)
        .build()
        .unwrap()
}

/// A server whose owner has finished setup with one ordinary share.
async fn owner_server() -> (tempfile::TempDir, Running) {
    let dir = tempfile::tempdir().unwrap();
    let share = dir.path().join("media");
    std::fs::create_dir(&share).unwrap();
    let server = start(&dir.path().join("data")).await;
    let response = server
        .client
        .post(format!("{}/api/v1/setup", server.base))
        .json(&json!({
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

async fn call(server: &Running, method: reqwest::Method, path: &str) -> reqwest::Response {
    server
        .client
        .request(method, format!("{}{}", server.base, path))
        .send()
        .await
        .unwrap()
}

async fn json_of(response: reqwest::Response) -> Value {
    response.json().await.unwrap()
}

async fn shares(server: &Running) -> Vec<Value> {
    json_of(call(server, reqwest::Method::GET, "/api/v1/shares").await)
        .await
        .as_array()
        .unwrap()
        .clone()
}

async fn member_client(server: &Running) -> reqwest::Client {
    let created = server
        .client
        .post(format!("{}/api/v1/users", server.base))
        .json(&json!({ "username": "bob", "password": "password123", "role": "member" }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 201);
    let client = new_client();
    let login = client
        .post(format!("{}/api/v1/login", server.base))
        .json(&json!({ "username": "bob", "password": "password123" }))
        .send()
        .await
        .unwrap();
    assert_eq!(login.status(), 200);
    client
}

#[tokio::test]
async fn adding_sample_files_creates_a_writable_indexed_share_inside_the_data_folder() {
    let (dir, server) = owner_server().await;
    let status = json_of(call(&server, reqwest::Method::GET, "/api/v1/sample").await).await;
    assert_eq!(
        status,
        json!({ "installed": false, "share_id": null, "can_manage": true })
    );
    assert!(
        !dir.path().join("data/sample-files").exists(),
        "nothing exists until the click"
    );

    let response = call(&server, reqwest::Method::POST, "/api/v1/sample").await;
    assert_eq!(response.status(), 201);
    let body = json_of(response).await;
    assert_eq!(body["already_installed"], false);
    assert!(body["created_files"].as_u64().unwrap() > 30);
    assert_eq!(body["share"]["name"], "Sample files");
    assert_eq!(body["share"]["writable"], true);
    assert_eq!(body["share"]["online"], true);

    let data = std::fs::canonicalize(dir.path().join("data")).unwrap();
    let sample = data.join("sample-files");
    assert_eq!(Path::new(body["share"]["path"].as_str().unwrap()), sample);
    assert!(sample.join("Welcome to Pocket NAS.md").is_file());
    assert!(sample.join(".DS_Store").is_file());
    assert!(sample.join("Projects/Empty folder").is_dir());
    // Nothing was written outside the sample folder, and the other share is untouched.
    let media: Vec<_> = std::fs::read_dir(dir.path().join("media"))
        .unwrap()
        .collect();
    assert!(media.is_empty());

    assert_eq!(shares(&server).await.len(), 2);
    let share_id = body["share"]["id"].as_i64().unwrap();
    let status = json_of(call(&server, reqwest::Method::GET, "/api/v1/sample").await).await;
    assert_eq!(status["installed"], true);
    assert_eq!(status["share_id"], share_id);

    // Search works straight away, with no waiting for the next scan.
    let found = json_of(call(&server, reqwest::Method::GET, "/api/v1/search?q=lemon").await).await;
    let names: Vec<&str> = found["results"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["name"].as_str().unwrap())
        .collect();
    assert!(names.contains(&"Lemon pasta.md"), "{names:?}");
    let recent = json_of(
        call(
            &server,
            reqwest::Method::GET,
            "/api/v1/search?share_id=2&limit=3",
        )
        .await,
    )
    .await;
    assert_eq!(recent["results"].as_array().unwrap().len(), 3);

    // Tidy up has something to show: junk, and the exact duplicates.
    let junk =
        json_of(call(&server, reqwest::Method::GET, "/api/v1/housekeeping/junk").await).await;
    let ids: Vec<&str> = junk["groups"]
        .as_array()
        .unwrap()
        .iter()
        .map(|g| g["id"].as_str().unwrap())
        .collect();
    assert!(
        ids.contains(&"os-junk") && ids.contains(&"empty-files") && ids.contains(&"empty-folders"),
        "{ids:?}"
    );
}

#[tokio::test]
async fn adding_sample_files_twice_changes_nothing() {
    let (dir, server) = owner_server().await;
    call(&server, reqwest::Method::POST, "/api/v1/sample").await;
    let sample = dir.path().join("data/sample-files");
    std::fs::write(sample.join("Documents/Meeting notes.md"), "mine").unwrap();
    std::fs::remove_file(sample.join(".DS_Store")).unwrap();

    let again = call(&server, reqwest::Method::POST, "/api/v1/sample").await;
    assert_eq!(again.status(), 200);
    let body = json_of(again).await;
    assert_eq!(body["already_installed"], true);
    assert_eq!(body["created_files"], 0);
    assert_eq!(shares(&server).await.len(), 2);
    assert_eq!(
        std::fs::read_to_string(sample.join("Documents/Meeting notes.md")).unwrap(),
        "mine"
    );
    assert!(
        !sample.join(".DS_Store").exists(),
        "a file the owner cleaned up is not brought back"
    );
}

#[tokio::test]
async fn only_an_admin_can_add_or_remove_sample_files() {
    let (dir, server) = owner_server().await;
    let member = member_client(&server).await;
    let url = format!("{}/api/v1/sample", server.base);

    for method in [reqwest::Method::POST, reqwest::Method::DELETE] {
        let denied = member.request(method, &url).send().await.unwrap();
        assert_eq!(denied.status(), 403);
    }
    let status = json_of(member.get(&url).send().await.unwrap()).await;
    assert_eq!(status["can_manage"], false);

    let anonymous = new_client();
    for method in [
        reqwest::Method::GET,
        reqwest::Method::POST,
        reqwest::Method::DELETE,
    ] {
        assert_eq!(
            anonymous
                .request(method, &url)
                .send()
                .await
                .unwrap()
                .status(),
            401
        );
    }
    assert!(!dir.path().join("data/sample-files").exists());
    assert_eq!(shares(&server).await.len(), 1);
}

#[tokio::test]
async fn removing_sample_files_takes_the_share_and_only_generated_files_away() {
    let (dir, server) = owner_server().await;
    call(&server, reqwest::Method::POST, "/api/v1/sample").await;
    let sample = dir.path().join("data/sample-files");
    std::fs::write(sample.join("Documents/diary.txt"), "private").unwrap();

    let response = call(&server, reqwest::Method::DELETE, "/api/v1/sample").await;
    assert_eq!(response.status(), 200);
    let body = json_of(response).await;
    assert_eq!(body["share_removed"], true);
    assert_eq!(body["folder_removed"], false);
    assert!(body["removed_files"].as_u64().unwrap() > 30);
    assert_eq!(body["kept_files"], json!([]));
    assert_eq!(
        std::fs::read_to_string(sample.join("Documents/diary.txt")).unwrap(),
        "private"
    );
    assert!(!sample.join("Welcome to Pocket NAS.md").exists());
    assert_eq!(shares(&server).await.len(), 1);
    let status = json_of(call(&server, reqwest::Method::GET, "/api/v1/sample").await).await;
    assert_eq!(status["installed"], false);

    // Nothing left to remove.
    std::fs::remove_file(sample.join("Documents/diary.txt")).unwrap();
    let tidy = call(&server, reqwest::Method::DELETE, "/api/v1/sample").await;
    assert_eq!(tidy.status(), 200);
    assert_eq!(json_of(tidy).await["folder_removed"], true);
    assert!(!sample.exists());
    let gone = call(&server, reqwest::Method::DELETE, "/api/v1/sample").await;
    assert_eq!(gone.status(), 404);
}

#[cfg(unix)]
#[tokio::test]
async fn removing_refuses_a_sample_folder_that_points_somewhere_else() {
    let (dir, server) = owner_server().await;
    let foreign = dir.path().join("foreign");
    std::fs::create_dir(&foreign).unwrap();
    std::fs::write(foreign.join("Welcome to Pocket NAS.md"), "not ours").unwrap();
    std::os::unix::fs::symlink(&foreign, dir.path().join("data/sample-files")).unwrap();

    for method in [reqwest::Method::DELETE, reqwest::Method::POST] {
        let response = call(&server, method, "/api/v1/sample").await;
        assert_eq!(response.status(), 409);
    }
    assert_eq!(
        std::fs::read_to_string(foreign.join("Welcome to Pocket NAS.md")).unwrap(),
        "not ours"
    );
    assert_eq!(shares(&server).await.len(), 1);
}

#[tokio::test]
async fn setup_can_start_from_the_sample_folder_alone() {
    let dir = tempfile::tempdir().unwrap();
    let server = start(&dir.path().join("data")).await;
    let response = server
        .client
        .post(format!("{}/api/v1/setup", server.base))
        .json(&json!({
            "username": "ada",
            "password": "correct horse",
            "shares": [],
            "backup": { "share_path": "", "folder": "Camera" },
            "sample_files": true
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 201);
    let list = shares(&server).await;
    assert_eq!(list.len(), 1);
    assert_eq!(list[0]["name"], "Sample files");
    assert_eq!(list[0]["writable"], true);
    assert!(dir
        .path()
        .join("data/sample-files/Welcome to Pocket NAS.md")
        .is_file());
    let status = json_of(call(&server, reqwest::Method::GET, "/api/v1/sample").await).await;
    assert_eq!(status["installed"], true);
    // Search sees it at once: nobody has to click Rescan or wait for the next scan.
    let found =
        json_of(call(&server, reqwest::Method::GET, "/api/v1/search?q=welcome").await).await;
    assert!(!found["results"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn setup_without_the_flag_creates_no_sample_folder_and_still_needs_a_share() {
    let dir = tempfile::tempdir().unwrap();
    let server = start(&dir.path().join("data")).await;
    let response = server
        .client
        .post(format!("{}/api/v1/setup", server.base))
        .json(&json!({
            "username": "ada",
            "password": "correct horse",
            "shares": [],
            "backup": { "share_path": "", "folder": "Camera" }
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 400);
    assert!(!dir.path().join("data/sample-files").exists());
}

#[tokio::test]
async fn a_finished_setup_cannot_be_used_to_create_the_sample_folder() {
    let (dir, server) = owner_server().await;
    let response = new_client()
        .post(format!("{}/api/v1/setup", server.base))
        .json(&json!({
            "username": "eve",
            "password": "correct horse",
            "shares": [],
            "backup": { "share_path": "", "folder": "Camera" },
            "sample_files": true
        }))
        .send()
        .await
        .unwrap();
    assert_eq!(response.status(), 403);
    assert!(!dir.path().join("data/sample-files").exists());
}

/// The security audit refuses every path inside the data folder, because the account database
/// lives there. The sample folder is inside it on purpose, so it must stay readable and
/// writable through its share, while the rest of the data folder stays out of reach.
#[tokio::test]
async fn sample_files_are_usable_through_their_share_but_the_data_folder_is_not() {
    let (dir, server) = owner_server().await;
    let installed = json_of(call(&server, reqwest::Method::POST, "/api/v1/sample").await).await;
    let id = installed["share"]["id"].as_i64().unwrap();

    let listing = call(
        &server,
        reqwest::Method::GET,
        &format!("/api/v1/shares/{id}/files?path="),
    )
    .await;
    assert_eq!(listing.status(), 200);
    let download = call(
        &server,
        reqwest::Method::GET,
        &format!("/api/v1/shares/{id}/download?path=Welcome%20to%20Pocket%20NAS.md"),
    )
    .await;
    assert_eq!(download.status(), 200);
    assert!(!download.bytes().await.unwrap().is_empty());

    // Writing into the sample share works (it is writable) ...
    let mkdir = server
        .client
        .post(format!("{}/api/v1/shares/{id}/mkdir", server.base))
        .json(&json!({ "path": "mine" }))
        .send()
        .await
        .unwrap();
    assert!(mkdir.status().is_success(), "{}", mkdir.status());
    assert!(dir.path().join("data/sample-files/mine").is_dir());

    // ... but the share cannot be used to climb into the rest of the data folder.
    for escape in ["..%2Fhearth.db", "..%2F..%2Fdata%2Fhearth.db"] {
        let response = call(
            &server,
            reqwest::Method::GET,
            &format!("/api/v1/shares/{id}/download?path={escape}"),
        )
        .await;
        assert!(
            response.status().is_client_error(),
            "{escape}: {}",
            response.status()
        );
    }

    // An ordinary share of the data folder itself is still refused.
    let data = dir.path().join("data");
    let created = server
        .client
        .post(format!("{}/api/v1/shares", server.base))
        .json(&json!({ "name": "Data", "path": data, "writable": false }))
        .send()
        .await
        .unwrap();
    assert_eq!(created.status(), 400);
}
