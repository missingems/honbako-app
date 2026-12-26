@testable import Honbako
import Testing

@MainActor
@Suite("Key turn queue")
struct HonbakoKeyTurnQueueTests {
    @Test("A press with nothing waiting and the paper ready plays at once")
    func playsAtOnce() {
        let queue = HonbakoKeyTurnQueue()
        var played: [Bool] = []
        queue.press(left: true, ready: { true }) { played.append($0) }
        #expect(played == [true])
        #expect(queue.waiting.isEmpty)
    }

    @Test("Presses while a leaf has not lifted wait, and play in order once it may be followed")
    func waitsThenPlaysInOrder() async throws {
        let queue = HonbakoKeyTurnQueue()
        var ready = false
        var played: [Bool] = []
        for _ in 0..<3 { queue.press(left: true, ready: { ready }) { played.append($0) } }
        #expect(played.isEmpty)
        #expect(queue.waiting.count == 3)
        ready = true
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while played.count < 3, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        #expect(played == [true, true, true])
        #expect(queue.waiting.isEmpty)
    }

    @Test("A press the other way drops what waits; past the limit presses are dropped")
    func reversesAndLimits() {
        let queue = HonbakoKeyTurnQueue()
        var played: [Bool] = []
        for _ in 0..<(HonbakoKeyTurnQueue.limit + 3) { queue.press(left: true, ready: { false }) { played.append($0) } }
        #expect(queue.waiting.count == HonbakoKeyTurnQueue.limit)
        queue.press(left: false, ready: { false }) { played.append($0) }
        #expect(queue.waiting == [false])
        queue.cancel()
        #expect(queue.waiting.isEmpty)
        #expect(played.isEmpty)
    }

    @Test("A cancelled queue plays nothing more, and a later press starts afresh")
    func cancelThenPress() async throws {
        let queue = HonbakoKeyTurnQueue()
        var ready = false
        var played: [Bool] = []
        queue.press(left: true, ready: { ready }) { played.append($0) }
        queue.cancel()
        ready = true
        try await Task.sleep(for: .milliseconds(50))
        #expect(played.isEmpty)
        queue.press(left: false, ready: { ready }) { played.append($0) }
        #expect(played == [false])
    }
}
