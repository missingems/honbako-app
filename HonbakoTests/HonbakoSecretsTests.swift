@testable import Honbako
import Foundation
import Security
import Testing

@Suite(.serialized)
struct HonbakoSecretsTests {
    private final class Fixture {
        let suite = "honbako.secrets-tests.\(UUID().uuidString)"
        let defaults: UserDefaults
        let store = HonbakoMemorySecrets()
        init() { defaults = UserDefaults(suiteName: suite)! }
        deinit { defaults.removePersistentDomain(forName: suite) }
    }

    @Test("Source logins, server tokens and tracker tokens are secrets; markers and settings are not")
    func classification() {
        for key in [
            "komga.home.login.username", "komga.home.login.password", "kavita.home.token", "kavita.home.refreshToken",
            "kavita.home.cookie", "kavita.home.apiKey", "kavita.home.login_key", "suwayomi.home.token",
            "suwayomi.home.cookie", "suwayomi.home.refreshToken", "Tracker.anilist.token", "Tracker.mangabaka.oauth",
            "some.source.login.password"
        ] {
            #expect(HonbakoSecrets.isSecret(key), "\(key)")
        }
        for key in [
            "komga.home.login", "kavita.home.login_oidc", "komga.home.server", "kavita.home.mirrors",
            "Tracker.pageTrackingState", "Tracker.shikimori.user_id", "Reader.token", "General.icloudSync",
            "Tracker.anilist.extra.token"
        ] {
            #expect(!HonbakoSecrets.isSecret(key), "\(key)")
        }
    }

    @Test("A server's login is found under the names earlier versions saved it under")
    func loginNames() {
        let key = "komga.names-\(UUID().uuidString)"
        defer { ServerAccount(key: key).forget(.username, .password) }
        #expect(ServerAccount(key: key).login == nil)
        HonbakoSecrets.set("reader", forKey: "\(key).login.username")
        UserDefaults.standard.set("placeholder-pass", forKey: "\(key).login.password")
        #expect(ServerAccount(key: key).login == .login("reader", "placeholder-pass"))
        #expect(UserDefaults.standard.object(forKey: "\(key).login.password") == nil)
    }

    @Test("A secret left in defaults moves on first read, and defaults loses it only after the store accepted it")
    func migrationOnRead() {
        let fixture = Fixture()
        let key = "komga.migrate.login.password"
        fixture.defaults.set("placeholder-pass", forKey: key)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == "placeholder-pass")
        #expect(fixture.defaults.object(forKey: key) == nil)
        #expect(fixture.store.read(key) == Data("placeholder-pass".utf8))

        let refused = HonbakoMemorySecrets()
        refused.refusesWrites = true
        let other = "kavita.migrate.token"
        fixture.defaults.set("placeholder.jwt", forKey: other)
        #expect(HonbakoSecrets.string(forKey: other, defaults: fixture.defaults, store: refused) == "placeholder.jwt")
        #expect(fixture.defaults.string(forKey: other) == "placeholder.jwt", "a refused write keeps the only copy")

