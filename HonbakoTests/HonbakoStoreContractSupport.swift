@testable import Honbako
import CoreData
import Foundation
import HonbakoKit
import Testing

enum StoreContract {
    static let modelURL: URL? = Bundle(for: LibraryDatabase.self).url(forResource: "Honbako", withExtension: "momd")

    @MainActor static var model: NSManagedObjectModel? { LibraryDatabase.shared.container.managedObjectModel }

    static func uniqueKey(_ prefix: String = "contract-store") -> String {
        "\(prefix)-\(UUID().uuidString.prefix(8).lowercased())"
    }

    static func series(_ source: String, _ key: String) -> MangaIdentifier {
        .init(sourceKey: source, mangaKey: key)
    }

    static func chapter(_ source: String, _ series: String, _ key: String) -> ChapterIdentifier {
        .init(sourceKey: source, mangaKey: series, chapterKey: key)
    }

    static func day(_ daysAgo: Int, hour: Int = 12) -> Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date.now)
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: today)!
        return calendar.date(byAdding: .hour, value: hour, to: day)!
    }
}

@MainActor
final class ContractStore {
    let directory: URL
    let container: NSPersistentContainer
    let manager = LibraryDatabase.shared

    var context: NSManagedObjectContext { container.viewContext }

    init() throws {
        let model = try #require(StoreContract.model, "The shared container has no model")
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("honbako-store-contract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        container = NSPersistentContainer(name: "Honbako", managedObjectModel: model)
        let cloud = NSPersistentStoreDescription(url: directory.appendingPathComponent("Aidoku.sqlite"))
        cloud.configuration = "Cloud"
        cloud.shouldAddStoreAsynchronously = false
        cloud.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        let local = NSPersistentStoreDescription(url: directory.appendingPathComponent("Local.sqlite"))
        local.configuration = "Local"
        local.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [cloud, local]
        var loadError: Error?
        container.loadPersistentStores { _, error in
            if let error { loadError = error }
        }
        if let loadError {
            try? FileManager.default.removeItem(at: directory)
            throw loadError
        }
        container.viewContext.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
    }

    func close() {
        context.reset()
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            try? coordinator.remove(store)
        }
        try? FileManager.default.removeItem(at: directory)
    }

    func save() throws {
        try context.save()
    }

    func freshContext() -> NSManagedObjectContext {
        let fresh = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        fresh.persistentStoreCoordinator = container.persistentStoreCoordinator
        return fresh
    }

    func storedCount(_ entity: String, _ predicate: NSPredicate? = nil) -> Int {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.predicate = predicate
        return (try? freshContext().count(for: request)) ?? -1
    }

    func count(_ entity: String, _ predicate: NSPredicate? = nil) -> Int {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.predicate = predicate
        return (try? context.count(for: request)) ?? -1
    }

    @discardableResult
    func series(_ id: MangaIdentifier, title: String = "Series", inLibrary: Bool = false) -> SeriesRow {
        let object = SeriesRow(context: context)
        object.sourceId = id.sourceKey
        object.id = id.mangaKey
        object.title = title
        if inLibrary {
            let library = ShelfRow(context: context)
            library.manga = object
        }
        return object
    }

    @discardableResult
    func chapter(
        _ id: ChapterIdentifier,
        number: Float? = nil,
        volume: Float? = nil,
        order: Int16 = 0,
        lang: String = "en",
        scanlator: String? = nil,
        locked: Bool = false,
        series: SeriesRow? = nil
    ) -> ChapterRow {
        let object = ChapterRow(context: context)
        object.sourceId = id.sourceKey
        object.mangaId = id.mangaKey
        object.id = id.chapterKey
        object.chapter = number.map { NSNumber(value: $0) }
        object.volume = volume.map { NSNumber(value: $0) }
        object.sourceOrder = order
        object.lang = lang
        object.scanlator = scanlator
        object.locked = locked
        object.manga = series
        return object
    }

