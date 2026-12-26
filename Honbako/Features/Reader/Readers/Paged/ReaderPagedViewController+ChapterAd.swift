import HonbakoKit
import UIKit

@MainActor
final class HonbakoPagedChapterAd {
    fileprivate var page: HonbakoAdPageView?
    fileprivate var covers: [(leaf: ReaderPageViewController, view: HonbakoAdCoverView)] = []
    fileprivate var surface: HonbakoAdSurfaceView?
    var isCrossing = false
    var isShowing: Bool { surface != nil }
    var isLaid: Bool { !covers.isEmpty }
}

final class HonbakoAdSurfaceView: UIView, UIGestureRecognizerDelegate {
    var onTurn: ((UISwipeGestureRecognizer.Direction) -> Void)?
    var onTap: (() -> Void)?
    var onLayout: (() -> Void)?
    weak var card: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = HonbakoAdPageView.identifier
        accessibilityViewIsModal = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            addGestureRecognizer(swipe)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) { onTurn?(swipe.direction) }
    @objc private func tapped() { onTap?() }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var hit = touch.view
        while let view = hit, view !== self {
            if view is UIControl || view === card { return false }
            hit = view.superview
        }
        return true
    }
}

extension ReaderPagedViewController {
    func honbakoPrepareChapterAd() {
        guard !chapterAd.isShowing, !chapterAd.isCrossing else { return }
        let leaves = graph.nextPreviews.map(\.leaf)
        guard let ending = graph.chapter, let first = leaves.first, !first.isWideImage, readingMode != .vertical,
              let page = HonbakoChapterAds.shared.page(ending: Self.adTitle(of: ending)) else {
            return honbakoRemoveChapterAd()
        }
        guard chapterAd.page !== page || !chapterAd.covers.map(\.leaf).elementsEqual(leaves, by: ===) else {
            return honbakoLayChapterAdAgain()
        }
        honbakoRemoveChapterAd()
        chapterAd.page = page
        for leaf in leaves {
            let cover = HonbakoAdCoverView(page: leaf === first ? page : nil) { [weak self, weak leaf] in
                self?.adInsets(for: leaf) ?? .zero
            }
            cover.frame = leaf.view.bounds
            leaf.view.addSubview(cover)
            cover.layoutIfNeeded()
            chapterAd.covers.append((leaf, cover))
        }
    }

    func honbakoLayChapterAdAgain() {
        for cover in chapterAd.covers.map(\.view) where cover.window != nil || !chapterAd.isShowing {
            cover.setNeedsLayout()
            cover.layoutIfNeeded()
        }
        chapterAd.surface?.setNeedsLayout()
    }

    private static func adTitle(of chapter: HonbakoKit.Chapter) -> String {
        guard let number = chapter.chapterNumber else { return String(localized: "Chapter End") }
        return String(localized: "Chapter \(String(format: "%g", Double(number))) End")
    }

    private func adInsets(for leaf: ReaderPageViewController?) -> UIEdgeInsets {
        var insets = view.safeAreaInsets
        guard pairsPages else { return insets }
        if readingMode == .rtl { insets.left = 0 } else { insets.right = 0 }
        return insets
    }

    func honbakoShowChapterAd() -> Bool {
        chapterAd.isCrossing = false
        guard let page = chapterAd.page, let cover = chapterAd.covers.first?.view, cover.window != nil,
              page.isDescendant(of: cover) else {
            honbakoRemoveChapterAd()
            HonbakoChapterAds.shared.chapterEnded()
            return false
        }
        let surface = HonbakoAdSurfaceView(frame: view.bounds)
        surface.card = page.card
        surface.onTap = { [weak self] in self?.honbakoLeaveChapterAd(forward: true) }
        surface.onTurn = { [weak self] direction in
            guard let self else { return }
            let forward: Bool? = switch direction {
            case .left: readingMode != .rtl
            case .right: readingMode == .rtl
            default: nil
            }
            if let forward { honbakoLeaveChapterAd(forward: forward) }
        }
        page.onContinue = { [weak self] in self?.honbakoLeaveChapterAd(forward: true) }
        surface.onLayout = { [weak self, weak surface, weak page, weak cover] in
            guard let self, let surface, let page, let cover, page.superview === surface else { return }
            let sheet = cover.convert(cover.bounds, to: surface)
            page.lay(in: sheet, insets: adInsets(for: nil))
        }
        view.addSubview(surface)
        surface.addSubview(page)
        chapterAd.surface = surface
        surface.setNeedsLayout()
        surface.layoutIfNeeded()
        updateCanvasEdges()
        HonbakoChapterAds.shared.shown(page)
        UIAccessibility.post(notification: .screenChanged, argument: page)
        return true
    }

    func honbakoLeaveChapterAd(forward: Bool) {
        guard chapterAd.isShowing else { return }
        guard forward else {
            honbakoRemoveChapterAd()
            if readingMode == .rtl { turn(left: false) } else { turn(left: true) }
            return
        }
        let covers = chapterAd.covers.map(\.view), surface = chapterAd.surface
        chapterAd.covers = []
        chapterAd.page = nil
        chapterAd.surface = nil
        surface?.isUserInteractionEnabled = false
        updateCanvasEdges()
        let margins = canvasEdges.alpha
        canvasEdges.alpha = 0
        let shift: CGFloat = reduceMotionEnabled() ? 0 : readingMode == .rtl ? 28 : -28
        UIView.animate(withDuration: 0.28, delay: 0, options: [.curveEaseInOut]) {
            covers.forEach { $0.alpha = 0 }
            self.canvasEdges.alpha = margins
            surface?.alpha = 0
            surface?.transform = CGAffineTransform(translationX: shift, y: 0)
        } completion: { _ in
            covers.forEach { $0.removeFromSuperview() }
            surface?.removeFromSuperview()
        }
        if let chapter { showChapterNote(for: chapter) }
        HonbakoChapterAds.shared.load()
        host?.take(.looksDifferent)
        host?.take(.uncovered)
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    func honbakoAdAccessChanged() {
        guard !HonbakoChapterAds.shared.isOn else { return }
        if chapterAd.isShowing { honbakoLeaveChapterAd(forward: true) } else { honbakoRemoveChapterAd() }
    }

    func honbakoRemoveChapterAd() {
        guard !chapterAd.isCrossing else { return }
        chapterAd.covers.forEach { $0.view.removeFromSuperview() }
        chapterAd.covers = []
        let wasShowing = chapterAd.isShowing
        chapterAd.surface?.removeFromSuperview()
        chapterAd.surface = nil
        chapterAd.page = nil
        if wasShowing { updateCanvasEdges() }
    }

    func honbakoChapterAdPagesChanged(to controllers: [UIViewController]) {
        guard chapterAd.isShowing, let covered = chapterAd.covers.first?.leaf else { return }
        let shown = controllers.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
        if !shown.contains(where: { $0 === covered }) { honbakoRemoveChapterAd() }
    }
}
