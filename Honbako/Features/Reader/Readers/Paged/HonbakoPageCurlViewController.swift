import Gifu
import UIKit
import os

enum HonbakoPageCurlJourneyTimeline {
    static let duration: TimeInterval = 0.65

    static func easedProgress(_ progress: Double) -> Double {
        let time = min(1, max(0, progress))
        return time * time * (3 - 2 * time)
    }

    static func distance(at elapsed: TimeInterval, turns: Int) -> CGFloat {
        CGFloat(max(0, turns)) * CGFloat(easedProgress(elapsed / duration))
    }
}

final class HonbakoPageCurlViewController: UIPageViewController, UIGestureRecognizerDelegate {
    private let content = UIView()
    let readingMode: ReadingMode
    var onTurnUnavailable: ((Bool) -> Void)?
    private var displayedControllers: [UIViewController] = []
    private var pendingControllers: [UIViewController] = []
    private var turnView: HonbakoPageCurlView?
    private var progress: CGFloat = 0
    private var turnsRightToLeft = false
    private var interactive = false
    private var completionHandler: ((Bool) -> Void)?
    private var displayLink: CADisplayLink?
    private var animationWatchdog: Task<Void, Never>?
    private var animationIdentity = UUID()
    private var animationStart: CFTimeInterval = 0
    private enum Phase { case idle, dragging, settling }
    private var phase = Phase.idle
    private var settle: HonbakoPageTurnSettle?
    private var lastTick: CFTimeInterval = 0
    private var caughtTurn = false
    private var turnHapticPlayed = false
    private struct TrailingLeaf {
        let view: HonbakoPageCurlView
        let settle: HonbakoPageTurnSettle
        let start: CFTimeInterval
        let rightToLeft: Bool
    }
    private var trailingLeaves: [TrailingLeaf] = []
    private var trailingLeaf: TrailingLeaf? { trailingLeaves.last }
    private static let trailingLeafLimit = 3
    static let trailingLeafDuration: CFTimeInterval = 0.12
    struct JourneyStep {
        let controllers: [UIViewController]
        let direction: NavigationDirection
    }
    private typealias JourneyLeaf = HonbakoPrintJob<(image: UIImage, face: HonbakoPageCurlMetalRenderer.Face?)>
    private final class Journey {
        let steps: [JourneyStep]
        let first: HonbakoPageCurlView.Artwork
        let surface: HonbakoPageCurlView
        let didCompleteStep: (Int, [UIViewController]) -> Void
        let completion: (Bool) -> Void
        var index = 0
        var prints: [[JourneyLeaf]]
        var prepared: Int { prints.count }
        let scale: CGFloat

        init(steps: [JourneyStep], first: HonbakoPageCurlView.Artwork, prints: [JourneyLeaf], scale: CGFloat,
             surface: HonbakoPageCurlView, didCompleteStep: @escaping (Int, [UIViewController]) -> Void,
             completion: @escaping (Bool) -> Void) {
            self.steps = steps
            self.first = first
            self.prints = [prints]
            self.scale = scale
            self.surface = surface
            self.didCompleteStep = didCompleteStep
            self.completion = completion
        }
    }
    private var journey: Journey?
    private final class HeldTurn {
        let targets: [UIViewController]
        let rightToLeft: Bool
        let pagesDeadline: CFTimeInterval
        let start = CACurrentMediaTime()
        var isPreparingPaper = false
        var paper: Task<Void, Never>?
        var printedAway = 0
        var dragStart: CGPoint?
        var release: (committed: Bool, velocity: CGFloat)?

        init(targets: [UIViewController], rightToLeft: Bool, pagesDeadline: CFTimeInterval) {
            self.targets = targets
            self.rightToLeft = rightToLeft
            self.pagesDeadline = pagesDeadline
        }
    }
    private var heldTurn: HeldTurn?
    private var heldSize: CGSize?
    static let pageHold: CFTimeInterval = 0.3
    static let pageWait: CFTimeInterval = 1.0
    static let slowPageWait: CFTimeInterval = 0.3
    static func pageWait(loadingFor: CFTimeInterval) -> CFTimeInterval {
        max(slowPageWait, pageWait - loadingFor)
    }
    private var turnPrints: (old: [UIImage], new: [UIImage])?
    private var refreshingPaper: Task<Void, Never>?
    private var farFaceLeaves: [UIViewController] = []

    private struct LeafPrint {
        let signature: Int
        let image: UIImage
        let retained: [UIImage]
        var face: HonbakoPageCurlMetalRenderer.Face?
    }
    private var leafPrints: [LeafPrint] = []
    private static let leafPrintLimit = 10
    private var printJobs: [(signature: Int, job: Task<UIImage, Never>)] = []
    private var faceJobs: [(image: UIImage, job: Task<HonbakoPageCurlMetalRenderer.Face?, Never>)] = []

    private struct PreparedTurn {
        let old: [UIImage]
        let new: [UIImage]
        let rightToLeft: Bool
        let artwork: HonbakoPageCurlView.Artwork
    }
    private var preparedTurns: [PreparedTurn] = []
    private static let preparedTurnLimit = 3
    private var prewarm: Task<Void, Never>?
    private let paperHaptics = HonbakoPaperHaptics(inputMode: "landscapeCurl")
    private var loadingTargetLeaves: [UIViewController] = []
    private var hasFingerLift = false
    private var catchUpStart: CFTimeInterval?
    static let catchUpDuration: CFTimeInterval = 0.12
    private var lastDragTranslation: CGFloat = 0
    private var lastDragTime: CFTimeInterval = 0
    private lazy var curlPan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
    private var remoteHand: HonbakoWatchHand?
    private var hand: any HonbakoPageHand { remoteHand ?? curlPan }

    var isTurning: Bool { turnView != nil || journey != nil || heldTurn != nil }

    var takesNextCommandedTurn: Bool {
        guard journey == nil, heldTurn == nil else { return false }
        guard turnView != nil else { return true }
        guard phase == .settling, let settle, settle.to == 1 else { return false }
        return progress >= Self.riffleLift && CACurrentMediaTime() - liftTime >= Self.riffleCadence
            && trailingLeaves.count < Self.trailingLeafLimit - 1
    }
    var isWaitingToTurn: Bool { heldTurn != nil }
    var isFollowingFinger: Bool { turnView != nil && phase == .dragging }
    var isAtRest: Bool { !isTurning && trailingLeaves.isEmpty }
    static let riffleCadence: CFTimeInterval = 0.1
    static let riffleLift: CGFloat = 0.2
    private var liftTime: CFTimeInterval = 0

    override var viewControllers: [UIViewController]? { displayedControllers.isEmpty ? nil : displayedControllers }
    override var gestureRecognizers: [UIGestureRecognizer] { [curlPan] }

