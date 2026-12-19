# Settings redesign — design

Date: 2026-12-19. Status: owner said the current Settings "looks bad" and, shown my proposal, "go with your proposal". Phase B of [roadmap v2](2026-12-16-roadmap-v2.md). The owner did not say what specifically looks bad, so the specifics below are my reading of the current page (screenshots at 1280 px and 390 px) and are my calls.

## Intent

Settings should feel like a calm, organised control panel (macOS/iOS Settings), not a pile of cards. It also needs room to grow: the AI assistant (key storage, per-folder access), sharing and users, and server status all land here later.

## What is wrong today (web)

- Four large tab cards across the top use a lot of height; on a phone they stack and fill about half the screen before any content shows.
- Content is small, narrow and floats in an otherwise empty page.
- Folder paths are truncated with an ellipsis, so the owner cannot tell what a share points at.
- Each folder is a separate card with a menu, a badge and a switch, which reads as busy.
- The Account tab holds only a name and a Sign out button. Nothing tells the owner which server they are on or whether it is healthy.
- The app (Flutter) has no Settings at all: Backup and Devices are bottom tabs, Sign out and the theme are in the app bar, and nothing shows the server or its folders.

## Goals

1. **Web.** A profile header (avatar, username, server address, Sign out), then a two-pane layout: a section list on the left and the section's content on the right. On a phone the section list becomes a compact horizontal strip and the content fills the width.
2. **Sections:** Folders, Phone backup, Devices, Appearance, Server.
   - **Folders:** one grouped list. Each row: icon, name, full path (wraps, never cut off), Online/Offline, an "Allow writes" switch, and a menu (Rename, Remove). "Add a folder" is a button in the section header that opens the existing form inline.
   - **Phone backup:** the same choices as today (share, folder inside it) as a tidy form with a short explanation of where photos land.
   - **Devices:** the existing sessions and phone-backup lists, restyled to match the grouped rows.
   - **Appearance:** Light or Dark, reflecting and changing the current theme.
   - **Server:** the address the browser is using, and the index status already served by `GET /api/v1/index/status` (files indexed, last updated, Rescan now).
3. **Flutter.** A real Settings tab that replaces the Devices tab: an account card (avatar, username, server address, Sign out), Appearance (theme), Folders (read-only list: name, path, online, writable), and Devices (the current content, inline). Theme and Sign out leave the app bar.
4. Behaviour of every existing action is unchanged; only its place and look change. Tests at every layer, written first.

## Non-goals

- New server endpoints or any server change. No managing folders from the app (add, rename, remove, toggle writes stay on the web). No new settings that need storage (AI keys, users, notifications). No change to the sign-in or Setup screens. No redesign of the rest of the app.

## Anti-goals

- Losing an action that exists today: every web Settings action (add, rename, remove folder, toggle writes, save backup target, sign a device out, sign out others, sign out) must still be reachable, with the same confirmations. Every Flutter Devices action too.
- A layout that breaks on a phone (no horizontal page scroll at 360 px, tap targets 44 px).
- Removing the Sign out button from a place the owner reaches it without a replacement.
- Text that disappears: no ellipsis on folder paths; long paths wrap.

## Constraints

- Web: React 19, Vite, existing design tokens in the shared CSS; no new dependency. Flutter: existing theme and widgets; no new dependency. Server untouched.
- Keep the visual language (warm accent, rounded cards, dark and light themes) so Settings still looks like the rest of Hearth.
- Accessibility: the section list is a tab list with tabpanel, arrow-key movement, visible focus; switches keep their labels.

## Approaches

1. **Chosen: two-pane Settings (section list + content) with a profile header; one component that becomes a strip on phones.** Familiar, scales to many sections, one code path for both widths (CSS decides).
2. One long scrolling page with all sections stacked: simple, but it grows unwieldy as sections are added and hides what exists.
3. Keep the tab cards and polish them: smallest change, but it keeps the height problem and the emptiness, which is what looks bad.

On phones I chose a horizontal strip rather than drilling into a separate screen: one section is visible at a time without extra navigation and without a second code path.

## Design notes (builder to refine)

- `Settings.tsx` becomes a shell (header, nav, panel) with each section in its own file under `web/src/screens/settings/` (`FoldersPanel`, `BackupPanel`, `AppearancePanel`, `ServerPanel`; `DevicesPanel` stays). Shared state (shares, error, notice) stays in the shell as today.
- Section id in the URL query (`/settings?section=devices`) so a section can be linked and survives refresh; default Folders.
- Grouped list styling: one card, rows separated by hairlines, a row is a flex line that wraps on narrow widths.
- Flutter: `SettingsScreen` replaces `DevicesScreen` as the fourth tab (label Settings, tune icon); the Devices content becomes a widget reused inside it. Server address is `api.baseUrl`; theme uses the existing toggle callback.

## Testing

- Web unit: section switching (click and arrow keys), default and `?section=` selection, each existing action still works (the current `Settings.test.tsx` cases move with their panels), paths are not truncated (no ellipsis class, full text present), profile header shows the server address, Appearance reflects and toggles the theme, Server panel shows index status and Rescan now.
- Web e2e: update the existing flow tests that use Settings (they must reach the same actions); add one at 390 px that checks there is no horizontal page scroll and the folder list is visible without scrolling past the section strip.
- Flutter widget tests: tab present and opens Settings, account card shows username and server, Sign out works, theme toggle works, folders listed with online and writable state, Devices actions unchanged (existing devices tests adapted).
- Visual check: screenshots of web at 1280 px and 390 px (light and dark) and the Flutter app in a real window.

## Left to the builder

Icons, spacing, exact copy, animation, and how the section strip scrolls on very narrow phones.
