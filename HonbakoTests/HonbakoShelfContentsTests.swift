@testable import Honbako
import Combine
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite("Shelf contents") struct HonbakoShelfContentsTests {
    @MainActor private final class Shelf {
        var snapshot: HonbakoLibrarySnapshot
        init(_ snapshot: HonbakoLibrarySnapshot) { self.snapshot = snapshot }
    }

    private func book(_ key: String, tags: [String] = [], lastRead: TimeInterval? = nil) -> HonbakoBook {
        HonbakoBook(manga: .init(sourceKey: "a", key: key, title: "Book \(key)"), isInLibrary: true,
                    lastRead: lastRead.map(Date.init(timeIntervalSince1970:)), userTags: tags)
    }

    private func store(_ shelf: Shelf) -> HonbakoLibraryStore {
        HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in }, snapshotLoader: { shelf.snapshot })
    }

    @Test("A refresh that changes nothing, and a search, pass the shelf by; a new book doesn't")
    func quiet() async {
        let shelf = Shelf(.init(saved: [book("1")], recent: []))
        let store = store(shelf), contents = HonbakoShelfContents(store)
        #expect(contents.loadState == .loading && contents.library.isEmpty)
        await store.refresh()
        #expect(contents.loadState == .loaded && contents.library.map(\.manga.key) == ["1"])
        var heard = 0
        let listening = contents.objectWillChange.sink { heard += 1 }
        defer { listening.cancel() }
        await store.refresh()
        store.search(query: "moon")
        store.cancelSearch(clearingResults: true)
        #expect(heard == 0)
        shelf.snapshot = .init(saved: [book("1"), book("2")], recent: [])
        await store.refresh()
        #expect(heard > 0 && contents.library.count == 2)
    }

    @Test("A screen that asks in the middle of a change isn't left with the old answer")
    func askedMeanwhile() async {
        let shelf = Shelf(.init(saved: [book("1", tags: ["Later"], lastRead: 10)], recent: [], userTags: ["Later"]))
        let store = store(shelf), contents = HonbakoShelfContents(store)
        let screen = contents.objectWillChange.sink { [unowned contents] in
            _ = (contents.tintBooks(tag: nil), contents.ids, contents.formats, contents.tagChips(remembering: ""))
        }
        defer { screen.cancel() }
        await store.refresh()
        #expect(contents.tintBooks(tag: nil).map(\.manga.key) == ["1"])
        #expect(contents.ids.count == 1)
        #expect(contents.tagChips(remembering: "").count == 1)
    }

    @Test("What is worked out over the library follows it and the tags")
    func follows() async {
        let shelf = Shelf(.init(saved: [book("1", tags: ["Later"], lastRead: 10), book("2", lastRead: 20)], recent: [], userTags: ["Later"]))
        let store = store(shelf), contents = HonbakoShelfContents(store)
        #expect(contents.tag(for: "Gone") == "Gone", "A stored tag counts until the library has loaded")
        #expect(contents.tagChips(remembering: "Gone") == [.tag("Gone")] && contents.tagChips(remembering: "").isEmpty)
        await store.refresh()
        #expect(contents.ids == Set(store.library.map(\.id)))
        #expect(contents.tag(for: "Gone") == nil && contents.tag(for: "later") == "Later")
        #expect(contents.tagChips(remembering: "Gone") == [.tag("Later")])
        #expect(contents.tintBooks(tag: nil).map(\.manga.key) == ["2", "1"], "The book last read leads")
        #expect(contents.tintBooks(tag: "Later").map(\.manga.key) == ["1"])
        shelf.snapshot = .init(saved: [book("2", lastRead: 20), book("3", tags: ["New"])], recent: [], userTags: ["Later", "New"])
        await store.refresh()
        #expect(contents.ids.count == 2 && contents.tag(for: "Later") == nil)
        #expect(contents.tagChips(remembering: "") == [.tag("New")])
        #expect(contents.tintBooks(tag: nil).map(\.manga.key) == ["2", "3"])
    }

    @Test("A tile is drawn again for what it shows, and for nothing else")
    func tiles() {
        func tile(_ book: HonbakoBook, lifted: Bool = false, tags: [String]? = ["Later"], removes: Bool = true) -> HonbakoShelfTile {
            HonbakoShelfTile(book: book, isLifted: lifted, openBook: { _, _ in }, remove: removes ? { _ in } : nil,
                tagging: tags.map { HonbakoBookTagging(tags: $0, setTag: { _, _, _ in }, newTag: { _ in }, editTags: { _ in }) })
        }
        let plain = book("1")
        #expect(tile(plain) == tile(book("1")))
        #expect(tile(plain) != tile(book("1", tags: ["Later"])))
        #expect(tile(plain) != tile(HonbakoBook(manga: plain.manga, isInLibrary: true, unreadChapterCount: 2, volumeCount: 5)))
        #expect(tile(plain) != tile(plain, lifted: true))
        #expect(tile(plain) != tile(plain, tags: ["Later", "New"]))
        #expect(tile(plain) != tile(plain, tags: nil))
        #expect(tile(plain) != tile(plain, removes: false))

        let insertion = HonbakoLibraryInsertionState()
        let site = HonbakoDebugCatalog.source
        func found(opening: String? = nil, saved: Bool = false, source: HonbakoKit.Source? = nil, languages: Bool = false,
                   adds: Bool = true) -> HonbakoSourceBrowseTile {
            HonbakoSourceBrowseTile(book: plain, openingBookID: opening, insertion: insertion, isInLibrary: saved,
                                    source: source, offersLanguages: languages, add: adds ? { _ in } : nil, openBook: { _, _ in })
        }
        #expect(found() == found())
        #expect(found() != found(opening: "a:1") && found() != found(saved: true) && found() != found(adds: false))
        #expect(found(source: site) == found(source: site) && found() != found(source: site) && found() != found(languages: true))
    }
}
