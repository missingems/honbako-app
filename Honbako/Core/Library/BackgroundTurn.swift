import BackgroundTasks
import os

struct BackgroundTurn: Sendable {
    let name: String, needsNetwork: Bool

    init(_ name: String, needsNetwork: Bool) {
        self.name = (Bundle.main.bundleIdentifier ?? "") + "." + name
        self.needsNetwork = needsNetwork
    }

    func register(_ work: @escaping @Sendable () async -> Void, tidyUp: @escaping @Sendable () async -> Void = {}) {
        #if !targetEnvironment(simulator)
        BGTaskScheduler.shared.register(forTaskWithIdentifier: name, using: nil) { turn in
            let end = Once()
            let working = Task {
                await work()
                if end.isFirst() { turn.setTaskCompleted(success: true) }
            }
            turn.expirationHandler = {
                guard end.isFirst() else { return }
                working.cancel()
                Task {
                    await tidyUp()
                    turn.setTaskCompleted(success: false)
                }
            }
        }
        #endif
    }

    func ask(after day: Date) async {
        #if !targetEnvironment(simulator)
        let request = BGProcessingTaskRequest(identifier: name)
        (request.earliestBeginDate, request.requiresNetworkConnectivity, request.requiresExternalPower) = (day, needsNetwork, false)
        do { try await BGTaskScheduler.shared.plan(request) } catch { AppLog.problem("iOS gave no time for \(name): \(error)") }
        #endif
    }

    func cancel() {
        #if !targetEnvironment(simulator)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: name)
        #endif
    }
}

final class Once: Sendable {
    private let isDone = OSAllocatedUnfairLock(initialState: false)

    func isFirst() -> Bool {
        isDone.withLock { isDone in
            defer { isDone = true }
            return !isDone
        }
    }
}
