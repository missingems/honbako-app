import CoreGraphics
import Foundation

struct HonbakoPanelLayout: Equatable, Sendable {
    let panels: [CGRect]
    let bubbles: [[CGRect]]

    init(panels: [CGRect], bubbles: [[CGRect]] = []) {
        self.panels = panels
        self.bubbles = bubbles.count == panels.count ? bubbles : Array(repeating: [], count: panels.count)
    }

    func parts(of index: Int) -> [CGRect] { [panels[index]] + bubbles[index] }
    func extent(of index: Int) -> CGRect { bubbles[index].reduce(panels[index]) { $0.union($1) } }
    var extents: [CGRect] { panels.indices.map(extent(of:)) }
}

enum HonbakoPanelBubbles {
    static let longSide = 900
    static let light: UInt8 = 205
    static let largest = 0.14
    static let smallest = 0.0012
    static let reach = 0.008

    static func find(in image: CGImage, panels: [CGRect]) -> [[CGRect]] {
        guard !panels.isEmpty, let page = Page(image) else { return Array(repeating: [], count: panels.count) }
        return page.bubbles(of: panels)
    }

    private struct Page {
        let width: Int, height: Int
        let gray: [UInt8]

        init?(_ image: CGImage) {
            let scale = min(1, Double(HonbakoPanelBubbles.longSide) / Double(max(image.width, image.height)))
            let width = Int((Double(image.width) * scale).rounded()), height = Int((Double(image.height) * scale).rounded())
            guard width >= 64, height >= 64 else { return nil }
            var gray = [UInt8](repeating: 255, count: width * height)
            let drawn = gray.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            (self.width, self.height, self.gray) = (width, height, gray)
        }

        func bubbles(of panels: [CGRect]) -> [[CGRect]] {
            var found = [[CGRect]](repeating: [], count: panels.count)
            let boxes = panels.map { box -> (x0: Int, y0: Int, x1: Int, y1: Int) in
                (Int((box.minX * CGFloat(width)).rounded()), Int((box.minY * CGFloat(height)).rounded()),
                 Int((box.maxX * CGFloat(width)).rounded()), Int((box.maxY * CGFloat(height)).rounded()))
            }
            let area = width * height, reach = max(3, Int(HonbakoPanelBubbles.reach * Double(max(width, height))))
            var light = gray.map { $0 >= HonbakoPanelBubbles.light ? UInt8(1) : 0 }
            var stack: [Int32] = []
            stack.reserveCapacity(1024)
            func flood(from start: Int, _ visit: (Int, Int, Int) -> Void) {
                light.withUnsafeMutableBufferPointer { light in
                    guard light[start] == 1 else { return }
                    stack.append(Int32(start))
                    while let next = stack.popLast() {
                        let i = Int(next)
                        guard light[i] == 1 else { continue }
                        let y = i / width, row = y * width
                        var first = i, last = i
                        while first > row, light[first - 1] == 1 { first -= 1 }
                        while last < row + width - 1, light[last + 1] == 1 { last += 1 }
                        for k in first...last { light[k] = 0 }
                        visit(y, first - row, last - row)
                        for step in [-width, width] where step < 0 ? y > 0 : y < height - 1 {
                            var before: UInt8 = 0
                            for k in first + step...last + step {
                                if light[k] == 1, before == 0 { stack.append(Int32(k)) }
                                before = light[k]
                            }
                        }
                    }
                }
            }
            for x in 0..<width { flood(from: x) { _, _, _ in }; flood(from: (height - 1) * width + x) { _, _, _ in } }
            for y in 0..<height { flood(from: y * width) { _, _, _ in }; flood(from: y * width + width - 1) { _, _, _ in } }

            for box in boxes {
                let xs = max(0, box.x0)..<max(max(0, box.x0), min(width, box.x1))
                let ys = max(0, box.y0)..<max(max(0, box.y0), min(height, box.y1))
                let edge = xs.flatMap { x in [box.y0 - reach / 2, box.y1 + reach / 2].map { (x, $0) } }
                    + ys.flatMap { y in [box.x0 - reach / 2, box.x1 + reach / 2].map { ($0, y) } }
                for (x, y) in edge where x >= 0 && x < width && y >= 0 && y < height && light[y * width + x] == 1 {
                    var x0 = width, y0 = height, x1 = 0, y1 = 0, count = 0
                    var inside = [Int](repeating: 0, count: boxes.count)
                    var rows = [(first: Int, last: Int)](repeating: (width, -1), count: height)
                    flood(from: y * width + x) { y, first, last in
                        count += last - first + 1
                        (x0, y0, x1, y1) = (min(x0, first), min(y0, y), max(x1, last), max(y1, y))
                        rows[y] = (min(rows[y].first, first), max(rows[y].last, last))
                        for (k, box) in boxes.enumerated() where y >= box.y0 && y < box.y1 {
                            inside[k] += max(0, min(last + 1, box.x1) - max(first, box.x0))
                        }
                    }
                    let w = x1 - x0 + 1, h = y1 - y0 + 1, share = Double(w * h) / Double(area)
                    guard share >= HonbakoPanelBubbles.smallest, share <= HonbakoPanelBubbles.largest,
                          Double(w) < 5 * Double(h), Double(h) < 6 * Double(w) else { continue }
                    let whole = rows[y0...y1].reduce(0) { $0 + $1.last - $1.first + 1 }
                    guard Double(whole) >= 0.5 * Double(w * h) else { continue }
                    let ink = 1 - Double(count) / Double(whole)
                    guard ink >= 0.02, ink <= 0.55 else { continue }
                    let most = inside.max() ?? 0
                    guard Double(most) >= 0.2 * Double(count) else { continue }
                    let line = 3
                    let bubble = CGRect(x: CGFloat(max(0, x0 - line)) / CGFloat(width), y: CGFloat(max(0, y0 - line)) / CGFloat(height),
                                        width: CGFloat(min(width, x1 + line + 1) - max(0, x0 - line)) / CGFloat(width),
                                        height: CGFloat(min(height, y1 + line + 1) - max(0, y0 - line)) / CGFloat(height))
                    for (k, box) in boxes.enumerated() where inside[k] == most || Double(inside[k]) >= 0.4 * Double(count) {
                        let out = max(box.x0 - x0, box.y0 - y0, x1 - box.x1, y1 - box.y1)
                        if out >= reach { found[k].append(bubble) }
                    }
                }
            }
            return found
        }
    }
}
