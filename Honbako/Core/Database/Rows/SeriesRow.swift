import CoreData
import Foundation
import HonbakoKit

@objc(SeriesRow) public class SeriesRow: NSManagedObject {
    @NSManaged public var sourceId: String, id: String, title: String
    @NSManaged public var desc: String?, author: String?, artist: String?, tags: [String]?, cover: String?, url: String?
    @NSManaged public var status: Int16, nsfw: Int16, viewer: Int16
    @NSManaged public var neverUpdate: Bool, nextUpdateTime: Date?
    @NSManaged public var chapterFlags: Int16, langFilter: String?, scanlatorFilter: [String]?
    @NSManaged public var editedKeys: Int32
    @NSManaged public var libraryObject: ShelfRow?, fileInfo: FileRow?, chapters: NSSet?
}

extension SeriesRow {
    var identifier: MangaIdentifier { .init(sourceKey: sourceId, mangaKey: id) }

    func take(_ book: HonbakoKit.Manga, all: Bool = false) {
        set(\.sourceId, book.sourceKey)
        set(\.id, book.key)
        let written = all ? [] : EditedKeys(rawValue: editedKeys)
        func change<Value: Equatable>(_ key: EditedKeys, _ column: ReferenceWritableKeyPath<SeriesRow, Value>, _ value: Value) {
            if !written.contains(key) { set(column, value) }
        }
        change(.title, \.title, book.title)
        change(.description, \.desc, book.description)
        change(.authors, \.author, ColumnList.joined(book.authors))
        change(.artists, \.artist, ColumnList.joined(book.artists))
        change(.tags, \.tags, book.tags ?? [])
        change(.cover, \.cover, book.cover)
        change(.url, \.url, book.url?.absoluteString)
        change(.status, \.status, Int16(book.status.rawValue))
        change(.contentRating, \.nsfw, RatingColumn.number(of: book.contentRating))
        change(.neverUpdate, \.neverUpdate, book.updateStrategy == .never)
        if all || book.viewer != .unknown { change(.viewer, \.viewer, DirectionColumn.number(of: book.viewer)) }
        set(\.nextUpdateTime, book.nextUpdateTime.map { Date(timeIntervalSince1970: TimeInterval($0)) })
    }

    func book() -> HonbakoKit.Manga {
        HonbakoKit.Manga(
            sourceKey: sourceId, key: id, title: title, description: desc, cover: cover,
            authors: ColumnList.parts(of: author), artists: ColumnList.parts(of: artist), tags: tags, url: url.flatMap(URL.init(string:)),
            viewer: DirectionColumn.viewer(at: viewer), contentRating: RatingColumn.rating(at: nsfw),
            status: .init(rawValue: UInt8(clamping: status)) ?? .unknown,
            nextUpdateTime: nextUpdateTime.map { Int($0.timeIntervalSince1970) }, updateStrategy: neverUpdate ? .never : .always
        )
    }
}

enum ColumnList {
    private static let between = ", "

    static func joined(_ names: [String]?) -> String? { names.flatMap { $0.isEmpty ? nil : $0.joined(separator: between) } }
    static func parts(of column: String?) -> [String]? { column?.components(separatedBy: between) }
}

enum RatingColumn {
    static func number(of rating: HonbakoKit.ContentRating) -> Int16 { rating == .unknown ? 0 : Int16(rating.rawValue) - 1 }
    static func rating(at number: Int16) -> HonbakoKit.ContentRating { .init(rawValue: UInt8(clamping: Int(number) + 1)) ?? .unknown }
}

enum DirectionColumn {
    private static let inOrder: [HonbakoKit.Viewer] = [.unknown, .rightToLeft, .leftToRight, .vertical, .webtoon]

    static func number(of viewer: HonbakoKit.Viewer) -> Int16 { Int16(inOrder.firstIndex(of: viewer) ?? 0) }
    static func viewer(at number: Int16) -> HonbakoKit.Viewer { inOrder.indices.contains(Int(number)) ? inOrder[Int(number)] : .unknown }
}
