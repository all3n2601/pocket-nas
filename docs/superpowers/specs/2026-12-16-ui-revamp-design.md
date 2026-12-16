# Hearth UI revamp — design

Date: 2026-12-16. Status: awaiting approval.

## Intent

Hearth is a home file server (Rust) with a web UI (React/Vite) and a phone/desktop app (Flutter). Both UIs share a "sky scenery + frosted glass + blue" look that feels generic. The owner wants a modern, polished product people would enjoy using every day, with **custom SVGs and animations**. Then every layer is tested.

## Goals

- One design language across web and Flutter: warm, calm, "hearth"-themed.
- Custom SVG work: animated flame logo, single-style icon set, file-type icons, empty-state illustrations, animated per-disk storage ring, backup progress ring.
- Motion: page/list transitions, press feedback, skeleton loaders, animated upload progress, theme-switch transition. All gated on `prefers-reduced-motion` (web) / `MediaQuery.disableAnimations` (Flutter).
- Light and dark themes, both first-class, designed (not inverted).
- Responsive web: usable at 360px phone width up to wide desktop. Keyboard-navigable, visible focus, AA contrast.
- Tests: server, web unit, web end-to-end against the real server, Flutter widget tests. All run green or failures are reported.

## Non-goals

- No API, database, or server behavior change. `API.md` stays the contract.
- No new features, screens, or routes. Same screens: Setup, Login, Home, Files, Photos (Library), Settings on web; Login, Home, Files, Backup on Flutter.
- No component kit, CSS framework, or animation library on web.
- No new Flutter packages for rendering SVG; art is drawn with `CustomPainter`.

## Anti-goals (failure even if it "works")

- Looks like a stock template or UI kit.
- Animation that blocks interaction, loops forever and burns battery, or ignores reduced-motion.
- Web and Flutter drifting into two different products.
- Regressing any existing behavior (auth redirects, resumable upload, backup).

## Constraints

- Existing stack stays: React 19 + Vite + TypeScript on web, Flutter on client. Server serves `web/dist`.
- Toolchain on this machine: node/npm, cargo, flutter all available.
- Baseline before changes: `cargo test` 5/5 pass; `npm run build` passes; `flutter analyze` clean; **`flutter test` already fails** (`pumpAndSettle timed out` — the always-running scenery cloud animation never settles). The revamp removes that animation; the test must pass afterward.
- Running `flutter pub get` regenerated `pubspec.lock`, `Podfile`s, and xcconfig files. These are tooling side effects, not part of the design; they will not be committed unless they are needed.

## Approaches considered

1. **Shared design language, rebuilt on both (chosen).** Tokens defined once in a spec table, implemented as CSS variables (web) and a `HearthTokens` class (Flutter). Web first, then Flutter. Trade-off: most work, no drift.
2. **Web only.** Fastest; phone app would look unrelated.
3. **Adopt a component kit (Tailwind/shadcn/Framer Motion).** Generic result, extra dependencies, conflicts with "custom SVG".

The user gave the outcome and left the how to me; approach 1 is my call.

## Design

**Palette (proposal, tune during build).** Dark: bg `#14110F`, surface `#1D1916`, raised `#26211D`, text `#F4EEE8`, muted `#A89C90`. Light: bg `#FAF6F1`, surface `#FFFFFF`, raised `#F3ECE4`, text `#2A211B`, muted `#7A6C60`. Accent ember `#FF7A3D` → gradient to `#FFB347`. Success `#4CB782`, danger `#E5584F`. Radius 12/16/24. Shadows are soft and warm, no backdrop blur.

**Type.** System UI stack on web (no font downloads, offline-friendly on a LAN server); tight tracking on headings, tabular numerals for sizes and percentages. Flutter uses platform default with matching weights.

**Layout (web).** Desktop: left rail (logo, Home/Files/Photos/Settings, theme toggle, user) + content. Phone width: bottom tab bar replaces the rail. Flutter keeps its bottom navigation, restyled.

**Screens.**
- Setup/Login: centered card, animated flame, staged field entrance, inline error shake.
- Home: greeting, app tiles, per-disk storage rings that animate from 0 to used on mount, share list.
- Files: breadcrumb, list/grid toggle, file-type icons, skeleton rows while loading, upload tray with progress rings, empty state illustration, row action menu.
- Photos: masonry-ish grid with fade-in thumbnails, lightbox with transitions.
- Settings: grouped sections, toggle switches, share management with disk picker.
- Flutter Backup: large progress ring, status text, last-run summary.

**Art.** All SVG authored by hand in a `art/` module (web: TSX components using `currentColor` and CSS variables so light/dark come free; Flutter: `CustomPainter` equivalents of logo, ring, and empty states). Icons: 24px grid, 1.75 stroke, round caps.

**Testing.**
- `cargo test` (existing 5).
- Web: Vitest + Testing Library for components (storage ring math, formatters, route guard, theme persistence, file list states, upload tray) with `fetch` mocked.
- Web e2e: Playwright against the real server on a temp `HEARTH_DATA_DIR` and temp share dir: setup → login → create share → upload → rename → delete → logout; at 390px and 1280px, light and dark, plus a reduced-motion run; screenshots reviewed by eye and checked for console errors.
- Flutter: fix existing test (no infinite animations); add widget tests for login validation, nav shell, backup screen states; golden-free to avoid flakiness.
- `flutter analyze` and `tsc --noEmit` clean.

## Order of work

1. Tokens + art module (web) + AppShell.
2. Screens one by one (Setup/Login → Home → Files → Photos → Settings), each with unit tests.
3. Playwright e2e + visual pass; fix bugs found.
4. Flutter tokens + painters + screens; widget tests.
5. Full test run, fix failures, report.

## Left to the builder

Exact hex values, easing curves, icon drawings, and component file split. Any bug found while testing gets fixed if it is in UI code; server bugs are reported first, not silently changed.

## Calls I made (not yours yet)

Ember/amber direction; dropping the scenery; left rail + bottom tab bar on web; no web fonts; Vitest + Playwright as the test tools; Flutter art via `CustomPainter` only.
