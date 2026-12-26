import HonbakoKit

enum HonbakoMangaMetadata {
    static func merging(_ original: HonbakoKit.Manga, with fetched: HonbakoKit.Manga) -> HonbakoKit.Manga {
        var result = original.filled(from: fetched)
        if fetched.viewer == .unknown { result.viewer = original.viewer }
        if let chapters = fetched.chapters {
            result.chapters = HonbakoChapterLanguage.retainingOtherLanguages(existing: original.chapters ?? [], fetched: chapters)
        }
        return result
    }
}
