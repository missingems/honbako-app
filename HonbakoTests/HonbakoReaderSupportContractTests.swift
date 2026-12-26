@testable import Honbako
import AsyncDisplayKit
import Foundation
import HonbakoKit
import Nuke
import Testing
import UIKit
import ZIPFoundation

@MainActor
@Suite(.serialized)
struct HonbakoReaderSupportContractTests {
    @Test("Prefetching requests the first count pages once, then only pages beyond what was already requested")
    func prefetchCounts() async throws {
        let rig = PrefetchRig()
        let pages = (0..<5).map { rig.page(index: $0, chapter: "c1") }
        let warmer = PageWarmer(pipeline: rig.pipeline)
        defer { warmer.cool() }

        await warmer.warm(pages, first: 2, of: "c1", from: rig.sourceKey)
        try await rig.waitForRequests(2)
        #expect(rig.requestedPaths == ["/c1/0.png", "/c1/1.png"])

        await warmer.warm(pages, first: 2, of: "c1", from: rig.sourceKey)
        await warmer.warm(pages, first: 1, of: "c1", from: rig.sourceKey)
        try await rig.settle()
        #expect(rig.requestedPaths.count == 2, "The same or a smaller count requests nothing new")

        await warmer.warm(pages, first: 9, of: "c1", from: rig.sourceKey)
        try await rig.waitForRequests(5)
        #expect(Set(rig.requestedPaths) == ["/c1/0.png", "/c1/1.png", "/c1/2.png", "/c1/3.png", "/c1/4.png"],
                "A larger count fetches only the tail, capped at the page count")
    }

    @Test("Each chapter key is counted separately, and reset forgets every count")
    func prefetchChaptersAndReset() async throws {
        let rig = PrefetchRig()
        let first = (0..<2).map { rig.page(index: $0, chapter: "c1") }
        let second = (0..<2).map { rig.page(index: $0, chapter: "c2") }
        let warmer = PageWarmer(pipeline: rig.pipeline)
        defer { warmer.cool() }

        await warmer.warm(first, first: 1, of: "c1", from: rig.sourceKey)
        await warmer.warm(second, first: 1, of: "c2", from: rig.sourceKey)
        try await rig.waitForRequests(2)
        #expect(Set(rig.requestedPaths) == ["/c1/0.png", "/c2/0.png"])

        warmer.cool()
        await warmer.warm(first, first: 1, of: "c1", from: rig.sourceKey)
        try await rig.waitForRequests(3)
        #expect(rig.requestedPaths.filter { $0 == "/c1/0.png" }.count == 2, "After reset the same page is requested again")
    }

    @Test("Pages that already have an image, come from an archive, lack a usable URL or are local files are skipped but counted")
    func prefetchSkips() async throws {
        let rig = PrefetchRig()
        var pages: [ChapterPage] = []
        pages.append(ChapterPage(sourceId: rig.sourceKey, chapterId: "c1", index: 0, image: SupportFixture.image()))
        var zipped = rig.page(index: 1, chapter: "c1")
        zipped.content = .packed("1.png", in: URL(fileURLWithPath: "/tmp/archive.cbz"))
        pages.append(zipped)
        pages.append(ChapterPage(sourceId: rig.sourceKey, chapterId: "c1", index: 2))
        pages.append(ChapterPage(sourceId: rig.sourceKey, chapterId: "c1", index: 3, imageURL: "file:///tmp/honbako-contract-page.png"))
        pages.append(rig.page(index: 4, chapter: "c1"))
        let warmer = PageWarmer(pipeline: rig.pipeline)
        defer { warmer.cool() }

        await warmer.warm(pages, first: 4, of: "c1", from: rig.sourceKey)
        try await rig.settle()
        #expect(rig.requestedPaths.isEmpty)

        await warmer.warm(pages, first: 5, of: "c1", from: rig.sourceKey)
        try await rig.waitForRequests(1)
        #expect(rig.requestedPaths == ["/c1/4.png"], "The skipped pages were counted as requested")
    }

    @Test("Prefetched data lands in the pipeline's disk cache, not its memory cache")
    func prefetchDiskDestination() async throws {
        let rig = PrefetchRig(storesData: true)
        let page = rig.page(index: 0, chapter: "c1")
        let warmer = PageWarmer(pipeline: rig.pipeline)
        defer { warmer.cool() }
        await warmer.warm([page], first: 1, of: "c1", from: rig.sourceKey)
        try await SupportFixture.wait { rig.dataCache.count == 1 }
        try await rig.settle()
        #expect(rig.memoryCache.totalCount == 0)
    }

    @Test("Decoding prefetch also accepts local file pages and fills the memory cache")
    func prefetchDecoded() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("page.png")
        try #require(SupportFixture.image(size: CGSize(width: 6, height: 8)).pngData()).write(to: file)
        let cache = ImageCache()
        var configuration = ImagePipeline.Configuration()
        configuration.imageCache = cache
        let pipeline = ImagePipeline(configuration: configuration)
        defer { pipeline.invalidate() }
        let warmer = PageWarmer(decodes: true, pipeline: pipeline)
        defer { warmer.cool() }
        let page = ChapterPage(sourceId: "honbako-contract-prefetch", chapterId: "c1", index: 0, imageURL: file.absoluteString)
        await warmer.warm([page], first: 1, of: "c1", from: "honbako-contract-prefetch")
        try await SupportFixture.wait { cache.totalCount > 0 }
    }

    @Test("Stored page images are PNG files in a per-session folder under Caches/ReaderSessions")
    func storeImage() async throws {
        let store = ReaderTemporaryPageStore()
        let other = ReaderTemporaryPageStore()
        let image = SupportFixture.image(size: CGSize(width: 12, height: 7))
        let url = try #require(await store.store(image, chapterKey: "chapter-1", pageIndex: 3))
        let otherURL = try #require(await other.store(image, chapterKey: "chapter-1", pageIndex: 3))
        defer { Task { await store.removeAll(); await other.removeAll() } }

        let sessions = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ReaderSessions", isDirectory: true)
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL.path == sessions.standardizedFileURL.path)
        #expect(UUID(uuidString: url.deletingLastPathComponent().lastPathComponent) != nil, "Each store has its own UUID folder")
        #expect(url.deletingLastPathComponent() != otherURL.deletingLastPathComponent())
        #expect(url.pathExtension == "png")
        #expect(url.lastPathComponent.hasSuffix("-3.png"))
        let data = try Data(contentsOf: url)
        #expect(data.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        #expect(UIImage(data: data)?.size == CGSize(width: 12, height: 7))
    }

    @Test("The same chapter and page overwrite one file; another page or chapter gets its own")
    func storeNaming() async throws {
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let first = try #require(await store.store(SupportFixture.image(size: CGSize(width: 2, height: 2)), chapterKey: "a", pageIndex: 0))
        let again = try #require(await store.store(SupportFixture.image(size: CGSize(width: 5, height: 5)), chapterKey: "a", pageIndex: 0))
        let page = try #require(await store.store(SupportFixture.image(), chapterKey: "a", pageIndex: 1))
        let chapter = try #require(await store.store(SupportFixture.image(), chapterKey: "b", pageIndex: 0))
        #expect(first == again)
        #expect(UIImage(contentsOfFile: again.path)?.size == CGSize(width: 5, height: 5))
        #expect(page != first)
        #expect(chapter != first)
    }

    @Test("Archive entries are extracted once per archive and path, keeping the entry's extension")
    func storeArchiveEntries() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = try #require(SupportFixture.image(size: CGSize(width: 4, height: 3)).pngData())
        let archive = try SupportFixture.zip(at: directory.appendingPathComponent("chapter.cbz"),
                                             entries: [("001.png", png), ("pages/002.jpg", Data("jpeg bytes".utf8)), ("README", Data("text".utf8))])
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }

        let first = try #require(await store.storeArchiveEntry(from: archive, path: "001.png"))
        #expect(first.pathExtension == "png")
        #expect(try Data(contentsOf: first) == png)
        #expect(await store.storeArchiveEntry(from: archive, path: "001.png") == first, "A second request reuses the extracted file")

        let nested = try #require(await store.storeArchiveEntry(from: archive, path: "pages/002.jpg"))
        #expect(nested.pathExtension == "jpg")
        #expect(nested.deletingLastPathComponent() == first.deletingLastPathComponent(), "Nested entries are flattened into the session folder")
        #expect(UUID(uuidString: nested.deletingPathExtension().lastPathComponent) != nil, "Extracted files get UUID names")

        let bare = try #require(await store.storeArchiveEntry(from: archive, path: "README"))
        #expect(bare.pathExtension.isEmpty)

        try FileManager.default.removeItem(at: first)
        let reextracted = try #require(await store.storeArchiveEntry(from: archive, path: "001.png"))
        #expect(reextracted != first, "A deleted extraction is extracted again to a new file")
        #expect(try Data(contentsOf: reextracted) == png)
    }

    @Test("An archive read before is read afresh once another file has taken its place, and not at all once it is gone")
    func replacedArchive() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("chapter.cbz")
        _ = try SupportFixture.zip(at: url, entries: [("001.png", Data([1])), ("002.png", Data([2])), ("003.png", Data([3]))])
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let third = try #require(await store.storeArchiveEntry(from: url, path: "003.png"))
        let first = try #require(await store.storeArchiveEntry(from: url, path: "001.png"))
        #expect(try Data(contentsOf: third) == Data([3]))
        #expect(try Data(contentsOf: first) == Data([1]))

        try FileManager.default.removeItem(at: url)
        #expect(await store.storeArchiveEntry(from: url, path: "002.png") == nil)
        _ = try SupportFixture.zip(at: url, entries: [("cover.png", Data([7, 7])), ("002.png", Data([8, 8, 8]))])
        let replaced = try #require(await store.storeArchiveEntry(from: url, path: "002.png"))
        #expect(try Data(contentsOf: replaced) == Data([8, 8, 8]))
    }

    @Test("A page nobody waits for any more is not extracted")
    func abandonedExtraction() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try SupportFixture.zip(at: directory.appendingPathComponent("chapter.cbz"), entries: [("001.png", Data([1]))])
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let abandoned = Task { () -> URL? in
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.storeArchiveEntry(from: archive, path: "001.png")
        }
        #expect(await abandoned.value == nil)
        #expect(await store.storeArchiveEntry(from: archive, path: "001.png") != nil, "Asked for again, it is there")
    }

    @Test("A page in an archive tells its shape from its first bytes, without being written out")
    func archiveShapeFromHeader() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wide = SupportFixture.image(size: CGSize(width: 1200, height: 800)), tall = SupportFixture.image(size: CGSize(width: 800, height: 1200))
        let archive = try SupportFixture.zip(at: directory.appendingPathComponent("chapter.cbz"), entries: [
            ("1.jpg", try #require(tall.jpegData(compressionQuality: 0.8))), ("2.png", try #require(wide.pngData())),
            ("3.jpg", Data(repeating: 0, count: 200_000)), ("4.txt", Data("words".utf8))
        ])
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        let session = try #require(await store.store(tall, chapterKey: "marker", pageIndex: 0)).deletingLastPathComponent()
        func isWide(_ path: String) async -> Bool? {
            let page = ChapterPage(sourceId: "honbako-contract", chapterId: "one", index: 0, imageURL: path, zipURL: archive.absoluteString)
            return await ReaderPageShapeProbe.isWide(page, sourceKey: nil, store: store)
        }
        #expect(await isWide("1.jpg") == false)
        #expect(await isWide("2.png") == true)
        #expect(await isWide("4.txt") == nil, "Words have no shape")
        #expect(try FileManager.default.contentsOfDirectory(atPath: session.path).count == 1, "Nothing was extracted")
        #expect(await isWide("3.jpg") == nil, "Not a picture, even whole")

        let head = try #require(await store.firstBytes(1000, ofArchiveEntry: "3.jpg", from: archive))
        #expect(head.count >= 1000 && head.count < 200_000)
        #expect(await store.firstBytes(1000, ofArchiveEntry: "4.txt", from: archive) == Data("words".utf8))
        #expect(await store.firstBytes(1000, ofArchiveEntry: "5.jpg", from: archive) == nil)
    }

    @Test("Missing entries and unreadable archives give nil")
    func storeArchiveFailures() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try SupportFixture.zip(at: directory.appendingPathComponent("chapter.cbz"), entries: [("001.png", Data([1, 2, 3]))])
        let store = ReaderTemporaryPageStore()
        defer { Task { await store.removeAll() } }
        #expect(await store.storeArchiveEntry(from: archive, path: "002.png") == nil)
        #expect(await store.storeArchiveEntry(from: directory.appendingPathComponent("missing.cbz"), path: "001.png") == nil)
        let notZip = directory.appendingPathComponent("plain.cbz")
        try Data("not a zip".utf8).write(to: notZip)
        #expect(await store.storeArchiveEntry(from: notZip, path: "001.png") == nil)
    }

    @Test("removeAll deletes the session folder; later image stores fail until an archive extraction recreates it")
    func storeRemoveAll() async throws {
        let directory = try SupportFixture.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ReaderTemporaryPageStore()
        let url = try #require(await store.store(SupportFixture.image(), chapterKey: "a", pageIndex: 0))
        let session = url.deletingLastPathComponent()
        await store.removeAll()
        #expect(!FileManager.default.fileExists(atPath: session.path))
        #expect(await store.store(SupportFixture.image(), chapterKey: "a", pageIndex: 0) == nil,
                "The folder is created only when the store is made")

        let archive = try SupportFixture.zip(at: directory.appendingPathComponent("c.cbz"), entries: [("1.png", Data([9]))])
        let extracted = try #require(await store.storeArchiveEntry(from: archive, path: "1.png"))
        #expect(extracted.deletingLastPathComponent() == session)
        #expect(await store.store(SupportFixture.image(), chapterKey: "a", pageIndex: 0) != nil,
                "Extraction creates the folder again as a side effect")
        await store.removeAll()
    }

    @Test("Pages already on screen become the open chapter's; what is at hand of the same chapter goes, however it is titled")
    func pagesOnScreen() {
        let model = ChapterPages(source: nil, manga: HonbakoKit.Manga(sourceKey: "honbako-contract", key: "series", title: "Series"))
        let chapter = HonbakoKit.Chapter(key: "one", title: "New title"), other = HonbakoKit.Chapter(key: "two")
        let pages = [ChapterPage(sourceId: "honbako-contract", chapterId: "one", index: 0)]
        model.keep(pages, of: HonbakoKit.Chapter(key: "one", title: "Old title"))
        model.show(pages, of: chapter)
        #expect(model.chapter == chapter)
        #expect(model.pages == pages)
        #expect(model.pagesAtHand(of: chapter) == nil)

        model.keep(pages, of: other)
        model.show([], of: chapter)
        #expect(model.pages.isEmpty)
        #expect(model.pagesAtHand(of: other) == pages, "Another chapter stays at hand")
    }

    @Test("The shared side margins start in portrait and are safe to read from any thread")
    func pillarboxState() async {
        let state = SideMargins()
        #expect(state.now.isPortrait)
        state.change { $0.isPortrait = false }
        #expect(!state.now.isPortrait)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<200 {
                group.addTask { state.change { $0.isPortrait = index.isMultiple(of: 2) }; _ = state.now.isPortrait }
            }
        }
        state.change { $0.isPortrait = true }
        #expect(state.now.isPortrait)
    }

    @Test("A page cell's height is width times its ratio, 1.435 when unknown, and 0 for no width")
    func pageNodeHeight() {
        let state = SideMargins()
        let node = makePageNode(state: state)
        state.change { $0.isOn = false }
        #expect(StripPageCell.usualRatio == 1.435)
        node.ratio = nil
        #expect(abs(node.height(atWidth: 200) - 287) < 0.0001)
        node.ratio = 2
        #expect(node.height(atWidth: 150) == 300)
        #expect(node.height(atWidth: 0) == 0)
        #expect(node.height(atWidth: -10) == 0)
    }

    @Test("Pillarboxing narrows a page cell by the amount in percent when the orientation applies")
    func pageNodePillarbox() {
        let state = SideMargins()
        let node = makePageNode(state: state)
        node.ratio = 2
        state.change { $0.isOn = true }
        state.change { $0.percent = 20 }

        state.change { $0.orientation = "both" }
        #expect(node.height(atWidth: 100) == 160)
        state.change { $0.orientation = "portrait" }
        state.change { $0.isPortrait = true }
        #expect(node.height(atWidth: 100) == 160)
        state.change { $0.isPortrait = false }
        #expect(node.height(atWidth: 100) == 200)
        state.change { $0.orientation = "landscape" }
        #expect(node.height(atWidth: 100) == 160)
        state.change { $0.isPortrait = true }
        #expect(node.height(atWidth: 100) == 200)
        state.change { $0.orientation = nil }
        #expect(node.height(atWidth: 100) == 200, "No orientation setting means pillarboxing never applies")
    }

    @Test("Between chapters that scroll on, a boundary is a hairline seam; otherwise a square of paper, narrowed when pillarboxed")
    func transitionNodeHeight() {
        let state = SideMargins()
        let node = StripJointCell(.init(side: .next, from: .init(key: "a")), margins: state, isSeam: false)
        node.isSeam = true
        state.change { $0.isOn = false }
        #expect(node.height(atWidth: 320) == StripJointCell.seam)
        #expect(node.height(atWidth: 0) == 0)
        state.change { $0.isOn = true }
        state.change { $0.percent = 25 }
        state.change { $0.orientation = "both" }
        #expect(node.height(atWidth: 320) == StripJointCell.seam)
        #expect(StripJointCell.seam <= 1)

        node.isSeam = false
        state.change { $0.isOn = false }
        #expect(node.height(atWidth: 320) == 320)
        state.change { $0.isOn = true }
        #expect(node.height(atWidth: 320) == 240)
        state.change { $0.orientation = "landscape" }
        #expect(node.height(atWidth: 320) == 320)
    }

    @Test("What only some screens can do has an answer for the others")
    func screenDefaults() {
        let screen = PlainScreen()
        screen.shiftPairs()
        screen.bookOpens()
        screen.neighboursChanged()
        screen.stopMoving()
        #expect(screen.isStill && screen.openingStage == nil && screen.coachedPage == nil)
        #expect(!screen.pairsPages && !screen.isBook && !screen.showsAd && !screen.isZoomedIn && !screen.movesWithBars)
        let strip = screen.strip
        #expect(strip.order == nil && strip.page == nil && strip.isInView == nil && strip.draws == nil)
        #expect(strip.prepares == nil && strip.glides == nil)
    }

    private func makePageNode(state: SideMargins = SideMargins()) -> StripPageCell {
        StripPageCell(ChapterPage(sourceId: "honbako-contract", chapterId: "c", index: 0), source: nil, store: ReaderTemporaryPageStore(), margins: state)
    }
}

