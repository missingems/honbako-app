@testable import Honbako
import HonbakoKit
import UIKit

@MainActor
enum HonbakoSampleBooks {
    nonisolated static let sourceKey = "sample.books"
    nonisolated static let languages = ["en", "ja", "zh-Hans", "zh-Hant", "fr"]
    static let pageCount = 4
    static let titles = ["Red Book", "Blue Book", "Green Book", "Purple Book"]
    private static let colours = [
        UIColor(red: 0.45, green: 0.16, blue: 0.13, alpha: 1), UIColor(red: 0.10, green: 0.25, blue: 0.34, alpha: 1),
        UIColor(red: 0.16, green: 0.29, blue: 0.22, alpha: 1), UIColor(red: 0.27, green: 0.21, blue: 0.37, alpha: 1)
    ]

    static let source = HonbakoKit.Source(key: sourceKey, name: "Sample Books", version: 1, languages: languages,
        contentRating: .safe, provider: HonbakoSampleBooksRunner())

    static func all() throws -> [HonbakoKit.Manga] { try titles.indices.map { try manga($0) } }

    static func manga(_ book: Int) throws -> HonbakoKit.Manga {
        .init(sourceKey: sourceKey, key: "book-\(book)", title: titles[book], cover: try file(book: book, page: nil).absoluteString,
              authors: ["Honbako"], chapters: chapters(book), viewer: .rightToLeft, contentRating: .safe, status: .completed,
              updateStrategy: .never)
    }

    static func chapters(_ book: Int) -> [HonbakoKit.Chapter] {
        languages.map {
            .init(key: "\($0)-book-\(book)", chapterNumber: 1, title: titles[book],
                  language: $0, dateUploaded: Date(timeIntervalSince1970: 1_793_000_000))
        }
    }

    static func pages(book: Int) throws -> [HonbakoKit.Page] {
        try (1...pageCount).map { page in
            let url = try file(book: book, page: page)
            return .init(.at(url))
        }
    }

    static func image(book: Int, page: Int?) -> UIImage {
        let size = CGSize(width: 1024, height: 1536)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { output in
            let colour = colours[book % colours.count]
            (page == nil ? colour : .white).setFill()
            output.fill(CGRect(origin: .zero, size: size))
            let text = page.map { "\(titles[book % titles.count])\n\($0)" } ?? titles[book % titles.count]
            (text as NSString).draw(in: CGRect(x: 80, y: 240, width: 864, height: 900), withAttributes: [
                .font: UIFont.systemFont(ofSize: 108, weight: .bold), .foregroundColor: page == nil ? UIColor.white : colour
            ])
        }
    }

    private static func file(book: Int, page: Int?) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HonbakoSampleBooks/\(book)", isDirectory: true)
        let url = folder.appendingPathComponent(page.map { "page-\($0).png" } ?? "cover.png")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = image(book: book, page: page).pngData() else { throw URLError(.cannotDecodeContentData) }
        try data.write(to: url, options: .atomic)
        return url
    }
}

actor HonbakoSampleBooksRunner: HonbakoKit.SourceProvider {

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        .init(entries: page == 1 ? try await HonbakoSampleBooks.all() : [], hasNextPage: false)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        guard let book = Int(manga.key.dropFirst("book-".count)) else { throw URLError(.resourceUnavailable) }
        return try await HonbakoSampleBooks.pages(book: book)
    }
}
