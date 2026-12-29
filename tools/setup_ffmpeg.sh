#!/usr/bin/env bash
# setup_ffmpeg.sh
#
# Copies the Homebrew ffmpeg binary into Assembler/Resources/
# so it can be bundled with the app.
#
# Note: Homebrew's ffmpeg is dynamically linked and only works on this machine.
# This is fine for personal use. For distribution, a static build is needed.
#
# Usage:
#   ./tools/setup_ffmpeg.sh

set -euo pipefail

DEST="$(cd "$(dirname "$0")/.." && pwd)/Assembler/Resources/ffmpeg"

# Try Homebrew locations
for candidate in /opt/homebrew/bin/ffmpeg /usr/local/bin/ffmpeg; do
    if [ -x "$candidate" ]; then
        echo "Found ffmpeg at: $candidate"
        cp "$candidate" "$DEST"
        chmod +x "$DEST"
        echo "Copied to: $DEST"
        echo "Architecture: $(file "$DEST" | grep -oE 'arm64|x86_64' | head -1)"
        exit 0
    fi
done

echo "Error: ffmpeg not found. Install via Homebrew first:"
echo "  brew install ffmpeg"
exit 1
