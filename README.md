<p align="center">
  <img src="docs/assets/hero.svg" alt="Pocket NAS, a home file server that runs on your own computer" width="100%">
</p>

<p align="center">
  <a href="https://github.com/all3n2601/pocket-nas/actions/workflows/ci.yml"><img src="https://github.com/all3n2601/pocket-nas/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
  <a href="CONTRIBUTING.md"><img src="https://img.shields.io/badge/PRs-welcome-brightgreen.svg" alt="Pull requests welcome"></a>
  <a href="CODE_OF_CONDUCT.md"><img src="https://img.shields.io/badge/code%20of%20conduct-Contributor%20Covenant-purple.svg" alt="Code of conduct"></a>
</p>

**Pocket NAS** (formerly Hearth) is your own private cloud at home. It turns a computer you already own into a place to keep your files, photos and videos, and lets your phone and other computers open them over your home Wi-Fi. Your files stay on your own computer. You do not need an account with any company to use it.

(A "NAS" is a "network attached storage" box: a small file server that lives on your home network. Pocket NAS gives you that without buying one.)

Pocket NAS is free and open source (MIT license). It is early-stage software: version 0.1.0 is the first release.

<p align="center">
  <img src="docs/assets/promise.svg" alt="Stays on your network, no cloud, and you choose what is shared" width="100%">
</p>

