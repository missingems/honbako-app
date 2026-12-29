import HonbakoKit
import SafariServices
import SwiftUI
import UIKit

final class ReaderViewController: BaseObservingViewController, UIGestureRecognizerDelegate, UIPencilInteractionDelegate {
    enum Reader { case paged, scroll, text }

    let session: ReadingSession
    let defaultReadingMode: ReadingMode
    let sourceDecidesReader: Bool
    private(set) var readingMode: ReadingMode
    private(set) weak var reader: PageScreen?
    private(set) var kind: Reader = .paged
    var readsRightToLeft: Bool { kind != .text && readingMode == .rtl }
    var book: ReaderPagedViewController? { reader as? ReaderPagedViewController }
    let controls = ReaderShellControls()
    let temporaryPageStore = ReaderTemporaryPageStore()
    private var discardsOnceClosed = false
    let look = ReaderLook()

    var source: HonbakoKit.Source? { session.source }
    var manga: HonbakoKit.Manga { session.manga }
    var chapter: HonbakoKit.Chapter { session.chapter }
    var pages: [ChapterPage] { session.pages }
    var bookInHand: HonbakoBook { HonbakoBook(manga: manga, reading: chapter, of: session.run.all) }
    var currentPage: Int { session.page }
    var totalPages: Int { session.pages.count }
    var honbakoPendingHistorySave: Task<Void, Never>? { session.writing }
    var honbakoIsClosing: Bool { session.isClosing }
    var honbakoIsPreparingOpening: Bool {
        get { session.isOpening }
        set { session.isOpening = newValue }
    }

    private(set) var honbakoOpeningFailureMessage: String?
    private(set) var honbakoOpeningFailureError: Error?
    var honbakoPageDidSettle: (() -> Void)?
    var honbakoOpeningIndex: HonbakoReaderIndex?
    #if HONBAKO_EXTERNAL_SOURCES
    var honbakoAutomaticOpeningLanguage: String?
    #endif
    var honbakoJapaneseLearningEnabled = false
    var honbakoJapaneseLearningActive = false
    var honbakoJapanesePhraseController: UIViewController?
    var honbakoJapanesePhraseViewport: CGSize?

