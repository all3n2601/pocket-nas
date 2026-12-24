//! Optional video conversion for formats browsers and the app cannot play directly.
//!
//! `ffmpeg` is found on `PATH` or through `POCKET_NAS_FFMPEG`. When it is missing every
//! client keeps the old download-only behaviour and [`capabilities`] reports
//! `video_transcoding: false`. H.264/AAC streams are remuxed (no re-encoding);
//! everything else (HEVC, AVI codecs, other audio) is transcoded to H.264/AAC in an
//! MP4 with the index at the front, so plain HTTP Range requests can seek it.
//!
//! Converted files live in `{data_dir}/transcode/`, never inside a share, and the cache
//! is capped and evicted least-recently-used first. Only a few conversions run at once.

use std::collections::HashMap;
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::Response;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tokio::sync::Semaphore;

use crate::error::ApiError;
use crate::files::{parse_share_id, serve_file};
use crate::paths;
use crate::{auth, AppState};

/// Cap on the total size of cached conversions. The file currently being served is
/// never evicted; if it alone exceeds the cap it is kept until something else needs room.
pub const MAX_CACHE_BYTES: u64 = 4 * 1024 * 1024 * 1024;
/// Conversions (including codec probes) allowed to run at the same time.
pub const MAX_CONCURRENT_CONVERSIONS: usize = 2;
const STALE_PARTIAL_AGE: Duration = Duration::from_secs(60 * 60);

pub struct TranscodeRuntime {
    ffmpeg: Option<PathBuf>,
    permits: Arc<Semaphore>,
    /// One lock per cache key so two requests for the same video convert it once.
    key_locks: std::sync::Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
}

impl TranscodeRuntime {
    pub fn new(ffmpeg: Option<PathBuf>) -> Self {
        Self {
            ffmpeg,
            permits: Arc::new(Semaphore::new(MAX_CONCURRENT_CONVERSIONS)),
            key_locks: std::sync::Mutex::new(HashMap::new()),
        }
    }

    pub fn available(&self) -> bool {
        self.ffmpeg.is_some()
    }

    fn key_lock(&self, key: &str) -> Arc<tokio::sync::Mutex<()>> {
        let mut locks = self.key_locks.lock().unwrap_or_else(|e| e.into_inner());
        locks
            .entry(key.to_string())
            .or_insert_with(|| Arc::new(tokio::sync::Mutex::new(())))
            .clone()
    }
}

