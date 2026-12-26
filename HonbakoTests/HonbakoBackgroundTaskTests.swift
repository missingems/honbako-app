@testable import Honbako
import Testing
import UIKit

@MainActor
struct HonbakoBackgroundTaskTests {
    @Test("When the time runs out it is given back at once, and not again when the work is done")
    func expires() throws {
        let giver = TimeGiver()
        let task = HonbakoBackgroundTask("Test", from: giver)
        #expect(giver.names == ["Test"])
        let expire = try #require(giver.expire, "iOS ends an app that doesn't give the time back")
        expire()
        #expect(giver.ended == [giver.id])
        task.end()
        #expect(giver.ended == [giver.id])
    }

    @Test("Work that is done gives the time back once")
    func finishes() {
        let giver = TimeGiver()
        let task = HonbakoBackgroundTask("Test", from: giver)
        task.end()
        task.end()
        giver.expire?()
        #expect(giver.ended == [giver.id])
    }

    @Test("Time that nobody remembers is still given back")
    func forgotten() {
        let giver = TimeGiver()
        _ = HonbakoBackgroundTask("Test", from: giver)
        giver.expire?()
        #expect(giver.ended == [giver.id])
    }

    @Test("There is nothing to give back when none was given")
    func refused() {
        let giver = TimeGiver(id: .invalid)
        HonbakoBackgroundTask("Test", from: giver).end()
        #expect(giver.ended.isEmpty)
    }
}

@MainActor
private final class TimeGiver: HonbakoBackgroundTimeGiving {
    let id: UIBackgroundTaskIdentifier
    private(set) var names: [String?] = []
    private(set) var ended: [UIBackgroundTaskIdentifier] = []
    private(set) var expire: (@MainActor @Sendable () -> Void)?

    init(id: UIBackgroundTaskIdentifier = .init(rawValue: 7)) { self.id = id }

    func beginBackgroundTask(withName taskName: String?,
                             expirationHandler handler: (@MainActor @Sendable () -> Void)?) -> UIBackgroundTaskIdentifier {
        names.append(taskName)
        expire = handler
        return id
    }

    func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) { ended.append(identifier) }
}
