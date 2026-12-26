@testable import Honbako
import HonbakoKit
import Testing

@MainActor
struct HonbakoReaderChapterLoadTests {
    @Test("A late older chapter response cannot replace the chapter selected more recently")
    func newerSelectionWins() async {
        let manga = HonbakoKit.Manga(sourceKey: "sumi-race-test", key: "book", title: "Race")
        let model = ChapterPages(source: nil, manga: manga)
        let requests = DeferredPages()
        model.givesPages = { await requests.pages(for: $0.key) }
        let older = HonbakoKit.Chapter(key: "older")
        let newer = HonbakoKit.Chapter(key: "newer")
        let first = Task { await model.open(older) }
        while !requests.hasRequest("older") { await Task.yield() }
        let second = Task { await model.open(newer) }
        while !requests.hasRequest("newer") { await Task.yield() }
        requests.resolve("newer", pages: [ChapterPage(sourceId: manga.sourceKey, chapterId: "newer", index: 0)])
        let secondCommitted = await second.value
        #expect(secondCommitted)
        #expect(model.chapter?.key == "newer")
        #expect(model.pages.first?.chapterKey == "newer")
        requests.resolve("older", pages: [ChapterPage(sourceId: manga.sourceKey, chapterId: "older", index: 0)])
        let firstCommitted = await first.value
        #expect(!firstCommitted)
        #expect(model.chapter?.key == "newer")
        #expect(model.pages.first?.chapterKey == "newer")
    }

    @MainActor private final class DeferredPages {
        private var requests: [String: CheckedContinuation<[ChapterPage], Never>] = [:]
        func pages(for key: String) async -> [ChapterPage] {
            await withCheckedContinuation { requests[key] = $0 }
        }
        func hasRequest(_ key: String) -> Bool { requests[key] != nil }
        func resolve(_ key: String, pages: [ChapterPage]) { requests.removeValue(forKey: key)?.resume(returning: pages) }
    }
}
