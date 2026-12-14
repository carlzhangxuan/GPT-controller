# Direct distribution for macOS

Sense control uses cross-app Accessibility to operate ChatGPT and Chrome. [Apple's Mac App Store rules](https://developer.apple.com/app-store/review/guidelines/#hardware-compatibility) require App Sandbox and store-managed updates. [Apple Developer Technical Support](https://developer.apple.com/forums/thread/794253) describes the sandbox restriction on Accessibility. This workflow targets Apple silicon and macOS 14 or later via Developer ID, Apple notarization and [Sparkle](https://sparkle-project.org/documentation/).

## Install and update

Download the ZIP or DMG from the project's [latest GitHub release](https://github.com/carlzhangxuan/GPT-controller/releases/latest). Quit any previous copy, extract the ZIP or open the DMG, and move **Sense control** to Applications. Keep one copy in a consistent location. The GitHub ZIP uses local code signing and has no Apple notarization. macOS may block it or request renewed Accessibility permission after an upgrade.

The update-enabled builds default to daily checks and background downloads with installation on quit. An arrow on the menu bar icon indicates a scheduled reminder. Review [Settings](GUIDE.md#updates-and-launch-at-login) to change these preferences. Local development builds from `./build.sh` provide a manual GitHub link.

## Keep a consistent local app identity

For repeated builds on one Mac, create one dedicated self-signed **Code Signing** identity in the login keychain. Keep the private key there. Export only the public certificate in DER format to

```text
~/Library/Application Support/com.carlzhangxuan.SenseControl/Signing/local.cer
```

With this directory present, `./build.sh` and both `local` and `github` packaging use that exact certificate and the login keychain. An invalid certificate, conflicting development override or missing private key stops the build. The GitHub ZIP includes the public certificate in the app signature. Rehearsals still use ad hoc signing. Notarized releases still require Developer ID. A checkout on an unconfigured machine retains the previous ad hoc default.

Moving from an ad hoc build may require granting Accessibility once. Keep the same identity, bundle ID and install path across upgrades. A package signed elsewhere can break that continuity even if Sparkle verifies its download. Check the installed app’s Accessibility status after updating. For a local cross-build check, run

```sh
old='path/to/previous/Sense control.app'
new='path/to/next/Sense control.app'
requirement=$(codesign -d -r- "$old" 2>&1 | sed -n 's/^designated => //p')
test -n "$requirement" && codesign --verify --deep --strict -R="$requirement" "$new"
```

## Build a local update client

Use `./Scripts/distribute.sh local` to build the current committed source with the production public key and GitHub feed. The result in `dist/local/<version>-<build>/` can receive updates. This mode does not use the Sparkle private key, create a signed feed or publish a release. On an older Latest release without a feed, a manual check explains that signed updates are pending.

## Package a GitHub ZIP with automatic updates

Run `./Scripts/distribute.sh github` on the signing Mac from a clean checkout. The script tests and builds the committed source, embeds Sparkle and verifies the signed ZIP and feed. Only Sparkle’s feed generator needs the separate update signing key in the macOS Keychain for `com.carlzhangxuan.SenseControl`. The verification step uses only `Assets/UpdatePublicKey.txt`. Keep the same key across releases. Never commit the private key.

Publish the ZIP, `appcast.xml` and `SHA256SUMS.txt` from the same `dist/github/<version>-<build>/` directory. Increase both version fields for every release. The script does not upload files. The app checks [the signed feed on Latest](https://github.com/carlzhangxuan/GPT-controller/releases/latest/download/appcast.xml) and fetches the versioned ZIP referenced inside it. Every Latest release from 1.11.0 onward must include its signed feed. Missing or invalid signatures prevent updates. GitHub checks reveal ordinary network request information, such as the app version and IP address, to GitHub.

## Rehearse without a developer account

Use an Apple silicon Mac with Xcode 16 or later and the command-line tools. The script packages the **committed HEAD** into a temporary directory. It runs the Swift tests, builds the updater variant, verifies nested signatures and creates a drag-to-install DMG. It signs and verifies the DMG enclosure and feed, then checks that changing either invalidates its signature.

```sh
./Scripts/distribute.sh rehearse
```

Output goes to `dist/rehearse/<version>-<build>/`. These files are **for local validation only**. Rehearsal uses ad hoc code signing, a separate bundle identifier, a disposable Ed25519 key and an invalid feed host. Scheduled checks are disabled. It leaves the installed app alone. No upload to Apple or GitHub occurs.

The default download is the official Sparkle 2.10.1 binary archive. Set `SPARKLE_ARCHIVE` to an absolute path to a cached copy for offline builds. The SHA-256 pin applies in either case. To upgrade Sparkle, review the upstream release and signing instructions, update the version and pin together, then rerun rehearsal.

## Configure the signing Mac once

1. Enroll in the [Apple Developer Program](https://developer.apple.com/help/account/membership/program-enrollment/). Install a **Developer ID Application** certificate with its private key. Confirm it with `security find-identity -v -p codesigning`.
2. Use `xcrun notarytool store-credentials "SenseControl-notary"` interactively. Follow [Apple's notarization guidance](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Keep credentials in Keychain.
3. Run `./Scripts/distribute.sh init-key` on the signing Mac. It creates or retrieves the Sparkle signing key in Keychain under the application ID. Record the public key independently. Securely back up the private key separately using [Sparkle's key management instructions](https://sparkle-project.org/documentation/). Never commit or upload private keys.
4. Set the three variables below. Keep the same Apple team, bundle ID and Sparkle key across releases. The release command checks the expected public key against the repository pin and verifies both signatures with it.

```sh
export DEVELOPER_ID='Developer ID Application: Your Name (TEAMID)'
export NOTARY_PROFILE='SenseControl-notary'
export SPARKLE_PUBLIC_KEY='paste-the-public-key-here'
```

## Prepare a notarized DMG release

1. Increase both version fields in `Assets/Info.plist` through a PR. Use a three-part marketing version and a strictly increasing integer build number. Sparkle compares build numbers. Include local test versions in that check.
2. From a clean checkout of the reviewed, merged commit, run `./Scripts/distribute.sh rehearse`. Inspect the output and test the app on a separate test Mac.
3. Run `./Scripts/distribute.sh release` when ready to submit to Apple. This uploads the signed app and DMG to Apple's notary service, requires acceptance, staples and validates each ticket and checks Gatekeeper. It generates the [signed feed](https://sparkle-project.org/documentation/publishing/) from the final DMG. It stops if signing inputs are missing and never publishes a GitHub release.
4. Verify the files in `dist/release/<version>-<build>/`. Test a fresh install and an upgrade from the previous signed build on a test Mac. Check preference retention, Accessibility, the optional microphone meter and the update menu. Exercise cancellation and relaunch. Use a separate staging feed and signing key for a pre-publication network test.
5. Create a **draft** with the DMG, `appcast.xml` and `SHA256SUMS.txt` from the same run. For example, from the repo root after the release command succeeds run

```sh
version=$(plutil -extract CFBundleShortVersionString raw Assets/Info.plist)
build=$(plutil -extract CFBundleVersion raw Assets/Info.plist)
dir="dist/release/$version-$build"
(cd "$dir" && shasum -a 256 -c SHA256SUMS.txt) &&
gh release create "v$version" --draft --target "$(git rev-parse HEAD)" \
  --title "Sense control $version" --generate-notes \
  "$dir/Sense-control-$version-macOS-arm64.dmg" "$dir/appcast.xml" "$dir/SHA256SUMS.txt"
```

6. Review the draft and its tag before publishing it as the latest stable release. The [latest release asset URL](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases) must serve `appcast.xml`. The feed references the immutable versioned DMG URL. Keep prereleases separate. Leave both signed files byte-for-byte intact. Check the public downloads against the local checksums and verify **Check for Updates…** from a previous signed installation.

For a bad release, point Latest back to a known good release with a signed feed. Ship the fix under a new version and a higher build number to reach clients that already upgraded. Preserve prior assets for recovery.
