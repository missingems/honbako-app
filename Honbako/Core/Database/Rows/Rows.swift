import CoreData
import Foundation

protocol StoredRow: NSManagedObject {
    static var entityName: String { get }
}

extension SeriesRow: StoredRow { static var entityName: String { "Manga" } }
extension ChapterRow: StoredRow { static var entityName: String { "Chapter" } }
extension BookmarkRow: StoredRow { static var entityName: String { "History" } }
extension ShelfRow: StoredRow { static var entityName: String { "LibraryManga" } }
extension TagRow: StoredRow { static var entityName: String { "Category" } }
extension NewChapterRow: StoredRow { static var entityName: String { "MangaUpdate" } }
extension SittingRow: StoredRow { static var entityName: String { "ReadingSession" } }
extension SourceRow: StoredRow { static var entityName: String { "Source" } }
extension LinkRow: StoredRow { static var entityName: String { "Track" } }
extension WordRow: StoredRow { static var entityName: String { "Vocab" } }
extension FileRow: StoredRow { static var entityName: String { "LocalFileInfo" } }

extension StoredRow {
    static func everyRow() -> NSFetchRequest<Self> { NSFetchRequest(entityName: entityName) }

    func set<Value: Equatable>(_ property: ReferenceWritableKeyPath<Self, Value>, _ value: Value) {
        if self[keyPath: property] != value { self[keyPath: property] = value }
    }
}

extension NSManagedObjectContext {
    func all<Row: StoredRow>(_ kind: Row.Type, _ which: NSPredicate? = nil, by order: String...) -> [Row] {
        let request = Row.everyRow()
        request.predicate = which
        request.sortDescriptors = order.map { NSSortDescriptor(key: $0.hasPrefix("-") ? String($0.dropFirst()) : $0, ascending: !$0.hasPrefix("-")) }
        do { return try fetch(request) } catch {
            AppLog.problem("The library's \(Row.entityName) rows couldn't be read: \(error)")
            return []
        }
    }

    func count<Row: StoredRow>(_ kind: Row.Type, _ which: NSPredicate?) -> Int {
        let request = Row.everyRow()
        request.predicate = which
        return (try? count(for: request)) ?? 0
    }

    func has<Row: StoredRow>(_ kind: Row.Type, _ which: NSPredicate) -> Bool { count(kind, which) > 0 }

    func column<Row: StoredRow>(_ name: String, of kind: Row.Type, _ which: NSPredicate? = nil) -> [String] {
        let request = NSFetchRequest<NSDictionary>(entityName: Row.entityName)
        (request.resultType, request.includesPendingChanges, request.predicate, request.propertiesToFetch) = (.dictionaryResultType, false, which, [name])
        return ((try? fetch(request)) ?? []).compactMap { $0[name] as? String }
    }

    func new<Row: StoredRow>(_ kind: Row.Type) -> Row {
        guard let row = NSEntityDescription.insertNewObject(forEntityName: Row.entityName, into: self) as? Row else {
            preconditionFailure("The model has no \(Row.entityName) of this kind")
        }
        return row
    }

    @discardableResult
    func keep(_ change: String) -> Bool {
        guard hasChanges else { return true }
        if (mergePolicy as? NSMergePolicy)?.mergeType == .errorMergePolicyType { mergePolicy = LibraryDatabase.bothChanges }
        do {
            try save()
            return true
        } catch {
            AppLog.problem("Couldn't \(change): \(error)")
            return false
        }
    }
}

extension NSPredicate {
    static func book(_ book: MangaIdentifier) -> NSPredicate {
        NSPredicate(format: "sourceId == %@ AND id == %@", book.sourceKey, book.mangaKey)
    }

    static func of(_ book: MangaIdentifier) -> NSPredicate {
        NSPredicate(format: "sourceId == %@ AND mangaId == %@", book.sourceKey, book.mangaKey)
    }

    static func of(_ chapter: ChapterIdentifier) -> NSPredicate {
        .of(chapter.mangaIdentifier) && NSPredicate(format: "chapterId == %@", chapter.chapterKey)
    }

    static func && (one: NSPredicate, other: NSPredicate) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [one, other])
    }

    static func any(_ which: [NSPredicate]) -> NSPredicate { NSCompoundPredicate(orPredicateWithSubpredicates: which) }
}
