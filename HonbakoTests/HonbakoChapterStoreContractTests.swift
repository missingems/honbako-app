@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoChapterStoreContractTests {
    private let manager = LibraryDatabase.shared
    private let source = "contract-source"

    private func series(_ key: String = "s") -> MangaIdentifier { StoreContract.series(source, key) }
    private func chapterId(_ key: String, series: String = "s") -> ChapterIdentifier { StoreContract.chapter(source, series, key) }

    private func manga(_ key: String = "s") -> HonbakoKit.Manga {
        HonbakoKit.Manga(sourceKey: source, key: key, title: "Series \(key)")
    }

    private func fetched(_ key: String, _ number: Float? = nil, lang: String? = "en", locked: Bool = false) -> HonbakoKit.Chapter {
        HonbakoKit.Chapter(key: key, chapterNumber: number, language: lang, locked: locked)
    }

    @Test("Chapters are found by source, series and chapter key, and listed in source order")
    func chapterLookup() throws {
        try withContractStore { store in
            store.chapter(chapterId("b"), order: 1)
            store.chapter(chapterId("a"), order: 0)
            store.chapter(chapterId("c"), order: 2)
            store.chapter(chapterId("a", series: "other"))
            store.chapter(StoreContract.chapter("other-source", "s", "a"))
            #expect(store.context.book(series()).chapters.map(\.id) == ["a", "b", "c"])
            #expect(store.context.chapter(chapterId("a"))?.sourceOrder == 0)
            #expect(store.context.chapter(chapterId("z")) == nil)
            #expect(store.context.chapter(chapterId("b"))?.identifier == chapterId("b"))
        }
    }

    @Test("A chapter added to a book stores its fields and is tied to the bookmark that waits for it")
    func createChapter() throws {
        try withContractStore { store in
            let chapter = HonbakoKit.Chapter(
                key: "c1", volumeNumber: 2, chapterNumber: 1.5, title: "Start",
                language: nil, scanlators: ["One", "Two"],
                thumbnail: "https://images.example/c1.jpg", url: URL(string: "https://books.example/c1"),
                locked: true, dateUploaded: Date(timeIntervalSince1970: 5_000)
            )
            let seriesObject = store.series(series())
            let history = store.history(chapterId("c1"))
            let object = store.context.book(series()).add(chapter, at: 3, to: seriesObject)
            #expect(object.sourceId == source)
            #expect(object.mangaId == "s")
            #expect(object.id == "c1")
            #expect(object.title == "Start")
            #expect(object.chapter == 1.5)
            #expect(object.volume == 2)
            #expect(object.dateUploaded == Date(timeIntervalSince1970: 5_000))
            #expect(object.scanlator == "One, Two")
            #expect(object.url == "https://books.example/c1")
            #expect(object.lang == "", "A missing language is stored as an empty string, not the model default")
            #expect(object.thumbnail == "https://images.example/c1.jpg")
            #expect(object.locked)
            #expect(object.sourceOrder == 3)
            #expect(object.manga == seriesObject)
            #expect(object.history == history)
            #expect(store.storedCount("Chapter") == 0, "Nothing is saved")
        }
    }

    @Test("Chapter numbers: nil stays nil, -1 reads as missing, and scanlators split on comma-space")
    func chapterEncodings() throws {
        try withContractStore { store in
            let seriesObject = store.series(series())
            let plain = store.context.book(series()).add(fetched("p", nil, lang: nil), at: 0, to: seriesObject)
            #expect(plain.chapter == nil)
            #expect(plain.volume == nil)
            #expect(plain.scanlator == nil)
            let empty = store.context.book(series()).add(HonbakoKit.Chapter(key: "e", scanlators: []), at: 1, to: seriesObject)
            #expect(empty.scanlator == nil)
            let sentinel = store.chapter(chapterId("x"), number: -1, volume: -1, lang: "", scanlator: "A, B")
            let read = sentinel.asGiven()
            #expect(read.chapterNumber == nil)
            #expect(read.volumeNumber == nil)
            #expect(read.scanlators == ["A", "B"])
            #expect(read.language == "", "An empty stored language reads back as empty, not nil")
            (sentinel.title, sentinel.scanlator) = ("", "")
            #expect(sentinel.asGiven().title == "" && sentinel.asGiven().scanlators == [""])
            #expect(sentinel.asOpened().title == nil && sentinel.asOpened().scanlators == nil, "Nothing is shown as nothing")
        }
    }

    @Test("toNewChapter reads every stored field back")
    func chapterRoundTrip() throws {
        try withContractStore { store in
            store.series(series())
            let original = HonbakoKit.Chapter(
                key: "c", volumeNumber: 1, chapterNumber: 4, title: "T",
                language: "ja", scanlators: ["Group"],
                thumbnail: "thumb", url: URL(string: "https://books.example/c"),
                locked: true, dateUploaded: Date(timeIntervalSince1970: 9_000)
            )
            let object = store.context.book(series()).add(original, at: 7, to: store.series(series()))
            let read = object.asGiven()
            #expect(read.key == original.key)
            #expect(read.title == original.title)
            #expect(read.chapterNumber == original.chapterNumber)
            #expect(read.volumeNumber == original.volumeNumber)
            #expect(read.dateUploaded == original.dateUploaded)
            #expect(read.scanlators == original.scanlators)
            #expect(read.url == original.url)
            #expect(read.language == original.language)
            #expect(read.thumbnail == original.thumbnail)
            #expect(read.locked == original.locked)
        }
    }

    @Test("setChapters updates rows in place, deletes missing ones, creates new ones and returns only the new ones")
    func setChaptersBasics() throws {
        try withContractStore { store in
            #expect(store.context.book(series()).keepChapters([fetched("1", 1)]).isEmpty, "No series row: nothing happens")
            #expect(store.count("Chapter") == 0)
            let seriesObject = store.series(series())
            let kept = store.chapter(chapterId("1"), number: 1, order: 5, series: seriesObject)
            let history = store.history(chapterId("1"), chapter: kept)
            store.chapter(chapterId("gone"), number: 9, order: 0, series: seriesObject)
            let created = store.context.book(series()).keepChapters([fetched("2", 2), fetched("1", 1.5)])
            #expect(created.map(\.id) == ["2"])
            #expect(store.context.book(series()).chapters.map(\.id) == ["2", "1"])
            #expect(kept.isDeleted == false)
            #expect(kept.sourceOrder == 1)
            #expect(kept.chapter == 1.5)
            #expect(kept.history == history)
            #expect(store.context.chapter(chapterId("gone")) == nil)
            #expect(store.storedCount("Chapter") == 0, "Nothing is saved")
        }
    }

    @Test("A source that says the same again leaves nothing to save, and one new chapter changes only what it moves")
    func unchangedResponse() throws {
        try withContractStore { store in
            var book = manga()
            book.authors = ["A", "B"]
            book.tags = ["Drama"]
            book.nextUpdateTime = 1_700_000_000
            let day = Date(timeIntervalSince1970: 1_700_000_000), page = URL(string: "https://books.example/1")
            let chapters: [HonbakoKit.Chapter] = [
                .init(key: "1", chapterNumber: 1.1, title: "One", language: "en", scanlators: ["G", "H"], url: page, dateUploaded: day),
                .init(key: "2", volumeNumber: 1.5, chapterNumber: 2, title: "Two", language: "en", thumbnail: "t", locked: true),
                .init(key: "3")
            ]
            store.context.book(book.identifier).shelve(book, with: chapters)
            try store.save()

            let context = store.freshContext()
            let row = try #require(context.book(book.identifier).row)
            row.take(book)
            #expect(context.book(book.identifier).keepChapters(chapters).isEmpty)
            #expect(!context.hasChanges, "Rows given their own values must not be saved and uploaded again")

            var renamed = chapters
            renamed[2].title = "New"
            context.book(book.identifier).keepChapters(renamed)
            #expect(context.updatedObjects.compactMap { ($0 as? ChapterRow)?.id } == ["3"])
        }
    }

    @Test("setChapters writes only what differs: the same list again changes nothing")
    func setChaptersWritesDifferencesOnly() throws {
        try withContractStore { store in
            store.series(series())
            let uploaded = Date(timeIntervalSince1970: 1_700_000_000)
            var list = (0..<4).map { (index: Int) -> HonbakoKit.Chapter in
                var chapter = fetched("\(index)", Float(index) + 0.1, lang: index == 3 ? nil : "en", locked: index == 2)
                chapter.title = "Chapter \(index)"
                chapter.volumeNumber = index == 0 ? nil : 1
                chapter.dateUploaded = uploaded
                chapter.scanlators = ["A", "B"]
                chapter.url = URL(string: "https://example.com/\(index)")
                chapter.thumbnail = "https://example.com/t.jpg"
                return chapter
            }
            store.context.book(series()).keepChapters(list)
            try store.save()
            store.context.reset()

            #expect(store.context.book(series()).keepChapters(list).isEmpty)
            #expect(!store.context.hasChanges, "A row that is written again is also uploaded to iCloud again")

            list[1].title = "Renamed"
            store.context.book(series()).keepChapters(list)
            store.context.processPendingChanges()
            #expect(store.context.updatedObjects.compactMap { ($0 as? ChapterRow)?.id } == ["1"])
            try store.save()
            #expect(store.freshContext().chapter(chapterId("1"))?.title == "Renamed")
        }
    }

    @Test("Two writes to one row at the same moment both stay, and neither is refused")
    func simultaneousWrites() throws {
        try withContractStore { store in
            store.series(series(), inLibrary: true)
            try store.save()
            let opening = store.freshContext(), reading = store.freshContext()
            let opened = try #require(opening.book(series()).place)
            let read = try #require(reading.book(series()).place)
            let first = Date(timeIntervalSince1970: 1_700_000_000), second = Date(timeIntervalSince1970: 1_700_000_100)
            opened.lastOpened = first
            read.lastRead = second
            #expect(opening.keep("opening"))
            #expect(reading.keep("reading"), "A place read to must not be lost to what the opening stores")
            let stored = try #require(store.freshContext().book(series()).place)
            #expect(stored.lastOpened == first)
            #expect(stored.lastRead == second)
        }
    }

    @Test("setChapters keeps stored chapters of languages the response does not contain, after the fetched ones")
    func setChaptersRetainsOtherLanguages() throws {
        try withContractStore { store in
            let seriesObject = store.series(series())
            store.chapter(chapterId("ja-1"), order: 0, lang: "ja", series: seriesObject)
            store.chapter(chapterId("en-old"), order: 1, lang: "en", series: seriesObject)
            store.chapter(chapterId("no-lang"), order: 2, lang: "", series: seriesObject)
            store.context.book(series()).keepChapters([fetched("en-new", 1), fetched("en-2", 2)])
            let chapters = store.context.book(series()).chapters
            #expect(chapters.map(\.id) == ["en-new", "en-2", "ja-1"])
            #expect(chapters.map(\.sourceOrder) == [0, 1, 2])
        }
    }

    @Test("setChapters keeps every stored chapter with a language when the response has no languages")
    func setChaptersWithoutLanguages() throws {
        try withContractStore { store in
            let seriesObject = store.series(series())
            store.chapter(chapterId("en-old"), order: 0, lang: "en", series: seriesObject)
            store.context.book(series()).keepChapters([fetched("new", 1, lang: nil)])
            #expect(store.context.book(series()).chapters.map(\.id) == ["new", "en-old"])
        }
    }

    @Test("A chapter that becomes unlocked is replaced by a new row that keeps its history and drops its update")
    func setChaptersUnlocked() throws {
        try withContractStore { store in
            let seriesObject = store.series(series())
            let locked = store.chapter(chapterId("1"), number: 1, locked: true, series: seriesObject)
            let history = store.history(chapterId("1"), progress: 3, chapter: locked)
            store.context.book(series()).announce(locked)
            try store.save()
            let created = store.context.book(series()).keepChapters([fetched("1", 1, locked: false)])
            #expect(created.map(\.id) == ["1"])
            #expect(created.first?.objectID != locked.objectID)
            #expect(created.first?.locked == false)
            #expect(created.first?.history == history)
            try store.save()
            #expect(store.storedCount("Chapter") == 1)
            #expect(store.storedCount("MangaUpdate") == 0)
            #expect(store.storedCount("History") == 1)
            let again = store.context.book(series()).keepChapters([fetched("1", 1, locked: true)])
            #expect(again.isEmpty)
        }
    }

    @Test("setChapters collapses duplicate keys in the response and in the store to one row")
    func setChaptersDuplicates() throws {
        try withContractStore { store in
            let seriesObject = store.series(series())
            store.chapter(chapterId("dup"), order: 0, series: seriesObject)
            store.chapter(chapterId("dup"), order: 1, series: seriesObject)
            let created = store.context.book(series()).keepChapters([fetched("dup", 1), fetched("new", 2), fetched("new", 3)])
            #expect(created.map(\.id) == ["new"])
            #expect(created.first?.chapter == 2, "The first occurrence wins")
            let chapters = store.context.book(series()).chapters
            #expect(chapters.map(\.id) == ["dup", "new"])
            #expect(chapters.map(\.sourceOrder) == [0, 1])
        }
    }

    @Test("setChapters also deletes local-file chapters missing from the list")
    func setChaptersDeletesLocalFiles() throws {
        try withContractStore { store in
            let seriesObject = store.series(series())
            let local = store.chapter(chapterId("file"), series: seriesObject)
            local.fileInfo = FileRow(context: store.context)
            store.context.book(series()).keepChapters([fetched("other", 1)])
            #expect(store.context.book(series()).chapters.map(\.id) == ["other"])
        }
    }

    @Test("Unread count: not completed, not locked, matching language and scanlators")
    func unreadCount() throws {
        try withContractStore { store in
            let read = store.chapter(chapterId("read"), lang: "en", scanlator: "A")
            store.history(chapterId("read"), completed: true, chapter: read)
            let started = store.chapter(chapterId("started"), lang: "en", scanlator: "A")
            store.history(chapterId("started"), progress: 4, completed: false, chapter: started)
            store.chapter(chapterId("fresh"), lang: "en", scanlator: "B")
            store.chapter(chapterId("anonymous"), lang: "en", scanlator: nil)
            store.chapter(chapterId("locked"), lang: "en", scanlator: "A", locked: true)
            store.chapter(chapterId("japanese"), lang: "ja", scanlator: "A")
            store.chapter(chapterId("elsewhere", series: "other"), lang: "en")
            @MainActor func count(_ lang: String?, _ scanlators: [String]?) -> Int {
                store.context.book(series()).count(isRead: false, in: view(lang, scanlators, store))
            }
            #expect(count(nil, nil) == 4)
            #expect(count("en", nil) == 3)
            #expect(count(nil, []) == 4, "An empty scanlator list means no filter")
            #expect(count(nil, ["A"]) == 2)
            #expect(count("en", ["A"]) == 1)
            #expect(count("en", ["B", ""]) == 2, "An empty string in the list matches chapters without a scanlator")
        }
    }

    @Test("Read count: completed history, matching language and scanlators, locked chapters included")
    func readCount() throws {
        try withContractStore { store in
            let rows: [(String, String, String?, Bool)] = [("a", "en", "A", false), ("b", "en", nil, false), ("c", "ja", "A", false), ("d", "en", "A", true)]
            for (key, lang, scanlator, locked) in rows {
                let chapter = store.chapter(chapterId(key), lang: lang, scanlator: scanlator, locked: locked)
                store.history(chapterId(key), completed: true, chapter: chapter)
            }
            let unfinished = store.chapter(chapterId("e"), lang: "en")
            store.history(chapterId("e"), completed: false, chapter: unfinished)
            store.chapter(chapterId("f"), lang: "en")
            @MainActor func count(_ lang: String?, _ scanlators: [String]?) -> Int {
                store.context.book(series()).count(isRead: true, in: view(lang, scanlators, store))
            }
            #expect(count(nil, nil) == 4)
            #expect(count("en", nil) == 3)
            #expect(count(nil, ["A"]) == 3)
            #expect(count("en", ["A", ""]) == 3)
            #expect(count(nil, []) == 4, "An empty scanlator list means no filter, as in unreadCount")
        }
    }

    @Test("A new history row starts unread with page -1 and a distant-past date")
    func historyInsertDefaults() throws {
        try withContractStore { store in
            let history = BookmarkRow(context: store.context)
            #expect(history.dateRead == .distantPast)
            #expect(history.progress == -1)
            #expect(history.total == 0)
            #expect(!history.completed)
            #expect(history.scrollPosition == nil)
            #expect(history.readDeviceID == nil)
        }
    }

    @Test("History lookups; duplicates resolve to the most recently read row")
    func historyLookup() throws {
        try withContractStore { store in
            store.history(chapterId("1"), progress: 2, date: Date(timeIntervalSince1970: 100))
            store.history(chapterId("1"), progress: 9, date: Date(timeIntervalSince1970: 300))
            store.history(chapterId("1"), progress: 5, date: Date(timeIntervalSince1970: 200))
            store.history(chapterId("2"))
            store.history(chapterId("1", series: "other"))
            store.history(StoreContract.chapter("other-source", "s", "1"))
            #expect(store.context.bookmark(of: chapterId("1"))?.progress == 9)
            #expect(store.context.bookmark(of: chapterId("3")) == nil)
            #expect(store.context.book(series()).bookmarks.count == 4)
            #expect(store.context.all(BookmarkRow.self, NSPredicate(format: "sourceId == %@", source)).count == 5)
            #expect(store.context.all(BookmarkRow.self).count == 6)
            #expect(store.context.book(series("none")).bookmarks.isEmpty)
            #expect(store.context.bookmark(of: chapterId("2"))?.identifier == chapterId("2"))
        }
    }

    @Test("setProgress creates the bookmark linked to its chapter and changes only what it is given")
    func setProgress() throws {
        try withContractStore { store in
            let chapter = store.chapter(chapterId("1"))
            let before = Date.now
            store.context.openBookmark(chapterId("1")).move(to: 4)
            let history = try #require(store.context.bookmark(of: chapterId("1")))
            #expect(history.progress == 4)
            #expect((history.dateRead ?? .distantPast) >= before)
            #expect(history.total == 0)
            #expect(history.scrollPosition == nil)
            #expect(!history.completed)
            #expect(history.chapter == chapter)
            let date = Date(timeIntervalSince1970: 1_234)
            history.move(to: 8, of: 20, at: 0.25, isFinished: true, on: date)
            #expect(history.progress == 8)
            #expect(history.total == 20)
            #expect(history.scrollPosition?.doubleValue == 0.25)
            #expect(history.dateRead == date)
            #expect(history.completed)
            store.context.openBookmark(chapterId("1")).move(to: 2)
            #expect(history.completed, "Progress alone does not reopen a completed chapter")
            #expect(history.total == 20)
            #expect(store.count("History") == 1)
            history.move(to: 2, isFinished: false)
            #expect(!history.completed, "Another device can say that it isn't")
            store.context.openBookmark(chapterId("no-chapter")).move(to: 1)
            #expect(store.context.bookmark(of: chapterId("no-chapter"))?.chapter == nil)
            #expect(store.storedCount("History") == 0, "Nothing is saved")
        }
    }

    @Test("setCompleted marks unfinished chapters with the date and reports whether anything changed")
    func setCompleted() throws {
        try withContractStore { store in
            let earlier = Date(timeIntervalSince1970: 1_000)
            store.history(chapterId("done"), progress: 7, completed: true, date: earlier)
            store.history(chapterId("open"), progress: 3)
            let date = Date(timeIntervalSince1970: 5_000)
            #expect(store.context.finish([chapterId("done"), chapterId("open"), chapterId("new")], on: date))
            let done = try #require(store.context.bookmark(of: chapterId("done")))
            #expect(done.dateRead == earlier, "Already completed chapters keep their date")
            let open = try #require(store.context.bookmark(of: chapterId("open")))
            #expect(open.completed && open.dateRead == date && open.progress == 3)
            let created = try #require(store.context.bookmark(of: chapterId("new")))
            #expect(created.completed && created.dateRead == date && created.progress == -1)
            #expect(!store.context.finish([chapterId("done")], on: Date()))
            #expect(!store.context.finish([], on: Date()))
        }
    }

    private func highestReadFixture(_ store: ContractStore, source: String) {
        let rows: [(String, Float?, Float?, Bool)] = [
            ("c3", 3, 1, true), ("c7", 7, 2, true), ("v5", 0, 5, true), ("c9", 9, 9, false)
        ]
        for (key, number, volume, completed) in rows {
            let id = StoreContract.chapter(source, "s", key)
            let chapter = store.chapter(id, number: number, volume: volume)
            store.history(id, completed: completed, chapter: chapter)
        }
    }

    @Test("Highest read number follows the series display mode stored in UserDefaults")
    func highestReadNumber() throws {
        try withContractStore { store in
            let source = StoreContract.uniqueKey()
            let id = StoreContract.series(source, "s")
            let modeKey = "Manga.chapterDisplayMode.\(source).s"
            defer { UserDefaults.standard.removeObject(forKey: modeKey) }
            highestReadFixture(store, source: source)
            try store.save()
            #expect(store.context.book(id).numberRead == 7, "Default: highest completed chapter number")
            UserDefaults.standard.set(2, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 5, "Volume mode: highest completed volume")
            UserDefaults.standard.set(1, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 7)
            UserDefaults.standard.set(9, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 7, "Unknown modes fall back to the default")
            #expect(store.context.book(StoreContract.series(source, "none")).numberRead == nil)
        }
    }

    @Test("Highest read number falls back to the other number when the preferred one is zero or missing")
    func highestReadNumberFallbacks() throws {
        try withContractStore { store in
            let source = StoreContract.uniqueKey()
            let id = StoreContract.series(source, "s")
            let modeKey = "Manga.chapterDisplayMode.\(source).s"
            defer { UserDefaults.standard.removeObject(forKey: modeKey) }
            let volumeOnly = store.chapter(StoreContract.chapter(source, "s", "v"), number: 0, volume: 4)
            store.history(StoreContract.chapter(source, "s", "v"), completed: true, chapter: volumeOnly)
            try store.save()
            UserDefaults.standard.set(1, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 4, "Chapter mode uses the volume when the chapter is 0")
            volumeOnly.chapter = 3
            volumeOnly.volume = 0
            try store.save()
            UserDefaults.standard.set(2, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 3, "Volume mode uses the chapter when the volume is 0")
        }
    }

    @Test("Komga series take their display mode from the source's useChapters setting, not the series setting")
    func highestReadNumberKomga() throws {
        try withContractStore { store in
            let source = "\(KomgaSource.sourceKeyPrefix).\(StoreContract.uniqueKey())"
            let id = StoreContract.series(source, "s")
            let modeKey = "Manga.chapterDisplayMode.\(source).s"
            let useChapters = "\(source).useChapters"
            defer {
                UserDefaults.standard.removeObject(forKey: modeKey)
                UserDefaults.standard.removeObject(forKey: useChapters)
            }
            highestReadFixture(store, source: source)
            try store.save()
            UserDefaults.standard.set(1, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 5, "Without useChapters Komga counts volumes")
            UserDefaults.standard.set(true, forKey: useChapters)
            UserDefaults.standard.set(2, forKey: modeKey)
            #expect(store.context.book(id).numberRead == 7)
        }
    }

    @Test("Looking what to read next takes the newest bookmark of each chapter, and ties those that lost theirs", .sharedStore)
    func readingHistoryOnSharedStore() async throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let id = scope.series("s")
        scope.write { context in
            let object = SeriesRow(context: context)
            object.sourceId = id.sourceKey
            object.id = id.mangaKey
            ShelfRow(context: context).manga = object
            let chapter = ChapterRow(context: context)
            chapter.sourceId = id.sourceKey; chapter.mangaId = id.mangaKey; chapter.id = "linked"
            for (key, progress, completed, date) in [
                ("linked", 5, false, 1_000.5), ("done", 9, true, 2_000), ("dup", 1, false, 100), ("dup", 4, false, 300)
            ] as [(String, Int16, Bool, Double)] {
                let history = BookmarkRow(context: context)
                history.sourceId = id.sourceKey; history.mangaId = id.mangaKey; history.chapterId = key
                history.progress = progress; history.completed = completed
                history.dateRead = Date(timeIntervalSince1970: date)
            }
        }
        _ = await ChaptersToRead.of(id)
        let result = scope.read { $0.book(id).newestBookmarks.mapValues(\.place) }
        #expect(result.count == 3)
        #expect(result["linked"]?.page == 5)
        #expect(result["linked"]?.at == Date(timeIntervalSince1970: 1_000.5))
        #expect(result["done"]?.isFinished == true)
        #expect(result["done"]?.at == Date(timeIntervalSince1970: 2_000))
        #expect(result["dup"]?.page == 4)
        let linked = scope.read { context in
            context.bookmark(of: scope.chapter("s", "linked"))?.chapter?.id
        }
        #expect(linked == "linked", "The missing chapter link is repaired and saved")
    }

    @Test("Forgetting chapters takes every bookmark they have, and no other", .sharedStore)
    func removeHistoryByChapterOnSharedStore() async throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let id = scope.series("s")
        scope.write { context in
            for (key, date) in [("a", 100.0), ("a", 200.0), ("b", 100.0), ("c", 100.0)] {
                let history = BookmarkRow(context: context)
                history.sourceId = id.sourceKey; history.mangaId = id.mangaKey; history.chapterId = key
                history.dateRead = Date(timeIntervalSince1970: date)
            }
        }
        await ReadingRecord.forget([scope.chapter("s", "a"), scope.chapter("s", "b"), scope.chapter("s", "none")])
        let remaining = scope.read { context in
            context.book(id).bookmarks.map { ($0.chapterId, $0.dateRead) }
        }
        #expect(remaining.count == 1)
        #expect(remaining.first?.0 == "c")
        #expect(remaining.first?.1 == Date(timeIntervalSince1970: 100))
    }

    @Test("createSession records a session and dates a new bookmark with the session's end")
    func createSession() throws {
        try withContractStore { store in
            let start = Date(timeIntervalSince1970: 10_000)
            let end = Date(timeIntervalSince1970: 10_600)
            store.chapter(chapterId("1"))
            store.context.openBookmark(chapterId("1")).add(.init(start: start, end: end, pages: 12))
            let history = try #require(store.context.bookmark(of: chapterId("1")))
            #expect(history.dateRead == end)
            #expect(history.progress == -1)
            #expect(history.chapter != nil)
            let session = try #require(store.context.all(SittingRow.self).first)
            #expect(session.startDate == start && session.endDate == end && session.pagesRead == 12)
            #expect(session.history == history)
            let readAt = Date(timeIntervalSince1970: 50)
            history.dateRead = readAt
            history.add(.init(start: end, end: end.addingTimeInterval(60), pages: 2))
            #expect(history.dateRead == readAt, "An existing bookmark keeps its date")
            #expect(history.sessions?.count == 2)
            #expect(store.storedCount("ReadingSession") == 0, "Nothing is saved")
        }
    }

    private func view(_ language: String?, _ groups: [String]?, _ store: ContractStore) -> StoredBook.View {
        let context = store.freshContext(), row = SeriesRow(context: context)
        (row.langFilter, row.scanlatorFilter) = (language, groups)
        return .init(row)
    }
}
