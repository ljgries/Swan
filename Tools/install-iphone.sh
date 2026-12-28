#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
phone=${1:?Pass the paired iPhone identifier}
derived=$(mktemp -d)
xcodebuild -quiet -project Orbit.xcodeproj -scheme Orbit -configuration Debug \
  -destination "platform=iOS,id=$phone" -derivedDataPath "$derived" \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
app="$derived/Build/Products/Debug-iphoneos/Orbit.app"
codesign --verify --strict "$app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
xcrun devicectl device install app --device "$phone" "$app"
xcrun devicectl device process launch --device "$phone" "$bundle"
