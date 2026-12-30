@testable import Honbako
import Combine
import HonbakoKit
import SwiftUI
import os
import Testing
import UIKit

private actor HomeStubRunner: HonbakoKit.SourceProvider {
    nonisolated let offersListings: Bool
    let popular: [[HonbakoKit.Manga]]
    let latest: [HonbakoKit.Manga]?
    var failure: Error?
    var delay: Duration?
    private(set) var requests: [String] = []
    private(set) var asked: [String] = []

    private(set) var searches: [(query: String?, filters: [HonbakoKit.FilterValue])] = []
    let searchFilters: [HonbakoKit.Filter]

    init(popular: [[HonbakoKit.Manga]], latest: [HonbakoKit.Manga]? = nil, failure: Error? = nil,
         providesListings: Bool = true, filters: [HonbakoKit.Filter] = []) {
        self.popular = popular
        self.latest = latest
        self.failure = failure
        searchFilters = filters
        offersListings = providesListings
    }

    func availableFilters() async throws -> [HonbakoKit.Filter] {
        asked.append("filters")
        return searchFilters
    }

    func setFailure(_ error: Error?) { failure = error }
    func setDelay(_ delay: Duration?) { self.delay = delay }

    func availableListings() async throws -> [HonbakoKit.Listing] {
        var listings = [HonbakoKit.Listing(id: "popular", name: "Popular")]
        if latest != nil { listings.append(.init(id: "latest", name: "Latest")) }
        return listings
    }

    func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
        requests.append("\(listing.id).\(page)")
        if let delay { try await Task.sleep(for: delay) }
        if let failure { throw failure }
        if listing.id == "latest" { return .init(entries: page == 1 ? latest ?? [] : [], hasNextPage: false) }
        guard popular.indices.contains(page - 1) else { return .init(entries: [], hasNextPage: false) }
        return .init(entries: popular[page - 1], hasNextPage: page < popular.count)
    }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        requests.append("search.\(page)")
        asked.append("search.\(page)")
        searches.append((query, filters))
        if let delay { try await Task.sleep(for: delay) }
        if let failure { throw failure }
        var pages = popular
        if let query { pages = pages.map { $0.filter { $0.title.localizedStandardContains(query) } } }
        guard pages.indices.contains(page - 1) else { return .init(entries: [], hasNextPage: false) }
        return .init(entries: pages[page - 1], hasNextPage: page < pages.count)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
}

private actor SlowlyDescribedRunner: HonbakoKit.SourceProvider {
    nonisolated var offersListings: Bool { true }
    let books: [HonbakoKit.Manga]
    private var failures: Int
    private(set) var requests: [String] = []
    private(set) var questions = 0
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(books: [HonbakoKit.Manga], failures: Int = 0) {
        self.books = books
        self.failures = failures
    }

    func describe() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func availableListings() async throws -> [HonbakoKit.Listing] {
        questions += 1
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        if questions <= failures { throw URLError(.timedOut) }
        return [.init(id: "latest", name: "Latest")]
    }

    func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
        requests.append(listing.id)
        return .init(entries: books, hasNextPage: false)
    }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        requests.append("search")
        return .init(entries: books, hasNextPage: false)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
}

private actor GuardedRunner: HonbakoKit.SourceProvider {
    nonisolated var offersListings: Bool { true }
    private(set) var requests: [String] = []
    private(set) var listingQuestions = 0
    private(set) var filterQuestions = 0
    private(set) var refusesFilters = true
    private(set) var isReachable = true
    private(set) var holdsFilters = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func setRefusesFilters(_ refuses: Bool) { refusesFilters = refuses }
    func setReachable(_ reachable: Bool) { isReachable = reachable }
    func setHoldsFilters(_ holds: Bool) {
        holdsFilters = holds
        guard !holds else { return }
        waiting.forEach { $0.resume() }
        waiting = []
    }

    func availableListings() async throws -> [HonbakoKit.Listing] {
        listingQuestions += 1
        guard isReachable else { throw URLError(.cannotConnectToHost) }
        return [.init(id: "latest", name: "Latest")]
    }

    func availableFilters() async throws -> [HonbakoKit.Filter] {
        filterQuestions += 1
        if holdsFilters { await withCheckedContinuation { waiting.append($0) } }
        guard isReachable else { throw URLError(.cannotConnectToHost) }
        if refusesFilters { throw URLError(.noPermissionsToReadFile) }
        return [.init("status", "Status", .pickAny(HonbakoKit.Filter.Option.named(["Completed"]), canExclude: false))]
    }

    private func answer(_ request: String) throws -> HonbakoKit.BookBatch {
        requests.append(request)
        guard isReachable else { throw URLError(.cannotConnectToHost) }
        return .init(entries: [.init(sourceKey: "stub", key: "1", title: "Book 1")], hasNextPage: false)
    }

    func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch { try answer(listing.id) }
    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        try answer("search")
    }
    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
}

@MainActor
struct HonbakoHomeSourcesTests {
    private static func manga(_ key: String, source: String = "stub", cover: String? = nil) -> HonbakoKit.Manga {
        .init(sourceKey: source, key: key, title: "Book \(key)", cover: cover)
    }

    private static func source(_ runner: HomeStubRunner, key: String = "stub") -> HonbakoKit.Source {
        .init(key: key, name: "Sample Source", version: 1, contentRating: .safe, provider: runner)
    }

    private static func model(_ source: HonbakoKit.Source, saved: [HonbakoBook] = [],
                              context: HonbakoOpenFailure.Context = .init()) -> HonbakoSourceBrowseModel {
        HonbakoSourceBrowseModel(source: source, saved: { saved }, coverPreparer: { _ in }, contextLoader: { _ in context })
    }

    @Test("Library comes first, then each source that lists books, by name")
    func chipsFollowSources() {
        let chips = HonbakoHomeChip.chips(for: [
            .init(key: "komga.b", name: "Shelf B"), .init(key: "java.1", name: "Alpha"),
            .init(key: "plain", name: "Search Only", providesListings: false),
            .init(key: "java.1", name: "Alpha")
        ])
        #expect(chips == [.library, .source(key: "java.1", name: "Alpha"), .source(key: "komga.b", name: "Shelf B")])
        #expect(chips.first?.id == HonbakoHomeChip.libraryID)
    }

