@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite(.serialized)
struct HonbakoKavitaContractTests {
    static let token = "placeholder.jwt.token"
    static let refresh = "placeholder-refresh-token"
    static let apiKey = "placeholder-api-key"

    struct Harness {
        let key: String
        let server: ContractServer
        let source: HonbakoKit.Source
        var base: String { server.origin + "/kavita/" }
        var apiKey: String { HonbakoKavitaContractTests.apiKey }

        func close() {
            server.close()
            removeDefaults(prefix: key)
        }
    }

    private func makeKavita(
        name: String = "Contract Kavita",
        loggedIn: Bool = true,
        handler: @escaping ContractServer.Handler
    ) -> Harness {
        let key = "kavita.contract-\(UUID().uuidString.prefix(8).lowercased())"
        let server = ContractServer("kavita", handler: handler)
        let defaults = UserDefaults.standard
        defaults.set(server.origin + "/kavita", forKey: "\(key).server")
        if loggedIn {
            HonbakoSecrets.set(Self.token, forKey: "\(key).token")
            HonbakoSecrets.set(Self.refresh, forKey: "\(key).refreshToken")
            HonbakoSecrets.set(Self.apiKey, forKey: "\(key).apiKey")
        }
        let source = HonbakoKit.Source.kavita(key: key, name: name, server: server.origin + "/kavita")
        return Harness(key: key, server: server, source: source)
    }

    private func routes(_ table: [String: ContractServer.Reply]) -> ContractServer.Handler {
        { request in table["\(request.method) \(request.target)"] ?? table["\(request.method) \(request.path)"] ?? .fixture("kavita-error-not-found", status: 404) }
    }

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

