import HonbakoKit
import UIKit

class ReaderPageViewController: BaseObservingViewController {
    enum PageType {
        case page
        case blank
    }

    let type: PageType
    weak var host: PageScreenHost?

    private(set) var pageView: ReaderPageView?
    private(set) var zoomView: ZoomableScrollView?
    private(set) var page: ChapterPage?

    var honbakoHasFinishedLoading: Bool { loadStarted && loadTask == nil }
    var honbakoIsLoading: Bool { loadTask != nil }
    var honbakoLoadingFor: CFTimeInterval {
        guard loadTask != nil, let loadBegan else { return 0 }
        return CACurrentMediaTime() - loadBegan
    }
    var honbakoImageLoadFailed: Bool { pageView?.honbakoImageLoadFailed ?? false }
    var isWideImage: Bool { (aspectRatio ?? 0) > 1 }

    var honbakoPageSizing: ReaderPageSizing? = .fit {
        didSet { zoomView?.pageSizingOverride = honbakoPageSizing }
    }

    var bookBindingEdge: ReaderBookSpineView.BindingEdge = .none {
        didSet { if isViewLoaded { updatePaperShape() } }
    }

    var isInDoublePageController = false {
        didSet {
            if isInDoublePageController {
                zoomView?.zoomEnabled = false
            } else {
                zoomView?.zoomEnabled = didLoadPageSuccessfully
                zoomView?.updatePageSizing()
            }
        }
    }

    struct LoadedShape {
        let isWide: Bool
        let isNewlyWide: Bool
    }
    var onLoaded: ((LoadedShape) -> Void)?
    var onReferenceContentChanged: (() -> Void)? {
        didSet { pageView?.onReferenceContentChanged = onReferenceContentChanged }
    }

    private let temporaryPageStore: ReaderTemporaryPageStore?
    private var showThroughView: HonbakoPaperShowThroughView?

    var showThroughSource: (() -> (image: UIImage, crop: CGRect)?)? {
        didSet { refreshShowThrough(animated: false) }
    }
    var showThroughPending: (() -> Bool)?
    var honbakoShowThroughPending: Bool { isBlankLeaf && (showThroughPending?() ?? false) }

    var isBlankLeaf: Bool {
        if case .blank = type { return true }
        return false
    }
    private let paperMask = CAShapeLayer()

    private var loadGeneration = 0
    private var loadTask: Task<Void, Never>?
    private var loadStarted = false
    private var loadBegan: CFTimeInterval?
    private var didLoadPageSuccessfully = false
    private var aspectRatio: CGFloat?

