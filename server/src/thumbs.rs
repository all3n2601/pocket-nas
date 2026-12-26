//! Small image thumbnails for file grids and lists.
//!
//! `GET /api/v1/shares/{id}/thumb?path=...&size=256` returns a square, centre-cropped
//! JPEG (or lossless WebP when the picture has transparency) instead of the full-size
//! original. The request goes through the same login, share and path-jail checks as a
//! download. Decoding runs on the blocking pool behind a small concurrency cap, with
//! decoder limits so a decompression bomb cannot exhaust memory.
//!
//! Generated thumbnails live in `{data_dir}/thumbs/{share_id}/{key}.{jpg|webp}`, never
//! inside a share. The `key` is a SHA-256 of the share, relative path, source modified
//! time, source size and requested size, so an edited file gets a new thumbnail. Cache
//! files are only ever looked up by that key and are never served by a client path. The
//! cache is capped at [`MAX_CACHE_BYTES`]; the least recently used files go first.

use std::fs::File;
use std::io::{BufReader, Cursor};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use axum::body::Body;
use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::response::Response;
use chrono::{DateTime, Utc};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::webp::WebPEncoder;
use image::imageops::FilterType;
use image::{
    DynamicImage, ExtendedColorType, ImageDecoder, ImageEncoder, ImageError, ImageReader, Limits,
};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use tokio::sync::Semaphore;

use crate::error::ApiError;
use crate::{auth, files, paths, AppState};

/// Edge lengths a client may ask for. Anything else is a `400`.
pub const ALLOWED_SIZES: [u32; 3] = [128, 256, 512];
pub const DEFAULT_SIZE: u32 = 256;
/// Source files above this size are not decoded (`413`).
pub const MAX_SOURCE_BYTES: u64 = 64 * 1024 * 1024;
/// Cap on memory a single decode may use, and so on decoded pixels (`413`).
pub const MAX_DECODE_BYTES: u64 = 384 * 1024 * 1024;
/// Widest or tallest picture that is decoded.
pub const MAX_DIMENSION: u32 = 20_000;
/// Cap on the total size of cached thumbnails. Least recently used files go first.
pub const MAX_CACHE_BYTES: u64 = 512 * 1024 * 1024;
/// Thumbnails decoded at the same time, across the whole process.
const MAX_CONCURRENT_DECODES: usize = 2;
const JPEG_QUALITY: u8 = 80;
/// `Cache-Control` for thumbnails: the browser may reuse one for an hour, then revalidates with the `ETag`.
const CACHE_CONTROL: &str = "private, max-age=3600";
/// Bump when the output changes, so old cached thumbnails are not reused.
const KEY_VERSION: &[u8] = b"thumb-v1";
/// Run a cache sweep after this many new bytes have been written.
const SWEEP_EVERY_BYTES: u64 = 4 * 1024 * 1024;
const STALE_PARTIAL_AGE: Duration = Duration::from_secs(60 * 60);

static DECODE_SLOTS: Semaphore = Semaphore::const_new(MAX_CONCURRENT_DECODES);
static WRITTEN_SINCE_SWEEP: AtomicU64 = AtomicU64::new(0);
static SWEPT_ONCE: AtomicBool = AtomicBool::new(false);
static SWEEP_LOCK: Mutex<()> = Mutex::new(());
static PARTIAL_COUNTER: AtomicU64 = AtomicU64::new(0);

#[derive(Debug, Deserialize)]
pub struct ThumbQuery {
    path: Option<String>,
    size: Option<String>,
    // `v` is accepted and ignored: clients put the file's modified time in it to bust their own caches.
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum Format {
    Jpeg,
    Webp,
}

impl Format {
    fn ext(self) -> &'static str {
        match self {
            Format::Jpeg => "jpg",
            Format::Webp => "webp",
        }
    }

    fn content_type(self) -> &'static str {
        match self {
            Format::Jpeg => "image/jpeg",
            Format::Webp => "image/webp",
        }
    }
}

