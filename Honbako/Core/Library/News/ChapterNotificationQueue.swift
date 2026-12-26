import HonbakoKit
import CryptoKit
import Foundation

struct ChapterNotificationSummary: Codable, Equatable, Sendable {
    let mangaIdentifier: MangaIdentifier
    let mangaTitle: String
    let chapterKeys: [String]
    var queuedAt: Date?

    var chapterCount: Int { chapterKeys.count }

    var chapterIdentifiers: [ChapterIdentifier] {
        chapterKeys.map {
            .init(sourceKey: mangaIdentifier.sourceKey, mangaKey: mangaIdentifier.mangaKey, chapterKey: $0)
        }
    }

    func with(chapterKeys: [String]) -> Self {
        .init(mangaIdentifier: mangaIdentifier, mangaTitle: mangaTitle, chapterKeys: chapterKeys, queuedAt: queuedAt)
    }

    static let combinedNotificationIdentifier = "newChapters.summary"

    static func notificationIdentifier(for manga: MangaIdentifier) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = (try? encoder.encode(manga)) ?? Data()
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "newChapters.series.\(hash)"
    }
}

struct ChapterNotificationQueue: Codable, Sendable {
    static let pendingLifetime: TimeInterval = 48 * 60 * 60

    private(set) var pending: [ChapterNotificationSummary] = []
    private(set) var delivered: [ChapterIdentifier] = []

    mutating func enqueue(_ summaries: [ChapterNotificationSummary], at date: Date = .now) {
        let deliveredKeys = Set(delivered)
        for summary in summaries {
            let keys = summary.chapterIdentifiers.filter { !deliveredKeys.contains($0) && !$0.chapterKey.isEmpty }.map(\.chapterKey)
            guard !keys.isEmpty else { continue }
            if let index = pending.firstIndex(where: { $0.mangaIdentifier == summary.mangaIdentifier }) {
                pending[index] = .init(
                    mangaIdentifier: summary.mangaIdentifier,
                    mangaTitle: summary.mangaTitle,
                    chapterKeys: Array(Set(pending[index].chapterKeys + keys)).sorted(),
                    queuedAt: date
                )
            } else {
                pending.append(.init(
                    mangaIdentifier: summary.mangaIdentifier,
                    mangaTitle: summary.mangaTitle,
                    chapterKeys: Array(Set(keys)).sorted(),
                    queuedAt: date
                ))
            }
        }
    }

    mutating func markDelivered(_ summaries: [ChapterNotificationSummary]) {
        let identifiers = Set(summaries.flatMap(\.chapterIdentifiers))
        let previous = Set(delivered)
        delivered.append(contentsOf: identifiers.subtracting(previous).sorted {
            [$0.sourceKey, $0.mangaKey, $0.chapterKey].lexicographicallyPrecedes([$1.sourceKey, $1.mangaKey, $1.chapterKey])
        })
        delivered = Array(delivered.suffix(10_000))
        pending = pending.compactMap { summary in
            let keys = summary.chapterIdentifiers.filter { !identifiers.contains($0) }.map(\.chapterKey)
            guard !keys.isEmpty else { return nil }
            return summary.with(chapterKeys: keys)
        }
    }

    mutating func discard(mangaIdentifier: MangaIdentifier) {
        pending.removeAll { $0.mangaIdentifier == mangaIdentifier }
    }

    @discardableResult
    mutating func keep(chapterKeys: [String], for mangaIdentifier: MangaIdentifier) -> Bool {
        guard let index = pending.firstIndex(where: { $0.mangaIdentifier == mangaIdentifier }) else { return false }
        let kept = Set(chapterKeys)
        let keys = pending[index].chapterKeys.filter(kept.contains)
        guard keys.count != pending[index].chapterKeys.count else { return false }
        if keys.isEmpty { pending.remove(at: index) } else { pending[index] = pending[index].with(chapterKeys: keys) }
        return true
    }

    @discardableResult
    mutating func prune(now: Date, lifetime: TimeInterval = ChapterNotificationQueue.pendingLifetime) -> Bool {
        var changed = false
        pending = pending.compactMap { summary in
            guard let queuedAt = summary.queuedAt else {
                changed = true
                var dated = summary
                dated.queuedAt = now
                return dated
            }
            guard now.timeIntervalSince(queuedAt) <= lifetime else {
                changed = true
                return nil
            }
            return summary
        }
        return changed
    }

    mutating func clearPending() {
        pending.removeAll()
    }
}

enum ChapterNotificationPolicy {
    static func matchesFilters(
        _ chapter: HonbakoKit.Chapter,
        languageFilter: String?,
        scanlatorFilter: [String]
    ) -> Bool {
        guard languageFilter == nil || chapter.language == languageFilter else { return false }
        guard !scanlatorFilter.isEmpty else { return true }
        guard let scanlators = chapter.scanlators, !scanlators.isEmpty else {
            return scanlatorFilter.contains("")
        }
        return scanlatorFilter.contains(where: scanlators.contains)
    }

    static func eligibleChapterKeys(
        _ chapters: [HonbakoKit.Chapter],
        hasExistingChapters: Bool,
        languageFilter: String?,
        scanlatorFilter: [String]
    ) -> [String] {
        guard hasExistingChapters else { return [] }
        return Array(Set(chapters.filter { chapter in
            !chapter.locked
                && matchesFilters(chapter, languageFilter: languageFilter, scanlatorFilter: scanlatorFilter)
        }.map(\.key))).sorted()
    }
}
