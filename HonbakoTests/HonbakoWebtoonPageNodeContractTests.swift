@testable import Honbako
import AsyncDisplayKit
import Gifu
import HonbakoKit
import ImageIO
import Nuke
import Testing
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

@MainActor
@Suite(.serialized)
struct HonbakoWebtoonPageNodeContractTests {
    @Test("A new page node holds its inputs, has no content, is not ready and reads the pillarbox settings once")
    func initialState() async throws {
        try await WebtoonFixture.withOverrides(["Reader.pillarbox": true, "Reader.pillarboxAmount": 22.5,
                                                "Reader.pillarboxOrientation": "landscape"]) {
            let store = ReaderTemporaryPageStore()
            let pillarbox = SideMargins()
            let page = ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: "c", index: 4)
            let node = StripPageCell(page, source: nil, store: store, margins: pillarbox)
            #expect(node.page == page)
            #expect(node.strip == nil)
            #expect(node.image == nil)
            #expect(node.text == nil)
            #expect(node.ratio == nil)
            #expect(!node.honbakoImageLoadFailed)
            #expect(!node.honbakoIsImageReady)
            #expect(node.margins === pillarbox)
            #expect(pillarbox.now.isOn)
            #expect(pillarbox.now.percent == 22.5)
            #expect(pillarbox.now.orientation == "landscape")
            #expect(node.picture.alpha == 0)
            #expect(node.picture.contentMode == .scaleToFill)
            #expect(!node.picture.isUserInteractionEnabled)
            await store.removeAll()
        }
    }

    @Test("Pillarbox notifications update the node; a missing value means off and both orientations")
    func pillarboxNotifications() {
        let pillarbox = SideMargins()
        var changes = 0
        pillarbox.onSettingsChanged = { changes += 1 }
        let node = StripPageCell(.init(sourceId: WebtoonFixture.sourceKey, chapterId: "c", index: 0), source: nil, store: ReaderTemporaryPageStore(), margins: pillarbox)
        node.ratio = 1
        let boundary = StripJointCell(.init(side: .next, from: .init(key: "c")), margins: pillarbox, isSeam: false)
        boundary.isSeam = false
        let defaults = UserDefaults.standard
        defer {
            NotificationCenter.default.post(name: .init("Reader.pillarbox"), object: defaults.bool(forKey: "Reader.pillarbox"))
            NotificationCenter.default.post(name: .init("Reader.pillarboxAmount"),
                                            object: defaults.double(forKey: "Reader.pillarboxAmount"))
            NotificationCenter.default.post(name: .init("Reader.pillarboxOrientation"),
                                            object: defaults.string(forKey: "Reader.pillarboxOrientation"))
        }
        NotificationCenter.default.post(name: .init("Reader.pillarbox"), object: true)
        NotificationCenter.default.post(name: .init("Reader.pillarboxAmount"), object: 30.0)
        NotificationCenter.default.post(name: .init("Reader.pillarboxOrientation"), object: "portrait")
        #expect(pillarbox.now == .init(isOn: true, percent: 30, orientation: "portrait", isPortrait: true))
        #expect(node.height(atWidth: 100) == 70 && boundary.height(atWidth: 100) == 70, "Every cell of the reader follows")
        NotificationCenter.default.post(name: .init("Reader.pillarboxAmount"), object: "40")
        #expect(pillarbox.now.percent == 30, "An amount that is not a Double is ignored")
        NotificationCenter.default.post(name: .init("Reader.pillarbox"), object: nil)
        NotificationCenter.default.post(name: .init("Reader.pillarboxOrientation"), object: nil)
        #expect(!pillarbox.now.isOn)
        #expect(pillarbox.now.orientation == "both")
        #expect(node.height(atWidth: 100) == 100 && boundary.height(atWidth: 100) == 100)
        let told = changes
        NotificationCenter.default.post(name: .init("Reader.pillarboxAmount"), object: 30.0)
        #expect(told > 0 && changes == told, "The reader is told only when something changed")
    }

    @Test("An in-memory page is shown as given: never cropped or downsampled")
    func inMemoryPage() async throws {
        try await WebtoonFixture.withOverrides(["Reader.cropBorders": true, "Reader.downsampleImages": true]) {
            let image = NodeFixture.marginImage()
            let node = Self.node(ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: "memory", index: 0, image: image))
            await node.loadPage()
            #expect(node.image === image)
            #expect(node.ratio == 2)
            #expect(!node.honbakoImageLoadFailed)
            #expect(await node.reloadCurrentImage())
            #expect(node.image === image)
        }
    }

    @Test("A file page is requested like the paged reader requests it: one cache entry, no downsampling unmeasured")
    func fileRequestKeys() async throws {
        let rig = try NodeRig()
        defer { rig.close() }
        for crop in [false, true] {
            for downsample in [false, true] {
                try await WebtoonFixture.withOverrides(["Reader.cropBorders": crop, "Reader.downsampleImages": downsample]) {
                    let url = try rig.write(NodeFixture.image(size: CGSize(width: 200, height: 300)), name: "\(crop)-\(downsample).png")
                    let node = rig.node(index: 0, url: url)
                    await node.loadPage()
                    #expect(node.image != nil)
                    #expect(node.ratio == 1.5)
                    let own = await PageContentLoader.request(for: url, source: nil)
                    rig.track(own)
                    #expect(ImagePipeline.shared.cache.containsCachedImage(for: own), "crop \(crop), downsample \(downsample)")
                }
            }
        }
    }

    @Test("A missing file fails terminally; an explicit reload refetches past every cache and recovers")
    func fileFailureAndReload() async throws {
        let rig = try NodeRig()
        defer { rig.close() }
        let url = rig.directory.appendingPathComponent("late.png")
        let node = rig.node(index: 0, url: url)
        await node.loadPage()
        #expect(node.honbakoImageLoadFailed)
        #expect(node.image == nil)
        #expect(await node.reloadCurrentImage() == false)
        #expect(node.honbakoImageLoadFailed)

        _ = try rig.write(NodeFixture.image(size: CGSize(width: 100, height: 100)), name: "late.png")
        #expect(await node.reloadCurrentImage())
        #expect(!node.honbakoImageLoadFailed)
        #expect(node.ratio == 1)
        rig.track(await PageContentLoader.request(for: url, source: nil))

        _ = try rig.write(NodeFixture.image(size: CGSize(width: 100, height: 300)), name: "late.png")
        #expect(await node.reloadCurrentImage())
        #expect(node.ratio == 3, "A reload never reuses the memory or data cache")
    }

    @Test("A page with no content fails; a cancelled load does nothing")
    func emptyAndCancelled() async throws {
        let empty = Self.node(ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: "empty", index: 0))
        await empty.loadPage()
        #expect(empty.honbakoImageLoadFailed)

        let image = NodeFixture.image(size: CGSize(width: 10, height: 10))
        let node = Self.node(ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: "cancel", index: 0, image: image))
        let task = Task { await node.loadPage() }
        task.cancel()
        await task.value
        #expect(node.image == nil)
        #expect(!node.honbakoImageLoadFailed, "Cancellation is not a failure")
    }

    @Test("Archive entries load as images; a .txt entry loads as a text page")
    func archivePages() async throws {
        let rig = try NodeRig()
        defer { rig.close() }
        let png = try #require(NodeFixture.image(size: CGSize(width: 40, height: 100)).pngData())
        let archive = try rig.zip(name: "pages.cbz", entries: [("001.png", png), ("notes.txt", Data("Hello".utf8))])
        let imageNode = rig.node(index: 0, zipURL: archive, path: "001.png")
        await imageNode.loadPage()
        #expect(imageNode.ratio == 2.5)
        #expect(!imageNode.honbakoImageLoadFailed)
        #expect(await imageNode.reloadCurrentImage())

        let textNode = rig.node(index: 1, zipURL: archive, path: "notes.txt")
        #expect(textNode.page.isWriting)
        await textNode.loadPage()
        #expect(textNode.text == "Hello")
        #expect(textNode.image == nil)
        #expect(!textNode.honbakoImageLoadFailed)
    }

    @Test("Text pages keep their text and are never image-ready")
    func textPage() async {
        let node = Self.node(ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: "text", index: 0, text: "# Hello"))
        await node.loadPage()
        #expect(node.text == "# Hello")
        #expect(node.image == nil)
        #expect(!node.honbakoImageLoadFailed)
        #expect(!node.honbakoIsImageReady)
        #expect(await node.reloadCurrentImage())
        #expect(node.text == "# Hello")
    }

    @Test("A shown image fills the cell at its aspect ratio, fades in, and is then ready, with edge bands behind it")
    func revealAndSizing() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("reveal"), at: 1)
        try await rig.waitUntilOpen()
        let node = try #require(rig.pageNode(1))
        try await rig.wait { node.honbakoIsImageReady }
        #expect(node.picture.alpha == 1)
        #expect(node.ratio == 2.5)
        let frame = try #require(rig.frame(1))
        #expect(frame.size == CGSize(width: 450, height: 1125))
        let edges = try #require(node.view.subviews.first as? HonbakoPageEdgeBackgroundView, "Edge bands sit behind everything")
        #expect(edges.frame == node.bounds)
        let imageView = try #require(node.picture.surface)
        #expect(imageView.image === node.image)
        #expect(imageView.subviews.contains { $0 is ReaderPaperTextureView }, "Every image gets the paper texture")
        let surfaces = WebtoonFixture.descendants(node.view).compactMap { $0 as? HonbakoPageImageLoadingView }
        #expect(surfaces.allSatisfy { $0.state == .hidden || $0.isHidden || $0.alpha == 0 },
                "\(surfaces.map { ($0.state, $0.isHidden, $0.alpha) })")
        #expect(rig.reader.honbakoReadyForOpening)
    }

    @Test("A failed page shows the retry surface at the default height; retry loads the page in place")
    func failedSurfaceAndRetry() async throws {
        let rig = try WebtoonRig()
        let directory = try NodeRig.makeDirectory()
        defer { rig.close(); try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("retry.png")
        rig.filePages = [1: url]
        rig.reader.open(WebtoonFixture.chapter("retry"), at: 1)
        try await rig.waitUntilOpen { rig.reader.honbakoOpeningImageFailed }
        let node = try #require(rig.pageNode(1))
        #expect(node.honbakoImageLoadFailed)
        #expect(node.ratio == nil)
        let frame = try #require(rig.frame(1))
        #expect(abs(frame.height - 450 * StripPageCell.usualRatio) < 0.01)
        let status = try #require(WebtoonFixture.descendants(node.view).compactMap { $0 as? HonbakoPageImageLoadingView }.first)
        #expect(status.state == .failed)
        #expect(status.accessibilityIdentifier == "Honbako.Reader.Page.Error")
        let retry = try #require(WebtoonFixture.descendants(status).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == "Honbako.Reader.Page.Retry" })
        #expect(rig.reader.openingStage == .ready, "The selected page's retry surface can open the book")

        try NodeFixture.image(size: CGSize(width: 400, height: 1000)).pngData()!.write(to: url)
        defer { ImagePipeline.shared.cache.removeCachedImage(for: ImageRequest(url: url)) }
        retry.sendActions(for: .touchUpInside)
        try await rig.wait { node.honbakoIsImageReady }
        #expect(!node.honbakoImageLoadFailed)
        #expect(!rig.reader.honbakoOpeningImageFailed)
        try await rig.wait { abs((rig.frame(1)?.height ?? 0) - 1125) < 0.5 }
    }

    @Test("Pillarboxing narrows and centres the image by the amount: always for both, else for exactly one orientation")
    func pillarboxGeometry() async throws {
        var narrowed: [String: Bool] = [:]
        for orientation in ["both", "portrait", "landscape"] {
            try await WebtoonFixture.withOverrides(["Reader.pillarbox": true, "Reader.pillarboxAmount": 20,
                                                    "Reader.pillarboxOrientation": orientation]) {
                let rig = try WebtoonRig()
                defer { rig.close() }
                rig.reader.open(WebtoonFixture.chapter("pillarbox"), at: 1)
                try await rig.waitUntilOpen()
                let node = try #require(rig.pageNode(1))
                try await rig.wait { node.honbakoIsImageReady }
                let applies = node.margins.now.narrows
                narrowed[orientation] = applies
                let width: CGFloat = applies ? 360 : 450
                try await rig.wait { abs(node.picture.frame.width - width) < 0.5 }
                #expect(abs(node.picture.frame.height - width * 2.5) < 0.5)
                #expect(abs(node.picture.frame.midX - 225) < 0.5)
                #expect(abs((rig.frame(1)?.height ?? 0) - width * 2.5) < 0.5, "The cell is as tall as the narrowed image")
                let boundary = try #require(rig.frame(0))
                #expect(abs(boundary.height - StripJointCell.seam) < 0.5, "No page stands between chapters")
            }
        }
        #expect(narrowed["both"] == true)
        #expect(narrowed["portrait"] == true)
        #expect(narrowed["landscape"] == false)
    }

    @Test("A text page is as tall as its content at the cell width and shows on a system background")
    func hostedTextPage() async throws {
        let rig = try WebtoonRig()
        defer { rig.close() }
        rig.textPages = [1]
        rig.reader.open(WebtoonFixture.chapter("text"), at: 1)
        try await rig.waitUntilOpen { rig.pageNode(1)?.text != nil }
        let node = try #require(rig.pageNode(1))
        try await rig.wait { node.writing.alpha == 1 }
        let fitting = try #require(node.writing.height(atWidth: 450))
        try await rig.wait { abs((rig.frame(1)?.height ?? 0) - fitting) < 0.5 }
        #expect(abs(fitting - 450 * StripPageCell.usualRatio) > 1, "Not the default ratio")
        #expect(node.writing.view.backgroundColor == .systemBackground)
        #expect(node.image == nil)
        #expect(!node.honbakoIsImageReady)
    }

    @Test("Leaving the display range drops the image but keeps the ratio; coming back loads it again")
    func offscreenRelease() async throws {
        let rig = try WebtoonRig(count: 8)
        defer { rig.close() }
        rig.reader.open(WebtoonFixture.chapter("release"), at: 1)
        try await rig.waitUntilOpen()
        let node = try #require(rig.pageNode(1))
        try await rig.wait { node.honbakoIsImageReady }
        rig.reader.go(toPage: 8)
        try await rig.wait { node.image == nil }
        #expect(node.picture.alpha == 0)
        #expect(node.ratio == 2.5, "The cell keeps its height while empty")
        #expect(abs((rig.frame(1)?.height ?? 0) - 1125) < 0.5)
        rig.reader.go(toPage: 1)
        try await rig.wait { node.honbakoIsImageReady }
    }

    @Test("Overlays: the Japanese guide gets the image (none for a GIF), coaching gets the page once it is ready")
    func overlays() async throws {
        let rig = try WebtoonRig()
        let directory = try NodeRig.makeDirectory()
        defer { rig.close(); try? FileManager.default.removeItem(at: directory) }
        let gif = directory.appendingPathComponent("anim.gif")
        try NodeFixture.gifData().write(to: gif)
        defer { ImagePipeline.shared.cache.removeCachedImage(for: ImageRequest(url: gif)) }
        rig.filePages = [2: gif]
        rig.reader.open(WebtoonFixture.chapter("overlays", language: "ja"), at: 1)
        try await rig.waitUntilOpen()
        rig.reader.configureJapaneseLearning(enabled: true, onSelect: nil)
        let still = try #require(rig.pageNode(1))
        try await rig.wait { still.honbakoIsImageReady }
        rig.layout()
        let japanese = try #require(rig.japaneseOverlay(on: still))
        #expect(japanese.mirroredValue("image", as: UIImage.self) === still.image)
        let coaching = try #require(rig.coachingOverlay(on: still))
        try await rig.wait { coaching.mirroredValue("page", as: ChapterPage.self)?.key == still.page.key }

        rig.reader.go(toPage: 2)
        let animated = try #require(rig.pageNode(2))
        try await rig.wait { animated.honbakoIsImageReady }
        rig.layout()
        try await rig.wait { rig.japaneseOverlay(on: animated) != nil }
        let gifOverlay = try #require(rig.japaneseOverlay(on: animated))
        #expect(gifOverlay.mirroredValue("image", as: UIImage.self) == nil, "Animated pages are not recognised")
        #expect(animated.picture.surface?.isAnimatingGIF == true)
    }

    static func node(_ page: ChapterPage) -> StripPageCell {
        StripPageCell(page, source: nil, store: ReaderTemporaryPageStore(), margins: SideMargins())
    }
}

