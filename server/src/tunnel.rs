//! One-click Cloudflare quick tunnel: the server runs `cloudflared` itself and reports the
//! public `https://<name>.trycloudflare.com` link it prints.
//!
//! The state lives in memory only (it is not restored after a restart) and the child process
//! is killed when the tunnel is stopped, when it fails, and when the server shuts down.

use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;

use axum::extract::State;
use axum::http::HeaderMap;
use axum::Json;
use serde_json::{json, Value};
use tokio::io::{AsyncBufRead, AsyncBufReadExt, BufReader, Lines};
use tokio::process::{Child, ChildStderr, ChildStdout, Command};
use tokio::sync::oneshot;

use crate::error::ApiError;
use crate::{auth, connect, db, sharing, AppState};

/// How long `cloudflared` may take to print its public address.
const START_TIMEOUT: Duration = Duration::from_secs(30);
/// How long stopping waits for the child to be killed and reaped.
const STOP_WAIT: Duration = Duration::from_secs(5);
/// How long to keep reading output after the process exited, to catch its last words.
const DRAIN_WAIT: Duration = Duration::from_millis(300);
const NOT_INSTALLED: &str = "cloudflared is not installed";

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Phase {
    Off,
    Starting,
    On,
    Error,
}

impl Phase {
    fn as_str(self) -> &'static str {
        match self {
            Phase::Off => "off",
            Phase::Starting => "starting",
            Phase::On => "on",
            Phase::Error => "error",
        }
    }
}

/// What a client may see of the tunnel.
#[derive(Clone, Debug)]
pub(crate) struct Snapshot {
    phase: Phase,
    url: Option<String>,
    error: Option<String>,
}

struct Inner {
    phase: Phase,
    url: Option<String>,
    error: Option<String>,
    /// Bumped on every start and stop, so a stale supervisor cannot overwrite newer state.
    generation: u64,
    stop: Option<oneshot::Sender<()>>,
    task: Option<tokio::task::JoinHandle<()>>,
}

impl Inner {
    fn snapshot(&self) -> Snapshot {
        Snapshot {
            phase: self.phase,
            url: self.url.clone(),
            error: self.error.clone(),
        }
    }

    fn fail(&mut self, message: impl Into<String>) {
        self.phase = Phase::Error;
        self.url = None;
        self.error = Some(message.into());
        self.stop = None;
        self.task = None;
    }
}

pub struct TunnelRuntime {
    inner: Mutex<Inner>,
}

impl TunnelRuntime {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(Inner {
                phase: Phase::Off,
                url: None,
                error: None,
                generation: 0,
                stop: None,
                task: None,
            }),
        }
    }

    fn lock(&self) -> MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub(crate) fn snapshot(&self) -> Snapshot {
        self.lock().snapshot()
    }

    pub(crate) fn is_on(&self) -> bool {
        self.lock().phase == Phase::On
    }

    /// The public link, only while the tunnel is up.
    pub(crate) fn public_url(&self) -> Option<String> {
        let inner = self.lock();
        (inner.phase == Phase::On)
            .then(|| inner.url.clone())
            .flatten()
    }

    /// Starts `cloudflared` unless a tunnel is already starting or on. Returns at once with
    /// the state right after the call and whether a new start was attempted.
    fn start(
        self: &Arc<Self>,
        program: Option<PathBuf>,
        port: u16,
        timeout: Duration,
    ) -> (Snapshot, bool) {
        let mut inner = self.lock();
        if matches!(inner.phase, Phase::Starting | Phase::On) {
            return (inner.snapshot(), false);
        }
        inner.generation += 1;
        let generation = inner.generation;
        inner.url = None;
        inner.error = None;
        let Some(program) = program else {
            inner.fail(NOT_INSTALLED);
            return (inner.snapshot(), true);
        };
        let spawned = Command::new(&program)
            .args(["tunnel", "--no-autoupdate", "--url"])
            .arg(format!("http://127.0.0.1:{port}"))
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true)
            .spawn();
        let mut child = match spawned {
            Ok(child) => child,
            Err(err) => {
                let message = if err.kind() == std::io::ErrorKind::NotFound {
                    NOT_INSTALLED.to_string()
                } else {
                    format!("could not start cloudflared: {err}")
                };
                inner.fail(message);
                return (inner.snapshot(), true);
            }
        };
        let (stop_tx, stop_rx) = oneshot::channel();
        let supervisor = Supervisor {
            runtime: Arc::clone(self),
            generation,
            stdout: child.stdout.take().map(|s| BufReader::new(s).lines()),
            stderr: child.stderr.take().map(|s| BufReader::new(s).lines()),
            child,
            stop: stop_rx,
            timeout,
        };
        inner.phase = Phase::Starting;
        inner.stop = Some(stop_tx);
        inner.task = Some(tokio::spawn(supervisor.run()));
        (inner.snapshot(), true)
    }

    /// Stops the tunnel and waits for the child to be killed. Also clears an error.
    /// The flag says whether a tunnel was starting or on.
    async fn stop(&self) -> (Snapshot, bool) {
        let (snapshot, stop, task, was_active) = {
            let mut inner = self.lock();
            let was_active = matches!(inner.phase, Phase::Starting | Phase::On);
            inner.generation += 1;
            inner.phase = Phase::Off;
            inner.url = None;
            inner.error = None;
            (
                inner.snapshot(),
                inner.stop.take(),
                inner.task.take(),
                was_active,
            )
        };
        if let Some(stop) = stop {
            let _ = stop.send(());
        }
        if let Some(task) = task {
            let _ = tokio::time::timeout(STOP_WAIT, task).await;
        }
        (snapshot, was_active)
    }

    fn set_on(&self, generation: u64, url: String) {
        let mut inner = self.lock();
        if inner.generation == generation && inner.phase == Phase::Starting {
            inner.phase = Phase::On;
            inner.url = Some(url);
        }
    }

    fn set_failed(&self, generation: u64, message: String) {
        let mut inner = self.lock();
        if inner.generation == generation {
            inner.fail(message);
        }
    }

    #[cfg(test)]
    pub(crate) fn force_on(&self, url: &str) {
        let mut inner = self.lock();
        inner.phase = Phase::On;
        inner.url = Some(url.to_string());
    }
}

