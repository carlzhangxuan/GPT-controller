import AppKit
import SwiftUI

@main
@MainActor
final class SenseControlApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let service: Service
    private var panel: NSWindow!
    private var item: NSStatusItem!
    private let menu = NSMenu()
    private let updates = AppUpdates()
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
            contentRect: NSRect(x: 0, y: 0, width: 798, height: 548),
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
        service.updateIcon = { [weak self] in self?.icon() }
        service.start()
        updates.start(item: item)
        icon()
        show()
    }
    private func icon() {
        let symbol =
            !service.prefs.enabled
            ? "pause.circle"
            : (service.phase != .idle
                ? "waveform" : (service.controller != nil ? "gamecontroller.fill" : "gamecontroller"))
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Sense control")
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip =
            service.prefs.application.name + " · "
            + (service.prefs.enabled ? service.phaseTitle : "Paused")
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ name: String, _ action: Selector?, _ shortcut: String = "") {
            let entry = menu.addItem(withTitle: name, action: action, keyEquivalent: shortcut)
            entry.target = self
        }
        add(service.controller ?? "Waiting for DualSense", nil)
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Profile"))
        for profile in ApplicationProfile.allCases {
            let entry = menu.addItem(
                withTitle: profile.name, action: #selector(selectProfile(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = profile.rawValue
            entry.state = service.prefs.application == profile ? .on : .off
        }
        menu.addItem(.separator())
        add("Open Sense control", #selector(show), ",")
        add(service.prefs.enabled ? "Pause Controls" : "Enable Controls", #selector(toggle))
        if service.prefs.application == .voiceInput {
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
        } else {
            add("Open " + service.prefs.launchName, #selector(openSelectedApp))
        }
        menu.addItem(.separator())
        updates.populate(menu)
        menu.addItem(.separator())
        add("Quit Sense control", #selector(quit), "q")
    }
    // Keep unsaved shortcut edits and modal profile imports on their original profile.
    private var canSelectProfile: Bool { service.editing == nil && NSApp?.modalWindow == nil }
    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard canSelectProfile, let id = sender.representedObject as? String,
            let profile = ApplicationProfile(rawValue: id), service.prefs.application != profile
        else { return }
        service.prefs.application = profile
    }
    @objc private func toggle() { service.prefs.enabled.toggle() }
    @objc private func selectLanguage(_ sender: NSMenuItem) {
        guard service.prefs.application == .voiceInput, let choice = sender.representedObject as? VoiceLanguage,
            service.phase == .idle else { return }
        service.prefs.voiceLanguage = choice
    }
    @objc private func openSelectedApp() { service.openSelectedApp() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func show() {
        service.refresh()
        NSApp.activate(ignoringOtherApps: true)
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
        if menuItem.action == #selector(selectLanguage(_:)) { return service.phase == .idle }
        return menuItem.action != #selector(selectProfile(_:)) || canSelectProfile
    }
}
