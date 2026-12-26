import Accelerate
import CoreGraphics
import Foundation

enum HonbakoPanelBorderFinder {
    struct Options: Sendable {
        var ink: UInt8 = 150
        var paper: UInt8 = 222
        var widestGutter = 0.12
        var thinnestPanel = 0.08
        var widestLearned = 0.06
        var maximumSlope = 0.42
        var minimumBordered = 0.34, minimumWhite = 0.55
        var doubtfulBordered = 0.42, doubtfulWhite = 0.88
        var clear = 0.7
        var rowPreference = 0.12
        var end = 0.02
        var textBands = 10
        var largestBubble = 0.12
        var mostVotes = 4000
        var minimumDrawing = 0.3
        static let standard = Options()
    }

    static func detect(in image: CGImage, rightToLeft: Bool, options: Options = .standard) -> [CGRect]? {
        guard let page = Page(image, options: options) else { return [] }
        guard !page.isText else { return nil }
        return page.panels(rightToLeft: rightToLeft)
    }

    private struct Run { var along: Float, middle: Float, width: Float }

    private struct Runs {
        let all: [Run]
        private let starts: [Int32]

        init(_ all: [Run], lines: Int) {
            self.all = all
            var starts = [Int32](repeating: 0, count: lines + 1)
            for run in all { starts[Int(run.along) + 1] += 1 }
            for line in 0..<lines { starts[line + 1] += starts[line] }
            self.starts = starts
        }

        @inline(__always)
        func near(_ place: Double, line: Int, reach: Double, _ visit: (Run) -> Void) {
            var low = Int(starts[line]), high = Int(starts[line + 1])
            let end = high
            while low < high {
                let middle = (low + high) / 2
                if Double(all[middle].middle) < place - reach { low = middle + 1 } else { high = middle }
            }
            while low > Int(starts[line]), abs(Double(all[low - 1].middle) - place) <= reach { low -= 1 }
            while low < end, Double(all[low].middle) <= place + reach + 1 {
                if abs(Double(all[low].middle) - place) <= reach { visit(all[low]) }
                low += 1
            }
        }
    }

    private struct Line {
        var isRow: Bool
        var slope: Double, offset: Double, start: Double
        var bordered: Double, white: Double
        var openEnds: Int
        var width: Double, length: Double
    }

    private typealias Shape = [CGPoint]
    private struct Edge { var x: Double, y: Double, dx: Double, dy: Double }

    private final class Part {
        let shape: Shape, edges: [Edge]
        let rows: Runs, columns: Runs
        var lines: [[Line]?] = [nil, nil]
        var cuts: [Int: (before: Part, after: Part)] = [:]

        init(shape: Shape, edges: [Edge], rows: Runs, columns: Runs) {
            (self.shape, self.edges, self.rows, self.columns) = (shape, edges, rows, columns)
        }
    }

    private static let paperBit: UInt8 = 0x80, inkBit: UInt8 = 0x01

    private final class Page {
        let width: Int, height: Int
        let kinds: [UInt8]
        let options: Options
        let unit: Double
        let drawing: CGRect
        let isText: Bool
        let rowRuns: Runs, columnRuns: Runs
        var rowWidths: [Double] = [], columnWidths: [Double] = []
        var learning = true
        var hasClearGutter = false

