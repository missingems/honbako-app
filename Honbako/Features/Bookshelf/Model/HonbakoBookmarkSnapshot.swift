struct HonbakoBookmarkSnapshot: Codable, Hashable, Sendable {
    let chapterKey: String
    let page: Int

    init?(chapterKey: String, page: Int, completed: Bool) {
        guard !completed, page > 0, !chapterKey.isEmpty else { return nil }
        self.chapterKey = chapterKey
        self.page = page
    }
}
