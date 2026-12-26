@testable import Honbako
import Foundation
import Testing

struct HonbakoRatingPromptTests {
    private let start = Date(timeIntervalSince1970: 2_000_000_000)
    private let day: TimeInterval = 86_400

    private func reader(chapters: Int) -> HonbakoRatingPacing {
        var pacing = HonbakoRatingPacing()
        for _ in 0..<chapters { pacing.chapterFinished(at: start) }
        return pacing
    }

    @Test("Nobody is asked before five chapters, or on their first day")
    func first() {
        #expect(!HonbakoRatingPacing().isDue(version: "1.0.2", at: start))
        #expect(!reader(chapters: 4).isDue(version: "1.0.2", at: start.addingTimeInterval(9 * day)))
        #expect(!reader(chapters: 9).isDue(version: "1.0.2", at: start))
        #expect(reader(chapters: 5).isDue(version: "1.0.2", at: start.addingTimeInterval(day)))
    }

    @Test("Asked again only in a later version, months on, after more chapters")
    func again() {
        var pacing = reader(chapters: 5)
        let asked = start.addingTimeInterval(day), later = asked.addingTimeInterval(HonbakoRatingPacing.shortestGap)
        pacing.asked(version: "1.0.2", at: asked)
        #expect(!pacing.isDue(version: "1.0.3", at: later), "No chapters since")
        for _ in 0..<5 { pacing.chapterFinished(at: later) }
        #expect(!pacing.isDue(version: "1.0.2", at: later))
        #expect(!pacing.isDue(version: "1.0.3", at: later.addingTimeInterval(-day)))
        #expect(pacing.isDue(version: "1.0.3", at: later))
    }

    @Test("Remembered between launches")
    func remembered() throws {
        let name = "HonbakoRatingPromptTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let pacing = reader(chapters: 3)
        pacing.save(to: defaults)
        #expect(HonbakoRatingPacing.load(from: defaults) == pacing)
    }
}
