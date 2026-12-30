@testable import Honbako
import Foundation
import HonbakoKit
import os
import Testing
import UIKit
import ZIPFoundation

private final class OfflineRig: Sendable {
    let shelf = OfflineShelf(root: FileManager.default.temporaryDirectory.appendingPathComponent("offline-\(UUID().uuidString)", isDirectory: true))
    let site = Site()
    private let heard = OSAllocatedUnfairLock(initialState: [OfflineNews]())

    deinit { shelf.root.erase() }

    var news: [OfflineNews] { heard.withLock { $0 } }
    func states(_ key: String) -> [OfflineState] { news.compactMap { $0.states?[key] } }

    func saver(archives: Bool = false) -> ChapterSaver {
        ChapterSaver(findSource: { [site] key in key == "gone" ? nil : Source(key: key, name: "Test", languages: ["en"], provider: site) },
                     makesArchives: { archives }, pagesAtOnce: { 2 }, secondTry: .milliseconds(10))
    }

    func keeper(archives: Bool = false, pro: Bool = true, earlier: String? = nil) -> OfflineKeeper {
        OfflineKeeper(shelf: shelf, saver: saver(archives: archives), earlierQueue: earlier, allowed: { pro },
                      tell: { [heard] news in heard.withLock { $0.append(news) } })
    }

    func book(_ key: String = "book", from source: String = "site") -> HonbakoKit.Manga { .init(sourceKey: source, key: key, title: "Test") }
    func id(_ chapter: String, of book: String = "book", from source: String = "site") -> ChapterIdentifier {
        .init(sourceKey: source, mangaKey: book, chapterKey: chapter)
    }

    func until(_ what: Comment, _ isSo: () async -> Bool) async throws {
        let end = ContinuousClock.now.advanced(by: .seconds(5))
        while await !isSo() {
            guard ContinuousClock.now < end else { Issue.record(what); return }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    actor Site: HonbakoKit.SourceProvider {
        private(set) var asked: [String] = []
        private var pages: [String: [HonbakoKit.Page]] = [:]
        private var failures: [String: Int] = [:]
        private var closed: Set<String> = []
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func answer(_ chapter: String, with list: [HonbakoKit.Page]) { pages[chapter] = list }
        func fail(_ chapter: String, times: Int) { failures[chapter] = times }
        func close(_ chapters: String...) { closed.formUnion(chapters) }
        func open() { closed = []; waiting.forEach { $0.resume() }; waiting = [] }

        func searchBooks(query _: String?, page _: Int, filters _: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            .init(entries: [], hasNextPage: false)
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails _: Bool, needsChapters _: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga _: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
            asked.append(chapter.key)
            if closed.contains(chapter.key) { await withCheckedContinuation { waiting.append($0) } }
            if let left = failures[chapter.key], left > 0 {
                failures[chapter.key] = left - 1
                throw URLError(.timedOut)
            }
            return pages[chapter.key] ?? [.init(.drawn(OfflineRig.picture(.red))), .init(.drawn(OfflineRig.picture(.blue)))]
        }
    }

    static func picture(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        (format.scale, format.opaque) = (1, true)
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 6), format: format).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 6))
        }
    }
}

@Suite struct HonbakoOfflineKeeperTests {
    @Test("A book of text from a server is kept as the file it came as, and leaves as one")
    func keepsABookOfText() async throws {
        let rig = OfflineRig(), keeper = rig.keeper(), source = "server-\(UUID().uuidString)"
        let folder = URL.cachesDirectory.appending(path: "ServerBooks").child(named: source)
        defer { folder.erase() }
        folder.child(named: "novel").makeFolder()
        try SmallEPUB.data(saying: "It was late.").write(to: folder.child(named: "novel").appendingPathComponent("a.epub"))
        await rig.site.answer("novel", with: [.init(.written("It was late."))])
        let id = rig.id("novel", from: source)
        await keeper.keep([.init(key: "novel")], of: rig.book(from: source))
        try await rig.until("The book is kept") { rig.states("novel").last == .kept }
        #expect(rig.shelf.has(id) && rig.shelf.book(of: id).exists && !rig.shelf.place(of: id).isDirectory)
        #expect(rig.shelf.names(in: rig.shelf.place(of: id.mangaIdentifier)) == ["novel"])
        guard case let .written(words)? = rig.shelf.pages(of: id).first?.leaf else { Issue.record("A page of text"); return }
        #expect(words.contains("It was late."))
        rig.shelf.take([id])
        #expect(!rig.shelf.has(id))
    }

