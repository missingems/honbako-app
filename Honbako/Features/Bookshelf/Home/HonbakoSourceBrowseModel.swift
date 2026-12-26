import Foundation
import HonbakoKit
import UIKit

struct HonbakoSourceBrowseFailure: Equatable, Sendable {
    var failure: HonbakoOpenFailure

    var title: String {
        switch failure.kind {
        case .personalServerSignIn, .personalServerUnreachable, .offline, .slow, .sourceOff:
            failure.title
        default: String(localized: "Couldn’t Load This Source")
        }
    }

    var message: String {
        switch failure.kind {
        case .sourceOff: String(localized: "Turn it on to browse this source.")
        case .personalServerSignIn, .personalServerUnreachable, .offline, .slow:
            failure.message
        default: String(localized: "Something went wrong. Try again in a moment.")
        }
    }

    var primaryTitle: String { failure.recovery?.title ?? String(localized: "Try Again") }

    init(_ failure: HonbakoOpenFailure) { self.failure = failure }

    init(error: Error, context: HonbakoOpenFailure.Context) {
        var context = context
        context.canAddSource = false
        failure = HonbakoOpenFailure(cause: .failed(HonbakoOpenFailure.signal(for: error)), context: context)
    }
}

struct HonbakoSourceBrowseOptions: Equatable, Sendable {
    var listingID: String?
    var query = ""
    var filters: [HonbakoKit.FilterValue] = []

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    var searches: Bool { !trimmedQuery.isEmpty || !filters.isEmpty }
    var isDefault: Bool { listingID == nil && !searches }

    static let all = HonbakoSourceBrowseOptions()
}

@MainActor
final class HonbakoSourceBrowseModel: ObservableObject {
    enum Phase: Equatable {
        case loading, loaded, empty
        case failed(HonbakoSourceBrowseFailure)
    }

    typealias CoverPreparer = @Sendable ([HonbakoBook]) async -> Void
    typealias ContextLoader = @MainActor @Sendable (String) async -> HonbakoOpenFailure.Context

    let source: HonbakoKit.Source
    @Published private(set) var books: [HonbakoBook] = []
    @Published private(set) var phase: Phase = .loading
    var isLoading: Bool { phase == .loading }
    @Published private(set) var nextPage: Int?
    private(set) var isLoadingMore = false
    @Published private(set) var moreFailed = false
    private var lastPageStart = 0
    @Published private(set) var options: HonbakoSourceBrowseOptions
    @Published private(set) var listings: [HonbakoKit.Listing] = []
    @Published private(set) var filters: [HonbakoKit.Filter] = []
    private let saved: @MainActor () async -> [HonbakoBook]
    private let coverPreparer: CoverPreparer
    private let contextLoader: ContextLoader
    private let remember: @MainActor (HonbakoSourceBrowseOptions) -> Void
    private let describe: @MainActor (HonbakoSourceBrowseModel) -> Void
    private struct Question {
        var asking: Task<Void, Never>?
        var isAnswered = false
        var failures = 0
        var isOpen: Bool { !isAnswered && failures < 2 }

        mutating func settle(isAnswered: Bool) {
            asking = nil
            self.isAnswered = isAnswered
            if !isAnswered { failures += 1 }
        }
    }
    private var aboutListings = Question()
    private var aboutFilters = Question()
    private(set) var describing: Task<Void, Never>?
    private var generation = 0
    private(set) var shownGeneration = 0
    private var loading: Task<Void, Never>?

    init(source: HonbakoKit.Source, options: HonbakoSourceBrowseOptions = .all,
         saved: @escaping @MainActor () async -> [HonbakoBook] = { [] },
         coverPreparer: @escaping CoverPreparer = {
             await HonbakoCoverArtworkLoader.shared.prepare($0, timeout: .milliseconds(300))
         },
         contextLoader: @escaping ContextLoader = { await HonbakoOpenFailure.context(sourceKey: $0) },
         remember: @escaping @MainActor (HonbakoSourceBrowseOptions) -> Void = { _ in },
         describe: @escaping @MainActor (HonbakoSourceBrowseModel) -> Void = { _ in }) {
        self.source = source
        self.options = options
        self.saved = saved
        self.coverPreparer = coverPreparer
        self.contextLoader = contextLoader
        self.remember = remember
        self.describe = describe
    }

    var leadingBooks: [HonbakoBook] { Array(books.prefix(6)) }

    var listing: HonbakoKit.Listing? { options.listingID.flatMap { id in listings.first { $0.id == id } } }

    var offersChoices: Bool { !listings.isEmpty || !filters.isEmpty }

    func loadIfNeeded() async {
        if let loading { await loading.value } else { await load() }
    }

