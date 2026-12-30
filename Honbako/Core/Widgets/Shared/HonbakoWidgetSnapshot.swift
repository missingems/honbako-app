#if HONBAKO_APP || HONBAKO_WIDGET_EXTENSION
import Foundation
import UIKit

struct HonbakoWidgetSnapshot: Codable, Equatable, Sendable {
    static let groupID = "group.com.missingems.honbaku.widgets"
    static let fileName = "widgets-v1.json"
    static let resumeKind = "Honbako.Resume"
    static let timeKind = "Honbako.ReadingTime"
    static let updatesKind = "Honbako.Updates"
    static let shelfKind = "Honbako.Shelf"
    static let shelfCount = 12

    var generatedAt: Date
    var proExpiresAt: Date?
    var resume: Book?
    var updates: [Book]
    var readingDays: [ReadingDay]
    var libraryCheckedAt: Date?
    var shelf: [Book]?

    struct Book: Codable, Equatable, Identifiable, Sendable {
        var sourceID: String
        var mangaID: String
        var title: String
        var chapter: String?
        var page: Int?
        var totalPages: Int?
        var coverFile: String?
        var updateCount = 0
        var chapterKey: String?
        var binding: Binding?
        var id: String { sourceID + "\u{0}" + mangaID }
        var resumeURL: URL? { HonbakoWidgetSnapshot.resumeURL(source: sourceID, manga: mangaID) }
        var chapterURL: URL? {
            HonbakoWidgetSnapshot.resumeURL(source: sourceID, manga: mangaID, chapter: chapterKey)
        }
        var progress: Double? {
            guard let page, let totalPages, totalPages > 0 else { return nil }
            return min(1, max(0, Double(page) / Double(totalPages)))
        }
    }

    struct Binding: Codable, Equatable, Hashable, Sendable {
        var isHardback = false
        var spineOnRight = false
        var body: String?

        static let ordinary = Self(body: "paperback-160-left")

        static let tile = CGSize(width: 112, height: 168)
        static let clothShare: CGFloat = 0.107
        static func margin(_ height: CGFloat) -> UIEdgeInsets {
            let side = max(24, (height * 0.12).rounded(.up))
            return UIEdgeInsets(top: 10, left: side, bottom: max(20, (height * 0.09).rounded(.up)), right: side)
        }

        var print: CGRect {
            let share = isHardback ? Self.clothShare : 0, tile = Self.tile
            return CGRect(x: spineOnRight ? 0 : tile.width * share, y: tile.height * share,
                          width: tile.width * (1 - share), height: tile.height * (1 - share))
        }

        static func file(_ body: String, dark: Bool) -> String { body + (dark ? "-dark.png" : "-light.png") }
    }

    struct ReadingDay: Codable, Equatable, Sendable {
        var date: Date
        var seconds: TimeInterval
    }

    static var empty: Self {
        .init(generatedAt: .distantPast, resume: nil, updates: [], readingDays: [])
    }

    static let proGracePeriod: TimeInterval = 3 * 86_400

    static func hasPro(expiresAt: Date?, at date: Date) -> Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSince(date) > -proGracePeriod
    }

    var proLockDate: Date? {
        proExpiresAt.flatMap { $0 == .distantFuture ? nil : $0.addingTimeInterval(Self.proGracePeriod) }
    }

    func hasPro(at date: Date) -> Bool { Self.hasPro(expiresAt: proExpiresAt, at: date) }

    func timelineDates(now: Date, midnights: Bool = true, calendar: Calendar = .current) -> [Date] {
        var dates = [now]
        let today = calendar.startOfDay(for: now)
        for day in 1...7 where midnights {
            if let midnight = calendar.date(byAdding: .day, value: day, to: today) { dates.append(midnight) }
        }
        if let lock = proLockDate, lock > now { dates.append(lock) }
        return Array(Set(dates)).sorted()
    }

    func secondsRead(on date: Date, calendar: Calendar = .current) -> TimeInterval {
        readingDays.filter { calendar.isDate($0.date, inSameDayAs: date) }.reduce(0) { $0 + max(0, $1.seconds) }
    }

    static func readingDays(sessions: [(start: Date, end: Date)], now: Date,
                            calendar: Calendar = .current) -> [ReadingDay] {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -6, to: today) else { return [] }
        var totals: [Date: TimeInterval] = [:]
        for session in sessions {
            var cursor = max(start, session.start)
            let end = min(now, session.end)
            guard end > cursor else { continue }
            while cursor < end {
                let day = calendar.startOfDay(for: cursor)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > cursor else { break }
                let boundary = min(next, end)
                totals[day, default: 0] += boundary.timeIntervalSince(cursor)
                cursor = boundary
            }
        }
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            return ReadingDay(date: day, seconds: totals[day, default: 0])
        }
    }

    static func resumeURL(source: String, manga: String, chapter: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = "honbako"
        components.host = "widget"
        components.path = "/resume"
        components.queryItems = [.init(name: "source", value: source), .init(name: "manga", value: manga)]
        if let chapter, !chapter.isEmpty { components.queryItems?.append(.init(name: "chapter", value: chapter)) }
        return components.url
    }

    static func resumeTarget(from url: URL) -> (source: String, manga: String, chapter: String?)? {
        guard url.scheme == "honbako", url.host == "widget", url.path == "/resume",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = components.queryItems ?? []
        guard items.filter({ $0.name == "source" }).count == 1,
              items.filter({ $0.name == "manga" }).count == 1,
              let source = items.first(where: { $0.name == "source" })?.value,
              let manga = items.first(where: { $0.name == "manga" })?.value,
              !source.isEmpty, !manga.isEmpty, source.utf8.count <= 2048, manga.utf8.count <= 4096 else { return nil }
        let chapters = items.filter { $0.name == "chapter" }.compactMap(\.value)
        let chapter = chapters.count == 1 && !chapters[0].isEmpty && chapters[0].utf8.count <= 4096 ? chapters[0] : nil
        return (source, manga, chapter)
    }

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    static func read(from directory: URL? = containerURL) -> Self {
        guard let directory, let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)),
              data.count < 1_000_000,
              let snapshot = try? JSONDecoder().decode(Self.self, from: data) else { return .empty }
        return snapshot
    }

    static func coverURL(file: String?, directory: URL? = containerURL) -> URL? {
        guard let directory, let file, file.hasSuffix(".jpg"),
              !file.contains("/"), !file.contains("\\"), !file.contains("..") else { return nil }
        return directory.appendingPathComponent("covers", isDirectory: true).appendingPathComponent(file)
    }

    static func bodyURL(file: String?, directory: URL? = containerURL) -> URL? {
        guard let directory, let file, file.hasSuffix(".png"),
              !file.contains("/"), !file.contains("\\"), !file.contains("..") else { return nil }
        return directory.appendingPathComponent("bindings", isDirectory: true).appendingPathComponent(file)
    }

    func removingLockedData(at date: Date) -> Self {
        guard !hasPro(at: date) else { return self }
        var result = self
        result.updates = []
        result.readingDays = []
        result.shelf = shelf?.map { book in
            var book = book
            book.updateCount = 0
            return book
        }
        return result
    }
}

#endif
