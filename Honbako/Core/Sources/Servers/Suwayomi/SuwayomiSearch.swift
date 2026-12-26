import Foundation
import HonbakoKit

struct SuwayomiSearch {
    private var wishes: [JSON] = []
    private var order = orders[usualOrder], isAscending = false

    private enum Order {
        case there(String)
        case here(@Sendable (JSON) -> Double)
    }

    private static let usualOrder = 3
    private static let orders: [Order] = [
        .here { $0.unreadCount.number ?? 0 },
        .here { $0.chapters.totalCount.number ?? 0 },
        .there("TITLE"),
        .there("IN_LIBRARY_AT"),
        .here { $0.lastReadChapter.lastReadAt.text.flatMap(Double.init) ?? 0 },
        .there("LAST_FETCHED_AT"),
        .here { $0.latestUploadedChapter.uploadDate.text.flatMap(Double.init) ?? 0 },
    ]
    private static let orderNames = ["sort.unreadCount", "sort.chapterCount", "sort.seriesTitle", "sort.added", "sort.lastRead",
                                     "sort.updated", "sort.chapterAdded"]
    private static let statuses: KeyValuePairs = [
        "UNKNOWN": "general.unknown", "ONGOING": "status.ongoing", "COMPLETED": "status.complete", "LICENSED": "status.licensed",
        "PUBLISHING_FINISHED": "status.fullyPublished", "CANCELLED": "status.stopped", "ON_HIATUS": "status.paused",
    ]

    static let usualFilters: [Filter] = [
        .init("author", NSLocalizedString("filter.author"), .text(placeholder: NSLocalizedString("filter.author.hint"))),
        .init("artist", NSLocalizedString("filter.artist"), .text(placeholder: NSLocalizedString("filter.artist.hint"))),
    ]

    static var libraryFilters: [Filter] {
        [
            .init("sort", NSLocalizedString("sort.title"),
                  .sort(orderNames.map { NSLocalizedString($0) }, initial: .init(index: usualOrder, ascending: false))),
            .init("status", NSLocalizedString("status.title"),
                  .pickAny(statuses.map { .init($0.key, NSLocalizedString($0.value)) }, canExclude: true)),
        ]
    }

    init(_ text: String?, _ filters: [FilterValue]) {
        func has(_ part: String, _ words: String) -> JSON { .fields([part: ["includesInsensitive": .text(words)]]) }
        if let text, !text.isEmpty {
            wishes.append(["or": .list(["title", "url", "artist", "author", "description"].map { has($0, text) })])
        }
        for filter in filters {
            switch filter {
            case .sort(let chosen) where Self.orders.indices.contains(chosen.index):
                (order, isAscending) = (Self.orders[chosen.index], chosen.ascending)
            case .sort(let chosen): isAscending = chosen.ascending
            case .text("author", let name): wishes.append(has("author", name))
            case .text("artist", let name): wishes.append(has("artist", name))
            case .select("genre", let name): wishes.append(has("genre", name))
            case .select("category", let id):
                wishes.append(id == "0" ? ["categoryId": ["isNull": true]] : Int(id).map { ["categoryId": ["equalTo": .int($0)]] } ?? [:])
            case .multiselect("genre", let wanted, let unwanted):
                wishes += wanted.map { has("genre", $0) } + unwanted.map { ["genre": ["notIncludesInsensitive": .text($0)]] }
            case .multiselect("status", let wanted, let unwanted):
                for (comparison, picked) in [("in", wanted), ("notEqualToAny", unwanted)] {
                    let known = picked.filter { status in Self.statuses.contains { $0.key == status } }
                    if !known.isEmpty { wishes.append(["status": .fields([comparison: .texts(known)])]) }
                }
            default: continue
            }
        }
    }

    var question: SuwayomiServer.Question {
        var about: [String: JSON] = [:]
        if !wishes.isEmpty { about["wanted"] = ["and": .list(wishes)] }
        if case .there(let name) = order { (about["key"], about["way"]) = (.text(name), isAscending ? "ASC" : "DESC") }
        return .init("""
            query HonbakoLibrary($wanted: MangaFilterInput, $key: MangaOrderBy, $way: SortOrder) {
              mangas(orderByType: $way, orderBy: $key, filter: $wanted, condition: {inLibrary: true}) {
                nodes {
                  id title author artist thumbnailUrl
                  downloadCount unreadCount inLibraryAt
                  lastReadChapter { lastReadAt }
                  latestFetchedChapter { fetchedAt }
                  latestUploadedChapter { uploadDate }
                  chapters { totalCount }
                }
              }
            }
            """, about: .fields(about))
    }

    func ordered(_ books: [JSON]) -> [JSON] {
        guard case .here(let place) = order else { return books }
        let books = books.sorted { place($0) < place($1) }
        return isAscending ? books : books.reversed()
    }
}
