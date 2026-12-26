@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoAnimatedNavigationTests {
    @Test("One and thirteen turns share one eased total timeline without stopping at a binding")
    func constantJourneyTimeline() {
        let duration = HonbakoPageCurlJourneyTimeline.duration
        for turns in [1, 13] {
            #expect(HonbakoPageCurlJourneyTimeline.distance(at: 0, turns: turns) == 0)
            #expect(abs(HonbakoPageCurlJourneyTimeline.distance(at: duration * 0.25, turns: turns)
                        - CGFloat(turns) * 0.15625) < 0.00001)
            #expect(abs(HonbakoPageCurlJourneyTimeline.distance(at: duration * 0.75, turns: turns)
                        - CGFloat(turns) * 0.84375) < 0.00001)
            #expect(HonbakoPageCurlJourneyTimeline.distance(at: duration, turns: turns) == CGFloat(turns))
        }
        let delta = 0.0001
        let middle = HonbakoPageCurlJourneyTimeline.distance(at: duration / 2, turns: 12)
        let before = HonbakoPageCurlJourneyTimeline.distance(at: duration / 2 - delta, turns: 12)
        let after = HonbakoPageCurlJourneyTimeline.distance(at: duration / 2 + delta, turns: 12)
        #expect(middle == 6)
        #expect((middle - before) / delta > 20)
        #expect(abs((middle - before) - (after - middle)) < 0.00001)
    }

    @Test("Portrait scrub selections use one native slide regardless of distance")
    func oneAndThirteenTurns() async throws {
        let context = try await makeReader(pageCount: 14)
        defer { context.close() }
        var began: CFTimeInterval = 0
        var durations: [CFTimeInterval] = []
        var beginCount = 0
        context.holding.onTurn = {
            began = CACurrentMediaTime()
            beginCount += 1
        }
        for destination in [2, 14] {
            context.reader.honbakoMove(toCanonicalPage: 1)
            context.holding.shown.removeAll()
            #expect(await context.reader.honbakoAnimate(toCanonicalPage: destination))
            durations.append(CACurrentMediaTime() - began)
            #expect(context.holding.shown.map(\.lowerBound) == [destination])
            #expect(context.reader.pageInFocus == destination)
        }
        #expect(beginCount == 2)
        #expect(durations.allSatisfy { $0 > 0.05 && $0 < 1.5 })
        #expect(abs(durations[0] - durations[1]) < 0.25)
    }

    @Test("Canceling a portrait slide keeps the last committed page")
    func cancelAfterProgress() async throws {
        let context = try await makeReader(pageCount: 14)
        defer { context.close() }
        context.holding.shown.removeAll()
        let journey = Task { await context.reader.honbakoAnimate(toCanonicalPage: 14) }
        try await waitForTurn(context)
        let last = context.reader.pageInFocus
        context.reader.stopMoving()
        journey.cancel()
        #expect(!(await journey.value))
        #expect(!context.customCurlIsTurning)
        #expect(context.reader.pageInFocus == last)
        #expect(context.reader.visibleActualPageRange(in: context.pager.viewControllers ?? []) == last...last)
        #expect(context.holding.shown.isEmpty)
        #expect(context.reader.honbakoReadyForOpening)
    }

    @Test("Quick commands in portrait turn a page each: a page still sliding in is set down, never put back")
    func quickPortraitCommandsLoseNoPage() async throws {
        let context = try await makeReader(pageCount: 14)
        defer { context.close() }
        let reader = context.reader
        let pager = try #require(reader.pager)
        #expect(reader.pageInFocus == 1)
        for press in 1...4 {
            #expect(reader.honbakoLandSettlingTurn() == (press > 1))
            reader.stopMoving()
            if reader.readingMode == .rtl { reader.turn(left: true) } else { reader.turn(left: false) }
            #expect(reader.pageInFocus == press)
            try await Task.sleep(for: .milliseconds(60))
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while reader.turning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(reader.pageInFocus == 5)
        #expect(!reader.honbakoLandSettlingTurn(), "Nothing is left to land once the page rests")
        #expect(reader.pager === pager, "The pages slid on: a pager made anew cuts to the page instead")
        #expect(reader.isStill)
    }

    @Test("A finger that takes hold while a page slides in turns on from that page")
    func fingerDuringSlide() async throws {
        let context = try await makeReader(pageCount: 6)
        defer { context.close() }
        let reader = context.reader
        reader.turn(left: true)
        #expect(reader.turning && reader.pageInFocus == 1)
        try await Task.sleep(for: .milliseconds(80))
        let pager = try #require(reader.pager)
        let shown = try #require(pager.viewControllers?.first)
        let next = try #require(reader.pageViewController(pager, viewControllerBefore: shown))
        reader.pageViewController(pager, willTransitionTo: [next])
        #expect(reader.pageInFocus == 2, "The page that was coming in is the page now")
        #expect(reader.turning, "The finger's own turn is under way")
        reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [shown], transitionCompleted: false)
        #expect(!reader.turning && reader.pageInFocus == 2)
        try await Task.sleep(for: .milliseconds(450))
        #expect(reader.isStill && reader.pageInFocus == 2)
    }

    @Test("A finger's slide whose end is never told is over once the pages lie still, and keys turn again")
    func forgottenFingerSlide() async throws {
        let context = try await makeReader(pageCount: 4)
        defer { context.close() }
        let reader = context.reader, pager = try #require(reader.pager)
        let shown = try #require(pager.viewControllers?.first)
        reader.pageViewController(pager, willTransitionTo: [try #require(reader.pageViewController(pager, viewControllerBefore: shown))])
        #expect(reader.turning)
        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        while reader.turning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!reader.turning && reader.pageInFocus == 1)
        reader.turn(left: true)
        while reader.pageInFocus == 1, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        #expect(reader.pageInFocus == 2)
    }

    @Test("A leaf held under a slow finger stays there, however long it is held")
    func leafHeldForLong() async throws {
        let context = try await makeReader(viewport: CGSize(width: 1000, height: 700), pageCount: 8)
        defer { context.close() }
        let reader = context.reader, pager = try #require(reader.pager as? HonbakoPageCurlViewController)
        let shown = try #require(pager.viewControllers?.first), page = reader.pageInFocus
        let next = try #require(reader.pageViewController(pager, viewControllerBefore: shown))
        reader.pageViewController(pager, willTransitionTo: [next])
        let generation = reader.navigation.generation
        try await Task.sleep(for: .milliseconds(1100))
        #expect(reader.turning && reader.navigation.generation == generation, "The turn was called off under the finger")
        reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [shown], transitionCompleted: false)
        #expect(!reader.turning && reader.pageInFocus == page)
    }

    @Test("A key pressed while a finger's own slide settles waits for it, and goes on from the page it brought")
    func keyAfterSwipe() async throws {
        let context = try await makeReader(pageCount: 6)
        defer { context.close() }
        let reader = context.reader, pager = try #require(reader.pager)
        let shown = try #require(pager.viewControllers?.first)
        let next = try #require(reader.pageViewController(pager, viewControllerBefore: shown))
        reader.pageViewController(pager, willTransitionTo: [next])
        var played: [Bool] = []
        func press() {
            reader.honbakoCommandTurn(left: true) { left in
                played.append(left)
                reader.honbakoLandSettlingTurn()
                reader.stopMoving()
                reader.turn(left: true)
            }
        }
        press()
        press()
        try await Task.sleep(for: .milliseconds(60))
        #expect(played.isEmpty && reader.pager === pager, "The swiped page is not put back")
        pager.setViewControllers([next], direction: .reverse, animated: false)
        reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [shown], transitionCompleted: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while played.count < 2 || !reader.isStill, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(played == [true, true])
        #expect(reader.pageInFocus == 4)
    }

    @Test("Portrait scrub selections slide directly to the requested page in either direction")
    func adjacentJourney() async throws {
        let context = try await makeReader()
        defer { context.close() }
        context.holding.shown.removeAll()
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 4))
        #expect(context.holding.shown.map(\.lowerBound) == [4])
        #expect(context.reader.pageInFocus == 4)
        #expect(context.reader.honbakoReadyForOpening)
        context.holding.shown.removeAll()
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 2))
        #expect(context.holding.shown.map(\.lowerBound) == [2])
        #expect(context.reader.pageInFocus == 2)
    }

    @Test("Each split half is reachable through the scrubber while history retains its source page")
    func splitHalvesHaveDistinctScrubPositions() async throws {
        let defaults = UserDefaults.standard
        let split = defaults.object(forKey: "Reader.splitWideImages")
        defaults.set(true, forKey: "Reader.splitWideImages")
        defer { defaults.set(split, forKey: "Reader.splitWideImages") }
        for viewport in [CGSize(width: 450, height: 800), CGSize(width: 900, height: 450)] {
            let context = try await makeReader(viewport: viewport, deferredWidePage: 2, pageCount: 4)
            defer { context.close() }
            let reader = context.reader
            try await waitForSplit(reader, total: 5)
            #expect(reader.displayPageCount == 5)
            #expect((1...5).map { reader.actualPageIndex(from: $0) } == [1, 2, 2, 3, 4])
            #expect(reader.honbakoScrubberPageCount == 5)
            #expect(reader.honbakoScrubberSpreads.flatMap { $0 }.sorted() == [1, 2, 3, 4, 5])
            let first = try #require(reader.honbakoPageForScrubber(2))
            let second = try #require(reader.honbakoPageForScrubber(3))
            #expect(first.index == 1 && second.index == 1)
            #expect(first.image?.pngData() != second.image?.pngData(),
                    "The two scrub positions must preview their distinct halves rather than the same full source image")
            #expect(await reader.honbakoAnimate(toDisplayPage: 2))
            #expect(reader.honbakoIsDisplayPageVisible(2))
            #expect(await reader.honbakoAnimate(toDisplayPage: 3))
            #expect(reader.honbakoIsDisplayPageVisible(3))
            #expect(reader.pageInFocus == 2)
            #expect(context.holding.shown.last == 2...2)
            #expect(await reader.honbakoAnimate(toDisplayPage: 5))
            #expect(reader.honbakoIsDisplayPageVisible(5))
            #expect(reader.pageInFocus == 4)
            #expect(await reader.honbakoAnimate(toDisplayPage: 3))
            #expect(reader.honbakoIsDisplayPageVisible(3))
            #expect(reader.pageInFocus == 2)
        }
    }

    @Test("A cancelled portrait move keeps the exact split half, and native swiping can reach its neighbor")
    func splitHalfCancelAndNativeTraversal() async throws {
        let defaults = UserDefaults.standard
        let split = defaults.object(forKey: "Reader.splitWideImages")
        defaults.set(true, forKey: "Reader.splitWideImages")
        defer { defaults.set(split, forKey: "Reader.splitWideImages") }
        let context = try await makeReader(deferredWidePage: 2, pageCount: 4)
        defer { context.close() }
        let reader = context.reader
        try await waitForSplit(reader, total: 5)
        reader.go(toPage: 3)
        #expect(reader.honbakoIsDisplayPageVisible(3))
        let journey = Task { await reader.honbakoAnimate(toDisplayPage: 5) }
        try await waitForTurn(context)
        reader.stopMoving()
        journey.cancel()
        #expect(!(await journey.value))
        #expect(reader.currentPage == 3 && reader.honbakoIsDisplayPageVisible(3))
        #expect(reader.pageInFocus == 2)
        reader.go(toPage: 2)
        let current = try #require(context.pager.viewControllers?.first)
        let next = try #require(reader.pageViewController(context.pager, viewControllerBefore: current))
        #expect(reader.displayPages(in: next).first == 3)
        reader.turn(left: true)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while reader.currentPage != 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(reader.honbakoIsDisplayPageVisible(3))
        #expect(reader.pageInFocus == 2)
    }

    @Test("Late portrait splitting rebuilds native adjacency without moving the visible print")
    func lateSplitInvalidatesNativeNeighbors() async throws {
        let defaults = UserDefaults.standard
        let split = defaults.object(forKey: "Reader.splitWideImages")
        defaults.set(true, forKey: "Reader.splitWideImages")
        defer { defaults.set(split, forKey: "Reader.splitWideImages") }
        let context = try await makeReader(deferredWidePage: 12, pageCount: 14)
        defer { context.close() }
        let originalPager = context.pager
        #expect(context.reader.displayPageCount == 14)
        context.reader.loadPage(at: 12)
        try await waitForSplit(context.reader, total: 15)
        #expect(context.pager !== originalPager)
        #expect(context.reader.currentPage == 1 && context.reader.honbakoIsDisplayPageVisible(1))
        #expect(context.reader.honbakoReadyForOpening)
        context.reader.go(toPage: 12)
        let current = try #require(context.pager.viewControllers?.first)
        let secondHalf = try #require(context.reader.pageViewController(context.pager, viewControllerBefore: current))
        #expect(context.reader.displayPages(in: secondHalf).first == 13)
    }

    @Test("Cold chapter and chapter-selector loads publish native neighbors before any scrub")
    func coldChapterAndSelectorHaveNeighbors() async throws {
        for viewport in [CGSize(width: 450, height: 800), CGSize(width: 900, height: 450)] {
            let context = try await makeReader(viewport: viewport, initiallyEmpty: true)
            defer { context.close() }
            let gate = HonbakoAnimatedChapterLoadGate()
            defer { gate.finish([]) }
            context.reader.pageList.givesPages = { await gate.load($0) }
            for key in ["cold", "selector"] {
                let chapter = HonbakoKit.Chapter(key: "\(key)-\(UUID())")
                let previousPager = context.pager
                context.reader.open(chapter, at: 1)
                try await waitForChapterRequest(gate, chapter: chapter)
                #expect(context.pager === previousPager, "Fetching keeps the old surface until the new graph is ready")
                gate.finish(chapterPages(chapter, count: 6))
                try await waitForChapter(context, chapter: chapter)
                if viewport.width < viewport.height {
                    #expect(context.pager !== previousPager,
                            "A native pager must discard all cached neighbors when its chapter graph changes")
                }
                let current = try #require(context.pager.viewControllers?.first)
                let next = try #require(context.reader.pageViewController(context.pager, viewControllerBefore: current))
                #expect(context.reader.displayPages(in: next).first == (viewport.width > viewport.height ? 3 : 2))
                context.reader.turn(left: true)
                try await waitForPage(context, page: viewport.width > viewport.height ? 3 : 2)
            }
        }
    }

    @Test("Turned onto, the next chapter's first page becomes that chapter's and its native neighbour is the next page")
    func reusedChapterPreviewHasNativeNeighbor() async throws {
        let context = try await makeReader(pageCount: 6)
        defer { context.close() }
        let first = try #require(context.reader.chapter)
        let second = HonbakoKit.Chapter(key: "boundary-next-\(UUID())")
        let gate = HonbakoAnimatedChapterLoadGate()
        defer { gate.finish([]) }
        context.reader.pageList.givesPages = { await gate.load($0) }
        context.holding.chapters = [first, second]
        context.reader.honbakoMove(toCanonicalPage: 6)
        try await waitForChapterRequest(gate, chapter: second)
        gate.finish(chapterPages(second, count: 6))
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while context.reader.graph.nextPreviews.first?.leaf.pageView?.honbakoIsImageReady != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let cover = try #require(context.reader.graph.nextPreviews.first?.leaf)
        let oldPager = context.pager
        context.reader.turn(left: true)
        try await waitForChapter(context, chapter: second)
        #expect(context.pager === oldPager, "Crossing keeps the pager: nothing is rebuilt")
        #expect(context.pager.viewControllers?.first === cover,
                "The prepared chapter's first page is the leaf the reader turned onto")
        let next = try #require(context.reader.pageViewController(context.pager, viewControllerBefore: cover))
        #expect(context.reader.displayPages(in: next) == [2])
        #expect(next === context.reader.pageViewControllers.first { context.reader.displayPages(in: $0) == [2] })
        context.reader.turn(left: true)
        try await waitForPage(context, page: 2)
    }

    #if HONBAKO_ADS
    @Test("An ad between two chapters leaves at once when Pro is bought, and takes the touches in Panel by Panel")
    func adPageBetweenChapters() async throws {
        let defaults = UserDefaults.standard
        let proKey = "Honbako.Pro.VerifiedEntitlement.v1", saved = defaults.data(forKey: proKey)
        defaults.removeObject(forKey: proKey)
        try #require(HonbakoChapterAds.shared.isOn)
        var due = HonbakoAdPacing()
        due.chapterEnded(); due.chapterEnded()
        HonbakoChapterAds.shared.debugHold(card: UIView(), pacing: due)
        let context = try await makeReader(pageCount: 6, holdsAds: false)
        defer {
            context.close()
            defaults.set(saved, forKey: proKey)
            HonbakoAdPacing().save()
        }
        let first = try #require(context.reader.chapter)
        let second = HonbakoKit.Chapter(key: "boundary-next-\(UUID())")
        let pages = chapterPages(second, count: 6)
        context.reader.pageList.givesPages = { _ in pages }
        context.holding.chapters = [first, second]
        context.reader.honbakoMove(toCanonicalPage: 6)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !context.reader.chapterAd.isLaid, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(context.reader.chapterAd.isLaid, "The ad lies ready on the next chapter's first page")
        while context.reader.graph.nextPreviews.first?.leaf.pageView?.honbakoIsImageReady != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        context.reader.turn(left: true)
        try await waitForChapter(context, chapter: second)
        #expect(context.reader.chapterAd.isShowing)

        let swipes = HonbakoPanelSwipeView(frame: context.reader.view.bounds)
        swipes.underneath = { context.reader.view.hitTest($0, with: nil) }
        let middle = CGPoint(x: swipes.bounds.midX, y: swipes.bounds.midY), side = CGPoint(x: 20, y: 60)
        #expect(!swipes.point(inside: middle, with: nil) && !swipes.point(inside: side, with: nil))
        #expect(!context.reader.isZoomedIn)

        let pro = HonbakoProEntitlement(productID: HonbakoProEntitlement.lifetimeProductID, expirationDate: nil,
                                        revocationDate: nil, verifiedAt: .now)
        defaults.set(try JSONEncoder().encode(pro), forKey: proKey)
        NotificationCenter.default.post(name: HonbakoProStore.entitlementChangedNotification, object: true)
        #expect(!context.reader.chapterAd.isShowing, "Whoever just paid is not left looking at an ad")
        #expect(context.reader.chapter == second && context.reader.pageInFocus == 1)
        #expect(swipes.point(inside: middle, with: nil))
        swipes.isNeeded = { false }
        #expect(!swipes.point(inside: middle, with: nil), "With no page to go through, swipes turn pages again")
    }
    #endif

    @Test("A split discovered during scrub preflight retains the selected source beyond its shifted display position")
    func preparedDestinationSurvivesNewSplit() async throws {
        let defaults = UserDefaults.standard
        let split = defaults.object(forKey: "Reader.splitWideImages")
        defaults.set(true, forKey: "Reader.splitWideImages")
        defer { defaults.set(split, forKey: "Reader.splitWideImages") }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 13, pageCount: 14)
        defer { context.close() }
        #expect(context.reader.displayPageCount == 14)
        #expect(await context.reader.honbakoPrepareDisplayPage(14))
        #expect(context.reader.displayPageCount == 15)
        #expect(context.reader.actualPageIndex(from: 14) == 13)
        #expect(await context.reader.honbakoAnimate(toDisplayPage: 14))
        #expect(context.reader.honbakoIsDisplayPageVisible(15))
        #expect(context.reader.pageInFocus == 14)
    }

    @Test("A resting landscape spread prepares its next turn, so the turn reuses every print")
    func preparedSpreadTurn() async throws {
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), pageCount: 12)
        defer { context.close() }
        let pager = try #require(context.pager as? HonbakoPageCurlViewController)
        func turn() async throws -> (preparation: CFTimeInterval, reused: Int) {
            let shown = try #require(pager.viewControllers?.first)
            let after = context.reader.pageViewController(pager, viewControllerAfter: shown)
            let next = try #require(after ?? context.reader.pageViewController(pager, viewControllerBefore: shown))
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while !context.reader.imageLeaves(in: [next]).allSatisfy({ $0.pageView?.honbakoIsImageReady == true }),
                  ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            pager.setViewControllers([next], direction: after == nil ? .reverse : .forward, animated: true)
            while pager.isTurning, ContinuousClock.now < deadline.advanced(by: .seconds(4)) {
                try await Task.sleep(for: .milliseconds(10))
            }
            return try #require(pager.debugLastTurn)
        }
        try await Task.sleep(for: .milliseconds(300))
        pager.didReceiveMemoryWarning()
        let passes = pager.debugPrewarmPasses
        let cold = try await turn()
        let rest = ContinuousClock.now.advanced(by: .seconds(6))
        while pager.debugPrewarmPasses == passes, ContinuousClock.now < rest { try await Task.sleep(for: .milliseconds(20)) }
        let warm = try await turn()
        print("Spread turn preparation (Debug, simulator): cold \(Int(cold.preparation * 1000)) ms reused \(cold.reused)/3,"
              + " warm \(Int(warm.preparation * 1000)) ms reused \(warm.reused)/3")
        #expect(warm.reused == 3)
        #expect(pager.debugComposedPrints > 0)
    }

    @Test("A turn asked for while its pages are being printed waits for those prints and has none drawn twice")
    func turnJoinsPrintsUnderWay() async throws {
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), pageCount: 12)
        defer { context.close() }
        let pager = try #require(context.pager as? HonbakoPageCurlViewController)
        try await Task.sleep(for: .milliseconds(300))
        let shown = try #require(pager.viewControllers?.first)
        let after = context.reader.pageViewController(pager, viewControllerAfter: shown)
        let next = try #require(after ?? context.reader.pageViewController(pager, viewControllerBefore: shown))
        let loaded = ContinuousClock.now.advanced(by: .seconds(2))
        while !context.reader.imageLeaves(in: [next]).allSatisfy({ $0.pageView?.honbakoIsImageReady == true }),
              ContinuousClock.now < loaded { try await Task.sleep(for: .milliseconds(10)) }
        pager.didReceiveMemoryWarning()
        let before = pager.debugComposedPrints
        pager.neighbourMayBeReady()
        func wait(while isUnderWay: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while isUnderWay(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
        }
        try await wait { pager.debugComposedPrints == before }
        pager.setViewControllers([next], direction: after == nil ? .reverse : .forward, animated: true)
        try await wait { pager.isWaitingToTurn }
        #expect(!pager.isWaitingToTurn, "The leaf has lifted")
        #expect(pager.debugComposedPrintsAtLift - before <= 2, "The two leaves turned to, whoever asked for them")
        try await wait { !pager.isAtRest }
        #expect(pager.viewControllers?.first === next)
    }

    @Test("A commanded turn whose paper is not ready waits with the page unchanged, and a quick command lifts it and follows")
    func heldTurnLiftsForTheNextCommand() async throws {
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), pageCount: 12)
        defer { context.close() }
        let pager = try #require(context.pager as? HonbakoPageCurlViewController)
        let reader = context.reader
        func neighbour(of shown: UIViewController) async throws -> (UIViewController, UIPageViewController.NavigationDirection) {
            let after = reader.pageViewController(pager, viewControllerAfter: shown)
            let next = try #require(after ?? reader.pageViewController(pager, viewControllerBefore: shown))
            let deadline = ContinuousClock.now.advanced(by: .seconds(2))
            while !reader.imageLeaves(in: [next]).allSatisfy({ $0.pageView?.honbakoIsImageReady == true }),
                  ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            return (next, after == nil ? .reverse : .forward)
        }
        try await Task.sleep(for: .milliseconds(300))
        let shown = try #require(pager.viewControllers?.first)
        let (next, direction) = try await neighbour(of: shown)
        pager.didReceiveMemoryWarning()
        let start = CACurrentMediaTime()
        pager.setViewControllers([next], direction: direction, animated: true)
        let blocked = CACurrentMediaTime() - start
        print("Held turn: main thread busy \(Int(blocked * 1000)) ms printing (Debug, simulator)")
        #expect(pager.isTurning)
        #expect(pager.viewControllers?.first === shown, "The page stays as it is until the leaf lifts")
        #expect(pager.finishSettlingTurnEarly())
        #expect(pager.viewControllers?.first === next)
        let (following, followingDirection) = try await neighbour(of: next)
        var finished: Bool?
        pager.setViewControllers([following], direction: followingDirection, animated: true) { finished = $0 }
        #expect(pager.isTurning)
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while pager.isTurning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(finished == true)
        #expect(pager.viewControllers?.first === following)
    }

    @Test("Key presses quicker than a leaf can lift riffle one by one: each lifts first, never more than three fly")
    func keyBurstRiffles() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.animatePageTransitions": true])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), pageCount: 16)
        defer { context.close() }
        let pager = try #require(context.pager as? HonbakoPageCurlViewController)
        let reader = context.reader
        try await Task.sleep(for: .milliseconds(300))
        var expected = try #require(pager.viewControllers?.first)
        let forward = reader.pageViewController(pager, viewControllerAfter: expected) != nil
        for _ in 0..<5 {
            expected = try #require(forward ? reader.pageViewController(pager, viewControllerAfter: expected)
                : reader.pageViewController(pager, viewControllerBefore: expected))
        }
        let pages = reader.displayPages(in: expected)
        let left = reader.readingMode == .rtl
        for _ in 0..<5 {
            reader.honbakoCommandTurn(left: left) { left in
                reader.honbakoLandSettlingTurn()
                if left { reader.turn(left: true) } else { reader.turn(left: false) }
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        while !reader.keyTurns.waiting.isEmpty || pager.isTurning, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(400))
        #expect(reader.displayPages(in: try #require(pager.viewControllers?.first)) == pages)
        #expect(pager.debugTrailingLifts.count >= 1)
        #expect(pager.debugTrailingLifts.allSatisfy { $0 >= HonbakoPageCurlViewController.riffleLift },
                "leaves left to land at \(pager.debugTrailingLifts)")
        #expect(pager.debugMostInFlight <= 3)
        #expect(pager.debugDroppedLeaves == 0)
    }

    @Test("A late wide destination cannot consume the first landscape curl as a pager reset")
    func lateWideLandscapeJourney() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 6)
        defer { context.close() }
        let shown = context.pager.viewControllers?.first
        #expect(await context.reader.honbakoPrepareCanonicalPage(6))
        #expect(context.reader.pageViewControllers[5].isWideImage)
        #expect(context.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5], [6]])
        #expect(context.pager.viewControllers?.first === shown)
        context.holding.shown.removeAll()
        let journey = Task { await context.reader.honbakoAnimate(toCanonicalPage: 6) }
        try await waitForTurn(context)
        #expect(context.reader.visibleActualPageRange(in: context.pager.viewControllers ?? []) == 1...2)
        #expect(context.holding.shown.isEmpty)
        #expect(await journey.value)
        #expect(context.holding.shown.map(\.lowerBound) == [3, 5, 6])
        #expect(context.reader.pageInFocus == 6)
        #expect(context.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5], [6]])
        #expect(context.reader.honbakoReadyForOpening)
    }

    @Test("A wide print preloaded ahead of a landscape spread turns as its own spread, not squeezed into a pair")
    func preloadedWidePrintAhead() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 4)
        defer { context.close() }
        let reader = context.reader
        withholdPrint(context, page: 4)
        let shown = try #require(context.pager.viewControllers?.first)
        #expect(reader.visibleActualPageRange(in: shown) == 1...2)
        #expect(!reader.pageViewControllers[3].isWideImage, "Read-ahead has not reached the wide print yet")
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]])
        var scrubbed: [[Int]] = []
        context.holding.onEvent = { if case .looksDifferent = $0 { scrubbed = reader.honbakoScrubberSpreads } }
        reader.fetchImages(of: 3...4)
        try await waitForWide(reader.pageViewControllers[3])
        #expect(context.pager.viewControllers?.first === shown, "The spread being read stays put")
        #expect(scrubbed == [[1, 2], [3], [4], [5, 6]], "The scrubber last refreshed with the new pairs")
        let next = try #require(reader.getPageController(after: shown))
        #expect(reader.visibleActualPageRange(in: next) == 3...3, "Page 3 can no longer pair with the wide print")
        let wide = try #require(reader.getPageController(after: next))
        #expect(reader.visibleActualPageRange(in: wide) == 4...4, "The wide print fills its own spread")
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3], [4], [5, 6]])
    }

    @Test("A wide print found behind the reader leaves the spread on screen as it is, and never repeats a page")
    func preloadedWidePrintBehind() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 9, pageCount: 22)
        defer { context.close() }
        let reader = context.reader
        withholdPrint(context, page: 9)
        reader.honbakoMove(toCanonicalPage: 15)
        let before = try #require(context.pager.viewControllers?.first)
        let beforeRange = reader.visibleActualPageRange(in: before)
        #expect(beforeRange == 15...16)
        #expect(!reader.pageViewControllers[8].isWideImage, "Read-ahead has not reached the wide print yet")
        var scrubbed: [[Int]] = []
        context.holding.onEvent = { if case .looksDifferent = $0 { scrubbed = reader.honbakoScrubberSpreads } }
        context.holding.shown.removeAll()
        reader.fetchImages(of: 9...9)
        try await waitForWide(reader.pageViewControllers[8])
        #expect(scrubbed == reader.honbakoScrubberSpreads, "The scrubber last refreshed with the new pairs")
        let shown = try #require(context.pager.viewControllers?.first)
        let range = try #require(reader.visibleActualPageRange(in: shown))
        #expect(range == 15...16, "The spread being read stays as it is")
        let previous = try #require(reader.getPageController(before: shown))
        let previousRange = try #require(reader.visibleActualPageRange(in: previous))
        #expect(previousRange.upperBound < range.lowerBound, "Turning back never shows the same page again")
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6], [7, 8], [9], [10, 11], [12, 13], [14],
                                                 [15, 16], [17, 18], [19, 20], [21, 22]])
    }

    @Test("Reopening a chapter pairs a print already found wide before it loads again")
    func rememberedWidePrint() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 4)
        defer { context.close() }
        let reader = context.reader
        reader.fetchImages(of: 3...4)
        try await waitForWide(reader.pageViewControllers[3])
        let chapter = try #require(reader.chapter)
        reader.loadPageControllers(chapter: chapter)
        #expect(!reader.pageViewControllers[3].isWideImage, "The reopened page has not loaded yet")
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3], [4], [5, 6]])
        let spread = try #require(reader.controller(forDisplayPage: 4))
        #expect(reader.visibleActualPageRange(in: spread) == 4...4)
        reader.fetchImages(of: 4...4)
        try await waitForWide(reader.pageViewControllers[3])
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3], [4], [5, 6]])
        #expect(reader.controller(forDisplayPage: 4) === spread, "Loading the print keeps the spread it was given")
    }

    @Test("A wide print found ahead in the slide pager drops the neighbour it already prepared")
    func preloadedWidePrintAheadInSlidePager() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 4,
                                           reduceMotion: true)
        defer { context.close() }
        let reader = context.reader
        #expect(!(context.pager is HonbakoPageCurlViewController))
        withholdPrint(context, page: 4)
        let shown = try #require(context.pager.viewControllers?.first)
        #expect(reader.visibleActualPageRange(in: shown) == 1...2)
        let stale = try #require(reader.getPageController(after: shown) as? ReaderBookSpreadViewController)
        #expect(reader.visibleActualPageRange(in: stale) == 3...4)
        #expect(stale.leaves.contains { $0.parent === stale })
        reader.fetchImages(of: 3...4)
        try await waitForWide(reader.pageViewControllers[3])
        #expect(context.pager.viewControllers?.first === shown, "The spread being read stays put")
        #expect(stale.leaves.allSatisfy { $0.parent !== stale }, "The dropped pair gives its pages back")
        #expect(!stale.isViewLoaded || !stale.view.isDescendant(of: context.pager.view), "The pager forgets the dropped pair")
        let next = try #require(reader.getPageController(after: shown))
        #expect(reader.visibleActualPageRange(in: next) == 3...3)
    }

    @Test("A wide print found well ahead during a slide turn re-pairs the spreads ahead without waiting for the turn")
    func widePrintFoundAheadDuringSlideTurn() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 9,
                                           pageCount: 12, reduceMotion: true)
        defer { context.close() }
        let reader = context.reader
        #expect(!(context.pager is HonbakoPageCurlViewController))
        withholdPrint(context, page: 9)
        let shown = try #require(context.pager.viewControllers?.first)
        #expect(reader.visibleActualPageRange(in: shown) == 1...2)
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6], [7, 8], [9, 10], [11, 12]])
        let neighbour = try #require(reader.getPageController(after: shown))
        #expect(reader.visibleActualPageRange(in: neighbour) == 3...4)
        reader.turning = true
        reader.fetchImages(of: 9...9)
        try await waitForWide(reader.pageViewControllers[8])
        #expect(reader.turning)
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6], [7, 8], [9], [10, 11], [12]],
                "Re-paired before the turn settles")
        #expect(reader.navigation.deferredWideLeaves.isEmpty)
        #expect(context.pager.viewControllers?.first === shown, "The spread on screen stays put")
        #expect(reader.getPageController(after: shown) === neighbour, "The spread arriving stays as it is")
        reader.turning = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while reader.navigation.neighboursChangedDuringTurn, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!reader.navigation.neighboursChangedDuringTurn)
        #expect(context.pager.viewControllers?.first === shown)
        var spread: UIViewController = shown
        for expected in [3...4, 5...6, 7...8, 9...9, 10...11] {
            let next = try #require(reader.getPageController(after: spread))
            #expect(reader.visibleActualPageRange(in: next) == expected)
            if let pair = next as? ReaderBookSpreadViewController {
                _ = pair.view
                #expect(pair.leaves.allSatisfy { $0.parent === pair || $0.parent == nil })
            }
            spread = next
        }
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6], [7, 8], [9], [10, 11], [12]])
    }

    private func withholdPrint(_ context: HonbakoAnimatedReaderContext, page: Int) {
        let reader = context.reader
        reader.pageViewControllers[page - 1].clearPage()
        if let chapter = reader.chapter {
            ReaderPagedWideStore.clear(key: ReaderPagedSplitStore.key(manga: reader.manga, chapter: chapter))
        }
        reader.rebuildBookPlan()
        reader.replacePagerForGraphChange(at: reader.currentPage)
    }

    @Test("A two-page picture delivered as two pages is kept in one spread, however the pages before it pair")
    func splitSpreadIsPairedByItsArtwork() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let halves = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 11))
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450),
                                           pageImages: [4: UIImage(cgImage: halves.right), 5: UIImage(cgImage: halves.left)])
        defer { context.close() }
        let reader = context.reader
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while reader.honbakoScrubberSpreads != [[1, 2], [3], [4, 5], [6]], ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3], [4, 5], [6]],
                "Pairs from page one would cut the picture into 3–4 and 5–6")
        let spread = try #require(reader.controller(forDisplayPage: 4))
        #expect(reader.visibleActualPageRange(in: spread) == 4...5)
        reader.loadPageControllers(chapter: try #require(reader.chapter))
        #expect(reader.honbakoScrubberSpreads == [[1, 2], [3], [4, 5], [6]])
    }

    @Test("A spread found behind the reader waits for a turn instead of pulling an earlier page back on screen")
    func splitSpreadBehindTheReaderWaits() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let halves = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 23))
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), deferredWidePage: 99, pageCount: 22,
                                           pageImages: [14: UIImage(cgImage: halves.right), 15: UIImage(cgImage: halves.left)])
        defer { context.close() }
        let reader = context.reader
        reader.honbakoMove(toCanonicalPage: 15)
        let key = ReaderPagedSplitStore.key(manga: reader.manga, chapter: try #require(reader.chapter))
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        func measured(_ page: Int) -> Bool { ReaderPagedSpreadStore.edges(canonicalPage: page, source: nil, key: key) != nil }
        while !(measured(14) && measured(15) && reader.graph.holdsSpreadBehindVisiblePages), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reader.graph.holdsSpreadBehindVisiblePages)
        #expect(reader.visibleActualPageRange(in: context.pager.viewControllers ?? []) == 15...16,
                "Page 14 is not brought back beside the page being read")
        reader.honbakoMove(toCanonicalPage: 12)
        while !reader.honbakoScrubberSpreads.contains([14, 15]), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(reader.honbakoScrubberSpreads.contains([14, 15]))
        #expect(!reader.graph.holdsSpreadBehindVisiblePages)
    }

    @Test("A spread on the first two pages stays whole, and no two pages stand alone before a spread")
    func splitSpreadEdgeCases() async throws {
        let defaults = HonbakoReaderDefaults(["Reader.pagesToPreload": 1, "Reader.splitWideImages": false])
        defer { defaults.restore() }
        let halves = try HonbakoSpreadFixture.halves(of: HonbakoSpreadFixture.picture(seed: 31))
        let right = UIImage(cgImage: halves.right), left = UIImage(cgImage: halves.left)
        func settle(_ reader: ReaderPagedViewController, on spread: [Int]) async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            let key = ReaderPagedSplitStore.key(manga: reader.manga, chapter: try #require(reader.chapter))
            while !spread.allSatisfy({ ReaderPagedSpreadStore.edges(canonicalPage: $0, source: nil, key: key) != nil }),
                  ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        let opening = try await makeReader(viewport: CGSize(width: 900, height: 450), pageImages: [1: right, 2: left])
        defer { opening.close() }
        try await settle(opening.reader, on: [1, 2])
        opening.reader.rebuildBookPlan()
        #expect(opening.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]])

        let later = try await makeReader(viewport: CGSize(width: 900, height: 450), pageImages: [3: right, 4: left])
        defer { later.close() }
        try await settle(later.reader, on: [3, 4])
        let offsetKey = "Reader.pagedPageOffset.\(later.reader.manga.identifier)"
        defer { UserDefaults.standard.removeObject(forKey: offsetKey) }
        UserDefaults.standard.set(true, forKey: offsetKey)
        later.reader.rebuildBookPlan()
        #expect(later.reader.honbakoScrubberSpreads == [[1, 2], [3, 4], [5, 6]],
                "First Page Alone would leave pages one and two each alone before the spread")
    }

    @Test("Canceling a page journey retains its last fully visible canonical page")
    func cancelJourney() async throws {
        let context = try await makeReader()
        defer { context.close() }
        context.holding.shown.removeAll()
        let task = Task { await context.reader.honbakoAnimate(toCanonicalPage: 6) }
        try await waitForTurn(context)
        task.cancel()
        #expect(!(await task.value))
        #expect(!context.customCurlIsTurning)
        #expect(context.reader.pageInFocus == 1)
        #expect(context.holding.shown.isEmpty)
        #expect(context.reader.honbakoReadyForOpening)
    }

    @Test("A newer selection cancels an old destination instead of queuing a stale jump")
    func supersedingJourney() async throws {
        let context = try await makeReader()
        defer { context.close() }
        context.holding.shown.removeAll()
        let old = Task { await context.reader.honbakoAnimate(toCanonicalPage: 6) }
        try await waitForTurn(context)
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 2))
        #expect(!(await old.value))
        #expect(context.reader.pageInFocus == 2)
        #expect(context.holding.shown.map(\.lowerBound) == [2])
        #expect(context.reader.honbakoReadyForOpening)
    }

    @Test("Portrait has a native sliding surface without curl, spine, or inherited binding shadow")
    func portraitHasNoRestingBindingShadow() async throws {
        let context = try await makeReader()
        defer { context.close() }
        #expect(!(context.pager is HonbakoPageCurlViewController))
        #expect(context.pager.transitionStyle == .scroll)
        #expect(context.pager.view.accessibilityIdentifier == "honbako.reader.slide")
        let page = try #require(context.pager.viewControllers?.first as? ReaderPageViewController)
        #expect(page.bookBindingEdge == .none)
        let inherited = CALayer()
        inherited.name = ReaderBookSpineView.bindingLightingName
        page.view.layer.addSublayer(inherited)
        page.view.layer.shadowOpacity = 0.4
        page.view.layer.shadowPath = CGPath(rect: page.view.bounds, transform: nil)
        page.updatePaperShape()
        #expect(inherited.superlayer == nil)
        #expect(page.view.layer.shadowOpacity == 0)
        #expect(page.view.layer.shadowPath == nil)
        #expect(!descendants(context.pager.view).contains { ($0 as? ReaderBookSpineView)?.isHidden == false })
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 2))
        #expect(!descendants(context.pager.view).contains { $0 is HonbakoPageCurlView })
        let settled = try #require(context.pager.viewControllers?.first as? ReaderPageViewController)
        #expect(settled.bookBindingEdge == .none)
        #expect(settled.view.layer.shadowOpacity == 0)
    }

    @Test("Right-to-left spread leaves place the earlier page on the right")
    func rightToLeftPhysicalSpreadOrder() async throws {
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450))
        defer { context.close() }
        let spread = try #require(context.pager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(spread.leaves[0] === context.reader.pageViewControllers[1])
        #expect(spread.leaves[1] === context.reader.pageViewControllers[0])
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 3))
        let next = try #require(context.pager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(next.leaves[0] === context.reader.pageViewControllers[3])
        #expect(next.leaves[1] === context.reader.pageViewControllers[2])
    }

    @Test("Repeated portrait and landscape changes retain the selected leaf and visible artwork")
    func repeatRotation() async throws {
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450))
        defer { context.close() }
        context.reader.honbakoMove(toCanonicalPage: 4)
        for size in [CGSize(width: 450, height: 800), CGSize(width: 900, height: 450),
                     CGSize(width: 450, height: 800), CGSize(width: 900, height: 450)] {
            context.reader.view.frame.size = size
            for _ in 0..<3 {
                context.reader.view.setNeedsLayout()
                context.reader.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            let pager = try #require(context.reader.children.compactMap { $0 as? UIPageViewController }.first)
            #expect((pager is HonbakoPageCurlViewController) == (size.width > size.height))
            let visible = try #require(pager.viewControllers?.first)
            #expect(!visible.view.isHidden)
            #expect(context.reader.pageInFocus == 4)
            #expect(context.reader.view.bounds.size == size)
            let insets = HonbakoDisplayCanvas.paperAvoidsDisplayCutout(in: context.reader.view)
                ? (context.reader.view.window?.safeAreaInsets ?? context.reader.view.safeAreaInsets) : .zero
            let paperFrame = CGRect(x: insets.left, y: insets.top,
                width: size.width - insets.left - insets.right, height: size.height - insets.top)
            #expect(pager.view.frame == paperFrame)
            #expect(context.reader.pageViewControllers[3].pageView?.imageView.image != nil)
            if let spread = visible as? ReaderBookSpreadViewController {
                #expect(spread.leaves.allSatisfy { $0.parent === spread && !$0.view.isHidden })
                #expect(spread.leaves[0] === context.reader.pageViewControllers[3])
                #expect(spread.leaves[1] === context.reader.pageViewControllers[2])
            } else {
                #expect(visible === context.reader.pageViewControllers[3])
            }
            #expect(await context.reader.honbakoPrepareCanonicalPage(4))
            #expect(context.reader.honbakoReadyForOpening)
        }
    }

    @Test("Leaving a spread clears binding lighting from cached portrait neighbors as well as the selected leaf")
    func portraitNeighborsLoseSpreadLighting() async throws {
        let context = try await makeReader(viewport: CGSize(width: 900, height: 450), pageCount: 8)
        defer { context.close() }
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 3))
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 5))
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 1))
        let cached = context.reader.pageViewControllers[1...5]
        #expect(cached.contains { $0.bookBindingEdge != .none })
        context.reader.view.frame.size = CGSize(width: 450, height: 800)
        for _ in 0..<3 {
            context.reader.view.setNeedsLayout()
            context.reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!(context.pager is HonbakoPageCurlViewController))
        for page in context.reader.pageViewControllers {
            #expect(page.bookBindingEdge == .none)
            #expect(!(page.viewIfLoaded?.layer.sublayers ?? []).contains {
                $0.name == ReaderBookSpineView.bindingLightingName
            })
        }
        let selected = try #require(context.pager.viewControllers?.first)
        let neighbor = try #require(context.reader.pageViewController(context.pager, viewControllerBefore: selected)
            as? ReaderPageViewController)
        #expect(neighbor === context.reader.pageViewControllers[1])
        #expect(neighbor.bookBindingEdge == .none)
        neighbor.view.frame = CGRect(x: 0, y: 0, width: 450, height: 800)
        neighbor.view.setNeedsLayout()
        neighbor.view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: neighbor.view.bounds.size, format: format).image { output in
            neighbor.view.layer.render(in: output.cgContext)
        }
        let image = try #require(rendered.cgImage)
        let bitmap = try #require(CGContext(data: nil, width: image.width, height: image.height,
            bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try #require(bitmap.data?.assumingMemoryBound(to: UInt8.self))
        func shoulderBrightness(_ x: Int) -> Double {
            let values = (140..<220).map { y in Int(pixels[y * bitmap.bytesPerRow + x * 4]) }
            return Double(values.reduce(0, +)) / Double(values.count)
        }
        #expect(abs(shoulderBrightness(24) - shoulderBrightness(225)) < 5,
                "A cached left shoulder must render as flat paper after the portrait data source reuses it")
        context.reader.view.frame.size = CGSize(width: 900, height: 450)
        for _ in 0..<3 {
            context.reader.view.setNeedsLayout()
            context.reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let spread = try #require(context.pager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(spread.leaves.allSatisfy { leaf in
            (leaf.view.layer.sublayers ?? []).contains { $0.name == ReaderBookSpineView.bindingLightingName }
        }, "Returning to landscape restores the binding only on the displayed spread")
    }

    @Test("Rotating during a portrait slide cancels the old viewport and leaves a readable spread")
    func rotateDuringJourney() async throws {
        let context = try await makeReader(pageCount: 14)
        defer { context.close() }
        let journey = Task { await context.reader.honbakoAnimate(toCanonicalPage: 14) }
        try await waitForTurn(context)
        let lastComplete = context.reader.pageInFocus
        context.reader.view.frame.size = CGSize(width: 900, height: 450)
        for _ in 0..<3 {
            context.reader.view.setNeedsLayout()
            context.reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!(await journey.value))
        let pager = try #require(context.reader.children.compactMap { $0 as? HonbakoPageCurlViewController }.first)
        #expect(!pager.isTurning)
        #expect(context.reader.pageInFocus == lastComplete)
        #expect(context.reader.honbakoReadyForOpening)
        let spread = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
        #expect(spread.leaves.allSatisfy { $0.parent === spread && !$0.view.isHidden })
        #expect(!descendants(pager.view).contains { $0 is HonbakoPageCurlView })
        #expect(await context.reader.honbakoAnimate(toCanonicalPage: 4))
        #expect(context.reader.pageInFocus == 4)
    }

    private func chapterPages(_ chapter: HonbakoKit.Chapter, count: Int) -> [ChapterPage] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        return (0..<count).map { .init(sourceId: "sumi-journey", chapterId: chapter.id, index: $0, image: image) }
    }

    private func waitForChapterRequest(_ gate: HonbakoAnimatedChapterLoadGate, chapter: HonbakoKit.Chapter) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while gate.requestedChapterID != chapter.id, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(gate.requestedChapterID == chapter.id)
    }

    private func waitForChapter(_ context: HonbakoAnimatedReaderContext, chapter: HonbakoKit.Chapter) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while (context.reader.pageList.chapter?.id != chapter.id || !context.reader.honbakoReadyForOpening),
              ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(context.reader.pageList.chapter?.id == chapter.id && context.reader.honbakoReadyForOpening)
        #expect(context.reader.pageInFocus == 1)
    }

    private func waitForPage(_ context: HonbakoAnimatedReaderContext, page: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while context.reader.pageInFocus != page, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(context.reader.pageInFocus == page)
        #expect(context.reader.visibleActualPageRange(in: context.pager.viewControllers ?? [])?.contains(page) == true)
    }

    @Test("A wide page discovered during a native turn splits after the turn settles, and reopening restores the split")
    func splitDuringTurnIsDeferred() async throws {
        let defaults = UserDefaults.standard
        let split = defaults.object(forKey: "Reader.splitWideImages")
        defaults.set(false, forKey: "Reader.splitWideImages")
        defer { defaults.set(split, forKey: "Reader.splitWideImages") }
        let context = try await makeReader(deferredWidePage: 2, pageCount: 6)
        defer { context.close() }
        let reader = context.reader
        let wide = reader.pageViewControllers[1]
        try await waitForWide(wide)
        #expect(reader.displayPageCount == 6, "Splitting is off while the wide print loads")
        defaults.set(true, forKey: "Reader.splitWideImages")

        let pager = context.pager
        let current = try #require(pager.viewControllers?.first)
        let next = try #require(reader.pageViewController(pager, viewControllerBefore: current))
        #expect(next === wide)
        reader.pageViewController(pager, willTransitionTo: [next])
        #expect(reader.turning)
        wide.onLoaded?(.init(isWide: true, isNewlyWide: true))
        for _ in 0..<3 {
            context.window.layoutIfNeeded(); reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(context.pager === pager, "The pager under the finger must not be rebuilt mid-gesture")
        #expect(reader.turning)
        #expect(reader.displayPageCount == 6)

        pager.setViewControllers([next], direction: .reverse, animated: false)
        reader.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [current],
                                  transitionCompleted: true)
        #expect(reader.currentPage == 2)
        try await waitForSplit(reader, total: 7)
        #expect((1...7).map { reader.actualPageIndex(from: $0) } == [1, 2, 2, 3, 4, 5, 6])
        #expect(reader.honbakoIsDisplayPageVisible(2), "The settled page stays on screen as its first half")
        #expect(reader.pageInFocus == 2)

        let chapter = try #require(reader.chapter)
        let reopened = ReaderPagedViewController(source: nil, manga: reader.manga,
                                                 temporaryPageStore: context.store, reduceMotionEnabled: { false })
        reopened.readingMode = .rtl
        reopened.pageList.show(reader.pageList.pages, of: chapter)
        reopened.loadPageControllers(chapter: chapter)
        #expect(reopened.displayPageCount == 7)
        #expect((1...7).map { reopened.actualPageIndex(from: $0) } == [1, 2, 2, 3, 4, 5, 6])
        defaults.set(false, forKey: "Reader.splitWideImages")
        reopened.loadPageControllers(chapter: chapter)
        #expect(reopened.displayPageCount == 6, "Cached halves apply only while splitting is on")
    }

    private func waitForWide(_ leaf: ReaderPageViewController) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(leaf.isWideImage && leaf.pageView?.imageView.image != nil), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(leaf.isWideImage)
    }

    private func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    private func waitForSplit(_ reader: ReaderPagedViewController, total: Int) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while reader.displayPageCount != total, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(reader.displayPageCount == total)
    }

    private func waitForTurn(_ context: HonbakoAnimatedReaderContext) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        func started() -> Bool {
            if let curl = context.pager as? HonbakoPageCurlViewController { return curl.isTurning }
            return context.lifecycle.began
        }
        while !started(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(started())
    }

    private func makeReader(viewport: CGSize = CGSize(width: 450, height: 800),
                            deferredWidePage: Int? = nil, pageCount: Int = 6,
                            initiallyEmpty: Bool = false,
                            reduceMotion: Bool = false,
                            pageImages: [Int: UIImage] = [:], holdsAds: Bool = true) async throws -> HonbakoAnimatedReaderContext {
        #if HONBAKO_ADS
        if holdsAds { HonbakoChapterAds.shared.debugHold(card: UIView(), pacing: .init()) }
        #endif
        let store = ReaderTemporaryPageStore()
        let chapter = HonbakoKit.Chapter(key: "animated-journey-\(UUID())")
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "sumi-journey", key: "book", title: "Animated pages"),
            temporaryPageStore: store, reduceMotionEnabled: { reduceMotion })
        let holding = PageScreenTestHost()
        reader.host = holding
        reader.readingMode = .rtl
        if !initiallyEmpty {
            reader.chapter = chapter
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        host.add(child: reader)
        reader.view.frame = CGRect(origin: .zero, size: viewport)
        reader.view.autoresizingMask = []
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        let wideImage = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 400)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
            UIColor.blue.setFill()
            context.fill(CGRect(x: 400, y: 0, width: 400, height: 400))
        }
        if !initiallyEmpty {
            reader.pageList.show((0..<pageCount).map {
                .init(sourceId: "sumi-journey", chapterId: chapter.id, index: $0,
                      image: pageImages[$0 + 1] ?? ($0 + 1 == deferredWidePage ? wideImage : image))
            }, of: chapter)
            reader.loadPageControllers(chapter: chapter)
            reader.fetchImages(of: 1...(deferredWidePage == nil ? pageCount : 2))
            reader.honbakoMove(toCanonicalPage: 1)
            for _ in 0..<5 {
                window.layoutIfNeeded(); reader.view.setNeedsLayout(); reader.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            let readyDeadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !reader.honbakoReadyForOpening, ContinuousClock.now < readyDeadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(reader.honbakoReadyForOpening)
        }
        let pager = try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
        let lifecycle = HonbakoAnimatedNavigationLifecycle()
        holding.onTurn = { lifecycle.began = true }
        return HonbakoAnimatedReaderContext(reader: reader, initialPager: pager, window: window, store: store, holding: holding, lifecycle: lifecycle)
    }
}

