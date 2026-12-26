#if HONBAKO_APP
import Foundation
import ImageIO
import Nuke

struct JavaExtensionPicture: Sendable {
    let request: JavaBridgeRequest
    let baseURL: URL?
    let urgency: @Sendable () -> HonbakoSourceUrgency
    var triesSiteFirst = false
    let onAnswer: @Sendable (JavaExtensionPictureRoutes.Outcome) async -> Void

    static func note(on address: String) -> String? {
        guard let mark = address.firstIndex(of: "#") else { return nil }
        let note = address[address.index(after: mark)...]
        return note.isEmpty ? nil : String(note)
    }

    private final class Box: NSObject {
        let picture: JavaExtensionPicture
        init(_ picture: JavaExtensionPicture) { self.picture = picture }
    }
    private static let key = "Honbako.Extension.Picture"

    func urlRequest(for address: String) -> URLRequest? {
        guard let url = URL(string: address) else { return nil }
        let request = NSMutableURLRequest(url: url)
        request.timeoutInterval = 300
        URLProtocol.setProperty(Box(self), forKey: Self.key, in: request)
        return request as URLRequest
    }

    static func of(_ request: URLRequest) -> Self? {
        (URLProtocol.property(forKey: key, in: request) as? Box)?.picture
    }

    func carried(by request: URLRequest) -> URLRequest {
        guard let request = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { return request }
        request.timeoutInterval = 300
        URLProtocol.setProperty(Box(self), forKey: Self.key, in: request)
        return request as URLRequest
    }

    static func plain(_ request: URLRequest) -> URLRequest {
        guard let request = (request as NSURLRequest).mutableCopy() as? NSMutableURLRequest else { return request }
        URLProtocol.removeProperty(forKey: key, in: request)
        request.timeoutInterval = 60
        return request as URLRequest
    }

    enum SiteAnswer {
        case picture(Data, HTTPURLResponse)
        case other(Data, HTTPURLResponse)
        case busy(Data, HTTPURLResponse)
        case failed(any Error)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: Redirects.Unsigned(), delegateQueue: nil)
    }()

    #if DEBUG
    nonisolated(unsafe) static var sessionStandIn: URLSession?
    #endif

    static func ask(_ request: URLRequest) async -> SiteAnswer {
        var session = session
        #if DEBUG
        session = sessionStandIn ?? session
        #endif
        do {
            let (data, response) = try await session.data(for: plain(request))
            guard let response = response as? HTTPURLResponse else { return .failed(URLError(.badServerResponse)) }
            if response.statusCode == 429 || response.statusCode / 100 == 5 { return .busy(data, response) }
            return (200..<300).contains(response.statusCode) && isPicture(data) ? .picture(data, response) : .other(data, response)
        } catch { return .failed(error) }
    }

    static func isPicture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let traits = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = traits[kCGImagePropertyPixelWidth] as? Int, let height = traits[kCGImagePropertyPixelHeight] as? Int else { return false }
        return width > 1 || height > 1
    }

    static func isWorthAsking(after error: any Error) -> Bool {
        guard !Task.isCancelled else { return false }
        return ![.cancelled, .notConnectedToInternet, .networkConnectionLost, .timedOut, .dataNotAllowed].contains((error as? URLError)?.code)
    }

    static let since: Date = {
        let key = "Honbako.Extension.PicturesSince"
        if let date = UserDefaults.standard.object(forKey: key) as? Date { return date }
        let now = Date()
        UserDefaults.standard.set(now, forKey: key)
        return now
    }()

    static func forgetIfKeptBefore(_ address: String) {
        let pipeline = ImagePipeline.shared
        guard let url = URL(string: address), let kept = pipeline.configuration.dataCache as? DataCache,
              let file = kept.url(for: pipeline.cache.makeDataCacheKey(for: ImageRequest(url: url))),
              let made = (try? file.resourceValues(forKeys: [.creationDateKey]))?.creationDate, made < since else { return }
        pipeline.cache.removeCachedData(for: ImageRequest(url: url))
    }
}

struct JavaExtensionPictureHabits {
    static let enough = 6
    private var asSent: [String: Int] = [:]

    static func kind(of address: String) -> String {
        let parts = (JavaExtensionPicture.note(on: address) ?? "").split(separator: "&").prefix(8).map { part -> String in
            let pair = part.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { return part.contains("=") ? String(part) : part.count <= 5 ? String(part) : "" }
            return pair[1].count <= 5 && Int(pair[1]).map({ $0 > 1 }) != true ? String(part) : String(pair[0])
        }
        return (JavaExtensionRunner.imageHost(address) ?? "") + "#" + parts.joined(separator: "&")
    }

    func goesThroughExtension(_ address: String) -> Bool { asSent[Self.kind(of: address), default: 0] < Self.enough }

