# Security audit

A focused hardening pass over the server, web UI and apps. It was done by reading the code, trying to break it, and writing a regression test for everything that was fixed. The tests are in [`server/tests/security.rs`](../server/tests/security.rs), plus unit tests next to the code they cover.

Nothing here changes the API contract except two additive details, both in [`API.md`](../API.md): the user object now carries `role`, and some routes that used to accept any signed-in account now answer `403` to a `member`.

## Contents

- [Summary](#summary)
- [What was fixed](#what-was-fixed)
- [Who can call what](#who-can-call-what)
- [Features added alongside the audit](#features-added-alongside-the-audit)
- [What was checked and found sound](#what-was-checked-and-found-sound)
- [What remains](#what-remains)
- [What was not run](#what-was-not-run)

## Summary

| Severity | Found | Fixed in this pass |
|---|---|---|
| High | 2 | 2 |
| Medium | 7 | 7 |
| Low | 5 | 5 |

Three follow-up findings from a later review (#15 to #17, status: fixed) are listed at the end of the table below and are not counted here.

The two high findings both let an ordinary signed-in account (a `member`) reach things only the owner should: the stored assistant API key, and any folder of the computer. Both are fixed.

Roles recap: `owner` and `admin` are treated alike ("admin" below). A `member` can use every share, but cannot change server-wide settings.

## What was fixed

| # | Severity | Problem | Fix | Test |
|---|---|---|---|---|
| 1 | High | `PUT /api/v1/ai/settings` only needed a session. A member could switch the provider to `compatible` with their own base URL while the stored encrypted API key was kept, so the next chat sent the owner's key to the attacker. | Admin only. The key is bound to the provider and base URL it was saved for: changing either needs a new key or `clear_key` (`400` otherwise). A key saved before bindings existed is not sent to a `compatible` base URL until an admin saves it again. | `member_cannot_change_assistant_settings`, `changing_provider_or_base_url_needs_a_new_key_or_a_clear`, `a_compatible_key_without_a_binding_is_not_sent_and_names_are_pinned` |
| 2 | High | Any member could `POST /api/v1/shares` with any folder (home directory, `~/.ssh`, the server's own data folder) and read or write it, and could list the host folder tree with `/system/browse`. | Share create, change and delete, `/system/browse` (after setup) and `PUT /settings/backup` are admin only. | `member_cannot_mount_host_folders_or_browse_the_host` |
| 3 | Medium | Assistant base URL: SSRF to link-local and cloud metadata addresses, redirects followed, DNS rebinding possible, credentials in the URL, model name pasted into provider URLs, Gemini key sent in the URL query. | `http`/`https` only, no credentials, link-local, unspecified, multicast and known metadata addresses refused at save time and again at call time. The host is resolved once, every address checked, and the client pinned to those addresses. No redirects, no environment proxy for `compatible`. Model names are validated. The Gemini key goes in a header. | `base_urls_are_checked`, `the_key_goes_only_to_its_provider_and_redirects_are_not_followed`, `metadata_and_link_local_addresses_are_refused` |
| 4 | Medium | A share made before the data-folder check could contain the server data folder, exposing the account database (password hashes), the assistant key file and partial uploads. | A share may not contain, or sit inside, the data folder (checked on setup, create and patch). For older shares, path resolution refuses everything inside the data folder; zip, copy and the indexer skip it; rename, move and trash refuse the data folder and any folder that holds it. | `a_share_cannot_expose_the_servers_data_folder`, `an_old_share_that_contains_the_data_folder_cannot_reach_the_database` |
| 5 | Medium | Share-link passwords could be guessed without limit, and each guess ran an argon2 hash while holding the database lock. | Wrong guesses count against the link and the client address with the sign-in limiter (5 per link, 20 per address, 15 minute lock, `429`). The hash runs off the async runtime and outside the database lock. | `share_link_passwords_cannot_be_guessed_without_limit` |
| 6 | Medium | The assistant key file (`.hearth-ai-key`) was created with the default mode (world readable) and a failed write was ignored, which would make every saved secret unreadable after a restart. | Created `0600`, tightened if an older one is found, a failed write is an error. A data folder the server creates is `0700`. | `the_api_key_is_encrypted_at_rest_and_its_file_is_private`, `a_new_data_folder_is_private_to_the_server_user` |
| 7 | Medium | Assistant batches: a `rename` replaced an existing file silently, and an undo could be replayed and move files that had since been put at the old name. No cap on operations. | A rename never overwrites (`409`); an undo works once (`409`); undo skips read-only shares; at most 200 operations and a 300 character summary. | `ai_batches_do_not_overwrite_files_and_cannot_be_undone_twice` |
| 8 | Medium | No security headers; no cross-origin check on writes. | `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, `Permissions-Policy`, COOP/CORP `same-origin` on every response. The web UI page gets a CSP (`script-src 'self'`, no inline script, `frame-ancestors 'none'`); API answers get `default-src 'none'; sandbox` and JSON is `no-store`. A write that carries the session cookie and a foreign `Origin` is refused with `403` (the `Origin` must match `Host`, or an entry of `X-Forwarded-Host` behind a proxy or tunnel, or the browser must say `Sec-Fetch-Site: same-origin`). Apps send no `Origin` and are unaffected. | `responses_carry_security_headers`, `cross_origin_writes_with_a_session_cookie_are_refused`, `hardening::tests` |
| 9 | Medium | The bundled SQLite had RUSTSEC-2026-0459 (CVE-2026-119375): a crafted database and `-wal` pair could return uninitialised memory. | `rusqlite` 0.32 to 0.41 (SQLite 3.54.1). No code changes were needed. | full suite |
| 10 | Low | A file named `..\..\x.dll` (legal on Linux and macOS) went into a zip as that name, which is a path traversal when the archive is extracted on Windows. | Zip entry names are rebuilt from plain segments (no backslash, colon, `.` or `..`). | `zip_entry_names_are_plain_even_when_a_file_name_holds_backslashes` |
| 11 | Low | The trash folder name could be created as a file; Windows device names (`CON`, `NUL`, `COM1`, `aux.txt`) and names ending in a dot or space were accepted. | Refused (the Windows rules only on Windows, where they apply). | `windows_device_and_rewritten_names_are_recognised`, `the_trash_folder_name_cannot_be_uploaded_as_a_file` |
| 12 | Low | A resumable-upload chunk was buffered in full (up to 512 MB) before being rejected for being over 32 MiB. | Refused while reading (`413`). | `upload_chunks_over_the_limit_are_refused_while_reading` |
| 13 | Low | Unlimited zip builds at once, each up to 1 GiB in memory. | At most two at a time, held until the archive is sent or the client goes away (`503` otherwise). | `only_a_few_archives_are_built_at_once_and_a_dropped_one_frees_its_slot` |
| 14 | Low | A public upload link allowed 256 MB per file, any number of files per request. | 256 MB and 50 files per request. | covered by the link limiter test; cap is a constant |
| 15 | Medium | `POST /api/v1/ai/batches/apply` (and undo) worked on any writable share. The admin's enabled-shares list (`allowed_share_ids`) was only enforced when chat read the index, so the assistant could change shares that were never switched on. Status: **fixed** | Every `share_id` in a batch must be in the list, checked over the whole batch before any operation runs (`403` `share is not enabled for the assistant`, nothing changes). The check runs at apply time, so a share removed after the batch was proposed is refused. Undo re-checks the shares it would touch and leaves the batch undoable. An empty list means nothing may be changed. | `ai_batches_only_touch_shares_the_admin_enabled` |
| 16 | Low | `GET /api/v1/system/info` returned the absolute `data_dir` (which can hold the OS user name) to any signed-in account; neither app displays it. Status: **fixed** | The field is returned to an owner or admin only and left out for a `member`. The rest of the object is unchanged. | `system_info_shows_the_data_folder_to_admins_only` |
| 17 | Low | `GET /api/v1/system/connect` advertised a `webdav` address (`<primary_url>/webdav/`) for a route the server does not serve, and the app showed it as a WebDAV address to copy. Status: **fixed** | The `webdav` field, the web and app models and the app's WebDAV section are removed. WebDAV is not a feature of the server. | `system_health_and_connect_info` (no `webdav` field), `connect_screen_test.dart` (no WebDAV text) |

The web UI and the app show the assistant settings editor only to an admin, and ask for a fresh key when the provider or base URL changes (`web/src/screens/Assistant.test.tsx`, `client/test/assistant_screen_test.dart`).

## Who can call what

"Any account" means a signed-in `member`, `admin` or `owner`. Every route not marked public answers `401` without a session. "Admin" means `owner` or `admin` and answers `403 {"error":"admin role required"}` to a member.

| Route | Required |
|---|---|
| `GET /healthz` | Public (liveness only) |
| `GET /api/v1/setup/status` | Public |
| `POST /api/v1/setup` | Public, only while no account exists (race-safe: one `BEGIN IMMEDIATE` transaction) |
| `POST /api/v1/login` | Public, rate limited |
| `POST /api/v1/logout` | Public (always `204`) |
| `GET /api/v1/public/links/{token}` | Public (name, mode, whether a password is needed) |
| `GET /api/v1/public/links/{token}/download` | Link token, plus its password when set (rate limited) |
| `POST /api/v1/public/links/{token}/upload` | Link token, plus its password when set (rate limited) |
| `GET /api/v1/system/browse` | Public before setup, admin after |
| Static web UI (`/`, `/assets/*`) | Public |
| `GET /api/v1/me` | Any account |
| `GET /api/v1/sessions`, `DELETE /api/v1/sessions/{id}`, `POST /api/v1/sessions/revoke-others` | Any account, own sessions only (the id is looked up with the caller's user id) |
| `GET /api/v1/backup/devices`, `POST /api/v1/backup/check`, `GET /api/v1/backup/library`, `POST /api/v1/backup/upload` | Any account |
| `GET /api/v1/settings/backup` | Any account |
| `PUT /api/v1/settings/backup` | Admin |
| `GET /api/v1/disks` | Any account |
| `GET /api/v1/shares` | Any account |
| `POST /api/v1/shares`, `PATCH /api/v1/shares/{id}`, `DELETE /api/v1/shares/{id}` | Admin |
| `GET .../shares/{id}/files`, `/download`, `/stream`, `/zip` | Any account |
| `POST .../shares/{id}/mkdir`, `/rename`, `/bulk-delete`, `/move`, `/copy`, `/zip`, `/upload`, `DELETE .../files` | Any account, and the share must be writable (`403 share is read-only`) |
| `POST /api/v1/uploads`, `PATCH /api/v1/uploads/{id}`, `POST /api/v1/uploads/{id}/complete` | Any account, writable share. Upload ids are 128-bit random and not tied to an account |
| `GET /api/v1/trash`, `POST /api/v1/trash/{id}/restore`, `DELETE /api/v1/trash/{id}`, `DELETE /api/v1/trash` | Any account (the trash is shared by all accounts) |
| `GET /api/v1/housekeeping/*`, `POST /api/v1/housekeeping/clean`, `POST /api/v1/housekeeping/duplicates/scan` | Any account (cleaning moves to the trash) |
| `GET /api/v1/housekeeping/space` | Any account (the Space map; reads the file index only, never the disk, so it works the same on an offline share. Same share pool as the rest of housekeeping: there are no per-account shares) |
| `GET/POST/DELETE /api/v1/favorites`, `/tags`, `/tags/{id}`, `/tags/{id}/items`, `GET /api/v1/organize/folder` | Any account |
| `GET /api/v1/search`, `GET /api/v1/index/status`, `POST /api/v1/index/rescan` | Any account |
| `GET /api/v1/versions`, `POST /api/v1/versions`, `POST /api/v1/versions/{id}/restore` | Any account (restore needs a writable share) |
| `/api/v1/albums*`, `/api/v1/playlists*`, `GET /api/v1/preview/text` | Any account |
| `GET /api/v1/share-links`, `POST /api/v1/share-links`, `DELETE /api/v1/share-links/{token}` | Any account (links are shared by all accounts) |
| `GET /api/v1/activity` | Any account |
| `GET /api/v1/users` | Any account |
| `POST /api/v1/users`, `DELETE /api/v1/users/{id}` | Admin (cannot delete yourself or the last account; deleting an account ends its sessions) |
| `GET /api/v1/ai/settings`, `POST /api/v1/ai/chat` | Any account |
| `POST /api/v1/ai/batches/apply`, `POST /api/v1/ai/batches/{id}/undo` | Any account, and every share the batch touches must be enabled for the assistant (`403` otherwise) |
| `PUT /api/v1/ai/settings` | Admin |
| `GET /api/v1/system/capabilities`, `/system/connect`, `/system/info`, `/system/health`, `GET /system/tunnel` | Any account (`/system/info` carries `data_dir` for an admin only) |
| `POST /api/v1/system/tunnel/start`, `POST /api/v1/system/tunnel/stop` | Admin |
| `GET /api/v1/shares/{id}/thumb` | Any account (same share rules as `download`; only images the server can decode) |
| `GET /api/v1/shares/{id}/convert-status`, `POST /api/v1/shares/{id}/convert`, `DELETE /api/v1/shares/{id}/convert` | Any account (same share rules as `stream`; converted files are written to the server's cache, never into a share) |
| `GET /api/v1/system/backup`, `GET /api/v1/system/backup/status` | Admin. The download is scrubbed: no sessions, agent tokens, share link tokens or assistant key |
| `GET /api/v1/sample` | Any account (says whether the sample folder is installed and whether you may manage it) |
| `POST /api/v1/sample`, `DELETE /api/v1/sample` | Admin |
| `POST /api/v1/setup` with `sample_files: true` | Public while no account exists, like setup itself. Refused (`403`) afterwards |
| `GET /api/v1/mcp/settings`, `PUT /api/v1/mcp/settings` | Admin |
| `GET /api/v1/mcp/tokens`, `POST /api/v1/mcp/tokens`, `DELETE /api/v1/mcp/tokens/{id}` | Admin |
| `POST /mcp` | An agent token (`Authorization: Bearer pnmcp_...`) and nothing else: sign-in tokens do not work here, agent tokens do not work on `/api/v1`. `404` while agent access is off (the default). `Origin`, when sent, must be this server's own host (`Host`, or `X-Forwarded-Host` behind a proxy). Rate limited |

IDOR check: ids are never trusted for a path. Trash ids, version ids and upload ids are looked up in the database and the stored path is re-validated with the same jail as a client path (a restore re-normalises `original_path`; a version restore re-checks that the stored copy is inside the versions folder). Session ids are scoped to the caller. Everything else (trash, versions, albums, links, batches, activity) is shared by every account by design: this is a household server with one pool of shares.

## Features added alongside the audit

These were reviewed together with the hardening above, and are covered by tests in `server/tests/security.rs` (`new_feature_routes_follow_the_audit_role_table`, the proxy and bearer tests), `server/tests/db_backup.rs`, `server/tests/mcp.rs`, `server/tests/sample.rs` and `server/tests/restore_cli.rs`.

- **Database backups.** A download holds password hashes and nothing that works as a live credential: `sessions`, `mcp_tokens` and `share_links` are empty and the stored assistant key is blanked. A restore clears `sessions`, `uploads` and `mcp_tokens` even in a hand-copied file, and takes the data folder's single-server lock, so it cannot run under a live server.
- **Agent access (MCP).** Off by default, admin-managed, own hashed tokens limited to chosen shares, the same path jail as the API, and `Origin` checked. Tokens are not in any backup.
- **Sample files.** Admin only, idempotent, refuses a symlinked folder, and deletes only files it can prove it wrote. It is the one share allowed inside the data folder.
- **Space map (`GET /api/v1/housekeeping/space`).** Signed in first (`401` before anything else, so a bad path is not told apart from no login). `share_id` is looked up in the database (`404` if unknown) and every row read is filtered by that id, so one share's entries and `share_name` never appear in another's answer, and no absolute path (a share's, or the data folder's) is returned: items carry share-relative paths only. The client's `path` goes through `normalize_relative` (`..`, absolute, drive, UNC, NUL, over-long and the trash folder are `400`) and is then only compared with `file_index.path` for that share. It is never joined to a share root or opened, so there is no disk access to jail. The index never records symlinks (it reads entries without following links), so a link out of a share, or one pointing inside it, adds nothing to a total and cannot be opened as a folder (`404`). Work is bounded: SQLite adds up the rows and the server keeps at most 200 children (the rest are folded into `other`) however big the folder is, and the sums run on the blocking pool (`spawn_blocking`) so a huge share cannot stall the async workers (the database lock is held while SQLite adds up the rows, as for the other housekeeping reads). Tests: `space_requires_login`, `space_keeps_shares_apart_and_never_shows_a_disk_path`, `space_does_not_follow_a_symlink_out_of_the_share`, `space_refuses_paths_that_leave_the_share` in `server/tests/api.rs` and `space_map_follows_the_audit_role_table` in `server/tests/security.rs`.
- **Thumbnails and conversion progress.** Authenticated, share-scoped, and bounded (image size limits; at most two conversions at once). The web UI's Content-Security-Policy allows same-origin and `blob:` images and media only.

## What was checked and found sound

- **Path jail.** `normalize_relative` rejects `..`, absolute paths, `\` converted to `/`, drive letters, UNC and alternate data streams (`:`), NUL and over-long paths. `resolve_in_share` canonicalises the deepest existing ancestor and checks it with a component-wise prefix test (`share` does not contain `share2`), including a final symlink, and refuses the share's trash by real path as well as by name. Deletes act on the link, not its target. Copy and zip skip symlinks. Restore from trash and version restore re-validate stored paths.
- **Zip.** Entries are built from the resolved file system tree; symlinks are skipped; a 1 GiB and 5,000-file cap is enforced.
- **Uploads.** Names go through `require_filename` / `safe_filename`; files are created with `create_new`, so a name collision picks a new name rather than overwriting.
- **Content handling.** `content_type_for` is an allow-list of image and video types; everything else (including `.html`, `.svg`, `.js`) is `application/octet-stream` with `Content-Disposition: attachment`, and `inline` preview is honoured only for images and video. A user file therefore cannot run script on the UI's origin. Text preview returns JSON.
- **Sessions and cookies.** 256-bit random tokens, stored as SHA-256; `HttpOnly; SameSite=Lax; Path=/`, `Secure` behind a trusted HTTPS proxy; logout, revoke and user deletion delete the sessions; tokens are never in a URL or a log. There is no password-change route, so there is nothing to revoke on change.
- **State-changing requests.** Every write is `POST`, `PUT`, `PATCH` or `DELETE`; JSON routes use a strict JSON extractor (a cross-site form post cannot send `application/json`); no `GET` writes. CORS is not enabled.
- **Brute force.** Sign-in lockout by username and by address (see API.md); setup cannot run twice; password hashing is Argon2id (`argon2` 0.5 defaults: 19 MiB, 2 passes, 1 lane); unknown users are checked against a dummy hash.
- **Secrets.** The assistant key is never returned (only `has_api_key`) and never logged; the error shown for a failed provider call is a fixed string. Tokens are hashed at rest.
- **Subprocesses.** `ffmpeg` and `cloudflared` are started with argument arrays, never a shell. `ffmpeg` gets a protocol allow-list of `file` and a demuxer allow-list, so a text file named `.mkv` cannot make it read other files or URLs. The tunnel only forwards to `127.0.0.1` on the server's own port.
- **Range and caches.** Only one byte range per request; the conversion cache is capped at 4 GiB and evicted oldest first; at most two conversions run at once.
- **SQL.** All values are bound parameters; the `format!` calls in SQL build a constant column list, a constant range clause, and a run of `?` marks for the Space map's `IN` list.
- **Dependencies.** `npm audit` in `web/`: 0 vulnerabilities. `cargo deny check advisories`: one vulnerability (fixed, #9) and one unmaintained notice (below).
- **Apps.** The token is kept in `flutter_secure_storage` (Keychain, Android Keystore-backed storage); preferences hold only the server URL, theme and device name; no code disables certificate checks or installs a bad-certificate callback; there are no deep links; the macOS app is sandboxed with the network client entitlement only.

## What remains

| Item | Risk | Recommendation |
|---|---|---|
| First-run setup (and the host folder browser) is open to anyone who can reach the server until an account exists. **Accepted, known.** | Medium on a shared network, only until setup is done. | Print a one-time setup code in the server console and require it, or accept setup from loopback only unless `POCKET_NAS_BIND` is set deliberately. This changes first-run for phones, so it needs a product decision. |
| Share-link tokens are stored in plain text in the database, on purpose: a link must stay copyable from the web UI and the app after it is made, which a hash would prevent. **Accepted.** (Database backups empty `share_links`, so a downloaded backup does not carry them.) | Low, needs the database file. | Keep as is. Revoke a link to kill it. |
| No per-account share permissions: every account can read, write and empty the trash of every share, and see all links and activity. | Medium for households that do not trust each other. | Add per-share access lists and per-account trash. This is a design change. |
| No way to change a password or a role. | Low | Add `POST /api/v1/me/password` that ends the other sessions, and a role change for admins. |
| Password policy is 8 characters minimum, no breach check. Lockout is keyed by username, so someone can lock a known name out for 15 minutes. | Low, documented design. | Raise the minimum, consider a common-password list. |
| Check-then-use gap between resolving a path and opening it. Someone who can already write inside a share can swap a folder for a symlink in that gap. | Low (needs write access to the share, who can read it anyway). | Resolve with `openat`-style directory handles. |
| The assistant key is encrypted with a SHA-256 keystream and a key file next to the database, with no authentication tag. It protects against a leaked database alone, not against someone with the whole data folder. | Low | Use an AEAD (XChaCha20-Poly1305) or the OS keychain. |
| Photo backup upload and zip downloads hold the whole file or archive in memory (up to 512 MB and 1 GiB). The two zip slots are held until the archive is sent, so a signed-in client that stalls its download can keep both slots (and the zip feature unavailable) until it disconnects; there is no write timeout. | Low, needs an account. | Stream the zip from disk and the backup upload to disk, then the slot is only needed to build. A reverse proxy with a send timeout also bounds this. |
| There is no disk quota, and public upload links accept any number of requests. (Unfinished resumable uploads are now removed after `POCKET_NAS_UPLOAD_TTL_HOURS`, 24 by default.) | Low, needs an account or a link. | Add an optional quota and a per-link total. |
| An existing share that sits inside the data folder stops working (everything under the data folder is now refused). The one exception is `<data folder>/sample-files`, the folder the optional sample files feature creates and shares itself. | Behaviour change. | Move the data folder with `POCKET_NAS_DATA_DIR`, or move the share. |
| `chrono` is unmaintained (RUSTSEC-2026-0543). No exploit; no fixed version exists. | Informational | Move to `time` or `jiff` in a separate change. |
| Android allows cleartext HTTP to any host (`usesCleartextTraffic`); iOS and macOS allow it for local networking only. HTTP on the home network is deliberate. | Low | Prefer a Tailscale or HTTPS address away from home. A `network_security_config` cannot match private IP ranges, so this stays as is. |
| The session cookie is `Secure` only behind a trusted HTTPS proxy, and there is no HSTS, because the server is normally reached over plain HTTP on the LAN. | Informational | Terminate TLS at your proxy and set HSTS there ([remote-access.md](remote-access.md)). |
| While the built-in tunnel is on, any local process on the host that connects from loopback can set `CF-Connecting-IP` and so choose its address for lockout purposes. | Low (needs code on the host). | None needed. |

## What was not run

- Windows and Linux behaviour for junctions, reserved names and alternate data streams was reviewed in code and covered by unit tests of the name rules only. The suite ran on macOS.
- `ffmpeg` was not run against hostile input; the hardening flags were reviewed, not fuzzed.
- `cargo audit` is not installed; `cargo deny check advisories` (same RustSec database) was used.
- Flutter dependencies were not scanned with a tool. `flutter analyze` and the app tests for the assistant screen were run.
- No third-party penetration test, no fuzzing, no load testing of the limits.
