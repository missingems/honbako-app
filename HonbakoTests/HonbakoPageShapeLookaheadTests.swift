@testable import Honbako
import HonbakoKit
import Nuke
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPageShapeLookaheadTests {
    @Test("A JPEG's or PNG's size is read from its first kilobytes")
    func headerSizeOfJPEGAndPNG() throws {
        let picture = image(CGSize(width: 1200, height: 800))
        for data in [try #require(picture.jpegData(compressionQuality: 0.8)), try #require(picture.pngData())] {
            let head = data.prefix(16 * 1024)
            #expect(head.count < data.count)
            #expect(ReaderPageShapeProbe.pixelSize(of: head, final: false) == CGSize(width: 1200, height: 800))
        }
    }

    @Test("A JPEG turned on its side by its EXIF orientation reads as the shape it shows")
    func jpegOrientation() {
        let tiff: [UInt8] = [0x4d, 0x4d, 0, 0x2a, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0, 0, 0]
        let exif: [UInt8] = Array("Exif".utf8) + [0, 0] + tiff
        let app1: [UInt8] = [0xff, 0xe1, UInt8((exif.count + 2) >> 8), UInt8((exif.count + 2) & 0xff)] + exif
        let sof: [UInt8] = [0xff, 0xc0, 0, 17, 8, 0x03, 0x20, 0x04, 0xb0, 3] + [UInt8](repeating: 0, count: 9)
        let data = Data([0xff, 0xd8] + app1 + sof)
        #expect(ReaderPageShapeProbe.jpegSize(of: data) == CGSize(width: 800, height: 1200))
        #expect(ReaderPageShapeProbe.jpegSize(of: data.prefix(20)) == nil, "No size before the frame header")
    }

    @Test("A WebP's size is read from its first chunk, lossy, lossless or extended")
    func headerSizeOfWebP() {
        func little(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8((value >> (8 * $0)) & 0xff) } }
        let riff = Array("RIFF".utf8) + little(4000, 4) + Array("WEBP".utf8)
        let extended = riff + Array("VP8X".utf8) + little(10, 4) + [0, 0, 0, 0] + little(1199, 3) + little(799, 3)
        let lossless = riff + Array("VP8L".utf8) + little(900, 4) + [0x2f] + little(1199 | 799 << 14, 4)
        let lossy = riff + Array("VP8 ".utf8) + little(900, 4) + [0x10, 0x02, 0x00, 0x9d, 0x01, 0x2a]
            + little(1200, 2) + little(800, 2)
        for header in [extended, lossless, lossy] {
            let data = Data(header + [UInt8](repeating: 0, count: 32))
            #expect(ReaderPageShapeProbe.pixelSize(of: data, final: false) == CGSize(width: 1200, height: 800))
        }
        #expect(ReaderPageShapeProbe.webpSize(of: Data(Array("RIFF".utf8) + [UInt8](repeating: 0, count: 40))) == nil)
    }

    @Test("Page shapes outlive the session, and a page whose image moved is forgotten")
    func shapesAreKept() throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = original
        overrides["General.incognitoMode"] = false
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }

        let key = "shape-test-\(UUID().uuidString)"
        defer {
            ReaderPagedWideStore.clear(key: key)
            ReaderPagedWideStore.flush()
        }
        ReaderPagedWideStore.record(canonicalPage: 8, source: "https://example.com/8.jpg", wide: true, key: key)
        ReaderPagedWideStore.record(canonicalPage: 9, source: "https://example.com/9.jpg", wide: false, key: key)
        ReaderPagedWideStore.flush()
        ReaderPagedWideStore.reload()
        #expect(ReaderPagedWideStore.shape(canonicalPage: 8, source: "https://example.com/8.jpg", key: key) == true)
        #expect(ReaderPagedWideStore.shape(canonicalPage: 9, source: "https://example.com/9.jpg", key: key) == false)
        #expect(ReaderPagedWideStore.shape(canonicalPage: 10, source: "https://example.com/10.jpg", key: key) == nil)
        #expect(ReaderPagedWideStore.shape(canonicalPage: 8, source: "https://example.com/8b.jpg", key: key) == nil)

        let secret = "shape-test-private-\(UUID().uuidString)"
        defer {
            ReaderPagedWideStore.clear(key: secret)
            ReaderPagedWideStore.flush()
        }
        overrides["General.incognitoMode"] = true
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        ReaderPagedWideStore.record(canonicalPage: 3, source: "https://example.com/3.jpg", wide: true, key: secret)
        overrides["General.incognitoMode"] = false
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        ReaderPagedWideStore.record(canonicalPage: 11, source: "https://example.com/11.jpg", wide: true, key: key)
        #expect(ReaderPagedWideStore.shape(canonicalPage: 3, source: "https://example.com/3.jpg", key: secret) == true)
        ReaderPagedWideStore.flush()
        let written = try String(contentsOf: ReaderPagedWideStore.fileURL, encoding: .utf8)
        #expect(!written.contains(secret), "Nothing of a chapter read privately is written")
        #expect(written.contains(key))
        ReaderPagedWideStore.reload()
        #expect(ReaderPagedWideStore.shape(canonicalPage: 3, source: "https://example.com/3.jpg", key: secret) == nil)
        #expect(ReaderPagedWideStore.shape(canonicalPage: 11, source: "https://example.com/11.jpg", key: key) == true)
    }

    @Test("Opening on a wide page lands on its spread before the print arrives, with nothing remembered")
    func openingLearnsTheLandingShape() async throws {
        try await withReader(startPage: 4, widePages: [4], printDelay: 1.5) { paged in
            try await wait { visibleHalves(of: paged).count == 2 }
            #expect(paged.pageInFocus == 4)
            #expect(visibleHalves(of: paged).allSatisfy { $0.imageView.image == nil },
                    "The spread is paired before its print loads, not re-laid after")
        }
    }

    @Test("A wide page ahead is paired as one before its print loads")
    func lookaheadPairsAhead() async throws {
        try await withReader(startPage: 1, widePages: [7], printDelay: 3) { paged in
            try await wait {
                paged.graph.plan?.groups.contains { $0.contains(.wideLeft(7)) || $0.contains(.wideRight(7)) } == true
            }
            let leaf = try #require(paged.graph.entries.first { $0.canonicalPage == 7 }?.leaf)
            #expect(!leaf.honbakoHasFinishedLoading, "Known from its header, not from its print")
        }
    }

    @Test("The prints a chapter opens onto are asked for while its shapes are learnt, and tell their own")
    func landingPrintsComeFirst() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("landing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let rig = PagedRig(size: PagedFixture.landscape)
        defer { rig.close() }
        let chapter = PagedFixture.chapter("landing")
        let key = ReaderPagedSplitStore.key(manga: rig.reader.manga, chapter: chapter)
        defer { ReaderPagedWideStore.clear(key: key) }
        var pages: [ChapterPage] = []
        for number in 1...6 {
            let url = directory.appendingPathComponent("\(number).png")
            try #require(image(number == 1 || number == 4 ? CGSize(width: 1200, height: 800) : CGSize(width: 400, height: 800)).pngData()).write(to: url)
            pages.append(.init(sourceId: PagedFixture.sourceKey, chapterId: chapter.key, index: number - 1, imageURL: url.absoluteString))
        }
        try await PagedFixture.withOverrides(["General.incognitoMode": true, "Reader.splitWideImages": false, "Reader.cropBorders": false,
                                              "Reader.downsampleImages": false, "Reader.pagedPageOffset": false]) {
            #expect(rig.reader.pairsPages)
            await rig.reader.learnOpeningShapes(of: chapter, pages: pages, through: 4)
            let shapes = (1...6).map { ReaderPagedWideStore.shape(canonicalPage: $0, source: pages[$0 - 1].imageURL, key: key) }
            #expect(shapes == [true, false, false, true, false, nil], "Up to just past the place")
            var decoded: [Int] = []
            for (index, page) in pages.enumerated() {
                let request = await PageContentLoader.request(for: try #require(page.imageURL.flatMap(URL.init(string:))), source: nil)
                if ImagePipeline.shared.cache.containsCachedImage(for: request, caches: [.memory]) { decoded.append(index + 1) }
                ImagePipeline.shared.cache.removeCachedImage(for: request)
            }
            #expect(decoded == [3, 4], "The pages the book opens onto are ready for their leaves")
        }
    }

    private func withReader(startPage: Int, widePages: Set<Int>, printDelay: Double,
                            _ check: (ReaderPagedViewController) async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var overrides = original
        overrides["General.incognitoMode"] = true
        overrides["Reader.liveText"] = false
        overrides["Reader.splitWideImages"] = false
        overrides["Reader.pagedPageOffset"] = false
        overrides["HonbakoDebugPageImageDelay"] = printDelay
        defaults.setVolatileDomain(overrides, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }

        let chapter = HonbakoKit.Chapter(key: "shape-chapter", chapterNumber: 1, language: "en")
        var manga = HonbakoKit.Manga(sourceKey: "sumi-shape-test", key: UUID().uuidString, title: "Shape test")
        manga.chapters = [chapter]
        manga.viewer = .leftToRight
        let key = ReaderPagedSplitStore.key(manga: manga, chapter: chapter)
        defer { ReaderPagedWideStore.clear(key: key) }
        let wide = image(CGSize(width: 1200, height: 800))
        let narrow = image(CGSize(width: 400, height: 800))
        let pages: [ChapterPage] = (1...10).map { number in
            .init(sourceId: manga.sourceKey, chapterId: chapter.key, index: number - 1,
                  image: widePages.contains(number) ? wide : narrow)
        }

        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: startPage)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: UIViewController())
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        window.rootViewController = container
        container.view.frame = window.bounds
        if container.view.superview == nil { window.addSubview(container.view) }
        defer { window.rootViewController = nil }
        container.show(reader)
        window.layoutIfNeeded()
        let paged = try #require(reader.reader as? ReaderPagedViewController)
        paged.pageList.givesPages = { _ in pages }
        try await check(paged)
        reader.abandonOpening()
    }

    private func visibleHalves(of paged: ReaderPagedViewController) -> [ReaderBookWideLeafViewController] {
        let visible: [UIViewController] = paged.pager?.viewControllers ?? []
        return visible.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
            .compactMap { $0 as? ReaderBookWideLeafViewController }
    }

    private func image(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for index in 0..<60 {
                UIColor(white: CGFloat(index % 9) / 9, alpha: 1).setFill()
                context.fill(CGRect(x: CGFloat(index * 37 % Int(size.width)), y: CGFloat(index * 53 % Int(size.height)),
                                    width: 31, height: 17))
            }
        }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition(), "Reader condition did not settle")
    }
}
