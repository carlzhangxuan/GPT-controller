import AppKit
import Speech
import SwiftUI

final class Service: ObservableObject {
    @Published var prefs = Preferences.load() {
        didSet {
            guard prefs != oldValue else { return }
            prefs.save()
            resetInput()
            updateIcon()
        }
    }
    @Published var permissions = Permissions()
    @Published var microphone = Microphone.defaultName()
    @Published var localSupported = false
    @Published var controller: String?
    @Published var keys: Set<PadKey> = []
    @Published var lastKey: PadKey?
    @Published var preview = ""
    @Published var status = ""
    @Published var phase: VoicePhase = .idle { didSet { updateIcon() } }
    @Published var tab = 0
    @Published var left = Stick()
    @Published var right = Stick()
    var updateIcon: () -> Void = {}
    private let hub = ControllerHub()
    private let voice = Dictation()
    private let pointer = Pointer()
    private lazy var insertion = TextInsertion()
    private var gate = VoiceGate()
    private var pressed = PressTracker()
    private var target: FocusTarget?
    private var observer: NSObjectProtocol?
    private var suspendObservers: [NSObjectProtocol] = []
    private var limit: DispatchWorkItem?
    private var summon: DispatchWorkItem?
    private var pointerKey: PadKey?
    private var previewing = false
    private var lastStickUpdate = [Bool: Double]()
    private lazy var hud = Feedback()
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func start() {
        refresh()
        voice.onPartial = { [weak self] text in
            guard let self, self.phase != .idle else { return }
            if self.previewing {
                self.preview = text
            } else {
                self.hud.show(self.phase.rawValue, detail: String(text.suffix(46)), live: true)
            }
        }
        voice.onResult = { [weak self] token, result in self?.receive(token: token, result: result) }
        pointer.validate = { [weak self] pid in self?.activePID == pid && AXIsProcessTrusted() }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self else { return }
            self.pointer.stop()
            self.pointerKey = nil
            if self.phase != .idle {
                let newPid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                    .processIdentifier
                let expected = self.previewing ? getpid() : self.target?.pid
                if newPid != expected { self.cancel("App changed. Recording canceled.") }
            }
        }
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            suspendObservers.append(
                NSWorkspace.shared.notificationCenter.addObserver(
                    forName: event, object: nil, queue: .main
                ) { [weak self] _ in self?.resetInput() })
        }
        hub.onConnection = { [weak self] name in
            guard let self else { return }
            self.resetInput()
            self.controller = name
            self.status = name == nil ? "Controller disconnected. Waiting to reconnect." : ""
            self.updateIcon()
        }
        hub.onButton = { [weak self] key, value in self?.button(key, value) }
        hub.onStick = { [weak self] isLeft, stick in
            guard let self else { return }
            if isLeft { self.pointer.left = stick } else { self.pointer.right = stick }
            guard NSApp.isActive, self.tab == 0 else { return }
            let previous = isLeft ? self.left : self.right
            let centered = hypot(stick.x, stick.y) < 0.08
            if centered && hypot(previous.x, previous.y) < 0.08 { return }
            guard centered || self.now - self.lastStickUpdate[isLeft, default: 0] > 0.03 else { return }
            self.lastStickUpdate[isLeft] = self.now
            if isLeft { self.left = stick } else { self.right = stick }
        }
        hub.start()
    }
    func refresh() {
        let live = Permissions()
        if live != permissions { permissions = live }
        let mic = Microphone.defaultName()
        if mic != microphone { microphone = mic }
        let local = Dictation.recognizer(for: prefs.language)?.supportsOnDeviceRecognition ?? false
        if localSupported != local { localSupported = local }
    }
    func request(_ index: Int) {
        Permissions.request(index) { [weak self] in self?.refresh() }
    }
    private var activePID: pid_t? {
        guard let app = NSWorkspace.shared.frontmostApplication, prefs.permits(app.bundleIdentifier) else {
            return nil
        }
        return app.processIdentifier
    }
    func resetInput() {
        if phase != .idle { cancel("Recording canceled.") }
        pressed = PressTracker()
        keys = []
        lastKey = nil
        pointerKey = nil
        pointer.stop()
        pointer.left = Stick()
        pointer.right = Stick()
        left = Stick()
        right = Stick()
        summon?.cancel()
    }
    func stop() {
        resetInput()
        insertion.restore()
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for item in suspendObservers { NSWorkspace.shared.notificationCenter.removeObserver(item) }
    }
    private func button(_ key: PadKey, _ value: Float) {
        guard let (action, down) = pressed.change(key, value: value, prefs: prefs) else { return }
        keys = Set(pressed.held.keys)
        if down { lastKey = key }
        if !down {
            if action == .talk { release(key) }
            if action == .open { summon?.cancel() }
            if key == pointerKey {
                pointerKey = nil
                pointer.stop()
            }
            return
        }
        guard prefs.enabled, action != .none else { return }
        if action == .cancel && phase != .idle {
            cancel("Recording canceled.")
            return
        }
        guard phase == .idle else { return }
        if action == .open {
            summon?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self, self.keys.contains(key), self.prefs.enabled, self.phase == .idle else { return }
                self.openGPT()
            }
            summon = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
            return
        }
        // The dashboard is a safe place to practice. Never synthesize keystrokes here.
        if NSApp.isActive && NSApp.keyWindow != nil {
            if action == .talk && tab == 0 && permissions.ready { begin(key: key, target: nil) }
            return
        }
        guard let pid = activePID else { return }
        guard AXIsProcessTrusted() else {
            report("Enable Accessibility for Sense control.")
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
        let strict = prefs.checkFocus && action != .newChat && action != .cancel
        guard let focus = FocusTarget.capture(pid: pid, strict: strict) else {
            report("Click the ChatGPT message field first.")
            return
        }
        if action == .talk {
            begin(key: key, target: focus)
            return
        }
        if action == .send && !gate.allowSend(now: now) { return }
        if let stroke = KeyStroke.stroke(action, send: prefs.sendKey) { stroke.post(to: pid) }
    }
    func openGPT() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: prefs.openApp) else {
            report("Could not find " + Preferences.appName(prefs.openApp))
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) {
            [weak self] _, error in
            if error != nil { DispatchQueue.main.async { self?.report("Could not open ChatGPT.") } }
        }
    }
    func testVoice() {
        if phase == .idle { begin(key: nil, target: nil) } else if previewing { release(gate.owner) }
    }
    func stopPreview() {
        if previewing { cancel("Mic test stopped.") }
    }
    private func begin(key: PadKey?, target: FocusTarget?) {
        guard let token = gate.start(key) else { return }
        pointer.stop()
        self.target = target
        previewing = target == nil
        preview = ""
        phase = gate.phase
        status = "Starting microphone…"
        do { try voice.begin(token: token, prefs: prefs) } catch let VoiceIssue.reason(message) {
            cancel(message)
            return
        } catch {
            cancel("Could not start dictation.")
            return
        }
        status = "Listening…"
        if !previewing { hud.show("Listening", detail: "Release \(key?.name ?? "") to finish", live: true) }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.gate.active(token) else { return }
            self.release(key)
        }
        limit = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 55, execute: item)
    }
    private func release(_ key: PadKey?) {
        guard gate.release(key) else { return }
        limit?.cancel()
        phase = gate.phase
        status = "Transcribing…"
        if !previewing { hud.show("Transcribing", detail: "Please wait", live: true) }
        voice.end()
    }
    private func receive(token: Int, result: Result<String, VoiceIssue>) {
        guard gate.active(token) else { return }
        limit?.cancel()
        gate.reset()
        phase = .idle
        defer {
            target = nil
            previewing = false
        }
        switch result {
        case .failure(.reason(let why)): report(why)
        case .success(let text):
            if previewing {
                preview = text
                status = ""
                return
            }
            guard let target, activePID == target.pid, AXIsProcessTrusted(),
                target.matches(.capture(pid: target.pid, strict: prefs.checkFocus))
            else {
                report("Focus changed. Nothing was pasted.")
                return
            }
            guard insertion.insert(text, at: target, strict: prefs.checkFocus) else {
                preview = text
                report("Paste failed. Copy the text from Sense control.")
                return
            }
            gate.lockAfterPaste(now: now)
            let hint =
                prefs.key(.send).map { "Review your draft, then press \($0) to send" }
                ?? "Review the text in the message field"
            status = ""
            hud.show("Draft ready", detail: hint)
        }
    }
    func cancel(_ message: String) {
        limit?.cancel()
        gate.reset()
        voice.cancel()
        phase = .idle
        target = nil
        preview = ""
        report(message)
        previewing = false
    }
    private func report(_ message: String) {
        status = message
        if !previewing && !NSApp.isActive { hud.show(message) }
    }
}
