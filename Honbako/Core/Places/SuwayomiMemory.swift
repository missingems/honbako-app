import Foundation

struct SuwayomiMemory: ServerMemory {
    let series: ServerSeries

    private var server: SuwayomiServer { SuwayomiServer(series.source) }

    func find() async throws { _ = try await latestRead() }

    func places() async throws -> [String: ReadingPlace] {
        try await ask("""
            query HonbakoPagesRead($series: Int!) {
              chapters(condition: {mangaId: $series}) { nodes { id pageCount lastPageRead lastReadAt isRead } }
            }
            """) { said in
            try said.chapters.nodes.needs(\.list).reduce(into: [:]) { places, chapter in
                let id = String(try chapter.needs(\.id.int)), last = try chapter.needs(\.lastPageRead.int), isRead = try chapter.needs(\.isRead.flag)
                guard isRead || last > 0 else { return }
                places[id] = ReadingPlace(page: max(last + 1, isRead ? chapter.pageCount.int ?? 0 : 0), isFinished: isRead,
                                          at: ServerTime.stamp(chapter.lastReadAt.text))
            }
        }
    }

    func keep(_ place: ReadingPlace, in chapter: String) async throws {
        guard Int(series.id) != nil, let id = Int(chapter) else { throw ServerMemoryError.badID }
        try await server.tell(.init("""
            mutation HonbakoSavePage($change: UpdateChapterPatchInput!, $chapter: Int!) {
              updateChapter(input: {patch: $change, id: $chapter}) { chapter { id } }
            }
            """, about: ["chapter": .int(id), "change": ["isRead": .flag(place.isFinished), "lastPageRead": .int(max(place.page - 1, 0))]]))
    }

    func markRead(upTo number: Float) async throws {
        if let latest = try? await latestRead(), latest >= number { return }
        let read = try await ask("""
            query HonbakoChapterNumbers($series: Int!) {
              chapters(condition: {mangaId: $series}) { nodes { chapterNumber id } }
            }
            """) { said in
            try said.chapters.nodes.needs(\.list).filter { ($0.chapterNumber.float ?? 0).rounded(.down) <= number }.map { try $0.needs(\.id.int) }
        }
        if read.isEmpty { return }
        try await server.tell(.init("""
            mutation HonbakoMarkRead($change: UpdateChapterPatchInput!, $read: [Int!]!) {
              updateChapters(input: {patch: $change, ids: $read}) { chapters { id } }
            }
            """, about: ["read": .list(read.map(JSON.int)), "change": ["isRead": true]]))
    }

    private func latestRead() async throws -> Float? {
        try await ask("""
            query HonbakoProgress($series: Int!) {
              manga(id: $series) { latestReadChapter { chapterNumber } }
            }
            """) { said in
            guard case .fields = said.manga else { throw JSON.Missing(what: "manga") }
            return said.manga.latestReadChapter.chapterNumber.float
        }
    }

    private func ask<Answer>(_ question: String, _ read: (JSON) throws -> Answer) async throws -> Answer {
        guard let id = Int(series.id) else { throw ServerMemoryError.badID }
        return try await server.ask(.init(question, about: ["series": .int(id)])) { said, _ in try read(said) }
    }
}
