import CoreData
import Foundation
import HonbakoKit
import os

final class HonbakoShelfIndex: @unchecked Sendable {
    private struct Shelf {
        let language: String?
        let scanlators: [String]?
        let status: HonbakoKit.PublishingStatus
        let summary: HonbakoLibraryShelfSummary
        let formats: Set<HonbakoBookFormat>
        let itemsAreChapters: Bool
    }

    private struct Changes {
        var everything = true
        var series: Set<MangaIdentifier> = []
    }

    static let seriesReadAlone = 50

    private let changes = OSAllocatedUnfairLock(initialState: Changes())
    private let coordinator: NSPersistentStoreCoordinator
    private let lastShelf: HonbakoLastShelf?
    private var observer: NSObjectProtocol?

    private let reading = NSLock()
    private var shelves: [MangaIdentifier: Shelf] = [:]
    private var bookmarks: [MangaIdentifier: HonbakoShelfBookmark] = [:]
    private var others: [MangaIdentifier: HonbakoBook?] = [:]

    init(coordinator: NSPersistentStoreCoordinator, lastShelf: HonbakoLastShelf? = nil) {
        self.coordinator = coordinator
        self.lastShelf = lastShelf
        observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: nil, queue: nil
        ) { [weak self] in self?.noteSave($0) }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    private static let entities: Set<String> = [
        ChapterRow.entityName, BookmarkRow.entityName, SeriesRow.entityName,
        ShelfRow.entityName, FileRow.entityName
    ]

    static func concerns(_ entity: NSEntityDescription) -> Bool {
        guard let name = entity.name else { return false }
        return entities.contains(name) || name == TagRow.entityName
    }

    func forget(_ series: Set<MangaIdentifier>) {
        guard !series.isEmpty else { return }
        changes.withLock { $0.series.formUnion(series) }
        lastShelf?.libraryChanged()
    }

    func forgetEverything() {
        changes.withLock { $0 = Changes() }
        lastShelf?.libraryChanged()
    }

