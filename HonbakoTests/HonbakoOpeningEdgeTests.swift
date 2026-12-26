@testable import Honbako
import HonbakoKit
import Testing
import UIKit

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct HonbakoOpeningEdgeTests {
    private func facts(chapter: String?, page: Int?, finished: Bool? = nil) -> HonbakoLastSpreadStore.Facts {
        var facts = HonbakoLastSpreadStore.Facts(paired: true, rightToLeft: true, readingFraction: 0.5, pageCount: 16,
            viewportWidth: 1314, viewportHeight: 924, paper: HonbakoLastSpreadStore.name(of: .white))
        facts.chapterKey = chapter
        facts.page = page
        facts.finished = finished
        return facts
    }

    @Test("A kept print is used only for an opening at the place it shows")
    func keptPrintPlace() {
        let volumeOne = facts(chapter: "vol-1", page: 8)
        #expect(volumeOne.shows(chapterKey: "vol-1", page: 8))
        #expect(volumeOne.shows(chapterKey: "vol-1", page: nil), "Where the page is not known beforehand, the chapter decides")
        #expect(!volumeOne.shows(chapterKey: "vol-2", page: nil), "Another volume of the series never opens on it")
        #expect(!volumeOne.shows(chapterKey: "vol-1", page: 3), "Nor the same volume left at another page")
        #expect(!volumeOne.shows(chapterKey: nil, page: nil), "Nor a book that will open somewhere the shelf cannot tell")
        #expect(!facts(chapter: nil, page: nil).shows(chapterKey: "vol-1", page: 8), "A print of no known chapter is of none")
        #expect(!facts(chapter: "vol-1", page: 15, finished: true).shows(chapterKey: "vol-1", page: nil),
                "A chapter read to its end opens elsewhere")
    }

    @Test("Where a book opens, as the shelf can tell it")
    func expectedPlace() throws {
        let mark = try #require(HonbakoBookmarkSnapshot(chapterKey: "vol-1", page: 8, completed: false))
        let resumed = try #require(HonbakoLastSpreadStore.expectedPlace(chapterKey: nil, bookmark: mark))
        #expect(resumed.chapterKey == "vol-1" && resumed.page == 8)
        let other = try #require(HonbakoLastSpreadStore.expectedPlace(chapterKey: "vol-2", bookmark: mark))
        #expect(other.chapterKey == "vol-2" && other.page == nil, "A volume picked from the series opens at a page of its own")
        let same = try #require(HonbakoLastSpreadStore.expectedPlace(chapterKey: "vol-1", bookmark: mark))
        #expect(same.page == 8)
        #expect(HonbakoLastSpreadStore.expectedPlace(chapterKey: nil, bookmark: nil) == nil,
                "A finished or unread book opens where the shelf cannot tell")
    }

    @Test("A book opens to its kept print at once only where its chapter is on this device")
    func opensFromDevice() async {
        let local = ChapterIdentifier(sourceKey: FilesSource.key, mangaKey: "book", chapterKey: "one")
        let online = ChapterIdentifier(sourceKey: "sumi-edge-test", mangaKey: "book", chapterKey: "one")
        typealias Loading = HonbakoReaderLoadingViewController
        #expect(await Loading.opensFromDevice(local, sourcesReady: false) { _ in false })
        #expect(await Loading.opensFromDevice(online, sourcesReady: true) { $0 == online }, "Downloaded, it is as quick as a local book")
        #expect(await !Loading.opensFromDevice(online, sourcesReady: true) { _ in false })
        #expect(await !Loading.opensFromDevice(online, sourcesReady: false) { _ in true }, "Its reader still waits for the sources")
    }

    @Test("The pages before a kept place are not carried over to another chapter's print")
    func earlierPagesStayWithTheirChapter() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spreads-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HonbakoLastSpreadStore(directory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        store.keep(image, earlierPages: [image, image], facts: facts(chapter: "vol-1", page: 8), for: "series")
        await store.flush()
        #expect(store.facts(for: "series")?.earlierPages == 2)
        #expect(store.facts(for: "series")?.chapterKey == "vol-1" && store.facts(for: "series")?.page == 8)
        store.keep(image, facts: facts(chapter: "vol-2", page: 8), for: "series")
        await store.flush()
        #expect(store.facts(for: "series")?.earlierPages == 0, "Volume 1's pages are not volume 2's")
        #expect(store.facts(for: "series")?.chapterKey == "vol-2")
    }

    @Test("A print kept by an earlier build, of no known chapter, still reads, and is used for none")
    func printKeptBeforeChapters() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spreads-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = HonbakoLastSpreadStore(directory: directory)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        store.keep(image, facts: facts(chapter: "vol-1", page: 8), for: "old")
        await store.flush()
        let written = try #require(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first { $0.pathExtension == "json" })
        try Data(#"{"paired":true,"rightToLeft":true,"readingFraction":0.5,"pageCount":16,"viewportWidth":1314,"viewportHeight":924,"paper":"ffffff","earlierPages":2,"pageOffset":false}"#.utf8)
            .write(to: written)
        let old = try #require(store.facts(for: "old"), "Facts kept before chapters were kept still read")
        #expect(old.chapterKey == nil && old.page == nil && old.finished == nil)
        #expect(old.readingFraction == 0.5 && old.earlierPages == 2)
        #expect(!old.shows(chapterKey: "vol-1", page: 8) && !old.shows(chapterKey: "vol-1", page: nil),
                "Of no known chapter, it is used for none: the book opens once on plain leaves")
    }

    @MainActor
    private final class HandClock {
        var now = ContinuousClock.now
        func advance(_ duration: Duration) { now = now.advanced(by: duration) }
    }

    private func eventually(_ condition: () -> Bool, within limit: Duration = .seconds(2)) async throws -> Bool {
        let end = ContinuousClock.now.advanced(by: limit)
        while !condition(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
        return condition()
    }

    @Test("Time away does not count against an opening")
    func foregroundTime() async throws {
        let clock = HandClock()
        let time = HonbakoForegroundTime(now: { clock.now })
        let mark = time.mark()
        clock.advance(.seconds(2))
        time.leave()
        clock.advance(.seconds(28))
        #expect(time.elapsed(since: mark) == .seconds(2), "Nothing counts while away")
        clock.advance(.seconds(10))
        time.comeBack()
        clock.advance(.seconds(1))
        #expect(time.elapsed(since: mark) == .seconds(3))

        var finished = false
        let begun = time.mark()
        let waiting = Task { @MainActor in
            try await time.sleep(for: .seconds(3), since: begun, step: .milliseconds(5))
            finished = true
        }
        defer { waiting.cancel() }
        clock.advance(.seconds(1))
        try await Task.sleep(for: .milliseconds(40))
        time.leave()
        clock.advance(.seconds(60))
        try await Task.sleep(for: .milliseconds(40))
        #expect(!finished, "Away, the wait does not run out")
        time.comeBack()
        clock.advance(.seconds(1))
        try await Task.sleep(for: .milliseconds(40))
        #expect(!finished, "Back in front, it has a second left")
        clock.advance(.milliseconds(1100))
        #expect(try await eventually { finished }, "It runs out once the rest of its time has passed in front")
    }

    @Test("A deadline whose time runs out as the reader turns ready does not fail the book")
    func deadlineMeetsReady() async throws {
        let clock = HandClock()
        let time = HonbakoForegroundTime(now: { clock.now })
        var expired = 0
        let deadline = HonbakoGridViewController.openingDeadline(after: .seconds(25), time: time, step: .milliseconds(10),
            stillWaiting: { true }, expire: { expired += 1 })
        try await Task.sleep(for: .milliseconds(40))
        clock.advance(.seconds(30))
        let busy = ContinuousClock.now.advanced(by: .milliseconds(60))
        while ContinuousClock.now < busy {}
        deadline.cancel()
        await deadline.value
        #expect(expired == 0, "Called off once its time had run out, it does nothing")

        let ready = HonbakoGridViewController.openingDeadline(after: .seconds(25), time: time, step: .milliseconds(10),
            stillWaiting: { false }, expire: { expired += 1 })
        clock.advance(.seconds(30))
        await ready.value
        #expect(expired == 0)

        let late = HonbakoGridViewController.openingDeadline(after: .seconds(25), time: time, step: .milliseconds(10),
            stillWaiting: { true }, expire: { expired += 1 })
        clock.advance(.seconds(30))
        await late.value
        #expect(expired == 1)
    }

    private func window() throws -> (UIWindow, () -> Void) {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }, "Needs the hosted app's visible scene")
        let previousKeyWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .alert + 1
        return (window, {
            let wasKeyWindow = window.isKeyWindow
            window.isHidden = true
            window.rootViewController = nil
            if wasKeyWindow { previousKeyWindow?.makeKey() }
        })
    }

    @Test("A reader is presented only once nothing else is up over the shelf")
    func waitsForRoomToPresent() async throws {
        let (window, close) = try window()
        defer { close() }
        let shelf = UIViewController()
        window.rootViewController = shelf
        window.makeKeyAndVisible()
        let sheet = UIViewController()
        await withCheckedContinuation { continuation in shelf.present(sheet, animated: false) { continuation.resume() } }
        var turnedAwayCompleted = false
        shelf.present(UIViewController(), animated: false) { turnedAwayCompleted = true }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!turnedAwayCompleted && shelf.presentedViewController === sheet)
        var room: Bool?
        let waiting = Task { @MainActor in
            room = await HonbakoGridViewController.waitForRoomToPresent(on: shelf, while: { true }, step: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(room == nil, "The book waits while the sheet is up")
        await withCheckedContinuation { continuation in shelf.dismiss(animated: false) { continuation.resume() } }
        await waiting.value
        #expect(room == true)
        await withCheckedContinuation { continuation in shelf.present(sheet, animated: false) { continuation.resume() } }
        var valid = true
        let abandoned = Task { @MainActor in
            await HonbakoGridViewController.waitForRoomToPresent(on: shelf, while: { valid }, step: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(100))
        valid = false
        #expect(await abandoned.value == false)
        await withCheckedContinuation { continuation in shelf.dismiss(animated: false) { continuation.resume() } }
    }

    private func loadingBook(_ key: String) -> (HonbakoReaderLoadingViewController, UIImage) {
        let book = HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "sumi-edge-test", key: key, title: "Edge book"))
        let snapshot = UIGraphicsImageRenderer(size: CGSize(width: 68, height: 100)).image { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 68, height: 100))
        }
        return (HonbakoReaderLoadingViewController(book: book, snapshot: snapshot), snapshot)
    }

    private func show(_ loading: HonbakoReaderLoadingViewController, in window: UIWindow) async throws {
        window.rootViewController = loading
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(25))
    }

    @Test("Once the book opens into its reader, taps and Escape do not send it back, until it waits for the shelf or fails")
    func openingIgnoresCancel() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("opening")
        try await show(loading, in: window)
        var closed = 0
        loading.closeBook = { closed += 1 }
        loading.beginLoading(from: nil)
        try await Task.sleep(for: .milliseconds(700))
        await loading.prepareOpening()
        let bounds = loading.view.bounds
        loading.cancelOpeningIfOutsideCover(at: CGPoint(x: bounds.minX + 8, y: bounds.midY))
        loading.cancelOpeningIfOutsideCover(at: CGPoint(x: bounds.midX, y: bounds.maxY - 8))
        #expect(closed == 0, "A tap on the other page or below the book leaves it opening")
        #expect(!loading.accessibilityPerformEscape(), "Escape does not take the loading screen from under the book")
        #expect(closed == 0)
        loading.waitsForRoom = true
        loading.cancelOpeningIfOutsideCover(at: CGPoint(x: bounds.midX, y: bounds.midY))
        #expect(closed == 1, "Waiting for room, a tap closes the book, wherever it lands")
        #expect(loading.accessibilityPerformEscape() && closed == 2, "So does Escape")
        loading.waitsForRoom = false
        #expect(!loading.accessibilityPerformEscape() && closed == 2, "Going on into the reader, it no longer does")
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        try await Task.sleep(for: .milliseconds(600))
        let cover = loading.zoomSourceView.frame
        loading.cancelOpeningIfOutsideCover(at: CGPoint(x: cover.midX, y: cover.midY))
        #expect(closed == 3, "On the failure, a tap anywhere closes the book")
    }

    @Test("The second tap of a double tap does not send the book back")
    func doubleTap() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("double")
        try await show(loading, in: window)
        let tile = UIView(frame: CGRect(x: 24, y: 40, width: 120, height: 180))
        window.addSubview(tile)
        defer { tile.removeFromSuperview() }
        var closed = 0
        loading.closeBook = { closed += 1 }
        loading.beginLoading(from: tile)
        try await Task.sleep(for: .milliseconds(220))
        func offBook(_ point: CGPoint) -> Bool {
            !(loading.solid?.containsBook(at: point) ?? false) && !loading.zoomSourceView.frame.contains(point)
        }
        let spots = stride(from: tile.frame.minX + 4, to: tile.frame.maxX, by: 8).flatMap { x in
            stride(from: tile.frame.minY + 4, to: tile.frame.maxY, by: 8).map { CGPoint(x: x, y: $0) }
        }
        let spot = try #require(spots.first(where: offBook), "Some of the tile is clear of the book by now")
        loading.cancelOpeningIfOutsideCover(at: spot)
        #expect(closed == 0, "A moment after the tap, the same tile is the same tap")
        try await Task.sleep(for: .milliseconds(700))
        #expect(offBook(spot))
        loading.cancelOpeningIfOutsideCover(at: spot)
        #expect(closed == 1, "Later, a tap where the tile was is a tap outside the book")
    }

    @Test("Waiting for the shelf, a landed book stops drawing; closed meanwhile, it goes back")
    func landedBookWaitsStill() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("landed")
        try await show(loading, in: window)
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        try await Task.sleep(for: .milliseconds(700))
        let solid = try #require(loading.solid)
        let print = UIGraphicsImageRenderer(size: loading.view.bounds.size).image { context in
            UIColor.systemTeal.setFill()
            context.fill(loading.view.bounds)
        }
        await loading.prepareOpening(print: print, earlierPages: [], layout: (solid.paired, solid.rightToLeft))
        loading.waitsForRoom = true
        try await Task.sleep(for: .milliseconds(150))
        let frames = solid.completedFrames
        try await Task.sleep(for: .milliseconds(300))
        #expect(solid.completedFrames == frames, "Landed, the book is not drawn again and again")
        var done = false
        loading.closeBook = {
            loading.returnToSource(frame: { CGRect(x: 20, y: 20, width: 60, height: 90) }) { done = true }
        }
        #expect(loading.accessibilityPerformEscape())
        #expect(try await eventually { done }, "It goes back to the shelf")
        #expect(solid.completedFrames > frames, "Drawn on its way back")
    }

    @Test("Closing a book while it sits up into a failure goes on from where it is, never back to its full lean")
    func closeDuringFailureRetreat() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("retreat")
        try await show(loading, in: window)
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let solid = try #require(loading.solid)
        try await Task.sleep(for: .milliseconds(900))
        let lean = solid.completedPitch
        #expect(lean > HonbakoBookOpeningChoreography.shutPitch * 0.9)
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        try await Task.sleep(for: .milliseconds(150))
        let sittingUp = solid.completedPitch
        #expect(sittingUp < lean * 0.95, "It has begun to sit up")
        var pitches: [CGFloat] = []
        var done = false
        loading.returnToSource(frame: { CGRect(x: 20, y: 20, width: 60, height: 90) }) { done = true }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !done, ContinuousClock.now < deadline {
            pitches.append(solid.completedPitch)
            try await Task.sleep(for: .milliseconds(8))
        }
        #expect(done)
        #expect((pitches.max() ?? 0) <= sittingUp + 0.005, "It never leans back further than it was")
    }

    @Test("A turn of the screen on the failure keeps the cover clear of the words, or out of sight")
    func failureSurvivesResize() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("failure")
        try await show(loading, in: window)
        let tall = window.frame
        loading.beginLoading(from: nil)
        try await Task.sleep(for: .milliseconds(300))
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        let settled = ContinuousClock.now.advanced(by: .seconds(2))
        while loading.solid != nil, ContinuousClock.now < settled { try await Task.sleep(for: .milliseconds(25)) }
        let cover = loading.zoomSourceView
        let block = try #require(loading.view.subviews.first { $0.accessibilityIdentifier == "Honbako.Book.LoadingFailure" })
        #expect(cover.alpha == 1 && !cover.frame.intersects(block.frame), "The cover stands above the words")
        window.frame = CGRect(x: tall.minX, y: tall.minY, width: tall.width, height: 300)
        window.layoutIfNeeded()
        #expect(cover.alpha == 0 || !cover.frame.intersects(block.frame), "The cover never lies over the words")
        #expect(cover.layer.animation(forKey: "Honbako.Hover") == nil, "Nor does it hover on the failure")
        window.frame = tall
        window.layoutIfNeeded()
        #expect(cover.alpha == 1 && !cover.frame.intersects(block.frame), "The cover is back above the words")
    }

    @Test("A book closed from its failure goes on to the shelf through a turn of the screen")
    func closeFromFailureThroughTurn() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("failure-close")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        try await Task.sleep(for: .milliseconds(300))
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        #expect(try await eventually { loading.solid == nil })
        let tile = CGRect(x: 20, y: 20, width: 60, height: 90)
        var done = false
        loading.returnToSource(frame: { tile }) { done = true }
        try await Task.sleep(for: .milliseconds(100))
        window.frame = CGRect(x: first.minX, y: first.minY, width: first.height, height: first.width)
        window.layoutIfNeeded()
        #expect(loading.zoomSourceView.frame == tile, "The cover is not snapped back above the failure's words")
        #expect(try await eventually { done })
        #expect(loading.zoomSourceView.frame == tile)
    }

    @Test("Closed while it fades from a failure with no room for it, the book comes back into sight on its way")
    func fadingRetreatComesBack() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("fading")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        window.frame = CGRect(x: first.minX, y: first.minY, width: first.width, height: 300)
        window.layoutIfNeeded()
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let solid = try #require(loading.solid)
        try await Task.sleep(for: .milliseconds(700))
        loading.showFailure(HonbakoOpenFailure(kind: .offline))
        try await Task.sleep(for: .milliseconds(180))
        let faded = solid.alpha
        #expect(faded < 0.9 && faded > 0.05, "It has begun to fade")
        var alphas: [CGFloat] = []
        var done = false
        loading.returnToSource(frame: { CGRect(x: 20, y: 20, width: 60, height: 90) }) { done = true }
        while !done, alphas.count < 300 {
            alphas.append(solid.alpha)
            try await Task.sleep(for: .milliseconds(8))
        }
        #expect(done)
        #expect((alphas.last ?? 0) > 0.9, "It reaches its tile in full sight, not frozen half faded")
        #expect(zip(alphas, alphas.dropFirst()).allSatisfy { $1 >= $0 - 0.001 }, "It only comes back, never fades on")
    }

    private func aspect(_ stage: HonbakoBookRiffleStageView) -> CGFloat {
        stage.bounds.width / (stage.paired ? 2 : 1) / stage.bounds.height
    }

    private func turned(_ frame: CGRect) -> CGRect { CGRect(x: frame.minX, y: frame.minY, width: frame.height, height: frame.width) }

    @Test("A fold or turn while the book opens lays it out again for the new screen, and hands that book over")
    func waitingBookFollowsResize() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let before = try #require(loading.solid)
        try await Task.sleep(for: .milliseconds(700))
        #expect(abs(before.printRecipe.aspect - aspect(before)) < 0.01)
        await loading.prepareOpening()
        window.frame = turned(first)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        let after = try #require(loading.solid)
        #expect(after !== before && after.bounds.size == loading.view.bounds.size)
        #expect(abs(after.printRecipe.aspect - aspect(after)) < 0.01, "Its pages have the new screen's shape")
        #expect(loading.view.subviews.filter { $0.accessibilityIdentifier == "Honbako.Book.HoverSolid" }.count == 1)
        let handed = try #require(loading.handOverSolid(paired: after.paired, rightToLeft: after.rightToLeft, paper: .white))
        #expect(handed.bounds.size == loading.view.bounds.size && abs(handed.printRecipe.aspect - aspect(handed)) < 0.01)
        handed.removeFromSuperview()
    }

    @MainActor private final class Printed {
        var images: [UIImage] = []
    }

    private func paint(_ color: UIColor, _ size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    @Test("A book that has the reader's pages and is turned on its way is laid out again for the new screen, and handed over")
    func landedBookFollowsTurn() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize-landed")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        try await Task.sleep(for: .milliseconds(700))
        let solid = try #require(loading.solid)
        await loading.prepareOpening(print: paint(.systemTeal, loading.view.bounds.size), earlierPages: [],
                                     layout: (solid.paired, solid.rightToLeft))
        #expect(solid.holdsReaderPrint)
        window.frame = turned(first)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(400))
        let handed = loading.handOverSolid(paired: solid.paired, rightToLeft: solid.rightToLeft, paper: .white)
        let book = try #require(handed, "The opening goes on with the book on screen rather than cutting to one of its own")
        #expect(book !== solid, "Laid out again for the new screen")
        #expect(abs(book.printRecipe.aspect - aspect(book)) < 0.01, "Its pages are of the new screen")
        #expect(abs(book.bounds.width - first.height) < 1)
        #expect(!book.hasSpread, "Without the reader printed again, the opening gives it the reader's print")
        book.removeFromSuperview()
    }

    @Test("The reader printed again for the new screen lands on the book turned on its way, before it is handed over")
    func landingBookPrintedForTurn() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize-reprint")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        try await Task.sleep(for: .milliseconds(700))
        let solid = try #require(loading.solid)
        let printed = Printed()
        loading.printReader = { [weak loading] in
            guard let loading else { return nil }
            let size = loading.view.bounds.size
            try? await Task.sleep(for: .milliseconds(60))
            let image = self.paint(.systemOrange, size)
            printed.images.append(image)
            return .init(print: image, earlierPages: [], paired: solid.paired, rightToLeft: solid.rightToLeft)
        }
        async let opened: Void = loading.prepareOpening(print: paint(.systemTeal, loading.view.bounds.size),
                                                        earlierPages: [], layout: (solid.paired, solid.rightToLeft))
        #expect(try await eventually({ loading.solid?.holdsReaderPrint == true }))
        window.frame = turned(first)
        window.layoutIfNeeded()
        #expect(loading.solid?.isPlaying == true,
                "The rest of the landing is given to the display while the reader is printed on the main thread")
        await opened
        let book = try #require(loading.solid)
        #expect(book !== solid)
        #expect(book.hasSpread, "It lands on the reader's own pages for this screen")
        let last = try #require(printed.images.last)
        #expect(book.readerPrint === last)
        #expect(last.size == loading.view.bounds.size)
        let handed = try #require(loading.handOverSolid(paired: solid.paired, rightToLeft: solid.rightToLeft, paper: .white))
        #expect(handed === book, "The same book goes on: nothing is made again at the hand-over")
        #expect(abs(handed.printRecipe.aspect - aspect(handed)) < 0.01)
        handed.removeFromSuperview()
    }

    @Test("Turned and turned back while the reader is printed again, the book lands with the reader printed for the last screen")
    func landingBookTurnedTwice() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize-reprint-twice")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        try await Task.sleep(for: .milliseconds(700))
        let solid = try #require(loading.solid)
        let printed = Printed()
        loading.printReader = { [weak loading] in
            guard let loading else { return nil }
            let size = loading.view.bounds.size
            try? await Task.sleep(for: .milliseconds(350))
            let image = self.paint(.systemOrange, size)
            printed.images.append(image)
            return .init(print: image, earlierPages: [], paired: solid.paired, rightToLeft: solid.rightToLeft)
        }
        await loading.prepareOpening(print: paint(.systemTeal, loading.view.bounds.size), earlierPages: [],
                                     layout: (solid.paired, solid.rightToLeft))
        window.frame = turned(first)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        window.frame = first
        window.layoutIfNeeded()
        #expect(try await eventually({ loading.solid.map { $0.bounds.size == first.size && $0.hasSpread } == true }))
        await loading.screenFollowed()
        let book = try #require(loading.solid)
        #expect(printed.images.count >= 2, "Printed again for the screen it ended on")
        #expect(book.readerPrint?.size == first.size)
        #expect(abs(book.printRecipe.aspect - aspect(book)) < 0.01)
        let handed = try #require(loading.handOverSolid(paired: solid.paired, rightToLeft: solid.rightToLeft, paper: .white))
        #expect(handed === book)
        handed.removeFromSuperview()
    }

    @Test("A print of the screen before is not landed on, and the reader is not asked for long")
    func stalePrintRefused() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize-stale")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        try await Task.sleep(for: .milliseconds(700))
        let solid = try #require(loading.solid)
        let printed = Printed()
        loading.printReader = {
            try? await Task.sleep(for: .milliseconds(20))
            let image = self.paint(.systemOrange, first.size)
            printed.images.append(image)
            return .init(print: image, earlierPages: [], paired: solid.paired, rightToLeft: solid.rightToLeft)
        }
        await loading.prepareOpening(print: paint(.systemTeal, first.size), earlierPages: [],
                                     layout: (solid.paired, solid.rightToLeft))
        window.frame = turned(first)
        window.layoutIfNeeded()
        let start = ContinuousClock.now
        await loading.screenFollowed()
        let waited = ContinuousClock.now - start
        #expect(waited < .seconds(HonbakoReaderLoadingViewController.reprintLimit + 0.3), "Bounded by time: \(waited)")
        #expect(printed.images.count >= 2, "Asked again while the time allows")
        let book = try #require(loading.solid)
        #expect(!book.hasSpread, "Plain paper rather than pages of the wrong shape")
        let handed = try #require(loading.handOverSolid(paired: solid.paired, rightToLeft: solid.rightToLeft, paper: .white))
        #expect(abs(handed.printRecipe.aspect - aspect(handed)) < 0.01)
        handed.removeFromSuperview()
    }

    @Test("A screen change still settling is followed before the book is handed over")
    func screenFollowedFlushesResize() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize-flush")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        try await Task.sleep(for: .milliseconds(700))
        let solid = try #require(loading.solid)
        await loading.prepareOpening(print: paint(.systemTeal, first.size), earlierPages: [],
                                     layout: (solid.paired, solid.rightToLeft))
        window.frame = turned(first)
        window.layoutIfNeeded()
        window.frame = first
        window.layoutIfNeeded()
        await loading.screenFollowed()
        let book = try #require(loading.solid)
        #expect(book.bounds.size == first.size)
        #expect(abs(book.printRecipe.aspect - aspect(book)) < 0.01, "Laid out for the screen it is on, not stretched to it")
    }

    @Test("A fold is followed at once; while the screen keeps changing size the book is laid out again as it settles, from where its tile is now")
    func resizeSettles() async throws {
        let (window, close) = try window()
        defer { close() }
        let (loading, _) = loadingBook("resize-drag")
        try await show(loading, in: window)
        let first = window.frame
        defer { window.frame = first }
        let tile = CGRect(x: 30, y: 400, width: 60, height: 90)
        loading.sourceFrame = { tile }
        loading.beginLoading(from: nil)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let before = try #require(loading.solid)
        try await Task.sleep(for: .milliseconds(700))
        window.frame = CGRect(x: first.minX, y: first.minY, width: first.width - 20, height: first.height)
        window.layoutIfNeeded()
        let followed = try #require(loading.solid)
        #expect(followed !== before && abs(followed.printRecipe.aspect - aspect(followed)) < 0.01,
                "Laid out for the new screen on its first frame")
        for step in 2...6 {
            window.frame = CGRect(x: first.minX, y: first.minY, width: first.width - CGFloat(step) * 20, height: first.height)
            window.layoutIfNeeded()
            #expect(loading.solid === followed, "Not made again on every frame while the size is still changing")
            #expect(followed.frame == loading.view.bounds, "It follows the screen meanwhile")
        }
        try await Task.sleep(for: .milliseconds(400))
        let after = try #require(loading.solid)
        #expect(after !== followed && abs(after.printRecipe.aspect - aspect(after)) < 0.01, "Made again, once, for where it settled")
        #expect(loading.view.subviews.filter { $0.accessibilityIdentifier == "Honbako.Book.HoverSolid" }.count == 1)
        #expect(loading.openingSourceFrame(in: loading.view) == tile, "It goes back to the tile where the shelf has it now")
    }
}
