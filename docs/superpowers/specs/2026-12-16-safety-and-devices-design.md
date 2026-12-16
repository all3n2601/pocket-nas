# Hearth step 1: login protection, devices, recycle bin — design

Date: 2026-12-16. Status: awaiting approval.

## Intent

Hearth is heading toward being reachable away from home. Before that, three gaps need closing: anyone who can reach the server can guess passwords forever; there is no way to see or end a signed-in session; and deleting a file destroys it. This step fixes all three across the Rust server, the web UI and the Flutter app. Remote access itself (Tailscale wizard, HTTPS) is step 2 and is not in scope here.

## Goals

1. **Login protection.** Repeated wrong passwords lock the account and the source address for a while; the client sees a clear "try again in N minutes" message.
2. **Devices.** Each login records a device name, IP and last-seen time. The owner can see every signed-in device, sign one out, or sign out all others. A read-only list shows phones that back up photos.
3. **Recycle bin.** Deleting a file or folder moves it to a trash that can be listed, restored, deleted forever, or emptied; items expire after 30 days.
4. Web and Flutter get screens for devices and trash in the existing design language.
5. Everything is tested at every layer, with failing tests written first.

## Non-goals

- Multiple users or permissions (later step). HTTPS, Tailscale wizard, tunnels (step 2). Thumbnails, installer, CI (later steps).
- Per-user trash, trash quotas, versioning of overwritten files.
- Pairing or registering devices before login; no change to how apps authenticate (still cookie or bearer token).
- Two-factor authentication.

## Anti-goals

- Lockout that lets an attacker lock the owner out of their own server indefinitely and silently: a locked account must say so, and the lockout must expire on its own.
- Any existing API response or app flow changing shape. All additions are new fields, new endpoints, or new optional request fields.
- Trash that silently eats disk with no way to see or empty it.
- Deleted-file recovery that can restore outside its share or into the trash folder itself (path-jail regression).
- Revoking one device signing out the others, or "sign out others" signing out the current device.

## Constraints

- Keep the single-process, single-SQLite design. No new heavy dependencies; the lockout tracker uses the standard library.
- Schema changes are additive and migrate existing databases on startup. An old `hearth.db` keeps working and existing sessions stay valid.
- `API.md` is the contract and is updated in the same change. Existing tests keep passing.
- The existing path jail rules in `paths.rs` apply to every new file operation.
- Windows is the main host: moves must be same-volume renames (hence the per-share trash folder).

## Approaches considered

1. **Chosen: in-memory lockout, extend `sessions`, per-share hidden trash folder.**
   - Lockout in memory: no extra database writes on every failed login; the cost is that a server restart resets counters, which is acceptable for a single-process home server.
   - Devices on `sessions`: the table already is "one row per signed-in device"; no re-pairing for existing installs.
   - Per-share trash: delete is an atomic rename on the same disk, so big folders delete instantly and need no extra space; the cost is a hidden folder inside each share that every file operation must hide and protect.
2. Database-stored attempts + separate registered-devices table + data-directory trash. Survives restarts and models devices explicitly, but adds write load, forces re-pairing, and makes deletes copy across disks.

The user handed over the how; approach 1 is my call.

## Design

### 1. Login protection

