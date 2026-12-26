@testable import Honbako
import HonbakoKit
import Foundation
import Testing

@MainActor
@Suite struct HonbakoJapaneseLanguageEligibilityTests {
    @Test("Japanese chapter tags enable annotations even on a multilingual catalog")
    func japaneseTranslations() {
        for language in ["ja", "ja-JP", "JA_jp", "ja-Jpan-JP", "jpn", "  ja  "] {
            #expect(HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: language,
                sourceLanguages: ["en", "zh-Hans", "ja"]))
        }
    }

    @Test("Chinese and other explicit chapter languages override a Japanese source")
    func explicitTranslationWins() {
        for language in ["zh", "zh-Hans", "zh-Hant", "zh-CN", "zh-TW", "zh-HK", "en", "ko", "fr", "multi", "und", "unknown"] {
            #expect(!HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: language, sourceLanguages: ["ja"]))
        }
    }

    @Test("A chapter without language metadata needs an unambiguously Japanese source")
    func sourceFallbackRequiresCertainty() {
        for language: String? in [nil, "", "  "] {
            #expect(HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: language, sourceLanguages: ["ja"]))
            #expect(HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: language, sourceLanguages: ["ja", "ja-JP"]))
            for source in [[], ["en"], ["zh-Hant"], ["ja", "en"], ["ja", "zh"], ["ja", "multi"], ["ja", ""], ["unknown"]] {
                #expect(!HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: language, sourceLanguages: source))
            }
        }
    }

    @Test("Mixed language strings and malformed Japanese tags are not language evidence")
    func malformedAndCombinedLabelsStayOff() {
        for language in ["ja,zh", "ja en", "ja/zh", "ja-", "ja--JP", "ja_日本語", "Japanese", "日本語"] {
            #expect(!HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: language, sourceLanguages: ["ja"]))
            #expect(!HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: nil, sourceLanguages: [language]))
        }
    }

    @Test("Chapter loading overwrites untrusted flags and retains eligibility with the preloaded chapter")
    func loadedAndPreloadedPagesKeepTheirOwnLanguage() async {
        let source = HonbakoKit.Source(key: "language-gate-test", name: "Japanese catalog", version: 1,
            languages: ["ja"], contentRating: .safe, provider: HonbakoSampleBooksRunner())
        let manga = HonbakoKit.Manga(sourceKey: source.key, key: "book", title: "Test")
        let model = ChapterPages(source: source, manga: manga)
        model.givesPages = { chapter in
            var page = ChapterPage(sourceId: manga.sourceKey, chapterId: chapter.key, index: 0)
            page.isJapanese = true
            return [page]
        }
        let chinese = HonbakoKit.Chapter(key: "chinese", language: "zh-Hant")
        let japanese = HonbakoKit.Chapter(key: "japanese", language: "ja-JP")
        #expect(await model.open(chinese))
        #expect(model.pages.first?.isJapanese == false)
        let prepared = await model.prepare(japanese)
        #expect(prepared.first?.isJapanese == true)
        #expect(model.pages.first?.isJapanese == false,
            "Preparing a Japanese neighbor must not annotate the current Chinese chapter")
        #expect(await model.open(japanese))
        #expect(model.pages.first?.isJapanese == true)
    }

    @Test("A multilingual source's first advertised language cannot enable an unknown chapter")
    func sourceFirstLanguageIsNotChapterMetadata() async {
        let source = HonbakoKit.Source(key: "language-gate-multi", name: "Multilingual catalog", version: 1,
            languages: ["ja", "zh-Hans"], contentRating: .safe, provider: HonbakoSampleBooksRunner())
        let manga = HonbakoKit.Manga(sourceKey: source.key, key: "book", title: "Test")
        let model = ChapterPages(source: source, manga: manga)
        model.givesPages = { chapter in
            [ChapterPage(sourceId: manga.sourceKey, chapterId: chapter.key, index: 0)]
        }
        #expect(await model.open(.init(key: "unknown")))
        #expect(model.pages.first?.isJapanese == false)
    }
}
