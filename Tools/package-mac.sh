#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
app="$stage/Orbit.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Orbit/Assets.xcassets/AppIcon.appiconset/Orbit.png "$app/Contents/Resources/Orbit.png"
info="$app/Contents/Info.plist"
cp Tools/Info.plist "$info"
plutil -insert CFBundleExecutable -string Orbit "$info"
plutil -insert CFBundleName -string Orbit "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert CFBundleVersion -string 18 "$info"
xcrun swiftc -module-cache-path /private/tmp/OrbitPreviewModules Orbit/*.swift -o "$app/Contents/MacOS/Orbit"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --keepParent "$app" Orbit-Mac.zip
if [ -d Orbit.app ]; then
    mv Orbit.app "$stage/Previous.app"
    echo "Previous Mac build saved at $stage/Previous.app"
fi
cp -RX "$app" .
codesign --verify Orbit.app