@MainActor
private final class NodeRig {
    let store = ReaderTemporaryPageStore()
    let directory: URL
    private var requests: [ImageRequest] = []
    private let chapter = "chapter-\(UUID().uuidString)"

    init() throws { directory = try Self.makeDirectory() }

    static func makeDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("honbako-webtoon-\(UUID().uuidString)",
                                                                                  isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func node(index: Int, url: URL) -> StripPageCell {
        node(ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: chapter, index: index, imageURL: url.absoluteString))
    }

    func node(index: Int, zipURL: URL, path: String) -> StripPageCell {
        node(ChapterPage(sourceId: WebtoonFixture.sourceKey, chapterId: chapter, index: index, imageURL: path,
                       zipURL: zipURL.absoluteString))
    }

    private func node(_ page: ChapterPage) -> StripPageCell {
        StripPageCell(page, source: nil, store: store, margins: SideMargins())
    }

    func write(_ image: UIImage, name: String) throws -> URL {
        let url = directory.appendingPathComponent(name)
        try image.pngData()!.write(to: url)
        return url
    }

    func zip(name: String, entries: [(String, Data)]) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in entries {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count)) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    func track(_ request: ImageRequest) { requests.append(request) }

    func close() {
        for request in requests {
            ImagePipeline.shared.cache.removeCachedImage(for: request)
        }
        try? FileManager.default.removeItem(at: directory)
        let store = store
        Task { await store.removeAll() }
    }
}

private enum NodeFixture {
    static func image(size: CGSize) -> UIImage {
        WebtoonFixture.image(size: size)
    }

    static func marginImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 400, height: 800), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 400, height: 800))
            UIColor.black.setFill(); context.fill(CGRect(x: 40, y: 100, width: 320, height: 600))
        }
    }

    static func gifData() throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        for size in [CGSize(width: 40, height: 100), CGSize(width: 40, height: 100)] {
            let frame = WebtoonFixture.image(size: size)
            CGImageDestinationAddImage(destination, try #require(frame.cgImage),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

private extension NSObject {
    func mirroredValue<T>(_ name: String, as type: T.Type) -> T? {
        Mirror(reflecting: self).children.first { $0.label == name }?.value as? T
    }
}
