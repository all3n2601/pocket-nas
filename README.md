# Hearth

Hearth is a small home file server. One Rust process runs on the owner's computer, publishes only the disks or folders they choose, and serves a web UI. A Flutter app for iPhone, Android, and Mac browses those shares and backs up the phone's camera roll.

A new install has no accounts and shares nothing. The owner finishes setup in the browser before anything is published. Drive letters are chosen at setup. None are built into the software.

The server listens on the local network (`0.0.0.0:8787` by default). It does not open a port on a router, register with a cloud, or accept traffic beyond the LAN socket it binds.

## Layout

- `server` — Rust (axum)
- `web` — TypeScript, React, Vite
- `client` — Flutter (iOS, Android, macOS)
- `API.md` — HTTP contract

The SQLite database is created at runtime in `data` next to this install (for example `data\hearth.db`). Media stays on the disks the owner picked. Neither is part of the source tree.

On disk the repo folder may still be `D:\nas` until you stop the server and rename it to `D:\hearth` (a running server locks the database files).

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
