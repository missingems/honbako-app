import SwiftUI
import UIKit

final class HonbakoReaderLoadingViewController: UIViewController, UIGestureRecognizerDelegate {
    let book: HonbakoBook
    private var hasSoftCover: Bool { HonbakoBoundBook.binding(of: book) == .paperback }
    var closeBook: (() -> Void)?
    var retry: (() -> Void)?
    var recover: ((HonbakoOpenFailure) -> Void)?
    var openingChapterKey: String?
    private let snapshot: UIImage?
    private let canvasAspect: CGFloat
    private let dimming = UIView()
    private let cover = UIView()
    private let loadingPill = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
    private let loadingLabel = UILabel()
    private let activity = UIActivityIndicatorView(style: .medium)
    private let errorTitle = UILabel()
    private let message = UILabel()
    private let primaryButton = UIButton(configuration: .filled())
    private let closeButton = UIButton(configuration: .plain())
    private let reportButton = UIButton(configuration: .plain())
    private var failure: HonbakoOpenFailure?
    private var hasError: Bool { failure != nil }
    private let status = UIStackView()
    private let statusScroll = UIScrollView()
    private var isLifting = false
    private var hasLifted = false
    private var liftViewportSize: CGSize = .zero
    private var isPreparingOpening = false
    private var isReturningToLibrary = false
    private var loadingBegan: CFTimeInterval?
    private var loadingTile: CGRect?
    static let doubleTapInterval: CFTimeInterval = 0.5
    var zoomSourceView: UIView { cover }
    private var artwork: UIView?
    private(set) var solid: HonbakoBookRiffleStageView?
    private(set) var solidStart: CFTimeInterval?
    private var solidSource = CGRect.zero
    private(set) var solidGuess: HonbakoBookOpeningChoreography.Guess?
    private var solidPaper = UIColor.white
    private var solidFraction: Double?
    private var solidFacts: HonbakoLastSpreadStore.Facts?
    private var solidClock: CADisplayLink?
    private var solidAwaitsFirstFrame = false
    private var solidPrint: Task<Void, Never>?
    private(set) var keptPages: Task<HonbakoLastSpreadStore.EarlierPages?, Never>?
    private var solidRehearsal: HonbakoBookRiffleStageView.Rehearsal?
    private var solidForeseen = false
    private var solidAwaitsPrint = false
    private static let rehearsed: TimeInterval = 0.35
    private var retreat: (from: CGRect, to: CGRect?, remaining: CGFloat, alpha: CGFloat, began: CFTimeInterval?,
                          completion: () -> Void)?
    private var retreatDrawn: CGFloat = 1
    private var solidLeaf: CGRect?
    private var solidPrintStale = false
    private static let retreatDuration = 0.38
    private var solidLayoutSize = CGSize.zero
    private var solidResize: Task<Void, Never>?
    static let resizeSettle: CFTimeInterval = 0.15
    private var solidResizeTarget: CGSize?
    private var solidResizedAt: CFTimeInterval = -.infinity
    var sourceFrame: (() -> CGRect?)?
    var waitsForRoom = false
    struct ReaderPrint {
        var print: UIImage?
        var earlierPages: [UIImage]?
        var paired: Bool
        var rightToLeft: Bool
    }
    var printReader: (@MainActor () async -> ReaderPrint?)?
    private var reprint: (task: Task<Void, Never>, id: UUID)?
    private var solidRelanded = false
    private var reprintDirty = false
    static let reprintLimit: TimeInterval = 1.5
    private var solidEarlierCount: Int?
    private static let pillDelay = 0.8

    func openingSourceFrame(in container: UIView) -> CGRect {
        solidStart == nil ? cover.convert(cover.bounds, to: container) : view.convert(solidSource, to: container)
    }

    func setBookHidden(_ hidden: Bool) {
        cover.isHidden = hidden
        solid?.isHidden = hidden
        if hidden { solidClock?.isPaused = true }
    }

