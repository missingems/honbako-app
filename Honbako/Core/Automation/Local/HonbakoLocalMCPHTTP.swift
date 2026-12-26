import Foundation
import Network

final class HonbakoLocalMCPHTTP: @unchecked Sendable {
    struct Request: Sendable {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
        let fromLoopback: Bool
        var peer = ""
    }
    struct Response: Sendable {
        var status: Int
        var body: Data
        var contentType = "application/json; charset=utf-8"
        var headers: [String: String] = [:]
    }
    enum State: Equatable { case starting, ready(port: UInt16), failed(String), stopped }

    static let maximumBody = 1_048_576
    private static let maximumHeader = 16_384
    private let queue = DispatchQueue(label: "Honbako.LocalMCP.HTTP")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let handler: @Sendable (Request) async -> Response
    private let onState: @Sendable (State) -> Void

    init(handler: @escaping @Sendable (Request) async -> Response, onState: @escaping @Sendable (State) -> Void) {
        self.handler = handler
        self.onState = onState
    }

    func start(port: UInt16, service: NWListener.Service?) {
        queue.async { [self] in
            stopLocked()
            let parameters = Self.listenerParameters()
            do {
                let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
                listener.service = service
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    guard let self, let listener else { return }
                    switch state {
                    case .ready: onState(.ready(port: listener.port?.rawValue ?? port))
                    case .failed(let error): onState(.failed(error.localizedDescription)); listener.cancel()
                    case .waiting(let error): onState(.failed(error.localizedDescription))
                    case .cancelled: onState(.stopped)
                    default: break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                self.listener = listener
                onState(.starting)
                listener.start(queue: queue)
            } catch {
                onState(.failed(error.localizedDescription))
            }
        }
    }

    static func listenerParameters() -> NWParameters {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.includePeerToPeer = false
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    func stop() { queue.async { [self] in stopLocked() } }

    private func stopLocked() {
        listener?.cancel(); listener = nil
        connections.values.forEach { $0.cancel() }
        connections.removeAll()
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < 16 else { connection.cancel(); return }
        if connection.currentPath?.usesInterfaceType(.cellular) == true { connection.cancel(); return }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.queue.async { self?.connections[id] = nil }
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 30) { [weak connection] in connection?.cancel() }
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch Self.parse(buffer, loopback: Self.isLoopback(connection.endpoint), peer: Self.address(connection.endpoint)) {
            case .incomplete where error == nil && !complete:
                receive(connection, buffer: buffer)
            case .incomplete:
                connection.cancel()
            case .invalid(let status, let code):
                send(connection, Self.error(status, code: code, message: "The request could not be read"))
            case .request(let request):
                let handler = handler
                Task {
                    let response = await handler(request)
                    self.queue.async { self.send(connection, response) }
                }
            }
        }
    }

    private func send(_ connection: NWConnection, _ response: Response) {
        var head = "HTTP/1.1 \(response.status) \(Self.reason(response.status))\r\n"
        var headers = response.headers
        headers["Content-Type"] = response.contentType
        headers["Content-Length"] = String(response.body.count)
        headers["Cache-Control"] = "no-store"
        headers["X-Content-Type-Options"] = "nosniff"
        headers["Connection"] = "close"
        for (name, value) in headers.sorted(by: { $0.key < $1.key }) { head += "\(name): \(value)\r\n" }
        head += "\r\n"
        connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
    }

    private enum Parsed { case incomplete, invalid(Int, String), request(Request) }

    private static func parse(_ data: Data, loopback: Bool, peer: String) -> Parsed {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maximumHeader ? .invalid(431, "headers_too_large") : .incomplete
        }
        guard end.lowerBound <= maximumHeader,
              let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return .invalid(400, "invalid_request") }
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: false)
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .invalid(400, "invalid_request") }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid(400, "invalid_request") }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, headers[name] == nil else { return .invalid(400, "invalid_request") }
            headers[name] = value
        }
        if headers["transfer-encoding"] != nil { return .invalid(411, "length_required") }
        let length = headers["content-length"].map { Int($0) } ?? 0
        guard let length, length >= 0 else { return .invalid(400, "invalid_request") }
        guard length <= maximumBody else { return .invalid(413, "body_too_large") }
        let bodyStart = end.upperBound
        guard data.count - (bodyStart - data.startIndex) >= length else { return .incomplete }
        let body = Data(data[bodyStart..<(bodyStart + length)])
        return .request(.init(method: String(start[0]), path: String(start[1]), headers: headers, body: body, fromLoopback: loopback, peer: peer))
    }

    private static func address(_ endpoint: NWEndpoint) -> String {
        guard case .hostPort(let host, _) = endpoint else { return "" }
        var text = "\(host)"
        if let scope = text.firstIndex(of: "%") { text = String(text[..<scope]) }
        if text.lowercased().hasPrefix("::ffff:"), text.contains(".") { text = String(text.dropFirst(7)) }
        return text
    }

    private static func isLoopback(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return address.isLoopback
        case .ipv6(let address):
            if address.isLoopback { return true }
            let bytes = [UInt8](address.rawValue)
            return bytes.count == 16 && bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127
        default: return false
        }
    }

    static func json(_ status: Int, _ value: HonbakoAutomationJSON) -> Response {
        .init(status: status, body: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8))
    }
    static func error(_ status: Int, code: String, message: String) -> Response {
        json(status, .object(["error": .object(["code": .string(code), "message": .string(message)])]))
    }
    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 202: "Accepted"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 409: "Conflict"
        case 410: "Gone"
        case 411: "Length Required"
        case 413: "Content Too Large"
        case 415: "Unsupported Media Type"
        case 429: "Too Many Requests"
        case 431: "Request Header Fields Too Large"
        case 503: "Service Unavailable"
        default: "Error"
        }
    }
}
