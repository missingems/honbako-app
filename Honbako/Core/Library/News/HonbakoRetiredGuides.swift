import CoreData
import Foundation

enum HonbakoRetiredGuides {
    static let sourceKey = "honbako.tutorial"

    static func remove(context: NSManagedObjectContext) {
        let ids = Set(context.all(SeriesRow.self, NSPredicate(format: "sourceId == %@", sourceKey))
            .map(\.identifier))
        guard !ids.isEmpty else { return }
        context.takeOffShelf(Array(ids))
        context.keep("removeRetiredGuides")
    }

    static func removeFiles(in folder: URL = URL.applicationSupportDirectory) {
        for name in ["HonbakoTutorial", "HonbakoGuides"] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name, isDirectory: true))
        }
    }
}
