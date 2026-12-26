@testable import Honbako
import Foundation
import Testing

@Suite struct HonbakoAutomationOutboxTests {
    private typealias Outbox = HonbakoAutomationOutbox
    private typealias Update = HonbakoAutomationModels.JobUpdate

    @Test("A refused result becomes a failed job instead of being sent again every poll")
    func refusedResultFails() {
        let completed = Update(status: "completed", result: .object(["matches": .array([])]))
        for status in [400, 403, 413, 422] {
            #expect(Outbox.disposition(status: status, update: completed) == .fail(Outbox.unsentResult))
        }
        #expect(Outbox.disposition(status: 400, update: Update(status: "awaitingApproval")) == .fail(Outbox.unsentResult))
    }

    @Test("A refused failure or rejection is dropped, so it can't turn into another failure")
    func refusedEndingDrops() {
        #expect(Outbox.disposition(status: 400, update: Update(status: "failed", error: "Unavailable")) == .drop)
        #expect(Outbox.disposition(status: 403, update: Update(status: "rejected")) == .drop)
    }

    @Test("A job the server has finished or forgotten is dropped")
    func finishedDrops() {
        let completed = Update(status: "completed")
        #expect(Outbox.disposition(status: 404, update: completed) == .drop)
        #expect(Outbox.disposition(status: 409, update: completed) == .drop)
    }

    @Test("Timeouts, rate limits and server errors keep the update for the next poll")
    func transientRetries() {
        let completed = Update(status: "completed")
        for status in [408, 429, 500, 502, 503] {
            #expect(Outbox.disposition(status: status, update: completed) == .retry)
        }
    }
}
