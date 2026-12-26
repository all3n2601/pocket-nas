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
- Optional sample files, so a fresh install is not empty. Tick "Add a sample folder" in setup, or choose "Try it with sample files" on Home (admin only). It makes a "Sample files" share with made-up photos, notes and spreadsheets, plus duplicates and junk for Tidy up. Nothing is created unless you ask, and "Remove sample files" in Settings deletes only the files Pocket NAS made.
- Project documentation: contributing guide, code of conduct, security policy, support guide, issue and pull request templates, CI workflow and development guide.

### Changed

- Friendlier empty states on Home, Files, Search, Tidy up, Photos, Trash and, in the app, Files, Search, Favorites, Collections, Share links, Activity and Trash. Each says what to do next, and Home and Files now offer "Add a folder" when nothing is shared yet.
- Renamed the project from Hearth to Pocket NAS. Old `HEARTH_*` and `NAS_*` environment variables, the `hearth.db` file name and the `.hearth-trash` folder keep working.
