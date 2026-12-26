@testable import Honbako
import AsyncDisplayKit
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPagedReaderContractTests {
    @Test("A new reader loads no view, starts right to left and reports page 0 before any chapter")
    func beforeChapter() {
        let reader = ReaderPagedViewController(source: nil, manga: PagedFixture.manga(),
                                               temporaryPageStore: ReaderTemporaryPageStore())
        #expect(!reader.isViewLoaded, "init never loads the view")
        #expect(reader.readingMode == .rtl)
        #expect(reader.host == nil)
        #expect(reader.chapter == nil)
        #expect(reader.currentPage == 0)
        #expect(reader.pageViewControllers.isEmpty)
        #expect(reader.displayPageCount == 0)
        #expect(reader.pageInFocus == 0, "No focus and no pages: the display page itself")
        #expect(!reader.honbakoReadyForOpening)
        #expect(reader.openingStage != .ready)
        #expect(reader.openingStage == .waiting)
        #expect(!reader.showsChapterEnd)
        #expect(reader.coachedPage == nil)
        #expect(reader.honbakoScrubberPageCount == 0)
        #expect(reader.honbakoScrubberCurrentPage == 1)
        #expect(reader.honbakoPageForScrubber(1) == nil)
        #expect(reader.bookPlan == nil)
        #expect(reader.honbakoOpeningIndex == nil)
        #expect(!reader.isViewLoaded, "None of those queries loads the view")
        #expect(reader.honbakoEffectivePageSizing == .fit)
    }

    @Test("Portrait shows one plain sliding pager over the canvas edges with the spine on top")
    func portraitSurface() async throws {
        for idiom in [UIUserInterfaceIdiom.pad, .phone] {
            let rig = PagedRig(size: PagedFixture.portrait)
            defer { rig.close() }
            rig.reader.traitOverrides.userInterfaceIdiom = idiom
            try await rig.open(PagedFixture.chapter("portrait"), startPage: 2)
            let pager = try rig.pager()
            #expect(!(pager is HonbakoPageCurlViewController))
            #expect(pager.transitionStyle == .scroll)
            #expect(pager.navigationOrientation == .horizontal)
            #expect(pager.spineLocation == .none)
            #expect(pager.view.accessibilityIdentifier == "honbako.reader.slide")
            #expect(pager.delegate === rig.reader)
            #expect(pager.dataSource === rig.reader)
            let sideColumn = HonbakoDisplayCanvas.sideColumnEdge(in: rig.reader.view) != nil
            if idiom == .phone, sideColumn {
                #expect(pager.view.frame == rig.reader.view.bounds, "The paper fills the screen under a side column")
            } else if idiom == .phone {
                #expect(pager.view.frame == HonbakoReaderPresentation.contentFrame(in: rig.reader.view.bounds,
                    safeAreaInsets: rig.window.safeAreaInsets, avoidsDisplayCutout: true))
            } else {
                #expect(pager.view.frame == rig.reader.view.bounds, "Without a cutout the pager fills the reader")
            }
            #expect(pager.view.autoresizingMask == [.flexibleWidth, .flexibleHeight])
            #expect(rig.reader.children.compactMap { $0 as? UIPageViewController }.count == 1)
            let subviews = rig.reader.view.subviews
            #expect(subviews.first is HonbakoPageEdgeBackgroundView, "Canvas edges sit behind the pager")
            #expect(subviews.contains { $0 is ReaderBookSpineView })
            #expect(!rig.reader.pairsPages)
            let visible = try #require(pager.viewControllers?.first as? ReaderPageViewController)
            #expect(pager.viewControllers?.count == 1)
            #expect(visible === rig.reader.pageViewControllers[1])
            #expect(visible.bookBindingEdge == .none)
            #expect(rig.reader.pageTurnCadence != nil)
            #expect(rig.reader.pageTurnCadence?.isActive == false)
            if idiom == .phone, sideColumn {
                #expect(rig.reader.statusBarStyle == .default,
                        "A page under the side column leaves no cutout margin to tint the status bar from")
            } else if idiom == .phone {
                try await rig.wait { rig.reader.canvasEdges.colors != nil }
                #expect(rig.reader.canvasEdges.frame == rig.reader.view.bounds)
                #expect(rig.reader.statusBarStyle == .darkContent,
                        "A phone tints the status bar from the white top margin of the visible print")
            } else {
                #expect(rig.reader.statusBarStyle == .default, "Only a reader avoiding a display cutout tints the status bar")
            }
        }
    }

    @Test("On a phone the canvas margins and the status bar follow the visible print as pages turn")
    func canvasStatusBarFollowsPage() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        rig.reader.traitOverrides.userInterfaceIdiom = .phone
        let light = PagedFixture.image(size: CGSize(width: 400, height: 600), color: .white)
        let dark = PagedFixture.image(size: CGSize(width: 400, height: 600), color: .black)
        rig.reader.pageList.givesPages = { chapter in
            PagedFixture.pages(for: chapter, count: 2, image: light)
                + [ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: chapter.key, index: 2, image: dark)]
        }
        try await rig.open(PagedFixture.chapter("canvas"), startPage: 1)
        guard HonbakoDisplayCanvas.sideColumnEdge(in: rig.reader.view) == nil else {
            #expect(rig.reader.canvasEdges.colors == nil)
            #expect(rig.reader.statusBarStyle == .default)
            return
        }
        try await rig.wait { rig.reader.statusBarStyle == .darkContent }
        #expect(rig.reader.statusBarStyle == .darkContent, "A white margin takes dark status text")
        rig.reader.honbakoMove(toCanonicalPage: 3)
        try await rig.wait { rig.reader.statusBarStyle == .lightContent }
        #expect(rig.reader.statusBarStyle == .lightContent, "A black margin takes light status text")
        rig.reader.honbakoMove(toCanonicalPage: 2)
        try await rig.wait { rig.reader.statusBarStyle == .darkContent }
        #expect(rig.reader.statusBarStyle == .darkContent)
    }

    @Test("The margins fade to the page a finger turned to, and take it on at once in a new size")
    func canvasFadesAfterAFingersTurn() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        rig.reader.traitOverrides.userInterfaceIdiom = .phone
        let light = PagedFixture.image(size: CGSize(width: 400, height: 600), color: .white)
        let dark = PagedFixture.image(size: CGSize(width: 400, height: 600), color: .black)
        rig.reader.pageList.givesPages = { chapter in
            [light, dark, light].enumerated().map { index, image in
                ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: chapter.key, index: index, image: image)
            }
        }
        try await rig.open(PagedFixture.chapter("fade"), startPage: 1)
        guard HonbakoDisplayCanvas.paperAvoidsDisplayCutout(in: rig.reader.view) else { return }
        try await rig.wait { rig.reader.canvasEdges.colors != nil }
        let edges = rig.reader.canvasEdges, white = try #require(edges.leadingColor)
        #expect(edges.fadeDuration == 0, "The first page has nothing to fade from")
        let pager = try rig.pager(), shown = try #require(pager.viewControllers?.first)
        let next = try #require(rig.reader.pageViewController(pager, viewControllerBefore: shown))
        rig.reader.pageViewController(pager, willTransitionTo: [next])
        pager.setViewControllers([next], direction: .reverse, animated: false)
        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [shown], transitionCompleted: true)
        #expect(edges.fadeDuration > 0)
        try await rig.wait { edges.leadingColor != white }
        #expect(edges.leadingColor != white)
        rig.reader.updateCanvasEdges()
        #expect(edges.fadeDuration == 0, "The same page again is no turn")
    }

    @Test("On a phone turned sideways, each side margin continues the page beside it")
    func canvasSidesFollowTheirPages() async throws {
        let rig = PagedRig(size: PagedFixture.landscape)
        defer { rig.close() }
        rig.reader.traitOverrides.userInterfaceIdiom = .phone
        let light = PagedFixture.image(size: CGSize(width: 400, height: 600), color: .white)
        let dark = PagedFixture.image(size: CGSize(width: 400, height: 600), color: .black)
        rig.reader.pageList.givesPages = { chapter in
            [dark, light, dark, light].enumerated().map { index, image in
                ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: chapter.key, index: index, image: image)
            }
        }
        try await rig.open(PagedFixture.chapter("sides"), startPage: 2)
        guard HonbakoDisplayCanvas.paperAvoidsDisplayCutout(in: rig.reader.view), try rig.pager().viewControllers?.count == 2 else { return }
        try await rig.wait { rig.reader.canvasEdges.colors != nil && rig.reader.canvasEdges.trailingPageColors != nil }
        let left = try #require(rig.reader.canvasEdges.colors), right = try #require(rig.reader.canvasEdges.trailingPageColors)
        #expect(left.leading != right.trailing)
        #expect(rig.reader.canvasEdges.trailingColor == right.trailing.uiColor.cgColor)
        rig.reader.honbakoMove(toCanonicalPage: 1)
        try await rig.wait { rig.reader.canvasEdges.blankSides.leading && rig.reader.canvasEdges.colors != nil }
        #expect(rig.reader.canvasEdges.leadingColor == nil, "Beside the blank page across from the cover, paper goes on")
        #expect(rig.reader.canvasEdges.trailingColor != nil)
    }

    @Test("Under a side column of bars the paper fills the screen, and pages slide under the column")
    func sideColumnPaperFillsScreen() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let rig = PagedRig(size: scene.coordinateSpace.bounds.size)
        defer { rig.window.windowScene = nil; rig.close() }
        rig.reader.traitOverrides.userInterfaceIdiom = .phone
        rig.window.windowScene = scene
        rig.window.frame = scene.coordinateSpace.bounds
        try await rig.open(PagedFixture.chapter("column"), startPage: 2)
        guard let edge = HonbakoDisplayCanvas.sideColumnEdge(in: rig.reader.view) else { return }
        let insets = rig.window.safeAreaInsets
        #expect((edge == .left ? insets.left : insets.right) > 0, "The column reaches into the window's safe area")
        #expect(try rig.pager().view.frame == rig.reader.view.bounds, "The paper runs under the side column")
        #expect(rig.reader.canvasEdges.colors == nil, "No cutout margin is left to fill")
    }

    @Test("Rotating rebuilds the pager and tells the shell which pages are now on screen")
    func rotationReportsVisiblePages() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("rotation"), startPage: 1)
        let pager = try rig.pager()
        let current = try #require(pager.viewControllers?.first)
        let next = try #require(rig.reader.pageViewController(pager, viewControllerBefore: current))
        pager.setViewControllers([next], direction: .reverse, animated: false)
        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [current],
                                      transitionCompleted: true)
        try await rig.settle()
        #expect(rig.holding.pages.last == 2)

        let changes = rig.holding.changes
        let reports = rig.holding.pages.count + rig.holding.shown.count
        rig.window.frame = CGRect(origin: .zero, size: PagedFixture.landscape)
        try await rig.settle()
        #expect(rig.reader.pairsPages)
        let spreadControllers = try #require(rig.pager().viewControllers)
        let spread = try #require(rig.reader.visibleActualPageRange(in: spreadControllers))
        #expect(spread.contains(2))
        #expect(rig.holding.pages.count + rig.holding.shown.count > reports, "The rebuilt spread is reported")
        if spread.count > 1 { #expect(rig.holding.shown.last == spread) } else { #expect(rig.holding.pages.last == 2) }
        #expect(rig.holding.changes > changes)

        rig.window.frame = CGRect(origin: .zero, size: PagedFixture.portrait)
        try await rig.settle()
        #expect(!rig.reader.pairsPages)
        let singleControllers = try #require(rig.pager().viewControllers)
        let single = try #require(rig.reader.visibleActualPageRange(in: singleControllers))
        #expect(rig.holding.pages.last == single.lowerBound)
        #expect(spread.contains(single.lowerBound))
    }

    @Test("Landscape presents book spreads: a Sumi curl pager, or a plain slide pager under Reduce Motion")
    func landscapePagers() async throws {
        for reduceMotion in [false, true] {
            let rig = PagedRig(size: PagedFixture.landscape, reduceMotion: reduceMotion)
            defer { rig.close() }
            try await rig.open(PagedFixture.chapter("landscape"), startPage: 1)
            let pager = try rig.pager()
            #expect((pager is HonbakoPageCurlViewController) == !reduceMotion)
            #expect(pager.transitionStyle == .scroll, "No pager is ever UIKit's page curl")
            #expect(pager.spineLocation == .none)
            #expect(pager.view.accessibilityIdentifier == (reduceMotion ? "honbako.reader.slide" : "honbako.reader.curl"))
            if let curl = pager as? HonbakoPageCurlViewController { #expect(curl.readingMode == rig.reader.readingMode) }
            #expect(rig.reader.pairsPages)
            #expect(rig.reader.bookPlan != nil)
            for page in 1...rig.count {
                rig.reader.move(toPage: page, animated: false)
                try await rig.settle()
                let visible = try #require(rig.pager().viewControllers)
                #expect(visible.count == 1)
                let spread = try #require(visible.first as? ReaderBookSpreadViewController)
                #expect(spread.leaves.count == 2)
                let pagerNow = try rig.pager()
                for neighbour in [rig.reader.pageViewController(pagerNow, viewControllerAfter: spread),
                                  rig.reader.pageViewController(pagerNow, viewControllerBefore: spread)] {
                    guard let neighbour else { continue }
                    #expect(neighbour is ReaderBookSpreadViewController)
                }
            }
            #expect(rig.reader.pageTurnCadence?.isActive == false)
        }
    }

    @Test("The page layout and preload settings are ignored: landscape always shows spreads")
    func layoutSettingsIgnored() async throws {
        try await PagedFixture.withOverrides(["Reader.pagedPageLayout": "single", "Reader.pagesToPreload": 1]) {
            let rig = PagedRig(size: PagedFixture.landscape)
            defer { rig.close() }
            try await rig.open(PagedFixture.chapter("single-setting"), startPage: 1)
            #expect(rig.reader.pairsPages)
            #expect(rig.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]])
            #expect(try rig.pager().viewControllers?.first is ReaderBookSpreadViewController)
        }
    }

    @Test("Opening covers the reader with the loading state, then shows the start page and reports it once")
    func opening() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        let chapter = PagedFixture.chapter("open")
        rig.reader.open(chapter, at: 3)
        #expect(rig.reader.chapter == chapter)
        let state = try #require(rig.stateView)
        #expect(state.frame == rig.reader.view.bounds)
        #expect(state.autoresizingMask == [.flexibleWidth, .flexibleHeight])
        #expect(state.titleLabel.text == "Loading Chapter")
        #expect(state.continueButton.isHidden)
        #expect((rig.reader.node.accessibilityElements?.first as AnyObject?) === state)
        #expect(rig.reader.node.accessibilityElements?.count == 1)
        #expect(rig.reader.openingStage == .waiting)

        try await rig.waitUntilOpen()
        #expect(rig.stateView == nil)
        #expect(rig.reader.node.accessibilityElements == nil)
        #expect(rig.reader.pageList.chapter == chapter)
        #expect(rig.requests == [chapter.key])
        #expect(rig.holding.lists.map(\.count) == [6], "The shell gets the chapter's pages once")
        let controllers = rig.reader.pageViewControllers
        #expect(controllers.count == 6)
        for index in 0..<6 {
            guard case .page = controllers[index].type else { Issue.record("page \(index + 1)"); continue }
            #expect(rig.reader.displayPages(in: controllers[index]) == [index + 1])
        }
        #expect(rig.reader.displayPageCount == 6)
        #expect(rig.reader.currentPage == 3)
        #expect(rig.reader.pageInFocus == 3)
        #expect(try rig.pager().viewControllers?.first === controllers[2])
        #expect(rig.holding.pages.last == 3)
        #expect(rig.holding.heights.allSatisfy { $0 == nil })
        #expect(rig.reader.honbakoReadyForOpening)
        #expect(rig.reader.openingStage == .ready)
        #expect(rig.reader.openingStage != .waiting)
        #expect(rig.holding.entered.isEmpty, "A chapter the shell opened is not echoed back")
    }

    @Test("A neighbouring chapter's edge page sits right beside this chapter's once it nears, with no page between")
    func neighbourGraph() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        let previous = PagedFixture.chapter("prev", number: 1)
        let next = PagedFixture.chapter("next", number: 3)
        rig.holding.previous = previous
        rig.holding.next = next
        let chapter = PagedFixture.chapter("middle", number: 2)
        try await rig.open(chapter, startPage: 1)
        try await rig.wait { rig.reader.graph.previousPreviewChapter == previous }
        #expect(rig.reader.graph.nextPreviews.isEmpty, "The next chapter waits until its end nears")
        let before = try #require(rig.reader.entry(atDisplayPage: 0))
        #expect(before.page.chapterKey == previous.key)
        #expect(before.page.index == 5, "One page at a time, the previous chapter shows its last page")
        #expect(rig.reader.displayPages(in: before.leaf) == [0])
        #expect(rig.reader.pageViewControllers.count == 6 + 1)
        #expect(rig.reader.pageViewControllers.allSatisfy { if case .page = $0.type { true } else { false } })
        rig.reader.move(toPage: 6, animated: false)
        try await rig.wait { rig.reader.graph.nextPreviewChapter == next }
        let after = try #require(rig.reader.entry(atDisplayPage: 7))
        #expect(after.page.chapterKey == next.key)
        #expect(after.page.index == 0)
        #expect(rig.reader.currentPage == 6)
        #expect(rig.holding.entered.isEmpty, "Preparing a neighbour stays in this chapter")
    }

    @Test("Two pages at a time, a neighbour's edge is paired as that chapter pairs it, and never with this chapter's pages")
    func neighbourSpreads() async throws {
        let rig = PagedRig(size: PagedFixture.landscape, count: 5)
        defer { rig.close() }
        let previous = PagedFixture.chapter("spread-prev", number: 1)
        let next = PagedFixture.chapter("spread-next", number: 3)
        rig.holding.previous = previous
        rig.holding.next = next
        try await rig.open(PagedFixture.chapter("spread-middle", number: 2), startPage: 1)
        try await rig.wait { rig.reader.graph.previousPreviewChapter == previous }
        rig.reader.move(toPage: 5, animated: false)
        try await rig.wait { rig.reader.graph.nextPreviewChapter == next }
        let plan = try #require(rig.reader.bookPlan)
        #expect(plan.groups.first == [.page(0), .blank(0)])
        #expect(plan.groups.dropFirst().first == [.page(1), .page(2)])
        #expect(plan.groups.dropLast().last == [.page(5), .blank(5)])
        #expect(plan.groups.last == [.page(6), .page(7)])
        #expect(plan.slot(behind: .blank(5), readingMode: .ltr) == .page(6))
        #expect(plan.slot(behind: .blank(0), readingMode: .ltr) == .page(1))
    }

    @Test("A page swiped on past its place has the next one beside it at once, and gives it back when the finger turns round", arguments: [ReadingMode.ltr, .rtl])
    func swipedOnPastItsPlace(mode: ReadingMode) async throws {
        let rig = PagedRig(size: PagedFixture.portrait, readingMode: mode)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("runs-on"), startPage: 2)
        try await rig.settle()
        let pager = try rig.pager()
        let pages = try #require(pager.view.subviews.compactMap { $0 as? UIScrollView }.first)
        let shown = try #require(pager.viewControllers?.first)
        let place = try #require(shown.view.superview)
        #expect(place.superview === pages)
        let next = try #require(rig.reader.entry(atDisplayPage: 3)?.leaf)
        func ask() -> UIViewController? {
            mode == .rtl ? rig.reader.pageViewController(pager, viewControllerBefore: shown)
                : rig.reader.pageViewController(pager, viewControllerAfter: shown)
        }
        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [], transitionCompleted: true)
        #expect(ask() === next)
        #expect(next.viewIfLoaded?.superview == nil)

        pages.contentOffset.x += mode == .rtl ? -30 : 30
        next.view.removeFromSuperview()
        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [], transitionCompleted: true)
        #expect(ask() === next)
        let slot = try #require(next.view.superview)
        #expect(slot.superview === pages && next.view.frame == slot.bounds)
        #expect(slot.frame.minX == place.frame.minX + (mode == .rtl ? -place.bounds.width : place.bounds.width))

        rig.reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [], transitionCompleted: false)
        #expect(next.view.superview == nil)
    }

    @Test("Turning past the last page turns onto the next chapter's first, which becomes that chapter in place")
    func crossingForward() async throws {
        let rig = PagedRig(size: PagedFixture.portrait, readingMode: .ltr)
        defer { rig.close() }
        let chapter = PagedFixture.chapter("cross-from", number: 1)
        let next = PagedFixture.chapter("cross-to", number: 2)
        rig.holding.next = next
        try await rig.open(chapter, startPage: 6)
        try await rig.wait { rig.reader.graph.nextPreviewChapter == next && rig.reader.entry(atDisplayPage: 7)?.leaf.pageView?.honbakoIsImageReady == true }
        let preview = try #require(rig.reader.entry(atDisplayPage: 7)?.leaf)
        let last = try #require(rig.reader.entry(atDisplayPage: 6)?.leaf)
        rig.holding.onEvent = { [holding = rig.holding] event in
            guard case .entered = event else { return }
            holding.next = nil
            holding.previous = chapter
        }
        let requests = rig.requests
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: false)
            try await rig.wait { rig.reader.chapter == next }
        }
        try await rig.settle()
        #expect(rig.holding.entered.map(\.key) == [next.key])
        #expect(rig.reader.pageList.chapter == next)
        #expect(rig.requests == requests, "The prepared page list opens it: nothing is fetched again")
        #expect(rig.stateView == nil, "No loading page is shown between chapters")
        #expect(rig.reader.currentPage == 1)
        #expect(rig.holding.pages.last == 1)
        #expect(rig.reader.entry(atDisplayPage: 1)?.leaf === preview, "The page turned onto is the same leaf, print and all")
        #expect(try rig.pager().viewControllers?.first === preview)
        #expect(rig.reader.graph.previousPreviewChapter == chapter)
        #expect(rig.reader.entry(atDisplayPage: 0)?.leaf === last, "The page just left is now the one before")
        #expect(rig.reader.chapterHUD.text == "Chapter 2")

        rig.holding.onEvent = { [holding = rig.holding] event in
            guard case .entered = event else { return }
            holding.previous = nil
            holding.next = next
        }
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: true)
            try await rig.wait { rig.reader.chapter == chapter }
        }
        try await rig.settle()
        #expect(rig.holding.entered.map(\.key) == [next.key, chapter.key])
        #expect(rig.reader.currentPage == 6)
        #expect(try rig.pager().viewControllers?.first === last)
        #expect(rig.requests == requests, "Both chapters stay prepared")
        #expect(rig.stateView == nil)
    }

    @Test("Turned onto, a neighbour's spread becomes that chapter's first spread with the same leaves")
    func crossingSpreads() async throws {
        let rig = PagedRig(size: PagedFixture.landscape, readingMode: .ltr)
        defer { rig.close() }
        let chapter = PagedFixture.chapter("cross-spread-from", number: 1)
        let next = PagedFixture.chapter("cross-spread-to", number: 2)
        rig.holding.next = next
        try await rig.open(chapter, startPage: 6)
        try await rig.wait {
            rig.reader.graph.nextPreviews.count == 2
                && rig.reader.graph.nextPreviews.allSatisfy { $0.leaf.pageView?.honbakoIsImageReady == true }
        }
        let turnedOnto = rig.reader.graph.nextPreviews.map(\.leaf)
        rig.holding.onEvent = { [holding = rig.holding] event in
            guard case .entered = event else { return }
            holding.next = nil
            holding.previous = chapter
        }
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: false)
            try await rig.wait { rig.reader.chapter == next }
        }
        try await rig.settle()
        let spread = try #require(try rig.pager().viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(Set(spread.leaves.map(ObjectIdentifier.init)) == Set(turnedOnto.map(ObjectIdentifier.init)))
        #expect(rig.holding.shown.last == 1...2)
        #expect(rig.stateView == nil)
    }

    @Test("The blank beside the next chapter's lone first page shows through before it is turned onto, and keeps it across")
    func seamBlankShowsThrough() async throws {
        try await PagedFixture.withOverrides(["Reader.pagedPageOffset": true, "Reader.animatePageTransitions": false]) {
            let rig = PagedRig(size: PagedFixture.landscape, readingMode: .ltr)
            defer { rig.close() }
            let chapter = PagedFixture.chapter("seam-blank-from", number: 1)
            let next = PagedFixture.chapter("seam-blank-to", number: 2)
            rig.holding.next = next
            try await rig.open(chapter, startPage: 6)
            try await rig.wait {
                !rig.reader.graph.nextPreviews.isEmpty
                    && rig.reader.graph.nextPreviews.allSatisfy { $0.leaf.pageView?.honbakoIsImageReady == true }
                    && rig.reader.graph.nextFarSide?.leaf.pageView?.honbakoIsImageReady == true
            }
            let farSide = try #require(rig.reader.graph.nextFarSide)
            #expect(farSide.canonicalPage == 2 && farSide.page.chapterKey == next.key,
                    "The next chapter's second page backs the blank beside its first")
            let preview = try #require(rig.reader.controller(forDisplayPage: rig.reader.displayPageCount + 1)
                as? ReaderBookSpreadViewController)
            let blank = try #require(preview.leaves.compactMap { $0 as? ReaderPageViewController }.first { $0.isBlankLeaf })
            #expect(blank.showThroughSource?()?.image === farSide.leaf.pageView?.imageView.image,
                    "The blank shows through before the reader turns onto it")
            #expect(!blank.honbakoShowThroughPending)

            rig.holding.onEvent = { [holding = rig.holding] event in
            guard case .entered = event else { return }
                holding.next = nil
                holding.previous = chapter
            }
            rig.reader.turn(left: false)
            try await rig.wait { rig.reader.chapter == next }
            try await rig.settle()
            #expect(rig.reader.graph.entries[1].leaf === farSide.leaf, "The page behind the blank is carried, print and all")
            let landed = try #require(try rig.pager().viewControllers?.first as? ReaderBookSpreadViewController)
            let landedBlank = try #require(landed.leaves.compactMap { $0 as? ReaderPageViewController }.first { $0.isBlankLeaf })
            #expect(landedBlank.showThroughSource?()?.image === farSide.leaf.pageView?.imageView.image,
                    "In the chapter, the same blank shows the same page through")
        }
    }

    @Test("At the end of the book a turn stays put and says so; a neighbour still loading says that instead")
    func edgeNotes() async throws {
        let rig = PagedRig(size: PagedFixture.portrait, readingMode: .ltr)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("edge", number: 1), startPage: 6)
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: false)
        }
        try await rig.settle()
        #expect(rig.reader.currentPage == 6)
        #expect(rig.reader.chapterHUD.text == "You’ve Reached the End")
        #expect(rig.holding.entered.isEmpty)
        rig.reader.move(toPage: 1, animated: false)
        try await rig.settle()
        let shown = rig.reader.chapterHUD.text
        rig.reader.turn(left: true)
        #expect(rig.reader.currentPage == 1)
        #expect(rig.reader.chapterHUD.text == shown)
    }

    @Test("A next chapter that cannot be fetched is opened outright on the next turn, which says so and offers a retry")
    func unavailableNeighbour() async throws {
        let rig = PagedRig(size: PagedFixture.portrait, readingMode: .ltr)
        defer { rig.close() }
        let next = PagedFixture.chapter("missing", number: 2)
        rig.holding.next = next
        rig.emptyChapters = [next.key]
        try await rig.open(PagedFixture.chapter("before-missing", number: 1), startPage: 6)
        try await rig.wait { rig.requests.contains(next.key) && rig.reader.preparation == nil }
        #expect(rig.reader.graph.nextPreviews.isEmpty)
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: false)
        }
        #expect(rig.reader.currentPage == 6, "The paper stays put")
        try await rig.wait { rig.reader.preparation == nil }
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: false)
        }
        #expect(rig.holding.entered.map(\.key) == [next.key])
        try await rig.wait { rig.stateView?.titleLabel.text == "Chapter Unavailable" }
        #expect(rig.switchCover == nil)
        #expect(rig.stateView?.continueButton.isHidden == false, "A chapter that cannot be fetched says so and offers a retry")
    }

    @Test("Choosing another chapter keeps the pages on screen until the new chapter's are ready, with no loading page")
    func coveredSwitch() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("switch-from"), startPage: 2)
        var release: CheckedContinuation<Void, Never>?
        let target = PagedFixture.chapter("switch-to", number: 9)
        let serve = rig.reader.pageList.givesPages
        rig.reader.pageList.givesPages = { chapter in
            if chapter.key == target.key { await withCheckedContinuation { release = $0 } }
            return await serve?(chapter) ?? []
        }
        rig.reader.open(target, at: 3)
        try await rig.settle()
        #expect(rig.stateView == nil, "No loading page covers the reader")
        #expect(rig.switchCover != nil, "The pages shown stay, as a print, while the new ones load")
        release?.resume()
        try await rig.waitUntilOpen()
        #expect(rig.switchCover == nil)
        #expect(rig.reader.currentPage == 3)
        #expect(rig.reader.chapterHUD.text == "Chapter 9")
    }

    @Test("A start page below 1 opens page 1, and Int.max opens the last page")
    func startPageClamping() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("low"), startPage: 0)
        #expect(rig.reader.currentPage == 1)
        #expect(rig.reader.pageInFocus == 1)
        try await rig.open(PagedFixture.chapter("high"), startPage: .max)
        #expect(rig.reader.currentPage == 6)
        #expect(rig.reader.pageInFocus == 6)
        #expect(rig.holding.pages.last == 6)
    }

    @Test("An empty chapter clears the page graph and offers to retry the same chapter")
    func emptyChapterRetry() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("before"), startPage: 2)
        #expect(rig.reader.displayPageCount == 6)
        let empty = PagedFixture.chapter("empty")
        rig.emptyChapters.insert(empty.key)
        rig.reader.open(empty, at: 4)
        try await rig.wait { rig.stateView?.titleLabel.text == "Chapter Unavailable" }
        let state = try #require(rig.stateView)
        #expect(state.detailLabel.text == "This chapter couldn’t be loaded. Try again.")
        #expect(!state.continueButton.isHidden)
        #expect(rig.holding.lists.last?.isEmpty == true, "The shell is told the chapter has no pages")
        #expect(rig.reader.pageList.pages.isEmpty)
        #expect(rig.reader.chapter == empty)
        #expect(rig.reader.displayPageCount == 0)
        #expect(rig.reader.pageViewControllers.isEmpty)
        #expect(rig.reader.honbakoScrubberPageCount == 0)
        #expect(rig.reader.honbakoScrubberSpreads.isEmpty)
        #expect(rig.reader.honbakoPageForScrubber(2) == nil)
        #expect(!rig.reader.honbakoReadyForOpening)
        rig.emptyChapters.remove(empty.key)
        state.continueButton.sendActions(for: .touchUpInside)
        try await rig.waitUntilOpen()
        #expect(rig.requests.filter { $0 == empty.key }.count == 2)
        #expect(rig.reader.pageList.chapter == empty)
        #expect(rig.reader.currentPage == 4)
        #expect(rig.stateView == nil)
    }

    @Test("Abandoning an opening drops a late page list: no setPages, the loading state stays")
    func abandonOpening() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        var pending: CheckedContinuation<[ChapterPage], Never>?
        rig.reader.pageList.givesPages = { _ in await withCheckedContinuation { pending = $0 } }
        let chapter = PagedFixture.chapter("abandon")
        rig.reader.open(chapter, at: 1)
        try await rig.wait { pending != nil }
        rig.reader.abandonOpening()
        pending?.resume(returning: PagedFixture.pages(for: chapter, count: 4))
        try await rig.settle()
        #expect(rig.holding.lists.isEmpty)
        #expect(rig.reader.pageList.chapter == nil)
        #expect(rig.reader.pageViewControllers.isEmpty)
        #expect(rig.stateView?.titleLabel.text == "Loading Chapter", "The shell decides what replaces the loading state")
    }

    @Test("Abandoning an opened chapter releases every decoded page image")
    func abandonReleasesImages() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("release"), startPage: 1)
        #expect(rig.reader.pageViewControllers[0].pageView?.imageView.image != nil)
        rig.reader.abandonOpening()
        for controller in rig.reader.pageViewControllers {
            #expect(controller.pageView?.imageView.image == nil)
            #expect(controller.page == nil)
        }
    }

    @Test("Moves stay within the chapter and report only its pages; the reader never reports completion, bars or slider offsets")
    func boundaryReports() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        rig.holding.previous = PagedFixture.chapter("bounds-before", number: 0)
        try await rig.open(PagedFixture.chapter("bounds"), startPage: 1)
        rig.reader.move(toPage: 0, animated: false)
        try await rig.settle()
        #expect(rig.reader.currentPage == 1, "Only a turn goes onto the previous chapter")
        #expect(rig.holding.pages.last == 1)
        rig.reader.move(toPage: 3, animated: false)
        try await rig.settle()
        #expect(rig.holding.pages.last == 3)
        rig.reader.move(toPage: 99, animated: false)
        try await rig.settle()
        #expect(rig.reader.currentPage == 6, "A move is clamped to the last page")
        #expect(rig.holding.pages.last == 6)
        #expect(rig.holding.pages.allSatisfy { (1...6).contains($0) })
        #expect(rig.reader.pageInFocus == 6)
        #expect(rig.holding.finishes == 0)
        #expect(rig.holding.drags == 0)
        let first = PagedRig(size: PagedFixture.portrait)
        defer { first.close() }
        try await first.open(PagedFixture.chapter("bounds-first"), startPage: 3)
        first.reader.move(toPage: 0, animated: false)
        try await first.settle()
        #expect(first.reader.currentPage == 1)
        #expect(first.holding.pages.last == 1)
        #expect(rig.holding.entered.isEmpty, "No next chapter: the end goes nowhere")
    }

    @Test("A landscape spread reports its page range unless a focused page inside it is kept")
    func spreadReports() async throws {
        let rig = PagedRig(size: PagedFixture.landscape)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("spread"), startPage: 1)
        #expect(rig.holding.pages.last == 1, "The opening focus is page 1 of spread 1...2")
        rig.reader.move(toPage: 3, animated: false)
        try await rig.settle()
        #expect(rig.holding.shown.last == 3...4)
        #expect(rig.reader.pageInFocus == 3)
        rig.reader.honbakoMove(toCanonicalPage: 6)
        try await rig.settle()
        #expect(rig.holding.pages.last == 6)
        #expect(rig.reader.pageInFocus == 6)
        #expect(rig.reader.visibleActualPageRange(in: try rig.pager().viewControllers ?? []) == 5...6)
        #expect(rig.reader.honbakoScrubberCurrentPage == 5, "The scrubber shows the spread's first display page")
        #expect(rig.reader.showsChapterEnd)
    }

    @Test("A place on the strip is gone to at once, and told")
    func slider() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("slider"), startPage: 1)
        #expect(rig.reader.strip.order?().count == 6)
        #expect(rig.reader.strip.isInView?(1) == true && rig.reader.strip.isInView?(4) == false)
        rig.reader.go(toPage: 4)
        try await rig.settle()
        #expect(rig.reader.currentPage == 4)
        #expect(rig.holding.pages.last == 4)
        #expect(rig.reader.strip.order?().current == 4)
        rig.reader.go(toPage: 6)
        try await rig.settle()
        #expect(rig.reader.currentPage == 6)
        #expect(rig.holding.pages.last == 6)
    }

    @Test("Scrubber queries use display pages: single pages in portrait, book groups in landscape")
    func scrubberQueries() async throws {
        let portrait = PagedRig(size: PagedFixture.portrait)
        defer { portrait.close() }
        let chapter = PagedFixture.chapter("scrub")
        try await portrait.open(chapter, startPage: 2)
        #expect(portrait.reader.honbakoScrubberPageCount == 6)
        #expect(portrait.reader.honbakoScrubberCurrentPage == 2)
        #expect(portrait.reader.honbakoScrubberSpreads == (1...6).map { [$0] })
        #expect(portrait.reader.honbakoPageForScrubber(4)?.index == 3)
        #expect(portrait.reader.honbakoPageForScrubber(4)?.chapterKey == chapter.key)
        #expect(portrait.reader.honbakoPageForScrubber(0) == nil)
        #expect(portrait.reader.honbakoPageForScrubber(7) == nil)
        #expect(portrait.reader.honbakoIsDisplayPageVisible(2))
        #expect(!portrait.reader.honbakoIsDisplayPageVisible(3))
        #expect(portrait.reader.displayPages(in: portrait.reader.pageViewControllers[1]) == [2])
        #expect(portrait.reader.actualPageIndex(from: 2) == 2)
        #expect(portrait.reader.actualPageIndex(from: 40) == 40, "Unknown display pages map to themselves")

        let landscape = PagedRig(size: PagedFixture.landscape)
        defer { landscape.close() }
        try await landscape.open(PagedFixture.chapter("scrub-wide"), startPage: 1)
        #expect(landscape.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]])
        #expect(landscape.reader.honbakoIsDisplayPageVisible(1) && landscape.reader.honbakoIsDisplayPageVisible(2))
        let plan = try #require(landscape.reader.bookPlan)
        #expect(plan.groups.count == 3, "A first and last chapter is its pages alone: no page before or after them")
        #expect(plan.groups.first == [.page(1), .page(2)])
        #expect(plan.groups.last == [.page(5), .page(6)])
        #expect(landscape.reader.controller(forDisplayPage: 0) == nil, "Nothing lies before a first chapter's first page")
        let first = try #require(landscape.reader.controller(forDisplayPage: 1))
        #expect(landscape.reader.getPageController(before: first) == nil, "Turning back from the first spread stops there")
        #expect(plan.slot(behind: .page(1), readingMode: .ltr) == nil, "The first leaf has nothing before it")
        #expect(plan.slot(behind: .page(2), readingMode: .ltr) == .page(3))
        #expect(plan.slot(behind: .page(6), readingMode: .ltr) == nil, "Nothing lies behind the book's last leaf")
        #expect(landscape.reader.controller(forDisplayPage: 7) == nil, "Nothing lies after the last chapter's last page")
        let last = try #require(landscape.reader.controller(forDisplayPage: 5))
        #expect(landscape.reader.getPageController(after: last) == nil)
        let odd = PagedRig(size: PagedFixture.landscape, count: 5)
        defer { odd.close() }
        try await odd.open(PagedFixture.chapter("scrub-odd"), startPage: 5)
        let spread = try #require(odd.reader.controller(forDisplayPage: 5) as? ReaderBookSpreadViewController)
        let blank = try #require(spread.leaves.compactMap { $0 as? ReaderPageViewController }.first { $0.isBlankLeaf })
        #expect(blank.pageView == nil && blank.zoomView == nil, "A blank leaf has nothing to load")

        let portraitFirst = try #require(portrait.reader.controller(forDisplayPage: 1))
        #expect(portrait.reader.getPageController(before: portraitFirst) == nil, "No lone blank page before the cover")
    }

    @Test("A chapter after another turns back onto that chapter's last page, not a page of its own")
    func previousBoundaryStaysForLaterChapters() async throws {
        let rig = PagedRig(size: PagedFixture.landscape)
        defer { rig.close() }
        let earlier = PagedFixture.chapter("earlier", number: 1)
        rig.holding.previous = earlier
        try await rig.open(PagedFixture.chapter("later", number: 2), startPage: 1)
        #expect(rig.reader.firstDisplayPage == 1, "A move never leaves the chapter")
        try await rig.wait { rig.reader.graph.previousPreviewChapter == earlier }
        let plan = try #require(rig.reader.bookPlan)
        #expect(plan.groups.first == [.page(-1), .page(0)], "Its last pair, as that chapter shows it")
        #expect(rig.reader.entry(atDisplayPage: 0)?.page.chapterKey == earlier.key)
    }

    @Test("Turned past, a wide print's halves are read right half first from right to left")
    func blankLeavesBehindWideHalves() {
        let plan = ReaderBookPlan(canonicalGroups: [[1], [2]], wideIndices: [2], readingMode: .ltr)
        #expect(plan.slot(behind: .blank(1), readingMode: .ltr) == .wideLeft(2))
        #expect(plan.slot(behind: .blank(1), readingMode: .rtl) == .wideRight(2))
    }

    @Test("Turning back from the first page opens the previous chapter at its last page, with nothing between")
    func previousChapterHandOff() async throws {
        let rig = PagedRig(size: PagedFixture.portrait, readingMode: .ltr)
        defer { rig.close() }
        let previous = PagedFixture.chapter("before", number: 1)
        rig.holding.previous = previous
        let chapter = PagedFixture.chapter("after", number: 2)
        try await rig.open(chapter, startPage: 1)
        try await rig.wait { rig.reader.entry(atDisplayPage: 0)?.leaf.pageView?.honbakoIsImageReady == true }
        rig.holding.onEvent = { [holding = rig.holding] event in
            guard case .entered = event else { return }
            holding.previous = nil
            holding.next = chapter
        }
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            rig.reader.turn(left: true)
            try await rig.wait { rig.reader.pageList.chapter == previous && rig.reader.currentPage == 6 }
        }
        try await rig.settle()
        #expect(rig.reader.chapter == previous)
        #expect(rig.holding.entered.map(\.key) == [previous.key])
        #expect(rig.stateView == nil, "No loading page between chapters")
        #expect(rig.reader.currentPage == 6)
        #expect(rig.reader.pageInFocus == 6)
        #expect(rig.holding.pages.allSatisfy { $0 >= 1 }, "Nothing but pages is reported")
    }

    @Test("A new install shows the first page alone; the test bundle turns that off for every other test")
    func firstPageAloneIsTheDefault() {
        let registered = UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)
        #expect(registered["Reader.pagedPageOffset"] as? Bool == true)
        #expect(UserDefaults.standard.bool(forKey: "Reader.pagedPageOffset") == false,
                "HonbakoTestEnvironment turns it off so spread tests pair from page one")
    }

    @Test("Page offset isolates the first page of a landscape book and is remembered per series")
    func pageOffset() async throws {
        let rig = PagedRig(size: PagedFixture.landscape)
        let key = "Reader.pagedPageOffset.\(rig.reader.pageList.manga.identifier)"
        defer {
            rig.close()
            UserDefaults.standard.removeObject(forKey: key)
        }
        try await rig.open(PagedFixture.chapter("offset"), startPage: 1)
        #expect(rig.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]])
        rig.reader.shiftPairs()
        try await rig.settle()
        #expect(rig.reader.honbakoScrubberSpreads == [[1], [2, 3], [4, 5], [6]])
        #expect(UserDefaults.standard.object(forKey: key) as? Bool == true)
        rig.reader.shiftPairs()
        try await rig.settle()
        #expect(rig.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]])
        #expect(UserDefaults.standard.object(forKey: key) as? Bool == false)


        let portrait = PagedRig(size: PagedFixture.portrait)
        defer { portrait.close() }
        try await portrait.open(PagedFixture.chapter("offset-portrait"), startPage: 2)
        let reports = portrait.holding.pages
        portrait.reader.shiftPairs()
        try await portrait.settle()
        #expect(portrait.reader.currentPage == 2, "Single pages have no offset to toggle")
        #expect(portrait.holding.pages == reports)
    }

    @Test("Disappearing cancels preparation but keeps a finished preloaded chapter")
    func disappearingKeepsPreload() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        let next = PagedFixture.chapter("prepared")
        try await rig.open(PagedFixture.chapter("current"), startPage: 1)
        _ = await rig.reader.pageList.prepare(next)
        #expect(rig.reader.pageList.pagesAtHand(of: next) != nil)
        rig.reader.viewWillDisappear(false)
        #expect(rig.reader.pageList.pagesAtHand(of: next) != nil)
        #expect(rig.reader.pageList.pagesAtHand(of: next)?.count == 6)
    }

    @Test("After a chapter list refresh, the prepared next chapter still opens without asking again")
    func refreshedNextUsesPreparation() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        let next = PagedFixture.chapter("prepared-next", number: 2)
        rig.holding.next = next
        try await rig.open(PagedFixture.chapter("current", number: 1), startPage: 1)
        _ = await rig.reader.pageList.prepare(next)
        #expect(rig.requests.filter { $0 == next.key }.count == 1)
        var refreshed = next
        refreshed.title = "Refreshed title"
        rig.holding.next = refreshed
        rig.reader.move(toPage: 6, animated: false)
        try await rig.wait { rig.reader.entry(atDisplayPage: 7)?.leaf.pageView?.honbakoIsImageReady == true }
        #expect(rig.reader.pageList.pagesAtHand(of: next) != nil)
        try await PagedFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            if rig.reader.readingMode == .rtl { rig.reader.turn(left: true) } else { rig.reader.turn(left: false) }
        }
        try await rig.wait { rig.reader.pageList.chapter?.id == next.id }
        #expect(rig.reader.pageList.chapter == refreshed)
        #expect(rig.requests.filter { $0 == next.key }.count == 1, "The refreshed copy takes the prepared pages")
    }

    @Test("A content change of a page in view is forwarded to the shell; one of a page out of sight changes nothing there")
    func contentChanges() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("content"), startPage: 1)
        #expect(rig.holding.changes > 0)
        let before = rig.holding.changes
        rig.reader.pageViewControllers[0].pageView?.onReferenceContentChanged?()
        #expect(rig.holding.changes == before + 1)
        let ahead = try #require(rig.reader.pageViewControllers[4].pageView, "The pages ahead are loaded")
        ahead.onReferenceContentChanged?()
        #expect(rig.holding.changes == before + 1)
    }

    @Test("The Japanese guide shows only on visible eligible pages while enabled and active")
    func japaneseGuide() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        try await rig.open(PagedFixture.chapter("guide", language: "ja"), startPage: 2)
        let visible = rig.reader.pageViewControllers[1]
        let hidden = rig.reader.pageViewControllers[2]
        #expect(rig.reader.pageList.pages.allSatisfy { $0.isJapanese })
        #expect(rig.overlayFlag("pageVisible", on: visible) == false, "Not active yet")
        var selections = 0
        rig.reader.configureJapaneseLearning(enabled: true) { _, _, _ in selections += 1 }
        rig.reader.setJapaneseLearningActive(true)
        #expect(rig.overlayFlag("enabled", on: visible) == true)
        #expect(rig.overlayFlag("pageVisible", on: visible) == true)
        #expect(rig.overlayFlag("pageVisible", on: hidden) == false)
        rig.reader.setJapaneseLearningActive(false)
        #expect(rig.overlayFlag("pageVisible", on: visible) == false)
        rig.reader.setJapaneseLearningActive(true)
        rig.reader.configureJapaneseLearning(enabled: false, onSelect: nil)
        #expect(rig.overlayFlag("enabled", on: visible) == false)
        #expect(rig.overlayFlag("pageVisible", on: visible) == false)
        rig.reader.configureJapaneseLearning(enabled: true, onSelect: nil)
        rig.reader.viewWillDisappear(false)
        #expect(rig.overlayFlag("pageVisible", on: visible) == false, "Disappearing deactivates the guide")
        #expect(selections == 0)

        let english = PagedRig(size: PagedFixture.portrait)
        defer { english.close() }
        try await english.open(PagedFixture.chapter("guide-en", language: "en"), startPage: 1)
        english.reader.configureJapaneseLearning(enabled: true, onSelect: nil)
        english.reader.setJapaneseLearningActive(true)
        #expect(english.overlayFlag("enabled", on: english.reader.pageViewControllers[0]) == false,
                "An ineligible page never enables its overlay")
    }

    @Test("Coaching sees only the visible, loaded image page of the current chapter")
    func coaching() async throws {
        let rig = PagedRig(size: PagedFixture.portrait)
        defer { rig.close() }
        rig.holding.previous = PagedFixture.chapter("coach-before", number: 0)
        let chapter = PagedFixture.chapter("coach")
        try await rig.open(chapter, startPage: 4)
        let page = try #require(rig.reader.coachedPage)
        #expect(page.chapterKey == chapter.key)
        #expect(page.index == 3)
        rig.window.isHidden = true
        rig.window.rootViewController = nil
        try await rig.settle()
        #expect(rig.reader.coachedPage == nil, "Nothing is visible without a window")
    }

    @Test("The split-page cache costs each chapter by its halves' bitmap bytes and keeps no split past the byte limit")
    func splitStoreCost() throws {
        func image(_ width: Int, _ height: Int) -> UIImage {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in }
        }
        let halves = ReaderPagedSplitStore.Halves(left: image(40, 60), right: image(40, 60), source: "page")
        let bitmap = try #require(halves.left.cgImage)
        #expect(ReaderPagedSplitStore.cost(of: halves) == 2 * bitmap.bytesPerRow * bitmap.height)
        #expect(ReaderPagedSplitStore.costLimit == 64 * 1024 * 1024)

        let key = "split-cost-\(UUID().uuidString)"
        defer { ReaderPagedSplitStore.clear(key: key) }
        let limit = ReaderPagedSplitStore.cost(of: halves) * 2
        ReaderPagedSplitStore.store(halves, canonicalPage: 1, key: key, limit: limit)
        ReaderPagedSplitStore.store(halves, canonicalPage: 1, key: key, limit: limit)
        ReaderPagedSplitStore.store(halves, canonicalPage: 2, key: key, limit: limit)
        #expect(Set(ReaderPagedSplitStore.halves(for: key).keys) == [1, 2], "replacing a page's split doesn't count it twice")
        ReaderPagedSplitStore.store(halves, canonicalPage: 3, key: key, limit: limit)
        #expect(ReaderPagedSplitStore.halves(for: key)[3] == nil, "a split past the limit isn't kept")
        #expect(ReaderPagedSplitStore.halves(for: key).count == 2)

        let oversized = "split-oversized-\(UUID().uuidString)"
        defer { ReaderPagedSplitStore.clear(key: oversized) }
        ReaderPagedSplitStore.store(halves, canonicalPage: 1, key: oversized, limit: limit / 4)
        #expect(ReaderPagedSplitStore.halves(for: oversized).isEmpty, "a single split larger than the limit isn't cached")
    }
}

