import CoreData
import Foundation

final class CloudArrivals: @unchecked Sendable {
    private static let importer = "NSCloudKitMirroringDelegate.import"
    private static let lot = 50
    private static let bookmark = URL.applicationSupportDirectory.appendingPathComponent("historyToken.data")

    private unowned let library: LibraryDatabase
    private let line = DispatchQueue(label: "com.missingems.honbako.arrivals", autoreleaseFrequency: .workItem)
    private lazy var reached = (try? Data(contentsOf: Self.bookmark)).flatMap {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: NSPersistentHistoryToken.self, from: $0)
    }

    init(of library: LibraryDatabase) {
        self.library = library
        NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange, object: library.container.persistentStoreCoordinator, queue: nil
        ) { [weak self] _ in self?.line.async { self?.look() } }
    }

    private func look() {
        let isFirst = reached == nil
        let context = library.container.newBackgroundContext()
        guard let (steps, end) = context.performAndWait({ news(in: context) }) else { return }
        let brought = steps.flatMap { $0.changes ?? [] }.filter { change in
            ["Category", "Chapter", "History", "LibraryManga", "Manga", "Track"].contains(change.changedObjectID.entity.name)
        }
        let added = brought.filter { $0.changeType == .insert }.map(\.changedObjectID)
        mergeCopies(of: added)
        reach(end)
        guard !brought.isEmpty else { return }

        let books = isFirst ? [] : newBooks(among: added), notes = steps.map { $0.objectIDNotification() }
        let isReading = brought.contains { $0.changedObjectID.entity.name == BookmarkRow.entityName }
        Task { @MainActor [library] in
            notes.forEach(library.onScreen.mergeChanges(fromContextDidSave:))
            NotificationCenter.default.post(name: .shelfChanged, object: nil)
            if isReading { NotificationCenter.default.post(name: .readingChanged, object: nil) }
            for book in books { HonbakoInbox.shared.recordBook(book.id, title: book.title) }
        }
    }

    private func news(in context: NSManagedObjectContext) -> (steps: [NSPersistentHistoryTransaction], end: NSPersistentHistoryToken)? {
        var steps = record(in: context)
        if steps == nil, reached != nil {
            reached = nil
            try? FileManager.default.removeItem(at: Self.bookmark)
            steps = record(in: context)
        }
        guard let steps else {
            library.shelfIndex.forgetEverything()
            return nil
        }
        guard let end = steps.last?.token else { return nil }
        let foreign = steps.filter { $0.author != nil }.flatMap { $0.changes ?? [] }
        if foreign.contains(where: { $0.changeType == .delete && HonbakoShelfIndex.concerns($0.changedObjectID.entity) }) {
            library.shelfIndex.forgetEverything()
        } else {
            library.shelfIndex.noteImported(foreign.map(\.changedObjectID), context: context)
        }
        return (steps.filter { $0.author == Self.importer }, end)
    }

    private func record(in context: NSManagedObjectContext) -> [NSPersistentHistoryTransaction]? {
        let files = library.container.persistentStoreCoordinator.persistentStores
        guard let mirrored = files.first(where: { $0.configurationName == LibraryDatabase.Part.cloud.rawValue }) else { return [] }
        let request = NSPersistentHistoryChangeRequest.fetchHistory(after: reached)
        (request.resultType, request.affectedStores) = (.transactionsAndChanges, [mirrored])
        do {
            return (try context.execute(request) as? NSPersistentHistoryResult)?.result as? [NSPersistentHistoryTransaction] ?? []
        } catch {
            AppLog.problem("What iCloud brought couldn't be read: \(error)")
            return nil
        }
    }

    private func reach(_ end: NSPersistentHistoryToken) {
        reached = end
        do {
            try NSKeyedArchiver.archivedData(withRootObject: end, requiringSecureCoding: true).write(to: Self.bookmark, options: .atomic)
        } catch {
            AppLog.problem("How far iCloud got couldn't be saved: \(error)")
        }
    }

    private func mergeCopies(of added: [NSManagedObjectID]) {
        for some in added.chunked(into: Self.lot) {
            library.seriesWrites.performAndWait { context in
                let stableKey = library.stableKey(in: context)
                for row in some { CloudDataDeduplicator.deduplicate(objectID: row, context: context, stableKey: stableKey) }
                context.keep("merge what iCloud brought")
            }
        }
    }

    private func newBooks(among added: [NSManagedObjectID]) -> [(id: MangaIdentifier, title: String)] {
        let places = added.filter { $0.entity.name == ShelfRow.entityName }.prefix(50)
        if places.isEmpty { return [] }
        let context = library.container.newBackgroundContext(), week = Date(timeIntervalSinceNow: -7 * 24 * 60 * 60)
        return context.performAndWait {
            places.compactMap { (try? context.existingObject(with: $0)) as? ShelfRow }
                .filter { !$0.isDeleted && $0.dateAdded > week }
                .compactMap(\.manga).filter { !$0.title.isEmpty }.map { ($0.identifier, $0.title) }
        }
    }
}
