@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
struct HonbakoBookPinchRoutingTests {
    @Test("A presented reader observes both page and native-bar touches at the window and removes that gesture on dismissal")
    func windowGestureLifetime() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let presenter = UIViewController()
        window.rootViewController = presenter
        window.windowLevel = .alert + 1
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        let content = UIViewController()
        let navigation = HonbakoDirectReaderController(content: content)
        navigation.modalPresentationStyle = .overFullScreen
        let transition = HonbakoBookTransition(coverImage: nil, readerSurface: { content.view },
            paired: { false }, sourceView: { nil })
        navigation.bookTransition = transition
        transition.install(on: navigation)
        let pinch = try #require(transition.pinch)
        #expect(pinch.view === navigation.view, "A staged reader must not intercept another window")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            presenter.present(navigation, animated: false) { continuation.resume() }
        }
        #expect(pinch.view === window, "The app window also contains an adaptively hosted native toolbar")
        #expect(window.gestureRecognizers?.contains { $0 === pinch } == true)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            navigation.dismiss(animated: false) { continuation.resume() }
        }
        #expect(pinch.view == nil)
        #expect(window.gestureRecognizers?.contains { $0 === pinch } != true)
        #expect(navigation.bookTransition == nil)
    }

    @Test("Book pinch owns two touches while native page and vertical pans keep one-finger scrolling")
    func touchOwnership() throws {
        let content = UIViewController()
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        content.view.addSubview(scroll)
        let nested = UIScrollView(frame: scroll.bounds)
        scroll.addSubview(nested)
        let navigation = HonbakoDirectReaderController(content: content)
        let transition = HonbakoBookTransition(coverImage: nil, readerSurface: { scroll },
            paired: { false }, sourceView: { nil })
        transition.install(on: navigation)
        let pinch = try #require(transition.pinch)
        let edge = try #require(transition.edgeSwipe)
        #expect(pinch.cancelsTouchesInView, "A recognized pinch cancels any reader button tracking")
        #expect(!pinch.delaysTouchesBegan, "One-finger reader controls stay immediate")
        #expect(scroll.panGestureRecognizer.maximumNumberOfTouches == 1)
        #expect(nested.panGestureRecognizer.maximumNumberOfTouches == 1)
        #expect(scroll.panGestureRecognizer.isEnabled)
        #expect(transition.gestureRecognizer(pinch, shouldRecognizeSimultaneouslyWith: scroll.panGestureRecognizer),
                "A one-page finger cannot prevent the window's two-touch pinch from starting")
        #expect(transition.gestureRecognizer(scroll.panGestureRecognizer, shouldRecognizeSimultaneouslyWith: pinch))
        #expect(transition.gestureRecognizer(edge, shouldRecognizeSimultaneouslyWith: scroll.panGestureRecognizer))
    }

    @Test("An active book pinch suspends owned page and toolbar pans and restores only their prior enabled states")
    func ownedPansSuspendAndRestore() {
        let window = UIWindow()
        let page = UIScrollView()
        let toolbarHost = UIView()
        let toolbar = UIView()
        let strip = UIScrollView()
        window.addSubview(page)
        window.addSubview(toolbarHost)
        toolbarHost.addSubview(toolbar)
        toolbar.addSubview(strip)
        let hostPan = UIPanGestureRecognizer()
        toolbarHost.addGestureRecognizer(hostPan)
        let disabledPan = UIPanGestureRecognizer()
        disabledPan.isEnabled = false
        toolbar.addGestureRecognizer(disabledPan)
        let edge = UIScreenEdgePanGestureRecognizer()
        page.addGestureRecognizer(edge)
        let systemPan = UIPanGestureRecognizer()
        window.addGestureRecognizer(systemPan)
        let suspension = HonbakoBookPanSuspension()
        suspension.suspend(in: [page, toolbar], includingAncestorsOf: [toolbar], excluding: edge)
        #expect(!page.panGestureRecognizer.isEnabled)
        #expect(!strip.panGestureRecognizer.isEnabled)
        #expect(!hostPan.isEnabled)
        #expect(!disabledPan.isEnabled)
        #expect(edge.isEnabled)
        #expect(systemPan.isEnabled, "Window and system gestures are never suspended")
        suspension.suspend(in: [page, toolbar], includingAncestorsOf: [toolbar], excluding: edge)
        suspension.restore()
        #expect(page.panGestureRecognizer.isEnabled)
        #expect(strip.panGestureRecognizer.isEnabled)
        #expect(hostPan.isEnabled)
        #expect(!disabledPan.isEnabled)
        suspension.restore()
        #expect(!disabledPan.isEnabled)
    }

    @Test("Interrupting a native portrait turn restores the settled page and ignores its late completion")
    func interruptedNativeTurnCannotCommitAfterCloseBegins() async throws {
        let temporaryPages = ReaderTemporaryPageStore()
        defer { Task { await temporaryPages.removeAll() } }
        let chapter = HonbakoKit.Chapter(key: "pinch-interruption")
        let manga = HonbakoKit.Manga(sourceKey: "sumi-pinch-test", key: "book", title: "Pinch")
        let reader = ReaderPagedViewController(source: nil, manga: manga, temporaryPageStore: temporaryPages)
        reader.chapter = chapter
        reader.loadViewIfNeeded()
        reader.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        reader.view.layoutIfNeeded()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600)).image { output in
            UIColor.white.setFill()
            output.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        reader.pageList.show((0..<3).map {
            .init(sourceId: manga.sourceKey, chapterId: chapter.id, index: $0, image: image)
        }, of: chapter)
        reader.loadPageControllers(chapter: chapter)
        reader.fetchImages(of: 1...3)
        reader.move(toPage: 1, animated: false)
        let original = try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
        #expect(original.transitionStyle == .scroll)
        let second = try #require(reader.pageViewControllers.filter { controller in
            if case .page = controller.type { return true }
            return false
        }.dropFirst().first)
        reader.pageViewController(original, willTransitionTo: [second])
        original.setViewControllers([second], direction: .forward, animated: false)
        reader.stopMoving()
        let settled = try #require(reader.children.compactMap { $0 as? UIPageViewController }.first)
        #expect(settled !== original)
        #expect(reader.currentPage == 1)
        reader.pageViewController(original, didFinishAnimating: true, previousViewControllers: [], transitionCompleted: true)
        #expect(reader.currentPage == 1, "An abandoned native slide cannot land a different page while the book is closing")
        let pans = settled.view.subviews.compactMap { $0 as? UIScrollView }.map(\.panGestureRecognizer)
        #expect(!pans.isEmpty)
        #expect(pans.allSatisfy { $0.maximumNumberOfTouches == 1 })
    }

    @Test("Fingers that spread zoom the page, closing in brings it back to whole, and only the next pinch closes the book")
    func pinchZoomsAndComesBack() async throws {
        try await PagedFixture.withOverrides(["General.incognitoMode": true, "Reader.liveText": false, "Reader.splitWideImages": false]) {
            let files = try WebtoonFixture.imageFiles(3)
            defer { files.forEach { $0.erase() } }
            let chapter = HonbakoKit.Chapter(key: "pinch-zoom-\(UUID().uuidString)", chapterNumber: 1, language: "en")
            var manga = HonbakoKit.Manga(sourceKey: "pinch-zoom", key: UUID().uuidString, title: "Pinched")
            manga.chapters = [chapter]
            manga.viewer = .leftToRight
            let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 2)
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                .first { $0.activationState == .foregroundActive })
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
            let owner = HonbakoDirectReaderController(content: reader)
            window.rootViewController = owner
            window.isHidden = false
            defer { window.isHidden = true; window.rootViewController = nil }
            window.layoutIfNeeded()
            let paged = try #require(reader.reader as? ReaderPagedViewController)
            paged.pageList.givesPages = { chapter in
                files.enumerated().map { ChapterPage(sourceId: "pinch-zoom", chapterId: chapter.key, index: $0, imageURL: $1.absoluteString) }
            }
            func wait(_ condition: () -> Bool) async throws {
                let deadline = ContinuousClock.now.advanced(by: .seconds(6))
                while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
                try #require(condition())
            }
            try await wait { reader.totalPages == 3 && reader.currentPage == 2 && paged.honbakoReadyForOpening }
            reader.honbakoIsPreparingOpening = false
            let zoom = try #require(paged.zoomTarget as? ZoomableScrollView)
            try await wait { zoom.canReadingZoom && paged.isStill && reader.acceptsReaderInput }

            let transition = HonbakoBookTransition(coverImage: nil, readerSurface: { paged.view }, paired: { false }, sourceView: { nil })
            owner.bookTransition = transition
            transition.install(on: owner)
            let fingers = FakePinch(at: CGPoint(x: 195, y: 420))
            func pinch(_ steps: [CGFloat]) {
                for (index, scale) in steps.enumerated() { fingers.send(index == 0 ? .began : .changed, scale: scale, to: transition) }
                fingers.send(.ended, scale: steps.last ?? 1, to: transition)
            }
            var isOpen: Bool { owner.bookTransition === transition }
            let pans = { paged.view.descendantPans.filter(\.isEnabled).count }
            let before = pans()

            pinch([1.01, 1.02])
            #expect(!paged.isZoomedIn && isOpen)

            fingers.send(.began, scale: 1.02, to: transition)
            fingers.send(.changed, scale: 1.05, to: transition)
            #expect(pans() < before, "The fingers turn no page")
            fingers.send(.changed, scale: 2.1, to: transition)
            #expect(abs(zoom.zoomScale / zoom.baselineZoomScale - 2) < 0.01)
            fingers.send(.ended, scale: 2.1, to: transition)
            #expect(paged.honbakoZoomedPage === zoom && isOpen)
            #expect(pans() >= before)

            pinch([0.97, 0.7, 0.4, 0.2])
            try await wait { !zoom.isZoomGliding && !paged.isZoomedIn }
            #expect(isOpen, "The pinch that brings the page back closes nothing")
            #expect(zoom.maximumZoomScale == zoom.baselineZoomScale)

            let tap = try #require(reader.controls.surfaceTap), closing = try #require(transition.pinch)
            #expect(transition.gestureRecognizer(closing, shouldRecognizeSimultaneouslyWith: tap), "A tap just before loses no pinch")
            let turn = Task { await paged.honbakoAnimate(toDisplayPage: 3) }
            try await wait { !paged.isStill }
            fingers.send(.began, scale: 1.1, to: transition)
            fingers.send(.changed, scale: 1.3, to: transition)
            #expect(!paged.isZoomedIn && isOpen)
            _ = await turn.value
            try await wait { paged.isStill && paged.currentPage == 3 }
            let next = try #require(paged.zoomTarget as? ZoomableScrollView)
            #expect(next !== zoom)
            fingers.send(.changed, scale: 1.3, to: transition)
            #expect(next.isPinchZooming && next.zoomScale == next.baselineZoomScale, "Taking hold of it moves nothing")
            fingers.send(.changed, scale: 2.6, to: transition)
            #expect(abs(next.zoomScale / next.baselineZoomScale - 2) < 0.01)
            fingers.send(.changed, scale: 0.5, to: transition)
            fingers.send(.ended, scale: 0.5, to: transition)
            #expect(!paged.isZoomedIn && isOpen)
            #expect(next.maximumZoomScale == next.baselineZoomScale)

            fingers.send(.began, scale: 0.97, to: transition)
            #expect(!isOpen, "On a whole page a pinch closes the book")
            reader.honbakoIsPreparingOpening = true
        }
    }
}

private final class FakePinch: UIPinchGestureRecognizer {
    private let point: CGPoint
    private var phase = UIGestureRecognizer.State.possible

    init(at point: CGPoint) {
        self.point = point
        super.init(target: nil, action: nil)
    }

    override var state: UIGestureRecognizer.State { get { phase } set { phase = newValue } }
    override var numberOfTouches: Int { 2 }
    override var velocity: CGFloat { 0 }
    override func location(in view: UIView?) -> CGPoint { view?.convert(point, from: nil) ?? point }

    func send(_ phase: UIGestureRecognizer.State, scale: CGFloat, to transition: HonbakoBookTransition) {
        self.phase = phase
        self.scale = scale
        transition.perform(NSSelectorFromString("closePinch:"), with: self)
    }
}

private extension UIView {
    var descendantPans: [UIPanGestureRecognizer] {
        (gestureRecognizers ?? []).compactMap { $0 as? UIPanGestureRecognizer } + subviews.flatMap(\.descendantPans)
    }
}
