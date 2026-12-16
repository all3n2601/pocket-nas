# Housekeeping Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A "Tidy up" feature: storage overview, duplicates, large and old files, junk, and one-step cleanup into the trash, on the server, web and Flutter app.

**Architecture:** Index-backed SQL for everything except duplicates; a background two-stage hasher with a cache table for duplicates; a `clean` endpoint that reuses the normal delete path (jail + `trash::move_to_trash`). UIs are thin clients with a shared selection rule.

**Tech Stack:** Rust axum + rusqlite + sha2 (existing); React 19 + Vitest + Playwright; Flutter.

**Spec:** `docs/superpowers/specs/2026-12-16-housekeeping-design.md`

## Global Constraints

- No new dependency. Additive schema. Every cleanup goes through `paths::resolve_in_share` and `trash::move_to_trash`; nothing is deleted permanently.
- Duplicates: files of size ≥ 1024 only; stage 1 = SHA-256 of (size as 8 little-endian bytes, then the first 65,536 bytes); stage 2 = full SHA-256; read in 1 MiB chunks; no database lock while reading files; one scan at a time; at most 200 groups returned.
- Junk groups and their ids: `os-junk`, `temp`, `empty-files`, `empty-folders`; each lists at most 500 items and reports `truncated`.
- `clean`: 1 to 500 items per request, else `400`.
- `API.md` updated with the server change. Existing tests keep passing. Tests written first and seen failing. Commit by explicit path (generated Pod files under `client/` are untracked on purpose).

## Review Focus

- A zero-byte or tiny file is never offered as a duplicate; two files with the same size and same first 64 KiB but different tails are not grouped. (Task 2 tests `small_files_are_ignored`, `same_prefix_different_tail_is_not_a_duplicate`.)
- A file edited after it was hashed does not appear in a stale group. (Task 2 `changed_file_is_rehashed`.)
- `clean` with one bad item (missing, root, trash name, read-only share) still trashes the good ones and reports the bad. (Task 3 `partial_failure_still_trashes_the_rest`.)
- The UI never lets the owner select every copy in a duplicate group. (Task 4 and Task 5 selection tests.)
- Cleaning a folder reported empty that has since received a file must not lose the file (the move is a rename, which would trash the folder with its new contents; the clean refuses a non-empty folder from the `empty-folders` group). (Task 3 `empty_folder_that_filled_up_is_refused`.)

---

### Task 1: Summary, junk, and search sort

**Files:**
- Create: `server/src/housekeeping.rs`
- Modify: `server/src/lib.rs` (`mod housekeeping;`, routes), `server/src/search.rs` (`sort`, `min_size`), `API.md`
- Test: unit tests in `server/src/housekeeping.rs`; integration in `server/tests/api.rs`

**Interfaces:**
- Produces: `GET /api/v1/housekeeping/summary` → `{"files":N,"bytes":B,"by_kind":[{"kind","files","bytes"}],"shares":[{"share_id","share_name","files","bytes","folders":[{"name","files","bytes"}]}]}` (`by_kind` omits folders and is sorted by bytes desc; per share at most 8 top-level folders by bytes desc, `files` counted recursively). `GET /api/v1/housekeeping/junk` → `{"groups":[{"id","label","description","items":[{"share_id","share_name","path","name","is_dir","size"}],"total_bytes","truncated"}]}` (groups with no items are omitted). `fn junk_group(name: &str, is_dir: bool, size: u64) -> Option<&'static str>` returning `"os-junk"`, `"temp"` or `"empty-files"` (folders use the SQL empty test; `__MACOSX` folders are `os-junk`). `GET /api/v1/search` accepts `sort` (`modified` default, `oldest`, `size`; anything else `400`) and `min_size` (bytes, non-numeric `400`).

