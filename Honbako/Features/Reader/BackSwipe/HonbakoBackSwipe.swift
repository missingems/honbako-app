import CoreGraphics
import Foundation

struct HonbakoBackSwipe {
    enum Step: Equatable {
        case began(speed: Double)
        case moved(travel: Double, speed: Double)
        case ended(travel: Double, speed: Double)
        case cancelled
    }

    static let least: CGFloat = 30
    static let soon: TimeInterval = 0.3
    static let meant = 0.15, flick = 0.8
    static let pause: TimeInterval = 0.2

    var turn: CGFloat = 180

    private var paths: [Int: [(time: TimeInterval, point: CGPoint)]] = [:]
    private var swiping: Int?
    private var start: CGFloat = 0
    private var travel = 0.0, speed = 0.0
    private var quietUntil: TimeInterval = 0

    var isSwiping: Bool { swiping != nil }

    mutating func touch(_ finger: Int, at point: CGPoint, time: TimeInterval) -> Step? {
        var path = paths[finger] ?? []
        path.append((time, point))
        path.removeAll { time - $0.time > Self.soon }
        paths[finger] = path
        if finger == swiping {
            travel = (point.x - start) / turn
            speed = Self.speed(of: path) / turn
            return .moved(travel: travel, speed: speed)
        }
        guard swiping == nil, time >= quietUntil, let first = path.first else { return nil }
        let across = point.x - first.point.x, along = point.y - first.point.y
        guard abs(across) >= Self.least, abs(across) >= 1.5 * abs(along), !isGripMoving(beside: finger, at: time) else { return nil }
        swiping = finger
        start = point.x
        travel = 0
        speed = Self.speed(of: path) / turn
        return .began(speed: speed)
    }

    mutating func lift(_ finger: Int, time: TimeInterval, isCancelled: Bool = false) -> Step? {
        paths[finger] = nil
        guard finger == swiping else { return nil }
        swiping = nil
        paths = [:]
        quietUntil = time + Self.pause
        let goesOn = speed * travel > 0 && abs(speed) >= Self.flick
        guard !isCancelled, abs(travel) >= Self.meant || goesOn else { return .cancelled }
        return .ended(travel: travel, speed: speed)
    }

    private func isGripMoving(beside finger: Int, at time: TimeInterval) -> Bool {
        paths.filter { other, path in
            guard other != finger, let last = path.last, time - last.time < 0.1, let first = path.first(where: { time - $0.time <= Self.soon }) else { return false }
            return hypot(last.point.x - first.point.x, last.point.y - first.point.y) >= Self.least / 2
        }.count >= 2
    }

    private static func speed(of path: [(time: TimeInterval, point: CGPoint)]) -> Double {
        guard let last = path.last, let before = path.last(where: { last.time - $0.time >= 0.03 }) ?? path.first, last.time > before.time else { return 0 }
        return (last.point.x - before.point.x) / (last.time - before.time)
    }
}
