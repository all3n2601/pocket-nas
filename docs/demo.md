# Demo guide

A presenter's guide for showing Pocket NAS live. One command starts a polished demo with sample files and a ready-made account. One command wipes it afterwards.

The demo never touches your real `data/` folder or your real media. Everything lives in a throwaway folder (`.demo/` in the repository, or a temp folder) and is made of generated files: no personal content, no downloads.

## Contents

1. [Start and stop](#start-and-stop)
2. [The night before: checklist](#the-night-before-checklist)
3. [What the demo contains](#what-the-demo-contains)
4. [Talk track: 2 minutes](#talk-track-2-minutes)
5. [Talk track: 10 minutes](#talk-track-10-minutes)
6. [Click-by-click walkthrough](#click-by-click-walkthrough)
7. [If the network or Wi-Fi fails](#if-the-network-or-wi-fi-fails)
8. [If something breaks](#if-something-breaks)
9. [Be honest about the limits](#be-honest-about-the-limits)
10. [After the demo: reset](#after-the-demo-reset)
11. [How the scripts work](#how-the-scripts-work)

## Start and stop

| | macOS / Linux | Windows (PowerShell) |
|---|---|---|
| Start | `scripts/demo.sh` | `scripts\demo.ps1` |
| Also let a phone or Mac app connect | `scripts/demo.sh --lan` | `scripts\demo.ps1 -Lan` |
| Open the browser for you | `scripts/demo.sh --open` | `scripts\demo.ps1 -Open` |
| Stop | `Ctrl+C` | `Ctrl+C` |
| Wipe the demo files | `scripts/demo.sh --reset` | `scripts\demo.ps1 -Reset` |
| Another port | `PORT=8788 scripts/demo.sh` | `$env:PORT='8788'; scripts\demo.ps1` |

If Windows blocks the script: `powershell -ExecutionPolicy Bypass -File scripts\demo.ps1`.

The script builds the web UI and the release server if they are out of date (the first build takes a few minutes, later runs skip it), creates the sample files, starts the server on `http://127.0.0.1:8787`, creates the account and sample data through the public API, waits until search and the duplicate scan are ready, then prints the address and a one-screen cheat sheet. It keeps running until you press `Ctrl+C`, and it does not leave the server running when it exits.

**Demo account** (throwaway, exists only in the demo data folder):

| | |
|---|---|
| Username | `demo` |
| Password | `pocket-demo-2026` (with `--lan`, a random password for that run, printed at startup) |

Every start is a fresh start: the previous demo data is replaced, so the demo always opens in the same clean state.

### Phone or Mac app on the same Wi-Fi

By default the server listens on `127.0.0.1` only, so nothing else on the network can reach the demo account. To connect the phone or Mac app, start with `--lan` (`-Lan` on Windows). The script then prints your computer's address, for example `http://192.168.1.20:8787`. Enter that in the app and sign in with the demo account.

With `--lan`, the script uses a **random password for that run** (shown in the cheat sheet) instead of the fixed one, and it only opens the server to the Wi-Fi after the demo account exists, so nobody else on the network can reach the setup screen. Anyone on the Wi-Fi who has the password can still sign in, and the sample files are readable, so do not use `--lan` on a venue or conference network you do not trust. A personal hotspot from your phone is a good choice there.

### Keep your username off the screen (optional)

The Home screen and Settings show each share's full folder path. With the default `.demo/` folder that path contains your computer's user name. To keep it off the projector, use a temp folder instead. It must be named `pocket-nas-demo` (or start with it) and sit directly in the temp folder. Use the same value for the reset.

```bash
export POCKET_NAS_DEMO_DIR="${TMPDIR:-/tmp}/pocket-nas-demo"
scripts/demo.sh
scripts/demo.sh --reset          # same variable still set
```

```powershell
$env:POCKET_NAS_DEMO_DIR = Join-Path ([IO.Path]::GetTempPath()) 'pocket-nas-demo'
scripts\demo.ps1
```

Any other value is refused, so a typo cannot point the script at a real folder.

## The night before: checklist

- [ ] Charge the laptop and the phone. Bring both chargers.
- [ ] Pull the latest code on the branch you will present, then run `scripts/demo.sh` **once at home** so the release build is done and cached. The first build needs the internet (it downloads Rust and npm packages). The demo itself needs none.
- [ ] Rust, Node.js 20+ and (optional) `ffmpeg` are installed. The script says what is missing. Without `ffmpeg` there is no sample video, so have a short MP4 ready to upload.
- [ ] Open the web UI, sign in, click through every screen in the walkthrough once. Press `Ctrl+C`, run `--reset`.
- [ ] Phone: install or build the app (`cd client && flutter run`), connect it once with `--lan` so you know it works. Allow Local Network access if iOS asks.
- [ ] Windows only: allow the server through the firewall on **Private networks** when asked.
- [ ] Decide whether you will demo the assistant. It needs your own API key (see [Assistant](#10-assistant-approval-flow)). If you will not, leave it out.
- [ ] Browser: one clean window, zoom 110 to 125 percent so the back row can read it, notifications off, bookmarks bar hidden. A fresh browser profile avoids stale sign-in cookies from an older demo.
- [ ] Display: turn off screen sleep, set Do Not Disturb, close chat and email.
- [ ] Have a phone hotspot ready as a Wi-Fi fallback (see [If the network fails](#if-the-network-or-wi-fi-fails)).
- [ ] Take screenshots of the key screens (Tidy up, Search, Connect) so you can show them if everything else fails.
- [ ] Do not demo as your normal user with real data nearby. The demo is isolated, but the Home screen lists every real disk the computer has.

Right before you go on: `scripts/demo.sh`, wait for "Pocket NAS demo is ready", sign in, leave the browser on the Home screen.

## What the demo contains

| Where | What |
|---|---|
| **Photos** share | Generated landscape images in trip, garden and family folders, a `Camera` folder with a few near-identical copies, wallpapers |
| **Documents** share | Budget CSV (and a copy), receipts, Markdown notes and a plan in JSON, old drafts, and a few junk files |
| **Media** share | Three short generated music files, a 20 second generated test-pattern video (only if `ffmpeg` is installed), and some large placeholder files |
| Phone backup | 8 photos "backed up" from a pretend phone called Demo phone, so the Photos timeline has content |
| Favorites and tags | 5 favorites. Tags: Lisbon 2026, Receipts, To review |
| Albums and playlist | Albums *Lisbon 2026* and *Garden*, playlist *Demo mix*. They show in the phone and Mac app (the web UI has no screen for them yet) |
| Share links | A download link (the address is printed at startup) and an upload link, both valid 24 hours |
| Trash | One file, `Documents/Old drafts/obsolete-notes.txt` |
| Tidy up | About 8 duplicate groups (12.5 MB), 3 files over 100 MB, 6 old files, junk (`.DS_Store`, `Thumbs.db`, a `~$` lock file, a `.crdownload`, an empty file, empty folders) |

The large files (`ubuntu-installer.iso` and friends) are **sparse placeholders**: they report hundreds of megabytes but take almost no disk space, and they contain no real data. Show them in Tidy up, but do not open or download them on stage.

All text in the sample files is invented.

## Talk track: 2 minutes

Goal: one sentence on what it is, three things that make people lean in.

1. **Hook (15 s).** "Pocket NAS turns a computer you already own into a private file server. No cloud account, no subscription." Show Home.
2. **Browse and stream (30 s).** Open Files, then Photos, then a folder of images. Open the video in Media, drag the seek bar. "It streams straight from the server, and seeking works."
3. **Find anything (20 s).** Search `quarterly`. "It reads inside text files, not just names."
4. **Tidy up (30 s).** Open Tidy up, show the storage breakdown and Duplicates. Tick the extra copies, move them to the trash, then open Trash. "Nothing is ever deleted. Thirty days to change your mind."
5. **Close (25 s).** "Open source, runs on a computer you own, and your files never leave your network." Mention the phone app.

## Talk track: 10 minutes

| Minutes | Section | What you do and say |
|---|---|---|
| 0:00 to 1:00 | Why | The problem: files scattered across disks and cloud accounts. The promise: your computer, your network, your files. Show Home: free space, shares |
| 1:00 to 2:30 | Setup was one screen | "On a real install the first screen asks for an account and which folders to share. Nothing is shared until you choose." (The demo did that step for you; the log shows it.) |
| 2:30 to 4:00 | Browse, upload, video | Files, drag a file in, rename, open an image, play the video, seek |
| 4:00 to 5:00 | Search | `budget`, `tram`, `quarterly`. Filter by type. "Recent" with an empty search |
| 5:00 to 7:00 | Tidy up and trash safety | Overview, Duplicates (it ticks all but the newest copy and will not let you tick every copy), Large, Old, Junk. Clean up, then Trash, then Restore |
| 7:00 to 8:00 | Share link | Connect, create a link, open it in a private window |
| 8:00 to 9:00 | Phone and reach | Phone backup in the app, then the "Connect my phone from anywhere" wizard |
| 9:00 to 10:00 | Assistant and honest limits | Assistant approval flow (or the explanation), then [the limits](#be-honest-about-the-limits). Questions |

## Click-by-click walkthrough

Sign in at `http://127.0.0.1:8787` with `demo` / `pocket-demo-2026`.

### 1. Setup-free start

Open the address the script printed. You land on the sign-in screen with a working account.

- Say: "A real first run shows a setup screen: create your account, pick the folders to share. Everything here was created through the same public API, so what you see is the real product."
- Optional: show `API.md` for the `POST /api/v1/setup` contract.

### 2. Home

Click **Home**. Free space, number of disks and shares, and the published shares list.

- Say: "Only folders you choose are published."
- Note: Home lists the computer's real disks and shares' full paths. See [Keep your username off the screen](#keep-your-username-off-the-screen-optional).

### 3. Browse and upload

1. Click **Files**, then **Photos** in the sidebar. Open **Trips**, then **Lisbon 2026**. Switch **Grid** and **List**.
2. Click an image to open the viewer.
3. Drag any file from your desktop into the window, or click **Upload**. It lands in the folder you are in. Upload the same name again to show that it keeps both (`name (2).ext`).
4. Select two files and show the bulk actions (move, copy, zip, delete).

### 4. Video streaming with seek

1. Files, then **Media**, then **Videos**, then `Test pattern (generated).mp4`.
2. Press play, then drag the seek bar to the end and back. It responds at once because the server answers range requests, so nothing downloads first.
3. If there is no sample video (no `ffmpeg`), upload a short MP4 or WebM instead.
4. Optional: with `ffmpeg` installed, mention that MKV, AVI and HEVC files are converted on the fly.

### 5. Search

1. Click **Search files...** in the sidebar (or press `Cmd+K`).
2. Type `tram`: three names match. Type `quarterly`: three notes match and the matching words are highlighted inside the text.
3. Clear the box to show **Recent**. Use the type and date filters.

### 6. Tidy up, with trash safety

1. Click **Tidy up**. The overview shows storage by type and the biggest folders.
2. **Duplicates**: groups of identical files, with the space you would save. The newest copy of each group is left unticked. Try to tick every copy of one file: it will not let you.
3. **Large files**: starts at 100 MB. Switch to 10 MB to show more.
4. **Old files**: files not changed for a year, two years, five years.
5. **Junk**: `.DS_Store`, `Thumbs.db`, lock files, unfinished downloads, empty files and folders.
6. Tick a few duplicates and junk items and move them to the trash.
7. Open **Trash** (sidebar). Restore one item. Say: "30 days before anything is removed for good."
8. Optional: click **Space map** in the sidebar. Every folder is a bubble sized by the space it takes. Open a folder to look inside, and use the path at the top to go back. Ticked items wait in a tray until you move them to the trash.

### 7. Share link

1. Click **Connect**, find **Share & upload links**.
2. Pick a share and a file path, and create a download link (optionally with a password and an expiry in hours).
3. Copy the link and open it in a private window. The file downloads without signing in.
4. Revoke the link and reload the private window to show it stops working.

The links created at startup are also listed there.

### 8. Phone photo backup

Needs the phone app and `--lan`.

1. In the app, enter the address printed by the script and sign in.
2. Open **Settings**, then **Phone backup**. Pick the **Photos** share and the **Camera** folder.
3. Take a photo, or let it back up the camera roll. It appears in the web UI under **Photos** (the timeline) and in `Photos/Camera/<phone name>/<year>/<month>`.
4. Say: "Photos the server already has are skipped, so it is safe to run again."

Without a phone, open **Photos** in the web UI: the 8 pretend-phone photos show the timeline.

### 9. Remote access wizard

1. Click **Connect**, then **Connect my phone from anywhere**.
2. Walk through the choices. Recommend Tailscale: no router changes, nothing exposed to the internet.
3. **Do not start a Cloudflare quick tunnel on stage** unless you have `cloudflared` installed and want a public address on screen. The wizard also lists a QR code for the local address.
4. Point to [remote-access.md](remote-access.md) and say: "Please do not forward a port on your router."

### 10. Assistant approval flow

The assistant needs **your own API key** (Anthropic, OpenAI, Gemini, or a local model through Ollama). There is no key in the demo and no built-in account.

- **Without a key (recommended unless you tested it):** open **Assistant**, show the provider choice, the per-share switches (all off by default) and the text "Keys stay on the server and are never sent back to clients." Explain the flow: ask, preview the exact list of moves, approve, undo. Do not click Send. A live call without a key shows an error.
- **With a key:** add it on the Assistant page, switch on the **Documents** share only, and ask: "Move everything in Old drafts into a folder called Archive." Show the proposed list of moves, approve it, then use **Undo**. Remember a live call depends on the network and the provider, and sends file names and snippets to that provider.

Never paste a real key on a shared screen without checking the field is masked. Remove the key afterwards (the page has **Remove saved API key**); `--reset` also deletes it with the demo data.

## If the network or Wi-Fi fails

The server runs on your laptop, so the main demo does not need the internet.

| Situation | What to do |
|---|---|
| Venue Wi-Fi is down | Present from the laptop at `http://127.0.0.1:8787`. Browse, upload, video, search, Tidy up, Trash and share links all work without any network |
| The phone cannot connect | Turn on a hotspot on a third device and join both laptop and phone to it. Restart with `--lan` so the printed address is the hotspot address. Or hold the phone app to a prepared screenshot or recording |
| Venue Wi-Fi isolates devices ("client isolation") | Same fix: use a hotspot. Laptop and phone cannot see each other on such networks |
| The address changed | Stop and restart with `--lan` to see the new address, or open **Connect** in the web UI |
| Remote access wizard cannot reach anything | The wizard is an explanation tool. Show the options and the page, skip the live tunnel, and open [remote-access.md](remote-access.md) |
| Projector or screen sharing is slow | Zoom the browser in, close other tabs, and skip the video seek demo |

## If something breaks

| Symptom | Likely cause | Fix |
|---|---|---|
| "Port 8787 is already in use" | Another program, or a real Pocket NAS, is running | Quit it, or `PORT=8788 scripts/demo.sh` |
| Script says Node.js, Rust or npm is missing | Prerequisite not installed | Install what the script names, restart the terminal, run again |
| Build failed | A real compile or npm error | Run what the message says (`cd web && npm run build` or `cd server && cargo build --release`) to see it. If you are short of time, `git checkout` a commit you tested |
| Browser shows "not found" at the address | Server was built without the web UI | `cd web && npm run build`, then run the script again (it rebuilds the server) |
| Sign-in says wrong password | Typo, a stale browser tab, or the run used `--lan` (random password) | Username `demo`, password `pocket-demo-2026`, or the one printed by a `--lan` run. Use a private window |
| Sign-in says "too many attempts" | Five wrong passwords locks a username for 15 minutes | Press `Ctrl+C` and start again (counters reset when the server restarts) |
| Everything is empty after sign-in | Seeding failed part way | Read the error the script printed, then `--reset` and start again |
| Search or Tidy up looks empty | Index still scanning | Wait a few seconds, or press **Rescan now** on the Search screen |
| Duplicates says it is scanning | The duplicate scan runs in the background | Wait. It finished before the script printed "ready" |
| No video in Media | `ffmpeg` is not installed | Upload any short MP4 or WebM |
| Video will not play | Browser cannot play that file | Use the generated MP4, or an H.264 MP4 or WebM |
| Phone app cannot connect | Server is on `127.0.0.1` only, or the venue blocks device-to-device traffic | Start with `--lan`, or use a hotspot (see above) |
| App behaves oddly after a restart | The app still holds the old demo session | Sign out in the app and sign in again |
| Server died | Crash or the terminal was closed | Run the script again. It cleans up the old process by itself. Server log: `.demo/server.log` |
| Anything else | | `Ctrl+C`, `scripts/demo.sh --reset`, `scripts/demo.sh`. A full reset takes under a minute once built |

## Be honest about the limits

Say these out loud. People trust a demo more when it does not oversell.

- **Early stage.** Pocket NAS has had no tagged release. Expect rough edges. Back up what matters.
- **No cloud, by design.** There is no hosted service and no account on someone else's server. That also means no one else keeps your files safe: it is your computer and your disks. It does not make a second copy for you. The 30-day trash is protection against mistakes, not a backup.
- **Home network by default.** Away from home you need a private route such as Tailscale, or a tunnel you set up. Do not forward a router port.
- **The assistant needs your own key.** It sends file names and snippets to the provider you choose (or stays on your machine with a local model). It works through the search index, and every change waits for your approval.
- **Search reads text files**, not the inside of PDF and Office files yet.
- **Albums and playlists** are in the phone and Mac app. The web UI has no screen for them yet.
- **Text file versions** are saved by hand, up to 20 per file. Nothing is saved automatically.
- **The demo is staged.** The sample library is generated, the large files are placeholders, and the account is a throwaway.

## After the demo: reset

1. Press `Ctrl+C` in the terminal that runs the demo. It prints "Demo server stopped".
2. Run `scripts/demo.sh --reset` (or `scripts\demo.ps1 -Reset`). This removes only the demo data, sample media, log and marker.
3. In the browser, sign out and close the window (the demo cookie is useless after a reset, but tidy is tidy).
4. In the phone or Mac app, sign out and remove the demo server.
5. If you used an API key in the demo, remove it from your provider's dashboard too if you pasted it somewhere visible.

`--reset` also stops a demo server left running from an earlier session.

## How the scripts work

| File | Role |
|---|---|
| `scripts/demo.sh` | Bash driver for macOS and Linux |
| `scripts/demo.ps1` | PowerShell driver for Windows (also runs on PowerShell 7 elsewhere) |
| `scripts/demo-media.mjs` | Generates the sample library (Node.js, no downloads) |
| `scripts/demo-seed.mjs` | Completes setup and creates the sample data through the public API |

The two drivers do the same steps: check tools, build if stale, wipe and recreate the demo folders, generate media, start the server with `POCKET_NAS_DATA_DIR` and `POCKET_NAS_BIND` pointing at the demo, seed, print the cheat sheet, and stop the server on exit. The generators are shared so both platforms produce identical demos.

Safety rules the scripts follow:

- The demo folder must be `.demo/` in this repository or a `pocket-nas-demo*` folder directly inside the system temp folder. Anything else is refused before anything is deleted.
- A folder is only wiped if it is missing, empty, or carries the `.pocket-nas-demo` marker the script wrote.
- Reset removes exactly `data`, `media`, the logs, the pid file and the marker inside the demo folder. Nothing is ever deleted through an unchecked variable.
- The media generator refuses to write into a non-empty folder that lacks its own marker.
- The server listens on `127.0.0.1` unless you pass `--lan`. Even then, setup and seeding run on `127.0.0.1` first and the server is restarted on the Wi-Fi address afterwards, with a random password.
- Running the script twice is safe: it stops the earlier demo server (only if the process really is `pocket-nas-server`) and starts clean.
