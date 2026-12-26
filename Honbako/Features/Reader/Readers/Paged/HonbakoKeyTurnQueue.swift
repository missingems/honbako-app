import Foundation

@MainActor
final class HonbakoKeyTurnQueue {
    private(set) var waiting: [Bool] = []
    private var drain: Task<Void, Never>?
    private var drainID = 0
    static let limit = 6
    static let patience: Duration = .seconds(1.5)

    func press(left: Bool, ready: @escaping () -> Bool, play: @escaping (Bool) -> Void) {
        if let last = waiting.last, last != left { waiting.removeAll() }
        if waiting.isEmpty, drain == nil, ready() {
            play(left)
            return
        }
        guard waiting.count < Self.limit else { return }
        waiting.append(left)
        guard drain == nil else { return }
        drainID += 1
        let id = drainID
        drain = Task { @MainActor [weak self] in
            var since = ContinuousClock.now
            while let queue = self, queue.drainID == id, !queue.waiting.isEmpty, !Task.isCancelled {
                if ready() {
                    play(queue.waiting.removeFirst())
                    since = .now
                } else if ContinuousClock.now - since > Self.patience {
                    queue.waiting.removeAll()
                    break
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
            if let queue = self, queue.drainID == id { queue.drain = nil }
        }
    }

    func cancel() {
        waiting.removeAll()
        drain?.cancel()
        drain = nil
        drainID += 1
    }
}
