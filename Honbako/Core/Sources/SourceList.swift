import CoreData
import Foundation
import HonbakoKit
import os

actor SourceList {
    static let shared = SourceList()

    static let open = OSAllocatedUnfairLock<[String: HonbakoKit.Source]>(initialState: [:])

    private enum Origin: Equatable {
        case saved(SavedSource)
        case onServer(String, SuwayomiExtensionSourceInfo)
        #if HONBAKO_JAVA_EXTENSIONS
        case onDevice(InstalledJavaExtension, JavaBridge.Source)
        #endif
        case pretend

        func open() -> HonbakoKit.Source? {
            switch self {
            case .saved(let saved): return saved.open()
            case .onServer(let server, let info): return .suwayomiExtension(server: server, info: info)
            #if HONBAKO_JAVA_EXTENSIONS
            case .onDevice(let installed, let source): return .javaExtension(installed, source: source)
            #endif
            case .pretend:
                #if DEBUG
                return HonbakoDebugServer.source
                #else
                return nil
                #endif
            }
        }
    }

    private var origins: [String: Origin] = [:]
    private var first: Task<Void, Never>?
    private var last: Task<Void, Never>?

    static func opened(_ key: String) -> HonbakoKit.Source? { open.withLock { $0[key] } }
    static func isOpen(_ key: String) -> Bool { opened(key) != nil }

    func start() {
        guard first == nil else { return }
        first = Task {
            await inTurn { await $0.look(isNews: true) }
            Task { @MainActor in HonbakoSourceSetupSync.shared.start() }
            Task { await refreshServers() }
        }
    }

    func ready() async {
        start()
        await first?.value
    }

    func source(_ key: String) async -> HonbakoKit.Source? {
        await ready()
        return Self.opened(key)
    }

    func sources() async -> [HonbakoKit.Source] {
        await ready()
        return SourceLanguage.sorted(Self.open.withLock { Array($0.values) }, by: \.languages, \.name)
    }

    struct Entry: Hashable, Sendable {
        let key, name: String
        var languages = [SourceLanguage.multi], picture: URL?, isOff = false
    }

    func entries(withExtensions: Bool = true) async -> [Entry] {
        await ready()
        let off = Choices.sourcesOff.value
        var entries = await SavedSource.all().map { Entry(key: $0.key, name: $0.name, isOff: off.contains($0.key)) }
        if withExtensions {
            entries += Self.open.withLock { Array($0.values) }.filter { SourceKey.isExtension($0.key) }
                .map { Entry(key: $0.key, name: $0.name, languages: $0.languages, picture: $0.imageUrl) }
        }
        return SourceLanguage.sorted(entries, by: \.languages, \.name)
    }

    private func inTurn<Answer: Sendable>(_ change: @escaping @Sendable (isolated SourceList) async -> Answer) async -> Answer {
        let before = last
        let turn = Task {
            await before?.value
            return await change(self)
        }
        last = Task { _ = await turn.value }
        return await turn.value
    }

    func add(_ kind: SavedSource.Kind, named name: String = "", at address: URL? = nil, user: String? = nil, password: String? = nil) async -> String? {
        let key = await inTurn { list -> String? in
            var saved = SavedSource.files
            if let prefix = kind.prefix, let address {
                let taken = await SavedSource.keys().union(list.origins.keys).union(Choices.sourcesOff.value)
                saved = SavedSource(kind: kind, key: SourceKey.free(prefix, named: name, besides: taken), name: name, address: address.absoluteString)
                ServerAccount(key: saved.key).begin(at: address, user: user, password: password)
            }
            guard await list.keep([saved]) else {
                if kind != .files { SourceKey.forgetSettings(of: saved.key) }
                return nil
            }
            Choices.sourcesOff.value.remove(saved.key)
            await list.look()
            return saved.key
        }
        if let key, kind == .suwayomi { Task { await refreshServers([key]) } }
        return key
    }

    func hasFiles() async -> Bool {
        await ready()
        if Self.isOpen(FilesSource.key) { return true }
        return await add(.files) != nil
    }

    func adopt(_ sources: [(source: SavedSource, isOff: Bool)]) async {
        await inTurn { list in
            let here = await SavedSource.keys()
            let new = sources.filter { !here.contains($0.source.key) }
            guard !new.isEmpty, await list.keep(new.map(\.source)) else { return }
            for (source, isOff) in new {
                if source.kind != .files { ServerAccount(key: source.key).suggest(source.address) }
                if isOff { Choices.sourcesOff.value.insert(source.key) }
            }
            await list.look(isNews: true)
        }
    }

    func change(_ key: String, name: String? = nil, address: String? = nil) async {
        await inTurn { list in
            guard var saved = await SavedSource.find(key) else { return }
            if let name { saved.name = name }
            if let address { saved.address = address }
            if await list.keep([saved]) { await list.look() }
        }
    }

    private func keep(_ sources: [SavedSource]) async -> Bool {
        await LibraryDatabase.shared.container.offMain { context in
            for source in sources { source.keep(in: context) }
            return context.keep("sources")
        }
    }

    func turn(_ key: String, on isOn: Bool) async {
        await inTurn { list in
            guard Choices.sourcesOff.value.contains(key) == isOn else { return }
            if isOn { Choices.sourcesOff.value.remove(key) } else { Choices.sourcesOff.value.insert(key) }
            await list.look()
        }
    }

    func remove(_ key: String) async {
        await inTurn { list in
            let gone: Set<String>? = SourceKey.isExtension(key) ? Self.uninstall(key) : await list.discard(key)
            guard let gone else { return }
            for key in gone {
                SourceKey.forgetSettings(of: key)
                Choices.sourcesOff.value.remove(key)
                if Choices.sourcesOnTop.value.contains(key) { Choices.sourcesOnTop.value.removeAll { $0 == key } }
                await ServerPlaces.forget(source: key)
                await ServerSyncStatus.shared.forget(key)
            }
            await list.look(without: gone)
        }
    }

    private func discard(_ key: String) async -> Set<String>? {
        let (isGone, folder) = await LibraryDatabase.shared.container.offMain { context -> (Bool, String?) in
            guard let row = SavedSource.row(key, in: context) else { return (false, nil) }
            let folder = row.path
            context.delete(row)
            return (context.keep("a source that was removed"), folder)
        }
        guard isGone else { return nil }
        NotificationCenter.default.post(name: .init("Honbako.SourceSetup.Removed"), object: nil, userInfo: ["sourceID": key])
        Self.clear(folder)
        return [key]
    }

    private static func clear(_ folder: String?) {
        guard let folder, !folder.isEmpty else { return }
        let home = URL.applicationSupportDirectory.standardizedFileURL
        let place = home.appending(path: folder).standardizedFileURL
        if place.path.hasPrefix(home.path + "/") { try? FileManager.default.removeItem(at: place) }
    }

    private static func uninstall(_ key: String) -> Set<String> {
        if let (server, id) = SuwayomiExtensionSources.parts(of: key) {
            SuwayomiExtensionSources.remove(sourceID: id, server: server)
            return [key]
        }
        #if HONBAKO_JAVA_EXTENSIONS
        for installed in JavaExtensionLibrary.installed() {
            let keys = installed.sources.map { JavaExtensionSources.key(sourceID: $0.id) }
            guard keys.contains(key) else { continue }
            try? JavaExtensionLibrary.remove(packageName: installed.packageName)
            return Set(keys)
        }
        #endif
        return [key]
    }

    func reopen() async {
        start()
        await inTurn { await $0.look(isNews: true) { _ in true } }
        Task { await refreshServers() }
    }

    #if HONBAKO_JAVA_EXTENSIONS
    func extensionsChanged() async {
        await ready()
        await inTurn { await $0.look(isNews: true, reopening: JavaExtensionSources.isJavaKey) }
    }
    #endif

    func refreshServers(_ servers: [String]? = nil) async {
        guard HonbakoSourceScope.externalSourcesEnabled else { return }
        for server in servers ?? origins.keys.sorted() where SourceKey.isSuwayomiServer(server) && origins[server] != nil {
            guard let running = try? await SuwayomiExtensionSources.fetch(server: server) else { continue }
            await inTurn { list in
                guard list.origins[server] != nil else { return }
                SuwayomiExtensionSources.store(running, server: server)
                await list.look()
            }
        }
    }

    private func look(isNews: Bool = false, without gone: Set<String> = [], reopening isStale: (String) -> Bool = { _ in false }) async {
        let found = await present()
        let new = found.filter { origins[$0.key] != $0.value || isStale($0.key) }
        let left = Set(origins.keys).union(gone).subtracting(found.keys)
        origins = found
        let opened = new.compactMapValues { $0.open() }
        Self.open.withLock { open in
            open = open.filter { found[$0.key] != nil }.merging(opened) { _, new in new }
        }
        guard isNews || !new.isEmpty || !left.isEmpty else { return }
        await MainActor.run {
            let center = NotificationCenter.default
            left.sorted().forEach { center.post(name: .sourceLeft, object: $0) }
            opened.keys.sorted().forEach { center.post(name: .sourceArrived, object: $0) }
            center.post(name: .sourcesChanged, object: nil)
        }
    }

    private func present() async -> [String: Origin] {
        var found: [String: Origin] = [:]
        let off = Choices.sourcesOff.value, hasExtensions = HonbakoSourceScope.externalSourcesEnabled
        for saved in await SavedSource.all() where !off.contains(saved.key) {
            found[saved.key] = .saved(saved)
            guard hasExtensions, SourceKey.isSuwayomiServer(saved.key) else { continue }
            for info in SuwayomiExtensionSources.cached(server: saved.key) {
                found[SuwayomiExtensionSources.key(server: saved.key, sourceID: info.id)] = .onServer(saved.key, info)
            }
        }
        #if HONBAKO_JAVA_EXTENSIONS
        if hasExtensions {
            for (installed, source) in JavaExtensionSources.shown() {
                found[JavaExtensionSources.key(sourceID: source.id)] = .onDevice(installed, source)
            }
        }
        #endif
        #if DEBUG
        if let pretend = HonbakoDebugServer.source { found[pretend.key] = .pretend }
        #endif
        return found
    }
}

private extension SavedSource.Kind {
    var prefix: String? {
        switch self {
        case .files: nil
        case .komga: KomgaSource.sourceKeyPrefix
        case .kavita: KavitaSource.sourceKeyPrefix
        case .suwayomi: SuwayomiSource.sourceKeyPrefix
        }
    }
}
