import AsyncDisplayKit
import HonbakoKit
import Nuke
import UIKit

final class StripViewController: BaseObservingViewController, PageScreen {
    let pageList: ChapterPages
    weak var host: PageScreenHost?
    var readingMode: ReadingMode = .webtoon { didSet { layout.gap = readingMode == .webtoon ? 0 : 15 } }

    let collectionNode: ASCollectionNode
    var scrollView: UIScrollView { collectionNode.view }
    let layout = StripLayout()
    let store: ReaderTemporaryPageStore
    let margins = SideMargins()
    let warmer = PageWarmer(decodes: true)

    var chapter: HonbakoKit.Chapter?
    var parts = Strip()
    private(set) var stand: HonbakoChapterBoundaryView?
    private var opening: Task<Void, Never>?
    private var openingPage = 1

    private(set) var middlePage = 1
    var toldPage: Int?

    let note = HonbakoReaderChapterHUD()
    var hasNotedEnd = false

    var journey = 0
    var glides = 0
    var isScrolling = false
    lazy var steps = HonbakoStepScroll { [weak self] in
        guard let self else { return 0...0 }
        return 0...max(0, scrollView.contentSize.height - scrollView.bounds.height)
    } rested: { [weak self] in self?.cameToRest() }

    var readsOn = UserDefaults.standard.bool(forKey: StripViewController.readsOnSetting)
    static let readsOnSetting = "Reader.verticalInfiniteScroll"
    var growth: [ChapterRun.Side: Task<Void, Never>] = [:]
    var growthRound = 0
    var readyNext = ReadyNext()

