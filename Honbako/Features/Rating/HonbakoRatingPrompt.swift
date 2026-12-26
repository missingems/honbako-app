import StoreKit
import UIKit

struct HonbakoRatingPacing: Codable, Equatable {
    static let chapters = 5
    static let shortestGap: TimeInterval = 120 * 24 * 60 * 60
    static let storageKey = "Honbako.Rating.Pacing.v1"

    private(set) var ends = 0
    private(set) var firstEnd: Date?
    private(set) var lastAsked: Date?
    private(set) var lastVersion: String?

    mutating func chapterFinished(at now: Date = .now) {
        ends = min(ends + 1, Self.chapters)
        firstEnd = firstEnd ?? now
    }

    func isDue(version: String, at now: Date = .now, calendar: Calendar = .current) -> Bool {
        guard ends >= Self.chapters, let firstEnd, !calendar.isDate(firstEnd, inSameDayAs: now) else { return false }
        guard let lastAsked else { return true }
        return lastVersion != version && now.timeIntervalSince(lastAsked) >= Self.shortestGap
    }

    mutating func asked(version: String, at now: Date = .now) {
        ends = 0
        lastAsked = now
        lastVersion = version
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? .init()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.storageKey) }
    }
}

@MainActor
final class HonbakoRatingPrompt {
    static let shared = HonbakoRatingPrompt()

    private var finishedInThisBook = false

    func chapterFinished() {
        var pacing = HonbakoRatingPacing.load()
        pacing.chapterFinished()
        pacing.save()
        finishedInThisBook = true
    }

    func bookClosed(over controller: UIViewController, isQuiet: @escaping @MainActor () -> Bool) {
        guard finishedInThisBook else { return }
        finishedInThisBook = false
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard HonbakoRatingPacing.load().isDue(version: version) else { return }
        Task { [weak controller] in
            try? await Task.sleep(for: .seconds(1))
            guard let controller, controller.presentedViewController == nil, isQuiet(),
                  let scene = controller.view.window?.windowScene, scene.activationState == .foregroundActive else { return }
            var pacing = HonbakoRatingPacing.load()
            pacing.asked(version: version)
            pacing.save()
            AppStore.requestReview(in: scene)
        }
    }
}