        init?(_ image: CGImage, options: Options) {
            let reduce = max(1, Double(image.height) / 1600, Double(image.width) / 2400)
            let w = Int(Double(image.width) / reduce), h = Int(Double(image.height) / reduce)
            guard w >= 200, h >= 200, image.width * image.height <= 120_000_000,
                  let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
                  let data = context.data else { return nil }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            var kinds = [UInt8](repeating: 0, count: w * h)
            let table = (0...255).map { level -> UInt8 in
                (level >= options.paper ? HonbakoPanelBorderFinder.paperBit : 0) | (level < options.ink ? HonbakoPanelBorderFinder.inkBit : 0)
            }
            let told = kinds.withUnsafeMutableBytes { kinds -> Bool in
                var source = vImage_Buffer(data: data, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
                var result = vImage_Buffer(data: kinds.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
                return vImageTableLookUp_Planar8(&source, &result, table, vImage_Flags(kvImageNoFlags)) == kvImageNoError
            }
            guard told else { return nil }
            self.kinds = kinds
            width = w; height = h
            self.options = options
            unit = min(Double(h), 1.5 * Double(w))
            var rows = [Int](repeating: 0, count: h), across = [UInt16](repeating: 0, count: w), total = 0
            kinds.withUnsafeBufferPointer { kinds in
                across.withUnsafeMutableBufferPointer { across in
                    for y in 0..<h {
                        let line = kinds.baseAddress! + y * w
                        var drawn: UInt16 = 0
                        for x in 0..<w {
                            let one: UInt16 = line[x] < HonbakoPanelBorderFinder.paperBit ? 1 : 0
                            across[x] &+= one
                            drawn &+= one
                        }
                        rows[y] = Int(drawn)
                        total += Int(drawn)
                    }
                }
            }
            let columns = across.map(Int.init)
            guard total > 0 else { return nil }
            let specks = max(1, total / 5000)
            func ends(_ counts: [Int]) -> (Int, Int) {
                var low = 0, high = counts.count - 1, seen = counts[0]
                while seen < specks, low < high { low += 1; seen += counts[low] }
                seen = counts[high]
                while seen < specks, high > low { high -= 1; seen += counts[high] }
                return (low, high + 1)
            }
            let (left, right) = ends(columns), (top, bottom) = ends(rows)
            var bands = 0, blank = 0
            for y in top..<bottom {
                if rows[y] == 0 { blank += 1 } else { if blank >= 4 { bands += 1 }; blank = 0 }
            }
            isText = bands >= options.textBands
            drawing = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            let widest = Int(options.widestGutter * unit)
            var turned = [UInt8](repeating: 0, count: w * h)
            let lies = kinds.withUnsafeBytes { kinds in
                turned.withUnsafeMutableBytes { turned -> Bool in
                    var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: kinds.baseAddress), height: vImagePixelCount(h),
                                               width: vImagePixelCount(w), rowBytes: w)
                    var result = vImage_Buffer(data: turned.baseAddress, height: vImagePixelCount(w), width: vImagePixelCount(h), rowBytes: h)
                    return vImageRotate90_Planar8(&source, &result, UInt8(kRotate90DegreesCounterClockwise), 0,
                                                  vImage_Flags(kvImageNoFlags)) == kvImageNoError
                }
            }
            guard lies else { return nil }
            columnRuns = Self.runs(kinds, lines: h, length: w, widest: widest) { $0 * w }
            rowRuns = Self.runs(turned, lines: w, length: h, widest: widest) { (w - 1 - $0) * h }
        }

        private static func runs(_ kinds: [UInt8], lines: Int, length: Int, widest: Int, start: (Int) -> Int) -> Runs {
            var found: [Run] = []
            kinds.withUnsafeBytes { kinds in
                for line in 0..<lines {
                    let base = start(line)
                    @inline(__always) func next(_ k: Int, paper: Bool) -> Int {
                        var k = k
                        let flip: UInt64 = paper ? 0 : ~0
                        while k + 8 <= length {
                            let eight = UInt64(littleEndian: kinds.loadUnaligned(fromByteOffset: base + k, as: UInt64.self))
                            let hits = (eight ^ flip) & 0x8080_8080_8080_8080
                            if hits != 0 { return k + hits.trailingZeroBitCount >> 3 }
                            k += 8
                        }
                        while k < length, (kinds[base + k] >= HonbakoPanelBorderFinder.paperBit) != paper { k += 1 }
                        return k
                    }
                    @inline(__always) func dark(_ from: Int, _ by: Int) -> Bool {
                        var i = from, left = 3
                        while left > 0, i >= 0, i < length {
                            if kinds[base + i] & HonbakoPanelBorderFinder.inkBit != 0 { return true }
                            i += by; left -= 1
                        }
                        return false
                    }
                    var k = 0
                    while true {
                        let first = next(k, paper: true)
                        guard first < length else { break }
                        k = next(first, paper: false)
                        let size = k - first
                        guard size >= 3, size <= widest, first > 0, k < length, dark(first - 1, -1), dark(k, 1) else { continue }
                        found.append(Run(along: Float(line), middle: Float(first + k - 1) / 2, width: Float(size)))
                    }
                }
            }
            return Runs(found, lines: lines)
        }

