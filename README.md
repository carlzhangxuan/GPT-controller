# Sense control

Control ChatGPT’s built-in dictation with a DualSense on macOS. Hold **R2** to start dictating, release to finish, then tap **×** to send the draft after you review it. If ChatGPT queues the message, hold **×** again to **Steer** it into the current reply. A Swift menu bar app handles the controller. A [JSON profile](Sources/SenseControl/ChatGPT.json) maps its buttons to ChatGPT commands.

![Overview with the default voice trigger and Mac shortcut](Assets/Overview.png)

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

## Repair Accessibility after an update

If the switch in System Settings is on but R2 still shows **Enable Accessibility**, check **Overview**. Local builds use ad hoc signing by default. Rebuilding the executable can change its [code identity](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Importing a mapping leaves the signed app unchanged.

1. Choose **Quit Sense control** from the menu bar, then reopen the installed app. If Overview says **Accessibility Allowed**, you are done.
2. If the mismatch persists, quit Sense control again. To [reset only this app’s Accessibility approval](https://developer.apple.com/documentation/xcode/resetting-access-to-protected-resources-in-macos), run `tccutil reset Accessibility com.carlzhangxuan.SenseControl` in Terminal.
3. Reopen the same installed copy. In Overview, click **Open Settings**. Enable **Sense control** under Privacy & Security → Accessibility and authenticate in the macOS prompt.
4. Quit and reopen the app once more. Confirm **Accessibility Allowed** and **DualSense Connected** in Overview before trying R2.

## Steer a queued message

1. While ChatGPT is working, dictate a follow-up and review it. Tap **×** to submit it.
2. If the follow-up appears in the queue, hold **×** again for **500 ms**. Sense control looks for the **Steer** button beside the queued message, starting with the last item. You can release as soon as it triggers.
3. If ChatGPT already used the message, there is nothing to steer. A long press never presses Return or submits another draft. If a button is missing, disabled or unrecognized, check the queue in ChatGPT.

In **Mapping**, search for `Steer`. Change **Hold Send to Steer** to adjust the delay or choose **Off**. The hold follows the Send action if you move it. You can also assign **Steer queued** to a separate button. The gesture is for the current ChatGPT desktop app. ChatGPT Classic retains its normal Send action.

The queued action and the composer’s **Steer prompt** command operate on different messages. Sense control only presses a button with a matching action label and a queue control in the same group. It does not read queued text. The bundled labels are English. For a different ChatGPT language or a future layout, update the labels in the JSON profile. A different grouping of controls may require an app update.

## Default mapping

| Controller | Action | Default Mac input |
| --- | --- | --- |
| R2 | Start dictation on press, stop on release | ⇧⌘D twice, once per edge |
| Tap × | Send or queue the draft | Return |
| Hold × again | Steer the queued message | Steer button after 500 ms |
| ○ | Cancel the current recording, or escape | Cancel dictation or Esc |
| □ | Backspace | Delete |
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

The [bundled profile](Sources/SenseControl/ChatGPT.json) includes all 17 controller bindings, Mac shortcuts, target app identifiers, command IDs and English button labels. Profiles exported before 1.3 inherit the bundled Steer settings. Keep the full document when editing it. These excerpts illustrate the fields to change.

| If this changes | Edit this profile field |
| --- | --- |
| Default shortcut for dictation | `shortcuts.talk`, for example `Ctrl+Option+G` |
| ChatGPT command ID for voice input | The key paired with `"talk"` in `commands` |
| Dictation trigger behavior | `voiceMode` or `classicVoiceMode` |
| Button layout | `buttons`, for example `"r2": "talk"` |
| Dictation button names | The relevant array in `dictationLabels` |
| Steer delay | `queuedMessage.holdSendMilliseconds` from 250 to 2000, or 0 to disable |
| Queued message controls | `queuedMessage.steerLabels` for the action and `queuedMessage.rowLabels` for neighboring queue buttons |

The **toggle** mode taps the mapped shortcut on press and release. **hold** sends key-down on press and key-up on release. **buttons** looks for labeled dictation controls through Accessibility. ChatGPT Classic defaults to buttons because its shortcuts can differ. A custom dictation shortcut can override buttons mode. If a version exposes neither recognizable controls nor an applicable shortcut, update the profile or choose a working shortcut.

## Privacy and operation

ChatGPT records and processes the audio under its own settings. [OpenAI’s dictation FAQ](https://help.openai.com/en/articles/12168547-voice-dictation-faq) explains transcription and audio retention. Sense control does not record audio, read the transcript, use Apple Speech or paste a locally generated draft. Explicit Copy and Paste mappings send the corresponding keyboard shortcuts.

Only one controller is active at a time. A disconnect, pause or app switch interrupts a pending hold. The app checks the foreground target for editing and sending, ignores send presses during a hold, and looks for ongoing transcription before sending. It cannot confirm that ChatGPT accepted a key event. Check the native recording indicator and the draft, especially after an update. Avoid manually toggling dictation during a hold. If the microphone remains active, stop it in ChatGPT and verify the shortcut and mode.

## Architecture

- [ControllerCore](Sources/ControllerCore) is an independent Swift target. It uses GameController, normalizes button edges, tracks each held action, distinguishes taps from holds and computes stick velocity. It has no ChatGPT identifiers or keyboard shortcuts.
- [Profile.swift](Sources/SenseControl/Profile.swift) and [Shortcuts.swift](Sources/SenseControl/Shortcuts.swift) validate the mapping and resolve overrides. Changes to shortcuts or button assignments only require a mapping update.
- [Service.swift](Sources/SenseControl/Service.swift) coordinates application focus and press ownership. [Composer.swift](Sources/SenseControl/Composer.swift) handles native dictation and queue controls. [Output.swift](Sources/SenseControl/Output.swift) handles macOS input events.

Run `swift test` to check the controller, profiles, search, migration, shortcut resolution and dictation transitions. Tests use simulated inputs and never send a message. To test manually, verify the waveform appears while R2 is down, disappears on release, and leaves an editable, unsent draft. To check Steer, queue a follow-up in a test chat, hold **×** again and verify that the queued item is delivered once without sending a new draft.
