import UIKit

@MainActor
final class HonbakoPaperHaptics {
    private static let minimumTravel: CGFloat = 0.02
    private static let minimumGap: CFTimeInterval = 0.15

    private weak var view: UIView?
    private var generator: UIImpactFeedbackGenerator?
    private var active = false
    private var travel: CGFloat = 0
    private var location: CGPoint?
    private var lastTap: CFTimeInterval = 0

    init(inputMode: String = "page") {}

    func prepare(in view: UIView? = nil) {
        if let view, self.view !== view {
            self.view = view
            generator = UIImpactFeedbackGenerator(style: .light, view: view)
        }
        generator?.prepare()
    }

    func begin(distance: CGFloat, visible: Bool, location: CGPoint? = nil) {
        active = visible
        travel = 0
        self.location = location
    }

    func update(progress: CGFloat, velocity: CGFloat, location: CGPoint? = nil) {
        guard active, progress.isFinite else { return }
        travel = max(travel, min(1, abs(progress)))
        if let location { self.location = location }
    }

    func release(velocity: CGFloat, cancelled: Bool = false) {
        guard active else { return }
        active = false
        guard !cancelled, travel >= Self.minimumTravel,
              UIApplication.shared.applicationState == .active,
              let view, view.window != nil, let generator else { return }
        let now = CACurrentMediaTime()
        guard now - lastTap >= Self.minimumGap else { return }
        lastTap = now
        let point = location ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        generator.impactOccurred(intensity: 0.5, at: point)
    }

    func cancel() { active = false }

    func suspend() { active = false }
}