        func panels(rightToLeft: Bool) -> [CGRect] {
            guard Double(drawing.width * drawing.height) >= options.minimumDrawing * Double(width * height) else { return [] }
            let whole = [CGPoint(x: drawing.minX, y: drawing.minY), CGPoint(x: drawing.maxX, y: drawing.minY),
                         CGPoint(x: drawing.maxX, y: drawing.maxY), CGPoint(x: drawing.minX, y: drawing.maxY)]
            var shapes: [Shape] = []
            let page = part(whole, rows: rowRuns, columns: columnRuns)
            findLines(in: [page])
            split(page, rightToLeft: rightToLeft, into: &shapes, depth: 0)
            guard hasClearGutter else { return [] }
            rowWidths = Self.gutterWidths(rowWidths)
            columnWidths = Self.gutterWidths(columnWidths)
            learning = false
            shapes = []
            split(page, rightToLeft: rightToLeft, into: &shapes, depth: 0)
            guard shapes.count >= 2 else { return [] }
            var boxes = shapes.map(inkBox(of:))
            var k = 0
            while k < boxes.count, boxes.count > 1 {
                let bubble = boxes[k]
                func shared(_ other: CGRect) -> CGFloat { min(bubble.maxY, other.maxY) - max(bubble.minY, other.minY) }
                guard isOval(bubble), let beside = boxes.indices.filter({ $0 != k }).max(by: { shared(boxes[$0]) < shared(boxes[$1]) }),
                      shared(boxes[beside]) >= bubble.height / 2 else { k += 1; continue }
                boxes[min(k, beside)] = bubble.union(boxes[beside])
                boxes.remove(at: max(k, beside))
                k = 0
            }
            guard boxes.count >= 2 else { return [] }
            return boxes.map {
                CGRect(x: $0.minX / CGFloat(width), y: $0.minY / CGFloat(height),
                       width: $0.width / CGFloat(width), height: $0.height / CGFloat(height))
            }
        }

        private func isOval(_ box: CGRect) -> Bool {
            guard Double(box.width * box.height) <= options.largestBubble * Double(width * height) else { return false }
            let w = box.width * 0.1, h = box.height * 0.1
            for corner in [CGRect(x: box.minX, y: box.minY, width: w, height: h), CGRect(x: box.maxX - w, y: box.minY, width: w, height: h),
                           CGRect(x: box.minX, y: box.maxY - h, width: w, height: h), CGRect(x: box.maxX - w, y: box.maxY - h, width: w, height: h)] {
                for y in Int(corner.minY)..<min(height, Int(corner.maxY)) {
                    for x in Int(corner.minX)..<min(width, Int(corner.maxX)) where kinds[y * width + x] < HonbakoPanelBorderFinder.paperBit { return false }
                }
            }
            return true
        }

        private static func gutterWidths(_ widths: [Double]) -> [Double] {
            guard let widest = widths.max() else { return [] }
            return widths.filter { $0 >= widest / 2 }
        }

        private func split(_ part: Part, rightToLeft: Bool, into shapes: inout [Shape], depth: Int) {
            guard depth < 14, let cut = bestCut(of: part) else { shapes.append(part.shape); return }
            let line = cut.line
            if line.openEnds == 2 ? line.bordered >= options.doubtfulBordered && line.white >= (isWide(line) ? 0.65 : 0.93)
                : isClear(line) && (isWide(line) || line.white >= 0.96) {
                hasClearGutter = true
            }
            if learning, isClear(line), line.openEnds == 2, line.width <= options.widestLearned * unit {
                if line.isRow { rowWidths.append(line.width) } else { columnWidths.append(line.width) }
            }
            let swaps = !line.isRow && rightToLeft
            for part in swaps ? [cut.after, cut.before] : [cut.before, cut.after] {
                split(part, rightToLeft: rightToLeft, into: &shapes, depth: depth + 1)
            }
        }

        private func part(_ shape: Shape, rows: Runs, columns: Runs) -> Part {
            let edges = edges(of: shape)
            return Part(shape: shape, edges: edges, rows: inside(edges, rows, isRow: true), columns: inside(edges, columns, isRow: false))
        }

        private func inside(_ edges: [Edge], _ runs: Runs, isRow: Bool) -> Runs {
            var kept: [Run] = []
            kept.reserveCapacity(runs.all.count)
            for run in runs.all where contains(edges, x: Double(isRow ? run.along : run.middle), y: Double(isRow ? run.middle : run.along)) {
                kept.append(run)
            }
            return Runs(kept, lines: isRow ? width : height)
        }

