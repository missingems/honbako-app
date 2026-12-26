import CoreData
import Foundation

extension NSManagedObjectContext {
    var tags: [TagRow] { all(TagRow.self, NSPredicate(format: "group == NO"), by: "sort", "title") }
    var tagNames: [String] { tags.names }

    func tags(named name: String) -> [TagRow] {
        let key = HonbakoTagName.key(name)
        return key.isEmpty ? [] : tags.filter { HonbakoTagName.key($0.title ?? "") == key }
    }

    @discardableResult
    func tag(orNew name: String) -> TagRow? {
        guard let name = HonbakoTagName.normalized(name) else { return nil }
        if let row = tags(named: name).first { return row }
        let last = tags.last, row = new(TagRow.self)
        (row.title, row.group, row.sort) = (name, false, last.map { $0.sort + 1 } ?? 0)
        return row
    }

    enum TagRename: Equatable, Sendable { case renamed(String), unchanged, invalidName, duplicate, missing }

    func renameTag(_ old: String, to typed: String) -> TagRename {
        guard let name = HonbakoTagName.normalized(typed) else { return .invalidName }
        let rows = tags(named: old)
        if rows.isEmpty { return .missing }
        if rows.allSatisfy({ $0.title == name }) { return .unchanged }
        guard Set(tags(named: name)).isSubset(of: rows) else { return .duplicate }
        for row in rows { row.title = name }
        return .renamed(name)
    }

    func deleteTag(_ name: String) {
        let gone = tags(named: name)
        if gone.isEmpty { return }
        gone.forEach(delete)
        number(tags)
    }

    func orderTags(_ names: [String]) {
        let places = Dictionary(names.enumerated().map { (HonbakoTagName.key($1), $0) }) { first, _ in first }
        number(tags.enumerated().map { (places[HonbakoTagName.key($1.title ?? "")] ?? names.count + $0, $1) }.sorted { $0.0 < $1.0 }.map(\.1))
    }

    private func number(_ rows: [TagRow]) {
        for (index, row) in rows.enumerated() { row.sort = Int16(clamping: index) }
    }

    func setTag(_ name: String, to isOn: Bool, on books: [MangaIdentifier]) {
        let places = books.compactMap { book($0).place }
        if isOn {
            if let row = tag(orNew: name) { places.forEach { $0.add(row) } }
        } else {
            let key = HonbakoTagName.key(name)
            for place in places { place.tags.filter { !$0.group && HonbakoTagName.key($0.title ?? "") == key }.forEach(place.take(off:)) }
        }
    }
}

extension ShelfRow {
    var tagNames: [String] { tags.filter { !$0.group }.sorted { ($0.sort, $0.title ?? "") < ($1.sort, $1.title ?? "") }.names }
}

private extension [TagRow] {
    var names: [String] {
        var seen: Set<String> = []
        return compactMap(\.title).filter { !$0.isEmpty && seen.insert(HonbakoTagName.key($0)).inserted }
    }
}

enum HonbakoTagName {
    static let maximumLength = 60

    static func normalized(_ raw: String) -> String? {
        let oneLine = raw.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = oneLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(maximumLength))
    }

    static func key(_ name: String) -> String {
        (normalized(name) ?? "").lowercased()
    }

    static func matches(_ lhs: String, _ rhs: String) -> Bool { key(lhs) == key(rhs) }
}
