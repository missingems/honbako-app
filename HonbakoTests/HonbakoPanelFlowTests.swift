@testable import Honbako
import CoreGraphics
import Foundation
import ImageIO
import Testing

@Suite struct HonbakoPanelFlowTests {
    private static func page(panels: [CGRect], ovals: [CGRect] = [], width: Int = 600, height: Int = 900) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func flip(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * CGFloat(width), y: (1 - r.maxY) * CGFloat(height),
                   width: r.width * CGFloat(width), height: r.height * CGFloat(height))
        }
        for panel in panels {
            context.setFillColor(CGColor(gray: 0.6, alpha: 1))
            context.fill(flip(panel))
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(4)
            context.stroke(flip(panel).insetBy(dx: 2, dy: 2))
        }
        for oval in ovals {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillEllipse(in: flip(oval))
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(3)
            context.strokeEllipse(in: flip(oval).insetBy(dx: 2, dy: 2))
        }
        return context.makeImage()!
    }

    private static func matches(_ found: [CGRect], _ expected: [CGRect], tolerance: CGFloat = 0.02) -> Bool {
        found.count == expected.count && zip(found, expected).allSatisfy { a, b in
            abs(a.minX - b.minX) < tolerance && abs(a.minY - b.minY) < tolerance
                && abs(a.maxX - b.maxX) < tolerance && abs(a.maxY - b.maxY) < tolerance
        }
    }

    private static let grid = [
        CGRect(x: 0.05, y: 0.05, width: 0.42, height: 0.42), CGRect(x: 0.53, y: 0.05, width: 0.42, height: 0.42),
        CGRect(x: 0.05, y: 0.53, width: 0.42, height: 0.42), CGRect(x: 0.53, y: 0.53, width: 0.42, height: 0.42)
    ]

    @Test func gridReadsRightToLeftForManga() {
        let found = HonbakoPanelDetector.detect(in: Self.page(panels: Self.grid), rightToLeft: true)
        #expect(Self.matches(found, [Self.grid[1], Self.grid[0], Self.grid[3], Self.grid[2]]))
    }

    @Test func gridReadsLeftToRightForComics() {
        let found = HonbakoPanelDetector.detect(in: Self.page(panels: Self.grid), rightToLeft: false)
        #expect(Self.matches(found, Self.grid))
    }

    @Test func tallPanelIsItsOwnColumn() {
        let tall = CGRect(x: 0.55, y: 0.05, width: 0.4, height: 0.9)
        let top = CGRect(x: 0.05, y: 0.05, width: 0.44, height: 0.42)
        let bottom = CGRect(x: 0.05, y: 0.53, width: 0.44, height: 0.42)
        let found = HonbakoPanelDetector.detect(in: Self.page(panels: [tall, top, bottom]), rightToLeft: true)
        #expect(Self.matches(found, [tall, top, bottom]))
    }

    @Test func bubbleBesidePanelJoinsIt() {
        let top = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.4)
        let panel = CGRect(x: 0.05, y: 0.52, width: 0.55, height: 0.43)
        let bubble = CGRect(x: 0.66, y: 0.55, width: 0.28, height: 0.38)
        let found = HonbakoPanelDetector.detect(in: Self.page(panels: [top, panel], ovals: [bubble]), rightToLeft: true)
        #expect(Self.matches(found, [top, panel.union(bubble)]))
    }

    @Test func singleIllustrationHasNoPanels() {
        let found = HonbakoPanelDetector.detect(in: Self.page(panels: [CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)]),
                                                rightToLeft: true)
        #expect(found.isEmpty)
    }

    @Test func fullBleedPageHasNoPanels() {
        let found = HonbakoPanelDetector.detect(in: Self.page(panels: [CGRect(x: 0, y: 0, width: 1, height: 1)]),
                                                rightToLeft: false)
        #expect(found.isEmpty)
    }

    private static let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("AppStore/design-assets")

    private static func load(_ path: String) throws -> CGImage {
        let url = assets.appendingPathComponent(path)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        return try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    @Test(arguments: [
        ("licensed-manga/sample/book-02-page-01.jpg", true, 0),
        ("licensed-manga/sample/book-02-page-02.jpg", true, 3),
        ("licensed-manga/sample/page-01.jpg", true, 4),
        ("licensed-manga/sample/page-02.jpg", true, 4),
        ("third-party/pepper-and-carrot/E01P01.jpg", false, 3),
        ("third-party/pepper-and-carrot/E01P03.jpg", false, 0),
        ("third-party/pepper-and-carrot/E03P01.jpg", false, 4),
        ("third-party/pepper-and-carrot/E03P04.jpg", false, 5)
    ])
    func samplePage(path: String, rightToLeft: Bool, count: Int) throws {
        let panels = HonbakoPanelDetector.detect(in: try Self.load(path), rightToLeft: rightToLeft)
        #expect(panels.count == count)
    }

    @Test(arguments: [
        ("licensed-manga/sample/page-01.jpg", CGRect(x: 40, y: 45, width: 921, height: 1431), true, 4),
        ("third-party/pepper-and-carrot/E03P04.jpg", CGRect(x: 58, y: 58, width: 1285, height: 1861), false, 5)
    ])
    func tightlyCroppedPage(path: String, crop: CGRect, rightToLeft: Bool, count: Int) throws {
        let page = try #require(try Self.load(path).cropping(to: crop))
        #expect(HonbakoPanelDetector.detect(in: page, rightToLeft: rightToLeft).count == count)
    }

    @Test func samplePageMiddleRowReadsRightFirst() throws {
        let panels = HonbakoPanelDetector.detect(in: try Self.load("licensed-manga/sample/page-02.jpg"), rightToLeft: true)
        try #require(panels.count == 4)
        #expect(panels[1].minX > panels[2].minX)
        #expect(panels[0].maxY < panels[1].minY && panels[2].maxY < panels[3].minY)
    }

    @Test func cursorWalksPanelsThenTurns() {
        var cursor = HonbakoPanelCursor(panels: Self.grid)
        #expect(cursor.stepBack() == .previousPage)
        for index in 0..<4 {
            let step = cursor.stepForward()
            #expect(step == .panel(index))
            cursor.apply(step)
        }
        #expect(cursor.stepForward() == .nextPage)
        #expect(cursor.stepBack() == .panel(2))
    }

    @Test func pageWithoutPanelsTurnsAtOnce() {
        let cursor = HonbakoPanelCursor(panels: [])
        #expect(cursor.stepForward() == .nextPage)
        #expect(cursor.stepBack() == .previousPage)
        #expect(HonbakoPanelCursor.landing(on: [], forward: true).currentPanel == nil)
    }

    @Test func landingPicksFirstOrLastPanel() {
        #expect(HonbakoPanelCursor.landing(on: Self.grid, forward: true).currentPanel == Self.grid[0])
        #expect(HonbakoPanelCursor.landing(on: Self.grid, forward: false).currentPanel == Self.grid[3])
    }

    @Test func focusMaskRampsAwayFromThePanel() throws {
        let panel = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.2)
        let mask = try #require(HonbakoPanelImages.focusMask(around: [panel], imageSize: CGSize(width: 1000, height: 1500)))
        let bytes = try #require(mask.dataProvider?.data as Data?)
        func alpha(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
            bytes[Int(y * CGFloat(mask.height)) * mask.bytesPerRow + Int(x * CGFloat(mask.width)) * 4 + 3]
        }
        #expect(alpha(0.5, 0.4) == 0)
        #expect(alpha(0.5, 0.95) == 255)
        let near = alpha(0.5, 0.53), middle = alpha(0.5, 0.58)
        #expect(near > 0 && near < middle && middle < 255)
    }

    @Test func fitUsesTheTighterSideAndClamps() {
        let image = CGRect(x: 0, y: 100, width: 400, height: 600)
        let wide = HonbakoPanelCursor.fit(panel: CGRect(x: 0, y: 0, width: 1, height: 0.25), imageFrame: image,
                                          viewport: CGSize(width: 424, height: 800), minimumScale: 1, maximumScale: 8)
        #expect(wide.rect == CGRect(x: 0, y: 100, width: 400, height: 150))
        #expect(abs(wide.scale - 1) < 0.001)
        let tiny = HonbakoPanelCursor.fit(panel: CGRect(x: 0.5, y: 0.5, width: 0.01, height: 0.01), imageFrame: image,
                                          viewport: CGSize(width: 424, height: 800), minimumScale: 1, maximumScale: 8)
        #expect(tiny.scale == 8)
    }
}
