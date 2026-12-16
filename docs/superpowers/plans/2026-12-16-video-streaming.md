# Video Streaming Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Videos play from the server as they arrive, with seeking, on web and in the Flutter app, instead of downloading first.

**Architecture:** The existing download handler learns HTTP Range (`206`/`416`) through a small pure parser module and a bounded file reader, so nothing is buffered. The web lightbox already plays `<video>`; it gains a decode-error fallback and a real-server seek test. Flutter adds `video_player` behind a thin `VideoBackend` seam so the screen is widget-testable.

**Tech Stack:** Rust axum 0.8 + tokio; React 19 + Vitest + Playwright; Flutter + `video_player` (Android, iOS, macOS).

**Spec:** `docs/superpowers/specs/2026-12-16-video-streaming-design.md`

## Global Constraints

- Existing `200` download behaviour, headers, auth (`auth::require`), path jail (`paths::resolve_existing_file`) and the `.hearth-trash` protection do not change. All existing tests keep passing.
- Only a single `bytes=` range is served. Multi-range, malformed, or `If-Range` requests get the full `200`. Unit name is case-insensitive.
- Every download response carries `Accept-Ranges: bytes`.
- No new server dependency. Flutter adds only `video_player`.
- `API.md` is updated in the same change as the server behaviour.
- Playable-in-app formats: `.mp4`, `.mov`, `.m4v`, `.webm`. Other video kinds (e.g. `.mkv`) keep today's download behaviour.
- Tests are written first and seen failing before the code.

## Review Focus

- Zero-byte file: no Range gives `200` with length `0`; any Range gives `416`. (Task 1 test `empty_file_is_unsatisfiable`, Task 2 test `empty_file_range_is_416`.)
- `bytes=-0` is `416`; reversed `bytes=9-5` is ignored and answers `200`; `Bytes=0-3` works. (Task 1 parser tests.)
- Safari probes with `bytes=0-1`: must be `206` with `Content-Range: bytes 0-1/total` and length 2. (Task 2 test `probe_range_returns_two_bytes`.)
- A video the browser cannot decode must show an error with a Download link, not a blank player. (Task 3 `Lightbox.test.tsx`.)
- Token rejected mid-playback (`401`) or an unsupported file must end in the player's error state with "Download instead", not a spinner. (Task 4 `video_player_screen_test.dart`.)

---

### Task 1: Range header parser

**Files:**
- Create: `server/src/range.rs`
- Modify: `server/src/lib.rs` (add `pub mod range;` beside the other `mod` lines)
- Test: unit tests in `server/src/range.rs`

**Interfaces:**
- Produces: `pub enum RangeOutcome { Full, Partial { start: u64, end: u64 }, Unsatisfiable }` (`end` inclusive, always `< total`) and `pub fn parse_range(header: Option<&str>, total: u64) -> RangeOutcome`.

- [ ] **Step 1: Write the failing tests** in a `#[cfg(test)] mod tests` of `range.rs`, all with `total = 10` unless noted. Names and assertions:
  - `no_header_is_full`: `None` → `Full`.
  - `closed_range`: `"bytes=2-5"` → `Partial{2,5}`.
  - `end_is_clamped`: `"bytes=2-99"` → `Partial{2,9}`.
  - `open_ended`: `"bytes=4-"` → `Partial{4,9}`.
  - `suffix`: `"bytes=-3"` → `Partial{7,9}`; `"bytes=-99"` → `Partial{0,9}`.
  - `probe_range`: `"bytes=0-1"` → `Partial{0,1}`.
  - `start_past_end_is_unsatisfiable`: `"bytes=10-"` and `"bytes=10-12"` → `Unsatisfiable`.
  - `zero_suffix_is_unsatisfiable`: `"bytes=-0"` → `Unsatisfiable`.
  - `empty_file_is_unsatisfiable` (total 0): `"bytes=0-"` and `"bytes=-5"` → `Unsatisfiable`.
  - `reversed_is_ignored`: `"bytes=9-5"` → `Full`.
  - `multi_range_is_ignored`: `"bytes=0-1,4-5"` → `Full`.
  - `other_unit_or_garbage_is_ignored`: `"items=0-1"`, `"bytes="`, `"bytes=a-b"`, `"bytes=-"`, `""` → `Full`.
  - `unit_is_case_insensitive_and_trimmed`: `" Bytes=0-3 "` → `Partial{0,3}`.
  - `huge_numbers_do_not_overflow`: `"bytes=0-99999999999999999999999"` → `Full` (unparsable), `"bytes=18446744073709551615-"` → `Unsatisfiable`.
