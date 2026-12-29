import Foundation
import HonbakoKit
import UIKit

@MainActor
final class ReadingSession {
    struct Place: Equatable {
        var pages: ClosedRange<Int>
        var height: Double?
    }

    struct Move {
        let turned: Bool
        let moved: Bool
    }

    struct Presence {
        let since = Date()
        var lastTurn: Date?
        var seen: Set<Int> = []

        var sitting: Sitting? {
            lastTurn == nil || seen.isEmpty ? nil : Sitting(start: since, end: Date(), pages: seen.count)
        }
    }

    static var saveDelay: Duration = .seconds(1.5)

    let source: HonbakoKit.Source?
    let manga: HonbakoKit.Manga
    private(set) var run: ChapterRun
    private(set) var chapter: HonbakoKit.Chapter
    private(set) var pages: [ChapterPage] = []
    private(set) var place: Place?
    private(set) var showsIndex = false

    private var askedStart: Int?
    private(set) var start: Int?

    var isOpening = false
    var isClosing = false
    private var isReading: Bool { !isOpening && !isClosing }

    private(set) var writing: Task<Void, Never>?
    private var nextWrite: Task<Void, Never>?
    private(set) var presence: Presence?
    private var hasNoBookmark = false
    private var isUnwritten = false
    private var isWhereItOpened = true
    private var finished: String?
    private var awaited: String?
    private var copies: [HonbakoKit.Chapter] = []

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter, start: Int?) {
        (self.source, self.manga, self.chapter, askedStart) = (source, manga, chapter, start)
        run = ChapterRun(manga.chapters ?? [], reading: chapter,
                         preferring: HonbakoChapterLanguage.persistedLanguage(mangaID: manga.identifier))
    }

    var page: Int { place?.pages.lowerBound ?? 0 }
    var lastTurn: Date? { presence?.lastTurn }
    var isPresent: Bool { presence != nil }
    var pageToReturnTo: Int { page > 0 ? page : max(1, start ?? askedStart ?? 1) }

    func identifier(of chapter: HonbakoKit.Chapter) -> ChapterIdentifier {
        .init(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
    }

    func findStart() async -> Int? {
        let target = chapter
        let asked = askedStart.flatMap { $0 > 0 ? $0 : nil }
        askedStart = nil
        let needsChapters = run.all.isEmpty
        var saved: Int?
        if needsChapters || asked == nil {
            let book = manga.identifier, id = identifier(of: target)
            let (kept, page) = await LibraryDatabase.shared.container.offMain { context in
                (needsChapters ? context.book(book).chapters.map { $0.asGiven() } : [],
                 HonbakoReaderHistorySnapshot.latest(chapterId: id, context: context)?.startPage)
            }
            guard !Task.isCancelled, chapter == target else { return nil }
            saved = page
            if needsChapters { run.add(kept, reading: target) }
        }
        start = asked ?? saved ?? -1
        return start
    }

    func enter(_ chapter: HonbakoKit.Chapter) -> Bool {
        guard chapter != self.chapter else { return false }
        leave()
        self.chapter = chapter
        (pages, place, start, showsIndex) = ([], nil, nil, false)
        (finished, awaited, copies) = (nil, nil, [])
        presence?.lastTurn = nil
        presence?.seen = []
        hasNoBookmark = true
        isWhereItOpened = false
        run.follow(chapter)
        return true
    }

    func refreshChapters() async -> Bool {
        let source = source, manga = manga
        let update = await HonbakoSourceUrgency.$current.withValue(.foreground) {
            try? await source?.refreshBook(manga: manga, needsDetails: false, needsChapters: true)
        }
        guard let listed = update?.chapters else { return false }
        run.add(listed, reading: chapter)
        return true
    }

    func take(_ chapters: [HonbakoKit.Chapter]) -> Bool {
        guard chapters.contains(where: { $0.key == chapter.key }) else { return false }
        run.replace(with: chapters, reading: chapter)
        return true
    }

    func choose(_ language: String?, from chapters: [HonbakoKit.Chapter]) {
        run.choose(language, from: chapters)
    }

    func neighbour(_ side: ChapterRun.Side, of chapter: HonbakoKit.Chapter) -> HonbakoKit.Chapter? {
        let settings = UserDefaults.standard
        let skips = settings.bool(forKey: "Reader.skipDuplicateChapters")
        let found = run.neighbour(side, of: chapter, skippingCopies: skips) { candidate in
            !candidate.locked || OfflineShelf.device.has(identifier(of: candidate))
        }
        if skips, settings.bool(forKey: "Reader.markDuplicateChapters"), chapter.key == self.chapter.key {
            copies += found.copies.filter { copy in !copies.contains { $0.key == copy.key } }
        }
        return found.chapter
    }

    func canFetch(_ chapter: HonbakoKit.Chapter) -> Bool {
        guard !chapter.locked, let source else { return false }
        return !HonbakoChapterAvailability.shared.isUnavailable(source: source, manga: manga, chapter: chapter)
    }

    func show(_ pages: [ChapterPage]) { self.pages = pages }

    func showIndex() { showsIndex = true }

    func move(to range: ClosedRange<Int>, height: Double?) -> Move? {
        guard range.lowerBound >= 1, range.lowerBound <= pages.count else { return nil }
        let next = Place(pages: range.lowerBound...min(range.upperBound, pages.count), height: height)
        let move = Move(turned: next.pages != place?.pages, moved: next != place)
        if move.moved { isUnwritten = true }
        if place != nil, move.moved { isWhereItOpened = false }
        (place, start, showsIndex) = (next, nil, false)
        return move
    }

    func read(after move: Move) {
        guard isReading, let place else { return }
        presence = presence ?? Presence()
        presence?.seen.formUnion(place.pages)
        if move.turned { presence?.lastTurn = Date() }
        if hasNoBookmark {
            hasNoBookmark = false
            write(leaving: false)
        } else if move.turned, nextWrite == nil {
            nextWrite = Task { [weak self] in
                try? await Task.sleep(for: Self.saveDelay)
                guard !Task.isCancelled, let self else { return }
                nextWrite = nil
                if !isClosing { write(leaving: false) }
            }
        }
    }

    func arrive() {
        guard presence == nil else { return }
        presence = Presence(seen: Set(place.map { Array($0.pages) } ?? []))
    }

    func leave() { write(leaving: true) }

    func end() {
        isClosing = true
        nextWrite?.cancel()
        nextWrite = nil
    }

    private func write(leaving: Bool) {
        nextWrite?.cancel()
        nextWrite = nil
        guard !isOpening, let place, !pages.isEmpty else { return }
        var sitting: Sitting?
        if leaving {
            sitting = presence?.sitting
            presence = nil
            guard isUnwritten || sitting != nil else { return }
        }
        isUnwritten = false
        guard !Choices.readsInPrivate.value else { return }
        let id = identifier(of: chapter), count = pages.count, view = isWhereItOpened ? place.pages : nil
        let time = HonbakoBackgroundTask("Save reading position")
        writeNext {
            await ReadingRecord.note(.init(page: place.pages.lowerBound, pages: count, height: place.height),
                                     in: id, sitting: sitting, isLeft: leaving, onlyOpenedAt: view)
            time.end()
        }
    }

    private func writeNext(_ work: @escaping @MainActor () async -> Void) {
        let prior = writing
        writing = Task {
            await prior?.value
            await work()
        }
    }

    var hasFinished: Bool { finished == chapter.key || awaited == chapter.key }

    var standing: HonbakoChapterPageListCache.Standing? {
        guard let source,
              let standing = HonbakoChapterPageListCache.shared.standing(of: .init(source: source, manga: manga, chapter: chapter))
        else { return nil }
        if case .changed(let change) = standing, !change.isShown(by: pages) { return nil }
        return standing
    }

    func finish() {
        guard isReading, place != nil, !hasFinished, !Choices.readsInPrivate.value else { return }
        var end = HonbakoChapterFinish(manga: manga.identifier, chapter: chapter, duplicates: copies, all: run.all)
        switch standing {
        case nil: write(end)
        case .changed(let change): if change.endIsShown { write(end) }
        case .asking(let answer):
            end.date = Date()
            awaited = chapter.key
            Task { [weak self, end] in
                let endIsShown = await answer.value.endIsShown
                if let self, awaited == end.chapter.key { awaited = nil }
                guard endIsShown, !Choices.readsInPrivate.value else { return }
                guard let self else { return await end.record() }
                write(end)
            }
        }
    }

    private func write(_ end: HonbakoChapterFinish) {
        if end.chapter.key == chapter.key { finished = end.chapter.key }
        HonbakoRatingPrompt.shared.chapterFinished()
        writeNext { await end.record() }
        if Choices.clearsFinishedChapters.value { ReadDownloads.add(identifier(of: end.chapter)) }
    }
}

@MainActor
enum ReadDownloads {
    private static let key = "Data.chaptersToBeDeleted"

    private static var waiting: [ChapterIdentifier] {
        get { UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([ChapterIdentifier].self, from: $0) } ?? [] }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    static weak var reader: UIViewController?

    static func clear(_ chapters: [ChapterIdentifier]) async {
        chapters.forEach(add)
        if reader == nil { await clear()?.value }
    }

    static func add(_ chapter: ChapterIdentifier) {
        if !waiting.contains(chapter) { waiting.append(chapter) }
    }

    @discardableResult
    static func clear() -> Task<Void, Never>? {
        let chapters = waiting
        guard !chapters.isEmpty else { return nil }
        return Task {
            await OfflineKeeper.shared.remove(chapters)
            waiting.removeAll(where: chapters.contains)
        }
    }
}
