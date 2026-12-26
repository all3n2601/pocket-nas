//! Response headers and the cross-origin check that every request passes through.

use axum::body::Body;
use axum::extract::Request;
use axum::http::{header, HeaderName, HeaderValue, Method, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::json;

/// What the bundled web UI needs and nothing more: its own scripts and styles (React sets
/// inline `style` attributes, hence `'unsafe-inline'` for styles only), images and video from
/// the API (including `blob:` previews), same-origin requests, and no framing, plugins or
/// `<base>` tricks. There is no inline script: the theme boot code is `/theme-boot.js`.
const UI_CSP: &str = "default-src 'self'; script-src 'self'; \
style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; font-src 'self' data:; \
connect-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'";

/// For API answers: nothing may load or run from them, even if one were opened in a tab.
const API_CSP: &str = "default-src 'none'; frame-ancestors 'none'; sandbox";

const NOSNIFF: HeaderName = HeaderName::from_static("x-content-type-options");
const FRAME_OPTIONS: HeaderName = HeaderName::from_static("x-frame-options");
const REFERRER: HeaderName = HeaderName::from_static("referrer-policy");
const PERMISSIONS: HeaderName = HeaderName::from_static("permissions-policy");
const OPENER: HeaderName = HeaderName::from_static("cross-origin-opener-policy");
const CORP: HeaderName = HeaderName::from_static("cross-origin-resource-policy");

/// Adds security headers to every response and refuses cross-site writes.
pub async fn guard(req: Request, next: Next) -> Response {
    let is_api = req.uri().path().starts_with("/api/");
    if let Some(refusal) = cross_origin_write(&req) {
        return with_headers(refusal, true);
    }
    let response = next.run(req).await;
    with_headers(response, is_api)
}

/// `Some(403)` for a state-changing request that carries the session cookie and was sent by a
/// page on another origin. Browsers always send `Origin` on such requests; apps and scripts
/// that send no `Origin` are unaffected. `SameSite=Lax` already withholds the cookie from
/// cross-site requests; this also covers other sites on the same host name (another port).
fn cross_origin_write(req: &Request) -> Option<Response> {
    if matches!(*req.method(), Method::GET | Method::HEAD | Method::OPTIONS) {
        return None;
    }
    let headers = req.headers();
    if !headers.contains_key(header::COOKIE) {
        return None;
    }
    let origin = headers.get(header::ORIGIN)?.to_str().unwrap_or("");
    let authority = origin.split_once("://").map(|(_, rest)| rest).unwrap_or("");
    let same = |value: Option<&HeaderValue>| {
        value.and_then(|v| v.to_str().ok()).is_some_and(|v| !authority.is_empty() && v.trim().eq_ignore_ascii_case(authority))
    };
    // A page cannot set `Host` or `X-Forwarded-Host` on a cross-site request, so accepting the
    // forwarded host (for a reverse proxy that rewrites `Host`) does not weaken the check.
    if same(headers.get(header::HOST)) || same(headers.get("x-forwarded-host")) {
        return None;
    }
    Some((StatusCode::FORBIDDEN, Json(json!({ "error": "cross-origin request refused" }))).into_response())
}

fn with_headers(mut response: Response<Body>, is_api: bool) -> Response {
    let is_html = response
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("text/html"));
    let is_json = response
        .headers()
        .get(header::CONTENT_TYPE)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.starts_with("application/json"));
    let h = response.headers_mut();
    h.insert(NOSNIFF, HeaderValue::from_static("nosniff"));
    h.insert(FRAME_OPTIONS, HeaderValue::from_static("DENY"));
    h.insert(REFERRER, HeaderValue::from_static("no-referrer"));
    h.insert(PERMISSIONS, HeaderValue::from_static("camera=(), microphone=(), geolocation=(), payment=()"));
    h.insert(OPENER, HeaderValue::from_static("same-origin"));
    h.insert(CORP, HeaderValue::from_static("same-origin"));
    if is_html {
        h.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static(UI_CSP));
    } else if is_api {
        h.insert(header::CONTENT_SECURITY_POLICY, HeaderValue::from_static(API_CSP));
    }
    if is_api && is_json && !h.contains_key(header::CACHE_CONTROL) {
        h.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    }
    response
}

#[cfg(test)]
mod tests {
    use super::*;

    fn response(content_type: &str) -> Response {
        Response::builder().header(header::CONTENT_TYPE, content_type).body(Body::empty()).unwrap()
    }

    #[test]
    fn every_response_gets_the_basic_headers() {
        for is_api in [true, false] {
            let r = with_headers(response("application/octet-stream"), is_api);
            assert_eq!(r.headers()["x-content-type-options"], "nosniff");
            assert_eq!(r.headers()["x-frame-options"], "DENY");
            assert_eq!(r.headers()["referrer-policy"], "no-referrer");
        }
    }

    #[test]
    fn the_ui_page_gets_a_policy_that_lets_the_bundle_run() {
        let r = with_headers(response("text/html; charset=utf-8"), false);
        let csp = r.headers()[header::CONTENT_SECURITY_POLICY].to_str().unwrap();
        assert!(csp.contains("script-src 'self';"), "{csp}");
        assert!(!csp.contains("script-src 'self' 'unsafe-inline'"));
        assert!(csp.contains("frame-ancestors 'none'"));
        assert!(csp.contains("connect-src 'self'"));
        assert!(csp.contains("img-src 'self' data: blob:"));
    }

    #[test]
    fn api_answers_cannot_load_or_run_anything() {
        let r = with_headers(response("application/json"), true);
        assert_eq!(r.headers()[header::CONTENT_SECURITY_POLICY], API_CSP);
        assert_eq!(r.headers()[header::CACHE_CONTROL], "no-store");
        // File downloads keep their own caching rules.
        let file = with_headers(response("image/png"), true);
        assert!(file.headers().get(header::CACHE_CONTROL).is_none());
    }
}
