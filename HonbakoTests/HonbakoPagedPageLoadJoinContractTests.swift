@testable import Honbako
import Nuke
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoPagedPageLoadJoinContractTests {
    @Test("Loads of the same page while it is loading share one request and all succeed")
    func samePageJoins() async throws {
        let loader = HeldDataLoader()
        let view = HeldDataLoader.makePageView(loader: loader)
        let page = HeldDataLoader.page("same")
        let results = LoadResults()
        results.start(2) { await view.setPage(page) }
        var otherPage = page
        otherPage.index = 1
        results.start(1) { await view.setPage(otherPage) }
        #expect(await PagedFixture.poll { loader.requestCount >= 1 }, "The view must load through its own pipeline")
        try await Task.sleep(for: .milliseconds(60))
        #expect(loader.requestCount == 1, "Later callers join the running request")
        #expect(loader.cancelledCount == 0)
        #expect(results.values.allSatisfy { $0 == nil }, "Nobody finishes before the data arrives")
        loader.release(0, size: CGSize(width: 30, height: 40))
        #expect(await PagedFixture.poll { results.finished })
        #expect(results.values == [true, true, true])
        #expect(view.imageView.image?.size == CGSize(width: 30, height: 40))
    }

    @Test("Loading a different page cancels the running request and starts a fresh one")
    func differentPageRestarts() async throws {
        let loader = HeldDataLoader()
        let view = HeldDataLoader.makePageView(loader: loader)
        let results = LoadResults()
        results.start(1) { await view.setPage(HeldDataLoader.page("first")) }
        #expect(await PagedFixture.poll { loader.requestCount == 1 })
        results.start(1) { await view.setPage(HeldDataLoader.page("second", index: 1)) }
        #expect(await PagedFixture.poll { loader.requestCount == 2 }, "The second page asks for its own data")
        #expect(await PagedFixture.poll { loader.isCancelled(0) }, "The first page's request is cancelled")
        #expect(await PagedFixture.poll { results.values[0] != nil })
        #expect(results.values[0] == false)
        loader.release(1, size: CGSize(width: 50, height: 20))
        #expect(await PagedFixture.poll { results.finished })
        #expect(results.values == [false, true])
        #expect(view.imageView.image?.size == CGSize(width: 50, height: 20))
        loader.release(0, size: CGSize(width: 30, height: 40))
        try await Task.sleep(for: .milliseconds(60))
        #expect(view.imageView.image?.size == CGSize(width: 50, height: 20))
    }

    @Test("Clearing the image resumes the loader and every joined caller with false")
    func clearingResumesEveryone() async throws {
        let loader = HeldDataLoader()
        let view = HeldDataLoader.makePageView(loader: loader)
        let page = HeldDataLoader.page("cleared")
        let results = LoadResults()
        results.start(2) { await view.setPage(page) }
        #expect(await PagedFixture.poll { loader.requestCount == 1 })
        try await Task.sleep(for: .milliseconds(40))
        view.setPageImage(nil)
        #expect(await PagedFixture.poll { results.finished }, "No caller may be left waiting")
        #expect(results.values == [false, false])
        #expect(await PagedFixture.poll { loader.isCancelled(0) })
        #expect(view.imageView.image == nil)
    }
}

@MainActor
final class LoadResults {
    private(set) var values: [Bool?] = []
    var finished: Bool { !values.isEmpty && values.allSatisfy { $0 != nil } }

    func start(_ count: Int, _ load: @escaping @MainActor () async -> Bool) {
        for _ in 0..<count {
            let index = values.count
            values.append(nil)
            Task { @MainActor in
                let result = await load()
                self.values[index] = result
            }
        }
    }
}

final class HeldDataLoader: DataLoading, @unchecked Sendable {
    private struct Held {
        let url: URL
        let receive: @Sendable (Data, URLResponse) -> Void
        let complete: @Sendable (Error?) -> Void
        var cancelled = false
    }

    private final class Token: Cancellable, @unchecked Sendable {
        let onCancel: @Sendable () -> Void
        init(_ onCancel: @escaping @Sendable () -> Void) { self.onCancel = onCancel }
        func cancel() { onCancel() }
    }

    private let lock = NSLock()
    private var held: [Held] = []

    var requestCount: Int { lock.withLock { held.count } }
    var cancelledCount: Int { lock.withLock { held.filter(\.cancelled).count } }
    func isCancelled(_ index: Int) -> Bool { lock.withLock { held.indices.contains(index) && held[index].cancelled } }

    func loadData(with request: URLRequest,
                  didReceiveData: @escaping @Sendable (Data, URLResponse) -> Void,
                  completion: @escaping @Sendable (Error?) -> Void) -> any Cancellable {
        let index = lock.withLock {
            held.append(Held(url: request.url ?? URL(fileURLWithPath: "/"), receive: didReceiveData, complete: completion))
            return held.count - 1
        }
        return Token { [weak self] in self?.lock.withLock { self?.held[index].cancelled = true } }
    }

    func release(_ index: Int, size: CGSize) {
        guard let entry = lock.withLock({ held.indices.contains(index) ? held[index] : nil }), !entry.cancelled,
              let data = PagedFixture.image(size: size).pngData(),
              let response = HTTPURLResponse(url: entry.url, statusCode: 200, httpVersion: nil,
                                             headerFields: ["Content-Type": "image/png"]) else { return }
        entry.receive(data, response)
        entry.complete(nil)
    }

    @MainActor
    static func makePageView(loader: HeldDataLoader) -> ReaderPageView {
        var configuration = ImagePipeline.Configuration(dataLoader: loader)
        configuration.imageCache = nil
        configuration.dataCache = nil
        configuration.isTaskCoalescingEnabled = false
        configuration.isRateLimiterEnabled = false
        let view = ReaderPageView(temporaryPageStore: PageLeafHost.store,
                                  pipeline: ImagePipeline(configuration: configuration))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 600)
        return view
    }

    static func page(_ name: String, index: Int = 0) -> ChapterPage {
        ChapterPage(sourceId: PagedFixture.sourceKey, chapterId: "held", index: index,
                  imageURL: "https://honbako.invalid/held/\(name)-\(UUID().uuidString).png")
    }
}
