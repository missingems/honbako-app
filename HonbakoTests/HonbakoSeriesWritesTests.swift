@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoSeriesWritesTests {
    private let source = "series-writes"
    private var id: MangaIdentifier { StoreContract.series(source, "s") }
    private func chapterId(_ key: String) -> ChapterIdentifier { StoreContract.chapter(source, "s", key) }

    private func chapters(_ count: Int) -> [HonbakoKit.Chapter] {
        (1...count).reversed().map { .init(key: "\($0)", chapterNumber: Float($0), language: "en") }
    }

    @Test("Writes run one after the other in the order they were asked for, and each finds what the last one stored")
    func takesTurns() async throws {
        let store = try ContractStore()
        defer { store.close() }
        let id = id, list = chapters(40)
        let manga = HonbakoKit.Manga(sourceKey: source, key: "s", title: "New")
        let writes = SeriesWriteQueue(container: store.container)
        let gate = DispatchSemaphore(value: 0)
        writes.enqueue { _ in gate.wait() }
        writes.enqueue { context in
            HonbakoOpeningRecord.keep(manga, chapters: list, context: context)
            context.keep("test")
        }
        async let added: Void = writes.perform { context in
            context.book(manga.identifier).shelve(manga, with: list)
            context.keep("test")
        }
        async let chosen: Void = writes.perform { context in
            (context.book(id).row ?? context.book(id).store(manga)).langFilter = "en"
            try context.save()
        }
        async let read: Void = writes.perform { context in
            context.openBookmark(StoreContract.chapter(id.sourceKey, id.mangaKey, "7")).move(to: 3)
            context.keep("test")
        }
        #expect(await !writes.catchUp(within: .milliseconds(50)), "The first one is still at it")
        gate.signal()
        _ = try await (added, chosen, read)
        #expect(await writes.catchUp(within: .seconds(5)))
        #expect(store.storedCount("Manga") == 1)
        #expect(store.storedCount("LibraryManga") == 1)
        #expect(store.storedCount("Chapter") == 40)
        let context = store.freshContext()
        #expect(context.book(id).row?.langFilter == "en")
        #expect(context.bookmark(of: chapterId("7"))?.chapter?.id == "7")
        let count = writes.performAndWait { $0.book(id).chapters.count }
        #expect(count == 40)
    }

    @Test("A refused write says so and doesn't hold up the next one")
    func passesErrorsOn() async throws {
        let store = try ContractStore()
        defer { store.close() }
        let writes = SeriesWriteQueue(container: store.container)
        await #expect(throws: URLError.self) { try await writes.perform { _ in throw URLError(.cannotOpenFile) } }
        #expect(await writes.perform { _ in 1 } == 1)
    }

    @Test("A new book opened, added, given a language and read at the same moment is stored once, its first bookmark with its chapter",
          .sharedStore)
    func opensAddsAndReads() async throws {
        let scope = try SharedStoreScope()
        let id = scope.series("s"), manager = LibraryDatabase.shared
        let folder = OfflineShelf.device.root.child(named: id.sourceKey)
        defer { scope.cleanUp(); folder.erase() }
        folder.child(named: id.mangaKey).child(named: "2").makeFolder()
        try await WebtoonFixture.withOverrides(["General.incognitoMode": false]) {
            var manga = HonbakoKit.Manga(sourceKey: id.sourceKey, key: id.mangaKey, title: "New")
            manga.chapters = chapters(30)
            let gate = DispatchSemaphore(value: 0)
            manager.seriesWrites.enqueue { _ in gate.wait() }
            let store = HonbakoLibraryStore(coverPreparer: { _ in }, followsChanges: false)
            let opening = await store.prepareReader(book: HonbakoBook(manga: manga))
            guard let selection = opening?.selection else { gate.signal(); Issue.record("It is on this device and opens"); return }
            #expect(selection.chapter.key == "2")
            let listed = selection.manga.chapters ?? []
            async let read: Void = ReadingRecord.note(.init(page: 5, pages: 20), in: scope.chapter("s", "2"))
            async let added: Void = Shelf.add(selection.manga, chapters: listed)
            async let chosen: Void = HonbakoChapterLanguage.persist(language: "en", chapters: listed, manga: selection.manga)
            try await Task.sleep(for: .milliseconds(100))
            gate.signal()
            _ = try await (read, added, chosen)
        }
        let stored = scope.read { context in
            let series = context.all(SeriesRow.self, .book(id))
            return (series: series.count, saved: series.filter { $0.libraryObject != nil }.count, language: series.first?.langFilter,
                    chapters: context.book(id).chapters.map(\.id).sorted(),
                    linked: context.bookmark(of: scope.chapter("s", "2"))?.chapter?.id)
        }
        #expect(stored.series == 1)
        #expect(stored.saved == 1)
        #expect(stored.language == "en")
        #expect(stored.chapters == chapters(30).map(\.key).sorted())
        #expect(stored.linked == "2", "The shelf counts by this")
    }

    @Test("Adding a book gives the bookmarks it had left without a chapter theirs")
    func addingLinksBookmarks() throws {
        try withContractStore { store in
            let series = store.series(id)
            let chapter = store.chapter(chapterId("1"), number: 1, series: series)
            let bookmark = store.history(chapterId("1"), completed: true)
            try store.save()
            store.context.book(id).shelve(.init(sourceKey: source, key: "s", title: "S"), with: chapters(1))
            #expect(bookmark.chapter == chapter)
            #expect(store.context.book(id).count(isRead: true, in: .init(nil)) == 1)
        }
    }

    @Test("A series already stored twice is one again at the next write, with everything either copy knew")
    func mergesDoubles() throws {
        try withContractStore { store in
            let opened = store.series(id, title: "Opened"), added = store.series(id, title: "Opened", inLibrary: true)
            opened.langFilter = "en"
            opened.chapterFlags = 5
            added.libraryObject?.add(store.category("Tag", sort: 0))
            for (order, key) in ["3", "2", "1"].enumerated() {
                let first = store.chapter(chapterId(key), number: Float(key), order: Int16(order), series: opened)
                store.chapter(chapterId(key), number: Float(key), order: Int16(order), series: added)
                if key == "2" { store.history(chapterId(key), progress: 7, chapter: first) }
            }
            let other = store.series(StoreContract.series(source, "other"))
            store.chapter(StoreContract.chapter(source, "other", "1"), series: other)
            try store.save()
            #expect(store.context.book(id).row == added, "Until then the copy in the library speaks for it")
            let record = try HonbakoOpeningRecord.read(id, context: store.context)
            #expect(record.isInLibrary)
            #expect(record.chapters.map(\.key) == ["3", "2", "1"], "And no chapter is read twice")

            store.context.book(id).mergeCopies()
            try store.save()
            #expect(store.storedCount("Manga") == 2)
            #expect(store.storedCount("Chapter") == 4)
            #expect(store.storedCount("LibraryManga") == 1)
            let context = store.freshContext()
            let series = try #require(context.book(id).row)
            #expect(series.libraryObject != nil)
            #expect(series.langFilter == "en")
            #expect(series.chapterFlags == 5)
            #expect(context.book(id).place?.tagNames == ["Tag"])
            let chapters = context.book(id).chapters
            #expect(chapters.map(\.id) == ["3", "2", "1"])
            #expect(chapters.allSatisfy { $0.manga == series })
            #expect(chapters[1].history?.progress == 7)

            store.context.reset()
            store.context.book(id).mergeCopies()
            #expect(!store.context.hasChanges, "Nothing is written when nothing is doubled")
        }
    }

    @Test("Storing a chapter list over doubled chapters keeps the bookmark of either copy", arguments: [true, false])
    func chapterListKeepsBookmark(onFirst: Bool) throws {
        try withContractStore { store in
            let series = store.series(id)
            let copies = (0...1).map { store.chapter(chapterId("1"), number: 1, order: Int16($0), series: series) }
            let bookmark = store.history(chapterId("1"), progress: 4, chapter: copies[onFirst ? 0 : 1])
            try store.save()
            store.context.book(id).keepChapters(chapters(2))
            try store.save()
            #expect(store.storedCount("Chapter") == 2)
            #expect(bookmark.chapter?.id == "1")
        }
    }

    @Test("Coming back reads the shelf even while a long series is still being stored, and once more when it is")
    func returnsDuringAWrite() async {
        let reads = Reads()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
                                        snapshotLoader: { reads.next() }, followsChanges: false)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        LibraryDatabase.shared.seriesWrites.enqueue { _ in gate.wait() }
        let began = ContinuousClock.now
        #expect(await store.refreshForReturn())
        #expect(began.duration(to: .now) >= HonbakoLibraryStore.returnWriteWait - .milliseconds(50))
        #expect(reads.count == 1)
        #expect(store.library.count == 1)
        gate.signal()
        #expect(await eventually { reads.count == 2 && store.library.count == 2 }, "What was stored since is on the shelf too")
    }

    @Test("A shelf refresh that was due is not lost when coming back is called off, or its read fails")
    func refreshIsNotLost() async throws {
        let reads = Reads()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in }, snapshotLoader: { reads.next() })
        NotificationCenter.default.post(name: .pageReached, object: nil)
        try await Task.sleep(for: .milliseconds(20))
        let returning = Task { await store.refreshForReturn() }
        returning.cancel()
        #expect(await !returning.value)
        #expect(await eventually { reads.count >= 1 && store.loadState == .loaded })

        let failing = Reads(failures: 1)
        let other = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
                                        snapshotLoader: { try failing.nextOrFail() }, followsChanges: false)
        #expect(await !other.refreshForReturn())
        #expect(await eventually { failing.count == 2 && other.loadState == .loaded })
    }

    @MainActor private final class Reads {
        private(set) var count = 0
        private let failures: Int
        init(failures: Int = 0) { self.failures = failures }
        func next() -> HonbakoLibrarySnapshot {
            count += 1
            return .init(saved: (0..<count).map {
                HonbakoBook(manga: .init(sourceKey: "series-writes", key: "\($0)", title: "Book \($0)"), isInLibrary: true)
            }, recent: [])
        }
        func nextOrFail() throws -> HonbakoLibrarySnapshot {
            let books = next()
            if count <= failures { throw URLError(.cannotOpenFile) }
            return books
        }
    }
}
