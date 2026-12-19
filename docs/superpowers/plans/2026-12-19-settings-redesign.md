# Settings redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the card-tab Settings page with a profile header plus a two-pane section layout on the web, and give the Flutter app a real Settings tab (account, appearance, folders, devices).

**Architecture:** `Settings.tsx` becomes a thin shell (header, nav, alerts, panel); each section is its own panel file that owns its API calls and reports through `onNotice`/`onError`. The section list is one component that CSS turns into a left column on desktop and a horizontal strip on phones. In Flutter, the Devices tab becomes a Settings tab; the Devices list is extracted into a reusable section widget. No server change.

**Tech Stack:** React 19, Vite, Vitest + Testing Library, Playwright; Flutter (Material 3, existing `HearthPalette`), `flutter_test` with the Dio fake adapter (`Harness`, `json`, `FakeResponse` in `client/test/support/fakes.dart`).

**Spec:** `docs/superpowers/specs/2026-12-19-settings-redesign-design.md`

## Global Constraints

- Server untouched; no new endpoints. No new dependency on web or Flutter.
- Keep every existing action and its confirmation: add, rename, remove folder; toggle "Allow writes"; save backup target; sign a device out; sign out all others; sign out.
- Keep existing accessible names so e2e keeps working: switch `Allow writes for {share name}`, button `Sign out of Hearth`, tab named `Devices`, device button `Sign out {device name}`, `Add a folder`.
- Folder paths are never truncated with an ellipsis; they wrap (`overflow-wrap: anywhere`).
- No horizontal page scroll at 360 px; tap targets at least 44 px.
- Section ids, exactly: `folders`, `backup`, `devices`, `appearance`, `server`. Default `folders`. URL form `/settings?section=<id>`.
- Section labels, exactly, in order: Folders, Phone backup, Devices, Appearance, Server.
- Flutter bottom bar order: Home, Files, Backup, Settings (Settings replaces Devices; label `Settings`, icon `Icons.tune_outlined` / `Icons.tune`).
- Commit by explicit path (never `git add client`); after any Flutter run revert `git checkout -- client/ios/Flutter client/macos/Flutter client/macos/Runner.xcodeproj client/macos/Runner.xcworkspace`. Commits end with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Review Focus

1. A folder path of one long unbroken token (deep Windows path, 150+ characters) at 360 px wraps inside its row with no horizontal page scroll. (Task 2)
2. `/settings?section=nonsense` (or an empty value) opens Folders and does not throw. (Task 1)
3. No folders yet: Folders shows an empty state with the Add a folder button, and Phone backup says to add a folder first and disables Save. An offline folder shows Offline and its switch still works. (Tasks 2, 3)
4. The index status request fails or is slow: the Server panel shows an inline error and keeps the address; "Rescan now" is disabled while scanning and cannot be double-fired. (Task 4)
5. Flutter: the folder list fails to load: the error shows in that section only; account card, Sign out, theme and Devices still work. Sign out when the server errors still signs out locally (existing behaviour, keep its test). (Task 6)

---

### Task 1: Settings shell, section nav, profile header (web)

**Files:**
- Create: `web/src/screens/settings/sections.ts`, `web/src/screens/settings/SettingsNav.tsx`, `web/src/screens/settings/ProfileHeader.tsx`
- Create (moved, not rewritten): `web/src/screens/settings/FoldersPanel.tsx`, `web/src/screens/settings/BackupPanel.tsx` — cut the existing shares and backup JSX and handlers out of `Settings.tsx` unchanged in behaviour (restyle is Tasks 2–3)
- Modify: `web/src/screens/Settings.tsx`, `web/src/screens/settings.css`
- Test: `web/src/screens/Settings.test.tsx`, `web/src/screens/settings/SettingsNav.test.tsx`, `web/src/screens/settings/sections.test.ts`

