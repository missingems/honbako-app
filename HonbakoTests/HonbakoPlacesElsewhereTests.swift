@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing
import UIKit

@Suite(.serialized)
struct HonbakoPlacesElsewhereTests {
    private final class Rig: @unchecked Sendable {
        let book: MangaIdentifier, server: ContractServer, defaults: UserDefaults, places: ServerPlaces
        private let suite = "HonbakoPlacesElsewhereTests.\(UUID())"

        init(_ kind: OwnServer, isNoted: Bool = true, _ answer: @escaping ContractServer.Handler) async throws {
            let source = "\(kind.rawValue).elsewhere-\(UUID().uuidString.prefix(8).lowercased())"
            book = .init(sourceKey: source, mangaKey: "12")
            server = ContractServer("elsewhere", handler: answer)
            defaults = try #require(UserDefaults(suiteName: suite))
            places = ServerPlaces(defaults: defaults)
            UserDefaults.standard.set(server.origin, forKey: source + ".server")
            HonbakoSecrets.set("reader@example.test", forKey: source + ".login.username")
            HonbakoSecrets.set("placeholder-pass", forKey: source + ".login.password")
            HonbakoSecrets.set("placeholder.token", forKey: source + ".token")
            let book = book
            await LibraryDatabase.shared.seriesWrites.perform { context in
                let manga = HonbakoKit.Manga(sourceKey: source, key: "12", title: "Elsewhere")
                context.book(book).shelve(manga, with: [.init(key: "2", chapterNumber: 2), .init(key: "1", chapterNumber: 1)])
                context.openBookmark(.init(sourceKey: source, mangaKey: "12", chapterKey: "1")).move(to: 3, of: 8, on: day(0))
                context.book(book).wasRead(on: day(0))
                if isNoted { context.book(book).link(source + "|12", to: kind.rawValue, title: "Elsewhere") }
                context.keep("test")
            }
        }

        func close() async {
            server.close()
            removeDefaults(prefix: book.sourceKey)
            defaults.removePersistentDomain(forName: suite)
            await ServerPlaces.forget(source: book.sourceKey)
            await Honbako.Shelf.remove([book])
            let book = book
            await LibraryDatabase.shared.change("test") { context in
                context.book(book).bookmarks.forEach(context.delete)
                context.book(book).chapters.forEach(context.delete)
                context.book(book).row.map(context.delete)
            }
        }

        func left(_ chapter: String = "1") async -> String {
            let id = ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: book.mangaKey, chapterKey: chapter)
            return await LibraryDatabase.shared.container.offMain { context in
                context.bookmark(of: id).map { "\($0.progress)\($0.completed ? " finished" : "")" } ?? "-"
            }
        }