    @Test("With nothing to browse the row is Library alone; importing is in the toolbar")
    func libraryAlone() {
        #expect(HonbakoHomeChip.chips(for: []) == [.library])
        #expect(HonbakoHomeChip.chips(for: [
            .init(key: FilesSource.key, name: "Local Files")
        ]) == [.library])
    }

    @Test("One site in two languages gets a chip for each, told apart by language")
    func sameNameSources() {
        let chips = HonbakoHomeChip.chips(for: [
            .init(key: "java.en", name: "Reader", languages: ["en"]),
            .init(key: "java.ja", name: "Reader", languages: ["ja"])
        ], languageName: { $0.uppercased() })
        #expect(chips.map(\.title).dropFirst() == ["Reader (EN)", "Reader (JA)"])
    }

    private static func site(_ codes: [String], origin: String = "ext", name: String = "Reader") -> [HonbakoHomeSource] {
        codes.map { .init(key: name == "Reader" ? "java.\(origin).\($0)" : "java.\(name).\($0)", name: name, languages: [$0], origin: origin) }
    }

    @Test("A site in several languages is one chip, read in the reader's language first")
    func siteInSeveralLanguages() throws {
        let sources = Self.site(["ja", "en", "zh-hk"]) + [.init(key: "komga", name: "Shelf", languages: ["multi"])]
        let chips = HonbakoHomeChip.chips(for: sources, preferredLanguages: ["ja-JP", "en-SG"], languageName: { $0.uppercased() })
        #expect(chips.map(\.title) == ["Library", "Reader", "Shelf"])
        #expect(chips[1].sourceKey == "java.ext.ja")
        #expect(chips[1].gridTitle == "Reader (JA)")
        #expect(chips[1].sourceKeys == ["java.ext.en", "java.ext.ja", "java.ext.zh-hk"], "By the language's name")

        let chosen = HonbakoHomeChip.chips(for: sources, reading: [chips[1].id: "java.ext.en"], preferredLanguages: ["ja"])
        #expect(chosen[1].sourceKey == "java.ext.en")
        #expect(chosen[1].id == chips[1].id, "The chip stays the same one")
        let gone = HonbakoHomeChip.chips(for: sources, reading: [chips[1].id: "java.ext.fr"], preferredLanguages: ["ja"])
        #expect(gone[1].sourceKey == "java.ext.ja")
    }

    @Test("Only one site from one place shares a chip")
    func sitesKeptApart() {
        #expect(HonbakoHomeChip.chips(for: Self.site(["en"]), preferredLanguages: ["en"]).last == .source(key: "java.ext.en", name: "Reader"))
        #expect(HonbakoHomeChip.chips(for: Self.site(["en", "fr"]) + Self.site(["en", "fr"], origin: "other")).count == 3)
        #expect(HonbakoHomeChip.chips(for: Self.site(["en", "fr"]) + Self.site(["en", "fr"], name: "Another")).count == 3)
        #expect(HonbakoHomeChip.chips(for: [
            .init(key: "a", name: "Reader", languages: ["en"], origin: "ext"), .init(key: "b", name: "Reader", languages: ["en"], origin: "ext")
        ]).count == 3, "Two sources in one language can't be told apart in a list of languages")
        let served = HonbakoHomeChip.chips(for: [
            .init(key: "s.1", name: "Reader (EN)", languages: ["en"], origin: "server"),
            .init(key: "s.2", name: "Reader (PT-BR)", languages: ["pt-BR"], origin: "server")
        ], preferredLanguages: ["en"])
        #expect(served.map(\.title) == ["Library", "Reader"])
    }

    @Test("The first language is the device's own, down to its script and region", arguments: [
        (["zh", "zh-hk"], ["zh-Hant-TW"], 1), (["zh", "zh-hk"], ["zh-Hans-SG"], 0), (["pt", "pt-BR", "en"], ["pt-BR"], 1),
        (["es", "es-419"], ["es-MX"], 0), (["en", "fr"], ["de", "fr"], 1), (["fr", "en"], ["de"], 1), (["ko", "ru"], ["de"], 0)
    ])
    func firstLanguage(codes: [String], preferred: [String], index: Int) {
        #expect(HonbakoHomeSite.firstChoice(among: codes, preferred: preferred) == index)
    }

    @Test("A language chosen in the chip shows that source, and is kept for the next launch")
    func choosingALanguage() async throws {
        let suite = "Honbako.HomeLanguages.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let runner = HomeStubRunner(popular: [[Self.manga("1")]])
        func source(_ id: String, _ language: String) -> HonbakoKit.Source {
            .init(key: SuwayomiExtensionSources.key(server: "suwayomi.test", sourceID: id), name: "Reader (\(language.uppercased()))",
                  languages: [language], contentRating: .safe, provider: runner)
        }
        let box = SourceBox([source("1", "en"), source("2", "fr")])
        let store = HonbakoLibraryStore(searchSourceLoader: { box.sources }, snapshotLoader: { .init(saved: [], recent: []) })
        let home = HonbakoHomeModel(keptIn: defaults)
        await home.reload(from: store)
        try #require(home.chips.count == 2)
        guard case .site(let site) = home.chips[1] else { Issue.record("One chip for both languages"); return }
        let other = try #require(site.languages.first { $0.key != site.key })
        home.select(.site(site.read(in: other)))
        #expect(home.selectionID == site.id)
        #expect(home.selectedSourceKey == other.key)
        let shown = try #require(home.browseModel(for: other.key, store: store))
        #expect(home.selectedChip.gridTitle == "Reader (\(other.name))")
        await home.reload(from: store)
        #expect(home.selectedSourceKey == other.key, "Loading the sources again changes nothing")
        #expect(HonbakoHomeModel(keptIn: defaults).chips == home.chips)
        box.sources.removeAll { $0.key != other.key }
        await home.reload(from: store)
        #expect(home.chips.count == 2 && home.selectedSourceKey == other.key)
    }

    @Test("The chosen chip falls back to Library when its source goes")
    func selectionFallsBack() {
        let chips: [HonbakoHomeChip] = [.library, .source(key: "a", name: "A")]
        #expect(HonbakoHomeChip.selection("source.a", among: chips) == "source.a")
        #expect(HonbakoHomeChip.selection("source.gone", among: chips) == HonbakoHomeChip.libraryID)
    }

    @Test("A chip for each tag on a book, in the reader's tag order, between Library and the sources")
    func tagChips() {
        let books = [
            HonbakoBook(manga: Self.manga("1"), isInLibrary: true, userTags: ["Later", "favourites"]),
            HonbakoBook(manga: Self.manga("2"), isInLibrary: true, userTags: ["Later"])
        ]
        let tags = HonbakoHomeChip.tagChips(tags: ["Favourites", "Unused", "Later"], books: books)
        #expect(tags == [.tag("Favourites"), .tag("Later")], "The reader's order, and no chip for a tag on no book")
        #expect(HonbakoHomeChip.tagChips(tags: ["Unused"], books: books).isEmpty)

        let sources: [HonbakoHomeChip] = [.library, .source(key: "a", name: "A")]
        #expect(HonbakoHomeChip.inserting(tags, into: sources)
            == [.library, .tag("Favourites"), .tag("Later"), .source(key: "a", name: "A")])
        #expect(HonbakoHomeChip.inserting([], into: sources) == sources, "Without tags the row is unchanged")
        #expect(HonbakoHomeChip.tag("Favourites").id == HonbakoHomeChip.tag(" favourites").id)
    }

    @Test("One chip is chosen: a source being browsed, else the shelf's tag, else Library")
    func highlightedChip() {
        let chips: [HonbakoHomeChip] = [.library, .tag("Favourites"), .source(key: "a", name: "A")]
        let library = HonbakoHomeChip.libraryID
        #expect(HonbakoHomeChip.highlighted(selectionID: library, tag: nil, among: chips) == library)
        #expect(HonbakoHomeChip.highlighted(selectionID: library, tag: "favourites", among: chips) == "tag.favourites")
        #expect(HonbakoHomeChip.highlighted(selectionID: "source.a", tag: "Favourites", among: chips) == "source.a")
        #expect(HonbakoHomeChip.highlighted(selectionID: library, tag: "Gone", among: chips) == library)
        #expect(HonbakoHomeChip.highlighted(selectionID: "source.gone", tag: nil, among: chips) == library)
    }

    @Test("The home model lists the store's sources and drops a selection whose source left")
    func homeModelReloads() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")]])
        var sources = [Self.source(runner)]
        let box = SourceBox(sources)
        let store = HonbakoLibraryStore(searchSourceLoader: { box.sources }, snapshotLoader: { .init(saved: [], recent: []) })
        let home = HonbakoHomeModel()
        await home.reload(from: store)
        #expect(home.chips == [.library, .source(key: "stub", name: "Sample Source")])
        home.selectionID = "source.stub"
        #expect(home.browseModel(for: "stub", store: store) != nil)
        sources = []
        box.sources = sources
        await home.reload(from: store)
        #expect(home.chips == [.library])
        #expect(home.selectionID == HonbakoHomeChip.libraryID)
        #expect(home.browseModel(for: "stub", store: store) == nil)
    }

    @MainActor private final class SourceBox {
        var sources: [HonbakoKit.Source]
        init(_ sources: [HonbakoKit.Source]) { self.sources = sources }
    }

    @Test("A source opens on all its titles, each once, with its listings kept for the sheet")
    func allTitles() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1"), Self.manga("2"), Self.manga("1")], [Self.manga("3")]],
                                    latest: [Self.manga("9")])
        let model = Self.model(Self.source(runner))
        #expect(model.phase == .loading)
        await model.load()
        #expect(model.phase == .loaded)
        #expect(model.books.map(\.id.mangaKey) == ["1", "2"])
        #expect(model.nextPage == 2)
        await model.describing?.value
        #expect(model.listings.map(\.id) == ["popular", "latest"])
        #expect(model.listings.map(\.name) == ["Popular", "Latest"])
        #expect(model.options.isDefault)
        #expect(await runner.requests == ["search.1"], "All titles is the source's own empty search, not a listing")
        #expect(model.leadingBooks.first?.id.mangaKey == "1")
    }

    @Test("Choosing a listing shows only that listing, and choosing all titles again goes back")
    func chooseListing() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")], [Self.manga("2")]], latest: [Self.manga("9")])
        var remembered: [HonbakoSourceBrowseOptions] = []
        let model = HonbakoSourceBrowseModel(source: Self.source(runner), saved: { [] }, coverPreparer: { _ in },
                                             contextLoader: { _ in .init() }, remember: { remembered.append($0) })
        await model.load()
        await model.apply(.init(listingID: "latest"))
        #expect(model.books.map(\.id.mangaKey) == ["9"])
        #expect(model.listing?.name == "Latest")
        #expect(model.nextPage == nil)
        await model.apply(.all)
        #expect(model.books.map(\.id.mangaKey) == ["1"])
        #expect(remembered == [.init(listingID: "latest"), .all])
        #expect(await runner.requests == ["search.1", "latest.1", "search.1"])
    }

    @Test("Search and filters go to the source's search with only the changed values")
    func searchWithFilters() async throws {
        let filters: [HonbakoKit.Filter] = [
            .init("sort", "Sort", .sort(["Title", "Newest"], initial: .init(index: 1, ascending: false))),
            .init("status", "Status", .pickOne(HonbakoKit.Filter.Option.named(["Any", "Done"]))),
        ]
        let runner = HomeStubRunner(popular: [[Self.manga("1"), Self.manga("12"), Self.manga("2")]], filters: filters)
        let model = Self.model(Self.source(runner))
        await model.load()
        await model.describing?.value
        #expect(model.filters.map(\.id) == ["sort", "status"])
        var state = HonbakoSourceFilterState(filters: model.filters)
        #expect(state.changed.isEmpty, "Defaults are not sent")
        state.set(.select(id: "status", value: "Done"))
        await model.apply(.init(query: "  Book 1 ", filters: state.changed))
        #expect(model.books.map(\.id.mangaKey) == ["1", "12"])
        let last = try #require(await runner.searches.last)
        #expect(last.query == "Book 1")
        #expect(last.filters == [.select(id: "status", value: "Done")])
        #expect(model.options.query == "Book 1")
    }

    @Test("A search with no results is empty, and a listing the source dropped falls back to all titles")
    func noResultsAndStaleListing() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")]])
        let model = HonbakoSourceBrowseModel(source: Self.source(runner), options: .init(listingID: "gone"),
                                             saved: { [] }, coverPreparer: { _ in }, contextLoader: { _ in .init() })
        await model.load()
        #expect(model.options.listingID == nil)
        #expect(model.phase == .loaded)
        await model.apply(.init(query: "nothing like this"))
        #expect(model.phase == .empty)
        #expect(model.books.isEmpty)
    }

    @Test("A source waits for the covers that the screen shows, no fewer than a phone's and no more than twelve", arguments: [(4, 6), (10, 10), (30, 12)])
    func leadingCovers(shown: Int, prepared: Int) async {
        let runner = HomeStubRunner(popular: [(1...20).map { Self.manga("\($0)") }])
        let asked = OSAllocatedUnfairLock(initialState: [Int]())
        let model = HonbakoSourceBrowseModel(source: Self.source(runner), saved: { [] },
                                             coverPreparer: { books in asked.withLock { $0.append(books.count) } },
                                             contextLoader: { _ in .init() })
        model.screenful = shown
        await model.load()
        #expect(asked.withLock { $0 } == [prepared])
    }

    @Test("A late page from an earlier choice doesn't land in the new one")
    func staleChoiceDropped() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")], [Self.manga("2")]], latest: [Self.manga("9")])
        let model = Self.model(Self.source(runner))
        await model.load()
        await runner.setDelay(.milliseconds(150))
        let more = Task { await model.loadMore() }
        try? await Task.sleep(for: .milliseconds(30))
        await runner.setDelay(nil)
        await model.apply(.init(listingID: "latest"))
        await more.value
        #expect(model.books.map(\.id.mangaKey) == ["9"])
    }

    @Test("The grid pages through the source and stops when it has no more")
    func paging() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")], [Self.manga("2"), Self.manga("1")], [Self.manga("3")]])
        let model = Self.model(Self.source(runner))
        await model.load()
        await model.loadMore()
        #expect(model.books.map(\.id.mangaKey) == ["1", "2"])
        #expect(model.nextPage == 3)
        await model.loadMore()
        #expect(model.books.map(\.id.mangaKey) == ["1", "2", "3"])
        #expect(model.nextPage == nil)
        await model.loadMore()
        #expect(await runner.requests == ["search.1", "search.2", "search.3"])
    }

    private static func page(_ keys: Range<Int>) -> [HonbakoKit.Manga] { keys.map { manga("\($0)") } }

    private static func wait(_ holds: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !(await holds()), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(await holds())
    }

    @Test("The next page is asked for two screens before the end, and never more than one ahead")
    func asksEarly() async throws {
        let runner = HomeStubRunner(popular: [Self.page(0..<30), Self.page(30..<60), Self.page(60..<90)])
        let model = Self.model(Self.source(runner))
        await model.load()
        model.reached(17, screenful: 6)
        #expect(!model.isLoadingMore)
        try await Task.sleep(for: .milliseconds(20))
        #expect(await runner.requests == ["search.1"], "Still two screens to go")
        for index in 18..<24 { model.reached(index, screenful: 6) }
        try await Self.wait { model.books.count == 60 }
        #expect(await runner.requests == ["search.1", "search.2"], "One row of tiles asks once")
        model.reached(29, screenful: 40)
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.books.count == 60, "The page ahead has not been reached yet")
        model.reached(30, screenful: 40)
        try await Self.wait { model.books.count == 90 }
        #expect(model.nextPage == nil)
    }

    @Test("A page that failed is only asked for again by a tap")
    func noRetryByScrolling() async throws {
        let runner = HomeStubRunner(popular: [Self.page(0..<30), Self.page(30..<60)])
        let model = Self.model(Self.source(runner))
        await model.load()
        await runner.setFailure(URLError(.timedOut))
        model.reached(29, screenful: 6)
        try await Self.wait { model.moreFailed }
        await runner.setFailure(nil)
        model.reached(29, screenful: 6)
        try await Task.sleep(for: .milliseconds(20))
        #expect(await runner.requests == ["search.1", "search.2"])
        await model.loadMore()
        #expect(model.books.count == 60)
    }

    @Test("While the first page is loaded again, no page is added to the books it replaces")
    func noNextPageDuringRefresh() async throws {
        let runner = HomeStubRunner(popular: [Self.page(0..<3), Self.page(3..<6), Self.page(6..<9)])
        let model = Self.model(Self.source(runner))
        await model.load()
        await model.loadMore()
        #expect(model.books.count == 6)
        await runner.setDelay(.milliseconds(100))
        let refresh = Task { await model.load() }
        try await Self.wait { await runner.requests.count == 3 }
        await model.loadMore()
        #expect(await runner.requests == ["search.1", "search.2", "search.1"])
        await refresh.value
        #expect(model.books.count == 3 && model.nextPage == 2)
        await model.loadMore()
        #expect(model.books.map(\.id.mangaKey) == ["0", "1", "2", "3", "4", "5"], "The second page follows the first")
    }

    @Test("All titles don't wait for what the source offers, and a remembered listing does")
    func booksBeforeListings() async throws {
        let runner = SlowlyDescribedRunner(books: [Self.manga("1")])
        let model = Self.model(.init(key: "stub", name: "Sample Source", version: 1, contentRating: .safe, provider: runner))
        await model.load()
        #expect(model.phase == .loaded && model.listings.isEmpty && model.describing != nil)
        let latest = Task { await model.apply(.init(listingID: "latest")) }
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.phase == .loading)
        #expect(await runner.requests == ["search"], "The listing isn't known yet")
        await runner.describe()
        await latest.value
        #expect(model.listings.map(\.id) == ["latest"] && model.listing?.name == "Latest")
        #expect(await runner.requests == ["search", "latest"])
        #expect(await runner.questions == 1)
        await model.describing?.value
        #expect(model.describing == nil)
        await model.load()
        #expect(await runner.questions == 1, "Once a session")
    }

    @Test("A source that didn't say what it offers is asked again by the next load")
    func asksAgainAfterFailure() async {
        let runner = SlowlyDescribedRunner(books: [Self.manga("1")], failures: 1)
        await runner.describe()
        let model = Self.model(.init(key: "stub", name: "Sample Source", version: 1, contentRating: .safe, provider: runner))
        await model.load()
        await model.describing?.value
        #expect(model.phase == .loaded && model.listings.isEmpty)
        await model.load()
        await model.describing?.value
        #expect(model.listings.map(\.id) == ["latest"])
    }

    private static func model(_ runner: GuardedRunner) -> HonbakoSourceBrowseModel {
        model(.init(key: "stub", name: "Sample Source", version: 1, contentRating: .safe, provider: runner))
    }

    @Test("A source that won't name its filters is asked for them twice, and for its listings once")
    func refusedFilters() async {
        let runner = GuardedRunner(), model = Self.model(runner)
        for _ in 0..<4 {
            await model.load()
            await model.describing?.value
        }
        #expect(model.listings.map(\.id) == ["latest"] && model.filters.isEmpty)
        #expect(await runner.listingQuestions == 1, "What it did say isn't asked again")
        #expect(await runner.filterQuestions == 2)
        #expect(await runner.requests.count == 4)
    }

    @Test("A listing doesn't wait for the filters")
    func listingBeforeFilters() async throws {
        let runner = GuardedRunner()
        await runner.setHoldsFilters(true)
        let model = HonbakoSourceBrowseModel(source: .init(key: "stub", name: "Sample Source", version: 1, contentRating: .safe, provider: runner),
            options: .init(listingID: "latest"), coverPreparer: { _ in }, contextLoader: { _ in .init() })
        let first = Task { await model.load() }
        try await Self.wait { model.phase == .loaded }
        #expect(await runner.requests == ["latest"])
        let again = Task { await model.load() }
        try await Self.wait { await runner.requests.count == 2 }
        #expect(await runner.requests == ["latest", "latest"])
        await first.value
        await again.value
        #expect(model.describing != nil && model.listing?.name == "Latest")
        #expect(await runner.filterQuestions == 1, "The question already asked is still open")
        await runner.setHoldsFilters(false)
        await model.describing?.value
        #expect(model.describing == nil)
    }

    @Test("Filters that are on wait for the source to name them, once")
    func filtersFirst() async throws {
        let runner = GuardedRunner()
        await runner.setRefusesFilters(false)
        await runner.setHoldsFilters(true)
        let model = Self.model(runner)
        let applied = Task { await model.apply(.init(filters: [.multiselect(id: "status", included: ["Completed"], excluded: [])])) }
        try await Self.wait { await runner.filterQuestions == 1 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(await runner.requests.isEmpty && model.phase == .loading)
        await runner.setHoldsFilters(false)
        await applied.value
        #expect(model.phase == .loaded && model.filters.map(\.id) == ["status"])
        await model.load()
        #expect(await runner.filterQuestions == 1)
        #expect(await runner.requests == ["search", "search"])
    }

    @Test("A source that couldn't be reached says what it offers once it can be")
    func describedAfterReconnecting() async {
        let runner = GuardedRunner(), model = Self.model(runner)
        await runner.setRefusesFilters(false)
        await runner.setReachable(false)
        for _ in 0..<3 {
            await model.load()
            await model.describing?.value
        }
        guard case .failed = model.phase else { Issue.record("It can't be reached"); return }
        #expect(model.listings.isEmpty && model.filters.isEmpty)
        await runner.setReachable(true)
        await model.load()
        await model.describing?.value
        #expect(model.phase == .loaded)
        #expect(model.listings.map(\.id) == ["latest"] && model.filters.map(\.id) == ["status"])
    }

    @Test("Of two choices made at once only the later one is asked for, and once")
    func laterChoiceWins() async {
        let runner = GuardedRunner(), model = Self.model(runner)
        let first = Task { await model.apply(.init(listingID: "latest")) }
        let second = Task { await model.apply(.init(query: "moon")) }
        await first.value
        await second.value
        #expect(model.phase == .loaded && model.options == .init(query: "moon"))
        #expect(await runner.requests == ["search"])
    }

    @Test("A failed next page keeps the books and offers another try")
    func pagingFailure() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")], [Self.manga("2")]])
        let model = Self.model(Self.source(runner))
        await model.load()
        await runner.setFailure(URLError(.timedOut))
        await model.loadMore()
        #expect(model.moreFailed)
        #expect(model.books.count == 1)
        await runner.setFailure(nil)
        await model.loadMore()
        #expect(!model.moreFailed)
        #expect(model.books.count == 2)
    }

    @Test("A source without listings or filters offers only search")
    func noListings() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")]], providesListings: false)
        let model = Self.model(Self.source(runner))
        await model.load()
        await model.describing?.value
        #expect(model.listings.isEmpty)
        #expect(model.filters.isEmpty)
        #expect(!model.offersChoices)
        #expect(!model.offersSort && !model.offersFilters, "No Sort menu and no Filters button")
        #expect(model.books.map(\.id.mangaKey) == ["1"])
        #expect(await runner.requests == ["search.1"])
    }

    @Test("An extension's Popular is its All Titles, so it isn't offered twice; other sources keep every listing")
    func extensionPopularIsAll() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1", source: "java.42")]], latest: [])
        let model = Self.model(Self.source(runner, key: "java.42"))
        await model.load()
        await model.describing?.value
        #if HONBAKO_JAVA_EXTENSIONS
        #expect(model.listings.map(\.id) == ["latest"])
        #else
        #expect(model.listings.map(\.id) == ["popular", "latest"], "Without extensions built in, java keys are ordinary sources")
        #endif
        #expect(HonbakoSourceBrowseModel.answersEmptySearchWithPopular("suwayomi.1.src.9"))
        #expect(!HonbakoSourceBrowseModel.answersEmptySearchWithPopular("komga.1"))
    }

    @Test("The Sort menu and the Filters sheet each keep the other's choice, and a listing clears both")
    func sortMenuAndFilters() async throws {
        let filters: [HonbakoKit.Filter] = [
            .init("sort", "Sort", .sort(["Title", "Newest"], initial: .init(index: 1, ascending: false))),
            .init("status", "Status", .pickOne(HonbakoKit.Filter.Option.named(["Any", "Done"]))),
        ]
        let runner = HomeStubRunner(popular: [[Self.manga("1")]], latest: [Self.manga("9")], filters: filters)
        let model = Self.model(Self.source(runner))
        await model.load()
        await model.describing?.value
        #expect(model.offersSort && model.offersFilters)
        #expect(model.otherFilters.map(\.id) == ["status"])
        #expect(model.orders.map(\.title) == ["Title", "Newest", "Popular", "Latest Update"])
        #expect(model.order == .sort(id: "sort", index: 1) && !model.isAscending("sort"), "The source's default")
        let done = HonbakoKit.FilterValue.select(id: "status", value: "Done")
        await model.show(.sort(id: "sort", index: 0), ascending: true, filters: [done])
        #expect(model.options.filters == [.sort(.init(id: "sort", index: 0, ascending: true)), done])
        #expect(model.isFiltered && model.order == .sort(id: "sort", index: 0) && model.isAscending("sort"))
        #expect(await runner.searches.last?.filters.count == 2, "Asked for in one request")
        await model.show(.sort(id: "sort", index: 1), ascending: false, filters: [done])
        #expect(model.options.filters == [done], "Back to the default sort, filter kept")
        await model.show(.sort(id: "sort", index: 1), ascending: true, filters: [])
        #expect(model.isAscending("sort") && !model.startsAscending("sort"), "Reset has the source's direction to go back to")
        await model.show(model.startOrder, ascending: false, filters: [])
        #expect(model.options.isDefault)
        await model.show(.listing("latest"), ascending: false, filters: [done])
        #expect(model.options == .init(listingID: "latest"), "A listing can't be filtered")
        #expect(model.order == .listing("latest"))
        #expect(model.books.map(\.id.mangaKey) == ["9"])
    }

    @Test("The books are asked for before what else a source offers, which doesn't wait long for slow ones")
    func booksGoFirst() async throws {
        let filters: [HonbakoKit.Filter] = [.init("sort", "Sort", .sort(["A", "B"], initial: .init(index: 0, ascending: false)))]
        let quick = HomeStubRunner(popular: [[Self.manga("1")]], providesListings: false, filters: filters)
        await Self.model(Self.source(quick)).load()
        try await Self.wait { await quick.asked == ["search.1", "filters"] }

        let slow = HomeStubRunner(popular: [[Self.manga("1")]], providesListings: false, filters: filters)
        await slow.setDelay(.seconds(2))
        let model = Self.model(Self.source(slow))
        let load = Task { await model.load() }
        try await Self.wait { await slow.asked == ["search.1", "filters"] }
        #expect(model.phase == .loading, "The filters came while the books were still on their way")
        await load.value
        #expect(await slow.asked == ["search.1", "filters"], "Asked once")
    }

    @Test("The next launch shows the same chips before its sources have loaded, and one chosen then shows its source once it has")
    func chipsAreKept() async throws {
        let suite = "Honbako.HomeChips.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(HonbakoHomeModel(keptIn: defaults).chips == [.library], "Nobody knows the sources yet")
        let source = Self.source(HomeStubRunner(popular: [[Self.manga("1")]]))
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] }, snapshotLoader: { .init(saved: [], recent: []) })
        let last = HonbakoHomeModel(keptIn: defaults)
        await last.reload(from: store)
        #expect(last.chips.count == 2)

        let next = HonbakoHomeModel(keptIn: defaults)
        #expect(next.chips == last.chips)
        next.selectionID = "source.stub"
        #expect(next.browseModel(for: "stub", store: store) == nil)
        var announcements = 0
        let subscription = next.objectWillChange.sink { announcements += 1 }
        defer { subscription.cancel() }
        await next.reload(from: store)
        #expect(announcements > 0, "The screen has to be told, though the chips are the same")
        #expect(next.selectedSourceKey == "stub" && next.browseModel(for: "stub", store: store) != nil)
    }

    @Test("A source that answers before the library has been read still shows its saved books as saved")
    func quickerThanTheLibrary() async throws {
        let kept = HonbakoBook(manga: Self.manga("1"), isInLibrary: true, unreadChapterCount: 7)
        let runner = HomeStubRunner(popular: [[Self.manga("1"), Self.manga("2")]])
        let source = Self.source(runner)
        let store = HonbakoLibraryStore(searchSourceLoader: { [source] }, coverPreparer: { _ in }, snapshotLoader: {
            try? await Task.sleep(for: .milliseconds(200))
            return .init(saved: [kept], recent: [])
        })
        let home = HonbakoHomeModel()
        await home.reload(from: store)
        let model = try #require(home.browseModel(for: "stub", store: store))
        #expect(store.library.isEmpty)
        await model.load()
        #expect(model.books.map(\.id.mangaKey) == ["1", "2"])
        #expect(model.books.first?.unreadChapterCount == 7)
    }

    @Test("A source with only sort orders offers the Sort menu and no Filters button")
    func sortOnly() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")]], providesListings: false, filters: [
            .init("sort", "Sort", .sort(["A", "B"], initial: .init(index: 0, ascending: false))),
        ])
        let model = Self.model(Self.source(runner))
        await model.load()
        await model.describing?.value
        #expect(model.offersSort)
        #expect(!model.offersFilters)
    }

    @Test("The choice for a source is kept for the session when the source loads again")
    func rememberedAcrossReload() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")]], latest: [Self.manga("9")])
        let box = SourceBox([Self.source(runner)])
        let store = HonbakoLibraryStore(searchSourceLoader: { box.sources }, snapshotLoader: { .init(saved: [], recent: []) })
        let home = HonbakoHomeModel()
        await home.reload(from: store)
        let first = home.browseModel(for: "stub", store: store)
        await first?.load()
        await first?.apply(.init(listingID: "latest"))
        box.sources = [Self.source(runner)]
        await home.reload(from: store)
        let second = home.browseModel(for: "stub", store: store)
        #expect(second !== first, "A source loaded again starts a new model")
        #expect(second?.options == .init(listingID: "latest"))
    }

    @Test("Filter values start at the source's defaults, and only changes are sent")
    func filterState() {
        let filters: [HonbakoKit.Filter] = [
            .init("q", "Search", .text(placeholder: "")),
            .init("sort", "Sort", .sort(["A", "B"], initial: .init(index: 0, ascending: false))),
            .init("kind", "Kind", .pickOne([.init("any", "Any"), .init("manga", "Manga")])),
            .init("genre", "Genre", .pickAny(HonbakoKit.Filter.Option.named(["X", "Y"]), canExclude: true)),
        ]
        var state = HonbakoSourceFilterState(filters: filters)
        #expect(state.changed.isEmpty)
        #expect(state.value("kind") == .select(id: "kind", value: "any"))
        #expect(filters.filter(\.sorts).map(\.id) == ["sort"])
        state.set(.text(id: "q", value: "   "))
        state.set(.sort(.init(id: "sort", index: 1, ascending: true)))
        var genre = state.value("genre")!
        genre = HonbakoSourceFilterState.cycle("X", in: genre, canExclude: true)
        genre = HonbakoSourceFilterState.cycle("Y", in: genre, canExclude: true)
        genre = HonbakoSourceFilterState.cycle("Y", in: genre, canExclude: true)
        state.set(genre)
        #expect(state.changed == [.sort(.init(id: "sort", index: 1, ascending: true)),
                                  .multiselect(id: "genre", included: ["X"], excluded: ["Y"])])
        #expect(HonbakoSourceFilterState.cycle("Y", in: genre, canExclude: true) == .multiselect(id: "genre", included: ["X"], excluded: []))
        #expect(HonbakoSourceFilterState.cycle("Z", in: .multiselect(id: "g", included: ["Z"], excluded: []), canExclude: false)
            == .multiselect(id: "g", included: [], excluded: []))
        let restored = HonbakoSourceFilterState(filters: filters, applied: state.changed)
        #expect(restored.changed == state.changed, "The sheet reopens on what is applied")
        state.reset()
        #expect(state.changed.isEmpty)
    }

    @Test("A saved title keeps its reading state in a source's grid")
    func savedBooks() async {
        let saved = HonbakoBook(manga: Self.manga("2"), chapterLabel: "Chapter 4", isInLibrary: true)
        let model = Self.model(Self.source(HomeStubRunner(popular: [[Self.manga("1"), Self.manga("2")]])), saved: [saved])
        await model.load()
        #expect(model.books.map(\.isInLibrary) == [false, true])
        #expect(model.books[1].chapterLabel == "Chapter 4")
    }

    @Test("A source with nothing listed is empty, not failed")
    func emptySource() async {
        let model = Self.model(Self.source(HomeStubRunner(popular: [[]])))
        await model.load()
        #expect(model.phase == .empty)
    }

    @Test("Failures are worded for browsing and keep the one fixing action", arguments: [
        (HonbakoOpenFailure.Context(family: .deviceExtension), URLError(.notConnectedToInternet),
         HonbakoOpenFailure.Kind.offline, nil as HonbakoOpenFailure.Recovery?),
        (.init(family: .personalServer, serverKey: "komga.1"), URLError(.cannotConnectToHost), .personalServerUnreachable, .openServerSettings),
        (.init(), URLError(.badServerResponse), .generic, nil)
    ])
    func failures(context: HonbakoOpenFailure.Context, error: URLError, kind: HonbakoOpenFailure.Kind,
                  recovery: HonbakoOpenFailure.Recovery?) async {
        let model = Self.model(Self.source(HomeStubRunner(popular: [[Self.manga("1")]], failure: error)), context: context)
        await model.load()
        guard case .failed(let failure) = model.phase else { Issue.record("Expected a failure"); return }
        #expect(failure.failure.kind == kind)
        #expect(failure.failure.recovery == recovery)
        #expect(failure.primaryTitle == (recovery?.title ?? String(localized: "Try Again")))
        #expect(!failure.title.isEmpty && !failure.message.isEmpty)
        for text in [failure.title, failure.message, failure.primaryTitle] {
            #expect(!text.localizedCaseInsensitiveContains("book"), "Browsing failures don't talk about a book: \(text)")
            #expect(!text.contains("Aidoku") && !text.localizedCaseInsensitiveContains("remote server"))
        }
    }

    @Test("A failed source loads again after its fix")
    func retryAfterFailure() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")]], failure: URLError(.timedOut))
        let model = Self.model(Self.source(runner))
        await model.load()
        guard case .failed(let failure) = model.phase else { Issue.record("Expected a failure"); return }
        #expect(failure.failure.kind == .slow)
        await runner.setFailure(nil)
        await model.load()
        #expect(model.phase == .loaded)
    }

    @Test("Leaving a source part-way through loading doesn't leave it loading for good")
    func cancelledLoadStillFinishes() async {
        let runner = HomeStubRunner(popular: [[Self.manga("1")], [Self.manga("2")]])
        await runner.setDelay(.milliseconds(150))
        let model = Self.model(Self.source(runner))
        let visit = Task { await model.loadIfNeeded() }
        try? await Task.sleep(for: .milliseconds(30))
        visit.cancel()
        await visit.value
        await model.loadIfNeeded()
        #expect(model.phase == .loaded)
        #expect(await runner.requests == ["search.1"], "Coming back joins the load already running")
        let page = Task { await model.loadMore() }
        try? await Task.sleep(for: .milliseconds(30))
        page.cancel()
        await page.value
        #expect(!model.moreFailed, "Scrolling away is not a failure")
        #expect(model.books.count == 2)
    }

    @Test("While a source shows, a book returns to its tile there and never to the hidden shelf")
    func browseAnchors() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let shelf = UIView(frame: CGRect(x: 10, y: 100, width: 100, height: 150))
        let tile = UIView(frame: CGRect(x: 200, y: 300, width: 100, height: 150))
        host.view.addSubview(shelf)
        host.view.addSubview(tile)
        let shelfAnchor = HonbakoBookSourceAnchor(); shelfAnchor.view = shelf
        let tileAnchor = HonbakoBookSourceAnchor(); tileAnchor.view = tile
        let insertion = HonbakoLibraryInsertionState()
        insertion.register(shelfAnchor, for: "book")
        insertion.registerBrowse(tileAnchor, for: "book")
        #expect(insertion.frame(for: "book", in: host.view) == shelf.frame, "Nothing is browsed yet")
        insertion.isBrowsingSource = true
        #expect(insertion.frame(for: "book", in: host.view) == nil, "The shelf underneath is not a destination")
        #expect(insertion.revealForReturn(bookID: "book") == .visible, "The hidden shelf is not asked to scroll")
        insertion.registerBrowse(tileAnchor, for: "book")
        #expect(insertion.frame(for: "book", in: host.view) == tile.frame)
        insertion.isBrowsingSource = false
        #expect(insertion.frame(for: "book", in: host.view) == shelf.frame)
        insertion.isBrowsingSource = true
        #expect(insertion.frame(for: "book", in: host.view) == nil, "Each source starts without the last one's tiles")
    }

    private static func pixels(_ colors: [(UInt8, UInt8, UInt8, Int)]) -> [UInt8] {
        colors.flatMap { color in (0..<color.3).flatMap { _ in [color.0, color.1, color.2, 255] } }
    }

    private static func cover(_ color: UIColor, size: CGSize = CGSize(width: 120, height: 176)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    @Test("The strongest colour wins over paper, ink and a smaller second colour")
    func dominantColour() throws {
        let tint = try #require(HonbakoCoverTint.dominant(rgba: Self.pixels([
            (245, 240, 230, 60), (20, 20, 20, 30), (30, 90, 200, 40), (200, 40, 40, 14)
        ])))
        #expect(tint.blue > 0.7 && tint.red < 0.2)
        #expect(tint.hasColor)
    }

    @Test("Line art gives a grey, which the background doesn't follow")
    func monochromeCover() throws {
        let tint = try #require(HonbakoCoverTint.dominant(rgba: Self.pixels([(250, 250, 250, 80), (20, 20, 20, 64)])))
        #expect(!tint.hasColor)
        #expect(tint.wash(dark: true).opacity == 0)
        #expect(tint.wash(dark: false).opacity == 0)
        #expect(HonbakoCoverTint.dominant(rgba: [0, 0, 0, 0, 0, 0, 0, 0]) == nil, "A transparent image has no colour")
    }

    @Test("A cover image is read from a few pixels")
    func readsImage() throws {
        let image = try #require(Self.cover(UIColor(red: 0.1, green: 0.6, blue: 0.5, alpha: 1)).cgImage)
        let tint = try #require(HonbakoCoverTint.dominant(in: image))
        #expect(abs(tint.red - 0.1) < 0.03 && abs(tint.green - 0.6) < 0.03 && abs(tint.blue - 0.5) < 0.03)
    }

    @Test("Any cover colour leaves primary text at 12:1 or better, in light and dark")
    func contrastClamp() {
        var lowest = (light: Double.infinity, dark: Double.infinity)
        var strongest = 0.0
        var kept = (secondary: Double.infinity, accent: Double.infinity)
        var accentLowest = Double.infinity
        for hue in stride(from: 0.0, to: 1.0, by: 1.0 / 72) {
            for saturation in [0.15, 0.4, 0.7, 1.0] {
                for brightness in [0.2, 0.5, 0.8, 1.0] {
                    let color = HonbakoCoverTint.rgb(hue: hue, saturation: saturation, brightness: brightness)
                    let tint = HonbakoCoverTint(red: color.0, green: color.1, blue: color.2)
                    for dark in [false, true] {
                        let wash = tint.wash(dark: dark)
                        let base = dark ? (0.0, 0.0, 0.0) : (1.0, 1.0, 1.0)
                        let text = dark ? (1.0, 1.0, 1.0) : (0.0, 0.0, 0.0)
                        let top = HonbakoCoverTint.mix(base, (wash.red, wash.green, wash.blue), wash.opacity)
                        let contrast = HonbakoCoverTint.contrast(top, text)
                        #expect(contrast >= HonbakoCoverTint.minimumContrast - 0.001)
                        #expect(wash.opacity <= (dark ? 0.6 : 0.35))
                        #expect(HonbakoCoverTint.hsb(red: wash.red, green: wash.green, blue: wash.blue).saturation <= (dark ? 0.6 : 0.4) + 0.001)
                        if dark { lowest.dark = min(lowest.dark, contrast) } else { lowest.light = min(lowest.light, contrast) }
                        let label = dark ? (0.92, 0.92, 0.96) : (0.235, 0.235, 0.263)
                        let accent = dark ? (0.796, 0.667, 0.502) : (0.502, 0.388, 0.267)
                        let secondaryKept = HonbakoCoverTint.contrast(top, HonbakoCoverTint.mix(top, label, 0.6))
                            / HonbakoCoverTint.contrast(base, HonbakoCoverTint.mix(base, label, 0.6))
                        let accentKept = HonbakoCoverTint.contrast(top, accent) / HonbakoCoverTint.contrast(base, accent)
                        kept.secondary = min(kept.secondary, secondaryKept)
                        kept.accent = min(kept.accent, accentKept)
                        accentLowest = min(accentLowest, HonbakoCoverTint.contrast(top, accent))
                        strongest = max(strongest, wash.opacity)
                    }
                }
            }
        }
        #expect(strongest > 0.3, "The wash is still visible for ordinary covers")
        print("HonbakoCoverTint lowest primary-text contrast: light \(lowest.light), dark \(lowest.dark)")
        print("HonbakoCoverTint kept: secondary \(kept.secondary), accent \(kept.accent), accent lowest \(accentLowest)")
    }

    @Test("The clamp lowers a wash that would dim text and leaves a safe one alone")
    func clampLowersOpacity() {
        let yellow = (0.9, 0.9, 0.2), black = (0.0, 0.0, 0.0), white = (1.0, 1.0, 1.0)
        let clamped = HonbakoCoverTint.clampedOpacity(color: yellow, base: black, text: white, starting: 0.6)
        #expect(clamped < 0.6 && clamped > 0)
        #expect(HonbakoCoverTint.contrast(HonbakoCoverTint.mix(black, yellow, clamped), white) >= 12 - 0.001)
        #expect(HonbakoCoverTint.clampedOpacity(color: (0.1, 0.1, 0.3), base: black, text: white, starting: 0.6) == 0.6)
    }

    @Test("Increase Contrast and Reduce Transparency keep the plain background; Reduce Motion drops the fade")
    func accessibilityFallbacks() {
        let tint = HonbakoCoverTint(red: 0.2, green: 0.4, blue: 0.8)
        #expect(HonbakoCoverTint.shown(tint, increasedContrast: false, reduceTransparency: false) == tint)
        #expect(HonbakoCoverTint.shown(tint, increasedContrast: true, reduceTransparency: false) == nil)
        #expect(HonbakoCoverTint.shown(tint, increasedContrast: false, reduceTransparency: true) == nil)
        #expect(HonbakoCoverTint.shown(nil, increasedContrast: false, reduceTransparency: false) == nil)
        #expect(HonbakoCoverTint.fade(reduceMotion: true) == nil)
        let fade = HonbakoCoverTint.fade(reduceMotion: false) ?? 0
        #expect((0.6...1.0).contains(fade))
    }

    @Test("A pill keeps its title's width when the row offers less, and a long name still ends early", arguments: [
        HonbakoHomeChip.library, .tag("Weekend"), .source(key: "shelf", name: "Classic Shelf"),
        .site(.init(id: "site", name: "Classic Shelf", languages: [.init(key: "a", name: "English"), .init(key: "b", name: "French")], key: "a"))
    ])
    @MainActor func pillKeepsItsWidth(chip: HonbakoHomeChip) {
        func width(_ chip: HonbakoHomeChip, offered: CGFloat) -> CGFloat {
            let bar = HonbakoHomeChipsBar(chips: [chip], selectionID: "", select: { _ in })
            return UIHostingController(rootView: bar.pill(chip)).sizeThatFits(in: CGSize(width: offered, height: 100)).width
        }
        #expect(width(chip, offered: 60) == width(chip, offered: 1000))
        let long = HonbakoHomeChip.source(key: "long", name: String(repeating: "A very long source name ", count: 6))
        #expect(width(long, offered: 1000) < 300)
    }

    @Test("No chip stands in the hinge: the row goes on over the right page's books")
    func chipRowAvoidsFold() throws {
        #expect(HonbakoHomeChipsBar.hinge(width: 867, folds: []) == nil)
        #expect(HonbakoHomeChipsBar.hinge(width: 867, folds: [1000...1030]) == nil, "A fold outside the row")
        #expect(HonbakoHomeChipsBar.hinge(width: 867, folds: [40...70]) == nil, "No page before the fold")
        let hinge = try #require(HonbakoHomeChipsBar.hinge(width: 867, folds: [455.5...495.5]))
        let books = HonbakoVolumeGridLayout(width: 867, hasFold: true, fold: 455.5...495.5).columns
        #expect(hinge.lowerBound == 455.5)
        #expect(abs(hinge.upperBound - (HonbakoVolumeGridLayout.margin + books.prefix(3).reduce(0) { $0 + $1.width + $1.spacing })) < 0.01,
                "The pills after the hinge start over that page's first cover")
        #expect(HonbakoPillRow.places(of: [100, 100, 100], spacing: 8, hinge: nil) == [0, 108, 216])
        #expect(HonbakoPillRow.places(of: [100, 100, 100, 50], spacing: 8, hinge: 250...400) == [0, 108, 400, 508])
        #expect(HonbakoPillRow.places(of: [100, 142, 50], spacing: 8, hinge: 250...400) == [0, 108, 400], "Up to the hinge, not into it")
    }
}
