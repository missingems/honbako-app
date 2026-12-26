import HonbakoKit
import Foundation

enum HonbakoEarlierChapterMarking {
    static let keptUnreadKey = "Honbako.EarlierChapters.KeptUnread"
    private static let keptUnreadLimit = 200

    private static func seriesKey(_ manga: MangaIdentifier, language: String?) -> String {
        [manga.sourceKey, manga.mangaKey, HonbakoChapterLanguage.normalized(language) ?? ""].joined(separator: "\u{1F}")
    }

    static func setKeepsUnread(_ keeps: Bool, manga: MangaIdentifier, language: String?,
                               defaults: UserDefaults = .standard) {
        let key = seriesKey(manga, language: language)
        var kept = (defaults.stringArray(forKey: keptUnreadKey) ?? []).filter { $0 != key }
        if keeps { kept.append(key) }
        defaults.set(Array(kept.suffix(keptUnreadLimit)), forKey: keptUnreadKey)
    }

    static func keepsUnread(manga: MangaIdentifier, language: String?, defaults: UserDefaults = .standard) -> Bool {
        defaults.stringArray(forKey: keptUnreadKey)?.contains(seriesKey(manga, language: language)) == true
    }

    static func unreadEarlier(than chapter: HonbakoKit.Chapter, in chapters: [HonbakoKit.Chapter],
                              mangaId: MangaIdentifier) async -> [HonbakoKit.Chapter] {
        let completed = await LibraryDatabase.shared.container.offMain { context in
            Set(context.book(mangaId).bookmarks
                .filter(\.completed).map(\.chapterId))
        }
        return HonbakoEarlierChapterPolicy.unreadBefore(chapter, in: chapters, completedKeys: completed)
    }

    static func markEarlier(than finished: HonbakoKit.Chapter, in chapters: [HonbakoKit.Chapter],
                            mangaId: MangaIdentifier, date: Date) async {
        await mark(await unreadEarlier(than: finished, in: chapters, mangaId: mangaId), mangaId: mangaId, date: date)
    }

    static func mark(_ earlier: [HonbakoKit.Chapter], mangaId: MangaIdentifier, date: Date) async {
        guard !earlier.isEmpty else { return }
        await ReadingRecord.finish(earlier.map { .init(sourceKey: mangaId.sourceKey, mangaKey: mangaId.mangaKey, chapterKey: $0.key) }, on: date)
    }
}
