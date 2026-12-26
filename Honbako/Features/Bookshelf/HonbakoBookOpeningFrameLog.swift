#if DEBUG
import OSLog
import QuartzCore
import UIKit

@MainActor
final class HonbakoBookOpeningFrameLog: NSObject {
    static let shared = HonbakoBookOpeningFrameLog()
    private var link: CADisplayLink?
    private var began: CFTimeInterval = 0
    private var previous: CFTimeInterval = 0
    private var intervals: [(at: Double, length: Double)] = []
    private var marks: [(at: Double, name: String, took: Double)] = []
    private var poses: [(at: Double, pose: String)] = []
    private var blankFrames = 0
    private var blankNames = Set<String>()
    private weak var stage: HonbakoBookRiffleStageView?
    private var glass: [(at: Double, read: Double, missed: Int, glass: HonbakoBookRiffleStageView.DebugGlass)] = []
    struct Cheap { var timestamp: CFTimeInterval; var target: CFTimeInterval; var read: CFTimeInterval
        var x: CGFloat; var y: CGFloat; var height: CGFloat }
    private var cheap: [Cheap] = []
    private var ticks = 0
    private static var cheapMode: Bool { UserDefaults.standard.bool(forKey: "HonbakoDebugOpeningCheap") }
    private static var stride: Int { max(1, UserDefaults.standard.integer(forKey: "HonbakoDebugOpeningStride")) }
    private var cheapOn = false, everyNth = 1
    private weak var reader: UIView?
    private var landed: CFTimeInterval?
    private var after: [String] = []
    private var lastAfter = ""
    private var lines: [String] = []
    private var interval: OSSignpostIntervalState?

    func begin() {
        guard HonbakoBookOpeningDebug.logsFrames else { return }
        if landed != nil { flush() }
        link?.invalidate()
        intervals = []; marks = []; poses = []; blankFrames = 0; blankNames = []
        glass = []; after = []; lastAfter = ""; stage = nil; reader = nil; landed = nil
        cheapOn = Self.cheapMode; everyNth = Self.stride; ticks = 0
        cheap = []; cheap.reserveCapacity(cheapOn ? 600 : 0)
        began = CACurrentMediaTime()
        previous = 0
        interval = HonbakoMotionSignpost.begin("BookOpeningGlass")
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let missedNow = previous > 0 ? max(0, Int(((link.timestamp - previous) / max(0.001, link.duration)).rounded()) - 1) : 0
        if let landed {
            watchReader(at: link.timestamp - began)
            if link.timestamp - landed > 1.6 { flush() }
            return
        }
        if previous > 0 { intervals.append((link.timestamp - began, link.timestamp - previous)) }
        previous = link.timestamp
        if missedNow > 0 { HonbakoMotionSignpost.event("BookOpeningMissedVsync") }
        ticks += 1
        guard let stage, stage.window != nil, ticks % everyNth == 0 else { return }
        if cheapOn {
            let book = stage.debugPresentedBook
            cheap.append(Cheap(timestamp: link.timestamp, target: link.targetTimestamp, read: CACurrentMediaTime(),
                               x: book.x, y: book.y, height: book.height))
        } else {
            glass.append((link.timestamp - began, CACurrentMediaTime() - began, missedNow, stage.debugGlass))
        }
    }

