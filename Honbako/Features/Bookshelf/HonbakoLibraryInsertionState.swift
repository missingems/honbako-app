import Combine
import UIKit

@MainActor
final class HonbakoLibraryInsertionState: ObservableObject {
    private var anchors: [String: HonbakoBookSourceAnchor] = [:]
    private var browseAnchors: [String: HonbakoBookSourceAnchor]?

    var isBrowsingSource: Bool {
        get { browseAnchors != nil }
        set { browseAnchors = newValue ? browseAnchors ?? [:] : nil }
    }

    func register(_ anchor: HonbakoBookSourceAnchor, for bookID: String) {
        anchors[bookID] = anchor
    }

    func registerBrowse(_ anchor: HonbakoBookSourceAnchor, for bookID: String) {
        browseAnchors?[bookID] = anchor
    }

    private func destination(for bookID: String) -> UIView? {
        if let browseAnchors { return browseAnchors[bookID]?.view }
        return anchors[bookID]?.view
    }

    func frame(for bookID: String, in container: UIView) -> CGRect? {
        guard let view = destination(for: bookID), view.window != nil else { return nil }
        let frame = view.convert(view.bounds, to: container)
        guard frame.width > 1, frame.height > 1, frame.intersects(container.bounds) else { return nil }
        return frame
    }

    enum ReturnReveal: Equatable { case visible, revealed, unavailable }

    @discardableResult
    func revealForReturn(bookID: String) -> ReturnReveal {
        guard let view = destination(for: bookID), view.window != nil else {
            return isBrowsingSource ? .visible : .unavailable
        }
        var ancestor = view.superview
        while let candidate = ancestor {
            if let scroll = candidate as? UIScrollView {
                let rect = view.convert(view.bounds, to: scroll)
                let viewport = scroll.bounds.inset(by: scroll.adjustedContentInset)
                guard rect.width > 1, rect.height > 1 else { return .unavailable }
                if viewport.insetBy(dx: -0.5, dy: -0.5).contains(rect) { return .visible }
                scroll.scrollRectToVisible(rect, animated: false)
                scroll.layoutIfNeeded()
                return .revealed
            }
            ancestor = candidate.superview
        }
        return .visible
    }
}
