import CoreData
import HonbakoKit

struct HonbakoReaderHistorySnapshot: Equatable, Sendable {
    let chapterKey: String
    let page: Int
    let completed: Bool
    let total: Int

    var startPage: Int { max(1, page) }

    init(chapterKey: String, page: Int, completed: Bool, total: Int = 0) {
        self.chapterKey = chapterKey
        self.page = page
        self.completed = completed
        self.total = total
    }

    init(_ row: BookmarkRow) {
        self.init(chapterKey: row.chapterId, page: Int(row.progress), completed: row.completed, total: Int(row.total))
    }

    static func latest(chapterId: ChapterIdentifier, context: NSManagedObjectContext) -> Self? {
        context.bookmark(of: chapterId).map(Self.init)
    }
}

enum HonbakoReaderOpeningPolicy {
    struct Choice: Equatable, Sendable {
        let chapterKey: String
        let startPage: Int
        let isFirstRead: Bool
    }

    static func eligibleChapters(history: HonbakoReaderHistorySnapshot?, chapters: [HonbakoKit.Chapter],
                                 preferredLanguage: String?) -> [HonbakoKit.Chapter] {
        if let history, let saved = chapters.first(where: { $0.key == history.chapterKey }) {
            if let language = HonbakoChapterLanguage.normalized(saved.language) {
                return HonbakoChapterLanguage.filter(chapters, language: language)
            }
            return chapters.filter { HonbakoChapterLanguage.normalized($0.language) == nil }
        }
        guard !HonbakoChapterLanguage.languages(in: chapters).isEmpty else { return chapters }
        return HonbakoChapterLanguage.filter(chapters, language: preferredLanguage)
    }

    static func candidates(
        history: HonbakoReaderHistorySnapshot?,
        chaptersNewestFirst: [HonbakoKit.Chapter],
        canRead: (HonbakoKit.Chapter) -> Bool
    ) -> [Choice] {
        let chronological = Array(chaptersNewestFirst.reversed())
        let ordered: [HonbakoKit.Chapter]
        if let history, let index = chronological.firstIndex(where: { $0.key == history.chapterKey }) {
            ordered = [chronological[index]] + Array(chronological.dropFirst(index + 1))
                + Array(chronological.prefix(index).reversed())
        } else { ordered = chronological }
        var seen: Set<String> = []
        return ordered.filter { seen.insert($0.key).inserted && canRead($0) }.map { chapter in
            Choice(chapterKey: chapter.key,
                startPage: history.flatMap { $0.chapterKey == chapter.key ? $0.startPage : nil } ?? 1,
                isFirstRead: history == nil)
        }
    }

    static func choose(
        history: HonbakoReaderHistorySnapshot?,
        chaptersNewestFirst: [HonbakoKit.Chapter],
        canRead: (HonbakoKit.Chapter) -> Bool
    ) -> Choice? {
        candidates(history: history, chaptersNewestFirst: chaptersNewestFirst, canRead: canRead).first
    }
}
