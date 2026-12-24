import CloudKit
import SwiftUI

struct TueSettingsView: View {
    let syncState: TueSyncState

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TueStorageBootstrap.self) private var bootstrap

    @State private var syncRequested = UserDefaults.standard.bool(forKey: TueSyncState.preferenceKey)
    @State private var accountStatusText = String(localized: "Checking iCloud account…")

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(
                        "Enable iCloud Sync",
                        isOn: Binding(
                            get: { syncState == .unavailable ? false : syncRequested },
                            set: { enabled in
                                guard syncState != .unavailable, enabled != syncRequested else { return }
                                syncRequested = enabled
                                Task { await bootstrap.reopen(cloudSync: enabled) }
                            }
                        )
                    )
                    .disabled(syncState == .unavailable || bootstrap.isReopening)

                    if case .enabled = syncState {
                        Text(accountStatusText)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("iCloud Sync")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if syncState == .unavailable {
                            Text("iCloud sync is unavailable in this environment. Your hosts remain safely stored on this device.")
                        } else {
                            if syncState == .startFailed && syncRequested {
                                Text("Could not start iCloud sync; using local data for now. Check your iCloud settings and try again.")
                            }
                            Text("When enabled, your profiles, labels, and hosts sync privately through your iCloud account across devices signed in with the same Apple Account. Turning sync off keeps all local data on this device.")
                        }
                    }
                }

                Section("About") {
                    LabeledContent("Version", value: appVersionText)
                    LabeledContent(
                        "Storage",
                        value: syncState.isEnabled ? String(localized: "iCloud Sync") : String(localized: "On This Device")
                    )
                    if let supportURL = URL(string: "https://chao-labs.github.io/tue/") {
                        Link("Support", destination: supportURL)
                    }
                    if let privacyURL = URL(string: "https://chao-labs.github.io/tue/privacy.html") {
                        Link("Privacy Policy", destination: privacyURL)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .task(id: syncState) {
                syncRequested = UserDefaults.standard.bool(forKey: TueSyncState.preferenceKey)
                await refreshAccountStatusIfEnabled()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await refreshAccountStatusIfEnabled() }
            }
        }
    }

    private var appVersionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? short : "\(short) (\(build))"
    }

    private func refreshAccountStatusIfEnabled() async {
        // Never touch CKContainer while sync is off to guarantee zero networking on cold launch.
        guard case let .enabled(containerID) = syncState else { return }
        accountStatusText = String(localized: "Checking iCloud account…")
        do {
            let status = try await CKContainer(identifier: containerID).accountStatus()
            switch status {
            case .available:
                accountStatusText = String(localized: "iCloud account ready. Syncing automatically.")
            case .noAccount:
                accountStatusText = String(localized: "Not signed in to iCloud. Sign in via System Settings to sync.")
            case .restricted:
                accountStatusText = String(localized: "iCloud access is restricted on this device.")
            case .temporarilyUnavailable:
                accountStatusText = String(localized: "iCloud is temporarily unavailable. Will resume automatically.")
            case .couldNotDetermine:
                accountStatusText = String(localized: "Unable to verify iCloud account status right now.")
            @unknown default:
                accountStatusText = String(localized: "Unable to verify iCloud account status right now.")
            }
        } catch {
            accountStatusText = String(localized: "Unable to verify iCloud account status right now.")
        }
    }
}
