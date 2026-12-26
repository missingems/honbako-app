import CoreData
import Foundation

@objc(ShelfRow) public class ShelfRow: NSManagedObject {
    @NSManaged public var manga: SeriesRow?, categories: NSSet?
    @NSManaged public var dateAdded: Date, lastOpened: Date, lastRead: Date?
    @NSManaged public var lastUpdated: Date, lastUpdatedChapters: Date, lastChapter: Date?

    public override func awakeFromInsert() {
        super.awakeFromInsert()
        let now = Date(), earlier = now.addingTimeInterval(-5)
        for (column, date) in ["dateAdded": now, "lastOpened": now, "lastRead": now, "lastUpdated": earlier, "lastUpdatedChapters": earlier] {
            setPrimitiveValue(date, forKey: column)
        }
    }

    var tags: Set<TagRow> { categories as? Set<TagRow> ?? [] }
    func add(_ tag: TagRow) { mutableSetValue(forKey: "categories").add(tag) }
    func take(off tag: TagRow) { mutableSetValue(forKey: "categories").remove(tag) }
}
