#if HONBAKO_APP
import HonbakoKit
import Foundation

enum JavaExtensionRepositories {
    struct Repository: Codable, Hashable, Identifiable, Sendable {
        let indexURL: URL
        let name: String

        var id: URL { indexURL }
    }

    struct Offer: Identifiable, Sendable {
        let package: JavaExtensionCatalog.Package
        let repository: Repository

        var id: String { package.packageName }
        var isSupported: Bool { ["1.4", "1.5", "1.6"].contains(package.extensionLib) }
        var isAdult: Bool { package.contentWarning >= 2 }
    }

    private static let defaultsKey = "Honbako.javaExtensionRepositories"

    static func all(defaults: UserDefaults = .standard) -> [Repository] {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode([Repository].self, from: $0) } ?? []
    }

    static func store(_ repositories: [Repository], defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(repositories), forKey: defaultsKey)
    }

    static func add(url: URL, defaults: UserDefaults = .standard) async throws -> Repository {
        try JavaExtensionPolicy.requireTerms(defaults: defaults)
        try JavaExtensionPolicy.requireSecure(url)
        let (indexURL, name) = try await resolve(url)
        try JavaExtensionPolicy.requireSecure(indexURL)
        if let existing = all(defaults: defaults).first(where: { $0.indexURL == indexURL }) { return existing }
        let catalog = try await catalog(at: indexURL)
        let repository = Repository(indexURL: indexURL, name: catalog.metadata?.name.nilIfEmpty ?? name ?? indexURL.host ?? indexURL.absoluteString)
        store(all(defaults: defaults) + [repository], defaults: defaults)
        if let record = JavaExtensionSetupSync.record(for: repository) { HonbakoSourceSetupRemovals.standard.forget(record) }
        NotificationCenter.default.post(name: setupChanged, object: nil)
        return repository
    }

    static func remove(_ repository: Repository) {
        store(all().filter { $0 != repository })
        if let record = JavaExtensionSetupSync.record(for: repository) { HonbakoSourceSetupRemovals.standard.note(record) }
        NotificationCenter.default.post(name: setupChanged, object: nil)
    }

    static let setupChanged = Notification.Name("Honbako.SourceSetup.Changed")

    static func offers(in repository: Repository) async throws -> [Offer] {
        let catalog = try await catalog(at: repository.indexURL)
        var packages = catalog.packages
        if let listURL = catalog.extensionListURL {
            let (data, _) = try await JavaExtensionPolicy.data(from: listURL)
            packages = try JavaExtensionCatalog.parseExtensionList(data, listURL: listURL)
        }
        return packages.map { Offer(package: $0, repository: repository) }
    }

    static func install(_ offer: Offer, convertingAPK: Bool = false, defaults: UserDefaults = .standard) async throws -> InstalledJavaExtension {
        if let refusal = JavaExtensionPolicy.refusal(toInstall: offer.package, artifact: nil, defaults: defaults) {
            throw SourceError.message(refusal)
        }
        guard offer.isSupported else {
            throw SourceError.message(String(localized: "This extension needs a newer version of the extension library than Honbako supports."))
        }
        guard let artifact = (convertingAPK ? nil : await javaArchive(for: offer.package))
                ?? offer.package.artifacts.first(where: { $0.format == .androidAPK })?.url else {
            throw SourceError.message(String(localized: "This repository doesn’t publish a file Honbako can install for this extension."))
        }
        if let refusal = JavaExtensionPolicy.refusal(toInstall: offer.package, artifact: artifact, defaults: defaults) {
            throw SourceError.message(refusal)
        }
        return try await JavaExtensionLibrary.install(offer.package, artifact: artifact, repositoryURL: offer.repository.indexURL)
    }

    static func javaArchive(for package: JavaExtensionCatalog.Package) async -> URL? {
        if let jar = package.artifacts.first(where: { $0.format == .javaArchive }) { return jar.url }
        guard let apk = package.artifacts.first(where: { $0.format == .androidAPK })?.url,
              apk.deletingLastPathComponent().lastPathComponent == "apk" else { return nil }
        let jar = apk.deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "jar").appending(path: apk.deletingPathExtension().lastPathComponent + ".jar")
        guard JavaExtensionPolicy.isSecure(jar) else { return nil }
        var request = URLRequest(url: jar)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              response.url.map(JavaExtensionPolicy.isSecure) ?? true else { return nil }
        return jar
    }

    private static func catalog(at indexURL: URL) async throws -> JavaExtensionCatalog {
        let (data, response) = try await JavaExtensionPolicy.data(from: indexURL)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else {
            throw SourceError.message(String(localized: "Nothing was found at this link. Check that it’s complete and current."))
        }
        do {
            return try JavaExtensionCatalog.parse(data, indexURL: indexURL)
        } catch {
            throw SourceError.message(String(localized: "This repository’s list of extensions couldn’t be read."))
        }
    }

    private static func resolve(_ url: URL) async throws -> (URL, String?) {
        struct RepoFile: Decodable {
            struct Meta: Decodable { let name: String? }
            let index_v2: String?
            let meta: Meta?
        }
        func repoFile(at url: URL) async -> RepoFile? {
            guard let (data, _) = try? await JavaExtensionPolicy.data(from: url) else { return nil }
            return try? JSONDecoder().decode(RepoFile.self, from: data)
        }
        let candidates = url.lastPathComponent == "repo.json" ? [url] : [url.deletingLastPathComponent().appending(path: "repo.json")]
        for candidate in candidates {
            if let file = await repoFile(at: candidate), let index = file.index_v2,
               let indexURL = URL(string: index, relativeTo: candidate)?.absoluteURL {
                return (indexURL, file.meta?.name)
            }
        }
        return (url, nil)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
#endif
