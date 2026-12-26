import CoreGraphics
import Foundation
import HonbakoKit
import simd

struct HonbakoBoundBook: Hashable {
    enum Binding: Hashable { case paperback, hardback }

    var binding: Binding
    var art: CGSize
    var pages: Int
    var spineOnRight: Bool

    var millimetre: Float { Float(art.height) / 190 }
    var pageBlock: Float { min(34, max(5.5, Float(pages) * (binding == .hardback ? 0.062 : 0.056))) * millimetre }
    var board: Float { (binding == .hardback ? 2.3 : 0.45) * millimetre }
    var thickness: Float { pageBlock + board * 2 }
    var clothWidth: Float { binding == .hardback ? 15.5 * millimetre : 0 }
    var width: Float { Float(art.width) + clothWidth }
    var artOffset: Float { (spineOnRight ? -1 : 1) * clothWidth / 2 }
}

extension HonbakoBoundBook {
    struct Colours {
        var cloth: SIMD3<Float>

        init(for own: HonbakoCoverTint?) {
            cloth = [0.17, 0.18, 0.20]
            guard let own else { return }
            let (hue, saturation, _) = HonbakoCoverTint.hsb(red: own.red, green: own.green, blue: own.blue)
            func color(_ c: (Double, Double, Double)) -> SIMD3<Float> { [Float(c.0), Float(c.1), Float(c.2)] }
            if saturation >= 0.10 { cloth = color(HonbakoCoverTint.rgb(hue: hue, saturation: max(0.45, saturation * 0.85), brightness: 0.36)) }
        }
    }

    static func binding(of book: HonbakoBook) -> Binding { book.formats == [.epub] ? .hardback : .paperback }

    @MainActor static func pages(of book: HonbakoBook) -> Int {
        let hard = binding(of: book) == .hardback
        guard let count = HonbakoLastSpreadStore.shared.pageCount(for: HonbakoLastSpreadStore.key(for: book.manga)), count > 0 else { return hard ? 300 : 168 }
        return hard ? max(120, count / 2) : max(24, count)
    }

    static func spineOnRight(_ book: HonbakoBook) -> Bool {
        let viewer = book.manga.viewer, defaults = UserDefaults.standard, own = defaults.string(forKey: ReadingMode.preferenceKey(for: book.manga.identifier))
        if binding(of: book) == .hardback { return own == "rtl" }
        return ReadingMode.resolve(series: own, default: defaults.string(forKey: ReadingMode.preferenceKey) ?? "auto",
                                   source: ReadingMode.sourceMode(viewer: viewer), sourceDecidesReader: viewer != .unknown) == .rtl
    }
}

struct HonbakoBoundVertex {
    var x: Float = 0, y: Float = 0, z: Float = 0, part: Float = 0
    var nx: Float = 0, ny: Float = 0, nz: Float = 1, ao: Float = 1
    var u: Float = 0, v: Float = 0, ex: Float = 0, ey: Float = 0
}

struct HonbakoBoundBookMesh {
    private(set) var vertices: [HonbakoBoundVertex] = []
    private(set) var indices: [UInt16] = []

    private struct Point { var p: SIMD2<Float>; var n = SIMD2<Float>(0, 1); var u: Float; var part: Float; var limit: Float; var ex: Float = 0 }

    init(_ book: HonbakoBoundBook) {
        let mm = book.millimetre, half = Float(book.art.height) / 2
        let outer = Self.profile(book)
        cover(outer, book: book, half: half)
        block(book, half: half, mm: mm)
        if book.spineOnRight {
            for i in vertices.indices { vertices[i].x.negate(); vertices[i].nx.negate(); if vertices[i].part == 0 || vertices[i].part == 2 { vertices[i].u = 1 - vertices[i].u } }
        }
    }

