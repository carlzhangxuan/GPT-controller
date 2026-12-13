# Sense control

Use a DualSense with ChatGPT or Google Meet in Chrome on macOS. Choose **Overview → Application** to switch profiles. The button guide, Mapping page, app options and Open button follow your selection. Sense control remembers the last application and saves each profile’s button changes separately.

![Google Meet selected in Overview](Assets/MeetOverview.png)

## Build and run

You need macOS 14 or later, Xcode 15 or later with its command-line tools, and either the ChatGPT desktop app or Google Chrome. The Swift package uses Apple frameworks. GPT reply generation additionally requires a signed-in Codex CLI.

```sh
git clone https://github.com/carlzhangxuan/GPT-controller.git
cd GPT-controller
swift test
./build.sh
open "dist/Sense control.app"
```

The build script signs the app locally. Set `CODE_SIGN_IDENTITY` to use your own signing identity. The script does not notarize the app. Choose a permanent location such as `~/Applications` before granting Accessibility. If a rebuild leaves the app asking for permission, see [Repair Accessibility after an update](#repair-accessibility-after-an-update).

## First use

Direct builds include **Check for Updates…** in the menu bar. The local build above skips online update checks. See [Install, update and prepare a signed DMG](DISTRIBUTION.md) for the distribution workflow and an offline rehearsal.

1. Connect your controller using a USB data cable. For Bluetooth, unplug it and turn it off, then hold **Create + PS** until the lights flash. Select **DualSense Wireless Controller** in System Settings → Bluetooth. [Apple’s pairing guide](https://support.apple.com/en-us/111100) shows the buttons.
2. In Sense control → **Overview**, confirm that the controller is connected and enable **Accessibility** using **Open Settings**. Controller presses only update the status line if access is missing. They never open a permission prompt. This lets the app operate controls in the selected application.
3. Pick **ChatGPT** or **Google Meet** in **Overview → Application**. Existing installations start on ChatGPT with their previous assignments. The button beside the picker opens options for the active application. **Settings** covers all profiles, including the controller switch, Bluetooth, thumbsticks, Mac input and Accessibility.
4. Go to **Mapping** to assign actions or search for a button. **Restore defaults** removes only the selected profile’s local overrides. The menu named after the application handles JSON import and export. Release held buttons before using a new profile.

**Quick switch** — Click the controller icon in the macOS menu bar and choose **ChatGPT** or **Google Meet** under **Profile**. A checkmark shows the current profile. This works with the window closed and keeps the current app in front. Use the separate **Open** command to launch the selected app. The menu and **Overview → Application** share the same selection, even while controls are paused.

Closing the window leaves Sense control running. Use the menu bar to reopen, pause or quit. Before gaming, pause controls.

## Google Meet in Chrome

Choose **Google Meet**. Open the meeting link in regular Google Chrome and select that tab. You can now keep either Chrome or the Sense control panel in front. **Open Google Meet** opens the Meet home page. Chrome handles site permissions.

| Button | Before joining | During a call |
| --- | --- | --- |
| Tap R1 | Toggle microphone (⌘D) | Toggle microphone (⌘D) |
| Hold R2 | Unmute while held | Unmute while held |
| Tap L1 | Toggle camera (⌘E) | Toggle camera (⌘E) |
| Hold L2 | Show video while held | Show video while held |
| Tap △ | Check the mic selected in Meet or open the input menu | Open Meet audio settings |
| Hold × for one second | **Join now** or **Ask to join**. Release early to cancel. | No action |

**Temporary controls** leave an already-on device alone. If the device starts off, holding the trigger turns it on. Releasing the trigger turns it back off. The two holds work independently. Release both before joining. Square is unassigned by default. Existing custom bindings and imported profiles keep their assignments.

Sense control uses [Meet’s Mac shortcuts](https://support.google.com/meet/answer/9298571?hl=en) when the page has keyboard focus and a targeted Accessibility press otherwise. It rechecks device state after each change. When Sense control has focus, it presses only the verified Meet control through Accessibility without activating Chrome or sending a keyboard shortcut. Switching to a different app, pausing controls, switching profiles or disconnecting the controller ends temporary holds. If Chrome loses the original controls, the app warns you to check the mic or camera in Meet. Always check before changing tabs during a hold.

**Overview** and **Rebuttal** identify the selected Chrome meeting by code and periodically check the call and caption controls while the panel is open. This check does not read caption text. The footer shows which app has control focus. **Check tab** reports the stage, Join availability and device states. Close permission dialogs in Chrome yourself.

If the selected Chrome window, document or room changes, return to the original tab or choose **Use tab** in Sense control to confirm the new meeting. Capture cannot follow into a different room. Closing or hiding the panel releases its binding. With the panel closed, controls work only in the foreground Chrome meeting. Release temporary holds before changing tabs. If Chrome removes the original device control, verify mute and camera state manually.

**Joining from preview** works with English and Chinese button labels, including **Join now** (立即加入) and **Ask to join** (申请加入). Hold × for one second. If Chrome initially exposes the devices but no Join button, Sense control checks the same preview again at the end of the hold. A change of room or mic or camera state cancels the request.

Sense control uses Space only when Chrome confirms the exact Join button has keyboard focus. Otherwise it presses that button through Accessibility. It checks the result once and never repeats the activation automatically. If you see **Still in preview** or **Join unconfirmed**, check Meet before trying again. An admission request may need host approval.

**Check mic** uses Meet’s input selector, native check or preview meter. It never unmutes the microphone or starts the separate Mac input test. See [Google’s preview instructions](https://support.google.com/meet/answer/10409699?hl=en).

If another device is already connected and Meet offers **Switch here**, the media controls still work on the local preview. Handle device transfers in Meet. No mapping can leave a call. The adapter verifies the HTTPS Meet room URL, active window, document, stage and unique enabled control again before acting. Joining also requires unchanged media settings.

The [Meet profile](Sources/SenseControl/GoogleMeet.json) maps all 17 buttons to these six actions or Unassigned. Its JSON cannot change the browser, website or join gesture.

![Google Meet mappings](Assets/MeetMapping.png)

### Rebuttal

Choose **Overview → Application → Google Meet → Rebuttal**. With everyone’s consent, select a source and click **Start**. Only one source runs at a time.

- **Meet captions** is the default. Join in Chrome, [turn on live captions](https://support.google.com/meet/answer/15077804) and choose the spoken language in Meet. Leave the meeting tab selected in Chrome. Sense control uses Accessibility to read visible speaker names and text from the caption region. It recognizes English and Chinese interface labels. It does not turn on the microphone or change your Meet settings.
- **Mac input** transcribes the default Mac input in English or Mandarin Chinese. The first use requests Speech Recognition and Microphone access. Choose the device in macOS Sound settings before starting. This source can hear you **even when you’re muted in Meet**. It does not capture the remote audio stream or identify individual speakers. It requires [on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) for the chosen language. If unavailable, try Meet captions.

**Start** for Meet captions becomes available when the selected tab is an active call with captions enabled. Look for **In call**, **Captions on** and **Ready to start**. Sense control recognizes the **Captions and translations** toggle in the English and Chinese call toolbar. It checks the switch state or a visible captions panel before enabling Start.

If you see **Call unverified**, reveal the toolbar with the Leave button. If the call is recognized but CC cannot be verified, show the captions panel in Meet. For multiple pages, close Chrome's split view or side panel. Use the refresh button to check again. **Waiting for captions** means capture has started and is waiting for visible speech. **Reading captions** indicates recognized rows.

Each line shows the speaker and the time Sense control first saw that sentence. Live corrections can change the text. **Click** a line or **Shift-click** another line to select a range. Adjust **Previous lines** from 0 to 10 to include earlier context (default 2). **Copy** places only that excerpt, including names and times, on the system clipboard. **Follow live** returns to the newest text.

**Stop** keeps the last 300 lines in memory for review. Leaving Rebuttal, hiding or minimizing the window, pausing controls, or putting the Mac to sleep also stops capture. **Clear**, a new session, closing the window, switching profiles or quitting discards the transcript. Sense control does not save the audio or transcript. Copied text remains on the system clipboard until replaced.

If **Waiting for captions** persists, check that captions are visible in the selected Chrome call and that Sense control has Accessibility access. The reader ignores chat and unrelated text. It can miss lines if Chrome hides the speaker or Meet changes the caption layout. Changing the selected Chrome document or window ends the Meet session.

### GPT reply preview

Install [Codex CLI](https://developers.openai.com/codex/cli/) and run `codex login` with ChatGPT. Sense control looks for the CLI in the standard Homebrew locations, `~/.local/bin` and the Codex app. Check `codex login status` if prompted. No separate API key is needed. Tested with Codex CLI 0.160.1.

1. Select the sentence or range you want to respond to. Review the highlighted passage and **Previous lines** under **Excerpt**.
2. Choose **Wording** and a GPT model. **GPT · Default** uses the CLI default without personal project configuration. [Other model choices](https://developers.openai.com/codex/models/) depend on your account.
3. Click **Generate** for a short reply in the language of the selected text. **Copy** next to the reply copies the draft. Changing the selected text, wording, previous lines or model clears the old result. Click **Generate** again when ready.

**Generate** and **Regenerate** send the selected words, preceding context and wording instructions to OpenAI via [Codex CLI](https://learn.chatgpt.com/docs/non-interactive-mode). This uses your account’s limits. Sense control omits speaker labels, timestamps and meeting metadata. Names and personal information spoken in the excerpt are still part of its text. Obtain consent and review the excerpt before sending. The CLI runs a fresh, ephemeral read-only session with the prompt on standard input. Cancel stops the local request but cannot retract text already submitted.

**Voice** settings remain a separate preview. They do not change the draft. Nothing is posted, spoken or played back into the meeting.

![Rebuttal with sample speaker turns and two lines of context](Assets/Rebuttal.png)

## ChatGPT dictation

![ChatGPT selected in Overview](Assets/Overview.png)

1. Open a chat in the ChatGPT desktop app. Click its **Dictate** microphone once to handle any first-use prompts, then stop dictation. Allow microphone access for **ChatGPT**. Use a microphone available to your Mac. [Sony’s compatibility guide](https://www.playstation.com/en-us/support/hardware/pair-dualsense-controller-bluetooth/) describes the controller microphone limitations.
2. Hold **R2**. Wait for ChatGPT’s dictation indicator, speak, then release. Review the draft before pressing **×**. The first launch may take a moment. Releasing before the app is ready cancels the pending start.

3. Tap **×** to send. If the message is queued, tap **□** to Steer it. To change focus behavior, open the options beside **Overview → Application**. Turn off **Bring ChatGPT forward from other apps** to limit dictation to ChatGPT and Sense control.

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

## Choose a model and reasoning effort

With ChatGPT in front, press **L2** to open the effort panel. Use the **left stick** or **← →** to adjust effort. Each sideways push changes one step. Center the stick to rearm it. Press **↑** once to open **Select model**. Release L2 and use the D-pad to navigate the list, then press **×** to choose or **○** to exit. Stick input stops at the model list. L2 never activates the pointer. Hold **L3** for pointer controls.

| Gesture | Action |
| --- | --- |
| ↑ ↓ ← → on their own | Send the corresponding arrow key to ChatGPT |
| Press L2 | Show the effort panel immediately |
| Left stick or D-pad ← → in the effort panel | Adjust reasoning effort |
| First ↑ in the effort panel | Open Select model without moving the selection |
| D-pad in Select model | Navigate with or without L2 |
| × during selection | Activate the focused menu choice when it can be verified |
| ○ during selection | Exit selection and dismiss the recognized menu |

Confirm a model before switching to effort. Some controls apply immediately. Check the result in ChatGPT. If a menu is closed manually, use **○** to leave selection mode. During selection, **×** cannot send the draft. Changing profiles or leaving the ChatGPT window cancels queued directions.

**Model controls** uses the configurable **Open effort** shortcut, then targets the model switch inside the popover for the first ↑. It never switches to recent models automatically. **Open models** remains a separately assignable shortcut for recent models.

Imported profiles and custom L2 bindings keep their existing assignments. To opt in, assign **Model controls** to L2 or another button. Select **Hold for pointer** to keep pointer control alone. The model controls are scoped to the primary ChatGPT desktop app. They never bring it to the foreground or run in Google Meet.

## Default ChatGPT mapping

| Controller | Action | Default Mac input |
| --- | --- | --- |
| R2 | Start dictation on press, stop on release | ⇧⌘D twice, once per edge |
| Tap × | Submit a question answer or send the draft | Card button or Return |
| Tap □ | Steer the queued message | Steer button |
| ○ | Cancel the current recording, or escape | Cancel dictation or Esc |
| △ | New line | Shift + Return |
| L1 | Undo | ⌘Z |
| D-pad | Navigate in ChatGPT | Arrow keys |
| Press L2 | Open effort | ⌃⇧M |
| ↑ in effort | Choose a model | Activate the model switch |
| L3 + left stick | Move the pointer | Mouse movement |
| L3 + right stick | Scroll vertically | Scroll wheel |
| L3 + R1 | Click inside ChatGPT | Left mouse button |
| Touchpad button | Hold for 0.8 seconds to open the selected app | App activation |
| R3, Create, Options | Unassigned | — |

![Search and edit controller actions, shortcuts and profiles](Assets/Mapping.png)

## When ChatGPT changes its shortcuts

**Start with Mapping → Rescan ChatGPT.** Sense control checks the local keyboard overrides at `$CODEX_HOME/keybindings.json`, defaulting to `~/.codex/keybindings.json`, on launch, on rescan and before primary-app dictation. The current profile recognizes overrides for dictation, submit and new chat. It uses the first supported shortcut for each known command. This is a best-effort lookup of a [desktop app settings format](https://github.com/openai/codex/issues/27835) that may change. A missing override file means the profile defaults are used. Rescan cannot infer a new built-in shortcut from a future ChatGPT release.

- **Change the voice button** in Overview. Selecting another button swaps its action with the previous voice button.
- **Find any binding** in Mapping by typing a button name, action or shortcut, such as `R2`, `voice`, `Send` or `Cmd+Shift+D`. Pick an action from the menu. Click the shortcut on the right to record a replacement or choose its modifiers and key. The editor only listens for keys within Sense control while recording a shortcut.
- **Match the dictation command** to ChatGPT’s **Toggle composer inline dictation** shortcut. A live voice conversation, meeting recording and a combined transcription-and-send command have different behavior. Keep the send shortcut separate.
- **Resolve conflicts** using the priority order of manual override, detected shortcut, then profile default. **Use automatic** removes one manual override. **Restore defaults** clears local button and shortcut overrides while keeping the selected profile. These settings do not modify ChatGPT.

## Update the ChatGPT profile without rebuilding

Use **Mapping → ChatGPT → Export JSON**, edit the exported file, then choose **Import JSON**. The app validates the file and applies a snapshot immediately. Import the file again to pick up subsequent edits. Local overrides stay in place during import. **Use built-in profile** returns to the bundled defaults. Only import profiles you trust. They can change the keyboard actions sent to ChatGPT.

The [bundled ChatGPT profile](Sources/SenseControl/ChatGPT.json) includes all 17 controller bindings, Mac shortcuts, target app identifiers, command IDs and English button labels. Older profiles inherit missing field names and queue metadata while keeping existing button bindings. Keep the full document when editing it. These excerpts illustrate the fields to change.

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

ChatGPT records and processes dictation under its own settings. [OpenAI’s dictation FAQ](https://help.openai.com/en/articles/12168547-voice-dictation-faq) explains transcription and audio retention. Viewing the input name and using R2 require no microphone permission for Sense control. **Test mic** measures input levels for five seconds without saving, playing back, transcribing or transmitting audio. **Rebuttal → Mac input** uses the microphone for on-device transcription only after you click Start. **Meet captions** reads the text provided by Meet. See [Rebuttal](#rebuttal) for how text is handled. Explicit Copy and Paste mappings send the corresponding keyboard shortcuts.

Only one controller is active at a time. A disconnect, pause or app switch interrupts a pending hold. The app checks the foreground target for editing and sending, ignores send presses during a hold, and looks for ongoing transcription before sending. It cannot confirm that ChatGPT accepted a key event. Check the native recording indicator and the draft, especially after an update. Avoid manually toggling dictation during a hold. If the microphone remains active, stop it in ChatGPT and verify the shortcut and mode.

## Architecture

- [ApplicationProfile.swift](Sources/SenseControl/ApplicationProfile.swift) defines the available apps, names, supported actions and profile import/export. The controller layer does not depend on an application.
- [ChromeMeet.swift](Sources/SenseControl/ChromeMeet.swift) reads the foreground Chrome window through macOS Accessibility. [MeetRoom.swift](Sources/SenseControl/MeetRoom.swift) distinguishes previews, transfer prompts and calls. It uses room information only during the gesture and does not store it.

- [ControllerCore](Sources/ControllerCore) is an independent Swift target. It uses GameController, normalizes button edges, tracks each held action, distinguishes taps from holds and computes stick velocity. It has no ChatGPT identifiers or keyboard shortcuts.
- [Profile.swift](Sources/SenseControl/Profile.swift) and [Shortcuts.swift](Sources/SenseControl/Shortcuts.swift) validate the mapping and resolve overrides. Changes to shortcuts or button assignments only require a mapping update.
- [Service.swift](Sources/SenseControl/Service.swift) coordinates application focus and press ownership. [Composer.swift](Sources/SenseControl/Composer.swift) handles native dictation. [ChatControls.swift](Sources/SenseControl/ChatControls.swift) identifies the message field and queued actions. [Question.swift](Sources/SenseControl/Question.swift) associates answer fields with question controls. [Steer.swift](Sources/SenseControl/Steer.swift) handles button activation and queue checks. [Output.swift](Sources/SenseControl/Output.swift) handles macOS input events.
- [Microphone.swift](Sources/SenseControl/Microphone.swift) observes the default Core Audio input and runs an optional, device-specific level check. [MicrophonePanel.swift](Sources/SenseControl/MicrophonePanel.swift) displays its results.

Run `swift test` to check the controller, profiles, search, migration, shortcut resolution, dictation transitions and microphone state changes. Tests cover profile isolation, migration and simulated Meet controls, focus changes, captions, speech input, excerpt selection and a stubbed Codex CLI. They never open a microphone, send a message or join a meeting. To test manually, verify the waveform appears while R2 is down, disappears on release, and leaves an editable, unsent draft. To check Steer, queue a follow-up in a test chat, tap **□** once and leave the mouse alone. Verify the new instruction arrives during the current reply without manually clicking Steer. A manual click invalidates the test.
