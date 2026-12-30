import UIKit

@MainActor
final class ReaderShellControls {
    let toolbar = HonbakoReaderToolbar()
    let scrubber = HonbakoPageScrubber()
    var thumbnails: HonbakoPageThumbnailLoader?
    var wantsBars = false
    var imagesSuspended = true
    var inputSuspended = false
    var barsOutstay = false
    var requestedSide: UIRectEdge?
    var nativeItem: UIBarButtonItem?
    weak var nativeHost: UINavigationController?
    var scrubberTurns = 0
    var downloadedChapterKeys: Set<String> = []
    var downloadedChapterScan: Task<Void, Never>?
    var squeezeHold: Task<Void, Never>?
    var squeezeTap: Task<Void, Never>?
    var squeezeHeld = false
    var squeezeRepeated = false
    weak var zoomTap: UITapGestureRecognizer?
    weak var surfaceTap: UITapGestureRecognizer?
    weak var panelTap: UITapGestureRecognizer?
    weak var zoomHold: UILongPressGestureRecognizer?
    weak var heldZoom: ZoomableScrollView?
    var panelCursor: HonbakoPanelCursor?
    weak var panelZoom: ZoomableScrollView?
    var panelTask: Task<Void, Never>?
    var panelSharpening: Task<Void, Never>?
    var panelGeneration = 0
    var panelPageKey: String?
    var panelOwnTurn = false
    var panelLandingPending = false
    var panelTurnInFlight = false
    var panelsOn = false
    var panelStepsWaiting = 0
    var panelShownAt: ContinuousClock.Instant?
    var panelPlace: (key: String, down: CGFloat)?
    var panelsWait = false
    weak var panelSwipes: HonbakoPanelSwipeView?
    var panelClue: UIViewController?
    lazy var panelNote = HonbakoReaderChapterHUD()
}

extension ReaderViewController {
    var barsHidden: Bool {
        !controls.wantsBars || honbakoIsPreparingOpening || controls.inputSuspended || honbakoIsClosing && !controls.barsOutstay
    }

    var acceptsReaderInput: Bool {
        !honbakoIsPreparingOpening && !honbakoIsClosing && !controls.inputSuspended && presentedViewController == nil
    }

    private var verticalControls: Bool {
        kind != .text && readingMode.scrolls
    }

