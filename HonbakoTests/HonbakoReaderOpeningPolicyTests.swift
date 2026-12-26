@testable import Honbako
import HonbakoKit
import Testing

@Suite struct HonbakoReaderOpeningPolicyTests {
    private let chapters = ["chapter-3", "chapter-2", "chapter-1"].map { HonbakoKit.Chapter(key: $0) }

    @Test("A completed latest chapter reopens that chapter at its last read page, never the next chapter")
    func completedHistory() {
        let history = HonbakoReaderHistorySnapshot(chapterKey: "chapter-2", page: 24, completed: true)
        let choice = HonbakoReaderOpeningPolicy.choose(history: history, chaptersNewestFirst: chapters, canRead: { _ in true })
        #expect(choice == .init(chapterKey: "chapter-2", startPage: 24, isFirstRead: false))
        let reread = HonbakoReaderHistorySnapshot(chapterKey: "chapter-2", page: 9, completed: true)
        #expect(HonbakoReaderOpeningPolicy.choose(history: reread, chaptersNewestFirst: chapters, canRead: { _ in true })
            == .init(chapterKey: "chapter-2", startPage: 9, isFirstRead: false),
            "Reading a finished chapter again keeps its page; it is never sent back to the chapter start")
        let marked = HonbakoReaderHistorySnapshot(chapterKey: "chapter-2", page: 0, completed: true)
        #expect(HonbakoReaderOpeningPolicy.choose(history: marked, chaptersNewestFirst: chapters, canRead: { _ in true })
            == .init(chapterKey: "chapter-2", startPage: 1, isFirstRead: false),
            "A chapter only marked as read has no page and opens at its start")
    }

    @Test("Positive saved progress resumes its exact chapter without a guessed total")
    func unfinishedHistory() {
        let history = HonbakoReaderHistorySnapshot(chapterKey: "chapter-1", page: 7, completed: false)
        let choice = HonbakoReaderOpeningPolicy.choose(history: history, chaptersNewestFirst: chapters, canRead: { _ in true })
        #expect(choice == .init(chapterKey: "chapter-1", startPage: 7, isFirstRead: false))
    }

    @Test("Missing and unavailable bookmarks fall back in reading order at page one")
    func unavailableHistory() {
        let missing = HonbakoReaderHistorySnapshot(chapterKey: "removed", page: 7, completed: false)
        #expect(HonbakoReaderOpeningPolicy.choose(history: missing, chaptersNewestFirst: chapters, canRead: { _ in true })
            == .init(chapterKey: "chapter-1", startPage: 1, isFirstRead: false))
        let locked = HonbakoReaderHistorySnapshot(chapterKey: "chapter-2", page: 7, completed: false)
        #expect(HonbakoReaderOpeningPolicy.choose(history: locked, chaptersNewestFirst: chapters,
                                               canRead: { $0.key != "chapter-2" })
            == .init(chapterKey: "chapter-3", startPage: 1, isFirstRead: false))
    }

    @Test("Opening preserves explicit editions and personal servers with unlabelled chapters")
    func languageRoutes() {
        let mixed = [HonbakoKit.Chapter(key: "en-2", language: "en"), HonbakoKit.Chapter(key: "ja-2", language: "ja"),
                     HonbakoKit.Chapter(key: "en-1", language: "en"), HonbakoKit.Chapter(key: "unknown")]
        let english = HonbakoReaderOpeningPolicy.eligibleChapters(history: .init(chapterKey: "en-1", page: 4, completed: false),
            chapters: mixed, preferredLanguage: "ja")
        #expect(english.map(\.key) == ["en-2", "en-1"])
        let unspecified = HonbakoReaderOpeningPolicy.eligibleChapters(history: .init(chapterKey: "unknown", page: 4, completed: false),
            chapters: mixed, preferredLanguage: "en")
        #expect(unspecified.map(\.key) == ["unknown"])
        #expect(HonbakoReaderOpeningPolicy.eligibleChapters(history: nil, chapters: chapters, preferredLanguage: "en") == chapters,
                "An unlabelled personal collection must remain readable")
    }

    @Test("Only absent history creates first-read front matter at the oldest readable chapter")
    func firstRead() {
        let choice = HonbakoReaderOpeningPolicy.choose(history: nil, chaptersNewestFirst: chapters,
                                                    canRead: { $0.key != "chapter-1" })
        #expect(choice == .init(chapterKey: "chapter-2", startPage: 1, isFirstRead: true))
        let zero = HonbakoReaderHistorySnapshot(chapterKey: "chapter-1", page: 0, completed: false)
        #expect(HonbakoReaderOpeningPolicy.choose(history: zero, chaptersNewestFirst: chapters, canRead: { _ in true })
            == .init(chapterKey: "chapter-1", startPage: 1, isFirstRead: false))
    }
}
