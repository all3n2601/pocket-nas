# Pocket NAS HTTP API

Prefix: `/api/v1`

Default bind: `0.0.0.0:8787` (`POCKET_NAS_BIND` overrides, as do the older `HEARTH_BIND` and `NAS_BIND`, for example `127.0.0.1:8787`).

This file is the contract. Servers and clients use these paths, field names, and status codes. Do not add a second spelling of a field. Do not hardcode drive letters. `E:` and `H:` are not special.

JSON uses `Content-Type: application/json`. Errors are:

```json
{ "error": "short reason" }
```

Timestamps are RFC3339 UTC (`2026-06-02T15:04:05Z`). Sizes and ids that are integers are JSON numbers. Paths inside a share are relative, use `/`, and have no leading slash. The share root is `""`.

## Contents

- [Auth](#auth) (including [cross-origin writes and security headers](#cross-origin-writes-and-security-headers))
- [Data on disk](#data-on-disk)
- [Objects](#objects)
- [Setup and session](#setup-and-session)
- [Sessions and devices](#sessions-and-devices)
- [Users and roles](#users-and-roles)
- [Disks and shares](#disks-and-shares)
- [Path jail](#path-jail)
- [Files](#files)
- [Bulk operations](#bulk-operations)
- [Resumable upload](#resumable-upload)
- [Trash](#trash)
- [File versions](#file-versions)
- [Favorites and tags](#favorites-and-tags)
- [Albums, playlists and text preview](#albums-playlists-and-text-preview)
- [Search and index](#search-and-index)
- [Housekeeping](#housekeeping)
- [Photo backup](#photo-backup)
- [Image thumbnails](#image-thumbnails)
- [Capabilities and video conversion](#capabilities-and-video-conversion)
- [Video conversion jobs](#video-conversion-jobs)
- [Share links and activity](#share-links-and-activity)
- [Assistant](#assistant)
- [System and health](#system-and-health)
- [Remote access](#remote-access) (including the [Cloudflare quick tunnel](#cloudflare-quick-tunnel))
- [Database backup and restore (admin)](#database-backup-and-restore-admin)
- [Sample files](#sample-files)
- [MCP (agent access)](#mcp-agent-access)
- [Static web UI](#static-web-ui)
- [Server behavior](#server-behavior)

## Auth

No accounts exist until setup succeeds.

- Browser: HTTP-only cookie `pocket_nas_session`. Attributes: `HttpOnly; SameSite=Lax; Path=/; Max-Age=2592000`. `Secure` is added (on login, setup, and the cookies cleared by logout or by revoking the current session) only when the request came through a trusted proxy (`POCKET_NAS_TRUST_PROXY=1`, or the built-in Cloudflare tunnel's `cloudflared` while it is on, see [Cloudflare quick tunnel](#cloudflare-quick-tunnel)) and its last `X-Forwarded-Proto` value is `https`; otherwise it is never set, so plain-HTTP LAN access keeps working. Do not put the token in `localStorage`.
- Apps: `Authorization: Bearer <token>`.
- Same account table for both.

The raw token is 32 random bytes from `getrandom`, hex-encoded (64 lowercase hex chars). Store only `SHA-256` of the token (`sha2` crate) in SQLite. Hash the presented cookie or bearer token the same way before lookup. Sessions last 30 days.

If both a cookie and a bearer token are sent, accept the request when either one is a live session. Logout deletes the presented session (or both when both are valid) and always sends `Set-Cookie: pocket_nas_session=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0`.

Public routes (no session):

- `GET /healthz`
- `GET /api/v1/setup/status`
- `POST /api/v1/setup`
- `POST /api/v1/login`
- `POST /api/v1/logout` (always `204`; a missing session still clears the cookie and succeeds)
- `GET /api/v1/public/links/{token}`, `GET /api/v1/public/links/{token}/download` and `POST /api/v1/public/links/{token}/upload`: the link token is the credential (see [Share links and activity](#share-links-and-activity))
- `GET /api/v1/disks` and `GET /api/v1/system/browse`, but only while setup is still required (they let the setup screen pick folders). Afterwards they need a session
- `/mcp` does not use a session either: it needs an agent token (see [MCP](#mcp-agent-access))

Every other `/api/v1` route requires a session. Missing or dead session: `401` `{"error":"unauthorized"}`. Routes that change shares, accounts, the assistant, agent access, the tunnel or the database backup also need the `owner` or `admin` role: `403` `{"error":"admin role required"}` otherwise (see [Users and roles](#users-and-roles)). Where a section below does not mention a role, any signed-in account may call the route.

Passwords: argon2 (`argon2` crate, default `Argon2` parameters). Never log passwords or tokens.

### Cross-origin writes and security headers

A `POST`, `PUT`, `PATCH` or `DELETE` that carries the session **cookie** and an `Origin` header is refused with `403` `{"error":"cross-origin request refused"}` unless the origin is this server's own. The `Origin` host (and port) must equal `Host`, or, behind a reverse proxy or tunnel that rewrites `Host`, an entry of `X-Forwarded-Host` (a comma separated list is accepted). A request whose `Sec-Fetch-Site` is `same-origin` is also accepted. Requests without a cookie (the phone and Mac app with a bearer token, scripts, `/mcp`) and all `GET`, `HEAD` and `OPTIONS` requests are not subject to this check. `/mcp` has its own `Origin` rule (see [MCP](#mcp-agent-access)) that follows the same host comparison.

Every response carries `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Referrer-Policy: no-referrer`, a restrictive `Permissions-Policy`, and `Cross-Origin-Opener-Policy` and `Cross-Origin-Resource-Policy` of `same-origin`. The web UI page also carries a `Content-Security-Policy` (own scripts only, no inline script; images and media from the server itself or `blob:`). API and `/mcp` answers carry `default-src 'none'; sandbox`, and their JSON is `Cache-Control: no-store`. See [docs/security-audit.md](docs/security-audit.md).

## Data on disk

SQLite file: `{data_dir}/hearth.db`. Partial uploads: `{data_dir}/uploads/{id}.partial`. Create `data_dir` at runtime.

Converted video cache: `{data_dir}/transcode/{hash}.mp4`, with in-progress conversions written as `{hash}.part` and renamed when complete. Never write into a share. The cache is capped at 4 GiB; least-recently-used conversions are evicted, never the file currently being served, and stale `.part` files are removed. `ffmpeg` is resolved from `POCKET_NAS_FFMPEG` when that variable is non-empty (an invalid path means conversion is unavailable, with no fallback) and otherwise as the first `ffmpeg` on `PATH` (`ffmpeg.exe` or `ffmpeg` on Windows). When it is missing, video conversion is unavailable and download-only behavior is unchanged.

Resolve `data_dir` only for the real server process:

1. `POCKET_NAS_DATA_DIR` (or the older `HEARTH_DATA_DIR`, `NAS_DATA_DIR`) when it is non-empty.
2. Else if the current directory contains `server` and `web`, use `{cwd}/data`.
3. Else if the parent of the current directory contains `server` and `web`, use `{parent}/data`.
4. Else `{directory of the executable}/data`.

Tests call the app constructor with an explicit temporary directory. They must not use this default, must not create `{project}/data`, and must not write to any path outside that temp directory.

The database file keeps the name `hearth.db` from before the project became Pocket NAS. Legacy installs may still have `nas.db`: the server opens it when `hearth.db` is missing and renames it on startup when the file is not locked. Browser cookies named `hearth_session` or `nas_session` are still accepted until users log in again (new cookies use `pocket_nas_session`), and logout clears all three.

The database schema below is the original core, abridged. `users` also has a `role` column (`owner`, `admin` or `member`), and later features add tables for the file index and its search and hash caches, favorites, tags, albums, playlists, share links, the activity log, assistant batches, file versions and agent tokens. `server/src/db.rs` is the full schema. Clients never read the database, so only the HTTP routes are part of the contract.

```sql
CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  username TEXT NOT NULL UNIQUE,
  password_hash TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,
  user_id INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  id TEXT UNIQUE,                -- 16 hex chars, public handle (never authenticates)
  device_name TEXT NOT NULL DEFAULT 'Unknown device',
  user_agent TEXT NOT NULL DEFAULT '',
  ip TEXT NOT NULL DEFAULT '',
  last_seen_at TEXT
);

CREATE TABLE shares (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  path TEXT NOT NULL,
  writable INTEGER NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE trash_items (
  id TEXT PRIMARY KEY,           -- 16 hex chars; the item is stored at {share}/.hearth-trash/{id}
  share_id INTEGER NOT NULL,
  original_path TEXT NOT NULL,
  name TEXT NOT NULL,
  is_dir INTEGER NOT NULL,
  size INTEGER NOT NULL,
  deleted_at TEXT NOT NULL
);

CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE uploads (
  id TEXT PRIMARY KEY,
  share_id INTEGER NOT NULL,
  directory TEXT NOT NULL,
  filename TEXT NOT NULL,
  total_size INTEGER NOT NULL,
  received INTEGER NOT NULL,
  temp_path TEXT NOT NULL,
  created_at TEXT NOT NULL
);

CREATE TABLE backup_assets (
  id INTEGER PRIMARY KEY,
  device_id TEXT NOT NULL,
  device_name TEXT NOT NULL,
  asset_id TEXT NOT NULL,
  filename TEXT NOT NULL,
  size INTEGER NOT NULL,
  taken_at TEXT NOT NULL,
  relative_path TEXT NOT NULL,
  share_id INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (device_id, asset_id)
);
```

`settings` holds small server options: the photo backup share and folder, the assistant configuration, and whether agent access is on. Enable WAL and foreign keys.

A share is `online` when its stored path exists and is a directory. A missing path is offline. The process keeps running. Offline shares still appear in `GET /shares`. File and backup writes against an offline share return `503` `{"error":"share offline"}`.

## Objects

```json
{ "id": 1, "username": "ada" }
```

```json
{
  "id": 1,
  "name": "Media",
  "path": "D:\\Media",
  "writable": true,
  "online": true
}
```

`path` is the canonical directory the owner chose, with the Windows `\\?\` prefix removed. `writable` and `online` are booleans.

```json
{
  "name": "Media",
  "path": "D:\\",
  "total_bytes": 1000,
  "free_bytes": 400,
  "kind": "external",
  "online": true
}
```

`kind` is `"internal"`, `"external"`, or `"unknown"`.

```json
{
  "path": "albums",
  "entries": [
    {
      "name": "clip.mp4",
      "path": "albums/clip.mp4",
      "is_dir": false,
      "size": 1048576,
      "modified_at": "2026-06-02T15:04:05Z"
    }
  ]
}
```

Directory entries use `"size": 0`. Sort directories first, then name, case-insensitive. `modified_at` comes from file metadata.

```json
{ "name": "photo (2).jpg", "path": "albums/photo (2).jpg", "size": 2048 }
```

```json
{ "share_id": 1, "folder": "Camera" }
```

When backup has never been set, `share_id` and `folder` are JSON `null`.

```json
{
  "asset_id": "A1",
  "device_id": "phone-1",
  "device_name": "Pixel",
  "filename": "IMG.jpg",
  "size": 10,
  "taken_at": "2026-05-01T12:00:00Z",
  "relative_path": "Camera/Pixel/2026/05/IMG.jpg"
}
```

## Setup and session

### `GET /api/v1/setup/status`

`200` `{ "setup_required": true }` when the users table is empty, otherwise false.

### `POST /api/v1/setup`

Works only while setup is required. After that: `403` `{"error":"setup already completed"}`.

```json
{
  "username": "ada",
  "password": "correct horse",
  "shares": [
    { "name": "Media", "path": "/path/to/media", "writable": true }
  ],
  "backup": { "share_path": "/path/to/media", "folder": "Camera" }
}
```

Rules:

- `username`: trimmed, 1 to 64 characters, no control characters.
- `password`: 8 to 200 characters.
- `shares` has at least one item. Each `name` is trimmed, 1 to 80 characters. Each `path` must already exist, must be a directory, and must be a directory the process can open. Reject missing paths with `400`. Reject two shares that canonicalize to the same directory with `409`.
- `backup.share_path` must be an existing directory and must canonicalize to one of the shares in this request. `backup.folder` is a relative folder name (see path jail). Empty, absolute, or escaping folders are `400`.
- Do not create share directories. The owner picks directories that already exist.

`201` with the auth object, and set the cookie:

```json
{ "token": "<64 hex chars>", "user": { "id": 1, "username": "ada", "role": "owner" } }
```

`role` is `owner`, `admin` or `member`. The setup account is `owner`.

### `POST /api/v1/login`

```json
{ "username": "ada", "password": "correct horse" }
```

`200` with the same auth object and the cookie. Unknown user or wrong password: `401` `{"error":"invalid credentials"}` (same body either way).

`device_name` (optional, string) names this device in the session list: trimmed, 1 to 64 characters, no control characters. When it is missing or invalid the server derives a label such as "Chrome on macOS" from `User-Agent`. `POST /api/v1/setup` accepts the same field.

**Lockout.** A failed login (wrong password or unknown user) counts against the lowercased username and against the client address. 5 failures lock that username for 15 minutes from the failure that triggered the lock. 20 failures from one address block that address for 15 minutes. A successful login clears the username's counter (not the address's). While locked the server answers `429` `{"error":"too many attempts","retry_after_seconds":N}` with a `Retry-After: N` header, even when the password is right. Counters live in memory and reset when the server restarts. Attempts are counted before the password is checked, so simultaneous guesses cannot outrun the lock (a good login gives its count back to the address). The client address is the TCP peer, with IPv6 grouped by /48 (a customer's usual allocation; such addresses appear as `2001:db8:1::/48` in the session list); the last `X-Forwarded-For` entry (the one a trusted proxy appends) is used only when the environment variable `POCKET_NAS_TRUST_PROXY=1` is set and it parses as an IP address. While the built-in Cloudflare tunnel is on and `POCKET_NAS_TRUST_PROXY` is not set, a request from a loopback TCP peer (that is `cloudflared`) uses `CF-Connecting-IP`, else the last `X-Forwarded-For` entry; requests from any other peer ignore those headers. If the in-memory tracker is full of live entries, logins from names it is not already tracking are refused (`429`) until entries expire rather than forgetting anyone's count. Unknown usernames are checked against a dummy hash so timing does not reveal whether an account exists.

### `POST /api/v1/logout`

`204` empty body. Clear the cookie. Delete the presented session when there is one. Still `204` when the caller was already logged out.

### `GET /api/v1/me`

`200` `{ "id": 1, "username": "ada", "role": "owner" }`. Apps use `role` to hide controls that need an admin; the server enforces it regardless.

## Sessions and devices

### `GET /api/v1/sessions`

`200`

```json
{
  "sessions": [
    {
      "id": "0123456789abcdef",
      "device_name": "Pixel 8",
      "ip": "192.168.1.20",
      "created_at": "2026-05-01T12:00:00Z",
      "last_seen_at": "2026-05-02T09:30:00Z",
      "current": true
    }
  ]
}
```

Live (unexpired) sessions, most recently seen first. `current` marks the session that made the request. `id` is a public handle only; it never authenticates. `last_seen_at` is updated at most once a minute.

### `DELETE /api/v1/sessions/{id}`

`204`. Signs that device out. Unknown id: `404`. When `{id}` is the current session this behaves like logout and also clears the cookie.

### `POST /api/v1/sessions/revoke-others`

`200` `{ "revoked": 2 }`. Signs out every session except the current one.

### `GET /api/v1/backup/devices`

`200`

```json
{
  "devices": [
    { "device_id": "phone-1", "device_name": "Pixel", "photos": 2, "bytes": 20, "last_backup_at": "2026-05-02T12:00:00Z" }
  ]
}
```

Phones that have backed up photos, from `backup_assets`, most recent backup first. Read-only.

## Users and roles

Accounts have a `role`: `owner` (the setup account), `admin` or `member`. Owner and admin may manage accounts, shares, the assistant, agent access, the tunnel and database backups; a member may not (`403` `{"error":"admin role required"}`). Files, tags and the other routes below work the same for every signed-in role. See [`GET /api/v1/me`](#get-apiv1me) for the caller's own role.

### `GET /api/v1/users`

Any signed-in user. `200`:

```json
{
  "users": [
    { "id": 1, "username": "ada", "role": "owner", "created_at": "2026-12-01T09:00:00Z" }
  ]
}
```

Oldest id first. Password hashes are never returned.

### `POST /api/v1/users`

Owner or admin only. `username` is trimmed and must be 1 to 64 bytes, `password` at least 8 bytes (`400` otherwise), `role` is `owner`, `admin` or `member` and defaults to `member` (any other value also becomes `member`).

```json
{ "username": "bob", "password": "long enough", "role": "member" }
```

`201` `{ "id": 2, "username": "bob", "role": "member", "created_at": "2026-12-26T10:00:00Z" }`. A name that is taken (case-sensitive match on the stored name): `409` `{"error":"username already exists"}`. Recorded in the activity log as `user_create`.

### `DELETE /api/v1/users/{id}`

Owner or admin only. `200` `{ "ok": true }`. Deletes the account and signs out all of its sessions. Refused with `400` for your own account (`cannot delete your own account`) and for the last remaining account (`cannot delete the last account`). Unknown id: `404` `{"error":"user not found"}`.

## Disks and shares

### `GET /api/v1/disks`

`200` array of disk objects the operating system reports right now. Listed disks are `"online": true`.

Fields:

- `name`: volume label or disk name when it is human-readable. When the OS name is a volume GUID or empty, use the mount path.
- `path`: mount path.
- `total_bytes`, `free_bytes`: from `sysinfo` (`total_space`, `available_space`).
- `kind`: see below.
- Do not invent disks. Do not treat any letter as special. Each volume is listed once, so free space is never counted twice:
  - A mount path repeated (ignoring case) is one disk.
  - Linux and other Unix systems: mounts of the same device node (`/dev/...`), such as bind mounts and btrfs subvolumes, are one disk, shown under the shortest mount path.
  - macOS: `/` and `/System/Volumes/Data` are one volume (the boot volume and its data volume share one APFS container), as are the other `/System/Volumes/*` helper volumes of that container. `/` is shown. Two other mounts with the same label, size and free space are also one disk.
  - Windows: only the drive letter (mount path) identifies a disk. Two drives with the same label are two disks.
- Without a session this works only while setup is required (see [Auth](#auth)).

Kind:

- On Windows, `sysinfo` often reports USB disks as fixed. Compile with the `windows` crate and query storage bus type for the mount. USB, SD, MMC, and 1394 are `"external"`. `DRIVE_REMOVABLE` and `DRIVE_CDROM` are `"external"`. ATA, SATA, NVMe, RAID, SAS, SCSI, virtual, and file-backed virtual are `"internal"`. `DRIVE_REMOTE` is `"unknown"`. When the bus query fails and the drive type is fixed, use `"unknown"` because a USB disk can look fixed.
- On other systems, use `sysinfo` removable state or mount flags. Removable means `"external"`. A definite non-removable disk means `"internal"`. When the OS does not say, use `"unknown"`.

### `GET /api/v1/shares`

`200` array of share objects, oldest id first.

### `POST /api/v1/shares`

```json
{ "name": "Media", "path": "/path/to/media", "writable": true }
```

Same name and path rules as setup. Owner or admin only (`403` `{"error":"admin role required"}` for a member): a share exposes a folder of the host to every account. The path may not contain, or sit inside, the server's data folder (`400`), except for the sample files folder `<data dir>/sample-files`, which only [Sample files](#sample-files) creates. `201` share object.

### `PATCH /api/v1/shares/{id}`

Owner or admin only. Any of `name`, `path`, `writable`. Omitted fields stay as they are. An empty object returns the current share. A new `path` must be an existing directory. Unknown id: `404`. `200` share object.

### `DELETE /api/v1/shares/{id}`

Owner or admin only. `204`. Removes the row only. Does not delete files on the disk. Unknown id: `404`. Backup settings that still point at this id are left in place until the owner changes them. Backup upload then fails with `409` `{"error":"backup share is unavailable"}` when the share row is gone, or `503` when the directory is offline.

### `GET /api/v1/settings/backup`

`200` backup settings object.

### `PUT /api/v1/settings/backup`

Owner or admin only.

```json
{ "share_id": 1, "folder": "Camera" }
```

`share_id` must be an existing share. `folder` follows the path jail and may contain nested segments (`Photos/Phone`) but not `..`, a leading slash, or a drive letter. `200` backup settings object.

## Path jail

Every file path is relative to that share's root.

1. Reject NUL.
2. Turn `\` into `/`.
3. Reject a leading `/`, a leading `~`, and a drive letter (`C:` or similar).
4. Split on `/`. Skip empty segments and `.`. Reject `..`. Reject a segment that contains `:` or is otherwise not a single path segment.
5. Join onto the share root. Canonicalize. On Windows, drop the `\\?\` prefix before the prefix check (`dunce` is fine).
6. The canonical path must be the canonical share root or a path inside it. Component-wise prefix: a root of `...\share` must not accept `...\share2`.
7. When the target does not exist yet (upload, mkdir, resumable complete), canonicalize the nearest existing parent and check that parent, then append the remaining single segments. Those remaining segments have already passed step 4.
8. Follow symlinks via canonicalize. If the canonical path is outside the root, reject with `400` `{"error":"path escapes share"}`.

Read-only shares (`writable: false`) reject upload, resumable upload, mkdir, rename, and delete with `403` `{"error":"share is read-only"}`. Backup upload writes through the backup share, so a read-only backup share is also `403`.

## Files

All of these require a session. `{id}` is the share id. Unknown share: `404` `{"error":"share not found"}`. Offline share: `503` `{"error":"share offline"}`.

### `GET /api/v1/shares/{id}/files?path=`

`path` missing or empty lists the share root. `200` file list object. Missing path: `404`. A path that is a file: `400`.

### `GET /api/v1/shares/{id}/download?path=`

`path` is required and must be a file inside the share. Stream the bytes. `Content-Disposition: attachment` with `filename` and `filename*` (UTF-8). Guess a simple content type from the extension (`image/jpeg`, `image/png`, `image/gif`, `image/webp`, `video/mp4`, `video/quicktime`, `video/webm`, `video/x-m4v`) and use `application/octet-stream` otherwise. Directory path: `400`.

Every response carries `Accept-Ranges: bytes`, so players can seek without downloading the whole file. A request with a single `Range: bytes=a-b`, `bytes=a-` or `bytes=-n` header answers `206 Partial Content` with `Content-Range: bytes a-b/total` and only those bytes (an end past the file is clamped). A range that starts at or after the end of the file, `bytes=-0`, or any range on an empty file answers `416` with `Content-Range: bytes */total`. A malformed range, several ranges (`bytes=0-1,5-6`), another unit, or a request that also sends `If-Range` is ignored and answers the whole file with `200`. Login, share and path rules are the same for ranged requests.

### `POST /api/v1/shares/{id}/mkdir`

```json
{ "path": "albums/2026" }
```

Creates that directory inside the share, including missing parents that are still inside the jail. `201` `{ "path": "albums/2026" }`. Already exists: `409`.

### `POST /api/v1/shares/{id}/rename`

```json
{ "from": "a.jpg", "to": "b.jpg" }
```

Both values are relative paths inside the share. The destination parent must exist. This operation does **not** apply the collision rule. If the destination exists: `409`. `200` `{ "from": "a.jpg", "to": "b.jpg" }`.

### `DELETE /api/v1/shares/{id}/files?path=`

`path` is required. Moves a file, or a directory and its contents, to the share's trash (see Trash); nothing is destroyed until it is deleted there or expires. Refuses the share root itself (`path` empty): `400`. `204`.

**Reserved name.** `.hearth-trash` at a share root holds the trash. It is omitted from listings, and any path whose first segment is `.hearth-trash` (case-insensitive), or that resolves into that folder (for example through a symlink), is rejected with `400 {"error":"reserved name"}` by every file operation and by the backup folder setting.

### `POST /api/v1/shares/{id}/upload`

`multipart/form-data`, file field name `file` (one file). Query `path` is the destination directory inside the share. Missing or empty `path` means the share root.

If that file name already exists in the destination directory, keep both by allocating `name (2).ext`, then `name (3).ext`, and so on. Split the extension at the last dot. A leading dot with no other dot is not an extension (`.gitignore` becomes `.gitignore (2)`). `archive.tar.gz` becomes `archive.tar (2).gz`. `README` becomes `README (2)`.

`201` stored-file object. The name and `path` are the allocated ones.

Raise the body limit on this route and on backup upload so a large photo or video is not cut off at the framework default (at least 512 MiB). JSON routes can stay small (2 MiB).

## Bulk operations

Act on several files at once. All of these need a session and use the same share rules as [Files](#files): unknown share `404`, offline share `503`, and a read-only share `403` where a write is involved. Each path goes through the [path jail](#path-jail). Items are handled one by one, so one failure never stops the rest, and a bad item is reported in `failed` rather than as an HTTP error.

### `POST /api/v1/shares/{id}/bulk-delete`

Moves each path to the share's trash (see [Trash](#trash)). The share must be writable.

```json
{ "paths": ["a.jpg", "old/notes.txt"] }
```

`200` `{ "trashed": 2, "failed": [] }`. `failed` holds `{ "path", "error" }` for each path that could not be trashed (for example `not found`, `path escapes share`, or `cannot delete share root` for an empty path). Each trashed item is logged as `trash` in the activity log.

### `POST /api/v1/shares/{id}/move`

### `POST /api/v1/shares/{id}/copy`

`{id}` is the source share. Both take the same body:

```json
{ "paths": ["a.jpg", "old"], "dest_share_id": 2, "dest_dir": "archive" }
```

- `dest_share_id` is optional and defaults to the source share.
- `dest_dir` is relative to the destination share, `""` (the default) is its root, and it must already be an existing directory (`404` `not found` or `400` `not a directory`).
- The destination share must be writable. For `move` the source must be writable too; `copy` may read from a read-only share.
- Each item keeps its name. There is no keep-both rule here: when the name is already taken in `dest_dir` that item fails with `destination already exists` and nothing is overwritten.
- A folder cannot go into itself (`cannot move or copy a folder into itself`), the share root cannot be moved (`cannot move share root`), and the server's own data folder cannot be moved. Copying skips symbolic links (reported as an error), the trash folder and the data folder.
- `move` renames when it can and otherwise copies and then removes the original.

`200`:

```json
{
  "succeeded": [{ "from": "a.jpg", "to": "archive/a.jpg" }],
  "failed": [{ "path": "old", "error": "destination already exists" }]
}
```

`from` and `to` are the final relative paths in the source and destination shares. Logged as `move` or `copy` in the activity log.

### `GET /api/v1/shares/{id}/zip?path=`

Downloads a file or folder as a ZIP archive. `path` is optional: empty means the whole share. Needs read access only.

`200` `Content-Type: application/zip`, `Content-Disposition: attachment` with `<name>.zip` (the last path segment, or the share name for the root, reduced to letters, digits, `-`, `_`, `.` and spaces), and a `Content-Length`. Entries are stored without compression, with UTF-8 names, folders recreated by their paths. Symbolic links, the trash folder and the server's data folder are left out. The archive is built in memory and is not seekable (no `Range`).

Limits: at most 5000 files and 1 GiB in total (`400` `too many files for zip download` or `selection exceeds 1 GB zip limit`), and at most 2 archives are built at the same time (`503` `too many downloads in progress, try again shortly`).

### `POST /api/v1/shares/{id}/zip`

Same as the `GET` above for several items at once. Body:

```json
{ "paths": ["a.jpg", "old"], "name": "holiday" }
```

`paths` must hold at least one item (`400` `select at least one item`); each is stored under its last segment. `name` is optional (sanitised like above, default the share name). Same response, limits and errors as `GET`. Any path that fails the path jail or does not exist fails the whole request (unlike move and copy).

## Resumable upload

### `POST /api/v1/uploads`

```json
{
  "share_id": 1,
  "directory": "albums",
  "filename": "clip.mp4",
  "total_size": 1048576
}
```

`directory` is relative (empty means the share root) and must jail to an existing directory inside the share. `filename` is a single segment. `total_size` is a non-negative integer.

`201` `{ "id": "<hex>", "offset": 0 }`.

Each call creates a new upload row and an empty temp file under the data directory. `id` is 16 random bytes, hex-encoded.

### `PATCH /api/v1/uploads/{id}`

Raw body (not JSON, not multipart). Header `Upload-Offset` is required and must equal the number of bytes already stored. On mismatch: `409` `{"error":"offset mismatch"}`. A chunk that would pass `total_size`: `400`. Empty body: `400`. Append the bytes, update `received`.

`200` `{ "id": "<id>", "offset": 4096 }`.

Cap one chunk at 32 MiB.

### `POST /api/v1/uploads/{id}/complete`

When `received != total_size`: `409` `{"error":"incomplete upload"}`. Move the temp file into the destination directory using the same collision rule as multipart upload. Delete the upload row. `200` stored-file object. Unknown id: `404`.

## Trash

Deleting a file or folder moves it to `{share}/.hearth-trash/{id}` and records it. Items are permanently removed 30 days after deletion by a background task that runs at startup and every 6 hours; it skips items on offline or read-only shares, or when the share's trash folder is not there (an unmounted disk), and drops rows whose stored file is gone. If the server runs behind a proxy without `POCKET_NAS_TRUST_PROXY=1` it logs a warning once, because every client then shares the proxy's address for lockout purposes. All trash routes require a session.

### `GET /api/v1/trash`

`200`

```json
{
  "retention_days": 30,
  "items": [
    {
      "id": "0123456789abcdef",
      "share_id": 1,
      "share_name": "Media",
      "name": "a.txt",
      "original_path": "docs/a.txt",
      "is_dir": false,
      "size": 5,
      "deleted_at": "2026-05-01T12:00:00Z",
      "expires_at": "2026-05-31T12:00:00Z"
    }
  ]
}
```

Newest first. `size` is the byte total (recursive for folders). Items of shares that no longer exist are omitted.

### `POST /api/v1/trash/{id}/restore`

`200` `{ "path": "docs/a.txt" }`. Restores to the original path, recreating missing folders. If the name is taken the keep-both rule applies (`a (2).txt`) and `path` is the final path. Unknown id: `404`. Read-only share: `403`. Offline share, or its trash folder missing: `503` (the row is kept). A parent that is now a file: `409`. Restores run one at a time so two restores of the same name never overwrite each other.

### `DELETE /api/v1/trash/{id}`

`204` permanently removes the item. Unknown id `404`; read-only `403`; offline or trash folder missing `503`.

### `DELETE /api/v1/trash`

`200` `{ "deleted": 3 }` permanently removes every item it can. Items on read-only or offline shares are left alone and not counted.

## File versions

Before a file is replaced, a client (or an agent, for `write_text_file`) can keep a copy. Snapshots are stored under `{data_dir}/versions/`, never in a share. At most 20 are kept per file (the oldest are removed first). All three routes need a session.

### `GET /api/v1/versions?share_id=&path=`

Both parameters are required. `200`:

```json
{
  "versions": [
    { "id": "0123456789abcdef0123", "share_id": 1, "path": "notes.txt", "size": 12, "note": "before edit", "created_at": "2026-12-26T10:00:00Z" }
  ]
}
```

Newest first. A path with no snapshots, or a share that does not exist, gives an empty list. A path that escapes the share is `400`.

### `POST /api/v1/versions`

```json
{ "share_id": 1, "path": "notes.txt", "note": "before edit" }
```

Copies the current file into a new snapshot. `note` is optional (trimmed). `200` with the new version object (same fields as the list). Unknown share `404`, offline share `503`, a missing file `404`, a directory `400`. It works on a read-only share, since nothing in the share changes. Logged as `snapshot` in the activity log.

### `POST /api/v1/versions/{id}/restore`

Copies the snapshot back over the file at its original path (creating missing parent folders). The current content is **not** kept first: take a snapshot before restoring if it matters. `200` `{ "ok": true, "path": "notes.txt" }`. Unknown version `404` `version not found` (or `version file missing` when the stored copy is gone), unknown share `404`, read-only share `403`, offline share `503`. Logged as `version_restore`.

## Favorites and tags

Stars and colour tags for files and folders. They are shared by every account (there are no per-user favorites) and are kept in the database, keyed by share and relative path. Neither checks that the path exists, so a favorite or tag can outlive the file; `size`, `is_dir` and `modified_at` come from the file index and are `0`, `false` and `""` when the index does not know the path. All routes need a session. Paths follow the [path jail](#path-jail) rules (`400` for an escape, and `path is required` for an empty path).

### `GET /api/v1/favorites`

`200`:

```json
{
  "items": [
    {
      "share_id": 1, "share_name": "Media", "path": "docs/report.pdf", "name": "report.pdf",
      "is_dir": false, "size": 2048, "modified_at": "2026-12-01T10:00:00Z", "created_at": "2026-12-20T08:00:00Z"
    }
  ]
}
```

Newest favorite first. Favorites of shares that no longer exist are left out.

### `POST /api/v1/favorites`

```json
{ "share_id": 1, "path": "docs/report.pdf" }
```

`200` `{ "ok": true, "share_id": 1, "path": "docs/report.pdf" }`. Adding the same path again is not an error. Unknown share: `404` `share not found`.

### `DELETE /api/v1/favorites?share_id=&path=`

`200` `{ "ok": true }`, also when it was not a favorite.

### `GET /api/v1/tags`

`200` `{ "tags": [ { "id": 1, "name": "Taxes", "color": "emerald", "count": 3 } ] }`, sorted by name (case-insensitive). `count` is the number of tagged items.

Colours are `cobalt` (the default), `sky`, `violet`, `emerald`, `rose`, `amber` and `slate`.

### `POST /api/v1/tags`

```json
{ "name": "Taxes", "color": "emerald" }
```

`name` is trimmed, 1 to 40 characters (`400` `tag name is required` or `tag name is too long`). `color` is optional (`400` `unsupported tag color` for anything not listed above). `201` `{ "id": 1, "name": "Taxes", "color": "emerald", "count": 0 }`. A name that exists already, ignoring case: `409` `{"error":"a tag with that name already exists"}`.

### `PATCH /api/v1/tags/{id}`

Any of `name` and `color`; omitted fields stay. `200` with the tag object. Unknown id `404` `tag not found`, taken name `409`.

### `DELETE /api/v1/tags/{id}`

Deletes the tag and removes it from every item. `200` `{ "ok": true }`. Unknown id: `404`.

### `GET /api/v1/tags/{id}/items`

`200`:

```json
{
  "tag": { "id": 1, "name": "Taxes", "color": "emerald", "count": 1 },
  "items": [
    { "share_id": 1, "share_name": "Media", "path": "2026/w2.pdf", "name": "w2.pdf", "is_dir": false, "size": 2048, "modified_at": "2026-12-01T10:00:00Z", "created_at": "2026-12-20T08:00:00Z" }
  ]
}
```

Newest first. Unknown tag: `404`.

### `POST /api/v1/tags/{id}/items`

```json
{ "share_id": 1, "path": "2026/w2.pdf" }
```

Tags the item. `200` `{ "ok": true }`; tagging twice is fine. Unknown tag or share: `404`.

### `DELETE /api/v1/tags/{id}/items?share_id=&path=`

Removes the tag from the item. `200` `{ "ok": true }`, also when it was not tagged.

### `GET /api/v1/organize/folder?share_id=&directory=`

What a file list needs to draw stars and tag chips for one folder in one call. `directory` is optional (`""` is the share root). Only direct children of that folder are returned. `200`:

```json
{
  "favorites": ["docs/report.pdf"],
  "item_tags": { "docs/report.pdf": [ { "id": 1, "name": "Taxes", "color": "emerald" } ] }
}
```

`favorites` is a list of relative paths. `item_tags` maps a relative path to its tags, sorted by tag name.

## Albums, playlists and text preview

Simple collections of files, shared by every account. Albums are meant for pictures and playlists for music, but neither checks the file type or that the path exists. All routes need a session. `share_id` must be an existing share (`404` `share not found`) and `path` a relative path inside it (`400` for an escape or an empty path).

### `GET /api/v1/albums`

`200`:

```json
{ "albums": [ { "id": 1, "name": "Holiday", "description": "", "created_at": "2026-12-01T10:00:00Z", "count": 12 } ] }
```

Sorted by name (case-insensitive).

### `POST /api/v1/albums`

```json
{ "name": "Holiday", "description": "Lisbon" }
```

`name` is trimmed, 1 to 80 characters (`400` `album name is required`); `description` is optional. Names do not have to be unique. `200` with the album object, `count` `0` (this route answers `200`, not `201`).

### `DELETE /api/v1/albums/{id}`

Deletes the album and its item list, never the files. `200` `{ "ok": true }`. Unknown id: `404` `album not found`.

### `GET /api/v1/albums/{id}/items`

`200`:

```json
{ "items": [ { "share_id": 1, "share_name": "Media", "path": "Photos/a.jpg", "name": "a.jpg", "added_at": "2026-12-02T09:00:00Z" } ] }
```

Most recently added first. An unknown album gives an empty list.

### `POST /api/v1/albums/{id}/items`

```json
{ "share_id": 1, "path": "Photos/a.jpg" }
```

`200` `{ "ok": true }`. Adding the same file twice is not an error and does not duplicate it. The album id is not checked.

### `GET /api/v1/playlists`

`200` `{ "playlists": [ { "id": 1, "name": "Road trip", "created_at": "2026-12-01T10:00:00Z", "count": 4 } ] }`, sorted by name.

### `POST /api/v1/playlists`

```json
{ "name": "Road trip" }
```

Same rules as albums (1 to 80 characters, `400` `playlist name is required`). `200` with the playlist object.

### `DELETE /api/v1/playlists/{id}`

Deletes the playlist and its item list, never the files. `200` `{ "ok": true }`. Unknown id: `404` `playlist not found`.

### `GET /api/v1/playlists/{id}/items`

`200`:

```json
{ "items": [ { "id": 7, "share_id": 1, "share_name": "Media", "path": "Music/a.mp3", "name": "a.mp3", "position": 1 } ] }
```

In play order (`position`, then `id`). `id` identifies the entry in this playlist.

### `POST /api/v1/playlists/{id}/items`

```json
{ "share_id": 1, "path": "Music/a.mp3" }
```

Appends the file at the end (`position` is the highest one plus one). The same file may be added more than once. `200` `{ "ok": true }`. The playlist id is not checked.

### `GET /api/v1/preview/text?share_id=&path=`

Reads the start of a text file so a client can show it without downloading it. Needs a session; `share_id` and `path` are required. Uses the same share, path-jail and reserved-name rules as `download` (`404` for an unknown share or missing file, `503` for an offline share, `400` for a directory or an escaping path).

`200`:

```json
{ "name": "notes.md", "path": "docs/notes.md", "size": 1200, "truncated": false, "content": "# Notes\n..." }
```

At most the first 256 KiB are returned (`truncated` is `true` when the file is larger, and `size` is the full size in bytes). A file whose first 256 KiB contains a NUL byte is refused with `400` `binary file cannot be previewed as text`. Bytes that are not valid UTF-8 are replaced with U+FFFD. Clients must show `content` as text, never as HTML.

## Search and index

The server keeps an index of every file and folder in every online share (never `.hearth-trash`, never symbolic links) so they can be searched by name and, for text files, by contents. The index rescans every 10 minutes and shortly after any change made through this API, so files changed directly on the disk appear within minutes. Text is indexed only for `.txt .md .csv .json .log .rs .js .ts .py .html .css .xml .yaml .yml .toml .ini .sh` files up to 1 MiB (the first 256 KiB, and only when valid UTF-8). An offline share keeps its last known entries.

### `GET /api/v1/search`

Query parameters, all optional:

| name | meaning |
|---|---|
| `q` | Words to find. Each word is a prefix match on a name or on indexed text, and all must match. Only letters and digits count; quotes, operators and punctuation are ignored. Empty or unusable: list files instead (below). |
| `type` | `all` (default), `folder`, `image`, `video`, `audio`, `doc`, `sheet`, `archive`, `code` or `other`. Anything else: `400`. |
| `share_id` | Only this share. |
| `after` | `YYYY-MM-DD`: modified at or after the start of that day (UTC). |
| `before` | `YYYY-MM-DD`: modified before the start of that day (UTC). |
| `sort` | `modified` (default: relevance when there are words, else newest first), `oldest` (oldest first) or `size` (largest first). Anything else: `400`. |
| `min_size` | Only files of at least this many bytes. Not a non-negative whole number: `400`. |
| `limit` | 1 to 200, default 50. |
| `offset` | Default 0. |

An invalid date is `400`. With words, results are ranked by relevance (a name match outranks a text match), then newest first, and folders are included. Without words, results are files only (folders only for `type=folder`), newest first: this is the "Recent" list.

`200`:

```json
{
  "results": [
    {
      "share_id": 1,
      "share_name": "Media",
      "path": "Notes/ideas.md",
      "name": "ideas.md",
      "is_dir": false,
      "size": 40,
      "modified_at": "2026-12-16T10:00:00Z",
      "kind": "doc",
      "snippet": "the \u0002quarterly\u0003 budget review"
    }
  ],
  "has_more": false
}
```

`snippet` is `null` unless indexed text matched. Matches are wrapped in U+0002 before and U+0003 after; clients split on them and must not render the text as HTML.

### `GET /api/v1/index/status`

`200` `{"files": 1234, "scanned_at": "2026-12-16T10:00:00Z", "scanning": false}`. `scanned_at` is `null` until the first scan after the server starts.

### `POST /api/v1/index/rescan`

Scans every online share now and waits for it to finish. `200` with the same body as the status. Useful after changing files directly on the disk.

## Housekeeping

All housekeeping answers come from the file index, so they are as fresh as the index (see Search and index). Nothing here changes any file; cleanup is a separate call.

### `GET /api/v1/housekeeping/summary`

`200`:

```json
{
  "files": 8,
  "bytes": 5441,
  "by_kind": [{ "kind": "video", "files": 1, "bytes": 5000 }],
  "shares": [
    {
      "share_id": 1,
      "share_name": "Media",
      "files": 8,
      "bytes": 5441,
      "folders": [{ "name": "Photos", "files": 1, "bytes": 300 }]
    }
  ]
}
```

Counts cover files only (not folders). `by_kind` is sorted by bytes, largest first. `folders` lists up to 8 top-level folders of the share that contain files, largest first, with files counted at any depth.

### `GET /api/v1/housekeeping/junk`

`200` `{"groups": [...]}`. Groups with nothing in them are left out; the order is fixed.

| `id` | what it holds |
|---|---|
| `os-junk` | `.DS_Store`, `Thumbs.db`, `desktop.ini`, `._*` files and `__MACOSX` folders |
| `temp` | `~$*` lock files and `*.tmp`, `*.temp`, `*.part`, `*.partial`, `*.crdownload` |
| `empty-files` | zero-byte files not already in a group above |
| `empty-folders` | folders with nothing inside (according to the index) |

Each group: `{"id", "label", "description", "items": [{"share_id", "share_name", "path", "name", "is_dir", "size"}], "total_bytes", "truncated"}`. `items` holds at most 500 entries (by share, then path); `total_bytes` and `truncated` cover the whole group.

### `GET /api/v1/housekeeping/space`

The Space map: one folder at a time, with what is inside it and how big each part is. Query parameters:

| name | meaning |
|---|---|
| `share_id` | Required. A missing or non-numeric value is `400`; an unknown share is `404`. |
| `path` | Folder inside the share, no leading slash. Empty or left out is the share root. `.` and empty segments are ignored; `..`, absolute paths, drive letters, NUL bytes and anything else that would leave the share are `400` `path escapes share`. The reserved trash folder is `400`. A folder the index does not know is `404`; a file is `400` `not a folder`. |

Login is checked first. The answer comes from the file index, so it is as fresh as the index, and it works on read-only and offline shares (an offline share answers with its last known entries). `200`:

```json
{
  "share_id": 1,
  "share_name": "Media",
  "path": "Photos/2019",
  "parent": "Photos",
  "total_bytes": 5100,
  "total_files": 23,
  "items": [
    {
      "name": "Trip",
      "path": "Photos/2019/Trip",
      "is_dir": true,
      "size": 5000,
      "files": 20,
      "category": "image",
      "modified_at": "2026-12-16T10:00:00Z"
    },
    {
      "name": "c.jpg",
      "path": "Photos/2019/c.jpg",
      "is_dir": false,
      "size": 100,
      "files": 1,
      "category": "image",
      "modified_at": "2026-12-01T10:00:00Z"
    }
  ],
  "truncated": false,
  "other": { "items": 0, "bytes": 0, "files": 0 },
  "read_only": false,
  "online": true,
  "indexed": true,
  "scanned_at": "2026-12-16T10:00:00Z"
}
```

- `parent` is `null` at the share root, `""` for a top-level folder (its parent is the root), otherwise the parent folder's path. Use `path` of an item to ask for that folder.
- `total_bytes` and `total_files` cover everything below `path` (files only, at any depth), not only the items listed.
- `items` are the immediate children, largest first (ties by name). For a folder, `size` is the sum of every file below it and `files` is that file count; for a file, `files` is `1`. At most 200 items are returned: the rest are folded into `other` (`items` how many children, `bytes` and `files` what they hold) and `truncated` is `true`.
- `category` is one of `image`, `video`, `audio`, `doc`, `sheet`, `archive`, `code` or `other`, the same classes as `by_kind` in the summary. A file's category comes from its extension; a folder's is the category holding the most bytes below it (`other` when it holds nothing).
- `modified_at` is the index's time for the file or folder itself.
- `indexed` is `false` while the share has never been scanned (a new share, or right after the server starts with an empty index; a share with no entries yet but files on disk counts as not scanned): then `items` is empty and a client should say the files are still being looked through, not that the folder is empty. An empty folder in a scanned share is `indexed: true` with `items: []`. `POST /index/rescan` refreshes the index.
- `read_only` and `online` mirror the share, so a client can turn off cleanup before the user ticks anything.

To clean up what the map shows, send the chosen items to `POST /housekeeping/clean` (below) with `"allow_non_empty": true` on folders. Select either a folder or things inside it, not both: items are handled independently and a file inside an already-trashed folder is reported as `not found`.

### `POST /api/v1/housekeeping/duplicates/scan`

Starts looking for duplicate files and returns `202` `{"scanning": true}` at once. If a scan is already running, nothing new starts and the same answer is returned. The scan first refreshes the file index, then reads files in the background without blocking the server.

Only files of at least 1,024 bytes that share their size with another file (in any share) are looked at. Each is hashed in two stages: SHA-256 of the size and the first 64 KiB, then, only where those match, SHA-256 of the whole file. Hashes are cached and reused while a file's size and modified time are unchanged, so later scans are fast. The trash folder is never included.

### `GET /api/v1/housekeeping/duplicates`

`200`:

```json
{
  "scanning": false,
  "done": 6,
  "total": 6,
  "scanned_at": "2026-12-16T10:00:00Z",
  "wasted_bytes": 8192,
  "groups": [
    {
      "size": 4096,
      "wasted": 8192,
      "files": [
        { "share_id": 1, "share_name": "Media", "path": "b/new.bin", "name": "new.bin", "modified_at": "2026-12-01T10:00:00Z" }
      ]
    }
  ]
}
```

A group is two or more files with identical content, verified by the whole-file hash and still matching the index (a file that was edited drops out as soon as the index notices the change, within minutes or at once after "Rescan now"). The same physical file is counted once even when two overlapping shares both list it, and hard links to one file are not duplicates of each other. `files` is newest first. `wasted` is `size × (files − 1)`. Groups are sorted by `wasted`, largest first, at most 200; `wasted_bytes` totals all groups, not only those returned. `scanned_at` is `null` until the first scan after the server starts. While `scanning` is true, `done` and `total` show progress.

### `POST /api/v1/housekeeping/clean`

Moves the chosen files and folders to the trash (the same 30-day recycle bin as an ordinary delete, so they can be restored). Nothing is deleted permanently.

```json
{ "items": [{ "share_id": 1, "path": "Docs/~$c.docx" }, { "share_id": 1, "path": "EmptyDir" }] }
```

`items` must hold 1 to 500 entries, otherwise `400`. Each item goes through the same checks as `DELETE /shares/{id}/files`: the share must be online and writable, the path must stay inside the share, the share root and the reserved trash folder name are refused. Items are handled independently, so one failure never stops the rest. `200`:

```json
{ "trashed": 1, "failed": [{ "share_id": 1, "path": "EmptyDir", "error": "folder is not empty" }] }
```

`error` is the same short message the single-item calls use (for example `share is read-only`, `not found`, `path escapes share`). A folder is trashed only if it is still empty on disk, because the index can be minutes old; set `"allow_non_empty": true` on an item to trash a folder together with its contents. Asking for the same path twice trashes it once and reports the second as not found.

## Photo backup

Files land on the backup share at:

```text
{folder}/{device}/{year}/{month}/{filename}
```

- `folder` is the configured backup folder.
- `device` is `device_name` reduced to one safe path segment (strip `\ / : * ? " < > |` and any `.` or `..` segment; if nothing remains, use `device`).
- `year` and `month` come from `taken_at` in UTC (`2026`, `05`).
- `filename` is one safe segment. Apply the collision rule when that name already exists.
- Record `(device_id, asset_id)` in `backup_assets`. The next check skips it even if a person later deletes the file from disk.

### `POST /api/v1/backup/check`

```json
{
  "device_id": "phone-1",
  "device_name": "Pixel",
  "items": [
    {
      "asset_id": "A1",
      "filename": "IMG.jpg",
      "size": 10,
      "taken_at": "2026-05-01T12:00:00Z"
    }
  ]
}
```

`200` `{ "missing": ["A1"] }`. `missing` lists `asset_id` values that have no `backup_assets` row for that `device_id`, in request order. This route only reads SQLite. It does not require the backup disk to be online.

### `POST /api/v1/backup/upload`

`multipart/form-data` text fields `asset_id`, `device_id`, `device_name`, `filename`, `taken_at`, and file field `file`.

`taken_at` must parse as RFC3339. When `(device_id, asset_id)` already exists: `200`

```json
{ "stored": false, "skipped": true, "path": "Camera/Pixel/2026/05/IMG.jpg" }
```

Do not write a second copy.

When it is new: `201`

```json
{ "stored": true, "skipped": false, "path": "Camera/Pixel/2026/05/IMG.jpg" }
```

`path` is the relative path stored in `backup_assets`. Backup not configured: `409` `{"error":"backup is not configured"}`.

### `GET /api/v1/backup/library`

`200`

```json
{
  "items": [
    {
      "asset_id": "A1",
      "device_id": "phone-1",
      "device_name": "Pixel",
      "filename": "IMG.jpg",
      "size": 10,
      "taken_at": "2026-05-01T12:00:00Z",
      "relative_path": "Camera/Pixel/2026/05/IMG.jpg"
    }
  ]
}
```

Newest `taken_at` first.

## Image thumbnails

### `GET /api/v1/shares/{id}/thumb?path=&size=`

A small picture of an image file, for grids and lists. The web UI and the app use it instead of downloading the original. The lightbox and preview still load the original through `download`.

Login, share, path-jail, reserved-name and directory/missing rules are the same as `download` (`401`, `404` for an unknown share or missing file, `503` for an offline share, `400` for `path is required`, `not a file`, `path escapes share` and the reserved trash name). A symlink that leaves the share is rejected like any other escape. The route never serves a file by its cache path.

Query:

- `path` (required): the image inside the share.
- `size` (optional, default `256`): one of `128`, `256` or `512`. Any other value is `400` `{"error":"size must be 128, 256 or 512"}`.
- `v` (optional): ignored by the server. Clients may pass the file's modified time so a replaced file does not reuse a cached URL.

Supported sources are JPEG, PNG, GIF (first frame), WebP and BMP, by file extension `.jpg`, `.jpeg`, `.png`, `.gif`, `.webp` and `.bmp`. EXIF orientation is applied. The result is a square, centre-cropped to the middle of the picture and never enlarged, so it can be smaller than `size` for a small source.

`200` returns the thumbnail: `Content-Type: image/jpeg`, or `image/webp` (lossless) when the picture has transparency, with `Content-Length`, `X-Content-Type-Options: nosniff`, `Cache-Control: private, max-age=3600`, an `ETag` and a `Last-Modified`. The `ETag` and `Last-Modified` come from the source file's modified time and size (plus the path and `size` for the `ETag`), so they change when the file changes. A request with a matching `If-None-Match`, or an `If-Modified-Since` at or after the file's modified time, answers `304` with no body and the same validators. Conditional requests still need a login and a valid path.

Errors never use `500` for a file that cannot be thumbnailed. Clients show the file-type icon for any of these:

- `415` `{"error":"unsupported image type"}` for formats it does not decode (HEIC, RAW, SVG, TIFF and others), files whose content is not a supported image, and extensions it does not handle.
- `422` `{"error":"could not decode image"}` for a damaged file.
- `413` `{"error":"image too large"}` for a source file over 64 MiB, a picture wider or taller than 20,000 pixels, or one that would need more than 384 MiB to decode.

Generated thumbnails are cached under `{data_dir}/thumbs/{share id}/{key}.jpg` or `.webp`, where `key` is a SHA-256 of the share, relative path, source modified time, source size and `size`. The cache is capped at 512 MiB; least-recently-used thumbnails are evicted, and stale partial files are removed. Removing a share (`DELETE /api/v1/shares/{id}`) deletes its cached thumbnails. Decoding runs off the request threads, at most two pictures at a time.

## Capabilities and video conversion

### `GET /api/v1/system/capabilities`

Requires a session (`401` otherwise). `200`:

```json
{ "video_transcoding": true }
```

`video_transcoding` is `false` when `ffmpeg` is not available. Clients keep MKV, AVI and other non-direct formats download-only while it is `false`; requesting conversion directly answers `503` rather than an internal error.

### `GET /api/v1/shares/{id}/stream?path=`

`path` is required and must be a file inside the share. Login, share, path-jail, reserved-name and directory/missing rules are the same as `download`. `200` streams a browser-safe, seekable MP4 (`Content-Type: video/mp4`, `Content-Disposition: inline`) for a video in any supported input container. H.264 video and AAC audio are remuxed without re-encoding; other video codecs (such as HEVC and AVI codecs) are transcoded to H.264, other audio to AAC, and the output is written with its index at the front for seeking. The result is cached under `{data_dir}/transcode/` keyed by the source path, size and modified time, and reused on later requests. At most two conversions run at once; simultaneous requests for the same file share one conversion.

Range handling is the same as `download`, applied to the converted MP4: `Accept-Ranges: bytes`, `206` for a valid single range, `416` for an unsatisfiable range, and whole-file `200` when a range is ignored or `If-Range` is present.

Errors:

- `503` `{"error":"video conversion is not available"}` when `ffmpeg` is missing.
- `422` `{"error":"could not convert video"}` when the source cannot be converted; no partial or cached output is left behind.

## Video conversion jobs

`GET /shares/{id}/stream` (see [Capabilities and video conversion](#capabilities-and-video-conversion)) still converts a video the first time it is asked for, and holds the request open until the MP4 is ready. These routes let a client start that conversion without waiting, show how far it has got, and cancel it. They are what the web UI and the app use. A client that ignores them keeps working exactly as before.

All three routes need a session and use the same share, path-jail, reserved-name and directory/missing rules as `stream` (`401`, `400`, `404`). `path` is required.

### Job status

Every route below answers with the same object:

```json
{ "state": "converting", "percent": 42, "eta_seconds": 70, "error": null }
```

| Field | Meaning |
|---|---|
| `state` | `idle`: nothing is running and the file is not converted. `queued`: waiting for a free conversion slot. `converting`: ffmpeg is running. `ready`: the converted MP4 exists and `stream` serves it at once. `failed`: the last attempt failed. `unsupported`: this file can never be converted here. |
| `percent` | Whole number from `0` to `100`, or `null` when it is not known (`idle`, `failed`, `unsupported`, or a video whose length ffmpeg cannot read, which clients show as an indeterminate bar). It stays at `99` or below until the file is in place, and is `100` only with `ready`. It never goes down during one job. |
| `eta_seconds` | Estimated seconds left, or `null` while there is no estimate. `0` when `ready`. |
| `error` | A short message for `failed` (`"could not convert video"`, `"video conversion took too long"`, `"video conversion stopped making progress"`) and `unsupported` (`"video conversion is not available"` when `ffmpeg` is missing, `"not a video file"` for a file whose name does not end in a known video extension). Otherwise `null`. |

### `GET /api/v1/shares/{id}/convert-status?path=`

`200` with the status. Never starts anything. Asking also tells the server that somebody still cares about a running conversion (see "Who keeps a job alive").

A failed job is reported for 10 minutes, then forgotten (`idle`).

### `POST /api/v1/shares/{id}/convert?path=`

Starts converting in the background, or joins the conversion already running for the same file (one ffmpeg process per source file, however many clients ask). Answers at once:

- `202` with the status (`queued` or `converting`).
- `200` when there is nothing to wait for: `ready` (already converted) or `unsupported`.
- `429` `{"error":"too many conversions waiting"}` when 32 conversions are already queued.

A previously failed job is started again. A file whose size or modified time changed is a new job.

### `DELETE /api/v1/shares/{id}/convert?path=`

Stops the conversion, kills its ffmpeg process and removes the partial output. `200` with the status afterwards, normally `idle`. It is safe to call when nothing is running, and it never removes a finished conversion (the status is then `ready`). It also clears a remembered failure.

If an open `stream` request is still waiting for this file, the conversion carries on and the status is returned unchanged (`converting`), because cancelling would break that request. If the server is shutting down, a `stream` request that was waiting on the job answers `409` `{"error":"video conversion was cancelled"}`.

### Rules

- **Never a half-written file.** ffmpeg writes to `{data_dir}/transcode/{hash}.{job}.part`. Only when it exits successfully is the file renamed to `{hash}.mp4`. `stream` and `ready` only ever look at `.mp4`. Leftover `.part` files are removed when the server first starts a conversion.
- **Slots.** At most two ffmpeg processes run at once (including the quick codec probe); other jobs are `queued` and start in turn.
- **Progress.** The server runs ffmpeg with `-progress pipe:1 -nostats` and reads the length of the video from ffmpeg's own banner, so no `ffprobe` is needed.
- **Who keeps a job alive.** A job is cancelled when no `stream` request is waiting on it and nobody has called `POST convert` or `GET convert-status` for 120 seconds, so closing a player (or a crashed client) does not leave ffmpeg running. A client that polls every second or two is safe. It is also cancelled by `DELETE`, and when the server shuts down.
- **Limits.** A conversion that runs longer than 6 hours, or prints no progress for 10 minutes, is killed and reported as `failed`.
- **Same safety as `stream`.** ffmpeg only reads the one local file, through the container demuxers listed under `stream`; the file name is never part of an option; converted files stay in the data folder, never in a share, and the cache cap and least-recently-used eviction are unchanged.

A client that wants to play a video that needs conversion calls `POST convert`, polls `GET convert-status` about once a second, and loads `GET stream` when the state is `ready`. On `failed` or `unsupported` it offers the original file through `download`.

## Share links and activity

### `GET /api/v1/share-links`

Any signed-in user sees every link. `200`:

```json
{
  "links": [
    {
      "token": "0123456789abcdef0123456789abcdef",
      "share_id": 1, "share_name": "Media", "path": "Photos/a.jpg",
      "mode": "download", "has_password": true,
      "expires_at": "2026-12-27T10:00:00Z", "downloads": 2, "created_at": "2026-12-26T10:00:00Z"
    }
  ]
}
```

Newest first. `expires_at` is `null` for a link that does not expire. The password hash is never returned. Links of shares that no longer exist are left out.

### `POST /api/v1/share-links`

Any signed-in user. Creates a link that anyone who has it can use without an account, until it expires or is deleted. Treat the token like a password.

```json
{ "share_id": 1, "path": "Photos/a.jpg", "mode": "download", "password": "optional", "expires_in_hours": 24 }
```

- `mode`: `download` (default) shares one existing file; `upload` lets visitors drop files into one existing folder (`path` `""` is the share root). Anything else: `400` `mode must be download or upload`.
- `password`: optional. Trimmed; empty means none. Stored as an argon2 hash.
- `expires_in_hours`: optional. Zero, negative or missing means no expiry; values above 8760 (one year) are capped.
- An `upload` link needs a writable share (`403` `share is read-only`). Unknown share `404`, offline share `503`, a missing file or folder `404`, the wrong kind of path `400`.

`201` with the same object as the list, `downloads` `0`. The token is 16 random bytes, hex-encoded (32 characters). Logged as `share_link` in the activity log.

### `DELETE /api/v1/share-links/{token}`

Any signed-in user. `200` `{ "ok": true }`. Unknown token: `404` `share link not found`.

### Public link routes

These three work **without a session** (and without any cookie, so the cross-origin check does not apply). The token in the path is the credential. A password-protected link takes the password in the `X-Link-Password` header or the `password` query parameter (the header wins); the header is preferred because query strings end up in logs.

### `GET /api/v1/public/links/{token}`

What a visitor page needs to show before asking for a password. Does not check the password and does not count as a download. `200`:

```json
{ "name": "a.jpg", "share_name": "Media", "mode": "download", "has_password": false, "expired": false, "expires_at": null }
```

`name` is the last segment of the shared path (empty for a link to a share root). An expired link still answers `200` with `expired: true`. Unknown token: `404` `{"error":"link not found"}`.

### `GET /api/v1/public/links/{token}/download`

Streams the shared file (`Content-Disposition: attachment`, `Content-Length`, a content type guessed from the extension) and adds one to `downloads`. Errors:

| Status | Meaning |
|---|---|
| `404` | Unknown token (`link not found`), or the file or share is gone |
| `403` | The link expired (`link has expired`), or it is an upload link (`this link is for uploads only`) |
| `401` | The link has a password and none, or a wrong one, was sent |
| `429` | Too many wrong passwords. Shares the sign-in limiter: 5 wrong guesses lock that link for 15 minutes, 20 from one address lock that address. `Retry-After` and `retry_after_seconds` are set |
| `503` | The share is offline |

### `POST /api/v1/public/links/{token}/upload`

`multipart/form-data` with one or more file fields. For an upload link only. Each file lands in the link's folder with the usual keep-both rule (`name (2).ext`); the file name is reduced to a single safe segment. Limits: 50 files and 256 MiB for the whole request (`400` `too many files in one upload` or `upload exceeds 256 MB link limit`; a file that was being written when the limit hit is removed). `200` `{ "uploaded": ["a.jpg", "a (2).jpg"] }` with the stored names. Same `404`, `403`, `401`, `429` and `503` rules as `download`; a download link answers `403` `this link is read-only`, and a read-only share `403` `share is read-only`.

### `GET /api/v1/activity`

Any signed-in user. The 100 newest entries of the activity log, newest first:

```json
{
  "events": [
    { "id": 42, "actor": "ada", "action": "share_link", "target": "Media/Photos/a.jpg", "detail": "download", "created_at": "2026-12-26T10:00:00Z" }
  ]
}
```

`actor` is a username, or `mcp:<token name>` for an agent. `target` is usually `<share name>/<path>`. The actions the server records today are `trash` (bulk delete), `move`, `copy`, `snapshot`, `version_restore`, `share_link`, `user_create`, `ai_batch`, `db_backup_download`, `tunnel_start`, `tunnel_stop`, `agent_access_on`, `agent_access_off`, `agent_token_create` and `agent_token_revoke`, plus `mkdir`, `write`, `move` and `trash` from agent tools. New actions may appear, so clients show unknown ones as text.

## Assistant

Opt-in AI assistant that answers questions about indexed files and can apply a short list of safe changes (create folder, rename, move to trash). It does nothing until an admin chooses a provider and switches on at least one share. Only the names, paths, sizes and kinds of up to 12 matching files from the enabled shares, plus the person's question, are sent to the provider, never file contents. The saved API key never leaves the server: `GET` only reports `has_api_key`.

### `GET /api/v1/ai/settings`

Any signed-in user. `200`:

```json
{
  "provider": "openai",
  "model": "gpt-4o-mini",
  "base_url": "",
  "has_api_key": false,
  "allowed_share_ids": [1],
  "providers": [
    { "id": "openai", "label": "OpenAI", "default_model": "gpt-4o-mini" },
    { "id": "anthropic", "label": "Anthropic", "default_model": "claude-3-5-sonnet-latest" },
    { "id": "gemini", "label": "Google Gemini", "default_model": "gemini-2.0-flash" },
    { "id": "compatible", "label": "OpenAI-compatible (Ollama / LM Studio)", "default_model": "llama3.2" }
  ]
}
```

Before anything is saved the provider is `openai`, the model `gpt-4o-mini`, and no share is enabled.

### `PUT /api/v1/ai/settings`

Owner or admin only (`403` `{"error":"admin role required"}` for a member). It saves the whole configuration, so a field that is left out is saved empty (except `api_key`: leaving it out keeps the saved key). `200` `{ "ok": true }`.

Body: `provider` (required: `openai`, `anthropic`, `gemini` or `compatible`, otherwise `400` `unsupported AI provider`), `model`, `base_url`, `api_key`, `allowed_share_ids` (the shares the assistant may search; none means the assistant stays off), `clear_key` (forget the saved key).

- `base_url` is used only by `compatible` and must be `http://` or `https://` without a username or password. Link-local (including cloud metadata `169.254.169.254`), unspecified and multicast addresses are refused with `400`. For the other providers it is ignored and saved empty. The server never follows redirects when it calls a provider.
- The stored key is bound to the provider and base URL it was saved for. When either changes while a key is stored, the request must carry a new `api_key` or `clear_key: true`; otherwise `400` and nothing is saved.
- `model`: up to 100 characters of letters, digits and `. _ : - / @`, no `..`.

### `POST /api/v1/ai/chat`

Any signed-in user.

```json
{ "prompt": "find my tax documents" }
```

`prompt` is trimmed and required (`400` `prompt is required`). The answer is always `200`, also when the provider could not be reached:

```json
{
  "reply": "Found 1 matching items from your local index ...",
  "matches": [
    { "share_id": 1, "share_name": "Media", "path": "2026/w2.pdf", "name": "w2.pdf", "size": 2048, "kind": "doc", "is_dir": false }
  ],
  "proposals": [],
  "provider": "local-index"
}
```

- `matches` come from the file index: of the 200 most recently modified entries, those in an enabled share whose name or path contains one of the first 5 words (3 letters or more) of the prompt, at most 12. A prompt with no usable word matches the newest entries.
- No share enabled: `reply` says so, `matches` is empty and `provider` is the saved provider.
- No API key saved (and the provider is not `compatible`): no outside request is made; `reply` lists the matches and `provider` is `"local-index"`.
- Otherwise the provider is called (30 seconds, no redirects). On success `reply` is its text and `provider` its id; on failure `reply` says `Could not reach <provider>` with a short reason and `provider` is `"local-index"`.
- `proposals` is reserved for suggested changes and is always `[]` today. A client that wants changes applied calls `apply` itself.

### `POST /api/v1/ai/batches/apply`

Any signed-in user. Runs a list of changes in order and records them so they can be undone.

```json
{
  "summary": "Sort invoices",
  "ops": [
    { "op": "mkdir", "share_id": 1, "path": "Invoices" },
    { "op": "rename", "share_id": 1, "path": "inv1.pdf", "to": "Invoices/inv1.pdf", "reason": "invoice" },
    { "op": "trash", "share_id": 1, "path": "scratch.tmp" }
  ]
}
```

- `op` is `mkdir` (creates the folder and missing parents), `rename` (needs `to`, may move between folders of the same share) or `trash` (moves to the share's [trash](#trash)). Anything else is `400` `unsupported operation`; a missing `to` is `400` `rename target required`. `reason` is optional and not stored.
- Every operation goes through the [path jail](#path-jail). The share must exist (`404`) and be writable (`403` `share is read-only`). Every `share_id` in the batch must be in the assistant's enabled-shares list (`allowed_share_ids` in [AI settings](#get-apiv1aisettings)); otherwise the whole batch is refused with `403` `share is not enabled for the assistant` before any operation runs. The list is checked when the batch is applied, so a share the admin switched off after the batch was proposed is refused too (an empty list means the assistant may change nothing).
- At most 200 operations and a `summary` of at most 300 characters (`400` otherwise). A `rename` never replaces an existing file: `409` `destination exists`.
- If an operation fails, the earlier `mkdir` and `rename` steps are reversed (best effort), the failing step's error is returned and nothing is recorded. Items already moved to the trash stay there and can be restored from [Trash](#trash).

`200`:

```json
{
  "id": "0123456789abcdef",
  "executed": [
    { "op": "mkdir", "share_id": 1, "path": "Invoices" },
    { "op": "rename", "share_id": 1, "from": "inv1.pdf", "to": "Invoices/inv1.pdf" },
    { "op": "trash", "share_id": 1, "path": "scratch.tmp" }
  ],
  "can_undo": true
}
```

`can_undo` is `false` when nothing in the batch can be reversed (only `trash` operations, or none). Logged as `ai_batch` in the activity log.

### `POST /api/v1/ai/batches/{id}/undo`

Any signed-in user. No body. Moves renamed files back (skipping any whose old name is taken again) and removes the folders the batch created when they are empty. Trashed items are not brought back; restore them from [Trash](#trash). `200` `{ "ok": true }`. Unknown id: `404` `batch not found`. If a share the batch touched is no longer enabled for the assistant, nothing is moved and the answer is `403` `share is not enabled for the assistant`; the batch stays undoable once the share is enabled again. A batch that was already undone stays undone: `409` `batch already undone`.

## System and health

### `GET /healthz`

No session needed, for Docker, systemd and reverse-proxy health checks. Always `200` while the process answers:

```json
{ "status": "ok", "version": "0.1.0", "db": "ok" }
```

`status` is `"degraded"` and `db` is `"error"` when a trivial database query fails.

### `GET /api/v1/system/health`

Any signed-in user. A summary for a dashboard:

```json
{
  "status": "warning",
  "alerts": [
    { "level": "warning", "kind": "disk_space", "title": "Media is 85% full", "detail": "150.0 GB remaining on /Volumes/Media" }
  ],
  "summary": {
    "disks_total": 2, "disks_online": 2, "shares_total": 3, "shares_online": 3,
    "trash_items": 4, "trash_bytes": 1048576, "version_snapshots": 7
  }
}
```

`status` is `critical` when any alert is `critical`, else `warning` when any is `warning`, else `healthy`. Alerts: `disk_space` (`warning` at 80% used and `critical` at 90%), `share_offline` (`critical`, a share whose folder is missing), `disk_offline` (`critical`) and `trash_large` (`info`, the trash holds more than 1 GiB). `title` and `detail` are for people and not stable. The disks counted are the ones from [`GET /api/v1/disks`](#get-apiv1disks), so `disks_online` equals `disks_total`.

### `GET /api/v1/system/info`

Any signed-in user. Runtime facts for support requests. `data_dir` is only returned to an owner or admin; for a `member` the field is left out and everything else is the same:

```json
{
  "version": "0.1.0", "os": "macos", "arch": "aarch64", "data_dir": "/path/to/data", "db_bytes": 262144,
  "shares": 3, "users": 2, "indexed_entries": 1234, "trash_items": 4
}
```

`data_dir` (admins only) is the absolute path of the server's data folder, so it can contain the operating system user name. Do not display it by default or paste it into public bug reports. A client must treat it as optional.

### `GET /api/v1/system/browse?path=`

A folder picker for the host's own file system, so an admin can choose a share path without typing it. Allowed for an owner or admin, and for anyone while [setup](#post-apiv1setup) is still required (`401` signed out later, `403` `admin role required` for a member). It lists folder names only, never files.

- `path` empty (the default): the roots, one per disk from [`GET /api/v1/disks`](#get-apiv1disks): `{ "path": "", "parent": null, "entries": [ { "name": "Media (/Volumes/Media)", "path": "/Volumes/Media", "kind": "external" } ] }`.
- `path` set: `{ "path": "<canonical path>", "parent": "<parent path, or empty at the top>", "entries": [ { "name": "Photos", "path": "/Volumes/Media/Photos" } ] }`, sorted by name (case-insensitive), at most 500. Folders named like the trash folder, starting with `$`, or `System Volume Information` are left out.
- A path that does not exist: `404` `folder not found`; a file: `400` `path is not a folder`; a folder the server may not read: `403` `cannot read folder`.

## Remote access

### `GET /api/v1/system/connect`

Requires a session (`401` otherwise). Lists ways to reach the server: `primary_url`, `port`, `hostname`, `mdns` (`<hostname>.local`), `lan_ip` (or `null`), `shares` (how many), `urls` (a list of `{ label, kind, url }`, where `kind` is `local`, `lan`, `mdns`, `tailscale` or `public`). The server does not serve WebDAV, and the old `webdav` object that suggested an address for it has been removed. Remote access adds:

```json
{
  "tailscale": { "installed": true, "ip": "100.64.0.7", "url": "http://100.64.0.7:8787" },
  "cloudflared": { "installed": false },
  "public_url": "https://nas.example.com",
  "tunnel": { "state": "off", "url": null, "error": null, "cloudflared_installed": false },
  "trust_proxy": true,
  "remote_warnings": [],
  "urls": [ { "label": "Public address", "kind": "public", "url": "https://nas.example.com" } ]
}
```

- `public_url`: from `POCKET_NAS_PUBLIC_URL` when set. Only `http`/`https` URLs with a host are accepted; a trailing `/` is removed. Anything else is ignored (logged once as a warning). When it is not set and the built-in Cloudflare tunnel is on, it is the tunnel's `https://….trycloudflare.com` link; otherwise `null`.
- `tunnel`: the same object as `GET /api/v1/system/tunnel` (see below).
- `trust_proxy`: whether `POCKET_NAS_TRUST_PROXY=1` was set when the server started.
- `cloudflared.installed`: `true` when a `cloudflared` executable is found (`POCKET_NAS_CLOUDFLARED` when set, otherwise on `PATH`).
- `tailscale.installed`: `true` when the `tailscale` binary runs, even if it is signed out or stopped; `ip` and `url` are then `null`.
- `urls` gets `{"label":"Public address","kind":"public","url":public_url}` after the LAN and Tailscale entries when `public_url` is set (labelled `Public link (Cloudflare tunnel)` when it is the tunnel's link).
- `remote_warnings`: strings. Only produced when `POCKET_NAS_PUBLIC_URL` is set (the built-in tunnel needs no setup, so it never warns): `Set POCKET_NAS_TRUST_PROXY=1 so login lockout sees real client addresses` when `trust_proxy` is `false`, and `Bind to 127.0.0.1 so only your tunnel can reach the server` when the bind address (`POCKET_NAS_BIND`) is `0.0.0.0` or `::`.

Run the server behind a tunnel or HTTPS proxy with `POCKET_NAS_BIND=127.0.0.1:8787`, `POCKET_NAS_TRUST_PROXY=1`, and `POCKET_NAS_PUBLIC_URL=https://...`. The proxy must send `X-Forwarded-For` and `X-Forwarded-Proto`, and must overwrite any values the client supplied.

### Cloudflare quick tunnel

The server can run a free [Cloudflare quick tunnel](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/do-more-with-tunnels/trycloudflare/) itself, so an admin can get a public `https://….trycloudflare.com` link with one click. It needs the `cloudflared` program installed (found on `PATH`, or at the path in `POCKET_NAS_CLOUDFLARED`). The tunnel runs `cloudflared tunnel --no-autoupdate --url http://127.0.0.1:<port>`, where `<port>` is the server's port from `POCKET_NAS_BIND` (default `8787`).

All three routes answer with the same object:

```json
{ "state": "on", "url": "https://able-brave-cats.trycloudflare.com", "error": null, "cloudflared_installed": true }
```

- `state`: `"off"`, `"starting"` (waiting for the link), `"on"`, or `"error"`.
- `url`: the public link; set only while `state` is `"on"`.
- `error`: a short message while `state` is `"error"`, otherwise `null`. `"cloudflared is not installed"` when the program is missing; otherwise the last line `cloudflared` printed to stderr (when it exited early) or `"cloudflared did not report a public address in time"` (no link after 30 s).
- `cloudflared_installed`: whether a `cloudflared` executable was found.

`GET /api/v1/system/tunnel`: any signed-in user (`401` otherwise).

`POST /api/v1/system/tunnel/start`: owner or admin (`401` signed out, `403` `{"error":"admin role required"}` for a member). Returns at once with `state` `"starting"` (poll `GET` until it is `"on"` or `"error"`), or `"error"` right away when `cloudflared` is missing. Starting while already `"starting"` or `"on"` changes nothing and returns the current state; starting after an `"error"` tries again.

`POST /api/v1/system/tunnel/stop`: owner or admin. Kills `cloudflared` and returns `state` `"off"`, also when it was off or in `"error"` (the error is cleared).

The state is kept in memory only: after a server restart the tunnel is `"off"`, and `cloudflared` is stopped when the server shuts down (Ctrl-C or SIGTERM). If `cloudflared` exits by itself the state becomes `"error"`. Starting and stopping are recorded in the activity log as `tunnel_start` and `tunnel_stop`.

While the tunnel is on, a request from a loopback TCP peer (`cloudflared` connects from the same machine) is treated as coming through a trusted proxy even without `POCKET_NAS_TRUST_PROXY=1`: its real client address is `CF-Connecting-IP` (else the last `X-Forwarded-For` entry) for login lockout and session addresses, and session cookies are `Secure` when `X-Forwarded-Proto` is `https`. Requests from other addresses keep the normal rules, so sending those headers directly does not help. `POCKET_NAS_TUNNEL_TIMEOUT_MS` replaces the 30 s wait for the link (for tests).

## Database backup and restore (admin)

This backs up Pocket NAS's own database (accounts, shares, tags, activity), not the files on the shares and not the phone photo backup in "Photo backup" above. The user guide is `docs/backup-and-restore.md`.

### `GET /api/v1/system/backup`

Owner or admin only (`401` signed out, `403` `{"error":"admin role required"}` for a member). Streams a consistent snapshot of the database as a SQLite file:

- `200`, `Content-Type: application/vnd.sqlite3`, `Content-Disposition: attachment; filename="pocket-nas-backup-YYYYMMDD-HHMMSS.db"`, `Content-Length`, `Cache-Control: no-store`.
- The snapshot is taken with `VACUUM INTO`, so it is consistent while the server is in use. It is **scrubbed**: the `sessions`, `mcp_tokens`, `uploads`, `file_index`, `file_fts` and `file_hash` tables are empty (sign-in tokens, agent access tokens, unfinished uploads and the search and duplicate caches, which the server rebuilds), `share_links` is empty (a link token is the whole credential for its download), and the stored assistant API key (`ai_api_key_enc`) is blanked. The key that decrypts that value lives in `<data dir>/.hearth-ai-key`, a separate file that is never part of a download.
- It still contains password hashes and the activity log. Treat the file as a secret. Share links and agent tokens have to be created again after a restore from a download.
- One download runs at a time and a new one is accepted at most every 30 seconds. Otherwise `429` with a `Retry-After` header and `retry_after_seconds`.
- The temporary copy is written to `<data dir>/backups/.download-*.tmp` and removed when the response ends, is cancelled or fails. Leftovers from a crash are removed at start-up.
- Each download is recorded in the activity log as `db_backup_download`.

### `GET /api/v1/system/backup/status`

Owner or admin only. `200`:

```json
{
  "automatic_enabled": true,
  "keep": 7,
  "last_automatic_at": "2026-12-26T03:00:12Z",
  "automatic_count": 3,
  "directory": "/path/to/data/backups"
}
```

- `automatic_enabled`: `false` when `POCKET_NAS_BACKUP_KEEP=0`.
- `last_automatic_at`: the newest automatic backup, or `null` when there is none.

### Automatic backups

When enabled (`POCKET_NAS_BACKUP_KEEP` above `0`, default `7`), the server writes `<data dir>/backups/pocket-nas-backup-YYYYMMDDTHHMMSSZ.db` when the newest one is at least 24 hours old (checked 30 seconds after start and then hourly), and once more on a clean shutdown if the newest is older than 24 hours. Only the newest `keep` files named like that are kept; other files in the folder are never touched. These files keep the stored assistant key and the share links (they sit next to the key file) but, like downloads, hold no sessions and no agent tokens. Folder mode `0700`, files `0600` where the platform supports it.

### Restore (command line, server stopped)

`pocket-nas-server --restore-db <file>` replaces `<data dir>/hearth.db` and exits. It:

1. copies the file next to the database and checks the copy: SQLite header, `PRAGMA integrity_check`, `user_version` not newer than this build knows, and the core tables present;
2. takes the data folder's single-server lock (the one a running server holds, see `instance.rs`) and refuses (exit `1`, nothing changed, no browser is opened) while a server runs, and then refuses while any other process has the database open;
3. empties `sessions`, `mcp_tokens` and `uploads` in the copy;
4. moves the current database to `hearth.db.before-restore-<YYYYMMDDTHHMMSSZ>` (with its `-wal` and `-shm` files) and installs the copy.

Exit codes: `0` restored, `1` refused or failed, `2` bad usage. There is no HTTP route for restore.

### Schema version

The database records its schema version in `PRAGMA user_version`. The server applies the numbered migrations it knows about at start-up, each in a transaction. A database with a newer version than the server knows is refused at start-up with an error and is not modified.

### Abandoned uploads

Resumable uploads (`POST /api/v1/uploads`) that see no data for `POCKET_NAS_UPLOAD_TTL_HOURS` (default `24`) are deleted at start-up and then hourly: the row and its partial file. A client that comes back later gets `404` `upload not found` on `PATCH` or `complete` and must start the upload again. An upload that is receiving a chunk is never removed.

## Sample files

Optional, opt-in, and never created on their own. A fresh install has no shares and no files; these routes only run when an admin asks. The files are made from code at the moment of the request: no download, no personal data, a few dozen small files well under 2 MB.

The sample folder is always `{data_dir}/sample-files`, never anywhere else. It is registered as a share named `Sample files` and is writable, so uploads, trash and Tidy up can be tried.

What it holds: a `Welcome to Pocket NAS.md`, `Photos`, `Documents` and `Projects` folders, 12 small SVG pictures, markdown, text and CSV notes, files dated across the past two years (so Recent and the old files list look real), two groups of exact duplicates, and a few junk items for Tidy up to find (`.DS_Store`, `Thumbs.db`, an empty file and an empty folder).

### `GET /api/v1/sample`

Any signed-in user. `200`:

```json
{ "installed": true, "share_id": 3, "can_manage": true }
```

`installed` is true when a share points at the sample folder. `share_id` is `null` when it is not installed. `can_manage` says whether this user may add or remove it (owner or admin role).

### `POST /api/v1/sample`

Admin only (`403` `{"error":"admin role required"}` otherwise). No body.

Creates the sample folder, writes the files that are missing (a file that already exists is never overwritten), registers the `Sample files` share through the same name and path checks as `POST /shares`, and scans the index before answering, so Search, Recent and Tidy up work at once.

- `201` when the share was just added.
- `200` when the share was already there. Nothing on the disk is touched in that case, so files an owner trashed or edited stay as they are.

```json
{
  "share": { "id": 3, "name": "Sample files", "path": "/path/to/data/sample-files", "writable": true, "online": true },
  "created_files": 41,
  "already_installed": false
}
```

`409` `{"error":"sample folder is not a plain folder created by Pocket NAS"}` when `{data_dir}/sample-files` (or a folder inside it) is a symlink or a file.

### `DELETE /api/v1/sample`

Admin only. Takes the `Sample files` share off the list and removes what was generated:

- Only a file whose path, size and SHA-256 are exactly what the server generates is deleted. A file the owner edited or added is kept, and listed in `kept_files` when it was a generated file that changed.
- Generated files the owner already deleted into the share's trash are cleared from it the same way, and their trash rows are forgotten. Anything else in that trash stays.
- Folders are removed only when empty (never recursively). The sample folder itself goes only when nothing of the owner's is left in it.
- Symlinks are never followed. If `{data_dir}/sample-files` is a symlink, or does not resolve to exactly `{data_dir}/sample-files`, nothing is deleted and the answer is `409` (same message as above), and the share is left alone.
- Other shares, and any path outside `{data_dir}/sample-files`, are never touched.

Because these are made-up files that can be regenerated, this is the one removal that does not go through the trash. Files that are not exactly the generated ones never are removed.

`200`:

```json
{ "share_removed": true, "removed_files": 41, "kept_files": ["Documents/Meeting notes.md"], "folder_removed": false }
```

`404` `{"error":"sample files are not installed"}` when there is neither a share nor a folder.

### First-run setup

`POST /api/v1/setup` accepts one more optional field, `"sample_files": true`. It adds the sample folder as one more share (writable) in the same step, so `shares` may then be empty. `backup.share_path` may also be an empty string to use the sample folder as the backup share. Without the field, behaviour is exactly as described above and nothing is created. Once setup has finished, the field is refused with the usual `403`.

## MCP (agent access)

An opt-in endpoint that lets AI agents use the Model Context Protocol to search, read and organise files. It is off until an owner or admin switches it on. The user guide is [docs/mcp.md](docs/mcp.md). Agent tokens are separate from sign-in tokens: they work only on `/mcp`, and sign-in tokens do not work there.

### Admin routes

These use the normal sign-in (cookie or bearer) and need the **owner** or **admin** role. Anyone else gets `403 {"error":"admin role required"}`.

### `GET /api/v1/mcp/settings`

Returns `{ "enabled": false, "path": "/mcp" }`.

### `PUT /api/v1/mcp/settings`

Body `{ "enabled": true }` turns the endpoint on or off and returns the same shape. It is logged in the activity log.

### `GET /api/v1/mcp/tokens`

Returns `{ "tokens": [Token] }`, newest first. A token never includes its secret.

```json
{
  "id": "0a1c418b85e02239",
  "name": "Claude Code",
  "access": "read",
  "shares": [{ "id": 1, "name": "Media" }],
  "created_by": "ada",
  "created_at": "2026-12-26T07:40:19Z",
  "expires_at": "2027-01-25T07:40:19Z",
  "expired": false,
  "last_used_at": null,
  "last_used_ip": null
}
```

### `POST /api/v1/mcp/tokens`

Creates a token and returns `201` with the Token above plus `"token": "pnmcp_..."`. **This is the only time the secret is returned.** Only its SHA-256 hash is stored.

| Field | Type | Default | Notes |
|---|---|---|---|
| `name` | string | required | 1 to 64 characters, no control characters, unique ignoring case (`409 name already used`) |
| `share_ids` | number[] | `[]` | Shares the token may use. Unknown ids return `400 unknown share` |
| `access` | `"read"` or `"read-write"` | `"read"` | `400` for anything else |
| `expires_in_days` | number | none | 1 to 3650. Omit for no expiry |

At most 50 tokens exist at once (`409 too many tokens`).

### `DELETE /api/v1/mcp/tokens/{id}`

Revokes a token and returns `204`, or `404` for an unknown id. A deleted share is removed from every token's list.

### `POST /mcp`

MCP over Streamable HTTP with JSON responses. Send `Authorization: Bearer pnmcp_...` and one JSON-RPC 2.0 message per request.

| Status | Meaning |
|---|---|
| `200` | A JSON-RPC response (including JSON-RPC errors such as `-32601` and tool results with `isError`) |
| `202` | A notification or a client response was accepted. No body |
| `400` | Not JSON (`-32700`), not a single object (`-32600`), unsupported version (`-32022`), header and body disagree (`-32020`) or missing `_meta` fields (`-32602`) in the `2026-07-28` revision |
| `401` | Missing, unknown, expired or revoked token. `WWW-Authenticate: Bearer` |
| `403` | An `Origin` header that is not this server's own host (`Host`, or `X-Forwarded-Host` behind a proxy or tunnel) |
| `404` | Agent access is off (every method), or an unknown method in the `2026-07-28` revision |
| `405` | Not `POST`. `Allow: POST` |
| `413` | Body over 1 MiB |
| `429` | More than 120 requests a minute for the token, or too many bad tokens from one address. `Retry-After` |

Methods: `initialize`, `ping`, `server/discover`, `tools/list`, `tools/call`. Notifications are accepted and ignored. Revisions `2025-03-26`, `2025-06-18`, `2025-11-25` and `2026-07-28` are supported, with no sessions.

Tools (`tools/list` shows write tools only to `read-write` tokens). `share` is a share name or id the token may use. `path` is relative to the share root. Every path goes through the same normalisation and jail as `/api/v1/shares/{id}/files`.

| Tool | Arguments | Result (JSON in one text block) |
|---|---|---|
| `list_shares` | none | `{ shares: [{ id, name, access, online }] }` |
| `list_files` | `share`, `path?`, `limit?` (1 to 200, default 100), `cursor?` | `{ share, path, entries: [{ name, path, is_dir, size, modified_at }], total, next_cursor? }` |
| `get_file_info` | `share`, `path` | `{ share, path, name, is_dir, size, modified_at, kind, content_type }` |
| `search_files` | `query?`, `share?`, `type?`, `limit?` (1 to 50, default 20), `offset?` | `{ results: [{ share, path, name, is_dir, size, modified_at, kind, snippet }], has_more }` |
| `read_text_file` | `share`, `path`, `offset?`, `max_bytes?` (4 to 262144) | `{ share, path, size, offset, truncated, next_offset?, untrusted_content_notice, content }` |
| `storage_summary` | `share?` | `{ shares: [{ share, files, bytes, by_kind, trash_items, trash_bytes }], total_files, total_bytes, note }` |
| `create_folder` | `share`, `path` | `{ share, path, created }` |
| `write_text_file` | `share`, `path`, `content` (max 262144 bytes), `overwrite?` | `{ share, path, size, created, previous_version_id? }` |
| `move_file` | `share`, `from`, `to` | `{ share, from, to }` |
| `trash_file` | `share`, `path` | `{ share, path, trashed }` |

A failed tool call returns `isError: true` and one short message, for example `share not found`, `path escapes share`, `this token is read-only`, `share is read-only`, `file exists, set overwrite to replace it`, `destination exists` or `not a UTF-8 text file`. Messages never contain file system paths.

Write tools log `mkdir`, `write`, `move`, `trash` (and `snapshot` for an overwrite) in `GET /api/v1/activity` with the actor `mcp:<token name>`.

## Static web UI

Serve the API and the web UI from the same process.

- Prefer a `web/dist` directory on disk when `index.html` is there. Look, in order: `{cwd}/web/dist`, `{cwd}/../web/dist`, `{CARGO_MANIFEST_DIR}/../web/dist`, `{exe dir}/web/dist`, `{exe dir}/../web/dist`.
- Also embed `web/dist` with `rust-embed` when that folder exists at compile time. When it does not exist, compilation must still succeed. `build.rs` should set a cfg only when `../web/dist/index.html` exists, and `cargo:rustc-check-cfg` must declare that cfg. `cargo run` after a later `npm run build` serves the new files from disk without requiring the embed to have been present at compile time.
- When neither source exists, `GET /` returns plain text that the UI has not been built. The API still works.
- Requests under `/api` are never served as files. Any other GET that does not match a file returns `index.html` so a refresh of the UI still loads.

## Server behavior

- Tracing via the `tracing` crate, formatted by `tracing-subscriber`. Log the bind address at startup. Do not log secrets.
- Setup creates the first account, the owner. After that, only an owner or admin can add accounts (`POST /api/v1/users`); there is no open registration.
- Do not enable open CORS. The web UI is same-origin. Native apps are not subject to CORS.
- A disk disappearing must not panic the server.
