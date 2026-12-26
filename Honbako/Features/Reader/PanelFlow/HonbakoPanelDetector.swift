import CoreGraphics
import Foundation

enum HonbakoPanelDetector {
    struct Options: Sendable {
        var gridLongSide = 560
        var zoomArea = 0.3
        var zoomGridLongSide = 800
        var straightOnly = false
        var cutEdges = [false, false, false, false]
        var zoomFill = 0.85
        var gutterTolerance = 28
        var minimumEdgeAgreement = 0.6
        var minimumGutter = 0.0025
        var minimumPanelArea = 0.015
        var bubbleFill = 0.9
        var maximumBubbleArea = 0.12
        var minimumCoverage = 0.45
        var maximumSlope = 0.42
        var straightSlope = 0.03
        var maximumCrossing = 0.5
        var bridgeGap = 0.12
        var maximumEnclosed = 0.25
        var maximumCrossedGutter = 0.05
        var strokeLength = 0.012
        var minimumFlank = 0.5
        var minimumOpenPaper = 0.7
        var maximumOpenCrossing = 0.12
        var maximumBridges = 3
        var maximumTries = 6
        var speckArea = 0.0004
        var minimumDensity = 0.25
        var columnFirstRatio = 2.0

        static let standard = Options()
    }

    struct Grid: Sendable {
        let width: Int
        let height: Int
        var gutter: [Bool]
        var whitePaper = true

        init(width: Int, height: Int, gutter: [Bool], whitePaper: Bool = true) {
            precondition(gutter.count == width * height)
            self.width = width
            self.height = height
            self.gutter = gutter
            self.whitePaper = whitePaper
        }

        subscript(x: Int, y: Int) -> Bool { gutter[y * width + x] }
    }

    struct Cell: Equatable, Sendable {
        var minX: Int, minY: Int, maxX: Int, maxY: Int
        var width: Int { maxX - minX + 1 }
        var height: Int { maxY - minY + 1 }
        var area: Int { width * height }

        func union(_ other: Cell) -> Cell {
            Cell(minX: min(minX, other.minX), minY: min(minY, other.minY),
                 maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
        }
    }

    static func detect(in image: CGImage, rightToLeft: Bool, options: Options = .standard) -> [CGRect] {
        var byPaper: [CGRect] = [], byBorders: [CGRect]? = []
        withUnsafeMutablePointer(to: &byPaper) { paper in
            withUnsafeMutablePointer(to: &byBorders) { borders in
                nonisolated(unsafe) let paper = paper, borders = borders
                DispatchQueue.concurrentPerform(iterations: 2) { k in
                    if k == 0 {
                        paper.pointee = detectByPaper(in: image, rightToLeft: rightToLeft, options: options)
                    } else {
                        borders.pointee = HonbakoPanelBorderFinder.detect(in: image, rightToLeft: rightToLeft)
                    }
                }
            }
        }
        guard let byBorders else { return [] }
        return combine(byPaper: byPaper, byBorders: byBorders)
    }

    static func combine(byPaper: [CGRect], byBorders: [CGRect]) -> [CGRect] {
        byPaper.count >= byBorders.count ? byPaper : byBorders
    }

    private static func detectByPaper(in image: CGImage, rightToLeft: Bool, options: Options) -> [CGRect] {
        let panels = detectOnce(in: image, rightToLeft: rightToLeft, options: options)
        guard options.zoomArea < 1, panels.count == 2 else { return panels.map(\.rect) }
        var zoomed = options
        zoomed.zoomArea = 1
        zoomed.gridLongSide = options.zoomGridLongSide
        zoomed.straightOnly = true
        var found = [[CGRect]?](repeating: nil, count: panels.count)
        found.withUnsafeMutableBufferPointer { found in
            DispatchQueue.concurrentPerform(iterations: panels.count) { k in
                let r = panels[k].rect, other = panels[1 - k].rect
                var look = zoomed
                look.cutEdges = [abs(r.minX - other.maxX) < 0.05, abs(r.minY - other.maxY) < 0.05,
                                 abs(r.maxX - other.minX) < 0.05, abs(r.maxY - other.minY) < 0.05]
                guard Double(r.width * r.height) >= options.zoomArea, panels[k].fill >= options.zoomFill,
                      let crop = image.cropping(to: CGRect(x: r.minX * CGFloat(image.width), y: r.minY * CGFloat(image.height),
                                                           width: r.width * CGFloat(image.width),
                                                           height: r.height * CGFloat(image.height)).integral) else { return }
                let inner = detectOnce(in: crop, rightToLeft: rightToLeft, options: look)
                let tiled = inner.reduce(0.0) { $0 + Double($1.rect.width * $1.rect.height) }
                guard inner.count >= 2, tiled >= options.zoomFill, inner.allSatisfy({ $0.fill >= options.zoomFill }) else { return }
                found[k] = inner.map {
                    CGRect(x: r.minX + $0.rect.minX * r.width, y: r.minY + $0.rect.minY * r.height,
                           width: $0.rect.width * r.width, height: $0.rect.height * r.height)
                }
            }
        }
        return panels.indices.flatMap { found[$0] ?? [panels[$0].rect] }
    }

