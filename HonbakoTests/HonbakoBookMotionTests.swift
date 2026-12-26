@testable import Honbako
import Testing
import UIKit
import simd

struct HonbakoBookMotionTests {
    @Test("The reported transition duration is the book spring's own settling time")
    func truthfulDuration() {
        let opening = HonbakoMotion.Book.settleDuration(closing: false)
        let closing = HonbakoMotion.Book.settleDuration(closing: true)
        #expect(abs(opening - 0.539) < 0.01)
        #expect(abs(closing * HonbakoMotion.Book.closingRate - opening) < 0.0001)
        let rest = HonbakoBookMotion.spring(from: 1, to: 0, velocity: 0, time: opening)
        #expect(abs(Double(rest) - HonbakoMotion.Book.restThreshold) < 0.0002)
    }

    @Test("A followed slot keeps its velocity through a retarget and lands exactly")
    func followRetargets() {
        var value: CGFloat = 0
        var velocity: CGFloat = 0
        for _ in 0..<6 { HonbakoBookMotion.follow(&value, velocity: &velocity, toward: 100, time: 1.0 / 60) }
        #expect(value > 0 && value < 100)
        #expect(velocity > 0)
        let before = value
        HonbakoBookMotion.follow(&value, velocity: &velocity, toward: 40, time: 1.0 / 60)
        #expect(value > before, "A new target bends the path instead of reversing it in one frame")
        for _ in 0..<120 { HonbakoBookMotion.follow(&value, velocity: &velocity, toward: 40, time: 1.0 / 60) }
        #expect(abs(value - 40) < 0.01)
    }

    @Test("Pinch contraction progressively closes the book and expansion retraces the same path")
    func pinchIntent() {
        #expect(HonbakoBookMotion.pinchProgress(scale: 1.2) == 0)
        #expect(HonbakoBookMotion.pinchProgress(scale: 1) == 0)
        #expect(abs(HonbakoBookMotion.pinchProgress(scale: 0.775) - 0.5) < 0.000001)
        #expect(abs(HonbakoBookMotion.pinchProgress(scale: 0.55) - 1) < 0.000001)
        #expect(HonbakoBookMotion.pinchProgress(scale: 0.2) == 1)
        #expect(!HonbakoBookMotion.completes(swipe: HonbakoBookMotion.pinchProgress(scale: 0.92), velocity: 0))
        #expect(HonbakoBookMotion.completes(swipe: HonbakoBookMotion.pinchProgress(scale: 0.68), velocity: 0))
        #expect(HonbakoBookMotion.pinchVelocity(-0.45) == 1)
        #expect(HonbakoBookMotion.pinchVelocity(0.45) == -1)
    }

    @Test("Book closing starts moving immediately and predicts pinch completion")
    func swipeIntent() {
        #expect(HonbakoBookMotion.closeProgress(0.08) == 0.08)
        #expect(abs(HonbakoBookMotion.closeProgress(0.55) - 0.55) < 0.001)
        #expect(HonbakoBookMotion.closeProgress(2) == 1)
        #expect(!HonbakoBookMotion.completes(swipe: 0.25, velocity: 0))
        #expect(HonbakoBookMotion.completes(swipe: 0.25, velocity: 1.5))
        #expect(!HonbakoBookMotion.completes(swipe: 0.6, velocity: -1))
    }

    @Test("Compact back swipes remain short while a nudge or reversal cancels")
    func shortCompactBackSwipe() {
        for width: CGFloat in [320, 450, 1024] {
            #expect(HonbakoBookMotion.completesBackSwipe(travel: 56, velocity: 0, width: width, regularWidth: false))
            #expect(HonbakoBookMotion.completesBackSwipe(travel: 24, velocity: 500, width: width, regularWidth: false))
            #expect(!HonbakoBookMotion.completesBackSwipe(travel: 8, velocity: 1000, width: width, regularWidth: false))
            #expect(!HonbakoBookMotion.completesBackSwipe(travel: 82, velocity: -200, width: width, regularWidth: false))
            #expect(!HonbakoBookMotion.completesBackSwipe(travel: 20, velocity: 0, width: width, regularWidth: false))
        }
    }

    @Test("Regular-width readers require more deliberate travel, with velocity and reversal still respected")
    func regularBackSwipe() {
        for width: CGFloat in [760, 1024, 1366] {
            #expect(!HonbakoBookMotion.completesBackSwipe(travel: 60, velocity: 0, width: width, regularWidth: true))
            #expect(HonbakoBookMotion.completesBackSwipe(travel: 180, velocity: 0, width: width, regularWidth: true))
            #expect(HonbakoBookMotion.completesBackSwipe(travel: 60, velocity: 1000, width: width, regularWidth: true))
            #expect(!HonbakoBookMotion.completesBackSwipe(travel: 12, velocity: 3000, width: width, regularWidth: true))
            #expect(!HonbakoBookMotion.completesBackSwipe(travel: 180, velocity: -200, width: width, regularWidth: true))
        }
    }

