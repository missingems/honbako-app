@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
struct HonbakoBookOpeningChoreographyTests {
    typealias Choreography = HonbakoBookOpeningChoreography

    @Test("A book turns every leaf up to the reader's place: open at page ten, nine single pages or five of two, up to a limit")
    func leafCountFollowsProgress() {
        #expect(Choreography.leafCount(readingFraction: nil) == 1)
        #expect(Choreography.leafCount(readingFraction: 0) == 1)
        #expect(Choreography.leafCount(readingFraction: -.infinity) == 1)
        #expect(Choreography.leafCount(readingFraction: .nan) == 1)
        for pages in [12, 20, 45, 200] {
            for page in 1...pages {
                let fraction = Choreography.readingFraction(page: page, total: pages)
                let single = Choreography.leafCount(readingFraction: fraction, pageCount: pages, paired: false)
                let paired = Choreography.leafCount(readingFraction: fraction, pageCount: pages, paired: true)
                #expect(single == min(12, max(1, page - 1)), "Page \(page) of \(pages)")
                #expect(paired == min(10, max(1, page / 2)), "Page \(page) of \(pages)")
            }
        }
        let ten = Choreography.readingFraction(page: 10, total: 20)
        #expect(Choreography.leafCount(readingFraction: ten, pageCount: 20, paired: false) == 9)
        #expect(Choreography.leafCount(readingFraction: ten, pageCount: 20, paired: true) == 5)
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: HonbakoLastSpreadStore.earlierPageLimit, paired: true)
            >= Choreography.mostLeaves(paired: true))
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: HonbakoLastSpreadStore.earlierPageLimit, paired: false)
            >= Choreography.mostLeaves(paired: false))
        #expect(Choreography.readingFraction(page: 1, total: 200) == 0)
        #expect(Choreography.readingFraction(page: 0, total: 0) == 0)
        #expect(Choreography.readingFraction(page: 5, total: 0) == 0, "An unknown length is treated as the start")
        #expect(Choreography.readingFraction(page: 200, total: 200) == 1)
        #expect(abs(Choreography.readingFraction(page: 101, total: 201) - 0.5) < 0.000001)
    }

    @Test("The book is as thick as it is long: 0.045% of its height a page, a booklet at 12 pages, capped at 20%")
    func thicknessFollowsLength() {
        #expect(Choreography.thicknessPerPage == 0.00045 && Choreography.thickestBook == 0.2)
        #expect(abs(Choreography.thickness(pageCount: 12) - 0.0054) < 0.00001, "Twelve pages are a booklet")
        #expect(abs(Choreography.thickness(pageCount: 100) - 0.045) < 0.00001)
        #expect(abs(Choreography.thickness(pageCount: 200) - 0.09) < 0.00001, "Two hundred pages are clearly a book")
        #expect(Choreography.thickness(pageCount: 3) == Choreography.thinnestBook, "Three pages are still paper")
        #expect(Choreography.thinnestBook < 0.005)
        #expect(Choreography.thickness(pageCount: 445) == Choreography.thickestBook)
        #expect(Choreography.thickness(pageCount: 5000) == Choreography.thickestBook, "A long one is never a brick")
        #expect(Choreography.defaultPageCount == 48)
        let unknown = Choreography.thickness(pageCount: Choreography.defaultPageCount)
        #expect(abs(unknown - 0.0216) < 0.00001)
        #expect(Choreography.thickness(pageCount: nil) == unknown)
        #expect(Choreography.thickness(pageCount: 0) == unknown)
        #expect(Choreography.thickness(pageCount: -4) == unknown)
        var previous: CGFloat = 0
        for pages in stride(from: 1, through: 600, by: 7) {
            let thickness = Choreography.thickness(pageCount: pages)
            #expect(thickness >= previous)
            previous = thickness
        }
        #expect(Choreography(readingFraction: 0.5, rightToLeft: false, pageCount: 500).thickness == Choreography.thickestBook)
        #expect(Choreography(readingFraction: 0.5, rightToLeft: false).thickness == unknown)
        let booklet = HonbakoBookRiffleStageView.cover(thickness: Choreography.thickness(pageCount: 12))
        let volume = HonbakoBookRiffleStageView.cover(thickness: Choreography.thickness(pageCount: 200))
        #expect(booklet.board < 0.005 && booklet.lip < 0.008)
        #expect(volume.board == HonbakoBookRiffleStageView.boardRatio && volume.lip == HonbakoBookRiffleStageView.lipRatio)
    }

    @Test("Leaves cross toward the side already read: left when left-bound, right when right-bound")
    func directionFollowsBinding() {
        #expect(Choreography(readingFraction: 0.5, rightToLeft: false).turnDirection == -1)
        #expect(Choreography(readingFraction: 0.5, rightToLeft: true).turnDirection == 1)
        let viewport = CGRect(x: 0, y: 0, width: 400, height: 800)
        let leftBound = Choreography.heldFrame(in: viewport, paired: false, rightToLeft: false)
        let rightBound = Choreography.heldFrame(in: viewport, paired: false, rightToLeft: true)
        #expect(leftBound.minX == viewport.midX)
        #expect(leftBound.width * 2 < viewport.width, "Both sides of the open book fit across the screen")
        #expect(abs(rightBound.maxX - (viewport.maxX - leftBound.minX)) < 0.001, "A right-bound book mirrors a left-bound one")
        let spread = Choreography.heldFrame(in: viewport, paired: true, rightToLeft: true)
        #expect(abs(spread.midX - viewport.midX) < 0.001)
    }

    private static func leavesDown(_ choreography: Choreography) -> Double {
        max(Choreography.coverDelay + Choreography.coverDuration * 0.75, choreography.landing - 0.28)
    }

    @Test("The opening is quick, and little later for a book far in: about 0.7 s not yet begun, under 1.05 s however many leaves turn")
    func durations() {
        let first = Choreography(readingFraction: 0, rightToLeft: false)
        let middle = Choreography(readingFraction: 0.5, rightToLeft: false)
        let last = Choreography(readingFraction: 1, rightToLeft: false)
        #expect(first.duration > 0.6 && first.duration < 0.8)
        #expect(last.duration > first.duration && last.duration < 1.05)
        #expect(first.duration < middle.duration && middle.duration <= last.duration)
        for count in 1...Choreography.mostLeaves(paired: false) {
            var previous = -Double.infinity
            var gap = 0.0
            for index in 0..<count {
                let start = Choreography.leafStart(index, of: count)
                if index > 0 {
                    #expect(start - previous >= gap - 0.000001, "The turning eases out: each gap is at least the one before")
                    gap = start - previous
                }
                previous = start
            }
        }
    }

    @Test("Every track is monotonic or a single rise and fall, nothing folds, and the clock ends exactly on the reader's pose")
    func curvesAreSmoothAndLandExactly() {
        #expect(!Mirror(reflecting: Choreography(readingFraction: 1, rightToLeft: false).pose(at: 0.5)).children
            .contains { $0.label == "fold" }, "No part of the book folds behind another")
        for fraction: Double? in [nil, 0, 0.02, 0.5, 1] {
            for rightToLeft in [false, true] {
                let choreography = Choreography(readingFraction: fraction, rightToLeft: rightToLeft)
                let start = choreography.pose(at: 0)
                #expect(start.openness == 0 && start.zoom == 0 && start.pitch == 0 && start.depth == 0 && start.rise == 0)
                #expect(start.leaves.allSatisfy { $0 == 0 })
                let end = choreography.pose(at: 1)
                #expect(end == Choreography.Pose(openness: 1, rise: 1, zoom: 1, pitch: 0, depth: 0, lift: 0,
                    readShare: choreography.readShare, leaves: Array(repeating: 1, count: choreography.leafCount),
                    thickness: choreography.thickness, known: 1))
                #expect(choreography.pose(at: 3) == end)

                let steps = 600
                var previous = start
                var falling = (pitch: false, depth: false)
                var peak: (pitch: CGFloat, depth: CGFloat) = (0, 0)
                var largestStep: CGFloat = 0
                for step in 1...steps {
                    let pose = choreography.pose(at: CGFloat(step) / CGFloat(steps))
                    #expect(pose.openness >= previous.openness)
                    #expect(pose.rise >= previous.rise)
                    #expect(pose.zoom >= previous.zoom)
                    #expect(pose.readShare >= previous.readShare - 0.000001)
                    for (leaf, before) in zip(pose.leaves, previous.leaves) { #expect(leaf >= before) }
                    for index in pose.leaves.indices.dropFirst() {
                        #expect(pose.leaves[index] <= pose.leaves[index - 1], "Leaves turn in order")
                    }
                    if let first = pose.leaves.first { #expect(first <= pose.openness, "No leaf passes the cover") }
                    if pose.pitch < previous.pitch - 0.000001, pose.openness > 0.5 { falling.pitch = true }
                    if falling.pitch { #expect(pose.pitch <= previous.pitch + 0.000001, "The book lies back once and stands up once") }
                    if pose.depth < previous.depth - 0.000001 { falling.depth = true }
                    if falling.depth { #expect(pose.depth <= previous.depth + 0.000001, "The body fills out once and thins once") }
                    peak = (max(peak.pitch, pose.pitch), max(peak.depth, pose.depth))
                    largestStep = max(largestStep, abs(pose.zoom - previous.zoom), abs(pose.openness - previous.openness),
                                      abs(pose.pitch - previous.pitch) / Choreography.maximumPitch,
                                      abs(pose.rise - previous.rise), abs(pose.depth - previous.depth))
                    previous = pose
                }
                #expect(largestStep < 0.04, "No track jumps between frames: \(largestStep)")
                #expect(peak.pitch > Choreography.maximumPitch * 0.8 && peak.pitch <= Choreography.maximumPitch * 1.03,
                        "The book lies back as it opens: \(peak.pitch)")
                #expect(peak.depth == 1, "The book has its whole body while it lies open")
                let late = choreography.pose(at: 0.97)
                #expect(late.pitch < 0.004 && late.zoom > 0.98 && late.depth == 0)
            }
        }
    }

    @Test("One movement: the cover opens with the rise, a leaf lifts before the cover lands, the book stands while leaves turn")
    func sequenceReadsInOrder() {
        for fraction: Double? in [nil, 0.5, 1] {
            let choreography = Choreography(readingFraction: fraction, rightToLeft: true)
            func pose(_ seconds: Double) -> Choreography.Pose { choreography.pose(at: CGFloat(seconds / choreography.duration)) }
            #expect(Choreography.coverDelay <= 0.05, "The cover starts within the first three frames")
            let early = pose(0.1)
            #expect(early.openness > 0.08 && early.rise > 0.1 && early.pitch > Choreography.shutPitch * 0.2)
            #expect(early.openness < 0.45 && early.rise < 0.45 && early.pitch < Choreography.maximumPitch * 0.6)
            let half = pose(0.25)
            #expect(abs(half.openness - half.rise) < 0.15, "They keep pace: \(half.openness) and \(half.rise)")
            #expect(Choreography.maximumPitch > 24 * .pi / 180 && Choreography.maximumPitch < 32 * .pi / 180,
                    "Looked down on from its foot, as an open book on a table is")
            let landing = Choreography.coverDelay + Choreography.coverDuration
            #expect(Choreography.firstLeafDelay < landing - 0.15, "The first leaf lifts while the cover is still coming down")
            let midCover = pose(Choreography.firstLeafDelay + 0.1)
            #expect(midCover.openness < 1 && (midCover.leaves.first ?? 0) > 0)
            let open = pose(landing)
            #expect(open.openness > 0.999 && open.pitch > Choreography.maximumPitch * 0.15 && open.pitch <= Choreography.maximumPitch,
                    "The cover lies open while the book, already standing up, still lies back")
            #expect(Choreography.shutPitch < 14 * .pi / 180, "Shut, its cover faces the reader")
            #expect(pose(Choreography.firstLeafDelay).pitch > Choreography.maximumPitch * 0.75)
            #expect(pose((Choreography.firstLeafDelay + choreography.landing) / 2).pitch < Choreography.maximumPitch * 0.85)
            #expect(pose(choreography.landing).pitch == 0, "Upright as the last leaf lands")
            #expect(open.rise > 0.98 && open.zoom < 0.75, "By then the book has floated up, and is not yet half way forward")
            #expect(choreography.settleStart == Choreography.firstLeafDelay)
            #expect(pose(Choreography.firstLeafDelay).zoom == 0)
            #expect(pose((Choreography.firstLeafDelay + choreography.landing) / 2).zoom > 0.12)
            #expect(pose(choreography.landing).zoom > 0.9, "All but full size as the last leaf lands")
            #expect(abs(choreography.duration - choreography.landing - Choreography.settleTail) < 0.000001)
            var before = choreography.pose(atTime: 0)
            for step in 1...Int((choreography.duration - 0.12) * 60) {
                let now = choreography.pose(atTime: Double(step) / 60)
                let moved = abs(now.rise - before.rise) + abs(now.openness - before.openness) + abs(now.zoom - before.zoom)
                    + abs(now.pitch - before.pitch) + zip(now.leaves, before.leaves).reduce(0) { $0 + abs($1.0 - $1.1) }
                #expect(moved > 0.0005, "Still at \(Double(step) / 60) s")
                if step >= 3, Double(step) / 60 < choreography.duration - 0.3 {
                    #expect(moved > 0.004, "Slow at \(Double(step) / 60) s: \(moved)")
                }
                before = now
            }
            #expect(choreography.pose(at: 0).readShare == 0)
            #expect(choreography.readShare > 0, "Turned leaves are paper: the side already read is never empty")
        }
    }

    @Test("The free edge of a leaf trails its binding edge, and both land flat")
    func leavesCurl() {
        let choreography = Choreography(readingFraction: 1, rightToLeft: false)
        var curled = false
        for step in 0...200 {
            let clock = CGFloat(step) / 200
            let binding = choreography.leafTurn(0, along: 0, at: clock)
            let edge = choreography.leafTurn(0, along: 1, at: clock)
            #expect(edge <= binding)
            if binding - edge > 0.1 { curled = true }
        }
        #expect(curled)
        #expect(choreography.leafTurn(choreography.leafCount - 1, along: 1, at: 1) == 1)
    }

    @Test("A paperback's cover bends: its open edge trails, no leaf passes any of it, and it lands flat. A novel's boards stay stiff")
    func softCoverBends() throws {
        for fraction in [0, 0.3, 1] {
            let choreography = Choreography(readingFraction: fraction, rightToLeft: true)
            var bent: CGFloat = 0
            for step in 0...300 {
                let clock = CGFloat(step) / 300
                let binding = choreography.coverTurn(along: 0, at: clock), edge = choreography.coverTurn(along: 1, at: clock)
                #expect(edge <= binding && binding == choreography.pose(at: clock).openness)
                bent = max(bent, binding - edge)
                for along in stride(from: CGFloat(0), through: 1, by: 0.25) {
                    #expect(choreography.leafTurn(0, along: along, at: clock) <= choreography.coverTurn(along: along, at: clock),
                            "A leaf went through the cover at \(clock), \(along)")
                }
            }
            #expect(bent > 0.08 && bent < 0.3, "It bends, and never folds: \(bent)")
            #expect(choreography.coverTurn(along: 1, at: 1) == 1)
        }
        let viewport = CGRect(x: 0, y: 0, width: 393, height: 852), source = CGRect(x: 200, y: 300, width: 160, height: 235)
        for soft in [true, false] {
            let choreography = Choreography(readingFraction: 0.4, rightToLeft: true, paired: false, pageCount: 180)
            let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue), paired: false, rightToLeft: true,
                                                   choreography: choreography, soft: soft)
            #expect(stage.draw(clock: CGFloat(0.25 / choreography.duration), source: source))
            #expect((stage.softCover != nil) == soft)
            if let cover = stage.softCover {
                #expect(cover.strips == HonbakoBookRiffleStageView.strips && cover.edge < cover.binding - 0.05)
                #expect(stage.draw(clock: 1, source: source) && stage.softCover?.edge == 1)
            }
            #expect(stage.completedPaperFrame != nil && stage.blankFaces.isEmpty)
        }
        let thick = Choreography.thickness(pageCount: 400)
        #expect(HonbakoBookRiffleStageView.cover(thickness: thick, soft: true).lip == 0, "Cut flush with its pages")
        #expect(HonbakoBookRiffleStageView.cover(thickness: thick, soft: true).board < HonbakoBookRiffleStageView.cover(thickness: thick).board / 4)
    }

    @Test("Leaves follow one another: two or more in the air, each at its own angle")
    func leavesTurnOneAfterAnother() {
        for fraction in [0, 0.02, 0.5, 1] {
            let choreography = Choreography(readingFraction: fraction, rightToLeft: false)
            var most = 0
            for step in 0...1000 {
                let clock = CGFloat(step) / 1000
                let flying = (0..<choreography.leafCount).filter {
                    choreography.leafTurn($0, along: 0, at: clock) > 0.02 && choreography.leafTurn($0, along: 1, at: clock) < 0.98
                }.count
                most = max(most, flying)
            }
            #expect(most >= min(2, choreography.leafCount), "\(most) leaves in flight")
            let middle = CGFloat((choreography.settleStart + choreography.landing) / 2 / choreography.duration)
            let turns = (0..<choreography.leafCount).map { choreography.leafTurn($0, along: 0.5, at: middle) }.filter { $0 > 0.1 && $0 < 0.9 }
            for (one, next) in zip(turns, turns.dropFirst()) { #expect(one - next > 0.04, "\(turns)") }
        }
    }

    @Test("Where the reader shows one page, both halves of the open book stay on screen until it comes forward")
    func singlePageBookStaysInView() {
        let source = CGRect(x: 120, y: 300, width: 160, height: 240)
        for viewport in [CGRect(x: 0, y: 0, width: 450, height: 900), CGRect(x: 0, y: 0, width: 905, height: 1316)] {
            for rightToLeft in [false, true] {
                let choreography = Choreography(readingFraction: 1, rightToLeft: rightToLeft)
                let held = Choreography.heldFrame(in: viewport, paired: false, rightToLeft: rightToLeft)
                let binding = HonbakoBookMotion.bindingX(in: held, rightToLeft: rightToLeft)
                #expect(abs(binding - viewport.midX) < 0.001)
                #expect(held.width * 2 <= viewport.width * 0.7 + 0.001)
                #expect(held.minY > viewport.minY && held.maxY < viewport.maxY)
                let head = held.midY - held.height / 2 * cos(Choreography.maximumPitch) - held.width * sin(Choreography.maximumPitch) * 1.12
                #expect(head > viewport.minY, "A standing leaf stays on screen: \(head)")
                let settle = CGFloat(choreography.settleStart / choreography.duration)
                let before = choreography.pose(at: settle)
                let frame = Choreography.paperFrame(source: source, viewport: viewport, paired: false,
                    rightToLeft: rightToLeft, rise: before.rise, zoom: before.zoom)
                let other = frame.offsetBy(dx: rightToLeft ? frame.width : -frame.width, dy: 0)
                #expect(viewport.insetBy(dx: -1, dy: -1).contains(frame.union(other)), "The whole open book is in view")
                let end = Choreography.paperFrame(source: source, viewport: viewport, paired: false,
                    rightToLeft: rightToLeft, rise: 1, zoom: 1)
                #expect(end == viewport)
            }
        }
    }

    @Test("The cover keeps its own shape from the shelf until it has swung past upright, whatever the pages or the guess")
    func coverNeverChangesShapeWhileItsFaceShows() {
        let viewports = [CGRect(x: 0, y: 0, width: 924, height: 1314), CGRect(x: 0, y: 0, width: 1314, height: 924),
                         CGRect(x: 0, y: 0, width: 393, height: 852), CGRect(x: 0, y: 0, width: 852, height: 393),
                         CGRect(x: 0, y: 0, width: 700, height: 680)]
        let sources = [CGRect(x: 40, y: 300, width: 170, height: 250), CGRect(x: 40, y: 300, width: 300, height: 200),
                       CGRect(x: 40, y: 300, width: 100, height: 260)]
        let guesses: [Choreography.Guess?] = [nil, .init(paired: false, rightToLeft: false, pageCount: nil),
                                               .init(paired: true, rightToLeft: true, pageCount: nil)]
        for viewport in viewports {
            for source in sources {
                let cover = source.width / source.height
                for paired in [false, true] {
                    for rightToLeft in [false, true] {
                        for guess in guesses {
                            let choreography = Choreography(readingFraction: 0.5, rightToLeft: rightToLeft, pageCount: 40,
                                                            hold: 0.2, guess: guess)
                            var worst: CGFloat = 0
                            for step in 0...400 {
                                let pose = choreography.pose(atTime: choreography.duration * Double(step) / 400)
                                guard pose.openness <= 0.5 else { continue }
                                let frame = choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                                                                    rightToLeft: rightToLeft, pose: pose)
                                let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired,
                                                                            rightToLeft: rightToLeft)
                                worst = max(worst, abs(leaf.width / leaf.height / cover - 1))
                            }
                            #expect(worst < 0.0001, "\(viewport.size) cover \(cover) paired \(paired) RTL \(rightToLeft) guess \(String(describing: guess)): off by \(worst)")
                        }
                    }
                }
                for paired in [false, true] {
                    let open = Choreography.paperFrame(source: source, viewport: viewport, paired: paired, rightToLeft: false,
                                                       rise: 1, zoom: 0, openness: 1)
                    let page = Choreography.heldFrame(in: viewport, paired: paired, rightToLeft: false)
                    #expect(abs(open.width / open.height - page.width / page.height) < 0.0001)
                }
            }
        }
    }

    @Test("Inside the cover its art shows through mirrored, faint, and with a hint of its ink's colour")
    func coverShowsThroughInside() throws {
        let size = CGSize(width: 200, height: 300)
        let cover = try #require(UIGraphicsImageRenderer(size: size, format: {
            let format = UIGraphicsImageRendererFormat(); format.scale = 1; return format
        }()).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 100, height: 300))
        }.cgImage)
        let ghost = try #require(HonbakoPaperShowThrough.coverGhost(of: cover))
        #expect(ghost.width <= HonbakoPaperShowThrough.coverGhostWidth)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let laid = UIGraphicsImageRenderer(size: CGSize(width: ghost.width, height: ghost.height), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: ghost.width, height: ghost.height))
            UIImage(cgImage: ghost).draw(at: .zero)
        }
        func pixel(_ x: Int) -> (CGFloat, CGFloat, CGFloat) {
            let data = try! #require(laid.cgImage?.dataProvider?.data as Data?)
            let row = laid.cgImage!.bytesPerRow, y = ghost.height / 2
            let offset = y * row + x * 4
            return (CGFloat(data[offset]) / 255, CGFloat(data[offset + 1]) / 255, CGFloat(data[offset + 2]) / 255)
        }
        let inkSide = pixel(ghost.width - 3), blankSide = pixel(2)
        #expect(blankSide.0 > 0.99 && blankSide.1 > 0.99 && blankSide.2 > 0.99, "The cover's white side leaves the paper white")
        #expect(inkSide.1 < 0.99 && inkSide.1 > 0.9, "Faint: \(inkSide)")
        #expect(max(inkSide.0, inkSide.2) > inkSide.1 + 0.01, "A hint of red: \(inkSide)")
    }

    @Test("Shut, the book rests in the middle of the screen, and glides to the open book's place as its cover opens")
    func shutBookIsCentred() {
        let source = CGRect(x: 20, y: 400, width: 170, height: 250)
        let viewports = [CGRect(x: 0, y: 0, width: 466, height: 678), CGRect(x: 0, y: 0, width: 669, height: 951),
                         CGRect(x: 0, y: 0, width: 951, height: 669), CGRect(x: 0, y: 0, width: 393, height: 852)]
        for viewport in viewports {
            for paired in [false, true] {
                for rightToLeft in [false, true] {
                    let choreography = Choreography(readingFraction: nil, rightToLeft: rightToLeft,
                                                    hold: Choreography.untilLoaded)
                    let pose = choreography.pose(atTime: 1.2)
                    #expect(pose.openness == 0 && pose.rise > 0.999)
                    let frame = choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                                                        rightToLeft: rightToLeft, pose: pose)
                    let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired, rightToLeft: rightToLeft)
                    #expect(abs(leaf.midX - viewport.midX) < 0.5 && abs(leaf.midY - viewport.midY) < 0.5,
                            "Centred on \(viewport.size), paired \(paired), RTL \(rightToLeft): \(leaf)")
                    let open = Choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                                                       rightToLeft: rightToLeft, rise: 1, zoom: 0, openness: 1)
                    #expect(open == HonbakoBookMotion.paperFrame(source: source,
                        destination: Choreography.heldFrame(in: viewport, paired: paired, rightToLeft: rightToLeft),
                        paired: paired, rightToLeft: rightToLeft, progress: 1))
                }
            }
        }
    }

    @Test("The loading cover sits in the middle of the screen, however lopsided the bars around it")
    func loadingCoverIsCentred() {
        let screens: [(CGRect, UIEdgeInsets)] = [
            (CGRect(x: 0, y: 0, width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)),
            (CGRect(x: 0, y: 0, width: 466, height: 678), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 84)),
            (CGRect(x: 0, y: 0, width: 951, height: 669), UIEdgeInsets(top: 24, left: 84, bottom: 20, right: 0))]
        for (bounds, insets) in screens {
            let cover = HonbakoReaderLoadingViewController.centredCoverFrame(in: bounds, safeAreaInsets: insets,
                                                                             canvasAspect: 0.7)
            #expect(abs(cover.midX - bounds.midX) < 0.5 && abs(cover.midY - bounds.midY) < 0.5, "\(bounds.size)")
            #expect(bounds.inset(by: insets).contains(cover), "It still clears the bars on \(bounds.size)")
        }
    }

    @Test("The paper starts on the hovering cover and ends exactly on the reader's viewport")
    func paperEndpoints() {
        let source = CGRect(x: 210, y: 150, width: 204, height: 300)
        for viewport in [CGRect(x: 0, y: 0, width: 1000, height: 700), CGRect(x: 0, y: 0, width: 450, height: 900)] {
            for paired in [false, true] {
                for rightToLeft in [false, true] {
                    let closed = Choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                        rightToLeft: rightToLeft, rise: 0, zoom: 0)
                    let leaf = HonbakoBookMotion.stationaryLeaf(in: closed, paired: paired, rightToLeft: rightToLeft)
                    #expect(abs(leaf.minX - source.minX) < 0.001 && abs(leaf.width - source.width) < 0.001)
                    #expect(abs(leaf.minY - source.minY) < 0.001 && abs(leaf.height - source.height) < 0.001)
                    let open = Choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                        rightToLeft: rightToLeft, rise: 1, zoom: 1)
                    #expect(open == viewport)
                    let nearly = Choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                        rightToLeft: rightToLeft, rise: 1, zoom: 0.9999)
                    #expect(abs(nearly.minX - viewport.minX) < 0.5 && abs(nearly.width - viewport.width) < 0.5)
                    #expect(abs(nearly.minY - viewport.minY) < 0.5 && abs(nearly.height - viewport.height) < 0.5)
                }
            }
        }
    }

    @Test("The stage lands flat on the viewport and reports the clock it drew")
    func stageLandsOnReader() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        for rightToLeft in [false, true] {
            let choreography = Choreography(readingFraction: 0.5, rightToLeft: rightToLeft)
            let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
                paired: true, rightToLeft: rightToLeft, choreography: choreography)
            #expect(stage.accessibilityIdentifier == "Honbako.Book.OpeningStage")
            #expect(String(describing: type(of: stage.layer)) != "CAMetalLayer")
            #expect(stage.draw(progress: 0, source: source, deltaTime: 1 / 60))
            #expect(stage.completedPaperFrame.map {
                HonbakoBookMotion.stationaryLeaf(in: $0, paired: true, rightToLeft: rightToLeft)
            } == source)
            #expect(stage.containsBook(at: CGPoint(x: source.midX, y: source.midY)))
            #expect(!stage.containsBook(at: CGPoint(x: 880, y: 20)))
            let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
            #expect(CATransform3DIsIdentity(book.transform))
            #expect(flats(in: book).filter { !$0.isHidden && $0.bounds.height > 0 && $0.transform.m23 != 0 }.isEmpty,
                    "On the shelf the book is a flat print: no side of it shows")

            #expect(stage.draw(clock: 0.45, source: source))
            #expect(stage.completedProgress == 0.45)
            #expect(!CATransform3DIsIdentity(book.transform), "Mid-opening the book lies back")
            #expect(book.transform.m23 > 0, "The head of the book lies away from the viewer")

            #expect(stage.draw(clock: 1, source: source))
            #expect(stage.completedProgress == 1)
            #expect(stage.completedOpenness == 1)
            #expect(stage.completedPaperFrame == viewport)
            #expect(CATransform3DIsIdentity(book.transform), "The reader's page is dead front")
            #expect(stage.containsBook(at: CGPoint(x: 1, y: 300)))
            #expect(stage.containsBook(at: CGPoint(x: 899, y: 300)))
            let strips = (book.sublayers ?? []).filter { $0 is CATransformLayer && $0.bounds.width == 64 }
            #expect(strips.count == choreography.leafCount * HonbakoBookRiffleStageView.strips)
            #expect(strips.allSatisfy { $0.isHidden })
        }
    }

    @Test("A landed page shows no pale line where its strips meet, whatever the screen's width")
    func landedPageHasNoSeams() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for (width, height, paired) in [(440.0, 956.0, false), (402, 874, false), (466, 678, false), (951, 669, true)] {
            let viewport = CGRect(x: 0, y: 0, width: width, height: height)
            for rightToLeft in [false, true] {
                let choreography = Choreography(readingFraction: 0.5, rightToLeft: rightToLeft)
                let navy = UIColor(red: 0.07, green: 0.1, blue: 0.22, alpha: 1)
                let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(navy),
                    paired: paired, rightToLeft: rightToLeft, choreography: choreography)
                let window = UIWindow(windowScene: scene)
                window.frame = viewport
                window.rootViewController = UIViewController()
                window.rootViewController?.view.addSubview(stage)
                window.isHidden = false
                defer { window.isHidden = true }
                #expect(stage.draw(clock: 1, source: CGRect(x: 20, y: 120, width: 120, height: 180)))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 3
                format.preferredRange = .standard
                format.opaque = true
                let picture = UIGraphicsImageRenderer(size: viewport.size, format: format).image { _ in
                    #expect(stage.drawHierarchy(in: viewport, afterScreenUpdates: true))
                }
                let row = try #require(picture.cgImage?.cropping(to: CGRect(x: 0, y: height * 1.5, width: width * 3, height: 1)))
                var bytes = [UInt8](repeating: 0, count: row.width * 4)
                try bytes.withUnsafeMutableBytes { buffer in
                    let context = try #require(CGContext(data: buffer.baseAddress, width: row.width, height: 1, bitsPerComponent: 8,
                        bytesPerRow: row.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    context.draw(row, in: CGRect(x: 0, y: 0, width: row.width, height: 1))
                }
                let pale = stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] > 60 }.map { $0 / 4 }
                #expect(pale.isEmpty, "\(width) wide, right to left \(rightToLeft): pale columns \(pale)")
            }
        }
    }

    @Test("Lying open, the book is a solid: both page blocks, both boards and their cut edges show, split by what has been read")
    func openBookHasBody() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        func sides(pages: Int, clock seconds: Double, fraction: Double = 0.5, hold: Double = 0) throws
            -> (visible: [CALayer], height: CGFloat) {
            let choreography = Choreography(readingFraction: fraction, rightToLeft: false, pageCount: pages, hold: hold)
            let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
                paired: true, rightToLeft: false, choreography: choreography)
            #expect(stage.draw(clock: CGFloat(seconds / choreography.duration), source: source))
            let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
            let standing = flats(in: book).filter { !$0.isHidden && abs($0.transform.m33) < 0.6 }
            return (standing, book.bounds.height)
        }
        let leaving = 0.07
        let depth = Choreography(readingFraction: 0.5, rightToLeft: false).pose(atTime: leaving).depth
        let closed = try sides(pages: 300, clock: leaving)
        #expect(closed.visible.count == 12, "\(closed.visible.count) sides")
        let thick = closed.visible.map { min($0.bounds.width, $0.bounds.height) }.max() ?? 0
        #expect(thick > closed.height * 0.12 * depth, "The page block is as deep as the book is long: \(thick) of \(closed.height)")
        let thin = try sides(pages: 12, clock: leaving)
        let slim = thin.visible.map { min($0.bounds.width, $0.bounds.height) }.max() ?? 0
        #expect(slim < thick * 0.12 && slim > 0.25, "Twelve pages are a booklet, and still paper: \(slim)")
        #expect(thin.visible.count == closed.visible.count, "It is bound all the same: cover, spine and block")
        let choreography = Choreography(readingFraction: 0.5, rightToLeft: false, pageCount: 300)
        let open = try sides(pages: 300, clock: Self.leavesDown(choreography) + 0.2)
        #expect(open.visible.count == 12, "\(open.visible.count) sides")
        let depths = Set(open.visible.map { (min($0.bounds.width, $0.bounds.height) * 10).rounded() / 10 }).sorted()
        #expect(depths.count >= 2, "Boards and page blocks have their own thickness")
        let late = Choreography(readingFraction: 1, rightToLeft: false, pageCount: 300)
        let finished = try sides(pages: 300, clock: Self.leavesDown(late) + 0.2, fraction: 1)
        let tails = finished.visible.filter { $0.bounds.width > $0.bounds.height && $0.position.y > 0 && $0 is CAShapeLayer }
        let read = tails.filter { $0.position.x < 0 }.map(\.bounds.height).max() ?? 0
        let unread = tails.filter { $0.position.x > 0 }.map(\.bounds.height).max() ?? 0
        #expect(read > unread * 2, "Read \(read), unread \(unread)")
    }

    @Test("The cover stays in view as the other half of the open book, and a single page keeps both halves")
    func coverStaysOpen() throws {
        let source = CGRect(x: 120, y: 300, width: 160, height: 240)
        for (viewport, paired) in [(CGRect(x: 0, y: 0, width: 450, height: 900), false), (CGRect(x: 0, y: 0, width: 900, height: 600), true)] {
            for rightToLeft in [false, true] {
                let choreography = Choreography(readingFraction: 1, rightToLeft: rightToLeft)
                let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
                    paired: paired, rightToLeft: rightToLeft, choreography: choreography)
                let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
                let hinge = try #require((book.sublayers ?? []).first { $0 is CATransformLayer && $0.bounds.width != 64 })
                for step in 0...200 {
                    #expect(stage.draw(clock: CGFloat(step) / 200, source: source))
                    #expect(!hinge.isHidden, "The cover is never put away")
                    #expect(abs(hinge.transform.m11) <= 1.0001)
                }
                #expect(abs(hinge.transform.m11 + 1) < 0.0001 && abs(hinge.transform.m13) < 0.0001)
                #expect(hinge.position.x == 0, "It is still joined at the binding")
                #expect(stage.completedPaperFrame == viewport)
                #expect(CATransform3DIsIdentity(book.transform))
            }
        }
    }

    @Test("A cancelled opening runs back from the pose on screen, whichever part of the opening it had reached")
    func cancellationRetracesFromRenderedPose() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let hovering = CGRect(x: 300, y: 120, width: 204, height: 300)
        let slot = CGRect(x: 36, y: 44, width: 102, height: 150)
        let choreography = Choreography(readingFraction: 1, rightToLeft: false, pageCount: 200)
        let phases = [Choreography.coverDelay * 0.9, Choreography.coverDelay + Choreography.coverDuration / 2,
                      Choreography.firstLeafDelay + 0.3, Self.leavesDown(choreography) + 0.25]
        for seconds in phases {
            let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
                paired: true, rightToLeft: false, choreography: choreography)
            #expect(stage.draw(clock: CGFloat(seconds / choreography.duration), source: hovering))
            let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
            func snapshot() -> [(hidden: Bool, transform: CATransform3D, bounds: CGRect, position: CGPoint)] {
                ([book] + (book.sublayers ?? [])).map { ($0.isHidden, $0.transform, $0.bounds, $0.position) }
            }
            let captured = try #require(stage.completedPaperFrame)
            let extent = try #require(stage.completedOpenness)
            #expect(extent == 1)
            #expect(!CATransform3DIsIdentity(book.transform), "At \(seconds) s the book lies back")
            let before = snapshot()
            let start = HonbakoBookReturnPose(progress: 1, origin: slot, initialOpenness: extent)
            #expect(stage.draw(progress: start.openness, source: slot,
                paperFrame: start.paperFrame(in: viewport, paired: true, startingAt: captured), deltaTime: 1 / 60))
            for (index, (old, new)) in zip(before, snapshot()).enumerated() {
                #expect(old.hidden == new.hidden, "Nothing appears or vanishes at \(seconds) s")
                #expect(same(old.transform, new.transform), "Layer \(index) snaps at \(seconds) s")
                #expect(abs(old.bounds.width - new.bounds.width) < 0.0001 && abs(old.position.x - new.position.x) < 0.0001)
            }
            var previous = book.transform.m23
            for step in stride(from: 49, through: 0, by: -1) {
                let pose = HonbakoBookReturnPose(progress: CGFloat(step) / 50, origin: slot, initialOpenness: extent)
                #expect(stage.draw(progress: pose.openness, source: slot,
                    paperFrame: pose.paperFrame(in: viewport, paired: true, startingAt: captured), deltaTime: 1 / 60))
                #expect(abs(book.transform.m23 - previous) < 0.05, "The book sits up gradually")
                #expect(book.transform.m23 <= previous + 0.0001, "It only comes upright on the way back")
                previous = book.transform.m23
            }
            #expect(CATransform3DIsIdentity(book.transform))
            #expect(abs(book.position.x - slot.minX) < 0.0001)
            #expect(abs(book.bounds.height - slot.height) < 0.0001)
            #expect(flats(in: book).filter { !$0.isHidden && abs($0.transform.m33) < 0.35 }.isEmpty, "Back on the shelf it is flat")
            #expect(stage.completedSourceFrame == slot)
            #expect(stage.completedProgress == 0)
        }
    }

    @Test("The book leaves the shelf softly, and until its first leaf lifts it moves the same whatever the reader holds")
    func closedPhaseWaitsForNothing() {
        let guess = Choreography.Guess(paired: false, rightToLeft: false, pageCount: nil)
        let shelf = Choreography(readingFraction: nil, rightToLeft: false, hold: Choreography.untilLoaded)
        let first = shelf.pose(atTime: 1.0 / 60)
        #expect(first.pitch > 0 && first.pitch < 4 * .pi / 180 && first.rise > 0 && first.rise < 0.05)
        var before = shelf.pose(atTime: 0)
        var fastest: CGFloat = 0
        for step in 1...40 {
            let now = shelf.pose(atTime: Double(step) / 60)
            let speed = (now.pitch - before.pitch) / Choreography.shutPitch
            #expect(speed < 0.14, "The lean never snaps: \(speed) at frame \(step)")
            if step <= 3 { #expect(speed >= fastest, "It gathers speed over its first frames") }
            fastest = max(fastest, speed)
            before = now
        }
        #expect(shelf.pose(atTime: 0.1).pitch > Choreography.shutPitch * 0.2)
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        for fraction: Double? in [nil, 0, 0.5, 1] {
            for (paired, rightToLeft, pages) in [(false, false, 20), (true, true, 300), (true, false, 120)] {
                for hold in [0, 0.3, 2] {
                    let real = Choreography(readingFraction: fraction, rightToLeft: rightToLeft, pageCount: pages,
                                            hold: hold, guess: guess)
                    for step in 0...24 {
                        let time = (Choreography.contentDelay + hold) * Double(step) / 25
                        let pose = real.pose(atTime: time), waiting = shelf.pose(atTime: time)
                        #expect(pose.known == 0 && pose.zoom == 0)
                        #expect(pose.leaves.allSatisfy { $0 == 0 } && pose.readShare == 0)
                        #expect(pose.rise == waiting.rise && pose.depth == waiting.depth)
                        if time <= hold + Choreography.coverDelay {
                            #expect(pose.pitch == waiting.pitch, "It leans further only as its cover opens")
                            #expect(pose.openness == 0 && waiting.openness == 0 && pose.lift == waiting.lift,
                                    "The cover stays shut until the reader is here")
                            #expect(pose.float == waiting.float, "It floats the same, too")
                        }
                        #expect(pose.thickness == waiting.thickness, "Its thickness is still the shelf's guess")
                    }
                    let early = real.pose(atTime: 0.1)
                    var shelfPose = shelf.pose(atTime: 0.1)
                    shelfPose.openness = early.openness
                    let closed = shelf.paperFrame(source: source, viewport: viewport, paired: false, rightToLeft: false,
                                                  pose: shelfPose)
                    let frame = real.paperFrame(source: source, viewport: viewport, paired: paired, rightToLeft: rightToLeft,
                                                pose: early)
                    let leaf = HonbakoBookMotion.stationaryLeaf(in: frame, paired: paired, rightToLeft: rightToLeft)
                    #expect(abs(leaf.minX - closed.minX) < 0.001 && abs(leaf.width - closed.width) < 0.001)
                    #expect(abs(leaf.minY - closed.minY) < 0.001 && abs(leaf.height - closed.height) < 0.001)
                    var previous = real.paperFrame(source: source, viewport: viewport, paired: paired,
                        rightToLeft: rightToLeft, pose: real.pose(atTime: hold + 0.1))
                    for step in 0...200 {
                        let time = hold + 0.1 + (Choreography.coverDelay + Choreography.coverDuration) * Double(step) / 200
                        let pose = real.pose(atTime: time)
                        let next = real.paperFrame(source: source, viewport: viewport, paired: paired,
                                                   rightToLeft: rightToLeft, pose: pose)
                        let nextLeaf = HonbakoBookMotion.stationaryLeaf(in: next, paired: paired, rightToLeft: rightToLeft)
                        let lastLeaf = HonbakoBookMotion.stationaryLeaf(in: previous, paired: paired, rightToLeft: rightToLeft)
                        #expect(abs(nextLeaf.midX - lastLeaf.midX) < 12 && abs(nextLeaf.width - lastLeaf.width) < 12,
                                "No jump at \(time) s")
                        if pose.known == 1 {
                            #expect(next == Choreography.paperFrame(source: source, viewport: viewport, paired: paired,
                                rightToLeft: rightToLeft, rise: pose.rise, zoom: pose.zoom, openness: pose.openness))
                            #expect(pose.thickness == real.thickness)
                        }
                        previous = next
                    }
                }
            }
        }
    }

    @Test("A reader that comes while the shut book still rises takes over unseen, whatever leaves it turns")
    func shutBookTakesOverWhileRising() {
        let waiting = Choreography(readingFraction: 1, rightToLeft: false, hold: Choreography.untilLoaded)
        let early = Choreography.coverDelay - 0.08
        let next = waiting.turning(atMost: 2).arriving(at: early)
        #expect(next.leafCount != waiting.leafCount)
        #expect(!waiting.agrees(with: next, atTime: early), "Turning fewer leaves, the whole openings never agree")
        #expect(waiting.shutAlike(with: next, until: early), "Shut, the book is the same in both")
        #expect(!waiting.shutAlike(with: next, until: Choreography.coverDelay + 0.05), "Not once the cover opens")
    }

    @Test("A book turning to its kept print stays shut until the print is there, then plays the whole movement")
    func keptPrintHoldsTheCover() {
        let shut = Choreography(readingFraction: 0.6, rightToLeft: true, pageCount: 40, hold: Choreography.untilLoaded, leavesWait: true)
        let prompt = shut.turningToPrint(at: 0)
        #expect(prompt.wait == 0 && !prompt.leavesWait && prompt.hold == Choreography.untilLoaded)
        let late = shut.turningToPrint(at: 0.5)
        #expect(abs(late.wait - (0.5 - Choreography.coverDelay)) < 0.000001)
        #expect(late.pose(atTime: 0.5).openness == 0 && late.pose(atTime: 0.5).leaves.allSatisfy { $0 == 0 })
        #expect(shut.shutAlike(with: late, until: 0.5), "The rising book goes on as it was")
        #expect(late.pose(atTime: 0.6).openness > 0)
        for time in stride(from: 0.6, through: 1.2, by: 0.1) {
            let a = prompt.pose(atTime: time), b = late.pose(atTime: time + late.wait)
            #expect(abs(a.openness - b.openness) < 0.001 && abs(a.zoom - b.zoom) < 0.001)
            #expect(zip(a.leaves, b.leaves).allSatisfy { abs($0 - $1) < 0.001 })
        }
        #expect(abs(late.settled - prompt.settled - late.wait) < 0.000001 && late.foreseen > late.settled)
        let arrived = late.arriving(at: late.settled + 1)
        #expect(arrived.wait == late.wait && abs(arrived.duration - arrived.settled - arrived.hold) < 0.000001)
        #expect(late.turning(atMost: 2).wait == late.wait)
    }

    @Test("A wait for the pages delays the cover, the leaves and the standing up, and nothing else: the book lies back shut")
    func holdShiftsOnlyTheContent() {
        let ready = Choreography(readingFraction: 1, rightToLeft: false)
        #expect(ready.arriving(at: Choreography.coverDelay).hold == 0, "A book ready before its cover was due opens with no wait")
        #expect(Choreography.contentDelay < Choreography.firstLeafDelay && Choreography.contentDelay > Choreography.coverDelay)
        #expect(abs(ready.arriving(at: 0.9).hold - (0.9 - Choreography.coverDelay)) < 0.000001)
        #expect(ready.arriving(at: 0.9) == Choreography(readingFraction: 1, rightToLeft: false, hold: 0.9 - Choreography.coverDelay))
        let kept = Choreography(readingFraction: 1, rightToLeft: false, leavesWait: false)
        #expect(kept.deadline > kept.landing && kept.deadline < kept.settled && ready.deadline == Choreography.coverDelay)
        #expect(kept.arriving(at: 0.8).hold == 0, "Its pages are not needed until it is the reader's page")
        #expect(kept.arriving(at: 0.8).duration == ready.duration)
        let late = kept.arriving(at: kept.settled + 2)
        #expect(late.hold > 2 && late.hold < 2.1 && abs(late.duration - kept.settled - late.hold) < 0.000001)
        for step in 0...120 {
            let time = Double(step) / 40
            #expect(late.pose(atTime: time) == ready.pose(atTime: time), "Nothing of it waits: \(time)")
        }
        let arrived = late.pose(atTime: kept.settled + 1)
        #expect(arrived.leaves.allSatisfy { $0 == 1 } && arrived.pitch == 0 && arrived.zoom == 1 && arrived.float == 0,
                "It waits as the reader's page, full size")
        let shelf = Choreography(readingFraction: 1, rightToLeft: false, hold: Choreography.untilLoaded, leavesWait: false)
        #expect(shelf.foreseen > shelf.settled && shelf.agrees(with: kept.arriving(at: 0.6), atTime: 0.8))
        let unread = Choreography(readingFraction: 1, rightToLeft: false, hold: Choreography.untilLoaded)
        #expect(unread.foreseen > Choreography.coverDelay + Choreography.coverDuration && unread.foreseen < unread.settled)
        #expect(unread.agrees(with: ready.arriving(at: 0.6), atTime: 0.55), "Until its reader is here it is the same")
        #expect(!unread.agrees(with: ready.arriving(at: 0.6), atTime: 0.9), "Then its leaves turn")
        #expect(late.pose(at: 1) == ready.pose(at: 1))
        let held = Choreography(readingFraction: 1, rightToLeft: false, hold: 0.8)
        #expect(ready.hold == 0 && abs(held.duration - ready.duration - 0.8) < 0.000001)
        #expect(Choreography(readingFraction: 1, rightToLeft: false, hold: -3).hold == 0)
        for step in 0...100 {
            let time = Choreography.coverDelay + Choreography.coverDuration
                + (ready.duration - Choreography.coverDelay - Choreography.coverDuration) * Double(step) / 100
            let pose = ready.pose(atTime: time), late = held.pose(atTime: time + 0.8)
            #expect(abs(pose.zoom - late.zoom) < 0.000001 && abs(pose.known - late.known) < 0.000001)
            #expect(abs(pose.readShare - late.readShare) < 0.000001 && abs(pose.lift - late.lift) < 0.000001)
            for (leaf, other) in zip(pose.leaves, late.leaves) { #expect(abs(leaf - other) < 0.000001) }
        }
        let waiting = held.pose(atTime: 0.8)
        #expect(waiting.openness == 0 && waiting.leaves.allSatisfy { $0 == 0 } && waiting.known == 0 && waiting.pitch == Choreography.shutPitch && waiting.rise == 1 && waiting.depth == 1)
        #expect(held.pose(at: 1) == ready.pose(at: 1))
        let long = Choreography(readingFraction: 1, rightToLeft: false, hold: Choreography.untilLoaded)
        var last = long.pose(atTime: 1.2).float
        var reach: CGFloat = 0
        for step in 1...600 {
            let float = long.pose(atTime: 1.2 + Double(step) / 60).float
            #expect(abs(float - last) < 0.0006, "The float is slow")
            reach = max(reach, abs(float))
            last = float
        }
        #expect(reach > 0.01 && reach <= Choreography.floatReach)
        var still = 0
        for step in 0..<600 where abs(long.pose(atTime: 1.2 + Double(step + 1) / 60).float
                                      - long.pose(atTime: 1.2 + Double(step) / 60).float) < 0.00002 { still += 1 }
        #expect(still < 60, "It only pauses at the top and bottom of each rise")
        let gives = (0...200).map { ready.pose(at: CGFloat($0) / 200).float }
        #expect((gives.max() ?? 0) > 0.004 && (gives.max() ?? 1) <= Choreography.bounceReach && (gives.min() ?? -1) > -0.003, "\(gives.max() ?? 0)")
        #expect(ready.pose(at: 0).float == 0 && ready.pose(at: 1).float == 0)
        var floated = held.pose(atTime: 0).float
        for step in 1...Int(held.duration * 240) {
            let float = held.pose(atTime: Double(step) / 240).float
            #expect(abs(float - floated) < 0.001)
            floated = float
        }
        #expect(held.pose(at: 1).float == 0)
    }

    @Test("The opening's own book takes over from the loading screen's on the same pose")
    func stagesAgreeAtTheHandOff() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let tile = CGRect(x: 600, y: 380, width: 120, height: 176)
        let guess = Choreography.Guess(paired: true, rightToLeft: true, pageCount: nil)
        let shelf = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.red), paired: true,
            rightToLeft: true, choreography: Choreography(readingFraction: nil, rightToLeft: true, hold: Choreography.untilLoaded))
        for arrival in [0.1, 0.24, 0.6, 1.5] {
            let choreography = Choreography(readingFraction: 0.7, rightToLeft: true, pageCount: 300,
                                            guess: guess).arriving(at: arrival)
            let own = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue), paired: false,
                                                 rightToLeft: true, choreography: choreography)
            let time = min(arrival, choreography.hold + Choreography.contentDelay)
            #expect(shelf.draw(clock: CGFloat(time / shelf.choreography.duration), source: tile))
            #expect(own.draw(clock: CGFloat(time / choreography.duration), source: tile))
            let before = try #require(shelf.completedLeafFrame), after = try #require(own.completedLeafFrame)
            #expect(abs(before.minX - after.minX) < 0.01 && abs(before.minY - after.minY) < 0.01)
            #expect(abs(before.width - after.width) < 0.01 && abs(before.height - after.height) < 0.01)
            #expect(abs(shelf.completedPitch - own.completedPitch) < 0.0001)
            func sides(_ stage: HonbakoBookRiffleStageView) throws -> [CGFloat] {
                let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
                return flats(in: book).filter { !$0.isHidden && abs($0.transform.m33) < 0.35 }
                    .map { min($0.bounds.width, $0.bounds.height) }.sorted()
            }
            let shelfSides = try sides(shelf), ownSides = try sides(own)
            #expect(shelfSides.count == ownSides.count)
            for (a, b) in zip(shelfSides, ownSides) { #expect(abs(a - b) < 0.01, "The same body, side for side") }
        }
    }

    @Test("Open, the book is bound: pages fall into one binding, leaves stay joined to it, fore-edges slope to the boards")
    func openBookIsBound() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        let choreography = Choreography(readingFraction: 0.5, rightToLeft: false, pageCount: 300)
        let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
            paired: true, rightToLeft: false, choreography: choreography)
        let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
        let leaves = (book.sublayers ?? []).filter { $0 is CATransformLayer && $0.bounds.width == 64 }
        #expect(HonbakoBookRiffleStageView.gutterFall(0) == 1)
        #expect(HonbakoBookRiffleStageView.gutterFall(HonbakoBookRiffleStageView.gutterReach) == 0)
        #expect(HonbakoBookRiffleStageView.strips >= 16, "Enough strips that a turning leaf is a curve")
        var fall: CGFloat = 1
        for step in 1...40 {
            let next = HonbakoBookRiffleStageView.gutterFall(HonbakoBookRiffleStageView.gutterReach * CGFloat(step) / 40)
            #expect(next < fall && fall - next < 0.06, "The fall into the binding is one smooth curve")
            fall = next
        }
        for step in 0...120 {
            let seconds = Self.leavesDown(choreography) * Double(step) / 120
            #expect(stage.draw(clock: CGFloat(seconds / choreography.duration), source: source))
            for index in stride(from: 0, to: leaves.count, by: HonbakoBookRiffleStageView.strips) where !leaves[index].isHidden {
                #expect(abs(leaves[index].transform.m41) < 0.0001 && leaves[index].position.x == 0)
            }
        }
        #expect(stage.draw(clock: CGFloat(Choreography.coverDelay / choreography.duration), source: source))
        let pages = (book.sublayers ?? []).filter { !($0 is CATransformLayer) && $0.bounds.width == 64 && !$0.isHidden }
        #expect(pages.count == HonbakoBookRiffleStageView.strips, "The top page lies in strips")
        #expect(pages.allSatisfy { abs($0.transform.m13) < 0.0001 }, "Closed, the page is flat")
        let shut = flats(in: book).compactMap { $0 as? CAShapeLayer }.filter { !$0.isHidden }
        #expect(shut.count == 2 && shut.allSatisfy { ($0.path?.boundingBoxOfPath.width ?? 0) <= $0.bounds.width + 0.001 })
        #expect(stage.draw(clock: CGFloat(Self.leavesDown(choreography) / choreography.duration), source: source))
        let open = (book.sublayers ?? []).filter { !($0 is CATransformLayer) && $0.bounds.width == 64 && !$0.isHidden }
        #expect(open.count >= HonbakoBookRiffleStageView.strips)
        #expect(open.filter { abs($0.transform.m13) > 0.01 }.count >= 2, "It falls into the binding over its first strips")
        let cut = flats(in: book).compactMap { $0 as? CAShapeLayer }.filter { !$0.isHidden }
        #expect(cut.count == 4)
        let page = book.bounds.width / 2
        #expect(cut.allSatisfy { $0.bounds.width > page + 0.5 }, "The fore-edge slopes out from the top leaf")
        #expect(cut.allSatisfy { $0.bounds.width < page + book.bounds.height * Choreography.thickestBook * HonbakoBookRiffleStageView.fan + 1 },
                "No further than its own depth allows; the boards reach past it")
        let arch = try #require((book.sublayers ?? []).first { $0.name == "spineArch" })
        #expect(!arch.isHidden && arch.bounds.height > 2 && arch.position.x == 0, "The back of the spine arches up under the gutter")
    }

    @Test("A stretch drawn ahead is played by the display, leaves the book as it was, and is given back on a cancel")
    func playsAhead() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        let waiting = Choreography(readingFraction: nil, rightToLeft: true, hold: Choreography.untilLoaded)
        let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, title: "Title",
            paired: true, rightToLeft: true, choreography: waiting)
        #expect(stage.draw(clock: 0, source: source))
        let frames = stage.completedFrames
        let rehearsal = try #require(stage.rehearse(from: 0, to: 1.5, source: source))
        #expect(abs(rehearsal.end - 1.5) < 0.02)
        #expect(stage.completedFrames == frames && stage.completedPitch == 0, "Drawing ahead leaves the book where it was")
        #expect(!stage.isPlaying)
        stage.play(rehearsal, zero: CACurrentMediaTime())
        #expect(stage.isPlaying && abs(stage.playsUntil - 1.5) < 0.02)
        func layers(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(layers) }
        let moving = layers(stage.layer).filter { $0.animationKeys()?.contains("Honbako.Rehearsed.1.transform") == true }
        #expect(moving.count >= 2, "The book and its cover are both in the display's hands")
        let lean = try #require(moving.compactMap { $0.animation(forKey: "Honbako.Rehearsed.1.transform") as? CAKeyframeAnimation }
            .first { ($0.values?.count ?? 0) > 80 })
        #expect(abs(lean.duration - 1.5) < 0.02 && lean.calculationMode == .linear)
        #expect(layers(stage.layer).contains { $0.animationKeys()?.contains { $0.hasPrefix("Honbako.Rehearsed.") } != true })
        let rest = try #require(stage.rehearse(from: 1.5, to: 2, source: source))
        stage.play(rest, zero: CACurrentMediaTime(), after: true)
        #expect(stage.isPlaying && abs(stage.playsUntil - 2) < 0.02)
        #expect(moving.allSatisfy { $0.animation(forKey: "Honbako.Rehearsed.1.transform") != nil
            && ($0.animation(forKey: "Honbako.Rehearsed.2.transform") as? CAKeyframeAnimation)?.fillMode == .forwards })
        #expect(stage.rehearse(from: 0.5, to: 0.52, source: source) == nil)
        #expect(stage.draw(progress: 0.5, source: source, paperFrame: nil, deltaTime: 1.0 / 60))
        #expect(!stage.isPlaying)
        #expect(layers(stage.layer).allSatisfy { ($0.animationKeys() ?? []).allSatisfy { !$0.hasPrefix("Honbako.Rehearsed.") } })
    }

    @Test("No page in view is ever blank: the cover opens on plain paper, never the cover again, and leaves wait for a print")
    func noFaceIsBlank() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        let waiting = Choreography(readingFraction: nil, rightToLeft: true, hold: Choreography.untilLoaded)
        let unread = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, title: "Title",
            paired: true, rightToLeft: true, choreography: waiting)
        #expect(!unread.hasSpread)
        #expect(unread.printedLeafFaces.allSatisfy { !$0.front && !$0.back }, "Nothing printed before any page is in hand")
        for step in 0...240 {
            #expect(unread.draw(clock: CGFloat(Double(step) / 60 / waiting.duration), source: source))
            #expect(unread.blankFaces.isEmpty, "Blank at \(Double(step) / 60) s: \(unread.blankFaces)")
        }
        let wrong = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, paired: true,
            rightToLeft: true, choreography: Choreography(readingFraction: 1, rightToLeft: true))
        let caught = stride(from: 0.4, through: 1.0, by: 0.05).contains { clock in
            wrong.draw(clock: CGFloat(clock), source: source) && !wrong.blankFaces.isEmpty
        }
        #expect(caught)
        let kept = Choreography(readingFraction: 1, rightToLeft: true, pageCount: 200, hold: Choreography.untilLoaded,
                                leavesWait: false)
        let read = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, title: "Title",
            paired: true, rightToLeft: true, choreography: waiting)
        read.supply(spread: image(.blue), animated: false)
        read.follow(kept)
        #expect(read.hasSpread && read.choreography.leafCount == 10)
        let faces = read.printedLeafFaces
        #expect(faces.allSatisfy { !$0.front })
        #expect(faces.dropLast().allSatisfy { !$0.back })
        #expect(faces.last?.backIsPlace == true, "The last leaf lands as the reader's facing page")
        for step in 0...240 {
            #expect(read.draw(clock: CGFloat(Double(step) / 60 / kept.duration), source: source))
            #expect(read.blankFaces.isEmpty, "Blank at \(Double(step) / 60) s: \(read.blankFaces)")
        }
        for fraction: Double? in [nil, 0.5, 1] {
            for paired in [false, true] {
                let choreography = Choreography(readingFraction: fraction, rightToLeft: false, pageCount: 80)
                let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
                    title: "Title", paired: paired, rightToLeft: false, choreography: choreography)
                for step in 0...200 {
                    #expect(stage.draw(clock: CGFloat(step) / 200, source: source))
                    #expect(stage.blankFaces.isEmpty, "Blank at \(step): \(stage.blankFaces)")
                }
            }
        }
    }

    @Test("Leaves show the pages before the reader's place, each its own page, in order back from it; the rest are plain")
    func leavesShowEarlierPages() throws {
        let paired = HonbakoBookRiffleStageView.earlierPageFaces(leafCount: 3, paired: true)
        #expect(paired.map(\.front) == [4, 2, 0])
        #expect(paired.map(\.back) == [3, 1, nil])
        let single = HonbakoBookRiffleStageView.earlierPageFaces(leafCount: 3, paired: false)
        #expect(single.map(\.front) == [2, 1, 0])
        #expect(single.map(\.back) == [nil, nil, nil])
        for faces in [paired, single] {
            let indices = faces.flatMap { [$0.front, $0.back].compactMap { $0 } }
            #expect(Set(indices).count == indices.count, "No page shows on two faces")
        }

        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        let kept = Choreography(readingFraction: 1, rightToLeft: false, pageCount: 200, hold: Choreography.untilLoaded,
                                leavesWait: false)
        let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
            paired: true, rightToLeft: false, choreography: kept)
        #expect(stage.choreography.leafCount == 10)
        stage.supply(pages: [image(.green), image(.yellow), image(.orange)], animated: false)
        var faces = stage.printedLeafFaces
        #expect(faces[9].front && faces[9].backIsPlace)
        #expect(faces[8].front && faces[8].back)
        #expect(faces.prefix(8).allSatisfy { !$0.front && !$0.back })
        let fronts = stage.leafFrontPrints, backs = stage.leafBackPrints
        let shown = (fronts + backs).compactMap { $0 }
        #expect(Set(shown.map { ObjectIdentifier($0 as AnyObject) }).count == shown.count, "Each print is its own page")
        let crops = stage.leafBackCrops
        #expect(crops.dropLast().allSatisfy { abs($0.width - 1 / CGFloat(HonbakoBookRiffleStageView.strips)) < 0.0001 })
        #expect(abs((crops.last?.width ?? 0) - 0.5 / CGFloat(HonbakoBookRiffleStageView.strips)) < 0.0001)
        for step in 0...200 {
            #expect(stage.draw(clock: CGFloat(step) / 200, source: source))
            #expect(stage.blankFaces.isEmpty, "Blank at \(step): \(stage.blankFaces)")
        }
        stage.follow(Choreography(readingFraction: 0.5, rightToLeft: false, pageCount: 200, hold: Choreography.untilLoaded,
                                  leavesWait: false))
        faces = stage.printedLeafFaces
        #expect(faces.last?.front == true && faces.last?.backIsPlace == true)
        #expect(faces.dropLast().last.map { $0.front && $0.back } == true)
    }

    @Test("A book's prints and their see-throughs are made off the main thread, and put on as made")
    func printsAreMadeAside() async throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let kept = Choreography(readingFraction: 1, rightToLeft: true, pageCount: 200, hold: Choreography.untilLoaded,
                                leavesWait: false)
        let pages = [image(.green), image(.yellow), image(.orange), image(.purple)]
        func stage() -> HonbakoBookRiffleStageView {
            HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, paired: true, rightToLeft: true,
                                       choreography: kept)
        }
        let here = stage()
        here.supply(spread: image(.blue), animated: false)
        here.supply(pages: pages, animated: false)
        let aside = stage()
        let recipe = aside.printRecipe
        let spread = image(.blue)
        let prints = await Task.detached {
            HonbakoBookRiffleStageView.prints(spread: spread, pages: pages, recipe: recipe)
        }.value
        #expect(prints.pages?.count == pages.count)
        #expect(prints.ghosts.count == pages.count + 1, "Each page's and the facing half's see-through")
        aside.supply(prints, animated: false)
        #expect(aside.ghostsMadeHere == 0, "Nothing is made on the main thread once the prints are in hand")
        #expect(aside.hasSpread)
        #expect(aside.printedLeafFaces.map(\.front) == here.printedLeafFaces.map(\.front))
        #expect(aside.printedLeafFaces.map(\.back) == here.printedLeafFaces.map(\.back))
        #expect(aside.leafGhosts.map(\.front) == here.leafGhosts.map(\.front))
        #expect(aside.leafGhosts.map(\.back) == here.leafGhosts.map(\.back))
        let other = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, paired: false,
                                               rightToLeft: true, choreography: kept)
        other.supply(prints, animated: false)
        #expect(other.hasSpread)
        #expect(other.printedLeafFaces.contains { $0.front })
    }

    @Test("One book from the tap to the page: the book lying back takes the reader's print and goes on from its pose")
    func theLyingBookCarriesOn() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let tile = CGRect(x: 600, y: 380, width: 120, height: 176)
        for arrival in [0.2, 0.45, 0.7, 2.5] {
            let waiting = Choreography(readingFraction: 0.6, rightToLeft: true, pageCount: 40, hold: Choreography.untilLoaded)
            let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, title: "Title",
                paired: true, rightToLeft: true, choreography: waiting)
            #expect(stage.matches(paired: true, rightToLeft: true, paper: .white))
            #expect(!stage.matches(paired: false, rightToLeft: true, paper: .white))
            #expect(!stage.matches(paired: true, rightToLeft: true, paper: .black))
            #expect(stage.draw(clock: CGFloat(arrival / waiting.duration), source: tile))
            let book = try #require(stage.layer.sublayers?.compactMap { $0 as? CATransformLayer }.first)
            let before = (frame: try #require(stage.completedLeafFrame), pitch: stage.completedPitch, lean: book.transform)
            let guess = Choreography.Guess(paired: true, rightToLeft: true, pageCount: 40)
            let real = Choreography(readingFraction: 1, rightToLeft: true, pageCount: 300, guess: guess).arriving(at: arrival)
            stage.follow(real)
            stage.supply(spread: image(.blue))
            #expect(stage.choreography == real && stage.hasSpread)
            #expect(stage.draw(clock: CGFloat(arrival / real.duration), source: tile))
            let after = try #require(stage.completedLeafFrame)
            #expect(abs(before.frame.minX - after.minX) < 0.01 && abs(before.frame.minY - after.minY) < 0.01)
            #expect(abs(before.frame.width - after.width) < 0.01 && abs(before.frame.height - after.height) < 0.01)
            #expect(abs(before.pitch - stage.completedPitch) < 0.0001 && same(before.lean, book.transform),
                    "The same pose on the same frame at \(arrival) s")
            #expect(stage.blankFaces.isEmpty)
            var previous = after
            for step in 1...Int((real.duration - arrival) * 60) {
                #expect(stage.draw(clock: CGFloat((arrival + Double(step) / 60) / real.duration), source: tile))
                let next = try #require(stage.completedLeafFrame)
                #expect(abs(next.midX - previous.midX) < 40 && abs(next.height - previous.height) < 40)
                #expect(stage.blankFaces.isEmpty)
                previous = next
            }
            #expect(stage.draw(clock: 1, source: tile))
            #expect(stage.completedPaperFrame == viewport)
        }
    }

    private func same(_ a: CATransform3D, _ b: CATransform3D) -> Bool {
        let left = [a.m11, a.m12, a.m13, a.m14, a.m21, a.m22, a.m23, a.m24, a.m31, a.m32, a.m33, a.m34, a.m41, a.m42, a.m43, a.m44]
        let right = [b.m11, b.m12, b.m13, b.m14, b.m21, b.m22, b.m23, b.m24, b.m31, b.m32, b.m33, b.m34, b.m41, b.m42, b.m43, b.m44]
        return zip(left, right).allSatisfy { abs($0 - $1) < 0.000001 }
    }

    private func flats(in book: CALayer) -> [CALayer] {
        (book.sublayers ?? []).flatMap { layer -> [CALayer] in
            guard layer is CATransformLayer else { return layer.name == "spineArch" ? [] : [layer] }
            return layer.bounds.width == 64 ? [] : (layer.sublayers ?? [])
        }
    }

    @Test("Reduce Motion keeps its short cross-fade; otherwise the transition reports the choreography's length")
    func reportedDuration() {
        let transition = HonbakoBookTransition(coverImage: nil, readerSurface: { nil }, paired: { true },
                                               readsRightToLeft: { true }, sourceView: { nil })
        transition.readingFraction = { 1 }
        #expect(transition.openingChoreography == Choreography(readingFraction: 1, rightToLeft: true))
        transition.pageCount = { 300 }
        #expect(transition.openingChoreography == Choreography(readingFraction: 1, rightToLeft: true, pageCount: 300))
        let opening = HonbakoBookOpeningAnimator(opening: true, book: transition).transitionDuration(using: nil)
        let closing = HonbakoBookOpeningAnimator(opening: false, book: transition).transitionDuration(using: nil)
        if UIAccessibility.isReduceMotionEnabled {
            #expect(opening == HonbakoMotion.Book.reducedDuration)
            #expect(closing == HonbakoMotion.Book.reducedDuration)
        } else {
            #expect(opening == transition.openingChoreography.duration)
            #expect(closing == HonbakoMotion.Book.settleDuration(closing: true), "Closing is unchanged")
        }
        #expect(HonbakoBookOpeningAnimator.stage(opening: true, reduceMotion: false, hasPrint: true, thick: false) == .riffle)
        #expect(HonbakoBookOpeningAnimator.stage(opening: true, reduceMotion: false, hasPrint: true, thick: true) == .riffle)
        #expect(HonbakoBookOpeningAnimator.stage(opening: false, reduceMotion: false, hasPrint: true, thick: false) == .flat)
        #expect(HonbakoBookOpeningAnimator.stage(opening: false, reduceMotion: false, hasPrint: true, thick: true) == .thick)
        #expect(HonbakoBookOpeningAnimator.stage(opening: true, reduceMotion: false, hasPrint: false, thick: false) == .none)
        for opening in [false, true] {
            #expect(HonbakoBookOpeningAnimator.stage(opening: opening, reduceMotion: true, hasPrint: true, thick: false) == .none,
                    "Reduce Motion draws no book: no lean and no riffle, only the cross-fade")
        }
    }

    @Test("A book kept shut while the rest of its opening is drawn plays that opening whole, only later")
    func drawingAheadLateDelaysTheOpening() throws {
        let waiting = Choreography(readingFraction: 0.5, rightToLeft: true, pageCount: 120,
                                   hold: Choreography.untilLoaded, leavesWait: true)
        let arrival = 2.0
        let next = waiting.arriving(at: arrival)
        let from = arrival - 0.02
        #expect(next.pose(atTime: from).openness == 0, "Still shut where the rest is drawn from")
        let overrun = 0.3
        let later = try #require(HonbakoBookRiffleStageView.delay(next, overrun: overrun, from: from, after: false))
        #expect(abs(later.hold - next.hold - overrun) < 1e-9)
        #expect(abs(later.duration - next.duration - overrun) < 1e-9)
        for step in 0...Int(overrun * 60) {
            let time = from + Double(step) / 60
            #expect(later.pose(atTime: time).openness == 0, "Shut at \(time)")
        }
        var time = from
        while time <= next.duration + 1.0 / 60 {
            let first = next.pose(atTime: time), shifted = later.pose(atTime: time + overrun)
            func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }
            #expect(near(first.openness, shifted.openness) && near(first.zoom, shifted.zoom)
                    && near(first.pitch, shifted.pitch) && near(first.rise, shifted.rise)
                    && near(first.depth, shifted.depth) && zip(first.leaves, shifted.leaves).allSatisfy(near),
                    "Same pose \(overrun)s later at \(time)")
            time += 1.0 / 60
        }
        #expect(later.pose(at: 1).zoom == 1, "It still ends exactly on the reader's page")
        var opened: CGFloat = 0
        for step in 0...600 {
            let openness = later.pose(atTime: Double(step) / 600 * later.duration).openness
            #expect(openness >= opened - 1e-9)
            opened = max(opened, openness)
        }
        #expect(HonbakoBookRiffleStageView.delay(next, overrun: overrun, from: from, after: true) == nil)
        #expect(HonbakoBookRiffleStageView.delay(next, overrun: 0, from: from, after: false) == nil)
        #expect(HonbakoBookRiffleStageView.delay(next, overrun: overrun, from: arrival + 0.3, after: false) == nil,
                "A cover already swinging is not shut again")
        #expect(HonbakoBookRiffleStageView.delay(waiting, overrun: overrun, from: from, after: false) == nil)
        let kept = Choreography(readingFraction: 0.5, rightToLeft: true, pageCount: 120, leavesWait: false)
            .arriving(at: 3)
        #expect(HonbakoBookRiffleStageView.delay(kept, overrun: overrun, from: from, after: false) == nil)
    }

    @Test("An opened book lands on the reader's own two pages, never the cover, with no blank face on the way")
    func landsOnTheReadersOwnPages() throws {
        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 120, y: 130, width: 170, height: 250)
        for rightToLeft in [true, false] {
            let waiting = Choreography(readingFraction: 0.5, rightToLeft: rightToLeft, pageCount: 120,
                                       hold: Choreography.untilLoaded, leavesWait: true)
            let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: nil, paired: true,
                                                   rightToLeft: rightToLeft, choreography: waiting)
            stage.supply(spread: image(.purple), animated: false)
            let kept = try #require(stage.spreadPrint)
            for step in 0...30 { #expect(stage.draw(clock: CGFloat(Double(step) / 60 / waiting.duration), source: source)) }
            let reader = image(.blue)
            let next = waiting.arriving(at: 2)
            stage.follow(next)
            stage.supply(spread: reader, animated: false)
            stage.supply(pages: [image(.green), image(.yellow), image(.orange)], animated: false)
            let later = try #require(HonbakoBookRiffleStageView.delay(next, overrun: 0.25, from: 1.98, after: false))
            stage.follow(later)
            let printed = try #require(stage.spreadPrint)
            #expect((printed as AnyObject) !== (kept as AnyObject))
            for step in 0...240 {
                let clock = CGFloat(step) / 240
                #expect(stage.draw(clock: clock, source: source))
                #expect(stage.blankFaces.isEmpty, "Blank at \(clock): \(stage.blankFaces)")
            }
            let faces = stage.facingPagePrints
            #expect(!faces.isEmpty)
            #expect(faces.allSatisfy { $0 != nil && ($0 as AnyObject) !== (stage.coverArt as AnyObject) })
            #expect(faces.allSatisfy { ($0 as AnyObject) === (printed as AnyObject) }, "The reader's print, not the kept one")
            let end = later.pose(at: 1)
            #expect(end.openness == 1 && end.zoom == 1 && end.leaves.allSatisfy { $0 == 1 },
                    "Cover open flat, every leaf down, at the reader's frame")
        }
    }

    @Test("The book opened from the shelf reads the way the reader will, from the viewer saved with the series")
    func tapLayoutIsTheReaders() throws {
        let defaults = try #require(UserDefaults(suiteName: "HonbakoOpeningLayoutTests"))
        defer { defaults.removePersistentDomain(forName: "HonbakoOpeningLayoutTests") }
        let id = MangaIdentifier(sourceKey: "test.source", mangaKey: "series")
        let wide = CGSize(width: 1300, height: 920), tall = CGSize(width: 420, height: 900)
        let saved: [ReadingMode?] = [nil, .rtl, .ltr, .vertical, .webtoon]
        let choices: [String?] = [nil, "auto", "default", "rtl", "ltr", "webtoon", "scroll"]
        func viewer(_ mode: ReadingMode?) -> Viewer {
            switch mode {
            case .rtl: .rightToLeft
            case .ltr: .leftToRight
            case .vertical: .vertical
            case .webtoon: .webtoon
            default: .unknown
            }
        }
        for savedViewer in saved {
            for shelfViewer in [Viewer.unknown, viewer(savedViewer)] {
                let readerViewer = shelfViewer == .unknown ? viewer(savedViewer) : shelfViewer
                for seriesChoice in choices {
                    for globalChoice in [nil, "ltr", "rtl"] as [String?] {
                        defaults.set(seriesChoice, forKey: ReadingMode.preferenceKey(for: id))
                        defaults.set(globalChoice, forKey: ReadingMode.preferenceKey)
                        let tap = ReadingMode.series(id, viewer: shelfViewer, savedViewer: savedViewer, defaults: defaults)
                        let reader = ReadingMode.series(id, viewer: readerViewer, savedViewer: savedViewer, defaults: defaults)
                        #expect(tap.mode == reader.mode, "saved \(String(describing: savedViewer)), shelf \(shelfViewer)")
                        for viewport in [wide, tall] {
                            let layout = HonbakoReaderLoadingViewController.openingLayout(mode: tap.mode, viewport: viewport, text: false)
                            #expect(layout.paired == (viewport == wide && (reader.mode == .ltr || reader.mode == .rtl)))
                            #expect(layout.rightToLeft == (reader.mode == .rtl))
                        }
                    }
                }
            }
        }
        defaults.removeObject(forKey: ReadingMode.preferenceKey(for: id))
        defaults.removeObject(forKey: ReadingMode.preferenceKey)
        let before = ReadingMode.resolve(series: nil, default: nil,
            source: ReadingMode.sourceMode(viewer: .unknown, fallback: .rtl), sourceDecidesReader: false)
        let tap = ReadingMode.series(id, viewer: .unknown, savedViewer: .ltr, defaults: defaults)
        let reader = ReadingMode.series(id, viewer: .leftToRight, savedViewer: .ltr, defaults: defaults)
        #expect(before == .rtl && tap.mode == .ltr && reader.mode == .ltr)
        #expect(!HonbakoReaderLoadingViewController.openingLayout(mode: tap.mode, viewport: wide, text: false).rightToLeft)
        let webtoon = ReadingMode.series(id, viewer: .unknown, savedViewer: .webtoon, defaults: defaults)
        #expect(!HonbakoReaderLoadingViewController.openingLayout(mode: webtoon.mode, viewport: wide, text: false).paired)
        #expect(!HonbakoReaderLoadingViewController.openingLayout(mode: .rtl, viewport: wide, text: true).rightToLeft)

        let fresh = MangaIdentifier(sourceKey: "test.source", mangaKey: UUID().uuidString)
        let global = ReaderPagedViewController.pageOffset(for: fresh, defaults: defaults)
        defaults.set(!global, forKey: "Reader.pagedPageOffset.\(fresh)")
        #expect(ReaderPagedViewController.pageOffset(for: fresh, defaults: defaults) == !global)
        defaults.set(global, forKey: "Reader.pagedPageOffset.\(fresh)")
        #expect(ReaderPagedViewController.pageOffset(for: fresh, defaults: defaults) == global)
    }

    @Test("A kept print paired with the first page apart is not used once the pages pair the other way")
    func keptPrintKnowsItsPageOffset() {
        let landscape = CGSize(width: 1314, height: 924)
        var facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: true, readingFraction: 0.5, pageCount: 22,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white), pageOffset: true)
        #expect(facts.fits(paired: true, rightToLeft: true, viewport: landscape, paper: .white, pageOffset: true))
        #expect(!facts.fits(paired: true, rightToLeft: true, viewport: landscape, paper: .white, pageOffset: false))
        #expect(facts.fits(paired: true, rightToLeft: true, viewport: landscape, paper: .white), "A text book has no offset")
        facts.pageOffset = nil
        #expect(facts.fits(paired: true, rightToLeft: true, viewport: landscape, paper: .white, pageOffset: false),
                "A print kept before offsets were remembered")
        let single = HonbakoLastSpreadStore.Facts(paired: false, rightToLeft: true, readingFraction: 0.5, pageCount: 22,
            viewportWidth: 420, viewportHeight: 900, paper: HonbakoLastSpreadStore.name(of: .white), pageOffset: true)
        #expect(single.fits(paired: false, rightToLeft: true, viewport: CGSize(width: 420, height: 900), paper: .white,
                            pageOffset: false), "One page at a time, the offset pairs nothing")
    }

    @Test("Only as many leaves turn as there are pages to print on them, so no leaf is ever blank")
    func leavesTurnOnlyOntoPagesInHand() throws {
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: 0, paired: true) == 1)
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: 3, paired: true) == 2)
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: 8, paired: true) == 4)
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: 11, paired: true) == 6)
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: 3, paired: false) == 3)
        #expect(HonbakoBookRiffleStageView.printableLeaves(pages: 8, paired: false) == 8)
        let full = Choreography(readingFraction: 1, rightToLeft: true, pageCount: 200, hold: Choreography.untilLoaded)
        #expect(full.leafCount == 10)
        let fewer = full.turning(atMost: 2)
        #expect(fewer.leafCount == 2 && fewer.duration < full.duration && fewer.landing < full.landing)
        #expect(full.turning(atMost: 12) == full && full.turning(atMost: 0).leafCount == 1)
        #expect(fewer == Choreography(readingFraction: 1, rightToLeft: true, pageCount: 200,
                                      hold: Choreography.untilLoaded, leaves: 2), "The same as a book made with two leaves")

        let viewport = CGRect(x: 0, y: 0, width: 900, height: 600)
        let source = CGRect(x: 200, y: 130, width: 170, height: 250)
        for paired in [true, false] {
            for count in 0...8 {
                let pages = (0..<count).map { image(UIColor(hue: CGFloat($0) / 9, saturation: 1, brightness: 1, alpha: 1)) }
                let leaves = HonbakoBookRiffleStageView.printableLeaves(pages: count, paired: paired)
                let stage = HonbakoBookRiffleStageView(frame: viewport, cover: image(.red), spread: image(.blue),
                    paired: paired, rightToLeft: true, choreography: full.turning(atMost: leaves).arriving(at: 1))
                stage.supply(pages: pages, animated: false)
                let faces = stage.printedLeafFaces
                if count >= 1 {
                    #expect(faces.allSatisfy { $0.front && (!paired || $0.back || $0.backIsPlace) }, "Every face printed: \(count) pages")
                }
                for step in 0...120 {
                    #expect(stage.draw(clock: CGFloat(step) / 120, source: source))
                    #expect(stage.blankFaces.isEmpty)
                }
            }
        }
    }

    private func image(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
    }
}
