#!/usr/bin/env bash
# Pocket NAS demo: one command to start a polished, safe, repeatable demo.
#
#   scripts/demo.sh            build if needed, create sample media, start, seed, print cheat sheet
#   scripts/demo.sh --reset    stop the demo server and wipe ONLY the demo folders
#   scripts/demo.sh --lan      listen on the Wi-Fi too, so a phone or Mac app can connect
#   scripts/demo.sh --open     open the web UI in your browser when ready
#   scripts/demo.sh --help
#
# Environment: PORT (default 8787), POCKET_NAS_DEMO_DIR (advanced, see docs/demo.md).
# The demo uses a throwaway data folder and generated media under .demo/ in this
# repository. Your real data/ folder and your real media are never read or written.

set -euo pipefail

DEMO_USER="demo"
DEMO_PASSWORD="pocket-demo-2026"   # replaced by a random one per run when --lan is used
MARKER_NAME=".pocket-nas-demo"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
PORT="${PORT:-8787}"
HOST="127.0.0.1"
LAN=0
DO_RESET=0
DO_OPEN=0

# ---------- output helpers ----------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  B=$'\033[1m'; D=$'\033[2m'; G=$'\033[32m'; Y=$'\033[33m'; R=$'\033[31m'; C=$'\033[36m'; N=$'\033[0m'
else
  B=""; D=""; G=""; Y=""; R=""; C=""; N=""
fi
say()  { printf '%s\n' "$*"; }
step() { printf '%s==>%s %s\n' "$B$C" "$N" "$*"; }
ok()   { printf '  %s✓%s %s\n' "$G" "$N" "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$N" "$*"; }
die()  { printf '%sError:%s %s\n' "$R$B" "$N" "$*" >&2; exit 1; }

usage() {
  sed -n '2,13p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

for arg in "$@"; do
  case "$arg" in
    --reset) DO_RESET=1 ;;
    --lan)   LAN=1 ;;
    --open)  DO_OPEN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; die "Unknown option: $arg" ;;
  esac
done

case "$PORT" in
  ''|*[!0-9]*) die "PORT must be a number between 1 and 65535 (got \"$PORT\")." ;;
esac
if [ "$PORT" -lt 1 ] || [ "$PORT" -gt 65535 ]; then
  die "PORT must be a number between 1 and 65535 (got \"$PORT\")."
fi

# ---------- demo folder safety ----------

# Resolve a path that may not exist yet: resolve its parent, keep the last name.
resolve_path() {
  local p="$1" parent base
  parent="$(dirname "$p")"; base="$(basename "$p")"
  [ -d "$parent" ] || return 1
  printf '%s/%s\n' "$(cd "$parent" && pwd -P)" "$base"
}

RAW_DEMO_DIR="${POCKET_NAS_DEMO_DIR:-$REPO_ROOT/.demo}"
[ -n "$RAW_DEMO_DIR" ] || die "POCKET_NAS_DEMO_DIR is empty."
DEMO_DIR="$(resolve_path "$RAW_DEMO_DIR")" || die "The parent folder of $RAW_DEMO_DIR does not exist."

TEMP_REAL="$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P || true)"
allowed=0
if [ "$DEMO_DIR" = "$REPO_ROOT/.demo" ]; then
  allowed=1
elif [ -n "$TEMP_REAL" ] && [ "$(dirname "$DEMO_DIR")" = "$TEMP_REAL" ]; then
  case "$(basename "$DEMO_DIR")" in pocket-nas-demo*) allowed=1 ;; esac
fi
if [ "$allowed" != 1 ]; then
  die "Refusing to use $DEMO_DIR as the demo folder.
       It must be $REPO_ROOT/.demo, or a folder named pocket-nas-demo* directly inside $TEMP_REAL."
fi
case "$DEMO_DIR" in
  ""|"/"|"$HOME"|"$REPO_ROOT"|"$REPO_ROOT/data"|"$REPO_ROOT/server"|"$REPO_ROOT/web") die "Refusing to use $DEMO_DIR as the demo folder." ;;
esac

DATA_DIR="$DEMO_DIR/data"
MEDIA_DIR="$DEMO_DIR/media"
LOG_FILE="$DEMO_DIR/server.log"
PID_FILE="$DEMO_DIR/server.pid"
MARKER="$DEMO_DIR/$MARKER_NAME"

