import CoreGraphics
import Foundation

struct HonbakoBookOpeningChoreography: Equatable {
    static let shutPitch: CGFloat = 11 * .pi / 180
    static let maximumPitch: CGFloat = 28 * .pi / 180
    static let standingReach: CGFloat = 1.25
    static func mostLeaves(paired: Bool) -> Int { paired ? 10 : 12 }
    static let unreadLeafCount = 1
    static let layDownDuration = 0.7
    static let riseDuration = 0.58
    static let coverDelay = 0.03
    static let coverDuration = 0.52
    static let coverBendLag = 0.05
    static let bounceReach: CGFloat = 0.012
    static let firstLeafDelay = 0.31
    static let contentDelay = 0.28
    static let leafFlight = 0.28
    static let leafBendLag = 0.055
    static let leafStagger = 0.05
    static let riffleDuration = 0.30
    static func stagger(of count: Int) -> Double {
        count > 1 ? min(leafStagger, riffleDuration / Double(count - 1)) : 0
    }
    static let settleTail = 0.09
    static let floatReach: CGFloat = 0.014
    static let floatPeriod = 2.8

    static let defaultPageCount = 48
    static let thicknessPerPage: CGFloat = 0.00045
    static let thinnestBook: CGFloat = 0.004
    static let thickestBook: CGFloat = 0.2

    private(set) var leafCount: Int
    let readShare: CGFloat
    let rightToLeft: Bool
    let thickness: CGFloat
    let settleStart: Double
    private(set) var settleDuration: Double
    private(set) var landing: Double
    private(set) var duration: Double
    private(set) var hold: Double
    private(set) var leavesWait: Bool
    private(set) var printWait: Double = 0
    var wait: Double { leavesWait ? hold : printWait }
    let guess: Guess?

    struct Guess: Equatable {
        var paired: Bool
        var rightToLeft: Bool
        var pageCount: Int?
    }

    static let untilLoaded: Double = 3600

    init(readingFraction: Double?, rightToLeft: Bool, paired: Bool = true, pageCount: Int? = nil, hold: Double = 0,
         leavesWait: Bool = true, leaves: Int? = nil, guess: Guess? = nil) {
        let count = max(1, leaves ?? Self.leafCount(readingFraction: readingFraction, pageCount: pageCount, paired: paired))
        let fraction = readingFraction.flatMap { $0.isFinite ? $0 : nil } ?? 0
        leafCount = count
        readShare = CGFloat(min(1, max(0.04, fraction)))
        self.rightToLeft = rightToLeft
        thickness = Self.thickness(pageCount: pageCount)
        landing = Self.leafStart(count - 1, of: count) + Self.leafFlight + Self.leafBendLag
        settleStart = Self.firstLeafDelay
        settleDuration = landing - Self.firstLeafDelay + Self.settleTail
        self.hold = max(0, hold.isFinite ? hold : 0)
        self.leavesWait = leavesWait
        self.guess = guess
        duration = settleStart + settleDuration + self.hold
    }

    var settled: Double { settleStart + settleDuration + printWait }

    var deadline: Double { leavesWait ? Self.coverDelay : settled - 0.05 }

    var foreseen: Double {
        leavesWait ? max(Self.layDownDuration, Self.riseDuration) + 0.04 : settled + 1.0 / 60
    }

    func arriving(at elapsed: Double) -> Self {
        var copy = self
        copy.hold = max(0, elapsed - deadline)
        copy.duration = settled + copy.hold
        return copy
    }

    func turningToPrint(at elapsed: Double) -> Self {
        stayingShut(for: max(0, elapsed - Self.coverDelay))
    }

    func stayingShut(for wait: Double) -> Self {
        var copy = self
        copy.leavesWait = false
        copy.printWait = max(0, wait)
        copy.duration = copy.settled + copy.hold
        return copy
    }

    func stayingShut(as other: Self) -> Self { other.leavesWait ? self : stayingShut(for: other.printWait) }

