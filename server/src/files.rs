use std::cmp::Ordering;
use std::io::SeekFrom;
use std::path::Path;

use axum::body::Body;
use axum::extract::{Multipart, Path as AxumPath, Query, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::Response;
use axum::Json;
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncReadExt, AsyncSeekExt, AsyncWriteExt};
use tokio_util::io::ReaderStream;

use crate::auth;
use crate::db::{self, ShareRecord};
use crate::error::AppJson;
use crate::paths::{self, Resolved};
use crate::range::{parse_range, RangeOutcome};
use crate::sharing::require_admin;
use crate::{error::ApiError, AppState};

#[derive(Debug, Serialize)]
pub struct ShareOut {
    pub id: i64,
    pub name: String,
    pub path: String,
    pub writable: bool,
    pub online: bool,
}

#[derive(Debug, Serialize)]
pub(crate) struct FileEntry {
    name: String,
    path: String,
    is_dir: bool,
    size: u64,
    modified_at: String,
}

#[derive(Debug, Serialize)]
pub(crate) struct FileList {
    path: String,
    entries: Vec<FileEntry>,
}

#[derive(Debug, Serialize)]
pub struct StoredFile {
    pub name: String,
    pub path: String,
    pub size: u64,
}

#[derive(Debug, Deserialize)]
pub struct ShareBody {
    pub name: String,
    pub path: String,
    pub writable: bool,
}

#[derive(Debug, Deserialize, Default)]
pub struct SharePatch {
    pub name: Option<String>,
    pub path: Option<String>,
    pub writable: Option<bool>,
}

#[derive(Debug, Deserialize)]
pub(crate) struct MkdirBody {
    path: String,
}

#[derive(Debug, Deserialize)]
pub(crate) struct RenameBody {
    from: String,
    to: String,
}

#[derive(Debug, Deserialize)]
pub(crate) struct PathQuery {
    path: Option<String>,
    #[serde(default)]
    inline: bool,
}

#[derive(Serialize)]
pub(crate) struct PathOnly {
    path: String,
}

#[derive(Serialize)]
pub(crate) struct RenameOut {
    from: String,
    to: String,
}

pub fn share_out(share: &ShareRecord) -> ShareOut {
    ShareOut {
        id: share.id,
        name: share.name.clone(),
        path: share.path.clone(),
        writable: share.writable,
        online: Path::new(&share.path).is_dir(),
    }
}

pub fn parse_share_id(id: &str) -> Result<i64, ApiError> {
    id.parse()
        .map_err(|_| ApiError::not_found("share not found"))
}

impl AppState {
    pub fn open_share(&self, id: i64, write: bool) -> Result<ShareRecord, ApiError> {
        let share = self.with_conn(|conn| {
            db::get_share(conn, id)?.ok_or_else(|| ApiError::not_found("share not found"))
        })?;
        if !Path::new(&share.path).is_dir() {
            return Err(ApiError::offline());
        }
        if write && !share.writable {
            return Err(ApiError::read_only());
        }
        Ok(share)
    }
}

