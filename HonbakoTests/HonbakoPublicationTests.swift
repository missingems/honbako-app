@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite("What a book's source says about it", .serialized) struct HonbakoPublicationTests {
    private actor Desk {
        private(set) var asked: [String] = []
        private(set) var most = 0
        private var open = 0
        var delay: Duration = .milliseconds(20)
        var fails = false
        func set(delay: Duration) { self.delay = delay }
        func set(fails: Bool) { self.fails = fails }
        func answer(_ book: HonbakoBook) async throws -> HonbakoPublication {
            asked.append(book.manga.key)
            open += 1
            most = max(most, open)
            defer { open -= 1 }
            try await Task.sleep(for: delay)
            if fails { throw URLError(.timedOut) }
            return .init(status: .ongoing, count: 12)
        }
    }

    private struct SilentRunner: SourceProvider {
        func searchBooks(query _: String?, page _: Int, filters _: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch { .init(entries: [], hasNextPage: false) }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails _: Bool, needsChapters _: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga _: HonbakoKit.Manga, chapter _: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }

    private let source = HonbakoKit.Source(key: "s", name: "S", version: 1, contentRating: .safe, provider: SilentRunner())
    private func book(_ key: String) -> HonbakoBook { HonbakoBook(manga: .init(sourceKey: "s", key: key, title: key)) }

    @Test("Each book is asked about once, two at a time, and remembered")
    func asksGently() async {
        let desk = Desk()
        let loader = HonbakoPublicationLoader(fetch: { book, _ in try await desk.answer(book) })
        let answers = await withTaskGroup(of: HonbakoPublication?.self) { group in
            for index in 0..<8 { group.addTask { await loader.publication(of: self.book("\(index % 4)"), from: self.source) } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        #expect(answers.allSatisfy { $0?.count == 12 })
        #expect(await desk.asked.count == 4, "The same book on two tiles is one question")
        #expect(await desk.most <= 2)
        #expect(loader.known(book("1"))?.summary() == "Ongoing · 12 ch.")
        _ = await loader.publication(of: book("1"), from: source)
        #expect(await desk.asked.count == 4, "Still fresh")
    }

    @Test("A book scrolled away before its turn is never asked about, and one in hand is let go")
    func dropsWhatIsGone() async throws {
        let desk = Desk()
        await desk.set(delay: .seconds(5))
        let loader = HonbakoPublicationLoader(fetch: { book, _ in try await desk.answer(book) })
        let tasks = (0..<5).map { index in Task { await loader.publication(of: book("\(index)"), from: source) } }
        try await Task.sleep(for: .milliseconds(100))
        let start = ContinuousClock.now
        tasks.forEach { $0.cancel() }
        for task in tasks { #expect(await task.value == nil) }
        #expect(ContinuousClock.now - start < .seconds(1), "Nobody waits for a source that isn't wanted")
        #expect(await desk.asked.count == 2)
        await desk.set(delay: .milliseconds(5))
        #expect(await loader.publication(of: book("0"), from: source)?.count == 12, "Dropping it isn't a failure")
    }

    @Test("A source that keeps failing is left alone")
    func restsAFailingSource() async {
        let desk = Desk()
        await desk.set(fails: true)
        var time = Date(timeIntervalSince1970: 1_000_000)
        let loader = HonbakoPublicationLoader(concurrency: 1, now: { time }, fetch: { book, _ in try await desk.answer(book) })
        for index in 0..<6 { #expect(await loader.publication(of: book("\(index)"), from: source) == nil) }
        #expect(await desk.asked.count == 3)
        time += 11 * 60
        await desk.set(fails: false)
        #expect(await loader.publication(of: book("0"), from: source)?.count == 12, "Asked again after a rest")
    }

    @Test("No more than its share in a minute")
    func keepsAPace() async throws {
        let desk = Desk()
        let loader = HonbakoPublicationLoader(perMinute: 3, fetch: { book, _ in try await desk.answer(book) })
        let tasks = (0..<6).map { index in Task { await loader.publication(of: book("\(index)"), from: source) } }
        try await Task.sleep(for: .milliseconds(500))
        #expect(await desk.asked.count == 3)
        tasks.forEach { $0.cancel() }
    }

    @Test("Answers are kept for the next launch, and an old one shows while it is checked again")
    func keepsAnswers() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("publications-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let desk = Desk()
        let first = HonbakoPublicationLoader(file: file, fetch: { book, _ in try await desk.answer(book) })
        _ = await first.publication(of: book("a"), from: source)
        let deadline = ContinuousClock.now + .seconds(6)
        while !FileManager.default.fileExists(atPath: file.path), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        let later = HonbakoPublicationLoader(file: file, now: { .now + 3 * 24 * 60 * 60 }, fetch: { book, _ in try await desk.answer(book) })
        await later.recall()
        #expect(later.known(book("a"))?.count == 12)
        _ = await later.publication(of: book("a"), from: source)
        #expect(await desk.asked.count == 2)
    }

    @Test("Nobody waits for these questions, so they are asked after everything else")
    func asksInTheBackground() async {
        let loader = HonbakoPublicationLoader(fetch: { _, _ in
            .init(status: .ongoing, count: HonbakoSourceUrgency.current == .background ? 1 : 2)
        })
        #expect(await loader.publication(of: book("a"), from: source)?.count == 1)
    }

    @Test("A book found to have nothing to read is remembered for a moment, not for good")
    func remembersNothingToRead() async {
        var time = Date(timeIntervalSince1970: 1_000_000)
        let loader = HonbakoPublicationLoader(now: { time }, fetch: { book, _ in
            .init(status: .ongoing, count: 0, hasNothingToRead: book.manga.key == "empty")
        })
        for key in ["empty", "full"] { _ = await loader.publication(of: book(key), from: source) }
        #expect(loader.hasNothingToRead(book("empty").id))
        #expect(!loader.hasNothingToRead(book("full").id))
        #expect(!loader.hasNothingToRead(book("never asked").id))
        time += 11 * 60
        #expect(!loader.hasNothingToRead(book("empty").id), "Its first chapter may be out by now")
    }

    @Test("Locked chapters can't be read, except those already on this device")
    func readableChapters() {
        let open = HonbakoKit.Chapter(key: "open", language: "en")
        let locked = HonbakoKit.Chapter(key: "locked", language: "ja", locked: true)
        #expect(HonbakoPublicationLoader.readableChapters(in: []) { _ in true }.isEmpty)
        #expect(HonbakoPublicationLoader.readableChapters(in: [locked]) { _ in false }.isEmpty)
        #expect(HonbakoPublicationLoader.readableChapters(in: [locked, open]) { _ in false }.map(\.key) == ["open"])
        #expect(HonbakoPublicationLoader.readableChapters(in: [locked]) { $0.key == "locked" }.map(\.key) == ["locked"])
    }

    @Test("What a tile learns is at hand for the opening: its chapters, and a cover its list left out")
    func learnsForTheOpening() async throws {
        let runner = DescribingRunner()
        let source = HonbakoKit.Source(key: "s", name: "S", version: 1, contentRating: .safe, provider: runner)
        let plain = book("described-\(UUID())")
        let learnt = try await HonbakoPublicationLoader.load(plain, from: source)
        #expect(learnt.status == .ongoing)
        #expect(learnt.count == 2)
        #expect(learnt.languages == ["en", "ja"])
        #expect(learnt.hasNothingToRead == false)
        #expect(learnt.cover == "https://example.com/cover.jpg")
        let opened = try await HonbakoSeriesUpdateCache.shared.answer(plain.manga, from: source, needsDetails: true, needsChapters: true)
        #expect(opened.isKept)
        #expect(opened.manga.chapters?.count == 3)
        #expect(await runner.asked == 1)
        let covered = HonbakoBook(manga: .init(sourceKey: "s", key: "covered-\(UUID())", title: "T", cover: "https://example.com/own.jpg"))
        #expect(try await HonbakoPublicationLoader.load(covered, from: source).cover == nil, "The list's own cover stays")
    }

    private actor DescribingRunner: SourceProvider {
        private(set) var asked = 0
        func refreshBook(manga: HonbakoKit.Manga, needsDetails _: Bool, needsChapters _: Bool) async throws -> HonbakoKit.Manga {
            asked += 1
            var manga = manga
            manga.status = .ongoing
            manga.cover = "https://example.com/cover.jpg"
            manga.chapters = [.init(key: "2", chapterNumber: 2, language: "en"), .init(key: "1", chapterNumber: 1, language: "en"),
                              .init(key: "1-ja", chapterNumber: 1, language: "ja")]
            return manga
        }
        func searchBooks(query _: String?, page _: Int, filters _: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch { .init(entries: []) }
        func loadPages(manga _: HonbakoKit.Manga, chapter _: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }

    @Test("A series that has run its course has ended; only the reader finishes a book")
    func words() {
        let ended = HonbakoPublication(status: .completed, count: 272)
        #expect(ended.summary() == "Ended · 272 ch.")
        #expect(HonbakoPublication(status: .unknown, count: 272).summary() == "272 chapters")
        #expect(ended.summary(isFinished: true) == "Finished · 272 ch.")
        #expect(HonbakoPublication(status: .unknown, count: 0).summary() == nil)
    }

    @Test("The bar under a book is how much of the whole book is read")
    func share() {
        func book(count: Int, read: Int, page: Double?, inChapter: Bool = true) -> HonbakoBook {
            HonbakoBook(manga: .init(sourceKey: "s", key: "k", title: "T"), progress: page,
                        bookmark: page == nil ? nil : HonbakoBookmarkSnapshot(chapterKey: "c", page: 3, completed: !inChapter),
                        unreadChapterCount: count - read, readChapterCount: read, volumeCount: count)
        }
        #expect(book(count: 272, read: 196, page: 1, inChapter: false).readShare == 196.0 / 272)
        #expect(book(count: 10, read: 4, page: 0.5).readShare == 0.45)
        #expect(book(count: 10, read: 0, page: nil).readShare == nil)
        #expect(book(count: 1, read: 0, page: 0.5).readShare == 0.5, "A book in one file is read by its pages")
        #expect(book(count: 10, read: 10, page: 1, inChapter: false).readShare == 1)
    }
}