**Interfaces:**
- Produces (`sections.ts`):
  - `export type SectionId = "folders" | "backup" | "devices" | "appearance" | "server"`
  - `export const SECTIONS: { id: SectionId; label: string; icon: IconName }[]` in the exact order and labels above
  - `export function parseSection(search: string): SectionId` — reads `section` from a query string; unknown or missing → `"folders"`
- Produces (`SettingsNav.tsx`): `SettingsNav({ active, onChange }: { active: SectionId; onChange: (id: SectionId) => void })` — `role="tablist"`, `aria-orientation="vertical"`, one `role="tab"` per section (`id="st-tab-<id>"`, `aria-selected`, `aria-controls="st-panel-<id>"`, roving `tabIndex`). ArrowDown/ArrowRight go next and ArrowUp/ArrowLeft previous, both wrapping; Home and End jump; moving focus also selects.
- Produces (`ProfileHeader.tsx`): `ProfileHeader({ username, origin, onSignOut }: { username: string; origin: string; onSignOut: () => void })` — avatar with the first letter, username, `Signed in at {origin}`, button named `Sign out of Hearth`.
- Produces: `FoldersPanel({ shares, onChanged, onNotice, onError })` and `BackupPanel({ shares, onNotice, onError })` with `shares: Share[]`, `onChanged: () => Promise<void>` (the shell reloads shares), `onNotice/onError: (message: string) => void`. `BackupPanel` loads its own target with `getBackupSettings()`.
- The shell renders `<div role="tabpanel" id="st-panel-<id>" aria-labelledby="st-tab-<id>">` around the active panel, keeps `error`/`notice` alerts (same markup as today), and the existing `AppShell` wrapper. The Account tab is removed; sign out lives in the header.

- [ ] **Step 1: Write failing tests.** `sections.test.ts`: `parseSection("?section=devices") === "devices"`, `parseSection("?section=nope") === "folders"`, `parseSection("") === "folders"`, `parseSection("?section=") === "folders"`, `SECTIONS.map(s => s.label)` equals the five labels. `SettingsNav.test.tsx`: renders five tabs with the active one `aria-selected`; ArrowDown on Folders selects Phone backup; ArrowUp on Folders wraps to Server; End selects Server; Home selects Folders; calls `onChange` with the id. In `Settings.test.tsx`: replace "signs out from the account tab" with "signs out from the header" (button `Sign out of Hearth`, no tab click); add "opens the section named in the URL" (set `window.history.replaceState(null, "", "/settings?section=devices")`, expect `This device`), "falls back to Folders for an unknown section", "shows the server address in the header" (`Signed in at ` + `window.location.origin`), and "changing section updates the URL without reloading" (`window.location.search` becomes `?section=backup`). Existing share and backup tests keep their assertions (they now run against the moved panels; the Devices tab test stays).
- [ ] **Step 2: Run** `cd web && npx vitest run src/screens/Settings.test.tsx src/screens/settings` — expected FAIL (missing modules / old Account tab).
- [ ] **Step 3: Implement** `sections.ts`, `SettingsNav.tsx`, `ProfileHeader.tsx`, move the folder and backup JSX/handlers into `FoldersPanel.tsx` and `BackupPanel.tsx`, and rewrite `Settings.tsx` as the shell. Section changes use `window.history.replaceState` (no new history entry, no route change) and local state initialised from `parseSection(window.location.search)`. Layout CSS in `settings.css`: `.st-layout` as a two-column grid (nav 220 px, content flexible, max content width 760 px) above 760 px; at or below 760 px the nav is a horizontally scrollable strip (`overflow-x: auto`, no wrap) above the content. Remove the `.st-tabs`, `.st-tab*` rules.
- [ ] **Step 4: Run** the same command and `npx tsc --noEmit` — expected PASS.
- [ ] **Step 5: Commit** `git add web/src/screens && git commit -m "feat(web): settings shell with section list and profile header"`.

### Task 2: Folders panel as a grouped list (web)

**Files:**
- Modify: `web/src/screens/settings/FoldersPanel.tsx`, `web/src/screens/settings.css`
- Test: `web/src/screens/settings/FoldersPanel.test.tsx` (move the share tests out of `Settings.test.tsx`: toggle writes, remove with confirmation, rename, add)

