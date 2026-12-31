import Foundation

struct HonbakoWatchPath {
    private var points: [(time: TimeInterval, travel: Double)]
    var travel: Double { points.last?.travel ?? 0 }

    init(start: TimeInterval) { points = [(start, 0)] }

    mutating func add(_ travel: Double, at time: TimeInterval) {
        points.append((time, travel))
        while points.count > 2, points[1].time < time - 0.4 { points.removeFirst() }
    }

    func reading(at moment: TimeInterval) -> (travel: Double, speed: Double) {
        guard let there = points.last(where: { $0.time <= moment }) ?? points.first,
              let before = points.last(where: { $0.time <= moment - 0.08 }) ?? points.first else { return (travel, 0) }
        let interval = moment - before.time
        return (there.travel, interval > 0.01 ? (there.travel - before.travel) / interval : 0)
    }
}

struct HonbakoWatchDrag {
    static let slack = 0.09
    static let pace: TimeInterval = 1.0 / 30, restingPace: TimeInterval = 0.2
    static let longestTap: TimeInterval = 0.6

    var isHeld: Bool { path != nil }
    private(set) var isTurning = false

    private var path: HonbakoWatchPath?
    private var pressedAt: TimeInterval = 0
    private var strayed = false
    private var side = 0.0
    private var drag: UInt32, order: UInt32 = 0
    private var sentAt: TimeInterval = 0, sentTravel = 0.0

    init(firstDrag: UInt32 = 0) { drag = firstDrag }

    mutating func slide(to travel: Double, strays: Bool = false, at time: TimeInterval) -> [HonbakoWatchMessage] {
        if path == nil {
            path = HonbakoWatchPath(start: time)
            pressedAt = time
            strayed = false
        }
        strayed = strayed || strays
        path?.add(travel, at: time)
        return moved(at: time)
    }

    mutating func rest(at time: TimeInterval) -> [HonbakoWatchMessage] { isTurning ? moved(at: time) : [] }

    mutating func lift(at time: TimeInterval, tap: HonbakoWatchMessage.Kind = .next) -> [HonbakoWatchMessage] {
        guard let path else { return [] }
        defer { release() }
        guard isTurning else { return strayed || time - pressedAt > Self.longestTap ? [] : [turn(tap)] }
        let there = path.reading(at: time)
        return [message(.ended, travel: page(there.travel), speed: there.speed, at: time)]
    }

    mutating func stop(at time: TimeInterval) -> [HonbakoWatchMessage] {
        defer { release() }
        return isTurning ? [message(.cancelled, travel: 0, speed: 0, at: time)] : []
    }

    mutating func turn(_ kind: HonbakoWatchMessage.Kind) -> HonbakoWatchMessage {
        drag &+= 1
        return message(kind, travel: 0, speed: 0, at: sentAt)
    }

    private mutating func moved(at time: TimeInterval) -> [HonbakoWatchMessage] {
        guard let now = path?.reading(at: time) else { return [] }
        guard isTurning else {
            guard abs(now.travel) >= Self.slack else { return [] }
            isTurning = true
            side = now.travel < 0 ? -1 : 1
            drag &+= 1
            let speed = now.speed * side > 0.01 ? now.speed : side * 0.01
            return [message(.began, travel: page(now.travel), speed: speed, at: time)]
        }
        let travel = page(now.travel), waited = time - sentAt + 0.001
        guard waited >= Self.restingPace || (waited >= Self.pace && abs(travel - sentTravel) > 0.001) else { return [] }
        return [message(.moved, travel: travel, speed: now.speed, at: time)]
    }

    private mutating func release() {
        path = nil
        isTurning = false
    }

    private func page(_ travel: Double) -> Double { travel - side * Self.slack }

    private mutating func message(_ kind: HonbakoWatchMessage.Kind, travel: Double, speed: Double,
                                  at moment: TimeInterval) -> HonbakoWatchMessage {
        order &+= 1
        sentAt = moment
        sentTravel = travel
        return .init(kind: kind, drag: drag, order: order, travel: travel, speed: speed)
    }
}
