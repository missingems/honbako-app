@testable import Honbako
import Foundation
import HonbakoKit
import Testing

struct HonbakoJavaExtensionPolicyTests {
    private static func defaults() -> UserDefaults {
        let name = "honbako.policy.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private static func package(warning: Int64 = 1, name: String = "xyz.honbako.fixture") -> JavaExtensionCatalog.Package {
        .init(name: "Fixture", packageName: name, extensionLib: "1.4", versionCode: 1, versionName: "1.4.1",
              language: "en", contentWarning: warning, iconURL: nil,
              artifacts: [.init(format: .javaArchive, url: URL(string: "https://example.com/jar/fixture.jar")!)], sources: [])
    }

    private static func message(_ error: (any Error)?) -> String? {
        if case .message(let text)? = error as? SourceError { return text }
        return nil
    }

    @Test("Repository files and packages are fetched over https only")
    func httpsOnly() {
        #expect(JavaExtensionPolicy.isSecure(URL(string: "https://example.com/index.min.json")!))
        #expect(JavaExtensionPolicy.isSecure(URL(string: "HTTPS://example.com/repo.json")!))
        #expect(!JavaExtensionPolicy.isSecure(URL(string: "http://example.com/index.min.json")!))
        #expect(!JavaExtensionPolicy.isSecure(URL(string: "http://192.168.1.10/index.min.json")!))
        #expect(!JavaExtensionPolicy.isSecure(URL(string: "ftp://example.com/index.min.json")!))
        #expect(!JavaExtensionPolicy.isSecure(URL(string: "file:///tmp/index.min.json")!))
        #expect(!JavaExtensionPolicy.isSecure(URL(string: "https:///index.min.json")!))
        #expect(JavaExtensionPolicy.isSecure(URL(string: "http://127.0.0.1:8080/index.min.json")!))
        #expect(JavaExtensionPolicy.isSecure(URL(string: "http://localhost/index.min.json")!))
        #expect(!JavaExtensionPolicy.isSecure(URL(string: "http://127.0.0.1.example.com/index.min.json")!))
    }

    @Test("A redirect that leaves https is refused")
    func redirectDowngrade() {
        let landed = URLResponse(url: URL(string: "http://example.com/file.jar")!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        #expect(throws: SourceError.self) { try JavaExtensionPolicy.requireSecure(landed) }
        let stayed = URLResponse(url: URL(string: "https://cdn.example.com/file.jar")!, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)
        #expect(throws: Never.self) { try JavaExtensionPolicy.requireSecure(stayed) }
    }

    @Test("Adding an http repository is refused before anything is fetched")
    func httpRepositoryRefused() async {
        let defaults = Self.defaults()
        JavaExtensionPolicy.acceptTerms(defaults: defaults)
        var thrown: (any Error)?
        do { _ = try await JavaExtensionRepositories.add(url: URL(string: "http://example.com/index.min.json")!, defaults: defaults) }
        catch { thrown = error }
        #expect(Self.message(thrown) == JavaExtensionPolicy.insecureRepositoryMessage)
        #expect(JavaExtensionRepositories.all(defaults: defaults).isEmpty)
    }

    @Test("An http package is refused")
    func httpPackageRefused() {
        let defaults = Self.defaults()
        JavaExtensionPolicy.acceptTerms(defaults: defaults)
        let refusal = JavaExtensionPolicy.refusal(toInstall: Self.package(), artifact: URL(string: "http://example.com/apk/fixture.apk")!, defaults: defaults)
        #expect(refusal == JavaExtensionPolicy.insecurePackageMessage)
        #expect(JavaExtensionPolicy.refusal(toInstall: Self.package(), artifact: URL(string: "https://example.com/apk/fixture.apk")!, defaults: defaults) == nil)
    }

    @Test("Nothing is added or installed before the terms are agreed")
    func termsGate() async {
        let defaults = Self.defaults()
        #expect(!JavaExtensionPolicy.hasAcceptedTerms(defaults: defaults))
        #expect(JavaExtensionPolicy.refusal(toInstall: Self.package(), artifact: nil, defaults: defaults) == JavaExtensionPolicy.termsMessage)
        var thrown: (any Error)?
        do { _ = try await JavaExtensionRepositories.add(url: URL(string: "https://example.com/index.min.json")!, defaults: defaults) }
        catch { thrown = error }
        #expect(Self.message(thrown) == JavaExtensionPolicy.termsMessage)

        let offer = JavaExtensionRepositories.Offer(package: Self.package(),
            repository: .init(indexURL: URL(string: "https://example.com/index.min.json")!, name: "Fixture"))
        thrown = nil
        do { _ = try await JavaExtensionRepositories.install(offer, defaults: defaults) } catch { thrown = error }
        #expect(Self.message(thrown) == JavaExtensionPolicy.termsMessage)
    }

    @Test("Agreeing is kept, and a new version asks again")
    func newTermsAskAgain() {
        let defaults = Self.defaults()
        JavaExtensionPolicy.acceptTerms(defaults: defaults)
        #expect(JavaExtensionPolicy.hasAcceptedTerms(defaults: defaults))
        defaults.set("2020-01-01", forKey: JavaExtensionPolicy.termsKey)
        #expect(!JavaExtensionPolicy.hasAcceptedTerms(defaults: defaults))
        #expect(throws: SourceError.self) { try JavaExtensionPolicy.requireTerms(defaults: defaults) }
    }

    @Test("An 18+ extension installs only after the setting is on")
    func adultGate() async {
        let defaults = Self.defaults()
        JavaExtensionPolicy.acceptTerms(defaults: defaults)
        #expect(!JavaExtensionPolicy.showsAdult(defaults: defaults))
        for warning in [Int64(2), 3] {
            #expect(JavaExtensionPolicy.refusal(toInstall: Self.package(warning: warning), artifact: nil, defaults: defaults)
                == JavaExtensionPolicy.adultMessage)
        }
        #expect(JavaExtensionPolicy.refusal(toInstall: Self.package(warning: 1), artifact: nil, defaults: defaults) == nil)

        let offer = JavaExtensionRepositories.Offer(package: Self.package(warning: 3),
            repository: .init(indexURL: URL(string: "https://example.com/index.min.json")!, name: "Fixture"))
        var thrown: (any Error)?
        do { _ = try await JavaExtensionRepositories.install(offer, defaults: defaults) } catch { thrown = error }
        #expect(Self.message(thrown) == JavaExtensionPolicy.adultMessage)

        defaults.set(true, forKey: JavaExtensionPolicy.showsAdultKey)
        #expect(JavaExtensionPolicy.refusal(toInstall: Self.package(warning: 3), artifact: nil, defaults: defaults) == nil)
    }

