import Foundation
import Observation
import WatchKit

struct RemoteNotice: Equatable {
    var symbol: String
    var words: String
}

@MainActor
@Observable
final class Remote {
    private(set) var place: HonbakoWatchPlace? { didSet { if place?.isOpen == true { opening = nil } } }
    private var opening: String?
    private(set) var isHeld = false
    private(set) var isReachable: Bool?
    private var wait: HonbakoWatchWait? { .reason(place: phonePlace, isReachable: isReachable) }

    private(set) var devices = [HonbakoRemoteDevice.phone]
    private(set) var device: HonbakoRemoteDevice?
    private(set) var searches = UserDefaults.standard.bool(forKey: Remote.searching)
    private(set) var mayNotSearch = false
    private(set) var shelf: WatchShelf
    private var obstacle: HonbakoRemoteAnswer?
    private var phonePlace: HonbakoWatchPlace?
    private static let searching = "Remote.searches"
    @ObservationIgnored private var looking: Task<Void, Never>?
    static let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Honbako"

    private var isPhone: Bool { device == nil || device?.id == HonbakoRemoteDevice.phone.id }

    var notice: RemoteNotice? {
        if isPhone, wait == .noBook { return noBook }
        guard let device, !isPhone else { return wait.map { .init(symbol: $0.symbol, words: $0.words(app: Self.app)) } }
        guard isReachable != false else { return .init(symbol: "iphone", words: HonbakoWatchWait.outOfReach.words(app: Self.app)) }
        let name = device.name
        switch obstacle {
            case .asking: return .init(symbol: "hand.raised", words: String(localized: "Allow your iPhone on \(name)"))
            case .refused: return .init(symbol: "hand.raised.slash", words: String(localized: "\(name) doesn’t allow your iPhone"))
            case .unreachable: return .init(symbol: device.symbol, words: String(localized: "Can’t reach \(name). Open \(Self.app) there."))
            default: break
        }
        guard let place else { return .init(symbol: device.symbol, words: String(localized: "Connecting to \(name)")) }
        return place.isOpen ? nil : noBook
    }

    private var noBook: RemoteNotice {
        .init(symbol: opening == nil ? "book.closed" : "book",
              words: opening.map { String(localized: "Opening \($0)") } ?? String(localized: "Turn the crown to choose a book"))
    }

    @ObservationIgnored private var drag = HonbakoWatchDrag(firstDrag: .random(in: 0...1_000_000))
    @ObservationIgnored private let phone = PhoneLink()
    @ObservationIgnored private var isAwake = false
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var doubting: Task<Void, Never>?
    @ObservationIgnored private var holding: Task<Void, Never>?

    init() {
        shelf = WatchShelf(phone: phone)
        phone.placeChanged = { [weak self] place in
            guard let self else { return }
            phonePlace = place
            if isPhone { self.place = place }
            askWhileWaiting()
        }
        phone.reachabilityChanged = { [weak self] in self?.reach($0) }
        phone.pressed = { WKInterfaceDevice.current().play($0 ? .click : .failure) }
        phone.open()
    }

    private func reach(_ isReachable: Bool) {
        doubting?.cancel()
        doubting = nil
        if isReachable {
            self.isReachable = true
            return askWhileWaiting()
        }
        letGo()
        guard self.isReachable != false else { return }
        doubting = Task { [weak self] in
            try? await Task.sleep(for: PhoneLink.patience)
            guard !Task.isCancelled else { return }
            self?.isReachable = false
        }
    }

    func wake() {
        guard !isAwake else { return }
        isAwake = true
        askWhileWaiting()
        look()
    }

    func choose(_ device: HonbakoRemoteDevice) {
        letGo()
        self.device = device
        opening = nil
        phone.target = device.id
        obstacle = nil
        place = isPhone ? phonePlace : nil
        shelf.turn(to: device.id)
        look()
    }

    func leave() {
        letGo()
        device = nil
        phone.target = HonbakoRemoteDevice.phone.id
        look()
    }

    func search() {
        searches = true
        UserDefaults.standard.set(true, forKey: Self.searching)
        look()
    }

