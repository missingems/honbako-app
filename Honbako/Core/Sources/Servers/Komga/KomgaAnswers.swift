import Foundation
import HonbakoKit

struct KomgaSeries {
    let said: JSON, server: URL
    private var about: JSON { said.metadata }
    private var books: JSON { said.booksMetadata }

    func manga(of source: String) throws -> HonbakoKit.Manga {
        let id = try said.needs(\.id.text)
        return try .init(
            sourceKey: source, key: id, title: about.needs(\.title.text),
            description: (about.summary.words ?? books.summary.words)?.replacing("\n", with: "  \n"),
            cover: server.appending(path: "api/v1/series/\(id)/thumbnail").absoluteString,
            authors: books.authors.people(whoAre: "writer"), artists: books.authors.people(whoAre: "penciller"),
            tags: tags, url: server.appending(path: "series/\(id)"),
            viewer: Self.directions[about.readingDirection.text ?? ""] ?? .unknown, contentRating: rating,
            status: Self.statuses[about.status.text ?? ""] ?? .unknown
        )
    }

    private var tags: [String] {
        let own = about.tags.texts
        return [about.genres.texts, own, books.tags.texts.filter { !own.contains($0) }].flatMap { $0.sorted() }.filter { !$0.isEmpty }
    }

    private var rating: ContentRating {
        switch about.ageRating.int ?? 0 {
        case 18...: .nsfw
        case 16...: .suggestive
        default: .safe
        }
    }

    static let statuses: [String: PublishingStatus] = ["ENDED": .completed, "ONGOING": .ongoing, "ABANDONED": .cancelled, "HIATUS": .hiatus]
    private static let directions: [String: Viewer] = [
        "LEFT_TO_RIGHT": .leftToRight, "RIGHT_TO_LEFT": .rightToLeft, "VERTICAL": .vertical, "WEBTOON": .webtoon, "SCROLL": .webtoon,
    ]
}

struct KomgaBook {
    let said: JSON, server: URL

    var isText: Bool {
        let isEPUB = said.media.mediaProfile == "EPUB" || said.media.mediaType == "application/epub+zip"
        return isEPUB && said.media.epubDivinaCompatible != true
    }

    var version: String { [said.fileHash.text, said.fileLastModified.text, said.sizeBytes.int.map(String.init)].compactMap(\.self).joined(separator: "|") }

    func chapter(countingChapters: Bool) throws -> HonbakoKit.Chapter {
        let id = try said.needs(\.id.text), about = said.metadata, number = try about.needs(\.numberSort.float)
        return .init(
            key: id, volumeNumber: countingChapters ? nil : number, chapterNumber: countingChapters ? number : nil,
            title: about.title.words, language: "en", scanlators: about.authors.people(whoAre: "translator"),
            thumbnail: server.appending(path: "api/v1/books/\(id)/thumbnail").absoluteString,
            url: server.appending(path: "book/\(id)"), dateUploaded: ServerTime.read(about.releaseDate.text ?? said.created.text)
        )
    }

    var place: ReadingPlace? {
        guard let page = said.readProgress.page.int else { return nil }
        let isFinished = said.readProgress.completed == true
        if isText && !isFinished { return nil }
        return ReadingPlace(page: isText ? 0 : page, isFinished: isFinished, at: ServerTime.read(said.readProgress.lastModified.text))
    }
}

private extension JSON {
    func people(whoAre role: String) -> [String] {
        (list ?? []).filter { $0.role.text == role }.compactMap(\.name.text)
    }
}
