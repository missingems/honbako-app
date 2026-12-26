@testable import Honbako
import Foundation
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoInboxTests {
    private static let suite = "HonbakoInboxTests"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let book = MangaIdentifier(sourceKey: "java.1", mangaKey: "/series/1")

    private func makeInbox(now: Date? = nil) throws -> (HonbakoInbox, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: Self.suite))
        return (HonbakoInbox(defaults: defaults, now: now ?? start), defaults)
    }

    private func reset() { UserDefaults.standard.removePersistentDomain(forName: Self.suite) }

    private func chapters(_ keys: [String]) -> ChapterNotificationSummary {
        .init(mangaIdentifier: book, mangaTitle: "Example Series", chapterKeys: keys)
    }

    @Test("Nothing from before the first launch is new; later chapters are, once per chapter")
    func recordsChaptersOnce() throws {
        reset(); defer { reset() }
        let (inbox, _) = try makeInbox()
        #expect(inbox.entries.isEmpty && inbox.badgeCount == 0)

        inbox.recordChapters(chapters(["c1", "c2"]), at: start.addingTimeInterval(60))
        #expect(inbox.entries.count == 1 && inbox.unseenEntries == 1)
        inbox.recordChapters(chapters(["c2", "c3"]), at: start.addingTimeInterval(120))
        #expect(inbox.entries.count == 1)
        #expect(inbox.entries[0].chapterKeys == ["c1", "c2", "c3"])
        inbox.recordChapters(chapters(["c3"]), at: start.addingTimeInterval(180))
        #expect(inbox.entries[0].chapterKeys == ["c1", "c2", "c3"])

        inbox.markSeen(at: start.addingTimeInterval(200))
        #expect(inbox.badgeCount == 0)
        inbox.recordChapters(chapters(["c4"]), at: start.addingTimeInterval(300))
        #expect(inbox.entries.map(\.chapterKeys) == [["c4"], ["c1", "c2", "c3"]])
        #expect(inbox.unseenEntries == 1)
    }

    @Test("Books are listed once; ones approved here are history without a badge")
    func recordsBooks() throws {
        reset(); defer { reset() }
        let (inbox, _) = try makeInbox()
        inbox.recordBook(book, title: "Example Series", seen: true, at: start.addingTimeInterval(10))
        #expect(inbox.entries.count == 1 && inbox.badgeCount == 0)
        inbox.recordBook(book, title: "Example Series", at: start.addingTimeInterval(20))
        #expect(inbox.entries.count == 1)

        let other = MangaIdentifier(sourceKey: "java.1", mangaKey: "/series/2")
        inbox.recordBook(other, title: "Another Series", at: start.addingTimeInterval(30))
        #expect(inbox.badgeCount == 1)
        #expect(inbox.entries.first?.mangaIdentifier == other)

        inbox.recordSourceChange(action: "install", name: "Example Source", seen: true, at: start.addingTimeInterval(40))
        #expect(inbox.entries.count == 3 && inbox.badgeCount == 1)
    }

    @Test("Entries and the last look survive a relaunch; old entries are dropped")
    func persists() throws {
        reset(); defer { reset() }
        let (inbox, _) = try makeInbox()
        inbox.recordChapters(chapters(["c1"]), at: start.addingTimeInterval(60))
        inbox.recordBook(book, title: "Example Series", at: start.addingTimeInterval(61))

        let (relaunched, _) = try makeInbox(now: start.addingTimeInterval(3600))
        #expect(relaunched.entries == inbox.entries)
        #expect(relaunched.unseenEntries == 2)

        let (later, _) = try makeInbox(now: start.addingTimeInterval(HonbakoInbox.maximumAge + 120))
        #expect(later.entries.isEmpty)

        relaunched.clear()
        #expect(try makeInbox().0.entries.isEmpty)
    }

    @Test("The setup notice counts toward the badge until the notifications are opened")
    func setupNotice() throws {
        reset(); defer { reset() }
        let (inbox, _) = try makeInbox()
        inbox.setNeedsSourceSetup(true)
        #expect(inbox.badgeCount == 1)
        inbox.markSeen(at: start.addingTimeInterval(1))
        #expect(inbox.badgeCount == 0 && inbox.needsSourceSetup)
        #expect(try makeInbox().0.setupNoticeSeen)
    }
}
