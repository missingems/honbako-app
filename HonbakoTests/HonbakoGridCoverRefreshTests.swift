@testable import Honbako
import HonbakoKit
import Nuke
import os
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoGridCoverRefreshTests {
    @Test("A metadata refresh keeps the visible print after cache eviction, while a new cover URL updates only its book")
    func metadataPreservesTheVisibleCover() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoGridCoverRefresh-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let firstURL = directory.appending(path: "first.png")
        let secondURL = directory.appending(path: "second.png")
        for (url, color) in [(firstURL, UIColor.blue), (secondURL, UIColor.red)] {
            let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
            }
            try #require(image.pngData()).write(to: url)
        }
        let sourceKey = "grid-cover-refresh-\(UUID())"
        var manga = HonbakoKit.Manga(sourceKey: sourceKey, key: "first", title: "Original title", cover: firstURL.absoluteString)
        let original = HonbakoBook(manga: manga, isInLibrary: true)
        let loader = HonbakoCoverArtworkLoader()
        let loaded = try #require(await loader.loadCover(for: original))
        let request = try #require(await loader.coverRequest(for: original))
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: loader)
        tile.configure(book: original)
        #expect(tile.image === loaded)

        loader.releaseDecodedCoversForMemoryPressure()
        ImagePipeline.shared.cache.removeCachedImage(for: request, caches: [.memory])
        #expect(loader.cachedCover(for: original) == nil)
        manga.title = "Renamed title"
        let refreshed = HonbakoBook(manga: manga, chapterLabel: "Chapter 2", pageLabel: "Page 6", progress: 0.5, isInLibrary: true)
        tile.configure(book: refreshed)
        tile.layoutIfNeeded()
        #expect(tile.image === loaded, "Renaming or updating progress cannot replace an existing print with a placeholder")
        #expect(tile.coverArtwork === loaded)

        let other = HonbakoBook(manga: .init(sourceKey: sourceKey, key: "second", title: "Other book", cover: firstURL.absoluteString))
        let otherCover = try #require(await loader.loadCover(for: other))
        manga.cover = secondURL.absoluteString
        let revised = HonbakoBook(manga: manga, isInLibrary: true)
        let revisedCover = try #require(await loader.loadCover(for: revised))
        tile.configure(book: revised)
        #expect(tile.image === revisedCover)
        #expect(tile.image !== loaded)
        #expect(loader.cachedCover(for: other) === otherCover, "Changing one cover must not invalidate its neighbours")
    }

    @Test("Restoring a source retries its waiting cover and retains every unrelated decoded image")
    func sourceRestorationRetriesOnlyMissingArtwork() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoRestoredSourceCover-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appending(path: "cover.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
        try #require(image.pngData()).write(to: imageURL)
        let loader = HonbakoCoverArtworkLoader()
        let unrelated = HonbakoBook(manga: .init(sourceKey: "retained-neighbour-\(UUID())", key: "other", title: "Other", cover: imageURL.absoluteString))
        let retained = try #require(await loader.loadCover(for: unrelated))
        let key = "restored-private-source-\(UUID())"
        let book = HonbakoBook(manga: .init(sourceKey: key, key: "restored", title: "Restored book", cover: "http://192.168.1.4/cover.jpg"), isInLibrary: true)
        #expect(await loader.coverRequest(for: book) == nil)
        loader.recordVisibleFailure(for: book)
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: loader)
        tile.configure(book: book)
        tile.layoutIfNeeded()
        let placeholder = tile.image
        let runner = RestoredCoverRunner(imageURL: imageURL)
        let source = HonbakoKit.Source(key: key, name: "Restored server", version: 1, contentRating: .safe, provider: runner)
        SourceList.open.withLock { [key] in $0[key] = source }
        defer {
            SourceList.open.withLock { [key] in $0[key] = nil }
        }
        NotificationCenter.default.post(name: .sourceArrived, object: key)
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while loader.cachedCover(for: book) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let restoredCover = try #require(loader.cachedCover(for: book))
        #expect(tile.image === restoredCover)
        #expect(tile.image !== placeholder)
        #expect(await runner.count == 1, "Only the restored source builds its authenticated image request")
        #expect(loader.cachedCover(for: unrelated) === retained, "Restoring a source must not invalidate unrelated artwork")
        #expect(!loader.isInFailureCooldown(for: book))
        NotificationCenter.default.post(name: .sourceArrived, object: key)
        try await Task.sleep(for: .milliseconds(20))
        #expect(tile.image === restoredCover)
        #expect(await runner.count == 1, "Repeated source publication must not reload an already displayed cover")
    }

    @Test("Generated placeholder text can update without treating metadata as a new cover image")
    func placeholderReflectsTheEditedTitle() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        var manga = HonbakoKit.Manga(sourceKey: "grid-placeholder-refresh", key: "first", title: "First title \(UUID())")
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: HonbakoCoverArtworkLoader())
        window.addSubview(tile)
        tile.configure(book: HonbakoBook(manga: manga))
        tile.layoutIfNeeded()
        try await wait { tile.image != nil }
        let first = try #require(tile.image)
        manga.title = "Second title \(UUID())"
        tile.configure(book: HonbakoBook(manga: manga))
        tile.layoutIfNeeded()
        #expect(tile.image === first, "The old title stays until the new one is printed")
        try await wait { tile.image !== first }
        #expect(tile.image?.size == tile.bounds.size)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    @Test("A source loading again, or a new address, never turns a cover back into a title page")
    func reloadedSourceKeepsTheCover() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoReloadedSource-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = directory.appending(path: "cover.png")
        try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }.pngData()).write(to: imageURL)
        let loader = HonbakoCoverArtworkLoader()
        let key = "reloaded-source-\(UUID())"
        func source() -> HonbakoKit.Source {
            .init(key: key, name: "Server", version: 1, contentRating: .safe, provider: RestoredCoverRunner(imageURL: imageURL))
        }
        var manga = HonbakoKit.Manga(sourceKey: key, key: "book", title: "Book", cover: "http://192.168.1.4/cover.jpg")
        let book = HonbakoBook(manga: manga, isInLibrary: true)
        let cover = try #require(await loader.loadCover(for: book, source: source()))
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: loader)
        tile.configure(book: book)
        #expect(tile.image === cover)
        #expect(await loader.coverRequest(for: book, source: source()) != nil)
        tile.configure(book: book)
        #expect(tile.image === cover && loader.cachedCover(for: book) === cover, "The same source, loaded again, has the same covers")
        manga.cover = "http://192.168.1.4/another.jpg"
        tile.configure(book: HonbakoBook(manga: manga, isInLibrary: true))
        #expect(tile.image === cover, "The cover there is stays until the new one is here")
    }

    @Test("A cover stays however often its source changes before the new one is here")
    func coverOutlastsSeveralChanges() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.isHidden = false
        defer { window.isHidden = true }
        let imageURL = FileManager.default.temporaryDirectory.appending(path: "outlasts-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: imageURL) }
        try #require(artwork(.green).pngData()).write(to: imageURL)
        let loader = HonbakoCoverArtworkLoader()
        let key = "outlasting-source-\(UUID())"
        let source = HonbakoKit.Source(key: key, name: "Server", version: 1, contentRating: .safe,
                                       provider: RestoredCoverRunner(imageURL: imageURL))
        let book = HonbakoBook(manga: .init(sourceKey: key, key: "book", title: "Book", cover: "http://192.168.1.4/cover.jpg"), isInLibrary: true)
        let cover = try #require(await loader.loadCover(for: book, source: source))
        let tile = HonbakoGridBookView(frame: CGRect(x: 20, y: 60, width: 136, height: 200), artworkLoader: loader)
        window.addSubview(tile)
        tile.configure(book: book)
        #expect(tile.image === cover)
        for _ in 0..<2 {
            let identity = loader.coverIdentity(for: book)
            NotificationCenter.default.post(name: .sourceLeft, object: key)
            try await wait { loader.coverIdentity(for: book) != identity }
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(!tile.hasLoadedCover && !tile.wantsPrint)
        try await Task.sleep(for: .milliseconds(300))
        #expect(tile.image === cover, "For a server at home no other one may ever come")
    }

    @Test("A series read on into another volume wears that one once its book is back, with nothing more said by the shelf")
    func anotherVolumeAfterTheReturn() async throws {
        let imageURL = FileManager.default.temporaryDirectory.appending(path: "volumes-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: imageURL) }
        try #require(artwork(.gray).pngData()).write(to: imageURL)
        let loader = HonbakoCoverArtworkLoader()
        let id = UUID().uuidString
        func series(wearing volume: Float, cover: String? = nil) -> HonbakoBook {
            HonbakoBook(manga: .init(sourceKey: FilesSource.key, key: id, title: "Series", cover: cover ?? imageURL.absoluteString),
                        isInLibrary: true, volumeCount: 6, lastReadChapter: .init(key: "volume-\(volume)", volumeNumber: volume))
        }
        let third = series(wearing: 3), fourth = series(wearing: 4)
        let covers = [artwork(.green), artwork(.red)]
        for (book, cover) in zip([third, fourth], covers) {
            loader.retainVisibleCover(cover, for: book, request: try #require(await loader.coverRequest(for: book)))
        }
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: loader)
        tile.configure(book: third)
        #expect(tile.image === covers[0])

        tile.beginBookTransition()
        tile.configure(book: fourth)
        #expect(tile.image === covers[0], "The book in the air is the one that was lifted")
        tile.endBookTransition()
        #expect(tile.image === covers[1])

        tile.beginBookTransition()
        tile.configure(book: series(wearing: 4, cover: imageURL.absoluteString + "?new"))
        tile.endBookTransition()
        #expect(tile.image === covers[1])

        tile.beginBookTransition()
        tile.configure(book: third)
        tile.configure(book: fourth)
        tile.endBookTransition()
        #expect(tile.image === covers[1])
    }

    private func artwork(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
            color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
        }
    }

    @Test("A cover that failed comes once the connection is back, and another version of a source brings its own, with no redraw")
    func tilesHearWhatNoRedrawTellsThem() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoAskedAgain-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        func write(_ color: UIColor, to name: String) throws -> URL {
            let url = directory.appending(path: name)
            try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 30)).image { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
            }.pngData()).write(to: url)
            return url
        }
        let loader = HonbakoCoverArtworkLoader()
        let key = "asked-again-\(UUID())"
        let late = HonbakoBook(manga: .init(sourceKey: key, key: "late", title: "Late", cover: directory.appending(path: "late.png").absoluteString))
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: loader)
        tile.configure(book: late)
        try await wait { loader.isInFailureCooldown(for: late) }
        #expect(!tile.hasLoadedCover)
        _ = try write(.blue, to: "late.png")
        loader.connectionChanged(false)
        loader.connectionChanged(true)
        try await wait { tile.hasLoadedCover }
        #expect(tile.image === loader.cachedCover(for: late))

        func publish(version: Int, showing cover: URL) {
            let source = HonbakoKit.Source(key: key, name: "Server", version: version, contentRating: .safe,
                                           provider: RestoredCoverRunner(imageURL: cover))
            SourceList.open.withLock { [key] in $0[key] = source }
            NotificationCenter.default.post(name: .sourceArrived, object: key)
        }
        defer {
            SourceList.open.withLock { [key] in $0[key] = nil }
        }
        publish(version: 1, showing: try write(.green, to: "first.png"))
        let book = HonbakoBook(manga: .init(sourceKey: key, key: "book", title: "Book", cover: "http://192.168.1.4/cover.jpg"))
        tile.configure(book: book)
        try await wait { tile.hasLoadedCover }
        let first = try #require(tile.image)
        publish(version: 2, showing: try write(.red, to: "second.png"))
        try await wait { tile.image !== first }
        #expect(tile.hasLoadedCover && tile.image === loader.cachedCover(for: book), "From one cover to the other, with no title page in between")
    }

    private actor RestoredCoverRunner: HonbakoKit.SourceProvider {
        let imageURL: URL
        var count = 0
        init(imageURL: URL) { self.imageURL = imageURL }
        func pictureRequest(url: String, context: HonbakoKit.PageContext?) async throws -> URLRequest {
            count += 1
            var request = URLRequest(url: imageURL)
            request.setValue("Fixture-Only", forHTTPHeaderField: "Authorization")
            return request
        }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch { .init(entries: [], hasNextPage: false) }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }
}
