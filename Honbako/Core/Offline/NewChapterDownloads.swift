import CoreData
import Foundation
import HonbakoKit

actor NewChapterDownloads {
    static let shared = NewChapterDownloads(shelf: .device, keeper: .shared)

    static let most = 10

    struct Record: Codable, Equatable, Sendable {
        var known: Set<String>?
        var saved: Set<String> = []

        func leaving(_ chapters: Set<String>) -> Self {
            known.map { Self(known: $0.union(chapters), saved: saved.subtracting(chapters)) } ?? self
        }
    }

    private struct Line: Codable { let book: MangaIdentifier, record: Record }

    private let shelf: OfflineShelf, keeper: OfflineKeeper
    private let allowed: @Sendable () async -> Bool
    private lazy var records = open()

    init(shelf: OfflineShelf, keeper: OfflineKeeper, allowed: @escaping @Sendable () async -> Bool = { await HonbakoProStore.shared.hasPro }) {
        (self.shelf, self.keeper, self.allowed) = (shelf, keeper, allowed)
    }

    func isOn(_ book: MangaIdentifier) -> Bool { records[book] != nil }

    func turn(_ on: Bool, for book: MangaIdentifier) async {
        guard on != isOn(book) else { return }
        guard on else {
            records[book] = nil
            save()
            return await keeper.stopNew(of: book)
        }
        records[book] = Record()
        save()
        let chapters = await Stored.of(book)?.chapters ?? []
        guard records[book] == Record(), !chapters.isEmpty else { return }
        records[book]?.known = Set(chapters.map(\.key))
        save()
    }

    func keep(_ chapters: [HonbakoKit.Chapter], of book: HonbakoKit.Manga) async {
        guard await allowed() else { return }
        if let record = records[book.identifier] {
            let left = record.leaving(Set(chapters.map(\.key)))
            records[book.identifier] = left
            if left != record { save() }
        }
        await keeper.keep(chapters, of: book)
    }

    func settle(_ book: HonbakoKit.Manga) async {
        let id = book.identifier
        guard let record = records[id], await allowed(), let stored = await Stored.of(id) else { return }
        let listed = await keeper.listed(of: id)
        let plan = NewChapterPlan(record, stored: stored, listed: listed, most: Self.most) {
            shelf.has(.init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: $0))
        }
        guard !Task.isCancelled, records[id] == record else { return }
        if !plan.stopped.isEmpty { await keeper.stopNew(of: id, only: plan.stopped) }
        if !plan.fetched.isEmpty { await keeper.keep(plan.fetched, of: book, byItself: true) }
        let asked = (records[id]?.known ?? []).subtracting(record.known ?? [])
        guard records[id] == record.leaving(asked) else { return await keeper.stopNew(of: id) }
        let settled = plan.record.leaving(asked)
        if settled != records[id] {
            records[id] = settled
            save()
        }
        await ReadDownloads.clear(plan.cleared.filter { !asked.contains($0) }.map { .init(sourceKey: id.sourceKey, mangaKey: id.mangaKey, chapterKey: $0) })
    }

    private var file: URL { shelf.root.appendingPathComponent(".new-chapters.json") }

    private func open() -> [MangaIdentifier: Record] {
        let lines = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Line].self, from: $0) } ?? []
        return Dictionary(lines.map { ($0.book, $0.record) }) { first, _ in first }
    }

    private func save() {
        do {
            shelf.root.makeFolder()
            try JSONEncoder().encode(records.map { Line(book: $0, record: $1) }).write(to: file, options: .atomic)
        } catch { AppLog.problem("The books whose new chapters are kept weren't saved: \(error)") }
    }
}

extension NewChapterDownloads {
    struct Stored: Sendable {
        var chapters: [HonbakoKit.Chapter]
        var shown: Set<String>
        var finished: Set<String> = []
        var team: Set<String> = []

        static func of(_ book: MangaIdentifier) async -> Self? {
            await LibraryDatabase.shared.container.offMain { context in
                let stored = context.book(book)
                guard stored.isOnShelf else { return nil }
                let view = stored.view, marks = stored.newestBookmarks
                let listed = view.order.sorted(stored.chapters.map { $0.asGiven() })
                let chapters = Array(view.order.isAscending ? listed : listed.reversed())
                let last = marks.values.filter { $0.dateRead != nil }.max { ($0.dateRead ?? .distantPast) < ($1.dateRead ?? .distantPast) }?.chapterId
                return Self(
                    chapters: chapters,
                    shown: Set(chapters.filter {
                        ChapterNotificationPolicy.matchesFilters($0, languageFilter: view.language, scanlatorFilter: view.groups)
                    }.map(\.key)),
                    finished: Set(marks.filter(\.value.completed).keys),
                    team: Set(chapters.first { $0.key == last }?.scanlators ?? [])
                )
            }
        }
    }
}

struct NewChapterPlan {
    private(set) var record: NewChapterDownloads.Record
    private(set) var fetched: [HonbakoKit.Chapter] = []
    private(set) var cleared: [String] = []
    private(set) var stopped: Set<String> = []

    init(_ before: NewChapterDownloads.Record, stored: NewChapterDownloads.Stored, listed: [String: OfflineState], most: Int,
         has: (String) -> Bool) {
        record = before
        guard !stored.chapters.isEmpty else { return }
        var known = before.known ?? []
        if known.isDisjoint(with: stored.chapters.map(\.key)) {
            record = .init(known: Set(stored.chapters.map(\.key)))
            return
        }
        var here: [HonbakoKit.Chapter] = [], wanted: [HonbakoKit.Chapter] = [], underway = 0
        for chapter in stored.chapters where !known.contains(chapter.key) && !chapter.locked && stored.shown.contains(chapter.key) {
            let key = chapter.key, isMine = before.saved.contains(key), state = listed[key]
            if has(key) {
                if isMine { here.append(chapter) } else { known.insert(key) }
            } else if stored.finished.contains(key) || isMine && state == nil {
                known.insert(key)
                if isMine, state != nil { stopped.insert(key) }
            } else if state == nil || state == .failed && isMine {
                wanted.append(chapter)
            } else if isMine { underway += 1 }
        }

        let others = stored.chapters.filter { known.contains($0.key) || listed[$0.key] != nil && listed[$0.key] != .failed } + here
        var chosen: [HonbakoKit.Chapter] = []
        for chapter in wanted {
            if others.contains(where: chapter.isCopy) {
                known.insert(chapter.key)
            } else if let place = chosen.firstIndex(where: chapter.isCopy) {
                let isPreferred = !stored.team.isDisjoint(with: chapter.scanlators ?? [])
                    && stored.team.isDisjoint(with: chosen[place].scanlators ?? [])
                known.insert(isPreferred ? chosen[place].key : chapter.key)
                if isPreferred { chosen[place] = chapter }
            } else { chosen.append(chapter) }
        }

        let room = max(0, most - here.count - underway)
        cleared = here.map(\.key).filter(stored.finished.contains).prefix(max(0, chosen.count - room)).map(\.self)
        fetched = Array(chosen.prefix(room + cleared.count))
        known.formUnion(cleared)
        record = .init(known: known, saved: before.saved.subtracting(known).union(fetched.map(\.key)))
    }
}
