import Foundation

struct BookName {
    let volume, chapter: Numbers?
    let isChapter: Bool
    private let title: Substring

    var series: String {
        title.replacing("_", with: " ")
            .replacing(/\([^)]*\)|\[[^\]]*\]|\{[^}]*\}/, with: "")
            .replacing(/\b(?:omnibus edition|omnibus|uncensored)\b/.ignoresCase(), with: "")
            .replacing(/\s+/, with: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t-,"))
    }

    struct Numbers: Equatable {
        let text: String, isRange: Bool
        let first: Float?

        fileprivate init(_ first: String, to last: String?, isHalf: Bool) {
            let start = isHalf ? Self.plain(first) + ".5" : Self.plain(first)
            let end = isHalf ? nil : last.map(Self.plain)
            (text, isRange, self.first) = ([start, end].compactMap(\.self).joined(separator: "-"), end != nil, Float(start))
        }

        private static func plain(_ number: String) -> String {
            let bare = number.drop { $0 == "0" }
            return bare.first?.isNumber == true ? String(bare) : "0" + bare
        }
    }

    init(_ file: String) {
        let name = Self.withoutKind(file)
        let groups = Self.brackets(in: name)
        var marks = Mark.all(in: name, .volume)
        let taken = groups + marks.map(\.range)
        marks += [.chapter, .episode, .end].flatMap { Mark.all(in: name, $0) }
        marks += Mark.all(in: name, .bare).filter { bare in !taken.contains { $0.overlaps(bare.range) } }
        marks.sort { $0.range.lowerBound < $1.range.lowerBound }

        func first(_ kind: Mark.Kind) -> Numbers? { marks.first { $0.kind == kind }?.numbers }
        volume = first(.volume)
        chapter = first(.chapter) ?? first(.episode) ?? first(.bare)
        let chapters = marks.filter { $0.kind == .chapter }
        isChapter = chapters.contains { $0.numbers?.isRange == false } || (!chapters.isEmpty && volume == nil)

        let start = Self.start(of: name, after: groups)
        let end = marks.first { $0.range.lowerBound >= start }?.range.lowerBound
        title = end.map { name[start..<$0] } ?? ""
    }

    private static func withoutKind(_ file: String) -> String {
        guard let dot = file.lastIndex(of: "."), dot > file.startIndex else { return file }
        let kind = file[dot...].dropFirst()
        let isKind = kind.count <= 5 && kind.first?.isLetter == true && kind.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return isKind ? String(file[..<dot]) : file
    }

    private static func brackets(in name: String) -> [Range<String.Index>] {
        name.ranges(of: /\([^)]*\)|\[[^\]]*\]|\{[^}]*\}/)
    }

    private static func start(of name: String, after groups: [Range<String.Index>]) -> String.Index {
        groups.reduce(name.startIndex) { start, group in
            let isNext = group.lowerBound >= start && name[start..<group.lowerBound].allSatisfy { $0.isWhitespace || "_-".contains($0) }
            return isNext ? group.upperBound : start
        }
    }
}

private struct Mark {
    enum Kind: CaseIterable {
        case volume, chapter, episode
        case bare
        case end
    }

    let kind: Kind, range: Range<String.Index>, numbers: BookName.Numbers?

    static func all(in name: String, _ kind: Kind) -> [Mark] {
        let whole = NSRange(name.startIndex..., in: name)
        return (patterns[kind] ?? []).flatMap { $0.matches(in: name, range: whole) }.compactMap { found in
            func part(_ part: String) -> String? { Range(found.range(withName: part), in: name).map { String(name[$0]) } }
            return Range(found.range, in: name).map { range in
                Mark(kind: kind, range: range, numbers: part("first").map { .init($0, to: part("last"), isHalf: part("half") != nil) })
            }
        }
    }

    private static let patterns: [Kind: [NSRegularExpression]] = {
        let first = #"(?<first>\d+(?:\.\d+)?)"#, last = #"(?<last>\d+(?:\.\d+)?)"#
        let half = #"(?<half>b(?![\p{L}\d]))?"#, start = #"(?<![\p{L}\d])"#
        let written: [Kind: [String]] = [
            .volume: [
                start + #"(?:volume|vol|tome|том)[\s._]*"# + first + #"(?:\s*-\s*(?:vol\.?|v)?\s*"# + last + ")?",
                start + "[vts]" + first + #"(?:\s*-\s*v?"# + last + #")?(?!\p{L})"#,
                #"第?\s*"# + first + #"\s*[巻卷册冊권]"#,
                #"(?:[巻卷]|시즌|เล่ม)\s*"# + first,
            ],
            .chapter: [
                "(?:" + start + #"(?:chapters?|chp|ch)[\s._]*|"# + start + #"c|#\s*)"# + first + half
                    + #"(?:\s*-\s*(?:chapter|chp|ch\.?|c)?\s*"# + last + ")?",
                #"第?\s*"# + first + #"\s*[話话回화]"#,
                #"(?:глава|ตอนที่)\s*"# + first,
            ],
            .episode: [start + #"episode[\s._]*"# + first],
            .bare: [#"(?<=[\s_\-])"# + first + half + "(?:-" + last + #")?(?=$|[\s_\-.,(\[{])"#],
            .end: [start + #"sp\s*\d"#, #"[(\[{]"#],
        ]
        return written.mapValues { $0.map { try! NSRegularExpression(pattern: $0, options: .caseInsensitive) } }
    }()
}
