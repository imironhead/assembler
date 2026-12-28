#!/usr/bin/env bash
# Generate test assets for M1 acceptance testing.
# Requires: ffmpeg
#
# Output: tests/assets/
#   clip_a.mp4  - 10s, solid red,   1280x720, 30fps, with audio tone 440Hz
#   clip_b.mp4  - 15s, solid green, 1280x720, 30fps, with audio tone 550Hz
#   clip_c.mp4  - 8s,  solid blue,  1280x720, 30fps, with audio tone 660Hz
#   card_1.jpg  - 1280x720 black image with white text "Day 1"
#   music_a.m4a - 60s, sine wave 220Hz

set -e

OUTDIR="$(dirname "$0")/../tests/assets"
mkdir -p "$OUTDIR"

echo "Generating test clips..."

ffmpeg -y -f lavfi \
  -i "color=c=red:size=1280x720:rate=30" \
  -f lavfi -i "sine=frequency=440:sample_rate=44100" \
  -t 10 -c:v libx264 -c:a aac -shortest \
  "$OUTDIR/clip_a.mp4"

ffmpeg -y -f lavfi \
  -i "color=c=green:size=1280x720:rate=30" \
  -f lavfi -i "sine=frequency=550:sample_rate=44100" \
  -t 15 -c:v libx264 -c:a aac -shortest \
  "$OUTDIR/clip_b.mp4"

ffmpeg -y -f lavfi \
  -i "color=c=blue:size=1280x720:rate=30" \
  -f lavfi -i "sine=frequency=660:sample_rate=44100" \
  -t 8 -c:v libx264 -c:a aac -shortest \
  "$OUTDIR/clip_c.mp4"

echo "Generating test image card..."

ffmpeg -y -f lavfi \
  -i "color=c=black:size=1280x720" \
  -vframes 1 \
  -vf "drawtext=text='Day 1':fontcolor=white:fontsize=72:x=(w-text_w)/2:y=(h-text_h)/2" \
  "$OUTDIR/card_1.jpg"

echo "Generating test music..."

ffmpeg -y -f lavfi \
  -i "sine=frequency=220:sample_rate=44100" \
  -t 60 -c:a aac \
  "$OUTDIR/music_a.m4a"

echo "Done. Assets in $OUTDIR"
ls -lh "$OUTDIR"
