import Foundation

enum HonbakoPagePreloadWindow {
    static let ahead = 6
    static let turnsBehind = 2
    static let turnsBehindTravellingBack = 3
    static let openingAhead = 2

    static func range(around firstVisiblePage: Int, visibleCount: Int, turnSize: Int? = nil,
                      travellingBack: Bool = false, total: Int) -> ClosedRange<Int>? {
        guard total > 0 else { return nil }
        let first = min(max(1, firstVisiblePage), total)
        let visible = max(1, visibleCount)
        let turn = max(1, turnSize ?? visible)
        let behind = (travellingBack ? turnsBehindTravellingBack : turnsBehind) * turn
        return max(1, first - behind)...min(total, first + visible - 1 + ahead)
    }

    static func loadingOrder(of range: ClosedRange<Int>, firstVisiblePage: Int, visibleCount: Int,
                             travellingBack: Bool, openingPast: Int = 0) -> [Int] {
        let first = min(max(range.lowerBound, firstVisiblePage), range.upperBound)
        let last = min(range.upperBound, first + max(1, visibleCount) - 1)
        let visible = Array(first...last)
        let before = Array(stride(from: first - 1, through: range.lowerBound, by: -1))
        let after = last < range.upperBound ? Array((last + 1)...range.upperBound) : []
        if openingPast > 0 {
            let passed = Array(stride(from: first - 1, through: max(1, first - openingPast), by: -1))
            return visible + after.prefix(openingAhead) + passed + after.dropFirst(openingAhead) + before.dropFirst(passed.count)
        }
        return visible + (travellingBack ? before + after : after + before)
    }
}
