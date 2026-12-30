import Gifu
import HonbakoKit
import Nuke
import SwiftUI
import UIKit

class ReaderPageView: UIView {
    weak var parent: UIViewController?

    let imageView = GIFImageView()
    private(set) var gifData: Data?

    private(set) var honbakoImageLoadFailed = false
    var honbakoRetryPage: (() -> Void)?
    var onReferenceContentChanged: (() -> Void)?

    private(set) var verticalContentBounds = ReaderVerticalContentBounds.fullImage

    private let loadingView = HonbakoPageImageLoadingView()
    private let edgeBackground = HonbakoPageEdgeBackgroundView()
    private let paperTexture = ReaderPaperTextureView()
    private let japaneseOverlay = HonbakoInlineJapaneseOverlayView()
    private let coachingOverlay = HonbakoPageCoachingOverlayView()
    private let loader: PageContentLoader

    private var loadGeneration = 0

    private var currentPage: ChapterPage?
    private var sourceId: String?
    private var processingSkipped = false
    private var processedPixelWidth: CGFloat?
    private var refreshingResolution = false

    private var referenceWidth: CGFloat?
    private var referenceScale: CGFloat?

    private var textHost: UIHostingController<MarkdownView>?
    private var sizingConstraints: [NSLayoutConstraint] = []
    private var laidOutSize: CGSize = .zero
    private var laidOutContentFrame: CGRect?
    private var sizingUpdatePending = false

    private var boundsTask: Task<Void, Never>?
    private var boundsDetectionStarted = false
    private var gifGeneration = 0

    private var japaneseLearningEnabled = false
    private var japaneseSelection: HonbakoJapaneseSelectionHandler?

    private var honbakoSource: (url: URL, image: UIImage)?
    var honbakoSourceFile: URL? {
        guard let source = honbakoSource, imageView.image === source.image else { return nil }
        return source.url
    }
    let honbakoSharperPage = HonbakoSharperPageView()
    private let crispPanelView = UIImageView()
    private var crispPanel: CGRect?
    private let focusView = UIImageView()
    private let focusMask = CALayer()
    private let crispMask = CALayer()
    private(set) var honbakoFocusedPanel: CGRect?

