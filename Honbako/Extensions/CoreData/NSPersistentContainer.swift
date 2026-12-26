import CoreData

extension NSPersistentContainer {
    func offMain<Answer: Sendable>(_ work: @escaping @Sendable (NSManagedObjectContext) -> Answer) async -> Answer {
        await withCheckedContinuation { continuation in
            performBackgroundTask { context in
                continuation.resume(returning: work(context))
            }
        }
    }
}
