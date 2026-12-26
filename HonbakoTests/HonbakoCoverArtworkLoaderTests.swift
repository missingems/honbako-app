@testable import Honbako
import HonbakoKit
import Foundation
import Nuke
import Testing
import UIKit

@MainActor
struct HonbakoCoverArtworkLoaderTests {
    @Test("A source warms its covers as a bounded batch before returning")
    func boundedBatch() async {
        let state = WorkState()
        let loader = HonbakoCoverArtworkLoader(concurrency: 2) { _ in
            state.begin()
            try? await Task.sleep(for: .milliseconds(10))
            state.end()
        }
        await loader.prepare(books(7))
        #expect(state.count == 7)
        #expect(state.active == 0)
        #expect(state.maximum <= 2)
    }

    @Test("A noncooperative cover host cannot block publication beyond the batch deadline")
    func deadlineKeepsStablePlaceholder() async throws {
        let gate = Gate()
        let candidates = books(1)
        let loader = HonbakoCoverArtworkLoader(timeout: .milliseconds(30)) { _ in await gate.wait() }
        let completion = WorkState()
        let task = Task { await loader.prepare(candidates); completion.count += 1 }
        defer { task.cancel(); gate.release() }
        try await wait { gate.started }
        try await wait { completion.count == 1 }
        #expect(loader.usesPreparedPlaceholder(for: candidates[0]))
        gate.release()
        await task.value
    }

    @Test("Cancelling a query stops its wait and does not cache a failed-cover placeholder")
    func cancellationDoesNotPoisonRetry() async throws {
        let gate = Gate()
        let candidates = books(1)
        let loader = HonbakoCoverArtworkLoader(timeout: .seconds(5)) { _ in await gate.wait() }
        let completion = WorkState()
        let task = Task { await loader.prepare(candidates); completion.count += 1 }
        defer { task.cancel(); gate.release() }
        try await wait { gate.started }
        task.cancel()
        try await wait { completion.count == 1 }
        #expect(!loader.usesPreparedPlaceholder(for: candidates[0]))
        gate.release()
        await task.value
    }

    @Test("Whoever waits is let go as soon as their own books are done, whatever else is being warmed")
    func waitersLeaveWithTheirOwnBooks() async throws {
        let slow = Gate(), done = WorkState()
        let all = books(3)
        let loader = HonbakoCoverArtworkLoader(concurrency: 2, timeout: .seconds(20)) { book in
            if book.id == all[2].id { await slow.wait() }
        }
        let other = Task { await loader.prepare([all[2]]) }
        defer { other.cancel(); slow.release() }
        try await wait { slow.started }
        let mine = Task { await loader.prepare(Array(all.prefix(2))); done.count += 1 }
        try await wait { done.count == 1 }
        #expect(loader.usesPreparedPlaceholder(for: all[2]), "The other cover is still on its way")
        slow.release()
        await mine.value
        await other.value
    }

    @Test("A screen is held back only for covers on this device")
    func screensDoNotWaitForDownloads() async throws {
        let far = Gate(), near = Gate(), done = WorkState()
        let file = HonbakoBook(manga: .init(sourceKey: "cover-hold-\(UUID())", key: "file", title: "File", cover: "aidoku-image:///Covers/file.jpg"))
        let loader = HonbakoCoverArtworkLoader { await ($0.id == file.id ? near : far).wait() }
        let remote = Task { await loader.prepare(books(1), timeout: .seconds(20)); done.count += 1 }
        defer { remote.cancel(); far.release(); near.release() }
        try await wait { done.count == 1 }
        try await wait { far.started }

        let local = Task { await loader.prepare([file], timeout: .seconds(20)); done.count += 1 }
        defer { local.cancel() }
        try await wait { near.started }
        try await Task.sleep(for: .milliseconds(40))
        #expect(done.count == 1, "This one will be here in a moment")
        near.release()
        try await wait { done.count == 2 }
    }

    @Test("Covers ahead of the scroll load two at a time, nearest first")
    func aheadOfTheScroll() async throws {
        let state = WorkState()
        let coming = books(6)
        let loader = HonbakoCoverArtworkLoader { book in
            state.begin()
            state.seen.append(book.id)
            try? await Task.sleep(for: .milliseconds(5))
            state.end()
        }
        loader.prefetch(coming)
        try await wait { state.count == 6 && state.active == 0 }
        #expect(state.maximum == 2)
        #expect(state.seen == coming.map(\.id))
    }

