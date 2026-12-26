@testable import Honbako
import CoreGraphics
import Foundation
import Testing

@Suite struct HonbakoPanelFramingTests {
    private let image = CGRect(x: 0, y: 0, width: 600, height: 900)
    private let viewport = CGSize(width: 600, height: 900)
    private func frames(_ panels: [CGRect]) -> [HonbakoPanelFraming.Frame] {
        HonbakoPanelFraming.frames(for: panels, imageFrame: image, viewport: viewport, baseline: 1)
    }
    private func inPage(_ panel: CGRect) -> CGRect {
        CGRect(x: panel.minX * 600, y: panel.minY * 900, width: panel.width * 600, height: panel.height * 900)
    }

    private let grid = [CGRect(x: 0.52, y: 0.05, width: 0.43, height: 0.3), CGRect(x: 0.05, y: 0.05, width: 0.43, height: 0.3),
                        CGRect(x: 0.52, y: 0.37, width: 0.43, height: 0.3), CGRect(x: 0.05, y: 0.37, width: 0.43, height: 0.3)]

    @Test func everyPanelIsWhollyInView() {
        let odd = [CGRect(x: 0, y: 0, width: 1, height: 0.2), CGRect(x: 0.7, y: 0.22, width: 0.3, height: 0.5),
                   CGRect(x: 0, y: 0.22, width: 0.68, height: 0.24), CGRect(x: 0, y: 0.48, width: 0.2, height: 0.1),
                   CGRect(x: 0, y: 0.75, width: 1, height: 0.25)]
        for panels in [grid, odd] {
            for (panel, frame) in zip(panels, frames(panels)) {
                let shown = frame.shown(in: viewport)
                #expect(shown.insetBy(dx: -0.5, dy: -0.5).contains(inPage(panel)), "\(panel) in \(shown)")
                #expect(frame.scale >= 1 && frame.scale <= HonbakoPanelFraming.mostMagnified)
            }
        }
    }

    @Test func aRowIsReadBySlidingAlongIt() {
        let frames = frames(grid)
        #expect(Set(frames.map(\.scale)).count == 1, "Panels of one size share one magnification")
        #expect(abs(frames[0].center.y - frames[1].center.y) < 0.001, "Along a row, the page moves sideways only")
        #expect(abs(frames[2].center.y - frames[3].center.y) < 0.001)
        #expect(frames[0].center.x > frames[1].center.x)
    }

