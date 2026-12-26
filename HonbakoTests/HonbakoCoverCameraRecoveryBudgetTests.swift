@testable import Honbako
import Foundation
import Testing

struct HonbakoCoverCameraRecoveryBudgetTests {
    private func attempts(_ offsets: [TimeInterval]) -> [Bool] {
        var budget = HonbakoCoverCameraRecoveryBudget()
        let start = Date(timeIntervalSinceReferenceDate: 0)
        return offsets.map { budget.allow(at: start + $0) }
    }

    @Test("A camera that keeps failing is restarted three times a minute, then left stopped")
    func capsRestartsPerMinute() {
        #expect(attempts([0, 10, 20, 30, 59]) == [true, true, true, false, false])
    }

    @Test("Restarts become available again once the earliest one is a minute old")
    func windowSlides() {
        #expect(attempts([0, 10, 20, 60, 61, 70]) == [true, true, true, true, false, true])
    }
}
