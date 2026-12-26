@testable import Honbako
import HonbakoKit
import CoreData
import Foundation
import Testing

@MainActor
struct HonbakoTranslatedMetadataTests {
    @Test("A source-language refresh keeps other translations but removes stale chapters in represented languages")
    func partialLanguageRefresh() {
        let existing = [chapter("en-old", "en"), chapter("ja-saved", "ja"), chapter("unknown", nil)]
        let incoming = [chapter("en-new", "en")]
        let kept = HonbakoChapterLanguage.retainingOtherLanguages(existing: existing, fetched: incoming)
        #expect(Set(kept.map(\.key)) == ["en-new", "ja-saved"])
        let allLanguages = incoming + [chapter("ja-new", "ja")]
        let replaced = HonbakoChapterLanguage.retainingOtherLanguages(existing: existing, fetched: allLanguages)
        #expect(Set(replaced.map(\.key)) == ["en-new", "ja-new"])
    }

    @Test("Unknown source languages cannot remove a specifically cached translation")
    func unlabeledResponse() {
        let kept = HonbakoChapterLanguage.retainingOtherLanguages(existing: [chapter("ja", "ja")],
                                                               fetched: [chapter("unknown", nil)])
        #expect(Set(kept.map(\.key)) == ["ja", "unknown"])
    }

    @Test("A partial language update preserves the exact source order of specials and volume resets")
    func sourceOrderIsAuthoritative() {
        let incoming: [HonbakoKit.Chapter] = [
            .init(key: "volume-2-ch1", volumeNumber: 2, chapterNumber: 1, language: "en"),
            .init(key: "volume-1-ch9", volumeNumber: 1, chapterNumber: 9, language: "en"),
            .init(key: "volume-1-ch8", volumeNumber: 1, chapterNumber: 8, language: "en")
        ]
        let merged = HonbakoChapterLanguage.retainingOtherLanguages(existing: [chapter("ja-saved", "ja")], fetched: incoming)
        #expect(HonbakoChapterLanguage.filter(merged, language: "en").map(\.key) == incoming.map(\.key))
    }

    @Test("Applying a default-language update retains the translated chapter object and its history link")
    func persistentTranslationSurvives() throws {
        let context = try makeContext()
        let manager = LibraryDatabase.shared
        let manga = HonbakoKit.Manga(sourceKey: "translation-test", key: "title", title: "Title", viewer: .webtoon)
        context.book(manga.identifier).store(manga)
        context.book(manga.identifier).keepChapters([chapter("en-old", "en"), chapter("ja-bookmark", "ja")])
        let identifier = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: "ja-bookmark")
        let japanese = try #require(context.chapter(identifier))
        let history = BookmarkRow(context: context)
        history.sourceId = manga.sourceKey
        history.mangaId = manga.key
        history.chapterId = "ja-bookmark"
        history.progress = 7
        history.dateRead = .now
        japanese.history = history
        try context.save()
        let savedID = japanese.objectID

        context.book(manga.identifier).keepChapters([chapter("en-new", "en")])
        try context.save()
        let retained = try #require(context.chapter(identifier))
        #expect(retained.objectID == savedID)
        #expect(retained.history?.progress == 7)
        #expect(retained.history?.chapterId == "ja-bookmark")
        #expect(Set(context.book(manga.identifier).chapters.map(\.id)) == ["en-new", "ja-bookmark"])
    }

    @Test("Partial metadata cannot erase a stored vertical reader mode")
    func viewerHintSurvives() throws {
        let context = try makeContext()
        let original = HonbakoKit.Manga(sourceKey: "viewer-test", key: "title", title: "Title", viewer: .webtoon)
        let object = context.book(original.identifier).store(original)
        let partial = HonbakoKit.Manga(sourceKey: original.sourceKey, key: original.key, title: "Updated")
        object.take(partial)
        #expect(object.book().viewer == .webtoon)
        #expect(HonbakoMangaMetadata.merging(original, with: partial).viewer == .webtoon)
        object.take(partial, all: true)
        #expect(object.book().viewer == .unknown)
    }

    private func chapter(_ key: String, _ language: String?) -> HonbakoKit.Chapter {
        .init(key: key, chapterNumber: 1, language: language)
    }

    private func makeContext() throws -> NSManagedObjectContext {
        let model = try #require(NSManagedObjectModel.mergedModel(from: [Bundle(for: LibraryDatabase.self)]))
        let testModel = model.copy() as! NSManagedObjectModel
        for entity in testModel.entities {
            entity.properties = entity.properties.filter { !($0 is NSDerivedAttributeDescription) }
        }
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: testModel)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        return context
    }
}
