import HonbakoKit
import Combine
import Foundation
import UIKit

@MainActor
final class HonbakoAutomationService: ObservableObject {
    typealias Models = HonbakoAutomationModels
    static let shared = HonbakoAutomationService()
    @Published private(set) var isEnabled = false
    @Published private(set) var isConnecting = false
    @Published private(set) var remoteSetupAvailable: Bool?
    @Published private(set) var remoteSetupMessage: String?
    @Published private(set) var isDisconnecting = false
    @Published private(set) var isMovingConnection = false
    @Published private(set) var usesLocalServer = false
    @Published private(set) var sharesReadingPosition = false
    @Published private(set) var status = String(localized: "Not connected")
    @Published private(set) var errorMessage: String?
    @Published private(set) var pendingApprovals: [Models.Approval] = [] {
        didSet { if approvalsKnown, pendingApprovals.count != oldValue.count { reflectApprovals() } }
    }
    private var approvalsKnown = false
    private var reflection: Task<Void, Never>?
    @Published private(set) var approvingJobID: String?
    private(set) var lastReading: Models.Reading?
    @Published private(set) var lastSync: Date?
    @Published private(set) var devices: [HonbakoAutomationWorkspace.Device] = []
    @Published private(set) var joinedOtherDevices = false
    @Published private(set) var handledNotices: [HonbakoAutomationWorkspace.HandledNotice] = []
    @Published private(set) var failedApprovals: [String: String] = [:]
    @Published private(set) var isRemovingDevice = false
    @Published private(set) var pushAvailable = false
    @Published private(set) var pushAuthorized = false
    private var pushToken: String?
    private var pushTokenSent: (deviceId: String, token: String)?
    @Published private(set) var limitMessage: String?
    private(set) var limitedUntil: Date?
    private var limitAttempts = 0
    var endpoint: String { connection?.endpoint.absoluteString ?? "" }

    private let defaults = UserDefaults.standard
    private let sessionDelegate = HonbakoAutomationSessionDelegate()
    private var connection: Models.Connection?
    private var session: URLSession?
    private var pollTask: Task<Void, Never>?
    private var pollSleep: Task<Void, Error>?
    private var wakeRequested = false
    private var pollIdentity = UUID()
    private var lastSnapshotMilliseconds: Int64 = 0
    private var approvalTask: Task<Void, Never>?
    private var persistenceTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var generation = UUID()
    private var remoteAvailabilityGeneration = 0
    private var readerVisible = false
    private var stateDirty = true
    private var libraryDirty = true
    private var stateRevision: UInt64 = 0
    private var libraryRevision: UInt64 = 0
    private var cachedLibrary: [Models.LibraryItem] = []
    private var cachedSources: [Models.SourceItem] = []
    private var libraryTruncated = false
    private var sourcesTruncated = false
    private var lastStateSent = Date.distantPast
    private var lastJobSeen = Date.distantPast
    private var libraryStore: HonbakoLibraryStore?
    private var preparedBooks: [String: [HonbakoBook]] = [:]
    private var outbox: [String: Models.JobUpdate] = [:]
    private var receipts: [String: Models.ImportReceipt] = [:]
    private var isRejoining = false
    private var rejoinAttempted = false
    private var isLinkingLifetime = false
    private var lifetimeLinkAttempted = false
    private static let enabledKey = "Honbako.Automation.Enabled"
    private static let sharingKey = "Honbako.Automation.ShareReading"
    private static let readingKey = "Honbako.Automation.LastReading"
    private static let outboxKey = "Honbako.Automation.Outbox"
    private static let receiptsKey = "Honbako.Automation.Receipts"
    private static let snapshotTimeKey = "Honbako.Automation.LastSnapshotMilliseconds"
    private static let workspaceKey = "Honbako.Automation.WorkspaceID"
    private static let lifetimeLinkKey = "Honbako.Automation.LifetimeLinkedWorkspaceID"
    private static let permissionsRevisionKey = "Honbako.MCP.PermissionsRevision"
    private static let permissionsPendingKey = "Honbako.MCP.PermissionsPending"
    static var deviceName: String { UIDevice.current.model }

