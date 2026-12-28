#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
app="$stage/Orbit Preview.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Orbit/Assets.xcassets/AppIcon.appiconset/Orbit.png "$app/Contents/Resources/Orbit.png"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.orbit.preview</string>
<key>CFBundleName</key><string>Orbit Preview</string>
<key>CFBundleExecutable</key><string>OrbitPreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>16</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
xcrun swiftc -D ORBIT_DEMO -module-cache-path /private/tmp/OrbitPreviewModules Orbit/*.swift -o "$app/Contents/MacOS/OrbitPreview"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
cp -RX "$app" .
