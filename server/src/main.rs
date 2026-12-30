use std::future::Future;
use std::net::SocketAddr;
use std::path::Path;

use pocket_nas_server::instance::{self, LockError};
use pocket_nas_server::tray;

fn main() {
    let cli = tray::parse_args(std::env::args().skip(1));
    // Flags win over the environment. Nothing else has started yet, so this is safe.
    if let Some(dir) = &cli.data_dir {
        std::env::set_var("POCKET_NAS_DATA_DIR", dir);
    }
    if let Some(bind) = &cli.bind {
        std::env::set_var("POCKET_NAS_BIND", bind);
    }
    // A restore never starts a server, never shows a tray icon and never opens a browser. It
    // takes the data folder's single-server lock itself (see `restore_database_locked`), so a
    // running server is refused with a non-zero exit instead of being treated as "already
    // running, open it".
    if restore_requested() {
        init_logging(None);
        std::process::exit(restore_command().unwrap_or(2));
    }
    let want_tray = tray::should_start(&cli);
    let data_dir = pocket_nas_server::default_data_dir();

    // One server per data folder. A second launch from the tray (a double click) opens the
    // running one instead; from a terminal or a service it just says so and stops.
    let lock = match instance::acquire(&data_dir) {
        Ok(lock) => Some(lock),
        Err(LockError::AlreadyRunning { port }) => {
            let url = tray::running_instance_url(port);
            eprintln!(
                "Pocket NAS is already running with the data folder {}. Open {url}",
                data_dir.display()
            );
            if want_tray {
                let _ = tray::open_url(&url);
                std::process::exit(0);
            }
            std::process::exit(1);
        }
        Err(LockError::Io(err)) => {
            eprintln!(
                "warning: could not lock {}: {err}. Starting without the one-server check.",
                data_dir.display()
            );
            None
        }
    };

    // With a console of its own and no terminal to read it, logs go to a file instead.
    let release_console = want_tray && tray::console_owned_alone();
    init_logging(
        release_console
            .then(|| data_dir.join(tray::LOG_FILE))
            .as_deref(),
    );

    let bind = ["POCKET_NAS_BIND", "HEARTH_BIND", "NAS_BIND"]
        .into_iter()
        .find_map(|key| {
            std::env::var(key)
                .ok()
                .map(|value| value.trim().to_string())
                .filter(|value| !value.is_empty())
        })
        .unwrap_or_else(|| "0.0.0.0:8787".to_string());

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
        .unwrap_or_else(|err| panic!("failed to start the async runtime: {err}"));
    let listener = runtime
        .block_on(tokio::net::TcpListener::bind(&bind))
        .unwrap_or_else(|err| panic!("failed to bind {bind}: {err}"));
    let addr: SocketAddr = listener
        .local_addr()
        .unwrap_or_else(|err| panic!("failed to read local address: {err}"));
    tracing::info!("listening on {addr}");
    // Tell the person at this computer what to type on their other devices. With no terminal of
    // its own the text goes to the log file instead.
    let banner = tray::startup_banner(addr.port(), addr.ip().is_loopback());
    if release_console {
        tracing::info!("{banner}");
    } else {
        println!("{banner}");
    }
    if let Some(lock) = &lock {
        lock.record_port(addr.port());
    }
    // Starts background tasks, so it needs the runtime.
    let app = runtime.block_on(async { pocket_nas_server::build_server_app(data_dir.clone()) });

    if want_tray {
        let info = tray::TrayInfo {
            port: addr.port(),
            data_dir,
            loopback_only: addr.ip().is_loopback(),
            release_console,
        };
        if let Some(tray) = tray::Tray::prepare(info) {
            // The icon owns this thread. The server runs on its own.
            let (quit_tx, quit_rx) = tokio::sync::oneshot::channel::<()>();
            let stopped = tray.stop_guard();
            let server = std::thread::Builder::new()
                .name("pocket-nas-server".to_string())
                .spawn(move || {
                    let _stopped = stopped;
                    let _lock = lock;
                    let stop = async {
                        tokio::select! {
                            _ = shutdown_signal() => {}
                            _ = quit_rx => {}
                        }
                    };
                    runtime.block_on(serve(listener, app, stop));
                })
                .unwrap_or_else(|err| panic!("failed to start the server thread: {err}"));
            tray.run(quit_tx, server);
        }
        // No desktop session for the icon: carry on as a plain server.
    }

    let _lock = lock;
    runtime.block_on(serve(listener, app, shutdown_signal()));
}