    private func noteSave(_ notification: Notification) {
        guard let context = notification.object as? NSManagedObjectContext,
              context.persistentStoreCoordinator === coordinator else { return }
        let saved = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey]
            .flatMap { notification.userInfo?[$0] as? Set<NSManagedObject> ?? [] }
        note(saved.filter { Self.concerns($0.entity) })
    }

    func noteImported(_ objectIDs: [NSManagedObjectID], context: NSManagedObjectContext) {
        let concerned = objectIDs.filter { Self.concerns($0.entity) }
        guard !concerned.isEmpty else { return }
        guard concerned.count <= 500 else { return forgetEverything() }
        let rows = concerned.compactMap { try? context.existingObject(with: $0) }
        guard rows.count == concerned.count else { return forgetEverything() }
        note(rows)
    }

    private func note(_ rows: [NSManagedObject]) {
        guard !rows.isEmpty else { return }
        var series: Set<MangaIdentifier> = []
        for row in rows {
            guard let name = row.entity.name, Self.entities.contains(name) else { continue }
            switch name {
            case ShelfRow.entityName, FileRow.entityName:
                for end in ["manga", "chapter"] where row.entity.relationshipsByName[end] != nil {
                    if let end = row.value(forKey: end) as? NSManagedObject, let id = Self.series(of: end) { series.insert(id) }
                }
            default:
                guard let id = Self.series(of: row) else { return forgetEverything() }
                series.insert(id)
            }
        }
        guard !series.isEmpty else { lastShelf?.libraryChanged(); return }
        forget(series)
    }

    private static func series(of row: NSManagedObject) -> MangaIdentifier? {
        let key = row.entity.name == SeriesRow.entityName ? "id" : "mangaId"
        guard let source = row.value(forKey: "sourceId") as? String,
              let manga = row.value(forKey: key) as? String, !manga.isEmpty else { return nil }
        return MangaIdentifier(sourceKey: source, mangaKey: manga)
    }

    func read(in context: NSManagedObjectContext) throws -> HonbakoLibrarySnapshot {
        reading.lock()
        defer { reading.unlock() }
        let changed = changes.withLock { changes in
            defer { changes = Changes(everything: false) }
            return changes
        }
        do {
            try forgetStale(changed, context: context)
            return try snapshot(context: context)
        } catch {
            forgetEverything()
            throw error
        }
    }

    private func forgetStale(_ changed: Changes, context: NSManagedObjectContext) throws {
        guard !changed.everything, changed.series.count <= Self.seriesReadAlone else {
            shelves = [:]
            others = [:]
            bookmarks = try HonbakoShelfBookmark.newest(context: context)
            return
        }
        for id in changed.series {
            shelves[id] = nil
            others[id] = nil
            bookmarks[id] = try HonbakoShelfBookmark.newest(of: id, context: context)
        }
    }

    private func snapshot(context: NSManagedObjectContext) throws -> HonbakoLibrarySnapshot {
        let request = ShelfRow.everyRow()
        request.predicate = NSPredicate(format: "manga != nil")
        request.sortDescriptors = [NSSortDescriptor(key: "lastOpened", ascending: false)]
        request.relationshipKeyPathsForPrefetching = ["manga", "categories"]
        var seen: Set<MangaIdentifier> = []
        let entries = try context.fetch(request).compactMap { entry -> Entry? in
            guard let row = entry.manga, seen.insert(row.identifier).inserted else { return nil }
            return Entry(id: row.identifier, manga: row.book(), language: row.langFilter,
                         scanlators: row.scanlatorFilter, tags: entry.tagNames)
        }
        shelves = shelves.filter { seen.contains($0.key) }
        try addUp(entries, context: context)

        let saved = entries.map { entry in
            HonbakoBook(stored: entry.manga, bookmark: bookmark(of: entry.id, context: context), isInLibrary: true,
                        shelf: shelves[entry.id]?.summary, itemsAreChapters: shelves[entry.id]?.itemsAreChapters,
                        formats: shelves[entry.id]?.formats ?? [], userTags: entry.tags)
        }.sorted {
            let lhs = $0.lastRead ?? .distantPast
            let rhs = $1.lastRead ?? .distantPast
            return lhs == rhs ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : lhs > rhs
        }
        return HonbakoLibrarySnapshot(saved: saved, recent: try recent(besides: seen, context: context),
                                      userTags: context.tagNames)
    }

    private struct Entry {
        let id: MangaIdentifier
        let manga: HonbakoKit.Manga
        let language: String?
        let scanlators: [String]?
        let tags: [String]
    }

    private func addUp(_ entries: [Entry], context: NSManagedObjectContext) throws {
        func language(_ entry: Entry) -> String? { entry.language ?? bookmarks[entry.id]?.language }
        let stale = entries.filter { entry in
            guard let shelf = shelves[entry.id] else { return true }
            return shelf.language != language(entry) || shelf.scanlators != entry.scanlators || shelf.status != entry.manga.status
        }
        guard !stale.isEmpty else { return }
        let ids = stale.map(\.id)
        let chapters = try HonbakoShelfChapters.read(of: ids.count <= Self.seriesReadAlone ? ids : nil, context: context)
        for entry in stale {
            let found = chapters[entry.id]
            shelves[entry.id] = Shelf(language: language(entry), scanlators: entry.scanlators, status: entry.manga.status,
                summary: HonbakoLibraryShelfSummary(status: entry.manga.status, chapters: found?.chapters ?? [],
                                                    language: language(entry), scanlators: entry.scanlators),
                formats: HonbakoBookFormat.formats(sourceKey: entry.id.sourceKey, fileNames: found?.files ?? []),
                itemsAreChapters: found?.areChapters(sourceKey: entry.id.sourceKey) ?? false)
        }
    }

    private func recent(besides saved: Set<MangaIdentifier>, context: NSManagedObjectContext) throws -> [HonbakoBook] {
        let unknown = bookmarks.keys.filter { !saved.contains($0) && others[$0] == nil }
        if !unknown.isEmpty {
            let request = SeriesRow.everyRow()
            request.predicate = unknown.count > Self.seriesReadAlone ? NSPredicate(format: "libraryObject == nil")
                : .any(unknown.map { .book($0) })
            let rows = Dictionary(try context.fetch(request).map { ($0.identifier, $0) }, uniquingKeysWith: { first, _ in first })
            for id in unknown {
                others[id] = .some(rows[id].map {
                    HonbakoBook(stored: $0.book(), bookmark: bookmark(of: id, context: context), isInLibrary: false)
                })
            }
        }
        others = others.filter { !saved.contains($0.key) }
        return others.values.compactMap { $0 }.sorted {
            let lhs = $0.lastRead ?? .distantPast
            let rhs = $1.lastRead ?? .distantPast
            return lhs == rhs ? $0.id.description < $1.id.description : lhs > rhs
        }
    }

    private func bookmark(of id: MangaIdentifier, context: NSManagedObjectContext) -> HonbakoShelfBookmark? {
        bookmarks[id]?.findChapter(context: context)
        return bookmarks[id]
    }
}

