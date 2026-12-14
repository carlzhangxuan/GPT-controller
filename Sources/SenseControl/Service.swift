import AppKit
import Carbon.HIToolbox
import Combine
import ControllerCore
import SwiftUI

final class Service: ObservableObject {
    @Published var prefs: Preferences {
        didSet {
            guard prefs != oldValue else { return }
            savePreferences(prefs)
            if prefs.globalShortcuts != oldValue.globalShortcuts { reserveShortcuts() }
            if prefs.application != oldValue.application || prefs.activeDesktopBindings != oldValue.activeDesktopBindings
                || prefs.generalBindings != oldValue.generalBindings || prefs.generalHotkeys != oldValue.generalHotkeys {
                unavailableTriggers = []
                desktopBindingsChanged = true
            }
            resetInput(keepHeld: true)
            if prefs.application != oldValue.application {
                if tab == 3 { tab = 0 }  // Rebuttal is only available in Meet.
                cancelSoundTests()
                resetMeetLink()
                rebuttal.clear()
                editing = nil
                generalEditor = nil
                testingGeneral = false
                status = ""
                loadShortcuts()
            }
            if !prefs.enabled {
                cancelSoundTests()
                if tab != 2 { tab = 0 }
                status = ""
                rebuttal.stop()
                resetMeetLink()
            }
            if sessionActive && prefs.controlSelection != oldValue.controlSelection {
                speakers.activate(prefs.controlSelection)
            }
            configureDesktop()
            refreshKeyboardLight()
            updateLight()
            updateIcon()
        }
    }
    @Published var access = AXIsProcessTrusted()
    @Published var keymap = ChatKeymap()
    @Published var controller: String?
    @Published var keys: Set<PadKey> = []
    @Published var lastKey: PadKey?
    @Published var status = "" {
        didSet { tabNoticeExpires = nil }
    }
    private var tabNoticeExpires: TimeInterval?
    @Published var phase: VoicePhase = .idle { didSet { updateLight(); updateIcon() } }
    @Published var tab = 0 {
        didSet { if tab != 3 { rebuttal.stop() } }
    }
    let rebuttal = RebuttalSession()
    @Published private(set) var meetLink = MeetLink()
    @Published private(set) var musicFrontmost = false
    private var probing: Task<Void, Never>?
    private weak var panel: NSWindow?
    private var panelEvents = Set<AnyCancellable>()
    let display: ControllerDisplay
    let lightBar = ControllerLight()
    let keyboardLight = KeyboardLight()
    private var sessionActive = false
    private var refreshTimer: Timer?
    private var lightMicrophone: Bool?
    @Published var editing: PadAction?
    @Published var generalEditor: ChatInput? {
        didSet {
            if generalEditor != nil { generalExecution.cancel() }
            configureDesktop()
        }
    }
    @Published var generalTest: GeneralTestEvent?
    @Published var testingGeneral = false {
        didSet {
            guard oldValue != testingGeneral else { return }
            resetInput(keepHeld: true)
            generalTest = nil
            configureDesktop()
        }
    }
    private let generalExecution = GeneralExecution()
    let inputs = InputDevices()
    private let triggers = DesktopTriggers()
    private let masterButtons = MasterButtons()
    private var boltActive = Set<Int>()
    private var desktopTarget: DesktopTarget?
    private var desktopBindingsChanged = false
    private var desktopHeld = [DesktopTrigger: PadAction]()
    private let desktopFocus = DesktopFocusObserver()
    private var desktopPlan = DesktopPlan()
    private var desktopGeneration = 0
    @Published private(set) var unavailableTriggers = Set<DesktopTrigger>()
    let monitor: SoundMonitor
    let microphone: MicrophoneCheck
    let outputCheck: OutputCheck
    let speakers: SpeakerRouter
    private let voiceInput: VoiceInputSession
    var phaseTitle: String {
        if prefs.application == .voiceInput && phase != .idle { return status }
        return phase.rawValue
    }
    private let savePreferences: (Preferences) -> Void
    init(
        monitor: SoundMonitor = SoundMonitor(), microphone: MicrophoneCheck = MicrophoneCheck(), outputCheck: OutputCheck = OutputCheck(),
        speakers: SpeakerRouter = SpeakerRouter(), preferences: Preferences = .load(),
        save: @escaping (Preferences) -> Void = { $0.save() },
        display: ControllerDisplay = ControllerDisplay(), voiceInput: VoiceInputSession = VoiceInputSession()
    ) {
        self.prefs = preferences
        self.savePreferences = save
        self.monitor = monitor
        self.microphone = microphone
        self.outputCheck = outputCheck
        self.speakers = speakers
        self.display = display
        self.voiceInput = voiceInput
        voiceInput.notify = { [weak self] phase, message in
            guard let self else { return }
            self.status = message
            self.phase = phase
            guard let app = NSApp else { return }
            if message.isEmpty || app.isActive {
                self.hud.hide()
            } else {
                self.hud.show(message, live: phase != .idle)
            }
        }
    }
    var updateIcon: () -> Void = {}
    var showOverview: () -> Void = {}
    var updateWheel: (ProfileWheelInput) -> Void = { _ in }
    private var wheel = ProfileWheelInput()
    var canSelectProfile: Bool {
        editing == nil && generalEditor == nil && !testingGeneral && NSApp?.modalWindow == nil && panel?.attachedSheet == nil
    }
    private let hub = ControllerHub()
    private let pointer = Pointer()
    private var gate = VoiceGate()
    private var pressed = PressTracker<PadAction>()
    private var composer: Composer?
    private weak var finishingComposer: Composer?
    private typealias SendRequest = ChatSend<AXUIElement>
    private var pendingSend: SendRequest?
    private var sendPress = TimedPress<Composer>()
    private var joinHold = TimedPressBySource<ChatInput, ChromeMeet>()
    private lazy var meetMic = MeetMediaControl(.mic, report: meetFeedback)
    private lazy var meetCamera = MeetMediaControl(.camera, report: meetFeedback)
    private lazy var meetFeedback: (String, Bool) -> Void = { [weak self] message, warning in
        guard let self, self.prefs.application == .googleMeet || warning
        else { return }
        if self.monitorMeetLight {
            self.invalidateMicReading()
            self.refreshMeet()
        }
        self.report(message)
    }

    private func releaseMeetDevices() {
        meetMic.release()
        meetCamera.release()
    }
    private var pendingJoin: ChatInput?
    private var actionID = 0
    private var targetPID: pid_t?
    private var steerBlockedUntil = 0.0
    private var draft: Composer?
    private var draftReturnUntil = 0.0

