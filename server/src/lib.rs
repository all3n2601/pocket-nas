use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use axum::extract::DefaultBodyLimit;
use axum::routing::{delete, get, patch, post};
use axum::Router;
use rusqlite::Connection;

mod ai;
mod auth;
mod backup;
mod bulk;
mod connect;
mod db;
mod dbbackup;
mod disks;
mod dupes;
mod error;
mod files;
mod hardening;
mod housekeeping;
mod index;
pub mod instance;
mod mcp;
mod media;
mod organize;
mod paths;
mod protect;
mod range;
mod ratelimit;
mod sample;
mod search;
mod sessions;
mod sharing;
mod thumbs;
mod transcode;
mod trash;
pub mod tray;
mod tunnel;
mod uploads;
mod web;

use error::ApiError;

const SMALL_BODY: usize = 2 * 1024 * 1024;
const LARGE_BODY: usize = 512 * 1024 * 1024;

#[derive(Clone)]
pub struct AppState {
    pub data_dir: PathBuf,
    db: Arc<Mutex<Connection>>,
    limiter: Arc<ratelimit::LoginLimiter>,
    trust_proxy: bool,
    restore_lock: Arc<Mutex<()>>,
    dbbackup: Arc<dbbackup::Runtime>,
    zip_slots: Arc<tokio::sync::Semaphore>,
    proxy_warned: Arc<std::sync::atomic::AtomicBool>,
    index: Arc<index::IndexRuntime>,
    dupes: Arc<dupes::DupesRuntime>,
    transcode: Arc<transcode::TranscodeRuntime>,
    tunnel: Arc<tunnel::TunnelRuntime>,
    mcp: Arc<mcp::McpRuntime>,
}

impl AppState {
    pub fn with_conn<T>(
        &self,
        f: impl FnOnce(&mut Connection) -> Result<T, ApiError>,
    ) -> Result<T, ApiError> {
        let mut guard = self.db.lock().map_err(|_| ApiError::internal())?;
        f(&mut guard)
    }

    /// Tells the background indexer that files changed, so it rescans soon.
    pub fn index_touch(&self) {
        self.index.touch();
    }

    /// Whether `X-Forwarded-*` headers on a request from this TCP peer can be believed:
    /// when the operator trusts their proxy (`POCKET_NAS_TRUST_PROXY=1`), or when the
    /// built-in Cloudflare tunnel is on and the peer is loopback (that is `cloudflared`).
    /// A peer elsewhere on the network never gets the tunnel's trust.
    pub(crate) fn proxy_trusted_for(&self, peer: Option<std::net::SocketAddr>) -> bool {
        self.trust_proxy || self.tunnel_peer(peer)
    }

    /// True for a loopback peer while the built-in tunnel is on.
    pub(crate) fn tunnel_peer(&self, peer: Option<std::net::SocketAddr>) -> bool {
        tunnel::is_loopback_peer(peer) && self.tunnel.is_on()
    }
}

/// The app as the real server runs it: also starts the background task that
/// permanently deletes trash older than 30 days. Needs a Tokio runtime.
pub fn build_server_app(data_dir: PathBuf) -> Router {
    let state = new_state_with_ffmpeg(data_dir, transcode::resolve_ffmpeg());
    trash::spawn_retention_task(state.clone());
    index::spawn_index_task(state.clone());
    dbbackup::spawn_auto_backup(state.clone());
    uploads::spawn_sweeper(state.clone());
    transcode::spawn_shutdown_watcher(state.transcode.clone());
    router_for(state)
}

pub fn build_app(data_dir: PathBuf) -> Router {
    new_router_with_ffmpeg(data_dir, transcode::resolve_ffmpeg())
}

/// Like [`build_app`] with an explicit ffmpeg choice, for tests that need conversion
/// unavailable without touching the process environment.
#[doc(hidden)]
pub fn build_app_with_ffmpeg(data_dir: PathBuf, ffmpeg: Option<PathBuf>) -> Router {
    new_router_with_ffmpeg(data_dir, ffmpeg)
}