    @Test("Size class changes return travel even at the same width")
    func backSwipeLayoutPolicy() {
        #expect(HonbakoBookMotion.backSwipeDistance(width: 1024, regularWidth: false) == 160)
        #expect(HonbakoBookMotion.backSwipeDistance(width: 450, regularWidth: true) == 240)
        #expect(HonbakoBookMotion.backSwipeDistance(width: 1366, regularWidth: true) == 420)
        let compact = HonbakoBookMotion.backSwipeProgress(travel: 56, width: 1024, regularWidth: false)
        let regular = HonbakoBookMotion.backSwipeProgress(travel: 56, width: 1024, regularWidth: true)
        #expect(compact >= 0.35)
        #expect(regular < 0.16)
        for regularWidth in [false, true] {
            let distance = HonbakoBookMotion.backSwipeDistance(width: 1024, regularWidth: regularWidth)
            #expect(HonbakoBookMotion.backSwipeProgress(travel: distance, width: 1024, regularWidth: regularWidth) == 1)
            #expect(HonbakoBookMotion.backSwipeProgress(travel: -20, width: 1024, regularWidth: regularWidth) == 0)
        }
    }

    @Test("The same critically damped spring opens, closes, and cancels without overshooting")
    func reversibleSpring() {
        for from: CGFloat in [0, 0.3, 1] {
            for to: CGFloat in [0, 1] {
                #expect(abs(HonbakoBookMotion.spring(from: from, to: to, velocity: 4, time: 0) - from) < 0.000001)
                let end = HonbakoBookMotion.spring(from: from, to: to, velocity: 0, time: 0.7)
                #expect(abs(end - to) < 0.001)
                let middle = HonbakoBookMotion.spring(from: from, to: to, velocity: 0, time: 0.2)
                #expect(middle >= min(from, to) && middle <= max(from, to))
            }
        }
    }

    @Test("Camera magnification interpolates geometrically and keeps measured endpoints")
    func cameraScale() {
        #expect(HonbakoBookMotion.pointsPerUnit(sourceHeight: 200, destinationHeight: 800, progress: 0) == 200)
        #expect(HonbakoBookMotion.pointsPerUnit(sourceHeight: 200, destinationHeight: 800, progress: 0.5) == 400)
        #expect(HonbakoBookMotion.pointsPerUnit(sourceHeight: 200, destinationHeight: 800, progress: 1) == 800)
    }

    @Test("The front cover travels toward the reader and opens to the left")
    func coverOpensLeft() {
        let outerEdge = SIMD3<Float>(1, 0, 0)
        let halfway = simd_act(simd_quatf(angle: HonbakoBookMotion.coverAngle(progress: 0.5), axis: [0, 1, 0]), outerEdge)
        #expect(abs(halfway.x) < 0.001)
        #expect(halfway.z > 0.99)
        let open = simd_act(simd_quatf(angle: HonbakoBookMotion.coverAngle(progress: 1), axis: [0, 1, 0]), outerEdge)
        #expect(open.x < -0.99)
        #expect(abs(open.z) < 0.001)
    }

    @Test("A left-bound cover starts on the right leaf and the open book matches its native viewport")
    func leftBoundGeometry() {
        let source = CGRect(x: 230, y: 170, width: 204, height: 300)
        for destination in [CGRect(x: 0, y: 0, width: 1000, height: 700), CGRect(x: 0, y: 0, width: 450, height: 700)] {
            for paired in [false, true] {
                let closed = HonbakoBookMotion.paperFrame(source: source, destination: destination, paired: paired, progress: 0)
                let rightLeaf = paired ? CGRect(x: closed.midX, y: closed.minY, width: closed.width / 2, height: closed.height) : closed
                #expect(abs(rightLeaf.minX - source.minX) < 0.001)
                #expect(abs(rightLeaf.width - source.width) < 0.001)
                #expect(abs(rightLeaf.minY - source.minY) < 0.001)
                #expect(abs(rightLeaf.height - source.height) < 0.001)
                let open = HonbakoBookMotion.paperFrame(source: source, destination: destination, paired: paired, progress: 1)
                #expect(abs(open.minX - destination.minX) < 0.001)
                #expect(abs(open.minY - destination.minY) < 0.001)
                #expect(abs(open.width - destination.width) < 0.001)
                #expect(abs(open.height - destination.height) < 0.001)
            }
        }
    }

    @Test("A right-bound cover opens on the opposite hinge and lands on the original spread")
    @MainActor
    func rightBoundGeometry() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 150, y: 180, width: 120, height: 180)
        let closed = HonbakoBookMotion.paperFrame(source: source, destination: viewport, paired: true,
                                                rightToLeft: true, progress: 0)
        #expect(HonbakoBookMotion.stationaryLeaf(in: closed, paired: true, rightToLeft: true) == source)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 120)).image { _ in }
        let flat = try HonbakoBookStageView(frame: viewport, cover: image, spread: image, paired: true, rightToLeft: true)
        let thick = HonbakoThickBookStageView(frame: viewport, cover: image, spread: image, paired: true, rightToLeft: true)
        for stage: any HonbakoBookOpeningStage in [flat, thick] {
            #expect(stage.draw(progress: 0.5, source: source, paperFrame: viewport, deltaTime: 0))
            #expect(stage.containsBook(at: CGPoint(x: 100, y: 300)))
            #expect(!stage.containsBook(at: CGPoint(x: 800, y: 300)))
            #expect(stage.draw(progress: 1, source: source, deltaTime: 0))
            #expect(stage.containsBook(at: CGPoint(x: 800, y: 300)))
        }
        let stationary = try #require(flat.layer.sublayers?.first)
        #expect(stationary.frame == CGRect(x: 0, y: 0, width: 450, height: 600))
        #expect(stationary.contentsRect == CGRect(x: 0, y: 0, width: 0.5, height: 1))
    }
}
