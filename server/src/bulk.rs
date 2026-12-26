//! Bulk operations: move, copy, bulk delete (to trash), and zero-dep PKZIP download.

use std::collections::HashSet;
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};

use axum::body::Body;
use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::error::{ApiError, AppJson};
use crate::{auth, db, paths, trash, AppState};

const MAX_ZIP_BYTES: u64 = 1024 * 1024 * 1024; // 1 GiB safety cap
const MAX_ZIP_FILES: usize = 5000;
/// A zip is built in memory (up to 1 GiB) and held until it is sent, so only a few exist at once.
/// The permit is owned by the build and then by the response body, so it is released when the
/// last byte is sent or the client goes away, not when the handler returns.
pub(crate) const MAX_ZIP_BUILDS: usize = 2;

fn zip_slot(state: &AppState) -> Result<tokio::sync::OwnedSemaphorePermit, ApiError> {
    state.zip_slots.clone().try_acquire_owned().map_err(|_| {
        ApiError::new(
            StatusCode::SERVICE_UNAVAILABLE,
            "too many downloads in progress, try again shortly",
        )
    })
}

/// The finished archive, which keeps its slot until it is dropped.
struct HeldBytes {
    data: std::io::Cursor<Vec<u8>>,
    _slot: tokio::sync::OwnedSemaphorePermit,
}

impl tokio::io::AsyncRead for HeldBytes {
    fn poll_read(
        mut self: std::pin::Pin<&mut Self>,
        cx: &mut std::task::Context<'_>,
        buf: &mut tokio::io::ReadBuf<'_>,
    ) -> std::task::Poll<std::io::Result<()>> {
        std::pin::Pin::new(&mut self.data).poll_read(cx, buf)
    }
}

/// Builds the archive on a blocking thread, holding a slot the whole time (even if the request is
/// cancelled), and returns it bundled with that slot.
async fn build_zip_held(
    state: &AppState,
    targets: Vec<(String, PathBuf)>,
) -> Result<(Vec<u8>, tokio::sync::OwnedSemaphorePermit), ApiError> {
    let slot = zip_slot(state)?;
    tokio::task::spawn_blocking(move || build_zip(&targets).map(|bytes| (bytes, slot)))
        .await
        .map_err(|_| ApiError::internal())?
}

fn share_and_root(
    state: &AppState,
    share_id: i64,
    write: bool,
) -> Result<(db::ShareRecord, PathBuf), ApiError> {
    let share = state
        .with_conn(|conn| db::get_share(conn, share_id))?
        .ok_or_else(|| ApiError::not_found("share not found"))?;
    let root = PathBuf::from(&share.path);
    if !root.is_dir() {
        return Err(ApiError::offline());
    }
    if write && !share.writable {
        return Err(ApiError::read_only());
    }
    Ok((share, root))
}

#[derive(Deserialize)]
pub struct BulkPathsBody {
    pub paths: Vec<String>,
}

#[derive(Deserialize)]
pub struct BulkTransferBody {
    pub paths: Vec<String>,
    pub dest_share_id: Option<i64>,
    #[serde(default)]
    pub dest_dir: String,
}

#[derive(Deserialize)]
pub struct ZipQuery {
    #[serde(default)]
    pub path: String,
}

#[derive(Deserialize)]
pub struct ZipPostBody {
    pub paths: Vec<String>,
    pub name: Option<String>,
}

pub async fn bulk_delete(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(share_id): AxumPath<i64>,
    AppJson(body): AppJson<BulkPathsBody>,
) -> Result<Json<Value>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let (share, root) = share_and_root(&state, share_id, true)?;
    let mut trashed = 0usize;
    let mut failed: Vec<Value> = Vec::new();
    for raw in &body.paths {
        let resolved = match paths::resolve_in_share(&root, raw, true) {
            Ok(r) if !r.relative.is_empty() => r,
            Ok(_) => {
                failed.push(json!({ "path": raw, "error": "cannot delete share root" }));
                continue;
            }
            Err(err) => {
                failed.push(json!({ "path": raw, "error": err.message }));
                continue;
            }
        };
        match trash::move_to_trash(&state, &share, &resolved.relative, &resolved.lexical) {
            Ok(()) => {
                trashed += 1;
                let _ = state.with_conn(|conn| {
                    db::log_activity(
                        conn,
                        &user.username,
                        "trash",
                        &format!("{}/{}", share.name, resolved.relative),
                        "bulk delete",
                    );
                    Ok(())
                });
            }
            Err(err) => failed.push(json!({ "path": raw, "error": err.message })),
        }
    }
    state.index_touch();
    Ok(Json(json!({ "trashed": trashed, "failed": failed })))
}

