@testable import Honbako
import HonbakoKit
import ImageIO
import Nuke
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
import ZIPFoundation

@MainActor
@Suite(.serialized)
struct HonbakoReaderPageViewContractTests {
    @Test("Without a source, a request carries crop, downsample and edge preparation, in that order, per setting")
    func requestProcessorsPerSetting() async throws {
        for url in [PageViewFixture.remoteURL("p/1.png"), URL(fileURLWithPath: "/tmp/honbako-contract/page.png")] {
            for crop in [false, true] {
                for downsample in [false, true] {
                    try await withOverrides(["Reader.cropBorders": crop, "Reader.downsampleImages": downsample]) {
                        let request = await PageContentLoader.request(for: url, source: nil, width: 120, scale: 3)
                        let processors = request.processors
                        var expectedCount = 1
                        if crop { expectedCount += 1 }
                        if downsample { expectedCount += 1 }
                        #expect(processors.count == expectedCount, "crop \(crop), downsample \(downsample), \(url)")
                        #expect((processors.first is MarginTrimmer) == crop)
                        let downsampler = processors.compactMap { $0 as? DownsampleProcessor }.first
                        #expect((downsampler != nil) == downsample)
                        if let downsampler {
                            #expect(downsampler.scaleFactor == 3)
                            #expect(downsampler.identifier == DownsampleProcessor(width: 120, scaleFactor: 3).identifier)
                            #expect(processors.dropLast().last is DownsampleProcessor, "Downsampling runs after cropping")
                        }
                        let edges = try #require(processors.last as? HonbakoPageEdgePreparationProcessor, "Edge preparation is always last")
                        let expected = HonbakoPageEdgePreparationProcessor(request: URLRequest(url: url), sourceKey: nil,
                            sourceVersion: nil, pageContext: nil, processors: Array(processors.dropLast()))
                        #expect(edges == expected, "The edge identity covers the request and every processor before it")
                        #expect(request.urlRequest?.url == url)
                        #expect(request.urlRequest?.allHTTPHeaderFields?.isEmpty ?? true, "Without a source the request is plain")
                    }
                }
            }
        }
    }

