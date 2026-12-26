import UIKit
@testable import Honbako
import Testing

@MainActor
@Suite struct HonbakoEInkThemeTests {
    @Test("The E Ink theme is a cool grey paper, never white, with softer-than-black ink, and only it shades the edges")
    func palette() {
        let light = UITraitCollection(userInterfaceStyle: .light)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ReadingPaper.eink.ground.resolvedColor(with: light).getRed(&r, green: &g, blue: &b, alpha: &a)
        #expect(r < 0.95 && b > r, "Grey paper with a faint blue cast")
        ReadingPaper.eink.ink.resolvedColor(with: light).getRed(&r, green: &g, blue: &b, alpha: &a)
        #expect(r > 0.05 && r < 0.2)
        #expect(ReadingPaper.allCases.filter(\.shadesEdges) == [.eink])
    }

    @Test("The edge shade is darkest at the edge, clear in the middle, and takes no touches")
    func edgeShade() throws {
        let size = CGSize(width: 400, height: 600)
        let page = UIView(frame: CGRect(origin: .zero, size: size))
        page.overrideUserInterfaceStyle = .light
        page.backgroundColor = ReadingPaper.eink.ground
        let edges = ReaderEInkEdgeView(frame: page.bounds)
        page.addSubview(edges)
        edges.layoutIfNeeded()
        #expect(!edges.isUserInteractionEnabled)
        let image = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
            .image { page.layer.render(in: $0.cgContext) }
        func luma(_ x: Int, _ y: Int) -> CGFloat {
            let cg = image.cgImage!
            let data = cg.dataProvider!.data! as Data
            let offset = y * cg.bytesPerRow + x * cg.bitsPerPixel / 8
            return (CGFloat(data[offset]) + CGFloat(data[offset + 1]) + CGFloat(data[offset + 2])) / 3
        }
        let middle = luma(200, 300), edge = luma(0, 300), corner = luma(0, 0)
        #expect(edge < middle - 20)
        #expect(corner < edge)
        #expect(abs(luma(200, 300) - luma(120, 300)) < 1, "No shade away from the edges")

        if let folder = ProcessInfo.processInfo.environment["HONBAKO_EINK_PREVIEW_DIR"] {
            try preview().pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("eink-preview.png"))
        }
    }

    private func preview() -> UIImage {
        let size = CGSize(width: 744, height: 1133)
        let text = """
        The Pier Lamp

        The lamp at the end of the pier came on a little before six, as it did every evening, and the gulls moved along the rail to make room for it.

        Aiko had brought the same book for three weeks now. She read slowly on purpose: a page an evening, sometimes two, and never the last one before the ferry horn.

        Her grandfather had kept a shop that sold nothing but maps. He used to say that a map was a promise you could fold, and that the best ones left a little room at the edges for the places nobody had walked yet.
        """
        func page(_ style: UIUserInterfaceStyle) -> UIImage {
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.overrideUserInterfaceStyle = style
            let root = UIView(frame: CGRect(origin: .zero, size: size))
            window.addSubview(root)
            window.isHidden = false
            defer { window.isHidden = true }
            root.backgroundColor = ReadingPaper.eink.ground
            let label = UILabel(frame: root.bounds.insetBy(dx: 56, dy: 80))
            label.numberOfLines = 0
            label.font = UIFont(name: "Georgia", size: 26)
            label.textColor = ReadingPaper.eink.ink
            label.text = text
            label.sizeToFit()
            root.addSubview(label)
            let edges = ReaderEInkEdgeView(frame: root.bounds)
            root.addSubview(edges)
            window.layoutIfNeeded()
            return UIGraphicsImageRenderer(size: size).image { _ in
                root.drawHierarchy(in: root.bounds, afterScreenUpdates: true)
            }
        }
        return page(.light)
    }
}
