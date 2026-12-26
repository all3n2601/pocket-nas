use std::path::{Path, PathBuf};

use axum::body::Body;
use axum::extract::Request;
use axum::http::{header, Method, Response, StatusCode};
use axum::response::IntoResponse;
use axum::Json;
use serde_json::json;

#[cfg(web_dist_embed)]
mod embedded {
    use rust_embed::Embed;

    #[derive(Embed)]
    #[folder = "../web/dist"]
    struct WebDist;

    pub fn get(path: &str) -> Option<Vec<u8>> {
        WebDist::get(path).map(|file| file.data.into_owned())
    }
}

#[cfg(not(web_dist_embed))]
mod embedded {
    // Without web/dist nothing is embedded, but the dependency stays declared. Name it so the
    // `unused_dependencies` lint does not fire on a checkout where the web UI is not built.
    use rust_embed as _;

    pub fn get(_path: &str) -> Option<Vec<u8>> {
        None
    }
}

pub async fn fallback(req: Request) -> Response<Body> {
    let path = req.uri().path().to_string();
    if path == "/api" || path.starts_with("/api/") {
        return (
            StatusCode::NOT_FOUND,
            Json(json!({ "error": "not found" })),
        )
            .into_response();
    }
    if req.method() != Method::GET && req.method() != Method::HEAD {
        return StatusCode::NOT_FOUND.into_response();
    }

    let rel = path.trim_start_matches('/');
    if !rel.is_empty() {
        if let Some(bytes) = lookup(rel) {
            return file_response(rel, bytes);
        }
    }
    if let Some(bytes) = lookup("index.html") {
        return file_response("index.html", bytes);
    }
    if rel.is_empty() {
        return (
            StatusCode::OK,
            [(header::CONTENT_TYPE, "text/plain; charset=utf-8")],
            "The web UI has not been built.",
        )
            .into_response();
    }
    StatusCode::NOT_FOUND.into_response()
}

fn lookup(rel: &str) -> Option<Vec<u8>> {
    let normalized = normalize_asset_path(rel)?;
    if normalized.is_empty() {
        return None;
    }
    if let Some(dist) = disk_dist() {
        return read_inside(&dist, &normalized);
    }
    embedded::get(&normalized)
}

fn disk_dist() -> Option<PathBuf> {
    let mut candidates = Vec::new();
    if let Ok(cwd) = std::env::current_dir() {
        candidates.push(cwd.join("web").join("dist"));
        if let Some(parent) = cwd.parent() {
            candidates.push(parent.join("web").join("dist"));
        }
    }
    let manifest = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
    candidates.push(manifest.join("..").join("web").join("dist"));
    if let Ok(exe) = std::env::current_exe() {
        if let Some(dir) = exe.parent() {
            candidates.push(dir.join("web").join("dist"));
            if let Some(parent) = dir.parent() {
                candidates.push(parent.join("web").join("dist"));
            }
        }
    }
    candidates
        .into_iter()
        .find(|dir| dir.join("index.html").is_file())
}

fn read_inside(root: &Path, rel: &str) -> Option<Vec<u8>> {
    let root = dunce::canonicalize(root).ok()?;
    let mut path = root.clone();
    for segment in rel.split('/') {
        if segment.is_empty() || segment == "." || segment == ".." {
            return None;
        }
        path.push(segment);
    }
    let canon = dunce::canonicalize(&path).ok()?;
    if !crate::paths::is_inside(&root, &canon) || !canon.is_file() {
        return None;
    }
    std::fs::read(canon).ok()
}

fn normalize_asset_path(raw: &str) -> Option<String> {
    let decoded = percent_decode(raw)?;
    let mut parts = Vec::new();
    for segment in decoded.split(['/', '\\']) {
        if segment.is_empty() || segment == "." {
            continue;
        }
        if segment == ".." || segment.contains('\0') || segment.contains(':') {
            return None;
        }
        parts.push(segment.to_string());
    }
    Some(parts.join("/"))
}

fn percent_decode(raw: &str) -> Option<String> {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%' && index + 2 < bytes.len() {
            let hex = std::str::from_utf8(&bytes[index + 1..index + 3]).ok()?;
            let byte = u8::from_str_radix(hex, 16).ok()?;
            if byte == 0 {
                return None;
            }
            out.push(byte);
            index += 3;
        } else {
            out.push(bytes[index]);
            index += 1;
        }
    }
    String::from_utf8(out).ok()
}

fn file_response(rel: &str, bytes: Vec<u8>) -> Response<Body> {
    Response::builder()
        .status(StatusCode::OK)
        .header(header::CONTENT_TYPE, content_type(rel))
        .header(header::CONTENT_LENGTH, bytes.len())
        .body(Body::from(bytes))
        .unwrap_or_else(|_| StatusCode::INTERNAL_SERVER_ERROR.into_response())
}

fn content_type(path: &str) -> &'static str {
    let lower = path.to_ascii_lowercase();
    if lower.ends_with(".html") {
        "text/html; charset=utf-8"
    } else if lower.ends_with(".css") {
        "text/css; charset=utf-8"
    } else if lower.ends_with(".js") || lower.ends_with(".mjs") {
        "text/javascript; charset=utf-8"
    } else if lower.ends_with(".json") || lower.ends_with(".map") {
        "application/json"
    } else if lower.ends_with(".svg") {
        "image/svg+xml"
    } else if lower.ends_with(".png") {
        "image/png"
    } else if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg"
    } else if lower.ends_with(".gif") {
        "image/gif"
    } else if lower.ends_with(".webp") {
        "image/webp"
    } else if lower.ends_with(".ico") {
        "image/x-icon"
    } else if lower.ends_with(".woff2") {
        "font/woff2"
    } else if lower.ends_with(".woff") {
        "font/woff"
    } else if lower.ends_with(".wasm") {
        "application/wasm"
    } else if lower.ends_with(".txt") {
        "text/plain; charset=utf-8"
    } else {
        "application/octet-stream"
    }
}
