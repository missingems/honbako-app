@testable import Honbako
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoKeyMovesTests {
    @MainActor
    private final class PagerRig {
        let window: UIWindow
        let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        let pages: [UIViewController]
        let slide: HonbakoPageSlide

        init(count: Int, slide: HonbakoPageSlide? = nil) throws {
            self.slide = slide ?? HonbakoPageSlide()
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
            pages = (0..<count).map { index in
                let page = UIViewController()
                page.view.backgroundColor = UIColor(hue: CGFloat(index) / CGFloat(count), saturation: 1, brightness: 1, alpha: 1)
                return page
            }
            window.rootViewController = pager
            window.isHidden = false
            pager.setViewControllers([pages[0]], direction: .forward, animated: false)
            window.layoutIfNeeded()
        }

        var scroll: UIScrollView { pager.view.subviews.compactMap { $0 as? UIScrollView }.first! }
        var offset: CGFloat { (scroll.layer.presentation()?.position.x ?? scroll.layer.position.x) - scroll.layer.position.x }
        var prints: Int { pager.view.subviews.filter { !($0 is UIScrollView) }.flatMap(\.subviews).count }

        func rest() async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(3))
            while slide.isMoving, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        }

        func close() {
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    @Test("Presses quicker than a slide run on as one strip: it never cuts, never goes back, and rests on the last page")
    func pressesRunOn() async throws {
        let rig = try PagerRig(count: 7)
        defer { rig.close() }
        let width = rig.pager.view.bounds.width, scroll = rig.scroll
        var arrivals = 0
        var travelled: [CGFloat] = []
        for turn in 1...6 {
            let before = CGFloat(turn - 1) * width - rig.offset, start = CACurrentMediaTime()
            rig.slide.turn(rig.pager, to: rig.pages[turn], direction: .forward) { arrivals += 1 }
            #expect(rig.pager.viewControllers?.first === rig.pages[turn], "The pager holds the page at once")
            CATransaction.flush()
            let moved = CGFloat(turn) * width - rig.offset - before, took = CACurrentMediaTime() - start
            #expect(moved > -1 && moved < width * (0.1 + took * 20), "The press moved the strip \(moved) pt in \(took) s")
            let next = ContinuousClock.now.advanced(by: .milliseconds(100))
            while ContinuousClock.now < next {
                try await Task.sleep(for: .milliseconds(8))
                travelled.append(CGFloat(turn) * width - rig.offset)
            }
        }
        #expect(rig.prints >= 2, "Pages on their way out are still beside the page")
        try await rig.rest()
        #expect(arrivals == 1, "Only the last page comes to rest")
        #expect(rig.scroll === scroll, "The pager was never thrown away")
        #expect(rig.pager.viewControllers?.first === rig.pages[6])
        #expect(rig.offset == 0)
        #expect(rig.prints == 0)
        #expect(zip(travelled, travelled.dropFirst()).allSatisfy { $1 >= $0 - 1 }, "The strip went back")
    }

    @Test("A press back while a page slides in brings the last one back, without a print over it")
    func turningBack() async throws {
        let rig = try PagerRig(count: 3)
        defer { rig.close() }
        rig.slide.turn(rig.pager, to: rig.pages[1], direction: .forward) {}
        try await Task.sleep(for: .milliseconds(120))
        var arrived = false
        rig.slide.turn(rig.pager, to: rig.pages[0], direction: .reverse) { arrived = true }
        #expect(rig.prints == 1, "The page turned away from; the one shown is itself")
        try await rig.rest()
        #expect(arrived)
        #expect(rig.pager.viewControllers?.first === rig.pages[0])
        #expect(rig.prints == 0 && rig.offset == 0)
    }

    @Test("A slide that is stopped leaves the page in its place and says nothing")
    func stopping() async throws {
        let rig = try PagerRig(count: 2)
        defer { rig.close() }
        var arrived = false
        rig.slide.turn(rig.pager, to: rig.pages[1], direction: .forward) { arrived = true }
        try await Task.sleep(for: .milliseconds(100))
        rig.slide.stop()
        #expect(!rig.slide.isMoving && rig.prints == 0)
        #expect(rig.scroll.layer.animationKeys()?.contains { $0.hasPrefix("honbako.slide") } != true)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!arrived)
    }

    private func withTapZones(_ zones: String, _ body: () -> Void) {
        let key = "Reader.tapZones", saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set(zones, forKey: key)
        body()
        UserDefaults.standard.set(saved, forKey: key)
    }

    @Test("Where taps turn pages the very first turn has its print waiting, in a new pager too")
    func printsForTheFirstTurn() async throws {
        let rig = try PagerRig(count: 2)
        defer { rig.close() }
        withTapZones("left-right") { rig.slide.pageRests(in: rig.pager) }
        try await Task.sleep(for: .milliseconds(800))
        rig.slide.turn(rig.pager, to: rig.pages[1], direction: .forward) {}
        #expect(rig.slide.debugPrintsReady == 1)
        try await rig.rest()
        let next = try PagerRig(count: 2, slide: rig.slide)
        defer { next.close() }
        next.slide.pageRests(in: next.pager)
        try await Task.sleep(for: .milliseconds(800))
        next.slide.turn(next.pager, to: next.pages[1], direction: .forward) {}
        #expect(next.slide.debugPrintsReady == 2)
        #expect(rig.prints == 0 && next.prints == 1)
        try await next.rest()
        #expect(next.prints == 0 && next.offset == 0)
    }

    @Test("The page a turn leaves is printed while it rests, and a page that has changed since is printed anew")
    func printsAhead() async throws {
        let rig = try PagerRig(count: 5)
        defer { rig.close() }
        func rested() async throws {
            try await rig.rest()
            try await Task.sleep(for: .milliseconds(800))
        }
        withTapZones("disabled") { rig.slide.pageRests(in: rig.pager) }
        try await rested()
        rig.slide.turn(rig.pager, to: rig.pages[1], direction: .forward) {}
        #expect(rig.slide.debugPrintsReady == 0)
        try await rested()
        rig.slide.turn(rig.pager, to: rig.pages[2], direction: .forward) {}
        #expect(rig.slide.debugPrintsReady == 1)
        let print = try #require(rig.pager.view.subviews.filter { !($0 is UIScrollView) }.flatMap(\.subviews).first as? UIImageView)
        #expect(print.image?.size == rig.pager.view.bounds.size)
        try await rested()
        rig.pages[2].view.backgroundColor = .black
        rig.slide.turn(rig.pager, to: rig.pages[3], direction: .forward) {}
        #expect(rig.slide.debugPrintsReady == 1, "The print made ahead shows the page as it was")
        try await rested()
        rig.slide.stop()
        rig.pager.setViewControllers([rig.pages[0]], direction: .reverse, animated: false)
        rig.slide.pageRests(in: rig.pager)
        try await rested()
        rig.slide.turn(rig.pager, to: rig.pages[1], direction: .forward) {}
        #expect(rig.slide.debugPrintsReady == 2)
        try await rig.rest()
        #expect(rig.prints == 0 && rig.offset == 0)
    }

    @MainActor
    private final class ScrollRig {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        let window: UIWindow
        var rests = 0
        private(set) lazy var steps = HonbakoStepScroll { [scroll] in 0...max(0, scroll.contentSize.height - 600) } rested: { [weak self] in self?.rests += 1 }

        init() throws {
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.addSubview(scroll)
            window.isHidden = false
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.contentSize = CGSize(width: 400, height: 6000)
        }

        func rest() async throws {
            let deadline = ContinuousClock.now.advanced(by: .seconds(4))
            while rests == 0, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        }
    }

    @Test("Presses while the page still scrolls add up, and it never stops between them")
    func stepsAddUp() async throws {
        let rig = try ScrollRig()
        defer { rig.window.isHidden = true }
        var places: [CGFloat] = []
        for _ in 0..<5 {
            rig.steps.add(400, in: rig.scroll)
            for _ in 0..<10 {
                try await Task.sleep(for: .milliseconds(10))
                places.append(rig.scroll.contentOffset.y)
            }
        }
        try await rig.rest()
        #expect(rig.scroll.contentOffset.y == 2000)
        #expect(rig.rests == 1)
        #expect(zip(places, places.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(stride(from: 10, to: places.count, by: 10).allSatisfy { places[$0] > places[$0 - 10] + 20 })
    }

    @Test("A step ends at the end of the pages, turns round on a press back, and is not lost when a page above grows")
    func stepsKeepTheirWay() async throws {
        let rig = try ScrollRig()
        defer { rig.window.isHidden = true }
        rig.scroll.contentOffset.y = 5300
        rig.steps.add(400, in: rig.scroll)
        try await rig.rest()
        #expect(rig.scroll.contentOffset.y == 5400)

        rig.rests = 0
        rig.steps.add(-400, in: rig.scroll)
        try await Task.sleep(for: .milliseconds(80))
        rig.steps.add(400, in: rig.scroll)
        try await rig.rest()
        #expect(abs(rig.scroll.contentOffset.y - 5400) <= 0.5)

        rig.rests = 0
        rig.scroll.contentOffset.y = 1000
        rig.steps.add(400, in: rig.scroll)
        try await Task.sleep(for: .milliseconds(80))
        rig.scroll.contentSize.height += 250
        rig.scroll.contentOffset.y += 250
        try await rig.rest()
        #expect(abs(rig.scroll.contentOffset.y - 1650) <= 0.5)
    }

    @Test("Stopped, the page stays where it is")
    func stepsStop() async throws {
        let rig = try ScrollRig()
        defer { rig.window.isHidden = true }
        rig.steps.add(400, in: rig.scroll)
        try await Task.sleep(for: .milliseconds(100))
        rig.steps.stop()
        let place = rig.scroll.contentOffset.y
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.scroll.contentOffset.y == place)
        #expect(rig.rests == 0 && rig.steps.owed == 0)
    }
}