    private static func detectOnce(in image: CGImage, rightToLeft: Bool, options: Options) -> [(rect: CGRect, fill: Double)] {
        guard let grid = makeGrid(from: image, options: options) else { return [] }
        let panels = boxes(in: grid, rightToLeft: rightToLeft, options: options)
        guard panels.isEmpty, !grid.whitePaper,
              let white = makeGrid(from: image, options: options, forceWhite: true) else { return panels }
        return boxes(in: white, rightToLeft: rightToLeft, options: options)
    }

    private static func boxes(in grid: Grid, rightToLeft: Bool, options: Options) -> [(rect: CGRect, fill: Double)] {
        let width = CGFloat(grid.width), height = CGFloat(grid.height)
        return leaves(in: grid, rightToLeft: rightToLeft, options: options).map {
            (CGRect(x: CGFloat($0.box.minX) / width, y: CGFloat($0.box.minY) / height,
                    width: CGFloat($0.box.width) / width, height: CGFloat($0.box.height) / height),
             Double($0.cells.count) / Double($0.box.area))
        }
    }

    static func detect(in grid: Grid, rightToLeft: Bool, options: Options = .standard) -> [CGRect] {
        let cells = panels(in: grid, rightToLeft: rightToLeft, options: options)
        let width = CGFloat(grid.width), height = CGFloat(grid.height)
        return cells.map {
            CGRect(x: CGFloat($0.minX) / width, y: CGFloat($0.minY) / height,
                   width: CGFloat($0.width) / width, height: CGFloat($0.height) / height)
        }
    }

    static func makeGrid(from image: CGImage, options: Options = .standard, forceWhite: Bool = false) -> Grid? {
        let sourceWidth = image.width, sourceHeight = image.height
        guard sourceWidth >= 32, sourceHeight >= 32, sourceWidth * sourceHeight <= 120_000_000 else { return nil }
        let reduce = max(1, Double(max(sourceWidth, sourceHeight)) / 1600)
        let width = max(1, Int(Double(sourceWidth) / reduce)), height = max(1, Int(Double(sourceHeight) / reduce))
        guard width >= 8, height >= 8 else { return nil }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = context.data else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let stride = context.bytesPerRow

        func eachOnRing(_ visit: (UnsafePointer<UInt8>) -> Void) {
            for y in [0, 1, height - 1, height - 2] {
                for x in 0..<width { visit(bytes + y * stride + x * 4) }
            }
            for y in 2..<(height - 2) {
                for x in [0, 1, width - 1, width - 2] { visit(bytes + y * stride + x * 4) }
            }
        }
        let ringCount = 4 * width + 4 * (height - 4)
        var levels = [Int](repeating: 0, count: 3 * 256)
        eachOnRing { pixel in
            for c in 0..<3 { levels[c * 256 + Int(pixel[c])] += 1 }
        }
        func channel(_ c: Int) -> Int {
            var below = 0
            return (0..<256).first { below += levels[c * 256 + $0]; return below > ringCount / 2 } ?? 255
        }
        let edge = (channel(0), channel(1), channel(2))
        let tolerance = options.gutterTolerance
        func agreement(with paper: (Int, Int, Int)) -> Double {
            var agreeing = 0
            eachOnRing { pixel in
                if abs(Int(pixel[0]) - paper.0) <= tolerance, abs(Int(pixel[1]) - paper.1) <= tolerance,
                   abs(Int(pixel[2]) - paper.2) <= tolerance { agreeing += 1 }
            }
            return Double(agreeing) / Double(ringCount)
        }
        let paper = !forceWhite && agreement(with: edge) >= options.minimumEdgeAgreement ? edge : (255, 255, 255)

        let cellSize = max(1, Int(ceil(Double(max(width, height)) / Double(options.gridLongSide))))
        let gridWidth = (width + cellSize - 1) / cellSize, gridHeight = (height + cellSize - 1) / cellSize
        var gutter = [Bool](repeating: true, count: gridWidth * gridHeight)
        func range(_ level: Int) -> (UInt8, UInt8) {
            let low = max(0, level - tolerance)
            return (UInt8(low), UInt8(min(255, level + tolerance) - low))
        }
        let (red, reds) = range(paper.0), (green, greens) = range(paper.1), (blue, blues) = range(paper.2)
        var drawn = [UInt8](repeating: 0, count: width)
        drawn.withUnsafeMutableBufferPointer { drawn in
            for cellY in 0..<gridHeight {
                drawn.update(repeating: 0)
                for y in cellY * cellSize..<min(height, (cellY + 1) * cellSize) {
                    UnsafeRawPointer(bytes + y * stride).withMemoryRebound(to: UInt32.self, capacity: width) { line in
                        for x in 0..<width {
                            let pixel = UInt32(littleEndian: line[x])
                            let r = UInt8(truncatingIfNeeded: pixel) &- red
                            let g = UInt8(truncatingIfNeeded: pixel >> 8) &- green
                            let b = UInt8(truncatingIfNeeded: pixel >> 16) &- blue
                            drawn[x] |= (r > reds ? 1 : 0) | (g > greens ? 1 : 0) | (b > blues ? 1 : 0)
                        }
                    }
                }
                for cellX in 0..<gridWidth {
                    var any: UInt8 = 0
                    for x in cellX * cellSize..<min(width, (cellX + 1) * cellSize) { any |= drawn[x] }
                    if any != 0 { gutter[cellY * gridWidth + cellX] = false }
                }
            }
        }
        let white = paper.0 >= 255 - tolerance && paper.1 >= 255 - tolerance && paper.2 >= 255 - tolerance
        return Grid(width: gridWidth, height: gridHeight, gutter: gutter, whitePaper: white)
    }

