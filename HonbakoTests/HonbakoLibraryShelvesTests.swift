@testable import Honbako
import HonbakoKit
import Foundation
import Testing

struct HonbakoLibraryShelvesTests {
    @Test("A shelf snapshot keeps finished books visible and separates them from Reading")
    func finishedBooksRemainAvailable() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let reading = book("reading")
        let older = book("older", finished: date)
        let newer = book("newer", finished: date.addingTimeInterval(60))
        let shelves = HonbakoLibraryShelves(books: [older, reading, newer])
        #expect(shelves.reading.map(\.id) == [reading.id])
        #expect(shelves.finished.map(\.id) == [newer.id, older.id])
        #expect(shelves.visibleCount(hideFinished: false) == 3)
        #expect(shelves.visibleCount(hideFinished: true) == 1)
        #expect(shelves.finished.map(\.finishedReadingAt) == [date.addingTimeInterval(60), date])
    }

    @Test("A completely finished collection is still a nonempty library by default")
    func allFinishedStillVisible() {
        let shelves = HonbakoLibraryShelves(books: [book("finished", finished: .now)])
        #expect(shelves.reading.isEmpty)
        #expect(shelves.visibleCount(hideFinished: false) == 1)
        #expect(shelves.visibleCount(hideFinished: true) == 0)
        #expect(shelves.finished.count == 1)
    }

    @Test("Cached shelves preserve unread order and stable collection positions")
    func readingSnapshotPreservesOrdering() {
        let quiet = book("quiet")
        let urgent = book("urgent", unread: 3)
        let shelves = HonbakoLibraryShelves(books: [quiet, urgent],
            stableIDs: ["shelf:quiet", "shelf:urgent"])
        #expect(shelves.reading.map(\.id) == [urgent.id, quiet.id])
    }

    @Test("Every kind of book shares one run in the chosen order, with no headings by file type")
    func oneRunWhateverTheFormat() {
        let novel = book("novel", unread: 2, formats: [.epub])
        let finishedNovel = book("finished-novel", finished: .now, formats: [.epub])
        let manga = book("manga", unread: 5, formats: [.cbz])
        let mixed = book("mixed", formats: [.cbz, .epub])
        let online = book("online", unread: 1, formats: [.online])
        let shelves = HonbakoLibraryShelves(books: [online, finishedNovel, manga, mixed, novel])
        #expect(shelves.reading.map(\.id) == [manga.id, novel.id, online.id, mixed.id])
        #expect(shelves.finished.map(\.id) == [finishedNovel.id])
    }

    @Test("Recently Read puts the book read last first across the whole shelf, unopened books after")
    func recentlyReadOrder() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let older = book("older", lastRead: date, formats: [.cbz])
        let newer = book("newer", lastRead: date.addingTimeInterval(60), formats: [.cbz])
        let unopened = book("unopened", unread: 5, formats: [.cbz])
        let novel = book("novel", lastRead: date.addingTimeInterval(30), formats: [.epub])
        let finished = book("finished", finished: date, lastRead: date.addingTimeInterval(120), formats: [.cbz])
        let books = [older, unopened, finished, novel, newer]

        let recent = HonbakoLibraryShelves(books: books, sort: .recentlyRead)
        #expect(recent.reading.map(\.id) == [newer.id, novel.id, older.id, unopened.id])
        #expect(recent.finished.map(\.id) == [finished.id])

        let usual = HonbakoLibraryShelves(books: books)
        #expect(usual.reading.first?.id == unopened.id, "The usual order still leads with new chapters")
    }

    private func book(_ key: String, finished: Date? = nil, lastRead: Date? = nil, unread: Int = 0,
                      formats: Set<HonbakoBookFormat> = []) -> HonbakoBook {
        HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "shelf", key: key, title: key), lastRead: lastRead,
            unreadChapterCount: unread, finishedReadingAt: finished, formats: formats)
    }
}
