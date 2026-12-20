#!/usr/bin/env bash
# Renders the Icon Composer icon to PNG files with Xcode's ictool.
# usage: export-icon.sh [output dir]
set -euo pipefail

OUT="${1:-build/icon}"
ICON="Library/Resources/AppIcon.icon"
mkdir -p "$OUT"

ICTOOL="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
if [ ! -x "$ICTOOL" ]; then
  ICTOOL="$(find /Applications -maxdepth 6 -path '*Icon Composer.app/Contents/Executables/ictool' 2>/dev/null | head -1)"
fi
if [ -z "$ICTOOL" ] || [ ! -x "$ICTOOL" ]; then
  echo "ictool not found" >&2
  exit 1
fi

render() {
  "$ICTOOL" "$ICON" --export-image --output-file "$1" --platform iOS --rendition "$2" \
    --width "$3" --height "$3" --scale 1
}

render "$OUT/icon.png" Default 512
for rendition in Default Dark TintedLight TintedDark ClearLight ClearDark; do
  render "$OUT/icon-$rendition.png" "$rendition" 1024 || echo "rendition $rendition is not available"
done
ls -l "$OUT"
