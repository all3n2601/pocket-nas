# Login Protection, Devices and Recycle Bin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add login lockout, a devices/sessions manager and a 30-day recycle bin across the Rust server, the web UI and the Flutter app.

**Architecture:** The server gains three small modules (`ratelimit.rs`, `sessions.rs`, `trash.rs`) plus additive SQLite migrations. Lockout counters live in memory; sessions gain metadata columns; trash is a hidden per-share folder plus a `trash_items` table. Web and Flutter add API calls and screens in the existing design language.

**Tech Stack:** Rust (axum, rusqlite, tokio, chrono), React 19 + Vite + Vitest + Playwright, Flutter with `flutter_test` and the fake Dio adapter in `client/test/support/fakes.dart`.

**Spec:** `docs/superpowers/specs/2026-12-16-safety-and-devices-design.md`

Work on a new branch `safety-devices` from `main`. Do not commit generated Flutter/Pod files (`client/ios/Podfile`, `client/macos/Podfile*`, `*.xcconfig`, `project.pbxproj`).

## Global Constraints

- Single-process, single-SQLite design. No new heavy dependencies; the lockout tracker uses the standard library.
- Schema changes are additive and migrate existing databases on startup; existing sessions stay valid.
- Existing API responses and app flows keep their shape. All additions are new fields, endpoints, or optional request fields. `DELETE /api/v1/shares/{id}/files` still returns `204`.
- `API.md` is updated in the same change as each endpoint. Existing tests keep passing.
- The existing path jail in `paths.rs` applies to every file operation. Moves are same-volume renames (trash lives inside the share).
- Lockout: failed login (wrong password or unknown user) counts per lowercased username and per client IP in a sliding 15-minute window. 5 failures lock the username for 15 minutes from the last failure. 20 failures from one IP block that IP for 15 minutes. Success clears the username counter only. While locked: `429` `{"error":"too many attempts","retry_after_seconds":N}` plus `Retry-After`; a correct password does not bypass it. Map capped at 10,000 keys, oldest dropped first.
- Client IP is the TCP peer address; `X-Forwarded-For` is honored only when env `HEARTH_TRUST_PROXY=1`; no peer address means the key `unknown`.
- Unknown usernames take the same path: verify against a fixed dummy argon2 hash.
- Sessions gain `id` (16 hex chars, unique), `device_name` (default `Unknown device`), `user_agent`, `ip`, `last_seen_at`. `device_name` from the request is trimmed, 1 to 64 chars, no control characters; otherwise derived from `User-Agent`. Last seen updates at most once per minute per session. The session `id` never authenticates.
- Trash: items move to `{share_root}/.hearth-trash/{id}` (`id` = 16 random hex chars). The name `.hearth-trash` at a share root is hidden from listings and rejected as the first path component by every file operation and the backup folder setting. Retention is 30 days (constant). Retention task runs at startup and every 6 hours; it skips items on offline shares and drops rows whose stored file is missing.
- Restore: original path; missing parents recreated; taken names get the existing keep-both rule (`name (2).ext`). `404` unknown, `403` read-only, `503` offline.
- All new UI uses the existing tokens, art module, and reduced-motion rules. Web copy: lockout message is "Too many attempts. Try again in N minutes." (N rounded up; "Try again in a minute." for 60 seconds or less).
- Failing test first for every behavior; run it and watch it fail.

## Review Focus

- Correct password while locked is refused, and works again once the lock expires; another username is unaffected. (Task 1, Task 2)
- Two files with the same name deleted at different times restore as `name.ext` and `name (2).ext`; restoring when the parent folder was also trashed recreates it. (Task 6)
- Revoking the current device from the Devices list behaves like logout: cookie cleared, next request is `401`, UI returns to the login screen. (Task 4, Task 9)
- Restore, permanent delete and retention on a read-only or offline share: `403` / `503` / skipped, nothing deleted. (Task 6)
- An existing database from before this change opens, keeps its sessions valid, and `last_seen_at` is not written on every request. (Task 3)

---

## Server

### Task 1: Lockout tracker

**Files:**
- Create: `server/src/ratelimit.rs`
- Modify: `server/src/lib.rs` (`mod ratelimit;`)
- Test: unit tests inside `server/src/ratelimit.rs`