    func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        #if DEBUG
        ReaderSpreadDebugLog.note("OPENING " + name)
        #endif
        guard link != nil else { return try work() }
        let start = CACurrentMediaTime()
        defer { marks.append((start - began, name, CACurrentMediaTime() - start)) }
        return try work()
    }

    func mark(_ name: String) {
        #if DEBUG
        ReaderSpreadDebugLog.note("OPENING " + name)
        #endif
        guard link != nil else { return }
        if landed != nil { after.append(String(format: "%.3f %@", CACurrentMediaTime() - began, name)); return }
        marks.append((CACurrentMediaTime() - began, name, 0))
    }

    func drew(_ stage: HonbakoBookRiffleStageView, pose: String) {
        guard link != nil else { return }
        if self.stage !== stage {
            marks.append((CACurrentMediaTime() - began, self.stage == nil ? "watching the book" : "watching another book", 0))
            self.stage = stage
        }
        poses.append((CACurrentMediaTime() - began, pose))
        let blank = stage.blankFaces
        if !blank.isEmpty { blankFrames += 1; blankNames.formUnion(blank) }
    }

    func end(reader: UIView? = nil, paperFrame: CGRect? = nil, bookPages: String? = nil) {
        guard let link, landed == nil else { return }
        let frame = 1.0 / 60
        let longest = intervals.map(\.length).max() ?? 0
        let over = intervals.filter { $0.length > 0.020 }
        lines = [String(format: "OPENING %d frames in %.3f s, longest %.1f ms, %d over 20 ms, %d over 34 ms, blank faces in %d frames %@",
                        intervals.count, (previous - began), longest * 1000, over.count,
                        intervals.filter { $0.length > frame * 2.05 }.count, blankFrames,
                        blankNames.sorted().joined(separator: ","))]
        lines.append("OPENING long: " + over.map { String(format: "%.3f:%.0fms", $0.at, $0.length * 1000) }.joined(separator: " "))
        lines.append("OPENING work: " + marks.map { String(format: "%.3f %@ %.0fms", $0.at, $0.name, $0.took * 1000) }
            .joined(separator: " | "))
        lines.append("OPENING pose: " + poses.map { String(format: "%.3f %@", $0.at, $0.pose) }.joined(separator: " | "))
        lines.append(contentsOf: cheapOn ? cheapSummary() : glassSummary())
        if let reader, let window = reader.window {
            let paper = paperFrame.map { NSCoder.string(for: $0.integral) } ?? "-"
            lines.append(String(format: "OPENING handoff %.3f: book's paper %@, reader %@ in %@, reader's pages %@; book's pages %@",
                                CACurrentMediaTime() - began, paper, NSCoder.string(for: reader.convert(reader.bounds, to: window).integral),
                                NSCoder.string(for: window.bounds), Self.pages(in: reader), bookPages ?? "-"))
        }
        NSLog("%@", lines[0])
        if let interval { HonbakoMotionSignpost.end("BookOpeningGlass", interval); self.interval = nil }
        self.reader = reader
        landed = link.timestamp
    }

    private func cheapSummary() -> [String] {
        guard let stage, !cheap.isEmpty else { return ["OPENING cheap: none"] }
        var rows: [String] = []
        var worst: [String: (gap: CGFloat, at: Double)] = [:]
        func note(_ key: String, _ gap: CGFloat, _ at: Double) {
            if abs(gap) > abs(worst[key]?.gap ?? 0) { worst[key] = (gap, at) }
        }
        var previous: (Cheap, (x: CGFloat, y: CGFloat, height: CGFloat)?)?
        for sample in cheap {
            let atStamp = stage.debugExpected(at: sample.timestamp)
            let atTarget = stage.debugExpected(at: sample.target)
            let atRead = stage.debugExpected(at: sample.read)
            let at = sample.timestamp - began
            func d(_ e: (x: CGFloat, y: CGFloat, height: CGFloat)?) -> String {
                guard let e else { return "-" }
                return String(format: "%+.1f/%+.1f", sample.x - e.x, sample.height - e.height)
            }
            if let e = atStamp { note("off timestamp x", sample.x - e.x, at); note("off timestamp h", sample.height - e.height, at) }
            if let e = atTarget { note("off target x", sample.x - e.x, at) }
            if let e = atRead { note("off read x", sample.x - e.x, at); note("off read h", sample.height - e.height, at) }
            if let (p, pe) = previous {
                let dt = max(0.001, sample.timestamp - p.timestamp)
                let frames = dt * 60
                if let pe, let e = atStamp {
                    note("excess step x", ((sample.x - p.x) - (e.x - pe.x)), at)
                    note("excess step h", ((sample.height - p.height) - (e.height - pe.height)), at)
                }
                _ = frames
            }
            previous = (sample, atStamp)
            rows.append(String(format: "%.3f/%.3f x%.1f h%.1f stamp %@ target %@ read %@", at, sample.read - began,
                               sample.x, sample.height, d(atStamp), d(atTarget), d(atRead)))
        }
        let worstLine = worst.sorted { $0.key < $1.key }
            .map { String(format: "%@ %+.1f at %.3f", $0.key, $0.value.gap, $0.value.at) }.joined(separator: ", ")
        return [String(format: "OPENING cheap: %d samples every %d vsync(s); worst %@", cheap.count, everyNth, worstLine),
                "OPENING cheap each: " + rows.joined(separator: " | ")]
    }

    private func glassSummary() -> [String] {
        guard !glass.isEmpty else { return ["OPENING glass: none"] }
        var jumps: [String] = [], covers: [String] = []
        var lastCover = ""
        let missed = glass.filter { $0.missed > 0 }
        for (i, sample) in glass.enumerated() {
            if sample.glass.coverState != lastCover { covers.append(String(format: "%.3f %@", sample.at, sample.glass.coverState))
                lastCover = sample.glass.coverState }
            guard i >= 2 else { continue }
            let a = glass[i - 2], b = glass[i - 1]
            let early = max(0.004, b.read - a.read), late = max(0.004, sample.read - b.read)
            func jumped(_ name: String, _ before: CGFloat, _ now: CGFloat, floor: CGFloat) {
                let was = before / early * (1.0 / 60), rate = now / late * (1.0 / 60)
                if abs(now) > floor, abs(rate) > 2.5 * abs(was) + floor * 0.5, abs(now) < 300 {
                    jumps.append(String(format: "%.3f %@ %+.1f in %.0f ms after %+.1f in %.0f ms (missed %d)", sample.at, name, now,
                                        late * 1000, before, early * 1000, sample.missed))
                }
            }
            let g = sample.glass, p = b.glass, q = a.glass
            jumped("height", p.height - q.height, g.height - p.height, floor: 8)
            jumped("x", p.x - q.x, g.x - p.x, floor: 8)
            jumped("y", p.y - q.y, g.y - p.y, floor: 8)
            jumped("cover", p.cover - q.cover, g.cover - p.cover, floor: 6)
            if g.leafShown, p.leafShown { jumped("leaf", p.leaf - q.leaf, g.leaf - p.leaf, floor: 10) }
            jumped("pitch", p.pitch - q.pitch, g.pitch - p.pitch, floor: 3)
            if g.leafShown != p.leafShown {
                covers.append(String(format: "%.3f first leaf %@ at %.1f", sample.at, g.leafShown ? "shown" : "hidden", g.leaf))
            }
        }
        let samples = glass.map { s in
            String(format: "%.3f/%.3f%@ x%.0f y%.0f h%.0f p%.1f c%.1f l%.1f%@ a%.2f %@", s.at, s.read, s.missed > 0 ? "!\(s.missed)" : "",
                   s.glass.x, s.glass.y, s.glass.height, s.glass.pitch, s.glass.cover, s.glass.leaf, s.glass.leafShown ? "" : "(h)", s.glass.alpha,
                   s.glass.coverShown ? "art" : "NOART")
        }
        return [String(format: "OPENING glass: %d vsyncs sampled, %d with missed vsyncs (%d missed), %d jumps", glass.count,
                       missed.count, missed.reduce(0) { $0 + $1.missed }, jumps.count),
                "OPENING jumps: " + jumps.joined(separator: " | "),
                "OPENING cover and leaf: " + covers.joined(separator: " | "),
                "OPENING glass each: " + samples.joined(separator: " | ")]
    }

    private func watchReader(at time: Double) {
        guard let reader else { return }
        var bars = "-"
        var responder: UIResponder? = reader
        while let next = responder, !(next is UIViewController) { responder = next.next }
        if let nav = (responder as? UIViewController)?.navigationController {
            bars = String(format: "nav %@%.2f toolbar %@%.2f", nav.isNavigationBarHidden ? "hidden " : "",
                          nav.navigationBar.alpha, nav.isToolbarHidden ? "hidden " : "", nav.toolbar.alpha)
        }
        let state = bars + " pages " + Self.pages(in: reader)
        if state != lastAfter {
            after.append(String(format: "%.3f %@", time, state))
            lastAfter = state
        }
    }

    static func pages(in view: UIView) -> String {
        guard let window = view.window else { return "-" }
        var found: [CGRect] = []
        func walk(_ v: UIView) {
            guard !v.isHidden, v.alpha > 0.01 else { return }
            if let image = v as? UIImageView, image.image != nil, v.bounds.width > 80, v.bounds.height > 80 {
                let r = v.convert(v.bounds, to: window).intersection(window.bounds)
                if !r.isNull, r.width > 40 { found.append(r.integral) }
            }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found.map { NSCoder.string(for: $0) }.joined(separator: " ")
    }

    private func flush() {
        link?.invalidate()
        link = nil
        lines.append("OPENING after: " + after.joined(separator: " | "))
        landed = nil
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("honbako-opening-frames.txt")
        let text = lines.joined(separator: "\n") + "\n"
        lines = []
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data(text.utf8))
            try? handle.close()
        } else {
            try? Data(text.utf8).write(to: file)
        }
    }
}
#endif
