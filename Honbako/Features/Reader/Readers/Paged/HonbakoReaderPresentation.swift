import UIKit

struct HonbakoReaderPresentation {
    let pageSizing: ReaderPageSizing
    let usesDoublePages: Bool
    let usesCustomCurl: Bool

    static func resolve(viewport: CGSize, readingMode: ReadingMode, reduceMotion: Bool) -> Self {
        let landscape = viewport.width.isFinite && viewport.height.isFinite
            && viewport.width > 0 && viewport.height > 0 && viewport.width > viewport.height
        let horizontal = readingMode == .ltr || readingMode == .rtl
        return Self(pageSizing: .fit,
                    usesDoublePages: landscape && horizontal,
                    usesCustomCurl: landscape && horizontal && !reduceMotion)
    }

    static func contentFrame(in bounds: CGRect, safeAreaInsets: UIEdgeInsets, margin: CGFloat = 12,
                             avoidsDisplayCutout: Bool = false) -> CGRect {
        guard avoidsDisplayCutout else { return bounds }
        return bounds.inset(by: UIEdgeInsets(top: safeAreaInsets.top, left: safeAreaInsets.left,
            bottom: 0, right: safeAreaInsets.right))
    }
}