**Interfaces:**
- Produces:
  - `pub const MAX_USER_FAILURES: u32 = 5; pub const MAX_IP_FAILURES: u32 = 20; pub const WINDOW_SECS: u64 = 900; pub const LOCK_SECS: u64 = 900; pub const MAX_KEYS: usize = 10_000;`
  - `pub struct LoginLimiter` with `pub fn new() -> Self`, `pub fn check(&self, username: &str, ip: &str, now: u64) -> Result<(), u64>` (`Err(retry_after_secs)`, at least 1), `pub fn record_failure(&self, username: &str, ip: &str, now: u64)`, `pub fn record_success(&self, username: &str)`, and `#[cfg(test)] fn key_count(&self) -> usize`. `now` is unix seconds. Usernames are trimmed and lowercased.

- [ ] **Step 1: Write failing unit tests** in `ratelimit.rs`: `four_failures_do_not_lock`; `fifth_failure_locks_with_full_retry_after` (`check(..)==Err(900)` right after the 5th at the same `now`); `retry_after_counts_down` (`Err(600)` at `now+300`); `lock_expires` (`Ok` at `now+900`); `other_username_unaffected`; `usernames_are_case_and_space_insensitive` (`" Ada "` and `"ada"` share a counter); `ip_cap_applies_across_usernames` (20 failures over 20 usernames → `check("new", ip)` is `Err`); `success_clears_username_but_not_ip` (4 user failures, success, 4 more → still `Ok`; and ip failures persist); `old_failures_leave_the_window` (4 failures, then one at `now+901` → still `Ok`); `map_is_capped` (10,001 distinct usernames → `key_count() <= 10_000`).
- [ ] **Step 2: Run** `cargo test --manifest-path server/Cargo.toml ratelimit` — Expected: FAIL (module missing).
- [ ] **Step 3: Implement** `LoginLimiter` behind a `Mutex`; store failure timestamps per key (`HashMap<String, Vec<u64>>` for user and ip separately), prune timestamps older than `WINDOW_SECS` on access, drop the key with the oldest last-failure when over `MAX_KEYS`.
- [ ] **Step 4: Run** the same command — Expected: all PASS.
- [ ] **Step 5: Commit** `feat(server): login failure tracker`.

---

### Task 2: Enforce lockout on login

**Files:**
- Modify: `server/src/error.rs` (add `retry_after: Option<u64>` to `ApiError`, set `None` in `new`; add `pub fn too_many(retry_after: u64) -> Self` with status `429`, message `"too many attempts"`; `IntoResponse` adds `retry_after_seconds` to the JSON body and a `Retry-After` header when set)
- Modify: `server/src/lib.rs` (`AppState` gains `limiter: Arc<LoginLimiter>` and `trust_proxy: bool` read from `HEARTH_TRUST_PROXY=="1"`; add `pub(crate) fn new_state(data_dir: PathBuf) -> AppState` used by `build_app`)
- Modify: `server/src/auth.rs` (`login` consults the limiter; dummy-hash verification; `pub(crate) fn client_ip(headers: &HeaderMap, peer: Option<SocketAddr>, trust_proxy: bool) -> String`)
- Modify: `server/src/main.rs` (serve with `into_make_service_with_connect_info::<SocketAddr>()`)
- Modify: `API.md` (login section: `429` body and header; lockout policy)
- Test: `server/tests/api.rs`, unit tests for `client_ip` in `auth.rs`

**Interfaces:**
- Consumes: `LoginLimiter` (Task 1).
- Produces: `ApiError::too_many(u64)`; `AppState::limiter`; `client_ip(...)`.

- [ ] **Step 1: Write failing tests.**
  - `tests/api.rs`: `login_locks_after_five_failures` (5 wrong → `401` each; a 6th with the **correct** password → `429`, header `retry-after` parses to `1..=900`, body `error == "too many attempts"` and `retry_after_seconds` in `1..=900`); `successful_login_resets_username_counter` (4 failures, success, 4 failures → still `401`); `lockout_is_per_username` (lock `ada`; a different username gets `401`, not `429`); `unknown_username_failures_lock_too` (5 failures for `ghost` → `429`); `ip_cap_blocks_new_usernames` (20 failures with 20 usernames → the next new username gets `429`); `existing_login_still_works` (setup then login `200`).
  - unit: `client_ip_uses_peer_by_default`, `client_ip_ignores_forwarded_header_unless_trusted`, `client_ip_uses_first_forwarded_entry_when_trusted`, `client_ip_unknown_without_peer`.