    init(book: HonbakoBook, snapshot: UIImage? = nil, canvasAspect: CGFloat = 0.68) {
        self.book = book
        self.snapshot = snapshot
        self.canvasAspect = canvasAspect
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }
    override var canBecomeFirstResponder: Bool { true }
    override var keyCommands: [UIKeyCommand]? {
        [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(cancelFromKeyboard))]
    }
    @objc private func cancelFromKeyboard() { _ = accessibilityPerformEscape() }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "Honbako.Book.Loading"
        view.accessibilityViewIsModal = true
        let cancelAction = UIAccessibilityCustomAction(name: String(localized: "Cancel opening")) { [weak self] _ in
            self?.accessibilityPerformEscape() ?? false
        }
        view.accessibilityCustomActions = [cancelAction]
        let outsideTap = UITapGestureRecognizer(target: self, action: #selector(cancelOpeningFromTap(_:)))
        outsideTap.delegate = self
        outsideTap.cancelsTouchesInView = false
        view.addGestureRecognizer(outsideTap)
        dimming.backgroundColor = .black
        dimming.alpha = 0
        dimming.accessibilityIdentifier = "Honbako.Book.Dimming"
        dimming.isUserInteractionEnabled = true
        view.addSubview(dimming)
        cover.accessibilityIdentifier = "Honbako.Book.HoverCover"
        cover.isAccessibilityElement = false
        cover.accessibilityLabel = book.title
        cover.accessibilityValue = String(localized: "Loading")
        view.addSubview(cover)
        let artwork: UIView
        if let snapshot {
            let image = UIImageView(image: snapshot)
            image.contentMode = .scaleAspectFill
            artwork = image
        } else {
            let host = UIHostingController(rootView: BookCoverFace(book: book.presentation, showsBinding: false))
            addChild(host)
            artwork = host.view
            host.didMove(toParent: self)
        }
        artwork.backgroundColor = .clear
        artwork.frame = cover.bounds
        artwork.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        artwork.layer.cornerRadius = 0
        artwork.clipsToBounds = true
        cover.addSubview(artwork)
        self.artwork = artwork
        errorTitle.font = .preferredFont(forTextStyle: .headline)
        errorTitle.adjustsFontForContentSizeCategory = true
        errorTitle.numberOfLines = 0
        errorTitle.textColor = .white
        errorTitle.textAlignment = .center
        errorTitle.accessibilityTraits = .header
        errorTitle.accessibilityIdentifier = "HonbakoReader.Error"
        errorTitle.accessibilityCustomActions = [cancelAction]
        message.font = .preferredFont(forTextStyle: .subheadline)
        message.adjustsFontForContentSizeCategory = true
        message.numberOfLines = 0
        message.textColor = UIColor.white.withAlphaComponent(0.72)
        message.textAlignment = .center
        message.accessibilityIdentifier = "HonbakoReader.ErrorMessage"
        message.accessibilityCustomActions = [cancelAction]
        let headline: UIConfigurationTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .headline)
            return attributes
        }
        var primary = UIButton.Configuration.filled()
        primary.cornerStyle = .capsule
        primary.buttonSize = .large
        primary.baseBackgroundColor = .white
        primary.baseForegroundColor = .black
        primary.titleTextAttributesTransformer = headline
        primary.titleAlignment = .center
        primaryButton.configuration = primary
        primaryButton.titleLabel?.adjustsFontForContentSizeCategory = true
        primaryButton.accessibilityIdentifier = "Honbako.Book.LoadingPrimary"
        primaryButton.addAction(UIAction { [weak self] _ in self?.performPrimary() }, for: .touchUpInside)
        var close = UIButton.Configuration.plain()
        close.title = String(localized: "Close")
        close.buttonSize = .large
        close.baseForegroundColor = .white
        closeButton.configuration = close
        closeButton.titleLabel?.adjustsFontForContentSizeCategory = true
        closeButton.accessibilityIdentifier = "Honbako.Book.LoadingClose"
        closeButton.addAction(UIAction { [weak self] _ in self?.closeBook?() }, for: .touchUpInside)
        var report = UIButton.Configuration.plain()
        report.title = String(localized: "Report a Problem")
        report.baseForegroundColor = UIColor.white.withAlphaComponent(0.72)
        report.titleTextAttributesTransformer = .init { attributes in
            var attributes = attributes
            attributes.font = .preferredFont(forTextStyle: .subheadline)
            return attributes
        }
        reportButton.configuration = report
        reportButton.titleLabel?.adjustsFontForContentSizeCategory = true
        reportButton.accessibilityIdentifier = "Honbako.Book.LoadingReport"
        reportButton.addAction(UIAction { [weak self] _ in self?.failure?.report?.write() }, for: .touchUpInside)
        activity.color = .label
        activity.hidesWhenStopped = true
        activity.isAccessibilityElement = false
        activity.accessibilityIdentifier = "Honbako.Book.LoadingIndicator"
        activity.accessibilityLabel = String(localized: "Loading \(book.title)")
        activity.accessibilityCustomActions = [cancelAction]
        loadingLabel.text = String(localized: "Loading")
        loadingLabel.font = .preferredFont(forTextStyle: .subheadline)
        loadingLabel.adjustsFontForContentSizeCategory = true
        loadingLabel.textColor = .label
        loadingLabel.accessibilityIdentifier = "Honbako.Book.LoadingLabel"
        loadingLabel.isAccessibilityElement = false
        let loadingContent = UIStackView(arrangedSubviews: [activity, loadingLabel])
        loadingContent.axis = .horizontal
        loadingContent.alignment = .center
        loadingContent.spacing = 8
        loadingContent.translatesAutoresizingMaskIntoConstraints = false
        loadingPill.contentView.addSubview(loadingContent)
        NSLayoutConstraint.activate([
            loadingContent.leadingAnchor.constraint(equalTo: loadingPill.contentView.leadingAnchor, constant: 16),
            loadingContent.trailingAnchor.constraint(equalTo: loadingPill.contentView.trailingAnchor, constant: -16),
            loadingContent.topAnchor.constraint(equalTo: loadingPill.contentView.topAnchor, constant: 10),
            loadingContent.bottomAnchor.constraint(equalTo: loadingPill.contentView.bottomAnchor, constant: -10)
        ])
        loadingPill.clipsToBounds = true
        loadingPill.isUserInteractionEnabled = false
        loadingPill.isAccessibilityElement = true
        loadingPill.accessibilityIdentifier = "Honbako.Book.LoadingPill"
        loadingPill.accessibilityLabel = String(localized: "Loading \(book.title)")
        loadingPill.accessibilityCustomActions = [cancelAction]
        loadingPill.translatesAutoresizingMaskIntoConstraints = false
        loadingPill.layer.cornerCurve = .continuous
        loadingPill.layer.cornerRadius = 22
        cover.addSubview(loadingPill)
        NSLayoutConstraint.activate([
            loadingPill.centerXAnchor.constraint(equalTo: cover.centerXAnchor),
            loadingPill.topAnchor.constraint(equalTo: cover.bottomAnchor, constant: 16),
            loadingPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            loadingPill.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
        status.axis = .vertical
        status.alignment = .fill
        status.spacing = 6
        [errorTitle, message, primaryButton, closeButton, reportButton].forEach(status.addArrangedSubview)
        status.setCustomSpacing(20, after: message)
        status.setCustomSpacing(4, after: primaryButton)
        status.translatesAutoresizingMaskIntoConstraints = false
        statusScroll.alwaysBounceVertical = false
        statusScroll.showsHorizontalScrollIndicator = false
        statusScroll.contentInsetAdjustmentBehavior = .never
        statusScroll.accessibilityIdentifier = "Honbako.Book.LoadingFailure"
        statusScroll.addSubview(status)
        view.addSubview(statusScroll)
        NSLayoutConstraint.activate([
            status.topAnchor.constraint(equalTo: statusScroll.contentLayoutGuide.topAnchor),
            status.bottomAnchor.constraint(equalTo: statusScroll.contentLayoutGuide.bottomAnchor),
            status.leadingAnchor.constraint(equalTo: statusScroll.contentLayoutGuide.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: statusScroll.contentLayoutGuide.trailingAnchor),
            status.widthAnchor.constraint(equalTo: statusScroll.frameLayoutGuide.widthAnchor)
        ])
        showLoading()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        dimming.frame = view.bounds
        if let solid, solid.frame != view.bounds {
            solid.frame = view.bounds
            solid.stopPlaying()
            solidRehearsal = nil
            solidClock?.isPaused = false
            if retreat == nil, !solidAwaitsFirstFrame, let solidStart {
                let elapsed = max(0, CACurrentMediaTime() - solidStart)
                _ = solid.draw(clock: CGFloat(elapsed / solid.choreography.duration), source: solidSource)
            }
        }
        if solid != nil, retreat == nil, solidLayoutSize != view.bounds.size {
            let since = CACurrentMediaTime() - solidResizedAt
            if solidResize == nil, since >= Self.resizeSettle { resizeSolid() }
            if solid != nil, solidLayoutSize != view.bounds.size { scheduleResize() }
        }
        if solid == nil, retreat == nil, hasLifted, !isLifting, liftViewportSize != view.bounds.size {
            if hasError, !isReturningToLibrary {
                liftViewportSize = view.bounds.size
                placeCoverAboveFailure()
            } else if !isPreparingOpening {
                stopHovering()
                cover.layer.transform = CATransform3DIdentity
                cover.frame = openingCoverFrame()
                liftViewportSize = view.bounds.size
                startHovering()
            }
        }
        layoutLoadingIndicator()
        if hasError { statusScroll.frame = failureLayout().block }
    }

    func beginLoading(from source: UIView?) {
        loadViewIfNeeded()
        view.layoutIfNeeded()
        guard !isReturningToLibrary else { return }
        isPreparingOpening = false
        liftViewportSize = view.bounds.size
        let target = openingCoverFrame()
        cover.layer.removeAnimation(forKey: "Honbako.Hover")
        cover.layer.transform = CATransform3DIdentity
        let sourceFrame = source.flatMap { $0.window == nil ? nil : $0.convert($0.bounds, to: view) }
        cover.frame = sourceFrame ?? target
        loadingBegan = CACurrentMediaTime()
        loadingTile = sourceFrame
        layoutLoadingIndicator()
        hasLifted = true
        becomeFirstResponder()
        if startSolid(from: cover.frame) {
            UIView.animate(withDuration: 0.3, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
                self.dimming.alpha = 0.68
            }
            return
        }
        isLifting = true
        HonbakoMotion.lift.animate(options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.cover.frame = target
            self.cover.layoutIfNeeded()
            self.dimming.alpha = 0.68
        } completion: { [weak self] _ in
            guard let self, !self.isReturningToLibrary else { return }
            self.isLifting = false
            self.startHovering()
        }
    }

    private func guess() -> HonbakoBookOpeningChoreography.Guess {
        let id = book.manga.identifier
        let series = ReadingMode.series(id, viewer: book.manga.viewer, savedViewer: ReadingMode.savedViewer(for: id))
        var pages = book.lastReadPage.flatMap { page -> Int? in
            guard let progress = book.progress, progress > 0, page > 0 else { return nil }
            return Int((Double(page) / progress).rounded())
        }
        #if DEBUG
        pages = HonbakoBookOpeningDebug.pageCount ?? pages
        #endif
        var layout = Self.openingLayout(mode: series.mode, viewport: view.bounds.size, text: book.formats.contains(.epub))
        if let text = HonbakoLastSpreadStore.textLayout(isText: book.formats.contains(.epub)), text != "paged" { layout.paired = false }
        #if DEBUG
        if HonbakoBookOpeningDebug.misguess == "direction" { layout.rightToLeft.toggle() }
        if HonbakoBookOpeningDebug.misguess == "paired" { layout.paired.toggle() }
        #endif
        return .init(paired: layout.paired, rightToLeft: layout.rightToLeft, pageCount: pages)
    }

    static func openingLayout(mode: ReadingMode, viewport: CGSize, text: Bool) -> (paired: Bool, rightToLeft: Bool) {
        let presentation = HonbakoReaderPresentation.resolve(viewport: viewport, readingMode: mode, reduceMotion: false)
        return (presentation.usesDoublePages, mode == .rtl && !text)
    }

    @discardableResult
    private func relaySolid(paired: Bool, rightToLeft: Bool, paper: UIColor) -> Bool {
        guard let old = solid, let solidStart, retreat == nil, !solidAwaitsFirstFrame, let cover = snapshot,
              old.choreography.leavesWait, old.choreography.hold >= HonbakoBookOpeningChoreography.untilLoaded
        else { return false }
        guard !old.matches(paired: paired, rightToLeft: rightToLeft, paper: paper) else { return true }
        let guessed = solidGuess
        let choreography = HonbakoBookOpeningChoreography(readingFraction: solidFraction, rightToLeft: rightToLeft, paired: paired,
            pageCount: guessed?.pageCount, hold: HonbakoBookOpeningChoreography.untilLoaded, leavesWait: true,
            guess: guessed)
        let stage = HonbakoBookRiffleStageView(frame: view.bounds, cover: cover, spread: nil, title: book.title,
            paired: paired, rightToLeft: rightToLeft, choreography: choreography, paper: paper, soft: hasSoftCover)
        stage.isAccessibilityElement = false
        stage.accessibilityIdentifier = old.accessibilityIdentifier
        stage.isHidden = old.isHidden
        solidPrint?.cancel()
        solidPrint = nil
        old.stopPlaying()
        view.insertSubview(stage, aboveSubview: old)
        old.removeFromSuperview()
        solid = stage
        solidGuess = .init(paired: paired, rightToLeft: rightToLeft, pageCount: guessed?.pageCount)
        solidPaper = paper
        solidLayoutSize = view.bounds.size
        let elapsed = CACurrentMediaTime() - solidStart
        _ = stage.draw(clock: CGFloat(elapsed / choreography.duration), source: solidSource)
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.mark("laid out again as the reader's")
        #endif
        return true
    }

    @discardableResult
    private func resizeSolid() -> Bool {
        solidResize?.cancel()
        solidResize = nil
        solidResizedAt = CACurrentMediaTime()
        if solid?.holdsReaderPrint == true {
            let guess = guess()
            guard relandSolid(paired: guess.paired, rightToLeft: guess.rightToLeft) else { return false }
            printForScreen()
            return true
        }
        guard let old = solid, let solidStart, retreat == nil, !solidAwaitsFirstFrame,
              let cover = snapshot, view.bounds.width > 1, view.bounds.height > 1,
              old.choreography.hold >= HonbakoBookOpeningChoreography.untilLoaded else { return false }
        var guess = guess()
        guess.pageCount = solidGuess?.pageCount ?? guess.pageCount
        let choreography = HonbakoBookOpeningChoreography(readingFraction: solidFraction, rightToLeft: guess.rightToLeft, paired: guess.paired,
            pageCount: guess.pageCount, hold: HonbakoBookOpeningChoreography.untilLoaded,
            leavesWait: old.choreography.leavesWait,
            leaves: old.choreography.leavesWait ? nil : old.choreography.leafCount,
            guess: old.choreography.leavesWait ? guess : nil)
            .stayingShut(as: old.choreography)
        let stage = HonbakoBookRiffleStageView(frame: view.bounds, cover: cover, spread: nil, title: book.title,
            paired: guess.paired, rightToLeft: guess.rightToLeft, choreography: choreography, paper: solidPaper, soft: hasSoftCover)
        stage.isAccessibilityElement = false
        stage.accessibilityIdentifier = old.accessibilityIdentifier
        stage.isHidden = old.isHidden
        solidPrint?.cancel()
        solidPrint = nil
        solidPrintStale = !choreography.leavesWait
        solidRehearsal = nil
        solidForeseen = false
        if let source = sourceFrame?(), source.width > 1, source.height > 1, !source.isInfinite { solidSource = source }
        old.stopPlaying()
        view.insertSubview(stage, aboveSubview: old)
        old.removeFromSuperview()
        solid = stage
        solidGuess = guess
        solidLayoutSize = view.bounds.size
        solidClock?.isPaused = false
        let elapsed = CACurrentMediaTime() - solidStart
        _ = stage.draw(clock: CGFloat(elapsed / choreography.duration), source: solidSource)
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.mark(String(format: "laid out again for a %.0f x %.0f screen",
                                                      view.bounds.width, view.bounds.height))
        #endif
        return true
    }

    private func scheduleResize() {
        guard solidResize == nil || solidResizeTarget != view.bounds.size else { return }
        solidResizeTarget = view.bounds.size
        solidResize?.cancel()
        solidResize = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.resizeSettle))
            guard let self, !Task.isCancelled else { return }
            solidResize = nil
            if solid != nil, solidLayoutSize != view.bounds.size { resizeSolid() }
        }
    }

    private func flushResize() {
        guard solidResize != nil else { return }
        solidResize?.cancel()
        solidResize = nil
        if solid != nil, solidLayoutSize != view.bounds.size { resizeSolid() }
    }

    func handOverSolid(paired: Bool, rightToLeft: Bool, paper: UIColor) -> HonbakoBookRiffleStageView? {
        guard let held = solid, retreat == nil, !held.isHidden, solidStart != nil else {
            #if DEBUG
            HonbakoBookOpeningFrameLog.shared.mark(solid == nil ? "not handed over: no book" : retreat != nil
                ? "not handed over: going back" : solid?.isHidden == true ? "not handed over: hidden" : "not handed over: no clock")
            #endif
            return nil
        }
        reprint?.task.cancel()
        reprint = nil
        if held.holdsReaderPrint, solidLayoutSize != view.bounds.size
            || (solidRelanded && !held.matches(paired: paired, rightToLeft: rightToLeft, paper: paper)) {
            relandSolid(paired: paired, rightToLeft: rightToLeft, paper: paper)
        } else if solidLayoutSize != view.bounds.size {
            resizeSolid()
        }
        if let held = solid, !held.matches(paired: paired, rightToLeft: rightToLeft, paper: paper) {
            relaySolid(paired: paired, rightToLeft: rightToLeft, paper: paper)
        }
        guard let solid, solid.matches(paired: paired, rightToLeft: rightToLeft, paper: paper),
              solidLayoutSize == view.bounds.size else {
            #if DEBUG
            HonbakoBookOpeningFrameLog.shared.mark("not handed over: another book, already opening")
            #endif
            return nil
        }
        solidClock?.invalidate()
        solidClock = nil
        solidPrint?.cancel()
        solidPrint = nil
        self.solid = nil
        return solid
    }

    private func startSolid(from frame: CGRect) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled, let print = snapshot, view.bounds.width > 1,
              frame.width > 1, frame.height > 1 else { return false }
        endSolid()
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.begin()
        #endif
        var guess = guess()
        let paper = book.formats.contains(.epub)
            ? ReadingPaper.shownGround.resolvedColor(with: traitCollection) : .white
        let key = HonbakoLastSpreadStore.key(for: book.manga)
        let place = HonbakoLastSpreadStore.expectedPlace(chapterKey: openingChapterKey, bookmark: book.bookmark)
        var facts = HonbakoLastSpreadStore.shared.facts(for: key).flatMap {
            $0.fits(paired: guess.paired, rightToLeft: guess.rightToLeft, viewport: view.bounds.size, paper: paper,
                    pageOffset: book.formats.contains(.epub) ? nil : ReaderPagedViewController.pageOffset(for: book.manga.identifier),
                    textLayout: HonbakoLastSpreadStore.textLayout(isText: book.formats.contains(.epub)))
                && $0.shows(chapterKey: place?.chapterKey, page: place?.page) ? $0 : nil
        }
        var fraction = facts?.readingFraction
        if fraction == nil, let page = place?.page, let pages = guess.pageCount {
            fraction = HonbakoBookOpeningChoreography.readingFraction(page: page, total: pages)
        }
        #if DEBUG
        if HonbakoBookOpeningDebug.fresh { facts = nil; fraction = nil }
        guess.pageCount = HonbakoBookOpeningDebug.pageCount ?? facts?.pageCount ?? guess.pageCount
        #else
        guess.pageCount = facts?.pageCount ?? guess.pageCount
        #endif
        let rightToLeft = guess.rightToLeft, pages = guess.pageCount
        let choreography = HonbakoBookOpeningChoreography(readingFraction: fraction, rightToLeft: rightToLeft, paired: guess.paired,
            pageCount: pages, hold: HonbakoBookOpeningChoreography.untilLoaded, leavesWait: true)
        var opening = facts == nil ? nil : place.map {
            ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: book.manga.key, chapterKey: $0.chapterKey)
        }
        #if DEBUG
        if HonbakoBookOpeningDebug.remote { opening = nil }
        #endif
        let sourcesReady = HonbakoCatalogBootstrap.shared.state == .ready
        let stage = HonbakoBookRiffleStageView(frame: view.bounds, cover: print, spread: nil, title: book.title,
            paired: guess.paired, rightToLeft: rightToLeft, choreography: choreography, paper: paper, soft: hasSoftCover)
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.mark(facts == nil ? "no kept print: plain leaves" : "kept print asked for")
        #endif
        if let facts {
            let recipe = stage.printRecipe
            let earlier = Task { () -> HonbakoLastSpreadStore.EarlierPages? in
                .init(facts: facts, pages: await HonbakoLastSpreadStore.shared.earlierPages(for: key, count: facts.earlierPages ?? 0))
            }
            keptPages = earlier
            solidPrint = Task { [weak self, weak stage, opening] in
                async let picture = HonbakoLastSpreadStore.shared.print(for: key)
                var turnsToPrint = false
                if let opening {
                    turnsToPrint = await Self.opensFromDevice(opening, sourcesReady: sourcesReady) { OfflineShelf.device.has($0) }
                }
                if !turnsToPrint, let self, let stage, self.solid === stage { solidAwaitsPrint = false }
                let kept = await picture
                let pages = await earlier.value?.pages ?? []
                guard !Task.isCancelled, let kept else { return }
                #if DEBUG
                HonbakoBookOpeningFrameLog.shared.mark("kept prints read: \(pages.count)")
                #endif
                let prints = await Task.detached(priority: .userInitiated) { () -> HonbakoBookRiffleStageView.Prints? in
                    guard HonbakoLastSpreadStore.shared.facts(for: key)?.sharesPages(with: facts) == true else { return nil }
                    return HonbakoBookRiffleStageView.prints(spread: kept, pages: pages, recipe: recipe)
                }.value
                guard !Task.isCancelled, let self, let stage, self.solid === stage, !stage.holdsReaderPrint else { return }
                guard let prints else {
                    solidAwaitsPrint = false
                    return
                }
                guard turnsToPrint, retreat == nil else { return stage.supply(prints, animated: false) }
                turnToKeptPrint(prints)
            }
        }
        stage.isAccessibilityElement = false
        stage.accessibilityIdentifier = "Honbako.Book.HoverSolid"
        view.insertSubview(stage, aboveSubview: dimming)
        solid = stage
        solidGuess = guess
        solidPaper = paper
        solidFraction = fraction
        solidFacts = facts
        solidSource = frame
        solidLayoutSize = view.bounds.size
        artwork?.alpha = 0
        cover.alpha = 1
        loadingPill.alpha = 0
        solidStart = CACurrentMediaTime()
        solidAwaitsPrint = opening != nil
        solidAwaitsFirstFrame = true
        _ = stage.draw(clock: 0, source: frame)
        rehearseSolid()
        let link = CADisplayLink.following(view, target: self, selector: #selector(stepSolid(_:)))
        link.add(to: .main, forMode: .common)
        solidClock = link
        return true
    }

    static func opensFromDevice(_ chapter: ChapterIdentifier, sourcesReady: Bool,
                                isDownloaded: (ChapterIdentifier) async -> Bool) async -> Bool {
        if chapter.sourceKey == FilesSource.key { return true }
        guard sourcesReady else { return false }
        return await isDownloaded(chapter)
    }

    private func turnToKeptPrint(_ prints: HonbakoBookRiffleStageView.Prints) {
        solidAwaitsPrint = false
        guard let solid, solid.choreography.leavesWait,
              solid.choreography.hold >= HonbakoBookOpeningChoreography.untilLoaded else { return }
        let shut = solid.choreography.turning(atMost: HonbakoBookRiffleStageView.printableLeaves(
            pages: prints.pages?.count ?? 0, paired: solid.paired))
        guard !solidAwaitsFirstFrame, let solidStart else {
            solid.follow(shut.turningToPrint(at: 0))
            solid.supply(prints, animated: false)
            rehearseSolid()
            return
        }
        let elapsed = CACurrentMediaTime() - solidStart
        let next = shut.turningToPrint(at: elapsed + HonbakoBookTransition.arrivalLead)
        let takesOver = solid.isPlaying && solid.playsUntil > elapsed + Self.drawingAhead
            && solid.choreography.shutAlike(with: next, until: elapsed + Self.drawingAhead)
        solid.follow(next)
        solid.supply(prints, animated: false)
        solidForeseen = true
        solid.goOn(next, from: takesOver ? elapsed : elapsed + 0.03, zero: solidStart, after: false,
                   takesOver: takesOver, source: solidSource)
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.mark(String(format: "turns to its kept print, cover %.0f ms late",
                                                      solid.choreography.printWait * 1000))
        #endif
    }

    private func rehearseSolid() {
        guard let solid, retreat == nil, solidAwaitsFirstFrame else { return }
        var length = Self.rehearsed
        #if DEBUG
        length = HonbakoBookOpeningDebug.rehearsed ?? length
        #endif
        solidRehearsal = solid.rehearse(from: 0, to: length, source: solidSource)
    }

    @objc private func stepSolid(_ link: CADisplayLink) {
        guard let solid else { return endSolid() }
        if let moving = retreat {
            let began = moving.began ?? link.targetTimestamp
            retreat?.began = began
            let passed = min(1, max(0, (link.targetTimestamp - began) / Self.retreatDuration))
            let eased = HonbakoBookOpeningChoreography.smooth(passed)
            let target = moving.to ?? moving.from
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * eased }
            let frame = CGRect(x: mix(moving.from.minX, target.minX), y: mix(moving.from.minY, target.minY),
                               width: mix(moving.from.width, target.width), height: mix(moving.from.height, target.height))
            let paper = solidGuess?.paired != true ? frame
                : CGRect(x: solidGuess?.rightToLeft == true ? frame.minX : frame.minX - frame.width, y: frame.minY,
                         width: frame.width * 2, height: frame.height)
            retreatDrawn = moving.remaining * (1 - eased)
            _ = solid.draw(progress: retreatDrawn, source: solidSource, paperFrame: paper, deltaTime: link.duration)
            solid.alpha = moving.to == nil ? moving.alpha * (1 - eased) : mix(moving.alpha, 1)
            cover.frame = frame
            guard passed >= 1 else { return }
            retreat = nil
            endSolid()
            artwork?.alpha = 1
            moving.completion()
            return
        }
        guard var solidStart else { return }
        if solidAwaitsFirstFrame {
            solidAwaitsFirstFrame = false
            solidStart = link.targetTimestamp
            self.solidStart = solidStart
            if let solidRehearsal { solid.play(solidRehearsal, zero: solidStart) }
            solidRehearsal = nil
        }
        let elapsed = max(0, link.targetTimestamp - solidStart)
        let foreseenFrom = solid.isPlaying ? solid.playsUntil : elapsed + 0.05
        if !solidForeseen, elapsed > (solidAwaitsPrint ? 0.25 : 0.1), foreseenFrom < solid.choreography.foreseen - 0.1,
           solid.choreography.hold >= HonbakoBookOpeningChoreography.untilLoaded {
            solidForeseen = true
            let follows = solid.isPlaying
            #if DEBUG
            let rest = HonbakoBookOpeningFrameLog.shared.measure("foreseen") {
                solid.rehearse(from: foreseenFrom, to: solid.choreography.foreseen, source: solidSource)
            }
            #else
            let rest = solid.rehearse(from: foreseenFrom, to: solid.choreography.foreseen, source: solidSource)
            #endif
            if let rest { solid.play(rest, zero: solidStart, after: follows) }
        }
        if solid.isPlaying, elapsed >= solid.playsUntil { solid.stopPlaying() }
        if waitsForRoom, !solid.isPlaying, elapsed > solid.choreography.duration, solid.completedFrames > 0 {
            link.isPaused = true
            return
        }
        _ = solid.draw(clock: CGFloat(elapsed / solid.choreography.duration), source: solidSource)
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.drew(solid, pose: solid.debugPose)
        #endif
        if var leaf = solid.completedLeafFrame {
            let pitch = solid.completedPitch
            let thickness = solid.choreography.thickness
            let body = (thickness + HonbakoBookRiffleStageView.cover(thickness: thickness, soft: solid.soft).board * 2) * leaf.height
            let half = leaf.height / 2 * cos(pitch)
            leaf = CGRect(x: leaf.minX, y: leaf.midY - half, width: leaf.width, height: half * 2 + body * sin(pitch))
            #if DEBUG
            logShutPlacement(leaf: solid.completedLeafFrame, visible: leaf, elapsed: elapsed)
            #endif
            solidLeaf = leaf
            let lowest = view.bounds.maxY - view.safeAreaInsets.bottom - 72
            if leaf.maxY > lowest { leaf.size.height = max(1, lowest - leaf.minY) }
            cover.frame = leaf
        }
        if elapsed > Self.pillDelay, !isPreparingOpening, !hasError, loadingPill.alpha == 0, !loadingPill.isHidden {
            UIView.animate(withDuration: HonbakoMotion.fade.currentDuration) { self.loadingPill.alpha = 1 }
        }
    }

    private func retreatSolid(to target: CGRect?, completion: @escaping () -> Void) -> Bool {
        guard let solid, !solid.isHidden, let leaf = solid.completedLeafFrame else { return false }
        let moving = retreat != nil
        solidResize?.cancel()
        solidResize = nil
        retreat = (moving ? cover.frame : leaf, target, moving ? retreatDrawn : 1, solid.alpha, nil, completion)
        retreatDrawn = retreat?.remaining ?? 1
        solidStart = nil
        if solidClock == nil {
            let link = CADisplayLink.following(view, target: self, selector: #selector(stepSolid(_:)))
            link.add(to: .main, forMode: .common)
            solidClock = link
        }
        solidClock?.isPaused = false
        return true
    }

    @discardableResult
    private func relandSolid(paired: Bool, rightToLeft: Bool, paper: UIColor? = nil, earlierPages: Int? = nil) -> Bool {
        guard let old = solid, let solidStart, retreat == nil, !isReturningToLibrary, !solidAwaitsFirstFrame,
              old.holdsReaderPrint, let cover = snapshot, view.bounds.width > 1, view.bounds.height > 1 else { return false }
        solidResize?.cancel()
        solidResize = nil
        if let paper { solidPaper = paper }
        if let earlierPages { solidEarlierCount = earlierPages }
        let elapsed = max(0, CACurrentMediaTime() - solidStart)
        let choreography = Self.relanding(old.choreography, earlierPages: solidEarlierCount, paired: paired, at: elapsed)
        let stage = HonbakoBookRiffleStageView(frame: view.bounds, cover: cover, spread: nil, title: book.title,
            paired: paired, rightToLeft: rightToLeft, choreography: choreography, paper: solidPaper, soft: hasSoftCover)
        stage.isAccessibilityElement = false
        stage.accessibilityIdentifier = old.accessibilityIdentifier
        stage.isHidden = old.isHidden
        stage.holdsReaderPrint = true
        solidRelanded = true
        if let source = sourceFrame?(), source.width > 1, source.height > 1, !source.isInfinite { solidSource = source }
        old.stopPlaying()
        view.insertSubview(stage, aboveSubview: old)
        old.removeFromSuperview()
        solid = stage
        solidGuess = .init(paired: paired, rightToLeft: rightToLeft, pageCount: solidGuess?.pageCount)
        solidLayoutSize = view.bounds.size
        solidRehearsal = nil
        solidForeseen = true
        solidClock?.isPaused = false
        _ = stage.draw(clock: CGFloat(elapsed / stage.choreography.duration), source: solidSource)
        let from = elapsed + Self.drawingAhead
        if from < choreography.duration,
           let rest = stage.rehearse(from: from, to: choreography.duration + 1.0 / 60, source: solidSource) {
            stage.play(rest, zero: solidStart, after: false)
        }
        #if DEBUG
        HonbakoBookOpeningFrameLog.shared.mark(String(format: "landing laid out again for a %.0f x %.0f screen",
                                                      view.bounds.width, view.bounds.height))
        #endif
        return true
    }

    private func printForScreen() {
        guard printReader != nil else { return }
        guard reprint == nil else { reprintDirty = true; return }
        let id = UUID()
        let ends = CACurrentMediaTime() + Self.reprintLimit
        reprintDirty = false
        let task = Task { [weak self] in
            while let self, CACurrentMediaTime() < ends {
                reprintDirty = false
                guard !Task.isCancelled, let printReader, solid?.holdsReaderPrint == true, retreat == nil,
                      !isReturningToLibrary else { break }
                let size = view.bounds.size
                let fresh = await printReader()
                guard !Task.isCancelled, solid != nil, retreat == nil, !isReturningToLibrary else { break }
                if reprintDirty || view.bounds.size != size || solidLayoutSize != size { continue }
                guard let fresh, let print = fresh.print else { break }
                guard Self.printFits(print, screen: size) else { continue }
                if let stage = solid, !stage.matches(paired: fresh.paired, rightToLeft: fresh.rightToLeft, paper: solidPaper) {
                    guard relandSolid(paired: fresh.paired, rightToLeft: fresh.rightToLeft,
                                      earlierPages: fresh.earlierPages?.count) else { break }
                }
                guard let recipe = solid?.printRecipe else { break }
                let pages = fresh.earlierPages ?? []
                let prints = await Task.detached(priority: .userInitiated) {
                    HonbakoBookRiffleStageView.prints(spread: print, pages: pages, recipe: recipe)
                }.value
                guard !Task.isCancelled, let target = solid, retreat == nil, !isReturningToLibrary else { break }
                if reprintDirty || view.bounds.size != size || solidLayoutSize != size { continue }
                target.supply(prints, animated: true)
                target.readerPrint = print
                #if DEBUG
                HonbakoBookOpeningFrameLog.shared.mark(String(format: "reader printed again for a %.0f x %.0f screen",
                                                              size.width, size.height))
                #endif
                break
            }
            if self?.reprint?.id == id {
                self?.reprint = nil
                self?.reprintDirty = false
            }
        }
        reprint = (task, id)
    }

    static func relanding(_ choreography: HonbakoBookOpeningChoreography, earlierPages: Int?, paired: Bool,
                          at elapsed: TimeInterval) -> HonbakoBookOpeningChoreography {
        guard let earlierPages else { return choreography }
        let trimmed = choreography.turning(atMost: HonbakoBookRiffleStageView.printableLeaves(pages: earlierPages, paired: paired))
        return trimmed != choreography && choreography.shutAlike(with: trimmed, until: elapsed) ? trimmed : choreography
    }

    static func printFits(_ print: UIImage, screen size: CGSize) -> Bool {
        guard print.size.height > 0, size.height > 0 else { return false }
        return abs(print.size.width / print.size.height - size.width / size.height) < 0.02
    }

    func screenFollowed() async {
        flushResize()
        while let reprint {
            await reprint.task.value
            if self.reprint?.id == reprint.id { break }
        }
    }

    private func endSolid() {
        reprint?.task.cancel()
        reprint = nil
        reprintDirty = false
        solidRelanded = false
        solidEarlierCount = nil
        solidResize?.cancel()
        solidResize = nil
        solidPrint?.cancel()
        solidPrint = nil
        solidRehearsal = nil
        solidForeseen = false
        solidClock?.invalidate()
        solidClock = nil
        solid?.removeFromSuperview()
        solid = nil
        solidStart = nil
        solidLeaf = nil
        solidPrintStale = false
        retreat = nil
    }

    private func layoutLoadingIndicator() {
        cover.layoutIfNeeded()
    }

    private func startHovering() {
        guard !isReturningToLibrary, !UIAccessibility.isReduceMotionEnabled else { return }
        let hover = CAKeyframeAnimation(keyPath: "transform.translation.y")
        hover.values = [0, -3, 0, 3, 0]
        hover.keyTimes = [0, 0.25, 0.5, 0.75, 1]
        hover.duration = 3.2
        hover.repeatCount = .infinity
        hover.calculationMode = .cubic
        cover.layer.add(hover, forKey: "Honbako.Hover")
    }

    func stopHovering() {
        guard solid == nil else {
            solid?.stopPlaying()
            solidClock?.invalidate()
            solidClock = nil
            return
        }
        let visible = cover.layer.presentation()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let visible {
            cover.layer.position = visible.position
            cover.layer.transform = visible.transform
        }
        cover.layer.removeAnimation(forKey: "Honbako.Hover")
        CATransaction.commit()
    }

    private func loadingRegion() -> CGRect {
        let usable = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 24, dy: 24)
        var exclusions: [CGRect] = []
        if #available(iOS 27.1, *) {
            exclusions = (view.reservedRegions(kind: .division) + view.reservedRegions(kind: .occlusion))
                .filter(\.isActive).map(\.frame)
        }
        return ReaderControlLayout.availableRegions(in: usable, avoiding: exclusions)
            .filter { $0.width >= 100 && $0.height >= 100 }
            .max { lhs, rhs in
                let difference = lhs.width * lhs.height - rhs.width * rhs.height
                if abs(difference) > 1 { return difference < 0 }
                return lhs.maxX + lhs.maxY < rhs.maxX + rhs.maxY
            } ?? usable
    }

    private func openingCoverFrame() -> CGRect {
        if hasError, let cover = failureLayout().cover { return cover }
        return Self.centredCoverFrame(in: view.bounds, safeAreaInsets: view.safeAreaInsets, canvasAspect: canvasAspect)
    }

    static func centredCoverFrame(in bounds: CGRect, safeAreaInsets: UIEdgeInsets, canvasAspect: CGFloat) -> CGRect {
        let room = bounds.inset(by: safeAreaInsets).insetBy(dx: 24, dy: 24)
        let height = max(1, min(room.height * 0.70, room.width * 0.72 / canvasAspect, 480))
        let size = CGSize(width: height * canvasAspect, height: height)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    private func failureLayout() -> (cover: CGRect?, block: CGRect) {
        let region = loadingRegion()
        let width = min(region.width, Self.failureBlockWidth)
        let fitted = status.systemLayoutSizeFitting(CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        return Self.failureLayout(in: region, blockHeight: fitted.height, canvasAspect: canvasAspect)
    }

    static let failureBlockWidth: CGFloat = 340

    static func failureLayout(in region: CGRect, blockHeight: CGFloat, canvasAspect: CGFloat) -> (cover: CGRect?, block: CGRect) {
        let width = min(region.width, failureBlockWidth)
        let blockHeight = min(blockHeight.rounded(.up), region.height)
        let gap: CGFloat = 24
        let usual = min(region.height * 0.70, region.width * 0.72 / canvasAspect, 480)
        let coverHeight = min(usual, region.height - blockHeight - gap)
        guard coverHeight >= 96 else {
            return (nil, CGRect(x: region.midX - width / 2, y: region.midY - blockHeight / 2, width: width, height: blockHeight))
        }
        let top = region.midY - (coverHeight + gap + blockHeight) / 2
        let cover = CGRect(x: region.midX - coverHeight * canvasAspect / 2, y: top,
                           width: coverHeight * canvasAspect, height: coverHeight)
        return (cover, CGRect(x: region.midX - width / 2, y: cover.maxY + gap, width: width, height: blockHeight))
    }

    static let drawingAhead: CFTimeInterval = 0.05

    func prepareOpening(print: UIImage? = nil, earlierPages: [UIImage]? = nil,
                        layout: (paired: Bool, rightToLeft: Bool)? = nil,
                        place: HonbakoLastSpreadStore.Place? = nil) async {
        let printedFor = view.bounds.size
        while isLifting, !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(20)) }
            catch { return }
        }
        guard !Task.isCancelled, !isReturningToLibrary else { return }
        #if DEBUG
        if let delay = HonbakoBookOpeningDebug.loadDelay {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, !isReturningToLibrary else { return }
        }
        #endif
        flushResize()
        if let layout { relaySolid(paired: layout.paired, rightToLeft: layout.rightToLeft, paper: solidPaper) }
        func waiting(_ solid: HonbakoBookRiffleStageView?) -> Bool {
            guard let solid, solidStart != nil, retreat == nil, !solidAwaitsFirstFrame,
                  printedFor == view.bounds.size, solidLayoutSize == printedFor else { return false }
            return solid.choreography.hold >= HonbakoBookOpeningChoreography.untilLoaded
        }
        let keptElsewhere = solid.map { !$0.choreography.leavesWait } == true && print != nil
            && (solidPrintStale || place.map { solidFacts?.shows(chapterKey: $0.chapterKey, page: $0.page) == false } == true)
        var prints: HonbakoBookRiffleStageView.Prints?
        let madeFor = solid
        if let solid, waiting(solid), solid.choreography.leavesWait || keptElsewhere, let print {
            solidPrint?.cancel()
            solidPrint = nil
            let recipe = solid.printRecipe
            let pages = earlierPages ?? []
            #if DEBUG
            let made = CACurrentMediaTime()
            #endif
            prints = await Task.detached(priority: .userInitiated) {
                HonbakoBookRiffleStageView.prints(spread: print, pages: pages, recipe: recipe)
            }.value
            #if DEBUG
            HonbakoBookOpeningFrameLog.shared.mark(String(format: "prints made aside in %.0f ms", (CACurrentMediaTime() - made) * 1000))
            #endif
            guard !Task.isCancelled, !isReturningToLibrary else { return }
        }
        if let solid, let solidStart, solid === madeFor, waiting(solid) {
            let elapsed = CACurrentMediaTime() - solidStart
            var landing: Double?
            if !solid.choreography.leavesWait {
                if keptElsewhere, let print, let prints {
                    solid.supply(prints, animated: true)
                    solid.holdsReaderPrint = true
                    solid.readerPrint = print
                    #if DEBUG
                    HonbakoBookOpeningFrameLog.shared.mark("kept print of another place: the reader's pages instead")
                    #endif
                }
                landing = solid.choreography.settled
            } else if let print {
                let printable = earlierPages.map { HonbakoBookRiffleStageView.printableLeaves(pages: $0.count, paired: solid.paired) }
                let next = solid.choreography.turning(atMost: printable ?? .max)
                    .arriving(at: elapsed + HonbakoBookTransition.arrivalLead)
                let agreed = solid.agreement(with: next, from: elapsed)
                let follows = solid.isPlaying && agreed > elapsed + Self.drawingAhead
                solid.follow(next)
                solid.supply(prints ?? HonbakoBookRiffleStageView.prints(spread: print,
                                                                          pages: earlierPages ?? [], recipe: solid.printRecipe),
                             animated: false, pagesAnimated: true)
                solid.holdsReaderPrint = true
                solid.readerPrint = print
                solidEarlierCount = earlierPages?.count
                solidForeseen = true
                activity.stopAnimating()
                loadingPill.alpha = 0
                let takesOver = !follows && solid.isPlaying && solid.playsUntil > elapsed + Self.drawingAhead
                    && solid.choreography.shutAlike(with: next, until: elapsed + Self.drawingAhead)
                let from = follows ? agreed : takesOver ? elapsed : elapsed + 0.03
                #if DEBUG
                HonbakoBookOpeningFrameLog.shared.mark(takesOver ? "leaves go on, taking over" : "leaves go on")
                #endif
                landing = solid.goOn(next, from: from, zero: solidStart, after: follows,
                                     takesOver: takesOver, source: solidSource).duration
            }
            if let landing {
                isPreparingOpening = true
                activity.stopAnimating()
                if loadingPill.alpha > 0 { UIView.animate(withDuration: 0.1) { self.loadingPill.alpha = 0 } }
                let left = landing - (CACurrentMediaTime() - solidStart)
                if left > 0 {
                    try? await Task.sleep(for: .seconds(left))
                    guard !Task.isCancelled, !isReturningToLibrary else { return }
                }
                await screenFollowed()
                guard !Task.isCancelled, !isReturningToLibrary else { return }
            }
        }
        isPreparingOpening = true
        if let solid {
            activity.stopAnimating()
            UIView.animate(withDuration: 0.1) { self.loadingPill.alpha = 0 }
            try? await Task.sleep(for: .milliseconds(2))
            return
        }
        stopHovering()
        activity.stopAnimating()
        await withCheckedContinuation { continuation in
            UIView.animate(withDuration: HonbakoMotion.fade.currentDuration) {
                self.loadingPill.alpha = 0
            } completion: { _ in continuation.resume() }
        }
    }

    func coverSnapshot() -> UIImage? {
        if let snapshot { return snapshot }
        guard cover.bounds.width > 1, cover.bounds.height > 1 else { return nil }
        return UIGraphicsImageRenderer(bounds: cover.bounds).image { _ in
            cover.drawHierarchy(in: cover.bounds, afterScreenUpdates: false)
        }
    }

    func showLoading(label: String? = nil) {
        loadViewIfNeeded()
        let hadError = hasError
        failure = nil
        loadingLabel.text = label ?? String(localized: "Loading")
        loadingPill.layer.removeAllAnimations()
        view.isUserInteractionEnabled = true
        statusScroll.isHidden = true
        cover.isHidden = false
        loadingPill.alpha = solid == nil ? 1 : 0
        loadingPill.isHidden = false
        activity.startAnimating()
        guard hadError else { return }
        isPreparingOpening = false
        if hasLifted, !isReturningToLibrary, cover.alpha > 0, startSolid(from: cover.frame) { return }
        moveCover(hidden: false)
    }

    func showFailure(_ failure: HonbakoOpenFailure) {
        loadViewIfNeeded()
        self.failure = failure
        view.isUserInteractionEnabled = true
        activity.stopAnimating()
        loadingPill.isHidden = true
        errorTitle.text = failure.title
        message.text = failure.message
        primaryButton.configuration?.title = failure.primaryTitle
        primaryButton.isHidden = failure.primaryTitle == nil
        reportButton.isHidden = failure.report == nil
        statusScroll.isHidden = false
        statusScroll.contentOffset = .zero
        isPreparingOpening = false
        let layout = failureLayout()
        statusScroll.frame = layout.block
        statusScroll.layoutIfNeeded()
        let hidden = layout.cover == nil
        if retreatSolid(to: layout.cover, completion: { [weak self] in
            guard let self, hasError else { return }
            liftViewportSize = view.bounds.size
            placeCoverAboveFailure()
        }) {
            statusScroll.alpha = 0
            UIView.animate(withDuration: Self.retreatDuration) { self.statusScroll.alpha = 1 }
        } else {
            moveCover(hidden: hidden)
        }
        UIAccessibility.post(notification: .screenChanged, argument: errorTitle)
    }

    private func performPrimary() {
        guard let failure else { return }
        if failure.recovery != nil, let recover { recover(failure) } else { retry?() }
    }

    private func placeCoverAboveFailure() {
        cover.layer.removeAnimation(forKey: "Honbako.Hover")
        cover.layer.transform = CATransform3DIdentity
        let place = failureLayout().cover
        cover.alpha = place == nil ? 0 : 1
        if let place { cover.frame = place }
        statusScroll.frame = failureLayout().block
    }

    private func moveCover(hidden: Bool) {
        guard hasLifted, !isReturningToLibrary, !isPreparingOpening else { return }
        let target = openingCoverFrame()
        let move = {
            self.cover.alpha = hidden ? 0 : 1
            self.cover.layer.transform = CATransform3DIdentity
            self.cover.frame = target
            self.cover.layoutIfNeeded()
        }
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { return move() }
        HonbakoMotion.settle.animate(options: [.beginFromCurrentState, .allowUserInteraction], move)
    }

    func returnToSource(frame: @escaping () -> CGRect?, completion: @escaping () -> Void) {
        loadViewIfNeeded()
        guard !isReturningToLibrary else { return }
        isReturningToLibrary = true
        isPreparingOpening = true
        isLifting = false
        view.isUserInteractionEnabled = false

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let visible = cover.layer.presentation() {
            cover.layer.position = visible.position
            cover.layer.bounds = visible.bounds
            cover.layer.transform = visible.transform
        }
        if let visible = dimming.layer.presentation() { dimming.layer.opacity = visible.opacity }
        if let visible = loadingPill.layer.presentation() { loadingPill.layer.opacity = visible.opacity }
        cover.layer.removeAllAnimations()
        dimming.layer.removeAllAnimations()
        loadingPill.layer.removeAllAnimations()
        CATransaction.commit()
        activity.stopAnimating()
        view.layoutIfNeeded()
        let target = frame().flatMap { $0.isEmpty || $0.isInfinite || $0.isNull ? nil : $0 }
        if retreatSolid(to: target, completion: { [weak self] in
            if let target { self?.cover.frame = target } else { self?.cover.alpha = 0 }
            completion()
        }) {
            UIView.animate(withDuration: Self.retreatDuration, delay: 0, options: [.beginFromCurrentState]) {
                self.dimming.alpha = 0
                self.loadingPill.alpha = 0
                self.statusScroll.alpha = 0
            }
            return
        }
        HonbakoMotion.settle.animate(options: [.beginFromCurrentState]) {
            if let target {
                self.cover.layer.transform = CATransform3DIdentity
                self.cover.frame = target
                self.cover.layoutIfNeeded()
            } else {
                self.cover.alpha = 0
            }
            self.dimming.alpha = 0
            self.loadingPill.alpha = 0
            self.statusScroll.alpha = 0
        } completion: { _ in completion() }
    }

    private var solidFillsView: Bool {
        guard let solid, let solidStart, !isPreparingOpening, !solid.choreography.leavesWait else { return false }
        return CACurrentMediaTime() - solidStart > solid.choreography.settled
    }

    func cancelOpeningIfOutsideCover(at point: CGPoint) {
        guard !isReturningToLibrary else { return }
        guard hasError || !isPreparingOpening || waitsForRoom else { return }
        if !hasError, let began = loadingBegan, CACurrentMediaTime() - began < Self.doubleTapInterval,
           loadingTile?.contains(point) == true { return }
        let onBook: Bool
        if let solid, solidStart != nil, retreat == nil {
            onBook = solidLeaf?.contains(point) == true || solid.containsBook(at: point)
        } else {
            onBook = (cover.layer.presentation()?.frame ?? cover.frame).contains(point)
        }
        guard hasError || solidFillsView || waitsForRoom || !onBook else { return }
        closeBook?()
    }

    @objc private func cancelOpeningFromTap(_ gesture: UITapGestureRecognizer) {
        cancelOpeningIfOutsideCover(at: gesture.location(in: view))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var target = touch.view
        while let candidate = target, candidate !== view {
            if candidate is UIControl { return false }
            target = candidate.superview
        }
        return !isReturningToLibrary
    }

    override func accessibilityPerformEscape() -> Bool {
        guard !isReturningToLibrary, hasError || !isPreparingOpening || waitsForRoom, let closeBook else { return false }
        closeBook()
        return true
    }
}

#if DEBUG
extension HonbakoReaderLoadingViewController {
    fileprivate func logShutPlacement(leaf: CGRect?, visible: CGRect, elapsed: CFTimeInterval) {
        guard HonbakoBookOpeningDebug.logsFrames, let window = view.window, let leaf,
              elapsed > 1.2, elapsed < 1.2 + 1.0 / 30 else { return }
        let centre = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        func offset(_ rect: CGRect) -> String {
            let frame = view.convert(rect, to: window)
            return String(format: "dx %.1f dy %.1f", frame.midX - centre.x, frame.midY - centre.y)
        }
        print("SHUT BOOK window \(window.bounds.size) leaf \(offset(leaf)) visible \(offset(visible))")
    }
}
#endif
