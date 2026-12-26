@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPagedPageControllerContractTests {
    @Test("An image leaf hosts its page view in a fit-locked, non-zooming scroll view")
    func imageLeafStructure() throws {
        let leaf = PageLeafHost.makeLeaf()
        #expect(leaf.pageView == nil, "A leaf nobody has asked for has no page view")
        #expect(leaf.zoomView == nil, "The scroll view is made when the view loads")
        #expect(leaf.honbakoPageSizing == .fit)
        let host = PageLeafHost(leaf)
        defer { host.close() }
        let zoom = try #require(leaf.zoomView)
        #expect(zoom.superview === leaf.view)
        #expect(zoom.frame == leaf.view.bounds)
        #expect(zoom.autoresizingMask == [.flexibleWidth, .flexibleHeight])
        #expect(leaf.pageView != nil, "The page view is made with the leaf's own view")
        #expect(zoom.zoomView === leaf.pageView)
        #expect(leaf.pageView?.superview === zoom)
        #expect(zoom.pageSizingOverride == .fit)
        #expect(zoom.effectivePageSizing == .fit)
        #expect(!zoom.zoomEnabled, "Nothing loaded yet")
        #expect(!zoom.doubleTapEnabled)
        #expect(zoom.pinchGestureRecognizer?.isEnabled != true)
        #expect(zoom.minimumZoomScale == 1)
        #expect(zoom.maximumZoomScale == 1)
        #expect(leaf.page == nil)
        #expect(!leaf.isWideImage)
        #expect(!leaf.isInDoublePageController)
        #expect(leaf.bookBindingEdge == .none)
        guard case .page = leaf.type else { Issue.record("type is kept"); return }
    }

    @Test("A leaf makes its page view when its page is asked for, and reports what the page shows from then on")
    func pageViewIsMadeOnDemand() async throws {
        let leaf = PageLeafHost.makeLeaf()
        var changes = 0
        leaf.onReferenceContentChanged = { changes += 1 }
        leaf.clearPage()
        #expect(leaf.pageView == nil, "Clearing a leaf that never had a page makes nothing")
        #expect(!leaf.honbakoImageLoadFailed && !leaf.isWideImage)
        var loaded = false
        leaf.onLoaded = { _ in loaded = true }
        leaf.setPage(PageLeafHost.page(0))
        let made = try #require(leaf.pageView)
        #expect(leaf.loadPageView() === made, "Made once")
        #expect(await PagedFixture.poll { loaded })
        #expect(made.imageView.image != nil)
        #expect(changes > 0)
        let host = PageLeafHost(leaf)
        defer { host.close() }
        #expect(leaf.pageView === made, "The leaf's own view takes the page as it is")
        #expect(ReaderPageViewController(type: .blank, host: nil).loadPageView() == nil)
    }

    @Test("setPage loads once: the first page wins, zoom is enabled, and the wide callback reports false")
    func setPageIsOneShot() async throws {
        let leaf = PageLeafHost.makeLeaf()
        let host = PageLeafHost(leaf)
        defer { host.close() }
        var wideReports: [Bool] = []
        var aspectUpdates = 0
        leaf.onLoaded = { shape in
            wideReports.append(shape.isWide)
            if shape.isNewlyWide { aspectUpdates += 1 }
        }
        let first = PageLeafHost.page(0)
        leaf.setPage(first)
        #expect(leaf.page == first, "The page is recorded at once")
        #expect(leaf.zoomView?.zoomEnabled == false, "Zoom is off while the page loads")
        let second = PageLeafHost.page(1, image: PagedFixture.wideImage)
        leaf.setPage(second)
        #expect(await PagedFixture.poll { !wideReports.isEmpty })
        try await Task.sleep(for: .milliseconds(80))
        #expect(leaf.page == first, "A second setPage is ignored until the page is cleared")
        #expect(wideReports == [false])
        #expect(aspectUpdates == 0, "Only a page that turns out wide reports an aspect change")
        #expect(leaf.pageView?.imageView.image?.size == PagedFixture.pageImage.size)
        #expect(leaf.zoomView?.zoomEnabled == true, "A loaded page enables the scroll view (which still cannot zoom)")
        #expect(leaf.zoomView?.minimumZoomScale == 1)
        #expect(leaf.zoomView?.maximumZoomScale == 1, "A sized Fit page is locked at scale 1")
        #expect(!leaf.isWideImage)
        #expect(!leaf.honbakoImageLoadFailed)
    }

    @Test("A wide page reports an aspect change and true; the wide state survives releasing the image")
    func widePage() async throws {
        let leaf = PageLeafHost.makeLeaf()
        let host = PageLeafHost(leaf)
        defer { host.close() }
        var wideReports: [Bool] = []
        var aspectUpdates = 0
        leaf.onLoaded = { shape in
            wideReports.append(shape.isWide)
            if shape.isNewlyWide { aspectUpdates += 1 }
        }
        leaf.honbakoReleasePreloadedImage()
        #expect(wideReports.isEmpty, "Releasing before any page is a no-op")
        leaf.setPage(PageLeafHost.page(0, image: PagedFixture.wideImage))
        #expect(await PagedFixture.poll { !wideReports.isEmpty })
        #expect(wideReports == [true])
        #expect(aspectUpdates == 1)
        #expect(leaf.isWideImage)

        leaf.honbakoReleasePreloadedImage()
        #expect(leaf.page == nil)
        #expect(leaf.pageView?.imageView.image == nil)
        #expect(leaf.zoomView?.zoomEnabled == false)
        #expect(leaf.isWideImage, "The known aspect ratio is kept so a revisit groups the same way")

        leaf.setPage(PageLeafHost.page(0, image: PagedFixture.wideImage))
        #expect(await PagedFixture.poll { wideReports.count == 2 })
        #expect(wideReports == [true, true])
        #expect(aspectUpdates == 1)
    }

    @Test("clearPage forgets the page, its image and its aspect ratio, and accepts a new page")
    func clearPage() async throws {
        let leaf = PageLeafHost.makeLeaf()
        let host = PageLeafHost(leaf)
        defer { host.close() }
        var wideReports: [Bool] = []
        leaf.onLoaded = { wideReports.append($0.isWide) }
        leaf.setPage(PageLeafHost.page(0, image: PagedFixture.wideImage))
        #expect(await PagedFixture.poll { wideReports.count == 1 })
        leaf.clearPage()
        #expect(leaf.page == nil)
        #expect(leaf.pageView?.imageView.image == nil)
        #expect(leaf.zoomView?.zoomEnabled == false)
        #expect(!leaf.isWideImage)
        let next = PageLeafHost.page(3)
        leaf.setPage(next)
        #expect(await PagedFixture.poll { wideReports.count == 2 })
        #expect(leaf.page == next)
        #expect(wideReports == [true, false])
    }

    @Test("A page with nothing to load fails: zoom stays off and the failure is visible to the reader")
    func failedPage() async throws {
        let leaf = PageLeafHost.makeLeaf()
        let host = PageLeafHost(leaf)
        defer { host.close() }
        var wideReports: [Bool] = []
        leaf.onLoaded = { wideReports.append($0.isWide) }
        leaf.setPage(ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: "empty", index: 0))
        #expect(await PagedFixture.poll { !wideReports.isEmpty })
        #expect(wideReports == [false])
        #expect(leaf.honbakoImageLoadFailed)
        #expect(leaf.zoomView?.zoomEnabled == false)
        #expect(leaf.page != nil, "A failed page is kept for a retry")
        #expect(leaf.pageView?.honbakoRetryPage != nil, "The page view's retry reloads through the controller")
    }

    @Test("Inside a two-page spread the leaf never enables its own scroll view")
    func doublePageFlag() async throws {
        let leaf = PageLeafHost.makeLeaf()
        let host = PageLeafHost(leaf)
        defer { host.close() }
        var loaded = false
        leaf.onLoaded = { _ in loaded = true }
        leaf.isInDoublePageController = true
        leaf.setPage(PageLeafHost.page(0))
        #expect(await PagedFixture.poll { loaded })
        #expect(leaf.zoomView?.zoomEnabled == false)
        leaf.isInDoublePageController = false
        #expect(leaf.zoomView?.zoomEnabled == true, "Leaving restores the loaded state")
        leaf.isInDoublePageController = true
        #expect(leaf.zoomView?.zoomEnabled == false)
    }

    @Test("The leaf's page sizing is its scroll view's override")
    func sizingForwarding() throws {
        let leaf = PageLeafHost.makeLeaf()
        leaf.honbakoPageSizing = .fill
        let host = PageLeafHost(leaf)
        defer { host.close() }
        let zoom = try #require(leaf.zoomView)
        #expect(zoom.pageSizingOverride == .fill, "A value set before the view loads is applied when it does")
        #expect(zoom.effectivePageSizing == .fill)
        leaf.honbakoPageSizing = .fit
        #expect(zoom.pageSizingOverride == .fit)
        #expect(zoom.effectivePageSizing == .fit)
        leaf.honbakoPageSizing = nil
        #expect(zoom.pageSizingOverride == nil)
    }

    @Test("An image leaf is plain paper: the paper colour, no gradient, and a page-shaped mask")
    func paperSurface() async throws {
        let leaf = PageLeafHost.makeLeaf()
        let host = PageLeafHost(leaf)
        defer { host.close() }
        var loaded = false
        leaf.onLoaded = { _ in loaded = true }
        leaf.setPage(PageLeafHost.page(0))
        #expect(await PagedFixture.poll { loaded })
        host.layout()
        #expect(leaf.view.backgroundColor == HonbakoPaperSurface.backgroundColor)
        #expect(!(leaf.view.layer.sublayers ?? []).contains { $0 is CAGradientLayer })
        NotificationCenter.default.post(name: .init("Reader.backgroundColor"), object: nil)
        #expect(leaf.view.backgroundColor == HonbakoPaperSurface.backgroundColor, "The reader background setting has no effect")
        #expect(!(leaf.view.layer.sublayers ?? []).contains { $0 is CAGradientLayer })

        let mask = try #require(leaf.view.layer.mask as? CAShapeLayer)
        #expect(mask.frame == leaf.view.bounds)
        #expect(mask.path == ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: .none))
        #expect(leaf.view.layer.shadowOpacity == 0)
        leaf.bookBindingEdge = .left
        #expect(mask.path == ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: .left))
        leaf.bookBindingEdge = .none
        #expect(mask.path == ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: .none))
        #expect(leaf.view.layer.shadowPath == nil)
    }
}