- [ ] **Step 2: Run** `cargo test --manifest-path server/Cargo.toml login_locks client_ip lockout ip_cap unknown_username` — Expected: FAIL.
- [ ] **Step 3: Implement.** In `login`: compute key IP; `limiter.check` before any password work (return `ApiError::too_many`); unknown user → verify against a `const DUMMY_HASH` argon2 string, then `record_failure`; wrong password → `record_failure`; success → `record_success`. Read the peer address with an optional `ConnectInfo<SocketAddr>` (tests serve without it).
- [ ] **Step 4: Run** the full server suite `cargo test --manifest-path server/Cargo.toml` — Expected: PASS, including the 5 original tests.
- [ ] **Step 5: Commit** `feat(server): lock out repeated failed logins`.

---

### Task 3: Session metadata, migration, device naming

**Files:**
- Create: `server/src/sessions.rs` (naming helpers now; handlers in Task 4)
- Modify: `server/src/db.rs`, `server/src/auth.rs`, `server/src/lib.rs` (`mod sessions;`), `API.md` (schema + login/setup `device_name`)
- Test: `server/tests/api.rs`, unit tests in `sessions.rs` and `db.rs`

**Interfaces:**
- Produces:
  - `sessions::label_from_user_agent(ua: &str) -> String` and `sessions::clean_device_name(raw: Option<&str>) -> Option<String>`.
  - `db::SessionMeta<'a> { device_name: &'a str, user_agent: &'a str, ip: &'a str }`; `db::insert_session(conn, token_hash, user_id, created_at, expires_at, meta: &SessionMeta) -> Result<(), ApiError>` (replaces the old signature; update callers).
  - `db::touch_session(conn: &Connection, token_hash: &str, now: &str) -> Result<(), ApiError>` updating `last_seen_at` only when the stored value is at least 60 seconds older than `now`.
  - `db::migrate(conn)` called by `db::open` after `SCHEMA`; adds the new `sessions` columns when missing, backfills `id` for existing rows, creates `UNIQUE INDEX idx_sessions_id`.
  - `LoginRequest` and `SetupRequest` accept optional `device_name: Option<String>`.
  - `auth::require_session(state, headers) -> Result<(UserOut, String), ApiError>` returning the user and the presented token's hash; `require` keeps its signature and calls `touch_session`.

- [ ] **Step 1: Write failing tests.**
  - unit `label_from_user_agent`: Chrome/macOS → `"Chrome on macOS"`; Firefox/Windows → `"Firefox on Windows"`; Edge/Windows → `"Edge on Windows"`; Safari/iPhone → `"Safari on iPhone"`; Chrome/Android → `"Chrome on Android"`; `""` and `"curl/8.0"` → `"Unknown device"`.
  - unit `clean_device_name`: `Some("  Pixel 8 ")`→`Some("Pixel 8")`; `Some("")`, 65 chars, and `"a\nb"` → `None`; `None`→`None`.
  - unit `migrate_upgrades_an_old_database`: create a temp db with the pre-change `sessions` table and one row, call `db::open`, assert columns exist, `id` is 16 hex chars, `device_name == "Unknown device"`, and `find_session_user` still finds the row.
  - unit `touch_session_is_throttled`: two touches 10 seconds apart leave the first value; a touch 61 seconds later updates it.
  - api `login_records_device_name_and_ip` (login with `device_name: "Pixel 8"`; later `GET /sessions` in Task 4 checks it — here assert `login` still returns `200`), `login_without_device_name_uses_user_agent` (checked via db unit helper or in Task 4 tests).
- [ ] **Step 2: Run** `cargo test --manifest-path server/Cargo.toml sessions migrate touch_session` — Expected: FAIL.
- [ ] **Step 3: Implement** helpers, migration (`PRAGMA table_info(sessions)` to detect columns), the new `insert_session`, and the throttled touch (compare RFC3339 strings parsed with chrono).
- [ ] **Step 4: Run** full server suite — Expected: PASS.
- [ ] **Step 5: Commit** `feat(server): record device name, ip and last seen per session`.

---

### Task 4: Sessions and backup-device endpoints

**Files:**
- Modify: `server/src/sessions.rs`, `server/src/db.rs`, `server/src/lib.rs` (routes), `API.md`
- Test: `server/tests/api.rs`

**Interfaces:**
- Consumes: Task 3 (`require_session`, session columns).
- Produces routes: `GET /api/v1/sessions`, `DELETE /api/v1/sessions/{id}`, `POST /api/v1/sessions/revoke-others`, `GET /api/v1/backup/devices`. Response shapes exactly as in the spec. `db::list_sessions(conn, user_id, now)`, `db::delete_session_by_id(conn, user_id, id) -> bool`, `db::delete_other_sessions(conn, user_id, keep_token_hash) -> usize`, `db::backup_devices(conn) -> Vec<BackupDeviceRecord>`.

