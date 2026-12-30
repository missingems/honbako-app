import HonbakoKit
import UIKit

final class ReaderPagedViewController: BaseObservingViewController, PageScreen {
    let manga: HonbakoKit.Manga
    let sourceId: String?
    let temporaryPageStore: ReaderTemporaryPageStore
    let reduceMotionEnabled: () -> Bool
    let pageList: ChapterPages
    let graph = ReaderPagedGraph()
    let navigation = ReaderPagedNavigationState()
    let keyTurns = HonbakoKeyTurnQueue()
    let canvasEdges = HonbakoPageEdgeBackgroundView(frame: .zero)
    private let rightPageEdges = HonbakoPageEdgeBackgroundView(frame: .zero)
    private weak var canvasLeaf: UIViewController?
    let bookSpine = ReaderBookSpineView()

    weak var host: PageScreenHost?
    var chapter: HonbakoKit.Chapter?
    var previousChapter: HonbakoKit.Chapter? { chapter.flatMap { host?.neighbour(.previous, of: $0) } }
    var nextChapter: HonbakoKit.Chapter? { chapter.flatMap { host?.neighbour(.next, of: $0) } }
    var readingMode: ReadingMode = .rtl {
        didSet { if readingMode != oldValue, isViewLoaded { updatePagerLayout() } }
    }
    var currentPage = 0
    var canonicalFocus: Int?
    var pager: UIPageViewController?
    var turning = false {
        didSet { if oldValue, !turning { turnDidSettle() } }
    }
    var pageTurnCadence: ReaderPageTurnCadence?
    var isStill: Bool {
        guard !turning, !navigation.slide.isMoving else { return false }
        return (pager as? HonbakoPageCurlViewController)?.isAtRest ?? true
    }
    var honbakoOpeningIndex: HonbakoReaderIndex?
    var honbakoSelectIndexChapter: ((HonbakoKit.Chapter) -> Void)?
    var showsIndex = false

