@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoOpeningRecordTests {
    private let source = "opening-record"
    private var id: MangaIdentifier { StoreContract.series(source, "s") }
    private func chapterId(_ key: String) -> ChapterIdentifier { StoreContract.chapter(source, "s", key) }

    @Test("One read gives the series, its chapters in the source's order and where it was left")
    func reads() throws {
        try withContractStore { store in
            let series = store.series(id, title: "Title", inLibrary: true)
            series.viewer = 4
            series.langFilter = "en"
            for (order, key) in ["3", "2", "1"].enumerated() { store.chapter(chapterId(key), number: Float(key), order: Int16(order), series: series) }
            store.history(chapterId("1"), progress: 9, completed: true, date: .init(timeIntervalSince1970: 100))
            store.history(chapterId("2"), progress: 4, total: 20, date: .init(timeIntervalSince1970: 200))
            store.series(StoreContract.series(source, "read"))
            try store.save()
            let record = try HonbakoOpeningRecord.read(id, context: store.context)
            #expect(record.series?.title == "Title")
            #expect(record.series?.viewer == .webtoon)
            #expect(record.isInLibrary)
            #expect(record.chapters.map(\.key) == ["3", "2", "1"])
            #expect(record.language == "en")
            #expect(record.history == .init(chapterKey: "2", page: 4, completed: false, total: 20))
            #expect(try !HonbakoOpeningRecord.read(StoreContract.series(source, "read"), context: store.context).isInLibrary)
            let missing = try HonbakoOpeningRecord.read(StoreContract.series(source, "missing"), context: store.context)
            #expect(missing.series == nil && missing.chapters.isEmpty && missing.history == nil)
        }
    }

    @Test("Places of one moment: the unfinished one, else the furthest, and the shelf says the same", arguments: [
        (["1": true, "2": false, "3": true], "2"), (["3": true, "1": true, "2": true], "3"), (["1": false, "2": false], "2"),
    ])
    func oneMoment(finished: [String: Bool], expected: String) throws {
        try withContractStore { store in
            let series = store.series(id, inLibrary: true)
            for (key, isFinished) in finished {
                let chapter = store.chapter(chapterId(key), number: Float(key), series: series)
                store.history(chapterId(key), progress: 5, completed: isFinished, date: .init(timeIntervalSince1970: 100), chapter: chapter)
            }
            try store.save()
            #expect(try HonbakoOpeningRecord.read(id, context: store.context).history?.chapterKey == expected)
            #expect(try HonbakoShelfBookmark.newest(of: id, context: store.context)?.id.chapterKey == expected)
        }
    }

    @Test("The reader goes by the newest first, whichever way the series is sorted")
    func readerOrder() {
        let chapters = [("b", Float(2), 20), ("c", 3, 10), ("a", 1, 30)].map { key, number, day in
            HonbakoKit.Chapter(key: key, chapterNumber: number, dateUploaded: Date(timeIntervalSince1970: Double(day)))
        }
        func order(_ way: ChapterOrder.Way, ascending: Bool) -> [String] {
            HonbakoOpeningRecord(series: nil, isInLibrary: true, chapters: chapters, order: .init(way, isAscending: ascending), language: nil, history: nil)
                .readerOrder(of: chapters).map(\.key)
        }
        for ascending in [false, true] {
            #expect(order(.source, ascending: ascending) == ["b", "c", "a"])
            #expect(order(.number, ascending: ascending) == ["c", "b", "a"])
            #expect(order(.date, ascending: ascending) == ["a", "b", "c"])
        }
        #expect(ChapterOrder(isAscending: true).sorted(chapters).map(\.key) == ["a", "c", "b"])
    }

    @Test("Old chapters are brought up to date, but not with a list that lacks the one being read")
    func updatesChapters() {
        func chapter(_ key: String, _ language: String = "en") -> HonbakoKit.Chapter { .init(key: key, language: language) }
        let record = HonbakoOpeningRecord(series: nil, isInLibrary: false, chapters: [chapter("2"), chapter("1"), chapter("1-ja", "ja")],
                                          order: .init(), language: nil, history: nil)
        let newer = [chapter("3"), chapter("2"), chapter("1")]
        #expect(record.chapters(updatedWith: newer, reading: "2")?.map(\.key) == ["3", "2", "1", "1-ja"], "Other translations stay")
        #expect(record.chapters(updatedWith: newer, reading: nil)?.count == 4)
        #expect(record.chapters(updatedWith: [], reading: nil) == nil)
        #expect(record.chapters(updatedWith: [chapter("3")], reading: "2") == nil, "The place in the book would be lost")
        #expect(record.chapters(updatedWith: newer, reading: "3")?.count == 4)
        #expect(record.chapters(updatedWith: newer, reading: "gone")?.count == 4, "It isn't stored either")
    }

    @Test("A book opened with old chapters reads on into the ones its source lists now")
    func followsLaterChapters() async throws {
        func chapter(_ number: Int) -> HonbakoKit.Chapter { .init(key: "\(number)", chapterNumber: Float(number)) }
        var manga = HonbakoKit.Manga(sourceKey: source, key: "s", title: "Old")
        manga.chapters = [chapter(1)]
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter(1), startPage: 1)
        #expect(reader.neighbour(.next, of: reader.chapter) == nil)
        let newer = [chapter(2), chapter(1)], others = [chapter(4), chapter(3)]
        reader.honbakoFollow(Task { newer })
        #expect(await eventually { reader.neighbour(.next, of: reader.chapter)?.key == "2" })
        reader.honbakoFollow(Task { others })
        reader.honbakoFollow(Task { [] })
        try await Task.sleep(for: .milliseconds(100))
        #expect(reader.neighbour(.next, of: reader.chapter)?.key == "2", "A list without the chapter being read says nothing about what follows it")
    }

    @Test("Keeping an opened book stores it once and leaves alone what an answer doesn't say")
    func keeps() throws {
        try withContractStore { store in
            let full = HonbakoKit.Manga(sourceKey: source, key: "s", title: "Title", description: "About",
                                        cover: "https://example.com/c.jpg", tags: ["Drama"], status: .ongoing)
            let chapters = [HonbakoKit.Chapter(key: "2", chapterNumber: 2, language: "en"), .init(key: "1", chapterNumber: 1, language: "en")]
            HonbakoOpeningRecord.keep(full, chapters: chapters, context: store.context)
            try store.save()
            store.context.reset()
            #expect(store.storedCount("LibraryManga") == 0, "Reading a book doesn't add it")

            let sparse = HonbakoKit.Manga(sourceKey: source, key: "s", title: "Title")
            HonbakoOpeningRecord.keep(sparse, chapters: chapters, context: store.context)
            #expect(!store.context.hasChanges)
            let record = try HonbakoOpeningRecord.read(id, context: store.context)
            #expect(record.series?.description == "About")
            #expect(record.series?.status == .ongoing)
            #expect(record.chapters.map(\.key) == ["2", "1"])
        }
    }

    @Test("A bookmark saved before its chapter was stored is given it")
    func linksBookmarks() throws {
        try withContractStore { store in
            let series = store.series(id)
            let chapter = store.chapter(chapterId("1"), series: series)
            let taken = store.chapter(chapterId("2"), series: series)
            let linked = store.history(chapterId("2"), date: .init(timeIntervalSince1970: 10), chapter: taken)
            let loose = store.history(chapterId("1"))
            let duplicate = store.history(chapterId("2"), date: .init(timeIntervalSince1970: 5))
            store.context.book(id).tieBookmarks()
            #expect(loose.chapter == chapter)
            #expect(taken.history == linked)
            #expect(duplicate.chapter == nil)
        }
    }

    @Test("Chapters on this device are known from one look into the series' folder")
    func downloadedChapters() async throws {
        let id = StoreContract.series("opening-record-\(UUID().uuidString)", "/series/one")
        let folder = OfflineShelf.device.root.child(named: id.sourceKey)
        defer { folder.erase() }
        let series = folder.child(named: id.mangaKey)
        series.child(named: "/chapter/1").makeFolder()
        try Data().write(to: series.child(named: "chapter:2").appendingPathExtension("cbz"))
        series.appendingPathComponent(OfflineShelf.unfinishedMark + "chapter3").makeFolder()
        let downloaded = await HonbakoDownloadedChapters.of(id)
        for key in ["/chapter/1", "chapter:2", "chapter3", "chapter4"] {
            let kept = OfflineShelf.device.has(.init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: key))
            #expect(downloaded.contains(key) == kept, "\(key)")
        }
        #expect(downloaded.contains("/chapter/1") && downloaded.contains("chapter:2"))
        #expect(await !HonbakoDownloadedChapters.of(StoreContract.series("opening-record-none", "s")).contains("1"))
    }

    @Test("Opening a stored book hands its chapters to the reader and writes none of them back", .sharedStore)
    func opensWithoutWriting() async throws {
        let scope = try SharedStoreScope()
        let id = scope.series("s")
        let folder = OfflineShelf.device.root.child(named: id.sourceKey)
        defer { scope.cleanUp(); folder.erase() }
        folder.child(named: id.mangaKey).child(named: "2").makeFolder()
        let flags = ChapterOrder(.number, isAscending: true).saved
        scope.write { context in
            let series = SeriesRow(context: context)
            series.sourceId = id.sourceKey
            series.id = id.mangaKey
            series.title = "Stored"
            series.viewer = 3
            series.chapterFlags = Int16(flags)
            for (order, key) in ["1", "3", "2"].enumerated() {
                let chapter = ChapterRow(context: context)
                chapter.sourceId = id.sourceKey
                chapter.mangaId = id.mangaKey
                chapter.id = key
                chapter.lang = ""
                chapter.chapter = NSNumber(value: Float(key)!)
                chapter.sourceOrder = Int16(order)
                chapter.manga = series
            }
            let bookmark = BookmarkRow(context: context)
            bookmark.sourceId = id.sourceKey
            bookmark.mangaId = id.mangaKey
            bookmark.chapterId = "2"
            bookmark.progress = 7
            bookmark.dateRead = .now
        }
        let store = HonbakoLibraryStore(coverPreparer: { _ in })
        let book = HonbakoBook(manga: .init(sourceKey: id.sourceKey, key: id.mangaKey, title: "Stored"))
        let opening = try #require(await store.prepareReader(book: book))
        #expect(opening.selection.chapter.key == "2")
        #expect(opening.selection.startPage == 7)
        #expect(opening.selection.manga.chapters?.map(\.key) == ["3", "2", "1"], "Newest first")
        #expect(opening.selection.manga.viewer == .vertical)
        let chosen = try #require(await store.selectChapter(book: book, chapter: .init(key: "2")))
        #expect(chosen.startPage == 7)
        #expect(chosen.manga.chapters?.map(\.key) == ["3", "2", "1"])
        await LibraryDatabase.shared.seriesWrites.catchUp()
        let stored = scope.read { context in
            let chapters = context.book(id).chapters
            return (order: chapters.map(\.id), linked: chapters.first { $0.id == "2" }?.history != nil)
        }
        #expect(stored.order == ["1", "3", "2"], "The source's order isn't replaced by the reader's sorting")
        #expect(stored.linked, "Its bookmark has its chapter again")
    }

    @Test("Files kept in chapters open at the first chapter and read on by number, in whatever order they were added", .sharedStore)
    func unreadFiles() async throws {
        let scope = try SharedStoreScope()
        let hadLocalFiles = await SourceList.shared.source(FilesSource.key) != nil
        if !hadLocalFiles { _ = await SourceList.shared.add(.files) }
        let id = MangaIdentifier(sourceKey: FilesSource.key, mangaKey: "files-\(UUID().uuidString)")
        defer {
            scope.write { context in
                context.book(id).chapters.forEach(context.delete)
                context.book(id).row.map(context.delete)
            }
            scope.cleanUp()
        }
        scope.write { context in
            let series = context.book(.init(sourceKey: id.sourceKey, mangaKey: id.mangaKey)).store(.init(sourceKey: id.sourceKey, key: id.mangaKey, title: "Files"))
            for (order, number) in [Float(1), 3, 2].enumerated() {
                context.book(id).add(.init(key: "c\(Int(number))", chapterNumber: number), at: order, to: series)
            }
        }
        let store = HonbakoLibraryStore(coverPreparer: { _ in })
        let book = HonbakoBook(manga: .init(sourceKey: id.sourceKey, key: id.mangaKey, title: "Files"), volumeCount: 3, itemsAreChapters: true)
        #expect(!book.opensVolumes)
        let opening = try #require(await store.prepareReader(book: book))
        #expect(opening.selection.chapter.key == "c1")
        #expect(opening.selection.manga.chapters?.map(\.key) == ["c3", "c2", "c1"], "It reads on by number too")
        let chosen = try #require(await store.selectChapter(book: book, chapter: .init(key: "c2")))
        #expect(chosen.manga.chapters?.map(\.key) == ["c3", "c2", "c1"])
        await LibraryDatabase.shared.seriesWrites.catchUp()
        if !hadLocalFiles { await SourceList.shared.remove(FilesSource.key) }
    }
}
