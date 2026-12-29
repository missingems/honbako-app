import Foundation
import HonbakoKit

enum Shelf {
    static func add(_ book: HonbakoKit.Manga, chapters: [HonbakoKit.Chapter] = []) async {
        var (book, chapters) = (book, chapters)
        if chapters.isEmpty, let source = await SourceList.shared.source(book.sourceKey),
           let answer = try? await HonbakoSeriesUpdateCache.shared.update(book, from: source, needsDetails: false, needsChapters: true) {
            (book, chapters) = (answer, answer.chapters ?? [])
        }
        await LibraryDatabase.shared.seriesWrites.perform { [book, chapters] context in
            context.book(book.identifier).shelve(book, with: chapters)
            context.keep("put a book on the shelf")
        }
        await ServerPlaces.shared.join(book)
        await say(.booksAdded, of: [book.identifier])
    }

    static func remove(_ books: [MangaIdentifier]) async {
        let take: @Sendable () async -> Void = {
            await LibraryDatabase.shared.seriesWrites.perform { context in
                context.takeOffShelf(books)
                context.keep("take books off the shelf")
            }
            for book in books {
                await NewChapterDownloads.shared.turn(false, for: book)
                await OfflineKeeper.shared.remove(book)
            }
        }
        if books.count > 100 { await AppFront.wait { await take() } } else { await take() }
        await say(.booksRemoved, of: books)
    }

    @MainActor private static func say(_ news: Notification.Name, of books: [MangaIdentifier]) {
        for book in books { NotificationCenter.default.post(name: news, object: book) }
        NotificationCenter.default.post(name: .shelfChanged, object: nil)
    }
}
