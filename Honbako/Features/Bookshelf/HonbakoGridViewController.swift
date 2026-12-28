import HonbakoKit
import SwiftUI
import UIKit

final class HonbakoGridViewController: UIViewController {
    private let store: HonbakoLibraryStore
    private let opening = HonbakoGridOpeningState()
    private let search = HonbakoSearchPresentation()
    private let insertion = HonbakoLibraryInsertionState()
    private var openingTask: Task<Void, Never>?
    private var openingDeadline: Task<Void, Never>?
    private var openingAttempt = UUID()
    private var pendingHistorySave: Task<Void, Never>?
    private var loadingController: HonbakoReaderLoadingViewController? {
        didSet {
            guard loadingController !== oldValue else { return }
            if loadingController == nil {
                letGoOfShelf()
                showsClock(true)
            } else { holdShelf() }
        }
    }
    private var heldShelf: UIView?
    private var hidesClock = false
    private var loadingSource: HonbakoBookTransitionSource?
    private var openingReady: UUID?
    private var stagedReader: HonbakoDirectReaderController?
    private var hostController: UIViewController?
    private var pickerController: HonbakoVolumePickerViewController?
    private var pickerSource: HonbakoBookTransitionSource?
    private var isMovingVolumes = false

    init() {
        store = HonbakoLibraryStore(lastShelf: .shared, firstShelf: HonbakoFirstShelf.launch)
        HonbakoFirstShelf.launch = nil
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var prefersStatusBarHidden: Bool { hidesClock }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityIdentifier = "Honbako.Grid.Screen"
        let continueReading: (HonbakoBook, HonbakoBookTransitionSource?) -> Void = { [weak self] book, source in
            guard let self else { source?.finish(); return }
            openReader(book, source: source, chapter: nil)
        }
        let host = UIHostingController(rootView: HonbakoMainView(
            store: store, opening: opening, search: search, insertion: insertion,
            openBook: openBook
        ).environment(\.honbakoContinueReading, continueReading))
        hostController = host
        host.view.backgroundColor = .systemBackground
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        guard let canvas = view else { return }
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: canvas.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: canvas.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func holdShelf() {
        guard traitCollection.userInterfaceIdiom == .phone else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(70))
            guard let self, let loading = loadingController, heldShelf == nil else { return }
            if HonbakoDeviceModel.isPhoneDuo, let picture = hostController?.view.snapshotView(afterScreenUpdates: false) {
                picture.frame = view.bounds
                picture.isUserInteractionEnabled = false
                view.insertSubview(picture, belowSubview: pickerController?.view ?? loading.view)
                heldShelf = picture
            }
            showsClock(false)
        }
    }

    private func letGoOfShelf() {
        heldShelf?.removeFromSuperview()
        heldShelf = nil
    }

    private func showsClock(_ shows: Bool) {
        guard hidesClock == shows else { return }
        hidesClock = !shows
        if HonbakoDeviceModel.isPhoneDuo { pickerController?.showsClose(shows) }
        UIView.animate(withDuration: 0.2) { self.setNeedsStatusBarAppearanceUpdate() }
    }

    override func viewWillTransition(to newSize: CGSize, with turn: any UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: newSize, with: turn)
        letGoOfShelf()
    }

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !search.isPresented { becomeFirstResponder() }
        prepareAds()
    }

    private func prepareAds() {
        guard HonbakoChapterAds.shared.isOn, presentedViewController == nil,
              UserDefaults.standard.integer(forKey: HonbakoWelcomeGate.completionKey) != 0 else { return }
        HonbakoChapterAds.shared.prepare(from: self)
    }

    override var keyCommands: [UIKeyCommand]? {
        guard presentedViewController == nil, loadingController == nil else { return nil }
        if pickerController != nil {
            return [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeVolumes),
                                 discoverabilityTitle: String(localized: "Close Series"))]
        }
        return [
            UIKeyCommand(input: "f", modifierFlags: .command, action: #selector(revealSearch), discoverabilityTitle: "Search Manga"),
            UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(dismissSearch), discoverabilityTitle: String(localized: "Close Search"))
        ]
    }

    @objc private func escapeVolumes() {
        hidePicker()
    }

    @objc private func revealSearch() {
        guard presentedViewController == nil, loadingController == nil, pickerController == nil else { return }
        search.reveal()
    }

    @objc private func dismissSearch() {
        view.endEditing(true)
        search.query = ""
        search.dismiss()
    }

    func openWidgetURL(_ url: URL) {
        guard url.scheme == "honbako", url.host == "widget" else { return }
        loadViewIfNeeded()
        if let reader = presentedViewController as? HonbakoDirectReaderController {
            if let target = HonbakoWidgetSnapshot.resumeTarget(from: url),
               let manga = reader.readerViewController?.manga,
               manga.sourceKey == target.source, manga.key == target.manga,
               target.chapter == nil || target.chapter == reader.readerViewController?.chapter.key { return }
            Task { @MainActor [weak self, weak reader] in
                await reader?.readerViewController?.updateReadPosition()
                self?.dismiss(animated: false) { [weak self] in self?.openWidgetURL(url) }
            }
            return
        }
        if presentedViewController != nil {
            dismiss(animated: false) { [weak self] in self?.openWidgetURL(url) }
            return
        }
        if loadingController != nil {
            cancelOpeningAttempt()
            removeStagedReader()
            removeLoading()
        }
        if url.path == "/pro" {
            guard presentedViewController == nil else { return }
            present(UIHostingController(rootView: HonbakoProView(feature: .widgets)), animated: true)
            return
        }
        if url.path == "/notifications" {
            opening.inboxRequested = true
            return
        }
        guard let target = HonbakoWidgetSnapshot.resumeTarget(from: url) else { return }
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await store.refreshForReturn() else {
                let alert = UIAlertController(title: String(localized: "Library Unavailable"),
                    message: String(localized: "Your library couldn’t be loaded. Open Honbako and try again."), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "general.ok"), style: .default))
                if presentedViewController == nil { present(alert, animated: true) }
                return
            }
            guard let book = store.library.first(where: { $0.id.sourceKey == target.source && $0.id.mangaKey == target.manga }) else {
                let alert = UIAlertController(title: String(localized: "Manga Unavailable"),
                    message: String(localized: "This manga is no longer in your library."), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "general.ok"), style: .default))
                if presentedViewController == nil { present(alert, animated: true) }
                return
            }
            guard presentedViewController == nil, loadingController == nil else { return }
            if let key = target.chapter {
                let id = ChapterIdentifier(sourceKey: target.source, mangaKey: target.manga, chapterKey: key)
                let chapter = await LibraryDatabase.shared.container.offMain { context in
                    context.chapter(id)?.asGiven()
                }
                guard presentedViewController == nil, loadingController == nil else { return }
                if let chapter, !chapter.locked {
                    openReader(book, source: nil, chapter: chapter, asVolume: false)
                    return
                }
            }
            if book.bookmark != nil { openReader(book, source: nil, chapter: nil) } else { openBook(book, source: nil) }
        }
    }

    private func openBook(_ book: HonbakoBook, source: HonbakoBookTransitionSource?) {
        if book.opensVolumes { showVolumes(book, source: source) }
        else { openReader(book, source: source, chapter: nil) }
    }

    private func showVolumes(_ book: HonbakoBook, source: HonbakoBookTransitionSource?) {
        guard pickerController == nil, presentedViewController == nil,
              loadingController == nil, !isMovingVolumes
        else { source?.finish(); return }
        let origin = source?.frame(in: view)
        store.cancelSearch()
        view.endEditing(true)
        let model = HonbakoVolumeShelfModel(book: book, provider: HonbakoLibraryVolumeProvider(store: store))
        let picker = HonbakoVolumePickerViewController(model: model, opening: opening)
        picker.close = { [weak self] in self?.hidePicker() }
        picker.openVolume = { [weak self, weak model] volume, tile in
            guard let self else { tile?.finish(); return }
            model?.openedKey = volume.chapter.key
            let current = store.library.first { $0.id == book.id } ?? book
            openReader(current, source: tile, chapter: volume.chapter)
        }
        pickerController = picker
        pickerSource = source
        addChild(picker)
        picker.view.frame = view.bounds
        picker.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picker.view.alpha = 0
        view.addSubview(picker.view)
        picker.didMove(toParent: self)
        opening.heldSeriesID = book.presentation.id
        UIAccessibility.post(notification: .screenChanged, argument: picker.view)
        guard let origin, !origin.isEmpty, !UIAccessibility.isReduceMotionEnabled else {
            opening.liftSeries()
            UIView.animate(withDuration: 0.25, animations: { picker.view.alpha = 1 }) { _ in source?.finish() }
            return
        }
        isMovingVolumes = true
        let shelfBook = source?.currentView
        let image = (source?.view as? UIImageView)?.image ?? source?.coverArtwork
        Task { @MainActor [weak self] in
            await self?.liftSeries(model: model, into: picker, from: origin, image: image, shelfBook: shelfBook)
            shelfBook?.alpha = 1
            source?.finish()
            self?.isMovingVolumes = false
        }
    }

    private func liftSeries(model: HonbakoVolumeShelfModel, into picker: HonbakoVolumePickerViewController,
                            from origin: CGRect, image: UIImage?, shelfBook: UIView?) async {
        let transition = HonbakoVolumeStackTransition(container: view)
        defer { transition.remove() }
        let loading = HonbakoVolumeLoadingFlag()
        Task { @MainActor in
            defer { loading.isDone = true }
            await model.prepare()
            await withTaskGroup(of: Void.self) { group in
                for volume in model.stack(limit: HonbakoVolumeStackTransition.stackLimit) {
                    group.addTask { @MainActor in await model.loadArtwork(for: volume) }
                }
            }
        }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(300))
        while !loading.isDone, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(16))
        }
        let stack = model.stack(limit: HonbakoVolumeStackTransition.stackLimit)
        let cards = stack.map { HonbakoVolumeStackTransition.Card(key: $0.chapter.key, image: model.cover(for: $0)) }
        guard let top = cards.first else {
            opening.liftSeries()
            await Self.fade(picker.view, to: 1)
            return
        }
        model.arrivingKeys = Set(cards.map(\.key))
        model.focusKey = top.key
        let targets = await picker.tileFrames(for: cards.map(\.key), in: view, waitingForLayout: true)
        opening.liftSeries()
        shelfBook?.alpha = 0
        await transition.open(cards, from: origin, seriesImage: image, into: targets, revealing: picker.view)
        model.arrivingKeys = []
        try? await Task.sleep(for: .milliseconds(50))
    }

    private func hidePicker() {
        guard let picker = pickerController, loadingController == nil, presentedViewController == nil,
              !isMovingVolumes else { return }
        pickerController = nil
        let destination = pickerSource?.frame(in: view)
        let shelfBook = pickerSource?.currentView
        pickerSource = nil
        picker.willMove(toParent: nil)
        becomeFirstResponder()
        isMovingVolumes = true
        let model = picker.model
        Task { @MainActor [weak self] in
            guard let self else { return }
            let refresh = Task { await self.store.refresh() }
            let landing = model.openedKey.flatMap { key in model.volumes.first { $0.chapter.key == key } }
                .map { model.cover(for: $0) }
            let stack = model.stack(limit: HonbakoVolumeStackTransition.stackLimit)
            let sources = await picker.tileFrames(for: stack.map(\.chapter.key), in: view, waitingForLayout: false)
            let cards = stack.filter { sources[$0.chapter.key] != nil }
                .map { HonbakoVolumeStackTransition.Card(key: $0.chapter.key, image: model.cover(for: $0)) }
            if let destination, !destination.isEmpty, !cards.isEmpty, !UIAccessibility.isReduceMotionEnabled {
                let transition = HonbakoVolumeStackTransition(container: view)
                model.arrivingKeys = Set(cards.map(\.key))
                await transition.close(cards, from: sources, hiding: picker.view, toward: destination,
                                        seriesImage: landing ?? (shelfBook as? UIImageView)?.image ?? model.seriesCover)
                await refresh.value
                opening.heldSeriesID = nil
                try? await Task.sleep(for: .milliseconds(32))
                transition.remove()
            } else {
                await Self.fade(picker.view, to: 0)
                await refresh.value
                opening.heldSeriesID = nil
            }
            picker.view.removeFromSuperview()
            picker.removeFromParent()
            UIAccessibility.post(notification: .screenChanged, argument: nil)
            isMovingVolumes = false
        }
    }

    private static func fade(_ view: UIView, to alpha: CGFloat, duration: TimeInterval = 0.25) async {
        await withCheckedContinuation { continuation in
            UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .curveEaseOut],
                           animations: { view.alpha = alpha }) { _ in continuation.resume() }
        }
    }

    private func openReader(_ book: HonbakoBook, source: HonbakoBookTransitionSource?, chapter: HonbakoKit.Chapter?,
                            asVolume: Bool = true) {
        #if DEBUG
        HonbakoLoadProbe.begin("open")
        #endif
        let volumeKey = asVolume ? chapter?.key : nil
        guard presentedViewController == nil, loadingController == nil else { source?.finish(); return }
        search.suspendKeyboard()
        store.cancelSearch()
        view.endEditing(true)
        let tile = source?.view as? HonbakoGridBookView
        let snapshot = tile.map { $0.hasLoadedCover ? $0.image : nil } ?? (source?.view as? UIImageView)?.image
        let loading = HonbakoReaderLoadingViewController(book: book, snapshot: snapshot,
            canvasAspect: source?.closedPose == nil ? 0.68 : HonbakoGridBookPose.canvasAspect)
        loading.openingChapterKey = chapter?.key
        loadingController = loading
        loadingSource = source
        HonbakoLiveAccent.shared.enter(book)
        addChild(loading)
        loading.view.frame = view.bounds
        loading.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(loading.view)
        loading.didMove(toParent: self)
        loading.sourceFrame = { [weak source, weak loading] in
            guard let loading, loading.isViewLoaded else { return nil }
            return source?.frame(in: loading.view)
        }
        loading.beginLoading(from: source?.view)
        opening.bookID = book.presentation.id
        opening.chapterKey = volumeKey
        loading.closeBook = { [weak self, weak loading] in
            guard let self, let loading, self.loadingController === loading else { return }
            self.cancelOpeningAttempt()
            self.removeStagedReader()
            self.showsClock(true)
            loading.returnToSource(frame: { source?.frame(in: loading.view) }) { [weak self, weak loading] in
                guard let self, self.loadingController === loading else { return }
                self.removeLoading()
                source?.finish()
            }
        }
        loading.retry = { [weak self, weak loading] in
            guard let loading else { return }
            self?.prepareReader(book: book, source: source, chapter: chapter, volumeKey: volumeKey, loading: loading)
        }
        loading.recover = { [weak self, weak loading] failure in
            guard let loading else { return }
            self?.recover(from: failure, book: book, source: source, chapter: chapter, volumeKey: volumeKey, loading: loading)
        }
        prepareReader(book: book, source: source, chapter: chapter, volumeKey: volumeKey, loading: loading)
    }

    static let openingTimeLimit: Duration = .seconds(25)

    static let earlierPagesWait: CFTimeInterval = 0.6

    private func prepareReader(book: HonbakoBook, source: HonbakoBookTransitionSource?, chapter: HonbakoKit.Chapter?,
                               volumeKey: String?, loading: HonbakoReaderLoadingViewController) {
        cancelOpeningAttempt()
        removeStagedReader()
        loading.showLoading()
        let attempt = openingAttempt
        openingDeadline = Self.openingDeadline(after: Self.openingTimeLimit, stillWaiting: { [weak self, weak loading] in
            guard let self, let loading else { return false }
            return openingAttempt == attempt && loadingController === loading && openingReady != attempt
        }, expire: { [weak self, weak loading] in
            guard let self, let loading else { return }
            failOpening(.deadline, book: book, attempt: attempt, loading: loading)
        })
        openingTask = Task { [weak self, weak loading] in
            guard let self else { return }
            await pendingHistorySave?.value
            guard !Task.isCancelled, let loading, loadingController === loading, openingAttempt == attempt else { return }
            let spreadKey = HonbakoLastSpreadStore.key(for: book.manga)
            let keptPages = loading.keptPages ?? Task.detached(priority: .userInitiated) {
                await HonbakoLastSpreadStore.shared.earlierPages(for: spreadKey)
            }
            let outcome = await store.openReader(book: book, chapter: chapter)
            guard !Task.isCancelled, loadingController === loading, openingAttempt == attempt else { return }
            let selection: HonbakoReaderOpening
            switch outcome {
            case .ready(let opening): selection = opening
            case .failed(let failure):
                failOpening(failure, attempt: attempt, loading: loading)
                return
            case nil: return
            }
            let position = selection.selection
            let reader = ReaderViewController(source: position.source, manga: position.manga,
                                              chapter: position.chapter, startPage: position.startPage)
            reader.honbakoIsPreparingOpening = true
            reader.honbakoFollow(position.laterChapters)
            #if HONBAKO_EXTERNAL_SOURCES
            reader.honbakoAutomaticOpeningLanguage = selection.automaticLanguage
            #endif
            let presentation = HonbakoDirectReaderController(content: reader)
            let spreads = HonbakoBookSpreadCache()
            spreads.cachesSurface = { [weak reader] in reader?.reader?.isBook ?? false }
            spreads.isStill = { [weak reader] in reader?.reader?.isStill ?? true }
            spreads.movesWithBars = { [weak reader] in reader?.honbakoPageMovesWithBars ?? true }
            reader.honbakoPageDidSettle = { [weak spreads, weak reader] in
                spreads?.readerDidSettle { reader?.reader?.view }
            }
            stage(presentation)
            guard await reader.honbakoWaitForOpening() else {
                guard !Task.isCancelled, loadingController === loading, openingAttempt == attempt else { return }
                if let source = position.source {
                    await HonbakoChapterPageListCache.shared.invalidate(.init(source: source,
                        manga: position.manga, chapter: position.chapter), keepsList: Connection.now == .none)
                }
                let error = reader.honbakoOpeningFailureError
                failOpening(error == nil && reader.honbakoOpeningFailureMessage == nil ? .deadline : .failed(.other),
                            error: error, book: book, attempt: attempt, loading: loading)
                return
            }
            guard !Task.isCancelled, loadingController === loading, openingAttempt == attempt, stagedReader === presentation else { return }
            openingReady = attempt
            #if DEBUG
            HonbakoLoadProbe.mark("pagesReady")
            #endif
            openingDeadline?.cancel()
            openingDeadline = nil
            await Self.adoptPassedPages(await keptPages.value, for: reader, manga: book.manga)
            guard !Task.isCancelled, loadingController === loading, openingAttempt == attempt, stagedReader === presentation else { return }
            var print: UIImage?
            var earlier: [UIImage]?
            var paired = false
            let stillOpening = { [weak self, weak loading] () -> Bool in
                guard let self, let loading else { return false }
                return !Task.isCancelled && loadingController === loading && openingAttempt == attempt && stagedReader === presentation
            }
            repeat {
                guard await waitForRoomToPresent(while: stillOpening) else { return }
                let paged = reader.book
                let waitEnds = CACurrentMediaTime() + Self.earlierPagesWait
                while paged?.honbakoEarlierPagesPending == true, CACurrentMediaTime() < waitEnds, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(10))
                }
                guard stillOpening() else { return }
                await spreads.prepareAway(reader.reader?.view)
                guard stillOpening() else { return }
                #if DEBUG
                HonbakoBookOpeningFrameLog.shared.measure("reader print") { spreads.prepare(reader.reader?.view) }
                #else
                spreads.prepare(reader.reader?.view)
                #endif
                earlier = paged?.honbakoPagesBeforeSpread(limit: HonbakoLastSpreadStore.earlierPageLimit)
                paired = reader.reader?.pairsPages ?? false
                print = spreads.preparedImage
                #if DEBUG
                if HonbakoBookOpeningDebug.withholdsPrint { print = nil }
                #endif
            } while presentedViewController != nil
            loading.printReader = { [weak self, weak reader, weak presentation, weak spreads] in
                guard let self, let reader, let presentation, let spreads, stagedReader === presentation,
                      let screen = view.window?.bounds.size else { return nil }
                return await Self.printStaged(reader.reader, in: stagingWindow, for: screen, spreads: spreads,
                                              rightToLeft: reader.readsRightToLeft)
            }
            #if DEBUG
            HonbakoLoadProbe.mark("bookOpens")
            #endif
            await loading.prepareOpening(print: print, earlierPages: earlier, layout: (paired, reader.readsRightToLeft),
                                         place: reader.honbakoPlace)
            guard !Task.isCancelled, loadingController === loading, openingAttempt == attempt else { return }
            if presentedViewController != nil {
                loading.waitsForRoom = true
                let room = await waitForRoomToPresent(while: { [weak self, weak loading] in
                    guard let self, let loading else { return false }
                    return !Task.isCancelled && loadingController === loading && openingAttempt == attempt
                })
                loading.waitsForRoom = false
                guard room else { return }
            }
            await loading.screenFollowed()
            guard !Task.isCancelled, loadingController === loading, openingAttempt == attempt else { return }
            spreads.prepare(reader.reader?.view)
            unstage(presentation)
            reader.view.accessibilityIdentifier = "Honbako.DirectReader"
            configureOpening(presentation, book: book, chapterKey: volumeKey, source: source, loading: loading,
                             spreads: spreads)
            loading.view.isUserInteractionEnabled = false
            present(presentation, animated: true) { [weak self, weak presentation, weak reader] in
                let isPresented = presentation?.presentingViewController != nil
                self?.removeLoading(preservingSource: isPresented)
                self?.openingTask = nil
                guard isPresented else { return }
                reader?.honbakoDidOpenPreparedBook()
                if !Choices.readsInPrivate.value {
                    Task { await LibraryDatabase.shared.change("note that a book was opened") { $0.book(book.id).place?.lastOpened = Date() } }
                }
            }
        }
    }

    static func adoptPassedPages(_ read: HonbakoLastSpreadStore.EarlierPages?, for reader: ReaderViewController,
                                 manga: HonbakoKit.Manga, from store: HonbakoLastSpreadStore = .shared) async {
        let key = HonbakoLastSpreadStore.key(for: manga)
        guard let paged = reader.book, let place = reader.honbakoPlace,
              let facts = store.facts(for: key),
              facts.shows(chapterKey: place.chapterKey, page: place.page), facts.paired == paged.pairsPages,
              !facts.paired || facts.pageOffset == nil
                || facts.pageOffset == ReaderPagedViewController.pageOffset(for: manga.identifier) else { return }
        var kept = read
        if kept?.facts != facts { kept = await store.earlierPages(for: key) }
        guard let kept, kept.facts == facts, reader.reader === paged else { return }
        paged.honbakoAdoptPassedPages(kept.pages)
    }

    static let restagingWait: CFTimeInterval = 0.8

    static func printStaged(_ reader: PageScreen?, in staging: UIWindow?, for screen: CGSize,
                            spreads: HonbakoBookSpreadCache, rightToLeft: Bool,
                            wait: CFTimeInterval = restagingWait) async -> HonbakoReaderLoadingViewController.ReaderPrint? {
        guard let reader, screen.width > 1, screen.height > 1 else { return nil }
        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled else { return nil }
        if let staging, staging.bounds.size != screen {
            staging.frame = CGRect(origin: staging.frame.origin, size: screen)
        }
        (staging ?? reader.view.window)?.layoutIfNeeded()
        reader.view.layoutIfNeeded()
        let ends = CACurrentMediaTime() + wait
        if let text = reader as? ReaderPagedTextViewController {
            text.honbakoLayOutPagesNow()
            while text.honbakoLaysOutPages {
                guard CACurrentMediaTime() < ends else { return nil }
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return nil }
            }
        }
        let paged = reader as? ReaderPagedViewController
        while paged?.honbakoEarlierPagesPending == true, CACurrentMediaTime() < ends {
            try? await Task.sleep(for: .milliseconds(10))
            guard !Task.isCancelled else { return nil }
        }
        await spreads.prepareAway(reader.view)
        guard !Task.isCancelled else { return nil }
        spreads.prepare(reader.view)
        guard let print = spreads.preparedImage,
              HonbakoReaderLoadingViewController.printFits(print, screen: screen) else { return nil }
        return .init(print: print,
                     earlierPages: paged?.honbakoPagesBeforeSpread(limit: HonbakoLastSpreadStore.earlierPageLimit),
                     paired: reader.pairsPages, rightToLeft: rightToLeft)
    }

    private func waitForRoomToPresent(while valid: () -> Bool) async -> Bool {
        await Self.waitForRoomToPresent(on: self, while: valid)
    }

    static func openingDeadline(after limit: Duration, time: HonbakoForegroundTime = .shared,
                                step: Duration = .seconds(1), stillWaiting: @escaping @MainActor () -> Bool,
                                expire: @escaping @MainActor () -> Void) -> Task<Void, Never> {
        let start = time.mark()
        return Task { @MainActor in
            do { try await time.sleep(for: limit, since: start, step: step) } catch { return }
            guard !Task.isCancelled, stillWaiting() else { return }
            expire()
        }
    }

    static func waitForRoomToPresent(on presenter: UIViewController, while valid: () -> Bool,
                                     step: Duration = .milliseconds(50)) async -> Bool {
        while presenter.presentedViewController != nil {
            guard valid() else { return false }
            do { try await Task.sleep(for: step) } catch { return false }
        }
        return valid()
    }

    private func cancelOpeningAttempt() {
        openingAttempt = UUID()
        openingDeadline?.cancel()
        openingDeadline = nil
        openingTask?.cancel()
        openingTask = nil
    }

    private func failOpening(_ failure: HonbakoOpenFailure, attempt: UUID, loading: HonbakoReaderLoadingViewController) {
        guard openingAttempt == attempt, loadingController === loading else { return }
        cancelOpeningAttempt()
        removeStagedReader()
        loading.showFailure(failure)
    }

    private func failOpening(_ cause: HonbakoOpenFailure.Cause, error: Error? = nil, book: HonbakoBook, attempt: UUID,
                             loading: HonbakoReaderLoadingViewController) {
        guard openingAttempt == attempt, loadingController === loading else { return }
        cancelOpeningAttempt()
        removeStagedReader()
        let stopped = openingAttempt
        Task { [weak self, weak loading] in
            let failure = await HonbakoOpenFailure.resolve(cause, sourceKey: book.sourceKey, error: error)
            guard let self, let loading, openingAttempt == stopped, loadingController === loading else { return }
            loading.showFailure(failure)
        }
    }

    private func recover(from failure: HonbakoOpenFailure, book: HonbakoBook, source: HonbakoBookTransitionSource?,
                         chapter: HonbakoKit.Chapter?, volumeKey: String?, loading: HonbakoReaderLoadingViewController) {
        guard loadingController === loading, presentedViewController == nil else { return }
        let failed = openingAttempt
        let reopen = { [weak self, weak loading] in
            guard let self, let loading, loadingController === loading, openingAttempt == failed else { return }
            loading.becomeFirstResponder()
            prepareReader(book: book, source: source, chapter: chapter, volumeKey: volumeKey, loading: loading)
        }
        let sourceIsLoaded = { SourceList.isOpen(book.sourceKey) }
        switch failure.recovery {
        case nil:
            reopen()
        case .turnOnSource:
            guard let key = failure.disabledKey else { return reopen() }
            loading.showLoading()
            Task {
                await SourceList.shared.turn(key, on: true)
                reopen()
            }
        case .addSource:
            let showRepositories = { [weak self] in
                guard let self else { return }
                presentAddSource { if sourceIsLoaded() { reopen() } }
            }
            #if HONBAKO_JAVA_EXTENSIONS
            loading.showLoading()
            Task { [weak self, weak loading] in
                let offer = await self?.reinstallOffer(for: book.sourceKey)
                guard let self, let loading, loadingController === loading, openingAttempt == failed else { return }
                loading.showFailure(failure)
                guard let offer, presentedViewController == nil else { return showRepositories() }
                present(JavaExtensionReinstallPrompt.alert(for: offer) { [weak self] choice in
                    guard let self, loadingController === loading, openingAttempt == failed else { return }
                    switch choice {
                    case .install: reinstall(offer, sourceKey: book.sourceKey, attempt: failed, loading: loading, reopen: reopen)
                    case .showRepositories: showRepositories()
                    case .cancel: loading.becomeFirstResponder()
                    }
                }, animated: true)
            }
            #else
            showRepositories()
            #endif
        case .addPersonalServer:
            presentRecovery(NavigationStack {
                HonbakoPersonalServerView(closesWhenAdded: true)
                    .navigationTitle("Personal Server")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { HonbakoRecoveryCloseButton() } }
            }.honbakoTint()) { if sourceIsLoaded() { reopen() } }
        case .signInToServer, .openServerSettings:
            guard let key = failure.serverKey else { return reopen() }
            presentRecovery(HonbakoSourceReconnectView(sourceID: key)) { reopen() }
        }
    }

    private func presentRecovery<Content: View>(_ content: Content, didDismiss: @escaping () -> Void) {
        let host = HonbakoRecoveryHost(rootView: content)
        host.didDismiss = { [weak self] in
            if let self, presentedViewController == nil { loadingController?.becomeFirstResponder() }
            didDismiss()
        }
        present(host, animated: true)
    }

    private func presentAddSource(didDismiss: @escaping () -> Void) {
        presentRecovery(NavigationStack {
            HonbakoExtensionsView()
                .toolbar { ToolbarItem(placement: .cancellationAction) { HonbakoRecoveryCloseButton() } }
        }.honbakoTint(), didDismiss: didDismiss)
    }

    #if HONBAKO_JAVA_EXTENSIONS
    private func reinstallOffer(for sourceKey: String) async -> JavaExtensionRepositories.Offer? {
        guard JavaExtensionSources.isJavaKey(sourceKey), JavaExtensionRuntime.isAvailable else { return nil }
        let sourceID = String(sourceKey.dropFirst(JavaExtensionSources.keyPrefix.count + 1))
        for repository in JavaExtensionRepositories.all() {
            guard let offers = try? await JavaExtensionRepositories.offers(in: repository) else { continue }
            if let offer = offers.first(where: { offer in
                offer.isSupported && offer.package.sources.contains { $0.id == sourceID }
            }) { return offer }
        }
        return nil
    }

    private func reinstall(_ offer: JavaExtensionRepositories.Offer, sourceKey: String, attempt: UUID,
                           loading: HonbakoReaderLoadingViewController, reopen: @escaping () -> Void) {
        guard JavaExtensionPolicy.hasAcceptedTerms() else {
            var agreed = false
            presentRecovery(HonbakoExtensionTermsView(agree: { [weak self] in
                JavaExtensionPolicy.acceptTerms()
                agreed = true
                self?.dismiss(animated: true)
            })) { [weak self, weak loading] in
                guard agreed, let self, let loading, loadingController === loading, openingAttempt == attempt else { return }
                reinstall(offer, sourceKey: sourceKey, attempt: attempt, loading: loading, reopen: reopen)
            }
            return
        }
        loading.showLoading()
        Task { [weak self, weak loading] in
            var problem: String?
            do {
                _ = try await JavaExtensionRepositories.install(offer)
                await SourceList.shared.extensionsChanged()
                if await SourceList.shared.source(sourceKey) != nil {
                    guard let self, let loading, loadingController === loading, openingAttempt == attempt else { return }
                    return reopen()
                }
            } catch {
                AppLog.problem("Restoring the source \(sourceKey) failed: \(error)")
                problem = error.honbakoDescription()
            }
            guard let self, let loading, loadingController === loading, openingAttempt == attempt else { return }
            loading.showFailure(HonbakoOpenFailure(kind: .sourceMissing, context: await HonbakoOpenFailure.context(sourceKey: sourceKey)))
            guard presentedViewController == nil else { return }
            let alert = UIAlertController(title: String(localized: "Couldn’t Change Extension"),
                message: problem ?? String(localized: "The extension couldn’t complete this request."), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "general.ok"), style: .default) { [weak loading] _ in loading?.becomeFirstResponder() })
            present(alert, animated: true)
        }
    }
    #endif

    private var stagingWindow: UIWindow?

    private func stage(_ controller: HonbakoDirectReaderController) {
        stagedReader = controller
        controller.view.accessibilityElementsHidden = true
        if let scene = view.window?.windowScene {
            let backstage = UIWindow(windowScene: scene)
            backstage.frame = view.window?.bounds ?? view.bounds
            backstage.isUserInteractionEnabled = false
            let host = UIViewController()
            backstage.rootViewController = host
            host.view.frame = backstage.bounds
            if host.view.superview == nil { backstage.addSubview(host.view) }
            host.addChild(controller)
            controller.view.frame = host.view.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.view.addSubview(controller.view)
            controller.didMove(toParent: host)
            stagingWindow = backstage
        } else {
            addChild(controller)
            controller.view.frame = view.bounds
            controller.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.insertSubview(controller.view, at: 0)
            controller.didMove(toParent: self)
        }
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
    }

    private func unstage(_ controller: HonbakoDirectReaderController) {
        controller.willMove(toParent: nil)
        controller.view.removeFromSuperview()
        controller.removeFromParent()
        if let stagingWindow {
            stagingWindow.rootViewController = nil
            stagingWindow.windowScene = nil
            self.stagingWindow = nil
        }
        controller.view.accessibilityElementsHidden = false
        if stagedReader === controller { stagedReader = nil }
    }

    private func removeStagedReader() {
        if let stagedReader {
            stagedReader.readerViewController?.abandonOpening()
            unstage(stagedReader)
        }
    }

    private func removeLoading(preservingSource: Bool = false) {
        openingDeadline?.cancel()
        openingDeadline = nil
        if let loadingController {
            loadingController.stopHovering()
            loadingController.willMove(toParent: nil)
            loadingController.view.removeFromSuperview()
            loadingController.removeFromParent()
        }
        loadingController = nil
        let source = loadingSource
        loadingSource = nil
        if !preservingSource {
            opening.bookID = nil
            opening.chapterKey = nil
            source?.finish()
        }
        if presentedViewController == nil { becomeFirstResponder() }
    }

    private func configureOpening(_ presentation: HonbakoDirectReaderController, book: HonbakoBook, chapterKey: String?,
                                  source: HonbakoBookTransitionSource?, loading: HonbakoReaderLoadingViewController,
                                  spreads: HonbakoBookSpreadCache) {
        presentation.modalPresentationStyle = .overFullScreen
        presentation.view.backgroundColor = HonbakoPaperSurface.backgroundColor
        presentation.view.accessibilityViewIsModal = true
        let reader = presentation.readerViewController
        let transition = HonbakoBookTransition(coverImage: source?.coverArtwork ?? loading.coverSnapshot(),
            closedPose: source?.closedPose,
            liftedFrame: loading.zoomSourceView.convert(loading.zoomSourceView.bounds, to: view),
            liftedViewport: view.bounds.size,
            sourceFrameProvider: { [weak self, weak loading] container in
                if let loading, self?.loadingController === loading { return loading.openingSourceFrame(in: container) }
                return source?.frame(in: container)
            }, gridSourceFrameProvider: { [weak self] container in
                guard let self else { return nil }
                if chapterKey != nil { return source?.frame(in: container) }
                guard !opening.isPreparingReturn || opening.returnLayoutComplete else { return nil }
                return insertion.frame(for: book.presentation.id, in: container)
            }, readerSurface: { [weak reader] in
            reader?.reader?.view
        }, paired: { [weak reader] in
            reader?.reader?.pairsPages ?? false
        }, readsRightToLeft: { [weak reader] in
            reader?.readsRightToLeft ?? false
        }) { [weak self, weak loading] in
            if let loading, self?.loadingController === loading { return loading.zoomSourceView }
            return source?.view
        }
        transition.spreadCache = spreads
        transition.readingFraction = { [weak reader] in
            reader.map { HonbakoBookOpeningChoreography.readingFraction(page: $0.currentPage, total: $0.totalPages) }
        }
        transition.pageCount = { [weak reader] in reader?.totalPages }
        transition.openingStart = loading.solidStart
        transition.openingGuess = loading.solidGuess
        transition.bookTitle = book.title
        transition.hasSoftCover = HonbakoBoundBook.binding(of: book) == .paperback
        transition.lastSpreadKey = HonbakoLastSpreadStore.key(for: book.manga)
        transition.isText = book.formats.contains(.epub)
        transition.earlierPages = { [weak reader] in
            reader?.book?.honbakoPagesBeforeSpread(limit: HonbakoLastSpreadStore.earlierPageLimit)
        }
        transition.place = { [weak reader] in reader?.honbakoPlace }
        transition.showsWholePages = { [weak reader] in reader?.honbakoShowsWholePages }
        let mangaID = book.manga.identifier
        transition.pageOffset = { [weak reader] in
            reader?.book.map { _ in ReaderPagedViewController.pageOffset(for: mangaID) }
        }
        transition.takeOpeningStage = { [weak loading] paired, rightToLeft, paper in
            loading?.handOverSolid(paired: paired, rightToLeft: rightToLeft, paper: paper)
        }
        transition.prepareReturn = { [weak self, weak reader] in
            guard let self else { return }
            opening.beginReturnPreparation()
            #if DEBUG
            var interval = HonbakoMotionSignpost.begin("BookReturnHistorySave")
            #endif
            await reader?.updateReadPosition()
            #if DEBUG
            HonbakoMotionSignpost.end("BookReturnHistorySave", interval)
            interval = HonbakoMotionSignpost.begin("BookReturnLibraryRefresh")
            #endif
            let refreshed = await store.refreshForReturn()
            #if DEBUG
            HonbakoMotionSignpost.end("BookReturnLibraryRefresh", interval)
            #endif
            guard refreshed, !Task.isCancelled else { return }
            #if DEBUG
            interval = HonbakoMotionSignpost.begin("BookReturnShelfLayout")
            defer { HonbakoMotionSignpost.end("BookReturnShelfLayout", interval) }
            #endif
            opening.prepareReturn(to: book.presentation.id)
            for _ in 0..<30 {
                if opening.returnLayoutComplete { break }
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                view.layoutIfNeeded()
            }
        }
        presentation.bookTransition = transition
        transition.closingBegan = { [weak reader] in reader?.honbakoBookClosingBegan() }
        transition.closingCancelled = { [weak reader] in reader?.honbakoBookClosingCancelled() }
        transition.opensThickBook = chapterKey != nil
        transition.chromeTransition = { [weak reader] transitioning in reader?.honbakoSetBookTransitioning(transitioning) }
        transition.revealSourceForHandoff = { [weak self] in
            guard let self else { return }
            opening.bookID = nil
            opening.chapterKey = nil
            hostController?.view.setNeedsLayout()
            hostController?.view.layoutIfNeeded()
        }
        transition.sourceVisibility = { [weak self, weak loading] hidden in
            guard let self else { return }
            if let loading, loadingController === loading { loading.setBookHidden(hidden) }
            else {
                opening.bookID = hidden ? book.presentation.id : nil
                if !hidden { opening.finishReturnPreparation() }
                opening.chapterKey = hidden ? chapterKey : nil
            }
        }
        transition.openingCancellationBegan = { [weak self, weak loading] in
            self?.openingTask?.cancel()
            loading?.view.isHidden = true
        }
        transition.openingCancelled = { [weak self, weak loading] in
            guard let self, self.loadingController === loading else { return }
            self.openingTask = nil
            self.removeLoading()
            source?.finish()
        }
        presentation.transitioningDelegate = transition
        transition.install(on: presentation)
        presentation.onBookDismissed = { [weak self, weak presentation] in
            if let reader = presentation?.readerViewController {
                self?.pendingHistorySave = reader.honbakoPendingHistorySave
            }
            self?.pickerController?.reloadAfterReading(waitingFor: self?.pendingHistorySave)
            source?.finish()
            self?.becomeFirstResponder()
            if let self {
                HonbakoRatingPrompt.shared.bookClosed(over: self) { [weak self] in self?.loadingController == nil }
            }
        }
    }
}

@MainActor
private final class HonbakoVolumeLoadingFlag {
    var isDone = false
}

private final class HonbakoRecoveryHost<Content: View>: UIHostingController<Content> {
    var didDismiss: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed, let didDismiss else { return }
        self.didDismiss = nil
        didDismiss()
    }
}

private struct HonbakoRecoveryCloseButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { SheetCloseButton { dismiss() } }
}