    static func solidMask(of grid: Grid, channel: Int = 1) -> [Bool] {
        let w = grid.width, h = grid.height
        var cells = [UInt8](repeating: 0, count: w * h)
        var solid = [Bool](repeating: true, count: w * h)
        guard w > 0, h > 0 else { return solid }
        grid.gutter.withUnsafeBufferPointer { gutter in
            cells.withUnsafeMutableBufferPointer { cells in
                for y in 0..<h {
                    for x in 0..<w where gutter[y * w + x] {
                        let i = y * w + x
                        cells[i] = channel == 0 || x == 0 || y == 0 || x == w - 1 || y == h - 1
                            || gutter[i - 1] && gutter[i + 1] && gutter[i - w] && gutter[i + w] ? 1 : 0
                    }
                }
                flood(cells, width: w, height: h, diagonally: channel > 0)
            }
        }
        for _ in 0..<channel {
            let previous = cells
            for y in 0..<h {
                for x in 0..<w where previous[y * w + x] != 2 && grid.gutter[y * w + x] {
                    let i = y * w + x
                    if (x > 0 && previous[i - 1] == 2) || (x < w - 1 && previous[i + 1] == 2)
                        || (y > 0 && previous[i - w] == 2) || (y < h - 1 && previous[i + w] == 2) {
                        cells[i] = 2
                    }
                }
            }
        }
        for i in solid.indices where cells[i] == 2 { solid[i] = false }
        return solid
    }

    private static func flood(_ cells: UnsafeMutableBufferPointer<UInt8>, width w: Int, height h: Int, diagonally: Bool) {
        withUnsafeTemporaryAllocation(of: Int32.self, capacity: w * h) { stack in
            var count = 0
            @inline(__always) func seed(_ i: Int) {
                if cells[i] == 1 { cells[i] = 2; stack[count] = Int32(truncatingIfNeeded: i); count += 1 }
            }
            for x in 0..<w { seed(x); seed((h - 1) * w + x) }
            for y in 0..<h { seed(y * w); seed(y * w + w - 1) }
            while count > 0 {
                count -= 1
                let i = Int(stack[count]), y = i / w, x = i - y * w
                let left = x > 0, right = x < w - 1
                if left { seed(i - 1) }
                if right { seed(i + 1) }
                if y > 0 {
                    seed(i - w)
                    if diagonally { if left { seed(i - w - 1) }; if right { seed(i - w + 1) } }
                }
                if y < h - 1 {
                    seed(i + w)
                    if diagonally { if left { seed(i + w - 1) }; if right { seed(i + w + 1) } }
                }
            }
        }
    }

    struct Region {
        var id: Int32
        var cells: [Int32]
        var box: Cell
    }

    struct Cut {
        var horizontal: Bool
        var slope: Double
        var intercept: Double
        var origin: Int
        var width: Int
        var cost: Int
    }

    static func panels(in grid: Grid, rightToLeft: Bool, options: Options = .standard) -> [Cell] {
        leaves(in: grid, rightToLeft: rightToLeft, options: options).map(\.box)
    }

    private static func leaves(in grid: Grid, rightToLeft: Bool, options: Options) -> [Region] {
        var solid = solidMask(of: grid)
        dropSpecks(&solid, grid: grid, options: options)
        var owner = [Int32](repeating: -1, count: solid.count)
        var cells: [Int32] = []
        var box = Cell(minX: Int.max, minY: Int.max, maxX: Int.min, maxY: Int.min)
        cells.reserveCapacity(solid.count)
        for y in 0..<grid.height {
            for x in 0..<grid.width where solid[y * grid.width + x] {
                let i = y * grid.width + x
                owner[i] = 0
                cells.append(Int32(i))
                box = Cell(minX: min(box.minX, x), minY: min(box.minY, y), maxX: max(box.maxX, x), maxY: max(box.maxY, y))
            }
        }
        guard !cells.isEmpty else { return [] }
        var mass = [Bool](repeating: false, count: solid.count)
        let w = grid.width, h = grid.height
        for y in 1..<max(1, h - 1) {
            for x in 1..<max(1, w - 1) {
                let i = y * w + x
                mass[i] = solid[i] && solid[i - 1] && solid[i + 1] && solid[i - w] && solid[i + w]
            }
        }
        var context = CutContext(grid: grid, owner: owner, mass: mass, options: options, rightToLeft: rightToLeft)
        var leaves: [Region] = []
        context.split(Region(id: 0, cells: cells, box: box), into: &leaves, depth: 0)

        let pageArea = Double(grid.width * grid.height)
        let total = cells.count
        leaves.removeAll { Double($0.box.area) < pageArea * options.minimumPanelArea }
        leaves = mergeBubbles(leaves, owner: context.owner, grid: grid, options: options)

        guard leaves.count >= 2 else { return [] }
        let covered = leaves.reduce(0) { $0 + $1.cells.count }
        guard Double(covered) >= Double(total) * options.minimumCoverage else { return [] }
        return leaves
    }

