import CoreGraphics
import Foundation

struct HonbakoPaperSpring: Equatable {
    var value: CGFloat
    var velocity: CGFloat = 0

    mutating func advance(toward target: CGFloat, by interval: CFTimeInterval, frequency: CGFloat, damping: CGFloat) {
        guard interval > 0, frequency > 0, target.isFinite else { return }
        let time = CGFloat(min(interval, 0.25)), offset = value - target
        if damping >= 1 {
            let slope = velocity + frequency * offset, decay = exp(-frequency * time)
            value = target + (offset + slope * time) * decay
            velocity = (slope - frequency * (offset + slope * time)) * decay
        } else {
            let rate = damping * frequency, ring = frequency * (1 - damping * damping).squareRoot()
            let decay = exp(-rate * time), cosine = cos(ring * time), sine = sin(ring * time)
            let quadrature = (velocity + rate * offset) / ring
            value = target + decay * (offset * cosine + quadrature * sine)
            velocity = decay * ((quadrature * ring - rate * offset) * cosine - (offset * ring + rate * quadrature) * sine)
        }
    }
}

struct HonbakoPageCurlDynamics: Equatable {
    static let tiltFrequency: CGFloat = 21, tiltDamping: CGFloat = 0.82
    static let tightnessFrequency: CGFloat = 18
    static let speedTightening: CGFloat = 0.42, referenceRate: CGFloat = 2.6
    static let rateSmoothing: CFTimeInterval = 0.05

    private(set) var tilt: HonbakoPaperSpring
    private(set) var tightness = HonbakoPaperSpring(value: 1)
    private(set) var rate: CGFloat = 0
    private var lastProgress: CGFloat

    init(tilt: CGFloat, progress: CGFloat = 0) {
        self.tilt = HonbakoPaperSpring(value: tilt)
        lastProgress = progress
    }

    mutating func rebase(progress: CGFloat) { lastProgress = progress }

    mutating func advance(targetTilt: CGFloat, progress: CGFloat, by interval: CFTimeInterval) {
        guard interval > 0 else { return }
        let raw = (progress - lastProgress) / CGFloat(interval)
        lastProgress = progress
        rate += (raw - rate) * CGFloat(1 - exp(-interval / Self.rateSmoothing))
        tilt.advance(toward: targetTilt, by: interval, frequency: Self.tiltFrequency, damping: Self.tiltDamping)
        let target = 1 + Self.speedTightening * CGFloat(tanh(Double(abs(rate) / Self.referenceRate)))
        tightness.advance(toward: target, by: interval, frequency: Self.tightnessFrequency, damping: 1)
    }
}

struct HonbakoPageTurnSettle: Equatable {
    let from: CGFloat
    let to: CGFloat
    let duration: CFTimeInterval
    private let departure: CGFloat

    init(from: CGFloat, to: CGFloat, velocity: CGFloat, duration base: CFTimeInterval) {
        let start = min(1, max(0, from)), end = min(1, max(0, to))
        let remaining = abs(end - start), direction: CGFloat = end >= start ? 1 : -1
        let toward = (velocity.isFinite ? velocity : 0) * direction
        var time = max(0.001, base)
        if toward > 0 { time = min(time, max(Self.minimumDuration, Double(2.5 * remaining / toward))) }
        let slope = min(3 * remaining, max(-1.5 * remaining, toward * CGFloat(time)))
        self.from = start
        self.to = end
        duration = time
        departure = slope * direction
    }

    static let minimumDuration: CFTimeInterval = 0.08

    func progress(at elapsed: CFTimeInterval) -> CGFloat {
        if elapsed >= duration { return to }
        let s = CGFloat(max(0, elapsed) / duration), s2 = s * s, s3 = s2 * s
        let value = (2 * s3 - 3 * s2 + 1) * from + (s3 - 2 * s2 + s) * departure + (3 * s2 - 2 * s3) * to
        return min(1, max(0, value))
    }

    func velocity(at elapsed: CFTimeInterval) -> CGFloat {
        guard elapsed < duration else { return 0 }
        let s = CGFloat(max(0, elapsed) / duration)
        let slope = (6 * s * s - 6 * s) * (from - to) + (3 * s * s - 4 * s + 1) * departure
        return slope / CGFloat(duration)
    }

    func isFinished(at elapsed: CFTimeInterval) -> Bool { elapsed >= duration }
}
