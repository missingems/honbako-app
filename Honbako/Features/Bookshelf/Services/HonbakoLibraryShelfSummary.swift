import HonbakoKit
import Foundation

struct HonbakoLibraryShelfSummary: Equatable, Sendable {
    struct Chapter: Sendable {
        let key: String
        let number: Double?
        let volume: Double?
        let language: String
        let scanlator: String?
        let locked: Bool
        let uploaded: Date?
        let completedAt: Date?
    }

    let unreadCount: Int
    let readCount: Int
    let latestUnreadDate: Date?
    let finishedAt: Date?
    let itemCount: Int

    init(status: HonbakoKit.PublishingStatus, chapters: [Chapter], language: String?, scanlators: [String]? = nil) {
        var codes: [String: String] = [:]
        func code(_ language: String) -> String {
            if let known = codes[language] { return known }
            let code = HonbakoChapterLanguage.normalized(language) ?? ""
            codes[language] = code
            return code
        }
        let selectedLanguage = HonbakoChapterLanguage.normalized(language)
        let selectedScanlators = scanlators.flatMap { $0.isEmpty ? nil : Set($0) }
        let eligible = chapters.filter {
            (selectedLanguage == nil || code($0.language) == selectedLanguage)
                && (selectedScanlators == nil || selectedScanlators?.contains($0.scanlator ?? "") == true)
        }
        let effectiveLanguage = selectedLanguage ?? eligible.reduce(into: [String: Int]()) { $0[code($1.language), default: 0] += 1 }
            .max { lhs, rhs in lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value }?.key
        var items: [Item: Reading] = [:]
        for chapter in eligible where effectiveLanguage == nil || code(chapter.language) == effectiveLanguage {
            items[Item(chapter), default: .init()].add(chapter)
        }
        itemCount = items.count
        let unread = items.values.filter { $0.completedAt == nil }
        let availableUnread = unread.filter(\.isAvailable)
        unreadCount = availableUnread.count
        readCount = items.count - unread.count
        latestUnreadDate = availableUnread.compactMap(\.uploaded).max()
        finishedAt = status == .completed && unread.isEmpty ? items.values.compactMap(\.completedAt).max() : nil
    }

    private enum Item: Hashable {
        case number(Double, volume: Double)
        case key(String)

        init(_ chapter: Chapter) {
            self = chapter.number.map { .number($0, volume: chapter.volume ?? 0) } ?? .key(chapter.key)
        }
    }

    private struct Reading {
        var completedAt: Date?
        var isAvailable = false
        var uploaded: Date?

        mutating func add(_ chapter: Chapter) {
            if let date = chapter.completedAt, date > .distantPast { completedAt = max(completedAt ?? date, date) }
            guard !chapter.locked else { return }
            isAvailable = true
            if let date = chapter.uploaded { uploaded = max(uploaded ?? date, date) }
        }
    }

    static func readingOrder(_ books: [HonbakoBook], stableIDs: [String]) -> [HonbakoBook] {
        let positions = Dictionary(stableIDs.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return books.filter { $0.finishedReadingAt == nil }.sorted {
            if $0.unreadChapterCount != $1.unreadChapterCount { return $0.unreadChapterCount > $1.unreadChapterCount }
            let lhsDate = $0.latestUnreadChapterDate ?? .distantPast
            let rhsDate = $1.latestUnreadChapterDate ?? .distantPast
            if lhsDate != rhsDate { return lhsDate > rhsDate }
            let leftID = "\($0.sourceKey):\($0.manga.key)"
            let rightID = "\($1.sourceKey):\($1.manga.key)"
            let left = positions[leftID] ?? .max
            let right = positions[rightID] ?? .max
            return left == right ? leftID < rightID : left < right
        }
    }

    static func recentlyReadOrder(_ books: [HonbakoBook], stableIDs: [String]) -> [HonbakoBook] {
        let usual = readingOrder(books, stableIDs: stableIDs)
        let rank = Dictionary(usual.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        return usual.sorted {
            switch ($0.lastRead, $1.lastRead) {
            case let (left?, right?) where left != right: return left > right
            case (.some, nil): return true
            case (nil, .some): return false
            default: return rank[$0.id, default: .max] < rank[$1.id, default: .max]
            }
        }
    }

    static func finishedOrder(_ books: [HonbakoBook], hidden: Bool) -> [HonbakoBook] {
        guard !hidden else { return [] }
        return books.filter { $0.finishedReadingAt != nil }.sorted {
            let left = $0.finishedReadingAt ?? .distantPast
            let right = $1.finishedReadingAt ?? .distantPast
            if left != right { return left > right }
            return "\($0.sourceKey):\($0.manga.key)" < "\($1.sourceKey):\($1.manga.key)"
        }
    }
}