    static func dropSpecks(_ solid: inout [Bool], grid: Grid, options: Options) {
        let w = grid.width, h = grid.height
        let limit = max(4, Int(Double(w * h) * options.speckArea))
        var runs: [(row: Int32, start: Int32, end: Int32)] = [], piece: [Int32] = [], size: [Int] = []
        func first(_ run: Int32) -> Int32 {
            var run = run
            while piece[Int(run)] != run {
                piece[Int(run)] = piece[Int(piece[Int(run)])]
                run = piece[Int(run)]
            }
            return run
        }
        var above = 0
        for y in 0..<h {
            let row = runs.count
            var x = 0
            while x < w {
                guard solid[y * w + x] else { x += 1; continue }
                let start = x
                while x < w, solid[y * w + x] { x += 1 }
                let new = Int32(runs.count)
                runs.append((Int32(y), Int32(start), Int32(x - 1)))
                piece.append(new)
                size.append(x - start)
                while above < row, Int(runs[above].end) < start - 1 { above += 1 }
                var touching = above
                while touching < row, Int(runs[touching].start) <= x {
                    let a = first(Int32(touching)), b = first(new)
                    if a != b { piece[Int(b)] = a; size[Int(a)] += size[Int(b)] }
                    touching += 1
                }
            }
            above = row
        }
        for (index, run) in runs.enumerated() where size[Int(first(Int32(index)))] <= limit {
            for x in Int(run.start)...Int(run.end) { solid[Int(run.row) * w + x] = false }
        }
    }

    private struct CutContext {
        let grid: Grid
        var owner: [Int32]
        let mass: [Bool]
        let options: Options
        let rightToLeft: Bool
        var nextID: Int32 = 1

        init(grid: Grid, owner: [Int32], mass: [Bool], options: Options, rightToLeft: Bool) {
            self.grid = grid
            self.owner = owner
            self.mass = mass
            self.options = options
            self.rightToLeft = rightToLeft
        }

        var longSide: Int { max(grid.width, grid.height) }
        var minimumRun: Int { max(2, Int((Double(longSide) * options.minimumGutter).rounded())) }
        var minimumSide: Int { Int(Double(grid.width * grid.height) * options.minimumPanelArea * 0.5) }

        mutating func split(_ region: Region, into leaves: inout [Region], depth: Int) {
            guard depth < 40, region.cells.count >= 2 * minimumSide else {
                leaves.append(region)
                return
            }
            let local = local(of: region)
            if options.straightOnly {
                let rows = candidates(in: region, local: local, horizontal: true, maxSlope: options.straightSlope)
                let columns = candidates(in: region, local: local, horizontal: false, maxSlope: options.straightSlope)
                if attempt(rows + columns, region: region, into: &leaves, depth: depth) { return }
                leaves.append(region)
                return
            }
            let straightRows = candidates(in: region, local: local, horizontal: true, maxSlope: options.straightSlope)
                .filter { $0.cost == 0 }
            if !straightRows.isEmpty {
                let straightColumns = candidates(in: region, local: local, horizontal: false, maxSlope: options.straightSlope)
                    .filter { $0.cost == 0 }
                let first = fourKoma(rows: straightRows, columns: straightColumns) ? straightColumns + straightRows : straightRows
                if attempt(first, region: region, into: &leaves, depth: depth) { return }
            }
            if attempt(candidates(in: region, local: local), region: region, into: &leaves, depth: depth) { return }
            leaves.append(region)
        }

        mutating func attempt(_ cuts: [Cut], region: Region, into leaves: inout [Region], depth: Int) -> Bool {
            for cut in cuts {
                guard plausible(cut, region: region) else { continue }
                if cut.cost > 0, !isBridged(cut, region: region) { continue }
                let (before, after) = halves(of: region, along: cut)
                guard before.cells.count >= minimumSide, after.cells.count >= minimumSide,
                      density(before) >= options.minimumDensity, density(after) >= options.minimumDensity else { continue }
                var first = makeRegion(before), second = makeRegion(after)
                if !cut.horizontal && rightToLeft { swap(&first, &second) }
                split(first, into: &leaves, depth: depth + 1)
                split(second, into: &leaves, depth: depth + 1)
                return true
            }
            return false
        }

        func halves(of region: Region, along cut: Cut) -> (before: Region, after: Region) {
            let w = grid.width, count = region.cells.count
            let empty = Cell(minX: Int.max, minY: Int.max, maxX: Int.min, maxY: Int.min)
            let places = cut.horizontal ? w : grid.height
            let line = (0..<places).map { u in
                Int32((cut.intercept + cut.slope * Double(u - cut.origin)).rounded(.up))
            }
            var before: [Int32] = [], after: [Int32] = [], boxBefore = empty, boxAfter = empty
            before = [Int32](unsafeUninitializedCapacity: count) { before, beforeCount in
                after = [Int32](unsafeUninitializedCapacity: count) { after, afterCount in
                    region.cells.withUnsafeBufferPointer { cells in
                        var y = 0, next = w
                        for k in 0..<count {
                            let c = cells[k], i = Int(c)
                            while i >= next { y += 1; next += w }
                            let x = i - (next - w)
                            if cut.horizontal ? Int32(y) < line[x] : Int32(x) < line[y] {
                                before[beforeCount] = c; beforeCount += 1
                                boxBefore.minX = min(boxBefore.minX, x); boxBefore.maxX = max(boxBefore.maxX, x)
                                boxBefore.minY = min(boxBefore.minY, y); boxBefore.maxY = max(boxBefore.maxY, y)
                            } else {
                                after[afterCount] = c; afterCount += 1
                                boxAfter.minX = min(boxAfter.minX, x); boxAfter.maxX = max(boxAfter.maxX, x)
                                boxAfter.minY = min(boxAfter.minY, y); boxAfter.maxY = max(boxAfter.maxY, y)
                            }
                        }
                    }
                }
            }
            return (Region(id: region.id, cells: before, box: boxBefore), Region(id: region.id, cells: after, box: boxAfter))
        }

