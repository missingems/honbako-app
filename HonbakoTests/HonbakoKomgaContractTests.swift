@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite(.serialized)
struct HonbakoKomgaContractTests {
    static let user = "reader@example.test"
    static let password = "placeholder:pass word"

    struct Harness {
        let key: String
        let server: ContractServer
        let source: HonbakoKit.Source
        var base: String { server.origin + "/komga/" }

        func close() {
            server.close()
            removeDefaults(prefix: key)
        }
    }

    private func makeKomga(
        name: String = "Contract Komga",
        loggedIn: Bool = true,
        handler: @escaping ContractServer.Handler
    ) -> Harness {
        let key = "komga.contract-\(UUID().uuidString.prefix(8).lowercased())"
        let server = ContractServer("komga", handler: handler)
        let defaults = UserDefaults.standard
        defaults.set(server.origin + "/komga", forKey: "\(key).server")
        if loggedIn {
            defaults.set("logged_in", forKey: "\(key).login")
            HonbakoSecrets.set(Self.user, forKey: "\(key).login.username")
            HonbakoSecrets.set(Self.password, forKey: "\(key).login.password")
        }
        let source = HonbakoKit.Source.komga(key: key, name: name, server: server.origin + "/komga")
        return Harness(key: key, server: server, source: source)
    }

    private func routes(_ table: [String: ContractServer.Reply]) -> ContractServer.Handler {
        { request in table["\(request.method) \(request.path)"] ?? .fixture("komga-error-not-found", status: 404) }
    }

    private static let emptyPage = ContractServer.Reply.json(#"{"content":[],"totalElements":0,"totalPages":0,"empty":true}"#)

    private func json(_ text: String) -> Any? { parseJSON(text) }

    private func sourceError(_ body: () async throws -> Void) async -> SourceError? {
        do {
            try await body()
            return nil
        } catch let error as SourceError {
            return error
        } catch {
            Issue.record("Expected a SourceError, got \(error)")
            return nil
        }
    }

    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    @Test("The Komga source description: identity, URLs from <key>.server, configuration, static filters and features")
    func sourceDescription() throws {
        let key = "komga.contract-\(UUID().uuidString.prefix(8).lowercased())"
        defer { removeDefaults(prefix: key) }
        let unconfigured = HonbakoKit.Source.komga(key: key, name: "Shelf", server: "https://ignored.contract.invalid")
        #expect(unconfigured.urls.isEmpty, "urls come only from the <key>.server setting")

        UserDefaults.standard.set("https://books.contract.invalid/komga", forKey: "\(key).server")
        let source = HonbakoKit.Source.komga(key: key, name: "Shelf", server: "https://other.contract.invalid")
        #expect(KomgaSource.sourceKeyPrefix == "komga")
        #expect(source.key == key)
        #expect(source.name == "Shelf")
        #expect(source.version == 1)
        #expect(source.languages == ["multi"])
        #expect(source.urls == [URL(string: "https://books.contract.invalid/komga")!])
        #expect(source.contentRating == .safe)
        #expect(source.imageUrl == nil)
        #expect(source.provider is KomgaSource)
        #expect(source.provider.offersListings)
        let expectedFilters: [HonbakoKit.Filter] = [
            .init("author", NSLocalizedString("filter.author"), .text(placeholder: NSLocalizedString("filter.author"))),
            .init("artist", NSLocalizedString("filter.artist"), .text(placeholder: NSLocalizedString("filter.artist"))),
            .init("sort", NSLocalizedString("sort.title"), .sort(["sort.name", "sort.added", "sort.changed", "sort.read", "sort.published", "sort.folder", "sort.bookCount", "sort.shuffled"].map { NSLocalizedString($0) }, initial: .init(index: 0, ascending: true))),
            .init("status", NSLocalizedString("status.title"), .pickAny(options(["ENDED", "ONGOING", "ABANDONED", "HIATUS"], ["status.complete", "status.ongoing", "status.stopped", "status.paused"].map { NSLocalizedString($0) }), canExclude: true))
        ]
        #expect(source.fixedFilters == expectedFilters)
    }

    private func options(_ ids: [String], _ titles: [String]) -> [HonbakoKit.Filter.Option] {
        zip(ids, titles).map { .init($0, $1) }
    }

    @Test("Search posts series/list with Basic auth, JSON headers and a 0-based page; the server's path prefix is kept")
    func searchRequestShape() async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        defer { komga.close() }

        let result = try await komga.source.searchBooks(query: "blue period", page: 2, filters: [])
        #expect(komga.server.lines == ["POST /komga/api/v1/series/list?page=1&size=20&sort=metadata.titleSort%2Casc"])
        let request = try #require(komga.server.requests.first)
        #expect(request.header("Authorization") == basicAuth(Self.user, Self.password))
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Content-Type") == "application/json")
        #expect(jsonEqual(request.json, json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}}]},"fullTextSearch":"blue period"}"#)))
        #expect(result.hasNextPage)
        #expect(result.entries.map(\.sourceKey) == Array(repeating: komga.key, count: 3))

        komga.server.resetRequests()
        let last = try await komga.source.searchBooks(query: nil, page: 3, filters: [])
        #expect(!last.hasNextPage)
        #expect(komga.server.lines == ["POST /komga/api/v1/series/list?page=2&size=20&sort=metadata.titleSort%2Casc"])
        #expect(jsonEqual(komga.server.requests.first?.json, json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}}]}}"#)),
                "a nil query sends no fullTextSearch")

