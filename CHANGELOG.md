# Changelog

All notable changes to Pocket NAS are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Pocket NAS has not had a tagged release yet, so everything so far is under **Unreleased**. Once releases begin, they will follow [Semantic Versioning](https://semver.org).

## How to update this file

- Add a line under **Unreleased** in the same pull request as your change.
- Group it under one heading: **Added**, **Changed**, **Deprecated**, **Removed**, **Fixed** or **Security**.
- Write for users, not developers. Say what they will notice.
- When a release is cut, rename **Unreleased** to the version and date, and start a new empty **Unreleased** above it.

## [Unreleased]

### Added

- Rust server with one-process hosting of the API, SQLite database, search index and built web UI.
- Web UI and Flutter app (iOS, Android, macOS) with browse, upload, download, rename, move, copy and zip.
- Video streaming with seeking, and optional `ffmpeg` conversion of MKV, AVI and HEVC files to MP4.
- Search by file name and text content, with a Recent view and type and date filters.
- Tidy up: storage breakdown, duplicate finder, large and old files, and junk finder.
- Trash with 30-day retention, restore and delete forever. Deletes are never final.
- Favorites, tags, bulk actions, albums and playlists, text and audio preview.
- Share links and upload links with optional password and expiry.
- File versions, disk health, users and an activity log.
- Phone photo backup that skips photos the server already has.
- Login lockout, device list with sign-out, and hashed session tokens.
- Assistant that proposes file changes for approval, with undo. Supports Anthropic, OpenAI, Gemini and OpenAI-compatible providers.
- Remote access: Connect page and wizard, Tailscale guide, Cloudflare Tunnel guide and a one-click Cloudflare quick tunnel.
- Animated launch intro on the web and in the app, and a desktop layout for the Mac app.
- Static marketing site in `site/`.
- Project documentation: contributing guide, code of conduct, security policy, support guide, issue and pull request templates, CI workflow and development guide.

### Security

- Only an owner or admin can change the assistant provider, base URL or API key. A saved key is tied to the provider and address it was saved for: changing either needs a new key, and the key is never sent to another address. Existing keys for an OpenAI-compatible server must be entered again once.
- Only an owner or admin can add, change or remove shares, browse the computer's folders, or change the photo backup target. Members could previously share any folder of the computer.
- A share can no longer include the server's own data folder (account database and keys), and an older share that does cannot reach it. A share that sits inside the data folder stops working: move it or the data folder.
- Share-link passwords are rate limited (5 wrong guesses lock the link for 15 minutes).
- The assistant never follows redirects, refuses link-local and cloud metadata addresses, pins DNS, and an undo can only run once and never overwrites files.
- Added security headers, a Content-Security-Policy for the web UI, and refusal of cross-site writes.
- Zip downloads cannot carry path-traversal names; the trash folder name and Windows device names cannot be used as file names; upload chunks and zip builds are limited.
- The assistant key file and a new data folder are readable by the server's user only.
- Updated SQLite (RUSTSEC-2026-0459). See [docs/security-audit.md](docs/security-audit.md).

### Changed

- Renamed the project from Hearth to Pocket NAS. Old `HEARTH_*` and `NAS_*` environment variables, the `hearth.db` file name and the `.hearth-trash` folder keep working.
