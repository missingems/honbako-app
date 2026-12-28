import UIKit

@MainActor
protocol HonbakoPageHand: AnyObject {
    var state: UIGestureRecognizer.State { get }
    func location(in view: UIView?) -> CGPoint
    func translation(in view: UIView?) -> CGPoint
    func velocity(in view: UIView?) -> CGPoint
}

extension UIPanGestureRecognizer: HonbakoPageHand {}

@MainActor
final class HonbakoWatchHand: HonbakoPageHand {
    private(set) var state: UIGestureRecognizer.State = .possible
    private var travel: CGFloat = 0, speed: CGFloat = 0
    private var startsAtRight = true
    private static let hold: CGFloat = 0.92

    func begin(speed: Double) {
        startsAtRight = speed < 0
        travel = 0
        self.speed = speed
        state = .began
    }

    func move(to travel: Double, speed: Double) {
        self.travel = travel
        self.speed = speed
        state = .changed
    }

    func end(at travel: Double, speed: Double) {
        self.travel = travel
        self.speed = speed
        state = .ended
    }

    func cancel() {
        speed = 0
        state = .cancelled
    }

    func location(in view: UIView?) -> CGPoint {
        guard let size = view?.bounds.size else { return .zero }
        let start = startsAtRight ? Self.hold : 1 - Self.hold
        return CGPoint(x: start * size.width + travel * distance(in: view), y: size.height * 0.6)
    }

    func translation(in view: UIView?) -> CGPoint { CGPoint(x: travel * distance(in: view), y: 0) }
    func velocity(in view: UIView?) -> CGPoint { CGPoint(x: speed * distance(in: view), y: 0) }

    private func distance(in view: UIView?) -> CGFloat { (view?.bounds.width ?? 0) * (2 * Self.hold - 1) }
}
