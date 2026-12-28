import UIKit

final class HonbakoBookTransition: NSObject, UIViewControllerTransitioningDelegate, UIViewControllerInteractiveTransitioning, UIGestureRecognizerDelegate {
    private let sourceFrameProvider: ((UIView) -> CGRect?)?
    private let gridSourceFrameProvider: ((UIView) -> CGRect?)?
    let coverImage: UIImage?
    let closedPose: HonbakoGridBookPose?
    private let liftedFrame: CGRect?
    private let liftedViewport: CGSize?
    let sourceView: () -> UIView?
    let readerSurface: () -> UIView?
    let paired: () -> Bool
    let readsRightToLeft: () -> Bool
    var sourceVisibility: (Bool) -> Void = { _ in }
    var revealSourceForHandoff: () -> Void = {}
    var chromeTransition: (Bool) -> Void = { _ in }
    var closingBegan: () -> Void = {}
    var closingCancelled: () -> Void = {}
    var openingCancellationBegan: () -> Void = {}
    var openingCancelled: () -> Void = {}
    var opensThickBook = false
    var readingFraction: () -> Double? = { nil }
    var pageCount: () -> Int? = { nil }
    var openingChoreography: HonbakoBookOpeningChoreography { fixedChoreography ?? choreography(following: nil) }

    func beginOpening(paper: UIColor) -> HonbakoBookRiffleStageView? {
        let stage = takeOpeningStage?(paired(), readsRightToLeft(), paper)
        fixedChoreography = choreography(following: stage)
        return stage
    }

    func adoptOpening(_ choreography: HonbakoBookOpeningChoreography) { fixedChoreography = choreography }

    static let arrivalLead = 0.05

    private func choreography(following stage: HonbakoBookRiffleStageView?) -> HonbakoBookOpeningChoreography {
        var pages = pageCount()
        var fraction = readingFraction()
        #if DEBUG
        pages = HonbakoBookOpeningDebug.pageCount ?? pages
        if HonbakoBookOpeningDebug.fresh { fraction = nil }
        #endif
        guard let openingStart else {
            return HonbakoBookOpeningChoreography(readingFraction: fraction, rightToLeft: readsRightToLeft(), paired: paired(),
                pageCount: pages)
        }
        let elapsed = CACurrentMediaTime() - openingStart
        if let stage {
            let before = stage.choreography
            if before.hold < HonbakoBookOpeningChoreography.untilLoaded { return before }
            let turning = !before.leavesWait && elapsed > HonbakoBookOpeningChoreography.firstLeafDelay + before.printWait - 0.02
            var next = HonbakoBookOpeningChoreography(readingFraction: fraction, rightToLeft: readsRightToLeft(), paired: paired(),
                pageCount: pages, leavesWait: before.leavesWait, leaves: turning ? before.leafCount : nil,
                guess: openingGuess)
            if !before.leavesWait { next = next.stayingShut(for: before.printWait) }
            let printable = turning ? nil : earlierPages?().map {
                HonbakoBookRiffleStageView.printableLeaves(pages: $0.count, paired: paired())
            }
            return next.turning(atMost: printable ?? .max).arriving(at: elapsed + Self.arrivalLead)
        }
        return HonbakoBookOpeningChoreography(readingFraction: fraction, rightToLeft: readsRightToLeft(), paired: paired(),
            pageCount: pages, leavesWait: false, guess: openingGuess).arriving(at: elapsed + 2.0 / 60)
    }

    var takeOpeningStage: ((_ paired: Bool, _ rightToLeft: Bool, _ paper: UIColor) -> HonbakoBookRiffleStageView?)?
    var bookTitle: String?
    var hasSoftCover = false
    var lastSpreadKey: String?
    var isText = false
    var earlierPages: (() -> [UIImage]?)?
    var pageOffset: (() -> Bool?)?
    var place: (() -> HonbakoLastSpreadStore.Place?)?

