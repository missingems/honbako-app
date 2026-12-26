@testable import Honbako
import HonbakoKit
import Foundation
import Testing

struct HonbakoChapterLanguageTests {
    @Test("Resuming the exact chapter wins over another device's language preference")
    func resumedLanguage() {
        let english = chapter("en", language: "en")
        let japanese = chapter("ja", language: "ja")
        #expect(HonbakoChapterLanguage.activeLanguage(chapters: [english, japanese], currentChapter: japanese, preferred: "en") == "ja")
        #expect(HonbakoChapterLanguage.activeLanguage(chapters: [english], currentChapter: chapter("unknown", language: nil), preferred: "en") == nil)
    }

    @Test("Routes never mix languages or silently combine regional translations")
    func exactRoutes() {
        let chapters = [chapter("br", language: "pt-BR"), chapter("pt", language: "pt"),
                        chapter("en", language: "en"), chapter("unknown", language: nil)]
        #expect(HonbakoChapterLanguage.filter(chapters, language: "PT_br").map(\.key) == ["br"])
        #expect(HonbakoChapterLanguage.filter(chapters, language: "en").map(\.key) == ["en"])
        #expect(HonbakoChapterLanguage.filter(chapters, language: "ja").isEmpty)
        #expect(HonbakoChapterLanguage.filter(chapters, language: nil).count == chapters.count)
    }

    @Test("Fetched translations preserve the other language and update matching keys")
    func mergedChapters() {
        let old = [chapter("en2", number: 2, language: "en"), chapter("en1", number: 1, language: "en")]
        var updated = old[0]
        updated.title = "Updated"
        let merged = HonbakoChapterLanguage.merge(old, with: [chapter("ja2", number: 2, language: "ja"), updated])
        #expect(Set(merged.map(\.key)) == ["en2", "en1", "ja2"])
        #expect(merged.first(where: { $0.key == "en2" })?.title == "Updated")
        #expect(merged.last?.chapterNumber == 1)
    }

    @Test("Source-order chapters remain ordered when a chapter has no number")
    func sourceOrderMerge() {
        let entries = [chapter("first", number: 1, language: "en"), chapter("extra", language: "en"),
                       chapter("second", number: 2, language: "en")]
        #expect(HonbakoChapterLanguage.merge([], with: entries).map(\.key) == entries.map(\.key))
    }

    @Test("A language change continues the same numbered chapter and volume, preserving the source's edition order")
    func translatedChapterMatch() {
        let current = HonbakoKit.Chapter(key: "english", volumeNumber: 3, chapterNumber: 2, language: "en")
        let chapters: [HonbakoKit.Chapter] = [
            .init(key: "wrong-volume", volumeNumber: 2, chapterNumber: 2, language: "fr"),
            .init(key: "fr-first-edition", volumeNumber: 3, chapterNumber: 2, language: "fr"),
            .init(key: "fr-second-edition", volumeNumber: 3, chapterNumber: 2, language: "fr"),
            .init(key: "wrong-language", volumeNumber: 3, chapterNumber: 2, language: "pt")
        ]
        #expect(HonbakoChapterLanguage.equivalent(to: current, in: chapters, language: "fr")?.key == "fr-first-edition")
        #expect(HonbakoChapterLanguage.equivalent(to: current, in: chapters, language: "pt-BR") == nil)
    }

    @Test("Missing volume metadata can match an unambiguous translation but cannot cross an explicit volume reset")
    func translatedVolumeAmbiguity() {
        let numberedVolume = HonbakoKit.Chapter(key: "current-v2", volumeNumber: 2, chapterNumber: 1, language: "en")
        let missingVolume = HonbakoKit.Chapter(key: "fr-no-volume", chapterNumber: 1, language: "fr")
        #expect(HonbakoChapterLanguage.equivalent(to: numberedVolume, in: [missingVolume], language: "fr")?.key == missingVolume.key)
        let otherVolume = HonbakoKit.Chapter(key: "fr-v1", volumeNumber: 1, chapterNumber: 1, language: "fr")
        #expect(HonbakoChapterLanguage.equivalent(to: numberedVolume, in: [otherVolume, missingVolume], language: "fr") == nil)
        let noVolume = HonbakoKit.Chapter(key: "current-no-volume", chapterNumber: 1, language: "en")
        let secondVolume = HonbakoKit.Chapter(key: "fr-v2", volumeNumber: 2, chapterNumber: 1, language: "fr")
        #expect(HonbakoChapterLanguage.equivalent(to: noVolume, in: [otherVolume, secondVolume], language: "fr") == nil)
    }

