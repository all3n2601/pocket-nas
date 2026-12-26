//! Optional video conversion for formats browsers and the app cannot play directly.
//!
//! `ffmpeg` is found on `PATH` or through `POCKET_NAS_FFMPEG`. When it is missing every
//! client keeps the old download-only behaviour and [`capabilities`] reports
//! `video_transcoding: false`. H.264/AAC streams are remuxed (no re-encoding);
//! everything else (HEVC, AVI codecs, other audio) is transcoded to H.264/AAC in an
//! MP4 with the index at the front, so plain HTTP Range requests can seek it.
//!
//! A conversion is a background **job**, one per source file (the cache key). Requests
//! for the same file join the same job, only a few ffmpeg processes run at once and the
//! rest wait their turn. ffmpeg reports its progress on a pipe, which is turned into a
//! percentage and a time estimate that clients read from `convert-status`. Output goes to
//! a `.part` file that is renamed only when ffmpeg succeeded, so a half-written file is
//! never served. A job ends when it finishes, fails, is cancelled, hits the hard timeout
//! or stalls, or when nobody has asked about it for a while (a closed player).
//!
//! Converted files live in `{data_dir}/transcode/`, never inside a share, and the cache
//! is capped and evicted least-recently-used first.

use std::collections::{HashMap, VecDeque};
use std::ffi::OsString;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use axum::extract::{Path as AxumPath, Query, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::Response;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, BufReader};
use tokio::sync::{watch, Semaphore};
use tokio_util::sync::CancellationToken;

use crate::error::ApiError;
use crate::files::{parse_share_id, serve_file};
use crate::paths;
use crate::{auth, AppState};

/// Cap on the total size of cached conversions. The file currently being served is
/// never evicted; if it alone exceeds the cap it is kept until something else needs room.
pub const MAX_CACHE_BYTES: u64 = 4 * 1024 * 1024 * 1024;
/// ffmpeg conversions allowed to run at the same time; the rest wait in the queue.
pub const MAX_CONCURRENT_CONVERSIONS: usize = 2;
/// Waiting jobs allowed before new conversions are refused with `429`.
const MAX_QUEUED_JOBS: usize = 32;
/// A conversion that runs longer than this is killed.
const HARD_TIMEOUT: Duration = Duration::from_secs(6 * 60 * 60);
/// ffmpeg writes progress twice a second; this long without a line means it is stuck.
const STALL_TIMEOUT: Duration = Duration::from_secs(10 * 60);
/// A job nobody has asked about for this long (no status poll, no waiting stream request)
/// is cancelled. A client that polls every few seconds keeps it alive.
const LEASE: Duration = Duration::from_secs(120);
/// How long the codec probe may take.
const PROBE_TIMEOUT: Duration = Duration::from_secs(60);
/// How long a failed job stays visible to `convert-status`.
const FAILED_RETENTION: Duration = Duration::from_secs(10 * 60);
const STALE_PARTIAL_AGE: Duration = Duration::from_secs(60 * 60);

const MSG_UNAVAILABLE: &str = "video conversion is not available";
const MSG_NOT_VIDEO: &str = "not a video file";
const MSG_FAILED: &str = "could not convert video";
const MSG_TIMEOUT: &str = "video conversion took too long";
const MSG_STALLED: &str = "video conversion stopped making progress";

/// Extensions the convert endpoints accept. The plain `stream` route has no such filter.
const VIDEO_EXTENSIONS: &[&str] = &[
    "mkv", "avi", "mov", "mp4", "m4v", "webm", "wmv", "flv", "mpg", "mpeg", "mpe", "ts", "m2ts",
    "mts", "3gp", "3g2", "ogv", "asf", "vob", "mxf", "divx",
];

#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub max_concurrent: usize,
    pub max_queued: usize,
    pub hard_timeout: Duration,
    pub stall_timeout: Duration,
    pub lease: Duration,
}

impl Default for Limits {
    fn default() -> Self {
        Self {
            max_concurrent: MAX_CONCURRENT_CONVERSIONS,
            max_queued: MAX_QUEUED_JOBS,
            hard_timeout: HARD_TIMEOUT,
            stall_timeout: STALL_TIMEOUT,
            lease: LEASE,
        }
    }
}

/// Where a job is. `Done`, `Failed` and `Cancelled` are final.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Phase {
    Queued,
    /// `percent` is `None` while the length of the video is unknown.
    Running {
        percent: Option<u8>,
        eta_seconds: Option<u64>,
    },
    Done,
    Failed(&'static str),
    Cancelled,
}

impl Phase {
    fn is_final(&self) -> bool {
        matches!(self, Phase::Done | Phase::Failed(_) | Phase::Cancelled)
    }
}

fn status_json(state: &str, percent: Option<u8>, eta: Option<u64>, error: Option<&str>) -> Value {
    json!({ "state": state, "percent": percent, "eta_seconds": eta, "error": error })
}

fn phase_json(phase: &Phase) -> Value {
    match phase {
        Phase::Queued => status_json("queued", Some(0), None, None),
        Phase::Running {
            percent,
            eta_seconds,
        } => status_json("converting", *percent, *eta_seconds, None),
        Phase::Done => status_json("ready", Some(100), Some(0), None),
        Phase::Failed(message) => status_json("failed", None, None, Some(message)),
        Phase::Cancelled => status_json("idle", None, None, None),
    }
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|e| e.into_inner())
}

struct Job {
    id: u64,
    key: String,
    phase: watch::Sender<Phase>,
    cancel: CancellationToken,
    /// Open `stream` requests blocked on this job. A job with waiters is never cancelled
    /// by `DELETE` or by the lease.
    waiters: AtomicUsize,
    /// Last time a client showed interest (start, status poll, a waiter leaving).
    last_seen: Mutex<Instant>,
    finished_at: Mutex<Option<Instant>>,
}

impl Job {
    fn touch(&self) {
        *lock(&self.last_seen) = Instant::now();
    }

    fn phase(&self) -> Phase {
        self.phase.borrow().clone()
    }

    fn set(&self, phase: Phase) {
        self.phase.send_replace(phase);
    }

    fn waiter(self: &Arc<Self>) -> WaiterGuard {
        self.waiters.fetch_add(1, Ordering::SeqCst);
        WaiterGuard(self.clone())
    }

    /// Resolves with the final phase.
    async fn wait_final(&self) -> Phase {
        let mut rx = self.phase.subscribe();
        loop {
            let phase = rx.borrow_and_update().clone();
            if phase.is_final() {
                return phase;
            }
            if rx.changed().await.is_err() {
                return Phase::Cancelled;
            }
        }
    }
}

struct WaiterGuard(Arc<Job>);

impl Drop for WaiterGuard {
    fn drop(&mut self) {
        self.0.waiters.fetch_sub(1, Ordering::SeqCst);
        self.0.touch();
    }
}

#[derive(Clone)]
struct JobSpec {
    ffmpeg: PathBuf,
    input: PathBuf,
    dir: PathBuf,
    key: String,
}

impl JobSpec {
    fn output(&self) -> PathBuf {
        self.dir.join(format!("{}.mp4", self.key))
    }

    /// Unique per job, so a cancelled job cleaning up never touches its replacement's file.
    fn temp(&self, job_id: u64) -> PathBuf {
        self.dir.join(format!("{}.{job_id}.part", self.key))
    }
}

#[derive(Clone, Copy)]
struct JoinMode {
    /// Count the caller as a waiter (an open `stream` request).
    waiter: bool,
    /// Replace a failed job with a fresh attempt instead of reporting the failure.
    restart_failed: bool,
}

