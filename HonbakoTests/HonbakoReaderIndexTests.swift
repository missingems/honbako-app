@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderIndexTests {
    @Test("Front matter preserves canonical page identities on either binding", arguments: [ReadingMode.ltr, .rtl])
    func physicalOpening(mode: ReadingMode) async throws {
        let fixture = makeReader(mode: mode, size: CGSize(width: 1000, height: 700))
        defer { fixture.close() }
        let reader = fixture.reader
        reader.move(toPage: 1, animated: false)
        try await settle(reader, window: fixture.window)
        let pager = try pager(in: reader)
        let spread = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
        let indexSide = mode == .rtl ? 1 : 0
        #expect(spread.leaves[indexSide] is HonbakoIndexLeafViewController)
        #expect(spread.leaves[1 - indexSide] === reader.pageViewControllers[0])
        #expect(reader.pageList.pages.count == 6)
        #expect(reader.pageViewControllers.count == 6)
        #expect(reader.visibleActualPageRange(in: spread) == 1...1)
        #expect(fixture.delegate.shown.last == 1...1)
        let originalPages = reader.pageViewControllers
        reader.move(toPage: 2, animated: false)
        #expect(reader.visibleActualPageRange(in: try #require(pager.viewControllers)) == 2...2)
        #expect(reader.honbakoScrubberSpreads.prefix(3) == [[1], [2], [3, 4]])
        reader.move(toPage: 1, animated: false)
        let returned = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(returned.leaves[indexSide] is HonbakoIndexLeafViewController)
        #expect(returned.leaves[1 - indexSide] === originalPages[0])
        #expect(reader.pageViewControllers.elementsEqual(originalPages, by: { $0 === $1 }))
        #expect(fixture.delegate.shown.allSatisfy { $0.lowerBound >= 1 && $0.upperBound <= 6 })

        let key = "Reader.pagedPageOffset.\(reader.manga.identifier)"
        defer { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(true, forKey: key)
        reader.rebuildBookPlan()
        #expect(reader.honbakoScrubberSpreads.prefix(3) == [[1], [2, 3], [4, 5]])
    }

    @Test("A portrait index reports no fake progress and swipes to and back from the real first page")
    func portraitIndexIsNotAChapterPage() async throws {
        let fixture = makeReader(mode: .rtl, size: CGSize(width: 450, height: 700))
        defer { fixture.close() }
        let reader = fixture.reader
        reader.move(toPage: 0, animated: false)
        try await settle(reader, window: fixture.window)
        let pager = try pager(in: reader)
        let index = try #require(pager.viewControllers?.first as? HonbakoIndexLeafViewController)
        #expect(!(pager is HonbakoPageCurlViewController))
        #expect(pager.view.accessibilityIdentifier == "honbako.reader.slide")
        #expect(reader.currentPage == 0)
        #expect(fixture.delegate.shown.isEmpty)
        #expect(reader.visibleActualPageRange(in: index) == nil)
        #expect(reader.getPageController(before: index) == nil)
        #expect(reader.getPageController(after: index) === reader.pageViewControllers[0])
        reader.move(toPage: 1, animated: false)
        #expect(fixture.delegate.shown.last == 1...1)
        #expect(reader.getPageController(before: reader.pageViewControllers[0]) === index)
        let count = fixture.delegate.shown.count
        reader.move(toPage: 0, animated: false)
        #expect(fixture.delegate.shown.count == count)
        #expect(reader.pageList.pages.count == 6)

        fixture.window.frame.size = CGSize(width: 1000, height: 700)
        try await settle(reader, window: fixture.window)
        let wide = try self.pager(in: reader)
        let spread = try #require(wide.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(spread.leaves[1] === index)
        #expect(spread.leaves[0] === reader.pageViewControllers[0])
        #expect(reader.visibleActualPageRange(in: spread) == 1...1)
    }

    @Test("Resumed openings omit front matter and keep the requested real page")
    func resumedPageIsExact() async throws {
        let fixture = makeReader(mode: .ltr, size: CGSize(width: 450, height: 700), includeIndex: false)
        defer { fixture.close() }
        fixture.reader.move(toPage: 4, animated: false)
        try await settle(fixture.reader, window: fixture.window)
        let pager = try pager(in: fixture.reader)
        #expect(pager.viewControllers?.first === fixture.reader.pageViewControllers[3])
        #expect(fixture.reader.currentPage == 4)
        #expect(fixture.delegate.shown.last == 4...4)
    }

    private func makeReader(mode: ReadingMode, size: CGSize, includeIndex: Bool = true) -> Fixture {
        let store = ReaderTemporaryPageStore()
        let chapter = HonbakoKit.Chapter(key: "first")
        let manga = HonbakoKit.Manga(sourceKey: "sumi-index-test", key: "book", title: "Index test")
        let reader = ReaderPagedViewController(source: nil, manga: manga, temporaryPageStore: store)
        let delegate = PageScreenTestHost()
        reader.host = delegate
        reader.readingMode = mode
        reader.chapter = chapter
        if includeIndex { reader.honbakoOpeningIndex = HonbakoReaderIndex(manga: manga, chapters: [], openingChapterKey: chapter.key) }
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = reader
        window.isHidden = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        reader.pageList.show((0..<6).map { .init(sourceId: manga.sourceKey, chapterId: chapter.id, index: $0, image: image) }, of: chapter)
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...6)
        reader.view.layoutIfNeeded()
        return Fixture(reader: reader, delegate: delegate, window: window, store: store)
    }

    private func settle(_ reader: ReaderPagedViewController, window: UIWindow) async throws {
        for _ in 0..<4 {
            window.setNeedsLayout(); reader.view.setNeedsLayout()
            window.layoutIfNeeded(); reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
    }

    private func pager(in reader: ReaderPagedViewController) throws -> UIPageViewController {
        try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
    }

    @MainActor private struct Fixture {
        let reader: ReaderPagedViewController
        let delegate: PageScreenTestHost
        let window: UIWindow
        let store: ReaderTemporaryPageStore
        func close() {
            window.isHidden = true
            window.rootViewController = nil
            Task { await store.removeAll() }
        }
    }
}