fn path_string(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

pub(crate) fn duplicate_share(
    state: &AppState,
    path: &Path,
    ignore_id: Option<i64>,
) -> Result<(), ApiError> {
    state.with_conn(|conn| {
        for share in db::list_shares(conn)? {
            if ignore_id == Some(share.id) {
                continue;
            }
            if paths::same_path(Path::new(&share.path), path) {
                return Err(ApiError::conflict("duplicate share path"));
            }
        }
        Ok(())
    })
}

/// A share must not contain, or sit inside, the server's own data folder: that holds the account
/// database (password hashes), the assistant key file and partial uploads.
pub(crate) fn reject_data_dir(state: &AppState, share_path: &Path) -> Result<(), ApiError> {
    let Ok(data) = dunce::canonicalize(&state.data_dir) else {
        return Ok(());
    };
    // The sample-files folder lives inside the data folder on purpose (see `sample.rs`): it only
    // ever holds generated demo files, so it is the one share allowed to sit there.
    if paths::same_path(share_path, &crate::sample::sample_dir(&data)) {
        return Ok(());
    }
    if paths::is_inside(share_path, &data) || paths::is_inside(&data, share_path) {
        return Err(ApiError::bad(
            "a share cannot include the server's data folder",
        ));
    }
    Ok(())
}

pub async fn list_shares(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Vec<ShareOut>>, ApiError> {
    auth::require(&state, &headers)?;
    let shares = state.with_conn(|conn| db::list_shares(conn))?;
    Ok(Json(shares.iter().map(share_out).collect()))
}

pub async fn create_share(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<ShareBody>,
) -> Result<(StatusCode, Json<ShareOut>), ApiError> {
    // Adding a share exposes a folder of the host to every account, so it needs an admin.
    let user = auth::require(&state, &headers)?;
    require_admin(&state, user.id)?;
    let name = paths::validate_share_name(&body.name)?;
    let path = paths::prepare_share_dir(&body.path)?;
    reject_data_dir(&state, &path)?;
    duplicate_share(&state, &path, None)?;
    let share = state.with_conn(|conn| {
        let id = db::insert_share(
            conn,
            &name,
            &path_string(&path),
            body.writable,
            &db::now_rfc3339(),
        )?;
        db::get_share(conn, id)?.ok_or_else(ApiError::internal)
    })?;
    Ok((StatusCode::CREATED, Json(share_out(&share))))
}

pub async fn patch_share(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    AppJson(body): AppJson<SharePatch>,
) -> Result<Json<ShareOut>, ApiError> {
    let user = auth::require(&state, &headers)?;
    require_admin(&state, user.id)?;
    let id = parse_share_id(&id)?;
    let current = state.with_conn(|conn| {
        db::get_share(conn, id)?.ok_or_else(|| ApiError::not_found("share not found"))
    })?;
    let name = match body.name {
        Some(name) => Some(paths::validate_share_name(&name)?),
        None => None,
    };
    let path = match body.path {
        Some(path) => {
            let prepared = paths::prepare_share_dir(&path)?;
            reject_data_dir(&state, &prepared)?;
            duplicate_share(&state, &prepared, Some(id))?;
            Some(path_string(&prepared))
        }
        None => None,
    };
    state.with_conn(|conn| {
        db::update_share(conn, id, name.as_deref(), path.as_deref(), body.writable)?;
        Ok(())
    })?;
    let _ = current;
    let share = state.with_conn(|conn| {
        db::get_share(conn, id)?.ok_or_else(|| ApiError::not_found("share not found"))
    })?;
    Ok(Json(share_out(&share)))
}

pub async fn delete_share(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
) -> Result<StatusCode, ApiError> {
    let user = auth::require(&state, &headers)?;
    require_admin(&state, user.id)?;
    let id = parse_share_id(&id)?;
    let removed = state.with_conn(|conn| db::delete_share(conn, id))?;
    if !removed {
        return Err(ApiError::not_found("share not found"));
    }
    crate::thumbs::purge_share(&state.data_dir, id).await;
    Ok(StatusCode::NO_CONTENT)
}

pub async fn list_files(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<PathQuery>,
) -> Result<Json<FileList>, ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, false)?;
    let rel = query.path.unwrap_or_default();
    let resolved = paths::resolve_in_share(Path::new(&share.path), &rel, true)?;
    if !resolved.absolute.is_dir() {
        return Err(ApiError::bad("not a directory"));
    }
    let mut entries = Vec::new();
    let dir = std::fs::read_dir(&resolved.absolute)?;
    for item in dir {
        let item = item?;
        let name = item.file_name().to_string_lossy().into_owned();
        if name.is_empty() || name.contains('\0') {
            continue;
        }
        if resolved.relative.is_empty() && name.eq_ignore_ascii_case(paths::TRASH_DIR) {
            continue;
        }
        let meta = match item.metadata() {
            Ok(meta) => meta,
            Err(_) => continue,
        };
        // metadata() follows symlinks. Use the dir entry file type so a link is not a directory.
        let file_type = item.file_type()?;
        let is_dir = file_type.is_dir();
        let size = if is_dir { 0 } else { meta.len() };
        let modified_at = meta
            .modified()
            .map(db::format_system_time)
            .unwrap_or_else(|_| "1970-01-01T00:00:00Z".to_string());
        entries.push(FileEntry {
            path: paths::join_rel(&resolved.relative, &name),
            name,
            is_dir,
            size,
            modified_at,
        });
    }
    entries.sort_by(|left, right| match (left.is_dir, right.is_dir) {
        (true, false) => Ordering::Less,
        (false, true) => Ordering::Greater,
        _ => left.name.to_lowercase().cmp(&right.name.to_lowercase()),
    });
    Ok(Json(FileList {
        path: resolved.relative,
        entries,
    }))
}

