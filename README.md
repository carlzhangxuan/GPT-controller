# Sense control

[Download for Mac and see first-launch instructions](https://github.com/carlzhangxuan/GPT-controller/releases/latest) · Apple silicon · macOS 14 or later

Manage your DualSense, keyboard, mouse, [microphone and headphones](GUIDE.md#check-your-microphone), and camera in one macOS panel. [Map your ROG Azoth Extreme or MX Master 4](GUIDE.md#rog-azoth-extreme-and-mx-master-4) right from its preview.

- **ChatGPT** — Hold **R2** to dictate, release to review, then tap **×** to send.
- **Google Meet in Chrome** — When muted, hold **R2** to talk. Release to mute again.
- **General Input** — Hold **R2** to dictate into the focused app in Chinese, English or Japanese. **×** presses Return.
- **[Apple Music](GUIDE.md#apple-music)** — Press **R3** to open Music, **×** to play or pause and **←/→** to change tracks.

Hold **L1**, choose a [profile](GUIDE.md#select-a-profile) with the D-pad or left stick and release to switch. Press **Options** to open Overview. Both work with the window closed and in **Off**.

[<img src="Assets/Sense-control.webp" width="560" alt="DualSense R2 voice controls in ChatGPT and Google Meet">](https://github.com/carlzhangxuan/GPT-controller/releases/download/v1.9.3/Sense-control.mp4)

[15s demo with sound](https://github.com/carlzhangxuan/GPT-controller/releases/download/v1.9.3/Sense-control.mp4) · [Guide & privacy](GUIDE.md) · [Made by GPT 6.3 Astra](Assets/CREDITS.md)

## Your DualSense in 3D

Sense control automatically detects supported factory colors like **Nova Pink** and highlights each button as you press it.

<img src="Assets/Nova-Pink.png" width="427" alt="Sense control showing a Nova Pink DualSense connected over Bluetooth with 85% battery">

## Build the macOS apps

[Sense Glow](SenseGlow/) is a standalone SkyDimo light strip controller with screen, microphone and playback sync. Each app has its own Swift package.

| App | Build | Test | Local app |
| --- | --- | --- | --- |
| Sense Control | `make control` | `make test-control` | `dist/Sense control.app` |
| Sense Glow | `make glow` | `make test-glow` | `SenseGlow/dist/Sense Glow.app` |

Run `make all` to build both or `make test` to test both. The original `./build.sh` and `swift test` still target Sense Control alone.