        komga.server.resetRequests()
        _ = try await komga.source.searchBooks(query: "", page: 1, filters: [])
        #expect(jsonEqual(komga.server.requests.first?.json, json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}}]}}"#)),
                "an empty query sends no fullTextSearch")
    }

    @Test("Without both a username and a password every API call fails with NOT_LOGGED_IN before sending anything")
    func notLoggedIn() async throws {
        let komga = makeKomga(loggedIn: false) { _ in .fixture("komga-series-page") }
        defer { komga.close() }
        #expect(await sourceError { _ = try await komga.source.searchBooks(query: "x", page: 1) } == .message("error.notSignedIn"))
        HonbakoSecrets.set(Self.user, forKey: "\(komga.key).login.username")
        #expect(await sourceError { _ = try await komga.source.availableListings() } == .message("error.notSignedIn"))
        HonbakoSecrets.remove(forKey: "\(komga.key).login.username")
        HonbakoSecrets.set(Self.password, forKey: "\(komga.key).login.password")
        #expect(await sourceError {
            _ = try await komga.source.refreshBook(manga: .init(sourceKey: komga.key, key: "0KSERIES00001", title: ""), needsDetails: true, needsChapters: false)
        } == .message("error.notSignedIn"))
        #expect(komga.server.requests.isEmpty)

        HonbakoSecrets.set(Self.user, forKey: "\(komga.key).login.username")
        UserDefaults.standard.removeObject(forKey: "\(komga.key).login")
        _ = try await komga.source.searchBooks(query: nil, page: 1)
        #expect(komga.server.requests.count == 1)
    }

    @Test("Without a <key>.server setting calls fail with NO_SERVER_CONFIGURED")
    func noServer() async throws {
        let komga = makeKomga { _ in .fixture("komga-series-page") }
        defer { komga.close() }
        UserDefaults.standard.removeObject(forKey: "\(komga.key).server")
        let manga = HonbakoKit.Manga(sourceKey: komga.key, key: "0KSERIES00001", title: "")
        #expect(await sourceError { _ = try await komga.source.refreshBook(manga: manga, needsDetails: true, needsChapters: true) } == .message("error.noServer"))
        #expect(await sourceError { _ = try await komga.source.searchBooks(query: nil, page: 1) } == .message("error.noServer"))
        #expect(await sourceError { _ = try await komga.source.siteAddress() } == .message("error.noServer"))
        #expect(await sourceError { _ = try await komga.source.signIn(key: "login", username: Self.user, password: Self.password) } == .message("error.noServer"))
        #expect(komga.server.requests.isEmpty)
    }

    @Test("siteAddress is the configured server with a trailing slash")
    func baseURL() async throws {
        let komga = makeKomga { _ in nil }
        defer { komga.close() }
        #expect(try await komga.source.siteAddress() == URL(string: komga.base))
        UserDefaults.standard.set("  \(komga.server.origin)/komga/  ", forKey: "\(komga.key).server")
        #expect(try await komga.source.siteAddress() == URL(string: komga.base), "whitespace is trimmed and no second slash is added")
        #expect(komga.server.requests.isEmpty)
    }

    @Test("Series JSON maps to manga: key, title, thumbnail cover, series URL, status, age rating, reading direction, summary fallback")
    func seriesListMapping() async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        defer { komga.close() }
        let result = try await komga.source.searchBooks(query: nil, page: 1, filters: [])
        let base = komga.base
        #expect(result.entries.map(MangaShape.init) == [
            MangaShape(
                key: "0KSERIES00002", title: "Finished Story",
                cover: base + "api/v1/series/0KSERIES00002/thumbnail",
                summary: "Taken from the book.  \nLine two.",
                url: base + "series/0KSERIES00002",
                tags: ["drama"],
                status: .completed, contentRating: .nsfw, viewer: .unknown
            ),
            MangaShape(
                key: "0KSERIES00003", title: "Dropped Comic",
                cover: base + "api/v1/series/0KSERIES00003/thumbnail",
                authors: ["Eve Writer"],
                url: base + "series/0KSERIES00003",
                status: .cancelled, contentRating: .safe, viewer: .vertical
            ),
            MangaShape(
                key: "0KSERIES00004", title: "",
                cover: base + "api/v1/series/0KSERIES00004/thumbnail",
                url: base + "series/0KSERIES00004",
                status: .hiatus, contentRating: .safe, viewer: .webtoon
            )
        ])
    }

    @Test("The sort filter picks one of eight Komga sort properties and the direction", arguments: [
        (0, "metadata.titleSort"), (1, "createdDate"), (2, "lastModifiedDate"), (3, "readDate"),
        (4, "booksMetadata.releaseDate"), (5, "name"), (6, "booksCount"), (7, "random")
    ])
    func sortOptions(index: Int, property: String) async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        defer { komga.close() }
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.sort(.init(index: index, ascending: true))])
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.sort(.init(index: index, ascending: false))])
        #expect(komga.server.requests.map(\.query) == [
            "page=0&size=20&sort=\(property)%2Casc",
            "page=0&size=20&sort=\(property)%2Cdesc"
        ])
    }

    @Test("Multi-select filters become Komga search conditions after deleted=false, in filter order")
    func multiselectConditions() async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        defer { komga.close() }
        func condition(_ filters: [FilterValue]) async throws -> Any? {
            komga.server.resetRequests()
            _ = try await komga.source.searchBooks(query: nil, page: 1, filters: filters)
            return komga.server.requests.first?.json
        }
        func allOf(_ conditions: String) -> Any? {
            json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}}"# + (conditions.isEmpty ? "" : ",\(conditions)") + "]}}")
        }

        #expect(jsonEqual(try await condition([.multiselect(id: "status", included: ["ENDED", "ONGOING"], excluded: [])]), allOf(
            #"{"anyOf":[{"seriesStatus":{"operator":"is","value":"ENDED"}},{"seriesStatus":{"operator":"is","value":"ONGOING"}}]}"#
        )))
        #expect(jsonEqual(try await condition([.multiselect(id: "status", included: ["HIATUS"], excluded: ["ABANDONED"])]), allOf(
            #"{"allOf":[{"seriesStatus":{"operator":"is","value":"HIATUS"}},{"seriesStatus":{"operator":"isNot","value":"ABANDONED"}}]}"#
        )))
        #expect(jsonEqual(try await condition([.multiselect(id: "status", included: ["DRAFT"], excluded: [])]), allOf(#"{"anyOf":[]}"#)))
        #expect(jsonEqual(try await condition([.multiselect(id: "status", included: [], excluded: [])]), allOf("")))

        #expect(jsonEqual(try await condition([.multiselect(id: "library", included: [""], excluded: [])]), allOf(
            #"{"anyOf":[{"libraryId":{"operator":"isNot","value":""}}]}"#
        )))
        #expect(jsonEqual(try await condition([.multiselect(id: "library", included: ["0KLIBRARY0001"], excluded: ["0KLIBRARY0002"])]), allOf(
            #"{"allOf":[{"libraryId":{"operator":"is","value":"0KLIBRARY0001"}},{"libraryId":{"operator":"isNot","value":"0KLIBRARY0002"}}]}"#
        )))

        #expect(jsonEqual(try await condition([.multiselect(id: "genre", included: ["Action", ""], excluded: [])]), allOf(
            #"{"anyOf":[{"genre":{"operator":"is","value":"Action"}},{"genre":{"operator":"isNotNull"}}]}"#
        )))
        #expect(jsonEqual(try await condition([.multiselect(id: "tag", included: ["school"], excluded: ["", "gore"])]), allOf(
            #"{"allOf":[{"tag":{"operator":"is","value":"school"}},{"tag":{"operator":"isNull"}},{"tag":{"operator":"isNot","value":"gore"}}]}"#
        )))

        #expect(jsonEqual(try await condition([.multiselect(id: "language", included: ["ja", ""], excluded: [])]), allOf(
            #"{"anyOf":[{"language":{"operator":"is","value":"ja"}},{"language":{"operator":"isNot","value":""}}]}"#
        )))
        #expect(jsonEqual(try await condition([.multiselect(id: "publisher", included: [], excluded: ["Example Press", ""])]), allOf(
            #"{"allOf":[{"publisher":{"operator":"isNot","value":"Example Press"}},{"publisher":{"operator":"is","value":""}}]}"#
        )))

        #expect(jsonEqual(try await condition([.multiselect(id: "age_rating", included: ["None", "16", "PG"], excluded: [])]), allOf(
            #"{"anyOf":[{"ageRating":{"operator":"isNull"}},{"ageRating":{"operator":"is","value":16}}]}"#
        )))
        #expect(jsonEqual(try await condition([.multiselect(id: "age_rating", included: [], excluded: ["None", "18"])]), allOf(
            #"{"allOf":[{"ageRating":{"operator":"isNotNull"}},{"ageRating":{"operator":"isNot","value":18}}]}"#
        )))

        #expect(jsonEqual(try await condition([
            .multiselect(id: "genre", included: ["Drama"], excluded: []),
            .multiselect(id: "status", included: ["ENDED"], excluded: [])
        ]), allOf(
            #"{"anyOf":[{"genre":{"operator":"is","value":"Drama"}}]},{"anyOf":[{"seriesStatus":{"operator":"is","value":"ENDED"}}]}"#
        )))
    }

    @Test("Release-date filters send a year as a date range; the Any option (id \"\") means a date is present")
    func releaseDateConditions() async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        defer { komga.close() }
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.multiselect(id: "release_date", included: ["2024", ""], excluded: [])])
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.multiselect(id: "release_date", included: [], excluded: ["2024"])])
        let requests = komga.server.requests
        try #require(requests.count == 2)
        #expect(jsonEqual(requests[0].json, json(#"""
        {"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[
          {"allOf":[{"releaseDate":{"operator":"after","dateTime":"2023-12-31T00:00:00Z"}},{"releaseDate":{"operator":"before","dateTime":"2025-01-01T00:00:00Z"}}]},
          {"releaseDate":{"operator":"isNotNull"}}
        ]}]}}
        """#)))
        #expect(jsonEqual(requests[1].json, json(#"""
        {"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"allOf":[
          {"anyOf":[{"releaseDate":{"operator":"after","dateTime":"2024-12-31T00:00:00Z"}},{"releaseDate":{"operator":"before","dateTime":"2024-01-01T00:00:00Z"}},{"releaseDate":{"operator":"isNull"}}]}
        ]}]}}
        """#)))
    }

    @Test("Sharing-label filters are sent under the genre key (current behaviour, likely a bug)")
    func sharingLabelConditionKey() async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        defer { komga.close() }
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.multiselect(id: "sharing_label", included: ["family", ""], excluded: [])])
        let body = komga.server.requests.first?.json
        withKnownIssue("sharing labels should use the sharingLabel condition key", isIntermittent: true) {
            #expect(jsonEqual(body, json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[{"sharingLabel":{"operator":"is","value":"family"}},{"sharingLabel":{"operator":"isNotNull"}}]}]}}"#)))
        }
        #expect(jsonEqual(body, json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[{"genre":{"operator":"is","value":"family"}},{"genre":{"operator":"isNotNull"}}]}]}}"#)))
    }

    @Test("Author and artist text filters look the person up first and add an anyOf of the matches")
    func authorAndArtistFilters() async throws {
        let komga = makeKomga { request in
            switch request.path {
                case "/komga/api/v2/authors":
                    request.queryItems.first { $0.name == "role" }?.value == "writer" ? .fixture("komga-authors") : .json(#"{"content":[],"totalPages":0}"#)
                case "/komga/api/v1/series/list": .fixture("komga-series-page")
                default: nil
            }
        }
        defer { komga.close() }
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [
            .text(id: "author", value: "Aki Writer"),
            .text(id: "artist", value: "Nobody")
        ])
        #expect(komga.server.lines == [
            "GET /komga/api/v2/authors?search=Aki%20Writer&role=writer",
            "GET /komga/api/v2/authors?search=Nobody&role=penciller",
            "POST /komga/api/v1/series/list?page=0&size=20&sort=metadata.titleSort%2Casc"
        ])
        #expect(komga.server.requests[0].header("Authorization") == basicAuth(Self.user, Self.password))
        #expect(jsonEqual(komga.server.requests[2].json, json(#"""
        {"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[
          {"author":{"operator":"is","value":{"name":"Aki Writer","role":"writer"}}},
          {"author":{"operator":"is","value":{"name":"Aki Writer Jr.","role":"writer"}}}
        ]}]}}
        """#)))
    }

    @Test("A genre select (tag search from a series page) becomes a tag condition when the value is a known tag, otherwise a genre")
    func genreSelectUsesKnownTags() async throws {
        let komga = makeKomga(handler: routes([
            "POST /komga/api/v1/series/list": .fixture("komga-series-page"),
            "GET /komga/api/v1/libraries": .fixture("komga-libraries"),
            "GET /komga/api/v1/genres": .json(#"["Action"]"#),
            "GET /komga/api/v1/tags": .json(#"["school","comedy"]"#),
            "GET /komga/api/v1/publishers": .json("[]"),
            "GET /komga/api/v1/languages": .json("[]"),
            "GET /komga/api/v1/age-ratings": .json("[]"),
            "GET /komga/api/v1/series/release-dates": .json("[]"),
            "GET /komga/api/v1/sharing-labels": .json("[]")
        ]))
        defer { komga.close() }
        func lastBody() -> Any? { komga.server.requests.last { $0.path.hasSuffix("series/list") }?.json }
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.select(id: "genre", value: "school")])
        #expect(jsonEqual(lastBody(), json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[{"genre":{"operator":"is","value":"school"}}]}]}}"#)),
                "before the filters were loaded no tags are known")
        _ = try await komga.source.availableFilters()
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.select(id: "genre", value: "school")])
        #expect(jsonEqual(lastBody(), json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[{"tag":{"operator":"is","value":"school"}}]}]}}"#)))
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.select(id: "genre", value: "Action")])
        #expect(jsonEqual(lastBody(), json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"anyOf":[{"genre":{"operator":"is","value":"Action"}}]}]}}"#)))
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [.select(id: "other", value: "x"), .text(id: "c", value: "1")])
        #expect(jsonEqual(lastBody(), json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}}]}}"#)))
    }

    @Test("Details: GET series/<key>; authors are writers, artists are pencillers, tags are genres, series tags, then book-only tags")
    func seriesDetails() async throws {
        let komga = makeKomga(handler: routes(["GET /komga/api/v1/series/0KSERIES00001": .fixture("komga-series")]))
        defer { komga.close() }
        let manga = HonbakoKit.Manga(sourceKey: komga.key, key: "0KSERIES00001", title: "Old title", status: .completed)
        let updated = try await komga.source.refreshBook(manga: manga, needsDetails: true, needsChapters: false)
        #expect(komga.server.lines == ["GET /komga/api/v1/series/0KSERIES00001"])
        let request = try #require(komga.server.requests.first)
        #expect(request.header("Authorization") == basicAuth(Self.user, Self.password))
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Content-Type") == nil)
        #expect(request.body == nil || request.body?.isEmpty == true)
        #expect(MangaShape(updated) == MangaShape(
            key: "0KSERIES00001",
            title: "Contract Series",
            cover: komga.base + "api/v1/series/0KSERIES00001/thumbnail",
            authors: ["Aki Writer"],
            artists: ["Ben Artist", "Aki Writer"],
            summary: "First line.  \nSecond line.",
            url: komga.base + "series/0KSERIES00001",
            tags: ["Adventure", "Slice of Life", "comedy", "school", "alpha", "bonus"],
            status: .ongoing,
            contentRating: .suggestive,
            viewer: .rightToLeft
        ))
        #expect(updated.sourceKey == komga.key)
        #expect(updated.chapters == nil)

        komga.server.resetRequests()
        let untouched = try await komga.source.refreshBook(manga: manga, needsDetails: false, needsChapters: false)
        #expect(untouched == manga)
        #expect(komga.server.requests.isEmpty)
    }

    @Test("Details and chapters are asked for at once, each once, and the details' error is the one thrown")
    func detailsBesideChapters() async throws {
        let details = "GET /komga/api/v1/series/0KSERIES00001", books = "POST /komga/api/v1/books/list"
        let komga = makeKomga { _ in nil }
        defer { komga.close() }
        let server = komga.server
        let askedForBoth: @Sendable () -> Bool = { server.requests.count == 2 }
        func answer(_ table: [String: ContractServer.Reply]) { server.replace(handler: routes(table)) }
        let manga = HonbakoKit.Manga(sourceKey: komga.key, key: "0KSERIES00001", title: "Old title")
        answer([details: .fixture("komga-series").when(askedForBoth), books: .fixture("komga-books")])
        let updated = try await komga.source.refreshBook(manga: manga, needsDetails: true, needsChapters: true)
        #expect(server.requests.count == 2)
        #expect(updated.title == "Contract Series")
        let chapters = try await komga.source.refreshBook(manga: manga, needsDetails: false, needsChapters: true).chapters
        #expect(updated.chapters == chapters && chapters?.isEmpty == false)

        func failure() async -> SourceError? {
            server.resetRequests()
            return await sourceError { _ = try await komga.source.refreshBook(manga: manga, needsDetails: true, needsChapters: true) }
        }
        let refused = ContractServer.Reply.json(#"{"error":"Series"}"#, status: 404), broken = ContractServer.Reply.json(#"{"error":"Books"}"#, status: 500)
        answer([details: refused.when(askedForBoth), books: broken])
        #expect(await failure() == .message("Series"), "Though the chapters failed before it")
        answer([details: .fixture("komga-series"), books: broken])
        #expect(await failure() == .message("Books"))
    }

    @Test("Chapters: POST books/list for the series (unpaged, numberSort desc); books of text are among them")
    func chapters() async throws {
        let komga = makeKomga(handler: routes(["POST /komga/api/v1/books/list": .fixture("komga-books")]))
        defer { komga.close() }
        let manga = HonbakoKit.Manga(sourceKey: komga.key, key: "0KSERIES00001", title: "Contract Series")
        let updated = try await komga.source.refreshBook(manga: manga, needsDetails: false, needsChapters: true)
        #expect(komga.server.lines == ["POST /komga/api/v1/books/list?unpaged=true&sort=metadata.numberSort%2Cdesc"])
        #expect(komga.server.requests.first?.header("Content-Type") == "application/json")
        #expect(jsonEqual(komga.server.requests.first?.json, json(
            #"{"condition":{"allOf":[{"seriesId":{"operator":"is","value":"0KSERIES00001"}},{"deleted":{"operator":"isFalse"}}]}}"#
        )))
        let base = komga.base
        #expect(try #require(updated.chapters).map(ChapterShape.init) == [
            ChapterShape(
                key: "0KBOOK0000003", title: "Volume 3", chapter: nil, volume: 3, date: date(1_623_715_200),
                scanlators: ["Dee Translator", "Fay Translator"], url: base + "book/0KBOOK0000003", language: "en",
                thumbnail: base + "api/v1/books/0KBOOK0000003/thumbnail"
            ),
            ChapterShape(
                key: "0KBOOKEPUB002", title: "Side Story Novel", chapter: nil, volume: 2.7, date: date(1_706_140_800),
                url: base + "book/0KBOOKEPUB002", language: "en", thumbnail: base + "api/v1/books/0KBOOKEPUB002/thumbnail"
            ),
            ChapterShape(
                key: "0KBOOK000002B", title: "Volume 2.5", chapter: nil, volume: 2.5, date: date(1_705_744_800),
                url: base + "book/0KBOOK000002B", language: "en", thumbnail: base + "api/v1/books/0KBOOK000002B/thumbnail"
            ),
            ChapterShape(
                key: "0KBOOK0000001", title: nil, chapter: nil, volume: 1, date: date(1704_873_600.123),
                url: base + "book/0KBOOK0000001", language: "en", thumbnail: base + "api/v1/books/0KBOOK0000001/thumbnail"
            )
        ])
        #expect(updated.chapters?.allSatisfy { !$0.locked } == true)

        UserDefaults.standard.set(true, forKey: "\(komga.key).useChapters")
        let asChapters = try await komga.source.refreshBook(manga: manga, needsDetails: false, needsChapters: true)
        #expect(asChapters.chapters?.map(\.chapterNumber) == [3, 2.7, 2.5, 1])
        #expect(asChapters.chapters?.map(\.volumeNumber) == [nil, nil, nil, nil])
    }

    @Test("Page list: GET books/<chapter key>/pages; JPEG, PNG, GIF and WebP are fetched as is, other types with ?convert=png")
    func pageList() async throws {
        let komga = makeKomga(handler: routes(["GET /komga/api/v1/books/0KBOOK0000003/pages": .fixture("komga-pages")]))
        defer { komga.close() }
        let manga = HonbakoKit.Manga(sourceKey: komga.key, key: "0KSERIES00001", title: "")
        let pages = try await komga.source.loadPages(manga: manga, chapter: .init(key: "0KBOOK0000003"))
        #expect(komga.server.lines == ["GET /komga/api/v1/books/0KBOOK0000003/pages"])
        let prefix = komga.base + "api/v1/books/0KBOOK0000003/pages/"
        #expect(pageURLs(pages) == [prefix + "1", prefix + "2", prefix + "3?convert=png", prefix + "4", prefix + "5?convert=png", prefix + "6"])
        #expect(pages.allSatisfy { $0.note == nil })
        if case .at(_, let context)? = pages.first?.leaf { #expect(context == nil) }
    }

    @Test("A book of text has no pages on the server: its file is fetched, once for each version, and read here")
    func textBook() async throws {
        let book = "/komga/api/v1/books/0KBOOKEPUB002"
        func about(_ hash: String) -> ContractServer.Reply {
            .json(#"{"id":"0KBOOKEPUB002","fileHash":"\#(hash)","media":{"mediaType":"application/epub+zip","mediaProfile":"EPUB","epubDivinaCompatible":false}}"#)
        }
        func table(_ hash: String, file: ContractServer.Reply) -> ContractServer.Handler {
            routes(["GET \(book)/pages": .json("[]"), "GET \(book)": about(hash), "GET \(book)/file": file])
        }
        let novel = ContractServer.Reply(status: 200, body: try SmallEPUB.data(saying: "It was late."))
        let komga = makeKomga(handler: table("one", file: novel))
        defer { komga.close(); URL.cachesDirectory.appending(path: "ServerBooks").child(named: komga.key).erase() }
        func words() async throws -> String? {
            let pages = try await komga.source.loadPages(manga: .init(sourceKey: komga.key, key: "0KSERIES00001", title: ""), chapter: .init(key: "0KBOOKEPUB002"))
            guard pages.count == 1, case let .written(words)? = pages.first?.leaf else { return nil }
            return words
        }
        #expect(try await words()?.contains("It was late.") == true)
        #expect(komga.server.lines == ["GET \(book)/pages", "GET \(book)", "GET \(book)/file"])
        #expect(komga.server.requests.last?.header("Authorization") == basicAuth(Self.user, Self.password))
        #expect(try await words()?.contains("It was late.") == true)
        #expect(komga.server.lines.filter { $0.hasSuffix("/file") }.count == 1, "It is here already")

        komga.server.replace(handler: table("two", file: .init(status: 200, body: try SmallEPUB.data(saying: "It was early."))))
        #expect(try await words()?.contains("It was early.") == true, "Another file on the server")
        komga.server.replace(handler: table("three", file: .json("{}", status: 403)))
        #expect(await sourceError { _ = try await words() } == .message("server.noDownload"))
        let kept = ServerBook(source: komga.key, chapter: "0KBOOKEPUB002")
        #expect(kept.file != nil, "What was fetched before isn't lost to a refusal")
        komga.server.replace(handler: table("four", file: .init(status: 200, body: Data("<html>Sign in</html>".utf8))))
        #expect(await sourceError { _ = try await words() } == .message("error.unknown"))
        #expect(kept.file != nil, "Nor to a page that is no book")
        komga.server.replace(handler: table("four", file: novel))
        #expect(try await words()?.contains("It was late.") == true, "And the page wasn't kept as the book")
    }

    @Test("A book of pictures without pages stays an empty one")
    func emptyBook() async throws {
        let book = "/komga/api/v1/books/0KBOOK0000003"
        let komga = makeKomga(handler: routes(["GET \(book)/pages": .json("[]"), "GET \(book)": .json(#"{"id":"0KBOOK0000003","media":{"mediaProfile":"DIVINA"}}"#)]))
        defer { komga.close() }
        let pages = try await komga.source.loadPages(manga: .init(sourceKey: komga.key, key: "0KSERIES00001", title: ""), chapter: .init(key: "0KBOOK0000003"))
        #expect(pages.isEmpty)
    }

    @Test("Image requests carry the Basic credentials and Accept: image/*")
    func imageRequest() async throws {
        let komga = makeKomga { _ in nil }
        defer { komga.close() }
        let url = komga.base + "api/v1/books/0KBOOK0000003/pages/1"
        let request = try await komga.source.pictureRequest(url: url, context: nil)
        #expect(request.url?.absoluteString == url)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == basicAuth(Self.user, Self.password))
        #expect(request.value(forHTTPHeaderField: "Accept") == "image/*")
        #expect(request.allHTTPHeaderFields?.count == 2)

        HonbakoSecrets.remove(forKey: "\(komga.key).login.password")
        let anonymous = try await komga.source.pictureRequest(url: url, context: nil)
        #expect(anonymous.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(anonymous.value(forHTTPHeaderField: "Accept") == "image/*")

        #expect(await sourceError { _ = try await komga.source.pictureRequest(url: "", context: nil) } == .message("error.invalidAddress"))
        #expect(komga.server.requests.isEmpty)
    }

    @Test("Listings are the server's libraries, as library-<id>")
    func listings() async throws {
        let komga = makeKomga(handler: routes(["GET /komga/api/v1/libraries": .fixture("komga-libraries")]))
        defer { komga.close() }
        let listings = try await komga.source.availableListings()
        #expect(komga.server.lines == ["GET /komga/api/v1/libraries"])
        #expect(listings == [
            .init(id: "library-0KLIBRARY0001", name: "Manga"),
            .init(id: "library-0KLIBRARY0002", name: "Comics")
        ])
    }

    @Test("A library listing asks for its series, page by page")
    func listingRequests() async throws {
        let komga = makeKomga { _ in .fixture("komga-series-page") }
        defer { komga.close() }
        let result = try await komga.source.browseBooks(listing: .init(id: "library-0KLIBRARY0001", name: "Manga"), page: 2)
        #expect(komga.server.lines == ["POST /komga/api/v1/series/list?page=1&size=20&sort=metadata.titleSort%2Casc"])
        #expect(jsonEqual(komga.server.requests.first?.json,
            json(#"{"condition":{"allOf":[{"deleted":{"operator":"isFalse"}},{"libraryId":{"operator":"is","value":"0KLIBRARY0001"}}]}}"#)))
        #expect(result.entries.allSatisfy { $0.sourceKey == komga.key })
        #expect(result.entries.map(\.key) == ["0KSERIES00002", "0KSERIES00003", "0KSERIES00004"])
        #expect(result.hasNextPage, "totalPages 3 > page 2")
    }

    @Test("An unknown listing id returns no entries without a request")
    func unknownListing() async throws {
        let komga = makeKomga { _ in .fixture("komga-series-page") }
        defer { komga.close() }
        let result = try await komga.source.browseBooks(listing: .init(id: "popular", name: ""), page: 1)
        #expect(result.entries.isEmpty)
        #expect(!result.hasNextPage)
        #expect(komga.server.requests.isEmpty)
    }

    @Test("Dynamic filters come from eight metadata endpoints and follow the static ones")
    func searchFilters() async throws {
        let komga = makeKomga(handler: routes([
            "GET /komga/api/v1/libraries": .fixture("komga-libraries"),
            "GET /komga/api/v1/genres": .json(#"["Action","Drama"]"#),
            "GET /komga/api/v1/tags": .json(#"["school","comedy"]"#),
            "GET /komga/api/v1/publishers": .json(#"["Example Press"]"#),
            "GET /komga/api/v1/languages": .json(#"["ja","zz-unknown"]"#),
            "GET /komga/api/v1/age-ratings": .json(#"["None","12","16"]"#),
            "GET /komga/api/v1/series/release-dates": .json(#"["2024","2021"]"#),
            "GET /komga/api/v1/sharing-labels": .json(#"["family"]"#)
        ]))
        defer { komga.close() }
        let filters = try await komga.source.availableFilters()
        #expect(Set(komga.server.lines) == [
            "GET /komga/api/v1/libraries", "GET /komga/api/v1/genres", "GET /komga/api/v1/tags", "GET /komga/api/v1/publishers",
            "GET /komga/api/v1/languages", "GET /komga/api/v1/age-ratings", "GET /komga/api/v1/series/release-dates",
            "GET /komga/api/v1/sharing-labels"
        ])
        #expect(komga.server.requests.count == 8)
        #expect(Array(filters.prefix(4)) == komga.source.fixedFilters)
        let any = NSLocalizedString("general.any")
        func language(_ code: String) -> String {
            Locale.current.localizedString(forIdentifier: code).map { "\($0) (\(code))" } ?? code
        }
        let expected: [HonbakoKit.Filter] = [
            .init("library", NSLocalizedString("backup.part.library"), .pickAny(options(["", "0KLIBRARY0001", "0KLIBRARY0002"], [NSLocalizedString("general.all"), "Manga", "Comics"]), canExclude: true)),
            .init("genre", NSLocalizedString("filter.genre"), .pickAny(options(["", "Action", "Drama"], [any, "Action", "Drama"]), canExclude: true)),
            .init("tag", NSLocalizedString("filter.tag"), .pickAny(options(["", "school", "comedy"], [any, "school", "comedy"]), canExclude: true)),
            .init("publisher", NSLocalizedString("filter.publisher"), .pickAny(options(["", "Example Press"], [any, "Example Press"]), canExclude: true)),
            .init("language", NSLocalizedString("filter.language"), .pickAny(options(["", "ja", "zz-unknown"], [any, language("ja"), language("zz-unknown")]), canExclude: true)),
            .init("age_rating", NSLocalizedString("filter.age"), .pickAny(options(["None", "12", "16"], ["None", "12", "16"]), canExclude: true)),
            .init("release_date", NSLocalizedString("filter.releaseYear"), .pickAny(options(["", "2024", "2021"], [any, "2024", "2021"]), canExclude: true)),
            .init("sharing_label", NSLocalizedString("filter.sharedWith"), .pickAny(options(["", "family"], [any, "family"]), canExclude: true))
        ]
        #expect(Array(filters.dropFirst(4)) == expected)
    }

    @Test("Library and age-rating filters need at least two values; other filters need one; one failed request fails them all")
    func sparseSearchFilters() async throws {
        let komga = makeKomga(handler: routes([
            "GET /komga/api/v1/libraries": .json(#"[{"id":"0KLIBRARY0001","name":"Manga"}]"#),
            "GET /komga/api/v1/genres": .json("[]"),
            "GET /komga/api/v1/tags": .json(#"["solo"]"#),
            "GET /komga/api/v1/publishers": .json("[]"),
            "GET /komga/api/v1/languages": .json("[]"),
            "GET /komga/api/v1/age-ratings": .json(#"["None"]"#),
            "GET /komga/api/v1/series/release-dates": .json("[]"),
            "GET /komga/api/v1/sharing-labels": .json("[]")
        ]))
        defer { komga.close() }
        let filters = try await komga.source.availableFilters()
        #expect(filters.dropFirst(4).map(\.id) == ["tag"])

        komga.server.replace { request in
            request.path == "/komga/api/v1/publishers" ? .json("<html>Bad Gateway</html>", status: 502) : .json("[]")
        }
        #expect(await sourceError { _ = try await komga.source.availableFilters() } == .message("error.unknown"))
    }

    @Test("Settings: name, server, mirrors (once a server is set), basic login with email, and the use-chapters toggle")
    func settings() async throws {
        let komga = makeKomga(name: "My Komga") { _ in nil }
        defer { komga.close() }
        let configured = komga.server.origin + "/komga"
        let settings = try await komga.source.settingSections()
        let expected: [SettingSection] = [
            .init("server.name", note: "server.name.info", rows: [
                .init("name", control: .text(.init(.name, placeholder: "server.komga"), initial: "My Komga"), announces: "name_change"),
            ]),
            .init("server.address", note: "server.address.info", rows: [
                .init("server", control: .text(.init(.webAddress, placeholder: "https://demo.komga.org"), initial: configured),
                      announces: "server_change", refreshes: ["settings", "listings", "content"]),
            ]),
            .init("server.otherAddresses", note: "server.otherAddresses.info", rows: [
                .init("mirrors", title: "server.otherAddresses", control: .lines(placeholder: "server.address")),
            ]),
            .init(rows: [
                .init("login", title: "signIn.title", control: .signIn(.password(byEmail: true)), needs: "server",
                      refreshes: ["content", "listings", "filters"]),
            ]),
            .init("server.more", rows: [
                .init("useChapters", title: "server.booksAsChapters", control: .toggle(note: "server.booksAsChapters.info")),
            ]),
        ]
        #expect(settings == expected)
        #expect(komga.server.requests.isEmpty, "Komga settings send no request")

        let key = "komga.contract-\(UUID().uuidString.prefix(8).lowercased())"
        defer { removeDefaults(prefix: key) }
        let blank = HonbakoKit.Source.komga(key: key, name: "Blank", server: "")
        let blankSettings = try await blank.settingSections()
        #expect(blankSettings.map(\.title) == ["server.name", "server.address", "", "server.more"])
    }

    @Test("Basic login checks GET api/v2/users/me with the entered credentials and succeeds only when the email matches")
    func basicLogin() async throws {
        let komga = makeKomga(loggedIn: false, handler: routes(["GET /komga/api/v2/users/me": .fixture("komga-user")]))
        defer { komga.close() }
        let ok = try await komga.source.signIn(key: "login", username: "reader@example.test", password: "placeholder-pass")
        #expect(ok)
        #expect(komga.server.lines == ["GET /komga/api/v2/users/me"])
        let request = try #require(komga.server.requests.first)
        #expect(request.header("Authorization") == basicAuth("reader@example.test", "placeholder-pass"))
        #expect(request.header("Accept") == "application/json")
        #expect(HonbakoSecrets.string(forKey: "\(komga.key).login.username") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(komga.key).login.password") == nil)

        #expect(try await komga.source.signIn(key: "login", username: "READER@example.test", password: "placeholder-pass") == false,
                "the email comparison is exact")
        komga.server.replace { _ in .fixture("komga-error-unauthorized", status: 401) }
        #expect(try await komga.source.signIn(key: "login", username: "reader@example.test", password: "wrong") == false)
        komga.server.replace { _ in nil }
        #expect(try await komga.source.signIn(key: "login", username: "reader@example.test", password: "placeholder-pass") == false)
    }

    @Test("name_change and server_change normalise the stored value first; other notifications are ignored")
    func notificationNormalisation() async throws {
        let komga = makeKomga(name: "Shelf") { _ in nil }
        defer { komga.close() }
        let defaults = UserDefaults.standard
        defaults.set("  Shelf  ", forKey: "\(komga.key).name")
        try await komga.source.settingChanged(notification: "name_change")
        #expect(defaults.string(forKey: "\(komga.key).name") == "Shelf", "spaces are trimmed (not newlines)")

        defaults.set("https://moved.contract.invalid/komga/", forKey: "\(komga.key).server")
        try await komga.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(komga.key).server") == "https://moved.contract.invalid/komga", "one trailing slash is removed")

        defaults.set(" https://moved.contract.invalid/komga// ", forKey: "\(komga.key).server")
        try await komga.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(komga.key).server") == "https://moved.contract.invalid/komga//",
                "the slash is checked before trimming, so it takes another round to normalise")
        try await komga.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(komga.key).server") == "https://moved.contract.invalid/komga/")

        try await komga.source.settingChanged(notification: "login")
        try await komga.source.settingChanged(notification: "something_else")
        #expect(komga.server.requests.isEmpty)
    }

    @Test("A changed name or server is written to the stored connection; a rename also reloads the source")
    func renamePersists() async throws {
        let manager = SourceList.shared
        await manager.ready()
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let key = try #require(await manager.add(.komga, named: "Contract Rename \(suffix)", at: URL(string: "https://komga-rename.contract.invalid/base/")!))
        defer { removeDefaults(prefix: key) }
        func stored() async -> SavedSource? { await SavedSource.find(key) }

        let source = try #require(await manager.source(key))
        UserDefaults.standard.set("Contract Renamed \(suffix)", forKey: "\(key).name")
        try await source.settingChanged(notification: "name_change")
        #expect(await eventually { await stored()?.name == "Contract Renamed \(suffix)" })
        #expect(await stored()?.address == "https://komga-rename.contract.invalid/base/")
        #expect(await eventually { await manager.source(key)?.name == "Contract Renamed \(suffix)" })

        let reloaded = try #require(await manager.source(key))
        UserDefaults.standard.set("https://komga-moved.contract.invalid/other", forKey: "\(key).server")
        try await reloaded.settingChanged(notification: "server_change")
        #expect(await eventually { await stored()?.address == "https://komga-moved.contract.invalid/other" })
        #expect(await stored()?.name == "Contract Renamed \(suffix)")
        #expect(await stored()?.key == key)

        await manager.remove(key)
    }

    @Test("Errors: HTTP status is ignored; a decodable body wins, a Komga error body becomes its error text, a refused sign-in says so, else UNKNOWN_ERROR; no answer is networkError")
    func errorMapping() async throws {
        let komga = makeKomga { _ in nil }
        defer { komga.close() }
        let manga = HonbakoKit.Manga(sourceKey: komga.key, key: "0KSERIES00001", title: "")
        func details() async -> SourceError? {
            await sourceError { _ = try await komga.source.refreshBook(manga: manga, needsDetails: true, needsChapters: false) }
        }
        komga.server.replace { _ in .fixture("komga-series", status: 500) }
        #expect(await details() == nil, "a 500 with a valid series body still succeeds")
        komga.server.replace { _ in .fixture("komga-error-not-found", status: 404) }
        #expect(await details() == .message("Not Found"))
        komga.server.replace { _ in .fixture("komga-error-unauthorized", status: 401) }
        #expect(await details() == .message("error.notSignedIn"))
        komga.server.replace { _ in .json(#"{"id":"0KSERIES00001"}"#) }
        #expect(await details() == .message("error.unknown"), "a series missing required fields doesn't decode")
        komga.server.replace { _ in .json("<html>Proxy error</html>", status: 502) }
        #expect(await details() == .message("error.unknown"))
        komga.server.replace { _ in nil }
        #expect(await details() == .unreachable)
    }

    @Test("Mirrors: on a network error the next URL is tried; a working mirror is tried first next time and used for result URLs")
    func mirrorFallback() async throws {
        let mirror = ContractServer("komga-mirror") { request in
            request.path == "/mirror/api/v1/series/list" ? .fixture("komga-series-page") : nil
        }
        defer { mirror.close() }
        let komga = makeKomga { _ in nil }
        defer { komga.close() }
        UserDefaults.standard.set([mirror.origin + "/mirror"], forKey: "\(komga.key).mirrors")

        let first = try await komga.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(komga.server.lines == ["POST /komga/api/v1/series/list?page=0&size=20&sort=metadata.titleSort%2Casc"])
        #expect(mirror.lines == ["POST /mirror/api/v1/series/list?page=0&size=20&sort=metadata.titleSort%2Casc"])
        #expect(mirror.requests.first?.header("Authorization") == basicAuth(Self.user, Self.password))
        #expect(first.entries.first?.cover == mirror.origin + "/mirror/api/v1/series/0KSERIES00002/thumbnail")
        #expect(first.entries.first?.url?.absoluteString == mirror.origin + "/mirror/series/0KSERIES00002")

        komga.server.resetRequests(); mirror.resetRequests()
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(komga.server.requests.isEmpty)
        #expect(mirror.requests.count == 1)

        komga.server.replace(handler: routes(["POST /komga/api/v1/series/list": .fixture("komga-series-page")]))
        mirror.replace { _ in nil }
        komga.server.resetRequests(); mirror.resetRequests()
        let back = try await komga.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(mirror.requests.count == 1)
        #expect(komga.server.requests.count == 1)
        #expect(back.entries.first?.cover == komga.base + "api/v1/series/0KSERIES00002/thumbnail")
        komga.server.resetRequests(); mirror.resetRequests()
        _ = try await komga.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(komga.server.requests.count == 1)
        #expect(mirror.requests.isEmpty)
    }

    @Test("Mirrors: only network errors move on; a server error is final; when every URL fails the error is networkError")
    func mirrorErrors() async throws {
        let mirror = ContractServer("komga-mirror") { _ in .fixture("komga-series-page") }
        defer { mirror.close() }
        let komga = makeKomga { _ in .fixture("komga-error-unauthorized", status: 401) }
        defer { komga.close() }
        UserDefaults.standard.set([mirror.origin + "/mirror/"], forKey: "\(komga.key).mirrors")

        #expect(await sourceError { _ = try await komga.source.searchBooks(query: nil, page: 1) } == .message("error.notSignedIn"))
        #expect(mirror.requests.isEmpty)

        komga.server.replace { _ in nil }
        mirror.replace { _ in nil }
        #expect(await sourceError { _ = try await komga.source.searchBooks(query: nil, page: 1) } == .unreachable)
        #expect(komga.server.requests.count == 2)
        #expect(mirror.requests.count == 1)
    }
}
