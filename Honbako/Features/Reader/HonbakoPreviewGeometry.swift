import UIKit

enum HonbakoPreviewGeometry {
    static func radius(in bounds: CGRect) -> CGFloat {
        max(0, min(HonbakoScrubberMetrics.previewCornerRadius, min(bounds.width, bounds.height) / 2))
    }

    static func outerCorners(leaf: Int, count: Int) -> CACornerMask {
        guard count > 1 else {
            return [.layerMinXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        }
        return leaf == 0 ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
    }
}
