import Foundation

struct KomgaMemory: ServerMemory {
    let series: ServerSeries

    private var server: KomgaServer { KomgaServer(account: .init(key: series.source)) }
    private var count: String { "api/v2/series/\(series.id)/read-progress/tachiyomi" }

    func find() async throws {
        _ = try await server.askMain(ServerCall(count)).needs(\.lastReadContinuousNumberSort.number)
    }

    func places() async throws -> [String: ReadingPlace] {
        try await server.ask(ServerCall("api/v1/series/\(series.id)/books", ["unpaged": "true"])) { said, address in
            let books = try said.needs(\.content.list).map { KomgaBook(said: $0, server: address) }
            return try Dictionary(books.compactMap { book in try book.place.map { try (book.said.needs(\.id.text), $0) } }) { _, last in last }
        }
    }

    func keep(_ place: ReadingPlace, in chapter: String) async throws {
        let book = "api/v1/books/" + chapter, progress = book + "/read-progress"
        guard place.isFinished || place.page > 0 else {
            try await server.askMain(ServerCall(.delete, progress))
            return
        }
        var page = place.page
        if place.isFinished {
            page = try await server.ask(ServerCall(book)) { said, _ in try said.needs(\.media.pagesCount.int) }
        } else {
            let said = try await server.askMain(ServerCall(book))
            if try KomgaBook(said: said, server: server.account.address()).isText { return }
        }
        try await server.askMain(ServerCall(.patch, progress, telling: ["page": .int(page), "completed": .flag(place.isFinished)]))
    }

    func markRead(upTo number: Float) async throws {
        guard number > 0 || countsChapters else { return }
        try await server.askMain(ServerCall(.put, count, telling: ["lastBookNumberSortRead": .number(Double(number.rounded(.down)))]))
    }

    private var countsChapters: Bool {
        let chosen = UserDefaults.standard.object(forKey: "Manga.chapterDisplayMode.\(series.source).\(series.id)") as? Int
        return chosen == 1 || (chosen != 2 && ServerAccount(key: series.source).isOn("useChapters"))
    }
}
