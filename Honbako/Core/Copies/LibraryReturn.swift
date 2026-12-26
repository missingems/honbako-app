import CoreData
import Foundation

struct LibraryReturn {
    private let copy: LibraryCopy
    private let context: NSManagedObjectContext

    static func run(_ copy: LibraryCopy, in context: NSManagedObjectContext) throws {
        do {
            try LibraryReturn(copy: copy, context: context).run()
            if context.hasChanges { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
    }

    private func run() throws {
        var shelf: [(row: LibraryCopy.Row, stored: NSManagedObject)] = []
        for part in LibraryCopy.Part.allCases {
            guard let rows = copy.rows[part] else { continue }
            let placed = try place(rows.filter { isWorthPlacing($0, in: part) }, in: part)
            if part == .shelf { shelf = placed }
            context.processPendingChanges()
        }
        try tieBooks(shelf)
        try tieChapters()
    }

    private func isWorthPlacing(_ row: LibraryCopy.Row, in part: LibraryCopy.Part) -> Bool {
        guard let entity = NSEntityDescription.entity(forEntityName: part.entity, in: context) else { return false }
        for name in part.names where name != "lastUpdatedChapters" {
            if let kind = entity.attributesByName[part.column(name)], !kind.isOptional, kind.defaultValue == nil,
               CopiedValue.fitted(row[name], to: kind) == nil { return false }
        }
        switch part {
        case .sources:
            return row["apiVersion"] is String && CopiedValue.bytes(row["config"]) != nil
        case .sittings:
            guard let begun = CopiedValue.date(row["startDate"]), let ended = CopiedValue.date(row["endDate"]) else { return false }
            return ended > begun && (row["pagesRead"] as? Int ?? 0) > 0
        default:
            return true
        }
    }

    private func place(_ rows: [LibraryCopy.Row], in part: LibraryCopy.Part) throws -> [(row: LibraryCopy.Row, stored: NSManagedObject)] {
        let here = try stored(part)
        var spare = Dictionary(here.compactMap { row in part.identity(of: row).map { ($0, row) } }) { first, _ in first }
        let owners = try owners(of: part)
        var placed: [(row: LibraryCopy.Row, stored: NSManagedObject)] = []
        var kept: Set<NSManagedObjectID> = [], done: Set<[NSObject]> = []
        for row in rows {
            guard let identity = part.identity(of: row), done.insert(identity).inserted else { continue }
            let owner = owners?.rows[Array(identity.prefix(owners?.length ?? 0))]
            if owners != nil, owner == nil { continue }
            let stored = spare.removeValue(forKey: identity) ?? NSEntityDescription.insertNewObject(forEntityName: part.entity, into: context)
            write(row, to: stored, in: part)
            if let owners, let owner { set(owner, as: owners.relation, of: stored) }
            kept.insert(stored.objectID)
            placed.append((row, stored))
        }
        if part != .sources { here.filter { !kept.contains($0.objectID) }.forEach(context.delete) }
        return placed
    }

    private func write(_ row: LibraryCopy.Row, to stored: NSManagedObject, in part: LibraryCopy.Part) {
        for name in part.names {
            let column = part.column(name)
            guard let kind = stored.entity.attributesByName[column] else { continue }
            var value = CopiedValue.fitted(row[name], to: kind)
            if value == nil, name == "progress" { value = NSNumber(value: -1) }
            if value == nil, name == "lastUpdatedChapters" { value = CopiedValue.fitted(row["lastUpdated"], to: kind) }
            if value == nil, !kind.isOptional { value = kind.defaultValue as? NSObject }
            if stored.value(forKey: column) as? NSObject != value { stored.setValue(value, forKey: column) }
        }
    }

    private func owners(of part: LibraryCopy.Part) throws -> (relation: String, length: Int, rows: [[NSObject]: NSManagedObject])? {
        switch part {
        case .shelf: ("manga", 2, try identified(.books))
        case .sittings: ("history", 3, try identified(.history))
        default: nil
        }
    }

    private func tieBooks(_ shelf: [(row: LibraryCopy.Row, stored: NSManagedObject)]) throws {
        let tags = try identified(.tags)
        for (row, stored) in shelf {
            guard let titles = row["categories"] as? [String] else { continue }
            let chosen = Set(titles.compactMap { tags[[$0 as NSString]] })
            if stored.value(forKey: "categories") as? Set<NSManagedObject> != chosen { stored.setValue(chosen as NSSet, forKey: "categories") }
        }
    }

    private func tieChapters() throws {
        let books = try identified(.books), history = try identified(.history), news = try identified(.news)
        for chapter in try stored(.chapters) {
            guard let identity = LibraryCopy.Part.chapters.identity(of: chapter) else { continue }
            set(books[Array(identity.prefix(2))], as: "manga", of: chapter)
            set(history[identity], as: "history", of: chapter)
            set(news[identity], as: "mangaUpdate", of: chapter)
        }
    }

    private func set(_ other: NSManagedObject?, as relation: String, of row: NSManagedObject) {
        if row.value(forKey: relation) as? NSManagedObject != other { row.setValue(other, forKey: relation) }
    }

    private func identified(_ part: LibraryCopy.Part) throws -> [[NSObject]: NSManagedObject] {
        Dictionary(try stored(part).compactMap { row in part.identity(of: row).map { ($0, row) } }) { first, _ in first }
    }

    private func stored(_ part: LibraryCopy.Part) throws -> [NSManagedObject] {
        let request = NSFetchRequest<NSManagedObject>(entityName: part.entity)
        request.returnsObjectsAsFaults = false
        return try context.fetch(request)
    }
}
