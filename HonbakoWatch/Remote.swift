import Foundation
import Observation
import WatchKit

@MainActor
@Observable
final class Remote {
    private(set) var place: HonbakoWatchPlace?
    private(set) var isHeld = false
    private(set) var isReachable: Bool?
    var wait: HonbakoWatchWait? { .reason(place: place, isReachable: isReachable) }

    @ObservationIgnored private var drag = HonbakoWatchDrag(firstDrag: .random(in: 0...1_000_000))
    @ObservationIgnored private let phone = PhoneLink()
    @ObservationIgnored private var isAwake = false
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var doubting: Task<Void, Never>?
    @ObservationIgnored private var holding: Task<Void, Never>?

    init() {
        phone.placeChanged = { [weak self] in
            self?.place = $0
            self?.askWhileWaiting()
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
    }

    func rest() {
        guard isAwake else { return }
        isAwake = false
        asking?.cancel()
        asking = nil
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

    func lift() {
        send(drag.lift(at: now))
        released()
    }

    func dropUnlessLifted() {
        let held = holding
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            if let held, held == holding { letGo() }
        }
    }

    func turn(_ kind: HonbakoWatchMessage.Kind) { phone.send(drag.turn(kind)) }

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
