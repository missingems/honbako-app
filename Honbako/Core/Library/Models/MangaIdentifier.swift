struct MangaIdentifier: Hashable, Codable, Sendable, CustomStringConvertible {
    let sourceKey: String
    let mangaKey: String

    var description: String { "\(sourceKey).\(mangaKey)" }
}