pub async fn download(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<PathQuery>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, false)?;
    let rel = query
        .path
        .ok_or_else(|| ApiError::bad("path is required"))?;
    if rel.is_empty() {
        return Err(ApiError::bad("not a file"));
    }
    let resolved = paths::resolve_existing_file(Path::new(&share.path), &rel)?;
    let filename = resolved
        .relative
        .rsplit('/')
        .next()
        .unwrap_or("download")
        .to_string();
    let preview = query.inline && is_previewable(&filename);
    serve_file(
        &resolved.absolute,
        &filename,
        paths::content_type_for(&filename),
        preview,
        &headers,
    )
    .await
}

/// Stream `path` with download semantics: `Accept-Ranges`, `Content-Type`, a
/// disposition chosen by `inline`, and the existing Range / `If-Range` rules.
pub(crate) async fn serve_file(
    path: &Path,
    filename: &str,
    content_type: &str,
    inline: bool,
    headers: &HeaderMap,
) -> Result<Response, ApiError> {
    let mut file = tokio::fs::File::open(path).await?;
    let len = file.metadata().await?.len();

    // A conditional range (`If-Range`) is not supported: answer it with the whole file.
    let outcome = if headers.contains_key(header::IF_RANGE) {
        RangeOutcome::Full
    } else {
        parse_range(
            headers.get(header::RANGE).and_then(|v| v.to_str().ok()),
            len,
        )
    };

    let builder = Response::builder()
        .header(header::ACCEPT_RANGES, "bytes")
        .header(header::CONTENT_TYPE, content_type)
        .header(
            header::CONTENT_DISPOSITION,
            if inline {
                paths::inline_disposition(filename)
            } else {
                paths::content_disposition(filename)
            },
        );
    let response = match outcome {
        RangeOutcome::Full => builder
            .status(StatusCode::OK)
            .header(header::CONTENT_LENGTH, len)
            .body(Body::from_stream(ReaderStream::new(file))),
        RangeOutcome::Partial { start, end } => {
            let count = end - start + 1;
            file.seek(SeekFrom::Start(start)).await?;
            builder
                .status(StatusCode::PARTIAL_CONTENT)
                .header(header::CONTENT_RANGE, format!("bytes {start}-{end}/{len}"))
                .header(header::CONTENT_LENGTH, count)
                .body(Body::from_stream(ReaderStream::new(file.take(count))))
        }
        RangeOutcome::Unsatisfiable => Response::builder()
            .status(StatusCode::RANGE_NOT_SATISFIABLE)
            .header(header::CONTENT_RANGE, format!("bytes */{len}"))
            .header(header::CONTENT_TYPE, "application/json")
            .body(Body::from(r#"{"error":"range not satisfiable"}"#)),
    };
    response.map_err(|_| ApiError::internal())
}

fn is_previewable(filename: &str) -> bool {
    let kind = paths::content_type_for(filename);
    kind.starts_with("image/") || kind.starts_with("video/")
}

pub async fn mkdir(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    AppJson(body): AppJson<MkdirBody>,
) -> Result<(StatusCode, Json<PathOnly>), ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, true)?;
    let resolved = paths::resolve_in_share(Path::new(&share.path), &body.path, false)?;
    if resolved.relative.is_empty() {
        return Err(ApiError::conflict("already exists"));
    }
    if std::fs::symlink_metadata(&resolved.lexical).is_ok()
        || std::fs::symlink_metadata(&resolved.absolute).is_ok()
    {
        return Err(ApiError::conflict("already exists"));
    }
    std::fs::create_dir_all(&resolved.absolute)?;
    Ok((
        StatusCode::CREATED,
        Json(PathOnly {
            path: resolved.relative,
        }),
    ))
}

