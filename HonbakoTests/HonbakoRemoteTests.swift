import CryptoKit
import Foundation
@testable import Honbako
import HonbakoKit
import Network
import Testing
import UIKit

@Suite("Watch: other devices on the Wi-Fi")
@MainActor
struct HonbakoRemoteTests {
    private func identity() -> HonbakoRemoteIdentity { .init(key: .init()) }

    private func hello(_ identity: HonbakoRemoteIdentity, _ once: Curve25519.KeyAgreement.PrivateKey) -> HonbakoRemoteHello {
        .init(key: identity.key.publicKey.rawRepresentation, once: once.publicKey.rawRepresentation, name: "iPhone")
    }

    @Test("A tap turns to the side it was on")
    func sides() {
        for side in [HonbakoWatchMessage.Kind.left, .right] {
            var drag = HonbakoWatchDrag()
            _ = drag.slide(to: 0, at: 1)
            #expect(drag.lift(at: 1.1, tap: side).map(\.kind) == [side])
        }
    }

    @Test("A book read in the room turns by press and by swipe, each once, and falls back on a small or returning one")
    func room() {
        let turns = HonbakoWatchTurns.shared
        var made: [Bool] = []
        turns.room = .init(place: { .init(page: 3, pages: 9, nextIsLeft: true) }, turn: { made.append($0) })
        defer { turns.room = nil }
        #expect(turns.placeForRemote.page == 3)
        let right = HonbakoWatchMessage(kind: .right, drag: 900_001, order: 1)
        #expect(turns.takeFromRemote(right) && turns.takeFromRemote(right))
        #expect(made == [false])
        _ = turns.takeFromRemote(.init(kind: .next, drag: 900_002, order: 2))
        #expect(made == [false, true])
        for (drag, travel, speed) in [(UInt32(900_003), 0.6, 0.0), (900_004, 0.1, 0.1), (900_005, 0.5, -3), (900_006, -0.2, -3)] {
            _ = turns.takeFromRemote(.init(kind: .began, drag: drag, order: drag * 2, travel: travel / 2, speed: travel))
            _ = turns.takeFromRemote(.init(kind: .ended, drag: drag, order: drag * 2 + 1, travel: travel, speed: speed))
        }
        #expect(made == [false, true, true, false])
    }

