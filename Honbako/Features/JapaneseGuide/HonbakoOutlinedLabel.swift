import UIKit

final class HonbakoOutlinedLabel: UILabel {
    override func drawText(in rect: CGRect) {
        guard let text, !text.isEmpty, let font, let textColor, let context = UIGraphicsGetCurrentContext() else { return }
        let paragraph = NSMutableParagraphStyle()
        (paragraph.alignment, paragraph.lineBreakMode) = (textAlignment, lineBreakMode)
        let look: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph, .foregroundColor: textColor]
        let inside = rect.insetBy(dx: HonbakoJapaneseAnnotationStyle.outline, dy: 0), options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let height = (text as NSString).boundingRect(with: CGSize(width: inside.width, height: .greatestFiniteMagnitude),
                                                     options: options, attributes: look, context: nil).height
        let place = CGRect(x: inside.minX, y: rect.midY - height / 2, width: inside.width, height: height)
        var edge = look
        edge[.strokeWidth] = HonbakoJapaneseAnnotationStyle.outline * 2 / font.pointSize * 100
        edge[.strokeColor] = Self.edge(of: textColor)
        context.saveGState()
        context.setLineJoin(.round)
        (text as NSString).draw(with: place, options: options, attributes: edge, context: nil)
        context.restoreGState()
        (text as NSString).draw(with: place, options: options, attributes: look, context: nil)
    }

    static func edge(of color: UIColor) -> UIColor {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return 0.299 * red + 0.587 * green + 0.114 * blue < 0.5 ? .white : .black
    }
}
