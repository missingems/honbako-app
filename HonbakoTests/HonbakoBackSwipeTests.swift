import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import Honbako

struct HonbakoBackSwipeTests {
    private typealias Step = HonbakoBackSwipe.Step

    private struct Hand {
        var swipe = HonbakoBackSwipe()
        var time = 100.0
        var steps: [Step] = []
        var turns: [Double] { steps.compactMap { if case .ended(let travel, _) = $0 { travel } else { nil } } }

        mutating func move(_ ways: [Int: (from: CGPoint, to: CGPoint)], over seconds: Double) {
            let frames = max(1, Int(seconds * 60))
            for frame in 0...frames {
                let part = CGFloat(frame) / CGFloat(frames)
                for (finger, way) in ways.sorted(by: { $0.key < $1.key }) {
                    let point = CGPoint(x: way.from.x + (way.to.x - way.from.x) * part, y: way.from.y + (way.to.y - way.from.y) * part)
                    if let step = swipe.touch(finger, at: point, time: time) { steps.append(step) }
                }
                time += 1.0 / 60
            }
        }

        mutating func lift(_ finger: Int, isCancelled: Bool = false) {
            if let step = swipe.lift(finger, time: time, isCancelled: isCancelled) { steps.append(step) }
        }
    }

    private static func p(_ x: CGFloat, _ y: CGFloat = 0) -> CGPoint { CGPoint(x: x, y: y) }

    @Test("A swipe takes the page along the way it goes, and turns it once", arguments: [-1.0, 1.0])
    func swipes(side: Double) {
        var hand = Hand()
        hand.move([1: (Self.p(0), Self.p(150 * side))], over: 0.25)
        #expect(hand.swipe.isSwiping)
        hand.lift(1)
        guard case .began(let speed)? = hand.steps.first else { Issue.record("It never began"); return }
        #expect(speed * side > 0)
        #expect(hand.turns.count == 1 && hand.turns[0] * side > 0.5)
    }

    @Test("Fingers that rest, creep or tremble while another swipes are left alone")
    func resting() {
        var hand = Hand()
        hand.move([1: (Self.p(0, 0), Self.p(4, 2)), 2: (Self.p(10, 80), Self.p(10, 80)), 3: (Self.p(5, 160), Self.p(60, 170))], over: 2)
        #expect(hand.steps.isEmpty)
        hand.move([1: (Self.p(4, 2), Self.p(9, 0)), 2: (Self.p(10, 80), Self.p(6, 82)), 4: (Self.p(100, 40), Self.p(-60, 50))], over: 0.25)
        hand.lift(4)
        #expect(hand.turns.count == 1 && hand.turns[0] < 0)
        hand.move([2: (Self.p(6, 82), Self.p(6, 82))], over: 1)
        hand.move([2: (Self.p(6, 82), Self.p(150, 90))], over: 0.25)
        hand.lift(2)
        #expect(hand.turns.count == 2 && hand.turns[1] > 0)
    }

    @Test("A hand that takes the book anew, slides up or only starts turns nothing")
    func grip() {
        var hand = Hand()
        hand.move([1: (Self.p(0, 0), Self.p(90, 5)), 2: (Self.p(0, 80), Self.p(85, 80)), 3: (Self.p(0, 160), Self.p(95, 150))], over: 0.3)
        for finger in 1...3 { hand.lift(finger) }
        #expect(hand.steps.isEmpty)
        hand.move([4: (Self.p(0, 0), Self.p(40, 200))], over: 0.3)
        hand.lift(4)
        #expect(hand.steps.isEmpty)
        hand.move([5: (Self.p(0), Self.p(20))], over: 0.1)
        hand.lift(5)
        #expect(hand.steps.isEmpty)
    }

    @Test("A page held on the back can be put back, and falls back when iOS takes the finger")
    func back() {
        var hand = Hand()
        hand.move([1: (Self.p(0), Self.p(150))], over: 0.3)
        hand.move([1: (Self.p(150), Self.p(40))], over: 0.5)
        hand.lift(1)
        #expect(hand.steps.last == .cancelled && hand.turns.isEmpty)
        hand.time += 1
        hand.move([2: (Self.p(0), Self.p(150))], over: 0.3)
        hand.lift(2, isCancelled: true)
        #expect(hand.steps.last == .cancelled && hand.turns.isEmpty)
    }

