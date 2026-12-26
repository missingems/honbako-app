@testable import Honbako
import Foundation
import Network
import Testing
import UIKit

@MainActor
struct HonbakoLocalMCPHardeningTests {
    private func request(peer: String, host: String = "192.168.1.5:43190", loopback: Bool = false) -> HonbakoLocalMCPHTTP.Request {
        HonbakoLocalMCPHTTP.Request(method: "POST", path: "/mcp", headers: ["host": host], body: Data(), fromLoopback: loopback, peer: peer)
    }

    @Test("Rate limits count the connecting address, not the Host header the client sent")
    func limiterKeyIsPeer() {
        let key = HonbakoLocalMCPServer.limiterKey
        #expect(key(request(peer: "192.168.1.20", host: "a.local")) == key(request(peer: "192.168.1.20", host: "b.local")))
        #expect(key(request(peer: "192.168.1.20")) != key(request(peer: "192.168.1.21")))
        #expect(key(request(peer: "127.0.0.1", loopback: true)) == "loopback")
        #expect(key(request(peer: "")) == "unknown-peer")
    }

    @Test("A client is limited within its window and allowed again after it")
    func limiterWindow() {
        var limiter = HonbakoLocalMCPRateLimiter(limit: 3, window: 60)
        let start = Date(timeIntervalSince1970: 1_000)
        for _ in 0..<3 {
            let allowed = limiter.allow("peer:a", now: start)
            #expect(allowed)
        }
        let limited = limiter.allow("peer:a", now: start.addingTimeInterval(10))
        #expect(!limited)
        let other = limiter.allow("peer:b", now: start.addingTimeInterval(10))
        #expect(other, "another client has its own count")
        let later = limiter.allow("peer:a", now: start.addingTimeInterval(61))
        #expect(later)
    }

    @Test("Expired entries are dropped and the table never exceeds its capacity; this iPhone's bucket stays")
    func limiterIsBounded() {
        var limiter = HonbakoLocalMCPRateLimiter(limit: 1, window: 60, capacity: 8)
        let start = Date(timeIntervalSince1970: 1_000)
        _ = limiter.allow("loopback", now: start)
        _ = limiter.allow("loopback", now: start)
        for index in 0..<100 {
            _ = limiter.allow("peer:10.0.0.\(index)", now: start.addingTimeInterval(Double(index) / 10))
            #expect(limiter.entries.count <= 8)
        }
        #expect(limiter.entries["loopback"] != nil)
        let loopback = limiter.allow("loopback", now: start.addingTimeInterval(20))
        #expect(!loopback, "evictions never reset this iPhone's count")
        _ = limiter.allow("peer:late", now: start.addingTimeInterval(500))
        #expect(limiter.entries.keys.sorted() == ["peer:late"], "windows that ended are dropped")
    }

    @Test("The listener never uses cellular")
    func listenerSkipsCellular() {
        #expect(HonbakoLocalMCPHTTP.listenerParameters().prohibitedInterfaceTypes?.contains(.cellular) == true)
    }

    @Test("The copied address stays on this iPhone and expires within minutes")
    func pasteboardOptions() throws {
        let now = Date(timeIntervalSince1970: 5_000)
        let options = HonbakoLocalMCPServer.pasteboardOptions(now: now)
        #expect(options[.localOnly] as? Bool == true)
        let expiry = try #require(options[.expirationDate] as? Date)
        #expect(expiry > now && expiry <= now.addingTimeInterval(600))
    }

    @Test("Source management is offered only by a build that can manage sources")
    func capabilities() {
        #expect(!HonbakoAutomationService.automationCapabilities(canManageSources: false).contains("sources.manage"))
        #expect(HonbakoAutomationService.automationCapabilities(canManageSources: true).contains("sources.manage"))
        #expect(HonbakoAutomationService.automationCapabilities(canManageSources: false).contains("reading.history"))
    }

    private func job(_ kind: String, status: String, updated: Date, id: String = UUID().uuidString.lowercased()) -> HonbakoLocalMCPStore.Job {
        let stamp = updated.ISO8601Format(.init(includingFractionalSeconds: true))
        return .init(id: id, kind: kind, payload: .object([:]), status: status, createdAt: stamp, updatedAt: stamp)
    }

    @Test("Finished reading jobs go after a short retention, other finished jobs after a day, unfinished never")
    func retention() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let jobs = [
            job("history.read", status: "completed", updated: now.addingTimeInterval(-60), id: "fresh-history"),
            job("history.read", status: "completed", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.readRetention - 1), id: "old-history"),
            job("sources.catalog", status: "completed", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.readRetention - 1), id: "old-catalog"),
            job("library.add", status: "completed", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.readRetention - 1), id: "recent-add"),
            job("library.add", status: "completed", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.finishedRetention - 1), id: "old-add"),
            job("history.read", status: "queued", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.finishedRetention * 3), id: "waiting")
        ]
        let kept = Set(HonbakoLocalMCPStore.retained(jobs, now: now).map(\.id))
        #expect(kept == ["fresh-history", "recent-add", "waiting"])

        let many = (0..<(HonbakoLocalMCPStore.maximumFinished + 30)).map {
            job("library.add", status: "completed", updated: now.addingTimeInterval(Double($0) - 1_000), id: "add-\($0)")
        }
        let trimmed = HonbakoLocalMCPStore.retained(many, now: now)
        #expect(trimmed.count == HonbakoLocalMCPStore.maximumFinished)
        #expect(trimmed.last?.id == "add-\(HonbakoLocalMCPStore.maximumFinished + 29)", "the newest finished jobs stay")
    }

    @Test("A history page can be read more than once; it goes only when its retention prunes the job")
    func historyReadTwice() async throws {
        let store = HonbakoLocalMCPStore(deviceId: UUID().uuidString.lowercased(), deviceName: "Test", jobsFile: nil)
        var state = HonbakoAutomationModels.State(generatedAt: Date().ISO8601Format(), library: [], sources: [], reading: nil)
        state.readingHistoryAccess = true
        state.automationCapabilities = ["reading.history"]
        _ = try store.updateSnapshot(JSONEncoder().encode(state))
        guard case .object(let created) = try await store.call("honbako_get_reading_history", [:]),
              let id = created["id"]?.string else { Issue.record("Expected a job"); return }
        let update: HonbakoAutomationJSON = .object(["status": .string("completed"), "result": .object(["entries": .array([])])])
        _ = try store.updateJob(id: id, body: JSONEncoder().encode(update))

        guard case .object(let first) = try await store.call("honbako_get_job", ["jobId": .string(id)]) else {
            Issue.record("Expected the job"); return
        }
        #expect(first["result"] != nil)
        guard case .object(let second) = try await store.call("honbako_get_job", ["jobId": .string(id)]) else {
            Issue.record("Expected the job"); return
        }
        #expect(second["result"] == first["result"], "a second get_job still has the result")
        #expect(second["resultRemoved"] == nil)
        #expect(second["status"] == .string("completed"))

        let now = Date()
        let read = job("history.read", status: "completed", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.readRetention + 60), id: id)
        let old = job("history.read", status: "completed", updated: now.addingTimeInterval(-HonbakoLocalMCPStore.readRetention - 1), id: id)
        #expect(HonbakoLocalMCPStore.retained([read], now: now).count == 1)
        #expect(HonbakoLocalMCPStore.retained([old], now: now).isEmpty)
    }
}
