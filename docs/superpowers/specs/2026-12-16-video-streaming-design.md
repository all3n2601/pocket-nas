# Video streaming — design

Date: 2026-12-16. Status: approved by the owner in conversation. Part of [roadmap v2](2026-12-16-roadmap-v2.md), project 1.

## Intent

Videos must play from the server as they arrive, with seeking, instead of the viewer downloading the whole file first. The web lightbox already uses a `<video>` tag but the server cannot serve byte ranges, so seeking is unreliable and Safari can refuse to play. The Flutter app has no player and only downloads.

## Goals

1. The download route answers HTTP Range requests (`206`, `Accept-Ranges`, `Content-Range`, `416`), including suffix and open-ended ranges.
2. Web: videos in the Files and Photos lightbox seek and play in Chrome, Firefox and Safari.
3. Flutter: tapping a video opens a full-screen player (play/pause, seek bar, fullscreen) that streams with the login token.
4. Tests at every layer, written first.

## Non-goals

- Transcoding (MKV, AVI, HEVC): separate project needing ffmpeg. Unplayable formats show "Download instead".
- HLS or adaptive streaming, thumbnails for video, subtitles, playback position memory, casting.

## Anti-goals

- Any change to existing `200` download behaviour, headers, path jail, auth, or the trash-folder protection.
- A range request that reads more than it returns, or loads a file into memory.
- Multi-range responses (`multipart/byteranges`): not supported; fall back to the full file.

## Constraints

- `API.md` stays the contract and is updated in the same change.
- No new server dependency unless unavoidable (tower-http `ServeFile` is not used because the route has its own path resolution and headers).
- Flutter adds only the `video_player` package (Android, iOS, macOS).

## Approaches

1. **Chosen: Range support in the existing download handler.** Small, fixes the real problem, works for every client.
2. HLS segments via ffmpeg: needs ffmpeg on the host and disk for segments; no benefit on a home network.
3. Serve through `tower_http::services::ServeFile`: bypasses the app's path jail and header rules.

## Design

- **Server.** Parse the `Range` header (`bytes=a-b`, `bytes=a-`, `bytes=-n`). A single valid range: seek the file, return `206` with `Content-Range: bytes a-b/total`, `Content-Length: b-a+1`, and a body limited to that range, streamed. Range beyond the end: `416` with `Content-Range: bytes */total`. Malformed or multi-range: ignore and return the full `200`. Every response carries `Accept-Ranges: bytes`. `If-Range` is not supported; a request with it is served as a full `200`.
- **Web.** No new player. Verify seek and Safari-style Range behaviour, keep `Lightbox` as is, add an e2e test that seeks. If a video cannot be decoded, show an error with a Download link.
- **Flutter.** A `VideoPlayerScreen` using `video_player` with `httpHeaders: {Authorization: Bearer <token>}`; controls overlay in the existing theme, respects reduced motion, error state with "Download instead". The Files screen opens it for streamable video types (mp4, mov, m4v, webm). The app has no photo-library browser, so the player opens from Files only.

## Testing

- Server integration tests: full `200` carries `Accept-Ranges`; `bytes=0-9`, `bytes=5-`, `bytes=-4`; clamped end; `416`; malformed and multi-range fall back to `200`; auth still required for ranges; trash folder still unreachable; large file does not buffer.
- Web: Vitest for the lightbox error state; Playwright against the real server: video element seeks and plays.
- Flutter: widget tests for the player screen states with a fake controller.

## Left to the builder

Exact player chrome, icon drawings, how the controller is injected for tests, seek-bar styling.
