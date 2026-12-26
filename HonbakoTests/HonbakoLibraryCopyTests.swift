@testable import Honbako
import CoreData
import Foundation
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoLibraryCopyTests {
    private final class Marker {}
    private typealias Row = LibraryCopy.Row

    private func released() throws -> LibraryCopy {
        let file = try #require(Bundle(for: Marker.self).url(forResource: "library-copy-1.0.2", withExtension: "aib"))
        return try #require(LibraryCopy(contentsOf: file))
    }

    private func rows(_ context: NSManagedObjectContext) throws -> [LibraryCopy.Part: [Row]] {
        try LibraryCopy.rows(of: LibraryCopy.Part.allCases, in: context)
    }

    private func sorted(_ rows: [Row], _ part: LibraryCopy.Part) -> [NSDictionary] {
        rows.sorted { "\(part.identity(of: $0) ?? [])" < "\(part.identity(of: $1) ?? [])" }.map { $0 as NSDictionary }
    }

    private func withDefaults(_ work: (UserDefaults) throws -> Void) throws {
        let suite = "HonbakoLibraryCopyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try work(defaults)
    }

    @Test("A copy made by version 1.0.2 goes into an empty library whole, and comes out the same")
    func releasedCopy() throws {
        let copy = try released()
        #expect(copy.isAutomatic)
        #expect(copy.rows.mapValues(\.count) == Dictionary(uniqueKeysWithValues: LibraryCopy.Part.allCases.map { ($0, 2) }))
        try withContractStore { store in
            try LibraryReturn.run(copy, in: store.context)
            let back = try rows(store.freshContext())
            for part in LibraryCopy.Part.allCases where part != .sources {
                let expected = sorted(copy.rows[part] ?? [], part), found = sorted(back[part] ?? [], part)
                #expect(found.count == expected.count, "\(part)")
                for (row, other) in zip(expected, found) {
                    for (name, value) in row {
                        #expect(other[name] as? NSObject == value as? NSObject, "\(part) \(name)")
                    }
                }
            }
            #expect(back[.sources]?.count == 1, "Of the source that needs no setup there is only the name")
            #expect(back[.sources]?.first?["config"] as? Data == Data([1, 2, 3]))

            let chapters = try store.context.fetch(NSFetchRequest<ChapterRow>(entityName: "Chapter"))
            #expect(chapters.allSatisfy { $0.manga?.id == $0.mangaId && $0.history?.chapterId == $0.id && $0.mangaUpdate?.chapterId == $0.id })
        }
    }

    @Test("What is written is read again, dates and bytes included")
    func fileThereAndBack() throws {
        var copy = try released()
        copy.settings?["Library.bytes"] = Data([9, 8])
        let again = try #require(LibraryCopy(copy.file()))
        #expect(again.made == copy.made && again.isAutomatic)
        #expect(again.settings.map { $0 as NSDictionary } == copy.settings.map { $0 as NSDictionary })
        for part in LibraryCopy.Part.allCases {
            #expect(sorted(again.rows[part] ?? [], part) == sorted(copy.rows[part] ?? [], part), "\(part)")
        }
        let plain = try #require(PropertyListSerialization.propertyList(from: copy.file(), format: nil) as? Row)
        #expect((plain["sources"] as? [Any])?.contains { $0 as? String == "plain" } == true, "Earlier versions expect a name alone")
    }

    @Test("The JSON of the first versions still opens; a part left out isn't an empty one")
    func firstVersions() throws {
        let copy = try #require(LibraryCopy(Data("""
        {"date": 1234, "library": [], "categories": ["Shelf"],
         "sources": ["old", {"id": "set-up", "apiVersion": 17, "config": "AQI="}]}
        """.utf8)))
        #expect(copy.made == Date(timeIntervalSince1970: 1234))
        #expect(!copy.isAutomatic)
        #expect(copy.rows[.shelf]?.isEmpty == true)
        #expect(copy.rows[.history] == nil)
        #expect(copy.rows[.tags]?.first?["title"] as? String == "Shelf")
        #expect(copy.rows[.sources]?.map { $0["id"] as? String } == ["old", "set-up"])
        #expect(CopiedValue.bytes(copy.rows[.sources]?.last?["config"]) == Data([1, 2]))
    }

    @Test("Other files aren't copies", arguments: ["", "PK", "[]", "{}", #"{"date": 12}"#, #"{"library": []}"#])
    func otherFiles(text: String) { #expect(LibraryCopy(Data(text.utf8)) == nil) }

    @Test("Books that are here keep what is theirs; books the copy doesn't have go, and added sources stay")
    func intoALibrary() throws {
        try withContractStore { store in
            let known = store.series(.init(sourceKey: "s", mangaKey: "m1"), title: "Changed since", inLibrary: true)
            store.series(.init(sourceKey: "s", mangaKey: "added"), title: "Added since", inLibrary: true)
            let source = SourceRow(context: store.context)
            source.id = "added.source"
            try store.save()
            try LibraryReturn.run(released(), in: store.context)
            #expect(known.title == "title-1" && !known.isDeleted, "The same row, or what hangs on it would be lost")
            #expect(store.storedCount("Manga") == 2 && store.storedCount("LibraryManga") == 2)
            #expect(store.storedCount("Source") == 2)
            store.context.refreshAllObjects()
            let watch = NotificationCenter.default.addObserver(forName: .NSManagedObjectContextWillSave, object: store.context, queue: nil) { _ in
                Issue.record("Written again")
            }
            defer { NotificationCenter.default.removeObserver(watch) }
            try LibraryReturn.run(released(), in: store.context)
        }
    }

    @Test("A part the copy leaves out is left alone")
    func partLeftOut() throws {
        try withContractStore { store in
            store.category("Mine", sort: 1)
            store.series(.init(sourceKey: "s", mangaKey: "here"))
            try store.save()
            var copy = LibraryCopy()
            copy.rows[.books] = []
            try LibraryReturn.run(copy, in: store.context)
            #expect(store.storedCount("Category") == 1)
            #expect(store.storedCount("Manga") == 0)
        }
    }

    @Test("Damaged rows, and rows about nothing, are left out without losing the others")
    func damagedRows() throws {
        try withContractStore { store in
            var copy = try released()
            let twice = try #require(copy.rows[.books]?.first)
            copy.rows[.books]?.append(["title": "No source"])
            copy.rows[.books]?.append(["sourceId": "s", "id": 12, "title": "Wrong kind"])
            copy.rows[.books]?.append(twice)
            copy.rows[.shelf]?.append(["sourceId": "s", "mangaId": "gone"])
            copy.rows[.history]?.append(["sourceId": "s", "mangaId": "m1"])
            copy.rows[.sources]?.append(["id": "broken", "apiVersion": "1", "config": "not bytes"])
            try LibraryReturn.run(copy, in: store.context)
            for entity in ["Manga", "LibraryManga", "History", "ReadingSession", "Vocab", "Track"] {
                #expect(store.storedCount(entity) == 2, "\(entity)")
            }
            #expect(store.storedCount("Source") == 1)
        }
    }

    @Test("Settings of the app and of copied sources go along; logins, and signs of them, don't")
    func settingsTaken() throws {
        try withDefaults { defaults in
            let kept: Row = ["Reader.readingMode": "webtoon", "Library.bytes": Data([1]), "komga.copy.server": "http://server.test", "Browse.list": ["a"]]
            let left: Row = [
                "General.icloudSync": true, "Browse.sourceLists": ["x"], "Flag.x": true, "Data.x": 1, "komga.other.server": "x", "Readers": 1,
                "komga.copy.login": "logged_in", "komga.copy.login_oidc": "logged_in", "komga.copy.login.password": "x", "komga.copy.token": "x"
            ]
            for (key, value) in kept.merging(left, uniquingKeysWith: { first, _ in first }) { defaults.set(value, forKey: key) }
            let taken = CopiedSettings.taken(from: defaults, sources: ["komga.copy"])
            for (key, value) in kept { #expect(taken[key] as? NSObject == value as? NSObject, "\(key)") }
            for key in left.keys { #expect(taken[key] == nil, "\(key)") }
        }
    }

    @Test("Settings come back as they were, and an older copy's logins go to the Keychain")
    func settingsPut() throws {
        let source = "komga.copy-\(UUID().uuidString.prefix(6).lowercased())"
        defer { HonbakoSecrets.removeAll(prefix: source) }
        try withDefaults { defaults in
            var settings = try #require(released().settings)
            settings["\(source).login.password"] = "placeholder-pass"
            settings["\(source).login.username"] = 3
            settings["\(source).apiKey"] = ["aidokuData": Data("placeholder-key".utf8).base64EncodedString()]
            settings["elsewhere.setting"] = true
            settings["General.icloudSync"] = false
            CopiedSettings.put(settings, sources: [source], into: defaults)
            #expect(defaults.string(forKey: "Reader.readingMode") == "webtoon")
            #expect(defaults.integer(forKey: "Reader.pagesToPreload") == 3)
            #expect(defaults.double(forKey: "Reader.madeUpNumber") == 1.5)
            #expect(defaults.data(forKey: "Library.madeUpBytes") == Data([9, 8]), "Unwrapped")
            #expect(defaults.stringArray(forKey: "Browse.pinnedList") == ["one", "two"])
            for key in ["\(source).login.password", "\(source).login.username", "\(source).apiKey", "elsewhere.setting", "komga.1.useChapters"] {
                #expect(defaults.object(forKey: key) == nil, "\(key)")
            }
            #expect(defaults.object(forKey: "General.icloudSync") as? Bool != false)
            #expect(HonbakoSecrets.string(forKey: "\(source).login.password", defaults: defaults) == "placeholder-pass")
            #expect(HonbakoSecrets.string(forKey: "\(source).login.username", defaults: defaults) == nil)
            #expect(HonbakoSecrets.string(forKey: "\(source).apiKey", defaults: defaults) == "placeholder-key")
        }
    }

    @Test("One copy a day; the latest four stay, whatever they are called, and the reader's own aren't touched")
    func everyDay() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "HonbakoLibraryCopyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        func names() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<5 {
            var copy = LibraryCopy(made: start.addingTimeInterval(Double(index) * 60))
            copy.isAutomatic = true
            copy.rows[.books] = []
            try copy.file().write(to: folder.appending(path: "aidoku_\(index).aib"))
        }
        var own = LibraryCopy(made: start.addingTimeInterval(-9_999))
        own.rows[.books] = []
        try own.file().write(to: folder.appending(path: "mine.aib"))

        let copies = LibraryCopies(folder: folder, defaults: defaults), now = start.addingTimeInterval(3_600)
        await copies.keepUp(now: now)
        let today = LibraryCopies.fileName(now)
        #expect(today.hasPrefix("honbako_") && today.hasSuffix(".aib"))
        #expect(try names() == ["mine.aib", "aidoku_2.aib", "aidoku_3.aib", "aidoku_4.aib", today])
        let made = try #require(copies.open(folder.appending(path: today)))
        #expect(made.isAutomatic && made.made == now && made.rows[.news] == nil && made.rows[.books] != nil)

        await copies.keepUp(now: now.addingTimeInterval(86_399))
        #expect(try names().count == 5, "Not a day later yet")
        defaults.set(false, forKey: "AutomaticBackups.enabled")
        await copies.keepUp(now: now.addingTimeInterval(200_000))
        #expect(try names().count == 5, "Turned off in an earlier version")
        defaults.removeObject(forKey: "AutomaticBackups.enabled")
        await copies.keepUp(now: now.addingTimeInterval(86_401))
        #expect(try names() == ["mine.aib", "aidoku_3.aib", "aidoku_4.aib", today, LibraryCopies.fileName(now.addingTimeInterval(86_401))])
    }
}