    init(readingMode: ReadingMode = .rtl) {
        self.readingMode = readingMode
        super.init(transitionStyle: .scroll, navigationOrientation: .horizontal, options: nil)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "honbako.reader.curl"
        for child in view.subviews {
            child.isHidden = true
            child.isUserInteractionEnabled = false
        }
        content.frame = view.bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.backgroundColor = HonbakoPaperSurface.backgroundColor
        view.addSubview(content)
        curlPan.delegate = self
        curlPan.maximumNumberOfTouches = 1
        curlPan.cancelsTouchesInView = true
        curlPan.allowedScrollTypesMask = [.continuous, .discrete]
        view.addGestureRecognizer(curlPan)
        view.accessibilityCustomActions = [
            UIAccessibilityCustomAction(name: NSLocalizedString("Next page", comment: "")) { [weak self] _ in
                guard let self else { return false }
                return self.turn(forward: self.readingMode != .rtl)
            },
            UIAccessibilityCustomAction(name: NSLocalizedString("Previous page", comment: "")) { [weak self] _ in
                guard let self else { return false }
                return self.turn(forward: self.readingMode == .rtl)
            }
        ]
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if let size = preparedSize, size != content.bounds.size {
            discardPreparedPrints()
            schedulePrewarm()
        }
        if trailingLeaves.contains(where: { $0.view.bounds.size != content.bounds.size }) { removeTrailingLeaf() }
        if heldTurn != nil, let size = heldSize, size != content.bounds.size {
            cancelCurrentTurn()
        }
        if let turnView, turnView.bounds.size != content.bounds.size {
            cancelCurrentTurn()
        }
        for controller in displayedControllers + pendingControllers {
            controller.view.frame = content.bounds
            controller.view.layoutIfNeeded()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        paperHaptics.suspend()
        removeTrailingLeaf()
        cancelCurrentTurn()
        cancelPrewarm()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        discardWhenAway?.cancel()
        discardWhenAway = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, view.window == nil else { return }
            discardPreparedPrints()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        discardWhenAway?.cancel()
        discardWhenAway = nil
        paperHaptics.prepare(in: view)
        schedulePrewarm()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        discardPreparedPrints()
    }

    deinit { displayLink?.invalidate(); animationWatchdog?.cancel(); prewarm?.cancel(); discardWhenAway?.cancel() }

    override func setViewControllers(_ viewControllers: [UIViewController]?, direction: NavigationDirection,
                                     animated: Bool, completion: ((Bool) -> Void)? = nil) {
        loadViewIfNeeded()
        let targets = viewControllers ?? []
        guard !targets.isEmpty else { completion?(false); return }
        if animated { finishSettlingTurnEarly() }
        guard turnView == nil, heldTurn == nil else { completion?(false); return }
        if !animated || displayedControllers.isEmpty || content.bounds.isEmpty
            || targets.elementsEqual(displayedControllers, by: { $0 === $1 }) {
            let samePages = !trailingLeaves.isEmpty && Self.pageLeaves(of: targets) == Self.pageLeaves(of: displayedControllers)
            replace(with: targets)
            if samePages {
                #if DEBUG
                ReaderSpreadDebugLog.note("TURN kept \(trailingLeaves.count) landing leaves over the same pages")
                #endif
                for trailing in trailingLeaves { content.bringSubviewToFront(trailing.view) }
            } else {
                removeTrailingLeaf()
            }
            completion?(true)
            return
        }
        completionHandler = completion
        interactive = false
        #if DEBUG
        beginTurnProbe()
        #endif
        beginCommandedTurn(targets: targets, rightToLeft: direction == .forward)
    }

    func animateJourney(through steps: [JourneyStep], began: () -> Void,
                        didCompleteStep: @escaping (Int, [UIViewController]) -> Void,
                        completion: @escaping (Bool) -> Void) {
        loadViewIfNeeded()
        guard !isTurning, !displayedControllers.isEmpty, let first = steps.first else { completion(false); return }
        removeTrailingLeaf()
        cancelPrewarm()
        let area = max(1, content.bounds.width * content.bounds.height)
        let scale = min(max(1, traitCollection.displayScale),
                        max(0.01, sqrt(8_000_000 / (area * CGFloat(steps.count + 1)))))
        let rightToLeft = first.direction == .forward
        for controller in first.controllers { stageForSnapshot(controller) }
        let artwork: HonbakoPageCurlView.Artwork
        let prints: [UIImage]
        if let old = cachedPrints(of: displayedControllers), let new = cachedPrints(of: first.controllers),
           let prepared = preparedArtwork(old: old, new: new, rightToLeft: rightToLeft) {
            artwork = prepared
            prints = new
        } else {
            let old = cachedPrints(of: displayedControllers) ?? snapshots(of: displayedControllers, scale: scale)
            prints = snapshots(of: first.controllers, scale: scale)
            guard !old.isEmpty, !prints.isEmpty else {
                unstage(first.controllers)
                completion(false)
                return
            }
            artwork = HonbakoPageCurlView.prepareArtwork(oldImages: old, newImages: prints, rightToLeft: rightToLeft)
        }
        unstage(first.controllers)
        let surface = HonbakoPageCurlView(frame: content.bounds, artwork: artwork)
        let leaves: [JourneyLeaf] = steps.count == 1 ? [] : prints.map { image in
            let made = face(of: image)
            return JourneyLeaf { Self.journeyLeaf(image, face: made) }
        }
        let route = Journey(steps: steps, first: artwork, prints: leaves, scale: scale, surface: surface,
                            didCompleteStep: didCompleteStep, completion: completion)
        journey = route
        interactive = false
        beginJourneyStep(route)
        guard journey === route else { return }
        animationStart = CACurrentMediaTime()
        startDisplayLink()
        armWatchdog()
        began()
    }

    @discardableResult private func prepareJourneyStep(_ route: Journey) -> Bool {
        guard route.prepared < route.steps.count else { return true }
        let step = route.steps[route.prepared]
        for controller in step.controllers { stageForSnapshot(controller) }
        let leaves = step.controllers.first.map(Self.leaves(of:)) ?? []
        let prints = leaves.enumerated().map { index, leaf -> JourneyLeaf in
            leaf.view.layoutIfNeeded()
            let edge = Self.bindingEdge(at: index, of: leaves.count)
            guard Self.composesPrints, let recipe = HonbakoLeafPrintComposer.recipe(
                of: leaf.view, clip: ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: edge), scale: route.scale) else {
                let image = snapshot(of: leaf, edge: edge, scale: route.scale)
                return JourneyLeaf { Self.journeyLeaf(image, face: nil) }
            }
            return JourneyLeaf { Self.journeyLeaf(HonbakoLeafPrintComposer.render(recipe), face: nil) }
        }
        unstage(step.controllers)
        guard !prints.isEmpty else { return false }
        route.prints.append(prints)
        return true
    }

    private nonisolated static func journeyLeaf(_ image: UIImage, face: HonbakoPageCurlMetalRenderer.Face?)
        -> (image: UIImage, face: HonbakoPageCurlMetalRenderer.Face?) {
        (image, face ?? image.cgImage.flatMap(HonbakoPageCurlMetalRenderer.prepareFace))
    }

    private func journeyArtwork(_ route: Journey) -> HonbakoPageCurlView.Artwork? {
        guard route.index > 0 else { return route.first }
        guard route.prints.indices.contains(route.index) else { return nil }
        let old = route.prints[route.index - 1].map(\.finished), new = route.prints[route.index].map(\.finished)
        route.prints[route.index - 1] = []
        guard !old.isEmpty, !new.isEmpty else { return nil }
        let faces = HonbakoPageCurlView.prepareFaces(oldImages: old.map(\.image), newImages: new.map(\.image),
                                                     rightToLeft: route.steps[route.index].direction == .forward)
        let paper = faces.paperFacePrints
        func face(of image: UIImage) -> HonbakoPageCurlMetalRenderer.Face? { (old + new).first { $0.image === image }?.face }
        guard faces.needsPaperTextures, let front = face(of: paper.front), let back = face(of: paper.back) else { return faces }
        return faces.withPaperTextures(HonbakoPageCurlMetalRenderer.artwork(front: front, back: back,
            mirrorsFront: paper.mirrorsFront, mirrorsBack: paper.mirrorsBack))
    }

    private func unstage(_ controllers: [UIViewController]) {
        let live = displayedControllers + pendingControllers
        for controller in controllers where !live.contains(where: { $0 === controller }) { controller.leaveHost() }
        for case let spread as ReaderBookSpreadViewController in live
            where spread.leaves.contains(where: { $0.parent !== spread }) {
            spread.attachLeaves()
        }
    }

    func cancelCurrentTurn() {
        paperHaptics.cancel()
        if let journey { finishJourney(journey, completed: false) }
        else if turnView != nil || heldTurn != nil { finish(completed: false) }
    }

    private func beginJourneyStep(_ route: Journey) {
        guard journey === route, route.steps.indices.contains(route.index) else { return }
        guard let artwork = journeyArtwork(route), route.surface.replaceArtwork(artwork) else {
            finishJourney(route, completed: false)
            return
        }
        let surface = route.surface
        pendingControllers = route.steps[route.index].controllers
        for controller in pendingControllers { mount(controller) }
        turnView = surface
        progress = 0
        surface.update(progress: 0)
        content.addSubview(surface)
        for controller in displayedControllers + pendingControllers { controller.view.isHidden = true }
    }

    private func tickJourney(_ route: Journey, timestamp: CFTimeInterval) {
        let elapsed = max(0, timestamp - animationStart)
        let distance = HonbakoPageCurlJourneyTimeline.distance(at: elapsed, turns: route.steps.count)
        let completedTurns = min(route.steps.count, Int(distance))
        if completedTurns > route.index {
            while route.prepared < route.steps.count {
                guard prepareJourneyStep(route) else { break }
            }
        } else if route.prepared < route.steps.count {
            prepareJourneyStep(route)
        }
        while route.index < completedTurns, journey === route {
            turnView?.update(progress: 1)
            let previous = displayedControllers
            replace(with: pendingControllers)
            pendingControllers = []
            turnView?.removeFromSuperview()
            turnView = nil
            let completedIndex = route.index
            route.index += 1
            route.didCompleteStep(completedIndex, previous)
            guard journey === route else { return }
            if route.index < route.steps.count { beginJourneyStep(route) }
        }
        guard journey === route else { return }
        if route.index == route.steps.count {
            finishJourney(route, completed: true)
        } else {
            progress = distance - CGFloat(route.index)
            turnView?.update(progress: progress)
        }
    }

    private func finishJourney(_ route: Journey, completed: Bool) {
        guard journey === route else { return }
        journey = nil
        stopDisplayLink()
        for controller in pendingControllers where !displayedControllers.contains(where: { $0 === controller }) { controller.leaveHost() }
        pendingControllers = []
        turnView?.removeFromSuperview()
        turnView = nil
        for controller in displayedControllers { controller.view.isHidden = false }
        schedulePrewarm()
        route.completion(completed)
    }