    static let headStart: Duration = .milliseconds(250)
    var screenful = UIDevice.current.userInterfaceIdiom == .pad ? 12 : 6
    private var leadingCovers: Int { min(12, max(6, screenful)) }

    func apply(_ options: HonbakoSourceBrowseOptions) async {
        var options = options
        options.query = options.trimmedQuery
        guard options != self.options || phase != .loaded else { return }
        self.options = options
        remember(options)
        phase = .loading
        await load()
    }

    func load() async {
        generation += 1
        let task = Task { [generation] in await performLoad(generation) }
        loading = task
        await task.value
    }

    private func performLoad(_ generation: Int) async {
        guard generation == self.generation else { return }
        if books.isEmpty, phase != .loading { phase = .loading }
        let source = source
        if options.listingID != nil || !options.filters.isEmpty { describeSource() }
        if let id = options.listingID, !listings.contains(where: { $0.id == id }) {
            await aboutListings.asking?.value
            guard generation == self.generation else { return }
            if !listings.contains(where: { $0.id == id }) {
                options.listingID = nil
                remember(options)
            }
        }
        if !options.filters.isEmpty, let asking = aboutFilters.asking {
            await asking.value
            guard generation == self.generation else { return }
        }
        let options = options
        let listing = listing
        let offers = Task {
            do { try await Task.sleep(for: Self.headStart) } catch { return }
            describeSource()
        }
        let result: Result<HonbakoKit.BookBatch, Error>
        do { result = .success(try await Self.page(1, options: options, listing: listing, in: source)) }
        catch { result = .failure(error) }
        offers.cancel()
        describeSource()
        guard generation == self.generation else { return }
        switch result {
        case .success(let page):
            let library = await saved()
            guard generation == self.generation else { return }
            let books = Self.books(page.entries, sourceKey: source.key, saved: library)
            isLoadingMore = false
            if moreFailed { moreFailed = false }
            lastPageStart = 0
            guard !books.isEmpty else {
                self.books = []
                nextPage = nil
                shownGeneration = generation
                phase = .empty
                return
            }
            await coverPreparer(Array(books.prefix(leadingCovers)))
            guard generation == self.generation else { return }
            shownGeneration = generation
            self.books = books
            nextPage = page.hasNextPage ? 2 : nil
            if phase != .loaded { phase = .loaded }
        case .failure(let error):
            if error is CancellationError {
                shownGeneration = generation
                isLoadingMore = false
                return
            }
            AppLog.problem("Browsing \(source.key) failed: \(error)")
            let context = await contextLoader(source.key)
            var failure = HonbakoSourceBrowseFailure(error: error, context: context)
            if failure.failure.kind == .generic {
                failure.failure.report = await .make(.browsing, sourceKey: source.key, family: context.family, error: error)
            }
            guard generation == self.generation else { return }
            aboutListings.failures = 0
            aboutFilters.failures = 0
            books = []
            nextPage = nil
            phase = .failed(failure)
        }
    }

    private func describeSource() {
        guard describing == nil, aboutListings.isOpen || aboutFilters.isOpen else { return }
        let source = source
        if aboutListings.isOpen {
            aboutListings.asking = Task {
                let known = await Self.listings(for: source)
                if let known, known != listings { listings = known }
                aboutListings.settle(isAnswered: known != nil)
            }
        }
        if aboutFilters.isOpen {
            aboutFilters.asking = Task {
                let known = await Self.filters(for: source)
                if let known, known != filters { filters = known }
                aboutFilters.settle(isAnswered: known != nil)
            }
        }
        describing = Task { [asked = [aboutListings.asking, aboutFilters.asking]] in
            for question in asked { await question?.value }
            describing = nil
            describe(self)
        }
    }

    func reached(_ index: Int, screenful: Int) {
        guard phase == .loaded, nextPage != nil, !isLoadingMore, !moreFailed,
              index >= lastPageStart, index >= books.count - max(12, screenful * 2) else { return }
        Task { await performLoadMore() }
    }

    func loadMore() async {
        await Task { await performLoadMore() }.value
    }

    private func performLoadMore() async {
        guard phase == .loaded, let page = nextPage, !isLoadingMore, shownGeneration == generation else { return }
        let generation = generation
        let options = options
        let listing = listing
        isLoadingMore = true
        if moreFailed { moreFailed = false }
        let result: Result<HonbakoKit.BookBatch, Error>
        do { result = .success(try await Self.page(page, options: options, listing: listing, in: source)) }
        catch { result = .failure(error) }
        let library = await saved()
        guard generation == self.generation else { return }
        isLoadingMore = false
        switch result {
        case .success(let more):
            let known = Set(books.map(\.id))
            let fresh = Self.books(more.entries, sourceKey: source.key, saved: library).filter { !known.contains($0.id) }
            if !fresh.isEmpty {
                lastPageStart = books.count
                books += fresh
            }
            nextPage = more.hasNextPage && !fresh.isEmpty ? page + 1 : nil
        case .failure(let error):
            AppLog.problem("Loading more from \(source.key) failed: \(error)")
            moreFailed = true
        }
    }

