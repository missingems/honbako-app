import Darwin
import Foundation
import Network
import Security
import UIKit
import UniformTypeIdentifiers

@MainActor
final class HonbakoLocalMCPServer: ObservableObject {
    static let shared = HonbakoLocalMCPServer()
    static let port: UInt16 = 43190
    static let bonjourType = "_honbako-mcp._tcp"

    enum Phase: Equatable { case off, starting, listening, paused, failed(String) }
    @Published private(set) var isOn = false
    @Published private(set) var phase = Phase.off
    @Published private(set) var addresses: [String] = []
    @Published private(set) var lastRequestAt: Date?
    @Published private(set) var lastClient: String?
    @Published private(set) var token: String?

    private let defaults = UserDefaults.standard
    static let enabledKey = "Honbako.LocalMCP.Enabled"
    private static let deviceKey = "Honbako.LocalMCP.DeviceID"
    private var http: HonbakoLocalMCPHTTP?
    private var store: HonbakoLocalMCPStore?
    private var deviceToken = ""
    private var pathMonitor: NWPathMonitor?
    private var observers: [NSObjectProtocol] = []
    private var failures = HonbakoLocalMCPRateLimiter(limit: 20, window: 600)
    private var requests = HonbakoLocalMCPRateLimiter(limit: 600, window: 60)

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.suspend() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.resumeIfOn() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.resumeIfOn() }
        })
    }

    func restore() {
        guard defaults.bool(forKey: Self.enabledKey), !isOn else { return }
        isOn = true
        token = Self.loadToken()
        resumeIfOn()
    }

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        defaults.set(on, forKey: Self.enabledKey)
        if on {
            token = Self.loadToken() ?? Self.createToken()
            resumeIfOn()
        } else {
            stopListening(phase: .off)
            store?.clear(); store = nil
            HonbakoAutomationService.shared.detachLocalServer()
        }
    }

    func resetToken() {
        Self.deleteToken()
        token = Self.createToken()
    }

    var mcpURLs: [String] {
        guard let token else { return [] }
        return addresses.map { "http://\($0):\(Self.port)/mcp/\(token)" }
    }
    var primaryURL: String? { mcpURLs.first }

    static let copiedAddressLifetime: TimeInterval = 180

    static func pasteboardOptions(now: Date = .now) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: now.addingTimeInterval(copiedAddressLifetime)]
    }

    func copyPrimaryURL(to pasteboard: UIPasteboard = .general) {
        guard let url = primaryURL else { return }
        pasteboard.setItems([[UTType.utf8PlainText.identifier: url]], options: Self.pasteboardOptions())
    }

    private func resumeIfOn() {
        guard isOn, UIApplication.shared.applicationState != .background else { return }
        guard let token else { phase = .failed("Couldn’t read the AI key from the Keychain."); return }
        _ = token
        if store == nil {
            store = HonbakoLocalMCPStore(deviceId: Self.deviceID(), deviceName: HonbakoAutomationService.deviceName, jobsFile: Self.jobsFile())
            store?.permissions = { HonbakoAutomationService.shared.localPermissions }
            store?.current = { await HonbakoAutomationService.shared.currentState() }
            store?.nudge = { HonbakoAutomationService.shared.wakePolling() }
        }
        if deviceToken.isEmpty { deviceToken = Self.randomToken() }
        startMonitoring()
        if http == nil {
            phase = .starting
            let http = HonbakoLocalMCPHTTP(handler: { [weak self] request in
                await self?.handle(request) ?? HonbakoLocalMCPHTTP.error(503, code: "unavailable", message: "Honbako is not serving")
            }, onState: { [weak self] state in
                Task { @MainActor [weak self] in self?.listenerChanged(state) }
            })
            self.http = http
            http.start(port: Self.port, service: .init(name: "Honbako", type: Self.bonjourType))
        }
        let local = HonbakoAutomationModels.Connection(endpoint: URL(string: "http://127.0.0.1:\(Self.port)")!,
            deviceId: Self.deviceID(), deviceToken: deviceToken)
        HonbakoAutomationService.shared.attachLocalServer(local)
    }

    private func suspend() {
        guard isOn else { return }
        stopListening(phase: .paused)
    }

    private func stopListening(phase: Phase) {
        http?.stop(); http = nil
        pathMonitor?.cancel(); pathMonitor = nil
        self.phase = phase
    }

    private func listenerChanged(_ state: HonbakoLocalMCPHTTP.State) {
        guard isOn, http != nil else { return }
        switch state {
        case .starting: phase = .starting
        case .ready: phase = .listening; refreshAddresses()
        case .failed(let message): phase = .failed(message)
        case .stopped: break
        }
    }

    private func startMonitoring() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in Task { @MainActor [weak self] in self?.refreshAddresses() } }
        monitor.start(queue: .main)
        pathMonitor = monitor
        refreshAddresses()
    }

    private func refreshAddresses() { addresses = Self.localAddresses() }

    private func handle(_ request: HonbakoLocalMCPHTTP.Request) async -> HonbakoLocalMCPHTTP.Response {
        let agent = request.headers["user-agent"].map { String($0.prefix { $0 != " " }.prefix(40)) } ?? ""
        let source = request.fromLoopback || addresses.contains(request.peer) ? HonbakoAutomationService.deviceName : request.peer
        let client = agent.isEmpty ? source : "\(source) · \(agent)"
        guard let store, isOn else { return HonbakoLocalMCPHTTP.error(503, code: "unavailable", message: "Local MCP is off") }
        guard allowedHost(request.headers["host"]) else {
            return HonbakoLocalMCPHTTP.error(403, code: "host_rejected", message: "Host is not this iPhone")
        }
        if let origin = request.headers["origin"], origin != "http://\(request.headers["host"] ?? "")" {
            return HonbakoLocalMCPHTTP.error(403, code: "origin_rejected", message: "Origin not allowed")
        }
        let path = String(request.path.prefix { $0 != "?" })
        let header = request.headers["authorization"].flatMap { value -> String? in
            value.hasPrefix("Bearer ") ? String(value.dropFirst(7)) : nil
        }
        let bearer = header ?? ""

        if path == "/mcp" || path.hasPrefix("/mcp/") {
            let inPath = path.hasPrefix("/mcp/") ? String(path.dropFirst(5)) : ""
            let key = Self.limiterKey(request)
            guard requests.allow(key) else {
                return HonbakoLocalMCPHTTP.error(429, code: "rate_limited", message: "Too many requests; retry later")
            }
            guard let token, Self.equal(bearer, token) || Self.equal(inPath, token) else {
                guard failures.allow(key) else {
                    return HonbakoLocalMCPHTTP.error(429, code: "rate_limited", message: "Too many failed attempts; retry later")
                }
                var response = HonbakoLocalMCPHTTP.error(401, code: "unauthorized", message: "MCP bearer credential required")
                response.headers["WWW-Authenticate"] = "Bearer realm=\"honbako\""
                return response
            }
            guard request.method == "POST" else {
                var response = HonbakoLocalMCPHTTP.error(405, code: "method_not_allowed", message: "This stateless MCP endpoint accepts POST requests")
                response.headers["Allow"] = "POST"
                return response
            }
            lastRequestAt = .now; lastClient = client
            return await HonbakoLocalMCPProtocol.handle(request.body, store: store)
        }

        guard path.hasPrefix("/api/device/"), request.fromLoopback, Self.equal(bearer, deviceToken) else {
            return HonbakoLocalMCPHTTP.error(404, code: "not_found", message: "Endpoint not found")
        }
        var snapshot: HonbakoAutomationModels.State?
        if request.method == "POST", path == "/api/device/state" {
            snapshot = await HonbakoLocalMCPProtocol.offMain { [body = request.body] in
                try? JSONDecoder().decode(HonbakoAutomationModels.State.self, from: body)
            }
        }
        do {
            let value: HonbakoAutomationJSON
            switch (request.method, path) {
            case ("POST", "/api/device/state"): value = try store.updateSnapshot(decoded: snapshot)
            case ("GET", "/api/device/jobs"): value = store.deviceJobs()
            case ("GET", "/api/device/coaching"): value = store.deviceCoaching()
            case ("POST", "/api/device/coaching"): value = try store.publishCoaching(request.body)
            case ("POST", "/api/device/coaching/pause"): value = try store.pauseCoaching(request.body)
            case ("POST", "/api/device/coaching/revoke"): value = try store.revokeCoaching(request.body)
            case ("POST", "/api/device/disconnect"): value = .object(["ok": .bool(true)])
            case ("POST", _) where path.hasPrefix("/api/device/jobs/") && path.hasSuffix("/status"):
                let id = path.dropFirst("/api/device/jobs/".count).dropLast("/status".count)
                value = try store.updateJob(id: String(id), body: request.body)
            default: return HonbakoLocalMCPHTTP.error(404, code: "not_found", message: "Endpoint not found")
            }
            return await HonbakoLocalMCPProtocol.offMain { HonbakoLocalMCPHTTP.json(200, value) }
        } catch let failure as HonbakoLocalMCPStore.Failure {
            return HonbakoLocalMCPHTTP.error(failure.status, code: failure.code, message: failure.message)
        } catch {
            return HonbakoLocalMCPHTTP.error(500, code: "internal_error", message: "The request could not be completed")
        }
    }

    private func allowedHost(_ header: String?) -> Bool {
        guard let header else { return false }
        var host = header
        if host.hasPrefix("["), let close = host.firstIndex(of: "]") { host = String(host[host.index(after: host.startIndex)..<close]) }
        else if let colon = host.lastIndex(of: ":"), host.filter({ $0 == ":" }).count == 1 { host = String(host[..<colon]) }
        host = host.lowercased()
        return ["127.0.0.1", "localhost", "::1"].contains(host) || addresses.contains(host)
            || (host.hasSuffix(".local") && host.count > 6)
    }

    static func limiterKey(_ request: HonbakoLocalMCPHTTP.Request) -> String {
        if request.fromLoopback { return "loopback" }
        return request.peer.isEmpty ? "unknown-peer" : "peer:" + request.peer.lowercased()
    }

    private static func deviceID() -> String {
        if let saved = UserDefaults.standard.string(forKey: deviceKey), UUID(uuidString: saved) != nil { return saved }
        let id = UUID().uuidString.lowercased()
        UserDefaults.standard.set(id, forKey: deviceKey)
        return id
    }
    private static func jobsFile() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("HonbakoLocalMCP", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("jobs.json")
    }
    static func localAddresses() -> [String] {
        var result: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  (entry.ifa_flags & UInt32(IFF_UP)) != 0, (entry.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let text = String(cString: host)
            if !text.hasPrefix("169.254."), !result.contains(text) { result.append(text) }
        }
        return result
    }

    private static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64ForAddresses
    }
    private static func equal(_ a: String, _ b: String) -> Bool {
        let left = Array(a.utf8), right = Array(b.utf8)
        guard left.count == right.count, !left.isEmpty else { return false }
        return zip(left, right).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static var tokenQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Honbako") + ".automation",
         kSecAttrAccount as String: "local-mcp-token"]
    }
    private static func loadToken() -> String? {
        var query = tokenQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
    private static func createToken() -> String? {
        let token = randomToken()
        var item = tokenQuery
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess ? token : nil
    }
    private static func deleteToken() { SecItemDelete(tokenQuery as CFDictionary) }
}