    @Test("A cover no longer near is let go of, and its lane goes to the next")
    func lettingGoOfWhatIsNoLongerNear() async throws {
        let state = WorkState()
        let coming = books(5)
        let loader = HonbakoCoverArtworkLoader { book in
            state.seen.append(book.id)
            do { try await Task.sleep(for: .seconds(20)) } catch { state.cancelled.append(book.id) }
        }
        loader.prefetch(coming)
        try await wait { state.seen.count == 2 }
        loader.prefetch(Array(coming.dropFirst()))
        try await wait { state.cancelled == [coming[0].id] && state.seen.count == 3 }
        #expect(state.seen == coming.prefix(3).map(\.id), "The second went on undisturbed")
        loader.prefetch([])
        try await wait { Set(state.cancelled) == Set(coming.prefix(3).map(\.id)) }
        #expect(state.seen.count == 3)
    }

    @Test("The covers made ready ahead leave room for those on screen")
    func aheadIsBounded() async throws {
        let state = WorkState()
        let loader = HonbakoCoverArtworkLoader { _ in state.count += 1 }
        #expect((4...40).contains(loader.aheadLimit))
        loader.prefetch(books(90))
        try await wait { state.count == loader.aheadLimit }
        try await Task.sleep(for: .milliseconds(30))
        #expect(state.count == loader.aheadLimit)
    }

    @Test("A tile's own load joins the one ahead of the scroll")
    func oneDownloadForBoth() async throws {
        let downloads = CoverDownloads(payload: try png(), isHeld: true)
        var configuration = ImagePipeline.Configuration(dataLoader: downloads)
        configuration.imageCache = ImageCache()
        let loader = HonbakoCoverArtworkLoader(pipeline: ImagePipeline(configuration: configuration))
        let book = HonbakoBook(manga: .init(sourceKey: "cover-join-\(UUID())", key: "one", title: "One",
            cover: "https://covers.example.org/\(UUID()).png"))
        loader.prefetch([book])
        try await wait { downloads.addresses.count == 1 }
        let tile = Task { await loader.loadCover(for: book) }
        try await Task.sleep(for: .milliseconds(50))
        loader.prefetch([])
        try await Task.sleep(for: .milliseconds(50))
        downloads.letGo()
        #expect(await tile.value != nil)
        #expect(downloads.addresses.count == 1)
        #expect(loader.cachedCover(for: book) != nil)
    }

    @Test("Someone waiting for a cover hears of it when it is in memory")
    func arrivingCover() async throws {
        let downloads = CoverDownloads(payload: try png(), isHeld: true)
        var configuration = ImagePipeline.Configuration(dataLoader: downloads)
        configuration.imageCache = ImageCache()
        let loader = HonbakoCoverArtworkLoader(pipeline: ImagePipeline(configuration: configuration))
        let book = HonbakoBook(manga: .init(sourceKey: "cover-arrival-\(UUID())", key: "one", title: "One",
            cover: "https://covers.example.org/\(UUID()).png"))
        let patient = Task { await HonbakoCoverTintCache().tint(arrivingFor: book, loader: loader) }
        let impatient = Task { await loader.arrivingCover(for: book) }
        loader.prefetch([book])
        try await wait { downloads.addresses.count == 1 }
        impatient.cancel()
        #expect(await impatient.value == nil)
        downloads.letGo()
        let tint = try #require(await patient.value.tint)
        #expect(tint.green > tint.red && tint.green > tint.blue)
    }

    @Test("A resolved source outside the source list uses the same modified-image cache for warming and synchronous tile lookup")
    func resolvedSourceCacheIdentity() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoCoverCache-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appending(path: "cover.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
        try #require(image.pngData()).write(to: imageURL)
        let key = "unregistered-cover-source-\(UUID())"
        let runner = CoverRunner(imageURL: imageURL)
        var source: HonbakoKit.Source? = .init(key: key, name: "Fixture", version: 1,
            contentRating: .safe, provider: runner)
        weak var retainedSource = source
        let book = HonbakoBook(manga: .init(sourceKey: key, key: "manga", title: "Manga",
            cover: "https://example.com/needs-source-header.png"))
        let loader = HonbakoCoverArtworkLoader()
        #expect(SourceList.opened(key) == nil)
        let loaded = await loader.loadCover(for: book, source: source)
        try #require(loaded != nil)
        source = nil
        #expect(retainedSource != nil, "The cached source identity must not become a reusable dangling address")
        #expect(loader.cachedCover(for: book) === loaded)
        #expect(!loader.usesPreparedPlaceholder(for: book))
        #expect(await runner.count == 1)
        #expect(await loader.loadCover(for: book, source: retainedSource) === loaded)
        #expect(await runner.count == 1)
    }

