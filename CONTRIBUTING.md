# Contributing to Pocket NAS

Thanks for taking the time to help. Pocket NAS is a small, early-stage project, so every bug report, doc fix and pull request makes a real difference.

This page covers how to report problems, suggest ideas and send code. If anything here is unclear, that is a bug in this page. Please open an issue.

## Contents

- [Ground rules](#ground-rules)
- [Ways to contribute](#ways-to-contribute)
- [Reporting a bug](#reporting-a-bug)
- [Suggesting a feature](#suggesting-a-feature)
- [Reporting a security problem](#reporting-a-security-problem)
- [Set up your machine](#set-up-your-machine)
- [Making a change](#making-a-change)
- [Opening a pull request](#opening-a-pull-request)
- [Code review](#code-review)
- [Project rules that matter](#project-rules-that-matter)
- [Style guide](#style-guide)
- [Commit messages](#commit-messages)
- [Licence](#licence)

## Ground rules

- Be kind. Everyone taking part must follow the [Code of Conduct](CODE_OF_CONDUCT.md).
- Search [existing issues](https://github.com/all3n2601/pocket-nas/issues) and pull requests before opening a new one.
- Keep each issue and pull request about one thing.
- For anything bigger than a small fix, **open an issue first** and agree on the approach. It saves you from writing code that cannot be merged.
- Never include real passwords, API keys, tokens, signing keys, Apple team IDs, or personal files and paths in an issue, a pull request, a log or a screenshot.

## Ways to contribute

You do not need to write code.

| You want to... | Do this |
|---|---|
| Report something broken | [Open a bug report](https://github.com/all3n2601/pocket-nas/issues/new?template=bug_report.yml) |
| Ask for a new feature | [Open a feature request](https://github.com/all3n2601/pocket-nas/issues/new?template=feature_request.yml) |
| Ask a question or get help | See [SUPPORT.md](SUPPORT.md) |
| Fix a typo or improve a doc | Send a pull request. No issue needed |
| Pick up some work | Look for issues labelled `good first issue` or `help wanted` |
| Report a vulnerability | Follow [SECURITY.md](SECURITY.md). Do **not** open a public issue |

## Reporting a bug

1. Check that you run the latest `main`, and that the problem is not already reported.
2. Use the [bug report form](https://github.com/all3n2601/pocket-nas/issues/new?template=bug_report.yml). It asks for what you need to include.
3. Give the exact steps to make it happen, what you expected and what happened instead.
4. Say which part is affected (server, web UI, phone or Mac app) plus your operating system and versions.
5. Add the server log lines around the problem. Run with `RUST_LOG=debug` for more detail. Remove anything private first.

A bug that someone else can reproduce in a few minutes usually gets fixed quickly.

## Suggesting a feature

Use the [feature request form](https://github.com/all3n2601/pocket-nas/issues/new?template=feature_request.yml). Start from the problem you have, not the solution you imagine. Please also check the [roadmap](docs/superpowers/specs/2026-12-16-roadmap-v2.md) and the [README](README.md) first, because the thing you want might already exist or be planned.

Pocket NAS has firm limits that shape what we accept. See [Project rules that matter](#project-rules-that-matter).

## Reporting a security problem

Do not file a public issue. Use GitHub's private reporting as described in [SECURITY.md](SECURITY.md).

## Set up your machine

You need:

| Tool | Needed for | Notes |
|---|---|---|
| [Rust](https://rustup.rs) (stable) | `server/` | Includes `cargo` |
| [Node.js](https://nodejs.org) 20 or newer | `web/` | Includes `npm` |
| [Flutter](https://flutter.dev) (stable, Dart 3.3 or newer) | `client/` | Only for the phone and Mac app |
| `ffmpeg` | optional | Only to try video conversion |

Fork the repository, then:

```bash
git clone https://github.com/<your-username>/pocket-nas
cd pocket-nas
git remote add upstream https://github.com/all3n2601/pocket-nas

# Web UI
cd web && npm install && npm run build

# Server (serves the built web UI)
cd ../server && cargo run
```

Open <http://127.0.0.1:8787> and finish setup. For day-to-day work on the web UI, run `npm run dev` inside `web`. It proxies `/api` to the server on `127.0.0.1:8787`.

The full guide, including the folder layout, test commands and tips, is in [docs/development.md](docs/development.md).

## Making a change

1. Sync your fork and create a branch from `main`:

   ```bash
   git fetch upstream
   git switch -c fix/short-description upstream/main
   ```

   Branch name prefixes we use: `feat/`, `fix/`, `docs/`, `test/`, `refactor/`, `chore/`.

2. Make the change. Keep it small and focused. Do not mix a refactor with a bug fix.
3. Add or update tests. A bug fix should come with a test that fails without the fix.
4. Run the checks for every part you touched:

   ```bash
   cd server && cargo test

   cd web
   npm run build        # type-check and bundle
   npm test             # unit tests (Vitest)
   npm run test:e2e     # end-to-end, only if you changed behaviour users can see

   cd client
   flutter analyze
   flutter test
   ```

   `npm run test:e2e` needs Chromium once: `npx playwright install chromium`.

5. Update the docs that your change touches (see the table below).
6. Commit using the [commit message format](#commit-messages).

### Which docs to update

| If you change... | Also update... |
|---|---|
| An HTTP route, JSON field or status code | [`API.md`](API.md). It is the contract that the server, web UI and app share |
| What a user can do, or a setting or environment variable | [`README.md`](README.md) |
| How to reach the server from outside the home network | [`docs/remote-access.md`](docs/remote-access.md) |
| How to build or ship the apps | [`RELEASING.md`](RELEASING.md) |
| Anything a user would notice | [`CHANGELOG.md`](CHANGELOG.md), under **Unreleased** |
| The marketing site claims | [`site/`](site), and keep every claim true to the code |

## Opening a pull request

1. Push your branch to your fork:

   ```bash
   git push -u origin fix/short-description
   ```

2. On GitHub, open a pull request against `all3n2601/pocket-nas` and the `main` branch.
3. Fill in the pull request template. It asks what changed, why, how you tested it and which docs you updated.
4. Link the issue it solves with `Fixes #123` so GitHub closes it when the pull request merges.
5. Include screenshots or a short recording for any change to the web UI or the app, in light and dark mode if it affects both.
6. Mark the pull request as a **draft** if it is not ready for review yet.
7. Wait for the automated checks (CI) to pass. If a check fails, open it, read the log and push a fix. A pull request with failing checks will not be merged.

A good pull request is:

- **Small.** Easy to review in one sitting. Split big work into steps.
- **Explained.** The description says why, not only what.
- **Tested.** New behaviour has tests and the existing suites still pass.
- **Documented.** Docs match the code.
- **Clean.** No unrelated reformatting, no debug output, no leftover files, no secrets.

## Code review

- A maintainer will review your pull request. This is a volunteer project, so please allow a few days before you ask for an update.
- Reviews are about the code, not about you. Expect questions and requests for changes. Reply to each comment, or push a fix and say so.
- Push follow-up commits to the same branch. Do not force-push over a review in progress unless asked.
- When the review is done and checks pass, a maintainer merges it. Pull requests are usually squash-merged, so the pull request title becomes the commit message. Write it in the [commit format](#commit-messages).

## Project rules that matter

These are the lines that protect users. A pull request that crosses them will not be accepted.

1. **The API contract is [`API.md`](API.md).** Paths, JSON field names and status codes do not change silently. If you must change one, update `API.md`, the server, the web UI and the app together. Do not add a second spelling of a field.
2. **Path safety is non-negotiable.** Every path from a client is normalised and checked against its share root before the server touches the disk. Never join a client path to a root by hand. Use the existing helpers in `server/src/paths.rs`.
3. **Deleting is never final.** Deletes move to the trash. Anything new that removes files must use the trash too.
4. **Nothing is hardcoded.** No drive letters, no built-in accounts or shares, no default passwords. A new install starts empty.
5. **No cloud, no tracking.** Do not add telemetry, analytics, third-party requests from the web UI or the site, or anything that makes the server call home. Features that talk to a third party, such as the assistant, must be opt-in and say clearly what is sent.
6. **Secrets stay on the server.** API keys and tokens are never sent back to clients and never logged. Session tokens are stored hashed.
7. **No secrets in git.** No keys, keystores, passwords, real Apple team IDs or personal data. See [`.gitignore`](.gitignore) and [RELEASING.md](RELEASING.md).
8. **Tests do not touch real disks.** Tests create their own temporary directories.

## Style guide

Follow what is already in the file you are editing. When in doubt, copy the nearby code.

**Rust (`server/`)**

- Use stable Rust, edition 2021.
- Return errors through the existing error type in `server/src/error.rs`. Avoid `unwrap()` and `expect()` outside tests.
- Add tests in the module, or in `server/tests/api.rs` for HTTP behaviour.
- Format only the lines you change. The tree is not yet fully `rustfmt`-clean, so please do not reformat whole files in a feature pull request.

**TypeScript and React (`web/`)**

- TypeScript is strict. `npm run build` must pass the type-check.
- Keep calls to the server in `web/src/api.ts`.
- Screens live in `web/src/screens`, each with its own stylesheet. Use the design tokens in `web/src/design/tokens.css`. Do not hardcode colours, and check light and dark mode.
- Put unit tests next to the code (`*.test.ts`). Put end-to-end tests in `web/e2e`.

**Dart and Flutter (`client/`)**

- `flutter analyze` must report no issues. The rules are in [`client/analysis_options.yaml`](client/analysis_options.yaml).
- Keep calls to the server in `client/lib/services/pocket_nas_api.dart`.
- Support both the phone layout and the wide desktop layout.

**Docs**

- Write for a person who has never seen the project. Short sentences. Plain words.
- Show the command, then explain it. Test every command you write.

**All files**

- UTF-8, LF line endings, a final newline, no trailing spaces. [`.editorconfig`](.editorconfig) sets this up for most editors.

## Commit messages

We use [Conventional Commits](https://www.conventionalcommits.org):

```
type(scope): short summary in the imperative mood
```

- **type**: `feat`, `fix`, `docs`, `test`, `refactor`, `perf`, `build`, `ci`, `chore`.
- **scope** (optional): `server`, `web`, `client`, `site`, `docs`.
- Keep the first line under about 70 characters. No full stop at the end.
- Add a body when the reason is not obvious. Explain why, not only what.

Examples from this repository:

```
feat(server): one-click Cloudflare quick tunnel
fix(client): share link mode, expiry validation and safe local file names
docs: remote access guide for Tailscale, Cloudflare and proxies
test(client): cover folder rename, conflicts and read-only shares
```

## Licence

Pocket NAS is released under the [MIT License](LICENSE). By contributing, you agree that your contribution is licensed under the same terms, and you confirm that you have the right to submit it.