fn new_router_with_ffmpeg(data_dir: PathBuf, ffmpeg: Option<PathBuf>) -> Router {
    router_for(new_state_with_ffmpeg(data_dir, ffmpeg))
}

fn router_for(state: AppState) -> Router {
    json_router()
        .merge(upload_router())
        // Agent access (MCP): `/mcp` and its admin API. See mcp.rs.
        .merge(mcp::router())
        .fallback(web::fallback)
        .layer(axum::middleware::from_fn_with_state(
            state.clone(),
            index::touch_after_change,
        ))
        .layer(axum::middleware::from_fn(hardening::guard))
        .with_state(state)
}

#[allow(dead_code)]
pub(crate) fn new_state(data_dir: PathBuf) -> AppState {
    new_state_with_ffmpeg(data_dir, transcode::resolve_ffmpeg())
}

fn new_state_with_ffmpeg(data_dir: PathBuf, ffmpeg: Option<PathBuf>) -> AppState {
    // A data folder this server creates is private to its user: it holds the account database,
    // the assistant key file and unfinished uploads. An existing folder is left as the owner set it.
    let fresh = !data_dir.exists();
    std::fs::create_dir_all(data_dir.join("uploads")).unwrap_or_else(|err| {
        panic!("create data directory {}: {err}", data_dir.display());
    });
    #[cfg(unix)]
    if fresh {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(&data_dir, std::fs::Permissions::from_mode(0o700));
    }
    paths::protect_data_dir(&data_dir);
    let db_path = resolve_database_file(&data_dir);
    let conn = db::open_checked(&db_path).unwrap_or_else(|err| {
        panic!("cannot open database {}: {err}", db_path.display());
    });
    AppState {
        data_dir,
        db: Arc::new(Mutex::new(conn)),
        limiter: Arc::new(ratelimit::LoginLimiter::new()),
        restore_lock: Arc::new(Mutex::new(())),
        dbbackup: Arc::new(dbbackup::Runtime::new()),
        zip_slots: Arc::new(tokio::sync::Semaphore::new(bulk::MAX_ZIP_BUILDS)),
        proxy_warned: Arc::new(std::sync::atomic::AtomicBool::new(false)),
        index: Arc::new(index::IndexRuntime::new()),
        dupes: Arc::new(dupes::DupesRuntime::new()),
        transcode: Arc::new(transcode::TranscodeRuntime::new(ffmpeg)),
        tunnel: Arc::new(tunnel::TunnelRuntime::new()),
        mcp: Arc::new(mcp::McpRuntime::new()),
        trust_proxy: ["POCKET_NAS_TRUST_PROXY", "HEARTH_TRUST_PROXY"]
            .into_iter()
            .any(|key| std::env::var(key).map(|v| v == "1").unwrap_or(false)),
    }
}

/// The database file in `data_dir` without touching anything: `hearth.db`, or the older
/// `nas.db` when that is all there is.
pub(crate) fn database_file(data_dir: &Path) -> PathBuf {
    let hearth = data_dir.join("hearth.db");
    let legacy = data_dir.join("nas.db");
    if !hearth.exists() && legacy.exists() {
        legacy
    } else {
        hearth
    }
}

pub use dbbackup::{backup_on_shutdown, restore_cli, restore_database, restore_database_locked};

/// Resolve the on-disk data directory for the real server process.
/// Tests pass an explicit directory to [`build_app`] and must not call this.
fn resolve_database_file(data_dir: &Path) -> PathBuf {
    let hearth = data_dir.join("hearth.db");
    if hearth.exists() {
        return hearth;
    }
    let legacy = data_dir.join("nas.db");
    if legacy.exists() {
        if try_rename_db_files(data_dir, "nas.db", "hearth.db") {
            return hearth;
        }
        return legacy;
    }
    hearth
}

