@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderEmbeddingTests {
    @Test("The full reader uses full-bleed actual pages and saves progress only after opening")
    func fullReaderWideOpening() async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = original
        overrides["General.incognitoMode"] = true
        overrides["Reader.liveText"] = false
        overrides["Reader.readingMode"] = "auto"
        overrides["Reader.pageSizing"] = "fill"
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        let chapter = HonbakoKit.Chapter(key: "embedding", chapterNumber: 1)
        var manga = HonbakoKit.Manga(sourceKey: "sumi-embedding-test", key: "book", title: "Embedded book")
        manga.viewer = .leftToRight
        manga.chapters = [chapter]
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 1)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: UIViewController())
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        window.rootViewController = container
        window.isHidden = false
        container.show(reader)
        let paged = reader.reader as? ReaderPagedViewController
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 900)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
        }
        paged?.pageList.givesPages = { selected in
            (0..<6).map { ChapterPage(sourceId: manga.sourceKey, chapterId: selected.id, index: $0, image: image) }
        }
        var failure: Error?
        do {
            let paged = try #require(paged)
            for _ in 0..<8 {
                window.setNeedsLayout(); window.layoutIfNeeded()
                reader.view.setNeedsLayout(); reader.view.layoutIfNeeded()
                paged.view.setNeedsLayout(); paged.view.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(30))
            }
            #expect(reader.view.bounds.width > reader.view.bounds.height)
            #expect(paged.view.frame == reader.view.bounds)
            let pager = try #require(paged.children.compactMap { $0 as? UIPageViewController }.first)
            #expect(pager.view.frame == HonbakoReaderPresentation.contentFrame(
                in: paged.view.bounds, safeAreaInsets: window.safeAreaInsets))
            #expect(pager.view.frame == paged.view.bounds)
            let spread = try #require(pager.viewControllers?.first as? ReaderBookSpreadViewController)
            #expect(spread.leaves[0] === paged.pageViewControllers[0])
            #expect(spread.leaves[1] === paged.pageViewControllers[1])
            #expect(paged.visibleActualPageRange(in: spread) == 1...2)
            #expect(!spread.leaves.contains { $0 is HonbakoIndexLeafViewController })
            #expect(reader.navigationController === container)
            #expect(container.children.first === reader)
            #expect(paged.honbakoReadyForOpening)
            #expect(paged.honbakoEffectivePageSizing == .fit)
            for case let leaf as ReaderPageViewController in spread.leaves {
                #expect(leaf.zoomView?.effectivePageSizing == .fit)
                #expect(leaf.zoomView?.zoomScale == 1)
            }
            reader.viewWillDisappear(false)
            #expect(reader.honbakoIsPreparingOpening)
            #expect(reader.honbakoPendingHistorySave == nil)
            reader.honbakoDidOpenPreparedBook()
            #expect(!reader.honbakoIsPreparingOpening)
            reader.honbakoDidOpenPreparedBook()
            #expect(reader.session.isPresent)
            #expect(reader.session.place?.pages.lowerBound == 1)
            reader.viewWillDisappear(false)
            #expect(!reader.session.isPresent, "Leaving the open book closes the sitting, with its save")
            await reader.honbakoPendingHistorySave?.value
        } catch { failure = error }
        window.isHidden = true
        window.rootViewController = nil
        await reader.honbakoPendingHistorySave?.value
        defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain)
        if let failure { throw failure }
    }
}
