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
                if let last = status.lastAnswer[server] {
                    LabeledContent("Last Synced") {
                        Text(last, format: .dateTime.month().day().hour().minute()).honbakoPaperInk()
                    }
                }
                Button(action: sync) {
                    HStack {
                        Text("Sync Now")
                        Spacer()
                        if isBusy { ProgressView() }
                    }
                }
                .disabled(isBusy)
                .accessibilityIdentifier("Honbako.Server.SyncNow")
            }
        } footer: {
            if !isOff, let problem = status.problems[server] {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else if !hasBooks {
                Text("Add books from this server to your library to sync them.").honbakoPaperInk()
            } else {
                Text("Books in your library open where you stopped reading, on every device that uses this server.").honbakoPaperInk()
            }
        }
    }

    private func sync() { Task { await status.sync(server) } }
}
