@testable import Honbako
import HonbakoKit
import Testing

@Suite struct HonbakoBookmarkSnapshotTests {
    @Test("Completed or empty history cannot become an unfinished bookmark")
    func unavailableBookmark() {
        #expect(HonbakoBookmarkSnapshot(chapterKey: "saved", page: 18, completed: true) == nil)
        #expect(HonbakoBookmarkSnapshot(chapterKey: "saved", page: 0, completed: false) == nil)
        #expect(HonbakoBookmarkSnapshot(chapterKey: "saved", page: -1, completed: false) == nil)
        #expect(HonbakoBookmarkSnapshot(chapterKey: "", page: 7, completed: false) == nil)
    }

    @Test("An exact saved chapter and page does not require an invented total")
    func exactBookmark() throws {
        let bookmark = try #require(HonbakoBookmarkSnapshot(chapterKey: "chapter-238", page: 9, completed: false))
        #expect(bookmark.chapterKey == "chapter-238")
        #expect(bookmark.page == 9)
        let manga = HonbakoKit.Manga(sourceKey: "fixture", key: "book", title: "Book")
        let book = HonbakoBook(manga: manga, bookmark: bookmark)
        #expect(book.hasUnfinishedBookmark)
        #expect(!HonbakoBook(manga: manga, progress: 1).hasUnfinishedBookmark)
        #expect(!HonbakoBook(manga: manga, pageLabel: "Completed").hasUnfinishedBookmark)
    }
}
