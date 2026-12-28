import SwiftUI
import UIKit

@MainActor @Observable
final class GuidedPlace {
    enum Unit: String { case sentence, word }

    let unit: Unit
    var text: GuidedText?
    var sentence = 0
    var word = 0
    var isJapanese: Bool {
        guard let text, text.sentences.indices.contains(sentence) else { return false }
        return text.text.attribute(.writtenLanguage, at: text.sentences[sentence].range.location, effectiveRange: nil) != nil
    }
    var words: [NSRange] = []
    var isPlaying = false
    var leaps = 0

    var room = CGRect.zero
    var leading: CGFloat = 8

    init(_ unit: Unit) { self.unit = unit }
}

struct GuidedTextView: View {
    let place: GuidedPlace

    var body: some View {
        ZStack {
            if let text = place.text, !text.sentences.isEmpty, place.room.width > 0 {
                switch place.unit {
                case .sentence: GuidedSentences(place: place, text: text)
                case .word: GuidedWord(place: place, text: text)
                }
            }
        }
        .frame(width: place.room.width, height: place.room.height)
        .position(x: place.room.midX, y: place.room.midY)
        .typesettingLanguage(.init(languageCode: .japanese), isEnabled: place.isJapanese)
    }
}

private struct GuidedColumn: Layout {
    struct IsRead: LayoutValueKey { static let defaultValue = false }

    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil)
        let heights = subviews.map { $0.sizeThatFits(width).height }
        let read = subviews.firstIndex { $0[IsRead.self] } ?? 0
        var y = bounds.midY - heights.prefix(read).reduce(0) { $0 + $1 + spacing } - (heights.isEmpty ? 0 : heights[read] / 2)
        for (subview, height) in zip(subviews, heights) {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: width)
            y += height + spacing
        }
    }
}

private struct GuidedSentences: View {
    let place: GuidedPlace, text: GuidedText

    var body: some View {
        let near = max(0, place.sentence - 3)...min(text.sentences.count - 1, place.sentence + 4)
        let fade = min(40, place.room.height * 0.1)
        GuidedColumn(spacing: 26) {
            ForEach(Array(near), id: \.self) { index in
                let away = abs(index - place.sentence), isReady = index == place.sentence - 3 || index == place.sentence + 4
                GuidedPiece(text: text, index: index, room: CGSize(width: place.room.width, height: place.room.height - 2 * fade),
                            leading: place.leading)
                    .opacity(isReady ? 0 : away == 0 ? 1 : away == 1 ? 0.3 : 0.14)
                    .blur(radius: away == 0 ? 0 : away == 1 ? 0.8 : 2)
                    .transition(.identity)
                    .layoutValue(key: GuidedColumn.IsRead.self, value: away == 0)
            }
        }
        .frame(width: place.room.width, height: place.room.height)
        .id(place.leaps)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fade)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: fade)
            }
            .padding(.horizontal, -24)
        }
    }
}

private struct GuidedPiece: View {
    let text: GuidedText, index: Int, room: CGSize, leading: CGFloat

    var body: some View {
        let sentence = text.sentences[index]
        if sentence.kind == .picture, let picture = text.picture(in: sentence.range) {
            let scale = min(1, room.width / picture.size.width, room.height * 0.7 / picture.size.height)
            Image(uiImage: picture).resizable()
                .frame(width: picture.size.width * scale, height: picture.size.height * scale)
                .frame(maxWidth: .infinity)
        } else {
            let scale = text.scale(of: sentence.range, toFit: room, leading: leading)
            Text(text.shown(sentence.range, scale: scale))
                .lineSpacing(leading * scale)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct GuidedWord: View {
    let place: GuidedPlace, text: GuidedText

    private static let growth: CGFloat = 1.9

    var body: some View {
        let sentence = text.sentences[place.sentence]
        if sentence.kind == .picture {
            GuidedPiece(text: text, index: place.sentence, room: place.room.size, leading: place.leading)
        } else if place.words.indices.contains(place.word) {
            Text(text.shown(place.words[place.word], scale: Self.growth))
                .lineLimit(1)
                .minimumScaleFactor(0.25)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    let small = 0.62, below = CGSize(width: place.room.width, height: place.room.height * 0.34)
                    Text(text.shown(sentence.range, scale: text.scale(of: sentence.range, toFit: below, leading: place.leading, from: small),
                                    marking: place.words[place.word]))
                        .lineSpacing(place.leading * small)
                        .multilineTextAlignment(.center)
                        .frame(width: below.width, height: below.height, alignment: .top)
                        .opacity(place.isPlaying ? 0 : 1)
                        .blur(radius: place.isPlaying ? 4 : 0)
                }
        }
    }
}

extension GuidedText {
    func picture(in range: NSRange) -> UIImage? {
        var picture: UIImage?
        text.enumerateAttribute(.attachment, in: range) { value, _, stop in
            guard let found = (value as? NSTextAttachment)?.image else { return }
            (picture, stop.pointee) = (found, true)
        }
        return picture
    }

    func shown(_ range: NSRange, scale: CGFloat, marking: NSRange? = nil) -> AttributedString {
        var shown = AttributedString()
        text.enumerateAttributes(in: range) { look, run, _ in
            for piece in Self.split(run, around: marking) {
                var words = AttributedString(letters.substring(with: piece).replacingOccurrences(of: "\t", with: " "))
                if let font = look[.font] as? UIFont { words.swiftUI.font = Font(font.withSize(font.pointSize * scale)) }
                if let ink = look[.foregroundColor] as? UIColor {
                    let isMarked = marking.map { NSIntersectionRange($0, piece).length > 0 } ?? true
                    words.swiftUI.foregroundColor = Color(uiColor: ink).opacity(isMarked ? 1 : 0.35)
                }
                if look[.strikethroughStyle] != nil { words.swiftUI.strikethroughStyle = .single }
                shown += words
            }
        }
        return shown
    }

    private static func split(_ run: NSRange, around mark: NSRange?) -> [NSRange] {
        guard let mark, case let shared = NSIntersectionRange(run, mark), shared.length > 0 else { return [run] }
        return [NSRange(location: run.location, length: shared.location - run.location), shared,
                NSRange(location: NSMaxRange(shared), length: NSMaxRange(run) - NSMaxRange(shared))].filter { $0.length > 0 }
    }

    func scale(of range: NSRange, toFit room: CGSize, leading: CGFloat, from first: CGFloat = 1) -> CGFloat {
        var scale = first
        while scale > first * 0.35 {
            let sized = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
            let whole = NSRange(location: 0, length: sized.length), lines = NSMutableParagraphStyle()
            lines.lineSpacing = leading * scale
            sized.enumerateAttribute(.font, in: whole) { font, run, _ in
                guard let font = font as? UIFont else { return }
                sized.addAttribute(.font, value: font.withSize(font.pointSize * scale), range: run)
            }
            sized.addAttribute(.paragraphStyle, value: lines, range: whole)
            let height = sized.boundingRect(with: CGSize(width: room.width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
            if height <= room.height * 0.94 { break }
            scale *= 0.88
        }
        return scale
    }
}
