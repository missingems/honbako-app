@testable import Honbako
import HonbakoKit
import os
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPagedViewModelContractTests {
    @Test("A new model has no chapter, no pages and nothing prepared")
    func initialState() {
        let manga = PagedFixture.manga()
        let model = ChapterPages(source: nil, manga: manga)
        #expect(model.source == nil)
        #expect(model.manga.key == manga.key)
        #expect(model.chapter == nil)
        #expect(model.pages.isEmpty)
    }

    @Test("Loading commits the chapter and its pages; the previous chapter becomes the prepared one")
    func loadCommitsAndKeepsPrevious() async {
        let gate = PageGate()
        let model = gate.model()
        let first = PagedFixture.chapter("first")
        let second = PagedFixture.chapter("second")
        gate.open = true
        #expect(await model.open(first))
        #expect(model.chapter == first)
        #expect(model.pages.map(\.chapterKey) == Array(repeating: first.key, count: 3))
        #expect(await model.open(second))
        #expect(model.chapter == second)
        #expect(model.pagesAtHand(of: first) != nil, "Turning back is instant")
        #expect(model.pagesAtHand(of: first)?.map(\.chapterKey) == Array(repeating: first.key, count: 3))

        #expect(await model.open(first))
        #expect(gate.requests == [first.key, second.key])
        #expect(model.chapter == first)
        #expect(model.pagesAtHand(of: first) == nil && model.pagesAtHand(of: second) == nil,
                "Taking the prepared pages clears them (the previous chapter is not kept)")
    }

    @Test("An empty previous chapter is never kept as the prepared one")
    func emptyPreviousIsNotKept() async {
        let gate = PageGate()
        let model = gate.model()
        let empty = PagedFixture.chapter("empty")
        gate.counts[empty.key] = 0
        gate.open = true
        #expect(await model.open(empty))
        #expect(model.pages.isEmpty)
        #expect(await model.open(PagedFixture.chapter("next")))
        #expect(model.pagesAtHand(of: empty) == nil)
    }

    @Test("Preparing a chapter keeps its pages; a second request for it joins the first")
    func preloadJoins() async throws {
        let gate = PageGate()
        let model = gate.model()
        let next = PagedFixture.chapter("next")
        var results: [[ChapterPage]] = []
        Task { results.append(await model.prepare(next)) }
        Task { results.append(await model.prepare(next)) }
        #expect(await PagedFixture.poll { gate.requests.count == 1 })
        try await Task.sleep(for: .milliseconds(30))
        #expect(gate.requests == [next.key], "The second request joined the running one")
        gate.open = true
        #expect(await PagedFixture.poll { results.count == 2 })
        #expect(results.map(\.count) == [3, 3])
        #expect(model.pagesAtHand(of: next)?.count == 3)
        #expect(await model.prepare(next).count == 3, "Already prepared: answered at once")
        #expect(gate.requests == [next.key])
        #expect(model.chapter == nil, "Preparing never opens")
    }

    @Test("Preparing a different chapter cancels the running preparation, which then reports nothing")
    func preloadReplaces() async {
        let gate = PageGate()
        let model = gate.model()
        let first = PagedFixture.chapter("one")
        let second = PagedFixture.chapter("two")
        var firstResult: [ChapterPage]?
        Task { firstResult = await model.prepare(first) }
        #expect(await PagedFixture.poll { gate.requests.count == 1 })
        var secondResult: [ChapterPage]?
        Task { secondResult = await model.prepare(second) }
        #expect(await PagedFixture.poll { gate.requests.count == 2 })
        gate.open = true
        #expect(await PagedFixture.poll { firstResult != nil && secondResult != nil })
        #expect(firstResult?.isEmpty == true)
        #expect(secondResult?.count == 3)
        #expect(model.pagesAtHand(of: second) != nil && model.pagesAtHand(of: first) == nil)
    }

    @Test("An empty preparation leaves nothing prepared")
    func emptyPreload() async {
        let gate = PageGate()
        let model = gate.model()
        let next = PagedFixture.chapter("hollow")
        gate.counts[next.key] = 0
        gate.open = true
        #expect(await model.prepare(next).isEmpty)
        #expect(model.pagesAtHand(of: next) == nil)
    }

    @Test("Opening the chapter being prepared waits for that preparation instead of asking again")
    func loadJoinsPreload() async {
        let gate = PageGate()
        let model = gate.model()
        let next = PagedFixture.chapter("joined")
        Task { await model.prepare(next) }
        #expect(await PagedFixture.poll { gate.requests.count == 1 })
        var opened: Bool?
        Task { opened = await model.open(next) }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(opened == nil)
        gate.open = true
        #expect(gate.urgency?.urgency == .reading, "A source answers it before the rest, now that the reader waits for it")
        #expect(await PagedFixture.poll { opened != nil })
        #expect(opened == true)
        #expect(gate.requests == [next.key])
        #expect(model.chapter == next)
        #expect(model.pages.count == 3)
        #expect(model.pagesAtHand(of: next) == nil)
    }

    @Test("A refreshed copy of the prepared chapter matches it by id: it joins, takes and keeps the preparation")
    func preparedChapterMatchesByKey() async {
        let gate = PageGate()
        let model = gate.model()
        let next = PagedFixture.chapter("refreshed")
        var renamed = next
        renamed.title = "Renamed by a chapter list refresh"
        #expect(renamed != next)
        var prepared: [ChapterPage]?
        Task { prepared = await model.prepare(next) }
        #expect(await PagedFixture.poll { gate.requests.count == 1 })
        var joined: [ChapterPage]?
        Task { joined = await model.prepare(renamed) }
        try? await Task.sleep(for: .milliseconds(30))
        model.letGo(except: renamed)
        gate.open = true
        #expect(await PagedFixture.poll { prepared != nil && joined != nil })
        #expect(prepared?.count == 3 && joined?.count == 3, "The refreshed copy joins and spares the preparation")
        #expect(model.pagesAtHand(of: next) != nil)
        #expect(await model.prepare(renamed).count == 3)
        model.letGo(except: renamed)
        #expect(model.pagesAtHand(of: next)?.count == 3, "Cancelling except the refreshed copy keeps its pages")

        #expect(await model.open(renamed))
        #expect(gate.requests == [next.key], "Opening the refreshed copy takes the prepared pages")
        #expect(model.chapter == renamed)
        #expect(model.pagesAtHand(of: next) == nil)
    }

    @Test("Opening another chapter cancels a preparation; cancelling loading drops a running open")
    func cancellation() async {
        let gate = PageGate()
        let model = gate.model()
        let prepared = PagedFixture.chapter("prepared")
        var preparedResult: [ChapterPage]?
        Task { preparedResult = await model.prepare(prepared) }
        #expect(await PagedFixture.poll { gate.requests.count == 1 })
        let other = PagedFixture.chapter("other")
        var opened: Bool?
        Task { opened = await model.open(other) }
        #expect(await PagedFixture.poll { gate.requests.count == 2 })
        model.stop()
        gate.open = true
        #expect(await PagedFixture.poll { opened != nil && preparedResult != nil })
        #expect(opened == false, "A cancelled open reports false")
        #expect(preparedResult?.isEmpty == true)
        #expect(model.chapter == nil, "Nothing was committed")
        #expect(model.pages.isEmpty)
        #expect(model.pagesAtHand(of: prepared) == nil && model.pagesAtHand(of: other) == nil)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await model.open(other)
        }
        #expect(await task.value == false, "A cancelled task never opens")
        #expect(gate.requests.count == 2)
    }

    @Test("Cancelling preparation spares a named chapter's finished or running preparation")
    func cancelPreloadExcept() async {
        let gate = PageGate()
        let model = gate.model()
        let kept = PagedFixture.chapter("kept")
        gate.open = true
        _ = await model.prepare(kept)
        model.letGo(except: kept)
        #expect(model.pagesAtHand(of: kept) != nil)
        model.letGo(except: PagedFixture.chapter("elsewhere"))
        #expect(model.pagesAtHand(of: kept) == nil)

        gate.open = false
        let running = PagedFixture.chapter("running")
        var result: [ChapterPage]?
        Task { result = await model.prepare(running) }
        #expect(await PagedFixture.poll { gate.requests.last == running.key })
        model.letGo(except: running)
        gate.open = true
        #expect(await PagedFixture.poll { result != nil })
        #expect(result?.count == 3, "The named running preparation finished")
        #expect(model.pagesAtHand(of: running) != nil)
        model.letGo()
        #expect(model.pagesAtHand(of: running) == nil)
    }

    @Test("Without a source or a download, a chapter has no pages")
    func noSource() async {
        let model = ChapterPages(source: nil, manga: PagedFixture.manga())
        #expect(await model.open(PagedFixture.chapter("nowhere")))
        #expect(model.pages.isEmpty)
        #expect(await model.prepare(PagedFixture.chapter("nowhere-next")).isEmpty)
    }

    @Test("Overridden pages are marked eligible for the Japanese guide from the chapter's language")
    func japaneseEligibility() async {
        let gate = PageGate()
        let model = gate.model()
        gate.open = true
        #expect(await model.open(PagedFixture.chapter("ja", language: "ja")))
        #expect(model.pages.allSatisfy { $0.isJapanese })
        #expect(await model.open(PagedFixture.chapter("en", language: "en")))
        #expect(!model.pages.contains { $0.isJapanese })
    }

    @Test("Source pages keep their order with ordinal indexes and what the source noted on them")
    func sourcePages() async throws {
        let runner = PageListRunner { _ in
            [HonbakoKit.Page(.at(URL(string: "https://honbako.invalid/1.png")!, ["k": "v"])),
             HonbakoKit.Page(.at(URL(string: "https://honbako.invalid/2.png")!)),
             HonbakoKit.Page(.written("words"))]
        }
        let source = runner.source(languages: ["ko", "en"])
        let manga = PagedFixture.manga()
        let model = ChapterPages(source: source, manga: manga)
        let chapter = PagedFixture.chapter("source", language: "ja")
        #expect(await model.open(chapter))
        #expect(model.pages.map(\.index) == [0, 1, 2])
        #expect(model.pages.map(\.imageURL) == ["https://honbako.invalid/1.png", "https://honbako.invalid/2.png", nil])
        #expect(model.pages[0].content == .at(URL(string: "https://honbako.invalid/1.png")!, ["k": "v"]))
        #expect(model.pages[2].text == "words")
        #expect(model.pages.allSatisfy { $0.chapterKey == chapter.key && $0.sourceKey == source.key })
        #expect(model.pages.allSatisfy { $0.isJapanese })

        let unlabelled = PagedFixture.chapter("unlabelled")
        #expect(await model.open(unlabelled))
        #expect(model.pages.allSatisfy { !$0.isJapanese })
    }

    @Test("A source page list is cached; reopening the current chapter asks the source again")
    func sourcePageCache() async throws {
        let runner = PageListRunner { _ in
            [HonbakoKit.Page(.at(URL(string: "https://honbako.invalid/cached.png")!))]
        }
        let source = runner.source()
        let model = ChapterPages(source: source, manga: PagedFixture.manga())
        let chapter = PagedFixture.chapter("cached")
        let other = PagedFixture.chapter("other")
        #expect(await model.open(chapter))
        #expect(await model.open(other))
        model.letGo()
        #expect(await model.open(chapter), "A different current chapter: the cached list is used")
        #expect(runner.requests == [chapter.key, other.key])
        #expect(await model.open(chapter), "The same chapter again is a refresh")
        #expect(runner.requests == [chapter.key, other.key, chapter.key])
    }

    @Test("The open chapter asked for again keeps its pages when the source doesn't answer; a chapter not yet open says why it can't be")
    func reloadWithoutAnswer() async throws {
        let failure = OSAllocatedUnfairLock<Error?>(initialState: nil)
        let runner = PageListRunner { chapter in
            if let error = failure.withLock({ $0 }) { throw error }
            return (1...3).map { .init(.at(URL(string: "https://honbako.invalid/\(chapter.key)-\($0).png")!)) }
        }
        let model = ChapterPages(source: runner.source(), manga: PagedFixture.manga())
        let chapter = PagedFixture.chapter("open")
        #expect(await model.open(chapter))
        let open = model.pages.map(\.imageURL)
        #expect(open.count == 3)
        for error in [URLError(.notConnectedToInternet), SourceError.message("HTTP error 503")] as [Error] {
            failure.withLock { $0 = error }
            #expect(await model.open(chapter))
            #expect(model.pages.map(\.imageURL) == open, "A page setting that changes offline doesn't close the book")
            #expect(model.trouble == nil)
        }
        #expect(runner.requests == [chapter.key, chapter.key, chapter.key])
        #expect(await model.open(PagedFixture.chapter("other")))
        #expect(model.pages.isEmpty)
        #expect(model.trouble is SourceError)
        failure.withLock { $0 = nil }
        #expect(await model.open(PagedFixture.chapter("other")))
        #expect(model.pages.count == 3)
    }

    @Test("A source is asked for the open chapter's pages before a neighbour's, or the list of chapters")
    func urgencies() async {
        let runner = PageListRunner { _ in
            [HonbakoKit.Page(.at(URL(string: "https://honbako.invalid/urgent.png")!))]
        }
        let source = runner.source()
        let manga = PagedFixture.manga()
        let open = PagedFixture.chapter("open"), beside = PagedFixture.chapter("beside")
        let model = ChapterPages(source: source, manga: manga)
        let reader = ReaderViewController(source: source, manga: manga, chapter: open, startPage: 1)
        await HonbakoSourceUrgency.$current.withValue(.reading) {
            _ = await model.open(open)
            _ = await model.prepare(beside)
            await reader.loadChapterList()
        }
        #expect(runner.requests == [open.key, beside.key])
        #expect(runner.urgencies == [.reading, .foreground, .foreground])
    }

    @Test("In-memory source images move to the page store as files; without a store they stay in memory")
    func sourceImages() async throws {
        let runner = PageListRunner { _ in
            [HonbakoKit.Page(.drawn(PagedFixture.image(size: CGSize(width: 20, height: 30)))),
             HonbakoKit.Page(.at(URL(string: "https://honbako.invalid/after.png")!))]
        }
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let stored = ChapterPages(source: runner.source(), manga: PagedFixture.manga(), store: store)
        #expect(await stored.open(PagedFixture.chapter("stored")))
        let first = try #require(stored.pages.first)
        #expect(first.image == nil)
        let file = try #require(first.imageURL.flatMap(URL.init(string:)))
        #expect(file.isFileURL)
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(stored.pages[1].imageURL == "https://honbako.invalid/after.png")

        let memory = ChapterPages(source: runner.source(), manga: PagedFixture.manga())
        #expect(await memory.open(PagedFixture.chapter("memory")))
        #expect(memory.pages.first?.image?.size == CGSize(width: 20, height: 30))
        #expect(memory.pages.first?.imageURL == nil)
    }
}

