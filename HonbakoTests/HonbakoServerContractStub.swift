@testable import Honbako
import Foundation
import HonbakoKit
import Testing

final class ContractServer: @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int = 200
        var body = Data()
        var headers: [String: String] = ["Content-Type": "application/json; charset=utf-8"]
        var when: (@Sendable () -> Bool)?

        func when(_ condition: @escaping @Sendable () -> Bool) -> Reply {
            var reply = self
            reply.when = condition
            return reply
        }

        static func json(_ text: String, status: Int = 200) -> Reply {
            .init(status: status, body: Data(text.utf8))
        }

        static func fixture(_ name: String, status: Int = 200) -> Reply {
            .init(status: status, body: ContractFixtures.data(name))
        }

        static func empty(status: Int = 200) -> Reply {
            .init(status: status, body: Data(), headers: [:])
        }
    }

    struct Request: Sendable, CustomStringConvertible {
        let method: String
        let url: URL
        let headers: [String: String]
        let body: Data?

        var path: String { URLComponents(url: url, resolvingAgainstBaseURL: false)?.path ?? url.path }
        var query: String? { URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery }
        var queryItems: [URLQueryItem] { URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        var target: String { query.map { "\(path)?\($0)" } ?? path }
        var line: String { "\(method) \(target)" }

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }

        var json: Any? { body.flatMap { try? JSONSerialization.jsonObject(with: $0, options: [.fragmentsAllowed]) } }

        var description: String { line }
    }

    typealias Handler = @Sendable (Request) -> Reply?

    let host: String
    var origin: String { "http://\(host)" }
    private let lock = NSLock()
    private var recorded: [Request] = []
    private var handler: Handler

    init(_ name: String, handler: @escaping Handler) {
        host = "\(name)-\(UUID().uuidString.lowercased().prefix(12)).contract.invalid"
        self.handler = handler
        ContractStubProtocol.open(self)
    }

    convenience init(_ name: String, routes: [String: Reply]) {
        self.init(name) { request in
            routes["\(request.method) \(request.path)"] ?? .json(#"{"error":"Not Found"}"#, status: 404)
        }
    }

    convenience init(_ name: String, operations: [String: Reply], routes: [String: Reply] = [:]) {
        self.init(name) { request in
            if let operation = request.graphQL?.operationName, let reply = operations[operation] { return reply }
            return routes["\(request.method) \(request.path)"] ?? .json(#"{"error":"Not Found"}"#, status: 404)
        }
    }

    var requests: [Request] { lock.withLock { recorded } }
    var lines: [String] { requests.map(\.line) }

    func replace(handler: @escaping Handler) { lock.withLock { self.handler = handler } }
    func resetRequests() { lock.withLock { recorded = [] } }

    func url(_ path: String = "") -> URL { URL(string: origin + path)! }

    fileprivate func respond(to request: Request) -> Reply? {
        let handler = lock.withLock { () -> Handler in
            recorded.append(request)
            return self.handler
        }
        if let mistake = request.variableMistake {
            Issue.record("A GraphQL server refuses this: \(mistake)")
            return .json(#"{"errors":[{"message":"\#(mistake)"}]}"#, status: 400)
        }
        return handler(request)
    }

    func close() { ContractStubProtocol.close(self) }
}

final class ContractStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var servers: [String: ContractServer] = [:]
    private static var openCount = 0

    static func open(_ server: ContractServer) {
        lock.withLock {
            servers[server.host] = server
            openCount += 1
            if openCount == 1 {
                URLProtocol.registerClass(ContractStubProtocol.self)
                DefaultConfigurationSwizzle.install()
            }
        }
    }

    static func close(_ server: ContractServer) {
        lock.withLock {
            guard servers.removeValue(forKey: server.host) != nil else { return }
            openCount -= 1
            if openCount == 0 {
                URLProtocol.unregisterClass(ContractStubProtocol.self)
                DefaultConfigurationSwizzle.uninstall()
            }
        }
    }

    private static func server(for host: String?) -> ContractServer? {
        lock.withLock { servers[host ?? ""] }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasSuffix(".contract.invalid") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            stream.close()
            body = data
        }
        let recorded = ContractServer.Request(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: body
        )
        guard let server = Self.server(for: url.host), let reply = server.respond(to: recorded) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        guard let when = reply.when, let loop = CFRunLoopGetCurrent() else { return answer(reply, url: url) }
        DispatchQueue.global().async {
            let deadline = Date.now.addingTimeInterval(5)
            while !when(), Date.now < deadline { usleep(5_000) }
            let holds = when()
            CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
                if holds { self.answer(reply, url: url) } else { self.client?.urlProtocol(self, didFailWithError: URLError(.timedOut)) }
            }
            CFRunLoopWakeUp(loop)
        }
    }

    private func answer(_ reply: ContractServer.Reply, url: URL) {
        guard let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

enum DefaultConfigurationSwizzle {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        exchange()
        installed = true
    }

    static func uninstall() {
        guard installed else { return }
        exchange()
        installed = false
    }

    private static func exchange() {
        let pairs = [
            ("defaultSessionConfiguration", #selector(URLSessionConfiguration.contractStubDefault)),
            ("ephemeralSessionConfiguration", #selector(URLSessionConfiguration.contractStubEphemeral))
        ]
        for (name, selector) in pairs {
            guard
                let original = class_getClassMethod(URLSessionConfiguration.self, NSSelectorFromString(name)),
                let replacement = class_getClassMethod(URLSessionConfiguration.self, selector)
            else { continue }
            method_exchangeImplementations(original, replacement)
        }
    }
}

extension URLSessionConfiguration {
    @objc class func contractStubDefault() -> URLSessionConfiguration {
        let configuration = contractStubDefault()
        configuration.protocolClasses = [ContractStubProtocol.self] + (configuration.protocolClasses ?? [])
        return configuration
    }

    @objc class func contractStubEphemeral() -> URLSessionConfiguration {
        let configuration = contractStubEphemeral()
        configuration.protocolClasses = [ContractStubProtocol.self] + (configuration.protocolClasses ?? [])
        return configuration
    }
}

enum ContractFixtures {
    private final class Marker {}

    static func data(_ name: String) -> Data {
        let bundle = Bundle(for: Marker.self)
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            Issue.record("Missing fixture \(name).json")
            return Data()
        }
        return (try? Data(contentsOf: url)) ?? Data()
    }

    static func json(_ name: String) -> Any? {
        try? JSONSerialization.jsonObject(with: data(name))
    }
}

func jsonEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
    switch (lhs, rhs) {
        case let (l as NSObject, r as NSObject): return l.isEqual(r)
        default: return false
    }
}

