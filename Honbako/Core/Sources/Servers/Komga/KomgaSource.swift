import Foundation
import HonbakoKit

extension HonbakoKit.Source {
    static func komga(key: String = "komga", name: String, server address: String) -> HonbakoKit.Source {
        let account = ServerAccount(key: key)
        return .init(key: key, name: name, version: 1, languages: ["multi"], urls: account.links, contentRating: .safe,
                     fixedFilters: KomgaSearch.usualFilters, provider: KomgaSource(account: account, name: name, address: address))
    }
}

actor KomgaSource: SourceProvider {
    static let sourceKeyPrefix = "komga"

    nonisolated var offersListings: Bool { true }

    private let account: ServerAccount, name, address: String
    private var server: KomgaServer { KomgaServer(account: account) }
    private var tags: Set<String> = []

    init(account: ServerAccount, name: String, address: String) {
        (self.account, self.name, self.address) = (account, name, address)
    }

    func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch {
        _ = try account.address()
        let (server, tags) = (server, tags)
        var search = try await KomgaSearch(filters, isTag: tags.contains) { name, role in
            try await server.ask(ServerCall("api/v2/authors", ["search": name, "role": role])) { said, _ in
                try said.needs(\.content.list).map { ["name": $0.name, "role": $0.role] }
            }
        }
        search.text = query.flatMap { $0.isEmpty ? nil : $0 }
        return try await books(search, page: page)
    }

    func availableListings() async throws -> [Listing] {
        try await libraries().map { Listing(id: Self.library + $0.id, name: $0.name) }
    }

    func browseBooks(listing: Listing, page: Int) async throws -> BookBatch {
        guard listing.id.hasPrefix(Self.library) else { return .init(entries: []) }
        let id = String(listing.id.dropFirst(Self.library.count))
        return try await books(KomgaSearch(wishes: [KomgaSearch.field("libraryId", "is", .text(id))]), page: page)
    }

    private static let library = "library-"

    private func books(_ search: KomgaSearch, page: Int) async throws -> BookBatch {
        let call = ServerCall(.post, "api/v1/series/list", ["page": "\(page - 1)", "size": "20", "sort": search.order], telling: search.body)
        return try await server.ask(call) { [account] said, address in
            try .init(entries: said.needs(\.content.list).map { try KomgaSeries(said: $0, server: address).manga(of: account.key) },
                      hasNextPage: page < said.needs(\.totalPages.int))
        }
    }

    private func libraries() async throws -> [(id: String, name: String)] {
        try await server.ask(ServerCall("api/v1/libraries")) { said, _ in
            try said.needs(\.list).map { try ($0.needs(\.id.text), $0.needs(\.name.text)) }
        }
    }

    func availableFilters() async throws -> [Filter] {
        async let libraries = libraries()
        let lists = try await withThrowingTaskGroup(of: (String, [String]).self) { [server] group in
            for name in ["genres", "tags", "publishers", "languages", "age-ratings", "series/release-dates", "sharing-labels"] {
                group.addTask {
                    try await server.ask(ServerCall("api/v1/" + name)) { said, _ in try (name, said.needs(\.list).compactMap(\.text)) }
                }
            }
            return try await group.reduce(into: [String: [String]]()) { $0[$1.0] = $1.1 }
        }
        tags = Set(lists["tags"] ?? [])

        func filter(_ id: String, _ title: String, _ list: String, named name: (String) -> String = { $0 }) -> Filter? {
            guard let choices = lists[list], !choices.isEmpty else { return nil }
            let any = Filter.Option("", NSLocalizedString("general.any"))
            return .init(id, NSLocalizedString(title), .pickAny([any] + choices.map { .init($0, name($0)) }, canExclude: true))
        }
        var shelves: Filter?, ages: Filter?
        if case let libraries = try await libraries, libraries.count > 1 {
            let all = Filter.Option("", NSLocalizedString("general.all"))
            shelves = .init("library", NSLocalizedString("backup.part.library"),
                            .pickAny([all] + libraries.map { .init($0.id, $0.name) }, canExclude: true))
        }
        if let ratings = lists["age-ratings"], ratings.count > 1 {
            ages = .init("age_rating", NSLocalizedString("filter.age"), .pickAny(Filter.Option.named(ratings), canExclude: true))
        }
        return [
            shelves,
            filter("genre", "filter.genre", "genres"),
            filter("tag", "filter.tag", "tags"),
            filter("publisher", "filter.publisher", "publishers"),
            filter("language", "filter.language", "languages") { code in
                Locale.current.localizedString(forIdentifier: code).map { "\($0) (\(code))" } ?? code
            },
            ages,
            filter("release_date", "filter.releaseYear", "series/release-dates"),
            filter("sharing_label", "filter.sharedWith", "sharing-labels"),
        ].compactMap(\.self)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        async let chapters = needsChapters ? chapters(of: manga.key) : nil
        var manga = manga
        if needsDetails {
            manga = try await server.ask(ServerCall("api/v1/series/" + manga.key)) { [account] said, address in
                try KomgaSeries(said: said, server: address).manga(of: account.key)
            }
        }
        if let chapters = try await chapters { manga.chapters = chapters }
        return manga
    }

    private func chapters(of series: String) async throws -> [HonbakoKit.Chapter] {
        let search = KomgaSearch.all([KomgaSearch.field("seriesId", "is", .text(series)), KomgaSearch.isThere])
        let countsChapters = account.isOn("useChapters")
        return try await server.ask(ServerCall(.post, "api/v1/books/list", ["unpaged": "true", "sort": "metadata.numberSort,desc"],
                                               telling: ["condition": search])) { said, address in
            try said.needs(\.content.list).map { try KomgaBook(said: $0, server: address).chapter(countingChapters: countsChapters) }
        }
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        let shown: Result<[HonbakoKit.Page], any Error>
        do {
            let pages = try await pages(of: chapter)
            if !pages.isEmpty { return pages }
            shown = .success(pages)
        } catch SourceError.unreachable {
            throw SourceError.unreachable
        } catch { shown = .failure(error) }
        let path = "api/v1/books/" + chapter.key
        let book: KomgaBook, address: URL
        do { (book, address) = try await server.ask(ServerCall(path)) { (KomgaBook(said: $0, server: $1), $1) } } catch {
            _ = try shown.get()
            throw error
        }
        guard book.isText else { return try shown.get() }
        return try await ServerBook(source: account.key, chapter: chapter.key).pages(version: book.version) {
            try ServerCall(path + "/file").request(to: address, as: account.login)
        }
    }

    private func pages(of chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        try await server.ask(ServerCall("api/v1/books/\(chapter.key)/pages")) { said, address in
            try said.needs(\.list).compactMap { page in
                var path = try "api/v1/books/\(chapter.key)/pages/\(page.needs(\.["number"].int))"
                if !["image/jpeg", "image/png", "image/gif", "image/webp"].contains(page.mediaType.text) { path += "?convert=png" }
                return URL(string: path, relativeTo: address).map { HonbakoKit.Page(.at($0.absoluteURL)) }
            }
        }
    }

    func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest {
        try ServerCall.picture(url, as: account.login)
    }

    func siteAddress() async throws -> URL? { try account.address() }

    func settingSections() async throws -> [SettingSection] {
        let settings = ServerSettings(account: account, name: name, address: address)
        return settings.sections(kind: "server.komga", like: "https://demo.komga.org", addressRefreshes: ["settings", "listings", "content"])
            + settings.otherAddresses
            + [
                .init(rows: [
                    .init("login", title: "signIn.title", control: .signIn(.password(byEmail: true)), needs: "server",
                          refreshes: ["content", "listings", "filters"]),
                ]),
                .init("server.more", rows: [
                    .init("useChapters", title: "server.booksAsChapters", control: .toggle(note: "server.booksAsChapters.info")),
                ]),
            ]
    }

    func signIn(key: String, username: String, password: String) async throws -> Bool {
        await KomgaServer.knows(username, password, at: try account.address())
    }

    func settingChanged(notification: String) async throws {
        await ServerSettings.changed(notification, of: account)
    }
}