    @Test("Every question and answer comes over as it was sent")
    func words() {
        let book = HonbakoRemoteBook(source: "a", manga: "b", title: "Paper Moon", detail: "12 ch.", share: 0.5)
        let asks: [HonbakoRemoteAsk] = [.devices(search: true), .place, .page(Data([1])), .shelf(source: nil, from: 20), .cover(source: "a", manga: "b"), .open(source: "a", manga: "b")]
        for ask in asks {
            let call = HonbakoRemoteCall(device: "x", ask: ask)
            #expect(HonbakoRemoteWire.read(HonbakoRemoteCall.self, HonbakoRemoteWire.data(call)) == call)
        }
        let answers: [HonbakoRemoteAnswer] = [.shelf(.init(total: 1, from: 0, books: [book], sources: [.init(id: "a", name: "A")])), .cover(nil), .asking,
                                              .place(.init(.init(page: 3, pages: 9, nextIsLeft: true)))]
        for answer in answers { #expect(HonbakoRemoteWire.read(HonbakoRemoteAnswer.self, HonbakoRemoteWire.data(answer)) == answer) }
        let turn = HonbakoWatchMessage(kind: .left, drag: 1, order: 2)
        #expect(HonbakoRemoteWire.read(HonbakoRemoteCall.self, turn.data) == nil)
        #expect(HonbakoWatchMessage(data: HonbakoRemoteWire.data(HonbakoRemoteCall(device: "x", ask: .page(turn.data)))) == nil)
    }

    @Test("A line opens only between the two that hold its keys, and nothing on it can be altered or said twice")
    func seal() throws {
        let phone = identity(), mac = identity(), stranger = identity()
        let phoneOnce = Curve25519.KeyAgreement.PrivateKey(), macOnce = Curve25519.KeyAgreement.PrivateKey()
        var asking = try #require(HonbakoRemoteSeal(own: phone.key, once: phoneOnce, theirs: hello(mac, macOnce), asks: true))
        var answering = try #require(HonbakoRemoteSeal(own: mac.key, once: macOnce, theirs: hello(phone, phoneOnce), asks: false))
        let word = Data("turn".utf8), sealed = asking.close(word), first = try #require(sealed)
        let once = answering.open(first), twice = answering.open(first)
        #expect(first != word && once == word && twice == nil)
        let returned = answering.close(word), back = try #require(returned)
        var altered = back
        altered[0] ^= 1
        let wrong = asking.open(altered), right = asking.open(back)
        #expect(wrong == nil && right == word)
        var posing = try #require(HonbakoRemoteSeal(own: stranger.key, once: phoneOnce, theirs: hello(mac, macOnce), asks: true))
        var deceived = try #require(HonbakoRemoteSeal(own: mac.key, once: macOnce, theirs: hello(phone, phoneOnce), asks: false))
        let posed = posing.close(word), opened = deceived.open(try #require(posed))
        #expect(opened == nil)
    }

    @Test("An iPhone is answered only once it was let in, and never after it was sent away", arguments: [true, false])
    func letIn(isAllowed: Bool) async throws {
        let suite = "HonbakoRemoteTests.\(isAllowed)", defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let mac = identity(), host = HonbakoRemoteHost(defaults: defaults, identity: mac)
        var asked: [String] = [], heard = 0, decide: (@MainActor (Bool) -> Void)?
        host.ask = { name, answered in
            asked.append(name)
            decide = answered
            return true
        }
        host.answer = { _ in
            heard += 1
            return .opening
        }
        #expect(!host.isOn)
        host.listen()
        defaults.set(true, forKey: "Remote.isOn")
        let on = HonbakoRemoteHost(defaults: defaults, identity: mac)
        (on.ask, on.answer) = (host.ask, host.answer)
        let port = await withCheckedContinuation { ready in
            var isTold = false
            on.listen { port in if !isTold { isTold = true; ready.resume(returning: port) } }
        }
        defer { on.stop() }
        let caller = HonbakoRemoteHub.Caller(to: .hostPort(host: "127.0.0.1", port: port), device: mac.id, identity: identity())
        #expect(await caller.ask(.place) == .asking)
        #expect(await caller.ask(.open(source: "a", manga: "b")) == .asking)
        #expect(asked.count == 1 && heard == 0)
        decide?(isAllowed)
        #expect(await caller.ask(.place) == (isAllowed ? .opening : .refused))
        #expect(heard == (isAllowed ? 1 : 0) && asked.count == 1)
        #expect(HonbakoRemoteHost(defaults: defaults, identity: mac).known.count == (isAllowed ? 1 : 0))
        caller.close()
        #expect(await caller.ask(.place) == nil)
        let deceived = HonbakoRemoteHub.Caller(to: .hostPort(host: "127.0.0.1", port: port), device: "0123456789abcdef", identity: identity())
        #expect(await deceived.ask(.place) == nil)
    }

    @Test("The library comes in stretches, the book read last first, and by source")
    func shelf() async throws {
        let desk = HonbakoRemoteDesk()
        let books = (0..<45).map { index in
            HonbakoBook(manga: .init(sourceKey: index % 3 == 0 ? "one" : "two", key: "\(index)", title: "Book \(index)"), isInLibrary: true,
                        lastRead: index < 5 ? Date(timeIntervalSince1970: Double(index)) : nil)
        }
        desk.books = { books }
        desk.names = { ["one": "First", "two": "Second"] }
        guard case .shelf(let first) = await desk.answer(.shelf(source: nil, from: 0)), case .shelf(let last) = await desk.answer(.shelf(source: nil, from: 40)),
              case .shelf(let one) = await desk.answer(.shelf(source: "one", from: 0)) else { Issue.record("No shelf"); return }
        #expect(first.total == 45 && first.books.count == 20 && first.books.prefix(6).map(\.manga) == ["4", "3", "2", "1", "0", "5"])
        #expect(first.sources.map(\.name) == ["First", "Second"])
        #expect(last.books.count == 5 && last.from == 40)
        #expect(one.total == 15 && one.books.allSatisfy { $0.source == "one" })
        #expect(HonbakoRemoteWire.data(HonbakoRemoteAnswer.shelf(first)).count < 50_000)
    }

    @Test("A cover fits into one message to the watch")
    func cover() throws {
        let noisy = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1300)).image { context in
            for x in stride(from: 0, to: 900, by: 6) {
                for y in stride(from: 0, to: 1300, by: 6) {
                    UIColor(hue: .random(in: 0...1), saturation: 1, brightness: .random(in: 0...1), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 6, height: 6))
                }
            }
        }
        let data = try #require(HonbakoRemoteDesk.small(noisy)), small = try #require(UIImage(data: data))
        #expect(data.count <= HonbakoRemoteShelf.coverSize && small.size.height <= 420)
    }
}
