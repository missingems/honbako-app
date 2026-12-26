import HonbakoKit
import Foundation

enum HonbakoChapterLanguage {
    static func normalized(_ code: String?) -> String? {
        guard let code else { return nil }
        let isPlain = code.utf8.allSatisfy { (0x61...0x7A).contains($0) || $0 == 0x2D }
        let result = isPlain ? code : code.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").lowercased()
        if result.isEmpty || result == "multi" { return nil }
        return result == "es-la" ? "es-419" : result
    }

    static func languages(in chapters: [HonbakoKit.Chapter]) -> [String] {
        Array(Set(chapters.compactMap { normalized($0.language) })).sorted {
            SourceLanguage.displayName(for: $0).localizedStandardCompare(SourceLanguage.displayName(for: $1)) == .orderedAscending
        }
    }

    static func activeLanguage(chapters: [HonbakoKit.Chapter], currentChapter: HonbakoKit.Chapter?, preferred: String?) -> String? {
        if let currentChapter { return normalized(currentChapter.language) }
        let available = languages(in: chapters)
        if let preferred = normalized(preferred), available.contains(preferred) { return preferred }
        for language in Locale.preferredLanguages {
            if let code = normalized(language), available.contains(code) { return code }
            if let base = normalized(language)?.split(separator: "-").first.map(String.init), available.contains(base) { return base }
        }
        return available.contains("en") ? "en" : available.first
    }

    static func filter(_ chapters: [HonbakoKit.Chapter], language: String?) -> [HonbakoKit.Chapter] {
        guard let language = normalized(language) else { return chapters }
        return chapters.filter { normalized($0.language) == language }
    }

    static func equivalent(to current: HonbakoKit.Chapter, in chapters: [HonbakoKit.Chapter],
                           language: String) -> HonbakoKit.Chapter? {
        guard let language = normalized(language) else { return nil }
        let translated = filter(chapters, language: language)
        if let exact = translated.first(where: { $0.key == current.key }) { return exact }
        let candidates: [HonbakoKit.Chapter]
        if let number = current.chapterNumber {
            candidates = translated.filter { $0.chapterNumber == number }
        } else if let title = matchingTitle(current.title) {
            candidates = translated.filter { $0.chapterNumber == nil && matchingTitle($0.title) == title }
        } else {
            return nil
        }
        if let volume = current.volumeNumber {
            if let exactVolume = candidates.first(where: { $0.volumeNumber == volume }) { return exactVolume }
            return candidates.allSatisfy { $0.volumeNumber == nil } ? candidates.first : nil
        }
        if let unnumberedVolume = candidates.first(where: { $0.volumeNumber == nil }) { return unnumberedVolume }
        return Set(candidates.compactMap(\.volumeNumber)).count <= 1 ? candidates.first : nil
    }

    static func resumePage(savedPage: Int?, currentPage: Int) -> Int {
        if let savedPage, savedPage > 0 { return savedPage }
        return max(1, currentPage)
    }

    private static func matchingTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let result = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return result.isEmpty ? nil : result
    }

    static func merge(_ existing: [HonbakoKit.Chapter], with fetched: [HonbakoKit.Chapter]) -> [HonbakoKit.Chapter] {
        var seen: Set<String> = []
        return (fetched + existing).filter { seen.insert($0.key).inserted }
    }

    static func retainingOtherLanguages(existing: [HonbakoKit.Chapter], fetched: [HonbakoKit.Chapter]) -> [HonbakoKit.Chapter] {
        let represented = Set(fetched.compactMap { normalized($0.language) })
        let retained = existing.filter { chapter in
            guard let language = normalized(chapter.language) else { return false }
            return !represented.contains(language)
        }
        return merge(retained, with: fetched)
    }

    @MainActor
    static func persistedLanguage(mangaID: MangaIdentifier) -> String? {
        LibraryDatabase.shared.onScreen.book(mangaID).view.language
    }

    static func persist(language: String?, chapters: [HonbakoKit.Chapter], manga: HonbakoKit.Manga) async throws {
        guard !Choices.readsInPrivate.value else { return }
        try await LibraryDatabase.shared.seriesWrites.perform { context in
            context.book(manga.identifier).mergeCopies()
            let book = context.book(manga.identifier)
            (book.row ?? book.store(manga)).langFilter = normalized(language)
            let stored = context.book(manga.identifier).chapters.map { $0.asGiven() }
            context.book(manga.identifier).keepChapters(merge(stored, with: chapters))
            try context.save()
        }
    }
}
