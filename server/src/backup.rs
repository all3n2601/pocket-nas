use std::path::Path;

use axum::extract::{Multipart, State};
use axum::http::{HeaderMap, StatusCode};
use axum::Json;
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

use crate::auth;
use crate::db::{self, AssetInsert, BackupAsset};
use crate::error::AppJson;
use crate::files::share_out;
use crate::paths;
use crate::{error::ApiError, AppState};

#[derive(Debug, Serialize)]
pub struct BackupSettingsOut {
    pub share_id: Option<i64>,
    pub folder: Option<String>,
}

#[derive(Debug, Deserialize)]
pub(crate) struct BackupPut {
    share_id: i64,
    folder: String,
}

#[derive(Debug, Deserialize)]
pub(crate) struct CheckItem {
    asset_id: String,
    #[allow(dead_code)]
    filename: String,
    #[allow(dead_code)]
    size: u64,
    #[allow(dead_code)]
    taken_at: String,
}

#[derive(Debug, Deserialize)]
pub(crate) struct CheckBody {
    device_id: String,
    #[allow(dead_code)]
    device_name: String,
    items: Vec<CheckItem>,
}

#[derive(Debug, Serialize)]
pub(crate) struct CheckOut {
    missing: Vec<String>,
}

#[derive(Debug, Serialize)]
pub(crate) struct LibraryOut {
    items: Vec<BackupAsset>,
}

#[derive(Debug, Serialize)]
pub(crate) struct StoredOut {
    stored: bool,
    skipped: bool,
    path: String,
}

