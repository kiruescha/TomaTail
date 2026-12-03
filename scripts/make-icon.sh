#!/bin/bash
# Makes Icon/AppIcon.icns (every size macOS asks for) from one 1024x1024 PNG.
#
#   scripts/make-icon.sh                     # from Icon/AppIcon-1024.png
#   scripts/make-icon.sh ~/Desktop/new.png   # use a new drawing (copied in)
#   scripts/make-icon.sh --fit ~/Desktop/new.png   # art with its own rounded
#                                            # tile and a margin (e.g. from
#                                            # ChatGPT): cut out and fitted to
#                                            # Apple's grid by fit-icon.swift
#   scripts/make-icon.sh --placeholder       # re-render the gecko placeholder
#
# A drawing for the icon: 1024x1024 PNG with transparency. For the macOS look,
# keep the artwork inside an 824x824 rounded square centred on the canvas
# (100 px margin all round, ~185 px corner radius) and leave the margin clear;
# macOS does not mask or round it for you. Then rebuild with make-app.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
SRC=Icon/AppIcon-1024.png
if [ "${1:-}" = "--fit" ]; then
  swift scripts/fit-icon.swift "$2" "$SRC"
elif [ "${1:-}" = "--placeholder" ]; then
  swift run -c release gecko-preview Icon --icon
elif [ -n "${1:-}" ]; then
  cp "$1" "$SRC"
fi
W=$(sips -g pixelWidth "$SRC" | awk '/pixelWidth/ {print $2}')
H=$(sips -g pixelHeight "$SRC" | awk '/pixelHeight/ {print $2}')
[ "$W" = 1024 ] && [ "$H" = 1024 ] || echo "Note: $SRC is ${W}x${H}; 1024x1024 looks best." >&2

SET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SRC" --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$SRC" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o Icon/AppIcon.icns
rm -rf "$(dirname "$SET")"
echo "Wrote Icon/AppIcon.icns"
