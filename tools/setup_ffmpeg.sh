#!/usr/bin/env bash
# setup_ffmpeg.sh
#
# Downloads a static arm64 FFmpeg build and places it in Assembler/Resources/.
# Run this once before building the Xcode project.
#
# Source: evermeet.cx (static macOS builds maintained by Evermeet).
#
# Usage:
#   chmod +x tools/setup_ffmpeg.sh
#   ./tools/setup_ffmpeg.sh

set -euo pipefail

DEST="$(dirname "$0")/../Assembler/Resources/ffmpeg"
TMP_ZIP="$(mktemp -t ffmpeg_XXXXXX).zip"

echo "Downloading FFmpeg static build (arm64/macOS)..."
curl -L "https://evermeet.cx/ffmpeg/getrelease/ffmpeg/zip" -o "$TMP_ZIP"

echo "Extracting..."
unzip -o "$TMP_ZIP" -d "$(dirname "$DEST")"
mv -f "$(dirname "$DEST")/ffmpeg" "$DEST" 2>/dev/null || true
chmod +x "$DEST"
rm -f "$TMP_ZIP"

echo "FFmpeg placed at: $DEST"
echo "Architecture: $(file "$DEST" | grep -o 'arm64\|x86_64' | head -1)"
