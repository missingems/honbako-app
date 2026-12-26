import Foundation
import Testing
@testable import HonbakoKit

struct SourceTests {
    private struct Bare: SourceProvider {
        func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch {
            .init(entries: [.init(sourceKey: "wrong", key: "a", title: query ?? "")], hasNextPage: true)
        }

        func refreshBook(manga: Manga, needsDetails: Bool, needsChapters: Bool) async throws -> Manga {
            Manga(sourceKey: "other", key: "other-key", title: "", description: "", authors: ["New author"],
                  chapters: needsChapters ? [.init(key: "c1")] : nil, status: .completed)
        }

        func loadPages(manga: Manga, chapter: Chapter) async throws -> [Page] {
            [.init(.written(chapter.key))]
        }
    }

    private actor Full: SourceProvider {
        nonisolated var offersListings: Bool { true }
        private(set) var heard: [String] = []

        func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch { .init(entries: []) }
        func refreshBook(manga: Manga, needsDetails: Bool, needsChapters: Bool) async throws -> Manga { manga }
        func loadPages(manga: Manga, chapter: Chapter) async throws -> [Page] { [] }
        func availableListings() async throws -> [Listing] { [.init(id: "popular", name: "Popular")] }
        func browseBooks(listing: Listing, page: Int) async throws -> BookBatch {
            .init(entries: [.init(sourceKey: "", key: listing.id, title: "\(page)")])
        }
        func availableFilters() async throws -> [Filter] { [.init("genre", "Genre", .pickAny([], canExclude: true))] }
        func settingChanged(notification: String) async throws { heard.append(notification) }
        func settingSections() async throws -> [SettingSection] {
            [.init("Server", rows: [
                .init("server", control: .text(.init(.webAddress, placeholder: "Address"), initial: "https://example.com")),
                .init("dark", control: .toggle()),
            ])]
        }
    }

    private func source(_ provider: any SourceProvider = Bare()) -> Source {
        Source(key: "stub-\(UUID().uuidString)", name: "Stub",
               fixedFilters: [.init("author", "Author", .text(placeholder: "Name"))], provider: provider)
    }

    @Test("Every book carries its source's key, whatever the connector wrote")
    func stamped() async throws {
        let bare = source(), full = source(Full())
        let found = try await bare.searchBooks(query: "q", page: 1)
        #expect(found.entries.map(\.sourceKey) == [bare.key])
        #expect(found.entries.map(\.title) == ["q"])
        #expect(found.hasNextPage)
        let listed = try await full.browseBooks(listing: .init(id: "popular", name: "Popular"), page: 3)
        #expect(listed.entries == [.init(sourceKey: full.key, key: "popular", title: "3")])
        #expect(!listed.hasNextPage)
    }

    @Test("Refreshing a book keeps what the source left empty")
    func refreshed() async throws {
        let source = source()
        let book = Manga(sourceKey: source.key, key: "m", title: "Kept", description: "Kept description", authors: ["Old"])
        let news = try await source.refreshBook(manga: book, needsDetails: true, needsChapters: true)
        #expect(news == Manga(sourceKey: source.key, key: "m", title: "Kept", description: "Kept description",
                              authors: ["New author"], chapters: [.init(key: "c1")], status: .completed))
        let details = try await source.refreshBook(manga: news, needsDetails: true, needsChapters: false)
        #expect(details.chapters == news.chapters)
    }

    @Test("A connector has none of what it leaves out")
    func leftOut() async throws {
        let source = source()
        #expect(!source.provider.offersListings)
        #expect(try await source.availableListings().isEmpty)
        #expect(try await source.settingSections().isEmpty)
        #expect(try await source.siteAddress() == nil)
        let listed = try await source.browseBooks(listing: .init(id: "x", name: "X"), page: 1)
        #expect(listed.entries.isEmpty && !listed.hasNextPage)
        await #expect(throws: SourceError.unavailable) {
            try await source.pictureRequest(url: "https://example.com", context: nil)
        }
        await #expect(throws: SourceError.unavailable) {
            try await source.signIn(key: "login", username: "u", password: "p")
        }
        await #expect(throws: SourceError.unavailable) { try await source.signIn(key: "login", cookies: [:]) }
    }

    @Test("Fixed filters come before the connector's own")
    func filters() async throws {
        #expect(try await source().availableFilters().map(\.id) == ["author"])
        #expect(try await source(Full()).availableFilters().map(\.id) == ["author", "genre"])
    }

    @Test("A setting's first value stands in until it is changed")
    func firstValues() async throws {
        let source = source(Full())
        #expect(try await source.settingSections().flatMap(\.rows).map(\.key) == ["server", "dark"])
        #expect(UserDefaults.standard.string(forKey: "\(source.key).server") == "https://example.com")
        #expect(UserDefaults.standard.object(forKey: "\(source.key).dark") == nil)
    }

    @Test("The connector hears when a setting changed")
    func changes() async throws {
        let provider = Full()
        try await source(provider).settingChanged(notification: "refresh")
        #expect(await provider.heard == ["refresh"])
    }

    @Test("Filling a book in never changes which one it is, and empty values change nothing")
    func filled() {
        let book = Manga(sourceKey: "s", key: "k", title: "Title", cover: "a", tags: ["x"], viewer: .vertical)
        let news = Manga(sourceKey: "t", key: "j", title: "", cover: "", tags: [], status: .hiatus,
                         nextUpdateTime: 5, updateStrategy: .never)
        #expect(book.filled(from: news) == Manga(
            sourceKey: "s", key: "k", title: "Title", cover: "a", tags: ["x"], viewer: .vertical,
            status: .hiatus, nextUpdateTime: 5, updateStrategy: .never))
        #expect(book.filled(from: .init(sourceKey: "", key: "", title: "")) == book)
    }

    @Test("An answer belongs to the filter it was given for")
    func answers() {
        #expect(FilterValue.sort(.init(index: 1, ascending: true)).id == "sort")
        #expect(FilterValue.multiselect(id: "genre", included: ["a"], excluded: []).id == "genre")
    }
}
