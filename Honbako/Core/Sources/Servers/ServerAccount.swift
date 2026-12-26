import Foundation
import HonbakoKit
import os

struct ServerAccount: Hashable, Sendable {
    let key: String

    enum Secret: String {
        case username = "login.username", password = "login.password"
        case token, refreshToken, cookie, apiKey
        case typedKey = "login_key"
    }

    subscript(secret: Secret) -> String? {
        get { HonbakoSecrets.string(forKey: "\(key).\(secret.rawValue)") }
        nonmutating set {
            let name = "\(key).\(secret.rawValue)"
            if let newValue { HonbakoSecrets.set(newValue, forKey: name) } else { HonbakoSecrets.remove(forKey: name) }
        }
    }

    func forget(_ secrets: Secret...) { secrets.forEach { self[$0] = nil } }

    func setting(_ name: String) -> Any? { UserDefaults.standard.object(forKey: "\(key).\(name)") }
    func has(_ name: String) -> Bool { setting(name) != nil }
    func isOn(_ name: String) -> Bool { UserDefaults.standard.bool(forKey: "\(key).\(name)") }

    func clear(_ settings: String...) { settings.forEach { UserDefaults.standard.removeObject(forKey: "\(key).\($0)") } }

    func begin(at address: URL, user: String?, password: String?) {
        let typed = address.absoluteString
        UserDefaults.standard.set(typed.hasSuffix("/") ? String(typed.dropLast()) : typed, forKey: key + ".server")
        if user != nil || password != nil { UserDefaults.standard.set("logged_in", forKey: key + ".login") }
        if let user { self[.username] = user }
        if let password { self[.password] = password }
    }

    func suggest(_ address: String) {
        if !has("server") { UserDefaults.standard.set(address, forKey: key + ".server") }
    }

    var links: [URL] { [URL(string: typedAddress)].compactMap(\.self) }

    var typedAddress: String { UserDefaults.standard.string(forKey: "\(key).server") ?? "" }

    func address() throws(SourceError) -> URL {
        let typed = typedAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, let url = URL(string: ServerAddress.closed(typed)), url.host() != nil else {
            throw .message("error.noServer")
        }
        return url
    }

    var otherAddresses: [URL] {
        (setting("mirrors") as? [String] ?? []).compactMap { ServerAddress($0)?.url }
    }

    func addresses() throws(SourceError) -> [URL] {
        let known = [try address()] + otherAddresses
        let first = Self.lastAnswered.withLock { $0[key] }.flatMap { known.contains($0) ? $0 : nil }
        var seen: Set<URL> = []
        return ((first.map { [$0] } ?? []) + known).filter { seen.insert($0).inserted }
    }

    func answered(at address: URL) { Self.lastAnswered.withLock { $0[key] = address } }

    private static let lastAnswered = OSAllocatedUnfairLock<[String: URL]>(initialState: [:])

    var login: ServerPass? {
        guard let username = self[.username], let password = self[.password] else { return nil }
        return .login(username, password)
    }
}

enum ServerPass: Equatable, Sendable {
    case login(String, String), token(String), cookie(String)

    func sign(_ request: inout URLRequest) {
        switch self {
        case .login(let username, let password):
            request.setValue("Basic " + Data("\(username):\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        case .token(let token):
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        case .cookie(let cookie):
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            request.httpShouldHandleCookies = false
        }
    }
}