    @Test("A chapter asked for ends on the shelf with its pages in order, told about from waiting to kept", arguments: [false, true])
    func keepsAChapter(archives: Bool) async throws {
        let rig = OfflineRig(), keeper = rig.keeper(archives: archives)
        await rig.site.answer("one", with: [
            .init(.drawn(OfflineRig.picture(.red))),
            .init(.drawn(OfflineRig.picture(.blue)), note: "A quiet page"),
            .init(.written("The end"))
        ])
        await keeper.keep([.init(key: "one", title: "First")], of: rig.book())
        try await rig.until("The chapter is kept") { rig.states("one").last == .kept }
        #expect(rig.shelf.has(rig.id("one")))
        #expect(rig.shelf.archive(of: rig.id("one")).exists == archives)
        #expect(rig.shelf.place(of: rig.id("one")).isDirectory != archives)
        #expect(rig.states("one") == [.waiting, .saving(page: 0, of: 0)] + (0...3).map { .saving(page: $0, of: 3) } + [.kept])

        let pages = await rig.shelf.read(rig.id("one"))
        #expect(pages.count == 3)
        #expect(pages[1].note == "A quiet page" && pages[0].note == nil)
        switch pages[2].leaf {
        case let .written(words): #expect(words == "The end")
        case let .packed(path, _): #expect(archives && path == "003.txt")
        default: Issue.record("The last page is text")
        }
        if !archives {
            let folder = rig.shelf.place(of: rig.id("one"))
            #expect(try Data(contentsOf: folder.appendingPathComponent("001.png")) == OfflineRig.picture(.red).pngData())
            #expect(try Data(contentsOf: folder.appendingPathComponent("002.png")) == OfflineRig.picture(.blue).pngData())
            let info = try #require(ComicInfo(folder: folder))
            #expect(info.title == "First" && info.languageIso == "en" && info.chapter?.key == "one")
        }
        #expect(await keeper.listed(of: rig.book().identifier).isEmpty)
        try await rig.until("Nothing half-done is left") { rig.shelf.desks.files(hidden: true).isEmpty }
    }

