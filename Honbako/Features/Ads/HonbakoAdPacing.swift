import Foundation

struct HonbakoAdPacing: Codable, Equatable {
    static let chaptersPerAd = 3
    static let shortestGap: TimeInterval = 5 * 60
    static let storageKey = "Honbako.Ads.Pacing.v1"

    private(set) var ends = 0
    private(set) var lastAd: Date?

    func isDue(at now: Date = .now) -> Bool {
        guard ends + 1 >= Self.chaptersPerAd else { return false }
        return lastAd.map { abs(now.timeIntervalSince($0)) >= Self.shortestGap } ?? true
    }

    mutating func chapterEnded() { ends = min(ends + 1, Self.chaptersPerAd) }

    mutating func showedAd(at now: Date = .now) {
        ends = 0
        lastAd = now
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}