- [ ] **Step 1: Write failing api tests** (each uses two `reqwest` clients logged in as `ada`): `sessions_list_marks_current_and_shows_device_name`; `sessions_sorted_by_last_seen_desc`; `revoke_other_session_signs_it_out` (client B `GET /me` → `401` after A revokes B; A unaffected); `revoke_unknown_id_is_404`; `revoke_current_session_clears_cookie_and_signs_out` (`204`, `set-cookie` clears `hearth_session`, next `/me` → `401`); `revoke_others_keeps_current` (`{"revoked":1}` with two clients; A still `200`); `expired_sessions_are_not_listed`; `session_id_cannot_authenticate` (use an id as bearer → `401`); `backup_devices_aggregates_assets` (upload two assets for one device via `/backup/upload`; response has `photos: 2`, summed `bytes`, `last_backup_at` the newest `created_at`); `sessions_require_login` (`401` without cookie).
- [ ] **Step 2: Run** `cargo test --manifest-path server/Cargo.toml revoke sessions_ backup_devices` — Expected: FAIL.
- [ ] **Step 3: Implement** handlers and queries; registering routes in `json_router`.
- [ ] **Step 4: Run** full server suite — Expected: PASS.
- [ ] **Step 5: Commit** `feat(server): list and revoke sessions, list backup devices`.

---

### Task 5: Hidden trash folder and move-on-delete

**Files:**
- Create: `server/src/trash.rs`
- Modify: `server/src/paths.rs`, `server/src/files.rs`, `server/src/db.rs`, `server/src/lib.rs`, `API.md`
- Test: `server/tests/api.rs`, unit tests in `paths.rs`

**Interfaces:**
- Produces:
  - `paths::TRASH_DIR: &str = ".hearth-trash"`; `normalize_relative` returns `ApiError::bad("reserved name")` when the first segment equals `TRASH_DIR` ignoring ASCII case. `normalize_folder` inherits this.
  - `db` table `trash_items(id TEXT PRIMARY KEY, share_id INTEGER NOT NULL, original_path TEXT NOT NULL, name TEXT NOT NULL, is_dir INTEGER NOT NULL, size INTEGER NOT NULL, deleted_at TEXT NOT NULL)` created in `SCHEMA` (idempotent); `db::insert_trash`, `db::get_trash(conn, id)`, `db::list_trash(conn)`, `db::delete_trash(conn, id)`, `db::list_trash_before(conn, cutoff_rfc3339)` and `db::TrashRecord`.
  - `trash::move_to_trash(state: &AppState, share: &db::ShareRecord, relative: &str, lexical: &Path) -> Result<(), ApiError>`: creates `{root}/.hearth-trash` lazily, renames the target to `{root}/.hearth-trash/{id}`, inserts the row (renames back on failure), size is the byte total (recursive for folders).
  - `files::delete_files` calls `move_to_trash` instead of `paths::remove_path`. `list_files` omits `.hearth-trash` at the share root.

- [ ] **Step 1: Write failing tests.**
  - unit `normalize_relative_rejects_reserved_first_segment` (`.hearth-trash`, `.HEARTH-TRASH/x`, `.hearth-trash\\x` rejected; `a/.hearth-trash` allowed).
  - api `delete_moves_file_to_trash_instead_of_removing` (file gone from listing; `share/.hearth-trash/<16 hex>` exists on disk with the contents; response still `204`); `delete_folder_records_recursive_size` (folder with 2 files of 3 and 5 bytes → `GET /trash` in Task 6; here assert via db-visible disk: both files exist under trash); `trash_folder_is_hidden_from_root_listing`; `reserved_name_rejected_by_every_operation` (list, download, mkdir, rename from, rename to, delete, upload directory, and `PUT /settings/backup` folder all `400`); `read_only_share_still_rejects_delete` (`403`); `offline_share_delete_is_503`; `delete_share_root_is_still_rejected`.
- [ ] **Step 2: Run** `cargo test --manifest-path server/Cargo.toml trash reserved delete_` — Expected: FAIL.
- [ ] **Step 3: Implement** the pieces above. Compute folder size with a best-effort recursive walk that ignores unreadable entries.
- [ ] **Step 4: Run** full server suite — Expected: PASS (existing delete tests may need their expectation updated from "file removed" to "file not in listing"; keep their intent).
- [ ] **Step 5: Commit** `feat(server): deletes go to a hidden per-share trash`.