pub async fn bulk_move(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(share_id): AxumPath<i64>,
    AppJson(body): AppJson<BulkTransferBody>,
) -> Result<Json<Value>, ApiError> {
    bulk_transfer(state, headers, share_id, body, false).await
}

pub async fn bulk_copy(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(share_id): AxumPath<i64>,
    AppJson(body): AppJson<BulkTransferBody>,
) -> Result<Json<Value>, ApiError> {
    bulk_transfer(state, headers, share_id, body, true).await
}

async fn bulk_transfer(
    state: AppState,
    headers: HeaderMap,
    src_share_id: i64,
    body: BulkTransferBody,
    copy_only: bool,
) -> Result<Json<Value>, ApiError> {
    let user = auth::require(&state, &headers)?;
    let (src_share, src_root) = share_and_root(&state, src_share_id, !copy_only)?;
    let dest_share_id = body.dest_share_id.unwrap_or(src_share_id);
    let (dest_share, dest_root) = share_and_root(&state, dest_share_id, true)?;
    let dest_dir = paths::resolve_existing_dir(&dest_root, &body.dest_dir)?;

    let mut succeeded = Vec::new();
    let mut failed = Vec::new();

    for raw in &body.paths {
        let resolved = match paths::resolve_in_share(&src_root, raw, true) {
            Ok(r) if !r.relative.is_empty() => r,
            Ok(_) => {
                failed.push(json!({ "path": raw, "error": "cannot move share root" }));
                continue;
            }
            Err(err) => {
                failed.push(json!({ "path": raw, "error": err.message }));
                continue;
            }
        };
        if !copy_only && paths::holds_data_dir(&resolved.absolute) {
            failed.push(json!({ "path": raw, "error": "cannot move the server's data folder" }));
            continue;
        }
        let file_name = resolved
            .relative
            .rsplit('/')
            .next()
            .unwrap_or(&resolved.relative);
        let target_rel = paths::join_rel(&dest_dir.relative, file_name);
        let target = match paths::resolve_in_share(&dest_root, &target_rel, false) {
            Ok(r) => r,
            Err(err) => {
                failed.push(json!({ "path": raw, "error": err.message }));
                continue;
            }
        };
        if target.lexical.exists() {
            failed.push(json!({ "path": raw, "error": "destination already exists" }));
            continue;
        }
        if paths::is_inside(&resolved.absolute, &dest_dir.absolute) && resolved.absolute.is_dir() {
            failed
                .push(json!({ "path": raw, "error": "cannot move or copy a folder into itself" }));
            continue;
        }
        let op_res = if copy_only {
            let r = copy_entry(&resolved.absolute, &target.lexical);
            if r.is_err() {
                cleanup_partial(&target.lexical);
            }
            r
        } else {
            fs::rename(&resolved.lexical, &target.lexical).or_else(|_| {
                if let Err(err) = copy_entry(&resolved.absolute, &target.lexical) {
                    cleanup_partial(&target.lexical);
                    return Err(err);
                }
                if resolved.absolute.is_dir() {
                    fs::remove_dir_all(&resolved.lexical)
                } else {
                    fs::remove_file(&resolved.lexical)
                }
            })
        };
        match op_res {
            Ok(()) => {
                succeeded.push(json!({ "from": resolved.relative, "to": target.relative }));
                let action = if copy_only { "copy" } else { "move" };
                let _ = state.with_conn(|conn| {
                    db::log_activity(
                        conn,
                        &user.username,
                        action,
                        &format!("{}/{}", dest_share.name, target.relative),
                        &format!("from {}/{}", src_share.name, resolved.relative),
                    );
                    Ok(())
                });
            }
            Err(err) => failed.push(json!({ "path": raw, "error": err.to_string() })),
        }
    }
    state.index_touch();
    Ok(Json(json!({ "succeeded": succeeded, "failed": failed })))
}