@MainActor
@Suite(.serialized)
struct HonbakoPagedZoomViewContractTests {
    @Test("A new zoom view has no indicators, no inset adjustment, no pinch, no double tap and limits 1...1")
    func defaults() {
        let zoom = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        #expect(zoom.delegate === zoom)
        #expect(zoom.maximumZoomScale == 1, "Item 21: no zoom range even before a page is sized")
        #expect(zoom.minimumZoomScale == 1)
        #expect(!zoom.showsVerticalScrollIndicator)
        #expect(!zoom.showsHorizontalScrollIndicator)
        #expect(zoom.contentInsetAdjustmentBehavior == .never)
        #expect(!zoom.insetsLayoutMarginsFromSafeArea)
        #expect(zoom.zoomEnabled)
        #expect(zoom.isScrollEnabled)
        #expect(zoom.pinchGestureRecognizer?.isEnabled != true)
        #expect(!zoom.bouncesZoom)
        #expect(!zoom.doubleTapEnabled)
        zoom.doubleTapEnabled = true
        #expect(!zoom.doubleTapEnabled, "Double tap to zoom cannot be turned on")
        #expect(zoom.pageSizingOverride == nil)
        #expect(zoom.baselineZoomScale == 1)
        #expect(zoom.zoomView == nil)
        #expect(zoom.viewForZooming(in: zoom) == nil)
    }

