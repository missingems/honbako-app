import Foundation

struct HonbakoWatchFollower {
    enum Step: Equatable {
        case began(travel: Double, speed: Double)
        case ended(travel: Double, speed: Double)
        case cancelled
        case next
        case turned(left: Bool)
        case swiped(travel: Double, speed: Double)
    }

    static let silence: TimeInterval = 0.8
    static let closeness = 45.0

    private(set) var travel = 0.0, speed = 0.0
    private(set) var isFollowing = false
    private var goal = 0.0
    private var drag: UInt32?, order: UInt32 = 0
    private var fellSilent = false
    private var over: [UInt32] = []
    private static let remembered = 32
    private var heardAt: TimeInterval = 0

    mutating func take(_ message: HonbakoWatchMessage, at time: TimeInterval) -> Step? {
        if message.kind.isPress {
            guard isFirst(message.drag) else { return nil }
            guard !isFollowing else { return nil }
            return message.kind == .next ? .next : .turned(left: message.kind == .left)
        }
        if message.kind == .began {
            guard !isFollowing else { return nil }
            isFollowing = true
            fellSilent = false
            drag = message.drag
            order = message.order
            heardAt = time
            travel = 0
            goal = message.travel
            speed = message.speed
            return .began(travel: message.travel, speed: message.speed)
        }
        if message.kind == .ended, !isFollowing, message.drag != drag || fellSilent {
            guard isFirst(message.drag) else { return nil }
            fellSilent = false
            drag = message.drag
            return .swiped(travel: message.travel, speed: message.speed)
        }
        guard isFollowing, message.drag == drag, message.order > order else { return nil }
        order = message.order
        heardAt = time
        switch message.kind {
            case .moved:
                goal = message.travel
                speed = message.speed
                return nil
            case .ended:
                isFollowing = false
                _ = isFirst(message.drag)
                return .ended(travel: message.travel, speed: message.speed)
            default:
                isFollowing = false
                return .cancelled
        }
    }

    private mutating func isFirst(_ drag: UInt32) -> Bool {
        guard !over.contains(drag) else { return false }
        over.append(drag)
        if over.count > Self.remembered { over.removeFirst() }
        return true
    }

    mutating func advance(by interval: TimeInterval, at time: TimeInterval) -> Step? {
        guard isFollowing else { return nil }
        if time - heardAt > Self.silence {
            fellSilent = true
            return lose()
        }
        travel = goal + (travel - goal) * exp(-Self.closeness * min(0.1, max(0, interval)))
        return nil
    }

    mutating func lose() -> Step? {
        guard isFollowing else { return nil }
        isFollowing = false
        return .cancelled
    }
}
