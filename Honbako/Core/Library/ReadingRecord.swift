import CoreData
import Foundation

enum ReadingRecord {
    struct Spot: Sendable {
        var page: Int
        var pages: Int?
        var height: Double?
    }

    static func note(_ spot: Spot, in chapter: ChapterIdentifier, sitting: Sitting? = nil, isLeft: Bool = true,
                     onlyOpenedAt view: ClosedRange<Int>? = nil) async {
        let device = await HonbakoReadingProvenance.currentDevice
        let view = OwnServer(source: chapter.sourceKey) == nil ? nil : view
        let (isFinished, stands) = await LibraryDatabase.shared.seriesWrites.perform { context in
            context.book(chapter.mangaIdentifier).wasRead()
            if let view, let newest = context.book(chapter.mangaIdentifier).bookmarks.first,
               newest.chapterId == chapter.chapterKey, view.contains(Int(newest.progress)) {
                context.keep("note the opening")
                return (newest.completed, true)
            }
            let bookmark = context.openBookmark(chapter)
            bookmark.move(to: spot.page, of: spot.pages, at: spot.height)
            (bookmark.readDeviceID, bookmark.readDeviceName) = (device.id, device.name)
            if let sitting { bookmark.add(sitting) }
            context.keep("note the page")
            return (bookmark.completed, false)
        }
        guard isLeft else { return }
        NotificationCenter.default.post(name: .pageReached, object: (chapter, spot.page))
        if !isFinished, !stands { tell(ReadingPlace(page: spot.page, isFinished: false), in: [chapter]) }
    }

    static func finish(_ chapters: [ChapterIdentifier], on day: Date = Date()) async {
        guard let book = chapters.first?.mangaIdentifier else { return }
        let isNews = await LibraryDatabase.shared.seriesWrites.perform { context in
            let isNews = context.finish(chapters, on: day)
            if isNews {
                context.book(book).wasRead(on: day)
                context.keep("mark chapters as read")
            }
            return isNews
        }
        guard isNews else { return }
        NotificationCenter.default.post(name: .chaptersRead, object: chapters)
        tell(.finished, in: chapters)
    }

    static func forget(_ chapters: [ChapterIdentifier]) async {
        if chapters.isEmpty { return }
        await LibraryDatabase.shared.seriesWrites.perform { context in
            for chapter in chapters { context.all(BookmarkRow.self, .of(chapter)).forEach(context.delete) }
            context.keep("mark chapters as unread")
        }
        NotificationCenter.default.post(name: .chaptersUnread, object: chapters)
        tell(.notBegun, in: chapters)
    }

    private static func tell(_ place: ReadingPlace, in chapters: [ChapterIdentifier]) {
        guard let book = chapters.first?.mangaIdentifier else { return }
        Task { await ServerPlaces.shared.tell(place, in: chapters.map(\.chapterKey), of: book) }
    }
}