**Interfaces:**
- Consumes: `FoldersPanel({ shares, onChanged, onNotice, onError })` from Task 1.
- Produces: row class `.st-folder` (one per share) inside one grouped card `.st-group`; `.st-folder-path` for the path text.

- [ ] **Step 1: Write failing tests** in `FoldersPanel.test.tsx` (mock `../../api`): rows render name and the full path text (`getByText("D:/a/very/long/path")` exists, element has no `title`-only truncation and its class is `st-folder-path`); a 160-character unbroken path renders in full; Online and Offline chips by `share.online`; switch `Allow writes for Media` calls `patchShare(1, { writable: false })` then `onChanged`; the menu `Actions for Media` offers Rename and Remove, Remove asks `Remove Media? Files stay on the disk.` before `deleteShare(1)`; rename saves via `patchShare(1, { name })`; header button `Add a folder` opens the form (Name, Folder, Read only switch) and submitting calls `postShare({ name, path, writable })`, closes the form and calls `onNotice("Share added.")`; with `shares=[]` it shows an empty state sentence and the `Add a folder` button; an API failure calls `onError` with the server message.
- [ ] **Step 2: Run** `npx vitest run src/screens/settings/FoldersPanel.test.tsx` — expected FAIL.
- [ ] **Step 3: Implement** the grouped list: section header (title `Folders`, one line of help text, `Add a folder` button on the right), one `.st-group` card of `.st-folder` rows (icon, name, wrapping path, chip, labelled switch, menu). Row click on the name still opens `/files?share=<id>` via `navigate`. CSS: path `overflow-wrap: anywhere`, no `text-overflow`; at ≤ 560 px chip and switch drop to a second line inside the row.
- [ ] **Step 4: Run** the file's tests, then `npx vitest run src/screens` — expected PASS.
- [ ] **Step 5: Commit** `git add web/src/screens && git commit -m "feat(web): folders as a grouped list with full paths"`.

### Task 3: Phone backup panel (web)

**Files:**
- Modify: `web/src/screens/settings/BackupPanel.tsx`, `web/src/screens/settings.css`
- Test: `web/src/screens/settings/BackupPanel.test.tsx` (move the two backup tests from `Settings.test.tsx`)

**Interfaces:** Consumes `BackupPanel({ shares, onNotice, onError })` from Task 1.

- [ ] **Step 1: Write failing tests:** saves the target (`putBackupSettings({ share_id: 1, folder: "Camera" })`, `onNotice("Backup target saved.")`); with no share chosen shows `Choose a share for phone backup.` via `onError`; with `shares=[]` shows `Add a folder first, then choose where photos go.` and the Save button is disabled; the summary line reads `New photos land in Media / Camera.` and updates as the share or folder changes; `getBackupSettings` rejecting calls `onError`.
- [ ] **Step 2: Run** `npx vitest run src/screens/settings/BackupPanel.test.tsx` — expected FAIL.
- [ ] **Step 3: Implement** the panel as a grouped form: header with help text, a "Save photos to" choice (the existing pill buttons for shares) and "Folder inside that share" input in one `.st-group`, Save button below.
- [ ] **Step 4: Run** `npx vitest run src/screens` — expected PASS.
- [ ] **Step 5: Commit** `git add web/src/screens && git commit -m "feat(web): phone backup panel"`.

### Task 4: Appearance and Server panels (web)

**Files:**
- Create: `web/src/screens/settings/AppearancePanel.tsx`, `web/src/screens/settings/ServerPanel.tsx`
- Modify: `web/src/screens/Settings.tsx` (render the two panels), `web/src/screens/settings.css`
- Test: `web/src/screens/settings/AppearancePanel.test.tsx`, `web/src/screens/settings/ServerPanel.test.tsx`