- [ ] **Step 2: Run** `cd server && cargo test range::` — expected: compile error / FAIL (module empty).
- [ ] **Step 3: Implement** `RangeOutcome` and `parse_range` exactly as the interface above. Approach: trim, split on `=` for the unit (compare `eq_ignore_ascii_case("bytes")`), reject if the spec contains `,`, split once on `-`, parse numbers as `u64` (parse failure → `Full`), then apply the cases above.
- [ ] **Step 4: Run** `cd server && cargo test range::` — expected: all pass.
- [ ] **Step 5: Commit**
```bash
git add server/src/range.rs server/src/lib.rs
git commit -m "feat(server): range header parser"
```

---

### Task 2: Range-aware download, mime types, API.md

**Files:**
- Modify: `server/src/files.rs` (`download`, lines ~275-310), `server/src/paths.rs` (`content_type_for`, add `.webm` → `video/webm`, `.m4v` → `video/x-m4v`), `API.md` (download section)
- Test: `server/tests/api.rs`

**Interfaces:**
- Consumes: `range::{parse_range, RangeOutcome}` from Task 1.
- Produces: `GET /api/v1/shares/{id}/download` behaviour per `API.md` below; no signature change.

Test helpers: reuse `start`, `setup`, and the login pattern in `server/tests/api.rs`; write the share file directly into the `tempfile` share directory. Use a 2 MB deterministic file `clip.mp4` whose byte `i` is `(i % 251) as u8` so slices are checkable. Send ranges with `reqwest` `.header("Range", ...)`.

- [ ] **Step 1: Write the failing tests** in `server/tests/api.rs`:
  - `download_advertises_ranges`: plain GET → `200`, `Accept-Ranges: bytes`, full length and body unchanged.
  - `range_returns_partial_content`: `bytes=100-199` → `206`, `Content-Range: bytes 100-199/2097152`, `Content-Length: 100`, body equals bytes 100..=199.
  - `open_ended_and_suffix_ranges`: `bytes=2097000-` → last 152 bytes; `bytes=-10` → last 10 bytes; both `206`.
  - `probe_range_returns_two_bytes`: `bytes=0-1` → `206`, `Content-Range: bytes 0-1/2097152`, 2 bytes.
  - `range_end_is_clamped`: `bytes=2097100-9999999` → `206`, `Content-Range: bytes 2097100-2097151/2097152`.
  - `range_past_end_is_416`: `bytes=3000000-` → `416`, `Content-Range: bytes */2097152`, JSON error body.
  - `malformed_and_multi_range_fall_back_to_full`: `bytes=9-5`, `bytes=0-1,5-6`, `items=0-1` → `200` with full length.
  - `if_range_falls_back_to_full`: `Range: bytes=0-9` plus `If-Range: "x"` → `200`.
  - `empty_file_range_is_416`: zero-byte file: plain GET → `200` length `0`; `bytes=0-` → `416`.
  - `range_keeps_headers`: `206` still has the video `Content-Type` and inline `Content-Disposition` when `inline=true`.
  - `range_requires_login`: unauthenticated Range request → `401`.
  - `range_cannot_reach_the_trash_folder`: Range request for `.hearth-trash/x` → same `400` as without Range.
  - `webm_and_m4v_have_video_types`: files `a.webm`, `b.m4v` download with `video/webm`, `video/x-m4v`.
