import AppKit
import SwiftUI
import GlowCore

@main
@MainActor
final class GlowApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let session = Session()
    private var panel: NSWindow!
    private var item: NSStatusItem!

    static func main() {
        let app = NSApplication.shared
        let delegate = GlowApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let app = NSMenu(title: "Sense Glow")
        app.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: "Quit Sense Glow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "Sense Glow", action: nil, keyEquivalent: "").submenu = app
        NSApp.mainMenu = main
        panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 428, height: 574),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        panel.title = "Sense Glow"
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: GlowPanel(session: session, live: session.live))
        panel.center()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(openMenuOrPanel)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        session.changed = { [weak self] in self?.updateIcon() }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(pauseSync), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        workspace.addObserver(self, selector: #selector(pauseSync), name: NSWorkspace.screensDidSleepNotification, object: nil)
        session.start()
        updateIcon()
        show()
    }

    private func updateIcon() {
        let live = session.live
        let name = live.active ? live.mode.icon : (session.powered ? "light.strip.2.fill" : "light.strip.2")
        let icon = NSImage(systemSymbolName: name,
                           accessibilityDescription: "Sense Glow") ?? NSImage(systemSymbolName: "sun.max", accessibilityDescription: "Sense Glow")
        icon?.isTemplate = true
        item.button?.image = icon
        let light = live.active ? live.mode.rawValue + " Sync" : session.settings.effect.rawValue
        item.button?.toolTip = "Sense Glow · " + (session.connected ? (session.powered ? light : "Off") : session.state.label)
    }

    @objc private func openMenuOrPanel() {
        guard NSApp.currentEvent?.type == .rightMouseUp else { show(); return }
        let menu = NSMenu()
        menu.delegate = self
        func add(_ name: String, _ selector: Selector) {
            menu.addItem(withTitle: name, action: selector, keyEquivalent: "").target = self
        }
        add("Open Sense Glow", #selector(show))
        if session.connected {
            if session.live.active { add("Stop " + session.live.mode.rawValue + " Sync", #selector(pauseSync)) }
            add(session.powered ? "Turn Lights Off" : "Turn Lights On", #selector(toggle))
            add("Release USB", #selector(releasePort))
        }
        menu.addItem(.separator())
        add("Quit Sense Glow", #selector(quit))
        item.menu = menu
        item.button?.performClick(nil)
    }
    func menuDidClose(_ menu: NSMenu) { item.menu = nil }
    @objc private func pauseSync() { session.live.stop() }
    @objc private func toggle() { session.togglePower() }
    @objc private func releasePort() { session.releasePort() }
    @objc private func show() {
        session.refresh()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        session.preview.visible = panel.isVisible && panel.occlusionState.contains(.visible)
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        session.preview.visible = panel.isVisible && panel.occlusionState.contains(.visible)
    }
    func windowWillClose(_ notification: Notification) { session.preview.visible = false }
    @objc private func sleep() { session.sleep() }
    @objc private func wake() { session.wake() }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }
    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        session.quit()
    }
}
