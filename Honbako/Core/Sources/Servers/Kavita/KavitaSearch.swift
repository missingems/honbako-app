import Foundation
import HonbakoKit

struct KavitaSearch {
    enum Field: Int { case name = 1, status, language, age, tag = 6, publisher = 10, artist = 16, writer, genre, library, format = 21 }
    enum Comparison: Int { case equals = 0, contains = 5, matches = 7, lacks = 8 }

    private(set) var wishes: [JSON] = []
    private var order: JSON?

    var body: JSON {
        var body: [String: JSON] = ["statements": .list(wishes), "combination": 1, "limitTo": 0]
        body["sortOptions"] = order
        return .fields(body)
    }

    init(_ field: Field, _ comparison: Comparison, _ value: String) { add(field, comparison, value) }

    private mutating func add(_ field: Field, _ comparison: Comparison, _ value: String) {
        wishes.append(["field": .int(field.rawValue), "comparison": .int(comparison.rawValue), "value": .text(value)])
    }

    private static let orders = ["sort.name", "sort.added", "sort.changed", "sort.chapterAdded", "sort.length",
                                 "sort.published", "sort.read", "sort.rating", "sort.shuffled"]

    static let usualFilters: [Filter] = [
        .init("author", NSLocalizedString("filter.author"), .text(placeholder: NSLocalizedString("filter.author"))),
        .init("artist", NSLocalizedString("filter.artist"), .text(placeholder: NSLocalizedString("filter.artist"))),
        .init("sort", NSLocalizedString("sort.title"), .sort(orders.map { NSLocalizedString($0) }, initial: .init(index: 0, ascending: true))),
        filter(.status, "status.title", [("0", "status.ongoing"), ("1", "status.paused"), ("2", "status.complete"),
                                         ("3", "status.stopped"), ("4", "status.ended")].map { ($0.0, NSLocalizedString($0.1)) }),
        filter(.format, "filter.format", [("0", "filter.format.images"), ("3", "filter.format.epub"), ("4", "filter.format.pdf"),
                                          ("1", "filter.format.archive")].map { ($0.0, NSLocalizedString($0.1)) }),
    ]

    static func filter(_ field: Field, _ title: String, _ choices: [(id: String, name: String)]) -> Filter {
        .init(String(field.rawValue), NSLocalizedString(title), .pickAny(choices.map { .init($0.id, $0.name) }, canExclude: true))
    }

    private static let pickable: Set<Field> = [.status, .format, .library, .genre, .tag, .publisher, .language, .age]

    init(_ text: String?, _ filters: [FilterValue], genres: [String: Int], tags: [String: Int],
         personNamed: (String, _ role: Int) async throws -> Int?) async throws {
        if let text { add(.name, .matches, text) }
        for filter in filters {
            switch filter {
            case .sort(let chosen):
                let number = Self.orders.indices.contains(chosen.index) ? chosen.index + 1 : 1
                order = ["sortField": .int(number), "isAscending": .flag(chosen.ascending)]
            case .text("author", let name) where !name.isEmpty:
                if let person = try await personNamed(name, 3) { add(.writer, .equals, String(person)) }
            case .text("artist", let name) where !name.isEmpty:
                if let person = try await personNamed(name, 4) { add(.artist, .equals, String(person)) }
            case .select("genre", let name):
                if let genre = genres[name] { add(.genre, .contains, String(genre)) } else if let tag = tags[name] { add(.tag, .contains, String(tag)) }
            case .multiselect(let id, let wanted, let unwanted):
                guard let field = Int(id).flatMap(Field.init), Self.pickable.contains(field) else { continue }
                if !wanted.isEmpty { add(field, .contains, wanted.joined(separator: ",")) }
                if !unwanted.isEmpty { add(field, .lacks, unwanted.joined(separator: ",")) }
            default: continue
            }
        }
    }
}