    func installReaderControls() {
        let toolbar = controls.toolbar
        let scrubber = controls.scrubber
        controls.thumbnails = HonbakoPageThumbnailLoader(mangaKey: manga.key)
        refreshDownloadedChapterKeys()
        view.addSubview(toolbar)
        toolbar.mount(scrubber)
        scrubber.previewContainer = view
        toolbar.close = { [weak self] in self?.close() }
        toolbar.chapters = { [weak self] in self?.openChapterList() }
        toolbar.visibilityDidChange = { [weak self] _ in self?.updateReaderControlAccessibility() }

        scrubber.imageProvider = { [weak self] page in await self?.filmstripImage(page, forHover: false) }
        scrubber.cachedImageProvider = { [weak self] page in self?.cachedFilmstripImage(page, forHover: false) }
        scrubber.hoverImageProvider = { [weak self] page in await self?.filmstripImage(page, forHover: true) }
        scrubber.cachedHoverImageProvider = { [weak self] page in self?.cachedFilmstripImage(page, forHover: true) }
        scrubber.landingSurface = { [weak self] in self?.reader?.viewIfLoaded }
        scrubber.isLandingReady = { [weak self] page in self?.filmstripLandingReady(page) ?? false }
        scrubber.onCommit = { [weak self] page in self?.commitFilmstripPage(page) }

        let tap = UITapGestureRecognizer(target: self, action: #selector(readerSurfaceTapped(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        let zoomTap = UITapGestureRecognizer(target: self, action: #selector(readerSurfaceDoubleTapped(_:)))
        zoomTap.numberOfTapsRequired = 2
        zoomTap.delegate = self
        zoomTap.cancelsTouchesInView = false
        view.addGestureRecognizer(zoomTap)
        tap.require(toFail: zoomTap)
        controls.zoomTap = zoomTap
        controls.surfaceTap = tap
        let panelTap = UITapGestureRecognizer(target: self, action: #selector(readerPanelSideTapped(_:)))
        panelTap.delegate = self
        panelTap.cancelsTouchesInView = false
        view.addGestureRecognizer(panelTap)
        controls.panelTap = panelTap
        let zoomHold = UILongPressGestureRecognizer(target: self, action: #selector(readerSurfaceHeld(_:)))
        zoomHold.minimumPressDuration = 0.35
        zoomHold.delegate = self
        view.addGestureRecognizer(zoomHold)
        controls.zoomHold = zoomHold

        let offset = UITapGestureRecognizer(target: self, action: #selector(shiftSpread))
        offset.numberOfTouchesRequired = 2
        offset.numberOfTapsRequired = 2
        offset.cancelsTouchesInView = false
        offset.delegate = self
        view.addGestureRecognizer(offset)

        let pencil = UIPencilInteraction()
        pencil.delegate = self
        view.addInteraction(pencil)
        if #available(iOS 27.1, *) {
            view.registerForTraitChanges(UITraitCollection.systemTraitsAffectingVerticalBarEdge) {
                [weak self] (_: UIView, _) in self?.layoutReaderControls()
            }
        }
        refreshReaderControls()
    }

    func wireReaderControls(to screen: PageScreen) {
        honbakoStopPanels()
        let scrubber = controls.scrubber, strip = screen.strip
        scrubber.preparePage = strip.prepares == nil ? nil : { [weak self, weak screen] place in
            guard let self, let screen, reader === screen, acceptsReaderInput else { return false }
            return await screen.strip.prepares?(place) ?? false
        }
        scrubber.navigateToPage = strip.glides == nil ? nil : { [weak self, weak screen] place in
            guard let self, let screen, reader === screen, acceptsReaderInput else { return false }
            controls.scrubberTurns += 1
            defer { controls.scrubberTurns -= 1 }
            return await screen.strip.glides?(place) ?? false
        }
        layoutReaderControls()
        updateFilmstrip()
    }

    private var nativeToolbarEdge: UIRectEdge? {
        guard #available(iOS 27.1, *) else { return nil }
        let rightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        switch view.traitCollection.verticalBarEdge {
            case .leading: return rightToLeft ? .right : .left
            case .trailing: return rightToLeft ? .left : .right
            default: return nil
        }
    }

    func layoutReaderControls() {
        guard isViewLoaded, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let toolbar = controls.toolbar
        let tablet = view.traitCollection.userInterfaceIdiom == .pad
        let systemEdge = nativeToolbarEdge
        let vertical = verticalControls
        toolbar.axis = vertical ? .vertical : .horizontal
        toolbar.expandsHorizontalStrip = tablet
        toolbar.sidebarEdge = vertical ? (systemEdge ?? controls.requestedSide ?? .right) : .right
        let onNativeBar = vertical && systemEdge != nil && navigationController != nil
        if #available(iOS 27.1, *), onNativeBar, let navigationController {
            mountNativeToolbar(on: navigationController)
        } else {
            mountFloatingToolbar()
            var exclusions: [CGRect] = []
            var hasInnerDivision = false
            if #available(iOS 27.1, *) {
                hasInnerDivision = !view.reservedRegions(kind: .division, options: .includeInactive).isEmpty
                exclusions = (view.reservedRegions(kind: .division) + view.reservedRegions(kind: .occlusion))
                    .filter(\.isActive).map(\.frame)
            }
            let insets = HonbakoReaderControlsLayout.toolbarInsets(view.safeAreaInsets, systemUsesSideBars: systemEdge != nil,
                                                               ignoresSideInsets: hasInnerDivision)
            let side = vertical ? toolbar.sidebarEdge
                : HonbakoReaderControlsLayout.bottomSide(in: view.bounds, isTablet: tablet, requestedSide: controls.requestedSide)
            let length = vertical ? view.bounds.height - insets.top - insets.bottom
                : (side == nil ? view.bounds.width : view.bounds.width / 2) - insets.left - insets.right
            let size = toolbar.preferredSize(availableLength: length)
            let frame = HonbakoReaderControlsLayout.toolbarFrame(in: view.bounds, safeAreaInsets: insets,
                avoiding: exclusions, side: side, size: size, axis: toolbar.axis)
            if toolbar.frame != frame { toolbar.frame = frame }
        }
        controls.scrubber.updateFloatingLayout()
        placeOffer.lay(in: view, overControls: !barsHidden && !vertical, besideControls: !barsHidden && vertical,
                       onRightPage: openPages.areTwo)
        updateReaderControlAccessibility()
    }

    @available(iOS 27.1, *)
    private func mountNativeToolbar(on host: UINavigationController) {
        let toolbar = controls.toolbar
        let measured = host.toolbar.layoutMarginsGuide.layoutFrame.height
        let safeHeight = view.bounds.height - view.safeAreaInsets.top - view.safeAreaInsets.bottom
        toolbar.maximumLength = measured > HonbakoScrubberMetrics.toolbarThickness ? min(measured, safeHeight) : safeHeight
        let size = toolbar.preferredSize(availableLength: toolbar.maximumLength)
        if toolbar.bounds.size != size { toolbar.bounds.size = size }

        if controls.nativeHost !== host || controls.nativeItem == nil {
            removeNativeToolbar()
            toolbar.removeFromSuperview()
            let item = UIBarButtonItem(customView: toolbar)
            item.axisBehavior = .verticalPreferred
            item.visibilityPriority = .high
            item.isPaddingRemoved = true
            item.hidesSharedBackground = true
            item.sharesBackground = false
            controls.nativeItem = item
            controls.nativeHost = host
            setToolbarItems([item], animated: false)
        }
        if host.isToolbarHidden != barsHidden { host.setToolbarHidden(barsHidden, animated: false) }
    }

    private func removeNativeToolbar() {
        guard controls.nativeItem != nil else { return }
        let oldHost = controls.nativeHost
        controls.nativeItem = nil
        controls.nativeHost = nil
        setToolbarItems(nil, animated: false)
        oldHost?.setToolbarHidden(true, animated: false)
    }

    private func mountFloatingToolbar() {
        removeNativeToolbar()
        let toolbar = controls.toolbar
        toolbar.maximumLength = .greatestFiniteMagnitude
        if toolbar.superview !== view { view.addSubview(toolbar) }
        view.bringSubviewToFront(toolbar)
    }

    func refreshReaderControls() {
        guard isViewLoaded else { return }
        if !barsHidden {
            controls.imagesSuspended = false
            updateFilmstrip()
        }
        applyReaderBarVisibility(animated: false)
    }

    func showBars(_ cause: StaticString = #function) {
        guard !honbakoIsPreparingOpening, !honbakoIsClosing, !controls.inputSuspended else { return }
        let wasHidden = barsHidden
        #if DEBUG
        if wasHidden { HonbakoBookOpeningFrameLog.shared.mark("bars shown by \(cause)") }
        #endif
        controls.wantsBars = true
        controls.imagesSuspended = false
        updateFilmstrip()
        applyReaderBarVisibility(animated: wasHidden)
    }

    func tuckControlsAway() { hideReaderBars(suspendingImages: true) }

    func hideBarsForPageTurn() {
        guard controls.scrubberTurns == 0 else { return }
        hideReaderBars(suspendingImages: false)
    }

    func hideReaderBars(suspendingImages: Bool) {
        let wasVisible = !barsHidden
        controls.wantsBars = false
        if suspendingImages {
            controls.imagesSuspended = true
            controls.scrubber.suspendImages()
        }
        honbakoDismissJapanesePhrase()
        applyReaderBarVisibility(animated: wasVisible)
    }

    @objc func toggleBarVisibility() {
        if barsHidden { showBars("a tap or ⌘I") } else { tuckControlsAway() }
    }

    private func applyReaderBarVisibility(animated: Bool) {
        guard isViewLoaded else { return }
        let hidden = barsHidden
        let animated = animated && view.window != nil && !UIAccessibility.isReduceMotionEnabled
        if let host = navigationController, host.isNavigationBarHidden != hidden {
            host.setNavigationBarHidden(hidden, animated: animated)
        }
        layoutReaderControls()
        updateTopEdgeVisibility(animated: animated)
        controls.toolbar.setVisible(!hidden, animated: animated)
        setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        updateReaderControlAccessibility()
    }

    private func updateReaderControlAccessibility() {
        guard isViewLoaded else { return }
        var elements: [Any] = []
        if placeOffer.isShown { elements.append(placeOffer) }
        if let readerView = reader?.viewIfLoaded { elements.append(readerView) }
        let toolbar = controls.toolbar
        if !barsHidden, !toolbar.isHidden, toolbar.alpha > 0.01 {
            if controls.nativeItem == nil { elements.append(toolbar) }
            if let overlay = controls.scrubber.accessibilityOverlayView, !overlay.isHidden { elements.append(overlay) }
        }
        node.accessibilityElements = elements.isEmpty ? nil : elements
    }

    func updateFilmstrip() {
        let validPages = !pages.isEmpty && pages.allSatisfy { $0.chapterKey == chapter.key }
        let scrubber = controls.scrubber
        scrubber.isReversed = readsRightToLeft
        scrubber.reversesThumbnailPages = readsRightToLeft
        guard validPages else {
            scrubber.update(chapterKey: chapter.key, totalPages: 0, currentPage: 1)
            if controls.imagesSuspended { scrubber.suspendImages() }
            return
        }
        guard !controls.imagesSuspended else { return }
        guard let order = reader?.strip.order?() else {
            return scrubber.update(chapterKey: chapter.key, totalPages: pages.count, currentPage: currentPage)
        }
        scrubber.update(chapterKey: chapter.key, totalPages: order.count, currentPage: order.current, spreads: order.pairs)
    }

    private func stripPage(_ place: Int, on strip: PageStrip) -> ChapterPage? {
        let page = strip.page.map { $0(place) } ?? (pages.indices.contains(place - 1) ? pages[place - 1] : nil)
        return page?.chapterKey == chapter.key ? page : nil
    }

    private func filmstripImage(_ place: Int, forHover large: Bool) async -> UIImage? {
        guard let strip = reader?.strip, let page = stripPage(place, on: strip) else { return nil }
        let key = chapter.key
        if let draws = strip.draws {
            let image = await draws(place, large)
            return chapter.key == key && !Task.isCancelled ? image : nil
        }
        let image = await controls.thumbnails?.image(for: page, position: place, source: source, forHover: large)
        return chapter.key == key && !Task.isCancelled ? image : nil
    }

    private func cachedFilmstripImage(_ place: Int, forHover large: Bool) -> UIImage? {
        guard let strip = reader?.strip, let page = stripPage(place, on: strip) else { return nil }
        if let drawn = strip.drawn { return drawn(place, large) }
        return controls.thumbnails?.cachedImage(for: page, position: place, forHover: large)
    }

    private func filmstripLandingReady(_ place: Int) -> Bool {
        reader?.strip.isInView?(place) ?? (currentPage == place)
    }

    private func commitFilmstripPage(_ place: Int) { reader?.go(toPage: place) }

    func cancelReaderNavigation(suspendImages: Bool = false, keepingQueuedTurns: Bool = false) {
        if !keepingQueuedTurns { book?.keyTurns.cancel() }
        if suspendImages {
            controls.imagesSuspended = true
            controls.scrubber.suspendImages()
            controls.squeezeHold?.cancel()
            controls.squeezeHold = nil
            controls.squeezeTap?.cancel()
            controls.squeezeTap = nil
        } else {
            controls.scrubber.cancelPreview()
        }
        if !keepingQueuedTurns || book != nil { reader?.stopMoving() }
    }

    @objc private func readerPanelSideTapped(_ tap: UITapGestureRecognizer) {
        guard acceptsReaderInput else { return }
        _ = honbakoHandlePanelTap(at: tap.location(in: view))
    }

    @objc private func readerSurfaceTapped(_ tap: UITapGestureRecognizer) {
        guard acceptsReaderInput else { return }
        if honbakoHandlePanelTap(at: tap.location(in: view)) || honbakoHidePanelClue() { return }
        if barsHidden {
            let tablet = view.traitCollection.userInterfaceIdiom == .pad
            let canMove = verticalControls ? nativeToolbarEdge == nil : !tablet && view.bounds.width > view.bounds.height
            if canMove, controls.toolbar.isHidden {
                controls.requestedSide = tap.location(in: view).x < view.bounds.midX ? .left : .right
            }
        }
        toggleBarVisibility()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard acceptsReaderInput else { return false }
        var hit = touch.view
        while let candidate = hit, candidate !== view {
            if candidate is UIControl || candidate is UITableViewCell
                || candidate is HonbakoReaderToolbar || candidate === placeOffer
                || candidate.accessibilityIdentifier == HonbakoAdPageView.identifier
                || candidate.accessibilityIdentifier == "Honbako.Reader.Japanese.Overlay" { return false }
            hit = candidate.superview
        }
        let panelSide = honbakoIsPanelSideTap(at: touch.location(in: view))
        if gestureRecognizer === controls.panelTap { return panelSide }
        if panelSide, gestureRecognizer === controls.surfaceTap || gestureRecognizer === controls.zoomTap { return false }
        if gestureRecognizer === controls.zoomTap || gestureRecognizer === controls.zoomHold {
            return readingZoomView(at: touch.location(in: view)) != nil
        }
        return true
    }

    private func readingZoomView(at point: CGPoint) -> ZoomableScrollView? {
        guard let paged = book, let surface = paged.viewIfLoaded else { return nil }
        var hit = surface.hitTest(view.convert(point, to: surface), with: nil)
        while let candidate = hit {
            if let zoom = candidate as? ZoomableScrollView { return zoom.canReadingZoom ? zoom : nil }
            hit = candidate.superview
        }
        return nil
    }

    enum PinchTarget {
        case page(ZoomableScrollView)
        case notYet
        case book
    }

    func honbakoPinchTarget(at point: CGPoint, spreading: Bool) -> PinchTarget {
        guard acceptsReaderInput, let paged = book else { return .book }
        let zoomed = paged.honbakoZoomedPage
        guard spreading || zoomed != nil else { return .book }
        guard paged.isStill else { return .notYet }
        let under = readingZoomView(at: view.convert(point, from: nil))
        guard let page = spreading || under?.isReadingZoomed == true ? under : zoomed else { return .book }
        guard !page.isZoomGliding else { return .notYet }
        controls.scrubber.cancelPreview()
        return .page(page)
    }

    @objc private func readerSurfaceDoubleTapped(_ tap: UITapGestureRecognizer) {
        guard acceptsReaderInput, let zoom = readingZoomView(at: tap.location(in: view)) else { return }
        controls.scrubber.cancelPreview()
        guard !honbakoPanelsAreOn else { return honbakoStopPanels() }
        zoom.toggleReadingZoom(at: tap.location(in: zoom))
    }

    @objc private func readerSurfaceHeld(_ hold: UILongPressGestureRecognizer) {
        switch hold.state {
        case .began:
            guard acceptsReaderInput, let zoom = readingZoomView(at: hold.location(in: view)), let host = zoom.superview,
                  zoom.beginHeldZoom(at: hold.location(in: host)) else { return }
            controls.scrubber.cancelPreview()
            controls.heldZoom = zoom
        case .changed:
            guard let zoom = controls.heldZoom, let host = zoom.superview else { return }
            zoom.moveHeldZoom(to: hold.location(in: host))
        default:
            controls.heldZoom?.endHeldZoom()
            controls.heldZoom = nil
        }
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard acceptsReaderInput else { return false }
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: view)
        if verticalControls {
            if let edgePan = pan as? UIScreenEdgePanGestureRecognizer {
                let backwards = edgePan.edges.contains(.left) ? velocity.x > 0 : velocity.x < 0
                return backwards && abs(velocity.x) > abs(velocity.y)
            }
            return false
        }
        return velocity.y > 0 && velocity.y > abs(velocity.x)
    }

