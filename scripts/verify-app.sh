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

echo "==> Verifying AppIcon.icns"
test -s "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
ls -lh "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Verifying code signature"
codesign --verify --verbose=2 "$APP_BUNDLE"
echo "==> Designated Requirement"
codesign -dr - "$APP_BUNDLE"

echo "==> Running launch smoke test"
STDERR_LOG="$(mktemp -t gispr-smoke.XXXXXX)"
"$EXECUTABLE" 2>"$STDERR_LOG" &
APP_PID=$!
trap 'if kill -0 "$APP_PID" 2>/dev/null; then kill "$APP_PID" 2>/dev/null || true; wait "$APP_PID" 2>/dev/null || true; fi; rm -f "$STDERR_LOG"' EXIT

sleep 2
if ! kill -0 "$APP_PID" 2>/dev/null; then
  echo "Smoke test failed: GisprApp exited within 2 seconds." >&2
  if [[ -s "$STDERR_LOG" ]]; then
    cat "$STDERR_LOG" >&2
  fi
  exit 1
fi

WINDOW_CHECK="$(swift -e '
import CoreGraphics
import Foundation
let targetPID = Int(CommandLine.arguments[1]) ?? -1
guard let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else {
    print("FAIL: unable to query CGWindowListCopyWindowInfo")
    exit(2)
}
let matches = list.filter { info in
    guard (info[kCGWindowOwnerPID as String] as? Int) == targetPID else { return false }
    guard let bounds = info[kCGWindowBounds as String] as? [String: Any] else { return false }
    let width = (bounds["Width"] as? Double) ?? 0
    let height = (bounds["Height"] as? Double) ?? 0
    return width >= 400 && height >= 300
}
guard let first = matches.first, let bounds = first[kCGWindowBounds as String] as? [String: Any] else {
    print("FAIL: no visible window >= 400x300 for PID \(targetPID)")
    exit(1)
}
let w = Int((bounds["Width"] as? Double) ?? 0)
let h = Int((bounds["Height"] as? Double) ?? 0)
print("OK: visible window \(w)x\(h)")
' "$APP_PID")" || {
  echo "Smoke test failed: $WINDOW_CHECK" >&2
  if [[ -s "$STDERR_LOG" ]]; then
    cat "$STDERR_LOG" >&2
  fi
  exit 1
}

echo "Smoke test passed: GisprApp stayed alive (PID $APP_PID) with $WINDOW_CHECK."
