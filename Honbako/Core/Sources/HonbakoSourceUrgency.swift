import Foundation
import os

enum HonbakoSourceUrgency: Int, Comparable, Sendable {
    case background
    case foreground
    case reading

    static func < (one: Self, other: Self) -> Bool { one.rawValue < other.rawValue }

    @TaskLocal static var current: HonbakoSourceUrgency = .foreground

    final class Shared: Sendable {
        private let value: OSAllocatedUnfairLock<HonbakoSourceUrgency>
        init(_ urgency: HonbakoSourceUrgency) { value = .init(initialState: urgency) }
        var urgency: HonbakoSourceUrgency { value.withLock { $0 } }
        func raise(to urgency: HonbakoSourceUrgency) { value.withLock { $0 = max($0, urgency) } }
    }

    @TaskLocal static var shared: Shared?
}

struct HonbakoUrgencyLine {
    static let turnsPastTheLongest = 8

    private struct Waiter {
        let id: UUID
        let urgency: @Sendable () -> HonbakoSourceUrgency
        let turn: CheckedContinuation<Bool, Never>
    }

    private var waiting: [Waiter] = []
    private var passes = 0

    var count: Int { waiting.count }

    mutating func join(_ id: UUID, urgency: @escaping @Sendable () -> HonbakoSourceUrgency, turn: CheckedContinuation<Bool, Never>) {
        waiting.append(Waiter(id: id, urgency: urgency, turn: turn))
    }

    mutating func callNext() -> Bool {
        guard !waiting.isEmpty else { passes = 0; return false }
        let urgencies = waiting.map { $0.urgency() }
        var next = urgencies.firstIndex(of: urgencies.max() ?? .background) ?? 0
        if next > 0, passes >= Self.turnsPastTheLongest { next = 0 }
        passes = next == 0 ? 0 : passes + 1
        waiting.remove(at: next).turn.resume(returning: true)
        return true
    }

    mutating func leave(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).turn.resume(returning: false)
    }
}
