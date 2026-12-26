import Foundation
import UserNotifications

actor NotificationManager {
    typealias NewChaptersSummary = ChapterNotificationSummary

    static let shared = NotificationManager()
    static let sourceIdInfoKey = "sourceId"
    static let mangaIdInfoKey = "mangaId"
    static let chapterIdInfoKey = "chapterId"
    static let category = "newChapters"
    static let notificationsURL = URL(string: "honbako://widget/notifications")!

    private static let queueKey = "Library.chapterNotificationQueue"

    struct Delivery: Sendable {
        let enabled: @Sendable () -> Bool
        let authorizationStatus: @Sendable () async -> UNAuthorizationStatus
        let isInLibrary: @Sendable (MangaIdentifier) async -> Bool
        let unreadChapterKeys: @Sendable (ChapterNotificationSummary) async -> [String]
        let send: @Sendable (UNNotificationRequest) async throws -> Void
        let removeDelivered: @Sendable ([String]) -> Void
        let persist: @Sendable (ChapterNotificationQueue) -> Void

        init(
            enabled: @escaping @Sendable () -> Bool,
            authorizationStatus: @escaping @Sendable () async -> UNAuthorizationStatus,
            isInLibrary: @escaping @Sendable (MangaIdentifier) async -> Bool,
            unreadChapterKeys: @escaping @Sendable (ChapterNotificationSummary) async -> [String] = { $0.chapterKeys },
            send: @escaping @Sendable (UNNotificationRequest) async throws -> Void,
            removeDelivered: @escaping @Sendable ([String]) -> Void = { _ in },
            persist: @escaping @Sendable (ChapterNotificationQueue) -> Void
        ) {
            self.enabled = enabled
            self.authorizationStatus = authorizationStatus
            self.isInLibrary = isInLibrary
            self.unreadChapterKeys = unreadChapterKeys
            self.send = send
            self.removeDelivered = removeDelivered
            self.persist = persist
        }

        static let live = Self(
            enabled: { Choices.tellsOfNewChapters.value },
            authorizationStatus: {
                await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            },
            isInLibrary: { id in
                guard HonbakoChapterAlerts.preferenceEnabled(for: id),
                      await HonbakoProStore.shared.hasPro else { return false }
                let store = LibraryDatabase.shared
                return await store.container.offMain { context in
                    context.book(id).isOnShelf
                }
            },
            unreadChapterKeys: { summary in
                let store = LibraryDatabase.shared
                let wanted = Set(summary.chapterKeys)
                return await store.container.offMain { context in
                    context.book(summary.mangaIdentifier).chapters.reversed()
                        .filter { wanted.contains($0.id) && $0.history?.completed != true }
                        .map(\.id)
                }
            },
            send: { try await UNUserNotificationCenter.current().add($0) },
            removeDelivered: { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: $0) },
            persist: { queue in
                if let data = try? JSONEncoder().encode(queue) {
                    UserDefaults.standard.set(data, forKey: NotificationManager.queueKey)
                }
            }
        )
    }

    private let delivery: Delivery
    private var queue: ChapterNotificationQueue
    private var delivering = false

    init(queue: ChapterNotificationQueue? = nil, delivery: Delivery = .live) {
        self.delivery = delivery
        self.queue = queue ?? UserDefaults.standard.data(forKey: Self.queueKey)
            .flatMap { try? JSONDecoder().decode(ChapterNotificationQueue.self, from: $0) } ?? .init()
    }

    nonisolated func isEnabled() -> Bool {
        delivery.enabled()
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await delivery.authorizationStatus()
    }

    func isAuthorized() async -> Bool { Self.canDeliver(await authorizationStatus()) }

    func requestAuthorization() async -> Bool {
        let status = await authorizationStatus()
        if Self.canDeliver(status) { return true }
        guard status == .notDetermined else { return false }
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            AppLog.problem("Requesting chapter alert authorization failed: \(error)")
            return false
        }
    }

    func enqueueNewChapters(_ summaries: [NewChaptersSummary], at date: Date = .now) {
        guard delivery.enabled(), !summaries.isEmpty else { return }
        queue.enqueue(summaries, at: date)
        delivery.persist(queue)
    }

    func removeDeliveredNotifications(for manga: MangaIdentifier) {
        delivery.removeDelivered([NewChaptersSummary.notificationIdentifier(for: manga)])
    }

    var pendingSummaries: [NewChaptersSummary] { queue.pending }

    func clearPendingNotifications() {
        queue.clearPending()
        delivery.persist(queue)
    }

    func deliverPendingNotifications(now: Date = .now) async {
        guard !delivering else { return }
        if queue.prune(now: now) { delivery.persist(queue) }
        guard delivery.enabled(), !queue.pending.isEmpty else { return }
        delivering = true
        defer { delivering = false }
        guard Self.canDeliver(await authorizationStatus()), delivery.enabled() else { return }

        var eligible: [NewChaptersSummary] = []
        for summary in queue.pending {
            let inLibrary = await delivery.isInLibrary(summary.mangaIdentifier)
            guard delivery.enabled() else { return }
            guard inLibrary else {
                queue.discard(mangaIdentifier: summary.mangaIdentifier)
                delivery.persist(queue)
                continue
            }
            let unread = await delivery.unreadChapterKeys(summary)
            guard delivery.enabled() else { return }
            if queue.keep(chapterKeys: unread, for: summary.mangaIdentifier) { delivery.persist(queue) }
            let wanted = Set(summary.chapterKeys)
            let keys = unread.filter(wanted.contains)
            if !keys.isEmpty { eligible.append(summary.with(chapterKeys: keys)) }
        }
        eligible = eligible.compactMap(currentPayload(for:))
        guard !eligible.isEmpty else { return }

        if eligible.count > 3 {
            await send(eligible)
        } else {
            for summary in eligible {
                guard let current = currentPayload(for: summary) else { continue }
                guard await send([current]) else { return }
            }
        }
    }

    private func currentPayload(for summary: NewChaptersSummary) -> NewChaptersSummary? {
        guard let pending = queue.pending.first(where: { $0.mangaIdentifier == summary.mangaIdentifier }) else { return nil }
        let keys = summary.chapterKeys.filter(Set(pending.chapterKeys).contains)
        guard !keys.isEmpty else { return nil }
        return summary.with(chapterKeys: keys)
    }

    @discardableResult
    private func send(_ summaries: [NewChaptersSummary]) async -> Bool {
        guard delivery.enabled() else { return false }
        let request = Self.request(for: summaries)
        do {
            try await delivery.send(request)
            queue.markDelivered(summaries)
            delivery.persist(queue)
            return true
        } catch {
            AppLog.problem("Sending chapter alert failed: \(error)")
            return false
        }
    }

    static func request(for summaries: [NewChaptersSummary]) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        let identifier: String
        if summaries.count == 1, let summary = summaries.first {
            content.title = summary.mangaTitle
            content.body = summary.chapterCount == 1
                ? NSLocalizedString("alerts.oneChapter")
                : String(format: NSLocalizedString("alerts.manyChapters"), summary.chapterCount)
            var info = [
                sourceIdInfoKey: summary.mangaIdentifier.sourceKey,
                mangaIdInfoKey: summary.mangaIdentifier.mangaKey
            ]
            if let first = summary.chapterKeys.first { info[chapterIdInfoKey] = first }
            content.userInfo = info
            identifier = NewChaptersSummary.notificationIdentifier(for: summary.mangaIdentifier)
            content.threadIdentifier = identifier
        } else {
            content.title = NSLocalizedString("alerts.severalBooks.title")
            content.body = String(format: NSLocalizedString("alerts.severalBooks.message"), summaries.count)
            identifier = NewChaptersSummary.combinedNotificationIdentifier
            content.threadIdentifier = category
        }
        content.sound = .default
        content.categoryIdentifier = category
        return UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
    }

    nonisolated static func destination(category: String, userInfo: [AnyHashable: Any]) -> URL? {
        if let source = userInfo[sourceIdInfoKey] as? String, let manga = userInfo[mangaIdInfoKey] as? String {
            return mangaURL(sourceKey: source, mangaKey: manga, chapterKey: userInfo[chapterIdInfoKey] as? String)
        }
        return [Self.category, "extensionUpdates"].contains(category) ? notificationsURL : nil
    }

    nonisolated static func mangaURL(sourceKey: String, mangaKey: String, chapterKey: String? = nil) -> URL? {
        HonbakoWidgetSnapshot.resumeURL(source: sourceKey, manga: mangaKey, chapter: chapterKey)
    }

    private static func canDeliver(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }
}