    @Test("Asking again for a chapter being saved changes nothing, and one that is here isn't fetched")
    func asksOnce() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("one")
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("The site is asked") { await rig.site.asked == ["one"] }
        await keeper.keep([.init(key: "one"), .init(key: "one")], of: rig.book())
        #expect(await keeper.listed(of: rig.book().identifier).count == 1)
        await rig.site.open()
        try await rig.until("The chapter is kept") { rig.states("one").last == .kept }
        await keeper.keep([.init(key: "one")], of: rig.book())
        #expect(await rig.site.asked == ["one"])
        #expect(rig.states("one").count { $0 == .waiting } == 1)
    }

    @Test("Without Pro nothing is asked for and nothing saved goes on; stopping and removing still work")
    func needsPro() async throws {
        let rig = OfflineRig()
        let bought = rig.keeper()
        await bought.hold(.onlyOnWiFi)
        await bought.keep([.init(key: "one"), .init(key: "two")], of: rig.book())
        let keeper = rig.keeper(pro: false)
        await keeper.keep([.init(key: "three")], of: rig.book())
        await keeper.carryOn()
        await keeper.hold(.onlyOnWiFi)
        await keeper.lift(.onlyOnWiFi)
        #expect(await keeper.listed(of: rig.book().identifier) == ["one": .waiting, "two": .waiting])
        #expect(await rig.site.asked.isEmpty)
        await keeper.stop([rig.id("one")])
        #expect(await keeper.listed(of: rig.book().identifier) == ["two": .waiting])
        await keeper.remove(rig.book().identifier)
        #expect(await keeper.listed(of: rig.book().identifier).isEmpty)
    }

    @Test("Chapters of one source are saved one after another in the order asked for; another source doesn't wait")
    func oneAtATimeFromEachSource() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("a1", "b1")
        await keeper.keep([.init(key: "a1"), .init(key: "a2")], of: rig.book())
        await keeper.keep([.init(key: "b1")], of: rig.book(from: "elsewhere"))
        try await rig.until("Both sources are asked") { await Set(rig.site.asked) == ["a1", "b1"] }
        #expect(await keeper.state(of: rig.id("a2")) == .waiting)
        await rig.site.open()
        try await rig.until("All are kept") { ["a1", "a2", "b1"].allSatisfy { rig.states($0).last == .kept } }
        #expect(await rig.site.asked.last == "a2")
    }

    @Test("A chapter added while its source's last one ends is saved, and saved once")
    func addedAtTheEnd() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        for round in 0..<20 {
            await keeper.keep([.init(key: "a\(round)")], of: rig.book())
            await keeper.keep([.init(key: "b\(round)")], of: rig.book())
        }
        try await rig.until("All are kept") { await keeper.listed(of: rig.book().identifier).isEmpty }
        let asked = await rig.site.asked
        #expect(asked.count == 40 && Set(asked).count == 40)
        #expect(rig.shelf.names(in: rig.shelf.place(of: rig.book().identifier)).count == 40)
    }

    @Test("Stopping nothing stops nothing; stopping one leaves the others, and what comes later of it is ignored")
    func stops() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("one")
        await keeper.keep([.init(key: "one"), .init(key: "two")], of: rig.book())
        try await rig.until("The site is asked") { await rig.site.asked == ["one"] }
        await keeper.stop([])
        #expect(await keeper.listed(of: rig.book().identifier).count == 2)
        await keeper.stop([rig.id("one")])
        #expect(rig.states("one").last == .away)
        try await rig.until("The other is kept") { rig.states("two").last == .kept }
        await rig.site.open()
        try await rig.until("The stopped one cleaned up") { rig.shelf.desks.files(hidden: true).isEmpty }
        #expect(!rig.shelf.has(rig.id("one")) && rig.states("one").last == .away)
    }

    @Test("A chapter stopped and asked for again is kept from the new save, not the old one")
    func stoppedAndAskedAgain() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("one")
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("The site is asked") { await rig.site.asked.count == 1 }
        await keeper.stop([rig.id("one")])
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("The site is asked again") { await rig.site.asked.count == 2 }
        await rig.site.open()
        try await rig.until("The chapter is kept") { rig.states("one").last == .kept }
        #expect(rig.states("one").count { $0 == .kept } == 1)
        #expect(rig.shelf.pages(of: rig.id("one")).count == 2)
    }

    @Test("A hold stops the saving and its end goes on with it; one reason ending doesn't end another")
    func holds() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("one")
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("The site is asked") { await rig.site.asked.count == 1 }
        await keeper.hold(.onlyOnWiFi)
        await keeper.hold(.outOfTime)
        await rig.site.open()
        #expect(await keeper.state(of: rig.id("one")) == .held)
        await keeper.appIsInFront()
        await keeper.keep([.init(key: "two")], of: rig.book())
        #expect(await keeper.listed(of: rig.book().identifier) == ["one": .held, "two": .held], "Still not on Wi-Fi")
        #expect(await rig.site.asked.count == 1)
        await keeper.lift(.onlyOnWiFi)
        try await rig.until("Both are kept") { rig.states("two").last == .kept }
        #expect(rig.states("one").last == .kept)
    }

    @Test("Time running out in the background ends when another chapter is asked for")
    func outOfTimeEnds() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await keeper.hold(.outOfTime)
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("The chapter is kept") { rig.states("one").last == .kept }
    }

    @Test("New chapters are saved on Wi-Fi alone, and only while the app is open or iOS gave it time; cut off, they wait and don't fail")
    func newOnes() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("one")
        await keeper.keep([.init(key: "one")], of: rig.book(), byItself: true)
        await keeper.newOnesAreDone()
        #expect(await keeper.state(of: rig.id("one")) == .held)
        #expect(await rig.site.asked.isEmpty)

        await keeper.connectionChanged(to: .wifi)
        try await rig.until("The site is asked") { await rig.site.asked.count == 1 }
        await keeper.connectionChanged(to: .cellular)
        #expect(await keeper.state(of: rig.id("one")) == .held)
        await keeper.connectionChanged(to: .wifi)
        try await rig.until("The site is asked again") { await rig.site.asked.count == 2 }
        await keeper.appIsBehind()
        #expect(await keeper.state(of: rig.id("one")) == .held)
        await rig.site.open()
        try await Task.sleep(for: .milliseconds(50))
        #expect(!rig.shelf.has(rig.id("one")) && !rig.states("one").contains(.failed))

        #expect(await rig.keeper().listed(of: rig.book().identifier) == ["one": .held], "Still a new one after the app starts again")
        await keeper.turnBegan()
        await keeper.newOnesAreDone()
        #expect(rig.shelf.has(rig.id("one")))
    }

    @Test("When the time iOS gave is up, whoever waits for the new chapters hears so, and they go on once the app is open")
    func turnIsOver() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("one")
        await keeper.connectionChanged(to: .wifi)
        await keeper.appIsBehind()
        await keeper.turnBegan()
        await keeper.keep([.init(key: "one"), .init(key: "two")], of: rig.book(), byItself: true)
        try await rig.until("The site is asked") { await rig.site.asked == ["one"] }
        let waiting = Task { await keeper.newOnesAreDone() }
        try await Task.sleep(for: .milliseconds(20))
        await keeper.turnEnded()
        await waiting.value
        #expect(await keeper.listed(of: rig.book().identifier) == ["one": .held, "two": .held])
        await rig.site.open()
        await keeper.appIsInFront()
        try await rig.until("Both are kept") { rig.states("two").last == .kept }
        #expect(rig.states("one").last == .kept && !rig.states("one").contains(.failed))
    }

    @Test("Time that ran out for the reader's own downloads holds back those, and not new chapters that iOS gave time for")
    func outOfTimeInATurn() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.close("mine", "new")
        await keeper.connectionChanged(to: .wifi)
        await keeper.keep([.init(key: "mine")], of: rig.book(from: "elsewhere"))
        try await rig.until("The site is asked") { await rig.site.asked == ["mine"] }
        await keeper.appIsBehind()
        await keeper.hold(.outOfTime)
        await keeper.keep([.init(key: "new")], of: rig.book(), byItself: true)
        #expect(await keeper.state(of: rig.id("new")) == .held)

        await keeper.turnBegan()
        try await rig.until("The new one is asked for") { await rig.site.asked == ["mine", "new"] }
        await rig.site.open()
        await keeper.newOnesAreDone()
        #expect(rig.shelf.has(rig.id("new")))
        #expect(await keeper.state(of: rig.id("mine", from: "elsewhere")) == .held)
        await keeper.turnEnded()
        await keeper.appIsInFront()
        try await rig.until("Both are kept") { rig.states("mine").last == .kept }
    }

    @Test("A chapter the reader asks for themselves is theirs, and never cleared for a newer one", .sharedStore)
    func askedForByTheReader() async throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let rig = OfflineRig(), keeper = rig.keeper(), id = scope.series("s"), book = rig.book("s", from: id.sourceKey)
        let downloads = NewChapterDownloads(shelf: rig.shelf, keeper: keeper, allowed: { true })
        func list(_ count: Int) async {
            let chapters = (1...count).reversed().map { HonbakoKit.Chapter(key: "\($0)", chapterNumber: Float($0)) }
            await LibraryDatabase.shared.seriesWrites.perform { context in
                if context.book(id).isOnShelf { _ = context.book(id).keepChapters(chapters) } else { context.book(id).shelve(book, with: chapters) }
                context.keep("test")
            }
        }
        func kept() -> Set<String> { rig.shelf.names(in: rig.shelf.place(of: id)) }
        await list(1)
        await downloads.turn(true, for: id)
        await list(11)
        await downloads.settle(book)
        #expect(await keeper.listed(of: id).count == 10)
        await downloads.keep((2...11).map { .init(key: "\($0)", chapterNumber: Float($0)) }, of: book)
        try await rig.until("All are kept") { kept().count == 10 }
        await ReadingRecord.finish(["2", "3", "4"].map { .init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: $0) })
        await keeper.connectionChanged(to: .wifi)
        await list(14)
        await downloads.settle(book)
        await keeper.newOnesAreDone()
        #expect(kept() == Set((2...14).map(String.init)))
    }

    @Test("What the reader asks for comes before new chapters, on any connection, and a new one they ask for is theirs")
    func readersFirst() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await keeper.keep([.init(key: "new"), .init(key: "other")], of: rig.book(), byItself: true)
        await keeper.keep([.init(key: "new"), .init(key: "mine")], of: rig.book())
        try await rig.until("Both are kept") { rig.states("mine").last == .kept }
        #expect(await rig.site.asked == ["new", "mine"])
        #expect(await keeper.listed(of: rig.book().identifier) == ["other": .held])
        await keeper.stopNew(of: rig.book().identifier, only: ["mine"])
        #expect(await keeper.listed(of: rig.book().identifier) == ["other": .held])
        await keeper.stopNew(of: rig.book().identifier, only: ["other"])
        #expect(await keeper.listed(of: rig.book().identifier).isEmpty)
    }

    @Test("Turned on for a book, its next new chapters are saved, what was read makes room, and turned off it leaves all as it is", .sharedStore)
    func followsABook() async throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let rig = OfflineRig(), keeper = rig.keeper(), id = scope.series("s"), book = rig.book("s", from: id.sourceKey)
        let downloads = NewChapterDownloads(shelf: rig.shelf, keeper: keeper, allowed: { true })
        func list(_ count: Int) async {
            let chapters = (1...count).reversed().map { HonbakoKit.Chapter(key: "\($0)", chapterNumber: Float($0)) }
            await LibraryDatabase.shared.seriesWrites.perform { context in
                if context.book(id).isOnShelf { _ = context.book(id).keepChapters(chapters) } else { context.book(id).shelve(book, with: chapters) }
                context.keep("test")
            }
        }
        func kept() -> Set<String> { rig.shelf.names(in: rig.shelf.place(of: id)) }
        await keeper.connectionChanged(to: .wifi)
        await list(2)
        await downloads.settle(book)
        #expect(await !downloads.isOn(id))
        #expect(await keeper.listed(of: id).isEmpty)
        await downloads.turn(true, for: id)
        await downloads.settle(book)
        #expect(await keeper.listed(of: id).isEmpty)

        await list(15)
        await downloads.settle(book)
        await keeper.newOnesAreDone()
        #expect(kept() == Set((3...12).map(String.init)))
        #expect(await rig.site.asked == (3...12).map(String.init))

        await ReadingRecord.finish(["3", "4"].map { .init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: $0) })
        let again = NewChapterDownloads(shelf: rig.shelf, keeper: keeper, allowed: { true })
        #expect(await again.isOn(id), "Known after the app starts again")
        await again.settle(book)
        await keeper.newOnesAreDone()
        #expect(kept().isSuperset(of: (5...14).map(String.init)) && !kept().contains("15"))

        await again.turn(false, for: id)
        await list(20)
        await again.settle(book)
        #expect(await !again.isOn(id))
        #expect(await keeper.listed(of: id).isEmpty)
        #expect(kept().contains("14"))
    }

    @Test("A source that is gone, a site that is closed and an empty chapter fail; asking again starts over", arguments: ["gone", "closed", "empty"])
    func fails(why: String) async throws {
        let rig = OfflineRig(), keeper = rig.keeper(), source = why == "gone" ? "gone" : "site"
        let notice = HonbakoKit.Page(.at(URL(string: "https://notices.example/maintenance.jpg")!))
        await rig.site.answer("one", with: why == "closed" ? [notice] : [])
        await keeper.keep([.init(key: "one"), .init(key: "two")], of: rig.book(from: source))
        try await rig.until("It fails") { rig.states("one").last == .failed }
        try await rig.until("The next one has its turn") { [.kept, .failed].contains(rig.states("two").last) }
        #expect(!rig.shelf.has(rig.id("one", from: source)))
        #expect(await rig.keeper().state(of: rig.id("one", from: source)) == .failed, "Still known after the app starts again")
        guard why != "gone" else { return }
        await rig.site.answer("one", with: [.init(.written("Back"))])
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("It is kept") { rig.states("one").last == .kept }
    }

    @Test("A page list that fails once is asked for again; twice is a failure")
    func secondTry() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        await rig.site.fail("one", times: 1)
        await rig.site.fail("two", times: 2)
        await keeper.keep([.init(key: "one"), .init(key: "two")], of: rig.book())
        try await rig.until("Both have ended") { rig.states("two").last == .failed }
        #expect(rig.states("one").last == .kept)
        #expect(await rig.site.asked == ["one", "one", "two", "two"])
    }

    @Test("A chapter with one page missing isn't kept")
    func missingPage() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        let lost = HonbakoKit.Page(.at(URL(fileURLWithPath: "/nowhere/2.png")))
        await rig.site.answer("one", with: [.init(.written("One")), lost, .init(.written("Three"))])
        await keeper.keep([.init(key: "one")], of: rig.book())
        try await rig.until("It fails") { rig.states("one").last == .failed }
        #expect(!rig.shelf.has(rig.id("one")))
    }

    @Test("What was waiting when the app ended goes on when it opens, and a chapter that got on the shelf last isn't fetched again")
    func goesOnAfterARestart() async throws {
        let rig = OfflineRig()
        let before = rig.keeper()
        await before.hold(.onlyOnWiFi)
        var book = rig.book()
        book.chapters = [.init(key: "one"), .init(key: "two"), .init(key: "three")]
        await before.keep([.init(key: "one"), .init(key: "two"), .init(key: "three")], of: book)
        rig.shelf.place(of: rig.id("two")).makeFolder()
        let written = try String(contentsOf: rig.shelf.root.appendingPathComponent(".waiting.json"), encoding: .utf8)
        #expect(written.components(separatedBy: #""three""#).count == 2, "Each chapter is written once, not once for each other one")

        let after = rig.keeper()
        #expect(await after.listed(of: book.identifier) == ["one": .waiting, "three": .waiting])
        await after.carryOn()
        try await rig.until("All are kept") { rig.states("three").last == .kept }
        #expect(await rig.site.asked == ["one", "three"])
    }

    @Test("Removing chapters that aren't here leaves the book's folder; removing its last one takes the folder too")
    func removes() async throws {
        let rig = OfflineRig(), keeper = rig.keeper(), folder = rig.shelf.place(of: rig.book().identifier)
        folder.makeFolder()
        try Data("kept".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        await keeper.remove([rig.id("never")])
        #expect(folder.exists)
        rig.shelf.place(of: rig.id("one")).makeFolder()
        try Data().write(to: rig.shelf.archive(of: rig.id("two")))
        await keeper.remove([rig.id("one"), rig.id("never")])
        #expect(!rig.shelf.has(rig.id("one")) && rig.shelf.has(rig.id("two")))
        #expect(rig.states("one").last == .away)
        await keeper.remove([rig.id("two")])
        #expect(!rig.shelf.place(ofSource: "site").exists)
    }

    @Test("Removing a book stops what is being saved of it and leaves other books alone")
    func removesABook() async throws {
        let rig = OfflineRig(), keeper = rig.keeper()
        for book in ["gone", "stays"] { rig.shelf.place(of: rig.id("1", of: book)).makeFolder() }
        await rig.site.close("2")
        await keeper.keep([.init(key: "2")], of: rig.book("gone"))
        try await rig.until("The site is asked") { await rig.site.asked == ["2"] }
        await keeper.remove(rig.book("gone").identifier)
        #expect(rig.news.last?.book == rig.book("gone").identifier && rig.news.last?.states == nil)
        await rig.site.open()
        try await rig.until("The stopped one cleaned up") { rig.shelf.desks.files(hidden: true).isEmpty }
        #expect(!rig.shelf.place(of: rig.book("gone").identifier).exists)
        #expect(rig.shelf.has(rig.id("1", of: "stays")))
    }

    @MainActor
    @Test("A book taken out of the library takes its kept chapters along, and no other book's")
    func leavingTheLibrary() async throws {
        let shelf = OfflineShelf.device, source = "offline-removal-\(UUID().uuidString)"
        defer { shelf.place(ofSource: source).erase() }
        let chapters = ["gone", "kept"].map { ChapterIdentifier(sourceKey: source, mangaKey: $0, chapterKey: "1") }
        for chapter in chapters { shelf.place(of: chapter).makeFolder() }
        await Shelf.remove([chapters[0].mangaIdentifier])
        #expect(!shelf.place(of: chapters[0].mangaIdentifier).exists)
        #expect(shelf.has(chapters[1]))
    }
}

