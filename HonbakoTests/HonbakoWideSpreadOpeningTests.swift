@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoWideSpreadOpeningTests {
    @Test("A remembered wide page that loads late reaches its spread, and the opening is not held for it")
    func lateWidePrintReachesItsSpread() async throws {
        try await withSettings(["HonbakoDebugPageImageDelay": 1.5]) {
            let chapter = HonbakoKit.Chapter(key: "wide-chapter", chapterNumber: 1, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: "sumi-wide-test", key: UUID().uuidString, title: "Wide test")
            manga.chapters = [chapter]
            manga.viewer = .leftToRight
            let key = ReaderPagedSplitStore.key(manga: manga, chapter: chapter)
            let wide = image(CGSize(width: 1200, height: 800))
            let narrow = image(CGSize(width: 400, height: 800))
            let pages: [ChapterPage] = (0..<6).map { index in
                .init(sourceId: manga.sourceKey, chapterId: chapter.key, index: index, image: index == 2 ? wide : narrow)
            }
            ReaderPagedWideStore.record(canonicalPage: 3, source: ReaderPagedSplitStore.source(of: pages[2]), wide: true, key: key)
            defer { ReaderPagedWideStore.clear(key: key) }

            let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 3)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: UIViewController())
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
            window.rootViewController = container
            container.view.frame = window.bounds
            if container.view.superview == nil { window.addSubview(container.view) }
            defer { window.rootViewController = nil }
            container.show(reader)
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            paged.pageList.givesPages = { _ in pages }

            func visibleHalves() -> [ReaderBookWideLeafViewController] {
                let visible: [UIViewController] = paged.pager?.viewControllers ?? []
                return visible.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
                    .compactMap { $0 as? ReaderBookWideLeafViewController }
            }
            try await wait { visibleHalves().count == 2 && paged.pageInFocus == 3 }
            let halves = visibleHalves()
            try await Task.sleep(for: .milliseconds(100))
            #expect(halves.allSatisfy { $0.imageView.image == nil })
            #expect(paged.openingStage != .waiting,
                    "A wide page's halves are its mounted loading surface; the opening must not wait out its deadline")

            try await wait { paged.honbakoReadyForOpening }
            #expect(halves.allSatisfy { $0.imageView.image === wide })
            #expect(await reader.honbakoWaitForOpening(imageWarmup: .seconds(5)))
            reader.abandonOpening()
        }
    }

    @Test("Opening mid-chapter, the reader has the pages just before its place, nearest first, for the book's leaves")
    func earlierPagesForTheLeaves() async throws {
        try await withSettings([:]) {
            let chapter = HonbakoKit.Chapter(key: "earlier-chapter", chapterNumber: 1, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: "sumi-earlier-test", key: UUID().uuidString, title: "Earlier test")
            manga.chapters = [chapter]
            manga.viewer = .leftToRight
            let pages: [ChapterPage] = (0..<8).map { index in
                .init(sourceId: manga.sourceKey, chapterId: chapter.key, index: index,
                      image: image(CGSize(width: 400 + 30 * index, height: 800)))
            }
            let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 7)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: UIViewController())
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
            window.rootViewController = container
            container.view.frame = window.bounds
            if container.view.superview == nil { window.addSubview(container.view) }
            defer { window.rootViewController = nil }
            container.show(reader)
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            paged.pageList.givesPages = { _ in pages }
            try await wait { paged.honbakoReadyForOpening }
            let first = try #require(paged.visibleActualPageRange(in: paged.pager?.viewControllers ?? [])?.lowerBound)
            #expect(first > 3, "The place is mid-chapter")
            let expected = min(ReaderPagedViewController.earlierPagesLoaded, first - 1)
            try await wait { paged.honbakoPagesBeforeSpread(limit: 8).count >= expected }
            let earlier = paged.honbakoPagesBeforeSpread(limit: 8)
            for (offset, print) in earlier.enumerated() {
                let page = first - 1 - offset
                guard page >= 2 else { break }
                let ratio = (400 + 30 * CGFloat(page - 1)) / 800
                #expect(abs(print.size.width / print.size.height - ratio) < 0.01, "Page \(page) at \(offset)")
            }
            #expect(paged.honbakoPagesBeforeSpread(limit: 1).count == 1)
            reader.abandonOpening()
        }
    }

    @Test("An opening waits only for earlier pages still on their way: not for one whose small print was kept, nor for one that failed",
          arguments: [true, false])
    func earlierPagesInHand(kept: Bool) async throws {
        try await withSettings(kept ? ["HonbakoDebugPageImageDelay": 4] : [:]) {
            let chapter = HonbakoKit.Chapter(key: "pending-chapter", chapterNumber: 1, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: "sumi-pending-test", key: UUID().uuidString, title: "Pending test")
            manga.chapters = [chapter]
            manga.viewer = .leftToRight
            let print = image(CGSize(width: 400, height: 800))
            let pages: [ChapterPage] = (0..<8).map { index in
                .init(sourceId: manga.sourceKey, chapterId: chapter.key, index: index, image: kept || index > 5 ? print : nil)
            }
            let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 7)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: UIViewController())
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
            window.rootViewController = container
            container.view.frame = window.bounds
            if container.view.superview == nil { window.addSubview(container.view) }
            defer { window.rootViewController = nil }
            container.show(reader)
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            paged.pageList.givesPages = { _ in pages }
            try await wait { paged.displayPageCount == 8 && paged.visibleActualPageRange(in: paged.pager?.viewControllers ?? []) == 7...8 }
            if kept {
                #expect(paged.honbakoEarlierPagesPending)
                paged.honbakoAdoptPassedPages([print, print, print])
                #expect(!paged.honbakoEarlierPagesPending)
                #expect(paged.honbakoPagesBeforeSpread(limit: 3).count == 3, "The leaves turned past show them")
            } else {
                try await wait { !paged.honbakoEarlierPagesPending }
                #expect(paged.entry(atDisplayPage: 6)?.leaf.honbakoImageLoadFailed == true)
            }
            reader.abandonOpening()
        }
    }

    @Test("A book tapped just as it closed takes the prints kept of its new place, not the ones read of the old")
    func printsOfTheOldPlace() async throws {
        try await withSettings([:]) {
            let chapter = HonbakoKit.Chapter(key: "kept-chapter", chapterNumber: 1, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: "sumi-kept-test", key: UUID().uuidString, title: "Kept test")
            manga.chapters = [chapter]
            manga.viewer = .leftToRight
            let print = image(CGSize(width: 400, height: 800)), old = image(CGSize(width: 500, height: 800))
            let pages: [ChapterPage] = (0..<8).map { index in
                .init(sourceId: manga.sourceKey, chapterId: chapter.key, index: index, image: index > 5 ? print : nil)
            }
            let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 7)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: UIViewController())
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
            window.rootViewController = container
            container.view.frame = window.bounds
            if container.view.superview == nil { window.addSubview(container.view) }
            defer { window.rootViewController = nil }
            container.show(reader)
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            paged.pageList.givesPages = { _ in pages }
            try await wait { paged.displayPageCount == 8 && reader.honbakoPlace?.page == 7 }

            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spreads-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = HonbakoLastSpreadStore(directory: directory)
            let key = HonbakoLastSpreadStore.key(for: manga)
            func keep(_ page: Int, earlier: UIImage) async {
                var facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: false, readingFraction: Double(page) / 8, pageCount: 8,
                    viewportWidth: 1000, viewportHeight: 700, paper: HonbakoLastSpreadStore.name(of: .white))
                facts.chapterKey = chapter.key
                facts.page = page
                store.keep(print, earlierPages: [earlier, earlier, earlier], facts: facts, for: key)
                await store.flush()
            }
            await keep(5, earlier: old)
            let read = try #require(await store.earlierPages(for: key))
            await HonbakoGridViewController.adoptPassedPages(read, for: reader, manga: manga, from: store)
            #expect(paged.passedPages[6] == nil, "Kept at another place than the reader opened at")

            await keep(7, earlier: print)
            await HonbakoGridViewController.adoptPassedPages(read, for: reader, manga: manga, from: store)
            for page in 4...6 { #expect(paged.passedPages[page]?.size.width == 400, "Page \(page)") }
            reader.abandonOpening()
        }
    }

    @Test("A neighbouring chapter is fetched once the pages an opening book lands on are in, not before")
    func neighboursComeAfterTheLanding() async throws {
        try await withSettings(["HonbakoDebugPageImageDelay": 0.7]) {
            let first = HonbakoKit.Chapter(key: "one", chapterNumber: 1, language: "en")
            let second = HonbakoKit.Chapter(key: "two", chapterNumber: 2, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: "sumi-neighbour-test", key: UUID().uuidString, title: "Neighbour test")
            manga.chapters = [second, first]
            manga.viewer = .leftToRight
            let print = image(CGSize(width: 400, height: 800))
            let source = manga.sourceKey
            let reader = ReaderViewController(source: nil, manga: manga, chapter: second, startPage: 1)
            reader.honbakoIsPreparingOpening = true
            let container = HonbakoDirectReaderController(content: UIViewController())
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 450, height: 800)
            window.rootViewController = container
            container.view.frame = window.bounds
            if container.view.superview == nil { window.addSubview(container.view) }
            defer { window.rootViewController = nil }
            container.show(reader)
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            var asked: [String] = []
            paged.pageList.givesPages = { chapter in
                asked.append(chapter.key)
                return (0..<12).map { .init(sourceId: source, chapterId: chapter.key, index: $0, image: print) }
            }
            try await wait { paged.displayPageCount == 12 }
            try #require(paged.previousChapter?.key == "one")
            #expect(asked == ["two"])
            #expect(await reader.honbakoWaitForOpening())
            #expect(paged.honbakoReadyForOpening)
            try await wait { asked == ["two", "one"] }
            reader.abandonOpening()
        }
    }

    private func image(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: size.width * 0.2, y: size.height * 0.2, width: size.width * 0.6, height: size.height * 0.1))
        }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), "Reader condition did not settle")
    }

    private func withSettings(_ values: [String: Any], _ run: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = original
        overrides["General.incognitoMode"] = true
        overrides["Reader.liveText"] = false
        overrides["Reader.splitWideImages"] = false
        overrides["Reader.pagedPageOffset"] = false
        values.forEach { overrides[$0.key] = $0.value }
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        try await run()
    }
}
