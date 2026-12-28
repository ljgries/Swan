#!/bin/bash
set -eu
app="$1"
icons="$(dirname "$app")/Orbit.iconset"
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    for scale in 1 2; do
        pixels=$((size * scale))
        suffix=""
        if [ "$scale" = 2 ]; then suffix="@2x"; fi
        sips -z "$pixels" "$pixels" "$app/Contents/Resources/Orbit.png" \
            --out "$icons/icon_${size}x${size}${suffix}.png" >/dev/null
    done
done
iconutil -c icns -o "$app/Contents/Resources/Orbit.icns" "$icons"
plutil -insert CFBundleIconFile -string Orbit.icns "$app/Contents/Info.plist"
