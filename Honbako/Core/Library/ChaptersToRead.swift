import Foundation
import HonbakoKit

struct ChaptersToRead: Sendable {
    let chapters: [HonbakoKit.Chapter], next: HonbakoKit.Chapter?

    static func of(_ book: MangaIdentifier, orElse known: [HonbakoKit.Chapter]? = nil) async -> Self {
        let (stored, order, places) = await LibraryDatabase.shared.container.offMain { context in
            let row = context.book(book)
            if row.isOnShelf {
                row.tieBookmarks()
                context.keep("tie bookmarks to their chapters")
            }
            return (row.chapters.map { $0.asOpened() }, row.view.order, row.newestBookmarks.mapValues(\.place))
        }
        let chapters = order.sorted(stored.isEmpty ? known ?? [] : stored)
        let next = next(in: order.isAscending ? chapters : chapters.reversed(), places: places, reopens: Choices.reopensFinishedChapter.value) {
            !$0.locked || OfflineShelf.device.has(.init(sourceKey: book.sourceKey, mangaKey: book.mangaKey, chapterKey: $0.key))
        }
        return Self(chapters: chapters, next: next)
    }

    static func next(in chapters: [HonbakoKit.Chapter], places: [String: ReadingPlace], reopens: Bool,
                     canOpen: (HonbakoKit.Chapter) -> Bool = { !$0.locked }) -> HonbakoKit.Chapter? {
        let isLeft = { (chapter: HonbakoKit.Chapter) in places[chapter.key]?.isFinished != true }
        let read = chapters.compactMap { chapter in
            places[chapter.key]?.at.flatMap { $0.timeIntervalSince1970 >= 0 && (reopens || isLeft(chapter)) ? (chapter, $0) : nil }
        }
        let last = read.reversed().sorted { $0.1 > $1.1 }.first { canOpen($0.0) }?.0
        return last ?? chapters.first { isLeft($0) && canOpen($0) }
    }
}

extension BookmarkRow {
    var place: ReadingPlace { ReadingPlace(page: Int(progress), isFinished: completed, at: dateRead) }
}