impl Default for TunnelRuntime {
    fn default() -> Self {
        Self::new()
    }
}

/// Owns the `cloudflared` child for one start: reads its output, publishes the address,
/// and kills the process when told to stop, on timeout, or when it exits by itself.
struct Supervisor {
    runtime: Arc<TunnelRuntime>,
    generation: u64,
    child: Child,
    stdout: Option<Lines<BufReader<ChildStdout>>>,
    stderr: Option<Lines<BufReader<ChildStderr>>>,
    stop: oneshot::Receiver<()>,
    timeout: Duration,
}

impl Supervisor {
    async fn run(mut self) {
        let deadline = tokio::time::sleep(self.timeout);
        tokio::pin!(deadline);
        let mut found = false;
        let mut last_line = String::new();
        let failure = loop {
            tokio::select! {
                _ = &mut self.stop => {
                    let _ = self.child.kill().await;
                    return;
                }
                line = next_line(&mut self.stdout) => {
                    if let Some(line) = line {
                        self.on_line(&line, &mut found);
                    }
                }
                line = next_line(&mut self.stderr) => {
                    if let Some(line) = line {
                        self.on_line(&line, &mut found);
                        remember(&mut last_line, &line);
                    }
                }
                status = self.child.wait() => {
                    // Take the last words it left in the pipes before reporting.
                    let _ = tokio::time::timeout(DRAIN_WAIT, async {
                        while let Some(line) = next_line(&mut self.stderr).await {
                            remember(&mut last_line, &line);
                        }
                    })
                    .await;
                    break exit_message(status.ok(), &last_line);
                }
                _ = &mut deadline, if !found => {
                    let _ = self.child.kill().await;
                    break format!(
                        "cloudflared did not report a public address in time{}",
                        if last_line.is_empty() { String::new() } else { format!(": {last_line}") }
                    );
                }
            }
        };
        tracing::warn!("cloudflare tunnel stopped: {failure}");
        self.runtime.set_failed(self.generation, failure);
    }

    fn on_line(&self, line: &str, found: &mut bool) {
        if *found {
            return;
        }
        if let Some(url) = parse_quick_tunnel_url(line) {
            *found = true;
            tracing::info!("cloudflare tunnel is up at {url}");
            self.runtime.set_on(self.generation, url);
        }
    }
}

/// The next line from a pipe. Once the pipe ends (or fails) it waits forever, so a `select!`
/// keeps watching the other branches.
async fn next_line<R: AsyncBufRead + Unpin>(lines: &mut Option<Lines<R>>) -> Option<String> {
    let Some(reader) = lines.as_mut() else {
        return std::future::pending().await;
    };
    match reader.next_line().await {
        Ok(Some(line)) => Some(line),
        _ => {
            *lines = None;
            None
        }
    }
}

fn remember(last_line: &mut String, line: &str) {
    let line = line.trim();
    if !line.is_empty() {
        *last_line = line.chars().take(200).collect();
    }
}

fn exit_message(status: Option<std::process::ExitStatus>, last_line: &str) -> String {
    let how = match status {
        Some(status) => format!("cloudflared exited ({status})"),
        None => "cloudflared exited".to_string(),
    };
    if last_line.is_empty() {
        how
    } else {
        format!("{how}: {last_line}")
    }
}

