use std::net::SocketAddr;

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt()
        .with_env_filter(
            tracing_subscriber::EnvFilter::try_from_default_env()
                .unwrap_or_else(|_| tracing_subscriber::EnvFilter::new("info")),
        )
        .init();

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
