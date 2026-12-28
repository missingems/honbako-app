import AsyncDisplayKit
import HonbakoKit
import UIKit

final class StripPageCell: BaseObservingCellNode, StripCell {
    static let usualRatio: CGFloat = 1.435

    private enum Content {
        case nothing
        case missing
        case picture(UIImage, moving: Data?)
        case writing(String)
    }

    private enum Paper { case waiting, missing, gone }

    let page: ChapterPage
    let source: HonbakoKit.Source?
    let margins: SideMargins
    weak var strip: StripViewController?
    private let store: ReaderTemporaryPageStore

    private var content = Content.nothing { didSet { contentChanged() } }
    var image: UIImage? { if case .picture(let image, _) = content { image } else { nil } }
    var text: String? { if case .writing(let text) = content { text } else { nil } }
    var hasContent: Bool { image != nil || text != nil }
    var honbakoImageLoadFailed: Bool { if case .missing = content { true } else { false } }

    var ratio: CGFloat?

    let picture = PictureNode()
    private(set) lazy var writing: WritingNode = {
        let node = WritingNode()
        node.alpha = 0
        insertSubnode(node, belowSubnode: picture)
        writes = true
        return node
    }()
    private var writes = false
    private var writingWidth: CGFloat?

    private var edges: HonbakoPageEdgeBackgroundView?
    private var paper: HonbakoPageImageLoadingView?
    private var grain: ReaderPaperTextureView?
    private var guide: HonbakoInlineJapaneseOverlayView?
    private var coach: HonbakoPageCoachingOverlayView?
    private var shownPaper = Paper.waiting
    private var guiding: (isOn: Bool, select: HonbakoJapaneseSelectionHandler?) = (false, nil)

    @MainActor private lazy var loader = PageContentLoader(store: store)
    private var load: Task<Void, Never>?
    private var loadNumber = 0
    private var fadeNumber = 0
    private var isFading = false

    init(_ page: ChapterPage, source: HonbakoKit.Source?, store: ReaderTemporaryPageStore, margins: SideMargins) {
        (self.page, self.source, self.store, self.margins) = (page, source, store, margins)
        super.init()
        picture.contentMode = .scaleToFill
        picture.isUserInteractionEnabled = false
        picture.isAccessibilityElement = false
        picture.alpha = 0
        addSubnode(picture)
        addObserver(forName: UIApplication.didReceiveMemoryWarningNotification) { [weak self] _ in
            self?.onMain { if !$0.isVisible { $0.letGoOfContent() } }
        }
    }

    deinit { load?.cancel() }

    private func onMain(_ work: @escaping @MainActor (StripPageCell) -> Void) {
        guard !Thread.isMainThread else { return MainActor.assumeIsolated { work(self) } }
        Task { @MainActor [weak self] in if let self { work(self) } }
    }

    override func didEnterPreloadState() {
        super.didEnterPreloadState()
        onMain { $0.fetch() }
    }

    override func didExitPreloadState() {
        super.didExitPreloadState()
        onMain { $0.stopLoading() }
    }

    override func didEnterDisplayState() {
        super.didEnterDisplayState()
        onMain { if !$0.isWhole { $0.putOnOrFetch() } }
    }

    override func didExitDisplayState() {
        super.didExitDisplayState()
        onMain { if !$0.isVisible { $0.letGoOfContent() } }
    }

    override func didEnterVisibleState() {
        super.didEnterVisibleState()
        onMain { cell in
            if cell.isWhole { cell.fadeIn(cell.picture) } else { cell.putOnOrFetch() }
            cell.placeLoadingSign()
        }
    }

    @MainActor private var isWhole: Bool {
        guard let image else { return false }
        return picture.still === image && shownPaper == .gone && picture.alpha > 0.99 && !isFading
    }

    @MainActor private func putOnOrFetch() { if hasContent { putOn() } else { fetch() } }

