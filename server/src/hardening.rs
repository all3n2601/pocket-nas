//! Response headers and the cross-origin check that every request passes through.

use axum::body::Body;
use axum::extract::Request;
use axum::http::{header, HeaderMap, HeaderName, HeaderValue, Method, StatusCode};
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
    // The MCP endpoint answers JSON like the API does, so it gets the same headers.
    let path = req.uri().path();
    let is_api = path.starts_with("/api/") || path == "/mcp";
    if let Some(refusal) = cross_origin_write(&req) {
        return with_headers(refusal, true);
    }
    let response = next.run(req).await;
    with_headers(response, is_api)
}

/// True when the `Origin` header names the host the request was addressed to: `Host`, or, behind
/// a reverse proxy or tunnel that rewrites `Host`, any entry of `X-Forwarded-Host` (a chain of
/// proxies sends a comma separated list). The comparison is on `host[:port]` and ignores case,
/// so `NAS.local:8787`, a Tailscale name, an IPv6 literal and a public name behind HTTPS (no
/// port) all work. A page on another site cannot set either header: `Host` is the browser's,
/// and a custom header needs a CORS preflight that this server never grants.
pub(crate) fn origin_matches_host(headers: &HeaderMap) -> bool {
    let Some(origin) = headers.get(header::ORIGIN).and_then(|v| v.to_str().ok()) else {
        return false;
    };
    let authority = origin.split_once("://").map(|(_, rest)| rest).unwrap_or("");
    if authority.is_empty() || authority.contains('/') {
        return false;
    }
    let same = |value: &str| value.trim().eq_ignore_ascii_case(authority);
    let host = headers.get(header::HOST).and_then(|v| v.to_str().ok());
    let forwarded = headers
        .get("x-forwarded-host")
        .and_then(|v| v.to_str().ok());
    host.is_some_and(same) || forwarded.is_some_and(|list| list.split(',').any(same))
}

/// `Some(403)` for a state-changing request that carries the session cookie and was sent by a
/// page on another origin. Browsers always send `Origin` on such requests; apps and scripts
/// that send no `Origin` (the phone and Mac app use a bearer token and no cookie) are
/// unaffected. `SameSite=Lax` already withholds the cookie from cross-site requests; this also
/// covers other sites on the same host name (another port).
fn cross_origin_write(req: &Request) -> Option<Response> {
    if matches!(*req.method(), Method::GET | Method::HEAD | Method::OPTIONS) {
        return None;
    }
    let headers = req.headers();
    if !headers.contains_key(header::COOKIE) {
        return None;
    }
    headers.get(header::ORIGIN)?;
    if origin_matches_host(headers) {
        return None;
    }
    // Browsers label every request with `Sec-Fetch-Site`, and a page cannot change it. A proxy
    // that rewrites `Host` without sending `X-Forwarded-Host` still leaves this intact.
    if headers.get("sec-fetch-site").and_then(|v| v.to_str().ok()) == Some("same-origin") {
        return None;
    }
    Some(
        (
            StatusCode::FORBIDDEN,
            Json(json!({ "error": "cross-origin request refused" })),
        )
            .into_response(),
    )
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
    h.insert(
        PERMISSIONS,
        HeaderValue::from_static("camera=(), microphone=(), geolocation=(), payment=()"),
    );
    h.insert(OPENER, HeaderValue::from_static("same-origin"));
    h.insert(CORP, HeaderValue::from_static("same-origin"));
    if is_html {
        h.insert(
            header::CONTENT_SECURITY_POLICY,
            HeaderValue::from_static(UI_CSP),
        );
    } else if is_api {
        h.insert(
            header::CONTENT_SECURITY_POLICY,
            HeaderValue::from_static(API_CSP),
        );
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
        Response::builder()
            .header(header::CONTENT_TYPE, content_type)
            .body(Body::empty())
            .unwrap()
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
        let csp = r.headers()[header::CONTENT_SECURITY_POLICY]
            .to_str()
            .unwrap();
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

    fn headers(pairs: &[(&str, &str)]) -> HeaderMap {
        let mut map = HeaderMap::new();
        for (k, v) in pairs {
            map.append(
                HeaderName::from_bytes(k.as_bytes()).unwrap(),
                HeaderValue::from_str(v).unwrap(),
            );
        }
        map
    }

    #[test]
    fn origin_matches_the_host_the_browser_used() {
        // LAN name, `.local`, a Tailscale name, an address, IPv6, Vite's dev server.
        for (host, origin) in [
            ("192.168.1.20:8787", "http://192.168.1.20:8787"),
            ("mac-mini.local:8787", "http://mac-mini.local:8787"),
            ("NAS.local:8787", "http://nas.LOCAL:8787"),
            ("mac.tail1234.ts.net", "https://mac.tail1234.ts.net"),
            (
                "mac.tail1234.ts.net:8443",
                "https://mac.tail1234.ts.net:8443",
            ),
            ("[::1]:8787", "http://[::1]:8787"),
            ("localhost:5173", "http://localhost:5173"),
        ] {
            assert!(
                origin_matches_host(&headers(&[("host", host), ("origin", origin)])),
                "{host} vs {origin}"
            );
        }
    }

    #[test]
    fn origin_matches_the_forwarded_host_behind_a_proxy_or_tunnel() {
        // The proxy rewrites Host to the local address and says what the browser used.
        let proxied = |forwarded: &str| {
            headers(&[
                ("host", "127.0.0.1:8787"),
                ("x-forwarded-host", forwarded),
                ("x-forwarded-proto", "https"),
                ("origin", "https://nas.example.com"),
            ])
        };
        assert!(origin_matches_host(&proxied("nas.example.com")));
        assert!(origin_matches_host(&proxied("NAS.example.com")));
        assert!(
            origin_matches_host(&proxied("nas.example.com, edge.internal:8080")),
            "a chain of proxies"
        );
        assert!(!origin_matches_host(&proxied("other.example.com")));
        assert!(!origin_matches_host(&proxied(
            "nas.example.com.evil.example"
        )));
    }

    #[test]
    fn origin_never_matches_when_it_is_missing_opaque_or_malformed() {
        let host = ("host", "nas.local:8787");
        assert!(!origin_matches_host(&headers(&[host])));
        for origin in [
            "null",
            "http://",
            "nas.local:8787",
            "http://nas.local:8787/path",
            "http://evil.example",
            "http://nas.local:8788",
        ] {
            assert!(
                !origin_matches_host(&headers(&[host, ("origin", origin)])),
                "{origin}"
            );
        }
    }
}