    func turning(atMost count: Int) -> Self {
        let count = max(1, min(leafCount, count))
        guard count != leafCount else { return self }
        var copy = self
        copy.leafCount = count
        copy.landing = Self.leafStart(count - 1, of: count) + Self.leafFlight + Self.leafBendLag
        copy.settleDuration = copy.landing - Self.firstLeafDelay + Self.settleTail
        copy.duration = copy.settled + copy.hold
        return copy
    }

    static func leafCount(readingFraction: Double?, pageCount: Int? = nil, paired: Bool = true) -> Int {
        guard let fraction = readingFraction, fraction.isFinite, fraction > 0 else { return unreadLeafCount }
        let pages = pageCount.flatMap { $0 > 0 ? $0 : nil } ?? defaultPageCount
        let before = (min(1, fraction) * Double(pages - 1)).rounded()
        return min(mostLeaves(paired: paired), max(1, Int((before / (paired ? 2 : 1)).rounded(.up))))
    }

    static func thickness(pageCount: Int?) -> CGFloat {
        let pages = pageCount.flatMap { $0 > 0 ? $0 : nil } ?? defaultPageCount
        return min(thickestBook, max(thinnestBook, CGFloat(pages) * thicknessPerPage))
    }

    static func binding(thickness: CGFloat) -> CGFloat { min(1, max(0, thickness / 0.06)) }

    static func readingFraction(page: Int, total: Int) -> Double {
        guard page > 1, total > 1 else { return 0 }
        return min(1, Double(page - 1) / Double(total - 1))
    }

    var turnDirection: CGFloat { rightToLeft ? 1 : -1 }

    static func leafStart(_ index: Int, of count: Int) -> Double {
        guard count > 1 else { return firstLeafDelay }
        let position = Double(index) / Double(count - 1)
        return firstLeafDelay + stagger(of: count) * Double(count - 1) * pow(position, 1.1)
    }

    struct Pose: Equatable {
        var openness: CGFloat
        var rise: CGFloat
        var zoom: CGFloat
        var pitch: CGFloat
        var depth: CGFloat
        var float: CGFloat = 0
        var lift: CGFloat
        var readShare: CGFloat
        var leaves: [CGFloat]
        var thickness: CGFloat
        var known: CGFloat
    }

    func agrees(with other: Self, atTime time: Double) -> Bool {
        let a = pose(atTime: time), b = other.pose(atTime: time)
        guard a.leaves.count == b.leaves.count else { return false }
        func near(_ x: CGFloat, _ y: CGFloat) -> Bool { abs(x - y) < 0.003 }
        return near(a.openness, b.openness) && near(a.rise, b.rise) && near(a.zoom, b.zoom) && near(a.pitch, b.pitch)
            && near(a.depth, b.depth) && near(a.float, b.float) && near(a.lift, b.lift) && near(a.readShare, b.readShare)
            && near(a.thickness, b.thickness) && zip(a.leaves, b.leaves).allSatisfy(near)
            && (0..<leafCount).allSatisfy { near(leafTurn($0, along: 1, atTime: time), other.leafTurn($0, along: 1, atTime: time)) }
    }

    func shutAlike(with other: Self, until time: Double) -> Bool {
        let a = pose(atTime: time), b = other.pose(atTime: time)
        func near(_ x: CGFloat, _ y: CGFloat) -> Bool { abs(x - y) < 0.003 }
        return a.openness <= 0 && b.openness <= 0 && a.lift <= 0 && b.lift <= 0
            && a.leaves.allSatisfy { $0 <= 0 } && b.leaves.allSatisfy { $0 <= 0 }
            && near(a.rise, b.rise) && near(a.zoom, b.zoom) && near(a.pitch, b.pitch) && near(a.depth, b.depth)
            && near(a.float, b.float) && near(a.thickness, b.thickness) && near(a.known, b.known)
    }

    func pose(at clock: CGFloat) -> Pose {
        let clock = min(1, max(0, clock))
        guard clock < 1 else { return pose(atTime: duration) }
        return pose(atTime: Double(clock) * duration)
    }