fn try_rename_db_files(data_dir: &Path, from: &str, to: &str) -> bool {
    let from_path = data_dir.join(from);
    let to_path = data_dir.join(to);
    if std::fs::rename(&from_path, &to_path).is_err() {
        return false;
    }
    for suffix in ["-wal", "-shm"] {
        let from_side = data_dir.join(format!("{from}{suffix}"));
        if from_side.exists() {
            let _ = std::fs::rename(&from_side, data_dir.join(format!("{to}{suffix}")));
        }
    }
    true
}

/// The data folder for the real server process. See [`instance::choose_data_dir`] for the rules.
pub fn default_data_dir() -> PathBuf {
    instance::choose_data_dir(&instance::DataDirInputs::detect())
}

fn json_router() -> Router<AppState> {
    Router::new()
        .route("/api/v1/setup/status", get(auth::setup_status))
        .route("/api/v1/setup", post(auth::setup))
        .route("/api/v1/login", post(auth::login))
        .route("/api/v1/logout", post(auth::logout))
        .route("/api/v1/me", get(auth::me))
        .route("/api/v1/sessions", get(sessions::list))
        .route("/api/v1/sessions/{id}", delete(sessions::revoke))
        .route(
            "/api/v1/sessions/revoke-others",
            post(sessions::revoke_others),
        )
        .route("/api/v1/backup/devices", get(sessions::backup_devices))
        .route("/api/v1/trash", get(trash::list).delete(trash::empty))
        .route("/api/v1/trash/{id}", delete(trash::delete_one))
        .route("/api/v1/trash/{id}/restore", post(trash::restore))
        .route("/api/v1/housekeeping/summary", get(housekeeping::summary))
        .route("/api/v1/housekeeping/junk", get(housekeeping::junk))
        .route("/api/v1/housekeeping/space", get(housekeeping::space))
        .route("/api/v1/housekeeping/clean", post(housekeeping::clean))
        .route("/api/v1/housekeeping/duplicates", get(dupes::report))
        .route(
            "/api/v1/housekeeping/duplicates/scan",
            post(dupes::start_scan),
        )
        .route(
            "/api/v1/favorites",
            get(organize::list_favorites)
                .post(organize::add_favorite)
                .delete(organize::remove_favorite),
        )
        .route(
            "/api/v1/tags",
            get(organize::list_tags).post(organize::create_tag),
        )
        .route(
            "/api/v1/tags/{id}",
            patch(organize::patch_tag).delete(organize::delete_tag),
        )
        .route(
            "/api/v1/tags/{id}/items",
            get(organize::list_tag_items)
                .post(organize::tag_item)
                .delete(organize::untag_item),
        )
        .route("/api/v1/organize/folder", get(organize::folder_meta))
        .route("/api/v1/search", get(search::search))
        .route("/api/v1/index/status", get(search::index_status))
        .route("/api/v1/index/rescan", post(search::rescan))
        .route("/api/v1/disks", get(disks::list))
        .route(
            "/api/v1/sample",
            get(sample::status)
                .post(sample::install)
                .delete(sample::remove),
        )
        .route(
            "/api/v1/shares",
            get(files::list_shares).post(files::create_share),
        )
        .route(
            "/api/v1/shares/{id}",
            patch(files::patch_share).delete(files::delete_share),
        )
        .route(
            "/api/v1/shares/{id}/files",
            get(files::list_files).delete(files::delete_files),
        )
        .route("/api/v1/shares/{id}/download", get(files::download))
        .route("/api/v1/shares/{id}/stream", get(transcode::stream))
        .route("/api/v1/shares/{id}/thumb", get(thumbs::get))
        .route(
            "/api/v1/shares/{id}/convert-status",
            get(transcode::convert_status),
        )
        .route(
            "/api/v1/shares/{id}/convert",
            post(transcode::convert_start).delete(transcode::convert_cancel),
        )
        .route("/api/v1/system/capabilities", get(transcode::capabilities))
        .route("/api/v1/system/backup", get(dbbackup::download))
        .route("/api/v1/system/backup/status", get(dbbackup::status))
        .route("/api/v1/system/tunnel", get(tunnel::status))
        .route("/api/v1/system/tunnel/start", post(tunnel::start))
        .route("/api/v1/system/tunnel/stop", post(tunnel::stop))
        .route("/api/v1/shares/{id}/mkdir", post(files::mkdir))
        .route("/api/v1/shares/{id}/rename", post(files::rename))
        .route("/api/v1/shares/{id}/bulk-delete", post(bulk::bulk_delete))
        .route("/api/v1/shares/{id}/move", post(bulk::bulk_move))
        .route("/api/v1/shares/{id}/copy", post(bulk::bulk_copy))
        .route(
            "/api/v1/shares/{id}/zip",
            get(bulk::zip_get).post(bulk::zip_post),
        )
        .route("/healthz", get(connect::healthz))
        .route("/api/v1/system/connect", get(connect::info))
        .route("/api/v1/system/browse", get(connect::browse))
        .route("/api/v1/system/info", get(connect::system_info))
        .route("/api/v1/system/health", get(protect::health))
        .route(
            "/api/v1/versions",
            get(protect::list_versions).post(protect::create_version),
        )
        .route(
            "/api/v1/versions/{id}/restore",
            post(protect::restore_version),
        )
        .route(
            "/api/v1/albums",
            get(media::list_albums).post(media::create_album),
        )
        .route("/api/v1/albums/{id}", delete(media::delete_album))
        .route(
            "/api/v1/albums/{id}/items",
            get(media::album_items).post(media::add_album_item),
        )
        .route(
            "/api/v1/playlists",
            get(media::list_playlists).post(media::create_playlist),
        )
        .route("/api/v1/playlists/{id}", delete(media::delete_playlist))
        .route(
            "/api/v1/playlists/{id}/items",
            get(media::playlist_items).post(media::add_playlist_item),
        )
        .route("/api/v1/preview/text", get(media::preview_text))
        .route(
            "/api/v1/share-links",
            get(sharing::list_links).post(sharing::create_link),
        )
        .route("/api/v1/share-links/{token}", delete(sharing::delete_link))
        .route(
            "/api/v1/public/links/{token}",
            get(sharing::public_link_meta),
        )
        .route(
            "/api/v1/public/links/{token}/download",
            get(sharing::public_link_download),
        )
        .route("/api/v1/activity", get(sharing::list_activity))
        .route(
            "/api/v1/users",
            get(sharing::list_users).post(sharing::create_user),
        )
        .route("/api/v1/users/{id}", delete(sharing::delete_user))
        .route(
            "/api/v1/ai/settings",
            get(ai::get_settings).put(ai::put_settings),
        )
        .route("/api/v1/ai/chat", post(ai::chat))
        .route("/api/v1/ai/batches/apply", post(ai::apply_batch))
        .route("/api/v1/ai/batches/{id}/undo", post(ai::undo_batch))
        .route("/api/v1/uploads", post(uploads::create_upload))
        .route(
            "/api/v1/uploads/{id}/complete",
            post(uploads::complete_upload),
        )
        .route(
            "/api/v1/settings/backup",
            get(backup::get_settings).put(backup::put_settings),
        )
        .route("/api/v1/backup/check", post(backup::check))
        .route("/api/v1/backup/library", get(backup::library))
        .layer(DefaultBodyLimit::max(SMALL_BODY))
}

fn upload_router() -> Router<AppState> {
    Router::new()
        .route("/api/v1/shares/{id}/upload", post(files::upload))
        .route(
            "/api/v1/public/links/{token}/upload",
            post(sharing::public_link_upload),
        )
        // A chunk is at most CHUNK_LIMIT: refuse more while reading, not after buffering 512 MB.
        .route(
            "/api/v1/uploads/{id}",
            patch(uploads::patch_upload).layer(DefaultBodyLimit::max(uploads::CHUNK_LIMIT)),
        )
        .route("/api/v1/backup/upload", post(backup::upload))
        .layer(DefaultBodyLimit::max(LARGE_BODY))
}