        private func findLines(in parts: [Part]) {
            var found = [[Line]](repeating: [], count: parts.count * 2)
            found.withUnsafeMutableBufferPointer { found in
                nonisolated(unsafe) let found = found, parts = parts
                DispatchQueue.concurrentPerform(iterations: found.count) { k in
                    found[k] = self.lines(in: parts[k / 2], isRow: k % 2 == 0)
                }
            }
            for (k, lines) in found.enumerated() { parts[k / 2].lines[k % 2] = lines }
        }

        private func isClear(_ line: Line) -> Bool { line.bordered >= options.clear && line.white >= options.clear }

        private func isWide(_ line: Line) -> Bool { line.width >= 0.012 * unit }

        private func isPlausible(_ line: Line) -> Bool {
            guard line.bordered >= options.minimumBordered, line.white >= options.minimumWhite, line.openEnds >= 1 else { return false }
            if !isWide(line) {
                if abs(line.slope) > 0.05 {
                    guard line.white >= 0.88, line.bordered >= (line.openEnds == 2 ? 0.6 : 0.85) else { return false }
                } else {
                    guard line.white >= (line.openEnds == 2 ? 0.7 : 0.88) else { return false }
                }
            }
            let known = learning ? [] : line.isRow ? rowWidths : columnWidths
            if isClear(line) { return line.width >= 0.6 * (known.min() ?? 0) }
            if !known.isEmpty {
                guard known.contains(where: { abs(line.width - $0) <= max(2.5, 0.3 * $0) }) else { return false }
            } else if line.openEnds < 2, line.bordered < 0.45 || line.white < 0.8 {
                return false
            }
            return line.bordered >= options.doubtfulBordered || (line.white >= options.doubtfulWhite && line.openEnds == 2)
        }

        private func bestCut(of part: Part) -> (line: Line, before: Part, after: Part)? {
            var best: (score: Double, index: Int, line: Line, before: Shape, after: Shape)?
            for (index, line) in part.lines.flatMap({ $0 ?? [] }).enumerated() where isPlausible(line) {
                let score = line.bordered + 0.5 * line.white + 0.1 * Double(line.openEnds)
                    + (line.isRow ? (line.openEnds == 2 && line.bordered >= 0.6 && line.white >= 0.8 ? 0.35 : options.rowPreference) : 0)
                    - 0.2 * abs(line.slope)
                    - (line.bordered < 0.6 && line.openEnds < 2 ? 0.5 : 0)
                guard score > best?.score ?? -.infinity else { continue }
                let before = clip(part.shape, by: line, keepingAfter: false), after = clip(part.shape, by: line, keepingAfter: true)
                let along = line.length * (1 + line.slope * line.slope).squareRoot()
                guard min(area(before), area(after)) >= options.thinnestPanel * unit * along else { continue }
                best = (score, index, line, before, after)
            }
            guard let best else { return nil }
            let parts = part.cuts[best.index] ?? {
                let made = (before: self.part(best.before, rows: part.rows, columns: part.columns),
                            after: self.part(best.after, rows: part.rows, columns: part.columns))
                findLines(in: [made.before, made.after])
                return made
            }()
            part.cuts[best.index] = parts
            return (best.line, parts.before, parts.after)
        }

