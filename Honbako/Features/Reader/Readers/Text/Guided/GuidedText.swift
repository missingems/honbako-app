import NaturalLanguage
import UIKit

struct GuidedText: @unchecked Sendable {
    enum Kind { case words, picture }

    struct Sentence: Equatable, Sendable {
        let range: NSRange
        let kind: Kind
    }

    struct Part: Equatable, Sendable {
        let title: String
        let sentence: Int
    }

    let text: NSAttributedString
    let letters: NSString
    let sentences: [Sentence]
    let parts: [Part]

    static func make(_ writing: String, style: TypeStyle, ink: UIColor, column: CGSize) -> Self {
        let named = ReaderTextContents.decode(writing)?.filter { !$0.markdown.isEmpty }
        let setter = Typesetter(style: style, ink: ink)
        let whole = NSMutableAttributedString()
        var sentences: [Sentence] = [], parts: [Part] = []
        for part in named ?? [.init(title: "", markdown: writing)] {
            guard !Task.isCancelled else { break }
            let start = whole.length, set = setter.set(part.markdown, in: column)
            let cut = Self.cut(set.string).map { Sentence(range: NSRange(location: start + $0.range.location, length: $0.range.length), kind: $0.kind) }
            guard !cut.isEmpty else { continue }
            if named != nil { parts.append(Part(title: part.title, sentence: sentences.count)) }
            sentences += cut
            whole.append(set)
            whole.append(NSAttributedString(string: "\n"))
        }
        return Self(text: NSAttributedString(attributedString: whole), letters: whole.string as NSString, sentences: sentences, parts: parts)
    }

    private static let longest = (letters: 300, signs: 110)

    static func cut(_ bridged: String) -> [Sentence] {
        var text = bridged
        text.makeContiguousUTF8()
        let letters = text as NSString
        let tokens = NLTokenizer(unit: .sentence)
        tokens.string = text
        var found: [Sentence] = []
        text.enumerateSubstrings(in: text.startIndex..., options: [.byParagraphs, .substringNotRequired]) { _, paragraph, _, _ in
            if text[paragraph].contains("\u{FFFC}") {
                return found.append(Sentence(range: NSRange(paragraph, in: text), kind: .picture))
            }
            var pieces: [NSRange] = []
            tokens.enumerateTokens(in: paragraph) { range, _ in
                var piece = trimmed(NSRange(range.clamped(to: paragraph), in: text), in: letters)
                guard piece.length > 0 else { return true }
                if let last = pieces.last {
                    let kept = withoutOpening(last, in: letters)
                    if kept.length > 0, kept.length < last.length {
                        piece = NSRange(location: NSMaxRange(kept), length: NSMaxRange(piece) - NSMaxRange(kept))
                        pieces[pieces.count - 1] = trimmed(kept, in: letters)
                    }
                }
                if let last = pieces.last, !holdsWords(letters.substring(with: last)) || goesOn(letters.substring(with: last), in: letters.substring(with: piece)) {
                    pieces[pieces.count - 1] = last.union(piece)
                } else {
                    pieces.append(piece)
                }
                return true
            }
            found += pieces.flatMap { shortened($0, in: letters) }.map { Sentence(range: $0, kind: .words) }
        }
        return found
    }

    private static func holdsWords(_ text: String) -> Bool { text.unicodeScalars.contains { $0.properties.isAlphabetic } }

    private static func goesOn(_ last: String, in next: String) -> Bool {
        if next.unicodeScalars.first?.properties.isLowercase == true { return true }
        return last.last.map("」』".contains) == true && (next.hasPrefix("と") || next.hasPrefix("って"))
    }

    private static func withoutOpening(_ range: NSRange, in text: NSString) -> NSRange {
        var end = NSMaxRange(range)
        while end > range.location, let sign = Unicode.Scalar(text.character(at: end - 1)),
              [.openPunctuation, .initialPunctuation].contains(sign.properties.generalCategory) { end -= 1 }
        return NSRange(location: range.location, length: end - range.location)
    }

