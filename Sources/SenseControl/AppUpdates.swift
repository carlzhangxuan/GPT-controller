#if SENSE_SPARKLE
import AppKit
import Sparkle

/// Only direct distribution builds link Sparkle. Keep the controller service independent.
@MainActor
final class AppUpdates: NSObject, @preconcurrency SPUStandardUserDriverDelegate {
    private let item: NSStatusItem
    private var controller: SPUStandardUpdaterController!
    private var available: String?

    init(item: NSStatusItem) {
        self.item = item
        super.init()
        controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    func populate(_ menu: NSMenu) {
        let updater = controller.updater
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let check = menu.addItem(
            withTitle: available.map { "Update to \($0)…" } ?? "Check for Updates…",
            action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        check.target = controller
        check.toolTip = "Sense control \(version)"
        let automatic = menu.addItem(
            withTitle: "Automatically Check for Updates", action: #selector(toggleChecks), keyEquivalent: "")
        automatic.target = self
        automatic.state = updater.automaticallyChecksForUpdates ? .on : .off
        if updater.automaticallyChecksForUpdates && updater.allowsAutomaticUpdates {
            let install = menu.addItem(
                withTitle: "Install Updates Automatically", action: #selector(toggleInstall), keyEquivalent: "")
            install.target = self
            install.state = updater.automaticallyDownloadsUpdates ? .on : .off
        }
    }

    @objc private func toggleChecks() {
        let updater = controller.updater
        if updater.automaticallyChecksForUpdates { updater.automaticallyDownloadsUpdates = false }
        updater.automaticallyChecksForUpdates.toggle()
    }

    @objc private func toggleInstall() { controller.updater.automaticallyDownloadsUpdates.toggle() }

    // Avoid bringing a scheduled update window over a call or dictation.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        available = update.displayVersionString
        item.button?.title = " ↑"
    }

    func standardUserDriverWillFinishUpdateSession() {
        available = nil
        item.button?.title = ""
    }
}
#endif
