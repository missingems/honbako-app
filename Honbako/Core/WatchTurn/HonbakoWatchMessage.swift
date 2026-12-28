import Foundation

struct HonbakoWatchMessage: Equatable, Sendable {
    enum Kind: UInt8, Sendable {
        case began = 1, moved, ended, cancelled
        case next
        case left, right

        var isSure: Bool { self != .began && self != .moved && self != .cancelled }
        var isPress: Bool { self == .next || self == .left || self == .right }
    }

    var kind: Kind
    var drag: UInt32
    var order: UInt32
    var travel: Double = 0
    var speed: Double = 0

    static let version: UInt8 = 2
    private static let size = 18

    var data: Data {
        var data = Data([Self.version, kind.rawValue])
        for word in [drag, order, Float(travel).bitPattern, Float(speed).bitPattern] {
            withUnsafeBytes(of: word.littleEndian) { data.append(contentsOf: $0) }
        }
        return data
    }

    init(kind: Kind, drag: UInt32, order: UInt32, travel: Double = 0, speed: Double = 0) {
        self.kind = kind
        self.drag = drag
        self.order = order
        self.travel = travel
        self.speed = speed
    }

    init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count == Self.size, bytes[0] == Self.version, let kind = Kind(rawValue: bytes[1]) else { return nil }
        func word(_ index: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(bytes[2 + index * 4 + $1]) << (8 * UInt32($1)) }
        }
        let travel = Float(bitPattern: word(2)), speed = Float(bitPattern: word(3))
        guard travel.isFinite, speed.isFinite else { return nil }
        self.init(kind: kind, drag: word(0), order: word(1),
                  travel: Double(min(2, max(-2, travel))), speed: Double(min(20, max(-20, speed))))
    }
}

struct HonbakoWatchPlace: Equatable, Sendable {
    enum State: String, Sendable {
        case open, noBook
        case away
        case off
    }

    var state: State
    var page = 0
    var pages = 0
    var nextIsLeft = false
    var version = Int(HonbakoWatchMessage.version)

    static let closed = Self(state: .noBook), away = Self(state: .away), off = Self(state: .off)
    static let question = "place"

    var isOpen: Bool { state == .open }
    var values: [String: Any] { ["state": state.rawValue, "page": page, "pages": pages, "nextIsLeft": nextIsLeft, "version": version] }

    init(state: State = .open, page: Int = 0, pages: Int = 0, nextIsLeft: Bool = false) {
        self.state = state
        self.page = page
        self.pages = pages
        self.nextIsLeft = nextIsLeft
    }

    init?(values: [String: Any]) {
        guard let state = (values["state"] as? String).flatMap(State.init) else { return nil }
        self.init(state: state, page: values["page"] as? Int ?? 0, pages: values["pages"] as? Int ?? 0,
                  nextIsLeft: values["nextIsLeft"] as? Bool ?? false)
        version = values["version"] as? Int ?? 0
    }
}

enum HonbakoWatchWait: Equatable, Sendable {
    case looking, outOfReach, unheard, off, noBook, away, otherVersion

    static func reason(place: HonbakoWatchPlace?, isReachable: Bool?) -> Self? {
        guard let isReachable else { return .looking }
        guard isReachable else { return .outOfReach }
        if let place, place.version != Int(HonbakoWatchMessage.version) { return .otherVersion }
        return switch place?.state {
            case .open: nil
            case .noBook: .noBook
            case .away: .away
            case .off: .off
            case nil: .unheard
        }
    }

    func words(app: String) -> String {
        switch self {
            case .looking: String(localized: "Looking for your iPhone")
            case .outOfReach: String(localized: "iPhone out of reach")
            case .unheard: String(localized: "Nothing from your iPhone yet. Open a book in \(app).")
            case .off: String(localized: "Switched off. On your iPhone, open a book, then Reading Options, More, Turn Pages with Apple Watch.")
            case .noBook: String(localized: "Open a book in \(app) on your iPhone")
            case .away: String(localized: "Go back to your book on your iPhone")
            case .otherVersion: String(localized: "Update \(app) on your iPhone and Apple Watch")
        }
    }

    var symbol: String {
        switch self {
            case .looking, .outOfReach, .unheard: "iphone"
            case .otherVersion: "arrow.down.circle"
            case .off: "switch.2"
            case .noBook, .away: "book.closed"
        }
    }
}
