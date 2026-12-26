import UIKit

final class HonbakoScrubberLensView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false; isAccessibilityElement = true; accessibilityTraits = .image
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }
}
