import HonbakoKit
import Combine
import CoreData
import Foundation
import UIKit

struct HonbakoBook: Codable, Identifiable, Hashable, Sendable {
    let manga: HonbakoKit.Manga
    let chapterLabel: String?
    let pageLabel: String?
    let progress: Double?
    let isInLibrary: Bool
    let lastRead: Date?
    let bookmark: HonbakoBookmarkSnapshot?
    let resumeDeviceLabel: String?
    let lastReadPage: Int?
    let releaseDate: Date?
    let releaseYear: Int?
    let unreadChapterCount: Int
    let readChapterCount: Int
    let latestUnreadChapterDate: Date?
    let finishedReadingAt: Date?
    let volumeCount: Int
    let itemsAreChapters: Bool?
    let formats: Set<HonbakoBookFormat>
    let lastReadChapter: HonbakoKit.Chapter?
    let userTags: [String]

    var hasUnfinishedBookmark: Bool { bookmark != nil }

    var id: MangaIdentifier { manga.identifier }
    var sourceKey: String { manga.sourceKey }
    var title: String { manga.title }
    var author: String? {
        let names = manga.authors?.filter { !$0.isEmpty } ?? []
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
    var shelfDetail: String? {
        if formats == [.epub], volumeCount <= 1, let author { return finishedReadingAt == nil ? author : String(localized: "Finished") }
        return publicationSummary ?? author
    }
    var publicationSummary: String? { publication.summary(isFinished: finishedReadingAt != nil) }
    var publication: HonbakoPublication { .init(status: manga.status, count: chapterCount, inVolumes: isInVolumes) }
    private var isInVolumes: Bool {
        if volumeCount > 0 { return opensVolumes }
        guard let chapters = manga.chapters, chapters.count >= HonbakoSeriesVolumes.minimumVolumes else { return false }
        return HonbakoSeriesVolumes.keepsVolumes(sourceKey: sourceKey) && !HonbakoSeriesVolumes.areChapters(chapters, sourceKey: sourceKey)
    }
    var readShare: Double? {
        guard volumeCount > 1 else { return progress }
        let current = bookmark == nil ? 0 : progress ?? 0
        let share = (Double(readChapterCount) + current) / Double(volumeCount)
        return share > 0 ? min(1, share) : nil
    }
    private var chapterCount: Int {
        if volumeCount > 0 { return volumeCount }
        guard let chapters = manga.chapters, !chapters.isEmpty else { return 0 }
        let numbers = Dictionary(grouping: chapters) { HonbakoChapterLanguage.normalized($0.language) ?? "" }.values.map { edition in
            Set(edition.map { chapter in chapter.chapterNumber.map { "\(chapter.volumeNumber ?? 0):\($0)" } ?? "key:\(chapter.key)" }).count
        }
        return numbers.max() ?? 0
    }
    var releaseDateLabel: String? {
        if let releaseDate { return String(localized: "Released \(releaseDate.formatted(date: .abbreviated, time: .omitted))") }
        if let year = Self.releaseYearText(releaseYear) { return String(localized: "Released \(year)") }
        return nil
    }
    var blurb: String? { manga.description }
    var coverURL: URL? { manga.cover.flatMap(URL.init(string:)) }
    var coverVolume: HonbakoKit.Chapter? { opensVolumes ? lastReadChapter : nil }
    var seriesCoverBook: Self {
        guard lastReadChapter != nil else { return self }
        return Self(manga: manga, chapterLabel: chapterLabel, pageLabel: pageLabel, progress: progress,
                    isInLibrary: isInLibrary, lastRead: lastRead, bookmark: bookmark,
                    resumeDeviceLabel: resumeDeviceLabel, lastReadPage: lastReadPage,
                    releaseDate: releaseDate, releaseYear: releaseYear,
                    unreadChapterCount: unreadChapterCount, readChapterCount: readChapterCount, latestUnreadChapterDate: latestUnreadChapterDate,
                    finishedReadingAt: finishedReadingAt,
                    volumeCount: volumeCount, itemsAreChapters: itemsAreChapters, formats: formats, userTags: userTags)
    }

    static func releaseYearText(_ year: Int?) -> String? {
        guard let year, (1...9999).contains(year) else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { return nil }
        return date.formatted(.dateTime.year())
    }

    init(
        manga: HonbakoKit.Manga,
        chapterLabel: String? = nil,
        pageLabel: String? = nil,
        progress: Double? = nil,
        isInLibrary: Bool = false,
        lastRead: Date? = nil,
        bookmark: HonbakoBookmarkSnapshot? = nil,
        resumeDeviceLabel: String? = nil,
        lastReadPage: Int? = nil,
        releaseDate: Date? = nil,
        releaseYear: Int? = nil,
        unreadChapterCount: Int = 0,
        readChapterCount: Int = 0,
        latestUnreadChapterDate: Date? = nil,
        finishedReadingAt: Date? = nil,
        volumeCount: Int = 0,
        itemsAreChapters: Bool? = nil,
        formats: Set<HonbakoBookFormat> = [],
        lastReadChapter: HonbakoKit.Chapter? = nil,
        userTags: [String] = []
    ) {
        self.manga = manga
        self.chapterLabel = chapterLabel
        self.pageLabel = pageLabel
        self.progress = progress
        self.isInLibrary = isInLibrary
        self.lastRead = lastRead
        self.bookmark = bookmark
        self.resumeDeviceLabel = resumeDeviceLabel
        self.lastReadPage = lastReadPage ?? bookmark?.page
        self.releaseDate = releaseDate
        self.releaseYear = releaseYear
        self.unreadChapterCount = max(0, unreadChapterCount)
        self.readChapterCount = max(0, readChapterCount)
        self.latestUnreadChapterDate = latestUnreadChapterDate
        self.finishedReadingAt = finishedReadingAt
        self.volumeCount = max(0, volumeCount)
        self.itemsAreChapters = itemsAreChapters
        self.formats = formats
        self.lastReadChapter = lastReadChapter
        self.userTags = userTags
    }

    func updating(manga: HonbakoKit.Manga, isInLibrary: Bool? = nil, releaseYear: Int? = nil,
                  lastReadChapter: HonbakoKit.Chapter? = nil) -> Self {
        Self(
            manga: manga,
            chapterLabel: chapterLabel,
            pageLabel: pageLabel,
            progress: progress,
            isInLibrary: isInLibrary ?? self.isInLibrary,
            lastRead: lastRead,
            bookmark: bookmark,
            resumeDeviceLabel: resumeDeviceLabel,
            lastReadPage: lastReadPage,
            releaseDate: releaseDate,
            releaseYear: releaseYear ?? self.releaseYear,
            unreadChapterCount: unreadChapterCount,
            readChapterCount: readChapterCount,
            latestUnreadChapterDate: latestUnreadChapterDate,
            finishedReadingAt: finishedReadingAt,
            volumeCount: volumeCount,
            itemsAreChapters: itemsAreChapters,
            formats: formats,
            lastReadChapter: lastReadChapter ?? self.lastReadChapter,
            userTags: userTags
        )
    }

    func wearingViewer(of stored: HonbakoKit.Manga?) -> Self {
        guard manga.viewer == .unknown, let stored, stored.viewer != .unknown else { return self }
        var manga = manga
        manga.viewer = stored.viewer
        return updating(manga: manga)
    }

    func updating(userTags: [String]) -> Self {
        Self(manga: manga, chapterLabel: chapterLabel, pageLabel: pageLabel, progress: progress,
             isInLibrary: isInLibrary, lastRead: lastRead, bookmark: bookmark,
             resumeDeviceLabel: resumeDeviceLabel, lastReadPage: lastReadPage,
             releaseDate: releaseDate, releaseYear: releaseYear,
             unreadChapterCount: unreadChapterCount, readChapterCount: readChapterCount, latestUnreadChapterDate: latestUnreadChapterDate,
             finishedReadingAt: finishedReadingAt, volumeCount: volumeCount, itemsAreChapters: itemsAreChapters,
             formats: formats, lastReadChapter: lastReadChapter, userTags: userTags)
    }
}

struct HonbakoReaderSelection: Identifiable {
    let id = UUID()
    let source: HonbakoKit.Source?
    let manga: HonbakoKit.Manga
    let chapter: HonbakoKit.Chapter
    let startPage: Int?
    var laterChapters: Task<[HonbakoKit.Chapter], Never>?
}

@MainActor
final class HonbakoLibraryStore: ObservableObject {
    typealias SearchSourceLoader = @MainActor @Sendable () async -> [HonbakoKit.Source]
    typealias CoverPreparer = @Sendable ([HonbakoBook]) async -> Void
    typealias SnapshotLoader = @MainActor @Sendable () async throws -> HonbakoLibrarySnapshot
    nonisolated static let initialArtworkWait: Duration = .milliseconds(300)
    nonisolated static let firstShelfWait: DispatchTimeInterval = .milliseconds(100)
    @Published private(set) var library: [HonbakoBook] = []
    @Published private(set) var loadState: HonbakoLibraryLoadState = .loading
    private(set) var recentlyRead: [HonbakoBook] = []
    @Published private(set) var userTags: [String] = []
    @Published private(set) var searchResults: [HonbakoBook] = []
    @Published private(set) var searchSections: [HonbakoSearchSourceSection] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchResultsAreStale = false
    @Published private(set) var needsConnection = false
    private(set) var isLoading = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var searchMessage: String?
    @Published private(set) var providerFailures: [String: String] = [:]
    @Published private(set) var searchSourceChoices: [HonbakoSearchSourceChoice] = []
    @Published var searchSourceFilter: String?

