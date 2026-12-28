import Foundation
import HonbakoKit

enum KavitaAnswers {
    static func series(_ said: JSON, of source: String, at server: URL, key: String) throws -> HonbakoKit.Manga {
        let id = String(try said.needs(\.id.int)), library = try said.needs(\.libraryId.int)
        return try .init(sourceKey: source, key: id, title: said.needs(\.name.text),
                         cover: picture("api/image/series-cover", ["seriesId": id, "apiKey": key], at: server),
                         url: server.appending(path: "library/\(library)/series/\(id)"))
    }

    static func describe(_ book: inout HonbakoKit.Manga, _ said: JSON) throws {
        _ = try said.needs(\.seriesId.int)
        func names(_ people: JSON) -> [String] { (people.list ?? []).compactMap { $0.name.text ?? $0.title.text } }
        book.description = said.summary.text
        (book.authors, book.artists) = (names(said.writers), names(said.pencillers))
        book.tags = names(said.genres) + names(said.tags)
        book.status = switch said.publicationStatus.int {
        case 0: .ongoing
        case 1: .hiatus
        case 2, 4: .completed
        case 3: .cancelled
        default: .unknown
        }
        book.contentRating = switch said.ageRating.int ?? 0 {
        case 10...: .nsfw
        case 8...: .suggestive
        case 2...: .safe
        default: .unknown
        }
    }

    static func chapters(_ volumes: JSON, of series: String, at server: URL, key: String) throws -> [HonbakoKit.Chapter] {
        let chapters = try volumes.needs(\.list).flatMap { volume in
            let number = real(volume.minNumber.float ?? volume["number"].float)
            return try volume.needs(\.chapters.list).map { try chapter($0, in: number, of: series, at: server, key: key) }
        }
        func place(_ chapter: HonbakoKit.Chapter) -> (Float, Float) { (chapter.volumeNumber ?? .infinity, chapter.chapterNumber ?? -.infinity) }
        return chapters.enumerated().sorted { this, that in
            let (left, right) = (place(this.element), place(that.element))
            return left == right ? this.offset < that.offset : left > right
        }.map(\.element)
    }

    static func isBook(_ chapter: JSON) -> Bool { chapter.files.list?.contains { $0.format == 3 } == true }

    private static func chapter(_ said: JSON, in volume: Float?, of series: String, at server: URL, key: String) throws -> HonbakoKit.Chapter {
        _ = try said.needs(\.pages.int)
        let id = String(try said.needs(\.id.int))
        return .init(
            key: id, volumeNumber: volume, chapterNumber: real(said["number"].text.flatMap(Float.init) ?? said.minNumber.float),
            title: said.titleName.words, language: said.language.text,
            thumbnail: picture("api/image/chapter-cover", ["chapterId": id, "apiKey": key], at: server),
            url: server.appending(path: "library/1/series/\(series)/chapter/\(id)"), dateUploaded: ServerTime.read(said.createdUtc.text)
        )
    }

    private static func real(_ number: Float?) -> Float? {
        number.flatMap { (0..<100_000).contains($0) ? $0 : nil }
    }

    static func picture(_ path: String, _ query: KeyValuePairs<String, String>, at server: URL) -> String {
        server.absoluteString + path + "?" + ServerCall.written(query)
    }
}