    private var fixtureBlocked: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--sumi-") })
        #else
        return false
        #endif
    }
    private var canPoll: Bool {
        isEnabled && connection != nil && (HonbakoRemoteMCP.availableInBuild || !usesManagedRemote) && !isMovingConnection && !isRejoining && !fixtureBlocked && UIApplication.shared.applicationState == .active
    }

    private init() {
        Self.keepEarlierChoices(in: defaults)
        if !fixtureBlocked, let saved = HonbakoAutomationCredentials.load(),
           HonbakoAutomationPolicy.endpoint(saved.endpoint.absoluteString) != nil,
           HonbakoAutomationPolicy.validIdentifier(saved.deviceId),
           HonbakoAutomationPolicy.validDeviceToken(saved.deviceToken) {
            connection = saved
        }
        isEnabled = connection != nil && defaults.bool(forKey: Self.enabledKey)
        sharesReadingPosition = defaults.bool(forKey: Self.sharingKey)
        lastSnapshotMilliseconds = (defaults.object(forKey: Self.snapshotTimeKey) as? NSNumber)?.int64Value ?? 0
        lastReading = Self.decode(Models.Reading.self, key: Self.readingKey)
        lastReading?.active = false
        loadQueues()
        observe()
        if isEnabled { status = fixtureBlocked ? String(localized: "Paused in previews") : String(localized: "Connecting to your companion…") }
        resume()
        #if DEBUG
        loadFixtureApprovals()
        #endif
        if !fixtureBlocked { Task { @MainActor in HonbakoLocalMCPServer.shared.restore() } }
    }

    private var outboxKey: String { usesLocalServer ? Self.outboxKey + ".Local" : Self.outboxKey }
    private var receiptsKey: String { usesLocalServer ? Self.receiptsKey + ".Local" : Self.receiptsKey }
    private func loadQueues() {
        outbox = Self.decode([String: Models.JobUpdate].self, key: outboxKey) ?? [:]
        receipts = Self.decode([String: Models.ImportReceipt].self, key: receiptsKey) ?? [:]
    }

    func attachLocalServer(_ local: Models.Connection) {
        if usesLocalServer, connection?.deviceToken == local.deviceToken, connection?.endpoint == local.endpoint {
            resume(); return
        }
        pause()
        session?.invalidateAndCancel(); session = nil
        usesLocalServer = true
        connection = local
        isEnabled = true
        loadQueues()
        approvalsKnown = false
        pendingApprovals = []; preparedBooks = [:]; approvingJobID = nil
        devices = []; joinedOtherDevices = false; handledNotices = []; failedApprovals = [:]
        errorMessage = nil; limitMessage = nil; limitedUntil = nil
        invalidateLibrary()
        status = String(localized: "Hosting on this iPhone").namingThisDevice
        resume()
    }

    func detachLocalServer() {
        guard usesLocalServer else { return }
        HonbakoPageCoachingService.shared.stop()
        pause()
        session?.invalidateAndCancel(); session = nil
        usesLocalServer = false
        connection = HonbakoAutomationCredentials.load().flatMap { saved in
            HonbakoAutomationPolicy.endpoint(saved.endpoint.absoluteString) != nil
                && HonbakoAutomationPolicy.validIdentifier(saved.deviceId)
                && HonbakoAutomationPolicy.validDeviceToken(saved.deviceToken) ? saved : nil
        }
        isEnabled = connection != nil && defaults.bool(forKey: Self.enabledKey)
        loadQueues()
        approvalsKnown = true
        pendingApprovals = []; preparedBooks = [:]
        reflectApprovals()
        status = isEnabled ? String(localized: "Connecting to your companion…") : String(localized: "Not connected")
        invalidateLibrary()
        resume()
    }

    func wakePolling() {
        if let pollSleep { pollSleep.cancel() } else { wakeRequested = true }
    }

    #if DEBUG
    private func loadFixtureApprovals() {
        guard ProcessInfo.processInfo.arguments.contains("--honbako-fixture-approvals") else { return }
        let now = Date.now.ISO8601Format()
        let books = (1...3).map { Models.Match(sourceId: "fixture", mangaId: "\($0)", title: "Give My Regards to Black Jack \($0)") }
        let add = Models.Job(id: "00000000-0000-4000-8000-000000000001", kind: "library.add",
            payload: .init(items: books.map { .init(sourceId: $0.sourceId, mangaId: $0.mangaId) }, idempotencyKey: "fixture-add"),
            status: "awaitingApproval", createdAt: now)
        let remove = Models.Job(id: "00000000-0000-4000-8000-000000000002", kind: "library.remove",
            payload: .init(items: [.init(sourceId: "fixture", mangaId: "9")], idempotencyKey: "fixture-remove"),
            status: "awaitingApproval", createdAt: now)
        approvalsKnown = true
        pendingApprovals = [.init(job: add, items: books),
            .init(job: remove, items: [.init(sourceId: "fixture", mangaId: "9", title: "The Bookshop Between Pages")])]
    }
    #endif
    deinit {
        pollTask?.cancel(); approvalTask?.cancel(); persistenceTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        session?.invalidateAndCancel()
    }

    func connect(endpoint value: String, code: String, name: String? = nil) async {
        guard !usesLocalServer else { return }
        guard !isConnecting, !isDisconnecting, !isMovingConnection else { return }
        guard !fixtureBlocked, UIApplication.shared.applicationState == .active else {
            errorMessage = String(localized: "Open Honbako to connect to your companion.")
            return
        }
        guard let endpoint = HonbakoAutomationPolicy.endpoint(value),
              HonbakoAutomationPolicy.validIdentifier(code.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = String(localized: "Enter your companion address and its one-time pairing code.")
            return
        }
        pause()
        isConnecting = true; errorMessage = nil
        let identity = generation
        defer { isConnecting = false }
        do {
            let name = name ?? "Honbako on \(Self.deviceName)"
            let body = Models.PairRequest(code: code.trimmingCharacters(in: .whitespacesAndNewlines), name: String(name.prefix(80)))
            let data = try await request(endpoint: endpoint, path: "api/pair", method: "POST", body: JSONEncoder().encode(body))
            let paired = try JSONDecoder().decode(Models.PairResponse.self, from: data)
            guard identity == generation, !Task.isCancelled,
                  HonbakoAutomationPolicy.validIdentifier(paired.deviceId),
                  HonbakoAutomationPolicy.validDeviceToken(paired.deviceToken) else { throw BridgeError.invalidResponse }
            let connection = Models.Connection(endpoint: endpoint, deviceId: paired.deviceId, deviceToken: paired.deviceToken)
            try HonbakoAutomationCredentials.save(connection)
            self.connection = connection
            outbox = [:]; receipts = [:]; persistQueues()
            isEnabled = true; defaults.set(true, forKey: Self.enabledKey)
            invalidateLibrary()
            persistReadingSoon()
            status = String(localized: "Connected to your companion")
        } catch {
            errorMessage = String(localized: "Couldn’t pair with your companion. Check the address, code, and Wi-Fi connection.")
            status = isEnabled ? String(localized: "Connection unavailable") : String(localized: "Not connected")
        }
        if isEnabled { resume() }
    }

    @discardableResult
    func checkRemoteAvailability() async -> Bool {
        remoteAvailabilityGeneration += 1
        let check = remoteAvailabilityGeneration
        let unavailable = String(localized: "Remote hosting isn’t available yet. You can use a local Mac connection below.")
        guard HonbakoRemoteMCP.availableInBuild else {
            remoteSetupAvailable = false
            remoteSetupMessage = String(localized: "Remote hosting is off in this build. You can use a local Mac connection.")
            return false
        }
        guard !fixtureBlocked else {
            remoteSetupAvailable = false
            remoteSetupMessage = unavailable
            return false
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 10
        let probe = URLSession(configuration: configuration, delegate: sessionDelegate, delegateQueue: nil)
        defer { probe.invalidateAndCancel() }
        do {
            let (data, response) = try await probe.data(from: managedRemoteEndpoint.appendingPathComponent("capabilities"))
            guard check == remoteAvailabilityGeneration, !Task.isCancelled else { return false }
            guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count <= 4096 else {
                remoteSetupAvailable = false
                remoteSetupMessage = switch (response as? HTTPURLResponse)?.statusCode {
                    case 503: unavailable
                    case 429: String(localized: "Honbako’s server is busy. Try again later.")
                    default: String(localized: "Couldn’t check remote hosting. Check your internet connection and try again.")
                }
                return false
            }
            let capabilities = try JSONDecoder().decode(HonbakoRemoteMCP.Capabilities.self, from: data)
            let available = capabilities.available
            pushAvailable = capabilities.push == true
            remoteSetupAvailable = available
            remoteSetupMessage = available ? nil : unavailable
            return available
        } catch {
            guard check == remoteAvailabilityGeneration, !Task.isCancelled else { return false }
            remoteSetupAvailable = false
            remoteSetupMessage = String(localized: "Couldn’t check remote hosting. Check your internet connection and try again.")
            return false
        }
    }

    var hasPausedRemote: Bool {
        usesLocalServer && defaults.bool(forKey: Self.enabledKey)
            && HonbakoAutomationCredentials.load().map { HonbakoRemoteMCP.isManaged($0.endpoint) } == true
    }
    var usesManagedRemote: Bool { connection.map { HonbakoRemoteMCP.isManaged($0.endpoint) } ?? false }
    private var usesSharedWorkspace: Bool { usesManagedRemote && defaults.string(forKey: Self.workspaceKey) != nil }

    private var managedRemoteEndpoint: URL {
        guard let connection, HonbakoRemoteMCP.isManaged(connection.endpoint) else { return HonbakoRemoteMCP.endpoint }
        return connection.endpoint
    }

    private static var unconfirmedApp: String {
        String(localized: "Apple couldn’t confirm this copy of Honbako. Check that you’re online and signed in to the App Store, then try again.")
    }

    func enableRemoteServer() async {
        guard !usesLocalServer else { return }
        guard !isConnecting, !isDisconnecting, !isMovingConnection else { return }
        guard !isEnabled else { return }
        guard remoteSetupAvailable == true else {
            errorMessage = String(localized: "Automatic remote setup is not available yet.")
            return
        }
        guard !fixtureBlocked, UIApplication.shared.applicationState == .active else { return }
        isConnecting = true; errorMessage = nil
        defer { isConnecting = false }
        guard let proof = await HonbakoRemoteAccessProof.current(asking: true) else {
            errorMessage = Self.unconfirmedApp
            return
        }
        do {
            let endpoint = proof.endpoint
            let identity = try HonbakoAutomationCredentials.remoteIdentity(endpoint: endpoint)
            let enrolled = try await enroll(endpoint: endpoint, identity: identity, proof: proof)
            let connected = Models.Connection(endpoint: endpoint, deviceId: enrolled.deviceId, deviceToken: enrolled.deviceToken)
            try HonbakoAutomationCredentials.save(connected)
            connection = connected
            outbox = [:]; receipts = [:]; persistQueues()
            isEnabled = true; defaults.set(true, forKey: Self.enabledKey)
            defaults.set(enrolled.workspaceId, forKey: Self.workspaceKey)
            defaults.set(enrolled.lifetimeLinked == true ? enrolled.workspaceId : nil, forKey: Self.lifetimeLinkKey)
            defaults.set(0, forKey: Self.permissionsRevisionKey); defaults.set(true, forKey: Self.permissionsPendingKey)
            joinedOtherDevices = enrolled.joinedOtherDevices == true
            invalidateLibrary(); persistReadingSoon()
            status = HonbakoAutomationWorkspace.enrolledStatus(joinedOtherDevices: enrolled.joinedOtherDevices)
            resume()
            await enablePushNotifications()
        } catch BridgeError.httpStatus(402) {
            errorMessage = Self.unconfirmedApp
        } catch BridgeError.httpStatus(503) {
            errorMessage = String(localized: "Automatic remote setup is not available yet. Your existing library is unchanged.")
        } catch BridgeError.refused(_, "purchase_mismatch") {
            errorMessage = String(localized: "This iPhone’s remote server belongs to a different Apple Account. Sign in with the one that turned it on, or contact jun@honbako.xyz.").namingThisDevice
        } catch BridgeError.refused(_, "device_limit") {
            errorMessage = String(localized: "Remote MCP is already on five of your devices. On one of them, remove a device you no longer use in MCP Server → Devices, then try again.")
        } catch BridgeError.rateLimited {
            errorMessage = String(localized: "Too many setup attempts. Wait a few minutes, then try again.")
        } catch {
            errorMessage = String(localized: "Couldn’t enable the remote MCP server. Try again when you’re connected to the internet.")
        }
    }

    func enablePushNotifications() async {
        guard isEnabled, usesManagedRemote, pushAvailable else { return }
        pushAuthorized = await HonbakoAutomationPush.requestAuthorization()
        if pushAuthorized { UIApplication.shared.registerForRemoteNotifications() }
    }

    private func refreshPushRegistration() async {
        guard isEnabled, usesManagedRemote else { return }
        pushAuthorized = await HonbakoAutomationPush.isAuthorized()
        if pushAuthorized { UIApplication.shared.registerForRemoteNotifications() }
    }

    func receivePushToken(_ token: Data) {
        pushToken = HonbakoAutomationPush.hex(token)
    }

    private func sendPushTokenIfNeeded(_ connection: Models.Connection) async {
        guard usesManagedRemote, let pushToken,
              pushTokenSent?.deviceId != connection.deviceId || pushTokenSent?.token != pushToken else { return }
        pushTokenSent = (connection.deviceId, pushToken)
        guard let body = try? JSONEncoder().encode(HonbakoAutomationPush.Registration(token: pushToken, environment: HonbakoAutomationPush.environment)) else { return }
        _ = try? await request(endpoint: connection.endpoint, path: "api/device/push", method: "POST", body: body, token: connection.deviceToken)
    }

    private func enroll(endpoint: URL, identity: HonbakoRemoteMCPIdentity,
                        proof: HonbakoRemoteAccessProof) async throws -> HonbakoRemoteMCP.Enrolled {
        let body = HonbakoRemoteMCP.Enrollment(installationId: identity.installationId,
            deviceSecret: identity.deviceSecret, name: Self.deviceName, appTransaction: proof.appTransaction,
            signedTransaction: proof.purchase?.signedTransaction, lifetimeTransaction: proof.purchase?.lifetimeTransaction)
        let data = try await request(endpoint: endpoint, path: "enroll", method: "POST", body: JSONEncoder().encode(body), timeout: 30)
        let enrolled = try JSONDecoder().decode(HonbakoRemoteMCP.Enrolled.self, from: data)
        guard enrolled.endpoint == endpoint, enrolled.deviceId == identity.installationId,
              HonbakoAutomationPolicy.validDeviceToken(enrolled.deviceToken),
              enrolled.workspaceId.map(HonbakoAutomationPolicy.validIdentifier) ?? true else { throw BridgeError.invalidResponse }
        return enrolled
    }

    private func linkLifetimeIfNeeded() {
        let store = HonbakoProStore.shared
        guard !isLinkingLifetime, !isRejoining, canPoll, let previous = connection,
              HonbakoAutomationWorkspace.needsLifetimeLink(managed: usesManagedRemote, enabled: isEnabled,
                workspaceId: defaults.string(forKey: Self.workspaceKey), linkedWorkspaceId: defaults.string(forKey: Self.lifetimeLinkKey),
                ownsLifetime: store.ownsLifetime, subscribed: store.hasActiveSubscription, attempted: lifetimeLinkAttempted) else { return }
        isLinkingLifetime = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isLinkingLifetime = false }
            guard let proof = await HonbakoRemoteAccessProof.current(), proof.purchase?.lifetimeTransaction != nil, proof.endpoint == previous.endpoint,
                  let identity = try? HonbakoAutomationCredentials.remoteIdentity(endpoint: previous.endpoint),
                  identity.installationId == previous.deviceId else { return }
            lifetimeLinkAttempted = true
            guard let enrolled = try? await enroll(endpoint: previous.endpoint, identity: identity, proof: proof),
                  isEnabled, connection?.deviceId == previous.deviceId, connection?.endpoint == previous.endpoint,
                  connection?.deviceToken == previous.deviceToken else { return }
            if enrolled.deviceToken != previous.deviceToken {
                let moved = Models.Connection(endpoint: previous.endpoint, deviceId: enrolled.deviceId, deviceToken: enrolled.deviceToken)
                guard (try? HonbakoAutomationCredentials.save(moved)) != nil else { return }
                pause()
                connection = moved; outbox = [:]; pendingApprovals = []; preparedBooks = [:]; persistQueues()
                approvalsKnown = true; reflectApprovals()
                defaults.set(0, forKey: Self.permissionsRevisionKey)
                defaults.set(enrolled.workspaceId, forKey: Self.workspaceKey)
                resume()
            }
            if enrolled.lifetimeLinked == true, let workspaceId = enrolled.workspaceId {
                defaults.set(workspaceId, forKey: Self.lifetimeLinkKey)
            }
        }
    }

    private func rejoinSharedWorkspaceIfNeeded() -> Bool {
        guard HonbakoAutomationWorkspace.needsRejoin(managed: usesManagedRemote, enabled: isEnabled,
                workspaceId: defaults.string(forKey: Self.workspaceKey), attempted: rejoinAttempted),
              canPoll, let previous = connection else { return false }
        rejoinAttempted = true
        pause()
        isRejoining = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { isRejoining = false; resume() }
            guard let proof = await HonbakoRemoteAccessProof.current(), proof.endpoint == previous.endpoint,
                  let identity = try? HonbakoAutomationCredentials.remoteIdentity(endpoint: previous.endpoint),
                  identity.installationId == previous.deviceId,
                  let enrolled = try? await enroll(endpoint: previous.endpoint, identity: identity, proof: proof),
                  let workspaceId = enrolled.workspaceId,
                  isEnabled, connection?.deviceId == previous.deviceId, connection?.endpoint == previous.endpoint else { return }
            let joined = Models.Connection(endpoint: previous.endpoint, deviceId: enrolled.deviceId, deviceToken: enrolled.deviceToken)
            guard (try? HonbakoAutomationCredentials.save(joined)) != nil else { return }
            if joined.deviceToken != previous.deviceToken {
                connection = joined; outbox = [:]; pendingApprovals = []; preparedBooks = [:]; persistQueues()
                approvalsKnown = true; reflectApprovals()
                defaults.set(0, forKey: Self.permissionsRevisionKey)
            }
            defaults.set(workspaceId, forKey: Self.workspaceKey)
            if enrolled.joinedOtherDevices == true {
                joinedOtherDevices = true
                status = HonbakoAutomationWorkspace.enrolledStatus(joinedOtherDevices: true)
            }
        }
        return true
    }

    func aiAuthorization(requestID: String, approved: Bool? = nil) async throws -> Data {
        try await HonbakoMCPAuthorizationGate.waitUntilActive {
            UIApplication.shared.applicationState == .active
        }
        guard let current = connection, usesManagedRemote, isEnabled else {
            throw HonbakoMCPAuthorizationError.connectionRequired
        }
        let body = HonbakoRemoteMCP.AuthorizationRequest(requestId: requestID, approved: approved)
        do {
            let data = try await request(endpoint: current.endpoint, path: "api/device/authorization", method: "POST",
                body: JSONEncoder().encode(body), token: current.deviceToken)
            guard isEnabled, connection?.deviceId == current.deviceId,
                  connection?.deviceToken == current.deviceToken, connection?.endpoint == current.endpoint else {
                throw HonbakoMCPAuthorizationError.connectionRequired
            }
            return data
        } catch BridgeError.unauthorized {
            throw HonbakoMCPAuthorizationError.connectionRequired
        } catch BridgeError.httpStatus(let status), BridgeError.refused(let status, _) {
            throw HonbakoMCPAuthorizationError.response(status: status)
        } catch is CancellationError {
            try Task.checkCancellation()
            throw HonbakoMCPAuthorizationError.inactive
        }
    }

    @discardableResult
    func moveConnection(to value: String) async -> Bool {
        guard !isMovingConnection, !isConnecting, !isDisconnecting, !usesLocalServer else { return false }
        guard isEnabled, let previous = connection else {
            errorMessage = String(localized: "Connect to your companion before moving this connection.")
            return false
        }
        guard !fixtureBlocked, UIApplication.shared.applicationState == .active else {
            errorMessage = String(localized: "Open Honbako to move this connection.")
            return false
        }
        guard approvingJobID == nil else {
            errorMessage = String(localized: "Wait for the current book addition to finish before moving the connection.")
            return false
        }
        guard let endpoint = HonbakoAutomationPolicy.endpoint(value), endpoint.scheme == "https" else {
            errorMessage = String(localized: "Enter an HTTPS companion address without a username, password, query, or fragment.")
            return false
        }
        if endpoint == previous.endpoint { errorMessage = nil; return true }

        pause()
        isMovingConnection = true
        errorMessage = nil
        status = String(localized: "Checking the new companion…")
        let identity = generation
        let pendingJobs = pendingApprovals.map(\.job)
        defer {
            isMovingConnection = false
            if isEnabled, !isConnecting, !isDisconnecting { resume() }
        }
        do {
            let moved = try await Self.prepareEndpointMove(to: endpoint.absoluteString, from: previous,
                pendingJobs: pendingJobs) { [self] candidate, token in
                    try await request(endpoint: candidate, path: "api/device/jobs", token: token)
                }
            try Task.checkCancellation()
            guard identity == generation, UIApplication.shared.applicationState == .active,
                  isEnabled, connection?.deviceId == previous.deviceId,
                  connection?.endpoint == previous.endpoint else { throw CancellationError() }
            try HonbakoAutomationCredentials.save(moved)
            connection = moved
            lastSync = nil
            lastStateSent = .distantPast
            invalidateLibrary()
            status = String(localized: "Connected to your companion")
            return true
        } catch is CancellationError {
            if identity == generation { status = String(localized: "Connection unchanged") }
        } catch {
            if identity == generation {
                errorMessage = Self.endpointMoveFailureMessage(for: error)
                status = String(localized: "Connection unchanged")
            }
        }
        return false
    }

    static func prepareEndpointMove(to value: String, from previous: Models.Connection,
                                    pendingJobs: [Models.Job] = [],
                                    probe: (URL, String) async throws -> Data) async throws -> Models.Connection {
        try Task.checkCancellation()
        guard let endpoint = HonbakoAutomationPolicy.endpoint(value), endpoint.scheme == "https",
              HonbakoAutomationPolicy.validIdentifier(previous.deviceId),
              HonbakoAutomationPolicy.validDeviceToken(previous.deviceToken) else { throw BridgeError.invalidResponse }
        let data = try await probe(endpoint, previous.deviceToken)
        try Task.checkCancellation()
        guard data.count <= 1_048_576 else { throw BridgeError.invalidResponse }
        let jobs = try JSONDecoder().decode(Models.Jobs.self, from: data).jobs
        guard jobs.count <= 100, Set(jobs.map(\.id)).count == jobs.count else { throw BridgeError.invalidResponse }
        for job in jobs { try HonbakoAutomationPolicy.validate(job) }
        let incoming = Dictionary(uniqueKeysWithValues: jobs.map { ($0.id, $0) })
        guard pendingJobs.allSatisfy({ old in
            incoming[old.id].map { $0.kind == old.kind && $0.payload == old.payload } == true
        }) else { throw BridgeError.invalidResponse }
        return Models.Connection(endpoint: endpoint, deviceId: previous.deviceId, deviceToken: previous.deviceToken)
    }

    func disconnect() async {
        guard !isDisconnecting, !usesLocalServer else { return }
        HonbakoPageCoachingService.shared.stop()
        isDisconnecting = true
        pause()
        var cleared = false
        if let connection, UIApplication.shared.applicationState == .active, !fixtureBlocked {
            cleared = (try? await request(endpoint: connection.endpoint, path: "api/device/disconnect", method: "POST",
                body: Data("{}".utf8), token: connection.deviceToken, timeout: 3)) != nil
        }
        forgetConnection()
        errorMessage = cleared ? nil : String(localized: "Disconnected on this device. Your companion was unreachable and may retain its last shared page and library snapshot until you clear them there.")
        isDisconnecting = false
    }

    func disconnectAllDevices() async {
        guard !usesLocalServer else { return }
        guard !isDisconnecting, usesManagedRemote, let connection else { return }
        HonbakoPageCoachingService.shared.stop()
        isDisconnecting = true
        pause()
        do {
            _ = try await request(endpoint: connection.endpoint, path: "api/device/disconnect-all", method: "POST",
                body: Data("{}".utf8), token: connection.deviceToken)
            forgetConnection()
            errorMessage = nil
        } catch {
            errorMessage = String(localized: "Couldn’t disconnect your devices. Check your internet connection and try again.")
        }
        isDisconnecting = false
        if isEnabled { resume() }
    }

    func removeDevice(_ id: String) async {
        guard !usesLocalServer else { return }
        guard let current = connection, usesManagedRemote, isEnabled, !isRemovingDevice else { return }
        guard id != current.deviceId else { await disconnect(); return }
        isRemovingDevice = true
        defer { isRemovingDevice = false }
        do {
            _ = try await request(endpoint: current.endpoint, path: "api/device/remove", method: "POST",
                body: JSONEncoder().encode(HonbakoAutomationWorkspace.RemoveRequest(deviceId: id)), token: current.deviceToken)
            devices.removeAll { $0.deviceId == id }
        } catch BridgeError.httpStatus(404) {
            devices.removeAll { $0.deviceId == id }
        } catch {
            errorMessage = String(localized: "Couldn’t remove that device. Check your internet connection and try again.")
        }
    }

    private func forgetConnection() {
        isEnabled = false; defaults.set(false, forKey: Self.enabledKey)
        connection = nil; HonbakoAutomationCredentials.clear()
        approvalsKnown = true
        pendingApprovals = []; preparedBooks = [:]; outbox = [:]; receipts = [:]
        reflectApprovals()
        devices = []; joinedOtherDevices = false; handledNotices = []; failedApprovals = [:]
        defaults.removeObject(forKey: Self.workspaceKey); defaults.removeObject(forKey: Self.lifetimeLinkKey)
        cachedLibrary = []; cachedSources = []; libraryStore = nil; persistQueues()
        status = String(localized: "Not connected")
        session?.invalidateAndCancel(); session = nil
    }

    static func keepEarlierChoices(in defaults: UserDefaults) {
        let done = "Honbako.MCP.KeptEarlierChoices"
        guard !defaults.bool(forKey: done) else { return }
        defaults.set(true, forKey: done)
        let keys = HonbakoAutomationWorkspace.permissionKeys.values.map { "Honbako.MCP." + $0 }
        guard defaults.bool(forKey: enabledKey) || defaults.bool(forKey: HonbakoLocalMCPServer.enabledKey)
                || (keys + [sharingKey]).contains(where: { defaults.object(forKey: $0) != nil }) else { return }
        for key in keys where defaults.object(forKey: key) == nil { defaults.set(true, forKey: key) }
    }

    static func allows(_ key: String, in defaults: UserDefaults) -> Bool {
        defaults.object(forKey: "Honbako.MCP." + key) as? Bool ?? (key == "LibraryAccess")
    }

    static func store(_ choices: [String: Bool], in defaults: UserDefaults) {
        for (field, key) in HonbakoAutomationWorkspace.permissionKeys {
            if let value = choices[field] { defaults.set(value, forKey: "Honbako.MCP." + key) }
        }
        if let reading = choices["readingRead"] { defaults.set(reading, forKey: sharingKey) }
        if let organizing = choices["readingWrite"] { defaults.set(organizing, forKey: "Honbako.MCP." + organizingKey) }
    }

    func choosePermissions(_ choices: [String: Bool]) {
        objectWillChange.send()
        if let reading = choices["readingRead"] { setSharingReading(reading) }
        Self.store(choices, in: defaults)
        markPermissionsChanged()
        HonbakoPageCoachingService.shared.refreshVisiblePage()
        invalidateState()
    }

    func setSharingReading(_ enabled: Bool) {
        guard sharesReadingPosition != enabled else { return }
        markPermissionsChanged()
        sharesReadingPosition = enabled
        if !enabled {
            outbox = outbox.filter { !$0.value.isHistoryResult }
            persistQueues()
        }
        defaults.set(enabled, forKey: Self.sharingKey)
        HonbakoPageCoachingService.shared.refreshVisiblePage()
        invalidateState()
        if enabled { persistReadingSoon() }
        else { persistenceTask?.cancel(); persistenceTask = nil }
        if canPoll {
            status = String(localized: "Updating sharing…")
            pollIdentity = UUID()
            pollTask?.cancel(); pollTask = nil
            resume()
        }
    }

    var libraryAccessAllowed: Bool { Self.allows("LibraryAccess", in: defaults) }
    var libraryChangesAllowed: Bool { Self.allows("LibraryChanges", in: defaults) }
    var sourceChangesAllowed: Bool { Self.allows("SourceChanges", in: defaults) }
    var pageAccessAllowed: Bool { Self.allows("PageAccess", in: defaults) }
    var annotationsAllowed: Bool { Self.allows("Annotations", in: defaults) }
    static let organizingKey = "ReadingChanges"
    var organizingAllowed: Bool { Self.allows(Self.organizingKey, in: defaults) }
    var localPermissions: [String: Bool] { permissions.merging(["readingWrite": organizingAllowed]) { $1 } }
    var permissions: [String: Bool] {
        ["libraryRead": libraryAccessAllowed, "readingRead": sharesReadingPosition, "pageRead": pageAccessAllowed,
         "libraryWrite": libraryChangesAllowed, "sourcesWrite": sourceChangesAllowed, "annotationsWrite": annotationsAllowed]
    }
    func setPermission(_ key: String, enabled: Bool) {
        guard ["LibraryAccess", "LibraryChanges", "SourceChanges", "PageAccess", "Annotations", Self.organizingKey].contains(key) else { return }
        objectWillChange.send()
        defaults.set(enabled, forKey: "Honbako.MCP." + key)
        markPermissionsChanged()
        invalidateState()
        if key == "PageAccess" || key == "Annotations" { HonbakoPageCoachingService.shared.refreshVisiblePage() }
        if canPoll {
            pollIdentity = UUID(); pollTask?.cancel(); pollTask = nil; resume()
        }
    }

    private func markPermissionsChanged() {
        if usesSharedWorkspace { defaults.set(true, forKey: Self.permissionsPendingKey) }
    }
    private func pushPermissions(_ connection: Models.Connection) async throws {
        let body = try JSONEncoder().encode(HonbakoAutomationWorkspace.PermissionsUpdate(permissions: permissions))
        let data = try await request(endpoint: connection.endpoint, path: "api/device/permissions", method: "POST",
            body: body, token: connection.deviceToken)
        let saved = try JSONDecoder().decode(HonbakoAutomationWorkspace.PermissionsReply.self, from: data).permissions
        defaults.set(saved.revision, forKey: Self.permissionsRevisionKey)
        if saved.values == permissions { defaults.set(false, forKey: Self.permissionsPendingKey) }
    }
    private func adoptPermissions(_ values: [String: Bool], revision: Int) {
        objectWillChange.send()
        for (field, key) in HonbakoAutomationWorkspace.permissionKeys {
            if let value = values[field] { defaults.set(value, forKey: "Honbako.MCP." + key) }
        }
        if let reading = values["readingRead"], reading != sharesReadingPosition {
            sharesReadingPosition = reading
            defaults.set(reading, forKey: Self.sharingKey)
            if !reading {
                outbox = outbox.filter { !$0.value.isHistoryResult }; persistQueues()
                persistenceTask?.cancel(); persistenceTask = nil
            } else { persistReadingSoon() }
        }
        defaults.set(revision, forKey: Self.permissionsRevisionKey)
        HonbakoPageCoachingService.shared.refreshVisiblePage()
        invalidateState()
    }
    private func applyWorkspace(_ info: HonbakoAutomationWorkspace.Info, connection: Models.Connection) async {
        devices = info.devices
        switch HonbakoAutomationWorkspace.permissionSync(server: info.permissions,
            localRevision: defaults.integer(forKey: Self.permissionsRevisionKey),
            pendingPush: defaults.bool(forKey: Self.permissionsPendingKey)) {
        case .none: break
        case .push: try? await pushPermissions(connection)
        case .adopt(let values, let revision): adoptPermissions(values, revision: revision)
        }
    }

    func updateReading(sourceId: String, mangaId: String, title: String, chapterId: String, chapterTitle: String,
                       chapterNumber: Float? = nil, volumeNumber: Float? = nil, page: Int,
                       totalPages: Int? = nil, lastVisiblePage: Int? = nil, active: Bool = true) {
        guard !fixtureBlocked,
              var reading = HonbakoAutomationPolicy.reading(sourceId: sourceId, mangaId: mangaId, title: title,
                chapterId: chapterId, chapterTitle: chapterTitle, chapterNumber: chapterNumber, volumeNumber: volumeNumber,
                page: page, totalPages: totalPages, lastVisiblePage: lastVisiblePage,
                updatedAt: Date.now.ISO8601Format(), active: active) else { return }
        readerVisible = active
        reading.active = active && UIApplication.shared.applicationState == .active
        lastReading = reading
        if isEnabled && sharesReadingPosition { invalidateState(); persistReadingSoon() }
    }

    func markReadingInactive() {
        readerVisible = false
        guard lastReading?.active == true else { return }
        lastReading?.active = false; lastReading?.updatedAt = Date.now.ISO8601Format()
        if isEnabled && sharesReadingPosition { invalidateState(); persistReadingSoon() }
    }

    func approve(jobID: String) {
        guard canPoll, approvingJobID == nil,
              let approval = pendingApprovals.first(where: { $0.id == jobID }) else { return }
        approvingJobID = jobID
        let identity = generation
        approvalTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if identity == generation { approvingJobID = nil; approvalTask = nil }
            }
            do {
                guard let connection else { throw CancellationError() }
                try await postStatus(jobID: jobID, update: .init(status: "awaitingApproval", approvalGranted: true), connection: connection)
                try check(identity)
                if let change = approval.job.payload.change, approval.isSourceChange {
                    guard sourceChangesAllowed else { throw BridgeError.invalidResponse }
                    let result = try await HonbakoAutomationSources.apply(change, target: approval.sourceTarget)
                    try check(identity)
                    HonbakoInbox.shared.recordSourceChange(action: change.action,
                        name: approval.items.first?.title ?? change.repositoryURL ?? "", seen: true)
                    invalidateLibrary()
                    try await finish(jobID, status: "completed", result: result)
                    return
                }
                guard libraryChangesAllowed else { throw BridgeError.invalidResponse }
                if approval.isRemoval {
                    var removed: [Models.Match] = [], absent: [Models.Match] = []
                    for item in approval.items {
                        try check(identity)
                        let identifier = MangaIdentifier(sourceKey: item.sourceId, mangaKey: item.mangaId)
                        guard await isSaved(identifier) else { absent.append(item); continue }
                        await Shelf.remove([identifier])
                        guard !(await isSaved(identifier)) else { throw BridgeError.importFailed }
                        removed.append(item)
                    }
                    invalidateLibrary()
                    try await finish(jobID, status: "completed", result: Models.RemoveResult(removed: removed, notPresent: absent))
                    status = String(localized: "Removed approved books")
                    return
                }
                let items = approval.job.payload.items ?? []
                let key = approval.job.payload.idempotencyKey ?? ""
                if let previous = receipts[key] {
                    guard Set(previous.requested) == Set(items) else { throw BridgeError.invalidResponse }
                    try await finish(jobID, status: "completed", result: previous.result)
                    return
                }
                guard let books = preparedBooks[jobID], books.count == items.count else { throw BridgeError.invalidResponse }
                let store = store()
                var added: [Models.Match] = [], already: [Models.Match] = []
                for book in books {
                    try check(identity)
                    guard await SourceList.shared.source(book.sourceKey) != nil else { throw BridgeError.unavailableSource }
                    let match = match(book.manga)
                    if await isSaved(book.id) { already.append(match); continue }
                    await store.add(book: book)
                    try check(identity)
                    guard await isSaved(book.id) else { throw BridgeError.importFailed }
                    HonbakoInbox.shared.recordBook(book.id, title: match.title, seen: true)
                    added.append(match)
                }
                let result = Models.AddResult(added: added, alreadyPresent: already)
                receipts[key] = .init(requested: items, result: result)
                if receipts.count > 100, let first = receipts.keys.sorted().first { receipts[first] = nil }
                persistQueues()
                invalidateLibrary()
                try await finish(jobID, status: "completed", result: result)
                status = String(localized: "Added approved books")
            } catch is CancellationError {   }
            catch BridgeError.refused(409, "already_handled") {
                if identity == generation { noteHandled(jobID, title: approval.title, by: nil) }
            } catch {
                if identity == generation {
                    failedApprovals[jobID] = approval.isSourceChange
                        ? String(localized: "Honbako couldn’t apply this source change. Check Sources: part of it may already have been applied.")
                        : String(localized: "Honbako couldn’t finish this request. Check your library: some books may already have changed.")
                    await fail(jobID, message: approval.isSourceChange
                        ? "The source change couldn’t be confirmed. Check Sources before retrying; a change may already have been applied."
                        : approval.isRemoval
                        ? "The approved books couldn’t all be removed. Some books may already have been removed. Check your library before retrying."
                        : "The approved books couldn’t all be added. Some books may already have been added. Check your library before retrying.")
                }
            }
        }
    }

    private func noteHandled(_ id: String, title: String, by device: String?) {
        removeApproval(id)
        handledNotices.removeAll { $0.id == id }
        handledNotices.insert(.init(id: id, title: title, deviceName: HonbakoAutomationWorkspace.deviceLabel(device)), at: 0)
        handledNotices = Array(handledNotices.prefix(5))
    }
    func handledNotice(for jobID: String) -> HonbakoAutomationWorkspace.HandledNotice? {
        handledNotices.first { $0.id == jobID }
    }

    func sourceName(for id: String) -> String { cachedSources.first { $0.id == id }?.name ?? id }

    func reject(jobID: String) async {
        guard canPoll, approvingJobID == nil else { return }
        removeApproval(jobID)
        outbox[jobID] = .init(status: "rejected"); persistQueues()
        await flushOutbox()
    }

    private func observe() {
        observers.append(NotificationCenter.default.addObserver(forName: HonbakoProStore.entitlementChangedNotification,
            object: nil, queue: .main) { [weak self] _ in Task { @MainActor [weak self] in
                guard let self, usesManagedRemote else { return }
                pause(); resume()
            } })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { [weak self] _ in Task { @MainActor [weak self] in
                guard let self else { return }
                if readerVisible { lastReading?.active = true }
                invalidateState(); resume()
            } })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { [weak self] _ in Task { @MainActor [weak self] in
                guard let self else { return }
                lastReading?.active = false
                persistReadingSoon()
                pause()
                session?.invalidateAndCancel(); session = nil
            } })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main) { [weak self] _ in Task { @MainActor [weak self] in
                guard let self, approvalsKnown else { return }
                await HonbakoAutomationPush.remind(waiting: pendingApprovals.count)
            } })
        for name in [Notification.Name.shelfChanged, .sourceArrived, .sourceLeft] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.invalidateLibrary() }
            })
        }
    }

    private func invalidateState() {
        stateRevision &+= 1
        stateDirty = true
    }
    private func invalidateLibrary() {
        libraryRevision &+= 1
        libraryDirty = true
        invalidateState()
    }

    private func pause() {
        generation = UUID()
        pollTask?.cancel(); pollTask = nil
        approvalTask?.cancel(); approvalTask = nil; approvingJobID = nil
    }
    private func resume() {
        linkLifetimeIfNeeded()
        guard canPoll, pollTask == nil, !rejoinSharedWorkspaceIfNeeded() else { return }
        let identity = generation
        let runIdentity = UUID()
        pollIdentity = runIdentity
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await refreshPushRegistration()
            while canPoll, identity == generation, runIdentity == pollIdentity, !Task.isCancelled {
                do { try await cycle(identity) }
                catch is CancellationError { break }
                catch BridgeError.unauthorized {
                    guard !Task.isCancelled, identity == generation, runIdentity == pollIdentity else { break }
                    if usesLocalServer { status = String(localized: "Local MCP server unavailable"); break }
                    isEnabled = false; defaults.set(false, forKey: Self.enabledKey)
                    let remote = usesManagedRemote
                    connection = nil; HonbakoAutomationCredentials.clear()
                    devices = []; joinedOtherDevices = false; defaults.removeObject(forKey: Self.workspaceKey); defaults.removeObject(forKey: Self.lifetimeLinkKey)
                    status = remote ? String(localized: "This device was removed from MCP Server. Turn on Connect Remotely to connect it again.") : String(localized: "Pair with your companion again")
                    break
                } catch BridgeError.rateLimited {
                    guard !Task.isCancelled, runIdentity == pollIdentity else { break }
                    status = limitMessage ?? status
                } catch BridgeError.httpStatus(402) {
                    guard !Task.isCancelled, identity == generation else { break }
                    status = String(localized: "Remote MCP is paused")
                    errorMessage = String(localized: "Turn Remote Access off and on again to reconnect.")
                    break
                } catch {
                    guard !Task.isCancelled, runIdentity == pollIdentity else { break }
                    status = String(localized: "Companion unavailable — waiting to reconnect")
                }
                let limit = limitedUntil?.timeIntervalSinceNow ?? 0
                let wait = wakeRequested && limit <= 0 ? 0 : max(pollInterval, limit)
                wakeRequested = false
                if wait > 0 {
                    let sleeper = Task { try await Task.sleep(for: .seconds(wait)) }
                    pollSleep = sleeper
                    _ = try? await withTaskCancellationHandler { try await sleeper.value } onCancel: { sleeper.cancel() }
                    if pollSleep == sleeper { pollSleep = nil }
                }
                if Task.isCancelled { break }
            }
            if identity == generation, runIdentity == pollIdentity { pollTask = nil }
        }
    }
    private var pollInterval: TimeInterval {
        readerVisible || !pendingApprovals.isEmpty || Date.now.timeIntervalSince(lastJobSeen) < 120 ? 3 : 10
    }
    private func check(_ identity: UUID) throws {
        guard !Task.isCancelled, identity == generation, canPoll else { throw CancellationError() }
    }
    func store() -> HonbakoLibraryStore {
        if let libraryStore { return libraryStore }
        let store = HonbakoLibraryStore(coverPreparer: { _ in }, followsChanges: false)
        libraryStore = store
        return store
    }

    private func cycle(_ identity: UUID) async throws {
        try check(identity)
        try throwIfLimited()
        guard let connection else { throw CancellationError() }
        await flushOutbox()
        try check(identity)
        await sendPushTokenIfNeeded(connection)
        try check(identity)
        if usesSharedWorkspace, defaults.bool(forKey: Self.permissionsPendingKey) {
            try? await pushPermissions(connection)
            try check(identity)
        }
        if stateDirty || Date.now.timeIntervalSince(lastStateSent) >= 15 {
            let state = try await snapshot(identity)
            let encoded = try JSONEncoder().encode(state)
            let sentRevision = stateRevision
            _ = try await request(endpoint: connection.endpoint, path: "api/device/state", method: "POST",
                body: encoded, token: connection.deviceToken)
            try check(identity)
            stateDirty = stateRevision != sentRevision || libraryDirty
            lastStateSent = .now; lastSync = .now
        }
        let data = try await request(endpoint: connection.endpoint, path: "api/device/jobs", token: connection.deviceToken)
        let decoded = try JSONDecoder().decode(Models.Jobs.self, from: data), jobs = decoded.jobs
        try check(identity)
        if !jobs.isEmpty { lastJobSeen = .now }
        HonbakoPageCoachingService.shared.receive(decoded.coaching)
        let live = Set(jobs.map(\.id))
        let answered = HonbakoAutomationWorkspace.handledElsewhere(pending: pendingApprovals.map(\.id).filter { $0 != approvingJobID },
            handled: decoded.handled ?? [], live: live)
        for approval in pendingApprovals where answered[approval.id] != nil {
            noteHandled(approval.id, title: approval.title, by: answered[approval.id])
        }
        if let workspace = decoded.workspace {
            await applyWorkspace(workspace, connection: connection)
            try check(identity)
        }
        pendingApprovals.removeAll { !live.contains($0.id) && $0.id != approvingJobID }
        preparedBooks = preparedBooks.filter { live.contains($0.key) || $0.key == approvingJobID }
        let readyJobs = jobs.filter { job in
            outbox[job.id] == nil && job.id != approvingJobID && !pendingApprovals.contains(where: { $0.id == job.id })
        }
        for job in readyJobs.prefix(10) {
            try check(identity)
            guard outbox[job.id] == nil, job.id != approvingJobID,
                  !pendingApprovals.contains(where: { $0.id == job.id }) else { continue }
            do {
                try HonbakoAutomationPolicy.validate(job)
                switch job.kind {
                case "catalog.search":
                    guard libraryAccessAllowed else { throw BridgeError.invalidResponse }
                    try await search(job, identity: identity)
                case "history.read":
                    guard sharesReadingPosition, let before = job.payload.before else { throw BridgeError.invalidResponse }
                    let result = try await LibraryDatabase.shared.container.performBackgroundTask { context in
                        try HonbakoAutomationHistory.page(offset: job.payload.offset ?? 0, limit: job.payload.limit ?? 50, before: before, context: context)
                    }
                    try check(identity)
                    guard sharesReadingPosition else { throw BridgeError.invalidResponse }
                    try await finish(job.id, status: "completed", result: result)
                case "sources.catalog":
                    guard libraryAccessAllowed else { throw BridgeError.invalidResponse }
                    let result = await HonbakoAutomationSources.catalog(offset: job.payload.offset ?? 0, limit: job.payload.limit ?? 100)
                    try check(identity)
                    guard libraryAccessAllowed else { throw BridgeError.invalidResponse }
                    try await finish(job.id, status: "completed", result: result)
                case "sources.change":
                    guard sourceChangesAllowed, let change = job.payload.change else { throw BridgeError.invalidResponse }
                    let reviewed = try await HonbakoAutomationSources.review(change)
                    try check(identity)
                    try await postStatus(jobID: job.id, update: .init(status: "awaitingApproval"), connection: connection)
                    pendingApprovals.append(.init(job: job,
                        items: [.init(sourceId: change.sourceId ?? "repository", mangaId: "source", title: reviewed.name)],
                        sourceTarget: reviewed.target))
                case "library.remove":
                    guard libraryChangesAllowed else { throw BridgeError.invalidResponse }
                    try await prepareRemoval(job, identity: identity)
                default:
                    guard libraryChangesAllowed else { throw BridgeError.invalidResponse }
                    try await prepareApproval(job, identity: identity)
                }
            } catch is CancellationError { throw CancellationError() }
            catch BridgeError.refused(409, "already_handled") { removeApproval(job.id) }
            catch HonbakoAutomationPolicy.Failure.notRepository {
                await fail(job.id, message: "This link isn't an extension repository (index.min.json, index.pb or repo.json), so nothing was asked or added. To add a missing source, call honbako_get_source_catalog, follow nextOffset, and install an extension from a repository already listed.")
            }
            catch { await fail(job.id, message: "This request is unavailable, disabled in MCP permissions, or has invalid items.") }
        }
        status = pendingApprovals.isEmpty ? String(localized: "Connected") : String(localized: "Requests are waiting for your approval")
        if !approvalsKnown { approvalsKnown = true; reflectApprovals() }
    }

    private func reflectApprovals() {
        reflection = Task { [previous = reflection] in
            await previous?.value
            await HonbakoAutomationPush.reflect(waiting: pendingApprovals.count)
        }
    }

    func currentState() async -> Models.State? {
        guard usesLocalServer, isEnabled else { return nil }
        return try? await snapshot(generation)
    }
    private func snapshot(_ identity: UUID) async throws -> Models.State {
        if libraryDirty {
            let refreshedRevision = libraryRevision
            let store = store()
            guard await store.refreshForReturn() else { throw BridgeError.invalidResponse }
            try check(identity)
            let safe = store.library.filter { HonbakoAutomationPolicy.validItem(.init(sourceId: $0.sourceKey, mangaId: $0.manga.key)) }
            cachedLibrary = safe.prefix(2000).map {
                .init(sourceId: $0.sourceKey, mangaId: $0.manga.key, title: String($0.title.prefix(500)), author: $0.author.map { String($0.prefix(500)) },
                    lastReadPage: $0.lastReadPage.flatMap { $0 >= 1 ? $0 : nil })
            }
            let sources = await SourceList.shared.sources()
            try check(identity)
            cachedSources = sources.filter { HonbakoAutomationPolicy.exportableIdentifier($0.id) }.prefix(100).map {
                .init(id: $0.id, name: String($0.name.prefix(256)), supportsSearch: true)
            }
            libraryTruncated = safe.count != store.library.count || safe.count > cachedLibrary.count
            sourcesTruncated = sources.count > cachedSources.count
            libraryDirty = libraryRevision != refreshedRevision
        }
        let accessibleLibrary = libraryAccessAllowed ? cachedLibrary : []
        let exportedLibrary = sharesReadingPosition ? accessibleLibrary : accessibleLibrary.map { book in
            var redacted = book
            redacted.lastReadPage = nil
            return redacted
        }
        var state = Models.State(generatedAt: nextSnapshotTimestamp(), library: exportedLibrary, sources: libraryAccessAllowed ? cachedSources : [],
            reading: sharesReadingPosition ? lastReading : nil, libraryTruncated: libraryTruncated, sourcesTruncated: sourcesTruncated)
        while try JSONEncoder().encode(state).count > 900_000, !state.library.isEmpty {
            state = Models.State(generatedAt: state.generatedAt, library: Array(state.library.dropLast(100)),
                sources: state.sources, reading: state.reading, libraryTruncated: true, sourcesTruncated: state.sourcesTruncated)
        }
        state.readingHistoryAccess = sharesReadingPosition
        state.automationCapabilities = Self.automationCapabilities(canManageSources: HonbakoSourceScope.externalSourcesEnabled)
        state.permissions = permissions
        return state
    }

    nonisolated static func automationCapabilities(canManageSources: Bool) -> [String] {
        canManageSources ? ["reading.history", "sources.manage", "library.remove"] : ["reading.history", "library.remove"]
    }

    private func nextSnapshotTimestamp() -> String {
        let current = Int64((Date.now.timeIntervalSince1970 * 1000).rounded(.down))
        lastSnapshotMilliseconds = max(current, lastSnapshotMilliseconds + 1)
        defaults.set(lastSnapshotMilliseconds, forKey: Self.snapshotTimeKey)
        return Date(timeIntervalSince1970: Double(lastSnapshotMilliseconds) / 1000)
            .ISO8601Format(.init(includingFractionalSeconds: true))
    }

    private func search(_ job: Models.Job, identity: UUID) async throws {
        let all = await SourceList.shared.sources()
        let requested = job.payload.sourceIds
        let sources = requested.map { ids in all.filter { ids.contains($0.id) } } ?? Array(all.prefix(20))
        var matches: [Models.Match] = [], errors: [String] = []
        if let requested, Set(requested).subtracting(all.map(\.id)).isEmpty == false { errors.append("Some requested connections are unavailable.") }
        let limit = job.payload.limit ?? 20
        for source in sources {
            try check(identity)
            do {
                let result = try await source.searchBooks(query: job.payload.query, page: 1, filters: [])
                try check(identity)
                for manga in result.entries where matches.count < limit {
                    guard manga.sourceKey == source.id, HonbakoAutomationPolicy.validItem(.init(sourceId: source.id, mangaId: manga.key)),
                          !matches.contains(where: { $0.sourceId == source.id && $0.mangaId == manga.key }) else { continue }
                    matches.append(match(manga))
                }
            } catch is CancellationError { throw CancellationError() }
            catch { errors.append("A selected connection couldn’t complete its search.") }
            if matches.count >= limit { break }
        }
        try await finish(job.id, status: "completed", result: Models.SearchResult(matches: matches, errors: errors.isEmpty ? nil : Array(errors.prefix(20))))
    }

    private func prepareApproval(_ job: Models.Job, identity: UUID) async throws {
        guard let connection, let items = job.payload.items else { throw BridgeError.invalidResponse }
        try await postStatus(jobID: job.id, update: .init(status: "awaitingApproval"), connection: connection)
        var books: [HonbakoBook] = []
        for item in items {
            try check(identity)
            guard let source = await SourceList.shared.source(item.sourceId) else { throw BridgeError.unavailableSource }
            let requested = HonbakoKit.Manga(sourceKey: item.sourceId, key: item.mangaId, title: "")
            let detailed = try await source.refreshBook(manga: requested, needsDetails: true, needsChapters: true)
            try check(identity)
            guard detailed.sourceKey == item.sourceId, detailed.key == item.mangaId else { throw BridgeError.invalidResponse }
            books.append(HonbakoBook(manga: detailed))
        }
        preparedBooks[job.id] = books
        pendingApprovals.append(.init(job: job, items: books.map { match($0.manga) }))
    }
    private func prepareRemoval(_ job: Models.Job, identity: UUID) async throws {
        guard let connection, let items = job.payload.items else { throw BridgeError.invalidResponse }
        let titles = Dictionary(cachedLibrary.map { (Models.Item(sourceId: $0.sourceId, mangaId: $0.mangaId), $0) },
            uniquingKeysWith: { first, _ in first })
        try await postStatus(jobID: job.id, update: .init(status: "awaitingApproval"), connection: connection)
        try check(identity)
        pendingApprovals.append(.init(job: job, items: items.map { item in
            .init(sourceId: item.sourceId, mangaId: item.mangaId, title: titles[item]?.title ?? item.mangaId, author: titles[item]?.author)
        }))
    }
    private func match(_ manga: HonbakoKit.Manga) -> Models.Match {
        let title = manga.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(sourceId: manga.sourceKey, mangaId: manga.key, title: String((title.isEmpty ? manga.key : title).prefix(500)),
            author: manga.authors.map { String($0.joined(separator: ", ").prefix(500)) })
    }
    private func isSaved(_ identifier: MangaIdentifier) async -> Bool {
        await LibraryDatabase.shared.container.offMain { context in
            context.book(identifier).isOnShelf
        }
    }
    private func removeApproval(_ id: String) {
        pendingApprovals.removeAll { $0.id == id }; preparedBooks[id] = nil
    }
    private func finish<T: Encodable>(_ id: String, status: String, result: T) async throws {
        outbox[id] = .init(status: status, result: try .encoding(result))
        removeApproval(id); persistQueues()
        await flushOutbox()
    }
    private func fail(_ id: String, message: String) async {
        guard HonbakoAutomationPolicy.validIdentifier(id), canPoll else { return }
        outbox[id] = .init(status: "failed", error: message)
        removeApproval(id); persistQueues()
        await flushOutbox()
    }
    private func flushOutbox() async {
        guard canPoll, let connection else { return }
        let identity = generation
        for (id, update) in outbox {
            do {
                try await postStatus(jobID: id, update: update, connection: connection)
                guard !Task.isCancelled, identity == generation, canPoll else { break }
                outbox[id] = nil; persistQueues()
            } catch BridgeError.conflict, BridgeError.refused(409, _) {
                guard !Task.isCancelled, identity == generation, canPoll else { break }
                outbox[id] = nil; persistQueues()
            } catch BridgeError.httpStatus(let status) {
                guard !Task.isCancelled, identity == generation, canPoll else { break }
                switch HonbakoAutomationOutbox.disposition(status: status, update: update) {
                case .retry: return
                case .drop: outbox[id] = nil
                case .fail(let message): outbox[id] = .init(status: "failed", error: message)
                }
                persistQueues()
            } catch { break }
        }
    }
    private func postStatus(jobID: String, update: Models.JobUpdate, connection: Models.Connection) async throws {
        guard HonbakoAutomationPolicy.validIdentifier(jobID) else { throw BridgeError.invalidResponse }
        _ = try await request(endpoint: connection.endpoint, path: "api/device/jobs/\(jobID)/status", method: "POST",
            body: JSONEncoder().encode(update), token: connection.deviceToken)
    }
    private func request(endpoint: URL, path: String, method: String = "GET", body: Data? = nil,
                         token: String? = nil, timeout: TimeInterval = 10) async throws -> Data {
        guard !fixtureBlocked, UIApplication.shared.applicationState == .active,
              isEnabled || isConnecting || isDisconnecting else { throw CancellationError() }
        if session == nil {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false; configuration.urlCredentialStorage = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = 10; configuration.timeoutIntervalForResource = 15
            session = URLSession(configuration: configuration, delegate: sessionDelegate, delegateQueue: nil)
        }
        guard let session, let checkedEndpoint = HonbakoAutomationPolicy.endpoint(endpoint.absoluteString),
              token.map(HonbakoAutomationPolicy.validDeviceToken) ?? true else { throw BridgeError.invalidResponse }
        var request = URLRequest(url: checkedEndpoint.appendingPathComponent(path))
        request.httpMethod = method; request.httpBody = body; request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, data.count <= 1_048_576 else { throw BridgeError.invalidResponse }
        if response.statusCode == 401 { throw BridgeError.unauthorized }
        let code = try? JSONDecoder().decode(ErrorBody.self, from: data).error.code
        if response.statusCode == 429, code != "device_limit" {
            noteRateLimit(retryAfter: HonbakoAutomationRateLimit.retryAfter(response.value(forHTTPHeaderField: "Retry-After"), now: .now))
            throw BridgeError.rateLimited
        }
        if [409, 429].contains(response.statusCode), let code, ["purchase_mismatch", "device_limit", "already_handled"].contains(code) {
            throw BridgeError.refused(response.statusCode, code)
        }
        if response.statusCode == 409 { throw BridgeError.conflict }
        guard (200...299).contains(response.statusCode) else { throw BridgeError.httpStatus(response.statusCode) }
        limitAttempts = 0
        if let limitedUntil, limitedUntil <= .now { self.limitedUntil = nil; limitMessage = nil }
        return data
    }
    private func noteRateLimit(retryAfter: TimeInterval?) {
        limitAttempts += 1
        let now = Date.now, until = now.addingTimeInterval(HonbakoAutomationRateLimit.delay(retryAfter: retryAfter, attempt: limitAttempts))
        let resume = max(limitedUntil ?? until, until)
        limitedUntil = resume
        limitMessage = HonbakoAutomationRateLimit.message(resumeAt: resume, now: now)
    }
    private func throwIfLimited() throws {
        if let limitedUntil, limitedUntil > .now { throw BridgeError.rateLimited }
    }
    var coachingConnectionIdentity: String? {
        connection.map { "\($0.deviceId)|\($0.endpoint.absoluteString)" }
    }

    func coachingRequest(path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        let allowed = ["api/device/coaching", "api/device/coaching/revoke", "api/device/coaching/pause"]
        guard allowed.contains(path), let current = connection, isEnabled, !isConnecting, !isDisconnecting else {
            throw BridgeError.invalidResponse
        }
        try throwIfLimited()
        let data: Data
        do {
            data = try await request(endpoint: current.endpoint, path: path, method: method, body: body, token: current.deviceToken)
        } catch BridgeError.httpStatus(410) {
            throw HonbakoPageCoachingService.CoachingError.sessionClosed
        }
        guard connection?.deviceId == current.deviceId, connection?.deviceToken == current.deviceToken,
              connection?.endpoint == current.endpoint else { throw CancellationError() }
        return data
    }

    private func persistQueues() {
        if let data = try? JSONEncoder().encode(outbox) { defaults.set(data, forKey: outboxKey) }
        if let data = try? JSONEncoder().encode(receipts) { defaults.set(data, forKey: receiptsKey) }
    }
    private func persistReadingSoon() {
        guard isEnabled, sharesReadingPosition else { return }
        persistenceTask?.cancel()
        persistenceTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            guard let self, isEnabled, sharesReadingPosition,
                  let reading = lastReading, let data = try? JSONEncoder().encode(reading) else { return }
            defaults.set(data, forKey: Self.readingKey)
        }
    }
    private static func decode<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
    static func endpointMoveFailureMessage(for error: Error) -> String {
        let reason: String
        switch error {
        case BridgeError.unauthorized:
            reason = String(localized: "The server does not recognize this phone’s existing pairing (HTTP 401). Its saved pairing must be migrated before moving.")
        case BridgeError.httpStatus(let status):
            if status == 404 {
                reason = String(localized: "The phone endpoint was not found (HTTP 404). Enter the server’s base HTTPS address without /mcp.")
            } else {
                reason = String(localized: "The server rejected the connection check (HTTP \(status)).")
            }
        case let network as URLError:
            if network.code == .timedOut {
                reason = String(localized: "The connection check timed out. Keep Honbako open and check that the server is reachable from this phone.")
            } else {
                let code = String(network.code.rawValue)
                reason = String(localized: "The phone could not reach the server (network error \(code)).")
            }
        case is DecodingError:
            reason = String(localized: "The address did not return a valid Honbako phone response. Use the server’s base HTTPS address without /mcp.")
        default:
            reason = String(localized: "The server response did not match this pairing or its pending requests.")
        }
        return reason + " " + String(localized: "Your existing connection is unchanged.")
    }

    private enum BridgeError: Error {
        case invalidResponse, unauthorized, conflict, unavailableSource, importFailed, httpStatus(Int)
        case refused(Int, String)
        case rateLimited
    }
    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }
}
