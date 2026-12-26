public struct Listing: Identifiable, Hashable, Sendable {
    public var id, name: String

    public init(id: String, name: String) {
        (self.id, self.name) = (id, name)
    }
}

public struct BookBatch: Hashable, Sendable {
    public var entries: [Manga]
    public var hasNextPage: Bool

    public init(entries: [Manga], hasNextPage: Bool = false) {
        self.hasNextPage = hasNextPage
        self.entries = entries
    }

    func stamped(with sourceKey: String) -> BookBatch {
        BookBatch(entries: entries.map { book in
            var book = book
            book.sourceKey = sourceKey
            return book
        }, hasNextPage: hasNextPage)
    }
}