    private func replace(with targets: [UIViewController]) {
        for controller in displayedControllers where !targets.contains(where: { $0 === controller }) { controller.leaveHost() }
        displayedControllers = targets
        for controller in targets {
            mount(controller)
            controller.view.isHidden = false
        }
        for leaf in loadingTargetLeaves {
            if let page = leaf as? ReaderPageViewController { page.pageView?.honbakoRevealAfterLoadingPlaceholder() }
            else if let wide = leaf as? ReaderBookWideLeafViewController { wide.honbakoRevealAfterLoadingPlaceholder() }
        }
        loadingTargetLeaves = []
        schedulePrewarm()
    }

    private func mount(_ controller: UIViewController) {
        if controller.parent !== self {
            controller.leaveHost()
            addChild(controller)
            content.insertSubview(controller.view, at: 0)
            controller.didMove(toParent: self)
        }
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.frame = content.bounds
        if let spread = controller as? ReaderBookSpreadViewController { spread.attachLeaves() }
        else if let page = controller as? ReaderPageViewController {
            page.bookBindingEdge = .none
            page.updatePaperShape()
        } else if let wide = controller as? ReaderBookWideLeafViewController {
            wide.bookBindingEdge = .none
            wide.updatePaperShape()
        }
        controller.view.layoutIfNeeded()
    }

    private var preparedSize: CGSize?

    private func prints(of controllers: [UIViewController]) -> [UIImage] {
        guard let controller = controllers.first else { return [] }
        if let size = preparedSize, size != content.bounds.size {
            leafPrints.removeAll()
            preparedTurns.removeAll()
        }
        preparedSize = content.bounds.size
        let leaves = Self.leaves(of: controller)
        return leaves.indices.map { leafPrint(at: $0, of: leaves) }
    }

    private func leafPrint(at index: Int, of leaves: [UIViewController]) -> UIImage {
        let leaf = leaves[index]
        let edge = Self.bindingEdge(at: index, of: leaves.count)
        let state = leafPrintState(of: leaf, edge: edge)
        if let state, let cached = cachedLeafPrint(signature: state.signature) { return cached }
        let image = snapshot(of: leaf, edge: edge)
        if let state { keep(image, as: state) }
        return image
    }

    private func keep(_ image: UIImage, as state: (signature: Int, images: [UIImage])) {
        leafPrints.append(LeafPrint(signature: state.signature, image: image, retained: state.images))
        if leafPrints.count > Self.leafPrintLimit { leafPrints.removeFirst(leafPrints.count - Self.leafPrintLimit) }
    }