    private var searchEditions: [MangaIdentifier: [HonbakoBook]] = [:]
    private var foundBooks: [String: [HonbakoBook]] = [:]
    private var searchSourceOrder: [String] = []
    private var searchedSources: [String: HonbakoKit.Source] = [:]
    private var unavailableSearchSources: Set<String> = []
    private var searchPublishing: Task<Void, Never>?
    private var lastSearchPublish: ContinuousClock.Instant?
    private static let searchPublishPause: Duration = .milliseconds(120)
    private static let leadingSearchCovers = 12
    private let searchSourceLoader: SearchSourceLoader
    private let coverPreparer: CoverPreparer
    private let snapshotLoader: SnapshotLoader?
    private let lastShelf: HonbakoLastShelf?
    private var firstShelf: HonbakoFirstShelf?
    private var sourceNames: [String: String] = [:]
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0
    private enum RefreshOutcome { case applied, superseded, failed }
    private struct LibraryRead: Sendable {
        let number: Int
        let result: Result<HonbakoLibrarySnapshot, Error>
        let changes: Int
    }
    private var scheduledRefresh: Task<Void, Never>?
    private var refreshRestsUntil = ContinuousClock.now
    private var runningRead: Task<LibraryRead, Never>?
    private var nextRead: Task<LibraryRead, Never>?
    private var readCount = 0
    private var publishedRead = 0
    private var oldestCurrentRead = 1
    private var pendingTagWrites = 0
    private var initialArtwork: Task<Void, Never>?
    private var lastShelfSeries: [MangaIdentifier: HonbakoKit.Manga] = [:]
    private var keepingShelf: Task<Void, Never>?
    private var loadingCount = 0
    private var mutatingBooks: Set<MangaIdentifier> = []
    private var libraryError: String?
    private(set) var operationError: String?
    private var openingCauses: [MangaIdentifier: (cause: HonbakoOpenFailure.Cause, error: Error?)] = [:]
    private var searchError: String?
    private var cancellables: Set<AnyCancellable> = []
    private var animatesNextLibraryChange = false
    private var tagWrite: Task<Void, Never>?

    init(searchSourceLoader: SearchSourceLoader? = nil,
         coverPreparer: @escaping CoverPreparer = {
             await HonbakoCoverArtworkLoader.shared.prepare($0, timeout: HonbakoLibraryStore.initialArtworkWait)
         },
         snapshotLoader: SnapshotLoader? = nil,
         lastShelf: HonbakoLastShelf? = nil,
         firstShelf: HonbakoFirstShelf? = nil,
         followsChanges: Bool = true) {
        self.searchSourceLoader = searchSourceLoader ?? {
            let loaded = await SourceList.shared.sources()
            #if DEBUG
            if HonbakoDebugCatalog.isEnabled { return loaded + [HonbakoDebugCatalog.source] }
            #endif
            return loaded
        }
        self.coverPreparer = coverPreparer
        self.snapshotLoader = snapshotLoader
        self.lastShelf = lastShelf
        self.firstShelf = firstShelf
        if let lastShelf {
            NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
                .sink { [weak self] _ in Task { @MainActor [weak self] in await self?.keepShelfInBackground() } }
                .store(in: &cancellables)
            Task { [weak self] in
                let kept: HonbakoLibrarySnapshot?
                if let firstShelf {
                    let ready = await firstShelf.whenReady()
                    HonbakoCoverArtworkLoader.shared.adopt(ready?.covers ?? [])
                    kept = ready?.books
                } else {
                    kept = await Task.detached(priority: .userInitiated) { lastShelf.load() }.value
                }
                if let kept { await self?.showLastShelf(kept) }
            }
        }
        guard followsChanges else { return }
        for name in [
            Notification.Name.shelfChanged,
            .readingChanged,
            .chaptersRead,
            .chaptersUnread,
            .pageReached
        ] {
            NotificationCenter.default.publisher(for: name)
                .sink { [weak self] _ in
                    Task { @MainActor [weak self] in self?.scheduleRefresh() }
                }
                .store(in: &cancellables)
        }
        NotificationCenter.default.publisher(for: .sourceLeft)
            .sink { [weak self] notification in
                guard let key = notification.object as? String else { return }
                Task { @MainActor [weak self] in self?.removeSearchSource(key) }
            }
            .store(in: &cancellables)
    }

    deinit {
        searchTask?.cancel()
        scheduledRefresh?.cancel()
    }

    func refresh() async { _ = await refreshSnapshot() }

    func refreshIfIdle() async { _ = await refreshSnapshot(joinsRunningRead: true) }

    static let returnWriteWait: Duration = .seconds(1)

    func refreshForReturn() async -> Bool {
        let replacesRefresh = scheduledRefresh != nil
        cancelScheduledRefresh()
        guard !Task.isCancelled else {
            if replacesRefresh { scheduleRefresh() }
            return false
        }
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(1500))
        let writes = await LibraryDatabase.ready().seriesWrites
        let isWritten = await writes.catchUp(within: Self.returnWriteWait)
        var outcome = RefreshOutcome.superseded, attempts = 0
        while outcome == .superseded, !Task.isCancelled, attempts == 0 || (attempts < 3 && ContinuousClock.now < deadline) {
            attempts += 1
            outcome = await refreshSnapshot(forReturn: true)
            if outcome == .superseded { await tagWrite?.value }
        }
        if !isWritten {
            Task { [weak self] in
                await writes.catchUp()
                self?.scheduleRefresh()
            }
        } else if outcome != .applied { scheduleRefresh() }
        return outcome == .applied
    }

    private func refreshSnapshot(forReturn: Bool = false, joinsRunningRead: Bool = false) async -> RefreshOutcome {
        beginLoading()
        if case .failed = loadState { loadState = .loading }
        defer { endLoading() }
        let read = joinsRunningRead ? runningRead ?? freshRead() : freshRead()
        return await publish(read.value, forReturn: forReturn)
    }

    private func freshRead() -> Task<LibraryRead, Never> {
        if let nextRead { return nextRead }
        guard let runningRead else { return beginRead() }
        let next = Task { () -> LibraryRead in
            _ = await runningRead.value
            nextRead = nil
            return await beginRead().value
        }
        nextRead = next
        return next
    }

