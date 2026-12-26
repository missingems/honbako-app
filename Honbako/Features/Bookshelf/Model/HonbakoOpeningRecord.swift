import CoreData
import HonbakoKit

struct HonbakoOpeningRecord: Sendable {
    let series: HonbakoKit.Manga?
    let isInLibrary: Bool
    let chapters: [HonbakoKit.Chapter]
    let order: ChapterOrder
    let language: String?
    let history: HonbakoReaderHistorySnapshot?

    struct Place: Sendable {
        let chapter: HonbakoKit.Chapter?
        let history: HonbakoReaderHistorySnapshot?
    }

    static func read(_ id: MangaIdentifier) async throws -> Self {
        try await LibraryDatabase.shared.container.performBackgroundTask { try read(id, context: $0) }
    }

    static func read(_ id: MangaIdentifier, context: NSManagedObjectContext) throws -> Self {
        let series = context.book(id).row
        var seen: Set<String> = []
        return Self(series: series?.book(), isInLibrary: series?.libraryObject != nil,
                    chapters: context.book(id).chapters.filter { seen.insert($0.id).inserted }.map(chapter),
                    order: ChapterOrder(saved: series?.chapterFlags ?? 0), language: series?.langFilter,
                    history: try latestHistory(of: id, context: context))
    }

    static func lastPlace(in id: MangaIdentifier) async throws -> Place {
        try await LibraryDatabase.shared.container.performBackgroundTask { context in
            let history = try latestHistory(of: id, context: context)
            return Place(chapter: history.flatMap { storedChapter($0.chapterKey, of: id, context: context) }, history: history)
        }
    }

    static func place(of key: String, in id: MangaIdentifier) async -> Place {
        await LibraryDatabase.shared.container.offMain { context in
            Place(chapter: storedChapter(key, of: id, context: context),
                  history: .latest(chapterId: .init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: key), context: context))
        }
    }

    static func latestHistory(of id: MangaIdentifier) async throws -> HonbakoReaderHistorySnapshot? {
        try await LibraryDatabase.shared.container.performBackgroundTask { try latestHistory(of: id, context: $0) }
    }

    private static func latestHistory(of id: MangaIdentifier, context: NSManagedObjectContext) throws -> HonbakoReaderHistorySnapshot? {
        let request = BookmarkRow.everyRow()
        request.predicate = .of(id)
        request.sortDescriptors = [NSSortDescriptor(key: "dateRead", ascending: false)]
        request.fetchLimit = 1
        return try context.fetch(request).first.map(HonbakoReaderHistorySnapshot.init)
    }

    private static func storedChapter(_ key: String, of id: MangaIdentifier, context: NSManagedObjectContext) -> HonbakoKit.Chapter? {
        context.chapter(.init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: key)).map(chapter)
    }

    private static func chapter(_ object: ChapterRow) -> HonbakoKit.Chapter { object.asOpened() }

    func readerOrder(of chapters: [HonbakoKit.Chapter]) -> [HonbakoKit.Chapter] {
        if series?.sourceKey == FilesSource.key, order.way == .source {
            return HonbakoSeriesVolumes.ascending(chapters) { $0 }.reversed()
        }
        let sorted = order.sorted(chapters)
        return order.isAscending ? sorted.reversed() : sorted
    }

    func chapters(updatedWith fetched: [HonbakoKit.Chapter], reading key: String?) -> [HonbakoKit.Chapter]? {
        guard !fetched.isEmpty else { return nil }
        let listed = HonbakoChapterLanguage.retainingOtherLanguages(existing: chapters, fetched: fetched)
        func holds(_ list: [HonbakoKit.Chapter]) -> Bool { list.contains { $0.key == key } }
        return key == nil || holds(listed) || !holds(chapters) ? listed : nil
    }

    static func keep(_ manga: HonbakoKit.Manga, chapters: [HonbakoKit.Chapter], context: NSManagedObjectContext) {
        let id = manga.identifier
        if let series = context.book(id).row {
            var details = manga
            details.chapters = nil
            let stored = series.book(), known = HonbakoMangaMetadata.merging(stored, with: details)
            if known != stored { series.take(known) }
        } else {
            context.book(manga.identifier).store(manga)
        }
        context.book(id).keepChapters(chapters)
    }
}

struct HonbakoDownloadedChapters: Sendable {
    private let folders: Set<String>

    init(folders: Set<String>) { self.folders = folders }

    static func of(_ id: MangaIdentifier) async -> Self {
        Self(folders: await OfflineShelf.device.names(of: id))
    }

    func contains(_ chapterKey: String) -> Bool { !folders.isEmpty && folders.contains(chapterKey.asFileName) }
}
