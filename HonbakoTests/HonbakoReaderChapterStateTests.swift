@testable import Honbako
import HonbakoKit
import Foundation
import Testing

@MainActor
struct HonbakoReaderChapterStateTests {
    @Test("Live queue events retain completed batch work and isolate other manga")
    func progressEvents() async {
        let manga = HonbakoKit.Manga(sourceKey: "reader-state-test", key: UUID().uuidString, title: "Test")
        let state = HonbakoReaderChapterState(mangaID: manga.identifier, chapterKeys: ["one", "two"])
        func hear(_ key: String, _ value: OfflineState, book: MangaIdentifier? = nil) async {
            await state.hear(.init(book: book ?? manga.identifier, states: [key: value]))
        }
        await hear("one", .saving(page: 5, of: 10))
        #expect(state.progress == 0.5)
        await hear("two", .waiting)
        #expect(state.progress == 0.25)
        await hear("one", .kept)
        #expect(state.progress == 0.5, "Completing one chapter does not reset the batch progress")
        #expect(state.underway == ["two"])
        #expect(state.reading["one"]?.total == 10)
        await hear("one", .saving(page: 9, of: 10))
        #expect(state.offline["one"] == .kept, "A late page callback cannot resurrect a completed download")
        await hear("one", .failed, book: .init(sourceKey: manga.sourceKey, mangaKey: "other"))
        #expect(state.failed.isEmpty)
        await hear("two", .failed)
        #expect(state.failed == ["two"])
        #expect(state.underway.isEmpty && state.progress == nil)
        #expect(state.hasCopies)
        await hear("two", .waiting)
        #expect(state.failed.isEmpty && state.progress == 0, "A retry is a batch of its own")
    }

    @Test("Canceling an item removes its live progress without reporting a transfer failure")
    func cancellation() async {
        let manga = HonbakoKit.Manga(sourceKey: "reader-state-test", key: UUID().uuidString, title: "Test")
        let state = HonbakoReaderChapterState(mangaID: manga.identifier, chapterKeys: ["one"])
        await state.hear(.init(book: manga.identifier, states: ["one": .waiting, "unknown": .waiting]))
        #expect(state.underway == ["one"])
        await state.hear(.init(book: manga.identifier, states: ["one": .away]))
        #expect(state.underway.isEmpty && state.failed.isEmpty)
        #expect(state.offline["one"] == .away)
    }

    @Test("Reading labels clamp bookmarks, display completed totals, and avoid invented page counts")
    func readingLabels() {
        #expect(HonbakoChapterReadingProgress(page: 0, total: 20).label == "Pg 1 of 20")
        #expect(HonbakoChapterReadingProgress(page: 99, total: 20).label == "Pg 20 of 20")
        #expect(HonbakoChapterReadingProgress(page: 2, total: 20, completed: true).label == "Pg 20 of 20")
        #expect(HonbakoChapterReadingProgress(page: 4).label == "Pg 4")
        #expect(HonbakoChapterReadingProgress().label == "Unread")
    }
}
