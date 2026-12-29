#!/bin/bash
# Resize the supplied artwork directly for each macOS point size and scale.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
cp icons/LGMacDisplay.png app_icon.icon/Assets/LGMacDisplay.png
iconset="$work/AppIcon.iconset"
mkdir "$iconset"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" icons/LGMacDisplay.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    pixels=$((size * 2))
    sips -z "$pixels" "$pixels" icons/LGMacDisplay.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o Sources/LGMacDisplay/Resources/AppIcon.icns