        func plausible(_ cut: Cut, region: Region) -> Bool {
            let length = cut.horizontal ? region.box.width : region.box.height
            if cut.cost == 0 {
                func cells(_ runs: [(Int, Int)]) -> Int { runs.reduce(0) { $0 + $1.1 - $1.0 + 1 } }
                let enclosed = cells(solidRuns(cut, offset: 0, region: region, length: length))
                    - cells(solidRuns(cut, offset: 0, region: region, length: length, inkOnly: true))
                return Double(enclosed) <= Double(length) * options.maximumEnclosed
            }
            let box = region.box
            if box.minX == 0, box.minY == 0, box.maxX == grid.width - 1, box.maxY == grid.height - 1 { return false }
            guard Double(cut.width) <= Double(longSide) * options.maximumCrossedGutter else { return false }
            if isOpenGutter(cut, region: region) { return true }
            let stroke = max(4, Int((Double(longSide) * options.strokeLength).rounded()))
            let strokes = solidRuns(cut, offset: 0, region: region, length: length, inkOnly: true)
                .filter { $0.1 - $0.0 + 1 >= stroke }.count
            return strokes < 2
        }

        func fourKoma(rows: [Cut], columns: [Cut]) -> Bool {
            guard let column = columns.first(where: { $0.cost == 0 }),
                  let row = rows.filter({ $0.cost == 0 }).map(\.width).max() else { return false }
            return Double(column.width) >= options.columnFirstRatio * Double(row)
        }

        func density(_ region: Region) -> Double { Double(region.cells.count) / Double(region.box.area) }

        mutating func makeRegion(_ half: Region) -> Region {
            var region = half
            region.id = nextID
            nextID += 1
            owner.withUnsafeMutableBufferPointer { owner in
                for c in region.cells { owner[Int(c)] = region.id }
            }
            return region
        }

        func candidates(in region: Region, local: Local) -> [Cut] {
            var found = [[Cut]](repeating: [], count: 2)
            found.withUnsafeMutableBufferPointer { found in
                nonisolated(unsafe) let found = found, local = local
                DispatchQueue.concurrentPerform(iterations: 2) { k in
                    found[k] = candidates(in: region, local: local, horizontal: k == 0, maxSlope: options.maximumSlope)
                }
            }
            let rows = found[0], columns = found[1]
            return fourKoma(rows: rows, columns: columns) ? columns + rows : rows + columns
        }

        struct Profile {
            struct Run {
                var v: Double, a: Double, b: Double, cells: Double

                init(v: Int, a: Int, b: Int) {
                    (self.v, self.a, self.b, cells) = (Double(v), Double(a), Double(b), Double(b - a + 1))
                }
            }
            var runs: [Run] = []
            var solid: [Double]
            var length: Int
            var depth: Int
            var scale: Int
        }

        final class Local {
            final class Direction {
                var profiles: [Int: Profile] = [:]
                var scans: [Int: [(intercept: Double, width: Int, cost: Int)]] = [:]
            }

            let width: Int, height: Int
            var cells: [UInt8]
            let rows = Direction(), columns = Direction()
            init(width: Int, height: Int) {
                self.width = width; self.height = height
                cells = [UInt8](repeating: 0, count: width * height)
            }
        }

        func local(of region: Region) -> Local {
            let box = region.box
            let local = Local(width: box.width, height: box.height)
            let w = grid.width
            grid.gutter.withUnsafeBufferPointer { gutter in
                local.cells.withUnsafeMutableBufferPointer { cells in
                    var next = (box.minY + 1) * w, shift = box.minY * w + box.minX
                    for c in region.cells {
                        let i = Int(c)
                        while i >= next { next += w; shift += w - local.width }
                        cells[i - shift] = gutter[i] ? 1 : 2
                    }
                }
            }
            return local
        }