struct HonbakoLocalMCPRateLimiter {
    let limit: Int
    let window: TimeInterval
    var capacity = 256
    private(set) var entries: [String: (count: Int, since: Date)] = [:]

    init(limit: Int, window: TimeInterval, capacity: Int = 256) {
        self.limit = limit
        self.window = window
        self.capacity = capacity
    }

    mutating func allow(_ key: String, now: Date = .now) -> Bool {
        entries = entries.filter { now.timeIntervalSince($0.value.since) <= window }
        var entry = entries[key] ?? (0, now)
        entry.count += 1
        if entries[key] == nil, entries.count >= capacity {
            let evictable = entries.filter { $0.key != "loopback" }.sorted { $0.value.since < $1.value.since }
            for (name, _) in evictable.prefix(entries.count - capacity + 1) { entries[name] = nil }
        }
        entries[key] = entry
        return entry.count <= limit
    }
}

enum HonbakoLocalMCPProtocol {
    typealias J = HonbakoAutomationJSON
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static let definitions: (instructions: String, tools: J) = {
        guard case .object(let root)? = try? JSONDecoder().decode(J.self, from: Data(HonbakoLocalMCPTools.json.utf8)),
              let instructions = root["instructions"]?.string, case .array(let tools)? = root["tools"],
              case .array(let reader)? = try? JSONDecoder().decode(J.self, from: Data(HonbakoMCPReaderTools.json.utf8)) else { return ("", .array([])) }
        return (instructions + " " + HonbakoMCPReaderTools.instructions, .array(tools + reader))
    }()