    enum Order: Hashable {
        case all
        case listing(String)
        case sort(id: String, index: Int)
    }

    private var sortFilters: [HonbakoKit.Filter] { filters.filter(\.sorts) }
    var otherFilters: [HonbakoKit.Filter] { filters.filter { !$0.sorts } }
    var offersFilters: Bool { !otherFilters.isEmpty }
    var offersSort: Bool { orders.count > 1 }
    var filterCount: Int { options.filters.count { !$0.sorts } }
    var isFiltered: Bool { filterCount > 0 }

    var orders: [(order: Order, title: String)] {
        var orders = sortFilters.flatMap { filter -> [(order: Order, title: String)] in
            guard case .sort(let titles, _) = filter.kind else { return [] }
            return titles.enumerated().map { (.sort(id: filter.id, index: $0.offset), $0.element) }
        }
        if orders.isEmpty {
            orders = [(.all, Self.answersEmptySearchWithPopular(source.key) ? String(localized: "Popular") : String(localized: "All Titles"))]
        }
        return orders + listings.map { (.listing($0.id), $0.id == "latest" ? String(localized: "Latest Update") : $0.name) }
    }

    var order: Order {
        if let listing, !options.searches { return .listing(listing.id) }
        return defaultOrder(applied: options.filters)
    }
    var startOrder: Order { defaultOrder(applied: []) }

    private func defaultOrder(applied: [HonbakoKit.FilterValue]) -> Order {
        for value in applied { if case .sort(let sort) = value { return .sort(id: sort.id, index: sort.index) } }
        for filter in sortFilters { if case .sort(let sort)? = filter.start { return .sort(id: sort.id, index: sort.index) } }
        return .all
    }

    func isAscending(_ id: String) -> Bool {
        for value in options.filters { if case .sort(let sort) = value, sort.id == id { return sort.ascending } }
        return startsAscending(id)
    }

    func startsAscending(_ id: String) -> Bool {
        if case .sort(let sort)? = sortFilters.first(where: { $0.id == id })?.start { return sort.ascending }
        return false
    }

    func show(_ order: Order, ascending: Bool, filters values: [HonbakoKit.FilterValue]) async {
        var state = HonbakoSourceFilterState(filters: filters, applied: values.filter { !$0.sorts })
        switch order {
        case .listing(let id): return await apply(.init(listingID: id))
        case .sort(let id, let index): state.set(.sort(.init(id: id, index: index, ascending: ascending)))
        case .all: break
        }
        await apply(.init(listingID: nil, query: options.query, filters: state.changed))
    }

    nonisolated static func listings(for source: HonbakoKit.Source) async -> [HonbakoKit.Listing]? {
        guard let listings = try? await source.availableListings() else { return nil }
        var seen: Set<String> = []
        let popularIsAll = answersEmptySearchWithPopular(source.key)
        return listings.filter { seen.insert($0.id).inserted && !(popularIsAll && $0.id == "popular") }
    }

    nonisolated static func answersEmptySearchWithPopular(_ key: String) -> Bool {
        #if HONBAKO_JAVA_EXTENSIONS
        if JavaExtensionSources.isJavaKey(key) { return true }
        #endif
        return SuwayomiExtensionSources.isExtensionKey(key)
    }

    nonisolated static func filters(for source: HonbakoKit.Source) async -> [HonbakoKit.Filter]? {
        guard let filters = try? await source.availableFilters() else { return nil }
        var seen: Set<String> = []
        return filters.filter { seen.insert($0.id).inserted }
    }

    nonisolated static func page(_ page: Int, options: HonbakoSourceBrowseOptions, listing: HonbakoKit.Listing?,
                                 in source: HonbakoKit.Source) async throws -> HonbakoKit.BookBatch {
        if !options.searches, let listing { return try await source.browseBooks(listing: listing, page: page) }
        let query = options.trimmedQuery
        return try await source.searchBooks(query: query.isEmpty ? nil : query, page: page, filters: options.filters)
    }

    nonisolated static func books(_ entries: [HonbakoKit.Manga], sourceKey: String, saved: [HonbakoBook]) -> [HonbakoBook] {
        let saved = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<MangaIdentifier> = []
        return entries.compactMap { entry in
            guard entry.sourceKey == sourceKey, seen.insert(entry.identifier).inserted else { return nil }
            guard let existing = saved[entry.identifier] else { return HonbakoBook(manga: entry) }
            return existing.updating(manga: HonbakoMangaMetadata.merging(existing.manga, with: entry))
        }
    }
}

