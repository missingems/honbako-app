import HonbakoKit
import SwiftUI
import UIKit

final class ReaderTextViewController: BaseObservingViewController, PageScreen, UIScrollViewDelegate {
    private struct Section {
        let chapter: HonbakoKit.Chapter
        let pages: [ChapterPage]
        let column: UIStackView
        let hosts: [WritingHost]
    }

    let pageList: ChapterPages
    weak var host: PageScreenHost?
    var readingMode: ReadingMode = .rtl

    private let scroll = UIScrollView()
    private lazy var steps = HonbakoStepScroll { [weak self] in self?.travelRange ?? 0...0 } rested: { [weak self] in
        self?.prepareVisibleBoundary()
    }
    private let content = UIStackView()
    private let previousBoundary = ReaderInfoPageView(.init(side: .previous))
    private let nextBoundary = ReaderInfoPageView(.init(side: .next))
    private var previous: HonbakoKit.Chapter?
    private var followingChapter: HonbakoKit.Chapter?
    private var sections: [Section] = []
    private var inlineBoundaries: [ReaderInfoPageView] = []
    private var activeChapter: HonbakoKit.Chapter?
    private var pageEstimate = 1
    private var place = 1
    private var reportedEstimate: Int?
    private var completed = false
    private var updatingContent = false
    private var opening: Task<Void, Never>?
    private var preparation: Task<Void, Never>?
    private var generation = 0

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga) {
        pageList = ChapterPages(source: source, manga: manga)
        super.init()
    }

    override func buildScreen() {
        scroll.frame = view.bounds
        scroll.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scroll.alwaysBounceVertical = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = self
        if #available(iOS 27.0, *) { scroll.topEdgeEffect.style = .soft }
        view.addSubview(scroll)

        content.axis = .vertical
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        ])
        addBoundary(previousBoundary)
        addBoundary(nextBoundary)
        previousBoundary.isHidden = true
        nextBoundary.isHidden = true
        applyTheme()
    }

    override func observe() {
        let keys = ["Reader.textFontFamily", "Reader.textFontSize", "Reader.textLineSpacing",
                    "Reader.textHorizontalPadding", ReadingPaper.setting]
        for key in keys {
            addObserver(forName: key) { [weak self] _ in self?.refreshStyle() }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let insets = view.safeAreaInsets
        guard scroll.contentInset != insets else { return }
        let oldOffset = scroll.contentOffset
        let oldTop = scroll.contentInset.top
        scroll.contentInset = insets
        scroll.verticalScrollIndicatorInsets = insets
        scroll.contentOffset = CGPoint(x: oldOffset.x, y: oldOffset.y + oldTop - insets.top)
    }

    func abandonOpening() {
        steps.stop()
        generation += 1
        opening?.cancel()
        preparation?.cancel()
        opening = nil
        preparation = nil
        pageList.stop()
    }

    func open(_ chapter: HonbakoKit.Chapter, at page: Int) {
        steps.stop()
        opening?.cancel()
        opening = Task { [weak self] in
            await self?.loadInitialChapter(chapter, restorePosition: page > 0)
        }
    }

    func loadInitialChapter(_ chapter: HonbakoKit.Chapter, restorePosition: Bool = true) async {
        generation += 1
        let request = generation
        preparation?.cancel()
        preparation = nil
        guard await pageList.open(chapter), !Task.isCancelled, request == generation else { return }
        let pages = pageList.pages
        let position = restorePosition ? await pageList.readingHeight(of: chapter) : nil
        guard !Task.isCancelled, request == generation else { return }
        loadViewIfNeeded()
        updatingContent = true
        defer { updatingContent = false }
        for section in sections {
            for host in section.hosts {
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
            }
            section.column.removeFromSuperview()
        }
        inlineBoundaries.forEach { $0.removeFromSuperview() }
        inlineBoundaries.removeAll()
        sections.removeAll()
        host?.take(.listed(pages))
        guard !pages.isEmpty, pages.allSatisfy(\.isWriting) else { return }

        let section = makeSection(chapter: chapter, pages: pages)
        sections = [section]
        content.insertArrangedSubview(section.column, at: 1)
        activeChapter = chapter
        completed = false
        reportedEstimate = nil
        previous = host?.neighbour(.previous, of: chapter)
        followingChapter = host?.neighbour(.next, of: chapter)
        updateOuterBoundaries()
        view.layoutIfNeeded()
        content.layoutIfNeeded()
        updateEstimate(section)
        let fraction = min(max(position ?? 0, 0), 1)
        scroll.contentOffset.y = top(of: section) + travel(in: section) * CGFloat(fraction)
        reportProgress(section)
    }

    private func makeSection(chapter: HonbakoKit.Chapter, pages: [ChapterPage]) -> Section {
        let column = UIStackView()
        column.axis = .vertical
        let style = ReaderTextStyle.saved
        let hosts = pages.map { page in
            let host = WritingHost(page, style: style)
            addChild(host)
            column.addArrangedSubview(host.view)
            host.didMove(toParent: self)
            return host
        }
        return Section(chapter: chapter, pages: pages, column: column, hosts: hosts)
    }

    private func applyTheme() {
        overrideUserInterfaceStyle = ReadingPaper.shownStyle
        scroll.backgroundColor = ReadingPaper.shownGround
        for boundary in [previousBoundary, nextBoundary] + inlineBoundaries { boundary.applyTextTheme() }
    }

    private func refreshStyle() {
        applyTheme()
        let style = ReaderTextStyle.saved
        for section in sections {
            section.hosts.forEach { $0.set(in: style) }
        }
        view.setNeedsLayout()
    }

    private func addBoundary(_ boundary: ReaderInfoPageView, at index: Int? = nil) {
        if let index { content.insertArrangedSubview(boundary, at: index) }
        else { content.addArrangedSubview(boundary) }
        let height = boundary.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        height.priority = .defaultHigh
        height.isActive = true
        boundary.applyTextTheme()
    }

    private func updateOuterBoundaries() {
        previousBoundary.isHidden = sections.isEmpty
        nextBoundary.isHidden = sections.isEmpty
        previousBoundary.crossing = .init(side: .previous, from: sections.first?.chapter, to: previous)
        nextBoundary.crossing = .init(side: .next, from: sections.last?.chapter, to: followingChapter)
        previousBoundary.honbakoContinue = previous.map { _ in { [weak self] in self?.prepareNeighbor(backward: true) } }
        nextBoundary.honbakoContinue = followingChapter.map { _ in { [weak self] in self?.prepareNeighbor(backward: false) } }
    }

    private var activeSection: Section? { sections.first { $0.chapter == activeChapter } }
    private func top(of section: Section) -> CGFloat { section.column.frame.minY - scroll.contentInset.top }
    private func travel(in section: Section) -> CGFloat { max(0, section.column.bounds.height - scroll.bounds.height) }

    private func updateEstimate(_ section: Section) {
        pageEstimate = max(1, Int(ceil(section.column.bounds.height / max(1, scroll.bounds.height))))
        if reportedEstimate != pageEstimate, let first = section.pages.first {
            reportedEstimate = pageEstimate
            host?.take(.listed(Array(repeating: first, count: pageEstimate)))
        }
    }

    private func reportProgress(_ section: Section) {
        let offset = scroll.contentOffset.y - top(of: section)
        let fraction = min(max(offset / max(1, travel(in: section)), 0), 1)
        place = min(pageEstimate, Int(fraction * CGFloat(pageEstimate)) + 1)
        host?.take(.showing(place...place, height: Double(fraction)))
        if !completed, offset + scroll.bounds.height >= section.column.bounds.height - 50 {
            completed = true
            host?.take(.finished)
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !updatingContent, let first = sections.first else { return }
        let midpoint = scroll.contentOffset.y + scroll.bounds.height / 2
        let visible = sections.last { $0.column.frame.minY <= midpoint } ?? first
        if visible.chapter != activeChapter {
            activeChapter = visible.chapter
            completed = false
            reportedEstimate = nil
            host?.take(.entered(visible.chapter))
        }
        updateEstimate(visible)
        reportProgress(visible)
    }

    var pageInFocus: Int { place }
    var showsChapterEnd: Bool { false }
    var movesWithBars: Bool { true }

    func go(toPage page: Int) {
        guard let section = activeSection, travel(in: section) > 0 else { return }
        let fraction = min(max(CGFloat(page - 1) / CGFloat(max(1, pageEstimate - 1)), 0), 1)
        steps.stop()
        scroll.contentOffset.y = top(of: section) + travel(in: section) * fraction
    }

    func turn(left: Bool) { step(backward: left) }

    private func step(backward: Bool) {
        guard !sections.isEmpty else { return }
        let range = travelRange
        let offset = scroll.contentOffset.y + steps.owed
        if backward, offset <= range.lowerBound + 1 {
            prepareNeighbor(backward: true)
        } else if !backward, offset + scroll.bounds.height >= nextBoundary.frame.minY + 1 {
            prepareNeighbor(backward: false)
        }
        let delta = scroll.bounds.height * 2 / 3 * (backward ? -1 : 1)
        if UserDefaults.standard.bool(forKey: "Reader.animatePageTransitions") {
            steps.add(delta, in: scroll)
        } else {
            steps.stop()
            scroll.setContentOffset(CGPoint(x: 0, y: min(max(offset + delta, range.lowerBound), range.upperBound)), animated: false)
        }
    }

    private var travelRange: ClosedRange<CGFloat> {
        let start = -scroll.contentInset.top
        return start...max(start, scroll.contentSize.height - scroll.bounds.height + scroll.contentInset.bottom)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { steps.stop() }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate rollsOn: Bool) {
        if !rollsOn { prepareVisibleBoundary() }
        host?.take(.dragged)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { prepareVisibleBoundary() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { prepareVisibleBoundary() }

    private func prepareVisibleBoundary() {
        let midpoint = scroll.contentOffset.y + scroll.bounds.height / 2
        if midpoint <= previousBoundary.frame.midY { prepareNeighbor(backward: true) }
        else if midpoint >= nextBoundary.frame.midY { prepareNeighbor(backward: false) }
    }

    private func prepareNeighbor(backward: Bool) {
        guard preparation == nil, let destination = backward ? previous : followingChapter,
              !sections.contains(where: { $0.chapter == destination }) else { return }
        let request = generation
        preparation = Task { [weak self] in
            guard let self else { return }
            let pages = await pageList.prepare(destination)
            guard !Task.isCancelled, generation == request else { return }
            preparation = nil
            guard !pages.isEmpty else { return }
            guard pages.allSatisfy(\.isWriting) else {
                host?.take(.entered(destination))
                host?.take(.listed(pages))
                return
            }
            insertNeighbor(destination, pages: pages, backward: backward)
        }
    }

    private func insertNeighbor(_ chapter: HonbakoKit.Chapter, pages: [ChapterPage], backward: Bool) {
        guard let edge = backward ? sections.first : sections.last else { return }
        updatingContent = true
        defer { updatingContent = false }
        let oldHeight = content.bounds.height
        let offset = scroll.contentOffset.y
        let section = makeSection(chapter: chapter, pages: pages)
        let (earlier, later) = backward ? (chapter, edge.chapter) : (edge.chapter, chapter)
        let boundary = ReaderInfoPageView(.init(side: .next, from: earlier, to: later))
        inlineBoundaries.append(boundary)
        if backward {
            sections.insert(section, at: 0)
            content.insertArrangedSubview(section.column, at: 1)
            addBoundary(boundary, at: 2)
        } else {
            sections.append(section)
            addBoundary(boundary, at: content.arrangedSubviews.count - 1)
            content.insertArrangedSubview(section.column, at: content.arrangedSubviews.count - 1)
        }
        if backward { previous = host?.neighbour(.previous, of: chapter) }
        else { followingChapter = host?.neighbour(.next, of: chapter) }
        updateOuterBoundaries()
        view.layoutIfNeeded()
        content.layoutIfNeeded()
        if backward { scroll.contentOffset.y = offset + content.bounds.height - oldHeight }
    }
}

final class WritingHost: UIHostingController<AnyView> {
    let writing: String

    init(_ page: ChapterPage, style: ReaderTextStyle) {
        writing = page.writing().map(ReaderTextContents.plain) ?? ""
        super.init(rootView: AnyView(EmptyView()))
        (safeAreaRegions, sizingOptions) = ([], .intrinsicContentSize)
        view.backgroundColor = .clear
        set(in: style)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func set(in style: ReaderTextStyle) {
        rootView = AnyView(MarkdownView(writing, style: style).frame(maxWidth: .infinity, alignment: .leading))
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        view.invalidateIntrinsicContentSize()
    }
}

@MainActor
extension ChapterPages {
    func readingHeight(of chapter: HonbakoKit.Chapter) async -> Double? {
        if let heightLeft {
            self.heightLeft = nil
            return heightLeft
        }
        let id = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        return await LibraryDatabase.shared.container.offMain { $0.bookmark(of: id)?.scrollPosition?.doubleValue }
    }
}