        private func lines(in part: Part, isRow: Bool) -> [Line] {
            let shape = part.shape, runs = isRow ? part.rows : part.columns
            let alongs = shape.map { Double(isRow ? $0.x : $0.y) }, acrosses = shape.map { Double(isRow ? $0.y : $0.x) }
            guard let start = alongs.min(), let end = alongs.max(), let low = acrosses.min(), let high = acrosses.max() else { return [] }
            let length = end - start
            guard length >= 60, high - low >= 80 else { return [] }
            let count = runs.all.count
            guard Double(count) >= 0.2 * length else { return [] }

            let step = max(3 / length, 0.003), steps = Int(options.maximumSlope / step)
            let margin = options.maximumSlope * length, scale = 2.0 / 3
            let bins = Int((high - low + 2 * margin) * scale) + 4
            let thin = max(1, (count + options.mostVotes - 1) / options.mostVotes)
            let voters = thin == 1 ? runs.all : Swift.stride(from: 0, to: count, by: thin).map { runs.all[$0] }
            let needed = 0.24 * length / Double(thin)
            let least = Int32(needed.rounded(.up))
            var peaks: [(votes: Int, slope: Double, offset: Double, rank: Double)] = []
            var votes = [Int32](repeating: 0, count: bins + 2)
            let us = voters.map { Float(Double($0.along) - start) }, vs = voters.map { Float((Double($0.middle) - low + margin) * scale) }
            var places = [Float](repeating: 0, count: us.count), chosen = [Int32](repeating: 0, count: us.count)
            for k in -steps...steps {
                let slope = Double(k) * step
                var tilt = -Float(slope * scale)
                let voting = vDSP_Length(us.count)
                vDSP_vsmul(us, 1, &tilt, &places, 1, voting)
                vDSP_vadd(vs, 1, places, 1, &places, 1, voting)
                vDSP_vfix32(places, 1, &chosen, 1, voting)
                votes.withUnsafeMutableBufferPointer { votes in
                    votes.update(repeating: 0)
                    let last = Int32(bins)
                    chosen.withUnsafeBufferPointer { chosen in
                        for b in chosen { votes[Int(min(max(b, 0), last))] &+= 1 }
                    }
                    var most: Int32 = 0
                    for b in 0..<bins { most = max(most, votes[b] &+ votes[b + 1]) }
                    guard most >= least else { return }
                    var top: [(Int, Int)] = []
                    for b in 0..<bins {
                        let sum = votes[b] &+ votes[b + 1]
                        guard sum >= least else { continue }
                        let n = Int(sum)
                        guard top.count < 10 || n > top[9].0 else { continue }
                        top.append((n, b))
                        top.sort { $0.0 > $1.0 }
                        if top.count > 10 { top.removeLast() }
                    }
                    for (n, b) in top {
                        peaks.append((n, slope, Double(b + 1) / scale + low - margin,
                                      Double(n) - abs(slope) * length * 0.05 / Double(thin)))
                    }
                }
            }
            peaks.sort { $0.rank > $1.rank }
            var found: [Line] = [], missed = 0
            for peak in peaks {
                guard found.count + missed < 24 else { break }
                let middle = peak.offset + peak.slope * length / 2
                if found.contains(where: { abs($0.offset + $0.slope * length / 2 - middle) < 10 }) { continue }
                if let line = measure(slope: peak.slope, offset: peak.offset, runs: runs, isRow: isRow, start: start,
                                      length: length, edges: part.edges) { found.append(line) } else { missed += 1 }
            }
            return found
        }

        private func measure(slope: Double, offset: Double, runs: Runs, isRow: Bool, start: Double, length: Double,
                             edges: [Edge]) -> Line? {
            let lines = max(0, Int(start))...max(0, min((isRow ? self.width : height) - 1, Int(start + length) + 1))
            var near: [Run] = []
            for line in lines {
                runs.near(offset + slope * (Double(line) - start), line: line, reach: 4) { near.append($0) }
            }
            guard near.count >= 10 else { return nil }
            let widths = near.map(\.width).sorted()
            let width = Double(widths[widths.count / 2]), spread = max(2, width * 0.25)
            let alike = near.filter { abs(Double($0.width) - width) <= spread }
            guard alike.count >= 10 else { return nil }
            var su = 0.0, sv = 0.0, suu = 0.0, suv = 0.0
            for run in alike {
                let u = Double(run.along) - start, v = Double(run.middle)
                su += u; sv += v; suu += u * u; suv += u * v
            }
            let n = Double(alike.count), spreadU = n * suu - su * su
            guard spreadU > 0 else { return nil }
            let tilt = (n * suv - su * sv) / spreadU, base = (sv - tilt * su) / n

            let quarter = max(1, Int(width * 0.25))
            var first = -1, last = -1
            var white: [Bool] = []
            for u in Int(start)..<Int(start + length) {
                let v = base + tilt * (Double(u) - start)
                let x = isRow ? u : Int(v), y = isRow ? Int(v) : u
                guard x >= 0, y >= 0, x < self.width, y < height,
                      contains(edges, x: isRow ? Double(u) : v, y: isRow ? v : Double(u)) else { continue }
                if first < 0 { first = u }
                last = u
                func isPaper(_ d: Int) -> Bool {
                    let px = isRow ? x : min(max(x + d, 0), self.width - 1), py = isRow ? min(max(y + d, 0), height - 1) : y
                    return kinds[py * self.width + px] >= HonbakoPanelBorderFinder.paperBit
                }
                white.append(isPaper(0) && isPaper(-quarter) && isPaper(quarter))
            }
            guard white.count >= 60 else { return nil }
            var bordered = 0
            for u in max(first, lines.lowerBound)...max(first, min(last, lines.upperBound)) {
                var has = false
                runs.near(base + tilt * (Double(u) - start), line: u, reach: 2.5) { run in
                    if abs(Double(run.width) - width) <= spread { has = true }
                }
                if has { bordered += 1 }
            }
            let end = min(white.count / 5, max(Int(0.03 * Double(white.count)), Int(options.end * unit)))
            func open(_ part: ArraySlice<Bool>) -> Int { Double(part.count(where: { $0 })) > 0.95 * Double(part.count) ? 1 : 0 }
            return Line(isRow: isRow, slope: tilt, offset: base, start: start,
                        bordered: Double(bordered) / Double(white.count),
                        white: Double(white.count(where: { $0 })) / Double(white.count),
                        openEnds: open(white.prefix(end)) + open(white.suffix(end)), width: width, length: Double(white.count))
        }

