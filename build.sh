#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Scripts/Signing.sh
if [[ -z "${SENSE_SPARKLE_DIR:-}" ]]; then sense_configure_signing development; fi
build=(swift build -c release)
if [[ -n "${SENSE_SPARKLE_DIR:-}" ]]; then
  build+=(-Xswiftc -DSENSE_SPARKLE -Xswiftc -F -Xswiftc "$SENSE_SPARKLE_DIR"
          -Xlinker -F -Xlinker "$SENSE_SPARKLE_DIR"
          -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
fi
"${build[@]}" --product SenseControl
bin="$("${build[@]}" --show-bin-path)"
app="${1:-dist}/Sense control.app"
iconset=".build/SenseControl.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
swift Scripts/Icon.swift "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/SenseControl.icns"
cp -X Sources/SenseControl/ChatGPT.json "$app/Contents/Resources/ChatGPT.json"
cp -X Sources/SenseControl/GoogleMeet.json "$app/Contents/Resources/GoogleMeet.json"
cp -X Sources/SenseControl/VoiceInput.json "$app/Contents/Resources/VoiceInput.json"
cp -X Sources/SenseControl/AppleMusic.json "$app/Contents/Resources/AppleMusic.json"
cp -X Sources/SenseControl/MXMaster4.png "$app/Contents/Resources/"
cp -RX Sources/SenseControl/Controller3D "$app/Contents/Resources/"
cp -X Assets/Info.plist "$app/Contents/Info.plist"
cp -X "$bin/SenseControl" "$app/Contents/MacOS/SenseControl"
if [[ -n "${SENSE_SPARKLE_DIR:-}" ]]; then
  # The distribution script embeds Sparkle and signs inside out.
  exit 0
fi
# Synced Documents folders can attach Finder metadata while the bundle is being built.
if xattr -p com.apple.FinderInfo "$app" >/dev/null 2>&1; then
  xattr -d com.apple.FinderInfo "$app"
fi
codesign --force "${sense_sign_args[@]}" --timestamp=none "$app"
codesign --verify --strict "$app"
sense_check_signing "$app"
echo "Built $app"
