import SwiftUI

struct HonbakoPersonalServerView: View {
    var closesWhenAdded = false
    @Environment(\.dismiss) private var dismiss
    @State private var servers: [SourceList.Entry]?
    @StateObject private var states = HonbakoServerStates()
    @ObservedObject private var sync = ServerSyncStatus.shared
    @State private var adds = false
    @State private var removing: SourceList.Entry?

    var body: some View {
        Group {
            if let servers, !servers.isEmpty {
                list(of: servers)
            } else if servers != nil {
                HonbakoServerForm(isFirst: true, added: added)
            } else {
                Color.clear.honbakoPaperListBackground()
            }
        }
        .honbakoPageTitle(Text("Personal Server"))
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in Task { await reload() } }
    }

    private func list(of servers: [SourceList.Entry]) -> some View {
        List {
            Section {
                ForEach(servers, id: \.key) { server in
                    NavigationLink { HonbakoServerPageView(server: server.key) } label: { row(server) }
                        .honbakoOffersRemoval { removing = server }
                        .accessibilityIdentifier("Honbako.Server.\(server.key)")
                }
                .onDelete { removing = $0.first.map { servers[$0] } }
                Button { adds = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus").frame(width: 36).accessibilityHidden(true)
                        Text("Add Server")
                    }
                }
                .accessibilityIdentifier("Honbako.Server.Add")
            }
            .honbakoPaperRows()
            HonbakoServerExtensionsRow()
        }
        .honbakoPaperListBackground()
        .navigationDestination(isPresented: $adds) {
            HonbakoServerForm(added: added).honbakoPageTitle(Text("Add Server"))
        }
        .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
        .honbakoAsksToRemoveServer($removing)
        .refreshable { await states.ask(servers.map(\.key)) }
        .task(id: servers.map(\.key)) { await states.ask(servers.map(\.key)) }
    }

    private func row(_ server: SourceList.Entry) -> some View {
        HStack(spacing: 12) {
            SourceBadge(source: server.key, picture: server.picture, side: 36).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: server.name)
                Group {
                    if server.isOff {
                        Text("Off")
                    } else if let problem = states[server.key].problem {
                        Text(problem).foregroundStyle(.red)
                    } else if OwnServer.sharesPlaces(server.key), let last = sync.lastAnswer[server.key] {
                        Text("Synced \(HonbakoServerPageView.time(last))")
                    } else {
                        Text(verbatim: ServerAccount(key: server.key).host)
                    }
                }
                .font(.subheadline).honbakoPaperInk()
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func added() {
        if closesWhenAdded { dismiss() } else { adds = false }
    }

    private func reload() async {
        servers = await SourceList.shared.entries(withExtensions: false).filter { OwnServer(source: $0.key) != nil }
    }
}

struct HonbakoServerExtensionsRow: View {
    var body: some View {
        #if HONBAKO_EXTERNAL_SOURCES
        if HonbakoExtensionsHelp.Runtime.current != .device {
            Section {
                NavigationLink { HonbakoExtensionsView() } label: { Label("Extensions", systemImage: "puzzlepiece.extension") }
                    .accessibilityIdentifier("Honbako.Settings.Extensions")
            } header: { Text("Suwayomi Extensions") } footer: { Text("Add extension repositories and install their extensions.") }
            .honbakoPaperRows()
        }
        #endif
    }
}

extension View {
    func honbakoOffersRemoval(_ remove: @escaping () -> Void) -> some View {
        swipeActions { Button("Remove", systemImage: "trash", action: remove).tint(.red) }
            .contextMenu { Button("Remove", systemImage: "trash", role: .destructive, action: remove) }
    }

    func honbakoAsksToRemoveServer(_ server: Binding<SourceList.Entry?>, removed: @escaping () -> Void = {}) -> some View {
        alert(server.wrappedValue.map { String(localized: "Remove \($0.name)?") } ?? "",
              isPresented: Binding(get: { server.wrappedValue != nil }, set: { if !$0 { server.wrappedValue = nil } }),
              presenting: server.wrappedValue) { chosen in
            Button("Remove Server", role: .destructive) {
                Task {
                    await SourceList.shared.remove(chosen.key)
                    removed()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Its books stay in your library. To read them, connect the server again.") }
    }
}
