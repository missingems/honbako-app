import Foundation
import Network
import UIKit

@MainActor
final class HonbakoRemoteHost: ObservableObject {
    static let shared = HonbakoRemoteHost()
    static let isOffered = UIDevice.current.userInterfaceIdiom != .phone
    private static let setting = "Remote.isOn", knownKey = "Remote.known"

    @Published private(set) var isOn: Bool
    @Published private(set) var failure: String?
    @Published private(set) var known: [String: String]

    private let defaults: UserDefaults
    private let identity: HonbakoRemoteIdentity
    private var listener: NWListener?
    private var guests: [ObjectIdentifier: Guest] = [:]
    private var refused: Set<String> = []
    private var asking: String?
    var ask: (String, @escaping @MainActor (Bool) -> Void) -> Bool = HonbakoRemoteHost.showQuestion
    var answer: (HonbakoRemoteAsk) async -> HonbakoRemoteAnswer = { await HonbakoRemoteDesk.shared.answer($0) }

    private struct Guest { var line: HonbakoRemoteLine, key: String, name: String }

    init(defaults: UserDefaults = .standard, identity: HonbakoRemoteIdentity = .own) {
        (self.defaults, self.identity) = (defaults, identity)
        isOn = defaults.bool(forKey: Self.setting)
        known = defaults.dictionary(forKey: Self.knownKey) as? [String: String] ?? [:]
    }

    func start() {
        guard Self.isOffered else { return }
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.listen() }
        }
        listen()
    }

    func turn(on isOn: Bool) {
        self.isOn = isOn
        defaults.set(isOn, forKey: Self.setting)
        failure = nil
        if isOn {
            refused = []
            listen()
        } else {
            stop()
        }
    }

    func forgetAll() {
        known = [:]
        defaults.removeObject(forKey: Self.knownKey)
        guests.values.forEach { $0.line.close() }
    }

    static var kind: HonbakoRemoteDevice.Kind {
        #if targetEnvironment(macCatalyst)
        .mac
        #else
        ProcessInfo.processInfo.isiOSAppOnMac ? .mac : UIDevice.current.userInterfaceIdiom == .vision ? .vision : .pad
        #endif
    }

    private static var name: String {
        switch kind {
            case .mac: "Mac"
            case .vision: "Vision Pro"
            default: UIDevice.current.name
        }
    }

    func listen(port: NWEndpoint.Port = .any, ready: ((NWEndpoint.Port) -> Void)? = nil) {
        guard isOn, listener == nil else { return }
        do {
            let listener = try NWListener(using: HonbakoRemoteLine.parameters, on: port)
            listener.service = .init(name: identity.id, type: HonbakoRemoteLine.service,
                                     txtRecord: .init(["id": identity.id, "name": Self.name, "kind": Self.kind.rawValue]))
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                MainActor.assumeIsolated {
                    switch state {
                        case .ready:
                            self?.failure = nil
                            if let port = listener?.port { ready?(port) }
                        case .waiting(let error): self?.failure = error.localizedDescription
                        case .failed(let error):
                            self?.failure = error.localizedDescription
                            self?.listener = nil
                        default: break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in MainActor.assumeIsolated { self?.take(connection) } }
            listener.start(queue: .main)
            self.listener = listener
        } catch { failure = error.localizedDescription }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        guests.values.forEach { $0.line.close() }
    }

    private func take(_ connection: NWConnection) {
        guard guests.count < 8 else { return connection.cancel() }
        let line = HonbakoRemoteLine(connection, identity: identity, name: Self.name, asks: false)
        let id = ObjectIdentifier(line)
        guests[id] = Guest(line: line, key: "", name: "")
        line.met = { [weak self] hello in
            let name = hello.name.filter { !$0.isNewline }.prefix(40)
            self?.guests[id]?.key = hello.key.base64EncodedString()
            self?.guests[id]?.name = name.isEmpty ? "iPhone" : String(name)
        }
        line.received = { [weak self] letter in self?.hear(letter, from: id) }
        line.closed = { [weak self] in self?.guests[id] = nil }
        line.start()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if self?.guests[id]?.key.isEmpty == true { line.close() }
        }
    }

    private func hear(_ letter: HonbakoRemoteLetter, from id: ObjectIdentifier) {
        guard let guest = guests[id], !guest.key.isEmpty, let question = letter.ask else { return }
        guard known[guest.key] != nil else {
            let isRefused = refused.contains(guest.key)
            if !isRefused { wonder(about: guest) }
            return guest.line.send(.init(number: letter.number, answer: isRefused ? .refused : .asking))
        }
        Task { guest.line.send(.init(number: letter.number, answer: await answer(question))) }
    }

    private func wonder(about guest: Guest) {
        guard asking == nil else { return }
        asking = guest.key
        let isShown = ask(guest.name) { [weak self] isAllowed in
            guard let self else { return }
            asking = nil
            if isAllowed {
                known[guest.key] = guest.name
                defaults.set(known, forKey: Self.knownKey)
            } else {
                refused.insert(guest.key)
            }
        }
        if !isShown { asking = nil }
    }

    private static func showQuestion(_ name: String, _ answered: @escaping @MainActor (Bool) -> Void) -> Bool {
        guard var top = AppFront.window?.rootViewController else { return false }
        while let next = top.presentedViewController, !next.isBeingDismissed { top = next }
        guard !(top is UIAlertController), !top.isBeingPresented else { return false }
        let alert = UIAlertController(title: String(localized: "Let “\(name)” Turn Pages Here?"),
                                      message: String(localized: "Its Apple Watch can turn pages, see your library and open books from it."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Don’t Allow"), style: .cancel) { _ in answered(false) })
        alert.addAction(UIAlertAction(title: String(localized: "Allow"), style: .default) { _ in answered(true) })
        top.present(alert, animated: true)
        return true
    }
}
