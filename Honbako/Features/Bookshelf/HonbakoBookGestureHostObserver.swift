import UIKit

final class HonbakoBookGestureHostObserver: UIView {
    var windowDidChange: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        windowDidChange?()
    }
}