pub async fn get(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<ThumbQuery>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    let share_id = files::parse_share_id(&id)?;
    let size = parse_size(query.size.as_deref())?;
    let share = state.open_share(share_id, false)?;
    let rel = query
        .path
        .ok_or_else(|| ApiError::bad("path is required"))?;
    if rel.is_empty() {
        return Err(ApiError::bad("not a file"));
    }
    let resolved = paths::resolve_existing_file(Path::new(&share.path), &rel)?;
    if !is_thumbable_name(&resolved.relative) {
        return Err(unsupported());
    }
    let meta = tokio::fs::metadata(&resolved.absolute).await?;
    if meta.len() > MAX_SOURCE_BYTES {
        return Err(too_large());
    }
    let modified = meta.modified().unwrap_or(UNIX_EPOCH);
    let key = cache_key(
        share_id,
        &share.path,
        &resolved.relative,
        modified,
        meta.len(),
        size,
    );
    let etag = format!("\"{}\"", &key[..32]);
    let last_modified = http_date(modified);
    if is_not_modified(&headers, &etag, modified) {
        return with_validators(
            Response::builder().status(StatusCode::NOT_MODIFIED),
            &etag,
            &last_modified,
        )
        .body(Body::empty())
        .map_err(|_| ApiError::internal());
    }

    let dir = share_cache_dir(&state.data_dir, share_id);
    let (bytes, format) = match read_cached(&dir, &key).await {
        Some(hit) => hit,
        None => {
            let permit = DECODE_SLOTS
                .acquire()
                .await
                .map_err(|_| ApiError::internal())?;
            let source = resolved.absolute.clone();
            let result =
                tokio::task::spawn_blocking(move || -> Result<(Vec<u8>, Format), ApiError> {
                    // Another request may have finished this thumbnail while this one waited.
                    if let Some(hit) = read_cached_blocking(&dir, &key) {
                        return Ok(hit);
                    }
                    let (bytes, format) = generate(&source, size)?;
                    store(&dir, &key, format, &bytes);
                    Ok((bytes, format))
                })
                .await;
            drop(permit);
            match result {
                Ok(done) => done?,
                // A decoder that panics on a hostile file is the file's fault, not the server's.
                Err(_) => return Err(undecodable()),
            }
        }
    };

    let response = with_validators(
        Response::builder().status(StatusCode::OK),
        &etag,
        &last_modified,
    )
    .header(header::CONTENT_TYPE, format.content_type())
    .header(header::CONTENT_LENGTH, bytes.len())
    .header(header::X_CONTENT_TYPE_OPTIONS, "nosniff")
    .body(Body::from(bytes))
    .map_err(|_| ApiError::internal())?;
    Ok(response)
}

fn with_validators(
    builder: axum::http::response::Builder,
    etag: &str,
    last_modified: &str,
) -> axum::http::response::Builder {
    builder
        .header(header::CACHE_CONTROL, CACHE_CONTROL)
        .header(header::ETAG, etag)
        .header(header::LAST_MODIFIED, last_modified)
}

/// Remove every cached thumbnail of a share. Called when the share is removed.
pub async fn purge_share(data_dir: &Path, share_id: i64) {
    let dir = share_cache_dir(data_dir, share_id);
    if let Err(err) = tokio::fs::remove_dir_all(&dir).await {
        if err.kind() != std::io::ErrorKind::NotFound {
            tracing::warn!(error = %err, "could not remove thumbnail cache of a deleted share");
        }
    }
}

fn unsupported() -> ApiError {
    ApiError::new(StatusCode::UNSUPPORTED_MEDIA_TYPE, "unsupported image type")
}

fn too_large() -> ApiError {
    ApiError::new(StatusCode::PAYLOAD_TOO_LARGE, "image too large")
}

fn undecodable() -> ApiError {
    ApiError::new(StatusCode::UNPROCESSABLE_ENTITY, "could not decode image")
}

/// `size` must be one of [`ALLOWED_SIZES`]; it defaults to [`DEFAULT_SIZE`].
pub(crate) fn parse_size(raw: Option<&str>) -> Result<u32, ApiError> {
    let Some(raw) = raw else {
        return Ok(DEFAULT_SIZE);
    };
    match raw.parse::<u32>() {
        Ok(size) if ALLOWED_SIZES.contains(&size) => Ok(size),
        _ => Err(ApiError::bad("size must be 128, 256 or 512")),
    }
}

