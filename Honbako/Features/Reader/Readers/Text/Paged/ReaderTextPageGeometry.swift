import UIKit

struct ReaderTextPageGeometry: Equatable {
    static let spreadSpacing: CGFloat = 1

    let pageSize: CGSize
    let textInsets: UIEdgeInsets
    let spreadOuterInsets: UIEdgeInsets

    init(size: CGSize, safeAreaInsets: UIEdgeInsets, usesDoublePages: Bool, halves: Bool = false, style: TypeStyle) {
        let safeWidth = size.width - safeAreaInsets.left - safeAreaInsets.right
        pageSize = CGSize(
            width: !usesDoublePages ? safeWidth
                : halves ? max(0, size.width / 2 - max(safeAreaInsets.left, safeAreaInsets.right))
                : (safeWidth - Self.spreadSpacing) / 2,
            height: size.height - safeAreaInsets.top - safeAreaInsets.bottom - 2 * TextSheetView.numberLine
        )

        spreadOuterInsets = UIEdgeInsets(top: 0, left: safeAreaInsets.left, bottom: 0, right: safeAreaInsets.right)
        textInsets = UIEdgeInsets(
            top: safeAreaInsets.top + style.headMargin + TextSheetView.numberLine,
            left: (usesDoublePages ? 0 : safeAreaInsets.left) + style.sideMargin,
            bottom: safeAreaInsets.bottom + style.headMargin + TextSheetView.numberLine,
            right: (usesDoublePages ? 0 : safeAreaInsets.right) + style.sideMargin
        )
    }
}
