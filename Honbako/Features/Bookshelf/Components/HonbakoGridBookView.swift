import Combine
import Nuke
import NukeUI
import SwiftUI
import UIKit

final class HonbakoGridBookView: UIImageView, HonbakoGridBookArtworkProviding {
    private(set) var coverArtwork: UIImage?
    private(set) var bookPose = HonbakoGridBookPose(seed: 0)
    var renderedBookPose: HonbakoGridBookPose? { nil }
    private var identity: String?
    private var representedBookID: String?
    private var representedBook: HonbakoBook?
    private var isBookTransitionActive = false
    private var holdsVisibleEdition = false
    private var refreshOnNextAttachment = false
    private var pendingArtwork: (cover: UIImage, rendered: UIImage, physical: Bool)?
    private var pendingBook: HonbakoBook?
    private let coverImage = FetchImage()
    private let artworkLoader: HonbakoCoverArtworkLoader
    private var coverRequestTask: Task<Void, Never>?
    private var sourceLoadedObserver: AnyCancellable?
    private var coverReplacedObserver: AnyCancellable?
    private var askAgainObserver: AnyCancellable?
    private var coverRequestGeneration = UUID()
    private var coverCacheIdentity: AnyHashable?
    private(set) var hasLoadedCover = false
    private var coverRetry: Task<Void, Never>?
    private var coverFailures = 0
    private var readsKeptCover = false
    private var placeholderBook: BookPresentation?
    private var wornPage: HonbakoPlaceholderPress.Page?
    private var placeholderSize: CGSize = .zero
    private var placeholderScale: CGFloat = 0
    private var placeholderDynamicType: DynamicTypeSize = .large
    private var placeholderColorScheme: ColorScheme = .light

    override convenience init(frame: CGRect) {
        self.init(frame: frame, artworkLoader: .shared)
    }

    init(frame: CGRect, artworkLoader: HonbakoCoverArtworkLoader) {
        self.artworkLoader = artworkLoader
        super.init(frame: frame)
        contentMode = .scaleAspectFill
        clipsToBounds = true
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "Honbako.Grid.Cover"
        coverImage.priority = .high
        sourceLoadedObserver = NotificationCenter.default.publisher(for: .sourceArrived)
            .sink { [weak self] notification in
                guard let sourceKey = notification.object as? String else { return }
                Task { @MainActor [weak self] in self?.retryAfterSourceLoaded(sourceKey) }
            }
        coverReplacedObserver = NotificationCenter.default.publisher(for: HonbakoCoverArtworkLoader.coverReplacedNotification)
            .sink { [weak self] notification in
                guard let id = notification.object as? MangaIdentifier else { return }
                Task { @MainActor [weak self] in
                    guard self?.representedBook?.id == id else { return }
                    self?.refreshPreparedCoverIfNeeded()
                }
            }
        askAgainObserver = NotificationCenter.default.publisher(for: HonbakoCoverArtworkLoader.askAgainNotification)
            .sink { [weak self] notification in
                let sourceKey = notification.object as? String
                Task { @MainActor [weak self] in self?.askAgain(sourceKey) }
            }
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }
    deinit { coverRequestTask?.cancel(); coverRetry?.cancel() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        orderPrint()
    }

    func beginBookTransition() {
        removeVeils()
        cancelCoverRequest()
        artworkLoader.prefetch([])
        isBookTransitionActive = true
        holdsVisibleEdition = true
        refreshOnNextAttachment = false
    }

