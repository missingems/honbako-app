@testable import Honbako
import CoreGraphics
import Foundation
import HonbakoKit
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers

@MainActor
@Suite(.serialized) struct HonbakoPanelFlowStateTests {
    private func rig() -> ZoomRig {
        ZoomRig(sizing: .fit, content: CGSize(width: 400, height: 600), page: CGRect(x: 0, y: 0, width: 400, height: 600))
    }

    @Test func aResizeEndsTheFitAndSaysSoOnce() {
        let zoom = rig().zoom
        #expect(zoom.fitPanel(CGRect(x: 0, y: 0, width: 200, height: 150), scale: 2, animated: false))
        #expect(zoom.isPanelFitted)
        var ended = 0
        zoom.onPanelFitEnded = { ended += 1 }
        zoom.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        zoom.updatePageSizing(resetZoom: true)
        #expect(!zoom.isPanelFitted)
        #expect(ended == 1)
        zoom.updatePageSizing(resetZoom: true)
        #expect(ended == 1, "Told once, then forgotten")
    }

    @Test func endingTheFitSaysSo() {
        let zoom = rig().zoom
        zoom.fitPanel(CGRect(x: 200, y: 300, width: 200, height: 150), scale: 2, animated: false)
        var ended = false
        zoom.onPanelFitEnded = { ended = true }
        zoom.endPanelFit(animated: false)
        #expect(ended)
        #expect(!zoom.isPanelFitted)
        #expect(zoom.zoomScale == zoom.baselineZoomScale)
    }

    @Test func movingBetweenPanelsKeepsTheFit() {
        let zoom = rig().zoom
        zoom.fitPanel(CGRect(x: 0, y: 0, width: 200, height: 150), scale: 2, animated: false)
        var ended = false
        zoom.onPanelFitEnded = { ended = true }
        zoom.fitPanel(CGRect(x: 200, y: 0, width: 200, height: 150), scale: 2, animated: false)
        #expect(!ended)
        #expect(zoom.isPanelFitted)
    }

    @Test func aPageLeavingItsPanelEarlyIsNeverSmallerThanWhole() async throws {
        let zoom = rig().zoom
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.addSubview(zoom)
        window.isHidden = false
        defer { window.isHidden = true }
        let page = try #require(zoom.zoomView)
        window.layoutIfNeeded()
        let whole = page.frame.width
        zoom.fitPanel(CGRect(x: 200, y: 300, width: 200, height: 150), scale: 2, animated: true, duration: 0.75)
        try await Task.sleep(for: .milliseconds(120))
        let leaving = zoom.endPanelFit(animated: true, duration: 0.4)
        #expect(leaving >= 0.75)
        let end = ContinuousClock.now.advanced(by: .seconds(leaving))
        var narrowest = CGFloat.infinity, widest: CGFloat = 0
        while ContinuousClock.now < end {
            try await Task.sleep(for: .milliseconds(8))
            let width = page.layer.presentation()?.frame.width ?? whole
            narrowest = min(narrowest, width)
            widest = max(widest, width)
        }
        #expect(narrowest >= whole - 0.5)
        #expect(widest > whole + 1, "It was on its way in")
        try await Task.sleep(for: .milliseconds(100))
        zoom.fitPanel(CGRect(x: 200, y: 300, width: 200, height: 150), scale: 2, animated: false)
        #expect(zoom.endPanelFit(animated: true, duration: 0.4) == 0.4)
    }

    @Test(arguments: [2.0, 1.0]) func aPageLeavingItsPanelIsWholeBeforeItTurnsHoweverBusyThePhone(scale: Double) async throws {
        let zoom = rig().zoom
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.addSubview(zoom)
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let rest = zoom.contentOffset
        zoom.fitPanel(CGRect(x: 200, y: 300, width: 200, height: 150), scale: scale, animated: false)
        try await Task.sleep(for: .milliseconds(50))
        let leaving = zoom.endPanelFit(animated: true, duration: 0.4)
        let clock = ContinuousClock.now + .seconds(leaving)
        Thread.sleep(forTimeInterval: 0.25)
        try await Task.sleep(until: clock, clock: .continuous)
        #expect(offRest(zoom, rest) > 5, "The clock alone is early")
        await zoom.panelGlideEnds(after: 0)
        #expect(offRest(zoom, rest) < 0.5)
    }

    private func offRest(_ zoom: ZoomableScrollView, _ rest: CGPoint) -> CGFloat {
        guard let shown = zoom.layer.presentation()?.bounds.origin else { return 0 }
        return hypot(shown.x - rest.x, shown.y - rest.y)
    }

    @Test func aPageThatCannotZoomIsNotFitted() {
        let zoom = ZoomableScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        #expect(!zoom.fitPanel(CGRect(x: 0, y: 0, width: 100, height: 100), scale: 2, animated: false))
        #expect(!zoom.isPanelFitted)
    }

