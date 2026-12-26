//! `pocket-nas-server --restore-db` against the real binary: it must respect the data folder's
//! single-server lock and must never behave like a second server launch.

use std::path::Path;
use std::process::Command;

use pocket_nas_server::instance;

fn restore(data: &Path, file: &Path) -> std::process::Output {
    Command::new(env!("CARGO_BIN_EXE_pocket-nas-server"))
        .env("POCKET_NAS_DATA_DIR", data)
        .env("POCKET_NAS_TRAY", "1")
        .env_remove("POCKET_NAS_BIND")
        .arg("--restore-db")
        .arg(file)
        .output()
        .expect("run the server binary")
}

/// A real database file made by the server itself, copied aside once the server is dropped.
async fn make_backup(dir: &Path) -> std::path::PathBuf {
    let source = dir.join("source-data");
    drop(pocket_nas_server::build_app(source.clone()));
    let backup = dir.join("backup.db");
    std::fs::copy(source.join("hearth.db"), &backup).unwrap();
    backup
}

#[tokio::test]
async fn restore_is_refused_with_an_error_while_a_server_holds_the_lock() {
    let dir = tempfile::tempdir().unwrap();
    let backup = make_backup(dir.path()).await;
    let data = dir.path().join("data");
    std::fs::create_dir_all(&data).unwrap();
    let server = instance::acquire(&data).unwrap();
    server.record_port(8787);

    let out = restore(&data, &backup);
    let stderr = String::from_utf8_lossy(&out.stderr);
    assert_eq!(out.status.code(), Some(1), "stderr: {stderr}");
    assert!(
        stderr.contains("is running") && stderr.contains("Nothing was changed"),
        "{stderr}"
    );
    assert!(
        !data.join("hearth.db").exists(),
        "nothing is installed while a server runs"
    );

    drop(server);
    let out = restore(&data, &backup);
    assert_eq!(
        out.status.code(),
        Some(0),
        "stderr: {}",
        String::from_utf8_lossy(&out.stderr)
    );
    assert!(data.join("hearth.db").is_file());
}
