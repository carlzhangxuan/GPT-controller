# Sense control

Use a PS5 DualSense controller to dictate into ChatGPT on macOS. Hold **R2** to talk, release to insert a draft, then press **×** when you want to send it. The app lives in the menu bar and follows the Mac’s appearance and accent color.

![Sense control in dark mode with the R2 trigger highlighted](Assets/Overview.png)

## Build and run

You need macOS 14 or later, Xcode 15 or later with its command-line tools, and a ChatGPT desktop app. The Swift package uses Apple frameworks and has no external dependencies. It works through the desktop app’s text field, so you do not need an API key.

```sh
git clone https://github.com/carlzhangxuan/GPT-controller.git
cd GPT-controller
swift test
./build.sh
open "dist/Sense control.app"
```

Launch the app bundle so macOS can find the microphone and speech permission descriptions. If you want to keep the app in Applications, move it there **before** granting permissions. Closing the window leaves the service running. Use the controller icon in the menu bar to reopen it, pause the controls, or quit.

The build script signs the app locally by default. Rebuilding may require you to grant permissions again. To use a local signing identity, set `CODE_SIGN_IDENTITY` when you run the script. The script does not notarize the app.

## Connect and try it

1. **Connect the controller.** Use a USB data cable, or disconnect the cable and turn the controller off. Hold **Create + PS** until the lights flash, then select **DualSense Wireless Controller** in System Settings → Bluetooth. [Apple’s pairing guide](https://support.apple.com/en-us/111100) shows where to find the buttons.
2. **Check Overview.** The diagram highlights the buttons and sticks as you use them. Only one DualSense is active at a time. If it disconnects, the app cancels dictation and waits for a controller to reconnect.
3. **Choose a microphone.** Sense control uses the Mac’s current audio input. Select a USB microphone, headset, or built-in Mac microphone under System Settings → Sound → Input. [Sony’s compatibility guide](https://www.playstation.com/en-us/support/hardware/pair-dualsense-controller-bluetooth/) explains why the controller’s built-in microphone is unavailable on macOS.
4. **Allow Microphone and Speech Recognition.** In Overview, click **Allow** next to each. The default language is English (US). For Chinese, choose **Settings → Language → Mandarin (Simplified)**. Available offline languages depend on the Mac. If necessary, check the dictation languages in System Settings → Keyboard.
5. **Try it privately.** Keep Overview in front. Hold R2, speak, then release. You can also click **Start mic test** and **Stop mic test**. The preview stays in this panel and the send button is inactive here.
6. **Enable Accessibility** using **Open Settings** in Overview. This lets Sense control check the focused field, paste text, press keys, and move the pointer. In ChatGPT, click the message field and hold R2. Start speaking when **Listening** appears. Release, review the text in the field and press × to send.

## Default controls

| Control | Action |
| --- | --- |
| R2 | Hold to dictate. Release to insert the draft. |
| × (cross) | Send with Return. You can choose ⌘ Return or ⌃ Return in Settings. |
| ○ (circle) | Cancel dictation or transcription. Otherwise press Esc. |
| □ (square) | Backspace |
| △ (triangle) | New line with Shift + Return |
| L1 | Undo |
| D-pad | Move the text cursor |
| L2 + left stick | Move the mouse pointer |
| L2 + right stick | Scroll vertically |
| L2 + R1 | Left-click inside the active ChatGPT app |
| Touchpad button | Hold for 0.8 seconds to open the selected ChatGPT app from anywhere |
| L3, R3, Create, Options | Unassigned |

Choose **Mapping** to change any of the 17 bindings. Changes are saved automatically. **Restore defaults** resets the buttons and preserves your speech and pointer settings. You can adjust pointer speed, center dead zone and scroll direction in **Settings**. If the touchpad interferes with games, unassign it or pause controls from the menu bar.

![Default bindings in the Mapping tab](Assets/Mapping.png)

## Focus and privacy

- Keyboard actions target the foreground ChatGPT desktop app. The two profiles are ChatGPT (`com.openai.codex`) and ChatGPT Classic (`com.openai.chat`). In Settings, select the app to open and optionally restrict input to that app. Browser tabs are outside the target list.
- Focus the intended message field before using the controls. A focused text field can also be a search box or another editor. If your app does not expose its editor to macOS Accessibility, you can turn off **Require a focused text field**. With this check off, verify the active window and cursor carefully.
- Switching apps cancels dictation. The app checks the focused window and field again before pasting. Sending is disabled while listening, while transcribing and briefly after pasting. The app requests the paste and Return key events but cannot confirm that ChatGPT accepted them.
- **On-device recognition only** is on by default. If the language is unavailable offline, change the language or enable its dictation resources. Turning the option off allows Apple to process audio online. See [Apple’s on-device recognition documentation](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition).
- Each recording lasts up to 55 seconds. If the final transcript takes more than four seconds after release, the latest available partial text is used. Check the draft before sending. Sense control does not write recordings or transcripts to disk.
- Draft insertion briefly uses the local clipboard and restores the previous contents unless another copy occurred. Clipboard managers may still see the draft. If the clipboard is marked concealed, is larger than 8 MiB or cannot be backed up, automatic insertion is skipped. Copy the text from Overview instead.

## Development

Open `Package.swift` in Xcode. The app uses SwiftUI and AppKit for the controls, GameController for background input, AVFoundation and Speech for dictation, and Accessibility and Core Graphics for focused keyboard and mouse events.

Run `swift test` to check mappings, virtual controller input, voice cancellation, send timing, targeting, stick response and clipboard restoration. These tests use an isolated pasteboard and do not record audio or send ChatGPT messages. To check a new build manually, try the mic test, cancel a recording with ○, and confirm that switching apps mid-recording leaves the destination unchanged.
