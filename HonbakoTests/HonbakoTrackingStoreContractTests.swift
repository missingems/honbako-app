@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoTrackingStoreContractTests {
    private let manager = LibraryDatabase.shared
    private let source = "contract-source"

    private func series(_ key: String = "s") -> MangaIdentifier { StoreContract.series(source, key) }
    private func chapterId(_ key: String, series: String = "s") -> ChapterIdentifier { StoreContract.chapter(source, series, key) }

    @Test("addTrackerLink stores the tracker link as given, without saving or deduplicating")
    func addTrackerLink() throws {
        try withContractStore { store in
            store.context.book(series()).link("\(source)|42", to: "komga", title: "Tracked")
            let track = try #require(store.context.book(series()).link(to: "komga"))
            #expect(track.id == "\(source)|42")
            #expect(track.trackerId == "komga")
            #expect(track.sourceId == source)
            #expect(track.mangaId == "s")
            #expect(track.title == "Tracked")
            #expect(track.chapterOffset == 0)
            store.context.book(series()).link("\(source)|42", to: "komga", title: nil)
            #expect(store.context.all(LinkRow.self).count == 2)
            #expect(store.storedCount("Track") == 0, "Nothing is saved")
        }
    }

    @Test("Track queries filter by series, by tracker, or both")
    func trackQueries() throws {
        try withContractStore { store in
            store.context.book(series("a")).link("1", to: "anilist", title: nil)
            store.context.book(series("a")).link("2", to: "komga", title: nil)
            store.context.book(series("b")).link("3", to: "komga", title: nil)
            store.context.book(StoreContract.series("other", "a")).link("4", to: "komga", title: nil)
            #expect(Set(store.context.book(series("a")).links.compactMap(\.id)) == ["1", "2"])
            #expect(Set(store.context.all(LinkRow.self, NSPredicate(format: "trackerId == %@", "komga")).compactMap(\.id)) == ["2", "3", "4"])
            #expect(!store.context.book(series("b")).links.isEmpty)
            #expect(store.context.book(series("c")).links.isEmpty)
            #expect(store.context.book(series("a")).link(to: "anilist") != nil)
            #expect(store.context.book(series("b")).link(to: "anilist") == nil)
        }
    }

    @Test("The main-context hasTrack reads the shared store", .sharedStore)
    func mainContextHasTrack() throws {
        let scope = try SharedStoreScope()
        defer { scope.cleanUp() }
        let id = scope.series("tracked")
        scope.write { context in
            context.book(id).link("\(id.sourceKey)|1", to: "contract", title: nil)
        }
        #expect(!manager.onScreen.book(id).links.isEmpty)
        #expect(manager.onScreen.book(scope.series("untracked")).links.isEmpty)
    }

    @Test("createMangaUpdate records an unviewed update for a chapter once")
    func createMangaUpdate() throws {
        try withContractStore { store in
            let chapter = store.chapter(chapterId("1"))
            let before = Date.now
            store.context.book(series()).announce(chapter)
            store.context.book(series()).announce(chapter)
            let updates = store.context.all(NewChapterRow.self)
            #expect(updates.count == 1)
            let update = try #require(updates.first)
            #expect(update.sourceId == source)
            #expect(update.mangaId == "s")
            #expect(update.chapterId == "1")
            #expect(!update.viewed)
            #expect((update.date ?? .distantPast) >= before)
            #expect(update.chapter == chapter)
            #expect(chapter.mangaUpdate == update)
            #expect(update.identifier == chapterId("1"))
            #expect(store.storedCount("MangaUpdate") == 0, "Nothing is saved")
        }
    }

    @Test("Updates are matched by source, series and chapter key, not by the chapter row")
    func updateIdentity() throws {
        try withContractStore { store in
            let chapter = store.chapter(chapterId("1"))
            store.context.book(series("elsewhere")).announce(chapter)
            store.context.book(series()).announce(chapter)
            let updates = store.context.all(NewChapterRow.self)
            #expect(updates.count == 2, "The series id given wins over the chapter's own")
            #expect(Set(updates.map(\.mangaId)) == ["elsewhere", "s"])
        }
    }

    @Test("A saved source has one row in the store that stays on this device")
    func savedSources() throws {
        try withContractStore { store in
            let key = StoreContract.uniqueKey("komga.contract")
            var saved = SavedSource(kind: .komga, key: key, name: "Contract", address: "https://books.example/komga")
            saved.keep(in: store.context)
            #expect(store.storedCount("Source") == 0, "Nothing is saved")
            try store.save()
            let row = try #require(SavedSource.row(key, in: store.context))
            #expect(row.objectID.persistentStore?.configurationName == "Local")
            #expect(row.objectID.persistentStore?.url?.lastPathComponent == "Local.sqlite")
            #expect(row.apiVersion == "0.7" && row.listing == 0 && row.path == nil)
            #expect(row.customSource as? Data == saved.bytes)

            saved.name = "Again"
            saved.keep(in: store.context)
            #expect(SavedSource.all(in: store.context) == [saved], "The row there is is changed")
            #expect(SavedSource.row("missing", in: store.context) == nil)
        }
    }

    @Test("Rows nothing can be read from are passed over, and a second row for a source goes")
    func strayRows() throws {
        try withContractStore { store in
            let saved = SavedSource(kind: .kavita, key: "kavita.twice", name: "Twice", address: "https://books.example")
            for bytes in [saved.bytes, saved.bytes, Data([0]), Data([5]), nil] {
                let row = SourceRow(context: store.context)
                (row.id, row.path, row.customSource) = ("kavita.twice", "Sources/untrusted", bytes.map { $0 as NSData })
            }
            #expect(SavedSource.all(in: store.context) == [saved])
            let left = try store.context.count(for: NSFetchRequest<SourceRow>(entityName: "Source"))
            #expect(left == 4)
        }
    }

    @Test("A new Source row defaults to the old package API version until it is loaded from a source")
    func sourceDefaults() throws {
        try withContractStore { store in
            let object = SourceRow(context: store.context)
            #expect(object.apiVersion == "0.6")
            #expect(object.id == "")
            #expect(object.listing == 0)
        }
    }

    @Test("Deleting a chapter deletes its update")
    func updateCleanup() throws {
        try withContractStore { store in
            let first = store.chapter(chapterId("1"))
            let second = store.chapter(chapterId("2"))
            store.context.book(series()).announce(first)
            store.context.book(series()).announce(second)
            try store.save()
            store.context.delete(first)
            try store.save()
            #expect(store.storedCount("MangaUpdate") == 1)
            #expect(store.storedCount("Chapter") == 1)
        }
    }
}
