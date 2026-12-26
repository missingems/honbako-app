#if HONBAKO_APP
import HonbakoKit
import Foundation

struct InstalledJavaExtension: Codable, Equatable, Identifiable, Sendable {
    let packageName: String
    let name: String
    let versionName: String
    let versionCode: Int64
    let language: String
    let isNsfw: Bool
    let iconURL: URL?
    let repositoryURL: URL?
    let sources: [JavaBridge.Source]
    var packageURL: URL?
    var packageSHA256: String?

    var id: String { packageName }
}

enum JavaExtensionLibrary {
    private static let lock = NSLock()

    static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "JavaExtensions", directoryHint: .isDirectory)
    }

    private static var indexURL: URL { directory.appending(path: "installed.json") }

    static func file(for packageName: String) -> URL {
        directory.appending(path: "\(packageName).jar")
    }

    static func installed() -> [InstalledJavaExtension] {
        lock.withLock {
            (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([InstalledJavaExtension].self, from: $0) } ?? []
        }
    }

    private static func save(_ extensions: [InstalledJavaExtension]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(extensions.sorted { $0.packageName < $1.packageName }).write(to: indexURL, options: .atomic)
    }

    static func install(
        _ package: JavaExtensionCatalog.Package,
        artifact: URL,
        repositoryURL: URL?
    ) async throws -> InstalledJavaExtension {
        guard JavaExtensionRuntime.isAvailable else { throw SourceError.message(JavaExtensionRuntime.unavailableMessage) }
        try JavaExtensionPolicy.requireSecure(artifact, message: JavaExtensionPolicy.insecurePackageMessage)
        let (download, response) = try await URLSession.shared.download(from: artifact)
        defer { try? FileManager.default.removeItem(at: download) }
        try JavaExtensionPolicy.requireSecure(response, message: JavaExtensionPolicy.insecurePackageMessage)
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else {
            throw SourceError.message(String(localized: "The extension couldn’t be downloaded."))
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appending(path: "\(package.packageName).staged.jar")
        try? FileManager.default.removeItem(at: staged)
        if artifact.pathExtension.lowercased() == "apk" {
            let apk = directory.appending(path: "\(package.packageName).download.apk")
            try? FileManager.default.removeItem(at: apk)
            try FileManager.default.moveItem(at: download, to: apk)
            defer { try? FileManager.default.removeItem(at: apk) }
            var request = JavaBridgeRequest(operation: "convert", extensionPath: staged.path)
            request.apkPath = apk.path
            request.outputPath = staged.path
            let _: JavaBridge.Conversion = try await JavaExtensionRuntime.call(request, baseURL: nil)
        } else {
            try FileManager.default.moveItem(at: download, to: staged)
        }
        let sha256 = JavaExtensionPolicy.sha256(of: staged)
        if JavaExtensionConfigStore.shared.current.blocksPackage(name: package.packageName, address: artifact, sha256: sha256) {
            try? FileManager.default.removeItem(at: staged)
            throw SourceError.message(JavaExtensionConfig.blockedExtensionMessage)
        }
        let discovery: JavaBridge.Discovery
        do {
            var request = JavaBridgeRequest(operation: "discover", extensionPath: staged.path)
            request.packageSHA256 = sha256
            discovery = try await JavaExtensionRuntime.call(request, baseURL: nil)
            JavaExtensionRuntime.reportedLimits = discovery.limits
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        guard discovery.package == package.packageName else {
            try? FileManager.default.removeItem(at: staged)
            throw SourceError.message(String(localized: "This file isn’t the extension the repository lists."))
        }
        let destination = file(for: package.packageName)
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: staged)
        } else {
            try FileManager.default.moveItem(at: staged, to: destination)
        }
        return try record(package, discovery: discovery, repositoryURL: repositoryURL, packageURL: artifact, sha256: sha256)
    }

    private static func record(
        _ package: JavaExtensionCatalog.Package,
        discovery: JavaBridge.Discovery,
        repositoryURL: URL?,
        packageURL: URL,
        sha256: String? = nil
    ) throws -> InstalledJavaExtension {
        guard discovery.package == package.packageName else {
            throw SourceError.message(String(localized: "This file isn’t the extension the repository lists."))
        }
        let installed = InstalledJavaExtension(
            packageName: package.packageName,
            name: package.name,
            versionName: discovery.version,
            versionCode: package.versionCode,
            language: package.language,
            isNsfw: package.contentWarning >= 2,
            iconURL: package.iconURL,
            repositoryURL: repositoryURL,
            sources: discovery.sources,
            packageURL: packageURL,
            packageSHA256: sha256
        )
        try lock.withLock {
            var extensions = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([InstalledJavaExtension].self, from: $0) } ?? []
            extensions.removeAll { $0.packageName == installed.packageName }
            extensions.append(installed)
            try save(extensions)
        }
        HonbakoSourceSetupRemovals.standard.forget(JavaExtensionSetupSync.removalRecord(packageName: installed.packageName))
        NotificationCenter.default.post(name: JavaExtensionRepositories.setupChanged, object: nil)
        return installed
    }

    static func recordMissingHashes() {
        lock.withLock {
            var extensions = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([InstalledJavaExtension].self, from: $0) } ?? []
            var changed = false
            for index in extensions.indices where extensions[index].packageSHA256 == nil {
                guard let hash = JavaExtensionPolicy.sha256(of: file(for: extensions[index].packageName)) else { continue }
                extensions[index].packageSHA256 = hash
                changed = true
            }
            if changed { try? save(extensions) }
        }
    }

    static func remove(packageName: String) throws {
        try lock.withLock {
            var extensions = (try? Data(contentsOf: indexURL)).flatMap { try? JSONDecoder().decode([InstalledJavaExtension].self, from: $0) } ?? []
            extensions.removeAll { $0.packageName == packageName }
            try save(extensions)
        }
        HonbakoSourceSetupRemovals.standard.note(JavaExtensionSetupSync.removalRecord(packageName: packageName))
        NotificationCenter.default.post(name: JavaExtensionRepositories.setupChanged, object: nil)
        try? FileManager.default.removeItem(at: file(for: packageName))
        if packageName.wholeMatch(of: /[A-Za-z0-9_-][A-Za-z0-9._-]*/) != nil {
            try? FileManager.default.removeItem(at: dataDirectory.appending(path: packageName, directoryHint: .isDirectory))
        }
    }

    static var dataDirectory: URL { directory.appending(path: "ExtensionData", directoryHint: .isDirectory) }
}