        fixture.defaults.set("newer-pass", forKey: key)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == "newer-pass")
        #expect(fixture.defaults.object(forKey: key) == nil)
        #expect(fixture.store.read(key) == Data("newer-pass".utf8))

        fixture.defaults.set("", forKey: key)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == "newer-pass")
        #expect(fixture.defaults.object(forKey: key) == nil)
    }

    @Test("A write the Keychain refuses keeps the new value in defaults, even over an older Keychain value, until a later read moves it")
    func refusedWriteFallsBackToDefaults() {
        let fixture = Fixture()
        let key = "kavita.refused.refreshToken"
        HonbakoSecrets.set("old-token", forKey: key, defaults: fixture.defaults, store: fixture.store)
        fixture.store.refusesWrites = true
        HonbakoSecrets.set("new-token", forKey: key, defaults: fixture.defaults, store: fixture.store)
        #expect(fixture.defaults.data(forKey: key) == Data("new-token".utf8), "the refused value is kept, not dropped")
        #expect(fixture.store.read(key) == Data("old-token".utf8))
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == "new-token")
        #expect(fixture.defaults.object(forKey: key) != nil, "still refused: the defaults copy stays")

        fixture.store.refusesWrites = false
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == "new-token")
        #expect(fixture.defaults.object(forKey: key) == nil)
        #expect(fixture.store.read(key) == Data("new-token".utf8))
    }

    private final class CountingSecrets: HonbakoSecretBackend, @unchecked Sendable {
        let wrapped: HonbakoSecretBackend
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        init(_ wrapped: HonbakoSecretBackend) { self.wrapped = wrapped }
        func reads(_ account: String) -> Int { lock.withLock { counts[account] ?? 0 } }
        func read(_ account: String) -> Data? {
            lock.withLock { counts[account, default: 0] += 1 }
            return wrapped.read(account)
        }
        func write(_ data: Data, account: String) -> Bool { wrapped.write(data, account: account) }
        @discardableResult func delete(_ account: String) -> Bool { wrapped.delete(account) }
        func accounts() -> [String] { wrapped.accounts() }
    }

    @Test("Reads through the shared store are cached (found values only) and see every set, remove and legacy move")
    func sharedReadCache() {
        let fixture = Fixture()
        let previous = HonbakoSecrets.backend
        let counting = CountingSecrets(previous)
        HonbakoSecrets.backend = counting
        defer { HonbakoSecrets.backend = previous }
        let key = "suwayomi.cache-\(UUID().uuidString.prefix(6).lowercased()).token"
        defer { HonbakoSecrets.remove(forKey: key, defaults: fixture.defaults) }

        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == nil)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == nil)
        #expect(counting.reads(key) == 2, "a miss is read again: it may be a locked Keychain")

        HonbakoSecrets.set("first", forKey: key, defaults: fixture.defaults)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == "first")
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == "first")
        #expect(counting.reads(key) == 2, "a set fills the cache; reads don't reach the store")

        HonbakoSecrets.remove(forKey: key, defaults: fixture.defaults)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == nil)
        #expect(counting.reads(key) == 3, "a remove invalidates the cached value")

        fixture.defaults.set("legacy", forKey: key)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == "legacy")
        #expect(fixture.defaults.object(forKey: key) == nil)
        #expect(counting.wrapped.read(key) == Data("legacy".utf8))
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == "legacy")
        #expect(counting.reads(key) == 3)

        let prefix = key.replacingOccurrences(of: ".token", with: "")
        HonbakoSecrets.removeAll(prefix: prefix, defaults: fixture.defaults)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == nil)
        #expect(counting.reads(key) == 4, "removing a prefix invalidates its keys")

        HonbakoSecrets.set("explicit", forKey: key, defaults: fixture.defaults, store: counting)
        _ = HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: counting)
        _ = HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: counting)
        #expect(counting.reads(key) == 6)

        HonbakoSecrets.set("cached", forKey: key, defaults: fixture.defaults)
        let replacement = HonbakoMemorySecrets()
        HonbakoSecrets.backend = replacement
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults) == nil)
        HonbakoSecrets.backend = counting
        HonbakoSecrets.remove(forKey: key, defaults: fixture.defaults)
    }

    @Test("Launch migration moves every secret, keeps data values intact and leaves other settings alone")
    func launchMigration() {
        let fixture = Fixture()
        let oauth = Data(#"{"access_token":"placeholder"}"#.utf8)
        fixture.defaults.set(oauth, forKey: "Tracker.fixture.oauth")
        fixture.defaults.set("placeholder", forKey: "Tracker.fixture.token")
        fixture.defaults.set("reader", forKey: "suwayomi.launch.login.username")
        fixture.defaults.set("logged_in", forKey: "suwayomi.launch.login")
        fixture.defaults.set("http://server.test", forKey: "suwayomi.launch.server")

        HonbakoSecrets.migrate(defaults: fixture.defaults, store: fixture.store)

        #expect(fixture.store.read("Tracker.fixture.oauth") == oauth)
        #expect(fixture.store.read("Tracker.fixture.token") == Data("placeholder".utf8))
        #expect(fixture.store.read("suwayomi.launch.login.username") == Data("reader".utf8))
        for key in ["Tracker.fixture.oauth", "Tracker.fixture.token", "suwayomi.launch.login.username"] {
            #expect(fixture.defaults.object(forKey: key) == nil)
        }
        #expect(fixture.defaults.string(forKey: "suwayomi.launch.login") == "logged_in")
        #expect(fixture.defaults.string(forKey: "suwayomi.launch.server") == "http://server.test")
        #expect(fixture.store.read("suwayomi.launch.server") == nil)
    }

    @Test("Writes and deletes go to the store and clear any defaults copy; empty values delete")
    func writeAndDelete() {
        let fixture = Fixture()
        let key = "kavita.write.apiKey"
        fixture.defaults.set("old", forKey: key)
        HonbakoSecrets.set("new", forKey: key, defaults: fixture.defaults, store: fixture.store)
        #expect(fixture.defaults.object(forKey: key) == nil)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == "new")

        HonbakoSecrets.set("", forKey: key, defaults: fixture.defaults, store: fixture.store)
        #expect(HonbakoSecrets.string(forKey: key, defaults: fixture.defaults, store: fixture.store) == nil)

        HonbakoSecrets.set("again", forKey: key, defaults: fixture.defaults, store: fixture.store)
        fixture.defaults.set("stale", forKey: key)
        HonbakoSecrets.remove(forKey: key, defaults: fixture.defaults, store: fixture.store)
        #expect(fixture.store.read(key) == nil)
        #expect(fixture.defaults.object(forKey: key) == nil)

        HonbakoSecrets.set("a", forKey: "komga.gone.login.username", defaults: fixture.defaults, store: fixture.store)
        HonbakoSecrets.set("b", forKey: "komga.gone-1.login.username", defaults: fixture.defaults, store: fixture.store)
        fixture.defaults.set("c", forKey: "komga.gone.login.password")
        HonbakoSecrets.removeAll(prefix: "komga.gone", defaults: fixture.defaults, store: fixture.store)
        #expect(fixture.store.read("komga.gone.login.username") == nil)
        #expect(fixture.defaults.object(forKey: "komga.gone.login.password") == nil)
        #expect(fixture.store.read("komga.gone-1.login.username") != nil, "another source's prefix is kept")
    }

    @Test("The settings store reads and writes secret keys through the secret store")
    func settingsStoreRouting() {
        let fixture = Fixture()
        let settings = KeptValues(defaults: fixture.defaults)
        let key = "kavita.settings.login_key-\(UUID().uuidString.prefix(6))"
        settings[key] = "visible"
        #expect(fixture.defaults.string(forKey: key) == "visible")

        let secret = "komga.settings-\(UUID().uuidString.prefix(6)).login.password"
        defer { HonbakoSecrets.remove(forKey: secret, defaults: fixture.defaults) }
        settings[secret] = "placeholder-pass"
        #expect(fixture.defaults.object(forKey: secret) == nil)
        #expect(settings[secret] as? String == "placeholder-pass")
        settings[secret] = nil
        #expect(settings[secret] == nil)
    }

    @Test("The Keychain store writes, overwrites, lists and deletes items under its own service")
    func keychain() {
        let keychain = HonbakoKeychainSecrets(service: "com.missingems.honbaku.tests.\(UUID().uuidString)")
        defer { for account in keychain.accounts() { keychain.delete(account) } }
        #expect(keychain.read("kavita.kc.token") == nil)
        #expect(keychain.write(Data("one".utf8), account: "kavita.kc.token"))
        #expect(keychain.write(Data("two".utf8), account: "kavita.kc.token"))
        #expect(keychain.read("kavita.kc.token") == Data("two".utf8))
        #expect(keychain.accounts() == ["kavita.kc.token"])
        #expect(keychain.delete("kavita.kc.token"))
        #expect(keychain.read("kavita.kc.token") == nil)
        #expect(keychain.delete("kavita.kc.token"), "deleting a missing item succeeds")
    }

    @Test("Keychain items are written to move with a device backup, never to iCloud Keychain, and older items are brought up to date")
    func keychainAccessibility() throws {
        let keychain = HonbakoKeychainSecrets(service: "com.missingems.honbaku.tests.\(UUID().uuidString)")
        defer { for account in keychain.accounts() { keychain.delete(account) } }
        func attributes(_ account: String) -> [String: Any]? {
            let lookup: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychain.service,
                kSecAttrAccount as String: account, kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var result: CFTypeRef?
            guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess else { return nil }
            return result as? [String: Any]
        }
        func accessibility(_ account: String) -> String? { attributes(account)?[kSecAttrAccessible as String] as? String }

        #expect(keychain.write(Data("new".utf8), account: "kavita.kc.token"))
        #expect(accessibility("kavita.kc.token") == kSecAttrAccessibleAfterFirstUnlock as String)
        #expect((attributes("kavita.kc.token")?[kSecAttrSynchronizable as String] as? Bool ?? false) == false)

        let old: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychain.service,
            kSecAttrAccount as String: "kavita.kc.apiKey", kSecValueData as String: Data("old".utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        try #require(SecItemAdd(old as CFDictionary, nil) == errSecSuccess)
        #expect(keychain.read("kavita.kc.apiKey") == Data("old".utf8), "an item from an earlier build still reads")

        #expect(keychain.upgradeStoredItems())
        #expect(accessibility("kavita.kc.apiKey") == kSecAttrAccessibleAfterFirstUnlock as String)
        #expect(keychain.read("kavita.kc.apiKey") == Data("old".utf8))
        #expect(Set(keychain.accounts()) == ["kavita.kc.token", "kavita.kc.apiKey"])
    }
}
