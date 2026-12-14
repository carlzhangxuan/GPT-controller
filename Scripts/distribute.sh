#!/bin/bash
# Build an update-enabled package. Never creates a GitHub release or changes an installed app.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "$*" >&2; exit 1; }
mode=${1:-}
account=com.carlzhangxuan.SenseControl
base=https://github.com/carlzhangxuan/GPT-controller/releases
case "$mode" in
  rehearse|init-key|local) ;;
  github)
    [[ -z "$(git status --porcelain)" ]] || fail "Package the committed source from a clean checkout."
    ;;
  release)
    [[ ${DEVELOPER_ID:-} == "Developer ID Application: "* ]] || fail "Set DEVELOPER_ID to the complete Developer ID Application identity."
    : "${NOTARY_PROFILE:?Set the notarytool keychain profile}" "${SPARKLE_PUBLIC_KEY:?Set the expected Sparkle public key}"
    [[ -z "$(git status --porcelain)" ]] || fail "Release from a clean checkout."
    security find-identity -v -p codesigning | grep -F "\"$DEVELOPER_ID\"" >/dev/null || fail "Signing identity unavailable."
    ;;
  *) fail "Usage: $0 rehearse | init-key | local | github | release" ;;
esac
[[ "$(uname -m)" == arm64 ]] || fail "Build on Apple silicon without Rosetta."
tmp=$(mktemp -d /private/tmp/sense-control.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
archive=${SPARKLE_ARCHIVE:-"$tmp/sparkle.zip"}
if [[ -z ${SPARKLE_ARCHIVE:-} ]]; then
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
    https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip -o "$archive"
fi
digest=4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a
[[ "$(shasum -a 256 < "$archive" | cut -d' ' -f1)" == "$digest" ]] || fail "Sparkle checksum mismatch."
ditto -x -k "$archive" "$tmp/sdk"
tools="$tmp/sdk/bin"
sdk="$tmp/sdk/Sparkle.xcframework/macos-arm64_x86_64"
codesign --verify --strict --deep "$sdk/Sparkle.framework"
if [[ $mode == init-key ]]; then
  "$tools/generate_keys" --account "$account"
  exit 0
fi

mkdir "$tmp/src" "$tmp/image" "$tmp/artifacts"
git archive HEAD | tar -x -C "$tmp/src"
source "$tmp/src/Scripts/Signing.sh"
sense_pin=
plist="$tmp/src/Assets/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]] || fail "Invalid app version."
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "$account" ]] || fail "Unexpected bundle ID."
name="Sense-control-$version-macOS-arm64"
if [[ $mode == rehearse ]]; then
  name="$name-REHEARSAL"
  base=https://example.invalid/sense-control
  sense_sign_args=(--sign -)
  timestamp=--timestamp=none
  # One throwaway seed. Never access the maintainer's Keychain in this mode.
  public=$(umask 077; swift -e '
    import CryptoKit
    import Foundation
    let key = Curve25519.Signing.PrivateKey()
    try Data(key.rawRepresentation.base64EncodedString().utf8).write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    print(key.publicKey.rawRepresentation.base64EncodedString())
  ' "$tmp/seed")
  key=(--ed-key-file "$tmp/seed")
  plutil -replace CFBundleIdentifier -string "$account.Rehearsal" "$plist"
  plutil -insert SUEnableAutomaticChecks -bool NO "$plist"
else
  if [[ $mode == release ]]; then
    sense_sign_args=(--sign "$DEVELOPER_ID")
    timestamp=--timestamp
  else
    sense_configure_signing "$mode"
    timestamp=--timestamp=none
  fi
  key=(--account "$account")
  # Local clients need only the repository public key. Only generate_appcast
  # needs the private key for publication. Verify its output against this pin.
  public=$(cat "$tmp/src/Assets/UpdatePublicKey.txt")
  [[ -n "$public" ]] || fail "Missing Sparkle public key."
  if [[ $mode == release ]]; then
    [[ "$public" == "$SPARKLE_PUBLIC_KEY" ]] || fail "Unexpected Sparkle signing key."
  fi
  plutil -insert SUEnableAutomaticChecks -bool YES "$plist"
  plutil -insert SUAutomaticallyUpdate -bool YES "$plist"
  plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
fi
dest="$PWD/dist/$mode/$version-$build"
if [[ $mode != rehearse && -e "$dest" ]]; then fail "Release output already exists."; fi
plutil -insert SUFeedURL -string "$base/latest/download/appcast.xml" "$plist"
plutil -insert SUPublicEDKey -string "$public" "$plist"
plutil -insert SUSignedFeedFailureExpirationInterval -integer 0 "$plist"
for flag in SUVerifyUpdateBeforeExtraction SURequireSignedFeed; do
  plutil -insert "$flag" -bool YES "$plist"
done

(
  cd "$tmp/src"
  swift test > "$tmp/tests.log" 2>&1 || { tail -60 "$tmp/tests.log"; exit 1; }
  tail -6 "$tmp/tests.log"
  SENSE_SPARKLE_DIR="$sdk" ./build.sh "$tmp/image"
)
app="$tmp/image/Sense control.app"
fw="$app/Contents/Frameworks/Sparkle.framework"
ditto --norsrc "$sdk/Sparkle.framework" "$fw"
cp -X "$tmp/sdk/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
otool -L "$app/Contents/MacOS/SenseControl" | grep -F '@rpath/Sparkle.framework/'
[[ "$(lipo -archs "$app/Contents/MacOS/SenseControl")" == arm64 ]] || fail "Unexpected architecture."
sign() {
  # Ad hoc builds have no signing team for hardened runtime library validation.
  if [[ $mode == release ]]; then set -- --options runtime "$@"; fi
  codesign --force "${sense_sign_args[@]}" "$timestamp" "$@"
}
sign --preserve-metadata=entitlements "$fw/Versions/B/XPCServices/Downloader.xpc"
for component in XPCServices/Installer.xpc Autoupdate Updater.app; do
  sign "$fw/Versions/B/$component"
done
sign "$fw"
sign --entitlements "$tmp/src/Assets/Direct.entitlements" "$app"
codesign --verify --strict --deep "$app"
sense_check_signing "$app"

notarize() {
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist > "$tmp/result.plist"
  plutil -p "$tmp/result.plist"
  [[ "$(plutil -extract status raw "$tmp/result.plist")" == Accepted ]] || fail "Notarization failed."
  xcrun stapler staple "$2"
  xcrun stapler validate "$2"
}
if [[ "$mode" == release ]]; then
  ditto -c -k --keepParent "$app" "$tmp/app.zip"
  notarize "$tmp/app.zip" "$app"
  spctl --assess --type execute --verbose "$app"
fi
cd "$tmp/artifacts"
if [[ $mode == github || $mode == local ]]; then
  package="$name.zip"
  ditto -c -k --norsrc --keepParent "$app" "$package"
  ditto -x -k "$package" "$tmp/unpacked"
  codesign --verify --deep --strict "$tmp/unpacked/Sense control.app"
  sense_check_signing "$tmp/unpacked/Sense control.app"
  if [[ $mode == local ]]; then
    shasum -a 256 "$package" > SHA256SUMS.txt
    mkdir -p "$dest"
    cp -X "$package" SHA256SUMS.txt "$dest/"
    (cd "$dest" && shasum -a 256 -c SHA256SUMS.txt)
    echo "Verified local app at $dest"
    exit 0
  fi
else
  ln -s /Applications "$tmp/image/Applications"
  package="$name.dmg"
  hdiutil create -volname "Sense control" -srcfolder "$tmp/image" -format UDZO -o "$package"
  codesign --force "${sense_sign_args[@]}" "$timestamp" "$package"
  if [[ $mode == release ]]; then
    notarize "$package" "$package"
    spctl --assess --type open --context context:primary-signature --verbose "$package"
  fi
  codesign --verify --strict "$package"
  hdiutil verify "$package" >/dev/null
fi
prefix="$base/download/v$version/"
"$tools/generate_appcast" "${key[@]}" --maximum-deltas 0 --download-url-prefix "$prefix" "$PWD"
xml() { xmllint --xpath "string($1)" appcast.xml; }
[[ "$(xml '//enclosure/@url')" == "$prefix$package" ]] || fail "Wrong download URL."
[[ "$(xml '//*[local-name()="version"]')" == "$build" ]] || fail "Wrong build number."
[[ "$(xml '//*[local-name()="shortVersionString"]')" == "$version" ]] || fail "Wrong version."
signature=$(xml '//enclosure/@*[local-name()="edSignature"]')
[[ -n "$signature" ]] || fail "Missing update signature."
swift "$tmp/src/Scripts/VerifyUpdate.swift" "$public" appcast.xml "$package" "$signature"
shasum -a 256 "$package" appcast.xml > SHA256SUMS.txt
mkdir -p "$dest"
cp -X "$package" appcast.xml SHA256SUMS.txt "$dest/"
(cd "$dest" && shasum -a 256 -c SHA256SUMS.txt)
echo "Verified $dest"
