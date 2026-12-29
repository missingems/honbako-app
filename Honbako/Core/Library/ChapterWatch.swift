import CoreData
import Foundation
import HonbakoKit

actor ChapterWatch {
    static let shared = ChapterWatch()

    private static let turn = BackgroundTurn("libraryRefresh", needsNetwork: true)
    private var round: Task<Void, Never>?

    static func interval(of choice: String) -> TimeInterval? {
        let day: TimeInterval = 86_400
        return ["12hours": day / 2, "daily": day, "2days": 2 * day, "weekly": 7 * day][choice]
    }

    nonisolated func register() {
        Self.turn.register {
            await OfflineKeeper.shared.turnBegan()
            await self.look()
            await OfflineKeeper.shared.newOnesAreDone()
            await OfflineKeeper.shared.turnEnded()
        } tidyUp: {
            await OfflineKeeper.shared.turnEnded()
            await self.stop()
        }
    }

    func plan(mayLookNow: Bool = true) async {
        guard let interval = Self.interval(of: Choices.looksForChapters.value) else { return Self.turn.cancel() }
        let due = AppNotes.lastLookForChapters.value.addingTimeInterval(interval)
        if due > .now { return await Self.turn.ask(after: due) }
        if mayLookNow, !AppNotes.isLookingForChapters.value { return await look() }
        await Self.turn.ask(after: .now.addingTimeInterval(interval))
    }

    private func stop() async {
        guard let round else { return await plan(mayLookNow: false) }
        round.cancel()
        await round.value
    }

    func look() async {
        if Task.isCancelled { return }
        if let round { return await round.value }
        AppNotes.isLookingForChapters.value = true
        let round = Task {
            await HonbakoSourceUrgency.$current.withValue(.background) { await Self.lookThroughShelf() }
            AppNotes.isLookingForChapters.forget()
            await MainActor.run { NotificationCenter.default.post(name: .shelfChanged, object: nil) }
            await plan(mayLookNow: false)
            self.round = nil
        }
        self.round = round
        await round.value
    }

    private static func lookThroughShelf() async {
        #if HONBAKO_APP && HONBAKO_JAVA_EXTENSIONS
        await HonbakoCloudflareCheck.$mayInterrupt.withValue(false) { await lookAtBooks() }
        #else
        await lookAtBooks()
        #endif
    }

    private static func lookAtBooks() async {
        _ = await UserAgentProvider.shared.getUserAgent()
        await SourceList.shared.ready()
        await ServerPlaces.shared.send()
        if Choices.looksOnWiFiOnly.value, Connection.now != .wifi { return }
        guard let books = await booksToLookAt() else { return }

        let withDetails = Choices.looksForDetailsToo.value
        for book in books {
            guard !Task.isCancelled else { break }
            guard let source = await SourceList.shared.source(book.sourceKey) else { continue }
            do {
                let answer = try await HonbakoLanguageChapterLoader.update(source: source, manga: book, needsDetails: withDetails)
                if let news = await keep(answer, of: book, withDetails: withDetails) {
                    await HonbakoInbox.shared.recordChapters(news)
                    await NotificationManager.shared.enqueueNewChapters([news])
                }
                await NewChapterDownloads.shared.settle(book)
            } catch { AppLog.problem("\(book.identifier) couldn't be looked at: \(error)") }
        }
        await NotificationManager.shared.deliverPendingNotifications()
        if !Task.isCancelled { AppNotes.lastLookForChapters.value = .now }
    }

    private static func booksToLookAt() async -> [HonbakoKit.Manga]? {
        let left = Set(Choices.booksNotLookedAt.value)
        return await LibraryDatabase.shared.container.offMain { context in
            let shelf = context.shelf.compactMap(\.manga)
            if shelf.isEmpty { return nil }
            return shelf.compactMap { row in
                if row.neverUpdate || row.nextUpdateTime.map({ $0 > .now }) == true { return nil }
                let book = row.book(), stored = context.book(book.identifier), view = StoredBook.View(row)
                if left.contains("completed"), book.status == .completed { return nil }
                if left.contains("hasUnread"), stored.count(isRead: false, in: view) > 0 { return nil }
                if left.contains("notStarted"), stored.count(isRead: true, in: view) == 0 { return nil }
                return book
            }
        }
    }

    private static func keep(_ answer: HonbakoKit.Manga, of book: HonbakoKit.Manga, withDetails: Bool) async -> ChapterNotificationSummary? {
        guard let listed = answer.chapters, !listed.isEmpty else { return nil }
        return await LibraryDatabase.shared.seriesWrites.perform { context in
            let stored = context.book(book.identifier)
            stored.mergeCopies()
            guard let place = stored.place, let row = place.manga else { return nil }
            let view = StoredBook.View(row), hadChapters = !stored.chapters.isEmpty
            if withDetails { row.take(answer) }

            let new = stored.keepChapters(listed), now = Date()
            if !new.isEmpty { (place.lastChapter, place.lastUpdatedChapters) = (listed.compactMap(\.dateUploaded).max(), now) }
            if withDetails || !new.isEmpty { place.lastUpdated = now }
            let shown = new.filter { ChapterNotificationPolicy.matchesFilters($0.asGiven(), languageFilter: view.language, scanlatorFilter: view.groups) }
            shown.forEach(stored.announce)
            guard context.keep("keep new chapters") else { return nil }

            let keys = ChapterNotificationPolicy.eligibleChapterKeys(shown.map { $0.asGiven() }, hasExistingChapters: hadChapters,
                                                                     languageFilter: view.language, scanlatorFilter: view.groups)
            return keys.isEmpty ? nil : .init(mangaIdentifier: book.identifier, mangaTitle: row.title.isEmpty ? book.title : row.title, chapterKeys: keys)
        }
    }
}