fn cleanup_partial(path: &Path) {
    if let Ok(meta) = fs::symlink_metadata(path) {
        if meta.is_dir() {
            let _ = fs::remove_dir_all(path);
        } else {
            let _ = fs::remove_file(path);
        }
    }
}

fn copy_entry(src: &Path, dst: &Path) -> std::io::Result<()> {
    let meta = fs::symlink_metadata(src)?;
    if meta.file_type().is_symlink() {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "symlinks skipped",
        ));
    }
    if meta.is_dir() {
        fs::create_dir_all(dst)?;
        for entry in fs::read_dir(src)? {
            let entry = entry?;
            let name = entry.file_name();
            if name == paths::TRASH_DIR || paths::in_data_dir(&entry.path()) {
                continue;
            }
            copy_entry(&entry.path(), &dst.join(name))?;
        }
        Ok(())
    } else {
        fs::copy(src, dst)?;
        Ok(())
    }
}

pub async fn zip_get(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(share_id): AxumPath<i64>,
    Query(query): Query<ZipQuery>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    let (share, root) = share_and_root(&state, share_id, false)?;
    let resolved = paths::resolve_in_share(&root, &query.path, true)?;
    let archive_name = if resolved.relative.is_empty() {
        format!("{}.zip", sanitize_zip_name(&share.name))
    } else {
        format!(
            "{}.zip",
            sanitize_zip_name(resolved.relative.rsplit('/').next().unwrap_or("archive"))
        )
    };
    let (bytes, slot) =
        build_zip_held(&state, vec![(resolved.relative, resolved.absolute)]).await?;
    Ok(zip_response(&archive_name, bytes, slot))
}

pub async fn zip_post(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(share_id): AxumPath<i64>,
    AppJson(body): AppJson<ZipPostBody>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    if body.paths.is_empty() {
        return Err(ApiError::bad("select at least one item"));
    }
    let (share, root) = share_and_root(&state, share_id, false)?;
    let mut targets = Vec::new();
    for raw in &body.paths {
        let resolved = paths::resolve_in_share(&root, raw, true)?;
        targets.push((resolved.relative, resolved.absolute));
    }
    let base = body
        .name
        .as_deref()
        .map(sanitize_zip_name)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| sanitize_zip_name(&share.name));
    let archive_name = format!("{base}.zip");
    let (bytes, slot) = build_zip_held(&state, targets).await?;
    Ok(zip_response(&archive_name, bytes, slot))
}

fn sanitize_zip_name(raw: &str) -> String {
    let cleaned: String = raw
        .chars()
        .filter(|c| c.is_alphanumeric() || *c == '-' || *c == '_' || *c == '.' || *c == ' ')
        .collect();
    let trimmed = cleaned.trim();
    if trimmed.is_empty() {
        "pocket-nas-files".to_string()
    } else {
        trimmed.to_string()
    }
}

fn zip_response(
    filename: &str,
    bytes: Vec<u8>,
    slot: tokio::sync::OwnedSemaphorePermit,
) -> Response {
    let length = bytes.len().to_string();
    let held = HeldBytes {
        data: std::io::Cursor::new(bytes),
        _slot: slot,
    };
    (
        StatusCode::OK,
        [
            (header::CONTENT_TYPE, "application/zip".to_string()),
            (
                header::CONTENT_DISPOSITION,
                paths::content_disposition(filename),
            ),
            (header::CONTENT_LENGTH, length),
        ],
        Body::from_stream(tokio_util::io::ReaderStream::new(held)),
    )
        .into_response()
}

