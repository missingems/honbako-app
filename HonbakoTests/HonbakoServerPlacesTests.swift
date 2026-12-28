@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@Suite(.serialized)
struct HonbakoServerPlacesTests {
    private actor Shelf: ServerMemory {
        private(set) var told: [Int] = [], firstDay: Date?
        private let failing: Set<Int>, failure: any Error
        private let started: AsyncStream<Void>.Continuation?, hold: AsyncStream<Void>?

        init(failing: Set<Int>, as failure: any Error = URLError(.networkConnectionLost), started: AsyncStream<Void>.Continuation? = nil, hold: AsyncStream<Void>? = nil) {
            (self.failing, self.failure, self.started, self.hold) = (failing, failure, started, hold)
        }

        func find() {}
        func places() -> [String: ReadingPlace] { [:] }
        func markRead(upTo _: Float) {}
        func keep(_ place: ReadingPlace, in _: String) async throws {
            told.append(place.page)
            if told.count == 1 {
                firstDay = place.at
                started?.yield()
                _ = await hold?.first { _ in true }
            }
            if failing.contains(place.page) { throw failure }
        }
    }

    private func withDefaults(_ waiting: String, _ work: (UserDefaults) async throws -> Void) async throws {
        let suite = "HonbakoServerPlacesTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(Data(#"{"pendingPageUpdates":[\#(waiting)]}"#.utf8), forKey: PlacesToSend.key)
        do { try await work(defaults) } catch { defaults.removePersistentDomain(forName: suite); throw error }
        defaults.removePersistentDomain(forName: suite)
    }

    private func note(_ page: Int, of series: MangaIdentifier, link: String = "far", more: String = "") -> String {
        #"{"trackerId":"shelf","trackId":"\#(link)","chapterId":{"sourceKey":"\#(series.sourceKey)","mangaKey":"\#(series.mangaKey)","chapterKey":"a"},"#
            + #""progress":{"completed":false,"page":\#(page)\#(more)},"failCount":0}"#
    }

    private func waiting(_ defaults: UserDefaults) throws -> [[String: Any]] {
        let data = try #require(defaults.data(forKey: PlacesToSend.key))
        return try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["pendingPageUpdates"] as? [[String: Any]])
    }

    @Test("A place that fails on its way doesn't undo the later one for its chapter, which goes in the same round", .sharedStore, .timeLimit(.minutes(1)))
    func laterPlaceWins() async throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let series = scope.series("series")
        scope.write { $0.book(series).link("far", to: "shelf", title: nil) }
        try await withDefaults(note(1, of: series, more: #","date":42"#)) { defaults in
            let started = AsyncStream<Void>.makeStream(), hold = AsyncStream<Void>.makeStream()
            let shelf = Shelf(failing: [1], started: started.continuation, hold: hold.stream)
            let places = ServerPlaces(defaults: defaults) { server, _ in server == "shelf" ? shelf : nil }
            async let round: Void = places.send()
            _ = await started.stream.first { _ in true }
            await places.tell(.init(page: 2, isFinished: false), in: ["a", "b"], of: series)
            #expect(await shelf.told == [1])
            #expect(await shelf.firstDay == Date(timeIntervalSinceReferenceDate: 42))
            let count = try waiting(defaults).count
            #expect(count == 2)
            hold.continuation.finish()
            await round
            #expect(await shelf.told == [1, 2, 2])
            let left = try waiting(defaults)
            #expect(left.isEmpty)
        }
    }

    @Test("A place is tried once a round and given up after three")
    func triesThreeTimes() async throws {
        try await withDefaults(note(3, of: .init(sourceKey: "s", mangaKey: "m"))) { defaults in
            let shelf = Shelf(failing: [3])
            let places = ServerPlaces(defaults: defaults) { _, _ in shelf }
            for round in 1...4 {
                await places.send()
                #expect(await shelf.told.count == min(round, 3))
                let failures = try waiting(defaults).map { $0["failCount"] as? Int }
                #expect(failures == (round < 3 ? [round] : []))
            }
        }
    }

    @Test("A server that doesn't answer, or wants a new sign-in, is tried once a round, and its places wait for it however long that takes",
          arguments: [SourceError.unreachable, .message("error.notSignedIn")])
    func waitsForASilentServer(failure: SourceError) async throws {
        let series = MangaIdentifier(sourceKey: "s", mangaKey: "m"), other = MangaIdentifier(sourceKey: "s", mangaKey: "n")
        let waitingForOff = note(3, of: series, link: "komga.off|1") + "," + note(4, of: other, link: "komga.off|2")
        try await withDefaults(waitingForOff + "," + note(5, of: series, link: "komga.on|1")) { defaults in
            let off = Shelf(failing: [3, 4], as: failure), on = Shelf(failing: [])
            let places = ServerPlaces(defaults: defaults) { _, link in link.hasPrefix("komga.on") ? on : off }
            for round in 1...5 {
                await places.send()
                #expect(await off.told == Array(repeating: 3, count: round), "The second isn't tried in vain")
                let failures = try waiting(defaults).map { $0["failCount"] as? Int }
                #expect(failures == [0, 0])
            }
            #expect(await on.told == [5], "Another server gets its own at once")
        }
    }

    @Test("Places for a server that is gone are dropped, and the others still go")
    func unknownServer() async throws {
        let series = MangaIdentifier(sourceKey: "s", mangaKey: "m")
        try await withDefaults(note(1, of: series, link: "gone") + "," + note(2, of: series)) { defaults in
            let shelf = Shelf(failing: [])
            let places = ServerPlaces(defaults: defaults) { _, link in link == "far" ? shelf : nil }
            await places.send()
            #expect(await shelf.told == [2])
            let left = try waiting(defaults)
            #expect(left.isEmpty)
        }
    }

    @Test("What a server knows is news unless it was read here later, or is finished here already")
    func news() {
        let early = Date(timeIntervalSince1970: 100), late = Date(timeIntervalSince1970: 200)
        func isNews(_ page: Int, _ finished: Bool, _ day: Date?, to known: ReadingPlace?) -> Bool {
            ServerPlaces.isNews(.init(page: page, isFinished: finished, at: day), to: known)
        }
        #expect(isNews(5, false, early, to: nil))
        #expect(!isNews(0, false, early, to: nil))
        #expect(isNews(5, false, late, to: .init(page: 9, isFinished: false, at: early)))
        #expect(!isNews(5, false, late, to: .init(page: 5, isFinished: false, at: early)), "What it was told from here comes back a little later")
        #expect(!isNews(5, false, late, to: .init(page: 5, isFinished: true, at: early)))
        #expect(isNews(5, true, late, to: .init(page: 5, isFinished: false, at: early)), "The same page, and finished since")
        #expect(isNews(5, false, late, to: .init(page: 9, isFinished: true, at: early)), "Read again there")
        #expect(!isNews(5, false, nil, to: .init(page: 9, isFinished: false, at: early)), "Nobody knows when")
        #expect(!isNews(5, false, early, to: .init(page: 1, isFinished: false, at: late)))
        #expect(!isNews(5, false, early, to: .init(page: 1, isFinished: false, at: early)))
        #expect(isNews(5, true, nil, to: .init(page: 1, isFinished: false, at: late)))
        #expect(!isNews(5, true, late, to: .init(page: 0, isFinished: true, at: early)))
    }

    @Test("A series that joins tells its server what was read, is noted once, and takes over the server's places", .sharedStore)
    func joining() async throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let source = "kavita.join-\(UUID().uuidString.prefix(8).lowercased())"
        let server = ContractServer("join") { request in
            switch request.path {
            case "/api/Series/volumes": .fixture("kavita-volumes")
            default: .json("true")
            }
        }
        UserDefaults.standard.set(server.origin, forKey: source + ".server")
        HonbakoSecrets.set("placeholder.jwt.token", forKey: source + ".token")
        let store = LibraryDatabase.shared
        let book = HonbakoKit.Manga(sourceKey: source, key: "12", title: "Joined")
        defer { server.close(); removeDefaults(prefix: source) }
        await store.seriesWrites.perform { context in
            let chapters = [HonbakoKit.Chapter(key: "511", chapterNumber: 3), .init(key: "501", chapterNumber: 1), .init(key: "522", chapterNumber: 5)]
            context.book(book.identifier).shelve(book, with: chapters)
            context.finish([.init(sourceKey: source, mangaKey: "12", chapterKey: "501")], on: Date())
            context.keep("test")
        }
        await ServerPlaces.shared.join(book)
        #expect(server.requests.map(\.path) == ["/api/Series/volumes", "/api/Tachiyomi/mark-chapter-until-as-read", "/api/Series/volumes"])
        #expect(server.requests[1].query == "seriesId=12&chapterNumber=1.0")
        server.resetRequests()
        await ServerPlaces.shared.join(book)
        #expect(server.requests.isEmpty, "Noted before")

        let (links, places) = await store.container.offMain { context in
            (context.book(book.identifier).links.map { [$0.trackerId, $0.id, $0.title] },
             Dictionary(uniqueKeysWithValues: context.book(book.identifier).bookmarks
                .map { ($0.chapterId, [Int($0.progress), $0.completed ? 1 : 0]) }))
        }
        #expect(links == [["kavita", source + "|12", "Joined"]])
        #expect(places["511"] == [13, 0], "Begun on the server")
        #expect(places["522"]?.last == 1, "Finished on the server")
        #expect(places["501"]?.last == 1)

        await ServerPlaces.forget(source: source)
        #expect(await store.container.offMain { $0.book(book.identifier).links.count } == 0)
        await Honbako.Shelf.remove([book.identifier])
        await store.change("test") { context in
            for row in context.book(book.identifier).bookmarks { context.delete(row) }
        }
    }

