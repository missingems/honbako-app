@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite(.serialized)
struct HonbakoSuwayomiContractTests {
    static let user = "reader"
    static let password = "placeholder pass+word"

    struct Harness {
        let key: String
        let server: ContractServer
        let source: HonbakoKit.Source
        var base: String { server.origin + "/suwayomi/" }
        var origin: String { server.origin }

        func close() {
            server.close()
            removeDefaults(prefix: key)
        }

        var graphQLRequests: [ContractServer.Request] { server.requests.filter { $0.graphQL != nil } }
        var operations: [String] { server.requests.map { $0.graphQL?.operationName ?? $0.line } }
    }

    private func makeSuwayomi(name: String = "Contract Suwayomi", handler: @escaping ContractServer.Handler) -> Harness {
        let key = "suwayomi.contract-\(UUID().uuidString.prefix(8).lowercased())"
        let server = ContractServer("suwayomi", handler: handler)
        UserDefaults.standard.set(server.origin + "/suwayomi", forKey: "\(key).server")
        let source = HonbakoKit.Source.suwayomi(key: key, name: name, server: server.origin + "/suwayomi")
        return Harness(key: key, server: server, source: source)
    }

    private func answer(_ operations: [String: ContractServer.Reply], routes: [String: ContractServer.Reply] = [:]) -> ContractServer.Handler {
        { request in
            if let operation = request.graphQL?.operationName, let reply = operations[operation] { return reply }
            return routes["\(request.method) \(request.path)"] ?? .json(#"{"error":"Not Found"}"#, status: 404)
        }
    }

    private func document(_ text: String) -> GraphQLDocument {
        guard let document = GraphQLDocument(text) else {
            Issue.record("Expected GraphQL does not parse: \(text)")
            return GraphQLDocument("{ unparsable }")!
        }
        return document
    }

    private func thrown(_ body: () async throws -> Void) async -> (any Error)? {
        do {
            try await body()
            return nil
        } catch {
            return error
        }
    }

    private func sourceError(_ body: () async throws -> Void) async -> SourceError? {
        await thrown(body) as? SourceError
    }

    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func set(_ values: [String: String], for key: String) {
        for (name, value) in values {
            let key = "\(key).\(name)"
            guard HonbakoSecrets.isSecret(key) else { UserDefaults.standard.set(value, forKey: key); continue }
            HonbakoSecrets.set(value, forKey: key)
        }
    }

    private func stored(_ name: String, _ key: String) -> String? {
        let key = "\(key).\(name)"
        return HonbakoSecrets.isSecret(key) ? HonbakoSecrets.string(forKey: key) : UserDefaults.standard.string(forKey: key)
    }

    static let searchManga = "query HonbakoLibrary($wanted: MangaFilterInput, $key: MangaOrderBy, $way: SortOrder) { mangas(orderByType: $way, orderBy: $key, filter: $wanted, condition: {inLibrary: true}) { nodes { id title author artist thumbnailUrl downloadCount unreadCount inLibraryAt lastReadChapter { lastReadAt } latestFetchedChapter { fetchedAt } latestUploadedChapter { uploadDate } chapters { totalCount } } } }"

    static let mangaUpdate = "query HonbakoSeries($series: Int!) { chapters(orderByType: DESC, orderBy: SOURCE_ORDER, condition: {mangaId: $series}) { nodes { id mangaId sourceOrder chapterNumber name scanlator uploadDate url } } manga(id: $series) { id title author artist genre status description thumbnailUrl realUrl url } }"

    static let pages = "mutation HonbakoChapterPages($chapter: Int!) { fetchChapterPages(input: {chapterId: $chapter}) { pages } }"

    static let categories = "query HonbakoShelves($key: CategoryOrderBy, $way: SortOrder) { categories(orderByType: $way, orderBy: $key) { nodes { name id } } }"

    static let tags = "query HonbakoGenres { mangas(condition: {inLibrary: true}) { nodes { genre } } }"

    static let authMode = "query AUTH_MODE { settings { authMode } }"

    static let login = "mutation HonbakoSignIn($name: String!, $secret: String!) { login(input: {username: $name, password: $secret}) { refreshToken accessToken } }"

    static let refresh = "mutation HonbakoRenewToken($token: String!) { refreshToken(input: {refreshToken: $token}) { accessToken } }"

    @Test("The Suwayomi source description: identity, URLs from <key>.server, configuration, static filters and features")
    func sourceDescription() throws {
        let key = "suwayomi.contract-\(UUID().uuidString.prefix(8).lowercased())"
        defer { removeDefaults(prefix: key) }
        let unconfigured = HonbakoKit.Source.suwayomi(key: key, name: "Shelf", server: "https://ignored.contract.invalid")
        #expect(unconfigured.urls.isEmpty, "urls come only from the <key>.server setting")

        UserDefaults.standard.set("https://books.contract.invalid/suwayomi", forKey: "\(key).server")
        let source = HonbakoKit.Source.suwayomi(key: key, name: "Shelf", server: "https://other.contract.invalid")
        #expect(SuwayomiSource.sourceKeyPrefix == "suwayomi")
        #expect(HonbakoKit.Source.suwayomi(name: "Default", server: "").key == "suwayomi", "the default key is the bare prefix")
        #expect(source.key == key)
        #expect(source.name == "Shelf")
        #expect(source.version == 1)
        #expect(source.languages == ["multi"])
        #expect(source.urls == [URL(string: "https://books.contract.invalid/suwayomi")!], "stored as is, without a trailing slash")
        #expect(source.contentRating == .safe)
        #expect(source.imageUrl == nil)
        #expect(source.provider is SuwayomiSource)
        #expect(source.provider.offersListings)
        let expectedFilters: [HonbakoKit.Filter] = [
            .init("author", NSLocalizedString("filter.author"), .text(placeholder: NSLocalizedString("filter.author.hint"))),
            .init("artist", NSLocalizedString("filter.artist"), .text(placeholder: NSLocalizedString("filter.artist.hint")))
        ]
        #expect(source.fixedFilters == expectedFilters)
    }

    @Test("The artist text filter should be titled ARTIST")
    func artistFilterTitle() {
        let source = HonbakoKit.Source.suwayomi(key: "suwayomi.contract-title", name: "Shelf", server: "")
        #expect(source.fixedFilters.last?.title == NSLocalizedString("filter.artist"))
    }

    private func options(_ ids: [String], _ titles: [String]) -> [HonbakoKit.Filter.Option] {
        zip(ids, titles).map { .init($0, $1) }
    }

    @Test("Library search posts HonbakoLibrary to <server>/api/graphql with JSON headers; the server's path prefix is kept and there is no paging")
    func searchRequestShape() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }

