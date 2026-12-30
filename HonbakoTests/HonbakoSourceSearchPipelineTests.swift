@testable import Honbako
import Foundation
import Testing

struct HonbakoSourceSearchPipelineTests {
    @Test("A ready provider publishes before another provider's search returns")
    func independentProviders() async throws {
        let slow = Gate()
        let published = Recorder()
        let task = Task {
            await HonbakoSourceSearchPipeline.run(sourceKeys: ["slow", "fast"], fetch: { key in
                if key == "slow" { await slow.wait() }
                return key
            }, deliver: { await published.append($0) })
        }
        defer { task.cancel(); Task { await slow.release() } }
        try await wait { await published.values.contains("fast") }
        #expect(await published.values == ["fast"])
        await slow.release()
        await task.value
        #expect(Set(await published.values) == ["fast", "slow"])
    }

    @Test("An answer still being shown does not hold up the asking of the next source")
    func fetchingContinuesDuringDelivery() async throws {
        let preparation = Gate()
        let fetched = Recorder()
        let published = Recorder()
        let task = Task {
            await HonbakoSourceSearchPipeline.run(sourceKeys: ["first", "second"], maximumFetches: 1, fetch: { key in
                await fetched.append(key)
                return key
            }, deliver: { key in
                if key == "first" { await preparation.wait() }
                await published.append(key)
            })
        }
        defer { task.cancel(); Task { await preparation.release() } }
        try await wait { await published.values.contains("second") }
        #expect(await fetched.values == ["first", "second"])
        #expect(await published.values == ["second"])
        await preparation.release()
        await task.value
    }

    @Test("Cancelling a query drops even a source response that ignores cancellation")
    func cancelledProviderDoesNotPublish() async throws {
        let response = Gate()
        let fetched = Recorder()
        let published = Recorder()
        let task = Task {
            await HonbakoSourceSearchPipeline.run(sourceKeys: ["source"], fetch: { key in
                await fetched.append(key)
                await response.wait()
                return key
            }, deliver: { await published.append($0) })
        }
        defer { task.cancel(); Task { await response.release() } }
        try await wait { await fetched.values.count == 1 }
        task.cancel()
        await response.release()
        await task.value
        #expect(await published.values.isEmpty)
    }

    @Test("A source that takes long lets the next be asked, and its own answer still counts")
    func slowSourceGivesUpItsPlace() async throws {
        let slow = Gate()
        let published = Recorder()
        let finished = Recorder()
        let task = Task {
            await HonbakoSourceSearchPipeline.run(sourceKeys: ["slow", "next", "last"], maximumFetches: 1,
                                                  patience: .milliseconds(20), fetch: { key in
                if key == "slow" { await slow.wait() }
                return key
            }, deliver: { await published.append($0) })
            await finished.append("done")
        }
        defer { task.cancel(); Task { await slow.release() } }
        try await wait { Set(await published.values) == ["next", "last"] }
        #expect(await finished.values.isEmpty, "The search goes on until every source has answered")
        await slow.release()
        await task.value
        #expect(await published.values.count == 3)
        #expect(await published.values.last == "slow")
    }

    @Test("Finishing doesn't wait for the patience of sources that answered")
    func finishesAtOnce() async {
        let published = Recorder()
        let start = ContinuousClock.now
        await HonbakoSourceSearchPipeline.run(sourceKeys: ["a", "b", "c"], patience: .seconds(60), fetch: { $0 },
                                              deliver: { await published.append($0) })
        #expect(Set(await published.values) == ["a", "b", "c"])
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    private func wait(_ predicate: () async -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !(await predicate()), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(await predicate())
    }

    private actor Recorder {
        private(set) var values: [String] = []
        func append(_ value: String) { values.append(value) }
    }

    private actor Gate {
        private var released = false
        private var continuation: CheckedContinuation<Void, Never>?
        func wait() async {
            if released { return }
            await withCheckedContinuation { continuation = $0 }
        }
        func release() { released = true; continuation?.resume(); continuation = nil }
    }
}