    static func handle(_ body: Data, store: HonbakoLocalMCPStore) async -> HonbakoLocalMCPHTTP.Response {
        let answer = await answer(to: offMain { try? JSONDecoder().decode(J.self, from: body) }, store: store)
        return await offMain { encode(answer) }
    }

    static func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated, operation: work).value
    }

    private enum Answer: Sendable {
        case accepted
        case reply(J, result: J?, error: Int?, message: String?)
    }

    private static func encode(_ answer: Answer) -> HonbakoLocalMCPHTTP.Response {
        switch answer {
        case .accepted: .init(status: 202, body: Data())
        case .reply(let id, let result, let code, let message):
            reply(id, result: result, error: code.map { ($0, message ?? "") })
        }
    }

    private static func answer(to decoded: J?, store: HonbakoLocalMCPStore) async -> Answer {
        func reply(_ id: J, result: J? = nil, error: (Int, String)? = nil) -> Answer {
            .reply(id, result: result, error: error?.0, message: error?.1)
        }
        guard case .object(let message)? = decoded, message["jsonrpc"] == .string("2.0"),
              let method = message["method"]?.string else {
            return reply(.null, error: (-32600, "Invalid request"))
        }
        guard let id = message["id"], id != .null else {
            return .accepted
        }
        let params: [String: J] = if case .object(let value)? = message["params"] { value } else { [:] }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"]?.string ?? supportedVersions[0]
            return reply(id, result: .object([
                "protocolVersion": .string(supportedVersions.contains(asked) ? asked : supportedVersions[0]),
                "capabilities": .object(["tools": .object(["listChanged": .bool(false)])]),
                "serverInfo": .object(["name": .string("honbako"), "title": .string("Honbako"), "version": .string("0.2.0")]),
                "instructions": .string(definitions.instructions)]))
        case "ping": return reply(id, result: .object([:]))
        case "tools/list": return reply(id, result: .object(["tools": definitions.tools]))
        case "tools/call":
            guard let name = params["name"]?.string else { return reply(id, error: (-32602, "Missing tool name")) }
            let arguments: [String: J] = if case .object(let value)? = params["arguments"] { value } else { [:] }
            do {
                let result = try await store.call(name, arguments)
                if case .object(let fields) = result, fields["content"] != nil { return reply(id, result: result) }
                let text = await offMain { String(data: (try? JSONEncoder().encode(result)) ?? Data(), encoding: .utf8) ?? "{}" }
                return reply(id, result: .object(["content": .array([.object(["type": .string("text"), "text": .string(text)])]),
                    "structuredContent": result]))
            } catch let failure as HonbakoLocalMCPStore.Failure {
                if failure.code == "unknown_tool" { return reply(id, error: (-32602, "Unknown tool: \(name)")) }
                let text = #"{"error":"\#(failure.code)","message":"\#(failure.message.replacingOccurrences(of: "\"", with: "'"))"}"#
                return reply(id, result: .object(["isError": .bool(true), "content": .array([.object(["type": .string("text"), "text": .string(text)])])]))
            } catch {
                return reply(id, result: .object(["isError": .bool(true), "content": .array([.object(["type": .string("text"),
                    "text": .string(#"{"error":"request_failed","message":"Honbako request could not be completed"}"#)])])]))
            }
        default:
            return reply(id, error: (-32601, "Method not found"))
        }
    }

    private static func reply(_ id: J, result: J? = nil, error: (Int, String)? = nil) -> HonbakoLocalMCPHTTP.Response {
        var fields: [String: J] = ["jsonrpc": .string("2.0"), "id": id]
        if let error { fields["error"] = .object(["code": .number(Double(error.0)), "message": .string(error.1)]) }
        else { fields["result"] = result ?? .object([:]) }
        return HonbakoLocalMCPHTTP.json(200, .object(fields))
    }
}
