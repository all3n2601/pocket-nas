# Housekeeping — design

Date: 2026-12-16. Status: owner said "continue" after "just build it" (opted out of further questions). Phase C2 of [roadmap v2](2026-12-16-roadmap-v2.md); builds on the file index from [C1](2026-12-16-file-index-search-design.md).

## Intent

Help the owner tidy a growing library: see where the space goes, find duplicates, large and old files, and junk, and move what they pick to the recycle bin in one step. Everything is previewed first and everything cleaned goes to the 30-day trash, so a mistake is undoable.

## Goals

1. **Storage overview:** total files and bytes, bytes and counts by kind, and per share the biggest top-level folders.
2. **Duplicates:** groups of byte-identical files (size 1 KiB and up) with the space they waste. Found by hashing in the background, with progress.
3. **Large and old files:** the index search gains `sort` (`modified`, `oldest`, `size`) and `min_size`, so "largest files" and "oldest files" are search queries.
4. **Junk:** OS clutter (`.DS_Store`, `Thumbs.db`, `desktop.ini`, `._*`, `__MACOSX`), temporary and partial files (`~$*`, `*.tmp`, `*.temp`, `*.part`, `*.partial`, `*.crdownload`), zero-byte files, and empty folders.
5. **Clean up:** one request moves selected items into the trash, with per-item success or failure.
6. Web page and Flutter screen with the same sections; selection, preview, confirmation. Tests at every layer, written first.

## Non-goals

- Deleting permanently (the trash and its 30-day retention already exist). Similar-image detection. Automatic or scheduled cleaning. Cleaning inside the trash. AI suggestions (phase E builds on this).

## Anti-goals

- Anything that loses data silently: no cleanup without an explicit selection, every item goes through the same jail and trash code as a normal delete, and a failure on one item never aborts or hides the others.
- A duplicates view that lets the owner delete every copy: the UI refuses a selection that removes all files of a group.
- Hashing that stalls the server: it holds no database lock while reading files, reads in chunks, and runs once at a time.
- A stale answer presented as current: a cached hash is used only while the file's size and modified time still match the index.
- Cleaning the trash folder, symlink targets, or anything outside a share.

## Constraints

- No new dependency (sha2 is already used). Additive schema only. Windows is the main host.
- All results come from the index, so they are as fresh as the index (about 10 minutes, or seconds after a Hearth change; "Rescan now" exists).
- `API.md` is updated with the change. Existing tests keep passing.

## Approaches

1. **Chosen: index-backed queries + a background hasher with a cache table.** Storage, junk, large and old files are plain SQL over the index; only duplicates need file reads, and those are bounded by size-grouping and a two-stage hash.
2. Walk the disk per request: simple, but every view re-reads the whole library.
3. Hash every file at scan time: wasteful for the vast majority of files that have a unique size.

## Design

- **Duplicates.** Candidates are index files with size ≥ 1024 whose size is shared by at least one other file (any share). Stage 1: SHA-256 of the size plus the first 64 KiB. Stage 2: full SHA-256, only for files whose (size, stage 1) group has more than one file. Cache in `file_hash(share_id, path, size, modified_at, partial, full)`; a row counts only while size and modified time equal the index's. Rows of vanished files are dropped when a scan finishes. One scan at a time; `POST …/duplicates/scan` starts it (`202`) or reports it already running; progress is `done/total` stage-1 plus stage-2 files. `GET …/duplicates` returns verified groups only (identical full hash and still-current rows), largest wasted space first, at most 200 groups.
- **Junk groups** (`GET …/junk`): `os-junk`, `temp`, `empty-files`, `empty-folders`; each lists up to 500 items with `truncated`. A folder is empty when the index holds nothing inside it. A zero-byte file already in `os-junk` or `temp` is not repeated.
- **Search additions.** `sort=modified|oldest|size` (invalid → `400`), `min_size=<bytes>`; with `sort=size` and no query the list is files only, largest first.
- **Clean** (`POST …/clean`, `{"items":[{"share_id","path"}]}`, 1 to 500 items, else `400`): for each item open the share writable, resolve through the path jail (share root refused), and move to trash with `trash::move_to_trash`. Response `{"trashed":N,"failed":[{"share_id","path","error"}]}`; the index is touched so results refresh.
- **Web.** `/housekeeping` ("Tidy up", button in the Files toolbar): sections Overview, Duplicates, Large files, Old files, Junk. Lists with checkboxes, "Select all but the newest" per duplicate group and overall, a sticky bar "Move N items (X) to trash" with confirmation, results notice with a link to the Trash.
- **Flutter.** `HousekeepingScreen` (icon in the Files toolbar) with the same sections as tabs, selection, confirmation.

## Testing

- Server unit: junk name matching, hash staging and cache invalidation, group building. Integration: summary numbers, junk groups with a mixed tree, empty-folder detection, search `sort`/`min_size`, duplicates end to end (identical, same-size-different-content, same-prefix-different-tail, three copies, across shares, cache reuse, file changed after hashing, small files ignored), clean (moves to trash and shows in `/trash`, restore round trip, read-only share, offline share, missing path, root refused, reserved trash name refused, over 500 items, partial failure, auth).
- Web: Vitest per section and selection rules (cannot select a whole duplicate group); Playwright against the real server with seeded duplicates and junk.
- Flutter: widget tests for each section and the selection rule with the fake adapter.

## Left to the builder

Exact SQL, module layout (`housekeeping.rs`, `dupes.rs`), icon drawings, copy, chart styling, and how the Flutter tabs are laid out.