    @Test("Downsampling needs a positive width; without a display scale it uses the screen scale")
    func downsampleWidthAndScale() async throws {
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            let url = PageViewFixture.remoteURL("p/2.png")
            for width: CGFloat? in [nil, 0, -5] {
                let request = await PageContentLoader.request(for: url, source: nil, width: width, scale: 2)
                #expect(request.processors.count == 1, "width \(String(describing: width))")
                #expect(request.processors.first is HonbakoPageEdgePreparationProcessor)
            }
            let request = await PageContentLoader.request(for: url, source: nil, width: 50)
            let downsampler = try #require(request.processors.first as? DownsampleProcessor)
            #expect(downsampler.scaleFactor == UIScreen.main.scale)
        }
    }

    @Test("The edge identity changes with the URL and with the processors, and is stable otherwise")
    func edgeIdentity() async throws {
        func edges(_ url: URL, crop: Bool) async throws -> HonbakoPageEdgePreparationProcessor {
            var result: HonbakoPageEdgePreparationProcessor?
            try await withOverrides(["Reader.cropBorders": crop, "Reader.downsampleImages": false]) {
                result = await PageContentLoader.request(for: url, source: nil).processors.last as? HonbakoPageEdgePreparationProcessor
            }
            return try #require(result)
        }
        let first = PageViewFixture.remoteURL("p/a.png")
        let second = PageViewFixture.remoteURL("p/b.png")
        #expect(try await edges(first, crop: false) == edges(first, crop: false))
        #expect(try await edges(first, crop: false).identifier != edges(second, crop: false).identifier)
        #expect(try await edges(first, crop: false).identifier != edges(first, crop: true).identifier)
        #expect(try await edges(first, crop: false).identifier.hasPrefix("com.missingems.honbako.page-edges.v1."))
    }

    @Test("A source modifies the request of a remote page, and leaves a page on this device alone")
    func sourceRequest() async throws {
        let source = HonbakoKit.Source(key: "honbako-contract-page-view", name: "Pages", version: 2, contentRating: .safe,
                                       provider: PageViewContractRunner())
        let context: PageContext = ["token": "abc"]
        try await withOverrides(["Reader.cropBorders": true, "Reader.downsampleImages": true]) {
            let url = PageViewFixture.remoteURL("p/3.png")
            let request = await PageContentLoader.request(for: url, context: context, source: source,
                                                            width: 80, scale: 2)
            let processors = request.processors
            #expect(processors.count == 3)
            #expect(processors[0] is MarginTrimmer)
            #expect(processors[1] is DownsampleProcessor)
            let modified = await source.imageRequest(for: url, context: context)
            #expect(request.urlRequest?.url == modified.url)
            #expect(request.urlRequest?.allHTTPHeaderFields == modified.allHTTPHeaderFields,
                    "Remote requests with a source are the source's modified request")
            let edges = try #require(processors.last as? HonbakoPageEdgePreparationProcessor)
            let urlRequest = try #require(request.urlRequest)
            #expect(edges == HonbakoPageEdgePreparationProcessor(request: urlRequest, sourceKey: source.key,
                sourceVersion: source.version, pageContext: context, processors: Array(processors.dropLast())))

            let file = URL(fileURLWithPath: "/tmp/honbako-contract/local.png")
            let local = await PageContentLoader.request(for: file, context: context, source: source,
                                                          width: 80, scale: 2)
            #expect(local.urlRequest == URLRequest(url: file))
            let localEdges = try #require(local.processors.last as? HonbakoPageEdgePreparationProcessor)
            #expect(localEdges == HonbakoPageEdgePreparationProcessor(request: URLRequest(url: file), sourceKey: source.key,
                sourceVersion: source.version, pageContext: context, processors: Array(local.processors.dropLast())))
        }
    }

    @Test("With cropping and downsampling off a source still modifies remote requests")
    func plainSourceRequest() async throws {
        let source = HonbakoKit.Source(key: "honbako-contract-plain", name: "Plain", version: 3, contentRating: .safe,
                                       provider: PageViewContractRunner())
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            let url = PageViewFixture.remoteURL("p/4.png")
            let request = await PageContentLoader.request(for: url, source: source)
            #expect(request.processors.count == 1)
            #expect(request.processors.first is HonbakoPageEdgePreparationProcessor)
            let modified = await source.imageRequest(for: url, context: nil)
            #expect(request.urlRequest?.allHTTPHeaderFields == modified.allHTTPHeaderFields)
        }
    }

    @Test("Image requests use cookies for the source-selected destination")
    func rewrittenImageDestination() async throws {
        let suffix = UUID().uuidString.lowercased() + ".invalid"
        let origin = try #require(URL(string: "https://origin.\(suffix)/image"))
        let destination = try #require(URL(string: "https://cdn.\(suffix)/image"))
        let originHost = try #require(origin.host)
        let destinationHost = try #require(destination.host)
        let originalCookie = try #require(HTTPCookie(properties: [
            .domain: originHost, .path: "/", .name: "origin", .value: "private"
        ]))
        let destinationCookie = try #require(HTTPCookie(properties: [
            .domain: destinationHost, .path: "/", .name: "cdn", .value: "allowed"
        ]))
        let cookies = HTTPCookieStorage.shared
        cookies.setCookie(originalCookie)
        cookies.setCookie(destinationCookie)
        defer {
            cookies.deleteCookie(originalCookie)
            cookies.deleteCookie(destinationCookie)
        }
        let source = HonbakoKit.Source(key: "honbako-contract-cdn", name: "CDN", version: 1, contentRating: .safe,
                                       provider: PageViewContractRunner(imageDestination: destination))
        let request = await source.imageRequest(for: origin, context: nil)
        #expect(request.url == destination)
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Contract Runner")
        #expect(request.value(forHTTPHeaderField: "Cookie") == "cdn=allowed; runner=provided")
    }

    @Test("An in-memory page is shown as given when processing is skipped")
    func inMemoryPageSkippingProcessing() async throws {
        let rig = PageRig()
        defer { rig.close() }
        try await withOverrides(["Reader.cropBorders": true, "Reader.downsampleImages": true]) {
            rig.view.updateReferenceViewport(width: 50, displayScale: 2)
            let image = PageViewFixture.image(size: CGSize(width: 200, height: 300))
            let page = rig.page(index: 1, image: image)
            #expect(await rig.view.setPage(page, skipProcessing: true))
            #expect(rig.view.imageView.image === image)
            #expect(rig.status.state == .hidden)
            #expect(!rig.view.honbakoImageLoadFailed)
        }
    }

    @Test("An in-memory page is cropped and downsampled to the page width at the display scale")
    func inMemoryPageProcessing() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let image = PageViewFixture.image(size: CGSize(width: 200, height: 300))
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            rig.view.updateReferenceViewport(width: 50, displayScale: 2)
            #expect(await rig.view.setPage(rig.page(index: 1, image: image)))
            let shown = try #require(rig.view.imageView.image)
            #expect(shown.size == CGSize(width: 50, height: 75))
            #expect(shown.scale == 2)
        }
        let content = PageViewFixture.image(size: CGSize(width: 100, height: 100)) { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
            UIColor.gray.setFill(); context.fill(CGRect(x: 20, y: 30, width: 40, height: 20))
        }
        try await withOverrides(["Reader.cropBorders": true, "Reader.downsampleImages": false]) {
            let other = PageRig()
            defer { other.close() }
            #expect(await other.view.setPage(other.page(index: 2, image: content)))
            let expected = try #require(MarginTrimmer().process(content))
            #expect(other.view.imageView.image?.size == expected.size)
            #expect(other.view.imageView.image?.size != content.size)
        }
    }

    @Test("Without any page width, downsampling is skipped")
    func inMemoryPageWithoutWidth() async throws {
        let rig = PageRig(frame: .zero)
        defer { rig.close() }
        let image = PageViewFixture.image(size: CGSize(width: 200, height: 300))
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            #expect(await rig.view.setPage(rig.page(index: 1, image: image)))
            #expect(rig.view.imageView.image === image)
        }
    }

    @Test("Page width comes from the reference viewport, else the view, else its parent's view; bad viewports are ignored")
    func pageWidthPrecedence() async throws {
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            let image = PageViewFixture.image(size: CGSize(width: 400, height: 600))
            let rig = PageRig(frame: CGRect(x: 0, y: 0, width: 60, height: 90))
            defer { rig.close() }
            rig.view.updateReferenceViewport(width: 50, displayScale: 2)
            rig.view.updateReferenceViewport(width: .infinity, displayScale: 2)
            rig.view.updateReferenceViewport(width: 70, displayScale: 0)
            rig.view.updateReferenceViewport(width: -1, displayScale: 2)
            #expect(await rig.view.setPage(rig.page(index: 1, image: image)))
            #expect(rig.view.imageView.image?.size.width == 50)
            rig.view.clearReferenceViewport()
            #expect(await rig.view.setPage(rig.page(index: 2, image: image)))
            #expect(rig.view.imageView.image?.size.width == 60)

            let orphan = PageRig(frame: .zero)
            defer { orphan.close() }
            orphan.parent.view.frame = CGRect(x: 0, y: 0, width: 80, height: 120)
            #expect(await orphan.view.setPage(orphan.page(index: 3, image: image)))
            #expect(orphan.view.imageView.image?.size.width == 80)
        }
    }

    @Test("Reloading drops the cached page and bypasses the data caches")
    func reloadBypassesCaches() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = try rig.write(PageViewFixture.image(size: CGSize(width: 40, height: 40)), name: "reload.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            rig.track(await PageContentLoader.request(for: url, source: nil))
            #expect(await rig.view.setPage(rig.page(index: 1, url: url)))
            try PageViewFixture.image(size: CGSize(width: 70, height: 30)).pngData()!.write(to: url)

            let other = PageRig()
            defer { other.close() }
            #expect(await other.view.setPage(other.page(index: 1, url: url)))
            #expect(other.view.imageView.image.map(PageViewFixture.pixels) == CGSize(width: 40, height: 40),
                    "A plain load is served from the memory cache")

            #expect(await rig.view.reloadCurrentImage())
            #expect(rig.view.imageView.image.map(PageViewFixture.pixels) == CGSize(width: 70, height: 30))
            #expect(rig.status.state == .hidden)
        }
    }

    @Test("A file page loads through the shared pipeline with exactly the static request at the page width and scale")
    func filePageUsesStaticRequest() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = try rig.write(PageViewFixture.image(size: CGSize(width: 400, height: 600)), name: "file.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            rig.view.updateReferenceViewport(width: 100, displayScale: 2)
            #expect(await rig.view.setPage(rig.page(index: 1, url: url)))
            let shown = try #require(rig.view.imageView.image)
            #expect(shown.size == CGSize(width: 100, height: 150))
            #expect(shown.scale == 2)
            let request = await PageContentLoader.request(for: url, source: nil, width: 100, scale: 2)
            rig.track(request)
            #expect(ImagePipeline.shared.cache.containsCachedImage(for: request, caches: [.memory]))
            #expect(rig.status.state == .hidden)
        }
    }

    @Test("A page that grows past its processed pixel width re-requests a sharper image, keeping the old one meanwhile")
    func growingPageRefreshesResolution() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = try rig.write(PageViewFixture.image(size: CGSize(width: 400, height: 600)), name: "grow.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            rig.view.updateReferenceViewport(width: 100, displayScale: 2)
            #expect(await rig.view.setPage(rig.page(index: 1, url: url)))
            let small = try #require(rig.view.imageView.image)
            #expect(small.size.width == 100)

            rig.view.updateReferenceViewport(width: 150, displayScale: 2)
            #expect(rig.view.imageView.image === small, "The current image stays until the sharper one arrives")
            try await PageViewFixture.wait { rig.view.imageView.image?.size.width == 150 }
            let sharp = try #require(rig.view.imageView.image)
            #expect(sharp.scale == 2)
            #expect(rig.status.state == .hidden, "A refresh never shows the loading surface")
            rig.track(await PageContentLoader.request(for: url, source: nil, width: 100, scale: 2))
            rig.track(await PageContentLoader.request(for: url, source: nil, width: 150, scale: 2))

            rig.view.updateReferenceViewport(width: 150.4, displayScale: 2)
            try await PageViewFixture.settle()
            #expect(rig.view.imageView.image === sharp)
            rig.view.updateReferenceViewport(width: 80, displayScale: 2)
            try await PageViewFixture.settle()
            #expect(rig.view.imageView.image === sharp, "Shrinking never re-requests")
        }
    }

    @Test("Skipped processing or downsampling turned off never re-requests a larger image")
    func refreshNeedsProcessingAndDownsampling() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = try rig.write(PageViewFixture.image(size: CGSize(width: 400, height: 600)), name: "skip.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": true]) {
            rig.view.updateReferenceViewport(width: 100, displayScale: 2)
            #expect(await rig.view.setPage(rig.page(index: 1, url: url), skipProcessing: true))
            let first = try #require(rig.view.imageView.image)
            #expect(first.size.width == 100, "skipProcessing only affects in-memory pages; the request still downsamples")
            rig.view.updateReferenceViewport(width: 300, displayScale: 2)
            try await PageViewFixture.settle()
            #expect(rig.view.imageView.image === first)
            rig.track(await PageContentLoader.request(for: url, source: nil, width: 100, scale: 2))
        }
        let other = PageRig()
        defer { other.close() }
        let url2 = try other.write(PageViewFixture.image(size: CGSize(width: 400, height: 600)), name: "off.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            other.view.updateReferenceViewport(width: 100, displayScale: 2)
            #expect(await other.view.setPage(other.page(index: 1, url: url2)))
            let full = try #require(other.view.imageView.image)
            #expect(PageViewFixture.pixels(full).width == 400)
            other.view.updateReferenceViewport(width: 300, displayScale: 2)
            try await PageViewFixture.settle()
            #expect(other.view.imageView.image === full)
            other.track(await PageContentLoader.request(for: url2, source: nil))
        }
    }

    @Test("An archive image entry is extracted to the session folder and loaded like a file page")
    func archiveImageEntry() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let png = try #require(PageViewFixture.image(size: CGSize(width: 60, height: 90)).pngData())
        let archive = try rig.zip(name: "chapter.cbz", entries: [("pages/001.png", png)])
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            #expect(await rig.view.setPage(rig.page(index: 1, zipURL: archive, path: "pages/001.png")))
            #expect(rig.view.imageView.image.map(PageViewFixture.pixels) == CGSize(width: 60, height: 90))
            #expect(rig.status.state == .hidden)
        }
    }

    @Test("An archive text entry (any case of .txt) becomes a markdown text page")
    func archiveTextEntry() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let archive = try rig.zip(name: "novel.cbz", entries: [("chapter/Notes.TXT", Data("# Hello\n\nText".utf8)),
                                                              ("bad.txt", Data([0xFF, 0xFE, 0xFD]))])
        #expect(await rig.view.setPage(rig.page(index: 1, zipURL: archive, path: "chapter/Notes.TXT")))
        #expect(rig.view.imageView.image == nil)
        #expect(rig.textHost != nil)
        #expect(rig.textHost?.view.superview === rig.view)
        #expect(rig.status.state == .hidden)

        let other = PageRig()
        defer { other.close() }
        #expect(await other.view.setPage(other.page(index: 2, zipURL: archive, path: "bad.txt")) == false,
                "A text entry that is not UTF-8 fails")
        #expect(other.view.honbakoImageLoadFailed)
    }

    @Test("A missing archive entry or archive fails and shows the failure surface")
    func archiveFailure() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let archive = try rig.zip(name: "chapter.cbz", entries: [("001.png", Data([1, 2, 3]))])
        #expect(await rig.view.setPage(rig.page(index: 1, zipURL: archive, path: "002.png")) == false)
        #expect(rig.view.honbakoImageLoadFailed)
        #expect(rig.status.state == .failed)
        #expect(rig.view.subviews.last === rig.status, "The failure surface is brought to the front")
    }

    @Test("A text page is hosted as markdown inside the page view and its parent")
    func textPage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        #expect(await rig.view.setPage(rig.page(index: 1, text: "Some *text*")))
        let host = try #require(rig.textHost)
        #expect(host.view.superview === rig.view)
        #expect(host.rootView.style.size == 18)
        #expect(rig.view.imageView.image == nil)
        #expect(rig.status.state == .hidden)
        #expect(!rig.view.honbakoImageLoadFailed)
    }

    @Test("A page without any content fails")
    func emptyPage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        #expect(await rig.view.setPage(ChapterPage(sourceId: "x", chapterId: "c", index: 0)) == false)
        #expect(rig.view.honbakoImageLoadFailed)
        #expect(rig.status.state == .failed)
    }

    @Test("A text page's hosting view and child controller are removed by a later in-memory or URL page")
    func textHostLifetime() async throws {
        let rig = PageRig()
        defer { rig.close() }
        #expect(await rig.view.setPage(rig.page(index: 1, text: "Words")))
        let host = try #require(rig.textHost)
        #expect(await rig.view.setPage(rig.page(index: 2, image: PageViewFixture.image(size: CGSize(width: 10, height: 10))),
                                       skipProcessing: true))
        #expect(host.view.superview == nil, "An in-memory page removes the text view instead of drawing under it")
        #expect(!rig.parent.children.contains { $0 === host }, "The hosting controller leaves its parent")

        #expect(await rig.view.setPage(rig.page(index: 3, text: "More words")))
        let second = try #require(rig.textHost)
        #expect(second !== host)
        #expect(second.view.superview === rig.view)
        let url = try rig.write(PageViewFixture.image(size: CGSize(width: 20, height: 20)), name: "after-text.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            #expect(await rig.view.setPage(rig.page(index: 4, url: url)))
            rig.track(await PageContentLoader.request(for: url, source: nil))
        }
        #expect(second.view.superview == nil)
        #expect(!rig.parent.children.contains { $0 === second })
        #expect(rig.textHost == nil)
    }

    @Test("Clearing the page while a load is in flight cancels it without a failure")
    func clearingCancelsInFlightLoad() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = try rig.write(PageViewFixture.image(size: CGSize(width: 50, height: 50)), name: "inflight.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            var began = false
            rig.view.onReferenceContentChanged = { began = true }
            let load = Task { await rig.view.setPage(rig.page(index: 1, url: url)) }
            while !began { await Task.yield() }
            rig.view.setPageImage(nil)
            #expect(await load.value == false)
            #expect(rig.view.imageView.image == nil)
            #expect(!rig.view.honbakoImageLoadFailed)
            #expect(rig.status.state == .loading)
            #expect(!rig.status.isHidden)
            rig.track(await PageContentLoader.request(for: url, source: nil))
        }
    }

    @Test("A cleared archive load cannot finish after the clear")
    func clearingCancelsArchiveLoad() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let png = try #require(PageViewFixture.image(size: CGSize(width: 30, height: 30)).pngData())
        let archive = try rig.zip(name: "late.cbz", entries: [("001.png", png)])
        var began = false
        rig.view.onReferenceContentChanged = { began = true }
        let load = Task { await rig.view.setPage(rig.page(index: 1, zipURL: archive, path: "001.png")) }
        while !began { await Task.yield() }
        rig.view.setPageImage(nil)
        #expect(await load.value == false)
        try await PageViewFixture.settle()
        #expect(rig.view.imageView.image == nil)
        #expect(!rig.view.honbakoImageLoadFailed)
    }

    @Test("An older load cannot replace the page that superseded it")
    func staleLoadCannotWin() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let first = try rig.write(PageViewFixture.image(size: CGSize(width: 200, height: 300)), name: "a.png")
        let second = try rig.write(PageViewFixture.image(size: CGSize(width: 120, height: 80)), name: "b.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            var began = false
            rig.view.onReferenceContentChanged = { began = true }
            let stale = Task { await rig.view.setPage(rig.page(index: 1, url: first)) }
            while !began { await Task.yield() }
            rig.view.onReferenceContentChanged = nil
            rig.view.setPageImage(nil)
            #expect(await rig.view.setPage(rig.page(index: 2, url: second)))
            #expect(await stale.value == false)
            try await PageViewFixture.settle()
            #expect(rig.view.imageView.image.map(PageViewFixture.pixels) == CGSize(width: 120, height: 80))
            rig.track(await PageContentLoader.request(for: first, source: nil))
            rig.track(await PageContentLoader.request(for: second, source: nil))
        }
    }

    @Test("A failed load over a shown image keeps that image and shows no failure")
    func failureOverShownImage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let shown = PageViewFixture.image(size: CGSize(width: 20, height: 30))
        rig.view.setPageImage(shown)
        let missing = rig.directory.appendingPathComponent("gone.png")
        #expect(await rig.view.setPage(rig.page(index: 4, url: missing)) == false)
        #expect(rig.view.imageView.image === shown, "Pinned: the previous image stays on screen for the failed page")
        #expect(!rig.view.honbakoImageLoadFailed)
        #expect(rig.status.state != .failed)
    }

    @Test("Without a retry handler, the failure surface's retry reloads the current page")
    func retryReloadsCurrentPage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = rig.directory.appendingPathComponent("later.png")
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            #expect(await rig.view.setPage(rig.page(index: 1, url: url)) == false)
            #expect(rig.status.state == .failed)
            #expect(rig.status.accessibilityIdentifier == "Honbako.Reader.Page.Error")
            try PageViewFixture.image(size: CGSize(width: 40, height: 40)).pngData()!.write(to: url)
            let retry = try #require(PageViewFixture.descendants(rig.status).compactMap { $0 as? UIButton }
                .first { $0.accessibilityIdentifier == "Honbako.Reader.Page.Retry" })
            retry.sendActions(for: .touchUpInside)
            #expect(rig.status.state == .loading)
            try await PageViewFixture.wait { rig.view.imageView.image != nil }
            #expect(!rig.view.honbakoImageLoadFailed)
            #expect(rig.status.state == .hidden)
            let request = await PageContentLoader.request(for: url, source: nil)
            rig.track(request)
        }
    }

    @Test("With a retry handler, the failure surface calls it instead of reloading")
    func retryUsesHandler() async throws {
        let rig = PageRig()
        defer { rig.close() }
        var retries = 0
        rig.view.honbakoRetryPage = { retries += 1 }
        #expect(await rig.view.setPage(ChapterPage(sourceId: "x", chapterId: "c", index: 0)) == false)
        let retry = try #require(PageViewFixture.descendants(rig.status).compactMap { $0 as? UIButton }.first)
        retry.sendActions(for: .touchUpInside)
        #expect(retries == 1)
        #expect(rig.status.state == .loading, "The surface returns to loading before the handler runs")
        #expect(rig.view.honbakoImageLoadFailed, "The failure flag stays until the next load begins")
    }

    @Test("Beginning a load clears the failure and shows the loading surface only when no image is shown")
    func beginImageLoad() async throws {
        let rig = PageRig()
        defer { rig.close() }
        #expect(await rig.view.setPage(ChapterPage(sourceId: "x", chapterId: "c", index: 0)) == false)
        #expect(rig.view.honbakoImageLoadFailed)
        rig.view.honbakoBeginImageLoad()
        #expect(!rig.view.honbakoImageLoadFailed)
        #expect(rig.status.state == .loading)

        rig.view.setPageImage(PageViewFixture.image(size: CGSize(width: 10, height: 10)))
        #expect(rig.status.state == .hidden)
        rig.view.honbakoBeginImageLoad()
        #expect(rig.status.state == .hidden)
    }

    @Test("Clearing the image bumps the load, shows loading and resets the reveal")
    func clearingImage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        rig.view.setPageImage(PageViewFixture.image(size: CGSize(width: 10, height: 10)))
        #expect(rig.status.state == .hidden)
        rig.view.setPageImage(nil)
        #expect(rig.status.state == .loading)
        #expect(!rig.status.isHidden)
        #expect(rig.view.imageView.alpha == 1)
        #expect(rig.view.gifData == nil)
        #expect(!rig.view.honbakoIsImageReady)
    }

    @Test("Subview order: loading below the edge bands at first, directly below the image once shown, frontmost on failure")
    func subviewOrder() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let view = rig.view
        #expect(view.subviews.count == 3)
        #expect(view.subviews[0] === rig.status)
        #expect(view.subviews[1] is HonbakoPageEdgeBackgroundView)
        #expect(view.subviews[2] === view.imageView)

        let imageChildren = view.imageView.subviews
        #expect(imageChildren.count == 6)
        #expect(imageChildren[0] === view.honbakoSharperPage && imageChildren[0].isHidden)
        #expect(type(of: imageChildren[1]) == UIImageView.self && imageChildren[1].isHidden)
        #expect(type(of: imageChildren[2]) == UIImageView.self && imageChildren[2].isHidden)
        #expect(imageChildren[3] is ReaderPaperTextureView)
        #expect(imageChildren[4] is HonbakoInlineJapaneseOverlayView)
        #expect(imageChildren[5] is HonbakoPageCoachingOverlayView)

        view.setPageImage(PageViewFixture.image(size: CGSize(width: 10, height: 10)))
        let index = try #require(view.subviews.firstIndex { $0 === rig.status })
        #expect(view.subviews[index + 1] === view.imageView)
        #expect(view.subviews[index - 1] is HonbakoPageEdgeBackgroundView)

        let failing = PageRig()
        defer { failing.close() }
        #expect(await failing.view.setPage(ChapterPage(sourceId: "x", chapterId: "c", index: 0)) == false)
        #expect(failing.view.subviews.last === failing.status)
    }

    @Test("The image fills the width when that fits, else the height, centred")
    func imageFrames() async throws {
        let rig = PageRig(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        defer { rig.close() }
        rig.view.setPageImage(PageViewFixture.image(size: CGSize(width: 200, height: 300)))
        rig.view.layoutIfNeeded()
        #expect(rig.view.imageView.frame == CGRect(x: 0, y: 75, width: 300, height: 450))

        rig.view.setPageImage(PageViewFixture.image(size: CGSize(width: 200, height: 800)))
        rig.view.layoutIfNeeded()
        #expect(rig.view.imageView.frame == CGRect(x: 75, y: 0, width: 150, height: 600))
    }

    @Test("Fit keeps the content frame; fill trims verified white margins once detection finishes")
    func fillWidthContentFrame() async throws {
        let rig = PageRig(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        defer { rig.close() }
        let image = PageViewFixture.marginImage()
        let original = CGRect(x: 0, y: 0, width: 300, height: 600)
        try await withOverrides(["Reader.pageSizing": "fit"]) {
            rig.view.setPageImage(image)
            #expect(rig.view.contentFrameForPageSizing(original, sizing: .fit) == original)
            #expect(rig.view.contentFrameForPageSizing(original) == original, "The stored setting decides when no sizing is given")
            #expect(rig.view.contentFrameForPageSizing(original, sizing: .fill) == original,
                    "The first fill query starts detection and answers with the whole image")
            let expected = ReaderVerticalContentBounds.detect(in: try #require(image.cgImage)).frame(in: original)
            #expect(expected != original)
            try await PageViewFixture.wait { rig.view.contentFrameForPageSizing(original, sizing: .fill) == expected }
            #expect(rig.view.contentFrameForPageSizing(original, sizing: .fit) == original)

            rig.view.setPageImage(PageViewFixture.marginImage())
            #expect(rig.view.contentFrameForPageSizing(original, sizing: .fill) == original,
                    "A new image resets the bounds and detection starts again")
            try await PageViewFixture.wait { rig.view.contentFrameForPageSizing(original, sizing: .fill) == expected }
        }
        try await withOverrides(["Reader.pageSizing": "fill"]) {
            let other = PageRig()
            defer { other.close() }
            other.view.setPageImage(image)
            try await PageViewFixture.wait { other.view.contentFrameForPageSizing(original, sizing: .fit) == original
                && other.view.contentFrameForPageSizing(original) != original }
            #expect(other.view.contentFrameForPageSizing(original) != original,
                    "With fill stored, showing an image starts detection by itself")
        }
    }

    @Test("Images that are not upright are never trimmed")
    func fillNeedsUprightImage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let upright = PageViewFixture.marginImage()
        let rotated = UIImage(cgImage: try #require(upright.cgImage), scale: 1, orientation: .right)
        rig.view.setPageImage(rotated)
        let original = CGRect(x: 0, y: 0, width: 300, height: 600)
        _ = rig.view.contentFrameForPageSizing(original, sizing: .fill)
        try await PageViewFixture.settle()
        #expect(rig.view.contentFrameForPageSizing(original, sizing: .fill) == original)
    }

    @Test("An animated GIF keeps its data, is never trimmed and is not offered to the Japanese guide")
    func gifPage() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let url = rig.directory.appendingPathComponent("anim.gif")
        try PageViewFixture.gifData().write(to: url)
        try await withOverrides(["Reader.cropBorders": false, "Reader.downsampleImages": false]) {
            #expect(await rig.view.setPage(rig.page(index: 1, url: url)))
            rig.track(await PageContentLoader.request(for: url, source: nil))
            #expect(rig.view.gifData != nil)
            #expect(rig.japanese.mirrored("image", as: UIImage.self) == nil)
            let original = CGRect(x: 0, y: 0, width: 300, height: 600)
            _ = rig.view.contentFrameForPageSizing(original, sizing: .fill)
            try await PageViewFixture.settle()
            #expect(rig.view.contentFrameForPageSizing(original, sizing: .fill) == original)
            rig.view.setPageImage(nil)
            #expect(rig.view.gifData == nil)
        }
    }

    @Test("Splitting halves the bitmap and keeps scale and orientation")
    func cutDownTheMiddle() throws {
        let rig = PageRig()
        defer { rig.close() }
        #expect(rig.view.cutDownTheMiddle() == nil)
        let image = PageViewFixture.image(size: CGSize(width: 200, height: 300))
        rig.view.setPageImage(image)
        let halves = try #require(rig.view.cutDownTheMiddle())
        #expect(halves.left.size == CGSize(width: 100, height: 300))
        #expect(halves.right.size == CGSize(width: 100, height: 300))
        #expect(halves.left.scale == image.scale)
    }

    @Test("Reloading with no page does nothing")
    func reloadWithoutPage() async {
        let rig = PageRig()
        defer { rig.close() }
        #expect(await rig.view.reloadCurrentImage() == false)
    }

    @Test("The Japanese guide is enabled only when asked for and sees the shown still image")
    func japaneseOverlay() async throws {
        let rig = PageRig()
        defer { rig.close() }
        let image = PageViewFixture.image(size: CGSize(width: 200, height: 300))
        var page = rig.page(index: 1, image: image)
        rig.view.configureJapaneseLearning(enabled: true, onSelect: nil)
        #expect(rig.japanese.mirrored("enabled", as: Bool.self) == false, "No page yet")
        #expect(await rig.view.setPage(page, skipProcessing: true))
        #expect(rig.japanese.mirrored("enabled", as: Bool.self) == true, "Whatever language the chapter says it is in")
        #expect(rig.japanese.mirrored("image", as: UIImage.self) === image)

        page.index = 2
        #expect(await rig.view.setPage(page, skipProcessing: true))
        #expect(rig.japanese.mirrored("enabled", as: Bool.self) == true)
        rig.view.configureJapaneseLearning(enabled: false, onSelect: nil)
        #expect(rig.japanese.mirrored("enabled", as: Bool.self) == false)
        #expect(rig.japanese.isHidden)

        rig.view.setJapaneseLearningVisible(true)
        #expect(rig.japanese.mirrored("pageVisible", as: Bool.self) == true)
        rig.view.setPageImage(nil)
        #expect(rig.japanese.mirrored("image", as: UIImage.self) == nil)
    }

    @Test("Page coaching sees the page only once its image is fully revealed")
    func coachingOverlay() async throws {
        let rig = PageRig()
        defer { rig.close() }
        #expect(rig.coaching.mirrored("page", as: ChapterPage.self) == nil)
        let page = rig.page(index: 3, image: PageViewFixture.image(size: CGSize(width: 20, height: 20)))
        #expect(await rig.view.setPage(page, skipProcessing: true))
        #expect(rig.coaching.mirrored("page", as: ChapterPage.self)?.key == page.key)
        rig.view.setPageImage(nil)
        #expect(rig.coaching.mirrored("page", as: ChapterPage.self) == nil)
        #expect(rig.coaching.isHidden)
    }

    @Test("Overlays and paper texture follow the aspect-fit image frame; the texture shows only with an image")
    func overlayFrames() async throws {
        let rig = PageRig(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        defer { rig.close() }
        let texture = try #require(rig.view.imageView.subviews.compactMap { $0 as? ReaderPaperTextureView }.first)
        rig.view.layoutIfNeeded()
        #expect(texture.isHidden)
        let image = PageViewFixture.image(size: CGSize(width: 200, height: 300))
        rig.view.setPageImage(image)
        rig.view.setNeedsLayout()
        rig.view.layoutIfNeeded()
        let fit = ReaderPageSizingGeometry.aspectFitFrame(imageSize: image.size, in: rig.view.imageView.bounds)
        #expect(fit.width > 0)
        #expect(texture.frame == fit)
        #expect(!texture.isHidden)
        #expect(rig.japanese.frame == fit)
        #expect(rig.coaching.frame == fit)
        rig.view.setPageImage(nil)
        #expect(texture.isHidden)
    }

    @Test("Live text and dictionary overlays are inert: nothing installs an analysis interaction or recognizer")
    func liveTextIsInert() async throws {
        let rig = PageRig()
        defer { rig.close() }
        rig.view.setPageImage(PageViewFixture.image(size: CGSize(width: 20, height: 20)))
        try await PageViewFixture.settle()
        #expect(rig.view.imageView.interactions.isEmpty)
        #expect(rig.view.imageView.gestureRecognizers?.isEmpty ?? true)
    }

    private func withOverrides(_ values: [String: Any], _ body: () async throws -> Void) async rethrows {
        let defaults = UserDefaults.standard
        let saved = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        defaults.setVolatileDomain(saved.merging(values) { _, new in new }, forName: UserDefaults.argumentDomain)
        try await body()
    }
}