@MainActor
final class HonbakoHomeModel: ObservableObject {
    @Published private(set) var chips: [HonbakoHomeChip] = [.library]
    @Published var selectionID = HonbakoHomeChip.libraryID
    struct Offers: Equatable { var sort = true, filters = true }
    @Published private var offers: [String: Offers] = [:]
    func offers(for key: String) -> Offers { offers[key] ?? Offers() }
    private var sources: [String: HonbakoKit.Source] = [:]
    private var models: [String: HonbakoSourceBrowseModel] = [:]
    private var browseOptions: [String: HonbakoSourceBrowseOptions] = [:]
    #if DEBUG
    private var debugCatalogSelected = false
    #endif
    private let kept: UserDefaults?
    static let keptSourcesKey = "Honbako.Home.Sites"
    private var reading: [String: String] = [:]
    static let keptLanguagesKey = "Honbako.Home.Languages"

    init(keptIn defaults: UserDefaults? = nil) {
        kept = defaults
        reading = defaults?.dictionary(forKey: Self.keptLanguagesKey) as? [String: String] ?? [:]
        guard let known = defaults?.array(forKey: Self.keptSourcesKey) as? [[String]] else { return }
        chips = HonbakoHomeChip.chips(for: known.filter { $0.count >= 3 }.map {
            HonbakoHomeSource(key: $0[0], name: $0[1], languages: Array($0.dropFirst(3)), origin: $0[2].isEmpty ? nil : $0[2])
        }, reading: reading)
    }

    var selectedChip: HonbakoHomeChip { chips.first { $0.id == selectionID } ?? .library }
    var selectedSourceKey: String? { selectedChip.sourceKey }

    func title(of source: HonbakoKit.Source) -> String {
        chips.first { $0.sourceKey == source.key }?.gridTitle ?? source.name
    }

    func select(_ chip: HonbakoHomeChip) {
        if case .site(let site) = chip, let index = chips.firstIndex(where: { $0.id == chip.id }), chips[index] != chip {
            reading[site.id] = site.key
            kept?.set(reading, forKey: Self.keptLanguagesKey)
            chips[index] = chip
        }
        let selection = chip.sourceKey == nil ? HonbakoHomeChip.libraryID : chip.id
        if selectionID != selection { selectionID = selection }
    }

    func reload(from store: HonbakoLibraryStore) async {
        let loaded = await store.loadedSources()
        let shown = selectedSourceKey
        if let shown, sources[shown] == nil { objectWillChange.send() }
        sources = Dictionary(loaded.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let listed = loaded.map(HonbakoHomeSource.init)
        let chips = HonbakoHomeChip.chips(for: listed, reading: reading)
        if chips != self.chips { self.chips = chips }
        if let kept {
            let known = listed.filter(\.providesListings).map { [$0.key, $0.name, $0.origin ?? ""] + $0.languages }
            if kept.array(forKey: Self.keptSourcesKey) as? [[String]] != known { kept.set(known, forKey: Self.keptSourcesKey) }
        }
        #if DEBUG
        if let key = HonbakoDebugServer.selectedKey ?? (HonbakoDebugCatalog.isEnabled ? HonbakoDebugCatalog.sourceKey : nil),
           !debugCatalogSelected {
            debugCatalogSelected = true
            HonbakoLoadProbe.begin("source")
            selectionID = chips.first { $0.sourceKeys.contains(key) }?.id ?? HonbakoHomeChip.source(key: key, name: "").id
        }
        #endif
        var selection = HonbakoHomeChip.selection(selectionID, among: chips)
        if let shown, selection == HonbakoHomeChip.libraryID {
            selection = chips.first { $0.sourceKeys.contains(shown) }?.id ?? selection
        }
        if selection != selectionID { selectionID = selection }
        models = models.filter { key, model in sources[key] === model.source }
    }

    func browseModel(for key: String, store: HonbakoLibraryStore) -> HonbakoSourceBrowseModel? {
        if let model = models[key] { return model }
        guard let source = sources[key] else { return nil }
        let model = HonbakoSourceBrowseModel(source: source, options: browseOptions[key] ?? .all,
            saved: { [weak store] in await store?.libraryOnceRead() ?? [] },
            remember: { [weak self] in self?.browseOptions[key] = $0 },
            describe: { [weak self] in
                let known = Offers(sort: $0.offersSort, filters: $0.offersFilters)
                if self?.offers[key] != known { self?.offers[key] = known }
            })
        models[key] = model
        return model
    }

    func retryFailedSelection() async {
        guard let key = selectedSourceKey, let model = models[key], case .failed = model.phase else { return }
        await model.load()
    }
}
