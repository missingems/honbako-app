import HonbakoKit
import Combine
import Foundation

@MainActor
final class HonbakoReaderChapterState: ObservableObject {
    @Published private(set) var reading: [String: HonbakoChapterReadingProgress] = [:]
    @Published private(set) var offline: [String: OfflineState] = [:]
    private var batch: Set<String> = []
    private var mangaID: MangaIdentifier?
    private var chapterKeys: Set<String> = []
    private var observers: Set<AnyCancellable> = []
    private var currentKey = ""
    private var currentPage = 0
    private var currentTotal = 0
    private var generation = 0

    var underway: [String] { offline.filter { $0.value.isUnderway }.keys.sorted() }
    var waitsForWiFi: Bool { !underway.isEmpty && underway.allSatisfy { offline[$0] == .held } }
    var failed: Set<String> { Set(offline.filter { $0.value == .failed }.keys) }
    var hasCopies: Bool { offline.values.contains { $0 == .kept || $0 == .failed } }
    var progress: Double? {
        guard offline.values.contains(where: \.isUnderway), !batch.isEmpty else { return nil }
        let done = batch.reduce(0.0) { sum, key in
            switch offline[key] {
            case .kept: sum + 1
            case let .saving(page, count) where count > 0: sum + min(1, Double(page) / Double(count))
            default: sum
            }
        }
        return done / Double(batch.count)
    }

    init(mangaID: MangaIdentifier? = nil, chapterKeys: Set<String> = []) {
        self.mangaID = mangaID
        self.chapterKeys = chapterKeys
        NotificationCenter.default.publisher(for: OfflineNews.name).sink { [weak self] notification in
            guard let news = notification.object as? OfflineNews else { return }
            Task { @MainActor [weak self] in await self?.hear(news) }
        }.store(in: &observers)
        for name in [Notification.Name.readingChanged, .chaptersRead, .pageReached] {
            NotificationCenter.default.publisher(for: name).sink { [weak self] _ in
                Task { @MainActor [weak self] in await self?.refresh() }
            }.store(in: &observers)
        }
    }

    func configure(manga: HonbakoKit.Manga?, chapters: [HonbakoKit.Chapter],
                   currentKey: String, currentPage: Int, currentTotal: Int) async {
        mangaID = manga?.identifier
        chapterKeys = Set(chapters.map(\.key))
        self.currentKey = currentKey
        self.currentPage = currentPage
        self.currentTotal = currentTotal
        await refresh()
    }

    func refresh() async {
        guard let mangaID else { return }
        generation += 1
        let request = generation
        let history = await Self.history(for: mangaID)
        let listed = await OfflineKeeper.shared.listed(of: mangaID)
        let kept = await OfflineShelf.device.names(of: mangaID)
        guard request == generation, self.mangaID == mangaID else { return }
        reading = history
        if currentPage > 0 || currentTotal > 0 {
            reading[currentKey] = .init(page: currentPage, total: currentTotal,
                completed: currentTotal > 0 && currentPage >= currentTotal)
        }
        let states = Dictionary(uniqueKeysWithValues: chapterKeys.map { key in
            (key, listed[key] ?? (kept.contains(key.asFileName) ? .kept : .away))
        })
        let finished: Set<String> = underway.isEmpty ? [] : batch.filter { states[$0] == .kept }
        batch = finished.union(states.filter { $0.value.isUnderway }.keys)
        offline = states
    }

    func hear(_ news: OfflineNews) async {
        guard news.book == mangaID else { return }
        guard let states = news.states else { return await refresh() }
        for (key, state) in states where chapterKeys.contains(key) { apply(state, to: key) }
    }

    private func apply(_ state: OfflineState, to key: String) {
        if case let .saving(_, count) = state {
            if [.kept, .failed].contains(offline[key]) { return }
            if count > 0, reading[key]?.total ?? 0 == 0 { reading[key, default: .init()].total = count }
        }
        if state.isUnderway, underway.isEmpty { batch = [] }
        if state.isUnderway { batch.insert(key) } else if state == .away { batch.remove(key) }
        offline[key] = state
    }

    private static func history(for id: MangaIdentifier) async -> [String: HonbakoChapterReadingProgress] {
        await LibraryDatabase.shared.container.offMain { context in
            Dictionary(context.book(id).bookmarks.map {
                ($0.chapterId, HonbakoChapterReadingProgress(page: Int($0.progress), total: Int($0.total), completed: $0.completed))
            }, uniquingKeysWith: { first, _ in first })
        }
    }
}
