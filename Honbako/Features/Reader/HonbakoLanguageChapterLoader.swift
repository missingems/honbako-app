import HonbakoKit
import Foundation

enum HonbakoLanguageChapterLoader {
    static func update(source: HonbakoKit.Source, manga: HonbakoKit.Manga, needsDetails: Bool) async throws -> HonbakoKit.Manga {
        try await answer(source: source, manga: manga, needsDetails: needsDetails, refreshing: true).manga
    }

    static func answer(source: HonbakoKit.Source, manga: HonbakoKit.Manga, needsDetails: Bool,
                       refreshing: Bool) async throws -> HonbakoSeriesUpdateCache.Answer {
        let answer = try await HonbakoSeriesUpdateCache.shared.answer(manga, from: source, needsDetails: needsDetails,
                                                                      needsChapters: true, refreshing: refreshing)
        try Task.checkCancellation()
        guard answer.manga.identifier == manga.identifier else { throw LanguageError.mismatchedTitle }
        return .init(manga: HonbakoMangaMetadata.merging(manga, with: answer.manga), isKept: answer.isKept)
    }

    static func offeredLanguages(chapters: [HonbakoKit.Chapter]) -> [String] {
        HonbakoChapterLanguage.languages(in: chapters)
            .sorted {
                let comparison = SourceLanguage.displayName(for: $0).localizedStandardCompare(SourceLanguage.displayName(for: $1))
                return comparison == .orderedSame ? $0 < $1 : comparison == .orderedAscending
            }
    }

    private enum LanguageError: LocalizedError {
        case mismatchedTitle
        var errorDescription: String? {
            "The source returned a different title. Your current chapter is unchanged."
        }
    }
}

enum HonbakoLanguagePreferenceCleanup {
    static func removeAbandoned(in defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("Sumi.LanguageSession.") {
            defaults.removeObject(forKey: key)
        }
    }
}
