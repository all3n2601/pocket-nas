# Changelog

All notable changes to Pocket NAS are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Releases follow [Semantic Versioning](https://semver.org). The rules for choosing the next number are in [RELEASING.md](RELEASING.md#versioning).

## How to update this file

- Add a line under **Unreleased** in the same pull request as your change.
- Group it under one heading: **Added**, **Changed**, **Deprecated**, **Removed**, **Fixed** or **Security**.
- Write for users, not developers. Say what they will notice.
- When a release is cut, rename **Unreleased** to the version and date, and start a new empty **Unreleased** above it.

## [Unreleased]

## [0.2.1] - 2026-12-30

### Fixed

- App: big files (videos and the like) no longer stall or crash an upload part of the way through. The app used to read the whole file into memory first, about one and a half times its size, so a 2 GB video needed over 3 GB of memory. It now sends big files in small pieces and needs under 200 MB however large the file is.
- App: a dropped connection in the middle of a big file is retried a few times instead of ending the upload, and a piece that already arrived is not sent twice.
- App: uploads of big files show how much has been sent, for example "412 MB of 1.2 GB", so a long upload no longer looks frozen.

## [0.2.0] - 2026-12-30

### Added

- Mac app (and the Windows and Linux desktop builds): drag files or whole folders from Finder straight into the Files screen. A box lights up while you drag, and a progress bar shows "Uploading 3 of 10".
- App: **Upload** is now a menu with **Upload files** (you can pick several at once) and **Upload folder**. A folder is sent with its name and every folder and file inside it, however deep, and empty folders are kept.
- Server: the address to type on other devices is now shown where you will look for it. The terminal prints it when the server starts, and the first line of the tray or menu-bar icon now reads **Enter on other devices: http://192.168.1.20:8787** (or says **This computer only** when the server cannot be reached from elsewhere).

### Fixed

- App: an upload that failed for any reason other than a server answer, such as a file the app could not read, used to do nothing and say nothing. Every problem is now shown, and a failed file no longer stops the rest of an upload.
- App: the Upload button only took one file. It now takes several.

### Changed

- The README now starts with a plain-language introduction, download steps for Windows, Mac and Linux, and a short "Is it safe?" section. The developer material moved into a "For developers" section further down.

## [0.1.0] - 2026-12-26

First release.

### Added

- Rust server with one-process hosting of the API, SQLite database, search index and built web UI.
- Web UI and Flutter app (iOS, Android, macOS) with browse, upload, download, rename, move, copy and zip.
- Video streaming with seeking, and optional `ffmpeg` conversion of MKV, AVI and HEVC files to MP4.
- Video conversion now runs in the background with a live percentage and time estimate, a Cancel button, automatic playback when it is ready and a "Download original instead" option if it fails, in the web player and the app. Closing the player stops the conversion, so a big file no longer looks hung.
- Search by file name and text content, with a Recent view and type and date filters.
- Tidy up: storage breakdown, duplicate finder, large and old files, and junk finder.
- Space map in Tidy up (web and app): a bubble map of where your space goes. Folders and files are bubbles sized by how much space they use and coloured by type. Click a folder to look inside it, use the path at the top to go back, tick things from several folders and move them to the trash in one go. A list view shows the same thing for screen readers and small screens. Powered by a new read-only `GET /api/v1/housekeeping/space`.
- Trash with 30-day retention, restore and delete forever. Deletes are never final.
- Favorites, tags, bulk actions, albums and playlists, text and audio preview.
- Share links and upload links with optional password and expiry.
- File versions, disk health, users and an activity log.
- Phone photo backup that skips photos the server already has.
- Login lockout, device list with sign-out, and hashed session tokens.
- Assistant that proposes file changes for approval, with undo. Supports Anthropic, OpenAI, Gemini and OpenAI-compatible providers.
- Remote access: Connect page and wizard, Tailscale guide, Cloudflare Tunnel guide and a one-click Cloudflare quick tunnel.
- Animated launch intro on the web and in the app, and a desktop layout for the Mac app.
- Agent access (MCP): an opt-in endpoint so AI agents such as Claude Code, Claude Desktop and Cursor can search, read and tidy files. Off by default. Each agent gets its own token, limited to the folders you pick and read-only unless you choose otherwise. Changes go through the usual path checks, deletes go to the trash and every change is in the activity log. See [docs/mcp.md](docs/mcp.md).
- Static marketing site in `site/`.
- One-command demo kit: `scripts/demo.sh` (macOS and Linux) and `scripts/demo.ps1` (Windows) start a throwaway demo with generated sample files and a ready-made account, and `--reset` wipes it. Includes a presenter's guide in `docs/demo.md`.
- Release workflow: pushing a `v*` tag builds and publishes the server for Windows, macOS and Linux, a Windows installer, Android APK and AAB, an iOS IPA and a macOS DMG, with `SHA256SUMS`. The Android, iOS and macOS files are signed with the maintainer's keys, and the macOS app is notarized. The Windows files are not code-signed.
- Windows installer with a Start menu entry, an optional "start when I sign in" setting and an optional private-network firewall rule. Uninstalling never deletes your data.
- Downloads guide that explains which file to pick and the unsigned-app warnings on Windows, macOS and iPhone.
- Tray icon (Windows) and menu bar icon (macOS) with the address, Open Pocket NAS, Copy address, Open data folder, Start when I sign in and Quit. Turn it off with `--no-tray` or `POCKET_NAS_TRAY=0`. Linux is unchanged.
- Starting a second server on the same data folder is refused; with the icon it opens the running one.
- `--data-dir` and `--bind` flags, the same as `POCKET_NAS_DATA_DIR` and `POCKET_NAS_BIND`.
- Database backup: download a copy of the server's settings and accounts from Settings > Server (admins), automatic daily backups in the data folder (`POCKET_NAS_BACKUP_KEEP`, default 7), and `pocket-nas-server --restore-db <file>` to restore. See `docs/backup-and-restore.md`.
- Abandoned uploads are cleaned up at start-up and hourly after 24 hours of no data (`POCKET_NAS_UPLOAD_TTL_HOURS`).
- Optional sample files, so a fresh install is not empty. Tick "Add a sample folder" in setup, or choose "Try it with sample files" on Home (admin only). It makes a "Sample files" share with made-up photos, notes and spreadsheets, plus duplicates and junk for Tidy up. Nothing is created unless you ask, and "Remove sample files" in Settings deletes only the files Pocket NAS made.
- Project documentation: contributing guide, code of conduct, security policy, support guide, issue and pull request templates, CI workflow and development guide.

### Changed

- Fresh Windows and macOS installs keep their data in `%APPDATA%\PocketNAS` or `~/Library/Application Support/PocketNAS` instead of a `data` folder next to the program. Installs that already have `data/hearth.db` next to the program, and `POCKET_NAS_DATA_DIR`, are not affected.
- On Windows the server now also shuts down cleanly when the console window is closed or you sign out.
- The database now records a schema version and upgrades itself in numbered steps. A database written by a newer version is refused at start-up instead of being changed.
- Image thumbnails in the web UI and the app are now small server-made pictures (128, 256 or 512 pixels, cached on the server and in the browser) instead of the full-size originals, so folders of phone photos load much faster. Pictures the server cannot decode, such as HEIC, show the file-type icon.
- Friendlier empty states on Home, Files, Search, Tidy up, Photos, Trash and, in the app, Files, Search, Favorites, Collections, Share links, Activity and Trash. Each says what to do next, and Home and Files now offer "Add a folder" when nothing is shared yet.
- Renamed the project from Hearth to Pocket NAS. Old `HEARTH_*` and `NAS_*` environment variables, the `hearth.db` file name and the `.hearth-trash` folder keep working.

### Security

- Only an owner or admin can change the assistant provider, base URL or API key. A saved key is tied to the provider and address it was saved for: changing either needs a new key, and the key is never sent to another address. Existing keys for an OpenAI-compatible server must be entered again once.
- Only an owner or admin can add, change or remove shares, browse the computer's folders, or change the photo backup target. Members could previously share any folder of the computer.
- A share can no longer include the server's own data folder (account database and keys), and an older share that does cannot reach it. A share that sits inside the data folder stops working: move it or the data folder.
- Share-link passwords are rate limited (5 wrong guesses lock the link for 15 minutes).
- The assistant never follows redirects, refuses link-local and cloud metadata addresses, pins DNS, and an undo can only run once and never overwrites files.
- Added security headers, a Content-Security-Policy for the web UI, and refusal of cross-site writes.
- Zip downloads cannot carry path-traversal names; the trash folder name and Windows device names cannot be used as file names; upload chunks and zip builds are limited.
- The assistant key file and a new data folder are readable by the server's user only.
- A downloaded database backup no longer contains agent (MCP) tokens or share link tokens, and a restore clears agent tokens. Automatic backups stay on the same machine and keep share links but never agent tokens.
- Writes from the web UI keep working behind a reverse proxy, a Cloudflare tunnel or Tailscale (the cross-site check also accepts `X-Forwarded-Host` and `Sec-Fetch-Site`), and the agent endpoint follows the same rule.
- Updated SQLite (RUSTSEC-2026-0459). See [docs/security-audit.md](docs/security-audit.md).

### Fixed

- Home no longer lists the same disk twice. On a Mac the boot volume and its data volume were shown as two disks and their free space was added up twice; each volume now appears once, and the same goes for Linux disks mounted in several places.
- `pocket-nas-server --restore-db` now refuses, with a clear message and a non-zero exit, while a server is running on the same data folder. It never opens the browser or shows the tray icon.
- The sample files folder works together with the data-folder protection: it can be opened, searched and written through its share, and the rest of the data folder stays out of reach.

[Unreleased]: https://github.com/all3n2601/pocket-nas/compare/v0.2.1...HEAD
[0.2.1]: https://github.com/all3n2601/pocket-nas/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/all3n2601/pocket-nas/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/all3n2601/pocket-nas/releases/tag/v0.1.0
