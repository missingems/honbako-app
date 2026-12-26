import Combine
import Foundation

struct HonbakoInboxEntry: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case newChapters, newBook, sourceChange
    }

    let id: String
    let kind: Kind
    var date: Date
    let title: String
    var mangaIdentifier: MangaIdentifier?
    var chapterKeys: [String] = []
    var action: String?
}

@MainActor
final class HonbakoInbox: ObservableObject {
    static let shared = HonbakoInbox()

    static let maximumEntries = 200
    static let maximumAge: TimeInterval = 60 * 24 * 60 * 60

    @Published private(set) var entries: [HonbakoInboxEntry]
    @Published private(set) var seenAt: Date
    @Published private(set) var needsSourceSetup = false
    @Published private(set) var setupNoticeSeen: Bool

    private let defaults: UserDefaults
    private static let entriesKey = "Honbako.Inbox.entries"
    private static let seenAtKey = "Honbako.Inbox.seenAt"
    private static let setupSeenKey = "Honbako.Inbox.setupNoticeSeen"

    init(defaults: UserDefaults = .standard, now: Date = .now) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.entriesKey)
            .flatMap { try? JSONDecoder().decode([HonbakoInboxEntry].self, from: $0) } ?? []
        if let seen = defaults.object(forKey: Self.seenAtKey) as? Date {
            seenAt = seen
        } else {
            seenAt = now
            defaults.set(now, forKey: Self.seenAtKey)
        }
        setupNoticeSeen = defaults.bool(forKey: Self.setupSeenKey)
        prune(now: now)
    }

    var unseenEntries: Int { entries.filter { $0.date > seenAt }.count }

    var badgeCount: Int { unseenEntries + (needsSourceSetup && !setupNoticeSeen ? 1 : 0) }

    func isUnseen(_ entry: HonbakoInboxEntry) -> Bool { entry.date > seenAt }

    func recordChapters(_ summary: ChapterNotificationSummary, at date: Date = .now) {
        let id = summary.mangaIdentifier
        let known = Set(entries.filter { $0.kind == .newChapters && $0.mangaIdentifier == id }.flatMap(\.chapterKeys))
        let keys = summary.chapterKeys.filter { !known.contains($0) }
        guard !keys.isEmpty else { return }
        if let index = entries.firstIndex(where: { $0.kind == .newChapters && $0.mangaIdentifier == id && isUnseen($0) }) {
            var entry = entries.remove(at: index)
            entry.chapterKeys = (entry.chapterKeys + keys).sorted()
            entry.date = max(entry.date, date)
            insert(entry, now: date)
        } else {
            insert(.init(id: UUID().uuidString, kind: .newChapters, date: date, title: summary.mangaTitle,
                         mangaIdentifier: id, chapterKeys: keys.sorted()), now: date)
        }
    }

    func recordBook(_ id: MangaIdentifier, title: String, seen: Bool = false, at date: Date = .now) {
        guard !entries.contains(where: { $0.kind == .newBook && $0.mangaIdentifier == id }) else { return }
        insert(.init(id: UUID().uuidString, kind: .newBook, date: seen ? min(date, seenAt) : date, title: title,
                     mangaIdentifier: id), now: date)
    }

    func recordSourceChange(action: String, name: String, seen: Bool = false, at date: Date = .now) {
        insert(.init(id: UUID().uuidString, kind: .sourceChange, date: seen ? min(date, seenAt) : date, title: name,
                     action: action), now: date)
    }

    func markSeen(at date: Date = .now) {
        seenAt = max(seenAt, date)
        defaults.set(seenAt, forKey: Self.seenAtKey)
        if needsSourceSetup && !setupNoticeSeen {
            setupNoticeSeen = true
            defaults.set(true, forKey: Self.setupSeenKey)
        }
    }

    func clear() {
        entries = []
        save()
    }

    func setNeedsSourceSetup(_ needed: Bool) {
        guard needsSourceSetup != needed else { return }
        needsSourceSetup = needed
    }

    func refreshSourceSetup() async {
        #if HONBAKO_EXTERNAL_SOURCES
        guard HonbakoSourceScope.externalSourcesEnabled else { return setNeedsSourceSetup(false) }
        #if HONBAKO_JAVA_EXTENSIONS
        let repositories = JavaExtensionRuntime.isAvailable ? JavaExtensionRepositories.all().count : 0
        #else
        let repositories = 0
        #endif
        let servers = await SuwayomiExtensionStore.servers().count
        setNeedsSourceSetup(repositories == 0 && servers == 0)
        #else
        setNeedsSourceSetup(false)
        #endif
    }

    private func insert(_ entry: HonbakoInboxEntry, now: Date) {
        entries.insert(entry, at: 0)
        entries.sort { $0.date > $1.date }
        prune(now: now)
        save()
    }

    private func prune(now: Date) {
        let oldest = now.addingTimeInterval(-Self.maximumAge)
        entries.removeAll { $0.date < oldest }
        if entries.count > Self.maximumEntries { entries = Array(entries.prefix(Self.maximumEntries)) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.entriesKey) }
    }
}
