@MainActor
final class HonbakoCoverBatchCompletion {
    private var finished = false
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        if finished { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func finish() {
        guard !finished else { return }
        finished = true
        continuation?.resume()
        continuation = nil
    }
}