---

### Task 6: Trash endpoints and retention

**Files:**
- Modify: `server/src/trash.rs`, `server/src/lib.rs` (routes, `spawn_retention_task`), `server/src/main.rs` (start the task), `API.md`
- Test: `server/tests/api.rs`, unit tests in `trash.rs`

**Interfaces:**
- Consumes: Task 5.
- Produces routes: `GET /api/v1/trash`, `POST /api/v1/trash/{id}/restore`, `DELETE /api/v1/trash/{id}`, `DELETE /api/v1/trash` with the shapes in the spec (`expires_at` = `deleted_at` + 30 days; `retention_days` = 30).
  - `pub const RETENTION_DAYS: i64 = 30;`
  - `pub fn purge_expired(state: &AppState, now: chrono::DateTime<chrono::Utc>) -> usize`.
  - `pub fn spawn_retention_task(state: AppState)`: runs `purge_expired(Utc::now())` immediately and every 6 hours on the tokio runtime.

- [ ] **Step 1: Write failing tests.**
  - api: `trash_lists_deleted_items_newest_first` (fields `id`, `share_id`, `share_name`, `name`, `original_path`, `is_dir`, `size`, `deleted_at`, `expires_at`, `retention_days == 30`); `restore_puts_file_back_at_original_path` (`200 {"path":"a.txt"}`, file readable again, item gone from trash); `restore_same_name_twice_uses_keep_both_rule` (delete `a.txt`, recreate and delete another `a.txt`, restore both → `a.txt` and `a (2).txt`); `restore_recreates_missing_parent` (trash `d/a.txt`, then trash `d`, restore `a.txt` → `d/a.txt` exists); `restore_conflicts_when_parent_became_a_file` (`409`); `restore_unknown_id_is_404`; `restore_on_read_only_share_is_403` (then item remains); `restore_on_offline_share_is_503`; `permanent_delete_removes_file_and_row` (`204`; disk path gone; second call `404`); `empty_trash_returns_count_and_clears_disk`; `permanent_delete_on_read_only_share_is_403`; `trash_requires_login`.
  - unit (`trash.rs`, using `new_state(tempdir)` and direct db inserts with explicit `deleted_at`): `purge_expired_removes_only_items_older_than_30_days`; `purge_expired_skips_offline_shares`; `purge_expired_drops_rows_whose_file_is_missing`.
- [ ] **Step 2: Run** `cargo test --manifest-path server/Cargo.toml trash restore purge empty_trash` — Expected: FAIL.
- [ ] **Step 3: Implement.** Restore re-validates `original_path` with `normalize_relative`, creates parents with `create_dir_all`, then `resolve_existing_dir` on the parent to enforce the jail; name collisions use `paths::collision_candidate(name, n)` with `symlink_metadata` existence checks (works for folders). Permanent delete uses `paths::remove_path` on the stored entry.
- [ ] **Step 4: Run** full server suite — Expected: PASS.
- [ ] **Step 5: Commit** `feat(server): trash list, restore, delete forever, empty, 30-day retention`.

---

## Web

### Task 7: Web API layer, lockout message, helpers

**Files:**
- Modify: `web/src/api.ts`, `web/src/types.ts`, `web/src/utils.ts`, `web/src/screens/Login.tsx`
- Test: `web/src/api.test.ts` (new), `web/src/utils.test.ts`, `web/src/screens/Login.test.tsx`

**Interfaces:**
- Produces:
  - Types `SessionInfo`, `BackupDevice`, `TrashItem` as in the spec's JSON.
  - `ApiException` gains `readonly retryAfter?: number` (constructor third optional argument); `request` fills it from `retry_after_seconds` in an error body.
  - `getSessions(): Promise<SessionInfo[]>`, `revokeSession(id: string): Promise<void>`, `revokeOtherSessions(): Promise<number>`, `getBackupDevices(): Promise<BackupDevice[]>`, `getTrash(): Promise<{ retention_days: number; items: TrashItem[] }>`, `restoreTrash(id: string): Promise<{ path: string }>`, `deleteTrashItem(id: string): Promise<void>`, `emptyTrash(): Promise<number>`.
  - `utils.lockoutMessage(seconds: number): string`, `utils.timeAgo(iso: string, now?: Date): string`, `utils.daysLeft(expiresIso: string, now?: Date): number`.

