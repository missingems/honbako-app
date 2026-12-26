import Foundation

struct HonbakoSearchSourceChoice: Identifiable, Equatable {
    let key: String
    let name: String
    var id: String { key }
}

struct HonbakoSearchSourceSection: Identifiable {
    let sourceKey: String
    let name: String
    let books: [HonbakoBook]

    var id: String { sourceKey }

    static func grouping(_ books: [HonbakoBook], sourceName: (String) -> String) -> [Self] {
        var keys: [String] = []
        var grouped: [String: [HonbakoBook]] = [:]
        for book in books {
            if grouped[book.sourceKey] == nil { keys.append(book.sourceKey) }
            grouped[book.sourceKey, default: []].append(book)
        }
        return keys.map { Self(sourceKey: $0, name: sourceName($0), books: grouped[$0] ?? []) }
    }
}