enum JavaExtensionSources {
    static let keyPrefix = "java"

    static func key(sourceID: String) -> String { "\(keyPrefix).\(sourceID)" }

    static func isJavaKey(_ key: String) -> Bool { key.hasPrefix("\(keyPrefix).") }

    static func shown() -> [(InstalledJavaExtension, JavaBridge.Source)] {
        guard JavaExtensionRuntime.isAvailable else { return [] }
        JavaExtensionLibrary.recordMissingHashes()
        return JavaExtensionLibrary.installed().filter { JavaExtensionPolicy.loads($0) }.flatMap { installed in
            let allowed = Set(JavaExtensionPolicy.allowedSources(of: installed).map(\.id))
            return visible(installed, preferredLanguages: Locale.preferredLanguages)
                .filter { allowed.contains($0.id) }.map { (installed, $0) }
        }
    }

    static func visible(_ installed: InstalledJavaExtension, preferredLanguages: [String]) -> [JavaBridge.Source] {
        func base(_ code: String) -> String {
            String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
        }
        guard Set(installed.sources.map { base($0.language) }).count > 1 else { return installed.sources }
        let read = Set(preferredLanguages.map(base)).union(["en", "all", "multi", base(installed.language)])
        let shown = installed.sources.filter { read.contains(base($0.language)) }
        return shown.isEmpty ? installed.sources : shown
    }
}

extension HonbakoKit.Source {
    static func javaExtension(_ installed: InstalledJavaExtension, source: JavaBridge.Source) -> HonbakoKit.Source {
        .init(
            key: JavaExtensionSources.key(sourceID: source.id),
            name: source.name,
            version: Int(clamping: installed.versionCode),
            languages: [source.language == "all" ? "multi" : source.language],
            urls: source.baseUrl.flatMap(URL.init(string:)).map { [$0] } ?? [],
            contentRating: installed.isNsfw ? .containsNsfw : .safe,
            imageUrl: installed.iconURL,
            provider: JavaExtensionRunner(packageName: installed.packageName, packageURL: installed.packageURL,
                                        packageSHA256: installed.packageSHA256, source: source)
        )
    }
}
#endif