# Make sure the demo folder is ours: missing, empty, or carrying our marker.
assert_demo_dir_is_ours() {
  [ -d "$DEMO_DIR" ] || return 0
  if [ ! -f "$MARKER" ] && [ -n "$(ls -A "$DEMO_DIR" 2>/dev/null)" ]; then
    die "$DEMO_DIR exists, is not empty and is not a Pocket NAS demo folder. Not touching it."
  fi
}

# Remove only what this script creates, inside the demo folder.
wipe_demo_dirs() {
  assert_demo_dir_is_ours
  [ -d "$DEMO_DIR" ] || return 0
  # make read-only files writable first (Windows-style archives, copied media)
  chmod -R u+w "${DEMO_DIR:?}/data" "${DEMO_DIR:?}/media" 2>/dev/null || true
  rm -rf "${DEMO_DIR:?}/data" "${DEMO_DIR:?}/media"
  rm -f "${DEMO_DIR:?}/server.log" "${DEMO_DIR:?}/server.err.log" "${DEMO_DIR:?}/server.pid" "${DEMO_DIR:?}/$MARKER_NAME"
  rmdir "$DEMO_DIR" 2>/dev/null || true
}

# ---------- server process handling ----------

SERVER_PID=""

is_demo_server_pid() {
  local pid="$1" cmd
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
  cmd="$(ps -p "$pid" -o command= 2>/dev/null || true)"
  case "$cmd" in *pocket-nas-server*) return 0 ;; *) return 1 ;; esac
}

stop_pid() {
  local pid="$1" i
  is_demo_server_pid "$pid" || return 0
  kill -TERM "$pid" 2>/dev/null || true
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.25
  done
  kill -KILL "$pid" 2>/dev/null || true
}

# A server left over from an earlier run (the terminal was closed, say).
stop_stale_server() {
  [ -f "$PID_FILE" ] || return 0
  local pid; pid="$(cat "$PID_FILE" 2>/dev/null || true)"
  if is_demo_server_pid "$pid"; then
    warn "Stopping the demo server from an earlier run (pid $pid)."
    stop_pid "$pid"
  fi
  rm -f "$PID_FILE"
}

cleanup() {
  trap - EXIT INT TERM
  if [ -n "$SERVER_PID" ]; then
    stop_pid "$SERVER_PID"
    [ -f "$PID_FILE" ] && rm -f "$PID_FILE"
    say ""
    say "${B}Demo server stopped.${N} Nothing is running. To wipe the demo files: scripts/demo.sh --reset"
  fi
}

# ---------- --reset ----------

if [ "$DO_RESET" = 1 ]; then
  step "Resetting the demo"
  assert_demo_dir_is_ours
  stop_stale_server
  if [ -d "$DEMO_DIR" ]; then
    wipe_demo_dirs
    ok "Removed the demo data and sample media in $DEMO_DIR"
  else
    ok "Nothing to reset ($DEMO_DIR does not exist)"
  fi
  say "  Your real data/ folder and media were not touched."
  exit 0
fi

# ---------- prerequisites ----------

step "Checking prerequisites"
missing=0

if command -v node >/dev/null 2>&1; then
  node_major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  if [ "$node_major" -ge 20 ]; then
    ok "Node.js $(node -v)"
  else
    warn "Node.js $(node -v) is too old. Pocket NAS needs Node.js 20 or newer: https://nodejs.org"; missing=1
  fi
else
  warn "Node.js is not installed. Install version 20 or newer: https://nodejs.org (macOS: brew install node)"; missing=1
fi
if command -v npm >/dev/null 2>&1; then ok "npm $(npm -v)"; else warn "npm is missing (it comes with Node.js)."; missing=1; fi
if command -v cargo >/dev/null 2>&1; then ok "Rust $(cargo --version | cut -d' ' -f2)"; else
  warn "Rust is not installed. Get it from https://rustup.rs and restart your terminal."; missing=1
fi
if [ "$missing" != 0 ]; then die "Install the items marked ! above, then run this again."; fi

FFMPEG_BIN="${POCKET_NAS_FFMPEG:-ffmpeg}"
if command -v "$FFMPEG_BIN" >/dev/null 2>&1; then
  ok "ffmpeg found (a sample video will be generated)"
