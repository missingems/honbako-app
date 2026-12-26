@testable import Honbako
import HonbakoKit
import Testing
import UIKit
import VisionKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderRestrictionsTests {
    @Test("Image load settings cannot re-enable pinch or double-tap zoom; Fill keeps vertical reading")
    func zoomRemainsLocked() {
        let scroll = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        let content = UIView(frame: scroll.bounds)
        scroll.addSubview(content)
        scroll.zoomView = content
        scroll.pageContentFrame = { CGRect(x: 100, y: 0, width: 200, height: 800) }
        scroll.zoomEnabled = true
        scroll.doubleTapEnabled = true
        scroll.applyPageSizing(.fit, resetZoom: true)
        #expect(scroll.pinchGestureRecognizer?.isEnabled != true)
        #expect(!scroll.doubleTapEnabled)
        #expect(!scroll.bouncesZoom)
        #expect(scroll.minimumZoomScale == scroll.maximumZoomScale)
        scroll.setZoomScale(3, animated: false)
        #expect(scroll.zoomScale == 1, "The locked limits hold any scale change")

        scroll.applyPageSizing(.fill, resetZoom: true)
        #expect(scroll.isScrollEnabled)
        #expect(scroll.panGestureRecognizer.isEnabled)
        #expect(scroll.alwaysBounceVertical)
        #expect(scroll.minimumZoomScale == scroll.maximumZoomScale)
        #expect(!scroll.permitsPagePan(velocity: CGPoint(x: 100, y: 0)))
        #expect(scroll.permitsPagePan(velocity: CGPoint(x: 0, y: 100)))
        scroll.zoomEnabled = false
        scroll.zoomEnabled = true
        scroll.doubleTapEnabled = true
        #expect(scroll.pinchGestureRecognizer?.isEnabled != true)
        #expect(!scroll.doubleTapEnabled)
    }

    @Test("Persisted text and dictionary preferences cannot add page hold actions")
    func pageHoldActionsStayDisabled() async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = original
        overrides["General.incognitoMode"] = true
        overrides["Reader.liveText"] = true
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }

        let chapter = HonbakoKit.Chapter(key: "restrictions")
        let manga = HonbakoKit.Manga(sourceKey: "sumi-restrictions-test", key: "book", title: "Restricted reader")
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 1)
        reader.honbakoIsPreparingOpening = true
        reader.loadViewIfNeeded()
        let holds = (reader.view.gestureRecognizers ?? []).filter { $0 is UILongPressGestureRecognizer }
        #expect(holds.count == 1 && holds.first === reader.controls.zoomHold)
        let paged = try #require(reader.reader as? ReaderPagedViewController)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        paged.pageList.show((0..<2).map {
            .init(sourceId: manga.sourceKey, chapterId: chapter.id, index: $0, image: image)
        }, of: chapter)
        paged.loadPageControllers(chapter: chapter)
        paged.fetchImages(of: 1...2)
        for page in paged.pageViewControllers where page.pageView != nil {
            let imageView = try #require(page.pageView?.imageView)
            #expect(!imageView.interactions.contains { $0 is UIContextMenuInteraction || $0 is ImageAnalysisInteraction })
            #expect(!(imageView.gestureRecognizers ?? []).contains { $0 is UILongPressGestureRecognizer })
        }
        let first = try #require(paged.pageViewControllers.first { $0.pageView != nil })
        let wide = ReaderBookWideLeafViewController(canonicalController: first, side: .left)
        wide.loadViewIfNeeded()
        #expect(!wide.imageView.interactions.contains { $0 is UIContextMenuInteraction || $0 is ImageAnalysisInteraction })
        #expect(!(wide.imageView.gestureRecognizers ?? []).contains { $0 is UILongPressGestureRecognizer })
    }
}
