@testable import Honbako
import Foundation
import StoreKit
import Testing

@Suite struct HonbakoAutomationWorkspaceTests {
    private typealias Workspace = HonbakoAutomationWorkspace
    private typealias Models = HonbakoAutomationModels

    @Test("Account permissions: an unsaved local change is pushed, another revision is adopted, an empty workspace is seeded")
    func permissionSync() {
        let server = Workspace.Permissions(values: ["libraryRead": false, "readingRead": true], revision: 4)
        #expect(Workspace.permissionSync(server: server, localRevision: 4, pendingPush: false) == .none)
        #expect(Workspace.permissionSync(server: server, localRevision: 2, pendingPush: false) == .adopt(server.values, revision: 4))
        #expect(Workspace.permissionSync(server: server, localRevision: 9, pendingPush: false) == .adopt(server.values, revision: 4))
        #expect(Workspace.permissionSync(server: server, localRevision: 2, pendingPush: true) == .push)
        #expect(Workspace.permissionSync(server: nil, localRevision: 0, pendingPush: false) == .push)
    }

    @Test("Every account switch maps to one of this device’s settings")
    func permissionKeysCoverTheSnapshot() {
        let snapshotFields: Set = ["libraryRead", "readingRead", "pageRead", "libraryWrite", "sourcesWrite", "annotationsWrite"]
        #expect(Set(Workspace.permissionKeys.keys).union(["readingRead"]) == snapshotFields)
        #expect(Set(Workspace.permissionKeys.values) == ["LibraryAccess", "PageAccess", "LibraryChanges", "SourceChanges", "Annotations"])
    }

    @Test("An approval that left the queue shows who handled it; one still queued or unexplained does not")
    func handledElsewhere() {
        let handled = [Workspace.Handled(id: "a", status: "completed", handledBy: "iPad"),
                       Workspace.Handled(id: "b", status: "rejected", handledBy: "Honbako on iPhone"),
                       Workspace.Handled(id: "c", status: "rejected", handledBy: nil)]
        let result = Workspace.handledElsewhere(pending: ["a", "b", "c", "d", "e"], handled: handled, live: ["e"])
        #expect(result == ["a": "iPad", "b": "iPhone", "c": String(localized: "another device")])
        #expect(Workspace.handledElsewhere(pending: ["a"], handled: handled, live: ["a"]).isEmpty)
    }

