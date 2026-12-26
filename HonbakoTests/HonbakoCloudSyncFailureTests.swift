@testable import Honbako
import CloudKit
import Testing

@MainActor
struct HonbakoCloudSyncFailureTests {
    private func cloud(_ code: CKError.Code, _ said: String = "", inside: [Error] = []) -> CKError {
        var info: [String: Any] = said.isEmpty ? [:] : [NSLocalizedDescriptionKey: said]
        if !inside.isEmpty {
            info[CKPartialErrorsByItemIDKey] = Dictionary(uniqueKeysWithValues: inside.enumerated().map { (CKRecord.ID(recordName: "record-\($0.offset)"), $0.element) })
        }
        return CKError(code, userInfo: info)
    }

    @Test("A sync that failed in part says why, not that it failed in part")
    func partialFailure() {
        let refused = cloud(.invalidArguments, "Cannot create new type CD_Example in production schema")
        let failure = CloudSyncStatus.failure(cloud(.partialFailure, inside: [cloud(.batchRequestFailed), refused, cloud(.batchRequestFailed)]))
        #expect(failure.details == "CKErrorDomain 12: Cannot create new type CD_Example in production schema")
        #expect(failure.message == NSLocalizedString("icloud.failed"))
    }

    @Test("No room, no connection and no account are said as such, however deep they are")
    func knownReasons() {
        func wrapped(_ code: CKError.Code) -> Error {
            NSError(domain: NSCocoaErrorDomain, code: 134_419, userInfo: [NSUnderlyingErrorKey: cloud(.partialFailure, inside: [cloud(code)])])
        }
        #expect(CloudSyncStatus.failure(wrapped(.quotaExceeded)).message == NSLocalizedString("icloud.storageFull"))
        #expect(CloudSyncStatus.failure(wrapped(.networkFailure)).message == NSLocalizedString("icloud.waiting"))
        #expect(CloudSyncStatus.failure(wrapped(.notAuthenticated)).message == NSLocalizedString("icloud.noAccount"))
        #expect(CloudSyncStatus.failure(cloud(.partialFailure)).details.hasPrefix("CKErrorDomain 2"))
        #expect(CloudSyncStatus.failure(cloud(.partialFailure, inside: [cloud(.batchRequestFailed)])).details.hasPrefix("CKErrorDomain 2"))
    }

    @Test("Sources known only by an id are one row of each kind, and never show it")
    func unnamedSources() {
        let missing = ["java.1", "java.2", "komga.home"].map { HonbakoSourceSetupRecovery(id: $0, record: nil) }
        let extensions = HonbakoSourceSetupRecovery.rows(missing, extensions: true), servers = HonbakoSourceSetupRecovery.rows(missing, extensions: false)
        #expect(extensions.map(\.id) == ["java.1"] && servers.map(\.id) == ["komga.home"])
        #expect((extensions + servers).allSatisfy { !$0.name.contains($0.id) })
    }
}