    mutating func note(_ address: String, asSent same: Bool) {
        let kind = Self.kind(of: address)
        if !same { asSent[kind] = .min } else if let count = asSent[kind] { if count >= 0 { asSent[kind] = count + 1 } } else { asSent[kind] = 1 }
    }
}

struct JavaExtensionPictureRoutes {
    enum Route { case unproven, site, `extension` }
    enum Outcome { case site, `extension`, nowhere }

    static let enough = 3
    static let refusals = 2
    static let hopeless = 6
    static let pause: TimeInterval = 60
    private var counts: [String: (site: Int, extension: Int, nowhere: Set<String>, last: Date)] = [:]

    subscript(host: String) -> Route { self[host, .now] }
    subscript(host: String, now: Date) -> Route {
        guard let count = counts[host] else { return .unproven }
        if count.extension >= Self.refusals { return .extension }
        return count.site >= Self.enough || (count.nowhere.count >= Self.hopeless && now.timeIntervalSince(count.last) < Self.pause) ? .site : .unproven
    }

    mutating func note(_ host: String, _ outcome: Outcome, of address: String = UUID().uuidString) {
        var count = counts[host] ?? (0, 0, [], .now)
        switch outcome {
        case .site: count.site += 1; count.nowhere = []
        case .extension: count.extension += 1; count.nowhere = []
        case .nowhere: count.nowhere.insert(address)
        }
        count.last = .now
        counts[host] = count
    }
}

final class JavaExtensionPictureProtocol: URLProtocol, @unchecked Sendable {
    private var work: Task<Void, Never>?

    static func register(in configuration: URLSessionConfiguration) {
        configuration.protocolClasses = [Self.self] + (configuration.protocolClasses ?? [])
    }

    override class func canInit(with request: URLRequest) -> Bool { JavaExtensionPicture.of(request) != nil }
    override class func canInit(with task: URLSessionTask) -> Bool { task.currentRequest.map(canInit(with:)) ?? false }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override class func requestIsCacheEquivalent(_ one: URLRequest, to other: URLRequest) -> Bool { false }

    override func startLoading() {
        guard let picture = JavaExtensionPicture.of(request), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let answer = Answer(loader: self, thread: .current, mode: RunLoop.current.currentMode ?? .default)
        let asked = request
        work = Task {
            do {
                if picture.triesSiteFirst {
                    let site = await JavaExtensionPicture.ask(asked)
                    try Task.checkCancellation()
                    switch site {
                    case .picture(let data, let response):
                        await picture.onAnswer(.site)
                        answer.give(data, as: response)
                        return
                    case .busy(let data, let response):
                        answer.give(data, as: response)
                        return
                    case .failed(let error) where !JavaExtensionPicture.isWorthAsking(after: error):
                        throw error
                    case .other, .failed:
                        let made = try? await JavaExtensionRuntime.picture(picture)
                        try Task.checkCancellation()
                        if let made, JavaExtensionPicture.isPicture(made.data) {
                            await picture.onAnswer(.extension)
                            answer.give(made, at: url)
                            return
                        }
                        await picture.onAnswer(.nowhere)
                        if case .other(let data, let response) = site {
                            answer.give(data, as: response)
                        } else if case .failed(let error) = site {
                            throw error
                        }
                        return
                    }
                }
                let made = try await JavaExtensionRuntime.picture(picture)
                try Task.checkCancellation()
                await picture.onAnswer(made.asSent ? .site : .extension)
                answer.give(made, at: url)
            } catch {
                guard !Task.isCancelled else { return }
                answer.give { $0.client?.urlProtocol($0, didFailWithError: error) }
            }
        }
    }

    override func stopLoading() {
        work?.cancel()
        work = nil
    }

    private final class Answer: NSObject, @unchecked Sendable {
        private let loader: JavaExtensionPictureProtocol
        private let thread: Thread
        private let mode: RunLoop.Mode
        private var body: ((JavaExtensionPictureProtocol) -> Void)?

        init(loader: JavaExtensionPictureProtocol, thread: Thread, mode: RunLoop.Mode) {
            self.loader = loader
            self.thread = thread
            self.mode = mode
        }

        func give(_ body: @escaping (JavaExtensionPictureProtocol) -> Void) {
            self.body = body
            perform(#selector(run), on: thread, with: nil, waitUntilDone: false, modes: [mode.rawValue])
        }

        func give(_ data: Data, as response: HTTPURLResponse) {
            give {
                $0.client?.urlProtocol($0, didReceive: response, cacheStoragePolicy: .notAllowed)
                $0.client?.urlProtocol($0, didLoad: data)
                $0.client?.urlProtocolDidFinishLoading($0)
            }
        }

        func give(_ made: JavaExtensionRuntime.Picture, at url: URL) {
            give(made.data, as: HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": made.mediaType, "Content-Length": String(made.data.count)
            ])!)
        }

        @objc private func run() {
            if loader.work != nil { body?(loader) }
            body = nil
        }
    }
}
#endif