@MainActor
final class PagedRig {
    let store = ReaderTemporaryPageStore()
    let holding = PageScreenTestHost()
    let reader: ReaderPagedViewController
    let window: UIWindow
    let count: Int
    var requests: [String] = []
    var emptyChapters: Set<String> = []
    var widePages: Set<Int> = []

    init(size: CGSize, count: Int = 6, readingMode: ReadingMode = .rtl, reduceMotion: Bool = false) {
        self.count = count
        #if HONBAKO_ADS
        HonbakoChapterAds.shared.debugHold(card: UIView(), pacing: .init())
        #endif
        reader = ReaderPagedViewController(source: nil, manga: PagedFixture.manga(), temporaryPageStore: store,
                                           reduceMotionEnabled: { reduceMotion })
        reader.host = holding
        reader.readingMode = readingMode
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = reader
        window.isHidden = false
        reader.pageList.givesPages = { [weak self] chapter in
            guard let self else { return [] }
            requests.append(chapter.key)
            if emptyChapters.contains(chapter.key) { return [] }
            return (0..<self.count).map { index in
                ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: chapter.key, index: index,
                          image: self.widePages.contains(index + 1) ? PagedFixture.wideImage : PagedFixture.pageImage)
            }
        }
        layout()
    }

    var stateView: HonbakoChapterBoundaryView? {
        reader.view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first
    }

    var switchCover: UIView? {
        reader.view.subviews.first { $0.accessibilityIdentifier == "Honbako.Reader.ChapterSwitchCover" }
    }

    func pager() throws -> UIPageViewController {
        try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
    }

    func open(_ chapter: HonbakoKit.Chapter, startPage: Int) async throws {
        reader.open(chapter, at: startPage)
        try await waitUntilOpen()
    }

    func waitUntilOpen() async throws {
        let chapter = reader.chapter
        try await wait {
            stateView == nil && switchCover == nil && reader.pageList.chapter == chapter && !reader.pageViewControllers.isEmpty
                && reader.honbakoReadyForOpening
        }
        try await settle()
    }

    func layout() {
        window.setNeedsLayout()
        reader.view.setNeedsLayout()
        window.layoutIfNeeded()
        reader.view.layoutIfNeeded()
    }

    func settle() async throws {
        for _ in 0..<4 {
            layout()
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    func wait(timeout: Duration = .seconds(20), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            layout()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition())
    }

    func overlayFlag(_ name: String, on controller: ReaderPageViewController) -> Bool? {
        let overlay = controller.pageView?.imageView.subviews.compactMap { $0 as? HonbakoInlineJapaneseOverlayView }.first
        return overlay.flatMap { Mirror(reflecting: $0).children.first { $0.label == name }?.value as? Bool }
    }

    func close() {
        reader.stopMoving()
        reader.abandonOpening()
        window.isHidden = true
        window.rootViewController = nil
        let store = store
        Task { await store.removeAll() }
    }
}

