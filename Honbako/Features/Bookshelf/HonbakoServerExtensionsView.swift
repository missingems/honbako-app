import SwiftUI

struct HonbakoServerExtensionsView: View {
    let server: String
    let title: String
    var store: SuwayomiExtensionStore.Store?
    @State private var extensions: [SuwayomiExtensionStore.Extension] = []
    @State private var working: Set<String> = []
    @State private var query = ""
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var changeError: String?

    private var service: SuwayomiExtensionStore { .init(server: server) }

    private var shown: [SuwayomiExtensionStore.Extension] {
        extensions.filter { item in
            (store == nil || item.extensionStore?.indexUrl == store?.indexUrl)
                && (query.isEmpty || item.name.localizedStandardContains(query))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var groups: [(language: String, extensions: [SuwayomiExtensionStore.Extension])] {
        let preferred = (Locale.preferredLanguages + ["en", "all"]).map(SourceLanguage.normalized)
        let available = shown.filter { !$0.isInstalled && !$0.isObsolete }
        let grouped = Dictionary(grouping: available) { SourceLanguage.normalized($0.lang == "all" ? "multi" : $0.lang) }
        return grouped.keys.sorted { lhs, rhs in
            let left = preferred.firstIndex(of: lhs) ?? .max, right = preferred.firstIndex(of: rhs) ?? .max
            if left != right { return left < right }
            return SourceLanguage.displayName(for: lhs).localizedStandardCompare(SourceLanguage.displayName(for: rhs)) == .orderedAscending
        }.map { (SourceLanguage.displayName(for: $0), grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            Group {
                if let errorMessage {
                    ContentUnavailableView {
                        Label("Server Unavailable", systemImage: "server.rack")
                    } description: { Text(errorMessage) }
                    actions: { Button("Try Again") { Task { await reload() } } }
                } else if !loaded {
                    ProgressView().frame(maxWidth: .infinity)
                } else if shown.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("No extensions", systemImage: "puzzlepiece.extension",
                            description: Text("This repository has no extensions your server can install."))
                    } else { ContentUnavailableView.search(text: query) }
                } else {
                    let installed = shown.filter(\.isInstalled)
                    if !installed.isEmpty {
                        Section {
                            ForEach(installed) { row($0) }
                                .onDelete { $0.map { installed[$0] }.forEach { change(.uninstall, $0) } }
                        } header: { Text("Installed") }
                        footer: { Text("Installed extensions appear as sources in Search.") }
                    }
                    ForEach(groups, id: \.language) { group in
                        Section(group.language) { ForEach(group.extensions) { row($0) } }
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .searchable(text: $query, prompt: "Find an extension")
        .toolbar { if extensions.contains(where: \.isInstalled) { ToolbarItem(placement: .topBarTrailing) { EditButton() } } }
        .honbakoPageTitle(Text(verbatim: title))
        .refreshable { await reload() }
        .task { await reload() }
        .alert("Couldn’t Change Extension", isPresented: Binding(get: { changeError != nil }, set: { if !$0 { changeError = nil } })) {
            Button("general.ok") {}
        } message: { Text(changeError ?? "") }
    }

    private func row(_ item: SuwayomiExtensionStore.Extension) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.iconUrl.flatMap { iconURL($0) }) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
            }
            .frame(width: 36, height: 36)
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                HStack(spacing: 6) {
                    Text(SourceLanguage.displayName(for: item.lang == "all" ? "multi" : item.lang))
                    Text("v\(item.versionName)")
                    if item.isAdult { Text("18+").fontWeight(.semibold) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if working.contains(item.pkgName) {
                ProgressView()
            } else if !item.isInstalled {
                Button("Install") { change(.install, item) }.buttonStyle(.bordered)
            } else if item.hasUpdate {
                Button("Update") { change(.update, item) }.buttonStyle(.bordered)
            }
        }
        .swipeActions {
            if item.isInstalled {
                Button("Remove", role: .destructive) { change(.uninstall, item) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Honbako.ServerExtension.\(item.pkgName)")
    }

    private func iconURL(_ path: String) -> URL? {
        guard let base = try? SuwayomiServer(server).address() else { return nil }
        return URL(string: path, relativeTo: base)
    }

    private func change(_ change: SuwayomiExtensionStore.Change, _ item: SuwayomiExtensionStore.Extension) {
        working.insert(item.pkgName)
        Task {
            defer { working.remove(item.pkgName) }
            do {
                let updated = try await service.apply(change, to: item.pkgName)
                if let index = extensions.firstIndex(where: { $0.pkgName == updated.pkgName }) { extensions[index] = updated }
                await SourceList.shared.refreshServers([server])
            } catch {
                changeError = error.honbakoDescription()
            }
        }
    }

    private func reload() async {
        do {
            extensions = try await service.extensions()
            errorMessage = nil
        } catch {
            errorMessage = error.honbakoDescription()
        }
        loaded = true
    }
}
