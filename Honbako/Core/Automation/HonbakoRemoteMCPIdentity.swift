import Foundation
import Security

struct HonbakoRemoteMCPIdentity: Codable, Sendable {
    let installationId: String
    let deviceSecret: String

    static func create() throws -> Self {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw CocoaError(.fileReadUnknown)
        }
        return .init(installationId: UUID().uuidString.lowercased(), deviceSecret: Data(bytes).base64ForAddresses)
    }
}

extension Data {
    var base64ForAddresses: String {
        let safe: [Character: String] = ["+": "-", "/": "_", "=": ""]
        return base64EncodedString().map { safe[$0] ?? String($0) }.joined()
    }
}
