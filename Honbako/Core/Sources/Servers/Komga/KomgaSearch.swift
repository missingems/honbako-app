import Foundation
import HonbakoKit

struct KomgaSearch {
    var wishes: [JSON] = []
    var text: String?
    var order = "metadata.titleSort,asc"

    var body: JSON {
        var body: [String: JSON] = ["condition": Self.all([Self.isThere] + wishes)]
        body["fullTextSearch"] = text.map(JSON.text)
        return .fields(body)
    }

    static let isThere = field("deleted", "isFalse")

    static func all(_ wishes: [JSON]) -> JSON { ["allOf": .list(wishes)] }
    static func any(_ wishes: [JSON]) -> JSON { ["anyOf": .list(wishes)] }

    static func field(_ name: String, _ comparison: String, _ value: JSON? = nil, as kind: String = "value") -> JSON {
        var said: [String: JSON] = ["operator": .text(comparison)]
        said[kind] = value
        return .fields([name: .fields(said)])
    }

    private static let orders: KeyValuePairs = [
        "sort.name": "metadata.titleSort", "sort.added": "createdDate", "sort.changed": "lastModifiedDate", "sort.read": "readDate",
        "sort.published": "booksMetadata.releaseDate", "sort.folder": "name", "sort.bookCount": "booksCount", "sort.shuffled": "random",
    ]
    private static let statuses: KeyValuePairs = [
        "ENDED": "status.complete", "ONGOING": "status.ongoing", "ABANDONED": "status.stopped", "HIATUS": "status.paused",
    ]

    static let usualFilters: [HonbakoKit.Filter] = [
        .init("author", NSLocalizedString("filter.author"), .text(placeholder: NSLocalizedString("filter.author"))),
        .init("artist", NSLocalizedString("filter.artist"), .text(placeholder: NSLocalizedString("filter.artist"))),
        .init("sort", NSLocalizedString("sort.title"),
              .sort(orders.map { NSLocalizedString($0.key) }, initial: .init(index: 0, ascending: true))),
        .init("status", NSLocalizedString("status.title"),
              .pickAny(statuses.map { .init($0.key, NSLocalizedString($0.value)) }, canExclude: true)),
    ]

    init(_ filters: [FilterValue], isTag: (String) -> Bool, peopleNamed: (String, _ role: String) async throws -> [JSON]) async throws {
        for filter in filters {
            switch filter {
            case .sort(let chosen):
                let known = Self.orders.indices.contains(chosen.index) ? Self.orders[chosen.index].value : String(order.prefix { $0 != "," })
                order = known + (chosen.ascending ? ",asc" : ",desc")
            case .text(let id, let name) where !name.isEmpty:
                guard let role = ["author": "writer", "artist": "penciller"][id] else { continue }
                let people = try await peopleNamed(name, role)
                if !people.isEmpty { wishes.append(Self.any(people.map { Self.field("author", "is", $0) })) }
            case .select("genre", let name):
                wishes.append(Self.any([Self.field(isTag(name) ? "tag" : "genre", "is", .text(name))]))
            case .multiselect(let id, let wanted, let unwanted):
                guard Self.filters.contains(id), !wanted.isEmpty || !unwanted.isEmpty else { continue }
                let wanted = wanted.compactMap { Self.wish(id, $0, true) }
                wishes.append(unwanted.isEmpty ? Self.any(wanted) : Self.all(wanted + unwanted.compactMap { Self.wish(id, $0, false) }))
            default: continue
            }
        }
    }

    init(wishes: [JSON]) { self.wishes = wishes }

    private static let filters: Set = ["status", "library", "language", "publisher", "genre", "tag", "sharing_label", "age_rating", "release_date"]

    private static func wish(_ filter: String, _ choice: String, _ isWanted: Bool) -> JSON? {
        let same = isWanted ? "is" : "isNot", exists = isWanted ? "isNotNull" : "isNull"
        switch filter {
        case "status":
            return statuses.contains { $0.key == choice } ? field("seriesStatus", same, .text(choice)) : nil
        case "library", "language", "publisher":
            let name = filter == "library" ? "libraryId" : filter
            return field(name, choice.isEmpty ? (isWanted ? "isNot" : "is") : same, .text(choice))
        case "genre", "tag", "sharing_label":
            let name = filter == "tag" ? "tag" : "genre"
            return choice.isEmpty ? field(name, exists) : field(name, same, .text(choice))
        case "age_rating":
            if choice == "None" { return field("ageRating", isWanted ? "isNull" : "isNotNull") }
            return Int(choice).map { field("ageRating", same, .int($0)) }
        case "release_date":
            if choice.isEmpty { return field("releaseDate", exists) }
            guard let year = Int(choice) else { return nil }
            func released(_ comparison: String, _ day: String) -> JSON {
                field("releaseDate", comparison, .text(day + "T00:00:00Z"), as: "dateTime")
            }
            return isWanted
                ? all([released("after", "\(year - 1)-12-31"), released("before", "\(year + 1)-01-01")])
                : any([released("after", "\(year)-12-31"), released("before", "\(year)-01-01"), field("releaseDate", "isNull")])
        default: return nil
        }
    }
}
