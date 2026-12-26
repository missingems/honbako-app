@testable import Honbako
import Testing
import os
import UserNotifications

struct HonbakoChapterNotificationDeliveryTests {
    @Test("A failed single chapter alert retries the same request without resending the prior success")
    func retriesOnlyPendingAlerts() async {
        let probe = DeliveryProbe()
        let manager = NotificationManager(queue: .init(), delivery: .init(
            enabled: { true },
            authorizationStatus: { .authorized },
            isInLibrary: { _ in true },
            send: { request in
                let attempt = Attempt(
                    requestID: request.identifier,
                    sourceKey: request.content.userInfo["sourceId"] as? String,
                    mangaKey: request.content.userInfo["mangaId"] as? String,
                    category: request.content.categoryIdentifier
                )
                try await probe.record(attempt)
            },
            persist: { _ in }
        ))
        let first = ChapterNotificationSummary(
            mangaIdentifier: .init(sourceKey: "source", mangaKey: "first"),
            mangaTitle: "First",
            chapterKeys: ["one"]
        )
        let second = ChapterNotificationSummary(
            mangaIdentifier: .init(sourceKey: "source", mangaKey: "second"),
            mangaTitle: "Second",
            chapterKeys: ["two"]
        )

        await manager.enqueueNewChapters([first, second])
        await manager.deliverPendingNotifications()
        await manager.deliverPendingNotifications()
        await manager.enqueueNewChapters([first, second])
        await manager.deliverPendingNotifications()

        let attempts = await probe.attempts
        #expect(attempts.map(\.mangaKey) == ["first", "second", "second"])
        #expect(attempts.allSatisfy { $0.sourceKey == "source" && $0.category == "newChapters" })
        let firstID = ChapterNotificationSummary.notificationIdentifier(for: first.mangaIdentifier)
        let secondID = ChapterNotificationSummary.notificationIdentifier(for: second.mangaIdentifier)
        #expect(attempts.map(\.requestID) == [firstID, secondID, secondID])
    }

    @Test("Each series keeps one identifier and thread, whatever chapters the alert carries")
    func perSeriesIdentifiers() {
        let id = MangaIdentifier(sourceKey: "source", mangaKey: "first")
        let other = MangaIdentifier(sourceKey: "source", mangaKey: "second")
        let early = NotificationManager.request(for: [.init(mangaIdentifier: id, mangaTitle: "First", chapterKeys: ["9"])])
        let later = NotificationManager.request(for: [.init(mangaIdentifier: id, mangaTitle: "First", chapterKeys: ["10", "11"])])
        let elsewhere = NotificationManager.request(for: [.init(mangaIdentifier: other, mangaTitle: "Second", chapterKeys: ["9"])])
        #expect(early.identifier == later.identifier)
        #expect(early.identifier == ChapterNotificationSummary.notificationIdentifier(for: id))
        #expect(early.identifier != elsewhere.identifier)
        #expect(early.content.threadIdentifier == early.identifier)
        #expect(elsewhere.content.threadIdentifier == elsewhere.identifier)
        #expect(later.content.categoryIdentifier == NotificationManager.category)
        #expect(later.content.userInfo[NotificationManager.chapterIdInfoKey] as? String == "10")

        let combined = NotificationManager.request(for: (0..<4).map {
            .init(mangaIdentifier: .init(sourceKey: "source", mangaKey: "\($0)"), mangaTitle: "\($0)", chapterKeys: ["1"])
        })
        #expect(combined.identifier == ChapterNotificationSummary.combinedNotificationIdentifier)
        #expect(combined.content.userInfo.isEmpty)
        #expect(combined.content.categoryIdentifier == NotificationManager.category)
    }

