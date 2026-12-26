import Foundation
import StoreKit

enum HonbakoRemoteMCP {
    static let productionEndpoint = URL(string: "https://mcp.honbako.xyz/remote")!
    static let sandboxEndpoint = URL(string: "https://test-mcp.honbako.xyz/remote")!
    static let endpoint = productionEndpoint

    static let availableInBuild = (Bundle.main.object(forInfoDictionaryKey: "HonbakoRemoteMCP") as? String) != "NO"

    static func endpoint(forVerifiedEnvironment environment: AppStore.Environment) -> URL? {
        switch environment {
        case .production: productionEndpoint
        case .sandbox: sandboxEndpoint
        default: nil
        }
    }

    static let earlierEndpoints = (Bundle.main.object(forInfoDictionaryKey: "HonbakoRemoteMCPEarlier") as? String ?? "")
        .split(separator: " ").map(String.init)

    private enum ManagedEnvironment { case production, sandbox }

    private static func managedEnvironment(for endpoint: URL) -> ManagedEnvironment? {
        let address = endpoint.absoluteString
        if address == productionEndpoint.absoluteString || address == earlierEndpoints.first { return .production }
        if address == sandboxEndpoint.absoluteString || address == earlierEndpoints.dropFirst().first { return .sandbox }
        return nil
    }

    static func isManaged(_ endpoint: URL) -> Bool {
        managedEnvironment(for: endpoint) != nil
    }

    static func identityAccount(for endpoint: URL) -> String? {
        switch managedEnvironment(for: endpoint) {
        case .production: "remote-installation"
        case .sandbox: "remote-installation.sandbox"
        case nil: nil
        }
    }

    static func preferredAIConnectionEndpoint(for endpoint: URL) -> URL? {
        switch managedEnvironment(for: endpoint) {
        case .production: productionEndpoint
        case .sandbox: sandboxEndpoint
        case nil: nil
        }
    }

    struct Capabilities: Decodable {
        let available: Bool
        var push: Bool?
    }

    struct Enrollment: Encodable {
        let installationId: String
        let deviceSecret: String
        let name: String
        let appTransaction: String?
        let signedTransaction: String?
        var lifetimeTransaction: String?
    }
    struct Enrolled: Decodable {
        let deviceId: String
        let deviceToken: String
        let endpoint: URL
        var workspaceId: String?
        var joinedOtherDevices: Bool?
        var lifetimeLinked: Bool?
    }
    struct Authorization: Decodable, Identifiable, Sendable {
        let id: String
        let clientName: String
        let callbackHost: String
        let expiresAt: String
    }
    struct AuthorizationRequest: Encodable {
        let requestId: String
        var approved: Bool?
    }
    static func authorizationID(from url: URL) -> String? {
        guard url.scheme == "honbako", url.host == "mcp-authorize", url.path.isEmpty,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.user == nil, components.password == nil, components.fragment == nil,
              let items = components.queryItems, items.count == 1, items[0].name == "request",
              let value = items[0].value, let id = UUID(uuidString: value), id.uuidString.lowercased() == value else { return nil }
        return value
    }
}