    var showsWholePages: (() -> Bool?)?

    func keepLastSpread(_ image: UIImage, viewport: CGSize, paper: UIColor) {
        guard let lastSpreadKey, !Choices.readsInPrivate.value, showsWholePages?() != false else { return }
        var facts = HonbakoLastSpreadStore.Facts(paired: paired(), rightToLeft: readsRightToLeft(),
            readingFraction: readingFraction() ?? 0, pageCount: pageCount(), viewportWidth: Int(viewport.width.rounded()),
            viewportHeight: Int(viewport.height.rounded()), paper: HonbakoLastSpreadStore.name(of: paper),
            pageOffset: pageOffset?() ?? nil)
        let place = place?() ?? nil
        facts.chapterKey = place?.chapterKey
        facts.page = place?.page
        facts.finished = place?.finished
        facts.textLayout = HonbakoLastSpreadStore.textLayout(isText: isText)
        HonbakoLastSpreadStore.shared.keep(image, earlierPages: (earlierPages?() ?? nil) ?? [], facts: facts, for: lastSpreadKey)
    }
    var openingStart: CFTimeInterval?
    var openingGuess: HonbakoBookOpeningChoreography.Guess?
    private var fixedChoreography: HonbakoBookOpeningChoreography?
    private var animator: HonbakoBookOpeningAnimator?
    private weak var owner: HonbakoDirectReaderController?
    private(set) var edgeSwipe: UIScreenEdgePanGestureRecognizer?
    private(set) var pinch: UIPinchGestureRecognizer?
    private(set) var interactiveFraction: CGFloat = 0
    private var interactive = false
    private var pendingEnd: (Bool, CGFloat)?
    private var isPinching = false
    private var pinchesPanels = false
    private var pinchesPage = false
    private weak var pinchedPage: ZoomableScrollView?
    var closesAtCenter: Bool { isPinching }
    var prepareReturn: (() async -> Void)?
    private var gestureHostObserver: HonbakoBookGestureHostObserver?
    private var backgroundObserver: NSObjectProtocol?
    private let panSuspension = HonbakoBookPanSuspension()
    var spreadCache = HonbakoBookSpreadCache()
    private var touchObserver: HonbakoReaderTouchObserver?

    init(coverImage: UIImage?, closedPose: HonbakoGridBookPose? = nil, liftedFrame: CGRect? = nil, liftedViewport: CGSize? = nil, sourceFrameProvider: ((UIView) -> CGRect?)? = nil, gridSourceFrameProvider: ((UIView) -> CGRect?)? = nil, readerSurface: @escaping () -> UIView?, paired: @escaping () -> Bool,
         readsRightToLeft: @escaping () -> Bool = { false }, sourceView: @escaping () -> UIView?) {
        self.sourceFrameProvider = sourceFrameProvider
        self.gridSourceFrameProvider = gridSourceFrameProvider
        self.closedPose = closedPose; self.liftedFrame = liftedFrame; self.liftedViewport = liftedViewport
        self.coverImage = coverImage; self.readerSurface = readerSurface; self.paired = paired; self.sourceView = sourceView
        self.readsRightToLeft = readsRightToLeft
    }

