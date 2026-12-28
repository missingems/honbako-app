import UIKit

struct TypeStyle: Equatable, Sendable {
    var face = ReaderTextFont.serif
    var size: CGFloat = 16
    var leading: CGFloat = 6
    var afterParagraph: CGFloat = 12
    var sideMargin: CGFloat = 24
    var headMargin: CGFloat = 32

    func column(on page: CGSize) -> CGSize {
        CGSize(width: page.width - 2 * sideMargin, height: page.height - 2 * headMargin)
    }
}

extension NSAttributedString.Key {
    static let heading = NSAttributedString.Key("Honbako.heading")
    static let writtenLanguage = NSAttributedString.Key(kCTLanguageAttributeName as String)
}

struct Typesetter {
    typealias Look = [NSAttributedString.Key: Any]

    var style = TypeStyle()
    var ink = UIColor.label

    func set(_ markdown: String, in column: CGSize) -> NSAttributedString {
        let body = ReaderTextFont.font(for: style.face, size: style.size)
        guard let read = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full)) else {
            return NSAttributedString(string: markdown, attributes: look(of: [], body: body))
        }
        let galley = NSMutableAttributedString()
        var last: Look?
        func newLine() { if let last { galley.append(NSAttributedString(string: "\n", attributes: last)) } }

        var counted: Set<Int> = []
        for passage in Self.passages(of: read) {
            let plain = look(of: passage.intents, body: body)
            var begins = true
            for run in passage.runs {
                if let url = run.imageURL {
                    guard let picture = Self.picture(at: url, in: column) else { continue }
                    newLine()
                    let alone = Self.centred(plain)
                    galley.append(picture)
                    galley.addAttributes(alone, range: NSRange(location: galley.length - picture.length, length: picture.length))
                    (last, begins) = (alone, true)
                    continue
                }
                let words = String(read[run.range].characters)
                guard !words.isEmpty else { continue }
                if begins {
                    newLine()
                    if let item = Self.item(in: passage.intents), counted.insert(item.id).inserted {
                        galley.append(NSAttributedString(string: item.sign + "\t", attributes: plain))
                    }
                }
                let look = self.look(of: run, in: plain)
                galley.append(NSAttributedString(string: words, attributes: look))
                (last, begins) = (look, false)
            }
        }
        if galley.string.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) {
            galley.addAttribute(.writtenLanguage, value: "ja", range: NSRange(location: 0, length: galley.length))
        }
        return galley
    }

    private struct Passage {
        let id: Int?
        let intents: [PresentationIntent.IntentType]
        var runs: [AttributedString.Runs.Run]
    }

    private static func passages(of text: AttributedString) -> [Passage] {
        text.runs.reduce(into: []) { passages, run in
            let intents = run.presentationIntent?.components ?? []
            if let last = passages.last, last.id == intents.first?.identity {
                passages[passages.count - 1].runs.append(run)
            } else {
                passages.append(Passage(id: intents.first?.identity, intents: intents, runs: [run]))
            }
        }
    }

    private static func item(in intents: [PresentationIntent.IntentType]) -> (id: Int, sign: String)? {
        for (place, intent) in intents.enumerated() {
            guard case .listItem(let number) = intent.kind else { continue }
            let list = intents.dropFirst(place + 1).first?.kind
            return (intent.identity, list == .orderedList ? "\(number)." : "•")
        }
        return nil
    }

    private static let headings: [CGFloat] = [1.75, 1.5, 1.25, 1.15, 1.1, 1.05]

    private func look(of intents: [PresentationIntent.IntentType], body: UIFont) -> Look {
        let lines = NSMutableParagraphStyle()
        (lines.lineSpacing, lines.paragraphSpacing) = (style.leading, style.afterParagraph)
        var look: Look = [.font: body, .foregroundColor: ink]
        for intent in intents.reversed() {
            switch intent.kind {
            case .header(let level):
                let scale = Self.headings[min(max(level, 1), Self.headings.count) - 1]
                look[.font] = body.withSize(style.size * scale).with(.traitBold)
                look[.heading] = true
                (lines.paragraphSpacingBefore, lines.paragraphSpacing) = (style.afterParagraph, style.afterParagraph / 2)
            case .listItem:
                lines.firstLineHeadIndent = lines.headIndent
                lines.headIndent += style.size * 1.5
                lines.tabStops = [NSTextTab(textAlignment: .left, location: lines.headIndent)]
                lines.paragraphSpacing = style.afterParagraph / 3
            case .blockQuote:
                lines.setIn(by: style.size * 1.5)
                look[.foregroundColor] = UIColor.secondaryLabel
            case .codeBlock:
                lines.setIn(by: style.size * 0.75)
                lines.lineSpacing *= 0.75
                look[.font] = typewriter
                look[.foregroundColor] = UIColor.secondaryLabel
            default: break
            }
        }
        look[.paragraphStyle] = lines
        return look
    }

    private var typewriter: UIFont { .monospacedSystemFont(ofSize: style.size * 0.9, weight: .regular) }

    private func look(of run: AttributedString.Runs.Run, in plain: Look) -> Look {
        var look = plain
        look[.link] = run.link
        guard let inline = run.inlinePresentationIntent else { return look }
        var traits: UIFontDescriptor.SymbolicTraits = []
        if inline.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
        if inline.contains(.emphasized) { traits.insert(.traitItalic) }
        look[.font] = (inline.contains(.code) ? typewriter : plain[.font] as? UIFont)?.with(traits)
        if inline.contains(.strikethrough) { look[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        return look
    }

    private static func centred(_ look: Look) -> Look {
        guard let lines = (look[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return look }
        lines.alignment = .center
        return look.merging([.paragraphStyle: lines]) { $1 }
    }

    private static func picture(at url: URL, in column: CGSize) -> NSAttributedString? {
        guard url.isFileURL, let image = UIImage(contentsOfFile: url.path), image.size.width > 0, image.size.height > 0 else { return nil }
        let room = CGSize(width: column.width > 50 ? column.width : 300, height: column.height > 50 ? column.height * 0.95 : 400)
        let scale = min(1, room.width / image.size.width, room.height / image.size.height)
        let picture = NSTextAttachment()
        picture.image = image
        picture.bounds.size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return NSAttributedString(attachment: picture)
    }
}

private extension UIFont {
    func with(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard !traits.isEmpty,
              let found = fontDescriptor.withSymbolicTraits(fontDescriptor.symbolicTraits.union(traits)) else { return self }
        return UIFont(descriptor: found, size: pointSize)
    }
}

private extension NSMutableParagraphStyle {
    func setIn(by points: CGFloat) {
        firstLineHeadIndent += points
        headIndent += points
    }
}
