import Foundation

public enum SourceContentRating: Int, Hashable, Codable, Sendable {
    case safe, containsNsfw, primarilyNsfw
}

public final class Source: Identifiable, Sendable {
    public let key: String
    public let name: String
    public let imageUrl: URL?
    public let version: Int
    public let contentRating: SourceContentRating
    public let languages: [String]
    public let urls: [URL]
    public let fixedFilters: [Filter]
    public let provider: any SourceProvider

    public var id: String { key }

    public init(key: String, name: String, version: Int = 1, languages: [String] = [], urls: [URL] = [],
                contentRating: SourceContentRating = .safe, imageUrl: URL? = nil,
                fixedFilters: [Filter] = [], provider: any SourceProvider) {
        self.provider = provider
        self.fixedFilters = fixedFilters
        (self.key, self.name, self.imageUrl, self.version) = (key, name, imageUrl, version)
        (self.contentRating, self.languages, self.urls) = (contentRating, languages, urls)
    }

    public func searchBooks(query: String?, page: Int, filters: [FilterValue] = []) async throws -> BookBatch {
        try await provider.searchBooks(query: query, page: page, filters: filters).stamped(with: key)
    }

    public func browseBooks(listing: Listing, page: Int) async throws -> BookBatch {
        try await provider.browseBooks(listing: listing, page: page).stamped(with: key)
    }

    public func refreshBook(manga: Manga, needsDetails: Bool, needsChapters: Bool) async throws -> Manga {
        let news = try await provider.refreshBook(manga: manga, needsDetails: needsDetails, needsChapters: needsChapters)
        var book = manga.filled(from: news)
        book.sourceKey = key
        return book
    }

    public func loadPages(manga: Manga, chapter: Chapter) async throws -> [Page] {
        try await provider.loadPages(manga: manga, chapter: chapter)
    }

    public func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest {
        try await provider.pictureRequest(url: url, context: context)
    }

    public func availableListings() async throws -> [Listing] {
        provider.offersListings ? try await provider.availableListings() : []
    }

    public func availableFilters() async throws -> [Filter] {
        fixedFilters + (try await provider.availableFilters())
    }

    public func siteAddress() async throws -> URL? {
        try await provider.siteAddress()
    }

    public func settingSections() async throws -> [SettingSection] {
        let sections = try await provider.settingSections()
        let initial = sections.flatMap(\.rows).compactMap { row in row.control.initial.map { ("\(key).\(row.key)", $0) } }
        if !initial.isEmpty {
            UserDefaults.standard.register(defaults: Dictionary(initial) { _, last in last })
        }
        return sections
    }

    public func settingChanged(notification: String) async throws {
        try await provider.settingChanged(notification: notification)
    }

    public func signIn(key: String, username: String, password: String) async throws -> Bool {
        try await provider.signIn(key: key, username: username, password: password)
    }

    public func signIn(key: String, cookies: [String: String]) async throws -> Bool {
        try await provider.signIn(key: key, cookies: cookies)
    }
}