    private func beginRead() -> Task<LibraryRead, Never> {
        readCount += 1
        let number = readCount
        let read = Task { () -> LibraryRead in
            var changes = lastShelf?.changeCount ?? 0
            let result: Result<HonbakoLibrarySnapshot, Error>
            do {
                if let snapshotLoader { result = .success(try await snapshotLoader()) }
                else {
                    let storage = await LibraryDatabase.ready()
                    let books: HonbakoLibrarySnapshot
                    (books, changes) = try await storage.container.performBackgroundTask { [lastShelf] context in
                        HonbakoRetiredGuides.remove(context: context)
                        if number == 1 { HonbakoRetiredGuides.removeFiles() }
                        let changes = lastShelf?.changeCount ?? 0
                        return (try storage.shelfIndex.read(in: context), changes)
                    }
                    result = .success(books)
                }
            } catch { result = .failure(error) }
            runningRead = nil
            return LibraryRead(number: number, result: result, changes: changes)
        }
        runningRead = read
        return read
    }

    private func publish(_ read: LibraryRead, forReturn: Bool) async -> RefreshOutcome {
        if !forReturn, loadState != .loaded, case .success(let books) = read.result { await prepareFirstScreen(of: books) }
        guard !Task.isCancelled else { return .superseded }
        guard read.number > publishedRead else { return .applied }
        let isNewest = read.number == readCount && nextRead == nil
        switch read.result {
        case .success(let books):
            guard read.number >= oldestCurrentRead, pendingTagWrites == 0,
                  isNewest || !books.saved.isEmpty else { return .superseded }
            if publishedRead == 0 { lastShelf?.forgetLastLaunch() }
            publishedRead = read.number
            libraryError = nil
            show(books)
            keepForNextLaunch(books, readAt: read.changes)
            updateErrorMessage()
            return .applied
        case .failure(let error):
            guard isNewest else { return .superseded }
            let message = String(localized: "Your reading library could not be loaded: \(error.localizedDescription)")
            libraryError = message
            if publishedRead == 0 {
                if !library.isEmpty { library = [] }
                if !userTags.isEmpty { userTags = [] }
                loadState = .failed(message)
            }
            updateErrorMessage()
            return .failed
        }
    }

