import SwiftUI

struct HonbakoSourceSetupRecoverySection: View {
    @State private var sync = HonbakoSourceSetupSync.shared
    @State private var connection: HonbakoSourceSetupRecord?
    let syncEnabled: Bool
    private var servers: [HonbakoSourceSetupRecovery] { HonbakoSourceSetupRecovery.rows(sync.missing, extensions: false) }
    private var extensions: [HonbakoSourceSetupRecovery] { HonbakoSourceSetupRecovery.rows(sync.missing, extensions: true) }

    var body: some View {
        Group {
            if syncEnabled {
                Section {
                    if sync.isChecking {
                        Label { Text("Checking…") } icon: { ProgressView() }
                    }
                    if servers.isEmpty {
                        Label(sync.cloudAvailable ? "Server addresses are synced" : "Waiting for iCloud", systemImage: "externaldrive.badge.icloud")
                    }
                    ForEach(servers) { item in
                        HonbakoSourceSetupRecoveryRow(item: item)
                    }
                    if !servers.isEmpty {
                        NavigationLink("Personal Server") { HonbakoPersonalServerView() }
                    }
                    if let message = sync.lastError { Text(message).foregroundStyle(.secondary) }
                    Button("Check Again", systemImage: "arrow.clockwise") { Task { await sync.refresh() } }
                        .disabled(sync.isChecking)
                        .accessibilityIdentifier("Honbako.iCloud.CheckSourceSetup")
                } header: {
                    Text("Personal Server Addresses")
                } footer: {
                    Text("Server addresses and names sync. Passwords and sign-in tokens do not, so sign in once on each device.")
                }
                #if HONBAKO_EXTERNAL_SOURCES
                if !extensions.isEmpty {
                    Section("Extensions") {
                        ForEach(extensions) { item in
                            HonbakoSourceSetupRecoveryRow(item: item)
                        }
                        NavigationLink("Repositories") { HonbakoSourceListsView() }
                    }
                }
                #endif
                #if HONBAKO_JAVA_EXTENSIONS
                HonbakoSyncedExtensionsSection()
                #endif
                if !sync.personalServers.isEmpty {
                    Section {
                        ForEach(sync.personalServers) { record in
                            Button { connection = record } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.name)
                                    Text(record.serverURL.flatMap { URL(string: $0)?.host } ?? record.kind.rawValue.capitalized)
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: { Text("Personal Servers") }
                    footer: { Text("Tap a server to sign in on this device.") }
                }
            }
        }
        .task { sync.start(); await sync.refresh() }
        .sheet(item: $connection) { record in HonbakoSourceReconnectView(sourceID: record.id) }
    }
}
