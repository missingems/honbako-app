import Foundation
@testable import Honbako
import Testing

@Suite("Watch: from a finger to a page")
struct HonbakoWatchDragTests {
    private func kinds(_ messages: [HonbakoWatchMessage]) -> [HonbakoWatchMessage.Kind] {
        messages.map(\.kind).reduce(into: []) { if $0.last != $1 || $1 != .moved { $0.append($1) } }
    }

    private func swipe(_ drag: inout HonbakoWatchDrag, to travel: Double, over duration: Double, from start: Double = 100) -> [HonbakoWatchMessage] {
        let steps = Int(duration * 60)
        return (0...steps).flatMap { drag.slide(to: travel * Double($0) / Double(steps), at: start + duration * Double($0) / Double(steps)) }
    }

    @Test("A page goes with the finger, each way, and is let go where and as fast as the finger was", arguments: [-1.0, 1.0])
    func slides(side: Double) throws {
        var drag = HonbakoWatchDrag(firstDrag: 7)
        var said = swipe(&drag, to: 0.6 * side, over: 0.3)
        #expect(drag.isTurning)
        said += drag.lift(at: 100.3)
        #expect(kinds(said) == [.began, .moved, .ended])
        #expect(said.allSatisfy { $0.drag == 8 && $0.travel * side >= 0 })
        #expect(zip(said, said.dropFirst()).allSatisfy { $0.order < $1.order })
        let first = try #require(said.first), last = try #require(said.last)
        #expect(first.speed * side > 0)
        #expect(abs(last.travel - (0.6 - HonbakoWatchDrag.slack) * side) < 0.001 && abs(last.speed - 2 * side) < 0.3)
        #expect(said.count < 12)
        #expect(!drag.isHeld && drag.lift(at: 100.4).isEmpty)
    }

    @Test("A tap is the next page; a finger that stays, or goes up or down, is not a tap")
    func taps() {
        var drag = HonbakoWatchDrag()
        #expect(drag.slide(to: 0, at: 1).isEmpty && drag.slide(to: 0.03, at: 1.1).isEmpty)
        #expect(kinds(drag.lift(at: 1.15)) == [.next])
        #expect(drag.lift(at: 1.2).isEmpty, "Once")
        _ = drag.slide(to: 0, at: 2)
        #expect(drag.lift(at: 3).isEmpty)
        _ = drag.slide(to: 0, at: 4)
        _ = drag.slide(to: 0, strays: true, at: 4.1)
        _ = drag.slide(to: 0, at: 4.15)
        #expect(drag.lift(at: 4.2).isEmpty)
        #expect(drag.slide(to: 0, at: 5).isEmpty)
        #expect(drag.stop(at: 5.1).isEmpty && drag.lift(at: 5.2).isEmpty, "A touch taken away is no tap")
    }

    @Test("A finger that lies still goes on being heard of, and stops dead when lifted")
    func rests() {
        var drag = HonbakoWatchDrag()
        _ = swipe(&drag, to: -0.5, over: 0.3)
        var said: [HonbakoWatchMessage] = []
        for step in 1...20 { said += drag.rest(at: 100.3 + 0.2 * Double(step)) }
        #expect(said.count >= 19 && said.allSatisfy { $0.kind == .moved })
        #expect(drag.lift(at: 104.4).first?.speed == 0)
        #expect(drag.rest(at: 105).isEmpty)
    }

    @Test("The watch looking away lets the page fall back, and each button is a turn of its own")
    func stopsAndPresses() {
        var drag = HonbakoWatchDrag()
        _ = swipe(&drag, to: 0.5, over: 0.3)
        #expect(kinds(drag.stop(at: 101)) == [.cancelled])
        #expect(drag.stop(at: 101).isEmpty)
        let presses = [drag.turn(.left), drag.turn(.right), drag.turn(.left)]
        #expect(kinds(presses) == [.left, .right, .left] && Set(presses.map(\.drag)).count == 3)
    }
}

@Suite("Watch: messages and their arrival")
struct HonbakoWatchFollowerTests {
    private func message(_ kind: HonbakoWatchMessage.Kind, _ order: UInt32, travel: Double = 0, speed: Double = 0,
                         drag: UInt32 = 5) -> HonbakoWatchMessage {
        .init(kind: kind, drag: drag, order: order, travel: travel, speed: speed)
    }

