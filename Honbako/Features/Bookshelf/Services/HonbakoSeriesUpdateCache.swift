import Foundation
import HonbakoKit

actor HonbakoSeriesUpdateCache {
    static let shared = HonbakoSeriesUpdateCache()

    struct Answer: Sendable {
        let manga: HonbakoKit.Manga
        let isKept: Bool
    }

    private struct Parts: OptionSet, Sendable {
        let rawValue: Int
        static let details = Parts(rawValue: 1 << 0)
        static let chapters = Parts(rawValue: 1 << 1)
    }

    private struct Key: Hashable {
        let sourceKey: String
        let source: ObjectIdentifier
        let version: Int
        let preferences: Int
        let mangaKey: String
    }

    private struct Entry {
        let source: HonbakoKit.Source
        var details: (manga: HonbakoKit.Manga, stored: Date)?
        var chapters: (list: [HonbakoKit.Chapter], stored: Date)?
        var stored: Date { max(details?.stored ?? .distantPast, chapters?.stored ?? .distantPast) }
    }

    private struct Flight {
        let id: UUID
        let parts: Parts
        let began: HonbakoSourceUrgency
        let urgency: HonbakoSourceUrgency.Shared
        let task: Task<Void, Never>
        var waiting: [UUID: CheckedContinuation<HonbakoKit.Manga, Error>] = [:]
    }

    private let lifetime: TimeInterval
    private let maximumBooks: Int
    private let maximumChapters: Int
    private let grace: Duration
    private let now: @Sendable () -> Date
    private var entries: [Key: Entry] = [:]
    private var flights: [Key: Flight] = [:]

    init(lifetime: TimeInterval = 10 * 60, maximumBooks: Int = 64, maximumChapters: Int = 12_000,
         grace: Duration = .seconds(1), now: @escaping @Sendable () -> Date = { .now }) {
        self.lifetime = lifetime
        self.maximumBooks = max(1, maximumBooks)
        self.maximumChapters = max(0, maximumChapters)
        self.grace = grace
        self.now = now
    }

    func update(_ manga: HonbakoKit.Manga, from source: HonbakoKit.Source,
                needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        try await answer(manga, from: source, needsDetails: needsDetails, needsChapters: needsChapters).manga
    }

    func answer(_ manga: HonbakoKit.Manga, from source: HonbakoKit.Source,
                needsDetails: Bool, needsChapters: Bool, refreshing: Bool = false) async throws -> Answer {
        try Task.checkCancellation()
        var missing: Parts = []
        if needsDetails { missing.insert(.details) }
        if needsChapters { missing.insert(.chapters) }
        let key = Self.key(of: manga, from: source)
        var result = manga
        func take(_ parts: Parts, _ fetched: HonbakoKit.Manga) {
            if parts.contains(.details), missing.contains(.details) {
                var details = fetched
                details.chapters = nil
                result = result.filled(from: details)
            }
            if parts.contains(.chapters), missing.contains(.chapters), let chapters = fetched.chapters, !chapters.isEmpty {
                result.chapters = chapters
            }
            missing.subtract(parts)
        }

        if !refreshing, let entry = entries[key] {
            if let details = entry.details, isFresh(details.stored) { take(.details, details.manga) }
            if let chapters = entry.chapters, isFresh(chapters.stored) {
                var listed = manga
                listed.chapters = chapters.list
                take(.chapters, listed)
            }
        }
        guard !missing.isEmpty else { return Answer(manga: result, isKept: true) }

        let keeps = !refreshing || entries[key] != nil
        if refreshing { entries[key] = nil }
        var mayAskAfterAnother = true
        while !missing.isEmpty {
            let joined = flights[key]
            let flight = joined ?? ask(missing, about: manga, from: source, key: key, keeps: keeps)
            do {
                take(flight.parts, try await wait(for: flight, key: key))
            } catch {
                guard joined != nil, mayAskAfterAnother, !Task.isCancelled,
                      HonbakoSourceUrgency.current > flight.began else { throw error }
                mayAskAfterAnother = false
            }
        }
        return Answer(manga: result, isKept: false)
    }

    func keptChapters(of manga: HonbakoKit.Manga, from source: HonbakoKit.Source) -> [HonbakoKit.Chapter]? {
        entries[Self.key(of: manga, from: source)]?.chapters.flatMap { isFresh($0.stored) ? $0.list : nil }
    }

    func forget(sourceKey: String, mangaKey: String? = nil) {
        entries = entries.filter { $0.key.sourceKey != sourceKey || (mangaKey != nil && $0.key.mangaKey != mangaKey) }
    }

    private static func key(of manga: HonbakoKit.Manga, from source: HonbakoKit.Source) -> Key {
        Key(sourceKey: source.key, source: ObjectIdentifier(source), version: source.version,
            preferences: HonbakoSearchSourcePreferences.fingerprint(sourceKey: source.key), mangaKey: manga.key)
    }

    private func isFresh(_ stored: Date) -> Bool { now().timeIntervalSince(stored) < lifetime }

    private func ask(_ parts: Parts, about manga: HonbakoKit.Manga, from source: HonbakoKit.Source, key: Key, keeps: Bool) -> Flight {
        let id = UUID()
        let urgency = HonbakoSourceUrgency.Shared(HonbakoSourceUrgency.current)
        let task = Task {
            let result: Result<HonbakoKit.Manga, Error>
            do {
                result = .success(try await HonbakoSourceUrgency.$shared.withValue(urgency) {
                    try await source.refreshBook(manga: manga, needsDetails: parts.contains(.details),
                                                    needsChapters: parts.contains(.chapters))
                })
            } catch { result = .failure(error) }
            finish(key, id: id, source: source, keeps: keeps, result)
        }
        let flight = Flight(id: id, parts: parts, began: HonbakoSourceUrgency.current, urgency: urgency, task: task)
        flights[key] = flight
        return flight
    }

    private func finish(_ key: Key, id: UUID, source: HonbakoKit.Source, keeps: Bool, _ result: Result<HonbakoKit.Manga, Error>) {
        guard let flight = flights[key], flight.id == id else { return }
        flights[key] = nil
        if keeps, case .success(let manga) = result { keep(manga, flight.parts, key: key, source: source) }
        flight.waiting.values.forEach { $0.resume(with: result) }
    }

    private func keep(_ manga: HonbakoKit.Manga, _ parts: Parts, key: Key, source: HonbakoKit.Source) {
        let date = now()
        entries = entries.filter { isFresh($0.value.stored) }
        var entry = entries[key] ?? Entry(source: source)
        if parts.contains(.details) {
            var details = manga
            details.chapters = nil
            entry.details = (details, date)
        }
        if parts.contains(.chapters) {
            let chapters = manga.chapters ?? []
            entry.chapters = chapters.count <= maximumChapters ? (chapters, date) : nil
        }
        entries[key] = entry
        func holdsTooMuch() -> Bool {
            entries.count > maximumBooks || entries.values.reduce(0) { $0 + ($1.chapters?.list.count ?? 0) } > maximumChapters
        }
        while holdsTooMuch(), let oldest = entries.filter({ $0.key != key }).min(by: { $0.value.stored < $1.value.stored })?.key {
            entries[oldest] = nil
        }
    }

    private func wait(for flight: Flight, key: Key) async throws -> HonbakoKit.Manga {
        flight.urgency.raise(to: HonbakoSourceUrgency.current)
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer in
                guard flights[key]?.id == flight.id else { return answer.resume(throwing: CancellationError()) }
                flights[key]?.waiting[waiter] = answer
                if Task.isCancelled { leave(key, flight: flight.id, waiter: waiter) }
            }
        } onCancel: {
            Task { await self.leave(key, flight: flight.id, waiter: waiter) }
        }
    }

    private func leave(_ key: Key, flight id: UUID, waiter: UUID) {
        guard flights[key]?.id == id, let answer = flights[key]?.waiting.removeValue(forKey: waiter) else { return }
        answer.resume(throwing: CancellationError())
        guard flights[key]?.waiting.isEmpty == true else { return }
        Task {
            try? await Task.sleep(for: grace)
            guard let flight = flights[key], flight.id == id, flight.waiting.isEmpty else { return }
            flights[key] = nil
            flight.task.cancel()
        }
    }
}