    func install(on owner: HonbakoDirectReaderController) {
        uninstall()
        self.owner = owner
        let gesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(backSwipe(_:)))
        gesture.edges = readsRightToLeft() ? .right : .left
        gesture.delegate = self
        (owner.readerViewController?.view ?? owner.view).addGestureRecognizer(gesture); edgeSwipe = gesture
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(closePinch(_:)))
        pinch.delegate = self
        pinch.cancelsTouchesInView = true
        pinch.delaysTouchesBegan = false
        owner.view.addGestureRecognizer(pinch)
        self.pinch = pinch
        let touches = HonbakoReaderTouchObserver()
        touches.touchesLifted = { [weak self] in self?.readerDidSettle() }
        touches.touchesPages = { [weak self] touch in
            guard let surface = self?.readerSurface(), let view = touch.view else { return true }
            return view.isDescendant(of: surface)
        }
        owner.view.addGestureRecognizer(touches)
        touchObserver = touches
        let observer = HonbakoBookGestureHostObserver(frame: .zero)
        observer.windowDidChange = { [weak self] in self?.updatePinchHost() }
        owner.view.addSubview(observer)
        gestureHostObserver = observer
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepSpreadOnLeaving() }
        }
        owner.interactivePopGestureRecognizer?.isEnabled = false
        if #available(iOS 26.0, *) { owner.interactiveContentPopGestureRecognizer?.isEnabled = false }
        prioritizeBackSwipe()
    }

    private func keepSpreadOnLeaving() {
        guard let owner, owner.presentingViewController != nil, animator == nil, let surface = readerSurface(),
              let print = spreadCache.preparedImage(for: surface) else { return }
        keepLastSpread(print, viewport: owner.view.bounds.size, paper: HonbakoBookOpeningAnimator.readerBackground(of: surface))
    }

    func prioritizeBackSwipe() {
        updatePinchHost()
        if let surface = readerSurface() { HonbakoReaderGesturePolicy.reservePinches(in: surface) }
        if isPinching, interactive { suspendReaderPans() }
        guard let edgeSwipe else { return }
        let edge: UIRectEdge = readsRightToLeft() ? .right : .left
        if edgeSwipe.state == .possible, edgeSwipe.edges != edge { edgeSwipe.edges = edge }
        owner?.readerViewController?.book?.honbakoGivePriority(to: edgeSwipe)
    }

    private func suspendReaderPans() {
        guard let owner else { return }
        var roots: [UIView] = []
        if let view = owner.readerViewController?.viewIfLoaded { roots.append(view) }
        if let surface = readerSurface() { roots.append(surface) }
        if let toolbar = owner.toolbar { roots.append(toolbar) }
        let customViews = ((owner.readerViewController?.toolbarItems ?? []) + (owner.toolbar?.items ?? []))
            .compactMap(\.customView)
        roots.append(contentsOf: customViews)
        panSuspension.suspend(in: roots, includingAncestorsOf: customViews, excluding: edgeSwipe)
    }

    private func updatePinchHost() {
        if let owner, let touchObserver {
            let host: UIView = owner.view.window ?? owner.view
            if touchObserver.view !== host {
                touchObserver.view?.removeGestureRecognizer(touchObserver)
                host.addGestureRecognizer(touchObserver)
            }
        }
        guard let owner, let pinch else { return }
        let host: UIView = owner.presentingViewController != nil
            ? (owner.view.window ?? owner.view) : owner.view
        guard pinch.view !== host else { return }
        pinch.view?.removeGestureRecognizer(pinch)
        host.addGestureRecognizer(pinch)
    }

    func uninstall() {
        owner = nil
        interactive = false; isPinching = false
        panSuspension.restore()
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
        gestureHostObserver?.windowDidChange = nil
        gestureHostObserver?.removeFromSuperview()
        gestureHostObserver = nil
        let oldPinch = pinch
        let oldEdgeSwipe = edgeSwipe
        pinch = nil; edgeSwipe = nil
        if let touchObserver { touchObserver.view?.removeGestureRecognizer(touchObserver) }
        touchObserver = nil
        if let oldPinch { oldPinch.view?.removeGestureRecognizer(oldPinch) }
        if let oldEdgeSwipe { oldEdgeSwipe.view?.removeGestureRecognizer(oldEdgeSwipe) }
    }

    func readerDidSettle() {
        spreadCache.readerDidSettle { [weak self] in self?.readerSurface() }
    }

    func spreadImage(for surface: UIView) -> UIImage? { spreadCache.image(for: surface) }

    func hasSpreadImage(for surface: UIView) -> Bool { spreadCache.preparedImage(for: surface) != nil }

    func sourceFrame(in container: UIView) -> CGRect {
        if let frame = sourceFrameProvider?(container) { return frame }
        if let source = sourceView(), source.window != nil { return source.convert(source.bounds, to: container) }
        let height = min(container.bounds.height * 0.5, 300)
        return CGRect(x: container.bounds.midX - height * 0.34, y: container.bounds.midY - height / 2, width: height * 0.68, height: height)
    }

    func hoveringFrame(in container: UIView) -> CGRect {
        if let liftedFrame, liftedViewport == container.bounds.size { return liftedFrame }
        let area = container.bounds.insetBy(dx: 24, dy: 24)
        let aspect = closedPose == nil ? CGFloat(0.68) : HonbakoGridBookPose.canvasAspect
        let height = max(1, min(area.height * 0.7, area.width * 0.72 / aspect, 480))
        return CGRect(x: area.midX - height * aspect / 2, y: area.midY - height / 2,
                      width: height * aspect, height: height)
    }

    func resolvedGridSourceFrame(in container: UIView) -> CGRect? {
        if let gridSourceFrameProvider { return gridSourceFrameProvider(container) }
        return sourceFrame(in: container)
    }

    func returnGuessFrame(in container: UIView) -> CGRect {
        resolvedGridSourceFrame(in: container) ?? sourceFrameProvider?(container) ?? hoveringFrame(in: container)
    }

    func gridSourceFrame(in container: UIView) -> CGRect {
        resolvedGridSourceFrame(in: container) ?? hoveringFrame(in: container)
    }

    func animationController(forPresented presented: UIViewController, presenting: UIViewController, source: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        let animation = HonbakoBookOpeningAnimator(opening: true, book: self); animator = animation
        spreadCache.isTransitioning = true
        return animation
    }
    func animationController(forDismissed dismissed: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        let animation = HonbakoBookOpeningAnimator(opening: false, book: self); animator = animation
        spreadCache.isTransitioning = true
        return animation
    }
    func interactionControllerForDismissal(using animator: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? { interactive ? self : nil }
    var wantsInteractiveStart: Bool { interactive }
    func startInteractiveTransition(_ context: UIViewControllerContextTransitioning) {
        animator?.begin(context, interactive: true)
        if let pendingEnd { animator?.endInteractive(completing: pendingEnd.0, velocity: pendingEnd.1) }
    }
    func didFinishTransition() {
        animator = nil; interactive = false; pendingEnd = nil
        interactiveFraction = 0; isPinching = false
        panSuspension.restore()
        spreadCache.isTransitioning = false
    }

    func closingProgress(for fraction: CGFloat) -> CGFloat {
        isPinching ? min(1, max(0, fraction)) : HonbakoBookMotion.closeProgress(fraction)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let activeOwner = owner != nil && owner?.presentedViewController == nil && animator == nil && !interactive
            && owner?.presentingViewController != nil
        if let pinch = gestureRecognizer as? UIPinchGestureRecognizer {
            guard activeOwner, pinch.view === owner?.viewIfLoaded?.window, pinch.numberOfTouches >= 2 else { return false }
            return true
        }
        return activeOwner
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinch { return sharesPinch(otherGestureRecognizer) }
        if otherGestureRecognizer === pinch { return sharesPinch(gestureRecognizer) }
        return otherGestureRecognizer is UIPanGestureRecognizer
    }

    private func sharesPinch(_ other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer || other === owner?.readerViewController?.controls.surfaceTap
    }

    @objc private func backSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard let owner else { return }
        let sign: CGFloat = gesture.edges == .right ? -1 : 1
        guard let host = gesture.view ?? owner.view else { return }
        let space = host.window ?? host
        let width = max(1, host.bounds.width)
        let regularWidth = host.traitCollection.horizontalSizeClass == .regular
        let fraction = HonbakoBookMotion.backSwipeProgress(travel: gesture.translation(in: space).x * sign, width: width, regularWidth: regularWidth)
        let velocity = gesture.velocity(in: space).x * sign / HonbakoBookMotion.backSwipeDistance(width: width, regularWidth: regularWidth)
        switch gesture.state {
        case .began:
            isPinching = false
            interactive = true; pendingEnd = nil; interactiveFraction = fraction
            owner.dismiss(animated: true)
        case .changed:
            interactiveFraction = fraction; animator?.updateInteractive(fraction: fraction)
        case .ended, .cancelled, .failed:
            let complete = gesture.state == .ended && HonbakoBookMotion.completesBackSwipe(travel: gesture.translation(in: space).x * sign, velocity: gesture.velocity(in: space).x * sign, width: width, regularWidth: regularWidth)
            pendingEnd = (complete, velocity)
            animator?.endInteractive(completing: complete, velocity: velocity)
        default: break
        }
    }

    private func stopsPanels(_ gesture: UIPinchGestureRecognizer, in owner: HonbakoDirectReaderController) -> Bool {
        if gesture.state == .began, owner.readerViewController?.honbakoPanelsAreOn == true, animator == nil, !interactive {
            pinchesPanels = true
            suspendReaderPans()
        }
        guard pinchesPanels else { return false }
        if gesture.state == .began || gesture.state == .changed {
            if gesture.scale <= 0.98 { owner.readerViewController?.honbakoStopPanels() }
        } else {
            pinchesPanels = false
            panSuspension.restore()
        }
        return true
    }

    private func zoomsPage(_ gesture: UIPinchGestureRecognizer, in owner: HonbakoDirectReaderController) -> Bool {
        guard gesture.state == .began || gesture.state == .changed else {
            guard pinchesPage else { return false }
            pinchesPage = false
            panSuspension.restore()
            pinchedPage?.endPinchZoom()
            pinchedPage = nil
            return true
        }
        if let page = pinchedPage, let host = page.superview {
            page.movePinchZoom(spread: gesture.scale, at: gesture.location(in: host), touches: gesture.numberOfTouches)
            return true
        }
        guard !isPinching, !interactive, animator == nil, owner.presentedViewController == nil,
              let reader = owner.readerViewController else { return pinchesPage }
        switch reader.honbakoPinchTarget(at: gesture.location(in: nil), spreading: gesture.scale >= 1.03) {
        case .book:
            return pinchesPage
        case .notYet:
            pinchesPage = true
            suspendReaderPans()
        case let .page(page):
            pinchesPage = true
            suspendReaderPans()
            guard let host = page.superview,
                  page.beginPinchZoom(spread: gesture.scale, at: gesture.location(in: host), touches: gesture.numberOfTouches)
            else { break }
            pinchedPage = page
        }
        return true
    }

    @objc private func closePinch(_ gesture: UIPinchGestureRecognizer) {
        guard let owner else { return }
        if stopsPanels(gesture, in: owner) || zoomsPage(gesture, in: owner) { return }
        let fraction = HonbakoBookMotion.pinchProgress(scale: gesture.scale)
        let velocity = HonbakoBookMotion.pinchVelocity(gesture.velocity)
        switch gesture.state {
        case .began, .changed:
            if !isPinching {
                guard gesture.scale <= 0.98, !interactive, animator == nil,
                      owner.presentedViewController == nil else { return }
                isPinching = true
                interactive = true; pendingEnd = nil; interactiveFraction = fraction
                chromeTransition(true)
                suspendReaderPans()
                owner.dismiss(animated: true)
            } else {
                interactiveFraction = fraction
                animator?.updateInteractive(fraction: fraction)
            }
        case .ended, .cancelled, .failed:
            guard isPinching, interactive else { return }
            let complete = gesture.state == .ended && HonbakoBookMotion.completes(swipe: fraction, velocity: velocity)
            pendingEnd = (complete, velocity)
            animator?.endInteractive(completing: complete, velocity: velocity)
        default: break
        }
    }
}