    @Test func aPanelAtTheEdgeStaysAtTheEdge() {
        for frame in frames(grid) {
            let shown = frame.shown(in: viewport)
            let most = HonbakoPanelFraming.margin + 0.5
            #expect(shown.minX >= -most && shown.maxX <= 600 + most && shown.minY >= -most && shown.maxY <= 900 + most,
                    "No bare table beside the page: \(shown)")
        }
    }

    @Test func aPanelAlreadyInViewMovesNothing() {
        let halves = [CGRect(x: 0.5, y: 0.4, width: 0.5, height: 0.6), CGRect(x: 0, y: 0.4, width: 0.5, height: 0.6)]
        let frames = frames(halves)
        #expect(abs(frames[0].center.y - frames[1].center.y) < 0.001)
    }

    @Test func movesTakeLongerTheFurtherTheyGo() {
        let here = CGRect(x: 0, y: 0, width: 300, height: 450)
        let still = HonbakoPanelFraming.duration(from: here, to: here)
        let near = HonbakoPanelFraming.duration(from: here, to: here.offsetBy(dx: 100, dy: 0))
        let far = HonbakoPanelFraming.duration(from: here, to: here.offsetBy(dx: 300, dy: 450))
        let out = HonbakoPanelFraming.duration(from: here, to: CGRect(x: 0, y: 0, width: 600, height: 900))
        #expect(still < near && near < far && far <= 0.75)
        #expect(still >= 0.35 && out > still)
    }

    private func page(bubble: CGRect?, lettered: Bool = true) -> CGImage {
        let context = CGContext(data: nil, width: 600, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.translateBy(x: 0, y: 900)
        context.scaleBy(x: 1, y: -1)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 900))
        for box in Self.boxes {
            context.setFillColor(gray: 0.5, alpha: 1)
            context.fill(box)
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setLineWidth(4)
            context.stroke(box)
        }
        if let bubble {
            context.setFillColor(gray: 1, alpha: 1)
            context.fillEllipse(in: bubble)
            context.setLineWidth(4)
            context.strokeEllipse(in: bubble)
            if lettered {
                context.setFillColor(gray: 0, alpha: 1)
                for line in 0..<3 {
                    context.fill(CGRect(x: bubble.midX - 35, y: bubble.midY - 25 + CGFloat(line) * 20, width: 70, height: 9))
                }
            }
        }
        return context.makeImage()!
    }

    private static let boxes = [CGRect(x: 30, y: 30, width: 540, height: 400), CGRect(x: 30, y: 450, width: 540, height: 420)]
    private let panels = boxes.map { CGRect(x: $0.minX / 600, y: $0.minY / 900, width: $0.width / 600, height: $0.height / 900) }

    @Test func aBubbleBreakingOutBelongsToItsPanel() throws {
        let bubble = CGRect(x: 100, y: 300, width: 180, height: 170)
        let found = HonbakoPanelBubbles.find(in: page(bubble: bubble), panels: panels)
        #expect(found[0].count == 1 && found[1].isEmpty)
        let box = try #require(found[0].first)
        #expect(abs(box.maxY * 900 - bubble.maxY) < 6 && abs(box.minX * 600 - bubble.minX) < 6)
        let layout = HonbakoPanelLayout(panels: panels, bubbles: found)
        #expect(layout.extent(of: 0).maxY * 900 > 465, "The bubble's foot is fitted with its panel")
        #expect(layout.extent(of: 1) == panels[1])
        #expect(layout.parts(of: 0).count == 2)
    }

    @Test func aBubbleBetweenTwoPanelsShowsWithBoth() {
        let found = HonbakoPanelBubbles.find(in: page(bubble: CGRect(x: 200, y: 350, width: 180, height: 180)), panels: panels)
        #expect(found[0].count == 1 && found[1].count == 1)
    }

    @Test func whatStaysInsideOrHasNoWordsIsLeftAlone() {
        let inside = HonbakoPanelBubbles.find(in: page(bubble: CGRect(x: 100, y: 100, width: 180, height: 150)), panels: panels)
        #expect(inside.allSatisfy { $0.isEmpty })
        let blank = HonbakoPanelBubbles.find(in: page(bubble: CGRect(x: 100, y: 300, width: 180, height: 170), lettered: false), panels: panels)
        #expect(blank.allSatisfy { $0.isEmpty })
        #expect(HonbakoPanelBubbles.find(in: page(bubble: nil), panels: panels).allSatisfy { $0.isEmpty })
        #expect(HonbakoPanelBubbles.find(in: page(bubble: nil), panels: []).isEmpty)
    }

    @Test func theSharpPanelIsLetThroughOnlyWhereItIsInFocus() throws {
        let parts = [CGRect(x: 0.1, y: 0.1, width: 0.5, height: 0.3), CGRect(x: 0.2, y: 0.35, width: 0.15, height: 0.15)]
        let mask = try #require(HonbakoPanelImages.focusMask(around: parts, imageSize: CGSize(width: 600, height: 900),
                                                             ramp: 0.06, inverted: true))
        let bytes = try #require(mask.dataProvider?.data as Data?)
        func alpha(_ x: CGFloat, _ y: CGFloat) -> UInt8 {
            bytes[Int(y * CGFloat(mask.height)) * mask.bytesPerRow + Int(x * CGFloat(mask.width)) * 4 + 3]
        }
        #expect(alpha(0.3, 0.2) == 255 && alpha(0.27, 0.45) == 255)
        #expect(alpha(0.55, 0.48) == 0, "Beside the bubble, the neighbour stays out of focus")
    }
}