struct HonbakoShelfBookmark {
    let id: ChapterIdentifier
    let page: Int
    let total: Int
    let completed: Bool
    let dateRead: Date?
    let deviceLabel: String?
    let language: String?
    private(set) var chapter: HonbakoKit.Chapter?
    private var isUnlinked: Bool

    init(_ history: BookmarkRow) {
        id = history.identifier
        page = Int(history.progress)
        total = Int(history.total)
        completed = history.completed
        dateRead = history.dateRead
        deviceLabel = HonbakoReadingProvenance.deviceLabel(for: history)
        language = history.chapter?.lang
        chapter = history.chapter?.asGiven()
        isUnlinked = history.chapter == nil
    }

    fileprivate mutating func findChapter(context: NSManagedObjectContext) {
        guard isUnlinked else { return }
        isUnlinked = false
        chapter = context.chapter(id)?.asGiven()
    }

    static func newest(of id: MangaIdentifier, context: NSManagedObjectContext) throws -> Self? {
        let request = BookmarkRow.everyRow()
        request.predicate = .of(id)
        request.sortDescriptors = BookmarkRow.newestFirst
        request.fetchLimit = 1
        request.relationshipKeyPathsForPrefetching = ["chapter"]
        return try context.fetch(request).first.map(Self.init)
    }

    static func lastRead(context: NSManagedObjectContext) throws -> [MangaIdentifier: Date] {
        let latest = NSExpressionDescription()
        latest.name = "latest"
        latest.expression = NSExpression(forFunction: "max:", arguments: [NSExpression(forKeyPath: "dateRead")])
        latest.expressionResultType = .dateAttributeType
        let dates = NSFetchRequest<NSDictionary>(entityName: BookmarkRow.entityName)
        dates.resultType = .dictionaryResultType
        dates.includesPendingChanges = false
        dates.propertiesToGroupBy = ["sourceId", "mangaId"]
        dates.propertiesToFetch = ["sourceId", "mangaId", latest]
        return try context.fetch(dates).reduce(into: [:]) { found, row in
            guard let source = row["sourceId"] as? String, let manga = row["mangaId"] as? String,
                  let date = row["latest"] as? Date else { return }
            found[MangaIdentifier(sourceKey: source, mangaKey: manga)] = date
        }
    }