enum CancelOutcome {
    /// Nothing was running (a remembered failure is forgotten).
    NotRunning,
    Cancelled,
    /// A `stream` request is waiting on it, so it keeps going.
    Busy,
}

struct Registry {
    jobs: HashMap<String, Arc<Job>>,
    next_id: u64,
}

pub struct TranscodeRuntime {
    ffmpeg: Option<PathBuf>,
    limits: Limits,
    permits: Arc<Semaphore>,
    registry: Mutex<Registry>,
    swept: AtomicBool,
}

enum Fail {
    Cancelled,
    Failed(&'static str),
}

impl TranscodeRuntime {
    pub fn new(ffmpeg: Option<PathBuf>) -> Self {
        Self::with_limits(ffmpeg, Limits::default())
    }

    pub(crate) fn with_limits(ffmpeg: Option<PathBuf>, limits: Limits) -> Self {
        Self {
            ffmpeg,
            limits,
            permits: Arc::new(Semaphore::new(limits.max_concurrent.max(1))),
            registry: Mutex::new(Registry {
                jobs: HashMap::new(),
                next_id: 1,
            }),
            swept: AtomicBool::new(false),
        }
    }

    pub fn available(&self) -> bool {
        self.ffmpeg.is_some()
    }

    fn lookup(&self, key: &str) -> Option<Arc<Job>> {
        let mut reg = lock(&self.registry);
        prune(&mut reg);
        reg.jobs.get(key).cloned()
    }

    /// Join the running job for `spec.key` or start one. Concurrent callers share a job.
    fn join_or_start(
        self: &Arc<Self>,
        spec: JobSpec,
        mode: JoinMode,
    ) -> Result<(Arc<Job>, Option<WaiterGuard>), ApiError> {
        self.sweep_partials_once(&spec.dir);
        let mut reg = lock(&self.registry);
        prune(&mut reg);
        let reuse = reg
            .jobs
            .get(&spec.key)
            .cloned()
            .filter(|job| !(mode.restart_failed && matches!(job.phase(), Phase::Failed(_))));
        let job = match reuse {
            Some(job) => job,
            None => {
                let queued = reg
                    .jobs
                    .values()
                    .filter(|job| job.phase() == Phase::Queued)
                    .count();
                if queued >= self.limits.max_queued {
                    return Err(ApiError::new(
                        StatusCode::TOO_MANY_REQUESTS,
                        "too many conversions waiting",
                    ));
                }
                let id = reg.next_id;
                reg.next_id += 1;
                let (phase, _) = watch::channel(Phase::Queued);
                let job = Arc::new(Job {
                    id,
                    key: spec.key.clone(),
                    phase,
                    cancel: CancellationToken::new(),
                    waiters: AtomicUsize::new(0),
                    last_seen: Mutex::new(Instant::now()),
                    finished_at: Mutex::new(None),
                });
                reg.jobs.insert(spec.key.clone(), job.clone());
                tokio::spawn(run_job(self.clone(), job.clone(), spec));
                job
            }
        };
        job.touch();
        let guard = mode.waiter.then(|| job.waiter());
        Ok((job, guard))
    }

    /// Stop the job for `key` unless a `stream` request is waiting on it.
    fn cancel(&self, key: &str) -> CancelOutcome {
        let mut reg = lock(&self.registry);
        let Some(job) = reg.jobs.get(key).cloned() else {
            return CancelOutcome::NotRunning;
        };
        if matches!(job.phase(), Phase::Failed(_)) {
            reg.jobs.remove(key);
            return CancelOutcome::NotRunning;
        }
        if job.waiters.load(Ordering::SeqCst) > 0 {
            return CancelOutcome::Busy;
        }
        reg.jobs.remove(key);
        drop(reg);
        job.cancel.cancel();
        job.set(Phase::Cancelled);
        CancelOutcome::Cancelled
    }

    /// Stop every job (server shutdown). ffmpeg children are killed with their tasks.
    pub fn shutdown(&self) {
        let jobs: Vec<Arc<Job>> = {
            let mut reg = lock(&self.registry);
            reg.jobs.drain().map(|(_, job)| job).collect()
        };
        for job in jobs {
            job.cancel.cancel();
            if !job.phase().is_final() {
                job.set(Phase::Cancelled);
            }
        }
    }

    /// A previous run may have died mid-conversion. Nothing else owns the `.part` files
    /// in this process's cache directory, so the first job start removes them all.
    fn sweep_partials_once(&self, dir: &Path) {
        if self.swept.swap(true, Ordering::SeqCst) {
            return;
        }
        let Ok(entries) = std::fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten() {
            if entry.file_name().to_string_lossy().ends_with(".part") {
                let _ = std::fs::remove_file(entry.path());
            }
        }
    }

