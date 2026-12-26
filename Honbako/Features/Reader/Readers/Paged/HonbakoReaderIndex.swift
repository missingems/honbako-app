import HonbakoKit
import Foundation

struct HonbakoReaderIndex {
    let manga: HonbakoKit.Manga
    let chapters: [HonbakoChapterSnapshot]
    let openingChapterKey: String

    init(manga: HonbakoKit.Manga, chapters: [HonbakoChapterSnapshot], openingChapterKey: String) {
        self.manga = manga
        self.chapters = chapters
        self.openingChapterKey = openingChapterKey
    }

    var readingOrder: [HonbakoChapterSnapshot] { chapters.reversed() }
    func applies(to chapter: HonbakoKit.Chapter?) -> Bool { chapter?.key == openingChapterKey }
}
