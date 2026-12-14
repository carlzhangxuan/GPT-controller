import SwiftUI

struct GeneralSettings: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        Card {
            HStack(spacing: 10) {
                Label("Sense Control Pro", systemImage: "waveform").font(.headline)
                Text("Version " + updates.version.label).font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Link("GitHub Releases ↗", destination: AppUpdates.releases).font(.callout)
                if updates.supported {
                    Button(updates.checkTitle, action: updates.check)
                        .disabled(!updates.canCheck)
                }
            }
            HStack(spacing: 20) {
                LoginItemToggle()
                if updates.supported {
                    Divider().frame(height: 15)
                    Toggle("Check for updates automatically", isOn: $updates.checks)
                        .help("Look for signed updates on GitHub once a day.")
                    Toggle("Install updates on quit", isOn: $updates.installs)
                        .disabled(!updates.canInstallAutomatically)
                        .help(
                            "Download verified updates in the background and install when you quit Sense control."
                        )
                } else {
                    Spacer()
                    Text("This build uses manual updates.").foregroundStyle(.secondary)
                }
            }.toggleStyle(.checkbox).font(.callout)
            if updates.supported {
                Text(updates.explanation)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
