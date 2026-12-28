@testable import Honbako
import AsyncDisplayKit
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoWebtoonReaderContractTests {
    @Test("The reader scrolls one native collection view: no zoom, no bounce, no scroll-to-top, no insets")
    func scrollSurface() throws {
        let reader = StripViewController(source: nil, manga: WebtoonFixture.manga(),
                                                 temporaryPageStore: ReaderTemporaryPageStore())
        #expect(reader.readingMode == .webtoon)
        #expect(reader.host == nil)
        #expect(reader.chapter == nil)
        let scroll = reader.scrollView
        #expect(scroll === reader.collectionNode.view)
        #expect(!scroll.delaysContentTouches)
        #expect(scroll.alwaysBounceVertical)
        #expect(!scroll.bounces)
        #expect(!scroll.scrollsToTop)
        #expect(!scroll.showsVerticalScrollIndicator)
        #expect(!scroll.showsHorizontalScrollIndicator)
        #expect(scroll.contentInsetAdjustmentBehavior == .never)
        #expect(scroll.contentInset == .zero)
        #expect(scroll.isScrollEnabled)
        #expect(scroll.panGestureRecognizer.isEnabled)
        #expect(scroll.minimumZoomScale == 1)
        #expect(scroll.maximumZoomScale == 1)
        #expect(scroll.accessibilityIdentifier == "Honbako.Reader.VerticalScroll")
        #expect(scroll.pinchGestureRecognizer?.isEnabled != true)
        #expect(WebtoonFixture.doubleTapRecognizers(in: reader.view).isEmpty, "Double tap never zooms the scroll reader")
        let preload = reader.collectionNode.tuningParameters(for: .full, rangeType: .preload)
        #expect(preload.leadingBufferScreenfuls == 3)
        #expect(preload.trailingBufferScreenfuls == 1)
        if #available(iOS 27.0, *) {
            #expect(scroll.topEdgeEffect.isHidden)
            #expect(scroll.bottomEdgeEffect.isHidden)
            #expect(scroll.leftEdgeEffect.isHidden)
            #expect(scroll.rightEdgeEffect.isHidden)
        }
        let layout = try #require(reader.collectionNode.collectionViewLayout as? StripLayout)
        #expect(layout.gap == 0)
        reader.readingMode = .continuous
        #expect(layout.gap == 15, "Every mode but webtoon separates pages by 15 pt")
        reader.readingMode = .vertical
        #expect(layout.gap == 15)
        reader.readingMode = .webtoon
        #expect(layout.gap == 0)
    }

    @Test("Before a chapter is shown every page query is empty")
    func emptyReader() {
        let reader = StripViewController(source: nil, manga: WebtoonFixture.manga(),
                                                 temporaryPageStore: ReaderTemporaryPageStore())
        #expect(reader.pageInFocus == 1)
        #expect(!reader.honbakoIsCanonicalPageVisible(1))
        #expect(!reader.honbakoReadyForOpening)
        #expect(reader.openingStage != .ready)
        #expect(reader.openingStage == .waiting)
        #expect(!reader.showsChapterEnd)
        #expect(!reader.honbakoOpeningImageFailed)
        #expect(reader.coachedPage == nil)
    }

    @Test("Opening shows the chapter state view, then one section of [start boundary, pages, end boundary] at the start page")
    func opening() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        let chapter = WebtoonFixture.chapter("open", number: 3)
        rig.reader.open(chapter, at: 3)
        let state = try #require(rig.stateView)
        #expect(state.frame == rig.reader.view.bounds)
        #expect(state.autoresizingMask == [.flexibleWidth, .flexibleHeight])
        #expect(state.titleLabel.text == "Loading Chapter")
        #expect(state.continueButton.isHidden)
        #expect((rig.reader.node.accessibilityElements?.first as AnyObject?) === state)
        #expect(rig.reader.node.accessibilityElements?.count == 1)
        #expect(rig.reader.chapter == chapter)
        #expect(rig.reader.openingStage == .waiting, "Nothing is presentable behind the state view")

        try await rig.waitUntilOpen()
        #expect(rig.stateView == nil)
        let restoredElements = rig.reader.node.accessibilityElements ?? []
        #expect(!restoredElements.contains { ($0 as AnyObject) === state })
        #expect(restoredElements.contains { ($0 as AnyObject) === rig.reader.scrollView })
        #expect(rig.reader.pageList.chapter == chapter)
        #expect(rig.holding.lists.map(\.count) == [4], "The shell gets the chapter's pages once")
        #expect(rig.reader.collectionNode.numberOfSections == 1)
        #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 6)
        let start = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 0, section: 0)) as? StripJointCell)
        #expect(start.crossing.side == .previous)
        #expect(start.crossing.from == chapter)
        #expect(start.crossing.to == nil)
        let end = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 5, section: 0)) as? StripJointCell)
        #expect(end.crossing.side == .next)
        #expect(end.crossing.from == chapter)
        for row in 1...4 {
            let node = try #require(rig.pageNode(row))
            #expect(node.page.index == row - 1)
            #expect(node.page.chapterKey == chapter.key)
        }
        #expect(rig.pageNode(3)?.strip === rig.reader, "Displayed page nodes call back into the reader")
        #expect(rig.reader.pageInFocus == 3)
        #expect(rig.holding.pages.last == 3)
        #expect(rig.holding.heights.allSatisfy { $0 == nil }, "Scroll positions are never reported")
        let frame = try #require(rig.frame(3))
        #expect(abs(rig.reader.scrollView.contentOffset.y - frame.minY) <= 0.5, "The start page sits at the top of the viewport")
        #expect(rig.reader.honbakoIsCanonicalPageVisible(3))
        try await rig.wait { rig.reader.openingStage == .ready }
    }

    @Test("A start page below 1 opens page 1 and one past the end opens the last page")
    func startPageClamping() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("low"), at: 0)
        try await rig.waitUntilOpen()
        #expect(rig.reader.pageInFocus == 1)
        let first = try #require(rig.frame(1))
        #expect(abs(rig.reader.scrollView.contentOffset.y - first.minY) <= 0.5)

        rig.reader.open(WebtoonFixture.chapter("high"), at: 99)
        try await rig.waitUntilOpen()
        #expect(rig.reader.pageInFocus == 4)
        try await rig.wait { rig.reader.openingStage == .ready }
        let last = try #require(rig.frame(4))
        let offset = rig.reader.scrollView.contentOffset.y
        #expect(abs(offset - last.minY) <= 0.5, "The last page stays at the top after its height resolves")
        #expect(rig.reader.honbakoIsCanonicalPageVisible(4))
    }

    @Test("An empty chapter keeps the state view with Try Again, which reopens the same chapter and start page")
    func emptyChapterRetry() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        let chapter = WebtoonFixture.chapter("empty")
        rig.emptyChapters = [chapter.key]
        rig.reader.open(chapter, at: 2)
        try await rig.wait { rig.stateView?.titleLabel.text == "Chapter Unavailable" }
        let state = try #require(rig.stateView)
        #expect(state.detailLabel.text == "This chapter couldn’t be loaded. Try again.")
        #expect(!state.continueButton.isHidden)
        #expect(state.continueButton.configuration?.title == "Try Again")
        #expect(rig.holding.lists.map(\.count) == [0], "The shell still gets the (empty) page list")
        #expect(rig.reader.collectionNode.numberOfSections == 0)
        #expect(rig.reader.openingStage == .waiting)

        rig.emptyChapters = []
        state.continueButton.sendActions(for: .touchUpInside)
        #expect(rig.stateView === state, "Retry reuses the same state view")
        #expect(state.titleLabel.text == "Loading Chapter")
        try await rig.waitUntilOpen()
        #expect(rig.reader.pageInFocus == 2)
        #expect(rig.requests == [chapter.key, chapter.key])
    }

    @Test("Abandoning an opening cancels the page request; a late answer shows nothing")
    func abandonOpening() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        var pending: CheckedContinuation<[ChapterPage], Never>?
        rig.reader.pageList.givesPages = { _ in await withCheckedContinuation { pending = $0 } }
        let chapter = WebtoonFixture.chapter("abandon")
        rig.reader.open(chapter, at: 1)
        try await rig.wait { pending != nil }
        rig.reader.abandonOpening()
        pending?.resume(returning: WebtoonFixture.pages(for: chapter, count: 4))
        try await WebtoonFixture.settle()
        #expect(rig.holding.lists.isEmpty)
        #expect(rig.reader.collectionNode.numberOfSections == 0)
        #expect(rig.stateView?.titleLabel.text == "Loading Chapter", "The state view stays; the shell decides what to do")
        #expect(rig.reader.pageList.chapter == nil)
    }

    @Test("Moving to a canonical page puts its top at the viewport top, reports it, and ignores pages out of range")
    func canonicalMoves() async throws {
        let rig = try WebtoonRig(count: 6)
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("moves"), at: 1)
        try await rig.waitUntilOpen()
        rig.reader.go(toPage: 4)
        try await rig.wait { rig.pageNode(4)?.image != nil }
        let frame = try #require(rig.frame(4))
        #expect(abs(rig.reader.scrollView.contentOffset.y - frame.minY) <= 0.5)
        #expect(rig.reader.pageInFocus == 4)
        #expect(rig.holding.pages.last == 4)
        #expect(rig.reader.honbakoIsCanonicalPageVisible(4))
        #expect(!rig.reader.honbakoIsCanonicalPageVisible(1))
        #expect(!rig.reader.honbakoIsCanonicalPageVisible(0))
        #expect(!rig.reader.honbakoIsCanonicalPageVisible(7))

        let offset = rig.reader.scrollView.contentOffset
        rig.reader.go(toPage: 0)
        rig.reader.go(toPage: 7)
        #expect(rig.reader.scrollView.contentOffset == offset, "Pages outside 1...count are ignored")

        rig.reader.go(toPage: 6)
        let content = rig.reader.collectionNode.collectionViewLayout.collectionViewContentSize.height
        let last = try #require(rig.frame(6))
        let expected = min(last.minY, content - rig.reader.scrollView.bounds.height)
        #expect(abs(rig.reader.scrollView.contentOffset.y - expected) <= 0.5, "The offset is clamped to the content end")
        #expect(rig.reader.pageInFocus == 6)
    }

    @Test("Animated navigation: no page-turn callback when already there, and a stop makes the animation report false")
    func animatedNavigation() async throws {
        let rig = try WebtoonRig(count: 6)
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("animate"), at: 2)
        try await rig.waitUntilOpen()
        var began = 0
        rig.holding.onTurn = { began += 1 }
        #expect(await rig.reader.honbakoAnimate(toCanonicalPage: 2))
        #expect(began == 0, "Already at the destination: no page turn")
        #expect(await rig.reader.honbakoAnimate(toCanonicalPage: 9) == false, "Out of range")
        #expect(began == 0)

        let task = Task { await rig.reader.honbakoAnimate(toCanonicalPage: 6) }
        try await rig.wait { began == 1 }
        rig.reader.stopMoving()
        #expect(await task.value == false)
        let stoppedAt = rig.reader.scrollView.contentOffset.y
        try await WebtoonFixture.settle()
        #expect(rig.reader.scrollView.contentOffset.y == stoppedAt, "Stopping freezes the offset where it is")

        let drag = Task { await rig.reader.honbakoAnimate(toCanonicalPage: 1) }
        try await rig.wait { began == 2 }
        rig.reader.scrollViewWillBeginDragging(rig.reader.scrollView)
        #expect(await drag.value == false, "A drag takes over from an animated navigation")
        #expect(began == 3, "The drag itself counts as a page turn")
    }

    @Test("Scrolling reports the middle row, only on change; the hairline seams between chapters are never reported")
    func pageReports() async throws {
        let rig = try WebtoonRig(image: WebtoonFixture.squareImage)
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("reports"), at: 2)
        try await rig.waitUntilOpen()
        rig.reader.go(toPage: 1)
        let before = rig.holding.pages
        rig.reader.scrollView.setContentOffset(.zero, animated: false)
        rig.reader.scrollViewDidScroll(rig.reader.scrollView)
        #expect(rig.reader.pageInFocus == 1)
        #expect(rig.holding.pages.last == 1, "The top is the first page itself, with no boundary page above it")
        let count = rig.holding.pages.count
        rig.reader.scrollViewDidScroll(rig.reader.scrollView)
        #expect(rig.holding.pages.count == count, "Unchanged pages are not reported again")
        #expect(before.last == 1)

        try await rig.wait { (1...4).allSatisfy { rig.pageNode($0)?.ratio != nil } }
        rig.layout()
        let bottom = rig.reader.collectionNode.collectionViewLayout.collectionViewContentSize.height
            - rig.reader.scrollView.bounds.height
        rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        rig.reader.scrollViewDidScroll(rig.reader.scrollView)
        #expect(rig.holding.pages.last == 4, "The bottom is the last page itself")
        #expect(rig.reader.pageInFocus == 4)
    }

    @Test("A new chapter resets the last reported page, so the shell hears the opening page even when its number repeats")
    func reportsResetAcrossChapters() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("first"), at: 2)
        try await rig.waitUntilOpen()
        #expect(rig.holding.pages.last == 2)
        let reports = rig.holding.pages.count
        rig.reader.open(WebtoonFixture.chapter("second"), at: 2)
        try await rig.waitUntilOpen()
        #expect(rig.reader.pageInFocus == 2)
        #expect(rig.holding.pages.count == reports + 1)
        #expect(rig.holding.pages.last == 2)
        #expect(rig.holding.entered.isEmpty, "setChapter from the shell is not echoed back")
    }

    @Test("The slider scrolls within the chapter's pages, reports through showPageNumber, and setCurrentPage only when it stops")
    func slider() async throws {
        let rig = try WebtoonRig(image: WebtoonFixture.squareImage)
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("slider"), at: 1)
        try await rig.waitUntilOpen()
        try await rig.wait { (1...4).allSatisfy { rig.pageNode($0)?.ratio != nil } }
        rig.reader.collectionNode.collectionViewLayout.invalidateLayout()
        rig.reader.collectionNode.view.layoutIfNeeded()
        let layout = try #require(rig.reader.collectionNode.collectionViewLayout as? StripLayout)
        let startHeight = (layout.plan.piece(at: IndexPath(item: 0, section: 0))?.height ?? 0)
        let secondHeight = (layout.plan.piece(at: IndexPath(item: 1, section: 0))?.height ?? 0)

        rig.reader.go(toPage: 2)
        #expect(abs(rig.reader.scrollView.contentOffset.y - startHeight - secondHeight) <= 1)
        #expect(rig.holding.pages.last == 2)
        rig.reader.go(toPage: 1)
        #expect(abs(rig.reader.scrollView.contentOffset.y - startHeight) <= 1)
        #expect(rig.holding.pages.last == 1)
        rig.reader.go(toPage: 4)
        #expect(rig.holding.pages.last == 4)
    }

    @Test("Tap navigation moves two thirds of the viewport, clamped at the top and at the content end")
    func tapNavigation() async throws {
        try await WebtoonFixture.withOverrides(["Reader.animatePageTransitions": false]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            rig.reader.open(WebtoonFixture.chapter("taps"), at: 1)
            try await rig.waitUntilOpen()
            let height = rig.reader.scrollView.bounds.height
            let start = rig.reader.scrollView.contentOffset.y
            rig.reader.turn(left: false)
            #expect(abs(rig.reader.scrollView.contentOffset.y - (start + height * 2 / 3)) <= 0.5)
            rig.reader.turn(left: true)
            #expect(abs(rig.reader.scrollView.contentOffset.y - start) <= 0.5)
            rig.reader.turn(left: true)
            rig.reader.turn(left: true)
            #expect(rig.reader.scrollView.contentOffset.y == 0)
            for _ in 0..<20 { rig.reader.turn(left: false) }
            let end = rig.reader.scrollView.contentSize.height - height
            #expect(abs(rig.reader.scrollView.contentOffset.y - end) <= 0.5)
        }
    }

    @Test("Taps and keys quicker than the scroll add up: each goes on from where the last one was going")
    func quickTapNavigation() async throws {
        try await WebtoonFixture.withOverrides(["Reader.animatePageTransitions": true]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            rig.reader.open(WebtoonFixture.chapter("quick-taps"), at: 1)
            try await rig.waitUntilOpen()
            let height = rig.reader.scrollView.bounds.height
            let start = rig.reader.scrollView.contentOffset.y
            for _ in 0..<3 {
                rig.reader.turn(left: false)
                try await Task.sleep(for: .milliseconds(60))
            }
            let goal = min(start + height * 2, rig.reader.scrollView.contentSize.height - height)
            try await rig.wait { abs(rig.reader.scrollView.contentOffset.y - goal) <= 0.5 }
            rig.reader.turn(left: true)
            try await Task.sleep(for: .milliseconds(60))
            rig.reader.stopMoving()
            let stoppedAt = rig.reader.scrollView.contentOffset.y
            #expect(stoppedAt < goal && stoppedAt > goal - height * 2 / 3)
            try await WebtoonFixture.settle()
            #expect(rig.reader.scrollView.contentOffset.y == stoppedAt)
        }
    }

    @Test("A drag takes hold of the pages and turns them; each end of one is told")
    func dragging() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("drag"), at: 1)
        try await rig.waitUntilOpen()
        let turns = rig.holding.turns
        rig.reader.scrollViewWillBeginDragging(rig.reader.scrollView)
        #expect(rig.holding.touches == 1 && rig.holding.turns == turns + 1)
        rig.reader.scrollViewDidEndDragging(rig.reader.scrollView, willDecelerate: true)
        #expect(rig.holding.drags == 1)
        rig.reader.scrollViewDidEndDragging(rig.reader.scrollView, willDecelerate: false)
        #expect(rig.holding.drags == 2)
    }

    @Test("The reader forwards page content changes, including every page reveal, to the shell")
    func contentChanges() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("content"), at: 1)
        try await rig.waitUntilOpen()
        try await rig.wait { rig.holding.changes > 0 }
        let count = rig.holding.changes
        rig.reader.go(toPage: 4)
        try await rig.wait { rig.pageNode(4)?.honbakoIsImageReady == true }
        try await rig.wait { rig.holding.changes > count }
    }

    @Test("Within the last three pages the next chapter's pages are requested once, without changing chapter")
    func nextChapterPreparation() async throws {
        let rig = try WebtoonRig(count: 8)
        defer { rig.close() }
        let current = WebtoonFixture.chapter("prep-current")
        let next = WebtoonFixture.chapter("prep-next")
        rig.reader.open(current, at: 1)
        try await rig.waitUntilOpen()
        rig.holding.next = next
        rig.reader.go(toPage: 4)
        try await WebtoonFixture.settle()
        #expect(rig.requests == [current.key], "Page 4 of 8 is too early")
        rig.reader.go(toPage: 5)
        try await rig.wait { rig.reader.pageList.pagesAtHand(of: next) != nil }
        #expect(rig.requests == [current.key, next.key])
        rig.reader.go(toPage: 6)
        rig.reader.go(toPage: 7)
        try await WebtoonFixture.settle()
        #expect(rig.requests == [current.key, next.key], "One preparation per next chapter")
        #expect(rig.reader.chapter == current)
        #expect(rig.reader.pageList.chapter == current)
        #expect(rig.holding.entered.isEmpty)
        #expect(rig.reader.collectionNode.numberOfSections == 1, "Preparation does not append a section")

        rig.reader.viewWillDisappear(false)
        #expect(rig.reader.pageList.pagesAtHand(of: next) != nil, "A finished preparation survives disappearing")
        rig.holding.next = nil
        rig.reader.open(next, at: 1)
        try await rig.waitUntilOpen()
        #expect(rig.requests == [current.key, next.key], "Opening the prepared chapter reuses its pages")
    }

    @Test("A failed next-chapter preparation is retried only after five quiet seconds")
    func nextChapterRetry() async throws {
        let rig = try WebtoonRig(count: 8)
        defer { rig.close() }
        let current = WebtoonFixture.chapter("retry-current")
        let next = WebtoonFixture.chapter("retry-next")
        rig.emptyChapters = [next.key]
        rig.reader.open(current, at: 6)
        try await rig.waitUntilOpen()
        rig.holding.next = next
        rig.reader.go(toPage: 7)
        try await rig.wait { rig.requests.count == 2 }
        for page in [6, 7, 8, 7] { rig.reader.go(toPage: page) }
        try await WebtoonFixture.settle()
        #expect(rig.requests == [current.key, next.key], "Scrolling must not hammer an unavailable source")
        rig.emptyChapters = []
        try await Task.sleep(for: .seconds(HonbakoNextChapterPreloadPolicy.retryDelay + 0.05))
        rig.reader.go(toPage: 8)
        try await rig.wait { rig.reader.pageList.pagesAtHand(of: next) != nil }
        #expect(rig.requests == [current.key, next.key, next.key])
        #expect(rig.reader.pageList.chapter == current)
    }

    @Test("A scroll within one page looks for the next chapter once, not on every frame")
    func nextChapterIsNotSoughtEveryFrame() async throws {
        let rig = try WebtoonRig(count: 8)
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("sought"), at: 7)
        try await rig.waitUntilOpen()
        try await WebtoonFixture.settle()
        let sought = rig.holding.nextSought
        for _ in 0..<60 { rig.reader.scrollViewDidScroll(rig.reader.scrollView) }
        #expect(rig.holding.nextSought - sought <= 1)
        let late = WebtoonFixture.chapter("sought-next")
        rig.holding.next = late
        rig.reader.go(toPage: 8)
        try await rig.wait { rig.reader.pageList.pagesAtHand(of: late) != nil }
    }

    @Test("A page as tall as its cell lays nothing out again; one that changes height does")
    func resizeOnlyWhenHeightChanges() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("resize"), at: 1)
        try await rig.waitUntilOpen()
        let node = try #require(rig.pageNode(1))
        try await rig.wait { node.honbakoIsImageReady && rig.pageNode(2)?.image != nil }
        try await WebtoonFixture.settle()
        rig.layout()
        let layout = rig.reader.collectionNode.collectionViewLayout, path = IndexPath(item: 1, section: 0)
        let attributes = try #require(layout.layoutAttributesForItem(at: path))
        rig.reader.mayHaveResized(node)
        rig.layout()
        #expect(layout.layoutAttributesForItem(at: path) === attributes)
        node.ratio = 3
        rig.reader.mayHaveResized(node)
        rig.layout()
        #expect(layout.layoutAttributesForItem(at: path) !== attributes)
        #expect(rig.frame(1)?.height == 1350)
        #expect(rig.reader.collectionNode.indexPath(for: node) == path)
    }

    @Test("Near the end, infinite scroll appends the next chapter; scrolling into it switches the chapter")
    func infiniteAppend() async throws {
        try await WebtoonFixture.withOverrides(["Reader.verticalInfiniteScroll": true, "Reader.pagesToPreload": 2]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            let current = WebtoonFixture.chapter("append-current", number: 1)
            let next = WebtoonFixture.chapter("append-next", number: 2)
            rig.reader.open(current, at: 1)
            try await rig.waitUntilOpen()
            rig.holding.next = next
            rig.reader.go(toPage: 4)
            try await rig.waitEndingScrolls { rig.reader.collectionNode.numberOfSections == 2 }
            #expect(rig.reader.collectionNode.numberOfItems(inSection: 1) == 5, "Next pages plus an end boundary")
            let appendedFirst = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 0, section: 1)) as? StripPageCell)
            #expect(appendedFirst.page.chapterKey == next.key)
            #expect(rig.reader.chapter == current, "Appending alone does not switch chapters")
            #expect(rig.holding.entered.isEmpty)
            let endPath = IndexPath(item: 4, section: 1)
            let end = try #require(rig.reader.collectionNode.nodeForItem(at: endPath) as? StripJointCell)
            #expect(end.crossing.to == nil, "Not current yet: nothing is known beyond the loaded sections")
            let later = WebtoonFixture.chapter("append-later", number: 3)
            rig.holding.next = later

            let target = try #require(rig.reader.collectionNode.collectionViewLayout
                .layoutAttributesForItem(at: IndexPath(item: 1, section: 1))?.frame)
            rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: target.minY), animated: false)
            rig.reader.scrollViewDidScroll(rig.reader.scrollView)
            #expect(rig.reader.chapter == next)
            #expect(rig.holding.entered.map(\.key) == [next.key])
            #expect(rig.holding.lists.last?.count == 4)
            #expect(rig.reader.pageList.chapter == next)
            #expect(rig.holding.pages.last == 2, "A section without a start boundary counts rows from 1")
            let rebuilt = try #require(rig.reader.collectionNode.nodeForItem(at: endPath) as? StripJointCell)
            #expect(rebuilt.crossing.to?.id == later.id, "Once current, its end boundary leads to the shell's next chapter")
            #expect(abs(rig.reader.scrollView.contentOffset.y - target.minY) <= 0.5)
        }
    }

    @Test("At the top, infinite scroll prepends the previous chapter without moving what is on screen")
    func infinitePrepend() async throws {
        try await WebtoonFixture.withOverrides(["Reader.verticalInfiniteScroll": true]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            let current = WebtoonFixture.chapter("prepend-current", number: 2)
            let previous = WebtoonFixture.chapter("prepend-previous", number: 1)
            rig.reader.open(current, at: 1)
            try await rig.waitUntilOpen()
            rig.holding.previous = previous
            rig.reader.go(toPage: 1)
            rig.reader.scrollView.setContentOffset(.zero, animated: false)
            let boundary = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 0, section: 0)))
            try await rig.waitEndingScrolls { rig.reader.collectionNode.numberOfSections == 2 }
            #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 5, "A start boundary plus the previous pages")
            let moved = try #require(rig.reader.collectionNode.indexPath(for: boundary))
            #expect(moved == IndexPath(item: 0, section: 1))
            let frame = try #require(rig.reader.collectionNode.collectionViewLayout.layoutAttributesForItem(at: moved)?.frame)
            #expect(abs(frame.minY - rig.reader.scrollView.contentOffset.y) <= 0.5, "The old top stays at the viewport top")
            #expect(rig.reader.chapter == current)
        }
    }

    @Test("A layout pass before the previous chapter lands doesn't let it move what is on screen")
    func prependAfterAnotherLayoutPass() async throws {
        try await WebtoonFixture.withOverrides(["Reader.verticalInfiniteScroll": true]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            let current = WebtoonFixture.chapter("prepend-late-current", number: 2)
            rig.reader.open(current, at: 1)
            try await rig.waitUntilOpen()
            rig.holding.previous = WebtoonFixture.chapter("prepend-late-previous", number: 1)
            rig.reader.go(toPage: 1)
            rig.reader.scrollView.setContentOffset(.zero, animated: false)
            let boundary = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 0, section: 0)))
            let layout = try #require(rig.reader.collectionNode.collectionViewLayout as? StripLayout)
            try await rig.waitEndingScrolls {
                if layout.isKeepingPlace, rig.reader.collectionNode.view.numberOfSections == 1 { layout.prepare() }
                return rig.reader.collectionNode.numberOfSections == 2
            }
            rig.reader.collectionNode.view.layoutIfNeeded()
            let moved = try #require(rig.reader.collectionNode.indexPath(for: boundary))
            let frame = try #require(layout.layoutAttributesForItem(at: moved)?.frame)
            #expect(abs(frame.minY - rig.reader.scrollView.contentOffset.y) <= 0.5)
        }
    }

    @Test("Switching into a prepended chapter rebuilds its start boundary for the shell's new neighbour, and nothing else")
    func outermostBoundariesFollowSwitch() async throws {
        try await WebtoonFixture.withOverrides(["Reader.verticalInfiniteScroll": true]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            let current = WebtoonFixture.chapter("outer-current", number: 2)
            let previous = WebtoonFixture.chapter("outer-previous", number: 1)
            let earlier = WebtoonFixture.chapter("outer-earlier", number: 0)
            let later = WebtoonFixture.chapter("outer-later", number: 3)
            rig.reader.open(current, at: 1)
            try await rig.waitUntilOpen()
            rig.holding.previous = previous
            rig.reader.go(toPage: 1)
            rig.reader.scrollView.setContentOffset(.zero, animated: false)
            try await rig.waitEndingScrolls { rig.reader.collectionNode.numberOfSections == 2 }
            let top = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 0, section: 0)) as? StripJointCell)
            #expect(top.crossing.from?.id == previous.id)
            #expect(top.crossing.to == nil, "Not current yet: nothing is known beyond the loaded sections")
            let endPath = IndexPath(item: rig.reader.collectionNode.numberOfItems(inSection: 1) - 1, section: 1)
            let end = try #require(rig.reader.collectionNode.nodeForItem(at: endPath) as? StripJointCell)
            let page = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 1, section: 0)))

            rig.holding.previous = earlier
            rig.holding.next = later
            let target = try #require(rig.frame(2, section: 0))
            rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: target.minY), animated: false)
            rig.reader.scrollViewDidScroll(rig.reader.scrollView)
            #expect(rig.reader.chapter == previous)
            let rebuilt = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 0, section: 0)) as? StripJointCell)
            #expect(rebuilt !== top)
            #expect(rebuilt.crossing.to?.id == earlier.id, "The start boundary leads to the shell's previous chapter")
            #expect(rig.reader.collectionNode.nodeForItem(at: endPath) === end,
                    "The chapter left behind is not current: its end boundary is kept as it was")
            #expect(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 1, section: 0)) === page, "Page cells are kept")
            #expect(abs(rig.reader.scrollView.contentOffset.y - target.minY) <= 0.5, "The view stays put")
        }
    }

    @Test("Reaching the end reports completion only with infinite scroll; without it nothing is appended")
    func completionNeedsInfiniteScroll() async throws {
        for infinite in [true, false] {
            try await WebtoonFixture.withOverrides(["Reader.verticalInfiniteScroll": infinite]) {
                let rig = try WebtoonRig()
                defer { rig.close() }
                rig.reader.open(WebtoonFixture.chapter("complete"), at: 4)
                try await rig.waitUntilOpen()
                rig.holding.next = WebtoonFixture.chapter("complete-next")
                let bottom = rig.reader.collectionNode.collectionViewLayout.collectionViewContentSize.height
                    - rig.reader.scrollView.bounds.height
                rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                rig.reader.scrollViewDidEndDecelerating(rig.reader.scrollView)
                #expect(rig.holding.finishes == (infinite ? 1 : 0))
                if infinite {
                    try await rig.waitEndingScrolls { rig.reader.collectionNode.numberOfSections == 2 }
                } else {
                    try await WebtoonFixture.settle()
                    #expect(rig.reader.collectionNode.numberOfSections == 1)
                }
            }
        }
    }

    @Test("The boundary continue action opens its destination at page 1, only while its origin chapter is current")
    func boundaryContinue() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        let current = WebtoonFixture.chapter("continue-current", number: 5)
        let next = WebtoonFixture.chapter("continue-next", number: 6)
        rig.holding.next = next
        rig.reader.open(current, at: 4)
        try await rig.waitUntilOpen()
        let end = try #require(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 5, section: 0)) as? StripJointCell)
        #expect(end.crossing.to == next)
        let bottom = rig.reader.collectionNode.collectionViewLayout.collectionViewContentSize.height
            - rig.reader.scrollView.bounds.height
        rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
        try await rig.wait { end.goOn != nil }
        let boundary = try #require(WebtoonFixture.descendants(end.view).compactMap { $0 as? HonbakoChapterBoundaryView }.first)
        #expect(boundary.titleLabel.text == "Chapter 5 End")
        #expect(boundary.continueButton.isHidden, "The boundary hides its continue button")
        let stale = try #require(end.goOn)
        stale()
        #expect(rig.holding.entered.map(\.key) == [next.key])
        #expect(rig.reader.chapter == next)
        try await rig.waitUntilOpen()
        #expect(rig.reader.pageList.chapter == next)
        #expect(rig.reader.pageInFocus == 1)
        stale()
        #expect(rig.holding.entered.map(\.key) == [next.key], "A boundary of another chapter does nothing")
    }

    @Test("Pages the source has added go in after those both lists have, and nothing on screen moves")
    func takesUpLongerList() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        let files = try WebtoonFixture.imageFiles(7)
        defer { files.forEach { $0.erase() } }
        for number in 1...4 { rig.filePages[number] = files[number - 1] }
        let chapter = WebtoonFixture.chapter("longer")
        rig.reader.open(chapter, at: 4)
        try await rig.waitUntilOpen()
        try await rig.wait { rig.reader.showsChapterEnd }
        let page = try #require(rig.pageNode(4))
        let offset = rig.reader.scrollView.contentOffset
        let change = WebtoonFixture.change(in: chapter, shown: Array(files.prefix(4)), listed: files)
        #expect(rig.reader.honbakoTakeUp(change) == true)
        #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 9, "Both boundaries and seven pages")
        #expect(rig.pageNode(4) === page, "The page on screen isn't made again")
        #expect(rig.reader.scrollView.contentOffset == offset)
        #expect(rig.stateView == nil)
        #expect(rig.requests == [chapter.key], "The source isn't asked again")
        #expect(rig.holding.lists.map(\.count) == [4, 7])
        #expect(rig.reader.pageList.pages.map(\.index) == Array(0..<7))
        #expect(!rig.reader.showsChapterEnd, "The fourth page isn't the last any more")
        #expect(rig.reader.honbakoTakeUp(change) == nil, "It is done")
        rig.reader.go(toPage: 7)
        try await rig.wait { rig.reader.showsChapterEnd }
        #expect(rig.reader.collectionNode.nodeForItem(at: IndexPath(item: 8, section: 0)) is StripJointCell)
    }

    @Test("Pages the source has dropped go, unless one is on screen")
    func takesUpShorterList() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        let files = try WebtoonFixture.imageFiles(4)
        defer { files.forEach { $0.erase() } }
        for number in 1...4 { rig.filePages[number] = files[number - 1] }
        let chapter = WebtoonFixture.chapter("shorter")
        rig.reader.open(chapter, at: 4)
        try await rig.waitUntilOpen()
        let change = WebtoonFixture.change(in: chapter, shown: files, listed: Array(files.prefix(2)))
        #expect(rig.reader.honbakoTakeUp(change) == nil)
        #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 6)
        rig.reader.go(toPage: 1)
        rig.layout()
        #expect(rig.reader.honbakoTakeUp(change) == true)
        #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 4)
        #expect(rig.holding.lists.last?.count == 2)
        rig.reader.go(toPage: 2)
        try await rig.wait { rig.reader.showsChapterEnd }
    }

    @Test("Read on into the next chapter, the pages added to the last one go in above without moving the view")
    func takesUpBehind() async throws {
        try await WebtoonFixture.withOverrides(["Reader.verticalInfiniteScroll": true, "Reader.pagesToPreload": 2]) {
            let rig = try WebtoonRig()
            defer { rig.close() }
            let files = try WebtoonFixture.imageFiles(7)
            defer { files.forEach { $0.erase() } }
            for number in 1...4 { rig.filePages[number] = files[number - 1] }
            let current = WebtoonFixture.chapter("behind-current", number: 1)
            rig.reader.open(current, at: 1)
            try await rig.waitUntilOpen()
            rig.holding.next = WebtoonFixture.chapter("behind-next", number: 2)
            rig.reader.go(toPage: 4)
            try await rig.waitEndingScrolls { rig.reader.collectionNode.numberOfSections == 2 }
            let change = WebtoonFixture.change(in: current, shown: Array(files.prefix(4)), listed: files)
            let seam = try #require(rig.frame(0, section: 1))
            rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: seam.minY - 200), animated: false)
            #expect(rig.reader.honbakoTakeUp(change) == false)
            #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 6)

            let target = try #require(rig.frame(1, section: 1))
            rig.reader.scrollView.setContentOffset(CGPoint(x: 0, y: target.minY), animated: false)
            rig.reader.scrollViewDidScroll(rig.reader.scrollView)
            let lists = rig.holding.lists.count
            #expect(rig.reader.honbakoTakeUp(change) == true)
            #expect(rig.reader.collectionNode.numberOfItems(inSection: 0) == 9)
            let moved = try #require(rig.frame(1, section: 1))
            #expect(moved.minY > target.minY)
            #expect(abs(rig.reader.scrollView.contentOffset.y - moved.minY) <= 0.5)
            #expect(rig.holding.lists.count == lists, "The shell shows the next chapter")
        }
    }

    @Test("Japanese guide: eligible pages get an enabled overlay, visible only while active and in a window")
    func japaneseGuide() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("japanese", language: "ja"), at: 1)
        try await rig.waitUntilOpen()
        var selections = 0
        rig.reader.configureJapaneseLearning(enabled: true) { _, _, _ in selections += 1 }
        let node = try #require(rig.pageNode(1))
        let overlay = try #require(rig.japaneseOverlay(on: node))
        #expect(overlay.mirrored("enabled", as: Bool.self) == true)
        #expect(overlay.mirrored("image", as: UIImage.self) === node.image)
        #expect(overlay.mirrored("pageVisible", as: Bool.self) == false, "Not active yet")
        rig.reader.setJapaneseLearningActive(true)
        #expect(overlay.mirrored("pageVisible", as: Bool.self) == true)

        let select = try #require(overlay.mirrored("onSelect", as: HonbakoJapaneseSelectionHandler.self))
        let region = HonbakoJapaneseRegion(id: 1, text: "日本", reading: nil, romaji: nil, confidence: 1,
                                           readingIsEstimated: false, direction: .horizontal, boundingBox: .zero)
        select(region, nil, .zero)
        #expect(selections == 1)
        rig.reader.setJapaneseLearningActive(false)
        #expect(overlay.mirrored("pageVisible", as: Bool.self) == false)
        select(region, nil, .zero)
        #expect(selections == 1, "Selections are dropped while inactive")

        rig.reader.setJapaneseLearningActive(true)
        rig.reader.viewWillDisappear(false)
        #expect(overlay.mirrored("pageVisible", as: Bool.self) == false, "Disappearing deactivates the guide")
        rig.reader.setJapaneseLearningActive(true)
        rig.reader.configureJapaneseLearning(enabled: false, onSelect: nil)
        #expect(overlay.mirrored("enabled", as: Bool.self) == false)
        #expect(overlay.mirrored("pageVisible", as: Bool.self) == false)
    }

    @Test("A strip has no overlay until the guide is turned on, whatever language it says it is in")
    func japaneseOnDemand() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("english", language: "en"), at: 1)
        try await rig.waitUntilOpen()
        let node = try #require(rig.pageNode(1))
        #expect(rig.japaneseOverlay(on: node) == nil)
        rig.reader.configureJapaneseLearning(enabled: true, onSelect: nil)
        rig.reader.setJapaneseLearningActive(true)
        let overlay = try #require(rig.japaneseOverlay(on: node))
        #expect(overlay.mirrored("enabled", as: Bool.self) == true)
        #expect(overlay.mirrored("pageVisible", as: Bool.self) == true)
    }

    @Test("Coaching sees only the current canonical page once its image is ready; completion needs the last page ready")
    func coachingAndCompletion() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        let chapter = WebtoonFixture.chapter("coaching")
        rig.reader.open(chapter, at: 2)
        #expect(rig.reader.coachedPage == nil, "Nothing while the state view is up")
        try await rig.waitUntilOpen()
        try await rig.wait { rig.pageNode(2)?.honbakoIsImageReady == true }
        let coached = try #require(rig.reader.coachedPage)
        #expect(coached.index == 1)
        #expect(coached.chapterKey == chapter.key)
        #expect(!rig.reader.showsChapterEnd)
        rig.reader.go(toPage: 4)
        try await rig.wait { rig.reader.showsChapterEnd }
        try await rig.wait { rig.reader.coachedPage?.index == 3 }
    }

    @Test("Opening readiness: a failed selected page can present, any ready page on screen counts as ready, a text page never can present")
    func openingReadiness() async throws {
        let rig = try WebtoonRig(image: WebtoonFixture.squareImage)
        defer { rig.close() }
        rig.missingPages = [2]
        let failing = WebtoonFixture.chapter("failing")
        rig.reader.open(failing, at: 2)
        try await rig.waitUntilOpen { rig.reader.honbakoOpeningImageFailed }
        #expect(rig.reader.openingStage == .ready, "The selected page's retry surface is presentable")
        try await rig.wait { rig.pageNode(3)?.honbakoIsImageReady == true }
        #expect(rig.reader.honbakoIsCanonicalPageVisible(3))
        #expect(rig.reader.honbakoReadyForOpening, "Any ready page of the chapter on screen counts as ready")

        rig.missingPages = []
        rig.textPages = [3]
        rig.reader.open(WebtoonFixture.chapter("text"), at: 3)
        try await rig.waitUntilOpen { rig.pageNode(3)?.text != nil }
        try await WebtoonFixture.settle()
        #expect(rig.reader.openingStage != .ready, "A text page is never image-ready")
        #expect(rig.reader.openingStage != .waiting)
    }

}

