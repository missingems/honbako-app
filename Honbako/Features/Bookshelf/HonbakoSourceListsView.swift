import SwiftUI

struct HonbakoSourceListsView: View {
    var runtime = HonbakoExtensionsHelp.Runtime.current
    @State private var loading = false
    @State private var adding = false
    @State private var showsHelp = false
    @State private var serverStores: [ServerStore] = []
    @State private var addedServerStore: ServerStore?
    @State private var copied: String?
    @State private var refreshing: Set<String> = []
    @State private var refreshError: String?
    #if HONBAKO_JAVA_EXTENSIONS
    @AppStorage(JavaExtensionPolicy.showsAdultKey) private var showsAdult = false
    @State private var confirmingAdult = false
    @State private var deviceRepositories: [JavaExtensionRepositories.Repository] = []
    @State private var addedDeviceRepository: JavaExtensionRepositories.Repository?
    var fixedDeviceRepositories: [JavaExtensionRepositories.Repository]?
    #else
    private let deviceRepositories: [Never] = []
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
                if runtime != .personalServer {
                    HonbakoAdultExtensionsSection(showsAdult: showsAdult, confirming: $confirmingAdult)
                }
                #endif
                if serverStores.isEmpty && deviceRepositories.isEmpty && !loading {
                    ContentUnavailableView {
                        Label("No Repositories", systemImage: "puzzlepiece.extension")
                    } description: {
                        Text("A repository is a list of extensions, shared as a link. Add one to install extensions.")
                    } actions: {
                        Button("Add Repository") { adding = true }
                            .accessibilityIdentifier("Honbako.Repositories.AddEmpty")
                    }
                }
                #if HONBAKO_JAVA_EXTENSIONS
                if !deviceRepositories.isEmpty {
                    Section {
                        ForEach(deviceRepositories) { repository in
                            let link = repository.indexURL.absoluteString
                            rowActions(NavigationLink { HonbakoDeviceExtensionsView(repository: repository) } label: {
                                row(name: repository.name, link: link,
                                    refresh: { await refresh(repository) },
                                    remove: { remove(repository) })
                            }, link: link, refresh: { await refresh(repository) }, remove: { remove(repository) })
                            .accessibilityIdentifier("Honbako.Repositories.\(repository.name)")
                        }
                    } header: { Text("On This Device") }
                    footer: {
                        Text("These extensions run on this device. Removing a repository keeps the extensions you installed from it.")
                    }
                }
                #endif
                if !serverStores.isEmpty {
                    Section {
                        ForEach(serverStores, id: \.self) { item in
                            rowActions(NavigationLink { serverExtensions(item) } label: {
                                row(name: item.store.name, link: item.store.indexUrl, server: item.serverName,
                                    refresh: { await reload() },
                                    remove: { Task { await remove(item) } })
                            }, link: item.store.indexUrl, refresh: { await reload() }, remove: { Task { await remove(item) } })
                        }
                    } header: { Text("On Personal Server") }
                    footer: { Text("These extensions run on your Personal Server. Installed ones appear as sources in Search.") }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("Repositories")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Add Repository", systemImage: "plus") { adding = true }
                    .accessibilityIdentifier("Honbako.Extensions.AddRepository")
                Button { showsHelp = true } label: { Label("Help", systemImage: "questionmark.circle") }
                    .accessibilityIdentifier("Honbako.Repositories.Help")
            }
        }
        .navigationDestination(isPresented: $showsHelp) { HonbakoExtensionsHelpView(runtime: runtime) }
        #if HONBAKO_JAVA_EXTENSIONS
        .honbakoAdultExtensionsConfirmation($confirmingAdult)
        #endif
        .alert("Couldn’t Refresh Repository", isPresented: Binding(get: { refreshError != nil }, set: { if !$0 { refreshError = nil } })) {
            Button("general.ok") {}
        } message: { Text(refreshError ?? "") }
        .sensoryFeedback(.success, trigger: copied) { _, new in new != nil }
        .sheet(isPresented: $adding) {
            #if HONBAKO_JAVA_EXTENSIONS
            HonbakoAddSourceListView(didAddToServer: addedToServer, didAddToDevice: { repository in
                await reload()
                addedDeviceRepository = repository
            })
            #else
            HonbakoAddSourceListView(didAddToServer: addedToServer)
            #endif
        }
        .navigationDestination(item: $addedServerStore) { serverExtensions($0) }
        #if HONBAKO_JAVA_EXTENSIONS
        .navigationDestination(item: $addedDeviceRepository) { HonbakoDeviceExtensionsView(repository: $0) }
        #endif
        .task { await reload() }
    }

    private func row(name: String, link: String, server: String? = nil,
                     refresh: @escaping () async -> Void, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).lineLimit(1)
                Text(Self.shortLink(link))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                if let server {
                    Text(server).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            if refreshing.contains(link) {
                ProgressView()
            } else {
                Button { copy(link) } label: {
                    Label("Copy Link", systemImage: copied == link ? "checkmark" : "doc.on.doc")
                        .labelStyle(.iconOnly)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("Honbako.Repositories.Copy")
                .accessibilityHidden(true)
            }
            Menu {
                actions(link: link, refresh: refresh, remove: remove)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("Honbako.Repositories.More")
            .accessibilityHidden(true)
        }
    }

    private func rowActions<Row: View>(_ row: Row, link: String, refresh: @escaping () async -> Void,
                                       remove: @escaping () -> Void) -> some View {
        row
            .contextMenu { actions(link: link, refresh: refresh, remove: remove) }
            .accessibilityAction(named: "Copy Link") { copy(link) }
            .accessibilityAction(named: "Refresh") { Task { await refresh() } }
            .accessibilityAction(named: "Remove", remove)
            .swipeActions {
                Button("Remove", role: .destructive, action: remove)
                    .tint(.red)
                Button("Copy Link", systemImage: "doc.on.doc") { copy(link) }
                    .honbakoTint()
            }
    }

    @ViewBuilder private func actions(link: String, refresh: @escaping () async -> Void, remove: @escaping () -> Void) -> some View {
        Button("Copy Link", systemImage: "doc.on.doc") { copy(link) }
        Button("Refresh", systemImage: "arrow.clockwise") {
            Task {
                refreshing.insert(link)
                await refresh()
                refreshing.remove(link)
            }
        }
        Divider()
        Button("Remove", systemImage: "trash", role: .destructive, action: remove)
    }

    static func shortLink(_ link: String) -> String {
        guard let components = URLComponents(string: link), let host = components.host else { return link }
        return host + components.path
    }

    private func copy(_ link: String) {
        UIPasteboard.general.string = link
        copied = link
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copied == link { copied = nil }
        }
    }

    #if HONBAKO_JAVA_EXTENSIONS
    private func refresh(_ repository: JavaExtensionRepositories.Repository) async {
        do { _ = try await JavaExtensionRepositories.offers(in: repository) }
        catch { refreshError = error.honbakoDescription() }
        await reload()
    }

    private func remove(_ repository: JavaExtensionRepositories.Repository) {
        JavaExtensionRepositories.remove(repository)
        Task { await reload() }
    }
    #endif

    private func remove(_ item: ServerStore) async {
        try? await SuwayomiExtensionStore(server: item.server).removeStore(item.store)
        await reload()
    }

    private func addedToServer(_ server: String, _ store: SuwayomiExtensionStore.Store) async {
        await reload()
        addedServerStore = serverStores.first { $0.server == server && $0.store == store }
    }

    private func reload() async {
        loading = true
        defer { loading = false }
        #if HONBAKO_JAVA_EXTENSIONS
        deviceRepositories = fixedDeviceRepositories ?? (runtime != .personalServer ? JavaExtensionRepositories.all() : [])
        #endif
        var stores: [ServerStore] = []
        for server in await SuwayomiExtensionStore.servers() {
            for store in (try? await SuwayomiExtensionStore(server: server.key).stores()) ?? [] {
                stores.append(.init(server: server.key, serverName: server.name, store: store))
            }
        }
        serverStores = stores
    }

    private func serverExtensions(_ item: ServerStore) -> some View {
        HonbakoServerExtensionsView(server: item.server, title: item.store.name, store: item.store)
    }
}
