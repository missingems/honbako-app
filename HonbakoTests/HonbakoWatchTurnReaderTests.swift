@testable import Honbako
import HonbakoKit
import SwiftUI
import Testing
import UIKit
import WatchConnectivity

@MainActor
@Suite("Watch: a finger on the page", .serialized)
struct HonbakoWatchTurnReaderTests {
    private final class Book: UIViewController, HonbakoWatchReader, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        let spreads: [UIViewController]
        let pages: HonbakoPageCurlViewController
        let mode: ReadingMode
        var curls = true
        var asked: [Bool] = []
        var advanced = 0
        var ends: [Bool] = []

        init(_ mode: ReadingMode) {
            self.mode = mode
            spreads = [UIColor.white, .systemGray5, .systemGray4].map { colour in
                ReaderBookSpreadViewController(leaves: (0..<2).map { _ in
                    let leaf = UIViewController()
                    leaf.view.backgroundColor = colour
                    return leaf
                })
            }
            pages = HonbakoPageCurlViewController(readingMode: mode)
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidLoad() {
            super.viewDidLoad()
            addChild(pages)
            pages.view.frame = view.bounds
            view.addSubview(pages.view)
            pages.didMove(toParent: self)
            pages.dataSource = self
            pages.delegate = self
            pages.setViewControllers([spreads[1]], direction: .forward, animated: false)
        }

        private func neighbour(of page: UIViewController, after: Bool) -> UIViewController? {
            guard let index = spreads.firstIndex(where: { $0 === page }) else { return nil }
            let other = index + (after == (mode != .rtl) ? 1 : -1)
            return spreads.indices.contains(other) ? spreads[other] : nil
        }

        func pageViewController(_: UIPageViewController, viewControllerBefore page: UIViewController) -> UIViewController? {
            neighbour(of: page, after: false)
        }

        func pageViewController(_: UIPageViewController, viewControllerAfter page: UIViewController) -> UIViewController? {
            neighbour(of: page, after: true)
        }

        func pageViewController(_: UIPageViewController, didFinishAnimating _: Bool,
                                previousViewControllers _: [UIViewController], transitionCompleted completed: Bool) {
            ends.append(completed)
        }

        var shown: Int? { spreads.firstIndex { $0 === pages.viewControllers?.first } }
        var honbakoPagesForWatch: HonbakoPageCurlViewController? { curls && pages.takesRemoteHand ? pages : nil }
        var honbakoWatchPlace: HonbakoWatchPlace { .init() }
        func honbakoWatchTurn(left: Bool) { asked.append(left) }
        func honbakoWatchAdvance() { advanced += 1 }
    }

    @MainActor
    private final class Finger {
        let turns: HonbakoWatchTurns
        private var drag: UInt32 = 0, order: UInt32 = 0

        init(_ turns: HonbakoWatchTurns? = nil) { self.turns = turns ?? HonbakoWatchTurns() }

        func say(_ kind: HonbakoWatchMessage.Kind, _ travel: Double = 0, speed: Double = 0) {
            order += 1
            if kind == .began || kind.isPress { drag += 1 }
            turns.take(.init(kind: kind, drag: drag, order: order, travel: travel, speed: speed), at: CACurrentMediaTime())
        }

        func move(from: Double = 0, to travel: Double, over duration: Double) async throws {
            let steps = max(1, Int(duration * 30))
            for step in 1...steps {
                say(.moved, from + (travel - from) * Double(step) / Double(steps), speed: (travel - from) / duration)
                try await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func open(_ mode: ReadingMode, ready: Bool = true) async throws -> (Book, Finger, UIWindow) {
        let book = Book(mode), finger = Finger()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 900, height: 650))
        window.rootViewController = book
        window.isHidden = false
        window.layoutIfNeeded()
        finger.turns.shows(book)
        if ready { try await Task.sleep(for: .milliseconds(900)) }
        return (book, finger, window)
    }

    private func close(_ book: Book, _ finger: Finger, _ window: UIWindow) {
        finger.turns.left(book)
        window.isHidden = true
        window.rootViewController = nil
    }

    private func settled(_ book: Book) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !book.pages.isAtRest, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(book.pages.isAtRest)
    }

