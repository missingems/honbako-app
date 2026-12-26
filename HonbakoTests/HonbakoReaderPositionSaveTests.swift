@testable import Honbako
import CoreData
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoReaderPositionSaveTests {
    private let sourceKey = "honbako-position-save-test"
    private var series: MangaIdentifier { .init(sourceKey: sourceKey, mangaKey: "book") }

    @Test("Turning into the next chapter makes its first page the newest bookmark, not the finished chapter")
    func nextChapterBookmarkedAtOnce() async throws {
        try await withReader { reader, _ in
            reader.take(.listed(pages(chapter: "first", count: 8)))
            reader.take(.showing(8...8, height: nil))
            reader.take(.entered(.init(key: "second")))
            reader.take(.listed(pages(chapter: "second", count: 6)))
            reader.take(.showing(1...1, height: nil))
            await reader.honbakoPendingHistorySave?.value

            let latest = try #require(await newestBookmark())
            #expect(latest.chapter == "second", "Reopening must not land one chapter before")
            #expect(latest.page == 1)
            #expect(await bookmark(chapter: "first")?.page == 8)
        }
    }

    @Test("Pages turned inside a chapter are saved while the reader stays open, without closing the session")
    func pageSavedWhileReading() async throws {
        let delay = ReadingSession.saveDelay
        ReadingSession.saveDelay = .milliseconds(50)
        defer { ReadingSession.saveDelay = delay }
        try await withReader { reader, scene in
            let announced = AnnouncedSaves(sourceKey: sourceKey)
            reader.take(.listed(pages(chapter: "first", count: 12)))
            reader.take(.showing(3...3, height: nil))
            reader.take(.showing(7...7, height: nil))
            try await waitForBookmark(chapter: "first", page: 7, reader: reader)
            try await Task.sleep(for: .milliseconds(100))
            #expect(reader.session.isPresent, "A position save keeps the reading session open")
            #expect(announced.count == 0, "Saves while reading do not refresh the library or trackers on every page")

            reader.take(.showing(9...9, height: nil))
            try await waitForBookmark(chapter: "first", page: 9, reader: reader)

            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            await reader.honbakoPendingHistorySave?.value
            try await Task.sleep(for: .milliseconds(100))
            #expect(!reader.session.isPresent, "Leaving the scene still closes the session")
            #expect(announced.count == 1, "The closing save is announced")
        }
    }

    @Test("A reader left open re-saves nothing when it leaves again without moving, so another device's reading stays newest")
    func unmovedReaderKeepsItsDate() async throws {
        try await withReader { reader, scene in
            reader.take(.listed(pages(chapter: "first", count: 12)))
            reader.take(.showing(4...4, height: nil))
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            await reader.honbakoPendingHistorySave?.value
            let saved = try #require(await bookmarkDate(chapter: "first"))

            try await Task.sleep(for: .milliseconds(50))
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            reader.honbakoBookClosingBegan()
            await reader.honbakoPendingHistorySave?.value
            #expect(await bookmarkDate(chapter: "first") == saved, "An unmoved page must not be restamped as the newest read")
        }
    }

    @Test("Reporting the restored page on opening writes nothing")
    func openingStampsNothing() async throws {
        let delay = ReadingSession.saveDelay
        ReadingSession.saveDelay = .milliseconds(50)
        defer { ReadingSession.saveDelay = delay }
        try await withReader(preparing: true) { reader, _ in
            reader.take(.listed(pages(chapter: "first", count: 12)))
            reader.take(.showing(5...5, height: nil))
            reader.honbakoDidOpenPreparedBook()
            try await Task.sleep(for: .milliseconds(200))
            await reader.honbakoPendingHistorySave?.value
            #expect(await newestBookmark() == nil, "Opening on a saved page must not restamp it as newer reading")
        }
    }

    @Test("Opening without a chosen page resumes a chapter marked read at its last read page, by the shelf's rule")
    func openingResumesFinishedChapterPage() async throws {
        let cases: [(saved: (page: Int, completed: Bool)?, expected: Int)] = [
            ((9, true), 9),
            ((4, false), 4),
            ((0, true), 1),
            (nil, -1)
        ]
        for entry in cases {
            await clearHistory()
            if let saved = entry.saved { await writeBookmark(chapter: "first", page: saved.page, completed: saved.completed) }
            try await withReader(startPage: nil, keepsOpening: true, clearsHistory: false) { reader, _ in
                let deadline = ContinuousClock.now.advanced(by: .seconds(3))
                while reader.session.start == nil, ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(reader.session.start == entry.expected, "Saved \(String(describing: entry.saved))")
            }
        }
    }

    private func writeBookmark(chapter: String, page: Int, completed: Bool) async {
        let id = ChapterIdentifier(sourceKey: sourceKey, mangaKey: "book", chapterKey: chapter)
        await LibraryDatabase.shared.container.offMain { context in
            context.openBookmark(id).move(to: page, of: 12, isFinished: completed)
            _ = context.keep("position save test bookmark")
        }
    }

    private func pages(chapter: String, count: Int) -> [ChapterPage] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 90)).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 60, height: 90))
        }
        return (0..<count).map { ChapterPage(sourceId: sourceKey, chapterId: chapter, index: $0, image: image) }
    }

    private func newestBookmark() async -> (chapter: String, page: Int)? {
        let series = series
        return await LibraryDatabase.shared.container.offMain { context in
            context.book(series).bookmarks
                .max { ($0.dateRead ?? .distantPast) < ($1.dateRead ?? .distantPast) }
                .map { ($0.chapterId, Int($0.progress)) }
        }
    }

    private func bookmarkDate(chapter: String) async -> Date? {
        let id = ChapterIdentifier(sourceKey: sourceKey, mangaKey: "book", chapterKey: chapter)
        return await LibraryDatabase.shared.container.offMain { context in
            context.bookmark(of: id)?.dateRead
        }
    }

    private func bookmark(chapter: String) async -> (completed: Bool, page: Int?)? {
        let id = ChapterIdentifier(sourceKey: sourceKey, mangaKey: "book", chapterKey: chapter)
        return await LibraryDatabase.shared.container.offMain { context in
            context.bookmark(of: id).map { ($0.completed, Int($0.progress)) }
        }
    }

    private func waitForBookmark(chapter: String, page: Int, reader: ReaderViewController) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while ContinuousClock.now < deadline {
            await reader.honbakoPendingHistorySave?.value
            if await bookmark(chapter: chapter)?.page == page { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Chapter \(chapter) was not saved at page \(page)")
    }

    private func clearHistory() async {
        let series = series
        await LibraryDatabase.shared.container.offMain { context in
            context.book(series).bookmarks.forEach(context.delete)
            _ = context.keep("position save test cleanup")
        }
    }

    private func withReader(preparing: Bool = false, startPage: Int? = 1, keepsOpening: Bool = false,
                            clearsHistory: Bool = true, _ check: (ReaderViewController, UIWindowScene) async throws -> Void) async throws {
        let defaults = UserDefaults.standard
        let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        var values = original
        values["General.incognitoMode"] = false
        values["Reader.liveText"] = false
        defaults.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
        if clearsHistory { await clearHistory() }
        var manga = HonbakoKit.Manga(sourceKey: sourceKey, key: "book", title: "Position save")
        manga.chapters = [.init(key: "second"), .init(key: "first")]
        let reader = ReaderViewController(source: nil, manga: manga, chapter: .init(key: "first"), startPage: startPage)
        reader.honbakoIsPreparingOpening = true
        let container = HonbakoDirectReaderController(content: reader)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = container
        window.isHidden = false
        container.loadViewIfNeeded()
        reader.loadViewIfNeeded()
        if !keepsOpening { reader.cancelChapterOpening() }
        window.layoutIfNeeded()
        reader.honbakoIsPreparingOpening = preparing
        do {
            try await check(reader, scene)
        } catch {
            await finish(reader: reader, window: window)
            throw error
        }
        await finish(reader: reader, window: window)
    }

    private func finish(reader: ReaderViewController, window: UIWindow) async {
        reader.honbakoBookDidClose()
        await reader.honbakoPendingHistorySave?.value
        reader.honbakoIsPreparingOpening = true
        window.isHidden = true
        window.rootViewController = nil
        await clearHistory()
    }
}

@MainActor
private final class AnnouncedSaves {
    private(set) var count = 0
    private var observer: NSObjectProtocol?

    init(sourceKey: String) {
        observer = NotificationCenter.default.addObserver(forName: .pageReached, object: nil, queue: .main) { [weak self] note in
            guard let (id, _) = note.object as? (ChapterIdentifier, Int), id.sourceKey == sourceKey else { return }
            MainActor.assumeIsolated { self?.count += 1 }
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
}
