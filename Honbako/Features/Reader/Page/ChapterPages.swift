import Foundation
import HonbakoKit
import UIKit

@MainActor
final class ChapterPages {
    private struct Batch {
        var chapter: HonbakoKit.Chapter
        var pages: [ChapterPage]
    }

    private struct Errand {
        let id: Int
        let chapter: HonbakoKit.Chapter
        let urgency: HonbakoSourceUrgency.Shared
        let task: Task<[ChapterPage], Never>
    }

    let source: HonbakoKit.Source?
    let manga: HonbakoKit.Manga
    private let store: ReaderTemporaryPageStore?

    private(set) var chapter: HonbakoKit.Chapter?
    private(set) var pages: [ChapterPage] = []
    private(set) var trouble: Error?

    private var atHand: [Batch] = []
    private var errand: Errand?
    private var errands = 0
    private var opened = 0

#if DEBUG
    var givesPages: ((HonbakoKit.Chapter) async -> [ChapterPage])?
#endif

    init(source: HonbakoKit.Source?, manga: HonbakoKit.Manga, store: ReaderTemporaryPageStore? = nil) {
        (self.source, self.manga, self.store) = (source, manga, store)
    }

    @discardableResult
    func open(_ chapter: HonbakoKit.Chapter) async -> Bool {
        guard !Task.isCancelled else { return false }
        opened += 1
        let turn = opened
        if let errand, errand.chapter.id == chapter.id {
            errand.urgency.raise(to: .reading)
            _ = await errand.task.value
            guard isNewest(turn) else { return false }
        }
        letGo(except: chapter)
        if let batch = batch(of: chapter) {
            atHand = []
            (self.chapter, pages) = (chapter, batch.pages)
            return true
        }

        let isAgain = self.chapter?.id == chapter.id
        let fetched = await fetch(chapter, again: isAgain, urgency: .reading)
        guard isNewest(turn) else { return false }
        if isAgain, fetched.isEmpty, !pages.isEmpty, trouble != nil {
            trouble = nil
            return true
        }
        if !isAgain, let left = self.chapter, !pages.isEmpty { atHand = [Batch(chapter: left, pages: pages)] }
        (self.chapter, pages) = (chapter, fetched)
        return true
    }

    func turn(into chapter: HonbakoKit.Chapter) -> Bool {
        guard let batch = batch(of: chapter) else { return false }
        opened += 1
        atHand.removeAll { $0.chapter.id == chapter.id }
        if let left = self.chapter, left.id != chapter.id { put(Batch(chapter: left, pages: pages)) }
        (self.chapter, pages) = (chapter, batch.pages)
        return true
    }

    func show(_ pages: [ChapterPage], of chapter: HonbakoKit.Chapter) {
        (self.chapter, self.pages) = (chapter, pages)
        atHand.removeAll { $0.chapter.id == chapter.id }
    }

    func stop() {
        opened += 1
        cancelErrand()
    }

    @discardableResult
    func prepare(_ chapter: HonbakoKit.Chapter) async -> [ChapterPage] {
        if let batch = batch(of: chapter) { return batch.pages }
        if let errand, errand.chapter.id == chapter.id { return await errand.task.value }
        cancelErrand()
        atHand = Array(atHand.prefix(1))

        errands += 1
        let id = errands
        let urgency = HonbakoSourceUrgency.Shared(.foreground)
        let task = Task { [weak self] () -> [ChapterPage] in
            let fetched = await HonbakoSourceUrgency.$shared.withValue(urgency) {
                await self?.fetch(chapter, again: false, urgency: .foreground) ?? []
            }
            guard let self, errand?.id == id, !Task.isCancelled else { return [] }
            errand = nil
            put(Batch(chapter: chapter, pages: fetched))
            return fetched
        }
        errand = Errand(id: id, chapter: chapter, urgency: urgency, task: task)
        return await task.value
    }

    func pagesAtHand(of chapter: HonbakoKit.Chapter) -> [ChapterPage]? { batch(of: chapter)?.pages }

    func keep(_ pages: [ChapterPage], of chapter: HonbakoKit.Chapter) {
        put(Batch(chapter: chapter, pages: pages))
    }

    func letGo(except chapter: HonbakoKit.Chapter? = nil) {
        atHand.removeAll { $0.chapter.id != chapter?.id }
        if errand?.chapter.id != chapter?.id { cancelErrand() }
    }

    func rest() {
        cancelErrand()
        atHand = Array(atHand.prefix(1))
    }

