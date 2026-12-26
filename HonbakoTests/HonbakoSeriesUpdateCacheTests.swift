@testable import Honbako
import Foundation
import HonbakoKit
import os
import Testing

struct HonbakoSeriesUpdateCacheTests {
    @Test("Opening a book doesn't ask again for what its tile just asked")
    func answersOnce() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache()
        let first = try await cache.answer(book, from: source, needsDetails: true, needsChapters: true)
        let again = try await cache.answer(book, from: source, needsDetails: true, needsChapters: true)
        #expect(!first.isKept)
        #expect(again.isKept)
        #expect(again.manga == first.manga)
        #expect(again.manga.status == .ongoing)
        #expect(again.manga.chapters?.count == 3)
        #expect(await desk.asked == ["book dc"])
    }

    @Test("The chapters listed a moment ago can be had without asking")
    func keptChapters() async throws {
        let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache(lifetime: 600, now: { time.withLock { $0 } })
        #expect(await cache.keptChapters(of: book, from: source) == nil)
        _ = try await cache.update(book, from: source, needsDetails: true, needsChapters: false)
        #expect(await cache.keptChapters(of: book, from: source) == nil, "Only its details were asked for")
        _ = try await cache.update(book, from: source, needsDetails: false, needsChapters: true)
        #expect(await cache.keptChapters(of: book, from: source)?.count == 3)
        #expect(await cache.keptChapters(of: other, from: source) == nil)
        time.withLock { $0 += 601 }
        #expect(await cache.keptChapters(of: book, from: source) == nil)
        #expect(await desk.asked == ["book d", "book c"])
    }

    @Test("Only what isn't at hand is asked for")
    func asksForTheRest() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache()
        let chapters = try await cache.update(book, from: source, needsDetails: false, needsChapters: true)
        #expect(chapters.status == .unknown)
        let both = try await cache.update(book, from: source, needsDetails: true, needsChapters: true)
        #expect(both.status == .ongoing)
        #expect(both.chapters?.count == 3)
        #expect(await desk.asked == ["book c", "book d"])
    }

    @Test("Everybody asking at once shares one question, and one letting go doesn't end it for the others")
    func sharesOneQuestion() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache(grace: .milliseconds(20))
        await desk.hold()
        let tile = Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        try await wait { await desk.asked.count == 1 }
        let opening = Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        try await Task.sleep(for: .milliseconds(100))
        tile.cancel()
        await #expect(throws: CancellationError.self) { try await tile.value }
        try await Task.sleep(for: .milliseconds(80))
        await desk.release()
        #expect(try await opening.value.chapters?.count == 3)
        #expect(await desk.asked.count == 1)
        #expect(await desk.cancelled == 0)
    }

    @Test("A question let go is taken up again when somebody asks a moment later")
    func takesUpALetGoQuestion() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache(grace: .seconds(30))
        await desk.hold()
        let tile = Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        try await wait { await desk.asked.count == 1 }
        tile.cancel()
        _ = try? await tile.value
        let opening = Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        try await Task.sleep(for: .milliseconds(20))
        await desk.release()
        #expect(try await opening.value.chapters?.count == 3)
        #expect(await desk.asked.count == 1)
    }

    @Test("A question nobody comes back for is dropped")
    func dropsWhatNobodyWants() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache(grace: .milliseconds(10))
        await desk.hold()
        let tile = Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        try await wait { await desk.asked.count == 1 }
        tile.cancel()
        _ = try? await tile.value
        try await Task.sleep(for: .milliseconds(200))
        await desk.release()
        try await wait { await desk.cancelled == 1 }
        _ = try await cache.update(book, from: source, needsDetails: true, needsChapters: true)
        #expect(await desk.asked.count == 2, "A dropped question leaves no answer behind")
    }

    @Test("A refresh asks the source, and what it says takes the place of what was kept")
    func refreshes() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache()
        _ = try await cache.update(book, from: source, needsDetails: true, needsChapters: true)
        await desk.set(chapters: 5)
        let refreshed = try await cache.answer(book, from: source, needsDetails: true, needsChapters: true, refreshing: true)
        #expect(!refreshed.isKept)
        #expect(refreshed.manga.chapters?.count == 5)
        let opened = try await cache.answer(book, from: source, needsDetails: true, needsChapters: true)
        #expect(opened.isKept)
        #expect(opened.manga.chapters?.count == 5)
        #expect(await desk.asked.count == 2)
    }

    @Test("A library refresh doesn't push out the books in hand")
    func refreshAddsNothing() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache(maximumBooks: 1)
        _ = try await cache.update(book, from: source, needsDetails: true, needsChapters: true)
        _ = try await cache.answer(other, from: source, needsDetails: false, needsChapters: true, refreshing: true)
        #expect(try await cache.answer(book, from: source, needsDetails: true, needsChapters: true).isKept)
        #expect(try await !cache.answer(other, from: source, needsDetails: false, needsChapters: true).isKept)
    }

    @Test("Answers last minutes, and no longer than their source")
    func expires() async throws {
        let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_800_000_000))
        let desk = Desk(), cache = HonbakoSeriesUpdateCache(lifetime: 600, now: { time.withLock { $0 } })
        let source = source(desk)
        _ = try await cache.update(book, from: source, needsDetails: true, needsChapters: true)
        time.withLock { $0 += 599 }
        #expect(try await cache.answer(book, from: source, needsDetails: true, needsChapters: true).isKept)
        #expect(try await !cache.answer(book, from: self.source(desk), needsDetails: true, needsChapters: true).isKept,
                "The same source loaded again may have another account or language")
        #expect(try await !cache.answer(book, from: self.source(desk, version: 2), needsDetails: true, needsChapters: true).isKept)
        time.withLock { $0 += 2 }
        #expect(try await !cache.answer(book, from: source, needsDetails: true, needsChapters: true).isKept)
        await cache.forget(sourceKey: source.key, mangaKey: other.key)
        #expect(try await cache.answer(book, from: source, needsDetails: true, needsChapters: true).isKept)
        await cache.forget(sourceKey: source.key, mangaKey: book.key)
        #expect(try await !cache.answer(book, from: source, needsDetails: true, needsChapters: true).isKept)
        await cache.forget(sourceKey: source.key)
        #expect(try await !cache.answer(book, from: source, needsDetails: true, needsChapters: true).isKept)
    }

    @Test("Bounded in books and in chapters, the oldest going first")
    func bounded() async throws {
        let desk = Desk(), source = source(desk)
        await desk.set(chapters: 10)
        let books = HonbakoSeriesUpdateCache(maximumBooks: 2)
        for key in ["a", "b", "c"] { _ = try await books.update(manga(key), from: source, needsDetails: true, needsChapters: true) }
        #expect(try await books.answer(manga("c"), from: source, needsDetails: true, needsChapters: true).isKept)
        #expect(try await !books.answer(manga("a"), from: source, needsDetails: true, needsChapters: true).isKept)
        let chapters = HonbakoSeriesUpdateCache(maximumChapters: 15)
        for key in ["a", "b"] { _ = try await chapters.update(manga(key), from: source, needsDetails: true, needsChapters: true) }
        #expect(try await chapters.answer(manga("b"), from: source, needsDetails: true, needsChapters: true).isKept)
        #expect(try await !chapters.answer(manga("a"), from: source, needsDetails: true, needsChapters: true).isKept)
    }

    @Test("Somebody waiting asks once more when a check nobody waited for was refused")
    func asksAfterARefusal() async throws {
        let desk = Desk(), source = source(desk), cache = HonbakoSeriesUpdateCache()
        await desk.hold()
        await desk.fail(times: 1)
        let refresh = HonbakoSourceUrgency.$current.withValue(.background) {
            Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        }
        try await wait { await desk.asked.count == 1 }
        let opening = HonbakoSourceUrgency.$current.withValue(.reading) {
            Task { try await cache.update(book, from: source, needsDetails: true, needsChapters: true) }
        }
        try await Task.sleep(for: .milliseconds(20))
        await desk.release()
        #expect(try await opening.value.chapters?.count == 3)
        await #expect(throws: URLError.self) { try await refresh.value }
        #expect(await desk.asked.count == 2)
    }

    private let book = HonbakoKit.Manga(sourceKey: "update-cache", key: "book", title: "Book")
    private let other = HonbakoKit.Manga(sourceKey: "update-cache", key: "other", title: "Other")
    private func manga(_ key: String) -> HonbakoKit.Manga { .init(sourceKey: "update-cache", key: key, title: key) }

    private func source(_ desk: Desk, version: Int = 1) -> HonbakoKit.Source {
        .init(key: "update-cache", name: "Test", version: version, languages: ["en"], contentRating: .safe, provider: desk)
    }

    private actor Desk: HonbakoKit.SourceProvider {
        private(set) var asked: [String] = []
        private(set) var cancelled = 0
        private var chapters = 3
        private var failures = 0
        private var isHeld = false
        private var held: [CheckedContinuation<Void, Never>] = []

        func set(chapters: Int) { self.chapters = chapters }
        func fail(times: Int) { failures = times }
        func hold() { isHeld = true }
        func release() {
            isHeld = false
            held.forEach { $0.resume() }
            held = []
        }

        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
            asked.append("\(manga.key) \(needsDetails ? "d" : "")\(needsChapters ? "c" : "")")
            if isHeld { await withCheckedContinuation { held.append($0) } }
            if Task.isCancelled { cancelled += 1; throw CancellationError() }
            if failures > 0 { failures -= 1; throw URLError(.badServerResponse) }
            var result = manga
            if needsDetails { result.status = .ongoing }
            if needsChapters { result.chapters = (0..<chapters).map { .init(key: "\($0)", language: "en") } }
            return result
        }

        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch { .init(entries: []) }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }

    private func wait(_ predicate: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await predicate()), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(await predicate())
    }
}