    @discardableResult
    func history(
        _ id: ChapterIdentifier,
        progress: Int16 = 0,
        total: Int16 = 0,
        completed: Bool = false,
        date: Date = Date(timeIntervalSince1970: 1_700_000_000),
        chapter: ChapterRow? = nil
    ) -> BookmarkRow {
        let object = BookmarkRow(context: context)
        object.sourceId = id.sourceKey
        object.mangaId = id.mangaKey
        object.chapterId = id.chapterKey
        object.progress = progress
        object.total = total
        object.completed = completed
        object.dateRead = date
        object.chapter = chapter
        return object
    }

    @discardableResult
    func session(start: Date, end: Date, pages: Int16, history: BookmarkRow?) -> SittingRow {
        let object = SittingRow(context: context)
        object.startDate = start
        object.endDate = end
        object.pagesRead = pages
        object.history = history
        return object
    }

    @discardableResult
    func category(_ title: String, sort: Int16, group: Bool = false) -> TagRow {
        let object = TagRow(context: context)
        object.title = title
        object.sort = sort
        object.group = group
        return object
    }
}

@MainActor
func withContractStore<T>(_ body: (ContractStore) throws -> T) throws -> T {
    let store = try ContractStore()
    defer { store.close() }
    return try body(store)
}

final class SharedStoreScope: @unchecked Sendable {
    let sourceKey: String
    private(set) var categoryTitles: [String] = []
    private(set) var defaultsKeys: [String] = []

    static var isSafe: Bool {
        let mirroring = LibraryDatabase.shared.isMirrored
        let signedIn = FileManager.default.ubiquityIdentityToken != nil || AppNotes.iCloudIsThere.value
        return !(mirroring && signedIn)
    }

    init() throws {
        try #require(Self.isSafe,
                     "Storage contract tests must not write to a store that uploads to a signed-in iCloud account")
        sourceKey = StoreContract.uniqueKey()
    }

    func series(_ key: String) -> MangaIdentifier { StoreContract.series(sourceKey, key) }
    func chapter(_ series: String, _ key: String) -> ChapterIdentifier { StoreContract.chapter(sourceKey, series, key) }

    func categoryTitle(_ name: String) -> String {
        let title = "\(name) \(sourceKey)"
        categoryTitles.append(title)
        return title
    }

    func defaultsKey(_ key: String) -> String {
        defaultsKeys.append(key)
        return key
    }

    func write(_ body: @escaping (NSManagedObjectContext) -> Void) {
        let context = LibraryDatabase.shared.container.newBackgroundContext()
        context.performAndWait {
            body(context)
            do {
                try context.save()
            } catch {
                Issue.record("Saving test rows failed: \(error)")
            }
        }
    }

    func read<T>(_ body: @escaping (NSManagedObjectContext) -> T) -> T {
        let context = LibraryDatabase.shared.container.newBackgroundContext()
        var result: T?
        context.performAndWait { result = body(context) }
        return result!
    }

    func cleanUp() {
        let key = sourceKey
        let titles = categoryTitles
        write { context in
            let requests: [(String, NSPredicate)] = [
                ("ReadingSession", NSPredicate(format: "history.sourceId == %@", key)),
                ("History", NSPredicate(format: "sourceId == %@", key)),
                ("MangaUpdate", NSPredicate(format: "sourceId == %@", key)),
                ("Chapter", NSPredicate(format: "sourceId == %@", key)),
                ("LibraryManga", NSPredicate(format: "manga.sourceId == %@", key)),
                ("Manga", NSPredicate(format: "sourceId == %@", key)),
                ("Track", NSPredicate(format: "sourceId == %@", key)),
                ("Vocab", NSPredicate(format: "sourceId == %@", key)),
                ("Source", NSPredicate(format: "id == %@", key)),
                ("Category", NSPredicate(format: "title IN %@", titles))
            ]
            for (entity, predicate) in requests {
                let request = NSFetchRequest<NSManagedObject>(entityName: entity)
                request.predicate = predicate
                for object in (try? context.fetch(request)) ?? [] {
                    context.delete(object)
                }
            }
        }
        for key in defaultsKeys {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

func eventually(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
    let deadline = Date.now.addingTimeInterval(timeout)
    while Date.now < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return condition()
}

extension Trait where Self == ConditionTrait {
    static var sharedStore: Self {
        .enabled("Skipped: the shared store uploads to a signed-in iCloud account") { SharedStoreScope.isSafe }
    }
}
