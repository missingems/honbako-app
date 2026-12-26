struct ChapterIdentifier: Hashable, Codable, Sendable, CustomStringConvertible {
    let sourceKey, mangaKey, chapterKey: String

    var mangaIdentifier: MangaIdentifier {
        MangaIdentifier(sourceKey: sourceKey, mangaKey: mangaKey)
    }

    var parts: (String, String, String) { (sourceKey, mangaKey, chapterKey) }

    var description: String { "\(mangaIdentifier).\(chapterKey)" }
}