    func endBookTransition() {
        isBookTransitionActive = false
        if let pendingBook, pendingBook.coverVolume?.key != representedBook?.coverVolume?.key {
            configure(book: pendingBook, dynamicTypeSize: placeholderDynamicType, colorScheme: placeholderColorScheme)
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        #if DEBUG
        if HonbakoLoadProbe.isOn, window != nil, hasLoadedCover { HonbakoLoadProbe.coverShown() }
        #endif
        if window == nil {
            cancelCoverRequest()
            if !isBookTransitionActive { refreshOnNextAttachment = true }
            return
        }
        guard refreshOnNextAttachment, !isBookTransitionActive else {
            refreshOnNextAttachment = false
            refreshPreparedCoverIfNeeded()
            setNeedsLayout()
            return
        }
        refreshOnNextAttachment = false
        holdsVisibleEdition = false
        if let pendingArtwork {
            self.pendingArtwork = nil
            if pendingArtwork.physical {
                applyRenderedEdition(cover: pendingArtwork.cover, rendered: pendingArtwork.rendered)
            } else {
                applyFlatEdition(cover: pendingArtwork.cover)
            }
        }
        if let pendingBook {
            self.pendingBook = nil
            configure(book: pendingBook, dynamicTypeSize: placeholderDynamicType, colorScheme: placeholderColorScheme)
        }
        refreshPreparedCoverIfNeeded()
        setNeedsLayout()
    }

    func applyFlatEdition(cover: UIImage, animated: Bool = false) {
        placeholderBook = nil
        placeholderSize = .zero
        if holdsVisibleEdition {
            pendingArtwork = (cover, cover, false)
        } else {
            wornPage = nil
            show(cover, animated: animated)
            #if DEBUG
            if HonbakoLoadProbe.isOn, window != nil { HonbakoLoadProbe.coverShown() }
            #endif
        }
    }

    private func show(_ print: UIImage, animated: Bool) {
        if animated, image !== print, window != nil, !UIAccessibility.isReduceMotionEnabled {
            let veil = CALayer()
            veil.name = Self.veilName
            veil.frame = bounds
            veil.masksToBounds = true
            veil.contentsGravity = layer.contentsGravity
            veil.contentsScale = image?.scale ?? 1
            veil.contents = image?.cgImage
            veil.backgroundColor = image == nil ? paper.cgColor : nil
            veil.opacity = 0
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.duration = 0.2
            fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            CATransaction.setCompletionBlock { [weak veil] in veil?.removeFromSuperlayer() }
            layer.insertSublayer(veil, at: 0)
            veil.add(fade, forKey: nil)
            CATransaction.commit()
        }
        coverArtwork = print
        image = print
        backgroundColor = .clear
    }

    private static let veilName = "Honbako.CoverVeil"

    private func removeVeils() {
        layer.sublayers?.filter { $0.name == Self.veilName }.forEach { $0.removeFromSuperlayer() }
    }

    private var paper: UIColor {
        .secondarySystemBackground.resolvedColor(with: UITraitCollection {
            $0.userInterfaceStyle = placeholderColorScheme == .dark ? .dark : .light
            $0.userInterfaceLevel = .base
        })
    }

    func applyRenderedEdition(cover: UIImage, rendered _: UIImage) {
        applyFlatEdition(cover: cover)
    }

    func configure(book: HonbakoBook, dynamicTypeSize: DynamicTypeSize = .large, colorScheme: ColorScheme? = nil) {
        let appearance = colorScheme ?? (traitCollection.userInterfaceStyle == .dark ? .dark : .light)
        if placeholderDynamicType != dynamicTypeSize || placeholderColorScheme != appearance {
            placeholderDynamicType = dynamicTypeSize
            placeholderColorScheme = appearance
            placeholderSize = .zero
            if image == nil { backgroundColor = paper }
            setNeedsLayout()
        }
        let requestedIdentity = "\(book.presentation.id)|\(book.coverURL?.absoluteString ?? "placeholder")|\(book.coverVolume?.key ?? "")"
        let cacheIdentity = artworkLoader.coverIdentity(for: book)
        guard identity != requestedIdentity || coverCacheIdentity != cacheIdentity else {
            representedBook = book
            pendingBook = nil
            if !hasLoadedCover, let previous = placeholderBook,
               previous.title != book.title || previous.author != book.presentation.author {
                placeholderBook = book.presentation
                placeholderSize = .zero
                setNeedsLayout()
            }
            refreshPreparedCoverIfNeeded()
            return
        }
        if holdsVisibleEdition, representedBookID == book.presentation.id {
            guard !isBookTransitionActive, representedBook?.coverVolume != book.coverVolume else {
                pendingBook = book
                return
            }
            holdsVisibleEdition = false
            pendingArtwork = nil
            pendingBook = nil
        }
        let keepsCover = image != nil && wornPage == nil && representedBookID == book.presentation.id && book.coverURL != nil
        if representedBookID != book.presentation.id {
            removeVeils()
            image = nil
            wornPage = nil
            coverArtwork = nil
            pendingArtwork = nil
            pendingBook = nil
            holdsVisibleEdition = false
        }
        cancelCoverRequest()
        hasLoadedCover = false
        coverFailures = 0
        representedBookID = book.presentation.id
        representedBook = book
        identity = requestedIdentity
        coverCacheIdentity = cacheIdentity
        bookPose = HonbakoGridBookPose(seed: book.presentation.placementSeed)
        if let cached = artworkLoader.cachedCover(for: book) {
            hasLoadedCover = true
            applyFlatEdition(cover: cached, animated: image != nil)
            return
        }
        if !keepsCover {
            placeholderBook = book.presentation
            placeholderSize = .zero
            if image == nil { backgroundColor = paper }
            orderPrint()
        }
        refreshPreparedCoverIfNeeded()
    }

    private func askAgain(_ sourceKey: String?) {
        guard let book = pendingBook ?? representedBook, sourceKey == nil || book.sourceKey == sourceKey else { return }
        if !hasLoadedCover {
            coverRetry?.cancel()
            coverRetry = nil
            coverFailures = min(coverFailures, 3)
        }
        configure(book: book, dynamicTypeSize: placeholderDynamicType, colorScheme: placeholderColorScheme)
    }

    private func retryAfterSourceLoaded(_ sourceKey: String) {
        guard let book = representedBook, book.sourceKey == sourceKey, !holdsVisibleEdition, !isBookTransitionActive else { return }
        guard !hasLoadedCover else {
            if artworkLoader.coverIdentity(for: book) != coverCacheIdentity { askAgain(sourceKey) }
            return
        }
        guard !coverImage.isLoading || !readsKeptCover else { return }
        cancelCoverRequest()
        refreshPreparedCoverIfNeeded()
    }

    private func refreshPreparedCoverIfNeeded() {
        guard !holdsVisibleEdition, !isBookTransitionActive, let book = representedBook else { return }
        let loader = artworkLoader
        if let cached = loader.cachedCover(for: book) {
            hasLoadedCover = true
            if coverArtwork !== cached { applyFlatEdition(cover: cached, animated: image != nil) }
            return
        }
        guard !hasLoadedCover, coverRequestTask == nil, !coverImage.isLoading, book.coverURL != nil else { return }
        guard !loader.isInFailureCooldown(for: book) else {
            if coverRetry == nil { retryCoverLater(for: book) }
            return
        }
        let generation = UUID()
        coverRequestGeneration = generation
        coverRequestTask = Task { @MainActor [weak self] in
            defer {
                if self?.coverRequestGeneration == generation { self?.coverRequestTask = nil }
            }
            guard let request = await loader.coverRequest(for: book), !Task.isCancelled,
                  let self, generation == self.coverRequestGeneration else { return }
            let cacheIdentity = loader.coverIdentity(for: book)
            self.coverCacheIdentity = cacheIdentity
            self.coverImage.onCompletion = { [weak self] result in
                guard let self, generation == self.coverRequestGeneration,
                      self.representedBook?.id == book.id else { return }
                guard loader.coverIdentity(for: book) == cacheIdentity else {
                    self.coverRequestTask = nil
                    self.refreshPreparedCoverIfNeeded()
                    return
                }
                switch result {
                case .success(let response):
                    loader.retainVisibleCover(response.image, for: book, request: request)
                    self.hasLoadedCover = true
                    self.applyFlatEdition(cover: response.image, animated: response.cacheType != .memory)
                case .failure:
                    if loader.coverFailed(for: book, request: request) {
                        self.retryCoverLater(for: book)
                    } else {
                        self.coverRequestTask = nil
                        self.refreshPreparedCoverIfNeeded()
                    }
                }
            }
            self.readsKeptCover = HonbakoCoverArtworkLoader.isKept(request)
            self.coverImage.pipeline = loader.pipeline(for: request)
            self.coverImage.load(request)
        }
    }

    private func retryCoverLater(for book: HonbakoBook) {
        coverFailures += 1
        guard coverFailures <= 4 else { return }
        let delay = Duration.seconds(11 * (1 << (coverFailures - 1)))
        coverRetry?.cancel()
        coverRetry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, self.representedBook?.id == book.id, !self.hasLoadedCover else { return }
            self.coverRetry = nil
            self.coverRequestTask = nil
            self.refreshPreparedCoverIfNeeded()
        }
    }

