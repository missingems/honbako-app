@testable import Honbako
import Foundation
import HonbakoKit
import Nuke
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPassingFailureTests {
    private final class Site: DataLoading, @unchecked Sendable {
        private let lock = NSLock()
        private var answers: [Result<Data, any Error>]
        private(set) var requests: [URLRequest] = []
        init(_ answers: [Result<Data, any Error>]) { self.answers = answers }

        func loadData(with request: URLRequest, didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
                      completion: @escaping @Sendable ((any Error)?) -> Void) -> any Cancellable {
            let answer = lock.withLock { requests.append(request); return answers.count > 1 ? answers.removeFirst() : answers[0] }
            switch answer {
            case .success(let data):
                didReceiveData(data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                completion(nil)
            case .failure(let error): completion(error)
            }
            return Nothing()
        }
        private struct Nothing: Cancellable { func cancel() {} }
    }

    private actor Shop: SourceProvider {
        private var troubles: [any Error]
        private(set) var asked = 0
        init(_ troubles: [any Error]) { self.troubles = troubles }
        func searchBooks(query: String?, page: Int, filters: [FilterValue]) async throws -> BookBatch { .init(entries: [], hasNextPage: false) }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
        func pictureRequest(url: String, context: PageContext?) async throws -> URLRequest {
            asked += 1
            if !troubles.isEmpty { throw troubles.removeFirst() }
            var request = URLRequest(url: URL(string: url)!)
            request.setValue("https://shop.example/", forHTTPHeaderField: "Referer")
            return request
        }
    }

    private static var print: Data {
        UIGraphicsImageRenderer(size: .init(width: 6, height: 9)).pngData { UIColor.red.setFill(); $0.fill(.init(x: 0, y: 0, width: 6, height: 9)) }
    }

    private func load(_ site: Site, shop: Shop? = nil, pauses: [Duration] = [.zero, .zero]) async -> PageContentLoader.Found {
        var configuration = ImagePipeline.Configuration(dataLoader: site)
        configuration.imageCache = nil
        configuration.dataCache = nil
        let loader = PageContentLoader(store: ReaderTemporaryPageStore(), pipeline: ImagePipeline(configuration: configuration))
        let page = ChapterPage(sourceId: "shop", chapterId: "1", index: 0, imageURL: "https://shop.example/\(UUID()).png")
        let source = shop.map { HonbakoKit.Source(key: "shop", name: "Shop", version: 1, contentRating: .safe, provider: $0) }
        return await PageContentLoader.$pauses.withValue(pauses) { await loader.content(of: page, in: .init()) { source } }
    }

    private func came(_ found: PageContentLoader.Found) -> Bool { if case .picture = found { true } else { false } }
    private func isMissing(_ found: PageContentLoader.Found) -> Bool { if case .nothing = found { true } else { false } }

    @Test("A page a site turned away once comes by itself", arguments: [403, 429, 503])
    func passes(status: Int) async {
        let site = Site([.failure(DataLoader.Error.statusCodeUnacceptable(status)), .success(Self.print)])
        #expect(came(await load(site)))
        #expect(site.requests.count == 2)
    }

    @Test("A site's own page in the place of a picture is asked for again")
    func notAPicture() async {
        let site = Site([.success(Data("<html>Busy</html>".utf8)), .success(Self.print)])
        #expect(came(await load(site)))
    }

    @Test("What won't pass is told at once", arguments: [
        DataLoader.Error.statusCodeUnacceptable(404) as any Error, URLError(.notConnectedToInternet), URLError(.timedOut)
    ])
    func stays(error: any Error) async {
        let site = Site([.failure(error)])
        #expect(isMissing(await load(site)))
        #expect(site.requests.count == 1)
    }

    @Test("A page that keeps failing is given up on")
    func givesUp() async {
        let site = Site([.failure(DataLoader.Error.statusCodeUnacceptable(403))])
        #expect(isMissing(await load(site)))
        #expect(site.requests.count == 3)
    }

    @Test("A site is never asked for a page its source couldn't prepare", arguments: [
        CancellationError() as any Error, SourceError.message("java.io.IOException: closed"), URLError(.networkConnectionLost)
    ])
    func unprepared(error: any Error) async {
        let site = Site([.success(Self.print)]), shop = Shop([error])
        #expect(came(await load(site, shop: shop)))
        #expect(site.requests.map { $0.value(forHTTPHeaderField: "Referer") } == ["https://shop.example/"])
        #expect(await shop.asked == 2)
    }

    @Test("A page let go while it waits to ask again says nothing of a failure")
    func letGo() async {
        let site = Site([.failure(DataLoader.Error.statusCodeUnacceptable(503))])
        let load = Task { await load(site, pauses: [.seconds(30)]) }
        while site.requests.isEmpty { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(50))
        load.cancel()
        guard case .letGo = await load.value else { Issue.record("It said something"); return }
        #expect(site.requests.count == 1)
    }

    #if HONBAKO_JAVA_EXTENSIONS
    @Test("What an extension met on its way is told from what it may not do")
    func java() {
        func passes(_ words: String) -> Bool {
            let error = NSError(domain: HBJavaExtensionExecutorErrorDomain, code: HBJavaExtensionExecutorError.javaException.rawValue,
                                userInfo: [NSLocalizedDescriptionKey: "Loading the image: " + words])
            return HonbakoPassingFailure.isLikely(ImagePipeline.Error.dataLoadingFailed(error: error))
        }
        #expect(passes("java.net.SocketException: Connection reset"))
        #expect(passes("java.io.IOException: Image response failed: 503"))
        #expect(!passes("java.io.IOException: Image response failed: 404"))
        #expect(!passes("java.io.IOException: HonbakoCloudflareChallenge:https://i.example/1.jpg"))
        #expect(!passes("com.missingems.honbako.runtime.ExtensionSandbox$Denied: network"))
        #expect(!HonbakoPassingFailure.isLikely(SourceError.message(JavaExtensionRuntime.cloudflareMessage)))
    }

    @Test("A page asked for three times counts once against its site")
    func countsOnce() {
        var routes = JavaExtensionPictureRoutes()
        for page in 0..<JavaExtensionPictureRoutes.hopeless - 1 { for _ in 0..<3 { routes.note("a.example", .nowhere, of: "\(page)") } }
        #expect(routes["a.example"] == .unproven)
        routes.note("a.example", .nowhere, of: "last")
        #expect(routes["a.example"] == .site)
    }
    #endif
}