    init(parent: UIViewController? = nil, temporaryPageStore: ReaderTemporaryPageStore, pipeline: ImagePipeline = .shared) {
        self.parent = parent
        loader = PageContentLoader(store: temporaryPageStore, pipeline: pipeline)
        super.init(frame: .zero)
        arrange()
        pin()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    deinit {
        boundsTask?.cancel()
    }

    private func arrange() {
        loadingView.frame = bounds
        loadingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(loadingView)

        edgeBackground.frame = bounds
        edgeBackground.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        edgeBackground.onColorsChanged = { [weak self] in self?.onReferenceContentChanged?() }
        addSubview(edgeBackground)

        addSubview(imageView)
        imageView.translatesAutoresizingMaskIntoConstraints = false
        (imageView.contentMode, imageView.isUserInteractionEnabled) = (.scaleAspectFit, true)

        imageView.addSubview(honbakoSharperPage)
        honbakoSharperPage.onChange = { [weak self] in self?.onReferenceContentChanged?() }
        honbakoSharperPage.onSetting = { [weak self] in self?.setNeedsLayout() }
        imageView.addSubview(paperTexture)
        crispPanelView.contentMode = .scaleToFill
        crispPanelView.isHidden = true
        imageView.insertSubview(crispPanelView, belowSubview: paperTexture)
        focusView.contentMode = .scaleToFill
        focusView.isHidden = true
        focusView.isUserInteractionEnabled = false
        focusMask.contentsGravity = .resize
        focusMask.minificationFilter = .linear
        focusMask.magnificationFilter = .linear
        focusView.layer.mask = focusMask
        crispMask.contentsGravity = .resize
        crispMask.minificationFilter = .linear
        crispMask.magnificationFilter = .linear
        imageView.insertSubview(focusView, belowSubview: crispPanelView)
        imageView.addSubview(japaneseOverlay)
        imageView.addSubview(coachingOverlay)
    }

    private func pin() {
        NSLayoutConstraint.activate([
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            imageView.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor),
            imageView.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor)
        ])
        fixImageSize()
    }

    func setPage(_ page: ChapterPage, sourceId: String? = nil, skipProcessing: Bool = false, forceReload: Bool = false) async -> Bool {
        if forceReload {
            loader.forget()
            honbakoSharperPage.forget()
            setPageImage(nil)
        }
        let generation = loadGeneration
        honbakoBeginImageLoad()

        if currentPage?.key != page.key { japaneseOverlay.update(image: nil) }
        coachingOverlay.configure(page: nil)
        currentPage = page
        processingSkipped = skipProcessing
        let downsampling = UserDefaults.standard.bool(forKey: "Reader.downsampleImages")
        processedPixelWidth = !skipProcessing && downsampling ? pageWidth.map { $0 * displayScale } : nil
        if let sourceId { self.sourceId = sourceId }
        if !page.isWriting { removeTextHost() }

        let room = PageContentLoader.Room(width: pageWidth, scale: displayScale, takesAsIs: skipProcessing)
        let key = self.sourceId
        let found = await loader.content(of: page, in: room, fresh: forceReload) {
            guard let key else { return nil }
            return await SourceList.shared.source(key)
        }
        guard generation == loadGeneration, currentPage?.shown == page.shown, !Task.isCancelled else { return false }
        switch found {
        case .picture(let picture, let gif, let file):
            if imageView.image === picture {
                updateJapaneseOverlay()
                updateCoaching()
            } else {
                setPageImage(picture, gifData: gif)
                honbakoSource = file.map { ($0, picture) }
            }
            return true
        case .writing(let writing):
            setPageText(text: writing)
            return true
        case .nothing:
            presentFailure()
            return false
        case .letGo:
            return false
        }
    }

    func honbakoBeginImageLoad() {
        honbakoImageLoadFailed = false
        if imageView.image == nil { loadingView.show() }
        onReferenceContentChanged?()
    }

    func reloadCurrentImage() async -> Bool {
        guard let currentPage else { return false }
        return await setPage(currentPage, sourceId: sourceId, forceReload: true)
    }

    private func presentFailure() {
        guard imageView.image == nil else { return }
        honbakoImageLoadFailed = true
        loadingView.showFailure { [weak self] in self?.retryAfterFailure() }
        bringSubviewToFront(loadingView)
        onReferenceContentChanged?()
    }

    private func retryAfterFailure() {
        if let honbakoRetryPage {
            honbakoRetryPage()
        } else {
            Task { _ = await reloadCurrentImage() }
        }
    }

    private(set) var honbakoShownText: String?

    func setPageText(text: String) {
        honbakoShownText = text
        resetVerticalBounds()
        stopGIF()
        gifData = nil
        imageView.image = nil
        followSharperPage(in: .zero)
        honbakoImageLoadFailed = false
        loadingView.hide()
        edgeBackground.update(image: nil)
        japaneseOverlay.update(image: nil)
        coachingOverlay.configure(page: nil)
        paperTexture.update(imageSize: nil, in: imageView.bounds, contentMode: imageView.contentMode)
        onReferenceContentChanged?()

        if let textHost {
            textHost.rootView = MarkdownView(text)
            return
        }
        let host = UIHostingController(rootView: MarkdownView(text))
        host.sizingOptions = .intrinsicContentSize
        host.safeAreaRegions = []
        host.view.translatesAutoresizingMaskIntoConstraints = false
        parent?.addChild(host)
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.heightAnchor.constraint(greaterThanOrEqualTo: heightAnchor)
        ])
        if let parent { host.didMove(toParent: parent) }
        textHost = host
    }

    private func removeTextHost() {
        guard let host = textHost else { return }
        textHost = nil
        honbakoShownText = nil
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
    }

    func setPageImage(_ image: UIImage?, gifData: Data? = nil) {
        honbakoImageLoadFailed = false
        let hadImage = imageView.image != nil
        if image == nil {
            loadGeneration += 1
            loader.letGo()
            loadingView.show()
            imageView.alpha = 1
        }

        resetVerticalBounds()
        stopGIF()
        honbakoClearCrispPanel()
        honbakoClearFocus(animated: false)
        honbakoSource = nil
        self.gifData = image == nil ? nil : gifData
        imageView.image = image
        if image == nil || gifData != nil { followSharperPage(in: .zero) }
        edgeBackground.update(image: image)
        updateJapaneseOverlay()
        updateCoaching()

        if image != nil {
            insertSubview(loadingView, belowSubview: imageView)
            loadingView.reveal(imageView, animated: !hadImage && isOnScreen) { [weak self] in
                self?.updateCoaching()
                self?.onReferenceContentChanged?()
            }
        }

        if Choices.pageSizing.value == .fill { startVerticalBoundsDetection() }
        paperTexture.update(imageSize: image?.size, in: imageView.bounds, contentMode: imageView.contentMode)
        if image != nil, let gifData { startGIF(gifData) }
        fixImageSize()
        onReferenceContentChanged?()
    }

    func honbakoRevealAfterLoadingPlaceholder() {
        guard imageView.image != nil else { return }
        loadingView.reveal(imageView, animated: window != nil) { [weak self] in
            self?.updateCoaching()
            self?.onReferenceContentChanged?()
        }
        updateCoaching()
        onReferenceContentChanged?()
    }

    var honbakoIsImageReady: Bool {
        imageView.image != nil && !loadingView.isRevealing && imageView.alpha > 0.99 && edgeBackground.isReady
    }

    private var isOnScreen: Bool {
        guard window != nil else { return false }
        var view: UIView? = self
        while let current = view {
            if current.isHidden || current.alpha < 0.01 { return false }
            view = current.superview
        }
        return true
    }

    private func startGIF(_ data: Data) {
        gifGeneration += 1
        let generation = gifGeneration
        let shown = imageView.image
        imageView.prepareForAnimation(withGIFData: data) { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.gifGeneration == generation, self.gifData != nil else { return }
                self.imageView.startAnimatingGIF()
                self.onReferenceContentChanged?()
            }
        }
        if imageView.image !== shown { imageView.image = shown }
    }

    private func stopGIF() {
        gifGeneration += 1
        guard gifData != nil else { return }
        imageView.stopAnimatingGIF()
        imageView.prepareForReuse()
    }

    private var pageWidth: CGFloat? {
        [referenceWidth, bounds.width, parent?.view.bounds.width, window?.bounds.width]
            .compactMap { $0 }
            .first { $0 > 0 && $0.isFinite }
    }

    private var displayScale: CGFloat {
        max(1, referenceScale ?? traitCollection.displayScale)
    }

    func updateReferenceViewport(width: CGFloat, displayScale: CGFloat) {
        guard width.isFinite, width > 0, displayScale.isFinite, displayScale > 0 else { return }
        referenceWidth = width
        referenceScale = displayScale
        refreshResolutionIfNeeded()
    }

    func clearReferenceViewport() {
        referenceWidth = nil
        referenceScale = nil
        setNeedsLayout()
    }

    private func refreshResolutionIfNeeded() {
        guard !refreshingResolution, !processingSkipped,
              UserDefaults.standard.bool(forKey: "Reader.downsampleImages"),
              imageView.image != nil, !loader.isFetching,
              let page = currentPage, let processed = processedPixelWidth,
              let width = pageWidth, width * displayScale > processed + 1 else { return }
        refreshingResolution = true
        Task { [weak self] in
            guard let self else { return }
            _ = await setPage(page, sourceId: sourceId)
            refreshingResolution = false
            setNeedsLayout()
        }
    }

    func fixImageSize() {
        NSLayoutConstraint.deactivate(sizingConstraints)
        let size = imageView.image?.size ?? .zero
        if size.width > 0, size.height > 0 {
            let ratio = size.height / size.width
            let inDoublePage = (parent as? ReaderPageViewController)?.isInDoublePageController == true
            if inDoublePage || bounds.width * ratio > bounds.height {
                sizingConstraints = [
                    imageView.heightAnchor.constraint(equalTo: heightAnchor),
                    imageView.widthAnchor.constraint(equalTo: imageView.heightAnchor, multiplier: 1 / ratio)
                ]
            } else {
                sizingConstraints = [
                    imageView.widthAnchor.constraint(equalTo: widthAnchor),
                    imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor, multiplier: ratio)
                ]
            }
        } else {
            sizingConstraints = [
                imageView.widthAnchor.constraint(equalTo: widthAnchor),
                imageView.heightAnchor.constraint(equalTo: heightAnchor)
            ]
        }
        NSLayoutConstraint.activate(sizingConstraints)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        if bounds.size != laidOutSize {
            laidOutSize = bounds.size
            fixImageSize()
        }
        super.layoutSubviews()

        edgeBackground.frame = bounds
        if let image = imageView.image {
            let fit = ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: imageView.bounds)
            paperTexture.update(imageSize: image.size, in: imageView.bounds, contentMode: imageView.contentMode)
            japaneseOverlay.updateImageFrame(fit)
            coachingOverlay.updateImageFrame(fit)
            followSharperPage(in: fit)
            layoutCrispPanel(in: fit)
            layoutFocus(in: fit)
            let contentFrame = imageView.convert(fit, to: self)
            edgeBackground.layout(imageFrame: contentFrame)
            if contentFrame != laidOutContentFrame {
                laidOutContentFrame = contentFrame
                scheduleZoomSizingUpdate()
            }
        } else {
            paperTexture.update(imageSize: nil, in: imageView.bounds, contentMode: imageView.contentMode)
            edgeBackground.update(image: nil)
        }
        updateCoaching()
        refreshResolutionIfNeeded()
    }

    func contentFrameForPageSizing(_ originalFrame: CGRect, sizing: ReaderPageSizing? = nil) -> CGRect {
        guard (sizing ?? Choices.pageSizing.value) == .fill else { return originalFrame }
        startVerticalBoundsDetection()
        return verticalContentBounds.frame(in: originalFrame)
    }

    private func scheduleZoomSizingUpdate() {
        guard !sizingUpdatePending else { return }
        sizingUpdatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            sizingUpdatePending = false
            var ancestor = superview
            while let view = ancestor, !(view is ZoomableScrollView) { ancestor = view.superview }
            (ancestor as? ZoomableScrollView)?.updatePageSizing()
        }
    }

    private func resetVerticalBounds() {
        boundsTask?.cancel()
        boundsTask = nil
        boundsDetectionStarted = false
        verticalContentBounds = .fullImage
    }

    private func startVerticalBoundsDetection() {
        guard !boundsDetectionStarted, let image = imageView.image, gifData == nil, image.images == nil,
              image.imageOrientation == .up, let bitmap = image.cgImage else { return }
        boundsDetectionStarted = true
        boundsTask = Task { [weak self] in
            let detection = Task.detached(priority: .utility) { ReaderVerticalContentBounds.detect(in: bitmap) }
            let result = await withTaskCancellationHandler { await detection.value } onCancel: { detection.cancel() }
            guard let self, !Task.isCancelled, imageView.image === image else { return }
            boundsTask = nil
            guard result != verticalContentBounds else { return }
            verticalContentBounds = result
            scheduleZoomSizingUpdate()
            onReferenceContentChanged?()
        }
    }

    func cutDownTheMiddle() -> (left: UIImage, right: UIImage)? {
        guard let image = imageView.image, let bitmap = image.cgImage else { return nil }
        let half = bitmap.width / 2
        guard let left = bitmap.cropping(to: CGRect(x: 0, y: 0, width: half, height: bitmap.height)),
              let right = bitmap.cropping(to: CGRect(x: half, y: 0, width: half, height: bitmap.height)) else { return nil }
        let halves = [left, right].map { crop in
            let half = UIImage(cgImage: crop, scale: image.scale, orientation: image.imageOrientation)
            return half.preparingForDisplay() ?? half
        }
        return (halves[0], halves[1])
    }

    var honbakoPanelKey: String? {
        guard let page = currentPage, let image = imageView.image else { return nil }
        let half = page.picture.map { "|\(ObjectIdentifier($0).hashValue)" } ?? ""
        return "\(page.key)|\(Int(image.size.width))x\(Int(image.size.height))\(half)"
    }

    var honbakoImageFrame: CGRect? {
        guard let image = imageView.image else { return nil }
        let fit = ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: imageView.bounds)
        return fit.isEmpty ? nil : imageView.convert(fit, to: self)
    }

    func honbakoShowCrispPanel(_ image: CGImage, panel: CGRect, parts: [CGRect] = [], shownWidth: CGFloat = 1) {
        crispPanel = panel
        let mask = parts.count > 1 ? HonbakoPanelImages.focusMask(around: parts, imageSize: imageView.image?.size ?? .zero,
                                                                  ramp: 0.06 * min(1, max(0.2, shownWidth)), inverted: true) : nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        crispMask.contents = mask
        crispPanelView.layer.mask = mask == nil ? nil : crispMask
        CATransaction.commit()
        crispPanelView.image = UIImage(cgImage: image)
        crispPanelView.alpha = 0
        crispPanelView.isHidden = false
        setNeedsLayout()
        layoutIfNeeded()
        UIView.animate(withDuration: 0.15) { self.crispPanelView.alpha = 1 }
    }

    func honbakoClearCrispPanel(animated: Bool = false) {
        crispPanel = nil
        guard animated, !crispPanelView.isHidden else {
            crispPanelView.image = nil
            crispPanelView.isHidden = true
            return
        }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.crispPanelView.alpha = 0
        } completion: { _ in
            guard self.crispPanel == nil else { return }
            self.crispPanelView.image = nil
            self.crispPanelView.isHidden = true
        }
    }

    func honbakoFocus(on parts: [CGRect], backdrop: CGImage?, shownWidth: CGFloat = 1, duration: TimeInterval) {
        let mask = HonbakoPanelImages.focusMask(around: parts, imageSize: imageView.image?.size ?? .zero,
                                                ramp: (backdrop == nil ? 0.14 : 0.3) * min(1, max(0.2, shownWidth)),
                                                smoother: backdrop != nil)
        let wasShowing = honbakoFocusedPanel != nil && !focusView.isHidden
        honbakoFocusedPanel = parts.first
        if let backdrop {
            focusView.image = UIImage(cgImage: backdrop)
            focusView.backgroundColor = nil
        } else {
            focusView.image = nil
            focusView.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        }
        setNeedsLayout()
        layoutIfNeeded()
        CATransaction.begin()
        CATransaction.setAnimationDuration(wasShowing ? duration : 0)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        CATransaction.setDisableActions(!wasShowing || duration == 0)
        focusMask.contents = mask
        CATransaction.commit()
        guard !wasShowing else { return }
        let from = focusView.isHidden ? 0 : CGFloat(focusView.layer.presentation()?.opacity ?? 0)
        focusView.layer.removeAnimation(forKey: "opacity")
        focusView.alpha = from
        focusView.isHidden = false
        UIView.animate(withDuration: duration == 0 ? 0 : max(duration, Self.focusFadeIn), delay: 0,
                       options: [.allowUserInteraction, .curveEaseInOut]) {
            self.focusView.alpha = 1
        }
    }

    private static let focusFadeIn: TimeInterval = 0.6

    func honbakoClearFocus(animated: Bool) {
        guard honbakoFocusedPanel != nil else { return }
        honbakoFocusedPanel = nil
        guard animated, !focusView.isHidden else {
            focusView.isHidden = true
            focusView.image = nil
            return
        }
        UIView.animate(withDuration: 0.3, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.focusView.alpha = 0
        } completion: { _ in
            guard self.honbakoFocusedPanel == nil else { return }
            self.focusView.isHidden = true
            self.focusView.image = nil
        }
    }

    private func followSharperPage(in fit: CGRect) {
        honbakoSharperPage.follow(gifData == nil ? imageView.image : nil, key: honbakoPanelKey, in: fit, scale: displayScale)
    }

    private func layoutFocus(in fit: CGRect) {
        guard focusView.frame != fit else { return }
        focusView.frame = fit
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusMask.frame = focusView.bounds
        CATransaction.commit()
    }

    private func layoutCrispPanel(in fit: CGRect) {
        guard let panel = crispPanel else { return }
        crispPanelView.frame = CGRect(x: fit.minX + panel.minX * fit.width, y: fit.minY + panel.minY * fit.height,
                                      width: panel.width * fit.width, height: panel.height * fit.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        crispMask.frame = CGRect(x: -panel.minX * fit.width, y: -panel.minY * fit.height, width: fit.width, height: fit.height)
        CATransaction.commit()
    }

    func configureJapaneseLearning(enabled: Bool, onSelect: HonbakoJapaneseSelectionHandler?) {
        japaneseLearningEnabled = enabled
        japaneseSelection = onSelect
        updateJapaneseOverlay()
    }

    func setJapaneseLearningVisible(_ visible: Bool) {
        japaneseOverlay.setPageVisible(visible)
    }

    private func updateJapaneseOverlay() {
        japaneseOverlay.configure(enabled: japaneseLearningEnabled && currentPage != nil, onSelect: japaneseSelection)
        japaneseOverlay.update(image: gifData == nil ? imageView.image : nil)
    }

    func honbakoRenumber(as page: ChapterPage) {
        guard currentPage != nil, currentPage != page else { return }
        currentPage = page
        updateCoaching()
    }

    private func updateCoaching() {
        let ready = imageView.image != nil && loadingView.isHidden && !loadingView.isRevealing && imageView.alpha > 0.99
        coachingOverlay.configure(page: ready ? currentPage : nil)
    }
}
