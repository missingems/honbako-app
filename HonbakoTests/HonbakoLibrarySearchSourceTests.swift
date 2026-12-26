@testable import Honbako
import HonbakoKit
import Foundation
import Testing

@MainActor
struct HonbakoLibrarySearchSourceTests {
    @Test("Removing a source prevents its delayed search response from restoring rows")
    func removedSourceCannotRepublish() async throws {
        let key = "removed-search-\(UUID().uuidString)"
        let gate = SearchGate()
        let source = source(key: key, gate: gate)
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] }, coverPreparer: { _ in })
        defer { store.cancelSearch(); Task { await gate.release() } }
        store.search(query: "Manga")
        try await wait { await gate.started }
        NotificationCenter.default.post(name: .sourceLeft, object: key)
        try await Task.sleep(for: .milliseconds(20))
        await gate.release()
        try await wait { !store.isSearching }
        #expect(store.searchResults.isEmpty)
        #expect(store.searchSections.isEmpty)
        #expect(store.providerFailures[key] == nil)
    }

    @Test("Removing one visible source preserves the other source's rows and header")
    func pruneOnlyRemovedSource() async throws {
        let firstKey = "first-search-\(UUID().uuidString)"
        let otherKey = "other-search-\(UUID().uuidString)"
        let first = source(key: firstKey)
        let other = source(key: otherKey)
        let store = HonbakoLibraryStore(searchSourceLoader: { [first, other] }, coverPreparer: { _ in })
        defer { store.cancelSearch() }
        store.search(query: "Manga")
        try await wait { !store.isSearching && store.searchResults.count == 2 }
        #expect(Set(store.searchSections.map(\.sourceKey)) == [firstKey, otherKey])
        NotificationCenter.default.post(name: .sourceLeft, object: firstKey)
        try await wait { store.searchResults.count == 1 }
        #expect(store.searchResults.first?.sourceKey == otherKey)
        #expect(store.searchSections.map(\.sourceKey) == [otherKey])
    }

    @Test("A search is done once every source has given its list, and asks about no book by itself")
    func listsOnly() async throws {
        let fastKey = "a-fast-search-\(UUID())", slowKey = "b-slow-search-\(UUID())"
        let gate = SearchGate()
        let fast = source(key: fastKey, count: 3, describes: false), slow = source(key: slowKey, gate: gate, count: 2, describes: false)
        let store = HonbakoLibraryStore(searchSourceLoader: { [fast, slow] }, coverPreparer: { _ in })
        defer { store.cancelSearch(); Task { await gate.release() } }
        store.search(query: "Manga")
        try await wait { store.searchResults.count == 3 }
        #expect(store.isSearching, "One source is still looking")
        #expect(store.searchResults.map(\.manga.key) == ["manga-0", "manga-1", "manga-2"])
        #expect(store.searchedSource(for: fastKey) === fast, "A tile at rest can ask its source")
        await gate.release()
        try await wait { !store.isSearching }
        #expect(store.searchSections.map(\.sourceKey) == [fastKey, slowKey])
        #expect(store.searchResults.map(\.manga.key) == ["manga-0", "manga-1", "manga-2", "manga-0", "manga-1"],
                "Nothing already shown moves")
        for source in [fast, slow] { #expect(await (source.provider as? SearchRunner)?.updates == 0) }
    }

    @Test("Covers get a moment before the first rows show")
    func warmsCovers() async throws {
        let source = source(key: "covers-first-search-\(UUID())", count: 20)
        let covers = SearchGate()
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] }, coverPreparer: { books in
            if !books.isEmpty { await covers.wait() }
        })
        defer { store.cancelSearch(); Task { await covers.release() } }
        store.search(query: "Manga")
        try await wait { await covers.started }
        #expect(store.searchResults.isEmpty)
        #expect(store.isSearching)
        await covers.release()
        try await wait { !store.isSearching }
        #expect(store.searchResults.count == 20)
    }

    @Test("A book found to have nothing to read is left out of the next search, never taken from under the finger")
    func leavesOutUnreadable() async throws {
        let key = "unreadable-search-\(UUID())"
        let source = source(key: key, count: 2, describes: false)
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] }, coverPreparer: { _ in })
        defer { store.cancelSearch() }
        store.search(query: "Manga")
        try await wait { !store.isSearching }
        #expect(store.searchResults.count == 2)
        let empty = try #require(store.searchResults.first)
        _ = await HonbakoPublicationLoader.shared.publication(of: empty, from: source)
        #expect(store.searchResults.count == 2)
        store.search(query: "Manga")
        try await wait { !store.isSearching }
        #expect(store.searchResults.map(\.manga.key) == ["manga-1"])
    }

    private func source(key: String, gate: SearchGate? = nil, count: Int = 1, describes: Bool = true) -> HonbakoKit.Source {
        let manga = (0..<count).map { index in HonbakoKit.Manga(sourceKey: key,
            key: count == 1 ? "manga" : "manga-\(index)", title: "Shared Manga \(index)",
            cover: "https://example.com/cover.jpg", authors: ["Author"], chapters: describes ? [.init(key: "chapter", language: "en")] : nil,
            status: describes ? .ongoing : .unknown) }
        return .init(key: key, name: key, version: 1, languages: ["en"], contentRating: .safe,
                     provider: SearchRunner(manga: manga, gate: gate))
    }

    private func wait(_ predicate: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await predicate()), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await predicate())
    }

    private actor SearchGate {
        private(set) var started = false
        private var released = false
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async {
            started = true
            if released { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func release() { released = true; continuation?.resume(); continuation = nil }
    }

    private actor SearchRunner: HonbakoKit.SourceProvider {
        nonisolated var offersListings: Bool { true }
        let manga: [HonbakoKit.Manga]
        let gate: SearchGate?
        private(set) var updates = 0
        init(manga: [HonbakoKit.Manga], gate: SearchGate?) { self.manga = manga; self.gate = gate }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            await gate?.wait()
            return .init(entries: manga, hasNextPage: false)
        }
        func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
            .init(entries: manga, hasNextPage: false)
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
            updates += 1
            return manga
        }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }
}