    @Test("A message survives the way over, and anything else is refused")
    func wire() throws {
        let sent = HonbakoWatchMessage(kind: .moved, drag: 4_000_000_000, order: 77, travel: -0.5, speed: 1.25)
        #expect(sent.data.count == 18)
        #expect(HonbakoWatchMessage(data: sent.data) == sent)
        #expect(HonbakoWatchMessage(data: (Data([0]) + sent.data).dropFirst()) == sent)
        #expect(HonbakoWatchMessage(data: Data()) == nil)
        #expect(HonbakoWatchMessage(data: sent.data.dropLast()) == nil)
        for (index, value) in [(0, UInt8(9)), (1, 0), (1, 9)] {
            var changed = sent.data
            changed[index] = value
            #expect(HonbakoWatchMessage(data: changed) == nil)
        }
        #expect(HonbakoWatchMessage(data: message(.moved, 1, travel: .nan).data) == nil)
        #expect(HonbakoWatchMessage(data: message(.moved, 1, travel: 50).data)?.travel == 2)
        let place = HonbakoWatchPlace(page: 12, pages: 40, nextIsLeft: true)
        #expect(HonbakoWatchPlace(values: place.values) == place)
        for place in [HonbakoWatchPlace.off, .away, .closed] { #expect(HonbakoWatchPlace(values: place.values) == place) }
        #expect(HonbakoWatchPlace(values: [:]) == nil, "Nothing heard is not a closed book")
    }

    @Test("A watch with no page to turn says which part is missing, each in its own words")
    func waiting() {
        let open = HonbakoWatchPlace(page: 3, pages: 9)
        #expect(HonbakoWatchWait.reason(place: open, isReachable: true) == nil)
        #expect(HonbakoWatchWait.reason(place: open, isReachable: nil) == .looking)
        #expect(HonbakoWatchWait.reason(place: open, isReachable: false) == .outOfReach)
        #expect(HonbakoWatchWait.reason(place: nil, isReachable: true) == .unheard)
        #expect(HonbakoWatchWait.reason(place: .off, isReachable: true) == .off)
        #expect(HonbakoWatchWait.reason(place: .closed, isReachable: true) == .noBook)
        #expect(HonbakoWatchWait.reason(place: .away, isReachable: true) == .away)
        var other = open
        other.version += 1
        #expect(HonbakoWatchWait.reason(place: other, isReachable: true) == .otherVersion)
        #expect(HonbakoWatchPlace(values: ["state": "open"])?.version == 0, "An older iPhone says none")
        let words = [HonbakoWatchWait.looking, .outOfReach, .unheard, .off, .noBook, .away, .otherVersion].map { $0.words(app: "Watch Test") }
        #expect(Set(words).count == words.count)
        #expect(words[2].contains("Watch Test") && words[4].contains("Watch Test"))
    }

    @Test("A page that fell back in a silence still turns when the watch says how the finger let go, once")
    func silenceThenEnd() {
        var follower = HonbakoWatchFollower()
        #expect(follower.take(message(.began, 1, travel: -0.1, speed: -1), at: 0) == .began(travel: -0.1, speed: -1))
        #expect(follower.advance(by: 0.016, at: 1) == .cancelled)
        #expect(follower.take(message(.moved, 2, travel: -0.6), at: 1.1) == nil)
        #expect(follower.take(message(.ended, 3, travel: -0.9, speed: -1), at: 1.2) == .swiped(travel: -0.9, speed: -1))
        #expect(follower.take(message(.ended, 3, travel: -0.9, speed: -1), at: 1.3) == nil)

        var closed = HonbakoWatchFollower()
        #expect(closed.take(message(.began, 1, travel: -0.1, speed: -1), at: 0) != nil)
        #expect(closed.lose() == .cancelled)
        #expect(closed.take(message(.ended, 2, travel: -0.9, speed: -1), at: 0.1) == nil)
    }

    @Test("The page closes on the finger without passing it, however the messages bunch")
    func closesIn() {
        var follower = HonbakoWatchFollower()
        #expect(follower.take(message(.began, 1, travel: -0.01, speed: -0.5), at: 0) == .began(travel: -0.01, speed: -0.5))
        #expect(follower.travel == 0)
        #expect(follower.take(message(.moved, 2, travel: -0.2), at: 0.1) == nil)
        #expect(follower.take(message(.moved, 3, travel: -0.4), at: 0.1) == nil)
        #expect(follower.take(message(.moved, 2, travel: -0.2), at: 0.1) == nil)
        var before = 0.0
        for frame in 1...30 {
            #expect(follower.advance(by: 1.0 / 120, at: 0.1 + Double(frame) / 120) == nil)
            #expect(follower.travel <= before && follower.travel >= -0.4)
            #expect(before - follower.travel < 0.15)
            before = follower.travel
        }
        #expect(abs(follower.travel + 0.4) < 0.001)
        #expect(follower.take(message(.ended, 4, travel: -0.4, speed: -1), at: 0.4) == .ended(travel: -0.4, speed: -1))
        #expect(!follower.isFollowing)
    }

    @Test("A watch that falls silent lets go, once, and later moves are left out")
    func silence() {
        var follower = HonbakoWatchFollower()
        _ = follower.take(message(.began, 1, speed: -1), at: 0)
        #expect(follower.advance(by: 0.01, at: HonbakoWatchFollower.silence) == nil)
        #expect(follower.advance(by: 0.01, at: HonbakoWatchFollower.silence + 0.01) == .cancelled)
        #expect(follower.advance(by: 0.01, at: 2) == nil)
        #expect(follower.lose() == nil)
        #expect(follower.take(message(.moved, 2, travel: -0.5), at: 2) == nil)
        #expect(follower.take(message(.began, 1, speed: 1, drag: 6), at: 3) != nil)
    }

    @Test("Another drag's messages and a next page do not touch the one held")
    func others() {
        var follower = HonbakoWatchFollower()
        #expect(follower.take(message(.next, 1), at: 0) == .next)
        _ = follower.take(message(.began, 3, speed: -1), at: 0)
        #expect(follower.take(message(.next, 4), at: 0) == nil)
        #expect(follower.take(message(.ended, 9, drag: 4), at: 0) == nil)
        #expect(follower.isFollowing)
        #expect(follower.take(message(.cancelled, 10), at: 0) == .cancelled)
    }

    @Test("A press or a swipe said again after newer ones turns nothing")
    func saidAgainLate() {
        var follower = HonbakoWatchFollower()
        #expect(follower.take(message(.next, 1, drag: 1), at: 0) == .next)
        #expect(follower.take(message(.next, 2, drag: 2), at: 0.1) == .next)
        #expect(follower.take(message(.next, 1, drag: 1), at: 0.3) == nil)
        #expect(follower.take(message(.next, 2, drag: 2), at: 0.4) == nil)
        #expect(follower.take(message(.ended, 3, travel: -0.5, speed: -2, drag: 3), at: 1) == .swiped(travel: -0.5, speed: -2))
        _ = follower.take(message(.began, 4, speed: -1, drag: 4), at: 1.1)
        #expect(follower.take(message(.ended, 5, travel: -0.5, drag: 4), at: 1.2) == .ended(travel: -0.5, speed: 0))
        #expect(follower.take(message(.left, 6, drag: 5), at: 1.3) == .turned(left: true))
        #expect(follower.take(message(.ended, 3, travel: -0.5, speed: -2, drag: 3), at: 1.4) == nil)
        #expect(follower.take(message(.ended, 5, travel: -0.5, drag: 4), at: 1.5) == nil)
        for drag in UInt32(100)..<200 { #expect(follower.take(message(.next, drag, drag: drag), at: 2) == .next) }
    }

    @Test("A press said twice turns one page, and a swipe whose beginning was lost still turns")
    func saidAgain() {
        var follower = HonbakoWatchFollower()
        #expect(follower.take(message(.left, 1, drag: 1), at: 0) == .turned(left: true))
        #expect(follower.take(message(.left, 1, drag: 1), at: 0.3) == nil)
        #expect(follower.take(message(.right, 2, drag: 2), at: 0.4) == .turned(left: false))
        #expect(follower.take(message(.next, 3, drag: 3), at: 0.5) == .next)
        #expect(follower.take(message(.next, 3, drag: 3), at: 0.6) == nil)
        #expect(follower.take(message(.moved, 5, travel: -0.4, drag: 4), at: 1) == nil)
        #expect(follower.take(message(.ended, 6, travel: -0.5, speed: -2, drag: 4), at: 1.1) == .swiped(travel: -0.5, speed: -2))
        #expect(follower.take(message(.ended, 6, travel: -0.5, speed: -2, drag: 4), at: 1.2) == nil)
        _ = follower.take(message(.began, 7, speed: 1, drag: 5), at: 2)
        #expect(follower.take(message(.ended, 8, travel: 0.5, drag: 5), at: 2.2) == .ended(travel: 0.5, speed: 0))
        #expect(follower.take(message(.ended, 8, travel: 0.5, drag: 5), at: 2.3) == nil)
    }
}