/// Extensions the decoder can handle. HEIC, RAW, SVG and the rest keep their type icon.
pub(crate) fn is_thumbable_name(name: &str) -> bool {
    let Some((stem, ext)) = name.rsplit_once('.') else {
        return false;
    };
    !stem.is_empty()
        && matches!(
            ext.to_ascii_lowercase().as_str(),
            "jpg" | "jpeg" | "png" | "gif" | "webp" | "bmp"
        )
}

pub(crate) fn cache_key(
    share_id: i64,
    share_root: &str,
    relative: &str,
    modified: SystemTime,
    len: u64,
    size: u32,
) -> String {
    let mut hasher = Sha256::new();
    hasher.update(share_id.to_le_bytes());
    hasher.update(share_root.as_bytes());
    hasher.update(b"\0");
    hasher.update(relative.as_bytes());
    hasher.update(b"\0");
    hasher.update(len.to_le_bytes());
    if let Ok(dur) = modified.duration_since(UNIX_EPOCH) {
        hasher.update(dur.as_secs().to_le_bytes());
        hasher.update(dur.subsec_nanos().to_le_bytes());
    }
    hasher.update(size.to_le_bytes());
    hasher.update(KEY_VERSION);
    hex::encode(hasher.finalize())
}

fn share_cache_dir(data_dir: &Path, share_id: i64) -> PathBuf {
    data_dir.join("thumbs").join(share_id.to_string())
}

fn http_date(time: SystemTime) -> String {
    let date: DateTime<Utc> = time.into();
    date.format("%a, %d %b %Y %H:%M:%S GMT").to_string()
}

/// `If-None-Match` wins when present; otherwise `If-Modified-Since` is compared by whole seconds.
fn is_not_modified(headers: &HeaderMap, etag: &str, modified: SystemTime) -> bool {
    if let Some(value) = headers
        .get(header::IF_NONE_MATCH)
        .and_then(|v| v.to_str().ok())
    {
        let weak_free = |tag: &str| tag.trim().trim_start_matches("W/").to_string();
        return value.trim() == "*" || value.split(',').any(|tag| weak_free(tag) == etag);
    }
    let Some(since) = headers
        .get(header::IF_MODIFIED_SINCE)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| DateTime::parse_from_rfc2822(v).ok())
    else {
        return false;
    };
    let secs = modified
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    secs <= since.timestamp()
}

async fn read_cached(dir: &Path, key: &str) -> Option<(Vec<u8>, Format)> {
    for format in [Format::Jpeg, Format::Webp] {
        let path = dir.join(format!("{key}.{}", format.ext()));
        if let Ok(bytes) = tokio::fs::read(&path).await {
            if !bytes.is_empty() {
                touch(&path);
                return Some((bytes, format));
            }
        }
    }
    None
}

fn read_cached_blocking(dir: &Path, key: &str) -> Option<(Vec<u8>, Format)> {
    for format in [Format::Jpeg, Format::Webp] {
        let path = dir.join(format!("{key}.{}", format.ext()));
        if let Ok(bytes) = std::fs::read(&path) {
            if !bytes.is_empty() {
                touch(&path);
                return Some((bytes, format));
            }
        }
    }
    None
}

/// Mark a cache file as just used, so eviction treats it as recent.
fn touch(path: &Path) {
    if let Ok(file) = std::fs::OpenOptions::new().write(true).open(path) {
        let _ = file.set_modified(SystemTime::now());
    }
}