- [ ] **Step 2: Run** `cd server && cargo test --test api range download webm` (run each filter) — expected: FAIL (no `Accept-Ranges`, `200` instead of `206`).
- [ ] **Step 3: Implement** in `download`: after resolving and opening the file, call `parse_range(headers.get(RANGE).and_then(|v| v.to_str().ok()), len)`, ignoring the header entirely when `If-Range` is present. `Full` → current behaviour plus `Accept-Ranges: bytes`. `Partial{start,end}` → `file.seek(SeekFrom::Start(start))`, body = `ReaderStream::new(file.take(end - start + 1))`, status `206`, `Content-Range`, `Content-Length = end - start + 1`, same `Content-Type`/`Content-Disposition` as `Full`. `Unsatisfiable` → `416` with `Content-Range: bytes */len` and a JSON body built the same way other `ApiError`s render (add an `ApiError::range_not_satisfiable(total: u64)` in `server/src/error.rs` that sets that header). Use `tokio::io::{AsyncReadExt, AsyncSeekExt}`.
- [ ] **Step 4: Update `API.md`** download section: add `Accept-Ranges: bytes`; document single-range `206`, `Content-Range`, `416`, and that multi-range/malformed/`If-Range` return the full `200`; add `video/webm` and `video/x-m4v` to the guessed types.
- [ ] **Step 5: Run** `cd server && cargo test` — expected: all server tests pass (existing 49 unit + 45 integration plus the new ones).
- [ ] **Step 6: Commit**
```bash
git add server API.md
git commit -m "feat(server): HTTP range requests on download"
```

---

### Task 3: Web lightbox fallback and real-server seek test

**Files:**
- Modify: `web/src/screens/files/Lightbox.tsx`, `web/src/screens/Files.tsx` and `web/src/screens/Library.tsx` (pass the download link), `web/src/screens/files/files.css`
- Create: `web/e2e/stream.spec.ts`, `web/e2e/fixtures/clip.webm`
- Modify: `web/e2e/paths.mjs` (instance `stream: { port: 8794 }`), `web/playwright.config.ts` (webServer entry + project `stream` for `stream.spec.ts`, desktop viewport), `web/e2e/prepare.mjs` / `global-setup.ts` if they create the instance directories
- Test: `web/src/screens/files/Lightbox.test.tsx`, `web/e2e/stream.spec.ts`

**Interfaces:**
- Produces: `Lightbox` gets an optional prop `downloadHref?: string`. When the video fails to load it shows a role `alert` reading "This video can't be played in your browser." and, if `downloadHref` is set, a link "Download instead" pointing at it. `Files.tsx` passes `downloadUrl(activeShareId, openFile.path)`; `Library.tsx` passes the matching download URL for the opened asset.

- [ ] **Step 1: Write the failing unit tests** in `Lightbox.test.tsx`:
  - `shows an error and a download link when the video fails`: render video kind with `downloadHref="/d"`, `fireEvent.error(video)`, expect the alert text and a link named "Download instead" with `href="/d"`.
  - `omits the link when no download address is given`.
  - `an image never shows the video error`.
