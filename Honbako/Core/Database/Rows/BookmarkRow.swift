import CoreData
import Foundation

@objc(BookmarkRow) public class BookmarkRow: NSManagedObject {
    @NSManaged public var sourceId: String, mangaId: String, chapterId: String
    @NSManaged public var dateRead: Date?, progress: Int16, total: Int16, completed: Bool
    @NSManaged public var scrollPosition: NSNumber?
    @NSManaged public var readDeviceID: String?, readDeviceName: String?
    @NSManaged public var chapter: ChapterRow?, sessions: NSSet?

    public override func awakeFromInsert() {
        super.awakeFromInsert()
        let nothing: [String: Any] = ["dateRead": Date.distantPast, "progress": Int16(-1), "total": Int16(0), "completed": false]
        for (column, value) in nothing { setPrimitiveValue(value, forKey: column) }
    }

    var identifier: ChapterIdentifier { .init(sourceKey: sourceId, mangaKey: mangaId, chapterKey: chapterId) }
}
