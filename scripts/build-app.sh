#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-release}"
VERSION="${GISPR_VERSION:-1.0.1}"
BUILD_NUMBER="${GISPR_BUILD_NUMBER:-2}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Gispr.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"
ICON_ICNS="$ROOT_DIR/assets/AppIcon.icns"

cd "$ROOT_DIR"

if [[ ! -f "$ICON_ICNS" ]]; then
  "$ROOT_DIR/scripts/generate-icon.sh"
fi

echo "Building GisprApp ($CONFIG)..."
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
EXECUTABLE="$BIN_DIR/GisprApp"

if [[ ! -x "$EXECUTABLE" ]]; then
  echo "Missing built executable: $EXECUTABLE" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$EXECUTABLE" "$MACOS_DIR/GisprApp"
chmod +x "$MACOS_DIR/GisprApp"
cp "$ICON_ICNS" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>GisprApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.gispr.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Gispr</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Gispr needs microphone access to record your voice for dictation and meetings.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Gispr captures system audio during meetings to transcribe remote participants.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>Gispr reads your calendars to show upcoming meetings, send reminders, and enrich meeting notes with attendee names and agenda details.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Gispr reads your calendars to show upcoming meetings, send reminders, and enrich meeting notes with attendee names and agenda details.</string>
</dict>
</plist>
EOF

SIGN_IDENTITY="${GISPR_CODESIGN_IDENTITY:-}"
SIGN_LABEL="$SIGN_IDENTITY"

if [[ -z "$SIGN_IDENTITY" ]]; then
  IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  MATCH_LINE="$(echo "$IDENTITIES" | grep -E '"(Apple Development|Developer ID Application):' | head -n 1 || true)"
  if [[ -n "$MATCH_LINE" ]]; then
    SIGN_IDENTITY="$(echo "$MATCH_LINE" | awk '{print $2}')"
    SIGN_LABEL="$(echo "$MATCH_LINE" | sed -n 's/.*"\(.*\)".*/\1/p')"
  else
    SIGN_IDENTITY="-"
    SIGN_LABEL="ad-hoc (-)"
  fi
fi

echo "Signing $APP_BUNDLE with $SIGN_LABEL..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"
touch "$APP_BUNDLE"
echo "Built $APP_BUNDLE"
