import AsyncDisplayKit
import UIKit

extension StripViewController {
    func reachable(_ y: CGFloat) -> CGFloat { layout.plan.reachable(y, screen: scrollView.bounds.height) }

    func top(of path: IndexPath) -> CGFloat? { layout.plan.piece(at: path).map { reachable($0.top) } }

    private func jump(to y: CGFloat) { scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false) }

    func honbakoIsCanonicalPageVisible(_ page: Int) -> Bool {
        parts.path(ofPage: page, in: chapter).flatMap(layout.plan.frame(at:))?.intersects(scrollView.bounds) ?? false
    }

    func go(toPage page: Int) {
        guard let path = parts.path(ofPage: page, in: chapter) else { return }
        scrollView.layoutIfNeeded()
        guard let top = top(of: path) else { return }
        layout.unpin()
        stopMoving()
        jump(to: top)
        look()
    }

    func stopMoving() {
        journey += 1
        steps.stop()
        scrollView.setContentOffset(scrollView.contentOffset, animated: false)
    }

    func cameToRest() {
        isScrolling = false
        lookBeside()
    }

    var isAtRest: Bool {
        glides == 0 && steps.owed == 0 && !scrollView.isTracking && !scrollView.isDragging && !scrollView.isDecelerating
    }

    func honbakoAnimate(toCanonicalPage page: Int) async -> Bool {
        guard let path = parts.path(ofPage: page, in: chapter), let top = top(of: path) else { return false }
        let way = top - scrollView.contentOffset.y
        if abs(way) <= 1 { return honbakoIsCanonicalPageVisible(page) }

        layout.unpin()
        journey += 1
        let (this, reading) = (journey, chapter?.id)
        let isOn = { [weak self] in
            guard let self else { return false }
            return this == journey && chapter?.id == reading && !Task.isCancelled
        }
        host?.take(.turning)
        glides += 1
        defer { glides -= 1 }

        let screen = scrollView.bounds.height, glides = !UIAccessibility.isReduceMotionEnabled
        if !glides || abs(way) > screen * 1.5 {
            jump(to: glides ? landing(short: way > 0 ? -screen : screen, of: path) : top)
            await settle(path, while: isOn)
            guard isOn() else { return false }
        }
        if glides {
            guard await glide(to: path, while: isOn), isOn() else { return false }
        } else if let now = self.top(of: path) {
            jump(to: now)
        }
        cameToRest()
        return honbakoIsCanonicalPageVisible(page)
    }

    private func landing(short distance: CGFloat, of path: IndexPath) -> CGFloat {
        guard let page = layout.plan.piece(at: path) else { return scrollView.contentOffset.y }
        let pieces = layout.plan.chapters[path.section], half = scrollView.bounds.height / 2
        var y = reachable(page.top) + distance
        if let first = pieces.first { y = max(y, first.top - half + 1) }
        if let last = pieces.last { y = min(y, last.bottom - half - 1) }
        return reachable(y)
    }

    private func settle(_ path: IndexPath, while isOn: () -> Bool) async {
        let latest = ContinuousClock.now + .milliseconds(800)
        var (last, still) = (layout.plan.frame(at: path), 0)
        while still < 2 || !hasArrived(path), ContinuousClock.now < latest {
            try? await Task.sleep(for: .milliseconds(16))
            guard isOn() else { return }
            let now = layout.plan.frame(at: path)
            still = now == last ? still + 1 : 0
            last = now
        }
    }

    private func hasArrived(_ path: IndexPath) -> Bool {
        guard let cell = collectionNode.nodeForItem(at: path) as? StripPageCell else { return false }
        return cell.honbakoIsImageReady || cell.honbakoImageLoadFailed
    }

    private func glide(to path: IndexPath, while isOn: @escaping () -> Bool) async -> Bool {
        let start = CACurrentMediaTime(), from = scrollView.contentOffset.y
        return await FrameByFrame.run(in: view) { [weak self] time in
            guard let self, isOn(), !scrollView.isTracking, let end = top(of: path) else { return false }
            let part = min(1, max(0, (time - start) / 0.35))
            jump(to: from + (end - from) * part * part * (3 - 2 * part))
            return part < 1 ? nil : true
        }
    }

    func turn(left: Bool) {
        layout.unpin()
        journey += 1
        let step = scrollView.bounds.height * 2 / 3 * (left ? -1 : 1)
        if UserDefaults.standard.bool(forKey: "Reader.animatePageTransitions") {
            steps.add(step, in: scrollView)
        } else {
            steps.stop()
            jump(to: reachable(scrollView.contentOffset.y + step))
        }
    }

    func scrollViewWillBeginDragging(_: UIScrollView) {
        layout.unpin()
        journey += 1
        steps.stop()
        host?.take(.touched)
        host?.take(.turning)
        loadFullRange()
    }

    func scrollViewDidEndDragging(_: UIScrollView, willDecelerate rollsOn: Bool) {
        host?.take(.dragged)
        if !rollsOn { cameToRest() }
    }

    func scrollViewDidEndDecelerating(_: UIScrollView) { cameToRest() }

    func scrollViewDidEndScrollingAnimation(_: UIScrollView) { cameToRest() }
}

@MainActor
private final class FrameByFrame: NSObject {
    private let work: (CFTimeInterval) -> Bool?
    private var ended: CheckedContinuation<Bool, Never>?

    private init(_ work: @escaping (CFTimeInterval) -> Bool?) { self.work = work }

    static func run(in view: UIView, _ work: @escaping (CFTimeInterval) -> Bool?) async -> Bool {
        let frames = FrameByFrame(work)
        return await withCheckedContinuation { ended in
            frames.ended = ended
            let link = CADisplayLink.following(view, target: frames, selector: #selector(frame(_:)))
            let most = Float(view.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, most), maximum: most, preferred: most)
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        guard let end = work(link.targetTimestamp) else { return }
        link.invalidate()
        ended?.resume(returning: end)
        ended = nil
    }
}
