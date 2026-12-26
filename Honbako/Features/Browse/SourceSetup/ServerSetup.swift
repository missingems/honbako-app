import SwiftUI

struct ServerSetup {
    enum SignInMethod: Hashable {
        case apiKey
        case password
        case browser(URL)

        var title: String {
            switch self {
            case .apiKey: NSLocalizedString("signIn.apiKey")
            case .password: NSLocalizedString("signIn.method.password")
            case .browser: NSLocalizedString("signIn.method.singleSignOn")
            }
        }
    }

    enum Welcome: Equatable {
        case open
        case signIn([SignInMethod])
    }

    enum Credentials {
        case none
        case apiKey(String)
        case password(username: String, String)
        case browser([HTTPCookie])
    }

    let name: String
    let icon: ImageResource
    let keyPrefix: String
    var usesEmail = false
    let ask: (_ server: URL) async -> Welcome?
    let add: (_ name: String, _ server: URL, Credentials) async -> Bool
}

extension ServerSetup {
    struct Found {
        let setup: ServerSetup
        let server: ServerAddress
        let welcome: Welcome
    }

    static let all = [komga, kavita, suwayomi]

    static func find(at typed: String) async -> Found? {
        for server in addresses(from: typed) {
            async let komga = Self.komga.ask(server.url)
            async let kavita = Self.kavita.ask(server.url)
            async let suwayomi = Self.suwayomi.ask(server.url)
            for (setup, welcome) in await zip(all, [komga, kavita, suwayomi]) {
                if let welcome { return Found(setup: setup, server: server, welcome: welcome) }
            }
            if Task.isCancelled { return nil }
        }
        return nil
    }

    static func addresses(from typed: String) -> [ServerAddress] {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.contains("://") else { return [ServerAddress(typed)].compactMap(\.self) }
        guard let secure = ServerAddress("https://" + typed) else { return [] }
        return [secure] + (isAtHome(secure.url.host() ?? "") ? [ServerAddress("http://" + typed)].compactMap(\.self) : [])
    }

    private static let privateNames = [".local", ".lan", ".home", ".internal", ".home.arpa", ".fritz.box", ".ts.net"]

    static func isAtHome(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: ["[", "]"])
        if host.contains(":") {
            return host == "::1" || ["fc", "fd", "fe8", "fe9", "fea", "feb"].contains { host.hasPrefix($0) }
        }
        if !host.contains(".") || privateNames.contains(where: host.hasSuffix) { return true }
        let parts = host.split(separator: ".").compactMap { UInt8($0) }
        guard parts.count == 4, host.split(separator: ".").count == 4 else { return false }
        return switch (parts[0], parts[1]) {
        case (10, _), (127, _), (192, 168), (169, 254), (172, 16...31), (100, 64...127): true
        default: false
        }
    }
}

extension ServerSetup {
    static let komga = ServerSetup(
        name: NSLocalizedString("server.komga"), icon: .komga, keyPrefix: KomgaSource.sourceKeyPrefix, usesEmail: true
    ) { server in
        await KomgaServer.answers(at: server) ? .signIn([.password]) : nil
    } add: { name, server, credentials in
        guard case .password(let email, let password) = credentials, await KomgaServer.knows(email, password, at: server) else { return false }
        return await SourceList.shared.add(.komga, named: name, at: server, user: email, password: password) != nil
    }
}

extension ServerSetup {
    static let kavita = ServerSetup(
        name: NSLocalizedString("server.kavita"), icon: .kavita, keyPrefix: KavitaSource.sourceKeyPrefix
    ) { server in
        guard await ServerCall("api/admin/exists").ask(server)?.json == true else { return nil }
        let ways = await KavitaWays(at: server)
        var methods: [SignInMethod] = []
        if server.host() != "demo.kavitareader.com" { methods.append(.apiKey) }
        if ways?.hasPassword != false { methods.append(.password) }
        if ways?.hasPage == true, let page = URL(string: "oidc/login?returnURL=\(OIDCLoginView.returnURL)", relativeTo: server) {
            methods.append(.browser(page.absoluteURL))
        }
        return methods.isEmpty ? nil : .signIn(methods)
    } add: { name, server, credentials in
        let welcome: KavitaWelcome?
        var user: String?, password: String?, typedKey: String?
        switch credentials {
        case .none: return false
        case .password(let name, let word):
            welcome = await KavitaWelcome.with(name: name, password: word, at: server).flatMap { $0.name == name && $0.isWhole ? $0 : nil }
            (user, password) = (name, word)
        case .apiKey(let key):
            welcome = await KavitaWelcome.with(key: key, at: server).flatMap { $0.isWhole ? $0 : nil }
            typedKey = key
        case .browser(let cookies): welcome = await KavitaWelcome.with(cookies: cookies, at: server)
        }
        guard let welcome, let key = await SourceList.shared.add(.kavita, named: name, at: server, user: user, password: password) else { return false }
        let account = ServerAccount(key: key)
        welcome.keep(in: account)
        if let typedKey { account[.typedKey] = typedKey }
        if case .browser = credentials { UserDefaults.standard.set("logged_in", forKey: key + ".login_oidc") }
        return true
    }
}

extension ServerSetup {
    static let suwayomi = ServerSetup(
        name: NSLocalizedString("server.suwayomi"), icon: .suwayomi, keyPrefix: SuwayomiSource.sourceKeyPrefix
    ) { server in
        await SuwayomiDoor(server)?.lock().map { $0 == .none ? .open : .signIn([.password]) }
    } add: { name, server, credentials in
        guard case .password(let user, let password) = credentials else {
            return await SourceList.shared.add(.suwayomi, named: name, at: server) != nil
        }
        guard let keys = await SuwayomiDoor(server)?.enter(as: user, password),
              let key = await SourceList.shared.add(.suwayomi, named: name, at: server, user: user, password: password) else { return false }
        keys.keep(in: ServerAccount(key: key))
        return true
    }
}