/// Find `ffmpeg`: `POCKET_NAS_FFMPEG` when set and non-empty, otherwise the first
/// executable named `ffmpeg` on `PATH`. A configured path that does not exist means no
/// conversion, not a fallback to some other binary.
pub fn resolve_ffmpeg() -> Option<PathBuf> {
    if let Ok(raw) = std::env::var("POCKET_NAS_FFMPEG") {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            let path = PathBuf::from(trimmed);
            return path.is_file().then_some(path);
        }
    }
    let path_var = std::env::var_os("PATH")?;
    let names: &[&str] = if cfg!(windows) {
        &["ffmpeg.exe", "ffmpeg"]
    } else {
        &["ffmpeg"]
    };
    for dir in std::env::split_paths(&path_var) {
        for name in names {
            let candidate = dir.join(name);
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

#[derive(Deserialize)]
pub struct StreamQuery {
    path: Option<String>,
}

/// `GET /api/v1/system/capabilities`
pub async fn capabilities(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    Ok(Json(json!({
        "video_transcoding": state.transcode.available(),
    })))
}

/// `GET /api/v1/shares/{id}/stream?path=`
///
/// Same login, share and path-jail checks as `/download`. Returns a playable, seekable
/// MP4 (`video/mp4`, inline) from the cache, creating it with ffmpeg when needed. Runs
/// the same Range rules as a download on the converted file.
pub async fn stream(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<StreamQuery>,
) -> Result<Response, ApiError> {
    auth::require(&state, &headers)?;
    let share = state.open_share(parse_share_id(&id)?, false)?;
    let rel = query.path.ok_or_else(|| ApiError::bad("path is required"))?;
    if rel.is_empty() {
        return Err(ApiError::bad("not a file"));
    }
    let resolved = paths::resolve_existing_file(Path::new(&share.path), &rel)?;
    let output = ensure_cached(&state, &resolved.absolute).await?;
    let filename = resolved
        .relative
        .rsplit('/')
        .next()
        .unwrap_or("video")
        .to_string();
    serve_file(&output, &filename, "video/mp4", true, &headers).await
}

fn unavailable() -> ApiError {
    ApiError::new(StatusCode::SERVICE_UNAVAILABLE, "video conversion is not available")
}

fn conversion_failed() -> ApiError {
    ApiError::new(StatusCode::UNPROCESSABLE_ENTITY, "could not convert video")
}

/// Return the cached MP4 for `input`, converting it first when it is missing or stale.
pub async fn ensure_cached(state: &AppState, input: &Path) -> Result<PathBuf, ApiError> {
    let ffmpeg = state.transcode.ffmpeg.clone().ok_or_else(unavailable)?;
    let meta = tokio::fs::metadata(input).await?;
    let key = cache_key(input, &meta);
    let dir = state.data_dir.join("transcode");
    tokio::fs::create_dir_all(&dir).await?;
    let output = dir.join(format!("{key}.mp4"));

    if cached_file_ready(&output).await {
        touch_cached(&output);
        return Ok(output);
    }

    let key_lock = state.transcode.key_lock(&key);
    let _key_guard = key_lock.lock().await;
    if cached_file_ready(&output).await {
        touch_cached(&output);
        return Ok(output);
    }

    let _permit = state
        .transcode
        .permits
        .acquire()
        .await
        .map_err(|_| ApiError::internal())?;
    let temp = dir.join(format!("{key}.part"));
    let mut guard = RemoveOnDrop(Some(temp.clone()));
    run_conversion(&ffmpeg, input, &temp).await?;
    let produced = tokio::fs::metadata(&temp).await.map(|m| m.len()).unwrap_or(0);
    if produced == 0 {
        return Err(conversion_failed());
    }
    tokio::fs::rename(&temp, &output).await?;
    guard.0 = None;
    cleanup_cache(&dir, &output, MAX_CACHE_BYTES);
    Ok(output)
}

async fn cached_file_ready(path: &Path) -> bool {
    match tokio::fs::metadata(path).await {
        Ok(meta) => meta.is_file() && meta.len() > 0,
        Err(_) => false,
    }
}

fn touch_cached(path: &Path) {
    if let Ok(file) = std::fs::OpenOptions::new().write(true).open(path) {
        let _ = file.set_modified(SystemTime::now());
    }
}

struct RemoveOnDrop(Option<PathBuf>);

impl Drop for RemoveOnDrop {
    fn drop(&mut self) {
        if let Some(path) = self.0.take() {
            let _ = std::fs::remove_file(path);
        }
    }
}

fn cache_key(input: &Path, meta: &std::fs::Metadata) -> String {
    let mut hasher = Sha256::new();
    hasher.update(input.to_string_lossy().as_bytes());
    hasher.update(b"\0");
    hasher.update(meta.len().to_le_bytes());
    if let Ok(modified) = meta.modified() {
        if let Ok(dur) = modified.duration_since(UNIX_EPOCH) {
            hasher.update(dur.as_secs().to_le_bytes());
            hasher.update(dur.subsec_nanos().to_le_bytes());
        }
    }
    hasher.update(b"transcode-v1");
    hex::encode(hasher.finalize())
}

/// Codecs of the first video and first audio stream, lowercased.
fn parse_codecs(stderr: &str) -> Option<(String, Option<String>)> {
    let mut video = None;
    let mut audio = None;
    for line in stderr.lines() {
        let line = line.trim();
        if video.is_none() {
            if let Some(idx) = line.find("Video: ") {
                if let Some(token) = codec_token(&line[idx + "Video: ".len()..]) {
                    video = Some(token);
                }
            }
        }
        if audio.is_none() {
            if let Some(idx) = line.find("Audio: ") {
                if let Some(token) = codec_token(&line[idx + "Audio: ".len()..]) {
                    audio = Some(token);
                }
            }
        }
    }
    video.map(|v| (v, audio))
}

fn codec_token(rest: &str) -> Option<String> {
    let token: String = rest
        .chars()
        .take_while(|ch| !ch.is_whitespace() && *ch != ',' && *ch != '(')
        .collect();
    if token.is_empty() {
        None
    } else {
        Some(token.to_ascii_lowercase())
    }
}

/// Input hardening for ffmpeg. A user-supplied file is untrusted: without these, a text
/// file named `.mkv` could be read as a playlist (HLS, concat) that makes ffmpeg open other
/// local files or network URLs. Only plain local files and real container demuxers are allowed.
const INPUT_HARDENING: [&str; 4] = [
    "-protocol_whitelist",
    "file",
    "-format_whitelist",
    "matroska,webm,avi,mov,mp4,m4a,3gp,3g2,mj2,mpegts,flv,asf,ogg",
];

async fn probe_codecs(ffmpeg: &Path, input: &Path) -> Option<(String, Option<String>)> {
    let mut cmd = tokio::process::Command::new(ffmpeg);
    cmd.arg("-hide_banner")
        .arg("-nostdin")
        .args(INPUT_HARDENING)
        .arg("-i")
        .arg(input)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    let output = cmd.output().await.ok()?;
    let stderr = String::from_utf8_lossy(&output.stderr);
    parse_codecs(&stderr)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum AudioPlan {
    None,
    Copy,
    Transcode,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct ConversionPlan {
    copy_video: bool,
    audio: AudioPlan,
}

/// Pick copy for codecs the browsers already play (H.264 video, AAC audio) and
/// re-encode everything else. Unknown codecs are treated as unsafe to copy.
fn conversion_plan(codecs: Option<&(String, Option<String>)>) -> ConversionPlan {
    match codecs {
        Some((video, audio)) => ConversionPlan {
            copy_video: video == "h264",
            audio: match audio.as_deref() {
                None => AudioPlan::None,
                Some("aac") => AudioPlan::Copy,
                Some(_) => AudioPlan::Transcode,
            },
        },
        // Codecs unknown: convert both streams; the optional audio map tolerates no audio.
        None => ConversionPlan {
            copy_video: false,
            audio: AudioPlan::Transcode,
        },
    }
}

async fn run_conversion(ffmpeg: &Path, input: &Path, output: &Path) -> Result<(), ApiError> {
    let codecs = probe_codecs(ffmpeg, input).await;
    let plan = conversion_plan(codecs.as_ref());

    let mut args: Vec<OsString> = [
        "-y",
        "-nostdin",
        "-hide_banner",
        "-loglevel",
        "error",
    ]
    .into_iter()
    .chain(INPUT_HARDENING)
    .chain(["-i"])
    .map(OsString::from)
    .collect();
    args.push(input.as_os_str().to_os_string());
    args.extend(
        [
            "-map",
            "0:v:0",
            "-map",
            "0:a:0?",
            "-map_metadata",
            "-1",
            "-sn",
            "-dn",
        ]
        .map(OsString::from),
    );
    if plan.copy_video {
        args.extend(["-c:v", "copy"].map(OsString::from));
    } else {
        args.extend(
            [
                "-c:v",
                "libx264",
                "-preset",
                "veryfast",
                "-crf",
                "23",
                "-pix_fmt",
                "yuv420p",
            ]
            .map(OsString::from),
        );
    }
    match plan.audio {
        AudioPlan::None => args.push(OsString::from("-an")),
        AudioPlan::Copy => args.extend(["-c:a", "copy"].map(OsString::from)),
        AudioPlan::Transcode => {
            args.extend(["-c:a", "aac", "-b:a", "160k"].map(OsString::from));
        }
    }
    args.extend(["-movflags", "+faststart", "-f", "mp4"].map(OsString::from));
    args.push(output.as_os_str().to_os_string());

    let mut cmd = tokio::process::Command::new(ffmpeg);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    let result = cmd.output().await.map_err(|err| {
        tracing::error!(error = %err, "failed to start ffmpeg");
        conversion_failed()
    })?;
    if !result.status.success() {
        let stderr = String::from_utf8_lossy(&result.stderr);
        let summary: String = stderr.chars().take(500).collect();
        tracing::warn!(status = ?result.status.code(), stderr = %summary, "ffmpeg conversion failed");
        return Err(conversion_failed());
    }
    Ok(())
}

/// Remove stale partials and evict the oldest conversions until the cache fits `cap`,
/// never deleting `keep` (the file about to be served).
fn cleanup_cache(dir: &Path, keep: &Path, cap: u64) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    let now = SystemTime::now();
    let mut files: Vec<(SystemTime, u64, PathBuf)> = Vec::new();
    let mut total = 0u64;
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(meta) = entry.metadata() else {
            continue;
        };
        if !meta.is_file() {
            continue;
        }
        let name = entry.file_name();
        let name = name.to_string_lossy();
        if name.ends_with(".part") {
            let modified = meta.modified().unwrap_or(now);
            if now
                .duration_since(modified)
                .map(|age| age > STALE_PARTIAL_AGE)
                .unwrap_or(false)
            {
                let _ = std::fs::remove_file(&path);
            }
            continue;
        }
        if !name.ends_with(".mp4") {
            continue;
        }
        let modified = meta.modified().unwrap_or(UNIX_EPOCH);
        total = total.saturating_add(meta.len());
        files.push((modified, meta.len(), path));
    }
    if total <= cap {
        return;
    }
    files.sort_by_key(|(modified, _, _)| *modified);
    for (_, len, path) in files {
        if total <= cap {
            break;
        }
        if path == keep {
            continue;
        }
        if std::fs::remove_file(&path).is_ok() {
            total = total.saturating_sub(len);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn write_at(path: &Path, bytes: usize, when: SystemTime) {
        std::fs::write(path, vec![0u8; bytes]).unwrap();
        let file = std::fs::OpenOptions::new().write(true).open(path).unwrap();
        file.set_modified(when).unwrap();
    }

    #[test]
    fn parse_codecs_reads_video_and_audio_tokens() {
        let sample = "\
Input #0, matroska,webm, from 'clip.mkv':
  Stream #0:0: Video: h264 (High), yuv420p(tv, progressive), 1280x720, 24 fps
  Stream #0:1: Audio: aac (LC), 48000 Hz, stereo, fltp
";
        assert_eq!(
            parse_codecs(sample),
            Some(("h264".to_string(), Some("aac".to_string())))
        );

        let avi = "\
  Stream #0:0: Video: mpeg4 (Advanced Simple Profile) (XVID), yuv420p, 640x480
  Stream #0:1: Audio: mp3, 44100 Hz, stereo, s16p
";
        assert_eq!(
            parse_codecs(avi),
            Some(("mpeg4".to_string(), Some("mp3".to_string())))
        );

        let silent = "  Stream #0:0: Video: hevc (Main 10), yuv420p10le, 1920x1080\n";
        assert_eq!(parse_codecs(silent), Some(("hevc".to_string(), None)));
        assert_eq!(parse_codecs("garbage"), None);
    }

    #[test]
    fn conversion_plan_copies_browser_safe_codecs_and_transcodes_the_rest() {
        let mkv = ("h264".to_string(), Some("aac".to_string()));
        assert_eq!(
            conversion_plan(Some(&mkv)),
            ConversionPlan { copy_video: true, audio: AudioPlan::Copy }
        );
        let hevc = ("hevc".to_string(), Some("aac".to_string()));
        assert_eq!(
            conversion_plan(Some(&hevc)),
            ConversionPlan { copy_video: false, audio: AudioPlan::Copy }
        );
        let avi = ("mpeg4".to_string(), Some("mp3".to_string()));
        assert_eq!(
            conversion_plan(Some(&avi)),
            ConversionPlan { copy_video: false, audio: AudioPlan::Transcode }
        );
        let silent = ("h264".to_string(), None);
        assert_eq!(
            conversion_plan(Some(&silent)),
            ConversionPlan { copy_video: true, audio: AudioPlan::None }
        );
        assert_eq!(
            conversion_plan(None),
            ConversionPlan { copy_video: false, audio: AudioPlan::Transcode }
        );
    }

    #[test]
    fn cleanup_evicts_oldest_first_and_keeps_the_current_file() {
        let dir = tempfile::tempdir().unwrap();
        let old = dir.path().join("old.mp4");
        let mid = dir.path().join("mid.mp4");
        let keep = dir.path().join("keep.mp4");
        let now = SystemTime::now();
        write_at(&old, 100, now - Duration::from_secs(300));
        write_at(&mid, 100, now - Duration::from_secs(200));
        write_at(&keep, 100, now - Duration::from_secs(100));
        cleanup_cache(dir.path(), &keep, 250);
        assert!(!old.exists());
        assert!(mid.exists());
        assert!(keep.exists());
    }

    #[test]
    fn cleanup_never_deletes_the_file_being_served_even_over_cap() {
        let dir = tempfile::tempdir().unwrap();
        let old = dir.path().join("old.mp4");
        let keep = dir.path().join("keep.mp4");
        let now = SystemTime::now();
        write_at(&old, 100, now - Duration::from_secs(300));
        write_at(&keep, 100, now - Duration::from_secs(200));
        cleanup_cache(dir.path(), &keep, 120);
        assert!(!old.exists());
        assert!(keep.exists());
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }

    #[test]
    fn cleanup_removes_stale_partial_files() {
        let dir = tempfile::tempdir().unwrap();
        let stale = dir.path().join("a.part");
        let fresh = dir.path().join("b.part");
        let now = SystemTime::now();
        write_at(&stale, 10, now - STALE_PARTIAL_AGE - Duration::from_secs(60));
        write_at(&fresh, 10, now);
        cleanup_cache(dir.path(), &dir.path().join("keep.mp4"), u64::MAX);
        assert!(!stale.exists());
        assert!(fresh.exists());
    }
}