/// Write a thumbnail to the cache, then trim the cache now and then. A failure here only
/// costs a regeneration next time, so it is logged and not returned.
fn store(dir: &Path, key: &str, format: Format, bytes: &[u8]) {
    if let Err(err) = write_atomic(dir, key, format, bytes) {
        tracing::warn!(error = %err, "could not write thumbnail cache");
        return;
    }
    let written =
        WRITTEN_SINCE_SWEEP.fetch_add(bytes.len() as u64, Ordering::Relaxed) + bytes.len() as u64;
    let first = !SWEPT_ONCE.swap(true, Ordering::Relaxed);
    if first || written >= SWEEP_EVERY_BYTES {
        if let Some(root) = dir.parent() {
            if let Ok(_guard) = SWEEP_LOCK.try_lock() {
                WRITTEN_SINCE_SWEEP.store(0, Ordering::Relaxed);
                evict_to_cap(root, MAX_CACHE_BYTES);
            }
        }
    }
}

fn write_atomic(dir: &Path, key: &str, format: Format, bytes: &[u8]) -> std::io::Result<()> {
    std::fs::create_dir_all(dir)?;
    let partial = dir.join(format!(
        "{key}.{}.part",
        PARTIAL_COUNTER.fetch_add(1, Ordering::Relaxed)
    ));
    if let Err(err) = std::fs::write(&partial, bytes) {
        let _ = std::fs::remove_file(&partial);
        return Err(err);
    }
    let target = dir.join(format!("{key}.{}", format.ext()));
    std::fs::rename(&partial, target).inspect_err(|_| {
        let _ = std::fs::remove_file(&partial);
    })
}

/// Delete the least recently used thumbnails under `root` (`thumbs/{share}/{key}.ext`)
/// until the total is at most `cap`, and remove stale partial files.
pub(crate) fn evict_to_cap(root: &Path, cap: u64) {
    let now = SystemTime::now();
    let mut files: Vec<(SystemTime, u64, PathBuf)> = Vec::new();
    let mut total = 0u64;
    let Ok(shares) = std::fs::read_dir(root) else {
        return;
    };
    for share in shares.flatten() {
        if !share.file_type().map(|t| t.is_dir()).unwrap_or(false) {
            continue;
        }
        let Ok(entries) = std::fs::read_dir(share.path()) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            let Ok(meta) = entry.metadata() else {
                continue;
            };
            if !meta.is_file() {
                continue;
            }
            let modified = meta.modified().unwrap_or(UNIX_EPOCH);
            let name = entry.file_name();
            let name = name.to_string_lossy();
            if name.ends_with(".part") {
                if now
                    .duration_since(modified)
                    .map(|age| age > STALE_PARTIAL_AGE)
                    .unwrap_or(false)
                {
                    let _ = std::fs::remove_file(&path);
                }
                continue;
            }
            if !(name.ends_with(".jpg") || name.ends_with(".webp")) {
                continue;
            }
            total = total.saturating_add(meta.len());
            files.push((modified, meta.len(), path));
        }
    }
    if total <= cap {
        return;
    }
    files.sort_by_key(|(modified, _, _)| *modified);
    for (_, len, path) in files {
        if total <= cap {
            break;
        }
        if std::fs::remove_file(&path).is_ok() {
            total = total.saturating_sub(len);
        }
    }
}

/// Decode `source` within the limits and make a `size`×`size` thumbnail of it.
pub(crate) fn generate(source: &Path, size: u32) -> Result<(Vec<u8>, Format), ApiError> {
    let file = File::open(source)?;
    let reader = BufReader::new(file);
    let mut reader = ImageReader::new(reader)
        .with_guessed_format()
        .map_err(|_| undecodable())?;
    let mut limits = Limits::default();
    limits.max_image_width = Some(MAX_DIMENSION);
    limits.max_image_height = Some(MAX_DIMENSION);
    limits.max_alloc = Some(MAX_DECODE_BYTES);
    reader.limits(limits);
    let mut decoder = reader.into_decoder().map_err(map_image_error)?;
    if decoder.total_bytes() > MAX_DECODE_BYTES {
        return Err(too_large());
    }
    let orientation = decoder
        .orientation()
        .unwrap_or(image::metadata::Orientation::NoTransforms);
    let decoded = DynamicImage::from_decoder(decoder).map_err(map_image_error)?;
    let mut thumb = square_thumbnail(decoded, size);
    // Turning the small picture is far cheaper than turning the original. A centred square
    // crop commutes with rotating and flipping, so the order does not change the result.
    thumb.apply_orientation(orientation);
    encode(&thumb).map_err(map_image_error)
}