    private var openingIndexShown = false
    private var stateView: HonbakoChapterBoundaryView?
    private var openTask: Task<Void, Never>?
    var landingPrints: [Task<Void, Never>] = []
    private(set) var preparation: Task<Void, Never>?
    private var hasLandingPages = false
    private var retryNextAfter = Date.distantPast
    private var unavailableNeighbours: Set<String> = []
    private var retryPreviousAfter = Date.distantPast
    private var switchCover: UIView?
    let chapterHUD = HonbakoReaderChapterHUD()
    let chapterAd = HonbakoPagedChapterAd()
    private let warmer = PageWarmer(decodes: true)
    let shapeProbe = ReaderPageShapeProbe()
    let passedPages = HonbakoPassedPages()
    private var japaneseEnabled = true
    private var japaneseActive = false
    private var japaneseSelection: HonbakoJapaneseSelectionHandler?

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga,
         temporaryPageStore: ReaderTemporaryPageStore,
         reduceMotionEnabled: @escaping () -> Bool = { UIAccessibility.isReduceMotionEnabled }) {
        self.manga = manga
        sourceId = source?.key ?? manga.sourceKey
        self.temporaryPageStore = temporaryPageStore
        self.reduceMotionEnabled = reduceMotionEnabled
        pageList = ChapterPages(source: source, manga: manga, store: temporaryPageStore)
        super.init()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    override func buildScreen() {
        HonbakoSharperPictures.shared.isStill = { [weak self] in self?.isStill ?? true }
        view.backgroundColor = HonbakoPaperSurface.backgroundColor
        view.addSubview(canvasEdges)
        view.addSubview(bookSpine)
        canvasEdges.onColorsChanged = { [weak self] in self?.refreshCanvasStatusBar() }
        rightPageEdges.onColorsChanged = { [weak self] in
            guard let self else { return }
            canvasEdges.trailingPageColors = rightPageEdges.colors
        }
        pageTurnCadence = ReaderPageTurnCadence(view: view)
        updatePagerLayout()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if stateView == nil { updatePagerLayout() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateJapaneseLearningVisibility()
        prepareNeighbours()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopMoving()
        setJapaneseLearningActive(false)
        cancelPreparation()
        pageList.rest()
        warmer.cool()
    }

    override func observe() {
        super.observe()
        NotificationCenter.default.addObserver(self, selector: #selector(presentationChanged),
            name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(releaseDistantPages),
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        addObserver(forName: HonbakoProStore.entitlementChangedNotification) { [weak self] _ in self?.honbakoAdAccessChanged() }
    }

    @objc private func presentationChanged() { updatePagerLayout() }

    func releaseDistantPagesAfterTurn() {
        guard navigation.releaseAfterTurn else { return }
        releaseDistantPages()
    }

    @objc private func releaseDistantPages() {
        if turning || navigation.finishMove != nil {
            navigation.releaseAfterTurn = true
            return
        }
        navigation.releaseAfterTurn = false
        let retained = HonbakoPagePreloadWindow.range(around: currentPage, visibleCount: 2, total: displayPageCount)
        for (index, entry) in graph.entries.enumerated() where retained?.contains(index + 1) != true {
            entry.leaf.honbakoReleasePreloadedImage()
        }
    }

    func open(_ chapter: HonbakoKit.Chapter, at page: Int) {
        openTask?.cancel()
        cancelLandingPrints()
        stopMoving()
        honbakoRemoveChapterAd()
        cancelPreparation()
        let covers = showsPages
        pageList.letGo(except: chapter)
        if pageList.pagesAtHand(of: chapter) == nil { warmer.cool() }
        if self.chapter?.id != chapter.id {
            canonicalFocus = nil
            retryNextAfter = .distantPast
            retryPreviousAfter = .distantPast
        } else {
            let key = ReaderPagedSplitStore.key(manga: manga, chapter: chapter)
            ReaderPagedSplitStore.clear(key: key)
            ReaderPagedWideStore.clear(key: key)
            ReaderPagedSpreadStore.clear(key: key)
        }
        self.chapter = chapter
        if covers { coverPagesForSwitch() } else { showLoadingState() }
        openTask = Task { [weak self] in
            await self?.load(chapter, at: page)
        }
    }

    private var showsPages: Bool {
        isViewLoaded && stateView == nil && !graph.entries.isEmpty && pager?.viewControllers?.isEmpty == false
    }

    var honbakoPagesAreLaidOut: Bool {
        showsPages && switchCover == nil && graph.chapter?.id == chapter?.id && pageList.chapter?.id == chapter?.id
    }

    private func coverPagesForSwitch() {
        guard switchCover == nil, let surface = pager?.view, !surface.bounds.isEmpty else { return }
        (pager as? HonbakoPageCurlViewController)?.landTrailingLeaves()
        let cover = surface.snapshotView(afterScreenUpdates: false) ?? paperPrint(of: surface)
        cover.frame = surface.frame
        cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cover.accessibilityIdentifier = "Honbako.Reader.ChapterSwitchCover"
        cover.isUserInteractionEnabled = true
        view.insertSubview(cover, aboveSubview: surface)
        switchCover = cover
    }

    private func paperPrint(of surface: UIView) -> UIView {
        UIImageView(image: HonbakoLeafPrintComposer.snapshot(of: surface, scale: max(1, traitCollection.displayScale)))
    }

    private func removeSwitchCover(animated: Bool) {
        guard let cover = switchCover else { return }
        switchCover = nil
        guard animated, view.window != nil, !reduceMotionEnabled() else { cover.removeFromSuperview(); return }
        cover.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseOut]) {
            cover.alpha = 0
        } completion: { _ in cover.removeFromSuperview() }
    }

    private var visiblePrintsSettled: Bool {
        if visibleControllers.contains(where: containsIndex) { return true }
        let images = visibleImages
        return !images.isEmpty && images.allSatisfy { leaf in
            leaf.honbakoHasFinishedLoading && (leaf.pageView?.honbakoIsImageReady == true || leaf.honbakoImageLoadFailed)
        } && visibleWideLeaves.allSatisfy { $0.honbakoIsImageReady || $0.canonicalController.honbakoImageLoadFailed }
    }

    static let switchPrintTimeout: Duration = .seconds(12)

    private func load(_ chapter: HonbakoKit.Chapter, at page: Int) async {
        guard await pageList.open(chapter), !Task.isCancelled, self.chapter == chapter else { return }
        host?.take(.listed(pageList.pages))
        guard !Task.isCancelled else { return }
        guard !pageList.pages.isEmpty else {
            removeSwitchCover(animated: false)
            clearPageGraph()
            currentPage = 0
            canonicalFocus = nil
            showsIndex = false
            updatePagerLayout(rebuild: true, restorePage: false)
            if stateView == nil { showLoadingState() }
            stateView?.showError { [weak self] in self?.open(chapter, at: page) }
            return
        }

        let target = min(max(page, 1), pageList.pages.count)
        await learnOpeningShapes(of: chapter, pages: pageList.pages, through: target)
        guard !Task.isCancelled, self.chapter == chapter else { return }
        canonicalFocus = target
        showsIndex = !openingIndexShown && honbakoOpeningIndex?.applies(to: chapter) == true
        openingIndexShown = openingIndexShown || showsIndex
        loadPageControllers(chapter: chapter)
        updatePagerLayout(rebuild: true, restorePage: false)
        if showsIndex {
            move(toPage: pairsPages ? 1 : 0, animated: false)
        } else {
            honbakoMove(toCanonicalPage: target)
            let display = showPageNumber(forCanonicalPage: target)
            if display > 1 { fetchImages(of: max(1, display - Self.earlierPagesLoaded)...(display - 1)) }
        }
        stateView?.removeFromSuperview()
        stateView = nil
        node.accessibilityElements = nil
        pageContentChanged()
        prepareNeighbours()
        guard switchCover != nil else { return }
        let deadline = ContinuousClock.now.advanced(by: Self.switchPrintTimeout)
        while !visiblePrintsSettled, ContinuousClock.now < deadline, !Task.isCancelled, self.chapter == chapter {
            try? await Task.sleep(for: .milliseconds(16))
        }
        guard !Task.isCancelled, self.chapter == chapter else { return }
        removeSwitchCover(animated: true)
        showChapterNote(for: chapter)
    }

    static let earlierPagesLoaded = 3

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        honbakoLayChapterAdAgain()
    }

    private func showLoadingState() {
        let state = stateView ?? HonbakoChapterBoundaryView(frame: view.bounds)
        state.frame = view.bounds
        state.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        state.showLoading()
        if state.superview !== view { view.addSubview(state) }
        view.bringSubviewToFront(state)
        stateView = state
        node.accessibilityElements = [state]
        updateCanvasEdges()
        updateJapaneseLearningVisibility()
    }

    func abandonOpening() {
        openTask?.cancel()
        cancelLandingPrints()
        removeSwitchCover(animated: false)
        cancelPreparation()
        warmer.cool()
        pageList.stop()
        for leaf in pageViewControllers { leaf.honbakoReleasePreloadedImage() }
    }

    private func cancelLandingPrints() {
        landingPrints.forEach { $0.cancel() }
        landingPrints = []
    }

    private func cancelPreparation() {
        preparation?.cancel()
        preparation = nil
    }

    func preloadNextChapter(pageCount: Int) { prepareNeighbours() }

    func prepareNeighbours(forcing next: Bool? = nil) {
        #if DEBUG
        ReaderSpreadDebugLog.note("NEIGHBOURS running \(preparation != nil) chapter \(graph.chapter?.key ?? "-") next \(nextChapter?.key ?? "-") previous \(previousChapter?.key ?? "-") shown next \(graph.nextPreviewChapter?.key ?? "-") state \(stateView != nil)")
        #endif
        guard next != nil || hasLandingPages || host?.isOpeningBook != true else { return }
        guard preparation == nil, let current = graph.chapter, chapter?.id == current.id,
              pageList.chapter?.id == current.id, stateView == nil else { return }
        let shown = (pager?.viewControllers ?? []).flatMap(displayPages(in:))
            .filter { $0 >= 1 && $0 <= displayPageCount }
        let lower = shown.min() ?? 1
        let upper = shown.max() ?? 1
        let now = Date()
        var target: (chapter: HonbakoKit.Chapter, before: Bool)?
        if let following = nextChapter, graph.nextPreviewChapter?.id != following.id,
           next == true || (next == nil && now >= retryNextAfter
               && displayPageCount - upper <= HonbakoNextChapterPreloadPolicy.remainingPages) {
            target = (following, false)
        } else if let previous = previousChapter, graph.indexLeaf == nil, graph.previousPreviewChapter?.id != previous.id,
                  next == false || (next == nil && now >= retryPreviousAfter
                      && lower - 1 <= HonbakoNextChapterPreloadPolicy.remainingPages) {
            target = (previous, true)
        }
        guard let target else { return }
        if let pages = pageList.pagesAtHand(of: target.chapter) {
            if installPreviews(of: target.chapter, pages: pages, before: target.before) { prepareNeighbours() }
            return
        }
        preparation = Task { [weak self] in
            guard let self else { return }
            let pages = await pageList.prepare(target.chapter)
            #if DEBUG
            ReaderSpreadDebugLog.note("NEIGHBOURS got \(pages.count) pages of \(target.chapter.key) cancelled \(Task.isCancelled)")
            #endif
            guard !Task.isCancelled else { return }
            preparation = nil
            guard !pages.isEmpty else {
                let retry = Date().addingTimeInterval(HonbakoNextChapterPreloadPolicy.retryDelay)
                if target.before { retryPreviousAfter = retry } else { retryNextAfter = retry }
                unavailableNeighbours.insert(target.chapter.id)
                return
            }
            unavailableNeighbours.remove(target.chapter.id)
            let installed = installPreviews(of: target.chapter, pages: pages, before: target.before)
            if target.before {
                let tail = Array(pages.suffix(HonbakoNextChapterPreloadPolicy.firstPages).reversed())
                await warmer.warm(tail, first: tail.count, of: target.chapter.key + "#end", from: sourceId ?? manga.sourceKey)
            } else {
                await warmer.warm(pages, first: HonbakoNextChapterPreloadPolicy.firstPages, of: target.chapter.key,
                                  from: sourceId ?? manga.sourceKey)
            }
            if installed { prepareNeighbours() }
        }
    }

    func bookOpens() {
        hasLandingPages = true
        prepareNeighbours()
    }

    private func cross(onto controllers: [UIViewController]) -> Bool {
        let shown = controllers.flatMap(displayPages(in:))
        guard !shown.isEmpty, let leaving = graph.chapter else { return false }
        let forward = shown.allSatisfy { $0 > displayPageCount }
        guard forward || shown.allSatisfy({ $0 < 1 }),
              let neighbour = forward ? graph.nextPreviewChapter : graph.previousPreviewChapter else { return false }
        let carried = forward ? graph.nextPreviews + (graph.nextFarSide.map { [$0] } ?? []) : graph.previousPreviews
        let edge = edgeEntries(last: forward)
        let leavingFarSide = forward || edge.count != 1 ? nil
            : graph.entries.first { $0.canonicalPage == edge[0].canonicalPage + 1 }
        let left = (forward ? graph.previousPreviews : graph.nextPreviews)
            + graph.entries.filter { entry in !edge.contains { $0.leaf === entry.leaf } }
        openTask?.cancel()
        cancelPreparation()
        chapterAd.isCrossing = forward
        guard pageList.turn(into: neighbour) else {
            chapterAd.isCrossing = false
            host?.take(.entered(neighbour))
            open(neighbour, at: forward ? 1 : .max)
            return true
        }
        canonicalFocus = nil
        retryNextAfter = .distantPast
        retryPreviousAfter = .distantPast
        chapter = neighbour
        host?.take(.entered(neighbour))
        host?.take(.listed(pageList.pages))
        loadPageControllers(chapter: neighbour, carrying: carried)
        if forward, previousChapter?.id == leaving.id, graph.indexLeaf == nil {
            graph.previousPreviews = edge
            graph.previousPreviewChapter = leaving
        } else if !forward, nextChapter?.id == leaving.id {
            graph.nextPreviews = edge
            graph.nextPreviewChapter = leaving
            graph.nextFarSide = leavingFarSide
        }
        graph.spreads.removeAll()
        rebuildBookPlan()
        let landed = carried.compactMap { entry in graph.entries.firstIndex { $0.leaf === entry.leaf } }.map { $0 + 1 }
        showLandedPages(at: landed.min() ?? (forward ? 1 : displayPageCount))
        let kept = Set((pageViewControllers + (graph.nextFarSide.map { [$0.leaf] } ?? [])).map(ObjectIdentifier.init))
        for entry in left where !kept.contains(ObjectIdentifier(entry.leaf)) { entry.leaf.honbakoReleasePreloadedImage() }
        navigation.travellingBack = !forward
        navigation.lastSettledPage = nil
        if let visible = pager?.viewControllers { settled(on: visible) }
        if forward, honbakoShowChapterAd() { return true }
        showChapterNote(for: neighbour)
        return true
    }

    func showChapterNote(for chapter: HonbakoKit.Chapter) {
        guard let label = host?.name(of: chapter) else { return }
        chapterHUD.show(label, in: view, overControls: host?.barsHidden == false)
    }

    func honbakoReachedEdge(forward: Bool, bounce: Bool) {
        guard showsPages else { return }
        if bounce { bouncePaper(forward: forward) }
        let neighbour = forward ? nextChapter : (graph.indexLeaf == nil ? previousChapter : nil)
        if let neighbour, unavailableNeighbours.contains(neighbour.id), preparation == nil {
            unavailableNeighbours.remove(neighbour.id)
            host?.take(.entered(neighbour))
            open(neighbour, at: forward ? 1 : .max)
            return
        }
        if neighbour != nil {
            if forward { retryNextAfter = .distantPast } else { retryPreviousAfter = .distantPast }
            prepareNeighbours(forcing: forward)
            chapterHUD.show(String(localized: "Loading Chapter"), in: view, overControls: host?.barsHidden == false)
        } else if forward {
            let end = chapter.flatMap { host?.endsBook(after: $0) } ?? true
            chapterHUD.show(end ? String(localized: "You’ve Reached the End") : String(localized: "Chapter End"), in: view, overControls: host?.barsHidden == false)
        }
    }

    private func bouncePaper(forward: Bool) {
        guard let surface = pager?.view, !reduceMotionEnabled(), surface.transform == .identity else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.5)
        let sign: CGFloat = forward != (readingMode == .rtl) ? -1 : 1
        let shift = readingMode == .vertical ? CGAffineTransform(translationX: 0, y: -12 * (forward ? 1 : -1))
            : CGAffineTransform(translationX: 12 * sign, y: 0)
        UIView.animate(withDuration: 0.1, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            surface.transform = shift
        } completion: { _ in
            UIView.animate(withDuration: 0.35, delay: 0, usingSpringWithDamping: 0.6, initialSpringVelocity: 0,
                           options: [.allowUserInteraction]) { surface.transform = .identity }
        }
    }

    func settled(on controllers: [UIViewController]) {
        guard !controllers.isEmpty else { return }
        #if DEBUG
        if ReaderSpreadDebugLog.isOn {
            let leaves = controllers.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
            let shading = leaves.map { leaf -> String in
                let s = ReaderSpreadDebugLog.shading(of: leaf.view)
                return String(format: "%d/%.2f", s.count, s.alpha)
            }
            let shown = controllers.flatMap(displayPages(in:))
            let group = graph.plan?.groups.first { $0.contains { $0.canonicalIndex.map(shown.contains) ?? false } }
            let slots = group.map { $0.map { slot -> String in
                switch slot {
                    case .page(let i): "\(i)"
                    case .wideLeft(let i): "\(i)L"
                    case .wideRight(let i): "\(i)R"
                    case .blank(let i): "b\(i)"
                }
            }.joined(separator: ",") } ?? "-"
            ReaderSpreadDebugLog.note("SETTLED chapter \(graph.chapter?.key ?? "-") pages \(shown.sorted()) group (\(slots)) shading \(shading.joined(separator: " "))")
        }
        #endif
        if controllers.contains(where: containsIndex) {
            if pairsPages { host?.take(.showing(1...1, height: nil)) }
            host?.take(.showingIndex)
            return
        }
        showsIndex = false
        if controllers.allSatisfy(showsOnlyPreview), cross(onto: controllers) { return }
        honbakoChapterAdPagesChanged(to: controllers)
        if currentPage <= 0 || currentPage > displayPageCount { canonicalFocus = nil }
        if let range = visibleActualPageRange(in: controllers) {
            if let canonicalFocus, range.contains(canonicalFocus) {
                host?.take(.showing(canonicalFocus...canonicalFocus, height: nil))
            } else {
                canonicalFocus = nil
                if range.lowerBound == range.upperBound { host?.take(.showing(range.lowerBound...range.lowerBound, height: nil)) }
                else { host?.take(.showing(range, height: nil)) }
            }
            if let last = navigation.lastSettledPage, last != currentPage { navigation.travellingBack = currentPage < last }
            navigation.lastSettledPage = currentPage
            if let window = preloadWindow(around: currentPage, visibleCount: range.count) {
                for (index, entry) in graph.entries.enumerated() where !window.contains(index + 1) {
                    if entry.leaf.page != nil { entry.leaf.honbakoReleasePreloadedImage() }
                }
                loadNeighbourhood(around: currentPage, visibleCount: range.count)
            }
            probePageShapes(around: controllers.flatMap(displayPages(in:)))
            prepareNeighbours()
            if !graph.nextPreviews.isEmpty { honbakoPrepareChapterAd() }
            honbakoPreparePassedPages()
        }
        pageContentChanged()
        if graph.holdsSpreadBehindVisiblePages {
            Task { @MainActor [weak self] in self?.applyDeferredWideLeaves() }
        }
    }

    private func containsIndex(_ controller: UIViewController) -> Bool {
        controller is HonbakoIndexLeafViewController
            || (controller as? ReaderBookSpreadViewController)?.leaves.contains { $0 is HonbakoIndexLeafViewController } == true
    }

    private var visibleControllers: [UIViewController] { pager?.viewControllers ?? [] }
    private var visibleImages: [ReaderPageViewController] { imageLeaves(in: visibleControllers) }
    private var selectedImage: ReaderPageViewController? {
        let canonicalPage = pageInFocus
        return visibleImages.first { leaf in
            displayPages(in: leaf).contains { actualPageIndex(from: $0) == canonicalPage }
        }
    }

    var pageInFocus: Int {
        canonicalFocus ?? actualPageIndex(from: currentPage)
    }

    private var openingIsVisible: Bool {
        isViewLoaded && stateView == nil && !turning && currentPage >= 1 && chapter != nil
            && pageList.chapter == chapter && !pageList.pages.isEmpty
    }

    var honbakoReadyForOpening: Bool {
        openingIsVisible && (visibleControllers.contains(where: containsIndex)
            || (selectedImage?.pageView?.honbakoIsImageReady == true && visibleImages.allSatisfy { $0.pageView?.honbakoIsImageReady == true }
                && visibleWideLeaves.allSatisfy(\.honbakoIsImageReady)))
    }

    var honbakoOpeningImageFailed: Bool { openingIsVisible && selectedImage?.honbakoImageLoadFailed == true }
    var openingStage: PageOpeningStage? {
        honbakoReadyForOpening || honbakoOpeningImageFailed ? .ready : showsPagesLoading ? .laidOut : .waiting
    }
    private var showsPagesLoading: Bool {
        guard openingIsVisible, !honbakoOpeningImageFailed, let selectedImage else { return false }
        return selectedImage.pageView?.window != nil
            || visibleWideLeaves.contains { $0.canonicalController === selectedImage && $0.viewIfLoaded?.window != nil }
    }
    var showsChapterEnd: Bool {
        honbakoReadyForOpening && visibleImages.contains {
            $0.page?.chapterKey == pageList.chapter?.key && $0.page?.index == pageList.pages.count - 1
                && $0.pageView?.imageView.image != nil
        }
    }

    private var visibleWideLeaves: [ReaderBookWideLeafViewController] {
        visibleControllers.flatMap { controller in
            ((controller as? ReaderBookSpreadViewController)?.leaves ?? [controller])
                .compactMap { $0 as? ReaderBookWideLeafViewController }
        }
    }

    var isBook: Bool { true }
    var showsAd: Bool { chapterAd.isShowing }
    var strip: PageStrip {
        PageStrip(order: { .init(count: self.honbakoScrubberPageCount, current: self.honbakoScrubberCurrentPage, pairs: self.honbakoScrubberSpreads) },
                  page: { self.honbakoPageForScrubber($0) },
                  isInView: { self.honbakoIsDisplayPageVisible($0) && self.honbakoReadyForOpening },
                  prepares: { await self.honbakoPrepareDisplayPage($0) },
                  glides: { await self.honbakoAnimate(toDisplayPage: $0) })
    }

    func pagesPassed(limit: Int) -> [UIImage]? { honbakoPagesBeforeSpread(limit: limit) }
    var awaitsPassedPages: Bool { honbakoEarlierPagesPending }

    var zoomTarget: UIView? { selectedImage?.zoomView }
    var isZoomedIn: Bool {
        visibleImages.contains { leaf in
            guard let zoom = leaf.zoomView as? ZoomableScrollView else { return false }
            return zoom.isReadingZoomed || zoom.isPanelFitted
        } || visibleWideLeaves.contains { $0.zoomView.isReadingZoomed }
    }

    var honbakoZoomedPage: ZoomableScrollView? {
        (visibleImages.compactMap { $0.zoomView as? ZoomableScrollView } + visibleWideLeaves.map(\.zoomView))
            .first { $0.isReadingZoomed && !$0.isPanelFitted }
    }

    var coachedPage: ChapterPage? {
        guard viewIfLoaded?.window != nil, openingIsVisible, selectedImage?.pageView?.honbakoIsImageReady == true else { return nil }
        return selectedImage?.page
    }

    func pageContentChanged(of leaf: ReaderPageViewController) {
        let shown = visibleControllers.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
        if visibleImages.contains(where: { $0 === leaf }) || shown.contains(where: { ($0 as? ReaderPageViewController)?.isBlankLeaf == true }) {
            return pageContentChanged()
        }
        refreshBlankLeaves()
        configureJapaneseLearning(of: leaf, visible: false)
    }

    func pageContentChanged() {
        refreshBlankLeaves()
        updateCanvasEdges()
        updateJapaneseLearningVisibility()
        host?.take(.looksDifferent)
    }

    func updateCanvasEdges() {
        guard isViewLoaded else { return }
        let hadColors = canvasEdges.colors != nil, leaf = visibleControllers.first
        let turned = hadColors && canvasLeaf != nil && canvasLeaf !== leaf && canvasEdges.frame == view.bounds
        canvasLeaf = leaf
        canvasEdges.frame = view.bounds
        canvasEdges.layout(imageFrame: pagerRestingFrame ?? view.bounds)
        canvasEdges.fadeDuration = navigation.slide.isMoving ? HonbakoPageSlide.duration : turned ? 0.25 : 0
        guard stateView == nil, !chapterAd.isShowing, HonbakoDisplayCanvas.paperAvoidsDisplayCutout(in: view) else {
            canvasEdges.update(image: nil)
            rightPageEdges.update(image: nil)
            canvasEdges.trailingPageColors = nil
            if hadColors { refreshCanvasStatusBar() }
            return
        }
        let images = visibleImages
        let rightmost = readingMode == .rtl ? images.first : images.last
        let leftmost = readingMode == .rtl ? images.last : images.first
        let leaves = (visibleControllers.first as? ReaderBookSpreadViewController)?.leaves ?? visibleControllers
        let blank = leaves.map { ($0 as? ReaderPageViewController)?.isBlankLeaf == true }
        canvasEdges.blankSides = (blank.count == 2 && blank[0], blank.count == 2 && blank[1])
        canvasEdges.update(image: leftmost?.pageView?.imageView.image)
        rightPageEdges.update(image: images.count > 1 ? rightmost?.pageView?.imageView.image : nil)
        canvasEdges.trailingPageColors = rightPageEdges.colors
        if hadColors, canvasEdges.colors == nil { refreshCanvasStatusBar() }
    }

    private func refreshCanvasStatusBar() {
        parent?.setNeedsStatusBarAppearanceUpdate()
        parent?.navigationController?.setNeedsStatusBarAppearanceUpdate()
    }

    func reportRestoredPages() {
        guard stateView == nil, let visible = pager?.viewControllers, !visible.isEmpty else { return }
        if (1...max(1, displayPageCount)).contains(currentPage), displayPageCount > 0 {
            settled(on: visible)
        } else {
            pageContentChanged()
        }
    }

    func configureJapaneseLearning(enabled: Bool, onSelect: HonbakoJapaneseSelectionHandler?) {
        japaneseEnabled = enabled
        japaneseSelection = onSelect
        updateJapaneseLearningVisibility()
    }

    func setJapaneseLearningActive(_ active: Bool) {
        japaneseActive = active
        updateJapaneseLearningVisibility()
    }

    func updateJapaneseLearningVisibility() {
        let visible = visibleImages
        let show = japaneseEnabled && japaneseActive && !turning && viewIfLoaded?.window != nil && stateView == nil
        for wide in visibleWideLeaves {
            let enabled = japaneseEnabled && wide.canonicalController.page != nil
            wide.configureJapaneseLearning(enabled: enabled) { [weak self, weak wide] region, word, rect in
                guard let self, let wide, visibleWideLeaves.contains(where: { $0 === wide }), japaneseActive, !turning else { return }
                japaneseSelection?(region, word, rect)
            }
            wide.setJapaneseLearningVisible(show)
        }
        for leaf in pageViewControllers {
            configureJapaneseLearning(of: leaf, visible: show && visible.contains { $0 === leaf })
        }
    }

    private func configureJapaneseLearning(of leaf: ReaderPageViewController, visible: Bool) {
        guard let pageView = leaf.pageView else { return }
        let enabled = japaneseEnabled && leaf.page != nil
        pageView.configureJapaneseLearning(enabled: enabled) { [weak self, weak leaf] region, word, rect in
            guard let self, let leaf, visibleImages.contains(where: { $0 === leaf }), japaneseActive, !turning else { return }
            japaneseSelection?(region, word, rect)
        }
        pageView.setJapaneseLearningVisible(visible)
    }
}