    @Test("A page dragged over turns the way the finger went, in both reading directions, prepared or not",
          arguments: [ReadingMode.ltr, .rtl], [true, false])
    func turns(mode: ReadingMode, ready: Bool) async throws {
        for side in [-1.0, 1.0] {
            let (book, finger, window) = try await open(mode, ready: ready)
            defer { close(book, finger, window) }
            finger.say(.began, 0, speed: side)
            try await finger.move(to: 0.7 * side, over: 0.4)
            #expect(book.pages.isFollowingFinger)
            finger.say(.ended, 0.7 * side, speed: side)
            try await settled(book)
            let next = (side < 0) == (mode == .ltr)
            #expect(book.shown == (next ? 2 : 0))
            #expect(book.ends == [true])
            #expect(book.asked.isEmpty)
        }
    }

    @Test("The paper follows the finger both ways, and falls back when let go going back")
    func followsAndFallsBack() async throws {
        let (book, finger, window) = try await open(.rtl)
        defer { close(book, finger, window) }
        func progress() throws -> CGFloat {
            try #require(book.pages.view.subviews.flatMap(\.subviews).compactMap { $0 as? HonbakoPageCurlView }.first).lastProgress
        }
        finger.say(.began, 0, speed: 1)
        try await finger.move(to: 0.5, over: 0.3)
        try await Task.sleep(for: .milliseconds(120))
        let far = try progress()
        #expect(far > 0.3 && far < 0.7)
        try await finger.move(from: 0.5, to: 0.15, over: 0.3)
        try await Task.sleep(for: .milliseconds(120))
        #expect(try progress() < far - 0.15)
        try await finger.move(from: 0.15, to: 0.1, over: 0.1)
        finger.say(.ended, 0.1, speed: -1)
        try await settled(book)
        #expect(book.shown == 1)
        #expect(book.ends == [false])
    }

