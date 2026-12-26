@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoLibraryShelfOutlineTests {
    @Test("Nothing is remembered before the shelf has loaded once")
    func unknownBeforeFirstLoad() throws {
        let defaults = try #require(UserDefaults(suiteName: "HonbakoLibraryShelfOutlineTests.unknown"))
        defaults.removePersistentDomain(forName: "HonbakoLibraryShelfOutlineTests.unknown")
        #expect(HonbakoLibraryShelfOutline.load(from: defaults) == nil)
    }

    @Test("The shelf's number of books survives a relaunch")
    func roundTrip() throws {
        let suite = "HonbakoLibraryShelfOutlineTests.roundTrip"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let outline = HonbakoLibraryShelfOutline(bookCount: 6, hardbacks: [false, true, true])
        outline.save(to: defaults)
        #expect(HonbakoLibraryShelfOutline.load(from: defaults) == outline)
        #expect((0..<6).map(outline.isHardback) == [false, true, true, false, false, false])
    }

    @Test("An outline saved with one heading per kind of book loads as one run")
    func olderOutlineAddsUp() throws {
        let suite = "HonbakoLibraryShelfOutlineTests.older"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([["kind": "guide", "count": 2], ["kind": "epub", "count": 1], ["kind": "mixed", "count": 3]],
            forKey: HonbakoLibraryShelfOutline.storageKey)
        #expect(HonbakoLibraryShelfOutline.load(from: defaults)?.bookCount == 6)
    }

    @Test("The outline counts every book on the shelf")
    func singleRun() {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "outline-test", key: "one", title: "One"),
            isInLibrary: true)
        let outline = HonbakoLibraryShelfOutline(shelves: HonbakoLibraryShelves(books: [book]))
        #expect(outline.bookCount == 1)
    }

    @Test("An empty shelf remembers no stand-ins")
    func emptyShelf() throws {
        let suite = "HonbakoLibraryShelfOutlineTests.empty"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        HonbakoLibraryShelfOutline(shelves: HonbakoLibraryShelves()).save(to: defaults)
        let loaded = try #require(HonbakoLibraryShelfOutline.load(from: defaults))
        #expect(loaded.bookCount == 0)
    }
}
