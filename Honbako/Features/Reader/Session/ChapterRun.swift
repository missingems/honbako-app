import HonbakoKit

struct ChapterRun {
    typealias Side = ReaderChapterCrossing.Side

    private(set) var all: [HonbakoKit.Chapter]
    private(set) var language: String?

    init(_ chapters: [HonbakoKit.Chapter], reading chapter: HonbakoKit.Chapter, preferring language: String?) {
        all = chapters
        self.language = language
        follow(chapter)
    }

    var listed: [HonbakoKit.Chapter] { HonbakoChapterLanguage.filter(all, language: language) }

    mutating func follow(_ chapter: HonbakoKit.Chapter) {
        language = HonbakoChapterLanguage.activeLanguage(chapters: all, currentChapter: chapter, preferred: language)
    }

    mutating func add(_ chapters: [HonbakoKit.Chapter], reading chapter: HonbakoKit.Chapter) {
        all = HonbakoChapterLanguage.merge(all, with: chapters)
        follow(chapter)
    }

    mutating func replace(with chapters: [HonbakoKit.Chapter], reading chapter: HonbakoKit.Chapter) {
        all = chapters
        follow(chapter)
    }

    mutating func choose(_ language: String?, from chapters: [HonbakoKit.Chapter]) {
        (all, self.language) = (chapters, language)
    }

    func endsBook(after chapter: HonbakoKit.Chapter) -> Bool {
        listed.first?.key == chapter.key
    }

    func neighbour(_ side: Side, of chapter: HonbakoKit.Chapter, skippingCopies skips: Bool,
                   where isReadable: (HonbakoKit.Chapter) -> Bool) -> (chapter: HonbakoKit.Chapter?, copies: [HonbakoKit.Chapter]) {
        let listed = listed
        guard let place = listed.firstIndex(where: { $0.key == chapter.key }) else { return (nil, []) }
        let ahead = (side == .next ? Array(listed[..<place].reversed()) : Array(listed[(place + 1)...])).filter(isReadable)
        guard skips || side == .previous else { return (ahead.first, []) }
        let copies = ahead.prefix { $0.isCopy(of: chapter) }
        let others = ahead.dropFirst(copies.count)
        guard let first = others.first else { return (nil, Array(copies)) }
        let team = Set(chapter.scanlators ?? [])
        let sameTeam = others.prefix { $0.isCopy(of: first) }.first { copy in
            let names = Set(copy.scanlators ?? [])
            return names.isEmpty && team.isEmpty || !names.isDisjoint(with: team)
        }
        return (sameTeam ?? first, Array(copies))
    }
}

private extension HonbakoKit.Chapter {
    func isCopy(of other: HonbakoKit.Chapter) -> Bool {
        guard chapterNumber == other.chapterNumber, volumeNumber == other.volumeNumber else { return false }
        return chapterNumber != nil || volumeNumber != nil || title == other.title
    }
}
