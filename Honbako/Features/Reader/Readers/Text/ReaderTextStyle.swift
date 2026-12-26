import MarkdownUI
import SwiftUI

struct ReaderTextStyle: Equatable {
    var typeface = ReaderTextFont.system
    var size: CGFloat = 18
    var leading: CGFloat = 8
    var margin: CGFloat = 16
    var ink: Color?

    @MainActor static var saved: Self {
        let defaults = UserDefaults.standard
        func points(_ key: String, or fallback: CGFloat) -> CGFloat {
            (defaults.object(forKey: key) as? Double).map { CGFloat($0) } ?? fallback
        }
        return Self(typeface: defaults.string(forKey: ReaderTextFont.userDefaultsKey) ?? ReaderTextFont.serif,
                    size: points("Reader.textFontSize", or: 18), leading: points("Reader.textLineSpacing", or: 8),
                    margin: points("Reader.textHorizontalPadding", or: 24),
                    ink: Color(uiColor: ReadingPaper.shownInk))
    }

    private var family: FontProperties.Family {
        if typeface == ReaderTextFont.system { return .system() }
        return typeface == ReaderTextFont.serif ? .system(.serif) : .custom(typeface)
    }

    var markdownTheme: Theme {
        let leading = leading
        return Theme.basic
            .text {
                FontFamily(family)
                FontSize(size)
                ForegroundColor(ink ?? .primary)
            }
            .paragraph { paragraph in
                paragraph.label.lineSpacing(leading).fixedSize(horizontal: false, vertical: true)
                    .markdownMargin(top: 0, bottom: 16)
            }
    }
}
