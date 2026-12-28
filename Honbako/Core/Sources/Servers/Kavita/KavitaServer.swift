import Foundation
import HonbakoKit

struct KavitaServer: Sendable {
    let account: ServerAccount

    private var pass: ServerPass? { account[.token].map(ServerPass.token) ?? account[.cookie].map(ServerPass.cookie) }

    var pictureKey: String { account[.apiKey] ?? "" }

    func request(_ call: ServerCall, to address: URL) throws -> URLRequest { try call.request(to: address, as: pass) }

    func ask<Answer>(_ call: ServerCall, _ read: (JSON, URL) throws -> Answer) async throws -> Answer {
        let main = try account.address()
        guard let used = pass else { throw SourceError.message("error.notSignedIn") }
        var (reply, wasSilent) = try await round(call)
        if reply == nil {
            guard await KavitaRenewals.shared.renew(account.key, unless: { pass != used }, { await renew(at: main) }) else {
                throw wasSilent ? SourceError.unreachable : .message("error.notSignedIn")
            }
            let again = try await round(call)
            if again.reply == nil, again.wasSilent { throw SourceError.unreachable }
            reply = again.reply
        }
        guard let (said, address) = reply else { throw SourceError.message("error.notSignedIn") }
        do { return try read(said, address) } catch is JSON.Missing {
            throw SourceError.message(said.title.text ?? "error.unknown")
        }
    }

    private func round(_ call: ServerCall) async throws -> (reply: (JSON, URL)?, wasSilent: Bool) {
        let addresses = try account.addresses()
        var wasSilent = false
        for address in addresses {
            let reply = await call.ask(address, as: pass, patience: addresses.count > 1 ? 5 : nil)
            wasSilent = reply == nil
            guard let reply, reply.status != 401 else { continue }
            account.answered(at: address)
            return ((reply.json ?? .null, address), false)
        }
        return (nil, wasSilent)
    }

    private func renew(at server: URL) async -> Bool {
        if let token = account[.token], let refresh = account[.refreshToken] {
            let call = ServerCall(.post, "api/account/refresh-token", telling: ["token": .text(token), "refreshToken": .text(refresh)])
            if let new = await call.ask(server)?.json, let token = new.token.text, let refresh = new.refreshToken.text {
                (account[.token], account[.refreshToken]) = (token, refresh)
                return true
            }
        }
        guard let key = account[.apiKey], !key.isEmpty, let welcome = await KavitaWelcome.with(key: key, at: server),
              let token = welcome.token else { return false }
        account[.token] = token
        if let refresh = welcome.refreshToken { account[.refreshToken] = refresh }
        return true
    }
}

private actor KavitaRenewals {
    static let shared = KavitaRenewals()
    private var running: [String: Task<Bool, Never>] = [:]

    func renew(_ key: String, unless isDone: () -> Bool, _ renewal: @escaping @Sendable () async -> Bool) async -> Bool {
        if Task.isCancelled { return false }
        if let running = running[key] { return await running.value }
        if isDone() { return true }
        let task = Task { await renewal() }
        running[key] = task
        defer { running[key] = nil }
        return await task.value
    }
}

struct KavitaWelcome: Sendable {
    private let said: JSON
    private(set) var cookie: String?

    var name: String { said.username.text ?? "" }
    var token: String? { said.token.text }
    var refreshToken: String? { said.refreshToken.text }
    var apiKey: String? { said.authKeys.list?.first { $0.name == "opds" }?.key.text ?? said.apiKey.text }

    private init?(_ call: ServerCall, at server: URL, cookie: String? = nil) async {
        guard let said = await call.ask(server, as: cookie.map(ServerPass.cookie))?.json, said.username.text != nil else { return nil }
        (self.said, self.cookie) = (said, cookie)
    }

    static func with(name: String, password: String, at server: URL) async -> Self? {
        await Self(ServerCall(.post, "api/account/login", telling: ["username": .text(name), "password": .text(password), "apiKey": ""]), at: server)
    }

    static func with(key: String, at server: URL) async -> Self? {
        await Self(ServerCall(.post, "api/Plugin/authenticate", ["apiKey": key, "pluginName": "Honbako"]), at: server)
    }

    static func with(cookies: [HTTPCookie], at server: URL) async -> Self? {
        await with(cookies: Dictionary(Self.cookies(of: server, in: cookies).map { ($0.name, $0.value) }) { first, _ in first }, at: server)
    }

    static func with(cookies: [String: String], at server: URL) async -> Self? {
        guard let whole = cookies[sessionCookie] else { return nil }
        let pieces = cookies.keys.compactMap { name in
            name.hasPrefix(sessionCookie + "C") ? Int(name.dropFirst(sessionCookie.count + 1)).map { ($0, name) } : nil
        }.sorted { $0.0 < $1.0 }.map(\.1)
        let cookie = ["\(sessionCookie)=\(whole)"] + pieces.map { "\($0)=\(cookies[$0] ?? "")" }
        return await Self(ServerCall("api/account"), at: server, cookie: cookie.joined(separator: "; "))
    }

    static let sessionCookie = ".AspNetCore.Cookies"

    static func cookies(of server: URL, in cookies: [HTTPCookie]) -> [HTTPCookie] {
        guard let host = server.host()?.lowercased(), !host.isEmpty else { return [] }
        let homes = cookies.map { cookie in (cookie, String(cookie.domain.lowercased().trimmingPrefix("."))) }
        return homes.filter { $0.1 == host }.map(\.0)
            + homes.filter { $0.1.contains(".") && host.hasSuffix("." + $0.1) }.map(\.0)
    }

    var isWhole: Bool { token != nil && refreshToken != nil && apiKey != nil }

    func keep(in account: ServerAccount) {
        if let cookie {
            account[.cookie] = cookie
        } else {
            if let token { account[.token] = token }
            if let refreshToken { account[.refreshToken] = refreshToken }
        }
        if let apiKey { account[.apiKey] = apiKey }
    }
}