    private func look() {
        looking?.cancel()
        looking = nil
        guard isAwake, device == nil || !isPhone else { return }
        looking = Task { [weak self] in
            while let self, !Task.isCancelled {
                if let device { await see(device) } else { await list() }
                try? await Task.sleep(for: .seconds(notice == nil && device != nil ? 5 : 2))
            }
        }
    }

    private func list() async {
        guard searches, case .devices(let found, let mayNot)? = await phone.call(.devices(search: true), on: HonbakoRemoteDevice.phone.id),
              !Task.isCancelled else { return }
        devices = [.phone] + found
        mayNotSearch = mayNot
    }

    private func see(_ device: HonbakoRemoteDevice) async {
        let answer = await phone.call(.place, on: device.id)
        guard self.device == device, !Task.isCancelled else { return }
        if case .place(let place)? = answer {
            obstacle = nil
            self.place = place.place
        } else {
            obstacle = answer ?? .unreachable
        }
    }

    private func seeSoon() {
        guard let device, !isPhone else { return }
        Task { [weak self] in
            for pause in [Duration.milliseconds(450), .milliseconds(900)] {
                try? await Task.sleep(for: pause)
                await self?.see(device)
            }
        }
    }

    func open(_ book: HonbakoRemoteBook) async -> RemoteNotice? {
        guard let device else { return nil }
        opening = book.title
        let answer = await phone.call(.open(source: book.source, manga: book.manga), on: device.id)
        if answer != .opening { opening = nil }
        switch answer {
            case .opening:
                WKInterfaceDevice.current().play(.click)
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    if self?.opening == book.title { self?.opening = nil }
                }
                if isPhone { phone.ask() } else { seeSoon() }
                return nil
            case .behind: return .init(symbol: device.symbol, words: String(localized: "Open \(Self.app) on \(device.name) first"))
            case .asking: return .init(symbol: "hand.raised", words: String(localized: "Allow your iPhone on \(device.name)"))
            case .refused: return .init(symbol: "hand.raised.slash", words: String(localized: "\(device.name) doesn’t allow your iPhone"))
            default: return .init(symbol: device.symbol, words: String(localized: "Can’t reach \(device.name). Open \(Self.app) there."))
        }
    }

    func rest() {
        guard isAwake else { return }
        isAwake = false
        asking?.cancel()
        asking = nil
        looking?.cancel()
        looking = nil
        letGo()
    }

    private func askWhileWaiting() {
        guard isAwake, asking == nil, isReachable == true, wait != nil else { return }
        asking = Task { [weak self] in
            var asked = 0
            while let self, wait != nil {
                phone.ask()
                asked += 1
                try? await Task.sleep(for: .seconds(asked < 20 ? 3 : 10))
                if Task.isCancelled { return }
            }
            self?.asking = nil
        }
    }

    @ObservationIgnored private let began = ContinuousClock.now
    private var now: TimeInterval { began.duration(to: .now) / .seconds(1) }

    func slide(to travel: Double, strays: Bool) {
        send(drag.slide(to: travel, strays: strays, at: now))
        guard !isHeld else { return }
        isHeld = true
        holding = Task { [weak self] in
            while !Task.isCancelled, let self {
                send(drag.rest(at: now))
                try? await Task.sleep(for: .seconds(HonbakoWatchDrag.restingPace))
            }
        }
    }

    func lift(onLeft: Bool) -> Bool? {
        let messages = drag.lift(at: now, tap: onLeft ? .left : .right)
        send(messages)
        released()
        guard let last = messages.last else { return nil }
        seeSoon()
        if last.kind.isPress { return onLeft }
        return abs(last.travel) > 0.3 || abs(last.speed) > 1 ? last.travel < 0 : nil
    }

    func dropUnlessLifted() {
        let held = holding
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            if let held, held == holding { letGo() }
        }
    }

    func turn(_ kind: HonbakoWatchMessage.Kind) {
        phone.send(drag.turn(kind))
        seeSoon()
    }

    private func letGo() {
        send(drag.stop(at: now))
        released()
    }

    private func released() {
        holding?.cancel()
        holding = nil
        if isHeld { isHeld = false }
    }

    private func send(_ messages: [HonbakoWatchMessage]) {
        for message in messages { phone.send(message) }
    }
}
