use std::net::SocketAddr;

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
        )
        .init();

    if let Some(code) = restore_command() {
        std::process::exit(code);
    }

    let bind = ["POCKET_NAS_BIND", "HEARTH_BIND", "NAS_BIND"]
        .into_iter()
        .find_map(|key| {
            std::env::var(key)
                .ok()
                .map(|value| value.trim().to_string())
                .filter(|value| !value.is_empty())
        })
        .unwrap_or_else(|| "0.0.0.0:8787".to_string());

    let listener = tokio::net::TcpListener::bind(&bind)
        .await
        .unwrap_or_else(|err| panic!("failed to bind {bind}: {err}"));
    let addr: SocketAddr = listener
        .local_addr()
        .unwrap_or_else(|err| panic!("failed to read local address: {err}"));
    tracing::info!("listening on {addr}");

    let app = pocket_nas_server::build_server_app(pocket_nas_server::default_data_dir());
    axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>())
        .with_graceful_shutdown(async {
            shutdown_signal().await;
            tracing::info!("shutting down gracefully");
        })
        .await
        .unwrap_or_else(|err| panic!("server stopped: {err}"));
    // The server has stopped cleanly: take a last database backup if the newest is over a day old.
    pocket_nas_server::backup_on_shutdown();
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
        return Some(match pocket_nas_server::restore_cli(std::path::Path::new(&file)) {
            Ok(text) => {
                print!("{text}");
                0
            }
            Err(err) => {
                eprintln!("Restore failed: {err}\nNothing was changed.");
                1
            }
        });
    }
    None
}

/// Ctrl-C, or SIGTERM from a service manager. Shutting down gracefully drops the runtime,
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
    #[cfg(not(unix))]
    let terminate = std::future::pending::<()>();
    tokio::select! {
        _ = ctrl_c => {}
        _ = terminate => {}
    }
}