    var guideIsOn = false
    var guideIsActive = false
    var guideSelects: HonbakoJapaneseSelectionHandler?

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga, temporaryPageStore: ReaderTemporaryPageStore) {
        store = temporaryPageStore
        pageList = ChapterPages(source: source, manga: manga, store: temporaryPageStore)
        collectionNode = ASCollectionNode(collectionViewLayout: layout)
        collectionNode.collectionViewClass = StripCollectionView.self
        let ground = ASDisplayNode()
        ground.addSubnode(collectionNode)
        super.init(node: ground)
        (collectionNode.dataSource, collectionNode.delegate) = (self, self)
        collectionNode.setTuningParameters(.init(leadingBufferScreenfuls: 3, trailingBufferScreenfuls: 1), for: .full, rangeType: .preload)
        prepareScrolling()
        margins.onSettingsChanged = { [weak self] in self?.marginsChanged() }
    }

    private func prepareScrolling() {
        let scroll = scrollView
        scroll.accessibilityIdentifier = "Honbako.Reader.VerticalScroll"
        (scroll.delaysContentTouches, scroll.scrollsToTop) = (false, false)
        (scroll.bounces, scroll.alwaysBounceVertical, scroll.isScrollEnabled) = (false, true, true)
        (scroll.showsVerticalScrollIndicator, scroll.showsHorizontalScrollIndicator) = (false, false)
        scroll.contentInsetAdjustmentBehavior = .never
        collectionNode.contentInset = .zero
        (scroll.minimumZoomScale, scroll.maximumZoomScale) = (1, 1)
        if #available(iOS 27.0, *) {
            for edge in [scroll.topEdgeEffect, scroll.bottomEdgeEffect, scroll.leftEdgeEffect, scroll.rightEdgeEffect] { edge.isHidden = true }
        }
    }

    override func buildScreen() {
        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    override func observe() {
        addObserver(forName: Self.readsOnSetting) { [weak self] change in
            self?.readsOn = change.object as? Bool ?? UserDefaults.standard.bool(forKey: Self.readsOnSetting)
            self?.reshapeJoints()
        }
        addObserver(forName: UIApplication.didReceiveMemoryWarningNotification) { _ in
            AppLog.note("Memory is short: the strip lets go of its decoded pages")
            ImagePipeline.shared.cache.removeAll(caches: [.memory])
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if collectionNode.frame != view.bounds { collectionNode.frame = view.bounds }
        takeShape(view.bounds.size)
        if toldPage == nil, stand == nil, !parts.all.isEmpty { look() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        updateGuide()
        readyNext.asked = nil
        prepareNext(around: middlePage)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        setJapaneseLearningActive(false)
        readyNext.forget()
        pageList.rest()
        warmer.cool()
    }

    override func viewWillTransition(to size: CGSize, with turn: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: turn)
        let guided = guideIsActive
        setJapaneseLearningActive(false)
        stopMoving()
        layout.rememberMiddle()
        turn.animate { [weak self] _ in
            guard let self else { return }
            takeShape(size)
            layout.invalidateLayout()
            view.layoutIfNeeded()
            scrollView.contentOffset = layout.targetContentOffset(forProposedContentOffset: scrollView.contentOffset)
        } completion: { [weak self] _ in
            self?.layout.forgetMiddle()
            if guided { self?.setJapaneseLearningActive(true) }
        }
    }

    private func takeShape(_ size: CGSize) {
        guard size.width > 0, size.height > 0, margins.change({ $0.isPortrait = size.height >= size.width }) else { return }
        collectionNode.relayoutItems()
        layout.invalidateLayout()
    }

    private func marginsChanged() {
        collectionNode.visibleNodes.forEach { $0.setNeedsLayout() }
        if scrollView.contentOffset.y > 0.5 { layout.keepMiddle() }
        layout.invalidateLayout()
    }

    func open(_ chapter: HonbakoKit.Chapter, at page: Int) {
        letGo(of: chapter)
        pageList.letGo(except: chapter)
        self.chapter = chapter
        (openingPage, middlePage, toldPage) = (max(1, page), max(1, page), nil)
        lay(Strip())
        putUpStand()
        opening = Task { [weak self] in
            guard let self, await pageList.open(chapter), !Task.isCancelled, self.chapter?.id == chapter.id else { return }
            fill(with: pageList.pages, of: chapter, at: page)
        }
    }

    func abandonOpening() {
        letGo(of: nil)
        pageList.stop()
        pagesOnScreen.forEach { $0.stopLoading() }
    }

    private func letGo(of next: HonbakoKit.Chapter?) {
        layout.unpin()
        stopMoving()
        opening?.cancel()
        opening = nil
        stopGrowing()
        if next == nil || next?.id != readyNext.id { warmer.cool() }
        readyNext.forget()
    }

    private func fill(with pages: [ChapterPage], of chapter: HonbakoKit.Chapter, at wanted: Int) {
        host?.take(.listed(pages))
        guard !Task.isCancelled else { return }
        guard !pages.isEmpty else {
            stand?.showError { [weak self] in self?.open(chapter, at: wanted) }
            return
        }
        lay(Strip([.init(chapter, pages: pages)]))
        let page = min(max(wanted, 1), pages.count)
        (openingPage, middlePage) = (page, page)
        layout.pin(IndexPath(item: page, section: 0))
        scrollView.layoutIfNeeded()
        takeDownStand()
        loadFullRange()
        look()
    }

    private func lay(_ strip: Strip) {
        parts = strip
        collectionNode.reloadData()
        collectionNode.waitUntilAllUpdatesAreProcessed()
    }

    func loadFullRange() { collectionNode.updateCurrentRange(with: .full) }

    private func putUpStand() {
        let paper = stand ?? HonbakoChapterBoundaryView(frame: view.bounds)
        paper.frame = view.bounds
        paper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        paper.showLoading()
        view.addSubview(paper)
        stand = paper
        node.accessibilityElements = [paper]
        updateGuide()
    }

    private func takeDownStand() {
        stand?.removeFromSuperview()
        stand = nil
        node.accessibilityElements = nil
        updateGuide()
    }

    func scrollViewDidScroll(_: UIScrollView) { look() }

    func look() {
        let pages = pagesOnScreen
        if guideIsOn { updateGuide(on: pages) }
        pages.forEach { $0.placeLoadingSign() }
        isScrolling = true

        guard stand == nil, let chapter, pageList.chapter?.id == chapter.id, var middle else { return }
        if readsOn, parts.all[middle.section].chapter.id != chapter.id {
            enter(parts.all[middle.section])
            guard let now = self.middle else { return }
            middle = now
        }
        guard let page = parts.number(at: middle) else { return }
        middlePage = page
        prepareNext(around: page)
        guard page != toldPage else { return }
        toldPage = page
        host?.take(.showing(page...page, height: nil))
    }

    private var middle: IndexPath? {
        let screen = scrollView.bounds
        return screen.height > 0 ? layout.plan.path(at: screen.midY) : nil
    }

    private func enter(_ part: Strip.Part) {
        chapter = part.chapter
        toldPage = nil
        readyNext.forget()
        host?.take(.entered(part.chapter))
        let pages = part.pages
        host?.take(.listed(pages))
        pageList.show(pages, of: part.chapter)
        renewJoints()
        if let host { note.show(host.name(of: part.chapter), in: view, overControls: !host.barsHidden) }
    }

    var pageInFocus: Int { min(max(middlePage, 1), max(1, parts.part(of: chapter)?.pages.count ?? 0)) }

    var pagesOnScreen: [StripPageCell] { collectionNode.visibleNodes.compactMap { $0 as? StripPageCell } }

    private var ownPagesOnScreen: [StripPageCell] {
        guard stand == nil, let key = chapter?.key else { return [] }
        return pagesOnScreen.filter { $0.page.chapterKey == key }
    }

    var honbakoReadyForOpening: Bool { ownPagesOnScreen.contains { $0.honbakoIsImageReady } }
    var honbakoOpeningImageFailed: Bool { ownPagesOnScreen.contains { $0.honbakoImageLoadFailed } }

    var openingStage: PageOpeningStage? {
        guard stand == nil, let chapter, pageList.chapter?.id == chapter.id,
              let path = parts.path(ofPage: layout.isPinned ? openingPage : pageInFocus, in: chapter),
              let cell = collectionNode.nodeForItem(at: path) as? StripPageCell else { return .waiting }
        if layout.isPinned {
            guard let top = top(of: path), abs(scrollView.contentOffset.y - top) <= 0.5 else { return .waiting }
        }
        if cell.honbakoIsImageReady || cell.honbakoImageLoadFailed { return .ready }
        return cell.hasContent ? .laidOut : .waiting
    }

    var showsChapterEnd: Bool {
        guard let count = parts.part(of: chapter)?.pages.count, count > 0 else { return false }
        return ownPagesOnScreen.contains { $0.page.index + 1 == count && $0.honbakoIsImageReady }
    }

    var coachedPage: ChapterPage? {
        guard viewIfLoaded?.window != nil else { return nil }
        let page = pageInFocus
        return ownPagesOnScreen.first { !$0.page.isWriting && $0.page.index + 1 == page && $0.honbakoIsImageReady }?.page
    }

    var strip: PageStrip {
        PageStrip(isInView: { self.honbakoIsCanonicalPageVisible($0) && self.honbakoReadyForOpening },
                  glides: { await self.honbakoAnimate(toCanonicalPage: $0) })
    }
}
