@testable import Honbako
import CoreData
import HonbakoKit
import Foundation
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoRetiredGuidesTests {
    @Test("Guides from an earlier version leave the library; other books and the reading history stay")
    func removesOnlyGuides() async {
        let mine = HonbakoKit.Manga(sourceKey: "retired-guides-test", key: "mine", title: "Mine")
        let guides = ["first-chapter", "guide-find"].map {
            HonbakoKit.Manga(sourceKey: HonbakoRetiredGuides.sourceKey, key: $0, title: $0)
        }
        let read = HonbakoKit.Chapter(key: "en-first-chapter", language: "en")
        let storage = LibraryDatabase.shared
        await storage.container.offMain { context in
            for manga in guides + [mine] { context.book(manga.identifier).shelve(manga, with: [read]) }
            context.keep("test")
        }
        await ReadingRecord.finish([.init(sourceKey: guides[0].sourceKey, mangaKey: guides[0].key, chapterKey: read.key)])
        let after = await storage.container.offMain { context in
            HonbakoRetiredGuides.remove(context: context)
            HonbakoRetiredGuides.remove(context: context)
            return (guides.map { context.book($0.identifier).isStored },
                    context.book(mine.identifier).isOnShelf,
                    !context.book(guides[0].identifier).bookmarks.isEmpty)
        }
        #expect(after.0 == [false, false])
        #expect(after.1)
        #expect(after.2, "Reading days are counted from history")
        await storage.container.offMain { context in
            context.takeOffShelf([mine.identifier])
            context.book(guides[0].identifier).bookmarks.forEach(context.delete)
            context.keep("test")
        }
    }

    @Test("Loading the library takes a guide that came from iCloud off the shelf")
    func loadingRemovesGuides() async {
        let guide = HonbakoKit.Manga(sourceKey: HonbakoRetiredGuides.sourceKey, key: "guide-read", title: "Read Your Way")
        let storage = LibraryDatabase.shared
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in })
        await store.refresh()
        await storage.container.offMain { context in
            context.book(guide.identifier).shelve(guide, with: [])
            context.keep("test")
        }
        await store.refresh()
        #expect(!store.library.contains { $0.sourceKey == HonbakoRetiredGuides.sourceKey })
        let kept = await storage.container.offMain { $0.book(guide.identifier).isStored }
        #expect(!kept)
    }

    @Test("The guides' drawn pages are deleted and nothing else in the folder is")
    func removesFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["HonbakoTutorial/v4/en", "HonbakoGuides/v5/guide-find/en", "Kept"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        HonbakoRetiredGuides.removeFiles(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Kept"])
    }
}
