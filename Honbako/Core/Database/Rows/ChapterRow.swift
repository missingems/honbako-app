import CoreData
import Foundation
import HonbakoKit

@objc(ChapterRow) public class ChapterRow: NSManagedObject {
    @NSManaged public var sourceId: String, mangaId: String, id: String
    @NSManaged public var sourceOrder: Int16
    @NSManaged public var title: String?, lang: String, scanlator: String?, url: String?, thumbnail: String?
    @NSManaged public var volume: NSNumber?, chapter: NSNumber?
    @NSManaged public var dateUploaded: Date?, locked: Bool
    @NSManaged public var manga: SeriesRow?, history: BookmarkRow?, mangaUpdate: NewChapterRow?, fileInfo: FileRow?
}

extension NSNumber? {
    var known: Float? { flatMap { $0.floatValue == -1 ? nil : $0.floatValue } }
}

extension ChapterRow {
    var identifier: ChapterIdentifier { .init(sourceKey: sourceId, mangaKey: mangaId, chapterKey: id) }

    func take(_ chapter: HonbakoKit.Chapter, of book: MangaIdentifier, at order: Int) {
        set(\.sourceId, book.sourceKey)
        set(\.mangaId, book.mangaKey)
        set(\.id, chapter.key)
        set(\.sourceOrder, Int16(clamping: order))
        set(\.volume, chapter.volumeNumber.map(NSNumber.init(value:)))
        set(\.chapter, chapter.chapterNumber.map(NSNumber.init(value:)))
        set(\.title, chapter.title)
        set(\.lang, chapter.language ?? "")
        set(\.scanlator, ColumnList.joined(chapter.scanlators))
        set(\.dateUploaded, chapter.dateUploaded)
        set(\.locked, chapter.locked)
        set(\.url, chapter.url?.absoluteString)
        set(\.thumbnail, chapter.thumbnail)
    }

    func asGiven() -> HonbakoKit.Chapter {
        HonbakoKit.Chapter(
            key: id, volumeNumber: volume.known, chapterNumber: chapter.known, title: title, language: lang,
            scanlators: ColumnList.parts(of: scanlator), thumbnail: thumbnail, url: url.flatMap(URL.init(string:)),
            locked: locked, dateUploaded: dateUploaded
        )
    }

    func asOpened() -> HonbakoKit.Chapter {
        var chapter = asGiven()
        if title == "" { chapter.title = nil }
        if scanlator == "" { chapter.scanlators = nil }
        return chapter
    }
}

extension NewChapterRow {
    var identifier: ChapterIdentifier { .init(sourceKey: sourceId ?? "", mangaKey: mangaId ?? "", chapterKey: chapterId ?? "") }
}
