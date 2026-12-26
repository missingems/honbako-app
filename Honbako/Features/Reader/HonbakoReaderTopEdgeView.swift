import UIKit

final class HonbakoReaderTopEdgeView: UIView {
    static let fadeLength: CGFloat = 36
    static let tintOpacity: CGFloat = 0.32
    static let reducedTintOpacity: CGFloat = 0.86

    var color: UIColor = .white { didSet { updateAppearance() } }

    private(set) var coveredHeight: CGFloat = 0
    private(set) var isShown = true

    private let blurs = [UIVisualEffectView(effect: nil), UIVisualEffectView(effect: nil), UIVisualEffectView(effect: nil)]
    private let masks = [Fade(), Fade(), Fade()]
    private let tint = Fade()

    func layout(in container: CGRect, covering height: CGFloat) {
        coveredHeight = max(height, 0)
        let frame = CGRect(x: container.minX, y: container.minY, width: container.width,
                           height: coveredHeight > 0 ? coveredHeight + Self.fadeLength : 0)
        if self.frame != frame { self.frame = frame }
        setNeedsLayout()
        layoutIfNeeded()
    }

    func setShown(_ shown: Bool) {
        isShown = shown
        applyVisibility()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        for (blur, mask) in zip(blurs, masks) {
            blur.isUserInteractionEnabled = false
            blur.mask = mask
            addSubview(blur)
        }
        tint.isUserInteractionEnabled = false
        addSubview(tint)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _: UITraitCollection) in
            view.updateAppearance()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(reduceTransparencyChanged),
                                               name: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil)
        updateAppearance()
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    @objc private func reduceTransparencyChanged() { updateAppearance() }

    private var reducesTransparency: Bool { UIAccessibility.isReduceTransparencyEnabled }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = max(bounds.height, 1)
        let covered = min(max(coveredHeight / height, 0), 1)
        let reaches: [CGFloat] = [1, covered + (1 - covered) * 0.55, covered]
        for (index, (blur, mask)) in zip(blurs, masks).enumerated() {
            blur.frame = bounds
            mask.frame = blur.bounds
            let reach = max(reaches[index], 0.001)
            let solid = index == 0 ? covered * 0.5 : reach * 0.45
            mask.set(color: .black, opacity: 1, solid: solid, reach: reach)
        }
        tint.frame = bounds
        updateTint()
    }

    private func updateAppearance() {
        let base = color.resolvedColor(with: traitCollection)
        style = Self.isDark(base) ? .dark : .light
        updateTint()
        applyVisibility()
    }

    private var style: UIBlurEffect.Style = .light

    private func updateTint() {
        let height = max(bounds.height, 1)
        let covered = min(max(coveredHeight / height, 0), 1)
        let opacity = reducesTransparency ? Self.reducedTintOpacity : Self.tintOpacity
        tint.set(color: color.resolvedColor(with: traitCollection), opacity: opacity, solid: covered, reach: 1)
    }

    private func applyVisibility() {
        let blurred = isShown && !reducesTransparency
        for blur in blurs {
            blur.effect = blurred ? UIBlurEffect(style: style) : nil
        }
        tint.alpha = isShown ? 1 : 0
    }

    private static func isDark(_ color: UIColor) -> Bool {
        var red: CGFloat = 1, green: CGFloat = 1, blue: CGFloat = 1, alpha: CGFloat = 1
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return false }
        return 0.299 * red + 0.587 * green + 0.114 * blue < 0.5
    }

    final class Fade: UIView {
        override class var layerClass: AnyClass { CAGradientLayer.self }
        private var gradient: CAGradientLayer { layer as! CAGradientLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            (gradient.startPoint, gradient.endPoint) = (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1))
        }

        required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

        func set(color: UIColor, opacity: CGFloat, solid: CGFloat, reach: CGFloat) {
            let solid = min(max(solid, 0), 1), reach = min(max(reach, solid), 1)
            let steps = 6
            var colors: [CGColor] = [color.withAlphaComponent(opacity).cgColor]
            var locations: [NSNumber] = [0]
            for step in 0 ... steps {
                let t = CGFloat(step) / CGFloat(steps)
                let eased = 1 - t * t * (3 - 2 * t)
                colors.append(color.withAlphaComponent(opacity * eased).cgColor)
                locations.append(NSNumber(value: Double(solid + (reach - solid) * t)))
            }
            colors.append(color.withAlphaComponent(0).cgColor)
            locations.append(1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            gradient.colors = colors
            gradient.locations = locations
            CATransaction.commit()
        }
    }
}
