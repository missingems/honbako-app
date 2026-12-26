import UIKit

final class ReaderPaperTextureView: UIView {
    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        isOpaque = false
        isHidden = true
        registerForTraitChanges([UITraitDisplayScale.self]) { (paper: Self, _: UITraitCollection) in
            paper.backgroundColor = HonbakoPaperSurface.inkColor
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    func update(imageSize: CGSize?, in imageBounds: CGRect, contentMode: UIView.ContentMode) {
        if let imageSize, contentMode == .scaleAspectFit {
            frame = ReaderPageSizingGeometry.aspectFitFrame(imageSize: imageSize, in: imageBounds)
        } else {
            frame = imageBounds
        }
        isHidden = imageSize.map { $0.width <= 0 || $0.height <= 0 } ?? true
        if backgroundColor == nil { backgroundColor = HonbakoPaperSurface.inkColor }
    }
}