    fn finish(&self, job: &Job, phase: Phase) {
        {
            let mut reg = lock(&self.registry);
            if matches!(phase, Phase::Failed(_)) {
                *lock(&job.finished_at) = Some(Instant::now());
            } else if reg.jobs.get(&job.key).map(|j| j.id) == Some(job.id) {
                reg.jobs.remove(&job.key);
            }
        }
        job.set(phase);
    }
}

/// Forget failures that are old enough that nobody is looking at them.
fn prune(reg: &mut Registry) {
    reg.jobs.retain(|_, job| match *lock(&job.finished_at) {
        Some(at) => at.elapsed() < FAILED_RETENTION,
        None => true,
    });
}

/// Resolves once nobody has shown interest in the job for `lease`.
async fn lease_expired(job: &Job, lease: Duration) {
    let tick = (lease / 4).clamp(Duration::from_millis(10), Duration::from_secs(1));
    loop {
        tokio::time::sleep(tick).await;
        if job.waiters.load(Ordering::SeqCst) == 0 && lock(&job.last_seen).elapsed() > lease {
            return;
        }
    }
}

async fn run_job(rt: Arc<TranscodeRuntime>, job: Arc<Job>, spec: JobSpec) {
    let result = tokio::select! {
        result = rt.convert(&job, &spec) => result,
        _ = job.cancel.cancelled() => Err(Fail::Cancelled),
        _ = lease_expired(&job, rt.limits.lease) => {
            tracing::info!("cancelling a video conversion nobody is waiting for");
            Err(Fail::Cancelled)
        }
    };
    // Whatever ended the job, its ffmpeg child is gone: dropping the future above kills it.
    let phase = match result {
        Ok(()) => {
            let dir = spec.dir.clone();
            let keep = spec.output();
            let _ =
                tokio::task::spawn_blocking(move || cleanup_cache(&dir, &keep, MAX_CACHE_BYTES))
                    .await;
            Phase::Done
        }
        Err(Fail::Cancelled) => Phase::Cancelled,
        Err(Fail::Failed(message)) => Phase::Failed(message),
    };
    rt.finish(&job, phase);
}

impl TranscodeRuntime {
    async fn convert(&self, job: &Arc<Job>, spec: &JobSpec) -> Result<(), Fail> {
        let output = spec.output();
        if cached_file_ready(&output).await {
            touch_cached(&output);
            return Ok(());
        }
        let _permit = match self.permits.clone().try_acquire_owned() {
            Ok(permit) => permit,
            Err(_) => self
                .permits
                .clone()
                .acquire_owned()
                .await
                .map_err(|_| Fail::Failed(MSG_FAILED))?,
        };
        job.set(Phase::Running {
            percent: None,
            eta_seconds: None,
        });
        tokio::fs::create_dir_all(&spec.dir).await.map_err(|err| {
            tracing::error!(error = %err, "cannot create the conversion cache directory");
            Fail::Failed(MSG_FAILED)
        })?;

        let probe = probe_input(&spec.ffmpeg, &spec.input).await;
        let plan = conversion_plan(probe.codecs.as_ref());
        let temp = spec.temp(job.id);
        let mut partial = RemoveOnDrop(Some(temp.clone()));

        let mut cmd = tokio::process::Command::new(&spec.ffmpeg);
        cmd.args(build_args(plan, &spec.input, &temp))
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        let mut child = cmd.spawn().map_err(|err| {
            tracing::error!(error = %err, "failed to start ffmpeg");
            Fail::Failed(MSG_FAILED)
        })?;
        let stdout = child.stdout.take().ok_or(Fail::Failed(MSG_FAILED))?;
        let stderr = child.stderr.take().ok_or(Fail::Failed(MSG_FAILED))?;
        let stderr_tail = tokio::spawn(drain_tail(stderr));

        let started = Instant::now();
        let deadline = tokio::time::Instant::now() + self.limits.hard_timeout;
        let mut parser = ProgressParser::default();
        let mut lines = BufReader::new(stdout).lines();
        let mut best_percent: Option<u8> = None;
        let outcome: Option<&'static str> = loop {
            let next = tokio::time::timeout(self.limits.stall_timeout, lines.next_line());
            let line = tokio::select! {
                line = next => line,
                _ = tokio::time::sleep_until(deadline) => break Some(MSG_TIMEOUT),
            };
            match line {
                Err(_) => break Some(MSG_STALLED),
                Ok(Ok(Some(line))) => {
                    if let Some(ProgressEvent::Update { out_us, speed }) = parser.feed(&line) {
                        let (percent, eta) = estimate(
                            out_us.unwrap_or(0),
                            probe.duration,
                            speed,
                            started.elapsed(),
                        );
                        best_percent = best_percent.max(percent);
                        job.set(Phase::Running {
                            percent: best_percent,
                            eta_seconds: eta,
                        });
                    }
                }
                Ok(Ok(None)) | Ok(Err(_)) => break None,
            }
        };
        if let Some(message) = outcome {
            let _ = child.kill().await;
            tracing::warn!(reason = message, "ffmpeg conversion aborted");
            return Err(Fail::Failed(message));
        }
        let status = match tokio::time::timeout_at(deadline, child.wait()).await {
            Ok(status) => status,
            Err(_) => {
                let _ = child.kill().await;
                return Err(Fail::Failed(MSG_TIMEOUT));
            }
        };
        let tail = tokio::time::timeout(Duration::from_secs(1), stderr_tail)
            .await
            .ok()
            .and_then(|joined| joined.ok())
            .unwrap_or_default();
        match status {
            Ok(status) if status.success() => {}
            other => {
                tracing::warn!(status = ?other, stderr = %tail, "ffmpeg conversion failed");
                return Err(Fail::Failed(MSG_FAILED));
            }
        }
        let produced = tokio::fs::metadata(&temp)
            .await
            .map(|m| m.len())
            .unwrap_or(0);
        if produced == 0 {
            return Err(Fail::Failed(MSG_FAILED));
        }
        // Only a complete file ever gets its real name.
        tokio::fs::rename(&temp, &output).await.map_err(|err| {
            tracing::error!(error = %err, "could not move the converted video into place");
            Fail::Failed(MSG_FAILED)
        })?;
        partial.0 = None;
        Ok(())
    }
}

/// Reads a child's stderr to the end so it never blocks, keeping the last few lines.
async fn drain_tail(stderr: tokio::process::ChildStderr) -> String {
    let mut lines = BufReader::new(stderr.take(4 * 1024 * 1024)).lines();
    let mut tail: VecDeque<String> = VecDeque::with_capacity(8);
    while let Ok(Some(line)) = lines.next_line().await {
        if tail.len() == 8 {
            tail.pop_front();
        }
        tail.push_back(line.chars().take(300).collect());
    }
    tail.into_iter().collect::<Vec<_>>().join("\n")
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

/// Stop all conversions when the process is told to quit (Ctrl-C or SIGTERM), so open
/// requests do not hold a graceful shutdown for the length of a movie.
pub fn spawn_shutdown_watcher(runtime: Arc<TranscodeRuntime>) {
    tokio::spawn(async move {
        let ctrl_c = async {
            let _ = tokio::signal::ctrl_c().await;
        };
        #[cfg(unix)]
        let terminate = async {
            match tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
                Ok(mut signal) => {
                    signal.recv().await;
                }
                Err(_) => std::future::pending::<()>().await,
            }
        };
        #[cfg(not(unix))]
        let terminate = std::future::pending::<()>();
        tokio::select! {
            _ = ctrl_c => {}
            _ = terminate => {}
        }
        runtime.shutdown();
    });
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

struct Source {
    absolute: PathBuf,
    relative: String,
}

/// Login, share and path-jail checks shared by `stream` and the convert routes.
fn locate(
    state: &AppState,
    headers: &HeaderMap,
    id: &str,
    query: StreamQuery,
) -> Result<Source, ApiError> {
    auth::require(state, headers)?;
    let share = state.open_share(parse_share_id(id)?, false)?;
    let rel = query
        .path
        .ok_or_else(|| ApiError::bad("path is required"))?;
    if rel.is_empty() {
        return Err(ApiError::bad("not a file"));
    }
    let resolved = paths::resolve_existing_file(Path::new(&share.path), &rel)?;
    Ok(Source {
        absolute: resolved.absolute,
        relative: resolved.relative,
    })
}

fn file_name(source: &Source) -> String {
    source
        .relative
        .rsplit('/')
        .next()
        .unwrap_or("video")
        .to_string()
}

/// Why this file can never be converted, when that is already clear.
fn unsupported_reason(state: &AppState, source: &Source) -> Option<&'static str> {
    if !state.transcode.available() {
        return Some(MSG_UNAVAILABLE);
    }
    let ext = Path::new(&file_name(source))
        .extension()
        .map(|ext| ext.to_string_lossy().to_ascii_lowercase());
    match ext {
        Some(ext) if VIDEO_EXTENSIONS.contains(&ext.as_str()) => None,
        _ => Some(MSG_NOT_VIDEO),
    }
}

fn unsupported_json(reason: &str) -> Value {
    status_json("unsupported", None, None, Some(reason))
}

struct Prepared {
    spec: JobSpec,
    output: PathBuf,
}

async fn prepare(state: &AppState, input: &Path) -> Result<Prepared, ApiError> {
    let ffmpeg = state.transcode.ffmpeg.clone().ok_or_else(unavailable)?;
    let meta = tokio::fs::metadata(input).await?;
    let key = cache_key(input, &meta);
    let dir = state.data_dir.join("transcode");
    let spec = JobSpec {
        ffmpeg,
        input: input.to_path_buf(),
        dir,
        key,
    };
    let output = spec.output();
    Ok(Prepared { spec, output })
}

/// `GET /api/v1/shares/{id}/stream?path=`
///
/// Same login, share and path-jail checks as `/download`. Returns a playable, seekable
/// MP4 (`video/mp4`, inline) from the cache. When the file is not converted yet this
/// request joins (or starts) the conversion and waits for it, as it always has; clients
/// that want progress use `convert` and `convert-status` first. Runs the same Range
/// rules as a download on the converted file.
pub async fn stream(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<StreamQuery>,
) -> Result<Response, ApiError> {
    let source = locate(&state, &headers, &id, query)?;
    let output = ensure_cached(&state, &source.absolute).await?;
    serve_file(&output, &file_name(&source), "video/mp4", true, &headers).await
}

