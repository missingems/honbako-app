import SwiftUI

struct HonbakoExtensionsView: View {
    var runtime = HonbakoExtensionsHelp.Runtime.current
    @State var query = ""
    @State private var adding = false
    @State private var showsHelp = false
    @State private var loaded = false
    @State private var serverStores: [ServerStore] = []
    @State private var openedStore: ServerStore?
    @Environment(\.horizontalSizeClass) private var widthClass
    #if HONBAKO_JAVA_EXTENSIONS
    @AppStorage(JavaExtensionPolicy.showsAdultKey) private var showsAdult = false
    @State private var confirmingAdult = false
    @State private var updating = HonbakoExtensionUpdating()
    @State var device = HonbakoDeviceExtensions()
    @ObservedObject private var updates = JavaExtensionUpdates.shared
    #endif

    struct ServerStore: Hashable {
        let server: String
        let serverName: String
        let store: SuwayomiExtensionStore.Store
    }

    var body: some View {
        List {
            Group {
                #if HONBAKO_JAVA_EXTENSIONS
                if query.isEmpty {
                    HonbakoSyncedExtensionsSection()
                    if !updates.updates.isEmpty { HonbakoExtensionUpdatesSection(updating: updating) }
                }
                #endif
                if query.isEmpty { repositories }
                #if HONBAKO_JAVA_EXTENSIONS
                if runtime != .personalServer {
                    let hidesMatches = device.hidesMatches(query, showsAdult: showsAdult)
                    if query.isEmpty || hidesMatches {
                        HonbakoAdultExtensionsSection(showsAdult: showsAdult, hidesMatches: hidesMatches, confirming: $confirmingAdult,
                                                      updating: query.isEmpty && !device.installed.isEmpty ? updating : nil)
                    }
                    HonbakoDeviceExtensionsSections(extensions: device, query: query, showsAdult: showsAdult,
                                                    updatedAbove: query.isEmpty ? Set(updates.updates.map(\.packageName)) : [])
                }
                #endif
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        #if HONBAKO_JAVA_EXTENSIONS
        .searchable(text: $query, placement: widthClass == .regular ? .automatic : .navigationBarDrawer(displayMode: .always),
                    prompt: "Find an extension")
        #endif
        .honbakoPageTitle(Text("Extensions"))
        .toolbar {
            if hasSomethingToRemove {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
                HonbakoToolbarGap()
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Add Repository", systemImage: "plus") { adding = true }
                    .accessibilityIdentifier("Honbako.Extensions.AddRepository")
                Button { showsHelp = true } label: { Label("Help", systemImage: "questionmark.circle") }
                    .accessibilityIdentifier("Honbako.Extensions.Help")
            }
        }
        .navigationDestination(isPresented: $showsHelp) { HonbakoExtensionsHelpView(runtime: runtime) }
        .navigationDestination(item: $openedStore) { serverExtensions($0) }
        .sheet(isPresented: $adding) {
            #if HONBAKO_JAVA_EXTENSIONS
            HonbakoAddSourceListView(didAddToServer: addedToServer, didAddToDevice: { _ in await reload() })
            #else
            HonbakoAddSourceListView(didAddToServer: addedToServer)
            #endif
        }
        .task { await reload() }
        #if HONBAKO_JAVA_EXTENSIONS
        .task { await JavaExtensionUpdates.shared.check(olderThan: 10 * 60) }
        .honbakoAdultExtensionsConfirmation($confirmingAdult)
        .honbakoExtensionUpdating(updating)
        .modifier(HonbakoDeviceExtensionsHost(extensions: device))
        #endif
        .refreshable {
            await reload(readingAgain: true)
            #if HONBAKO_JAVA_EXTENSIONS
            await JavaExtensionUpdates.shared.check(olderThan: 0)
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in Task { await reload() } }
    }

    private var hasSomethingToRemove: Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        if !device.installed.isEmpty { return true }
        #endif
        return hasDeviceRepositories || !serverStores.isEmpty
    }

    private var hasDeviceRepositories: Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        !device.repositories.isEmpty
        #else
        false
        #endif
    }

    @ViewBuilder private var repositories: some View {
        if serverStores.isEmpty, !hasDeviceRepositories {
            if loaded {
                ContentUnavailableView {
                    Label("No Repositories", systemImage: "puzzlepiece.extension")
                } description: {
                    Text("A repository is a list of extensions, shared as a link. Add one to install extensions.")
                } actions: {
                    Button("Add Repository") { adding = true }
                        .accessibilityIdentifier("Honbako.Repositories.AddEmpty")
                }
            }
        }
        #if HONBAKO_JAVA_EXTENSIONS
        if hasDeviceRepositories {
            Section("Repositories") {
                ForEach(device.repositories) { repository in
                    HonbakoRepositoryRow(name: repository.name, link: repository.indexURL.absoluteString,
                                         problem: device.problems[repository.id],
                                         refresh: { await device.read(repository) },
                                         remove: { device.remove(repository) })
                }
                .onDelete { $0.map { device.repositories[$0] }.forEach(device.remove) }
            }
        }
        #endif
        if !serverStores.isEmpty {
            Section {
                ForEach(serverStores, id: \.self) { item in
                    NavigationLink { serverExtensions(item) } label: {
                        HonbakoRepositoryRow(name: item.store.name, link: item.store.indexUrl, server: item.serverName,
                                             refresh: { await reload() }, remove: { Task { await remove(item) } })
                    }
                }
                .onDelete { offsets in
                    let going = offsets.map { serverStores[$0] }
                    Task { for item in going { await remove(item) } }
                }
            } header: { Text("On Personal Server") }
            footer: { Text("These extensions run on your Personal Server. Installed ones appear as sources in Search.") }
        }
    }

    private func remove(_ item: ServerStore) async {
        try? await SuwayomiExtensionStore(server: item.server).removeStore(item.store)
        await reload()
    }

    private func addedToServer(_ server: String, _ store: SuwayomiExtensionStore.Store) async {
        await reload()
        openedStore = serverStores.first { $0.server == server && $0.store == store }
    }

    private func reload(readingAgain: Bool = false) async {
        #if HONBAKO_JAVA_EXTENSIONS
        if runtime != .personalServer { await device.reload(readingAgain: readingAgain) }
        #endif
        var stores: [ServerStore] = []
        for server in await SuwayomiExtensionStore.servers() {
            for store in (try? await SuwayomiExtensionStore(server: server.key).stores()) ?? [] {
                stores.append(.init(server: server.key, serverName: server.name, store: store))
            }
        }
        serverStores = stores
        loaded = true
    }

    private func serverExtensions(_ item: ServerStore) -> some View {
        HonbakoServerExtensionsView(server: item.server, title: item.store.name, store: item.store)
    }
}