**On this page:** [What can I do with it?](#what-can-i-do-with-it) · [Get it](#get-it) · [Put it on your phone](#put-it-on-your-phone) · [Is it safe?](#is-it-safe) · [Use it away from home](#use-it-away-from-home) · [Something went wrong?](#something-went-wrong) · [Features in detail](#features-in-detail) · [For developers](#for-developers)

## What can I do with it?

- Open the files on your computer from your phone, or from another computer, without copying them around.
- Back up the photos from your phone to your own computer, automatically. Photos that are already there are skipped.
- Watch your videos on your phone or in a browser. You can skip ahead without downloading the whole file first.
- Find a file by its name, or by words inside a text file.
- Clean up space. **Tidy up** finds duplicate files, very large files, old files and junk. **Space map** shows where your space goes as a picture of bubbles.
- Send someone a link to a file or folder. You can add a password and an expiry date.
- Undo a delete. Deleted files go to a trash and stay there for 30 days.
- Optional: ask an AI assistant to find or organise files, or let an AI agent work with them. Both are off until you turn them on.

More detail on each of these is in [Features in detail](#features-in-detail).

## Get it

Pocket NAS has two parts:

- The **server** runs on the computer that holds your files. You need one. It is the part that does the work.
- The **app** runs on your phone (or Mac) and talks to the server. It is optional. You can use any web browser instead.

Start with the server. Pick your computer.

All downloads are on the [Releases page](https://github.com/all3n2601/pocket-nas/releases). Open the newest release and look under **Assets**. [docs/downloads.md](docs/downloads.md) says which file to pick and what each warning means.

### Windows 10 or 11

1. Download the file ending `-windows-x64.exe` (its name starts with `pocket-nas-setup`).
2. Open it. Windows may show **"Windows protected your PC"**. This happens because the file is not code-signed yet (signing costs money, and this is a free project). If you got the file from the Releases page, choose **More info**, then **Run anyway**.
3. The installer asks for administrator permission. It installs into Program Files. It offers two optional boxes: start Pocket NAS when you sign in, and let your home network reach it through the Windows firewall. Tick the second one if you want to use your phone.
4. Open **Start Pocket NAS** from the Start menu. Leave it running while you use Pocket NAS.
5. In a browser on the same computer, open <http://127.0.0.1:8787>. (Start menu also has "Open Pocket NAS in browser".)
6. Follow the setup screen. It asks you to create your account and choose which folders or disks to share. Nothing is shared until you do.

### Mac

The Mac server has no installer yet. It needs one short step in Terminal (the app where you type commands).

1. Download the file ending `-macos-universal.tar.gz` (name starts with `pocket-nas-server`). It works on both Apple Silicon and Intel Macs.
2. Double-click it to unpack it. You get a folder.
3. Open Terminal, go to that folder, and run these two commands. The first clears the "downloaded from the internet" mark. The second starts the server.

   ```bash
   xattr -d com.apple.quarantine ./pocket-nas-server
   ./pocket-nas-server
   ```

4. A small icon appears in the menu bar at the top of the screen. Open <http://127.0.0.1:8787> in your browser and follow the setup screen.

There is also a Mac **app** (a `.dmg` file). It is not the server. It is a window onto a server running somewhere on your network, so install the server first.

### Linux

1. Download the file ending `-linux-x86_64.tar.gz` (64-bit Intel or AMD). It needs OpenSSL 3 (`libssl3`), which any recent distribution has.
2. Unpack it and run it:

   ```bash
   tar -xzf pocket-nas-server-*-linux-x86_64.tar.gz
   cd pocket-nas-server-*-linux-x86_64
   ./pocket-nas-server
   ```

3. Open <http://127.0.0.1:8787> in a browser and follow the setup screen. If you use a firewall, allow port 8787 for your home network.

### What the setup screen does

It asks you to make an account (this account lives only on your computer) and pick the folders or disks to share. If you would like to look around first, tick **Add a sample folder so you can try Pocket NAS**. It adds about 40 made-up files you can remove later.

### Check your download (optional)

Each release has a `SHA256SUMS` file. It lists a fingerprint for every other file. If a file's fingerprint does not match, do not run it. [docs/downloads.md](docs/downloads.md#check-your-download) shows how to check.

### What works today, and what does not

Works today:

- Windows installer, Mac app (signed and notarized by Apple, so it opens normally), Android app, and the server for Windows, Mac and Linux.
- Any phone or computer with a web browser can use the server.

Does not work yet, or comes with a catch:

- The Windows files are **not code-signed**, so Windows warns you. See the Windows steps above.
- The **iPhone app** only installs on iPhones that the project owner has registered. If yours is not registered, use Pocket NAS in Safari instead. The web page does nearly everything the app does. Phone photo backup is the exception.
- The **Mac and Linux servers** have no installer. They start from Terminal, as above. The Mac server file is not notarized by Apple, which is why the `xattr` step is needed.
- There is no app for Linux or Windows. Use the browser there.
- This is version 0.1.0. Things may change between versions. Keep your own copy of anything important: Pocket NAS keeps your files in one place, which is not the same as a backup. See [Backing up and restoring](docs/backup-and-restore.md).

## Put it on your phone

You do not need to install anything on a phone to try it. Put the phone on the same Wi-Fi as the computer and open the computer's address in the phone's browser. The address looks like `http://192.168.1.20:8787`. You can find yours on the **Connect** page in Pocket NAS, or in the menu-bar or tray icon (the first line, **Enter on other devices: ...**).

To use the app instead:

- **Android.** Download the file ending `-android.apk` from the Releases page and open it on the phone. Android may ask you to allow installs from the app you opened the file with. If it does, allow it for that one install. Then enter the computer's address in the app.
- **iPhone or iPad.** The app only installs on devices the project owner has registered with Apple. Otherwise, use Safari. See [docs/downloads.md](docs/downloads.md#iphone-and-ipad).
- **Mac.** Download the `.dmg`, open it and drag **Pocket NAS** into **Applications**.

Then open Settings, then Phone backup, to back up your photos. Pick a share and a folder. New photos upload by themselves.

If the phone cannot find the computer, check that both are on the same Wi-Fi (not a "guest" network) and, on Windows, that you allowed Pocket NAS on **private** networks.

## Is it safe?

Here is what Pocket NAS does and does not do, in plain words.

- **It stays on your home network by default.** It does not open a port on your router and does not register with any online service. Anyone on your home Wi-Fi can reach the sign-in page, so keep your Wi-Fi password private and use a strong password for each account.
- **Nothing is deleted straight away.** Deleted files go to a trash and stay for 30 days. The same is true when Tidy up, the assistant or an AI agent deletes something. You can restore them.
- **You choose which folders are shared.** Nothing is shared until you pick it in setup. The server only serves the folders you chose.
- **There is no account with us.** Accounts are created on your own computer and stored there.
- **Your files are not sent anywhere.** Pocket NAS does not send your files or your usage to the project. The one feature that talks to an outside service is the optional AI assistant, which sends file names and snippets to the provider you pick. It is off until you add your own key. Tailscale and Cloudflare are separate services you only use if you set them up.
- **Wrong passwords are slowed down.** Five wrong guesses lock a username for 15 minutes.

Pocket NAS is early-stage software. The project did its own security review, and [docs/security-audit.md](docs/security-audit.md) lists what was fixed and what remains. To report a security problem privately, follow [SECURITY.md](SECURITY.md).

## Use it away from home

By default Pocket NAS only works on your home network. To reach it from work, a hotel or mobile data, use **Tailscale**. It makes a private link between your own devices. It needs no router changes. It does not put anything on the open internet. It is free for personal use.

In short: install Tailscale on the computer and on your phone, sign in to the same account on both, then open the address that Pocket NAS shows on its Connect page.

Please **do not open ("forward") a port on your router.** That puts your sign-in page on the open internet where anyone can find it.

The full steps are in [docs/remote-access.md](docs/remote-access.md). It also covers other choices, such as a Cloudflare Tunnel if you want a public web address.

## Something went wrong?

Start with [SUPPORT.md](SUPPORT.md). It lists the docs to read, how to search for a similar problem, and how to ask for help. [docs/downloads.md](docs/downloads.md) has the first-start steps and where your data is kept. If something is broken, you can [open a bug report](https://github.com/all3n2601/pocket-nas/issues/new?template=bug_report.yml).

## Features in detail

This part describes each feature more fully, and uses a few more technical words.

### Try it with sample files (optional)

A new install starts empty, so Files, Search and Tidy up have nothing to show. If you would like to look around first, tick **Add a sample folder so you can try Pocket NAS** in the setup wizard (it is off by default). You can also choose **Try it with sample files** on Home when nothing is shared yet, or in Settings → Folders. Only the owner or an admin sees that button.

It creates one folder, `sample-files`, inside Pocket NAS's own data folder, and shares it as "Sample files". It holds about 40 small made-up files: pictures, notes and spreadsheets, dated over the past couple of years, plus a few duplicates and junk files for Tidy up to find. Nothing is downloaded, no personal data is used, and nothing outside that folder is touched.

When you are done, open Settings → Folders and choose **Remove sample files**. Pocket NAS takes the share off your list and deletes only the files it made, checking each one is still unchanged. Anything you added or edited is left where it is. Details are in [API.md](API.md#sample-files).

> **New install?** There are no accounts and no shares yet, and drive letters are chosen at setup. Nothing is built in.

### What you can do

<p align="center">
  <img src="docs/assets/features.svg" alt="Browse and transfer, stream video, search, tidy up, favorites and tags, share links, albums and playlists, protect, connect" width="100%">
</p>

The web UI does everything. The phone and Mac app covers all of it, apart from the web-only server setup and folder management.

| | Web | Phone / Mac app |
|---|:---:|:---:|
| Browse, upload and download files | ✅ | ✅ |
| Rename, move, copy, zip | ✅ | ✅ |
| Video streaming with seek | ✅ | ✅ |
| Search and Recent | ✅ | ✅ |
| Tidy up (duplicates, large, old, junk) | ✅ | ✅ |
| Space map (bubble map of where space goes) | ✅ | ✅ |
| Phone photo backup | ⚙️ setting | ✅ |
| Settings, devices, theme | ✅ | ✅ |
| Favorites, tags, bulk actions | ✅ | ✅ |
| Share links (create, list, revoke) | ✅ | ✅ |
| Upload links (create, revoke) | ✅ | ✅ |
| Text and audio preview | ✅ | ✅ |
| Small cached image thumbnails (JPEG, PNG, GIF, WebP, BMP) | ✅ | ✅ |
| Albums and playlists | ⚙️ server API | ✅ |
| Users, activity log | ✅ | ✅ |
| File versions | ✅ | ✅ |
| Disk health | ✅ | ✅ |
| Connect page, assistant | ✅ | ✅ |

✅ available · 🔜 not yet · ⚙️ no screen yet, or a setting

The server and web UI cover every phase of the roadmap in [`docs/superpowers/specs/2026-12-16-roadmap-v2.md`](docs/superpowers/specs/2026-12-16-roadmap-v2.md).

### Back up your phone's photos

<p align="center">
  <img src="docs/assets/backup.svg" alt="Photos travel from the phone camera roll over the local network into the Camera folder of a share" width="100%">
</p>

In the app, open Settings → Phone backup and pick a share and a folder (the Browse button lets you choose visually). New photos upload automatically and photos the server already has are skipped. Settings → Devices lists every phone that backs up.

### Find anything

<p align="center">
  <img src="docs/assets/search.svg" alt="A search box matching three files, with type filters" width="100%">
</p>

Open Search from the Files screen (web and app). Search by file name and, for text files, by what is inside. With nothing typed it shows your most recent files, and you can filter by type (images, docs, sheets and so on) or by when a file changed.

The index refreshes every 10 minutes and a few seconds after any change made through Pocket NAS. Files you copy straight onto the disk show up within minutes, or tap **Rescan now**. Text inside PDF and Office files is not read yet.

### Deleting is never final

<p align="center">
  <img src="docs/assets/trash.svg" alt="A deleted file moves to the trash, where a 30 day countdown runs. It can be restored or deleted forever." width="100%">
</p>

Deleted files go to a hidden `.hearth-trash` folder inside the same share. Open Trash from the Files toolbar to restore them or delete them forever. After 30 days they are removed for good. Until then they use disk space on the share. Tidy up and the assistant use this same trash.

### Tidy up

<p align="center">
  <img src="docs/assets/tidyup.svg" alt="A storage breakdown, lists of duplicates, large files and junk, and a trash that keeps everything for 30 days" width="100%">
</p>

Open Tidy up from the Files screen (web and app) to see where your space goes. It shows storage by type and your biggest folders, finds exact duplicate files, lists your largest and oldest files, and finds junk such as `.DS_Store`, `Thumbs.db`, Office lock files, unfinished downloads, empty files and empty folders.

The Space map shows the same thing as a picture. Every folder and file is a bubble, sized by the space it uses and coloured by type (photos, videos, documents and so on). Click a folder to look inside it, use the path at the top to step back out, and tick the big things you no longer need, even from different folders. Everything you tick waits in a tray until you move it to the trash. Like the rest of Tidy up, it reads the search index, so a freshly copied file can take a few minutes to appear (or press **Rescan now**). Open it with **Space map** in the sidebar, from the "See it as a map" card on Tidy up, or with the bubbles button on the app's Files toolbar.

Whatever you pick moves to the trash and can be restored for 30 days. For duplicates, the app ticks everything except the newest copy, and it will not let you tick every copy of a file. Finding duplicates reads files in the background, so the first run on a big library takes a while. Results are remembered, so later runs are fast.

### Video

<p align="center">
  <img src="docs/assets/video.svg" alt="A video player with a seek bar, and the formats that play right away or convert when ffmpeg is available" width="100%">
</p>

Videos play straight from the server and can be seeked, on the web and in the app, without downloading first. MP4, MOV, M4V and WebM play directly.

If `ffmpeg` is installed (or `POCKET_NAS_FFMPEG` points to it), the server can also convert MKV, AVI and HEVC files (and other videos the client can't play) into a browser-friendly MP4. Compatible streams are remuxed without re-encoding; the rest are transcoded to H.264/AAC. A big file takes a while, so conversion runs in the background and you can watch it: the web player and the app show "Converting for playback… 42% (about 1 min left)" with a Cancel button, start playing by themselves when the file is ready, and offer the original file to download if the conversion fails. Closing the player stops the conversion, and a file is only played once it is complete. At most two conversions run at once and the rest wait their turn. Converted files are kept in the data folder, capped at 4 GiB with the least recently used removed first, and served with the same sign-in and path checks as downloads. Without ffmpeg, those formats still just download, as before.

### Assistant (web)

<p align="center">
  <img src="docs/assets/assistant.svg" alt="Ask, preview, approve, undo: the assistant proposes changes and waits for approval" width="100%">
</p>

Add your own API key on the Assistant page and pick a provider: Anthropic, OpenAI, Gemini, or any OpenAI-compatible address such as Ollama. Then ask it to find or organize files.

- It can only read shares you switch on. All start off.
- It answers using the search index.
- Any change it wants to make is shown as a list of exact moves first. You approve it, the server runs it through the same path checks as everything else, deletes go to the trash, and a whole batch can be undone.
- Keys stay on the server and are never sent back to clients.

You are sending file names and snippets to the provider you choose, so pick one you trust, or run a local model with Ollama.

### Connect AI agents

Pocket NAS can speak the Model Context Protocol (MCP), so an agent such as Claude Code, Claude Desktop or Cursor can search and read your files, and tidy them if you allow it. It is **off by default**.

- An owner or admin switches it on in Settings → Agent access, then makes a token for each agent.
- A token sees only the folders you pick, and is read-only unless you choose otherwise.
- Agents go through the same path checks as everything else. Deleting only moves files to the trash, and every change is in the activity log.
- Files can contain text written to trick an agent, so use read-only tokens and as few folders as you can.

```bash
claude mcp add --transport http pocket-nas http://192.168.1.20:8787/mcp --header "Authorization: Bearer YOUR_TOKEN"
```

The full guide, including Claude Desktop and Cursor, is [docs/mcp.md](docs/mcp.md).

## For developers

Everything below is for people who build, run or change Pocket NAS from source. You do not need any of it to use the program. There is a longer guide in [docs/development.md](docs/development.md).

### Build and run from source

<p align="center">
  <img src="docs/assets/quickstart.svg" alt="Three steps: start the server, finish setup in the browser, connect your phone" width="100%">
</p>

You need [Rust](https://rustup.rs) and [Node.js](https://nodejs.org). The phone and Mac app also need [Flutter](https://flutter.dev).

**1. Start the server**

```bash
git clone https://github.com/all3n2601/pocket-nas
cd pocket-nas

cd web && npm install && npm run build
cd ../server && cargo run
```

**2. Finish setup in your browser.** Open <http://127.0.0.1:8787>. The first screen walks you through creating your account and picking the folders or disks to share. Nothing is published until you do.

**3. Add your phone or Mac (optional).**

```bash
cd client && flutter pub get && flutter run
```

Enter your computer's address on the same Wi-Fi, for example `http://192.168.1.20:8787`.

On Windows, allow the program on private networks if the OS asks, so phones on your Wi-Fi can reach it.

### How it works

<p align="center">
  <img src="docs/assets/architecture.svg" alt="Browsers, the phone app and the Mac app reach one Rust server over the local network. The server exposes only the folders you picked." width="100%">
</p>

- **One process.** The Rust server holds the API, the SQLite database, the search index and the built web UI.
- **Local network only.** It listens on `0.0.0.0:8787` by default. It does not open a router port, register with a cloud, or accept traffic beyond that LAN socket.
- **Path jail.** Every path from a client is normalised and checked against its share root before the server touches the disk.
- **Your disks.** The database lives in `data` next to the install. Media stays in the folders you picked.

### Remote access settings

By default Pocket NAS only answers on your home network. To reach it from a coffee shop or mobile data, pick one of these. The full walkthrough, with steps for each, is in [docs/remote-access.md](docs/remote-access.md).

- **Tailscale (recommended).** A private network between your devices. No router changes, no domain, and nothing is exposed to the internet. Install it on the computer and the phone, sign in to the same account, and open the Tailscale address. The Connect page shows that address once Tailscale is installed and signed in.
- **Cloudflare Tunnel.** A public `https://` address with no open router port. Good if you want to share a link with someone who does not have Tailscale. Run the server with `POCKET_NAS_BIND=127.0.0.1:8787` and `POCKET_NAS_TRUST_PROXY=1`.
- **Your own reverse proxy.** Caddy or nginx with HTTPS, if you already run one.
- **Other VPNs.** WireGuard or ZeroTier work like Tailscale.

Set `POCKET_NAS_PUBLIC_URL` to the address you share (for example `https://nas.example.com`) and the Connect page shows it as "Public address".

Please do not forward a port on your router. It puts the login page on the open internet for every scanner to find. Use one of the options above instead.

### Sign-in safety and devices

- **Login lockout.** Five wrong passwords lock a username for 15 minutes. Twenty from one address block that address. The apps say how long to wait. Counters reset when the server restarts. Behind a reverse proxy or tunnel you trust, set `POCKET_NAS_TRUST_PROXY=1` (`HEARTH_TRUST_PROXY=1` also works) so the real client address is used.
- **Devices.** Settings → Devices lists every signed-in browser and phone with its last-seen time and address. Sign one out, or sign out all others. It also lists phones that back up photos.
- **Trash.** Nothing is deleted outright. See [Deleting is never final](#deleting-is-never-final).

### Tray icon

On Windows and macOS the server shows a small icon in the notification area (Windows) or the menu bar (macOS), so you can see that Pocket NAS is running without a terminal window. Click it for:

- **Enter on other devices: ...** is the address to type into the app or a browser on your phone or another computer. It is this computer's address on your home network, for example `http://192.168.1.20:8787`. The same address is printed in the terminal when the server starts.
- **Open Pocket NAS** opens the web UI in your browser.
- **Copy address** copies the address from the Connect page, for example `http://192.168.1.20:8787`. It copies the address only, never a password or login.
- **Open data folder** shows where the database and the log are kept.
- **Start when I sign in** starts Pocket NAS when you sign in to your computer. Untick it to undo. It only changes your own account and needs no administrator rights: a `Run` entry on Windows, a LaunchAgent file in `~/Library/LaunchAgents` on macOS (macOS may show a "background item added" notice).
- **Quit Pocket NAS** stops the server cleanly.

The icon adds nothing to the network: it talks to the same server and opens no new port. Linux has no icon and runs as before.

Turn it off with `--no-tray` or `POCKET_NAS_TRAY=0`. If you start the server over `ssh` the icon is skipped on its own; `POCKET_NAS_TRAY=1` tries anyway. If no desktop is available, the server logs a warning and keeps serving without an icon.

**Where the data and logs are.** A fresh install on Windows keeps its data in `%APPDATA%\PocketNAS`, and on macOS in `~/Library/Application Support/PocketNAS`, because the folder next to the program is often read-only. An install that already has `data/hearth.db` next to the program keeps using it, and `POCKET_NAS_DATA_DIR` always wins. When you double-click the program on Windows, the console window closes once the icon is up and the log goes to `pocket-nas.log` in the data folder (the old log is kept as `pocket-nas.log.old`). Started from a terminal, it logs to the terminal as before. On macOS, "Start when I sign in" also writes the log to `pocket-nas.log`.

**One server per data folder.** Starting a second copy against the same data folder does not start a second server. With the icon, it opens the running one in your browser. Without it, it prints a message and exits.

### Settings

| Variable | What it does | Default |
|---|---|---|
| `POCKET_NAS_BIND` | Address the server listens on | `0.0.0.0:8787` |
| `POCKET_NAS_DATA_DIR` | Where the database is kept | `data` next to the install, or on a fresh Windows or macOS install the per-user folder (see [Tray icon](#tray-icon)) |
| `POCKET_NAS_TRUST_PROXY` | Set to `1` behind a trusted proxy | off |
| `POCKET_NAS_PUBLIC_URL` | Public address shown on the Connect page, for example `https://nas.example.com`. Also set `POCKET_NAS_TRUST_PROXY=1` so sessions get the `Secure` cookie flag when your proxy sends `X-Forwarded-Proto: https` | not set |
| `POCKET_NAS_TRAY` | `0` turns the tray or menu bar icon off. `1` shows it even when the session looks remote. Windows and macOS only | on |
| `POCKET_NAS_FFMPEG` | Path to the optional `ffmpeg` binary used to convert videos | `ffmpeg` on `PATH` |
| `POCKET_NAS_BACKUP_KEEP` | How many automatic daily database backups to keep in `backups` in the data folder. `0` turns them off. See [backup and restore](docs/backup-and-restore.md) | `7` |
| `POCKET_NAS_UPLOAD_TTL_HOURS` | Hours an unfinished upload may sit idle before its leftovers are removed | `24` |

Your settings and accounts are backed up for you every day, and you can download a copy in Settings. See [Backing up and restoring](docs/backup-and-restore.md) for what is and is not included (your files are not).

Flags: `--no-tray` turns the icon off. `--restore-db <file>` restores the database from a backup and exits (stop the server first; see [Backing up and restoring](docs/backup-and-restore.md)). `--data-dir <folder>` and `--bind <address>` do the same as `POCKET_NAS_DATA_DIR` and `POCKET_NAS_BIND` and win over them. "Start when I sign in" uses them to remember your data folder and address.

Video conversion is optional: if neither `POCKET_NAS_FFMPEG` nor `ffmpeg` on `PATH` is found, playback of MKV, AVI and HEVC stays download-only.

The older `HEARTH_*` and `NAS_*` names of these variables still work. During development, `npm run dev` in `web` proxies `/api` to `127.0.0.1:8787`.

### Project layout

- [`server`](server) — Rust (axum)
- [`web`](web) — TypeScript, React, Vite
- [`client`](client) — Flutter (iOS, Android, macOS)
- [`API.md`](API.md) — the HTTP contract

The SQLite database is created at runtime in `data` (for example `data/hearth.db`). Media stays on the disks you picked. Neither is part of the source tree.

<details>
<summary><strong>Upgrading from Hearth?</strong></summary>

The database file keeps its older name, `hearth.db`, and the trash folder is still `.hearth-trash`, so installs made before the rename keep their data. Old environment variables and session cookies keep working until you sign in again.

</details>

<details>
<summary><strong>Run the checks</strong></summary>

```bash
cd server && cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test

cd web
npm run build       # type-check and bundle
npm test            # unit tests (Vitest)
npm run test:e2e    # builds the web UI and the server, then runs Playwright against a real server

cd client
flutter analyze
flutter test
```

`npm run test:e2e` needs Chromium once: `npx playwright install chromium`. It writes screenshots of every screen (light and dark, phone and desktop width) to `web/test-results/screens`.

Tests create their own temporary directories. They do not write to your media disks.

</details>

### Releasing

Tag a commit `v1.2.3` and push the tag. GitHub Actions builds the server (Windows, macOS, Linux) with the web UI embedded, a Windows installer, the Android APK and AAB, an iOS `.ipa`, and a macOS `.dmg`, then publishes them with a `SHA256SUMS` file as a GitHub Release. It works with no secrets (unsigned files are named as such), and signs and notarizes when you add the signing secrets. See [RELEASING.md](RELEASING.md) for the steps, the secrets table and the manual build steps.

Looking for a download? See [docs/downloads.md](docs/downloads.md) for which file to pick and what the "unsigned app" warnings mean.

## Documentation

| Guide | What it covers |
|---|---|
| [docs/downloads.md](docs/downloads.md) | Which download to pick, and the unsigned-app warnings |
| [docs/remote-access.md](docs/remote-access.md) | Reach Pocket NAS from outside your home safely |
| [docs/backup-and-restore.md](docs/backup-and-restore.md) | Back up and restore Pocket NAS's own database, and what a backup does not hold |
| [docs/mcp.md](docs/mcp.md) | Let AI agents such as Claude Code search and organise files, safely |
| [SUPPORT.md](SUPPORT.md) | Where to get help |
| [CHANGELOG.md](CHANGELOG.md) | What changed, release by release |
| [docs/security-audit.md](docs/security-audit.md) | The security audit: what was fixed, who can call which route, what remains |
| [docs/development.md](docs/development.md) | Run from source, code layout, tests, common tasks |
| [docs/demo.md](docs/demo.md) | One-command demo with sample files, talk tracks and a reset |
| [API.md](API.md) | The HTTP contract shared by the server, web UI and app |
| [RELEASING.md](RELEASING.md) | Build and ship the server and the apps |

## Contributing

Contributions are welcome, from typo fixes to new features.

- **Found a bug?** [Open a bug report](https://github.com/all3n2601/pocket-nas/issues/new?template=bug_report.yml).
- **Have an idea?** [Open a feature request](https://github.com/all3n2601/pocket-nas/issues/new?template=feature_request.yml).
- **Want to send code?** Read [CONTRIBUTING.md](CONTRIBUTING.md). In short: fork, branch from `main`, make one focused change with tests, run the checks, then open a pull request. For anything big, open an issue first.
- **Found a security problem?** Do not open a public issue. Follow [SECURITY.md](SECURITY.md).

Everyone taking part is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

Pocket NAS is open source under the [MIT License](LICENSE).
