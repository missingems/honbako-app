import Foundation
import HonbakoKit

extension HonbakoKit.Source {
    static func suwayomi(key: String = "suwayomi", name: String, server address: String) -> HonbakoKit.Source {
        .init(key: key, name: name, version: 1, languages: ["multi"], urls: ServerAccount(key: key).links, contentRating: .safe,
              fixedFilters: SuwayomiSearch.usualFilters, provider: SuwayomiSource(key: key, name: name, address: address))
    }
}

actor SuwayomiSource: SourceProvider {
    static let sourceKeyPrefix = "suwayomi"

    nonisolated var offersListings: Bool { true }

    private let server: SuwayomiServer, name, address: String
    private var account: ServerAccount { server.account }

    init(key: String, name: String, address: String) {
        (server, self.name, self.address) = (SuwayomiServer(key), name, address)
    }

    func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch {
        let search = SuwayomiSearch(query, filters)
        return try await server.ask(search.question) { [key = account.key] said, address in
            try .init(entries: search.ordered(said.mangas.nodes.needs(\.list)).compactMap { SuwayomiAnswers.book($0, of: key, at: address) },
                      hasNextPage: false)
        }
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        guard let id = Int(manga.key) else { throw SourceError.message("error.invalidItem") }
        let question = SuwayomiServer.Question("""
            query HonbakoSeries($series: Int!) {
              chapters(orderByType: DESC, orderBy: SOURCE_ORDER, condition: {mangaId: $series}) {
                nodes { id mangaId sourceOrder chapterNumber name scanlator uploadDate url }
              }
              manga(id: $series) { id title author artist genre status description thumbnailUrl realUrl url }
            }
            """, about: ["series": .int(id)])
        return try await server.ask(question) { [key = account.key] said, address in
            guard case .fields = said.manga else { throw JSON.Missing(what: "manga") }
            let chapters = try said.chapters.nodes.needs(\.list).map { try SuwayomiAnswers.chapter($0, at: address) }
            var book = manga
            if needsDetails, let details = SuwayomiAnswers.book(said.manga, of: key, at: address) { book = book.filled(from: details) }
            if needsChapters { book.chapters = chapters }
            return book
        }
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { try await server.pages(of: chapter.key) }
    func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest { try server.picture(url) }

    func availableFilters() async throws -> [Filter] {
        async let shelves = server.ask(.init("""
            query HonbakoShelves($key: CategoryOrderBy, $way: SortOrder) {
              categories(orderByType: $way, orderBy: $key) { nodes { name id } }
            }
            """, about: ["key": "ORDER", "way": "ASC"])) { said, _ in
            try said.categories.nodes.needs(\.list).map { try Filter.Option(String($0.needs(\.id.int)), $0.needs(\.name.text)) }
        }
        async let genres = server.ask(.init("query HonbakoGenres { mangas(condition: {inLibrary: true}) { nodes { genre } } }")) { said, _ in
            Set(try said.mangas.nodes.needs(\.list).flatMap(\.genre.texts)).sorted { $0.caseInsensitiveCompare($1) == .orderedAscending }
        }
        var filters = SuwayomiSearch.libraryFilters
        if case let shelves = try await shelves, shelves.count > 1 {
            let usual = [Filter.Option("", NSLocalizedString("general.all")), .init("0", NSLocalizedString("general.none"))]
            filters.append(.init("category", NSLocalizedString("filter.category"), .pickOne(usual + shelves.filter { $0.id != "0" })))
        }
        if case let genres = try await genres, !genres.isEmpty {
            filters.append(.init("genre", NSLocalizedString("filter.tag"), .pickAny(Filter.Option.named(genres), canExclude: true)))
        }
        return filters
    }

    func siteAddress() async throws -> URL? { try server.address() }

    func settingSections() async throws -> [SettingSection] {
        let sections = ServerSettings(account: account, name: name, address: address)
            .sections(kind: "server.suwayomi", like: "http://127.0.0.1:4567", addressRefreshes: ["settings", "content"])
        guard let address = try? server.address() else { return sections }
        if !account.has("login") {
            guard let lock = await SuwayomiDoor(address)?.lock(), lock != .none else { return sections }
        }
        return sections + [.init(rows: [
            .init("login", title: "signIn.title", control: .signIn(.password()), needs: "server", announces: "login",
                  refreshes: ["content", "filters"]),
        ])]
    }

    func signIn(key: String, username: String, password: String) async throws -> Bool {
        guard let keys = await SuwayomiDoor(try server.address())?.enter(as: username, password) else { return false }
        keys.keep(in: account)
        return true
    }

    func settingChanged(notification: String) async throws {
        guard notification == "login" else { return await ServerSettings.changed(notification, of: account) }
        if !account.has("login") { account.forget(.cookie, .token, .refreshToken) }
    }
}