    private let activity = UIActivityIndicatorView(style: .medium)
    let openPages = ReaderSettingsView.OpenPages()
    private var opening: Task<Void, Never>?
    let placeOffer = HonbakoReaderPlaceOffer()
    private(set) var statusHiddenWhileInactive = false

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter, startPage: Int? = nil) {
        session = ReadingSession(source: source, manga: manga, chapter: chapter, start: startPage)
        let series = ReadingMode.series(manga.identifier, viewer: manga.viewer,
                                        savedViewer: ReadingMode.savedViewer(for: manga.identifier))
        (defaultReadingMode, sourceDecidesReader, readingMode) = (series.source, series.sourceDecidesReader, series.mode)
        honbakoJapaneseLearningEnabled = HonbakoRomajiChoice.isOn(for: manga.identifier) && HonbakoProStore.cachedHasPro
        super.init()
    }

    deinit {
        let store = temporaryPageStore
        Task { await store.removeAll() }
    }

    override var canBecomeFirstResponder: Bool { true }
    override var prefersStatusBarHidden: Bool { barsHidden || statusHiddenWhileInactive }
    override var prefersHomeIndicatorAutoHidden: Bool { barsHidden }
    override var preferredStatusBarStyle: UIStatusBarStyle { barsHidden ? reader?.statusBarStyle ?? .default : .default }
    override var keyCommands: [UIKeyCommand]? { readerKeyCommands }

    override func buildScreen() {
        view.backgroundColor = HonbakoPaperSurface.backgroundColor
        view.accessibilityIdentifier = "Honbako.DirectReader"
        view.accessibilityValue = String(localized: "Loading chapter")
        activity.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(activity)
        NSLayoutConstraint.activate([
            activity.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activity.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        activity.startAnimating()
        mountReader(for: imageReaderKind)
        installReaderControls()
        loadNavbarTitle()
        updateTextThemeOverride()
        loadCurrentChapter()
    }

    override func observe() {
        addObserver(forName: ReadingMode.preferenceKey(for: manga.identifier)) { [weak self] _ in
            self?.reloadReadingMode()
        }
        addObserver(forName: ReadingMode.preferenceKey) { [weak self] _ in self?.reloadReadingMode() }
        addObserver(forName: "Reader.textReaderStyle") { [weak self] _ in self?.reloadTextStyle() }
        addObserver(forName: HonbakoPageListChange.notification) { [weak self] note in
            if let change = note.object as? HonbakoPageListChange { self?.honbakoTakeUp(change) }
        }
        addObserver(forName: HonbakoProStore.entitlementChangedNotification) { [weak self] _ in self?.honbakoJapaneseProAccessChanged() }
        addObserver(forName: ReadingPaper.setting) { [weak self] _ in self?.updateTextThemeOverride() }
        for key in ["Reader.downsampleImages", "Reader.cropBorders", "Reader.splitWideImages",
                    "Reader.reverseSplitOrder", "Reader.pagedPageOffset.\(manga.identifier)"] {
            addObserver(forName: key) { [weak self] _ in self?.reloadImageProcessing() }
        }
        addObserver(forName: "Reader.pagedPageOffset") { [weak self] _ in
            guard let self, UserDefaults.standard.object(forKey: "Reader.pagedPageOffset.\(manga.identifier)") == nil else { return }
            reloadImageProcessing()
        }
        addObserver(forName: UIScene.willDeactivateNotification) { [weak self] note in
            guard let self, let scene = note.object as? UIWindowScene, scene === viewIfLoaded?.window?.windowScene else { return }
            session.leave()
            honbakoSetJapaneseLearningActive(false)
            HonbakoAutomationService.shared.markReadingInactive()
        }
        addObserver(forName: UIScene.didEnterBackgroundNotification) { [weak self] note in
            guard let self, let scene = note.object as? UIWindowScene, scene === viewIfLoaded?.window?.windowScene else { return }
            setStatusHiddenWhileInactive(true)
        }
        addObserver(forName: UIScene.didActivateNotification) { [weak self] note in
            guard let self, let scene = note.object as? UIWindowScene, scene === viewIfLoaded?.window?.windowScene else { return }
            setStatusHiddenWhileInactive(false)
            refreshReaderControls()
            guard !honbakoIsPreparingOpening, !honbakoIsClosing else { return }
            honbakoSetJapaneseLearningActive(true)
            session.arrive()
            publishReading()
            honbakoLookElsewhere()
        }
    }

    private func setStatusHiddenWhileInactive(_ hidden: Bool) {
        guard statusHiddenWhileInactive != hidden else { return }
        statusHiddenWhileInactive = hidden
        setNeedsStatusBarAppearanceUpdate()
        navigationController?.setNeedsStatusBarAppearanceUpdate()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        layoutReaderControls()
        layoutTopEdge()
        let two = HonbakoReaderPresentation.resolve(viewport: view.bounds.size, readingMode: .rtl, reduceMotion: false).usesDoublePages
        if openPages.areTwo != two { openPages.areTwo = two }
        if controls.panelsOn { Task { @MainActor [weak self] in self?.honbakoPanelScreenChanged() } }
        if let viewport = honbakoJapanesePhraseViewport, viewport != view.bounds.size { honbakoDismissJapanesePhrase() }
    }

    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        if kind == .scroll { honbakoDismissJapanesePhrase() }
        super.viewWillTransition(to: size, with: coordinator)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        ReadDownloads.reader = self
        followSystemAppearance()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let opened = manga.identifier
        Task { await NotificationManager.shared.removeDeliveredNotifications(for: opened) }
        #if DEBUG
        debugRiffleIfAsked()
        #endif
        guard !honbakoIsPreparingOpening, !honbakoIsClosing else { return }
        _ = becomeFirstResponder()
        honbakoSetJapaneseLearningActive(true)
        session.arrive()
        HonbakoWatchTurns.shared.shows(self)
        honbakoFollowAssistantPageAccess()
        revealControlsOnOpen()
    }

    func revealControlsOnOpen() {
        if UIAccessibility.isVoiceOverRunning { showBars() } else { refreshReaderControls() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopFollowingSystemAppearance()
        HonbakoWatchTurns.shared.left(self)
        cancelReaderNavigation(suspendImages: true)
        guard !honbakoIsPreparingOpening else { return }
        honbakoSetJapaneseLearningActive(false)
        if !honbakoIsClosing { session.leave() }
        if ReadDownloads.reader === self { ReadDownloads.reader = nil }
        ReadDownloads.clear()
        HonbakoAutomationService.shared.markReadingInactive()
        HonbakoPageCoachingService.shared.detachReader(owner: self)
    }

    private var imageReaderKind: Reader { readingMode.scrolls ? .scroll : .paged }

    private func mountReader(for target: Reader, force: Bool = false) {
        if !force, kind == target, let reader {
            reader.readingMode = target == .text ? .ltr : readingMode
            return
        }
        honbakoPageDidSettle?()
        if let outgoing = reader {
            outgoing.host = nil
            cancelReaderNavigation()
            outgoing.abandonOpening()
            outgoing.setJapaneseLearningActive(false)
            honbakoDismissJapanesePhrase()
            outgoing.willMove(toParent: nil)
            outgoing.view.removeFromSuperview()
            outgoing.removeFromParent()
        }
        kind = target
        let screen = makeScreen(for: target)
        screen.host = self
        screen.readingMode = target == .text ? .ltr : readingMode
        reader = screen
        addChild(screen)
        screen.view.frame = view.bounds
        screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(screen.view, at: 0)
        screen.didMove(toParent: self)
        wireReaderControls(to: screen)
        honbakoConfigureJapaneseLearning()
        updateTextThemeOverride()
        updateTextSettingsItem()
        refreshReaderControls()
    }

    private func makeScreen(for kind: Reader) -> PageScreen {
        switch kind {
        case .paged:
            let book = ReaderPagedViewController(source: source, manga: manga, temporaryPageStore: temporaryPageStore)
            book.honbakoOpeningIndex = honbakoOpeningIndex
            book.honbakoSelectIndexChapter = { [weak self] chapter in self?.selectIndexChapter(chapter) }
            return book
        case .scroll:
            return StripViewController(source: source, manga: manga, temporaryPageStore: temporaryPageStore)
        case .text:
            let layout = UserDefaults.standard.string(forKey: "Reader.textReaderStyle") ?? "paged"
            if let unit = GuidedPlace.Unit(rawValue: layout) {
                return ReaderGuidedTextViewController(source: source, manga: manga, unit: unit)
            }
            return layout == "paged" ? ReaderPagedTextViewController(source: source, manga: manga)
                : ReaderTextViewController(source: source, manga: manga)
        }
    }

    private func updateTextSettingsItem() {
        let symbol = kind == .text ? "textformat.size" : "slider.horizontal.3"
        let identifier = kind == .text ? "Honbako.Reader.TextSettings" : "Honbako.Reader.Settings"
        guard navigationItem.rightBarButtonItem?.accessibilityIdentifier != identifier else { return }
        let item = UIBarButtonItem(title: NSLocalizedString("reader.settings"), image: UIImage(systemName: symbol),
                                   primaryAction: UIAction { [weak self] _ in self?.openReaderSettings() })
        item.accessibilityIdentifier = identifier
        navigationItem.rightBarButtonItem = item
    }

    func setReadingMode(_ mode: String?) {
        let effective = ReadingMode.resolve(series: mode,
            default: UserDefaults.standard.string(forKey: ReadingMode.preferenceKey), source: defaultReadingMode,
            sourceDecidesReader: sourceDecidesReader)
        guard readingMode != effective else { return }
        readingMode = effective
        guard isViewLoaded, kind != .text else { return }
        session.leave()
        let page = session.pageToReturnTo
        mountReader(for: imageReaderKind)
        reader?.open(chapter, at: page)
        refreshReaderControls()
        (navigationController as? HonbakoDirectReaderController)?.bookTransition?.prioritizeBackSwipe()
    }

    private func reloadReadingMode() {
        setReadingMode(UserDefaults.standard.string(forKey: ReadingMode.preferenceKey(for: manga.identifier)))
    }

    private func reloadTextStyle() {
        guard kind == .text else { return }
        let height = session.place?.height
        session.leave()
        let page = max(1, currentPage), requested = chapter, save = session.writing
        Task { [weak self] in
            await save?.value
            guard let self, chapter == requested, kind == .text else { return }
            mountReader(for: .text, force: true)
            reader?.pageList.heightLeft = height
            reader?.open(chapter, at: page)
        }
    }

    private func reloadImageProcessing() {
        guard kind != .text, currentPage > 0 else { return }
        reader?.open(chapter, at: currentPage)
    }

    func loadCurrentChapter() {
        guard isViewLoaded else {
            loadViewIfNeeded()
            return
        }
        if session.run.listed.isEmpty { Task { [weak self] in await self?.loadChapterList() } }
        opening?.cancel()
        opening = Task { [weak self] in
            guard let self, let page = await session.findStart(), !Task.isCancelled else { return }
            reader?.open(chapter, at: page)
        }
    }

    func cancelChapterOpening() {
        opening?.cancel()
        opening = nil
    }

    func loadChapterList() async {
        guard await session.refreshChapters() else { return }
        refreshReaderControls()
        bookInHandChanged()
        reader?.neighboursChanged()
    }

    func honbakoFollow(_ laterChapters: Task<[HonbakoKit.Chapter], Never>?) {
        guard let laterChapters else { return }
        Task { [weak self] in
            let chapters = await laterChapters.value
            while self?.honbakoIsPreparingOpening == true { try? await Task.sleep(for: .milliseconds(200)) }
            guard let self, session.take(chapters) else { return }
            reader?.neighboursChanged()
            bookInHandChanged()
        }
    }

    private func bookInHandChanged() { (navigationController as? HonbakoDirectReaderController)?.bookInHandChanged() }

    func go(to chapter: HonbakoKit.Chapter, at page: Int) {
        take(.entered(chapter))
        reader?.open(chapter, at: page)
    }

    private func selectIndexChapter(_ selected: HonbakoKit.Chapter) {
        if selected == chapter { book?.move(toPage: 1, animated: false) } else { go(to: selected, at: 1) }
    }

    private func list(_ pages: [ChapterPage]) {
        session.show(pages)
        activity.stopAnimating()
        guard !pages.isEmpty else {
            if honbakoIsPreparingOpening {
                honbakoOpeningFailureError = reader?.pageList.trouble
                honbakoOpeningFailureMessage = String(localized: "This chapter couldn’t be loaded.")
            }
            updateFilmstrip()
            return
        }
        (honbakoOpeningFailureMessage, honbakoOpeningFailureError) = (nil, nil)
        let isText = pages.allSatisfy(\.isWriting)
        if isText != (kind == .text) {
            let page = session.start ?? max(1, currentPage)
            mountReader(for: isText ? .text : imageReaderKind)
            reader?.pageList.keep(pages, of: chapter)
            reader?.open(chapter, at: page)
        }
        updateFilmstrip()
        if reader?.strip.draws != nil { controls.scrubber.reloadThumbnails() }
        if case .changed(let change)? = session.standing { honbakoTakeUp(change) }
    }

    private func show(_ range: ClosedRange<Int>, height: Double?) {
        guard let move = session.move(to: range, height: height) else {
            honbakoPageDidSettle?()
            return
        }
        if move.turned { honbakoPanelPagesChanged() }
        if move.moved { honbakoPageDidSettle?() }
        viewIfLoaded?.accessibilityValue = String(localized: "\(chapterLabel), page \(currentPage)")
        updateFilmstrip()
        guard !honbakoIsPreparingOpening, !honbakoIsClosing else { return }
        if move.turned {
            honbakoDismissJapanesePhrase()
            placeOffer.dismiss()
        }
        session.read(after: move)
        publishReading()
        if showsChapterEnd { session.finish() }
    }

    private func pagesLookDifferent() {
        honbakoPageDidSettle?()
        setNeedsStatusBarAppearanceUpdate()
        updateFilmstrip()
        guard !honbakoIsPreparingOpening, !honbakoIsClosing else { return }
        if showsChapterEnd { session.finish() }
        HonbakoPageCoachingService.shared.refreshVisiblePage()
    }
}

extension ReaderViewController: PageScreenHost {
    var isOpeningBook: Bool { session.isOpening }

    func neighbour(_ side: ChapterRun.Side, of chapter: HonbakoKit.Chapter) -> HonbakoKit.Chapter? {
        session.neighbour(side, of: chapter)
    }

    func endsBook(after chapter: HonbakoKit.Chapter) -> Bool { session.run.endsBook(after: chapter) }

    func take(_ event: PageEvent) {
        switch event {
        case .entered(let chapter):
            guard session.enter(chapter) else { return }
            honbakoDismissJapanesePhrase()
            honbakoConfigureJapaneseLearning()
            loadNavbarTitle()
            updateFilmstrip()
            bookInHandChanged()
        case .listed(let pages): list(pages)
        case .showing(let range, let height): show(range, height: height)
        case .showingIndex:
            honbakoPageDidSettle?()
            session.showIndex()
            viewIfLoaded?.accessibilityValue = String(localized: "Chapter index")
            updateFilmstrip()
        case .finished: session.finish()
        case .looksDifferent: pagesLookDifferent()
        case .uncovered: honbakoPanelPagesChanged()
        case .touched: controls.scrubber.cancelPreview()
        case .turning:
            honbakoPanelTurnBegan()
            hideBarsForPageTurn()
        case .dragged:
            if UserDefaults.standard.bool(forKey: "Reader.hideBarsOnSwipe") { tuckControlsAway() }
        }
    }
}

extension ReaderViewController {
    var pageInFocus: Int { session.showsIndex ? 0 : reader?.pageInFocus ?? currentPage }
    var zoomTarget: UIView? { book?.zoomTarget }

    var showsAd: Bool { reader?.showsAd ?? false }

    var honbakoShowsWholePages: Bool { !showsAd && reader?.isZoomedIn != true }

    var honbakoPlace: HonbakoLastSpreadStore.Place? {
        guard let page = session.place?.pages.lowerBound else { return nil }
        return .init(chapterKey: chapter.key, page: page, finished: session.hasFinished || showsChapterEnd)
    }

    var showsChapterEnd: Bool {
        guard reader?.showsChapterEnd == true else { return false }
        if case .changed(let change)? = session.standing { return change.endIsShown }
        return true
    }

    var honbakoPageMovesWithBars: Bool { session.showsIndex || showsAd || reader?.movesWithBars == true }

    func honbakoDidOpenPreparedBook() {
        guard honbakoIsPreparingOpening else { return }
        honbakoIsPreparingOpening = false
        honbakoSetJapaneseLearningActive(true)
        session.arrive()
        _ = becomeFirstResponder()
        if let place = session.place { show(place.pages, height: place.height) }
        revealControlsOnOpen()
        honbakoFollowAssistantPageAccess()
        honbakoLookElsewhere(olderThan: 60)
    }

    func honbakoBookClosingBegan(keepingBars: Bool = false) {
        guard !honbakoIsClosing else { return }
        controls.barsOutstay = keepingBars && !barsHidden
        if honbakoJapaneseLearningEnabled { honbakoPageDidSettle?() }
        placeOffer.dismiss(animated: false)
        session.leave()
        session.isClosing = true
        honbakoSetJapaneseLearningActive(false)
        cancelReaderNavigation(suspendImages: true)
        if !controls.barsOutstay { refreshReaderControls() }
        HonbakoPageCoachingService.shared.detachReader(owner: self)
    }

    func honbakoSetBookTransitioning(_ transitioning: Bool) {
        controls.barsOutstay = false
        controls.inputSuspended = transitioning
        refreshReaderControls()
    }

    func honbakoBookClosingCancelled() {
        guard honbakoIsClosing else { return }
        if honbakoJapaneseLearningEnabled { honbakoPageDidSettle?() }
        session.isClosing = false
        controls.barsOutstay = false
        honbakoSetJapaneseLearningActive(true)
        refreshReaderControls()
        honbakoFollowAssistantPageAccess()
    }

    func discardBook() {
        discardsOnceClosed = true
        dismiss(animated: true) { [weak self] in self?.close() }
    }

    func honbakoBookDidClose() {
        session.end()
        if discardsOnceClosed {
            let saving = session.writing, series = manga.key
            Task { await saving?.value; await OwnFiles.discard(series) }
        }
        HonbakoPageCoachingService.shared.detachReader(owner: self)
        let store = temporaryPageStore
        Task { await store.removeAll() }
    }

    @objc func close() {
        guard !honbakoIsClosing else { return }
        let savesDuringClose = (navigationController as? HonbakoDirectReaderController)?
            .bookTransition?.prepareReturn != nil
        honbakoBookClosingBegan(keepingBars: savesDuringClose && !honbakoPageMovesWithBars
            && navigationController?.presentingViewController != nil)
        let save = session.writing
        Task { [weak self] in
            if !savesDuringClose { await save?.value }
            guard let self else { return }
            if let navigationController, navigationController.presentingViewController != nil {
                navigationController.dismiss(animated: true)
            } else if let navigationController, navigationController.viewControllers.first !== self {
                navigationController.popViewController(animated: true)
            } else {
                dismiss(animated: true)
            }
        }
    }

    func updateReadPosition() async {
        if !honbakoIsClosing { session.leave() }
        await session.writing?.value
    }

    func publishReading() {
        HonbakoWatchTurns.shared.shows(self)
        guard !Choices.readsInPrivate.value else {
            HonbakoAutomationService.shared.markReadingInactive()
            return
        }
        guard !honbakoIsPreparingOpening, !honbakoIsClosing, !session.showsIndex, viewIfLoaded?.window != nil,
              let visible = session.place?.pages else { return }
        HonbakoAutomationService.shared.updateReading(sourceId: manga.sourceKey, mangaId: manga.key, title: manga.title,
            chapterId: chapter.key, chapterTitle: chapter.title.flatMap { $0.isEmpty ? nil : $0 } ?? chapterLabel,
            chapterNumber: chapter.chapterNumber, volumeNumber: chapter.volumeNumber, page: visible.lowerBound,
            totalPages: totalPages, lastVisiblePage: visible.upperBound)
    }

    var honbakoCanFollowAssistantPageAccess: Bool {
        honbakoMayShareAssistantPage && !honbakoIsPreparingOpening && !honbakoIsClosing
            && presentedViewController == nil && viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
    }

    func honbakoPageCoachingCapture() -> HonbakoPageCoachingCapture? {
        guard honbakoCanFollowAssistantPageAccess, !session.showsIndex, let visible = session.place?.pages else { return nil }
        guard let page = reader?.coachedPage, page.sourceKey == (source?.key ?? manga.sourceKey), page.chapterKey == chapter.key,
              page.index >= 0, page.index < totalPages else { return nil }
        return .init(page: page, source: source, sourceId: manga.sourceKey, mangaId: manga.key, title: manga.title,
                     chapterId: chapter.key, chapterTitle: chapter.title ?? chapterLabel,
                     chapterNumber: chapter.chapterNumber.map(Double.init), canonicalPage: page.index + 1,
                     totalPages: totalPages, lastVisiblePage: visible.upperBound)
    }
}
