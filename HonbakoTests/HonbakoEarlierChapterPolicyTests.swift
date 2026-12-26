@testable import Honbako
import HonbakoKit
import CoreData
import Foundation
import Testing

struct HonbakoEarlierChapterPolicyTests {
    private func chapter(_ key: String, number: Float?, language: String? = "en") -> HonbakoKit.Chapter {
        var value = HonbakoKit.Chapter(key: key, chapterNumber: number)
        value.language = language
        return value
    }

    @Test("Earlier unread chapters follow the selected translation's source order, including specials and volume resets")
    func translationAndSourceOrder() {
        let newest = chapter("v2-1", number: 1)
        let selected = chapter("selected", number: 30)
        let special = chapter("special", number: nil)
        let old = chapter("old", number: 28)
        let translated = chapter("es-old", number: 28, language: "es")
        let result = HonbakoEarlierChapterPolicy.unreadBefore(selected,
            in: [newest, selected, translated, special, old], completedKeys: ["old"])
        #expect(result.map(\.key) == ["special"])
        #expect(HonbakoEarlierChapterPolicy.unreadBefore(newest,
            in: [newest, selected, special, old], completedKeys: []).map(\.key) == ["old", "special", "selected"])
    }

    @Test("A missing selected chapter never marks unrelated chapters; completed entries and duplicate keys stay excluded")
    func missingAndDuplicates() {
        let selected = chapter("selected", number: 3)
        let one = chapter("one", number: 1)
        #expect(HonbakoEarlierChapterPolicy.unreadBefore(selected, in: [one], completedKeys: []).isEmpty)
        #expect(HonbakoEarlierChapterPolicy.unreadBefore(selected,
            in: [selected, one, one], completedKeys: []).map(\.key) == ["one"])
        #expect(HonbakoEarlierChapterPolicy.unreadBefore(selected,
            in: [selected, one], completedKeys: ["one"]).isEmpty)
    }

    @Test("Keep Unread holds for the series and translation, survives later chapters, and Mark as Read lifts it")
    func keepUnreadIsRemembered() throws {
        let defaults = try #require(UserDefaults(suiteName: "HonbakoEarlierChapterKeepUnread-\(UUID().uuidString)"))
        let series = MangaIdentifier(sourceKey: "test", mangaKey: "keep-unread")
        let other = MangaIdentifier(sourceKey: "test", mangaKey: "other")
        #expect(!HonbakoEarlierChapterMarking.keepsUnread(manga: series, language: "en", defaults: defaults))
        HonbakoEarlierChapterMarking.setKeepsUnread(true, manga: series, language: "en", defaults: defaults)
        #expect(HonbakoEarlierChapterMarking.keepsUnread(manga: series, language: "en", defaults: defaults),
                "Finishing chapter 30, then 31, both see the choice")
        #expect(!HonbakoEarlierChapterMarking.keepsUnread(manga: series, language: "es", defaults: defaults))
        #expect(!HonbakoEarlierChapterMarking.keepsUnread(manga: other, language: "en", defaults: defaults))
        HonbakoEarlierChapterMarking.setKeepsUnread(false, manga: series, language: "en", defaults: defaults)
        #expect(!HonbakoEarlierChapterMarking.keepsUnread(manga: series, language: "en", defaults: defaults))
    }
}

@Suite(.serialized)
struct HonbakoEarlierChapterMarkingTests {
    @Test("Finishing a chapter marks earlier unread chapters in its translation as read, older than the finished one")
    func finishingMarksEarlierChapters() async throws {
        let manga = MangaIdentifier(sourceKey: "earlier-marking-test", mangaKey: UUID().uuidString)
        func chapter(_ key: String, _ number: Float, _ language: String = "en") -> HonbakoKit.Chapter {
            var value = HonbakoKit.Chapter(key: key, chapterNumber: number)
            value.language = language
            return value
        }
        let chapters = [chapter("c4", 4), chapter("c3", 3), chapter("es-c2", 2, "es"), chapter("c2", 2), chapter("c1", 1)]
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        await ReadingRecord.finish([.init(sourceKey: manga.sourceKey, mangaKey: manga.mangaKey, chapterKey: "c1")], on: date.addingTimeInterval(-60))
        await HonbakoEarlierChapterMarking.markEarlier(than: chapters[1], in: chapters, mangaId: manga, date: date)
        let history = await LibraryDatabase.shared.container.offMain { context in
            Dictionary(uniqueKeysWithValues: context.book(manga).bookmarks
                .filter(\.completed).map { ($0.chapterId, $0.dateRead) })
        }
        #expect(Set(history.keys) == ["c1", "c2"], "Only earlier chapters in the same translation; c3 itself and c4 stay as they were")
        #expect(history["c2"] == date)
        #expect(history["c1"] == date.addingTimeInterval(-60), "An already-read chapter keeps its own date")
        await LibraryDatabase.shared.container.offMain { context in
            context.book(manga).bookmarks.forEach(context.delete)
            try? context.save()
        }
    }
}