/// Centre-crop to a square and shrink it to at most `size` pixels. Never enlarges.
fn square_thumbnail(image: DynamicImage, size: u32) -> DynamicImage {
    let (width, height) = (image.width(), image.height());
    let side = width.min(height);
    if side > size {
        image.resize_to_fill(size, size, FilterType::Triangle)
    } else {
        image.crop_imm((width - side) / 2, (height - side) / 2, side, side)
    }
}

fn encode(image: &DynamicImage) -> Result<(Vec<u8>, Format), ImageError> {
    let mut out = Vec::new();
    if has_transparency(image) {
        let rgba = image.to_rgba8();
        WebPEncoder::new_lossless(Cursor::new(&mut out)).write_image(
            rgba.as_raw(),
            rgba.width(),
            rgba.height(),
            ExtendedColorType::Rgba8,
        )?;
        Ok((out, Format::Webp))
    } else {
        let rgb = image.to_rgb8();
        JpegEncoder::new_with_quality(&mut out, JPEG_QUALITY).write_image(
            rgb.as_raw(),
            rgb.width(),
            rgb.height(),
            ExtendedColorType::Rgb8,
        )?;
        Ok((out, Format::Jpeg))
    }
}

fn has_transparency(image: &DynamicImage) -> bool {
    image.color().has_alpha() && image.to_rgba8().pixels().any(|px| px.0[3] != 255)
}