fn build_zip(targets: &[(String, PathBuf)]) -> Result<Vec<u8>, ApiError> {
    let mut files: Vec<(String, PathBuf)> = Vec::new();
    for (rel, abs) in targets {
        let prefix = if rel.is_empty() {
            String::new()
        } else {
            rel.rsplit('/').next().unwrap_or(rel).to_string()
        };
        collect_files(abs, &prefix, &mut files)?;
    }
    if files.len() > MAX_ZIP_FILES {
        return Err(ApiError::bad("too many files for zip download"));
    }

    let mut out = Vec::new();
    let mut central = Vec::new();
    let mut total_bytes: u64 = 0;
    let mut written: u16 = 0;
    let mut seen: HashSet<PathBuf> = HashSet::new();

    for (zip_name, path) in &files {
        let canon = dunce::canonicalize(path).unwrap_or_else(|_| path.clone());
        if !seen.insert(canon) {
            continue;
        }
        let meta = fs::symlink_metadata(path)?;
        if !meta.is_file() || meta.file_type().is_symlink() {
            continue;
        }
        total_bytes = total_bytes.saturating_add(meta.len());
        if total_bytes > MAX_ZIP_BYTES {
            return Err(ApiError::bad("selection exceeds 1 GB zip limit"));
        }
        let mut data = Vec::with_capacity(meta.len() as usize);
        File::open(path)?.read_to_end(&mut data)?;
        let crc = crc32(&data);
        let size = data.len() as u32;
        let safe_name = zip_entry_name(zip_name);
        let name_bytes = safe_name.as_bytes();
        let offset = out.len() as u32;

        // Local file header (STORE method = 0)
        out.extend_from_slice(&0x04034b50u32.to_le_bytes());
        out.extend_from_slice(&20u16.to_le_bytes()); // version needed
        out.extend_from_slice(&0x0800u16.to_le_bytes()); // UTF-8 flag
        out.extend_from_slice(&0u16.to_le_bytes()); // compression: STORE
        out.extend_from_slice(&0u16.to_le_bytes()); // mod time
        out.extend_from_slice(&0x5421u16.to_le_bytes()); // mod date
        out.extend_from_slice(&crc.to_le_bytes());
        out.extend_from_slice(&size.to_le_bytes());
        out.extend_from_slice(&size.to_le_bytes());
        out.extend_from_slice(&(name_bytes.len() as u16).to_le_bytes());
        out.extend_from_slice(&0u16.to_le_bytes()); // extra len
        out.extend_from_slice(name_bytes);
        out.extend_from_slice(&data);

        // Central directory header
        central.extend_from_slice(&0x02014b50u32.to_le_bytes());
        central.extend_from_slice(&20u16.to_le_bytes()); // version made by
        central.extend_from_slice(&20u16.to_le_bytes()); // version needed
        central.extend_from_slice(&0x0800u16.to_le_bytes()); // UTF-8
        central.extend_from_slice(&0u16.to_le_bytes()); // STORE
        central.extend_from_slice(&0u16.to_le_bytes());
        central.extend_from_slice(&0x5421u16.to_le_bytes());
        central.extend_from_slice(&crc.to_le_bytes());
        central.extend_from_slice(&size.to_le_bytes());
        central.extend_from_slice(&size.to_le_bytes());
        central.extend_from_slice(&(name_bytes.len() as u16).to_le_bytes());
        central.extend_from_slice(&0u16.to_le_bytes()); // extra
        central.extend_from_slice(&0u16.to_le_bytes()); // comment
        central.extend_from_slice(&0u16.to_le_bytes()); // disk
        central.extend_from_slice(&0u16.to_le_bytes()); // internal attrs
        central.extend_from_slice(&0u32.to_le_bytes()); // external attrs
        central.extend_from_slice(&offset.to_le_bytes());
        central.extend_from_slice(name_bytes);
        written = written.saturating_add(1);
    }

    let cd_offset = out.len() as u32;
    let cd_size = central.len() as u32;
    let count = written;
    out.extend_from_slice(&central);

    // End of central directory
    out.extend_from_slice(&0x06054b50u32.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes()); // disk
    out.extend_from_slice(&0u16.to_le_bytes()); // cd disk
    out.extend_from_slice(&count.to_le_bytes());
    out.extend_from_slice(&count.to_le_bytes());
    out.extend_from_slice(&cd_size.to_le_bytes());
    out.extend_from_slice(&cd_offset.to_le_bytes());
    out.extend_from_slice(&0u16.to_le_bytes()); // comment len

    Ok(out)
}

