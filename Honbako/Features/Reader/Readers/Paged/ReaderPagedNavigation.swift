import UIKit

@MainActor
final class ReaderPagedNavigationState {
    var generation = 0
    var presentation: (spreads: Bool, curl: Bool, mode: ReadingMode)?
    weak var priorityGesture: UIGestureRecognizer?
    let observedGestures = NSHashTable<UIGestureRecognizer>.weakObjects()
    let prioritizedGestures = NSHashTable<UIGestureRecognizer>.weakObjects()
    var gestureObserver: ReaderPagedGestureObserver?
    let slideHaptics = HonbakoPaperHaptics(inputMode: "portraitSlide")
    var slideRelease: CGFloat?
    weak var slidePan: UIPanGestureRecognizer?
    var committed: UIViewController?
    var finishMove: ((Bool) -> Void)?
    let slide = HonbakoPageSlide()
    var pagesRunOn = false
    weak var laidPage: UIViewController?
    var fingerSlideWatch: Task<Void, Never>?
    var preparedDisplay: (requested: Int, canonical: Int, half: Int, chapterKey: String?)?
    var layoutSize: CGSize?
    var slidingTo: (target: UIViewController, page: Int, focus: Int?)?
    var deferredWideLeaves: [ReaderPageViewController] = []
    var releaseAfterTurn = false
    var travellingBack = false
    var lastSettledPage: Int?
    var neighboursChangedDuringTurn = false
}

@MainActor
final class ReaderPagedGestureObserver: NSObject {
    weak var reader: ReaderPagedViewController?

    init(reader: ReaderPagedViewController) {
        self.reader = reader
    }

    @objc func observe(_ gesture: UIGestureRecognizer) {
        guard let reader else { return }
        if gesture.state == .began { reader.host?.take(.touched) }
        if let pan = gesture as? UIPanGestureRecognizer { reader.updateSlideHaptics(for: pan) }
    }
}