    @Test("Setting the zoom view makes it interactive and adds no double-tap recognizer")
    func zoomViewRecognizer() {
        let zoom = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let content = UIView(frame: zoom.bounds)
        content.isUserInteractionEnabled = false
        zoom.zoomView = content
        #expect(content.isUserInteractionEnabled)
        #expect(!(content.gestureRecognizers ?? []).contains { $0 is UITapGestureRecognizer })
        #expect(!(zoom.gestureRecognizers ?? []).contains { ($0 as? UITapGestureRecognizer)?.numberOfTapsRequired == 2 })
        #expect(zoom.viewForZooming(in: zoom) === content)
    }

    @Test("zoomEnabled turns scrolling and the pan recognizer on and off together")
    func zoomEnabled() {
        let zoom = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        zoom.zoomEnabled = false
        #expect(!zoom.isScrollEnabled)
        #expect(!zoom.panGestureRecognizer.isEnabled)
        zoom.zoomEnabled = true
        #expect(zoom.isScrollEnabled)
        #expect(zoom.panGestureRecognizer.isEnabled)
    }

    @Test("Fit: scale 1, both limits 1, the content centred with insets, and sideways pans go to the pager")
    func fit() {
        let rig = ZoomRig(sizing: .fit, content: CGSize(width: 200, height: 300),
                          page: CGRect(x: 0, y: 0, width: 200, height: 300))
        #expect(rig.zoom.effectivePageSizing == .fit)
        #expect(rig.zoom.baselineZoomScale == 1)
        #expect(rig.zoom.zoomScale == 1)
        #expect(rig.zoom.minimumZoomScale == 1)
        #expect(rig.zoom.maximumZoomScale == 1)
        #expect(rig.zoom.contentInset == UIEdgeInsets(top: 150, left: 100, bottom: 150, right: 100))
        #expect(!rig.zoom.isDirectionalLockEnabled)
        #expect(!rig.zoom.permitsPagePan(velocity: CGPoint(x: 300, y: 10)), "No sideways range: the pager pans")
        #expect(rig.zoom.permitsPagePan(velocity: CGPoint(x: 10, y: 300)), "Vertical pans always belong to the page")
    }

