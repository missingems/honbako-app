import Foundation

@MainActor
enum HonbakoReadableOpeningResolver {
    static func resolve(
        _ choices: [HonbakoReaderOpeningPolicy.Choice], maximumProbes: Int = 12,
        state: (HonbakoReaderOpeningPolicy.Choice) -> HonbakoChapterAvailability.State,
        probe: (HonbakoReaderOpeningPolicy.Choice) async throws -> Bool
    ) async throws -> HonbakoReaderOpeningPolicy.Choice? {
        var attempted: Set<String> = []
        var probes = 0
        for choice in choices {
            try Task.checkCancellation()
            guard attempted.insert(choice.chapterKey).inserted else { continue }
            switch state(choice) {
            case .available: return choice
            case .unavailable: continue
            case .unknown: break
            }
            guard probes < max(0, maximumProbes) else { continue }
            probes += 1
            if try await probe(choice) { return choice }
        }
        return nil
    }
}
