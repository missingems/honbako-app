import CryptoKit
import Foundation
import Network

struct HonbakoRemoteIdentity {
    let key: Curve25519.KeyAgreement.PrivateKey
    var id: String { Self.id(of: key.publicKey.rawRepresentation) }

    static func id(of key: Data) -> String { SHA256.hash(data: key).prefix(8).map { String(format: "%02x", $0) }.joined() }

    static let own: Self = {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "Honbako.Remote", kSecAttrAccount: "key"]
        var found: CFTypeRef?
        if SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess,
           let data = found as? Data, let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data) { return .init(key: key) }
        let key = Curve25519.KeyAgreement.PrivateKey()
        SecItemDelete(query as CFDictionary)
        SecItemAdd(query.merging([kSecValueData: key.rawRepresentation, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        return .init(key: key)
    }()
}

struct HonbakoRemoteHello: Codable, Equatable {
    static let version = 1
    var version = Self.version
    var key: Data
    var once: Data
    var name: String
}

struct HonbakoRemoteSeal {
    private let sending: SymmetricKey, receiving: SymmetricKey
    private var sent: UInt64 = 0, received: UInt64 = 0

    init?(own: Curve25519.KeyAgreement.PrivateKey, once: Curve25519.KeyAgreement.PrivateKey, theirs: HonbakoRemoteHello, asks: Bool) {
        guard let key = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs.key),
              let theirOnce = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs.once),
              let both = try? once.sharedSecretFromKeyAgreement(with: theirOnce),
              let withOnce = try? own.sharedSecretFromKeyAgreement(with: theirOnce),
              let withKey = try? once.sharedSecretFromKeyAgreement(with: key) else { return nil }
        func bytes(_ secret: SharedSecret) -> Data { secret.withUnsafeBytes { Data($0) } }
        let secret = bytes(both) + (asks ? bytes(withOnce) + bytes(withKey) : bytes(withKey) + bytes(withOnce))
        let mine = own.publicKey.rawRepresentation + once.publicKey.rawRepresentation, other = theirs.key + theirs.once
        let salt = Data(SHA256.hash(data: asks ? mine + other : other + mine))
        func derived(_ side: String) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: .init(data: secret), salt: salt, info: Data("honbako-remote-1 \(side)".utf8), outputByteCount: 32)
        }
        (sending, receiving) = asks ? (derived("ask"), derived("answer")) : (derived("answer"), derived("ask"))
    }

    private static func nonce(_ number: UInt64) -> ChaChaPoly.Nonce {
        var data = Data(count: 4)
        withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
        return try! ChaChaPoly.Nonce(data: data)
    }

    mutating func close(_ data: Data) -> Data? {
        defer { sent += 1 }
        guard let box = try? ChaChaPoly.seal(data, using: sending, nonce: Self.nonce(sent)) else { return nil }
        return Data(box.ciphertext + box.tag)
    }

    mutating func open(_ data: Data) -> Data? {
        guard data.count >= 16, let box = try? ChaChaPoly.SealedBox(nonce: Self.nonce(received), ciphertext: data.dropLast(16), tag: data.suffix(16)),
              let plain = try? ChaChaPoly.open(box, using: receiving) else { return nil }
        received += 1
        return plain
    }
}

struct HonbakoRemoteLetter: Codable {
    var number: Int
    var ask: HonbakoRemoteAsk?
    var answer: HonbakoRemoteAnswer?
}

@MainActor
final class HonbakoRemoteLine {
    static let service = "_honbako-remote._tcp"
    private static let longest = 262_144

    private let connection: NWConnection
    private let identity: HonbakoRemoteIdentity
    private let once = Curve25519.KeyAgreement.PrivateKey()
    private let asks: Bool
    private let name: String
    private var seal: HonbakoRemoteSeal?
    private(set) var isClosed = false
    var met: ((HonbakoRemoteHello) -> Void)?
    var received: ((HonbakoRemoteLetter) -> Void)?
    var closed: (() -> Void)?

    init(_ connection: NWConnection, identity: HonbakoRemoteIdentity, name: String, asks: Bool) {
        (self.connection, self.identity, self.name, self.asks) = (connection, identity, name, asks)
    }

    static var parameters: NWParameters {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.connectionTimeout = 5
        let parameters = NWParameters(tls: nil, tcp: options)
        parameters.prohibitedInterfaceTypes = [.cellular]
        return parameters
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                switch state {
                    case .ready: self?.greet()
                    case .failed, .cancelled, .waiting: self?.close()
                    default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func greet() {
        frame(HonbakoRemoteWire.data(HonbakoRemoteHello(key: identity.key.publicKey.rawRepresentation, once: once.publicKey.rawRepresentation, name: name)))
        listen()
    }

    func send(_ letter: HonbakoRemoteLetter) {
        guard let data = seal?.close(HonbakoRemoteWire.data(letter)) else { return }
        frame(data)
    }

    private func frame(_ data: Data) {
        let length = withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) }
        connection.send(content: length + data, completion: .contentProcessed { [weak self] error in
            if error != nil { MainActor.assumeIsolated { self?.close() } }
        })
    }

    private func listen() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, _ in
            MainActor.assumeIsolated {
                guard let self, let head, head.count == 4 else { self?.close(); return }
                let length = head.reduce(0) { $0 << 8 | Int($1) }
                guard length > 0, length <= Self.longest else { return self.close() }
                self.connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, _ in
                    MainActor.assumeIsolated {
                        guard let self, let body, body.count == length, self.take(body) else { self?.close(); return }
                        self.listen()
                    }
                }
            }
        }
    }

    private func take(_ data: Data) -> Bool {
        if seal == nil {
            guard let hello = HonbakoRemoteWire.read(HonbakoRemoteHello.self, data), hello.version == HonbakoRemoteHello.version,
                  let seal = HonbakoRemoteSeal(own: identity.key, once: once, theirs: hello, asks: asks) else { return false }
            self.seal = seal
            met?(hello)
            return !isClosed
        }
        guard let plain = seal?.open(data), let letter = HonbakoRemoteWire.read(HonbakoRemoteLetter.self, plain) else { return false }
        received?(letter)
        return true
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        closed?()
        (met, received, closed) = (nil, nil, nil)
    }
}