private enum SupportFixture {
    static func image(size: CGSize = CGSize(width: 3, height: 3)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("honbako-contract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func zip(at url: URL, entries: [(String, Data)]) throws -> URL {
        let staging = url.deletingLastPathComponent().appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        for (path, data) in entries {
            let file = staging.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let archive = try Archive(url: url, accessMode: .create)
        for (path, _) in entries {
            try archive.addEntry(with: path, relativeTo: staging)
        }
        return url
    }

    @MainActor
    static func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}

@MainActor
private final class PrefetchRig {
    let sourceKey = "honbako-contract-prefetch"
    let loader = RecordingLoader()
    let dataCache: CountingDataCache
    let memoryCache = ImageCache()
    let pipeline: ImagePipeline

    init(storesData: Bool = false) {
        dataCache = CountingDataCache(stores: storesData)
        var configuration = ImagePipeline.Configuration()
        configuration.dataLoader = loader
        configuration.dataCache = dataCache
        configuration.imageCache = memoryCache
        configuration.dataCachePolicy = .storeOriginalData
        pipeline = ImagePipeline(configuration: configuration)
    }

    deinit { pipeline.invalidate() }

    var requestedPaths: [String] { loader.paths }

    func page(index: Int, chapter: String) -> ChapterPage {
        ChapterPage(sourceId: sourceKey, chapterId: chapter, index: index,
                  imageURL: "https://prefetch-fixture.invalid/\(chapter)/\(index).png")
    }

    func waitForRequests(_ count: Int) async throws {
        try await SupportFixture.wait { self.loader.paths.count >= count }
        try await settle()
    }

    func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }
}

private final class RecordingLoader: DataLoading, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private let payload: Data = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }.pngData()!
    }()

    var paths: [String] { lock.withLock { recorded } }

    func loadData(with request: URLRequest,
                  didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
                  completion: @escaping @Sendable (Error?) -> Void) -> any Cancellable {
        lock.withLock { recorded.append(request.url?.path ?? "") }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "image/png"])!
        didReceiveData(payload, response)
        completion(nil)
        return ContractNoopCancellable()
    }
}

private struct ContractNoopCancellable: Cancellable {
    func cancel() {}
}

private final class CountingDataCache: DataCaching, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    private let stores: Bool
    init(stores: Bool) { self.stores = stores }
    var count: Int { lock.withLock { values.count } }
    func cachedData(for key: String) -> Data? { lock.withLock { values[key] } }
    func containsData(for key: String) -> Bool { lock.withLock { values[key] != nil } }
    func storeData(_ data: Data, for key: String) { if stores { lock.withLock { values[key] = data } } }
    func removeData(for key: String) { _ = lock.withLock { values.removeValue(forKey: key) } }
    func removeAll() { lock.withLock { values.removeAll() } }
}

private final class PlainScreen: UIViewController, PageScreen {
    weak var host: PageScreenHost?
    var readingMode = ReadingMode.rtl
    let pageList = ChapterPages(source: nil, manga: HonbakoKit.Manga(sourceKey: "honbako-contract", key: "series", title: "Series"))
    var pageInFocus: Int { 0 }
    var showsChapterEnd: Bool { false }
    func open(_ chapter: HonbakoKit.Chapter, at page: Int) {}
    func turn(left: Bool) {}
    func go(toPage page: Int) {}
    func abandonOpening() {}
}