    private func printsAway(of controller: UIViewController, staging: Bool = true,
                            hidingAfter: Bool = false, onlyAway: Bool = false) async -> [UIImage]? {
        if let size = preparedSize, size != content.bounds.size {
            leafPrints.removeAll()
            preparedTurns.removeAll()
        }
        preparedSize = content.bounds.size
        let scale = max(1, traitCollection.displayScale)
        if staging { stageForSnapshot(controller) }
        func putAway() {
            if staging { unstage([controller]) }
            if hidingAfter { controller.view.isHidden = true }
        }
        let leaves = Self.leaves(of: controller)
        var prints: [UIImage?] = []
        var missing: [(index: Int, state: (signature: Int, images: [UIImage]), recipe: HonbakoLeafPrintComposer.Recipe)] = []
        for (index, leaf) in leaves.enumerated() {
            let edge = Self.bindingEdge(at: index, of: leaves.count)
            guard let state = leafPrintState(of: leaf, edge: edge) else {
                putAway()
                return nil
            }
            if let cached = cachedLeafPrint(signature: state.signature) { prints.append(cached); continue }
            if Self.composesPrints, let recipe = HonbakoLeafPrintComposer.recipe(
                of: leaf.view, clip: ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: edge), scale: scale) {
                missing.append((index, state, recipe))
                prints.append(nil)
            } else if onlyAway {
                putAway()
                return nil
            } else {
                let image = snapshot(of: leaf, edge: edge)
                keep(image, as: state)
                prints.append(image)
            }
        }
        putAway()
        let jobs = missing.map { index, state, recipe in
            if let running = printJobs.first(where: { $0.signature == state.signature }) { return (index, state, running.job) }
            let job = Task.detached(priority: .userInitiated) { HonbakoLeafPrintComposer.render(recipe) }
            printJobs.append((state.signature, job))
            #if DEBUG
            debugComposedPrints += 1
            #endif
            return (index, state, job)
        }
        for (index, state, job) in jobs {
            let image = await job.value
            printJobs.removeAll { $0.signature == state.signature }
            let kept = cachedLeafPrint(signature: state.signature)
            if kept == nil { keep(image, as: state) }
            prints[index] = kept ?? image
        }
        return prints.compactMap { $0 }
    }

    private func keepsPrints(_ controller: UIViewController) -> Bool {
        let leaves = Self.leaves(of: controller)
        return leaves.enumerated().allSatisfy { index, leaf in
            (leaf is ReaderPageViewController || leaf is ReaderBookWideLeafViewController)
                && leafPrintState(of: leaf, edge: Self.bindingEdge(at: index, of: leaves.count)) != nil
        }
    }

    private static var composesPrints: Bool {
        #if DEBUG
        !UserDefaults.standard.bool(forKey: "HonbakoDebugRenderedPrints")
        #else
        true
        #endif
    }

    private func cachedPrints(of controllers: [UIViewController]) -> [UIImage]? {
        guard let controller = controllers.first, controllers.count == 1,
              preparedSize == content.bounds.size else { return nil }
        let leaves = Self.leaves(of: controller)
        var images: [UIImage] = []
        for (index, leaf) in leaves.enumerated() {
            guard let state = leafPrintState(of: leaf, edge: Self.bindingEdge(at: index, of: leaves.count)),
                  let cached = cachedLeafPrint(signature: state.signature) else { return nil }
            images.append(cached)
        }
        return images
    }

    private func cachedLeafPrint(signature: Int) -> UIImage? {
        guard let index = leafPrints.lastIndex(where: { $0.signature == signature }) else { return nil }
        let hit = leafPrints.remove(at: index)
        leafPrints.append(hit)
        return hit.image
    }

    private static func pageLeaves(of controllers: [UIViewController]) -> [ObjectIdentifier?] {
        controllers.flatMap(leaves(of:)).map { leaf in
            (leaf as? ReaderPageViewController)?.isBlankLeaf == true ? nil : ObjectIdentifier(leaf)
        }
    }

    private static func leaves(of controller: UIViewController) -> [UIViewController] {
        (controller as? ReaderBookSpreadViewController)?.leaves ?? [controller]
    }

    private static func bindingEdge(at index: Int, of count: Int) -> ReaderBookSpineView.BindingEdge {
        count == 2 ? (index == 0 ? .right : .left) : .none
    }

    private func leafPrintState(of leaf: UIViewController,
                                edge: ReaderBookSpineView.BindingEdge) -> (signature: Int, images: [UIImage])? {
        guard leaf.isViewLoaded, !(leaf is ReaderPagedTextViewController.ChapterTransitionViewController) else { return nil }
        var text: String?
        if let page = leaf as? ReaderPageViewController, let pageView = page.pageView, pageView.imageView.image == nil {
            guard let shown = pageView.honbakoShownText else { return nil }
            text = shown
        }
        if let page = leaf as? ReaderPageViewController, page.honbakoShowThroughPending { return nil }
        if let wide = leaf as? ReaderBookWideLeafViewController, wide.imageView.image == nil { return nil }
        leaf.view.layoutIfNeeded()
        var hasher = Hasher()
        hasher.combine(max(1, traitCollection.displayScale))
        hasher.combine(leaf.traitCollection.userInterfaceStyle)
        hasher.combine(ObjectIdentifier(type(of: leaf)))
        hasher.combine(edge.hashValue)
        hasher.combine(leaf.view.bounds.width)
        hasher.combine(leaf.view.bounds.height)
        hasher.combine(text)
        var images: [UIImage] = []
        var pending: [(view: UIView, isRoot: Bool)] = [(leaf.view, true)]
        var visited = 0
        while let (view, isRoot) = pending.popLast() {
            visited += 1
            guard visited <= 600 else { return nil }
            hasher.combine(ObjectIdentifier(type(of: view)))
            hasher.combine(view.isHidden)
            hasher.combine(view.alpha)
            if !isRoot {
                for value in [view.frame.minX, view.frame.minY, view.frame.width, view.frame.height] { hasher.combine(value) }
            }
            hasher.combine(view.bounds.minX)
            hasher.combine(view.bounds.minY)
            if let scroll = view as? UIScrollView {
                guard scroll.zoomScale <= scroll.minimumZoomScale + 0.001 else { return nil }
                hasher.combine(scroll.zoomScale)
            }
            if let gif = view as? GIFImageView, gif.isAnimatingGIF { return nil }
            if let imageView = view as? UIImageView, let image = imageView.image {
                hasher.combine(ObjectIdentifier(image))
                images.append(image)
            }
            if let label = view as? UILabel { hasher.combine(label.text) }
            if let page = view as? TextSheetView, page.sheet.text.length > 0 {
                hasher.combine(page.sheet.range)
                for look in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle] {
                    hasher.combine(page.sheet.text.attribute(look, at: 0, effectiveRange: nil) as? NSObject)
                }
            }
            guard !view.isHidden else { continue }
            pending.append(contentsOf: view.subviews.map { ($0, false) })
        }
        return (hasher.finalize(), images)
    }

    private func preparedArtwork(old: [UIImage], new: [UIImage], rightToLeft: Bool) -> HonbakoPageCurlView.Artwork? {
        if let turn = preparedTurns.last(where: { turn in
            turn.rightToLeft == rightToLeft && turn.old.elementsEqual(old, by: ===) && turn.new.elementsEqual(new, by: ===)
        }) { return turn.artwork }
        guard old.count == 2, new.count == 2 else { return nil }
        let faces = HonbakoPageCurlView.prepareFaces(oldImages: old, newImages: new, rightToLeft: rightToLeft)
        let prints = faces.paperFacePrints
        guard let front = face(of: prints.front), let back = face(of: prints.back) else { return nil }
        return faces.withPaperTextures(HonbakoPageCurlMetalRenderer.artwork(front: front, back: back,
            mirrorsFront: prints.mirrorsFront, mirrorsBack: prints.mirrorsBack))
    }

    private func face(of image: UIImage) -> HonbakoPageCurlMetalRenderer.Face? {
        leafPrints.last { $0.image === image }?.face
    }

    private func prepareFaces(of images: [UIImage]) async {
        var pending: [(image: UIImage, job: Task<HonbakoPageCurlMetalRenderer.Face?, Never>)] = []
        for image in images where face(of: image) == nil && !pending.contains(where: { $0.image === image }) {
            guard leafPrints.contains(where: { $0.image === image }), let source = image.cgImage else { continue }
            if let running = faceJobs.first(where: { $0.image === image }) { pending.append(running); continue }
            let job = Task.detached(priority: .userInitiated) { HonbakoPageCurlMetalRenderer.prepareFace(source) }
            faceJobs.append((image, job))
            pending.append((image, job))
        }
        for (image, job) in pending {
            let face = await job.value
            faceJobs.removeAll { $0.image === image }
            if let face, let index = leafPrints.lastIndex(where: { $0.image === image }) { leafPrints[index].face = face }
        }
    }

    private func remember(_ turn: PreparedTurn) {
        let live = leafPrints.map(\.image)
        preparedTurns.removeAll { prepared in
            (prepared.rightToLeft == turn.rightToLeft && prepared.old.elementsEqual(turn.old, by: ===)
                && prepared.new.elementsEqual(turn.new, by: ===))
                || !(prepared.old + prepared.new).allSatisfy { image in live.contains { $0 === image } }
        }
        preparedTurns.append(turn)
        if preparedTurns.count > Self.preparedTurnLimit {
            preparedTurns.removeFirst(preparedTurns.count - Self.preparedTurnLimit)
        }
    }

    private func discardPreparedPrints() {
        cancelPrewarm()
        printJobs.removeAll()
        faceJobs.removeAll()
        leafPrints.removeAll()
        preparedTurns.removeAll()
        preparedSize = nil
    }

    private func cancelPrewarm() {
        prewarm?.cancel()
        prewarm = nil
    }

    private func printAheadInFlight(beyond target: UIViewController, after: Bool, commanded: Bool) {
        prewarm = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(32))
            guard let self, !Task.isCancelled else { return }
            func flying() -> Bool {
                !Task.isCancelled && (turnView != nil || !trailingLeaves.isEmpty) && heldTurn == nil
                    && view.window != nil && pendingControllers.first === target
            }
            while flying(), curlPan.state != .possible || settle?.to == 0 { try? await Task.sleep(for: .milliseconds(8)) }
            guard flying(), let from = cachedPrints(of: [target]) else { return }
            let neighbour = after ? dataSource?.pageViewController(self, viewControllerAfter: target)
                : dataSource?.pageViewController(self, viewControllerBefore: target)
            guard let neighbour, neighbour !== target,
                  !displayedControllers.contains(where: { $0 === neighbour }) else { return }
            var new = cachedPrints(of: [neighbour])
            if new == nil { new = await printsAway(of: neighbour, onlyAway: !commanded) }
            guard flying(), let new, from.count == 2, new.count == 2 else { return }
            await prepareFaces(of: from + new)
            #if DEBUG
            ReaderSpreadDebugLog.note("TURN printed [\(Self.debugLeaves([neighbour]))] ahead in flight")
            #endif
        }
    }

    static let prewarmDelay = 40
    private static var hasRoomForSecondLeaf: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        os_proc_available_memory() > 512 << 20
        #endif
    }
    private var discardWhenAway: Task<Void, Never>?
    private var lastTurnAfter: Bool?

    private func schedulePrewarm(attempt: Int = 0) {
        cancelPrewarm()
        guard isViewLoaded, curlPan.isEnabled else { return }
        prewarm = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(attempt == 0 ? Self.prewarmDelay : 600))
            while let self, trailingLeaf != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(16)) }
            guard let self, !Task.isCancelled else { return }
            var complete = await prewarmNeighbours()
            if attempt == 0, complete, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else { return }
                complete = await prewarmNeighbours()
            }
            #if DEBUG
            if complete, !Task.isCancelled { debugPrewarmPasses += 1 }
            #endif
            if !complete, attempt < 3, !Task.isCancelled { schedulePrewarm(attempt: attempt + 1) }
        }
    }

    func neighbourMayBeReady() {
        guard isViewLoaded, !isTurning, heldTurn == nil, turnView == nil else { return }
        schedulePrewarm()
    }

    private func prewarmNeighbours() async -> Bool {
        let resting = displayedControllers
        func idle() -> Bool {
            !Task.isCancelled && !isTurning && view.window != nil && !content.bounds.isEmpty
                && curlPan.state == .possible && displayedControllers.elementsEqual(resting, by: ===)
                && !isHandlingTouch(in: content)
        }
        guard idle(), let current = resting.first else { return true }
        let old = prints(of: resting)
        guard !old.isEmpty, cachedPrints(of: resting) != nil else { return false }
        var complete = true
        let afterFirst = lastTurnAfter ?? (readingMode != .rtl)
        var ahead: (controller: UIViewController, prints: [UIImage])?
        for step in 0..<3 {
            let after = step == 1 ? !afterFirst : afterFirst
            var base = current, from = old
            if step == 2 {
                guard complete, let ahead, Self.hasRoomForSecondLeaf else { break }
                base = ahead.controller
                from = ahead.prints
            }
            try? await Task.sleep(for: .milliseconds(16))
            guard idle(), cachedPrints(of: resting).map({ $0.elementsEqual(old, by: ===) }) == true else { return true }
            let neighbour = after ? dataSource?.pageViewController(self, viewControllerAfter: base)
                : dataSource?.pageViewController(self, viewControllerBefore: base)
            guard let neighbour, neighbour !== base, !resting.contains(where: { $0 === neighbour }) else { continue }
            let made = await printsAway(of: neighbour)
            guard idle() else { return true }
            guard let new = made, !new.isEmpty else {
                if step < 2 { complete = false }
                continue
            }
            if step == 0 { ahead = (neighbour, new) }
            guard preparedArtwork(old: from, new: new, rightToLeft: after) == nil else { continue }
            if from.count == 2, new.count == 2 {
                await prepareFaces(of: from + new)
                guard idle() else { return true }
                continue
            }
            try? await Task.sleep(for: .milliseconds(16))
            guard idle() else { return true }
            remember(PreparedTurn(old: from, new: new, rightToLeft: after,
                                  artwork: HonbakoPageCurlView.prepareFaces(oldImages: from, newImages: new, rightToLeft: after)))
        }
        return complete
    }

    private func isHandlingTouch(in root: UIView) -> Bool {
        var pending = [root]
        while let view = pending.popLast() {
            if let scroll = view as? UIScrollView,
               scroll.isTracking || scroll.isZooming || scroll.isDecelerating || scroll.isZoomBouncing { return true }
            pending.append(contentsOf: view.subviews)
        }
        return false
    }

    #if DEBUG

    private static let turnLog = OSLog(subsystem: Bundle.main.bundleIdentifier ?? "Honbako", category: .pointsOfInterest)
    private var turnProbe: (id: OSSignpostID, start: CFTimeInterval)?
    private(set) var debugLastTurn: (preparation: CFTimeInterval, reused: Int)?
    private(set) var debugPrewarmPasses = 0
    private(set) var debugComposedPrints = 0
    private(set) var debugComposedPrintsAtLift = 0
    var debugTrailingLifts: [CGFloat] = []
    var debugMostInFlight = 0
    var debugDroppedLeaves = 0

    private func beginTurnProbe() {
        let id = OSSignpostID(log: Self.turnLog)
        os_signpost(.begin, log: Self.turnLog, name: "PageTurnFirstFrame", signpostID: id)
        turnProbe = (id, CACurrentMediaTime())
    }

    private func endTurnProbe(preparation: CFTimeInterval, reused: Int) {
        debugLastTurn = (preparation, reused)
        guard let probe = turnProbe else { return }
        turnProbe = nil
        let log = Self.turnLog
        let observer = HonbakoFirstFrameObserver { link in
            let latency = link.targetTimestamp - probe.start
            os_signpost(.end, log: log, name: "PageTurnFirstFrame", signpostID: probe.id,
                        "prep %.1f ms, first frame %.1f ms, reused %d/3", preparation * 1000, latency * 1000, reused)
            os_log(.info, log: log, "Page turn: prep %.1f ms, first frame %.1f ms, reused %d/3",
                   preparation * 1000, latency * 1000, reused)
        }
        observer.start()
    }
    #endif

    private func snapshots(of controllers: [UIViewController], scale: CGFloat? = nil) -> [UIImage] {
        guard let controller = controllers.first else { return [] }
        let leaves = Self.leaves(of: controller)
        return leaves.enumerated().map { index, leaf in
            snapshot(of: leaf, edge: Self.bindingEdge(at: index, of: leaves.count), scale: scale)
        }
    }

    private func snapshot(of leaf: UIViewController, edge: ReaderBookSpineView.BindingEdge, scale: CGFloat? = nil) -> UIImage {
        leaf.view.layoutIfNeeded()
        return HonbakoLeafPrintComposer.snapshot(
            of: leaf.view, clip: ReaderBookSpineView.pagePath(in: leaf.view.bounds, bindingEdge: edge),
            scale: scale ?? max(1, traitCollection.displayScale))
    }

    private func stageForSnapshot(_ controller: UIViewController) {
        mount(controller)
        if !displayedControllers.contains(where: { $0 === controller }) {
            content.insertSubview(controller.view, at: 0)
        }
        controller.view.isHidden = false
        let leaves = (controller as? ReaderBookSpreadViewController)?.leaves ?? [controller]
        for leaf in leaves {
            leaf.view.isHidden = false
            if let page = leaf as? ReaderPageViewController, page.isBlankLeaf { page.refreshShowThrough(animated: false) }
        }
    }

    private func begin(targets: [UIViewController], rightToLeft: Bool) {
        cancelPrewarm()
        lastTurnAfter = rightToLeft
        #if DEBUG
        let preparationStart = CACurrentMediaTime()
        var reused = cachedPrints(of: displayedControllers) == nil ? 0 : 1
        #endif
        let oldImages = prints(of: displayedControllers)
        pendingControllers = targets
        for controller in targets { stageForSnapshot(controller) }
        let loading = loadingLeaves(of: targets)
        #if DEBUG
        if cachedPrints(of: targets) != nil { reused += 1 }
        #endif
        let newImages = prints(of: targets)
        guard !oldImages.isEmpty, !newImages.isEmpty else { finish(completed: false); return }
        let artwork: HonbakoPageCurlView.Artwork
        if let prepared = preparedArtwork(old: oldImages, new: newImages, rightToLeft: rightToLeft) {
            artwork = prepared
            #if DEBUG
            reused += 1
            #endif
        } else {
            artwork = HonbakoPageCurlView.prepareArtwork(oldImages: oldImages, newImages: newImages, rightToLeft: rightToLeft)
            remember(PreparedTurn(old: oldImages, new: newImages, rightToLeft: rightToLeft, artwork: artwork))
        }
        install(artwork, targets: targets, prints: (oldImages, newImages), loading: loading, rightToLeft: rightToLeft)
        #if DEBUG
        debugNoteBegin(targets: targets, preparation: CACurrentMediaTime() - preparationStart, reused: reused)
        #endif
    }

    private func beginCommandedTurn(targets: [UIViewController], rightToLeft: Bool, dragStart: CGPoint? = nil) {
        cancelPrewarm()
        lastTurnAfter = rightToLeft
        pendingControllers = targets
        for controller in targets {
            stageForSnapshot(controller)
            controller.view.isHidden = true
        }
        let longestLoading = loadingLeaves(of: targets).compactMap { leaf in
            (leaf as? ReaderPageViewController ?? (leaf as? ReaderBookWideLeafViewController)?.canonicalController)?.honbakoLoadingFor
        }.max() ?? 0
        let held = HeldTurn(targets: targets, rightToLeft: rightToLeft,
                            pagesDeadline: CACurrentMediaTime() + (dragStart == nil ? Self.pageWait(loadingFor: longestLoading) : 0))
        held.dragStart = dragStart
        heldTurn = held
        heldSize = content.bounds.size
        proceed(held)
        guard heldTurn === held else { return }
        startDisplayLink()
        armWatchdog()
    }

    private func proceed(_ held: HeldTurn, hurried: Bool = false) {
        guard heldTurn === held, hurried || !held.isPreparingPaper else { return }
        let loading = loadingLeaves(of: held.targets)
        if !hurried, !loading.isEmpty, CACurrentMediaTime() < held.pagesDeadline { return }
        held.paper?.cancel()
        held.paper = nil
        held.isPreparingPaper = false
        if !hurried, held.printedAway == 0 || held.printedAway < 3 && CACurrentMediaTime() - held.start < reprintWindow(held),
           cachedPrints(of: displayedControllers) == nil || cachedPrints(of: held.targets) == nil,
           (displayedControllers + held.targets).allSatisfy(keepsPrints) {
            held.printedAway += 1
            held.isPreparingPaper = true
            held.paper = Task { @MainActor [weak self] in
                guard let self else { return }
                var made: [UIImage] = []
                if let resting = displayedControllers.first {
                    if let kept = cachedPrints(of: [resting]) { made += kept }
                    else { made += await printsAway(of: resting, staging: false) ?? [] }
                }
                guard heldTurn === held, !Task.isCancelled, let target = held.targets.first else { return }
                if let kept = cachedPrints(of: [target]) { made += kept }
                else { made += await printsAway(of: target, hidingAfter: true) ?? [] }
                guard heldTurn === held, !Task.isCancelled else { return }
                await prepareFaces(of: made)
                guard heldTurn === held, !Task.isCancelled else { return }
                held.paper = nil
                held.isPreparingPaper = false
                proceed(held)
            }
            return
        }
        #if DEBUG
        let preparationStart = CACurrentMediaTime()
        var reused = cachedPrints(of: displayedControllers) == nil ? 0 : 1
        #endif
        let oldImages = prints(of: displayedControllers)
        let restingLoading = loadingLeaves(of: displayedControllers)
        for controller in held.targets { stageForSnapshot(controller) }
        #if DEBUG
        if cachedPrints(of: held.targets) != nil { reused += 1 }
        #endif
        let newImages = prints(of: held.targets)
        for controller in held.targets { controller.view.isHidden = true }
        guard !oldImages.isEmpty, !newImages.isEmpty else { finish(completed: false); return }
        #if DEBUG
        var preparation = CACurrentMediaTime() - preparationStart
        #endif
        let launch = { [weak self] (artwork: HonbakoPageCurlView.Artwork) in
            guard let self, heldTurn === held else { return }
            heldTurn = nil
            liftTime = CACurrentMediaTime()
            #if DEBUG
            debugMostInFlight = max(debugMostInFlight, trailingLeaves.count + 1)
            debugComposedPrintsAtLift = debugComposedPrints
            #endif
            install(artwork, targets: held.targets, prints: (oldImages, newImages), loading: loading,
                    rightToLeft: held.rightToLeft, commanded: held.dragStart == nil)
            #if DEBUG
            debugNoteBegin(targets: held.targets, preparation: preparation, reused: reused,
                           held: CACurrentMediaTime() - held.start)
            #endif
            if let start = held.dragStart { liftUnderFinger(from: start, release: held.release) }
            else { animate(to: 1, velocity: 0) }
        }
        if let prepared = preparedArtwork(old: oldImages, new: newImages, rightToLeft: held.rightToLeft) {
            #if DEBUG
            reused += 1
            preparation = CACurrentMediaTime() - preparationStart
            #endif
            launch(prepared)
            return
        }
        let faces = HonbakoPageCurlView.prepareFaces(oldImages: oldImages, newImages: newImages, rightToLeft: held.rightToLeft)
        #if DEBUG
        preparation = CACurrentMediaTime() - preparationStart
        #endif
        guard !hurried, faces.needsPaperTextures, let sources = faces.paperTextureSources else {
            launch(faces)
            return
        }
        held.isPreparingPaper = true
        held.paper = Task { @MainActor [weak self] in
            guard let self else { return }
            let prints = faces.paperFacePrints
            await prepareFaces(of: [prints.front, prints.back])
            let textures: HonbakoPageCurlMetalRenderer.Artwork?
            if let front = face(of: prints.front), let back = face(of: prints.back) {
                textures = HonbakoPageCurlMetalRenderer.artwork(front: front, back: back,
                    mirrorsFront: prints.mirrorsFront, mirrorsBack: prints.mirrorsBack)
            } else {
                textures = await Task.detached(priority: .userInitiated) {
                    HonbakoPageCurlMetalRenderer.prepareArtwork(front: sources.front, back: sources.back,
                        mirrorsFront: sources.mirrorsFront, mirrorsBack: sources.mirrorsBack)
                }.value
            }
            guard heldTurn === held, !Task.isCancelled else { return }
            if (loading + restingLoading).contains(where: Self.isPrintReady), CACurrentMediaTime() - held.start < reprintWindow(held) {
                held.paper = nil
                held.isPreparingPaper = false
                proceed(held)
                return
            }
            let artwork = textures.map { faces.withPaperTextures($0) } ?? faces
            if textures != nil {
                remember(PreparedTurn(old: oldImages, new: newImages, rightToLeft: held.rightToLeft, artwork: artwork))
            }
            launch(artwork)
        }
    }

    private func reprintWindow(_ held: HeldTurn) -> CFTimeInterval {
        held.dragStart == nil ? Self.pageWait : Self.pageHold
    }

    private func loadingLeaves(of controllers: [UIViewController]) -> [UIViewController] {
        controllers.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }.filter { leaf in
            if let page = leaf as? ReaderPageViewController {
                if page.isBlankLeaf { return page.honbakoShowThroughPending }
                return page.pageView?.imageView.image == nil && !page.honbakoImageLoadFailed
                    && page.pageView?.honbakoShownText == nil
            }
            if let wide = leaf as? ReaderBookWideLeafViewController {
                return wide.imageView.image == nil && !wide.honbakoImageLoadFailed
            }
            return false
        }
    }

    private static func isPrintReady(_ leaf: UIViewController) -> Bool {
        if let page = leaf as? ReaderPageViewController {
            if page.isBlankLeaf { return !page.honbakoShowThroughPending }
            return (page.pageView?.honbakoIsImageReady ?? false) || page.pageView?.honbakoShownText != nil
        }
        if let wide = leaf as? ReaderBookWideLeafViewController { return wide.honbakoIsImageReady }
        return false
    }

    private func install(_ artwork: HonbakoPageCurlView.Artwork, targets: [UIViewController],
                         prints: (old: [UIImage], new: [UIImage]), loading: [UIViewController], rightToLeft: Bool,
                         commanded: Bool = false) {
        loadingTargetLeaves = loading
        turnPrints = prints
        turnsRightToLeft = rightToLeft
        progress = 0
        let turn = HonbakoPageCurlView(frame: content.bounds, artwork: artwork)
        if let lowest = trailingLeaves.first { content.insertSubview(turn, belowSubview: lowest.view) }
        else { content.addSubview(turn) }
        turnView = turn
        caughtTurn = false
        turnHapticPlayed = false
        for controller in displayedControllers + pendingControllers { controller.view.isHidden = true }
        if !trailingLeaves.isEmpty { layLeafBase() }
        if let target = targets.first { printAheadInFlight(beyond: target, after: rightToLeft, commanded: commanded) }
    }

    private func refreshArrivedPrints() {
        guard let turnView, !loadingTargetLeaves.isEmpty, refreshingPaper == nil, progress < 0.75,
              let prints = turnPrints, let target = pendingControllers.first else { return }
        let arrived = loadingTargetLeaves.filter(Self.isPrintReady)
        guard !arrived.isEmpty else { return }
        stageForSnapshot(target)
        let newImages = self.prints(of: pendingControllers)
        target.view.isHidden = true
        guard newImages.count == prints.new.count else { return }
        loadingTargetLeaves.removeAll { leaf in arrived.contains { $0 === leaf } }
        turnPrints = (prints.old, newImages)
        let faces = HonbakoPageCurlView.prepareFaces(oldImages: prints.old, newImages: newImages, rightToLeft: turnsRightToLeft)
        turnView.refreshIncoming(faces)
        #if DEBUG
        ReaderSpreadDebugLog.note(String(format: "TURN refreshed [%@] at progress %.2f", Self.debugLeaves(arrived), progress))
        #endif
        guard faces.needsPaperTextures, let sources = faces.paperTextureSources else { return }
        let targetLeaves = Self.leaves(of: target)
        let backIndex = turnsRightToLeft ? 0 : 1
        farFaceLeaves = arrived.filter { leaf in targetLeaves.indices.contains(backIndex) && targetLeaves[backIndex] === leaf }
        refreshingPaper = Task { @MainActor [weak self, weak turnView] in
            guard let self else { return }
            let prints = faces.paperFacePrints
            await prepareFaces(of: [prints.front, prints.back])
            var textures: HonbakoPageCurlMetalRenderer.Artwork?
            if let front = face(of: prints.front), let back = face(of: prints.back) {
                textures = HonbakoPageCurlMetalRenderer.artwork(front: front, back: back,
                    mirrorsFront: prints.mirrorsFront, mirrorsBack: prints.mirrorsBack)
            } else {
                textures = await Task.detached(priority: .userInitiated) {
                    HonbakoPageCurlMetalRenderer.prepareArtwork(front: sources.front, back: sources.back,
                        mirrorsFront: sources.mirrorsFront, mirrorsBack: sources.mirrorsBack)
                }.value
            }
            refreshingPaper = nil
            farFaceLeaves = []
            guard !Task.isCancelled, let textures, let turnView else { return }
            if turnView === self.turnView || trailingLeaves.contains(where: { $0.view === turnView }) {
                turnView.refreshIncoming(faces.withPaperTextures(textures))
            }
            if turnView === self.turnView { refreshArrivedPrints() }
        }
    }

    #if DEBUG
    private var debugArrivals: [ObjectIdentifier] = []

    private func debugNoteBegin(targets: [UIViewController], preparation: CFTimeInterval, reused: Int,
                                held: CFTimeInterval = 0) {
        endTurnProbe(preparation: preparation, reused: reused)
        ReaderSpreadDebugLog.note(String(format: "TURN begin %@ from [%@] to [%@] reused %d, main-thread prep %.0f ms, held %.0f ms",
            interactive ? "drag" : "move", Self.debugLeaves(displayedControllers), Self.debugLeaves(targets),
            reused, preparation * 1000, held * 1000))
        debugArrivals = []
    }

    static func debugLeaves(_ controllers: [UIViewController]) -> String {
        controllers.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }.map { leaf -> String in
            if let page = leaf as? ReaderPageViewController {
                guard case .page = page.type else { return "blank" }
                return (page.page.map { "\($0.index + 1)" } ?? "-") + (page.pageView?.imageView.image == nil ? "?" : "")
            }
            if let wide = leaf as? ReaderBookWideLeafViewController { return "wide" + (wide.imageView.image == nil ? "?" : "") }
            return String(describing: type(of: leaf))
        }.joined(separator: ",")
    }

    private func debugNoteArrivals() {
        for leaf in loadingTargetLeaves where !debugArrivals.contains(ObjectIdentifier(leaf)) {
            let arrived = (leaf as? ReaderPageViewController)?.pageView?.imageView.image != nil
                || (leaf as? ReaderBookWideLeafViewController)?.imageView.image != nil
            guard arrived else { continue }
            debugArrivals.append(ObjectIdentifier(leaf))
            ReaderSpreadDebugLog.note(String(format: "TURN print arrived for [%@] at progress %.2f", Self.debugLeaves([leaf]), progress))
        }
    }
    #endif

    @discardableResult private func turn(forward: Bool) -> Bool {
        finishSettlingTurnEarly()
        guard turnView == nil, heldTurn == nil, !content.bounds.isEmpty,
              let current = displayedControllers.first else { return false }
        let target = forward ? dataSource?.pageViewController(self, viewControllerAfter: current)
            : dataSource?.pageViewController(self, viewControllerBefore: current)
        guard let target else { onTurnUnavailable?(forward); return false }
        interactive = true
        #if DEBUG
        beginTurnProbe()
        #endif
        delegate?.pageViewController?(self, willTransitionTo: [target])
        beginCommandedTurn(targets: [target], rightToLeft: forward)
        return true
    }

    @objc private func pan(_ recognizer: UIPanGestureRecognizer) { follow(recognizer) }

    var takesRemoteHand: Bool {
        remoteHand == nil && curlPan.isEnabled && curlPan.state != .began && curlPan.state != .changed
            && journey == nil && (heldTurn != nil || turnView == nil || phase == .settling)
            && view.window != nil && !content.bounds.isEmpty && !displayedControllers.isEmpty
    }

    func follow(remote hand: HonbakoWatchHand) {
        if hand.state == .began {
            guard takesRemoteHand else { return }
            remoteHand = hand
            paperHaptics.prepare(in: view)
        }
        guard remoteHand === hand else { return }
        follow(hand)
        if hand.state != .began, hand.state != .changed { remoteHand = nil }
    }

    private func dropRemoteHand() {
        guard let remoteHand else { return }
        remoteHand.cancel()
        follow(remote: remoteHand)
    }

    private func follow(_ recognizer: any HonbakoPageHand) {
        switch recognizer.state {
            case .began:
                guard journey == nil, !content.bounds.isEmpty else { return }
                if heldTurn != nil { finishSettlingTurnEarly() }
                guard heldTurn == nil else { return }
                let forward = recognizer.velocity(in: view).x < 0
                if turnView != nil {
                    guard phase == .settling, let settle else { return }
                    if settle.to == 1, forward == turnsRightToLeft || !interactive {
                        finishSettlingTurnEarly()
                    } else {
                        catchTurn(recognizer)
                        return
                    }
                }
                guard turnView == nil, let current = displayedControllers.first else { return }
                #if DEBUG
                beginTurnProbe()
                #endif
                let target = forward ? dataSource?.pageViewController(self, viewControllerAfter: current)
                    : dataSource?.pageViewController(self, viewControllerBefore: current)
                guard let target else { onTurnUnavailable?(forward); return }
                interactive = true
                lastDragTranslation = recognizer.translation(in: view).x
                lastDragTime = CACurrentMediaTime()
                delegate?.pageViewController?(self, willTransitionTo: [target])
                let location = recognizer.location(in: content)
                let translation = recognizer.translation(in: content)
                let start = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                guard isPrepared(current: current, target: target, rightToLeft: forward) else {
                    beginCommandedTurn(targets: [target], rightToLeft: forward, dragStart: start)
                    return
                }
                begin(targets: [target], rightToLeft: forward)
                if let turnView {
                    turnView.beginDragging(at: start)
                    hasFingerLift = true
                    paperHaptics.begin(distance: turnDistance, visible: view.window != nil, location: recognizer.location(in: view))
                    progress = turnView.drag(translation: translation)
                    turnView.update(progress: progress)
                    phase = .dragging
                    settle = nil
                    startDisplayLink()
                }
            case .changed:
                guard let turnView, phase == .dragging else { return }
                let rawTranslation = recognizer.translation(in: view).x
                if abs(rawTranslation - lastDragTranslation) >= 0.5 {
                    lastDragTranslation = rawTranslation
                    lastDragTime = CACurrentMediaTime()
                }
                progress = turnView.drag(translation: dragTranslation)
                turnView.update(progress: progress)
                let motion = recognizer.velocity(in: view)
                let speed = hypot(motion.x, motion.y) * (motion.x < 0 ? -1 : 1)
                paperHaptics.update(progress: progress, velocity: speed, location: recognizer.location(in: view))
            case .ended:
                if let heldTurn, heldTurn.dragStart != nil {
                    let velocity = recognizer.velocity(in: view).x * (heldTurn.rightToLeft ? -1 : 1)
                    let travel = recognizer.translation(in: view).x * (heldTurn.rightToLeft ? -1 : 1)
                    heldTurn.release = (HonbakoPageTurnIntent.shouldComplete(
                        progress: max(0, min(1, travel / turnDistance)), velocity: velocity,
                        distance: turnDistance, translation: travel), velocity)
                    return
                }
                guard turnView != nil, phase == .dragging else { return }
                let velocity = CACurrentMediaTime() - lastDragTime > 0.12 ? 0
                    : recognizer.velocity(in: view).x * (turnsRightToLeft ? -1 : 1)
                let travel = caughtTurn ? nil : recognizer.translation(in: view).x * (turnsRightToLeft ? -1 : 1)
                let committed = caughtTurn && abs(velocity) <= 140 ? progress >= 0.5
                    : HonbakoPageTurnIntent.shouldComplete(progress: progress, velocity: velocity, distance: turnDistance, translation: travel)
                releaseFingerLift(velocity: velocity, cancelled: !committed)
                animate(to: committed ? 1 : 0, velocity: velocity, released: true)
            case .cancelled, .failed:
                if let heldTurn, heldTurn.dragStart != nil { heldTurn.release = (false, 0); return }
                releaseFingerLift(velocity: 0, cancelled: true)
                if turnView != nil, phase == .dragging { animate(to: 0, velocity: 0, released: true) }
            default: break
        }
    }

    private func isPrepared(current: UIViewController, target: UIViewController, rightToLeft: Bool) -> Bool {
        guard let old = cachedPrints(of: [current]) else { return false }
        stageForSnapshot(target)
        let new = cachedPrints(of: [target])
        unstage([target])
        guard let new else { return false }
        return preparedArtwork(old: old, new: new, rightToLeft: rightToLeft) != nil
    }

    private func liftUnderFinger(from start: CGPoint, release: (committed: Bool, velocity: CGFloat)?) {
        guard let turnView else { return }
        if let release {
            hasFingerLift = false
            animate(to: release.committed ? 1 : 0, velocity: release.velocity, released: true)
            return
        }
        disarmWatchdog()
        turnView.beginDragging(at: start)
        hasFingerLift = true
        paperHaptics.begin(distance: turnDistance, visible: view.window != nil, location: hand.location(in: view))
        catchUpStart = CACurrentMediaTime()
        progress = turnView.drag(translation: dragTranslation)
        turnView.update(progress: progress)
        phase = .dragging
        settle = nil
        startDisplayLink()
    }

    private var dragTranslation: CGPoint {
        let travel = hand.translation(in: content)
        guard let catchUpStart else { return travel }
        let reached = Self.caughtUp(after: CACurrentMediaTime() - catchUpStart)
        if reached >= 1 { self.catchUpStart = nil }
        return CGPoint(x: travel.x * reached, y: travel.y * reached)
    }

    static func caughtUp(after elapsed: CFTimeInterval) -> CGFloat {
        let time = min(1, max(0, elapsed / catchUpDuration))
        return CGFloat(time * time * (3 - 2 * time))
    }

    private func catchTurn(_ recognizer: any HonbakoPageHand) {
        guard let turnView else { return }
        settle = nil
        phase = .dragging
        catchUpStart = nil
        disarmWatchdog()
        caughtTurn = true
        turnView.catchDragging(translation: recognizer.translation(in: content), progress: progress)
        lastDragTranslation = recognizer.translation(in: view).x
        lastDragTime = CACurrentMediaTime()
        hasFingerLift = true
        if !turnHapticPlayed {
            paperHaptics.begin(distance: turnDistance, visible: view.window != nil, location: recognizer.location(in: view))
            paperHaptics.update(progress: progress, velocity: 0)
        }
        startDisplayLink()
    }

    @discardableResult func finishSettlingTurnEarly() -> Bool {
        if let heldTurn, journey == nil { proceed(heldTurn, hurried: true) }
        guard journey == nil, turnView != nil, phase == .settling, let settle, settle.to == 1 else { return false }
        #if DEBUG
        ReaderSpreadDebugLog.note(String(format: "TURN land early at progress %.2f", progress))
        #endif
        finish(completed: true, trailing: true)
        return true
    }

    static func landing(followedBy progress: CGFloat, laysPageDown: Bool) -> CGFloat {
        min(1, max(0, progress) * (laysPageDown ? 6 : 2.25))
    }

    func landTrailingLeaves() {
        guard !trailingLeaves.isEmpty else { return }
        removeTrailingLeaf()
        if turnView == nil, journey == nil, heldTurn == nil { stopDisplayLink() }
    }

    private func layLeafBase() {
        guard !trailingLeaves.isEmpty else { turnView?.showStationary(nil); return }
        let sameWay = trailingLeaves.allSatisfy { $0.view.isPaired && $0.rightToLeft == turnsRightToLeft }
        if let turnView, turnView.isPaired, sameWay {
            turnView.showStationary(trailingLeaves[0].view.restingStationary)
            for trailing in trailingLeaves { trailing.view.showStationary(nil, hidden: true) }
        } else {
            turnView?.showStationary(nil)
            for (index, trailing) in trailingLeaves.enumerated() { trailing.view.showStationary(nil, hidden: index > 0) }
        }
    }

    private func removeTrailingLeaf() {
        for trailing in trailingLeaves { trailing.view.removeFromSuperview() }
        trailingLeaves.removeAll()
        turnView?.showStationary(nil)
    }

    private func releaseFingerLift(velocity: CGFloat, cancelled: Bool) {
        guard hasFingerLift else { return }
        hasFingerLift = false
        guard !turnHapticPlayed else { paperHaptics.cancel(); return }
        turnHapticPlayed = !cancelled
        paperHaptics.release(velocity: velocity, cancelled: cancelled)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === curlPan, journey == nil,
              heldTurn != nil || turnView == nil || phase == .settling || remoteHand != nil else { return false }
        let velocity = curlPan.velocity(in: view)
        guard abs(velocity.x) > abs(velocity.y) * 1.05 else { return false }
        var touched = content.hitTest(curlPan.location(in: content), with: nil)
        while let candidate = touched {
            if let zoom = candidate as? ZoomableScrollView,
               zoom.zoomScale > zoom.minimumZoomScale + 0.02 { return false }
            touched = candidate.superview
        }
        dropRemoteHand()
        paperHaptics.prepare(in: view)
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPanGestureRecognizer
    }

    private func animate(to target: CGFloat, velocity: CGFloat, released: Bool = false) {
        guard let turnView else { return }
        let remaining = abs(target - progress)
        let duration = released
            ? HonbakoPageTurnIntent.releaseDuration(remaining: remaining, velocity: velocity)
            : max(0.16, min(0.52, Double(remaining) * 0.48))
        let rate = released ? turnView.progressRate(at: progress, velocity: velocity) : 0
        settle = HonbakoPageTurnSettle(from: progress, to: target, velocity: rate, duration: duration)
        animationStart = CACurrentMediaTime()
        phase = .settling
        startDisplayLink()
        armWatchdog()
    }

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        #if DEBUG
        ReaderSpreadDebugLog.watchMainThread()
        #endif
        let link = CADisplayLink.following(view, target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = ReaderPageTurnCadence.preferredRange(
            maximumFramesPerSecond: view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTick = 0
    }

    private func armWatchdog() {
        animationWatchdog?.cancel()
        let identity = UUID()
        animationIdentity = identity
        animationWatchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard let self, animationIdentity == identity, displayLink != nil else { return }
            if turnView != nil, phase == .settling, settle?.to == 1 {
                finish(completed: true)
            } else {
                cancelCurrentTurn()
            }
        }
    }

    private func disarmWatchdog() {
        animationIdentity = UUID()
        animationWatchdog?.cancel()
        animationWatchdog = nil
    }

    private func stopDisplayLink() {
        disarmWatchdog()
        guard trailingLeaf == nil, heldTurn == nil else { return }
        displayLink?.invalidate()
        displayLink = nil
    }

    private var turnDistance: CGFloat {
        turnView?.dragDistance ?? max(1, content.bounds.width * 0.75)
    }

    @objc private func tick(_ link: CADisplayLink) {
        let interval = lastTick > 0 ? min(0.05, max(0, link.timestamp - lastTick)) : 0
        #if DEBUG
        if lastTick > 0, link.timestamp - lastTick > 0.025 {
            ReaderSpreadDebugLog.note(String(format: "FRAME gap %.0f ms turning %d landing %d held %d", (link.timestamp - lastTick) * 1000,
                                             turnView != nil ? 1 : 0, trailingLeaves.count, heldTurn != nil ? 1 : 0))
        }
        #endif
        lastTick = link.timestamp
        if !trailingLeaves.isEmpty {
            var laid = false
            while let oldest = trailingLeaves.first, oldest.view.lastProgress >= 1 {
                trailingLeaves.removeFirst().view.removeFromSuperview()
                laid = true
            }
            if laid { layLeafBase() }
            var follower: (progress: CGFloat, rightToLeft: Bool)?
            if turnView != nil {
                follower = (phase == .settling ? settle?.progress(at: link.timestamp - animationStart) ?? progress : progress,
                            turnsRightToLeft)
            }
            for trailing in trailingLeaves.reversed() {
                let elapsed = link.timestamp - trailing.start
                var landing = trailing.settle.isFinished(at: elapsed) ? 1 : trailing.settle.progress(at: elapsed)
                if let follower, follower.rightToLeft == trailing.rightToLeft {
                    landing = max(landing, Self.landing(followedBy: follower.progress, laysPageDown: trailing.view.laysPageDown))
                }
                landing = min(1, max(landing, trailing.view.lastProgress))
                follower = (landing, trailing.rightToLeft)
                guard trailing.view.lastProgress < 1 else { continue }
                trailing.view.advance(by: interval, progress: landing)
                trailing.view.update(progress: landing)
            }
            if trailingLeaves.isEmpty, turnView == nil, journey == nil, heldTurn == nil { stopDisplayLink(); return }
        }
        if let journey { tickJourney(journey, timestamp: link.timestamp); return }
        if let heldTurn {
            proceed(heldTurn)
            guard self.heldTurn == nil else { return }
        }
        refreshArrivedPrints()
        guard let turnView else {
            if trailingLeaf == nil { stopDisplayLink() }
            return
        }
        switch phase {
            case .dragging:
                let held = progress
                if catchUpStart != nil { progress = turnView.drag(translation: dragTranslation) }
                let moved = turnView.advance(by: interval, progress: progress)
                progress = turnView.resolveDrag()
                if moved || abs(progress - held) > 0.00001 { turnView.update(progress: progress) }
            case .settling:
                guard let settle else { return }
                #if DEBUG
                debugNoteArrivals()
                #endif
                let elapsed = link.timestamp - animationStart
                progress = settle.progress(at: elapsed)
                turnView.advance(by: interval, progress: progress)
                turnView.update(progress: progress)
                if settle.isFinished(at: elapsed) { finish(completed: settle.to == 1) }
            case .idle: break
        }
    }

    private func finish(completed: Bool, trailing: Bool = false) {
        let previous = displayedControllers
        #if DEBUG
        ReaderSpreadDebugLog.note("TURN end completed \(completed) showing [\(Self.debugLeaves(completed ? pendingControllers : displayedControllers))]")
        #endif
        let leaf = turnView, landing = settle
        let elapsed = CACurrentMediaTime() - animationStart
        let completion = completionHandler
        let wasInteractive = interactive
        completionHandler = nil
        turnView = nil
        settle = nil
        phase = .idle
        hasFingerLift = false
        catchUpStart = nil
        interactive = false
        caughtTurn = false
        heldTurn?.paper?.cancel()
        heldTurn = nil
        turnPrints = nil
        CATransaction.begin()
        if completed, trailing, let leaf, let landing, progress < 1, view.window != nil {
            while trailingLeaves.count >= Self.trailingLeafLimit {
                trailingLeaves.removeFirst().view.removeFromSuperview()
                #if DEBUG
                debugDroppedLeaves += 1
                #endif
            }
            #if DEBUG
            debugTrailingLifts.append(progress)
            #endif
            leaf.becomeTrailingLeaf()
            content.bringSubviewToFront(leaf)
            trailingLeaves.append(TrailingLeaf(view: leaf, settle: HonbakoPageTurnSettle(from: progress, to: 1,
                velocity: landing.velocity(at: elapsed),
                duration: min(Self.trailingLeafDuration + 0.1 * Double(1 - progress), max(0.03, landing.duration - elapsed))),
                start: CACurrentMediaTime(), rightToLeft: turnsRightToLeft))
            layLeafBase()
        } else {
            leaf?.removeFromSuperview()
        }
        stopDisplayLink()
        if completed, refreshingPaper != nil {
            loadingTargetLeaves += farFaceLeaves.filter { leaf in !loadingTargetLeaves.contains { $0 === leaf } }
        }
        farFaceLeaves = []
        if completed { replace(with: pendingControllers) }
        else {
            for controller in pendingControllers where !displayedControllers.contains(where: { $0 === controller }) { controller.leaveHost() }
            for controller in displayedControllers { controller.view.isHidden = false }
            loadingTargetLeaves = []
        }
        pendingControllers = []
        for trailing in trailingLeaves { content.bringSubviewToFront(trailing.view) }
        if !trailingLeaves.isEmpty { layLeafBase() }
        CATransaction.commit()
        schedulePrewarm()
        if wasInteractive {
            delegate?.pageViewController?(self, didFinishAnimating: true,
                                         previousViewControllers: previous, transitionCompleted: completed)
        } else { completion?(completed) }
    }
}

#if DEBUG
private final class HonbakoFirstFrameObserver: NSObject {
    private let fired: (CADisplayLink) -> Void
    private var link: CADisplayLink?

    init(fired: @escaping (CADisplayLink) -> Void) {
        self.fired = fired
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        link.invalidate()
        self.link = nil
        fired(link)
    }
}
#endif