    private static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        var (start, end) = (range.location, NSMaxRange(range))
        func isWhite(_ place: Int) -> Bool {
            Unicode.Scalar(text.character(at: place)).map(CharacterSet.whitespacesAndNewlines.contains) ?? false
        }
        while start < end, isWhite(start) { start += 1 }
        while end > start, isWhite(end - 1) { end -= 1 }
        return NSRange(location: start, length: end - start)
    }

    private static let pauses = CharacterSet(charactersIn: ",;:—–、，；：")

    private static func shortened(_ sentence: NSRange, in text: NSString) -> [NSRange] {
        let most = isUnspaced(text.substring(with: sentence)) ? longest.signs : longest.letters
        var (rest, pieces) = (sentence, [NSRange]())
        while rest.length > most {
            let window = NSRange(location: rest.location + most / 3, length: most - most / 3)
            let pause = text.rangeOfCharacter(from: pauses, options: .backwards, range: window)
            let space = text.rangeOfCharacter(from: .whitespaces, options: .backwards, range: window)
            let end = pause.location != NSNotFound ? NSMaxRange(pause)
                : space.location != NSNotFound ? space.location
                : text.rangeOfComposedCharacterSequence(at: NSMaxRange(window)).location
            guard end > rest.location, end < NSMaxRange(rest) else { break }
            pieces.append(trimmed(NSRange(location: rest.location, length: end - rest.location), in: text))
            rest = trimmed(NSRange(location: end, length: NSMaxRange(rest) - end), in: text)
        }
        return pieces + (rest.length > 0 ? [rest] : [])
    }

    func words(of sentence: Int) -> [NSRange] {
        guard sentences.indices.contains(sentence) else { return [] }
        let range = sentences[sentence].range
        guard sentences[sentence].kind == .words else { return [range] }
        return Self.words(in: letters.substring(with: range))
            .map { NSRange(location: range.location + $0.location, length: $0.length) }
    }

    static func words(in sentence: String) -> [NSRange] {
        let letters = sentence as NSString
        var (words, place) = ([NSRange](), 0)
        while place < letters.length {
            let gap = letters.rangeOfCharacter(from: .whitespacesAndNewlines, range: NSRange(location: place, length: letters.length - place))
            let end = gap.location == NSNotFound ? letters.length : gap.location
            if end > place {
                let chunk = NSRange(location: place, length: end - place), written = letters.substring(with: chunk)
                words += isUnspaced(written)
                    ? unspaced(written).map { NSRange(location: place + $0.location, length: $0.length) } : [chunk]
            }
            place = gap.location == NSNotFound ? letters.length : NSMaxRange(gap)
        }
        return words
    }

    static func isUnspaced(_ text: String) -> Bool {
        text.unicodeScalars.contains {
            switch $0.value {
            case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: true
            default: false
            }
        }
    }

    private static func isHiragana(_ text: String) -> Bool { text.unicodeScalars.allSatisfy { (0x3040...0x309F).contains($0.value) } }

    private static func unspaced(_ chunk: String) -> [NSRange] {
        let letters = chunk as NSString
        let tokens = NLTokenizer(unit: .word)
        tokens.string = chunk
        var starts: [Int] = [], lastEnd = 0, opening = 0
        tokens.enumerateTokens(in: chunk.startIndex..<chunk.endIndex) { found, _ in
            let token = NSRange(found, in: chunk)
            let between = NSRange(location: lastEnd, length: token.location - lastEnd)
            opening = token.location
            while opening > between.location, let sign = Unicode.Scalar(letters.character(at: opening - 1)),
                  [.openPunctuation, .initialPunctuation].contains(sign.properties.generalCategory) { opening -= 1 }
            let follows = starts.last.map { between.length == 0 && token.location + token.length - $0 <= 7 } ?? false
            if !(follows && isHiragana(letters.substring(with: token))) { starts.append(starts.isEmpty ? 0 : opening) }
            lastEnd = NSMaxRange(token)
            return true
        }
        guard !starts.isEmpty else { return [NSRange(location: 0, length: letters.length)] }
        return starts.indices.map { index in
            let end = index + 1 < starts.count ? starts[index + 1] : letters.length
            return NSRange(location: starts[index], length: end - starts[index])
        }
    }

    static func weight(of word: String) -> Double {
        let ending = word.last { !"\"'”’»)]」』）】".contains($0) }
        let rest = ending.map { ".!?…。！？".contains($0) ? 1.1 : ",;:—–、，；：".contains($0) ? 0.5 : 0 } ?? 0
        return 1 + min(0.6, Double(max(0, word.count - 8)) * 0.08) + rest
    }

    func seconds(for range: NSRange, wordsPerMinute pace: Double) -> Double {
        Self.weight(of: letters.substring(with: range)) * 60 / max(1, pace)
    }

    func seconds(forSentence index: Int, wordsPerMinute pace: Double) -> Double {
        guard sentences.indices.contains(index), sentences[index].kind == .words else { return 4 }
        return max(1.1, words(of: index).reduce(0.35) { $0 + seconds(for: $1, wordsPerMinute: pace) })
    }

    func height(at character: Int) -> Double {
        guard let last = sentences.last?.range.location, last > 0 else { return 0 }
        return min(max(Double(character) / Double(last), 0), 1)
    }

    func sentence(at character: Int) -> Int {
        var (low, high) = (0, sentences.count)
        while low < high {
            let middle = (low + high) / 2
            if sentences[middle].range.location <= character { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }

    func character(atHeight height: Double) -> Int {
        guard height.isFinite, let last = sentences.last?.range.location else { return 0 }
        return Int((min(max(height, 0), 1) * Double(last)).rounded())
    }

    var pages: Int {
        let start = letters.substring(to: min(400, letters.length))
        return max(1, Int((Double(letters.length) / (Self.isUnspaced(start) ? 550 : 1300)).rounded(.up)))
    }
}
