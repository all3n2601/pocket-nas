# File Index and Search Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A persistent, always-fresh index of every share's files with full-text search over names and text contents, plus a Recent view, on the server, web and Flutter app.

**Architecture:** `file_index` + FTS5 `file_fts` in the existing SQLite database. One scanner walks a share with no lock held, diffs against stored rows by size and mtime, and writes changes in 500-row batches. A background task rescans every 10 minutes and shortly after any change Hearth makes. Search builds an escaped FTS5 query. UIs are thin clients of `/search`.

**Tech Stack:** Rust axum + rusqlite (bundled SQLite, FTS5); React 19 + Vitest + Playwright; Flutter.

**Spec:** `docs/superpowers/specs/2026-12-16-file-index-search-design.md`

## Global Constraints

- No new dependency. FTS5 comes from the bundled SQLite (Task 1 first proves it is enabled).
- Schema is additive in `db::migrate`/initial schema; old databases keep working.
- Paths are stored relative to the share root with `/` separators. Never follow symlinks. Never index `.hearth-trash` (`paths::TRASH_DIR`) at the share root.
- The disk walk holds no database lock; database writes are in transactions of 500 rows, locking per batch.
- Index text only for these extensions: txt, md, csv, json, log, rs, js, ts, py, html, css, xml, yaml, yml, toml, ini, sh; only files up to 1 MiB; only the first 256 KiB; only if valid UTF-8.
- `type` kinds: folder, image, video, audio, doc, sheet, archive, code, other. `limit` default 50, max 200.
- `API.md` is updated with the server change. Existing tests keep passing. Tests are written first and seen failing.

## Review Focus

- A query of only quotes, `*`, `NEAR(`, unbalanced parentheses, emoji, or 5,000 characters returns `200` (never `500`), and a stray operator does not change meaning. (Task 2 test `hostile_queries_are_safe`.)
- A file or folder that vanishes between the directory read and the metadata read during a scan is skipped without failing the scan. (Task 1 test `vanishing_entries_are_skipped`.)
- A file renamed or deleted outside Hearth leaves no stale index row and no orphan FTS row after the next scan. (Task 1 `renamed_and_deleted_files_leave_no_trace`.)
- Same file name in two shares stays separate, and removing a share drops its rows. (Task 1 `shares_do_not_mix_and_removed_share_is_dropped`, Task 2 `share_filter`.)
- Pagination: `has_more` is exactly right when the last page is full. (Task 2 `pagination_has_more_is_exact`.)

---

### Task 1: Index schema and scanner

**Files:**
- Create: `server/src/index.rs`
- Modify: `server/src/db.rs` (schema + helpers), `server/src/lib.rs` (`mod index;`, `AppState` fields)
- Test: unit tests in `server/src/index.rs`

