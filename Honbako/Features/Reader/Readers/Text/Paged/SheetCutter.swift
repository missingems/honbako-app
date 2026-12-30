import UIKit

struct TextSheet: @unchecked Sendable {
    let index: Int
    let text: NSAttributedString
    let range: NSRange

    var numeral: String { (index + 1).formatted(.number.grouping(.never)) }
}

struct SheetCutter {
    let column: CGSize
    var window = 1024

    func cut(_ text: NSAttributedString) -> [NSRange] {
        guard text.length > 0 else { return [] }
        let whole = NSRange(location: 0, length: text.length)
        guard column.width.isFinite, column.height.isFinite, column.width > 50, column.height > 50 else { return [whole] }

        let press = Press(column: column), least = max(window, 256)
        var pages: [NSRange] = [], start = 0, reach = least
        while start < text.length, !Task.isCancelled {
            let offered = NSRange(location: start, length: min(reach, text.length - start))
            let taken = press.fit(text.attributedSubstring(from: offered))
            if taken >= offered.length, NSMaxRange(offered) < text.length {
                reach *= 2
                continue
            }
            let page = NSRange(location: start, length: ending(of: text, from: start, taking: taken) - start)
            pages.append(page)
            (start, reach) = (NSMaxRange(page), max(least, 2 * page.length))
        }
        return pages
    }

    private func ending(of text: NSAttributedString, from start: Int, taking taken: Int) -> Int {
        let words = text.string as NSString, end = start + taken
        if taken == 0 { return NSMaxRange(words.rangeOfComposedCharacterSequence(at: start)) }
        if end >= text.length { return text.length }
        let last = words.paragraphRange(for: NSRange(location: end - 1, length: 0))
        let isHeading = NSMaxRange(last) == end && text.attribute(.heading, at: last.location, effectiveRange: nil) != nil
        return isHeading && last.location > start ? last.location : end
    }

    private final class Press {
        private let storage = NSTextStorage()
        private let layout = NSLayoutManager()
        private let page: NSTextContainer

        init(column: CGSize) {
            page = NSTextContainer(size: column)
            page.lineFragmentPadding = 0
            layout.addTextContainer(page)
            storage.addLayoutManager(layout)
        }

        func fit(_ text: NSAttributedString) -> Int {
            storage.setAttributedString(text)
            return layout.characterRange(forGlyphRange: layout.glyphRange(for: page), actualGlyphRange: nil).length
        }
    }
}

extension Typesetter {
    func sheets(of markdown: String, on page: CGSize, window: Int = 1024, lengths: [Int]? = nil) -> [TextSheet] {
        let column = style.column(on: page)
        let text = set(markdown, in: column)
        let ranges = lengths.flatMap { Self.ranges($0, of: text.length) } ?? SheetCutter(column: column, window: window).cut(text)
        return ranges.enumerated().map { TextSheet(index: $0, text: text.attributedSubstring(from: $1), range: $1) }
    }

    private static func ranges(_ lengths: [Int], of whole: Int) -> [NSRange]? {
        guard lengths.allSatisfy({ $0 > 0 }), lengths.reduce(0, +) == whole else { return nil }
        var start = 0
        return lengths.map { length in
            defer { start += length }
            return NSRange(location: start, length: length)
        }
    }
}
