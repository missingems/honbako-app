@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderDirectionConsistencyTests {
    @Test("A saved reading direction controls both page navigation and the filmstrip on reopening")
    func readerAndScrubberAdvanceTogether() async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = original
        values["General.incognitoMode"] = true
        values["Reader.liveText"] = false
        values["Reader.pagedPageLayout"] = "auto"
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        for viewer in [Viewer.leftToRight, .rightToLeft] {
            for size in [CGSize(width: 420, height: 800), CGSize(width: 951, height: 669)] {
                let chapter = HonbakoKit.Chapter(key: "direction", chapterNumber: 1)
                let manga = HonbakoKit.Manga(sourceKey: "sumi-direction-test", key: "direction-\(viewer.rawValue)",
                    title: "Direction", chapters: [chapter], viewer: viewer)
                let rightToLeft = viewer == .leftToRight
                let direction = rightToLeft ? "rtl" : "ltr"
                values[ReadingMode.preferenceKey] = rightToLeft ? "ltr" : direction
                values[ReadingMode.preferenceKey(for: manga.identifier)] = rightToLeft ? direction : "default"
                defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
                let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 1)
                reader.honbakoIsPreparingOpening = true
                let container = HonbakoDirectReaderController(content: UIViewController())
                let window = UIWindow(frame: CGRect(origin: .zero, size: size))
                window.rootViewController = container; window.isHidden = false
                container.show(reader)
                defer { reader.honbakoIsPreparingOpening = true; window.isHidden = true; window.rootViewController = nil }
                let paged = try #require(reader.reader as? ReaderPagedViewController)
                let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { context in
                    UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
                }
                paged.pageList.givesPages = { selected in
                    (0..<8).map { ChapterPage(sourceId: manga.sourceKey, chapterId: selected.id, index: $0, image: image) }
                }
                paged.open(chapter, at: 1)
                let deadline = ContinuousClock.now.advanced(by: .seconds(6))
                while !paged.honbakoReadyForOpening, ContinuousClock.now < deadline {
                    window.layoutIfNeeded(); reader.view.layoutIfNeeded(); paged.view.layoutIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(paged.honbakoReadyForOpening)
                reader.honbakoDidOpenPreparedBook(); reader.showBars()
                window.layoutIfNeeded(); reader.view.layoutIfNeeded()
                let scrubber = try #require(descendants(window, type: HonbakoPageScrubber.self).first)
                #expect(reader.readingMode == (rightToLeft ? .rtl : .ltr))
                #expect(scrubber.isReversed == rightToLeft)
                #expect(scrubber.reversesThumbnailPages == rightToLeft)
                let pager = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
                let visible = try #require(pager.viewControllers?.first)
                let neighbor = try #require(rightToLeft
                    ? paged.pageViewController(pager, viewControllerBefore: visible)
                    : paged.pageViewController(pager, viewControllerAfter: visible))
                let landscape = size.width > size.height
                #expect(paged.displayPages(in: neighbor).first == (landscape ? 3 : 2))
                if let spread = visible as? ReaderBookSpreadViewController {
                    #expect(spread.leaves.compactMap { paged.displayPages(in: $0).first } == (rightToLeft ? [2, 1] : [1, 2]))
                }
                let strip = try #require(descendants(scrubber, type: UICollectionView.self).first)
                scrubber.layoutIfNeeded(); strip.layoutIfNeeded()
                let flow = try #require(strip.collectionViewLayout as? HonbakoFilmstripLayout)
                let first = scrubber.accessibilityValue
                scrubber.scrollViewWillBeginDragging(strip)
                strip.contentOffset.x += rightToLeft ? -flow.pitch : flow.pitch
                scrubber.scrollViewDidScroll(strip)
                let next = size.width > size.height ? "Pages 3–4 of 8" : "Page 2 of 8"
                #expect(scrubber.accessibilityValue == next,
                    "The matching swipe direction must preview later pages")
                scrubber.cancelPreview()
                #expect(scrubber.accessibilityValue == first, "Canceling preserves the actual page")
                #expect(paged.pageInFocus == 1)

                paged.honbakoMove(toCanonicalPage: 3)
                #expect(reader.currentPage == 3)
                let setting = ReadingMode.preferenceKey(for: manga.identifier)
                values[setting] = rightToLeft ? "ltr" : "rtl"
                defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
                NotificationCenter.default.post(name: .init(setting), object: nil)
                let changeDeadline = ContinuousClock.now.advanced(by: .seconds(3))
                while (scrubber.isReversed == rightToLeft || !paged.honbakoReadyForOpening),
                      ContinuousClock.now < changeDeadline {
                    window.layoutIfNeeded(); reader.view.layoutIfNeeded(); paged.view.layoutIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(scrubber.isReversed != rightToLeft)
                #expect(paged.pageInFocus == 3)
            }
        }
    }

    @Test("A full-reader scrub takes over an interrupted native turn without a late callback undoing its page")
    func scrubRecoversInterruptedNativeTurn() async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = original
        values["General.incognitoMode"] = true
        values["Reader.liveText"] = false
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        let chapter = HonbakoKit.Chapter(key: "interrupted", chapterNumber: 1)
        let manga = HonbakoKit.Manga(sourceKey: "sumi-direction-test", key: "interrupted",
            title: "Interrupted turn", chapters: [chapter], viewer: .rightToLeft)
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 1)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: UIViewController())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 420, height: 800))
        window.rootViewController = container; window.isHidden = false
        container.show(reader)
        defer { reader.honbakoIsPreparingOpening = true; window.isHidden = true; window.rootViewController = nil }
        let paged = try #require(reader.reader as? ReaderPagedViewController)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
        }
        paged.pageList.givesPages = { selected in
            (0..<8).map { ChapterPage(sourceId: manga.sourceKey, chapterId: selected.id, index: $0, image: image) }
        }
        paged.open(chapter, at: 1)
        let openingDeadline = ContinuousClock.now.advanced(by: .seconds(6))
        while !paged.honbakoReadyForOpening, ContinuousClock.now < openingDeadline {
            window.layoutIfNeeded(); reader.view.layoutIfNeeded(); paged.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(paged.honbakoReadyForOpening)
        reader.honbakoDidOpenPreparedBook(); reader.showBars(); window.layoutIfNeeded()
        let originalPager = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
        #expect(!(originalPager is HonbakoPageCurlViewController))
        let current = try #require(originalPager.viewControllers?.first)
        let next = try #require(paged.pageViewController(originalPager, viewControllerBefore: current))
        paged.pageViewController(originalPager, willTransitionTo: [next])
        reader.showBars()
        let scrubber = try #require(descendants(window, type: HonbakoPageScrubber.self).first)
        scrubber.accessibilityIncrement()
        let selectionDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        while paged.pageInFocus != 2, ContinuousClock.now < selectionDeadline {
            window.layoutIfNeeded(); reader.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        let committed = paged.pageInFocus
        #expect(committed == 2, "An explicit scrub must recover from an interrupted native page turn")
        let replacement = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
        let replaced = replacement !== originalPager
        #expect(replaced, "Discard the native pager's unfinished neighbor queue before selecting a page")
        paged.pageViewController(originalPager, didFinishAnimating: true,
            previousViewControllers: [current], transitionCompleted: false)
        let afterLateCallback = paged.pageInFocus
        #expect(afterLateCallback == 2, "The discarded pager cannot roll back the committed selection")
        scrubber.cancelPreview()
    }

    @Test("On a phone, showing or hiding the bars neither moves the paper nor cancels a slide, scrub or curl")
    func phoneBarsKeepTurnsAndFrame() async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = original
        values["General.incognitoMode"] = true
        values["Reader.liveText"] = false
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        for size in [CGSize(width: 393, height: 852), CGSize(width: 852, height: 393)] {
            let chapter = HonbakoKit.Chapter(key: "phone-bars", chapterNumber: 1)
            let manga = HonbakoKit.Manga(sourceKey: "sumi-direction-test", key: "phone-bars-\(Int(size.width))",
                title: "Phone bars", chapters: [chapter], viewer: .rightToLeft)
            let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 1)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: UIViewController())
            container.traitOverrides.userInterfaceIdiom = .phone
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = container; window.isHidden = false
            container.show(reader)
            defer { reader.honbakoIsPreparingOpening = true; window.isHidden = true; window.rootViewController = nil }
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { context in
                UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
            }
            paged.pageList.givesPages = { selected in
                (0..<8).map { ChapterPage(sourceId: manga.sourceKey, chapterId: selected.id, index: $0, image: image) }
            }
            func layout() { window.layoutIfNeeded(); reader.view.layoutIfNeeded(); paged.view.layoutIfNeeded() }
            paged.open(chapter, at: 1)
            let deadline = ContinuousClock.now.advanced(by: .seconds(6))
            while !paged.honbakoReadyForOpening, ContinuousClock.now < deadline {
                layout()
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(paged.honbakoReadyForOpening)
            #expect(HonbakoDisplayCanvas.avoidsDisplayCutout(in: paged.view))
            let pager = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
            let frame = pager.view.frame
            reader.honbakoDidOpenPreparedBook(); reader.showBars(); layout()
            #expect(!reader.barsHidden)
            #expect(paged.view.safeAreaInsets.top > 0, "The shown navigation bar reaches the reader's safe area")
            #expect(pager.view.frame == frame, "Showing the bars at opening leaves the paper in place")
            reader.tuckControlsAway(); layout()
            #expect(pager.view.frame == frame, "Hiding the bars leaves the paper in place")

            func toggleBarsMidTurn() throws {
                for show in [true, false, true] {
                    if show { reader.showBars() } else { reader.tuckControlsAway() }
                    layout()
                    #expect(paged.turning, "Bar visibility must not cancel the turn")
                    let current = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
                    #expect(current === pager, "Bar visibility must not rebuild the pager")
                    #expect(current.view.frame == frame, "Bar visibility must not resize the moving pager")
                }
            }

            if size.width < size.height {
                let current = try #require(pager.viewControllers?.first)
                let next = try #require(paged.pageViewController(pager, viewControllerBefore: current))
                paged.pageViewController(pager, willTransitionTo: [next])
                try toggleBarsMidTurn()
                pager.setViewControllers([next], direction: .reverse, animated: false)
                paged.pageViewController(pager, didFinishAnimating: true, previousViewControllers: [current],
                                         transitionCompleted: true)
                #expect(paged.pageInFocus == 2)
            }
            let journey = Task { await paged.honbakoAnimate(toCanonicalPage: 5) }
            let turnDeadline = ContinuousClock.now.advanced(by: .seconds(3))
            while !paged.turning, ContinuousClock.now < turnDeadline { try await Task.sleep(for: .milliseconds(5)) }
            #expect(paged.turning)
            try toggleBarsMidTurn()
            #expect(await journey.value, "The journey completes with the bars toggled during it")
            #expect(paged.pageInFocus == 5)
            layout()
            let settled = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
            #expect(settled.view.frame == frame)
        }
    }

    private func descendants<T: UIView>(_ view: UIView, type: T.Type) -> [T] {
        (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants($0, type: type) }
    }
}