    @MainActor private func fetch() {
        guard load == nil, case .nothing = content else { return }
        let number = loadNumber
        load = Task { [weak self] in
            await self?.loadPage()
            if let self, number == loadNumber { load = nil }
        }
    }

    @MainActor func stopLoading() {
        loadNumber += 1
        load?.cancel()
        load = nil
        loader.letGo()
    }

    @MainActor func loadPage(fresh: Bool = false) async {
        guard !hasContent, !Task.isCancelled else { return }
        content = .nothing
        lay(.waiting)
        picture.alpha = 0
        if writes { writing.alpha = 0 }

        let number = loadNumber, width = calculatedSize.width
        let room = PageContentLoader.Room(width: width > 0 && width.isFinite ? width : nil,
                                          scale: strip?.viewIfLoaded?.traitCollection.displayScale, takesAsIs: true)
        let found = await loader.content(of: page, in: room, fresh: fresh) { self.source }
        if number == loadNumber, !Task.isCancelled { take(found) }
    }

    @MainActor func take(_ found: PageContentLoader.Found) {
        switch found {
        case .letGo: return
        case .nothing:
            content = .missing
            lay(.missing)
            strip?.looksDifferent()
            return
        case .writing(let text): content = .writing(text)
        case .picture(let image, let moving, _): content = .picture(image, moving: moving)
        }
        if isInDisplayState || isVisible { putOn() } else { resized() }
    }

    @MainActor func reloadCurrentImage() async -> Bool {
        stopLoading()
        loader.forget()
        takeOff()
        let number = loadNumber
        let again = Task { [weak self] in _ = await self?.loadPage(fresh: true) }
        load = again
        await again.value
        if number == loadNumber { load = nil }
        return hasContent
    }

    var honbakoIsImageReady: Bool {
        MainActor.assumeIsolated { picture.still != nil && picture.alpha > 0.99 && !isFading && edges?.isReady != false }
    }

    @MainActor func putOn() {
        switch content {
        case .nothing, .missing: return
        case .picture(let image, let moving):
            if picture.still !== image { picture.show(image, moving: moving) }
            if writes { writing.alpha = 0 }
        case .writing(let text):
            writing.show(text)
            measureWriting()
            picture.alpha = 0
        }
        lay(.gone)
        resized()
        fadeIn(image == nil ? writing : picture)
    }