        func lastRead() async -> Date? {
            let book = book
            return await LibraryDatabase.shared.container.offMain { $0.book(book).place?.lastRead }
        }
    }

    private func with(_ kind: OwnServer, isNoted: Bool = true, _ answer: @escaping ContractServer.Handler, _ work: (Rig) async throws -> Void) async throws {
        let rig = try await Rig(kind, isNoted: isNoted, answer)
        do { try await work(rig) } catch { await rig.close(); throw error }
        await rig.close()
    }

    private static func says(_ kind: OwnServer, page: Int, finished: Bool = false, at seconds: Int) -> ContractServer.Reply {
        let text = ISO8601DateFormatter().string(from: day(seconds))
        return switch kind {
        case .komga:
            .json(#"{"content":[{"id":"1","media":{"mediaProfile":"DIVINA"},"readProgress":{"page":\#(page),"completed":\#(finished),"lastModified":"\#(text)"}}]}"#)
        case .kavita:
            .json(#"[{"id":1,"chapters":[{"id":1,"number":"1","pages":8,"pagesRead":\#(finished ? 8 : page - 1),"lastReadingProgressUtc":"\#(text)"}]}]"#)
        case .suwayomi:
            .json(#"{"data":{"chapters":{"nodes":[{"id":1,"pageCount":8,"lastPageRead":\#(page - 1),"lastReadAt":"\#(Int(day(seconds).timeIntervalSince1970))","isRead":\#(finished)}]}}}"#)
        }
    }

    @Test("A later page there is taken over, an earlier one isn't, and what was told from here changes nothing",
          .sharedStore, arguments: OwnServer.allCases)
    func laterOneWins(kind: OwnServer) async throws {
        try await with(kind, { _ in Self.says(kind, page: 6, at: 50) }) { rig in
            #expect(await rig.places.catchUp(rig.book))
            #expect(await rig.left() == "6")
            #expect(await rig.lastRead() == day(50))

            for (reply, why) in [(Self.says(kind, page: 4, at: 20), "Read there before"), (Self.says(kind, page: 6, at: 90), "The same page")] {
                rig.server.replace { _ in reply }
                #expect(await rig.places.news(in: rig.book, olderThan: 0) == [:], "\(why)")
            }
            rig.server.replace { _ in Self.says(kind, page: 8, finished: true, at: 90) }
            let news = try #require(await rig.places.news(in: rig.book, olderThan: 0))
            #expect(news == ["1": .init(page: 8, isFinished: true, at: day(90))])
            #expect(await rig.left() == "6", "Only asked so far")
            await rig.places.take(news, in: rig.book)
            #expect(await rig.left() == "8 finished")

            rig.server.replace { _ in Self.says(kind, page: 2, at: 120) }
            #expect(await rig.places.catchUp(rig.book) == false, "Asked a moment ago")
            await rig.places.take(try #require(await rig.places.news(in: rig.book, olderThan: 0)), in: rig.book)
            #expect(await rig.left() == "2 finished", "Read again there, which doesn't make it unread")
        }
    }

    @Test("What is still to be sent is newer than what the server says", .sharedStore)
    func waitingPlaceStays() async throws {
        let isOn = Flag()
        try await with(.komga, { request in
            guard isOn.value else { return nil }
            return request.method == "GET" ? Self.says(.komga, page: 6, at: 9_000_000) : .json("{}")
        }) { rig in
            await rig.places.tell(.init(page: 3, isFinished: false), in: ["1"], of: rig.book)
            #expect(await rig.places.news(in: rig.book, olderThan: 0) == nil, "It is off")
            isOn.set()
            #expect(await rig.places.news(in: rig.book, olderThan: 0) == [:])
            try await waitUntil { rig.server.requests.contains { $0.method == "PATCH" && ($0.json as? [String: Any])?["page"] as? Int == 3 } }
        }
    }

    @Test("A slow server holds an opening book up for a moment only, and its answer is still there afterwards", .sharedStore, .timeLimit(.minutes(1)))
    func slowServer() async throws {
        let isReady = Flag()
        try await with(.komga, { _ in Self.says(.komga, page: 6, at: 50).when { isReady.value } }) { rig in
            let clock = ContinuousClock()
            let waited = await clock.measure { #expect(await rig.places.catchUp(rig.book, within: .milliseconds(200)) == false) }
            #expect(waited < .seconds(1))
            #expect(await clock.measure { _ = await rig.places.catchUp(rig.book) } < .milliseconds(150), "Not waited for again")
            async let late = rig.places.news(in: rig.book, olderThan: 60)
            isReady.set()
            #expect(await late?["1"]?.page == 6)
            #expect(rig.server.requests.count == 1, "One question for all who ask")
            #expect(await rig.left() == "3", "Nothing changes behind the reader's back")
        }
    }

    @Test("An answer that comes while the book is still opening isn't lost", .sharedStore, .timeLimit(.minutes(1)))
    func answerInBetween() async throws {
        let isReady = Flag()
        try await with(.komga, { _ in Self.says(.komga, page: 6, at: 50).when { isReady.value } }) { rig in
            #expect(await rig.places.catchUp(rig.book, within: .milliseconds(100)) == false)
            isReady.set()
            let key = rig.book.sourceKey
            for _ in 0..<300 where await ServerSyncStatus.shared.lastAnswer[key] == nil { try await Task.sleep(for: .milliseconds(10)) }
            try await Task.sleep(for: .milliseconds(100))
            #expect(await rig.places.news(in: rig.book, olderThan: 60)?["1"]?.page == 6)
            #expect(await rig.places.news(in: rig.book, olderThan: 60) == nil, "Heard now")
        }
    }

    @Test("A server told to keep to itself is neither asked nor told", .sharedStore)
    func switchedOff() async throws {
        try await with(.komga, { _ in Self.says(.komga, page: 6, at: 50) }) { rig in
            UserDefaults.standard.set(true, forKey: OwnServer.switchKey(of: rig.book.sourceKey))
            #expect(await rig.places.catchUp(rig.book) == false)
            await rig.places.tell(.init(page: 4, isFinished: false), in: ["1"], of: rig.book)
            #expect(rig.server.requests.isEmpty)
            #expect(await rig.left() == "3")
        }
    }

    @Test("A book added while its server was off joins the next time it is opened", .sharedStore)
    func joinsLater() async throws {
        try await with(.komga, isNoted: false, { request in
            request.path.hasSuffix("tachiyomi") ? .fixture("komga-read-progress-tachiyomi") : Self.says(.komga, page: 6, at: 50)
        }) { rig in
            #expect(await rig.places.catchUp(rig.book))
            #expect(await rig.left() == "6")
            let book = rig.book
            #expect(await LibraryDatabase.shared.container.offMain { $0.book(book).links.count } == 1)
        }
    }

    @Test("Sync Now says when the server is off, also for a book that hasn't joined, and takes it back", .sharedStore, arguments: [true, false])
    @MainActor func syncNow(isNoted: Bool) async throws {
        let isOn = Flag()
        try await with(.komga, isNoted: isNoted, { request in
            guard isOn.value else { return nil }
            return request.path.hasSuffix("tachiyomi") ? .fixture("komga-read-progress-tachiyomi") : Self.says(.komga, page: 6, at: 50)
        }) { rig in
            let status = ServerSyncStatus.shared, key = rig.book.sourceKey
            #expect(await ServerPlaces.hasBooks(from: key))
            #expect(await ServerPlaces.hasBooks(from: key + "x") == false)
            await status.sync(key)
            #expect(status.problems[key] != nil)
            #expect(status.lastAnswer[key] == nil)
            isOn.set()
            await status.sync(key)
            #expect(status.problems[key] == nil)
            #expect(status.lastAnswer[key] != nil)
            #expect(await rig.left() == "6")
            #expect(status.isBusy.isEmpty)
        }
    }

    @Test("The shelf opens the book at the page it was read to elsewhere, also in another chapter", .sharedStore)
    @MainActor func opensThere() async throws {
        let both = #"{"content":[{"id":"1","media":{},"readProgress":{"page":8,"completed":true,"lastModified":"1970-01-12T13:47:30Z"}},"#
            + #"{"id":"2","media":{},"readProgress":{"page":5,"completed":false,"lastModified":"1970-01-12T13:48:20Z"}}]}"#
        try await with(.komga, { _ in .json(both) }) { rig in
            let folder = OfflineShelf.device.root.child(named: rig.book.sourceKey)
            defer { folder.erase() }
            for chapter in ["1", "2"] { folder.child(named: "12").child(named: chapter).makeFolder() }
            let store = HonbakoLibraryStore(coverPreparer: { _ in })
            let book = HonbakoBook(manga: .init(sourceKey: rig.book.sourceKey, key: "12", title: "Elsewhere"))
            let opening = try #require(await store.prepareReader(book: book))
            #expect(opening.selection.chapter.key == "2")
            #expect(opening.selection.startPage == 5)
            let chosen = try #require(await store.selectChapter(book: book, chapter: .init(key: "2")))
            #expect(chosen.startPage == 5)
            await LibraryDatabase.shared.seriesWrites.catchUp()
        }
    }

    @Test("The open reader offers the last place read elsewhere, unless it was read here since", .sharedStore)
    @MainActor func offersInTheReader() async throws {
        try await with(.komga, { _ in nil }) { rig in
            var manga = HonbakoKit.Manga(sourceKey: rig.book.sourceKey, key: "12", title: "Elsewhere")
            manga.chapters = [.init(key: "2", chapterNumber: 2), .init(key: "1", chapterNumber: 1)]
            let folder = OfflineShelf.device.root.child(named: rig.book.sourceKey)
            defer { folder.erase() }
            folder.child(named: "12").child(named: "2").makeFolder()
            let reader = ReaderViewController(source: nil, manga: manga, chapter: .init(key: "1", chapterNumber: 1), startPage: 3)
            reader.honbakoIsPreparingOpening = true
            reader.loadViewIfNeeded()
            reader.cancelChapterOpening()
            let image = UIGraphicsImageRenderer(size: .init(width: 60, height: 90)).image { _ in }
            reader.take(.listed((0..<8).map { ChapterPage(sourceId: rig.book.sourceKey, chapterId: "1", index: $0, image: image) }))
            reader.take(.showing(3...3, height: nil))

            func offered(_ news: [String: ReadingPlace]) -> String? { reader.placeToOffer(from: news).map { "\($0.chapter.key):\($0.page)" } }
            let here = ReadingPlace(page: 6, isFinished: false, at: day(50))
            #expect(offered(["1": here]) == "1:6")
            #expect(offered(["1": .init(page: 3, isFinished: false, at: day(50))]) == nil, "It is in view")
            #expect(offered(["1": .init(page: 6, isFinished: false, at: day(-50))]) == nil, "Read here since")
            #expect(offered(["1": here, "2": .init(page: 5, isFinished: false, at: day(70))]) == "2:5", "The last one read")
            #expect(offered(["gone": .init(page: 5, isFinished: false, at: day(70))]) == nil, "Not a chapter of the book here")
            #expect(offered([:]) == nil)

            reader.placeOffer.show("Page 6", detail: "Read on another device", in: reader) {}
            #expect(reader.placeOffer.isShown)
            reader.honbakoIsPreparingOpening = false
            reader.take(.showing(4...4, height: nil))
            #expect(!reader.placeOffer.isShown, "Reading on here")
            reader.honbakoIsPreparingOpening = true
        }
    }

    @Test("Only looking into a book tells its server nothing, and leaves what was read there the later one", .sharedStore)
    func lookingIn() async throws {
        try await with(.komga, { request in request.method == "GET" ? Self.says(.komga, page: 6, at: 50) : .json("{}") }) { rig in
            let chapter = ChapterIdentifier(sourceKey: rig.book.sourceKey, mangaKey: "12", chapterKey: "1")
            await ReadingRecord.note(.init(page: 3, pages: 8), in: chapter, onlyOpenedAt: 3...3)
            await ReadingRecord.note(.init(page: 2, pages: 8), in: chapter, onlyOpenedAt: 2...3)
            #expect(await rig.left() == "3", "The second of two pages in view")
            #expect(await rig.places.news(in: rig.book, olderThan: 0)?["1"]?.page == 6)
            #expect(rig.server.requests.allSatisfy { $0.method == "GET" })
            #expect(await rig.lastRead().map { $0 > day(50) } == true, "The shelf still has it as the last one opened")

            await ReadingRecord.note(.init(page: 4, pages: 8), in: chapter)
            #expect(await rig.places.news(in: rig.book, olderThan: 0) == [:], "Read on here")
            try await waitUntil { rig.server.requests.contains { $0.method == "PATCH" } }
        }
    }

    @Test("Looking in counts by the chapter read last: another one read before stays out of it, one read later is moved from", .sharedStore,
          arguments: [(-10, false), (10, true)])
    func lookingInAmongOthers(readAt seconds: Int, isTold: Bool) async throws {
        try await with(.komga, { request in request.method == "GET" ? Self.says(.komga, page: 6, at: 50) : .json("{}") }) { rig in
            let source = rig.book.sourceKey
            await LibraryDatabase.shared.seriesWrites.perform { context in
                context.openBookmark(.init(sourceKey: source, mangaKey: "12", chapterKey: "2")).move(to: 4, of: 8, on: day(seconds))
                context.keep("test")
            }
            await ReadingRecord.note(.init(page: 3, pages: 8), in: .init(sourceKey: source, mangaKey: "12", chapterKey: "1"), onlyOpenedAt: 3...3)
            if isTold {
                try await waitUntil { rig.server.requests.contains { $0.method == "PATCH" } }
            } else {
                #expect(await rig.places.news(in: rig.book, olderThan: 0)?["1"]?.page == 6)
                #expect(rig.server.requests.allSatisfy { $0.method == "GET" })
            }
        }
    }

    private func waitUntil(_ isTrue: () -> Bool) async throws {
        for _ in 0..<300 {
            if isTrue() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("It never happened")
    }
}

private func day(_ seconds: Int) -> Date { Date(timeIntervalSince1970: 1_000_000 + Double(seconds)) }

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var isSet = false
    var value: Bool { lock.withLock { isSet } }
    func set() { lock.withLock { isSet = true } }
}