    @Test("Removing a source forgets its own series, whatever else is noted")
    func forgetting() async {
        let mark = UUID().uuidString.prefix(8).lowercased()
        let source = "suwayomi.forget-\(mark)", store = LibraryDatabase.shared
        let kept = ["suwayomi/\(source)-1|13", "suwayomi/\(source).src.811|70", "kavita/\(source)|14", "suwayomi/broken-\(mark)"]
        @Sendable func rows(_ context: NSManagedObjectContext) -> [LinkRow] {
            context.all(LinkRow.self).filter { $0.id?.contains(mark) == true }
        }
        await store.change("test") { context in
            for entry in kept + ["suwayomi/\(source)|11", "suwayomi/\(source)|12"] {
                let parts = entry.split(separator: "/").map(String.init)
                _ = context.book(.init(sourceKey: source, mangaKey: parts[1])).link(parts[1], to: parts[0], title: nil)
            }
        }
        await ServerPlaces.forget(source: source)
        let left = await store.container.offMain { context in Set(rows(context).map { "\($0.trackerId ?? "")/\($0.id ?? "")" }) }
        #expect(left == Set(kept))
        await store.change("test") { context in rows(context).forEach(context.delete) }
    }

    @Test("Removing a server in Settings forgets its series")
    func removingAServer() async throws {
        let server = ContractServer("places-remove") { _ in nil }
        defer { server.close() }
        let sources = SourceList.shared, store = LibraryDatabase.shared
        await sources.ready()
        let key = try #require(await sources.add(.suwayomi, named: "Remove \(UUID().uuidString.prefix(8))", at: server.url("/")))
        defer { removeDefaults(prefix: key) }
        await store.change("test") { context in
            _ = context.book(.init(sourceKey: key, mangaKey: "11")).link(key + "|11", to: "suwayomi", title: nil)
        }
        await sources.remove(key)
        #expect(await store.container.offMain { context in context.all(LinkRow.self, NSPredicate(format: "trackerId == %@", "suwayomi")).filter { $0.id == key + "|11" }.count } == 0)
    }
}
