import Foundation

struct KavitaMemory: ServerMemory {
    let series: ServerSeries

    private var server: KavitaServer { KavitaServer(account: .init(key: series.source)) }

    func find() async throws { _ = try await chapters() }

    func places() async throws -> [String: ReadingPlace] {
        try await chapters().reduce(into: [:]) { places, chapter in
            guard let id = chapter.id.int, let read = chapter.pagesRead.int, read > 0 else { return }
            let pages = chapter.pages.int
            if KavitaAnswers.isBook(chapter) {
                if read == pages { places[String(id)] = .init(page: 0, isFinished: true, at: ServerTime.read(chapter.lastReadingProgressUtc.text)) }
                return
            }
            places[String(id)] = ReadingPlace(page: read == pages ? read : read + 1, isFinished: read == pages,
                                              at: ServerTime.read(chapter.lastReadingProgressUtc.text))
        }
    }

    private func chapters() async throws -> [JSON] {
        try await server.ask(ServerCall("api/Series/volumes", ["seriesId": series.id])) { said, _ in
            try said.needs(\.list).flatMap { try $0.needs(\.chapters.list) }
        }
    }

    func keep(_ place: ReadingPlace, in chapter: String) async throws {
        guard let seriesID = Int(series.id), let chapterID = Int(chapter) else { throw ServerMemoryError.badID }
        let told: JSON? = try await server.ask(ServerCall("api/reader/chapter-info", ["chapterId": chapter])) { about, _ in
            let pages = try about.needs(\.pages.int)
            if about.seriesFormat == 3, !place.isFinished, place.page > 0 { return nil }
            return try ["libraryId": .int(about.needs(\.libraryId.int)), "seriesId": .int(seriesID), "volumeId": .int(about.needs(\.volumeId.int)),
                        "chapterId": .int(chapterID), "pageNum": .int(place.isFinished ? pages : place.page - 1)]
        }
        guard let told else { return }
        try await server.ask(ServerCall(.post, "api/reader/progress", telling: told)) { _, _ in }
    }

    func markRead(upTo number: Float) async throws {
        let call = ServerCall(.post, "api/Tachiyomi/mark-chapter-until-as-read", ["seriesId": series.id, "chapterNumber": String(number)], telling: [:])
        _ = try await server.ask(call) { said, _ in try said.needs(\.flag) }
    }
}
