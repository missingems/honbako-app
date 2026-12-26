import UIKit

@MainActor
final class HonbakoStepScroll: NSObject {
    private(set) var owed: CGFloat = 0
    private weak var scroll: UIScrollView?
    private let range: () -> ClosedRange<CGFloat>
    private let rested: () -> Void
    private var speed: CGFloat = 0
    private var place: CGFloat = 0
    private var placed: CGFloat = 0
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private static let pace: CGFloat = 14

    init(range: @escaping () -> ClosedRange<CGFloat>, rested: @escaping () -> Void) {
        self.range = range
        self.rested = rested
    }

    func add(_ distance: CGFloat, in scroll: UIScrollView) {
        if link == nil || self.scroll !== scroll {
            stop()
            self.scroll = scroll
            scroll.setContentOffset(scroll.contentOffset, animated: false)
            place = scroll.contentOffset.y
            placed = place
            last = CACurrentMediaTime()
            let link = CADisplayLink.following(scroll, target: Target(self), selector: #selector(Target.tick(_:)))
            let maximum = Float(scroll.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maximum), maximum: maximum, preferred: maximum)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        let most = scroll.bounds.height * 2
        owed = min(max(owed + distance, -most), most)
    }

    func stop() {
        link?.invalidate()
        link = nil
        owed = 0
        speed = 0
    }

    fileprivate func tick(at time: CFTimeInterval) {
        guard let scroll, !scroll.isTracking else { return stop() }
        let elapsed = CGFloat(min(max(time - last, 0), 0.05))
        last = time
        place += scroll.contentOffset.y - placed
        let range = range()
        owed = min(max(owed, range.lowerBound - place), range.upperBound - place)
        let bend = -speed + Self.pace * owed, fade = exp(-Self.pace * elapsed)
        let left = (owed + bend * elapsed) * fade
        let next = place + owed - left
        speed = (speed + Self.pace * bend * elapsed) * fade
        owed = left
        place = min(max(next, range.lowerBound), range.upperBound)
        if place != next { (owed, speed) = (0, 0) }
        let rests = abs(owed) < 0.25 && abs(speed) < 5
        if rests { place += owed }
        scroll.setContentOffset(CGPoint(x: scroll.contentOffset.x, y: place), animated: false)
        placed = scroll.contentOffset.y
        guard rests, link != nil else { return }
        stop()
        rested()
    }

    private final class Target: NSObject {
        weak var owner: HonbakoStepScroll?
        init(_ owner: HonbakoStepScroll) { self.owner = owner }
        @objc func tick(_ link: CADisplayLink) {
            let time = link.targetTimestamp
            MainActor.assumeIsolated {
                guard let owner else { return link.invalidate() }
                owner.tick(at: time)
            }
        }
    }
}