/// The first `https://<name>.trycloudflare.com` address in a line of `cloudflared` output.
/// `api.trycloudflare.com` (the service it registers with) is not a tunnel.
pub(crate) fn parse_quick_tunnel_url(line: &str) -> Option<String> {
    for (idx, _) in line.match_indices("https://") {
        let rest = &line[idx + "https://".len()..];
        let host: String = rest
            .chars()
            .take_while(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '.')
            .collect();
        let host = host.trim_end_matches('.').to_ascii_lowercase();
        let Some(name) = host.strip_suffix(".trycloudflare.com") else {
            continue;
        };
        if name.is_empty() || name == "api" || name.contains('.') {
            continue;
        }
        return Some(format!("https://{host}"));
    }
    None
}

/// `POCKET_NAS_CLOUDFLARED` when set and non-empty, otherwise the first executable named
/// `cloudflared` on `PATH`. A configured path that does not exist means not installed,
/// not a fallback to some other binary.
pub(crate) fn resolve_cloudflared() -> Option<PathBuf> {
    if let Ok(raw) = std::env::var("POCKET_NAS_CLOUDFLARED") {
        let trimmed = raw.trim();
        if !trimmed.is_empty() {
            let path = PathBuf::from(trimmed);
            return path.is_file().then_some(path);
        }
    }
    let path_var = std::env::var_os("PATH")?;
    let names: &[&str] = if cfg!(windows) {
        &["cloudflared.exe", "cloudflared"]
    } else {
        &["cloudflared"]
    };
    std::env::split_paths(&path_var)
        .flat_map(|dir| names.iter().map(move |name| dir.join(name)))
        .find(|candidate| is_executable_file(candidate))
}

fn is_executable_file(path: &std::path::Path) -> bool {
    let Ok(meta) = path.metadata() else {
        return false;
    };
    if !meta.is_file() {
        return false;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        meta.permissions().mode() & 0o111 != 0
    }
    #[cfg(not(unix))]
    {
        true
    }
}

/// `POCKET_NAS_TUNNEL_TIMEOUT_MS` (a positive number) overrides the 30 s start timeout; for tests.
fn start_timeout() -> Duration {
    std::env::var("POCKET_NAS_TUNNEL_TIMEOUT_MS")
        .ok()
        .and_then(|raw| raw.trim().parse::<u64>().ok())
        .filter(|ms| *ms > 0)
        .map(Duration::from_millis)
        .unwrap_or(START_TIMEOUT)
}

/// True for the address `cloudflared` connects from: loopback, including `::ffff:127.0.0.1`.
pub(crate) fn is_loopback_peer(peer: Option<SocketAddr>) -> bool {
    match peer.map(|p| p.ip()) {
        Some(IpAddr::V4(ip)) => ip.is_loopback(),
        Some(IpAddr::V6(ip)) => {
            ip.is_loopback() || ip.to_ipv4_mapped().is_some_and(|v4| v4.is_loopback())
        }
        None => false,
    }
}

/// The tunnel as the API reports it; also embedded in the connect info.
pub(crate) fn status_value(state: &AppState) -> Value {
    let snapshot = state.tunnel.snapshot();
    json!({
        "state": snapshot.phase.as_str(),
        "url": snapshot.url,
        "error": snapshot.error,
        "cloudflared_installed": resolve_cloudflared().is_some(),
    })
}

/// `GET /api/v1/system/tunnel`
pub async fn status(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    auth::require(&state, &headers)?;
    Ok(Json(status_value(&state)))
}

fn log_activity(state: &AppState, actor: &str, action: &str, detail: &str) {
    let _ = state.with_conn(|conn| {
        db::log_activity(conn, actor, action, "cloudflare tunnel", detail);
        Ok(())
    });
}

/// `POST /api/v1/system/tunnel/start` (admin)
pub async fn start(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let actor = auth::require(&state, &headers)?;
    sharing::require_admin(&state, actor.id)?;
    let (snapshot, attempted) = state.tunnel.start(
        resolve_cloudflared(),
        connect::server_port(),
        start_timeout(),
    );
    if attempted && snapshot.phase == Phase::Starting {
        log_activity(&state, &actor.username, "tunnel_start", "");
    }
    Ok(Json(status_value(&state)))
}

