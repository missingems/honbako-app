import CloudKit
import CoreData
import Foundation

final class LibraryDatabase: @unchecked Sendable {
    enum Part: String, CaseIterable {
        case cloud = "Cloud", device = "Local"

        var file: URL { URL.applicationSupportDirectory.appendingPathComponent(self == .cloud ? "Aidoku.sqlite" : "Local.sqlite") }
    }

    static let shared = LibraryDatabase()

    private static let opening = Task.detached(priority: .userInitiated) { LibraryDatabase.shared }
    static func open() { _ = opening }
    static func ready() async -> LibraryDatabase { await opening.value }

    static let cloudContainer = CloudSyncConfiguration.containerIdentifier(info: Bundle.main.infoDictionary ?? [:])

    let container: NSPersistentCloudKitContainer
    let shelfIndex: HonbakoShelfIndex
    let seriesWrites: SeriesWriteQueue
    let isMirrored: Bool

    private var arrivals: CloudArrivals?

    private init() {
        isMirrored = Choices.syncsWithICloud.value && HonbakoCloudSyncAccess.isAllowed() && Self.cloudContainer != nil
        container = Self.container(mirroredTo: isMirrored ? Self.cloudContainer : nil)
        shelfIndex = HonbakoShelfIndex(coordinator: container.persistentStoreCoordinator, lastShelf: .shared)
        seriesWrites = SeriesWriteQueue(container: container)
        load()

        let screen = container.viewContext
        let setUp = { @Sendable in (screen.automaticallyMergesChangesFromParent, screen.mergePolicy) = (true, Self.bothChanges) }
        if Thread.isMainThread { setUp() } else { DispatchQueue.main.async(execute: setUp) }
        if isMirrored { arrivals = CloudArrivals(of: self) }

        NotificationCenter.default.addObserver(forName: .init(Choices.syncsWithICloud.key), object: nil, queue: .main) { _ in
            Task { @MainActor in CloudSyncStatus.shared.preferencesChanged() }
        }
    }

    private static func container(mirroredTo cloud: String?) -> NSPersistentCloudKitContainer {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        let model = Bundle(for: LibraryDatabase.self).url(forResource: "Honbako", withExtension: "momd").flatMap(NSManagedObjectModel.init)
        let container = model.map { NSPersistentCloudKitContainer(name: "Honbako", managedObjectModel: $0) } ?? .init(name: "Honbako")
        container.persistentStoreDescriptions = Part.allCases.map { part in
            let file = NSPersistentStoreDescription(url: part.file)
            (file.type, file.configuration, file.cloudKitContainerOptions) = (NSSQLiteStoreType, part.rawValue, nil)
            (file.shouldMigrateStoreAutomatically, file.shouldInferMappingModelAutomatically, file.shouldAddStoreAsynchronously) = (true, true, false)
            guard part == .cloud else { return file }
            for option in [NSPersistentHistoryTrackingKey, NSPersistentStoreRemoteChangeNotificationPostOptionKey] { file.setOption(true as NSNumber, forKey: option) }
            if let cloud {
                let mirror = NSPersistentCloudKitContainerOptions(containerIdentifier: cloud)
                mirror.databaseScope = .private
                file.cloudKitContainerOptions = mirror
            }
            return file
        }
        return container
    }

    private func load() {
        let files = container.persistentStoreDescriptions, model = container.managedObjectModel
        var upgraded: [NSPersistentStoreDescription] = []
        container.loadPersistentStores { file, error in
            guard let error else { return }
            if let url = file.url, let part = file.configuration, EarlierLibrary.upgrade(at: url, configuration: part, to: model) {
                upgraded.append(file)
            } else {
                Self.report(error, about: file)
            }
        }
        if upgraded.isEmpty { return }
        container.persistentStoreDescriptions = upgraded
        container.loadPersistentStores { file, error in error.map { Self.report($0, about: file) } }
        container.persistentStoreDescriptions = files
    }

    private static func report(_ error: Error, about file: NSPersistentStoreDescription) {
        AppLog.problem("The library's \(file.url?.lastPathComponent ?? "file") couldn't be opened: \(error)")
        Task { @MainActor in CloudSyncStatus.shared.recordStoreError(error) }
    }

    static var bothChanges: NSMergePolicy { NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType) }

    @MainActor var onScreen: NSManagedObjectContext { container.viewContext }

    @discardableResult
    func change<Answer: Sendable>(_ what: String, _ change: @escaping @Sendable (NSManagedObjectContext) -> Answer) async -> Answer? {
        await container.offMain { context in
            let answer = change(context)
            return context.keep(what) ? answer : nil
        }
    }

    func stableKey(in context: NSManagedObjectContext) -> (NSManagedObjectID) -> String {
        let isOurs = isMirrored && context.persistentStoreCoordinator === container.persistentStoreCoordinator
        return { [container] row in
            (isOurs && !row.isTemporaryID ? container.recordID(for: row)?.recordName : nil) ?? row.uriRepresentation().absoluteString
        }
    }
}
