@testable import Honbako
import Foundation
import HonbakoKit
import Testing

@Suite(.serialized)
struct HonbakoServerMemoryTests {
    private final class Rig {
        let source: String
        let server: ContractServer

        init(_ kind: OwnServer, signedIn: Bool = true, _ answer: @escaping ContractServer.Handler) {
            source = "\(kind.rawValue).memory-\(UUID().uuidString.prefix(8).lowercased())"
            server = ContractServer("memory-\(kind.rawValue)", handler: answer)
            UserDefaults.standard.set(server.origin + "/base", forKey: source + ".server")
            guard signedIn else { return }
            switch kind {
            case .komga: signInToKomga()
            case .kavita:
                HonbakoSecrets.set("placeholder.jwt.token", forKey: source + ".token")
                HonbakoSecrets.set("placeholder-api-key", forKey: source + ".apiKey")
            case .suwayomi: HonbakoSecrets.set("placeholder.access.token", forKey: source + ".token")
            }
        }

        func signInToKomga() {
            HonbakoSecrets.set("reader@example.test", forKey: source + ".login.username")
            HonbakoSecrets.set("placeholder-pass", forKey: source + ".login.password")
        }

        deinit {
            server.close()
            removeDefaults(prefix: source)
            removeDefaults(prefix: "Manga.chapterDisplayMode." + source)
        }

        func memory(_ id: String) throws -> any ServerMemory {
            try #require(OwnServer(source: source)).memory(of: ServerSeries(source: source, id: id))
        }

        func asked() -> [String] {
            defer { server.resetRequests() }
            return server.requests.map { $0.graphQL?.operationName ?? $0.line.replacingOccurrences(of: "/base/", with: "") }
        }

        var lastBody: Any? { server.requests.last?.json }
    }

