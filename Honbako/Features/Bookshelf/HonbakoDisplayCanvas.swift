import UIKit

enum HonbakoDisplayCanvas {
    static func usesReservedCanvas(in view: UIView) -> Bool {
        guard #available(iOS 27.1, *) else { return false }
        return !view.reservedRegions(kind: .division, options: .includeInactive).isEmpty
    }

    static func avoidsDisplayCutout(in view: UIView) -> Bool {
        view.traitCollection.userInterfaceIdiom == .phone && !usesReservedCanvas(in: view)
    }

    static func sideColumnEdge(in view: UIView) -> UIRectEdge? {
        guard #available(iOS 27.1, *), avoidsDisplayCutout(in: view) else { return nil }
        let rightToLeft = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
        switch view.traitCollection.verticalBarEdge {
            case .leading: return rightToLeft ? .right : .left
            case .trailing: return rightToLeft ? .left : .right
            default: return nil
        }
    }

    static func paperAvoidsDisplayCutout(in view: UIView) -> Bool {
        avoidsDisplayCutout(in: view) && sideColumnEdge(in: view) == nil
    }

    static func sideColumnInsets(in view: UIView) -> UIEdgeInsets? {
        guard let edge = sideColumnEdge(in: view) else { return nil }
        let window = view.window.flatMap { $0.isHidden ? nil : $0.safeAreaInsets } ?? .zero
        let own = view.safeAreaInsets
        return edge == .left
            ? UIEdgeInsets(top: 0, left: max(own.left, window.left), bottom: 0, right: 0)
            : UIEdgeInsets(top: 0, left: 0, bottom: 0, right: max(own.right, window.right))
    }
}
