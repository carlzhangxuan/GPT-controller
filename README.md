# Sense control

Control ChatGPT’s built-in dictation with a DualSense on macOS. Hold **R2** to start dictating, release to finish, then tap **×** to send the draft after you review it. If ChatGPT queues the message, tap **□** to **Steer** it into the current reply. A Swift menu bar app handles the controller. A [JSON profile](Sources/SenseControl/ChatGPT.json) maps its buttons to ChatGPT commands.

![Overview with the default voice trigger and an example microphone level check](Assets/Overview.png)

## Build and run

You need macOS 14 or later, Xcode 15 or later with its command-line tools, and a ChatGPT desktop app. The Swift package uses Apple frameworks and has no external dependencies.

```sh
git clone https://github.com/carlzhangxuan/GPT-controller.git
cd GPT-controller
swift test
./build.sh
open "dist/Sense control.app"
```

The build script signs the app locally. Set `CODE_SIGN_IDENTITY` to use your own signing identity. The script does not notarize the app. Choose a permanent location such as `~/Applications` before granting Accessibility. If a rebuild leaves the app asking for permission, see [Repair Accessibility after an update](#repair-accessibility-after-an-update).

## First use

1. Connect your controller using a USB data cable. For Bluetooth, unplug it and turn it off, then hold **Create + PS** until the lights flash. Select **DualSense Wireless Controller** in System Settings → Bluetooth. [Apple’s pairing guide](https://support.apple.com/en-us/111100) shows the buttons.
2. In Sense control → **Overview**, confirm that the controller is connected and enable **Accessibility** using **Open Settings**. Controller presses only update the status line if access is missing. They never open a permission prompt. This lets the app operate the ChatGPT controls and post keyboard and pointer events.
3. Open a chat in the ChatGPT desktop app. Click its **Dictate** microphone once to handle any first-use prompts, then stop dictation. Allow microphone access for **ChatGPT**. Use a microphone available to your Mac. [Sony’s compatibility guide](https://www.playstation.com/en-us/support/hardware/pair-dualsense-controller-bluetooth/) describes the controller microphone limitations.
4. Hold **R2**. Wait for ChatGPT’s dictation indicator, speak, then release. Review the draft before pressing **×**. The first launch may take a moment. Releasing before the app is ready cancels the pending start.

Closing the window leaves Sense control running. Use the controller icon in the menu bar to reopen, pause or quit. Before gaming, pause controls or switch off **Settings → Bring ChatGPT forward from other apps**. With that option off, dictation still works from Sense control and ChatGPT. The long-press shortcut to open ChatGPT can be unassigned separately.

## Check your microphone

**Overview → Mac default input** shows the input selected in macOS. It updates when you switch devices. Choose **Sound** to open Sound settings. A particular app may have its own input selected. If macOS has no input, the panel shows **No input device** and disables the test.

Click **Test mic** and speak for a few seconds. The first test asks for microphone access for Sense control. The dots show the input level. **Sound detected** means the device delivered a sustained signal, which can include background noise. If the panel reports **No clear signal**, check mute and input volume. If access is off, use **Permissions** to review it in System Settings.

The test stops after five seconds. Choose **Stop** to end it earlier. Changing inputs, leaving Overview, hiding or closing the window, or starting controller dictation also stops a test. Test again after switching inputs. Checking a mic does not require a controller or ChatGPT.

## Repair Accessibility after an update

If the switch in System Settings is on but R2 still shows **Enable Accessibility**, check **Overview**. Local builds use ad hoc signing by default. Rebuilding the executable can change its [code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Importing a mapping leaves the signed app unchanged.

1. Choose **Quit Sense control** from the menu bar, then reopen the installed app. If Overview says **Accessibility Allowed**, you are done.
2. If the mismatch persists, quit Sense control again. To [reset only this app’s Accessibility approval](https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos), run `tccutil reset Accessibility com.carlzhangxuan.SenseControl` in Terminal.
3. Reopen the same installed copy. In Overview, click **Open Settings**. Enable **Sense control** under Privacy & Security → Accessibility and authenticate in the macOS prompt.
4. Quit and reopen the app once more. Confirm **Accessibility Allowed** and **DualSense Connected** in Overview before trying R2.

## Steer a queued message

1. While ChatGPT is working, dictate a follow-up and review it. Tap **×** to submit it.
2. When the follow-up appears in the queue, **tap □ once**. Keep the ChatGPT window visible and leave the mouse still for a moment. Sense control looks for the **Steer** button nearest the editor. It briefly retries the search while the queue appears.
3. With **Click** selected, the pointer moves over the detected button. Sense control checks the foreground window and the control under the pointer again before clicking once. It returns the pointer to its previous location unless you move it. If the button is covered or the pointer moves away, the click is canceled.
4. Check that the queued item leaves the queue and that ChatGPT responds to the follow-up during the current turn. Sense control checks whether the button remains and reports visible changes or an inconclusive result. Only ChatGPT can confirm delivery. If the item stays in the queue, a new tap is required. Sense control never clicks a second time automatically and never sends Return to Steer.

**Mapping → Steer queued** has two activation methods. **Click** is the default. **AX press** requests the native macOS Accessibility action without moving the pointer. An app can acknowledge that request without acting on it. Both methods use the same queue checks.

Use **Mapping** to search for `Steer`, `Square` or `□` and assign **Steer queued** to any button. **Hold Send to Steer** is off by default. You can turn it on as an additional gesture. Backspace is still available as an action. Imported profiles and custom button overrides keep their previous assignments.

The queued action and the composer’s **Steer prompt** command operate on different messages. Sense control checks for a matching button name along with queue controls, queue help text or its position above the message field. It never clicks a guessed screen position. Updates to ChatGPT can change which controls are available. Update the English labels in the JSON profile for other languages.

## Answer a question card

While a ChatGPT question is open, hold **R2** to dictate an answer. Release it, review the text inside the card and tap **×** once. On a recognized card, Send targets its own **Send**, **Submit**, **Next** or **Continue** button. It does not choose a suggested answer. A multi-question card may require a separate tap after each answer.

The card and the main draft can be visible at the same time. Sense control identifies the response field and nearby controls using the profile. If a recognized card has no unambiguous enabled action, it stops instead of sending Return to the chat. The pointer must be free and the button visible. Check the result in ChatGPT. As with Steer, a button disappearing cannot prove that the answer was accepted.

## Automatic focus

Sense control asks ChatGPT to focus its message field before dictation, after transcription and before sending. It uses the field identifier, accessible name or a multiline editor near the Dictate button. It requests the [Electron accessibility tree](https://www.electronjs.org/docs/latest/tutorial/accessibility) when available. If the field is unavailable, dictation can still use the configured shortcut. With the default focus check, Send requires a known composer or an editable field.

With **Bring ChatGPT forward from other apps** enabled, □ can restore a running ChatGPT window. For up to a minute after a completed dictation, Send can return to the same ChatGPT window. Turn this off while gaming. Steer is for the primary ChatGPT desktop app.

## Default mapping

| Controller | Action | Default Mac input |
| --- | --- | --- |
| R2 | Start dictation on press, stop on release | ⇧⌘D twice, once per edge |
| Tap × | Submit a question answer or send the draft | Card button or Return |
| Tap □ | Steer the queued message | Steer button |
| ○ | Cancel the current recording, or escape | Cancel dictation or Esc |
| △ | New line | Shift + Return |
| L1 | Undo | ⌘Z |
| D-pad | Move text cursor | Arrow keys |
| L2 + left stick | Move the pointer | Mouse movement |
| L2 + right stick | Scroll vertically | Scroll wheel |
| L2 + R1 | Click inside ChatGPT | Left mouse button |
| Touchpad button | Hold for 0.8 seconds to open the selected app | App activation |
| L3, R3, Create, Options | Unassigned | — |

![Search and edit controller actions, shortcuts and profiles](Assets/Mapping.png)

## When ChatGPT changes its shortcuts

**Start with Mapping → Rescan ChatGPT.** Sense control checks the local keyboard overrides at `$CODEX_HOME/keybindings.json`, defaulting to `~/.codex/keybindings.json`, on launch, on rescan and before primary-app dictation. The current profile recognizes overrides for dictation, submit and new chat. It uses the first supported shortcut for each known command. This is a best-effort lookup of a [desktop app settings format](https://github.com/openai/codex/issues/27835) that may change. A missing override file means the profile defaults are used. Rescan cannot infer a new built-in shortcut from a future ChatGPT release.

- **Change the voice button** in Overview. Selecting another button swaps its action with the previous voice button.
- **Find any binding** in Mapping by typing a button name, action or shortcut, such as `R2`, `voice`, `Send` or `Cmd+Shift+D`. Pick an action from the menu. Click the shortcut on the right to record a replacement or choose its modifiers and key. The editor only listens for keys within Sense control while recording a shortcut.
- **Match the dictation command** to ChatGPT’s **Toggle composer inline dictation** shortcut. A live voice conversation, meeting recording and a combined transcription-and-send command have different behavior. Keep the send shortcut separate.
- **Resolve conflicts** using the priority order of manual override, detected shortcut, then profile default. **Use automatic** removes one manual override. **Restore defaults** clears local button and shortcut overrides while keeping the selected profile. These settings do not modify ChatGPT.

## Update a profile without rebuilding

Use **Mapping → Profile → Export JSON**, edit the exported file, then choose **Import JSON**. The app validates the file and applies a snapshot immediately. Import the file again to pick up subsequent edits. Local overrides stay in place during import. **Use built-in profile** returns to the bundled defaults. Only import profiles you trust. They can change the keyboard actions sent to ChatGPT.

The [bundled profile](Sources/SenseControl/ChatGPT.json) includes all 17 controller bindings, Mac shortcuts, target app identifiers, command IDs and English button labels. Older profiles inherit missing field names and queue metadata while keeping existing button bindings. Keep the full document when editing it. These excerpts illustrate the fields to change.

| If this changes | Edit this profile field |
| --- | --- |
| Default shortcut for dictation | `shortcuts.talk`, for example `Ctrl+Option+G` |
| ChatGPT command ID for voice input | The key paired with `"talk"` in `commands` |
| Dictation trigger behavior | `voiceMode` or `classicVoiceMode` |
| Button layout | `buttons`, for example `"r2": "talk"` |
| Dictation button names | The relevant array in `dictationLabels` |
| Question card | `questionCard.fields`, `questionCard.markers` and `questionCard.actions` |
| Message field | `composerFields.identifiers` and `composerFields.labels` |
| Optional hold delay | `queuedMessage.holdSendMilliseconds` from 250 to 2000, or 0 to disable |
| Steer activation | `queuedMessage.activation` accepts `click` (default) or `press` |
| Queued message controls | `queuedMessage.steerLabels` for the action and `queuedMessage.rowLabels` for neighboring queue buttons. `queuedMessage.steerHelp` matches queue-specific hints |

The **toggle** mode taps the mapped shortcut on press and release. **hold** sends key-down on press and key-up on release. **buttons** looks for labeled dictation controls through Accessibility. ChatGPT Classic defaults to buttons because its shortcuts can differ. A custom dictation shortcut can override buttons mode. If a version exposes neither recognizable controls nor an applicable shortcut, update the profile or choose a working shortcut.

## Privacy and operation

ChatGPT records and processes dictation under its own settings. [OpenAI’s dictation FAQ](https://help.openai.com/en/articles/12168547-voice-dictation-faq) explains transcription and audio retention. Viewing the input name and using R2 require no microphone permission for Sense control. Only **Test mic** opens an audio input in Sense control. It measures levels on your Mac without saving, playing back, transcribing or transmitting the audio. The test never sends a message. Explicit Copy and Paste mappings send the corresponding keyboard shortcuts.

Only one controller is active at a time. A disconnect, pause or app switch interrupts a pending hold. The app checks the foreground target for editing and sending, ignores send presses during a hold, and looks for ongoing transcription before sending. It cannot confirm that ChatGPT accepted a key event. Check the native recording indicator and the draft, especially after an update. Avoid manually toggling dictation during a hold. If the microphone remains active, stop it in ChatGPT and verify the shortcut and mode.

## Architecture

- [ControllerCore](Sources/ControllerCore) is an independent Swift target. It uses GameController, normalizes button edges, tracks each held action, distinguishes taps from holds and computes stick velocity. It has no ChatGPT identifiers or keyboard shortcuts.
- [Profile.swift](Sources/SenseControl/Profile.swift) and [Shortcuts.swift](Sources/SenseControl/Shortcuts.swift) validate the mapping and resolve overrides. Changes to shortcuts or button assignments only require a mapping update.
- [Service.swift](Sources/SenseControl/Service.swift) coordinates application focus and press ownership. [Composer.swift](Sources/SenseControl/Composer.swift) handles native dictation. [ChatControls.swift](Sources/SenseControl/ChatControls.swift) identifies the message field and queued actions. [Question.swift](Sources/SenseControl/Question.swift) associates answer fields with question controls. [Steer.swift](Sources/SenseControl/Steer.swift) handles button activation and queue checks. [Output.swift](Sources/SenseControl/Output.swift) handles macOS input events.
- [Microphone.swift](Sources/SenseControl/Microphone.swift) observes the default Core Audio input and runs an optional, device-specific level check. [MicrophonePanel.swift](Sources/SenseControl/MicrophonePanel.swift) displays its results.

Run `swift test` to check the controller, profiles, search, migration, shortcut resolution, dictation transitions and microphone state changes. Tests use simulated inputs and never open the microphone or send a message. To test manually, verify the waveform appears while R2 is down, disappears on release, and leaves an editable, unsent draft. To check Steer, queue a follow-up in a test chat, tap **□** once and leave the mouse alone. Verify the new instruction arrives during the current reply without manually clicking Steer. A manual click invalidates the test.
