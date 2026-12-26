#if HONBAKO_EXTERNAL_SOURCES
import SwiftUI

struct HonbakoExtensionsView: View {
    var runtime = HonbakoExtensionsHelp.Runtime.current
    @State private var repositoryCount: Int?
    @State private var adding = false
    @State private var showsHelp = false
    @State private var serverStore: HonbakoSourceListsView.ServerStore?
    #if HONBAKO_JAVA_EXTENSIONS
    @State private var deviceRepository: JavaExtensionRepositories.Repository?
    @State private var hasDeviceExtensions = false
    @State private var updating = HonbakoExtensionUpdating()
    #endif

    var body: some View {
        List {
            Group {
                #if HONBAKO_JAVA_EXTENSIONS
                HonbakoSyncedExtensionsSection()
                if hasDeviceExtensions { HonbakoExtensionUpdatesSection(updating: updating) }
                #endif
                Section {
                    NavigationLink {
                        HonbakoSourceListsView()
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Repositories")
                                if let repositoryCount {
                                    Text(repositoryCount == 0 ? String(localized: "No repositories")
                                        : repositoryCount == 1 ? String(localized: "1 repository")
                                        : String(localized: "\(repositoryCount) repositories"))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                        } icon: { Image(systemName: "puzzlepiece.extension") }
                    }
                    .accessibilityIdentifier("Honbako.Extensions.Repositories")
                    Button("Add Repository", systemImage: "plus") { adding = true }
                        .accessibilityIdentifier("Honbako.Extensions.AddRepository")
                }

                Section {
                    Button { showsHelp = true } label: {
                        Label("Extensions Help", systemImage: "questionmark.circle")
                    }
                    .accessibilityIdentifier("Honbako.Extensions.HelpRow")
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showsHelp = true } label: { Label("Help", systemImage: "questionmark.circle") }
                    .accessibilityIdentifier("Honbako.Extensions.Help")
            }
        }
        .navigationDestination(isPresented: $showsHelp) { HonbakoExtensionsHelpView(runtime: runtime) }
        .sheet(isPresented: $adding) {
            #if HONBAKO_JAVA_EXTENSIONS
            HonbakoAddSourceListView(didAddToServer: addedToServer, didAddToDevice: { repository in
                await reload()
                deviceRepository = repository
            })
            #else
            HonbakoAddSourceListView(didAddToServer: addedToServer)
            #endif
        }
        .navigationDestination(item: $serverStore) {
            HonbakoServerExtensionsView(server: $0.server, title: $0.store.name, store: $0.store)
        }
        #if HONBAKO_JAVA_EXTENSIONS
        .navigationDestination(item: $deviceRepository) { HonbakoDeviceExtensionsView(repository: $0) }
        #endif
        .task {
            await reload()
            #if HONBAKO_JAVA_EXTENSIONS
            await JavaExtensionUpdates.shared.check(olderThan: 10 * 60)
            #endif
        }
        #if HONBAKO_JAVA_EXTENSIONS
        .honbakoExtensionUpdating(updating)
        .refreshable { await JavaExtensionUpdates.shared.check(olderThan: 0) }
        #endif
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in
            Task { await reload() }
        }
    }

    private func addedToServer(_ server: String, _ store: SuwayomiExtensionStore.Store) async {
        await reload()
        let name = await SuwayomiExtensionStore.servers().first { $0.key == server }?.name ?? ""
        serverStore = .init(server: server, serverName: name, store: store)
    }

    private func reload() async {
        #if HONBAKO_JAVA_EXTENSIONS
        var count = runtime != .personalServer ? JavaExtensionRepositories.all().count : 0
        hasDeviceExtensions = !JavaExtensionUpdates.shared.updates.isEmpty
            || runtime != .personalServer && !JavaExtensionLibrary.installed().isEmpty
        #else
        var count = 0
        #endif
        for server in await SuwayomiExtensionStore.servers() {
            count += (try? await SuwayomiExtensionStore(server: server.key).stores())?.count ?? 0
        }
        repositoryCount = count
    }
}
#endif