    @Test("A fitted page never moves within its paper; one magnified by a double tap does, until it is whole again")
    func fittedPageStaysPut() {
        let rig = ZoomRig(sizing: .fit, content: CGSize(width: 400, height: 600),
                          page: CGRect(x: 10, y: 0, width: 380, height: 600))
        #expect(!rig.zoom.bounces)
        for offset in [CGPoint(x: 67, y: 0), CGPoint(x: -40, y: 25), CGPoint(x: 0, y: 90)] {
            rig.zoom.contentOffset = offset
            #expect(rig.zoom.contentOffset == .zero)
        }
        rig.zoom.toggleReadingZoom(at: CGPoint(x: 200, y: 300))
        rig.zoom.layer.removeAllAnimations()
        #expect(rig.zoom.isReadingZoomed)
        #expect(rig.zoom.bounces)
        rig.zoom.contentOffset = CGPoint(x: 67, y: 40)
        #expect(rig.zoom.contentOffset == CGPoint(x: 67, y: 40), "A magnified page pans")
        rig.zoom.endReadingZoom(animated: false)
        rig.zoom.contentOffset = CGPoint(x: 67, y: 40)
        #expect(rig.zoom.contentOffset == .zero)
        #expect(!rig.zoom.bounces)
    }

    @Test("A pinch grows the page with the fingers, the spot between them staying there, no further than the limit and never below whole")
    func pinchFollowsTheFingers() {
        let rig = ZoomRig(sizing: .fit, content: CGSize(width: 400, height: 600), page: CGRect(x: 10, y: 0, width: 380, height: 600))
        let host = rig.host, zoom = rig.zoom, fingers = CGPoint(x: 150, y: 350)
        #expect(zoom.beginPinchZoom(spread: 1.03, at: fingers))
        #expect(zoom.zoomScale == 1, "Taking hold of the page moves nothing")
        #expect(zoom.contentOffset == .zero)
        for spread in stride(from: 1.03, through: 3, by: 0.05) {
            zoom.movePinchZoom(spread: spread, at: fingers)
            let under = zoom.zoomView!.convert(fingers, from: host)
            #expect(abs(under.x - 150) < 0.5 && abs(under.y - 350) < 0.5, "The page slid under the fingers at \(spread)")
            #expect(abs(zoom.zoomScale - spread / 1.03) < 0.001)
        }
        #expect(zoom.pinchGestureRecognizer?.isEnabled != true, "The scroll view's own pinch stays off")
        zoom.movePinchZoom(spread: 9, at: fingers)
        #expect(zoom.zoomScale == ZoomableScrollView.pinchZoomLimit)
        zoom.movePinchZoom(spread: 0.4, at: fingers)
        #expect(zoom.zoomScale == 1)
        #expect(zoom.contentOffset == .zero, "Whole, it lies where it lay")
        zoom.movePinchZoom(spread: 2.06, at: fingers)
        zoom.endPinchZoom()
        #expect(zoom.isReadingZoomed && abs(zoom.zoomScale - 2) < 0.001, "It stays as large as the fingers left it")
        zoom.contentOffset = CGPoint(x: 67, y: 40)
        #expect(zoom.contentOffset == CGPoint(x: 67, y: 40), "and one finger moves it")
    }