- [ ] **Step 1: Write failing tests.**
  - Unit `junk_group`: `.DS_Store`, `Thumbs.db`, `thumbs.db`, `desktop.ini`, `._photo.jpg` → `os-junk`; `__MACOSX` (dir) → `os-junk`; `~$report.docx`, `a.tmp`, `a.TEMP`, `video.part`, `x.partial`, `y.crdownload` → `temp`; `empty.txt` with size 0 → `empty-files`; `empty.txt` with size 5 → `None`; `.DS_Store` with size 0 → `os-junk` (not `empty-files`); `report.docx` → `None`; `tmp` (no extension) → `None`.
  - Integration (share with `a.jpg` 100 B, `b.mp4` 5,000 B, `Docs/c.txt` 10 B, `Docs/d.csv` 20 B, `Photos/e.png` 300 B, plus junk: `.DS_Store`, `Docs/~$c.docx`, `zero.txt` empty, `EmptyDir/`, `Docs/Nested/` empty): `summary_totals_and_kinds` (totals equal the sum of file sizes; `by_kind` sorted by bytes with kinds image/video/doc/sheet/other present and no `folder`), `summary_top_folders` (Docs, Photos with recursive counts and bytes; sorted by bytes), `junk_groups` (the four groups with the right items; `total_bytes`; empty groups omitted; an empty folder inside an empty folder lists only the innermost? No: both are empty only if the index holds nothing inside; `EmptyDir` and `Docs/Nested` listed, `Docs` not), `junk_truncates_at_500` (600 `.tmp` files → 500 items, `truncated` true, `total_bytes` still counts all 600), `search_sort_size` (empty `q`, `sort=size` → files largest first), `search_sort_oldest` (set mtimes; oldest first), `search_min_size` (`min_size=1000` → only `b.mp4`), `search_bad_sort_and_min_size_are_400`, and all three new endpoints require login (`401`).
- [ ] **Step 2: Run** `cd server && cargo test housekeeping` / `--test api -- summary_ junk_ search_sort search_min search_bad` — expected: FAIL.
- [ ] **Step 3: Implement.** Summary from `file_index` with `GROUP BY kind` and a top-level-folder expression (`substr(path, 1, instr(path || '/', '/') - 1)` for rows where `instr(path,'/') > 0`). Junk: select candidate rows with SQL `LIKE` prefilters on name, then confirm with `junk_group` in Rust; empty folders with `NOT EXISTS (SELECT 1 FROM file_index c WHERE c.share_id = i.share_id AND c.parent = i.path)`. In `search.rs` add `sort`/`min_size` to the query struct and SQL (`ORDER BY i.size DESC, i.modified_at DESC` / `i.modified_at ASC`); `sort=size` with no words returns files only unless `type=folder`.
- [ ] **Step 4: Update `API.md`** (new section "Housekeeping" with summary and junk; the two new search parameters).
- [ ] **Step 5: Run** `cd server && cargo test` — expected: all pass.
- [ ] **Step 6: Commit** `git add server API.md && git commit -m "feat(server): storage summary, junk finder, search sort"`

---

### Task 2: Duplicate finder

**Files:**
- Create: `server/src/dupes.rs`
- Modify: `server/src/db.rs` (table `file_hash`, helpers), `server/src/lib.rs` (`mod dupes;`, `AppState.dupes`, routes), `API.md`
- Test: unit tests in `server/src/dupes.rs`; integration in `server/tests/api.rs`

**Interfaces:**
- Produces: `POST /api/v1/housekeeping/duplicates/scan` → `202 {"scanning":true}` (also `202` with the same body when one is already running); `GET /api/v1/housekeeping/duplicates` → `{"scanning":bool,"done":N,"total":N,"scanned_at":"<rfc3339>|null","wasted_bytes":W,"groups":[{"size":B,"wasted":(n-1)*B,"files":[{"share_id","share_name","path","name","modified_at"}]}]}` (files in a group sorted newest first). Internal: `pub fn scan_blocking(state: &AppState) -> Result<(), ApiError>`; `fn partial_hash(path: &Path, size: u64) -> io::Result<String>`; `fn full_hash(path: &Path) -> io::Result<String>`; table `file_hash(share_id INTEGER, path TEXT, size INTEGER, modified_at TEXT, partial TEXT, full TEXT, PRIMARY KEY(share_id, path))`.

