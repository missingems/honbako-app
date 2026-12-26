@testable import Honbako
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPageCurlDynamicsTests {
    private let leaf = CGSize(width: 475.5, height: 669)

    private func paper(gripY: CGFloat, pull: CGFloat = 0, tilt: CGFloat? = nil, tightness: CGFloat = 1) -> HonbakoPageCurlDeformation {
        var paper = HonbakoPageCurlDeformation(size: leaf, grip: CGPoint(x: leaf.width * 0.9, y: leaf.height * gripY),
                                               verticalBend: leaf.height * pull)
        paper.tilt = tilt
        paper.tightness = tightness
        return paper
    }

    @Test("Top, middle and bottom grips never stretch the paper, however the fold is aimed or tightened")
    func inextensibleForEveryGrip() {
        for gripY: CGFloat in [0, 0.04, 0.3, 0.5, 0.7, 0.96, 1] {
            for pull: CGFloat in [-0.3, 0, 0.3] {
                for tightness: CGFloat in [0.5, 1, 1.42, 1.7] {
                    for lag: CGFloat in [-0.4, 0, 0.4] {
                        var surface = paper(gripY: gripY, pull: pull, tightness: tightness)
                        surface.tilt = surface.targetTilt + lag
                        for p: CGFloat in [0.01, 0.1, 0.3, 0.5, 0.7, 0.9, 0.99] {
                            for u: CGFloat in [0.05, 0.5, 1] {
                                for v: CGFloat in [0, 0.5, 1] {
                                    let x = leaf.width * u, y = leaf.height * v, step: CGFloat = 0.01
                                    func point(_ x: CGFloat, _ y: CGFloat) -> [CGFloat] {
                                        let value = surface.vertex(x: x, y: y, progress: p)
                                        return [value.paper.x, value.y, value.paper.elevation]
                                    }
                                    let a = point(x, y), b = point(x + step, y), c = point(x, y + step)
                                    let dx = zip(b, a).map { ($0 - $1) / step }, dy = zip(c, a).map { ($0 - $1) / step }
                                    #expect(abs(dx.reduce(0) { $0 + $1 * $1 } - 1) < 0.0005)
                                    #expect(abs(dy.reduce(0) { $0 + $1 * $1 } - 1) < 0.0005)
                                    #expect(abs(zip(dx, dy).reduce(0) { $0 + $1.0 * $1.1 }) < 0.0005)
                                    #expect(a[2] >= -0.0001)
                                }
                            }
                            let bound = surface.vertex(x: 0, y: leaf.height * 0.3, progress: p)
                            #expect(bound.paper.x == 0 && bound.paper.elevation == 0 && bound.y == leaf.height * 0.3)
                        }
                        for v: CGFloat in [0, 0.4, 1] {
                            let flat = surface.vertex(x: leaf.width, y: leaf.height * v, progress: 0)
                            let turned = surface.vertex(x: leaf.width, y: leaf.height * v, progress: 1)
                            #expect(flat.paper.x == leaf.width && flat.paper.elevation == 0 && flat.y == leaf.height * v)
                            #expect(turned.paper.x == -leaf.width && turned.paper.elevation == 0 && turned.y == leaf.height * v)
                        }
                    }
                }
            }
        }
    }

    @Test("A corner peels diagonally from that corner while the middle of the edge rolls straight")
    func gripAimsTheFold() {
        for p: CGFloat in [0.2, 0.35, 0.5, 0.65] {
            func corners(_ surface: HonbakoPageCurlDeformation) -> (top: HonbakoPageCurlDeformation.Vertex, bottom: HonbakoPageCurlDeformation.Vertex) {
                (surface.vertex(x: leaf.width, y: 0, progress: p), surface.vertex(x: leaf.width, y: leaf.height, progress: p))
            }
            let top = corners(paper(gripY: 0.04)), middle = corners(paper(gripY: 0.5)), bottom = corners(paper(gripY: 0.96))
            #expect(abs(middle.top.paper.x - middle.bottom.paper.x) < 0.001)
            #expect(middle.top.y == 0 && middle.bottom.y == leaf.height)
            #expect(top.bottom.paper.x - top.top.paper.x > leaf.width * 0.12)
            #expect(top.top.paper.angle - top.bottom.paper.angle > 0.35)
            #expect(top.top.y > 2)
            #expect(bottom.top.paper.x - bottom.bottom.paper.x > leaf.width * 0.12)
            #expect(bottom.bottom.y < leaf.height - 2)
            #expect(abs(top.top.paper.x - bottom.bottom.paper.x) < 0.001)
            #expect(abs(top.top.y - (leaf.height - bottom.bottom.y)) < 0.001)
        }
    }

    @Test("Dragging up or down re-aims the fold continuously, with no step through the middle of the edge")
    func verticalPullReaimsWithoutAStep() {
        var previous: CGFloat = -.infinity
        for step in -50...50 {
            let aim = paper(gripY: 0.5, pull: CGFloat(step) / 100).targetTilt
            #expect(aim >= previous)
            previous = aim
        }
        #expect(paper(gripY: 0.5, pull: 0.2).targetTilt > 0.25)
        #expect(paper(gripY: 0.5, pull: -0.2).targetTilt < -0.25)
        for p: CGFloat in [0.15, 0.5, 0.85] {
            for (u, v) in [(CGFloat(1), CGFloat(0)), (1, 1), (0.6, 0.4)] {
                var last: HonbakoPageCurlDeformation.Vertex?
                for step in -300...300 {
                    let now = paper(gripY: 0.5, tilt: CGFloat(step) / 3000).vertex(x: leaf.width * u, y: leaf.height * v, progress: p)
                    if let last {
                        #expect(abs(now.paper.x - last.paper.x) < 0.5 && abs(now.y - last.y) < 0.5
                            && abs(now.paper.elevation - last.paper.elevation) < 0.5)
                    }
                    last = now
                }
            }
        }
    }

    @Test("The held point follows the finger for every aim and tightness, and its inverse agrees")
    func heldPointTracksEveryShape() {
        for gripY: CGFloat in [0.04, 0.5, 0.96] {
            for tightness: CGFloat in [0.5, 1, 1.7] {
                for lag: CGFloat in [-0.3, 0, 0.3] {
                    var surface = paper(gripY: gripY, tightness: tightness)
                    surface.tilt = surface.targetTilt + lag
                    var previous: CGFloat = 0
                    for fraction in stride(from: CGFloat(0.02), through: 0.98, by: 0.04) {
                        let translation = -2 * surface.grip.x * fraction
                        let p = surface.progress(horizontalTranslation: translation)
                        #expect(p >= previous)
                        previous = p
                        #expect(abs(surface.horizontalTranslation(progress: p) - translation) < 0.02)
                    }
                }
            }
        }
    }

    @Test("A spring lands on the same curve at 60 and 120 Hz and comes to rest on its target")
    func springIsExact() {
        for damping: CGFloat in [0.82, 1] {
            var slow = HonbakoPaperSpring(value: 0, velocity: 3), fast = slow
            var peak: CGFloat = 0
            for frame in 0..<120 {
                fast.advance(toward: 1, by: 1.0 / 120, frequency: 21, damping: damping)
                if frame % 2 == 1 {
                    slow.advance(toward: 1, by: 1.0 / 60, frequency: 21, damping: damping)
                    #expect(abs(slow.value - fast.value) < 0.000001)
                }
                peak = max(peak, fast.value)
            }
            #expect(abs(fast.value - 1) < 0.001 && abs(fast.velocity) < 0.01)
            #expect(peak < 1.08)
        }
        var still = HonbakoPaperSpring(value: 1)
        still.advance(toward: 1, by: 1.0 / 60, frequency: 18, damping: 1)
        #expect(still.value == 1 && still.velocity == 0)
    }

    @Test("The roll tightens with the speed of the turn and relaxes while the page is held")
    func rollFollowsSpeed() {
        var dynamics = HonbakoPageCurlDynamics(tilt: 0.9)
        var progress: CGFloat = 0
        for _ in 0..<24 {
            progress += 1.0 / 30
            dynamics.advance(targetTilt: 0.9, progress: progress, by: 1.0 / 120)
        }
        let moving = dynamics.tightness.value
        #expect(moving > 1.15 && moving <= HonbakoPageCurlDeformation.tightnessRange.upperBound)
        #expect(dynamics.tilt.value == 0.9)
        for _ in 0..<120 { dynamics.advance(targetTilt: -0.4, progress: progress, by: 1.0 / 120) }
        #expect(abs(dynamics.tightness.value - 1) < 0.01)
        #expect(abs(dynamics.tilt.value + 0.4) < 0.01)
        #expect(abs(dynamics.rate) < 0.001)
    }

    @Test("A released leaf leaves at the finger's speed and lands on its target without passing it")
    func releaseCarriesMomentum() {
        for (from, to) in [(CGFloat(0.05), CGFloat(1)), (0.3, 1), (0.6, 1), (0.95, 1), (0.4, 0), (0.08, 0), (0.9, 0)] {
            let remaining = abs(to - from), direction: CGFloat = to > from ? 1 : -1
            for speed: CGFloat in [-3, -0.5, 0, 0.2, 1, 2.5, 5, 9, 30] {
                let base = HonbakoPageTurnIntent.releaseDuration(remaining: remaining, velocity: speed * 900)
                let settle = HonbakoPageTurnSettle(from: from, to: to, velocity: speed * direction, duration: base)
                #expect(settle.duration <= base && settle.duration <= 0.36)
                #expect(settle.duration >= min(base, HonbakoPageTurnSettle.minimumDuration))
                #expect(settle.progress(at: 0) == from)
                #expect(settle.progress(at: settle.duration) == to && settle.isFinished(at: settle.duration))
                #expect(abs(settle.velocity(at: settle.duration - 0.000001)) < 0.001)
                let leaving = settle.velocity(at: 0) * direction
                if speed >= 0 { #expect(leaving >= min(speed, 2.9 * remaining / CGFloat(settle.duration)) - 0.0001) }
                if speed >= 0, speed * CGFloat(settle.duration) <= 3 * remaining { #expect(abs(leaving - speed) < 0.0001) }
                var previous = from
                for frame in 0...240 {
                    let now = settle.progress(at: settle.duration * Double(frame) / 240)
                    #expect(now >= 0 && now <= 1)
                    if speed >= 0 {
                        #expect((now - previous) * direction >= -0.0000001)
                        #expect((to - now) * direction >= -0.0000001)
                    }
                    previous = now
                }
            }
        }
        let eased = HonbakoPageTurnSettle(from: 0, to: 1, velocity: 0, duration: 0.4)
        for time in stride(from: 0.0, through: 0.4, by: 0.05) {
            #expect(abs(Double(eased.progress(at: time)) - HonbakoPageCurlJourneyTimeline.easedProgress(time / 0.4)) < 0.000001)
        }
    }

    @Test("A leaf caught while it moves continues from exactly where it was")
    func catchKeepsProgress() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 475, height: 669)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 475, height: 669))
        }
        for rightToLeft in [true, false] {
            let direction: CGFloat = rightToLeft ? -1 : 1
            let turn = HonbakoPageCurlView(frame: CGRect(x: 0, y: 0, width: 951, height: 669),
                oldImages: [image, image], newImages: [image, image], rightToLeft: rightToLeft)
            for startY: CGFloat in [30, 334, 640] {
                turn.beginDragging(at: CGPoint(x: rightToLeft ? 920 : 31, y: startY))
                let released = turn.drag(translation: CGPoint(x: direction * 180, y: 40))
                #expect(released > 0.05 && released < 0.6)
                for frame in 1...12 { turn.advance(by: 1.0 / 120, progress: released + CGFloat(frame) * 0.02) }
                for caught: CGFloat in [0.12, 0.47, 0.83] {
                    let touch = CGPoint(x: direction * 7, y: -3)
                    turn.catchDragging(translation: touch, progress: caught)
                    #expect(abs(turn.resolveDrag() - caught) < 0.0005)
                    #expect(abs(turn.drag(translation: touch) - caught) < 0.0005)
                    #expect(turn.drag(translation: CGPoint(x: touch.x + direction * 40, y: touch.y)) > caught)
                    #expect(turn.drag(translation: CGPoint(x: touch.x - direction * 40, y: touch.y)) < caught)
                    #expect(turn.progressRate(at: caught, velocity: 900) > 0)
                }
            }
        }
    }

    @Test("A second turn asked for while a leaf is landing follows it at once instead of being dropped")
    func chainedTurnsAreNotDropped() async throws {
        func page(_ colour: UIColor) -> UIViewController {
            let controller = UIViewController()
            controller.view.backgroundColor = colour
            return controller
        }
        let pager = HonbakoPageCurlViewController(readingMode: .ltr)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 951, height: 669))
        window.rootViewController = pager
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        let pages = [page(.white), page(.systemGray6), page(.systemGray4)]
        pager.setViewControllers([pages[0]], direction: .forward, animated: false)
        #expect(!pager.finishSettlingTurnEarly())
        var results: [Bool] = []
        pager.setViewControllers([pages[1]], direction: .forward, animated: true) { results.append($0) }
        #expect(pager.isTurning && results.isEmpty)
        pager.setViewControllers([pages[2]], direction: .forward, animated: true) { results.append($0) }
        #expect(results == [true])
        #expect(pager.isTurning)
        #expect(pages[0].parent == nil)
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while pager.isTurning, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(results == [true, true])
        #expect(pager.viewControllers?.first === pages[2])
        #expect(pages[1].parent == nil && pages[2].parent === pager)
        try await Task.sleep(for: .milliseconds(250))
        #expect(pager.view.subviews.flatMap(\.subviews).allSatisfy { !($0 is HonbakoPageCurlView) })
        pager.setViewControllers([pages[1]], direction: .reverse, animated: true) { results.append($0) }
        pager.cancelCurrentTurn()
        #expect(results == [true, true, false])
        #expect(!pager.finishSettlingTurnEarly())
        #expect(pager.viewControllers?.first === pages[2])
    }
}