- [ ] **Step 1: Write failing tests.** `api.test.ts` with a stubbed `fetch`: a `429` body `{error:"too many attempts",retry_after_seconds:90}` throws `ApiException` with `status 429` and `retryAfter 90`; each new function calls the right method/URL (`DELETE /api/v1/sessions/abc`, `POST /api/v1/sessions/revoke-others` returns the `revoked` number, `DELETE /api/v1/trash` returns `deleted`, `POST /api/v1/trash/x/restore`). `utils.test.ts`: `lockoutMessage(30)=="Too many attempts. Try again in a minute."`, `(60)` same, `(61)=="Too many attempts. Try again in 2 minutes."`, `(900)=="…in 15 minutes."`; `timeAgo` for 20 s → `"Just now"`, 5 min → `"5 minutes ago"`, 1 min → `"1 minute ago"`, 3 h → `"3 hours ago"`, 2 days → `"2 days ago"`, invalid → input; `daysLeft` 30 days ahead → 30, past → 0, partial day rounds up. `Login.test.tsx`: a rejected `ApiException(429, "too many attempts", 600)` shows alert `"Too many attempts. Try again in 10 minutes."`.
- [ ] **Step 2: Run** `cd web && npx vitest run src/api.test.ts src/utils.test.ts src/screens/Login.test.tsx` — Expected: FAIL.
- [ ] **Step 3: Implement.** Login shows `lockoutMessage(err.retryAfter ?? 900)` for status `429`.
- [ ] **Step 4: Run** `npm test && npx tsc --noEmit` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): sessions and trash api, lockout message`.

---

### Task 8: Devices tab in Settings

**Files:**
- Modify: `web/src/art/Icon.tsx` (add `monitor`, `phone`, `undo` to `ICON_NAMES` and drawings), `web/src/screens/Settings.tsx`, `web/src/screens/settings.css`
- Test: `web/src/screens/Settings.test.tsx`

**Interfaces:**
- Consumes: Task 7 functions and types.
- Produces: a fourth Settings tab `devices` ("Devices", subtitle "N signed in"). Sections: **Signed in** (each device: icon, name, IP, `timeAgo(last_seen_at)`; the current one has a "This device" chip and no Sign out button; others have a `Sign out` button labelled `Sign out {device_name}`), **Sign out all other devices** (button; asks for confirmation; hidden when there is only one session), **Phone backups** (name, `N photos`, `formatBytes`, `Last backup {timeAgo}`; empty state "No phones have backed up yet.").

- [ ] **Step 1: Write failing tests** (mock `../api`): tab lists sessions and marks the current one; clicking `Sign out Pixel 8` calls `revokeSession("s2")` and reloads; `Sign out all other devices` requires confirmation then calls `revokeOtherSessions()` once; hidden with a single session; backup devices render counts and sizes; empty backup state; an API error shows an alert; the current device has no sign-out button. Art test still passes for the three new icons.
- [ ] **Step 2: Run** `npx vitest run src/screens/Settings src/art` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `npm test && npx tsc --noEmit && npm run build` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): devices tab`.

---

### Task 9: Trash page

**Files:**
- Create: `web/src/screens/Trash.tsx`, `web/src/screens/trash.css`
- Modify: `web/src/routes.ts` (add `"/trash"`), `web/src/App.tsx`, `web/src/components/AppShell.tsx` (`/trash` counts as Files for the active nav link), `web/src/screens/Files.tsx` (toolbar **Trash** button navigating to `/trash`)
- Test: `web/src/screens/Trash.test.tsx`, `web/src/routes.test.ts`, `web/src/components/AppShell.test.tsx`, `web/src/screens/Files.test.tsx`

**Interfaces:**
- Consumes: Task 7.
- Produces: `Trash({ onLogout })` page: header "Trash" with "Items are deleted forever after 30 days."; rows (`FileThumb`-style icon, name, original location, size, "Deleted {timeAgo}", "{daysLeft} days left", **Restore** and **Delete forever** with confirmation); **Empty trash** button with confirmation (disabled when empty); empty state with `EmptyFolder` and "Trash is empty."; restore success shows a notice with the restored path; errors show an alert.

