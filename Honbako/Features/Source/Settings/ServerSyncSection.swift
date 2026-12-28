import SwiftUI

struct ServerSyncSection: View {
    let server: String
    @ObservedObject private var status = ServerSyncStatus.shared
    @AppStorage private var isOff: Bool
    @State private var hasBooks = true

    init(server: String) {
        self.server = server
        _isOff = AppStorage(wrappedValue: false, OwnServer.switchKey(of: server))
    }

    private var isBusy: Bool { status.isBusy.contains(server) }

    var body: some View {
        Section {
            Toggle("Sync Reading Progress", isOn: Binding { !isOff } set: { isOn in
                isOff = !isOn
                if isOn { sync() }
            })
            .accessibilityIdentifier("Honbako.Server.Sync")
            .task { hasBooks = await ServerPlaces.hasBooks(from: server) }
            if !isOff, hasBooks {
                Button(action: sync) {
                    HStack {
                        Text(isBusy ? "Syncing…" : "Sync Now")
                        Spacer()
                        if isBusy {
                            ProgressView()
                        } else if let last = status.lastAnswer[server] {
                            Text("Synced \(HonbakoServerPageView.time(last))").foregroundStyle(HonbakoPaperInk.secondary)
                        }
                    }
                }
                .disabled(isBusy)
                .accessibilityIdentifier("Honbako.Server.SyncNow")
            }
        } header: {
            Text("Reading Progress")
        } footer: {
            if !isOff, let problem = status.problems[server] {
                Text(problem).honbakoPaperInk()
            } else if !hasBooks {
                Text("Add books from this server to your library to sync them.").honbakoPaperInk()
            } else {
                Text("Books in your library open where you stopped reading, on every device that uses this server.").honbakoPaperInk()
            }
        }
    }

    private func sync() { Task { await status.sync(server) } }
}
