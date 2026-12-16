# File index and search — design

Date: 2026-12-16. Status: owner said "yes build it" (opted out of further questions). Phase C1 of [roadmap v2](2026-12-16-roadmap-v2.md). Phase C is split: **C1 index + search + Recent (this doc)**, C2 duplicates, storage analyzer and housekeeping, C3 favorites and tags, C4 zip download and bulk operations. PDF/Office text extraction is a later step of C1's index.

## Intent

Find files by name, type, date and (for text files) contents, and see what changed recently. The server today reads folders live and has no record of what exists, so nothing can be searched, and the AI assistant (phase E) has nothing to find files with.

## Goals

1. A persistent index of every file and folder in every online share: share, path, name, parent, is_dir, size, modified time, kind (folder, image, video, audio, doc, sheet, archive, code, other).
2. Full-text search over names and, for text-like files, contents, with prefix matching, ranked results and a highlighted snippet.
3. Filters: kind, share, modified after/before. Empty query lists files by modified time, which is the **Recent** view.
4. The index stays correct when files change outside Hearth: a background rescan every 10 minutes, a debounced rescan about 2 seconds after any change Hearth itself makes, and a manual "Rescan now".
5. Web: a Search page. Flutter: a Search screen. Both reachable from Files, both show Recent when the query is empty.
6. Tests at every layer, written first.

## Non-goals

- Reading PDF, Office or image text (later step). Semantic or AI search. Search inside the trash. Saved searches. Per-user results (single owner today).

## Anti-goals

- A scan that blocks requests: the database is one connection behind a mutex, so the disk walk must hold no lock and write in small batches.
- Search results that leak a file the owner could not open: index nothing outside shares, never follow symlinks, never index `.hearth-trash`.
- User text reaching the query engine unescaped (a stray quote or operator must never error or change meaning).
- Stale results lingering for deleted files or removed shares.
- Any change to existing responses or flows. All additions are new endpoints, new tables, new optional UI.

## Constraints

- No new dependency and no external service: SQLite FTS5 through the existing bundled `rusqlite`.
- Schema changes are additive in `db::migrate`; old databases keep working.
- Windows is the main host: paths are stored with `/` separators, relative to the share root.
- `API.md` is the contract and is updated with the change. Existing tests keep passing.

## Approaches

1. **Chosen: SQLite index + FTS5, refreshed by mtime-diff rescans.** One mechanism covers outside edits and Hearth's own changes; no file-watcher dependency; a rescan only reads files whose size or mtime changed.
2. Live walk per query: no index to maintain, but every search walks the whole disk. Unusable on a big library.
3. OS file watcher (`notify`): instant, but adds a dependency, differs per OS, drops events on network and external drives, and still needs a rescan as a safety net.

## Design

- **Tables.** `file_index(id INTEGER PRIMARY KEY, share_id, path, name, parent, is_dir, size, modified_at, kind, UNIQUE(share_id, path))` and `file_fts` (FTS5: `name`, `body`, unicode61 tokenizer, rowid = `file_index.id`).
- **Scan of one share** (blocking task): walk without any lock (skip symlinks, skip `.hearth-trash` at the share root); read existing `(path, size, modified_at)` rows in one short lock; a row is *changed* when size or mtime differ, *new* when absent, *gone* when not seen. Offline share (root missing): leave its rows alone. Share no longer in `shares`: delete its rows. Apply in transactions of 500 rows, locking per batch. Text-like files (by extension: txt, md, csv, json, log, rs, js, ts, py, html, css, xml, yaml, yml, toml, ini, sh) up to 1 MiB: index the first 256 KiB if it is valid UTF-8, otherwise name only.
- **Scheduler.** Server startup spawns a task: scan all shares, then wait for 10 minutes or a touch (debounced 2 s). Handlers that change files call `state.index_touch()`. Scans are serialized.
- **API** (session required):
  - `GET /api/v1/search?q=&type=&share_id=&after=&before=&limit=&offset=` → `{"results":[{"share_id","share_name","path","name","is_dir","size","modified_at","kind","snippet"}],"has_more":bool}`. `type` is `all` (default) or a kind. `limit` default 50, max 200. `after`/`before` are `YYYY-MM-DD` dates (inclusive/exclusive of the day as UTC); invalid → `400`. Empty or unusable `q`: files only (folders only when `type=folder`), newest first. Non-empty `q`: each word becomes a quoted prefix term, all must match, ranked by relevance with name matches weighted above content, ties by newest. `snippet` is plain text with `\u0002` before and `\u0003` after each match, or `null`.
  - `GET /api/v1/index/status` → `{"files":N,"scanned_at":"<rfc3339>|null","scanning":bool}`.
  - `POST /api/v1/index/rescan` → runs the scan now (waits) and returns the status.
- **Web.** `/search` page: input (autofocus, updates the URL `?q=`), kind chips, date select (Any time, Today, Past week, Past month, Past year), results list with kind icon, name, location, size, time ago, snippet with highlighted matches; footer "Indexed N files, updated … · Rescan now". Empty query: "Recent". A search button in the Files toolbar. Clicking a result opens its folder in Files (`/files?share=ID&path=DIR`), which Files learns to honour.
- **Flutter.** `SearchScreen` from a Files toolbar icon, same chips and list; tapping a result returns it to Files, which opens that folder.

## Testing

- Server unit: kind mapping, query sanitising, scan diffs (new, changed, removed, renamed, offline share keeps rows, removed share drops rows, symlink not followed, trash not indexed, non-UTF-8 and huge files name-only).
- Server integration: search by name prefix, by content with snippet, filters, pagination, `400` on bad dates, auth required, results vanish after delete+rescan, status and rescan, injection-style queries (`"`, `*`, `NEAR(`, `)`) return `200`.
- Web: Vitest for the page and filter logic; Playwright against the real server: type a query, see highlighted result, open its folder.
- Flutter: widget tests for the screen states with the fake adapter.

## Left to the builder

Exact SQL, module layout (`index.rs`, `search.rs`), icon drawings, copy, and the exact debounce implementation.
