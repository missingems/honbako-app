import Gifu
import UIKit

final class ReaderBookWideLeafViewController: BaseObservingViewController {
    enum Side { case left, right }
    let canonicalController: ReaderPageViewController
    let side: Side
    let zoomView = ZoomableScrollView(frame: .zero)
    let imageView = GIFImageView()
    let honbakoSharperPage = HonbakoSharperPageView()
    var honbakoPageSizing: ReaderPageSizing? = .fit {
        didSet { zoomView.pageSizingOverride = honbakoPageSizing }
    }
    var bookBindingEdge: ReaderBookSpineView.BindingEdge = .none {
        didSet { if isViewLoaded { updatePaperShape() } }
    }
    private let honbakoJapaneseOverlay = HonbakoInlineJapaneseOverlayView()
    private let honbakoPageCoachingOverlay = HonbakoPageCoachingOverlayView()

    func configureJapaneseLearning(enabled: Bool, onSelect: HonbakoJapaneseSelectionHandler?) {
        honbakoJapaneseOverlay.configure(enabled: enabled, onSelect: onSelect)
        honbakoJapaneseOverlay.update(image: canonicalController.pageView?.gifData == nil ? imageView.image : nil)
    }

    private func honbakoUpdatePageCoaching() {
        let ready = imageView.image != nil && !honbakoLoadingView.isRevealing && honbakoLoadingView.isHidden && imageView.alpha > 0.99
        honbakoPageCoachingOverlay.configure(page: ready ? canonicalController.page : nil)
    }

    func setJapaneseLearningVisible(_ visible: Bool) {
        honbakoJapaneseOverlay.setPageVisible(visible)
    }

    private let paperMask = CAShapeLayer()
    private let honbakoLoadingView = HonbakoPageImageLoadingView()
    private let honbakoEdgeBackground = HonbakoPageEdgeBackgroundView()
    var honbakoImageLoadFailed: Bool { canonicalController.honbakoImageLoadFailed }
    var honbakoIsImageReady: Bool {
        imageView.image != nil && !honbakoLoadingView.isRevealing && imageView.alpha > 0.99 && honbakoEdgeBackground.isReady
    }

    func honbakoRevealAfterLoadingPlaceholder() {
        guard imageView.image != nil else { return }
        honbakoLoadingView.reveal(imageView, animated: view.window != nil) { [weak self] in
            self?.honbakoUpdatePageCoaching()
            self?.canonicalController.host?.take(.looksDifferent)
        }
    }
    private var referenceGIFData: Data?
    private var isVisible = false
    private lazy var gifFrameMirror = ReaderBookGIFFrameMirror(imageView: imageView)
    private let canvas = UIView()
    private let texture = ReaderPaperTextureView()

