# Backing up and restoring Pocket NAS

Pocket NAS keeps its own settings in one small database file, `hearth.db`, in the data folder. This page explains how to back it up, where the copies are, and how to get it back.

## What a backup contains, and what it does not

**Contains:** user accounts (with password hashes), the list of shared folders, tags, favorites, albums, playlists, file version records, trash records, the activity log and the assistant settings.

**Does not contain:**

- **Your files.** Photos, videos and documents live in the folders you shared, not in the database. Back those folders up separately (another disk, Time Machine, File History, `rsync`). Without them, a restored database points at nothing.
- Sign-in sessions and **agent access tokens** (MCP). After a restore everyone signs in again and agents need new tokens. This holds for every backup, including the automatic ones.
- **Share links** in a *downloaded* backup. A link's token is the only thing needed to open the file, so it never leaves the machine in a download (automatic copies on the same machine keep them). Create the links again after restoring a download.
- The search index and the duplicate finder's cache. They are rebuilt by the server after a restore.
- Unfinished uploads.
- **The assistant API key.** The key is stored encrypted in the database, but the secret that decrypts it is a separate file in the data folder (`.hearth-ai-key`). A downloaded backup has the stored key blanked, so even someone who holds both the backup and some other copy of the data folder gets nothing. After a restore, open Assistant settings and enter the API key again. Automatic backups (below) stay on the same machine next to the key file and do keep it.
- The key file itself, the converted-video cache and the trash folders on the shares.

## The backup file is sensitive

A backup holds everyone's **password hashes**. Anyone with the file can try to crack the passwords offline. (Share link and agent tokens are left out of a download, so they cannot be used from a copy.) The automatic copies in the data folder do hold the share links. So:

- Keep it somewhere only you can open (an encrypted disk or a password manager's attachment storage).
- Do not email it, put it in a public cloud folder or attach it to a bug report.
- Delete copies you no longer need.

## Download a backup

Sign in as the owner or an admin, go to **Settings > Server > Database backup** and press **Download backup**. The file is named `pocket-nas-backup-YYYYMMDD-HHMMSS.db`. You can make one every 30 seconds at most.

## Automatic backups

The server makes its own backup once a day and when it stops cleanly (if the newest one is over a day old). Copies are in `backups` inside the data folder (shown in **Settings > Server**), named `pocket-nas-backup-<date>T<time>Z.db`. The newest 7 are kept.

| Variable | What it does | Default |
|---|---|---|
| `POCKET_NAS_BACKUP_KEEP` | How many automatic backups to keep. `0` turns them off | `7` |

These copies live on the same disk as the database. They protect you from a mistake or a bad update, not from a dead disk. Copy the `backups` folder (or a downloaded backup) to another disk now and then.

## Restore

You need the command line on the computer that runs Pocket NAS.

1. **Stop Pocket NAS** (tray menu, or Ctrl-C in its window). The restore takes the same lock the server uses for the data folder, so it refuses to run, with a message and a non-zero exit, while a server is running, and also while anything else has the database open.
2. Run the server program with `--restore-db` and the backup file:

   ```bash
   pocket-nas-server --restore-db /path/to/pocket-nas-backup-20261226-101500.db
   ```

   When you run from source, use `cargo run -- --restore-db /path/to/file.db` inside `server`. Use the same `POCKET_NAS_DATA_DIR` as when you normally run the server.

3. The command checks the file first (it is a real SQLite database, passes its integrity check, comes from this or an older version, and has the expected tables). If anything is wrong it stops and **changes nothing**.
4. Your current database is not deleted. It is renamed `hearth.db.before-restore-<date>` in the data folder, and the backup becomes the new `hearth.db`.
5. Start Pocket NAS. Sign in again, and enter the assistant API key again if you use one.

To undo a restore, stop the server and rename `hearth.db.before-restore-<date>` back to `hearth.db` (together with its `-wal` and `-shm` files if present, with the same suffix).

A backup made by a **newer** version of Pocket NAS than the one you run is refused. Update the program first.

## Versions and updates

The database records a schema version. When you update Pocket NAS, the new version upgrades the database itself at start-up. If you start an **older** version on a database that a newer one has upgraded, it refuses to start and says so, rather than risk damaging it. Update the program, or restore an older backup.

## Abandoned uploads

If a phone or browser stops in the middle of a large upload, the half-finished file waits in `uploads` inside the data folder. The server removes those leftovers at start-up and then every hour once they have seen no data for 24 hours. Change the time with `POCKET_NAS_UPLOAD_TTL_HOURS` (whole hours, minimum 1). An upload that is still receiving data is never removed.
