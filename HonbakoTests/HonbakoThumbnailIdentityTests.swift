@testable import Honbako
import Foundation
import Nuke
import Testing
import UIKit

@MainActor
struct HonbakoThumbnailIdentityTests {
    @Test("A delayed spread uses placeholders for its requested pages instead of showing the previous spread")
    func loadingSpreadNeverShowsStaleArtwork() async throws {
        func image(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            }
        }
        let view = HonbakoSpreadThumbnailView(frame: CGRect(x: 0, y: 0, width: 140, height: 100))
        let red = image(.red), blue = image(.blue), green = image(.green), purple = image(.purple)
        view.configure(identity: "chapter", pages: [1, 2], reversed: false,
                       preservingCurrent: true, provider: { $0 == 1 ? red : blue })
        for _ in 0..<100 where view.displayedPages != [1, 2] { await Task.yield() }
        #expect(view.displayedPages == [1, 2])
        var secondLeaf: CheckedContinuation<UIImage?, Never>?
        view.configure(identity: "chapter", pages: [3, 4], reversed: false, preservingCurrent: true, provider: { page in
            if page == 3 { return green }
            return await withCheckedContinuation { secondLeaf = $0 }
        })
        view.layoutIfNeeded()
        let images = view.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIImageView }
        let placeholder = try #require(view.subviews.flatMap { $0.subviews }.first { $0.accessibilityIdentifier == "Honbako.Reader.PreviewPlaceholder.4" })
        for _ in 0..<100 where secondLeaf == nil || images.first?.image !== green { await Task.yield() }
        #expect(secondLeaf != nil)
        #expect(view.displayedPages.isEmpty)
        #expect(images.first?.image === green)
        #expect(images.last?.image == nil)
        #expect(!placeholder.isHidden, "The loading half must represent page 4, never old page 2")
        #expect(view.accessibilityValue == "Loading preview")
        secondLeaf?.resume(returning: purple)
        for _ in 0..<100 where view.displayedPages != [3, 4] { await Task.yield() }
        #expect(view.displayedPages == [3, 4])
        #expect(images.first?.image === green)
        #expect(images.last?.image === purple)
        #expect(placeholder.isHidden)
        var failed = false
        view.configure(identity: "chapter", pages: [5, 6], reversed: false, preservingCurrent: true,
                       provider: { $0 == 5 ? red : nil }, ready: { failed = !$0 })
        for _ in 0..<100 where !failed { await Task.yield() }
        #expect(failed)
        #expect(images.first?.image === red)
        #expect(images.last?.image == nil, "Failure must not leave a different page beneath the requested page number")
        #expect(view.displayedPages.isEmpty)
    }

    @Test("Going from page to page shows the next page's small print at once, then its own, and is never empty")
    func smallPrintStandsIn() async throws {
        func image(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            }
        }
        let view = HonbakoSpreadThumbnailView(frame: CGRect(x: 0, y: 0, width: 70, height: 100))
        let small = [1: image(.red), 2: image(.blue), 3: image(.green)]
        let first = image(.red), second = image(.blue)
        var sharp: CheckedContinuation<UIImage?, Never>?
        view.configure(identity: "chapter", pages: [1], reversed: false, standIn: { small[$0] }, provider: { _ in first })
        for _ in 0..<100 where view.displayedPages != [1] { await Task.yield() }
        let shown = try #require(view.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIImageView }.first)
        #expect(shown.image === first)

        view.configure(identity: "chapter", pages: [2], reversed: false, standIn: { small[$0] },
                       provider: { _ in await withCheckedContinuation { sharp = $0 } })
        #expect(shown.image === small[2] && shown.alpha == 1, "Page 2 is there in the same moment, small")
        let placeholder = try #require(view.subviews.flatMap { $0.subviews }
            .first { $0.accessibilityIdentifier == "Honbako.Reader.PreviewPlaceholder.2" })
        #expect(placeholder.isHidden)
        #expect(view.displayedPages.isEmpty, "Its own print is still on its way")
        for _ in 0..<100 where sharp == nil { await Task.yield() }
        sharp?.resume(returning: second)
        for _ in 0..<100 where view.displayedPages != [2] { await Task.yield() }
        #expect(shown.image === second && shown.alpha == 1)

        view.configure(identity: "chapter", pages: [3], reversed: false, standIn: { small[$0] }, provider: { _ in nil })
        for _ in 0..<100 where view.displayedPages != [3] { await Task.yield() }
        #expect(view.displayedPages == [3] && shown.image === small[3])

        view.configure(identity: "chapter", pages: [1], reversed: false, cached: { $0 == 1 ? first : nil },
                       standIn: { small[$0] }, provider: { _ in nil })
        #expect(view.displayedPages == [1] && shown.image === first)
    }

    @Test("A small print that turns up while a page waits for its own fills in, and never comes back over it")
    func lateSmallPrint() async throws {
        func image(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            }
        }
        let view = HonbakoSpreadThumbnailView(frame: CGRect(x: 0, y: 0, width: 70, height: 100))
        let small = image(.red), own = image(.orange), other = image(.blue)
        var sharp: CheckedContinuation<UIImage?, Never>?
        view.configure(identity: "chapter", pages: [4], reversed: false, standIn: { _ in nil },
                       provider: { _ in await withCheckedContinuation { sharp = $0 } })
        let shown = try #require(view.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIImageView }.first)
        #expect(shown.image == nil, "Nothing of page 4 is made yet")
        view.offerStandIn { $0 == 5 ? other : nil }
        #expect(shown.image == nil)
        view.offerStandIn { $0 == 4 ? small : nil }
        #expect(shown.image === small && shown.alpha == 1)
        for _ in 0..<100 where sharp == nil { await Task.yield() }
        sharp?.resume(returning: own)
        for _ in 0..<100 where view.displayedPages != [4] { await Task.yield() }
        #expect(shown.image === own)
        view.offerStandIn { _ in small }
        #expect(shown.image === own, "Its own print stays")
    }

    @Test("A delayed preview from an old chapter cannot replace the current chapter at the same page number")
    func obsoleteChapterPreview() async throws {
        func image(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
            }
        }
        let view = HonbakoSpreadThumbnailView(frame: CGRect(x: 0, y: 0, width: 70, height: 100))
        var old: CheckedContinuation<UIImage?, Never>?
        view.configure(identity: "old", pages: [1], reversed: false, preservingCurrent: true,
                       provider: { _ in await withCheckedContinuation { old = $0 } })
        for _ in 0..<100 where old == nil { await Task.yield() }
        let blue = image(.blue)
        view.configure(identity: "new", pages: [1], reversed: false, preservingCurrent: true, provider: { _ in blue })
        #expect(view.displayedPages.isEmpty)
        for _ in 0..<100 where view.displayedPages != [1] { await Task.yield() }
        let views = view.subviews.flatMap { $0.subviews }.compactMap { $0 as? UIImageView }
        #expect(views.first?.image === blue)
        old?.resume(returning: image(.red))
        for _ in 0..<10 { await Task.yield() }
        #expect(views.first?.image === blue)
    }

    @Test("Pages with the source's default zero index still keep distinct preview images")
    func distinctCanonicalPreviews() async throws {
        func image(_ color: UIColor) -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 80, height: 120)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 120))
            }
        }
        let first = ChapterPage(sourceId: "source", chapterId: "chapter", image: image(.red))
        let second = ChapterPage(sourceId: "source", chapterId: "chapter", image: image(.blue))
        #expect(first.index == second.index)
        let loader = HonbakoPageThumbnailLoader(mangaKey: "book")
        let a = try #require(await loader.image(for: first, position: 1, source: nil))
        let b = try #require(await loader.image(for: second, position: 2, source: nil))
        #expect(a.pngData() != b.pngData(), "A chapter's pages must never share one cached thumbnail")
        let again = try #require(await loader.image(for: first, position: 1, source: nil))
        #expect(a.pngData() == again.pngData())
        let shifted = try #require(await loader.image(for: first, position: 2, source: nil))
        #expect(shifted.pngData() == a.pngData(),
                "Inserting a split leaf must not reuse the different artwork previously cached at this display position")
    }

    @Test("The filmstrip and the reader share a page's download, and never one book's preview with another")
    func sharedDownload() async throws {
        func png(_ color: UIColor) throws -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return try #require(UIGraphicsImageRenderer(size: CGSize(width: 480, height: 720), format: format).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 480, height: 720))
            }.pngData())
        }
        let disk = PreviewDataCache(), network = PreviewDataLoader(payload: try png(.red))
        var configuration = ImagePipeline.Configuration()
        configuration.dataLoader = network
        configuration.dataCache = disk
        configuration.imageCache = ImageCache()
        configuration.dataCachePolicy = .storeOriginalData
        let pipeline = ImagePipeline(configuration: configuration)
        defer { pipeline.invalidate() }
        let read = try #require(URL(string: "https://owned-preview-fixture.invalid/read.png"))
        let unread = try #require(URL(string: "https://owned-preview-fixture.invalid/unread.png"))
        func page(_ url: URL) -> ChapterPage { .init(sourceId: "source", chapterId: "chapter", index: 1, imageURL: url.absoluteString) }
        func preview(_ url: URL, book: String, forHover: Bool = false) async throws -> UIImage {
            let loader = HonbakoPageThumbnailLoader(mangaKey: book, pipeline: pipeline)
            return try #require(await loader.image(for: page(url), position: 1, source: nil, forHover: forHover))
        }

        _ = try await pipeline.image(for: PageContentLoader.request(for: read, source: nil))
        #expect(network.requests == [read])
        let red = try await preview(read, book: "one")
        #expect(red.cgImage?.width == 240 && red.cgImage?.height == 360)
        #expect(try await preview(read, book: "one", forHover: true).cgImage?.width == 480)
        #expect(network.requests == [read])
        _ = try await preview(unread, book: "one")
        _ = try await pipeline.image(for: PageContentLoader.request(for: unread, source: nil))
        #expect(network.requests == [read, unread])

        disk.storeData(try png(.blue), for: read.absoluteString)
        #expect(try await preview(read, book: "one").pngData() == red.pngData())
        #expect(try await preview(read, book: "two").pngData() != red.pngData())
        #expect(network.requests == [read, unread])
    }
}

private final class PreviewDataCache: DataCaching, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    func cachedData(for key: String) -> Data? { lock.withLock { values[key] } }
    func containsData(for key: String) -> Bool { lock.withLock { values[key] != nil } }
    func storeData(_ data: Data, for key: String) { lock.withLock { values[key] = data } }
    func removeData(for key: String) { _ = lock.withLock { values.removeValue(forKey: key) } }
    func removeAll() { lock.withLock { values.removeAll() } }
}

private final class PreviewDataLoader: DataLoading, @unchecked Sendable {
    private struct Loaded: Cancellable { func cancel() {} }
    private let lock = NSLock()
    private let payload: Data
    private var asked: [URL] = []
    var requests: [URL] { lock.withLock { asked } }

    init(payload: Data) { self.payload = payload }

    func loadData(with request: URLRequest, didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
                  completion: @escaping @Sendable (Error?) -> Void) -> any Cancellable {
        guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            completion(URLError(.badURL))
            return Loaded()
        }
        lock.withLock { asked.append(url) }
        didReceiveData(payload, response)
        completion(nil)
        return Loaded()
    }
}
