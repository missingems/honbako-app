import Foundation
import os
import WatchConnectivity

@MainActor
final class PhoneLink: NSObject {
    var placeChanged: ((HonbakoWatchPlace) -> Void)?
    var reachabilityChanged: ((Bool) -> Void)?
    var pressed: ((Bool) -> Void)?

    static let patience = Duration.seconds(2)
    private var underWay: [Int: ContinuousClock.Instant] = [:]
    private var number = 0
    private static let most = 3

    private struct Kept {
        let message: HonbakoWatchMessage
        var isUnderWay = false
    }
    private var kept: [Kept] = []
    private let log = Logger(subsystem: "com.missingems.honbaku.watchkitapp", category: "delay")

    var target = HonbakoRemoteDevice.phone.id

    private func payload(_ message: HonbakoWatchMessage) -> Data {
        guard target != HonbakoRemoteDevice.phone.id else { return message.data }
        return HonbakoRemoteWire.data(HonbakoRemoteCall(device: target, ask: .page(message.data)))
    }

    func call(_ ask: HonbakoRemoteAsk, on device: String) async -> HonbakoRemoteAnswer? {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return nil }
        let call = HonbakoRemoteWire.data(HonbakoRemoteCall(device: device, ask: ask))
        return await withCheckedContinuation { answered in
            session.sendMessage([HonbakoRemoteCall.entry: call], replyHandler: { @Sendable values in
                answered.resume(returning: (values[HonbakoRemoteCall.entry] as? Data).flatMap { HonbakoRemoteWire.read(HonbakoRemoteAnswer.self, $0) })
            }, errorHandler: { @Sendable [log] error in
                log.error("No answer: \(error.localizedDescription, privacy: .public)")
                answered.resume(returning: nil)
            })
        }
    }

    func open() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func ask() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        session.sendMessage([HonbakoWatchPlace.question: true], replyHandler: { @Sendable [weak self] values in
            self?.heard(HonbakoWatchPlace(values: values))
        }, errorHandler: { @Sendable [log] error in
            log.error("No answer: \(error.localizedDescription, privacy: .public)")
        })
    }

    private nonisolated func heard(_ place: HonbakoWatchPlace?) {
        guard let place else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.placeChanged?(place) }
        }
    }

    func send(_ message: HonbakoWatchMessage) {
        if message.kind.isSure {
            kept.append(Kept(message: message))
            sendKept()
            Task {
                try? await Task.sleep(for: Self.patience)
                settle(message, taken: false)
            }
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        guard message.kind == .moved else {
            session.sendMessageData(payload(message), replyHandler: nil, errorHandler: nil)
            return
        }
        let start = ContinuousClock.now
        underWay = underWay.filter { start - $0.value < Self.patience }
        guard underWay.count < Self.most else { return }
        number += 1
        let number = number
        underWay[number] = start
        let answered: @Sendable (Bool) -> Void = { [weak self] arrived in
            Task { @MainActor in self?.answered(number, after: arrived ? start.duration(to: .now) : nil) }
        }
        session.sendMessageData(payload(message), replyHandler: { @Sendable _ in answered(true) },
                                errorHandler: { @Sendable _ in answered(false) })
    }

    private func sendKept() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }
        for index in kept.indices where !kept[index].isUnderWay {
            kept[index].isUnderWay = true
            let message = kept[index].message
            session.sendMessageData(payload(message), replyHandler: { @Sendable [weak self] answer in
                let taken = answer.first == 1
                Task { @MainActor in self?.settle(message, taken: taken) }
            }, errorHandler: { @Sendable [weak self] _ in
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(200))
                    self?.sendAgain(message)
                }
            })
        }
    }

    private func sendAgain(_ message: HonbakoWatchMessage) {
        guard let index = kept.firstIndex(where: { $0.message == message }) else { return }
        kept[index].isUnderWay = false
        sendKept()
    }

    private func settle(_ message: HonbakoWatchMessage, taken: Bool) {
        guard let index = kept.firstIndex(where: { $0.message == message }) else { return }
        kept.remove(at: index)
        if message.kind.isPress { pressed?(taken) }
    }

    private func answered(_ number: Int, after delay: Duration?) {
        underWay[number] = nil
        if let delay { log.debug("There and back in \(delay.formatted(.units(allowed: [.milliseconds])), privacy: .public)") }
    }
}

extension PhoneLink: WCSessionDelegate {
    private nonisolated func report(_ session: WCSession) {
        let isReachable = session.activationState == .activated && session.isReachable
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.underWay = [:]
                self?.reachabilityChanged?(isReachable)
                self?.sendKept()
            }
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        heard(HonbakoWatchPlace(values: session.receivedApplicationContext))
        report(session)
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) { report(session) }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext values: [String: Any]) {
        heard(HonbakoWatchPlace(values: values))
    }
}
