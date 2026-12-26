import CloudKit
import SwiftUI

struct HonbakoCloudSyncView: View {
    @ObservedObject private var status = CloudSyncStatus.shared
    @AppStorage("General.icloudSync") private var syncEnabled = true
    @ObservedObject private var pro = HonbakoProStore.shared
    @State private var showingPro = false
    private var allowed: Bool { HonbakoCloudSyncAccess.isAllowed(hasPro: pro.hasPro) }

    var body: some View {
        List {
            Group {
                Section {
                    Label(message, systemImage: status.activeEvents.isEmpty ? "icloud" : "arrow.triangle.2.circlepath.icloud")
                    Toggle("Sync with iCloud", isOn: Binding(get: { syncEnabled && allowed }, set: { enabled in
                        guard allowed || !enabled else { showingPro = true; return }
                        syncEnabled = enabled
                    }))
                        .accessibilityIdentifier("Honbako.iCloud.Enabled")
                    if let error = status.lastError {
                        Text(error).foregroundStyle(.secondary)
                        if let details = status.lastErrorDetails {
                            DisclosureGroup("Details") {
                                Text(verbatim: details).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                } footer: {
                    Text("Syncs your library, bookmarks, reading progress, language choices, Personal Server addresses and the list of repositories and extensions you added. Downloads, imported files, extension files and passwords are not synced.")
                }
                Section("Status") {
                    if let upload = status.lastUpload {
                        LabeledContent("Last Upload") { Text(upload, format: .dateTime.month().day().hour().minute()) }
                    }
                    if let download = status.lastDownload {
                        LabeledContent("Last Download") { Text(download, format: .dateTime.month().day().hour().minute()) }
                    }
                    Button("Check iCloud Account") { Task { await status.refreshAccount() } }
                        .disabled(status.checkingAccount)
                }
                HonbakoSourceSetupRecoverySection(syncEnabled: syncEnabled && allowed)
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("iCloud Sync")
        .navigationBarTitleDisplayMode(.inline)
        .honbakoTint()
        .sheet(isPresented: $showingPro) { HonbakoProView(feature: .cloudProgress) }
        .task { status.start(); await status.refreshAccount() }
        .onChange(of: syncEnabled) { _, enabled in
            NotificationCenter.default.post(name: .init(Choices.syncsWithICloud.key), object: enabled)
        }
    }

    private var message: String {
        if !allowed { return String(localized: "iCloud Sync comes with Honbako Pro.") }
        if !syncEnabled {
            return status.enabledAtLaunch ? String(localized: "Reopen Honbako to turn off automatic sync.")
                : String(localized: "iCloud Sync Off")
        }
        if !status.configured { return String(localized: "iCloud is unavailable in this build.") }
        if status.checkingAccount { return String(localized: "Checking iCloud…") }
        if !status.enabledAtLaunch { return String(localized: "Reopen Honbako to enable automatic sync.") }
        switch status.accountStatus {
        case .available:
            return status.activeEvents.isEmpty ? String(localized: "Automatic Sync On") : String(localized: "Syncing…")
        case .noAccount: return String(localized: "Sign in to iCloud in Settings.")
        case .restricted: return String(localized: "iCloud access is restricted on this device.")
        default: return String(localized: "Waiting for iCloud. Your reading is saved on this device.")
        }
    }
}