enum PagedFixture {
    static let sourceKey = "honbako-paged-contract"
    static let portrait = CGSize(width: 450, height: 800)
    static let landscape = CGSize(width: 1000, height: 700)

    static func manga() -> HonbakoKit.Manga {
        HonbakoKit.Manga(sourceKey: sourceKey, key: "book-\(UUID().uuidString)", title: "Paged contract")
    }

    static func chapter(_ key: String, number: Float? = nil, language: String? = nil) -> HonbakoKit.Chapter {
        HonbakoKit.Chapter(key: "\(key)-\(UUID().uuidString)", chapterNumber: number, language: language)
    }

    static func pages(for chapter: HonbakoKit.Chapter, count: Int, image: UIImage = pageImage) -> [ChapterPage] {
        (0..<count).map { ChapterPage(sourceId: sourceKey, chapterId: chapter.key, index: $0, image: image) }
    }

    static let pageImage = image(size: CGSize(width: 400, height: 600))
    static let wideImage = image(size: CGSize(width: 1200, height: 600))

    static func image(size: CGSize, color: UIColor = .white) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: size.width * 0.1, y: size.height * 0.1, width: size.width * 0.8, height: size.height * 0.8))
        }
    }

    static func withOverrides(_ values: [String: Any], _ body: () async throws -> Void) async rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(saved.merging(values) { _, new in new }, forName: UserDefaults.argumentDomain)
        try await body()
    }

    @MainActor
    static func poll(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