    private func batch(of chapter: HonbakoKit.Chapter) -> Batch? { atHand.first { $0.chapter.id == chapter.id } }

    private func put(_ batch: Batch) {
        guard !batch.pages.isEmpty else { return }
        atHand = [batch] + atHand.filter { $0.chapter.id != batch.chapter.id }.prefix(1)
    }

    private func cancelErrand() {
        errand?.task.cancel()
        errand = nil
    }

    private func isNewest(_ turn: Int) -> Bool { turn == opened && !Task.isCancelled }

    private func fetch(_ chapter: HonbakoKit.Chapter, again: Bool, urgency: HonbakoSourceUrgency) async -> [ChapterPage] {
#if DEBUG
        if let delay = HonbakoBookOpeningDebug.pageListDelay { try? await Task.sleep(for: .seconds(delay)) }
        if let givesPages { return marked(await givesPages(chapter), in: chapter) }
#endif
        trouble = nil
        let listed: [HonbakoKit.Page]
        do {
            listed = try await list(chapter, again: again, urgency: urgency)
        } catch {
            if !HonbakoPageImageLoadCancellation.contains(error) {
                AppLog.problem("Loading the pages of \(chapter.key) failed: \(error)")
            }
            trouble = error
            return []
        }
        var pages = chapterPages(for: listed, in: chapter)
        for index in pages.indices {
            guard let store, let picture = pages[index].picture,
                  let file = await store.store(picture, chapterKey: chapter.key, pageIndex: index) else { continue }
            pages[index].content = .at(file)
        }
#if DEBUG
        if let store { pages = await HonbakoDebugWidePages.joined(pages, chapter: chapter, store: store) }
#endif
        return pages
    }

    private func list(_ chapter: HonbakoKit.Chapter, again: Bool, urgency: HonbakoSourceUrgency) async throws -> [HonbakoKit.Page] {
        let kept = ChapterIdentifier(sourceKey: manga.sourceKey, mangaKey: manga.key, chapterKey: chapter.key)
        if OfflineShelf.device.has(kept) { return await OfflineShelf.device.read(kept) }
        guard let source else { return [] }
        let manga = manga
        return try await HonbakoSourceUrgency.$current.withValue(urgency) {
            try await HonbakoChapterPageListCache.shared.pages(for: .init(source: source, manga: manga, chapter: chapter),
                                                               source: source, forceRefresh: again) {
                try await source.loadPages(manga: manga, chapter: chapter)
            }
        }
    }

    func chapterPages(for listed: [HonbakoKit.Page], in chapter: HonbakoKit.Chapter) -> [ChapterPage] {
        let sourceKey = source?.key ?? manga.sourceKey
        return marked(listed.enumerated().map { index, page in
            ChapterPage(sourceKey: sourceKey, chapterKey: chapter.key, index: index, content: page.leaf)
        }, in: chapter)
    }

    private func marked(_ pages: [ChapterPage], in chapter: HonbakoKit.Chapter) -> [ChapterPage] {
        let isJapanese = HonbakoJapaneseLanguageEligibility.allows(chapterLanguage: chapter.language,
                                                                   sourceLanguages: source?.languages ?? [])
        return pages.map { page in
            var page = page
            page.isJapanese = isJapanese
            return page
        }
    }
}

#if DEBUG
private enum HonbakoDebugWidePages {
    @MainActor static func joined(_ pages: [ChapterPage], chapter: HonbakoKit.Chapter,
                                  store: ReaderTemporaryPageStore) async -> [ChapterPage] {
        guard let list = UserDefaults.standard.string(forKey: "HonbakoDebugWidePages") else { return pages }
        var pages = pages
        for number in list.split(separator: ",").compactMap({ Int($0.trimmingCharacters(in: .whitespaces)) })
        where number >= 1 && number < pages.count {
            var halves: [UIImage] = []
            for page in [pages[number], pages[number - 1]] {
                guard let file = await store.whereabouts(of: page)?.url, file.isFileURL,
                      let picture = UIImage(contentsOfFile: file.path) else { continue }
                halves.append(picture)
            }
            guard halves.count == 2 else { continue }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let size = CGSize(width: halves[0].size.width + halves[1].size.width,
                              height: max(halves[0].size.height, halves[1].size.height))
            let wide = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                halves[0].draw(at: .zero)
                halves[1].draw(at: CGPoint(x: halves[0].size.width, y: 0))
            }
            guard let file = await store.store(wide, chapterKey: chapter.key, pageIndex: pages[number - 1].index) else { continue }
            pages[number - 1].content = .at(file)
        }
        return pages
    }
}
#endif