else
  warn "ffmpeg not found: the sample video is skipped. Everything else works. macOS: brew install ffmpeg"
fi

# ---------- stop leftovers, check the port ----------

assert_demo_dir_is_ours
stop_stale_server

port_in_use() {
  (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null
}
if port_in_use; then
  die "Port $PORT is already in use by another program.
       Stop it, or pick another port:  PORT=8788 scripts/demo.sh"
fi

# ---------- build ----------

cd "$REPO_ROOT"

step "Web UI"
web_stale() {
  [ -f web/dist/index.html ] || return 0
  [ -n "$(find web/src web/index.html web/package.json web/package-lock.json web/vite.config.ts web/tsconfig.json -newer web/dist/index.html -print -quit 2>/dev/null)" ]
}
if [ ! -d web/node_modules ]; then
  say "  Installing web dependencies (first run only)..."
  (cd web && npm ci --no-audit --no-fund --loglevel=error) || die "npm install failed in web/."
fi
if web_stale; then
  say "  Building the web UI..."
  (cd web && npm run build --silent) || die "The web UI build failed. Run 'cd web && npm run build' to see why."
  ok "Web UI built"
else
  ok "Web UI is up to date"
fi

step "Server (release build)"
BIN_DIR="${CARGO_TARGET_DIR:-$REPO_ROOT/server/target}/release"
SERVER_BIN="$BIN_DIR/pocket-nas-server"
if [ ! -x "$SERVER_BIN" ]; then
  say "  First build compiles everything and takes a few minutes. Later runs skip this."
fi
# cargo itself decides what is stale, including the embedded web UI.
cargo build --release --manifest-path server/Cargo.toml --quiet || die "The server build failed. Run 'cd server && cargo build --release' to see why."
[ -x "$SERVER_BIN" ] || die "Built the server but could not find $SERVER_BIN."
ok "Server is up to date"

# ---------- fresh demo folders and sample media ----------

step "Creating throwaway demo folders in $DEMO_DIR"
wipe_demo_dirs
mkdir -p "$DATA_DIR" "$MEDIA_DIR"
printf 'Pocket NAS demo folder. Safe to delete with: scripts/demo.sh --reset\n' > "$MARKER"
node "$REPO_ROOT/scripts/demo-media.mjs" "$MEDIA_DIR" | sed 's/^/  /'

# ---------- start the server ----------

trap 'exit 0' INT TERM
trap cleanup EXIT

BASE_URL="http://127.0.0.1:$PORT"

# Start the server on the given address and wait until it listens.
start_server() {
  local bind_host="$1" i
  (
    cd "$DEMO_DIR"
    unset POCKET_NAS_PUBLIC_URL POCKET_NAS_TRUST_PROXY HEARTH_BIND NAS_BIND HEARTH_DATA_DIR NAS_DATA_DIR
    export POCKET_NAS_DATA_DIR="$DATA_DIR" POCKET_NAS_BIND="$bind_host:$PORT"
    # --no-tray: the demo is a terminal session, and the tray icon would add a second way to quit it.
    exec "$SERVER_BIN" --no-tray >>"$LOG_FILE" 2>&1
  ) &
  SERVER_PID=$!
  printf '%s\n' "$SERVER_PID" > "$PID_FILE"
  for i in $(seq 1 60); do
    kill -0 "$SERVER_PID" 2>/dev/null || { tail -n 20 "$LOG_FILE" >&2 || true; die "The server exited right away. Log: $LOG_FILE"; }
    (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null && return 0
    sleep 0.25
  done
  die "The server did not start listening on port $PORT. Log: $LOG_FILE"
}

# Seeding always happens on loopback only, so nobody else on the network can reach the
# open setup screen. With --lan the server is restarted on the Wi-Fi address afterwards.
step "Starting the server on 127.0.0.1:$PORT"
start_server 127.0.0.1

if [ "$LAN" = 1 ]; then
  DEMO_PASSWORD="demo-$(node -p "require('crypto').randomBytes(9).toString('hex')")"
fi

# ---------- seed through the public API ----------

step "Setting up the demo account, shares and sample data"
SEED_OUT="$(node "$REPO_ROOT/scripts/demo-seed.mjs" "$BASE_URL" "$MEDIA_DIR" "$DEMO_USER" "$DEMO_PASSWORD")" || {
  printf '%s\n' "$SEED_OUT" >&2
  tail -n 20 "$LOG_FILE" >&2 || true
  die "Seeding the demo failed. Server log: $LOG_FILE"
}
printf '%s\n' "$SEED_OUT" | grep '^  - ' || true
LINK_DOWNLOAD="$(printf '%s\n' "$SEED_OUT" | sed -n 's/^LINK_DOWNLOAD=//p')"

if [ "$LAN" = 1 ]; then
  step "Restarting the server on 0.0.0.0:$PORT (your Wi-Fi)"
  stop_pid "$SERVER_PID"
  HOST="0.0.0.0"
  start_server 0.0.0.0
fi

# ---------- addresses ----------

lan_ip() {
  local ip=""
  if command -v ipconfig >/dev/null 2>&1; then
    ip="$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || true)"
  fi
  if [ -z "$ip" ] && command -v hostname >/dev/null 2>&1; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}' || true)"
  fi
  printf '%s' "$ip"
}
LAN_IP="$(lan_ip)"

# ---------- cheat sheet ----------

HAS_VIDEO="$(cat "$MEDIA_DIR/.video" 2>/dev/null || echo 0)"
say ""
say "${B}${G}Pocket NAS demo is ready${N}"
say "  Open        ${B}$BASE_URL${N}"
if [ "$LAN" = 1 ]; then
  say "  Sign in     username ${B}$DEMO_USER${N}   password ${B}$DEMO_PASSWORD${N}   ${D}(random for this run, throwaway)${N}"
else
  say "  Sign in     username ${B}$DEMO_USER${N}   password ${B}$DEMO_PASSWORD${N}   ${D}(throwaway, local only)${N}"
fi
if [ "$HOST" = "0.0.0.0" ]; then
  if [ -n "$LAN_IP" ]; then
    say "  Phone / Mac ${B}http://$LAN_IP:$PORT${N}   ${Y}on your Wi-Fi: anyone there who has the password can sign in${N}"
  else
    say "  Phone / Mac listening on your Wi-Fi, but no LAN address was found. Check the Connect page."
  fi
else
  if [ -n "$LAN_IP" ]; then
    say "  Phone / Mac ${D}http://$LAN_IP:$PORT  (only works if you restart with --lan)${N}"
  else
    say "  Phone / Mac ${D}restart with --lan to let a phone on your Wi-Fi connect${N}"
  fi
fi
say ""
say "${B}Cheat sheet${N}"
say "  Home        free space, shares, 'Search vault'"
say "  Files       Photos / Documents / Media. Upload by drag and drop. Right-click or select for actions"
if [ "$HAS_VIDEO" = "1" ]; then
  say "  Video       Media > Videos > Test pattern (generated).mp4, drag the seek bar"
else
  say "  Video       no ffmpeg, so no sample video. Upload your own MP4 or WebM to show seeking"
fi
say "  Search      try:  budget   ·   tram   ·   quarterly   (matches names and text inside files)"
say "  Tidy up     Duplicates, Large files (100 MB+), Old files, Junk. Everything goes to Trash"
say "  Favorites   5 starred items.  Tags: Lisbon 2026, Receipts, To review"
say "  Trash       1 file waiting: Documents > Old drafts > obsolete-notes.txt"
say "  Share link  $LINK_DOWNLOAD"
say "  Albums and playlists: 2 albums and 1 playlist, visible in the phone / Mac app"
say "  Assistant   needs your own API key. Skip it live unless you configured one"
say ""
say "  Server log  $LOG_FILE"
say "  ${B}Press Ctrl+C to stop the server.${N}  Wipe the demo files afterwards:  scripts/demo.sh --reset"
say ""

if [ "$DO_OPEN" = 1 ]; then
  if command -v open >/dev/null 2>&1; then open "$BASE_URL" || true
  elif command -v xdg-open >/dev/null 2>&1; then xdg-open "$BASE_URL" >/dev/null 2>&1 || true; fi
fi

# ---------- run until Ctrl+C ----------

wait "$SERVER_PID" 2>/dev/null || true
if ! kill -0 "$SERVER_PID" 2>/dev/null; then
  # The server stopped on its own.
  SERVER_PID=""
  rm -f "$PID_FILE"
  tail -n 20 "$LOG_FILE" >&2 || true
  die "The server stopped unexpectedly. Log: $LOG_FILE"
fi
