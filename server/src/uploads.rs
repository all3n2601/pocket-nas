use std::io::Write;
use std::path::Path;

use axum::body::Bytes;
use axum::extract::{Path as AxumPath, State};
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use serde::{Deserialize, Serialize};

use crate::auth;
use crate::db::{self, AssetInsert};
use crate::error::AppJson;
use crate::files::{self, StoredFile};
use crate::paths;
use crate::{error::ApiError, AppState};

pub(crate) const CHUNK_LIMIT: usize = 32 * 1024 * 1024;

pub(crate) use sweeper::spawn_sweeper;
#[path = "uploads_sweeper.rs"]
mod sweeper;

#[derive(Debug, Deserialize)]
pub(crate) struct CreateUpload {
    share_id: i64,
    directory: String,
    filename: String,
    total_size: u64,
}

#[derive(Debug, Serialize)]
pub(crate) struct UploadOffset {
    id: String,
    offset: u64,
}

pub fn parse_upload_id(id: &str) -> Result<String, ApiError> {
    if id.len() == 32 && id.chars().all(|ch| ch.is_ascii_hexdigit()) {
        Ok(id.to_ascii_lowercase())
    } else {
        Err(ApiError::not_found("upload not found"))
    }
}

pub async fn create_upload(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<CreateUpload>,
) -> Result<(StatusCode, Json<UploadOffset>), ApiError> {
    auth::require(&state, &headers)?;
    if body.total_size > i64::MAX as u64 {
        return Err(ApiError::bad("invalid total size"));
    }
    let filename = paths::require_filename(&body.filename)?;
    if body.filename.contains(['/', '\\']) || body.filename == "." || body.filename == ".." {
        return Err(ApiError::bad("invalid filename"));
    }
    let share = state.open_share(body.share_id, true)?;
    let dir = paths::resolve_existing_dir(Path::new(&share.path), &body.directory)?;
    let id = auth::random_hex(16);
    let temp_path = state
        .data_dir
        .join("uploads")
        .join(format!("{id}.partial"));
    std::fs::File::create(&temp_path)?;
    state.with_conn(|conn| {
        db::insert_upload(
            conn,
            &db::NewUpload {
                id: &id,
                share_id: share.id,
                directory: &dir.relative,
                filename: &filename,
                total_size: body.total_size as i64,
                temp_path: &temp_path.to_string_lossy(),
                created_at: &db::now_rfc3339(),
            },
        )
    })?;
    Ok((
        StatusCode::CREATED,
        Json(UploadOffset { id, offset: 0 }),
    ))
}

pub async fn patch_upload(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    body: Bytes,
) -> Result<Json<UploadOffset>, ApiError> {
    auth::require(&state, &headers)?;
    let id = parse_upload_id(&id)?;
    let _active = sweeper::ActiveUpload::begin(&id);
    if body.is_empty() {
        return Err(ApiError::bad("empty chunk"));
    }
    if body.len() > CHUNK_LIMIT {
        return Err(ApiError::bad("chunk too large"));
    }
    let offset: u64 = match headers.get("upload-offset").and_then(|v| v.to_str().ok()) {
        Some(value) => value
            .parse()
            .map_err(|_| ApiError::bad("upload offset required"))?,
        None => return Err(ApiError::bad("upload offset required")),
    };
    let record = state.with_conn(|conn| {
        db::get_upload(conn, &id)?.ok_or_else(|| ApiError::not_found("upload not found"))
    })?;
    let _share = state.open_share(record.share_id, true)?;
    let temp = Path::new(&record.temp_path);
    let file_len = std::fs::metadata(temp)?.len();
    if offset != file_len || offset != record.received.max(0) as u64 {
        return Err(ApiError::conflict("offset mismatch"));
    }
    let next = offset + body.len() as u64;
    if next > record.total_size.max(0) as u64 {
        return Err(ApiError::bad("chunk exceeds total size"));
    }
    let mut file = std::fs::OpenOptions::new().append(true).open(temp)?;
    file.write_all(&body)?;
    file.sync_all()?;
    state.with_conn(|conn| db::set_upload_received(conn, &id, next as i64))?;
    Ok(Json(UploadOffset { id, offset: next }))
}

pub async fn complete_upload(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<Json<StoredFile>, ApiError> {
    auth::require(&state, &headers)?;
    let id = parse_upload_id(&id)?;
    let _active = sweeper::ActiveUpload::begin(&id);
    let record = state.with_conn(|conn| {
        db::get_upload(conn, &id)?.ok_or_else(|| ApiError::not_found("upload not found"))
    })?;
    let share = state.open_share(record.share_id, true)?;
    let file_len = std::fs::metadata(&record.temp_path).map(|meta| meta.len()).unwrap_or(0);
    if record.received != record.total_size || file_len != record.received.max(0) as u64 {
        return Err(ApiError::conflict("incomplete upload"));
    }
    let dir = paths::resolve_existing_dir(Path::new(&share.path), &record.directory)?;
    let (name, file, dest) = paths::allocate_new_file(&dir.absolute, &record.filename)?;
    let copied = match files::stream_to_file(file, Path::new(&record.temp_path)) {
        Ok(n) => n,
        Err(err) => {
            let _ = std::fs::remove_file(&dest);
            return Err(err);
        }
    };
    let _ = std::fs::remove_file(&record.temp_path);
    state.with_conn(|conn| db::delete_upload(conn, &id))?;
    let _ = AssetInsert::Created;
    Ok(Json(StoredFile {
        path: paths::join_rel(&dir.relative, &name),
        name,
        size: copied,
    }))
}
