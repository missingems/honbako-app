import BackgroundTasks
import Foundation
import os

final class OfflineBackgroundTime: @unchecked Sendable {
    #if targetEnvironment(simulator) || targetEnvironment(macCatalyst)
    func ask(whenOver _: @escaping @Sendable () async -> Void) {}
    func show(saved _: Int, waiting _: Int) {}
    func giveBack() {}
    #else
    private enum Stage {
        case none
        case asked
        case given(BGTask & ProgressReporting)
    }

    private struct Now {
        var stage = Stage.none
        var registered = false
        var progress = (saved: 0, waiting: 0)
        var whenOver: (@Sendable () async -> Void)?
    }

    private static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".download"
    private let now = OSAllocatedUnfairLock(uncheckedState: Now())

    func ask(whenOver: @escaping @Sendable () async -> Void) {
        guard #available(iOS 26.0, *), Choices.savesInBackground.value else { return }
        let isFree = now.withLockUnchecked { now in
            now.whenOver = whenOver
            guard case .none = now.stage else { return false }
            now.stage = .asked
            return true
        }
        guard isFree else { return }
        guard register() else { return now.withLockUnchecked { $0.stage = .none } }
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: NSLocalizedString("downloads.title"), subtitle: "")
        request.strategy = .fail
        Task {
            do { try await BGTaskScheduler.shared.plan(request) } catch {
                now.withLockUnchecked { if case .asked = $0.stage { $0.stage = .none } }
                AppLog.problem("No time to go on saving in the background: \(error)")
            }
        }
    }

    func show(saved: Int, waiting: Int) {
        now.withLockUnchecked { now in
            now.progress = (saved, waiting)
            Self.show(now)
        }
    }

    func giveBack() { take()?.setTaskCompleted(success: true) }

    private func take(_ expected: BGTask? = nil) -> BGTask? {
        now.withLockUnchecked { now in
            guard case let .given(task) = now.stage else {
                if expected == nil { now.stage = .none }
                return nil
            }
            guard expected == nil || expected === task else { return nil }
            now.stage = .none
            return task
        }
    }

    private static func show(_ now: Now) {
        guard case let .given(task) = now.stage else { return }
        task.progress.totalUnitCount = Int64(now.progress.saved + now.progress.waiting)
        task.progress.completedUnitCount = Int64(now.progress.saved)
    }

    @available(iOS 26.0, *)
    private func register() -> Bool {
        if now.withLockUnchecked({ $0.registered }) { return true }
        let done = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: nil) { [weak self] task in
            guard let self, let task = task as? BGContinuedProcessingTask else { return task.setTaskCompleted(success: false) }
            accept(task)
        }
        now.withLockUnchecked { $0.registered = done }
        return done
    }

    @available(iOS 26.0, *)
    private func accept(_ task: BGContinuedProcessingTask) {
        let isWanted = now.withLockUnchecked { now in
            guard case .asked = now.stage else { return false }
            now.stage = .given(task)
            Self.show(now)
            return true
        }
        guard isWanted else { return task.setTaskCompleted(success: true) }
        task.expirationHandler = { [weak self] in
            guard let self, let mine = take(task) else { return }
            let whenOver = now.withLockUnchecked { $0.whenOver }
            Task {
                await whenOver?()
                mine.setTaskCompleted(success: false)
            }
        }
    }
    #endif
}
