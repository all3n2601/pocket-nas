#!/usr/bin/env bash
# Smoke-test a built Pocket NAS server binary. Fails if the web UI is not embedded.
#
# Usage: smoke-server.sh /path/to/pocket-nas-server[.exe]
#
# Copies the binary into an empty temp folder and runs it from there, on a free port and
# with a throwaway data folder, so it cannot find a web/dist folder on disk. If GET / then
# returns the web UI, the UI is embedded in the binary itself.
set -euo pipefail

bin="${1:?usage: smoke-server.sh /path/to/pocket-nas-server}"
work="$(mktemp -d)"
log="$work/server.log"
pid=""

case "$bin" in *.exe) ext=".exe" ;; *) ext="" ;; esac
exe="$work/run/server-under-test$ext"

# Native Windows programs need Windows-style paths in environment variables.
native() { if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s' "$1"; fi; }

free_port() {
  if command -v python3 >/dev/null 2>&1; then
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()' && return
  fi
  echo $((20000 + RANDOM % 20000))
}
port="$(free_port)"

cleanup() {
  if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; fi
  if [ -n "$ext" ] && command -v taskkill >/dev/null 2>&1; then
    taskkill //F //IM "server-under-test$ext" >/dev/null 2>&1 || true
  fi
  sleep 1
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$work/run" "$work/data"
cp "$bin" "$exe"
chmod +x "$exe"

(
  cd "$work/run"
  export POCKET_NAS_BIND="127.0.0.1:$port"
  POCKET_NAS_DATA_DIR="$(native "$work/data")"
  export POCKET_NAS_DATA_DIR
  exec "./server-under-test$ext" >"$log" 2>&1
) &
pid=$!

ready=0
for _ in $(seq 1 60); do
  if curl -fsS "http://127.0.0.1:$port/healthz" -o "$work/healthz.json" 2>/dev/null; then
    ready=1
    break
  fi
  if ! kill -0 "$pid" 2>/dev/null; then break; fi
  sleep 1
done

if [ "$ready" -ne 1 ]; then
  echo "::error::Server never answered /healthz on port $port. Server log follows." >&2
  cat "$log" >&2 || true
  exit 1
fi
echo "GET /healthz -> $(cat "$work/healthz.json")"

curl -fsS "http://127.0.0.1:$port/" -o "$work/index.html"
if grep -q "web UI has not been built" "$work/index.html" || ! grep -qi "<html" "$work/index.html"; then
  echo "::error::The web UI is NOT embedded in this binary (GET / did not return the app). Was web/dist built before cargo build?" >&2
  head -c 300 "$work/index.html" >&2 || true
  exit 1
fi
echo "GET / -> HTML, $(wc -c <"$work/index.html" | tr -d ' ') bytes: the web UI is embedded."
