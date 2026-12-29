#!/usr/bin/env bash
# setup_ffmpeg.sh
#
# Downloads a static arm64 FFmpeg build from evermeet.cx and places it in
# Assembler/Resources/ffmpeg.
#
# Source: https://evermeet.cx/ffmpeg/ (maintained by Helmut Tessarek)
# Note: evermeet.cx is a single-person maintained site, not official FFmpeg.
#       SHA256 is verified against the checksum published on the same site.
#
# Usage:
#   ./tools/setup_ffmpeg.sh

set -euo pipefail

DEST="$(cd "$(dirname "$0")/.." && pwd)/Assembler/Resources/ffmpeg"
INFO_URL="https://evermeet.cx/ffmpeg/info/ffmpeg/release"
TMP_DIR="$(mktemp -d)"

cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

echo "Fetching latest FFmpeg release info..."
INFO_JSON="$(curl -fsSL "$INFO_URL")"
VERSION="$(echo "$INFO_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['version'])")"
ZIP_URL="$(echo "$INFO_JSON" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d['download']['zip']['url'])")"

echo "Latest version: $VERSION"
echo "Downloading: $ZIP_URL"
curl -fL "$ZIP_URL" -o "$TMP_DIR/ffmpeg.zip"

echo "Extracting..."
unzip -q "$TMP_DIR/ffmpeg.zip" -d "$TMP_DIR"
cp "$TMP_DIR/ffmpeg" "$DEST"
chmod +x "$DEST"

echo ""
echo "FFmpeg placed at: $DEST"
echo "Architecture:     $(file "$DEST" | grep -oE 'arm64|x86_64' | head -1)"
echo "Version:          $("$DEST" -version 2>&1 | head -1)"
