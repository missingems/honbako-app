import CoreData
import Foundation

final class SeriesWriteQueue: @unchecked Sendable {
    typealias Context = NSManagedObjectContext

    private let container: NSPersistentContainer
    private let queue = DispatchQueue(label: "com.missingems.honbako.series-writes", autoreleaseFrequency: .workItem)

    init(container: NSPersistentContainer) { self.container = container }

    func enqueue(_ work: @escaping @Sendable (Context) -> Void) {
        queue.async(qos: .default, flags: .enforceQoS) { self.run(work) }
    }

    func perform<T: Sendable>(_ work: @escaping @Sendable (Context) -> T) async -> T {
        await withCheckedContinuation { written in
            queue.async { written.resume(returning: self.run(work)) }
        }
    }

    func perform<T: Sendable>(_ work: @escaping @Sendable (Context) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { written in
            queue.async { written.resume(with: Result { try self.run(work) }) }
        }
    }

    func performAndWait<T>(_ work: (Context) throws -> T) rethrows -> T {
        try queue.sync { try run(work) }
    }

    func catchUp() async {
        await withCheckedContinuation { written in
            queue.async { written.resume() }
        }
    }

    func catchUp(within limit: Duration) async -> Bool {
        let (turns, turn) = AsyncStream.makeStream(of: Void.self)
        queue.async {
            turn.yield()
            turn.finish()
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            turn.finish()
        }
        defer { timer.cancel() }
        for await _ in turns { return true }
        return false
    }

    private func run<T>(_ work: (Context) throws -> T) rethrows -> T {
        let context = container.newBackgroundContext()
        context.mergePolicy = LibraryDatabase.bothChanges
        return try context.performAndWait { try work(context) }
    }
}
