#if HONBAKO_APP
import HonbakoKit
import Foundation

enum JavaExtensionRuntime {
    static var hasDeviceRuntime: Bool { JavaExtensionExecutor.isAvailable }

    static let onDeviceKey = "Honbako.Extensions.onDevice"

    static func isAvailable(hasDeviceRuntime: Bool, config: JavaExtensionConfig, build: Int, localSwitch: Bool?) -> Bool {
        hasDeviceRuntime && config.allowsDevice(build: build) && localSwitch != false
    }

    static var isAvailable: Bool {
        isAvailable(hasDeviceRuntime: hasDeviceRuntime, config: JavaExtensionConfigStore.shared.current, build: currentBuild,
                    localSwitch: UserDefaults.standard.object(forKey: onDeviceKey) as? Bool)
    }

    static var unavailableMessage: String { String(localized: "Extensions aren’t available in this version of Honbako.") }

    static let currentBuild = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) ?? 0

    static func call<Result: Decodable>(
        _ request: JavaBridgeRequest,
        baseURL: URL?,
        as _: Result.Type = Result.self
    ) async throws -> Result {
        var response: JavaBridgeResponse<Result> = try await send(request, baseURL: baseURL)
        if response.errorType == "cloudflare", let url = response.url.flatMap(URL.init(string:)) {
            let userAgent = await UserAgentProvider.shared.getUserAgent()
            if await HonbakoCloudflareCheck.pass(url: url, userAgent: userAgent) {
                if let baseURL, let host = baseURL.host(), url.host() != host { await checkedHosts.add(url, for: host) }
                response = try await send(request, baseURL: baseURL)
            }
        }
        if response.ok, let result = response.result { return result }
        if response.errorType == timeoutType { throw URLError(.timedOut) }
        throw failure(errorType: response.errorType, error: response.error)
    }

    nonisolated(unsafe) static var reportedLimits: String?

    #if DEBUG
    @TaskLocal static var standIn: (@Sendable (JavaBridgeRequest) throws -> String)?
    #endif

    #if DEBUG
    nonisolated(unsafe) static var pictureStandIn: (@Sendable (JavaBridgeRequest) throws -> Picture)?
    static var makesPictures: Bool { isAvailable || pictureStandIn != nil }
    #else
    static var makesPictures: Bool { isAvailable }
    #endif

    struct Picture: Sendable {
        let data: Data
        let mediaType: String
        let asSent: Bool

        init(data: Data, mediaType: String?) {
            let parts = (mediaType ?? "").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            self.data = data
            self.mediaType = parts.first { $0.contains("/") } ?? "application/octet-stream"
            asSent = parts.contains("honbako-as-sent")
        }
    }

    static func picture(_ picture: JavaExtensionPicture) async throws -> Picture {
        do { return try await made(picture) } catch {
            guard let site = challengedSite(in: error), await pictureChecks.mayAsk(site) else { throw error }
            let userAgent = await UserAgentProvider.shared.getUserAgent()
            guard await HonbakoCloudflareCheck.pass(url: site, userAgent: userAgent) else {
                await pictureChecks.wasClosed(site)
                throw error
            }
            if let host = picture.baseURL?.host(), site.host() != host { await checkedHosts.add(site, for: host) }
            return try await made(picture)
        }
    }

    static func challengedSite(in error: any Error) -> URL? {
        let words = (error as NSError).localizedDescription
        guard let mark = words.range(of: "HonbakoCloudflareChallenge:") else { return nil }
        return URL(string: String(words[mark.upperBound...].prefix { !$0.isWhitespace }))
    }

    private actor PictureChecks {
        private var closed: [String: Date] = [:]
        func mayAsk(_ site: URL) -> Bool { closed[site.host() ?? ""].map { Date().timeIntervalSince($0) > 60 } ?? true }
        func wasClosed(_ site: URL) { closed[site.host() ?? ""] = Date() }
    }
    private static let pictureChecks = PictureChecks()

    private static func made(_ picture: JavaExtensionPicture) async throws -> Picture {
        #if DEBUG
        if let pictureStandIn { return try pictureStandIn(picture.request) }
        #endif
        guard isAvailable else { throw URLError(.resourceUnavailable) }
        let json = try await prepared(picture.request, baseURL: picture.baseURL)
        try await gate.enter(urgency: picture.urgency)
        do {
            try Task.checkCancellation()
            let made: Picture = try await withCheckedThrowingContinuation { continuation in
                executor.image(json: json) { payload, error in
                    if let payload {
                        continuation.resume(returning: Picture(data: payload.data, mediaType: payload.mediaType))
                    } else {
                        continuation.resume(throwing: error ?? URLError(.cannotDecodeContentData))
                    }
                }
            }
            await gate.leave()
            return made
        } catch {
            await gate.leave()
            throw error
        }
    }

    private static let executor: JavaExtensionExecutor = {
        JavaExtensionExecutor.host = JavaExtensionHost.shared
        return .sharedExecutor()
    }()

    static let timeoutType = "timeout"
    static let deniedPrefix = "denied:"

    static var cloudflareMessage: String {
        String(localized: "This site’s Cloudflare check didn’t pass. Try again, or try another network.")
    }

    static var needsBrowserMessage: String {
        String(localized: "This source only works in a web browser, so Honbako can’t read it.")
    }

    private static let deniedMessage = String(localized: "This extension tried to do something Honbako doesn’t allow, so the request was stopped.")
    private static let timeoutMessage = String(localized: "The extension took too long to answer. Try again.")
    private static let sandboxMessage = String(localized: "Extensions can’t run safely in this version of Honbako. Update Honbako and try again.")

    static func isOwnMessage(_ text: String) -> Bool {
        [cloudflareMessage, needsBrowserMessage, deniedMessage, timeoutMessage, sandboxMessage, JavaExtensionPolicy.changedFileMessage,
         JavaExtensionConfig.blockedExtensionMessage, JavaExtensionConfig.blockedSourceMessage,
         unavailableMessage].contains(text)
    }

    static func failure(errorType: String?, error: String?) -> SourceError {
        if errorType == "cloudflare" {
            return .message(cloudflareMessage)
        }
        if error?.hasPrefix(packageMismatchPrefix) == true {
            return .message(JavaExtensionPolicy.changedFileMessage)
        }
        if let errorType, errorType.hasPrefix(deniedPrefix) {
            if errorType == deniedPrefix + "blockedSite" { return .message(JavaExtensionConfig.blockedSourceMessage) }
            return .message(deniedMessage)
        }
        if errorType == timeoutType {
            return .message(timeoutMessage)
        }
        if error?.contains("This extension needs a web browser") == true {
            return .message(needsBrowserMessage)
        }
        if errorType == "sandboxUnavailable" {
            return .message(sandboxMessage)
        }
        return .message(error ?? String(localized: "The extension couldn’t complete this request."))
    }

    static let packageMismatchPrefix = "Package identity mismatch"

    private static func check(_ request: JavaBridgeRequest, baseURL: URL?) throws {
        Task.detached(priority: .utility) { await JavaExtensionConfigStore.shared.refreshIfStale() }
        let config = JavaExtensionConfigStore.shared.current
        if request.operation != "convert",
           config.blocksPackage(name: URL(fileURLWithPath: request.extensionPath).deletingPathExtension().lastPathComponent,
                                address: request.packageURL, sha256: request.packageSHA256) {
            throw SourceError.message(JavaExtensionConfig.blockedExtensionMessage)
        }
        if config.blocksSite(baseURL) { throw SourceError.message(JavaExtensionConfig.blockedSourceMessage) }
    }

    private static func prepared(_ request: JavaBridgeRequest, baseURL: URL?) async throws -> String {
        try check(request, baseURL: baseURL)
        var request = request
        request.userAgent = await UserAgentProvider.shared.getUserAgent()
        request.appName = OwnName.value
        if let baseURL {
            let sites = [baseURL] + (await checkedHosts.urls(for: baseURL.host() ?? ""))
            let cookies = sites.compactMap { site -> JavaBridgeRequest.Cookies? in
                guard let stored = HTTPCookieStorage.shared.cookies(for: site), !stored.isEmpty else { return nil }
                return .init(url: site.absoluteString, values: stored.map(setCookie))
            }
            if !cookies.isEmpty { request.cookies = cookies }
        }
        if request.operation != "convert" { request.blockedSites = JavaExtensionConfigStore.shared.current.blocklist.sites.sorted() }
        return String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
    }

    private static func send<Result: Decodable>(_ request: JavaBridgeRequest, baseURL: URL?) async throws -> JavaBridgeResponse<Result> {
        try check(request, baseURL: baseURL)
        #if DEBUG
        if let standIn { return try JSONDecoder().decode(JavaBridgeResponse<Result>.self, from: Data(standIn(request).utf8)) }
        #endif
        try Task.checkCancellation()
        guard isAvailable else { throw SourceError.message(unavailableMessage) }
        let json = try await prepared(request, baseURL: baseURL)
        try await gate.enter(urgency: urgency(of: request.operation))
        let text: String
        do {
            try Task.checkCancellation()
            text = try await withCheckedThrowingContinuation { continuation in
                executor.execute(json: json) { response, error in
                    if let response {
                        continuation.resume(returning: response)
                    } else {
                        continuation.resume(throwing: error ?? SourceError.message(String(localized: "The extension runtime didn’t respond.")))
                    }
                }
            }
        } catch {
            await gate.leave()
            throw error
        }
        await gate.leave()
        return try JSONDecoder().decode(JavaBridgeResponse<Result>.self, from: Data(text.utf8))
    }

    private static let gate = HonbakoExtensionGate()
    private static let checkedHosts = CheckedHosts()

    static func urgency(of operation: String) -> @Sendable () -> HonbakoSourceUrgency {
        let current = HonbakoSourceUrgency.current, shared = HonbakoSourceUrgency.shared
        let isPage = operation == "imageRequest"
        return {
            let urgency = max(current, shared?.urgency ?? current)
            return isPage && urgency == .foreground ? .reading : urgency
        }
    }

    private actor CheckedHosts {
        private var hosts: [String: [URL]] = [:]
        func urls(for source: String) -> [URL] { hosts[source] ?? [] }
        func add(_ url: URL, for source: String) {
            guard hosts[source]?.contains(where: { $0.host() == url.host() }) != true else { return }
            hosts[source, default: []].append(url)
        }
    }

    private static func setCookie(_ cookie: HTTPCookie) -> String {
        var parts = ["\(cookie.name)=\(cookie.value)", "Path=\(cookie.path)"]
        let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if !domain.isEmpty { parts.append("Domain=\(domain)") }
        if let expires = cookie.expiresDate { parts.append("Max-Age=\(max(0, Int(expires.timeIntervalSinceNow)))") }
        if cookie.isSecure { parts.append("Secure") }
        if cookie.isHTTPOnly { parts.append("HttpOnly") }
        return parts.joined(separator: "; ")
    }
}