    func pose(atTime time: Double) -> Pose {
        let content = time - wait
        guard content < settleStart + settleDuration - 0.000000001 else {
            return Pose(openness: 1, rise: 1, zoom: 1, pitch: 0, depth: 0, lift: 0, readShare: readShare,
                        leaves: Array(repeating: 1, count: leafCount), thickness: thickness, known: 1)
        }
        let settle = (content - settleStart) / settleDuration
        let openness = coverTurn(along: 0, atTime: time)
        let known = Self.smooth((content - Self.contentDelay) / 0.3)
        let rise = Self.launch(time / Self.riseDuration)
        let zoom = Self.smoother((settle - 0.12) / 0.88)
        let turning = content
        let standing = 1 - Self.smoother(((turning - Self.firstLeafDelay) / (landing - Self.firstLeafDelay) - 0.2) / 0.8)
        let pitch = (Self.shutPitch * Self.sprung(time / Self.layDownDuration)
            + (Self.maximumPitch - Self.shutPitch) * openness) * standing
        let depth = Self.launch(time / 0.3) * (1 - Self.smooth((settle - 0.3) / 0.6))
        let lift = Self.smooth(Double(openness) / 0.3) * (1 - Self.smooth(settle))
        let leaves = (0..<leafCount).map { leafTurn($0, along: 0, atTime: time) }
        let landed = (0..<leafCount).reduce(CGFloat(0)) { $0 + leafTurn($1, along: 0.4, atTime: time) }
        let guessed = Self.thickness(pageCount: guess?.pageCount)
        let waited = max(0, min(time - Self.coverDelay, wait))
        let afloat = Self.smooth(waited / 0.6) * (1 - Self.smooth((content - Self.coverDelay) / 0.4))
        let float = Self.floatReach * afloat * CGFloat(sin(2 * Double.pi * waited / Self.floatPeriod))
            + Self.bounce(time) * (1 - Self.smooth(settle * 1.4))
        return Pose(openness: openness, rise: rise, zoom: zoom, pitch: pitch, depth: depth, float: float, lift: lift,
                    readShare: readShare * landed / CGFloat(leafCount), leaves: leaves,
                    thickness: guess == nil ? thickness : guessed + (thickness - guessed) * known, known: known)
    }

    func coverTurn(along position: CGFloat, atTime time: Double) -> CGFloat {
        Self.launch((time - wait - Self.coverDelay - Self.coverBendLag * Double(min(1, max(0, position)))) / Self.coverDuration)
    }

    func coverTurn(along position: CGFloat, at clock: CGFloat) -> CGFloat {
        guard clock < 1 else { return 1 }
        return coverTurn(along: position, atTime: Double(max(0, clock)) * duration)
    }

    func leafTurn(_ index: Int, along position: CGFloat, at clock: CGFloat) -> CGFloat {
        guard clock < 1 else { return 1 }
        return leafTurn(index, along: position, atTime: Double(max(0, clock)) * duration)
    }

    func leafTurn(_ index: Int, along position: CGFloat, atTime time: Double) -> CGFloat {
        let start = Self.leafStart(index, of: leafCount) + Self.leafBendLag * Double(min(1, max(0, position)))
        return Self.smooth((time - wait - start) / Self.leafFlight)
    }

    static func easeOut(_ value: Double) -> CGFloat {
        let x = 1 - min(1, max(0, value))
        return CGFloat(1 - x * x * x)
    }

    static func launch(_ value: Double) -> CGFloat {
        let x = 1 - pow(min(1, max(0, value)), 1.7)
        return CGFloat(1 - x * x * x)
    }

    static func sprung(_ value: Double) -> CGFloat {
        let x = min(1, max(0, value))
        guard x < 1 else { return 1 }
        let decay = 7.2, ring = 7.35
        return CGFloat(1 - exp(-decay * x) * (cos(ring * x) + decay / ring * sin(ring * x)))
    }