- [ ] **Step 1: Write failing tests.** Unit: `partial_hash_depends_on_size_and_first_64k` (same prefix + different size → different; identical → equal), `full_hash_sees_the_tail` (files equal for 100 KiB but different at byte 70,000 have equal partial and different full), `hashes_read_large_files_in_chunks` (3 MiB file hashes to the known value from an independent in-test SHA-256 of the same bytes). Integration helper `scan_dupes(server)`: `POST …/scan`, then poll `GET` until `scanning` is false (max 10 s). Tests: `finds_identical_files` (two 2 KiB copies in different folders → one group, `wasted` 2048, newest first), `three_copies_waste_two` , `across_shares` (copy in a second share), `same_size_different_content_is_not_a_duplicate`, `same_prefix_different_tail_is_not_a_duplicate` (100 KiB files differing at byte 70,000), `small_files_are_ignored` (1,023-byte identical files and zero-byte files), `changed_file_is_rehashed` (scan, edit one copy keeping its size, rescan index + dupes: the group disappears), `cache_is_reused` (second scan after no changes finishes with `done == total` and does not re-read: assert by making a copy unreadable? Instead assert via a counter exposed `dupes::hashed_files(state)` incrementing only on real hashing), `deleted_copy_leaves_no_group` (trash one copy via API, index rescan, dupes scan → no group), `scan_is_single_flight` (two quick `POST`s both `202`, only one run), `groups_sorted_by_wasted_space` and `at_most_200_groups`, `status_without_scan_is_empty` (`scanning` false, `scanned_at` null, no groups), `trash_folder_is_never_a_candidate`, `requires_login` (`401`).
- [ ] **Step 2: Run** `cd server && cargo test dupes` / `--test api -- finds_identical three_copies across_shares same_ small_files changed_file cache_is deleted_copy scan_is groups_ status_without trash_folder_is requires_login` — expected: FAIL.
- [ ] **Step 3: Implement** the table (additive, in the schema string), `AppState.dupes: Arc<dupes::DupesRuntime>` (`running: AtomicBool`, `done: AtomicU64`, `total: AtomicU64`, `scanned_at: Mutex<Option<String>>`, `hashed: AtomicU64`), the two-stage algorithm, the handlers (`scan` spawns `spawn_blocking(scan_blocking)` guarded by `running.compare_exchange`; clear `running` with a drop guard), and group building from `file_hash` joined with `file_index` and `shares` (only rows whose size and modified_at equal the index row's and whose `full` is not null). Build file lists with no lock held during hashing: read candidate rows in one `with_conn`, hash outside, write results in batches of 100.
- [ ] **Step 4: Update `API.md`** (duplicates endpoints, 1 KiB minimum, caching, verification meaning).
- [ ] **Step 5: Run** `cd server && cargo test` — expected: all pass.
- [ ] **Step 6: Commit** `git add server API.md && git commit -m "feat(server): duplicate finder"`

---

### Task 3: Clean up endpoint

**Files:**
- Modify: `server/src/housekeeping.rs` (`clean`), `server/src/lib.rs` (route), `server/src/index.rs` (`should_touch` allows `POST /api/v1/housekeeping/clean`), `API.md`
- Test: `server/tests/api.rs`, `server/src/index.rs` (`which_requests_touch_the_index`)

**Interfaces:**
- Consumes: `trash::move_to_trash`, `AppState::open_share`, `paths::resolve_in_share`.
- Produces: `POST /api/v1/housekeeping/clean` body `{"items":[{"share_id":1,"path":"a/b.txt"}]}` → `200 {"trashed":N,"failed":[{"share_id":1,"path":"…","error":"…"}]}`; `400` when `items` is empty or over 500. An item whose path is an empty-folder candidate is only trashed if it is still an empty directory on disk (checked with `read_dir`); a folder that has content is refused with error `"folder is not empty"` unless the item sets `"allow_non_empty": true` (not set by the UI for the empty-folders group).

- [ ] **Step 1: Write failing tests:** `clean_moves_items_to_trash_and_trash_lists_them` (two files; `/trash` shows both; originals gone), `restore_round_trip` (restore one via the existing endpoint, it returns), `clean_requires_login`, `empty_and_oversized_item_lists_are_400` (0 and 501), `read_only_share_item_fails_but_others_succeed` (second read-only share), `missing_path_is_reported`, `share_root_is_refused` (`path` `""`), `trash_folder_name_is_refused` (`.hearth-trash/x`), `traversal_is_refused` (`../x`), `partial_failure_still_trashes_the_rest` (good, missing, root, good → `trashed` 2, three? exactly the bad ones in `failed`), `empty_folder_that_filled_up_is_refused` (folder in the empty-folders group gets a file written before the clean; with `allow_non_empty` unset the item fails with `folder is not empty` and the file survives), `allow_non_empty_trashes_a_folder`, `duplicate_items_in_one_request_are_trashed_once` (same path twice → one trashed, second reported missing), `clean_refreshes_the_index` (after a clean, `/search` no longer lists the file once the index touch debounce passes: call `/index/rescan` and assert). Unit: add `(POST, "/api/v1/housekeeping/clean", 200)` to the `which_requests_touch_the_index` yes-list.
- [ ] **Step 2: Run** the new tests — expected: FAIL.
- [ ] **Step 3: Implement** the handler (loop; per-item errors captured with `ApiError`'s message; no early exit) and the route; extend `should_touch`.
- [ ] **Step 4: Update `API.md`.**
- [ ] **Step 5: Run** `cd server && cargo test` — expected: all pass.
- [ ] **Step 6: Commit** `git add server API.md && git commit -m "feat(server): clean up into the trash"`

---

### Task 4: Web "Tidy up" page

**Files:**
- Create: `web/src/screens/Housekeeping.tsx`, `web/src/screens/housekeeping.css`, `web/src/screens/housekeeping/selection.ts`, `web/src/screens/housekeeping/selection.test.ts`, `web/src/screens/Housekeeping.test.tsx`, `web/e2e/housekeeping.spec.ts`
- Modify: `web/src/types.ts`, `web/src/api.ts`, `web/src/routes.ts` (`/housekeeping`), `web/src/App.tsx`, `web/src/components/AppShell.tsx` (`/housekeeping` highlights Files), `web/src/screens/Files.tsx` (toolbar "Tidy up"), `web/e2e/paths.mjs`, `web/playwright.config.ts`, `web/e2e/prepare.mjs`

**Interfaces:**
- Consumes: the endpoints from Tasks 1 to 3 and `searchFiles` (extend its params with `sort?: string; minSize?: number; before?: string`).
- Produces (`types.ts`): `StorageSummary`, `JunkGroup`, `JunkItem`, `DuplicateReport`, `DuplicateGroup`, `CleanResult` shaped exactly like the server JSON. (`api.ts`): `getStorageSummary()`, `getJunk()`, `getDuplicates()`, `startDuplicateScan()`, `cleanItems(items: {share_id:number; path:string; allow_non_empty?:boolean}[])`. (`selection.ts`): `type Key = string` (`"<share_id>:<path>"`); `itemKey(share_id, path)`; `selectAllButNewest(groups: DuplicateGroup[]): Set<Key>` (keeps each group's first file, which the server sorts newest first); `groupsFullySelected(groups, selected): DuplicateGroup[]` (groups where every file is selected); `totalBytes(items: {size:number}[], keys, keyOf)`.

- [ ] **Step 1: Write failing unit tests.** `selection.test.ts`: `itemKey`, `selectAllButNewest` keeps exactly the first file of each group and nothing from single-file input, `groupsFullySelected` returns only groups with every file selected. `Housekeeping.test.tsx` (mock api as `Search.test.tsx` does): Overview shows total size, per-kind bars with names and sizes, top folders; Duplicates: "Find duplicates" calls `startDuplicateScan`, shows progress while `scanning`, then groups with wasted space; "Select all but the newest" ticks all but the first per group; a group with every file ticked shows a warning and disables "Move to trash"; Large files lists `searchFiles({sort:"size", minSize:104857600})` results; Old files uses `sort:"oldest"` with a `before` date (one year ago); Junk shows the groups with counts and sizes and "select group"; the action bar shows "Move N items (X) to trash", asks for confirmation, calls `cleanItems`, then shows "Moved N to the trash" with a "Open trash" link and refreshes the section; failed items are listed; errors show an alert; nothing selected hides the bar.
- [ ] **Step 2: Run** `cd web && npx vitest run src/screens/housekeeping src/screens/Housekeeping.test.tsx` — expected: FAIL.
- [ ] **Step 3: Implement** types, api, selection helpers, the page (tabs as buttons with `aria-pressed`/`role="tablist"`; lists reuse `FileIcon`, `formatBytes`, `timeAgo`; empty-folders junk items are sent without `allow_non_empty`), the route, shell highlight, Files toolbar button, CSS in the existing tokens (reduced-motion safe, mobile layout).
- [ ] **Step 4: Run** `cd web && npx tsc --noEmit && npx vitest run` — expected: all pass.
- [ ] **Step 5: e2e** `housekeeping.spec.ts` on a new `tidy` instance (port 8791) seeded by `prepare.mjs` with: two identical 5 KB files (`photos/a.bin`, `backup/a-copy.bin`), a unique 3 KB file, `.DS_Store`, `~$draft.docx`, an empty folder `old/empty/`. Flow: sign in; Files → "Tidy up"; Overview shows sizes; Duplicates tab → "Find duplicates" → group appears → "Select all but the newest" → "Move 1 item" confirm → notice; open Trash shows the file; Junk tab lists `.DS_Store`, `~$draft.docx`, `empty` folder → select all → move → gone. Console and page errors fail the test (401 at load allowed).
- [ ] **Step 6: Run** `cd web && npm run build && npm run test:e2e` — expected: all pass.
- [ ] **Step 7: Commit** `git add web && git commit -m "feat(web): tidy up page"`

---

### Task 5: Flutter housekeeping screen

**Files:**
- Create: `client/lib/screens/housekeeping_screen.dart`, `client/lib/services/selection.dart`, `client/test/housekeeping_screen_test.dart`, `client/test/selection_test.dart`
- Modify: `client/lib/models/models.dart`, `client/lib/services/hearth_api.dart`, `client/lib/screens/files_screen.dart` (toolbar icon), `client/test/api_test.dart`, `client/test/files_screen_test.dart`

**Interfaces:**
- Produces: models `StorageSummary`, `KindUsage`, `ShareUsage`, `FolderUsage`, `JunkGroup`, `JunkItem`, `DuplicateReport`, `DuplicateGroup`, `DuplicateFile`, `CleanResult` (`fromJson` matching the server JSON); `HearthApi.storageSummary()`, `junk()`, `duplicates()`, `startDuplicateScan()`, `cleanItems(List<({int shareId, String path, bool allowNonEmpty})>)`, and `search` gains `sort`, `minSize`, `before`; `services/selection.dart`: `String itemKey(int shareId, String path)`, `Set<String> selectAllButNewest(List<DuplicateGroup>)`, `List<DuplicateGroup> groupsFullySelected(List<DuplicateGroup>, Set<String>)`. `HousekeepingScreen({required HearthApi api})` with a `TabBar` (Overview, Duplicates, Large, Old, Junk).

- [ ] **Step 1: Write failing tests** mirroring Task 4: api tests for every method and the new search params; selection unit tests; screen tests (overview numbers; duplicate scan start/progress/groups; select-all-but-newest; fully-selected group disables the action with a warning; large and old lists send the right search params; junk groups; confirm dialog then `cleanItems`; result message and failed items; error state). Files screen test: the toolbar icon opens the screen.
- [ ] **Step 2: Run** `cd client && flutter test test/api_test.dart test/selection_test.dart test/housekeeping_screen_test.dart test/files_screen_test.dart` — expected: FAIL.
- [ ] **Step 3: Implement** models, api, selection, the screen (existing theme, `Pressable`, `confirmAction`, reduced-motion rules; poll the duplicate status every 2 s while `scanning`, with the timer cancelled in `dispose`), and the Files toolbar icon (`Icons.cleaning_services_outlined`, tooltip `Tidy up`).
- [ ] **Step 4: Run** `cd client && flutter analyze && flutter test` — expected: no issues; all pass. Then `git checkout -- client/ios/Flutter client/macos/Flutter`.
- [ ] **Step 5: Commit** `git add client/lib client/test && git commit -m "feat(client): tidy up screen"`

---

### Task 6: Docs and final verification

**Files:**
- Modify: `README.md` ("Tidy up" note), `docs/superpowers/specs/2026-12-16-roadmap-v2.md` (C2 built)

- [ ] **Step 1: Run every suite** and record counts: `cd server && cargo test`; `cd web && npx vitest run && npm run build && npm run test:e2e`; `cd client && flutter analyze && flutter test`.
- [ ] **Step 2: Real-server check:** run the real binary on a temp share seeded with duplicates (including a larger file), junk and an empty folder; exercise summary, junk, a duplicate scan to completion, and a clean through `curl`, then confirm the files are in `/trash` and restorable. Report what was not exercised.
- [ ] **Step 3: Commit** `git add README.md docs && git commit -m "docs: tidy up"`
