import Foundation

@MainActor
struct HonbakoGridOrder {
    private(set) var identifiers: [String]
    private let defaults: UserDefaults?
    private let key: String

    init(defaults: UserDefaults? = .standard, key: String = "Sumi.Grid.Order.v1") {
        self.defaults = defaults
        self.key = key
        var seen: Set<String> = []
        identifiers = (defaults?.stringArray(forKey: key) ?? []).filter { seen.insert($0).inserted }
    }

    mutating func books(catalog: [HonbakoBook], library: [HonbakoBook]) -> [HonbakoBook] {
        let candidates = catalog + library.sorted { $0.presentation.id < $1.presentation.id }
        var seen = Set(identifiers)
        let additions = candidates.map { $0.presentation.id }.filter { seen.insert($0).inserted }
        if !additions.isEmpty {
            identifiers.append(contentsOf: additions)
            defaults?.set(identifiers, forKey: key)
        }

        var available: [String: HonbakoBook] = [:]
        for book in candidates where available[book.presentation.id] == nil {
            available[book.presentation.id] = book
        }
        let progress = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { identifier in
            guard let book = available[identifier] else { return nil }
            guard let saved = progress[book.id] else { return book }
            return HonbakoBook(manga: book.manga, chapterLabel: saved.chapterLabel,
                            pageLabel: saved.pageLabel, progress: saved.progress,
                            isInLibrary: true, lastRead: saved.lastRead, bookmark: saved.bookmark,
                            resumeDeviceLabel: saved.resumeDeviceLabel, lastReadPage: saved.lastReadPage,
                            releaseDate: saved.releaseDate, releaseYear: saved.releaseYear,
                            unreadChapterCount: saved.unreadChapterCount, readChapterCount: saved.readChapterCount,
                            latestUnreadChapterDate: saved.latestUnreadChapterDate, finishedReadingAt: saved.finishedReadingAt,
                            volumeCount: saved.volumeCount, itemsAreChapters: saved.itemsAreChapters, formats: saved.formats,
                            lastReadChapter: saved.lastReadChapter, userTags: saved.userTags)
        }
    }
}
