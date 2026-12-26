import Foundation
import HonbakoKit

struct HonbakoPublication: Codable, Equatable, Sendable {
    var status: HonbakoKit.PublishingStatus
    var count: Int
    var inVolumes = false
    var languages: [String]?
    var hasNothingToRead: Bool?
    var cover: String?

    var isKnown: Bool { status != .unknown || count > 0 }

    func summary(isFinished: Bool = false) -> String? {
        let state: String? = if isFinished { String(localized: "Finished") } else {
            switch status {
            case .ongoing: NSLocalizedString("status.ongoing")
            case .completed: String(localized: "Ended")
            case .hiatus: NSLocalizedString("status.paused")
            case .cancelled: NSLocalizedString("status.stopped")
            case .unknown: nil
            }
        }
        let amount: String? = switch count {
        case ...0: nil
        case 1: inVolumes ? String(localized: "1 volume") : String(localized: "1 chapter")
        default: inVolumes ? String(localized: "\(count) volumes") : state == nil ? String(localized: "\(count) chapters") : String(localized: "\(count) ch.")
        }
        let parts = [state, amount].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

@MainActor
final class HonbakoPublicationLoader {
    typealias Fetch = @Sendable (HonbakoBook, HonbakoKit.Source) async throws -> HonbakoPublication

    static let shared = HonbakoPublicationLoader(file: URL.cachesDirectory.appendingPathComponent("HonbakoPublications.json"))
    static let limit = 1500
    static let freshness: TimeInterval = 24 * 60 * 60
    static let endedFreshness: TimeInterval = 14 * 24 * 60 * 60

    struct Record: Codable, Equatable {
        let publication: HonbakoPublication
        let checked: Date

        func isFresh(at now: Date) -> Bool {
            now.timeIntervalSince(checked) < (publication.status == .completed ? endedFreshness : freshness)
        }
    }

    private struct Request {
        let id: UUID
        let key: String
        let book: HonbakoBook
        let source: HonbakoKit.Source
        let answer: CheckedContinuation<HonbakoPublication?, Never>
    }

    private let file: URL?
    private let fetch: Fetch
    private let concurrency: Int
    private let perMinute: Int
    private let now: () -> Date
    private var records: [String: Record] = [:]
    private var waiting: [Request] = []
    private var running: [String: (task: Task<Void, Never>, requests: [Request])] = [:]
    private var starts: [Date] = []
    private var saved: Task<[String: Record], Never>?
    private var emptyHanded: [String: Date] = [:]
    private var resting: [String: Date] = [:]
    private var failuresInARow: [String: Int] = [:]
    private var pacing: Task<Void, Never>?
    private var saving: Task<Void, Never>?

    init(file: URL? = nil, concurrency: Int = 2, perMinute: Int = 60, now: @escaping () -> Date = { .now }, fetch: Fetch? = nil) {
        self.file = file
        self.concurrency = max(1, concurrency)
        self.perMinute = max(1, perMinute)
        self.now = now
        self.fetch = fetch ?? Self.load
        guard let file else { return }
        saved = Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file) else { return [:] }
            return (try? JSONDecoder().decode([String: Record].self, from: data)) ?? [:]
        }
        Task { await recall() }
    }

    func recall() async {
        guard let saved else { return }
        let earlier = await saved.value
        guard self.saved != nil else { return }
        self.saved = nil
        records.merge(earlier) { asked, _ in asked }
    }

    func known(_ book: HonbakoBook) -> HonbakoPublication? { records[book.id.description]?.publication }

    func hasNothingToRead(_ id: MangaIdentifier) -> Bool {
        emptyHanded[id.description].map { now().timeIntervalSince($0) < 10 * 60 } ?? false
    }

