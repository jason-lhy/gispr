#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-debug}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Gispr.app"
EXECUTABLE="$APP_BUNDLE/Contents/MacOS/GisprApp"

cd "$ROOT_DIR"

echo "==> Running unit tests"
swift test

echo "==> Building app bundle ($CONFIG)"
"$ROOT_DIR/scripts/build-app.sh" "$CONFIG"

echo "==> Verifying Info.plist"
plutil -lint "$APP_BUNDLE/Contents/Info.plist"

echo "==> Verifying code signature"
codesign --verify --verbose=2 "$APP_BUNDLE"

echo "==> Running launch smoke test"
"$EXECUTABLE" >/dev/null 2>&1 &
APP_PID=$!
trap 'if kill -0 "$APP_PID" 2>/dev/null; then kill "$APP_PID" 2>/dev/null || true; wait "$APP_PID" 2>/dev/null || true; fi' EXIT

sleep 2
if ! kill -0 "$APP_PID" 2>/dev/null; then
  echo "Smoke test failed: GisprApp exited within 2 seconds." >&2
  exit 1
fi

echo "Smoke test passed: GisprApp stayed alive (PID $APP_PID)."