    static func bounce(_ time: Double) -> CGFloat {
        let x = time - 0.14
        guard x > 0, x < 1.2 else { return 0 }
        return bounceReach * 2.9 * smooth(x / 0.2) * CGFloat(exp(-6 * x) * sin(2 * Double.pi * x / 0.7))
    }

    static func smooth(_ value: Double) -> CGFloat {
        let x = min(1, max(0, value))
        return CGFloat(x * x * (3 - 2 * x))
    }

    static func smoother(_ value: Double) -> CGFloat {
        let x = min(1, max(0, value))
        return CGFloat(x * x * x * (x * (x * 6 - 15) + 10))
    }

    static func heldFrame(in viewport: CGRect, paired: Bool, rightToLeft: Bool) -> CGRect {
        let lean = sin(maximumPitch), flat = cos(maximumPitch)
        let pageWidth = viewport.width / (paired ? 2 : 1), pageHeight = viewport.height
        let tall = pageHeight * flat + pageWidth * lean * standingReach + pageHeight * thickestBook * lean
        let scale = min(0.62, viewport.height * 0.86 / tall, viewport.width * 0.7 / (pageWidth * 2))
        let width = pageWidth * scale, height = pageHeight * scale
        let midY = viewport.midY + (pageWidth * scale * lean * standingReach - height * thickestBook * lean) / 2
        if paired {
            return CGRect(x: viewport.midX - width, y: midY - height / 2, width: width * 2, height: height)
        }
        return CGRect(x: rightToLeft ? viewport.midX - width : viewport.midX, y: midY - height / 2,
                      width: width, height: height)
    }

    static func paperFrame(source: CGRect, viewport: CGRect, paired: Bool, rightToLeft: Bool,
                           rise: CGFloat, zoom: CGFloat, openness: CGFloat = 1) -> CGRect {
        let page = heldFrame(in: viewport, paired: paired, rightToLeft: rightToLeft)
        let held = shutFrame(shaped(page, like: source, paired: paired, rightToLeft: rightToLeft, openness: openness),
                             in: viewport, paired: paired, rightToLeft: rightToLeft, openness: openness)
        let open = HonbakoBookMotion.paperFrame(source: source, destination: held, paired: paired,
                                                rightToLeft: rightToLeft, progress: rise)
        return approach(from: open, viewport: viewport, paired: paired, rightToLeft: rightToLeft, zoom: zoom)
    }

    static func shaped(_ held: CGRect, like source: CGRect, paired: Bool, rightToLeft: Bool,
                       openness: CGFloat) -> CGRect {
        let shut = 1 - coverShapeRelease(openness: openness)
        guard shut > 0, source.width > 1, source.height > 1, held.height > 1 else { return held }
        let leaf = HonbakoBookMotion.stationaryLeaf(in: held, paired: paired, rightToLeft: rightToLeft)
        let cover = source.width / source.height
        let width = leaf.width + (held.height * cover - leaf.width) * shut
        let binding = paired ? held.midX : HonbakoBookMotion.bindingX(in: held, rightToLeft: rightToLeft)
        let total = paired ? width * 2 : width
        let x = binding - (paired ? width : rightToLeft ? width : 0)
        return CGRect(x: x, y: held.minY, width: total, height: held.height)
    }

    static func coverShapeRelease(openness: CGFloat) -> CGFloat {
        let value = min(1, max(0, (openness - 0.5) / 0.5))
        return value * value * (3 - 2 * value)
    }

    static func shutFrame(_ held: CGRect, in viewport: CGRect, paired: Bool, rightToLeft: Bool,
                          openness: CGFloat) -> CGRect {
        let shut = 1 - min(1, max(0, openness))
        guard shut > 0 else { return held }
        let leaf = HonbakoBookMotion.stationaryLeaf(in: held, paired: paired, rightToLeft: rightToLeft)
        return held.offsetBy(dx: (viewport.midX - leaf.midX) * shut, dy: (viewport.midY - leaf.midY) * shut)
    }