        let result = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(suwayomi.server.lines == ["POST /suwayomi/api/graphql"])
        let request = try #require(suwayomi.server.requests.first)
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Content-Type") == "application/json")
        #expect(request.header("Authorization") == nil)
        #expect(request.header("Cookie") == nil)
        #expect(request.bodyKeys == ["query", "variables"], "no operationName key for library requests")
        #expect(request.graphQL == document(Self.searchManga))
        #expect(jsonEqual(request.graphQLVariables, parseJSON(#"{"key":"IN_LIBRARY_AT","way":"DESC"}"#)),
                "no filter key without filters; the default sort is date added, descending")
        #expect(result.hasNextPage == false)
        #expect(result.entries.map(\.key) == ["11", "12", "13"])

        suwayomi.server.resetRequests()
        let second = try await suwayomi.source.searchBooks(query: nil, page: 3, filters: [])
        #expect(second.hasNextPage == false)
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, request.graphQLVariables), "the page is not sent")
    }

    @Test("Without a <key>.server setting calls fail with NO_SERVER_CONFIGURED before any request; image requests don't need one")
    func noServerConfigured() async throws {
        let server = ContractServer("suwayomi-unused") { _ in .json("{}") }
        defer { server.close() }
        let key = "suwayomi.contract-\(UUID().uuidString.prefix(8).lowercased())"
        defer { removeDefaults(prefix: key) }
        let source = HonbakoKit.Source.suwayomi(key: key, name: "Unset", server: "")
        let manga = HonbakoKit.Manga(sourceKey: key, key: "11", title: "Blue Lantern")
        let chapter = HonbakoKit.Chapter(key: "1103")
        let missing = SourceError.message("error.noServer")
        #expect(await sourceError { _ = try await source.searchBooks(query: "x", page: 1, filters: []) } == missing)
        #expect(await sourceError { _ = try await source.refreshBook(manga: manga, needsDetails: true, needsChapters: true) } == missing)
        #expect(await sourceError { _ = try await source.loadPages(manga: manga, chapter: chapter) } == missing)
        #expect(await sourceError { _ = try await source.availableFilters() } == missing)
        #expect(await sourceError { _ = try await source.siteAddress() } == missing)
        #expect(await sourceError { _ = try await source.signIn(key: "login", username: "a", password: "b") } == missing)
        #expect(try await !source.settingSections().isEmpty, "the settings still open, since that is where the address is put right")
        #expect(throws: SourceError.self) { _ = try SuwayomiServer(key).address() }
        let image = try await source.pictureRequest(url: "https://cdn.contract.invalid/a.jpg", context: nil)
        #expect(image.url?.absoluteString == "https://cdn.contract.invalid/a.jpg")
        #expect(server.requests.isEmpty)
    }

    @Test("siteAddress and serverInUse are <key>.server trimmed, with exactly one trailing slash added when missing")
    func baseUrl() async throws {
        let suwayomi = makeSuwayomi { _ in nil }
        defer { suwayomi.close() }
        #expect(try await suwayomi.source.siteAddress() == URL(string: suwayomi.base))
        UserDefaults.standard.set("  \(suwayomi.origin)/suwayomi/ \n", forKey: "\(suwayomi.key).server")
        #expect(try await suwayomi.source.siteAddress() == URL(string: suwayomi.base))
        #expect(try SuwayomiServer(suwayomi.key).address() == URL(string: suwayomi.base))
        UserDefaults.standard.set("\(suwayomi.origin)/suwayomi//", forKey: "\(suwayomi.key).server")
        #expect(try await suwayomi.source.siteAddress() == URL(string: suwayomi.base), "more slashes are one")
    }

    @Test("Authorisation: the stored cookie, else the stored token as Bearer, else HTTP Basic from the stored login; else nothing")
    func authorisationOrder() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }
        func headers() async throws -> (authorization: String?, cookie: String?) {
            suwayomi.server.resetRequests()
            _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
            let request = try #require(suwayomi.server.requests.last)
            return (request.header("Authorization"), request.header("Cookie"))
        }
        var sent = try await headers()
        #expect(sent.authorization == nil && sent.cookie == nil, "requests are sent without credentials when nothing is stored")

        set(["login.username": Self.user], for: suwayomi.key)
        sent = try await headers()
        #expect(sent.authorization == nil, "Basic needs both a username and a password")

        set(["login.password": Self.password], for: suwayomi.key)
        sent = try await headers()
        #expect(sent.authorization == basicAuth(Self.user, Self.password))

        set(["token": "placeholder.access.token"], for: suwayomi.key)
        sent = try await headers()
        #expect(sent.authorization == "Bearer placeholder.access.token")

        set(["cookie": "JSESSIONID=placeholder-session"], for: suwayomi.key)
        sent = try await headers()
        #expect(sent.cookie == "JSESSIONID=placeholder-session")
        #expect(sent.authorization == nil, "the cookie replaces every Authorization header")
    }

    @Test("A search query matches title, url, artist, author or description, case-insensitively, as the first and-condition")
    func searchQuery() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }
        _ = try await suwayomi.source.searchBooks(query: " Lantern", page: 1, filters: [])
        let expected = #"""
            {"wanted":{"and":[{"or":[
              {"title":{"includesInsensitive":" Lantern"}},
              {"url":{"includesInsensitive":" Lantern"}},
              {"artist":{"includesInsensitive":" Lantern"}},
              {"author":{"includesInsensitive":" Lantern"}},
              {"description":{"includesInsensitive":" Lantern"}}
            ]}]},"key":"IN_LIBRARY_AT","way":"DESC"}
            """#
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(expected)), "the query is sent untrimmed")

        suwayomi.server.resetRequests()
        _ = try await suwayomi.source.searchBooks(query: "", page: 1, filters: [])
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(#"{"key":"IN_LIBRARY_AT","way":"DESC"}"#)),
                "an empty query adds nothing")
    }

    @Test("Filters become and-conditions in filter order: text, status in/notEqualToAny, genres, category id or isNull; unknown ids are ignored")
    func searchFilters() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }
        let filters: [HonbakoKit.FilterValue] = [
            .text(id: "author", value: "Mori"),
            .text(id: "artist", value: "Sato"),
            .text(id: "publisher", value: "ignored"),
            .multiselect(id: "status", included: ["ONGOING", "bogus"], excluded: ["CANCELLED"]),
            .multiselect(id: "genre", included: ["Drama"], excluded: ["Horror", "Gore"]),
            .multiselect(id: "other", included: ["x"], excluded: []),
            .select(id: "category", value: "5"),
            .select(id: "genre", value: "Fantasy"),
            .select(id: "category", value: "0"),
            .select(id: "category", value: ""),
            .select(id: "other", value: "x")
        ]
        _ = try await suwayomi.source.searchBooks(query: "lantern", page: 1, filters: filters)
        let expected = #"""
            {"wanted":{"and":[
              {"or":[{"title":{"includesInsensitive":"lantern"}},{"url":{"includesInsensitive":"lantern"}},{"artist":{"includesInsensitive":"lantern"}},{"author":{"includesInsensitive":"lantern"}},{"description":{"includesInsensitive":"lantern"}}]},
              {"author":{"includesInsensitive":"Mori"}},
              {"artist":{"includesInsensitive":"Sato"}},
              {"status":{"in":["ONGOING"]}},
              {"status":{"notEqualToAny":["CANCELLED"]}},
              {"genre":{"includesInsensitive":"Drama"}},
              {"genre":{"notIncludesInsensitive":"Horror"}},
              {"genre":{"notIncludesInsensitive":"Gore"}},
              {"categoryId":{"equalTo":5}},
              {"genre":{"includesInsensitive":"Fantasy"}},
              {"categoryId":{"isNull":true}},
              {}
            ]},"key":"IN_LIBRARY_AT","way":"DESC"}
            """#
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(expected)),
                "status ids the server doesn't know are dropped; the All category (id \"\") adds an empty condition")

        suwayomi.server.resetRequests()
        _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [
            .multiselect(id: "status", included: ["bogus"], excluded: []),
            .multiselect(id: "genre", included: [], excluded: [])
        ])
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(#"{"key":"IN_LIBRARY_AT","way":"DESC"}"#)),
                "filters that add no condition leave the filter out")
    }

    @Test("Sorting by title, date added and last fetched is done by the server", arguments: [
        (2, true, "TITLE", "ASC"), (2, false, "TITLE", "DESC"),
        (3, true, "IN_LIBRARY_AT", "ASC"), (3, false, "IN_LIBRARY_AT", "DESC"),
        (5, true, "LAST_FETCHED_AT", "ASC"), (5, false, "LAST_FETCHED_AT", "DESC"),
        (9, true, "IN_LIBRARY_AT", "ASC"), (-1, false, "IN_LIBRARY_AT", "DESC")
    ])
    func serverSort(index: Int, ascending: Bool, orderBy: String, orderByType: String) async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }
        let result = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [.sort(.init(index: index, ascending: ascending))])
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(#"{"key":"\#(orderBy)","way":"\#(orderByType)"}"#)),
                "an index out of range keeps date added but takes the direction")
        #expect(result.entries.map(\.key) == ["11", "12", "13"], "the server's order is kept")
    }

    @Test("Sorting by unread, total chapters, last read and latest upload is done locally after an unsorted request", arguments: [
        (0, true, ["13", "11", "12"]), (0, false, ["12", "11", "13"]),
        (1, true, ["12", "11", "13"]), (1, false, ["13", "11", "12"]),
        (4, true, ["13", "12", "11"]), (4, false, ["11", "12", "13"]),
        (6, true, ["12", "13", "11"]), (6, false, ["11", "13", "12"])
    ])
    func localSort(index: Int, ascending: Bool, keys: [String]) async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }
        let result = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [.sort(.init(index: index, ascending: ascending))])
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON("{}")), "no key or way")
        #expect(result.entries.map(\.key) == keys)
    }

    @Test("Library entries: key is the manga id; covers resolve against the server; nodes without an id or title are dropped")
    func libraryEntries() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoLibrary": .fixture("suwayomi-library")]))
        defer { suwayomi.close() }
        let result = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(result.entries.allSatisfy { $0.sourceKey == suwayomi.key })
        #expect(result.entries.map(MangaShape.init) == [
            MangaShape(key: "11", title: "Blue Lantern", cover: suwayomi.origin + "/api/v1/manga/11/thumbnail",
                       authors: ["Aki Mori"], artists: ["Ren Sato"], url: nil),
            MangaShape(key: "12", title: "Clockwork Garden", cover: "https://covers.example.test/clockwork.jpg", url: nil),
            MangaShape(key: "13", title: "Amber Road", cover: nil, authors: ["Mina Kurosawa"], artists: [""], url: nil)
        ])
        #expect(result.entries.allSatisfy { $0.status == .unknown && ($0.tags ?? []).isEmpty }, "the search doesn't ask for status or genres")
    }

    @Test("Details and chapters come from one HonbakoSeries request; realUrl wins over url; chapters keep the server's order")
    func mangaUpdate() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoSeries": .fixture("suwayomi-manga-update")]))
        defer { suwayomi.close() }
        let manga = HonbakoKit.Manga(sourceKey: suwayomi.key, key: "11", title: "Old Title")
        let updated = try await suwayomi.source.refreshBook(manga: manga, needsDetails: true, needsChapters: true)

        #expect(suwayomi.server.lines == ["POST /suwayomi/api/graphql"])
        let request = try #require(suwayomi.server.requests.first)
        #expect(request.graphQL == document(Self.mangaUpdate))
        #expect(jsonEqual(request.graphQLVariables, parseJSON(#"{"series":11}"#)), "the key is sent as an integer")

        #expect(updated.sourceKey == suwayomi.key)
        #expect(MangaShape(updated) == MangaShape(
            key: "11", title: "Blue Lantern", cover: suwayomi.origin + "/api/v1/manga/11/thumbnail",
            authors: ["Aki Mori"], artists: ["Ren Sato"], summary: "A lantern that never goes out.\nSecond line.",
            url: "https://books.example.test/series/blue-lantern", tags: ["Fantasy", "Drama"], status: .ongoing
        ))
        let chapters = try #require(updated.chapters)
        #expect(chapters.map(ChapterShape.init) == [
            ChapterShape(key: "1103", title: "Chapter 3: Embers", chapter: 3, volume: nil, date: date(1_714_900_000),
                         scanlators: ["Lamplight Scans"], url: suwayomi.origin + "/series/blue-lantern/3", language: nil, thumbnail: nil),
            ChapterShape(key: "1102", title: nil, chapter: 2.5, volume: nil, date: date(1_714_800_000),
                         url: "https://books.example.test/series/blue-lantern/2.5", language: nil, thumbnail: nil),
            ChapterShape(key: "1101", title: nil, chapter: -1, volume: nil, date: date(0), url: nil, language: nil, thumbnail: nil)
        ], "millisecond and second timestamps both parse; 0 is 1970; -1 (no number) is kept; empty names and scanlators are dropped")
        #expect(chapters.allSatisfy { $0.volumeNumber == nil && $0.language == nil && $0.thumbnail == nil })
    }

    @Test("needsDetails and needsChapters pick what is merged; the same request is sent either way; a non-numeric key is INVALID_KEY")
    func mangaUpdateFlags() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoSeries": .fixture("suwayomi-manga-update")]))
        defer { suwayomi.close() }
        let manga = HonbakoKit.Manga(sourceKey: suwayomi.key, key: "11", title: "Old Title")

        let chaptersOnly = try await suwayomi.source.refreshBook(manga: manga, needsDetails: false, needsChapters: true)
        #expect(chaptersOnly.title == "Old Title")
        #expect(chaptersOnly.chapters?.map(\.key) == ["1103", "1102", "1101"])

        let detailsOnly = try await suwayomi.source.refreshBook(manga: manga, needsDetails: true, needsChapters: false)
        #expect(detailsOnly.title == "Blue Lantern")
        #expect(detailsOnly.chapters == nil)

        _ = try await suwayomi.source.refreshBook(manga: manga, needsDetails: false, needsChapters: false)
        #expect(suwayomi.server.requests.count == 3)
        #expect(Set(suwayomi.server.requests.compactMap { $0.graphQL?.canonical }).count == 1)

        suwayomi.server.resetRequests()
        let bad = HonbakoKit.Manga(sourceKey: suwayomi.key, key: "blue-lantern", title: "x")
        #expect(await sourceError { _ = try await suwayomi.source.refreshBook(manga: bad, needsDetails: true, needsChapters: true) }
                == .message("error.invalidItem"))
        #expect(suwayomi.server.requests.isEmpty)
    }

    @Test("Server statuses map to publishing statuses", arguments: [
        ("\"ONGOING\"", HonbakoKit.PublishingStatus.ongoing),
        ("\"COMPLETED\"", .completed),
        ("\"PUBLISHING_FINISHED\"", .completed),
        ("\"CANCELLED\"", .cancelled),
        ("\"HIATUS\"", .hiatus),
        ("\"ON_HIATUS\"", .hiatus),
        ("\"LICENSED\"", .unknown),
        ("\"UNKNOWN\"", .unknown),
        ("null", .unknown)
    ])
    func statusMapping(status: String, expected: HonbakoKit.PublishingStatus) async throws {
        let body = #"{"data":{"manga":{"id":11,"title":"T","status":\#(status)},"chapters":{"nodes":[]}}}"#
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoSeries": .json(body)]))
        defer { suwayomi.close() }
        let manga = HonbakoKit.Manga(sourceKey: suwayomi.key, key: "11", title: "T")
        let updated = try await suwayomi.source.refreshBook(manga: manga, needsDetails: true, needsChapters: false)
        #expect(updated.status == expected)
    }

    @Test("ON_HIATUS, the server's hiatus status, should map to hiatus")
    func hiatusStatus() async throws {
        let body = #"{"data":{"manga":{"id":11,"title":"T","status":"ON_HIATUS"},"chapters":{"nodes":[]}}}"#
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoSeries": .json(body)]))
        defer { suwayomi.close() }
        let updated = try await suwayomi.source.refreshBook(
            manga: HonbakoKit.Manga(sourceKey: suwayomi.key, key: "11", title: "T"), needsDetails: true, needsChapters: false)
        #expect(updated.status == .hiatus)
    }

    @Test("Page list: the HonbakoChapterPages mutation makes the server fetch the chapter; each page path resolves against the server")
    func pageList() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["HonbakoChapterPages": .fixture("suwayomi-pages")]))
        defer { suwayomi.close() }
        let manga = HonbakoKit.Manga(sourceKey: suwayomi.key, key: "11", title: "Blue Lantern")
        let pages = try await suwayomi.source.loadPages(manga: manga, chapter: .init(key: "1103"))
        let request = try #require(suwayomi.server.requests.first)
        #expect(request.line == "POST /suwayomi/api/graphql")
        #expect(request.graphQL == document(Self.pages))
        #expect(request.graphQL?.operationType == "mutation")
        #expect(jsonEqual(request.graphQLVariables, parseJSON(#"{"chapter":1103}"#)))
        #expect(pageURLs(pages) == [
            suwayomi.origin + "/api/v1/manga/11/chapter/3/page/0",
            suwayomi.base + "api/v1/manga/11/chapter/3/page/1",
            "https://cdn.example.test/blue-lantern/3/2.webp"
        ])

        suwayomi.server.resetRequests()
        #expect(await sourceError { _ = try await suwayomi.source.loadPages(manga: manga, chapter: .init(key: "c1103")) } == .message("error.invalidItem"))
        #expect(suwayomi.server.requests.isEmpty)
    }

    @Test("Image requests are GETs of the URL with Accept: image/* and the same credentials as API requests; an unparsable URL is INVALID_URL")
    func imageRequests() async throws {
        let suwayomi = makeSuwayomi { _ in nil }
        defer { suwayomi.close() }
        let url = suwayomi.origin + "/api/v1/manga/11/chapter/3/page/0"
        var request = try await suwayomi.source.pictureRequest(url: url, context: nil)
        #expect(request.url?.absoluteString == url)
        #expect((request.httpMethod ?? "GET") == "GET")
        #expect(request.allHTTPHeaderFields == ["Accept": "image/*"])

        set(["login.username": Self.user, "login.password": Self.password], for: suwayomi.key)
        request = try await suwayomi.source.pictureRequest(url: url, context: nil)
        #expect(request.allHTTPHeaderFields == ["Accept": "image/*", "Authorization": basicAuth(Self.user, Self.password)])
        set(["token": "placeholder.access.token"], for: suwayomi.key)
        request = try await suwayomi.source.pictureRequest(url: url, context: nil)
        #expect(request.allHTTPHeaderFields == ["Accept": "image/*", "Authorization": "Bearer placeholder.access.token"])
        set(["cookie": "JSESSIONID=placeholder-session"], for: suwayomi.key)
        request = try await suwayomi.source.pictureRequest(url: url, context: nil)
        #expect(request.allHTTPHeaderFields == ["Accept": "image/*", "Cookie": "JSESSIONID=placeholder-session"])

        #expect(await sourceError { _ = try await suwayomi.source.pictureRequest(url: "", context: nil) } == .message("error.invalidAddress"))
        #expect(suwayomi.server.requests.isEmpty)
    }

    @Test("Listings: none are offered and any listing is an empty last page, without a request")
    func listings() async throws {
        let suwayomi = makeSuwayomi { _ in .fixture("suwayomi-library") }
        defer { suwayomi.close() }
        #expect(try await suwayomi.source.availableListings().isEmpty)
        let page = try await suwayomi.source.browseBooks(listing: .init(id: "library", name: "Library"), page: 1)
        #expect(page.entries.isEmpty)
        #expect(page.hasNextPage == false)
        #expect(suwayomi.server.requests.isEmpty)
    }

    @Test("Dynamic filters: sort and status, then categories (when there are two or more) and the library's genres (when there are any)")
    func dynamicFilters() async throws {
        let suwayomi = makeSuwayomi(handler: answer([
            "HonbakoShelves": .fixture("suwayomi-categories"),
            "HonbakoGenres": .fixture("suwayomi-tags")
        ]))
        defer { suwayomi.close() }
        let filters = try await suwayomi.source.availableFilters()

        #expect(suwayomi.server.requests.count == 2)
        #expect(Set(suwayomi.operations) == ["HonbakoShelves", "HonbakoGenres"], "the two requests run concurrently")
        let categories = try #require(suwayomi.server.requests.first { $0.graphQL?.operationName == "HonbakoShelves" })
        #expect(categories.graphQL == document(Self.categories))
        #expect(jsonEqual(categories.graphQLVariables, parseJSON(#"{"key":"ORDER","way":"ASC"}"#)))
        let tags = try #require(suwayomi.server.requests.first { $0.graphQL?.operationName == "HonbakoGenres" })
        #expect(tags.graphQL == document(Self.tags))
        #expect(tags.graphQLVariables == nil && tags.bodyKeys == ["query"])

        let statusKeys = ["general.unknown", "status.ongoing", "status.complete", "status.licensed", "status.fullyPublished", "status.stopped", "status.paused"]
        let expected: [HonbakoKit.Filter] = suwayomi.source.fixedFilters + [
            .init("sort", NSLocalizedString("sort.title"), .sort(["sort.unreadCount", "sort.chapterCount", "sort.seriesTitle", "sort.added", "sort.lastRead", "sort.updated", "sort.chapterAdded"].map { NSLocalizedString($0) }, initial: .init(index: 3, ascending: false))),
            .init("status", NSLocalizedString("status.title"), .pickAny(options(["UNKNOWN", "ONGOING", "COMPLETED", "LICENSED", "PUBLISHING_FINISHED", "CANCELLED", "ON_HIATUS"], statusKeys.map { NSLocalizedString($0) }), canExclude: true)),
            .init("category", NSLocalizedString("filter.category"), .pickOne(options(["", "0", "2", "5"], [NSLocalizedString("general.all"), NSLocalizedString("general.none"), "Reading", "Finished"]))),
            .init("genre", NSLocalizedString("filter.tag"), .pickAny(options(["Action", "comedy", "Drama"], ["Action", "comedy", "Drama"]), canExclude: true))
        ]
        #expect(filters == expected, "genres are the library's distinct genres, sorted case-insensitively")
    }

    @Test("One category hides the category filter, no genres hide the genre filter; either request failing fails the call")
    func dynamicFilterThresholds() async throws {
        let suwayomi = makeSuwayomi(handler: answer([
            "HonbakoShelves": .json(#"{"data":{"categories":{"nodes":[{"id":0,"name":"Default"}]}}}"#),
            "HonbakoGenres": .json(#"{"data":{"mangas":{"nodes":[{"genre":null}]}}}"#)
        ]))
        defer { suwayomi.close() }
        let filters = try await suwayomi.source.availableFilters()
        #expect(filters.map(\.id) == ["author", "artist", "sort", "status"])

        suwayomi.server.replace(handler: answer([
            "HonbakoShelves": .json(#"{"data":null,"errors":[{"message":"Exception while fetching data (/categories) : boom"}]}"#),
            "HonbakoGenres": .fixture("suwayomi-tags")
        ]))
        #expect(await sourceError { _ = try await suwayomi.source.availableFilters() } == .message("boom"))
        suwayomi.server.replace(handler: answer(["HonbakoShelves": .fixture("suwayomi-categories")]))
        #expect(await thrown { _ = try await suwayomi.source.availableFilters() } != nil)
    }

    private func expectedSettings(name: String, server: String, login: Bool) -> [SettingSection] {
        [
            .init("server.name", note: "server.name.info", rows: [
                .init("name", control: .text(.init(.name, placeholder: "server.suwayomi"), initial: name), announces: "name_change"),
            ]),
            .init("server.address", note: "server.address.info", rows: [
                .init("server", control: .text(.init(.webAddress, placeholder: "http://127.0.0.1:4567"), initial: server),
                      announces: "server_change", refreshes: ["settings", "content"]),
            ]),
        ] + (login ? [
            .init(rows: [
                .init("login", title: "signIn.title", control: .signIn(.password()), needs: "server", announces: "login",
                      refreshes: ["content", "filters"]),
            ]),
        ] : [])
    }

    @Test("Settings: name and server, plus a basic login item when logged in or when the server's probe finds a login mode")
    func settings() async throws {
        let suwayomi = makeSuwayomi(name: "My Suwayomi", handler: answer(
            ["AUTH_MODE": .fixture("suwayomi-auth-mode-none")],
            routes: ["GET /suwayomi/": ContractServer.Reply(status: 200, body: Data("<html></html>".utf8), headers: ["Content-Type": "text/html"])]
        ))
        defer { suwayomi.close() }
        let configured = suwayomi.origin + "/suwayomi"

        #expect(try await suwayomi.source.settingSections() == expectedSettings(name: "My Suwayomi", server: configured, login: false))
        #expect(suwayomi.server.lines == ["GET /suwayomi/", "POST /suwayomi/api/graphql"], "the probe GETs the server root with a trailing slash")
        let probe = suwayomi.server.requests[0]
        #expect(probe.header("Accept") == "application/json")
        #expect(probe.header("Authorization") == nil)
        let mode = suwayomi.server.requests[1]
        #expect(mode.graphQL == document(Self.authMode))
        #expect(mode.graphQLOperationNameField == "AUTH_MODE")
        #expect(mode.bodyKeys == ["operationName", "query"])
        #expect(mode.header("Content-Type") == "application/json")

        suwayomi.server.replace(handler: answer([:], routes: ["GET /suwayomi/": .json("", status: 401)]))
        #expect(try await suwayomi.source.settingSections() == expectedSettings(name: "My Suwayomi", server: configured, login: true))

        suwayomi.server.replace { _ in nil }
        #expect(try await suwayomi.source.settingSections() == expectedSettings(name: "My Suwayomi", server: configured, login: false))

        UserDefaults.standard.set("logged_in", forKey: "\(suwayomi.key).login")
        suwayomi.server.resetRequests()
        #expect(try await suwayomi.source.settingSections() == expectedSettings(name: "My Suwayomi", server: configured, login: true))
        #expect(suwayomi.server.requests.isEmpty)
    }

    private func describe(_ type: SuwayomiDoor.Lock?) -> String {
        switch type {
            case .some(.none): "none"
            case .some(.basic): "basic"
            case .some(.form): "simple"
            case .some(.tokens): "ui"
            case nil: "nil"
        }
    }

    @Test("The lock: GraphQL can identify a server with a web UI or a 404 root, while login redirects and HTTP challenges retain their own modes", arguments: [
        (200, nil as String?, #"{"data":{"settings":{"authMode":"NONE"}}}"# as String?, 200, "none"),
        (204, nil, #"{"data":{"settings":{"authMode":"NONE"}}}"#, 200, "none"),
        (404, nil, #"{"data":{"settings":{"authMode":"NONE"}}}"#, 200, "none"),
        (404, nil, nil, 404, "nil"),
        (404, nil, #"{"data":null,"errors":[{"message":"Exception while fetching data (/settings) : suwayomi.tachidesk.server.user.UnauthorizedException"}]}"#, 200, "ui"),
        (404, nil, #"{"errors":[{"message":"unauthorized"}]}"#, 200, "nil"),
        (404, nil, #"{"data":{"settings":null}}"#, 200, "nil"),
        (404, nil, #"{"data":{"viewer":{"id":1}}}"#, 200, "nil"),
        (200, nil, #"{"data":null,"errors":[{"message":"Exception while fetching data (/settings) : suwayomi.tachidesk.server.user.UnauthorizedException"}]}"#, 200, "ui"),
        (200, nil, #"{"errors":[{"message":"unauthorized"}]}"#, 200, "ui"),
        (200, nil, #"{"data":{"settings":{"authMode":"BASIC_AUTH"}}}"#, 200, "nil"),
        (200, nil, #"{"data":{"settings":{"authMode":"NONE"}}}"#, 503, "nil"),
        (200, nil, nil, 200, "nil"),
        (401, nil, nil, 200, "basic"),
        (302, "/suwayomi/login.html", nil, 200, "simple"),
        (303, "http://elsewhere.contract.invalid/app/login.html?next=1", nil, 200, "simple"),
        (302, "/suwayomi/welcome", nil, 200, "nil"),
        (403, nil, nil, 200, "nil"),
        (500, nil, nil, 200, "nil")
    ])
    func loginType(status: Int, location: String?, modeBody: String?, modeStatus: Int, expected: String) async throws {
        let server = ContractServer("suwayomi-probe") { request in
            if request.method == "GET" {
                var reply = ContractServer.Reply.empty(status: status)
                if let location { reply.headers["Location"] = location }
                return reply
            }
            if request.graphQL?.operationName == "AUTH_MODE", let modeBody { return .json(modeBody, status: modeStatus) }
            return .json("<html>", status: 404)
        }
        defer { server.close() }
        let type = await SuwayomiDoor(server.url("/suwayomi"))?.lock()
        #expect(describe(type) == expected)
        #expect(server.requests.first?.line == "GET /suwayomi/")
        if (200..<300).contains(status) || status == 404 {
            #expect(server.requests.last?.graphQL?.operationName == "AUTH_MODE")
        } else {
            #expect(server.requests.count == 1)
        }
    }

    @Test("The lock: an unreachable server or an address that is not a server URL is nil; a given session is used for every request")
    func loginTypeEdges() async throws {
        let server = ContractServer("suwayomi-probe") { _ in nil }
        defer { server.close() }
        #expect(await SuwayomiDoor(server.url("/suwayomi"))?.lock() == nil)
        #expect(await SuwayomiDoor(server.url("/suwayomi?token=1"))?.lock() == nil)
        #expect(server.requests.count == 1, "the address with a query is rejected before any request")

        server.replace(handler: answer(["AUTH_MODE": .fixture("suwayomi-auth-mode-none")], routes: ["GET /": .empty()]))
        let session = URLSession(configuration: .default)
        defer { session.invalidateAndCancel() }
        #expect(describe(await SuwayomiDoor(server.url(""), session: session)?.lock()) == "none")
        #expect(Array(server.lines.suffix(2)) == ["GET /", "POST /api/graphql"])
    }

    @Test("Signing in with no auth mode succeeds with no cookie or tokens; with basic auth it GETs the root with the credentials")
    func checkLoginNoneAndBasic() async throws {
        let server = ContractServer("suwayomi-login", handler: answer(["AUTH_MODE": .fixture("suwayomi-auth-mode-none")], routes: ["GET /suwayomi/": .empty()]))
        defer { server.close() }
        let none = try #require(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, Self.password))
        #expect(none.cookie == nil && none.token == nil && none.refreshToken == nil)
        #expect(server.lines == ["GET /suwayomi/", "POST /suwayomi/api/graphql"], "nothing beyond the probe")

        server.replace { request in
            request.header("Authorization") == basicAuth(Self.user, Self.password) ? .empty() : .empty(status: 401)
        }
        server.resetRequests()
        let basic = try #require(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, Self.password))
        #expect(basic.cookie == nil && basic.token == nil && basic.refreshToken == nil)
        #expect(server.lines == ["GET /suwayomi/", "GET /suwayomi/"])
        let check = server.requests[1]
        #expect(check.header("Authorization") == basicAuth(Self.user, Self.password))
        #expect(check.header("Accept") == "application/json")

        #expect(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, "wrong") == nil)
        server.replace { _ in nil }
        #expect(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, Self.password) == nil)
    }

    @Test("Signing in with simple login posts user/pass to login.html and needs a 303 back to the server root and a cookie")
    func checkLoginSimple() async throws {
        let server = ContractServer("suwayomi-login") { request in
            switch request.line {
                case "GET /suwayomi/": ContractServer.Reply(status: 302, body: Data(), headers: ["Location": "/suwayomi/login.html"])
                case "POST /suwayomi/login.html":
                    ContractServer.Reply(status: 303, body: Data(), headers: ["Location": "/suwayomi/", "Set-Cookie": "JSESSIONID=placeholder-session; Path=/suwayomi; HttpOnly"])
                default: nil
            }
        }
        defer { server.close() }
        let login = try #require(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: "reader+1", Self.password))
        #expect(login.cookie == "JSESSIONID=placeholder-session")
        #expect(login.token == nil && login.refreshToken == nil)
        let post = try #require(server.requests.last)
        #expect(post.line == "POST /suwayomi/login.html")
        #expect(post.header("Content-Type") == "application/x-www-form-urlencoded")
        #expect(post.body.flatMap { String(data: $0, encoding: .utf8) } == "user=reader%2B1&pass=placeholder%20pass%2Bword",
                "form fields percent-encoded, with + sent as %2B")

        server.replace { request in
            request.method == "GET"
                ? ContractServer.Reply(status: 302, body: Data(), headers: ["Location": "/suwayomi/login.html"])
                : ContractServer.Reply(status: 200, body: Data("Invalid".utf8), headers: ["Set-Cookie": "JSESSIONID=rejected; Path=/"])
        }
        #expect(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, "wrong") == nil,
                "an error page with a cookie is not a login")
    }

    @Test("Signing in with UI login sends the HonbakoSignIn mutation and needs both tokens back")
    func checkLoginUI() async throws {
        let server = ContractServer("suwayomi-login", handler: answer(
            ["AUTH_MODE": .fixture("suwayomi-error-unauthorized"), "HonbakoSignIn": .fixture("suwayomi-login")],
            routes: ["GET /suwayomi/": .empty()]
        ))
        defer { server.close() }
        let login = try #require(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, Self.password))
        #expect(login.token == "placeholder.access.token")
        #expect(login.refreshToken == "placeholder.refresh.token")
        #expect(login.cookie == nil)
        let request = try #require(server.requests.last)
        #expect(request.line == "POST /suwayomi/api/graphql")
        #expect(request.graphQL == document(Self.login))
        #expect(request.graphQLOperationNameField == "HonbakoSignIn")
        #expect(jsonEqual(request.graphQLVariables, parseJSON(#"{"name":"reader","secret":"placeholder pass+word"}"#)))
        #expect(request.header("Authorization") == nil)

        server.replace(handler: answer(
            ["AUTH_MODE": .fixture("suwayomi-error-unauthorized"),
             "HonbakoSignIn": .json(#"{"data":{"login":{"accessToken":"placeholder.access.token","refreshToken":null}}}"#)],
            routes: ["GET /suwayomi/": .empty()]
        ))
        #expect(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, Self.password) == nil)
        server.replace(handler: answer(
            ["AUTH_MODE": .fixture("suwayomi-error-unauthorized"), "HonbakoSignIn": .fixture("suwayomi-login", status: 500)],
            routes: ["GET /suwayomi/": .empty()]
        ))
        #expect(await SuwayomiDoor(server.url("/suwayomi"))?.enter(as: Self.user, Self.password) == nil,
                "the login mutation needs a 2xx answer")
    }

    @Test("signIn probes the configured server, then stores the cookie or the token pair it got; the credentials are not stored")
    func signIn() async throws {
        let suwayomi = makeSuwayomi(handler: answer(
            ["AUTH_MODE": .fixture("suwayomi-error-unauthorized"), "HonbakoSignIn": .fixture("suwayomi-login")],
            routes: ["GET /suwayomi/": .empty()]
        ))
        defer { suwayomi.close() }
        #expect(try await suwayomi.source.signIn(key: "login", username: Self.user, password: Self.password))
        #expect(stored("token", suwayomi.key) == "placeholder.access.token")
        #expect(stored("refreshToken", suwayomi.key) == "placeholder.refresh.token")
        #expect(stored("cookie", suwayomi.key) == nil)
        #expect(stored("login.username", suwayomi.key) == nil && stored("login.password", suwayomi.key) == nil && stored("login", suwayomi.key) == nil,
                "the settings screen stores the credentials and the login marker after a true result")

        removeDefaults(prefix: suwayomi.key)
        UserDefaults.standard.set(suwayomi.origin + "/suwayomi", forKey: "\(suwayomi.key).server")
        suwayomi.server.replace { request in
            switch request.line {
                case "GET /suwayomi/": ContractServer.Reply(status: 302, body: Data(), headers: ["Location": "/suwayomi/login.html"])
                case "POST /suwayomi/login.html": ContractServer.Reply(status: 303, body: Data(), headers: ["Location": "/suwayomi", "Set-Cookie": "JSESSIONID=placeholder-session"])
                default: nil
            }
        }
        #expect(try await suwayomi.source.signIn(key: "login", username: Self.user, password: Self.password))
        #expect(stored("cookie", suwayomi.key) == "JSESSIONID=placeholder-session")
        #expect(stored("token", suwayomi.key) == nil)

        removeDefaults(prefix: suwayomi.key)
        UserDefaults.standard.set(suwayomi.origin + "/suwayomi", forKey: "\(suwayomi.key).server")
        suwayomi.server.replace(handler: answer(["AUTH_MODE": .fixture("suwayomi-auth-mode-none")], routes: ["GET /suwayomi/": .empty()]))
        #expect(try await suwayomi.source.signIn(key: "login", username: Self.user, password: Self.password), "no auth mode accepts anything")
        #expect(stored("cookie", suwayomi.key) == nil && stored("token", suwayomi.key) == nil)

        suwayomi.server.replace { request in request.line == "GET /suwayomi/" ? .empty(status: 401) : nil }
        #expect(try await suwayomi.source.signIn(key: "login", username: Self.user, password: Self.password) == false)
        suwayomi.server.replace { _ in nil }
        #expect(try await suwayomi.source.signIn(key: "login", username: Self.user, password: Self.password) == false)
        #expect(stored("cookie", suwayomi.key) == nil && stored("token", suwayomi.key) == nil && stored("refreshToken", suwayomi.key) == nil)
    }

    @Test("An Unauthorized GraphQL error refreshes the token with HonbakoRenewToken (sent with the old token), stores it and retries once")
    func tokenRefresh() async throws {
        let suwayomi = makeSuwayomi { request in
            switch request.graphQL?.operationName {
                case "HonbakoLibrary":
                    request.header("Authorization") == "Bearer placeholder.access.token.renewed"
                        ? .fixture("suwayomi-library") : .fixture("suwayomi-error-unauthorized")
                case "HonbakoRenewToken": .fixture("suwayomi-refresh")
                default: nil
            }
        }
        defer { suwayomi.close() }
        set(["token": "placeholder.access.token", "refreshToken": "placeholder.refresh.token"], for: suwayomi.key)
        let result = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(result.entries.count == 3)
        #expect(suwayomi.operations == ["HonbakoLibrary", "HonbakoRenewToken", "HonbakoLibrary"])
        let refresh = suwayomi.server.requests[1]
        #expect(refresh.line == "POST /suwayomi/api/graphql")
        #expect(refresh.graphQL == document(Self.refresh))
        #expect(refresh.graphQLOperationNameField == "HonbakoRenewToken")
        #expect(jsonEqual(refresh.graphQLVariables, parseJSON(#"{"token":"placeholder.refresh.token"}"#)))
        #expect(refresh.header("Authorization") == "Bearer placeholder.access.token", "the refresh carries the credentials that just failed")
        #expect(stored("token", suwayomi.key) == "placeholder.access.token.renewed")
        #expect(stored("refreshToken", suwayomi.key) == "placeholder.refresh.token", "the refresh token is kept")
    }

    @Test("A refused cookie is dropped once the token is refreshed, so the next request goes out with the token")
    func refusedCookieDropped() async throws {
        let suwayomi = makeSuwayomi { request in
            switch request.graphQL?.operationName {
                case "HonbakoLibrary":
                    request.header("Authorization") == "Bearer placeholder.access.token.renewed" && request.header("Cookie") == nil
                        ? .fixture("suwayomi-library") : .fixture("suwayomi-error-unauthorized")
                case "HonbakoRenewToken": .fixture("suwayomi-refresh")
                default: nil
            }
        }
        defer { suwayomi.close() }
        set(["cookie": "JSESSIONID=expired-session", "refreshToken": "placeholder.refresh.token"], for: suwayomi.key)
        _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(suwayomi.operations == ["HonbakoLibrary", "HonbakoRenewToken", "HonbakoLibrary"])
        #expect(stored("cookie", suwayomi.key) == nil)
        suwayomi.server.resetRequests()
        _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(suwayomi.operations == ["HonbakoLibrary"], "no refresh once the cookie is gone")
    }

    @Test("Re-authentication that fails, finds nothing to use, or is answered Unauthorized again ends in NOT_LOGGED_IN")
    func reauthenticationFailures() async throws {
        let notLoggedIn = SourceError.message("error.notSignedIn")
        let suwayomi = makeSuwayomi { request in
            switch request.graphQL?.operationName {
                case "HonbakoLibrary": .json(#"{"data":null,"errors":[{"message":"unauthorized"}]}"#)
                case "HonbakoRenewToken": .fixture("suwayomi-refresh")
                default: nil
            }
        }
        defer { suwayomi.close() }
        #expect(await sourceError { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) } == notLoggedIn)
        #expect(suwayomi.operations == ["HonbakoLibrary"], "the match on Unauthorized is case-insensitive")

        set(["login.username": Self.user, "login.password": Self.password], for: suwayomi.key)
        suwayomi.server.resetRequests()
        #expect(await sourceError { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) } == notLoggedIn)
        #expect(suwayomi.operations == ["HonbakoLibrary"])

        set(["token": "placeholder.access.token", "refreshToken": "placeholder.refresh.token"], for: suwayomi.key)
        suwayomi.server.resetRequests()
        #expect(await sourceError { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) } == notLoggedIn)
        #expect(suwayomi.operations == ["HonbakoLibrary", "HonbakoRenewToken", "HonbakoLibrary"])
        #expect(stored("token", suwayomi.key) == "placeholder.access.token.renewed")

        suwayomi.server.replace { _ in .fixture("suwayomi-error-unauthorized") }
        suwayomi.server.resetRequests()
        #expect(await sourceError { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) } == notLoggedIn)
        #expect(suwayomi.operations == ["HonbakoLibrary", "HonbakoRenewToken"])
        suwayomi.server.replace { request in
            request.graphQL?.operationName == "HonbakoRenewToken" ? .json(#"{"data":{"refreshToken":{"accessToken":null}}}"#) : .fixture("suwayomi-error-unauthorized")
        }
        #expect(await sourceError { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) } == notLoggedIn)
    }

    @Test("With a stored cookie and no refresh token, an Unauthorized error logs in again through login.html with the stored credentials")
    func cookieRefresh() async throws {
        let suwayomi = makeSuwayomi { request in
            if request.line == "POST /suwayomi/login.html" {
                return ContractServer.Reply(status: 303, body: Data(), headers: ["Location": "/suwayomi/", "Set-Cookie": "JSESSIONID=renewed-session; Path=/suwayomi"])
            }
            guard request.graphQL?.operationName == "HonbakoLibrary" else { return nil }
            return request.header("Cookie") == "JSESSIONID=renewed-session" ? .fixture("suwayomi-library") : .fixture("suwayomi-error-unauthorized")
        }
        defer { suwayomi.close() }
        set(["cookie": "JSESSIONID=expired-session", "login.username": Self.user, "login.password": Self.password], for: suwayomi.key)
        let result = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(result.entries.count == 3)
        #expect(suwayomi.server.lines == ["POST /suwayomi/api/graphql", "POST /suwayomi/login.html", "POST /suwayomi/api/graphql"],
                "no auth-mode probe before the login")
        let login = suwayomi.server.requests[1]
        #expect(login.header("Content-Type") == "application/x-www-form-urlencoded")
        #expect(login.body.flatMap { String(data: $0, encoding: .utf8) } == "user=reader&pass=placeholder%20pass%2Bword")
        #expect(stored("cookie", suwayomi.key) == "JSESSIONID=renewed-session")

        set(["cookie": "JSESSIONID=expired-session"], for: suwayomi.key)
        HonbakoSecrets.remove(forKey: "\(suwayomi.key).login.password")
        suwayomi.server.resetRequests()
        #expect(await sourceError { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) } == .message("error.notSignedIn"))
        #expect(suwayomi.server.lines == ["POST /suwayomi/api/graphql"])
        #expect(stored("cookie", suwayomi.key) == "JSESSIONID=expired-session")
    }

    @Test("Errors: HTTP status is ignored; data that decodes wins; otherwise the first GraphQL error's message; no answer is networkError")
    func errorMapping() async throws {
        let suwayomi = makeSuwayomi { _ in nil }
        defer { suwayomi.close() }
        let search = { _ = try await suwayomi.source.searchBooks(query: nil, page: 1, filters: []) }

        #expect(await sourceError(search) == .unreachable)

        suwayomi.server.replace { _ in .fixture("suwayomi-library", status: 500) }
        #expect(await thrown(search) == nil, "a decodable body on a 500 is a success")

        suwayomi.server.replace { _ in
            .json(#"{"data":{"mangas":{"nodes":[]}},"errors":[{"message":"Exception while fetching data (/mangas) : partial"}]}"#)
        }
        #expect(await thrown(search) == nil, "errors next to decodable data are ignored")

        suwayomi.server.replace { _ in
            .json(#"{"data":null,"errors":[{"message":"Exception while fetching data (/mangas) : java.lang.Exception: No manga found"},{"message":"second"}]}"#)
        }
        #expect(await sourceError(search) == .message("java.lang.Exception: No manga found"), "the text after the last ' : ' of the first message")

        suwayomi.server.replace { _ in .json(#"{"errors":[{"message":"Validation error of type FieldUndefined"}]}"#, status: 400) }
        #expect(await sourceError(search) == .message("Validation error of type FieldUndefined"))

        suwayomi.server.replace { _ in .json(#"{"data":null,"errors":[{"message":"Exception : Cloudflare bypass currently disabled"}]}"#) }
        #expect(await sourceError(search) == .message(String(localized: "This site’s security check blocked your server, so it can’t be read there.")))

        suwayomi.server.replace { _ in ContractServer.Reply(status: 401, body: Data("<html>Unauthorized</html>".utf8), headers: ["Content-Type": "text/html"]) }
        let proxy = await thrown(search)
        #expect(proxy != nil && !(proxy is SourceError), "a non-GraphQL 401 surfaces as a decoding error, not NOT_LOGGED_IN")
        #expect(!suwayomi.operations.contains("HonbakoRenewToken"))
    }

    @Test("A refusal is the first message's first line, after its last ' : '; Cloudflare messages say the site turned the server away")
    func graphQLErrorMessage() {
        func message(_ text: String) -> String? { SuwayomiAnswer(Data(text.utf8)).refusal }
        #expect(message(#"{"errors":[{"message":"Plain failure"}]}"#) == "Plain failure")
        #expect(message(#"{"errors":[{"message":"a : b : c"}]}"#) == "c")
        #expect(message(#"{"errors":[{"message":"  spaced : value  "}]}"#) == "value")
        #expect(message(#"{"errors":[{"message":"Exception (/x) : first line\nsecond line"}]}"#) == "first line")
        #expect(message("{\"errors\":[{\"message\":\"raw : break\n\tat java.lang.Thread\"}]}") == "break", "a raw line feed ends the line too")
        let crlf = message("{\"errors\":[{\"message\":\"raw : break\r\n\tat java.lang.Thread\"}]}")
        #expect(crlf == "break")
        #expect(message(#"{"errors":[{"message":""}]}"#) == nil)
        #expect(message(#"{"errors":[{"message":"Exception : "}]}"#) == nil)
        #expect(message(#"{"data":{}}"#) == nil)
        #expect(message(#"{"errors":[{"message":"CLOUDFLARE says no"}]}"#)?.contains("security check blocked your server") == true)
        #expect(message(#"{"errors":[{"message":"x : \u30a8\u30e9\u30fc \ud83d\ude00"}]}"#) == "エラー 😀", "unicode escapes are decoded")
        #expect(message(#"{"errors":[{"message":"x : tab\there"}]}"#) == "tab here")
    }

    @Test("login notification: once <key>.login is gone, the stored cookie, token and refresh token are removed; while logged in nothing changes")
    func logoutNotification() async throws {
        let suwayomi = makeSuwayomi { _ in nil }
        defer { suwayomi.close() }
        let secrets = ["cookie": "JSESSIONID=placeholder-session", "token": "placeholder.access.token", "refreshToken": "placeholder.refresh.token"]
        set(secrets.merging(["login": "logged_in", "login.username": Self.user, "login.password": Self.password]) { $1 }, for: suwayomi.key)
        try await suwayomi.source.settingChanged(notification: "login")
        #expect(secrets.keys.allSatisfy { stored($0, suwayomi.key) != nil })

        UserDefaults.standard.removeObject(forKey: "\(suwayomi.key).login")
        try await suwayomi.source.settingChanged(notification: "login")
        #expect(secrets.keys.allSatisfy { stored($0, suwayomi.key) == nil })
        #expect(stored("login.username", suwayomi.key) == Self.user, "the credentials belong to the settings screen")
        #expect(suwayomi.server.requests.isEmpty)
    }

    @Test("name_change and server_change normalise the stored value first; other notifications are ignored")
    func notificationNormalisation() async throws {
        let suwayomi = makeSuwayomi(name: "Shelf") { _ in nil }
        defer { suwayomi.close() }
        let defaults = UserDefaults.standard
        defaults.set("  Shelf  ", forKey: "\(suwayomi.key).name")
        try await suwayomi.source.settingChanged(notification: "name_change")
        #expect(defaults.string(forKey: "\(suwayomi.key).name") == "Shelf", "spaces are trimmed")
        defaults.set("Shelf\n", forKey: "\(suwayomi.key).name")
        try await suwayomi.source.settingChanged(notification: "name_change")
        #expect(defaults.string(forKey: "\(suwayomi.key).name") == "Shelf\n", "newlines are not")

        defaults.set("https://moved.contract.invalid/suwayomi/", forKey: "\(suwayomi.key).server")
        try await suwayomi.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(suwayomi.key).server") == "https://moved.contract.invalid/suwayomi", "one trailing slash is removed")

        defaults.set(" https://moved.contract.invalid/suwayomi// ", forKey: "\(suwayomi.key).server")
        try await suwayomi.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(suwayomi.key).server") == "https://moved.contract.invalid/suwayomi//",
                "the slash is checked before trimming, so it takes another round to normalise")
        try await suwayomi.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(suwayomi.key).server") == "https://moved.contract.invalid/suwayomi/")

        try await suwayomi.source.settingChanged(notification: "something_else")
        #expect(suwayomi.server.requests.isEmpty)
    }

    @Test("A changed name or server is written to the stored connection; a rename also reloads the source")
    func renamePersists() async throws {
        let server = ContractServer("suwayomi-rename") { request in
            request.graphQL?.operationName == "ExtensionSources" ? .json(#"{"data":{"sources":{"nodes":[]}}}"#) : nil
        }
        defer { server.close() }
        let manager = SourceList.shared
        await manager.ready()
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let key = try #require(await manager.add(.suwayomi, named: "Contract Rename \(suffix)", at: server.url("/base/")))
        defer { removeDefaults(prefix: key) }
        #expect(key == "suwayomi.contract-rename-\(suffix)")
        #expect(UserDefaults.standard.string(forKey: "\(key).server") == server.origin + "/base")
        func stored() async -> SavedSource? { await SavedSource.find(key) }
        if HonbakoSourceScope.externalSourcesEnabled {
            #expect(await eventually { server.requests.contains { $0.graphQL?.operationName == "ExtensionSources" } })
        }

        let source = try #require(await manager.source(key))
        #expect(source.provider is SuwayomiSource)
        UserDefaults.standard.set("Contract Renamed \(suffix)", forKey: "\(key).name")
        try await source.settingChanged(notification: "name_change")
        #expect(await eventually { await stored()?.name == "Contract Renamed \(suffix)" })
        #expect(await stored()?.address == server.origin + "/base/")
        #expect(await eventually { await manager.source(key)?.name == "Contract Renamed \(suffix)" })

        let reloaded = try #require(await manager.source(key))
        UserDefaults.standard.set("https://suwayomi-moved.contract.invalid/other", forKey: "\(key).server")
        try await reloaded.settingChanged(notification: "server_change")
        #expect(await eventually { await stored()?.address == "https://suwayomi-moved.contract.invalid/other" })
        #expect(await stored()?.name == "Contract Renamed \(suffix)")
        #expect(await stored()?.key == key)

        await manager.remove(key)
        #expect(await manager.source(key) == nil)
        if !HonbakoSourceScope.externalSourcesEnabled {
            #expect(server.requests.isEmpty)
        }
    }

    @Test("Models: a manga node decodes every field the server may send; chapter nodes need an id and a manga id; timestamps over 10^10 are milliseconds")
    func models() throws {
        let full = #"""
            {"artist":"A","author":"B","description":"C","id":7,"inLibraryAt":"1714000000","lastFetchedAt":"1714000001","status":"COMPLETED",
             "thumbnailUrl":"/api/v1/manga/7/thumbnail","title":"T","url":"/t","genre":["G"],"chapters":{"totalCount":3},
             "latestUploadedChapter":{"uploadDate":"1714000000000"},"latestFetchedChapter":{"fetchedAt":"1714000002"},
             "lastReadChapter":{"lastReadAt":"1714000003"},"unreadCount":1,"downloadCount":2,"source":{"displayName":"Lantern Comics (EN)"},
             "realUrl":"https://comics.example.test/t"}
            """#
        let node = try #require(JSON(Data(full.utf8)))
        let base = try #require(URL(string: "http://server.contract.invalid/suwayomi/"))
        let manga = try #require(SuwayomiAnswers.book(node, of: "suwayomi.contract-models", at: base))
        #expect(manga.sourceKey == "suwayomi.contract-models")
        #expect(MangaShape(manga) == MangaShape(
            key: "7", title: "T", cover: "http://server.contract.invalid/api/v1/manga/7/thumbnail", authors: ["B"], artists: ["A"],
            summary: "C", url: "https://comics.example.test/t", tags: ["G"], status: .completed
        ))
        let empty = try #require(JSON(Data("{}".utf8)))
        #expect(SuwayomiAnswers.book(empty, of: "k", at: base) == nil, "every field is optional, but id and title are needed")
        let untitled = try #require(JSON(Data(#"{"id":7}"#.utf8)))
        #expect(SuwayomiAnswers.book(untitled, of: "k", at: base) == nil)
        let titled = try #require(JSON(Data(#"{"title":"T"}"#.utf8)))
        #expect(SuwayomiAnswers.book(titled, of: "k", at: base) == nil)

        func chapter(_ json: String) throws -> HonbakoKit.Chapter { try SuwayomiAnswers.chapter(#require(JSON(Data(json.utf8))), at: base) }
        #expect(throws: (any Error).self) { _ = try chapter(#"{"id":1}"#) }
        #expect(throws: (any Error).self) { _ = try chapter(#"{"mangaId":1}"#) }
        let minimal = try chapter(#"{"id":1,"mangaId":2}"#)
        #expect(ChapterShape(minimal) == ChapterShape(
            key: "1", title: nil, chapter: nil, volume: nil, date: nil, url: nil, language: nil, thumbnail: nil
        ))
        for (upload, seconds) in [("10000000000", 10_000_000_000.0), ("10000000001", 10_000_000.001), ("1714800000.5", 1_714_800_000.5),
                                  ("1.7148e12", 1_714_800_000)] {
            let date = try chapter(#"{"id":1,"mangaId":2,"uploadDate":"\#(upload)"}"#).dateUploaded
            #expect(date.map(ChapterShape.milliseconds) == ChapterShape.milliseconds(Date(timeIntervalSince1970: seconds)), "\(upload)")
        }
        #expect(try chapter(#"{"id":1,"mangaId":2,"uploadDate":"yesterday"}"#).dateUploaded == nil)
    }


    @Test("Extension sources: fetch asks the server for its sources with the server's credentials and drops the local source (id 0)")
    func extensionSourceList() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["ExtensionSources": .fixture("suwayomi-extension-sources")]))
        defer { suwayomi.close() }
        set(["token": "placeholder.access.token"], for: suwayomi.key)
        let infos = try await SuwayomiExtensionSources.fetch(server: suwayomi.key)
        #expect(infos.map(\.id) == ["811", "2345678901234567890", "1234567890123456789"], "sorted by display name")
        #expect(infos.first == SuwayomiExtensionSourceInfo(id: "811", name: "Archive", displayName: "Archive (EN)", lang: "en", isNsfw: true, packageLang: "all"))
        let request = try #require(suwayomi.server.requests.first)
        #expect(request.line == "POST /suwayomi/api/graphql")
        #expect(request.header("Authorization") == "Bearer placeholder.access.token")
        #expect(request.bodyKeys == ["query"])

        suwayomi.server.replace { _ in .fixture("suwayomi-error-unauthorized") }
        #expect(await sourceError { _ = try await SuwayomiExtensionSources.fetch(server: suwayomi.key) } == .message("error.notSignedIn"))
    }

    @Test("Extension sources browse through the server: FetchSourceManga results become books of the extension source")
    func extensionBrowse() async throws {
        let suwayomi = makeSuwayomi(handler: answer(["FetchSourceManga": .fixture("suwayomi-fetch-source-manga")]))
        defer { suwayomi.close() }
        set(["cookie": "JSESSIONID=placeholder-session"], for: suwayomi.key)
        let info = SuwayomiExtensionSourceInfo(id: "1234567890123456789", name: "Lantern Comics", displayName: "Lantern Comics (EN)", lang: "en", isNsfw: false, packageLang: "en")
        let source = HonbakoKit.Source.suwayomiExtension(server: suwayomi.key, info: info)
        #expect(source.key == "\(suwayomi.key).src.1234567890123456789")

        let result = try await source.searchBooks(query: " harbor ", page: 0, filters: [])
        #expect(result.hasNextPage)
        #expect(result.entries.map(MangaShape.init) == [
            MangaShape(key: "70", title: "Harbor Lights", cover: suwayomi.origin + "/api/v1/manga/70/thumbnail",
                       authors: ["Ines Duarte"], url: "https://comics.example.test/title/harbor-lights")
        ], "entries without a title are dropped")
        #expect(result.entries.allSatisfy { $0.sourceKey == source.key })
        let request = try #require(suwayomi.server.requests.first)
        #expect(request.header("Cookie") == "JSESSIONID=placeholder-session", "the server's stored credentials are used")
        #expect(jsonEqual(request.graphQLVariables, parseJSON(#"{"source":"1234567890123456789","type":"SEARCH","page":1,"query":"harbor"}"#)))

        suwayomi.server.resetRequests()
        _ = try await source.browseBooks(listing: .init(id: "latest", name: "Latest"), page: 2)
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(#"{"source":"1234567890123456789","type":"LATEST","page":2}"#)))
    }

    @Test("Extension books: details from FetchManga, chapters from FetchChapters sorted by source order; pages and images as for the library")
    func extensionBook() async throws {
        let suwayomi = makeSuwayomi(handler: answer([
            "FetchManga": .fixture("suwayomi-fetch-manga"),
            "FetchChapters": .fixture("suwayomi-fetch-chapters"),
            "HonbakoChapterPages": .fixture("suwayomi-pages")
        ]))
        defer { suwayomi.close() }
        set(["token": "placeholder.access.token"], for: suwayomi.key)
        let info = SuwayomiExtensionSourceInfo(id: "811", name: "Archive", displayName: "Archive (EN)", lang: "en", isNsfw: true, packageLang: "all")
        let source = HonbakoKit.Source.suwayomiExtension(server: suwayomi.key, info: info)
        let manga = HonbakoKit.Manga(sourceKey: source.key, key: "70", title: "Harbor Lights")
        let updated = try await source.refreshBook(manga: manga, needsDetails: true, needsChapters: true)
        #expect(suwayomi.operations == ["FetchManga", "FetchChapters"])
        #expect(MangaShape(updated) == MangaShape(
            key: "70", title: "Harbor Lights", cover: suwayomi.origin + "/api/v1/manga/70/thumbnail",
            authors: ["Ines Duarte"], artists: ["Ines Duarte"], summary: "Night shifts at the port.",
            url: suwayomi.origin + "/title/harbor-lights", tags: ["Slice of Life"], status: .completed
        ), "without realUrl, the source-relative url resolves against the server")
        #expect(updated.chapters?.map(\.key) == ["703", "702", "701"])
        #expect(updated.chapters?.first.map(ChapterShape.init) == ChapterShape(
            key: "703", title: "Ep. 3", chapter: 3, volume: nil, date: date(1_700_000_200), url: suwayomi.origin + "/title/harbor-lights/3",
            language: nil, thumbnail: nil
        ))

        suwayomi.server.resetRequests()
        let pages = try await source.loadPages(manga: updated, chapter: .init(key: "703"))
        #expect(pages.count == 3)
        #expect(suwayomi.operations == ["HonbakoChapterPages"])
        #expect(jsonEqual(suwayomi.server.requests.first?.graphQLVariables, parseJSON(#"{"chapter":703}"#)))
        #expect(suwayomi.server.requests.first?.header("Authorization") == "Bearer placeholder.access.token")
        let image = try await source.pictureRequest(url: suwayomi.origin + "/api/v1/manga/70/thumbnail", context: nil)
        #expect(image.allHTTPHeaderFields == ["Accept": "image/*", "Authorization": "Bearer placeholder.access.token"])

        let runner = SuwayomiSource(key: suwayomi.key, name: "", address: "")
        let direct = try await runner.loadPages(manga: updated, chapter: .init(key: "703"))
        #expect(pageURLs(direct) == pageURLs(pages))
    }

    @Test("Extension store requests go through the helper: repositories are listed, added and removed; extensions installed")
    func extensionStore() async throws {
        let added = ContractFlag()
        let suwayomi = makeSuwayomi { request in
            switch request.graphQL?.operationName {
                case "Stores":
                    return added.isSet
                        ? .json(#"{"data":{"extensionStores":{"nodes":[{"name":"Example Repository","indexUrl":"https://repo.contract.invalid/index.min.json"}]}}}"#)
                        : .json(#"{"data":{"extensionStores":{"nodes":[]}}}"#)
                case "AddStore":
                    added.set()
                    return .json(#"{"data":{"addExtensionStore":{"clientMutationId":null}}}"#)
                case "UpdateExtension":
                    return .json(#"{"data":{"updateExtension":{"extension":{"pkgName":"eu.kanade.tachiyomi.extension.en.lantern","name":"Lantern","lang":"en","versionName":"1.4.2","isInstalled":true,"hasUpdate":false,"isObsolete":false,"iconUrl":"/api/v1/extension/icon/lantern.apk","contentWarning":"SAFE","extensionStore":null}}}}"#)
                default:
                    return nil
            }
        }
        defer { suwayomi.close() }
        let store = SuwayomiExtensionStore(server: suwayomi.key)
        #expect(try await store.stores().isEmpty)
        let repository = try await store.addStore(url: URL(string: "https://repo.contract.invalid/index.min.json")!)
        #expect(repository == .init(name: "Example Repository", indexUrl: "https://repo.contract.invalid/index.min.json"))
        #expect(suwayomi.operations == ["Stores", "Stores", "AddStore", "Stores"], "adding lists the repositories before and after")
        let add = try #require(suwayomi.server.requests.first { $0.graphQL?.operationName == "AddStore" })
        #expect(jsonEqual(add.graphQLVariables, parseJSON(#"{"url":"https://repo.contract.invalid/index.min.json"}"#)))

        let installed = try await store.apply(.install, to: "eu.kanade.tachiyomi.extension.en.lantern")
        #expect(installed.isInstalled && installed.isAdult == false)
        let update = try #require(suwayomi.server.requests.last)
        #expect(jsonEqual(update.graphQLVariables, parseJSON(#"{"id":"eu.kanade.tachiyomi.extension.en.lantern","patch":{"install":true}}"#)))

        suwayomi.server.replace { _ in .json(#"{"data":null,"errors":[{"message":"Exception while fetching data (/updateExtension) : Extension not found"}]}"#) }
        #expect(await sourceError { _ = try await store.apply(.update, to: "missing") } == .message("Extension not found"))
    }

    private static func storesReply(_ stores: [(String, String)]) -> ContractServer.Reply {
        let nodes = stores.map { #"{"name":"\#($0.0)","indexUrl":"\#($0.1)"}"# }.joined(separator: ",")
        return .json(#"{"data":{"extensionStores":{"nodes":[\#(nodes)]}}}"#)
    }

    @Test("Adding a repository reports the store the server added under the index URL it settled on, not an older one of the same repository")
    func addStoreNormalisedURL() async throws {
        let added = ContractFlag()
        let older = ("Example (old index)", "https://raw.githubusercontent.com/example/extensions/old/index.min.json")
        let settled = ("Example Repository", "https://raw.githubusercontent.com/example/extensions/repo/index.min.json")
        let suwayomi = makeSuwayomi { request in
            switch request.graphQL?.operationName {
                case "Stores": return Self.storesReply(added.isSet ? [older, settled] : [older])
                case "AddStore":
                    added.set()
                    return .json(#"{"data":{"addExtensionStore":{"clientMutationId":null}}}"#)
                default: return nil
            }
        }
        defer { suwayomi.close() }
        let store = SuwayomiExtensionStore(server: suwayomi.key)
        let result = try await store.addStore(url: URL(string: "https://raw.githubusercontent.com/example/extensions/repo/repo.json")!)
        #expect(result == .init(name: settled.0, indexUrl: settled.1))
    }

    @Test("A repository the server says already exists is a success: the existing store is reported")
    func addStoreAlreadyExists() async throws {
        let existing = ("Example Repository", "https://repo.contract.invalid/index.min.json")
        let suwayomi = makeSuwayomi { request in
            switch request.graphQL?.operationName {
                case "Stores": return Self.storesReply([existing])
                case "AddStore":
                    return .json(#"{"data":null,"errors":[{"message":"Exception while fetching data (/addExtensionStore) : Store already exists"}]}"#)
                default: return nil
            }
        }
        defer { suwayomi.close() }
        let store = SuwayomiExtensionStore(server: suwayomi.key)
        let result = try await store.addStore(url: URL(string: "https://repo.contract.invalid/repo.json")!)
        #expect(result == .init(name: existing.0, indexUrl: existing.1))
        #expect(suwayomi.operations == ["Stores", "AddStore", "Stores"])

        suwayomi.server.replace { request in
            switch request.graphQL?.operationName {
                case "Stores": return Self.storesReply([existing])
                case "AddStore": return .json(#"{"data":null,"errors":[{"message":"Exception while fetching data (/addExtensionStore) : Invalid index"}]}"#)
                default: return nil
            }
        }
        let refused = await thrown { _ = try await store.addStore(url: URL(string: "https://other.contract.invalid/index.min.json")!) }
        #expect(refused as? SourceError == .message("Invalid index"), "\(String(describing: refused))")
    }

    @Test("Credentialed requests follow a redirect only within the server's origin", arguments: [
        ("https://manga.contract.invalid/api/graphql", "https://manga.contract.invalid/suwayomi/api/graphql", true),
        ("https://manga.contract.invalid/api/graphql", "https://MANGA.contract.invalid:443/api/graphql", true),
        ("http://manga.contract.invalid/api/graphql", "https://manga.contract.invalid/api/graphql", true),
        ("http://manga.contract.invalid:4567/api/graphql", "http://manga.contract.invalid:4567/x", true),
        ("https://manga.contract.invalid/api/graphql", "https://elsewhere.contract.invalid/api/graphql", false),
        ("https://manga.contract.invalid/api/graphql", "https://evil.manga.contract.invalid/api/graphql", false),
        ("https://manga.contract.invalid/api/graphql", "http://manga.contract.invalid/api/graphql", false),
        ("http://manga.contract.invalid:4567/api/graphql", "http://manga.contract.invalid:8080/api/graphql", false),
        ("http://manga.contract.invalid:4567/api/graphql", "https://manga.contract.invalid:4568/api/graphql", false),
        ("https://manga.contract.invalid/api/graphql", "ftp://manga.contract.invalid/api/graphql", false)
    ])
    func sameOriginRedirects(from: String, to: String, allowed: Bool) async throws {
        #expect(Redirects.stay(from: URL(string: from), to: URL(string: to)) == allowed)

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let source = try #require(URL(string: from))
        var original = URLRequest(url: source)
        original.setValue("Bearer placeholder", forHTTPHeaderField: "Authorization")
        let task = session.dataTask(with: original)
        defer { task.cancel() }
        let response = try #require(HTTPURLResponse(url: source, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": to]))
        var next = original
        next.url = URL(string: to)
        let followed = await Redirects.AtHome().urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: next)
        #expect((followed != nil) == allowed)
        #expect(Redirects.stay(from: nil, to: URL(string: to)) == false)
    }

    @Test("Image loading follows any redirect, but one that leaves the origin drops the Authorization and Cookie headers", arguments: [
        ("https://manga.contract.invalid/api/v1/page/0", "https://manga.contract.invalid/files/0.png", true),
        ("http://manga.contract.invalid/api/v1/page/0", "https://manga.contract.invalid/api/v1/page/0", true),
        ("https://manga.contract.invalid/api/v1/page/0", "https://cdn.contract.invalid/0.png", false),
        ("https://manga.contract.invalid/api/v1/page/0", "http://manga.contract.invalid/api/v1/page/0", false),
        ("http://manga.contract.invalid:4567/api/v1/page/0", "http://manga.contract.invalid:8080/0.png", false)
    ])
    func imageRedirectCredentials(from: String, to: String, keeps: Bool) async throws {
        var next = URLRequest(url: try #require(URL(string: to)))
        next.setValue("image/*", forHTTPHeaderField: "Accept")
        next.setValue("Bearer placeholder", forHTTPHeaderField: "Authorization")
        next.setValue("JSESSIONID=placeholder-session", forHTTPHeaderField: "Cookie")
        let followed = Redirects.unsigned(next, from: URL(string: from))
        #expect(followed.url == next.url, "the redirect is still followed")
        #expect(followed.value(forHTTPHeaderField: "Accept") == "image/*")
        #expect((followed.value(forHTTPHeaderField: "Authorization") != nil) == keeps)
        #expect((followed.value(forHTTPHeaderField: "Cookie") != nil) == keeps)

        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let source = try #require(URL(string: from))
        let task = session.dataTask(with: URLRequest(url: source))
        defer { task.cancel() }
        let response = try #require(HTTPURLResponse(url: source, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": to]))
        let handed: URLRequest? = await withCheckedContinuation { continuation in
            Redirects.Unsigned().urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: next) {
                continuation.resume(returning: $0)
            }
        }
        #expect(handed == followed)
    }
}

struct HonbakoOwnNameTests {
    private func check(for address: String, at place: String = "https://books.contract.invalid/edge/challenge") -> URL? {
        URL(string: place + "?src=" + Data(address.utf8).base64EncodedString().replacingOccurrences(of: "=", with: ""))
    }

    @Test("A picture sent to a check for browsers is asked for again under the app's name, once")
    func asksAgain() async throws {
        let host = "own-name-\(UUID().uuidString.lowercased()).invalid", address = "https://\(host)/covers/a?b[]=1"
        let url = try #require(URL(string: address)), place = try #require(check(for: address))
        var asked = URLRequest(url: url)
        asked.setValue("Mozilla/5.0", forHTTPHeaderField: OwnName.header)
        asked.setValue("https://\(host)/", forHTTPHeaderField: "Referer")
        #expect(!OwnName.isWanted(by: url))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        func answer(_ request: URLRequest) async throws -> URLRequest? {
            let task = session.dataTask(with: request)
            defer { task.cancel() }
            let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": place.absoluteString]))
            return await withCheckedContinuation { continuation in
                Redirects.Unsigned().urlSession(session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: place)) {
                    continuation.resume(returning: $0)
                }
            }
        }
        let again = try #require(try await answer(asked))
        #expect(again.url == url)
        #expect(again.value(forHTTPHeaderField: OwnName.header) == OwnName.value && OwnName.value.hasPrefix("Honbako/"))
        #expect(again.value(forHTTPHeaderField: "Referer") == "https://\(host)/")
        #expect(OwnName.isWanted(by: url), "The next one is asked for that way at once")
        #expect(try await answer(again)?.url == place, "Never in circles")
    }

    @Test("Any other redirect is only a redirect")
    func ordinaryRedirects() throws {
        let url = try #require(URL(string: "https://a.contract.invalid/1.jpg"))
        for place in [URL(string: "https://b.contract.invalid/1.jpg"), URL(string: "https://b.contract.invalid/challenge"),
                      URL(string: "https://b.contract.invalid/challenge?src=%%%"), check(for: "https://elsewhere.invalid/1.jpg"),
                      check(for: url.absoluteString, at: "https://b.contract.invalid/login")] {
            #expect(!OwnName.asksForBrowser(place, instead: url), "\(String(describing: place))")
        }
        #expect(!OwnName.isWanted(by: url))
    }
}

final class ContractFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
