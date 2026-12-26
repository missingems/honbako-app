import CoreData
import Foundation

extension NSManagedObjectContext {
    func bookmark(of chapter: ChapterIdentifier) -> BookmarkRow? {
        all(BookmarkRow.self, .of(chapter), by: "-dateRead").first
    }

    func openBookmark(_ chapter: ChapterIdentifier) -> BookmarkRow {
        if let row = bookmark(of: chapter) { return row }
        let row = new(BookmarkRow.self)
        (row.sourceId, row.mangaId, row.chapterId) = chapter.parts
        row.chapter = self.chapter(chapter)
        return row
    }

    func finish(_ chapters: [ChapterIdentifier], on day: Date) -> Bool {
        let open = chapters.map(openBookmark).filter { !$0.completed }
        for row in open { (row.completed, row.dateRead) = (true, day) }
        return !open.isEmpty
    }
}

extension BookmarkRow {
    func move(to page: Int, of pages: Int? = nil, at height: Double? = nil, isFinished: Bool? = nil, on day: Date = Date()) {
        (dateRead, progress) = (day, Int16(clamping: page))
        if let isFinished { completed = isFinished }
        if let pages { total = Int16(clamping: pages) }
        if let height { scrollPosition = NSNumber(value: height) }
    }

    func add(_ sitting: Sitting) {
        if (dateRead ?? .distantPast) == .distantPast { dateRead = sitting.end }
        guard let row = managedObjectContext?.new(SittingRow.self) else { return }
        (row.startDate, row.endDate, row.pagesRead, row.history) = (sitting.start, sitting.end, Int16(clamping: sitting.pages), self)
    }
}

struct Sitting: Sendable { let start, end: Date, pages: Int }

extension StoredBook {
    var bookmarks: [BookmarkRow] { context.all(BookmarkRow.self, .of(id), by: "-dateRead") }

    var newestBookmarks: [String: BookmarkRow] {
        Dictionary(bookmarks.map { ($0.chapterId, $0) }) { newest, _ in newest }
    }

    func wasRead(on day: Date = Date()) { place?.lastRead = day }

    func tieBookmarks() {
        let loose = context.all(BookmarkRow.self, .of(id) && NSPredicate(format: "chapter == nil"), by: "-dateRead")
        if loose.isEmpty { return }
        let named = NSPredicate(format: "id IN %@", Array(Set(loose.map(\.chapterId))))
        let chapters = Dictionary(context.all(ChapterRow.self, .of(id) && named).map { ($0.id, $0) }) { first, _ in first }
        for row in loose {
            if let chapter = chapters[row.chapterId], chapter.history == nil { row.chapter = chapter }
        }
    }

    var numberRead: Float? {
        let read = context.all(BookmarkRow.self, .of(id) && NSPredicate(format: "completed == YES AND chapter != nil")).compactMap(\.chapter)
        let (shown, other): (KeyPath<ChapterRow, Float?>, KeyPath<ChapterRow, Float?>)
        switch numbers {
        case .default: return read.compactMap(\.chapter.known).max()
        case .chapter: (shown, other) = (\.chapter.known, \.volume.known)
        case .volume: (shown, other) = (\.volume.known, \.chapter.known)
        }
        let last = read.max { ($0[keyPath: shown] ?? -.infinity) < ($1[keyPath: shown] ?? -.infinity) }
        guard let last else { return nil }
        return last[keyPath: shown].flatMap { $0 > 0 ? $0 : nil } ?? last[keyPath: other]
    }

    private var numbers: ChapterTitleDisplayMode {
        let settings = UserDefaults.standard
        if id.sourceKey.hasPrefix(KomgaSource.sourceKeyPrefix) { return settings.bool(forKey: "\(id.sourceKey).useChapters") ? .chapter : .volume }
        return ChapterTitleDisplayMode(rawValue: settings.integer(forKey: "Manga.chapterDisplayMode.\(id)")) ?? .default
    }
}
