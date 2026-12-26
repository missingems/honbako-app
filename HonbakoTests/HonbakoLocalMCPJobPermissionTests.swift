@testable import Honbako
import Foundation
import Testing

@MainActor
struct HonbakoLocalMCPJobPermissionTests {
    @Test("Revoked access hides completed job results before another device snapshot",
          arguments: ["honbako_get_job", "honbako_cancel_job"], ["readingRead", "libraryRead"])
    func revokedJobResult(tool: String, permission: String) async throws {
        let store = HonbakoLocalMCPStore(deviceId: UUID().uuidString.lowercased(), deviceName: "Test", jobsFile: nil)
        var state = HonbakoAutomationModels.State(generatedAt: Date().ISO8601Format(), library: [], sources: [], reading: nil)
        state.readingHistoryAccess = true
        state.automationCapabilities = ["reading.history", "sources.manage"]
        _ = try store.updateSnapshot(JSONEncoder().encode(state))
        let create = permission == "readingRead" ? "honbako_get_reading_history" : "honbako_get_source_catalog"
        let created = try await store.call(create, [:])
        guard case .object(let fields) = created else { Issue.record("Expected a job"); return }
        let id = try #require(fields["id"]?.string)
        let update: HonbakoAutomationJSON = .object(["status": .string("completed"), "result": .object(["private": .bool(true)])])
        _ = try store.updateJob(id: id, body: JSONEncoder().encode(update))
        _ = try await store.call("honbako_get_job", ["jobId": .string(id)])
        store.permissions = { [permission: false] }
        do {
            _ = try await store.call(tool, ["jobId": .string(id)])
            Issue.record("A revoked job was returned")
        } catch let failure as HonbakoLocalMCPStore.Failure {
            #expect(failure.code == "job_not_found")
        }
    }
}