**Interfaces:**
- Produces (`index.rs`): `pub fn kind_for(name: &str, is_dir: bool) -> &'static str`; `pub fn is_text_like(name: &str) -> bool`; `pub struct IndexStatus { pub files: u64, pub scanned_at: Option<String>, pub scanning: bool }` (Serialize); `pub fn scan_all(state: &AppState) -> Result<IndexStatus, ApiError>` (blocking; serializes concurrent scans; scans every share that is currently online, drops rows of shares that no longer exist, leaves offline shares' rows alone, records `scanned_at`); `pub fn status(state: &AppState) -> Result<IndexStatus, ApiError>`.
- Produces (`lib.rs`): `AppState` gains `index: Arc<index::IndexRuntime>` with `scan_lock: Mutex<()>`, `scanning: AtomicBool`, `scanned_at: Mutex<Option<String>>`, `touched: AtomicBool`, `wake: tokio::sync::Notify`; `impl AppState { pub fn index_touch(&self) }` sets `touched` and calls `wake.notify_one()`.
- Produces (`db.rs`): tables `file_index` and `file_fts` exactly as in the spec; `pub fn index_rows(conn, share_id) -> Result<HashMap<String, (i64, u64, String)>>` (path → id, size, modified_at); `pub fn index_apply(conn, share_id, upserts: &[IndexEntry], deletes: &[i64]) -> Result<()>` (one transaction; upsert replaces the FTS row); `pub fn index_drop_missing_shares(conn) -> Result<()>`; `pub fn index_count(conn) -> Result<u64>`; `pub struct IndexEntry { path, name, parent, is_dir, size, modified_at, kind, body: Option<String> }`.

- [ ] **Step 1: Write failing tests** (all against a `tempfile` share and a state from `crate::new_state`, inserting the share with the existing `db` share-insert helper):
  - `fts5_is_available`: create a throwaway in-memory FTS5 table; query succeeds.
  - `kind_mapping`: `a.JPG`→image, `v.webm`→video, `s.flac`→audio, `r.pdf`→doc, `t.xlsx`→sheet, `z.zip`→archive, `m.rs`→code, `x.bin`→other, any name with `is_dir`→folder.
  - `text_like_extensions`: true for each listed extension (any case), false for `a.pdf`, `Makefile`.
  - `scan_indexes_files_and_folders`: share with `a.txt`, `docs/b.md`, `docs/c.bin`; after `scan_all`, `index_count` is 4 (a.txt, docs, docs/b.md, docs/c.bin), rows carry correct name, parent, is_dir, size and kind.
  - `text_content_is_searchable`: `docs/b.md` containing "quarterly budget"; an FTS match for `budget` returns its rowid; `c.bin` (random bytes) has name-only.
  - `non_utf8_and_huge_text_are_name_only`: a `bad.txt` with invalid UTF-8 and a 2 MiB `big.txt` are indexed but not content-searchable.
  - `only_the_first_256k_is_indexed`: a text file whose unique word sits after byte 300,000 is not found; one at byte 1,000 is.
  - `rescan_updates_changed_files`: edit `a.txt` content and size; after rescan the new word is found and the old one is not.
  - `renamed_and_deleted_files_leave_no_trace`: rename `a.txt`→`z.txt`, delete `docs/b.md`; after rescan no row or FTS row refers to the old names (`SELECT count(*) FROM file_fts` equals `file_index` rows that have a body-or-name entry, i.e. the two tables stay in step: assert `file_fts` rowids ⊆ `file_index` ids and counts equal).
  - `vanishing_entries_are_skipped`: call the walker on a directory whose entry is removed between listing and metadata (simulate by a helper that takes an iterator hook, or by deleting a file inside a `read_dir` loop in a test-only wrapper) and assert the scan completes with the remaining entries.
  - `symlinks_are_not_followed_or_indexed` (unix only, `#[cfg(unix)]`): a symlink to a folder outside the share contributes no rows.
  - `trash_folder_is_not_indexed`: `.hearth-trash/x/file.txt` gives no rows.
  - `offline_share_keeps_its_rows`: scan, then rename the share root away, scan again: rows remain; restore the root: rows still correct.
  - `shares_do_not_mix_and_removed_share_is_dropped`: two shares each with `same.txt`; two rows distinct by `share_id`; delete share 2 from `shares` then scan: share 2's rows and FTS rows are gone.
  - `scan_all_reports_status`: returns `files` count and a `scanned_at`; `scanning` is false afterwards.
- [ ] **Step 2: Run** `cd server && cargo test index::` — expected: compile errors / FAIL (module missing).
- [ ] **Step 3: Implement** the tables in the schema (`file_index` with `UNIQUE(share_id, path)` and an index on `(share_id, modified_at)`; `file_fts` as `fts5(name, body, tokenize='unicode61')`), the db helpers, `index.rs`, and the `AppState` fields. Walk with an explicit stack of directories using `std::fs::read_dir`; per entry use `entry.file_type()` (not following links) and `entry.metadata()`, skipping on any error. `modified_at` uses `db::format_system_time`. Run the walk and file reads outside any lock; call `state.with_conn` only for `index_rows` and for each 500-row `index_apply`. Set `scanning` true for the duration (reset in a guard so a panic cannot leave it set).
- [ ] **Step 4: Run** `cd server && cargo test index::` — expected: all pass. Then `cargo test` — all pass.
- [ ] **Step 5: Commit** `git add server && git commit -m "feat(server): file index and scanner"`

---

### Task 2: Search and index endpoints

**Files:**
- Create: `server/src/search.rs`
- Modify: `server/src/lib.rs` (routes, `mod search;`), `API.md`
- Test: `server/src/search.rs` (unit) and `server/tests/api.rs` (integration)

**Interfaces:**
- Consumes: `index::{scan_all, status, IndexStatus}`, db index tables (Task 1).
- Produces: `fn fts_query(q: &str) -> Option<String>` (private, unit-tested); routes `GET /api/v1/search`, `GET /api/v1/index/status`, `POST /api/v1/index/rescan` per the spec; `AppState`-independent JSON shapes exactly as the spec.

- [ ] **Step 1: Write failing tests.**
  - Unit `fts_query`: `"tax 2023"` → `"\"tax\"* \"2023\"*"`; `"  "`, `"\"\"\""`, `"*"`, `"()"` → `None`; `"it's a \"test\" NEAR(x)"` produces only quoted prefix terms with quotes/parens stripped (no bare `NEAR`, no `(`/`)`); a 5,000-character word is truncated to 64 chars per term and at most 16 terms; unicode (`"résumé"`, `"日本語"`) is kept.
  - Integration (fresh server, share with files written directly to disk, then `POST /api/v1/index/rescan` to index): `search_finds_by_name_prefix` (`q=bud` finds `budget-2023.csv`), `search_finds_content_with_snippet` (a markdown file containing "the quarterly budget review"; result `snippet` contains `\u0002budget\u0003`), `name_match_outranks_content_match`, `type_filter` (`type=image`, `type=folder`), `share_filter`, `date_filters` (set mtimes with `filetime`-free approach: write files, then use `std::fs::File::set_modified`; `after`, `before` respect day bounds; bad date → `400`), `empty_query_is_recent_files_only_newest_first` (no folders, ordered by modified desc), `type=folder` with empty q lists folders, `pagination_has_more_is_exact` (5 files, `limit=5` → `has_more=false`; `limit=4` → `true`; `offset=4&limit=4` → 1 result, `false`), `limit_is_capped_at_200`, `hostile_queries_are_safe` (each of `"`, `*`, `NEAR(`, `)`, `a OR`, `"unterminated`, `😀`, 5,000×`a` returns `200`), `search_requires_login` (`401` for all three endpoints), `deleted_file_disappears_after_rescan`, `status_and_rescan` (`files` count, `scanned_at` set, `scanning` false), `rescan_picks_up_outside_changes`, `index_survives_missing_share_root` (offline share still returns its rows).
- [ ] **Step 2: Run** `cd server && cargo test search` and `cargo test --test api search status rescan` — expected: FAIL (404 / missing).
- [ ] **Step 3: Implement** `search.rs` and the routes. Build one SQL statement with optional filters bound as parameters (never string-concatenated user text); with a usable query: `file_fts MATCH ?` joined to `file_index`, `ORDER BY bm25(file_fts, 10.0, 1.0), modified_at DESC`; snippet via `snippet(file_fts, 1, char(2), char(3), '…', 12)` returned only when it contains `char(2)`, else `NULL`; without: `file_index` ordered by `modified_at DESC`, files only unless `type=folder`. Fetch `limit + 1` rows to compute `has_more`. Dates: `after` → `modified_at >= 'YYYY-MM-DDT00:00:00Z'`, `before` → `modified_at < 'YYYY-MM-DDT00:00:00Z'`, parsed with `chrono::NaiveDate`. The `rescan` handler runs `index::scan_all` inside `spawn_blocking`.
- [ ] **Step 4: Update `API.md`** with the three endpoints, the filter semantics, snippet markers and error codes.
- [ ] **Step 5: Run** `cd server && cargo test` — expected: all pass.
- [ ] **Step 6: Commit** `git add server API.md && git commit -m "feat(server): search, index status and rescan"`

---

### Task 3: Keep the index fresh

**Files:**
- Modify: `server/src/index.rs` (`spawn_index_task`, `wait_for_work`), `server/src/lib.rs` (`build_server_app` spawns it), and add `state.index_touch()` calls in `server/src/files.rs` (`mkdir`, `rename`, `delete_files`, `upload`), `server/src/uploads.rs` (`complete_upload`), `server/src/trash.rs` (`restore`), `server/src/backup.rs` (`upload`)
- Test: unit tests in `server/src/index.rs`

**Interfaces:**
- Produces: `pub fn spawn_index_task(state: AppState)` (needs a Tokio runtime); `async fn wait_for_work(state: &AppState, interval: Duration, debounce: Duration)` returns after `interval` elapses, or after a touch followed by `debounce` of quiet (further touches inside the window extend it).

- [ ] **Step 1: Write failing tests** with `#[tokio::test(start_paused = true)]`: `waits_the_full_interval_without_touches`; `a_touch_wakes_after_the_debounce`; `repeated_touches_extend_the_debounce` (touch at 0 s, 1 s, 2 s with debounce 2 s returns at about 4 s, not 2 s); `touch_clears_the_dirty_flag_when_it_fires`. Plus a plain test `index_touch_sets_the_flag`.
- [ ] **Step 2: Run** `cd server && cargo test index::` — expected: FAIL (functions missing). (tokio `test-util` feature is needed for `start_paused`; add it to `[dev-dependencies]` tokio features only.)
- [ ] **Step 3: Implement** `wait_for_work` with `tokio::time::timeout`-style racing of `wake.notified()` against the interval, then the quiet-period loop; `spawn_index_task` loops: `spawn_blocking(scan_all)` then `wait_for_work(state, 10 min, 2 s)`. Add the touch calls at the end of each successful handler (after the filesystem change, before returning).
- [ ] **Step 4: Add integration test** `mutation_marks_the_index_dirty` in `server/tests/api.rs`: not possible through HTTP alone, so instead assert the observable result of the pieces: after `mkdir` and `rename` through the API, `POST /index/rescan` shows the new/renamed entries and not the old (`search_after_api_changes_matches_disk`).
- [ ] **Step 5: Run** `cd server && cargo test` — expected: all pass.
- [ ] **Step 6: Commit** `git add server && git commit -m "feat(server): background index refresh"`

---

### Task 4: Web search page

**Files:**
- Create: `web/src/screens/Search.tsx`, `web/src/screens/search.css`, `web/e2e/search.spec.ts`
- Modify: `web/src/api.ts` (`searchFiles`, `getIndexStatus`, `rescanIndex`), `web/src/types.ts`, `web/src/routes.ts` (`/search`), `web/src/App.tsx` (route + protected list), `web/src/components/AppShell.tsx` (`/search` highlights Files), `web/src/screens/Files.tsx` (toolbar Search button; honour `?path=` on first load), `web/src/art/Icon.tsx` (`search` icon if missing), `web/e2e/paths.mjs`, `web/playwright.config.ts`, `web/e2e/prepare.mjs` (new `search` instance with seed files)
- Test: `web/src/screens/Search.test.tsx`, `web/e2e/search.spec.ts`

**Interfaces:**
- Consumes: the three endpoints from Task 2.
- Produces (`types.ts`): `SearchResult { share_id; share_name; path; name; is_dir; size; modified_at; kind; snippet: string | null }`, `SearchResponse { results: SearchResult[]; has_more: boolean }`, `IndexStatus { files: number; scanned_at: string | null; scanning: boolean }`. (`api.ts`): `searchFiles(params: { q?: string; type?: string; after?: string; shareId?: number; offset?: number }): Promise<SearchResponse>`, `getIndexStatus(): Promise<IndexStatus>`, `rescanIndex(): Promise<IndexStatus>`. (`utils.ts`): `highlightParts(snippet: string): { text: string; match: boolean }[]` splitting on `\u0002`/`\u0003`; `dateFilterToAfter(filter: "any"|"today"|"week"|"month"|"year", now?: Date): string | undefined` returning `YYYY-MM-DD` (UTC).

- [ ] **Step 1: Write failing unit tests.** `utils.test.ts`: `highlightParts` splits `"a \u0002b\u0003 c"` into three parts with the middle marked; returns one unmarked part without markers; tolerates an unclosed marker. `dateFilterToAfter("today", new Date("2026-12-16T10:00:00Z"))` → `"2026-12-16"`, week → `"2026-12-09"`, month → `"2026-11-16"`, year → `"2025-12-16"`, any → `undefined`. `Search.test.tsx` (mock `fetch` like the other screen tests): shows "Recent" with files when the query is empty; typing queries the API after a short debounce and shows results with `<mark>` for matches; kind chips refetch with `type=`; date select sends `after=`; `has_more` shows a "Show more" button that appends; no results shows an empty state with the query; an API error shows an alert; clicking a folder result navigates to `/files?share=ID&path=PATH`; a file result navigates to its parent folder; "Rescan now" calls the rescan endpoint and shows the new count; the input keeps focus and the URL `?q=` updates.
- [ ] **Step 2: Run** `cd web && npx vitest run src/utils.test.ts src/screens/Search.test.tsx` — expected: FAIL.
- [ ] **Step 3: Implement** types, api, utils, the page (styled with existing tokens, reduced-motion safe, keyboard operable, results as a list with `aria-live="polite"` count), the route, the Files toolbar button, and `Files.tsx` reading `path` from the URL for its first load (invalid or missing path falls back to the share root).
- [ ] **Step 4: Run** `cd web && npx tsc --noEmit && npx vitest run` — expected: all pass.
- [ ] **Step 5: Write failing e2e** `search.spec.ts` against a new `search` instance seeded in `prepare.mjs` with `Reports/budget-2023.csv`, `Notes/ideas.md` (contains "the quarterly budget review"), `photo.png`: sign in, open Search from Files, type `budg`, see both results, the content result shows a highlighted `budget`; filter `Docs`/`Sheets` narrows; clicking `ideas.md` lands in `/files?share=1&path=Notes` showing `ideas.md`; empty query shows Recent; "Rescan now" after adding a file through the API makes it appear.
- [ ] **Step 6: Run** `cd web && npm run build && npm run test:e2e` — expected: all pass.
- [ ] **Step 7: Commit** `git add web && git commit -m "feat(web): search page"`

---

### Task 5: Flutter search screen

**Files:**
- Create: `client/lib/screens/search_screen.dart`, `client/test/search_screen_test.dart`
- Modify: `client/lib/models/models.dart` (`SearchResult`, `SearchPage`, `IndexStatus`), `client/lib/services/hearth_api.dart` (`search`, `indexStatus`, `rescanIndex`), `client/lib/screens/files_screen.dart` (Search toolbar icon; open the returned result), `client/test/api_test.dart`, `client/test/files_screen_test.dart`

**Interfaces:**
- Produces: `class SearchResult { shareId, shareName, path, name, isDir, size, modifiedAt, kind, snippet }` with `fromJson`; `class SearchPage { results, hasMore }`; `class IndexStatus { files, scannedAt, scanning }`; `Future<SearchPage> HearthApi.search({String q = '', String type = 'all', String? after, int? shareId, int offset = 0})`; `Future<IndexStatus> HearthApi.indexStatus()`; `Future<IndexStatus> HearthApi.rescanIndex()`; `List<({String text, bool match})> highlightParts(String snippet)` in `services/format.dart`; `String? dateFilterToAfter(String filter, [DateTime? now])` there too. `SearchScreen({required HearthApi api})` pops with the tapped `SearchResult`; `FilesScreen` then switches to that share and opens the folder (the file's parent when it is a file).

- [ ] **Step 1: Write failing tests.** `api_test.dart`: `search sends the query, type, after, share and offset`, `search parses results and has_more`, `rescanIndex posts and parses status`. `format_test.dart`: `highlightParts` and `dateFilterToAfter` cases mirroring the web tests. `search_screen_test.dart` (fake adapter): shows Recent for an empty query; typing then waiting the debounce lists results with highlighted match text; chips change `type`; empty result state; error state with retry; "Show more" appends; tapping a result pops with it; Rescan now updates the footer. `files_screen_test.dart`: tapping the Search icon opens the screen; a returned folder result loads that folder.
- [ ] **Step 2: Run** `cd client && flutter test test/api_test.dart test/format_test.dart test/search_screen_test.dart test/files_screen_test.dart` — expected: FAIL.
- [ ] **Step 3: Implement** models, api, helpers, screen (existing theme, `StaggerIn`/reduced motion rules, debounce 300 ms via a `Timer`), and the Files wiring (`FilesScreen` gains `_openFromSearch(SearchResult r)` that selects the share by id, sets `_path`, reloads).
- [ ] **Step 4: Run** `cd client && flutter analyze && flutter test` — expected: no issues; all pass. Then `git checkout -- client/ios/Flutter client/macos/Flutter` to drop tool side effects.
- [ ] **Step 5: Commit** `git add client/lib client/test && git commit -m "feat(client): search screen"` (stage by path; never `git add client` — generated Pod files are untracked on purpose)

---

### Task 6: Docs and final verification

**Files:**
- Modify: `README.md` (short "Search" note), `docs/superpowers/specs/2026-12-16-roadmap-v2.md` (mark C1 done, list C2–C4)

- [ ] **Step 1: Run every suite** and record counts: `cd server && cargo test`; `cd web && npx vitest run && npm run build && npm run test:e2e`; `cd client && flutter analyze && flutter test`.
- [ ] **Step 2: Real-server check:** start the server on a temp data dir with a real share (a few real files, including a text file with a known phrase), `POST /index/rescan`, then `curl` `GET /search?q=<phrase prefix>` and the empty-query Recent list; confirm results and the snippet markers; edit a file on disk, rescan, confirm the change. Report what was and was not exercised.
- [ ] **Step 3: Commit** `git add README.md docs && git commit -m "docs: search"`
