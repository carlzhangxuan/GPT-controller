#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product SenseGlow
bin=$(swift build -c release --show-bin-path)
version=$(plutil -extract CFBundleShortVersionString raw Assets/Info.plist)
mkdir -p dist
temp=$(mktemp -d "${TMPDIR:-/tmp}/senseglow-build.XXXXXXXX")
trap 'rm -rf "$temp"' EXIT
app="$temp/Sense Glow.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp -X "$bin/SenseGlow" "$app/Contents/MacOS/SenseGlow"
cp -X Assets/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
swift Scripts/Icon.swift "$temp/SenseGlow.iconset"
iconutil -c icns "$temp/SenseGlow.iconset" -o "$app/Contents/Resources/SenseGlow.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
archive="Sense-Glow-$version-macOS-$(uname -m).zip"
ditto -c -k --norsrc --keepParent "$app" "$temp/$archive"
ditto -x -k "$temp/$archive" "$temp/unpacked"
codesign --verify --strict --deep "$temp/unpacked/Sense Glow.app"
cp -X "$temp/$archive" dist/
(cd dist && shasum -a 256 "$archive" > SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
# Keep the app ready to launch alongside its verified archive.
ditto --norsrc "$temp/unpacked/Sense Glow.app" "dist/Sense Glow.app"
codesign --verify --strict --deep "dist/Sense Glow.app"
echo "Built dist/Sense Glow.app"
