#if HONBAKO_JAVA_EXTENSIONS
import SwiftUI

struct HonbakoSyncedExtensionsSection: View {
    @State private var sync = HonbakoSourceSetupSync.shared
    @State private var localRepositories: [JavaExtensionRepositories.Repository] = []
    @State private var working = false
    @State private var termsPresented = false
    @State private var errorMessage: String?
    @State private var failures: [JavaExtensionSetupSync.Outcome.Failure] = []

    private var repositoryNames: [String: String] {
        var names = Dictionary(sync.missingRepositories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        for repository in localRepositories { names[repository.indexURL.absoluteString] = repository.name }
        return names
    }

    private var installable: [HonbakoSourceSetupRecord] {
        JavaExtensionSetupSync.installable(sync.missingExtensions, repositoryURLs: Set(repositoryNames.keys))
    }

    var body: some View {
        if (JavaExtensionRuntime.isAvailable || sync.isFixture),
           !sync.missingExtensions.isEmpty || !sync.missingRepositories.isEmpty {
            Section {
                ForEach(sync.missingRepositories) { record in
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.name)
                            Text(URL(string: record.id)?.host ?? record.id)
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "puzzlepiece.extension") }
                    .accessibilityElement(children: .combine)
                }
                ForEach(sync.missingExtensions) { record in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.name)
                        Group {
                            if let url = record.repositoryURL, let name = repositoryNames[url] {
                                Text(name)
                            } else {
                                Text("Its repository isn’t on this device.")
                            }
                        }
                        .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                Button(action: start) {
                    Label { Text(buttonTitle) } icon: {
                        if working { ProgressView() } else { Image(systemName: "arrow.down.circle") }
                    }
                }
                .disabled(working || (installable.isEmpty && sync.missingRepositories.isEmpty))
                .accessibilityIdentifier("Honbako.iCloud.InstallSyncedExtensions")
                .sheet(isPresented: $termsPresented, onDismiss: termsClosed) {
                    HonbakoExtensionTermsView {
                        JavaExtensionPolicy.acceptTerms()
                        termsPresented = false
                    }
                }
                .alert("Couldn’t Add Extensions", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                    Button("general.ok") {}
                } message: { Text(errorMessage ?? "") }
                .alert("Some Extensions Weren’t Installed", isPresented: Binding(get: { !failures.isEmpty }, set: { if !$0 { failures = [] } })) {
                    Button("general.ok") {}
                } message: {
                    Text(failures.map { "\($0.name): \($0.message)" }.joined(separator: "\n"))
                }
            } header: {
                Text("From Your Other Devices")
            } footer: {
                Text("Only the list of repositories and extensions syncs. Each device agrees to the extension terms and downloads its own copy of each extension.")
            }
            .task { localRepositories = JavaExtensionRepositories.all() }
        }
    }

    private var buttonTitle: String {
        let count = installable.count
        if count == 0 {
            let repositories = sync.missingRepositories.count
            return repositories == 1 ? String(localized: "Add 1 Repository from Your Other Devices")
                : String(localized: "Add \(repositories) Repositories from Your Other Devices")
        }
        return count == 1 ? String(localized: "Install 1 Extension from Your Other Devices")
            : String(localized: "Install \(count) Extensions from Your Other Devices")
    }

    private func start() {
        guard JavaExtensionPolicy.hasAcceptedTerms() else {
            termsPresented = true
            return
        }
        run()
    }

    private func termsClosed() {
        if JavaExtensionPolicy.hasAcceptedTerms() { run() }
    }

    private func run() {
        guard !sync.isFixture, !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                try JavaExtensionRepositories.adopt(sync.missingRepositories)
                localRepositories = JavaExtensionRepositories.all()
                let outcome = try await JavaExtensionSetupSync.install(sync.missingExtensions, repositories: localRepositories,
                    offers: { try await JavaExtensionRepositories.offers(in: $0) },
                    install: { _ = try await JavaExtensionRepositories.install($0) })
                if !outcome.installed.isEmpty { await SourceList.shared.extensionsChanged() }
                NotificationCenter.default.post(name: .sourcesChanged, object: nil)
                await sync.refresh()
                failures = outcome.failed
            } catch {
                errorMessage = error.honbakoDescription()
            }
        }
    }
}
#endif
