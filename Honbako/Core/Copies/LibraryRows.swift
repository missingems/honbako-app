import CoreData
import Foundation

extension LibraryCopy.Part {
    var entity: String {
        switch self {
        case .books: "Manga"
        case .tags: "Category"
        case .shelf: "LibraryManga"
        case .history: "History"
        case .chapters: "Chapter"
        case .sittings: "ReadingSession"
        case .news: "MangaUpdate"
        case .serverSeries: "Track"
        case .words: "Vocab"
        case .sources: "Source"
        }
    }

    var names: [String] {
        switch self {
        case .books: ["sourceId", "id", "title", "author", "artist", "desc", "tags", "cover", "url", "status", "nsfw", "viewer",
                      "neverUpdate", "nextUpdateTime", "chapterFlags", "langFilter", "scanlatorFilter", "editedKeys"]
        case .tags: ["title", "sort", "group", "data"]
        case .shelf: ["lastOpened", "lastUpdated", "lastUpdatedChapters", "lastChapter", "lastRead", "dateAdded"]
        case .history: ["sourceId", "mangaId", "chapterId", "dateRead", "completed", "progress", "total", "scrollPosition"]
        case .chapters: ["sourceId", "mangaId", "id", "title", "scanlator", "url", "lang", "chapter", "volume", "dateUploaded",
                         "thumbnail", "locked", "sourceOrder"]
        case .sittings: ["pagesRead", "startDate", "endDate"]
        case .news: ["sourceId", "mangaId", "chapterId", "date", "viewed"]
        case .serverSeries: ["id", "trackerId", "sourceId", "mangaId", "title", "chapterOffset"]
        case .words: ["sourceId", "mangaId", "chapterId", "word", "page", "createdDate", "reading", "sentence", "clozeText", "clozeOffset"]
        case .sources: ["id", "apiVersion", "config"]
        }
    }

    var identity: [String] {
        switch self {
        case .books: ["sourceId", "id"]
        case .tags: ["title"]
        case .shelf: ["sourceId", "mangaId"]
        case .history, .news: ["sourceId", "mangaId", "chapterId"]
        case .chapters: ["sourceId", "mangaId", "id"]
        case .sittings: ["sourceId", "mangaId", "chapterId", "startDate"]
        case .serverSeries: ["trackerId", "id", "sourceId", "mangaId"]
        case .words: ["sourceId", "mangaId", "chapterId", "word", "createdDate"]
        case .sources: ["id"]
        }
    }

    private var owner: (relation: String, names: [String: String])? {
        switch self {
        case .shelf: ("manga", ["sourceId": "sourceId", "mangaId": "id"])
        case .sittings: ("history", ["sourceId": "sourceId", "mangaId": "mangaId", "chapterId": "chapterId"])
        default: nil
        }
    }

    func value(_ name: String, of row: NSManagedObject) -> NSObject? {
        if let owner, let theirs = owner.names[name] {
            return (row.value(forKey: owner.relation) as? NSManagedObject)?.value(forKey: theirs) as? NSObject
        }
        let column = column(name)
        return row.entity.attributesByName[column].flatMap { CopiedValue.fitted(row.value(forKey: column), to: $0) }
    }

    func column(_ name: String) -> String { name == "config" ? "customSource" : name }

    func identity(of row: NSManagedObject) -> [NSObject]? {
        let values = identity.compactMap { value($0, of: row) }
        return values.count == identity.count ? values : nil
    }

    func identity(of row: LibraryCopy.Row) -> [NSObject]? {
        let values = identity.compactMap { name in
            name.hasSuffix("Date") ? CopiedValue.date(row[name]) as NSDate? : row[name] as? NSString
        }
        return values.count == identity.count ? values : nil
    }
}

extension LibraryCopy {
    static func rows(of parts: [Part], in context: NSManagedObjectContext) throws -> [Part: [Row]] {
        var copied: [Part: [Row]] = [:]
        for part in parts {
            let request = NSFetchRequest<NSManagedObject>(entityName: part.entity)
            request.returnsObjectsAsFaults = false
            copied[part] = try context.fetch(request).compactMap { stored in
                guard part.identity(of: stored) != nil else { return nil }
                var row: Row = [:]
                for name in Set(part.names).union(part.identity) { row[name] = part.value(name, of: stored) }
                if part == .shelf {
                    let tags = stored.value(forKey: "categories") as? Set<NSManagedObject> ?? []
                    row["categories"] = tags.compactMap { $0.value(forKey: "title") as? String }.sorted()
                }
                return row
            }
        }
        return copied
    }
}