    @Test("Two fingers that swipe together turn one page")
    func together() {
        var hand = Hand()
        hand.move([1: (Self.p(0), Self.p(150)), 2: (Self.p(0, 60), Self.p(145, 60))], over: 0.25)
        hand.lift(1)
        hand.move([2: (Self.p(145, 60), Self.p(190, 60))], over: 0.1)
        hand.lift(2)
        #expect(hand.turns.count == 1)
    }

    @Test("A page goes against the finger behind it, however the book is held")
    @MainActor
    func sides() {
        #expect(HonbakoBackSwipes.place(Self.p(10, 3), readerIn: .landscapeRight) == Self.p(10, 3))
        #expect(HonbakoBackSwipes.place(Self.p(10, 3), readerIn: .landscapeLeft) == Self.p(-10, -3))
        #expect(HonbakoBackSwipes.place(Self.p(0, 10), readerIn: .portrait) == Self.p(10, 0))
        #expect(HonbakoBackSwipes.place(Self.p(0, 10), readerIn: .portraitUpsideDown) == Self.p(-10, 0))
        let bounds = CGRect(x: 0, y: 0, width: 678, height: 466)
        let upright = HonbakoBackSwipeView.upright(CGPoint(x: bounds.midX, y: bounds.midY + 10), in: bounds, turned: .pi / 2)
        #expect(abs(upright.x - 10) < 0.001 && abs(upright.y) < 0.001)
    }

    @Test("What it does is offered once, over a book that lies still with its cover showing")
    @MainActor
    func offer() throws {
        let name = "HonbakoBackSwipeOffer." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let due = HonbakoBackSwipeOffer(isOffered: true, showsCover: true, isQuiet: true)
        #expect(due.isDue(defaults))
        #expect(!HonbakoBackSwipeOffer(isOffered: false, showsCover: true, isQuiet: true).isDue(defaults))
        #expect(!HonbakoBackSwipeOffer(isOffered: true, showsCover: false, isQuiet: true).isDue(defaults))
        #expect(!HonbakoBackSwipeOffer(isOffered: true, showsCover: true, isQuiet: false).isDue(defaults))
        defaults.set(true, forKey: HonbakoBackSwipes.setting)
        #expect(!due.isDue(defaults), "Already on")
        defaults.set(false, forKey: HonbakoBackSwipes.setting)
        defaults.set(true, forKey: HonbakoBackSwipeOffer.made)
        #expect(!due.isDue(defaults), "Shown before")
    }

    @Test("Turning it on from the offer tells the cover, which listens from then on")
    @MainActor
    func turnedOn() async {
        let kept = UserDefaults.standard.object(forKey: HonbakoBackSwipes.setting)
        defer { UserDefaults.standard.set(kept, forKey: HonbakoBackSwipes.setting) }
        UserDefaults.standard.set(false, forKey: HonbakoBackSwipes.setting)
        await confirmation { told in
            let line = NotificationCenter.default.addObserver(forName: .init(HonbakoBackSwipes.setting), object: nil, queue: nil) { _ in told() }
            HonbakoBackSwipes.turnOn()
            NotificationCenter.default.removeObserver(line)
        }
        #expect(HonbakoBackSwipes.isOn)
    }

    @Test("The picture shows what the app does: the next page comes, and the finger goes the way that brings it", arguments: [true, false])
    @MainActor
    func picture(readsRightToLeft: Bool) {
        let start = HonbakoBackSwipeMotion(at: 0.15, readsRightToLeft: readsRightToLeft)
        let end = HonbakoBackSwipeMotion(at: 0.74, readsRightToLeft: readsRightToLeft)
        let finger = end.finger - start.finger
        let page = HonbakoBackSwipes.place(CGPoint(x: finger, y: 0), readerIn: .landscapeRight).x
        #expect((page > 0) == readsRightToLeft && (end.leaf > start.leaf) == readsRightToLeft)
        #expect(abs(HonbakoBackSwipeMotion(at: 0.9999, readsRightToLeft: readsRightToLeft).finger - HonbakoBackSwipeMotion(at: 0, readsRightToLeft: readsRightToLeft).finger) < 0.01)
    }
}