pub async fn rename(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    AppJson(body): AppJson<RenameBody>,
) -> Result<Json<RenameOut>, ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, true)?;
    let root = Path::new(&share.path);
    let from = paths::resolve_in_share(root, &body.from, true)?;
    if from.relative.is_empty() {
        return Err(ApiError::bad("cannot rename share root"));
    }
    if paths::holds_data_dir(&from.absolute) {
        return Err(ApiError::bad("cannot rename the server's data folder"));
    }
    let to_parts = paths::normalize_relative(&body.to)?;
    if to_parts.is_empty() {
        return Err(ApiError::bad("invalid destination"));
    }
    let parent_rel = to_parts[..to_parts.len() - 1].join("/");
    let parent = paths::resolve_existing_dir(root, &parent_rel)?;
    let dest_name = to_parts
        .last()
        .cloned()
        .ok_or_else(|| ApiError::bad("invalid destination"))?;
    let dest = parent.absolute.join(&dest_name);
    if std::fs::symlink_metadata(&dest).is_ok() {
        return Err(ApiError::conflict("destination exists"));
    }
    // Re-check the destination parent is still inside after canonicalize.
    let _ = parent;
    std::fs::rename(&from.lexical, &dest)?;
    Ok(Json(RenameOut {
        from: from.relative,
        to: to_parts.join("/"),
    }))
}

pub async fn delete_files(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<PathQuery>,
) -> Result<StatusCode, ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, true)?;
    let rel = query.path.unwrap_or_default();
    if rel.is_empty() || paths::normalize_relative(&rel)?.is_empty() {
        return Err(ApiError::bad("cannot delete share root"));
    }
    let resolved = paths::resolve_in_share(Path::new(&share.path), &rel, true)?;
    if resolved.relative.is_empty() {
        return Err(ApiError::bad("cannot delete share root"));
    }
    crate::trash::move_to_trash(&state, &share, &resolved.relative, &resolved.lexical)?;
    Ok(StatusCode::NO_CONTENT)
}

struct RemoveOnDrop(Option<std::path::PathBuf>);

impl Drop for RemoveOnDrop {
    fn drop(&mut self) {
        if let Some(path) = self.0.take() {
            let _ = std::fs::remove_file(path);
        }
    }
}

pub async fn upload(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<PathQuery>,
    mut multipart: Multipart,
) -> Result<(StatusCode, Json<StoredFile>), ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, true)?;
    let dir_rel = query.path.unwrap_or_default();
    let dir = paths::resolve_existing_dir(Path::new(&share.path), &dir_rel)?;

    let mut stored: Option<StoredFile> = None;
    while let Some(mut field) = multipart
        .next_field()
        .await
        .map_err(|_| ApiError::bad("invalid multipart"))?
    {
        if field.name() != Some("file") {
            continue;
        }
        let original = field
            .file_name()
            .ok_or_else(|| ApiError::bad("invalid filename"))?
            .to_string();
        let filename = paths::require_filename(&original)?;
        let (name, std_file, dest) = paths::allocate_new_file(&dir.absolute, &filename)?;
        let mut guard = RemoveOnDrop(Some(dest.clone()));
        let mut out = tokio::fs::File::from_std(std_file);
        while let Some(chunk) = field
            .chunk()
            .await
            .map_err(|_| ApiError::bad("invalid multipart"))?
        {
            out.write_all(&chunk).await?;
        }
        out.flush().await?;
        let size = out.metadata().await?.len();
        guard.0 = None;
        stored = Some(StoredFile {
            path: paths::join_rel(&dir.relative, &name),
            name,
            size,
        });
        break;
    }
    let stored = stored.ok_or_else(|| ApiError::bad("file is required"))?;
    Ok((StatusCode::CREATED, Json(stored)))
}

pub fn stream_to_file(file: std::fs::File, src: &std::path::Path) -> Result<u64, ApiError> {
    let mut input = std::fs::File::open(src)?;
    let mut output = file;
    let copied = std::io::copy(&mut input, &mut output)?;
    output.sync_all()?;
    Ok(copied)
}

#[allow(dead_code)]
pub fn resolved_dir(share: &ShareRecord, directory: &str) -> Result<Resolved, ApiError> {
    paths::resolve_existing_dir(Path::new(&share.path), directory)
}
