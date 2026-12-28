import Foundation
import HonbakoKit

extension HonbakoKit.Source {
    static func kavita(key: String = "kavita", name: String, server address: String) -> HonbakoKit.Source {
        let account = ServerAccount(key: key)
        return .init(key: key, name: name, version: 1, languages: ["multi"], urls: account.links, contentRating: .safe,
                     fixedFilters: KavitaSearch.usualFilters, provider: KavitaSource(account: account, name: name, address: address))
    }
}

actor KavitaSource: SourceProvider {
    static let sourceKeyPrefix = "kavita"

    nonisolated var offersListings: Bool { true }

    private let account: ServerAccount, name, address: String
    private var server: KavitaServer { KavitaServer(account: account) }
    private var genres: [String: Int] = [:], tags: [String: Int] = [:]

    init(account: ServerAccount, name: String, address: String) {
        (self.account, self.name, self.address) = (account, name, address)
    }

    func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch {
        let server = server
        return try await books(KavitaSearch(query, filters, genres: genres, tags: tags) { name, role in
            try await server.ask(ServerCall("api/metadata/people-by-role", ["role": "\(role)"])) { said, _ in
                try said.needs(\.list).first { $0.name.text == name }?.id.int
            }
        })
    }

    func availableListings() async throws -> [Listing] {
        try await choices("api/library/libraries") { try ($0.needs(\.id.int), $0.needs(\.name.text)) }
            .map { Listing(id: "library-\($0.id)", name: $0.name) }
    }

    func browseBooks(listing: Listing, page: Int) async throws -> BookBatch {
        guard listing.id.hasPrefix("library-") else { throw SourceError.message("Invalid listing") }
        return try await books(KavitaSearch(.library, .equals, String(listing.id.trimmingPrefix("library-"))))
    }

    private func books(_ search: KavitaSearch) async throws -> BookBatch {
        try await server.ask(ServerCall(.post, "api/series/v2", telling: search.body)) { [account, key = server.pictureKey] said, address in
            try .init(entries: said.needs(\.list).map { try KavitaAnswers.series($0, of: account.key, at: address, key: key) })
        }
    }

    private func choices<ID>(_ path: String, _ query: KeyValuePairs<String, String> = [:],
                             _ read: @Sendable (JSON) throws -> (id: ID, name: String)) async throws -> [(id: ID, name: String)] {
        try await server.ask(ServerCall(path, query)) { said, _ in try said.needs(\.list).map(read) }
    }

    func availableFilters() async throws -> [Filter] {
        async let libraries = choices("/api/library/libraries") { try ($0.needs(\.id.int), $0.needs(\.name.text)) }
        async let genres = choices("/api/metadata/genres", ["context": "1"]) { try ($0.needs(\.id.int), $0.needs(\.title.text)) }
        async let tags = choices("/api/metadata/tags") { try ($0.needs(\.id.int), $0.needs(\.title.text)) }
        async let publishers = choices("/api/metadata/people-by-role", ["role": "10"]) { try ($0.needs(\.id.int), $0.needs(\.name.text)) }
        async let languages = choices("/api/metadata/languages") { try ($0.needs(\.isoCode.text), $0.needs(\.title.text)) }
        async let ages = choices("/api/metadata/age-ratings") { try ($0.needs(\.value.int), $0.needs(\.title.text)) }
        func numbered(_ choices: [(id: Int, name: String)]) -> [(id: String, name: String)] { choices.map { (String($0.id), $0.name) } }

        let filters: [(KavitaSearch.Field, String, least: Int, [(id: String, name: String)])] = try await [
            (.library, "backup.part.library", 2, numbered(libraries)), (.genre, "filter.genre", 1, numbered(genres)),
            (.tag, "filter.tag", 1, numbered(tags)), (.publisher, "filter.publisher", 1, numbered(publishers)),
            (.language, "filter.language", 1, languages), (.age, "filter.age", 2, numbered(ages)),
        ]
        self.genres = try await Dictionary(genres.map { ($0.name, $0.id) }) { first, _ in first }
        self.tags = try await Dictionary(tags.map { ($0.name, $0.id) }) { first, _ in first }
        return filters.filter { $0.3.count >= $0.least }.map { KavitaSearch.filter($0.0, $0.1, $0.3) }
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        let series = manga.key
        async let chapters = needsChapters ? chapters(of: series) : nil
        var manga = needsDetails ? try await details(of: series) : manga
        if let chapters = try await chapters { manga.chapters = chapters }
        return manga
    }

    private func details(of series: String) async throws -> HonbakoKit.Manga {
        var book = try await server.ask(ServerCall("api/Series/" + series)) { [account, key = server.pictureKey] said, address in
            try KavitaAnswers.series(said, of: account.key, at: address, key: key)
        }
        try await server.ask(ServerCall("api/Series/metadata", ["seriesId": series])) { said, _ in try KavitaAnswers.describe(&book, said) }
        return book
    }

    private func chapters(of series: String) async throws -> [HonbakoKit.Chapter] {
        try await server.ask(ServerCall("api/Series/volumes", ["seriesId": series])) { [key = server.pictureKey] said, address in
            try KavitaAnswers.chapters(said, of: series, at: address, key: key)
        }
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        let (pages, book, address) = try await server.ask(ServerCall("api/Series/chapter", ["chapterId": chapter.key])) { [key = server.pictureKey] said, address in
            _ = try said.needs(\.id.int)
            if KavitaAnswers.isBook(said) { return ([HonbakoKit.Page](), said.files.list?.first, address) }
            let pages = try (0..<max(said.needs(\.pages.int), 0)).compactMap { page in
                URL(string: KavitaAnswers.picture("api/Reader/image", ["chapterId": chapter.key, "page": "\(page)", "apiKey": key, "extractPdf": "true"],
                                                  at: address)).map { HonbakoKit.Page(.at($0)) }
            }
            return (pages, nil, address)
        }
        guard let book else { return pages }
        let version = [book.bytes.int.map(String.init), book.created.text, book.id.int.map(String.init)].compactMap(\.self).joined(separator: "|")
        return try await ServerBook(source: account.key, chapter: chapter.key).pages(version: version) { [server] in
            try server.request(ServerCall("api/Download/chapter", ["chapterId": chapter.key]), to: address)
        }
    }

    func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest { try ServerCall.picture(url) }

    func siteAddress() async throws -> URL? { try account.address() }

    func settingSections() async throws -> [SettingSection] {
        let everything = ["content", "listings", "filters", "settings"]
        let settings = ServerSettings(account: account, name: name, address: address)
        var sections = settings.sections(kind: "server.kavita", like: "https://demo.kavitareader.com", addressRefreshes: ["settings", "listings", "content"])
            + settings.otherAddresses
        sections.append(.init(note: "signIn.apiKey.info", rows: [
            .init("login_key", title: "signIn.apiKey", control: .text(.init(.code, placeholder: "signIn.apiKey")), needs: "server",
                  announces: "login_key", refreshes: everything),
        ]))

        guard let base = try? account.address(), let ways = await KavitaWays(at: base, patience: 5) else { return sections }
        func offer(_ key: String, _ title: String, instead other: String, _ way: Setting.SignIn) {
            guard !account.has(other) else { return }
            sections.append(.init(rows: [
                .init(key, title: title, control: .signIn(way), needs: "server", unless: other, announces: key, refreshes: everything),
            ]))
        }
        if ways.hasPassword { offer("login", "signIn.method.password", instead: "login_oidc", .password()) }
        if ways.hasPage, let page = URL(string: "/oidc/login", relativeTo: base)?.absoluteURL {
            offer("login_oidc", "signIn.useSingleSignOn", instead: "login", .page(page))
        }
        return sections
    }

    func signIn(key: String, username: String, password: String) async throws -> Bool {
        let welcome = await KavitaWelcome.with(name: username, password: password, at: try account.address())
        guard let welcome, welcome.name == username, welcome.isWhole else { return false }
        welcome.keep(in: account)
        account.forget(.typedKey)
        return true
    }

    func signIn(key: String, cookies: [String: String]) async throws -> Bool {
        guard cookies[KavitaWelcome.sessionCookie] != nil,
              let welcome = await KavitaWelcome.with(cookies: cookies, at: try account.address()) else { return false }
        welcome.keep(in: account)
        account.forget(.typedKey)
        return true
    }

    func settingChanged(notification: String) async throws {
        switch notification {
        case "login_key":
            guard let typed = account[.typedKey], !typed.isEmpty else { return account.forget(.apiKey, .token, .refreshToken) }
            guard let welcome = await KavitaWelcome.with(key: typed, at: try account.address()), welcome.token != nil else { return }
            welcome.keep(in: account)
            if welcome.apiKey == nil { account[.apiKey] = typed }
            account.clear("login", "login_oidc")
        case "login" where !account.has("login"): account.forget(.apiKey, .token, .refreshToken)
        case "login_oidc" where !account.has("login_oidc"): account.forget(.apiKey, .cookie)
        default: await ServerSettings.changed(notification, of: account)
        }
    }
}

struct KavitaWays {
    let hasPassword, hasPage: Bool

    init?(at server: URL, patience: TimeInterval? = nil) async {
        guard let said = await ServerCall("api/settings/oidc").ask(server, patience: patience)?.json,
              let hasPage = said.enabled.flag, let isClosed = said.disablePasswordAuthentication.flag else { return nil }
        (self.hasPage, hasPassword) = (hasPage, !isClosed)
    }
}
