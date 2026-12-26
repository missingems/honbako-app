import Foundation
import HonbakoKit

enum SuwayomiAnswers {
    static func book(_ said: JSON, of source: String, at server: URL) -> HonbakoKit.Manga? {
        guard let id = said.id.int, let title = said.title.text else { return nil }
        func link(_ path: String?) -> URL? { path.flatMap { URL(string: $0, relativeTo: server)?.absoluteURL } }
        return .init(
            sourceKey: source, key: String(id), title: title, description: said.description.text,
            cover: link(said.thumbnailUrl.text)?.absoluteString,
            authors: said.author.text.map { [$0] }, artists: said.artist.text.map { [$0] }, tags: said.genre.texts,
            url: link(said.realUrl.text ?? said.url.text), status: statuses[said.status.text ?? ""] ?? .unknown
        )
    }

    private static let statuses: [String: PublishingStatus] = [
        "ONGOING": .ongoing, "COMPLETED": .completed, "PUBLISHING_FINISHED": .completed, "CANCELLED": .cancelled, "ON_HIATUS": .hiatus, "HIATUS": .hiatus,
    ]

    static func chapter(_ said: JSON, at server: URL) throws -> HonbakoKit.Chapter {
        _ = try said.needs(\.mangaId.int)
        return try .init(
            key: String(said.needs(\.id.int)), chapterNumber: said.chapterNumber.float, title: said.name.words,
            scanlators: said.scanlator.words.map { [$0] },
            url: said.url.text.flatMap { URL(string: $0, relativeTo: server)?.absoluteURL }, dateUploaded: ServerTime.stamp(said.uploadDate.text)
        )
    }
}