fn map_image_error(err: ImageError) -> ApiError {
    tracing::debug!(error = %err, "thumbnail decode failed");
    match err {
        ImageError::Unsupported(_) => unsupported(),
        ImageError::Limits(_) => too_large(),
        _ => undecodable(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;
    use image::{ImageFormat, Rgb, RgbImage, Rgba, RgbaImage};

    fn jpeg_bytes(width: u32, height: u32, pixel: impl Fn(u32, u32) -> [u8; 3]) -> Vec<u8> {
        let img = RgbImage::from_fn(width, height, |x, y| Rgb(pixel(x, y)));
        let mut out = Vec::new();
        JpegEncoder::new_with_quality(&mut out, 95)
            .write_image(img.as_raw(), width, height, ExtendedColorType::Rgb8)
            .unwrap();
        out
    }

    /// Splice an Exif APP1 segment carrying only an Orientation tag in after the SOI marker.
    fn with_exif_orientation(jpeg: &[u8], orientation: u16) -> Vec<u8> {
        let mut exif: Vec<u8> = b"Exif\0\0MM\0\x2a\0\0\0\x08".to_vec();
        exif.extend_from_slice(&[0, 1]); // one IFD entry
        exif.extend_from_slice(&[0x01, 0x12, 0, 3, 0, 0, 0, 1]); // Orientation, SHORT, count 1
        exif.extend_from_slice(&orientation.to_be_bytes());
        exif.extend_from_slice(&[0, 0]);
        exif.extend_from_slice(&[0, 0, 0, 0]); // no next IFD
        let mut out = vec![0xFF, 0xD8, 0xFF, 0xE1];
        out.extend_from_slice(&((exif.len() + 2) as u16).to_be_bytes());
        out.extend_from_slice(&exif);
        out.extend_from_slice(&jpeg[2..]);
        out
    }

    #[test]
    fn size_defaults_and_validates() {
        assert_eq!(parse_size(None).unwrap(), 256);
        assert_eq!(parse_size(Some("128")).unwrap(), 128);
        assert_eq!(parse_size(Some("512")).unwrap(), 512);
        for bad in [
            "0",
            "64",
            "300",
            "1024",
            "-1",
            "abc",
            "",
            "256px",
            "99999999999",
        ] {
            assert_eq!(
                parse_size(Some(bad)).unwrap_err().status,
                StatusCode::BAD_REQUEST,
                "{bad}"
            );
        }
    }

    #[test]
    fn only_decodable_extensions_are_thumbable() {
        for name in ["a.jpg", "a.JPEG", "dir/a.png", "x.gif", "x.webp", "x.bmp"] {
            assert!(is_thumbable_name(name), "{name}");
        }
        for name in [
            "a.heic",
            "a.svg",
            "a.cr2",
            "a.txt",
            "jpg",
            ".jpg",
            "a.jpg.exe",
            "a",
        ] {
            assert!(!is_thumbable_name(name), "{name}");
        }
    }

    #[test]
    fn cache_key_changes_with_every_input() {
        let t = UNIX_EPOCH + Duration::from_secs(1_700_000_000);
        let base = cache_key(1, "/s", "a/b.jpg", t, 100, 256);
        assert_eq!(base, cache_key(1, "/s", "a/b.jpg", t, 100, 256));
        assert_eq!(base.len(), 64);
        assert_ne!(base, cache_key(2, "/s", "a/b.jpg", t, 100, 256));
        assert_ne!(base, cache_key(1, "/other", "a/b.jpg", t, 100, 256));
        assert_ne!(base, cache_key(1, "/s", "a/c.jpg", t, 100, 256));
        assert_ne!(
            base,
            cache_key(1, "/s", "a/b.jpg", t + Duration::from_secs(1), 100, 256)
        );
        assert_ne!(
            base,
            cache_key(1, "/s", "a/b.jpg", t + Duration::from_nanos(1), 100, 256)
        );
        assert_ne!(base, cache_key(1, "/s", "a/b.jpg", t, 101, 256));
        assert_ne!(base, cache_key(1, "/s", "a/b.jpg", t, 100, 128));
        // A path boundary cannot be shifted to make two files collide.
        assert_ne!(
            cache_key(1, "/s", "ab/c", t, 1, 128),
            cache_key(1, "/s", "a/bc", t, 1, 128)
        );
        assert_ne!(
            cache_key(1, "/sa", "b", t, 1, 128),
            cache_key(1, "/s", "ab", t, 1, 128)
        );
    }

    #[test]
    fn conditional_headers() {
        let t = UNIX_EPOCH + Duration::from_secs(1_700_000_000);
        let etag = "\"abc\"";
        let mut h = HeaderMap::new();
        assert!(!is_not_modified(&h, etag, t));
        h.insert(header::IF_NONE_MATCH, HeaderValue::from_static("\"abc\""));
        assert!(is_not_modified(&h, etag, t));
        h.insert(
            header::IF_NONE_MATCH,
            HeaderValue::from_static("W/\"abc\", \"zzz\""),
        );
        assert!(is_not_modified(&h, etag, t));
        h.insert(header::IF_NONE_MATCH, HeaderValue::from_static("\"other\""));
        assert!(!is_not_modified(&h, etag, t));
        h.insert(header::IF_NONE_MATCH, HeaderValue::from_static("*"));
        assert!(is_not_modified(&h, etag, t));

        let mut h = HeaderMap::new();
        h.insert(
            header::IF_MODIFIED_SINCE,
            HeaderValue::from_str(&http_date(t)).unwrap(),
        );
        assert!(is_not_modified(&h, etag, t));
        assert!(!is_not_modified(&h, etag, t + Duration::from_secs(5)));
        h.insert(
            header::IF_MODIFIED_SINCE,
            HeaderValue::from_static("garbage"),
        );
        assert!(!is_not_modified(&h, etag, t));
    }

    #[test]
    fn http_date_is_imf_fixdate() {
        assert_eq!(http_date(UNIX_EPOCH), "Thu, 01 Jan 1970 00:00:00 GMT");
    }

    #[test]
    fn generates_a_square_thumbnail_without_enlarging() {
        let dir = tempfile::tempdir().unwrap();
        let big = dir.path().join("big.jpg");
        std::fs::write(&big, jpeg_bytes(800, 600, |x, _| [(x / 4) as u8, 80, 80])).unwrap();
        let (bytes, format) = generate(&big, 128).unwrap();
        assert_eq!(format, Format::Jpeg);
        let out = image::load_from_memory_with_format(&bytes, ImageFormat::Jpeg).unwrap();
        assert_eq!((out.width(), out.height()), (128, 128));

        let small = dir.path().join("small.jpg");
        std::fs::write(&small, jpeg_bytes(100, 60, |_, _| [10, 20, 30])).unwrap();
        let (bytes, _) = generate(&small, 512).unwrap();
        let out = image::load_from_memory(&bytes).unwrap();
        assert_eq!((out.width(), out.height()), (60, 60));
    }

    #[test]
    fn exif_orientation_is_applied() {
        // Left half red, right half blue. Orientation 6 means "rotate 90° clockwise to
        // display", so the red half ends up on top.
        let raw = jpeg_bytes(
            64,
            32,
            |x, _| if x < 32 { [255, 0, 0] } else { [0, 0, 255] },
        );
        let dir = tempfile::tempdir().unwrap();
        let plain = dir.path().join("plain.jpg");
        std::fs::write(&plain, &raw).unwrap();
        let rotated = dir.path().join("rotated.jpg");
        std::fs::write(&rotated, with_exif_orientation(&raw, 6)).unwrap();

        let (bytes, _) = generate(&plain, 128).unwrap();
        let out = image::load_from_memory(&bytes).unwrap().to_rgb8();
        assert!(
            out.get_pixel(2, 16).0[0] > 200,
            "left stays red without Exif"
        );
        assert!(
            out.get_pixel(29, 16).0[2] > 200,
            "right stays blue without Exif"
        );

        let (bytes, _) = generate(&rotated, 128).unwrap();
        let out = image::load_from_memory(&bytes).unwrap().to_rgb8();
        assert_eq!((out.width(), out.height()), (32, 32));
        assert!(out.get_pixel(16, 2).0[0] > 200, "top is red after rotating");
        assert!(
            out.get_pixel(16, 29).0[2] > 200,
            "bottom is blue after rotating"
        );
    }

    #[test]
    fn transparent_png_keeps_alpha_as_webp_and_opaque_png_becomes_jpeg() {
        let dir = tempfile::tempdir().unwrap();
        let clear = dir.path().join("clear.png");
        RgbaImage::from_fn(40, 40, |x, _| {
            Rgba([255, 0, 0, if x < 20 { 0 } else { 255 }])
        })
        .save(&clear)
        .unwrap();
        let (bytes, format) = generate(&clear, 128).unwrap();
        assert_eq!(format, Format::Webp);
        let out = image::load_from_memory_with_format(&bytes, ImageFormat::WebP)
            .unwrap()
            .to_rgba8();
        assert_eq!(out.get_pixel(2, 2).0[3], 0);
        assert_eq!(out.get_pixel(38, 2).0[3], 255);

        let solid = dir.path().join("solid.png");
        RgbaImage::from_pixel(40, 40, Rgba([1, 2, 3, 255]))
            .save(&solid)
            .unwrap();
        assert_eq!(generate(&solid, 128).unwrap().1, Format::Jpeg);
    }

    #[test]
    fn undecodable_files_map_to_client_statuses() {
        let dir = tempfile::tempdir().unwrap();
        let junk = dir.path().join("junk.jpg");
        std::fs::write(&junk, b"definitely not a jpeg").unwrap();
        assert_eq!(
            generate(&junk, 128).unwrap_err().status,
            StatusCode::UNSUPPORTED_MEDIA_TYPE
        );

        let cut = dir.path().join("cut.jpg");
        let good = jpeg_bytes(64, 64, |x, y| [x as u8, y as u8, 0]);
        std::fs::write(&cut, &good[..good.len() / 2]).unwrap();
        let status = generate(&cut, 128).map(|_| ()).unwrap_err().status;
        assert!(
            status == StatusCode::UNPROCESSABLE_ENTITY
                || status == StatusCode::UNSUPPORTED_MEDIA_TYPE,
            "{status}"
        );

        let empty = dir.path().join("empty.png");
        std::fs::write(&empty, b"").unwrap();
        assert_ne!(
            generate(&empty, 128).unwrap_err().status,
            StatusCode::INTERNAL_SERVER_ERROR
        );
    }

    #[test]
    fn huge_dimensions_are_refused_before_decoding() {
        // A PNG header that claims 30000x30000 pixels with no pixel data.
        let mut png = Vec::new();
        png.extend_from_slice(b"\x89PNG\r\n\x1a\n");
        let mut ihdr = Vec::new();
        ihdr.extend_from_slice(&30_000u32.to_be_bytes());
        ihdr.extend_from_slice(&30_000u32.to_be_bytes());
        ihdr.extend_from_slice(&[8, 2, 0, 0, 0]);
        png.extend_from_slice(&13u32.to_be_bytes());
        png.extend_from_slice(b"IHDR");
        png.extend_from_slice(&ihdr);
        let mut crc_input = b"IHDR".to_vec();
        crc_input.extend_from_slice(&ihdr);
        png.extend_from_slice(&crc32(&crc_input).to_be_bytes());
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("bomb.png");
        std::fs::write(&path, png).unwrap();
        assert_eq!(
            generate(&path, 128).unwrap_err().status,
            StatusCode::PAYLOAD_TOO_LARGE
        );
    }

    fn crc32(data: &[u8]) -> u32 {
        let mut crc = 0xFFFF_FFFFu32;
        for byte in data {
            crc ^= u32::from(*byte);
            for _ in 0..8 {
                crc = if crc & 1 == 1 {
                    (crc >> 1) ^ 0xEDB8_8320
                } else {
                    crc >> 1
                };
            }
        }
        !crc
    }

    fn write_sized(path: &Path, bytes: usize, age_secs: u64) {
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, vec![7u8; bytes]).unwrap();
        let when = SystemTime::now() - Duration::from_secs(age_secs);
        File::options()
            .write(true)
            .open(path)
            .unwrap()
            .set_modified(when)
            .unwrap();
    }

    #[test]
    fn eviction_removes_least_recently_used_first() {
        let root = tempfile::tempdir().unwrap();
        write_sized(&root.path().join("1/old.jpg"), 100, 300);
        write_sized(&root.path().join("2/mid.webp"), 100, 200);
        write_sized(&root.path().join("1/new.jpg"), 100, 100);
        write_sized(&root.path().join("1/ignored.txt"), 1000, 500);
        evict_to_cap(root.path(), 250);
        assert!(!root.path().join("1/old.jpg").exists());
        assert!(root.path().join("2/mid.webp").exists());
        assert!(root.path().join("1/new.jpg").exists());
        assert!(root.path().join("1/ignored.txt").exists());
        evict_to_cap(root.path(), 100);
        assert!(!root.path().join("2/mid.webp").exists());
        assert!(root.path().join("1/new.jpg").exists());
        evict_to_cap(root.path(), u64::MAX);
        assert!(root.path().join("1/new.jpg").exists());
    }

    #[test]
    fn eviction_drops_only_stale_partials() {
        let root = tempfile::tempdir().unwrap();
        write_sized(&root.path().join("1/a.0.part"), 10, 2 * 60 * 60);
        write_sized(&root.path().join("1/b.1.part"), 10, 5);
        evict_to_cap(root.path(), u64::MAX);
        assert!(!root.path().join("1/a.0.part").exists());
        assert!(root.path().join("1/b.1.part").exists());
    }

    #[test]
    fn store_then_read_round_trips_and_leaves_no_partial() {
        let root = tempfile::tempdir().unwrap();
        let dir = root.path().join("thumbs/9");
        store(&dir, "abc", Format::Jpeg, b"jpegbytes");
        let (bytes, format) = read_cached_blocking(&dir, "abc").unwrap();
        assert_eq!(
            (bytes.as_slice(), format),
            (b"jpegbytes".as_slice(), Format::Jpeg)
        );
        assert!(read_cached_blocking(&dir, "missing").is_none());
        let names: Vec<_> = std::fs::read_dir(&dir)
            .unwrap()
            .flatten()
            .map(|e| e.file_name())
            .collect();
        assert_eq!(names.len(), 1);
    }
}