    @Test("A page held still stays held while the watch is heard, and falls back when it is not")
    func heldThenLost() async throws {
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        finger.say(.began, 0, speed: -1)
        try await finger.move(to: -0.6, over: 0.3)
        for _ in 0..<15 {
            finger.say(.moved, -0.6)
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(book.pages.isFollowingFinger)
        #expect(book.ends.isEmpty)
        try await Task.sleep(for: .seconds(HonbakoWatchFollower.silence + 0.1))
        try await settled(book)
        #expect(book.shown == 1)
        #expect(book.ends == [false])
        finger.say(.ended, -1, speed: -3)
        #expect(book.pages.isAtRest)
        finger.say(.began, 0, speed: -1)
        try await finger.move(to: -0.7, over: 0.3)
        finger.say(.ended, -0.7, speed: -1)
        try await settled(book)
        #expect(book.shown == 2)
    }

    @Test("A watch lost before the paper is ready turns nothing")
    func lostBeforeLift() async throws {
        let (book, finger, window) = try await open(.ltr, ready: false)
        defer { close(book, finger, window) }
        finger.say(.began, 0, speed: -1)
        finger.say(.cancelled)
        try await settled(book)
        #expect(book.shown == 1)
    }

    @Test("At the last page the finger holds nothing, and one drag never holds the page of another")
    func edges() async throws {
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        book.pages.setViewControllers([book.spreads[2]], direction: .forward, animated: false)
        finger.say(.began, 0, speed: -1)
        try await finger.move(to: -0.7, over: 0.2)
        #expect(book.pages.isAtRest)
        finger.say(.ended, -0.7, speed: -1)
        #expect(book.shown == 2 && book.asked.isEmpty)
        let other = HonbakoWatchHand(), first = HonbakoWatchHand()
        first.begin(speed: 1)
        book.pages.follow(remote: first)
        #expect(!book.pages.takesRemoteHand)
        other.begin(speed: 1)
        book.pages.follow(remote: other)
        other.cancel()
        book.pages.follow(remote: other)
        #expect(!book.pages.takesRemoteHand)
        first.cancel()
        book.pages.follow(remote: first)
        try await settled(book)
        #expect(book.pages.takesRemoteHand && book.shown == 2)
    }

    @Test("Pages that slide turn by command once the finger lets go, and only when it went far enough")
    func slidingPages() async throws {
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        book.curls = false
        for (travel, speed, asked) in [(-0.5, 0.0, [false]), (0.5, 0.0, [true]), (-0.005, 0.0, []), (-0.3, 1.5, [])] {
            book.asked = []
            finger.say(.began, 0, speed: travel < 0 ? -1 : 1)
            finger.say(.moved, travel)
            finger.say(.ended, travel, speed: speed)
            #expect(book.asked == asked)
        }
        finger.say(.next)
        #expect(book.advanced == 1)
        book.asked = []
        finger.say(.left)
        finger.say(.right)
        #expect(book.asked == [true, false])
        #expect(book.pages.isAtRest)
    }

    @Test("Pages that slide turn as the hand passes the mark, once, though it goes back and never lets go", arguments: [-1.0, 1.0])
    func slidingMark(side: Double) async throws {
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        book.curls = false
        finger.say(.began, 0, speed: side)
        try await finger.move(to: 0.2 * side, over: 0.2)
        #expect(book.asked.isEmpty)
        try await finger.move(from: 0.2 * side, to: 0.7 * side, over: 0.3)
        #expect(book.asked == [side > 0])
        try await finger.move(from: 0.7 * side, to: -0.4 * side, over: 0.4)
        finger.say(.ended, -0.4 * side, speed: -side)
        #expect(book.asked == [side > 0])
        finger.say(.began, 0, speed: side)
        try await finger.move(to: 0.5 * side, over: 0.2)
        try await Task.sleep(for: .milliseconds(100))
        #expect(book.asked == [side > 0, side > 0])
        finger.say(.cancelled)
    }

    @Test("A text book turns with the finger too: open pages curl, upright ones slide, long ones scroll",
          arguments: [("paged", CGSize(width: 1000, height: 700)), ("paged", CGSize(width: 400, height: 800)), ("scroll", CGSize(width: 400, height: 800))])
    func textBook(style: String, size: CGSize) async throws {
        let turns = HonbakoWatchTurns.shared, line = Line(), kept = UserDefaults.standard.object(forKey: HonbakoWatchTurns.setting)
        UserDefaults.standard.set(true, forKey: HonbakoWatchTurns.setting)
        turns.link.use(line)
        let defaults = UserDefaults.standard, original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(original.merging(["Reader.textReaderStyle": style, "Reader.pagedPageLayout": "auto",
                                                     "Reader.animatePageTransitions": true]) { $1 }, forName: UserDefaults.argumentDomain)
        defer {
            defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain)
            defaults.set(kept, forKey: HonbakoWatchTurns.setting)
            turns.link.use(WCSession.isSupported() ? WCSession.default : nil)
        }
        let words = String(repeating: "A paragraph from the novel, long enough to fill more than one line of it.\n\n", count: 200)
        let (reader, close) = try await openBook(.rightToLeft, size) { manga, chapter in
            [.init(sourceId: manga.sourceKey, chapterId: chapter.key, text: words)]
        }
        defer {
            turns.left(reader)
            close()
        }
        #expect(style == "paged" ? reader.reader is ReaderPagedTextViewController : reader.reader is ReaderTextViewController)
        try await Task.sleep(for: .milliseconds(1200))
        #expect((reader.honbakoPagesForWatch != nil) == (size.width > size.height))

        #expect(reader.totalPages > 5)
        try await wait { line.told.last == .init(page: reader.pageInFocus, pages: reader.totalPages) }
        #expect(!line.told.contains { $0.isOpen && $0.page < 1 })

        let scroll = style == "scroll" ? try #require(reader.reader?.view.subviews.compactMap { $0 as? UIScrollView }.first) : nil
        func place() -> Int { scroll.map { Int($0.contentOffset.y.rounded()) } ?? reader.pageInFocus }
        let link = turns.link, start = place(), step = scroll.map { Int($0.bounds.height) } ?? 2
        var order: UInt32 = 0
        func drag(_ side: Double, _ number: UInt32) async throws {
            func say(_ kind: HonbakoWatchMessage.Kind, _ travel: Double) {
                order += 1
                link.session(.default, didReceiveMessageData: HonbakoWatchMessage(kind: kind, drag: number, order: order, travel: travel, speed: side).data)
            }
            say(.began, 0)
            for step in 1...12 {
                say(.moved, 0.7 * side * Double(step) / 12)
                try await Task.sleep(for: .milliseconds(33))
            }
            say(.ended, 0.7 * side)
            try await Task.sleep(for: .milliseconds(1400))
        }
        try await drag(-1, 1)
        let next = place()
        #expect(next > start && next <= start + step)
        try await wait { line.told.last == .init(page: reader.pageInFocus, pages: reader.totalPages) }
        try await drag(1, 2)
        #expect(place() == start)
        link.session(.default, didReceiveMessageData: HonbakoWatchMessage(kind: .next, drag: .random(in: 100...(.max)), order: 1).data)
        try await wait { place() > start }
    }

