import UIKit

final class ReaderBookSpineView: UIView {
    static let bindingLightingName = "honbako.reader.binding-lighting"

    static func updateBindingLighting(_ lighting: CALayer, in rect: CGRect, edge: BindingEdge) {
        let gradient: CAGradientLayer
        if let existing = lighting.sublayers?.first as? CAGradientLayer { gradient = existing }
        else {
            gradient = CAGradientLayer()
            gradient.colors = [UIColor.black.withAlphaComponent(0.24).cgColor,
                               UIColor.black.withAlphaComponent(0.10).cgColor,
                               UIColor.black.withAlphaComponent(0.025).cgColor, UIColor.clear.cgColor]
            gradient.locations = [0, 0.18, 0.58, 1]
            lighting.addSublayer(gradient)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lighting.frame = rect
        let width = min(72, rect.width * 0.16)
        gradient.frame = CGRect(x: edge == .left ? 0 : rect.width - width,
                                y: 0, width: width, height: rect.height)
        (gradient.startPoint, gradient.endPoint) = (CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5))
        gradient.transform = edge == .left ? CATransform3DIdentity : CATransform3DMakeScale(-1, 1, 1)
        CATransaction.commit()
    }

    static func receivingPaperPath(in rect: CGRect, paired: Bool) -> CGPath {
        guard paired else { return pagePath(in: rect) }
        let half = rect.width / 2
        let path = CGMutablePath()
        path.addPath(pagePath(in: CGRect(x: rect.minX, y: rect.minY, width: half, height: rect.height), bindingEdge: .right))
        path.addPath(pagePath(in: CGRect(x: rect.midX, y: rect.minY, width: half, height: rect.height), bindingEdge: .left))
        return path
    }

    static func removeBindingLighting(from layer: CALayer) {
        layer.sublayers?.filter { $0.name == bindingLightingName }.forEach { $0.removeFromSuperlayer() }
    }
    private let gutter = CAShapeLayer()
    private let paperEdges = CAShapeLayer()
    private var renderedSize: CGSize = .zero
    private var renderedScale: CGFloat = 0
    private var leafWidth: CGFloat?
    private var renderedLeafWidth: CGFloat?

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityIdentifier = "honbako.reader.spine"
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        isOpaque = false
        isHidden = true
        gutter.fillColor = UIColor(white: 0.15, alpha: 1).cgColor
        paperEdges.fillColor = nil
        paperEdges.strokeColor = UIColor(white: 0.96, alpha: 0.6).cgColor
        paperEdges.lineWidth = 0.65
        paperEdges.lineCap = .round
        layer.addSublayer(gutter)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = max(1, traitCollection.displayScale)
        guard renderedSize != bounds.size || renderedScale != scale || renderedLeafWidth != leafWidth else { return }
        renderedSize = bounds.size
        renderedScale = scale
        renderedLeafWidth = leafWidth
        let paths = Self.paths(in: bounds, leafWidth: leafWidth)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gutter.contentsScale = scale
        paperEdges.contentsScale = scale
        gutter.frame = bounds
        paperEdges.frame = bounds
        gutter.path = paths.gutter
        paperEdges.path = paths.edges
        CATransaction.commit()
    }

    func update(pageFrames: [CGRect], enabled: Bool) {
        guard enabled, let frame = Self.frame(between: pageFrames) else {
            if !isHidden { isHidden = true }
            if self.frame != .zero { self.frame = .zero }
            return
        }
        if isHidden { isHidden = false }
        let width = pageFrames.map(\.width).min()
        if leafWidth != width { leafWidth = width; setNeedsLayout() }
        if self.frame != frame { self.frame = frame }
        layoutIfNeeded()
    }

    static func frame(between pageFrames: [CGRect]) -> CGRect? {
        guard pageFrames.count == 2,
              pageFrames.allSatisfy({ !$0.isEmpty && !$0.isNull && !$0.isInfinite &&
                  [$0.minX, $0.minY, $0.width, $0.height].allSatisfy(\.isFinite) }) else { return nil }
        let pages = pageFrames.sorted { $0.midX < $1.midX }
        let top = max(pages[0].minY, pages[1].minY)
        let bottom = min(pages[0].maxY, pages[1].maxY)
        guard bottom > top else { return nil }
        let seam = (pages[0].maxX + pages[1].minX) / 2
        let width = 2 * bindingCurve(in: CGRect(x: 0, y: 0, width: min(pages[0].width, pages[1].width),
                                               height: bottom - top)).flare
        return CGRect(x: seam - width / 2, y: top, width: width, height: bottom - top)
    }

    static func paths(in rect: CGRect, leafWidth: CGFloat? = nil) -> (gutter: CGPath, edges: CGPath) {
        guard let leafWidth, leafWidth > 0, rect.width > 0, rect.height > 0 else {
            return (CGPath(rect: rect, transform: nil), CGMutablePath())
        }
        let paper = CGMutablePath()
        paper.addPath(pagePath(in: CGRect(x: rect.midX - leafWidth, y: rect.minY, width: leafWidth, height: rect.height),
                               bindingEdge: .right))
        paper.addPath(pagePath(in: CGRect(x: rect.midX, y: rect.minY, width: leafWidth, height: rect.height),
                               bindingEdge: .left))
        let gutter = CGPath(rect: rect, transform: nil).subtracting(paper)
        return (gutter, CGMutablePath())
    }
}