func parseJSON(_ text: String) -> Any? {
    try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
}

func removeDefaults(prefix key: String) {
    let defaults = UserDefaults.standard
    for name in defaults.dictionaryRepresentation().keys where name == key || name.hasPrefix(key + ".") {
        defaults.removeObject(forKey: name)
    }
    HonbakoSecrets.removeAll(prefix: key)
}

func basicAuth(_ user: String, _ password: String) -> String {
    "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
}


struct MangaShape: Equatable, CustomStringConvertible {
    var key: String
    var title: String
    var cover: String?
    var authors: [String] = []
    var artists: [String] = []
    var summary: String?
    var url: String?
    var tags: [String] = []
    var status: HonbakoKit.PublishingStatus = .unknown
    var contentRating: HonbakoKit.ContentRating = .unknown
    var viewer: HonbakoKit.Viewer = .unknown

    init(
        key: String, title: String, cover: String?, authors: [String] = [], artists: [String] = [],
        summary: String? = nil, url: String?, tags: [String] = [],
        status: HonbakoKit.PublishingStatus = .unknown, contentRating: HonbakoKit.ContentRating = .unknown,
        viewer: HonbakoKit.Viewer = .unknown
    ) {
        self.key = key; self.title = title; self.cover = cover; self.authors = authors; self.artists = artists
        self.summary = summary; self.url = url; self.tags = tags
        self.status = status; self.contentRating = contentRating; self.viewer = viewer
    }

