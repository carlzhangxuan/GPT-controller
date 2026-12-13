#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product SenseControl
bin="$(swift build -c release --show-bin-path)"
app="${1:-dist}/Sense control.app"
iconset=".build/SenseControl.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
swift Scripts/Icon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/SenseControl.icns"
cp -X Sources/SenseControl/ChatGPT.json "$app/Contents/Resources/ChatGPT.json"
cp -X Sources/SenseControl/GoogleMeet.json "$app/Contents/Resources/GoogleMeet.json"
cp -X Assets/Info.plist "$app/Contents/Info.plist"
cp -X "$bin/SenseControl" "$app/Contents/MacOS/SenseControl"
# Synced Documents folders can attach Finder metadata while the bundle is being built.
if xattr -p com.apple.FinderInfo "$app" >/dev/null 2>&1; then
  xattr -d com.apple.FinderInfo "$app"
fi
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict "$app"
echo "Built $app"
