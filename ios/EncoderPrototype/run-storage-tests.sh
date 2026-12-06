#!/usr/bin/env bash
# Linux-only fault injection; uses the production adapter, system LAME and FFmpeg.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
ADAPTER="$ROOT/../Packages/ShelfMP3Encoder/Adapter"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
cc -std=c11 -Wall -Wextra -Werror -I"$ADAPTER/include" -I"$ROOT/include" \
  "$ADAPTER/ShelfEncoder.c" "$ROOT/test_storage_errors.c" \
  -Wl,--wrap=fwrite,--wrap=fflush,--wrap=fclose -l:libmp3lame.so.0 -lm -o "$OUT/test"
cd "$OUT"
./test
ffprobe -v error -show_entries stream=codec_name,bit_rate,channels -show_entries format=duration -of json valid.mp3
ffmpeg -v error -i valid.mp3 -f null -
ffmpeg -v error -i legacy.mp3 -f null -