    @Test("An unnumbered special needs a matching title, never just the same list position")
    func translatedSpecials() {
        let special = HonbakoKit.Chapter(key: "extra-en", title: "Bonus  Chapter", language: "en")
        let matching = HonbakoKit.Chapter(key: "extra-fr", title: "  BONUS Chapter ", language: "fr")
        let different = HonbakoKit.Chapter(key: "different-fr", title: "Afterword", language: "fr")
        #expect(HonbakoChapterLanguage.equivalent(to: special, in: [different, matching], language: "fr")?.key == matching.key)
        #expect(HonbakoChapterLanguage.equivalent(to: special, in: [different], language: "fr") == nil)
        #expect(HonbakoChapterLanguage.equivalent(to: chapter("unknown", language: "en"), in: [matching], language: "fr") == nil)
    }

    @Test("Language switches prefer the translation's own bookmark and otherwise keep the current page")
    func translatedPageProgress() {
        #expect(HonbakoChapterLanguage.resumePage(savedPage: 7, currentPage: 19) == 7)
        #expect(HonbakoChapterLanguage.resumePage(savedPage: nil, currentPage: 19) == 19)
        #expect(HonbakoChapterLanguage.resumePage(savedPage: 0, currentPage: 19) == 19)
        #expect(HonbakoChapterLanguage.resumePage(savedPage: nil, currentPage: -1) == 1)
    }

    @Test("Reader choices offer only the languages in this title's chapters, never source-wide coverage")
    func titleLanguageChoices() {
        let cached = [chapter("english", language: "en"), chapter("portuguese", language: "pt-BR")]
        let offered = HonbakoLanguageChapterLoader.offeredLanguages(chapters: cached)
        #expect(Set(offered) == ["en", "pt-br"])
        #expect(!offered.contains("ja") && !offered.contains("fr") && !offered.contains("es"))
    }

    @Test("Returned es-la chapters match requested es-419 without mixing other regional editions")
    func regionalAliasFilter() {
        let returned = [chapter("latam", language: "es-la"), chapter("spain", language: "es"),
                        chapter("brazil", language: "pt-br"), chapter("portugal", language: "pt")]
        #expect(HonbakoChapterLanguage.filter(returned, language: "es-419").map(\.key) == ["latam"])
        #expect(HonbakoChapterLanguage.filter(returned, language: "es").map(\.key) == ["spain"])
        #expect(HonbakoChapterLanguage.filter(returned, language: "pt-BR").map(\.key) == ["brazil"])
        #expect(HonbakoChapterLanguage.filter(returned, language: "pt").map(\.key) == ["portugal"])
    }

    @Test("Language preferences left behind by earlier builds are removed at launch")
    func abandonedLanguagePreferencesAreRemoved() throws {
        let suite = "Sumi.LanguageCleanupTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["ja"], forKey: "Sumi.LanguageSession.\(UUID().uuidString).languages")
        defaults.set(["en"], forKey: "provider.languages")
        HonbakoLanguagePreferenceCleanup.removeAbandoned(in: defaults)
        #expect(!defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("Sumi.LanguageSession.") })
        #expect(defaults.stringArray(forKey: "provider.languages") == ["en"])
    }

    @Test("Free sync migrates once and preserves later choices")
    func automaticSyncDefault() throws {
        let suite = "Sumi.SyncDefaultsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "General.icloudSync")
        HonbakoDefaults.register(in: defaults)
        #expect(defaults.bool(forKey: "General.icloudSync"), "The old Pro-only setting is migrated to free sync")
        #expect(defaults.string(forKey: "Reader.readingMode") == "auto")
        defaults.set(false, forKey: "General.icloudSync")
        HonbakoDefaults.register(in: defaults)
        #expect(!defaults.bool(forKey: "General.icloudSync"), "Later launches preserve the reader's explicit choice")
    }

    private func chapter(_ key: String, number: Float? = nil, language: String?) -> HonbakoKit.Chapter {
        .init(key: key, chapterNumber: number, language: language)
    }
}