    @Test func heldSidewaysTheBookReadsAsAlwaysAndPanelsWait() async throws {
        let reader = ReaderViewController(source: nil, manga: .init(sourceKey: "t", key: "sideways", title: "T"), chapter: .init(key: "c"), startPage: 1)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 450, height: 700))
        window.rootViewController = reader
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        func turn(_ size: CGSize) async throws {
            window.frame.size = size
            for _ in 0..<10 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        }
        try await turn(CGSize(width: 450, height: 700))
        let paged = try #require(reader.reader as? ReaderPagedViewController)
        #expect(reader.honbakoOffersPanels)
        reader.controls.panelsOn = true
        #expect(reader.honbakoPanelsAreOn)
        try await turn(CGSize(width: 1000, height: 700))
        #expect(paged.pairsPages, "Both pages, whatever was started upright")
        #expect(!reader.honbakoOffersPanels && !reader.honbakoPanelsAreOn && reader.controls.panelsWait)
        #expect(!reader.honbakoStepPanels(forward: true), "A key turns the page, as it always does")
        #expect(!reader.honbakoIsPanelSideTap(at: CGPoint(x: 990, y: 350)))
        reader.honbakoStartPanels()
        #expect(!reader.honbakoPanelsAreOn, "There is nothing to start")
        try await turn(CGSize(width: 450, height: 700))
        #expect(reader.honbakoPanelsAreOn && !reader.controls.panelsWait, "Upright again it goes on")
        reader.honbakoStopPanels()
        #expect(!reader.honbakoPanelsAreOn)
    }

    @Test func aKeyLeavesPanelByPanelsOwnTurnAlone() {
        let reader = ReaderViewController(source: nil, manga: .init(sourceKey: "t", key: "k", title: "T"), chapter: .init(key: "c"), startPage: 1)
        reader.loadViewIfNeeded()
        reader.controls.panelsOn = true
        reader.controls.panelOwnTurn = true
        #expect(!reader.honbakoStepPanels(forward: true))
    }

    private static func drawn(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        return context.makeImage()!
    }

    private static func file(_ image: CGImage, orientation: Int? = nil) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("panel-\(UUID().uuidString).jpg")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        let properties: [CFString: Any] = orientation.map { [kCGImagePropertyOrientation: $0] } ?? [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return url
    }

    @Test func theFileStandsInForASmallerCopyOfItself() throws {
        let url = try Self.file(Self.drawn(width: 800, height: 1200))
        defer { try? FileManager.default.removeItem(at: url) }
        let shown = Self.drawn(width: 401, height: 601)
        let source = HonbakoPanelImages.sourceImage(file: url, shown: shown)
        #expect(source.width == 800 && source.height == 1200)
    }

    @Test func aCroppedPageKeepsTheShownImage() throws {
        let url = try Self.file(Self.drawn(width: 800, height: 1200))
        defer { try? FileManager.default.removeItem(at: url) }
        let shown = Self.drawn(width: 400, height: 596)
        #expect(HonbakoPanelImages.sourceImage(file: url, shown: shown) === shown)
        let half = Self.drawn(width: 400, height: 1200)
        #expect(HonbakoPanelImages.sourceImage(file: url, shown: half) === half)
    }

    @Test func aRotatedFileKeepsTheShownImage() throws {
        let url = try Self.file(Self.drawn(width: 800, height: 1200), orientation: 6)
        defer { try? FileManager.default.removeItem(at: url) }
        let shown = Self.drawn(width: 400, height: 600)
        #expect(HonbakoPanelImages.sourceImage(file: url, shown: shown) === shown)
    }

    @Test func noFileOrAMissingFileKeepsTheShownImage() {
        let shown = Self.drawn(width: 400, height: 600)
        #expect(HonbakoPanelImages.sourceImage(file: nil, shown: shown) === shown)
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("panel-missing-\(UUID().uuidString).jpg")
        #expect(HonbakoPanelImages.sourceImage(file: missing, shown: shown) === shown)
    }

    @Test func samePictureAllowsRoundingOnly() {
        let shown = Self.drawn(width: 1179, height: 1665)
        #expect(HonbakoPanelImages.isSamePicture(width: 1400, height: 1977, as: shown))
        #expect(!HonbakoPanelImages.isSamePicture(width: 1400, height: 1960, as: shown))
        #expect(!HonbakoPanelImages.isSamePicture(width: 700, height: 1977, as: shown))
    }

    @Test func theSharpCropReportsTheRectItCovers() throws {
        let source = Self.drawn(width: 1000, height: 1000)
        let panel = CGRect(x: 0.1003, y: 0.2007, width: 0.3001, height: 0.2994)
        let crisp = try #require(HonbakoPanelImages.crispPanel(panel, of: source, targetPixels: CGSize(width: 100, height: 100)))
        #expect(crisp.unitRect.contains(panel))
        let pixels = CGRect(x: crisp.unitRect.minX * 1000, y: crisp.unitRect.minY * 1000,
                            width: crisp.unitRect.width * 1000, height: crisp.unitRect.height * 1000)
        #expect(abs(pixels.minX - pixels.minX.rounded()) < 0.001 && abs(pixels.maxY - pixels.maxY.rounded()) < 0.001)
        #expect(crisp.image.width == Int(pixels.width.rounded()) && crisp.image.height == Int(pixels.height.rounded()))
    }

    @Test func aSliverOfAPageIsReadWhole() {
        let sliver = Self.drawn(width: 16000, height: 32)
        #expect(HonbakoPanelDetector.makeGrid(from: sliver) == nil)
        #expect(HonbakoPanelDetector.detect(in: sliver, rightToLeft: true).isEmpty)
        let tall = Self.drawn(width: 32, height: 16000)
        #expect(HonbakoPanelDetector.detect(in: tall, rightToLeft: false).isEmpty)
    }
}
