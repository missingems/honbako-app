@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing
import UniformTypeIdentifiers

@Suite(.serialized)
struct HonbakoSourceListTests {
    struct Event: Hashable, CustomStringConvertible {
        let name: String
        let object: String?
        let sourceID: String?

        var description: String { "\(name)(\(object ?? sourceID ?? "nil"))" }

        static func loaded(_ key: String) -> Event { .init(name: Notification.Name.sourceArrived.rawValue, object: key, sourceID: nil) }
        static func unloaded(_ key: String) -> Event { .init(name: Notification.Name.sourceLeft.rawValue, object: key, sourceID: nil) }
        static let updateList = Event(name: Notification.Name.sourcesChanged.rawValue, object: nil, sourceID: nil)
        static func removed(_ key: String) -> Event { .init(name: "Honbako.SourceSetup.Removed", object: nil, sourceID: key) }
    }

    final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Event] = []
        private var tokens: [NSObjectProtocol] = []

        init() {
            let names: [Notification.Name] = [.sourceArrived, .sourceLeft, .sourcesChanged, .init("Honbako.SourceSetup.Removed")]
            for name in names {
                tokens.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                    let event = Event(name: note.name.rawValue, object: note.object as? String, sourceID: note.userInfo?["sourceID"] as? String)
                    self?.lock.withLock { self?.all.append(event) }
                })
            }
        }

        deinit { tokens.forEach(NotificationCenter.default.removeObserver) }

        func events(about keys: Set<String>) -> [Event] {
            lock.withLock { all }.filter { event in
                event == .updateList || keys.contains(event.object ?? event.sourceID ?? "")
            }
        }

        func reset() { lock.withLock { all = [] } }
    }

    private var manager: SourceList { SourceList.shared }

    private func uniqueName(_ prefix: String) -> String {
        "\(prefix) \(UUID().uuidString.prefix(8))"
    }

    private func encodedName(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: " ", with: "-")
    }

    private struct Row: Sendable { let id, apiVersion, path: String?, customSource: Data? }

    private func storedRow(_ key: String) async -> Row? {
        await LibraryDatabase.shared.container.offMain { context in
            SavedSource.row(key, in: context).map { .init(id: $0.id, apiVersion: $0.apiVersion, path: $0.path, customSource: $0.customSource as? Data) }
        }
    }

    private func storedRowCount(_ key: String) async -> Int {
        await LibraryDatabase.shared.container.offMain { context in
            let request = SourceRow.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", key)
            let count = try? context.count(for: request)
            return count ?? 0
        }
    }

    private func cleanUp(_ keys: [String]) async {
        for key in keys {
            await manager.remove(key)
            SourceKey.forgetSettings(of: key)
        }
    }

    @Test("Server sources get <prefix>.<lowercased name with spaces as dashes> keys")
    func serverKeyScheme() async throws {
        await manager.ready()
        let name = uniqueName("Contract Library")
        let server = try #require(URL(string: "https://komga.example.test/library"))
        var created: [String] = []
        let komga = try #require(await manager.add(.komga, named: name, at: server))
        created.append(komga)
        let kavita = try #require(await manager.add(.kavita, named: name, at: server))
        created.append(kavita)
        #expect(komga == "komga.\(encodedName(name))")
        #expect(kavita == "kavita.\(encodedName(name))")
        #expect(komga.hasPrefix("komga.contract-library-"))
        #expect(!komga.contains(" "))
        #expect(komga == komga.lowercased())
        await cleanUp(created)
    }

    @Test("Only spaces are replaced; other characters, including dots and non-ASCII, pass through")
    func nameEncodingKeepsOtherCharacters() async throws {
        await manager.ready()
        let suffix = UUID().uuidString.prefix(6).lowercased()
        let name = "Ma  Bibliothèque 本棚 v1.2_\(suffix)"
        let key = try #require(await manager.add(.komga, named: name, at: URL(string: "https://k.example.test")!))
        #expect(key == "komga.ma--bibliothèque-本棚-v1.2_\(suffix)")
        let source = try #require(await manager.source(key))
        #expect(source.name == name)
        await cleanUp([key])
    }

    @Test("A taken key gets -1, -2, … appended to the encoded name")
    func uniquenessSuffix() async throws {
        await manager.ready()
        let name = uniqueName("Twin")
        let server = try #require(URL(string: "https://kavita.example.test"))
        let first = try #require(await manager.add(.kavita, named: name, at: server))
        let second = try #require(await manager.add(.kavita, named: name, at: server))
        let third = try #require(await manager.add(.kavita, named: name, at: server))
        #expect(first == "kavita.\(encodedName(name))")
        #expect(second == "\(first)-1")
        #expect(third == "\(first)-2")
        let komga = try #require(await manager.add(.komga, named: name, at: server))
        #expect(komga == "komga.\(encodedName(name))")
        await cleanUp([first, second, third, komga])
    }

    @Test("A disabled source's key also counts as taken")
    func disabledKeyIsTaken() async throws {
        await manager.ready()
        let name = uniqueName("Disabled Twin")
        let server = try #require(URL(string: "https://komga.example.test"))
        let first = try #require(await manager.add(.komga, named: name, at: server))
        await manager.turn(first, on: false)
        let second = try #require(await manager.add(.komga, named: name, at: server))
        #expect(second == "\(first)-1")
        await cleanUp([first, second])
        #expect(!Choices.sourcesOff.value.contains(first))
    }

    @Test("Creating a server source stores its server URL, login markers and Core Data row")
    func storedSettingsAndRow() async throws {
        await manager.ready()
        let name = uniqueName("Stored")
        let server = try #require(URL(string: "https://komga.example.test/base/"))
        let key = try #require(await manager.add(.komga, named: name, at: server, user: "placeholder-user", password: "placeholder-pass"))
        let defaults = UserDefaults.standard
        #expect(defaults.string(forKey: "\(key).server") == "https://komga.example.test/base")
        #expect(defaults.string(forKey: "\(key).login") == "logged_in")
        #expect(HonbakoSecrets.string(forKey: "\(key).login.username") == "placeholder-user")
        #expect(HonbakoSecrets.string(forKey: "\(key).login.password") == "placeholder-pass")

        let row = try #require(await storedRow(key))
        #expect(row.id == key)
        #expect(row.apiVersion == "0.7")
        #expect(row.path == nil)
        let expectedConfig = SavedSource(kind: .komga, key: key, name: name, address: "https://komga.example.test/base/")
        #expect(row.customSource == expectedConfig.bytes)
        #expect(await storedRowCount(key) == 1)

        let source = try #require(await manager.source(key))
        #expect(source.urls == [URL(string: "https://komga.example.test/base")!])

        await cleanUp([key])
        #expect(defaults.object(forKey: "\(key).server") == nil)
        #expect(defaults.object(forKey: "\(key).login") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(key).login.username") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(key).login.password") == nil)
        #expect(await storedRow(key) == nil)
    }

    @Test("Without credentials no login markers are written; a username alone marks the login")
    func loginMarkers() async throws {
        await manager.ready()
        let server = try #require(URL(string: "https://kavita.example.test"))
        let anonymous = try #require(await manager.add(.kavita, named: uniqueName("Anon"), at: server))
        let defaults = UserDefaults.standard
        #expect(defaults.string(forKey: "\(anonymous).server") == "https://kavita.example.test")
        #expect(defaults.object(forKey: "\(anonymous).login") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(anonymous).login.username") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(anonymous).login.password") == nil)

        let userOnly = try #require(await manager.add(.kavita, named: uniqueName("User"), at: server, user: "placeholder-user"))
        #expect(defaults.string(forKey: "\(userOnly).login") == "logged_in")
        #expect(HonbakoSecrets.string(forKey: "\(userOnly).login.username") == "placeholder-user")
        #expect(HonbakoSecrets.string(forKey: "\(userOnly).login.password") == nil)
        await cleanUp([anonymous, userOnly])
    }

    @Test("A created source is loaded, published to the store and listed with its info")
    func createdSourceIsLoaded() async throws {
        await manager.ready()
        let recorder = Recorder()
        let name = uniqueName("Loaded")
        let key = try #require(await manager.add(.komga, named: name, at: URL(string: "https://k.example.test")!))

        #expect(recorder.events(about: [key]) == [.loaded(key), .updateList])
        let source = try #require(await manager.source(key))
        #expect(source.key == key)
        #expect(source.name == name)
        #expect(source.provider is KomgaSource)
        #expect(await manager.sources().contains { $0.key == key })
        let storeHasIt = SourceList.opened(key) != nil
        #expect(storeHasIt)

        let info = try #require(await manager.entries(withExtensions: false).first { $0.key == key })
        #expect(info.name == name)
        #expect(info.languages == ["multi"])
        #expect(!info.isOff)

        await cleanUp([key])
    }

    @Test("A source row that can't load is not an installed source info, so a backup restore reports it missing")
    func unloadableRowIsNotInstalled() async throws {
        await manager.ready()
        let key = "komga.unloadable-\(UUID().uuidString.prefix(8).lowercased())"
        let saved = await LibraryDatabase.shared.container.offMain { context in
            let row = SourceRow(context: context)
            row.id = key
            row.customSource = Data("not a source configuration".utf8) as NSData
            return context.keep("unloadable source test")
        }
        #expect(saved)
        #expect(await storedRow(key) != nil)
        #expect(await manager.entries(withExtensions: false).contains { $0.key == key } == false)
        await LibraryDatabase.shared.container.offMain { context in
            SavedSource.row(key, in: context).map(context.delete)
            _ = context.keep("unloadable source test")
        }
    }

    @Test("Source infos and sorted loaded sources order by language, then case-insensitive name")
    func sorting() async throws {
        await manager.ready()
        let tag = UUID().uuidString.prefix(6)
        let server = try #require(URL(string: "https://k.example.test"))
        let names = ["zz Sort \(tag) b", "ZZ Sort \(tag) A", "zz Sort \(tag) c"]
        var keys: [String] = []
        for name in names {
            keys.append(try #require(await manager.add(.komga, named: name, at: server)))
        }
        let ours = Set(keys)
        let infoOrder = await manager.entries(withExtensions: false).filter { ours.contains($0.key) }.map(\.name)
        #expect(infoOrder == ["ZZ Sort \(tag) A", "zz Sort \(tag) b", "zz Sort \(tag) c"])
        let loadedOrder = await manager.sources().filter { ours.contains($0.key) }.map(\.name)
        #expect(loadedOrder == infoOrder)
        await cleanUp(keys)
    }

    @Test("The retired guides no longer have a source")
    func retiredGuides() async {
        #expect(await manager.source(HonbakoRetiredGuides.sourceKey) == nil)
    }

    @Test("Unknown keys resolve to no source")
    func unknownKey() async {
        #expect(await manager.source("komga.does-not-exist-\(UUID().uuidString)") == nil)
    }

    @Test("Disabling unloads a source but keeps its row; enabling loads it again")
    func disableAndEnable() async throws {
        await manager.ready()
        let key = try #require(await manager.add(.komga, named: uniqueName("Toggle"), at: URL(string: "https://k.example.test")!))
        let recorder = Recorder()

        await manager.turn(key, on: false)
        #expect(recorder.events(about: [key]) == [.unloaded(key), .updateList])
        #expect(Choices.sourcesOff.value.contains(key))
        #expect(await manager.source(key) == nil)
        #expect(await storedRow(key) != nil)
        #expect(await manager.entries(withExtensions: false).first { $0.key == key }?.isOff == true)
        #expect(await manager.entries(withExtensions: false).contains { $0.key == key && !$0.isOff } == false)
        #expect(!SourceList.isOpen(key))

        recorder.reset()
        await manager.turn(key, on: false)
        #expect(recorder.events(about: [key]).isEmpty)

        await manager.turn(key, on: true)
        #expect(recorder.events(about: [key]) == [.loaded(key), .updateList])
        #expect(!Choices.sourcesOff.value.contains(key))
        #expect(await manager.source(key)?.key == key)
        #expect(await manager.entries(withExtensions: false).contains { $0.key == key && !$0.isOff })

        recorder.reset()
        await manager.turn(key, on: true)
        #expect(recorder.events(about: [key]).isEmpty)

        await cleanUp([key])
    }

    @Test("Removing a source deletes its row and settings, unpins and re-enables it, and announces the removal")
    func removal() async throws {
        await manager.ready()
        let key = try #require(await manager.add(.kavita, named: uniqueName("Removed"), at: URL(string: "https://k.example.test")!, user: "placeholder-user"))
        HonbakoSecrets.set("x", forKey: "\(key).apiKey")
        Choices.sourcesOnTop.value = Choices.sourcesOnTop.value + [key]
        await manager.turn(key, on: false)
        let recorder = Recorder()

        await manager.remove(key)

        #expect(recorder.events(about: [key]) == [.removed(key), .unloaded(key), .updateList])
        #expect(await storedRow(key) == nil)
        #expect(await manager.source(key) == nil)
        #expect(!Choices.sourcesOnTop.value.contains(key))
        #expect(!Choices.sourcesOff.value.contains(key))
        #expect(HonbakoSecrets.string(forKey: "\(key).apiKey") == nil)
        #expect(UserDefaults.standard.object(forKey: "\(key).server") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(key).login.username") == nil)
        #expect(await manager.entries(withExtensions: false).contains { $0.key == key } == false)
    }

    @Test("Removing an unknown key does nothing and posts nothing")
    func removeUnknown() async {
        await manager.ready()
        let key = "komga.missing-\(UUID().uuidString.lowercased())"
        let recorder = Recorder()
        await manager.remove(key)
        #expect(recorder.events(about: [key]) == [])
    }

    @Test("forgetSettings removes every UserDefaults key that starts with the source key")
    func removeSettings() {
        let key = "kavita.contract-settings-\(UUID().uuidString.prefix(8).lowercased())"
        let defaults = UserDefaults.standard
        defaults.set("a", forKey: "\(key).server")
        defaults.set(["x"], forKey: "\(key).languages")
        defaults.set(true, forKey: "\(key).someToggle")
        defaults.set("keep", forKey: "contract.unrelated.\(key)")
        defer { defaults.removeObject(forKey: "contract.unrelated.\(key)") }
        SourceKey.forgetSettings(of: key)
        #expect(defaults.object(forKey: "\(key).server") == nil)
        #expect(defaults.object(forKey: "\(key).languages") == nil)
        #expect(defaults.object(forKey: "\(key).someToggle") == nil)
        #expect(defaults.string(forKey: "contract.unrelated.\(key)") == "keep")
    }

    @Test("A new name or address is saved, and the source is opened again with it")
    func changing() async throws {
        await manager.ready()
        let key = try #require(await manager.add(.komga, named: uniqueName("Before"), at: URL(string: "https://k.example.test")!))
        let recorder = Recorder()
        await manager.change(key, name: "After Rename")
        #expect(await storedRow(key)?.customSource == SavedSource(kind: .komga, key: key, name: "After Rename", address: "https://k.example.test").bytes)
        #expect(await manager.source(key)?.name == "After Rename")
        #expect(recorder.events(about: [key]) == [.loaded(key), .updateList])
        #expect(await manager.entries().first { $0.key == key }?.name == "After Rename")

        await manager.change(key, address: "https://k2.example.test")
        #expect(await storedRow(key)?.customSource == SavedSource(kind: .komga, key: key, name: "After Rename", address: "https://k2.example.test").bytes)

        recorder.reset()
        let open = await manager.source(key)
        await manager.change(key, name: "After Rename", address: "https://k2.example.test")
        #expect(recorder.events(about: [key]).isEmpty)
        #expect(await manager.source(key) === open)

        await manager.turn(key, on: false)
        await manager.change(key, name: "Quietly")
        #expect(await manager.source(key) == nil)
        #expect(await manager.entries().first { $0.key == key }?.name == "Quietly")

        await manager.change("komga.missing-\(UUID().uuidString)", name: "Nobody")
        await cleanUp([key])
    }

    @Test("Adding and removing at the same moment never hands out a key twice or loses a source")
    func changesTakeTurns() async throws {
        await manager.ready()
        let name = uniqueName("Rush")
        let keys = await withTaskGroup(of: String?.self) { group in
            for _ in 0..<8 { group.addTask { await SourceList.shared.add(.komga, named: name, at: URL(string: "https://k.example.test")!) } }
            return await group.reduce(into: [String]()) { if let key = $1 { $0.append(key) } }
        }
        #expect(Set(keys).count == 8)
        await withTaskGroup(of: Void.self) { group in
            for key in keys.prefix(4) { group.addTask { await SourceList.shared.remove(key) } }
            for key in keys.suffix(4) { group.addTask { await SourceList.shared.turn(key, on: false) } }
        }
        let left = await manager.entries().filter { keys.contains($0.key) }
        #expect(Set(left.map(\.key)) == Set(keys.suffix(4)))
        #expect(!left.contains { !$0.isOff })
        #expect(!keys.contains { SourceList.isOpen($0) })
        await cleanUp(keys)
    }

    @Test("Sources from another device come without a sign-in, switched off if they were, and never over one that is here")
    func adopting() async throws {
        await manager.ready()
        let here = try #require(await manager.add(.komga, named: uniqueName("Here"), at: URL(string: "https://here.example.test")!))
        let on = "kavita.adopted-\(UUID().uuidString.prefix(8).lowercased())", off = on + "-off"
        await manager.adopt([(SavedSource(kind: .komga, key: here, name: "Elsewhere", address: "https://elsewhere.example.test"), false),
                             (SavedSource(kind: .kavita, key: on, name: "On", address: "https://on.example.test"), false),
                             (SavedSource(kind: .kavita, key: off, name: "Off", address: "https://off.example.test"), true)])
        #expect(await SavedSource.find(here)?.address == "https://here.example.test")
        #expect(await manager.source(on)?.name == "On")
        #expect(UserDefaults.standard.string(forKey: on + ".server") == "https://on.example.test")
        #expect(UserDefaults.standard.object(forKey: on + ".login") == nil)
        #expect(await manager.source(off) == nil)
        #expect(await manager.entries().first { $0.key == off }?.isOff == true)
        await cleanUp([here, on, off])
    }

    @Test("reloadSources reloads stored rows and announces each loaded key")
    func reload() async throws {
        await manager.ready()
        let key = try #require(await manager.add(.kavita, named: uniqueName("Reload"), at: URL(string: "https://k.example.test")!))
        let recorder = Recorder()
        await manager.reopen()
        let events = recorder.events(about: [key])
        #expect(events.contains(.loaded(key)))
        #expect(events.last == .updateList)
        #expect(await manager.source(key)?.key == key)
        await cleanUp([key])
    }

    @Test("Only the external-source build loads or refreshes Suwayomi extension catalogs")
    func suwayomiExtensionSources() async throws {
        await manager.ready()
        let server = ContractServer("extension-catalog") { _ in nil }
        defer { server.close() }
        let name = uniqueName("Suwa")
        let serverKey = "suwayomi.\(encodedName(name))"
        let alphaKey = "\(serverKey).src.101"
        let betaKey = "\(serverKey).src.202"
        let cached = [
            SuwayomiExtensionSourceInfo(id: "101", name: "A", displayName: "Alpha", lang: "en", isNsfw: false, packageLang: "en"),
            SuwayomiExtensionSourceInfo(id: "202", name: "B", displayName: "Beta", lang: "ja", isNsfw: true, packageLang: "ja"),
        ]
        SuwayomiExtensionSources.store(cached, server: serverKey)
        let key = try #require(await manager.add(.suwayomi, named: name, at: server.url()))
        #expect(key == serverKey)
        #expect(SourceKey.isSuwayomiServer(key))

        let enabled = HonbakoSourceScope.externalSourcesEnabled
        #expect((await manager.source(alphaKey) != nil) == enabled, "Creation respects the build scope")
        await manager.reopen()
        #expect(await manager.source(key)?.key == key, "Both builds load the personal server")
        #expect(await manager.source(alphaKey)?.name == (enabled ? "Alpha" : nil))
        #expect(await manager.source(betaKey)?.contentRating == (enabled ? .containsNsfw : nil))
        await manager.turn(key, on: false)
        #expect(await manager.source(alphaKey) == nil)
        await manager.turn(key, on: true)
        #expect((await manager.source(alphaKey) != nil) == enabled, "Re-enabling respects the build scope")

        server.replace { request in
            guard request.graphQL?.operationName == "ExtensionSources" else { return nil }
            return .json("""
                {"data":{"sources":{"nodes":[
                    {"id":"101","name":"A","displayName":"Fresh Alpha","lang":"en","isNsfw":false,"extension":{"lang":"en"}},
                    {"id":"202","name":"B","displayName":"Beta","lang":"ja","isNsfw":true,"extension":{"lang":"ja"}}
                ]}}}
                """)
        }
        await manager.refreshServers([key])
        let didRequestCatalog = server.requests.contains { $0.graphQL?.operationName == "ExtensionSources" }
        #expect(didRequestCatalog == enabled)
        #expect(await manager.source(alphaKey)?.name == (enabled ? "Fresh Alpha" : nil))
        let infoKeys = Set(await manager.entries(withExtensions: false).map(\.key))
        #expect(infoKeys.contains(key))
        #expect(!infoKeys.contains(alphaKey))

        let recorder = Recorder()
        await manager.remove(key)
        let events = recorder.events(about: [key, alphaKey, betaKey])
        #expect(events.first == .removed(key))
        #expect(events.dropFirst().first == .unloaded(key))
        let expectedUnloads: Set<Event> = enabled ? [.unloaded(alphaKey), .unloaded(betaKey)] : []
        #expect(Set(events.dropFirst(2).dropLast()) == expectedUnloads)
        #expect(events.last == .updateList)
        #expect(await manager.source(alphaKey) == nil)
        #expect(await manager.source(betaKey) == nil)
        #expect(SuwayomiExtensionSources.cached(server: key).isEmpty)
    }

    @Test("Creating the local source uses the fixed key \"local\" and no server settings")
    func localSource() async throws {
        await manager.ready()
        let wasInstalled = await storedRow("local") != nil
        if wasInstalled { await manager.remove("local") }
        let recorder = Recorder()

        let key = await manager.add(.files)
        #expect(key == "local")
        #expect(recorder.events(about: ["local"]) == [.loaded("local"), .updateList])
        let row = try #require(await storedRow("local"))
        #expect(row.customSource == Data([2]))
        #expect(row.apiVersion == "0.7")
        #expect(UserDefaults.standard.object(forKey: "local.server") == nil)
        let source = try #require(await manager.source("local"))
        #expect(source.provider is FilesSource)
        #expect(SourceList.isOpen("local"))
        let info = try #require(await manager.entries(withExtensions: false).first { $0.key == "local" })
        #expect(info.name == NSLocalizedString("general.myFiles"))

        if !wasInstalled {
            await manager.remove("local")
            #expect(SourceList.isOpen("local") == false)
        }
    }

    @Test("A file opened from another app has somewhere to go, also before the first import and when My Files is off")
    func filesAreReady() async throws {
        await manager.ready()
        let wasInstalled = await storedRow("local") != nil
        if wasInstalled { await manager.remove("local") }
        #expect(SourceList.isOpen("local") == false)
        #expect(await manager.hasFiles())
        #expect(SourceList.isOpen("local"))

        await manager.turn("local", on: false)
        #expect(SourceList.isOpen("local") == false)
        #expect(await manager.hasFiles())
        #expect(SourceList.isOpen("local"))
        if !wasInstalled { await manager.remove("local") }
    }

    @Test("iOS knows every kind of file the app says it opens, and the app can open each")
    func openableFiles() throws {
        let claims = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]])
        let types = claims.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }
        #expect(types.contains("vnd.comicbook-zip"))
        let borrowed: Set = ["public.cbz-archive", "cx.c3.cbz-archive", "com.yacreader.yacreader.cbz", "com.apple.ibooks.epub"]
        #expect(borrowed.isSubset(of: types))
        #expect(types.contains("org.idpf.epub-folder"), "An EPUB can be a folder, as Books keeps one in iCloud Drive")
        for type in types where !borrowed.contains(type) || UTType(type) != nil {
            let known = try #require(UTType(type), "\(type) is not declared")
            let ending = try #require(known.preferredFilenameExtension)
            #expect(ending == "aib" || BookFile.Kind(rawValue: ending) != nil, "Nothing opens a .\(ending)")
        }
        let cbz = try #require(UTType(filenameExtension: "cbz"))
        #expect(!cbz.isDynamic && cbz.conforms(to: .data))
        #expect(!cbz.conforms(to: .archive), "Files unpacks an archive that is tapped, and doesn't offer the app")
    }
}