@Suite struct HonbakoOfflineShelfTests {
    private func withShelf(_ work: (OfflineShelf) async throws -> Void) async rethrows {
        let shelf = OfflineShelf(root: FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)", isDirectory: true))
        defer { shelf.root.erase() }
        try await work(shelf)
    }

    @Test("Folders and archives are chapters, dots in their names or not; unfinished ones and the cover aren't")
    func names() async throws {
        try await withShelf { shelf in
            let book = MangaIdentifier(sourceKey: "java:en.site", mangaKey: "/series/a")
            func id(_ key: String) -> ChapterIdentifier { .init(sourceKey: book.sourceKey, mangaKey: book.mangaKey, chapterKey: key) }
            shelf.place(of: id("/folder/1.5")).makeFolder()
            try Data().write(to: shelf.archive(of: id("archive.2")))
            shelf.place(of: book).appendingPathComponent(".tmp_failed.3").makeFolder()
            try Data().write(to: shelf.place(of: book).appendingPathComponent("cover.png"))
            #expect(await shelf.names(of: book) == ["folder1.5", "archive.2"])
            #expect(shelf.has(id("/folder/1.5")) && shelf.has(id("archive.2")))
            #expect(!shelf.has(id("failed.3")) && !shelf.has(id("cover")))
            #expect(shelf.place(of: id("/folder/1.5")).path.hasSuffix("/javaen.site/seriesa/folder1.5"), "Where earlier versions saved it")
        }
    }

