#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
app="$stage/Swan.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Orbit/Assets.xcassets/AppIcon.appiconset/Orbit.png "$app/Contents/Resources/Orbit.png"
info="$app/Contents/Info.plist"
cp Tools/Info.plist "$info"
plutil -insert CFBundleExecutable -string Swan "$info"
plutil -insert CFBundleName -string Swan "$info"
plutil -insert CFBundlePackageType -string APPL "$info"
plutil -insert CFBundleVersion -string 35 "$info"
bash Tools/install-mac-icon.sh "$app"
xcrun swiftc -module-cache-path /private/tmp/OrbitPreviewModules Orbit/*.swift -o "$app/Contents/MacOS/Swan"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --keepParent "$app" Swan-Mac.zip
if [ -d Swan.app ]; then
    mv Swan.app "$stage/Previous.app"
    echo "Previous Mac build saved at $stage/Previous.app"
fi
cp -RX "$app" .
codesign --verify Swan.app
