@testable import Honbako
import HonbakoKit
import AsyncDisplayKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderResumeFailureTests {
    @Test("A saved failed page opens in place with retry controls in portrait and a full spread")
    func savedFailedPageRemainsAccessible() async throws {
        try await withReaderSettings {
            for size in [CGSize(width: 450, height: 800), CGSize(width: 1000, height: 700)] {
                let (reader, window, image) = try fixture(size: size)
                defer { window.isHidden = true; window.rootViewController = nil }
                let paged = try #require(reader.reader as? ReaderPagedViewController)
                try await wait { paged.honbakoOpeningImageFailed }
                #expect(paged.pageInFocus == 7)
                #expect(reader.pageInFocus == 7)
                #expect(!paged.honbakoReadyForOpening, "A retry surface cannot stand in for decoded artwork during a curl")
                try await wait { paged.openingStage == .ready }
                #expect(paged.openingStage == .ready)
                #expect(await reader.honbakoWaitForOpening())
                #expect(reader.honbakoOpeningFailureMessage == nil)
                #expect(reader.chapter.key == "saved-chapter")
                reader.honbakoDidOpenPreparedBook()
                #expect(reader.pageInFocus == 7)

                let failed = try #require(paged.pageViewControllers.first { $0.page?.index == 6 })
                failed.pageView?.setPageImage(image)
                try await wait { paged.honbakoReadyForOpening }
                #expect(paged.pageInFocus == 7, "A successful retry must not reset the bookmark to page one")
                paged.honbakoMove(toCanonicalPage: 3)
                try await wait { paged.honbakoReadyForOpening }
                #expect(paged.pageInFocus == 3, "A recovered book remains navigable")
                reader.abandonOpening()
            }
        }
    }

    @Test("Pending images and a previous chapter cannot satisfy saved-page recovery readiness")
    func requiresSelectedChapterAndTerminalSurface() async throws {
        try await withReaderSettings {
            let (reader, window, image) = try fixture(size: CGSize(width: 1000, height: 700))
            defer { window.isHidden = true; window.rootViewController = nil }
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            try await wait { paged.honbakoOpeningImageFailed }
            let chapter = try #require(paged.pageList.chapter)
            let pages = paged.pageList.pages
            paged.pageList.show(pages, of: .init(key: "another-chapter"))
            #expect(paged.openingStage != .ready, "An error left over from another chapter must not open this book")
            #expect(paged.openingStage == .waiting)
            paged.pageList.show(pages, of: chapter)
            let selected = try #require(paged.pageViewControllers.first { $0.page?.index == 6 }?.pageView)
            selected.setPageImage(nil)
            #expect(paged.openingStage != .ready, "A loaded partner cannot substitute for a selected page still loading")
            #expect(paged.openingStage != .waiting, "The actual selected page has its own mounted loading surface")
            #expect(await reader.honbakoWaitForOpening(imageWarmup: .zero),
                    "Once the warmup ends, a pending image must not strand a bookmark behind whole-book loading")
            selected.setPageImage(image)
            try await wait { paged.honbakoReadyForOpening }
            #expect(paged.openingStage == .ready)
            reader.abandonOpening()
        }
    }

    @Test("A vertical reader resumes its failed page instead of accepting a nearby decoded page")
    func verticalFailedPageRemainsAccessible() async throws {
        try await withReaderSettings {
            let (reader, window, _) = try fixture(size: CGSize(width: 450, height: 800), vertical: true)
            defer { window.isHidden = true; window.rootViewController = nil }
            let vertical = try #require(reader.reader as? StripViewController)
            try await wait({
                vertical.honbakoOpeningImageFailed && vertical.pageInFocus == 7 && vertical.openingStage == .ready
            }, diagnostics: { verticalDiagnostics(vertical) })
            let resumedPath = IndexPath(item: 7, section: 0)
            let frame = try #require(vertical.collectionNode.collectionViewLayout.layoutAttributesForItem(at: resumedPath)?.frame)
            #expect(abs(frame.minY - vertical.scrollView.contentOffset.y) <= 0.5,
                    "The actual viewport must align with page 7, not merely report its index")
            #expect(await reader.honbakoWaitForOpening())
            #expect(reader.honbakoOpeningFailureMessage == nil)
            #expect(reader.chapter.key == "saved-chapter")
            reader.honbakoDidOpenPreparedBook()
            #expect(reader.pageInFocus == 7)

            let earlier = try #require(vertical.collectionNode.nodeForItem(at: IndexPath(item: 6, section: 0))
                as? StripPageCell)
            let originalY = frame.minY
            let late = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 1400)).image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 400, height: 1400))
            }
            earlier.take(.picture(late))
            earlier.putOn()
            try await wait({
                guard let updated = vertical.collectionNode.collectionViewLayout.layoutAttributesForItem(at: resumedPath)?.frame
                else { return false }
                return updated.minY > originalY + 100
                    && abs(updated.minY - vertical.scrollView.contentOffset.y) <= 0.5
                    && vertical.pageInFocus == 7
            }, diagnostics: { verticalDiagnostics(vertical) })
            vertical.go(toPage: 9)
            vertical.collectionNode.collectionViewLayout.invalidateLayout()
            vertical.collectionNode.view.layoutIfNeeded()
            #expect(vertical.honbakoIsCanonicalPageVisible(9))
            #expect(vertical.pageInFocus == 9,
                    "An explicit move must release the initial bookmark hold")
            reader.abandonOpening()
        }
    }

    @Test("A chapter reload failure keeps one retry surface instead of adding an alert over it")
    func chapterFailureDoesNotOverlayAnotherError() async throws {
        try await withReaderSettings {
            let (reader, window, _) = try fixture(size: CGSize(width: 450, height: 800))
            defer { window.isHidden = true; window.rootViewController = nil }
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            try await wait { paged.openingStage == .ready }
            reader.honbakoDidOpenPreparedBook()
            paged.pageList.givesPages = { _ in [] }
            paged.open(reader.chapter, at: 7)
            try await wait { reader.pages.isEmpty }
            #expect(reader.presentedViewController == nil)
            #expect(reader.chapter.key == "saved-chapter")
            #expect(reader.honbakoOpeningFailureMessage == nil)
            reader.abandonOpening()
        }
    }

    @Test("A final saved page stays incomplete while failed or pending and becomes eligible only after its image arrives")
    func pendingFinalPageCannotCompleteChapter() async throws {
        try await withReaderSettings {
            let (reader, window, image) = try fixture(size: CGSize(width: 450, height: 800), startPage: 12, failedPage: 12)
            defer { window.isHidden = true; window.rootViewController = nil }
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            try await wait { paged.honbakoOpeningImageFailed }
            reader.honbakoDidOpenPreparedBook()
            #expect(reader.pageInFocus == 12)
            #expect(!reader.showsChapterEnd)
            let selected = try #require(paged.pageViewControllers.first { $0.page?.index == 11 }?.pageView)
            selected.setPageImage(nil)
            #expect(!paged.honbakoOpeningImageFailed)
            #expect(!reader.showsChapterEnd, "A pending bitmap must not complete the chapter after warmup")
            #expect(await reader.honbakoWaitForOpening(imageWarmup: .zero))
            selected.setPageImage(image)
            try await wait { reader.showsChapterEnd }
            #expect(reader.pageInFocus == 12)
            #expect(paged.showsChapterEnd)
            paged.honbakoMove(toCanonicalPage: 3)
            try await wait { paged.honbakoReadyForOpening }
            #expect(!reader.showsChapterEnd, "A decoded final page held offscreen cannot complete another position")
            reader.abandonOpening()
        }
    }

    @Test("An empty chapter response is retryable without replacing the selected chapter")
    func emptyMetadataCanRetry() async {
        let manga = HonbakoKit.Manga(sourceKey: "sumi-recovery-test", key: "empty-retry", title: "Empty retry fixture")
        let model = ChapterPages(source: nil, manga: manga)
        let chapter = HonbakoKit.Chapter(key: "saved-chapter")
        var attempts = 0
        model.givesPages = { selected in
            attempts += 1
            return attempts == 1 ? [] : [.init(sourceId: manga.sourceKey, chapterId: selected.key, index: 0)]
        }
        #expect(await model.open(chapter))
        #expect(model.pages.isEmpty)
        #expect(await model.open(chapter))
        #expect(attempts == 2)
        #expect(model.chapter?.key == chapter.key)
        #expect(model.pages.first?.chapterKey == chapter.key)
    }

    private func fixture(size: CGSize, vertical: Bool = false, startPage: Int = 7, failedPage: Int = 7) throws
        -> (ReaderViewController, UIWindow, UIImage) {
        let chapter = HonbakoKit.Chapter(key: "saved-chapter", chapterNumber: 1, language: "en")
        var manga = HonbakoKit.Manga(sourceKey: "sumi-recovery-test", key: UUID().uuidString, title: "Resume test")
        manga.chapters = [chapter]
        manga.viewer = vertical ? .webtoon : .leftToRight
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: startPage)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = container
        window.isHidden = false
        container.show(reader)
        window.layoutIfNeeded()
        reader.view.layoutIfNeeded()
        let model = try #require((reader.reader as? ReaderPagedViewController)?.pageList
            ?? (reader.reader as? StripViewController)?.pageList)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 800)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 800))
        }
        model.givesPages = { selected in
            (0..<12).map { index in
                .init(sourceId: manga.sourceKey, chapterId: selected.key, index: index, image: index + 1 == failedPage ? nil : image)
            }
        }
        return (reader, window, image)
    }

    private func verticalDiagnostics(_ reader: StripViewController) -> String {
        let visible = reader.collectionNode.visibleNodes.compactMap { $0 as? StripPageCell }
        let target = reader.collectionNode.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 7, section: 0))?.frame
        return "page=\(reader.pageInFocus), offsetY=\(reader.scrollView.contentOffset.y), target=\(String(describing: target)), "
            + "visible=\(visible.map { $0.page.index + 1 }), failed=\(visible.filter(\.honbakoImageLoadFailed).map { $0.page.index + 1 })"
    }

    private func wait(_ condition: () -> Bool, diagnostics: (() -> String)? = nil) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), "\(diagnostics?() ?? "Reader condition did not settle")")
    }

    private func withReaderSettings(_ run: () async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = original
        overrides["General.incognitoMode"] = true
        overrides["Reader.liveText"] = false
        overrides["Reader.verticalInfiniteScroll"] = false
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        try await run()
    }
}
