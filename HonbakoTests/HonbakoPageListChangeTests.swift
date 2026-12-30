@testable import Honbako
import HonbakoKit
import Nuke
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPageListChangeTests {
    @Test("The end of the pages shown finishes the chapter only if its source says it ends there today", .sharedStore,
          arguments: [(4, true), (7, false)])
    func finishes(today: Int, isFinished: Bool) async throws {
        try await withOverrides(["General.incognitoMode": false]) {
            let rig = try await FinishRig(today: today)
            try await rig.open()
            rig.reader.take(.showing(4...4, height: nil))
            rig.reader.take(.finished)
            try await rig.settle()
            #expect(await !rig.isCompleted("first"), "Nobody knows yet")
            #expect(rig.reader.honbakoPlace?.finished == true, "Its print is not kept for the next opening either way")
            await rig.site.release()
            try await rig.wait { rig.isAnswered }
            if isFinished { try await rig.wait { await rig.isCompleted("first") } }
            rig.reader.take(.finished)
            try await rig.settle()
            #expect(await rig.isCompleted("first") == isFinished)
            #expect(rig.reader.honbakoPlace?.finished == isFinished)
            await rig.end()
        }
    }

    @Test("A chapter read before the source answered is finished from the next one, which stays the newest read", .sharedStore)
    func finishesFromTheNextChapter() async throws {
        try await withOverrides(["General.incognitoMode": false]) {
            let rig = try await FinishRig(today: 4)
            try await rig.open()
            rig.reader.take(.showing(4...4, height: nil))
            rig.reader.take(.finished)
            try await Task.sleep(for: .milliseconds(20))
            rig.reader.take(.entered(.init(key: "second")))
            rig.reader.take(.listed(rig.pages("second", 6)))
            rig.reader.take(.showing(1...1, height: nil))
            try await rig.settle()
            await rig.site.release()
            try await rig.wait { await rig.isCompleted("first") }
            #expect(await !rig.isCompleted("second"))
            #expect(await rig.newestBookmark() == "second", "The book must not reopen one chapter before")
            await rig.end()
        }
    }

    @Test("A page zoomed into is left alone; whole again, the book goes on with today's pages without asking for them")
    func waitsForTheZoom() async throws {
        try await withOverrides(["General.incognitoMode": true, "Reader.liveText": false, "Reader.splitWideImages": false,
                                 "Reader.pagedPageOffset": false]) {
            let files = try WebtoonFixture.imageFiles(7)
            defer { files.forEach { $0.erase() } }
            let site = Site(pages: [])
            let source = HonbakoKit.Source(key: "page-list-change", name: "S", version: 1, contentRating: .safe, provider: site)
            let chapter = HonbakoKit.Chapter(key: "zoomed-\(UUID().uuidString)", chapterNumber: 1, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: source.key, key: UUID().uuidString, title: "Zoomed")
            manga.chapters = [chapter]
            manga.viewer = .leftToRight
            let reader = ReaderViewController(source: source, manga: manga, chapter: chapter, startPage: 2)
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
            window.rootViewController = HonbakoDirectReaderController(content: reader)
            window.isHidden = false
            defer { window.isHidden = true; window.rootViewController = nil }
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            var loads = 0
            paged.pageList.givesPages = { chapter in
                loads += 1
                return files.prefix(4).enumerated().map {
                    ChapterPage(sourceId: source.key, chapterId: chapter.key, index: $0, imageURL: $1.absoluteString)
                }
            }
            func wait(_ condition: () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(6))
                while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
                try #require(condition())
            }
            try await wait { reader.totalPages == 4 && reader.currentPage == 2 && paged.honbakoReadyForOpening }
            let zoom = try #require(paged.zoomTarget as? ZoomableScrollView)
            try await wait { zoom.canReadingZoom }
            zoom.toggleReadingZoom(at: CGPoint(x: zoom.bounds.midX, y: zoom.bounds.midY))
            #expect(paged.isZoomedIn)

            func list(_ files: ArraySlice<URL>) -> [HonbakoKit.Page] { files.map { .init(.at($0)) } }
            reader.honbakoTakeUp(.init(key: .init(source: source, manga: manga, chapter: chapter),
                                       shown: list(files.prefix(4)), listed: list(files[...])))
            try await Task.sleep(for: .milliseconds(500))
            #expect(reader.totalPages == 4)
            #expect(paged.isZoomedIn && zoom.window != nil)
            zoom.endReadingZoom(animated: false)
            try await wait { reader.totalPages == 7 && paged.honbakoReadyForOpening }
            #expect(reader.currentPage == 2)
            #expect(paged.zoomTarget === zoom, "The page on screen is still the same one")
            #expect(paged.chapterHUD.text == nil, "It is the chapter it was")
            #expect(loads == 1)
            #expect(await site.asked == 0)
            reader.honbakoIsPreparingOpening = true
        }
    }

    @Test("A picture is known by its book, its file and its half, not by its number alone")
    func pictureKeys() {
        let site = URL(string: "https://pages.example/a/3.jpg")!, archive = URL(fileURLWithPath: "/books/a.cbz")
        func page(_ content: HonbakoKit.Page.Leaf, source: String = "site") -> ChapterPage {
            .init(sourceKey: source, chapterKey: "1", index: 2, content: content)
        }
        let whole = page(.at(site))
        #expect(whole.pictureKey == page(.at(site)).pictureKey)
        var left = whole, right = whole, again = whole
        left.half = .init(picture: UIImage(), isRight: false)
        right.half = .init(picture: UIImage(), isRight: true)
        again.half = .init(picture: UIImage(), isRight: true)
        #expect(right.pictureKey == again.pictureKey, "Cut anew it is the same half")
        let others = [whole, left, right, page(.at(site), source: "other"), page(.at(URL(string: "https://pages.example/b/3.jpg")!)),
                      page(.packed("3.jpg", in: archive)), page(.packed("3.jpg", in: URL(fileURLWithPath: "/books/b.cbz")))]
        #expect(Set(others.map(\.pictureKey)).count == others.count)
    }

    @Test("Two open pages lie as they lay while today's list comes in: no cover, no note, the same leaves and pairs, and nothing asked again")
    func openSpreadStays() async throws {
        try await withPager(size: PagedFixture.landscape, files: 13, wide: [5, 10]) { rig, files in
            let shown = Array(files[0..<11]), listed = Array(files[0..<9] + files[11..<13] + files[9..<11])
            let chapter = PagedFixture.chapter("open", number: 7)
            let key = ReaderPagedSplitStore.key(manga: rig.reader.manga, chapter: chapter)
            defer { ReaderPagedWideStore.clear(key: key) }
            var loads = 0
            rig.reader.pageList.givesPages = { _ in loads += 1; return Self.pages(shown, of: chapter) }
            try await rig.open(chapter, startPage: 6)
            let wide = try #require(rig.reader.entry(atDisplayPage: 10)?.leaf)
            try await rig.wait { wide.honbakoHasFinishedLoading && rig.reader.honbakoScrubberSpreads.contains([10]) }
            #expect(rig.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5], [6, 7], [8, 9], [10], [11]])
            let pager = try rig.pager()
            let spread = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
            let leaves = spread.leaves, print = try #require(wide.pageView?.imageView.image)
            let panels = try #require(wide.pageView?.honbakoPanelKey)
            #expect(rig.reader.displayPages(in: spread) == [6, 7])

            try await takeUp(WebtoonFixture.change(in: chapter, shown: shown, listed: listed), in: rig)
            #expect(rig.switchCover == nil && rig.stateView == nil, "Touches go to the pages all along")
            #expect(rig.reader.chapterHUD.text == nil && rig.holding.entered.isEmpty)
            #expect(try rig.pager() === pager && pager.viewControllers?.first === spread)
            #expect(spread.leaves.elementsEqual(leaves, by: ===) && leaves.allSatisfy { $0.parent === spread })
            #expect(rig.reader.pageInFocus == 6)
            #expect(rig.holding.lists.last?.map(\.imageURL) == listed.map(\.absoluteString))
            #expect(rig.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5], [6, 7], [8, 9], [10, 11], [12], [13]])
            #expect(rig.reader.entry(atDisplayPage: 12)?.leaf === wide && wide.page?.index == 11)
            #expect(wide.pageView?.imageView.image === print)
            #expect(wide.pageView?.honbakoPanelKey != panels, "The page that is number 10 now has panels of its own")
            #expect(ReaderPagedWideStore.shape(canonicalPage: 5, source: files[4].absoluteString, key: key) == true)
            #expect(ReaderPagedWideStore.shape(canonicalPage: 12, source: files[9].absoluteString, key: key) == true)
            #expect(loads == 1)

            rig.reader.honbakoMove(toCanonicalPage: 13)
            #expect(rig.reader.pageInFocus == 13)
            try await rig.wait { rig.reader.honbakoReadyForOpening }
        }
    }

    @Test("On what was the last page, the next turn goes onto the page after it in today's list")
    func pagesAfterTheLastOne() async throws {
        try await withPager(size: PagedFixture.portrait, files: 6) { rig, files in
            let shown = Array(files[0..<4]), chapter = PagedFixture.chapter("longer", number: 7)
            rig.reader.pageList.givesPages = { _ in Self.pages(shown, of: chapter) }
            try await rig.open(chapter, startPage: 4)
            let pager = try rig.pager(), leaf = try #require(pager.viewControllers?.first)
            #expect(pager.dataSource?.pageViewController(pager, viewControllerAfter: leaf) == nil)

            try await takeUp(WebtoonFixture.change(in: chapter, shown: shown, listed: files), in: rig)
            #expect(pager.viewControllers?.first === leaf && rig.switchCover == nil && rig.reader.chapterHUD.text == nil)
            rig.reader.turn(left: false)
            try await rig.wait { rig.reader.currentPage == 5 && rig.reader.isStill }
            #expect(pager.viewControllers?.first === rig.reader.entry(atDisplayPage: 5)?.leaf)
        }
    }

    @Test("A page on screen that today's list no longer has is left there, and the list for the next opening")
    func pageOnScreenIsGone() async throws {
        try await withPager(size: PagedFixture.landscape, files: 4) { rig, files in
            let chapter = PagedFixture.chapter("shorter")
            defer { ReaderPagedWideStore.clear(key: ReaderPagedSplitStore.key(manga: rig.reader.manga, chapter: chapter)) }
            rig.reader.pageList.givesPages = { _ in Self.pages(files, of: chapter) }
            try await rig.open(chapter, startPage: 3)
            let spread = try #require(try rig.pager().viewControllers?.first)
            #expect(rig.reader.displayPages(in: spread) == [3, 4])
            let change = WebtoonFixture.change(in: chapter, shown: files, listed: Array(files[0..<3]))
            #expect(change.keepsPlace(3), "Page three alone could stay")
            #expect(rig.reader.honbakoTakeUp(change) == nil)
            #expect(rig.reader.displayPageCount == 4 && rig.holding.lists.count == 1)
        }
    }

    @Test("A page is known by its address when its number changes; one listed twice, in the order it comes")
    func numbersOfMovedPages() {
        func pages(_ names: String...) -> [ChapterPage] {
            names.enumerated().map { .init(sourceId: "s", chapterId: "c", index: $0, imageURL: $1) }
        }
        #expect(ReaderPagedGraph.numbers(of: pages("a", "new", "ad", "b", "ad", "ad"), in: pages("a", "ad", "b", "ad", "gone")) == [1, nil, 2, 3, 4, nil])
    }

    @Test("A page whose shape is just being read isn't read again under its new number")
    func shapeOnItsWay() async throws {
        let probe = ReaderPageShapeProbe(), store = ReaderTemporaryPageStore()
        let page = ChapterPage(sourceId: "s", chapterId: "c", image: PagedFixture.wideImage)
        var answers: [String] = []
        probe.probe(page, id: "9", sourceKey: nil, store: store) { answers.append("9 \($0)") }
        probe.rename([("9", "10")])
        probe.probe(page, id: "10", sourceKey: nil, store: store) { answers.append("10 \($0)") }
        #expect(await PagedFixture.poll { probe.shape(of: "10") != nil })
        try await Task.sleep(for: .milliseconds(50))
        #expect(answers == ["9 true"] && probe.shape(of: "10") == true)
    }

    private func withPager(size: CGSize, files count: Int, wide: Set<Int> = [],
                           _ body: (PagedRig, [URL]) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-list-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (1...count).map { number in
            let file = folder.appendingPathComponent("\(number).png")
            try #require((wide.contains(number) ? PagedFixture.wideImage : PagedFixture.pageImage).pngData()).write(to: file)
            return file
        }
        try await withOverrides(["General.incognitoMode": true, "Reader.liveText": false, "Reader.splitWideImages": false,
                                 "Reader.cropBorders": false, "Reader.pagedPageOffset": false]) {
            let rig = PagedRig(size: size, readingMode: .ltr)
            defer { rig.close() }
            try await body(rig, files)
        }
    }

    private static func pages(_ files: [URL], of chapter: HonbakoKit.Chapter) -> [ChapterPage] {
        files.enumerated().map {
            .init(sourceId: PagedFixture.sourceKey, chapterId: chapter.key, index: $0, imageURL: $1.absoluteString)
        }
    }

    private func takeUp(_ change: HonbakoPageListChange, in rig: PagedRig) async throws {
        var answer: Bool? = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while answer == false, ContinuousClock.now < deadline {
            answer = rig.reader.honbakoTakeUp(change)
            if answer == false { try await Task.sleep(for: .milliseconds(20)) }
        }
        try #require(answer == true)
        #expect(rig.reader.honbakoTakeUp(change) == nil, "Once is enough")
    }

    @MainActor private final class FinishRig {
        let scope: SharedStoreScope
        let site: Site
        let source: HonbakoKit.Source
        let manga: HonbakoKit.Manga
        let reader: ReaderViewController
        private let window: UIWindow
        private let delay = ReadingSession.saveDelay
        private var key: HonbakoChapterPageListCache.Key { .init(source: source, manga: manga, chapter: .init(key: "first")) }

        init(today: Int) async throws {
            scope = try SharedStoreScope()
            let sourceKey = scope.sourceKey
            site = Site(pages: Self.list(sourceKey, today))
            source = .init(key: sourceKey, name: "S", version: 1, contentRating: .safe, provider: site)
            var manga = HonbakoKit.Manga(sourceKey: sourceKey, key: "book", title: "Kept")
            manga.chapters = [.init(key: "second", chapterNumber: 2), .init(key: "first", chapterNumber: 1)]
            manga.viewer = .webtoon
            self.manga = manga
            reader = ReaderViewController(source: source, manga: manga, chapter: .init(key: "first"), startPage: 4)
            reader.honbakoIsPreparingOpening = true
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            window = UIWindow(windowScene: scene)
            window.frame = scene.coordinateSpace.bounds
        }

        func open() async throws {
            let kept = Self.list(source.key, 4)
            await HonbakoKeptPageLists().keep(kept, for: key)
            for page in kept { ImagePipeline.shared.cache.storeCachedData(Data([1]), for: ImageRequest(url: page.address)) }
            await site.hold()
            let source = source, manga = manga
            let shown = try await HonbakoChapterPageListCache.shared.pages(for: key, source: source, landing: 4) {
                try await source.loadPages(manga: manga, chapter: .init(key: "first"))
            }
            #expect(shown == kept)
            let container = HonbakoDirectReaderController(content: reader)
            window.rootViewController = container
            window.isHidden = false
            container.loadViewIfNeeded()
            reader.loadViewIfNeeded()
            reader.cancelChapterOpening()
            window.layoutIfNeeded()
            reader.honbakoIsPreparingOpening = false
            reader.take(.listed(pages("first", 4)))
        }

        func pages(_ chapter: String, _ count: Int) -> [ChapterPage] {
            Self.list(source.key, count).enumerated().map { index, page in
                ChapterPage(sourceKey: source.key, chapterKey: chapter, index: index, content: page.leaf)
            }
        }

        private static func list(_ source: String, _ count: Int) -> [HonbakoKit.Page] {
            (1...count).map { .init(.at(URL(string: "https://\(source.lowercased()).invalid/\($0).jpg")!)) }
        }

        var isAnswered: Bool {
            if case .asking? = HonbakoChapterPageListCache.shared.standing(of: key) { false } else { true }
        }

        func isCompleted(_ chapter: String) async -> Bool {
            let id = scope.chapter("book", chapter)
            return await LibraryDatabase.shared.container.offMain { $0.bookmark(of: id)?.completed == true }
        }

        func newestBookmark() async -> String? {
            let series = scope.series("book")
            return await LibraryDatabase.shared.container.offMain { context in
                context.book(series).bookmarks
                    .max { ($0.dateRead ?? .distantPast) < ($1.dateRead ?? .distantPast) }?.chapterId
            }
        }

        func settle() async throws {
            try await Task.sleep(for: .milliseconds(150))
            await reader.honbakoPendingHistorySave?.value
        }

        func wait(_ condition: () async -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !(await condition()), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(await condition())
        }

        func end() async {
            await reader.honbakoPendingHistorySave?.value
            reader.honbakoIsPreparingOpening = true
            window.isHidden = true
            window.rootViewController = nil
            await HonbakoChapterPageListCache.shared.invalidate(key)
            await HonbakoKeptPageLists().forget(sourceKey: source.key)
            for page in Self.list(source.key, 4) { ImagePipeline.shared.cache.removeCachedData(for: ImageRequest(url: page.address)) }
            scope.cleanUp()
        }
    }

    private actor Site: HonbakoKit.SourceProvider {
        private(set) var asked = 0
        private let pages: [HonbakoKit.Page]
        private var isHeld = false
        private var held: [CheckedContinuation<Void, Never>] = []

        init(pages: [HonbakoKit.Page]) { self.pages = pages }
        func hold() { isHeld = true }
        func release() {
            isHeld = false
            held.forEach { $0.resume() }
            held = []
        }

        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
            asked += 1
            if isHeld { await withCheckedContinuation { held.append($0) } }
            return pages
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch { .init(entries: []) }
    }

    private func withOverrides(_ values: [String: Any], _ body: () async throws -> Void) async throws {
        try await WebtoonFixture.withOverrides(values, body)
    }
}
