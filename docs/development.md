# Development guide

How to run Pocket NAS from source, find your way around the code, and test your changes. For the contribution process (issues, pull requests, commit messages), start with [CONTRIBUTING.md](../CONTRIBUTING.md).

## Contents

1. [Architecture at a glance](#architecture-at-a-glance)
2. [Repository layout](#repository-layout)
3. [Prerequisites](#prerequisites)
4. [Run it](#run-it)
5. [Test it](#test-it)
6. [Common tasks](#common-tasks)
7. [Troubleshooting](#troubleshooting)
8. [More reading](#more-reading)

## Architecture at a glance

```
 Browser (web/)  ─┐
 Phone app        ├──  HTTP, /api/v1  ──►  Rust server (server/)  ──►  SQLite (data/)
 Mac app (client/)┘     contract: API.md                            └►  your shared folders
```

- One Rust process (axum) serves the JSON API, the SQLite database, the search index and the built web UI.
- The web UI and the Flutter app are separate clients of the same HTTP API. [`API.md`](../API.md) is the contract between them. When it changes, all three change together.
- Every path from a client is normalised and jailed to its share root before the disk is touched (`server/src/paths.rs`).
- Deletes go to a hidden `.hearth-trash` folder inside the share (`server/src/trash.rs`).
- Nothing is built in: no accounts, shares or drive letters exist until setup creates them.

## Repository layout

| Path | What is in it |
|---|---|
| [`server/`](../server) | Rust server. `src/lib.rs` wires the routes. One module per feature: `auth`, `files`, `uploads`, `search`, `index`, `trash`, `sharing`, `media`, `transcode`, `dupes`, `housekeeping`, `ai`, `tunnel`, `mcp`, `thumbs`, `sample`, `dbbackup`, `instance`, `hardening` and more. HTTP tests are in `tests/api.rs` |
| [`web/`](../web) | React, TypeScript and Vite. `src/screens` (pages), `src/components`, `src/ui`, `src/art` (SVG art), `src/design` (tokens and base styles), `src/api.ts` (server calls). Unit tests next to the code, end-to-end tests in `e2e/` |
| [`client/`](../client) | Flutter app for iOS, Android and macOS. `lib/screens`, `lib/widgets`, `lib/services` (including `pocket_nas_api.dart`), `lib/theme`. Tests in `test/` |
| [`scripts/`](../scripts) | Demo kit: `demo.sh` and `demo.ps1` start a throwaway demo, `demo-media.mjs` and `demo-seed.mjs` build its sample data. See [`demo.md`](demo.md) |
| [`site/`](../site) | Static marketing site. No build step. See [`site/README.md`](../site/README.md) |
| [`docs/`](.) | Guides and design notes. `remote-access.md`, `backup-and-restore.md`, `mcp.md` and `downloads.md` are for users, `security-audit.md` and `demo.md` for maintainers and presenters. `superpowers/` holds the specs and plans behind the features |
| [`API.md`](../API.md) | The HTTP contract |
| [`RELEASING.md`](../RELEASING.md) | Building and shipping the server and the apps. Includes the tag-driven release workflow, [`.github/workflows/release.yml`](../.github/workflows/release.yml) |
| [`installer/windows/`](../installer/windows) | Inno Setup script for the Windows installer |
| `data/` | Created at runtime. Holds the database. Gitignored. Never commit it |

## Prerequisites

| Tool | Version | For |
|---|---|---|
| Rust | stable, via [rustup](https://rustup.rs) | server |
| Node.js | 20 or newer | web UI |
| Flutter | stable, Dart 3.3 or newer | phone and Mac app |
| `ffmpeg` | any recent | optional, video conversion |
| Chromium for Playwright | `npx playwright install chromium` | end-to-end tests only |

You only need the tools for the part you work on. To change docs, you need none.

## Run it

### Server and web UI together

```bash
cd web && npm install && npm run build
cd ../server && cargo run
```

Open <http://127.0.0.1:8787> and finish setup. The server embeds `web/dist` when it exists at compile time (`server/build.rs`). If you build the web UI after the server, force the server to rebuild:

```bash
cd server && cargo clean -p pocket-nas-server && cargo run
```

### One-command demo

```bash
scripts/demo.sh            # Windows: scripts\demo.ps1
scripts/demo.sh --reset    # wipe the demo files
```

Builds what is stale, creates a throwaway data folder and generated sample media under `.demo/` (gitignored), starts the server on `127.0.0.1:8787` and seeds a `demo` account and sample data through the public API. It never touches your real `data/` folder. It is also a quick way to get a realistic library while working on the UI. The presenter's guide is [demo.md](demo.md).

### Web UI with hot reload

Keep the server running, then in another terminal:

```bash
cd web && npm run dev
```

Vite serves the UI and proxies `/api` to `127.0.0.1:8787`.

### Server settings

| Variable | Use while developing |
|---|---|
| `POCKET_NAS_BIND` | For example `127.0.0.1:8788` to run a second copy |
| `POCKET_NAS_DATA_DIR` | Point at a throwaway folder to start clean: `POCKET_NAS_DATA_DIR=/tmp/pocket-nas-dev cargo run` |
| `POCKET_NAS_FFMPEG` | Path to `ffmpeg` if it is not on `PATH` |
| `RUST_LOG` | Log level, for example `RUST_LOG=debug` |

### Tray icon

On Windows and macOS builds the server shows a tray or menu bar icon (`server/src/tray.rs` for the logic that has no UI, `server/src/tray/gui.rs` for the icon, `server/src/tray/sys.rs` for browser, clipboard and sign-in entry calls). While developing, `cargo run -- --no-tray` (or `POCKET_NAS_TRAY=0`) skips it. The `tray` Cargo feature is on by default, but its crates (`tray-icon`, `tao`, `png`, `winreg`) are Windows and macOS only, so Linux and CI never build them; `cargo build --no-default-features` leaves it out everywhere. The icons are in `server/assets`, made by `python3 server/assets/generate_icons.py`. Tests cover the pure parts only. Check the icon by hand on a real desktop: start the server and use each menu item. A binary in `target/` or inside the checkout keeps using `data` next to the checkout; `server/src/instance.rs` has the data folder rules and the one-server lock (`pocket-nas.lock` in the data folder).

See the [Settings table in the README](../README.md#settings) for the full list.

### Phone or Mac app

```bash
cd client
flutter pub get
flutter run            # pick a device, or add -d macos
```

In the app, enter your computer's address on the same network, for example `http://192.168.1.20:8787`. The iOS simulator and the Mac app can use `http://127.0.0.1:8787`. The Android emulator reaches your computer at `http://10.0.2.2:8787`.

Use a test account and a throwaway share. Do not point a development build at disks with files you care about.

## Test it

| Part | Command | Notes |
|---|---|---|
| Server | `cd server && cargo test` | Tests create temporary directories and start their own server |
| Web types and build | `cd web && npm run build` | Runs `tsc --noEmit` then Vite |
| Web unit tests | `cd web && npm test` | Vitest and Testing Library |
| Web end-to-end | `cd web && npm run test:e2e` | Builds the UI and server, then drives a real server with Playwright. Writes screenshots to `web/test-results/screens` |
| App | `cd client && flutter analyze && flutter test` | `analyze` must be clean |
| API contract | `node scripts/check-api-docs.mjs` | Fails when a route registered in `server/src` is missing from `API.md`. No install needed |

The same unit-level checks run on every pull request in [GitHub Actions](../.github/workflows/ci.yml): `cargo clippy -- -D warnings`, `cargo test`, `npm run build`, `npm test`, `flutter analyze`, `flutter test`, the API.md route check and the Playwright end-to-end suite (an `e2e` job that uploads `web/test-results` when it fails). Run `npm run test:e2e` yourself when you change what users see.

Tests must never write to real media disks. Use `tempfile` in Rust and temporary folders in the other suites.

## Common tasks

### Add or change an API route

1. Update [`API.md`](../API.md) first: path, request, response, status codes. `node scripts/check-api-docs.mjs` (also run in CI) fails if a route or method is missing there.
2. Add the handler in the matching module under `server/src` and register the route in `server/src/lib.rs`.
3. Return errors with `ApiError` from `server/src/error.rs`. Resolve client paths with the helpers in `server/src/paths.rs`.
4. Add a test in `server/tests/api.rs`.
5. Update `web/src/api.ts` and `client/lib/services/pocket_nas_api.dart`, then the screens that use it.
6. Add a line to [`CHANGELOG.md`](../CHANGELOG.md).

### Add a web screen

Add a screen in `web/src/screens` with its own stylesheet, register it in `web/src/routes.ts`, and use the tokens from `web/src/design/tokens.css`. Check light and dark mode, and phone and desktop width.

### Add an app screen

Add it in `client/lib/screens`, call the server through `client/lib/services/pocket_nas_api.dart`, and add a widget test in `client/test`. Check the phone layout and the wide desktop layout.

### Retake site screenshots

Follow the notes in [`site/README.md`](../site/README.md). Use a throwaway data folder and keep personal paths and addresses out of frame.

## Troubleshooting

| Problem | Fix |
|---|---|
| Opening the server in a browser shows "not found" | The web UI was not built when the server was compiled. Run `cd web && npm run build`, then rebuild the server (`cargo clean -p pocket-nas-server`) |
| Port 8787 is already in use | Stop the other copy, or set `POCKET_NAS_BIND=127.0.0.1:8788` |
| Want to start from scratch | Stop the server and delete the folder in `POCKET_NAS_DATA_DIR` (default `data`). Media in your shares is not touched |
| The phone cannot reach the server | Same Wi-Fi? On Windows, allow the program on private networks when asked. Check the address on the Connect page |
| `npm run test:e2e` cannot find a browser | `cd web && npx playwright install chromium` |
| Login says "too many attempts" | The lockout resets after 15 minutes, or when you restart the server |

## More reading

- [Contributing guide](../CONTRIBUTING.md)
- [HTTP API contract](../API.md)
- [Remote access guide](remote-access.md)
- [Demo guide](demo.md)
- [Backing up and restoring](backup-and-restore.md)
- [Agent access (MCP)](mcp.md)
- [Security audit](security-audit.md)
- [Releasing](../RELEASING.md)
- [Downloads (for end users)](downloads.md)
- [Feature specs and plans](superpowers)
- [Roadmap](superpowers/specs/2026-12-16-roadmap-v2.md)