    @MainActor private func fadeIn(_ node: ASDisplayNode) {
        fadeNumber += 1
        let number = fadeNumber
        let isThere: @MainActor () -> Void = { [weak self] in
            guard let self, number == fadeNumber else { return }
            isFading = false
            updateCoach()
            strip?.looksDifferent()
        }
        if node.alpha >= 0.99 { return isThere() }
        guard node.isNodeLoaded, view.window != nil, !UIAccessibility.isReduceMotionEnabled else {
            node.alpha = 1
            return isThere()
        }
        isFading = true
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            node.view.alpha = 1
        } completion: { _ in MainActor.assumeIsolated { isThere() } }
    }

    @MainActor private func takeOff() {
        fadeNumber += 1
        isFading = false
        content = .nothing
        picture.clear()
        picture.alpha = 0
        if writes { writing.alpha = 0 }
        guide?.update(image: nil)
        coach?.configure(page: nil)
    }

    @MainActor private func letGoOfContent() {
        stopLoading()
        guard hasContent else { return }
        takeOff()
        lay(.waiting)
        strip?.looksDifferent()
    }

    private func contentChanged() {
        if let image, image.size.width > 0 { ratio = image.size.height / image.size.width }
        onMain { $0.dress() }
    }

    override func didLoad() {
        super.didLoad()
        MainActor.assumeIsolated { build() }
    }

    @MainActor private func build() {
        let edges = HonbakoPageEdgeBackgroundView(), paper = HonbakoPageImageLoadingView()
        edges.onColorsChanged = { [weak self] in self?.strip?.looksDifferent() }
        view.insertSubview(edges, at: 0)
        view.addSubview(paper)
        (self.edges, self.paper) = (edges, paper)
        if let surface = picture.surface {
            let grain = ReaderPaperTextureView(), coach = HonbakoPageCoachingOverlayView()
            surface.contentMode = .scaleToFill
            [grain, coach].forEach(surface.addSubview)
            surface.accessibilityElements = [coach]
            (self.grain, self.coach) = (grain, coach)
        }
        showPaper()
        dress()
        configureGuide()
    }

    @MainActor private func dress() {
        edges?.update(image: image)
        guide?.update(image: stillImage)
        updateCoach()
    }

    private var stillImage: UIImage? { if case .picture(let image, nil) = content { image } else { nil } }

    @MainActor private func updateCoach() { coach?.configure(page: honbakoIsImageReady ? page : nil) }

    @MainActor private func lay(_ paper: Paper) {
        guard shownPaper != paper else { return }
        shownPaper = paper
        showPaper()
        placeLoadingSign()
    }

    @MainActor private func showPaper() {
        guard let paper else { return }
        switch shownPaper {
        case .waiting: paper.show()
        case .missing: paper.showFailure { [weak self] in Task { _ = await self?.reloadCurrentImage() } }
        case .gone: paper.hide()
        }
        view.bringSubviewToFront(paper)
    }

    @MainActor func placeLoadingSign() {
        guard shownPaper != .gone, isNodeLoaded, let paper, let screen = strip?.scrollView else { return }
        paper.updateContentViewport(view.convert(screen.bounds, from: screen))
    }

    func height(atWidth width: CGFloat) -> CGFloat { margins.now.contentWidth(in: width) * (ratio ?? Self.usualRatio) }

    override func calculateSizeThatFits(_ offered: CGSize) -> CGSize { fullWidthSize(in: offered) }

    @MainActor private func resized() {
        setNeedsLayout()
        strip?.mayHaveResized(self)
    }

    @MainActor private func measureWriting() {
        guard text != nil else { return }
        let width = margins.now.contentWidth(in: isNodeLoaded && bounds.width > 0 ? bounds.width : calculatedSize.width)
        guard let height = writing.height(atWidth: width) else { return }
        (writingWidth, ratio) = (width, height / width)
    }

    override func layout() {
        super.layout()
        let width = margins.now.contentWidth(in: bounds.width)
        let area = CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: width * (ratio ?? Self.usualRatio))
        picture.frame = area
        if writes { writing.frame = area }
        if Thread.isMainThread { MainActor.assumeIsolated { place(around: area) } }
    }

    @MainActor private func place(around area: CGRect) {
        guard isNodeLoaded else { return }
        edges?.frame = view.bounds
        edges?.layout(imageFrame: area)
        paper?.frame = view.bounds
        placeLoadingSign()
        if let surface = picture.surface {
            grain?.update(imageSize: picture.still?.size, in: surface.bounds, contentMode: .scaleToFill)
            guide?.updateImageFrame(surface.bounds)
            coach?.updateImageFrame(surface.bounds)
        }
        guard writes, text != nil, writingWidth != area.width else { return }
        Task { [weak self] in
            guard let self, writingWidth != area.width else { return }
            measureWriting()
            resized()
        }
    }

    @MainActor func configureJapaneseLearning(enabled: Bool, onSelect: HonbakoJapaneseSelectionHandler?) {
        guiding = (enabled, onSelect)
        configureGuide()
    }

    @MainActor func setJapaneseLearningVisible(_ visible: Bool) { guide?.setPageVisible(visible) }

    @MainActor private func configureGuide() {
        if guiding.isOn, guide == nil, let surface = picture.surface, let coach {
            let guide = HonbakoInlineJapaneseOverlayView()
            surface.insertSubview(guide, belowSubview: coach)
            surface.accessibilityElements = [guide, coach]
            guide.updateImageFrame(surface.bounds)
            self.guide = guide
        }
        guide?.configure(enabled: guiding.isOn, onSelect: guiding.select)
        guide?.update(image: stillImage)
    }
}
