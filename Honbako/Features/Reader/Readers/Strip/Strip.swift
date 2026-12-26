import Foundation
import HonbakoKit

struct Strip {
    enum Piece {
        case head
        case page(ChapterPage)
        case foot
    }

    struct Part {
        let chapter: HonbakoKit.Chapter
        var pieces: [Piece]

        init(_ chapter: HonbakoKit.Chapter, pages: [ChapterPage], head: Bool = true, foot: Bool = true) {
            self.chapter = chapter
            pieces = (head ? [.head] : []) + pages.map(Piece.page) + (foot ? [.foot] : [])
        }

        var pages: [ChapterPage] {
            pieces.compactMap { if case .page(let page) = $0 { page } else { nil } }
        }

        var lead: Int { if case .head = pieces.first { 1 } else { 0 } }
        var hasFoot: Bool { if case .foot = pieces.last { true } else { false } }
        var foot: Int { pieces.count - 1 }
    }

    static let most = 3

    private(set) var all: [Part] = []

    init(_ parts: [Part] = []) { all = parts }

    func place(of chapter: HonbakoKit.Chapter?) -> Int? { chapter.flatMap { sought in all.firstIndex { $0.chapter.id == sought.id } } }

    func part(of chapter: HonbakoKit.Chapter?) -> Part? { place(of: chapter).map { all[$0] } }

    func piece(at path: IndexPath) -> Piece? {
        guard all.indices.contains(path.section), all[path.section].pieces.indices.contains(path.item) else { return nil }
        return all[path.section].pieces[path.item]
    }

    func isPage(at path: IndexPath) -> Bool { if case .page? = piece(at: path) { true } else { false } }

    func path(ofPage page: Int, in chapter: HonbakoKit.Chapter?) -> IndexPath? {
        guard let place = place(of: chapter) else { return nil }
        let path = IndexPath(item: page - 1 + all[place].lead, section: place)
        return isPage(at: path) ? path : nil
    }

    func number(at path: IndexPath) -> Int? {
        piece(at: path).map { _ in path.item + 1 - all[path.section].lead }
    }

    func crossing(_ side: ChapterRun.Side, of place: Int, beside: (HonbakoKit.Chapter) -> HonbakoKit.Chapter?) -> ReaderChapterCrossing {
        let from = all[place].chapter, other = side == .next ? place + 1 : place - 1
        return ReaderChapterCrossing(side: side, from: from,
                                     to: all.indices.contains(other) ? all[other].chapter : beside(from))
    }

    mutating func extend(_ side: ChapterRun.Side, with chapter: HonbakoKit.Chapter, pages: [ChapterPage]) -> Int {
        let part = Part(chapter, pages: pages, head: side == .previous, foot: side == .next)
        let place = side == .next ? all.count : 0
        all.insert(part, at: place)
        return place
    }

    func surplus(after side: ChapterRun.Side, reading chapter: HonbakoKit.Chapter?) -> Int? {
        guard all.count > Self.most else { return nil }
        let place = side == .next ? 0 : all.count - 1
        return all[place].chapter.id == chapter?.id ? nil : place
    }

    mutating func remove(at place: Int) { all.remove(at: place) }

    mutating func replace(_ items: Range<Int>, of place: Int, with pages: some Sequence<ChapterPage>) {
        all[place].pieces.replaceSubrange(items, with: pages.map(Piece.page))
    }
}