@MainActor
final class WebtoonRig {
    let store = ReaderTemporaryPageStore()
    let reader: StripViewController
    let holding = PageScreenTestHost()
    let window: UIWindow
    private let host = UIViewController()
    var requests: [String] = []
    var emptyChapters: Set<String> = []
    var missingPages: Set<Int> = []
    var textPages: Set<Int> = []
    var filePages: [Int: URL] = [:]

    init(count: Int = 4, size: CGSize = CGSize(width: 450, height: 800),
         image: UIImage = WebtoonFixture.tallImage) throws {
        reader = StripViewController(source: nil, manga: WebtoonFixture.manga(), temporaryPageStore: store)
        reader.host = holding
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = host
        window.isHidden = false
        host.add(child: reader)
        reader.view.frame = CGRect(origin: .zero, size: size)
        reader.view.autoresizingMask = []
        reader.pageList.givesPages = { [weak self] chapter in
            guard let self else { return [] }
            requests.append(chapter.key)
            if emptyChapters.contains(chapter.key) { return [] }
            return (0..<count).map { index in
                let number = index + 1
                if self.missingPages.contains(number) {
                    return ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: chapter.key, index: index)
                }
                if self.textPages.contains(number) {
                    return ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: chapter.key, index: index,
                                     text: "Page \(number)")
                }
                if let url = self.filePages[number] {
                    return ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: chapter.key, index: index,
                                     imageURL: url.absoluteString)
                }
                return ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: chapter.key, index: index,
                                 image: image)
            }
        }
    }

    var stateView: HonbakoChapterBoundaryView? {
        reader.view.subviews.compactMap { $0 as? HonbakoChapterBoundaryView }.first
    }

    func pageNode(_ row: Int, section: Int = 0) -> StripPageCell? {
        reader.collectionNode.nodeForItem(at: IndexPath(item: row, section: section)) as? StripPageCell
    }

    func frame(_ row: Int, section: Int = 0) -> CGRect? {
        reader.collectionNode.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: row, section: section))?.frame
    }

    func japaneseOverlay(on node: StripPageCell) -> HonbakoInlineJapaneseOverlayView? {
        node.picture.surface?.subviews.compactMap { $0 as? HonbakoInlineJapaneseOverlayView }.first
    }

    func coachingOverlay(on node: StripPageCell) -> HonbakoPageCoachingOverlayView? {
        node.picture.surface?.subviews.compactMap { $0 as? HonbakoPageCoachingOverlayView }.first
    }

    func layout() {
        window.layoutIfNeeded()
        reader.view.setNeedsLayout()
        reader.view.layoutIfNeeded()
    }

    func waitUntilOpen(_ extra: () -> Bool = { true }) async throws {
        let chapter = reader.chapter
        try await wait {
            stateView == nil && reader.pageList.chapter == chapter && reader.collectionNode.numberOfSections > 0
                && (reader.honbakoReadyForOpening || reader.honbakoOpeningImageFailed || reader.openingStage != .waiting) && extra()
        }
        layout()
    }

    func wait(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition(), ContinuousClock.now < deadline {
            layout()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(condition())
    }

    func waitEndingScrolls(timeout: Duration = .seconds(5), _ condition: () -> Bool) async throws {
        try await wait(timeout: timeout) {
            reader.scrollViewDidEndScrollingAnimation(reader.scrollView)
            return condition()
        }
    }

    func close() {
        reader.abandonOpening()
        window.isHidden = true
        window.rootViewController = nil
        let store = store
        Task { await store.removeAll() }
    }
}

