import UIKit

struct TextSheetDrawing: Equatable, @unchecked Sendable {
    let sheet: TextSheet
    let size: CGSize
    let insets: UIEdgeInsets
    let number: NSTextAlignment?
    let numberInk: UIColor
    let tint: UIColor
    let traits: UITraitCollection

    static let numberFont = UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    static func == (one: Self, other: Self) -> Bool {
        one.sheet.text === other.sheet.text && one.size == other.size && one.insets == other.insets && one.number == other.number
            && one.numberInk == other.numberInk && one.tint == other.tint
            && one.traits.userInterfaceStyle == other.traits.userInterfaceStyle
    }

    func draw() {
        traits.performAsCurrent {
            drawWords()
            drawNumber()
        }
    }

    private func drawWords() {
        let storage = NSTextStorage(attributedString: sheet.text)
        storage.enumerateAttribute(.link, in: NSRange(location: 0, length: storage.length)) { link, range, _ in
            guard link != nil else { return }
            storage.removeAttribute(.link, range: range)
            storage.addAttribute(.foregroundColor, value: tint, range: range)
        }
        let layout = NSLayoutManager(), column = NSTextContainer(size: CGSize(width: size.width - insets.left - insets.right,
                                                                             height: .greatestFiniteMagnitude))
        column.lineFragmentPadding = 0
        layout.addTextContainer(column)
        storage.addLayoutManager(layout)
        let glyphs = layout.glyphRange(for: column), corner = CGPoint(x: insets.left, y: insets.top)
        layout.drawBackground(forGlyphRange: glyphs, at: corner)
        layout.drawGlyphs(forGlyphRange: glyphs, at: corner)
    }

    private func drawNumber() {
        guard let number else { return }
        let place = TextSheetView.numberPlace(in: size, insets: insets)
        let label = NSAttributedString(string: sheet.numeral, attributes: [.font: Self.numberFont, .foregroundColor: numberInk])
        let wide = label.size(), pixel = 1 / max(1, traits.displayScale)
        func whole(_ length: CGFloat) -> CGFloat { (length / pixel).rounded(.up) * pixel }
        let x = number == .left ? place.minX : place.maxX - whole(wide.width)
        label.draw(at: CGPoint(x: x, y: ((place.midY - whole(wide.height) / 2) / pixel).rounded(.down) * pixel))
    }

    func print(on ground: UIColor, sheet: CGSize, pixels: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = pixels / sheet.width
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: sheet, format: format).image { context in
            traits.performAsCurrent { ground.setFill() }
            context.fill(CGRect(origin: .zero, size: sheet))
            context.cgContext.translateBy(x: (sheet.width - size.width) / 2, y: (sheet.height - size.height) / 2)
            draw()
        }
    }
}
