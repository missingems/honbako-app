@testable import Honbako
import HonbakoKit
import Combine
import Foundation
import Testing

@MainActor
@Suite(.serialized)
struct HonbakoLibraryLoadingTests {
    @Test("A newly created store is unresolved before any task starts")
    func startsLoading() {
        let store = HonbakoLibraryStore(searchSourceLoader: { [] })
        #expect(store.loadState == .loading)
        #expect(store.library.isEmpty)
    }

    @Test("Only a completed query can establish a genuinely empty library")
    func emptyRequiresSuccessfulSnapshot() async {
        let loader = LibrarySnapshotGate()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { try await loader.load() })
        let refresh = Task { await store.refresh() }
        #expect(await loader.waitForCall(1))
        #expect(store.loadState == .loading)
        #expect(store.library.isEmpty)
        loader.finish(1, with: .success(.init(saved: [], recent: [])))
        await refresh.value
        #expect(store.loadState == .loaded)
        #expect(store.library.isEmpty)
    }

    @Test("An initial failure remains distinguishable from empty and can be retried")
    func initialErrorThenRetry() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader)
        let first = Task { await store.refresh() }
        #expect(await loader.waitForCall(1))
        loader.finish(1, with: .failure(URLError(.cannotOpenFile)))
        await first.value
        guard case .failed(let message) = store.loadState else {
            Issue.record("A failed initial load must not become loaded/empty")
            return
        }
        #expect(!message.isEmpty)
        let retry = Task { await store.refresh() }
        #expect(await loader.waitForCall(2))
        #expect(store.loadState == .loading)
        let book = existingBook()
        loader.finish(2, with: .success(.init(saved: [book], recent: [])))
        await retry.value
        #expect(store.loadState == .loaded)
        #expect(store.library == [book])
    }

    @Test("An empty initial query cannot expose the empty screen while a newer query is pending")
    func emptyWaitsForPendingLoad() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader)
        let earlier = Task { await store.refresh() }
        #expect(await loader.waitForCall(1))
        let current = Task { await store.refresh() }
        await letThemAsk()
        loader.finish(1, with: .success(.init(saved: [], recent: [])))
        await earlier.value
        #expect(store.loadState == .loading)
        #expect(await loader.waitForCall(2))
        let book = existingBook()
        loader.finish(2, with: .success(.init(saved: [book], recent: [])))
        await current.value
        #expect(store.loadState == .loaded)
        #expect(store.library == [book])
    }

    @Test("Changes that arrive while the library is read show what was read and are read once after it")
    func changesWaitTheirTurn() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader)
        let first = Task { await store.refresh() }
        #expect(await loader.waitForCall(1))
        let later = (0..<3).map { _ in Task { await store.refresh() } }
        await letThemAsk()
        #expect(loader.callCount == 1, "Two reads at once would only slow each other down")
        let old = existingBook()
        loader.finish(1, with: .success(.init(saved: [old], recent: [])))
        await first.value
        #expect(store.library == [old], "Changes that keep coming must not keep the shelf empty")
        #expect(await loader.waitForCall(2))
        let new = book("new")
        loader.finish(2, with: .success(.init(saved: [new], recent: [])))
        for refresh in later { await refresh.value }
        #expect(store.library == [new])
        #expect(loader.callCount == 2, "One read answers everyone who asked before it began")
    }

    @Test("Coming to the front during the first read joins it; later it reads again")
    func activationJoinsTheFirstRead() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader)
        let launch = Task { await store.refreshIfIdle() }
        #expect(await loader.waitForCall(1))
        let activation = Task { await store.refreshIfIdle() }
        await letThemAsk()
        loader.finish(1, with: .success(.init(saved: [existingBook()], recent: [])))
        await launch.value
        await activation.value
        #expect(loader.callCount == 1)
        let again = Task { await store.refreshIfIdle() }
        #expect(await loader.waitForCall(2))
        loader.finish(2, with: .success(.init(saved: [existingBook()], recent: [])))
        await again.value
    }

    @Test("Several changes at once are read once")
    func burstOfNotifications() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader, followsChanges: true)
        for _ in 0..<5 { NotificationCenter.default.post(name: .shelfChanged, object: nil) }
        #expect(await loader.waitForCall(1))
        #expect(loader.callCount == 1)
        loader.finish(1, with: .success(.init(saved: [existingBook()], recent: [])))
        #expect(await eventually { store.loadState == .loaded })
    }

    @Test("Changes that keep coming are read with a rest in between, and the last one is not missed")
    func steadyNotifications() async {
        var reads: [ContinuousClock.Instant] = []
        let book = existingBook()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { reads.append(.now); return .init(saved: [book], recent: []) })
        for _ in 0..<8 {
            NotificationCenter.default.post(name: .shelfChanged, object: nil)
            try? await Task.sleep(for: .milliseconds(50))
        }
        let last = ContinuousClock.now
        NotificationCenter.default.post(name: .shelfChanged, object: nil)
        #expect(await eventually { reads.last.map { $0 > last } == true })
        #expect(zip(reads, reads.dropFirst()).allSatisfy { $1 - $0 >= .milliseconds(990) })
        #expect(store.library == [book])
    }

    @Test("A refresh that changes nothing announces nothing")
    func unchangedRefreshIsSilent() async {
        let book = existingBook()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { .init(saved: [book], recent: [book], userTags: ["Later"]) }, followsChanges: false)
        await store.refresh()
        var announcements = 0
        let subscription = store.objectWillChange.sink { announcements += 1 }
        defer { subscription.cancel() }
        await store.refresh()
        await store.refreshIfIdle()
        #expect(await store.refreshForReturn())
        #expect(announcements == 0, "Every announcement redraws the whole shelf")
    }

    @Test("The last launch's shelf shows until the library is read, and gives way to it")
    func lastShelfThenLibrary() async throws {
        let kept = existingBook()
        let (lastShelf, folder) = try keptShelf([kept])
        defer { try? FileManager.default.removeItem(at: folder) }
        let loader = LibrarySnapshotGate()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { try await loader.load() }, lastShelf: lastShelf, followsChanges: false)
        let launch = Task { await store.refreshIfIdle() }
        #expect(await loader.waitForCall(1))
        #expect(await eventually { store.loadState == .loaded })
        #expect(store.library == [kept])
        #expect(store.userTags == ["Later"])
        let current = book("current")
        loader.finish(1, with: .success(.init(saved: [current], recent: [])))
        await launch.value
        #expect(store.library == [current])
        #expect(store.userTags.isEmpty)
    }

    @Test("The first screen is built on the last launch's shelf, which gives way to the library")
    func firstScreen() async throws {
        let kept = existingBook()
        let (lastShelf, folder) = try nextLaunchShelf([kept])
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstShelf = HonbakoFirstShelf(lastShelf, screenful: 12, positions: [])
        let current = book("current")
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { .init(saved: [current], recent: []) }, lastShelf: lastShelf, firstShelf: firstShelf, followsChanges: false)
        usleep(400_000)
        store.openOnLastShelf()
        #expect(store.loadState == .loaded, "It is ready before the main thread is free")
        #expect(store.library == [kept])
        #expect(store.userTags == ["Later"])
        let contents = HonbakoShelfContents(store)
        #expect(contents.library == [kept])
        await store.refreshIfIdle()
        #expect(store.library == [current])
    }

    @Test("A last shelf that takes too long doesn't hold up the first screen, and shows once it is ready")
    func firstScreenDoesNotWait() async throws {
        let kept = existingBook()
        let (lastShelf, folder) = try nextLaunchShelf([kept])
        defer { try? FileManager.default.removeItem(at: folder) }
        let covers = DispatchSemaphore(value: 0)
        let firstShelf = HonbakoFirstShelf(lastShelf, screenful: 12, positions: [], covers: covers)
        let started = ContinuousClock.now
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { .init(saved: [], recent: []) }, lastShelf: lastShelf, firstShelf: firstShelf, followsChanges: false)
        store.openOnLastShelf()
        #expect(ContinuousClock.now - started < .seconds(1))
        #expect(store.loadState == .loading)
        covers.signal()
        #expect(await eventually { store.library == [kept] })
    }

    @Test("The last launch's shelf never stands in for a library that can't be read, nor replaces one that was")
    func lastShelfGivesWay() async throws {
        let (lastShelf, folder) = try keptShelf([existingBook()])
        defer { try? FileManager.default.removeItem(at: folder) }
        let failing = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { throw URLError(.cannotOpenFile) }, lastShelf: lastShelf, followsChanges: false)
        #expect(await eventually { failing.loadState == .loaded })
        await failing.refresh()
        #expect(failing.library.isEmpty)
        #expect(failing.userTags.isEmpty)
        guard case .failed = failing.loadState else {
            Issue.record("Books nobody could read must not stay on the shelf")
            return
        }
        let covers = CoverGate()
        let current = book("current")
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in await covers.wait() },
            snapshotLoader: { .init(saved: [current], recent: []) }, lastShelf: lastShelf, followsChanges: false)
        #expect(await store.refreshForReturn())
        await covers.open()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.library == [current])
    }

    @Test("The first read deletes what the last launch kept: a book removed elsewhere can't come back at the next one")
    func firstReadDropsTheLastShelf() async throws {
        let (lastShelf, folder) = try nextLaunchShelf([book("removed elsewhere")])
        defer { try? FileManager.default.removeItem(at: folder) }
        let current = book("current")
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { .init(saved: [current], recent: []) }, lastShelf: lastShelf, followsChanges: false)
        await store.refresh()
        #expect(lastShelf.load()?.saved.contains { $0.manga.key == "removed elsewhere" } != true)
        #expect(await eventually { lastShelf.load()?.saved == [current] }, "The library as it was read is kept in its place")
    }

    @Test("A book tapped on the last launch's shelf is opened as the library has it")
    func tappedOnTheLastShelf() async throws {
        let kept = existingBook()
        let (lastShelf, folder) = try nextLaunchShelf([kept])
        defer { try? FileManager.default.removeItem(at: folder) }
        let loader = LibrarySnapshotGate()
        let store = HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { try await loader.load() }, lastShelf: lastShelf, followsChanges: false)
        #expect(await eventually { store.library == [kept] })
        let tapped = Task { await store.asRead(kept) }
        #expect(await loader.waitForCall(1))
        let changed = HonbakoBook(manga: .init(sourceKey: kept.sourceKey, key: kept.manga.key, title: "Renamed elsewhere"), isInLibrary: true)
        loader.finish(1, with: .success(.init(saved: [changed], recent: [])))
        #expect(await tapped.value == changed)
        #expect(await store.asRead(kept) == changed)
        let found = book("found in a search")
        #expect(await store.asRead(found) == found)
        #expect(loader.callCount == 1)
    }

    @Test("Refreshing and later errors preserve an already published library")
    func refreshKeepsExistingBooksVisible() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader)
        let first = Task { await store.refresh() }
        #expect(await loader.waitForCall(1))
        let book = existingBook()
        loader.finish(1, with: .success(.init(saved: [book], recent: [])))
        await first.value
        let refresh = Task { await store.refresh() }
        #expect(await loader.waitForCall(2))
        #expect(store.loadState == .loaded)
        #expect(store.library == [book])
        loader.finish(2, with: .failure(URLError(.cannotOpenFile)))
        await refresh.value
        #expect(store.loadState == .loaded)
        #expect(store.library == [book])
        #expect(store.errorMessage != nil)
        #expect(store.searchMessage == nil)
    }

    @Test("A source's error reaches the reader in words", arguments: ["error.notSignedIn", "error.noServer", "error.invalidItem"])
    func sourceErrorsAreWorded(key: String) {
        #expect(!SourceError.message(key).localizedDescription.hasPrefix("error."))
        #expect(SourceError.message("Try later.").localizedDescription == "Try later.")
    }

    @Test("Canceling an initial query cannot establish an empty snapshot")
    func canceledInitialLoadRemainsUnresolved() async {
        let loader = LibrarySnapshotGate()
        let store = makeStore(loader)
        let refresh = Task { await store.refresh() }
        #expect(await loader.waitForCall(1))
        refresh.cancel()
        loader.finish(1, with: .success(.init(saved: [], recent: [])))
        await refresh.value
        #expect(store.loadState == .loading)
        #expect(store.library.isEmpty)
    }

    private func makeStore(_ loader: LibrarySnapshotGate, followsChanges: Bool = false) -> HonbakoLibraryStore {
        HonbakoLibraryStore(searchSourceLoader: { [] }, coverPreparer: { _ in },
            snapshotLoader: { try await loader.load() }, followsChanges: followsChanges)
    }

    private func letThemAsk() async {
        for _ in 0..<5 { await Task.yield() }
    }

    private func existingBook() -> HonbakoBook { book("existing") }

    private func book(_ key: String) -> HonbakoBook {
        HonbakoBook(manga: HonbakoKit.Manga(sourceKey: "loading-test", key: key, title: "Existing Book"),
            isInLibrary: true)
    }

    private func keptShelf(_ books: [HonbakoBook]) throws -> (HonbakoLastShelf, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loading-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let shelf = HonbakoLastShelf(file: folder.appendingPathComponent("shelf.json"), edition: "1")
        shelf.save(.init(saved: books, recent: [], userTags: ["Later"]), readAt: shelf.changeCount)
        return (shelf, folder)
    }

    private func nextLaunchShelf(_ books: [HonbakoBook]) throws -> (HonbakoLastShelf, URL) {
        let (_, folder) = try keptShelf(books)
        return (HonbakoLastShelf(file: folder.appendingPathComponent("shelf.json"), edition: "1"), folder)
    }
}

private actor CoverGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if !isOpen { await withCheckedContinuation { waiting.append($0) } }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor
private final class LibrarySnapshotGate {
    private(set) var callCount = 0
    private var continuations: [Int: CheckedContinuation<HonbakoLibrarySnapshot, any Error>] = [:]

    func load() async throws -> HonbakoLibrarySnapshot {
        callCount += 1
        let call = callCount
        return try await withCheckedThrowingContinuation { continuations[call] = $0 }
    }

    func finish(_ call: Int, with result: Result<HonbakoLibrarySnapshot, any Error>) {
        continuations.removeValue(forKey: call)?.resume(with: result)
    }

    func waitForCall(_ count: Int) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while callCount < count, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        return callCount >= count
    }
}
