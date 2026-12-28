#if HONBAKO_APP
import SwiftUI

@MainActor @Observable final class HonbakoDeviceExtensions {
    typealias Repository = JavaExtensionRepositories.Repository
    typealias Offer = JavaExtensionRepositories.Offer

    struct Item: Identifiable {
        let id: String
        let name: String
        let language: String
        let version: String
        let iconURL: URL?
        let isAdult: Bool
        let isInstalled: Bool
        let offer: Offer?
        let hasUpdate: Bool
    }

    private(set) var repositories: [Repository] = []
    private(set) var installed: [String: InstalledJavaExtension] = [:]
    private(set) var problems: [Repository.ID: String] = [:]
    private(set) var working: Set<String> = []
    private(set) var isReading = false
    private(set) var items: [Item] = []
    var changeError: String?
    var termsPresented = false
    private var offers: [Repository.ID: [Offer]] = [:]
    private var offerAwaitingTerms: Offer?
    private let fixed: [Repository: [Offer]]?

    init(fixed: [Repository: [Offer]]? = nil) { self.fixed = fixed }

    func reload(readingAgain: Bool = false) async {
        repositories = fixed.map { Array($0.keys) } ?? JavaExtensionRepositories.all()
        installed = Dictionary(JavaExtensionLibrary.installed()
            .filter { FileManager.default.fileExists(atPath: JavaExtensionLibrary.file(for: $0.packageName).path) }
            .map { ($0.packageName, $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(repositories.map(\.id))
        offers = offers.filter { known.contains($0.key) }
        problems = problems.filter { known.contains($0.key) }
        arrange()
        let unread = repositories.filter { readingAgain || offers[$0.id] == nil }
        guard !unread.isEmpty else { return }
        isReading = true
        await withTaskGroup(of: Void.self) { group in
            for repository in unread { group.addTask { await self.read(repository) } }
        }
        isReading = false
    }

    func read(_ repository: Repository) async {
        do {
            offers[repository.id] = if let fixed { fixed[repository] ?? [] } else { try await JavaExtensionRepositories.offers(in: repository) }
            problems[repository.id] = nil
        } catch is CancellationError {
        } catch {
            problems[repository.id] = error.honbakoDescription()
        }
        arrange()
    }

    static func chosen(_ offers: [Offer], installedFrom origin: URL?) -> Offer? {
        offers.first { $0.repository.indexURL == origin && origin != nil }
            ?? offers.max { $0.package.versionCode < $1.package.versionCode }
    }

    private func arrange() {
        let offered = Dictionary(grouping: repositories.flatMap { offers[$0.id] ?? [] }, by: \.id)
        items = Set(offered.keys).union(installed.keys).compactMap { id in
            let current = installed[id]
            guard let offer = Self.chosen(offered[id] ?? [], installedFrom: current?.repositoryURL) else {
                return current.map {
                    Item(id: id, name: $0.name, language: $0.language, version: $0.versionName, iconURL: $0.iconURL,
                         isAdult: $0.isNsfw, isInstalled: true, offer: nil, hasUpdate: false)
                }
            }
            let package = offer.package
            return Item(id: id, name: package.name, language: package.language, version: package.versionName, iconURL: package.iconURL,
                        isAdult: offer.isAdult, isInstalled: current != nil, offer: offer,
                        hasUpdate: current.map { $0.versionCode < package.versionCode } ?? false)
        }
        .sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    func shown(_ query: String, showsAdult: Bool) -> [Item] {
        items.filter { (showsAdult || !$0.isAdult) && (query.isEmpty || $0.name.localizedStandardContains(query)) }
    }

    func hidesMatches(_ query: String, showsAdult: Bool) -> Bool {
        !query.isEmpty && !showsAdult && items.contains { $0.isAdult && $0.name.localizedStandardContains(query) }
    }

    func install(_ offer: Offer) {
        guard JavaExtensionPolicy.hasAcceptedTerms() else {
            offerAwaitingTerms = offer
            termsPresented = true
            return
        }
        working.insert(offer.id)
        Task {
            defer { working.remove(offer.id) }
            do {
                installed[offer.id] = try await JavaExtensionRepositories.install(offer)
                arrange()
                await SourceList.shared.extensionsChanged()
            } catch {
                changeError = error.honbakoDescription()
            }
        }
    }

    func termsAgreed() {
        JavaExtensionPolicy.acceptTerms()
        termsPresented = false
        if let offer = offerAwaitingTerms { install(offer) }
        offerAwaitingTerms = nil
    }

    func uninstall(_ id: String) {
        do {
            try JavaExtensionLibrary.remove(packageName: id)
            installed[id] = nil
            arrange()
            Task { await SourceList.shared.extensionsChanged() }
        } catch {
            changeError = error.honbakoDescription()
        }
    }

    func remove(_ repository: Repository) {
        JavaExtensionRepositories.remove(repository)
        Task { await reload() }
    }
}

struct HonbakoDeviceExtensionsSections: View {
    let extensions: HonbakoDeviceExtensions
    let query: String
    let showsAdult: Bool
    let updatedAbove: Set<String>

    var body: some View {
        let shown = extensions.shown(query, showsAdult: showsAdult)
        let installed = shown.filter(\.isInstalled)
        if !installed.isEmpty {
            Section {
                ForEach(installed) { row($0) }
                    .onDelete { $0.map { installed[$0].id }.forEach(extensions.uninstall) }
            } header: { Text("Installed") }
            footer: { Text("Installed extensions run on this device and appear as sources in Search.") }
        }
        ForEach(Self.groups(shown.filter { !$0.isInstalled }), id: \.language) { group in
            Section(group.language) { ForEach(group.items) { row($0) } }
        }
        if extensions.isReading, extensions.items.allSatisfy(\.isInstalled) {
            ProgressView().frame(maxWidth: .infinity)
        } else if shown.isEmpty, !query.isEmpty, !extensions.hidesMatches(query, showsAdult: showsAdult) {
            ContentUnavailableView.search(text: query)
        }
    }

    static func groups(_ items: [HonbakoDeviceExtensions.Item], preferredLanguages: [String] = Locale.preferredLanguages)
        -> [(language: String, items: [HonbakoDeviceExtensions.Item])] {
        let preferred = (preferredLanguages + ["en", "all"]).map(SourceLanguage.normalized)
        let grouped = Dictionary(grouping: items) { SourceLanguage.normalized($0.language == "all" ? "multi" : $0.language) }
        return grouped.keys.sorted { lhs, rhs in
            let left = preferred.firstIndex(of: lhs) ?? .max, right = preferred.firstIndex(of: rhs) ?? .max
            if left != right { return left < right }
            return SourceLanguage.displayName(for: lhs).localizedStandardCompare(SourceLanguage.displayName(for: rhs)) == .orderedAscending
        }.map { (SourceLanguage.displayName(for: $0), grouped[$0] ?? []) }
    }

    private func row(_ item: HonbakoDeviceExtensions.Item) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.iconURL) { image in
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
                    Text(SourceLanguage.displayName(for: item.language == "all" ? "multi" : item.language))
                    Text("v\(item.version)")
                    if item.isAdult { Text("18+").fontWeight(.semibold) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if extensions.working.contains(item.id) {
                ProgressView()
            } else if let offer = item.offer {
                if !offer.isSupported {
                    Text("Not supported").font(.subheadline).foregroundStyle(.secondary)
                } else if !item.isInstalled {
                    Button("Install") { extensions.install(offer) }.buttonStyle(.bordered)
                } else if item.hasUpdate, !updatedAbove.contains(item.id) {
                    Button("Update") { extensions.install(offer) }.buttonStyle(.bordered)
                }
            }
        }
        .swipeActions {
            if item.isInstalled {
                Button("Remove", role: .destructive) { extensions.uninstall(item.id) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Honbako.DeviceExtension.\(item.id)")
    }
}

struct HonbakoDeviceExtensionsHost: ViewModifier {
    @Bindable var extensions: HonbakoDeviceExtensions

    func body(content: Content) -> some View {
        content
            .alert("Couldn’t Change Extension", isPresented: Binding(get: { extensions.changeError != nil }, set: { if !$0 { extensions.changeError = nil } })) {
                Button("general.ok") {}
            } message: { Text(extensions.changeError ?? "") }
            .sheet(isPresented: $extensions.termsPresented) {
                HonbakoExtensionTermsView { extensions.termsAgreed() }
            }
    }
}
#endif
