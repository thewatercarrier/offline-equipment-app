#!/usr/bin/env bash
# Demo launcher:  ./demo.sh ipad   or   ./demo.sh iphone
#  1. Starts the server in the background if it is not running (output goes to server.log)
#  2. Opens the chosen simulator
#  3. Runs the app on that simulator (flutter run)
# On exit (q or Ctrl+C) the server started by this script is stopped too.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"

case "${1:-ipad}" in
  ipad)   DEVICE="iPad Pro 11-inch" ;;
  iphone) DEVICE="iPhone 18 Pro" ;;
  *) echo "Usage: ./demo.sh ipad|iphone"; exit 1 ;;
esac

# --- 1. Server
SERVER_PID=""
if curl -s -o /dev/null --max-time 1 http://localhost:8080/setup; then
  echo "• Server is already running (localhost:8080)."
else
  echo "• Starting the server..."
  (cd "$ROOT/server" && dart pub get >/dev/null && \
   exec dart run bin/server.dart ../example_setup.json 8080) > "$ROOT/server.log" 2>&1 &
  SERVER_PID=$!
  trap '[ -n "$SERVER_PID" ] && kill $SERVER_PID 2>/dev/null; echo "• Server stopped."' EXIT
  for _ in $(seq 1 30); do
    curl -s -o /dev/null --max-time 1 http://localhost:8080/setup && break
    sleep 1
  done
  echo "  Server log: tail -f server.log"
fi

# --- 2. Simulator
UDID=$(xcrun simctl list devices available | grep "$DEVICE" | head -1 | grep -oE '[0-9A-F-]{36}')
if [ -z "$UDID" ]; then echo "✗ Simulator '$DEVICE' not found."; exit 1; fi
echo "• Simulator: $DEVICE ($UDID)"
xcrun simctl boot "$UDID" 2>/dev/null || true
open -a "Device Hub" 2>/dev/null || true

# --- 3. App
cd "$ROOT/app"
flutter run -d "$UDID"
