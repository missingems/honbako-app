@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoJavaExtensionConfigTests {
    private static func config(_ json: String) -> JavaExtensionConfig? { JavaExtensionConfig.parse(Data(json.utf8)) }

    private static func defaults() -> UserDefaults {
        let name = "honbako.config.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test("With nothing fetched, extensions run on the device and nothing is refused")
    func defaultsAreOpen() {
        let config = JavaExtensionConfig.default
        #expect(config.onDevice)
        #expect(config.minimumBuild == 0)
        #expect(config.blocklist.isEmpty)
        #expect(Self.config("{}") == .default)
    }

    @Test("The published file reads as the defaults")
    func publishedFile() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "AppStore/website/config/extensions.json")
        guard let data = try? Data(contentsOf: file) else { return }
        #expect(JavaExtensionConfig.parse(data) == .default)
    }

    @Test("Every field is read, and entries are trimmed and lowercased")
    func parsesFields() throws {
        let config = try #require(Self.config(#"""
        {"onDevice": false, "minimumBuild": 140, "future": {"x": 1},
         "blocklist": {"sites": [" Example.COM. ", "ab"], "packages": ["xyz.honbako.Blocked"], "hashes": ["ABCDEF0123"]}}
        """#))
        #expect(!config.onDevice)
        #expect(config.minimumBuild == 140)
        #expect(config.blocklist.sites == ["example.com"])
        #expect(config.blocklist.packages == ["xyz.honbako.blocked"])
        #expect(config.blocklist.hashes == ["abcdef0123"])
    }

    @Test("A file of the wrong shape is treated as not fetched", arguments: [
        "", "[]", "not json", #"{"onDevice": "no"}"#, #"{"onDevice": 0}"#, #"{"minimumBuild": -1}"#, #"{"minimumBuild": true}"#,
        #"{"minimumBuild": "12"}"#, #"{"blocklist": []}"#, #"{"blocklist": {"sites": "example.com"}}"#,
        #"{"blocklist": {"sites": [1]}}"#,
    ])
    func malformedIsRejected(json: String) {
        #expect(Self.config(json) == nil)
    }

    @Test("An oversized file is treated as not fetched")
    func oversizedIsRejected() {
        let padding = String(repeating: " ", count: JavaExtensionConfig.maximumBytes)
        #expect(Self.config("{}" + padding) == nil)
    }

    @Test("A file that can't be read keeps the last good one, on disk too")
    func lastGoodIsKept() throws {
        let cache = FileManager.default.temporaryDirectory.appending(path: "honbako-config-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = JavaExtensionConfigStore(cache: cache)
        #expect(store.current == .default)
        #expect(store.accept(Data(#"{"onDevice": false, "blocklist": {"sites": ["example.com"]}}"#.utf8)))
        #expect(!store.current.onDevice)
        #expect(!store.accept(Data("<html>Service unavailable</html>".utf8)))
        #expect(!store.accept(Data()))
        #expect(!store.current.onDevice)
        #expect(store.current.blocksSite(host: "example.com"))
        let relaunched = JavaExtensionConfigStore(cache: cache)
        #expect(relaunched.current == store.current)
        #expect(JavaExtensionConfigStore(cache: nil).current == .default)
    }

    @Test("The request says nothing about who is asking")
    func requestIsAnonymous() {
        let request = JavaExtensionConfigStore.request()
        #expect(request.url?.absoluteString == "https://honbako.xyz/config/extensions.json")
        #expect(request.url?.query == nil)
        #expect(request.allHTTPHeaderFields?.isEmpty ?? true)
        #expect(!request.httpShouldHandleCookies)
        #expect(request.httpMethod == "GET")
    }

    @Test("Extensions run in a build with the runtime, unless something switched them off")
    func availability() {
        func available(vm: Bool = true, config: JavaExtensionConfig = .default, build: Int = 150, local: Bool? = nil) -> Bool {
            JavaExtensionRuntime.isAvailable(hasDeviceRuntime: vm, config: config, build: build, localSwitch: local)
        }
        #expect(available())
        #expect(!available(vm: false))
        #expect(!available(config: .init(onDevice: false)))
        let newerOnly = JavaExtensionConfig(minimumBuild: 160)
        #expect(!available(config: newerOnly, build: 159))
        #expect(available(config: newerOnly, build: 160))
        #expect(!available(local: false))
        #expect(available(local: true))
    }

    @Test("No remote or local value turns extensions on, or lets through what the defaults refuse")
    func nothingWidens() {
        let configs = [JavaExtensionConfig.default, .init(onDevice: false), .init(minimumBuild: 10_000),
                       .init(onDevice: true, minimumBuild: 0, blocklist: .init(sites: ["example.com"], packages: ["blocked"], hashes: ["abcd1234"]))]
        for local in [Bool?.none, true, false] {
            for config in configs {
                #expect(!JavaExtensionRuntime.isAvailable(hasDeviceRuntime: false, config: config, build: 150, localSwitch: local))
            }
        }
        let defaults = Self.defaults()
        let package = JavaExtensionCatalog.Package(name: "Fixture", packageName: "xyz.honbako.fixture", extensionLib: "1.4",
            versionCode: 1, versionName: "1.4.1", language: "en", contentWarning: 3, iconURL: nil, artifacts: [], sources: [])
        for config in configs {
            #expect(JavaExtensionPolicy.refusal(toInstall: package, artifact: nil, config: config, defaults: defaults) != nil)
        }
    }

    @Test("What the bridge refuses or gives up on reaches the reader in plain words")
    func bridgeFailures() {
        func message(_ type: String?, _ error: String? = "java text") -> String? {
            if case .message(let text) = JavaExtensionRuntime.failure(errorType: type, error: error) { return text }
            return nil
        }
        #expect(message("denied:blockedSite") == JavaExtensionConfig.blockedSourceMessage)
        let refused = "This extension tried to do something Honbako doesn’t allow, so the request was stopped."
        for kind in ["file", "process", "code", "exit", "privateAddress", "network"] {
            #expect(message("denied:" + kind) == String(localized: String.LocalizationValue(refused)))
        }
        #expect(message("timeout") == String(localized: "The extension took too long to answer. Try again."))
        #expect(message("sandboxUnavailable") == String(localized: "Extensions can’t run safely in this version of Honbako. Update Honbako and try again."))
        #expect(message("java.io.IOException") == "java text")
        #expect(JavaExtensionRuntime.timeoutType == "timeout")
    }

    @Test("A request past its deadline opens as a book that is taking too long")
    func deadlineIsATimeout() {
        #expect(HonbakoOpenFailure.signal(for: URLError(.timedOut), ownSignals: [:]) == .timedOut)
    }

    @Test("On the device a request carries the refused sites; a conversion and an unset list carry none")
    func requestCarriesBlockedSites() throws {
        var request = JavaBridgeRequest(operation: "popular", extensionPath: "/tmp/fixture.jar")
        func keys() throws -> [String: Any] {
            try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        }
        #expect(try keys()["blockedSites"] == nil)
        request.blockedSites = ["example.com"]
        #expect(try keys()["blockedSites"] as? [String] == ["example.com"])
        request.blockedSites = []
        #expect(try (keys()["blockedSites"] as? [String])?.isEmpty == true)
        #expect(try keys().count <= 24)
    }

    @Test("A refused site covers its subdomains and nothing else")
    func siteMatching() {
        let config = JavaExtensionConfig(blocklist: .init(sites: ["example.com"]))
        #expect(config.blocksSite(host: "example.com"))
        #expect(config.blocksSite(host: "API.Example.com"))
        #expect(config.blocksSite(host: "example.com."))
        #expect(config.blocksSite(URL(string: "https://cdn.img.example.com/a.jpg")))
        #expect(!config.blocksSite(host: "notexample.com"))
        #expect(!config.blocksSite(host: "example.com.evil.test"))
        #expect(!config.blocksSite(host: nil))
        #expect(!JavaExtensionConfig.default.blocksSite(host: "example.com"))
    }

    @Test("A refused package is matched by name, by address or by the hash of its file")
    func packageMatching() {
        let config = JavaExtensionConfig(blocklist: .init(packages: ["xyz.honbako.blocked", "/blocked-repo/"], hashes: ["abcd1234"]))
        #expect(config.blocksPackage(name: "xyz.honbako.blocked", address: nil))
        #expect(config.blocksPackage(name: "XYZ.Honbako.Blocked", address: nil))
        #expect(config.blocksPackage(name: "xyz.honbako.fine", address: URL(string: "https://example.com/blocked-repo/jar/fine.jar")))
        #expect(config.blocksPackage(name: "xyz.honbako.fine", address: nil, sha256: "ABCD1234"))
        #expect(!config.blocksPackage(name: "xyz.honbako.fine", address: URL(string: "https://example.com/repo/jar/fine.jar"), sha256: "ffff0000"))
    }

    @Test("A refused extension can't be installed and is no longer loaded")
    func blockedAtInstallAndLoad() throws {
        let defaults = Self.defaults()
        JavaExtensionPolicy.acceptTerms(defaults: defaults)
        let config = JavaExtensionConfig(blocklist: .init(sites: ["blocked.example"], packages: ["xyz.honbako.blocked"], hashes: ["abcd1234"]))
        func package(_ name: String, site: String? = nil) -> JavaExtensionCatalog.Package {
            .init(name: "Fixture", packageName: name, extensionLib: "1.4", versionCode: 1, versionName: "1.4.1", language: "en",
                  contentWarning: 1, iconURL: nil, artifacts: [],
                  sources: site.map { [.init(id: "1", name: "Site", language: "en", homeURL: URL(string: $0), mirrorURLs: [], message: nil, versionID: nil)] } ?? [])
        }
        #expect(JavaExtensionPolicy.refusal(toInstall: package("xyz.honbako.blocked"), artifact: nil, config: config, defaults: defaults)
            == JavaExtensionConfig.blockedExtensionMessage)
        #expect(JavaExtensionPolicy.refusal(toInstall: package("xyz.honbako.fine", site: "https://www.blocked.example"), artifact: nil,
                                            config: config, defaults: defaults) == JavaExtensionConfig.blockedSourceMessage)
        #expect(JavaExtensionPolicy.refusal(toInstall: package("xyz.honbako.fine", site: "https://fine.example"), artifact: nil,
                                            config: config, defaults: defaults) == nil)

        func installed(_ name: String, hash: String? = nil, sites: [String] = []) -> InstalledJavaExtension {
            .init(packageName: name, name: "Fixture", versionName: "1.4.1", versionCode: 1, language: "en", isNsfw: false, iconURL: nil,
                  repositoryURL: nil, sources: sites.enumerated().map {
                      .init(id: String($0.offset), name: "Site", language: "en", supportsLatest: false, baseUrl: $0.element, headers: nil)
                  }, packageSHA256: hash)
        }
        try FileManager.default.createDirectory(at: JavaExtensionLibrary.directory, withIntermediateDirectories: true)
        let id = UInt32.random(in: 0...UInt32.max)
        let blocked = "xyz.honbako.blocked\(id)", fine = "xyz.honbako.fine\(id)"
        let files = [blocked, fine].map(JavaExtensionLibrary.file)
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        for file in files { try Data("abc".utf8).write(to: file) }
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        let refusesHash = JavaExtensionConfig(blocklist: .init(hashes: [hash]))
        #expect(!JavaExtensionPolicy.loads(installed(blocked), config: config, defaults: defaults))
        #expect(!JavaExtensionPolicy.loads(installed(fine, hash: hash), config: refusesHash, defaults: defaults))
        #expect(JavaExtensionPolicy.loads(installed(fine, hash: hash), config: config, defaults: defaults))
        let mixed = installed("xyz.honbako.fine", sites: ["https://blocked.example", "https://fine.example"])
        #expect(JavaExtensionPolicy.allowedSources(of: mixed, config: config).map(\.baseUrl) == ["https://fine.example"])
    }

    @Test("An extension with no file here isn't offered until it is installed again")
    func recordWithoutFile() {
        let defaults = Self.defaults()
        let installed = InstalledJavaExtension(packageName: "xyz.honbako.nofile\(UInt32.random(in: 0...UInt32.max))", name: "Fixture",
            versionName: "1.4.1", versionCode: 1, language: "en", isNsfw: false, iconURL: nil, repositoryURL: nil, sources: [])
        #expect(!JavaExtensionPolicy.loads(installed, config: .default, defaults: defaults))
    }
}
