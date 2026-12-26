@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@MainActor
struct HonbakoLibraryPreferencesTests {
    private func book(_ key: String, unread: Int = 0, read: Double? = nil, finished: Bool = false,
                      formats: Set<HonbakoBookFormat> = [.online], tags: [String] = []) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: "s", key: key, title: key), isInLibrary: true,
                    lastRead: read.map(Date.init(timeIntervalSince1970:)), unreadChapterCount: unread,
                    finishedReadingAt: finished ? .now : nil, formats: formats, userTags: tags)
    }

    @Test("The covers waited for at launch are the first ones the shelf shows, in its order and under its filters")
    func firstBooksFollowTheShelf() throws {
        let name = "first-books-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let library = HonbakoLibrarySnapshot(saved: [
            book("a", read: 50), book("done", read: 40, finished: true), book("b", unread: 2, read: 30, formats: [.cbz], tags: ["Later"]),
            book("c", unread: 9), book("d", formats: [.cbz])
        ], recent: [], userTags: ["Later"])
        func shown(by positions: [String] = ["s:d", "s:a"]) -> [String] {
            HonbakoLibraryPreferences.firstBooks(4, of: library, positions: positions, defaults: defaults).map(\.manga.key)
        }
        #expect(shown() == ["c", "b", "d", "a"])
        #expect(shown(by: []) == ["c", "b", "a", "d"])
        var order = HonbakoGridOrder(defaults: defaults, key: "order")
        let books = order.books(catalog: [], library: library.saved)
        let shelf = HonbakoLibraryShelves(books: books, stableIDs: order.identifiers)
        #expect(shown(by: []) == (shelf.reading + shelf.finished).prefix(4).map(\.manga.key), "The grid's own order")

        defaults.set(HonbakoLibrarySort.recentlyRead.rawValue, forKey: HonbakoLibrarySort.storageKey)
        #expect(shown(by: []) == ["a", "b", "c", "d"])
        defaults.set(HonbakoBookFormat.cbz.rawValue, forKey: HonbakoLibraryFormatFilter.storageKey)
        #expect(shown() == ["b", "d"])
        defaults.set("later", forKey: HonbakoLibraryTagFilter.storageKey)
        #expect(shown() == ["b"])
        defaults.set("Gone", forKey: HonbakoLibraryTagFilter.storageKey)
        #expect(shown() == ["b", "d"])
    }
}
