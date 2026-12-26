@testable import Honbako
import HonbakoKit
import Foundation
import Testing

struct HonbakoLibraryShelfTests {
    private func chapter(_ key: String, number: Double?, language: String = "en", locked: Bool = false,
                         uploaded: Date? = nil, completed: Date? = nil) -> HonbakoLibraryShelfSummary.Chapter {
        .init(key: key, number: number, volume: nil, language: language, scanlator: nil,
              locked: locked, uploaded: uploaded, completedAt: completed)
    }

    @Test("Only a book of several items shows a red unread count; a single book never shows 1")
    func unreadBadgeNeedsSeveralItems() {
        func book(unread: Int, items: Int) -> HonbakoBook {
            HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "local", key: "badge", title: "Badge"),
                        unreadChapterCount: unread, volumeCount: items)
        }
        #expect(book(unread: 1, items: 1).unreadBadgeCount == nil)
        #expect(book(unread: 0, items: 5).unreadBadgeCount == nil)
        #expect(book(unread: 1, items: 5).unreadBadgeCount == 1)
        #expect(book(unread: 3, items: 5).unreadBadgeCount == 3)
    }

    @Test("A series counts each item once, in one language, so translations aren't extra volumes")
    func itemCountUsesOneLanguage() {
        let items = (1...3).flatMap { number in
            ["en", "fr"].map { chapter("\($0)-\(number)", number: Double(number), language: $0) }
        }
        #expect(HonbakoLibraryShelfSummary(status: .ongoing, chapters: items, language: nil).itemCount == 3)
        #expect(HonbakoLibraryShelfSummary(status: .ongoing, chapters: items, language: "fr").itemCount == 3)
        let unnumbered = ["a.cbz", "b.cbz"].map { chapter($0, number: nil) }
        #expect(HonbakoLibraryShelfSummary(status: .ongoing, chapters: unnumbered, language: nil).itemCount == 2)
    }

    @Test("Finished requires reading every applicable chapter of a completed publication")
    func completionRequiresActualHistory() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let read = [chapter("one", number: 1, completed: date), chapter("two", number: 2, completed: date.addingTimeInterval(5))]
        #expect(HonbakoLibraryShelfSummary(status: .completed, chapters: read, language: "en").finishedAt == date.addingTimeInterval(5))
        #expect(HonbakoLibraryShelfSummary(status: .ongoing, chapters: read, language: "en").finishedAt == nil)
        #expect(HonbakoLibraryShelfSummary(status: .completed, chapters: [], language: "en").finishedAt == nil)
        let unfinished = read + [chapter("three", number: 3)]
        let summary = HonbakoLibraryShelfSummary(status: .completed, chapters: unfinished, language: "en")
        #expect(summary.finishedAt == nil && summary.unreadCount == 1)
    }

    @Test("Locked unread chapters prevent Finished without inflating available unread badges")
    func lockedChaptersRemainPartOfCompletion() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let read = chapter("one", number: 1, completed: date)
        let locked = chapter("two", number: 2, locked: true, uploaded: date.addingTimeInterval(5))
        let unfinished = HonbakoLibraryShelfSummary(status: .completed, chapters: [read, locked], language: "en")
        #expect(unfinished.finishedAt == nil)
        #expect(unfinished.unreadCount == 0)
        #expect(unfinished.latestUnreadDate == nil)

        let finishedDate = date.addingTimeInterval(10)
        let readLocked = chapter("two", number: 2, locked: true, completed: finishedDate)
        let finished = HonbakoLibraryShelfSummary(status: .completed, chapters: [read, readLocked], language: "en")
        #expect(finished.finishedAt == finishedDate)

        let duplicate = chapter("one-locked", number: 1, locked: true)
        let duplicates = HonbakoLibraryShelfSummary(status: .completed, chapters: [read, duplicate], language: "en")
        #expect(duplicates.finishedAt == date)
        #expect(duplicates.unreadCount == 0)
    }

    @Test("Unread badges respect translations, duplicate chapter editions, and locked chapters")
    func unreadCountsReadableEdition() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let chapters = [chapter("one-a", number: 1, completed: date), chapter("one-b", number: 1),
                        chapter("two-en", number: 2, uploaded: date), chapter("two-es", number: 2, language: "es"),
                        chapter("three", number: 3, locked: true)]
        let summary = HonbakoLibraryShelfSummary(status: .ongoing, chapters: chapters, language: "en")
        #expect(summary.unreadCount == 1)
        #expect(summary.latestUnreadDate == date)
        #expect(summary.finishedAt == nil)
    }

    @Test("Unread counts normalize saved script and region codes without combining distinct translations")
    func savedLanguageMatchesCanonicalSourceCodes() {
        for (stored, source, other) in [("zh-hans", "zh-Hans", "zh-Hant"),
                                        ("zh-hant", "zh_Hant", "zh-Hans"),
                                        ("pt-br", "pt-BR", "pt-PT")] {
            let readDate = Date(timeIntervalSince1970: 1_700_000_000)
            let chapters = [chapter("selected-read", number: 1, language: source, completed: readDate),
                            chapter("selected-unread", number: 2, language: source),
                            chapter("other-read", number: 2, language: other, completed: readDate)]
            let summary = HonbakoLibraryShelfSummary(status: .completed, chapters: chapters, language: stored)
            #expect(summary.unreadCount == 1)
            #expect(summary.finishedAt == nil, "Reading a different translation must not finish the selected edition")
        }
    }

    @Test("Reading puts unread updates first and preserves collection order for equal urgency")
    func stableUnreadOrdering() {
        func book(_ key: String, unread: Int, uploaded: Date? = nil, finished: Date? = nil) -> HonbakoBook {
            HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "test", key: key, title: key),
                     unreadChapterCount: unread, latestUnreadChapterDate: uploaded, finishedReadingAt: finished)
        }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let books = [book("a", unread: 0), book("b", unread: 2), book("c", unread: 2, uploaded: date),
                     book("d", unread: 0), book("finished", unread: 0, finished: date)]
        let sorted = HonbakoLibraryShelfSummary.readingOrder(books, stableIDs: ["test:d", "test:a", "test:b", "test:c", "test:finished"])
        #expect(sorted.map(\.manga.key) == ["c", "b", "d", "a"])
    }

    @Test("Hiding Finished changes visibility without removing the saved books or their finished dates")
    func finishedShelfVisibility() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let reading = HonbakoBook(manga: .init(sourceKey: "test", key: "reading", title: "Reading"))
        let older = HonbakoBook(manga: .init(sourceKey: "test", key: "older", title: "Older"),
            finishedReadingAt: date)
        let newer = HonbakoBook(manga: .init(sourceKey: "test", key: "newer", title: "Newer"),
            finishedReadingAt: date.addingTimeInterval(60))
        let books = [older, reading, newer]
        #expect(HonbakoLibraryShelfSummary.finishedOrder(books, hidden: true).isEmpty)
        let restored = HonbakoLibraryShelfSummary.finishedOrder(books, hidden: false)
        #expect(restored.map(\.id) == [newer.id, older.id])
        #expect(restored.map(\.finishedReadingAt) == [date.addingTimeInterval(60), date])
        #expect(HonbakoLibraryShelfSummary.readingOrder(books, stableIDs: []).map(\.id) == [reading.id])
        #expect(books.count == 3)
    }
}
