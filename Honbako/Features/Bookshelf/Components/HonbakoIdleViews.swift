import UIKit

@MainActor
final class HonbakoIdleViews<Content: UIView> {
    private var views: [Content] = []
    private let limit = 48

    func put(_ view: Content) {
        guard views.count < limit else { return }
        views.append(view)
    }

    func take() -> Content? {
        views.lastIndex { $0.superview == nil }.map { views.remove(at: $0) }
    }
}