    init(_ manga: HonbakoKit.Manga) {
        key = manga.key
        title = manga.title
        cover = manga.cover
        authors = manga.authors ?? []
        artists = manga.artists ?? []
        summary = manga.description.flatMap { $0.isEmpty ? nil : $0 }
        url = manga.url?.absoluteString
        tags = manga.tags ?? []
        status = manga.status
        contentRating = manga.contentRating
        viewer = manga.viewer
    }

    var description: String {
        "MangaShape(key: \(key), title: \(title), cover: \(cover ?? "nil"), authors: \(authors), artists: \(artists), "
            + "summary: \(summary.debugDescription), url: \(url ?? "nil"), tags: \(tags), status: \(status), "
            + "contentRating: \(contentRating), viewer: \(viewer))"
    }
}

struct ChapterShape: Equatable {
    var key: String
    var title: String?
    var chapter: Float?
    var volume: Float?
    var date: Date?
    var scanlators: [String] = []
    var url: String?
    var language: String?
    var thumbnail: String?

    init(
        key: String, title: String?, chapter: Float?, volume: Float?, date: Date?, scanlators: [String] = [],
        url: String?, language: String?, thumbnail: String?
    ) {
        self.key = key; self.title = title; self.chapter = chapter; self.volume = volume; self.date = date.map(Self.milliseconds)
        self.scanlators = scanlators; self.url = url; self.language = language; self.thumbnail = thumbnail
    }

    init(_ chapter: HonbakoKit.Chapter) {
        key = chapter.key
        title = chapter.title.flatMap { $0.isEmpty ? nil : $0 }
        self.chapter = chapter.chapterNumber
        volume = chapter.volumeNumber
        date = chapter.dateUploaded.map(Self.milliseconds)
        scanlators = chapter.scanlators ?? []
        url = chapter.url?.absoluteString
        language = chapter.language
        thumbnail = chapter.thumbnail
    }

    static func milliseconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

func pageURLs(_ pages: [HonbakoKit.Page]) -> [String] {
    pages.map { page in
        if case .at(let url, _) = page.leaf { return url.absoluteString }
        return "<not a URL page>"
    }
}

func eventually(_ seconds: Double = 3, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 50_000_000)
    }
    return await condition()
}

struct GraphQLDocument: Equatable, CustomStringConvertible {
    let operationType: String
    let operationName: String?
    let canonical: String

    var description: String { canonical }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.canonical == rhs.canonical }

    init?(_ text: String) {
        var parser = GraphQLParser(tokens: GraphQLParser.tokens(text))
        guard let parsed = parser.document() else { return nil }
        operationType = parsed.type
        operationName = parsed.name
        canonical = parsed.canonical
    }
}

private struct GraphQLParser {
    let tokens: [String]
    var index = 0