extension ReaderPagedViewController: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    private var presentation: HonbakoReaderPresentation {
        HonbakoReaderPresentation.resolve(viewport: view.bounds.size, readingMode: readingMode,
                                       reduceMotion: reduceMotionEnabled())
    }

    var pairsPages: Bool { isViewLoaded && presentation.usesDoublePages }
    var honbakoEffectivePageSizing: ReaderPageSizing { presentation.pageSizing }

    var statusBarStyle: UIStatusBarStyle {
        guard isViewLoaded, HonbakoDisplayCanvas.paperAvoidsDisplayCutout(in: view),
              let paper = canvasEdges.colors?.top else { return .default }
        let brightness = Double(paper.red) * 0.2126 + Double(paper.green) * 0.7152 + Double(paper.blue) * 0.0722
        return brightness > 127.5 ? .darkContent : .lightContent
    }

    var pagerFrame: CGRect {
        if view.window == nil, let frame = pagerRestingFrame, navigation.layoutSize == view.bounds.size { return frame }
        return HonbakoReaderPresentation.contentFrame(in: view.bounds,
            safeAreaInsets: view.window?.safeAreaInsets ?? view.safeAreaInsets,
            avoidsDisplayCutout: HonbakoDisplayCanvas.paperAvoidsDisplayCutout(in: view))
    }

    var pagerRestingFrame: CGRect? {
        guard let pagerView = pager?.view else { return nil }
        let size = pagerView.bounds.size
        return CGRect(x: pagerView.center.x - size.width / 2, y: pagerView.center.y - size.height / 2,
                      width: size.width, height: size.height)
    }

    func updatePagerLayout(rebuild: Bool = false, restorePage: Bool = true) {
        let next = presentation
        let frame = pagerFrame
        let previous = navigation.presentation
        let needsPager = rebuild || pager == nil || previous?.spreads != next.usesDoublePages
            || previous?.curl != next.usesCustomCurl || previous?.mode != readingMode
        if needsPager {
            if turning || navigation.finishMove != nil { stopMove(restore: false) }
            if previous?.spreads == true, !next.usesDoublePages {
                for leaf in pageViewControllers { leaf.bookBindingEdge = .none }
            }
            if previous?.mode != readingMode { graph.spreads.removeAll() }
            navigation.presentation = (next.usesDoublePages, next.usesCustomCurl, readingMode)
            if let previous, previous.spreads != next.usesDoublePages || previous.mode != readingMode {
                reshapePreviews()
                graph.spreads.removeAll()
                graph.plan = nil
            }
            rebuildBookPlan()
            installPager(for: next, frame: frame)
            if restorePage, !pageViewControllers.isEmpty {
                let selected = canonicalFocus.map { focus in
                    actualPageIndex(from: currentPage) == focus ? currentPage : showPageNumber(forCanonicalPage: focus)
                } ?? currentPage
                showWithoutReporting(selected)
                if previous != nil { reportRestoredPages() }
            }
        } else if let pagerView = pager?.view, pagerRestingFrame != frame {
            let moving = turning || navigation.finishMove != nil
            if moving, navigation.layoutSize == view.bounds.size {
            } else {
                if moving { stopMove(restore: true) }
                navigation.slide.stop()
                pagerView.bounds = CGRect(origin: pagerView.bounds.origin, size: frame.size)
                pagerView.center = CGPoint(x: frame.midX, y: frame.midY)
            }
        }
        if pagerRestingFrame == frame { navigation.layoutSize = view.bounds.size }
        bookSpine.frame = pagerRestingFrame ?? frame
        bookSpine.isHidden = !next.usesDoublePages
        updateCanvasEdges()
    }

    func turnDidSettle() {
        guard isViewLoaded else { return }
        view.setNeedsLayout()
        if navigation.releaseAfterTurn {
            Task { @MainActor [weak self] in self?.releaseDistantPagesAfterTurn() }
        }
        guard !navigation.deferredWideLeaves.isEmpty || navigation.neighboursChangedDuringTurn else { return }
        Task { @MainActor [weak self] in self?.applyDeferredWideLeaves() }
    }

    func replacePagerForGraphChange(at showPageNumber: Int) {
        guard isViewLoaded else { return }
        updatePagerLayout(rebuild: true, restorePage: false)
        showWithoutReporting(showPageNumber)
    }

    private func installPager(for presentation: HonbakoReaderPresentation, frame: CGRect) {
        navigation.committed = nil
        navigation.slide.stop()
        if let old = pager {
            old.delegate = nil
            old.dataSource = nil
            for controller in old.viewControllers ?? [] {
                (controller as? ReaderBookSpreadViewController)?.releaseLeaves()
                controller.leaveHost()
            }
            old.leaveHost()
        }
        let controller: UIPageViewController
        if presentation.usesCustomCurl {
            controller = HonbakoPageCurlViewController(readingMode: readingMode)
        } else {
            controller = UIPageViewController(transitionStyle: .scroll,
                navigationOrientation: readingMode == .vertical ? .vertical : .horizontal, options: nil)
            controller.view.accessibilityIdentifier = "honbako.reader.slide"
        }
        pager = controller
        addChild(controller)
        controller.view.frame = frame
        controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if bookSpine.superview === view {
            view.insertSubview(controller.view, aboveSubview: bookSpine)
        } else {
            view.addSubview(controller.view)
        }
        controller.didMove(toParent: self)
        controller.dataSource = self
        controller.delegate = self
        (controller as? HonbakoPageCurlViewController)?.onTurnUnavailable = { [weak self] after in
            guard let self else { return }
            honbakoReachedEdge(forward: after == (readingMode != .rtl), bounce: true)
        }
        registerPagerGestures()
    }

    func showLandedPages(at showPageNumber: Int) { showWithoutReporting(showPageNumber) }

    private func showWithoutReporting(_ showPageNumber: Int) {
        guard let pager, let target = controller(forDisplayPage: showPageNumber) else {
            navigation.committed = nil
            return
        }
        loadVisiblePages([target])
        mount(target)
        navigation.slide.stop()
        pager.setViewControllers([target], direction: .forward, animated: false)
        navigation.committed = target
        currentPage = committedDisplayPage(for: target, requested: showPageNumber)
        navigation.slide.pageRests(in: pager)
        registerPagerGestures()
        updateJapaneseLearningVisibility()
    }

    func honbakoGivePriority(to gesture: UIGestureRecognizer) {
        if navigation.priorityGesture !== gesture { navigation.prioritizedGestures.removeAllObjects() }
        navigation.priorityGesture = gesture
        registerPagerGestures()
    }

    private func registerPagerGestures() {
        guard let pager else { return }
        HonbakoReaderGesturePolicy.reservePinches(in: pager.view)
        let observer = navigation.gestureObserver ?? ReaderPagedGestureObserver(reader: self)
        navigation.gestureObserver = observer
        var gestures = pager.gestureRecognizers
        navigation.slidePan = slidingPages?.panGestureRecognizer
        var views = [pager.view!]
        while let child = views.popLast() {
            if let scroll = child as? UIScrollView { gestures.append(scroll.panGestureRecognizer) }
            views.append(contentsOf: child.subviews)
        }
        for gesture in gestures {
            if let priority = navigation.priorityGesture, priority !== gesture,
               !navigation.prioritizedGestures.contains(gesture) {
                gesture.require(toFail: priority)
                navigation.prioritizedGestures.add(gesture)
            }
            if !navigation.observedGestures.contains(gesture) {
                gesture.addTarget(observer, action: #selector(ReaderPagedGestureObserver.observe(_:)))
                navigation.observedGestures.add(gesture)
            }
        }
    }

    fileprivate func updateSlideHaptics(for pan: UIPanGestureRecognizer) {
        guard pan === navigation.slidePan, let surface = pager?.view else { return }
        let vertical = readingMode == .vertical
        let distance = max(1, vertical ? surface.bounds.height : surface.bounds.width)
        let location = pan.location(in: surface)
        let velocity = pan.velocity(in: surface)
        let speed = vertical ? velocity.y : velocity.x
        switch pan.state {
            case .began:
                navigation.slideRelease = nil
                if let visible = pager?.viewControllers?.first {
                    let after = (vertical ? velocity.y : velocity.x) < 0
                    let forward = after == (readingMode != .rtl)
                    if adjacent(to: visible, forward: forward, loading: false) == nil {
                        honbakoReachedEdge(forward: forward, bounce: false)
                    }
                }
                navigation.slideHaptics.prepare(in: surface)
                navigation.slideHaptics.begin(distance: distance, visible: surface.window != nil, location: location)
            case .changed:
                let translation = pan.translation(in: surface)
                let progress = abs(vertical ? translation.y : translation.x) / distance
                navigation.slideHaptics.update(progress: progress, velocity: speed, location: location)
            case .ended:
                navigation.slideRelease = speed
            case .cancelled, .failed:
                navigation.slideRelease = nil
                navigation.slideHaptics.release(velocity: speed, cancelled: true)
            default: break
        }
    }

    private func mount(_ controller: UIViewController) {
        (controller as? ReaderBookSpreadViewController)?.attachLeaves()
        controller.view.isHidden = false
    }

    private func loadVisiblePages(_ controllers: [UIViewController]) {
        for page in controllers.flatMap(displayPages(in:)) { loadPage(at: page) }
    }

    func getPageController(before controller: UIViewController) -> UIViewController? {
        adjacent(to: controller, forward: false)
    }

    func getPageController(after controller: UIViewController) -> UIViewController? {
        adjacent(to: controller, forward: true)
    }

    func adjacent(to controller: UIViewController, forward: Bool, loading: Bool = true) -> UIViewController? {
        if !forward, controller === graph.indexLeaf { return nil }
        let pages = displayPages(in: controller)
        guard let edge = forward ? pages.max() : pages.min() else { return nil }
        let step = forward ? 1 : -1
        var page = edge + step
        let lowest = min(firstDisplayPage, 1 - graph.previousPreviews.count)
        let highest = displayPageCount + graph.nextPreviews.count
        while (lowest...highest).contains(page) {
            guard let candidate = self.controller(forDisplayPage: page) else { return nil }
            if candidate !== controller {
                if showsOnlyPreview(candidate), !previewIsPrinted(candidate) {
                    if loading { loadVisiblePages([candidate]) }
                    return nil
                }
                guard loading else { return candidate }
                loadVisiblePages([candidate])
                if !(pager is HonbakoPageCurlViewController) { mount(candidate) }
                return candidate
            }
            page += step
        }
        return nil
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard pageViewController === pager else { return nil }
        let page = adjacent(to: viewController, forward: readingMode == .rtl)
        layIfRunningOn(page, beside: viewController, before: true)
        return page
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard pageViewController === pager else { return nil }
        let page = adjacent(to: viewController, forward: readingMode != .rtl)
        layIfRunningOn(page, beside: viewController, before: false)
        return page
    }

    func pageViewController(_ pageViewController: UIPageViewController,
                            willTransitionTo pendingViewControllers: [UIViewController]) {
        guard pageViewController === pager else { return }
        navigation.pagesRunOn = false
        landSlide()
        guard pageViewController === pager, navigation.finishMove == nil else { return }
        loadVisiblePages(pendingViewControllers)
        turning = true
        updateJapaneseLearningVisibility()
        host?.take(.turning)
        watchFingerSlide()
    }

    private func layIfRunningOn(_ page: UIViewController?, beside shown: UIViewController, before: Bool) {
        guard navigation.pagesRunOn, let page, page.parent == nil, let pages = slidingPages,
              let place = shown.viewIfLoaded?.superview, place.superview === pages else { return }
        let vertical = readingMode == .vertical
        let length = vertical ? place.bounds.height : place.bounds.width
        let beside = place.frame.offsetBy(dx: vertical ? 0 : before ? -length : length, dy: vertical ? before ? -length : length : 0)
        guard let slot = pages.subviews.first(where: {
            $0.subviews.isEmpty && abs($0.frame.minX - beside.minX) < 1 && abs($0.frame.minY - beside.minY) < 1
        }) else { return }
        navigation.laidPage = page
        page.view.frame = slot.bounds
        slot.addSubview(page.view)
    }

    private func takeBackLaidPage() {
        navigation.pagesRunOn = false
        guard let page = navigation.laidPage else { return }
        navigation.laidPage = nil
        if page.parent == nil { page.viewIfLoaded?.removeFromSuperview() }
    }

    private var pagesAreBetweenPlaces: Bool {
        guard let pages = slidingPages else { return false }
        let vertical = readingMode == .vertical
        let length = vertical ? pages.bounds.height : pages.bounds.width
        guard length > 0 else { return false }
        let past = abs((vertical ? pages.contentOffset.y : pages.contentOffset.x).remainder(dividingBy: length))
        return past > 0.5
    }

    private var slidingPages: UIScrollView? {
        pager is HonbakoPageCurlViewController ? nil : pager?.view.subviews.lazy.compactMap { $0 as? UIScrollView }.first
    }

    var fingerMovesPages: Bool {
        slidingPages.map { $0.isTracking || $0.isDragging || $0.isDecelerating } ?? false
    }

    private func watchFingerSlide() {
        navigation.fingerSlideWatch?.cancel()
        guard slidingPages != nil else { return }
        let generation = navigation.generation
        navigation.fingerSlideWatch = Task { [weak self] in
            var rested = 0, place: CGPoint?
            while rested < 12 {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled, turning, navigation.finishMove == nil, generation == navigation.generation else { return }
                let now = slidingPages?.contentOffset
                rested = fingerMovesPages || now != place ? 0 : rested + 1
                place = now
            }
            self?.stopMove(restore: true)
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        if pageViewController === pager, let speed = navigation.slideRelease {
            navigation.slideRelease = nil
            navigation.slideHaptics.release(velocity: speed, cancelled: !completed)
        }
        if pageViewController === pager {
            takeBackLaidPage()
            navigation.pagesRunOn = completed && pagesAreBetweenPlaces
        }
        guard pageViewController === pager, navigation.finishMove == nil else { return }
        turning = false
        if completed, let visible = pager?.viewControllers, let first = visible.first {
            canonicalFocus = nil
            navigation.committed = first
            currentPage = visible.flatMap(displayPages(in:)).min() ?? currentPage
            settled(on: visible)
            if let pager { navigation.slide.pageRests(in: pager) }
        }
        updateJapaneseLearningVisibility()
        registerPagerGestures()
    }

    var honbakoPageAhead: ReaderPageView? {
        guard let visible = pager?.viewControllers?.first else { return nil }
        return (adjacent(to: visible, forward: true, loading: false) as? ReaderPageViewController)?.pageView
    }

    func turn(left: Bool) { moveAdjacent(forward: left == (readingMode == .rtl)) }

    private func moveAdjacent(forward: Bool) {
        if chapterAd.isShowing { return honbakoLeaveChapterAd(forward: forward) }
        #if DEBUG
        ReaderSpreadDebugLog.note("NAV adjacent forward \(forward) turning \(turning)")
        #endif
        if turning { (pager as? HonbakoPageCurlViewController)?.finishSettlingTurnEarly() }
        guard !turning, let pager, let visible = pager.viewControllers?.first else { return }
        let next = adjacent(to: visible, forward: forward)
        #if DEBUG
        ReaderSpreadDebugLog.note("NAV adjacent found \(next != nil)")
        #endif
        guard let next else {
            honbakoReachedEdge(forward: forward, bounce: true)
            return
        }
        guard let page = displayPages(in: next).min() else { return }
        navigation.travellingBack = !forward
        let shown = displayPages(in: next).filter { $0 >= 1 && $0 <= displayPageCount }
        if let first = shown.min() { loadNeighbourhood(around: first, visibleCount: shown.count) }
        canonicalFocus = nil
        let animated = UserDefaults.standard.bool(forKey: "Reader.animatePageTransitions")
        navigate(pager, to: next, page: page, animated: animated, completion: nil)
    }

    func honbakoIsDisplayPageVisible(_ page: Int) -> Bool {
        (pager?.viewControllers ?? []).flatMap(displayPages(in:)).contains(page)
    }

    func go(toPage page: Int) {
        canonicalFocus = actualPageIndex(from: page)
        move(toPage: page, animated: false)
    }

    func honbakoMove(toCanonicalPage page: Int) {
        guard !pageList.pages.isEmpty else { return }
        let canonical = min(max(1, page), pageList.pages.count)
        canonicalFocus = canonical
        move(toPage: showPageNumber(forCanonicalPage: canonical), animated: false)
    }

    func move(toPage: Int, animated: Bool, resetGesture: Bool = true, didComplete: ((Bool) -> Void)? = nil) {
        if turning, resetGesture { stopMove(restore: true) }
        guard !turning else { didComplete?(false); return }
        let page = min(max(firstDisplayPage, toPage), max(firstDisplayPage, displayPageCount))
        if !isViewLoaded { loadViewIfNeeded() }
        if pager == nil { updatePagerLayout(restorePage: false) }
        guard let pager, let target = controller(forDisplayPage: page) else { didComplete?(false); return }
        loadVisiblePages([target])
        navigate(pager, to: target, page: page, animated: animated, completion: didComplete)
    }

    private func navigate(_ pager: UIPageViewController, to target: UIViewController, page: Int, animated: Bool,
                          focus: Int? = nil, completion: ((Bool) -> Void)?) {
        let direction = navigationDirection(forward: page >= currentPage)
        let sameSurface = pager.viewControllers?.first === target
        let willAnimate = animated && pager.viewControllers?.first != nil && !sameSurface
        if !willAnimate {
            if !sameSurface {
                mount(target)
                navigation.slide.stop()
                pager.setViewControllers([target], direction: direction, animated: false)
            }
            commit(target, requestedPage: page, focus: focus)
            completion?(true)
            return
        }

        let generation = navigation.generation
        navigation.slideRelease = nil
        navigation.slideHaptics.cancel()
        navigation.finishMove = completion ?? { _ in }
        turning = true
        host?.take(.turning)
        updateJapaneseLearningVisibility()
        guard pager === self.pager, generation == navigation.generation else { return }

        guard pager is HonbakoPageCurlViewController else {
            navigation.slidingTo = (target, page, focus)
            navigation.slide.turn(pager, to: target, direction: direction, mount: { mount(target) }) { [weak self, weak pager] in
                guard let self, pager === self.pager, generation == navigation.generation else { return }
                landSlide()
            }
            updateCanvasEdges()
            return
        }
        mount(target)
        pager.setViewControllers([target], direction: direction, animated: true) { [weak self, weak pager] completed in
            guard let self, pager === self.pager, generation == navigation.generation,
                  let finish = navigation.finishMove else { return }
            navigation.finishMove = nil
            turning = false
            if completed { commit(target, requestedPage: page, focus: focus) }
            else { updateJapaneseLearningVisibility() }
            finish(completed)
        }
    }

    private func commit(_ target: UIViewController, requestedPage: Int, focus: Int?) {
        navigation.committed = target
        currentPage = committedDisplayPage(for: target, requested: requestedPage)
        if let focus { canonicalFocus = focus }
        settled(on: [target])
        if let pager { navigation.slide.pageRests(in: pager) }
        updateJapaneseLearningVisibility()
        registerPagerGestures()
    }

    private func committedDisplayPage(for target: UIViewController, requested: Int) -> Int {
        guard requested > 0, requested <= displayPageCount else { return requested }
        return displayPages(in: target).min() ?? requested
    }

    private func navigationDirection(forward: Bool) -> UIPageViewController.NavigationDirection {
        forward != (readingMode == .rtl) ? .forward : .reverse
    }

    func stopMoving() { stopMove(restore: true) }

    @discardableResult func honbakoLandSettlingTurn() -> Bool {
        if let curl = pager as? HonbakoPageCurlViewController { return curl.finishSettlingTurnEarly() }
        return landSlide()
    }

    @discardableResult private func landSlide() -> Bool {
        guard let sliding = navigation.slidingTo, let finish = navigation.finishMove else { return false }
        navigation.generation += 1
        navigation.slidingTo = nil
        navigation.finishMove = nil
        turning = false
        commit(sliding.target, requestedPage: sliding.page, focus: sliding.focus)
        finish(true)
        return true
    }

    func honbakoCommandTurn(left: Bool, play: @escaping (Bool) -> Void) {
        guard pager is HonbakoPageCurlViewController else {
            keyTurns.press(left: left, ready: { [weak self] in
                guard let self else { return true }
                return !fingerMovesPages && (!turning || navigation.slidingTo != nil)
            }, play: play)
            return
        }
        keyTurns.press(left: left, ready: { [weak self] in
            guard let self, let curl = pager as? HonbakoPageCurlViewController else { return true }
            if curl.isFollowingFinger { keyTurns.cancel() }
            return curl.takesNextCommandedTurn
        }, play: play)
    }

    private func stopMove(restore: Bool) {
        navigation.generation += 1
        navigation.slideRelease = nil
        navigation.slideHaptics.cancel()
        takeBackLaidPage()
        let completion = navigation.finishMove
        navigation.finishMove = nil
        let wasTurning = turning || completion != nil
        let wasSliding = navigation.slidingTo != nil
        navigation.slidingTo = nil
        if wasSliding { navigation.slide.stop() }
        turning = false
        if let curl = pager as? HonbakoPageCurlViewController {
            curl.cancelCurrentTurn()
        } else if wasTurning, restore {
            let committed = navigation.committed
            if !wasSliding { installPager(for: presentation, frame: pagerRestingFrame ?? view.bounds) }
            if let committed {
                navigation.committed = committed
                mount(committed)
                pager?.setViewControllers([committed], direction: .forward, animated: false)
                if let pager { navigation.slide.pageRests(in: pager) }
                registerPagerGestures()
                if wasSliding { updateCanvasEdges() }
            }
        }
        if isViewLoaded { updateJapaneseLearningVisibility() }
        completion?(false)
    }

    func honbakoPrepareDisplayPage(_ page: Int) async -> Bool {
        guard (1...max(1, displayPageCount)).contains(page), displayPageCount > 0 else { return false }
        let canonical = actualPageIndex(from: page)
        let half = page - showPageNumber(forCanonicalPage: canonical)
        navigation.preparedDisplay = (page, canonical, half, chapter?.key)
        return await prepareDestination(canonical: canonical, half: half)
    }

    func honbakoPrepareCanonicalPage(_ page: Int) async -> Bool {
        guard !pageList.pages.isEmpty else { return false }
        return await prepareDestination(canonical: min(max(1, page), pageList.pages.count), half: 0)
    }

    private func prepareDestination(canonical: Int, half: Int) async -> Bool {
        guard let chapter, pageList.chapter == chapter, graph.chapter == chapter else { return false }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        var warmedApproach = !pairsPages || !(pager is HonbakoPageCurlViewController)
        repeat {
            let display = showPageNumber(forCanonicalPage: canonical) + half
            guard graph.entries.indices.contains(display - 1) else { return false }
            let spread = controller(forDisplayPage: display)
            let pages = spread.map(displayPages(in:)) ?? [display]
            let imagePages = pages.filter { graph.entries.indices.contains($0 - 1) }
            for page in imagePages { loadPage(at: page) }
            if !warmedApproach {
                warmedApproach = true
                let edge = display < currentPage ? (pages.max() ?? display) : (pages.min() ?? display)
                let step = display < currentPage ? 1 : -1
                for offset in 1...Self.journeyApproachPages {
                    let page = edge + step * offset
                    guard page > 0, page <= displayPageCount, abs(page - currentPage) > 1 else { break }
                    loadPage(at: page)
                }
            }
            if !imagePages.isEmpty, imagePages.allSatisfy({ page in
                let leaf = graph.entries[page - 1].leaf
                return leaf.honbakoHasFinishedLoading && (leaf.pageView?.honbakoIsImageReady == true || leaf.honbakoImageLoadFailed)
            }) { return true }
            try? await Task.sleep(for: .milliseconds(12))
        } while !Task.isCancelled && self.chapter == chapter && pageList.chapter == chapter
            && graph.chapter == chapter && ContinuousClock.now < deadline
        return false
    }

    func honbakoAnimate(toDisplayPage page: Int) async -> Bool {
        guard page > 0, page <= displayPageCount else { return false }
        let prepared = navigation.preparedDisplay
        navigation.preparedDisplay = nil
        if let prepared, prepared.requested == page, prepared.chapterKey == chapter?.key {
            return await animateDestination(canonical: prepared.canonical, half: prepared.half)
        }
        let canonical = actualPageIndex(from: page)
        let half = page - showPageNumber(forCanonicalPage: canonical)
        return await animateDestination(canonical: canonical, half: half)
    }

    func honbakoAnimate(toCanonicalPage page: Int) async -> Bool {
        guard !pageList.pages.isEmpty else { return false }
        return await animateDestination(canonical: min(max(1, page), pageList.pages.count), half: 0)
    }

    private func animateDestination(canonical: Int, half: Int) async -> Bool {
        stopMove(restore: true)
        let generation = navigation.generation
        return await withTaskCancellationHandler {
            guard await prepareDestination(canonical: canonical, half: half),
                  !Task.isCancelled, generation == navigation.generation else { return false }
            rebuildBookPlan()
            let page = showPageNumber(forCanonicalPage: canonical) + half
            guard let pager, let target = controller(forDisplayPage: page) else { return false }
            if let curl = pager as? HonbakoPageCurlViewController, let visible = curl.viewControllers?.first,
               !honbakoIsDisplayPageVisible(page) {
                return await animateJourney(curl, from: visible, to: target, page: page,
                                            canonical: canonical, generation: generation)
            }
            return await withCheckedContinuation { continuation in
                navigate(pager, to: target, page: page, animated: true, focus: canonical) { continuation.resume(returning: $0) }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                guard let self, navigation.generation == generation else { return }
                stopMove(restore: true)
            }
        }
    }

    private func animateJourney(_ curl: HonbakoPageCurlViewController, from visible: UIViewController,
                                to target: UIViewController, page: Int, canonical: Int, generation: Int) async -> Bool {
        let forward = page >= currentPage
        let direction = navigationDirection(forward: forward)
        var route: [UIViewController] = []
        var controller = visible
        for _ in 0..<displayPageCount {
            guard let next = adjacent(to: controller, forward: forward, loading: false) else { break }
            route.append(next)
            if next === target { break }
            controller = next
        }
        guard route.last === target else { return false }
        let steps = journeyLeaves(route).map {
            HonbakoPageCurlViewController.JourneyStep(controllers: [$0], direction: direction)
        }
        return await withCheckedContinuation { continuation in
            navigation.finishMove = { continuation.resume(returning: $0) }
            turning = true
            updateJapaneseLearningVisibility()
            curl.animateJourney(through: steps, began: { [weak self] in self?.host?.take(.turning) },
                didCompleteStep: { [weak self] step, _ in
                    guard let self, generation == navigation.generation,
                          let visible = steps[step].controllers.first else { return }
                    let final = visible === target
                    canonicalFocus = final ? canonical : nil
                    let destination = final ? page : (displayPages(in: visible).min() ?? currentPage)
                    commit(visible, requestedPage: destination, focus: nil)
                    if !final { loadVisiblePages([target]) }
                }, completion: { [weak self] completed in
                    guard let self, generation == navigation.generation else { return }
                    let completion = navigation.finishMove
                    navigation.finishMove = nil
                    turning = false
                    updateJapaneseLearningVisibility()
                    completion?(completed)
                })
        }
    }

    private static let journeyLeafLimit = 7
    private static var journeyApproachPages: Int { journeyLeafLimit - 1 }

    private func journeyLeaves(_ route: [UIViewController]) -> [UIViewController] {
        guard route.count > Self.journeyLeafLimit, let target = route.last else {
            loadVisiblePages(route)
            return route
        }
        let passed = route.dropLast()
        let side = (Self.journeyLeafLimit - 1) / 2
        let leaving = Array(passed.prefix(side))
        let arriving = Array(passed.suffix(side))
        loadVisiblePages(leaving + arriving + [target])
        return (leaving + arriving).filter(isPrintedForJourney) + [target]
    }

    private func isPrintedForJourney(_ controller: UIViewController) -> Bool {
        displayPages(in: controller).filter { graph.entries.indices.contains($0 - 1) }.allSatisfy { page in
            let leaf = graph.entries[page - 1].leaf
            return leaf.honbakoHasFinishedLoading && (leaf.pageView?.honbakoIsImageReady == true || leaf.honbakoImageLoadFailed)
        }
    }
}