/// `GET /api/v1/shares/{id}/convert-status?path=`
///
/// Where the conversion of this file stands. Asking also tells the server somebody is
/// still interested, which keeps a conversion nobody started a `stream` request for alive.
pub async fn convert_status(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<StreamQuery>,
) -> Result<Json<Value>, ApiError> {
    let source = locate(&state, &headers, &id, query)?;
    if let Some(reason) = unsupported_reason(&state, &source) {
        return Ok(Json(unsupported_json(reason)));
    }
    let prepared = prepare(&state, &source.absolute).await?;
    if let Some(job) = state.transcode.lookup(&prepared.spec.key) {
        job.touch();
        return Ok(Json(phase_json(&job.phase())));
    }
    if cached_file_ready(&prepared.output).await {
        return Ok(Json(phase_json(&Phase::Done)));
    }
    Ok(Json(phase_json(&Phase::Cancelled)))
}

/// `POST /api/v1/shares/{id}/convert?path=`
///
/// Start converting in the background, or join the conversion that is already running.
/// Answers at once: `200` when there is nothing to wait for (already converted, or not
/// convertible), `202` with the job status otherwise.
pub async fn convert_start(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<StreamQuery>,
) -> Result<(StatusCode, Json<Value>), ApiError> {
    let source = locate(&state, &headers, &id, query)?;
    if let Some(reason) = unsupported_reason(&state, &source) {
        return Ok((StatusCode::OK, Json(unsupported_json(reason))));
    }
    let prepared = prepare(&state, &source.absolute).await?;
    if cached_file_ready(&prepared.output).await {
        touch_cached(&prepared.output);
        return Ok((StatusCode::OK, Json(phase_json(&Phase::Done))));
    }
    let mode = JoinMode {
        waiter: false,
        restart_failed: true,
    };
    let (job, _) = state.transcode.join_or_start(prepared.spec, mode)?;
    let phase = job.phase();
    let code = if phase == Phase::Done {
        StatusCode::OK
    } else {
        StatusCode::ACCEPTED
    };
    Ok((code, Json(phase_json(&phase))))
}

/// `DELETE /api/v1/shares/{id}/convert?path=`
///
/// Stop the conversion and remove its partial output. Does nothing (and says so) when
/// nothing is running, or when a `stream` request is still waiting for the result.
pub async fn convert_cancel(
    State(state): State<AppState>,
    headers: HeaderMap,
    AxumPath(id): AxumPath<String>,
    Query(query): Query<StreamQuery>,
) -> Result<Json<Value>, ApiError> {
    let source = locate(&state, &headers, &id, query)?;
    if let Some(reason) = unsupported_reason(&state, &source) {
        return Ok(Json(unsupported_json(reason)));
    }
    let prepared = prepare(&state, &source.absolute).await?;
    if let CancelOutcome::Busy = state.transcode.cancel(&prepared.spec.key) {
        if let Some(job) = state.transcode.lookup(&prepared.spec.key) {
            return Ok(Json(phase_json(&job.phase())));
        }
    }
    if cached_file_ready(&prepared.output).await {
        return Ok(Json(phase_json(&Phase::Done)));
    }
    Ok(Json(phase_json(&Phase::Cancelled)))
}

fn unavailable() -> ApiError {
    ApiError::new(StatusCode::SERVICE_UNAVAILABLE, MSG_UNAVAILABLE)
}

fn conversion_failed() -> ApiError {
    ApiError::new(StatusCode::UNPROCESSABLE_ENTITY, MSG_FAILED)
}