    init(canonicalController: ReaderPageViewController, side: Side) {
        self.canonicalController = canonicalController
        self.side = side
        super.init()
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func buildScreen() {
        view.backgroundColor = HonbakoPaperSurface.backgroundColor
        honbakoEdgeBackground.frame = view.bounds
        honbakoEdgeBackground.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        honbakoEdgeBackground.onColorsChanged = { [weak self] in
            self?.canonicalController.host?.take(.looksDifferent)
        }
        view.addSubview(honbakoEdgeBackground)
        view.clipsToBounds = true
        zoomView.frame = view.bounds
        zoomView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(zoomView)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.clipsToBounds = true
        zoomView.addSubview(canvas)
        imageView.isUserInteractionEnabled = true
        imageView.contentMode = .scaleAspectFit
        canvas.addSubview(imageView)
        honbakoLoadingView.frame = view.bounds
        honbakoLoadingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(honbakoLoadingView, belowSubview: zoomView)
        view.insertSubview(honbakoEdgeBackground, aboveSubview: honbakoLoadingView)
        honbakoSharperPage.onChange = { [weak self] in self?.canonicalController.host?.take(.looksDifferent) }
        honbakoSharperPage.onSetting = { [weak self] in self?.view.setNeedsLayout() }
        imageView.addSubview(honbakoSharperPage)
        imageView.addSubview(texture)
        imageView.addSubview(honbakoJapaneseOverlay)
        imageView.addSubview(honbakoPageCoachingOverlay)
        zoomView.zoomView = canvas
        zoomView.pageContentFrame = { [weak self] in self?.drawnHalfFrame() }
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: zoomView.contentLayoutGuide.leadingAnchor), canvas.trailingAnchor.constraint(equalTo: zoomView.contentLayoutGuide.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: zoomView.contentLayoutGuide.topAnchor), canvas.bottomAnchor.constraint(equalTo: zoomView.contentLayoutGuide.bottomAnchor),
            canvas.widthAnchor.constraint(equalTo: zoomView.frameLayoutGuide.widthAnchor), canvas.heightAnchor.constraint(equalTo: zoomView.frameLayoutGuide.heightAnchor)
        ])
        refreshImage()
    }

    override func observe() {
        addObserver(forName: "Reader.disableDoubleTap") { [weak self] _ in
            self?.updateDoubleTapSetting()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if zoomView.frame != view.bounds { zoomView.frame = view.bounds }
        if view.window != nil {
            canonicalController.pageView?.updateReferenceViewport(
                width: view.bounds.width * 2, displayScale: traitCollection.displayScale
            )
        }
        layoutOriginalImage()
        zoomView.updatePageSizing()
        updatePaperShape()
    }

    func updatePaperShape() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if bookBindingEdge == .none {
            ReaderBookSpineView.removeBindingLighting(from: view.layer)
            view.layer.shadowOpacity = 0
            view.layer.shadowPath = nil
        }
        paperMask.frame = view.bounds
        paperMask.path = ReaderBookSpineView.pagePath(in: view.bounds, bindingEdge: bookBindingEdge)
        view.layer.mask = paperMask
        CATransaction.commit()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        updateGIFMirroring()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        isVisible = false
        gifFrameMirror.stop()
    }

    private func updateGIFMirroring() {
        if referenceGIFData != nil, isVisible {
            gifFrameMirror.start()
        } else {
            gifFrameMirror.stop()
        }
    }

    private func originalFrame() -> CGRect {
        guard let image = imageView.image else { return .zero }
        let size = CGSize(width: view.bounds.width * 2, height: view.bounds.height)
        return ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: CGRect(origin: .zero, size: size))
            .offsetBy(dx: side == .left ? 0 : -view.bounds.width, dy: 0)
    }

    private func drawnHalfFrame() -> CGRect? {
        let original = originalFrame()
        let content = canonicalController.pageView?.contentFrameForPageSizing(original, sizing: zoomView.effectivePageSizing) ?? original
        let frame = content.intersection(canvas.bounds)
        return frame.isEmpty || frame.isNull ? nil : frame
    }

    private func layoutOriginalImage() {
        let frame = originalFrame()
        if imageView.frame != frame { imageView.frame = frame }
        texture.update(imageSize: imageView.image?.size, in: imageView.bounds, contentMode: imageView.contentMode)
        if let image = imageView.image {
            honbakoJapaneseOverlay.updateImageFrame(ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: imageView.bounds))
            honbakoPageCoachingOverlay.updateImageFrame(ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: imageView.bounds))
        }
        honbakoSharperPage.follow(referenceGIFData == nil ? imageView.image : nil, key: canonicalController.pageView?.honbakoPanelKey,
                                  in: imageView.bounds, scale: traitCollection.displayScale)
        honbakoEdgeBackground.frame = view.bounds
        honbakoEdgeBackground.layout(imageFrame: frame)
        let visible = frame.intersection(view.bounds)
        if frame.width > 0, frame.height > 0, !visible.isNull, !visible.isEmpty {
            let crop = CGRect(x: (visible.minX - frame.minX) / frame.width,
                              y: (visible.minY - frame.minY) / frame.height,
                              width: visible.width / frame.width, height: visible.height / frame.height)
            honbakoEdgeBackground.update(image: imageView.image, crop: crop)
        } else {
            honbakoEdgeBackground.update(image: nil)
        }
    }

    func refreshImage() {
        guard isViewLoaded else { return }
        let canonicalPage = canonicalController.pageView
        let data = canonicalPage?.gifData
        if data == nil || data != referenceGIFData {
            if imageView.image !== canonicalPage?.imageView.image {
                let firstImage = imageView.image == nil && canonicalPage?.imageView.image != nil
                imageView.image = canonicalPage?.imageView.image
                if imageView.image == nil {
                    honbakoEdgeBackground.update(image: nil)
                    honbakoLoadingView.show()
                    imageView.alpha = 1
                } else {
                    view.insertSubview(honbakoLoadingView, belowSubview: zoomView)
                    var visible = view.window != nil
                    var ancestor: UIView? = view
                    while let candidate = ancestor {
                        if candidate.isHidden || candidate.alpha < 0.01 { visible = false; break }
                        ancestor = candidate.superview
                    }
                    honbakoLoadingView.reveal(imageView, animated: firstImage && visible) { [weak self] in
                        self?.honbakoUpdatePageCoaching()
                        self?.canonicalController.host?.take(.looksDifferent)
                    }
                }
                view.setNeedsLayout()
            }
        }
        referenceGIFData = data
        if imageView.image == nil {
            if canonicalController.honbakoImageLoadFailed {
                honbakoLoadingView.showFailure { [weak self] in self?.canonicalController.reload() }
                view.bringSubviewToFront(honbakoLoadingView)
            } else {
                honbakoLoadingView.show()
            }
        }
        honbakoJapaneseOverlay.update(image: data == nil ? imageView.image : nil)
        honbakoUpdatePageCoaching()
        if data != nil {
            imageView.animator = canonicalPage?.imageView.animator
        } else {
            imageView.animator = nil
        }
        updateGIFMirroring()
        view.setNeedsLayout()
        zoomView.zoomEnabled = imageView.image != nil
        updateDoubleTapSetting()
    }

    private func updateDoubleTapSetting() {
        zoomView.doubleTapEnabled = !UserDefaults.standard.bool(forKey: "Reader.disableDoubleTap")
    }
}

@MainActor
private final class ReaderBookGIFFrameMirror: NSObject {
    private weak var imageView: GIFImageView?
    private var displayLink: CADisplayLink?

    init(imageView: GIFImageView) {
        self.imageView = imageView
        super.init()
    }

    func start() {
        guard displayLink == nil, let imageView, imageView.window != nil, imageView.isAnimatingGIF else { return }
        let link = CADisplayLink.following(imageView, target: self, selector: #selector(updateFrame))
        displayLink = link
        link.add(to: .main, forMode: .common)
        updateFrame()
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
    }

    @objc private func updateFrame() {
        guard let imageView, imageView.window != nil, imageView.isAnimatingGIF else {
            stop()
            return
        }
        if let frame = imageView.activeFrame, imageView.image !== frame {
            imageView.layer.setNeedsDisplay()
        }
    }
}
