#if HONBAKO_APP
import Foundation
import Nuke

struct JavaExtensionPicture: Sendable {
    let request: JavaBridgeRequest
    let baseURL: URL?
    let urgency: @Sendable () -> HonbakoSourceUrgency
    let onAnswer: @Sendable (_ asSent: Bool) async -> Void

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
        work = Task {
            do {
                let made = try await JavaExtensionRuntime.picture(picture)
                try Task.checkCancellation()
                await picture.onAnswer(made.asSent)
                answer.give {
                    let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                        "Content-Type": made.mediaType, "Content-Length": String(made.data.count)
                    ])!
                    $0.client?.urlProtocol($0, didReceive: response, cacheStoragePolicy: .notAllowed)
                    $0.client?.urlProtocol($0, didLoad: made.data)
                    $0.client?.urlProtocolDidFinishLoading($0)
                }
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

        @objc private func run() {
            if loader.work != nil { body?(loader) }
            body = nil
        }
    }
}
#endif