    @Test("An alert opens its first new chapter, and the alert for several series opens the notifications")
    func destinations() throws {
        let single = NotificationManager.request(for: [.init(
            mangaIdentifier: .init(sourceKey: "server.local", mangaKey: "日本語/a?b"), mangaTitle: "T", chapterKeys: ["c/3?x", "c/4"])])
        let url = try #require(NotificationManager.destination(category: single.content.categoryIdentifier,
                                                               userInfo: single.content.userInfo))
        let target = try #require(HonbakoWidgetSnapshot.resumeTarget(from: url))
        #expect(target.source == "server.local")
        #expect(target.manga == "日本語/a?b")
        #expect(target.chapter == "c/3?x")
        let legacy = try #require(NotificationManager.destination(category: NotificationManager.category,
            userInfo: [NotificationManager.sourceIdInfoKey: "s", NotificationManager.mangaIdInfoKey: "m"]))
        #expect(HonbakoWidgetSnapshot.resumeTarget(from: legacy)?.chapter == nil)
        #expect(NotificationManager.destination(category: NotificationManager.category, userInfo: [:])
            == NotificationManager.notificationsURL)
        #expect(NotificationManager.destination(category: "other", userInfo: [:]) == nil)
    }

    @Test("Pending alerts older than 48 hours are dropped, and undated ones start their clock")
    func pruning() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let old = ChapterNotificationSummary(mangaIdentifier: .init(sourceKey: "s", mangaKey: "old"), mangaTitle: "Old", chapterKeys: ["1"])
        let fresh = ChapterNotificationSummary(mangaIdentifier: .init(sourceKey: "s", mangaKey: "fresh"), mangaTitle: "Fresh", chapterKeys: ["1"])
        var queue = ChapterNotificationQueue()
        queue.enqueue([old], at: start)
        queue.enqueue([fresh], at: start.addingTimeInterval(47 * 3600))
        let changed1 = queue.prune(now: start.addingTimeInterval(48 * 3600))
        #expect(!changed1)
        #expect(queue.pending.count == 2)
        let changed2 = queue.prune(now: start.addingTimeInterval(48 * 3600 + 1))
        #expect(changed2)
        #expect(queue.pending.map(\.mangaIdentifier.mangaKey) == ["fresh"])
        queue.enqueue([fresh.with(chapterKeys: ["2"])], at: start.addingTimeInterval(90 * 3600))
        let changed3 = queue.prune(now: start.addingTimeInterval(100 * 3600))
        #expect(!changed3)
        #expect(queue.pending.first?.chapterKeys == ["1", "2"])

        let legacy = Data(#"{"pending":[{"mangaIdentifier":{"sourceKey":"s","mangaKey":"m"},"mangaTitle":"M","chapterKeys":["1"]}],"delivered":[]}"#.utf8)
        var decoded = try JSONDecoder().decode(ChapterNotificationQueue.self, from: legacy)
        #expect(decoded.pending.first?.queuedAt == nil)
        let changed4 = decoded.prune(now: start)
        #expect(changed4)
        #expect(decoded.pending.first?.queuedAt == start)
        let changed5 = decoded.prune(now: start.addingTimeInterval(49 * 3600))
        #expect(changed5)
        #expect(decoded.pending.isEmpty)
    }

    @Test("Stale alerts are dropped while notifications are not allowed")
    func prunesWhileUnauthorised() async {
        let manager = NotificationManager(queue: .init(), delivery: .init(
            enabled: { true }, authorizationStatus: { .denied }, isInLibrary: { _ in true },
            send: { _ in Issue.record("Nothing may be sent without permission") }, persist: { _ in }))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        await manager.enqueueNewChapters([.init(mangaIdentifier: .init(sourceKey: "s", mangaKey: "m"),
                                                mangaTitle: "M", chapterKeys: ["1"])], at: start)
        await manager.deliverPendingNotifications(now: start.addingTimeInterval(3600))
        #expect(await manager.pendingSummaries.count == 1)
        await manager.deliverPendingNotifications(now: start.addingTimeInterval(49 * 3600))
        #expect(await manager.pendingSummaries.isEmpty)
    }

    @Test("Chapters read before delivery are left out, and the alert points at the first unread one")
    func skipsReadChapters() async {
        let sent = SentRequests()
        let removed = OSAllocatedUnfairLock(initialState: [String]())
        let manager = NotificationManager(queue: .init(), delivery: .init(
            enabled: { true }, authorizationStatus: { .authorized }, isInLibrary: { _ in true },
            unreadChapterKeys: { summary in summary.mangaIdentifier.mangaKey == "read" ? [] : ["8", "10", "11"].filter(summary.chapterKeys.contains) },
            send: { await sent.add($0.identifier, $0.content.userInfo[NotificationManager.chapterIdInfoKey] as? String, $0.content.body) },
            removeDelivered: { ids in removed.withLock { $0 += ids } },
            persist: { _ in }))
        let partly = MangaIdentifier(sourceKey: "s", mangaKey: "partly")
        await manager.enqueueNewChapters([
            .init(mangaIdentifier: partly, mangaTitle: "Partly", chapterKeys: ["9", "10", "11", "8"]),
            .init(mangaIdentifier: .init(sourceKey: "s", mangaKey: "read"), mangaTitle: "Read", chapterKeys: ["1"])
        ])
        await manager.deliverPendingNotifications()
        let requests = await sent.items
        #expect(requests.count == 1)
        #expect(requests.first?.id == ChapterNotificationSummary.notificationIdentifier(for: partly))
        #expect(requests.first?.chapter == "8")
        #expect(await manager.pendingSummaries.isEmpty)

        await manager.removeDeliveredNotifications(for: partly)
        #expect(removed.withLock { $0 } == [ChapterNotificationSummary.notificationIdentifier(for: partly)])
    }

    private actor SentRequests {
        private(set) var items: [(id: String, chapter: String?, body: String)] = []
        func add(_ id: String, _ chapter: String?, _ body: String) { items.append((id, chapter, body)) }
    }

    private struct Attempt: Sendable {
        let requestID: String
        let sourceKey: String?
        let mangaKey: String?
        let category: String
    }

    private actor DeliveryProbe {
        enum Failure: Error { case rejected }

        private(set) var attempts: [Attempt] = []

        func record(_ attempt: Attempt) throws {
            attempts.append(attempt)
            if attempts.count == 2 { throw Failure.rejected }
        }
    }
}