    private func modified(_ fixture: String, _ changes: [String: Any]) -> ContractServer.Reply {
        var object = (ContractFixtures.json(fixture) as? [String: Any]) ?? [:]
        for (key, value) in changes { object[key] = value }
        return .init(body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }

    private func statements(_ text: String, sort: String? = nil) -> Any? {
        json(#"{"statements":"# + text + #","combination":1,"limitTo":0"# + (sort.map { #","sortOptions":"# + $0 } ?? "") + "}")
    }

    private func options(_ ids: [String], _ titles: [String]) -> [HonbakoKit.Filter.Option] {
        zip(ids, titles).map { .init($0, $1) }
    }

    @Test("The Kavita source description: identity, URLs from <key>.server, configuration, static filters and features")
    func sourceDescription() throws {
        let key = "kavita.contract-\(UUID().uuidString.prefix(8).lowercased())"
        defer { removeDefaults(prefix: key) }
        #expect(HonbakoKit.Source.kavita(key: key, name: "Shelf", server: "https://ignored.contract.invalid").urls.isEmpty)
        UserDefaults.standard.set("https://books.contract.invalid/kavita", forKey: "\(key).server")
        let source = HonbakoKit.Source.kavita(key: key, name: "Shelf", server: "https://other.contract.invalid")
        #expect(KavitaSource.sourceKeyPrefix == "kavita")
        #expect(source.key == key)
        #expect(source.name == "Shelf")
        #expect(source.version == 1)
        #expect(source.languages == ["multi"])
        #expect(source.urls == [URL(string: "https://books.contract.invalid/kavita")!])
        #expect(source.contentRating == .safe)
        #expect(source.imageUrl == nil)
        #expect(source.provider is KavitaSource)
        #expect(source.provider.offersListings)
        let sortOptions = ["sort.name", "sort.added", "sort.changed", "sort.chapterAdded", "sort.length",
                           "sort.published", "sort.read", "sort.rating", "sort.shuffled"].map { NSLocalizedString($0) }
        let statusOptions = ["status.ongoing", "status.paused", "status.complete", "status.stopped", "status.ended"].map { NSLocalizedString($0) }
        let formatOptions = ["filter.format.images", "filter.format.epub", "filter.format.pdf", "filter.format.archive"].map { NSLocalizedString($0) }
        let expectedFilters: [HonbakoKit.Filter] = [
            .init("author", NSLocalizedString("filter.author"), .text(placeholder: NSLocalizedString("filter.author"))),
            .init("artist", NSLocalizedString("filter.artist"), .text(placeholder: NSLocalizedString("filter.artist"))),
            .init("sort", NSLocalizedString("sort.title"), .sort(sortOptions, initial: .init(index: 0, ascending: true))),
            .init("2", NSLocalizedString("status.title"), .pickAny(options(["0", "1", "2", "3", "4"], statusOptions), canExclude: true)),
            .init("21", NSLocalizedString("filter.format"), .pickAny(options(["0", "3", "4", "1"], formatOptions), canExclude: true))
        ]
        #expect(source.fixedFilters == expectedFilters)
    }

    @Test("Requests carry the stored JWT as a Bearer token, or else the stored cookie; with neither they fail with NOT_LOGGED_IN")
    func authentication() async throws {
        let kavita = makeKavita(handler: routes(["GET /kavita/api/library/libraries": .fixture("kavita-libraries")]))
        defer { kavita.close() }
        _ = try await kavita.source.availableListings()
        let request = try #require(kavita.server.requests.first)
        #expect(request.line == "GET /kavita/api/library/libraries")
        #expect(request.header("Authorization") == "Bearer \(Self.token)")
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Content-Type") == nil)
        #expect(request.header("Cookie") == nil)

        let defaults = UserDefaults.standard
        HonbakoSecrets.remove(forKey: "\(kavita.key).token")
        HonbakoSecrets.set(".AspNetCore.Cookies=placeholder-cookie", forKey: "\(kavita.key).cookie")
        kavita.server.resetRequests()
        _ = try await kavita.source.availableListings()
        #expect(kavita.server.requests.first?.header("Cookie") == ".AspNetCore.Cookies=placeholder-cookie")
        #expect(kavita.server.requests.first?.header("Authorization") == nil)

        HonbakoSecrets.set(Self.token, forKey: "\(kavita.key).token")
        kavita.server.resetRequests()
        _ = try await kavita.source.availableListings()
        #expect(kavita.server.requests.first?.header("Authorization") == "Bearer \(Self.token)")
        #expect(kavita.server.requests.first?.header("Cookie") == nil)

        HonbakoSecrets.remove(forKey: "\(kavita.key).token")
        HonbakoSecrets.remove(forKey: "\(kavita.key).cookie")
        kavita.server.resetRequests()
        #expect(await sourceError { _ = try await kavita.source.availableListings() } == .message("error.notSignedIn"))
        #expect(kavita.server.requests.isEmpty, "the API key alone doesn't authorise API calls")

        HonbakoSecrets.set(Self.token, forKey: "\(kavita.key).token")
        defaults.removeObject(forKey: "\(kavita.key).server")
        #expect(await sourceError { _ = try await kavita.source.availableListings() } == .message("error.noServer"))
        #expect(await sourceError { _ = try await kavita.source.siteAddress() } == .message("error.noServer"))
        #expect(kavita.server.requests.isEmpty)
    }

    @Test("siteAddress is the configured server with a trailing slash")
    func baseURL() async throws {
        let kavita = makeKavita { _ in nil }
        defer { kavita.close() }
        #expect(try await kavita.source.siteAddress() == URL(string: kavita.base))
    }

    @Test("Search posts a filter to api/series/v2: the query is a seriesName 'matches' statement; there is no paging")
    func searchRequest() async throws {
        let kavita = makeKavita(handler: routes(["POST /kavita/api/series/v2": .fixture("kavita-series-list")]))
        defer { kavita.close() }
        let result = try await kavita.source.searchBooks(query: "Read", page: 3, filters: [])
        #expect(kavita.server.lines == ["POST /kavita/api/series/v2"])
        let request = try #require(kavita.server.requests.first)
        #expect(request.header("Authorization") == "Bearer \(Self.token)")
        #expect(request.header("Content-Type") == "application/json")
        #expect(request.header("Accept") == "application/json")
        #expect(jsonEqual(request.json, statements(#"[{"comparison":7,"field":1,"value":"Read"}]"#)))
        #expect(!result.hasNextPage, "search never has a next page; the page number isn't sent")
        #expect(result.entries.map(MangaShape.init) == [
            MangaShape(key: "12", title: "Read Your Way", cover: kavita.base + "api/image/series-cover?seriesId=12&apiKey=\(Self.apiKey)",
                       url: kavita.base + "library/2/series/12"),
            MangaShape(key: "13", title: "Side Quest", cover: kavita.base + "api/image/series-cover?seriesId=13&apiKey=\(Self.apiKey)",
                       url: kavita.base + "library/3/series/13")
        ])
        #expect(result.entries.allSatisfy { $0.sourceKey == kavita.key && $0.status == .unknown && $0.contentRating == .unknown })

        kavita.server.resetRequests()
        _ = try await kavita.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(jsonEqual(kavita.server.requests.first?.json, statements("[]")))
        kavita.server.resetRequests()
        _ = try await kavita.source.searchBooks(query: "", page: 1, filters: [])
        #expect(jsonEqual(kavita.server.requests.first?.json, statements(#"[{"comparison":7,"field":1,"value":""}]"#)),
                "an empty query still adds the statement; only nil leaves it out")
    }

    @Test("The sort filter maps to Kavita sort fields 1–9; out-of-range indexes sort by name", arguments: [
        (0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 7), (7, 8), (8, 9), (9, 1)
    ])
    func sortFields(index: Int, field: Int) async throws {
        let kavita = makeKavita(handler: routes(["POST /kavita/api/series/v2": .fixture("kavita-series-list")]))
        defer { kavita.close() }
        _ = try await kavita.source.searchBooks(query: nil, page: 1, filters: [.sort(.init(index: index, ascending: index.isMultiple(of: 2)))])
        #expect(jsonEqual(kavita.server.requests.first?.json, statements("[]", sort: #"{"sortField":\#(field),"isAscending":\#(index.isMultiple(of: 2))}"#)))
    }

    @Test("Filters: multi-selects send comma-joined contains / notContains statements; author and artist are looked up by exact name")
    func filterStatements() async throws {
        let kavita = makeKavita(handler: routes([
            "GET /kavita/api/metadata/people-by-role?role=3": .fixture("kavita-people-writers"),
            "GET /kavita/api/metadata/people-by-role?role=4": .fixture("kavita-people-pencillers"),
            "POST /kavita/api/series/v2": .fixture("kavita-series-list")
        ]))
        defer { kavita.close() }
        _ = try await kavita.source.searchBooks(query: nil, page: 1, filters: [
            .text(id: "author", value: "Ana Author"),
            .text(id: "artist", value: "Pat"),
            .multiselect(id: "2", included: ["0", "2"], excluded: ["3"]),
            .multiselect(id: "21", included: [], excluded: ["3"]),
            .multiselect(id: "not-a-field", included: ["x"], excluded: []),
            .multiselect(id: "999", included: ["x"], excluded: []),
            .multiselect(id: "6", included: [], excluded: [])
        ])
        #expect(kavita.server.lines == [
            "GET /kavita/api/metadata/people-by-role?role=3",
            "GET /kavita/api/metadata/people-by-role?role=4",
            "POST /kavita/api/series/v2"
        ])
        #expect(jsonEqual(kavita.server.requests.last?.json, statements(#"""
        [{"comparison":0,"field":17,"value":"101"},
         {"comparison":5,"field":2,"value":"0,2"},
         {"comparison":8,"field":2,"value":"3"},
         {"comparison":8,"field":21,"value":"3"}]
        """#)))
        #expect(kavita.server.requests[0].header("Authorization") == "Bearer \(Self.token)")
    }

    private func filterRoutes() -> [String: ContractServer.Reply] {
        [
            "GET /api/library/libraries": .fixture("kavita-libraries"),
            "GET /api/metadata/genres?context=1": .json(#"[{"id":4,"title":"Fantasy"},{"id":7,"title":"Comedy"}]"#),
            "GET /api/metadata/tags": .fixture("kavita-tags"),
            "GET /api/metadata/people-by-role?role=10": .fixture("kavita-people-publishers"),
            "GET /api/metadata/languages": .fixture("kavita-languages"),
            "GET /api/metadata/age-ratings": .fixture("kavita-age-ratings"),
            "POST /kavita/api/series/v2": .fixture("kavita-series-list")
        ]
    }

    @Test("A genre select (tag search from a series page) matches a loaded genre title first, then a tag title")
    func genreSelect() async throws {
        let kavita = makeKavita(handler: routes(filterRoutes()))
        defer { kavita.close() }
        func body(_ value: String) async throws -> Any? {
            kavita.server.resetRequests()
            _ = try await kavita.source.searchBooks(query: nil, page: 1, filters: [.select(id: "genre", value: value)])
            return kavita.server.requests.last?.json
        }
        #expect(jsonEqual(try await body("Fantasy"), statements("[]")), "nothing is known before the filters are loaded")
        _ = try await kavita.source.availableFilters()
        #expect(jsonEqual(try await body("Fantasy"), statements(#"[{"comparison":5,"field":18,"value":"4"}]"#)))
        #expect(jsonEqual(try await body("Magic"), statements(#"[{"comparison":5,"field":6,"value":"9"}]"#)))
        #expect(jsonEqual(try await body("Unknown"), statements("[]")))
    }

    @Test("Details: GET api/Series/<key> and api/Series/metadata; writers are authors, pencillers artists, tags are genres then tags")
    func seriesDetails() async throws {
        let kavita = makeKavita(handler: routes([
            "GET /kavita/api/Series/12": .fixture("kavita-series"),
            "GET /kavita/api/Series/metadata?seriesId=12": .fixture("kavita-series-metadata")
        ]))
        defer { kavita.close() }
        let manga = HonbakoKit.Manga(sourceKey: kavita.key, key: "12", title: "")
        let updated = try await kavita.source.refreshBook(manga: manga, needsDetails: true, needsChapters: false)
        #expect(kavita.server.lines == ["GET /kavita/api/Series/12", "GET /kavita/api/Series/metadata?seriesId=12"])
        #expect(MangaShape(updated) == MangaShape(
            key: "12",
            title: "Read Your Way",
            cover: kavita.base + "api/image/series-cover?seriesId=12&apiKey=\(Self.apiKey)",
            authors: ["Ana Author"],
            artists: ["Pat Penciller", "Quinn Penciller"],
            summary: "A long summary.\nWith two lines.",
            url: kavita.base + "library/2/series/12",
            tags: ["Fantasy", "Comedy", "Magic"],
            status: .ongoing,
            contentRating: .suggestive,
            viewer: .unknown
        ))
    }

    @Test("Publication status 0–4 and age rating map to the app's status and content rating", arguments: [
        (0, HonbakoKit.PublishingStatus.ongoing), (1, .hiatus), (2, .completed), (3, .cancelled), (4, .completed)
    ])
    func publicationStatus(status: Int, expected: HonbakoKit.PublishingStatus) async throws {
        let kavita = makeKavita(handler: routes([
            "GET /kavita/api/Series/12": .fixture("kavita-series"),
            "GET /kavita/api/Series/metadata?seriesId=12": modified("kavita-series-metadata", ["publicationStatus": status])
        ]))
        defer { kavita.close() }
        let updated = try await kavita.source.refreshBook(manga: .init(sourceKey: kavita.key, key: "12", title: ""), needsDetails: true, needsChapters: false)
        #expect(updated.status == expected)
    }

    @Test("Kavita age ratings: ≥10 is NSFW, 8–9 suggestive, 2–7 safe, ≤1 (unknown, pending, not applicable) unknown", arguments: [
        (-1, ContentRating.unknown), (0, .unknown), (1, .unknown), (2, .safe), (7, .safe), (8, .suggestive), (9, .suggestive),
        (10, .nsfw), (14, .nsfw)
    ])
    func ageRating(rating: Int, expected: ContentRating) async throws {
        let kavita = makeKavita(handler: routes([
            "GET /kavita/api/Series/12": .fixture("kavita-series"),
            "GET /kavita/api/Series/metadata?seriesId=12": modified("kavita-series-metadata", ["ageRating": rating])
        ]))
        defer { kavita.close() }
        let updated = try await kavita.runnerUpdate(key: "12")
        #expect(updated.contentRating == expected)
    }

    @Test("Chapters come from api/Series/volumes: books of text among them, ±100000 placeholders become nil, loose chapters first, then volumes descending")
    func chapters() async throws {
        let kavita = makeKavita(handler: routes(["GET /kavita/api/Series/volumes?seriesId=12": .fixture("kavita-volumes")]))
        defer { kavita.close() }
        let updated = try await kavita.source.refreshBook(manga: .init(sourceKey: kavita.key, key: "12", title: ""), needsDetails: false, needsChapters: true)
        #expect(kavita.server.lines == ["GET /kavita/api/Series/volumes?seriesId=12"])
        let base = kavita.base
        func thumb(_ id: Int) -> String { base + "api/image/chapter-cover?chapterId=\(id)&apiKey=\(Self.apiKey)" }
        func url(_ id: Int) -> String { base + "library/1/series/12/chapter/\(id)" }
        let shapes = try #require(updated.chapters).map(ChapterShape.init)
        #expect(shapes == [
            ChapterShape(key: "502", title: nil, chapter: 12.5, volume: nil, date: date(1_709_366_400), url: url(502), language: nil, thumbnail: thumb(502)),
            ChapterShape(key: "501", title: "The Eleventh", chapter: 11, volume: nil, date: date(1_709_296_496.123), url: url(501), language: "ja", thumbnail: thumb(501)),
            ChapterShape(key: "541", title: "Omake Special", chapter: nil, volume: nil, date: date(1_712_781_040), url: url(541), language: "ja", thumbnail: thumb(541)),
            ChapterShape(key: "531", title: "Light Novel", chapter: nil, volume: 3, date: date(1_712_781_040), url: url(531), language: "en", thumbnail: thumb(531)),
            ChapterShape(key: "522", title: "Eight", chapter: 8, volume: 2, date: date(1_712_781_040.123), url: url(522), language: "en", thumbnail: thumb(522)),
            ChapterShape(key: "521", title: "Seven", chapter: 7, volume: 2, date: date(1712_781_040.123), url: url(521), language: "en", thumbnail: thumb(521)),
            ChapterShape(key: "511", title: nil, chapter: nil, volume: 1, date: date(1_709_457_011.5), url: url(511), language: "ja", thumbnail: thumb(511))
        ])
    }

    @Test("Page list: GET api/Series/chapter, then one api/Reader/image URL per page, 0-based, with the API key")
    func pageList() async throws {
        let kavita = makeKavita(handler: routes(["GET /kavita/api/Series/chapter?chapterId=501": .fixture("kavita-chapter")]))
        defer { kavita.close() }
        let pages = try await kavita.source.loadPages(manga: .init(sourceKey: kavita.key, key: "12", title: ""), chapter: .init(key: "501"))
        #expect(kavita.server.lines == ["GET /kavita/api/Series/chapter?chapterId=501"])
        #expect(pageURLs(pages) == (0..<30).map { kavita.base + "api/Reader/image?chapterId=501&page=\($0)&apiKey=\(Self.apiKey)&extractPdf=true" })
        #expect(pages.allSatisfy { $0.note == nil })
    }

    @Test("A book of text is fetched as a file, once, and read here")
    func textBook() async throws {
        let about = #"{"id":531,"pages":9,"files":[{"id":9031,"bytes":800000,"format":3,"created":"2024-04-10T20:30:40"}]}"#
        let kavita = makeKavita(handler: routes([
            "GET /kavita/api/Series/chapter?chapterId=531": .json(about),
            "GET /kavita/api/Download/chapter?chapterId=531": .init(status: 200, body: try SmallEPUB.data(saying: "It was late."))
        ]))
        defer { kavita.close(); URL.cachesDirectory.appending(path: "ServerBooks").child(named: kavita.key).erase() }
        for _ in 1...2 {
            let pages = try await kavita.source.loadPages(manga: .init(sourceKey: kavita.key, key: "12", title: ""), chapter: .init(key: "531"))
            guard pages.count == 1, case let .written(words)? = pages.first?.leaf else { Issue.record("One page of text"); return }
            #expect(words.contains("It was late."))
        }
        #expect(kavita.server.lines == ["chapter?chapterId=531", "Download"].map { $0 == "Download" ? "GET /kavita/api/Download/chapter?chapterId=531" : "GET /kavita/api/Series/" + $0 }
            + ["GET /kavita/api/Series/chapter?chapterId=531"])
        #expect(kavita.server.requests[1].header("Authorization") == "Bearer \(Self.token)")

        kavita.server.replace(handler: routes([
            "GET /kavita/api/Series/chapter?chapterId=531": .json(about.replacingOccurrences(of: "800000", with: "900000")),
            "GET /kavita/api/Download/chapter?chapterId=531": .init(status: 400, body: Data("permission-denied".utf8))
        ]))
        #expect(await sourceError {
            _ = try await kavita.source.loadPages(manga: .init(sourceKey: kavita.key, key: "12", title: ""), chapter: .init(key: "531"))
        } == .message("server.noDownload"))
    }

    @Test("Image requests only ask for image/*; the API key in the URL authorises them")
    func imageRequest() async throws {
        let kavita = makeKavita { _ in nil }
        defer { kavita.close() }
        let url = kavita.base + "api/Reader/image?chapterId=501&page=0&apiKey=\(Self.apiKey)&extractPdf=true"
        let request = try await kavita.source.pictureRequest(url: url, context: nil)
        #expect(request.url?.absoluteString == url)
        #expect(request.allHTTPHeaderFields == ["Accept": "image/*"])
        #expect(await sourceError { _ = try await kavita.source.pictureRequest(url: "", context: nil) } == .message("error.invalidAddress"))
    }

    @Test("Listings are the server's libraries, as library-<id>")
    func listings() async throws {
        let kavita = makeKavita(handler: routes(["GET /kavita/api/library/libraries": .fixture("kavita-libraries")]))
        defer { kavita.close() }
        #expect(try await kavita.source.availableListings() == [
            .init(id: "library-2", name: "Manga"),
            .init(id: "library-3", name: "Comics")
        ])
    }

    @Test("A library lists its whole content from one request; other listings throw without one")
    func listingRequests() async throws {
        let kavita = makeKavita { _ in .fixture("kavita-series-list") }
        defer { kavita.close() }
        let result = try await kavita.source.browseBooks(listing: .init(id: "library-3", name: "Comics"), page: 1)
        #expect(kavita.server.lines == ["POST /kavita/api/series/v2"])
        #expect(!result.hasNextPage)
        #expect(result.entries.allSatisfy { $0.sourceKey == kavita.key })
        #expect(result.entries.map(\.key) == ["12", "13"])
        #expect(jsonEqual(kavita.server.requests.first?.json, statements(#"[{"comparison":0,"field":19,"value":"3"}]"#)))
        kavita.server.resetRequests()
        #expect(await sourceError { _ = try await kavita.source.browseBooks(listing: .init(id: "popular", name: ""), page: 1) } == .message("Invalid listing"))
        #expect(kavita.server.requests.isEmpty)
    }

    @Test("Dynamic filters come from six metadata endpoints, addressed from the server root (leading slash)")
    func searchFilters() async throws {
        let kavita = makeKavita(handler: routes(filterRoutes()))
        defer { kavita.close() }
        let filters = try await kavita.source.availableFilters()
        #expect(Set(kavita.server.lines) == [
            "GET /api/library/libraries", "GET /api/metadata/genres?context=1", "GET /api/metadata/tags",
            "GET /api/metadata/people-by-role?role=10", "GET /api/metadata/languages", "GET /api/metadata/age-ratings"
        ])
        #expect(kavita.server.requests.allSatisfy { $0.header("Authorization") == "Bearer \(Self.token)" })
        #expect(Array(filters.prefix(5)) == kavita.source.fixedFilters)
        let expected: [HonbakoKit.Filter] = [
            .init("19", NSLocalizedString("backup.part.library"), .pickAny(options(["2", "3"], ["Manga", "Comics"]), canExclude: true)),
            .init("18", NSLocalizedString("filter.genre"), .pickAny(options(["4", "7"], ["Fantasy", "Comedy"]), canExclude: true)),
            .init("6", NSLocalizedString("filter.tag"), .pickAny(options(["9", "10"], ["Magic", "School"]), canExclude: true)),
            .init("10", NSLocalizedString("filter.publisher"), .pickAny(options(["300"], ["Example Press"]), canExclude: true)),
            .init("3", NSLocalizedString("filter.language"), .pickAny(options(["ja", "en"], ["Japanese", "English"]), canExclude: true)),
            .init("4", NSLocalizedString("filter.age"), .pickAny(options(["0", "9"], ["Unknown", "Mature 15+"]), canExclude: true))
        ]
        #expect(Array(filters.dropFirst(5)) == expected)
    }

    @Test("Filter requests drop a reverse-proxy path prefix (current behaviour, likely a bug)")
    func searchFiltersLosePathPrefix() async throws {
        let kavita = makeKavita { _ in .json("[]") }
        defer { kavita.close() }
        _ = try await kavita.source.availableFilters()
        let paths = Set(kavita.server.requests.map(\.path))
        withKnownIssue("filter endpoints should keep the /kavita prefix like every other request", isIntermittent: true) {
            #expect(paths.allSatisfy { $0.hasPrefix("/kavita/") })
        }
        #expect(paths.allSatisfy { $0.hasPrefix("/api/") })
        kavita.server.replace { request in
            switch request.path {
                case "/api/library/libraries": .json(#"[{"id":2,"name":"Manga"}]"#)
                case "/api/metadata/age-ratings": .json(#"[{"value":0,"title":"Unknown"}]"#)
                case "/api/metadata/tags": .json(#"[{"id":9,"title":"Magic"}]"#)
                default: .json("[]")
            }
        }
        let sparse = try await kavita.source.availableFilters()
        #expect(sparse.dropFirst(5).map(\.id) == ["6"])
    }

    private static let everything = ["content", "listings", "filters", "settings"]

    private func expectedSettings(_ harness: Harness, name: String, extra: [SettingSection]) -> [SettingSection] {
        [
            .init("server.name", note: "server.name.info", rows: [
                .init("name", control: .text(.init(.name, placeholder: "server.kavita"), initial: name), announces: "name_change"),
            ]),
            .init("server.address", note: "server.address.info", rows: [
                .init("server", control: .text(.init(.webAddress, placeholder: "https://demo.kavitareader.com"),
                                               initial: harness.server.origin + "/kavita"),
                      announces: "server_change", refreshes: ["settings", "listings", "content"]),
            ]),
            .init("server.otherAddresses", note: "server.otherAddresses.info", rows: [
                .init("mirrors", title: "server.otherAddresses", control: .lines(placeholder: "server.address")),
            ]),
            .init(note: "signIn.apiKey.info", rows: [
                .init("login_key", title: "signIn.apiKey", control: .text(.init(.code, placeholder: "signIn.apiKey")), needs: "server",
                      announces: "login_key", refreshes: Self.everything),
            ]),
        ] + extra
    }

    private func basicLoginSetting() -> SettingSection {
        .init(rows: [.init("login", title: "signIn.method.password", control: .signIn(.password()), needs: "server", unless: "login_oidc",
                           announces: "login", refreshes: Self.everything)])
    }

    private func oidcLoginSetting(_ harness: Harness) throws -> SettingSection {
        let page = try #require(URL(string: harness.server.origin + "/oidc/login"))
        return .init(rows: [.init("login_oidc", title: "signIn.useSingleSignOn", control: .signIn(.page(page)), needs: "server", unless: "login",
                                  announces: "login_oidc", refreshes: Self.everything)])
    }

    @Test("Settings: name, server, mirrors, API key, then basic and OIDC login items depending on the server's OIDC settings")
    func settings() async throws {
        let kavita = makeKavita(name: "My Kavita") { _ in .fixture("kavita-error-not-found", status: 404) }
        defer { kavita.close() }
        #expect(try await kavita.source.settingSections() == expectedSettings(kavita, name: "My Kavita", extra: []))
        #expect(kavita.server.lines == ["GET /kavita/api/settings/oidc"])
        let probe = try #require(kavita.server.requests.first)
        #expect(probe.header("Authorization") == nil, "the OIDC probe is unauthenticated")

        kavita.server.replace(handler: routes(["GET /kavita/api/settings/oidc": .fixture("kavita-oidc")]))
        #expect(try await kavita.source.settingSections() == expectedSettings(kavita, name: "My Kavita", extra: try [basicLoginSetting(), oidcLoginSetting(kavita)]))

        let defaults = UserDefaults.standard
        defaults.set("logged_in", forKey: "\(kavita.key).login")
        #expect(try await kavita.source.settingSections() == expectedSettings(kavita, name: "My Kavita", extra: [basicLoginSetting()]))
        defaults.removeObject(forKey: "\(kavita.key).login")
        defaults.set("logged_in", forKey: "\(kavita.key).login_oidc")
        #expect(try await kavita.source.settingSections() == expectedSettings(kavita, name: "My Kavita", extra: try [oidcLoginSetting(kavita)]))
        defaults.removeObject(forKey: "\(kavita.key).login_oidc")

        kavita.server.replace(handler: routes(["GET /kavita/api/settings/oidc": modified("kavita-oidc", ["enabled": false, "disablePasswordAuthentication": true])]))
        #expect(try await kavita.source.settingSections() == expectedSettings(kavita, name: "My Kavita", extra: []))

        let key = "kavita.contract-\(UUID().uuidString.prefix(8).lowercased())"
        defer { removeDefaults(prefix: key) }
        let blank = try await HonbakoKit.Source.kavita(key: key, name: "Blank", server: "").settingSections()
        #expect(blank.map(\.title) == ["server.name", "server.address", ""])
    }

    @Test("Basic login posts username, password and an empty apiKey to api/account/login and stores the JWT, refresh token and API key")
    func basicLogin() async throws {
        let kavita = makeKavita(loggedIn: false, handler: routes(["POST /kavita/api/account/login": .fixture("kavita-login")]))
        defer { kavita.close() }
        let defaults = UserDefaults.standard
        HonbakoSecrets.set("placeholder-old-manual-key", forKey: "\(kavita.key).login_key")
        #expect(try await kavita.source.signIn(key: "login", username: "reader", password: "placeholder-pass"))
        #expect(kavita.server.lines == ["POST /kavita/api/account/login"])
        let request = try #require(kavita.server.requests.first)
        #expect(request.header("Authorization") == nil)
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Content-Type") == "application/json")
        #expect(jsonEqual(request.json, json(#"{"username":"reader","password":"placeholder-pass","apiKey":""}"#)))
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == "placeholder-opds-key")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == "placeholder.jwt.token")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).refreshToken") == "placeholder-refresh-token")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).login_key") == nil, "a manual API key is cleared")

        kavita.server.replace(handler: routes(["POST /kavita/api/account/login": .fixture("kavita-login-legacy")]))
        #expect(try await kavita.source.signIn(key: "login", username: "reader", password: "placeholder-pass"))
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == "placeholder-legacy-api-key")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == "placeholder.legacy.jwt")
    }

    @Test("Basic login fails, storing nothing, when the username differs, a token is missing, or the server refuses")
    func basicLoginFailures() async throws {
        let kavita = makeKavita(loggedIn: false, handler: routes(["POST /kavita/api/account/login": .fixture("kavita-login")]))
        defer { kavita.close() }
        let defaults = UserDefaults.standard
        #expect(try await kavita.source.signIn(key: "login", username: "Reader", password: "placeholder-pass") == false,
                "the username comparison is exact")
        kavita.server.replace(handler: routes(["POST /kavita/api/account/login": modified("kavita-login", ["refreshToken": NSNull()])]))
        #expect(try await kavita.source.signIn(key: "login", username: "reader", password: "placeholder-pass") == false)
        kavita.server.replace { _ in .json(#""Username or password is incorrect""#, status: 401) }
        #expect(try await kavita.source.signIn(key: "login", username: "reader", password: "wrong") == false)
        kavita.server.replace { _ in nil }
        #expect(try await kavita.source.signIn(key: "login", username: "reader", password: "placeholder-pass") == false)
        for suffix in ["apiKey", "token", "refreshToken", "cookie"] {
            #expect(HonbakoSecrets.string(forKey: "\(kavita.key).\(suffix)") == nil)
        }
    }

    @Test("getLoginResponse(apiKey:) posts to api/Plugin/authenticate with apiKey and pluginName query items and no body")
    func apiKeyLoginResponse() async throws {
        let server = ContractServer("kavita") { request in
            request.path == "/kavita/api/Plugin/authenticate" ? .fixture("kavita-login-legacy") : nil
        }
        defer { server.close() }
        let response = try #require(await KavitaWelcome.with(key: Self.apiKey, at: server.url("/kavita/")))
        let request = try #require(server.requests.first)
        #expect(request.method == "POST")
        #expect(request.path == "/kavita/api/Plugin/authenticate")
        #expect(Dictionary(uniqueKeysWithValues: request.queryItems.map { ($0.name, $0.value ?? "") }) == ["apiKey": Self.apiKey, "pluginName": "Honbako"])
        #expect(request.header("Accept") == "application/json")
        #expect(request.header("Authorization") == nil)
        #expect(request.body == nil || request.body?.isEmpty == true)
        #expect(response.name == "reader")
        #expect(response.token == "placeholder.legacy.jwt")
        #expect(response.refreshToken == "placeholder-legacy-refresh")
        #expect(response.apiKey == "placeholder-legacy-api-key")
        #expect(response.cookie == nil)

        server.replace { _ in .json(#"{"title":"Unauthorized","status":401}"#, status: 401) }
        #expect(await KavitaWelcome.with(key: "wrong", at: server.url("/kavita/")) == nil)
    }

    @Test("Web (OIDC) login reads the .AspNetCore.Cookies cookie, checks GET api/account with it, and stores the cookie and API key")
    func webLogin() async throws {
        let kavita = makeKavita(loggedIn: false, handler: routes(["GET /kavita/api/account": .fixture("kavita-login")]))
        defer { kavita.close() }
        let defaults = UserDefaults.standard
        HonbakoSecrets.set("placeholder-old-manual-key", forKey: "\(kavita.key).login_key")
        let ok = try await kavita.source.signIn(key: "login_oidc", cookies: [".AspNetCore.Cookies": "placeholder-cookie-value", "other": "ignored"])
        #expect(ok)
        #expect(kavita.server.lines == ["GET /kavita/api/account"])
        #expect(kavita.server.requests.first?.header("Cookie") == ".AspNetCore.Cookies=placeholder-cookie-value")
        #expect(kavita.server.requests.first?.header("Accept") == "application/json")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).cookie") == ".AspNetCore.Cookies=placeholder-cookie-value")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == "placeholder-opds-key")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == nil, "the JWT from api/account is not stored")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).login_key") == nil)

        kavita.server.resetRequests()
        #expect(try await kavita.source.signIn(key: "login_oidc", cookies: ["session": "x"]) == false)
        #expect(kavita.server.requests.isEmpty)
        kavita.server.replace { _ in .fixture("kavita-error-not-found", status: 401) }
        #expect(try await kavita.source.signIn(key: "login_oidc", cookies: [".AspNetCore.Cookies": "expired"]) == false)

        kavita.server.replace(handler: routes(["GET /kavita/api/account": .fixture("kavita-login")]))
        let cookie = try #require(HTTPCookie(properties: [.name: ".AspNetCore.Cookies", .value: "placeholder-cookie-value", .domain: kavita.server.host, .path: "/"]))
        let response = await KavitaWelcome.with(cookies: [cookie], at: kavita.server.url("/kavita/"))
        #expect(response?.cookie == ".AspNetCore.Cookies=placeholder-cookie-value")
        #expect(await KavitaWelcome.with(cookies: [], at: kavita.server.url("/kavita/")) == nil)

        let provider = try #require(HTTPCookie(properties: [.name: ".AspNetCore.Cookies", .value: "provider-cookie", .domain: "idp.contract.invalid", .path: "/"]))
        kavita.server.resetRequests()
        let picked = await KavitaWelcome.with(cookies: [provider, cookie], at: kavita.server.url("/kavita/"))
        #expect(picked?.cookie == ".AspNetCore.Cookies=placeholder-cookie-value")
        #expect(kavita.server.requests.first?.header("Cookie") == ".AspNetCore.Cookies=placeholder-cookie-value")
        kavita.server.resetRequests()
        #expect(await KavitaWelcome.with(cookies: [provider], at: kavita.server.url("/kavita/")) == nil)
        #expect(kavita.server.requests.isEmpty, "a provider cookie alone is never sent to the server")
    }

    @Test("The OIDC login returns to honbako://oidc-auth, and a login an older build started with aidoku:// still finishes")
    func oidcReturnScheme() {
        #expect(OIDCLoginView.returnURL == "honbako://oidc-auth")
        #expect(OIDCLoginView.isReturn(URL(string: "honbako://oidc-auth")))
        #expect(OIDCLoginView.isReturn(URL(string: "aidoku://oidc-auth")))
        #expect(OIDCLoginView.isReturn(URL(string: "Honbako://oidc-auth?x=1")))
        #expect(!OIDCLoginView.isReturn(URL(string: "https://kavita.contract.invalid/oidc-auth")))
        #expect(!OIDCLoginView.isReturn(nil))
    }

    @Test("OIDC cookies count only for the server's host or a parent domain, with or without a leading dot; the host's own cookie wins")
    func oidcCookieDomains() throws {
        func cookie(_ value: String, _ domain: String) throws -> HTTPCookie {
            try #require(HTTPCookie(properties: [.name: ".AspNetCore.Cookies", .value: value, .domain: domain, .path: "/"]))
        }
        let server = try #require(URL(string: "https://kavita.home.contract.invalid/kavita/"))
        let cookies = [
            try cookie("parent", ".home.contract.invalid"),
            try cookie("provider", "idp.home.contract.invalid"),
            try cookie("own", "KAVITA.home.contract.invalid"),
            try cookie("lookalike", "evilkavita.home.contract.invalid"),
            try cookie("other", "elsewhere.invalid"),
            try cookie("dotted-own", ".kavita.home.contract.invalid")
        ]
        let picked = KavitaWelcome.cookies(of: server, in: cookies).map(\.value)
        #expect(picked == ["own", "dotted-own", "parent"])
        #expect(KavitaWelcome.cookies(of: try #require(URL(string: "file:///tmp")), in: cookies).isEmpty)
    }

    @Test("login_key: a non-empty key logs in through api/Plugin/authenticate and replaces the other login methods; empty clears the tokens")
    func apiKeyNotification() async throws {
        let kavita = makeKavita(loggedIn: false, handler: routes(["POST /kavita/api/Plugin/authenticate": .fixture("kavita-login-legacy")]))
        defer { kavita.close() }
        let defaults = UserDefaults.standard
        HonbakoSecrets.set(Self.apiKey, forKey: "\(kavita.key).login_key")
        defaults.set("logged_in", forKey: "\(kavita.key).login")
        defaults.set("logged_in", forKey: "\(kavita.key).login_oidc")
        try await kavita.source.settingChanged(notification: "login_key")
        #expect(kavita.server.requests.first?.queryItems.first { $0.name == "apiKey" }?.value == Self.apiKey)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == "placeholder-legacy-api-key")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == "placeholder.legacy.jwt")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).refreshToken") == "placeholder-legacy-refresh")
        #expect(defaults.object(forKey: "\(kavita.key).login") == nil)
        #expect(defaults.object(forKey: "\(kavita.key).login_oidc") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).login_key") == Self.apiKey)

        kavita.server.replace { _ in .json(#"{"title":"Unauthorized","status":401}"#, status: 401) }
        HonbakoSecrets.set("placeholder-wrong-key", forKey: "\(kavita.key).login_key")
        try await kavita.source.settingChanged(notification: "login_key")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == "placeholder.legacy.jwt")

        kavita.server.resetRequests()
        HonbakoSecrets.set("", forKey: "\(kavita.key).login_key")
        try await kavita.source.settingChanged(notification: "login_key")
        #expect(kavita.server.requests.isEmpty)
        for suffix in ["apiKey", "token", "refreshToken"] {
            #expect(HonbakoSecrets.string(forKey: "\(kavita.key).\(suffix)") == nil)
        }
    }

    @Test("Logging out (login or login_oidc removed) clears that method's stored tokens; while logged in nothing changes")
    func logoutNotifications() async throws {
        let kavita = makeKavita { _ in nil }
        defer { kavita.close() }
        let defaults = UserDefaults.standard
        HonbakoSecrets.set(".AspNetCore.Cookies=placeholder", forKey: "\(kavita.key).cookie")
        defaults.set("logged_in", forKey: "\(kavita.key).login")
        try await kavita.source.settingChanged(notification: "login")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == Self.token)

        defaults.removeObject(forKey: "\(kavita.key).login")
        try await kavita.source.settingChanged(notification: "login")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).refreshToken") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).cookie") == ".AspNetCore.Cookies=placeholder", "basic logout keeps the cookie")

        HonbakoSecrets.set(Self.apiKey, forKey: "\(kavita.key).apiKey")
        HonbakoSecrets.set(Self.token, forKey: "\(kavita.key).token")
        try await kavita.source.settingChanged(notification: "login_oidc")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).cookie") == nil)
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == Self.token, "OIDC logout keeps the JWT")
        #expect(kavita.server.requests.isEmpty)
    }

    @Test("name_change and server_change normalise the stored value first, like Komga")
    func nameAndServerNormalisation() async throws {
        let kavita = makeKavita(name: "Shelf") { _ in nil }
        defer { kavita.close() }
        let defaults = UserDefaults.standard
        defaults.set(" Shelf\t", forKey: "\(kavita.key).name")
        try await kavita.source.settingChanged(notification: "name_change")
        #expect(defaults.string(forKey: "\(kavita.key).name") == "Shelf")
        defaults.set("https://moved.contract.invalid/kavita/", forKey: "\(kavita.key).server")
        try await kavita.source.settingChanged(notification: "server_change")
        #expect(defaults.string(forKey: "\(kavita.key).server") == "https://moved.contract.invalid/kavita")
        try await kavita.source.settingChanged(notification: "unknown")
    }

    @Test("A 401 refreshes the JWT with api/account/refresh-token, stores the new pair and retries the request")
    func tokenRefresh() async throws {
        let kavita = makeKavita { request in
            switch request.path {
                case "/kavita/api/library/libraries":
                    request.header("Authorization") == "Bearer placeholder.refreshed.jwt" ? .fixture("kavita-libraries") : .empty(status: 401)
                case "/kavita/api/account/refresh-token": .fixture("kavita-token-refresh")
                default: nil
            }
        }
        defer { kavita.close() }
        let listings = try await kavita.source.availableListings()
        #expect(listings.count == 2)
        #expect(kavita.server.lines == ["GET /kavita/api/library/libraries", "POST /kavita/api/account/refresh-token", "GET /kavita/api/library/libraries"])
        let refresh = kavita.server.requests[1]
        #expect(refresh.header("Authorization") == nil)
        #expect(refresh.header("Content-Type") == "application/json")
        #expect(refresh.header("Accept") == "application/json")
        #expect(jsonEqual(refresh.json, json(#"{"token":"\#(Self.token)","refreshToken":"\#(Self.refresh)"}"#)))
        let defaults = UserDefaults.standard
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == "placeholder.refreshed.jwt")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).refreshToken") == "placeholder-refreshed-refresh")
    }

    @Test("Details and chapters are asked for at once; refused together, one renewal signs both in again")
    func detailsBesideChapters() async throws {
        let kavita = makeKavita { _ in nil }
        defer { kavita.close() }
        let server = kavita.server
        let paths = ["/kavita/api/Series/12", "/kavita/api/Series/metadata", "/kavita/api/Series/volumes"]
        let fixtures = ["kavita-series", "kavita-series-metadata", "kavita-volumes"]
        let answers = Dictionary(uniqueKeysWithValues: zip(paths, fixtures.map { ContractServer.Reply.fixture($0) }))
        func asked(_ path: String) -> Int { server.requests.filter { $0.path == path }.count }
        let askedForBoth: @Sendable () -> Bool = {
            server.requests.contains { $0.path == paths[0] } && server.requests.contains { $0.path == paths[2] }
        }
        let manga = HonbakoKit.Manga(sourceKey: kavita.key, key: "12", title: "Old title")
        server.replace { answers[$0.path]?.when(askedForBoth) }
        let updated = try await kavita.source.refreshBook(manga: manga, needsDetails: true, needsChapters: true)
        #expect(server.requests.map(\.path).sorted() == paths.sorted(), "As many questions as before")
        #expect(updated.title != "Old title")
        #expect(updated.chapters?.isEmpty == false)

        server.resetRequests()
        server.replace { request in
            if request.path == "/kavita/api/account/refresh-token" {
                let isFirst = server.requests.filter { $0.path == request.path }.count == 1
                return isFirst ? .fixture("kavita-token-refresh") : .empty(status: 401)
            }
            guard request.header("Authorization") == "Bearer placeholder.refreshed.jwt" else { return .empty(status: 401).when(askedForBoth) }
            return answers[request.path]
        }
        let again = try await kavita.source.refreshBook(manga: manga, needsDetails: true, needsChapters: true)
        #expect(again == updated)
        #expect(asked("/kavita/api/account/refresh-token") == 1)
        #expect(asked("/kavita/api/Plugin/authenticate") == 0)
    }

    @Test("When the refresh fails, or there is no refresh token, the stored API key re-authenticates; without one the call fails with NOT_LOGGED_IN")
    func apiKeyReauthentication() async throws {
        let kavita = makeKavita { request in
            switch request.path {
                case "/kavita/api/library/libraries":
                    request.header("Authorization") == "Bearer placeholder.legacy.jwt" ? .fixture("kavita-libraries") : .empty(status: 401)
                case "/kavita/api/account/refresh-token": .empty(status: 401)
                case "/kavita/api/Plugin/authenticate": .fixture("kavita-login-legacy")
                default: nil
            }
        }
        defer { kavita.close() }
        _ = try await kavita.source.availableListings()
        #expect(kavita.server.requests.map(\.path) == [
            "/kavita/api/library/libraries", "/kavita/api/account/refresh-token", "/kavita/api/Plugin/authenticate", "/kavita/api/library/libraries"
        ])
        let defaults = UserDefaults.standard
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).token") == "placeholder.legacy.jwt")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).refreshToken") == "placeholder-legacy-refresh")
        #expect(HonbakoSecrets.string(forKey: "\(kavita.key).apiKey") == Self.apiKey, "re-authentication doesn't replace the API key")

        HonbakoSecrets.remove(forKey: "\(kavita.key).token")
        HonbakoSecrets.remove(forKey: "\(kavita.key).refreshToken")
        HonbakoSecrets.set(".AspNetCore.Cookies=placeholder", forKey: "\(kavita.key).cookie")
        kavita.server.resetRequests()
        _ = try await kavita.source.availableListings()
        #expect(kavita.server.requests.map(\.path) == ["/kavita/api/library/libraries", "/kavita/api/Plugin/authenticate", "/kavita/api/library/libraries"])
        #expect(kavita.server.requests[0].header("Cookie") == ".AspNetCore.Cookies=placeholder")
        #expect(kavita.server.requests[2].header("Authorization") == "Bearer placeholder.legacy.jwt", "the new JWT now wins over the cookie")

        HonbakoSecrets.remove(forKey: "\(kavita.key).token")
        HonbakoSecrets.remove(forKey: "\(kavita.key).refreshToken")
        HonbakoSecrets.remove(forKey: "\(kavita.key).apiKey")
        kavita.server.resetRequests()
        #expect(await sourceError { _ = try await kavita.source.availableListings() } == .message("error.notSignedIn"))
        #expect(kavita.server.requests.map(\.path) == ["/kavita/api/library/libraries"])

        HonbakoSecrets.set(Self.token, forKey: "\(kavita.key).token")
        HonbakoSecrets.set(Self.refresh, forKey: "\(kavita.key).refreshToken")
        HonbakoSecrets.set(Self.apiKey, forKey: "\(kavita.key).apiKey")
        kavita.server.replace { _ in .empty(status: 401) }
        kavita.server.resetRequests()
        #expect(await sourceError { _ = try await kavita.source.availableListings() } == .message("error.notSignedIn"))
        #expect(kavita.server.requests.map(\.path) == ["/kavita/api/library/libraries", "/kavita/api/account/refresh-token", "/kavita/api/Plugin/authenticate"])
    }

    @Test("Errors: a decodable body wins whatever the status; ProblemDetails become their title, else UNKNOWN_ERROR; an unreachable server is said to be one")
    func errorMapping() async throws {
        let kavita = makeKavita { _ in nil }
        defer { kavita.close() }
        func listings() async -> SourceError? { await sourceError { _ = try await kavita.source.availableListings() } }
        kavita.server.replace { _ in .fixture("kavita-libraries", status: 500) }
        #expect(await listings() == nil)
        kavita.server.replace { _ in .fixture("kavita-error-not-found", status: 404) }
        #expect(await listings() == .message("Not Found"))
        kavita.server.replace { _ in .json("<html>Bad Gateway</html>", status: 502) }
        #expect(await listings() == .message("error.unknown"))
        kavita.server.replace { _ in nil }
        #expect(await listings() == .unreachable, "Signing in again wouldn't help")
    }

    @Test("Mirrors (normalised like the setup screen's server URL) are tried after the main server on a network error or a 401")
    func mirrors() async throws {
        let mirror = ContractServer("kavita-mirror") { request in
            request.path == "/mirror/api/series/v2" ? .fixture("kavita-series-list") : nil
        }
        defer { mirror.close() }
        let kavita = makeKavita { _ in nil }
        defer { kavita.close() }
        UserDefaults.standard.set([mirror.origin.uppercased().replacingOccurrences(of: "HTTP://", with: "http://") + "/mirror", "not a url", "https://x.contract.invalid/?q=1"],
                                  forKey: "\(kavita.key).mirrors")
        #expect(ServerAccount(key: kavita.key).otherAddresses == [URL(string: mirror.origin + "/mirror/")!])

        let first = try await kavita.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(kavita.server.requests.count == 1)
        #expect(mirror.lines == ["POST /mirror/api/series/v2"])
        #expect(mirror.requests.first?.header("Authorization") == "Bearer \(Self.token)")
        #expect(first.entries.first?.cover == mirror.origin + "/mirror/api/image/series-cover?seriesId=12&apiKey=\(Self.apiKey)")

        kavita.server.resetRequests(); mirror.resetRequests()
        _ = try await kavita.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(kavita.server.requests.isEmpty)
        #expect(mirror.requests.count == 1)

        kavita.server.resetRequests(); mirror.resetRequests()
        mirror.replace { request in mirror.requests.count > 1 ? .fixture("kavita-series-list") : .empty(status: 401) }
        kavita.server.replace { request in request.path.hasSuffix("refresh-token") ? .fixture("kavita-token-refresh") : .empty(status: 401) }
        _ = try await kavita.source.searchBooks(query: nil, page: 1, filters: [])
        #expect(mirror.requests.count == 2)
        #expect(kavita.server.requests.map(\.path) == ["/kavita/api/series/v2", "/kavita/api/account/refresh-token"])
        #expect(mirror.requests.last?.header("Authorization") == "Bearer placeholder.refreshed.jwt")
    }
}

private extension HonbakoKavitaContractTests.Harness {
    func runnerUpdate(key: String) async throws -> HonbakoKit.Manga {
        try await source.provider.refreshBook(manga: .init(sourceKey: self.key, key: key, title: ""), needsDetails: true, needsChapters: false)
    }
}
