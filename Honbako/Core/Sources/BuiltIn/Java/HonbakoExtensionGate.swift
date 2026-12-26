import Foundation

actor HonbakoExtensionGate {
    private var busy = false
    private var line = HonbakoUrgencyLine()

    var waitingCount: Int { line.count }

    func enter(urgency: @escaping @Sendable () -> HonbakoSourceUrgency) async throws {
        try Task.checkCancellation()
        guard busy else { busy = true; return }
        let id = UUID()
        let hasTurn = await withTaskCancellationHandler {
            await withCheckedContinuation { turn in
                guard !Task.isCancelled else { return turn.resume(returning: false) }
                line.join(id, urgency: urgency, turn: turn)
            }
        } onCancel: {
            Task { await self.giveUp(id) }
        }
        guard hasTurn else { throw CancellationError() }
    }

    func leave() { busy = line.callNext() }

    private func giveUp(_ id: UUID) { line.leave(id) }
}