    private static func table(_ answers: [String: ContractServer.Reply]) -> ContractServer.Handler {
        { request in
            let name = request.graphQL?.operationName ?? "\(request.method) \(request.target)".replacingOccurrences(of: "/base/", with: "")
            return answers[name] ?? .json(#"{"error":"Not Found"}"#, status: 404)
        }
    }

    private func failure(_ work: () async throws -> Void) async -> (any Error)? {
        do { try await work(); return nil } catch { return error }
    }

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    @Test("A source belongs to a server by how its key begins, unless the reader told it to keep to itself")
    func kinds() {
        #expect(OwnServer(source: "komga") == .komga)
        #expect(OwnServer(source: "komga.home") == .komga)
        #expect(OwnServer(source: "kavita.komga") == .kavita)
        #expect(OwnServer(source: "suwayomi.home.src.811") == .suwayomi, "The sources a server brings along")
        #expect(OwnServer(source: "javaen.komga") == nil)
        let key = "komga.kinds-\(UUID().uuidString)"
        defer { removeDefaults(prefix: key) }
        #expect(OwnServer.sharesPlaces(key))
        UserDefaults.standard.set(true, forKey: key + ".disableTracking")
        #expect(!OwnServer.sharesPlaces(key))
        #expect(!OwnServer.sharesPlaces(key + ".src.1"), "The sources a server brought along go with it")
    }

    @Test("A link names a source and a series, and nothing else", arguments: ["", "komga.a", "komga.a|", "|12", "komga.a|1|2"])
    func badLinks(link: String) { #expect(ServerSeries(link: link) == nil) }

    @Test func goodLinks() throws {
        let series = try #require(ServerSeries(link: "komga.a|0K1"))
        #expect(series.source == "komga.a" && series.id == "0K1" && series.link == "komga.a|0K1")
    }

    private static let komgaCount = "api/v2/series/0KSERIES00001/read-progress/tachiyomi"

    @Test("Komga: finding a series reads its count, from the main server only")
    func komgaFinds() async throws {
        let rig = Rig(.komga, Self.table(["GET " + Self.komgaCount: .fixture("komga-read-progress-tachiyomi")]))
        try await rig.memory("0KSERIES00001").find()
        let request = try #require(rig.server.requests.first)
        #expect(request.header("Authorization") == basicAuth("reader@example.test", "placeholder-pass"))
        #expect(request.header("Accept") == "application/json")
        #expect(rig.asked() == ["GET " + Self.komgaCount])

        let mirror = ContractServer("memory-mirror") { _ in .fixture("komga-read-progress-tachiyomi") }
        defer { mirror.close() }
        UserDefaults.standard.set([mirror.origin + "/base"], forKey: rig.source + ".mirrors")
        rig.server.replace { _ in nil }
        #expect(await failure { try await rig.memory("0KSERIES00001").find() } != nil)
        #expect(mirror.requests.isEmpty)
        rig.server.replace { _ in .fixture("komga-error-not-found", status: 404) }
        #expect(await failure { try await rig.memory("0KSERIES00001").find() } != nil, "An answer that isn't a count")
    }

    @Test("Komga: read chapters are told in whole numbers; no volume read is nothing to tell", arguments: [
        (nil as Int?, false, false), (nil, true, true), (0, true, true), (1, false, true), (2, true, false)
    ])
    func komgaMarksRead(shown: Int?, countsChapters: Bool, tellsZero: Bool) async throws {
        let rig = Rig(.komga) { _ in .json(#"{"error":"Forbidden"}"#, status: 403) }
        UserDefaults.standard.set(countsChapters, forKey: rig.source + ".useChapters")
        if let shown { UserDefaults.standard.set(shown, forKey: "Manga.chapterDisplayMode.\(rig.source).0KSERIES00001") }
        let memory = try rig.memory("0KSERIES00001")
        try await memory.markRead(upTo: 7.6)
        #expect(jsonEqual(rig.lastBody, parseJSON(#"{"lastBookNumberSortRead":7}"#)))
        #expect(rig.server.requests.last?.header("Content-Type") == "application/json")
        #expect(rig.asked() == ["PUT " + Self.komgaCount], "What the server answers isn't looked at")
        try await memory.markRead(upTo: 0)
        #expect(rig.asked().count == (tellsZero ? 1 : 0))
    }

    @Test("Komga: a page is told as it is, a finished book by its page count, and a book not begun is forgotten")
    func komgaKeeps() async throws {
        let book = "api/v1/books/0KBOOK0000003", place = book + "/read-progress"
        let rig = Rig(.komga, Self.table(["DELETE " + place: .empty(status: 204), "PATCH " + place: .empty(status: 204), "GET " + book: .fixture("komga-book")]))
        let memory = try rig.memory("0KSERIES00001")
        for place in [ReadingPlace.notBegun, ReadingPlace(page: -1, isFinished: false)] {
            try await memory.keep(place, in: "0KBOOK0000003")
        }
        #expect(rig.asked() == ["DELETE " + place, "DELETE " + place])
        try await memory.keep(.init(page: 17, isFinished: false, at: Date()), in: "0KBOOK0000003")
        #expect(jsonEqual(rig.lastBody, parseJSON(#"{"page":17,"completed":false}"#)))
        #expect(rig.asked() == ["GET " + book, "PATCH " + place])
        try await memory.keep(.finished, in: "0KBOOK0000003")
        #expect(jsonEqual(rig.lastBody, parseJSON(#"{"page":180,"completed":true}"#)))
        #expect(rig.asked() == ["GET " + book, "PATCH " + place])
    }

    @Test("Komga: the books that were begun come with their page and day")
    func komgaPlaces() async throws {
        let list = "GET api/v1/series/0KSERIES00001/books?unpaged=true"
        let rig = Rig(.komga, Self.table([list: .fixture("komga-books")]))
        let places = try await rig.memory("0KSERIES00001").places()
        #expect(rig.asked() == [list])
        #expect(places == [
            "0KBOOK0000003": .init(page: 5, isFinished: false, at: at(1_714_979_289)),
            "0KBOOK0000001": .init(page: 192, isFinished: true, at: at(1_711_972_800))
        ])
    }

    @Test("Text has other pages here than on a server, so only the end of it is taken from there")
    func textPlaces() async throws {
        func book(_ id: String, done: Bool) -> String {
            #"{"id":"\#(id)","media":{"mediaProfile":"EPUB","epubDivinaCompatible":false},"readProgress":{"page":7,"completed":\#(done)}}"#
        }
        let komga = Rig(.komga) { _ in .json(#"{"content":[\#(book("A", done: false)),\#(book("B", done: true))]}"#) }
        #expect(try await komga.memory("0KSERIES00001").places() == ["B": .init(page: 0, isFinished: true, at: .distantPast)])

        func chapter(_ id: Int, read: Int) -> String { #"{"id":\#(id),"pages":9,"pagesRead":\#(read),"files":[{"format":3}]}"# }
        let kavita = Rig(.kavita) { _ in .json(#"[{"id":1,"chapters":[\#(chapter(1, read: 4)),\#(chapter(2, read: 9))]}]"#) }
        #expect(try await kavita.memory("12").places() == ["2": .init(page: 0, isFinished: true, at: .distantPast)])
    }

    @Test("Komga: of a book of text only its end and its beginning are told")
    func komgaKeepsText() async throws {
        let book = "api/v1/books/TEXT", place = book + "/read-progress"
        let info = ContractServer.Reply.json(#"{"id":"TEXT","media":{"mediaProfile":"EPUB","epubDivinaCompatible":false,"pagesCount":12}}"#)
        let rig = Rig(.komga, Self.table(["GET " + book: info, "PATCH " + place: .empty(status: 204), "DELETE " + place: .empty(status: 204)]))
        let memory = try rig.memory("0KSERIES00001")
        try await memory.keep(.init(page: 120, isFinished: false), in: "TEXT")
        #expect(rig.asked() == ["GET " + book])
        try await memory.keep(.finished, in: "TEXT")
        #expect(jsonEqual(rig.lastBody, parseJSON(#"{"page":12,"completed":true}"#)))
        #expect(rig.asked() == ["GET " + book, "PATCH " + place])
        try await memory.keep(.notBegun, in: "TEXT")
        #expect(rig.asked() == ["DELETE " + place])
    }

    @Test("Kavita: of a book of text only its end and its beginning are told")
    func kavitaKeepsText() async throws {
        let about = "GET api/reader/chapter-info?chapterId=531", tell = "POST api/reader/progress"
        let info = ContractServer.Reply.json(#"{"volumeId":53,"seriesFormat":3,"libraryId":2,"pages":9}"#)
        let rig = Rig(.kavita, Self.table([about: info, tell: .empty()])), memory = try rig.memory("12")
        try await memory.keep(.init(page: 120, isFinished: false), in: "531")
        #expect(rig.asked() == [about])
        for (place, page) in [(ReadingPlace.finished, 9), (.notBegun, -1)] {
            try await memory.keep(place, in: "531")
            #expect(jsonEqual(rig.lastBody, parseJSON(#"{"libraryId":2,"seriesId":12,"volumeId":53,"chapterId":531,"pageNum":\#(page)}"#)))
            #expect(rig.asked() == [about, tell])
        }
    }

    @Test("Komga: without a login or an address nothing is asked")
    func komgaNeedsALogin() async throws {
        let rig = Rig(.komga, signedIn: false) { _ in .fixture("komga-read-progress-tachiyomi") }
        let memory = try rig.memory("A")
        #expect(await failure { try await memory.find() } as? ServerMemoryError == .signedOut)
        #expect(await failure { try await memory.keep(.init(page: 2, isFinished: false), in: "B") } as? ServerMemoryError == .signedOut)
        #expect(await failure { _ = try await memory.places() } as? SourceError == .message("error.notSignedIn"))
        #expect(rig.asked().isEmpty)
        rig.signInToKomga()
        try await memory.find()
        UserDefaults.standard.removeObject(forKey: rig.source + ".server")
        #expect(await failure { try await memory.find() } as? SourceError == .message("error.noServer"))
    }

    @Test("Kavita: the volumes say whether the series is there and what was read of it")
    func kavitaPlaces() async throws {
        let list = "GET api/Series/volumes?seriesId=12"
        let rig = Rig(.kavita, Self.table([list: .fixture("kavita-volumes")]))
        let memory = try rig.memory("12")
        try await memory.find()
        let places = try await memory.places()
        #expect(rig.server.requests.allSatisfy { $0.header("Authorization") == "Bearer placeholder.jwt.token" })
        #expect(rig.asked() == [list, list])
        #expect(places.mapValues(\.page) == ["501": 30, "511": 13, "522": 35], "Kavita counts from zero, and a finished one ends on its last page")
        #expect(places.filter(\.value.isFinished).keys.sorted() == ["501", "522"])
        #expect(places["501"]?.at.map(ChapterShape.milliseconds) == at(1_712_781_040.123))
        #expect(places["511"]?.at == at(1_711_972_800))

        rig.server.replace { _ in
            .json(#"[{"id":1,"minNumber":1,"number":1,"chapters":[{"id":601,"number":"1","pages":0,"pagesRead":0},{"id":602,"number":"2","pages":0}]}]"#)
        }
        #expect(try await memory.places().isEmpty, "No pages, so none of them read")
        rig.server.replace { _ in .fixture("kavita-error-not-found", status: 404) }
        #expect(await failure { try await memory.find() } as? SourceError == .message("Not Found"))
    }

    @Test("Kavita: read chapters are told by number, and the server has to say yes")
    func kavitaMarksRead() async throws {
        let rig = Rig(.kavita) { _ in .json("true") }
        let memory = try rig.memory("12")
        try await memory.markRead(upTo: 5)
        #expect(jsonEqual(rig.lastBody, parseJSON("{}")))
        try await memory.markRead(upTo: 12.5)
        let call = "POST api/Tachiyomi/mark-chapter-until-as-read?seriesId=12&chapterNumber="
        #expect(rig.asked() == [call + "5.0", call + "12.5"])
        rig.server.replace { _ in .empty() }
        #expect(await failure { try await memory.markRead(upTo: 5) } != nil)
    }

    @Test("Kavita: a place goes with the ids the server gave, counted from zero")
    func kavitaKeeps() async throws {
        let about = "GET api/reader/chapter-info?chapterId=501", tell = "POST api/reader/progress"
        let rig = Rig(.kavita, Self.table([about: .fixture("kavita-chapter-info"), tell: .empty()]))
        let memory = try rig.memory("12")
        for (place, page) in [(ReadingPlace(page: 5, isFinished: false), 4), (.finished, 30), (.notBegun, -1)] {
            try await memory.keep(place, in: "501")
            #expect(jsonEqual(rig.lastBody, parseJSON(#"{"libraryId":2,"seriesId":12,"volumeId":50,"chapterId":501,"pageNum":\#(page)}"#)))
            #expect(rig.asked() == [about, tell])
        }
        rig.server.replace(handler: Self.table([about: .fixture("kavita-chapter-info")]))
        try await memory.keep(.finished, in: "501")
        _ = rig.asked()
        #expect(await failure { try await memory.keep(.finished, in: "c501") } as? ServerMemoryError == .badID)
        #expect(await failure { try await rig.memory("series").keep(.finished, in: "501") } as? ServerMemoryError == .badID)
        #expect(rig.asked().isEmpty)
    }

    @Test("Suwayomi: finding a series asks what was read last, and a refused token is renewed on the way")
    func suwayomiFinds() async throws {
        let rig = Rig(.suwayomi, Self.table(["HonbakoProgress": .fixture("suwayomi-track-state")]))
        try await rig.memory("12").find()
        let request = try #require(rig.server.requests.first)
        #expect(request.line == "POST /base/api/graphql")
        #expect(request.graphQL == GraphQLDocument("query HonbakoProgress($series: Int!) { manga(id: $series) { latestReadChapter { chapterNumber } } }"))
        #expect(jsonEqual(request.graphQLVariables, parseJSON(#"{"series":12}"#)))
        #expect(request.header("Authorization") == "Bearer placeholder.access.token")
        _ = rig.asked()
        #expect(await failure { try await rig.memory("twelve").find() } as? ServerMemoryError == .badID)
        #expect(rig.asked().isEmpty)
        rig.server.replace { _ in .json(#"{"data":null,"errors":[{"message":"Exception : Manga not found"}]}"#) }
        #expect(await failure { try await rig.memory("12").find() } as? SourceError == .message("Manga not found"))

        rig.server.replace { request in
            switch request.graphQL?.operationName {
            case "HonbakoProgress": request.header("Authorization") == "Bearer placeholder.access.token.renewed"
                ? .fixture("suwayomi-track-state") : .fixture("suwayomi-error-unauthorized")
            case "HonbakoRenewToken": .fixture("suwayomi-refresh")
            default: nil
            }
        }
        rig.server.resetRequests()
        HonbakoSecrets.set("placeholder.refresh.token", forKey: rig.source + ".refreshToken")
        try await rig.memory("12").find()
        #expect(rig.asked() == ["HonbakoProgress", "HonbakoRenewToken", "HonbakoProgress"])
    }

    @Test("Suwayomi: chapters are marked up to a number, never behind what the server knows")
    func suwayomiMarksRead() async throws {
        let answers: [String: ContractServer.Reply] = [
            "HonbakoProgress": .fixture("suwayomi-track-state"), "HonbakoChapterNumbers": .fixture("suwayomi-track-chapters"),
            "HonbakoMarkRead": .json(#"{"data":null,"errors":[{"message":"Exception : write failed"}]}"#)
        ]
        let rig = Rig(.suwayomi, Self.table(answers))
        let memory = try rig.memory("12")
        try await memory.markRead(upTo: 5.5)
        try await memory.markRead(upTo: 3)
        #expect(rig.asked() == ["HonbakoProgress", "HonbakoProgress"])
        try await memory.markRead(upTo: 6)
        let mark = try #require(rig.server.requests.last)
        #expect(mark.graphQL == GraphQLDocument("mutation HonbakoMarkRead($change: UpdateChapterPatchInput!, $read: [Int!]!) { updateChapters(input: {patch: $change, ids: $read}) { chapters { id } } }"))
        #expect(jsonEqual(mark.graphQLVariables, parseJSON(#"{"read":[1,2,3,4,5,6,7],"change":{"isRead":true}}"#)))
        #expect(rig.asked() == ["HonbakoProgress", "HonbakoChapterNumbers", "HonbakoMarkRead"], "A refused change isn't a failure")

        rig.server.replace(handler: Self.table(answers.filter { $0.key != "HonbakoProgress" }))
        try await memory.markRead(upTo: 5.5)
        #expect(rig.server.requests[1].graphQL == GraphQLDocument("query HonbakoChapterNumbers($series: Int!) { chapters(condition: {mangaId: $series}) { nodes { chapterNumber id } } }"))
        #expect(jsonEqual(rig.server.requests.last?.graphQLVariables, parseJSON(#"{"read":[1,2,3,5,6,7],"change":{"isRead":true}}"#)))
        _ = rig.asked()
        try await memory.markRead(upTo: -2)
        #expect(rig.asked() == ["HonbakoProgress", "HonbakoChapterNumbers"], "Nothing to mark")
        rig.server.replace { _ in nil }
        #expect(await failure { try await memory.markRead(upTo: 1) } as? SourceError == .unreachable)
    }

    @Test("Suwayomi: a place is told counted from zero")
    func suwayomiKeeps() async throws {
        let rig = Rig(.suwayomi, Self.table(["HonbakoSavePage": .json(#"{"data":{"updateChapter":{"chapter":{"id":1103}}}}"#)]))
        let memory = try rig.memory("11")
        for (place, page) in [(ReadingPlace(page: 5, isFinished: false), 4), (.init(page: 20, isFinished: true), 19), (.notBegun, 0)] {
            try await memory.keep(place, in: "1103")
            #expect(jsonEqual(rig.server.requests.last?.graphQLVariables,
                              parseJSON(#"{"chapter":1103,"change":{"isRead":\#(place.isFinished),"lastPageRead":\#(page)}}"#)))
        }
        #expect(rig.server.requests.last?.graphQL == GraphQLDocument("mutation HonbakoSavePage($change: UpdateChapterPatchInput!, $chapter: Int!) { updateChapter(input: {patch: $change, id: $chapter}) { chapter { id } } }"))
        _ = rig.asked()
        #expect(await failure { try await memory.keep(.finished, in: "c1103") } as? ServerMemoryError == .badID)
        #expect(await failure { try await rig.memory("series").keep(.finished, in: "1103") } as? ServerMemoryError == .badID)
        #expect(rig.asked().isEmpty)
        rig.server.replace { _ in .json(#"{"data":null,"errors":[{"message":"Exception : no chapter"}]}"#) }
        try await memory.keep(.finished, in: "1103")
        rig.server.replace { _ in nil }
        #expect(await failure { try await memory.keep(.finished, in: "1103") } as? SourceError == .unreachable)
    }

    @Test("Suwayomi: chapters read or begun come with their page and day")
    func suwayomiPlaces() async throws {
        let rig = Rig(.suwayomi, Self.table(["HonbakoPagesRead": .fixture("suwayomi-read-progress")]))
        let places = try await rig.memory("11").places()
        #expect(rig.server.requests.first?.graphQL == GraphQLDocument("query HonbakoPagesRead($series: Int!) { chapters(condition: {mangaId: $series}) { nodes { id pageCount lastPageRead lastReadAt isRead } } }"))
        #expect(places.mapValues(\.page) == ["1": 20, "3": 8, "4": 1, "5": 31])
        #expect(places["1"]?.isFinished == true && places["3"]?.isFinished == false && places["4"]?.isFinished == true)
        #expect(places["1"]?.at == at(1_714_000_000) && places["3"]?.at == at(1_715_000_000), "In milliseconds, and in seconds")
        #expect(places["4"]?.at == at(0))
        #expect(await failure { _ = try await rig.memory("eleven").places() } as? ServerMemoryError == .badID)
    }
}
