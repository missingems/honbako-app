import CoreGraphics

enum HonbakoBookMotion {
    static let response = HonbakoMotion.Book.response
    static let omega = HonbakoMotion.Book.omega

    static func closeProgress(_ swipe: CGFloat) -> CGFloat {
        min(1, max(0, swipe))
    }

    static func completes(swipe: CGFloat, velocity: CGFloat) -> Bool {
        swipe + velocity * 0.2 >= 0.5
    }

    static func backSwipeDistance(width: CGFloat, regularWidth: Bool) -> CGFloat {
        regularWidth ? min(420, max(240, width * 0.36)) : min(160, max(100, width * 0.36))
    }

    static func backSwipeProgress(travel: CGFloat, width: CGFloat, regularWidth: Bool) -> CGFloat {
        min(1, max(0, travel / backSwipeDistance(width: width, regularWidth: regularWidth)))
    }

    static func completesBackSwipe(travel: CGFloat, velocity: CGFloat, width: CGFloat, regularWidth: Bool) -> Bool {
        guard travel >= (regularWidth ? 24 : 12) else { return false }
        if velocity < -140 { return false }
        let threshold = regularWidth ? backSwipeDistance(width: width, regularWidth: true) * 0.4
            : min(56, max(32, width * 0.12))
        return travel + max(0, velocity) * 0.12 >= threshold
    }

    static func pinchProgress(scale: CGFloat) -> CGFloat {
        min(1, max(0, (1 - scale) / 0.45))
    }

    static func pinchVelocity(_ velocity: CGFloat) -> CGFloat { -velocity / 0.45 }

    static func spring(from: CGFloat, to: CGFloat, velocity: CGFloat, time: Double) -> CGFloat {
        let distance = Double(from - to)
        let speed = min(omega * abs(distance), max(-omega * abs(distance), Double(velocity)))
        return to + CGFloat((distance + (speed + omega * distance) * time) * exp(-omega * time))
    }

    static func follow(_ value: inout CGFloat, velocity: inout CGFloat, toward target: CGFloat,
                       omega: Double = HonbakoBookMotion.omega, time: Double) {
        let distance = Double(value - target)
        let speed = Double(velocity)
        let decay = exp(-omega * time)
        let carried = speed + omega * distance
        value = target + CGFloat((distance + carried * time) * decay)
        velocity = CGFloat((speed - omega * carried * time) * decay)
    }

    static func pointsPerUnit(sourceHeight: CGFloat, destinationHeight: CGFloat, progress: CGFloat) -> CGFloat {
        let start = max(1, sourceHeight)
        return start * pow(max(1, destinationHeight) / start, min(1, max(0, progress)))
    }

    static func coverAngle(progress: CGFloat) -> Float {
        -.pi * Float(min(1, max(0, progress)))
    }

    static func paperFrame(source: CGRect, destination: CGRect, paired: Bool, rightToLeft: Bool = false, progress: CGFloat) -> CGRect {
        let value = min(1, max(0, progress))
        let height = pointsPerUnit(sourceHeight: source.height, destinationHeight: destination.height, progress: value)
        let leafAspect = destination.width / max(1, destination.height) / (paired ? 2 : 1)
        let closedScale = source.width / max(1, source.height) / max(0.01, leafAspect)
        let width = destination.width / max(1, destination.height) * height * (closedScale * (1 - value) + value)
        let startBinding = bindingX(in: source, rightToLeft: rightToLeft)
        let endBinding = paired ? destination.midX : bindingX(in: destination, rightToLeft: rightToLeft)
        let binding = startBinding + (endBinding - startBinding) * value
        let centerY = source.midY + (destination.midY - source.midY) * value
        let x = binding - (paired ? width / 2 : rightToLeft ? width : 0)
        return CGRect(x: x, y: centerY - height / 2, width: width, height: height)
    }

    static func bindingX(in leaf: CGRect, rightToLeft: Bool) -> CGFloat {
        rightToLeft ? leaf.maxX : leaf.minX
    }

    static func stationaryLeaf(in frame: CGRect, paired: Bool, rightToLeft: Bool) -> CGRect {
        guard paired else { return frame }
        return CGRect(x: rightToLeft ? frame.minX : frame.midX, y: frame.minY,
                      width: frame.width / 2, height: frame.height)
    }

    static func visiblePaper(in leaf: CGRect, rightToLeft: Bool, progress: CGFloat) -> CGRect {
        let hinge = bindingX(in: leaf, rightToLeft: rightToLeft)
        let projection = leaf.width * cos(.pi * progress) * (rightToLeft ? -1 : 1)
        return leaf.union(CGRect(x: min(hinge, hinge + projection), y: leaf.minY,
                                width: abs(projection), height: leaf.height))
    }

    static func spreadCrop(left: Bool) -> CGRect {
        CGRect(x: left ? 0 : 0.5, y: 0, width: 0.5, height: 1)
    }
}
