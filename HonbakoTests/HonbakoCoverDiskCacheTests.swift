@testable import Honbako
import Foundation
import HonbakoKit
import Nuke
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoCoverDiskCacheTests {
    @Test("A cover downloaded in one launch is read from disk in the next, by any instance of its source")
    func foundAgainInTheNextLaunch() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let book = rig.book(source.key)
        let first = rig.launch()
        #expect(await first.loader.loadCover(for: book, source: source) != nil)
        #expect(first.downloads.addresses == [rig.address])
        rig.disk.flush()

        let second = rig.launch()
        #expect(await second.loader.loadCover(for: book, source: rig.source("one")) != nil)
        #expect(second.downloads.addresses.isEmpty, "The cover is already on this device")
    }

    @Test("A server's cover on disk shows before its source has loaded, and without asking the server")
    func shownBeforeTheSourceHasLoaded() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let book = rig.book(source.key)
        #expect(await rig.launch().loader.loadCover(for: book, source: source) != nil)
        rig.disk.flush()

        let next = rig.launch()
        let cover = try #require(await next.loader.loadCover(for: book))
        #expect(next.downloads.addresses.isEmpty)
        let identity = next.loader.coverIdentity(for: book)
        let request = try #require(await next.loader.coverRequest(for: book, source: rig.source("one")))
        #expect(request.urlRequest?.value(forHTTPHeaderField: "Authorization") == "one")
        #expect(next.loader.coverIdentity(for: book) == identity)
        #expect(next.loader.cachedCover(for: book) === cover)
    }

    @Test("A server's cover is never served to another source at the same address")
    func anotherSourceAsksForItself() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let one = rig.source("one"), two = rig.source("two")
        let launch = rig.launch()
        #expect(await launch.loader.loadCover(for: rig.book(one.key), source: one) != nil)
        rig.disk.flush()
        #expect(launch.loader.cachedCover(for: rig.book(two.key)) == nil)
        #expect(await launch.loader.coverRequest(for: rig.book(two.key)) == nil, "Nor before it has loaded")
        #expect(await launch.loader.loadCover(for: rig.book(two.key), source: two) != nil)
        #expect(launch.downloads.authorizations == ["one", "two"])
    }

    @Test("Two accounts on one server each download their own, even at the same time")
    func accountsDoNotShareADownload() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let one = rig.source("one"), two = rig.source("two")
        let launch = rig.launch(isHeld: true)
        let first = Task { await launch.loader.loadCover(for: rig.book(one.key), source: one) }
        let second = Task { await launch.loader.loadCover(for: rig.book(two.key), source: two) }
        try await rig.wait { launch.downloads.authorizations.count == 2 }
        #expect(Set(launch.downloads.authorizations) == ["one", "two"])
        #expect(launch.downloads.addresses == [rig.address, rig.address])
        launch.downloads.letGo()
        #expect(await first.value != nil)
        #expect(await second.value != nil)
    }

    @Test("Public covers keep their plain address")
    func publicAddressesAreUntouched() throws {
        let open = URLRequest(url: try #require(URL(string: "https://covers.example.org/a.jpg?size=large")))
        #expect(HonbakoCoverArtworkLoader.told(open, apartFor: "source") == open)
        var signed = open
        signed.setValue("Basic fixture", forHTTPHeaderField: "Authorization")
        let told = HonbakoCoverArtworkLoader.told(signed, apartFor: "komga.my server")
        #expect(told.url?.fragment(percentEncoded: false) == "komga.my server")
        #expect(told.url?.query() == "size=large" && told.url?.path() == "/a.jpg")
        #expect(told.value(forHTTPHeaderField: "Authorization") == "Basic fixture")
    }

    @Test("A new version of a source, or a new address, downloads the cover again")
    func changedCoversAreDownloadedAgain() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let book = rig.book(rig.source("one").key)
        #expect(await rig.launch().loader.loadCover(for: book, source: rig.source("one")) != nil)
        rig.disk.flush()

        let updated = rig.launch()
        #expect(await updated.loader.loadCover(for: book, source: rig.source("one", version: 2)) != nil)
        #expect(updated.downloads.addresses.count == 1)
        let moved = rig.book(book.sourceKey, address: rig.address + "?edition=2")
        #expect(await updated.loader.loadCover(for: moved, source: rig.source("one", version: 2)) != nil)
        #expect(updated.downloads.addresses.last == rig.address + "?edition=2")
    }

    @Test("Once its source is removed, a server's cover on disk is not shown")
    func removedSourceTakesItsCovers() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let book = rig.book(source.key)
        let launch = rig.launch()
        #expect(await launch.loader.loadCover(for: book, source: source) != nil)
        rig.disk.flush()
        NotificationCenter.default.post(name: .sourceLeft, object: source.key)
        try await rig.wait { launch.loader.cachedCover(for: book) == nil }
        #expect(await launch.loader.coverRequest(for: book) == nil)
        #expect(await rig.launch().loader.coverRequest(for: book) == nil, "In later launches too")
    }

    @Test("A kept cover that can't be read is asked of its source, without a pause")
    func unreadableCoverIsAskedForAgain() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let book = rig.book(source.key)
        #expect(await rig.launch().loader.loadCover(for: book, source: source) != nil)
        rig.disk.flush()
        for file in try FileManager.default.contentsOfDirectory(at: rig.directory, includingPropertiesForKeys: nil) {
            try Data("not a picture".utf8).write(to: file)
        }
        let next = rig.launch()
        #expect(await next.loader.loadCover(for: book) == nil, "Its source hasn't loaded")
        #expect(!next.loader.isInFailureCooldown(for: book))
        #expect(await next.loader.loadCover(for: book, source: source) != nil)
        #expect(next.downloads.addresses.count == 1)
    }

    @Test("Covers of volumes all load, with a single download at a time and nothing on disk", .timeLimit(.minutes(1)))
    func volumesDoNotWaitForEachOther() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let launch = rig.launch(places: 1)
        let source = rig.server()
        let books = (1...8).map { rig.series($0, sourceKey: source.key) }
        try #require(books.allSatisfy { $0.coverVolume != nil })
        var shown = 0
        let covers = books.map { book in
            Task { if await launch.loader.loadCover(for: book, source: source) != nil { shown += 1 } }
        }
        defer { covers.forEach { $0.cancel() } }
        try await rig.wait(.seconds(20)) { shown == books.count }
        #expect(Set(launch.downloads.addresses) == Set(books.compactMap { $0.coverVolume?.thumbnail }))
        let page = try await launch.pipeline.image(for: ImageRequest(url: URL(string: "https://pages.example.org/\(UUID()).png")))
        #expect(page.size.width == 20)
    }

    @Test("A volume without a cover shows its series', just as many at a time", .timeLimit(.minutes(1)))
    func volumesWithoutACoverShowTheSeries() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let launch = rig.launch(places: 1)
        launch.downloads.refuses { $0.contains("/books/") }
        let source = rig.server()
        let books = (1...8).map { rig.series($0, sourceKey: source.key) }
        var shown = 0
        let covers = books.map { book in
            Task { if await launch.loader.loadCover(for: book, source: source) != nil { shown += 1 } }
        }
        defer { covers.forEach { $0.cancel() } }
        try await rig.wait(.seconds(20)) { shown == books.count }
        #expect(Set(launch.downloads.addresses).isSuperset(of: books.compactMap { $0.coverURL?.absoluteString }))
    }

    @Test("The covers a launch begins with are there from the first frame, and their source takes them over")
    func readAsTheLaunchBegins() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one"), server = rig.server()
        let book = rig.book(source.key), series = rig.series(1, sourceKey: server.key)
        let missing = rig.book(source.key, key: "never downloaded", address: "http://192.168.7.7/never")
        let last = rig.launch().loader
        #expect(await last.loadCover(for: book, source: source) != nil)
        #expect(await last.loadCover(for: series, source: server) != nil)
        rig.disk.flush()

        let next = rig.launch()
        let covers = HonbakoCoverArtworkLoader.keptCovers(for: [book, series, missing], defaults: rig.defaults, pipeline: next.pipeline)
        #expect(covers.count == 2)
        #expect(next.downloads.addresses.isEmpty, "Nothing is asked of anyone")
        next.loader.adopt(covers)
        let cover = try #require(next.loader.cachedCover(for: book))
        #expect(next.loader.cachedCover(for: series) != nil)
        #expect(next.loader.cachedCover(for: missing) == nil)
        #expect(await next.loader.coverRequest(for: book, source: rig.source("one")) != nil)
        #expect(next.loader.cachedCover(for: book) === cover, "Its source takes over the print as it is")
    }

    @Test("A volume's cover on disk shows before its source has loaded")
    func volumeShownBeforeTheSourceHasLoaded() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.server()
        let book = rig.series(1, sourceKey: source.key)
        #expect(await rig.launch().loader.loadCover(for: book, source: source) != nil)
        rig.disk.flush()

        let next = rig.launch()
        await next.loader.prepare([book], timeout: .seconds(20))
        let cover = try #require(next.loader.cachedCover(for: book))
        #expect(next.downloads.addresses.isEmpty)
        #expect(await next.loader.coverRequest(for: book, source: rig.server()) != nil)
        #expect(next.loader.cachedCover(for: book) === cover, "Its source takes over the print as it is")
    }

    @Test("Covers on disk don't wait behind downloads when a screen is held for them", .timeLimit(.minutes(1)))
    func coversOnDiskGoFirst() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let kept = rig.book(source.key)
        #expect(await rig.launch().loader.loadCover(for: kept, source: source) != nil)
        rig.disk.flush()

        let next = rig.launch(isHeld: true)
        defer { next.downloads.letGo() }
        let far = (1...6).map { rig.site(String($0)) }
        var isBack = false
        let screen = Task { await next.loader.prepare(far + [kept], timeout: .seconds(40)); isBack = true }
        defer { screen.cancel() }
        try await rig.wait { isBack }
        #expect(next.loader.cachedCover(for: kept) != nil)
        try await rig.wait(.seconds(20)) { !next.downloads.addresses.isEmpty }
    }

    @Test("A cover is fetched again once it is old, and only another picture replaces it")
    func oldCoversAreRenewed() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let launch = rig.launch()
        let book = rig.book(source.key)
        #expect(await launch.loader.loadCover(for: book, source: source) != nil)
        rig.disk.flush()
        let request = try #require(await launch.loader.coverRequest(for: book, source: source))
        let day: TimeInterval = 24 * 60 * 60
        func look() async throws -> HonbakoCoverArtworkLoader.Finding {
            try await HonbakoCoverArtworkLoader.look(at: request, olderThan: day, in: launch.pipeline)
        }
        func onDisk() throws -> Data {
            rig.disk.flush()
            let files = try FileManager.default.contentsOfDirectory(at: rig.directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            return try Data(contentsOf: #require(files.first))
        }
        let original = launch.downloads.payload
        #expect(try await look() == .young)
        #expect(launch.downloads.addresses.count == 1)

        try rig.age(by: day + 60)
        #expect(try await look() == .same)
        #expect(try await look() == .young, "The same picture is there, so it is as good as new")
        #expect(launch.downloads.addresses.count == 2)

        for answer in [Data("<html>Sign in</html>".utf8), Rig.png(.red, size: CGSize(width: 1, height: 1))] {
            try rig.age(by: day + 60)
            launch.downloads.payload = answer
            #expect(try await look() == .refused, "Neither a page nor a dot is a cover")
            #expect(try onDisk() == original)
            #expect(try await look() == .young, "Asked once, not in every launch")
        }
        for (status, finding) in [(404, HonbakoCoverArtworkLoader.Finding.same), (403, .refused), (503, .refused)] {
            try rig.age(by: day + 60)
            launch.downloads.failure = DataLoader.Error.statusCodeUnacceptable(status)
            #expect(try await look() == finding)
            #expect(try onDisk() == original)
        }
        try rig.age(by: day + 60)
        launch.downloads.failure = URLError(.notConnectedToInternet)
        await #expect(throws: (any Error).self) { try await look() }
        #expect(try onDisk() == original)

        launch.downloads.failure = nil
        launch.downloads.payload = Rig.png(.red)
        #expect(try await look() == .changed, "Nobody answered, so it is still old")
        #expect(try onDisk() == launch.downloads.payload)
        #expect(try await look() == .young)
    }

    @Test("A site's covers are looked at after a week, those on the shelf only, one at a time")
    func sitesAreLookedAtWeekly() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let shelf = rig.shelf(source.key, "1", "2", "3")
        let browsed = rig.book(source.key, key: "browsed", address: rig.address + "?book=browsed", isInLibrary: false)
        let first = rig.launch()
        for book in shelf + [browsed] { #expect(await first.loader.loadCover(for: book, source: source) != nil) }

        try rig.age(by: 6 * 24 * 60 * 60)
        let early = rig.launch(renewsAtOnce: true)
        for book in shelf + [browsed] { #expect(await early.loader.loadCover(for: book, source: source) != nil) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(early.downloads.addresses.isEmpty)

        try rig.age(by: 8 * 24 * 60 * 60)
        let late = rig.launch(isHeld: true, renewsAtOnce: true)
        for book in shelf + [browsed] { #expect(await late.loader.loadCover(for: book, source: source) != nil, "Nobody waits for it") }
        try await rig.wait { late.downloads.addresses.count == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(late.downloads.addresses.count == 1)
        late.downloads.letGo()
        try await rig.wait { late.downloads.addresses.count == 3 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(late.downloads.addresses == shelf.compactMap { $0.coverURL?.absoluteString })
    }

    @Test("A site that is down is left alone after the first cover, and nothing is lost")
    func sitesThatAreDownAreLeftAlone() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let shelf = rig.shelf(source.key, "1", "2", "3")
        let first = rig.launch()
        for book in shelf { #expect(await first.loader.loadCover(for: book, source: source) != nil) }
        try rig.age(by: 8 * 24 * 60 * 60)
        let next = rig.launch(renewsAtOnce: true)
        next.downloads.failure = URLError(.cannotConnectToHost)
        var covers: [UIImage] = []
        for book in shelf { covers.append(try #require(await next.loader.loadCover(for: book, source: source))) }
        try await rig.wait { next.downloads.addresses.count == 1 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(next.downloads.addresses.count == 1)
        for (book, cover) in zip(shelf, covers) { #expect(next.loader.cachedCover(for: book) === cover) }
    }

    @Test("A refresh by hand asks at once, and a changed cover takes its place on screen")
    func askedForByHand() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        let book = rig.book(source.key)
        let launch = rig.launch()
        let old = try #require(await launch.loader.loadCover(for: book, source: source))
        let tile = HonbakoGridBookView(frame: CGRect(x: 0, y: 0, width: 136, height: 200), artworkLoader: launch.loader)
        tile.configure(book: book)
        #expect(tile.image === old)

        try rig.age(by: 120)
        launch.downloads.failure = URLError(.notConnectedToInternet)
        launch.loader.lookAgain(at: [book])
        try await rig.wait { launch.downloads.addresses.count == 2 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(tile.image === old && launch.loader.cachedCover(for: book) === old, "Without a connection nothing changes")

        launch.downloads.failure = nil
        launch.downloads.payload = Rig.png(.red)
        launch.loader.lookAgain(at: [book, book])
        try await rig.wait { tile.image !== old }
        #expect(tile.image === launch.loader.cachedCover(for: book))
        #expect(launch.downloads.addresses.count == 3)
        rig.disk.flush()
        launch.loader.lookAgain(at: [book])
        try await Task.sleep(for: .milliseconds(200))
        #expect(launch.downloads.addresses.count == 3, "Pulled twice in a row is once")
    }

    @Test("Without a connection, covers ahead of the scroll are let go of, and their tiles ask at once")
    func aheadWithoutAConnection() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let launch = rig.launch()
        launch.downloads.failure = URLError(.notConnectedToInternet)
        let coming = (1...12).map { rig.site(String($0)) }
        launch.loader.prefetch(coming)
        try await rig.wait(.seconds(20)) { !launch.downloads.addresses.isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        #expect(launch.downloads.addresses.count <= 2, "The rest wouldn't come either")
        #expect(coming.allSatisfy { !launch.loader.isInFailureCooldown(for: $0) })
        launch.downloads.failure = nil
        #expect(await launch.loader.loadCover(for: coming[0]) != nil)
    }

    @Test("A cover that isn't there ahead of the scroll is asked for once, then left to its tile")
    func aheadOfAMissingCover() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let launch = rig.launch()
        launch.downloads.failure = DataLoader.Error.statusCodeUnacceptable(404)
        let coming = (1...5).map { rig.site(String($0)) }
        launch.loader.prefetch(coming)
        try await rig.wait(.seconds(20)) { launch.downloads.addresses.count == 5 }
        try await Task.sleep(for: .milliseconds(100))
        launch.loader.prefetch(Array(coming.dropFirst()))
        try await Task.sleep(for: .milliseconds(100))
        #expect(launch.downloads.addresses.count == 5, "Not again with every row")
        #expect(coming.allSatisfy { !launch.loader.isInFailureCooldown(for: $0) })
        #expect(await launch.loader.loadCover(for: coming[1]) == nil)
        #expect(launch.downloads.addresses.count == 6)
        #expect(launch.loader.isInFailureCooldown(for: coming[1]), "A tile's own try counts")
    }

    @Test("A wide cover is decoded straight to the shelf's width, a small one is not enlarged")
    func decodedToTheShelfsWidth() async throws {
        let rig = try Rig()
        defer { rig.remove() }
        let source = rig.source("one")
        for (size, expected) in [(CGSize(width: 1000, height: 1500), CGSize(width: 640, height: 960)),
                                 (CGSize(width: 200, height: 300), CGSize(width: 200, height: 300))] {
            let launch = rig.launch()
            launch.downloads.payload = Rig.png(.blue, size: size)
            let cover = try #require(await launch.loader.loadCover(for: rig.book(source.key, address: rig.address + "?\(Int(size.width))"), source: source))
            #expect(cover.cgImage?.width == Int(expected.width) && cover.cgImage?.height == Int(expected.height))
            #expect(cover.imageOrientation == .up && cover.scale == 1)
        }
    }

    @MainActor
    private final class Rig {
        struct Launch {
            let loader: HonbakoCoverArtworkLoader
            let pipeline: ImagePipeline
            let downloads: CoverDownloads
        }

        let address = "http://192.168.7.7/api/v1/series/\(UUID().uuidString)/thumbnail"
        let directory = FileManager.default.temporaryDirectory.appending(path: "HonbakoCoverDisk-\(UUID())")
        let disk: DataCache
        private let suite = "Honbako.CoverDisk.\(UUID().uuidString)"
        let defaults: UserDefaults
        private let name = UUID().uuidString

        init() throws {
            disk = try DataCache(path: directory)
            defaults = try #require(UserDefaults(suiteName: suite))
        }

        func remove() {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }

        func launch(isHeld: Bool = false, places: Int = 6, renewsAtOnce: Bool = false) -> Launch {
            let downloads = CoverDownloads(payload: Self.png(.blue), isHeld: isHeld)
            var configuration = ImagePipeline.Configuration(dataLoader: downloads)
            configuration.dataLoadingQueue = TaskQueue(maxConcurrentOperationCount: places)
            configuration.dataCache = disk
            configuration.imageCache = ImageCache()
            configuration.dataCachePolicy = .storeOriginalData
            let pipeline = ImagePipeline(configuration: configuration)
            let site = HonbakoCoverArtworkLoader.Renewal.site
            let loader = HonbakoCoverArtworkLoader(pipeline: pipeline, defaults: defaults, siteRenewal: renewsAtOnce ? .init(life: site.life) : site)
            return Launch(loader: loader, pipeline: pipeline, downloads: downloads)
        }

        func age(by seconds: TimeInterval) throws {
            disk.flush()
            for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
                try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-seconds)], ofItemAtPath: file.path)
            }
        }

        func source(_ account: String, version: Int = 1) -> HonbakoKit.Source {
            .init(key: "cover-disk-\(name)-\(account)", name: account, version: version, contentRating: .safe,
                  provider: AccountRunner(account: account))
        }

        func server() -> HonbakoKit.Source {
            .init(key: "\(KomgaSource.sourceKeyPrefix).cover-disk-\(name)", name: "Server", version: 1, contentRating: .safe,
                  provider: AccountRunner(account: "reader"))
        }

        func book(_ sourceKey: String, key: String = "series", address: String? = nil, isInLibrary: Bool = true) -> HonbakoBook {
            HonbakoBook(manga: .init(sourceKey: sourceKey, key: key, title: "Series", cover: address ?? self.address), isInLibrary: isInLibrary)
        }

        func shelf(_ sourceKey: String, _ keys: String...) -> [HonbakoBook] {
            keys.map { book(sourceKey, key: $0, address: address + "?book=\($0)") }
        }

        func series(_ number: Int, sourceKey: String) -> HonbakoBook {
            HonbakoBook(manga: .init(sourceKey: sourceKey, key: "series-\(number)", title: "Series \(number)", cover: address + "?series=\(number)"),
                        isInLibrary: true, volumeCount: 3,
                        lastReadChapter: .init(key: "volume", volumeNumber: 1, thumbnail: "http://192.168.7.7/api/v1/books/\(name)-\(number)/thumbnail"))
        }

        func site(_ key: String) -> HonbakoBook {
            HonbakoBook(manga: .init(sourceKey: "cover-site-\(name)", key: key, title: key, cover: "https://covers.example.org/\(name)/\(key).png"))
        }

        func wait(_ limit: Duration = .seconds(3), _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now.advanced(by: limit)
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            try #require(condition())
        }

        nonisolated static func png(_ color: UIColor, size: CGSize = CGSize(width: 20, height: 30)) -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
                color.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
        }
    }

    private actor AccountRunner: HonbakoKit.SourceProvider {
        let account: String
        init(account: String) { self.account = account }
        func pictureRequest(url: String, context: HonbakoKit.PageContext?) async throws -> URLRequest {
            var request = URLRequest(url: try #require(URL(string: url)))
            request.setValue("Honbako-Fixture", forHTTPHeaderField: "User-Agent")
            request.setValue(account, forHTTPHeaderField: "Authorization")
            return request
        }
        func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
            .init(entries: [], hasNextPage: false)
        }
        func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga { manga }
        func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] { [] }
    }
}

final class CoverDownloads: DataLoading, @unchecked Sendable {
    private struct Asked {
        let request: URLRequest
        let answer: @Sendable (Result<Data, Error>) -> Void
        var isCancelled = false
        var isAnswered = false
    }

    private final class Token: Cancellable, @unchecked Sendable {
        let onCancel: @Sendable () -> Void
        init(_ onCancel: @escaping @Sendable () -> Void) { self.onCancel = onCancel }
        func cancel() { onCancel() }
    }

    private let lock = NSLock()
    private var asked: [Asked] = []
    private var picture: Data
    private var problem: Error?
    private var isRefused: @Sendable (String) -> Bool = { _ in false }
    private var isHeld: Bool

    init(payload: Data, isHeld: Bool = false) {
        picture = payload
        self.isHeld = isHeld
    }

    var payload: Data {
        get { lock.withLock { picture } }
        set { lock.withLock { picture = newValue } }
    }
    var failure: Error? {
        get { lock.withLock { problem } }
        set { lock.withLock { problem = newValue } }
    }
    func refuses(_ address: @escaping @Sendable (String) -> Bool) { lock.withLock { isRefused = address } }
    var addresses: [String] {
        lock.withLock { asked.compactMap { $0.request.url?.absoluteString.components(separatedBy: "#").first } }
    }
    var authorizations: [String] { lock.withLock { asked.compactMap { $0.request.value(forHTTPHeaderField: "Authorization") } } }

    func loadData(with request: URLRequest, didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
                  completion: @escaping @Sendable (Error?) -> Void) -> any Cancellable {
        let answer: @Sendable (Result<Data, Error>) -> Void = { result in
            guard let url = request.url, let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "image/png"]) else { return }
            switch result {
            case .success(let data): didReceiveData(data, response); completion(nil)
            case .failure(let error): completion(error)
            }
        }
        let (index, result): (Int, Result<Data, Error>?) = lock.withLock {
            asked.append(Asked(request: request, answer: answer, isAnswered: !isHeld))
            if isRefused(request.url?.absoluteString ?? "") {
                asked[asked.count - 1].isAnswered = true
                return (asked.count - 1, .failure(DataLoader.Error.statusCodeUnacceptable(404)))
            }
            return (asked.count - 1, isHeld ? nil : problem.map { .failure($0) } ?? .success(picture))
        }
        if let result { answer(result) }
        return Token { [weak self] in self?.lock.withLock { self?.asked[index].isCancelled = true } }
    }

    func letGo() {
        let (waiting, result) = lock.withLock {
            isHeld = false
            let waiting = asked.filter { !$0.isCancelled && !$0.isAnswered }.map(\.answer)
            for index in asked.indices { asked[index].isAnswered = true }
            return (waiting, problem.map { .failure($0) } ?? Result<Data, Error>.success(picture))
        }
        waiting.forEach { $0(result) }
    }
}