struct JavaBridgeRequest: Encodable, Sendable {
    struct MangaReference: Encodable, Sendable {
        let url: String
        let title: String
        var memo: String?
    }

    struct ChapterReference: Encodable, Sendable {
        let url: String
        let name: String
        var number: Float?
        var uploadedAt: Int64?
        var scanlator: String?
        var memo: String?
    }

    struct PageReference: Encodable, Sendable {
        let index: Int
        let url: String
        let imageUrl: String?
    }

    struct Cookies: Encodable, Sendable {
        let url: String
        let values: [String]
    }

    let operation: String
    let extensionPath: String
    var sourceId: String?
    var query: String?
    var listingPage: Int?
    var manga: MangaReference?
    var details: Bool?
    var chapters: Bool?
    var chapter: ChapterReference?
    var page: PageReference?
    var apkPath: String?
    var outputPath: String?
    var userAgent: String?
    var appName: String?
    var cookies: [Cookies]?
    var packageSHA256: String?
    var blockedSites: [String]?
    var packageURL: URL?

    private enum CodingKeys: String, CodingKey {
        case operation, extensionPath, sourceId, query, page, manga, details, chapters, chapter, apkPath, outputPath, userAgent, appName, cookies
        case packageSHA256, blockedSites
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(operation, forKey: .operation)
        try container.encode(extensionPath, forKey: .extensionPath)
        try container.encodeIfPresent(sourceId, forKey: .sourceId)
        try container.encodeIfPresent(query, forKey: .query)
        if let page {
            try container.encode(page, forKey: .page)
        } else {
            try container.encodeIfPresent(listingPage, forKey: .page)
        }
        try container.encodeIfPresent(manga, forKey: .manga)
        try container.encodeIfPresent(details, forKey: .details)
        try container.encodeIfPresent(chapters, forKey: .chapters)
        try container.encodeIfPresent(chapter, forKey: .chapter)
        try container.encodeIfPresent(apkPath, forKey: .apkPath)
        try container.encodeIfPresent(outputPath, forKey: .outputPath)
        try container.encodeIfPresent(userAgent, forKey: .userAgent)
        try container.encodeIfPresent(appName, forKey: .appName)
        try container.encodeIfPresent(cookies, forKey: .cookies)
        try container.encodeIfPresent(packageSHA256, forKey: .packageSHA256)
        try container.encodeIfPresent(blockedSites, forKey: .blockedSites)
    }
}