    private func show(_ books: HonbakoLibrarySnapshot) {
        if library != books.saved {
            animatesNextLibraryChange = false
            library = books.saved
        }
        recentlyRead = books.recent
        if userTags != books.userTags { userTags = books.userTags }
        if loadState != .loaded { loadState = .loaded }
        #if DEBUG
        HonbakoLoadProbe.mark(publishedRead == 0 ? "lastShelf" : "library")
        #endif
        guard !searchResults.isEmpty || !searchEditions.isEmpty else { return }
        let snapshots = Dictionary((books.saved + books.recent).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func enrich(_ book: HonbakoBook) -> HonbakoBook {
            snapshots[book.id].map { $0.updating(manga: HonbakoMangaMetadata.merging($0.manga, with: book.manga),
                releaseYear: book.releaseYear) } ?? book
        }
        searchEditions = searchEditions.mapValues { $0.map(enrich) }
        let results = searchResults.map(enrich)
        if results != searchResults {
            searchResults = results
            updateSearchSections()
        }
    }

    private func prepareFirstScreen(of books: HonbakoLibrarySnapshot) async {
        if initialArtwork == nil {
            let positions = HonbakoGridOrder().identifiers
            let limit = UIDevice.current.userInterfaceIdiom == .pad ? 32 : 12
            initialArtwork = Task { [coverPreparer] in
                let first = await Task.detached(priority: .userInitiated) {
                    HonbakoLibraryPreferences.firstBooks(limit, of: books, positions: positions)
                }.value
                await coverPreparer(first)
            }
        }
        await initialArtwork?.value
    }

    func openOnLastShelf() {
        guard let firstShelf else { return }
        self.firstShelf = nil
        guard publishedRead == 0, loadState == .loading, oldestCurrentRead == 1,
              let ready = firstShelf.take(within: Self.firstShelfWait) else { return }
        HonbakoCoverArtworkLoader.shared.adopt(ready.covers)
        show(lastShelf: ready.books)
    }

    private func showLastShelf(_ books: HonbakoLibrarySnapshot) async {
        guard !books.saved.isEmpty else { return }
        await prepareFirstScreen(of: books)
        guard publishedRead == 0, loadState == .loading, oldestCurrentRead == 1 else { return }
        show(lastShelf: books)
    }

    private func show(lastShelf books: HonbakoLibrarySnapshot) {
        lastShelfSeries = Dictionary(books.saved.map { ($0.id, $0.manga) }, uniquingKeysWith: { first, _ in first })
        show(books)
    }

    func asRead(_ book: HonbakoBook) async -> HonbakoBook {
        guard lastShelfSeries[book.id] == book.manga else { return book }
        if publishedRead == 0 { await refreshIfIdle() }
        return library.first { $0.id == book.id } ?? book
    }

    func libraryOnceRead() async -> [HonbakoBook] {
        if publishedRead == 0, library.isEmpty { await refreshIfIdle() }
        return library
    }

    private func keepForNextLaunch(_ books: HonbakoLibrarySnapshot, readAt changes: Int) {
        guard let lastShelf else { return }
        keepingShelf?.cancel()
        keepingShelf = Task.detached(priority: .utility) {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            lastShelf.save(books, readAt: changes)
        }
    }

    private func keepShelfInBackground() async {
        guard let lastShelf, publishedRead > 0, !lastShelf.isCurrent else { return }
        let background = HonbakoBackgroundTask("Keep the shelf")
        defer { background.end() }
        let read = await freshRead().value
        guard case .success(let books) = read.result else { return }
        _ = await publish(read, forReturn: true)
        await Task.detached(priority: .utility) { lastShelf.save(books, readAt: read.changes) }.value
    }

    func editions(for book: HonbakoBook) -> [HonbakoBook] {
        searchEditions[book.id] ?? [book]
    }

    func sourceName(for key: String) -> String {
        return SourceList.opened(key)?.name ?? sourceNames[key] ?? key
    }

    func search(query: String) {
        cancelSearch()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let generation = searchGeneration
        if let filter = searchSourceFilter, searchResults.contains(where: { $0.sourceKey != filter }) {
            searchResults.removeAll { $0.sourceKey != filter }
            updateSearchSections()
        }
        searchResultsAreStale = !searchResults.isEmpty
        foundBooks = [:]
        searchSourceOrder = []
        unavailableSearchSources = []
        providerFailures = [:]
        searchError = nil
        isSearching = true
        updateErrorMessage()
        searchTask = Task { [weak self] in
            guard let self else { return }
            if !query.isEmpty {
                do { try await Task.sleep(for: .milliseconds(200)) }
                catch { return }
            }
            guard !Task.isCancelled, generation == self.searchGeneration else { return }
            await self.performSearch(query: query, generation: generation)
        }
    }

    func loadedSources() async -> [HonbakoKit.Source] {
        _ = HonbakoPublicationLoader.shared
        return await searchSourceLoader()
    }

    func searchedSource(for key: String) -> HonbakoKit.Source? { searchedSources[key] }

    func loadSearchSourceChoices() async {
        let sources = await searchSourceLoader()
        updateSearchSourceChoices(sources)
        needsConnection = sources.isEmpty
    }

    private func updateSearchSourceChoices(_ sources: [HonbakoKit.Source]) {
        var seen: Set<String> = []
        let choices = sources.filter { seen.insert($0.key).inserted }
            .map { HonbakoSearchSourceChoice(key: $0.key, name: $0.name) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if choices != searchSourceChoices { searchSourceChoices = choices }
        if let filter = searchSourceFilter, !choices.contains(where: { $0.key == filter }) { searchSourceFilter = nil }
    }

    func cancelSearch(clearingResults: Bool = false) {
        searchGeneration += 1
        searchTask?.cancel()
        searchTask = nil
        searchPublishing?.cancel()
        searchPublishing = nil
        lastSearchPublish = nil
        if isSearching { isSearching = false }
        if clearingResults {
            searchResultsAreStale = true
            dropStaleSearchResults()
        }
    }

    private func dropStaleSearchResults() {
        guard searchResultsAreStale else { return }
        searchResultsAreStale = false
        searchResults = []
        searchEditions = [:]
        searchSections = []
    }

    func fetchDetails(for book: HonbakoBook) async -> HonbakoBook {
        await fetchDetailsOutcome(for: book, refreshing: false).book
    }

    func fetchDetailsReportingError(for book: HonbakoBook) async -> (book: HonbakoBook, error: String?) {
        let outcome = await fetchDetailsOutcome(for: book)
        return (outcome.book, outcome.error)
    }

    private typealias DetailsOutcome = (book: HonbakoBook, error: String?, thrown: Error?, isKept: Bool)

    private func fetchDetailsOutcome(for book: HonbakoBook, refreshing: Bool = true,
                                     opening record: HonbakoOpeningRecord? = nil) async -> DetailsOutcome {
        beginLoading()
        operationError = nil
        updateErrorMessage()
        defer { endLoading() }
        guard let source = await SourceList.shared.source(book.sourceKey) else {
            let message = String(localized: "This title's source is currently unavailable.")
            operationError = message
            updateErrorMessage()
            return (book, message, nil, false)
        }
        do {
            var persisted = record?.series
            if record == nil {
                persisted = await LibraryDatabase.shared.container.offMain { context in
                    context.book(book.id).row?.book()
                }
            }
            let original = persisted ?? book.manga
            let answer = try await HonbakoLanguageChapterLoader.answer(source: source, manga: original, needsDetails: true,
                                                                       refreshing: refreshing)
            guard answer.manga.identifier == book.id else {
                throw StoreError.mismatchedTitle
            }
            let manga = answer.manga
            if !answer.isKept { HonbakoChapterAvailability.shared.clear(sourceKey: source.key, mangaKey: manga.key) }
            if record == nil {
                try await LibraryDatabase.shared.seriesWrites.perform { context in
                    context.book(book.id).mergeCopies()
                    guard let object = context.book(book.id).place?.manga else { return }
                    object.take(manga)
                    if let chapters = manga.chapters {
                        context.book(book.id).keepChapters(chapters)
                    }
                    try context.save()
                }
            }
            let updated = (library.first { $0.id == book.id } ?? book).updating(manga: manga)
            replaceBook(updated)
            return (updated, nil, nil, answer.isKept)
        } catch is CancellationError {
            return (book, nil, nil, false)
        } catch {
            guard !Task.isCancelled else { return (book, nil, nil, false) }
            let message = String(localized: "Title details could not be loaded: \(error.localizedDescription)")
            operationError = message
            updateErrorMessage()
            return (book, message, error, false)
        }
    }

    func add(book: HonbakoBook) async {
        guard mutatingBooks.insert(book.id).inserted else { return }
        defer { mutatingBooks.remove(book.id) }
        let storage = await LibraryDatabase.ready()
        let alreadySaved = await storage.container.offMain { context in
            context.book(book.id).isOnShelf
        }
        guard !alreadySaved else { await refresh(); return }
        let detailed: HonbakoBook
        if book.manga.chapters?.isEmpty == false { detailed = book }
        else { detailed = await fetchDetails(for: book) }
        guard !Task.isCancelled else { return }
        beginLoading()
        defer { endLoading() }
        await Shelf.add(detailed.manga, chapters: detailed.manga.chapters ?? [])
        await refresh()
        Task { await HonbakoChapterAlerts.shared.didAddToLibrary(book.id) }
    }

    func remove(book: HonbakoBook) async { await remove(books: [book]) }

    func remove(books: [HonbakoBook]) async {
        let books = books.filter { mutatingBooks.insert($0.id).inserted }
        guard !books.isEmpty else { return }
        defer { mutatingBooks.subtract(books.map(\.id)) }
        beginLoading()
        defer { endLoading() }
        _ = await LibraryDatabase.ready()
        for book in books where book.id.sourceKey == FilesSource.key { await OwnFiles.discard(book.id.mangaKey) }
        let others = books.map(\.id).filter { $0.sourceKey != FilesSource.key }
        if !others.isEmpty { await Shelf.remove(others) }
        for book in books { HonbakoLastSpreadStore.shared.forget(HonbakoLastSpreadStore.key(for: book.manga)) }
        await refresh()
    }

    func setRead(_ read: Bool, book: HonbakoBook) async {
        guard mutatingBooks.insert(book.id).inserted else { return }
        defer { mutatingBooks.remove(book.id) }
        beginLoading()
        defer { endLoading() }
        let chapters = await LibraryDatabase.ready().container.offMain { $0.book(book.id).chapters.map(\.identifier) }
        if read { await ReadingRecord.finish(chapters) } else { await ReadingRecord.forget(chapters) }
        HonbakoLastSpreadStore.shared.forget(HonbakoLastSpreadStore.key(for: book.manga))
        await refresh()
    }

    func prepareReader(book: HonbakoBook) async -> HonbakoReaderOpening? {
        beginLoading()
        operationError = nil
        updateErrorMessage()
        defer { endLoading() }
        do {
            let elsewhere = readElsewhere(book)
            async let lastPlace = HonbakoOpeningRecord.lastPlace(in: book.id)
            async let reading = HonbakoOpeningRecord.read(book.id)
            async let onDevice = HonbakoDownloadedChapters.of(book.id)
            await HonbakoCatalogBootstrap.shared.prepare()
            try Task.checkCancellation()
            let source = await SourceList.shared.source(book.sourceKey)
            let downloaded = await onDevice
            let place = try await lastPlace
            var early = askForPages(of: place.chapter, landing: place.history?.startPage, length: place.history?.total,
                                    in: book.manga, from: source, downloaded: downloaded)
            let record = try await reading
            try Task.checkCancellation()

            var detailed = book.wearingViewer(of: record.series)
            var detailsFailure: HonbakoOpenFailure.Cause?
            var detailsError: Error?
            var history = record.history
            var listed = record.chapters.isEmpty ? detailed.manga.chapters ?? [] : record.chapters
            var isFromMomentAgo = record.chapters.isEmpty && !listed.isEmpty
            var learntSomething = record.series == nil || isFromMomentAgo
            if let source, let recent = await recentChapters(of: detailed.manga, from: source, record: record, reading: history?.chapterKey) {
                listed = recent
                isFromMomentAgo = true
                learntSomething = true
            }
            var mayBeOld = !record.isInLibrary && !record.chapters.isEmpty && !isFromMomentAgo
            func askSource(refreshing: Bool) async throws {
                mayBeOld = false
                let outcome = await fetchDetailsOutcome(for: detailed, refreshing: refreshing, opening: record)
                detailed = outcome.book
                detailsError = outcome.thrown
                detailsFailure = outcome.error == nil ? nil
                    : outcome.thrown.map { .failed(HonbakoOpenFailure.signal(for: $0)) } ?? .sourceUnavailable
                try Task.checkCancellation()
                if outcome.error == nil, let fetched = detailed.manga.chapters, !fetched.isEmpty {
                    listed = HonbakoChapterLanguage.retainingOtherLanguages(existing: record.chapters, fetched: fetched)
                    isFromMomentAgo = outcome.isKept
                    learntSomething = true
                }
                history = try await HonbakoOpeningRecord.latestHistory(of: book.id)
            }

            if await elsewhere?.value == true { history = try await HonbakoOpeningRecord.latestHistory(of: book.id) }
            let isMissingSavedChapter = history.map { history in !listed.contains { $0.key == history.chapterKey } } ?? false
            let isMissingPreferredLanguage = history == nil && HonbakoChapterLanguage.normalized(record.language) != nil
                && HonbakoChapterLanguage.filter(listed, language: record.language).isEmpty
            if source != nil && (listed.isEmpty || isMissingSavedChapter || isMissingPreferredLanguage) {
                try await askSource(refreshing: false)
            }

            var manga = detailed.manga
            var eligibleChapters: [HonbakoKit.Chapter] = []
            var choice: HonbakoReaderOpeningPolicy.Choice?
            var hasAskedAgain = false
            while true {
                try Task.checkCancellation()
                let chapters = record.readerOrder(of: listed)
                manga = detailed.manga
                manga.chapters = chapters
                let firstLanguage = HonbakoChapterLanguage.normalized(record.language)
                    ?? HonbakoChapterLanguage.activeLanguage(chapters: chapters, currentChapter: nil, preferred: nil)
                eligibleChapters = HonbakoReaderOpeningPolicy.eligibleChapters(history: history, chapters: chapters,
                                                                               preferredLanguage: firstLanguage)
                do {
                    choice = try await firstReadable(of: eligibleChapters, in: manga, history: history, source: source,
                                                     downloaded: downloaded, early: early)
                    break
                } catch {
                    guard source != nil, isFromMomentAgo, !hasAskedAgain, !Task.isCancelled,
                          !(error is CancellationError), HonbakoOpenFailure.signal(for: error) == .other else { throw error }
                    hasAskedAgain = true
                    early = nil
                    await HonbakoSeriesUpdateCache.shared.forget(sourceKey: book.sourceKey, mangaKey: book.manga.key)
                    try await askSource(refreshing: true)
                }
            }
            guard let choice else {
                recordOpening(detailsFailure ?? (source == nil ? .sourceUnavailable
                    : listed.isEmpty ? .noChapters
                    : !eligibleChapters.isEmpty && eligibleChapters.allSatisfy(\.locked) ? .chapterLocked
                    : history == nil ? .noChapters : .languageUnavailable), for: book, error: detailsError)
                if history == nil && listed.isEmpty && operationError != nil {
                    updateErrorMessage()
                    return nil
                }
                operationError = source == nil
                    ? String(localized: "This title’s source is unavailable and this chapter hasn’t been downloaded.")
                    : history == nil
                    ? String(localized: "No readable chapters are available for this title.")
                    : String(localized: "No readable chapter could be opened in this language. Refresh the collection and try again.")
                updateErrorMessage()
                return nil
            }
            guard let chapter = manga.chapters?.first(where: { $0.key == choice.chapterKey }) else { return nil }
            try Task.checkCancellation()
            keepOpened(detailed.manga, chapters: learntSomething ? listed : nil)
            let later = mayBeOld ? source.flatMap { askForChapters(of: detailed.manga, from: $0, record: record, reading: chapter.key) } : nil
            let exactSelection = HonbakoReaderSelection(source: source, manga: manga, chapter: chapter,
                                                     startPage: choice.startPage, laterChapters: later)
            return HonbakoReaderOpening(selection: exactSelection, isFirstRead: choice.isFirstRead)
        } catch is CancellationError {
            return nil
        } catch {
            guard !Task.isCancelled else { return nil }
            recordOpening(.failed(HonbakoOpenFailure.signal(for: error)), for: book, error: error)
            operationError = String(localized: "Your reading position could not be loaded: \(error.localizedDescription)")
            updateErrorMessage()
            return nil
        }
    }

    private func readElsewhere(_ book: HonbakoBook) -> Task<Bool, Never>? {
        guard OwnServer(source: book.sourceKey) != nil else { return nil }
        return Task { await ServerPlaces.shared.catchUp(book.id) }
    }

    private struct EarlyPages {
        let key: HonbakoChapterPageListCache.Key
        let pages: Task<[HonbakoKit.Page], Error>
    }

    @discardableResult
    private func askForPages(of chapter: HonbakoKit.Chapter?, landing: Int?, length: Int?, in manga: HonbakoKit.Manga,
                             from source: HonbakoKit.Source?, downloaded: HonbakoDownloadedChapters) -> EarlyPages? {
        guard let source, source.key != FilesSource.key, let chapter, !chapter.locked,
              !downloaded.contains(chapter.key) else { return nil }
        let key = HonbakoChapterPageListCache.Key(source: source, manga: manga, chapter: chapter)
        guard HonbakoChapterAvailability.shared.state(for: key) == .unknown else { return nil }
        return EarlyPages(key: key, pages: Task {
            try await Self.openingPages(of: chapter, in: manga, key: key, landing: landing ?? 1, length: length ?? 0, source: source)
        })
    }

    private static func openingPages(of chapter: HonbakoKit.Chapter, in manga: HonbakoKit.Manga, key: HonbakoChapterPageListCache.Key,
                                     landing: Int, length: Int, source: HonbakoKit.Source) async throws -> [HonbakoKit.Page] {
        try await HonbakoSourceUrgency.$current.withValue(.reading) {
            try await HonbakoChapterPageListCache.shared.pages(for: key, source: source, landing: landing, length: length) {
                try await source.loadPages(manga: manga, chapter: chapter)
            }
        }
    }

    private func firstReadable(of chapters: [HonbakoKit.Chapter], in manga: HonbakoKit.Manga, history: HonbakoReaderHistorySnapshot?,
                               source: HonbakoKit.Source?, downloaded: HonbakoDownloadedChapters,
                               early: EarlyPages?) async throws -> HonbakoReaderOpeningPolicy.Choice? {
        let availability = HonbakoChapterAvailability.shared
        let choices = HonbakoReaderOpeningPolicy.candidates(history: history, chaptersNewestFirst: chapters) { chapter in
            (source != nil && !chapter.locked) || downloaded.contains(chapter.key)
        }
        return try await HonbakoReadableOpeningResolver.resolve(choices, state: { choice in
            guard let chapter = chapters.first(where: { $0.key == choice.chapterKey }) else { return .unavailable }
            guard let source, source.key != FilesSource.key, !downloaded.contains(chapter.key) else { return .available }
            return availability.state(for: .init(source: source, manga: manga, chapter: chapter))
        }, probe: { choice in
            guard let source, let chapter = chapters.first(where: { $0.key == choice.chapterKey }) else { return false }
            let key = HonbakoChapterPageListCache.Key(source: source, manga: manga, chapter: chapter)
            if let early, early.key == key { return try await !early.pages.value.isEmpty }
            let length = history?.chapterKey == chapter.key ? history?.total ?? 0 : 0
            return try await !Self.openingPages(of: chapter, in: manga, key: key, landing: choice.startPage, length: length, source: source).isEmpty
        })
    }

    private func recentChapters(of manga: HonbakoKit.Manga, from source: HonbakoKit.Source, record: HonbakoOpeningRecord,
                                reading key: String?) async -> [HonbakoKit.Chapter]? {
        guard !record.isInLibrary, !record.chapters.isEmpty,
              let recent = await HonbakoSeriesUpdateCache.shared.keptChapters(of: manga, from: source) else { return nil }
        return record.chapters(updatedWith: recent, reading: key)
    }

    private func askForChapters(of manga: HonbakoKit.Manga, from source: HonbakoKit.Source, record: HonbakoOpeningRecord,
                                reading key: String) -> Task<[HonbakoKit.Chapter], Never>? {
        guard source.key != FilesSource.key else { return nil }
        var bare = manga
        bare.chapters = nil
        return Task.detached(priority: .utility) { [bare, weak self] in
            let answer = await HonbakoSourceUrgency.$current.withValue(.background) {
                try? await HonbakoSeriesUpdateCache.shared.update(bare, from: source, needsDetails: false, needsChapters: true)
            }
            guard let fetched = answer?.chapters, let listed = record.chapters(updatedWith: fetched, reading: key),
                  listed != record.chapters else { return [] }
            await self?.keepOpened(bare, chapters: listed)
            return record.readerOrder(of: listed)
        }
    }

    private func keepOpened(_ manga: HonbakoKit.Manga, chapters: [HonbakoKit.Chapter]?, marksOpened: Bool = false) {
        guard !Choices.readsInPrivate.value else { return }
        let id = manga.identifier
        LibraryDatabase.shared.seriesWrites.enqueue { context in
            context.book(id).mergeCopies()
            if let chapters { HonbakoOpeningRecord.keep(manga, chapters: chapters, context: context) }
            context.book(id).tieBookmarks()
            if marksOpened { context.book(id).place?.lastOpened = Date() }
            context.keep("keepOpened")
        }
    }

    private func readerHistory(for chapterId: ChapterIdentifier) async -> HonbakoReaderHistorySnapshot? {
        await LibraryDatabase.shared.container.offMain { context in
            HonbakoReaderHistorySnapshot.latest(chapterId: chapterId, context: context)
        }
    }

    private func fetchChapters(of manga: HonbakoKit.Manga, from source: HonbakoKit.Source) async throws -> HonbakoKit.Manga {
        let answer = try await HonbakoSourceUrgency.$current.withValue(.reading) {
            try await HonbakoSeriesUpdateCache.shared.answer(manga, from: source, needsDetails: false, needsChapters: true)
        }
        try Task.checkCancellation()
        if !answer.isKept { HonbakoChapterAvailability.shared.clear(sourceKey: source.key, mangaKey: manga.key) }
        guard answer.manga.identifier == manga.identifier else { throw StoreError.mismatchedTitle }
        return HonbakoMangaMetadata.merging(manga, with: answer.manga)
    }

    func resume(book: HonbakoBook) async -> HonbakoReaderSelection? {
        beginLoading()
        operationError = nil
        updateErrorMessage()
        defer { endLoading() }
        async let onDevice = HonbakoDownloadedChapters.of(book.id)
        let elsewhere = readElsewhere(book)
        let source = await SourceList.shared.source(book.sourceKey)
        var manga = book.manga
        _ = await elsewhere?.value
        var stored = await ChaptersToRead.of(book.id, orElse: manga.chapters)
        let downloaded = await onDevice
        if stored.chapters.isEmpty, let source {
            do {
                manga = try await fetchChapters(of: manga, from: source)
                stored = await ChaptersToRead.of(book.id, orElse: manga.chapters)
            } catch is CancellationError {
                return nil
            } catch {
                operationError = String(localized: "Chapters could not be loaded: \(error.localizedDescription)")
                updateErrorMessage()
                return nil
            }
        }
        guard !Task.isCancelled else { return nil }
        let sortAscending = await LibraryDatabase.shared.container.offMain { context in
            context.book(book.id).view.order.isAscending
        }
        let readerChapters = sortAscending ? Array(stored.chapters.reversed()) : stored.chapters
        let canRead: (HonbakoKit.Chapter) -> Bool = { chapter in
            (source != nil && !chapter.locked) || downloaded.contains(chapter.key)
        }
        let resumingChapter = stored.next.flatMap { canRead($0) ? $0 : nil }
        let rereading = stored.next == nil
        guard let chapter = resumingChapter ?? readerChapters.reversed().first(where: canRead) else {
            operationError = source == nil
                ? String(localized: "This title's source is unavailable and no readable chapter has been downloaded.")
                : String(localized: "No readable chapters are available for this title.")
            updateErrorMessage()
            return nil
        }
        let saved = await readerHistory(for: ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: manga.key,
                                                               chapterKey: chapter.key))
        guard !Task.isCancelled else { return nil }
        manga.chapters = readerChapters
        keepOpened(manga, chapters: nil, marksOpened: true)
        let startPage = rereading ? 1 : saved?.startPage
        askForPages(of: chapter, landing: startPage, length: saved?.total, in: manga, from: source, downloaded: downloaded)
        return HonbakoReaderSelection(source: source, manga: manga, chapter: chapter, startPage: startPage)
    }

    func openBookmark(book: HonbakoBook) async -> HonbakoReaderSelection? {
        beginLoading()
        operationError = nil
        updateErrorMessage()
        defer { endLoading() }
        do {
            _ = await readElsewhere(book)?.value
            let bookmark = try await HonbakoOpeningRecord.latestHistory(of: book.id)
            guard !Task.isCancelled else { return nil }
            guard let bookmark else {
                operationError = String(localized: "No unfinished bookmark is available. Choose a chapter or continue reading.")
                updateErrorMessage()
                return nil
            }
            return await selectChapter(book: book, chapter: HonbakoKit.Chapter(key: bookmark.chapterKey), resumingSavedPage: true)
        } catch {
            guard !Task.isCancelled else { return nil }
            operationError = String(localized: "Your bookmark could not be loaded: \(error.localizedDescription)")
            updateErrorMessage()
            return nil
        }
    }

    func chapterSnapshots(for book: HonbakoBook) async -> [HonbakoChapterSnapshot] {
        async let onDevice = HonbakoDownloadedChapters.of(book.id)
        let stored = await ChaptersToRead.of(book.id, orElse: book.manga.chapters)
        guard !Task.isCancelled else { return [] }
        let history = await LibraryDatabase.shared.container.offMain { context in
            context.book(book.id).newestBookmarks.mapValues { (page: Int($0.progress), total: Int($0.total), completed: $0.completed) }
        }
        let sourceAvailable = await SourceList.shared.source(book.sourceKey) != nil
        let downloaded = await onDevice
        guard !Task.isCancelled else { return [] }
        return await Self.snapshots(of: stored.chapters, in: book.id, history: history, current: stored.next?.key) { chapter in
            (sourceAvailable && !chapter.locked) || downloaded.contains(chapter.key)
        }
    }

    nonisolated private static func snapshots(
        of chapters: [HonbakoKit.Chapter], in book: MangaIdentifier, history: [String: (page: Int, total: Int, completed: Bool)],
        current: String?, canRead: @Sendable (HonbakoKit.Chapter) -> Bool
    ) async -> [HonbakoChapterSnapshot] {
        var seen: Set<String> = []
        return chapters.compactMap { chapter in
            guard seen.insert(chapter.key).inserted else { return nil }
            let state = history[chapter.key]
            let completed = state?.completed ?? false
            return HonbakoChapterSnapshot(
                id: ChapterIdentifier(sourceKey: book.sourceKey, mangaKey: book.mangaKey, chapterKey: chapter.key),
                chapter: chapter, completed: completed,
                currentPage: state.flatMap { $0.page > 0 && !completed ? $0.page : nil },
                totalPages: state.flatMap { $0.total > 0 ? $0.total : nil },
                isCurrent: current == chapter.key, canRead: canRead(chapter)
            )
        }
    }

    func openReader(book: HonbakoBook, chapter: HonbakoKit.Chapter?) async -> HonbakoReaderOpeningOutcome? {
        let book = await asRead(book)
        openingCauses[book.id] = nil
        let opening = await HonbakoSourceUrgency.$current.withValue(.reading) { await prepareReader(book: book, chapter: chapter) }
        let recorded = openingCauses.removeValue(forKey: book.id)
        if let opening { return .ready(opening) }
        guard !Task.isCancelled else { return nil }
        return .failed(await HonbakoOpenFailure.resolve(recorded?.cause ?? .unknown, sourceKey: book.sourceKey,
                                                        error: recorded?.error))
    }

    private func recordOpening(_ cause: HonbakoOpenFailure.Cause, for book: HonbakoBook, error: Error? = nil) {
        openingCauses[book.id] = (cause, error)
    }

    func prepareReader(book: HonbakoBook, chapter: HonbakoKit.Chapter?) async -> HonbakoReaderOpening? {
        guard let chapter else { return await prepareReader(book: book) }
        await HonbakoCatalogBootstrap.shared.prepare()
        guard !Task.isCancelled, let selection = await selectChapter(book: book, chapter: chapter) else { return nil }
        return HonbakoReaderOpening(selection: selection, isFirstRead: (selection.startPage ?? 1) <= 1)
    }

    func selectChapter(book: HonbakoBook, chapter selectedChapter: HonbakoKit.Chapter,
                       resumingSavedPage: Bool = false) async -> HonbakoReaderSelection? {
        let book = await asRead(book)
        beginLoading()
        operationError = nil
        updateErrorMessage()
        defer { endLoading() }
        let elsewhere = readElsewhere(book)
        async let placeRead = HonbakoOpeningRecord.place(of: selectedChapter.key, in: book.id)
        async let reading = HonbakoOpeningRecord.read(book.id)
        async let onDevice = HonbakoDownloadedChapters.of(book.id)
        func startPage(at place: HonbakoOpeningRecord.Place) -> Int {
            guard let saved = place.history, resumingSavedPage || !saved.completed else { return 1 }
            return saved.startPage
        }
        let source = await SourceList.shared.source(book.sourceKey)
        let downloaded = await onDevice
        var place = await placeRead
        askForPages(of: place.chapter, landing: startPage(at: place), length: place.history?.total, in: book.manga,
                    from: source, downloaded: downloaded)
        let record: HonbakoOpeningRecord
        do { record = try await reading } catch {
            guard !Task.isCancelled else { return nil }
            recordOpening(.unknown, for: book, error: error)
            operationError = String(localized: "This manga’s reading position couldn’t be prepared. Try again.")
            updateErrorMessage()
            return nil
        }
        var manga = book.wearingViewer(of: record.series).manga
        var listed = record.chapters.isEmpty ? manga.chapters ?? [] : record.chapters
        var learntSomething = record.series == nil || record.chapters.isEmpty
        var mayBeOld = !record.isInLibrary && !record.chapters.isEmpty
        if let source, let recent = await recentChapters(of: manga, from: source, record: record, reading: selectedChapter.key) {
            listed = recent
            learntSomething = true
            mayBeOld = false
        }
        if listed.isEmpty, let source {
            do {
                manga = try await fetchChapters(of: manga, from: source)
                listed = manga.chapters ?? []
                place = await HonbakoOpeningRecord.place(of: selectedChapter.key, in: book.id)
            } catch is CancellationError {
                return nil
            } catch {
                recordOpening(.failed(HonbakoOpenFailure.signal(for: error)), for: book, error: error)
                operationError = String(localized: "Chapters could not be loaded: \(error.localizedDescription)")
                updateErrorMessage()
                return nil
            }
        }
        guard !Task.isCancelled else { return nil }
        let readerChapters = record.readerOrder(of: listed)
        guard let chapter = readerChapters.first(where: { $0.key == selectedChapter.key }) else {
            recordOpening(.chapterRemoved, for: book)
            operationError = String(localized: "This chapter is no longer available. Reload the chapter list and try again.")
            updateErrorMessage()
            return nil
        }
        guard (source != nil && !chapter.locked) || downloaded.contains(chapter.key) else {
            recordOpening(source == nil ? .sourceUnavailable : .chapterLocked, for: book)
            operationError = String(localized: "This chapter is unavailable from this provider and has not been downloaded.")
            updateErrorMessage()
            return nil
        }
        if await elsewhere?.value == true { place = await HonbakoOpeningRecord.place(of: selectedChapter.key, in: book.id) }
        guard !Task.isCancelled else { return nil }
        keepOpened(manga, chapters: learntSomething ? listed : nil, marksOpened: true)
        let later = mayBeOld ? source.flatMap { askForChapters(of: manga, from: $0, record: record, reading: chapter.key) } : nil
        manga.chapters = readerChapters
        return HonbakoReaderSelection(source: source, manga: manga, chapter: chapter, startPage: startPage(at: place), laterChapters: later)
    }

    private func performSearch(query: String, generation: Int) async {
        let bootstrap = HonbakoCatalogBootstrap.shared
        #if DEBUG
        defer {
            if generation == searchGeneration {
                var resultCountsByProvider: [String: Int] = [:]
                for key in bootstrap.availableSourceKeys { resultCountsByProvider[key] = 0 }
                for book in searchResults { resultCountsByProvider[book.sourceKey, default: 0] += 1 }
                HonbakoCatalogDiagnostics.write(
                    availableSourceKeys: bootstrap.availableSourceKeys,
                    providerFailures: providerFailures,
                    searchResultCount: searchResults.count,
                    resultCountsByProvider: resultCountsByProvider,
                    searchRunning: isSearching,
                    redactingSearchText: query
                )
            }
        }
        #endif
        await bootstrap.prepare()
        guard !Task.isCancelled, generation == searchGeneration else { return }
        let loaded = await searchSourceLoader()
        guard !Task.isCancelled, generation == searchGeneration else { return }
        updateSearchSourceChoices(loaded)
        let sources = loaded.filter {
            !unavailableSearchSources.contains($0.key) && (searchSourceFilter == nil || $0.key == searchSourceFilter)
        }.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.key < $1.key : order == .orderedAscending
        }
        needsConnection = sources.isEmpty
        let byKey = Dictionary(sources.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        searchedSources = byKey
        sourceNames = Dictionary(sources.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        providerFailures = bootstrap.failures.filter { byKey[$0.key] == nil }
        guard !sources.isEmpty else {
            dropStaleSearchResults()
            isSearching = false
            searchError = String(localized: "Add a source in Settings to search for manga.")
            updateErrorMessage()
            return
        }

        await HonbakoSourceSearchPipeline.run(sourceKeys: sources.map(\.key), fetch: { key in
            guard let source = byKey[key] else {
                return ProviderOutcome(sourceKey: key, sourceName: key, entries: [], error: String(localized: "Source unavailable."))
            }
            return await Self.fetch(source: source, query: query.isEmpty ? nil : query)
        }, deliver: { [weak self] outcome in
            await self?.takeSearchResults(outcome, query: query, generation: generation)
        })
        guard !Task.isCancelled, generation == searchGeneration else { return }
        publishSearchResultsNow()
        dropStaleSearchResults()
        isSearching = false
        updateErrorMessage()
    }

    private struct ProviderOutcome: Sendable {
        let sourceKey: String
        let sourceName: String
        let entries: [HonbakoKit.Manga]
        let error: String?
    }

    nonisolated private static func fetch(source: HonbakoKit.Source, query: String?) async -> ProviderOutcome {
        do {
            let entries = try await HonbakoSearchProviderCache.shared.entries(source: source, query: query)
            return ProviderOutcome(sourceKey: source.key, sourceName: source.name, entries: entries, error: nil)
        } catch {
            return ProviderOutcome(sourceKey: source.key, sourceName: source.name, entries: [], error: error.localizedDescription)
        }
    }

    private func searchCandidates(_ manga: [HonbakoKit.Manga], sourceKey: String, query: String) -> [HonbakoBook] {
        let savedBooks = library + recentlyRead
        let saved = Dictionary(savedBooks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<MangaIdentifier> = []
        var books: [HonbakoBook] = manga.compactMap { entry in
            guard entry.sourceKey == sourceKey, seen.insert(entry.identifier).inserted else { return nil }
            guard let existing = saved[entry.identifier] else {
                return HonbakoPublicationLoader.shared.hasNothingToRead(entry.identifier) ? nil : HonbakoBook(manga: entry)
            }
            let merged = HonbakoMangaMetadata.merging(existing.manga, with: entry)
            return existing.updating(manga: merged)
        }
        if !query.isEmpty {
            let text = HonbakoSearchRanking.normalized(query)
            var localSeen = seen
            books += savedBooks.filter {
                $0.sourceKey == sourceKey && !text.isEmpty && localSeen.insert($0.id).inserted
                    && HonbakoSearchRanking.normalized($0.title).contains(text)
            }
        }
        return HonbakoSearchRanking.groups(books, query: query).flatMap(\.editions)
    }

    private func takeSearchResults(_ result: ProviderOutcome, query: String, generation: Int) async {
        let sourceKey = result.sourceKey
        guard isCurrentSearch(generation, sourceKey: sourceKey) else { return }
        if let error = result.error {
            providerFailures[sourceKey] = "\(result.sourceName): \(error)"
            updateErrorMessage()
        }
        let books = searchCandidates(result.entries, sourceKey: sourceKey, query: query)
        guard !books.isEmpty else { return }
        await coverPreparer(Array(books.prefix(Self.leadingSearchCovers)))
        guard isCurrentSearch(generation, sourceKey: sourceKey) else { return }
        foundBooks[sourceKey] = books
        if !searchSourceOrder.contains(sourceKey) { searchSourceOrder.append(sourceKey) }
        publishSearchResults()
    }

    private func isCurrentSearch(_ generation: Int, sourceKey: String) -> Bool {
        !Task.isCancelled && generation == searchGeneration && !unavailableSearchSources.contains(sourceKey)
    }

    private func publishSearchResults() {
        guard searchPublishing == nil else { return }
        guard let next = lastSearchPublish.map({ $0 + Self.searchPublishPause }), next > .now else {
            return publishSearchResultsNow()
        }
        searchPublishing = Task { [weak self] in
            do { try await Task.sleep(until: next, clock: .continuous) } catch { return }
            self?.publishSearchResultsNow()
        }
    }

    private func publishSearchResultsNow() {
        searchPublishing?.cancel()
        searchPublishing = nil
        guard !searchSourceOrder.isEmpty else { return }
        lastSearchPublish = .now
        let snapshots = Dictionary((library + recentlyRead).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let results = searchSourceOrder.flatMap { foundBooks[$0] ?? [] }.map { book in
            snapshots[book.id].map { snapshot in
                snapshot.updating(manga: HonbakoMangaMetadata.merging(snapshot.manga, with: book.manga),
                    releaseYear: book.releaseYear)
            } ?? book
        }
        if searchResultsAreStale { searchResultsAreStale = false }
        guard results != searchResults else { return }
        searchResults = results
        searchEditions = Dictionary(results.map { ($0.id, [$0]) }, uniquingKeysWith: { first, _ in first })
        updateSearchSections()
    }

    private func updateSearchSections() {
        searchSections = HonbakoSearchSourceSection.grouping(searchResults, sourceName: sourceName(for:))
    }

    private func removeSearchSource(_ key: String) {
        unavailableSearchSources.insert(key)
        foundBooks[key] = nil
        searchedSources[key] = nil
        searchSourceOrder.removeAll { $0 == key }
        searchResults.removeAll { $0.sourceKey == key }
        searchEditions = searchEditions.filter { $0.key.sourceKey != key }
        providerFailures[key] = nil
        updateSearchSections()
        updateErrorMessage()
    }

    private func replaceBook(_ book: HonbakoBook) {
        if let index = library.firstIndex(where: { $0.id == book.id }), library[index] != book { library[index] = book }
        guard let index = searchResults.firstIndex(where: { $0.id == book.id }), searchResults[index] != book else { return }
        searchResults[index] = book
        updateSearchSections()
    }

    private func scheduleRefresh() {
        guard scheduledRefresh == nil else { return }
        scheduledRefresh = Task { [weak self] in
            var start = ContinuousClock.now.advanced(by: .milliseconds(120))
            repeat {
                do { try await Task.sleep(until: start, clock: .continuous) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                start = refreshRestsUntil
            } while start > .now
            guard let self else { return }
            scheduledRefresh = nil
            refreshRestsUntil = .now.advanced(by: .seconds(1))
            await refresh()
            refreshRestsUntil = .now.advanced(by: .seconds(1))
        }
    }

    private func cancelScheduledRefresh() {
        scheduledRefresh?.cancel()
        scheduledRefresh = nil
    }

    private func beginLoading() {
        loadingCount += 1
        if !isLoading { isLoading = true }
    }

    private func endLoading() {
        loadingCount = max(0, loadingCount - 1)
        if loadingCount == 0, isLoading { isLoading = false }
    }

    private func updateErrorMessage() {
        var searching = [searchError].compactMap { $0 }
        if !providerFailures.isEmpty {
            searching.append(searchResults.isEmpty && Connection.now == .none
                ? String(localized: "Sources couldn’t be reached. Check your connection and try again.")
                : String(localized: "Some sources couldn’t be searched."))
        }
        func joined(_ messages: [String]) -> String? { messages.isEmpty ? nil : messages.joined(separator: "\n") }
        let message = joined([libraryError, operationError].compactMap { $0 } + searching)
        if errorMessage != message { errorMessage = message }
        if searchMessage != joined(searching) { searchMessage = joined(searching) }
    }

    private enum StoreError: LocalizedError {
        case mismatchedTitle
        var errorDescription: String? { String(localized: "The source returned a different title.") }
    }
}

extension HonbakoLibraryStore {
    func takeLibraryChangeAnimation() -> Bool {
        defer { animatesNextLibraryChange = false }
        return animatesNextLibraryChange
    }

    func existingTag(named name: String) -> String? {
        userTags.first { HonbakoTagName.matches($0, name) }
    }

    func setTag(_ tag: String, applied: Bool, on ids: [MangaIdentifier]) async {
        guard let name = HonbakoTagName.normalized(tag), !ids.isEmpty else { return }
        let title = existingTag(named: name) ?? name
        supersedeRefresh()
        if applied, existingTag(named: name) == nil { userTags.append(title) }
        let targets = Set(ids)
        updateBookTags { book in
            guard targets.contains(book.id) else { return book.userTags }
            let others = book.userTags.filter { !HonbakoTagName.matches($0, title) }
            return applied ? others + [title] : others
        }
        await persistTags("setTag") { context in
            context.setTag(title, to: applied, on: ids)
        }
    }

    @discardableResult
    func createTag(_ name: String, applyingTo ids: [MangaIdentifier] = []) async -> String? {
        guard let name = HonbakoTagName.normalized(name) else { return nil }
        let title = existingTag(named: name) ?? name
        if !ids.isEmpty {
            await setTag(title, applied: true, on: ids)
        } else if existingTag(named: title) == nil {
            supersedeRefresh()
            userTags.append(title)
            await persistTags("createTag") { context in
                _ = context.tag(orNew: title)
            }
        }
        return title
    }

    func renameTag(_ tag: String, to newName: String) async -> NSManagedObjectContext.TagRename {
        let result = await writeTags { context in
            let result = context.renameTag(tag, to: newName)
            if case .renamed = result, !context.keep("renameTag") {
                context.rollback()
                return NSManagedObjectContext.TagRename.unchanged
            }
            return result
        }
        guard case .renamed(let name) = result else { return result }
        supersedeRefresh()
        HonbakoTagPreferences.renameTag(tag, to: name)
        userTags = userTags.map { HonbakoTagName.matches($0, tag) ? name : $0 }
        updateBookTags { book in book.userTags.map { HonbakoTagName.matches($0, tag) ? name : $0 } }
        NotificationCenter.default.post(name: .tagsChanged, object: nil)
        await refresh()
        return result
    }

    func deleteTag(_ tag: String) async {
        supersedeRefresh()
        HonbakoTagPreferences.removeTag(tag)
        userTags.removeAll { HonbakoTagName.matches($0, tag) }
        updateBookTags { book in book.userTags.filter { !HonbakoTagName.matches($0, tag) } }
        await persistTags("deleteTag") { context in
            context.deleteTag(tag)
        }
    }

    func moveTags(fromOffsets source: IndexSet, toOffset destination: Int) async {
        var ordered = userTags
        ordered.move(fromOffsets: source, toOffset: destination)
        guard ordered != userTags else { return }
        supersedeRefresh()
        userTags = ordered
        updateBookTags { book in book.userTags }
        await persistTags("moveTags") { context in
            context.orderTags(ordered)
        }
    }

    func bookCount(forTag tag: String) -> Int {
        library.reduce(0) { count, book in
            count + (book.userTags.contains { HonbakoTagName.matches($0, tag) } ? 1 : 0)
        }
    }

    private func supersedeRefresh() {
        cancelScheduledRefresh()
        oldestCurrentRead = readCount + 1
    }

    private func updateBookTags(_ transform: (HonbakoBook) -> [String]) {
        let rank = Dictionary(userTags.enumerated().map { (HonbakoTagName.key($1), $0) }, uniquingKeysWith: { first, _ in first })
        let updated = library.map { book -> HonbakoBook in
            let tags = transform(book).enumerated().sorted {
                (rank[HonbakoTagName.key($0.element)] ?? Int.max, $0.offset) < (rank[HonbakoTagName.key($1.element)] ?? Int.max, $1.offset)
            }.map(\.element)
            return tags == book.userTags ? book : book.updating(userTags: tags)
        }
        guard updated != library else { return }
        animatesNextLibraryChange = true
        library = updated
    }

    private func persistTags(_ caller: String, _ change: @escaping @Sendable (NSManagedObjectContext) -> Void) async {
        pendingTagWrites += 1
        await writeTags { context in
            change(context)
            context.keep(caller)
        }
        pendingTagWrites -= 1
        supersedeRefresh()
        NotificationCenter.default.post(name: .tagsChanged, object: nil)
        await refresh()
    }

    private func writeTags<Result: Sendable>(_ work: @escaping @Sendable (NSManagedObjectContext) -> Result) async -> Result {
        let previous = tagWrite
        let write = Task { () -> Result in
            await previous?.value
            return await LibraryDatabase.ready().container.offMain { context in
                context.mergePolicy = LibraryDatabase.bothChanges
                return work(context)
            }
        }
        tagWrite = Task { _ = await write.value }
        return await write.value
    }
}
