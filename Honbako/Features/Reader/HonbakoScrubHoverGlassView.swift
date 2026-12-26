import UIKit

final class HonbakoScrubHoverGlassView: UIVisualEffectView {
    static let outset: CGFloat = 7
    private static let peakScale: CGFloat = 1.025

    init() {
        super.init(effect: nil)
        accessibilityIdentifier = "Honbako.Reader.ScrubPreview.Glass"
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        layer.cornerCurve = .continuous
        clipsToBounds = true
        updateMaterial()
        NotificationCenter.default.addObserver(self, selector: #selector(updateMaterial),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func fit(around printBounds: CGRect) {
        guard printBounds.width > 1, printBounds.height > 1 else {
            isHidden = true
            frame = .zero
            return
        }
        isHidden = false
        frame = printBounds.insetBy(dx: -Self.outset, dy: -Self.outset)
        layer.cornerRadius = HonbakoPreviewGeometry.radius(in: printBounds) + Self.outset
    }

    static func bounceAnimation() -> CAKeyframeAnimation {
        let wave = CAKeyframeAnimation(keyPath: "transform.scale")
        wave.values = [1, Self.peakScale, 0.995, 1]
        wave.keyTimes = [0, 0.32, 0.68, 1]
        wave.timingFunctions = [CAMediaTimingFunction(name: .easeOut),
            CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        wave.duration = 0.48
        return wave
    }

    static func maximumOutset(for printSize: CGSize) -> CGFloat {
        outset + ceil((max(printSize.width, printSize.height) + outset * 2) * (peakScale - 1) / 2)
    }

    @objc private func updateMaterial() {
        if UIAccessibility.isReduceTransparencyEnabled {
            effect = nil
            contentView.backgroundColor = .secondarySystemBackground
        } else {
            contentView.backgroundColor = .clear
            effect = HonbakoSystemLooks.glass(clear: true)
        }
    }
}