- [ ] **Step 2: Run** `cd web && npx vitest run src/screens/files/Lightbox.test.tsx` — expected: FAIL.
- [ ] **Step 3: Implement** the `onError` handler on `<video>` with local state, the alert and link, minimal CSS in the existing token style, and pass `downloadHref` from both callers.
- [ ] **Step 4: Run** the unit test again — expected: PASS.
- [ ] **Step 5: Create the fixture** (one-time; commit the result): `ffmpeg -f lavfi -i testsrc=duration=4:size=64x64:rate=10 -c:v libvpx -b:v 50k -an web/e2e/fixtures/clip.webm` (under ~20 KB, VP8 so Playwright's Chromium decodes it).
- [ ] **Step 6: Write the failing e2e** `stream.spec.ts` against the `stream` instance (set up like `safety.spec.ts`: `/api/v1/setup`, sign in through the UI, copy `clip.webm` into the share, open Files, click the file):
  - `plays a video and seeks`: wait for the `video` element, wait until `readyState >= 2`, set `currentTime = 2`, expect `video.currentTime` ≈ 2 (±0.5) and `video.error === null`.
  - `the server answers with ranges`: collect responses for the `download` URL via `page.on('response')`; expect at least one with status `206` and a `content-range` header after the seek.
  - `a video that cannot be decoded offers a download`: copy a text file named `broken.mp4` into the share, open it, expect the alert and the "Download instead" link.
- [ ] **Step 7: Run** `cd web && npm run test:e2e -- --project=stream` (builds web and server first) — expected: pass.
- [ ] **Step 8: Run** `cd web && npm run build && npx vitest run && npm run test:e2e` — expected: all green (215 + new unit tests; 53 + new e2e).
- [ ] **Step 9: Commit**
```bash
git add web
git commit -m "feat(web): video decode fallback, streaming seek e2e"
```

---

### Task 4: Flutter video player

**Files:**
- Modify: `client/pubspec.yaml` (`video_player`), `client/lib/services/hearth_api.dart`, `client/lib/widgets/file_thumb.dart` (add `isStreamableVideo`), `client/lib/screens/files_screen.dart` (`_openEntry`), `client/ios/Runner/Info.plist`, `client/macos/Runner/Info.plist`, `client/android/app/src/main/AndroidManifest.xml`
- Create: `client/lib/services/video_backend.dart`, `client/lib/screens/video_player_screen.dart`
- Test: `client/test/video_player_screen_test.dart`, additions to `client/test/api_test.dart` and `client/test/files_screen_test.dart`

**Interfaces:**
- Produces (`hearth_api.dart`): `Uri HearthApi.streamUri(int shareId, String path)` → `$baseUrl/api/v1/shares/$shareId/download` with query `path` and `inline=true`; `Map<String, String> HearthApi.streamHeaders` → `{'Authorization': 'Bearer <token>'}` when a token exists, else `{}`.
- Produces (`file_thumb.dart`): `bool isStreamableVideo(String name)` — true for `.mp4`, `.mov`, `.m4v`, `.webm` (case-insensitive).
- Produces (`video_backend.dart`):
  - `class VideoState { final bool initialized; final bool playing; final Duration position; final Duration duration; final String? error; final double aspectRatio; }` (const constructor, `copyWith`).
  - `abstract class VideoBackend implements ValueListenable<VideoState> { Future<void> initialize(); Future<void> play(); Future<void> pause(); Future<void> seekTo(Duration p); Widget buildView(); void dispose(); }`
  - `typedef VideoBackendFactory = VideoBackend Function(Uri url, Map<String, String> headers);`
  - `VideoBackend videoPlayerBackend(Uri url, Map<String, String> headers)` — real implementation wrapping `VideoPlayerController.networkUrl(url, httpHeaders: headers)`; maps `VideoPlayerValue` (`isInitialized`, `isPlaying`, `position`, `duration`, `hasError`/`errorDescription`, `aspectRatio`) into `VideoState`; `buildView()` returns `VideoPlayer(controller)`.
- Produces (`video_player_screen.dart`): `class VideoPlayerScreen extends StatefulWidget { const VideoPlayerScreen({required HearthApi api, required int shareId, required String path, required String name, VideoBackendFactory? backendFactory, required Future<void> Function() onDownload}) }`. Default factory is `videoPlayerBackend`. UI: black stage with `buildView()` centered at the aspect ratio; a spinner until initialized; a controls overlay (play/pause `IconButton`, a `Slider` for seeking with elapsed/total text, a back button, the file name) that fades in/out unless `HearthMotion.reduced`; tapping the stage toggles controls. Error state (initialization failure or `VideoState.error != null`) shows the text "This video can't be played here." and a "Download instead" button calling `onDownload`.

- [ ] **Step 1: Write the failing tests.**
  - `api_test.dart`: `streamUri carries the path and inline flag` (parse the query: `path` and `inline=true`); `streamHeaders sends the bearer token` and `streamHeaders is empty without a token`.
  - `files_screen_test.dart`: `isStreamableVideo accepts mp4 mov m4v webm in any case and rejects mkv, jpg, txt`; `tapping a video opens the player` (an entry `clip.mp4` pushes `VideoPlayerScreen`; use a fake factory injected through a new optional `videoBackendFactory` on `FilesScreen`); `tapping an mkv still downloads` (no player pushed).
  - `video_player_screen_test.dart` with a `FakeVideoBackend` (a `ValueNotifier<VideoState>` plus recorded calls): `shows a spinner until initialized`; `initializes then shows the controls and the name`; `play button calls play and pause button calls pause` (tap, `playing` flips from the fake); `dragging the seek bar calls seekTo`; `shows elapsed and total time` (e.g. `0:42 / 2:05`); `an initialize failure shows the error and Download instead`; `a backend error value after playback starts shows the error state`; `Download instead calls onDownload`; `passes the stream url and bearer header to the factory` (capture the factory arguments); `back button pops`; `disposes the backend on leave`.
- [ ] **Step 2: Run** `cd client && flutter test test/video_player_screen_test.dart test/api_test.dart test/files_screen_test.dart` — expected: FAIL (compile errors, missing symbols).
- [ ] **Step 3: Implement** in this order: add `video_player` with `flutter pub add video_player`; `streamUri`/`streamHeaders`; `isStreamableVideo`; `video_backend.dart`; `video_player_screen.dart` using `HearthScope` palette, existing `HearthMotion.reduced`, and the icon style of `devices_screen.dart`; wire `_openEntry` in `files_screen.dart` before the final `_download(entry)`: `if (isStreamableVideo(entry.name)) { push VideoPlayerScreen(... onDownload: () => _download(entry)) }`. Add the optional `videoBackendFactory` to `FilesScreen`'s constructor and pass it through.
- [ ] **Step 4: Allow plain-HTTP LAN servers to the native players** (they apply their own rules; Dio does not): in `ios/Runner/Info.plist` and `macos/Runner/Info.plist` add `NSAppTransportSecurity` → `NSAllowsLocalNetworking` = `true`; in `android/app/src/main/AndroidManifest.xml` add `android:usesCleartextTraffic="true"` to `<application>`. Validate both plists with `plutil -lint`. This is required because a home server is reached over `http://` on an IP address.
- [ ] **Step 5: Run** `cd client && flutter test && flutter analyze` — expected: all pass (105 existing + new), "No issues found".
- [ ] **Step 6: Build** `cd client && flutter build macos --debug` — expected: `✓ Built ... Hearth.app`. Then `git checkout -- client/ios/Flutter client/macos/Flutter client/macos/Runner.xcodeproj client/macos/Runner.xcworkspace` to drop CocoaPods side effects.
- [ ] **Step 7: Commit**
```bash
git add client
git commit -m "feat(client): stream videos in an in-app player"
```

---

### Task 5: Final verification and docs

**Files:**
- Modify: `README.md` (one short "Video" note: streams with seeking; MKV/AVI/HEVC need conversion, not yet supported), `docs/superpowers/specs/2026-12-16-video-streaming-design.md` (Flutter section: the app has no library browser, so the player opens from the Files screen only)

- [ ] **Step 1: Run every suite** and record the counts: `cd server && cargo test`; `cd web && npx vitest run && npm run build && npm run test:e2e`; `cd client && flutter test && flutter analyze`. Expected: all pass.
- [ ] **Step 2: Manual check against a real server** (report what was and was not exercised): start the server on a copy of a real `.mp4`, then `curl -i -H "Range: bytes=0-1" "<url>"` with a session cookie and confirm `206` and `Content-Range`. The in-app player on a real device is not exercised by automated tests; say so.
- [ ] **Step 3: Commit**
```bash
git add README.md docs
git commit -m "docs: video streaming"
```
