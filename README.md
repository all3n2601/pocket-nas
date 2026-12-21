<p align="center">
  <img src="docs/assets/hero.svg" alt="Hearth, a home file server that runs on your own computer" width="100%">
</p>

Hearth is a small home file server. One Rust process runs on your computer, publishes only the disks or folders you choose, and serves a web UI. A Flutter app for iPhone, Android and Mac browses those shares and backs up the phone's camera roll.

A new install has no accounts and shares nothing. You finish setup in the browser before anything is published. Drive letters are chosen at setup; none are built into the software.

The server listens on the local network (`0.0.0.0:8787` by default). It does not open a port on a router, register with a cloud, or accept traffic beyond the LAN socket it binds.

## What it does

<p align="center">
  <img src="docs/assets/features.svg" alt="Browse and transfer, stream video, search, tidy up, favorites and tags, share links, albums and playlists, protect, connect" width="100%">
</p>

| Area | Web | Mac / phone app |
|---|---|---|
| Browse, upload, download, rename, move, copy, zip | Yes | Browse, upload, download |
| Video streaming with seek | Yes | Yes |
| Search and Recent | Yes | Yes |
| Tidy up (duplicates, large, old, junk) | Yes | Yes |
| Phone photo backup | Setting | Yes |
| Settings, devices, theme | Yes | Yes |
| Favorites, tags, bulk actions | Yes | Not yet |
| Share links, upload links, users, activity log | Yes | Not yet |
| Albums, playlists, text and audio preview | Yes | Not yet |
| File versions, disk health, Connect page, assistant | Yes | Not yet |

The server and web UI cover every phase of the roadmap in [`docs/superpowers/specs/2026-12-16-roadmap-v2.md`](docs/superpowers/specs/2026-12-16-roadmap-v2.md). The Flutter app is catching up.

## How it fits together

<p align="center">
  <img src="docs/assets/architecture.svg" alt="Browsers, the phone app and the Mac app reach one Rust server over the local network. The server exposes only the folders you picked." width="100%">
</p>

- **One process.** The Rust server holds the API, the SQLite database, the search index and the built web UI.
- **Path jail.** Every path from a client is normalised and checked against its share root before the server touches the disk.
- **Your disks.** The database lives in `data` next to the install. Media stays in the folders you picked.

## Phone photo backup

<p align="center">
  <img src="docs/assets/backup.svg" alt="Photos travel from the phone camera roll over the local network into the Camera folder of a share" width="100%">
</p>

Pick a share and a folder in Settings → Phone backup (the Browse button lets you choose the folder visually). The app uploads new photos and skips ones the server already has. Settings → Devices lists each phone that backs up.

## Find anything

<p align="center">
  <img src="docs/assets/search.svg" alt="A search box matching three files, with type filters" width="100%">
</p>

Hearth keeps an index of every file and folder in your shares, so you can find things by name and, for text files, by what is inside them. Open Search from the Files screen (web and app). With nothing typed it lists your most recently changed files. Filter by type (images, docs, sheets and so on) and by when a file was modified.

The index refreshes by itself every 10 minutes and a couple of seconds after any change made through Hearth, so files you copy straight onto the disk show up within minutes; "Rescan now" does it immediately. Text inside PDF and Office files is not read yet.

## Deleting is never final

<p align="center">
  <img src="docs/assets/trash.svg" alt="A deleted file moves to the trash, where a 30 day countdown runs. It can be restored or deleted forever." width="100%">
</p>

Deleting a file or folder moves it to a hidden `.hearth-trash` folder inside the same share. Open Trash from the Files toolbar to restore items or delete them forever. Items are removed for good after 30 days. Trash uses disk space on the share until then. Tidy up and the assistant send things to this same trash.

## Tidy up

Open Tidy up from the Files screen (web and app) to see where your space goes and clean it up. It shows storage by type and your biggest folders, finds files that are exactly the same, lists your largest and oldest files, and finds junk such as `.DS_Store`, `Thumbs.db`, Office lock files, unfinished downloads, empty files and empty folders.

