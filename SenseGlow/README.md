# Sense Glow

A small macOS menu bar app for the 54-LED SkyDimo SK0124 USB strip. Built with SwiftUI, ScreenCaptureKit, AVFoundation and Core Audio. No third-party runtime dependencies.

## Getting started

Quit SkyDimo, connect the USB data cable, open **Sense Glow** and click **Connect**. The controller checks for one matching serial bridge, then verifies the model before sending colors. The panel previews the actual LED frames.

| Mode | How to use it |
| --- | --- |
| **Effects** | Pick Solid, Breathe, Drift or Spectrum. Adjust color, brightness and animation speed. **Test RGB** cycles red, green and blue at 16% for four seconds each. |
| **Screen** | Click **Choose Display…** and select one monitor in macOS. The left, top and right edges drive 14, 26 and 14 LEDs respectively, at up to 24 fps. If the colors appear on the wrong sides, enable **Mirror sides**. |
| **Mic** | Select an input, click **Start Sync** and allow microphone access when prompted. Speak or play music near that microphone. Stop sync before switching inputs. |
| **Output** | Click **Start Sync**, allow system audio access when prompted and play music on the Mac. The system mix drives the strip without using the microphone or modifying playback. The panel shows the default output device. |

The two audio modes have independent **Sensitivity** controls (0.25–3×). Strong low frequencies light the top center. Higher frequencies reach down the sides. The level meter shows the live response. Silence fades to black. All modes share a 50% brightness limit.

Selecting a tab does not start capture. The previous effect continues until you start sync. **Stop Sync** or switching tabs returns to that effect. Closing the panel keeps active lighting and sync running. Click the menu bar icon to reopen, or right-click to stop sync, toggle power, release USB or quit. Power off, USB disconnection, sleep and quitting end capture. Power on and wake do not restart capture.

## Privacy and troubleshooting

Sense Glow converts frames and audio into light values locally. It saves lighting preferences only. It does not record files, upload media, change the system audio route or modify login items or firmware.

- **Screen** uses the [macOS display picker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker). Dark borders and content hidden by macOS can leave some LEDs dark. Stop and reselect to change displays.
- **No signal** — check the source and sensitivity. For silence during playback, check **Privacy & Security → Screen & System Audio Recording**. For microphone access, check **Privacy & Security → Microphone**. Some changes may require reopening Sense Glow.
- **In use** — quit the other app completely. **No USB strip** or **Link lost** — check the USB cable and press **Connect** again.
- **Multiple ports** — disconnect other matching USB serial devices first. **Unrecognized** — the model query did not confirm SK0124. No color frames were sent.
- **Release USB** and **Quit** send black and release the serial port. Reopen SkyDimo manually to switch back. **Power** off keeps the port reserved.

## Local development

Requires macOS 14 or later, with [Output Sync](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) available on macOS 14.2+. Build with Xcode 16.2 or newer. Run `swift test` for synthetic media, edge geometry, signal analysis, lifecycle and pseudo-terminal tests. No real screen, microphone, system audio or USB device is required by the tests.

From this directory, run `./build.sh` to create `dist/Sense Glow.app`, a zip and a SHA-256 checksum. From the [repository root](../README.md#build-the-macos-apps), use `make glow` or `make test-glow`. The locally signed build targets the current Mac architecture and is not Apple-notarized. It uses its own bundle identifier and version.

## Release separation

Use a separate tag such as `glow-v0.2.0` for a future Sense Glow release. Leave GitHub’s **Latest** designation with Sense Control because its updater reads `releases/latest/download/appcast.xml`. The root distribution script and Sparkle signing key belong to Sense Control only. Serial framing uses 115200 baud, 8N1 and 168-byte RGB frames. See [GlowSync](https://github.com/skybots-tg/glowsync#skydimo-protocol) and the [Hyperion driver](https://github.com/hyperion-project/hyperion.ng/blob/master/libsrc/leddevice/dev_serial/LedDeviceSkydimo.cpp).