    func publication(of book: HonbakoBook, from source: HonbakoKit.Source) async -> HonbakoPublication? {
        await recall()
        let key = book.id.description
        if let record = records[key], record.isFresh(at: now()) { return record.publication }
        guard !rests(key), !rests(source.key) else { return known(book) }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { answer in
                guard !Task.isCancelled else { return answer.resume(returning: nil) }
                let request = Request(id: id, key: key, book: book, source: source, answer: answer)
                if running[key] != nil { running[key]?.requests.append(request) } else { waiting.append(request) }
                startNext()
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func rests(_ key: String) -> Bool {
        guard let until = resting[key] else { return false }
        if until > now() { return true }
        resting[key] = nil
        return false
    }

    private func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index).answer.resume(returning: nil)
            return
        }
        for (key, entry) in running {
            guard let index = entry.requests.firstIndex(where: { $0.id == id }) else { continue }
            entry.requests[index].answer.resume(returning: nil)
            running[key]?.requests.remove(at: index)
            if running[key]?.requests.isEmpty == true { entry.task.cancel() }
            return
        }
    }

    private func startNext() {
        while running.count < concurrency, !waiting.isEmpty {
            let now = now()
            starts.removeAll { now.timeIntervalSince($0) >= 60 }
            if starts.count >= perMinute, let first = starts.first {
                guard pacing == nil else { return }
                pacing = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(0.05, 60 - now.timeIntervalSince(first))))
                    self?.pacing = nil
                    self?.startNext()
                }
                return
            }
            let request = waiting.removeFirst()
            guard !rests(request.source.key) else { request.answer.resume(returning: known(request.book)); continue }
            if running[request.key] != nil { running[request.key]?.requests.append(request); continue }
            starts.append(now)
            let fetch = fetch
            let task = Task { [weak self] in
                let result: Result<HonbakoPublication, Error>
                do {
                    result = .success(try await HonbakoSourceUrgency.$current.withValue(.background) {
                        try await fetch(request.book, request.source)
                    })
                } catch { result = .failure(error) }
                self?.finish(request.key, sourceKey: request.source.key, wasCancelled: Task.isCancelled, result)
            }
            running[request.key] = (task, [request])
        }
    }

    private func finish(_ key: String, sourceKey: String, wasCancelled: Bool, _ result: Result<HonbakoPublication, Error>) {
        let requests = (running.removeValue(forKey: key)?.requests ?? []) + waiting.filter { $0.key == key }
        waiting.removeAll { $0.key == key }
        if wasCancelled, case .failure = result, !requests.isEmpty {
            waiting.insert(contentsOf: requests, at: 0)
            return startNext()
        }
        var answer: HonbakoPublication?
        switch result {
        case .success(let publication):
            failuresInARow[sourceKey] = nil
            emptyHanded[key] = publication.hasNothingToRead == true ? now() : nil
            if publication.isKnown {
                answer = publication
                records[key] = Record(publication: publication, checked: now())
                save()
            } else { resting[key] = now().addingTimeInterval(60 * 60) }
        case .failure(let error):
            answer = records[key]?.publication
            guard !wasCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { break }
            resting[key] = now().addingTimeInterval(10 * 60)
            let failures = failuresInARow[sourceKey, default: 0] + 1
            failuresInARow[sourceKey] = failures
            if failures >= 3 {
                resting[sourceKey] = now().addingTimeInterval(10 * 60)
                failuresInARow[sourceKey] = nil
            }
        }
        requests.forEach { $0.answer.resume(returning: answer) }
        startNext()
    }

    private func save() {
        guard let file, saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            await recall()
            saving = nil
            if records.count > Self.limit {
                let kept = records.sorted { $0.value.checked > $1.value.checked }.prefix(Self.limit * 4 / 5)
                records = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
            }
            let records = records
            await Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(records) else { return }
                try? data.write(to: file, options: .atomic)
            }.value
        }
    }

    nonisolated static func load(_ book: HonbakoBook, from source: HonbakoKit.Source) async throws -> HonbakoPublication {
        let fetched = try await HonbakoSeriesUpdateCache.shared.update(book.manga, from: source,
            needsDetails: book.manga.status == .unknown, needsChapters: book.manga.chapters == nil)
        let manga = HonbakoMangaMetadata.merging(book.manga, with: fetched)
        var publication = book.updating(manga: manga).publication
        let chapters = manga.chapters ?? []
        let downloaded = chapters.contains(where: \.locked) ? await HonbakoDownloadedChapters.of(book.id) : .init(folders: [])
        let readable = readableChapters(in: chapters) { downloaded.contains($0.key) }
        publication.languages = Array(Set(readable.compactMap(\.language))).sorted()
        publication.hasNothingToRead = readable.isEmpty
        if book.manga.cover?.isEmpty != false { publication.cover = manga.cover }
        return publication
    }

    nonisolated static func readableChapters(in chapters: [HonbakoKit.Chapter],
                                             isDownloaded: (HonbakoKit.Chapter) -> Bool) -> [HonbakoKit.Chapter] {
        chapters.filter { !$0.locked || isDownloaded($0) }
    }
}
