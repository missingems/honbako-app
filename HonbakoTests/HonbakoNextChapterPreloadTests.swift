@testable import Honbako
import HonbakoKit
import Foundation
import Nuke
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoNextChapterPreloadTests {
    @Test("Next-chapter preparation starts in the last three actual pages, including a visible spread")
    func threshold() {
        #expect(!HonbakoNextChapterPreloadPolicy.shouldPrepare(page: 4, total: 8))
        #expect(HonbakoNextChapterPreloadPolicy.shouldPrepare(page: 5, total: 8))
        #expect(HonbakoNextChapterPreloadPolicy.shouldPrepare(page: 4, total: 8, visibleCount: 2))
        #expect(HonbakoNextChapterPreloadPolicy.shouldPrepare(page: 1, total: 3))
        #expect(!HonbakoNextChapterPreloadPolicy.shouldPrepare(page: 0, total: 8))
        #expect(!HonbakoNextChapterPreloadPolicy.shouldPrepare(page: 1, total: 0))
    }

    @Test("Concurrent preload and actual opening share one source request without changing the visible chapter early")
    func sharedRequestAndHandoff() async throws {
        let model = makeModel()
        let current = HonbakoKit.Chapter(key: "current")
        let next = HonbakoKit.Chapter(key: "next-es", language: "es")
        model.show(pages(for: current), of: current)
        var pending: CheckedContinuation<[ChapterPage], Never>?
        var requested: [String] = []
        model.givesPages = { chapter in
            requested.append(chapter.key)
            return await withCheckedContinuation { pending = $0 }
        }
        let first = Task { await model.prepare(next) }
        try await wait { pending != nil }
        let second = Task { await model.prepare(next) }
        let opening = Task { await model.open(next) }
        await Task.yield()
        #expect(requested == [next.key])
        #expect(model.chapter?.id == current.id)
        #expect(model.pages.first?.chapterKey == current.key)
        pending?.resume(returning: pages(for: next))
        #expect((await first.value).count == 1)
        #expect((await second.value).count == 1)
        #expect(await opening.value)
        #expect(model.chapter?.id == next.id)
        #expect(model.pages.first?.chapterKey == next.key)
        #expect(requested == [next.key])
    }

    @Test("A canceled old preparation cannot replace a newly selected neighboring chapter")
    func stalePreparation() async throws {
        let model = makeModel()
        let current = HonbakoKit.Chapter(key: "current")
        let old = HonbakoKit.Chapter(key: "old")
        let next = HonbakoKit.Chapter(key: "next")
        model.show(pages(for: current), of: current)
        var pending: [String: CheckedContinuation<[ChapterPage], Never>] = [:]
        model.givesPages = { chapter in
            await withCheckedContinuation { pending[chapter.key] = $0 }
        }
        let stale = Task { await model.prepare(old) }
        try await wait { pending[old.key] != nil }
        model.letGo()
        let live = Task { await model.prepare(next) }
        try await wait { pending[next.key] != nil }
        pending[old.key]?.resume(returning: pages(for: old))
        #expect((await stale.value).isEmpty)
        #expect(model.pagesAtHand(of: next) == nil)
        pending[next.key]?.resume(returning: pages(for: next))
        #expect((await live.value).count == 1)
        #expect(model.pagesAtHand(of: next) != nil)
        #expect(model.chapter?.id == current.id)
        #expect(model.pages.first?.chapterKey == current.key)
    }

    @Test("A failed speculative request does not poison a real chapter open")
    func failedPreparationCanRetryOnOpen() async {
        let model = makeModel()
        let next = HonbakoKit.Chapter(key: "retry")
        var attempts = 0
        model.givesPages = { chapter in
            attempts += 1
            return attempts == 1 ? [] : self.pages(for: chapter)
        }
        #expect((await model.prepare(next)).isEmpty)
        #expect(model.pagesAtHand(of: next) == nil)
        #expect(await model.open(next))
        #expect(model.pages.count == 1)
        #expect(attempts == 2)
    }

    @Test("Paged nearing-end preparation uses the delegate's translated next chapter exactly once and never reports it as read")
    func pagedControllerPreparation() async throws {
        let current = HonbakoKit.Chapter(key: "current-es", language: "es")
        let next = HonbakoKit.Chapter(key: "next-es", language: "es")
        let store = ReaderTemporaryPageStore()
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "prefetch-test", key: "controller", title: "Prefetch"), temporaryPageStore: store)
        let holding = PageScreenTestHost(next: next)
        reader.host = holding
        reader.chapter = current
        reader.pageList.show(pages(for: current, count: 8), of: current)
        var requests: [String] = []
        reader.pageList.givesPages = { chapter in
            requests.append(chapter.key)
            return self.pages(for: chapter)
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 450, height: 800))
        window.rootViewController = reader
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil; Task { await store.removeAll() } }
        reader.loadPageControllers(chapter: current)
        reader.honbakoMove(toCanonicalPage: 1)
        reader.preloadNextChapter(pageCount: 6)
        await Task.yield()
        #expect(requests.isEmpty)
        reader.honbakoMove(toCanonicalPage: 6)
        try await wait { reader.pageList.pagesAtHand(of: next) != nil }
        reader.preloadNextChapter(pageCount: 6)
        await Task.yield()
        #expect(requests == [next.key])
        #expect(reader.chapter?.id == current.id)
        #expect(reader.pageList.chapter?.id == current.id)
        #expect(reader.pageInFocus == 6)
        #expect(holding.entered.isEmpty)
        #expect(holding.shown.allSatisfy { (1...8).contains($0) })
        holding.next = nil
        reader.open(next, at: 1)
        try await wait { reader.pageList.chapter?.id == next.id }
        #expect(requests == [next.key], "Opening consumes the prefetched list instead of issuing another request")
    }

    @Test("Prepared file pages are actually decoded into the same pipeline's memory cache")
    func decodedImageWarmup() async throws {
        let cache = ImageCache()
        var configuration = ImagePipeline.Configuration()
        configuration.imageCache = cache
        let pipeline = ImagePipeline(configuration: configuration)
        let warmer = PageWarmer(decodes: true, pipeline: pipeline)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        try image().pngData()!.write(to: url)
        defer { warmer.cool(); try? FileManager.default.removeItem(at: url) }
        let page = ChapterPage(sourceId: "prefetch-test", chapterId: "next", index: 0, imageURL: url.absoluteString)
        await warmer.warm([page], first: 3, of: "next", from: "prefetch-test")
        try await wait { cache.totalCount > 0 }
        #expect(cache.totalCost > 0)
    }

    @Test("A controller retries a transient next-chapter failure after a bounded quiet period")
    func controllerRetriesFailedPreparation() async throws {
        let current = HonbakoKit.Chapter(key: "retry-current")
        let next = HonbakoKit.Chapter(key: "retry-next")
        let store = ReaderTemporaryPageStore()
        let reader = ReaderPagedViewController(source: nil,
            manga: .init(sourceKey: "prefetch-test", key: "retry-controller", title: "Retry"), temporaryPageStore: store)
        let holding = PageScreenTestHost(next: next)
        reader.host = holding
        reader.chapter = current
        reader.pageList.show(pages(for: current, count: 8), of: current)
        var attempts = 0
        reader.pageList.givesPages = { chapter in
            attempts += 1
            return attempts == 1 ? [] : self.pages(for: chapter)
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 450, height: 800))
        window.rootViewController = reader
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil; Task { await store.removeAll() } }
        reader.loadPageControllers(chapter: current)
        reader.honbakoMove(toCanonicalPage: 6)
        try await wait { attempts == 1 }
        for _ in 0..<10 { await Task.yield() }
        for _ in 0..<10 { reader.preloadNextChapter(pageCount: 3) }
        await Task.yield()
        #expect(attempts == 1, "Scroll/layout updates must not hammer a temporarily unavailable source")
        try await Task.sleep(for: .seconds(HonbakoNextChapterPreloadPolicy.retryDelay + 0.05))
        reader.preloadNextChapter(pageCount: 3)
        try await wait { reader.pageList.pagesAtHand(of: next) != nil }
        #expect(attempts == 2)
        #expect(reader.pageList.chapter?.id == current.id)
        #expect(reader.pageInFocus == 6)
        #expect(holding.entered.isEmpty)
    }

    private func makeModel() -> ChapterPages {
        ChapterPages(source: nil, manga: .init(sourceKey: "prefetch-test", key: UUID().uuidString, title: "Prefetch"))
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
        }
    }

    private func pages(for chapter: HonbakoKit.Chapter, count: Int = 1) -> [ChapterPage] {
        (0..<count).map { ChapterPage(sourceId: "prefetch-test", chapterId: chapter.key, index: $0, image: image()) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }
}
