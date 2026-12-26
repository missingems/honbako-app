import UIKit

@MainActor
final class HonbakoForegroundTime {
    static let shared = HonbakoForegroundTime(observing: .default)

    private let now: () -> ContinuousClock.Instant
    private var away: Duration = .zero
    private var awaySince: ContinuousClock.Instant?
    private var observers: [NSObjectProtocol] = []

    init(observing center: NotificationCenter? = nil, now: @escaping () -> ContinuousClock.Instant = { .now }) {
        self.now = now
        guard let center else { return }
        observers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.leave() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.comeBack() }
            }
        ]
        if UIApplication.shared.applicationState == .background { leave() }
    }

    func leave(at instant: ContinuousClock.Instant? = nil) {
        if awaySince == nil { awaySince = instant ?? now() }
    }

    func comeBack(at instant: ContinuousClock.Instant? = nil) {
        guard let since = awaySince else { return }
        away += (instant ?? now()) - since
        awaySince = nil
    }

    struct Mark: Sendable {
        fileprivate let instant: ContinuousClock.Instant
        fileprivate let away: Duration
    }

    func mark(at instant: ContinuousClock.Instant? = nil) -> Mark {
        let instant = instant ?? now()
        return Mark(instant: instant, away: awayTotal(at: instant))
    }

    func elapsed(since mark: Mark, at instant: ContinuousClock.Instant? = nil) -> Duration {
        let instant = instant ?? now()
        return max(.zero, (instant - mark.instant) - (awayTotal(at: instant) - mark.away))
    }

    private func awayTotal(at instant: ContinuousClock.Instant) -> Duration {
        away + (awaySince.map { instant - $0 } ?? .zero)
    }

    func sleep(for duration: Duration, since start: Mark? = nil, step: Duration = .seconds(1)) async throws {
        let start = start ?? mark()
        while true {
            try Task.checkCancellation()
            let left = duration - elapsed(since: start)
            if left <= .zero { return }
            try await Task.sleep(for: min(left, step))
        }
    }
}