        private func edges(of shape: Shape) -> [Edge] {
            shape.indices.map { i in
                let p = shape[i], q = shape[(i + 1) % shape.count]
                return Edge(x: p.x, y: p.y, dx: q.x - p.x, dy: q.y - p.y)
            }
        }

        @inline(__always) private func contains(_ edges: [Edge], x: Double, y: Double) -> Bool {
            for e in edges where e.dx * (y - e.y) - e.dy * (x - e.x) < 0 { return false }
            return true
        }

        private func clip(_ shape: Shape, by line: Line, keepingAfter: Bool) -> Shape {
            func side(_ p: CGPoint) -> Double {
                let u = line.isRow ? p.x : p.y, v = line.isRow ? p.y : p.x
                let d = v - (line.offset + line.slope * (u - line.start))
                return keepingAfter ? d : -d
            }
            var result: Shape = []
            for i in shape.indices {
                let p = shape[i], q = shape[(i + 1) % shape.count], a = side(p), b = side(q)
                if a >= 0 { result.append(p) }
                if a * b < 0 {
                    let t = a / (a - b)
                    result.append(CGPoint(x: p.x + t * (q.x - p.x), y: p.y + t * (q.y - p.y)))
                }
            }
            return result
        }

        private func area(_ shape: Shape) -> Double {
            guard shape.count > 2 else { return 0 }
            return abs(shape.indices.reduce(0.0) { sum, i in
                let p = shape[i], q = shape[(i + 1) % shape.count]
                return sum + Double(p.x * q.y - q.x * p.y)
            }) / 2
        }

        private func inkBox(of shape: Shape) -> CGRect {
            let xs = shape.map(\.x), ys = shape.map(\.y), edges = edges(of: shape)
            let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            let x0 = max(0, Int(box.minX)), x1 = min(width, Int(box.maxX)), y0 = max(0, Int(box.minY)), y1 = min(height, Int(box.maxY))
            guard x1 - x0 > 8, y1 - y0 > 8 else { return box }
            var rows = [Int](repeating: 0, count: y1 - y0), columns = [Int](repeating: 0, count: x1 - x0)
            for y in y0..<y1 {
                for x in x0..<x1 where kinds[y * width + x] < HonbakoPanelBorderFinder.paperBit && contains(edges, x: Double(x), y: Double(y)) {
                    rows[y - y0] += 1; columns[x - x0] += 1
                }
            }
            func ends(_ counts: [Int]) -> (Int, Int)? {
                guard let a = counts.firstIndex(where: { $0 > 3 }), let b = counts.lastIndex(where: { $0 > 3 }), b - a > 8 else { return nil }
                return (a, b)
            }
            guard let (left, right) = ends(columns), let (top, bottom) = ends(rows) else { return box }
            return CGRect(x: x0 + left, y: y0 + top, width: right - left + 1, height: bottom - top + 1)
        }
    }
}
