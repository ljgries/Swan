#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
device=${1:-booted}
if [ "$device" = booted ]; then
    device=$(xcrun simctl list devices booted | sed -nE '/iPhone/s/.*\(([0-9A-F-]{36})\) \(Booted\).*/\1/p' | head -1)
fi
: "${device:?Boot an iPhone simulator or supply its UDID}"
derived=$(mktemp -d)
destination="platform=iOS Simulator,id=$device"
xcodebuild -quiet -project Orbit.xcodeproj -scheme Orbit -configuration Debug -destination "$destination" -derivedDataPath "$derived" build
xcrun simctl install "$device" "$derived/Build/Products/Debug-iphonesimulator/Orbit.app"
xcodebuild -project Tools/UITests/OrbitUITests.xcodeproj -scheme OrbitUITests -destination "$destination" -derivedDataPath "$derived/UI" -parallel-testing-enabled NO test
