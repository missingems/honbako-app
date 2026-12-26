import Foundation
import HonbakoKit

struct HonbakoChapterFinish: Sendable {
    let manga: MangaIdentifier
    let chapter: HonbakoKit.Chapter
    let duplicates: [HonbakoKit.Chapter]
    let all: [HonbakoKit.Chapter]
    var date: Date?

    func record() async {
        let date = date ?? Date()
        if !HonbakoEarlierChapterMarking.keepsUnread(manga: manga, language: chapter.language) {
            await HonbakoEarlierChapterMarking.markEarlier(than: chapter, in: all, mangaId: manga, date: date.addingTimeInterval(-1))
        }
        await ReadingRecord.finish(([chapter] + duplicates).map { .init(sourceKey: manga.sourceKey, mangaKey: manga.mangaKey, chapterKey: $0.key) }, on: date)
    }
}