    private func cancelCoverRequest() {
        coverRetry?.cancel()
        coverRetry = nil
        coverRequestGeneration = UUID()
        coverRequestTask?.cancel()
        coverRequestTask = nil
        coverImage.reset()
    }

    private var titlePage: HonbakoPlaceholderPress.Page? {
        guard let book = placeholderBook, bounds.width > 1, bounds.height > 1 else { return nil }
        return .init(title: book.title, author: book.author, size: bounds.size, scale: max(1, traitCollection.displayScale),
                     dynamicType: placeholderDynamicType, colorScheme: placeholderColorScheme)
    }

    var wantsPrint: Bool {
        window != nil && !holdsVisibleEdition && !isBookTransitionActive
            && titlePage.map { placeholderSize != $0.size || placeholderScale != $0.scale } == true
    }

    var isOnScreen: Bool { window.map { $0.bounds.intersects(convert(bounds, to: $0)) } ?? false }

    private func orderPrint() {
        guard wantsPrint, let page = titlePage else { return }
        if let print = HonbakoPlaceholderPress.shared.known(page) { return show(print, of: page, animated: false) }
        if let wornPage, wornPage.title == page.title, wornPage.author == page.author, isOnScreen,
           let print = HonbakoPlaceholderPress.shared.print(page) {
            return show(print, of: page, animated: false)
        }
        let awaitsCover = image == nil && representedBook.map { $0.coverURL != nil && !artworkLoader.isInFailureCooldown(for: $0) } == true
        HonbakoPlaceholderPress.shared.order(for: self, after: awaitsCover ? HonbakoPlaceholderPress.patience : 0)
    }

    func takePrint() {
        guard wantsPrint, let page = titlePage, let print = HonbakoPlaceholderPress.shared.print(page) else { return }
        show(print, of: page, animated: true)
    }

    func ensurePrint() {
        guard image == nil, let page = titlePage, let print = HonbakoPlaceholderPress.shared.print(page) else { return }
        show(print, of: page, animated: false)
    }

    private func show(_ print: UIImage, of page: HonbakoPlaceholderPress.Page, animated: Bool) {
        show(print, animated: animated)
        wornPage = page
        placeholderSize = page.size
        placeholderScale = page.scale
    }
}
