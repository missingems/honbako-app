import Foundation

enum HonbakoAutomationWorkspace {
    struct Device: Codable, Identifiable, Equatable, Sendable {
        let deviceId: String
        let name: String
        let lastActive: String?
        let thisDevice: Bool
        let current: Bool
        var id: String { deviceId }
        var displayName: String { HonbakoAutomationWorkspace.deviceLabel(name) }
        var lastActiveDate: Date? {
            guard let lastActive else { return nil }
            return (try? Date(lastActive, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(lastActive, strategy: .iso8601))
        }
    }
    struct Permissions: Codable, Equatable, Sendable {
        let values: [String: Bool]
        let revision: Int
    }
    struct Info: Decodable, Equatable, Sendable {
        let workspaceId: String
        let deviceId: String
        let currentDeviceId: String?
        let devices: [Device]
        let permissions: Permissions?
    }
    struct Handled: Decodable, Equatable, Sendable {
        let id: String
        let status: String
        let handledBy: String?
    }
    struct HandledNotice: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let deviceName: String
    }
    struct PermissionsUpdate: Encodable { let permissions: [String: Bool] }
    struct PermissionsReply: Decodable { let permissions: Permissions }
    struct RemoveRequest: Encodable { let deviceId: String }

    static let permissionKeys = ["libraryRead": "LibraryAccess", "pageRead": "PageAccess", "libraryWrite": "LibraryChanges",
                                 "sourcesWrite": "SourceChanges", "annotationsWrite": "Annotations"]

    enum PermissionSync: Equatable {
        case none, push
        case adopt([String: Bool], revision: Int)
    }
    static func permissionSync(server: Permissions?, localRevision: Int, pendingPush: Bool) -> PermissionSync {
        guard !pendingPush, let server else { return .push }
        return server.revision == localRevision ? .none : .adopt(server.values, revision: server.revision)
    }

    static func handledElsewhere(pending: [String], handled: [Handled], live: Set<String>) -> [String: String] {
        var result: [String: String] = [:]
        for id in pending where !live.contains(id) {
            if let answer = handled.first(where: { $0.id == id }) { result[id] = deviceLabel(answer.handledBy) }
        }
        return result
    }

    static func deviceLabel(_ name: String?) -> String {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return String(localized: "another device")
        }
        return name.hasPrefix("Honbako on ") ? String(name.dropFirst("Honbako on ".count)) : name
    }

    static func needsRejoin(managed: Bool, enabled: Bool, workspaceId: String?, attempted: Bool) -> Bool {
        managed && enabled && workspaceId == nil && !attempted
    }

    static func needsLifetimeLink(managed: Bool, enabled: Bool, workspaceId: String?, linkedWorkspaceId: String?,
                                  ownsLifetime: Bool, subscribed: Bool, attempted: Bool) -> Bool {
        managed && enabled && ownsLifetime && subscribed && !attempted && workspaceId != nil && linkedWorkspaceId != workspaceId
    }

    static func enrolledStatus(joinedOtherDevices: Bool?) -> String {
        joinedOtherDevices == true ? String(localized: "Connected with your other devices") : String(localized: "Remote MCP enabled")
    }
}
