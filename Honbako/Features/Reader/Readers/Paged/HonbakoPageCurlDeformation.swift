import UIKit

struct HonbakoPageCurlDeformation {
    struct Vertex {
        let paper: HonbakoPageCurlGeometry.Sample
        let y: CGFloat
    }

    struct Shape: Equatable {
        enum Kind: Int { case flat, turned, cylinder, cone }
        var kind: Kind
        var rotation: CGFloat = 0
        var radius: CGFloat = 0
        var apex: CGFloat = 0
        var sine: CGFloat = 1
        var cosine: CGFloat = 0
        var top = true
    }

    static let wrap: CGFloat = 1.36
    static let cornerApex: CGFloat = 0.2
    static let pullGain: CGFloat = 1.6
    static let tiltLimit: CGFloat = 1.25
    static let tightnessRange: ClosedRange<CGFloat> = 0.5...1.7

    let size: CGSize
    var grip: CGPoint
    var verticalBend: CGFloat = 0
    var tilt: CGFloat?
    var tightness: CGFloat = 1

    init(size: CGSize, grip: CGPoint, verticalBend: CGFloat = 0) {
        self.size = size
        self.grip = grip
        self.verticalBend = verticalBend
    }

    var targetTilt: CGFloat {
        let height = max(1, size.height)
        let aim = 1 - 2 * grip.y / height + Self.pullGain * verticalBend / height
        return aim.isFinite ? min(Self.tiltLimit, max(-Self.tiltLimit, aim)) : 0
    }

    func shape(progress: CGFloat) -> Shape {
        let p = min(1, max(0, progress))
        if p <= 0 { return Shape(kind: .flat) }
        if p >= 1 { return Shape(kind: .turned, rotation: .pi) }
        let width = max(1, size.width), height = max(1, size.height)
        let tight = min(Self.tightnessRange.upperBound, max(Self.tightnessRange.lowerBound, tightness))
        let curvature = tight * sin(.pi * p) * Self.wrap / width
        let aim = min(Self.tiltLimit, max(-Self.tiltLimit, tilt ?? targetTilt))
        let magnitude = abs(aim)
        let inverseApex = magnitude * magnitude.squareRoot() / Self.cornerApex
        if inverseApex < 0.0004 {
            let lead = curvature * width
            return Shape(kind: .cylinder, rotation: p * (.pi - lead), radius: 1 / curvature)
        }
        let apex = height / inverseApex
        let cotangent = curvature * (apex + height / 2)
        let nearest = atan2(width, apex)
        let sine = max(1 / (1 + cotangent * cotangent).squareRoot(), nearest / (0.9 * .pi))
        let cosine = max(0, 1 - sine * sine).squareRoot()
        let azimuth = nearest / sine
        let lead = atan2(cosine * sin(azimuth), sine * sine + cosine * cosine * cos(azimuth))
        return Shape(kind: .cone, rotation: p * (.pi - lead), apex: apex, sine: sine, cosine: cosine, top: aim >= 0)
    }

    func vertex(x: CGFloat, y: CGFloat, progress: CGFloat) -> Vertex {
        Self.vertex(x: x, y: y, shape: shape(progress: progress), height: max(1, size.height))
    }

    static func vertex(x: CGFloat, y: CGFloat, shape: Shape, height: CGFloat) -> Vertex {
        var foldedX = x, foldedY = y, foldedZ: CGFloat = 0, normalTurn: CGFloat = 0
        switch shape.kind {
            case .flat: return Vertex(paper: .init(x: x, elevation: 0, angle: 0), y: y)
            case .turned: return Vertex(paper: .init(x: -x, elevation: 0, angle: .pi), y: y)
            case .cylinder:
                if x == 0 { return Vertex(paper: .init(x: 0, elevation: 0, angle: shape.rotation), y: y) }
                let angle = x / shape.radius, half = sin(angle / 2)
                foldedX = shape.radius * sin(angle)
                foldedZ = shape.radius * 2 * half * half
                normalTurn = angle
            case .cone:
                if x == 0 { return Vertex(paper: .init(x: 0, elevation: 0, angle: shape.rotation), y: y) }
                let localY = shape.top ? y : height - y
                let distanceY = localY + shape.apex, radius = hypot(x, distanceY)
                let azimuth = atan2(x, distanceY) / shape.sine, coneRadius = radius * shape.sine
                let half = sin(azimuth / 2), lift = 2 * half * half
                foldedX = coneRadius * sin(azimuth)
                let along = (x * x + localY * localY + 2 * localY * shape.apex) / (radius + shape.apex)
                let folded = along - coneRadius * shape.sine * lift
                foldedY = shape.top ? folded : height - folded
                foldedZ = coneRadius * shape.cosine * lift
                normalTurn = atan2(shape.cosine * sin(azimuth),
                                   shape.sine * shape.sine + shape.cosine * shape.cosine * cos(azimuth))
        }
        let sine = sin(shape.rotation), cosine = cos(shape.rotation)
        return Vertex(paper: .init(x: foldedX * cosine - foldedZ * sine,
            elevation: foldedX * sine + foldedZ * cosine, angle: shape.rotation + normalTurn), y: foldedY)
    }

    func progress(horizontalTranslation: CGFloat) -> CGFloat {
        guard horizontalTranslation.isFinite else { return 0 }
        if horizontalTranslation >= 0 { return 0 }
        if horizontalTranslation <= -grip.x * 2 { return 1 }
        let target = grip.x + horizontalTranslation
        var lower: CGFloat = 0, upper: CGFloat = 1
        for _ in 0..<22 {
            let p = (lower + upper) / 2
            if vertex(x: grip.x, y: grip.y, progress: p).paper.x > target { lower = p }
            else { upper = p }
        }
        return (lower + upper) / 2
    }

    func horizontalTranslation(progress: CGFloat) -> CGFloat {
        vertex(x: grip.x, y: grip.y, progress: progress).paper.x - grip.x
    }
}
