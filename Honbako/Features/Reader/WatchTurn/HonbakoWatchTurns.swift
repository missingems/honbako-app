import QuartzCore
import UIKit

@MainActor
protocol HonbakoWatchReader: UIViewController {
    var honbakoPagesForWatch: HonbakoPageCurlViewController? { get }
    var honbakoWatchPlace: HonbakoWatchPlace { get }
    func honbakoWatchTurn(left: Bool)
    func honbakoWatchAdvance()
}

@MainActor
final class HonbakoWatchTurns {
    static let shared = HonbakoWatchTurns()
    static let setting = "Reader.watchTurns"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: setting) }
    static let isOffered = UIDevice.current.userInterfaceIdiom == .phone

    let link = HonbakoWatchLink()
    private weak var reader: (any HonbakoWatchReader)?
    private var follower = HonbakoWatchFollower()
    private var clock: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var hand: HonbakoWatchHand?
    private weak var pages: HonbakoPageCurlViewController?
    static let mark = 0.3
    private var passedMark = false
    var litFor = Duration.seconds(600)
    private(set) var keepsLit = false
    private var litUntil = ContinuousClock.now
    private var dimming: Task<Void, Never>?
    private var isAway = false

    init() {
        link.received = { [weak self] message in
            guard let self, Self.isOn, reader != nil, UIApplication.shared.applicationState == .active else { return false }
            take(message, at: CACurrentMediaTime())
            return true
        }
        link.lost = { [weak self] in self?.letGo() }
        link.found = { [weak self] in self?.keepLitInReach() }
        NotificationCenter.default.addObserver(forName: .init(Self.setting), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.switched() }
        }
        for (name, away) in [(UIApplication.didEnterBackgroundNotification, true), (UIApplication.willEnterForegroundNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isAway = away
                    if away {
                        self?.letGo()
                        self?.dim()
                    } else {
                        self?.keepLitInReach()
                    }
                    self?.tell()
                }
            }
        }
    }

    var takesHand: Bool { reader != nil && UIApplication.shared.applicationState == .active }
    var readerOrientation: UIInterfaceOrientation { reader?.viewIfLoaded?.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown }

    struct Room {
        var place: () -> HonbakoWatchPlace?
        var turn: (_ left: Bool) -> Void
    }
    var room: Room?

    var placeForRemote: HonbakoWatchPlace {
        room?.place() ?? reader.map { isAway ? .away : $0.honbakoWatchPlace } ?? .closed
    }

    func takeFromRemote(_ message: HonbakoWatchMessage) -> Bool {
        if let place = room?.place() {
            if let step = follower.take(message, at: CACurrentMediaTime()) { playInRoom(step, nextIsLeft: place.nextIsLeft) }
            return true
        }
        guard takesHand else { return false }
        take(message, at: CACurrentMediaTime())
        return true
    }

    func start() {
        guard Self.isOffered else { return }
        if UIApplication.shared.applicationState == .background { link.open() } else { link.open(after: .seconds(3)) }
        link.tell(place)
    }

    func shows(_ reader: any HonbakoWatchReader) {
        let isNew = self.reader !== reader
        if isNew { letGo() }
        self.reader = reader
        if isNew { keepLitInReach() }
        tell()
    }

    func left(_ reader: any HonbakoWatchReader) {
        guard self.reader === reader else { return }
        letGo()
        dim()
        self.reader = nil
        tell()
    }

    private func switched() {
        if !Self.isOn {
            letGo()
            dim()
        } else {
            keepLitInReach()
        }
        tell(atOnce: Self.isOn)
    }

    private func tell(atOnce: Bool = false) {
        if atOnce { link.open() } else if reader != nil, Self.isOn || Self.isOffered { link.open(after: .seconds(1)) }
        link.tell(place)
    }

    private var place: HonbakoWatchPlace {
        guard Self.isOn else { return .off }
        guard let reader else { return .closed }
        return isAway ? .away : reader.honbakoWatchPlace
    }

    func take(_ message: HonbakoWatchMessage, at time: TimeInterval, isFromWatch: Bool = true) {
        if isFromWatch { keepLit() }
        if let step = follower.take(message, at: time) { play(step) }
    }

    func frame(by interval: TimeInterval, at time: TimeInterval) {
        if let step = follower.advance(by: interval, at: time) { return play(step) }
        guard follower.isFollowing else { return }
        guard let hand else {
            if abs(follower.travel) >= Self.mark { turnOnce(left: follower.travel > 0) }
            return
        }
        hand.move(to: follower.travel, speed: follower.speed)
        pages?.follow(remote: hand)
    }

    private func letGo() {
        if let step = follower.lose() { play(step) }
    }

    private func turnOnce(left: Bool) {
        guard !passedMark else { return }
        passedMark = true
        reader?.honbakoWatchTurn(left: left)
    }

    private func turnIfMeant(travel: Double, speed: Double) {
        guard let width = reader?.view.bounds.width else { return }
        let left = travel > 0
        if HonbakoPageTurnIntent.shouldComplete(progress: min(1, abs(travel)), velocity: speed * (left ? 1 : -1) * width, distance: width) {
            turnOnce(left: left)
        }
    }

    private func playInRoom(_ step: HonbakoWatchFollower.Step, nextIsLeft: Bool) {
        switch step {
            case .next: room?.turn(nextIsLeft)
            case .turned(let left): room?.turn(left)
            case .swiped(let travel, let speed), .ended(let travel, let speed):
                let onward = speed * (travel > 0 ? 1 : -1)
                if onward > 1 || (abs(travel) > 0.3 && onward > -1) { room?.turn(travel > 0) }
            case .began, .cancelled: break
        }
    }

    private func play(_ step: HonbakoWatchFollower.Step) {
        switch step {
            case .next: reader?.honbakoWatchAdvance()
            case .turned(let left): reader?.honbakoWatchTurn(left: left)
            case .swiped(let travel, let speed):
                passedMark = false
                turnIfMeant(travel: travel, speed: speed)
            case .began(_, let speed):
                startClock()
                passedMark = false
                hand = nil
                pages = nil
                if let pages = reader?.honbakoPagesForWatch {
                    let hand = HonbakoWatchHand()
                    self.hand = hand
                    self.pages = pages
                    hand.begin(speed: speed)
                    pages.follow(remote: hand)
                }
            case .ended(let travel, let speed):
                stopClock()
                if let hand {
                    hand.end(at: travel, speed: speed)
                    pages?.follow(remote: hand)
                } else {
                    turnIfMeant(travel: travel, speed: speed)
                }
                hand = nil
            case .cancelled:
                stopClock()
                if let hand {
                    hand.cancel()
                    pages?.follow(remote: hand)
                }
                hand = nil
        }
    }

    private func startClock() {
        guard clock == nil else { return }
        let clock = CADisplayLink.following(reader?.viewIfLoaded, target: self, selector: #selector(tick(_:)))
        let fastest = Float(reader?.viewIfLoaded?.window?.windowScene?.screen.maximumFramesPerSecond ?? 60)
        clock.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, fastest), maximum: fastest, preferred: fastest)
        clock.add(to: .main, forMode: .common)
        self.clock = clock
        lastFrame = 0
    }

    private func stopClock() {
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick(_ clock: CADisplayLink) {
        let interval = lastFrame > 0 ? clock.timestamp - lastFrame : 0
        lastFrame = clock.timestamp
        frame(by: interval, at: CACurrentMediaTime())
    }

    private func keepLit() {
        guard reader != nil, !isAway else { return }
        litUntil = .now + litFor
        guard !keepsLit else { return }
        keepsLit = true
        UIApplication.shared.isIdleTimerDisabled = true
        dimming = Task { [weak self] in
            while let until = self?.litUntil, until > .now {
                try? await Task.sleep(until: until, clock: .continuous)
                if Task.isCancelled { return }
            }
            self?.dim()
        }
    }

    private func keepLitInReach() {
        if Self.isOn, link.isInReach { keepLit() }
    }

    private func dim() {
        dimming?.cancel()
        dimming = nil
        guard keepsLit else { return }
        keepsLit = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

extension ReaderViewController: HonbakoWatchReader {
    var honbakoPagesForWatch: HonbakoPageCurlViewController? {
        guard acceptsReaderInput, honbakoShowsWholePages, !honbakoPanelsAreOn else { return nil }
        let pages: HonbakoPageCurlViewController?
        if let book { pages = book.honbakoPagesAreLaidOut ? book.pager as? HonbakoPageCurlViewController : nil }
        else { pages = (reader as? ReaderPagedTextViewController)?.honbakoCurlingPages }
        return pages?.takesRemoteHand == true ? pages : nil
    }

    var honbakoWatchPlace: HonbakoWatchPlace { .init(page: pageInFocus, pages: totalPages, nextIsLeft: readsRightToLeft) }

    func honbakoWatchTurn(left: Bool) { left ? turnLeft() : turnRight() }
    func honbakoWatchAdvance() { honbakoWatchTurn(left: readsRightToLeft) }
}
