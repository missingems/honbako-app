import UIKit

@MainActor
enum HonbakoJapaneseAnnotationStyle {
    static func labelSize(
        for romaji: String,
        font: UIFont,
        direction: HonbakoJapaneseRegion.Direction,
        wordBox: CGRect
    ) -> CGSize {
        let measured = (romaji as NSString).size(withAttributes: [.font: font])
        guard direction == .vertical else {
            return CGSize(width: ceil(measured.width) + 2, height: ceil(font.lineHeight) + 2)
        }
        let width = ceil(min(measured.width, max(font.pointSize * 3, min(font.pointSize * 5, wordBox.height))))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping
        let rect = (romaji as NSString).boundingRect(
            with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font, .paragraphStyle: paragraph], context: nil)
        return CGSize(width: width + 2, height: ceil(rect.height) + 2)
    }
}
