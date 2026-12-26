#if HONBAKO_APP
import Foundation
import HonbakoKit

struct JavaExtensionConfig: Equatable, Sendable {
    struct Blocklist: Equatable, Sendable {
        var sites: [String] = []
        var packages: [String] = []
        var hashes: [String] = []

        var isEmpty: Bool { sites.isEmpty && packages.isEmpty && hashes.isEmpty }
    }

    var onDevice = true
    var minimumBuild = 0
    var blocklist = Blocklist()

    static let `default` = JavaExtensionConfig()
    static let url = URL(string: "https://honbako.xyz/config/extensions.json")!
    static let maximumBytes = 256 * 1024

    static func parse(_ data: Data) -> JavaExtensionConfig? {
        guard data.count <= maximumBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var config = JavaExtensionConfig()
        if let value = object["onDevice"] {
            guard let flag = value as? Bool, isBoolean(value) else { return nil }
            config.onDevice = flag
        }
        if let value = object["minimumBuild"] {
            guard let number = value as? Int, !isBoolean(value), number >= 0 else { return nil }
            config.minimumBuild = number
        }
        if let value = object["blocklist"] {
            guard let lists = value as? [String: Any] else { return nil }
            func entries(_ key: String) -> [String]? {
                guard let value = lists[key] else { return [] }
                guard let items = value as? [String], items.count <= 5000 else { return nil }
                return items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    .filter { $0.count >= 4 && $0.count <= 512 }
            }
            guard let sites = entries("sites"), let packages = entries("packages"), let hashes = entries("hashes") else { return nil }
            config.blocklist = .init(sites: sites.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) },
                                     packages: packages, hashes: hashes)
        }
        return config
    }

    private static func isBoolean(_ value: Any) -> Bool {
        (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
    }

    func allowsDevice(build: Int) -> Bool { onDevice && build >= minimumBuild }

    func blocksSite(host: String?) -> Bool {
        guard var host = host?.lowercased(), !host.isEmpty else { return false }
        while host.hasSuffix(".") { host.removeLast() }
        return blocklist.sites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func blocksSite(_ url: URL?) -> Bool { blocksSite(host: url?.host) }

    func blocksPackage(name: String, address: URL?, sha256: String? = nil) -> Bool {
        let name = name.lowercased(), address = address?.absoluteString.lowercased() ?? ""
        if blocklist.packages.contains(where: { name.contains($0) || address.contains($0) }) { return true }
        if let sha256 = sha256?.lowercased(), blocklist.hashes.contains(sha256) { return true }
        return false
    }

    static let blockedExtensionMessage = String(localized: "This extension isn’t available in Honbako.")
    static let blockedSourceMessage = String(localized: "This source isn’t available in Honbako.")
}

final class JavaExtensionConfigStore: @unchecked Sendable {
    static let shared = JavaExtensionConfigStore(
        cache: JavaExtensionLibrary.directory.appending(path: "remote-config.json"))

    private let lock = NSLock()
    private let cache: URL?
    private var value: JavaExtensionConfig
    private var lastFetch = Date.distantPast
    private var refreshing = false

    init(cache: URL?) {
        self.cache = cache
        value = cache.flatMap { try? Data(contentsOf: $0) }.flatMap(JavaExtensionConfig.parse) ?? .default
    }

    var current: JavaExtensionConfig { lock.withLock { value } }

    @discardableResult
    func accept(_ data: Data) -> Bool {
        guard let config = JavaExtensionConfig.parse(data) else { return false }
        let changed = lock.withLock { () -> Bool in
            defer { value = config }
            return value != config
        }
        if changed, let cache {
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache, options: .atomic)
        }
        return changed
    }

    static func request(for url: URL = JavaExtensionConfig.url) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 15)
        request.httpShouldHandleCookies = false
        return request
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    func refreshIfStale(after interval: TimeInterval = 6 * 60 * 60) async {
        let due = lock.withLock { () -> Bool in
            guard !refreshing, Date().timeIntervalSince(lastFetch) > interval else { return false }
            refreshing = true
            return true
        }
        guard due else { return }
        var changed = false
        if let (data, response) = try? await Self.session.data(for: Self.request()),
           (response as? HTTPURLResponse)?.statusCode == 200,
           response.url?.scheme?.lowercased() == "https" {
            changed = accept(data)
            lock.withLock { lastFetch = Date() }
        }
        lock.withLock { refreshing = false }
        if changed { await SourceList.shared.extensionsChanged() }
    }
}
#endif