    @Test("Decoded covers survive reader-cache eviction without another source request or decode")
    func coverSurvivesReaderCacheChurn() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoCoverRetention-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appending(path: "cover.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            UIColor.blue.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
        try #require(image.pngData()).write(to: imageURL)
        let key = "cover-retention-\(UUID())"
        let runner = CoverRunner(imageURL: imageURL)
        let source = HonbakoKit.Source(key: key, name: "Fixture", version: 1, contentRating: .safe, provider: runner)
        let book = HonbakoBook(manga: .init(sourceKey: key, key: "manga", title: "Manga",
            cover: "https://example.com/needs-source-header.png"))
        let loader = HonbakoCoverArtworkLoader()
        let loaded = try #require(await loader.loadCover(for: book, source: source))
        let request = try #require(await loader.coverRequest(for: book, source: source))
        ImagePipeline.shared.cache.removeCachedImage(for: request, caches: [.memory])
        #expect(ImagePipeline.shared.cache.cachedImage(for: request, caches: [.memory]) == nil)
        #expect(loader.cachedCover(for: book) === loaded)
        #expect(await loader.loadCover(for: book, source: source) === loaded)
        #expect(await runner.count == 1)

        let originalIdentity = loader.coverIdentity(for: book)
        NotificationCenter.default.post(name: .sourceLeft, object: key)
        try await wait { loader.coverIdentity(for: book) != originalIdentity }
        #expect(loader.cachedCover(for: book) == nil, "Removed sources must not keep serving their old decoded covers")
    }

    @Test("An iCloud-restored book can request public artwork before its source is installed")
    func publicCoverWithoutInstalledSource() async throws {
        let key = "restored-public-cover-\(UUID())"
        let url = try #require(URL(string: "https://covers.example.org/restored/original.jpg"))
        let book = HonbakoBook(manga: .init(sourceKey: key, key: "restored", title: "Restored book", cover: url.absoluteString), isInLibrary: true)
        let loader = HonbakoCoverArtworkLoader()
        #expect(SourceList.opened(key) == nil)
        let request = try #require(await loader.coverRequest(for: book))
        #expect(request.urlRequest?.url == url)
        #expect(request.urlRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.urlRequest?.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(!loader.isInFailureCooldown(for: book))
        let repeatRequest = try #require(await loader.coverRequest(for: book))
        #expect(ImagePipeline.shared.cache.makeImageCacheKey(for: request) == ImagePipeline.shared.cache.makeImageCacheKey(for: repeatRequest))
    }

    @Test("Missing-source artwork fallback never bypasses personal-server setup")
    func personalCoverStillRequiresSource() async throws {
        let loader = HonbakoCoverArtworkLoader()
        for value in ["http://192.168.1.4/cover.jpg", "https://192.168.1.4/cover.jpg", "https://localhost/cover.jpg",
                      "https://books.local/cover.jpg", "https://books.home.arpa/cover.jpg", "https://[::1]/cover.jpg",
                      "https://user:password@covers.example.com/cover.jpg", "https://covers.example.com:8443/cover.jpg",
                      "https://covers.example.com/cover.jpg?token=fixture", "https://covers.example.com/cover.jpg?apiKey=fixture",
                      "https://covers.example.com/cover.jpg?access_token=fixture"] {
            let url = try #require(URL(string: value))
            #expect(!HonbakoCoverArtworkLoader.permitsUnconfiguredSourceCover(url))
            let book = HonbakoBook(manga: .init(sourceKey: "restored-personal-\(UUID())", key: "book", title: "Personal book", cover: value))
            #expect(await loader.coverRequest(for: book) == nil)
        }
        #expect(HonbakoCoverArtworkLoader.permitsUnconfiguredSourceCover(try #require(URL(string: "https://cdn.example.com/cover.jpg?size=large"))))
    }

    private func png() throws -> Data {
        try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }.pngData())
    }

    private func books(_ count: Int) -> [HonbakoBook] {
        (0..<count).map { HonbakoBook(manga: .init(sourceKey: "cover-batch-\(UUID())", key: String($0),
            title: "Manga \($0)", cover: "https://example.com/\($0).jpg")) }
    }

    private func wait(_ predicate: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !predicate(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(predicate())
    }

    @MainActor private final class WorkState {
        var count = 0
        var active = 0
        var maximum = 0
        var seen: [MangaIdentifier] = []
        var cancelled: [MangaIdentifier] = []
        func begin() { count += 1; active += 1; maximum = max(maximum, active) }
        func end() { active -= 1 }
    }

    @MainActor private final class Gate {
        var started = false
        private var continuation: CheckedContinuation<Void, Never>?
        private var released = false
        func wait() async {
            started = true
            if released { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func release() { released = true; continuation?.resume(); continuation = nil }
    }

    private actor CoverRunner: HonbakoKit.SourceProvider {
        let imageURL: URL
        var count = 0
        init(imageURL: URL) { self.imageURL = imageURL }
        func pictureRequest(url: String, context: HonbakoKit.PageContext?) async throws -> URLRequest {
            count += 1
            var request = URLRequest(url: imageURL)
            request.setValue("Honbako-Fixture", forHTTPHeaderField: "User-Agent")
            request.setValue("Required", forHTTPHeaderField: "X-Source-Fixture")
            return request
        }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            .init(entries: [], hasNextPage: false)
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }
}
