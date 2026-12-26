import Foundation
import Security

protocol HonbakoSecretBackend: AnyObject {
    func read(_ account: String) -> Data?
    func write(_ data: Data, account: String) -> Bool
    @discardableResult func delete(_ account: String) -> Bool
    func accounts() -> [String]
    func upgradeStoredItems() -> Bool
}

extension HonbakoSecretBackend {
    func upgradeStoredItems() -> Bool { true }
}

final class HonbakoKeychainSecrets: HonbakoSecretBackend, @unchecked Sendable {
    let service: String

    init(service: String) {
        self.service = service
    }

    private func query(_ account: String? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let account { query[kSecAttrAccount as String] = account }
        return query
    }

    func read(_ account: String) -> Data? {
        var lookup = query(account)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ data: Data, account: String) -> Bool {
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        let status = SecItemUpdate(query(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query(account)
        for (key, value) in attributes { item[key] = value }
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    @discardableResult func delete(_ account: String) -> Bool {
        let status = SecItemDelete(query(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    func accounts() -> [String] {
        var lookup = query()
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    func upgradeStoredItems() -> Bool {
        var old = query()
        old[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemUpdate(old as CFDictionary,
                                   [kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock] as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { return true }
        AppLog.problem("Could not update the Keychain items' protection: \(status)")
        return false
    }
}

final class HonbakoMemorySecrets: HonbakoSecretBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    var refusesWrites = false

    init() {}

    func read(_ account: String) -> Data? { lock.withLock { values[account] } }
    func write(_ data: Data, account: String) -> Bool {
        lock.withLock {
            guard !refusesWrites else { return false }
            values[account] = data
            return true
        }
    }
    @discardableResult func delete(_ account: String) -> Bool {
        lock.withLock { _ = values.removeValue(forKey: account) }
        return true
    }
    func accounts() -> [String] { lock.withLock { Array(values.keys) } }
}

enum HonbakoSecrets {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: HonbakoSecretBackend = defaultBackend()
    nonisolated(unsafe) private static var cache: [String: Data?] = [:]
    nonisolated(unsafe) private static var generation = 0

    private static func defaultBackend() -> HonbakoSecretBackend {
        let environment = ProcessInfo.processInfo.environment
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil {
            return HonbakoMemorySecrets()
        }
        return HonbakoKeychainSecrets(service: (Bundle.main.bundleIdentifier ?? "Honbako") + ".secrets")
    }

    static var backend: HonbakoSecretBackend {
        get { lock.withLock { current } }
        set {
            lock.withLock {
                current = newValue
                cache = [:]
                generation += 1
            }
        }
    }

    private static func read(_ key: String, from store: HonbakoSecretBackend, cached: Bool) -> Data? {
        guard cached else { return store.read(key) }
        let lookup: (hit: Data??, generation: Int) = lock.withLock {
            (current === store ? cache[key] : nil, generation)
        }
        if let hit = lookup.hit, let data = hit { return data }
        let value = store.read(key)
        lock.withLock {
            if let value, generation == lookup.generation, current === store { cache[key] = .some(value) }
        }
        return value
    }

    private static func record(_ key: String, _ value: Data??, in store: HonbakoSecretBackend) {
        lock.withLock {
            generation += 1
            guard current === store else { return }
            if let value { cache[key] = .some(value) } else { cache.removeValue(forKey: key) }
        }
    }

    private static let serverSourcePrefixes = ["komga.", "kavita.", "suwayomi."]
    private static let serverSecretSuffixes = [".token", ".refreshToken", ".cookie", ".apiKey", ".login_key"]

    static func isSecret(_ key: String) -> Bool {
        if key.hasPrefix("Tracker.") {
            return key.split(separator: ".").count == 3 && (key.hasSuffix(".token") || key.hasSuffix(".oauth"))
        }
        if key.hasSuffix(".login.username") || key.hasSuffix(".login.password") { return true }
        guard serverSourcePrefixes.contains(where: key.hasPrefix) else { return false }
        return serverSecretSuffixes.contains(where: key.hasSuffix)
    }

    static func data(forKey key: String, defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) -> Data? {
        let cached = store == nil
        let store = store ?? backend
        if let legacy = defaults.object(forKey: key) {
            if let bytes = Self.bytes(legacy), !bytes.isEmpty {
                if store.write(bytes, account: key) {
                    defaults.removeObject(forKey: key)
                    record(key, .some(bytes), in: store)
                } else {
                    record(key, nil, in: store)
                }
                return bytes
            }
            defaults.removeObject(forKey: key)
        }
        return read(key, from: store, cached: cached)
    }

    static func string(forKey key: String, defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) -> String? {
        data(forKey: key, defaults: defaults, store: store).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func set(_ value: String?, forKey key: String, defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) {
        setData(value.map { Data($0.utf8) }, forKey: key, defaults: defaults, store: store)
    }

    static func setData(_ value: Data?, forKey key: String, defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) {
        guard let value, !value.isEmpty else {
            remove(forKey: key, defaults: defaults, store: store)
            return
        }
        let store = store ?? backend
        if store.write(value, account: key) {
            defaults.removeObject(forKey: key)
            record(key, .some(value), in: store)
        } else {
            AppLog.problem("Could not store a secret in the Keychain; keeping it in defaults until it can be")
            defaults.set(value, forKey: key)
            record(key, nil, in: store)
        }
    }

    static func remove(forKey key: String, defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) {
        let store = store ?? backend
        store.delete(key)
        defaults.removeObject(forKey: key)
        record(key, nil, in: store)
    }

    static func removeAll(prefix key: String, defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) {
        let store = store ?? backend
        for account in store.accounts() where account == key || account.hasPrefix(key + ".") {
            store.delete(account)
        }
        lock.withLock {
            generation += 1
            if current === store { cache = cache.filter { $0.key != key && !$0.key.hasPrefix(key + ".") } }
        }
        for name in defaults.dictionaryRepresentation().keys where isSecret(name) && (name == key || name.hasPrefix(key + ".")) {
            defaults.removeObject(forKey: name)
        }
    }

    static func adopt(
        _ value: Any?, forKey key: String, overwrite: Bool = true,
        defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil
    ) {
        guard let value, let bytes = Self.bytes(value), !bytes.isEmpty else { return }
        if !overwrite, read(key, from: store ?? backend, cached: store == nil) != nil { return }
        setData(bytes, forKey: key, defaults: defaults, store: store)
    }

    static func migrate(defaults: UserDefaults = .standard, store: HonbakoSecretBackend? = nil) {
        for key in defaults.dictionaryRepresentation().keys where isSecret(key) {
            _ = data(forKey: key, defaults: defaults, store: store)
        }
    }

    private static func bytes(_ value: Any) -> Data? {
        if let string = value as? String { return Data(string.utf8) }
        if let data = value as? Data { return data }
        return nil
    }
}
