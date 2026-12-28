import UIKit

@MainActor
enum HonbakoJapaneseAnnotationStyle {
    static let outline: CGFloat = 1.5

    static func fonts(beside letter: CGFloat, compatibleWith traits: UITraitCollection) -> [UIFont] {
        let largest = min(18, max(11, (letter * 0.38).rounded()))
        return [largest, 11, 9.5, 8].filter { $0 <= largest }.reduce(into: [CGFloat]()) { if $0.last != $1 { $0.append($1) } }.map {
            UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: $0, weight: .semibold), compatibleWith: traits)
        }
    }

    static func labelSize(
        for romaji: String,
        font: UIFont,
        direction: HonbakoJapaneseRegion.Direction,
        wordBox: CGRect
    ) -> CGSize {
        let measured = (romaji as NSString).size(withAttributes: [.font: font])
        guard direction == .vertical else {
            return CGSize(width: ceil(measured.width) + outline * 2, height: ceil(font.lineHeight) + outline)
        }
        let width = ceil(min(measured.width, max(font.pointSize * 3, min(font.pointSize * 5, wordBox.height))))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping
        let rect = (romaji as NSString).boundingRect(
            with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph], context: nil)
        return CGSize(width: width + outline * 2, height: ceil(rect.height) + outline)
    }
}
