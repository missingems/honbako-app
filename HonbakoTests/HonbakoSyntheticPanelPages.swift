import CoreGraphics
import Foundation

struct SyntheticPanelPage {
    var name: String
    var family: String
    var image: CGImage
    var rightToLeft: Bool
    var expected: [CGRect]
    var optional: [CGRect] = []
}

struct PanelDetectionScore {
    var pages = 0
    var exactPages = 0
    var truePositives = 0
    var falsePositives = 0
    var falseNegatives = 0
    var orderedPages = 0
    var orderJudgedPages = 0

    var precision: Double { truePositives + falsePositives == 0 ? 1 : Double(truePositives) / Double(truePositives + falsePositives) }
    var recall: Double { truePositives + falseNegatives == 0 ? 1 : Double(truePositives) / Double(truePositives + falseNegatives) }
    var f1: Double { precision + recall == 0 ? 0 : 2 * precision * recall / (precision + recall) }
    var exactRate: Double { pages == 0 ? 0 : Double(exactPages) / Double(pages) }
    var orderRate: Double { orderJudgedPages == 0 ? 1 : Double(orderedPages) / Double(orderJudgedPages) }

    static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let inter = Double(i.width * i.height)
        return inter / (Double(a.width * a.height) + Double(b.width * b.height) - inter)
    }

    static func match(_ found: [CGRect], _ expected: [CGRect], threshold: Double = 0.5) -> [(Int, Int)] {
        var pairs: [(Double, Int, Int)] = []
        for (e, a) in expected.enumerated() {
            for (f, b) in found.enumerated() {
                let score = iou(a, b)
                if score >= threshold { pairs.append((score, e, f)) }
            }
        }
        pairs.sort { $0.0 > $1.0 }
        var usedE = Set<Int>(), usedF = Set<Int>(), result: [(Int, Int)] = []
        for (_, e, f) in pairs where !usedE.contains(e) && !usedF.contains(f) {
            usedE.insert(e); usedF.insert(f); result.append((e, f))
        }
        return result
    }

    struct PageResult {
        var exact: Bool
        var truePositives: Int
        var falsePositives: Int
        var falseNegatives: Int
        var ordered: Bool?
    }

    static func judge(found: [CGRect], page: SyntheticPanelPage) -> PageResult {
        let pairs = match(found, page.expected)
        let matchedFound = Set(pairs.map(\.1))
        let leftovers = found.indices.filter { !matchedFound.contains($0) }
        let extras = leftovers.filter { f in !page.optional.contains { iou($0, found[f]) >= 0.5 } }
        let tp = pairs.count, fn = page.expected.count - tp, fp = extras.count
        var ordered: Bool?
        if pairs.count >= 2 {
            let byFound = pairs.sorted { $0.1 < $1.1 }.map(\.0)
            ordered = byFound == byFound.sorted()
        }
        return PageResult(exact: fn == 0 && fp == 0 && ordered != false, truePositives: tp,
                          falsePositives: fp, falseNegatives: fn, ordered: ordered)
    }

    mutating func add(_ result: PageResult) {
        pages += 1
        if result.exact { exactPages += 1 }
        truePositives += result.truePositives
        falsePositives += result.falsePositives
        falseNegatives += result.falseNegatives
        if let ordered = result.ordered {
            orderJudgedPages += 1
            if ordered { orderedPages += 1 }
        }
    }
}

