#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-${GISPR_VERSION:-1.0.2}}"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/Gispr.app"
DMG_PATH="$ROOT_DIR/dist/Gispr-${VERSION}-arm64.dmg"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/gispr-dmg.XXXXXX")"

cleanup() {
  rm -rf "$STAGE_DIR"
}
trap cleanup EXIT

GISPR_VERSION="$VERSION" "$ROOT_DIR/scripts/build-app.sh" release

cp -R "$APP_BUNDLE" "$STAGE_DIR/Gispr.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_PATH"
echo "Creating $DMG_PATH..."
hdiutil create \
  -volname "Gispr ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"
SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
echo "Built $DMG_PATH ($SIZE)"
echo "SHA-256: $SHA256"