enum WebtoonFixture {
    static let sourceKey = "honbako-webtoon-contract"

    static func manga() -> HonbakoKit.Manga {
        HonbakoKit.Manga(sourceKey: sourceKey, key: "book-\(UUID().uuidString)", title: "Webtoon contract")
    }

    static func chapter(_ key: String, number: Float? = nil, language: String? = nil) -> HonbakoKit.Chapter {
        HonbakoKit.Chapter(key: "\(key)-\(UUID().uuidString)", chapterNumber: number, language: language)
    }

    static func pages(for chapter: HonbakoKit.Chapter, count: Int) -> [ChapterPage] {
        (0..<count).map { ChapterPage(sourceId: sourceKey, chapterId: chapter.key, index: $0, image: tallImage) }
    }

    static func imageFiles(_ count: Int) throws -> [URL] {
        let data = try #require(tallImage.pngData())
        return try (0..<count).map { _ in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("webtoon-\(UUID().uuidString).png")
            try data.write(to: file)
            return file
        }
    }

    static func change(in chapter: HonbakoKit.Chapter, shown: [URL], listed: [URL]) -> HonbakoPageListChange {
        func pages(_ files: [URL]) -> [HonbakoKit.Page] { files.map { .init(.at($0)) } }
        return .init(key: .init(sourceInstance: ObjectIdentifier(WebtoonRig.self), sourceKey: sourceKey, mangaKey: "book",
                                chapterKey: chapter.key, language: ""), shown: pages(shown), listed: pages(listed))
    }

    static let tallImage = image(size: CGSize(width: 400, height: 1000))
    static let squareImage = image(size: CGSize(width: 400, height: 400))

    static func image(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: size.width * 0.1, y: size.height * 0.1, width: size.width * 0.8, height: size.height * 0.8))
        }
    }

    static func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    static func doubleTapRecognizers(in view: UIView) -> [UITapGestureRecognizer] {
        ([view] + descendants(view)).flatMap { $0.gestureRecognizers ?? [] }
            .compactMap { $0 as? UITapGestureRecognizer }
            .filter { $0.numberOfTapsRequired >= 2 }
    }

    static func withOverrides(_ values: [String: Any], _ body: () async throws -> Void) async rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(saved.merging(values) { _, new in new }, forName: UserDefaults.argumentDomain)
        try await body()
    }

    static func settle() async throws {
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(60))
            await Task.yield()
        }
    }
}

extension NSObject {
    func webtoonMirrored<T>(_ name: String, as type: T.Type) -> T? {
        Mirror(reflecting: self).children.first { $0.label == name }?.value as? T
    }
}

private extension HonbakoInlineJapaneseOverlayView {
    func mirrored<T>(_ name: String, as type: T.Type) -> T? { webtoonMirrored(name, as: type) }
}
