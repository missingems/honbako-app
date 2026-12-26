import Foundation
import HonbakoKit

struct FilesSource: HonbakoKit.SourceProvider {
    static let key = "local"

    static func open() -> HonbakoKit.Source {
        .init(key: key, name: NSLocalizedString("general.myFiles"), version: 1, languages: [SourceLanguage.multi],
              contentRating: .safe, provider: FilesSource())
    }

    var offersListings: Bool { true }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        await OwnFiles.shared.look()
        return .init(entries: await SavedBooks.ask { $0.books(with: query) }, hasNextPage: false)
    }

    func browseBooks(listing: HonbakoKit.Listing, page: Int) async throws -> HonbakoKit.BookBatch {
        .init(entries: await SavedBooks.ask { $0.books() }, hasNextPage: false)
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        var book = manga
        if needsChapters { book.chapters = await SavedBooks.ask { $0.chapters(of: manga.key) } }
        return book
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        await SavedBooks.ask { saved in
            saved.path(of: chapter.key, in: manga.key).map { BookFile.pages(of: SeriesFolder.documents.appendingPathComponent($0)) } ?? []
        }
    }
}
