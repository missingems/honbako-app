import SwiftUI

struct HonbakoReadingSettingsView: View {
    @AppStorage(ReadingMode.preferenceKey) private var defaultReadingMode = "auto"
    @AppStorage(HonbakoAppearance.storageKey) private var appearance = HonbakoAppearance.system.rawValue
    @AppStorage(HonbakoCoverDisplayPreferences.showCoverKey) private var showMangaCover = false
    @State private var requestedPro: HonbakoProFeature?
    @ObservedObject private var pro = HonbakoProStore.shared
    @ObservedObject private var remote = HonbakoRemoteHost.shared

    var body: some View {
        List {
            Group {
                Section {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(HonbakoAppearance.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .onChange(of: appearance) { HonbakoAppearance.applyToAll() }
                    .accessibilityIdentifier("Honbako.Settings.Appearance")
                }

                Section {
                    Picker(NSLocalizedString("reader.usualDirection"), selection: $defaultReadingMode) {
                        Text(NSLocalizedString("general.automatic")).tag("auto")
                        Text(NSLocalizedString("reader.mode.leftToRight")).tag("ltr")
                        Text(NSLocalizedString("reader.mode.rightToLeft")).tag("rtl")
                    }
                    .onChange(of: defaultReadingMode) {
                        NotificationCenter.default.post(name: .readerReadingMode, object: nil)
                    }
                    .accessibilityIdentifier("Honbako.Settings.DefaultReadingMode")
                    if HonbakoDeviceModel.isPhoneDuo {
                        Toggle("Show Manga Cover", isOn: Binding(get: { showMangaCover && pro.hasPro }, set: { enabled in
                            if enabled && !pro.hasPro { requestedPro = .coverDisplay }
                            else {
                                showMangaCover = enabled
                                if enabled { HonbakoSharpeningModel.shared.fetch() }
                            }
                        }))
                            .accessibilityIdentifier("Honbako.Settings.ShowMangaCover")
                    }
                } footer: {
                    if HonbakoDeviceModel.isPhoneDuo {
                        Text("Shows the cover on the outer display while you read. This uses the camera; no photos or video are recorded or saved. Each manga can override this in its Cover Mode menu.")
                    }
                }

                if HonbakoRemoteHost.isOffered {
                    Section {
                        Toggle(NSLocalizedString("reader.watchTurns"), isOn: Binding(get: { remote.isOn }, set: { remote.turn(on: $0) }))
                            .accessibilityIdentifier("Honbako.Settings.Remote")
                        if let failure = remote.failure { Text(failure).foregroundStyle(.secondary) }
                        if !remote.known.isEmpty { Button("Forget Allowed iPhones", role: .destructive) { remote.forgetAll() } }
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text("Appearance and Reading"))
        .sheet(item: $requestedPro) { HonbakoProView(feature: $0) }
    }
}

struct HonbakoSearchSourcesView: View {
    @State private var sources: [SourceList.Entry] = []
    @State private var changing: Set<String> = []
    @State private var errorMessage: String?
    @State private var importsFile = false
    @State private var preparingLocalImport = false
    @State private var uninstalling: SourceList.Entry?

    var body: some View {
        List {
            Group {
                Section {
                    ForEach(sources, id: \.key) { source in
                        sourceRow(source)
                        .disabled(changing.contains(source.key))
                        .swipeActions {
                            if canUninstall(source) {
                                Button("Uninstall", systemImage: "trash", role: .destructive) { uninstalling = source }
                                    .tint(.red)
                            }
                        }
                        .contextMenu {
                            if canUninstall(source) {
                                Button("Uninstall", systemImage: "trash", role: .destructive) { uninstalling = source }
                            }
                        }
                        .deleteDisabled(!canUninstall(source))
                        .accessibilityIdentifier("Honbako.Settings.Source.\(source.key)")
                    }
                    .onDelete { uninstalling = $0.first.map { sources[$0] } }
                } footer: { Text("Search looks only in the sources turned on here.") }

                Section {
                    Button { importsFile = true } label: {
                        HStack {
                            Label("Import from Files", systemImage: "folder")
                            Spacer()
                            if preparingLocalImport {
                                ProgressView().accessibilityLabel("Loading")
                            }
                        }
                    }
                    .disabled(preparingLocalImport)
                    .accessibilityIdentifier("Honbako.Settings.ImportFromFiles")
                } footer: { Text("Import adds CBZ, ZIP and EPUB files from the Files app.") }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text("Search Sources"))
        .toolbar { if sources.contains(where: canUninstall) { ToolbarItem(placement: .topBarTrailing) { EditButton() } } }
        .honbakoFileImport(isRequested: $importsFile, isPreparing: $preparingLocalImport)
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .sourceArrived)) { _ in Task { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesChanged)) { _ in Task { await reload() } }
        .confirmationDialog(uninstalling.map { String(localized: "Uninstall \($0.name)?") } ?? "",
                            isPresented: Binding(get: { uninstalling != nil }, set: { if !$0 { uninstalling = nil } }),
                            titleVisibility: .visible, presenting: uninstalling) { source in
            Button("Uninstall", role: .destructive) { uninstall(source) }
        } message: { source in
            #if HONBAKO_JAVA_EXTENSIONS
            if JavaExtensionSources.isJavaKey(source.key) {
                Text("This uninstalls the extension, with every language it provides. Books you saved from it stay in your library.")
            } else {
                Text("It’s removed from Search. Books you saved from it stay in your library.")
            }
            #else
            Text("It’s removed from Search. Books you saved from it stay in your library.")
            #endif
        }
        .alert("Source Unavailable", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("general.ok", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
    }

    private func reload() async {
        await HonbakoCatalogBootstrap.shared.prepare()
        sources = await SourceList.shared.entries()
    }

    @ViewBuilder private func sourceRow(_ source: SourceList.Entry) -> some View {
        if SourceKey.isExtension(source.key) {
            sourceLabel(source)
        } else {
            Toggle(isOn: Binding(
                get: { !source.isOff },
                set: { enabled in change(source, enabled: enabled) }
            )) { sourceLabel(source) }
        }
    }

    private func sourceLabel(_ source: SourceList.Entry) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name)
                if source.key != FilesSource.key {
                    Text(source.languages.map(SourceLanguage.displayName).joined(separator: ", "))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        } icon: {
            if SourceKey.isExtension(source.key), let icon = source.picture {
                SourceBadge(source: source.key, picture: icon, side: 28)
            } else {
                Image(systemName: Self.symbol(for: source.key))
            }
        }
    }

    static func symbol(for key: String) -> String {
        if key == FilesSource.key { return "folder" }
        return SourceKey.isExtension(key) ? "puzzlepiece.extension" : "externaldrive"
    }

    private func canUninstall(_ source: SourceList.Entry) -> Bool {
        source.key != FilesSource.key && !changing.contains(source.key)
    }

    private func uninstall(_ source: SourceList.Entry) {
        guard changing.insert(source.key).inserted else { return }
        Task {
            await SourceList.shared.remove(source.key)
            await reload()
            changing.remove(source.key)
        }
    }

    private func change(_ source: SourceList.Entry, enabled: Bool) {
        guard changing.insert(source.key).inserted else { return }
        Task {
            if enabled {
                await SourceList.shared.turn(source.key, on: true)
                if await SourceList.shared.source(source.key) == nil {
                    await SourceList.shared.turn(source.key, on: false)
                    errorMessage = String(localized: "This source couldn’t be enabled. Import a current version and try again.")
                }
            } else { await SourceList.shared.turn(source.key, on: false) }
            await reload()
            changing.remove(source.key)
        }
    }
}

struct HonbakoAboutView: View {
    var body: some View {
        List {
            Group {
                Section {
                    if !HonbakoChangelog.all().isEmpty {
                        NavigationLink { HonbakoWhatsNewListView() } label: {
                            Label("What’s New", systemImage: "sparkles")
                        }
                        .accessibilityIdentifier("Honbako.Settings.WhatsNew")
                    }
                }
                HonbakoContactSection()
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .honbakoPageTitle(Text("About"))
    }
}