**Interfaces:**
- Consumes: `useShell()` from `web/src/components/ShellContext` (`theme`, `onToggleTheme`); `getIndexStatus(): Promise<IndexStatus>` and `rescanIndex()` from `web/src/api.ts`.
- Produces: `AppearancePanel()` (no props) — two choices, `Light` and `Dark`, as `role="radio"` buttons in a `role="radiogroup"` named `Theme`; the current one is `aria-checked`; choosing the other calls `onToggleTheme` once, choosing the current one does nothing. `ServerPanel({ onError }: { onError: (message: string) => void })` — shows `window.location.origin`, then `Indexed {files} files` and `Updated {timeAgo}` (or `Not scanned yet`), and a `Rescan now` button.

- [ ] **Step 1: Write failing tests.** Appearance: with `theme: "dark"` Dark is checked; clicking Light calls `onToggleTheme` once; clicking Dark does not. Server: shows the origin; shows `Indexed 1,204 files` from the mocked status; `Rescan now` calls `rescanIndex` and updates the numbers; while the rescan promise is pending the button is disabled and a second click does not call it again; when `getIndexStatus` rejects the origin is still shown and an inline `Could not load the index status.` appears (and `onError` is not used for it); `scanning: true` from the server shows `Scanning…` and disables the button.
- [ ] **Step 2: Run** `npx vitest run src/screens/settings/AppearancePanel.test.tsx src/screens/settings/ServerPanel.test.tsx` — expected FAIL.
- [ ] **Step 3: Implement** both panels in the grouped-row style; number formatting with `toLocaleString`; `timeAgo` from `../../utils`.
- [ ] **Step 4: Run** `npx vitest run src/screens && npx tsc --noEmit` — expected PASS.
- [ ] **Step 5: Commit** `git add web/src/screens && git commit -m "feat(web): appearance and server settings panels"`.

### Task 5: Devices restyle, responsive polish, e2e (web)

**Files:**
- Modify: `web/src/screens/settings/DevicesPanel.tsx` (markup only if needed), `web/src/screens/settings.css`, `web/e2e/responsive.spec.ts`, `web/e2e/flow.spec.ts`, `web/e2e/safety.spec.ts`
- Test: existing `DevicesPanel.test.tsx` must keep passing unchanged.