        func profile(of local: Local, horizontal: Bool, scale: Int) -> Profile {
            let direction = horizontal ? local.rows : local.columns
            if let cached = direction.profiles[scale] { return cached }
            let (uCount, vCount) = horizontal ? (local.width, local.height) : (local.height, local.width)
            let length = (uCount - 1) / scale + 1, depth = (vCount - 1) / scale + 1
            var result = Profile(solid: [Double](repeating: 0, count: depth), length: length, depth: depth, scale: scale)
            if scale == 1 {
                local.cells.withUnsafeBufferPointer { cells in
                    let (uStride, vStride) = horizontal ? (1, local.width) : (local.width, 1)
                    for v in 0..<depth {
                        var solid = 0, start = -1, i = v * vStride
                        for u in 0..<length {
                            let value = cells[i]
                            i += uStride
                            if value != 0 { solid += 1 }
                            if value == 2 { if start < 0 { start = u } } else if start >= 0 {
                                result.runs.append(Profile.Run(v: v, a: start, b: u - 1))
                                start = -1
                            }
                        }
                        if start >= 0 { result.runs.append(Profile.Run(v: v, a: start, b: length - 1)) }
                        result.solid[v] = Double(solid)
                    }
                }
                direction.profiles[scale] = result
                return result
            }
            var inkCount = [Int](repeating: 0, count: length)
            let needed = scale * scale - 1
            let width = local.width
            local.cells.withUnsafeBufferPointer { cells in
                inkCount.withUnsafeMutableBufferPointer { inkCount in
                    let (uStride, vStride) = horizontal ? (1, width) : (width, 1)
                    for cv in 0..<depth {
                        inkCount.update(repeating: 0)
                        var solid = 0
                        var v = cv * scale
                        let vEnd = min(vCount, v + scale)
                        while v < vEnd {
                            var u = 0, i = v * vStride
                            while u < uCount {
                                let value = cells[i]
                                if value != 0 {
                                    solid += 1
                                    if value == 2 { inkCount[u / scale] += 1 }
                                }
                                u += 1; i += uStride
                            }
                            v += 1
                        }
                        result.solid[cv] = Double(solid)
                        var start = -1
                        for k in 0...length {
                            let ink = k < length && inkCount[k] >= needed
                            if ink { if start < 0 { start = k } } else if start >= 0 {
                                result.runs.append(Profile.Run(v: cv, a: start, b: k - 1))
                                start = -1
                            }
                        }
                    }
                }
            }
            direction.profiles[scale] = result
            return result
        }

        func scan(_ profile: Profile, slope: Double, ink: inout [Double], mass: inout [Double])
            -> [(intercept: Double, width: Int, cost: Int)] {
            let span = Double(profile.length - 1)
            let low = -max(0, slope) * span
            let bins = Int(ceil(Double(profile.depth - 1) - min(0, slope) * span - low)) + 3
            if ink.count < bins + 1 { ink = [Double](repeating: 0, count: bins + 1); mass = ink }
            for b in 0...bins { ink[b] = 0; mass[b] = 0 }
            ink.withUnsafeMutableBufferPointer { hist in
                for run in profile.runs {
                    let first = run.v - slope * run.a - low
                    let last = run.v - slope * run.b - low
                    let lo = Int(min(first, last) + 0.5), hi = Int(max(first, last) + 0.5)
                    let weight = hi == lo ? run.cells : run.cells / Double(hi - lo + 1)
                    hist[lo] += weight
                    hist[hi + 1] -= weight
                }
                var sum = 0.0
                for b in 0..<bins { sum += hist[b]; hist[b] = sum }
            }
            mass.withUnsafeMutableBufferPointer { hist in
                profile.solid.withUnsafeBufferPointer { solid in
                    let tilt = slope * span
                    for d in 0..<profile.depth where solid[d] > 0 {
                        let first = Double(d) - low, last = Double(d) - tilt - low
                        let lo = Int(min(first, last) + 0.5), hi = Int(max(first, last) + 0.5)
                        let weight = hi == lo ? solid[d] : solid[d] / Double(hi - lo + 1)
                        hist[lo] += weight
                        hist[hi + 1] -= weight
                    }
                }
                var sum = 0.0
                for b in 0..<bins { sum += hist[b]; hist[b] = sum }
            }
            let run = max(1, minimumRun / profile.scale)
            return bands(ink, mass: mass, bins: bins, allowance: Double(profile.length) * options.maximumCrossing, minimumRun: run)
                .map { (low + Double($0.bin), $0.width, $0.cost) }
        }

