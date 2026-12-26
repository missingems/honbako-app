import CoreData
import Foundation
import HonbakoKit

struct StoredBook {
    let id: MangaIdentifier, context: NSManagedObjectContext

    struct View {
        let order: ChapterOrder, language: String?, groups: [String]

        init(_ row: SeriesRow?) {
            (order, language, groups) = (ChapterOrder(saved: row?.chapterFlags ?? 0), row?.langFilter, row?.scanlatorFilter ?? [])
        }

        var chapters: NSPredicate {
            var which = NSPredicate(value: true)
            if let language { which = which && NSPredicate(format: "lang == %@", language) }
            if !groups.isEmpty {
                let chosen = NSPredicate(format: "scanlator IN %@", groups)
                which = which && (groups.contains("") ? .any([chosen, NSPredicate(format: "scanlator == nil")]) : chosen)
            }
            return which
        }
    }

    var row: SeriesRow? {
        let copies = context.all(SeriesRow.self, .book(id))
        return copies.first { copies.count == 1 || $0.libraryObject != nil } ?? copies.first
    }

    var isStored: Bool { context.has(SeriesRow.self, .book(id)) }
    var view: View { View(row) }

    func store(_ book: HonbakoKit.Manga) -> SeriesRow {
        let row = context.new(SeriesRow.self)
        row.take(book)
        return row
    }

    func mergeCopies() {
        CloudDataDeduplicator.merge(context.all(SeriesRow.self, .book(id)), context: context, stableKey: LibraryDatabase.shared.stableKey(in: context))
        let keys = context.column("id", of: ChapterRow.self, .of(id))
        if Set(keys).count < keys.count { _ = singleChapters() }
    }

    private var itsPlace: NSPredicate { NSPredicate(format: "manga.sourceId == %@ AND manga.id == %@", id.sourceKey, id.mangaKey) }

    var place: ShelfRow? { context.all(ShelfRow.self, itsPlace).first }
    var isOnShelf: Bool { context.has(ShelfRow.self, itsPlace) }

    func shelve(_ book: HonbakoKit.Manga, with chapters: [HonbakoKit.Chapter]) {
        mergeCopies()
        let row = self.row ?? store(book)
        let place = row.libraryObject ?? context.new(ShelfRow.self)
        (place.manga, place.lastChapter) = (row, chapters.compactMap(\.dateUploaded).max())
        keepChapters(chapters)
        tieBookmarks()
    }

    var chapters: [ChapterRow] { context.all(ChapterRow.self, .of(id), by: "sourceOrder") }

    private func singleChapters() -> [ChapterRow] {
        let rows = chapters, copies = Dictionary(grouping: rows, by: \.id).values.filter { $0.count > 1 }
        if copies.isEmpty { return rows }
        let stableKey = LibraryDatabase.shared.stableKey(in: context)
        for same in copies { CloudDataDeduplicator.merge(same, context: context, stableKey: stableKey) }
        return rows.filter { !$0.isDeleted }
    }

    @discardableResult
    func add(_ chapter: HonbakoKit.Chapter, at order: Int, to book: SeriesRow) -> ChapterRow {
        let row = context.new(ChapterRow.self)
        row.take(chapter, of: id, at: order)
        (row.manga, row.history) = (book, context.bookmark(of: row.identifier))
        return row
    }

    @discardableResult
    func keepChapters(_ answer: [HonbakoKit.Chapter]) -> [ChapterRow] {
        guard let book = row else { return [] }
        let stored = singleChapters()
        var left = Dictionary(stored.map { ($0.id, $0) }) { first, _ in first }
        var added: [ChapterRow] = []
        lazy var bookmarks = newestBookmarks
        for (order, chapter) in HonbakoChapterLanguage.retainingOtherLanguages(existing: stored.map { $0.asGiven() }, fetched: answer)
            .enumerated() {
            var row = left.removeValue(forKey: chapter.key)
            if let old = row, old.locked, !chapter.locked {
                context.delete(old)
                row = nil
            }
            if row == nil {
                let new = context.new(ChapterRow.self)
                new.history = bookmarks[chapter.key]
                added.append(new)
                row = new
            }
            row?.take(chapter, of: id, at: order)
            row?.set(\.manga, book)
        }
        left.values.forEach(context.delete)
        return added
    }

    func count(isRead: Bool, in view: View) -> Int {
        let which = isRead ? "history.completed == YES" : "locked == NO AND (history == nil OR history.completed == NO OR history.completed == nil)"
        return context.count(ChapterRow.self, .of(id) && NSPredicate(format: which) && view.chapters)
    }

    func announce(_ chapter: ChapterRow) {
        let its = ChapterIdentifier(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: chapter.id)
        if context.has(NewChapterRow.self, .of(its)) { return }
        let row = context.new(NewChapterRow.self)
        (row.sourceId, row.mangaId, row.chapterId) = its.parts
        (row.date, row.viewed, row.chapter) = (Date(), false, chapter)
    }

    var links: [LinkRow] { context.all(LinkRow.self, .of(id)) }

    func link(to server: String) -> LinkRow? { links.first { $0.trackerId == server } }

    func link(_ link: String, to server: String, title: String?) {
        let row = context.new(LinkRow.self)
        (row.trackerId, row.id, row.title) = (server, link, title)
        (row.sourceId, row.mangaId) = (id.sourceKey, id.mangaKey)
    }
}

extension NSManagedObjectContext {
    func book(_ id: MangaIdentifier) -> StoredBook { StoredBook(id: id, context: self) }

    func chapter(_ id: ChapterIdentifier) -> ChapterRow? {
        all(ChapterRow.self, .of(id.mangaIdentifier) && NSPredicate(format: "id == %@", id.chapterKey)).first
    }

    var shelf: [ShelfRow] { all(ShelfRow.self, NSPredicate(format: "manga != nil")) }

    func takeOffShelf(_ books: [MangaIdentifier]) {
        for some in books.chunked(into: 100) {
            for row in all(SeriesRow.self, .any(some.map { .book($0) })) {
                if row.fileInfo == nil { delete(row) } else { row.libraryObject.map(delete) }
            }
            let theirs = NSPredicate.any(some.map { .of($0) })
            all(ChapterRow.self, theirs && NSPredicate(format: "fileInfo == nil")).forEach(delete)
            all(LinkRow.self, theirs).forEach(delete)
        }
    }
}