@MainActor
final class PageGate {
    var open = false {
        didSet {
            guard open else { return }
            let waiting = waiters
            waiters = []
            waiting.forEach { $0.resume() }
        }
    }
    var counts: [String: Int] = [:]
    private(set) var requests: [String] = []
    private(set) var urgency: HonbakoSourceUrgency.Shared?
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func model() -> ChapterPages {
        let model = ChapterPages(source: nil, manga: PagedFixture.manga())
        model.givesPages = { [self] chapter in
            requests.append(chapter.key)
            urgency = HonbakoSourceUrgency.shared
            if !open { await withCheckedContinuation { waiters.append($0) } }
            return PagedFixture.pages(for: chapter, count: counts[chapter.key] ?? 3)
        }
        return model
    }
}

final class PageListRunner: SourceProvider, @unchecked Sendable {
    struct Failure: Error {}
    private let lock = NSLock()
    private var recorded: [String] = []
    private var asked: [HonbakoSourceUrgency] = []
    private let answer: @Sendable (HonbakoKit.Chapter) throws -> [HonbakoKit.Page]
    var requests: [String] { lock.withLock { recorded } }
    var urgencies: [HonbakoSourceUrgency] { lock.withLock { asked } }

    init(_ answer: @escaping @Sendable (HonbakoKit.Chapter) throws -> [HonbakoKit.Page]) { self.answer = answer }

    func source(languages: [String] = []) -> HonbakoKit.Source {
        HonbakoKit.Source(key: "honbako-paged-model-\(UUID().uuidString)", name: "Paged model", version: 1,
                          languages: languages, contentRating: .safe, provider: self)
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        lock.withLock {
            recorded.append(chapter.key)
            asked.append(.current)
        }
        return try answer(chapter)
    }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        throw Failure()
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        lock.withLock { asked.append(.current) }
        throw Failure()
    }
}