    func paperFrame(source: CGRect, viewport: CGRect, paired: Bool, rightToLeft: Bool, pose: Pose) -> CGRect {
        let real = Self.paperFrame(source: source, viewport: viewport, paired: paired, rightToLeft: rightToLeft,
                                   rise: pose.rise, zoom: 0, openness: pose.openness)
        guard let guess, pose.known < 1, guess.paired != paired || guess.rightToLeft != rightToLeft else {
            return Self.approach(from: real, viewport: viewport, paired: paired, rightToLeft: rightToLeft, zoom: pose.zoom)
        }
        let guessed = Self.paperFrame(source: source, viewport: viewport, paired: guess.paired,
                                      rightToLeft: guess.rightToLeft, rise: pose.rise, zoom: 0, openness: pose.openness)
        let from = HonbakoBookMotion.stationaryLeaf(in: guessed, paired: guess.paired, rightToLeft: guess.rightToLeft)
        let to = HonbakoBookMotion.stationaryLeaf(in: real, paired: paired, rightToLeft: rightToLeft)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * pose.known }
        let height = mix(from.height, to.height)
        let width = height * to.width / max(1, to.height)
        let leaf = CGRect(x: mix(from.midX, to.midX) - width / 2, y: mix(from.midY, to.midY) - height / 2,
                          width: width, height: height)
        let open = paired ? CGRect(x: rightToLeft ? leaf.minX : leaf.minX - leaf.width, y: leaf.minY,
                                   width: leaf.width * 2, height: leaf.height) : leaf
        return Self.approach(from: open, viewport: viewport, paired: paired, rightToLeft: rightToLeft, zoom: pose.zoom)
    }

    static func approach(from open: CGRect, viewport: CGRect, paired: Bool, rightToLeft: Bool, zoom: CGFloat) -> CGRect {
        let zoom = min(1, max(0, zoom))
        guard zoom > 0 else { return open }
        guard zoom < 1 else { return viewport }
        let width = HonbakoBookMotion.pointsPerUnit(sourceHeight: open.width, destinationHeight: viewport.width, progress: zoom)
        let height = HonbakoBookMotion.pointsPerUnit(sourceHeight: open.height, destinationHeight: viewport.height, progress: zoom)
        func binding(_ frame: CGRect) -> CGFloat {
            paired ? frame.midX : HonbakoBookMotion.bindingX(in: frame, rightToLeft: rightToLeft)
        }
        let x = binding(open) + (binding(viewport) - binding(open)) * zoom
        let y = open.midY + (viewport.midY - open.midY) * zoom
        return CGRect(x: x - (paired ? width / 2 : rightToLeft ? width : 0), y: y - height / 2, width: width, height: height)
    }
}

#if DEBUG
enum HonbakoBookOpeningDebug {
    static var loadDelay: Double? {
        let value = UserDefaults.standard.double(forKey: "HonbakoDebugOpeningDelay")
        return value > 0 ? value : nil
    }
    static var pageListDelay: Double? {
        let value = UserDefaults.standard.double(forKey: "HonbakoDebugPageListDelay")
        return value > 0 ? value : nil
    }
    static var pageImageDelay: Double? {
        let value = UserDefaults.standard.double(forKey: "HonbakoDebugPageImageDelay")
        return value > 0 ? value : nil
    }
    static var logsFrames: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugOpeningFrames") }
    static var fresh: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugOpeningFresh") }
    static var rehearsed: Double? {
        Double(UserDefaults.standard.string(forKey: "HonbakoDebugOpeningRehearse") ?? "")
    }
    static var remote: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugOpeningRemote") }
    static var misguess: String? { UserDefaults.standard.string(forKey: "HonbakoDebugOpeningMisguess") }
    static var withholdsPrint: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugOpeningNoPrint") }
    static var busy: Double? {
        let value = UserDefaults.standard.double(forKey: "HonbakoDebugOpeningBusy")
        return value > 0 ? value : nil
    }
    static var pageCount: Int? {
        let value = UserDefaults.standard.integer(forKey: "HonbakoDebugOpeningPages")
        return value > 0 ? value : nil
    }
}
#endif
