import Foundation

enum HonbakoSourceSearchPipeline {
    private enum Event<Output: Sendable>: Sendable {
        case answered(String, Output)
        case delivered
        case slow(String)
    }

    static func run<Output: Sendable>(
        sourceKeys: [String], maximumFetches: Int = 6, patience: Duration = .seconds(8),
        fetch: @escaping @Sendable (String) async -> Output,
        deliver: @escaping @Sendable (Output) async -> Void
    ) async {
        guard !Task.isCancelled else { return }
        await withTaskGroup(of: Event<Output>.self) { group in
            var next = 0
            var holding: Set<String> = []
            var undelivered = sourceKeys.count
            func askNext() {
                guard next < sourceKeys.count else { return }
                let key = sourceKeys[next]
                next += 1
                holding.insert(key)
                group.addTask { .answered(key, await fetch(key)) }
                group.addTask {
                    try? await Task.sleep(for: patience)
                    return .slow(key)
                }
            }
            for _ in 0..<max(1, maximumFetches) { askNext() }
            while undelivered > 0, let event = await group.next() {
                guard !Task.isCancelled else { break }
                switch event {
                case .answered(let key, let output):
                    if holding.remove(key) != nil { askNext() }
                    group.addTask { await deliver(output); return .delivered }
                case .slow(let key):
                    if holding.remove(key) != nil { askNext() }
                case .delivered:
                    undelivered -= 1
                }
            }
            group.cancelAll()
        }
    }
}
