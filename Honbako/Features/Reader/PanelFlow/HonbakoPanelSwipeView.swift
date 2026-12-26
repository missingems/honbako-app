import UIKit

final class HonbakoPanelSwipeView: UIView {
    var onSwipe: ((UISwipeGestureRecognizer.Direction) -> Void)?
    var underneath: ((CGPoint) -> UIView?)?
    var isNeeded: () -> Bool = { true }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = false
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(swiped(_:)))
            swipe.direction = direction
            addGestureRecognizer(swipe)
        }
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    @objc private func swiped(_ swipe: UISwipeGestureRecognizer) { onSwipe?(swipe.direction) }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event), isNeeded() else { return false }
        var hit = underneath?(point)
        while let view = hit {
            if view.accessibilityIdentifier == "Honbako.Reader.Japanese.Overlay"
                || view.accessibilityIdentifier == HonbakoAdPageView.identifier { return false }
            hit = view.superview
        }
        return true
    }
}
