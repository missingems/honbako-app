import CoreData

enum EarlierLibrary {
    static let addedToBookmarks: Set = ["readDeviceID", "readDeviceName"]

    static func model(from current: NSManagedObjectModel) -> NSManagedObjectModel? {
        guard let model = current.copy() as? NSManagedObjectModel, let bookmark = model.entitiesByName["History"] else { return nil }
        bookmark.properties.removeAll { addedToBookmarks.contains($0.name) }
        return model
    }

    static func upgrade(at url: URL, configuration: String, to current: NSManagedObjectModel) -> Bool {
        guard
            let earlier = model(from: current),
            let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url),
            earlier.isConfiguration(withName: configuration, compatibleWithStoreMetadata: metadata),
            let mapping = try? NSMappingModel.inferredMappingModel(forSourceModel: earlier, destinationModel: current)
        else { return false }
        let fresh = url.deletingLastPathComponent().appendingPathComponent("upgrade-\(UUID().uuidString).sqlite")
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: current)
        defer { try? coordinator.destroyPersistentStore(at: fresh, type: .sqlite) }
        do {
            try NSMigrationManager(sourceModel: earlier, destinationModel: current)
                .migrateStore(from: url, type: .sqlite, options: [:], mapping: mapping, to: fresh, type: .sqlite, options: [:])
            try coordinator.replacePersistentStore(at: url, withPersistentStoreFrom: fresh, type: .sqlite)
            return true
        } catch {
            AppLog.problem("EarlierLibrary: \(url.lastPathComponent) stays as it was: \(error)")
            return false
        }
    }
}