    #if DEBUG
    private static var debugRiffled = false

    func debugRiffleIfAsked() {
        let delay = UserDefaults.standard.double(forKey: "HonbakoDebugRiffle")
        guard delay > 0, !Self.debugRiffled else { return }
        Self.debugRiffled = true
        let every = UserDefaults.standard.double(forKey: "HonbakoDebugRiffleEvery")
        let count = UserDefaults.standard.integer(forKey: "HonbakoDebugRiffleCount")
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            if UserDefaults.standard.bool(forKey: "HonbakoDebugRifflePanels") {
                self?.honbakoStartPanels()
                try? await Task.sleep(for: .seconds(2))
            }
            for back in [false, true] {
                for _ in 0..<(count > 0 ? count : 30) {
                    guard let self else { return }
                    commandTurn(left: readsRightToLeft != back)
                    try? await Task.sleep(for: .seconds(every > 0 ? every : 0.1))
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
    #endif

    @objc func turnLeft() { commandTurn(left: true) }

    @objc func turnRight() { commandTurn(left: false) }

    private func commandTurn(left: Bool) {
        guard acceptsReaderInput else { return }
        if honbakoStepPanels(forward: left == readsRightToLeft) { return }
        guard let paged = book else {
            playTurn(left: left)
            return
        }
        paged.honbakoCommandTurn(left: left) { [weak self] left in self?.playTurn(left: left) }
    }

    private func playTurn(left: Bool) {
        guard acceptsReaderInput else { return }
        book?.honbakoLandSettlingTurn()
        cancelReaderNavigation(keepingQueuedTurns: true)
        reader?.turn(left: left)
    }

    @objc func shiftSpread() {
        guard acceptsReaderInput else { return }
        cancelReaderNavigation()
        reader?.shiftPairs()
    }

    @objc private func advanceReader() {
        if acceptsReaderInput, honbakoStepPanels(forward: true) { return }
        if readsRightToLeft { turnLeft() } else { turnRight() }
    }
    @objc private func retreatReader() {
        if acceptsReaderInput, honbakoStepPanels(forward: false) { return }
        if readsRightToLeft { turnRight() } else { turnLeft() }
    }
    @objc private func closeReaderFromKeyboard() {
        if acceptsReaderInput { close() }
    }
    @objc private func escapeFromKeyboard() {
        guard acceptsReaderInput else { return }
        if honbakoPanelsAreOn { honbakoStopPanels() } else { close() }
    }

    @objc private func openChaptersFromKeyboard() {
        if acceptsReaderInput { openChapterList() }
    }

    var readerKeyCommands: [UIKeyCommand]? {
        guard acceptsReaderInput else { return nil }
        return [
            UIKeyCommand(title: String(localized: "Move Left"), action: #selector(turnLeft), input: UIKeyCommand.inputLeftArrow),
            UIKeyCommand(title: String(localized: "Move Right"), action: #selector(turnRight), input: UIKeyCommand.inputRightArrow),
            UIKeyCommand(title: String(localized: "Next Page"), action: #selector(advanceReader), input: UIKeyCommand.inputDownArrow),
            UIKeyCommand(title: String(localized: "Previous Page"), action: #selector(retreatReader), input: UIKeyCommand.inputUpArrow),
            UIKeyCommand(title: String(localized: "Next Page"), action: #selector(advanceReader), input: " "),
            UIKeyCommand(title: String(localized: "Previous Page"), action: #selector(retreatReader), input: " ", modifierFlags: .shift),
            UIKeyCommand(title: String(localized: "Chapters and Language"), action: #selector(openChaptersFromKeyboard), input: "l", modifierFlags: .command),
            UIKeyCommand(title: String(localized: "Toggle Reader Controls"), action: #selector(toggleBarVisibility), input: "i", modifierFlags: .command),
            UIKeyCommand(title: String(localized: "Close Book"), action: #selector(closeReaderFromKeyboard), input: "w", modifierFlags: .command),
            UIKeyCommand(title: honbakoPanelsAreOn ? String(localized: "Stop Panel by Panel") : String(localized: "Close Book"),
                         action: #selector(escapeFromKeyboard), input: UIKeyCommand.inputEscape)
        ]
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard acceptsReaderInput, UIPencilInteraction.preferredSqueezeAction != .ignore else { return }
        switch squeeze.phase {
            case .began:
                controls.squeezeHold?.cancel()
                controls.squeezeRepeated = controls.squeezeTap != nil
                controls.squeezeTap?.cancel()
                controls.squeezeTap = nil
                controls.squeezeHeld = false
                controls.squeezeHold = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(500))
                    guard let self, !Task.isCancelled, acceptsReaderInput else { return }
                    controls.squeezeHeld = true
                    controls.squeezeHold = nil
                    openChapterList()
                }
            case .ended:
                controls.squeezeHold?.cancel()
                controls.squeezeHold = nil
                guard !controls.squeezeHeld else { return }
                if controls.squeezeRepeated {
                    controls.squeezeRepeated = false
                    retreatReader()
                } else {
                    controls.squeezeTap?.cancel()
                    controls.squeezeTap = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(300))
                        guard let self, !Task.isCancelled else { return }
                        controls.squeezeTap = nil
                        advanceReader()
                    }
                }
            case .cancelled:
                controls.squeezeHold?.cancel()
                controls.squeezeHold = nil
                controls.squeezeRepeated = false
                controls.squeezeHeld = false
            default: break
        }
    }
}
