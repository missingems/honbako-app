import Foundation

struct ReadingPlace: Codable, Equatable, Sendable {
    var page: Int
    var isFinished: Bool
    var at: Date?

    static let finished = Self(page: 0, isFinished: true)
    static let notBegun = Self(page: 0, isFinished: false)

    private enum CodingKeys: String, CodingKey { case page, isFinished = "completed", at = "date" }
}

struct ServerSeries: Hashable, Sendable {
    let source, id: String

    var link: String { source + "|" + id }

    init(source: String, id: String) { (self.source, self.id) = (source, id) }

    init?(link: String) {
        let halves = link.components(separatedBy: "|")
        guard halves.count == 2, !halves.contains("") else { return nil }
        self.init(source: halves[0], id: halves[1])
    }
}

protocol ServerMemory: Sendable {
    func find() async throws
    func places() async throws -> [String: ReadingPlace]
    func keep(_ place: ReadingPlace, in chapter: String) async throws
    func markRead(upTo number: Float) async throws
}

enum ServerMemoryError: Error { case badID, signedOut }

enum OwnServer: String, CaseIterable, Sendable {
    case komga, kavita, suwayomi

    init?(source: String) {
        guard let kind = Self.allCases.first(where: { source.hasPrefix($0.rawValue) }) else { return nil }
        self = kind
    }

    static func sharesPlaces(_ source: String) -> Bool {
        ![source, key(of: source)].contains { UserDefaults.standard.bool(forKey: switchKey(of: $0)) }
    }

    static func switchKey(of source: String) -> String { source + ".disableTracking" }

    static func key(of source: String) -> String {
        source.range(of: ".src.").map { String(source[..<$0.lowerBound]) } ?? source
    }

    func memory(of series: ServerSeries) -> any ServerMemory {
        switch self {
        case .komga: KomgaMemory(series: series)
        case .kavita: KavitaMemory(series: series)
        case .suwayomi: SuwayomiMemory(series: series)
        }
    }
}
