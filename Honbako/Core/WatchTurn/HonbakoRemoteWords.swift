import Foundation

struct HonbakoRemoteDevice: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case phone, pad, mac, vision }

    var id: String
    var name: String
    var kind: Kind

    static let phone = Self(id: "phone", name: "iPhone", kind: .phone)

    var symbol: String {
        switch kind {
            case .phone: "iphone"
            case .pad: "ipad"
            case .mac: "laptopcomputer"
            case .vision: "vision.pro"
        }
    }
}

struct HonbakoRemoteBook: Codable, Identifiable, Hashable, Sendable {
    var source: String
    var manga: String
    var title: String
    var detail: String?
    var share: Double?
    var id: String { source + "\u{0}" + manga }
}

struct HonbakoRemoteSource: Codable, Identifiable, Hashable, Sendable {
    var id: String
    var name: String
}

struct HonbakoRemoteShelf: Codable, Equatable, Sendable {
    static let stretch = 20
    static let coverSize = 40_000

    var total: Int
    var from: Int
    var books: [HonbakoRemoteBook]
    var sources: [HonbakoRemoteSource]
}

enum HonbakoRemoteAsk: Codable, Equatable, Sendable {
    case devices(search: Bool)
    case place
    case page(Data)
    case shelf(source: String?, from: Int)
    case cover(source: String, manga: String)
    case open(source: String, manga: String)
}

enum HonbakoRemoteAnswer: Codable, Equatable, Sendable {
    case devices([HonbakoRemoteDevice], mayNotSearch: Bool)
    case place(HonbakoRemotePlace)
    case page(taken: Bool)
    case shelf(HonbakoRemoteShelf)
    case cover(Data?)
    case opening
    case behind
    case asking
    case refused
    case unreachable
}

struct HonbakoRemotePlace: Codable, Equatable, Sendable {
    var state: String
    var page: Int
    var pages: Int
    var nextIsLeft: Bool

    init(_ place: HonbakoWatchPlace) {
        (state, page, pages, nextIsLeft) = (place.state.rawValue, place.page, place.pages, place.nextIsLeft)
    }

    var place: HonbakoWatchPlace {
        .init(state: .init(rawValue: state) ?? .noBook, page: page, pages: pages, nextIsLeft: nextIsLeft)
    }
}

struct HonbakoRemoteCall: Codable, Equatable, Sendable {
    static let entry = "remote"

    var device: String
    var ask: HonbakoRemoteAsk
}

enum HonbakoRemoteWire {
    static func data(_ value: some Encodable) -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return (try? encoder.encode(value)) ?? Data()
    }

    static func read<Value: Decodable>(_ type: Value.Type, _ data: Data) -> Value? {
        try? PropertyListDecoder().decode(type, from: data)
    }
}
