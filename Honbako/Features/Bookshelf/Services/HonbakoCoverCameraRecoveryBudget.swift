import Foundation

struct HonbakoCoverCameraRecoveryBudget {
    var limit = 3
    var window: TimeInterval = 60
    private var attempts: [Date] = []

    mutating func allow(at date: Date) -> Bool {
        attempts.removeAll { date.timeIntervalSince($0) >= window }
        guard attempts.count < limit else { return false }
        attempts.append(date)
        return true
    }
}