struct JavaBridgeResponse<Result: Decodable>: Decodable {
    let ok: Bool
    let result: Result?
    let error: String?
    let errorType: String?
    let url: String?
}

enum JavaBridge {
    struct Discovery: Decodable, Sendable {
        let package: String
        let version: String
        let extensionLibrary: String
        let sources: [Source]
        let limits: String?
    }

    struct Conversion: Decodable, Sendable {
        let package: String
    }

    struct Source: Codable, Equatable, Sendable {
        let id: String
        let name: String
        let language: String
        let supportsLatest: Bool
        let baseUrl: String?
        let headers: [String: String]?
    }

    struct MangaList: Decodable, Sendable {
        let entries: [Manga]
        let hasNextPage: Bool
    }

    struct Manga: Decodable, Sendable {
        let url: String
        let title: String
        let cover: String?
        let author: String?
        let artist: String?
        let description: String?
        let status: Int?
        let genre: String?
        var memo: String?
    }

    struct MangaUpdate: Decodable, Sendable {
        let manga: Manga, chapters: [Chapter]
    }

    struct Chapter: Decodable, Sendable {
        let url: String
        let name: String
        let number: Float?
        let uploadedAt: Int64?
        let scanlator: String?
        var memo: String?
    }

    struct Pages: Decodable, Sendable {
        let pages: [Page]
    }

    struct Page: Decodable, Sendable {
        let index: Int
        let url: String?
        let imageUrl: String?
    }

    struct ImageRequest: Decodable, Sendable {
        let url: String
        let headers: [String: String]
    }
}
#endif
