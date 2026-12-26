import Network
import os

enum Connection: Sendable {
    case none, cellular, wifi

    private static let watcher = Watcher()
    static var now: Connection { watcher.latest }
    static var changes: AsyncStream<Connection> { watcher.changes() }

    init(_ path: NWPath) {
        let isLocal = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
        self = path.status != .satisfied ? .none : isLocal ? .wifi : path.usesInterfaceType(.cellular) ? .cellular : .none
    }

    private final class Watcher: Sendable {
        private struct State { var latest: Connection?, listeners: [AsyncStream<Connection>.Continuation] = [] }

        private let monitor = NWPathMonitor()
        private let state = OSAllocatedUnfairLock(initialState: State())

        init() {
            monitor.pathUpdateHandler = { [weak self] in self?.heard(Connection($0)) }
            monitor.start(queue: DispatchQueue(label: "Honbako.Connection"))
        }

        var latest: Connection { state.withLock { $0.latest } ?? .cellular }

        func changes() -> AsyncStream<Connection> {
            AsyncStream(bufferingPolicy: .bufferingNewest(1)) { listener in
                state.withLock { state in
                    state.listeners.append(listener)
                    if let latest = state.latest { listener.yield(latest) }
                }
            }
        }

        private func heard(_ connection: Connection) {
            state.withLock { state in
                state.latest = connection
                state.listeners.forEach { $0.yield(connection) }
            }
        }
    }
}