/// Return the cached MP4 for `input`, converting it first when it is missing or stale.
/// Joins the running job for the file, so this and any number of other callers share one
/// ffmpeg process. If this request is dropped (the client went away) the job carries on
/// until nobody has asked about it for a while.
pub async fn ensure_cached(state: &AppState, input: &Path) -> Result<PathBuf, ApiError> {
    let prepared = prepare(state, input).await?;
    if cached_file_ready(&prepared.output).await {
        touch_cached(&prepared.output);
        return Ok(prepared.output);
    }
    let mode = JoinMode {
        waiter: true,
        restart_failed: true,
    };
    let (job, _guard) = state.transcode.join_or_start(prepared.spec, mode)?;
    match job.wait_final().await {
        Phase::Done => Ok(prepared.output),
        Phase::Cancelled => Err(ApiError::conflict("video conversion was cancelled")),
        _ => Err(conversion_failed()),
    }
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

/// `HH:MM:SS(.fraction)` as ffmpeg prints it. Negative and non-numeric values are `None`.
fn parse_clock(text: &str) -> Option<Duration> {
    let text = text.trim();
    if text.starts_with('-') {
        return None;
    }
    let mut parts = text.split(':');
    let hours: u64 = parts.next()?.parse().ok()?;
    let minutes: u64 = parts.next()?.parse().ok()?;
    let seconds: f64 = parts.next()?.parse().ok()?;
    if parts.next().is_some()
        || minutes >= 60
        || !seconds.is_finite()
        || !(0.0..61.0).contains(&seconds)
    {
        return None;
    }
    Some(Duration::from_secs(hours * 3600 + minutes * 60) + Duration::from_secs_f64(seconds))
}

/// The container length from ffmpeg's banner: `  Duration: 00:01:23.45, start: ...`.
/// `N/A` (live or broken containers) gives `None`, which clients show as indeterminate.
fn parse_duration(stderr: &str) -> Option<Duration> {
    for line in stderr.lines() {
        if let Some(rest) = line.trim().strip_prefix("Duration:") {
            let value = rest.split(',').next().unwrap_or("").trim();
            return parse_clock(value).filter(|d| !d.is_zero());
        }
    }
    None
}

/// One block of `-progress` output ends with `progress=continue` or `progress=end`.
#[derive(Debug, PartialEq)]
enum ProgressEvent {
    Update {
        out_us: Option<u64>,
        speed: Option<f64>,
    },
    End,
}

#[derive(Debug, Default)]
struct ProgressParser {
    out_us: Option<u64>,
    speed: Option<f64>,
}

impl ProgressParser {
    fn feed(&mut self, line: &str) -> Option<ProgressEvent> {
        let (key, value) = line.trim().split_once('=')?;
        let value = value.trim();
        match key.trim() {
            // Despite its name, ffmpeg's `out_time_ms` is also in microseconds.
            "out_time_us" | "out_time_ms" => {
                self.out_us = value
                    .parse::<i64>()
                    .ok()
                    .filter(|n| *n >= 0)
                    .map(|n| n as u64);
                None
            }
            "out_time" => {
                if self.out_us.is_none() {
                    self.out_us = parse_clock(value).map(|d| d.as_micros() as u64);
                }
                None
            }
            "speed" => {
                self.speed = value
                    .trim_end_matches('x')
                    .trim()
                    .parse::<f64>()
                    .ok()
                    .filter(|s| s.is_finite() && *s > 0.0);
                None
            }
            "progress" => {
                let event = if value == "end" {
                    ProgressEvent::End
                } else {
                    ProgressEvent::Update {
                        out_us: self.out_us,
                        speed: self.speed,
                    }
                };
                self.out_us = None;
                Some(event)
            }
            _ => None,
        }
    }
}

/// Percent (never 100 before the file is in place) and seconds left. Both are `None` when
/// the length of the video is unknown; the ETA is also `None` until there is a rate to use.
fn estimate(
    out_us: u64,
    total: Option<Duration>,
    speed: Option<f64>,
    elapsed: Duration,
) -> (Option<u8>, Option<u64>) {
    let Some(total) = total.filter(|d| !d.is_zero()) else {
        return (None, None);
    };
    let total_us = total.as_micros().max(1) as u64;
    let done = out_us.min(total_us);
    let percent = ((done as u128 * 100 / total_us as u128) as u8).min(99);
    if out_us == 0 {
        return (Some(percent), None);
    }
    let remaining = (total_us - done) as f64 / 1_000_000.0;
    let rate = speed
        .or_else(|| {
            let secs = elapsed.as_secs_f64();
            (secs > 0.0).then_some(out_us as f64 / 1_000_000.0 / secs)
        })
        .filter(|rate| *rate > 0.0);
    (
        Some(percent),
        rate.map(|rate| (remaining / rate).ceil() as u64),
    )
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

struct Probe {
    codecs: Option<(String, Option<String>)>,
    duration: Option<Duration>,
}

/// Codecs and length of the source, from ffmpeg's own banner (no ffprobe needed).
async fn probe_input(ffmpeg: &Path, input: &Path) -> Probe {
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
    let output = match tokio::time::timeout(PROBE_TIMEOUT, cmd.output()).await {
        Ok(Ok(output)) => output,
        _ => {
            return Probe {
                codecs: None,
                duration: None,
            }
        }
    };
    let stderr = String::from_utf8_lossy(&output.stderr);
    Probe {
        codecs: parse_codecs(&stderr),
        duration: parse_duration(&stderr),
    }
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

/// The whole ffmpeg command line. The input path is always one argument after `-i` and
/// the output one last argument, so a file name can never be read as an option.
fn build_args(plan: ConversionPlan, input: &Path, output: &Path) -> Vec<OsString> {
    let mut args: Vec<OsString> = [
        "-y",
        "-nostdin",
        "-hide_banner",
        "-loglevel",
        "error",
        "-nostats",
        "-progress",
        "pipe:1",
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
                "-c:v", "libx264", "-preset", "veryfast", "-crf", "23", "-pix_fmt", "yuv420p",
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
    args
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
            ConversionPlan {
                copy_video: true,
                audio: AudioPlan::Copy
            }
        );
        let hevc = ("hevc".to_string(), Some("aac".to_string()));
        assert_eq!(
            conversion_plan(Some(&hevc)),
            ConversionPlan {
                copy_video: false,
                audio: AudioPlan::Copy
            }
        );
        let avi = ("mpeg4".to_string(), Some("mp3".to_string()));
        assert_eq!(
            conversion_plan(Some(&avi)),
            ConversionPlan {
                copy_video: false,
                audio: AudioPlan::Transcode
            }
        );
        let silent = ("h264".to_string(), None);
        assert_eq!(
            conversion_plan(Some(&silent)),
            ConversionPlan {
                copy_video: true,
                audio: AudioPlan::None
            }
        );
        assert_eq!(
            conversion_plan(None),
            ConversionPlan {
                copy_video: false,
                audio: AudioPlan::Transcode
            }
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
        write_at(
            &stale,
            10,
            now - STALE_PARTIAL_AGE - Duration::from_secs(60),
        );
        write_at(&fresh, 10, now);
        cleanup_cache(dir.path(), &dir.path().join("keep.mp4"), u64::MAX);
        assert!(!stale.exists());
        assert!(fresh.exists());
    }

    // ---- Progress parsing ----

    #[test]
    fn parse_clock_reads_ffmpeg_timestamps() {
        assert_eq!(
            parse_clock("00:00:10.50"),
            Some(Duration::from_millis(10_500))
        );
        assert_eq!(
            parse_clock("01:02:03.25"),
            Some(Duration::from_millis(3_723_250))
        );
        assert_eq!(parse_clock("  00:01:00.00 "), Some(Duration::from_secs(60)));
        assert_eq!(parse_clock("-00:00:00.03"), None);
        assert_eq!(parse_clock("N/A"), None);
        assert_eq!(parse_clock("1:2"), None);
        assert_eq!(parse_clock("00:99:00.00"), None);
    }

    #[test]
    fn parse_duration_reads_the_banner_and_tolerates_unknown() {
        let sample = "\
Input #0, matroska,webm, from 'clip.mkv':
  Metadata:
    DURATION        : 00:09:59.000000000
  Duration: 00:01:23.45, start: 0.000000, bitrate: 1234 kb/s
  Stream #0:0: Video: h264 (High), yuv420p, 1280x720
";
        assert_eq!(parse_duration(sample), Some(Duration::from_millis(83_450)));
        assert_eq!(parse_duration("  Duration: N/A, bitrate: N/A\n"), None);
        assert_eq!(parse_duration("  Duration: 00:00:00.00, start: 0\n"), None);
        assert_eq!(parse_duration("nothing useful here"), None);
    }

    #[test]
    fn progress_parser_emits_one_event_per_block() {
        let mut parser = ProgressParser::default();
        let block = [
            "frame=10",
            "fps=25.00",
            "out_time_us=1500000",
            "out_time_ms=1500000",
            "out_time=00:00:01.500000",
            "speed=2.50x",
        ];
        for line in block {
            assert_eq!(parser.feed(line), None, "{line}");
        }
        assert_eq!(
            parser.feed("progress=continue"),
            Some(ProgressEvent::Update {
                out_us: Some(1_500_000),
                speed: Some(2.5)
            })
        );
        // The next block starts clean: no time reported yet means no stale value.
        assert_eq!(
            parser.feed("progress=continue"),
            Some(ProgressEvent::Update {
                out_us: None,
                speed: Some(2.5)
            })
        );
        assert_eq!(parser.feed("out_time_us=N/A"), None);
        assert_eq!(parser.feed("speed=N/A"), None);
        assert_eq!(
            parser.feed("progress=continue"),
            Some(ProgressEvent::Update {
                out_us: None,
                speed: None
            })
        );
        assert_eq!(parser.feed("out_time_us=-9223372036854775808"), None);
        assert_eq!(parser.feed("progress=end"), Some(ProgressEvent::End));
        // Junk lines are ignored.
        assert_eq!(parser.feed("not a key value line"), None);
        assert_eq!(parser.feed(""), None);
    }

    #[test]
    fn progress_parser_falls_back_to_the_clock_text() {
        let mut parser = ProgressParser::default();
        assert_eq!(parser.feed("out_time=00:00:04.000000"), None);
        assert_eq!(
            parser.feed("progress=continue"),
            Some(ProgressEvent::Update {
                out_us: Some(4_000_000),
                speed: None
            })
        );
    }

    #[test]
    fn estimate_gives_percent_and_eta_or_stays_indeterminate() {
        let total = Some(Duration::from_secs(100));
        // 25 s of 100 s at 2.5x: 75 s left, 30 s of wall time.
        assert_eq!(
            estimate(25_000_000, total, Some(2.5), Duration::from_secs(10)),
            (Some(25), Some(30))
        );
        // Without ffmpeg's speed the average rate so far is used: 25 s in 50 s.
        assert_eq!(
            estimate(25_000_000, total, None, Duration::from_secs(50)),
            (Some(25), Some(150))
        );
        // Never 100 before the file is in place, and never past the end.
        assert_eq!(
            estimate(100_000_000, total, Some(1.0), Duration::from_secs(5)).0,
            Some(99)
        );
        assert_eq!(
            estimate(900_000_000, total, Some(1.0), Duration::from_secs(5)).0,
            Some(99)
        );
        // No time reported yet: a percentage but no estimate.
        assert_eq!(
            estimate(0, total, None, Duration::from_secs(1)),
            (Some(0), None)
        );
        // Unknown length: indeterminate.
        assert_eq!(
            estimate(5_000_000, None, Some(1.0), Duration::from_secs(1)),
            (None, None)
        );
        assert_eq!(
            estimate(
                5_000_000,
                Some(Duration::ZERO),
                Some(1.0),
                Duration::from_secs(1)
            ),
            (None, None)
        );
    }

    #[test]
    fn ffmpeg_arguments_keep_the_input_restrictions_and_one_argument_per_path() {
        let plan = ConversionPlan {
            copy_video: false,
            audio: AudioPlan::Transcode,
        };
        let args = build_args(
            plan,
            Path::new("-i evil; rm -rf.mkv"),
            Path::new("/cache/out.part"),
        );
        let strings: Vec<String> = args
            .iter()
            .map(|a| a.to_string_lossy().into_owned())
            .collect();
        let at = |needle: &str| strings.iter().position(|s| s == needle).unwrap();
        // Protocol and demuxer whitelists come before the input they apply to.
        assert!(at("-protocol_whitelist") < at("-i"));
        assert_eq!(strings[at("-protocol_whitelist") + 1], "file");
        assert!(at("-format_whitelist") < at("-i"));
        // The input is exactly the argument after `-i`, whatever it looks like.
        assert_eq!(strings[at("-i") + 1], "-i evil; rm -rf.mkv");
        assert_eq!(strings.iter().filter(|s| *s == "-i").count(), 1);
        // Progress goes to a pipe, the output is the last argument.
        assert_eq!(strings[at("-progress") + 1], "pipe:1");
        assert!(strings.contains(&"-nostats".to_string()));
        assert_eq!(strings.last().unwrap(), "/cache/out.part");
    }

    // ---- Jobs, with a fake ffmpeg ----

    /// What the fake ffmpeg does once it is running.
    #[derive(Clone, Copy)]
    enum Finish {
        /// Write a tiny output file and exit successfully.
        Ok,
        /// Exit with an error after the progress lines.
        Fail,
        /// Print one progress block, then say nothing and never exit.
        Silent,
    }

    struct Fake {
        _dir: tempfile::TempDir,
        root: PathBuf,
        ffmpeg: PathBuf,
        input: PathBuf,
    }

    impl Fake {
        fn pid(&self) -> Option<String> {
            std::fs::read_to_string(self.root.join("pid"))
                .ok()
                .map(|s| s.trim().to_string())
        }

        fn runs(&self) -> usize {
            std::fs::read_to_string(self.root.join("runs"))
                .map(|s| s.lines().count())
                .unwrap_or(0)
        }

        fn cache(&self) -> PathBuf {
            self.root.join("cache")
        }

        fn spec(&self, key: &str) -> JobSpec {
            JobSpec {
                ffmpeg: self.ffmpeg.clone(),
                input: self.input.clone(),
                dir: self.cache(),
                key: key.to_string(),
            }
        }

        fn files(&self, suffix: &str) -> Vec<String> {
            let mut names: Vec<String> = std::fs::read_dir(self.cache())
                .map(|rd| {
                    rd.flatten()
                        .map(|e| e.file_name().to_string_lossy().into_owned())
                        .filter(|n| n.ends_with(suffix))
                        .collect()
                })
                .unwrap_or_default();
            names.sort();
            names
        }
    }

    /// A shell script that talks like ffmpeg: the probe call (no `-progress`) prints a
    /// banner, the conversion call prints `steps` progress blocks `delay` seconds apart.
    /// A `steps` this large means "never finishes on its own".
    const FOREVER: u64 = 1_000_000;

    #[cfg(unix)]
    fn fake_ffmpeg(duration: &str, steps: u64, delay: &str, finish: Finish) -> Fake {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().to_path_buf();
        let tail = match finish {
            Finish::Ok => {
                "printf 'fake mp4 data' > \"$last\"\necho progress=end\nexit 0".to_string()
            }
            Finish::Fail => "echo 'boom: invalid data' >&2\nexit 1".to_string(),
            Finish::Silent => "while true; do sleep 0.05; done".to_string(),
        };
        let silent_start = matches!(finish, Finish::Silent);
        let loop_part = if silent_start {
            "echo out_time_us=1000000\necho progress=continue".to_string()
        } else {
            format!(
                "i=1\nwhile [ $i -le {steps} ]; do\n  echo out_time_us=$((i * 1000000))\n  echo speed=2.0x\n  echo progress=continue\n  sleep {delay}\n  i=$((i + 1))\ndone"
            )
        };
        let script = format!(
            "#!/bin/sh\nlast=\"\"\nprog=\"\"\nfor a in \"$@\"; do\n  if [ \"$a\" = \"-progress\" ]; then prog=1; fi\n  last=\"$a\"\ndone\nif [ -z \"$prog\" ]; then\n  echo '  Duration: {duration}, start: 0.000000, bitrate: 100 kb/s' >&2\n  echo '  Stream #0:0: Video: mpeg4, yuv420p, 64x64' >&2\n  echo '  Stream #0:1: Audio: mp3, 44100 Hz, stereo' >&2\n  exit 1\nfi\necho \"$$\" > '{pid}'\necho run >> '{runs}'\nprintf partial > \"$last\"\n{loop_part}\n{tail}\n",
            pid = root.join("pid").display(),
            runs = root.join("runs").display(),
        );
        let ffmpeg = root.join("fake-ffmpeg.sh");
        std::fs::write(&ffmpeg, script).unwrap();
        std::fs::set_permissions(&ffmpeg, std::fs::Permissions::from_mode(0o755)).unwrap();
        let input = root.join("movie.mkv");
        std::fs::write(&input, b"not really a video").unwrap();
        Fake {
            _dir: dir,
            root,
            ffmpeg,
            input,
        }
    }

    fn runtime(fake: &Fake, limits: Limits) -> Arc<TranscodeRuntime> {
        Arc::new(TranscodeRuntime::with_limits(
            Some(fake.ffmpeg.clone()),
            limits,
        ))
    }

    const START: JoinMode = JoinMode {
        waiter: false,
        restart_failed: false,
    };

    async fn wait_until(what: &str, mut cond: impl FnMut() -> bool) {
        for _ in 0..500 {
            if cond() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("timed out waiting for: {what}");
    }

    fn pid_alive(pid: &str) -> bool {
        std::process::Command::new("kill")
            .args(["-0", pid])
            .stderr(Stdio::null())
            .status()
            .map(|s| s.success())
            .unwrap_or(false)
    }

    async fn wait_dead(fake: &Fake) {
        wait_until("pid file", || fake.pid().is_some()).await;
        let pid = fake.pid().unwrap();
        wait_until("ffmpeg process to exit", || !pid_alive(&pid)).await;
    }

    fn is_running(job: &Job) -> bool {
        matches!(job.phase(), Phase::Running { .. })
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn conversion_reports_progress_and_only_publishes_the_finished_file() {
        let fake = fake_ffmpeg("00:00:10.00", 10, "0.12", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k1"), START).unwrap();

        let mut seen: Vec<u8> = Vec::new();
        let mut checked_partial = false;
        loop {
            let phase = job.phase();
            if let Phase::Running {
                percent: Some(p),
                eta_seconds,
            } = phase
            {
                if seen.last() != Some(&p) {
                    seen.push(p);
                }
                if p >= 20 && !checked_partial {
                    // In flight: only a `.part` exists, never the playable name.
                    assert!(
                        fake.files(".mp4").is_empty(),
                        "partial output was published"
                    );
                    assert_eq!(fake.files(".part").len(), 1);
                    // 2x speed, 10 s video: about (100-p)/100*10/2 seconds left.
                    assert!(eta_seconds.is_some());
                    checked_partial = true;
                }
            }
            if phase.is_final() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(15)).await;
        }
        assert_eq!(job.wait_final().await, Phase::Done);
        assert!(
            checked_partial,
            "never saw mid-conversion progress: {seen:?}"
        );
        assert!(
            seen.windows(2).all(|w| w[0] < w[1]),
            "progress went backwards: {seen:?}"
        );
        assert!(seen.iter().all(|p| *p <= 99));
        assert_eq!(fake.files(".mp4"), vec!["k1.mp4".to_string()]);
        assert!(fake.files(".part").is_empty());
        assert_eq!(
            std::fs::read(fake.cache().join("k1.mp4")).unwrap(),
            b"fake mp4 data"
        );
        assert!(
            rt.lookup("k1").is_none(),
            "finished jobs leave the registry"
        );
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn unknown_duration_is_indeterminate() {
        let fake = fake_ffmpeg("N/A", 6, "0.1", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        let mut saw_running = false;
        while !job.phase().is_final() {
            if let Phase::Running {
                percent,
                eta_seconds,
            } = job.phase()
            {
                assert_eq!((percent, eta_seconds), (None, None));
                saw_running = true;
            }
            tokio::time::sleep(Duration::from_millis(15)).await;
        }
        assert!(saw_running);
        assert_eq!(job.phase(), Phase::Done);
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn requests_for_the_same_file_share_one_job_and_one_ffmpeg() {
        let fake = fake_ffmpeg("00:00:10.00", 8, "0.1", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let waiting = JoinMode {
            waiter: true,
            restart_failed: true,
        };
        let (a, ga) = rt.join_or_start(fake.spec("same"), START).unwrap();
        let (b, gb) = rt.join_or_start(fake.spec("same"), waiting).unwrap();
        let (c, gc) = rt.join_or_start(fake.spec("same"), waiting).unwrap();
        assert!(ga.is_none() && gb.is_some() && gc.is_some());
        assert!(Arc::ptr_eq(&a, &b) && Arc::ptr_eq(&b, &c));
        assert_eq!(a.waiters.load(Ordering::SeqCst), 2);
        let (_other, _) = rt.join_or_start(fake.spec("different"), START).unwrap();
        assert_eq!(lock(&rt.registry).jobs.len(), 2);

        assert_eq!(a.wait_final().await, Phase::Done);
        wait_until("both jobs done", || lock(&rt.registry).jobs.is_empty()).await;
        assert_eq!(
            fake.runs(),
            2,
            "one ffmpeg per distinct file, not per request"
        );
        drop((gb, gc));
        assert_eq!(a.waiters.load(Ordering::SeqCst), 0);
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn only_so_many_conversions_run_at_once_and_the_rest_queue() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let limits = Limits {
            max_concurrent: 2,
            ..Limits::default()
        };
        let rt = runtime(&fake, limits);
        let jobs = [
            ("a", rt.join_or_start(fake.spec("a"), START).unwrap().0),
            ("b", rt.join_or_start(fake.spec("b"), START).unwrap().0),
            ("c", rt.join_or_start(fake.spec("c"), START).unwrap().0),
        ];
        // Which two start first is up to the order the three tasks reach the semaphore (each does
        // a little file system work first), so the test does not assume it: two run, one waits.
        wait_until("two jobs running", || {
            jobs.iter().filter(|(_, j)| is_running(j)).count() == 2
        })
        .await;
        tokio::time::sleep(Duration::from_millis(300)).await;
        let (_, queued) = jobs
            .iter()
            .find(|(_, j)| !is_running(j))
            .expect("one job is waiting");
        let (running_key, _) = jobs.iter().find(|(_, j)| is_running(j)).unwrap();
        assert_eq!(
            queued.phase(),
            Phase::Queued,
            "third job must wait for a free slot"
        );
        assert_eq!(fake.runs(), 2, "the third ffmpeg has not been started");
        assert_eq!(phase_json(&queued.phase())["state"], "queued");

        // Cancelling a running job frees its slot for the queued one.
        assert!(matches!(rt.cancel(running_key), CancelOutcome::Cancelled));
        wait_until("queued job to start", || is_running(queued)).await;
        // The job is marked running just before its ffmpeg process is spawned and logs its run,
        // so wait for the third run to show up rather than reading the count straight away.
        wait_until("the third ffmpeg to start", || fake.runs() == 3).await;
        for (key, _) in &jobs {
            if key != running_key {
                assert!(matches!(rt.cancel(key), CancelOutcome::Cancelled), "{key}");
            }
        }
        wait_until("partials removed", || fake.files(".part").is_empty()).await;
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn too_many_waiting_jobs_are_refused() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let limits = Limits {
            max_concurrent: 1,
            max_queued: 1,
            ..Limits::default()
        };
        let rt = runtime(&fake, limits);
        let (a, _) = rt.join_or_start(fake.spec("a"), START).unwrap();
        wait_until("first job running", || is_running(&a)).await;
        let (_b, _) = rt.join_or_start(fake.spec("b"), START).unwrap();
        let err = rt
            .join_or_start(fake.spec("c"), START)
            .err()
            .expect("queue is full");
        assert_eq!(err.status, StatusCode::TOO_MANY_REQUESTS);
        // Joining a job that already exists is not a new job.
        assert!(rt.join_or_start(fake.spec("b"), START).is_ok());
        rt.shutdown();
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn cancel_kills_ffmpeg_and_removes_the_partial_output() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        wait_until("running", || is_running(&job)).await;
        wait_until("partial file", || !fake.files(".part").is_empty()).await;
        wait_until("pid", || fake.pid().is_some()).await;
        let pid = fake.pid().unwrap();
        assert!(pid_alive(&pid));

        assert!(matches!(rt.cancel("k"), CancelOutcome::Cancelled));
        assert_eq!(job.wait_final().await, Phase::Cancelled);
        assert!(rt.lookup("k").is_none());
        wait_until("ffmpeg to die", || !pid_alive(&pid)).await;
        wait_until("partial removed", || fake.files(".part").is_empty()).await;
        assert!(fake.files(".mp4").is_empty());
        // Cancelling again is harmless.
        assert!(matches!(rt.cancel("k"), CancelOutcome::NotRunning));
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn cancelling_a_queued_job_never_starts_ffmpeg_for_it() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let rt = runtime(
            &fake,
            Limits {
                max_concurrent: 1,
                ..Limits::default()
            },
        );
        let (a, _) = rt.join_or_start(fake.spec("a"), START).unwrap();
        wait_until("a running", || is_running(&a) && fake.runs() == 1).await;
        let (b, _) = rt.join_or_start(fake.spec("b"), START).unwrap();
        assert!(matches!(rt.cancel("b"), CancelOutcome::Cancelled));
        assert_eq!(b.wait_final().await, Phase::Cancelled);
        assert!(is_running(&a), "the running job is untouched");
        assert_eq!(fake.runs(), 1);
        rt.shutdown();
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn a_cancelled_file_can_be_converted_again_without_touching_the_old_partial() {
        let fake = fake_ffmpeg("00:00:10.00", 4, "0.05", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let (first, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        wait_until("running", || is_running(&first)).await;
        assert!(matches!(rt.cancel("k"), CancelOutcome::Cancelled));
        let (second, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_ne!(first.id, second.id);
        assert_eq!(second.wait_final().await, Phase::Done);
        assert_eq!(fake.files(".mp4"), vec!["k.mp4".to_string()]);
        assert!(fake.files(".part").is_empty());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn cancel_is_refused_while_a_stream_request_waits() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let waiting = JoinMode {
            waiter: true,
            restart_failed: true,
        };
        let (job, guard) = rt.join_or_start(fake.spec("k"), waiting).unwrap();
        wait_until("running", || is_running(&job)).await;
        assert!(matches!(rt.cancel("k"), CancelOutcome::Busy));
        assert!(is_running(&job));
        drop(guard);
        assert!(matches!(rt.cancel("k"), CancelOutcome::Cancelled));
        assert_eq!(job.wait_final().await, Phase::Cancelled);
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn a_job_nobody_asks_about_is_cancelled_and_polling_keeps_it_alive() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let limits = Limits {
            lease: Duration::from_millis(400),
            ..Limits::default()
        };
        let rt = runtime(&fake, limits);
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        wait_until("running", || is_running(&job)).await;

        // A client that polls every 100 ms for a second keeps it going.
        for _ in 0..10 {
            tokio::time::sleep(Duration::from_millis(100)).await;
            rt.lookup("k").expect("still registered").touch();
            assert!(is_running(&job));
        }
        // Then it goes quiet (the player was closed): the lease runs out.
        assert_eq!(job.wait_final().await, Phase::Cancelled);
        wait_dead(&fake).await;
        wait_until("partial removed", || fake.files(".part").is_empty()).await;
        assert!(rt.lookup("k").is_none());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn an_open_stream_request_keeps_the_job_alive_past_the_lease() {
        let fake = fake_ffmpeg("00:00:10.00", 14, "0.1", Finish::Ok);
        let limits = Limits {
            lease: Duration::from_millis(300),
            ..Limits::default()
        };
        let rt = runtime(&fake, limits);
        let waiting = JoinMode {
            waiter: true,
            restart_failed: true,
        };
        let (job, _guard) = rt.join_or_start(fake.spec("k"), waiting).unwrap();
        assert_eq!(job.wait_final().await, Phase::Done);
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn failure_is_reported_cleaned_up_and_retried_on_request() {
        let fake = fake_ffmpeg("00:00:10.00", 2, "0.05", Finish::Fail);
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_eq!(job.wait_final().await, Phase::Failed(MSG_FAILED));
        assert_eq!(
            phase_json(&job.phase()),
            json!({ "state": "failed", "percent": null, "eta_seconds": null, "error": MSG_FAILED })
        );
        assert!(fake.files(".part").is_empty());
        assert!(fake.files(".mp4").is_empty());
        // The failure stays visible to status polls...
        let remembered = rt.lookup("k").expect("failure remembered");
        assert_eq!(remembered.id, job.id);
        // ...a plain join sees it, an explicit retry starts a fresh attempt.
        let (same, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_eq!(same.id, job.id);
        let retry = JoinMode {
            waiter: false,
            restart_failed: true,
        };
        let (fresh, _) = rt.join_or_start(fake.spec("k"), retry).unwrap();
        assert_ne!(fresh.id, job.id);
        assert_eq!(fresh.wait_final().await, Phase::Failed(MSG_FAILED));
        // Dismissing the failure clears it.
        assert!(matches!(rt.cancel("k"), CancelOutcome::NotRunning));
        assert!(rt.lookup("k").is_none());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn the_hard_timeout_kills_ffmpeg() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let limits = Limits {
            hard_timeout: Duration::from_millis(500),
            ..Limits::default()
        };
        let rt = runtime(&fake, limits);
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_eq!(job.wait_final().await, Phase::Failed(MSG_TIMEOUT));
        wait_dead(&fake).await;
        assert!(fake.files(".part").is_empty());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn a_conversion_that_stops_talking_is_killed() {
        let fake = fake_ffmpeg("00:00:10.00", 1, "0.05", Finish::Silent);
        let limits = Limits {
            stall_timeout: Duration::from_millis(400),
            ..Limits::default()
        };
        let rt = runtime(&fake, limits);
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_eq!(job.wait_final().await, Phase::Failed(MSG_STALLED));
        wait_dead(&fake).await;
        assert!(fake.files(".part").is_empty());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn shutdown_kills_every_ffmpeg() {
        let fake = fake_ffmpeg("00:00:10.00", FOREVER, "0.05", Finish::Ok);
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        wait_until("running", || is_running(&job)).await;
        wait_until("pid", || fake.pid().is_some()).await;
        let pid = fake.pid().unwrap();
        rt.shutdown();
        assert_eq!(job.wait_final().await, Phase::Cancelled);
        wait_until("ffmpeg to die", || !pid_alive(&pid)).await;
        assert!(lock(&rt.registry).jobs.is_empty());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn leftover_partials_from_a_crashed_run_are_swept_on_first_use() {
        let fake = fake_ffmpeg("00:00:10.00", 2, "0.05", Finish::Ok);
        std::fs::create_dir_all(fake.cache()).unwrap();
        std::fs::write(fake.cache().join("old.7.part"), b"half").unwrap();
        std::fs::write(fake.cache().join("keep.mp4"), b"done").unwrap();
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_eq!(job.wait_final().await, Phase::Done);
        assert!(!fake.cache().join("old.7.part").exists());
        assert!(fake.cache().join("keep.mp4").exists());
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn an_already_converted_file_finishes_without_running_ffmpeg() {
        let fake = fake_ffmpeg("00:00:10.00", 2, "0.05", Finish::Ok);
        std::fs::create_dir_all(fake.cache()).unwrap();
        std::fs::write(fake.cache().join("k.mp4"), b"cached").unwrap();
        let rt = runtime(&fake, Limits::default());
        let (job, _) = rt.join_or_start(fake.spec("k"), START).unwrap();
        assert_eq!(job.wait_final().await, Phase::Done);
        assert_eq!(fake.runs(), 0);
    }

    // ---- Real ffmpeg (skipped when it is not installed) ----

    #[tokio::test]
    async fn real_ffmpeg_converts_with_monotonic_progress() {
        let Some(ffmpeg) = resolve_ffmpeg() else {
            eprintln!("skipping real ffmpeg job test: ffmpeg not found");
            return;
        };
        let dir = tempfile::tempdir().unwrap();
        let input = dir.path().join("clip.avi");
        let made = std::process::Command::new(&ffmpeg)
            .args([
                "-hide_banner",
                "-loglevel",
                "error",
                "-y",
                "-f",
                "lavfi",
                "-i",
            ])
            .arg("testsrc=size=320x240:rate=25")
            .args([
                "-f",
                "lavfi",
                "-i",
                "sine=frequency=440:sample_rate=44100",
                "-t",
                "3",
            ])
            .args(["-c:v", "mpeg4", "-q:v", "5", "-c:a", "pcm_s16le"])
            .arg(&input)
            .output()
            .unwrap();
        assert!(
            made.status.success(),
            "{}",
            String::from_utf8_lossy(&made.stderr)
        );
        let rt = Arc::new(TranscodeRuntime::new(Some(ffmpeg.clone())));
        let spec = JobSpec {
            ffmpeg,
            input,
            dir: dir.path().join("cache"),
            key: "real".to_string(),
        };
        let (job, _) = rt.join_or_start(spec, START).unwrap();
        let mut seen: Vec<u8> = Vec::new();
        while !job.phase().is_final() {
            if let Phase::Running {
                percent: Some(p), ..
            } = job.phase()
            {
                seen.push(p);
            }
            tokio::time::sleep(Duration::from_millis(5)).await;
        }
        assert_eq!(job.phase(), Phase::Done);
        assert!(seen.windows(2).all(|w| w[0] <= w[1]), "{seen:?}");
        assert!(dir.path().join("cache/real.mp4").metadata().unwrap().len() > 0);
        assert!(!dir
            .path()
            .join("cache")
            .read_dir()
            .unwrap()
            .flatten()
            .any(|e| { e.file_name().to_string_lossy().ends_with(".part") }));
    }
}