    @Test("Device names drop the old Honbako prefix and parse server timestamps")
    func deviceDisplay() throws {
        #expect(Workspace.deviceLabel("Honbako on iPhone") == "iPhone")
        #expect(Workspace.deviceLabel("iPad") == "iPad")
        #expect(Workspace.deviceLabel("  ") == String(localized: "another device"))
        let json = Data(#"{"deviceId":"d","name":"Honbako on iPad","lastActive":"2026-10-31T09:15:02.123Z","thisDevice":false,"current":true}"#.utf8)
        let device = try JSONDecoder().decode(Workspace.Device.self, from: json)
        #expect(device.displayName == "iPad")
        #expect(abs((device.lastActiveDate?.timeIntervalSince1970 ?? 0) - 1_793_438_102.123) < 0.001)
        let plain = Workspace.Device(deviceId: "e", name: "iPhone", lastActive: "2026-10-31T09:15:02Z", thisDevice: true, current: false)
        #expect(plain.lastActiveDate == Date(timeIntervalSince1970: 1_793_438_102))
    }

    @Test("Only a managed remote pairing without a shared workspace re-enrolls, once per launch")
    func rejoin() {
        #expect(Workspace.needsRejoin(managed: true, enabled: true, workspaceId: nil, attempted: false))
        #expect(!Workspace.needsRejoin(managed: true, enabled: true, workspaceId: "w", attempted: false))
        #expect(!Workspace.needsRejoin(managed: true, enabled: true, workspaceId: nil, attempted: true))
        #expect(!Workspace.needsRejoin(managed: false, enabled: true, workspaceId: nil, attempted: false))
        #expect(!Workspace.needsRejoin(managed: true, enabled: false, workspaceId: nil, attempted: false))
    }

    @Test("A connected subscriber who also owns lifetime sends both proofs once per launch, until the server confirms the link")
    func lifetimeLink() {
        func needs(managed: Bool = true, enabled: Bool = true, workspaceId: String? = "w", linked: String? = nil,
                   ownsLifetime: Bool = true, subscribed: Bool = true, attempted: Bool = false) -> Bool {
            Workspace.needsLifetimeLink(managed: managed, enabled: enabled, workspaceId: workspaceId, linkedWorkspaceId: linked,
                                        ownsLifetime: ownsLifetime, subscribed: subscribed, attempted: attempted)
        }
        #expect(needs())
        #expect(!needs(linked: "w"))
        #expect(needs(linked: "old"))
        #expect(!needs(attempted: true))
        #expect(!needs(ownsLifetime: false))
        #expect(!needs(subscribed: false))
        #expect(!needs(workspaceId: nil))
        #expect(!needs(managed: false))
        #expect(!needs(enabled: false))
    }

    @Test("A running subscription stays the remote proof and carries the lifetime purchase; lifetime alone is the proof otherwise")
    func purchaseProofChoice() throws {
        let endpoint = try #require(URL(string: "https://mcp.honbako.xyz/remote")), other = try #require(URL(string: "https://sandbox.example/remote"))
        let subscription = HonbakoRemotePurchase(signedTransaction: "subscription", endpoint: endpoint, isLifetime: false)
        let lifetime = HonbakoRemotePurchase(signedTransaction: "lifetime", endpoint: endpoint, isLifetime: true)
        let both = try #require(HonbakoRemotePurchase.choose(subscription: subscription, lifetime: lifetime))
        #expect(both.signedTransaction == "subscription" && !both.isLifetime && both.lifetimeTransaction == "lifetime")
        #expect(HonbakoRemotePurchase.choose(subscription: subscription, lifetime: nil) == subscription)
        #expect(HonbakoRemotePurchase.choose(subscription: nil, lifetime: lifetime) == lifetime)
        #expect(HonbakoRemotePurchase.choose(subscription: nil, lifetime: nil) == nil)
        let elsewhere = HonbakoRemotePurchase(signedTransaction: "lifetime", endpoint: other, isLifetime: true)
        #expect(HonbakoRemotePurchase.choose(subscription: subscription, lifetime: elsewhere) == subscription)
        let body = HonbakoRemoteMCP.Enrollment(installationId: "i", deviceSecret: "s", name: "n", appTransaction: "app", signedTransaction: both.signedTransaction, lifetimeTransaction: both.lifetimeTransaction)
        let sent = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(body)) as? [String: String])
        #expect(sent["signedTransaction"] == "subscription" && sent["lifetimeTransaction"] == "lifetime")
        let single = HonbakoRemoteMCP.Enrollment(installationId: "i", deviceSecret: "s", name: "n", appTransaction: "app", signedTransaction: nil, lifetimeTransaction: nil)
        #expect(try Set((JSONSerialization.jsonObject(with: JSONEncoder().encode(single)) as? [String: String] ?? [:]).keys)
            == ["installationId", "deviceSecret", "name", "appTransaction"])
        let linked = try JSONDecoder().decode(HonbakoRemoteMCP.Enrolled.self, from: Data(
            #"{"deviceId":"d","deviceToken":"t","endpoint":"https://mcp.honbako.xyz/remote","workspaceId":"w","joinedOtherDevices":false,"lifetimeLinked":true}"#.utf8))
        #expect(linked.lifetimeLinked == true)
        let older = try JSONDecoder().decode(HonbakoRemoteMCP.Enrolled.self, from: Data(
            #"{"deviceId":"d","deviceToken":"t","endpoint":"https://mcp.honbako.xyz/remote","workspaceId":"w"}"#.utf8))
        #expect(older.lifetimeLinked == nil)
    }

    @Test("Remote MCP opens with the app download alone, and takes a purchase along only to its own server")
    func freeAccess() throws {
        let production = HonbakoRemoteMCP.productionEndpoint, sandbox = HonbakoRemoteMCP.sandboxEndpoint
        let purchase = HonbakoRemotePurchase(signedTransaction: "lifetime", endpoint: production, isLifetime: true)
        let free = try #require(HonbakoRemoteAccessProof(appTransaction: "app", appEndpoint: production, purchase: nil))
        #expect(free.endpoint == production && free.appTransaction == "app" && free.purchase == nil)
        #expect(HonbakoRemoteAccessProof(appTransaction: "app", appEndpoint: production, purchase: purchase)?.purchase == purchase)
        let mixed = try #require(HonbakoRemoteAccessProof(appTransaction: "app", appEndpoint: sandbox, purchase: purchase))
        #expect(mixed.endpoint == sandbox && mixed.purchase == nil)
        let bought = try #require(HonbakoRemoteAccessProof(appTransaction: "unverified", appEndpoint: nil, purchase: purchase))
        #expect(bought.endpoint == production && bought.appTransaction == nil && bought.purchase == purchase)
        #expect(HonbakoRemoteAccessProof(appTransaction: "unverified", appEndpoint: nil, purchase: nil) == nil)
    }

    @Test("A device that joins says so instead of asking to connect an AI again")
    func enrolledStatus() throws {
        let joined = try JSONDecoder().decode(HonbakoRemoteMCP.Enrolled.self, from: Data(
            #"{"deviceId":"d","deviceToken":"t","endpoint":"https://mcp.honbako.xyz/remote","workspaceId":"w","joinedOtherDevices":true}"#.utf8))
        #expect(Workspace.enrolledStatus(joinedOtherDevices: joined.joinedOtherDevices) == String(localized: "Connected with your other devices"))
        let older = try JSONDecoder().decode(HonbakoRemoteMCP.Enrolled.self, from: Data(
            #"{"deviceId":"d","deviceToken":"t","endpoint":"https://mcp.honbako.xyz/remote"}"#.utf8))
        #expect(older.workspaceId == nil)
        #expect(Workspace.enrolledStatus(joinedOtherDevices: older.joinedOtherDevices) == String(localized: "Remote MCP enabled"))
    }

    @Test("A poll carries the device list, the account’s switches and approvals handled elsewhere")
    func pollDecodes() throws {
        let json = #"""
        {"jobs":[],"handled":[{"id":"j","status":"completed","handledBy":"iPad"}],
         "workspace":{"workspaceId":"w","deviceId":"me","currentDeviceId":"pad","deviceLimit":5,
           "devices":[{"deviceId":"me","name":"iPhone","lastActive":null,"thisDevice":true,"current":false},
                      {"deviceId":"pad","name":"iPad","lastActive":"2026-10-31T09:15:02.123Z","thisDevice":false,"current":true}],
           "permissions":{"values":{"pageRead":false},"revision":2}}}
        """#
        let decoded = try JSONDecoder().decode(Models.Jobs.self, from: Data(json.utf8))
        #expect(decoded.handled == [.init(id: "j", status: "completed", handledBy: "iPad")])
        #expect(decoded.workspace?.devices.map(\.displayName) == ["iPhone", "iPad"])
        #expect(decoded.workspace?.permissions == .init(values: ["pageRead": false], revision: 2))
        let local = try JSONDecoder().decode(Models.Jobs.self, from: Data(#"{"jobs":[]}"#.utf8))
        #expect(local.workspace == nil && local.handled == nil)
    }
}