/// `POST /api/v1/system/tunnel/stop` (admin)
pub async fn stop(
    State(state): State<AppState>,
    headers: HeaderMap,
) -> Result<Json<Value>, ApiError> {
    let actor = auth::require(&state, &headers)?;
    sharing::require_admin(&state, actor.id)?;
    let (_, was_active) = state.tunnel.stop().await;
    if was_active {
        log_activity(&state, &actor.username, "tunnel_stop", "");
    }
    Ok(Json(status_value(&state)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::http::HeaderValue;

    fn peer(ip: &str) -> Option<SocketAddr> {
        Some(SocketAddr::new(ip.parse().unwrap(), 5000))
    }

    #[test]
    fn parses_quick_tunnel_urls() {
        let line = "2024-01-01T00:00:00Z INF |  https://able-brave-cats-fly.trycloudflare.com                |";
        assert_eq!(
            parse_quick_tunnel_url(line).as_deref(),
            Some("https://able-brave-cats-fly.trycloudflare.com")
        );
        assert_eq!(
            parse_quick_tunnel_url("visit https://Foo-1.trycloudflare.com/ now").as_deref(),
            Some("https://foo-1.trycloudflare.com")
        );
        assert_eq!(
            parse_quick_tunnel_url("see https://example.com then https://x.trycloudflare.com.")
                .as_deref(),
            Some("https://x.trycloudflare.com")
        );
        for line in [
            "no url here",
            "Post \"https://api.trycloudflare.com/tunnel\": dial tcp: lookup failed",
            "https://trycloudflare.com",
            "https://.trycloudflare.com",
            "http://plain.trycloudflare.com",
            "https://x.trycloudflare.com.evil.example",
            "https://a.b.trycloudflare.com",
            "https://evil-trycloudflare.com",
        ] {
            assert_eq!(parse_quick_tunnel_url(line), None, "{line}");
        }
    }

    #[test]
    fn loopback_peers() {
        assert!(is_loopback_peer(peer("127.0.0.1")));
        assert!(is_loopback_peer(peer("::1")));
        assert!(is_loopback_peer(peer("::ffff:127.0.0.1")));
        assert!(!is_loopback_peer(peer("192.168.1.5")));
        assert!(!is_loopback_peer(peer("203.0.113.7")));
        assert!(!is_loopback_peer(peer("::ffff:203.0.113.7")));
        assert!(!is_loopback_peer(None));
    }

    #[test]
    fn proxy_headers_are_trusted_only_from_loopback_while_the_tunnel_is_on() {
        let dir = tempfile::tempdir().unwrap();
        let state = crate::new_state(dir.path().join("data"));
        // Skip when the environment already trusts every proxy.
        if state.trust_proxy {
            return;
        }
        let mut headers = HeaderMap::new();
        headers.insert("cf-connecting-ip", HeaderValue::from_static("198.51.100.9"));
        headers.insert(
            "x-forwarded-for",
            HeaderValue::from_static("192.0.2.1, 198.51.100.8"),
        );

        // Tunnel off: nothing is trusted, whatever the peer.
        assert!(!state.proxy_trusted_for(peer("127.0.0.1")));
        assert_eq!(
            auth::request_ip(&state, &headers, peer("127.0.0.1")),
            "127.0.0.1"
        );

        state.tunnel.force_on("https://x.trycloudflare.com");
        // Loopback peer (cloudflared): CF-Connecting-IP wins, then the last X-Forwarded-For entry.
        assert!(state.proxy_trusted_for(peer("127.0.0.1")));
        assert!(state.proxy_trusted_for(peer("::ffff:127.0.0.1")));
        assert_eq!(
            auth::request_ip(&state, &headers, peer("127.0.0.1")),
            "198.51.100.9"
        );
        headers.remove("cf-connecting-ip");
        assert_eq!(
            auth::request_ip(&state, &headers, peer("127.0.0.1")),
            "198.51.100.8"
        );
        headers.remove("x-forwarded-for");
        assert_eq!(
            auth::request_ip(&state, &headers, peer("127.0.0.1")),
            "127.0.0.1"
        );

        // A peer elsewhere on the network cannot borrow that trust by sending the headers.
        headers.insert("cf-connecting-ip", HeaderValue::from_static("198.51.100.9"));
        headers.insert("x-forwarded-for", HeaderValue::from_static("198.51.100.8"));
        headers.insert("x-forwarded-proto", HeaderValue::from_static("https"));
        assert!(!state.proxy_trusted_for(peer("192.168.1.20")));
        assert!(!state.proxy_trusted_for(peer("203.0.113.7")));
        assert!(!state.proxy_trusted_for(None));
        assert_eq!(
            auth::request_ip(&state, &headers, peer("203.0.113.7")),
            "203.0.113.7"
        );
        assert_eq!(auth::request_ip(&state, &headers, None), "unknown");
        assert!(!auth::should_mark_secure_cookie(
            &headers,
            state.proxy_trusted_for(peer("203.0.113.7"))
        ));
        assert!(auth::should_mark_secure_cookie(
            &headers,
            state.proxy_trusted_for(peer("127.0.0.1"))
        ));
    }
}
