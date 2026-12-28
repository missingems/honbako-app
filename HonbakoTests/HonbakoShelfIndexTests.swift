@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoShelfIndexTests {
    private static let day = Date(timeIntervalSince1970: 1_700_000_000)

    private func index(_ store: ContractStore) -> HonbakoShelfIndex {
        HonbakoShelfIndex(coordinator: store.container.persistentStoreCoordinator)
    }

    @Test("Unread and read counts, dates, language, volumes, formats and labels come out as before")
    func wholeLibrary() throws {
        try withContractStore { store in
            let tag = store.category("Later", sort: 0)
            store.category("Group", sort: 1, group: true)
            let web = StoreContract.series("web.en", "a")
            let webRow = store.series(web, title: "Web", inLibrary: true)
            webRow.status = 2
            webRow.libraryObject?.add(tag)
            let first = store.chapter(StoreContract.chapter("web.en", "a", "1a"), number: 1, scanlator: "A", series: webRow)
            store.chapter(StoreContract.chapter("web.en", "a", "1b"), number: 1, scanlator: "B", series: webRow).dateUploaded = Self.day
            store.chapter(StoreContract.chapter("web.en", "a", "2"), number: 2, series: webRow).dateUploaded = Self.day.addingTimeInterval(60)
            store.chapter(StoreContract.chapter("web.en", "a", "3"), number: 3, locked: true, series: webRow)
            store.chapter(StoreContract.chapter("web.en", "a", "2fr"), number: 2, lang: "fr", series: webRow)
            store.history(first.identifier, completed: true, date: Self.day, chapter: first)
            let local = StoreContract.series(FilesSource.key, "b")
            let localRow = store.series(local, title: "Local", inLibrary: true)
            for (number, ending) in [(Float(1), "cbz"), (2, "epub")] {
                let volume = store.chapter(StoreContract.chapter(local.sourceKey, "b", "v\(ending)"), volume: number, series: localRow)
                let file = FileRow(context: store.context)
                file.path = "Local/b/\(ending).\(ending)"
                volume.fileInfo = file
                if number == 2 { store.history(volume.identifier, progress: 4, total: 10, date: Self.day.addingTimeInterval(5), chapter: volume) }
            }
            let read = store.series(StoreContract.series("web.en", "read"), title: "Read")
            store.history(StoreContract.chapter("web.en", "read", "9"), progress: 3, date: Self.day, chapter: nil)
            store.chapter(StoreContract.chapter("web.en", "read", "9"), number: 9, series: read)
            store.history(StoreContract.chapter("web.en", "gone", "1"), progress: 3, date: Self.day)
            try store.save()

            let library = try index(store).read(in: store.freshContext())
            let books = Dictionary(uniqueKeysWithValues: library.saved.map { ($0.manga.key, $0) })
            #expect(library.saved.map(\.manga.key) == ["b", "a"], "The book read last comes first")
            #expect(library.userTags == ["Later"])
            let shelfWeb = try #require(books["a"])
            #expect(shelfWeb.volumeCount == 3)
            #expect(shelfWeb.unreadChapterCount == 1)
            #expect(shelfWeb.readChapterCount == 1)
            #expect(shelfWeb.latestUnreadChapterDate == Self.day.addingTimeInterval(60))
            #expect(shelfWeb.finishedReadingAt == nil)
            #expect(shelfWeb.userTags == ["Later"])
            #expect(shelfWeb.formats == [.online])
            let shelfLocal = try #require(books["b"])
            #expect(shelfLocal.formats == [.cbz, .epub])
            #expect(shelfLocal.volumeCount == 2)
            #expect(shelfLocal.lastReadPage == 4)
            #expect(shelfLocal.progress == 0.4)
            #expect(shelfLocal.lastReadChapter?.volumeNumber == 2)
            #expect(library.recent.map(\.manga.key) == ["read"])
            #expect(library.recent.first?.lastReadChapter?.key == "9", "A bookmark that lost its link still finds its chapter")
            #expect(library.recent.first?.isInLibrary == false)

            try expectSameAsEveryRow(library, store)
        }
    }

    @Test("The shelf counts a server's chapters as chapters and its volumes as volumes")
    func chaptersOrVolumes() throws {
        try withContractStore { store in
            for (key, name) in [("c", "Chapter"), ("v", "Volume")] {
                let row = store.series(StoreContract.series("komga.home", key), title: key, inLibrary: true)
                for number in 1...3 {
                    store.chapter(StoreContract.chapter("komga.home", key, "\(key)\(number)"), volume: Float(number), series: row).title = "\(name) \(number)"
                }
            }
            try store.save()
            let library = try index(store).read(in: store.freshContext())
            let lines = Dictionary(uniqueKeysWithValues: library.saved.map { ($0.manga.key, $0.publicationSummary) })
            #expect(lines == ["c": "3 chapters", "v": "3 volumes"])
            #expect(library.saved.filter(\.opensVolumes).map(\.manga.key) == ["v"], "Chapters open straight into the reader")
            try expectSameAsEveryRow(library, store)
        }
    }

    @Test("Files named with a volume and a chapter are chapters, and the volumes' own files are volumes")
    func namedFiles() throws {
        try withContractStore { store in
            for (key, name) in [("c", "Blue Harbor v01 c00"), ("v", "Lanterns v0")] {
                let row = store.series(StoreContract.series(FilesSource.key, key), title: key, inLibrary: true)
                for number in 1...3 {
                    let chapter = store.chapter(StoreContract.chapter(FilesSource.key, key, "\(key)\(number)"),
                                                number: Float(number), volume: key == "c" ? 1 : Float(number), series: row)
                    let file = FileRow(context: store.context)
                    file.path = "Local/v01 c001/\(name)\(number).cbz"
                    chapter.fileInfo = file
                }
            }
            try store.save()
            let library = try index(store).read(in: store.freshContext())
            #expect(Dictionary(uniqueKeysWithValues: library.saved.map { ($0.manga.key, $0.publicationSummary) }) == ["c": "3 chapters", "v": "3 volumes"])
            #expect(library.saved.filter(\.opensVolumes).map(\.manga.key) == ["v"])
        }
    }

    @Test("After any change, what is kept between reads gives the same shelf as reading every row")
    func keptReadsStayTrue() throws {
        try withContractStore { store in
            let index = index(store)
            var random = Seeded(state: 20_261_223)
            let manager = store.manager
            for step in 0..<220 {
                let source = ["web.en", "komga.home", FilesSource.key].randomElement(using: &random)!
                let id = StoreContract.series(source, "m\(Int.random(in: 0..<9, using: &random))")
                let action = Int.random(in: 0..<14, using: &random)
                let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
                context.persistentStoreCoordinator = store.container.persistentStoreCoordinator
                context.mergePolicy = LibraryDatabase.bothChanges
                change(id, action: action, step: step, manager: manager, context: context, random: &random)
                if context.hasChanges { try context.save() }
                try expectSameAsEveryRow(index.read(in: store.freshContext()), store, "step \(step), change \(action)")
            }
        }
    }

    private func change(_ id: MangaIdentifier, action: Int, step: Int, manager: LibraryDatabase,
                        context: NSManagedObjectContext, random: inout Seeded) {
        let date = Self.day.addingTimeInterval(Double(Int.random(in: 0..<12, using: &random)) * 100)
        let series = context.book(id).row
        let rows = context.book(id).chapters
        switch action {
        case 0, 1, 2:
            context.book(id).shelve(manga(id, random: &random), with: chapters(random: &random))
        case 3: context.takeOffShelf([id])
        case 4: context.book(id).keepChapters(chapters(random: &random))
        case 5: series?.langFilter = [nil, "en", "es-LA", "fr"].randomElement(using: &random)!
        case 6: series?.scanlatorFilter = [nil, [], ["A"], ["B", ""]].randomElement(using: &random)!
        case 7: series?.status = Int16.random(in: 0...3, using: &random)
        case 8: context.finish(rows.map(\.identifier), on: date)
        case 9:
            let key = "c\(Int.random(in: 0..<10, using: &random))"
            context.openBookmark(StoreContract.chapter(id.sourceKey, id.mangaKey, key))
                .move(to: Int.random(in: 0..<9, using: &random), of: 10, isFinished: Bool.random(using: &random), on: date)
        case 10:
            for row in context.book(id).bookmarks where Bool.random(using: &random) { context.delete(row) }
        case 11:
            if let row = rows.randomElement(using: &random) {
                if let file = row.fileInfo { context.delete(file) } else {
                    let file = FileRow(context: context)
                    file.path = "Local/x/\(step).\(["cbz", "epub", "zip"].randomElement(using: &random)!)"
                    row.fileInfo = file
                }
            }
        case 12: context.setTag("Tag \(step % 3)", to: Bool.random(using: &random), on: [id])
        default: if series == nil { _ = context.book(id).store(manga(id, random: &random)) }
        }
    }

    @Test("Rows another device changed are read again by their IDs, and a missing one makes every series count")
    func importedRows() throws {
        try withContractStore { store in
            let id = StoreContract.series("web.en", "a")
            let row = store.series(id, inLibrary: true)
            let chapter = store.chapter(StoreContract.chapter("web.en", "a", "1"), number: 1, series: row)
            try store.save()
            let deaf = HonbakoShelfIndex(coordinator: NSPersistentStoreCoordinator(managedObjectModel: try #require(StoreContract.model)))
            #expect(try deaf.read(in: store.freshContext()).saved.first?.unreadChapterCount == 1)
            let bookmark = store.history(chapter.identifier, completed: true, chapter: chapter)
            try store.save()
            #expect(try deaf.read(in: store.freshContext()).saved.first?.unreadChapterCount == 1)
            deaf.noteImported([bookmark.objectID], context: store.freshContext())
            #expect(try deaf.read(in: store.freshContext()).saved.first?.unreadChapterCount == 0)

            let gone = bookmark.objectID
            store.context.delete(bookmark)
            try store.save()
            deaf.noteImported([gone], context: store.freshContext())
            #expect(try deaf.read(in: store.freshContext()).saved.first?.unreadChapterCount == 1)
        }
    }

    @Test("Every change to the library, made here or on another device, deletes the shelf kept for the next launch")
    func changesDeleteTheKeptShelf() throws {
        try withContractStore { store in
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let kept = HonbakoLastShelf(file: folder.appendingPathComponent("shelf.json"), edition: "1")
            let index = HonbakoShelfIndex(coordinator: store.container.persistentStoreCoordinator, lastShelf: kept)
            func expectDeleted(by change: String, _ make: () throws -> Void) throws {
                kept.save(.init(saved: [], recent: [], userTags: [change]), readAt: kept.changeCount)
                #expect(kept.load() != nil, "\(change)")
                try make()
                #expect(kept.load() == nil, "\(change)")
            }

            let id = StoreContract.series("web.en", "a")
            let row = store.series(id, inLibrary: true)
            try expectDeleted(by: "a save") { try store.save() }
            try expectDeleted(by: "a tag") {
                store.category("Later", sort: 0)
                try store.save()
            }
            try expectDeleted(by: "a row from another device") { index.noteImported([row.objectID], context: store.freshContext()) }
            let gone = try #require(row.libraryObject).objectID
            store.context.delete(try #require(row.libraryObject))
            try store.save()
            try expectDeleted(by: "a row another device deleted") { index.noteImported([gone], context: store.freshContext()) }
            try expectDeleted(by: "a change that names no series") { index.forgetEverything() }
        }
    }

    private func expectSameAsEveryRow(_ library: HonbakoLibrarySnapshot, _ store: ContractStore, _ step: String = "",
                                      sourceLocation: SourceLocation = #_sourceLocation) throws {
        let expected = try everyRow(store.freshContext(), manager: store.manager)
        #expect(library.saved == expected.saved, "\(step)", sourceLocation: sourceLocation)
        #expect(library.userTags == expected.userTags, "\(step)", sourceLocation: sourceLocation)
        let saved = Set(expected.saved.map(\.id))
        #expect(Set(library.recent) == Set(expected.recent.filter { !saved.contains($0.id) }), "\(step)", sourceLocation: sourceLocation)
    }

    private func everyRow(_ context: NSManagedObjectContext, manager: LibraryDatabase) throws -> HonbakoLibrarySnapshot {
        var newest: [MangaIdentifier: BookmarkRow] = [:]
        for entry in context.all(BookmarkRow.self, by: "-dateRead", "completed", "-chapter.volume", "-chapter.chapter", "-self")
            where newest[entry.identifier.mangaIdentifier] == nil {
            newest[entry.identifier.mangaIdentifier] = entry
        }
        func bookmark(_ id: MangaIdentifier) -> (label: String?, page: String?, progress: Double?, chapter: HonbakoKit.Chapter?)? {
            guard let entry = newest[id] else { return nil }
            let chapter = (entry.chapter ?? context.chapter(entry.identifier))?.asGiven()
            let page = Int(entry.progress), total = Int(entry.total)
            let label: String? = chapter.flatMap { chapter in
                if HonbakoSeriesVolumes.keepsVolumes(sourceKey: id.sourceKey) { return HonbakoSeriesVolumes.title(for: chapter) }
                if let number = chapter.chapterNumber { return String(localized: "Chapter \(String(format: "%g", Double(number)))") }
                if let title = chapter.title, !title.isEmpty { return title }
                return chapter.volumeNumber.map { String(localized: "Volume \(String(format: "%g", Double($0)))") }
            }
            if entry.completed { return (label, String(localized: "Completed"), 1, chapter) }
            guard page > 0 else { return (label, nil, nil, chapter) }
            return (label, total > 0 ? String(localized: "Page \(page) of \(total)") : String(localized: "Page \(page)"),
                    total > 0 ? min(1, Double(page) / Double(total)) : nil, chapter)
        }
        func book(_ manga: SeriesRow, shelf: HonbakoLibraryShelfSummary?, itemsAreChapters: Bool? = nil, formats: Set<HonbakoBookFormat>, tags: [String]) -> HonbakoBook {
            let entry = newest[manga.identifier], place = bookmark(manga.identifier)
            return HonbakoBook(manga: manga.book(), chapterLabel: place?.label, pageLabel: place?.page, progress: place?.progress,
                isInLibrary: shelf != nil, lastRead: entry?.dateRead,
                bookmark: entry.flatMap { HonbakoBookmarkSnapshot(chapterKey: $0.chapterId, page: Int($0.progress), completed: $0.completed) },
                resumeDeviceLabel: entry.flatMap { HonbakoReadingProvenance.deviceLabel(for: $0) },
                lastReadPage: entry.flatMap { $0.progress > 0 ? Int($0.progress) : nil },
                unreadChapterCount: shelf?.unreadCount ?? 0, readChapterCount: shelf?.readCount ?? 0,
                latestUnreadChapterDate: shelf?.latestUnreadDate, finishedReadingAt: shelf?.finishedAt,
                volumeCount: shelf?.itemCount ?? 0, itemsAreChapters: itemsAreChapters, formats: formats, lastReadChapter: place?.chapter, userTags: tags)
        }
        let entries = context.all(ShelfRow.self, NSPredicate(format: "manga != nil"))
        let saved = entries.compactMap { entry -> HonbakoBook? in
            guard let manga = entry.manga else { return nil }
            let rows = context.all(ChapterRow.self, .of(manga.identifier) && NSPredicate(format: "manga.libraryObject != nil"))
            let chapters = rows.map {
                HonbakoLibraryShelfSummary.Chapter(key: $0.id, number: $0.chapter?.doubleValue, volume: $0.volume?.doubleValue,
                    language: $0.lang, scanlator: $0.scanlator, locked: $0.locked, uploaded: $0.dateUploaded,
                    completedAt: $0.history?.completed == true ? $0.history?.dateRead : nil)
            }
            let shelf = HonbakoLibraryShelfSummary(status: manga.book().status, chapters: chapters,
                language: manga.langFilter ?? newest[manga.identifier]?.chapter?.lang, scanlators: manga.scanlatorFilter)
            let files = rows.compactMap { $0.fileInfo?.path }
            let areBooks = !files.isEmpty && files.allSatisfy { $0.hasSuffix(".epub") }
            let areChapters = HonbakoSeriesVolumes.areChapters(rows.map {
                var chapter = $0.asGiven()
                if !manga.sourceId.hasPrefix(KomgaSource.sourceKeyPrefix) { chapter.title = nil }
                return chapter
            }, sourceKey: manga.sourceId)
            return book(manga, shelf: shelf, itemsAreChapters: areChapters && !areBooks,
                        formats: HonbakoBookFormat.formats(sourceKey: manga.sourceId, fileNames: files),
                        tags: entry.tagNames)
        }.sorted {
            let lhs = $0.lastRead ?? .distantPast, rhs = $1.lastRead ?? .distantPast
            return lhs == rhs ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : lhs > rhs
        }
        let recent = newest.keys.compactMap { id in
            context.book(id).row.map { book($0, shelf: nil, formats: [], tags: []) }
        }
        return HonbakoLibrarySnapshot(saved: saved, recent: recent, userTags: context.tagNames)
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    private func manga(_ id: MangaIdentifier, random: inout Seeded) -> HonbakoKit.Manga {
        .init(sourceKey: id.sourceKey, key: id.mangaKey, title: "\(id.mangaKey) of \(id.sourceKey)", authors: ["Author"],
              status: [.ongoing, .completed].randomElement(using: &random)!)
    }

    private func chapters(random: inout Seeded) -> [HonbakoKit.Chapter] {
        (0..<Int.random(in: 0...8, using: &random)).map { number in
            .init(key: "c\(number)", volumeNumber: number % 4 == 0 ? 1 : nil,
                  chapterNumber: number % 5 == 4 ? nil : Float(number / 2) + 0.5, title: number % 3 == 0 ? nil : "Title \(number)",
                  language: ["en", "es-la", "es-419", "pt_BR", "", "multi"].randomElement(using: &random)!,
                  scanlators: [nil, ["A"], ["B"]].randomElement(using: &random)!,
                  locked: Int.random(in: 0..<6, using: &random) == 0,
                  dateUploaded: Bool.random(using: &random) ? Self.day.addingTimeInterval(Double(number) * 1000) : nil)
        }
    }
}