    @Test("Kept chapters are left out of device backups")
    func backup() async throws {
        try await withShelf { shelf in
            shelf.leaveOutOfBackup()
            var fresh = URL(fileURLWithPath: shelf.root.path, isDirectory: true)
            fresh.removeAllCachedResourceValues()
            let values = try fresh.resourceValues(forKeys: [.isExcludedFromBackupKey])
            #expect(values.isExcludedFromBackup == true)
        }
    }

    @Test("A web page sent as a chapter page is refused; a picture is kept whatever type it is sent as")
    func webPagesAreNotPages() {
        let picture = OfflineRig.picture(.red).pngData()!
        #expect(OfflinePage.couldBePicture(picture, sentAs: "image/png"))
        #expect(OfflinePage.couldBePicture(picture, sentAs: "text/html"), "Sent under the wrong type")
        #expect(OfflinePage.couldBePicture(Data([1, 2, 3]), sentAs: "application/octet-stream"), "Unknown, but not a web page")
        #expect(!OfflinePage.couldBePicture(Data("<!DOCTYPE html><html></html>".utf8), sentAs: "text/html; charset=utf-8"))
        #expect(!OfflinePage.couldBePicture(Data("<html>".utf8), sentAs: nil))
        #expect(!OfflinePage.couldBePicture(Data("{\"error\":1}".utf8), sentAs: "application/json"))
        #expect(!OfflinePage.couldBePicture(Data(), sentAs: "image/png"))
    }