@MainActor
private struct HonbakoAnimatedReaderContext {
    let reader: ReaderPagedViewController
    let initialPager: UIPageViewController
    var pager: UIPageViewController {
        reader.children.compactMap { $0 as? UIPageViewController }.first ?? initialPager
    }
    let window: UIWindow
    let store: ReaderTemporaryPageStore
    let holding: PageScreenTestHost
    let lifecycle: HonbakoAnimatedNavigationLifecycle
    var customCurlIsTurning: Bool { (pager as? HonbakoPageCurlViewController)?.isTurning == true }
    func close() {
        window.isHidden = true
        window.rootViewController = nil
        Task { await store.removeAll() }
    }
}

@MainActor
private final class HonbakoAnimatedNavigationLifecycle {
    var began = false
}

@MainActor
private final class HonbakoAnimatedChapterLoadGate {
    private(set) var requestedChapterID: String?
    private var continuation: CheckedContinuation<[ChapterPage], Never>?

    func load(_ chapter: HonbakoKit.Chapter) async -> [ChapterPage] {
        await withCheckedContinuation { continuation in
            requestedChapterID = chapter.id
            self.continuation = continuation
        }
    }

    func finish(_ pages: [ChapterPage]) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: pages)
    }
}

@MainActor
private struct HonbakoReaderDefaults {
    private let saved: [(String, Any?)]

    init(_ values: [String: Any]) {
        let defaults = UserDefaults.standard
        saved = values.keys.map { ($0, defaults.object(forKey: $0)) }
        for (key, value) in values { defaults.set(value, forKey: key) }
    }

    func restore() {
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
    }
}
