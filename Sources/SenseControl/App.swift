import AppKit
import Combine
import SwiftUI

@main
@MainActor
final class SenseControlApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let service: Service
    private var panel: NSWindow!
    private var item: NSStatusItem!
    private let menu = NSMenu()
    private let updates = AppUpdates()
    private let profileWheel = ProfileWheelOverlay()
    private var statusEvents = Set<AnyCancellable>()
    init(service: Service) {
        self.service = service
        super.init()
    }
    static func main() {
        let app = NSApplication.shared
        let delegate = SenseControlApp(service: Service())
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appMenu = NSMenu(title: "Sense control")
        appMenu.addItem(
            withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(
            withTitle: "Quit Sense control", action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q")
        main.addItem(withTitle: "Sense control", action: nil, keyEquivalent: "").submenu = appMenu
        NSApp.mainMenu = main
        panel = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1084, height: 664),
            styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        panel.identifier = ChromeMeet.panelIdentifier
        panel.title = "Sense Control Pro"
        panel.delegate = self
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.contentView = NSHostingView(rootView: PanelView(service: service, updates: updates))
        service.observePanel(panel)
        panel.isReleasedWhenClosed = false
        panel.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        item.menu = menu
        observeStatus()
        service.updateIcon = { [weak self] in self?.icon() }
        service.showOverview = { [weak self] in self?.show() }
        service.updateWheel = { [weak self] wheel in
            guard let self else { return }
            guard wheel.visible, let trigger = wheel.trigger else {
                self.profileWheel.hide()
                return
            }
            self.profileWheel.show(current: self.service.prefs.controlSelection, highlighted: wheel.highlighted,
                trigger: trigger, offKey: self.service.prefs.globalShortcuts.offKey, wheelStick: wheel.wheelStick)
        }
        service.start()
        updates.start(item: item)
        icon()
        show()
    }
    private func observeStatus() {
        // Read the settled state after @Published's willSet. Never delay a stop behind a level.
        service.monitor.$state.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.icon() }
            .store(in: &statusEvents)
        service.monitor.$reading.map(\.label).removeDuplicates()
            .throttle(for: .milliseconds(200), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.statusTitle() }
            .store(in: &statusEvents)
        // Sparkle also writes the status item's title when an update becomes available.
        updates.$available.removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.statusTitle() }
            .store(in: &statusEvents)
    }
    private func statusTitle() {
        guard let button = item?.button else { return }
        let monitor = service.monitor
        var title = ""
        if monitor.state == .starting {
            title = "Starting…"
        } else if monitor.state == .live {
            let value = monitor.reading.label
            title = String(repeating: " ", count: max(0, 4 - value.count)) + value + " dBFS"
        }
        if updates.available != nil { title += " ↑" }
        if button.title != title { button.title = title }
    }
    private func icon() {
        guard let button = item?.button else { return }
        let selection = service.prefs.controlSelection
        let profileSymbol =
            selection == .off
            ? "power"
            : (service.phase != .idle
                ? "waveform" : (service.controller != nil ? "gamecontroller.fill" : "gamecontroller"))
        let monitor = service.monitor
        let symbol = monitor.running ? (monitor.state == .live ? "mic.fill" : "mic") : profileSymbol
        let image = NSImage(systemSymbolName: symbol,
            accessibilityDescription: monitor.running ? "Sense Control Pro Mic Monitor" : "Sense control")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageLeading
        button.font = monitor.running ? .monospacedSystemFont(ofSize: 11, weight: .medium) : .menuBarFont(ofSize: 0)
        let profile = selection == .off
            ? "Sense Control Pro · Off"
            : selection.name + " · " + service.phaseTitle
        button.toolTip = monitor.running
            ? "Mic Monitor · " + (monitor.input?.name ?? "Starting…") + "\n" + profile : profile
        statusTitle()
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ name: String, _ action: Selector?, _ shortcut: String = "") {
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: shortcut)
            entry.target = self
        }
        if service.monitor.running {
            add("Stop Mic Monitor", #selector(stopMicMonitor))
            menu.addItem(.separator())
        }
        add(service.controller ?? "Waiting for DualSense", nil)
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Profile"))
        for profile in ControlSelection.allCases {
            let entry = menu.addItem(
                withTitle: profile.name, action: #selector(selectProfile(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = profile.rawValue
            entry.state = service.prefs.controlSelection == profile ? .on : .off
        }
        if let profile = service.prefs.controlSelection.application {
            let router = service.speakers
            router.refresh()
            let choices = NSMenu()
            for option in router.options(for: profile) {
                if option.startsDevices { choices.addItem(.separator()) }
                let entry = choices.addItem(withTitle: option.label,
                    action: option.available ? #selector(selectSpeaker(_:)) : nil, keyEquivalent: "")
                entry.target = self
                entry.representedObject = option
                entry.state = option.selected ? .on : .off
            }
            menu.addItem(.separator())
            let name = router.current.map(router.title(for:)) ?? "No output available"
            menu.addItem(withTitle: "Speaker · " + name, action: nil, keyEquivalent: "").submenu = choices
        }
        menu.addItem(.separator())
        add("Open Sense control", #selector(show), ",")
        switch service.prefs.controlSelection {
        case .off: break
        case .voiceInput:
            let choices = NSMenu()
            for language in VoiceLanguage.allCases {
                let item = choices.addItem(withTitle: language.name, action: #selector(selectLanguage(_:)),
                    keyEquivalent: "")
                item.representedObject = language
                item.state = language == service.prefs.voiceLanguage ? .on : .off
                item.target = self
            }
            let item = menu.addItem(withTitle: "Language · " + service.prefs.voiceLanguage.shortName,
                action: nil, keyEquivalent: "")
            item.submenu = choices
        case .chatGPT, .googleMeet, .appleMusic:
            add("Open " + service.prefs.launchName, #selector(openSelectedApp))
        }
        menu.addItem(.separator())
        updates.populate(menu)
        menu.addItem(.separator())
        add("Quit Sense control", #selector(quit), "q")
    }
    // Keep unsaved shortcut edits and modal profile imports on their original profile.
    private var canSelectProfile: Bool { service.canSelectProfile }
    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard canSelectProfile, let id = sender.representedObject as? String,
            let profile = ControlSelection(rawValue: id), service.prefs.controlSelection != profile
        else { return }
        service.prefs.controlSelection = profile
    }
    @objc private func selectSpeaker(_ sender: NSMenuItem) {
        guard let option = sender.representedObject as? SpeakerOption, option.available, let profile = option.profile,
            service.prefs.controlSelection.application == profile else { return }
        service.speakers.choose(option.choice, for: profile)
    }
    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard service.prefs.controlSelection == .voiceInput, let choice = sender.representedObject as? VoiceLanguage,
            service.phase == .idle else { return }
        service.prefs.voiceLanguage = choice
    }
    @objc private func openSelectedApp() {
        guard service.prefs.controlSelection != .off else { return }
        service.openSelectedApp()
    }
    @objc private func stopMicMonitor() {
        service.monitor.stop()
        icon()
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func show() {
        service.refresh()
        NSApp.activate(ignoringOtherApps: true)
        if panel.isMiniaturized { panel.deminiaturize(nil) }
        panel.makeKeyAndOrderFront(nil)
        service.refreshInputs(force: true)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }
    func applicationDidBecomeActive(_ notification: Notification) { service.refresh() }
    func windowWillClose(_ notification: Notification) { service.microphone.cancel() }
    func windowWillMiniaturize(_ notification: Notification) { service.microphone.cancel() }
    func applicationDidHide(_ notification: Notification) { service.microphone.cancel() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { service.stop() }
}

extension SenseControlApp: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(selectLanguage(_:)) {
            return service.prefs.controlSelection == .voiceInput && service.phase == .idle
        }
        return menuItem.action != #selector(selectProfile(_:)) || canSelectProfile
    }
}
