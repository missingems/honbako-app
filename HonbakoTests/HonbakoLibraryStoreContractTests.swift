@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoLibraryStoreContractTests {
    private let manager = LibraryDatabase.shared
    private let source = "contract-source"

    private func series(_ key: String) -> MangaIdentifier { StoreContract.series(source, key) }
    private func chapterId(_ series: String, _ key: String) -> ChapterIdentifier { StoreContract.chapter(source, series, key) }

    private func sampleManga(_ key: String = "series-1") -> HonbakoKit.Manga {
        HonbakoKit.Manga(
            sourceKey: source,
            key: key,
            title: "Sample Series",
            description: "About the series",
            cover: "https://images.example/cover.jpg",
            authors: ["Author"],
            artists: ["Artist One", "Artist Two"],
            tags: ["Drama", "Slice of Life"],
            url: URL(string: "https://books.example/series/1"),
            viewer: .rightToLeft,
            contentRating: .suggestive,
            status: .completed,
            nextUpdateTime: 1_800_000_000,
            updateStrategy: .never
        )
    }

    @Test("Series are found by source key and series key together")
    func seriesLookup() throws {
        try withContractStore { store in
            store.series(series("shared-key"), title: "Mine")
            store.series(StoreContract.series("other-source", "shared-key"), title: "Theirs")
            #expect(store.context.book(series("shared-key")).row?.title == "Mine")
            #expect(store.context.book(series("shared-key")).isStored)
            #expect(!store.context.book(series("missing")).isStored)
            #expect(store.context.book(series("missing")).row == nil)
            #expect(store.context.all(SeriesRow.self).count == 2)
        }
    }

    @Test("createManga stores the source's fields in the legacy stored encodings, without saving")
    func createMangaFields() throws {
        try withContractStore { store in
            let object = store.context.book(sampleManga().identifier).store(sampleManga())
            #expect(object.sourceId == source)
            #expect(object.id == "series-1")
            #expect(object.title == "Sample Series")
            #expect(object.cover == "https://images.example/cover.jpg")
            #expect(object.author == "Author")
            #expect(object.artist == "Artist One, Artist Two")
            #expect(object.desc == "About the series")
            #expect(object.url == "https://books.example/series/1")
            #expect(object.tags == ["Drama", "Slice of Life"])
            #expect(object.status == 2)
            #expect(object.nsfw == 1, "Stored content rating is the source rating minus one (0 safe, 1 suggestive, 2 nsfw)")
            #expect(object.viewer == 1, "Stored viewer 1 is right-to-left, the opposite of the source enum's raw value")
            #expect(object.neverUpdate)
            #expect(object.nextUpdateTime == Date(timeIntervalSince1970: 1_800_000_000))
            #expect(object.editedKeys == 0)
            #expect(object.chapterFlags == 0)
            #expect(object.langFilter == nil)
            #expect(object.scanlatorFilter == nil)
            #expect(store.storedCount("Manga") == 0, "Nothing is saved")
            store.context.book(sampleManga().identifier).store(sampleManga())
            #expect(store.context.all(SeriesRow.self).count == 2)
        }
    }

    @Test("Stored viewer, content rating and list encodings", arguments: [
        (HonbakoKit.Viewer.unknown, Int16(0)), (.rightToLeft, 1), (.leftToRight, 2), (.vertical, 3), (.webtoon, 4)
    ])
    func viewerEncoding(viewer: HonbakoKit.Viewer, stored: Int16) throws {
        try withContractStore { store in
            var manga = sampleManga()
            manga.viewer = viewer
            let object = store.context.book(manga.identifier).store(manga)
            #expect(object.viewer == stored)
            #expect(object.book().viewer == viewer)
        }
    }

    @Test("Content ratings: unknown and safe both store 0 and read back as safe")
    func contentRatingEncoding() throws {
        try withContractStore { store in
            let expected: [(HonbakoKit.ContentRating, Int16, HonbakoKit.ContentRating)] = [
                (.unknown, 0, .safe), (.safe, 0, .safe), (.suggestive, 1, .suggestive), (.nsfw, 2, .nsfw)
            ]
            for (index, (rating, stored, readBack)) in expected.enumerated() {
                var manga = sampleManga("rating-\(index)")
                manga.contentRating = rating
                let object = store.context.book(manga.identifier).store(manga)
                #expect(object.nsfw == stored)
                #expect(object.book().contentRating == readBack)
            }
        }
    }

    @Test("Empty author lists store nil, missing tags store an empty list, and lists split on comma-space")
    func listEncodings() throws {
        try withContractStore { store in
            var manga = sampleManga()
            manga.authors = []
            manga.artists = nil
            manga.tags = nil
            manga.cover = nil
            manga.url = nil
            manga.nextUpdateTime = nil
            let object = store.context.book(manga.identifier).store(manga)
            #expect(object.author == nil)
            #expect(object.artist == nil)
            #expect(object.tags == [])
            #expect(object.cover == nil)
            #expect(object.url == nil)
            #expect(object.nextUpdateTime == nil)
            object.author = "A, B"
            object.status = 9
            let read = object.book()
            #expect(read.authors == ["A", "B"])
            #expect(read.artists == nil)
            #expect(read.status == .unknown, "Unknown stored status reads as unknown")
            #expect(read.nextUpdateTime == nil)
            #expect(read.chapters == nil)
        }
    }

    @Test("toNewManga reads every stored field back")
    func toNewMangaRoundTrip() throws {
        try withContractStore { store in
            let original = sampleManga()
            let read = store.context.book(original.identifier).store(original).book()
            #expect(read.sourceKey == original.sourceKey)
            #expect(read.key == original.key)
            #expect(read.title == original.title)
            #expect(read.cover == original.cover)
            #expect(read.artists == original.artists)
            #expect(read.authors == original.authors)
            #expect(read.description == original.description)
            #expect(read.url == original.url)
            #expect(read.tags == original.tags)
            #expect(read.status == original.status)
            #expect(read.contentRating == original.contentRating)
            #expect(read.viewer == original.viewer)
            #expect(read.updateStrategy == .never)
            #expect(read.nextUpdateTime == original.nextUpdateTime)
        }
    }

    @Test("Loading source data keeps user-edited fields unless overridden, and never erases a known viewer with unknown")
    func editedKeysRespected() throws {
        try withContractStore { store in
            let object = store.context.book(sampleManga().identifier).store(sampleManga())
            object.title = "My Title"
            object.cover = "file://my-cover.png"
            object.editedKeys = EditedKeys([.title, .cover]).rawValue
            object.chapterFlags = 3
            object.langFilter = "en"
            object.scanlatorFilter = ["Group"]
            var update = sampleManga()
            update.title = "Source Title"
            update.cover = "https://images.example/new.jpg"
            update.description = "New description"
            update.viewer = .unknown
            object.take(update)
            #expect(object.title == "My Title")
            #expect(object.cover == "file://my-cover.png")
            #expect(object.desc == "New description")
            #expect(object.viewer == 1, "An unknown viewer in a partial response keeps the stored one")
            #expect(object.chapterFlags == 3)
            #expect(object.langFilter == "en")
            #expect(object.scanlatorFilter == ["Group"])
            object.take(update, all: true)
            #expect(object.title == "Source Title")
            #expect(object.cover == "https://images.example/new.jpg")
            #expect(object.viewer == 0)
            #expect(object.editedKeys == EditedKeys([.title, .cover]).rawValue, "Override does not clear the edited keys")
        }
    }

    @Test("A book that is stored already keeps its row as it is")
    func getOrCreate() throws {
        try withContractStore { store in
            let first = store.context.book(series("series-1")).store(sampleManga())
            first.title = "Stored"
            let second = try #require(store.context.book(series("series-1")).row)
            store.context.book(series("series-1")).shelve(sampleManga(), with: [])
            #expect(first.objectID == second.objectID)
            #expect(second.title == "Stored")
            #expect(store.context.all(SeriesRow.self).count == 1)
        }
    }

    @Test("Reading mode and chapter filters read from the series row, with defaults when it is missing")
    func readingModeAndFilters() throws {
        try withContractStore { store in
            let object = store.series(series("a"))
            object.viewer = 4
            object.chapterFlags = 5
            object.langFilter = "ja"
            object.scanlatorFilter = ["One", "Two"]
            let filters = store.context.book(series("a")).view
            #expect(filters.order == ChapterOrder(.date, isAscending: true))
            #expect(filters.language == "ja")
            #expect(filters.groups == ["One", "Two"])
            let missing = store.context.book(series("missing")).view
            #expect(missing.order == ChapterOrder())
            #expect(missing.language == nil)
            #expect(missing.groups.isEmpty)
        }
    }

    @Test("The derived chapterCount counts a series' chapters once saved")
    func derivedChapterCount() throws {
        try withContractStore { store in
            let object = store.series(series("a"))
            store.chapter(chapterId("a", "1"), series: object)
            store.chapter(chapterId("a", "2"), series: object)
            try store.save()
            let fresh = try #require(store.freshContext().book(series("a")).row)
            #expect(fresh.value(forKey: "chapterCount") as? Int == 2)
        }
    }

    @Test("Main-context helpers read series from the view context", .sharedStore)
    func mainContextSeriesHelpers() throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let id = scope.series("main")
        scope.write { context in
            let object = SeriesRow(context: context)
            object.sourceId = id.sourceKey
            object.id = id.mangaKey
            object.viewer = 3
        }
        #expect(manager.onScreen.book(id).isStored)
        #expect(manager.onScreen.book(id).row?.viewer == 3)
        #expect(manager.onScreen.book(id).row?.viewer == 3)
        #expect(!manager.onScreen.book(scope.series("missing")).isStored)
    }

    @Test("A new library entry stamps its dates on insert; lastUpdated is five seconds earlier")
    func libraryInsertDefaults() throws {
        try withContractStore { store in
            let before = Date.now
            let library = ShelfRow(context: store.context)
            let after = Date.now
            #expect(library.dateAdded >= before && library.dateAdded <= after)
            #expect(library.lastOpened == library.dateAdded)
            #expect(library.lastRead == library.dateAdded)
            #expect(abs(library.lastOpened.timeIntervalSince(library.lastUpdated) - 5) < 0.001)
            #expect(library.lastUpdatedChapters == library.lastUpdated)
            #expect(library.lastChapter == nil)
            #expect(library.manga == nil)
        }
    }

    @Test("addToLibrary creates the series, a library entry and the chapters in order, without saving")
    func addToLibrary() throws {
        try withContractStore { store in
            let chapters = [
                HonbakoKit.Chapter(key: "c2", chapterNumber: 2, language: "en", dateUploaded: Date(timeIntervalSince1970: 2_000)),
                HonbakoKit.Chapter(key: "c1", chapterNumber: 1, language: "en", dateUploaded: Date(timeIntervalSince1970: 3_000)),
                HonbakoKit.Chapter(key: "c0", chapterNumber: 0, language: "en")
            ]
            store.context.book(sampleManga().identifier).shelve(sampleManga(), with: chapters)
            let library = try #require(store.context.book(series("series-1")).place)
            #expect(library.manga?.title == "Sample Series")
            #expect(library.lastChapter == Date(timeIntervalSince1970: 3_000), "lastChapter is the newest upload date")
            let stored = store.context.book(series("series-1")).chapters
            #expect(stored.map(\.id) == ["c2", "c1", "c0"])
            #expect(stored.map(\.sourceOrder) == [0, 1, 2])
            #expect(store.context.book(series("series-1")).isOnShelf)
            #expect(store.storedCount("LibraryManga") == 0)
        }
    }

    @Test("addToLibrary keeps an existing series row as it is")
    func addToLibraryReusesSeries() throws {
        try withContractStore { store in
            let existing = store.series(series("series-1"), title: "Kept Title")
            store.context.book(sampleManga().identifier).shelve(sampleManga(), with: [])
            #expect(store.context.all(SeriesRow.self).count == 1)
            #expect(existing.title == "Kept Title")
            #expect(existing.libraryObject?.lastChapter == nil)
        }
    }

    @Test("Adding a series twice keeps its one library entry and that entry's categories")
    func addToLibraryTwice() throws {
        try withContractStore { store in
            store.context.book(sampleManga().identifier).shelve(sampleManga(), with: [])
            let first = try #require(store.context.book(series("series-1")).place)
            let category = store.category("Favourites", sort: 0)
            first.add(category)
            store.context.book(sampleManga().identifier).shelve(sampleManga(), with: [])
            try store.save()
            #expect(store.storedCount("LibraryManga") == 1, "No orphaned entry is left behind")
            #expect(first.manga != nil)
            #expect(store.context.shelf.count == 1)
            let current = try #require(store.context.book(series("series-1")).place)
            #expect(current.objectID == first.objectID)
            #expect(current.tagNames == ["Favourites"])
            #expect(first.categories?.count == 1)
        }
    }

    @Test("The shelf holds what was put on it, and a book finds its own place")
    func libraryQueries() throws {
        try withContractStore { store in
            let a = store.series(series("a"), inLibrary: true)
            store.series(series("b"), inLibrary: true)
            store.series(StoreContract.series("other", "c"), inLibrary: true)
            store.series(series("not-saved"))
            let orphan = ShelfRow(context: store.context)
            let category = store.category("Reading", sort: 0)
            a.libraryObject?.add(category)
            #expect(Set(store.context.shelf.compactMap { $0.manga?.id }) == ["a", "b", "c"])
            #expect(store.context.shelf.count == 3)
            #expect(store.context.shelf.filter { $0.tagNames == ["Reading"] }.compactMap { $0.manga?.id } == ["a"])
            #expect(store.context.book(series("b")).place?.manga?.id == "b")
            #expect(store.context.book(series("not-saved")).place == nil)
            #expect(store.context.book(series("a")).isOnShelf)
            #expect(!store.context.book(series("not-saved")).isOnShelf)
            #expect(orphan.manga == nil)
        }
    }

    @Test("removeFromLibrary deletes series, library entries, chapters and tracks, and keeps history and sessions")
    func removeFromLibrary() throws {
        try withContractStore { store in
            let a = store.series(series("a"), inLibrary: true)
            let a1 = store.chapter(chapterId("a", "1"), series: a)
            store.chapter(chapterId("a", "2"), series: a)
            store.context.book(series("a")).announce(a1)
            let history = store.history(chapterId("a", "1"), chapter: a1)
            store.session(start: .now, end: .now, pages: 3, history: history)
            store.context.book(series("a")).link("t-a", to: "tracker", title: nil)

            let local = store.series(series("local"), inLibrary: true)
            let folder = FileRow(context: store.context)
            local.fileInfo = folder
            let localFile = store.chapter(chapterId("local", "file"), series: local)
            let file = FileRow(context: store.context)
            localFile.fileInfo = file
            store.chapter(chapterId("local", "remote"), series: local)

            let b = store.series(series("b"), inLibrary: true)
            store.chapter(chapterId("b", "1"), series: b)
            store.context.book(series("b")).link("t-b", to: "tracker", title: nil)
            try store.save()

            store.context.takeOffShelf([series("a"), series("local")])
            try store.save()

            #expect(store.context.book(series("a")).row == nil)
            #expect(store.context.book(series("local")).row != nil, "Local-file series stay")
            #expect(!store.context.book(series("local")).isOnShelf)
            #expect(store.context.book(series("b")).isOnShelf)
            #expect(Set(store.context.all(ChapterRow.self).map(\.id)) == ["file", "1"])
            #expect(store.context.book(series("b")).chapters.count == 1)
            #expect(store.storedCount("MangaUpdate") == 0, "Updates go with their chapter")
            #expect(store.storedCount("History") == 1)
            #expect(store.storedCount("ReadingSession") == 1)
            #expect(store.context.all(LinkRow.self).map(\.id) == ["t-b"])
            #expect(store.storedCount("LibraryManga") == 1)
        }
    }

    @Test("removeFromLibrary handles more ids than one predicate batch")
    func removeFromLibraryBatches() throws {
        try withContractStore { store in
            let ids = (0..<230).map { series("bulk-\($0)") }
            for id in ids {
                let object = store.series(id, inLibrary: true)
                store.chapter(.init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: "1"), series: object)
            }
            store.series(series("kept"), inLibrary: true)
            try store.save()
            store.context.takeOffShelf(ids)
            try store.save()
            #expect(store.storedCount("Manga") == 1)
            #expect(store.storedCount("LibraryManga") == 1)
            #expect(store.storedCount("Chapter") == 0)
            store.context.takeOffShelf([])
            #expect(!store.context.hasChanges)
        }
    }

    @Test("setRead stamps lastRead on the library entry and does nothing outside the library")
    func setRead() throws {
        try withContractStore { store in
            let object = store.series(series("a"), inLibrary: true)
            store.series(series("b"))
            let date = Date(timeIntervalSince1970: 1_750_000_000)
            store.context.book(series("a")).wasRead(on: date)
            #expect(object.libraryObject?.lastRead == date)
            let before = Date.now
            store.context.book(series("a")).wasRead()
            #expect((object.libraryObject?.lastRead ?? .distantPast) >= before)
            store.context.book(series("b")).wasRead()
            #expect(store.count("LibraryManga") == 1)
        }
    }
}