async fn serve(
    listener: tokio::net::TcpListener,
    app: axum::Router,
    stop: impl Future<Output = ()> + Send + 'static,
) {
    axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(async move {
        stop.await;
        tracing::info!("shutting down gracefully");
    })
    .await
    .unwrap_or_else(|err| panic!("server stopped: {err}"));
    // The server has stopped cleanly: take a last database backup if the newest is over a day old.
    pocket_nas_server::backup_on_shutdown();
}

/// True when `--restore-db` is on the command line.
fn restore_requested() -> bool {
    std::env::args()
        .skip(1)
        .any(|arg| arg == "--restore-db" || arg.starts_with("--restore-db="))
}

/// `--restore-db <file>`: replaces the database from a backup file, then exits instead of serving.
/// Returns the exit code, or `None` when the flag is not present.
fn restore_command() -> Option<i32> {
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        let value = if arg == "--restore-db" {
            args.next()
        } else if let Some(rest) = arg.strip_prefix("--restore-db=") {
            Some(rest.to_string())
        } else {
            continue;
        };
        let Some(file) = value.filter(|v| !v.is_empty()) else {
            eprintln!("usage: pocket-nas-server --restore-db <backup file>");
            return Some(2);
        };
        return Some(
            match pocket_nas_server::restore_cli(std::path::Path::new(&file)) {
                Ok(text) => {
                    print!("{text}");
                    0
                }
                Err(err) => {
                    eprintln!("Restore failed: {err}\nNothing was changed.");
                    1
                }
            },
        );
    }
    None
}

/// Logs to the terminal, as always, or to `log_file` when given (Windows tray with no console).
fn init_logging(log_file: Option<&Path>) {
    let filter = tracing_subscriber::EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info"));
    if let Some(path) = log_file {
        if let Some(file) = open_log_file(path) {
            tracing_subscriber::fmt()
                .with_env_filter(filter)
                .with_ansi(false)
                .with_writer(std::sync::Mutex::new(file))
                .init();
            // Nobody sees stderr in this mode, so keep panics in the log.
            std::panic::set_hook(Box::new(|info| tracing::error!("panic: {info}")));
            return;
        }
    }
    tracing_subscriber::fmt().with_env_filter(filter).init();
}

/// Opens the log for appending. A log that has grown past 5 MB is kept as `.old` and restarted.
fn open_log_file(path: &Path) -> Option<std::fs::File> {
    const MAX_BYTES: u64 = 5 * 1024 * 1024;
    if std::fs::metadata(path).is_ok_and(|meta| meta.len() > MAX_BYTES) {
        let _ = std::fs::rename(path, path.with_extension("log.old"));
    }
    std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(path)
        .ok()
}

/// Ctrl-C, or SIGTERM from a service manager. On Windows also the console being closed and the
/// user logging off or the computer shutting down. Shutting down gracefully drops the runtime,
/// which also kills a Cloudflare tunnel's `cloudflared` child.
async fn shutdown_signal() {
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
    #[cfg(windows)]
    let terminate = async {
        use tokio::signal::windows;
        match (
            windows::ctrl_close(),
            windows::ctrl_shutdown(),
            windows::ctrl_logoff(),
            windows::ctrl_break(),
        ) {
            (Ok(mut close), Ok(mut shutdown), Ok(mut logoff), Ok(mut brk)) => {
                tokio::select! {
                    _ = close.recv() => {}
                    _ = shutdown.recv() => {}
                    _ = logoff.recv() => {}
                    _ = brk.recv() => {}
                }
            }
            _ => std::future::pending::<()>().await,
        }
    };
    #[cfg(not(any(unix, windows)))]
    let terminate = std::future::pending::<()>();
    tokio::select! {
        _ = ctrl_c => {}
        _ = terminate => {}
    }
}