- [ ] **Step 1: Write failing tests.** `routes.test`: `/trash` round-trips. `AppShell.test`: with `currentPath="/trash"` the Files link has `aria-current="page"`. `Files.test`: a `Trash` button exists and navigates to `/trash`. `Trash.test`: lists items newest first with size and days left; Restore calls `restoreTrash(id)`, shows "Restored to a.txt", removes the row; Delete forever needs confirmation then `deleteTrashItem(id)`; Empty trash confirms then `emptyTrash()`; empty state; skeletons while loading; `403` error alert; long name (250 chars) has `title` and `.trunc`.
- [ ] **Step 2: Run** `npx vitest run src/screens/Trash src/routes src/components src/screens/Files` — Expected: FAIL.
- [ ] **Step 3: Implement** and add the route switch in `App.tsx` (protected like the other pages).
- [ ] **Step 4: Run** `npm test && npx tsc --noEmit && npm run build` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(web): trash page`.

---

### Task 10: Web end-to-end flows

**Files:**
- Modify: `web/e2e/paths.mjs` (instance `safety`, port 8795), `web/e2e/prepare.mjs`, `web/playwright.config.ts` (webServer + project `safety` at 1280×800)
- Create: `web/e2e/safety.spec.ts`

**Interfaces:**
- Consumes: Tasks 2 to 9. The spec sets up its server through the API in `beforeAll`.

- [ ] **Step 1: Write the specs** (serial, in this order): `delete then restore from trash` (upload a file, delete via the row menu, it disappears; open Trash from the Files toolbar, it is listed; Restore; it is back in Files); `empty trash and delete forever` (delete two files, Delete forever on one with confirmation, Empty trash, empty state shown); `sign out another device from Devices` (second browser context signs in; first opens Settings → Devices and sees two devices, clicks `Sign out …` on the other; the second context reloading lands on `/login`); `signing out this device is not offered` (current device row has no Sign out); `lockout` (in a fresh context, five wrong passwords then a sixth with the correct password; the alert reads "Too many attempts. Try again in 15 minutes." or a smaller N; no navigation to `/home`) — last, because it locks `ada`. Collect page errors and non-401/429 failed requests; assert none.
- [ ] **Step 2: Run** `cd web && npm run test:e2e` — Expected: the new specs FAIL until Tasks 7 to 9 are in place; with them in place, PASS together with the existing 40 tests.
- [ ] **Step 3: Fix** any UI defects found by the run (and look at a screenshot of the Devices tab and Trash page in light and dark at 360px and 1280px, saved to `web/test-results/screens`).
- [ ] **Step 4: Run** `npm run test:e2e` — Expected: all PASS.
- [ ] **Step 5: Commit** `test(web): e2e for trash, devices and lockout`.

---

## Flutter

### Task 11: Flutter API, models, lockout message, device name

**Files:**
- Modify: `client/lib/models/models.dart`, `client/lib/services/hearth_api.dart`, `client/lib/services/hearth_api_error.dart`, `client/lib/screens/login_screen.dart`
- Test: `client/test/api_test.dart` (new), `client/test/login_screen_test.dart`

**Interfaces:**
- Produces:
  - Models `SessionInfo`, `BackupDevice`, `TrashItem` with `fromJson` matching the spec JSON (`SessionInfo.current`, `TrashItem.expiresAt` as strings).
  - `HearthApiException.retryAfterSeconds` (`int?`) parsed from `retry_after_seconds`; top-level `String lockoutMessage(int seconds)` with the same wording as web.
  - `HearthApi.login(String username, String password, {String? deviceName})` sends `device_name` when non-empty. New methods: `listSessions()`, `revokeSession(String id)`, `revokeOtherSessions() -> Future<int>`, `listBackupDevices()`, `listTrash() -> Future<TrashList>` (`TrashList { retentionDays, items }`), `restoreTrash(String id) -> Future<String>`, `deleteTrashItem(String id)`, `emptyTrash() -> Future<int>`.
  - `LoginScreen` passes `widget.preferences.deviceName` as `deviceName` and shows `lockoutMessage` on a `429`.

- [ ] **Step 1: Write failing tests** using the fake adapter: `api_test.dart` (each method hits the right route and parses; a `429` raises `HearthApiException` with `retryAfterSeconds == 600`; `login` request body contains `device_name`; `lockoutMessage(30)` / `(61)` / `(900)` match web). `login_screen_test`: a `429` login shows "Too many attempts. Try again in 10 minutes."; the login request carries the stored device name.
- [ ] **Step 2: Run** `cd client && flutter test test/api_test.dart test/login_screen_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter analyze && flutter test` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(client): sessions and trash api, lockout message, device name`.

---

### Task 12: Devices screen

**Files:**
- Create: `client/lib/screens/devices_screen.dart`
- Modify: `client/lib/screens/home_shell.dart` (fourth `NavigationDestination` "Devices", `Icons.devices_outlined`/`Icons.devices`), `client/test/home_shell_test.dart`
- Test: `client/test/devices_screen_test.dart`