    static func tokens(_ text: String) -> [String] {
        var result: [String] = []
        let chars = Array(text)
        var i = 0
        func isNameStart(_ c: Character) -> Bool { c == "_" || c.isLetter }
        func isName(_ c: Character) -> Bool { c == "_" || c.isLetter || c.isNumber }
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace || c == "," || c == "\u{FEFF}" { i += 1; continue }
            if c == "#" {
                while i < chars.count, !chars[i].isNewline { i += 1 }
                continue
            }
            if c == "\"" {
                var j = i + 1
                var literal = "\""
                while j < chars.count, chars[j] != "\"" {
                    if chars[j] == "\\", j + 1 < chars.count { literal.append(chars[j]); j += 1 }
                    literal.append(chars[j]); j += 1
                }
                literal.append("\"")
                result.append(literal)
                i = j + 1
                continue
            }
            if c == "." , i + 2 < chars.count, chars[i + 1] == ".", chars[i + 2] == "." {
                result.append("..."); i += 3; continue
            }
            if isNameStart(c) {
                var j = i
                while j < chars.count, isName(chars[j]) { j += 1 }
                result.append(String(chars[i..<j])); i = j; continue
            }
            if c.isNumber || c == "-" {
                var j = i + 1
                while j < chars.count, chars[j].isNumber || chars[j] == "." || chars[j] == "e" || chars[j] == "E" || chars[j] == "+" || chars[j] == "-" { j += 1 }
                result.append(String(chars[i..<j])); i = j; continue
            }
            result.append(String(c)); i += 1
        }
        return result
    }

    var peek: String? { index < tokens.count ? tokens[index] : nil }

    mutating func next() -> String? {
        guard index < tokens.count else { return nil }
        defer { index += 1 }
        return tokens[index]
    }

    mutating func expect(_ token: String) -> Bool {
        guard peek == token else { return false }
        index += 1
        return true
    }

    mutating func document() -> (type: String, name: String?, canonical: String)? {
        var type = "query"
        var name: String?
        var variables: [String] = []
        if let first = peek, ["query", "mutation", "subscription"].contains(first) {
            type = first
            index += 1
            if let token = peek, token != "(", token != "{" { name = next() }
            if expect("(") {
                while !expect(")") {
                    guard expect("$"), let variable = next(), expect(":"), let kind = typeReference() else { return nil }
                    var definition = "$\(variable): \(kind)"
                    if expect("=") {
                        guard let value = value() else { return nil }
                        definition += " = \(value)"
                    }
                    variables.append(definition)
                }
            }
        }
        guard let selections = selectionSet(), index == tokens.count else { return nil }
        var head = type
        if let name { head += " \(name)" }
        if !variables.isEmpty { head += "(\(variables.sorted().joined(separator: ", ")))" }
        return (type, name, "\(head) \(selections)")
    }

    mutating func typeReference() -> String? {
        var kind: String
        if expect("[") {
            guard let inner = typeReference(), expect("]") else { return nil }
            kind = "[\(inner)]"
        } else {
            guard let name = next() else { return nil }
            kind = name
        }
        if expect("!") { kind += "!" }
        return kind
    }

    mutating func selectionSet() -> String? {
        guard expect("{") else { return nil }
        var fields: [String] = []
        while !expect("}") {
            guard var name = next(), name != "{" else { return nil }
            if expect(":"), let aliased = next() { name = "\(name): \(aliased)" }
            var field = name
            if expect("(") {
                var arguments: [String] = []
                while !expect(")") {
                    guard let argument = next(), expect(":"), let value = value() else { return nil }
                    arguments.append("\(argument): \(value)")
                }
                field += "(\(arguments.sorted().joined(separator: ", ")))"
            }
            if peek == "{" {
                guard let children = selectionSet() else { return nil }
                field += " \(children)"
            }
            fields.append(field)
        }
        return "{ \(fields.sorted().joined(separator: " ")) }"
    }

    mutating func value() -> String? {
        guard let token = next() else { return nil }
        switch token {
            case "$":
                return next().map { "$\($0)" }
            case "[":
                var items: [String] = []
                while !expect("]") {
                    guard let item = value() else { return nil }
                    items.append(item)
                }
                return "[\(items.joined(separator: ", "))]"
            case "{":
                var fields: [String] = []
                while !expect("}") {
                    guard let name = next(), expect(":"), let item = value() else { return nil }
                    fields.append("\(name): \(item)")
                }
                return "{\(fields.sorted().joined(separator: ", "))}"
            default:
                return token
        }
    }
}

extension ContractServer.Request {
    private var jsonObject: [String: Any]? { json as? [String: Any] }

    var graphQL: GraphQLDocument? { (jsonObject?["query"] as? String).flatMap(GraphQLDocument.init) }
    var graphQLVariables: Any? { jsonObject?["variables"] }
    var variableMistake: String? {
        guard let query = jsonObject?["query"] as? String, let head = query.split(separator: "{", maxSplits: 1).first else { return nil }
        let sent = Set((graphQLVariables as? [String: Any] ?? [:]).keys)
        let declared = head.matches(of: /\$(\w+)\s*:\s*([\w\[\]!]+)\s*(=?)/)
        if let extra = sent.subtracting(declared.map { String($0.1) }).sorted().first { return "\(extra) is not declared" }
        return declared.first { $0.2.hasSuffix("!") && $0.3.isEmpty && !sent.contains(String($0.1)) }.map { "\($0.1) is missing" }
    }
    var graphQLOperationNameField: String? { jsonObject?["operationName"] as? String }
    var bodyKeys: Set<String> { Set(jsonObject?.keys.map { $0 } ?? []) }
}