@MainActor
private final class PageRig {
    let parent = UIViewController()
    let store = ReaderTemporaryPageStore()
    let view: ReaderPageView
    let directory: URL
    private var requests: [ImageRequest] = []

    init(frame: CGRect = CGRect(x: 0, y: 0, width: 300, height: 600)) {
        view = ReaderPageView(parent: parent, temporaryPageStore: store)
        view.frame = frame
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("honbako-page-view-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var status: HonbakoPageImageLoadingView { view.subviews.compactMap { $0 as? HonbakoPageImageLoadingView }.first! }
    var japanese: HonbakoInlineJapaneseOverlayView {
        view.imageView.subviews.compactMap { $0 as? HonbakoInlineJapaneseOverlayView }.first!
    }
    var coaching: HonbakoPageCoachingOverlayView {
        view.imageView.subviews.compactMap { $0 as? HonbakoPageCoachingOverlayView }.first!
    }
    var textHost: UIHostingController<MarkdownView>? {
        parent.children.compactMap { $0 as? UIHostingController<MarkdownView> }.first
    }

    func page(index: Int, image: UIImage) -> ChapterPage {
        ChapterPage(sourceId: "honbako-contract", chapterId: chapter, index: index, image: image)
    }

    func page(index: Int, url: URL) -> ChapterPage {
        ChapterPage(sourceId: "honbako-contract", chapterId: chapter, index: index, imageURL: url.absoluteString)
    }

    func page(index: Int, zipURL: URL, path: String) -> ChapterPage {
        ChapterPage(sourceId: "honbako-contract", chapterId: chapter, index: index, imageURL: path, zipURL: zipURL.absoluteString)
    }

    func page(index: Int, text: String) -> ChapterPage {
        ChapterPage(sourceId: "honbako-contract", chapterId: chapter, index: index, text: text)
    }

    private lazy var chapter = "chapter-\(UUID().uuidString)"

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
            if let url = request.url { ImagePipeline.shared.cache.removeCachedData(for: ImageRequest(url: url)) }
        }
        view.setPageImage(nil)
        try? FileManager.default.removeItem(at: directory)
        let store = store
        Task { await store.removeAll() }
    }
}

