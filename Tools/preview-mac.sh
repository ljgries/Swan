#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
app="$stage/Swan Preview.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Orbit/Assets.xcassets/AppIcon.appiconset/Orbit.png "$app/Contents/Resources/Orbit.png"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.orbit.preview</string>
<key>CFBundleName</key><string>Swan Preview</string>
<key>CFBundleExecutable</key><string>SwanPreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>36</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
bash Tools/install-mac-icon.sh "$app"
xcrun swiftc -D ORBIT_DEMO -module-cache-path /private/tmp/OrbitPreviewModules Orbit/*.swift -o "$app/Contents/MacOS/SwanPreview"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
cp -RX "$app" .
