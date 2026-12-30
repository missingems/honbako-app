import Foundation
import HonbakoKit

struct OfflineNews: Sendable {
    static let name = Notification.Name("Honbako.offlineNews")

    let book: MangaIdentifier
    let states: [String: OfflineState]?
}

actor OfflineKeeper {
    static let shared = OfflineKeeper(shelf: .device, earlierQueue: "Data.downloadQueueState", askingForTime: true)

    enum Hold: Hashable {
        case onlyOnWiFi
        case outOfTime
    }

    private struct Saving {
        let chapter: ChapterIdentifier
        let ticket = UUID()
        var work: Task<Void, Never>?
        var state = OfflineState.saving(page: 0, of: 0)
    }

    nonisolated let shelf: OfflineShelf
    private let file: OfflineListFile
    private let saver: ChapterSaver
    private let allowed: @Sendable () async -> Bool
    private let tell: @Sendable (OfflineNews) -> Void
    private let time: OfflineBackgroundTime?

    private lazy var list = file.open()
    private var saving: [String: Saving] = [:]
    private var holds: Set<Hold> = []
    private var mayStart = false
    private var savedSinceIdle = 0
    private var isOnWiFi = false, isBehind = false, hasTurn = false
    private var waitingForNew: [CheckedContinuation<Void, Never>] = []

    init(
        shelf: OfflineShelf, saver: ChapterSaver = ChapterSaver(), earlierQueue: String? = nil, askingForTime: Bool = false,
        allowed: @escaping @Sendable () async -> Bool = { await HonbakoProStore.shared.hasPro },
        tell: @escaping @Sendable (OfflineNews) -> Void = { NotificationCenter.default.post(name: OfflineNews.name, object: $0) }
    ) {
        (self.shelf, self.saver, self.allowed, self.tell) = (shelf, saver, allowed, tell)
        file = OfflineListFile(shelf: shelf, earlier: earlierQueue)
        time = askingForTime ? OfflineBackgroundTime() : nil
    }

    func keep(_ chapters: [HonbakoKit.Chapter], of book: HonbakoKit.Manga, byItself: Bool = false) async {
        guard await allowed() else { return }
        mayStart = true
        let wanted = chapters.map { OfflineJob($0, of: book, byItself: byItself) }.filter { !shelf.has($0.id) }
        let isAdopted = !byItself && list.adopt(wanted.map(\.id))
        let added = list.add(wanted)
        guard isAdopted || !added.isEmpty else { return }
        file.save(list)
        report(isAdopted ? wanted.map(\.id) : added.map(\.id))
        if !byItself { lift(.outOfTime) }
        goOn()
    }

    func stopNew(of book: MangaIdentifier, only chapters: Set<String>? = nil) {
        drop { $0.byItself && $0.id.mangaIdentifier == book && chapters?.contains($0.id.chapterKey) != false }
        startWhatCan()
    }

    func stop(_ chapters: [ChapterIdentifier]) {
        let ids = Set(chapters)
        drop { ids.contains($0.id) }
        startWhatCan()
    }

    func remove(_ chapters: [ChapterIdentifier]) {
        let ids = Set(chapters)
        let dropped = drop(quietly: true) { ids.contains($0.id) }
        shelf.take(chapters, awaited: list.books)
        report(Array(ids.union(dropped)))
        startWhatCan()
    }

    func remove(_ book: MangaIdentifier) {
        drop(quietly: true) { $0.id.mangaIdentifier == book }
        shelf.take(book)
        tell(OfflineNews(book: book, states: nil))
        startWhatCan()
    }

    func replace(_ chapters: [HonbakoKit.Chapter], of book: HonbakoKit.Manga) async {
        remove(chapters.map { OfflineJob($0, of: book).id })
        await keep(chapters, of: book)
    }

    func carryOn() async {
        guard await allowed() else { return }
        mayStart = true
        goOn()
    }

    func connectionChanged(to connection: Connection) {
        isOnWiFi = connection == .wifi
        defer { settleNew() }
        if connection != .wifi, Choices.savesOnWiFiOnly.value { hold(.onlyOnWiFi) } else { lift(.onlyOnWiFi) }
    }

    func appIsInFront() {
        isBehind = false
        lift(.outOfTime)
        settleNew()
    }

    func appIsBehind() {
        isBehind = true
        settleNew()
    }

    func turnBegan() {
        hasTurn = true
        settleNew()
    }

    func turnEnded() {
        hasTurn = false
        settleNew()
    }

    func newOnesAreDone() async {
        guard isSavingNew else { return }
        await withCheckedContinuation { waitingForNew.append($0) }
    }

    private var mayStartNew: Bool { isOnWiFi && (hasTurn || !isBehind) }
    private func maySave(_ job: OfflineJob) -> Bool {
        job.byItself ? mayStartNew && holds.subtracting(hasTurn ? [.outOfTime] : []).isEmpty : holds.isEmpty
    }
    private func stopWhatMayNot() {
        for (source, now) in saving where list.jobs.first(where: { $0.id == now.chapter }).map(maySave) != true {
            saving.removeValue(forKey: source)?.work?.cancel()
        }
    }
    private var isSavingNew: Bool { saving.values.contains { isNew($0.chapter) } }
    private func isNew(_ chapter: ChapterIdentifier) -> Bool { list.jobs.contains { $0.id == chapter && $0.byItself } }

    private func settleNew() {
        guard list.jobs.contains(where: \.byItself) else { return }
        stopWhatMayNot()
        report(list.jobs.filter { $0.byItself && !$0.failed }.map(\.id))
        startWhatCan()
    }

    func hold(_ reason: Hold) {
        guard holds.insert(reason).inserted else { return }
        stopWhatMayNot()
        time?.giveBack()
        report(list.jobs.map(\.id))
        startWhatCan()
    }

    func lift(_ reason: Hold) {
        guard holds.remove(reason) != nil, holds.isEmpty else { return }
        report(list.jobs.map(\.id))
        goOn()
    }

    func state(of chapter: ChapterIdentifier) -> OfflineState {
        if let now = saving[chapter.sourceKey], now.chapter == chapter { return now.state }
        if let job = list.jobs.first(where: { $0.id == chapter }) { return state(of: job) }
        return shelf.has(chapter) ? .kept : .away
    }

    func listed(of book: MangaIdentifier) -> [String: OfflineState] {
        states(list.jobs.filter { $0.id.mangaIdentifier == book })
    }

    private func state(of job: OfflineJob) -> OfflineState {
        if let now = saving[job.id.sourceKey], now.chapter == job.id { return now.state }
        return job.failed ? .failed : maySave(job) ? .waiting : .held
    }

    private func states(_ jobs: [OfflineJob]) -> [String: OfflineState] {
        Dictionary(jobs.map { ($0.id.chapterKey, state(of: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    private func report(_ chapters: [ChapterIdentifier]) {
        let listed = chapters.count == 1 ? list.jobs.filter { $0.id == chapters[0] } : list.jobs
        let jobs = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (book, ids) in Dictionary(grouping: chapters, by: \.mangaIdentifier) {
            let states = ids.map { id in (id.chapterKey, jobs[id].map(state(of:)) ?? (shelf.has(id) ? .kept : .away)) }
            tell(OfflineNews(book: book, states: Dictionary(states, uniquingKeysWith: { first, _ in first })))
        }
        time?.show(saved: savedSinceIdle, waiting: list.waiting)
    }

    private func startWhatCan() {
        defer { tellWaiting() }
        guard mayStart else { return }
        for job in list.next(besides: Set(saving.keys), where: maySave) { start(job) }
        if holds.isEmpty, saving.isEmpty || list.waiting == 0 {
            savedSinceIdle = 0
            time?.giveBack()
        }
    }

    private func tellWaiting() {
        guard !waitingForNew.isEmpty, !isSavingNew else { return }
        waitingForNew.forEach { $0.resume() }
        waitingForNew = []
    }

    private func goOn() {
        startWhatCan()
        if holds.isEmpty, !saving.isEmpty, list.waiting > 0 { time?.ask { [weak self] in await self?.hold(.outOfTime) } }
    }

    private func start(_ job: OfflineJob) {
        var now = Saving(chapter: job.id)
        let ticket = now.ticket, saver = saver, desk = shelf.desks.appendingPathComponent(ticket.uuidString, isDirectory: true)
        now.work = Task { [weak self] in
            await job.unseen {
                let result: Result<URL, any Error>
                do {
                    result = .success(try await saver.save(job, on: desk) { [weak self] page, count in
                        await self?.advance(job, ticket, to: .saving(page: page, of: count))
                    })
                } catch { result = .failure(error) }
                await self?.finish(job, ticket, result)
            }
            desk.erase()
        }
        saving[job.id.sourceKey] = now
        report([job.id])
    }

    private func isCurrent(_ job: OfflineJob, _ ticket: UUID) -> Bool { saving[job.id.sourceKey]?.ticket == ticket }

    private func advance(_ job: OfflineJob, _ ticket: UUID, to state: OfflineState) {
        guard isCurrent(job, ticket) else { return }
        saving[job.id.sourceKey]?.state = state
        report([job.id])
    }

    private func finish(_ job: OfflineJob, _ ticket: UUID, _ result: Result<URL, any Error>) {
        guard isCurrent(job, ticket) else { return }
        saving[job.id.sourceKey] = nil
        do {
            try shelf.put(result.get(), as: job.id)
            list.remove { $0.id == job.id }
            Task { [saver, shelf] in await saver.saveCover(of: job.book, on: shelf) }
        } catch {
            AppLog.problem("Keeping \(job.id.chapterKey) failed: \(error)")
            list.fail(job.id)
        }
        if !job.byItself { savedSinceIdle += 1 }
        file.save(list)
        report([job.id])
        startWhatCan()
    }

    @discardableResult
    private func drop(quietly: Bool = false, where matches: (OfflineJob) -> Bool) -> [ChapterIdentifier] {
        let gone = list.remove(where: matches).map(\.id)
        guard !gone.isEmpty else { return [] }
        for id in gone where saving[id.sourceKey]?.chapter == id { saving.removeValue(forKey: id.sourceKey)?.work?.cancel() }
        file.save(list)
        if !quietly { report(gone) }
        return gone
    }
}

private extension OfflineJob {
    func unseen(_ work: () async -> Void) async {
        await HonbakoSourceUrgency.$current.withValue(.background) {
            #if HONBAKO_APP && HONBAKO_JAVA_EXTENSIONS
            await HonbakoCloudflareCheck.$mayInterrupt.withValue(!byItself) { await work() }
            #else
            await work()
            #endif
        }
    }
}
