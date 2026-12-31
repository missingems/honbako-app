import Foundation
import Network
import UIKit

@MainActor
final class HonbakoRemoteHub {
    static let shared = HonbakoRemoteHub()

    private struct Found { var device: HonbakoRemoteDevice, endpoint: NWEndpoint }
    private var found: [String: Found] = [:]
    private var browser: NWBrowser?
    private var mayNotSearch = false
    private var resting: Task<Void, Never>?
    private var lines: [String: Caller] = [:]
    let identity: HonbakoRemoteIdentity
    private static let quiet = Duration.seconds(45)

    init(identity: HonbakoRemoteIdentity = .own) { self.identity = identity }

    func answer(_ call: HonbakoRemoteCall) async -> HonbakoRemoteAnswer {
        if case .devices(let search) = call.ask {
            guard search else { return .devices([], mayNotSearch: false) }
            stayAwake()
            if browse() { try? await Task.sleep(for: .milliseconds(700)) }
            return .devices(found.values.map(\.device).sorted { ($0.name, $0.id) < ($1.name, $1.id) }, mayNotSearch: mayNotSearch)
        }
        guard call.device != HonbakoRemoteDevice.phone.id else { return await HonbakoRemoteDesk.shared.answer(call.ask) }
        stayAwake()
        return await pass(call)
    }

    private func pass(_ call: HonbakoRemoteCall) async -> HonbakoRemoteAnswer {
        if found[call.device] == nil {
            browse()
            for _ in 0..<15 where found[call.device] == nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        for _ in 0..<2 {
            guard let place = found[call.device] else { return .unreachable }
            let line = lines[call.device] ?? Caller(to: place.endpoint, device: call.device, identity: identity)
            lines[call.device] = line
            if let answer = await line.ask(call.ask) { return answer }
            if lines[call.device] === line { lines[call.device] = nil }
        }
        return .unreachable
    }

    @discardableResult
    private func browse() -> Bool {
        guard browser == nil else { return false }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: HonbakoRemoteLine.service, domain: nil), using: HonbakoRemoteLine.parameters)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                    case .waiting(let error), .failed(let error):
                        if case .dns(let code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) { self?.mayNotSearch = true }
                        if case .failed = state { self?.browser = nil }
                    case .ready: self?.mayNotSearch = false
                    default: break
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated {
                self?.mayNotSearch = false
                self?.found = results.reduce(into: [:]) { found, result in
                    guard case .bonjour(let record) = result.metadata, let id = record["id"], let name = record["name"],
                          let kind = record["kind"].flatMap(HonbakoRemoteDevice.Kind.init), id != self?.identity.id else { return }
                    found[id] = Found(device: .init(id: id, name: String(name.prefix(40)), kind: kind), endpoint: result.endpoint)
                }
            }
        }
        browser.start(queue: .main)
        self.browser = browser
        return true
    }

    private func stayAwake() {
        resting?.cancel()
        resting = Task { [weak self] in
            try? await Task.sleep(for: Self.quiet)
            guard !Task.isCancelled else { return }
            self?.rest()
        }
    }

    func rest() {
        browser?.cancel()
        (browser, found) = (nil, [:])
        lines.values.forEach { $0.close() }
        lines = [:]
    }

    @MainActor
    final class Caller {
        private let line: HonbakoRemoteLine
        private var isOpen = false, number = 0
        private var opening: [CheckedContinuation<Void, Never>] = []
        private var waiting: [Int: CheckedContinuation<HonbakoRemoteAnswer?, Never>] = [:]

        init(to endpoint: NWEndpoint, device: String, identity: HonbakoRemoteIdentity) {
            line = HonbakoRemoteLine(.init(to: endpoint, using: HonbakoRemoteLine.parameters), identity: identity,
                                     name: UIDevice.current.name, asks: true)
            line.met = { [weak self] hello in
                guard HonbakoRemoteIdentity.id(of: hello.key) == device else { self?.line.close(); return }
                self?.isOpen = true
                self?.letIn()
            }
            line.received = { [weak self] letter in self?.waiting.removeValue(forKey: letter.number)?.resume(returning: letter.answer) }
            line.closed = { [weak self] in
                self?.letIn()
                self?.waiting.values.forEach { $0.resume(returning: nil) }
                self?.waiting = [:]
            }
            line.start()
        }

        private func letIn() {
            opening.forEach { $0.resume() }
            opening = []
        }

        func ask(_ ask: HonbakoRemoteAsk) async -> HonbakoRemoteAnswer? {
            if !isOpen, !line.isClosed {
                let hurry = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(6))
                    if !Task.isCancelled { self?.line.close() }
                }
                await withCheckedContinuation { opening.append($0) }
                hurry.cancel()
            }
            guard isOpen, !line.isClosed else { return nil }
            number += 1
            let number = number
            let patience = Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled { self?.waiting.removeValue(forKey: number)?.resume(returning: .unreachable) }
            }
            defer { patience.cancel() }
            return await withCheckedContinuation { answered in
                waiting[number] = answered
                line.send(.init(number: number, ask: ask))
            }
        }

        func close() { line.close() }
    }
}