    @Test("A finger that lifts out of a pinch, or lands again, moves nothing")
    func pinchKeepsStillAsFingersComeAndGo() {
        let rig = ZoomRig(sizing: .fit, content: CGSize(width: 400, height: 600), page: CGRect(x: 0, y: 0, width: 400, height: 600))
        let zoom = rig.zoom
        zoom.beginPinchZoom(spread: 1, at: CGPoint(x: 200, y: 300))
        zoom.movePinchZoom(spread: 2, at: CGPoint(x: 200, y: 300))
        let offset = zoom.contentOffset
        zoom.movePinchZoom(spread: 2, at: CGPoint(x: 80, y: 120), touches: 1)
        #expect(zoom.contentOffset == offset && zoom.zoomScale == 2)
        zoom.movePinchZoom(spread: 2, at: CGPoint(x: 90, y: 110), touches: 1)
        #expect(zoom.contentOffset == CGPoint(x: offset.x - 10, y: offset.y + 10), "The finger left takes the page with it")
        zoom.movePinchZoom(spread: 2, at: CGPoint(x: 200, y: 300))
        #expect(zoom.contentOffset == CGPoint(x: offset.x - 10, y: offset.y + 10) && zoom.zoomScale == 2)
    }

    @Test("Let go near whole, a pinched page settles to whole and is again as it was")
    func pinchSettlesToWhole() async throws {
        for spread in [1.004, 1.05] {
            let rig = ZoomRig(sizing: .fit, content: CGSize(width: 400, height: 600), page: CGRect(x: 0, y: 0, width: 400, height: 600))
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
            window.addSubview(rig.host)
            window.isHidden = false
            defer { window.isHidden = true }
            let zoom = rig.zoom
            zoom.zoomEnabled = false
            #expect(!zoom.panGestureRecognizer.isEnabled)
            zoom.beginPinchZoom(spread: 1, at: CGPoint(x: 50, y: 60))
            zoom.movePinchZoom(spread: spread, at: CGPoint(x: 50, y: 60))
            zoom.endPinchZoom()
            #expect(!zoom.isPinchZooming)
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while zoom.maximumZoomScale != 1 || zoom.isZoomGliding, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(zoom.zoomScale == 1 && zoom.maximumZoomScale == 1 && zoom.contentOffset == .zero)
            #expect(!zoom.bounces && !zoom.isScrollEnabled && !zoom.panGestureRecognizer.isEnabled, "A page of a spread takes no pan of its own")
        }
    }

    @Test("A page given a new size lets go of the fingers; one with no page can't be pinched")
    func pinchLetsGo() {
        let rig = ZoomRig(sizing: .fit, content: CGSize(width: 400, height: 600), page: CGRect(x: 0, y: 0, width: 400, height: 600))
        let zoom = rig.zoom
        zoom.beginPinchZoom(spread: 1, at: CGPoint(x: 200, y: 300))
        zoom.movePinchZoom(spread: 2, at: CGPoint(x: 200, y: 300))
        zoom.frame.size = CGSize(width: 300, height: 600)
        zoom.layoutIfNeeded()
        #expect(!zoom.isPinchZooming && !zoom.isReadingZoomed)
        zoom.movePinchZoom(spread: 3, at: CGPoint(x: 200, y: 300))
        #expect(zoom.zoomScale == zoom.baselineZoomScale)
        let bare = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        #expect(!bare.beginPinchZoom(spread: 1, at: .zero))
    }

