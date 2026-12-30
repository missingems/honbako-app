import HonbakoKit
import UIKit

final class ReaderPagedTextViewController: BaseObservingViewController, PartedScreen,
    UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    let pageList: ChapterPages
    weak var host: PageScreenHost?
    var chapter: HonbakoKit.Chapter?
    var readingMode: ReadingMode = .ltr
    private(set) var hasPaginated = false

    private var pager = ReaderPagedTextViewController.makePager(reduceMotion: UIAccessibility.isReduceMotionEnabled)
    private var shownStyle = TypeStyle()
    private var geometry: ReaderTextPageGeometry?
    private var doublePages = false
    private var text: String?
    private(set) var contents: [ReaderTextLayout.ContentsEntry] = []
    private var leaves: [TextSheet] = []
    private var pairs: [[Int]] = []
    private let prints = TextPagePrints()
    private var firstVisible = 0
    private var pendingStart: (page: Int, position: Double?)?
    private var previous: HonbakoKit.Chapter?
    private var followingChapter: HonbakoKit.Chapter?
    private var opening: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var generation = 0
    private var visibleRevision = 0

    private struct PaginationRequest: Equatable {
        let layout: ReaderTextPageGeometry
        let spreads: Bool
        let curling: Bool
        let style: TypeStyle
    }
    private var appliedPagination: PaginationRequest?
    private var pendingPagination: PaginationRequest?
    private var themePending = false
    private var pagination: Task<Void, Never>?
    private var paginationRevision = 0
    private var readingAnchor: Int?
    private var resizing = false
    private var pageControllers: [String: UIViewController] = [:]

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga) {
        pageList = ChapterPages(source: source, manga: manga)
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(letGoOfPrints),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    @objc private func letGoOfPrints() { prints.forgetPassed() }

    static func makePager(reduceMotion: Bool) -> UIPageViewController {
        guard !reduceMotion else { return UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal) }
        return HonbakoPageCurlViewController(readingMode: .ltr)
    }

    private var curls = !UIAccessibility.isReduceMotionEnabled

    private var opensAsBook: Bool { doublePages && curls }

    private lazy var swipes: [UISwipeGestureRecognizer] = [UISwipeGestureRecognizer.Direction.left, .right].map { direction in
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
        swipe.direction = direction
        return swipe
    }

    private let slide = HonbakoPageSlide()
    private let keyTurns = HonbakoKeyTurnQueue()

    private var animatesTurns: Bool { UserDefaults.standard.bool(forKey: "Reader.animatePageTransitions") }

    var pairsPages: Bool { isViewLoaded && hasPaginated && doublePages }
    var showsAd: Bool {
        guard isViewLoaded else { return false }
        return (pager.viewControllers ?? []).flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
            .contains { ($0 as? ChapterTransitionViewController)?.showsAd == true }
    }

    var honbakoCurlingPages: HonbakoPageCurlViewController? {
        honbakoLaysOutPages ? nil : pager as? HonbakoPageCurlViewController
    }

    var honbakoLaysOutPages: Bool { pagination != nil }

    func honbakoLayOutPagesNow() {
        guard !resizing, pagination != nil else { return }
        paginate(force: true)
    }

    override func buildScreen() {
        install(pager)
        swipes.forEach(view.addGestureRecognizer)
        applyTheme()
    }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) {
        moveAdjacent(forward: swipe.direction == .left)
    }

    private func updateTurnInput() {
        let drags = animatesTurns
        for recognizer in pager.gestureRecognizers where !(recognizer is UITapGestureRecognizer) {
            recognizer.isEnabled = drags
        }
        for case let scroll as UIScrollView in pager.view.subviews { scroll.isScrollEnabled = drags }
        for swipe in swipes { swipe.isEnabled = !drags }
    }

    private func install(_ pager: UIPageViewController) {
        for recognizer in pager.gestureRecognizers where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
        pager.dataSource = self
        pager.delegate = self
        addChild(pager)
        pager.view.frame = view.bounds
        pager.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        pager.view.backgroundColor = view.backgroundColor
        view.insertSubview(pager.view, at: 0)
        pager.didMove(toParent: self)
        updateTurnInput()
    }

    private func usePager() {
        guard (pager is HonbakoPageCurlViewController) != curls else { return }
        slide.stop()
        let old = pager
        old.willMove(toParent: nil)
        old.view.removeFromSuperview()
        old.removeFromParent()
        pager = Self.makePager(reduceMotion: !curls)
        install(pager)
    }

    override func observe() {
        let settings = ["Reader.pagedPageLayout", "Reader.textFontSize", "Reader.textLineSpacing",
                        "Reader.textHorizontalPadding", "Reader.textFontFamily", ReadingPaper.setting]
        for setting in settings {
            addObserver(forName: setting) { [weak self] _ in
                guard let self else { return }
                if paginate(force: true, after: .milliseconds(180)) == nil { applyTheme() } else { themePending = true }
            }
        }
        addObserver(forName: "Reader.animatePageTransitions") { [weak self] _ in self?.updateTurnInput() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !resizing else { return }
        paginate(after: hasPaginated ? .milliseconds(120) : .zero)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        stopMoving()
        slide.stop()
        resizing = true
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self else { return }
            resizing = false
            paginate()
        }
    }

    private func applyTheme() {
        overrideUserInterfaceStyle = ReadingPaper.shownStyle
        view.backgroundColor = ReadingPaper.shownGround
        pager.view.backgroundColor = view.backgroundColor
    }

    func abandonOpening() {
        generation += 1
        dropGlide()
        prints.forgetPassed()
        opening?.cancel()
        preparation?.cancel()
        pagination?.cancel()
        opening = nil
        preparation = nil
        pagination = nil
        pendingPagination = nil
        pageList.stop()
    }

    func open(_ chapter: HonbakoKit.Chapter, at page: Int) {
        opening?.cancel()
        opening = Task { [weak self] in
            await self?.loadChapter(chapter, startPage: page)
        }
    }

    func loadChapter(_ chapter: HonbakoKit.Chapter, startPage: Int = 0) async {
        generation += 1
        let request = generation
        preparation?.cancel()
        preparation = nil
        if self.chapter == chapter, hasPaginated, startPage > 0, startPage <= leaves.count {
            move(toPage: startPage - 1, animated: false)
            return
        }

        dropGlide()
        prints.forget()
        self.chapter = chapter
        hasPaginated = false
        text = nil
        contents = []
        pendingStart = nil
        leaves = []
        pairs = []
        readingAnchor = nil
        visiblePages = nil
        pageControllers.removeAll()
        pagination?.cancel()
        pagination = nil
        pendingPagination = nil
        appliedPagination = nil
        visibleRevision += 1
        if pageList.chapter != chapter || pageList.pages.isEmpty {
            guard await pageList.open(chapter) else { return }
        }
        guard !Task.isCancelled, request == generation else { return }
        let pages = pageList.pages
        guard !pages.isEmpty, pages.allSatisfy(\.isWriting), let content = pages.first?.writing() else {
            loadViewIfNeeded()
            slide.stop()
            pager.setViewControllers(nil, direction: .forward, animated: false)
            host?.take(.listed(pages))
            return
        }
        let position = startPage > 0 && startPage != .max
            ? await pageList.readingHeight(of: chapter) : nil
        guard !Task.isCancelled, request == generation else { return }
        previous = host?.neighbour(.previous, of: chapter)
        followingChapter = host?.neighbour(.next, of: chapter)
        pendingStart = (startPage, position)
        text = content
        loadViewIfNeeded()
        paginate(force: true)
        while !hasPaginated, request == generation, !Task.isCancelled, let running = pagination {
            await running.value
            if pagination == running { break }
        }
    }

    @discardableResult
    private func paginate(force: Bool = false, after delay: Duration = .zero) -> Task<Void, Never>? {
        guard let text, chapter != nil, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        let defaults = UserDefaults.standard
        var style = TypeStyle()
        func points(_ setting: String, or usual: CGFloat) -> CGFloat { defaults.object(forKey: setting) as? CGFloat ?? usual }
        style.face = defaults.string(forKey: ReaderTextFont.userDefaultsKey) ?? style.face
        style.size = points("Reader.textFontSize", or: style.size)
        style.leading = points("Reader.textLineSpacing", or: style.leading)
        style.sideMargin = points("Reader.textHorizontalPadding", or: style.sideMargin)
        style.headMargin = style.sideMargin

        let spreads = switch defaults.string(forKey: "Reader.pagedPageLayout") {
        case "double": true
        case "auto": view.bounds.width > view.bounds.height
        default: false
        }
        let curling = !UIAccessibility.isReduceMotionEnabled && view.bounds.width > view.bounds.height
        let layout = ReaderTextPageGeometry(size: view.bounds.size, safeAreaInsets: cutoutInsets,
                                            usesDoublePages: spreads, halves: spreads && curling,
                                            style: style)
        let request = PaginationRequest(layout: layout, spreads: spreads, curling: curling, style: style)
        if !force {
            if request == pendingPagination { return pagination }
            if request == appliedPagination {
                pagination?.cancel()
                pagination = nil
                pendingPagination = nil
                applyPendingTheme()
                return nil
            }
        }
        let size = style.column(on: layout.pageSize)
        guard size.width > 0, size.height > 0 else { return nil }

        pagination?.cancel()
        pendingPagination = request
        paginationRevision += 1
        let revision = paginationRevision
        let chapterGeneration = generation
        let wanted = ReaderTextLayout.Source(text: text, pageSize: layout.pageSize, style: style,
                                             ink: ReadingPaper.shownInk,
                                             boldText: UIAccessibility.isBoldTextEnabled)
        pagination = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            let laid: ReaderTextLayout?
            if let kept = ReaderTextLayoutCache.shared.layout(for: wanted) {
                laid = kept
            } else {
                let layoutJob = Task.detached(priority: .userInitiated) { await ReaderTextLayout.make(wanted) }
                laid = await withTaskCancellationHandler {
                    await layoutJob.value
                } onCancel: {
                    layoutJob.cancel()
                }
            }
            guard let self, let laid, !Task.isCancelled, revision == paginationRevision else { return }
            guard chapterGeneration == generation else { return abandonPagination(revision) }
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while (pager as? HonbakoPageCurlViewController)?.isTurning == true || slide.isMoving, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled else { return }
            }
            guard revision == paginationRevision else { return }
            guard chapterGeneration == generation else { return abandonPagination(revision) }
            contents = laid.contents
            apply(laid.pages, for: request)
        }
        return pagination
    }

    var currentContentsIndex: Int? {
        contents.lastIndex { $0.page <= firstVisible }
    }

    func openContents(at index: Int) {
        guard contents.indices.contains(index) else { return }
        move(toPage: contents[index].page, animated: false)
    }

    private func abandonPagination(_ revision: Int) {
        guard revision == paginationRevision else { return }
        pagination = nil
        pendingPagination = nil
        applyPendingTheme()
    }

    private func applyPendingTheme() {
        guard themePending else { return }
        themePending = false
        applyTheme()
    }

    private func apply(_ pages: [TextSheet], for request: PaginationRequest) {
        guard let chapter else { return }
        stopMoving()
        themePending = false
        pagination = nil
        pendingPagination = nil
        appliedPagination = request
        curls = request.curling
        usePager()
        shownStyle = request.style
        geometry = request.layout
        doublePages = request.spreads
        leaves = pages
        let abreast = doublePages ? 2 : 1
        pairs = stride(from: 1, through: leaves.count, by: abreast).map { Array($0..<min($0 + abreast, leaves.count + 1)) }
        pageControllers.removeAll()
        prints.forget()
        hasPaginated = true
        applyTheme()
        let source = pageList.source?.key ?? pageList.manga.sourceKey
        host?.take(.listed(leaves.map { .init(sourceKey: source, chapterKey: chapter.key, index: $0.index, content: .written("page")) }))

        guard !leaves.isEmpty else {
            slide.stop()
            pager.setViewControllers(nil, direction: .forward, animated: false)
            return
        }
        if let start = pendingStart {
            pendingStart = nil
            let index: Int
            if start.page == .max {
                index = leaves.count - 1
            } else if start.page > 0, let position = start.position, position.isFinite, position > 0 {
                index = Int((min(position, 1) * Double(leaves.count - 1)).rounded())
            } else {
                index = max(1, start.page) - 1
            }
            move(toPage: index, animated: false)
        } else {
            let anchor = readingAnchor
            move(toPage: leaves.lastIndex { $0.range.location <= (anchor ?? 0) } ?? 0, animated: false)
            if anchor != nil { readingAnchor = anchor }
        }
    }

    private var cutoutInsets: UIEdgeInsets {
        if let column = HonbakoDisplayCanvas.sideColumnInsets(in: view) { return column }
        guard HonbakoDisplayCanvas.avoidsDisplayCutout(in: view), let window = view.window else { return .zero }
        let safe = window.safeAreaInsets
        return UIEdgeInsets(top: safe.top > 20 ? safe.top : 0, left: safe.left, bottom: 0, right: safe.right)
    }

    func scrubberPreview(_ position: Int, forHover: Bool) async -> UIImage? {
        guard leaves.indices.contains(position - 1), let geometry else { return nil }
        let page = geometry.pageSize, column = shownStyle.column(on: page)
        guard page.width > 0, page.height > 0 else { return nil }
        let across = (page.width - column.width) / 2, down = (page.height - column.height) / 2
        let drawing = drawing(of: position - 1, size: page, insets: UIEdgeInsets(top: down, left: across, bottom: down, right: across),
                              number: nil)
        let aspect: CGFloat = 2 / 3
        let sheet = page.width / page.height > aspect
            ? CGSize(width: page.width, height: page.width / aspect)
            : CGSize(width: page.height * aspect, height: page.height)
        let ground = ReadingPaper.shownGround
        return await prints.print(position, large: forHover) {
            drawing.print(on: ground, sheet: sheet, pixels: forHover ? 720 : 240)
        }
    }

    func cachedScrubberPreview(_ position: Int, forHover: Bool) -> UIImage? { prints.kept(position, large: forHover) }

    private func drawing(of page: Int, size: CGSize, insets: UIEdgeInsets, number: NSTextAlignment?) -> TextSheetDrawing {
        TextSheetDrawing(sheet: leaves[page], size: size, insets: insets, number: number,
                         numberInk: ReadingPaper.shownInk.withAlphaComponent(0.45), tint: view.tintColor, traits: traitCollection)
    }

    private func pagesBefore(limit: Int) -> [Int] {
        Array(stride(from: firstVisible - 1, through: max(0, firstVisible - limit), by: -1))
    }

    private func printPassedPages() {
        guard hasPaginated, let geometry, let visiblePages else { return }
        let limit = HonbakoLastSpreadStore.earlierPageLimit, opens = host?.isOpeningBook == true
        let shown = ((visiblePages.lowerBound - 1)...(visiblePages.upperBound - 1)).reversed()
        let half = CGSize(width: view.bounds.width / (doublePages ? 2 : 1), height: view.bounds.height)
        guard half.width > 0, half.height > 0 else { return }
        let ground = ReadingPaper.shownGround, pixels = TextPagePrints.passedPixels * min(1, half.width / half.height)
        prints.pass(pagesBefore(limit: limit) + shown, near: (firstVisible - limit - 4)...(firstVisible + limit), soon: opens,
                    isStill: { [weak self] in self?.isStill ?? true }, draws: { [weak self] page in
            guard let self, leaves.indices.contains(page) else { return nil }
            let place: TextLeafViewController.Place = page.isMultiple(of: 2) ? .left : .right
            let insets = doublePages ? TextLeafViewController.insets(place, width: half.width, geometry: geometry) : geometry.textInsets
            let drawing = drawing(of: page, size: half, insets: insets, number: place == .left ? .left : .right)
            return { drawing.print(on: ground, sheet: half, pixels: pixels) }
        })
    }

    func pagesPassed(limit: Int) -> [UIImage]? { prints.passed(pagesBefore(limit: limit)) }

    var awaitsPassedPages: Bool { honbakoLaysOutPages || prints.isPassing }

    func move(toPage page: Int, animated: Bool) {
        guard !leaves.isEmpty else { return }
        let index = min(max(0, page), leaves.count - 1)
        guard let destination = numbered(at: index) else { return }
        show(destination, forward: index >= firstVisible, animated: animated)
    }

    func turn(left: Bool) {
        keyTurns.press(left: left, ready: { [weak self] in
            guard let self, !(pager is HonbakoPageCurlViewController) else { return true }
            return !pager.view.subviews.contains { ($0 as? UIScrollView).map { $0.isTracking || $0.isDragging || $0.isDecelerating } ?? false }
        }, play: { [weak self] left in self?.moveAdjacent(forward: !left) })
    }

    private func moveAdjacent(forward: Bool) {
        stopMoving()
        (pager as? HonbakoPageCurlViewController)?.finishSettlingTurnEarly()
        guard (pager as? HonbakoPageCurlViewController)?.isTurning != true,
              let current = pager.viewControllers?.first, let target = adjacent(to: current, forward: forward) else { return }
        show(target, forward: forward, animated: animatesTurns)
    }

    func go(toPage page: Int) { move(toPage: page - 1, animated: false) }

    private struct Glide {
        let number: Int
        let page: Int
        let ended: (Bool) -> Void
    }
    private var glide: Glide?
    private var glides = 0

    var isStill: Bool {
        glide == nil && !slide.isMoving && (pager as? HonbakoPageCurlViewController)?.isTurning != true
    }

    func glide(toPage place: Int) async -> Bool {
        stopMoving()
        guard hasPaginated, leaves.indices.contains(place - 1) else { return false }
        (pager as? HonbakoPageCurlViewController)?.finishSettlingTurnEarly()
        guard animatesTurns, view.window != nil, visiblePages?.contains(place) == false else {
            go(toPage: place)
            return visiblePages?.contains(place) == true
        }
        glides += 1
        let number = glides
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiting in
                glide = Glide(number: number, page: place - 1) { waiting.resume(returning: $0) }
                beginGlide(number, to: place - 1)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.glide?.number == number else { return }
                self?.stopMoving()
            }
        }
    }

    private func beginGlide(_ number: Int, to page: Int) {
        guard let target = numbered(at: page) else { return stopMoving() }
        let forward = page > firstVisible
        visibleRevision += 1
        guard let curl = pager as? HonbakoPageCurlViewController else {
            host?.take(.turning)
            slide.turn(pager, to: target, direction: forward ? .forward : .reverse) { [weak self] in
                self?.glideEnded(number, arrived: true, at: target)
            }
            return
        }
        let steps = (passedLeaves(to: page) + [target]).map {
            HonbakoPageCurlViewController.JourneyStep(controllers: [$0], direction: forward ? .forward : .reverse)
        }
        curl.animateJourney(through: steps, began: { [weak self] in self?.host?.take(.turning) }, didCompleteStep: { _, _ in },
                            completion: { [weak self] arrived in self?.glideEnded(number, arrived: arrived, at: target) })
    }

    private static let leavesPassedAtEachEnd = 3

    private func passedLeaves(to page: Int) -> [UIViewController] {
        guard let geometry else { return [] }
        let abreast = doublePages ? 2 : 1, from = firstVisible / abreast, to = page / abreast
        let between = Array(stride(from: from + (to > from ? 1 : -1), to: to, by: to > from ? 1 : -1))
        let each = Self.leavesPassedAtEachEnd
        return (between.count > 2 * each ? Array(between.prefix(each) + between.suffix(each)) : between).map { leaf in
            func passed(_ slot: Int, _ place: TextLeafViewController.Place, _ count: Int = 1) -> TextLeafViewController {
                TextLeafViewController(slot: slot, sheets: Array(leaves[slot..<min(slot + count, leaves.count)]), place: place,
                                       geometry: geometry, isPassed: true)
            }
            guard doublePages else { return passed(leaf, .alone) }
            guard opensAsBook else { return passed(2 * leaf, .facing, 2) }
            return ReaderBookSpreadViewController(leaves: [passed(2 * leaf, .left), passed(2 * leaf + 1, .right)])
        }
    }

    private func glideEnded(_ number: Int, arrived: Bool, at target: UIViewController) {
        guard let glide, glide.number == number else { return }
        guard arrived else { return stopMoving() }
        self.glide = nil
        landed(on: target)
        glide.ended(true)
    }

    func stopMoving() {
        guard let glide else { return }
        self.glide = nil
        move(toPage: glide.page, animated: false)
        glide.ended(true)
    }

    private func dropGlide() {
        guard let glide else { return }
        self.glide = nil
        (pager as? HonbakoPageCurlViewController)?.cancelCurrentTurn()
        slide.stop()
        glide.ended(false)
    }

    private func numbered(at index: Int) -> UIViewController? {
        guard leaves.indices.contains(index), let geometry else { return nil }
        if opensAsBook { return bookSpread(at: index) }
        let first = doublePages ? index - index % 2 : index
        return remembered("\(first)") {
            TextLeafViewController(slot: first, sheets: Array(leaves[first...].prefix(doublePages ? 2 : 1)),
                                   place: doublePages ? .facing : .alone, geometry: geometry)
        }
    }

    private func remembered<Controller: UIViewController>(_ key: String, make: () -> Controller?) -> Controller? {
        if let existing = pageControllers[key] as? Controller { return existing }
        guard let made = make() else { return nil }
        if pageControllers.count >= 8 {
            let shown = pager.viewControllers ?? []
            pageControllers = pageControllers.filter { _, controller in shown.contains { $0 === controller } }
        }
        pageControllers[key] = made
        return made
    }

    private func numberedRange(in controller: UIViewController) -> ClosedRange<Int>? {
        let papers = (controller as? ReaderBookSpreadViewController)?.leaves ?? [controller]
        let shown = papers.compactMap { $0 as? TextLeafViewController }.flatMap(\.sheets)
        guard let first = shown.first, let last = shown.last else { return nil }
        return first.index...last.index
    }

    private var bookPageCount: Int { leaves.count + leaves.count % 2 }

    private func bookSide(at slot: Int) -> UIViewController? {
        guard let geometry else { return nil }
        let pages = bookPageCount
        switch slot {
        case 0..<pages:
            return TextLeafViewController(slot: slot, sheets: leaves.indices.contains(slot) ? [leaves[slot]] : [],
                                          place: slot % 2 == 0 ? .left : .right, geometry: geometry)
        case -1: return boundary(forward: false)
        case pages: return boundary(forward: true)
        case -2, pages + 1:
            let forward = slot > 0
            let edge = boundary(forward: forward)
            if edge.chapter != nil { return ChapterGateViewController(chapterEnd: edge) }
            return TextLeafViewController(slot: slot, sheets: [], place: forward ? .right : .left, geometry: geometry)
        default: return nil
        }
    }

    private func bookSpread(at slot: Int) -> ReaderBookSpreadViewController? {
        let left = slot - ((slot % 2) + 2) % 2
        return remembered("book:\(left)") {
            guard let leftSide = bookSide(at: left), let rightSide = bookSide(at: left + 1) else { return nil }
            return ReaderBookSpreadViewController(leaves: [leftSide, rightSide])
        }
    }

    private func bookSlot(of controller: UIViewController) -> Int? {
        if let spread = controller as? ReaderBookSpreadViewController { return spread.leaves.first.flatMap(bookSlot(of:)) }
        if let leaf = controller as? TextLeafViewController { return leaf.slot }
        if let edge = controller as? ChapterTransitionViewController { return edge.forward ? bookPageCount : -1 }
        if let trigger = controller as? ChapterGateViewController {
            return trigger.chapterEnd.forward ? bookPageCount + 1 : -2
        }
        return nil
    }

    private func boundary(forward: Bool) -> ChapterTransitionViewController {
        ChapterTransitionViewController(current: chapter, chapter: forward ? followingChapter : previous, forward: forward) { [weak self] boundary in
            self?.prepareChapter(from: boundary)
        }
    }

    private func adjacent(to controller: UIViewController, forward: Bool) -> UIViewController? {
        if opensAsBook {
            return bookSlot(of: controller).flatMap { bookSpread(at: $0 + (forward ? 2 : -2)) }
        }
        if let range = numberedRange(in: controller) {
            let followingChapter = forward ? range.upperBound + 1 : range.lowerBound - 1
            return numbered(at: followingChapter) ?? boundary(forward: forward)
        }
        guard let boundary = controller as? ChapterTransitionViewController else { return nil }
        if forward == boundary.forward {
            return boundary.chapter == nil ? nil : ChapterGateViewController(chapterEnd: boundary)
        }
        return numbered(at: forward ? 0 : leaves.count - 1)
    }

    private func show(_ controller: UIViewController, forward: Bool, animated: Bool) {
        stopMoving()
        var controller = controller
        if opensAsBook, !(controller is ReaderBookSpreadViewController), let slot = bookSlot(of: controller) {
            guard let spread = bookSpread(at: slot) else { return }
            controller = spread
        }
        if !animated {
            (pager as? HonbakoPageCurlViewController)?.cancelCurrentTurn()
            slide.stop()
        }
        visibleRevision += 1
        let revision = visibleRevision
        if animated, !(pager is HonbakoPageCurlViewController), pager.viewControllers?.first !== controller {
            slide.turn(pager, to: controller, direction: forward ? .forward : .reverse) { [weak self] in
                guard let self, visibleRevision == revision else { return }
                landed(on: controller)
            }
            return
        }
        pager.setViewControllers([controller], direction: forward ? .forward : .reverse, animated: animated) { [weak self] finished in
            guard animated, let self, finished, visibleRevision == revision else { return }
            landed(on: controller)
        }
        if !animated { landed(on: controller) }
    }

    private func landed(on controller: UIViewController) {
        let sides = (controller as? ReaderBookSpreadViewController)?.leaves ?? [controller]
        if let trigger = sides.lazy.compactMap({ $0 as? ChapterGateViewController }).first {
            trigger.chapterEnd.performTransition()
            return
        }
        guard let range = numberedRange(in: controller) else { return }
        report(range)
    }

    private(set) var visiblePages: ClosedRange<Int>?
    var pageInFocus: Int { visiblePages?.upperBound ?? 0 }
    var showsChapterEnd: Bool { hasPaginated && !leaves.isEmpty && visiblePages?.upperBound == leaves.count }
    var isBook: Bool { true }

    var strip: PageStrip {
        PageStrip(order: hasPaginated && !leaves.isEmpty
                    ? { .init(count: self.leaves.count, current: self.firstVisible + 1, pairs: self.pairs) } : nil,
                  isInView: { self.glide == nil && self.visiblePages?.contains($0) == true },
                  glides: { await self.glide(toPage: $0) },
                  draws: { await self.scrubberPreview($0, forHover: $1) },
                  drawn: { self.cachedScrubberPreview($0, forHover: $1) })
    }

    private func report(_ range: ClosedRange<Int>) {
        firstVisible = range.lowerBound
        visiblePages = (range.lowerBound + 1)...(range.upperBound + 1)
        if leaves.indices.contains(range.lowerBound) { readingAnchor = leaves[range.lowerBound].range.location }
        let maximum = max(1, leaves.count - 1)
        host?.take(.showing(range.upperBound + 1...range.upperBound + 1, height: Double(range.upperBound) / Double(maximum)))
        printPassedPages()
    }

    private func prepareChapter(from boundary: ChapterTransitionViewController) {
        guard preparation == nil, let destination = boundary.chapter else { return }
        let request = generation
        preparation = Task { [weak self] in
            guard let self else { return }
            let pages = await pageList.prepare(destination)
            guard !Task.isCancelled, generation == request else { return }
            preparation = nil
            guard !pages.isEmpty else {
                show(boundary, forward: !boundary.forward, animated: false)
                return
            }
            host?.take(.entered(destination))
            if pages.allSatisfy(\.isWriting) {
                await loadChapter(destination, startPage: boundary.forward ? 0 : .max)
            } else {
                host?.take(.listed(pages))
            }
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        adjacent(to: viewController, forward: false)
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        adjacent(to: viewController, forward: true)
    }

    func pageViewController(_: UIPageViewController, willTransitionTo _: [UIViewController]) { host?.take(.dragged) }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                            previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let controller = pager.viewControllers?.first else { return }
        landed(on: controller)
    }
}
