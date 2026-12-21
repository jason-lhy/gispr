#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SVG_SOURCE="$ROOT_DIR/assets/AppIcon.svg"
ICNS_OUTPUT="$ROOT_DIR/assets/AppIcon.icns"

if [[ ! -f "$SVG_SOURCE" ]]; then
  echo "Missing source SVG: $SVG_SOURCE" >&2
  exit 1
fi

TMP_DIR="$(mktemp -d -t gispr-icon.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT
ICONSET_DIR="$TMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

render() {
  local size="$1"
  local filename="$2"
  rsvg-convert -w "$size" -h "$size" "$SVG_SOURCE" -o "$ICONSET_DIR/$filename"
}

render 16 icon_16x16.png
render 32 icon_16x16@2x.png
render 32 icon_32x32.png
render 64 icon_32x32@2x.png
render 128 icon_128x128.png
render 256 icon_128x128@2x.png
render 256 icon_256x256.png
render 512 icon_256x256@2x.png
render 512 icon_512x512.png
render 1024 icon_512x512@2x.png

iconutil -c icns "$ICONSET_DIR" -o "$ICNS_OUTPUT"
echo "Generated $ICNS_OUTPUT"