Nothing is deleted outright: whatever you pick is moved to the trash, where it stays for 30 days and can be restored. For duplicates the app ticks everything except the newest copy for you, and it will not let you tick every copy of a file. Finding duplicates reads files in the background, so the first run on a big library takes a while; results are remembered, so later runs are fast.

## Video

Videos play straight from the server and can be seeked, on the web and in the app, without downloading first. MP4, MOV, M4V and WebM are supported. MKV, AVI and many HEVC files need converting first; that is not built in yet, so they still download.

## Assistant (web)

<p align="center">
  <img src="docs/assets/assistant.svg" alt="Ask, preview, approve, undo: the assistant proposes changes and waits for approval" width="100%">
</p>

Add your own API key under the Assistant page and pick a provider: Anthropic, OpenAI, Gemini, or any OpenAI-compatible address such as Ollama. The assistant can only read shares you switch on (all start off). It answers using the search index, and any change it wants to make is shown as a list of exact moves first. You approve it, the server runs it through the same path checks as everything else, deletes go to the trash, and a whole batch can be undone. Keys stay on the server and are not sent back to clients.

You are sending file names and snippets to whichever provider you choose, so pick one you trust, or run a local model with Ollama.

## Layout

- `server` — Rust (axum)
- `web` — TypeScript, React, Vite
- `client` — Flutter (iOS, Android, macOS)
- `API.md` — HTTP contract

The SQLite database is created at runtime in `data` next to this install (for example `data\hearth.db`). Media stays on the disks the owner picked. Neither is part of the source tree.

On disk the repo folder may still be `D:\nas` until you stop the server and rename it to `D:\hearth` (a running server locks the database files).

## Safety

- **Login lockout.** Five wrong passwords for a username lock it for 15 minutes; twenty from one address block that address. The apps say how long to wait. Counters live in memory and reset when the server restarts. Behind a reverse proxy or tunnel you trust, set `HEARTH_TRUST_PROXY=1` so the real client address (the last `X-Forwarded-For` entry) is used.
- **Devices.** Settings → Devices (and Settings in the app, which also shows your account, the theme and your folders) lists every signed-in browser and phone with its last-seen time and address. Sign one out, or sign out all others. It also lists phones that back up photos.
- **Trash.** Deleting a file or folder moves it to a hidden `.hearth-trash` folder inside the same share. Open Trash from the Files toolbar to restore items or delete them forever. Items are removed for good after 30 days. Trash uses disk space on the share until then.

## Run

Build the UI, then start the server. The server serves `web/dist`.

```powershell
cd D:\hearth\web
npm install
npm run build

cd D:\hearth\server
cargo run
```

Open `http://127.0.0.1:8787`. The first screen is setup.

- `HEARTH_BIND` overrides the listen address (default `0.0.0.0:8787`). `NAS_BIND` still works.
- `HEARTH_DATA_DIR` overrides the database directory. `NAS_DATA_DIR` still works.

On Windows, if the OS asks, allow the program on private networks so phones on the LAN can connect.

During development, `npm run dev` in `web` proxies `/api` to `127.0.0.1:8787`.

## Phone and desktop app

```powershell
cd D:\hearth\client
flutter pub get
flutter run
```

Enter the computer's LAN address, for example `http://192.168.1.20:8787`.

## Checks

```powershell
cd D:\hearth\server
cargo test

cd D:\hearth\web
npm run build       # type-check and bundle
npm test            # unit tests (Vitest)
npm run test:e2e    # builds the web UI and the server, then runs Playwright against a real server

cd D:\hearth\client
flutter analyze
flutter test
```

`npm run test:e2e` needs Chromium once: `npx playwright install chromium`. It writes screenshots of every screen (light and dark, phone and desktop width) to `web/test-results/screens`.

Tests create their own temporary directories. They do not write to the owner's media disks.