    init(type: PageType, host: PageScreenHost?, temporaryPageStore: ReaderTemporaryPageStore? = nil) {
        self.type = type
        self.host = host
        self.temporaryPageStore = temporaryPageStore
        super.init()
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    deinit {
        loadTask?.cancel()
    }

    @discardableResult
    func loadPageView() -> ReaderPageView? {
        guard case .page = type, pageView == nil else { return pageView }
        guard let temporaryPageStore else { fatalError("An image leaf needs a temporary page store") }
        let made = ReaderPageView(parent: self, temporaryPageStore: temporaryPageStore)
        made.honbakoRetryPage = { [weak self] in self?.reload() }
        made.onReferenceContentChanged = onReferenceContentChanged
        pageView = made
        return made
    }

    override func buildScreen() {
        view.backgroundColor = HonbakoPaperSurface.backgroundColor
        switch type {
        case .blank:
            let showThrough = HonbakoPaperShowThroughView(frame: view.bounds)
            view.addSubview(showThrough)
            showThroughView = showThrough
            view.isAccessibilityElement = false
            view.accessibilityElementsHidden = true
            refreshShowThrough(animated: false)
        case .page:
            guard let pageView = loadPageView() else { break }
            let zoom = ZoomableScrollView(frame: view.bounds)
            zoom.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            zoom.pageSizingOverride = honbakoPageSizing
            view.addSubview(zoom)
            pageView.translatesAutoresizingMaskIntoConstraints = false
            zoom.addSubview(pageView)
            zoom.zoomView = pageView
            zoom.pageContentFrame = { [weak self] in self?.pageContentFrame() }
            NSLayoutConstraint.activate(Self.pinning(pageView, to: zoom))
            zoom.zoomEnabled = didLoadPageSuccessfully && !isInDoublePageController
            zoomView = zoom
        }
        updatePaperShape()
    }

    static func pinning(_ pageView: UIView, to zoom: ZoomableScrollView) -> [NSLayoutConstraint] {
        [
            pageView.topAnchor.constraint(equalTo: zoom.contentLayoutGuide.topAnchor),
            pageView.leadingAnchor.constraint(equalTo: zoom.contentLayoutGuide.leadingAnchor),
            pageView.trailingAnchor.constraint(equalTo: zoom.contentLayoutGuide.trailingAnchor),
            pageView.bottomAnchor.constraint(equalTo: zoom.contentLayoutGuide.bottomAnchor),
            pageView.widthAnchor.constraint(equalTo: zoom.frameLayoutGuide.widthAnchor),
            pageView.heightAnchor.constraint(equalTo: zoom.frameLayoutGuide.heightAnchor)
        ]
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        pageView?.clearReferenceViewport()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        showThroughView?.fit(in: view.bounds)
        updatePaperShape()
    }

    func refreshShowThrough(animated: Bool = true) {
        guard let showThroughView else { return }
        let source = showThroughSource?()
        showThroughView.show(source?.image, crop: source?.crop ?? CGRect(x: 0, y: 0, width: 1, height: 1),
                             animated: animated && showThroughView.isInSight)
        showThroughView.fit(in: view.bounds)
    }

    private func pageContentFrame() -> CGRect? {
        guard !isInDoublePageController, let pageView, let image = pageView.imageView.image else { return nil }
        let fit = ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: pageView.imageView.bounds)
        guard !fit.isEmpty else { return nil }
        let frame = pageView.imageView.convert(fit, to: pageView)
        return pageView.contentFrameForPageSizing(frame, sizing: zoomView?.effectivePageSizing)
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

    func setPage(_ page: ChapterPage, sourceId: String? = nil, skipProcessing: Bool = false, forceReload: Bool = false) {
        guard !loadStarted, let pageView = loadPageView() else { return }
        loadStarted = true
        self.page = page
        zoomView?.zoomEnabled = false
        loadGeneration += 1
        let generation = loadGeneration
        let began = CACurrentMediaTime()
        loadBegan = began
        loadTask = Task { [weak self] in
            let loaded = await pageView.setPage(page, sourceId: sourceId, skipProcessing: skipProcessing,
                                                forceReload: forceReload)
            guard let self, generation == loadGeneration else { return }
            #if DEBUG
            ReaderSpreadDebugLog.note("LOAD page \(page.index + 1) in \(Int((CACurrentMediaTime() - began) * 1000)) ms loaded \(loaded)")
            #endif
            finishLoad(loaded)
        }
    }

    private func finishLoad(_ loaded: Bool) {
        loadTask = nil
        if let page { pageView?.honbakoRenumber(as: page) }
        didLoadPageSuccessfully = loaded
        zoomView?.zoomEnabled = loaded && !isInDoublePageController
        if !isInDoublePageController { zoomView?.updatePageSizing(resetZoom: true) }
        let previousRatio = aspectRatio
        aspectRatio = loaded ? pageView?.imageView.image.flatMap { image in
            image.size.height > 0 ? image.size.width / image.size.height : nil
        } : nil
        onLoaded?(LoadedShape(isWide: isWideImage, isNewlyWide: isWideImage && aspectRatio != previousRatio))
    }

    func honbakoRenumber(as page: ChapterPage) {
        guard self.page != nil else { return }
        self.page = page
        if loadTask == nil { pageView?.honbakoRenumber(as: page) }
    }

    @objc func reload() {
        guard let page, let pageView else { return }
        pageView.honbakoBeginImageLoad()
        loadStarted = false
        setPage(page, forceReload: true)
    }

    func clearPage() {
        releaseImage()
        aspectRatio = nil
    }

    func honbakoReleasePreloadedImage() {
        guard page != nil else { return }
        releaseImage()
    }

    private func releaseImage() {
        loadGeneration += 1
        loadTask?.cancel()
        loadTask = nil
        loadStarted = false
        page = nil
        didLoadPageSuccessfully = false
        pageView?.setPageImage(nil)
        zoomView?.zoomEnabled = false
    }
}
