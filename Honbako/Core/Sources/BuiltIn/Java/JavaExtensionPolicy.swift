#if HONBAKO_APP
import CryptoKit
import Foundation
import HonbakoKit

enum JavaExtensionPolicy {
    static let termsVersion = "2026-12-20"
    static let termsKey = "Honbako.Extensions.termsAccepted"

    static let termsURL = URL(string: "https://missingems.github.io/Honbako/terms/")!
    static let copyrightURL = URL(string: "https://missingems.github.io/Honbako/copyright/")!

    static func hasAcceptedTerms(defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: termsKey) == termsVersion
    }

    static func acceptTerms(defaults: UserDefaults = .standard) { defaults.set(termsVersion, forKey: termsKey) }

    static let termsMessage = String(localized: "Agree to the extension terms before you add a repository or install an extension.")

    static func requireTerms(defaults: UserDefaults = .standard) throws {
        guard hasAcceptedTerms(defaults: defaults) else { throw SourceError.message(termsMessage) }
    }

    static let insecureRepositoryMessage = String(localized: "This link uses http. Honbako adds repositories only from https links.")
    static let insecurePackageMessage = String(localized: "This extension’s file isn’t offered over https, so it can’t be installed.")

    static func isSecure(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
        switch url.scheme?.lowercased() {
        case "https": return true
        #if DEBUG
        case "http": return isLoopback(host)
        #endif
        default: return false
        }
    }

    static func isLoopback(_ host: String) -> Bool {
        if ["localhost", "::1", "[::1]"].contains(host) { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.first == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    static func requireSecure(_ url: URL, message: String = insecureRepositoryMessage) throws {
        guard isSecure(url) else { throw SourceError.message(message) }
    }

    static func requireSecure(_ response: URLResponse, message: String = insecureRepositoryMessage) throws {
        if let url = response.url { try requireSecure(url, message: message) }
    }

    static func data(from url: URL, session: URLSession = .shared) async throws -> (Data, URLResponse) {
        try requireSecure(url)
        let (data, response) = try await session.data(from: url)
        try requireSecure(response)
        return (data, response)
    }

    static let showsAdultKey = "Honbako.Extensions.showAdult"

    static func showsAdult(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: showsAdultKey)
    }

    static let adultMessage = String(localized: "This extension is marked 18+. To install it, turn on Show 18+ Extensions in the repository’s list.")

    static let changedFileMessage = String(localized: "This extension’s file changed after it was installed. Remove the extension and install it again.")

    static func sha256(of file: URL) -> String? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func fileMatches(_ expected: String?, file: URL) -> Bool {
        guard let expected else { return true }
        return sha256(of: file) == expected.lowercased()
    }

    static func refusal(
        toInstall package: JavaExtensionCatalog.Package,
        artifact: URL?,
        config: JavaExtensionConfig = JavaExtensionConfigStore.shared.current,
        defaults: UserDefaults = .standard
    ) -> String? {
        if config.blocksPackage(name: package.packageName, address: artifact)
            || package.artifacts.contains(where: { config.blocksPackage(name: package.packageName, address: $0.url) }) {
            return JavaExtensionConfig.blockedExtensionMessage
        }
        let sites = package.sources.compactMap(\.homeURL)
        if !sites.isEmpty, sites.allSatisfy(config.blocksSite) { return JavaExtensionConfig.blockedSourceMessage }
        if !hasAcceptedTerms(defaults: defaults) { return termsMessage }
        if package.contentWarning >= 2, !showsAdult(defaults: defaults) { return adultMessage }
        if let artifact, !isSecure(artifact) { return insecurePackageMessage }
        return nil
    }

    static func loads(
        _ installed: InstalledJavaExtension,
        config: JavaExtensionConfig = JavaExtensionConfigStore.shared.current,
        defaults: UserDefaults = .standard
    ) -> Bool {
        if config.blocksPackage(name: installed.packageName, address: installed.packageURL, sha256: installed.packageSHA256) {
            return false
        }
        if installed.isNsfw, !showsAdult(defaults: defaults) { return false }
        let file = JavaExtensionLibrary.file(for: installed.packageName)
        return FileManager.default.fileExists(atPath: file.path) && fileMatches(installed.packageSHA256, file: file)
    }

    static func allowedSources(of installed: InstalledJavaExtension,
                               config: JavaExtensionConfig = JavaExtensionConfigStore.shared.current) -> [JavaBridge.Source] {
        installed.sources.filter { !config.blocksSite($0.baseUrl.flatMap(URL.init(string:))) }
    }
}
#endif
