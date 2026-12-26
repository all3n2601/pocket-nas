Flutter client for Pocket NAS (iOS, Android, macOS). The HTTP contract is `../API.md`. The app sends `Authorization: Bearer` and stores the token in secure storage.

Files can be renamed, moved, copied and downloaded as a zip (single item or multi-select).

Files can be starred and tagged (individually or in bulk), with a Favorites & tags screen for browsing and managing tags.

Share links (download or upload drop, with optional password and expiry) can be created from a file or folder's action sheet and managed (copy or revoke) from the Share links screen.

Albums and playlists live under Collections in the Files toolbar: create and delete them, view their items, and add files from a file's action sheet or from a multi-selection. Tapping an item jumps to its folder.

Text and code files open in a preview screen (the first 256 KB, as the server serves it), and audio files play in an in-app player with seeking. Both fall back to download when they cannot be shown.

Agent access (MCP tokens for AI agents) is managed in the web UI only, under Settings.

Not in the app yet: database backup and restore (use the web UI, Settings > Server; see `../docs/backup-and-restore.md`), user accounts, the activity log, file versions, disk health, the Connect page and the assistant.
