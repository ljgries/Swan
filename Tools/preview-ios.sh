#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
derived=$(mktemp -d)
phone=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
data=json.load(sys.stdin)["devices"]
devices=[p for runtime,items in data.items() if runtime.endswith("iOS-27-3") for p in items if p["name"].startswith("iPhone")]
devices.sort(key=lambda d:(d["state"]!="Booted",d["name"]!="iPhone 18 Pro"))
print(devices[0]["udid"] if devices else "")')
if [[ -z "$phone" ]]; then
  phone=$(xcrun simctl create "Orbit iPhone 18 Pro" com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro com.apple.CoreSimulator.SimRuntime.iOS-27-3)
fi
xcrun simctl bootstatus "$phone" -b
hub="$(xcode-select -p)/../Applications/DeviceHub.app"
if [[ -d "$hub" ]]; then
  open "$hub"
else
  open -a Simulator --args -CurrentDeviceUDID "$phone"
fi
xcodebuild -quiet -project Orbit.xcodeproj -scheme Orbit -configuration Debug -destination "platform=iOS Simulator,id=$phone" -derivedDataPath "$derived" build
xcrun simctl install "$phone" "$derived/Build/Products/Debug-iphonesimulator/Orbit.app"
xcrun simctl launch --terminate-running-process "$phone" com.example.OrbitRing
echo "Running Orbit on $phone"
