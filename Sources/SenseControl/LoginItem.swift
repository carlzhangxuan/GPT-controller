import ServiceManagement
import SwiftUI

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

/// macOS owns this setting. Reading it never registers the app or changes a profile.
@MainActor
final class LoginItem: ObservableObject {
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var failure: String?
    private let service: LoginItemService
    let openSettings: () -> Void

    init(
        service: LoginItemService = SMAppService.mainApp,
        openSettings: @escaping () -> Void = { SMAppService.openSystemSettingsLoginItems() }
    ) {
        self.service = service
        self.openSettings = openSettings
        status = service.status
    }

    var enabled: Bool { status == .enabled }

    func refresh() {
        let current = service.status
        if current != status {
            status = current
            failure = nil
        }
    }

    func setEnabled(_ requested: Bool) {
        refresh()
        failure = nil
        guard requested != enabled else { return }
        // Already registered, but disabled by macOS. Respect the user's system setting.
        if status == .requiresApproval {
            openSettings()
            return
        }
        var message = "macOS hasn’t applied this change."
        do {
            if requested {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            message = "macOS couldn’t change this login item (error \((error as NSError).code))."
        }
        refresh()
        if enabled != requested && status != .requiresApproval {
            failure = message
        }
    }
}

struct LoginItemToggle: View {
    @StateObject private var item = LoginItem()
    @State private var showHelp = false

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Launch at login", isOn: Binding(get: { item.enabled }, set: item.setEnabled))
                .toggleStyle(.checkbox)
                .help("Start Sense control when you log in to this Mac.")
            if item.status == .requiresApproval {
                Button("Approve in Settings…", action: item.openSettings)
                    .buttonStyle(.link)
                    .help("Allow Sense control in System Settings → General → Login Items.")
            } else if item.failure != nil || item.status == .notFound {
                Button("Unavailable", systemImage: "exclamationmark.triangle") { showHelp.toggle() }
                    .buttonStyle(.link)
                    .popover(isPresented: $showHelp) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(item.failure ?? "macOS couldn’t find this login item.").font(.headline)
                            Text("Open Sense control from Applications and try again.")
                            Button("Open Login Items", action: item.openSettings)
                        }
                        .fixedSize(horizontal: false, vertical: true).padding(14).frame(width: 265)
                    }
            }
        }
        .onAppear { item.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            item.refresh()
        }
    }
}
