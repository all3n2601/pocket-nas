# Downloads

Every Pocket NAS release has a list of files on the [Releases page](https://github.com/all3n2601/pocket-nas/releases). This page tells you which one to pick, and what to do about the warnings your computer or phone may show.

Pocket NAS has two parts:

- The **server** runs on the computer that holds your files. You need one.
- The **app** runs on your phone or Mac and talks to the server. It is optional. You can use the web UI in any browser instead.

## Which file do I need?

In the names below, `<version>` is the release number, for example `1.2.3`.

### The server (pick one)

| You have | Download | Notes |
|---|---|---|
| Windows 10 or 11, and want it easy | `pocket-nas-setup-<version>-windows-x64.exe` | A normal installer. Adds a Start menu entry. You can tick an option to start it when you sign in, and one to allow your home network through the firewall |
| Windows, and want no installer | `pocket-nas-server-<version>-windows-x86_64.zip` | Unzip anywhere and run `pocket-nas-server.exe` |
| A Mac (Apple Silicon or Intel) | `pocket-nas-server-<version>-macos-universal.tar.gz` | One file for both kinds of Mac |
| Linux (64-bit Intel or AMD) | `pocket-nas-server-<version>-linux-x86_64.tar.gz` | Needs OpenSSL 3 (`libssl3`), which any recent distribution has |

All of them include the web UI. Nothing else is needed on the server. No data or media is included, and no accounts exist until you create them in the first-run setup.

### The app (optional)

| You have | Download | Notes |
|---|---|---|
| Android phone or tablet | `pocket-nas-<version>-android.apk` | Open it on the phone to install. If the name ends in `-debug-signed`, see [Android](#android) |
| iPhone or iPad | `pocket-nas-<version>-ios.ipa` | If the name ends in `-UNSIGNED`, see [iPhone and iPad](#iphone-and-ipad) |
| Mac | `pocket-nas-<version>-macos.dmg` | If the name ends in `-UNSIGNED` or `-NOT-NOTARIZED`, see [Mac](#mac) |

The `.aab` file is for publishing on Google Play. You do not need it to install the app.

## Check your download

Each release has a `SHA256SUMS` file. It lists a fingerprint for every other file. If a file's fingerprint does not match, do not run it. Download it again.

Put `SHA256SUMS` in the same folder as the files, then:

```bash
# Linux
sha256sum -c SHA256SUMS --ignore-missing

# macOS
shasum -a 256 -c SHA256SUMS --ignore-missing
```

```powershell
# Windows (PowerShell). Compare the output with the line in SHA256SUMS.
certutil -hashfile .\pocket-nas-setup-1.2.3-windows-x64.exe SHA256
```

## "Unsigned" warnings

Signing an app with a certificate costs money and needs a developer account. Pocket NAS is a free project, so some files are not signed yet. The files that are unsigned say so in their name, or are covered below. Your computer warns you about any app it cannot verify. That is expected. It does not mean the file is bad.

Only bypass a warning when both are true:

1. You downloaded the file from the official [Releases page](https://github.com/all3n2601/pocket-nas/releases).
2. Its fingerprint matches `SHA256SUMS`.

### Windows

The installer and the `.exe` are not signed with a code-signing certificate. Windows SmartScreen may show **"Windows protected your PC"**.

1. Choose **More info**.
2. Choose **Run anyway**.

If you downloaded a `.zip`, right-click it, choose **Properties**, and tick **Unblock** before unzipping. That stops the warning on each file inside.

The installer asks for administrator permission because it installs into Program Files and can add a firewall rule.

### Mac

The macOS server archive is never notarized. The app is notarized only when its file name has no `-UNSIGNED` or `-NOT-NOTARIZED` in it. For anything that is not notarized, macOS says the app **"cannot be opened because Apple cannot check it for malicious software"**.

For the app (`.dmg`):

1. Open the `.dmg` and drag **Pocket NAS** into **Applications**.
2. Open **Pocket NAS** once. macOS blocks it. Close the message.
3. Open **System Settings > Privacy & Security**, scroll down, and choose **Open Anyway** next to Pocket NAS. Confirm with your password.

For the server archive, run this once in Terminal in the folder where you unpacked it. It clears the "downloaded from the internet" mark:

```bash
xattr -d com.apple.quarantine ./pocket-nas-server
```

Then start it with `./pocket-nas-server`.

### iPhone and iPad

An iPhone only runs apps signed by Apple or by a developer account you control. A file ending in `-UNSIGNED.ipa` is not signed at all. It **will not install** as it is. This is how Apple's system works, and it is not something the project can turn off.

To use it, re-sign it with your own free Apple ID using a sideloading tool such as [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io). Apps signed this way with a free Apple ID stop working after 7 days and must be signed again. A paid Apple Developer account lasts a year. These tools are not part of Pocket NAS and are made by other people.

If you do not want to sideload, use Pocket NAS in the Safari web browser on the iPhone. The web UI does nearly everything the app does. Phone photo backup is the exception.

A release that is signed (no `-UNSIGNED` in the name) is built with the project owner's Apple account and only installs on devices registered to it. See [RELEASING.md](../RELEASING.md).

### Android

If the name ends in `-debug-signed`, the project owner had not set up a release signing key. The app still installs and works. Android asks you to allow installs from the app you opened the file with. Choose **Settings**, allow it for that one install, then go back.

A debug-signed app cannot be updated by a properly signed release later. You would need to uninstall it first. Your files on the server are not affected, but you sign in to the app again.

## First start

1. Start the server.
   - Windows installer: open **Start Pocket NAS** from the Start menu.
   - Anything else: run `pocket-nas-server` (or `pocket-nas-server.exe`).
2. Open <http://127.0.0.1:8787> in a browser on the same computer.
3. Follow the setup screen. It asks you to create your account and pick the folders to share.
4. To reach it from your phone, put the phone on the same Wi-Fi and enter the computer's address in the app, for example `http://192.168.1.20:8787`.

The server keeps its database in your user profile, not in the program folder:

| System | Where |
|---|---|
| Windows (installer or `.zip`) | `%APPDATA%\PocketNAS` |
| macOS (server `.tar.gz`) | `~/Library/Application Support/PocketNAS` |
| Linux | A `data` folder next to the program |

`POCKET_NAS_DATA_DIR` (or `--data-dir`) always wins, and a `data` folder that already holds `hearth.db` next to the program keeps being used, so an upgrade never loses your accounts.

Uninstalling never deletes that folder or your shared files. See the [README](../README.md#settings) for the settings you can change, and [remote-access.md](remote-access.md) to reach the server from outside your home safely.
