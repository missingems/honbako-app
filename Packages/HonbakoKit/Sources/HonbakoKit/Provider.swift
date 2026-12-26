import Foundation

public protocol SourceProvider: Sendable {
    var offersListings: Bool { get }

    func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch
    func refreshBook(manga: Manga, needsDetails: Bool, needsChapters: Bool) async throws -> Manga
    func loadPages(manga: Manga, chapter: Chapter) async throws -> [Page]

    func availableListings() async throws -> [Listing]
    func browseBooks(listing: Listing, page: Int) async throws -> BookBatch
    func availableFilters() async throws -> [Filter]

    func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest
    func siteAddress() async throws -> URL?

    func settingSections() async throws -> [SettingSection]
    func settingChanged(notification: String) async throws
    func signIn(key: String, username: String, password: String) async throws -> Bool
    func signIn(key: String, cookies: [String: String]) async throws -> Bool
}

extension SourceProvider {
    public var offersListings: Bool { false }
    public func availableListings() async throws -> [Listing] { [] }
    public func browseBooks(listing: Listing, page: Int) async throws -> BookBatch { .init(entries: [], hasNextPage: false) }
    public func availableFilters() async throws -> [Filter] { [] }
    public func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest { throw SourceError.unavailable }
    public func siteAddress() async throws -> URL? { nil }
    public func settingSections() async throws -> [SettingSection] { [] }
    public func settingChanged(notification: String) async throws {}
    public func signIn(key: String, username: String, password: String) async throws -> Bool { throw SourceError.unavailable }
    public func signIn(key: String, cookies: [String: String]) async throws -> Bool { throw SourceError.unavailable }
}

public enum SourceError: LocalizedError, Hashable, Sendable {
    case message(String)
    case unreachable
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .message(let words): Bundle.main.localizedString(forKey: words, value: words, table: nil)
        case .unreachable: Bundle.main.localizedString(forKey: "error.network", value: "Network error", table: nil)
        case .unavailable: Bundle.main.localizedString(forKey: "error.notSupported", value: "The source does not support this", table: nil)
        }
    }
}