    @Test("Fill Width: the page width fills the viewport, the scale is locked there, sideways pans go to the pager")
    func fill() {
        let rig = ZoomRig(sizing: .fill, content: CGSize(width: 400, height: 600),
                          page: CGRect(x: 100, y: 0, width: 200, height: 600))
        #expect(rig.zoom.effectivePageSizing == .fill)
        #expect(rig.zoom.baselineZoomScale == 2, "Viewport width 400 over page width 200")
        #expect(abs(rig.zoom.zoomScale - 2) < 0.001)
        #expect(rig.zoom.minimumZoomScale == 2)
        #expect(rig.zoom.maximumZoomScale == 2)
        #expect(rig.zoom.isDirectionalLockEnabled)
        #expect(!rig.zoom.permitsPagePan(velocity: CGPoint(x: 300, y: 10)))
        #expect(rig.zoom.permitsPagePan(velocity: CGPoint(x: 10, y: 300)))
    }

    @Test("Without a page frame there is nothing to size")
    func noPageFrame() {
        let zoom = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        zoom.pageSizingOverride = .fill
        zoom.zoomView = UIView(frame: zoom.bounds)
        zoom.updatePageSizing(resetZoom: true)
        #expect(zoom.baselineZoomScale == 1)
        #expect(zoom.zoomScale == 1)
        zoom.pageContentFrame = { nil }
        zoom.updatePageSizing(resetZoom: true)
        #expect(zoom.baselineZoomScale == 1)
    }

    @Test("An override wins over the saved page sizing and its change notification; without one the setting applies")
    func overrideWinsOverSetting() async {
        await PagedFixture.withOverrides(["Reader.pageSizing": ReaderPageSizing.fill.rawValue]) {
            let overridden = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
            #expect(overridden.effectivePageSizing == .fill, "A new view starts from the saved setting")
            overridden.pageSizingOverride = .fit
            #expect(overridden.effectivePageSizing == .fit)
            NotificationCenter.default.post(name: .init(Choices.pageSizing.key), object: nil)
            #expect(overridden.effectivePageSizing == .fit)

            let plain = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
            plain.pageSizingOverride = .fit
            plain.pageSizingOverride = nil
            #expect(plain.effectivePageSizing == .fill, "Clearing the override returns to the setting")
        }
        await PagedFixture.withOverrides(["Reader.pageSizing": ReaderPageSizing.fit.rawValue]) {
            let plain = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
            #expect(plain.effectivePageSizing == .fit)
        }
    }
}

@MainActor
final class PageLeafHost {
    static let store = ReaderTemporaryPageStore()
    let window: UIWindow
    let controller: UIViewController

    init(_ controller: UIViewController, size: CGSize = CGSize(width: 400, height: 600)) {
        self.controller = controller
        window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.isHidden = false
        layout()
    }

    static func makeLeaf() -> ReaderPageViewController {
        ReaderPageViewController(type: .page, host: nil, temporaryPageStore: store)
    }

    static func page(_ index: Int, image: UIImage = PagedFixture.pageImage) -> ChapterPage {
        ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: "leaf-chapter", index: index, image: image)
    }

    func layout() {
        window.layoutIfNeeded()
        controller.view.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }
}

@MainActor
struct ZoomRig {
    let zoom: ZoomableScrollView
    let host: UIView

    init(sizing: ReaderPageSizing, viewport: CGSize = CGSize(width: 400, height: 600), content: CGSize, page: CGRect) {
        zoom = ZoomableScrollView(frame: CGRect(origin: .zero, size: viewport))
        host = UIView(frame: zoom.frame)
        host.addSubview(zoom)
        zoom.pageSizingOverride = sizing
        let view = UIView(frame: CGRect(origin: .zero, size: content))
        zoom.addSubview(view)
        zoom.contentSize = content
        zoom.zoomView = view
        zoom.pageContentFrame = { page }
        zoom.updatePageSizing(resetZoom: true)
        zoom.layoutIfNeeded()
    }
}