    private static func profile(_ book: HonbakoBoundBook) -> [Point] {
        let mm = book.millimetre, w = book.width, t = book.thickness / 2, half = Float(book.art.height) / 2
        let left = -w / 2, right = w / 2, artLeft = right - Float(book.art.width)
        let corner = (book.binding == .hardback ? 2.6 : 1.3) * mm
        func limit(_ x: Float) -> Float {
            let into = corner - (right - x)
            return into > 0 ? half - (corner - (max(0, corner * corner - into * into)).squareRoot()) : half
        }
        var front: [Point] = []
        func add(_ x: Float, _ z: Float, _ part: Float, ex: Float = 0) {
            front.append(.init(p: [x, z], u: (x - artLeft) / Float(book.art.width), part: part, limit: limit(x), ex: ex))
        }
        if book.binding == .paperback {
            func lift(_ x: Float) -> Float { let k = max(0, (x - right * 0.35) / (right * 0.65)); return 0.9 * mm * k * k }
            func score(_ x: Float) -> Float { let d = (x - left - 6.5 * mm) / (0.75 * mm); return -0.42 * mm * exp(-d * d) }
            for i in 0...8 { let x = right - corner * (1 - cos(Float(i) / 8 * .pi / 2)); add(x, t + lift(x), 0) }
            for i in 1...10 { let x = right - corner - (right - corner - (left + 9 * mm)) * Float(i) / 10; add(x, t + lift(x), 0) }
            for i in 1...14 { let x = left + 9 * mm - 7.6 * mm * Float(i) / 14; add(x, t + score(x), 0) }
        } else {
            for i in 0...8 { let x = right - corner * (1 - cos(Float(i) / 8 * .pi / 2)); add(x, t, 0) }
            add(artLeft + 0.01, t, 0); add(artLeft, t, 0)
            add(artLeft, t, 1); add(artLeft - 0.25 * mm, t + 0.28 * mm, 1); add(artLeft - 3.2 * mm, t + 0.28 * mm, 1)
            for i in 0...12 {
                let k = Float(i) / 12, x = artLeft - 3.4 * mm - 6.0 * mm * k
                add(x, t + 0.25 * mm - 2.1 * mm * pow(sin(k * .pi), 1.5), 1)
            }
        }
        var points = front
        let start = front.last!.p, r = book.binding == .paperback ? 0.8 * mm : 0
        let steps = book.binding == .paperback ? 6 : 0
        if book.binding == .paperback {
            for i in 0...steps { let a = Float(i) / Float(steps) * .pi / 2; points.append(.init(p: [left + r - r * sin(a), t - r + r * cos(a)], u: 0, part: i == 0 ? 0 : 1, limit: half)) }
            for i in 1...6 { let k = Float(i) / 7; points.append(.init(p: [left - 0.25 * mm * sin(k * .pi), (t - r) * (1 - 2 * k)], u: k, part: 1, limit: half)) }
            for i in 0...steps { let a = Float(i) / Float(steps) * .pi / 2; points.append(.init(p: [left + r - r * cos(a), -t + r - r * sin(a)], u: 1, part: 1, limit: half)) }
        } else {
            for i in 1...20 {
                let a = Float(i) / 20 * .pi
                let bulge = start.x - left
                points.append(.init(p: [start.x - bulge * pow(sin(a), 0.62), start.y * cos(a) * (1 + 0.04 * sin(a))], u: Float(i) / 20, part: 1, limit: half, ex: 1))
            }
        }
        for point in front.reversed() {
            var copy = point; copy.p.y.negate(); if copy.part == 0 { copy.part = 2; copy.u = 1 - copy.u }
            points.append(copy)
        }
        let spine = points.indices.filter { points[$0].part == 1 }
        if let first = spine.first, let last = spine.last, book.binding == .paperback {
            for i in spine { points[i].u = Float(i - first) / Float(max(1, last - first)) }
        }
        for i in points.indices {
            let a = points[max(0, i - 1)].p, b = points[min(points.count - 1, i + 1)].p, d = b - a
            let length = simd_length(d)
            points[i].n = length > 1e-5 ? SIMD2(-d.y, d.x) / -length : [0, 1]
        }
        return points
    }