- [ ] **Step 1: Update e2e first.** In `responsive.spec.ts` change the `/settings` ready selector from `.st-share` to `.st-folder`. Add a test at 390 px: open `/settings`, expect `document.documentElement.scrollWidth <= innerWidth`, expect the section strip tab `Devices` and the first `.st-folder` both in the viewport without scrolling, switch to every section by tab and assert no horizontal scroll in each. In `flow.spec.ts` the write-switch test must keep passing as is. In `safety.spec.ts` the Devices test must keep passing as is.
- [ ] **Step 2: Run** `cd web && npx playwright test responsive` — expected FAIL until Task 1–4 styles are in place and the selector matches (or PASS if earlier tasks already satisfy it; then continue).
- [ ] **Step 3: Restyle Devices** rows to the same grouped-row look (`.st-group`, hairline separators, 44 px tap targets) without changing its markup contract; check dark and light tokens.
- [ ] **Step 4: Run** `npx vitest run && npm run e2e` (the repo's full Playwright script) — expected all PASS.
- [ ] **Step 5: Screenshot check** at 1280 px light and 390 px dark for each of the five sections (Playwright `page.screenshot` into the e2e work dir); open them and fix anything cramped, clipped, or unstyled. Commit `git add web && git commit -m "feat(web): settings polish and e2e"`.

### Task 6: Flutter Settings tab

**Files:**
- Modify: `client/lib/screens/devices_screen.dart` (extract), `client/lib/screens/home_shell.dart`
- Create: `client/lib/screens/settings_screen.dart`
- Test: `client/test/settings_screen_test.dart`, `client/test/devices_screen_test.dart` (retargeted), `client/test/home_shell_test.dart`

**Interfaces:**
- Produces: `DevicesSection({ required HearthApi api, required bool active })` — the current Devices content as a non-scrolling `Column` (same loading, errors, confirm dialogs, snackbars, reload when `active` turns true); the old `DevicesScreen` class is removed.
- Produces: `SettingsScreen({ required HearthApi api, required String username, required bool dark, required VoidCallback onToggleTheme, required VoidCallback onSignOut, required bool signingOut, required bool active })` — a `RefreshIndicator` + `ListView` with: account card (avatar initial, `username`, server address from `api.baseUrl`, `Sign out` button that shows a spinner while `signingOut`), `Appearance` (a `SwitchListTile` titled `Dark mode`), `Folders` (from `api.listShares()`: name, full path wrapping, `Online`/`Offline` chip, `Read only`/`Can edit` text), `Devices` (`DevicesSection`). Pull to refresh reloads folders.
- `HomeShell`: pages become Home, Files, Backup, Settings; the app bar loses the theme and Sign out actions; `_logout` and the session-ended handling stay; the fourth destination is `Settings`.

- [ ] **Step 1: Write failing tests.** `settings_screen_test.dart` (Harness with `GET /api/v1/shares`, `/sessions`, `/backup/devices`): shows username and the server address; `Sign out` calls `onSignOut`; with `signingOut: true` the button is replaced by a spinner and is not tappable; the `Dark mode` switch reflects `dark` and tapping calls `onToggleTheme`; folders list shows name, a 160-character path in full (no overflow exception at phone width), `Online`/`Offline` and `Can edit`/`Read only`; empty list shows `No folders yet. Add one from the web page.`; when `GET /api/v1/shares` fails the error text shows in the Folders section while `Sign out`, the switch and the Devices section still render. `devices_screen_test.dart`: pump `DevicesSection` inside a `SingleChildScrollView` and keep every existing assertion (sign out with confirm, cancel, sign out all with count, hidden when only one, phone backups, empty, skeletons, failed load, long name no overflow, reload when `active` flips). `home_shell_test.dart`: destination `Devices` → `Settings`; "there are four destinations" lists Home, Files, Backup, Settings; sign-out tests first open the Settings tab, then tap `Sign out`; the theme test taps the `Dark mode` switch in Settings and expects `['theme']`; session-ended tests unchanged.
- [ ] **Step 2: Run** `cd client && flutter test test/settings_screen_test.dart test/devices_screen_test.dart test/home_shell_test.dart` — expected FAIL.
- [ ] **Step 3: Implement** `DevicesSection`, `SettingsScreen`, and the `HomeShell` changes. Reuse `HearthPalette`, the existing `_Card` look, `confirmAction`, and the existing row/chip helpers (move shared ones to a small private-to-library file only if both screens need them).
- [ ] **Step 4: Run** `flutter test && flutter analyze` — expected all PASS, analyze clean.
- [ ] **Step 5: Commit** `git add client/lib client/test && git commit -m "feat(client): settings tab with account, appearance, folders and devices"`, then `git checkout -- client/ios/Flutter client/macos/Flutter client/macos/Runner.xcodeproj client/macos/Runner.xcworkspace`.

### Task 7: Docs and real-window check

**Files:**
- Modify: `docs/superpowers/specs/2026-12-16-roadmap-v2.md` (mark B built), `README.md` (one short Settings note if the README lists screens)

- [ ] **Step 1: Run everything:** `cd server && cargo test` (unchanged), `cd web && npx vitest run && npx tsc --noEmit && npm run e2e`, `cd client && flutter test && flutter analyze`. Expected: all pass; report the counts.
- [ ] **Step 2: Real checks.** Start a scratch server (`HEARTH_BIND=127.0.0.1:<port>`, `HEARTH_DATA_DIR=<scratchpad dir>`), open `/settings` in the browser at 1280 px and 390 px, light and dark, and the Flutter macOS app against it; look at each screenshot. Fix and re-run anything that looks wrong before continuing.
- [ ] **Step 3: Commit** `git add docs README.md && git commit -m "docs: settings redesign built"`.