    fileprivate static func newest(context: NSManagedObjectContext) throws -> [MangaIdentifier: Self] {
        let newest = Set(try lastRead(context: context).values)
        guard !newest.isEmpty else { return [:] }

        let row = NSExpressionDescription()
        row.name = "row"
        row.expression = .expressionForEvaluatedObject()
        row.expressionResultType = .objectIDAttributeType
        let candidates = NSFetchRequest<NSDictionary>(entityName: BookmarkRow.entityName)
        candidates.resultType = .dictionaryResultType
        candidates.includesPendingChanges = false
        candidates.propertiesToFetch = ["sourceId", "mangaId", row]
        candidates.predicate = NSPredicate(format: "dateRead IN %@", newest as NSSet)
        candidates.sortDescriptors = BookmarkRow.newestFirst
        var chosen: [MangaIdentifier: NSManagedObjectID] = [:]
        for candidate in try context.fetch(candidates) {
            guard let source = candidate["sourceId"] as? String, let manga = candidate["mangaId"] as? String,
                  let object = candidate["row"] as? NSManagedObjectID else { continue }
            let id = MangaIdentifier(sourceKey: source, mangaKey: manga)
            if chosen[id] == nil { chosen[id] = object }
        }

        let request = BookmarkRow.everyRow()
        request.predicate = NSPredicate(format: "SELF IN %@", Array(chosen.values))
        request.relationshipKeyPathsForPrefetching = ["chapter"]
        return Dictionary(try context.fetch(request).map { ($0.identifier.mangaIdentifier, Self($0)) }, uniquingKeysWith: { first, _ in first })
    }
}

struct HonbakoShelfChapters {
    private(set) var chapters: [HonbakoLibraryShelfSummary.Chapter] = []
    private(set) var files: [String] = []
    private var titles: [String] = []
    private static let titlesRead = 5

    func areChapters(sourceKey: String) -> Bool {
        if !files.isEmpty, files.allSatisfy({ $0.lowercased().hasSuffix(".epub") }) { return false }
        if chapters.count(where: { HonbakoSeriesVolumes.isChapter(number: $0.number, volume: $0.volume, title: nil, sourceKey: sourceKey) })
            * 2 > chapters.count { return true }
        let names = files.isEmpty ? titles : files.prefix(Self.titlesRead).map { ($0 as NSString).lastPathComponent }
        return names.count { BookName($0).isChapter } * 2 > names.count
    }

    private enum Column {
        static let source = "sourceId" as NSString, manga = "mangaId" as NSString, key = "id" as NSString
        static let number = "chapter" as NSString, volume = "volume" as NSString
        static let language = "lang" as NSString, scanlator = "scanlator" as NSString
        static let locked = "locked" as NSString, uploaded = "dateUploaded" as NSString
        static let completed = "history.completed" as NSString, read = "history.dateRead" as NSString
        static let file = "fileInfo.path" as NSString, title = "title" as NSString
        static let all = [source, manga, key, number, volume, language, scanlator, locked, uploaded, completed, read]
    }

    static func read(of ids: [MangaIdentifier]?, context: NSManagedObjectContext) throws -> [MangaIdentifier: Self] {
        let saved = NSPredicate(format: "manga.libraryObject != nil")
        let scope = ids.map { saved && .any($0.map { .of($0) }) } ?? saved
        var result: [MangaIdentifier: Self] = [:]
        try forEachSeries(Column.all, where: scope, context: context) { id, rows in
            result[id, default: .init()].chapters += rows.map { row in
                let number = (row.object(forKey: Column.number) as? NSNumber)?.doubleValue
                let completed = (row.object(forKey: Column.completed) as? NSNumber)?.boolValue == true
                return .init(key: number == nil ? row.object(forKey: Column.key) as? String ?? "" : "",
                             number: number,
                             volume: (row.object(forKey: Column.volume) as? NSNumber)?.doubleValue,
                             language: row.object(forKey: Column.language) as? String ?? "",
                             scanlator: row.object(forKey: Column.scanlator) as? String,
                             locked: (row.object(forKey: Column.locked) as? NSNumber)?.boolValue == true,
                             uploaded: row.object(forKey: Column.uploaded) as? Date,
                             completedAt: completed ? row.object(forKey: Column.read) as? Date : nil)
            }
        }
        if ids?.contains(where: { $0.sourceKey == FilesSource.key }) ?? true {
            let local = NSPredicate(format: "sourceId == %@ AND fileInfo != nil", FilesSource.key)
            try forEachSeries([Column.source, Column.manga, Column.file], where: scope && local, context: context) { id, rows in
                result[id, default: .init()].files += rows.compactMap { $0.object(forKey: Column.file) as? String }
            }
        }
        if ids?.contains(where: { $0.sourceKey.hasPrefix(KomgaSource.sourceKeyPrefix) }) ?? true {
            let komga = NSPredicate(format: "sourceId BEGINSWITH %@", KomgaSource.sourceKeyPrefix)
            try forEachSeries([Column.source, Column.manga, Column.title], where: scope && komga, context: context) { id, rows in
                let known = result[id]?.titles.count ?? 0
                guard known < titlesRead else { return }
                result[id, default: .init()].titles += rows.prefix(titlesRead - known).compactMap { $0.object(forKey: Column.title) as? String }
            }
        }
        return result
    }

