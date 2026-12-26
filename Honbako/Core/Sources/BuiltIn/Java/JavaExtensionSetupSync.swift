#if HONBAKO_APP
import HonbakoKit
import Foundation

enum JavaExtensionSetupSync {
    static func record(for repository: JavaExtensionRepositories.Repository) -> HonbakoSourceSetupRecord? {
        let url = repository.indexURL.absoluteString
        let record = HonbakoSourceSetupRecord(id: url, kind: .repository, name: repository.name, repositoryURL: url)
        return HonbakoSourceSetupPolicy.validate(record) ? record : nil
    }

    static func record(for installed: InstalledJavaExtension) -> HonbakoSourceSetupRecord? {
        guard let repository = installed.repositoryURL else { return nil }
        let version = Int(clamping: installed.versionCode)
        let record = HonbakoSourceSetupRecord(id: installed.packageName, kind: .javaExtension, name: installed.name,
            version: (0...1_000_000).contains(version) ? version : nil, repositoryURL: repository.absoluteString)
        return HonbakoSourceSetupPolicy.validate(record) ? record : nil
    }

    static func removalRecord(packageName: String) -> HonbakoSourceSetupRecord {
        .init(id: packageName, kind: .javaExtension, name: packageName)
    }

    static func localRecords(
        repositories: [JavaExtensionRepositories.Repository],
        installed: [InstalledJavaExtension],
        hasFile: (String) -> Bool
    ) -> [HonbakoSourceSetupRecord] {
        repositories.compactMap(record(for:))
            + installed.filter { hasFile($0.packageName) }.compactMap(record(for:))
    }

    static func installable(_ missing: [HonbakoSourceSetupRecord], repositoryURLs: Set<String>) -> [HonbakoSourceSetupRecord] {
        missing.filter { $0.kind == .javaExtension && $0.repositoryURL.map(repositoryURLs.contains) == true }
    }

    struct Outcome: Equatable, Sendable {
        var installed: [String] = []
        var failed: [Failure] = []

        struct Failure: Equatable, Sendable {
            let name: String
            let message: String
        }
    }

    static let notInRepositoryMessage = String(localized: "This extension is no longer in its repository.")
    static let unsupportedMessage = String(localized: "This extension needs a newer version of the extension library than Honbako supports.")

    static func install(
        _ missing: [HonbakoSourceSetupRecord],
        repositories: [JavaExtensionRepositories.Repository],
        defaults: UserDefaults = .standard,
        offers: (JavaExtensionRepositories.Repository) async throws -> [JavaExtensionRepositories.Offer],
        install: (JavaExtensionRepositories.Offer) async throws -> Void
    ) async throws -> Outcome {
        try JavaExtensionPolicy.requireTerms(defaults: defaults)
        let byURL = Dictionary(repositories.map { ($0.indexURL.absoluteString, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = installable(missing, repositoryURLs: Set(byURL.keys))
        var outcome = Outcome()
        let groups = Dictionary(grouping: wanted) { $0.repositoryURL ?? "" }
        for url in groups.keys.sorted() {
            guard let repository = byURL[url], let records = groups[url] else { continue }
            let available: [JavaExtensionRepositories.Offer]
            do {
                available = try await offers(repository)
            } catch {
                outcome.failed += records.map { .init(name: $0.name, message: error.honbakoDescription()) }
                continue
            }
            for record in records.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                guard let offer = available.first(where: { $0.package.packageName == record.id }) else {
                    outcome.failed.append(.init(name: record.name, message: notInRepositoryMessage)); continue
                }
                guard offer.isSupported else {
                    outcome.failed.append(.init(name: record.name, message: unsupportedMessage)); continue
                }
                do {
                    try await install(offer)
                    outcome.installed.append(record.id)
                } catch {
                    outcome.failed.append(.init(name: record.name, message: error.honbakoDescription()))
                }
            }
        }
        return outcome
    }
}

extension JavaExtensionRepositories {
    @discardableResult
    static func adopt(
        _ records: [HonbakoSourceSetupRecord],
        removals: HonbakoSourceSetupRemovals? = .standard,
        defaults: UserDefaults = .standard
    ) throws -> [Repository] {
        let candidates = records.filter { $0.kind == .repository && !$0.removed && HonbakoSourceSetupPolicy.validate($0) }
        guard !candidates.isEmpty else { return [] }
        try JavaExtensionPolicy.requireTerms(defaults: defaults)
        var current = all(defaults: defaults)
        var added: [Repository] = []
        for record in candidates {
            guard let url = URL(string: record.id), JavaExtensionPolicy.isSecure(url), url.scheme?.lowercased() == "https",
                  removals?.contains(record) != true,
                  !current.contains(where: { $0.indexURL.absoluteString == record.id }) else { continue }
            let repository = Repository(indexURL: url, name: record.name)
            current.append(repository)
            added.append(repository)
        }
        if !added.isEmpty { store(current, defaults: defaults) }
        return added
    }
}
#endif
