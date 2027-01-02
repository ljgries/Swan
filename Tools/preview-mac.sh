#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
app="$stage/Swan Preview.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Swan/Assets.xcassets/AppIcon.appiconset/Swan.png "$app/Contents/Resources/Swan.png"
cat > "$app/Contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.swan.preview</string>
<key>CFBundleName</key><string>Swan Preview</string>
<key>CFBundleExecutable</key><string>SwanPreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>37</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
bash Tools/install-mac-icon.sh "$app"
xcrun swiftc -D SWAN_DEMO -module-cache-path /private/tmp/SwanPreviewModules Swan/*.swift -o "$app/Contents/MacOS/SwanPreview"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
cp -RX "$app" .