        func candidates(in region: Region, local: Local, horizontal: Bool, maxSlope: Double) -> [Cut] {
            let box = region.box
            let (u0, v0) = horizontal ? (box.minX, box.minY) : (box.minY, box.minX)
            let fine = profile(of: local, horizontal: horizontal, scale: 1)
            guard fine.length >= 4, fine.depth >= 2 * minimumRun + 2 else { return [] }
            let step = 1.5 / Double(fine.length)
            var ink: [Double] = [], mass: [Double] = []
            var found: [Cut] = []
            func cut(_ slope: Double, _ band: (intercept: Double, width: Int, cost: Int)) -> Cut {
                Cut(horizontal: horizontal, slope: slope, intercept: Double(v0) + band.intercept, origin: u0,
                    width: band.width, cost: band.cost)
            }
            func bands(_ k: Int) -> [(intercept: Double, width: Int, cost: Int)] {
                let direction = horizontal ? local.rows : local.columns
                if let known = direction.scans[k] { return known }
                let made = scan(fine, slope: Double(k) * step, ink: &ink, mass: &mass)
                direction.scans[k] = made
                return made
            }
            let steps = Int(maxSlope / step)
            if steps <= 24 || fine.length < 64 {
                for k in -steps...steps {
                    let slope = Double(k) * step
                    found += bands(k).map { cut(slope, $0) }
                }
                return distinct(found, length: fine.length)
            }
            let coarse = profile(of: local, horizontal: horizontal, scale: 2)
            let coarseStep = 1.5 / Double(coarse.length)
            var rough: [Cut] = []
            for k in -Int(maxSlope / coarseStep)...Int(maxSlope / coarseStep) {
                let slope = Double(k) * coarseStep
                rough += scan(coarse, slope: slope, ink: &ink, mass: &mass).map {
                    Cut(horizontal: horizontal, slope: slope, intercept: $0.intercept * 2, origin: 0, width: $0.width * 2, cost: $0.cost * 2)
                }
            }
            let middle = Double(fine.length) / 2
            for line in distinct(rough, length: fine.length, keep: options.maximumTries + 2) {
                let centre = Int((line.slope / step).rounded())
                let reach = Int(ceil(coarseStep / step))
                let position = line.intercept + line.slope * middle
                var best: Cut?
                for k in (centre - reach)...(centre + reach) where abs(Double(k) * step) <= maxSlope + step {
                    let slope = Double(k) * step
                    for band in bands(k) where abs(band.intercept + slope * middle - position) <= Double(line.width / 2 + 4) {
                        let candidate = cut(slope, band)
                        if best == nil || better(candidate, than: best!) { best = candidate }
                    }
                }
                if let best { found.append(best) }
            }
            return distinct(found, length: fine.length)
        }

        func distinct(_ cuts: [Cut], length: Int, keep: Int? = nil) -> [Cut] {
            var result: [Cut] = []
            let middle = Double(length) / 2
            for cut in cuts.sorted(by: better) {
                let position = cut.intercept + cut.slope * middle
                let duplicate = result.contains {
                    abs($0.slope - cut.slope) < 0.08 && abs($0.intercept + $0.slope * middle - position) < Double(max(8, 3 * minimumRun))
                }
                if !duplicate { result.append(cut) }
                if result.count >= keep ?? options.maximumTries { break }
            }
            return result
        }

        func better(_ a: Cut, than b: Cut) -> Bool {
            if (a.cost == 0) != (b.cost == 0) { return a.cost == 0 }
            if a.cost != b.cost, a.cost > 0 { return a.cost < b.cost }
            if a.width != b.width { return a.width > b.width }
            return abs(a.slope) < abs(b.slope)
        }

        func bands(_ ink: [Double], mass: [Double], bins: Int, allowance: Double, minimumRun: Int) -> [(bin: Int, width: Int, cost: Int)] {
            var total = 0.0
            for b in 0..<bins { total += mass[b] }
            var found: [(bin: Int, width: Int, cost: Int)] = []
            var before = 0.0
            var b = 0
            let side = Double(minimumSide)
            while b < bins {
                guard ink[b] <= allowance else { before += mass[b]; b += 1; continue }
                let start = b
                var inside = 0.0, cheapest = start
                while b < bins, ink[b] <= allowance {
                    inside += mass[b]
                    if Int(ink[b].rounded()) < Int(ink[cheapest].rounded()) { cheapest = b }
                    b += 1
                }
                let width = b - start
                let whole = width >= minimumRun && before >= side && total - before - inside >= side
                if whole {
                    let cost = Int(ink[cheapest].rounded())
                    var lo = cheapest, hi = cheapest
                    while lo > start, Int(ink[lo - 1].rounded()) == cost { lo -= 1 }
                    while hi < b - 1, Int(ink[hi + 1].rounded()) == cost { hi += 1 }
                    found.append(((lo + hi) / 2, width, cost))
                }
                if !whole || Int(ink[cheapest].rounded()) > 0 {
                    var seen = before, k = start
                    while k < b {
                        guard Int(ink[k].rounded()) == 0 else { seen += mass[k]; k += 1; continue }
                        let cleanStart = k
                        var cleanMass = 0.0
                        while k < b, Int(ink[k].rounded()) == 0 { cleanMass += mass[k]; k += 1 }
                        if k - cleanStart >= minimumRun, seen >= side, total - seen - cleanMass >= side {
                            found.append(((cleanStart + k - 1) / 2, k - cleanStart, 0))
                        }
                        seen += cleanMass
                    }
                }
                before += inside
            }
            return found
        }

        func spills(_ run: (Int, Int), cut: Cut, region: Region, length: Int) -> Bool {
            let box = region.box, edges = options.cutEdges
            let (start, end) = cut.horizontal
                ? (edges[0] && box.minX <= 1, edges[2] && box.maxX >= grid.width - 2)
                : (edges[1] && box.minY <= 1, edges[3] && box.maxY >= grid.height - 2)
            return (start && run.0 == 0) || (end && run.1 == length - 1)
        }