    private static let queueOfBuild192 = #"""
    {"java:en.site":[{"manga":{"contentRating":1,"status":0,"sourceKey":"java:en.site","updateStrategy":0,"key":"\/series\/jjk","url":null,"authors":["Someone"],"title":"A Story","cover":"https:\/\/pages.example\/c.png","chapters":[{"locked":false,"key":"\/c\/1","dateUploaded":null,"url":null},{"locked":false,"key":"\/c\/2","dateUploaded":null,"url":null}],"viewer":2},"status":1,"chapterIdentifier":{"chapterKey":"\/c\/1","sourceKey":"java:en.site","mangaKey":"\/series\/jjk"},"total":0,"progress":0,"chapter":{"language":"en","url":null,"chapterNumber":1,"dateUploaded":null,"key":"\/c\/1","title":"One","locked":false}},{"manga":{"contentRating":1,"sourceKey":"java:en.site","status":0,"updateStrategy":0,"key":"\/series\/jjk","url":null,"authors":["Someone"],"title":"A Story","cover":"https:\/\/pages.example\/c.png","chapters":[{"url":null,"locked":false,"dateUploaded":null,"key":"\/c\/1"},{"url":null,"locked":false,"dateUploaded":null,"key":"\/c\/2"}],"viewer":2},"status":3,"chapterIdentifier":{"sourceKey":"java:en.site","mangaKey":"\/series\/jjk","chapterKey":"\/c\/2"},"total":0,"progress":0,"chapter":{"key":"\/c\/2","url":null,"dateUploaded":null,"locked":false}}],"komga.1":[{"manga":{"contentRating":0,"status":0,"sourceKey":"komga.1","updateStrategy":0,"key":"b","url":null,"title":"Other","viewer":0},"status":1,"chapterIdentifier":{"sourceKey":"komga.1","mangaKey":"b","chapterKey":"9"},"total":0,"progress":0,"chapter":{"locked":false,"dateUploaded":null,"url":null,"key":"9"}}]}
    """#

    @Test("What an earlier version left waiting or failed is on the first list, its half-saved folders are gone, and its chapters stay")
    func takesOver() async throws {
        let rig = OfflineRig(), key = "offline-test-\(UUID().uuidString)", shelf = rig.shelf
        UserDefaults.standard.set(Data(Self.queueOfBuild192.utf8), forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let story = MangaIdentifier(sourceKey: "java:en.site", mangaKey: "/series/jjk")
        let folder = shelf.place(of: story)
        folder.appendingPathComponent(".tmp_c1").makeFolder()
        shelf.place(of: .init(sourceKey: story.sourceKey, mangaKey: story.mangaKey, chapterKey: "/c/0")).makeFolder()
        let failed = folder.appendingPathComponent(".tmp_c3")
        failed.makeFolder()
        ComicInfo(.init(sourceKey: story.sourceKey, key: story.mangaKey, title: "A Story"), .init(key: "/c/3", chapterNumber: 3)).write(to: failed)
        try Data("[2]".utf8).write(to: failed.appendingPathComponent(".failed"))

        let keeper = rig.keeper(earlier: key)
        #expect(await keeper.listed(of: story) == ["/c/1": .waiting, "/c/2": .waiting, "/c/3": .failed])
        #expect(await keeper.listed(of: .init(sourceKey: "komga.1", mangaKey: "b")) == ["9": .waiting])
        #expect(folder.files(hidden: true).map(\.lastPathComponent) == ["c0"])
        #expect(UserDefaults.standard.data(forKey: key) == nil)
        #expect(await rig.keeper(earlier: key).listed(of: story).count == 3, "Taken over once, then read from the list")
        await keeper.carryOn()
        try await rig.until("The waiting ones are kept") { ["/c/1", "/c/2", "9"].allSatisfy { rig.states($0).last == .kept } }
        #expect(await keeper.state(of: .init(sourceKey: story.sourceKey, mangaKey: story.mangaKey, chapterKey: "/c/3")) == .failed)
    }
}
