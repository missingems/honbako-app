import HonbakoKit
import Foundation
import os

actor HonbakoChapterPageListCache {
    struct Key: Hashable, Sendable {
        let sourceInstance: ObjectIdentifier
        let sourceKey: String
        let sourceVersion: Int
        let mangaKey: String
        let chapterKey: String
        let language: String

        init(source: HonbakoKit.Source, manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) {
            sourceInstance = ObjectIdentifier(source)
            sourceKey = source.key
            sourceVersion = source.version
            mangaKey = manga.key
            chapterKey = chapter.key
            language = HonbakoChapterLanguage.normalized(chapter.language ?? source.languages.first) ?? ""
        }

        init(sourceInstance: ObjectIdentifier, sourceKey: String, sourceVersion: Int = 1,
             mangaKey: String, chapterKey: String, language: String) {
            self.sourceInstance = sourceInstance
            self.sourceKey = sourceKey
            self.sourceVersion = sourceVersion
            self.mangaKey = mangaKey
            self.chapterKey = chapterKey
            self.language = language
        }
    }

    enum Standing: Sendable {
        case asking(Task<Verdict, Never>)
        case changed(HonbakoPageListChange)
    }

    enum Verdict: Sendable {
        case stands
        case changed(HonbakoPageListChange)
        case dropped

        var endIsShown: Bool {
            switch self {
            case .stands: true
            case .changed(let change): change.endIsShown
            case .dropped: false
            }
        }
    }

    static let shared = HonbakoChapterPageListCache(kept: HonbakoKeptPageLists())
    private struct Entry {
        let pages: [HonbakoKit.Page]
        let source: HonbakoKit.Source?
        let expires: Date
        let stored: Date
        let cost: Int
    }
    private struct Shown {
        let pages: [HonbakoKit.Page]
        let numbers: [URL: Int]
        let opened: Date
        let check: UUID
        let settled: Task<Verdict, Never>
        var standing: Standing?
        var listed: [HonbakoKit.Page]?
    }
    private struct Flight {
        let id: UUID
        let started: Date
        let task: Task<[HonbakoKit.Page], Error>
    }
    private var entries: [Key: Entry] = [:]
    private var flights: [Key: Flight] = [:]
    private var shown: [Key: Shown] = [:] {
        didSet {
            let current = shown.compactMapValues(\.standing)
            standings.withLock { $0 = current }
        }
    }
    private nonisolated let standings = OSAllocatedUnfairLock(initialState: [Key: Standing]())
    private let kept: HonbakoKeptPageLists?
    private let holdsPicture: @Sendable (URL) -> Bool
    private let mayKeep: @Sendable () -> Bool
    private let isOffline: @Sendable () -> Bool
    private var writing: [Key: (id: UUID, task: Task<Void, Never>)] = [:]
    private let lifetime: TimeInterval = 60
    private let maximumEntries = 8
    private let maximumCost = 4 * 1024 * 1024

    init(kept: HonbakoKeptPageLists? = nil,
         holdsPicture: @escaping @Sendable (URL) -> Bool = HonbakoKeptPageLists.holdsPicture,
         mayKeep: @escaping @Sendable () -> Bool = { !Choices.readsInPrivate.value },
         isOffline: @escaping @Sendable () -> Bool = { Connection.now == .none }) {
        self.kept = kept
        self.holdsPicture = holdsPicture
        self.mayKeep = mayKeep
        self.isOffline = isOffline
    }

    nonisolated func standing(of key: Key) -> Standing? { standings.withLock { $0[key] } }

    func pages(for key: Key, source: HonbakoKit.Source? = nil, forceRefresh: Bool = false, landing: Int? = nil,
               length: Int = 0, now: Date = .now,
               load: @escaping @Sendable () async throws -> [HonbakoKit.Page]) async throws -> [HonbakoKit.Page] {
        try Task.checkCancellation()
        entries = entries.filter { $0.value.expires > now }
        let last = forceRefresh ? (entry: entries[key], shown: shown[key]) : nil
        if forceRefresh { await invalidate(key, keepsList: true) }
        if let cached = entries[key] { return cached.pages }
        if let landing, flights[key] == nil, let list = await kept?.list(for: key, now: now), opens(list, at: landing, length: length),
           entries[key] == nil, flights[key] == nil {
            return await show(list, for: key, source: source, now: now, load: load)
        }
        let flight: Flight
        if let active = flights[key] {
            flight = active
        } else {
            if flights.count >= maximumEntries,
               let oldest = flights.min(by: { $0.value.started < $1.value.started })?.key {
                flights.removeValue(forKey: oldest)?.task.cancel()
            }
            flight = Flight(id: UUID(), started: now, task: Task { try await load() })
            flights[key] = flight
        }
        let asked = ContinuousClock.now
        var hasAnswered = false
        do {
            let pages = try await flight.task.value
            hasAnswered = true
            let now = Self.date(now, after: asked)
            let ownsFlight = flights[key]?.id == flight.id
            if ownsFlight {
                flights[key] = nil
                if shown[key]?.check != flight.id { shown[key] = nil }
                await store(pages, for: key, source: source, now: now)
                keep(pages, for: key, now: now)
            }
            try Task.checkCancellation()
            if ownsFlight {
                await HonbakoChapterAvailability.shared.record(pages.isEmpty ? .unavailable : .available, for: key,
                    expires: pages.isEmpty ? now.addingTimeInterval(300) : entries[key]?.expires ?? now)
            }
            return pages
        } catch {
            let ownsFlight = flights[key]?.id == flight.id
            if ownsFlight { flights[key] = nil }
            if HonbakoOpenFailure.refusesChapter(error), !isOffline() {
                if ownsFlight { await dropKept(key) }
            } else if let last, !hasAnswered, !flight.task.isCancelled, flights[key] == nil {
                await putBack(last.entry, last.shown, for: key, now: Self.date(now, after: asked))
            }
            throw error
        }
    }

    private func putBack(_ entry: Entry?, _ list: Shown?, for key: Key, now: Date) async {
        if shown[key] == nil, var list {
            if case .asking = list.standing { list.standing = nil }
            shown[key] = list
        }
        guard entries[key] == nil, let entry, entry.expires > now else { return }
        entries[key] = entry
        await HonbakoChapterAvailability.shared.record(.available, for: key, expires: entry.expires)
    }

    func invalidate(_ key: Key, keepsList: Bool = false) async {
        entries[key] = nil
        shown[key] = nil
        flights.removeValue(forKey: key)?.task.cancel()
        if !keepsList { await dropKept(key) }
        await HonbakoChapterAvailability.shared.clear(key)
    }

    func forget(sourceKey: String) async {
        for key in writing.keys where key.sourceKey == sourceKey { writing.removeValue(forKey: key)?.task.cancel() }
        await kept?.forget(sourceKey: sourceKey)
    }

    @MainActor static func lookAfterKeptLists() {
        _ = HonbakoChapterAvailability.shared
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(20))
            await shared.kept?.dropOld()
        }
    }

    private static func date(_ start: Date, after asked: ContinuousClock.Instant) -> Date {
        start.addingTimeInterval(asked.duration(to: .now) / .seconds(1))
    }

    private func store(_ pages: [HonbakoKit.Page], for key: Key, source: HonbakoKit.Source?, now: Date) async {
        guard let cost = Self.cost(of: pages) else { return }
        entries[key] = Entry(pages: pages, source: source, expires: now.addingTimeInterval(lifetime),
                             stored: now, cost: cost)
        while entries.count > maximumEntries || entries.values.reduce(0, { $0 + $1.cost }) > maximumCost {
            guard let oldest = entries.min(by: { $0.value.stored < $1.value.stored })?.key else { break }
            entries[oldest] = nil
            await HonbakoChapterAvailability.shared.clear(oldest)
        }
    }

    private func keep(_ pages: [HonbakoKit.Page], for key: Key, now: Date) {
        guard let kept, mayKeep() else { return }
        let id = UUID()
        writing[key]?.task.cancel()
        writing[key] = (id, Task(priority: .utility) {
            await kept.keep(pages, for: key, now: now)
            if writing[key]?.id == id { writing[key] = nil }
        })
    }

    private func dropKept(_ key: Key) async {
        writing.removeValue(forKey: key)?.task.cancel()
        await kept?.remove(key)
    }

    private func opens(_ pages: [HonbakoKit.Page], at landing: Int, length: Int) -> Bool {
        guard Self.cost(of: pages) != nil, landing <= pages.count, length <= 0 || length == pages.count else { return false }
        let landing = max(landing, 1)
        return (max(1, landing - 1)...min(pages.count, landing + 1)).allSatisfy { number in
            pages[number - 1].address.map(holdsPicture) ?? false
        }
    }

    private func show(_ pages: [HonbakoKit.Page], for key: Key, source: HonbakoKit.Source?, now: Date,
                      load: @escaping @Sendable () async throws -> [HonbakoKit.Page]) async -> [HonbakoKit.Page] {
        let check = Flight(id: UUID(), started: now, task: Task { try await load() })
        flights[key] = check
        if shown.count >= maximumEntries, let oldest = shown.min(by: { $0.value.opened < $1.value.opened })?.key { shown[oldest] = nil }
        let settled = Task { await settle(key, check, source: source, now: now) }
        shown[key] = Shown(pages: pages, numbers: Dictionary(pages.enumerated().compactMap { number, page in page.address.map { ($0, number) } },
                                                             uniquingKeysWith: { first, _ in first }),
                           opened: now, check: check.id, settled: settled, standing: .asking(settled))
        await store(pages, for: key, source: source, now: now)
        await HonbakoChapterAvailability.shared.record(.available, for: key, expires: now.addingTimeInterval(lifetime))
        return pages
    }

    private func settle(_ key: Key, _ check: Flight, source: HonbakoKit.Source?, now: Date) async -> Verdict {
        let asked = ContinuousClock.now
        let result = await check.task.result
        let now = Self.date(now, after: asked)
        guard let list = shown[key], list.check == check.id else { return .dropped }
        if flights[key]?.id == check.id { flights[key] = nil }
        switch result {
        case .success(let pages) where HonbakoKeptPageLists.mayBeStandIn(pages):
            shown[key]?.standing = nil
        case .success(let pages) where !pages.isEmpty:
            let change = list.pages.count == pages.count ? nil : HonbakoPageListChange(key: key, shown: list.pages, listed: pages)
            if list.pages == pages { shown[key] = nil } else {
                shown[key]?.listed = pages
                shown[key]?.standing = change.map(Standing.changed)
            }
            await store(pages, for: key, source: source, now: now)
            keep(pages, for: key, now: now)
            await HonbakoChapterAvailability.shared.record(.available, for: key, expires: now.addingTimeInterval(lifetime))
            guard let change else { return .stands }
            await MainActor.run { NotificationCenter.default.post(name: HonbakoPageListChange.notification, object: change) }
            return .changed(change)
        case .success:
            shown[key]?.standing = nil
            entries[key] = nil
            await dropKept(key)
            await HonbakoChapterAvailability.shared.record(.unavailable, for: key, expires: now.addingTimeInterval(300))
        case .failure(let error):
            shown[key]?.standing = nil
            guard HonbakoOpenFailure.refusesChapter(error), !isOffline() else { return .stands }
            entries[key] = nil
            await dropKept(key)
            await HonbakoChapterAvailability.shared.clear(key)
        }
        return .stands
    }

    func address(of url: URL, context: PageContext?) async -> (url: URL, context: PageContext?) {
        guard let key = shown.first(where: { $0.value.numbers[url] != nil })?.key, let list = shown[key],
              let number = list.numbers[url], !holdsPicture(url) else { return (url, context) }
        let (answers, answered) = AsyncStream.makeStream(of: Void.self)
        Task {
            _ = await list.settled.value
            answered.finish()
        }
        for await _ in answers {}
        guard !Task.isCancelled, let listed = shown[key]?.listed else { return (url, context) }
        let page = listed.first { $0.address == url } ?? (listed.indices.contains(number) ? listed[number] : nil)
        guard case .at(let today, let context)? = page?.leaf else { return (url, context) }
        return (today, context)
    }

    private static func cost(of pages: [HonbakoKit.Page]) -> Int? {
        guard !pages.isEmpty, pages.count <= 512 else { return nil }
        var cost = 0
        for page in pages {
            guard case let .at(url, context) = page.leaf,
                  ["https", "http"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            cost += url.absoluteString.utf8.count
            for (key, value) in context ?? [:] { cost += key.utf8.count + value.utf8.count }
            guard cost <= 1024 * 1024 else { return nil }
        }
        return cost
    }
}