        func isBridged(_ cut: Cut, region: Region) -> Bool {
            let length = (cut.horizontal ? region.box.width : region.box.height)
            var runs: [(Int, Int)] = []
            let gap = Int(Double(longSide) * options.bridgeGap)
            for run in solidRuns(cut, offset: 0, region: region, length: length, inkOnly: true) {
                if let last = runs.last, run.0 - last.1 <= gap { runs[runs.count - 1].1 = run.1 } else { runs.append(run) }
            }
            guard !runs.isEmpty else { return true }
            guard runs.count <= options.maximumBridges else { return false }
            let reach = cut.width / 2 + max(3, minimumRun * 2)
            let offsets = [reach, reach + minimumRun * 2, reach + minimumRun * 5]
            let open = isOpenGutter(cut, region: region)
            for run in runs where !open {
                if spills(run, cut: cut, region: region, length: length) { continue }
                let margin = max(3, minimumRun)
                let wanted = (run.0 - margin, run.1 + margin)
                func embedded(_ sign: Int) -> Bool {
                    offsets.filter { step in
                        solidRuns(cut, offset: sign * step, region: region, length: length, massOnly: true)
                            .contains { $0.0 <= wanted.0 && $0.1 >= wanted.1 }
                    }.count >= offsets.count - 1
                }
                guard embedded(-1), embedded(1) else { return false }
            }
            func flank(_ sign: Int) -> Set<Int> {
                Set([reach, reach + cut.width].flatMap { step in
                    solidRuns(cut, offset: sign * step, region: region, length: length).flatMap { Array($0.0...$0.1) }
                })
            }
            let before = flank(-1), after = flank(1)
            var paper = 0, flanked = 0
            var crossing = runs.makeIterator(), current = crossing.next()
            for u in 0..<length {
                while let run = current, run.1 < u { current = crossing.next() }
                if let run = current, run.0 <= u { continue }
                paper += 1
                if before.contains(u) && after.contains(u) { flanked += 1 }
            }
            return paper > 0 && Double(flanked) >= Double(paper) * options.minimumFlank
        }

        func openPaper(_ cut: Cut, region: Region, length: Int) -> Int {
            var count = 0
            for u in 0..<length {
                let v = Int((cut.intercept + cut.slope * Double(u)).rounded())
                let (x, y) = cut.horizontal ? (cut.origin + u, v) : (v, cut.origin + u)
                guard x >= 0, y >= 0, x < grid.width, y < grid.height else { continue }
                let i = y * grid.width + x
                if grid.gutter[i], owner[i] != region.id { count += 1 }
            }
            return count
        }

        func isOpenGutter(_ cut: Cut, region: Region) -> Bool {
            let length = cut.horizontal ? region.box.width : region.box.height
            return Double(cut.cost) <= Double(length) * options.maximumOpenCrossing
                && Double(openPaper(cut, region: region, length: length)) >= Double(length) * options.minimumOpenPaper
        }

        func solidRuns(_ cut: Cut, offset: Int, region: Region, length: Int, inkOnly: Bool = false,
                       massOnly: Bool = false) -> [(Int, Int)] {
            var runs: [(Int, Int)] = []
            var start: Int?
            for u in 0..<length {
                let v = Int((cut.intercept + Double(offset) + cut.slope * Double(u)).rounded())
                let (x, y) = cut.horizontal ? (cut.origin + u, v) : (v, cut.origin + u)
                let inside = x >= 0 && y >= 0 && x < grid.width && y < grid.height && owner[y * grid.width + x] == region.id
                    && !(inkOnly && grid.gutter[y * grid.width + x]) && !(massOnly && !mass[y * grid.width + x])
                if inside {
                    if start == nil { start = u }
                } else if let s = start {
                    runs.append((s, u - 1)); start = nil
                }
            }
            if let s = start { runs.append((s, length - 1)) }
            return runs
        }
    }

    static func isBubble(_ region: Region, owner: [Int32], grid: Grid, options: Options = .standard) -> Bool {
        let box = region.box
        guard Double(box.area) <= Double(grid.width * grid.height) * options.maximumBubbleArea else { return false }
        let corners = [(box.minX, box.minY), (box.maxX, box.minY), (box.minX, box.maxY), (box.maxX, box.maxY)]
        guard corners.allSatisfy({ owner[$0.1 * grid.width + $0.0] != region.id }) else { return false }
        return Double(region.cells.count) / Double(box.area) < options.bubbleFill
    }

    static func mergeBubbles(_ leaves: [Region], owner: [Int32], grid: Grid, options: Options = .standard) -> [Region] {
        guard leaves.count > 1 else { return leaves }
        var panels = leaves
        var settled = [Bool](repeating: false, count: leaves.count)
        var index = 0
        while index < panels.count, panels.count > 1 {
            let bubble = panels[index]
            guard !settled[index], isBubble(bubble, owner: owner, grid: grid, options: options) else { index += 1; continue }
            var best: (index: Int, overlap: Int)?
            for (other, panel) in panels.enumerated() where other != index {
                let overlap = min(bubble.box.maxY, panel.box.maxY) - max(bubble.box.minY, panel.box.minY) + 1
                if overlap > 0, overlap > (best?.overlap ?? 0) { best = (other, overlap) }
            }
            guard let best, Double(best.overlap) >= Double(bubble.box.height) * 0.5 else { index += 1; continue }
            let keep = min(index, best.index), drop = max(index, best.index)
            panels[keep] = Region(id: panels[keep].id, cells: panels[keep].cells + panels[drop].cells,
                                  box: bubble.box.union(panels[best.index].box))
            settled[keep] = true
            panels.remove(at: drop)
            settled.remove(at: drop)
            index = 0
        }
        return panels
    }
}