- **Policy.** A failed login (wrong password or unknown user) counts against the lowercased username and against the client IP, within a sliding 15-minute window. 5 failures for a username locks that username for 15 minutes from the last failure. 20 failures from one IP blocks that IP for 15 minutes. A successful login clears that username's counter (not the IP's).
- **Response while locked.** `429` with JSON `{"error":"too many attempts","retry_after_seconds":N}` and a `Retry-After` header. A correct password does not bypass a lock.
- **Unknown usernames** count and behave identically, and the server verifies the password against a fixed dummy argon2 hash so response time does not reveal whether a user exists.
- **Client IP** is the TCP peer address. `X-Forwarded-For` is honored only when the environment variable `HEARTH_TRUST_PROXY=1` is set (needed for step 2's tunnel). Where no peer address exists (tests), the key is the string `unknown`.
- **Memory bound.** Expired entries are pruned on access; the map is capped (10,000 keys) and the oldest entries are dropped first.
- **Applies to** `POST /api/v1/login` only (setup works once and is not an oracle).

### 2. Devices and sessions

- **Schema (additive migration on open).** `sessions` gains `id` (16 hex chars, unique, generated for existing rows), `device_name` (text, default `Unknown device`), `user_agent`, `ip`, `last_seen_at`.
- **Naming.** `POST /login` and `POST /setup` accept an optional `device_name` (trimmed, 1 to 64 chars, no control characters; invalid or empty falls back). When absent, the server derives a label from `User-Agent` (for example "Chrome on macOS"; unknown agents become "Unknown device"). The Flutter app sends its stored device name.
- **Last seen.** Updated on authenticated requests, at most once per minute per session.
- **Endpoints** (all require a session):
  - `GET /api/v1/sessions` → `{"sessions":[{"id","device_name","ip","created_at","last_seen_at","current":bool}]}`, newest activity first, expired sessions omitted.
  - `DELETE /api/v1/sessions/{id}` → `204`; unknown id `404`. Revoking the current session also clears the cookie (same as logout).
  - `POST /api/v1/sessions/revoke-others` → `200 {"revoked":N}`; the current session is untouched.
  - `GET /api/v1/backup/devices` → `{"devices":[{"device_id","device_name","photos","bytes","last_backup_at"}]}` aggregated from `backup_assets` (read-only; no file is touched).
- The session `id` is not the token and cannot be used to authenticate.

### 3. Recycle bin

- **Storage.** Trashed items are moved (rename) to `{share_root}/.hearth-trash/{id}` where `id` is 16 random hex chars. A `trash_items` table records `id, share_id, original_path, name, is_dir, size, deleted_at`. For folders `size` is the recursive byte total.
- **Hidden.** The name `.hearth-trash` at a share root is excluded from listings and rejected (as a path component at the root) by download, upload, mkdir, rename (as source or target), delete, restore targets and the backup folder setting. Existing path-jail tests stay green.
- **Delete.** `DELETE /api/v1/shares/{id}/files?path=` keeps its request and its `204`, but now moves to trash. Share root cannot be trashed (unchanged). Read-only shares still reject it; offline shares still return `503`.
- **Endpoints** (session required):
  - `GET /api/v1/trash` → `{"retention_days":30,"items":[{"id","share_id","share_name","name","original_path","is_dir","size","deleted_at","expires_at"}]}`, newest first.
  - `POST /api/v1/trash/{id}/restore` → `200 {"path":"<final relative path>"}`. Restores to the original path; missing parent folders are recreated; if the name is taken, the existing keep-both rule is applied (`name (2).ext`). `404` unknown; `403` read-only; `503` offline.
  - `DELETE /api/v1/trash/{id}` → `204` permanently removes it.
  - `DELETE /api/v1/trash` → `200 {"deleted":N}` empties trash (skips items on offline shares).
- **Retention.** A background task runs at startup and every 6 hours, permanently deleting items older than 30 days. Rows whose stored file is missing are dropped. Items on offline shares are skipped until the share returns.
- **Consistency.** The move and the row insert happen so that a failure after the move still records the row (or moves the item back); a row is never left pointing at nothing without being cleaned by the retention task.

### 4. UI

- **Web.**
  - Login shows the lockout message ("Too many attempts. Try again in 12 minutes.") using `retry_after_seconds`.
  - Settings gets a **Devices** tab: "Signed in" list (this device badged "This device", others with a Sign out button and last-seen text), a "Sign out all other devices" button with confirmation, then a "Phone backups" list (name, photo count, size, last backup).
  - Files toolbar gets a **Trash** button leading to a new `/trash` page: list with name, original location, size, deleted time and days left; per row Restore and Delete forever (confirmation); Empty trash (confirmation). Empty state illustration.
- **Flutter.**
  - Login sends `device_name` and shows the lockout message.
  - A fourth bottom destination **Devices** (same two sections as web).
  - Files screen gets a Trash action in the toolbar opening a Trash screen with the same actions.
- All new UI follows the existing tokens, art and reduced-motion rules.

### 5. Testing

- **Server (`cargo test`, written first):** lockout after 5 failures; correct password refused while locked; `Retry-After` and body; counter reset on success; another username unaffected; unknown username counts; IP cap; window expiry (injectable clock); `HEARTH_TRUST_PROXY` handling; sessions list/current flag/revoke/revoke-others/revoked token returns 401/last-seen throttle; migration of an old-schema database keeps sessions valid; backup devices aggregation; trash: delete moves, listing hides folder, hidden name rejected by every file operation, restore (original, collision, missing parent), permanent delete, empty, retention with injected time, read-only `403`, offline `503`, restore cannot escape the share.
- **Web:** Vitest for the Devices tab, Trash page, lockout message; Playwright flows: delete → trash → restore, sign out a second browser session, lockout after repeated bad logins.
- **Flutter:** widget tests for the Devices and Trash screens and the lockout message using the fake HTTP adapter.
- All existing suites keep passing.

## Left to the builder

Exact SQL, module layout (`ratelimit.rs`, `sessions.rs`, `trash.rs` suggested), how to read the peer address in axum (`ConnectInfo`, optional in tests), the user-agent parsing table, icon drawings and copy, and sizes of the new screens.

## Calls I made (not yours yet)

5 tries / 15 minutes and 20 per IP; 30-day trash retention (fixed, not a setting); in-memory lockout; per-share hidden trash folder; Devices as a Settings tab on web and a fourth bottom tab in Flutter; Trash reached from the Files toolbar rather than the main navigation; backup devices are read-only.
