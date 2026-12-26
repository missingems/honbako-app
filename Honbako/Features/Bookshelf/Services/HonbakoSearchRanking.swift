import HonbakoKit
import Foundation

enum HonbakoSearchRanking {
    struct Group {
        var editions: [HonbakoBook]
        var book: HonbakoBook { editions[0] }
    }

    static func groups(_ books: [HonbakoBook], query: String) -> [Group] {
        var seen: Set<MangaIdentifier> = []
        let query = normalized(query)
        let entries = books.filter { seen.insert($0.id).inserted }.map { Entry($0, query: query) }.sorted(by: precedes)
        var titles: [String: [Int]] = [:]
        var groups: [[Int]] = []
        var authors: [Int: Set<String>] = [:]
        func names(_ index: Int) -> Set<String> {
            if let known = authors[index] { return known }
            let made = Set((entries[index].book.manga.authors ?? []).map(normalized).filter { !$0.isEmpty })
            authors[index] = made
            return made
        }
        for (index, entry) in entries.enumerated() {
            let match = entry.title.count < 3 ? nil : titles[entry.title]?.first { group in
                guard !groups[group].contains(where: { entries[$0].book.sourceKey == entry.book.sourceKey }) else { return false }
                return groups[group].allSatisfy { edition in
                    names(index).isEmpty || names(edition).isEmpty || !names(edition).isDisjoint(with: names(index))
                }
            }
            if let match { groups[match].append(index) } else {
                titles[entry.title, default: []].append(groups.count)
                groups.append([index])
            }
        }
        return groups.map { Group(editions: $0.map { entries[$0].book }) }
    }

    static func normalized(_ value: String) -> String {
        let isPlain = value.utf8.allSatisfy { $0 < 0x80 }
        let folded = isPlain ? value.lowercased() : value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: plainLocale)
        var words = String.UnicodeScalarView()
        var ends = false
        for scalar in folded.unicodeScalars {
            guard isWordPart(scalar) else { ends = true; continue }
            if ends {
                if !scalar.isASCII, (" " + String(scalar)).count == 1 { continue }
                if !words.isEmpty { words.append(" ") }
                ends = false
            }
            words.append(scalar)
        }
        return String(words)
    }

    private static let plainLocale = Locale(identifier: "en_US_POSIX")

    private static func isWordPart(_ scalar: Unicode.Scalar) -> Bool {
        guard scalar.isASCII else { return CharacterSet.alphanumerics.contains(scalar) }
        return ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || ("A"..."Z").contains(scalar)
    }

    private struct Entry {
        let book: HonbakoBook
        let title: String
        let match: Int
        let isLocal: Bool
        let availability: Int

        init(_ book: HonbakoBook, query: String) {
            self.book = book
            title = HonbakoSearchRanking.normalized(book.title)
            match = query.isEmpty || title == query ? 0 : title.hasPrefix(query) ? 1 : title.contains(query) ? 2 : 3
            isLocal = book.sourceKey == FilesSource.key
            if let chapters = book.manga.chapters, !chapters.isEmpty {
                availability = chapters.contains { !$0.locked } ? 0 : 2
            } else { availability = 1 }
        }
    }

    private static func precedes(_ lhs: Entry, _ rhs: Entry) -> Bool {
        if lhs.match != rhs.match { return lhs.match < rhs.match }
        if lhs.book.isInLibrary != rhs.book.isInLibrary { return lhs.book.isInLibrary }
        if lhs.book.hasUnfinishedBookmark != rhs.book.hasUnfinishedBookmark { return lhs.book.hasUnfinishedBookmark }
        if lhs.isLocal != rhs.isLocal { return lhs.isLocal }
        if lhs.availability != rhs.availability { return lhs.availability < rhs.availability }
        let titleOrder = lhs.title.compare(rhs.title)
        if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
        if lhs.book.sourceKey != rhs.book.sourceKey { return lhs.book.sourceKey < rhs.book.sourceKey }
        return lhs.book.manga.key < rhs.book.manga.key
    }
}

@MainActor
final class HonbakoLibraryMatches {
    private var library: [HonbakoBook] = []
    private var names: [(title: String, author: String?)] = []
    private var query: String?
    private var found: [HonbakoBook] = []

    func books(matching query: String, in library: [HonbakoBook]) -> [HonbakoBook] {
        let isSame = library == self.library
        if isSame, query == self.query { return found }
        if !isSame {
            self.library = library
            names = library.map { (HonbakoSearchRanking.normalized($0.title), $0.author.map(HonbakoSearchRanking.normalized)) }
        }
        self.query = query
        let text = HonbakoSearchRanking.normalized(query)
        var ranked: [[HonbakoBook]] = Array(repeating: [], count: 4)
        if !text.isEmpty {
            for (book, name) in zip(library, names) {
                if name.title == text { ranked[0].append(book) }
                else if name.title.hasPrefix(text) { ranked[1].append(book) }
                else if name.title.contains(text) { ranked[2].append(book) }
                else if name.author?.contains(text) == true { ranked[3].append(book) }
            }
        }
        found = ranked.flatMap { $0 }
        return found
    }
}