    private static func forEachSeries(_ columns: [NSString], where predicate: NSPredicate, context: NSManagedObjectContext,
                                      _ body: (MangaIdentifier, ArraySlice<NSDictionary>) -> Void) throws {
        let request = NSFetchRequest<NSDictionary>(entityName: ChapterRow.entityName)
        request.resultType = .dictionaryResultType
        request.includesPendingChanges = false
        request.propertiesToFetch = columns
        request.predicate = predicate
        let rows = try context.fetch(request)
        var start = 0
        while start < rows.count {
            guard let source = rows[start].object(forKey: Column.source) as? NSString,
                  let manga = rows[start].object(forKey: Column.manga) as? NSString else { start += 1; continue }
            var end = start + 1
            while end < rows.count, manga.isEqual(rows[end].object(forKey: Column.manga)),
                  source.isEqual(rows[end].object(forKey: Column.source)) { end += 1 }
            body(MangaIdentifier(sourceKey: source as String, mangaKey: manga as String), rows[start..<end])
            start = end
        }
    }
}

extension HonbakoBook {
    init(stored manga: HonbakoKit.Manga, bookmark: HonbakoShelfBookmark?, isInLibrary: Bool,
         shelf: HonbakoLibraryShelfSummary? = nil, itemsAreChapters: Bool? = nil,
         formats: Set<HonbakoBookFormat> = [], userTags: [String] = []) {
        let chapter = bookmark?.chapter
        let progress: Double?
        let pageLabel: String?
        if let bookmark, bookmark.completed { progress = 1; pageLabel = String(localized: "Completed") }
        else if let bookmark, bookmark.page > 0 {
            let page = bookmark.page, total = bookmark.total
            progress = total > 0 ? min(1, Double(page) / Double(total)) : nil
            pageLabel = total > 0 ? String(localized: "Page \(page) of \(total)") : String(localized: "Page \(page)")
        } else { progress = nil; pageLabel = nil }
        self.init(manga: manga, chapterLabel: Self.chapterLabel(for: chapter, sourceKey: manga.sourceKey),
            pageLabel: pageLabel, progress: progress, isInLibrary: isInLibrary,
            lastRead: bookmark?.dateRead,
            bookmark: bookmark.flatMap { HonbakoBookmarkSnapshot(chapterKey: $0.id.chapterKey, page: $0.page, completed: $0.completed) },
            resumeDeviceLabel: bookmark?.deviceLabel,
            lastReadPage: bookmark.flatMap { $0.page > 0 ? $0.page : nil },
            unreadChapterCount: shelf?.unreadCount ?? 0, readChapterCount: shelf?.readCount ?? 0,
            latestUnreadChapterDate: shelf?.latestUnreadDate, finishedReadingAt: shelf?.finishedAt,
            volumeCount: shelf?.itemCount ?? 0, itemsAreChapters: itemsAreChapters, formats: formats, lastReadChapter: chapter, userTags: userTags)
    }

    private static func chapterLabel(for chapter: HonbakoKit.Chapter?, sourceKey: String) -> String? {
        guard let chapter else { return nil }
        if HonbakoSeriesVolumes.keepsVolumes(sourceKey: sourceKey) { return HonbakoSeriesVolumes.title(for: chapter) }
        if let number = chapter.chapterNumber {
            return String(localized: "Chapter \(String(format: "%g", Double(number)))")
        }
        if let title = chapter.title, !title.isEmpty { return title }
        if let number = chapter.volumeNumber {
            return String(localized: "Volume \(String(format: "%g", Double(number)))")
        }
        return nil
    }
}
