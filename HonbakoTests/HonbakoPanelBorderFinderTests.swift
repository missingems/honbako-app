@testable import Honbako
import CoreGraphics
import Testing

@Suite struct HonbakoPanelBorderFinderTests {
    private func page(_ size: CGSize, panels: [CGRect], extra: (CGContext) -> Void = { _ in }) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        for (k, panel) in panels.enumerated() {
            context.setFillColor(gray: 0.6, alpha: 1)
            context.fillEllipse(in: panel.insetBy(dx: panel.width * 0.2, dy: panel.height * 0.25).offsetBy(dx: CGFloat(k % 3) * 9, dy: 0))
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setLineWidth(4)
            context.stroke(panel.insetBy(dx: 2, dy: 2))
        }
        extra(context)
        return context.makeImage()!
    }

    private func matches(_ found: [CGRect], _ expected: [CGRect], in size: CGSize) -> Bool {
        found.count == expected.count && zip(found, expected).allSatisfy { unit, panel in
            let box = CGRect(x: unit.minX * size.width, y: unit.minY * size.height,
                             width: unit.width * size.width, height: unit.height * size.height)
            let shared = box.intersection(panel), joined = box.union(panel)
            return shared.width * shared.height >= 0.85 * joined.width * joined.height
        }
    }

    private let size = CGSize(width: 1200, height: 1800)

    @Test("Panels 7 pixels apart are read one at a time, right to left")
    func thinGutter() {
        let panels = [CGRect(x: 606, y: 0, width: 494, height: 700), CGRect(x: 0, y: 160, width: 599, height: 540),
                      CGRect(x: 0, y: 740, width: 1100, height: 400),
                      CGRect(x: 706, y: 1180, width: 394, height: 280), CGRect(x: 706, y: 1500, width: 394, height: 300),
                      CGRect(x: 0, y: 1180, width: 699, height: 620)]
        let image = page(size, panels: panels)
        let found = HonbakoPanelDetector.detect(in: image, rightToLeft: true)
        #expect(matches(found, panels, in: size), "\(found)")
        let leftToRight = [1, 0, 2, 5, 3, 4].map { panels[$0] }
        #expect(matches(HonbakoPanelDetector.detect(in: image, rightToLeft: false), leftToRight, in: size))
    }

    @Test("A two-page picture reads its right page, then its left")
    func widePicture() {
        let wide = CGSize(width: 2130, height: 1600)
        let panels = [CGRect(x: 0, y: 0, width: 2130, height: 650),
                      CGRect(x: 1155, y: 690, width: 975, height: 330), CGRect(x: 1155, y: 1060, width: 975, height: 470),
                      CGRect(x: 557, y: 690, width: 420, height: 840),
                      CGRect(x: 0, y: 690, width: 550, height: 530), CGRect(x: 0, y: 1260, width: 550, height: 340)]
        let found = HonbakoPanelDetector.detect(in: page(wide, panels: panels), rightToLeft: true)
        #expect(matches(found, panels, in: wide), "\(found)")
    }

    @Test("Bars drawn inside a panel are not gutters")
    func barsAreArt() {
        let panels = [CGRect(x: 0, y: 0, width: 1100, height: 860), CGRect(x: 0, y: 900, width: 1100, height: 900)]
        let image = page(size, panels: panels) { context in
            context.setFillColor(gray: 0, alpha: 1)
            for x in stride(from: 40.0, to: 1060, by: 60) { context.fill(CGRect(x: x, y: 40, width: 24, height: 780)) }
        }
        let found = HonbakoPanelDetector.detect(in: image, rightToLeft: true)
        #expect(matches(found, panels, in: size), "\(found)")
    }

    @Test("A page of text or one picture is not cut up")
    func wholePages() {
        let text = page(size, panels: []) { context in
            context.setFillColor(gray: 0, alpha: 1)
            for line in 0..<40 {
                for word in 0..<9 { context.fill(CGRect(x: 100 + word * 110, y: 100 + line * 40, width: 70 + (word * line) % 30, height: 16)) }
            }
        }
        #expect(HonbakoPanelDetector.detect(in: text, rightToLeft: true).isEmpty)
        let splash = page(size, panels: [CGRect(x: 0, y: 0, width: 1200, height: 1800)])
        #expect(HonbakoPanelDetector.detect(in: splash, rightToLeft: true).isEmpty)
    }

    @Test("The look that finds more panels wins, by paper when they find as many")
    func combining() {
        let left = CGRect(x: 0, y: 0, width: 0.5, height: 1), right = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        #expect(HonbakoPanelDetector.combine(byPaper: [left, right], byBorders: []) == [left, right])
        #expect(HonbakoPanelDetector.combine(byPaper: [], byBorders: [right, left]) == [right, left])
        #expect(HonbakoPanelDetector.combine(byPaper: [whole], byBorders: [right, left]) == [right, left])
        #expect(HonbakoPanelDetector.combine(byPaper: [left, right], byBorders: [right, left]) == [left, right])
    }
}