private struct PageViewContractRunner: SourceProvider {
    struct Failure: Error {}
    var imageDestination: URL?

    func pictureRequest(url: String, context: HonbakoKit.PageContext?) async throws -> URLRequest {
        guard let destination = imageDestination ?? URL(string: url) else { throw Failure() }
        var request = URLRequest(url: destination)
        if imageDestination != nil {
            request.setValue("Contract Runner", forHTTPHeaderField: "User-Agent")
            request.setValue("runner=provided", forHTTPHeaderField: "Cookie")
        }
        return request
    }

    func searchBooks(query: String?, page: Int, filters: [HonbakoKit.FilterValue]) async throws -> HonbakoKit.BookBatch {
        throw Failure()
    }

    func refreshBook(manga: HonbakoKit.Manga, needsDetails: Bool, needsChapters: Bool) async throws -> HonbakoKit.Manga {
        throw Failure()
    }

    func loadPages(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) async throws -> [HonbakoKit.Page] {
        throw Failure()
    }
}

private extension NSObject {
    func mirrored<T>(_ name: String, as type: T.Type) -> T? {
        Mirror(reflecting: self).children.first { $0.label == name }?.value as? T
    }
}

private enum PageViewFixture {
    static func remoteURL(_ path: String) -> URL {
        URL(string: "https://page-view-fixture.invalid/\(path)")!
    }

    static func pixels(_ image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    static func image(size: CGSize, draw: ((UIGraphicsImageRendererContext) -> Void)? = nil) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            if let draw {
                draw(context)
            } else {
                UIColor.gray.setFill()
                context.fill(CGRect(origin: .zero, size: size))
            }
        }
    }

    static func marginImage() -> UIImage {
        image(size: CGSize(width: 400, height: 800)) { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 400, height: 800))
            UIColor.black.setFill(); context.fill(CGRect(x: 40, y: 100, width: 320, height: 600))
        }
    }

    static func gifData() throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        for color in [UIColor.red, UIColor.blue] {
            let frame = image(size: CGSize(width: 20, height: 30)) { context in
                color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 20, height: 30))
            }
            CGImageDestinationAddImage(destination, try #require(frame.cgImage),
                [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func descendants(_ view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    @MainActor
    static func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    static func settle() async throws {
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(60))
            await Task.yield()
        }
    }
}
