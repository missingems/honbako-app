import Foundation
import os

final class HonbakoFirstShelf: Sendable {
    struct Ready: Sendable {
        let books: HonbakoLibrarySnapshot
        let covers: [HonbakoCoverArtworkLoader.KeptCover]
    }

    @MainActor static var launch: HonbakoFirstShelf?

    private enum State { case working([CheckedContinuation<Ready?, Never>]), done(Ready?), given }
    private let state = OSAllocatedUnfairLock(initialState: State.working([]))
    private let isDone = DispatchSemaphore(value: 0)

    init(_ lastShelf: HonbakoLastShelf, screenful: Int, positions: [String], covers held: DispatchSemaphore? = nil) {
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            var ready: Ready?
            if let books = lastShelf.load(), !books.saved.isEmpty {
                let first = HonbakoLibraryPreferences.firstBooks(screenful, of: books, positions: positions)
                held?.wait()
                ready = Ready(books: books, covers: HonbakoCoverArtworkLoader.keptCovers(for: first))
            }
            finish(ready)
        }
    }

    @MainActor static func prepare(screenful: Int) {
        let shelf = HonbakoFirstShelf(.shared, screenful: screenful, positions: HonbakoGridOrder().identifiers)
        launch = shelf
        Task {
            try? await Task.sleep(for: .seconds(10))
            if launch === shelf { launch = nil }
        }
    }

    private func finish(_ ready: Ready?) {
        let waiting = state.withLock { state -> [CheckedContinuation<Ready?, Never>] in
            guard case .working(let waiting) = state else { return [] }
            state = waiting.isEmpty ? .done(ready) : .given
            return waiting
        }
        isDone.signal()
        for (index, one) in waiting.enumerated() { one.resume(returning: index == 0 ? ready : nil) }
    }

    func take(within limit: DispatchTimeInterval) -> Ready? {
        guard isDone.wait(timeout: .now() + limit) == .success else { return nil }
        return state.withLock { state in
            guard case .done(let ready) = state else { return nil }
            state = .given
            return ready
        }
    }

    func whenReady() async -> Ready? {
        await withCheckedContinuation { continuation in
            let answer = state.withLock { state -> Ready?? in
                switch state {
                    case .working(let waiting): state = .working(waiting + [continuation]); return nil
                    case .done(let ready): state = .given; return .some(ready)
                    case .given: return .some(nil)
                }
            }
            if let answer { continuation.resume(returning: answer) }
        }
    }
}
