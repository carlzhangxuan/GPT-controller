import AppKit
import Combine

#if SENSE_SPARKLE
    import Sparkle
#endif

struct AppVersion: Equatable {
    let name: String
    let build: String

    init(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) {
        name = info["CFBundleShortVersionString"] as? String ?? "Development"
        build = info["CFBundleVersion"] as? String ?? ""
    }

    var label: String { build.isEmpty ? name : "\(name) (\(build))" }
}

@MainActor
protocol UpdateEngine: AnyObject {
    var automaticallyChecksForUpdates: Bool { get set }
    var automaticallyDownloadsUpdates: Bool { get set }
    var allowsAutomaticUpdates: Bool { get }
    var canCheckForUpdates: Bool { get }
    func checkForUpdates()
}

/// The Settings pane and the status menu share the same live Sparkle preferences.
/// Local source builds without Sparkle provide a manual GitHub link.
@MainActor
final class AppUpdates: NSObject, ObservableObject {
    static let releases = URL(string: "https://github.com/carlzhangxuan/GPT-controller/releases/latest")!
    let version: AppVersion
    private var engine: UpdateEngine?
    @Published private(set) var available: String?
    @Published private var checkingFeed = false
    private var feedMissing: (() async -> Bool)?
    private let reportMissing: () -> Void
    #if SENSE_SPARKLE
        private var controller: SPUStandardUpdaterController?
        private weak var item: NSStatusItem?
        private var observation = Set<AnyCancellable>()
    #endif

    init(
        engine: UpdateEngine? = nil, version: AppVersion = AppVersion(),
        feedMissing: (() async -> Bool)? = nil, reportMissing: (() -> Void)? = nil
    ) {
        self.engine = engine
        self.version = version
        self.feedMissing = feedMissing
        self.reportMissing =
            reportMissing ?? {
                let alert = NSAlert()
                alert.messageText = "No signed update feed yet"
                alert.informativeText =
                    "The latest GitHub release has no update feed. You can keep using Sense control "
                    + version.name + "."
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        super.init()
    }

    func start(item: NSStatusItem) {
        #if SENSE_SPARKLE
            guard controller == nil else { return }
            self.item = item
            let driver = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
            controller = driver
            let updater = driver.updater
            engine = updater
            if let url = updater.feedURL, url.host == "github.com" {
                feedMissing = {
                    var request = URLRequest(
                        url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                        timeoutInterval: 6)
                    request.httpMethod = "HEAD"
                    let session = URLSession(configuration: .ephemeral)
                    defer { session.finishTasksAndInvalidate() }
                    let response = try? await session.data(for: request).1
                    return (response as? HTTPURLResponse)?.statusCode == 404
                }
            }
            // Sparkle can also change preferences in its own update window.
            for key in [
                \SPUUpdater.automaticallyChecksForUpdates, \SPUUpdater.automaticallyDownloadsUpdates,
                \SPUUpdater.allowsAutomaticUpdates, \SPUUpdater.canCheckForUpdates,
            ] {
                updater.publisher(for: key).removeDuplicates()
                    .sink { [weak self] _ in self?.objectWillChange.send() }
                    .store(in: &observation)
            }
        #endif
    }

    var supported: Bool { engine != nil }
    var canCheck: Bool { !checkingFeed && engine?.canCheckForUpdates == true }
    var canInstallAutomatically: Bool { checks && engine?.allowsAutomaticUpdates == true }
    var checks: Bool {
        get { engine?.automaticallyChecksForUpdates == true }
        set {
            guard let engine, checks != newValue else { return }
            if !newValue { engine.automaticallyDownloadsUpdates = false }
            engine.automaticallyChecksForUpdates = newValue
        }
    }
    var installs: Bool {
        get { canInstallAutomatically && engine?.automaticallyDownloadsUpdates == true }
        set {
            guard canInstallAutomatically else { return }
            engine?.automaticallyDownloadsUpdates = newValue
        }
    }
    var checkTitle: String {
        if checkingFeed { return "Checking GitHub…" }
        return available.map { "Update to \($0)…" } ?? "Check for Updates…"
    }

    var explanation: String {
        if !checks { return "Automatic checks are off. You can still check for updates manually." }
        if !installs { return "Sense control checks GitHub daily and asks before installing an update." }
        return "Sense control checks GitHub daily, downloads signed updates and installs them when you quit."
    }

    @objc func check() {
        guard canCheck else { return }
        // Earlier releases lack appcast.xml. Only special-case an explicit 404
        // on manual checks. Sparkle handles all verification and installation.
        guard let feedMissing, available == nil else {
            engine?.checkForUpdates()
            return
        }
        checkingFeed = true
        Task {
            let missing = await feedMissing()
            checkingFeed = false
            guard canCheck else { return }
            if missing && available == nil { reportMissing() } else { engine?.checkForUpdates() }
        }
    }

    @objc private func toggleChecks() { checks.toggle() }
    @objc private func toggleInstall() { installs.toggle() }
    @objc private func openReleases() { NSWorkspace.shared.open(Self.releases) }

    func populate(_ menu: NSMenu) {
        menu.addItem(.sectionHeader(title: "Sense control \(version.label)"))
        func add(_ title: String, _ action: Selector, enabled: Bool = true, checked: Bool = false) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.state = checked ? .on : .off
            entry.isEnabled = enabled
        }
        guard supported else {
            add("View Releases on GitHub…", #selector(openReleases))
            return
        }
        add(checkTitle, #selector(check), enabled: canCheck)
        add("Automatically Check for Updates", #selector(toggleChecks), checked: checks)
        add(
            "Install Updates on Quit", #selector(toggleInstall),
            enabled: canInstallAutomatically, checked: installs)
    }
}

extension AppUpdates: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(check): return canCheck
        case #selector(toggleInstall): return canInstallAutomatically
        default: return true
        }
    }
}

#if SENSE_SPARKLE
    extension SPUUpdater: UpdateEngine {}

    extension AppUpdates: @preconcurrency SPUStandardUserDriverDelegate {
        // Keep scheduled reminders out of calls. Manual checks still open Sparkle's standard UI.
        var supportsGentleScheduledUpdateReminders: Bool { true }

        func standardUserDriverShouldHandleShowingScheduledUpdate(
            _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
        ) -> Bool { false }

        func standardUserDriverWillHandleShowingUpdate(
            _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
        ) {
            guard !handleShowingUpdate else { return }
            available = update.displayVersionString
            item?.button?.title = " ↑"
        }

        func standardUserDriverWillFinishUpdateSession() {
            available = nil
            item?.button?.title = ""
        }
    }
#endif
