# Sense control guide

[Devices](#input-devices) · [ChatGPT](#chatgpt-dictation) · [Google Meet](#google-meet-in-chrome) · [General Input](#general-input) · [Apple Music](#apple-music) · [Rebuttal](#rebuttal) · [Privacy](#privacy-and-operation)

## Updates and launch at login

The menu bar and **Global Settings → General** show the installed version and build number. Under **General**, select **Launch at login** to start Sense control when you sign in to this Mac. It starts off unchecked. If macOS requests approval, follow **Approve in Settings…** to Login Items.

Starting with 1.11.0, the GitHub build checks once a day for a signed update and downloads it in the background. Quit Sense control from its menu to install a ready update. Closing the panel leaves the app running. Turn off **Install updates on quit** to review updates before installing. You can also turn off automatic checks and use **Check for Updates…** manually. These settings apply to every profile.

People using 1.10.0 or earlier need to [download the update-enabled version](https://github.com/carlzhangxuan/GPT-controller/releases/latest) once. A change of app signature can require another Accessibility approval on macOS.

## Select a profile

New installations start with **General Input**, the system-wide profile. Upgrades keep your last selection, language and custom mappings. Release held buttons, then choose **ChatGPT**, **Google Meet**, **General Input** or **Apple Music** from **Profile** at the top right. The same choices appear in the menu bar even when the panel is closed.

### Controller shortcuts

Close the window and leave Sense Control running in the menu bar. Hold **L1** for 0.45 seconds to show the wheel over the current app. Use the D-pad or your chosen stick, then release **L1** to switch. Release without choosing to keep the current profile. A checkmark identifies the active profile. The wheel leaves focus in the current app.

| ↑ | → | ↓ | ← | ○ |
| --- | --- | --- | --- | --- |
| ChatGPT | Google Meet | General Input | Apple Music | Off |

In **Global Settings → General → Controller shortcuts**, set **Wheel stick** to **Left** (default), **Right** or **Both**. With **Both**, either stick can choose a profile. Centering a stick keeps the highlight. The D-pad works in all three modes. This setting only affects the wheel.

Press **Options** to bring up **Overview**. In **Global Settings → General → Controller shortcuts**, change either button or choose **None** to release it. Picking the other shortcut’s button swaps the two. The four directions stay available for navigation. If **○** is reserved, the wheel shows a different button for Off.

These shortcuts take priority over all app profiles, including imported mappings. **Mapping** marks the buttons as **Global**. Existing assignments become available again when you release the button in General. Both shortcuts work in **Off**. Quit Sense Control to stop them entirely.

Choose **Off** to pause app shortcuts, temporary desktop button mappings, lighting effects and transcription. The menu bar icon changes to a power symbol. Off stays selected across restarts, even with **Launch at login** enabled. Use **Resume** in Overview to return to your last profile or choose a different one. Your assignments and lighting preferences stay saved.

The **Overview** sidebar shows device connections and Accessibility status. To manage access, open **Global Settings → General → macOS permissions → Accessibility**. Use **Mapping** to search for a button, action or shortcut. **Global Settings** holds shared settings and the default speaker. Switching profiles keeps startup, updates, permissions, keyboard lighting, controller lighting and thumbstick settings unchanged. Only ChatGPT currently uses the thumbsticks for pointer control.

Each profile keeps its own controller, keyboard and mouse mappings. General Input works across apps when selected. ChatGPT, Google Meet and Apple Music use their own bindings, even if you have customized General Input.

### Choose a speaker

Open **Overview → Speaker** in any profile, including Apple Music. Choose an output on the right. The checkmark shows your saved preference. **In use** marks the device macOS is using now. The menu bar lets you change the current profile’s choice with the window closed.

Use **Global Settings → Speaker** to choose the shared output. The initial **Mac Default** leaves your Mac output alone.

- **Use Global Setting** inherits the shared choice.
- **Mac Default** bypasses the shared choice for this profile.
- A device such as **DualSense · USB** selects that output when you choose it and when the profile starts. The controller appears whenever macOS lists its USB output, regardless of headphone detection.

Speaker changes the Mac output for **all apps following the system default**. Apps with their own output settings may keep using those. A manual switch in macOS takes priority until you reselect an output or switch profiles. **Mac Default**, **Off** and quitting restore the previous output only if it is still available and Sense Control still controls the route. If a saved output is unavailable, reconnect it and select it again. To try an output without changing the default, use [Sound → Test output](#check-your-microphone).

## Input devices

In **Overview**, Apple Music shows the controller, keyboard, mouse and speaker. Other profiles also show **Sound** and **Camera**. Select a connected device in the sidebar. Switch profiles to compare actions for that device. Click the profile’s **options** button above the device list to choose a dictation language or check a Meet tab, even without a controller. Missing devices are dimmed. Wake a sleeping peripheral and click the refresh arrow to check again. A USB receiver alone does not count as a connected mouse. Sense Control Pro checks compatible Logitech Bolt receivers for live device names and types.

- **Controller** keeps your DualSense controls, light bar and button mappings.
- **Keyboard** shows actions and shortcuts for the active profile. Choose **Map keys** to bind Control + Option + a key to an action. For example, assign ⌃⌥D to **Hold to dictate**, hold the chord while speaking and release to finish. Ordinary typing is unchanged.
- **Mouse** supports middle click, Back and Forward. For mice using standard macOS events, set the side buttons to send Back and Forward in the vendor app if necessary.
- **Sound** lets you [test a microphone or headphones](#check-your-microphone) before making either one the Mac default.
- **Speaker** sets the [preferred output](#choose-a-speaker) for this profile.
- **Camera** previews the selected camera locally after you click **Start preview**. Quality and mirroring affect the preview only. Switching away stops the preview. No video is recorded or shared.

Keyboard and mouse bindings start at **System default** except in Apple Music. Each profile stores its own assignments. Keyboard shortcuts and standard mouse buttons apply across devices on this Mac. For example, the same side button can start dictation in General Input and hold the mic open in Meet.

- **General Input** uses a focused text field or terminal for its built-in dictation, Return and arrow actions. Custom actions also work in ordinary app windows. Secure input is excluded.
- **ChatGPT** uses the enabled ChatGPT app in front.
- **Google Meet** requires the linked meeting tab in the foreground in Chrome. To change meetings, open **Meet controls** and choose **Use tab**. Hold a mapped Join button for one second in preview.
- **Apple Music** uses playback shortcuts while Music is in front and you are outside text fields.

A warning means a shortcut is reserved or unavailable. **Restore defaults** resets only the selected device category in the current profile. Importing or exporting controller JSON leaves these local assignments alone.

## ROG Azoth Extreme and MX Master 4

### ROG Azoth Extreme

In **Overview → Keyboard**, click a supported key on the US layout and choose an action for **Control + Option + key**. In General Input you can also change the trigger modifiers, including **Key only** on a function key. A dot marks each assignment. **Map keys** opens the searchable list.

Open **Lighting & OLED** or **Global Settings → Keyboard**. Connect one compatible Azoth Extreme by USB and select an active profile. Sense control checks the [USB lighting interface](https://www.usb.org/sites/default/files/hutrr84_-_lighting_and_illumination_page.pdf) before driving the 81 lights directly from macOS. Armoury Crate is optional.

- **Keyboard** is the default. The keyboard runs its own lighting and the preview shows sample colors.
- **Test lights** runs an eight-second color sweep, then resumes your selected mode.
- **Solid**, **Spectrum** and **Breathe** share a brightness slider. Pick a color for Solid or Breathe. Select **Keyboard** to return control to the built-in effects.

Under **OLED display**, click **Design image…**, choose **Wave**, **Halo** or **Spectrum**, add optional text and select **Save PNG…**. The editor previews and exports a 368 × 194 image locally. It cannot write to the physical screen. See [ASUS’s OLED guide](https://rog-forum.asus.com/t5/technologies-explained/rog-azoth-azoth-extreme-oled-customization-upload-your-own-image/ba-p/1063996) for importing images with compatible ASUS software. Use the [keyboard shortcuts](https://dlcdnets.asus.com/pub/ASUS/Accessory/Keyboard/ROG_Azoth_Extreme/Q23057_M702_AZOTH_PRIME_QSG_PRINT4.pdf?model=ROG%2520Azoth%2520Extreme#page=2) `Fn + [` and `Fn + ]` to adjust screen brightness.

### MX Master 4

In **Overview → Mouse**, hover over a button name to locate it on the mouse, then choose an action. The [graphite MX Master 4 image](Assets/CREDITS.md#mx-master-4) is bundled for offline use. Mouse color is illustrative. **Haptic Sense** and **Gesture button** require one recognized MX Master 4 on a compatible Logi Bolt receiver. Left click, right click and scrolling keep their usual behavior. **Global Settings → Mouse** links to macOS Mouse settings and to Logi Options+ when installed.

With a single mouse, Sense control can also read Back and Forward directly through Bolt when the receiver already reports them. If another app handles the same button, both actions may run. Return the assignment to **System default** to stop the Sense control action. Sense control leaves existing Bolt assignments intact and requests only temporary control of supported extra buttons.

**Off** and normal **Quit** release temporary mouse controls and return lighting to the keyboard. Closing the panel keeps the profile active. If a device does not return to its usual behavior after a forced quit or connection failure, reconnect it.

## DualSense light bar

Click the light status beside the controller color in Overview or open **Global Settings → Controller**. Brightness and mode apply across profiles. The 3D preview follows the controller. **Test light** runs an eight-second color sequence while idle without using the microphone.

- **Status** (default) uses blue for idle, red for dictation or an active Meet mic, purple while preparing or processing dictation, and orange for a muted Meet mic.
- **Rainbow** cycles through colors while idle. Voice and Meet states take priority.
- **System** restores the previous light color. Choosing **Off** or quitting also releases the light.

Meet colors require a recognized microphone control in the selected meeting with Chrome or Sense control in front. When the control is missing or ambiguous, the light returns to idle. Check Meet itself for the current mute state. Light checks read control labels without starting captions or recording. Availability depends on [light support in Game Controller](https://developer.apple.com/documentation/gamecontroller/gccontroller/light).

## Apple Music

Select **Apple Music** and press **R3** on the controller or click **Open Music** to bring the Mac Music app forward. Opening Music does not send a play command. Playback controls use [Apple’s Music shortcuts](https://support.apple.com/guide/music/keyboard-shortcuts-mus1019/mac). Leave the search field or finish editing before using them.

| Action | DualSense | Keyboard | Mouse |
| --- | --- | --- | --- |
| Play or pause | × | ⌃⌥Space | Middle click |
| Previous / next track | ← / → | ⌃⌥← / ⌃⌥→ | Back / Forward |
| Music volume up / down | ↑ / ↓ | ⌃⌥↑ / ⌃⌥↓ | — |
| Seek backward / forward | L2 / R2 | — | — |
| Stop / show current song | ○ / △ | — | — |
| Queue / MiniPlayer / search | □ / Touchpad / Create | — | — |

Use **Mapping** to change assignments for each device. Select **System default** to release a keyboard shortcut or mouse button. **Restore defaults** brings back the Music assignments for the selected device.

## General Input

1. Choose **Profile → General Input** and open **General Input options** in Overview. Click **Set up General Input** if shown and allow Speech Recognition and Microphone access. Choose Chinese (Simplified), English (US) or Japanese in Overview or the menu bar. Chinese is the default.
2. Focus a text field in an app such as Notes or Mail, or a prompt in Terminal or iTerm. Hold **R2**, wait for **Listening**, speak and release. Keep the field focused while the final text arrives. Changing the field, window, profile or language cancels dictation.
3. Review the inserted line. **×** presses Return, which can **execute a command** in a terminal or add a newline in an editor. Presses during dictation are ignored. The D-pad sends ordinary arrow keys. Command history and accepting a suggestion with **→** depend on the active shell or CLI.

General Input uses the Mac default microphone and [Apple on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition). If a language is unavailable, check Dictation languages in macOS Keyboard settings. Sense control does not save the audio or text, use the clipboard or start ChatGPT. The destination app handles text as usual. Secure fields are excluded. Some custom editors may not expose a focused field or accept simulated text input.

### Map a function key, controller or mouse button

Open **General Input → Mapping** and select the device. Click its current action to choose a replacement. The action library includes macOS, editing, text selection, navigation, windows, Finder, browser and terminal shortcuts. These use the standard key combinations. The frontmost app and your Mac’s keyboard settings determine what they do.

For example, open **Keyboard**, check **Function keys**, and change the modifiers beside **F8** to **Key only**. Click **System default** on that row. Choose one action and click **Save**.

| Tab | Example |
| --- | --- |
| Actions | Search for Spotlight, Mission Control, Copy selection or Search command history. |
| Shortcut | Record a chord or choose a key and any combination of ⌃ ⌥ ⇧ ⌘. Use the picker if macOS intercepts the shortcut. |
| Sequence | Choose **Load example → Copy current line** or build up to 12 steps. Select a step to set its key and a wait of 0–2,000 ms before it. Changing foreground apps cancels the remaining steps. |
| Open App | Pick an application to launch or bring to the front. |
| Script | Select a trusted local file, check the path and confirm that you trust it. Each press starts one run. |

Choose **Preview** in the editor to see a shortcut or sequence before saving. Use **Test mappings** to try the controller, a mapped key or a mouse button, or choose a trigger and click **Test**. The test shows the configured result without sending output, recording audio, opening apps or running scripts. Close the test window and switch to another app to use the real mapping.

Each keyboard row has its own trigger. F1–F20 support a single key or Shift alone. Other keys require Control, Option or Command. If your keyboard sends a media action, hold Fn to send a standard function key. A shortcut used as an output cannot also be a trigger. Choose **System default** to release the key. Use **Restore defaults** to clear that device’s local mappings.

Scripts run with your user permissions, with the selected file’s folder as the working directory. The supported extensions are `.sh`, `.zsh`, `.command` (zsh), `.bash`, `.applescript` and `.scpt`. Sense Control stores the file path and a digest. It runs a verified temporary copy, one script at a time, with a 30-second timeout. If you change the script, select it again. Check anything the script calls separately. Only choose scripts you trust.

Custom General Input actions and keyboard triggers stay on this Mac. Controller JSON exports custom actions as unassigned and cannot activate scripts or apps. Changing profiles leaves the mappings saved.

## ChatGPT dictation

![ChatGPT selected in Overview](Assets/Overview.png)

1. Open a chat in the ChatGPT desktop app. Click its **Dictate** microphone once to handle any first-use prompts, then stop dictation. Allow microphone access for **ChatGPT**. Use a microphone available to your Mac. [Sony’s compatibility guide](https://www.playstation.com/en-us/support/hardware/pair-dualsense-controller-bluetooth/) describes the controller microphone limitations.
2. Hold **R2**. Wait for ChatGPT’s dictation indicator, speak, then release. Review the draft before pressing **×**. The first launch may take a moment. Releasing before the app is ready cancels the pending start.

3. Tap **×** to send. With the default mapping, a tap just after release can wait up to two seconds for the same focused ChatGPT draft. If the editor changes or Send stays disabled, review the draft and try again. If the message is queued, tap **□** to Steer it. To change focus behavior, open **ChatGPT options** above the device list. Turn off **Bring ChatGPT forward from other apps** to limit dictation to ChatGPT and Sense control.

## Check your microphone

Open **Overview → Sound** or **Global Settings → Sound**. Pick an **Input** or **Output** to test it. Choosing a device or running a test leaves your Mac defaults alone. Click **Make default** to use the selected device in apps that follow macOS. Apps such as Meet can have their own device settings. Volume and mute affect the selected device across apps.

**Monitor mic** keeps the selected microphone open across tabs, profiles, Off and window closure. It starts only when you click the button. Stop it from Sound, the footer or **Stop Mic Monitor** in the menu bar. Unplugging the device, losing the stream, sleeping the Mac, switching macOS users or quitting stops the monitor. It never resumes automatically or changes microphones when the system default changes.

The number and colored bar show the loudest input channel’s 50 ms RMS level in dBFS. The scale runs from −60 to 0. The white marker holds recent sample peaks. The small graph shows the last 1.6 seconds. The monitor keeps level values in memory and never saves, transcribes or sends audio. A signal here can appear while a call is muted. The Google Meet Sound card separately shows the microphone state reported by the linked tab when available. Neither indicator confirms what another participant hears.

**Test output** meters the generated left and right tones before device gain. It does not capture other applications or measure the speaker’s acoustic volume. **Global Settings → Speaker** still sets the shared output preference. **Global Settings → Camera** opens the same manual preview controls as Overview.

With a DualSense connected over USB, look for these options when macOS exposes them.

- **DualSense · USB microphone** — Click **Test mic** and speak for five seconds. Allow microphone access if prompted. The meter shows the input level. **Sound detected** means a sustained signal, including possible background noise. The app saves no audio.
- **DualSense · USB headphones** — Plug headphones into the controller’s 3.5 mm jack. If the output is muted or at zero, unmute it or raise its volume gradually. Click **Test output** to hear a short tone on the left, then the right. **Tones sent** confirms playback was sent to the device. Listen to confirm both sides.

Click **Stop test** or **Stop** to end a test early. Disconnecting the selected device, leaving Sound or starting controller dictation also stops the test. The app never redirects an active test to a different device.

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

Sense control asks ChatGPT to focus its message field before dictation, after transcription and before sending. It uses the field identifier, accessible name or a multiline editor near the Dictate button. It requests the [Electron accessibility tree](https://www.electronjs.org/docs/latest/tutorial/accessibility) when available. If the field is unavailable, dictation can still use the configured shortcut.

With the default Send mapping, if the editor cannot take focus, **×** can use the single visible **Send** or **Queue** button next to **Dictate** in the same window. Custom shortcuts keep their keyboard behavior. Sense control never follows a Send button press with a second submission. Question cards keep their own controls.

With **Bring ChatGPT forward from other apps** enabled, □ can restore a running ChatGPT window. For up to a minute after a completed dictation, Send can return to the same ChatGPT window. Turn this off while gaming. Steer is for the primary ChatGPT desktop app.

## Default ChatGPT mapping

| Controller | Action | Default Mac input |
| --- | --- | --- |
| R2 | Start dictation on press, stop on release | ⇧⌘D twice, once per edge |
| Tap × | Submit a question answer or send the draft | Card button, Return or verified Send button |
| Tap □ | Steer the queued message | Steer button |
| ○ | Cancel the current recording, or escape | Cancel dictation or Esc |
| △ | New line | Shift + Return |
| Create | Undo | ⌘Z |
| D-pad | Navigate in ChatGPT | Arrow keys |
| Press L2 | Open effort | ⌃⇧M |
| ↑ in effort | Open the model list when supported | Activate the model switch |
| L3 + left stick | Move the pointer | Mouse movement |
| L3 + right stick | Scroll vertically | Scroll wheel |
| L3 + R1 | Click inside ChatGPT | Left mouse button |
| Touchpad button | Hold for 0.8 seconds to open the selected app | App activation |
| R3 | Unassigned | — |

Some ChatGPT versions open the effort panel but ignore arrow keys. Check the current selection in ChatGPT before confirming.

![Search and edit controller actions, shortcuts and profiles](Assets/Mapping.png)

## Google Meet in Chrome

Choose **Google Meet**. Open the meeting link in regular Google Chrome and select that tab. You can now keep either Chrome or the Sense control panel in front. **Open Google Meet** opens the Meet home page. Chrome handles site permissions.

| Button | Before joining | During a call |
| --- | --- | --- |
| Tap R1 | Toggle microphone (⌘D) | Toggle microphone (⌘D) |
| Hold R2 | Unmute while held | Unmute while held |
| Tap Create | Toggle camera (⌘E) | Toggle camera (⌘E) |
| Hold L2 | Show video while held | Show video while held |
| Tap △ | Check the mic selected in Meet or open the input menu | Open Meet audio settings |
| Hold × for one second | **Join now** or **Ask to join**. Release early to cancel. | No action |

**Temporary controls** leave an already-on device alone. If the device starts off, holding the trigger turns it on. Releasing the trigger turns it back off. The two holds work independently. Release both before joining. Square is unassigned by default. Existing custom bindings and imported profiles keep their assignments.

Sense control uses [Meet’s Mac shortcuts](https://support.google.com/meet/answer/9298571?hl=en) when the page has keyboard focus and a targeted Accessibility press otherwise. It rechecks device state after each change. When Sense control has focus, it presses only the verified Meet control through Accessibility without activating Chrome or sending a keyboard shortcut. Switching to a different app, choosing **Off**, switching profiles or disconnecting the controller ends temporary holds. If Chrome loses the original controls, the app warns you to check the mic or camera in Meet. Always check before changing tabs during a hold.

**Overview** and **Rebuttal** identify the selected Chrome meeting by code and periodically check the call and caption controls while the panel is open. This check does not read caption text. The footer shows which app has control focus. **Check tab** reports the stage, Join availability and device states. Close permission dialogs in Chrome yourself.

If the selected Chrome window, document or room changes, return to the original tab or choose **Use tab** in Sense control to confirm the new meeting. Capture cannot follow into a different room. Closing or hiding the panel releases its binding. With the panel closed, controls work only in the foreground Chrome meeting. Release temporary holds before changing tabs. If Chrome removes the original device control, verify mute and camera state manually.

**Joining from preview** works with English and Chinese button labels, including **Join now** (立即加入) and **Ask to join** (申请加入). Hold × for one second. If Chrome initially exposes the devices but no Join button, Sense control checks the same preview again at the end of the hold. A change of room or mic or camera state cancels the request.

Sense control uses Space only when Chrome confirms the exact Join button has keyboard focus. Otherwise it presses that button through Accessibility. It checks the result once and never repeats the activation automatically. If you see **Still in preview** or **Join unconfirmed**, check Meet before trying again. An admission request may need host approval.

**Check mic** uses Meet’s input selector, native check or preview meter. It never unmutes the microphone or starts the separate Mac input test. See [Google’s preview instructions](https://support.google.com/meet/answer/10409699?hl=en).

If another device is already connected and Meet offers **Switch here**, the media controls still work on the local preview. Handle device transfers in Meet. No mapping can leave a call. The adapter verifies the HTTPS Meet room URL, active window, document, stage and unique enabled control again before acting. Joining also requires unchanged media settings.

The [Meet profile](Sources/SenseControl/GoogleMeet.json) maps all 17 buttons to these six actions or Unassigned. Its JSON cannot change the browser, website or join gesture.

![Google Meet mappings](Assets/MeetMapping.png)

### Rebuttal

Choose **Profile → Google Meet**, then open **Rebuttal**. With everyone’s consent, select a source and click **Start**. Only one source runs at a time.

- **Meet captions** is the default. Join in Chrome, [turn on live captions](https://support.google.com/meet/answer/15077804) and choose the spoken language in Meet. Leave the meeting tab selected in Chrome. Sense control uses Accessibility to read visible speaker names and text from the caption region. It recognizes English and Chinese interface labels. It does not turn on the microphone or change your Meet settings.
- **Mac input** transcribes the default Mac input in English or Mandarin Chinese. The first use requests Speech Recognition and Microphone access. Choose the device in macOS Sound settings before starting. This source can hear you **even when you’re muted in Meet**. It does not capture the remote audio stream or identify individual speakers. It requires [on-device recognition](https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition) for the chosen language. If unavailable, try Meet captions.

**Start** for Meet captions becomes available when the selected tab is an active call with captions enabled. Look for **In call**, **Captions on** and **Ready to start**. Sense control recognizes the **Captions and translations** toggle in the English and Chinese call toolbar. It checks the switch state or a visible captions panel before enabling Start.

If you see **Call unverified**, reveal the toolbar with the Leave button. If the call is recognized but CC cannot be verified, show the captions panel in Meet. For multiple pages, close Chrome's split view or side panel. Use the refresh button to check again. **Waiting for captions** means capture has started and is waiting for visible speech. **Reading captions** indicates recognized rows.

Each line shows the speaker and the time Sense control first saw that sentence. Live corrections can change the text. **Click** a line or **Shift-click** another line to select a range. Adjust **Previous lines** from 0 to 10 to include earlier context (default 2). **Copy** places only that excerpt, including names and times, on the system clipboard. **Follow live** returns to the newest text.

**Stop** keeps the last 300 lines in memory for review. Leaving Rebuttal, hiding or minimizing the window, choosing **Off**, or putting the Mac to sleep also stops capture. **Clear**, a new session, closing the window, switching profiles or quitting discards the transcript. Sense control does not save the audio or transcript. Copied text remains on the system clipboard until replaced.

If **Waiting for captions** persists, check that captions are visible in the selected Chrome call and that Sense control has Accessibility access. The reader ignores chat and unrelated text. It can miss lines if Chrome hides the speaker or Meet changes the caption layout. Changing the selected Chrome document or window ends the Meet session.

### GPT reply preview

Reply previews use your signed-in [Codex CLI](https://developers.openai.com/codex/cli/) account. No separate API key is needed.

1. Select the sentence or range you want to respond to. Review the highlighted passage and **Previous lines** under **Excerpt**.
2. Choose **Wording** and a GPT model. **GPT · Default** uses the CLI default without personal project configuration. [Other model choices](https://developers.openai.com/codex/models/) depend on your account.
3. Click **Generate** for a short reply in the language of the selected text. **Copy** next to the reply copies the draft. Changing the selected text, wording, previous lines or model clears the old result. Click **Generate** again when ready.

**Generate** and **Regenerate** send the selected words, preceding context and wording instructions to OpenAI via [Codex CLI](https://learn.chatgpt.com/docs/non-interactive-mode). This uses your account’s limits. Sense control omits speaker labels, timestamps and meeting metadata. Names and personal information spoken in the excerpt are still part of its text. Obtain consent and review the excerpt before sending. The CLI runs a fresh, ephemeral read-only session with the prompt on standard input. Cancel stops the local request but cannot retract text already submitted.

**Voice** settings remain a separate preview. They do not change the draft. Nothing is posted, spoken or played back into the meeting.

![Rebuttal with sample speaker turns and two lines of context](Assets/Rebuttal.png)

## When ChatGPT changes its shortcuts

**Start with Mapping → Rescan ChatGPT.** Sense control checks the local keyboard overrides at `$CODEX_HOME/keybindings.json`, defaulting to `~/.codex/keybindings.json`, on launch, on rescan and before primary-app dictation. The current profile recognizes overrides for dictation, submit and new chat. It uses the first supported shortcut for each known command. This is a best-effort lookup of a [desktop app settings format](https://github.com/openai/codex/issues/27835) that may change. A missing override file means the profile defaults are used. Rescan cannot infer a new built-in shortcut from a future ChatGPT release.

- **Change the voice button** in Overview. Selecting another button swaps its action with the previous voice button.
- **Find any binding** in Mapping by typing a button name, action or shortcut, such as `R2`, `voice`, `Send` or `Cmd+Shift+D`. Pick an action from the menu. Click the shortcut on the right to record a replacement or choose its modifiers and key. The editor only listens for keys within Sense control while recording a shortcut.
- **Match the dictation command** to ChatGPT’s **Toggle composer inline dictation** shortcut. A live voice conversation, meeting recording and a combined transcription-and-send command have different behavior. Keep the send shortcut separate.
- **Resolve conflicts** using the priority order of manual override, detected shortcut, then profile default. **Use automatic** removes one manual override. **Restore defaults** clears local button and shortcut overrides while keeping the selected profile. These settings do not modify ChatGPT.

## Edit a ChatGPT profile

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
| Draft button fallback | `composerFields.sendLabels` lists the exact Send and Queue button names. An empty or missing list disables this fallback. |
| Optional hold delay | `queuedMessage.holdSendMilliseconds` from 250 to 2000, or 0 to disable |
| Steer activation | `queuedMessage.activation` accepts `click` (default) or `press` |
| Queued message controls | `queuedMessage.steerLabels` for the action and `queuedMessage.rowLabels` for neighboring queue buttons. `queuedMessage.steerHelp` matches queue-specific hints |

The **toggle** mode taps the mapped shortcut on press and release. **hold** sends key-down on press and key-up on release. **buttons** looks for labeled dictation controls through Accessibility. ChatGPT Classic defaults to buttons because its shortcuts can differ. A custom dictation shortcut can override buttons mode. If a version exposes neither recognizable controls nor an applicable shortcut, update the profile or choose a working shortcut.

## Privacy and operation

ChatGPT records and processes dictation under its own settings. [OpenAI’s dictation FAQ](https://help.openai.com/en/articles/12168547-voice-dictation-faq) explains transcription and audio retention. Viewing the input name and using R2 in the ChatGPT profile require no microphone permission for Sense control. **Test mic** measures input levels for five seconds without saving, playing back, transcribing or transmitting audio. **Rebuttal → Mac input** uses the microphone for on-device transcription only after you click Start. **Meet captions** reads the text provided by Meet. See [Rebuttal](#rebuttal) for how text is handled. Explicit Copy and Paste mappings send the corresponding keyboard shortcuts.

Only one controller is active at a time. A disconnect, a switch to **Off** or a change of app interrupts a pending hold. The app checks the foreground target for editing and sending, ignores send presses during a hold, and looks for ongoing transcription before sending. It cannot confirm that ChatGPT accepted a key event. Check the native recording indicator and the draft, especially after an update. Avoid manually toggling dictation during a hold. If the microphone remains active, stop it in ChatGPT and verify the shortcut and mode.