enum SyntheticPanelPages {
    struct Random {
        var state: UInt64
        init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func unit() -> CGFloat { CGFloat(Double(next() >> 11) / Double(1 << 53)) }
        mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * unit() }
    }

    enum Art { case light, dark, white, speedLines }

    struct Panel {
        var points: [CGPoint]
        var border = true
        var art: Art = .light
        var box: CGRect {
            let xs = points.map(\.x), ys = points.map(\.y)
            let raw = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            return raw.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, border: Bool = true, art: Art = .light) -> Panel {
            Panel(points: [CGPoint(x: x, y: y), CGPoint(x: x + w, y: y), CGPoint(x: x + w, y: y + h), CGPoint(x: x, y: y + h)],
                  border: border, art: art)
        }
        static func quad(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, border: Bool = true, art: Art = .light) -> Panel {
            Panel(points: [a, b, c, d], border: border, art: art)
        }
    }

    struct Canvas {
        let context: CGContext
        let width: CGFloat, height: CGFloat
        var random: Random

        init(width: Int = 1000, height: Int = 1460, paper: CGFloat = 1, texture: Bool = false, seed: UInt64) {
            context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            self.width = CGFloat(width); self.height = CGFloat(height)
            random = Random(seed)
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.setFillColor(CGColor(gray: paper, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            if texture {
                for _ in 0..<(width * height / 300) {
                    let g = paper - random.range(0.02, 0.07)
                    context.setFillColor(CGColor(gray: g, alpha: 1))
                    context.fill(CGRect(x: random.range(0, self.width), y: random.range(0, self.height),
                                        width: random.range(1, 6), height: random.range(1, 3)))
                }
            }
        }

        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * width, y: p.y * height) }
        func px(_ r: CGRect) -> CGRect { CGRect(x: r.minX * width, y: r.minY * height, width: r.width * width, height: r.height * height) }

        func path(_ points: [CGPoint]) -> CGPath {
            let path = CGMutablePath()
            path.addLines(between: points.map(px))
            path.closeSubpath()
            return path
        }

        mutating func draw(_ panel: Panel, borderGray: CGFloat = 0, borderWidth: CGFloat = 4) {
            let shape = path(panel.points)
            let box = shape.boundingBox
            context.saveGState()
            context.addPath(shape)
            context.clip()
            let base: CGFloat
            switch panel.art {
            case .light: base = random.range(0.62, 0.82)
            case .dark: base = random.range(0.25, 0.45)
            case .white, .speedLines: base = 1
            }
            context.setFillColor(CGColor(gray: base, alpha: 1))
            context.fill(box)
            if panel.art == .speedLines {
                let angle = random.range(-0.5, 0.5)
                let reach = box.width + box.height
                var offset = -reach
                context.setStrokeColor(CGColor(gray: 0.05, alpha: 1))
                while offset < reach {
                    let spread = random.range(-0.04, 0.04)
                    let cx = box.midX + offset * -sin(angle), cy = box.midY + offset * cos(angle)
                    context.setLineWidth(random.range(1.5, 3))
                    context.move(to: CGPoint(x: cx - cos(angle + spread) * reach, y: cy - sin(angle + spread) * reach))
                    context.addLine(to: CGPoint(x: cx + cos(angle + spread) * reach, y: cy + sin(angle + spread) * reach))
                    context.strokePath()
                    offset += random.range(7, 13)
                }
            }
            let lines = Int(random.range(20, 60))
            let angle = random.range(0, .pi)
            context.setStrokeColor(CGColor(gray: panel.art == .dark ? 0.05 : 0.1, alpha: 1))
            for _ in 0..<lines {
                let cx = random.range(box.minX, box.maxX), cy = random.range(box.minY, box.maxY)
                let len = random.range(0.2, 0.9) * max(box.width, box.height)
                context.setLineWidth(random.range(1, 4))
                context.move(to: CGPoint(x: cx - cos(angle) * len / 2, y: cy - sin(angle) * len / 2))
                context.addLine(to: CGPoint(x: cx + cos(angle) * len / 2, y: cy + sin(angle) * len / 2))
                context.strokePath()
            }
            for _ in 0..<Int(random.range(2, 6)) {
                let w = random.range(0.15, 0.5) * box.width, h = random.range(0.15, 0.5) * box.height
                let r = CGRect(x: random.range(box.minX, box.maxX - w), y: random.range(box.minY, box.maxY - h), width: w, height: h)
                context.setFillColor(CGColor(gray: random.unit() < 0.5 ? 1 : random.range(0, 0.3), alpha: 1))
                context.fillEllipse(in: r)
                context.setStrokeColor(CGColor(gray: 0, alpha: 1))
                context.setLineWidth(2.5)
                context.strokeEllipse(in: r)
            }
            context.restoreGState()
            if panel.border {
                context.setStrokeColor(CGColor(gray: borderGray, alpha: 1))
                context.setLineWidth(borderWidth)
                context.addPath(shape)
                context.strokePath()
            }
        }

        mutating func bubble(_ r: CGRect) {
            let rect = px(r)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fillEllipse(in: rect)
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(3)
            context.strokeEllipse(in: rect)
            context.setFillColor(CGColor(gray: 0.1, alpha: 1))
            let rows = 3
            for row in 0..<rows {
                let y = rect.minY + rect.height * (0.3 + 0.2 * CGFloat(row))
                let w = rect.width * random.range(0.3, 0.5)
                context.fill(CGRect(x: rect.midX - w / 2, y: y, width: w, height: max(3, rect.height * 0.06)))
            }
        }

        mutating func spikes(at p: CGPoint, size: CGFloat, upward: Bool = true) {
            let c = px(p), s = size * width
            context.setFillColor(CGColor(gray: 0.05, alpha: 1))
            for i in 0..<6 {
                let x = c.x + (CGFloat(i) - 2.5) * s * 0.35
                let tip = CGPoint(x: x + random.range(-0.2, 0.2) * s, y: c.y + (upward ? -1 : 1) * s * random.range(0.8, 1.3))
                context.move(to: CGPoint(x: x - s * 0.18, y: c.y + (upward ? 1 : -1) * s * 0.6))
                context.addLine(to: tip)
                context.addLine(to: CGPoint(x: x + s * 0.18, y: c.y + (upward ? 1 : -1) * s * 0.6))
                context.closePath()
                context.fillPath()
            }
        }

        func stroke(_ points: [CGPoint], width lineWidth: CGFloat = 4) {
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(lineWidth)
            context.addLines(between: points.map(px))
            context.strokePath()
        }

        mutating func blot(_ points: [CGPoint]) {
            context.setFillColor(CGColor(gray: 0.03, alpha: 1))
            context.addPath(path(points))
            context.fillPath()
        }
        mutating func blot(oval r: CGRect) {
            context.setFillColor(CGColor(gray: 0.03, alpha: 1))
            context.fillEllipse(in: px(r))
        }
        mutating func caption(at p: CGPoint) {
            let c = px(p)
            context.setFillColor(CGColor(gray: 0.2, alpha: 1))
            context.fill(CGRect(x: c.x, y: c.y, width: width * 0.03, height: height * 0.012))
        }

        func image() -> CGImage { context.makeImage()! }
    }

    private static func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    private struct Builder {
        let variation: UInt64

        func page(_ name: String, family: String, rightToLeft: Bool, panels: [Panel], order: [Int]? = nil,
                  seed: UInt64, paper: CGFloat = 1, texture: Bool = false, borderGray: CGFloat = 0,
                  extras: (inout Canvas) -> Void = { _ in }, optional: [CGRect] = [],
                  expectWhole: Bool = false) -> SyntheticPanelPage {
            var canvas = Canvas(paper: paper, texture: texture, seed: seed &+ variation &* 7919)
            for panel in panels { canvas.draw(panel, borderGray: borderGray) }
            extras(&canvas)
            let ordered = (order ?? Array(panels.indices)).map { panels[$0].box }
            return SyntheticPanelPage(name: name, family: family, image: canvas.image(), rightToLeft: rightToLeft,
                                      expected: expectWhole ? [] : ordered, optional: optional)
        }
    }

    static func all(variation: UInt64 = 0) -> [SyntheticPanelPage] {
        let b = Builder(variation: variation)
        var pages: [SyntheticPanelPage] = []
        let m: CGFloat = 0.06
        let g: CGFloat = 0.018

        for (i, rtl) in [true, false].enumerated() {
            let w = (1 - 2 * m - g) / 2, h = (1 - 2 * m - g) / 2
            let tl = Panel.rect(m, m, w, h), tr = Panel.rect(m + w + g, m, w, h)
            let bl = Panel.rect(m, m + h + g, w, h), br = Panel.rect(m + w + g, m + h + g, w, h)
            pages.append(b.page("grid-2x2-\(rtl ? "rtl" : "ltr")", family: "straight grid", rightToLeft: rtl,
                              panels: [tl, tr, bl, br], order: rtl ? [1, 0, 3, 2] : [0, 1, 2, 3], seed: UInt64(10 + i)))
        }
        for (i, rtl) in [true, false].enumerated() {
            let rowH = (1 - 2 * m - 2 * g) / 3
            let top = Panel.rect(m, m, 1 - 2 * m, rowH)
            let w2 = (1 - 2 * m - g) / 2
            let ml = Panel.rect(m, m + rowH + g, w2, rowH), mr = Panel.rect(m + w2 + g, m + rowH + g, w2, rowH)
            let w3 = (1 - 2 * m - 2 * g) / 3
            let y3 = m + 2 * (rowH + g)
            let b0 = Panel.rect(m, y3, w3, rowH), b1 = Panel.rect(m + w3 + g, y3, w3, rowH), b2 = Panel.rect(m + 2 * (w3 + g), y3, w3, rowH)
            pages.append(b.page("rows-1-2-3-\(rtl ? "rtl" : "ltr")", family: "straight grid", rightToLeft: rtl,
                              panels: [top, ml, mr, b0, b1, b2], order: rtl ? [0, 2, 1, 5, 4, 3] : [0, 1, 2, 3, 4, 5],
                              seed: UInt64(20 + i), extras: { $0.caption(at: pt(0.48, 0.965)) }))
        }
        do {
            let tall = Panel.rect(0.55, m, 1 - m - 0.55, 1 - 2 * m)
            let top = Panel.rect(m, m, 0.55 - g - m, 0.42), bottom = Panel.rect(m, m + 0.42 + g, 0.55 - g - m, 1 - 2 * m - 0.42 - g)
            pages.append(b.page("tall-beside-stack-rtl", family: "straight grid", rightToLeft: true,
                              panels: [tall, top, bottom], seed: 30))
        }
        do {
            let w = (1 - 2 * m - 2 * g) / 3, h = (1 - 2 * m - g) / 2
            let l0 = Panel.rect(m, m, w, h), l1 = Panel.rect(m, m + h + g, w, h)
            let mid = Panel.rect(m + w + g, m, w, 1 - 2 * m)
            let r0 = Panel.rect(m + 2 * (w + g), m, w, h), r1 = Panel.rect(m + 2 * (w + g), m + h + g, w, h)
            pages.append(b.page("three-columns-tall-middle-ltr", family: "straight grid", rightToLeft: false,
                              panels: [l0, l1, mid, r0, r1], seed: 31))
        }

        for (i, degrees) in [8.0, 15.0, 22.0].enumerated() {
            for rtl in [true, false] {
                let lean = CGFloat(tan(degrees * .pi / 180))
                let rowTop = m + 0.28 + g, rowBottom = 1 - m - 0.26 - g
                let rowH = rowBottom - rowTop
                let aspect: CGFloat = 1460.0 / 1000.0
                let shift = lean * rowH * aspect / 2
                let d1 = CGFloat(0.37), d2 = CGFloat(0.66)
                let top = Panel.rect(m, m, 1 - 2 * m, 0.28)
                let p0 = Panel.quad(pt(m, rowTop), pt(d1 + shift - g / 2, rowTop), pt(d1 - shift - g / 2, rowBottom), pt(m, rowBottom))
                let p1 = Panel.quad(pt(d1 + shift + g / 2, rowTop), pt(d2 - shift - g / 2, rowTop), pt(d2 + shift - g / 2, rowBottom), pt(d1 - shift + g / 2, rowBottom))
                let p2 = Panel.quad(pt(d2 - shift + g / 2, rowTop), pt(1 - m, rowTop), pt(1 - m, rowBottom), pt(d2 + shift + g / 2, rowBottom))
                let bottom = Panel.rect(m, 1 - m - 0.26, 1 - 2 * m, 0.26)
                pages.append(b.page("slanted-columns-\(Int(degrees))deg-\(rtl ? "rtl" : "ltr")", family: "slanted gutters",
                                  rightToLeft: rtl, panels: [top, p0, p1, p2, bottom],
                                  order: rtl ? [0, 3, 2, 1, 4] : [0, 1, 2, 3, 4], seed: UInt64(40 + i * 2 + (rtl ? 0 : 1))))
            }
        }
        for (i, degrees) in [6.0, 12.0, 18.0].enumerated() {
            let rise = CGFloat(tan(degrees * .pi / 180)) * (1000.0 / 1460.0)
            let span = 1 - 2 * m
            func y(_ base: CGFloat, _ x: CGFloat) -> CGFloat { base + rise * span / 2 - rise * (x - m) }
            let y1 = 0.36, y2 = 0.66
            let x0 = m, x1 = 1 - m
            let top = Panel.quad(pt(x0, m), pt(x1, m), pt(x1, y(y1, x1) - g / 2), pt(x0, y(y1, x0) - g / 2))
            let midL = Panel.quad(pt(x0, y(y1, x0) + g / 2), pt(0.5 - g / 2, y(y1, 0.5 - g / 2) + g / 2),
                                  pt(0.5 - g / 2, y(y2, 0.5 - g / 2) - g / 2), pt(x0, y(y2, x0) - g / 2))
            let midR = Panel.quad(pt(0.5 + g / 2, y(y1, 0.5 + g / 2) + g / 2), pt(x1, y(y1, x1) + g / 2),
                                  pt(x1, y(y2, x1) - g / 2), pt(0.5 + g / 2, y(y2, 0.5 + g / 2) - g / 2))
            let bottom = Panel.quad(pt(x0, y(y2, x0) + g / 2), pt(x1, y(y2, x1) + g / 2), pt(x1, 1 - m), pt(x0, 1 - m))
            pages.append(b.page("slanted-rows-\(Int(degrees))deg-rtl", family: "slanted gutters", rightToLeft: true,
                              panels: [top, midL, midR, bottom], order: [0, 2, 1, 3], seed: UInt64(50 + i)))
        }

        for (i, rtl) in [true, false].enumerated() {
            let top = Panel.rect(-0.02, -0.02, 1.04, 0.4 + 0.02)
            let w = (1 - 2 * m - g) / 2
            let ml = Panel.rect(m, 0.4 + g, w, 0.27), mr = Panel.rect(m + w + g, 0.4 + g, w, 0.27)
            let bottom = Panel.rect(-0.02, 0.4 + 2 * g + 0.27, 1.04, 1.02 - (0.4 + 2 * g + 0.27), art: .dark)
            pages.append(b.page("bleed-top-bottom-\(rtl ? "rtl" : "ltr")", family: "bleeds", rightToLeft: rtl,
                              panels: [top, ml, mr, bottom], order: rtl ? [0, 2, 1, 3] : [0, 1, 2, 3], seed: UInt64(60 + i)))
        }
        do {
            let big = Panel.rect(0.45, -0.02, 0.57, 0.72, border: false)
            let l0 = Panel.rect(m, m, 0.45 - g - m, 0.3), l1 = Panel.rect(m, m + 0.3 + g, 0.45 - g - m, 0.7 - m - 0.3 - g)
            let bottom = Panel.rect(m, 0.7 + g, 1 - 2 * m, 1 - m - 0.7 - g)
            pages.append(b.page("bleed-right-rtl", family: "bleeds", rightToLeft: true,
                              panels: [big, l0, l1, bottom], seed: 62))
            var white = big
            white.art = .speedLines
            pages.append(b.page("bleed-right-speedlines-rtl", family: "bleeds", rightToLeft: true,
                              panels: [white, l0, l1, bottom], seed: 63))
        }

        for (i, rtl) in [true, false].enumerated() {
            let rowH = (1 - 2 * m - 2 * g) / 3
            let w2 = (1 - 2 * m - g) / 2
            let top = Panel.rect(m, m, 1 - 2 * m, rowH, art: .speedLines)
            let ml = Panel.rect(m, m + rowH + g, w2, rowH, art: .speedLines)
            let mr = Panel.rect(m + w2 + g, m + rowH + g, w2, rowH, art: .speedLines)
            let bottom = Panel.rect(m, m + 2 * (rowH + g), 1 - 2 * m, rowH, art: .speedLines)
            pages.append(b.page("speedlines-rows-\(rtl ? "rtl" : "ltr")", family: "speed lines", rightToLeft: rtl,
                              panels: [top, ml, mr, bottom], order: rtl ? [0, 2, 1, 3] : [0, 1, 2, 3], seed: UInt64(140 + i),
                              extras: { $0.bubble(CGRect(x: 0.3, y: 0.12, width: 0.2, height: 0.14)) }))
        }
        do {
            let lean = CGFloat(tan(12.0 * .pi / 180)) * 0.3
            let top = Panel.rect(-0.02, -0.02, 1.04, 0.32, border: false, art: .speedLines)
            let p0 = Panel.quad(pt(m, 0.30 + g), pt(0.5 + lean - g / 2, 0.30 + g), pt(0.5 - lean - g / 2, 0.68), pt(m, 0.68), art: .speedLines)
            let p1 = Panel.quad(pt(0.5 + lean + g / 2, 0.30 + g), pt(1 - m, 0.30 + g), pt(1 - m, 0.68), pt(0.5 - lean + g / 2, 0.68), art: .speedLines)
            let bottom = Panel.rect(-0.02, 0.68 + g, 1.04, 1.02 - 0.68 - g, border: false, art: .speedLines)
            pages.append(b.page("speedlines-slanted-bleeds-rtl", family: "speed lines", rightToLeft: true,
                              panels: [top, p0, p1, bottom], order: [0, 2, 1, 3], seed: 142))
        }
        pages.append(b.page("splash-speedlines-two-bubbles", family: "splash", rightToLeft: true,
                          panels: [.rect(-0.02, -0.02, 1.04, 1.04, border: false, art: .speedLines)], seed: 143,
                          extras: { canvas in
                              canvas.bubble(CGRect(x: 0.1, y: 0.15, width: 0.3, height: 0.18))
                              canvas.bubble(CGRect(x: 0.55, y: 0.65, width: 0.3, height: 0.2))
                          }, expectWhole: true))

        for (i, rtl) in [true, false].enumerated() {
            let w = (1 - 2 * m - g) / 2, h = (1 - 2 * m - 2 * g) / 3
            var panels: [Panel] = []
            for row in 0..<3 {
                for col in 0..<2 {
                    panels.append(.rect(m + CGFloat(col) * (w + g), m + CGFloat(row) * (h + g), w, h,
                                        art: row == 1 && col == 0 ? .dark : .light))
                }
            }
            pages.append(b.page("black-gutters-\(rtl ? "rtl" : "ltr")", family: "black gutters", rightToLeft: rtl, panels: panels,
                              order: rtl ? [1, 0, 3, 2, 5, 4] : [0, 1, 2, 3, 4, 5], seed: UInt64(70 + i), paper: 0,
                              borderGray: i == 0 ? 1 : 0.5))
        }

        do {
            let w = (1 - 2 * m - g) / 2, h = (1 - 2 * m - g) / 2
            let tl = Panel.rect(m, m, w, h), tr = Panel.rect(m + w + g, m, w, h)
            let bl = Panel.rect(m, m + h + g, w, h), br = Panel.rect(m + w + g, m + h + g, w, h)
            pages.append(b.page("bubble-across-row-gutter-rtl", family: "crossing gutters", rightToLeft: true,
                              panels: [tl, tr, bl, br], order: [1, 0, 3, 2], seed: 80,
                              extras: { $0.bubble(CGRect(x: 0.6, y: 0.42, width: 0.2, height: 0.15)) }))
            pages.append(b.page("bubble-across-column-gutter-rtl", family: "crossing gutters", rightToLeft: true,
                              panels: [tl, tr, bl, br], order: [1, 0, 3, 2], seed: 81,
                              extras: { $0.bubble(CGRect(x: 0.4, y: 0.15, width: 0.2, height: 0.12)) }))
            let top = Panel.rect(m, m, 1 - 2 * m, 0.42)
            let w2 = (1 - 2 * m - g) / 2
            let ml = Panel.rect(m, m + 0.42 + g, w2, 1 - 2 * m - 0.42 - g), mr = Panel.rect(m + w2 + g, m + 0.42 + g, w2, 1 - 2 * m - 0.42 - g)
            pages.append(b.page("hair-across-gutter-rtl", family: "crossing gutters", rightToLeft: true,
                              panels: [top, ml, mr], order: [0, 2, 1], seed: 82,
                              extras: { $0.spikes(at: pt(0.3, m + 0.42 + g + 0.03), size: 0.06) }))
            pages.append(b.page("two-bubbles-across-ltr", family: "crossing gutters", rightToLeft: false,
                              panels: [tl, tr, bl, br], seed: 83, extras: {
                                  $0.bubble(CGRect(x: 0.15, y: 0.42, width: 0.22, height: 0.14))
                                  $0.bubble(CGRect(x: 0.42, y: 0.65, width: 0.18, height: 0.14))
                              }))
        }

        pages.append(b.page("splash-full-bleed", family: "splash", rightToLeft: true,
                          panels: [.rect(-0.02, -0.02, 1.04, 1.04, border: false)], seed: 90,
                          extras: { $0.bubble(CGRect(x: 0.6, y: 0.1, width: 0.25, height: 0.16)) }, expectWhole: true))
        pages.append(b.page("splash-speedlines", family: "splash", rightToLeft: true,
                          panels: [.rect(-0.02, -0.02, 1.04, 1.04, border: false, art: .speedLines)], seed: 93,
                          extras: { $0.bubble(CGRect(x: 0.15, y: 0.6, width: 0.25, height: 0.16)) }, expectWhole: true))
        pages.append(b.page("splash-framed", family: "splash", rightToLeft: true,
                          panels: [.rect(m, m, 1 - 2 * m, 1 - 2 * m)], seed: 91,
                          extras: { $0.caption(at: pt(0.48, 0.97)) }, expectWhole: true))
        pages.append(b.page("splash-with-bubbles-off-art", family: "splash", rightToLeft: false,
                          panels: [.rect(m, m, 1 - 2 * m, 1 - 2 * m)], seed: 92, extras: {
                              $0.bubble(CGRect(x: 0.03, y: 0.3, width: 0.2, height: 0.14))
                              $0.bubble(CGRect(x: 0.75, y: 0.75, width: 0.22, height: 0.14))
                          }, expectWhole: true))

        for (i, rtl) in [true, false].enumerated() {
            let colW: CGFloat = 0.38, h = (1 - 2 * m - 3 * g) / 4
            let leftX: CGFloat = 0.08, rightX: CGFloat = 1 - 0.08 - colW
            var panels: [Panel] = []
            for x in [rightX, leftX] {
                for row in 0..<4 { panels.append(.rect(x, m + CGFloat(row) * (h + g), colW, h)) }
            }
            let order = rtl ? Array(0..<8) : [4, 5, 6, 7, 0, 1, 2, 3]
            pages.append(b.page("4-koma-\(rtl ? "rtl" : "ltr")", family: "4-koma", rightToLeft: rtl, panels: panels,
                              order: order, seed: UInt64(100 + i)))
        }

        do {
            let big = Panel.rect(m, m, 1 - 2 * m, 0.55)
            let inset = Panel.rect(0.62, 0.38, 0.28, 0.2, art: .white)
            let w = (1 - 2 * m - g) / 2
            let bl = Panel.rect(m, m + 0.55 + g, w, 1 - 2 * m - 0.55 - g), br = Panel.rect(m + w + g, m + 0.55 + g, w, 1 - 2 * m - 0.55 - g)
            pages.append(b.page("inset-panel-rtl", family: "inset", rightToLeft: true, panels: [big, inset, bl, br],
                              order: [0, 3, 2], seed: 110, optional: [inset.box]))
        }

        for (i, rtl) in [true, false].enumerated() {
            let w = (1 - 2 * m - 0.03) / 2, h = (1 - 2 * m - 0.06) / 3
            var panels: [Panel] = []
            for row in 0..<3 {
                for col in 0..<2 { panels.append(.rect(m + CGFloat(col) * (w + 0.03), m + CGFloat(row) * (h + 0.03), w, h, border: false)) }
            }
            pages.append(b.page("borderless-textured-\(rtl ? "rtl" : "ltr")", family: "borderless", rightToLeft: rtl, panels: panels,
                              order: rtl ? [1, 0, 3, 2, 5, 4] : [0, 1, 2, 3, 4, 5], seed: UInt64(120 + i), texture: true))
        }

        for (i, variant) in ["a", "b", "c", "d", "e"].enumerated() {
            let l: CGFloat = 0.072, r: CGFloat = 0.82
            let gg: CGFloat = 0.02
            func diag(_ y: CGFloat) -> CGFloat { 0.32 + (y - 0.08) * (0.12 / 0.42) }
            func midTop(_ x: CGFloat) -> CGFloat { 0.58 - (x - l) * (0.12 / (1 - l)) }
            let bleeds = variant == "a" || variant == "e"
            let top: CGFloat = bleeds ? -0.02 : 0.08, right: CGFloat = bleeds ? 1.02 : r
            var cornerY: CGFloat = 0.5
            for _ in 0..<20 { cornerY = midTop(diag(cornerY)) - gg }
            let big = Panel.quad(pt(diag(top), top), pt(right, top), pt(right, midTop(right) - gg),
                                 pt(diag(cornerY), cornerY), border: false, art: variant == "c" ? .light : .speedLines)
            let rise: CGFloat = 0.21
            func gut(_ base: CGFloat, _ x: CGFloat) -> CGFloat { base - (x - l) * rise }
            let c0top: CGFloat = 0.13, c1: CGFloat = 0.32, c2: CGFloat = 0.48
            func meet(_ f: (CGFloat) -> CGFloat) -> CGPoint {
                var x: CGFloat = 0.35
                for _ in 0..<20 { x = diag(f(x)) - (variant == "e" ? 0 : gg) }
                return pt(x, f(x))
            }
            func column(_ top: @escaping (CGFloat) -> CGFloat, _ bottom: @escaping (CGFloat) -> CGFloat) -> Panel {
                Panel.quad(pt(l, top(l)), meet(top), meet(bottom), pt(l, bottom(l)))
            }
            let p2 = column({ gut(c0top, $0) }, { gut(c1, $0) - gg / 2 })
            let p3 = column({ gut(c1, $0) + gg / 2 }, { gut(c2, $0) - gg / 2 })
            let p4 = column({ gut(c2, $0) + gg / 2 }, { midTop($0) - gg })
            let middle = Panel.quad(pt(l, midTop(l)), pt(r, midTop(r)), pt(r, 0.67), pt(l, 0.67))
            let bottomY: CGFloat = 0.67 + gg
            let smallLeft: CGFloat = 0.57
            let bottomLeft = Panel.rect(l, bottomY, smallLeft - gg - l, 1.02 - bottomY, art: .dark)
            let bottomRight = Panel.rect(smallLeft, bottomY, r - smallLeft, 0.88 - bottomY)
            let panels = [big, p2, p3, p4, middle, bottomRight, bottomLeft]
            let crossings = variant != "c" && variant != "d"
            pages.append(b.page("owner-diagonal-\(variant)", family: "owner layout", rightToLeft: true,
                              panels: panels, seed: UInt64(130 + i), texture: variant == "b", extras: { canvas in
                                  canvas.stroke([big.points[0], big.points[3], big.points[2]])
                                  canvas.caption(at: pt(0.74, 0.9))
                                  guard crossings else { return }
                                  canvas.spikes(at: pt(0.2, midTop(0.2) + 0.01), size: 0.06)
                                  canvas.bubble(CGRect(x: 0.62, y: midTop(0.7) - 0.07, width: 0.13, height: 0.15))
                                  canvas.bubble(CGRect(x: 0.12, y: 0.62, width: 0.18, height: 0.12))
                              }))
        }

        for (i, variant) in ["a", "b"].enumerated() {
            let l: CGFloat = 0.1, split: CGFloat = 0.552, thin: CGFloat = 0.010
            let topRight = Panel.rect(split + thin, -0.02, 1.02 - split - thin, 0.26, art: .light)
            let midRight = Panel.rect(split + thin, 0.26, 1.02 - split - thin, 0.567 - 0.26, art: variant == "a" ? .light : .speedLines)
            let left = Panel.rect(l, 0.074, split - l, 0.567 - 0.074, art: .light)
            let bottom = Panel.rect(l, 0.587, 1.02 - l, 1.02 - 0.587, art: .light)
            pages.append(b.page("owner-staggered-\(variant)", family: "owner layout", rightToLeft: true,
                              panels: [topRight, midRight, left, bottom], seed: UInt64(150 + i), texture: variant == "b",
                              extras: { canvas in
                                  canvas.blot(oval: CGRect(x: 0.47, y: 0.55, width: 0.13, height: 0.11))
                                  canvas.spikes(at: pt(0.535, 0.565), size: 0.02)
                                  canvas.bubble(CGRect(x: 0.15, y: 0.16, width: 0.1, height: 0.2))
                              }))
        }

        for (i, variant) in ["a", "b"].enumerated() {
            let l: CGFloat = 0.1, g: CGFloat = 0.02
            func gut(_ x: CGFloat) -> CGFloat { 0.49 + (x - l) * 0.04 }
            let top = Panel.quad(pt(l, -0.02), pt(1.02, -0.02), pt(1.02, gut(1.02)), pt(l, gut(l)), art: .light)
            let middle = Panel.quad(pt(l, gut(l) + g), pt(1.02, gut(1.02) + g), pt(1.02, 0.635), pt(l, 0.635), art: .white)
            let bottom = Panel.rect(l - 0.025, 0.635 + g, 1.045 - l, 1.02 - 0.635 - g, art: .speedLines)
            pages.append(b.page("owner-sfx-stack-\(variant)", family: "owner layout", rightToLeft: true,
                              panels: [top, middle, bottom], seed: UInt64(160 + i), texture: variant == "b",
                              extras: { canvas in
                                  for (x, w) in [(CGFloat(0.42), CGFloat(0.03)), (0.6, 0.035)] {
                                      canvas.blot([pt(x, 0.36), pt(x + w, 0.36), pt(x + w - 0.1, 0.6), pt(x - 0.1, 0.6)])
                                  }
                                  canvas.blot([pt(0.62, 0.7), pt(0.7, 0.636), pt(0.74, 0.636), pt(0.72, 0.72)])
                                  canvas.bubble(CGRect(x: 0.08, y: 0.78, width: 0.2, height: 0.14))
                              }))
        }

        for (i, variant) in ["a", "b"].enumerated() {
            let room = Panel.quad(pt(0, 0), pt(0.74, 0), pt(0.64, 1), pt(0, 1), art: .dark)
            let slanted = Panel.quad(pt(0.755, 0), pt(1, 0), pt(1, 1), pt(0.655, 1), art: .dark)
            pages.append(b.page("owner-floorboards-\(variant)", family: "owner layout", rightToLeft: true,
                              panels: [room, slanted], order: [1, 0], seed: UInt64(170 + i),
                              extras: { canvas in
                                  func board(_ from: CGFloat, _ to: CGFloat) {
                                      let y: CGFloat = 0.89, h: CGFloat = 0.015
                                      canvas.context.setFillColor(CGColor(gray: 1, alpha: 1))
                                      canvas.context.addPath(canvas.path([pt(from, y), pt(to, y), pt(to, y + h), pt(from, y + h)]))
                                      canvas.context.fillPath()
                                      canvas.stroke([pt(from, y), pt(to, y)], width: 3)
                                      canvas.stroke([pt(from, y + h), pt(to, y + h)], width: 3)
                                  }
                                  board(0, 0.2)
                                  board(0.27, 0.42)
                                  board(0.46, 0.56)
                                  canvas.blot([pt(0.56, 0.8), pt(0.62, 0.8), pt(0.625, 0.93), pt(0.56, 0.93)])
                              }))
        }
        return pages
    }
}