    @Test("Closing the book lets go of the page")
    func closing() async throws {
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        finger.say(.began, 0, speed: -1)
        try await finger.move(to: -0.5, over: 0.2)
        finger.turns.left(book)
        try await settled(book)
        #expect(book.shown == 1)
        #expect(!UIApplication.shared.isIdleTimerDisabled)
    }

    @Test("A press on the watch keeps the iPhone lit, out of reach too, until the watch has long been quiet or the book closes",
          arguments: [HonbakoWatchMessage.Kind.next, .left, .right])
    func staysLit(kind: HonbakoWatchMessage.Kind) async throws {
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        #expect(!UIApplication.shared.isIdleTimerDisabled)
        finger.say(kind)
        #expect(UIApplication.shared.isIdleTimerDisabled)
        finger.turns.link.lost?()
        #expect(UIApplication.shared.isIdleTimerDisabled)
        finger.turns.left(book)
        #expect(!UIApplication.shared.isIdleTimerDisabled)

        finger.turns.shows(book)
        finger.turns.litFor = .milliseconds(600)
        finger.say(kind)
        try await Task.sleep(for: .milliseconds(400))
        finger.say(kind)
        try await Task.sleep(for: .milliseconds(400))
        #expect(UIApplication.shared.isIdleTimerDisabled)
        try await wait { !UIApplication.shared.isIdleTimerDisabled }
    }

    @Test("The remote coming to the front keeps the iPhone lit before the first press, and not with the switch off", arguments: [true, false])
    func litBeforeFirstPress(isOn: Bool) async throws {
        let kept = UserDefaults.standard.object(forKey: HonbakoWatchTurns.setting)
        UserDefaults.standard.set(isOn, forKey: HonbakoWatchTurns.setting)
        defer { UserDefaults.standard.set(kept, forKey: HonbakoWatchTurns.setting) }
        let (book, finger, window) = try await open(.ltr)
        defer { close(book, finger, window) }
        finger.turns.link.reach(true)
        try await Task.sleep(for: .milliseconds(100))
        #expect(UIApplication.shared.isIdleTimerDisabled == isOn)
        finger.turns.left(book)
        #expect(!UIApplication.shared.isIdleTimerDisabled)
        finger.turns.shows(book)
        #expect(UIApplication.shared.isIdleTimerDisabled == isOn)
    }

    @Test("The comic reader itself turns the way the finger went, whether its pages curl or slide",
          arguments: [HonbakoKit.Viewer.leftToRight, .rightToLeft], [CGSize(width: 1000, height: 700), CGSize(width: 400, height: 800)])
    func realReader(viewer: HonbakoKit.Viewer, size: CGSize) async throws {
        let (reader, close) = try await openComic(viewer, size)
        let finger = Finger()
        defer {
            finger.turns.left(reader)
            close()
        }
        finger.turns.shows(reader)
        try await Task.sleep(for: .milliseconds(900))
        let curls = size.width > size.height
        #expect((reader.honbakoPagesForWatch != nil) == curls)
        let start = reader.pageInFocus
        #expect(reader.honbakoWatchPlace == .init(page: start, pages: 12, nextIsLeft: viewer == .rightToLeft))

        func drag(_ side: Double) async throws {
            finger.say(.began, 0, speed: side)
            try await finger.move(to: 0.7 * side, over: 0.4)
            finger.say(.ended, 0.7 * side, speed: side)
            try await Task.sleep(for: .milliseconds(1400))
        }
        let forward = viewer == .rightToLeft ? 1.0 : -1.0
        try await drag(forward)
        let next = reader.pageInFocus
        #expect(next > start && next <= start + 2)
        try await drag(-forward)
        #expect(reader.pageInFocus == start)
        finger.say(.next)
        try await Task.sleep(for: .milliseconds(1400))
        #expect(reader.pageInFocus == next)
        finger.say(forward < 0 ? .right : .left)
        try await Task.sleep(for: .milliseconds(1400))
        #expect(reader.pageInFocus > next)
        finger.say(forward < 0 ? .left : .right)
        try await Task.sleep(for: .milliseconds(1400))
        #expect(reader.pageInFocus == next)
    }

