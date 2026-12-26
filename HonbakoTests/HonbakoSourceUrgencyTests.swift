@testable import Honbako
import Foundation
import Testing

struct HonbakoSourceUrgencyTests {
    @Test("The most urgent goes first, and among equals the one who asked first")
    func order() async throws {
        let gate = HonbakoExtensionGate(), turns = Turns()
        try await gate.enter { .foreground }
        let asking = try await line(up: [("tile 1", .background), ("grid 1", .foreground), ("tile 2", .background),
                                         ("page", .reading), ("grid 2", .foreground)], at: gate, turns)
        await gate.leave()
        for ask in asking { await ask.value }
        #expect(await turns.names == ["page", "grid 1", "grid 2", "tile 1", "tile 2"])
    }

    @Test("One waiting long enough has its turn, however urgent the others are")
    func nobodyStarves() async throws {
        let gate = HonbakoExtensionGate(), turns = Turns()
        try await gate.enter { .reading }
        let pages = (1...HonbakoUrgencyLine.turnsPastTheLongest + 3).map { ("page \($0)", HonbakoSourceUrgency.reading) }
        let asking = try await line(up: [("tile 1", .background), ("tile 2", .background)] + pages, at: gate, turns)
        await gate.leave()
        for ask in asking { await ask.value }
        let names = await turns.names
        #expect(names.firstIndex(of: "tile 1") == HonbakoUrgencyLine.turnsPastTheLongest)
        #expect(names.last == "tile 2", "One turn is given, not the whole line")
        #expect(names.filter { $0.hasPrefix("page") } == pages.map(\.0))
    }

    @Test("One who gives up leaves at once, without a turn, and holds up nobody")
    func givingUp() async throws {
        let gate = HonbakoExtensionGate(), turns = Turns()
        try await gate.enter { .foreground }
        let asking = try await line(up: [("search", .foreground), ("next search", .foreground)], at: gate, turns)
        asking[0].cancel()
        await asking[0].value
        #expect(await gate.waitingCount == 1, "Gone while the gate is still busy")
        await gate.leave()
        await asking[1].value
        #expect(await turns.names == ["next search"])
        try await gate.enter { .background }
        await gate.leave()
    }

    @Test("A question already in line goes ahead once somebody more urgent waits for it too")
    func urgencyRises() async throws {
        let gate = HonbakoExtensionGate(), turns = Turns()
        let shared = HonbakoSourceUrgency.Shared(.background)
        try await gate.enter { .foreground }
        let grid = Task { await take(.foreground, "grid", at: gate, turns) }
        try await wait { await gate.waitingCount == 1 }
        let tile = Task {
            guard (try? await gate.enter { shared.urgency }) != nil else { return }
            await turns.add("tapped tile")
            await gate.leave()
        }
        try await wait { await gate.waitingCount == 2 }
        shared.raise(to: .reading)
        shared.raise(to: .background)
        #expect(shared.urgency == .reading, "It never falls back")
        await gate.leave()
        await tile.value
        await grid.value
        #expect(await turns.names == ["tapped tile", "grid"])
    }

    #if HONBAKO_JAVA_EXTENSIONS
    @Test("A page is for an open book, unless whoever asks says nobody waits for it; a page list is as urgent as it is asked for")
    func operations() {
        #expect(JavaExtensionRuntime.urgency(of: "imageRequest")() == .reading)
        #expect(JavaExtensionRuntime.urgency(of: "pages")() == .foreground, "A neighbouring chapter's list waits for the pages being read")
        #expect(JavaExtensionRuntime.urgency(of: "search")() == .foreground)
        HonbakoSourceUrgency.$current.withValue(.background) {
            #expect(JavaExtensionRuntime.urgency(of: "imageRequest")() == .background, "A download")
            #expect(JavaExtensionRuntime.urgency(of: "pages")() == .background)
            #expect(JavaExtensionRuntime.urgency(of: "update")() == .background)
        }
        HonbakoSourceUrgency.$current.withValue(.reading) {
            #expect(JavaExtensionRuntime.urgency(of: "pages")() == .reading, "The open chapter's list")
            #expect(JavaExtensionRuntime.urgency(of: "update")() == .reading, "A book being opened")
        }
    }
    #endif

    private actor Turns {
        private(set) var names: [String] = []
        func add(_ name: String) { names.append(name) }
    }

    private func line(up asks: [(String, HonbakoSourceUrgency)], at gate: HonbakoExtensionGate, _ turns: Turns) async throws -> [Task<Void, Never>] {
        var tasks: [Task<Void, Never>] = []
        for (name, urgency) in asks {
            tasks.append(Task { await take(urgency, name, at: gate, turns) })
            let expected = tasks.count
            try await wait { await gate.waitingCount == expected }
        }
        return tasks
    }

    private func take(_ urgency: HonbakoSourceUrgency, _ name: String, at gate: HonbakoExtensionGate, _ turns: Turns) async {
        guard (try? await gate.enter { urgency }) != nil else { return }
        await turns.add(name)
        await gate.leave()
    }

    private func wait(_ predicate: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !(await predicate()), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        try #require(await predicate())
    }
}