    @Test("An installed 18+ extension's sources are offered only while the setting is on")
    func adultSourcesHidden() throws {
        let defaults = Self.defaults()
        let name = "xyz.honbako.adultfixture\(UInt32.random(in: 0...UInt32.max))"
        let file = JavaExtensionLibrary.file(for: name)
        try FileManager.default.createDirectory(at: JavaExtensionLibrary.directory, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let installed = InstalledJavaExtension(packageName: name, name: "Fixture", versionName: "1.4.1",
            versionCode: 1, language: "en", isNsfw: true, iconURL: nil, repositoryURL: nil, sources: [])
        #expect(!JavaExtensionPolicy.loads(installed, defaults: defaults))
        defaults.set(true, forKey: JavaExtensionPolicy.showsAdultKey)
        #expect(JavaExtensionPolicy.loads(installed, defaults: defaults))
    }

    @Test("A file that no longer matches the hash kept at install isn't loaded")
    func changedFileRefused() throws {
        let name = "xyz.honbako.hashfixture\(UInt32.random(in: 0...UInt32.max))"
        let file = JavaExtensionLibrary.file(for: name)
        try FileManager.default.createDirectory(at: JavaExtensionLibrary.directory, withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let hash = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        #expect(JavaExtensionPolicy.sha256(of: file) == hash)
        var installed = InstalledJavaExtension(packageName: name, name: "Fixture", versionName: "1.4.1", versionCode: 1,
            language: "en", isNsfw: false, iconURL: nil, repositoryURL: nil, sources: [], packageSHA256: hash)
        #expect(JavaExtensionPolicy.loads(installed, defaults: Self.defaults()))
        #expect(JavaExtensionPolicy.fileMatches(hash.uppercased(), file: file))

        try Data("abd".utf8).write(to: file)
        #expect(!JavaExtensionPolicy.fileMatches(hash, file: file))
        #expect(!JavaExtensionPolicy.loads(installed, defaults: Self.defaults()))
        installed.packageSHA256 = nil
        #expect(JavaExtensionPolicy.loads(installed, defaults: Self.defaults()))
    }

    @Test("The hash kept at install is sent with each request, and survives the index file")
    func hashIsSentAndStored() throws {
        var request = JavaBridgeRequest(operation: "search", extensionPath: "/extensions/fixture.jar")
        request.packageSHA256 = "abc123"
        let sent = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        #expect(sent["packageSHA256"] as? String == "abc123")
        #expect(sent["packageURL"] == nil)

        let old = #"[{"packageName":"a.b","name":"A","versionName":"1.4.1","versionCode":1,"language":"en","isNsfw":false,"sources":[]}]"#
        let decoded = try JSONDecoder().decode([InstalledJavaExtension].self, from: Data(old.utf8))
        #expect(decoded.first?.packageSHA256 == nil)
    }

    @Test("Java's refusal of a changed file is explained in the reader's words")
    func mismatchMessage() {
        let failure = JavaExtensionRuntime.failure(errorType: "java.lang.IllegalArgumentException",
                                                   error: "Package identity mismatch: packageSHA256")
        #expect(Self.message(failure) == JavaExtensionPolicy.changedFileMessage)
        #expect(Self.message(JavaExtensionRuntime.failure(errorType: nil, error: "Unknown sourceId")) == "Unknown sourceId")
    }

    @Test("The reinstall question names the extension and where it comes from")
    func reinstallPromptNamesTheSource() {
        #expect(JavaExtensionReinstallPrompt.title(extensionName: "Honbako Sample").contains("Honbako Sample"))
        let message = JavaExtensionReinstallPrompt.message(repositoryName: "Honbako Sample Repository", host: "honbako.xyz")
        #expect(message.contains("Honbako Sample Repository"))
        #expect(message.contains("honbako.xyz"))
    }
}