    private func openComic(_ viewer: HonbakoKit.Viewer, _ size: CGSize) async throws -> (ReaderViewController, () -> Void) {
        let print = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 800)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 400, height: 800))
        }
        return try await openBook(viewer, size) { manga, chapter in
            (0..<12).map { .init(sourceId: manga.sourceKey, chapterId: chapter.key, index: $0, image: print) }
        }
    }

    private func openBook(_ viewer: HonbakoKit.Viewer, _ size: CGSize,
                          pages: @escaping (HonbakoKit.Manga, HonbakoKit.Chapter) -> [ChapterPage]) async throws -> (ReaderViewController, () -> Void) {
        let chapter = HonbakoKit.Chapter(key: "finger-chapter", chapterNumber: 1, language: "en")
        var manga = HonbakoKit.Manga(sourceKey: "sumi-finger-test", key: UUID().uuidString, title: "Finger test")
        manga.chapters = [chapter]
        manga.viewer = viewer
        let given = pages(manga, chapter)
        let reader = ReaderViewController(source: nil, manga: manga, chapter: chapter, startPage: 5)
        reader.honbakoIsPreparingOpening = true
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        let container = HonbakoDirectReaderController(content: UIViewController())
        window.rootViewController = container
        window.isHidden = false
        container.view.frame = window.bounds
        let close = {
            reader.abandonOpening()
            window.isHidden = true
            window.rootViewController = nil
        }
        container.show(reader)
        window.layoutIfNeeded()
        let paged = try #require(reader.reader as? ReaderPagedViewController)
        paged.pageList.givesPages = { _ in given }
        #expect(await reader.honbakoWaitForOpening(imageWarmup: .seconds(5)))
        reader.honbakoDidOpenPreparedBook()
        return (reader, close)
    }

    private final class Line: HonbakoWatchSession {
        weak var delegate: (any WCSessionDelegate)?
        var activationState = WCSessionActivationState.notActivated
        var isWatchAppInstalled = true
        var refusals = 0
        private(set) var tries = 0
        private(set) var told: [HonbakoWatchPlace] = []

        func activate() {
            activationState = .activated
            delegate?.session(.default, activationDidCompleteWith: .activated, error: nil)
        }

        func updateApplicationContext(_ values: [String: Any]) throws {
            tries += 1
            if tries <= refusals { throw WCError(.watchAppNotInstalled) }
            told += [HonbakoWatchPlace(values: values)].compactMap { $0 }
        }
    }

    private func wait(_ seconds: Double = 5, for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
        try #require(condition())
    }

    @Test("From the opened comic, through the switch, to the watch: off, the page, the next page, off, closed",
          .enabled(if: UIDevice.current.userInterfaceIdiom == .phone, "A watch is paired with an iPhone"))
    func wholeWay() async throws {
        let turns = HonbakoWatchTurns.shared, line = Line(), kept = UserDefaults.standard.object(forKey: HonbakoWatchTurns.setting)
        UserDefaults.standard.set(false, forKey: HonbakoWatchTurns.setting)
        turns.link.use(line)
        defer {
            UserDefaults.standard.set(kept, forKey: HonbakoWatchTurns.setting)
            turns.link.use(WCSession.isSupported() ? WCSession.default : nil)
        }
        let (reader, close) = try await openComic(.rightToLeft, CGSize(width: 1000, height: 700))
        var isOpen = true
        defer { if isOpen { close() } }
        #expect(line.delegate == nil)
        try await wait { line.told == [.off] }

        let row = SettingModel(setting: ReaderSettingRows.watchTurns, source: nil)
        row.value(or: false).wrappedValue = true
        let start = reader.pageInFocus
        try await wait { line.told.last == .init(page: start, pages: 12, nextIsLeft: true) }

        let link = turns.link
        func press(_ kind: HonbakoWatchMessage.Kind, _ drag: UInt32) async -> Bool {
            let data = HonbakoWatchMessage(kind: kind, drag: drag, order: drag).data
            return await withCheckedContinuation { answer in
                link.session(.default, didReceiveMessageData: data) { answer.resume(returning: $0.first == 1) }
            }
        }
        #expect(await press(.left, 9_001), "The watch hears that it was taken")
        try await wait { reader.pageInFocus > start }
        try await wait { line.told.last == .init(page: reader.pageInFocus, pages: 12, nextIsLeft: true) }

        func asked(_ message: [String: Any]) async -> HonbakoWatchPlace? {
            await withCheckedContinuation { answer in link.answer(message) { answer.resume(returning: HonbakoWatchPlace(values: $0)) } }
        }
        #expect(await asked([HonbakoWatchPlace.question: true]) == .init(page: reader.pageInFocus, pages: 12, nextIsLeft: true))
        #expect(await asked([:]) == nil)

        row.value(or: false).wrappedValue = false
        try await wait { line.told.last == .off }
        let page = reader.pageInFocus
        #expect(await !press(.next, 9_002), "The watch hears that it wasn't")
        try await Task.sleep(for: .milliseconds(600))
        #expect(reader.pageInFocus == page, "Switched off, the watch turns nothing")

        row.value(or: false).wrappedValue = true
        try await wait { line.told.last?.isOpen == true }
        close()
        isOpen = false
        turns.left(reader)
        try await wait { line.told.last == .closed }
    }

    @Test("A finger on the back takes the opened comic's page along, holds it still, and turns it", arguments: [HonbakoKit.Viewer.leftToRight, .rightToLeft])
    func fromTheBack(viewer: HonbakoKit.Viewer) async throws {
        let kept = UserDefaults.standard.object(forKey: HonbakoBackSwipes.setting)
        UserDefaults.standard.set(true, forKey: HonbakoBackSwipes.setting)
        let (reader, close) = try await openComic(viewer, CGSize(width: 1000, height: 700))
        let turns = HonbakoWatchTurns()
        let backs = HonbakoBackSwipes(turns: turns)
        defer {
            turns.left(reader)
            close()
            UserDefaults.standard.set(kept, forKey: HonbakoBackSwipes.setting)
        }
        turns.shows(reader)
        try await Task.sleep(for: .milliseconds(900))
        let start = reader.pageInFocus
        let forward: CGFloat = viewer == .rightToLeft ? 1 : -1
        func swipe(_ finger: Int, to end: CGFloat) async throws {
            for step in 0...15 {
                backs.touch(finger, at: CGPoint(x: end * CGFloat(step) / 15, y: 0), width: 466, time: CACurrentMediaTime())
                try await Task.sleep(for: .milliseconds(16))
            }
        }
        #expect(reader.honbakoPagesForWatch != nil)
        try await swipe(1, to: 120 * forward)
        try await Task.sleep(for: .milliseconds(1200))
        #expect(reader.honbakoPagesForWatch == nil, "Still held, no other hand may take it")
        #expect(reader.pageInFocus == start)
        #expect(!turns.keepsLit, "The finger is on the iPhone itself, which stays lit as long as after any touch")
        backs.lift(1, time: CACurrentMediaTime())
        try await wait { reader.pageInFocus > start }
        try await Task.sleep(for: .milliseconds(900))
        let next = reader.pageInFocus
        try await swipe(2, to: -120 * forward)
        backs.lift(2, time: CACurrentMediaTime())
        try await wait { reader.pageInFocus == start }
        #expect(next <= start + 2)

        UserDefaults.standard.set(false, forKey: HonbakoBackSwipes.setting)
        try await Task.sleep(for: .milliseconds(900))
        try await swipe(3, to: 120 * forward)
        backs.lift(3, time: CACurrentMediaTime())
        try await Task.sleep(for: .milliseconds(900))
        #expect(reader.pageInFocus == start)
    }

    @Test("What the system refuses is tried again, and what the watch can't take waits until it can")
    func refused() async throws {
        let link = HonbakoWatchLink(), line = Line()
        link.pauses = [.milliseconds(20), .milliseconds(20)]
        link.use(line)
        line.refusals = 2
        link.open()
        link.tell(.init(page: 1, pages: 9))
        try await wait { line.told == [.init(page: 1, pages: 9)] }
        #expect(line.tries == 3)

        line.refusals = 100
        link.tell(.init(page: 2, pages: 9))
        try await wait { line.tries == 6 }
        try await Task.sleep(for: .milliseconds(200))
        #expect(line.tries == 6)
        line.refusals = 0
        link.sessionReachabilityDidChange(.default)
        link.sessionWatchStateDidChange(.default)
        try await wait { line.told.last == .init(page: 2, pages: 9) }

        line.isWatchAppInstalled = false
        link.tell(.closed)
        try await Task.sleep(for: .milliseconds(300))
        #expect(line.told.last?.page == 2, "Nothing is sent to a watch without the app")
        line.isWatchAppInstalled = true
        link.sessionWatchStateDidChange(.default)
        try await wait { line.told.last == .closed }
        #expect(line.told.count == 3)
    }

    @Test("Who puts the app on the watch can turn pages with it at once")
    func onByDefault() {
        HonbakoDefaults.register()
        #expect(UserDefaults.standard.volatileDomain(forName: UserDefaults.registrationDomain)[HonbakoWatchTurns.setting] as? Bool == true)
    }
}
