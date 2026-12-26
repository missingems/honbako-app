import HonbakoKit
import Foundation

enum HonbakoEarlierChapterPolicy {
    static func unreadBefore(_ selected: HonbakoKit.Chapter, in chapters: [HonbakoKit.Chapter],
                             completedKeys: Set<String>) -> [HonbakoKit.Chapter] {
        let language = HonbakoChapterLanguage.normalized(selected.language)
        let matching = language == nil ? chapters.filter { HonbakoChapterLanguage.normalized($0.language) == nil }
            : HonbakoChapterLanguage.filter(chapters, language: language)
        let ascending = Array(matching.reversed())
        guard let index = ascending.firstIndex(where: { $0.key == selected.key }) else { return [] }
        var seen: Set<String> = []
        return ascending[..<index].filter { !completedKeys.contains($0.key) && seen.insert($0.key).inserted }
    }
}