    private mutating func cover(_ points: [Point], book: HonbakoBoundBook, half: Float) {
        let depth = book.board * 0.92
        func vertex(_ point: Point, _ y: Float, inset: Float, normal: SIMD3<Float>, part: Float, ao: Float = 1) -> HonbakoBoundVertex {
            let p = point.p - point.n * inset
            return .init(x: p.x, y: y, z: p.y, part: part, nx: normal.x, ny: normal.y, nz: normal.z, ao: ao,
                         u: point.u, v: 0.5 - y / (2 * half), ex: part == 4 ? (point.part == 1 ? 1 : 0) : point.ex)
        }
        let bands = 6
        for side in 0..<2 {
            let base = UInt16(vertices.count)
            for point in points {
                for row in 0...bands {
                    let y = point.limit * (1 - 2 * Float(row) / Float(bands))
                    let n = SIMD3(point.n.x, 0, point.n.y) * (side == 0 ? 1 : -1)
                    vertices.append(vertex(point, y, inset: side == 0 ? 0 : depth, normal: n, part: side == 0 ? point.part : 6, ao: side == 0 ? 1 : 0.55))
                }
            }
            grid(base, columns: points.count, rows: bands + 1)
        }
        for end: Float in [1, -1] {
            let base = UInt16(vertices.count)
            for point in points {
                for k in 0...3 {
                    let f = Float(k) / 3, n = simd_normalize(SIMD3(point.n.x * (1 - 2 * f) * 0.9, end * 0.9, point.n.y * (1 - 2 * f) * 0.9))
                    vertices.append(vertex(point, point.limit * end, inset: depth * f, normal: n, part: 4))
                }
            }
            grid(base, columns: points.count, rows: 4)
        }
        for point in [points[0], points[points.count - 1]] {
            let base = UInt16(vertices.count)
            for y in [point.limit, -point.limit] {
                for k in 0...3 {
                    let f = Float(k) / 3, n = simd_normalize(SIMD3(1, 0, point.n.y * (1 - 2 * f)))
                    vertices.append(vertex(point, y, inset: depth * f, normal: n, part: 4))
                }
            }
            grid(base, columns: 2, rows: 4)
        }
    }

    private mutating func block(_ book: HonbakoBoundBook, half: Float, mm: Float) {
        let hard = book.binding == .hardback
        let over = (hard ? 2.8 : 0.25) * mm, t = book.pageBlock / 2
        let right = book.width / 2 - over, left = -book.width / 2 + (hard ? 5 : 0.8) * mm, top = half - over
        func edge(_ k: Float) -> Float { right - (hard ? min(1.8 * mm, t * 0.35) : 0) * (1 - pow(2 * k - 1, 2)) }
        let steps = 10
        var base = UInt16(vertices.count)
        for i in 0...steps {
            let k = Float(i) / Float(steps), z = t * (1 - 2 * k), slope = hard ? (2 * k - 1) * 0.5 : 0
            let n = simd_normalize(SIMD3<Float>(1, 0, slope))
            for y in [top, -top] {
                vertices.append(.init(x: edge(k), y: y, z: z, part: 3, nx: n.x, ny: 0, nz: n.z, ao: hard ? 0.86 : 1, u: y / mm, v: k))
            }
        }
        grid(base, columns: steps + 1, rows: 2)
        for end: Float in [1, -1] {
            base = UInt16(vertices.count)
            for i in 0...steps {
                let k = Float(i) / Float(steps), z = t * (1 - 2 * k)
                for x in [left, edge(k)] {
                    vertices.append(.init(x: x, y: top * end, z: z, part: 3, nx: 0, ny: end, nz: 0.06, ao: hard ? 0.82 : 1, u: x / mm + 400, v: k))
                }
            }
            grid(base, columns: steps + 1, rows: 2)
        }
    }

    private mutating func grid(_ base: UInt16, columns: Int, rows: Int) {
        for c in 0..<(columns - 1) {
            for r in 0..<(rows - 1) {
                let a = base + UInt16(c * rows + r), b = a + 1, d = a + UInt16(rows), e = d + 1
                indices += [a, b, d, b, e, d]
            }
        }
    }
}