**Interfaces:**
- Produces: `DevicesScreen({required HearthApi api})`: **Signed in** list (name, ip, relative last seen, "This device" chip; others have a `Sign out` button with tooltip `Sign out {name}` that confirms with `confirmAction` then calls `revokeSession`), **Sign out all other devices** (hidden with one session; confirms), **Phone backups** list or empty state. Pull-to-refresh. Errors show a message.

- [ ] **Step 1: Write failing tests:** lists sessions and marks the current one; no sign-out button on the current device; confirming sign-out calls `DELETE /api/v1/sessions/{id}` and reloads; cancelling does not; revoke-others calls the right route and is hidden with one session; backup devices show counts; empty backup state; failure message. `home_shell_test`: four destinations and tapping `Devices` selects index 3.
- [ ] **Step 2: Run** `flutter test test/devices_screen_test.dart test/home_shell_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement** (use `StaggerIn`, `Skeleton`, palette from `HearthScope`; respect reduced motion).
- [ ] **Step 4: Run** `flutter analyze && flutter test` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(client): devices screen`.

---

### Task 13: Trash screen

**Files:**
- Create: `client/lib/screens/trash_screen.dart`
- Modify: `client/lib/screens/files_screen.dart` (toolbar `IconButton` with tooltip `Trash` pushing `TrashScreen`)
- Test: `client/test/trash_screen_test.dart`, `client/test/files_screen_test.dart`

**Interfaces:**
- Produces: `TrashScreen({required HearthApi api})` with an `AppBar` titled "Trash" and an **Empty trash** action; rows with kind icon (`fileKindOf`, `kindIcon`), name (2 lines, ellipsis), original location, size, "N days left"; per-row actions in a bottom sheet (`Restore`, `Delete forever` with confirmation); `EmptyState(kind: EmptyKind.folder, message: 'Trash is empty.')`; restore shows a snackbar with the restored path.

- [ ] **Step 1: Write failing tests:** lists items with days left; Restore calls `POST /api/v1/trash/{id}/restore` and shows the snackbar; Delete forever confirms (cancel does nothing); Empty trash confirms then calls `DELETE /api/v1/trash`; empty state; 200-character name at 360×800 does not overflow; error message. `files_screen_test`: the `Trash` tooltip exists and opens the screen.
- [ ] **Step 2: Run** `flutter test test/trash_screen_test.dart test/files_screen_test.dart` — Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `flutter analyze && flutter test` — Expected: PASS.
- [ ] **Step 5: Commit** `feat(client): trash screen`.

---

### Task 14: Full verification and docs

**Files:**
- Modify: `README.md` (Checks unchanged; add a "Safety" paragraph: lockout, devices, trash with the 30-day retention and `HEARTH_TRUST_PROXY`), `API.md` (final read-through for consistency)

- [ ] **Step 1: Run everything fresh and read each output:** `cd server && cargo test`; `cd web && npx tsc --noEmit && npm test && npm run test:e2e`; `cd client && flutter analyze && flutter test`.
- [ ] **Step 2: Fix** any failure at its cause and re-run the whole list until green.
- [ ] **Step 3: Manual check on the macOS app is not possible without a password field; state that in the report.** Run `flutter build macos --debug` to confirm it compiles.
- [ ] **Step 4: Confirm** `git status` shows no generated Flutter/Pod files staged, then commit `docs: safety features` and report counts per suite.

---

## Self-Review

- **Spec coverage:** lockout policy, 429 body/header, IP trust, dummy hash, caps (Tasks 1, 2); session schema/migration/device naming/last-seen throttle (Task 3); sessions endpoints and backup devices (Task 4); trash storage, hidden name, delete move (Task 5); trash endpoints, restore rules, retention, offline/read-only (Task 6); web login message, Devices tab, Trash page, e2e (Tasks 7 to 10); Flutter API, login, Devices tab, Trash (Tasks 11 to 13); docs and verification (Task 14). No gap found.
- **Types:** `LoginLimiter::{check,record_failure,record_success}`, `ApiError::too_many`, `SessionMeta`, `require_session`, `move_to_trash`, `purge_expired(state, now)`, `SessionInfo/BackupDevice/TrashItem`, `ApiException.retryAfter`, `lockoutMessage` are each defined in one task and used with the same names later.
- **Proportion:** tasks give signatures, tests and values; SQL, handler bodies and widget layout are left to the implementer.