pub async fn get_settings(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<BackupSettingsOut>, ApiError> {
    auth::require(&state, &headers)?;
    let (share_id, folder) = state.with_conn(|conn| db::backup_settings(conn))?;
    Ok(Json(BackupSettingsOut { share_id, folder }))
}

pub async fn put_settings(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<BackupPut>,
) -> Result<Json<BackupSettingsOut>, ApiError> {
    let user = auth::require(&state, &headers)?;
    crate::sharing::require_admin(&state, user.id)?;
    let folder = paths::normalize_folder(&body.folder)?;
    state.with_conn(|conn| {
        if db::get_share(conn, body.share_id)?.is_none() {
            return Err(ApiError::not_found("share not found"));
        }
        db::set_setting(conn, "backup_share_id", &body.share_id.to_string())?;
        db::set_setting(conn, "backup_folder", &folder)?;
        Ok(())
    })?;
    Ok(Json(BackupSettingsOut {
        share_id: Some(body.share_id),
        folder: Some(folder),
    }))
}

pub async fn check(
    State(state): State<AppState>,
    headers: HeaderMap,
    AppJson(body): AppJson<CheckBody>,
) -> Result<Json<CheckOut>, ApiError> {
    auth::require(&state, &headers)?;
    if body.device_id.trim().is_empty() {
        return Err(ApiError::bad("invalid device"));
    }
    let missing = state.with_conn(|conn| {
        let mut missing = Vec::new();
        for item in &body.items {
            if db::asset_path(conn, &body.device_id, &item.asset_id)?.is_none() {
                missing.push(item.asset_id.clone());
            }
        }
        Ok(missing)
    })?;
    Ok(Json(CheckOut { missing }))
}

pub async fn library(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<LibraryOut>, ApiError> {
    auth::require(&state, &headers)?;
    let items = state.with_conn(|conn| db::list_assets(conn))?;
    Ok(Json(LibraryOut { items }))
}

pub async fn upload(
    State(state): State<AppState>,
    headers: HeaderMap,
    mut multipart: Multipart,
) -> Result<(StatusCode, Json<StoredOut>), ApiError> {
    auth::require(&state, &headers)?;
    let mut asset_id = None;
    let mut device_id = None;
    let mut device_name = None;
    let mut filename = None;
    let mut taken_at = None;
    let mut bytes: Option<Vec<u8>> = None;
    while let Some(field) = multipart
        .next_field()
        .await
        .map_err(|_| ApiError::bad("invalid multipart"))?
    {
        let name = field.name().unwrap_or("").to_string();
        if name == "file" {
            bytes = Some(
                field
                    .bytes()
                    .await
                    .map_err(|_| ApiError::bad("invalid multipart"))?
                    .to_vec(),
            );
        } else {
            let text = field
                .text()
                .await
                .map_err(|_| ApiError::bad("invalid multipart"))?;
            match name.as_str() {
                "asset_id" => asset_id = Some(text),
                "device_id" => device_id = Some(text),
                "device_name" => device_name = Some(text),
                "filename" => filename = Some(text),
                "taken_at" => taken_at = Some(text),
                _ => {}
            }
        }
    }
    let asset_id = asset_id.ok_or_else(|| ApiError::bad("invalid multipart"))?;
    let device_id = device_id.ok_or_else(|| ApiError::bad("invalid multipart"))?;
    let device_name = device_name.unwrap_or_default();
    let filename = filename.ok_or_else(|| ApiError::bad("invalid multipart"))?;
    let taken_at = taken_at.ok_or_else(|| ApiError::bad("invalid multipart"))?;
    let bytes = bytes.ok_or_else(|| ApiError::bad("invalid multipart"))?;
    if asset_id.trim().is_empty() || device_id.trim().is_empty() {
        return Err(ApiError::bad("invalid multipart"));
    }
    let taken = DateTime::parse_from_rfc3339(&taken_at)
        .map_err(|_| ApiError::bad("invalid taken_at"))?
        .with_timezone(&Utc);
    if let Some(existing) = state.with_conn(|conn| db::asset_path(conn, &device_id, &asset_id))? {
        return Ok((
            StatusCode::OK,
            Json(StoredOut {
                stored: false,
                skipped: true,
                path: existing,
            }),
        ));
    }

    let (share_id, folder) = state.with_conn(|conn| db::backup_settings(conn))?;
    let Some(share_id) = share_id else {
        return Err(ApiError::conflict("backup is not configured"));
    };
    let Some(folder) = folder else {
        return Err(ApiError::conflict("backup is not configured"));
    };
    let share = state.with_conn(|conn| {
        db::get_share(conn, share_id)?
            .ok_or_else(|| ApiError::conflict("backup share is unavailable"))
    })?;
    let _ = share_out(&share);
    if !Path::new(&share.path).is_dir() {
        return Err(ApiError::offline());
    }
    if !share.writable {
        return Err(ApiError::read_only());
    }

    let device = paths::safe_device_name(&device_name);
    let file_name = paths::safe_filename(&filename)?;
    let rel_dir = format!(
        "{}/{}/{}/{}",
        folder.trim_matches('/'),
        device,
        taken.format("%Y"),
        taken.format("%m")
    );
    let dir = paths::resolve_in_share(Path::new(&share.path), &rel_dir, false)?;
    std::fs::create_dir_all(&dir.absolute)?;
    let (stored_name, mut file, dest) = paths::allocate_new_file(&dir.absolute, &file_name)?;
    if let Err(err) = std::io::Write::write_all(&mut file, &bytes) {
        let _ = std::fs::remove_file(&dest);
        return Err(err.into());
    }
    let relative = paths::join_rel(&dir.relative, &stored_name);
    let size = bytes.len() as i64;
    let inserted = state.with_conn(|conn| {
        db::insert_asset(
            conn,
            &db::NewAsset {
                device_id: &device_id,
                device_name: &device_name,
                asset_id: &asset_id,
                filename: &file_name,
                size,
                taken_at: &taken.to_rfc3339_opts(chrono::SecondsFormat::Secs, true),
                relative_path: &relative,
                share_id: share.id,
                created_at: &db::now_rfc3339(),
            },
        )
    });
    match inserted {
        Ok(AssetInsert::Created) => Ok((
            StatusCode::CREATED,
            Json(StoredOut {
                stored: true,
                skipped: false,
                path: relative,
            }),
        )),
        Ok(AssetInsert::Duplicate) => {
            let _ = std::fs::remove_file(&dest);
            let existing = state
                .with_conn(|conn| db::asset_path(conn, &device_id, &asset_id))?
                .unwrap_or(relative);
            Ok((
                StatusCode::OK,
                Json(StoredOut {
                    stored: false,
                    skipped: true,
                    path: existing,
                }),
            ))
        }
        Err(err) => {
            let _ = std::fs::remove_file(&dest);
            Err(err)
        }
    }
}
