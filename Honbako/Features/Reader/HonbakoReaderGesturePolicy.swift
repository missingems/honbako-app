import UIKit

@MainActor
enum HonbakoReaderGesturePolicy {
    static func reservePinches(in view: UIView) {
        for pan in (view.gestureRecognizers ?? []).compactMap({ $0 as? UIPanGestureRecognizer }) {
            pan.maximumNumberOfTouches = 1
        }
        view.subviews.forEach { reservePinches(in: $0) }
    }
}