/// A file name on disk may hold a backslash or a colon (legal on Linux and macOS). Unzipping on
/// Windows reads `\` as a folder separator and `C:` as a drive, so `..\..\x` would write outside the
/// folder the user chose to extract into (zip-slip). Every entry name is rebuilt from plain segments.
fn zip_entry_name(name: &str) -> String {
    let parts: Vec<String> = name
        .split('/')
        .filter(|seg| !seg.is_empty() && *seg != "." && *seg != "..")
        .map(|seg| seg.replace(['\\', ':'], "_"))
        .map(|seg| {
            if seg.chars().all(|c| c == '.') {
                "_".repeat(seg.len())
            } else {
                seg
            }
        })
        .collect();
    if parts.is_empty() {
        "file".to_string()
    } else {
        parts.join("/")
    }
}

fn collect_files(abs: &Path, rel: &str, out: &mut Vec<(String, PathBuf)>) -> Result<(), ApiError> {
    if out.len() >= MAX_ZIP_FILES {
        return Err(ApiError::bad("too many files for zip download"));
    }
    let meta = fs::symlink_metadata(abs)?;
    if meta.file_type().is_symlink() {
        return Ok(());
    }
    if meta.is_file() {
        out.push((rel.to_string(), abs.to_path_buf()));
        return Ok(());
    }
    if meta.is_dir() {
        for entry in fs::read_dir(abs)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().to_string();
            if name == paths::TRASH_DIR || paths::in_data_dir(&entry.path()) {
                continue;
            }
            let next = if rel.is_empty() {
                name
            } else {
                format!("{rel}/{name}")
            };
            collect_files(&entry.path(), &next, out)?;
        }
    }
    Ok(())
}

fn crc32(bytes: &[u8]) -> u32 {
    let mut crc = !0u32;
    for &byte in bytes {
        crc ^= byte as u32;
        for _ in 0..8 {
            let mask = (crc & 1).wrapping_neg();
            crc = (crc >> 1) ^ (0xEDB88320 & mask);
        }
    }
    !crc
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn zip_entry_names_cannot_climb_out_of_the_extraction_folder() {
        assert_eq!(zip_entry_name("Docs/a.txt"), "Docs/a.txt");
        assert_eq!(zip_entry_name(r"..\..\evil.dll"), ".._.._evil.dll");
        for name in [
            r"..\..\evil.dll",
            "../../evil",
            "/abs/x",
            r"C:\Windows\x",
            "a/../../b",
            "..",
            "./.",
        ] {
            let out = zip_entry_name(name);
            assert!(
                !out.contains('\\') && !out.contains(':') && !out.starts_with('/'),
                "{name} -> {out}"
            );
            assert!(
                out.split('/')
                    .all(|seg| seg != ".." && seg != "." && !seg.is_empty()),
                "{name} -> {out}"
            );
        }
    }
}

#[cfg(test)]
mod slot_tests {
    use super::*;

    #[test]
    fn only_a_few_archives_are_built_at_once_and_a_dropped_one_frees_its_slot() {
        let dir = tempfile::tempdir().unwrap();
        let state = crate::new_state(dir.path().join("data"));
        let held: Vec<_> = (0..MAX_ZIP_BUILDS)
            .map(|_| zip_slot(&state).unwrap())
            .collect();
        let refused = zip_slot(&state).unwrap_err();
        assert_eq!(refused.status, StatusCode::SERVICE_UNAVAILABLE);
        drop(held);
        assert!(zip_slot(&state).is_ok());
    }
}
