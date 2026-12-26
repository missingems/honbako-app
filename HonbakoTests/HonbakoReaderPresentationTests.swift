@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderPresentationTests {
    @Test("Paper stays full bleed under every asymmetric system bar inset")
    func fullBleedPaper() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        for insets in [UIEdgeInsets.zero, UIEdgeInsets(top: 24, left: 51, bottom: 34, right: 84)] {
            #expect(HonbakoReaderPresentation.contentFrame(in: bounds, safeAreaInsets: insets) == bounds)
        }
    }

    @Test("The reader claims the status bar over the library, so hiding it reaches the system")
    func readerOwnsStatusBar() {
        let content = UIViewController()
        let reader = HonbakoDirectReaderController(content: content)
        #expect(reader.modalPresentationCapturesStatusBarAppearance)
        #expect(reader.childForStatusBarHidden === content)
    }

    @Test("Every screen shows whole pages: one held upright, both held sideways")
    func explicitSizingPolicy() {
        let wide = HonbakoReaderPresentation.resolve(viewport: CGSize(width: 1000, height: 700), readingMode: .ltr, reduceMotion: false)
        let tall = HonbakoReaderPresentation.resolve(viewport: CGSize(width: 450, height: 700), readingMode: .ltr, reduceMotion: false)
        #expect(wide.pageSizing == .fit && tall.pageSizing == .fit)
        #expect(wide.usesDoublePages && wide.usesCustomCurl)
        #expect(!tall.usesDoublePages && !tall.usesCustomCurl)
    }

    @Test("Choosing the second leaf keeps its exact canonical page through fit changes and folding")
    func canonicalFocusSurvivesFold() async throws {
        let store = ReaderTemporaryPageStore()
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "sumi-test", key: "canonical-focus", title: "Canonical focus"),
            temporaryPageStore: store)
        let delegate = PageScreenTestHost()
        reader.host = delegate
        reader.readingMode = .ltr
        let chapter = HonbakoKit.Chapter(key: "canonical-focus")
        reader.chapter = chapter
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        window.rootViewController = reader
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
            Task { await store.removeAll() }
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        reader.pageList.show((0..<8).map {
            .init(sourceId: "sumi-test", chapterId: chapter.id, index: $0, image: image)
        }, of: chapter)
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...8)
        try await settle(reader, window: window)
        reader.honbakoMove(toCanonicalPage: 6)
        try await settle(reader, window: window)
        let wide = try pager(in: reader)
        let spread = try #require(wide.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(reader.visibleActualPageRange(in: spread) == 5...6)
        #expect(reader.pageInFocus == 6)
        #expect(delegate.shown.last == 6...6)
        #expect(reader.pageInFocus == 6)
        window.frame.size = CGSize(width: 450, height: 700)
        try await settle(reader, window: window)
        let portrait = try pager(in: reader)
        #expect(!(portrait is HonbakoPageCurlViewController))
        #expect(portrait.view.accessibilityIdentifier == "honbako.reader.slide")
        #expect(portrait.viewControllers?.first === reader.pageViewControllers[5])
        #expect(reader.pageInFocus == 6)
        #expect(delegate.shown.last == 6...6)
        window.frame.size = CGSize(width: 1000, height: 700)
        try await settle(reader, window: window)
        let returnedPager = try pager(in: reader)
        let returned = try #require(returnedPager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(reader.visibleActualPageRange(in: returned) == 5...6)
        #expect(reader.pageInFocus == 6)
        #expect(delegate.shown.last == 6...6)
    }

    @Test("Preparing a scrub destination waits for both leaves without moving or reporting progress")
    func prepareCompleteSpreadBeforeMoving() async throws {
        let (reader, window, store, delegate, image) = preparationReader(key: "prepare-both-leaves")
        defer {
            window.isHidden = true
            window.rootViewController = nil
            Task { await store.removeAll() }
        }
        try await settle(reader, window: window)
        let current = try #require(try pager(in: reader).viewControllers?.first)
        let reports = delegate.shown
        #expect(reader.pageInFocus == 1)
        #expect(reader.honbakoReadyForOpening)
        let first = try #require(reader.pageViewControllers[2].pageView)
        let partner = try #require(reader.pageViewControllers[3].pageView)
        first.setPageImage(nil)
        partner.setPageImage(nil)

        var result: Bool?
        let preparation = Task { @MainActor in
            let ready = await reader.honbakoPrepareCanonicalPage(3)
            result = ready
            return ready
        }
        defer { preparation.cancel() }
        try await Task.sleep(for: .milliseconds(80))
        #expect(result == nil)
        first.setPageImage(image)
        try await Task.sleep(for: .milliseconds(80))
        #expect(result == nil, "A loaded requested page cannot substitute for its missing partner")
        #expect(reader.pageInFocus == 1)
        #expect(delegate.shown == reports)
        #expect(try pager(in: reader).viewControllers?.first === current)

        partner.setPageImage(image)
        #expect(await preparation.value)
        #expect(reader.pageInFocus == 1)
        #expect(delegate.shown == reports)
        #expect(try pager(in: reader).viewControllers?.first === current)

        reader.honbakoMove(toCanonicalPage: 3)
        try await settle(reader, window: window)
        #expect(reader.pageInFocus == 3)
        #expect(reader.honbakoReadyForOpening)
        partner.setPageImage(nil)
        #expect(!reader.honbakoReadyForOpening, "Visible readiness requires the whole spread, not just page 3")
        partner.setPageImage(image)
        #expect(!reader.honbakoReadyForOpening, "A late visible leaf becomes ready after its fade")
        let revealDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !reader.honbakoReadyForOpening, ContinuousClock.now < revealDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reader.honbakoReadyForOpening)
    }

    @Test("Canceling a pending scrub preparation retains the current spread and history")
    func cancelSpreadPreparation() async throws {
        let (reader, window, store, delegate, image) = preparationReader(key: "cancel-preparation")
        defer {
            window.isHidden = true
            window.rootViewController = nil
            Task { await store.removeAll() }
        }
        try await settle(reader, window: window)
        let current = try #require(try pager(in: reader).viewControllers?.first)
        let reports = delegate.shown
        let partner = try #require(reader.pageViewControllers[3].pageView)
        partner.setPageImage(nil)
        var result: Bool?
        let preparation = Task { @MainActor in
            let ready = await reader.honbakoPrepareCanonicalPage(3)
            result = ready
            return ready
        }
        defer { preparation.cancel() }
        try await Task.sleep(for: .milliseconds(80))
        #expect(result == nil)
        preparation.cancel()
        #expect(!(await preparation.value))
        partner.setPageImage(image)
        try await Task.sleep(for: .milliseconds(80))
        #expect(reader.pageInFocus == 1)
        #expect(delegate.shown == reports)
        #expect(try pager(in: reader).viewControllers?.first === current)
        #expect(reader.honbakoReadyForOpening)
    }

    @Test("A new chapter cannot prepare using the previous chapter's loaded spread")
    func rejectStaleChapterPreparation() async throws {
        let (reader, window, store, delegate, _) = preparationReader(key: "previous-chapter")
        defer {
            window.isHidden = true
            window.rootViewController = nil
            Task { await store.removeAll() }
        }
        try await settle(reader, window: window)
        let current = try #require(try pager(in: reader).viewControllers?.first)
        let reports = delegate.shown
        let loadedChapter = try #require(reader.pageList.chapter)
        #expect(reader.honbakoReadyForOpening)
        reader.chapter = HonbakoKit.Chapter(key: "new-chapter")

        #expect(reader.pageList.chapter?.id == loadedChapter.id)
        #expect(!(await reader.honbakoPrepareCanonicalPage(3)))
        #expect(!reader.honbakoReadyForOpening)
        #expect(reader.pageInFocus == 1)
        #expect(delegate.shown == reports)
        #expect(try pager(in: reader).viewControllers?.first === current)
    }

    @Test("A landscape leaf uses its parent book viewport and respects Reduce Motion")
    func viewportPolicy() {
        let landscape = CGSize(width: 1000, height: 700)
        let book = HonbakoReaderPresentation.resolve(viewport: landscape, readingMode: .rtl, reduceMotion: false)
        #expect(book.pageSizing == .fit)
        #expect(book.usesDoublePages && book.usesCustomCurl)
        let reduced = HonbakoReaderPresentation.resolve(viewport: landscape, readingMode: .rtl, reduceMotion: true)
        #expect(reduced.pageSizing == .fit)
        #expect(reduced.usesDoublePages && !reduced.usesCustomCurl)
        for viewport in [CGSize(width: 450, height: 700), CGSize(width: 700, height: 700), .zero] {
            let single = HonbakoReaderPresentation.resolve(viewport: viewport, readingMode: .ltr, reduceMotion: false)
            #expect(single.pageSizing == .fit)
            #expect(!single.usesDoublePages && !single.usesCustomCurl)
        }
        let vertical = HonbakoReaderPresentation.resolve(viewport: landscape, readingMode: .vertical, reduceMotion: false)
        #expect(!vertical.usesCustomCurl && !vertical.usesDoublePages)
    }

    @Test("Folding switches between portrait swipe and landscape curl with the same complete artwork")
    func foldAndFit() async throws {
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        var reducedMotion = false
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "sumi-test", key: "adaptive", title: "Adaptive"),
            temporaryPageStore: store, reduceMotionEnabled: { reducedMotion })
        reader.readingMode = .ltr
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        window.rootViewController = reader
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 1200), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 1200))
            UIColor.black.setFill()
            context.fill(CGRect(x: 20, y: 120, width: 560, height: 960))
        }
        let chapter = HonbakoKit.Chapter(key: "adaptive")
        reader.chapter = chapter
        reader.pageList.show((0..<6).map {
            .init(sourceId: "sumi-test", chapterId: chapter.id, index: $0, image: image)
        }, of: chapter)
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...6)
        reader.view.layoutIfNeeded()
        reader.move(toPage: 3, animated: false)
        try await settle(reader, window: window)
        let firstPager = try pager(in: reader)
        #expect(firstPager is HonbakoPageCurlViewController)
        try assertCompleteLeaves(in: firstPager, image: image)
        #expect(reader.currentPage == 3)
        let paperFrame = firstPager.view.frame
        #expect(reader.honbakoEffectivePageSizing == .fit)
        #expect(firstPager.view.frame == paperFrame)

        let oldControllers = try #require(firstPager.viewControllers)
        let current = try #require(oldControllers.first)
        let pending = try #require(firstPager.dataSource?.pageViewController(firstPager, viewControllerAfter: current))
        reader.pageViewController(firstPager, willTransitionTo: [pending])
        window.frame.size = CGSize(width: 450, height: 700)
        try await settle(reader, window: window)
        #expect(try pager(in: reader) !== firstPager)
        #expect(reader.currentPage == 3)
        reader.pageViewController(firstPager, didFinishAnimating: true,
            previousViewControllers: oldControllers, transitionCompleted: false)
        try await settle(reader, window: window)
        let portraitPager = try pager(in: reader)
        #expect(!(portraitPager is HonbakoPageCurlViewController))
        #expect(portraitPager.transitionStyle == .scroll)
        #expect(portraitPager.view.accessibilityIdentifier == "honbako.reader.slide")
        let single = try #require(portraitPager.viewControllers?.first as? ReaderPageViewController)
        #expect(single.zoomView?.effectivePageSizing == .fit)
        #expect(single.zoomView?.zoomScale == 1)
        #expect(single.pageView?.imageView.image === image)
        #expect(reader.currentPage == 3)

        window.frame.size = CGSize(width: 1000, height: 700)
        try await settle(reader, window: window)
        let unfolded = try pager(in: reader)
        #expect(unfolded is HonbakoPageCurlViewController)
        try assertCompleteLeaves(in: unfolded, image: image)
        #expect(reader.currentPage == 3)

        reducedMotion = true
        NotificationCenter.default.post(name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        try await settle(reader, window: window)
        let reducedPager = try pager(in: reader)
        #expect(!(reducedPager is HonbakoPageCurlViewController))
        try assertCompleteLeaves(in: reducedPager, image: image)
        #expect(reader.currentPage == 3)
    }

    private func preparationReader(key: String) -> (ReaderPagedViewController, UIWindow, ReaderTemporaryPageStore, PageScreenTestHost, UIImage) {
        let store = ReaderTemporaryPageStore()
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "sumi-test", key: key, title: "Scrub preparation"),
            temporaryPageStore: store)
        let delegate = PageScreenTestHost()
        reader.host = delegate
        reader.readingMode = .ltr
        let chapter = HonbakoKit.Chapter(key: key)
        reader.chapter = chapter
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        window.rootViewController = reader
        window.isHidden = false
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        reader.pageList.show((0..<6).map {
            .init(sourceId: "sumi-test", chapterId: chapter.id, index: $0, image: image)
        }, of: chapter)
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...6)
        reader.honbakoMove(toCanonicalPage: 1)
        return (reader, window, store, delegate, image)
    }

    private func settle(_ reader: ReaderPagedViewController, window: UIWindow) async throws {
        for _ in 0..<4 {
            window.setNeedsLayout()
            reader.view.setNeedsLayout()
            window.layoutIfNeeded()
            reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    private func pager(in reader: ReaderPagedViewController) throws -> UIPageViewController {
        try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
    }

    private func assertCompleteLeaves(in pager: UIPageViewController, image: UIImage) throws {
        let spread = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(spread.leaves.count == 2)
        for leaf in spread.leaves {
            let page = try #require(leaf as? ReaderPageViewController)
            let zoom = try #require(page.zoomView)
            let pageView = try #require(page.pageView)
            #expect(zoom.effectivePageSizing == .fit)
            #expect(zoom.baselineZoomScale == 1)
            #expect(zoom.zoomScale == 1)
            #expect(pageView.imageView.image === image)
            let sourceFrame = ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: pageView.imageView.bounds)
            let frame = pageView.imageView.convert(sourceFrame, to: zoom)
            #expect(frame.minX >= zoom.bounds.minX - 0.5)
            #expect(frame.maxX <= zoom.bounds.maxX + 0.5)
            #expect(frame.minY >= zoom.bounds.minY - 0.5)
            #expect(frame.maxY <= zoom.bounds.maxY + 0.5)
            let original = CGRect(x: 0, y: 0, width: 600, height: 1200)
            #expect(pageView.contentFrameForPageSizing(original, sizing: .fit) == original)
        }
    }
}
