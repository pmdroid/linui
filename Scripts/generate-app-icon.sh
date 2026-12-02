#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

if ! command -v iconutil >/dev/null 2>&1; then
  echo "iconutil is required. Run this script on macOS." >&2
  exit 1
fi

if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo "rsvg-convert is required. Install it with brew install librsvg." >&2
  exit 1
fi

master=App/Icon/LinUI.svg
iconset=App/LinUI.iconset
mkdir -p "$iconset"

for size in 16 32 128 256 512; do
  name="icon_${size}x${size}"
  retina_size=$((size * 2))
  rsvg-convert -w "$size" -h "$size" -o "$iconset/$name.png" "$master"
  rsvg-convert -w "$retina_size" -h "$retina_size" -o "$iconset/$name@2x.png" "$master"
done

iconutil -c icns "$iconset" -o App/LinUI.icns