    private func cancelAction() {
        if pendingJoin != nil { status = "Join canceled." }
        joinHold.cancel()
        pendingJoin = nil
        pendingSend = nil
        actionID &+= 1
        targetPID = nil
        sendPress.cancel()
    }
    private var recordingSince: Double = 0
    private var observers: [NSObjectProtocol] = []
    private var summon: DispatchWorkItem?
    private var pointerKey: PadKey?
    private var models: ModelControls?
    private lazy var hud = Feedback()
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    private func reserveShortcuts() {
        let shortcuts = prefs.globalShortcuts
        hub.reserveButtons(sessionActive ? Set([shortcuts.wheel, shortcuts.openPanel].compactMap { $0 }) : [])
    }

    func start() {
        sessionActive = true
        lightBar.modeChanged = { [weak self] in self?.updateLight() }
        inputs.changed = { [weak self] in
            self?.configureDesktop()
            self?.refreshKeyboardLight()
        }
        speakers.observe()
        speakers.activate(prefs.controlSelection)
        microphone.observe()
        loadShortcuts()
        refresh()
        refreshInputs(force: true)
        pointer.validate = { [weak self] pid in self?.activePID == pid && AXIsProcessTrusted() }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(
            center.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) {
                [weak self] note in
                guard let self else { return }
                self.pointer.stop()
                self.pointerKey = nil
                self.endModels()
                let next = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self.generalExecution.focusChanged()
                if self.voiceInput.phase != .idle { self.voiceInput.focusLost() }
                self.configureDesktop()
                let panelActive = next?.processIdentifier == ProcessInfo.processInfo.processIdentifier
                    && self.panelVisible && self.prefs.application == .googleMeet
                if next?.bundleIdentifier != ChromeMeet.bundle && !panelActive { self.releaseMeetDevices() }
                if self.prefs.application == .googleMeet {
                    self.lightMicrophone = nil
                    self.updateLight()
                }
                if next?.processIdentifier != self.targetPID && !(panelActive && self.pendingJoin != nil) {
                    self.cancelAction()
                }
                if panelActive || next?.bundleIdentifier == ChromeMeet.bundle { self.refreshMeet() }
                if let composer = self.composer, let next, next.processIdentifier != composer.pid,
                    !composer.app.isActive
                {
                    self.interrupt()
                }
            })
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(
                center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                    self?.monitor.stop()
                    self?.sessionActive = false
                    self?.reserveShortcuts()
                    self?.keyboardLight.stop()
                    self?.configureDesktop()
                    self?.updateLight()
                    self?.suspendPanel()
                    self?.resetInput()
                })
        }
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observers.append(center.addObserver(forName: event, object: nil, queue: .main) { [weak self] _ in
                self?.sessionActive = true
                self?.reserveShortcuts()
                self?.refreshInputs(force: true)
                self?.updateLight()
                self?.refreshMeet()
            })
        }
        hub.onDevicesChanged = { [weak self] in
            guard let self, self.controller != nil else { return }
            self.display.refreshInfo()
        }
        hub.onConnection = { [weak self] name in
            guard let self else { return }
            self.resetInput()
            self.controller = name
            self.reserveShortcuts()
            self.lightMicrophone = nil
            self.updateLight()
            self.display.connect(name)
            self.refreshBattery()
            self.status = name == nil ? "Controller disconnected. Waiting to reconnect." : ""
            self.updateIcon()
        }
        hub.onButton = { [weak self] key, value in
            guard let self, self.sessionActive else { return }
            self.button(key, value)
        }
        hub.onStick = { [weak self] isLeft, stick in
            guard let self, self.sessionActive else { return }
            self.stick(isLeft, stick)
        }
        hub.start()
        // The panel may be closed or showing Settings while a desktop
        // binding still needs device discovery and a verified Meet target.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.sessionActive else { return }
            if NSApp.isActive || self.prefs.hasDesktopInputs { self.refresh() }
            self.refreshInputs()
            self.refreshMeet()
            if self.panelVisible {
                if self.tab == 0 && self.controller != nil { self.refreshBattery() }
                if NSApp.isActive && self.phase == .idle { self.microphone.refresh() }
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }
    func refreshBattery() {
        display.updateBattery(hub.battery)
    }
    func refresh() {
        let live = AXIsProcessTrusted()
        if access != live {
            access = live
            configureDesktop()
            updateLight()
            status = ""
        }
    }
    private func refreshKeyboardLight() {
        // No HID traffic from a Service used purely for rendering or tests.
        guard sessionActive else { return }
        keyboardLight.update(enabled: prefs.enabled, devices: inputs.current)
    }

    func refreshInputs(force: Bool = false) {
        guard sessionActive else { return }
        let checkPanel = force || (panelVisible && NSApp.isActive && tab <= 2)
        if checkPanel { speakers.refresh() }
        if checkPanel || desktopEnabled ||
            (prefs.enabled && keyboardLight.effect != .device) {
            inputs.refresh(force: force)
        }
        configureDesktop()
        refreshKeyboardLight()
    }

    private var desktopEnabled: Bool {
        sessionActive && access && prefs.enabled && editing == nil && generalEditor == nil
            && prefs.hasDesktopInputs
    }

    private var currentDesktopTarget: DesktopTarget? {
        guard desktopEnabled, let app = NSWorkspace.shared.frontmostApplication, app.isActive else { return nil }
        if testingGeneral {
            guard prefs.application == .voiceInput, app.processIdentifier == getpid(), !IsSecureEventInputEnabled()
            else { return nil }
            return DesktopTarget(profile: .voiceInput, pid: getpid(), room: nil)
        }
        let editable: Bool
        switch prefs.application {
        case .voiceInput:
            guard GeneralDestination.accepts(app) else { return nil }
            editable = VoiceDestination.focused()?.isCurrent() == true
        case .appleMusic:
            guard AppleMusic.acceptsPlayback(in: app) else { return nil }
            editable = false
        default: editable = false
        }
        return DesktopTarget.resolve(prefs: prefs, pid: app.processIdentifier, bundle: app.bundleIdentifier,
            ownPID: getpid(), link: meetLink, secure: IsSecureEventInputEnabled(), editable: editable)
    }

    private func configureDesktop() {
        let music = sessionActive && prefs.enabled && prefs.application == .appleMusic && AppleMusic.foreground != nil
        if musicFrontmost != music {
            musicFrontmost = music
            if music { status = "" }
        }
        let watch = desktopEnabled && (prefs.application == .voiceInput || music)
        desktopFocus.follow(watch ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil) { [weak self] in
            self?.configureDesktop()
        }
        let target = currentDesktopTarget
        let next = target == nil ? DesktopPlan() : DesktopPlan(prefs: prefs, keymap: keymap,
            keyboardPresent: !inputs.current.keyboards.isEmpty, mousePresent: !inputs.current.mice.isEmpty,
            mice: inputs.current.mice, generalOnly: target?.generalOnly == true)
        guard desktopBindingsChanged || desktopTarget != target || desktopPlan != next else { return }
        desktopBindingsChanged = false
        desktopGeneration &+= 1
        triggers.stop()
        desktopHeld.removeAll()
        desktopTarget = target
        desktopPlan = next
        boltActive.removeAll()
        if next.direct.isEmpty { masterButtons.stop() }
        // Registration changes can swallow the old up event. End only the
        // gestures owned by those inputs, leaving controller holds intact.
        if case .desktop = gate.owner, phase == .opening || phase == .listening { interrupt() }
        voiceInput.cancelDesktopHold()
        if case .desktop = pendingJoin { cancelAction() }
        meetMic.releaseDesktopHold()
        meetCamera.releaseDesktopHold()
        guard let target else { return }
        let token = desktopGeneration
        let receive: (DesktopTrigger, Bool) -> Void = { [weak self] input, down in
            guard let self, self.desktopGeneration == token else { return }
            guard self.currentDesktopTarget == target else {
                self.configureDesktop()
                return
            }
            if self.testingGeneral {
                if down { self.previewGeneral(.desktop(input)) }
                return
            }
            if down {
                let action = self.prefs.desktopAction(input)
                guard action != .none, self.desktopHeld[input] == nil else { return }
                self.desktopHeld[input] = action
                self.route(.desktop(input), action: action, down: true)
            } else if let action = self.desktopHeld.removeValue(forKey: input) {
                self.route(.desktop(input), action: action, down: false)
            }
        }
        let failures = triggers.configure(keys: next.keys, mouse: next.mouse, modifiers: next.modifiers) { [weak self] input, down in
            if case .mouse(let number) = input, self?.boltActive.contains(number) == true { return }
            receive(input, down)
        }
        unavailableTriggers = failures.union(next.conflicts)
        if !next.direct.isEmpty {
            masterButtons.configure(mouse: next.master, buttons: next.direct,
                receive: { [weak self] button, down in
                    if self?.boltActive.contains(button) == true { receive(.mouse(button), down) }
                },
                unavailable: { [weak self] missing in
                    guard let self, self.desktopGeneration == token else { return }
                    let failed = missing.subtracting(next.mouse)
                    let previous = self.boltActive
                    self.boltActive = next.direct.subtracting(missing)
                    self.unavailableTriggers.formUnion(failed.map(DesktopTrigger.mouse))
                    self.unavailableTriggers.subtract(self.boltActive.map(DesktopTrigger.mouse))
                    // An event source may change while a key is down. Cancel
                    // the old gesture; never turn a lost up into Send or Join.
                    for number in previous.symmetricDifference(self.boltActive) {
                        let trigger = DesktopTrigger.mouse(number)
                        guard self.desktopHeld.removeValue(forKey: trigger) != nil else { continue }
                        let source = ChatInput.desktop(trigger)
                        if self.gate.owner == source { self.interrupt() }
                        self.voiceInput.cancelHold(source: source)
                        self.meetMic.release(source: source)
                        self.meetCamera.release(source: source)
                        if self.pendingJoin == source { self.cancelAction() }
                    }
                    if !failed.isEmpty { self.status = "MX Master 4 button unavailable. Check Mapping." }
                })
        }
        if !unavailableTriggers.isEmpty { status = "Some inputs are unavailable. Check Mapping." }
    }

    private func loadShortcuts() {
        keymap = prefs.application == .chatGPT ? ChatKeymap.load(profile: prefs.profile) : ChatKeymap()
    }
    func rescan() {
        guard prefs.application == .chatGPT else { return }
        loadShortcuts()
        if keymap.readError {
            status = "Could not read ChatGPT shortcuts. Check Mapping."
        } else if prefs.shortcutOverrides?[PadAction.talk.rawValue] != nil {
            status = "Rescanned. Your custom shortcut is still active."
        } else if keymap.unavailable.contains(.talk) {
            status = "Dictation shortcut unavailable. Using the Dictate button."
        } else if keymap.overrides[.talk] != nil {
            status = "Found the ChatGPT dictation shortcut."
        } else {
            status = "No voice override found. Using ChatGPT defaults."
        }
    }
    // A controller event must never display an authorization prompt or open System Settings.
    private func hasControlAccess() -> Bool {
        refresh()
        if !access { status = "Enable Accessibility in Global Settings." }
        return access
    }
    func openAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(opts as CFDictionary)
        Self.settings("com.apple.preference.security?Privacy_Accessibility")
    }
    static func settings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }
    private var activePID: pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication, prefs.permits(app.bundleIdentifier) else {
            return nil
        }
        return app.processIdentifier
    }
    private func resetInput(keepHeld: Bool = false) {
        generalExecution.cancel()
        voiceInput.cancel()
        releaseMeetDevices()
        endModels()
        interrupt()
        cancelAction()
        draft = nil
        // A trigger held across a profile change must return to rest before it
        // can produce its next down edge. Never replay it in a different app.
        if !keepHeld { pressed = PressTracker<PadAction>() }
        keys = Set(pressed.held.keys)
        let wasVisible = wheel.visible
        wheel.reset(held: keys)
        if wasVisible { updateWheel(wheel) }
        lastKey = nil
        pointerKey = nil
        pointer.stop()
        pointer.left = Stick()
        pointer.right = Stick()
        if !keepHeld { display.resetInput() }
        summon?.cancel()
    }
    private func cancelSoundTests() {
        microphone.cancel()
        outputCheck.cancel()
    }

    func suspendPanel() {
        cancelSoundTests()
        rebuttal.stop()
        if prefs.application == .googleMeet {
            releaseMeetDevices()
            cancelAction()
            // A hidden panel must not silently authorize a different room.
            resetMeetLink(keepBound: prefs.enabled && prefs.activeDesktopBindings?.isEmpty == false)
        }
    }
    func stop() {
        monitor.stop()
        refreshTimer?.invalidate()
        refreshTimer = nil
        keyboardLight.stop()
        sessionActive = false
        reserveShortcuts()
        configureDesktop()
        updateLight()
        suspendPanel()
        speakers.activate(.off)
        resetInput()
        for item in observers { NSWorkspace.shared.notificationCenter.removeObserver(item) }
    }
    func stick(_ isLeft: Bool, _ stick: Stick) {
        display.stick(isLeft, stick)
        let effect = wheel.stick(isLeft: isLeft, stick)
        if effect != .passThrough {
            if effect == .redraw { updateWheel(wheel) }
            return
        }
        if isLeft {
            pointer.left = stick
            if prefs.enabled, editing == nil, phase == .idle, prefs.application == .chatGPT {
                models?.moveStick(stick)
            }
        } else {
            pointer.right = stick
        }
    }

    func button(_ key: PadKey, _ value: Float) {
        display.trigger(key, value)
        guard let (action, down) = pressed.change(key, value: value,
            binding: wheel.trigger == nil && prefs.enabled ? prefs.activeAction(for: key) : .none)
        else { return }
        keys = Set(pressed.held.keys)
        if down { lastKey = key }

        if testingGeneral || generalEditor != nil {
            if testingGeneral && down { previewGeneral(.pad(key)) }
            return
        }
        // These two shortcuts belong to the resident app and also work in Off.
        switch wheel.button(key, down: down, shortcuts: prefs.globalShortcuts, canSwitch: canSelectProfile) {
        case .passThrough:
            if prefs.enabled { route(.pad(key), action: action, down: down) }
        case .consumed: break
        case .arm(let id):
            generalExecution.focusChanged()
            pointer.stop()
            pointerKey = nil
            pointer.left = Stick()
            pointer.right = Stick()
            endModels()
            summon?.cancel()
            cancelAction()
            DispatchQueue.main.asyncAfter(deadline: .now() + ProfileWheelInput.holdDuration) { [weak self] in
                guard let self, self.canSelectProfile, self.wheel.reveal(id) else { return }
                self.updateWheel(self.wheel)
            }
        case .redraw:
            updateWheel(wheel)
        case .dismiss(let selection):
            updateWheel(wheel)
            if let selection, selection != prefs.controlSelection {
                prefs.controlSelection = selection
            }
        case .openOverview:
            updateWheel(wheel)
            if canSelectProfile { tab = 0 }
            showOverview()
        }
    }

    private func route(_ key: ChatInput, action: PadAction, down: Bool) {
        if prefs.application == .appleMusic {
            guard down, sessionActive, prefs.enabled, editing == nil, action.isMusic else { return }
            if action == .musicOpen {
                if key.padKey != nil { openSelectedApp() }
                return
            }
            guard let app = AppleMusic.foreground else {
                status = "Bring Apple Music to the front to use playback controls."
                return
            }
            guard hasControlAccess() else { return }
            guard AppleMusic.acceptsPlayback(in: app) else {
                status = "Leave the text field or dialog in Music to use playback controls."
                return
            }
            status = AppleMusic.send(action, to: app.processIdentifier) ? action.name : "Music focus changed."
            return
        }
        if prefs.application == .voiceInput {
            if !down {
                if action == .talk { voiceInput.release(source: key) }
                return
            }
            guard prefs.enabled, editing == nil, !testingGeneral, generalEditor == nil,
                action != .none, hasControlAccess() else { return }
            if action == .generalAction {
                guard sessionActive, phase == .idle, let mapped = prefs.generalAction(for: key) else { return }
                guard let destination = GeneralDestination.focused() else {
                    status = "Switch to another app or use Test mappings."
                    return
                }
                status = mapped.title
                generalExecution.perform(mapped, in: destination) { [weak self] message in self?.report(message) }
                return
            }
            guard !generalExecution.running else { status = "Finish the current action first."; return }
            if action == .talk { cancelSoundTests() }
            voiceInput.press(source: key, action: action, language: prefs.voiceLanguage)
            return
        }
        if prefs.application == .googleMeet {
            if down {
                meetButton(key, action)
            } else if action == .meetHoldMic {
                if meetMic.active { invalidateMicReading() }
                meetMic.release(source: key)
            } else if action == .meetHoldCamera {
                meetCamera.release(source: key)
            } else if pendingJoin == key {
                resolveJoin(key, joinHold.release(key, now: now))
            }
            return
        }
        chatAction(key, action: action, down: down)
    }

    private func chatAction(_ input: ChatInput, action: PadAction, down: Bool) {
        guard !action.isMeet, !action.isMusic else { return }
        let key = input.padKey
        if !down {
            if action == .modelLayer && models?.ownsSelection != true { endModels() }
            if action == .send, let key { resolveSend(sendPress.release(key, now: now)) }
            if action == .talk { release(input) }
            if action == .open { summon?.cancel() }
            if let key, key == pointerKey {
                pointerKey = nil
                pointer.stop()
            }
            return
        }
        guard prefs.enabled, editing == nil else { return }
        if key == nil, models?.ownsSelection == true || pressed.held.values.contains(.modelLayer) { return }
        if let key, phase == .idle, handleModelInput(key, action: action) { return }
        guard action != .none else { return }
        if action == .steer && now < steerBlockedUntil { return }
        cancelAction()
        if action == .cancel && phase != .idle {
            interrupt()
            return
        }
        guard phase == .idle else {
            if action == .send, let target = finishingComposer, activePID == target.pid,
                hasControlAccess(), target.hasOriginalWindow,
                let request = SendRequest(afterRelease: now, phase: phase, editor: target.verifiedEditor,
                    question: target.answeringQuestion, hold: key == nil ? 0 : prefs.holdSendMilliseconds) {
                pendingSend = request
                targetPID = target.pid
                status = "Waiting for the same ChatGPT draft…"
                return
            }
            if action == .steer || action == .send { report("Wait for dictation to finish.") }
            return
        }
        if action == .open, let key {
            summon?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.keys.contains(key), self.prefs.enabled, self.phase == .idle else {
                    return
                }
                self.openSelectedApp()
            }
            summon = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
            return
        }
        if action == .talk {
            begin(input)
            return
        }
        if action == .steer {
            guard hasControlAccess() else { return }
            requestSteer(key?.name ?? "Steer")
            return
        }
        if action == .send, activePID == nil, prefs.canSummon, now < draftReturnUntil, let draft,
            !draft.app.isTerminated
        {
            guard hasControlAccess() else { return }
            bringForward(draft.app, token: actionID) { [weak self] in
                guard draft.hasOriginalWindow else {
                    self?.report("ChatGPT window changed. Send canceled.")
                    return
                }
                self?.submit(draft)
            }
            return
        }
        guard let pid = activePID else {
            if action == .send { report("Open a ChatGPT conversation to send.") }
            return
        }
        guard hasControlAccess() else { return }
        if action == .modelLayer {
            if models == nil { models = modelWindow() }
            if keys.count == 1 {
                if let models {
                    models.pressModifier(stick: pointer.left)
                } else {
                    status = "Focus the main ChatGPT window for model controls."
                }
            }
            return
        }
        if action == .pointer {
            pointerKey = key
            pointer.start(pid: pid, prefs: prefs)
            return
        }
        if action == .click {
            pointer.click()
            return
        }
        if action == .send {
            guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid else {
                return
            }
            let modern = front.bundleIdentifier == prefs.profile.primaryBundle
            let target = Composer(front, prefs: prefs, map: modern ? keymap : ChatKeymap())
            targetPID = pid
            if let key, modern, prefs.holdSendMilliseconds > 0 {
                let duration = Double(prefs.holdSendMilliseconds) / 1000
                let token = sendPress.begin(key, now: now, duration: duration, context: target)
                DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
                    guard let self else { return }
                    self.resolveSend(self.sendPress.timeout(token))
                }
            } else {
                submit(target)
            }
            return
        }
        keyboard(action, pid: pid)
    }

    private func modelWindow() -> ModelControls? {
        guard let target = ChatPickerWindow(prefs: prefs, map: keymap), target.valid else { return nil }
        return ModelControls(window: target, status: { [weak self] message in self?.status = message })
    }

    private func endModels(dismiss: Bool = false) {
        models?.cancel(dismiss: dismiss)
        models = nil
    }

    // The modifier belongs to the original window. Acquiring focus after the
    // initial down edge must never arm a held trigger in another conversation.
    private func handleModelInput(_ key: PadKey, action: PadAction) -> Bool {
        let held = pressed.held.values.contains(.modelLayer)
        let selecting = models?.ownsSelection == true
        if action == .modelLayer {
            pointer.stop()
            pointerKey = nil
            if models?.valid != true { endModels() }
            if activePID == nil { status = "Focus ChatGPT before pressing the model button." }
            return false
        }
        if held && (action == .pointer || action == .click) { return true }
        if let direction = ModelDirection(key), held || (selecting && action.isArrow) {
            cancelAction()
            pointer.stop()
            pointerKey = nil
            guard let models, models.valid else {
                endModels()
                status = "Focus ChatGPT before holding the model button."
                return true
            }
            models.navigate(direction)
            return true
        }
        if (held || selecting) && (action == .send || action == .cancel) {
            cancelAction()
            if action == .cancel {
                endModels(dismiss: true)
                status = "Selection closed."
            } else if selecting {
                models?.confirm()
            } else {
                status = "Release the model button before sending."
            }
            return true
        }
        if action.isPicker {
            cancelAction()
            guard activePID != nil, hasControlAccess() else { return true }
            if models?.valid != true { models = modelWindow() }
            models?.select(action)
            return true
        }
        if action != .none && selecting { endModels(dismiss: true) }
        return false
    }

    private func resolveSend(_ result: TimedPress<Composer>.Result?) {
        guard let result, phase == .idle, editing == nil, activePID == result.context.pid,
            hasControlAccess(), result.context.hasOriginalWindow
        else { return }
        switch result.gesture {
        case .tap: submit(result.context)
        case .hold: steer(result.context)
        }
    }

    private func bringForward(
        _ app: NSRunningApplication, token: Int, attempt: Int = 0, then action: @escaping () -> Void
    ) {
        guard actionID == token, phase == .idle, editing == nil, prefs.permits(app.bundleIdentifier),
            !app.isTerminated
        else { return }
        targetPID = app.processIdentifier
        if activePID == targetPID && app.isActive && Composer.hasWindow(app) {
            action()
            return
        }
        guard attempt < 15 else {
            report("ChatGPT has no active chat window.")
            return
        }
        if attempt == 0 {
            if let url = app.bundleURL {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: config)
            } else {
                app.activate(options: [])
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.bringForward(app, token: token, attempt: attempt + 1, then: action)
        }
    }

    private func requestSteer(_ label: String) {
        guard now >= steerBlockedUntil else { return }
        let bundle = prefs.profile.primaryBundle
        guard prefs.permits(bundle),
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
            app.isActive || prefs.canSummon || NSApp.isActive
        else {
            report("Open ChatGPT to Steer a queued message.")
            return
        }
        status = label + " received. Looking for Steer…"
        bringForward(app, token: actionID) { [weak self] in
            guard let self else { return }
            self.steer(Composer(app, prefs: self.prefs, map: self.keymap))
        }
    }

    private func steer(_ target: Composer, attempt: Int = 0) {
        guard now >= steerBlockedUntil else { return }
        guard phase == .idle, editing == nil, target.hasOriginalWindow, activePID == target.pid,
            hasControlAccess(), FocusTarget.acceptsInput(pid: target.pid, strict: false)
        else {
            report("Steer canceled. Check the active ChatGPT window.")
            return
        }
        let token = actionID
        switch target.prepareSteer(prefs.steerActivation) {
        case .unavailable where attempt < 3, .missingControls where attempt < 3, .disabled where attempt < 3:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
                guard let self, self.actionID == token else { return }
                self.steer(target, attempt: attempt + 1)
            }
        case .ready(let action):
            // Let Electron reveal hover controls. Revalidate the exact button before clicking.
            steerBlockedUntil = now + 0.4
            DispatchQueue.main.asyncAfter(deadline: .now() + (action.point == nil ? 0 : 0.09)) {
                [weak self] in
                defer {
                    if let point = action.point {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { point.restore() }
                    }
                }
                guard let self, self.actionID == token, self.phase == .idle, self.editing == nil,
                    self.activePID == target.pid, self.hasControlAccess()
                else { return }
                guard target.activateSteer(action) else {
                    self.report("Steer was covered or moved. Nothing clicked.")
                    return
                }
                self.steerBlockedUntil = self.now + 1.5
                self.status = "Steer requested. Checking the queue…"
                self.verifySteer(target, action.observation, token: token, attempt: 0)
            }
        case .unavailable: report("Steer not found. Check the ChatGPT queue.")
        case .missingControls: report("ChatGPT controls unavailable. Reopen the chat and try Steer again.")
        case .disabled: report("ChatGPT has disabled Steer for this message.")
        case .busy: report("Wait for ChatGPT to finish dictation.")
        case .changed: report("ChatGPT window changed. Steer canceled.")
        case .obscured: report("Steer is not visible or the pointer is busy.")
        }
    }

    private func verifySteer(
        _ target: Composer, _ observation: Composer.Observation, token: Int, attempt: Int
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.24 : 0.33)) { [weak self] in
            guard let self, self.actionID == token, self.phase == .idle, self.activePID == target.pid else {
                return
            }
            guard target.hasOriginalWindow else {
                self.status = "Window changed. Steer could not be verified."
                return
            }
            let next = target.observeSteer(observation, last: attempt >= 3)
            guard self.actionID == token, target.hasOriginalWindow else { return }
            switch next.state {
            case .pending: self.verifySteer(target, next, token: token, attempt: attempt + 1)
            case .changed: self.status = "Queued item disappeared. Check ChatGPT."
            case .unchanged: self.report("Steer did not clear the queued item.")
            case .inconclusive: self.report("Steer unconfirmed. Check the ChatGPT queue.")
            }
        }
    }

    private func retrySend(_ target: Composer, _ request: SendRequest, failure: String, missingCard: Bool = false) {
        guard let next = request.retry(at: now) else {
            // Never use this press for the main draft, but release a dismissed
            // Question so it cannot capture another minute of Send taps.
            if missingCard { draft = nil }
            report(failure)
            return
        }
        let token = actionID
        status = "Waiting for ChatGPT Send…"
        DispatchQueue.main.asyncAfter(deadline: .now() + request.retryDelay) { [weak self] in
            guard let self, self.actionID == token else { return }
            self.submit(target, request: next)
        }
    }

    private func submit(_ target: Composer, request: SendRequest? = nil) {
        var request = request ?? SendRequest(now: now)
        guard phase == .idle, editing == nil, activePID == target.pid, hasControlAccess(),
            target.hasOriginalWindow
        else { return }
        guard now < request.deadline else { return report("Send timed out. Review your draft and try again.") }
        targetPID = target.pid
        let delay = gate.remainingSettleTime(now: now)
        if delay > 0 {
            let token = actionID
            status = "Waiting for the draft to settle…"
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.actionID == token else { return }
                self.submit(target, request: request)
            }
            return
        }
        let sameDraft = draft?.pid == target.pid && now < draftReturnUntil && draft?.hasOriginalWindow == true
        let previousCard = sameDraft && draft?.answeringQuestion == true
        if previousCard { target.answerField = draft?.answerField }
        if sameDraft && !previousCard { target.verifiedEditor = draft?.verifiedEditor }
        let snapshot = target.controls(queue: false)
        guard !snapshot.blockedFocus else {
            report("Close the search field or dialog before sending.")
            return
        }
        let question = previousCard || target.answeringQuestion
        guard request.bind(snapshot, answeringQuestion: question) else {
            if question && snapshot.question == nil { draft = nil }
            report("Draft changed. Nothing sent.")
            return
        }
        if snapshot.question != nil || question {
            target.answeringQuestion = true
            submitQuestion(target, card: snapshot.question, request: request)
            return
        }
        let button = snapshot.draftSend
        if button?.enabled == false {
            return retrySend(target, request, failure: "ChatGPT Send is disabled. Check the draft.")
        }
        // Delayed gestures can only use the existing focus, never move it.
        let focused = request.deferred || target.focusEditor(using: snapshot)
        let needsFocus = !focused && prefs.checkFocus
            && (snapshot.otherFieldFocused || !FocusTarget.acceptsInput(pid: target.pid, strict: true))
        let fallback = needsFocus && keymap.canPressDraftSend(prefs) ? button : nil
        if needsFocus && fallback == nil {
            return retrySend(target, request, failure: snapshot.truncated
                ? "ChatGPT took too long to show the editor. Nothing sent."
                : "ChatGPT message field unavailable. Nothing sent.")
        }
        guard !target.inspect().busy else {
            return retrySend(target, request, failure: "Wait for ChatGPT to finish dictation.")
        }
        guard target.hasOriginalWindow, activePID == target.pid,
            FocusTarget.acceptsInput(pid: target.pid, strict: prefs.checkFocus && !focused && fallback == nil)
        else { return }
        if focused, let editor = snapshot.editor?.node {
            guard target.editorIsFocused(editor) else { return report("Draft changed. Nothing sent.") }
        }
        guard now < request.deadline else {
            report("Send timed out. Check the draft.")
            return
        }
        guard gate.allowSend(now: now) else {
            status = "Send paused briefly after dictation or a previous send."
            return
        }
        if let fallback {
            guard target.pressDraftSend(fallback) else {
                report("Send is covered or changed. Check the draft.")
                return
            }
            draft = nil
            status = "Send requested using the ChatGPT button."
        } else if keyboard(.send, pid: target.pid, composerFocused: focused) {
            draft = nil
            status = "Send shortcut sent to ChatGPT."
        }
    }

    // The card owns this press. Never fall through to Return in the main draft.
    private func submitQuestion(_ target: Composer, card: Composer.Controls.QuestionCard?, request: SendRequest) {
        let token = actionID
        guard let action = card?.action, action.enabled else {
            return retrySend(target, request, failure: "Question Send is unavailable. Nothing sent.",
                missingCard: card == nil)
        }
        guard !target.inspect().busy else {
            return retrySend(target, request, failure: "Question not ready. Nothing sent.")
        }
        guard FocusTarget.acceptsInput(pid: target.pid, strict: false),
            target.hasOriginalWindow, now < request.deadline
        else {
            report("Question not ready. Nothing sent.")
            return
        }
        guard gate.allowSend(now: now) else { return }
        guard let point = target.hoverButton(action.node) else {
            report("Question Send is covered or the pointer is busy.")
            return
        }
        status = "Question answer ready. Checking Send…"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in
            defer { DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { point.restore() } }
            guard let self, self.actionID == token, self.phase == .idle, self.editing == nil,
                self.activePID == target.pid, self.hasControlAccess()
            else { return }
            guard self.now < request.deadline, target.clickQuestionButton(action, point: point) else {
                self.report("Question button moved or changed. Nothing sent.")
                return
            }
            self.status = "Question button clicked. Checking the card…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                guard let self, self.actionID == token, self.activePID == target.pid, target.hasOriginalWindow
                else { return }
                let after = target.controls(queue: false)
                if after.question?.action?.node == action.node {
                    self.report("Question button still visible. Check the answer.")
                } else if after.question != nil || after.editor != nil {
                    self.draft = nil
                    self.status = "Question card changed. Check ChatGPT."
                } else {
                    self.status = "Question submission unconfirmed. Check ChatGPT."
                }
            }
        }
    }

    @discardableResult private func keyboard(_ action: PadAction, pid: pid_t, composerFocused: Bool = false)
        -> Bool
    {
        let strict =
            prefs.checkFocus && !action.isArrow && action != .newChat && action != .cancel && !composerFocused
        guard FocusTarget.acceptsInput(pid: pid, strict: strict) else {
            report("No editable ChatGPT field is available.")
            return false
        }
        let map =
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == prefs.profile.classicBundle
            ? ChatKeymap() : keymap
        guard let stroke = map.shortcut(action, prefs)?.stroke else {
            report("Set a shortcut in Mapping.")
            return false
        }
        return stroke.post(to: pid)
    }
    private var panelVisible: Bool {
        guard let panel else { return false }
        return panel.isVisible && !panel.isMiniaturized && !NSApp.isHidden
    }

    func observePanel(_ window: NSWindow) {
        panel = window
        let center = NotificationCenter.default
        center.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)
            .sink { [weak self, weak window] _ in
                self?.display.visible = window?.occlusionState.contains(.visible) == true
            }.store(in: &panelEvents)
        center.publisher(for: NSWindow.willCloseNotification, object: window)
            .sink { [weak self] _ in
                self?.suspendPanel()
                self?.rebuttal.clear()
            }.store(in: &panelEvents)
        center.publisher(for: NSWindow.willMiniaturizeNotification, object: window)
            .merge(with: center.publisher(for: NSApplication.didHideNotification))
            .sink { [weak self] _ in self?.suspendPanel() }.store(in: &panelEvents)
        center.publisher(for: NSWindow.didBecomeKeyNotification, object: window)
            .sink { [weak self] _ in
                self?.refreshMeet()
                self?.refreshInputs()
            }.store(in: &panelEvents)
    }

    private func resetMeetLink(keepBound: Bool = false) {
        probing?.cancel()
        probing = nil
        lightMicrophone = nil
        updateLight()
        if tabNoticeExpires != nil { status = "" }
        if meetLink != MeetLink() {
            if keepBound, meetLink.bound != nil {
                meetLink.lost("Select the linked Meet tab in Chrome.")
            } else {
                meetLink = MeetLink()
            }
            configureDesktop()
        }
    }

    private var monitorMeetDesktop: Bool {
        desktopEnabled && prefs.application == .googleMeet &&
            NSWorkspace.shared.frontmostApplication?.bundleIdentifier == ChromeMeet.bundle
    }

    private var panelChecksMeet: Bool {
        panelVisible && (tab == 0 || tab == 1 || tab == 3)
    }

    private var monitorMeetLight: Bool {
        sessionActive && prefs.enabled && prefs.application == .googleMeet &&
            lightBar.mode != .system && hub.lightBar != nil && access
    }

    private var meetInFront: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == ChromeMeet.bundle ||
            (NSApp?.isActive == true && panelVisible)
    }

    private func invalidateMicReading() {
        guard monitorMeetLight else { return }
        // A probe that started before a toggle can still return the old state.
        probing?.cancel()
        probing = nil
        lightMicrophone = nil
        updateLight()
    }

    private func updateLight() {
        guard sessionActive else {
            lightBar.stop()
            return
        }
        if !monitorMeetLight { lightMicrophone = nil }
        let signal = LightSignal.resolve(profile: prefs.application, phase: phase, microphoneOn: lightMicrophone)
        lightBar.update(output: hub.lightBar, connected: controller != nil, enabled: prefs.enabled,
            profile: prefs.application, signal: signal)
    }

    // An unverified tab must never inherit the last meeting's mic indication.
    // A light-only check cannot bind a new room or authorize caption capture.
    private func updateMeetLight(_ result: Result<MeetReadiness, Error>) {
        guard monitorMeetLight else { return }
        if meetInFront, case let .success(value) = result, value.identity.matches(meetLink.bound) {
            lightMicrophone = value.microphoneOn
        } else {
            lightMicrophone = nil
        }
        updateLight()
    }

    // The panel reads readiness, never speech, before the user requests Start.
    // Poll away from the main thread so a slow Chrome tree cannot block release.
    func refreshMeet() {
        let forPanel = panelChecksMeet
        guard sessionActive, prefs.application == .googleMeet, prefs.enabled, probing == nil,
            forPanel || monitorMeetDesktop || (monitorMeetLight && meetInFront) else { return }
        probing = Task { @MainActor [weak self] in
            let result: Result<MeetReadiness, Error>
            do { result = .success(try await MeetCaptionReader.probe()) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            self.probing = nil
            if (forPanel && self.panelChecksMeet) || self.monitorMeetDesktop {
                self.applyMeetProbe(result)
            }
            self.updateMeetLight(result)
        }
    }

    func applyMeetProbe(_ result: Result<MeetReadiness, Error>) {
        guard prefs.application == .googleMeet, prefs.enabled else { return }
        var next = meetLink
        switch result {
        case .success(let value): next.received(value)
        case .failure(let error): next.lost(error.localizedDescription)
        }
        // A manual tab check is a snapshot. Don't let it contradict a
        // recovered link, or erase a later warning about an open device.
        if let expiry = tabNoticeExpires, next != meetLink || now >= expiry { status = "" }
        guard next != meetLink else { return }
        meetLink = next
        configureDesktop()
        if next.changed {
            cancelAction()
            releaseMeetDevices()
        }
    }

    func useMeetTab(_ candidate: MeetTabIdentity) {
        guard !rebuttal.active, meetLink.useSelected(candidate) else { return }
        cancelAction()
        releaseMeetDevices()
        configureDesktop()
        showTabNotice("Selected " + candidate.code)
        refreshMeet()
    }

    func showTabNotice(_ message: String) {
        status = message
        tabNoticeExpires = now + 6
    }

    func checkMeetTab() {
        guard prefs.application == .googleMeet, hasControlAccess() else { return }
        refreshMeet()
        do { showTabNotice(try ChromeMeet.checkTab(expected: meetLink.bound)) }
        catch { showTabNotice(error.localizedDescription) }
    }

    private func isHeld(_ source: ChatInput) -> Bool {
        switch source {
        case .pad(let key): return keys.contains(key)
        case .desktop(let trigger): return desktopHeld[trigger] == .meetJoin
        }
    }

    private func meetButton(_ key: ChatInput, _ action: PadAction) {
        let pressedAt = now
        guard prefs.enabled, editing == nil else { return }
        cancelAction()
        guard action.isMeet, hasControlAccess() else { return }
        let meet: ChromeMeet
        if meetLink.changed {
            report("Meet tab changed. Choose Use tab in Sense control.", tabNotice: true)
            return
        }
        if NSApp?.isActive == true && meetLink.bound == nil {
            refreshMeet()
            report("Select a meeting in Chrome and check the linked tab.", tabNotice: true)
            return
        }
        do { meet = try ChromeMeet.current(expected: meetLink.bound) }
        catch {
            report(error.localizedDescription, tabNotice: true)
            return
        }
        if let reason = meet.unavailable(action) {
            report(reason)
            return
        }
        if let device = action.meetDevice {
            let control = device == .mic ? meetMic : meetCamera
            control.press(source: key, temporary: action.temporary, in: meet)
            if device == .mic && control.active { invalidateMicReading() }
            return
        }
        guard action == .meetJoin else {
            report(meet.perform(action))
            return
        }
        guard !meetMic.active, !meetCamera.active else {
            report("Release the mic and camera controls before joining.")
            return
        }
        pendingJoin = key
        targetPID = meet.pid
        let token = actionID
        // Time spent inspecting Chrome counts toward the hold. A release that
        // beats a delayed timer can resolve it, but never dispatch a second join.
        let hold = joinHold.begin(key, now: pressedAt, duration: 1, context: meet)
        report("Hold \(key.name) for 1 second to join. Release early to cancel.")
        let remaining = max(0, pressedAt + 1 - now)
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
            guard let self, self.actionID == token, self.pendingJoin == key, self.isHeld(key) else { return }
            self.resolveJoin(key, self.joinHold.timeout(hold))
        }
    }

    private func resolveJoin(_ key: ChatInput, _ result: TimedPressBySource<ChatInput, ChromeMeet>.Result?) {
        guard let result, pendingJoin == key else { return }
        pendingJoin = nil
        guard result.gesture == .hold else {
            report("Hold \(key.name) for one second to join.")
            return
        }
        guard prefs.application == .googleMeet, prefs.enabled, prefs.action(for: key) == .meetJoin,
            editing == nil, !meetMic.active, !meetCamera.active, hasControlAccess()
        else { return }
        let token = actionID
        if case .desktop = key, currentDesktopTarget?.room != result.context.identity { return }
        guard !meetLink.changed, result.context.identity.matches(meetLink.bound) else {
            report("Meet tab changed. Join canceled.")
            return
        }
        let room: ChromeMeet
        do { room = try result.context.preparedJoin() }
        catch {
            report(error.localizedDescription)
            return
        }
        report(room.perform(.meetJoin) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.actionID == token, let message = room.joinFeedback() else { return }
                self.report(message)
            }
        })
    }

    func openSelectedApp() {
        switch prefs.application {
        case .voiceInput: return
        case .appleMusic:
            guard prefs.enabled else { return }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: AppleMusic.bundle) else {
                report("Apple Music was not found on this Mac.")
                return
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
                DispatchQueue.main.async {
                    guard let self, self.prefs.controlSelection == .appleMusic else { return }
                    if error != nil || app?.bundleIdentifier != AppleMusic.bundle {
                        self.report("Could not open Apple Music.")
                    }
                }
            }
        case .chatGPT: launch(prefs.openApp, token: nil)
        case .googleMeet:
            if !ChromeMeet.openHome() { report("Install Google Chrome to open Google Meet.") }
        }
    }
    private func launch(_ bundle: String, token: Int?) {
        guard prefs.apps.contains(bundle),
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        else {
            resetVoice()
            report("Could not find " + prefs.appName(bundle))
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let token, !self.gate.active(token) { return }
                guard let app, error == nil, app.bundleIdentifier == bundle else {
                    self.resetVoice()
                    self.report("Could not open ChatGPT.")
                    return
                }
                if let token { self.activate(app, token: token, attempt: 0) }
            }
        }
    }
    private func begin(_ key: ChatInput) {
        let front = NSWorkspace.shared.frontmostApplication
        let permitted = prefs.permits(front?.bundleIdentifier)
        guard permitted || prefs.canSummon || NSApp.isActive else { return }
        guard hasControlAccess() else { return }
        guard let token = gate.start(source: key) else { return }
        cancelSoundTests()
        draft = nil
        pointer.stop()
        phase = gate.phase
        status = ""
        if permitted, let front {
            activate(front, token: token, attempt: 0)
        } else {
            launch(prefs.openApp, token: token)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.gate.active(token), self.phase == .opening else { return }
            self.resetVoice()
            self.report("Open a ChatGPT chat and hold the button again.")
        }
    }
    private func activate(_ app: NSRunningApplication, token: Int, attempt: Int) {
        guard gate.active(token), gate.phase == .opening else { return }
        guard !app.isTerminated, prefs.permits(app.bundleIdentifier) else {
            resetVoice()
            return
        }
        guard activePID == app.processIdentifier, app.isActive, Composer.hasWindow(app) else {
            if attempt < 55 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.activate(app, token: token, attempt: attempt + 1)
                }
            }
            return
        }
        let modern = app.bundleIdentifier == prefs.profile.primaryBundle
        if modern { keymap = ChatKeymap.load(profile: prefs.profile) }
        let composer = Composer(app, prefs: prefs, map: modern ? keymap : ChatKeymap())
        // Keep the native dictation shortcut available even during an initially sparse AX tree.
        _ = composer.focusEditor()
        guard composer.start() else {
            resetVoice()
            report("Check the ChatGPT Dictate button and shortcut.")
            return
        }
        self.composer = composer
        recordingSince = now
        _ = gate.didBegin(token)
        phase = gate.phase
    }
    private func release(_ key: ChatInput) {
        guard gate.release(source: key) else {
            phase = gate.phase
            return
        }
        phase = gate.phase
        let token = gate.generation
        finishingComposer = composer
        // Give a newly opened composer a moment to replace the start button on a very short tap.
        let delay = composer?.isHold == true ? 0 : max(0, 0.20 - (now - recordingSince))
        if delay > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.finish(token, attempt: 0)
            }
        } else {
            finish(token, attempt: 0)
        }
    }
    private func finish(_ token: Int, attempt: Int) {
        guard gate.active(token), phase == .finishing, let composer else { return }
        guard let ok = composer.finish(cancel: false, retryStarting: attempt < 7) else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
                self?.finish(token, attempt: attempt + 1)
            }
            return
        }
        // Never toggle twice. Only an explicit, separate Send gesture can submit.
        self.composer = nil
        if !ok {
            resetVoice()
            report("Check ChatGPT and stop dictation manually.")
            return
        }
        waitForDraft(composer, token: token, attempt: 0)
    }
    private func waitForDraft(_ composer: Composer, token: Int, attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.gate.active(token), self.phase == .finishing else { return }
            if let pending = self.pendingSend, self.now >= pending.deadline {
                self.pendingSend = nil
                self.report("Send timed out. Review your draft and try again.")
            }
            let busy = composer.app.isActive && composer.inspect().busy
            if attempt < 36, busy {
                self.waitForDraft(composer, token: token, attempt: attempt + 1)
            } else {
                if composer.hasOriginalWindow {
                    self.draft = composer
                    self.draftReturnUntil = self.now + 60
                    if self.pendingSend == nil { _ = composer.focusEditor() }
                    if composer.answeringQuestion {
                        self.status = "Question answer ready. Press Send to submit."
                    }
                }
                let pending = self.pendingSend
                self.resetVoice()
                if let pending {
                    guard !busy, self.draft === composer, self.activePID == composer.pid else {
                        return self.report("Draft unavailable. Nothing sent.")
                    }
                    self.submit(composer, request: pending)
                }
            }
        }
    }
    private func interrupt() {
        if let composer, composer.finish(cancel: true) == false {
            report("Check the dictation controls in ChatGPT.")
        }
        resetVoice()
    }
    private func resetVoice() {
        if phase == .listening || phase == .finishing { gate.lockAfterDictation(now: now) }
        gate.reset()
        composer = nil
        pendingSend = nil
        finishingComposer = nil
        phase = .idle
    }
    private func report(_ message: String, tabNotice: Bool = false) {
        if tabNotice { showTabNotice(message) }
        else { status = message }
        if !NSApp.isActive { hud.show(message) }
    }
}
