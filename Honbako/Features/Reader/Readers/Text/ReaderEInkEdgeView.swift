import UIKit

final class ReaderEInkEdgeView: UIView {
    private let edges = (0..<4).map { _ in CAGradientLayer() }

    static let depth: CGFloat = 26

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
        let directions: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1)),
            (CGPoint(x: 0.5, y: 1), CGPoint(x: 0.5, y: 0)),
            (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)),
            (CGPoint(x: 1, y: 0.5), CGPoint(x: 0, y: 0.5)),
        ]
        for (layer, direction) in zip(edges, directions) {
            layer.startPoint = direction.0
            layer.endPoint = direction.1
            layer.locations = [0, 0.12, 0.45, 1]
            self.layer.addSublayer(layer)
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ReaderEInkEdgeView, _: UITraitCollection) in
            view.updateColors()
        }
        updateColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let depth = min(Self.depth, bounds.width / 4, bounds.height / 4)
        edges[0].frame = CGRect(x: 0, y: 0, width: bounds.width, height: depth)
        edges[1].frame = CGRect(x: 0, y: bounds.height - depth, width: bounds.width, height: depth)
        edges[2].frame = CGRect(x: 0, y: 0, width: depth, height: bounds.height)
        edges[3].frame = CGRect(x: bounds.width - depth, y: 0, width: depth, height: bounds.height)
        CATransaction.commit()
    }

    private func updateColors() {
        let dark = traitCollection.userInterfaceStyle == .dark
        let shade = dark ? UIColor(red: 0, green: 0.01, blue: 0.03, alpha: 1)
                         : UIColor(red: 0.16, green: 0.22, blue: 0.30, alpha: 1)
        let strength: CGFloat = dark ? 0.55 : 0.2
        let colors = [strength, strength * 0.55, strength * 0.15, 0].map { shade.withAlphaComponent($0).cgColor }
        for layer in edges { layer.colors = colors }
    }
}
