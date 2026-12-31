import Foundation
import os
import WatchConnectivity

protocol HonbakoWatchSession: AnyObject {
    var delegate: (any WCSessionDelegate)? { get set }
    var activationState: WCSessionActivationState { get }
    var isWatchAppInstalled: Bool { get }
    func activate()
    func updateApplicationContext(_ values: [String: Any]) throws
}

extension WCSession: HonbakoWatchSession {}

@MainActor
final class HonbakoWatchLink: NSObject {
    var received: ((HonbakoWatchMessage) -> Bool)?
    var found: (() -> Void)?
    private(set) var isInReach = false
    var lost: (() -> Void)?
    var pauses: [Duration] = [.seconds(1), .seconds(3), .seconds(10), .seconds(30)]

    private var session: (any HonbakoWatchSession)? = HonbakoWatchTurns.isOffered && WCSession.isSupported() ? WCSession.default : nil
    private var isOpened = false
    private var place: HonbakoWatchPlace?
    private var sent: HonbakoWatchPlace?
    private var opening: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var refusals = 0
    private let log = Logger(subsystem: "com.missingems.honbaku", category: "watch")

    func use(_ session: (any HonbakoWatchSession)?) {
        for task in [opening, sending] { task?.cancel() }
        (opening, sending, place, sent, refusals, isOpened) = (nil, nil, nil, nil, 0, false)
        self.session = session
    }

    func open() {
        opening?.cancel()
        opening = nil
        guard !isOpened, let session else { return }
        isOpened = true
        session.delegate = self
        session.activate()
    }

    func open(after pause: Duration) {
        guard !isOpened, opening == nil else { return }
        opening = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.open()
        }
    }

    func tell(_ place: HonbakoWatchPlace) {
        guard place != self.place else { return }
        self.place = place
        refusals = 0
        send(after: .milliseconds(150))
    }

    private func send(after pause: Duration) {
        guard isOpened else { return }
        sending?.cancel()
        sending = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.sending = nil
            self?.send()
        }
    }

    private func send() {
        guard isOpened, let session, let place, place != sent,
              session.activationState == .activated, session.isWatchAppInstalled else { return }
        do {
            try session.updateApplicationContext(place.values)
            sent = place
            refusals = 0
        } catch {
            log.error("The watch wasn't told: \(error.localizedDescription, privacy: .public)")
            guard refusals < pauses.count else { return }
            refusals += 1
            send(after: pauses[refusals - 1])
        }
    }

    private func sendAgain() {
        refusals = 0
        send()
    }
}

extension HonbakoWatchLink: WCSessionDelegate {
    private nonisolated func onMain(_ work: @escaping @MainActor (HonbakoWatchLink) -> Void) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { if let self { work(self) } }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        onMain { $0.sendAgain() }
        reach(state == .activated && session.isReachable)
    }

    nonisolated func reach(_ isInReach: Bool) {
        onMain { link in
            link.isInReach = isInReach
            guard isInReach else { return }
            link.sendAgain()
            link.found?()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) { onMain { $0.lost?() } }

    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        onMain { link in
            link.sent = nil
            link.session?.activate()
        }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { onMain { $0.sendAgain() } }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let isReachable = session.isReachable
        reach(isReachable)
        if !isReachable { onMain { $0.lost?() } }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data) {
        guard let message = HonbakoWatchMessage(data: data) else {
            if let call = HonbakoRemoteWire.read(HonbakoRemoteCall.self, data) { Task { @MainActor in _ = await HonbakoRemoteHub.shared.answer(call) } }
            return
        }
        onMain { _ = $0.received?(message) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData data: Data, replyHandler: @escaping (Data) -> Void) {
        if let message = HonbakoWatchMessage(data: data), message.kind.isPress {
            nonisolated(unsafe) let reply = replyHandler
            return onMain { reply(Data([$0.received?(message) == true ? 1 : 0])) }
        }
        if let call = HonbakoRemoteWire.read(HonbakoRemoteCall.self, data) {
            nonisolated(unsafe) let reply = replyHandler
            Task { @MainActor in
                let answer = await HonbakoRemoteHub.shared.answer(call)
                reply(Data([answer == .page(taken: true) ? 1 : 0]))
            }
            return
        }
        replyHandler(Data([1]))
        self.session(session, didReceiveMessageData: data)
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        answer(message, replyHandler)
    }

    nonisolated func answer(_ message: [String: Any], _ reply: @escaping ([String: Any]) -> Void) {
        if let call = (message[HonbakoRemoteCall.entry] as? Data).flatMap({ HonbakoRemoteWire.read(HonbakoRemoteCall.self, $0) }) {
            nonisolated(unsafe) let reply = reply
            Task { @MainActor in reply([HonbakoRemoteCall.entry: HonbakoRemoteWire.data(await HonbakoRemoteHub.shared.answer(call))]) }
            return
        }
        guard message[HonbakoWatchPlace.question] != nil else { return reply([:]) }
        nonisolated(unsafe) let reply = reply
        onMain { reply($0.place?.values ?? [:]) }
    }
}
