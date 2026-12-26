import HonbakoKit
@testable import Honbako

@MainActor
final class PageScreenTestHost: PageScreenHost {
    var barsHidden = true
    var isOpeningBook = false
    var chapters: [HonbakoKit.Chapter] = []
    var next: HonbakoKit.Chapter?
    var previous: HonbakoKit.Chapter?
    private(set) var nextSought = 0

    var shown: [ClosedRange<Int>] = []
    var heights: [Double?] = []
    var chapterShown: [String?] = []
    private(set) var entered: [HonbakoKit.Chapter] = []
    var lists: [[ChapterPage]] = []
    var finishes = 0, changes = 0, uncoverings = 0, touches = 0, turns = 0, drags = 0, indexes = 0
    var onTurn: (() -> Void)?
    var onEvent: ((PageEvent) -> Void)?

    var pages: [Int] { shown.map(\.lowerBound) }

    init(chapters: [HonbakoKit.Chapter] = [], next: HonbakoKit.Chapter? = nil, previous: HonbakoKit.Chapter? = nil) {
        (self.chapters, self.next, self.previous) = (chapters, next, previous)
    }

    func neighbour(_ side: ChapterRun.Side, of chapter: HonbakoKit.Chapter) -> HonbakoKit.Chapter? {
        if side == .next { nextSought += 1 }
        guard !chapters.isEmpty else { return side == .next ? next : previous }
        guard let place = chapters.firstIndex(where: { $0.id == chapter.id }) else { return nil }
        let beside = side == .next ? place + 1 : place - 1
        return chapters.indices.contains(beside) ? chapters[beside] : nil
    }

    func endsBook(after chapter: HonbakoKit.Chapter) -> Bool { neighbour(.next, of: chapter) == nil }

    func name(of chapter: HonbakoKit.Chapter) -> String {
        chapter.chapterNumber.map { String(localized: "Chapter \(String(format: "%g", Double($0)))") } ?? chapter.title ?? chapter.key
    }

    func take(_ event: PageEvent) {
        switch event {
        case .entered(let chapter): entered.append(chapter)
        case .listed(let pages): lists.append(pages)
        case .showing(let range, let height):
            shown.append(range)
            heights.append(height)
            chapterShown.append(entered.last?.key)
        case .showingIndex: indexes += 1
        case .finished: finishes += 1
        case .looksDifferent: changes += 1
        case .uncovered: uncoverings += 1
        case .touched: touches += 1
        case .turning:
            turns += 1
            onTurn?()
        case .dragged: drags += 1
        }
        onEvent?(event)
    }
}
