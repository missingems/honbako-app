@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoChapterBoundaryTests {
    @Test("Chapter boundaries show a quiet end without naming or linking an adjacent chapter")
    func nextAndEndStates() {
        let view = HonbakoChapterBoundaryView()
        var continued = false
        view.onContinue = { continued = true }
        view.show(.init(side: .next, to: .init(key: "second", chapterNumber: 2)))
        #expect(view.titleLabel.text == "Chapter End")
        #expect(view.detailLabel.text == nil && view.detailLabel.isHidden)
        #expect(view.continueButton.isHidden)
        view.continueButton.sendActions(for: .touchUpInside)
        #expect(!continued, "An old chapter-link action must not survive on the quiet boundary")
        view.show(.init(side: .next, to: nil))
        #expect(view.titleLabel.text == "You’ve Reached the End", "The last chapter's end is the end of the book")
        #expect(view.continueButton.isHidden)
        #expect(view.detailLabel.text == "There are no more chapters to read." && !view.detailLabel.isHidden)
        view.show(.init(side: .previous, to: .init(key: "first", chapterNumber: 1)))
        #expect(view.titleLabel.text == "Chapter 1 End")
        #expect(view.detailLabel.text == nil && view.continueButton.isHidden)
        view.show(.init(side: .previous, to: nil))
        #expect(view.titleLabel.text == "The Beginning")
        view.namesBeginning = false
        view.show(.init(side: .previous, to: nil))
        #expect(view.titleLabel.text == nil)
        view.show(.init(side: .previous, to: .init(key: "first", chapterNumber: 1)))
        #expect(view.titleLabel.text == "Chapter 1 End", "A previous chapter's end is still named")
    }

    @Test("A failed chapter keeps retry available without leaking it into the normal page boundary")
    func failureCanRetryThenReturnToQuietEnd() {
        let view = HonbakoChapterBoundaryView()
        var retries = 0
        view.showError { retries += 1 }
        #expect(view.titleLabel.text == "Chapter Unavailable")
        #expect(!view.continueButton.isHidden)
        #expect(view.continueButton.configuration?.title == "Try Again")
        view.continueButton.sendActions(for: .touchUpInside)
        #expect(retries == 1)
        view.show(.init(side: .next, to: .init(key: "second", chapterNumber: 2)))
        #expect(view.titleLabel.text == "Chapter End")
        #expect(view.detailLabel.isHidden && view.continueButton.isHidden)
        view.continueButton.sendActions(for: .touchUpInside)
        #expect(retries == 1)
    }

    @Test("Both sides of a chapter boundary name the chapter that actually finished")
    func numberedEnd() {
        let view = HonbakoChapterBoundaryView()
        let current = HonbakoKit.Chapter(key: "current", chapterNumber: 53.5)
        let next = HonbakoKit.Chapter(key: "next", chapterNumber: 54)
        view.show(.init(side: .next, from: current, to: next))
        #expect(view.titleLabel.text == "Chapter 53.5 End")
        view.show(.init(side: .previous, from: next, to: current))
        #expect(view.titleLabel.text == "Chapter 53.5 End")
    }

    @Test("A landscape chapter's last spread turns straight onto the next chapter's first spread, whose leaves become that chapter's", arguments: [ReadingMode.rtl, .ltr])
    func landscapeBoundaryHandoff(mode: ReadingMode) async throws {
        let fixture = makeReader(mode: mode, size: CGSize(width: 1000, height: 700))
        defer { fixture.close() }
        let reader = fixture.reader
        reader.move(toPage: 4, animated: false)
        try await wait {
            reader.graph.nextPreviews.count == 2
                && reader.graph.nextPreviews.allSatisfy { $0.leaf.pageView?.honbakoIsImageReady == true }
        }
        let covers = reader.graph.nextPreviews.map(\.leaf)
        #expect(covers.map { $0.page?.index } == [0, 1], "The next chapter's first pair, as it opens")
        #expect(covers.allSatisfy { $0.page?.chapterKey == fixture.next.key })
        let pager = try pager(in: reader)
        let current = try #require(pager.viewControllers?.first)
        let seam = try #require(reader.getPageController(after: current) as? ReaderBookSpreadViewController)
        #expect(Set(seam.leaves.map(ObjectIdentifier.init)) == Set(covers.map(ObjectIdentifier.init)),
                "No page stands between the chapters")
        #expect(fixture.holding.entered.isEmpty, "Preparing the next chapter must not select it")

        advance(reader, mode: mode)
        try await wait { reader.pageList.chapter?.id == fixture.next.id && reader.currentPage == 1 }
        let nextPager = try self.pager(in: reader)
        let opening = try #require(nextPager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(Set(opening.leaves.map(ObjectIdentifier.init)) == Set(covers.map(ObjectIdentifier.init)),
                "The previews become the chapter's first pages without replacing their artwork")
        #expect(reader.visibleActualPageRange(in: opening) == 1...2)
        #expect(fixture.holding.entered.map(\.key) == [fixture.next.key])
        #expect(fixture.requests.keys == [fixture.next.key])
        #expect(reader.honbakoReadyForOpening)

        advance(reader, mode: mode)
        #expect(reader.currentPage == 3)
        let second = try #require((try self.pager(in: reader)).viewControllers)
        #expect(reader.visibleActualPageRange(in: second) == 3...4)
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5]])
        #expect(fixture.holding.shown.allSatisfy { $0.lowerBound >= 1 }, "Only pages are reported")

        fixture.window.frame.size = CGSize(width: 450, height: 800)
        try await settle(reader, window: fixture.window)
        #expect(reader.pageInFocus == 3)
        #expect(reader.currentPage == 3)
        let portrait = try self.pager(in: reader)
        #expect(!(portrait is HonbakoPageCurlViewController))
        #expect(reader.visibleActualPageRange(in: try #require(portrait.viewControllers)) == 3...3)
    }

    @Test("Portrait swipes from the last page directly to the next chapter's first, then page two")
    func portraitBoundaryHandoff() async throws {
        let fixture = makeReader(mode: .rtl, size: CGSize(width: 450, height: 800))
        defer { fixture.close() }
        let reader = fixture.reader
        reader.move(toPage: 4, animated: false)
        try await wait { reader.graph.nextPreviews.first?.leaf.pageView?.honbakoIsImageReady == true }
        let cover = try #require(reader.graph.nextPreviews.first?.leaf)
        reader.turn(left: true)
        try await wait { reader.pageList.chapter?.id == fixture.next.id && reader.currentPage == 1 }
        let opened = try self.pager(in: reader)
        #expect(opened.viewControllers?.first === cover)
        #expect(cover.page?.chapterKey == fixture.next.key && cover.page?.index == 0)
        reader.turn(left: true)
        #expect(reader.currentPage == 2)
        #expect(reader.visibleActualPageRange(in: try #require(opened.viewControllers)) == 2...2)
        #expect(fixture.requests.keys == [fixture.next.key])
    }

    private func makeReader(mode: ReadingMode, size: CGSize) -> BoundaryFixture {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var settings = original
        settings["Reader.pagedPageLayout"] = "auto"
        settings["Reader.splitWideImages"] = false
        settings["Reader.pagedPageOffset"] = false
        settings["Reader.animatePageTransitions"] = false
        settings["HonbakoDebugAdsOff"] = true
        defaults.setVolatileDomain(settings, forName: UserDefaults.argumentDomain)
        let current = HonbakoKit.Chapter(key: "boundary-current", chapterNumber: 53)
        let next = HonbakoKit.Chapter(key: "boundary-next", chapterNumber: 54)
        let holding = PageScreenTestHost(chapters: [current, next])
        let store = ReaderTemporaryPageStore()
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "boundary-test", key: "book", title: "Boundary"), temporaryPageStore: store)
        let requests = BoundaryRequests()
        reader.host = holding
        reader.readingMode = mode
        reader.chapter = current
        reader.pageList.show(pages(for: current, count: 4), of: current)
        reader.pageList.givesPages = { chapter in
            requests.keys.append(chapter.key)
            return pages(for: chapter, count: chapter.id == next.id ? 5 : 4)
        }
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = reader
        window.isHidden = false
        reader.loadPageControllers(chapter: current)
        reader.fetchImages(of: 1...4)
        reader.view.layoutIfNeeded()
        return BoundaryFixture(reader: reader, window: window, holding: holding, store: store,
            current: current, next: next, requests: requests, defaults: original)
    }

    private func pages(for chapter: HonbakoKit.Chapter, count: Int) -> [ChapterPage] {
        (0..<count).map { index in
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 120), format: format).image { context in
                UIColor(white: CGFloat(index + 1) / CGFloat(count + 1), alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 80, height: 120))
            }
            return ChapterPage(sourceId: "boundary-test", chapterId: chapter.key, index: index, image: image)
        }
    }

    private func advance(_ reader: ReaderPagedViewController, mode: ReadingMode) {
        if mode == .rtl { reader.turn(left: true) } else { reader.turn(left: false) }
    }

    private func labels(in view: UIView) -> [String] {
        (view as? UILabel).flatMap(\.text).map { [$0] } ?? view.subviews.flatMap { labels(in: $0) }
    }

    private func pager(in reader: ReaderPagedViewController) throws -> UIPageViewController {
        try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    private func settle(_ reader: ReaderPagedViewController, window: UIWindow) async throws {
        for _ in 0..<4 {
            window.setNeedsLayout(); reader.view.setNeedsLayout()
            window.layoutIfNeeded(); reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
        }
    }
}

@MainActor
private final class BoundaryRequests {
    var keys: [String] = []
}

@MainActor
private struct BoundaryFixture {
    let reader: ReaderPagedViewController
    let window: UIWindow
    let holding: PageScreenTestHost
    let store: ReaderTemporaryPageStore
    let current: HonbakoKit.Chapter
    let next: HonbakoKit.Chapter
    let requests: BoundaryRequests
    let defaults: [String: Any]
    func close() {
        window.isHidden = true
        window.rootViewController = nil
        UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain)
        Task { await store.removeAll() }
    }
}
