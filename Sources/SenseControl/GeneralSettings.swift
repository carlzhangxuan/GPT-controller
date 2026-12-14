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
            }.frame(height: 24)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Text("Startup").fontWeight(.medium).frame(width: 144, alignment: .leading)
                    LoginItemToggle()
                }
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Updates").fontWeight(.medium).frame(width: 144, alignment: .leading)
                    if updates.supported {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 22) {
                                Toggle("Check for updates automatically", isOn: $updates.checks)
                                    .help("Look for signed updates on GitHub once a day.")
                                Toggle("Install updates on quit", isOn: $updates.installs)
                                    .disabled(!updates.canInstallAutomatically)
                                    .help("Download verified updates in the background and install when you quit Sense control.")
                            }.fixedSize(horizontal: true, vertical: false)
                            Text(updates.explanation)
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        Text("This build uses manual updates.").foregroundStyle(.secondary)
                    }
                }
            }.toggleStyle(.checkbox)
        }
    }
}
