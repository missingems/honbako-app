#if HONBAKO_APP
import SwiftUI

struct HonbakoDeviceExtensionsView: View {
    let repository: JavaExtensionRepositories.Repository
    var fixedOffers: [JavaExtensionRepositories.Offer]?
    @State private var offers: [JavaExtensionRepositories.Offer] = []
    @State private var installed: [String: InstalledJavaExtension] = [:]
    @State private var working: Set<String> = []
    @State var query = ""
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var changeError: String?
    @AppStorage(JavaExtensionPolicy.showsAdultKey) private var showsAdult = false
    @State private var confirmingAdult = false
    @State private var offerAwaitingTerms: JavaExtensionRepositories.Offer?
    @State private var termsPresented = false

    private var shown: [JavaExtensionRepositories.Offer] {
        offers
            .filter { showsAdult || !$0.isAdult }
            .filter(matches)
            .sorted { $0.package.name.localizedStandardCompare($1.package.name) == .orderedAscending }
    }

    private var hidesMatches: Bool {
        !query.isEmpty && !showsAdult && offers.contains { $0.isAdult && matches($0) }
    }

    private func matches(_ offer: JavaExtensionRepositories.Offer) -> Bool {
        query.isEmpty || offer.package.name.localizedStandardContains(query)
    }

    private var groups: [(language: String, offers: [JavaExtensionRepositories.Offer])] {
        let preferred = (Locale.preferredLanguages + ["en", "all"]).map(SourceLanguage.normalized)
        let available = shown.filter { installed[$0.id] == nil }
        let grouped = Dictionary(grouping: available) { SourceLanguage.normalized($0.package.language == "all" ? "multi" : $0.package.language) }
        return grouped.keys.sorted { lhs, rhs in
            let left = preferred.firstIndex(of: lhs) ?? .max, right = preferred.firstIndex(of: rhs) ?? .max
            if left != right { return left < right }
            return SourceLanguage.displayName(for: lhs).localizedStandardCompare(SourceLanguage.displayName(for: rhs)) == .orderedAscending
        }.map { (SourceLanguage.displayName(for: $0), grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            Group {
                if query.isEmpty || hidesMatches {
                    HonbakoAdultExtensionsSection(showsAdult: showsAdult, hidesMatches: hidesMatches, confirming: $confirmingAdult)
                }
                if let errorMessage {
                    ContentUnavailableView {
                        Label("Repository Unavailable", systemImage: "puzzlepiece.extension")
                    } description: { Text(errorMessage) }
                    actions: { Button("Try Again") { Task { await reload() } } }
                } else if !loaded {
                    ProgressView().frame(maxWidth: .infinity)
                } else if shown.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView("No extensions", systemImage: "puzzlepiece.extension",
                            description: Text("This repository has no extensions."))
                    } else if !hidesMatches { ContentUnavailableView.search(text: query) }
                } else {
                    let installedOffers = shown.filter { installed[$0.id] != nil }
                    if !installedOffers.isEmpty {
                        Section {
                            ForEach(installedOffers) { row($0) }
                        } header: { Text("Installed") }
                        footer: {
                            Text("Installed extensions run on this device and appear as sources in Search.")
                        }
                    }
                    ForEach(groups, id: \.language) { group in
                        Section(group.language) { ForEach(group.offers) { row($0) } }
                    }
                }
            }
            .honbakoPaperRows()
        }
        .honbakoPaperListBackground()
        .searchable(text: $query, prompt: "Find an extension")
        .navigationTitle(repository.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
        .alert("Couldn’t Change Extension", isPresented: Binding(get: { changeError != nil }, set: { if !$0 { changeError = nil } })) {
            Button("general.ok") {}
        } message: { Text(changeError ?? "") }
        .honbakoAdultExtensionsConfirmation($confirmingAdult)
        .sheet(isPresented: $termsPresented) {
            HonbakoExtensionTermsView {
                JavaExtensionPolicy.acceptTerms()
                termsPresented = false
                if let offer = offerAwaitingTerms { install(offer) }
                offerAwaitingTerms = nil
            }
        }
    }

    private func row(_ offer: JavaExtensionRepositories.Offer) -> some View {
        let package = offer.package
        let current = installed[offer.id]
        return HStack(spacing: 12) {
            AsyncImage(url: package.iconURL) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
            }
            .frame(width: 36, height: 36)
            .clipShape(.rect(cornerRadius: 8))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(package.name).lineLimit(1)
                HStack(spacing: 6) {
                    Text(SourceLanguage.displayName(for: package.language == "all" ? "multi" : package.language))
                    Text("v\(package.versionName)")
                    if offer.isAdult { Text("18+").fontWeight(.semibold) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if working.contains(offer.id) {
                ProgressView()
            } else if !offer.isSupported {
                Text("Not supported").font(.subheadline).foregroundStyle(.secondary)
            } else if current == nil {
                Button("Install") { install(offer) }.buttonStyle(.bordered)
            } else if let current, current.versionCode < package.versionCode {
                Button("Update") { install(offer) }.buttonStyle(.bordered)
            }
        }
        .swipeActions {
            if current != nil {
                Button("Remove", role: .destructive) { remove(offer) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Honbako.DeviceExtension.\(package.packageName)")
    }

    private func install(_ offer: JavaExtensionRepositories.Offer) {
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
                await SourceList.shared.extensionsChanged()
            } catch {
                changeError = error.honbakoDescription()
            }
        }
    }

    private func remove(_ offer: JavaExtensionRepositories.Offer) {
        do {
            try JavaExtensionLibrary.remove(packageName: offer.id)
            installed[offer.id] = nil
            Task { await SourceList.shared.extensionsChanged() }
        } catch {
            changeError = error.honbakoDescription()
        }
    }

    private func reload() async {
        installed = Dictionary(uniqueKeysWithValues: JavaExtensionLibrary.installed()
            .filter { FileManager.default.fileExists(atPath: JavaExtensionLibrary.file(for: $0.packageName).path) }
            .map { ($0.packageName, $0) })
        do {
            offers = try await fixedOffers.asyncOr { try await JavaExtensionRepositories.offers(in: repository) }
            errorMessage = nil
        } catch {
            errorMessage = error.honbakoDescription()
        }
        loaded = true
    }
}

private extension Optional {
    func asyncOr(_ other: () async throws -> Wrapped) async rethrows -> Wrapped {
        if let self { return self }
        return try await other()
    }
}
#endif
