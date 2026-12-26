import Foundation

@MainActor
enum HonbakoAutomationSources {
    typealias Models = HonbakoAutomationManagement

    struct Server {
        let key: String
        let name: String
        let endpoint: URL

        var store: SuwayomiExtensionStore { .init(server: key, expectedServer: endpoint) }
        var label: String { "\(name) (\(endpoint.absoluteString))" }
    }

    enum Target {
        case addRepository(Server, URL)
        case removeRepository(Server, SuwayomiExtensionStore.Store)
        case refreshRepositories(Server)
        case install(Server, SuwayomiExtensionStore.Extension)
        #if HONBAKO_JAVA_EXTENSIONS
        case addDeviceRepository(URL)
        case removeDeviceRepository(JavaExtensionRepositories.Repository)
        case refreshDeviceRepositories
        case installOnDevice(JavaExtensionRepositories.Offer)
        #endif

        var server: Server? {
            switch self {
            case .addRepository(let server, _), .removeRepository(let server, _),
                 .refreshRepositories(let server), .install(let server, _): server
            #if HONBAKO_JAVA_EXTENSIONS
            case .addDeviceRepository, .removeDeviceRepository, .refreshDeviceRepositories, .installOnDevice: nil
            #endif
            }
        }
    }

    static var runsOnDevice: Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        HonbakoSourceScope.externalSourcesEnabled && (runtimeAvailableForTesting ?? JavaExtensionRuntime.isAvailable)
        #else
        false
        #endif
    }
    static var runtimeAvailableForTesting: Bool?
    static let devicePrefix = "device:"
    private static var deviceLabel: String { String(localized: "This device") }

    struct Review {
        let name: String
        var target: Target? = nil
    }

    static func installedSources() async -> [SourceList.Entry] {
        await SourceList.shared.entries()
    }

    private static func isExtensionKey(_ key: String) -> Bool { SourceKey.isExtension(key) }

    static func catalog(offset: Int, limit: Int) async -> Models.Catalog {
        var sources = await installedSources().filter { safeID($0.key) }.map { info in
            Models.CatalogSource(sourceId: info.key, name: String(info.name.prefix(500)), installed: true,
                disabled: info.isOff, repositoryURL: nil)
        }
        var repositories: [Models.Repository] = []
        var repositoryURLs: Set<String> = []
        #if HONBAKO_JAVA_EXTENSIONS
        if runsOnDevice {
            for repository in JavaExtensionRepositories.all() {
                let url = repository.indexURL.absoluteString
                guard Models.Change.safeRepository(url) != nil, repositoryURLs.insert(url).inserted else { continue }
                repositories.append(.init(url: url, name: String("\(repository.name) · \(deviceLabel)".prefix(500)), available: true))
            }
            let installed = Set(JavaExtensionLibrary.installed().map(\.packageName))
            for offer in await deviceOffers() {
                guard let id = deviceID(offer) else { continue }
                sources.append(.init(sourceId: id, name: String("\(offer.package.name) · \(deviceLabel)".prefix(500)),
                    installed: installed.contains(offer.package.packageName), disabled: false,
                    repositoryURL: offer.repository.indexURL.absoluteString))
            }
        }
        #endif
        for server in await servers() {
            for repository in (try? await server.store.stores()) ?? []
            where Models.Change.safeRepository(repository.indexUrl) != nil && repositoryURLs.insert(repository.indexUrl).inserted {
                repositories.append(.init(url: repository.indexUrl, name: String("\(repository.name) · \(server.name)".prefix(500)), available: true))
            }
            for item in (try? await server.store.extensions()) ?? [] {
                guard let id = packageID(item, server: server), let repository = item.extensionStore else { continue }
                sources.append(.init(sourceId: id, name: String("\(item.name) · \(server.name)".prefix(500)),
                    installed: item.isInstalled, disabled: false, repositoryURL: repository.indexUrl))
            }
        }
        let ordered = sources.sorted { $0.sourceId < $1.sourceId }
        return .init(sources: Array(ordered.dropFirst(offset).prefix(limit)),
                     repositories: Array(repositories.sorted { $0.url < $1.url }.prefix(100)),
                     nextOffset: offset + limit < ordered.count ? offset + limit : nil,
                     observedAt: Date.now.ISO8601Format())
    }

    static func review(_ change: Models.Change) async throws -> Review {
        try change.validate()
        switch change.action {
        case "add_repository", "refresh_repositories":
            #if HONBAKO_JAVA_EXTENSIONS
            if runsOnDevice {
                if let address = change.repositoryURL, let url = Models.Change.safeRepository(address) {
                    try await requireRepository(url)
                    return .init(name: deviceLabel, target: .addDeviceRepository(url))
                }
                return .init(name: deviceLabel, target: .refreshDeviceRepositories)
            }
            #endif
            let connected = await servers()
            guard connected.count == 1, let server = connected.first else { throw HonbakoAutomationPolicy.Failure.invalidJob }
            if let address = change.repositoryURL, let url = Models.Change.safeRepository(address) {
                try await requireRepository(url)
                return .init(name: server.label, target: .addRepository(server, url))
            }
            return .init(name: server.label, target: .refreshRepositories(server))
        case "remove_repository":
            #if HONBAKO_JAVA_EXTENSIONS
            if runsOnDevice,
               let repository = JavaExtensionRepositories.all().first(where: { $0.indexURL.absoluteString == change.repositoryURL }) {
                return .init(name: "\(repository.name) · \(deviceLabel)", target: .removeDeviceRepository(repository))
            }
            #endif
            var matches: [(Server, SuwayomiExtensionStore.Store)] = []
            for server in await servers() {
                if let repository = try await server.store.stores().first(where: { $0.indexUrl == change.repositoryURL }) {
                    matches.append((server, repository))
                }
            }
            guard matches.count == 1, let (server, repository) = matches.first else {
                throw HonbakoAutomationPolicy.Failure.invalidJob
            }
            return .init(name: "\(repository.name) · \(server.label)", target: .removeRepository(server, repository))
        case "install":
            #if HONBAKO_JAVA_EXTENSIONS
            if runsOnDevice, let id = change.sourceId, id.hasPrefix(devicePrefix) {
                guard let offer = await deviceOffers().first(where: { deviceID($0) == id }) else {
                    throw HonbakoAutomationPolicy.Failure.invalidJob
                }
                return .init(name: "\(offer.package.name) \(offer.package.versionName) · \(deviceLabel)\n\(offer.repository.indexURL.absoluteString)",
                             target: .installOnDevice(offer))
            }
            #endif
            for server in await servers() {
                guard let id = change.sourceId, id.hasPrefix(packagePrefix(server)) else { continue }
                if let item = try await server.store.extensions().first(where: { packageID($0, server: server) == id }),
                   let repository = item.extensionStore {
                    return .init(name: "\(item.name) \(item.versionName) · \(server.label)\n\(repository.indexUrl)", target: .install(server, item))
                }
            }
            throw HonbakoAutomationPolicy.Failure.invalidJob
        default:
            guard let source = await installedSources().first(where: { $0.key == change.sourceId }),
                  change.action == "remove" || !isExtensionKey(source.key) else {
                throw HonbakoAutomationPolicy.Failure.invalidJob
            }
            return .init(name: source.name)
        }
    }

    static func apply(_ change: Models.Change, target: Target? = nil) async throws -> Models.Result {
        try change.validate()
        let manager = SourceList.shared
        if let target {
            if let server = target.server {
                guard await servers().contains(where: { $0.key == server.key && $0.endpoint == server.endpoint }) else {
                    throw HonbakoAutomationPolicy.Failure.invalidJob
                }
            } else {
                guard runsOnDevice else { throw HonbakoAutomationPolicy.Failure.invalidJob }
            }
            try Task.checkCancellation()
            switch (change.action, target) {
            #if HONBAKO_JAVA_EXTENSIONS
            case ("add_repository", .addDeviceRepository(let url)):
                _ = try await JavaExtensionRepositories.add(url: url)
            case ("remove_repository", .removeDeviceRepository(let repository)):
                JavaExtensionRepositories.remove(repository)
            case ("refresh_repositories", .refreshDeviceRepositories):
                await manager.extensionsChanged()
            case ("install", .installOnDevice(let approved)):
                guard let current = await deviceOffers().first(where: {
                    deviceID($0) == change.sourceId && $0.repository == approved.repository
                        && $0.package.versionName == approved.package.versionName
                }) else { throw HonbakoAutomationPolicy.Failure.invalidJob }
                let installed = JavaExtensionLibrary.installed().first { $0.packageName == current.package.packageName }
                if installed.map({ $0.versionCode < current.package.versionCode }) ?? true {
                    try Task.checkCancellation()
                    _ = try await JavaExtensionRepositories.install(current)
                }
                await manager.extensionsChanged()
                guard JavaExtensionLibrary.installed().contains(where: { $0.packageName == current.package.packageName }) else {
                    throw HonbakoAutomationPolicy.Failure.invalidJob
                }
            #endif
            case ("add_repository", .addRepository(let server, let url)):
                _ = try await server.store.addStore(url: url)
            case ("remove_repository", .removeRepository(let server, let repository)):
                if try await server.store.stores().contains(repository) {
                    try Task.checkCancellation()
                    try await server.store.removeStore(repository)
                }
            case ("refresh_repositories", .refreshRepositories(let server)):
                _ = try await server.store.extensions()
                await manager.refreshServers([server.key])
            case ("install", .install(let server, let approved)):
                guard let current = try await server.store.extensions().first(where: {
                    packageID($0, server: server) == change.sourceId && $0.extensionStore == approved.extensionStore
                        && $0.versionName == approved.versionName
                }) else { throw HonbakoAutomationPolicy.Failure.invalidJob }
                if !current.isInstalled {
                    try Task.checkCancellation()
                    guard try await server.store.apply(.install, to: current.pkgName).isInstalled else {
                        throw HonbakoAutomationPolicy.Failure.invalidJob
                    }
                }
                await manager.refreshServers([server.key])
            default: throw HonbakoAutomationPolicy.Failure.invalidJob
            }
        } else {
            guard let id = change.sourceId else { throw HonbakoAutomationPolicy.Failure.invalidJob }
            switch change.action {
            case "enable": await manager.turn(id, on: true)
            case "disable": await manager.turn(id, on: false)
            case "remove": await manager.remove(id)
            default: throw HonbakoAutomationPolicy.Failure.invalidJob
            }
            let source = await installedSources().first { $0.key == id }
            let applied = change.action == "remove" ? source == nil : source?.isOff == (change.action == "disable")
            guard applied else { throw HonbakoAutomationPolicy.Failure.invalidJob }
        }
        return .init(change: change, observedAt: Date.now.ISO8601Format())
    }

    private static func requireRepository(_ url: URL) async throws {
        guard HonbakoRepositoryAddress.knownProblem(url) == nil else { throw HonbakoAutomationPolicy.Failure.notRepository }
        let data = url.pathExtension.lowercased() == "pb" ? nil
            : try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20)).0
        guard SuwayomiExtensionStore.isExtensionRepository(url: url, data: data) else {
            throw HonbakoAutomationPolicy.Failure.notRepository
        }
    }

    #if HONBAKO_JAVA_EXTENSIONS
    private static func deviceOffers() async -> [JavaExtensionRepositories.Offer] {
        var seen: Set<String> = [], offers: [JavaExtensionRepositories.Offer] = []
        for repository in JavaExtensionRepositories.all() {
            for offer in (try? await JavaExtensionRepositories.offers(in: repository)) ?? []
            where offer.isSupported && (!offer.isAdult || JavaExtensionPolicy.showsAdult())
                && seen.insert(offer.package.packageName).inserted {
                offers.append(offer)
            }
        }
        return offers
    }

    static func deviceID(_ offer: JavaExtensionRepositories.Offer) -> String? {
        let id = devicePrefix + offer.package.packageName
        return safeID(id) ? id : nil
    }
    #endif

    private static func servers() async -> [Server] {
        guard HonbakoSourceScope.externalSourcesEnabled else { return [] }
        return await SuwayomiExtensionStore.servers().compactMap { server in
            guard let endpoint = try? SuwayomiServer(server.key).address(),
                  ["http", "https"].contains(endpoint.scheme?.lowercased() ?? ""),
                  endpoint.user == nil, endpoint.password == nil, endpoint.query == nil, endpoint.fragment == nil else { return nil }
            return .init(key: server.key, name: server.name, endpoint: endpoint)
        }
    }

    private static func packagePrefix(_ server: Server) -> String { "extension:\(server.key.utf8.count):\(server.key):" }

    private static func packageID(_ item: SuwayomiExtensionStore.Extension, server: Server) -> String? {
        guard !item.isObsolete, let repository = item.extensionStore,
              Models.Change.safeRepository(repository.indexUrl) != nil else { return nil }
        let id = packagePrefix(server) + item.pkgName
        return safeID(id) ? id : nil
    }

    private static func safeID(_ value: String) -> Bool {
        value.utf8.count <= 256 && HonbakoAutomationPolicy.validItem(.init(sourceId: value, mangaId: "source"))
    }
}
