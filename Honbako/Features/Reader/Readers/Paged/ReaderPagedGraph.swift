import HonbakoKit
import Nuke
import UIKit

@MainActor
final class ReaderPagedGraph {
    struct Entry {
        let canonicalPage: Int
        let page: ChapterPage
        let leaf: ReaderPageViewController
        var skipsProcessing = false
    }

    var chapter: HonbakoKit.Chapter?
    var entries: [Entry] = []
    var previousPreviews: [Entry] = []
    var previousPreviewChapter: HonbakoKit.Chapter?
    var nextPreviews: [Entry] = []
    var nextPreviewChapter: HonbakoKit.Chapter?
    var nextFarSide: Entry?
    var indexLeaf: HonbakoIndexLeafViewController?
    var holdsSpreadBehindVisiblePages = false
    var plan: ReaderBookPlan?
    var spreads: [Int: ReaderBookSpreadViewController] = [:]

    static func pairs(count: Int, wide: Set<Int>, spreads: Set<Int>, offset: Bool) -> [[Int]] {
        var pairs: [[Int]] = []
        var page = 1
        var needsOffset = offset
        while page <= count {
            let canPair = page < count && !wide.contains(page) && !wide.contains(page + 1)
            if spreads.contains(page) {
                needsOffset = false
                pairs.append([page, page + 1])
                page += 2
            } else if spreads.contains(page + 1) {
                needsOffset = false
                if page > 1, pairs.last == [page - 1], !wide.contains(page - 1), !wide.contains(page) {
                    pairs[pairs.count - 1] = [page - 1, page]
                } else {
                    pairs.append([page])
                }
                page += 1
            } else if !canPair || needsOffset {
                if canPair { needsOffset = false }
                pairs.append([page])
                page += 1
            } else {
                pairs.append([page, page + 1])
                page += 2
            }
        }
        return pairs
    }

    static func pairs(count: Int, wide: Set<Int>, spreads: Set<Int>, offset: Bool, keeping kept: [Int]) -> [[Int]]? {
        guard let first = kept.first, let last = kept.last, first >= 1, last <= count, kept.count <= 2,
              kept == Array(first...last), kept.allSatisfy({ !wide.contains($0) }) else { return nil }
        let before = pairs(count: first - 1, wide: wide.filter { $0 < first },
                           spreads: spreads.filter { $0 + 1 < first }, offset: offset)
        let after = pairs(count: count - last, wide: Set(wide.filter { $0 > last }.map { $0 - last }),
                          spreads: Set(spreads.filter { $0 > last }.map { $0 - last }), offset: false)
            .map { $0.map { $0 + last } }
        return before + [kept] + after
    }

    static func detectedSpreads(edges: [ReaderPagedSpreadContinuity.Edges?], wide: Set<Int>,
                                            readingMode: ReadingMode) -> Set<Int> {
        guard edges.count > 1 else { return [] }
        var starts = Set<Int>()
        var page = 1
        while page < edges.count {
            if !wide.contains(page), !wide.contains(page + 1),
               let earlier = edges[page - 1], let later = edges[page],
               ReaderPagedSpreadContinuity.formsSpread(earlier: earlier, later: later, readingMode: readingMode) {
                starts.insert(page)
                page += 2
            } else {
                page += 1
            }
        }
        return starts
    }
}

@MainActor
enum ReaderPagedSplitStore {
    struct Halves {
        let left: UIImage
        let right: UIImage
        let source: String?
    }

    private final class Stored {
        var halves: [Int: Halves] = [:]
        var cost = 0
    }

    nonisolated static let costLimit = 64 * 1024 * 1024

    private static let chapters: NSCache<NSString, Stored> = {
        let cache = NSCache<NSString, Stored>()
        cache.countLimit = 6
        cache.totalCostLimit = costLimit
        return cache
    }()

    static func key(manga: HonbakoKit.Manga, chapter: HonbakoKit.Chapter) -> String {
        "\(manga.identifier)/\(chapter.id)"
    }

    static func halves(for key: String) -> [Int: Halves] {
        chapters.object(forKey: key as NSString)?.halves ?? [:]
    }

    static func cost(of halves: Halves) -> Int {
        func bytes(_ image: UIImage) -> Int {
            if let cgImage = image.cgImage { return cgImage.bytesPerRow * cgImage.height }
            return Int(image.size.width * image.scale) * Int(image.size.height * image.scale) * 4
        }
        return bytes(halves.left) + bytes(halves.right)
    }

    static func store(_ halves: Halves, canonicalPage: Int, key: String, limit: Int = costLimit) {
        let chapter = chapters.object(forKey: key as NSString) ?? Stored()
        let replaced = chapter.halves[canonicalPage].map(cost(of:)) ?? 0
        let total = chapter.cost - replaced + cost(of: halves)
        guard total <= limit else { return }
        chapter.halves[canonicalPage] = halves
        chapter.cost = total
        chapters.setObject(chapter, forKey: key as NSString, cost: total)
    }

    static func clear(key: String) {
        chapters.removeObject(forKey: key as NSString)
    }

    static func source(of page: ChapterPage) -> String? { page.fileName }
}

@MainActor
enum ReaderPagedWideStore {
    private static var loaded = false
    private static var chapters: [String: [Int: String]] = [:]
    private static var order: [String] = []
    private static var unwritten: Set<String> = []
    static let chapterLimit = 120
    static let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("HonbakoPageShapes.json")

    private struct Kept: Codable, Sendable {
        var chapters: [String: [String: String]]
        var order: [String]
    }

    static func isWide(canonicalPage page: Int, source: String?, key: String) -> Bool {
        shape(canonicalPage: page, source: source, key: key) == true
    }

    static func shape(canonicalPage page: Int, source: String?, key: String) -> Bool? {
        load()
        guard let known = chapters[key]?[page], known.dropFirst() == hash(source) else { return nil }
        return known.first == "W"
    }

    static func record(canonicalPage page: Int, source: String?, wide: Bool, key: String) {
        load()
        if Choices.readsInPrivate.value { unwritten.insert(key) }
        let value = (wide ? "W" : "N") + hash(source)
        guard chapters[key]?[page] != value else { return }
        chapters[key, default: [:]][page] = value
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > chapterLimit { chapters[order.removeFirst()] = nil }
        save()
    }

    static func clear(key: String) {
        load()
        guard chapters[key] != nil || order.contains(key) else { return }
        chapters[key] = nil
        order.removeAll { $0 == key }
        save()
    }

    static func reload() {
        writes.sync {}
        pendingSave?.cancel()
        pendingSave = nil
        loaded = false
        chapters = [:]
        order = []
        unwritten = []
    }

    private static func hash(_ source: String?) -> String {
        var value: UInt64 = 0xcbf29ce484222325
        for byte in (source ?? "").utf8 {
            value ^= UInt64(byte)
            value = value &* 0x100000001b3
        }
        return String(value, radix: 36)
    }

    private static func load() {
        guard !loaded else { return }
        loaded = true
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "HonbakoDebugForgetShapes") {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        #endif
        guard !ReaderPageShapeProbe.isOff, let data = try? Data(contentsOf: fileURL),
              let kept = try? JSONDecoder().decode(Kept.self, from: data) else { return }
        chapters = kept.chapters.mapValues { byPage in
            Dictionary(byPage.compactMap { page, shape in Int(page).map { ($0, shape) } }) { first, _ in first }
        }
        order = kept.order.filter { chapters[$0] != nil }
    }

    private static var pendingSave: Task<Void, Never>?

    private static func save() {
        guard !ReaderPageShapeProbe.isOff, pendingSave == nil else { return }
        pendingSave = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            pendingSave = nil
            let kept = snapshot()
            let url = fileURL
            writes.async { Self.write(kept, to: url) }
        }
    }

    private static let writes = DispatchQueue(label: "Honbako.PageShapes.write", qos: .utility)

    static func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard !ReaderPageShapeProbe.isOff, loaded else { return }
        write()
    }

    private static func write() {
        let kept = snapshot()
        let url = fileURL
        writes.sync { Self.write(kept, to: url) }
    }

    private static func snapshot() -> Kept {
        let written = order.filter { !unwritten.contains($0) }
        let pages = Dictionary(uniqueKeysWithValues: written.compactMap { key in
            chapters[key].map { byPage in
                (key, Dictionary(byPage.map { page, shape in (String(page), shape) }) { first, _ in first })
            }
        })
        return Kept(chapters: pages, order: written)
    }

    nonisolated private static func write(_ kept: Kept, to url: URL) {
        guard let data = try? JSONEncoder().encode(kept) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

extension ReaderPagedViewController {
    var pageViewControllers: [ReaderPageViewController] {
        graph.previousPreviews.map(\.leaf) + graph.entries.map(\.leaf) + graph.nextPreviews.map(\.leaf)
    }

    var displayPageCount: Int { graph.entries.count }
    var firstDisplayPage: Int { graph.indexLeaf != nil ? 0 : 1 }
    var bookPlan: ReaderBookPlan? { graph.plan }

    var previewDisplayPages: (previous: ClosedRange<Int>?, next: ClosedRange<Int>?) {
        let before = graph.previousPreviews.count
        let after = graph.nextPreviews.count
        return (before > 0 ? (1 - before)...0 : nil,
                after > 0 ? (displayPageCount + 1)...(displayPageCount + after) : nil)
    }

    func clearPageGraph() {
        pageViewControllers.forEach { $0.honbakoReleasePreloadedImage() }
        graph.nextFarSide?.leaf.honbakoReleasePreloadedImage()
        graph.chapter = nil
        graph.entries = []
        graph.previousPreviews = []
        graph.previousPreviewChapter = nil
        graph.nextPreviews = []
        graph.nextPreviewChapter = nil
        graph.nextFarSide = nil
        graph.indexLeaf = nil
        graph.plan = nil
        graph.spreads.removeAll()
    }

    func loadPageControllers(chapter: HonbakoKit.Chapter, carrying: [ReaderPagedGraph.Entry] = []) {
        let pages = pageList.pages
        let carried = carrying.filter { $0.page.chapterKey == chapter.key }
        graph.chapter = chapter
        graph.spreads.removeAll()
        graph.plan = nil
        graph.previousPreviews = []
        graph.previousPreviewChapter = nil
        graph.nextPreviews = []
        graph.nextPreviewChapter = nil
        graph.nextFarSide = nil
        navigation.lastSettledPage = nil
        graph.entries = pages.enumerated().map { index, page in
            .init(canonicalPage: index + 1, page: page, leaf: makeImageLeaf())
        }
        navigation.deferredWideLeaves.removeAll()
        shapeProbe.cancelPending()
        restoreCachedSplits(chapter: chapter,
                            keeping: Set(carried.filter { !$0.skipsProcessing }.map(\.canonicalPage)))
        adopt(carried)
        if let index = honbakoOpeningIndex, index.applies(to: chapter) {
            let leaf = graph.indexLeaf.flatMap { existing in
                existing.index.openingChapterKey == index.openingChapterKey ? existing : nil
            } ?? HonbakoIndexLeafViewController(index: index)
            leaf.onSelectChapter = { [weak self] in self?.honbakoSelectIndexChapter?($0) }
            graph.indexLeaf = leaf
        } else {
            graph.indexLeaf = nil
        }
        rebuildBookPlan()
        for entry in carried where !entry.leaf.isWideImage { measureSpreadEdges(of: entry.leaf) }
    }

    private func adopt(_ carried: [ReaderPagedGraph.Entry]) {
        var byPage: [Int: [ReaderPagedGraph.Entry]] = [:]
        for entry in carried { byPage[entry.canonicalPage, default: []].append(entry) }
        for (page, leaves) in byPage {
            let indices = graph.entries.indices.filter { graph.entries[$0].canonicalPage == page }
            guard indices.count == leaves.count,
                  zip(indices, leaves).allSatisfy({ graph.entries[$0.0].skipsProcessing == $0.1.skipsProcessing }) else { continue }
            for (index, entry) in zip(indices, leaves) { graph.entries[index] = entry }
        }
    }

    func refreshPageGraphNeighbours() {
        guard graph.chapter != nil else { return }
        var changed = false
        if graph.previousPreviewChapter?.id != previousChapter?.id || graph.indexLeaf != nil, !graph.previousPreviews.isEmpty {
            releasePreviews(graph.previousPreviews)
            graph.previousPreviews = []
            graph.previousPreviewChapter = nil
            changed = true
        }
        if graph.nextPreviewChapter?.id != nextChapter?.id, !graph.nextPreviews.isEmpty {
            releasePreviews(graph.nextPreviews + (graph.nextFarSide.map { [$0] } ?? []))
            graph.nextPreviews = []
            graph.nextPreviewChapter = nil
            graph.nextFarSide = nil
            if !chapterAd.isShowing { honbakoRemoveChapterAd() }
            changed = true
        }
        guard changed else { return }
        graph.spreads.removeAll()
        rebuildBookPlan()
    }

    private func releasePreviews(_ previews: [ReaderPagedGraph.Entry]) {
        let visible = Set(imageLeaves(in: pager?.viewControllers ?? []).map(ObjectIdentifier.init))
        for entry in previews where !visible.contains(ObjectIdentifier(entry.leaf)) { entry.leaf.honbakoReleasePreloadedImage() }
    }

    func previewEntries(of neighbour: HonbakoKit.Chapter, pages: [ChapterPage], before: Bool) -> [ReaderPagedGraph.Entry] {
        guard !pages.isEmpty else { return [] }
        let group: [Int]
        if pairsPages {
            let pairs = previewPairs(of: neighbour, pages: pages)
            group = (before ? pairs.pairs.last : pairs.pairs.first) ?? []
        } else {
            group = [before ? pages.count : 1]
        }
        return group.map { .init(canonicalPage: $0, page: pages[$0 - 1], leaf: makeImageLeaf()) }
    }

    private func previewPairs(of neighbour: HonbakoKit.Chapter, pages: [ChapterPage]) -> (pairs: [[Int]], wide: Set<Int>) {
        let key = ReaderPagedSplitStore.key(manga: manga, chapter: neighbour)
        let splitting = UserDefaults.standard.bool(forKey: "Reader.splitWideImages")
        let wide = splitting ? Set<Int>() : Set(pages.indices.map { $0 + 1 }.filter { page in
            ReaderPagedWideStore.isWide(canonicalPage: page, source: ReaderPagedSplitStore.source(of: pages[page - 1]), key: key)
        })
        let edges = pages.enumerated().map { index, page in
            ReaderPagedSpreadStore.edges(canonicalPage: index + 1, source: ReaderPagedSplitStore.source(of: page), key: key)
        }
        let spreads = ReaderPagedGraph.detectedSpreads(edges: edges, wide: wide, readingMode: readingMode)
        return (ReaderPagedGraph.pairs(count: pages.count, wide: wide, spreads: spreads, offset: pageOffset), wide)
    }

    private func nextFarSidePage(of neighbour: HonbakoKit.Chapter, pages: [ChapterPage]) -> Int? {
        guard pairsPages, !pages.isEmpty else { return nil }
        let shape = previewPairs(of: neighbour, pages: pages)
        guard shape.pairs.count > 1, let first = shape.pairs.first, first.count == 1, !shape.wide.contains(first[0]) else { return nil }
        return shape.pairs[1].first
    }

    private func refreshNextFarSide(of neighbour: HonbakoKit.Chapter, pages: [ChapterPage]) {
        let page = nextFarSidePage(of: neighbour, pages: pages)
        if let current = graph.nextFarSide, current.canonicalPage == page, current.page.chapterKey == neighbour.key { return }
        graph.nextFarSide?.leaf.honbakoReleasePreloadedImage()
        graph.nextFarSide = page.map { .init(canonicalPage: $0, page: pages[$0 - 1], leaf: makeImageLeaf()) }
        if let entry = graph.nextFarSide { entry.leaf.setPage(entry.page, sourceId: sourceId) }
    }

    @discardableResult
    func installPreviews(of neighbour: HonbakoKit.Chapter, pages: [ChapterPage], before: Bool) -> Bool {
        guard graph.chapter != nil, before ? (graph.indexLeaf == nil && previousChapter?.id == neighbour.id)
                : nextChapter?.id == neighbour.id else { return false }
        let current = before ? graph.previousPreviews : graph.nextPreviews
        let currentChapter = before ? graph.previousPreviewChapter : graph.nextPreviewChapter
        if currentChapter?.id == neighbour.id, !current.isEmpty { return true }
        let entries = previewEntries(of: neighbour, pages: pages, before: before)
        if before {
            graph.previousPreviews = entries
            graph.previousPreviewChapter = neighbour
        } else {
            graph.nextPreviews = entries
            graph.nextPreviewChapter = neighbour
        }
        for entry in entries { entry.leaf.setPage(entry.page, sourceId: sourceId) }
        if !before { refreshNextFarSide(of: neighbour, pages: pages) }
        previewsChanged()
        if !before { honbakoPrepareChapterAd() }
        return true
    }

    func reshapePreviews() {
        for before in [true, false] {
            guard let neighbour = before ? graph.previousPreviewChapter : graph.nextPreviewChapter else { continue }
            let old = before ? graph.previousPreviews : graph.nextPreviews
            guard let pages = pageList.pagesAtHand(of: neighbour) else { continue }
            if !before { refreshNextFarSide(of: neighbour, pages: pages) }
            let shaped = previewEntries(of: neighbour, pages: pages, before: before).map { entry in
                old.first { $0.canonicalPage == entry.canonicalPage && !$0.skipsProcessing } ?? entry
            }
            guard shaped.map(\.canonicalPage) != old.map(\.canonicalPage) else { continue }
            let kept = Set(shaped.map { ObjectIdentifier($0.leaf) })
            for entry in old where !kept.contains(ObjectIdentifier(entry.leaf)) { entry.leaf.honbakoReleasePreloadedImage() }
            if before { graph.previousPreviews = shaped } else { graph.nextPreviews = shaped }
            for entry in shaped { entry.leaf.setPage(entry.page, sourceId: sourceId) }
            if !before { honbakoPrepareChapterAd() }
        }
    }

    private func isNeighbourLeaf(_ leaf: ReaderPageViewController) -> Bool {
        (graph.previousPreviews + graph.nextPreviews + (graph.nextFarSide.map { [$0] } ?? [])).contains { $0.leaf === leaf }
    }

    func previewsChanged() {
        let previous = graph.plan
        rebuildBookPlan()
        guard graph.plan != previous, let pager, !(pager is HonbakoPageCurlViewController),
              let visible = pager.viewControllers, !visible.isEmpty else { return }
        if turning, navigation.slidingTo == nil {
            navigation.neighboursChangedDuringTurn = true
            return
        }
        if visible.allSatisfy({ controller in graph.spreads.values.contains { $0 === controller } || !(controller is ReaderBookSpreadViewController) }) {
            pager.setViewControllers(visible, direction: .forward, animated: false)
        }
    }

    func edgeEntries(last: Bool) -> [ReaderPagedGraph.Entry] {
        guard displayPageCount > 0 else { return [] }
        let edge = last ? displayPageCount : 1
        guard let plan = graph.plan, let group = plan.groupIndex(containingCanonicalIndex: edge) else {
            return [graph.entries[edge - 1]]
        }
        let pages = Set(plan.groups[group].compactMap(\.canonicalIndex)).filter { $0 >= 1 && $0 <= displayPageCount }.sorted()
        return pages.map { graph.entries[$0 - 1] }
    }

    func makeImageLeaf() -> ReaderPageViewController {
        let leaf = ReaderPageViewController(type: .page, host: host, temporaryPageStore: temporaryPageStore)
        leaf.onReferenceContentChanged = { [weak self, weak leaf] in
            guard let self, let leaf else { return }
            pageContentChanged(of: leaf)
            guard leaf.pageView?.imageView.image != nil, isNeighbourLeaf(leaf) else { return }
            (pager as? HonbakoPageCurlViewController)?.neighbourMayBeReady()
        }
        leaf.onLoaded = { [weak self, weak leaf] shape in
            guard let self, let leaf else { return }
            let wide = shape.isWide
            guard graph.entries.contains(where: { $0.leaf === leaf }) else {
                previewShapeChanged(leaf, wide: wide)
                return
            }
            let assumedWide = graph.entries.first { $0.leaf === leaf }.map { self.remembersWide($0, key: self.rememberedShapesKey) } ?? false
            refreshWideHalves(of: leaf)
            #if DEBUG
            ReaderSpreadDebugLog.note("WIDE page \(graph.entries.firstIndex { $0.leaf === leaf }.map { $0 + 1 } ?? -1) wide \(wide) assumedWide \(assumedWide) visible \((pager?.viewControllers ?? []).flatMap(displayPages(in:)).sorted()) turning \(turning)")
            #endif
            recordWideness(of: leaf, wide: wide)
            if !wide { measureSpreadEdges(of: leaf) }
            guard wide || assumedWide else { return }
            updateWideLeaf(leaf)
        }
        return leaf
    }

    private func previewShapeChanged(_ leaf: ReaderPageViewController, wide: Bool) {
        let sides: [(entries: [ReaderPagedGraph.Entry], chapter: HonbakoKit.Chapter?, before: Bool)] = [
            (graph.previousPreviews, graph.previousPreviewChapter, true),
            (graph.nextPreviews, graph.nextPreviewChapter, false)
        ]
        guard let side = sides.first(where: { $0.entries.contains { $0.leaf === leaf } }), let chapter = side.chapter,
              let entry = side.entries.first(where: { $0.leaf === leaf }), !leaf.honbakoImageLoadFailed else { return }
        let key = ReaderPagedSplitStore.key(manga: manga, chapter: chapter)
        ReaderPagedWideStore.record(canonicalPage: entry.canonicalPage, source: ReaderPagedSplitStore.source(of: entry.page),
                                    wide: wide, key: key)
        guard wide, side.entries.count > 1, pairsPages else { return }
        let kept = side.before ? side.entries.last! : side.entries.first!
        guard !turning, navigation.finishMove == nil else { return }
        let dropped = side.entries.filter { $0.leaf !== kept.leaf }
        if side.before { graph.previousPreviews = [kept] } else { graph.nextPreviews = [kept] }
        releasePreviews(dropped)
        graph.spreads.removeAll()
        previewsChanged()
    }

    func wideHalves(of leaf: ReaderPageViewController) -> [ReaderBookWideLeafViewController] {
        let controllers = Array(graph.spreads.values) + (pager?.viewControllers ?? [])
        var seen = Set<ObjectIdentifier>()
        return controllers.flatMap { ($0 as? ReaderBookSpreadViewController)?.leaves ?? [$0] }
            .compactMap { $0 as? ReaderBookWideLeafViewController }
            .filter { $0.canonicalController === leaf && seen.insert(ObjectIdentifier($0)).inserted }
    }

    private func refreshWideHalves(of leaf: ReaderPageViewController) {
        for half in wideHalves(of: leaf) { half.refreshImage() }
    }

    func honbakoPagesBeforeSpread(limit: Int) -> [UIImage] {
        if let plan = graph.plan { return pagesBeforeSpread(in: plan, limit: limit) }
        let visible = (pager?.viewControllers ?? []).flatMap(displayPages(in:)).filter { $0 > 0 && $0 <= displayPageCount }
        guard let first = visible.min(), first > 1, limit > 0 else { return [] }
        let canonical = Set(visible.map(actualPageIndex(from:)))
        var seen = canonical
        var pages: [UIImage] = []
        for page in stride(from: first - 1, through: 1, by: -1) where pages.count < limit {
            let entry = graph.entries[page - 1]
            guard seen.insert(entry.canonicalPage).inserted else { continue }
            guard let image = entry.leaf.pageView?.imageView.image ?? passedPages[entry.canonicalPage], let cgImage = image.cgImage,
                  image.size.width > 0, image.size.height > 0 else { break }
            guard image.size.width > image.size.height * 1.1 else { pages.append(image); continue }
            let width = cgImage.width / 2
            let left = cgImage.cropping(to: CGRect(x: 0, y: 0, width: width, height: cgImage.height))
            let right = cgImage.cropping(to: CGRect(x: width, y: 0, width: cgImage.width - width, height: cgImage.height))
            let halves = readingMode == .rtl ? [left, right] : [right, left]
            pages += halves.compactMap { $0.map { UIImage(cgImage: $0, scale: image.scale, orientation: image.imageOrientation) } }
        }
        return Array(pages.prefix(limit))
    }

    private func pagesBeforeSpread(in plan: ReaderBookPlan, limit: Int) -> [UIImage] {
        var pages: [UIImage] = []
        for slot in slotsBeforeSpread(limit: limit) {
            switch slot {
                case .page, .wideLeft, .wideRight:
                    guard let print = showThroughPrint(of: slot) ?? passedPrint(of: slot), let cgImage = print.image.cgImage,
                          print.image.size.width > 0, print.image.size.height > 0 else { return pages }
                    guard print.crop.width < 1 else { pages.append(print.image); continue }
                    let crop = CGRect(x: print.crop.minX * CGFloat(cgImage.width), y: 0,
                                      width: print.crop.width * CGFloat(cgImage.width), height: CGFloat(cgImage.height)).integral
                    guard let half = cgImage.cropping(to: crop) else { return pages }
                    pages.append(UIImage(cgImage: half, scale: print.image.scale, orientation: print.image.imageOrientation))
                case .blank:
                    if !pages.isEmpty, plan.groupIndex(containing: slot) == 0 { return pages }
                    pages.append(blankPrint(behind: plan.slot(behind: slot, readingMode: readingMode)))
            }
        }
        return pages
    }

    func slotsBeforeSpread(limit: Int) -> [ReaderBookPlan.Slot] {
        let visible = (pager?.viewControllers ?? []).flatMap(displayPages(in:)).filter { $0 > 0 && $0 <= displayPageCount }
        guard let first = visible.min(), limit > 0 else { return [] }
        guard let plan = graph.plan else {
            return stride(from: first - 1, through: 1, by: -1).prefix(limit).map { .page($0) }
        }
        guard let current = plan.groupIndex(containingCanonicalIndex: first) else { return [] }
        var slots: [ReaderBookPlan.Slot] = []
        for group in stride(from: current - 1, through: 0, by: -1) where slots.count < limit {
            for slot in plan.readingSlots(in: group, readingMode: readingMode).reversed() where slots.count < limit {
                if let page = slot.canonicalIndex, page < 1 || page > displayPageCount { return slots }
                slots.append(slot)
            }
        }
        return slots
    }

    private func passedPrint(of slot: ReaderBookPlan.Slot) -> (image: UIImage, crop: CGRect)? {
        guard let page = slot.canonicalIndex, let image = passedPages[actualPageIndex(from: page)] else { return nil }
        let crop = switch slot {
            case .wideLeft: CGRect(x: 0, y: 0, width: 0.5, height: 1)
            case .wideRight: CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
            default: CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        return (image, crop)
    }

    private func blankPrint(behind slot: ReaderBookPlan.Slot?) -> UIImage {
        let print = slot.flatMap(showThroughPrint(of:))
        let ghost = print.flatMap { HonbakoPaperShowThrough.upright($0.image) }
            .flatMap { image in print.flatMap { HonbakoPaperShowThrough.ghost(of: image, crop: $0.crop) } }
        if let ghost { return UIImage(cgImage: ghost) }
        let size = graph.entries.first?.leaf.pageView?.imageView.image?.size ?? CGSize(width: 2, height: 3)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: max(1, size.width / 50), height: max(1, size.height / 50)),
                                       format: format).image { _ in }
    }

    var honbakoEarlierPagesPending: Bool {
        let visible = (pager?.viewControllers ?? []).flatMap(displayPages(in:)).filter { $0 > 0 && $0 <= displayPageCount }
        guard let first = visible.min(), first > 1 else { return false }
        return stride(from: first - 1, through: max(1, first - Self.earlierPagesLoaded), by: -1).contains {
            let entry = graph.entries[$0 - 1]
            return entry.leaf.pageView?.imageView.image == nil && passedPages[entry.canonicalPage] == nil
                && !entry.leaf.honbakoHasFinishedLoading
        }
    }

    func entry(atDisplayPage page: Int) -> ReaderPagedGraph.Entry? {
        if page >= 1, page <= displayPageCount { return graph.entries[page - 1] }
        if page <= 0 {
            let index = graph.previousPreviews.count - 1 + page
            return graph.previousPreviews.indices.contains(index) ? graph.previousPreviews[index] : nil
        }
        let index = page - displayPageCount - 1
        return graph.nextPreviews.indices.contains(index) ? graph.nextPreviews[index] : nil
    }

    func loadPage(at page: Int) {
        guard let entry = entry(atDisplayPage: page) else { return }
        entry.leaf.setPage(entry.page, sourceId: sourceId, skipProcessing: entry.skipsProcessing)
    }

    func preloadWindow(around page: Int, visibleCount: Int) -> ClosedRange<Int>? {
        HonbakoPagePreloadWindow.range(around: page, visibleCount: visibleCount, turnSize: pairsPages ? 2 : 1,
                                       travellingBack: navigation.travellingBack, total: displayPageCount)
    }

    func loadNeighbourhood(around page: Int, visibleCount: Int) {
        guard let window = preloadWindow(around: page, visibleCount: visibleCount) else { return }
        let opening = host?.isOpeningBook == true
        for page in HonbakoPagePreloadWindow.loadingOrder(of: window, firstVisiblePage: page, visibleCount: visibleCount,
                                                          travellingBack: navigation.travellingBack,
                                                          openingPast: opening ? Self.earlierPagesLoaded : 0) {
            loadPage(at: page)
        }
    }

    func fetchImages(of range: ClosedRange<Int>) {
        let first = max(1, range.lowerBound)
        let last = min(displayPageCount, range.upperBound)
        guard first <= last else { return }
        for page in first...last { loadPage(at: page) }
    }

    func actualPageIndex(from page: Int) -> Int {
        guard page > 0, page <= displayPageCount else { return page }
        return graph.entries[page - 1].canonicalPage
    }

    func showPageNumber(forCanonicalPage page: Int) -> Int {
        if let index = graph.entries.firstIndex(where: { $0.canonicalPage == page }) { return index + 1 }
        return page
    }

    func displayPages(in controller: UIViewController) -> [Int] {
        if let spread = controller as? ReaderBookSpreadViewController {
            var pages = Set(spread.leaves.flatMap(displayPages(in:)))
            if pages.contains(1), graph.indexLeaf != nil { pages.remove(0) }
            return pages.sorted()
        }
        if let wide = controller as? ReaderBookWideLeafViewController {
            return displayPages(in: wide.canonicalController)
        }
        if let leaf = controller as? ReaderPageViewController {
            if let index = graph.entries.firstIndex(where: { $0.leaf === leaf }) { return [index + 1] }
            if let index = graph.previousPreviews.firstIndex(where: { $0.leaf === leaf }) {
                return [index - graph.previousPreviews.count + 1]
            }
            if let index = graph.nextPreviews.firstIndex(where: { $0.leaf === leaf }) { return [displayPageCount + 1 + index] }
        }
        if controller === graph.indexLeaf { return [0] }
        return []
    }

    func showsOnlyPreview(_ controller: UIViewController) -> Bool {
        let pages = displayPages(in: controller)
        return !pages.isEmpty && !containsIndexLeaf(controller) && pages.allSatisfy { $0 < 1 || $0 > displayPageCount }
    }

    func containsIndexLeaf(_ controller: UIViewController) -> Bool {
        controller === graph.indexLeaf
            || (controller as? ReaderBookSpreadViewController)?.leaves.contains { $0 === graph.indexLeaf } == true
    }

    func previewIsPrinted(_ controller: UIViewController) -> Bool {
        displayPages(in: controller).compactMap(entry(atDisplayPage:)).allSatisfy { entry in
            entry.leaf.honbakoHasFinishedLoading
                && (entry.leaf.pageView?.honbakoIsImageReady == true || entry.leaf.honbakoImageLoadFailed)
        }
    }

    func visibleActualPageRange(in controller: UIViewController) -> ClosedRange<Int>? {
        visibleActualPageRange(in: [controller])
    }

    func visibleActualPageRange(in controllers: [UIViewController]) -> ClosedRange<Int>? {
        let pages = controllers.flatMap(displayPages(in:))
            .filter { $0 > 0 && $0 <= displayPageCount }.map(actualPageIndex(from:))
        guard let lower = pages.min(), let upper = pages.max() else { return nil }
        return lower...upper
    }

    func imageLeaves(in controllers: [UIViewController]) -> [ReaderPageViewController] {
        let pages = Set(controllers.flatMap(displayPages(in:))).sorted()
        return pages.compactMap { page in
            guard let leaf = baseLeaf(for: page), case .page = leaf.type else { return nil }
            return leaf
        }
    }

    var honbakoScrubberPageCount: Int { displayPageCount }
    var honbakoScrubberCurrentPage: Int {
        let leadingPage = (pager?.viewControllers ?? []).flatMap(displayPages(in:)).min() ?? currentPage
        return min(max(1, leadingPage), max(1, displayPageCount))
    }

    var honbakoScrubberSpreads: [[Int]] {
        guard let plan = graph.plan else { return graph.entries.indices.map { [$0 + 1] } }
        return plan.groups.compactMap { slots in
            let pages = Set(slots.compactMap(\.canonicalIndex)).filter { $0 > 0 && $0 <= displayPageCount }.sorted()
            return pages.isEmpty ? nil : pages
        }
    }

    func honbakoPageForScrubber(_ page: Int) -> ChapterPage? {
        guard page > 0, page <= displayPageCount else { return nil }
        return graph.entries[page - 1].page
    }

    private func baseLeaf(for page: Int) -> ReaderPageViewController? {
        entry(atDisplayPage: page)?.leaf
    }

    func controller(forDisplayPage page: Int) -> UIViewController? {
        guard let plan = graph.plan else {
            if page == 0, let index = graph.indexLeaf { return index }
            guard page >= 0, page <= displayPageCount + 1 else { return nil }
            return baseLeaf(for: page)
        }
        let destination = page == 0 && graph.indexLeaf != nil ? 1 : page
        guard let group = plan.groupIndex(containingCanonicalIndex: destination) else { return nil }
        if let spread = graph.spreads[group] { return spread }
        var leaves = plan.physicalSlots(in: group, readingMode: .ltr).compactMap(bookLeaf(for:))
        if destination == 1, let index = graph.indexLeaf, let first = baseLeaf(for: 1) {
            leaves = [index, first]
        }
        guard leaves.count == 2 else { return nil }
        if readingMode == .rtl, !(leaves[0] is ReaderBookWideLeafViewController) { leaves.reverse() }
        let spread = ReaderBookSpreadViewController(leaves: leaves, readsRightToLeft: readingMode == .rtl)
        graph.spreads[group] = spread
        return spread
    }

    private func bookLeaf(for slot: ReaderBookPlan.Slot) -> UIViewController? {
        switch slot {
            case .page(let page): baseLeaf(for: page)
            case .wideLeft(let page): baseLeaf(for: page).map { wideLeaf(of: $0, side: .left) }
            case .wideRight(let page): baseLeaf(for: page).map { wideLeaf(of: $0, side: .right) }
            case .blank: makeBlankLeaf(for: slot)
        }
    }

    private func wideLeaf(of leaf: ReaderPageViewController, side: ReaderBookWideLeafViewController.Side) -> ReaderBookWideLeafViewController {
        leaf.loadPageView()
        return ReaderBookWideLeafViewController(canonicalController: leaf, side: side)
    }

    private func makeBlankLeaf(for slot: ReaderBookPlan.Slot) -> ReaderPageViewController {
        let leaf = ReaderPageViewController(type: .blank, host: host)
        leaf.showThroughPending = { [weak self] in
            guard let back = self?.farSide(of: slot) else { return false }
            return back.leaf.pageView?.imageView.image == nil && back.leaf.honbakoIsLoading
        }
        leaf.showThroughSource = { [weak self] in
            guard let back = self?.farSide(of: slot), let image = back.leaf.pageView?.imageView.image else { return nil }
            return (image, back.crop)
        }
        return leaf
    }

    private func farSide(of slot: ReaderBookPlan.Slot) -> (leaf: ReaderPageViewController, crop: CGRect)? {
        guard let plan = graph.plan else { return nil }
        if let back = plan.slot(behind: slot, readingMode: readingMode) {
            switch back {
                case .page(let page):
                    return baseLeaf(for: page).map { ($0, CGRect(x: 0, y: 0, width: 1, height: 1)) }
                case .wideLeft(let page), .wideRight(let page):
                    let left: Bool = if case .wideLeft = back { true } else { false }
                    return baseLeaf(for: page).map { ($0, CGRect(x: left ? 0 : 0.5, y: 0, width: 0.5, height: 1)) }
                case .blank:
                    return nil
            }
        }
        guard let farSide = graph.nextFarSide, let group = plan.groupIndex(containing: slot), group == plan.groups.count - 1,
              plan.groups[group].contains(where: { ($0.canonicalIndex ?? 0) > displayPageCount }),
              plan.readingSlots(in: group, readingMode: readingMode).last == slot else { return nil }
        let crop = farSide.leaf.isWideImage
            ? CGRect(x: readingMode == .rtl ? 0.5 : 0, y: 0, width: 0.5, height: 1)
            : CGRect(x: 0, y: 0, width: 1, height: 1)
        return (farSide.leaf, crop)
    }

    private func showThroughPrint(of slot: ReaderBookPlan.Slot) -> (image: UIImage, crop: CGRect)? {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        switch slot {
            case .page(let page):
                guard let image = baseLeaf(for: page)?.pageView?.imageView.image else { return nil }
                return (image, whole)
            case .wideLeft(let page), .wideRight(let page):
                let left: Bool = if case .wideLeft = slot { true } else { false }
                guard let image = baseLeaf(for: page)?.pageView?.imageView.image else { return nil }
                return (image, CGRect(x: left ? 0 : 0.5, y: 0, width: 0.5, height: 1))
            case .blank:
                return nil
        }
    }

    func refreshBlankLeaves() {
        for spread in graph.spreads.values {
            for case let leaf as ReaderPageViewController in spread.leaves where leaf.isBlankLeaf {
                leaf.refreshShowThrough()
            }
        }
    }

    private func shownPageGroup(in plan: ReaderBookPlan?, visible: Set<Int>) -> [Int]? {
        guard let plan, !visible.isEmpty, graph.indexLeaf == nil,
              visible.allSatisfy({ (1...max(1, displayPageCount)).contains($0) }) else { return nil }
        let groups = plan.groups.filter { group in group.contains { $0.canonicalIndex.map(visible.contains) ?? false } }
        guard groups.count == 1, let group = groups.first else { return nil }
        var pages: [Int] = []
        for slot in group {
            switch slot {
                case .page(let page): pages.append(page)
                case .blank: continue
                case .wideLeft, .wideRight: return nil
            }
        }
        return pages.isEmpty ? nil : pages.sorted()
    }

    func rebuildBookPlan(_ caller: StaticString = #function) {
        guard pairsPages, graph.chapter != nil, displayPageCount > 0 else {
            graph.plan = nil
            graph.spreads.removeAll()
            return
        }
        let remembered = rememberedShapesKey
        let wide = Set(graph.entries.indices.filter { index in
            let entry = graph.entries[index]
            return entry.leaf.isWideImage
                || (!entry.leaf.honbakoHasFinishedLoading || entry.leaf.honbakoImageLoadFailed) && remembersWide(entry, key: remembered)
        }.map { $0 + 1 })
        var spreads = detectedSpreads(excluding: wide)
        let visible = Set((pager?.viewControllers ?? []).flatMap(displayPages(in:)))
        let held = spreads.filter { visible.contains($0 + 1) && !visible.contains($0) }
        spreads.subtract(held)
        graph.holdsSpreadBehindVisiblePages = !held.isEmpty
        var pairs = ReaderPagedGraph.pairs(count: displayPageCount, wide: wide, spreads: spreads, offset: pageOffset)
        if let shown = shownPageGroup(in: graph.plan, visible: visible), !pairs.contains(shown),
           let kept = ReaderPagedGraph.pairs(count: displayPageCount, wide: wide, spreads: spreads,
                                             offset: pageOffset, keeping: shown) {
            #if DEBUG
            let natural = Set(pairs.filter { $0.count == 1 }.flatMap { $0 })
            let lone = kept.filter { $0.count == 1 && !wide.contains($0[0]) && !natural.contains($0[0]) }.flatMap { $0 }
            ReaderSpreadDebugLog.note("FALLBACK chapter \(graph.chapter?.key ?? "-") kept \(shown) lone pages \(lone)")
            #endif
            pairs = kept
        }
        if graph.indexLeaf != nil, pairs.first == [1, 2] {
            pairs.replaceSubrange(0...0, with: [[1], [2]])
        }
        var previewWide = Set<Int>()
        var groups: [[Int]] = []
        if graph.indexLeaf == nil, let range = previewDisplayPages.previous {
            groups.append(Array(range))
            if range.count == 1, graph.previousPreviews[0].leaf.isWideImage { previewWide.insert(range.lowerBound) }
        }
        groups += pairs
        if let range = previewDisplayPages.next {
            groups.append(Array(range))
            if range.count == 1, graph.nextPreviews[0].leaf.isWideImage { previewWide.insert(range.lowerBound) }
        }
        let plan = ReaderBookPlan(canonicalGroups: groups, wideIndices: wide.union(previewWide), readingMode: .ltr,
                                  frontmatterIndex: graph.indexLeaf == nil ? nil : 1)
        #if DEBUG
        if graph.plan != plan, ReaderSpreadDebugLog.isOn {
            let shown = visible.sorted()
            func around(_ plan: ReaderBookPlan?) -> String {
                guard let plan, let first = shown.first,
                      let at = plan.groups.firstIndex(where: { $0.contains(.page(first)) || $0.contains(.wideLeft(first)) || $0.contains(.wideRight(first)) })
                else { return "-" }
                func name(_ slot: ReaderBookPlan.Slot) -> String {
                    switch slot {
                        case .page(let i): "\(i)"
                        case .wideLeft(let i): "\(i)L"
                        case .wideRight(let i): "\(i)R"
                        case .blank(let i): "b\(i)"
                    }
                }
                return plan.groups[max(0, at - 3)...min(plan.groups.count - 1, at + 3)]
                    .map { "(" + $0.map(name).joined(separator: ",") + ")" }.joined(separator: " ")
            }
            let visibleGroupKept = graph.plan.map { old in
                old.groups.filter { group in group.contains { $0.canonicalIndex.map(shown.contains) ?? false } }
                    .allSatisfy(plan.groups.contains)
            } ?? true
            ReaderSpreadDebugLog.note("PLAN \(caller) chapter \(graph.chapter?.key ?? "-") visible \(shown) wide \(wide.sorted()) spreads \(spreads.sorted()) held \(held.sorted()) visibleGroupKept \(visibleGroupKept) old [\(around(graph.plan))] new [\(around(plan))]")
        }
        #endif
        if graph.plan != plan {
            var retained: [Int: ReaderBookSpreadViewController] = [:]
            for (oldGroup, spread) in graph.spreads {
                guard let oldSlots = graph.plan?.groups[oldGroup], let newGroup = plan.groups.firstIndex(of: oldSlots)
                else { continue }
                retained[newGroup] = spread
            }
            graph.spreads = retained
            graph.plan = plan
        }
    }

    private var wideStoreKey: String? {
        graph.chapter.map { ReaderPagedSplitStore.key(manga: manga, chapter: $0) }
    }

    private var rememberedShapesKey: String? {
        UserDefaults.standard.bool(forKey: "Reader.splitWideImages") ? nil : wideStoreKey
    }

    private func remembersWide(_ entry: ReaderPagedGraph.Entry, key: String?) -> Bool {
        guard let key, !entry.skipsProcessing else { return false }
        return ReaderPagedWideStore.isWide(canonicalPage: entry.canonicalPage,
                                           source: ReaderPagedSplitStore.source(of: entry.page), key: key)
    }

    func isWidePage(_ entry: ReaderPagedGraph.Entry) -> Bool {
        if entry.leaf.isWideImage || entry.skipsProcessing { return true }
        guard let key = wideStoreKey else { return false }
        return ReaderPagedWideStore.isWide(canonicalPage: entry.canonicalPage,
                                           source: ReaderPagedSplitStore.source(of: entry.page), key: key)
    }

    private func detectedSpreads(excluding wide: Set<Int>) -> Set<Int> {
        guard let key = wideStoreKey, displayPageCount > 1 else { return [] }
        let edges = graph.entries.map { entry -> ReaderPagedSpreadContinuity.Edges? in
            entry.skipsProcessing ? nil : ReaderPagedSpreadStore.edges(
                canonicalPage: entry.canonicalPage, source: ReaderPagedSplitStore.source(of: entry.page), key: key)
        }
        return ReaderPagedGraph.detectedSpreads(edges: edges, wide: wide, readingMode: readingMode)
    }

    private func measureSpreadEdges(of leaf: ReaderPageViewController) {
        guard let entry = graph.entries.first(where: { $0.leaf === leaf }), !entry.skipsProcessing,
              let key = wideStoreKey, let print = leaf.pageView?.imageView.image,
              print.imageOrientation == .up, let image = print.cgImage else { return }
        let source = ReaderPagedSplitStore.source(of: entry.page)
        let canonicalPage = entry.canonicalPage
        guard ReaderPagedSpreadStore.edges(canonicalPage: canonicalPage, source: source, key: key) == nil else { return }
        Task { [weak self, weak leaf] in
            let edges = await Task.detached(priority: .utility) { ReaderPagedSpreadContinuity.edges(of: image) }.value
            guard let edges else { return }
            let canonicalPage = self?.graph.entries.first { $0.leaf === leaf }?.canonicalPage ?? canonicalPage
            ReaderPagedSpreadStore.record(edges, canonicalPage: canonicalPage, source: source, key: key)
            guard let self, let leaf, wideStoreKey == key, graph.entries.contains(where: { $0.leaf === leaf }) else { return }
            #if DEBUG
            ReaderSpreadDebugLog.note("EDGES measured page \(canonicalPage)")
            #endif
            updateWideLeaf(leaf)
        }
    }

    static let shapeLookahead = (behind: 6, ahead: 40)
    static let nextChapterLookahead = 6

    func probePageShapes(around visible: [Int]) {
        guard pairsPages, let key = wideStoreKey, let first = visible.min(), let last = visible.max(),
              displayPageCount > 0, !UserDefaults.standard.bool(forKey: "Reader.splitWideImages"),
              !ReaderPageShapeProbe.isOff else { return }
        let lower = max(1, first - Self.shapeLookahead.behind)
        let upper = min(displayPageCount, last + Self.shapeLookahead.ahead)
        guard lower <= upper else { return }
        shapeProbe.cancelPending()
        let middle = Double(first + last) / 2
        for page in (lower...upper).sorted(by: { abs(Double($0) - middle) < abs(Double($1) - middle) }) {
            let entry = graph.entries[page - 1]
            guard !entry.skipsProcessing, !entry.leaf.honbakoHasFinishedLoading else { continue }
            let source = ReaderPagedSplitStore.source(of: entry.page)
            guard ReaderPagedWideStore.shape(canonicalPage: entry.canonicalPage, source: source, key: key) == nil else { continue }
            let id = Self.shapeProbeID(page: entry.canonicalPage, source: source, key: key)
            shapeProbe.probe(entry.page, id: id, sourceKey: sourceId, store: temporaryPageStore) { [weak self, weak leaf = entry.leaf] wide in
                guard let self, let leaf else { return }
                pageShapeFound(leaf, source: source, key: key, wide: wide)
            }
        }
        for before in [true, false] {
            guard let neighbour = before ? previousChapter : nextChapter,
                  let pages = pageList.pagesAtHand(of: neighbour), !pages.isEmpty else { continue }
            let neighbourKey = ReaderPagedSplitStore.key(manga: manga, chapter: neighbour)
            let edge = before ? Array((1...pages.count).reversed())
                : Array(1...min(pages.count, Self.nextChapterLookahead))
            for page in edge {
                let source = ReaderPagedSplitStore.source(of: pages[page - 1])
                guard ReaderPagedWideStore.shape(canonicalPage: page, source: source, key: neighbourKey) == nil else { continue }
                let id = "\(neighbourKey)#\(page)#\(source ?? "")"
                shapeProbe.probe(pages[page - 1], id: id, sourceKey: sourceId, store: temporaryPageStore) { [weak self] wide in
                    guard let self, ReaderPagedWideStore.shape(canonicalPage: page, source: source, key: neighbourKey) == nil
                    else { return }
                    ReaderPagedWideStore.record(canonicalPage: page, source: source, wide: wide, key: neighbourKey)
                    guard wide else { return }
                    #if DEBUG
                    ReaderSpreadDebugLog.note("PROBE neighbour \(neighbour.key) page \(page) wide true")
                    #endif
                    let visible = pager?.viewControllers ?? []
                    guard !turning, navigation.finishMove == nil, !visible.contains(where: showsOnlyPreview) else { return }
                    reshapePreviews()
                    previewsChanged()
                }
            }
        }
    }

    static func shapeProbeID(page: Int, source: String?, key: String) -> String { "\(key)#\(page)#\(source ?? "")" }

    static let openingShapeWait: Duration = .milliseconds(900)
    static let openingShapeLimit = 40
    static let openingShapeReads = (device: 6, site: 4)

    func learnOpeningShapes(of chapter: HonbakoKit.Chapter, pages: [ChapterPage], through target: Int) async {
        guard pairsPages, !pages.isEmpty, !ReaderPageShapeProbe.isOff,
              !UserDefaults.standard.bool(forKey: "Reader.splitWideImages") else { return }
        let key = ReaderPagedSplitStore.key(manga: manga, chapter: chapter)
        let last = min(pages.count, target + 1)
        let wanted = Array((1...last).reversed().filter {
            ReaderPagedWideStore.shape(canonicalPage: $0, source: ReaderPagedSplitStore.source(of: pages[$0 - 1]), key: key) == nil
        }.prefix(Self.openingShapeLimit))
        #if DEBUG
        let began = CACurrentMediaTime()
        defer {
            let wide = (1...last).filter {
                ReaderPagedWideStore.isWide(canonicalPage: $0, source: ReaderPagedSplitStore.source(of: pages[$0 - 1]), key: key)
            }
            ReaderSpreadDebugLog.note("OPENSHAPES \(chapter.key) through \(last) asked \(wanted.count) wide \(wide) "
                + "unknown \((1...last).filter { ReaderPagedWideStore.shape(canonicalPage: $0, source: ReaderPagedSplitStore.source(of: pages[$0 - 1]), key: key) == nil }) "
                + "in \(Int((CACurrentMediaTime() - began) * 1000)) ms")
        }
        #endif
        guard !wanted.isEmpty else { return }
        let landing = previewPairs(of: chapter, pages: pages).pairs.first { $0.contains(target) } ?? [target]
        var prints: [Int: AsyncStream<Bool?>] = [:]
        for page in landing where pages[page - 1].picture == nil && pages[page - 1].fileName != nil {
            prints[page] = askForLandingPrint(of: pages[page - 1])
        }
        let sourceKey = sourceId
        let store = temporaryPageStore
        let fromSite = pages[target - 1].isRemote
        await withTaskGroup(of: (page: Int, wide: Bool?).self) { group in
            var queue = wanted.filter { prints[$0] == nil }[...]
            var running = 0
            func startNext() {
                guard let page = queue.popFirst() else { return }
                running += 1
                let item = pages[page - 1]
                group.addTask { (page, await ReaderPageShapeProbe.isWide(item, sourceKey: sourceKey, store: store)) }
            }
            for (page, shape) in prints where wanted.contains(page) {
                running += 1
                group.addTask { (page, await shape.first { _ in true } ?? nil) }
            }
            for _ in 0..<(fromSite ? Self.openingShapeReads.site : Self.openingShapeReads.device) { startNext() }
            group.addTask {
                try? await Task.sleep(for: Self.openingShapeWait)
                return (0, nil)
            }
            for await result in group {
                if result.page == 0 { break }
                running -= 1
                if let wide = result.wide {
                    ReaderPagedWideStore.record(canonicalPage: result.page,
                                                source: ReaderPagedSplitStore.source(of: pages[result.page - 1]),
                                                wide: wide, key: key)
                }
                startNext()
                if running == 0 { break }
            }
            group.cancelAll()
        }
    }

    private func askForLandingPrint(of page: ChapterPage) -> AsyncStream<Bool?> {
        let (shapes, found) = AsyncStream.makeStream(of: Bool?.self, bufferingPolicy: .bufferingNewest(1))
        let width = pagerFrame.width / 2
        let scale = max(1, traitCollection.displayScale)
        landingPrints.append(Task { [weak self] in
            defer { found.finish() }
            guard let address = await self?.imageAddress(of: page), !Task.isCancelled else { return }
            var request = await PageContentLoader.request(for: address.url, context: address.context, source: address.source,
                                                          width: width, scale: scale)
            request.priority = .high
            guard let image = try? await ImagePipeline.shared.image(for: request) else { return }
            found.yield(image.size.width > image.size.height)
        })
        return shapes
    }

    private func pageShapeFound(_ leaf: ReaderPageViewController, source: String?, key: String, wide: Bool) {
        let entry = graph.entries.first { $0.leaf === leaf }
        #if DEBUG
        ReaderSpreadDebugLog.note("PROBE page \(entry?.canonicalPage ?? -1) wide \(wide) loaded \(leaf.honbakoHasFinishedLoading)")
        #endif
        guard wideStoreKey == key, !leaf.honbakoHasFinishedLoading, let entry else { return }
        ReaderPagedWideStore.record(canonicalPage: entry.canonicalPage, source: source, wide: wide, key: key)
        if wide { updateWideLeaf(leaf) }
    }

    private func recordWideness(of leaf: ReaderPageViewController, wide: Bool) {
        guard let entry = graph.entries.first(where: { $0.leaf === leaf }), !entry.skipsProcessing,
              let key = wideStoreKey, !leaf.honbakoImageLoadFailed else { return }
        ReaderPagedWideStore.record(canonicalPage: entry.canonicalPage,
                                    source: ReaderPagedSplitStore.source(of: entry.page), wide: wide, key: key)
    }

    private var pageOffsetKey: String { "Reader.pagedPageOffset.\(manga.identifier)" }

    var pageOffset: Bool { Self.pageOffset(for: manga.identifier) }

    static func pageOffset(for mangaID: MangaIdentifier, defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: "Reader.pagedPageOffset.\(mangaID)") as? Bool ?? defaults.bool(forKey: "Reader.pagedPageOffset")
    }

    func shiftPairs() {
        guard pairsPages else { return }
        UserDefaults.standard.set(!pageOffset, forKey: pageOffsetKey)
        reshapePreviews()
        graph.spreads.removeAll()
        graph.plan = nil
        rebuildBookPlan()
        replacePagerForGraphChange(at: currentPage)
    }

    func restoreCachedSplits(chapter: HonbakoKit.Chapter, keeping reused: Set<Int>) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "Reader.splitWideImages") else { return }
        let cached = ReaderPagedSplitStore.halves(for: ReaderPagedSplitStore.key(manga: manga, chapter: chapter))
        guard !cached.isEmpty else { return }
        let rightFirst = (readingMode == .rtl) != defaults.bool(forKey: "Reader.reverseSplitOrder")
        graph.entries = graph.entries.flatMap { entry -> [ReaderPagedGraph.Entry] in
            guard let halves = cached[entry.canonicalPage],
                  halves.source == ReaderPagedSplitStore.source(of: entry.page),
                  !reused.contains(entry.canonicalPage) else { return [entry] }
            return [rightFirst, !rightFirst].map { isRight in
                var page = entry.page
                page.half = .init(picture: isRight ? halves.right : halves.left, isRight: isRight)
                return .init(canonicalPage: entry.canonicalPage, page: page, leaf: makeImageLeaf(), skipsProcessing: true)
            }
        }
    }

    private func repairSpreadsForImageShape() {
        guard pairsPages else { return }
        let visible = pager?.viewControllers ?? []
        let previousSpreads = Array(graph.spreads.values)
        let previousPlan = graph.plan
        rebuildBookPlan()
        guard graph.plan != previousPlan else { return }
        let keepsVisible = !visible.isEmpty && visible.allSatisfy { controller in
            graph.spreads.values.contains { $0 === controller }
        }
        if keepsVisible {
            if let pager, !(pager is HonbakoPageCurlViewController) {
                pager.setViewControllers(visible, direction: .forward, animated: false)
            }
            pageContentChanged()
        } else {
            let selectedPage = canonicalFocus.map(showPageNumber(forCanonicalPage:)) ?? currentPage
            #if DEBUG
            ReaderSpreadDebugLog.note("RELAY visible spread re-paired: was \(visible.flatMap(displayPages(in:)).sorted()), showing \(selectedPage)")
            #endif
            replacePagerForGraphChange(at: selectedPage)
            reportRestoredPages()
        }
        let onScreen = pager?.viewControllers ?? []
        for spread in previousSpreads where !graph.spreads.values.contains(where: { $0 === spread })
            && !onScreen.contains(where: { $0 === spread }) {
            spread.releaseLeaves()
        }
    }

    func applyDeferredWideLeaves() {
        #if DEBUG
        ReaderSpreadDebugLog.note("APPLYDEFERRED \(navigation.deferredWideLeaves.count) turning \(turning) finishMove \(navigation.finishMove != nil) neighbours \(navigation.neighboursChangedDuringTurn)")
        #endif
        guard !turning, navigation.finishMove == nil else {
            let ready = navigation.deferredWideLeaves.filter(repairsDuringTurn)
            guard !ready.isEmpty, repairSpreadsAheadDuringTurn() else { return }
            navigation.deferredWideLeaves.removeAll { leaf in ready.contains { $0 === leaf } }
            return
        }
        let leaves = navigation.deferredWideLeaves
        navigation.deferredWideLeaves.removeAll()
        let neighboursChanged = navigation.neighboursChangedDuringTurn
        navigation.neighboursChangedDuringTurn = false
        for leaf in leaves { updateWideLeaf(leaf) }
        if graph.holdsSpreadBehindVisiblePages { repairSpreadsForImageShape() }
        if neighboursChanged, let pager, !(pager is HonbakoPageCurlViewController) {
            let visible = pager.viewControllers ?? []
            if !visible.isEmpty { pager.setViewControllers(visible, direction: .forward, animated: false) }
        }
    }

    private func repairsDuringTurn(_ leaf: ReaderPageViewController) -> Bool {
        guard !UserDefaults.standard.bool(forKey: "Reader.splitWideImages"), !ReaderPageShapeProbe.isOff,
              let index = graph.entries.firstIndex(where: { $0.leaf === leaf }),
              let last = (pager?.viewControllers ?? []).flatMap(displayPages(in:)).max() else { return false }
        return index > last + 2
    }

    @discardableResult private func repairSpreadsAheadDuringTurn() -> Bool {
        let previousPlan = graph.plan
        let previousSpreads = graph.spreads
        let previousHolds = graph.holdsSpreadBehindVisiblePages
        rebuildBookPlan()
        guard graph.plan != previousPlan else { return true }
        let shown = (pager?.viewControllers ?? []).flatMap(displayPages(in:))
        if let previousPlan, let plan = graph.plan, let first = shown.min(), let last = shown.max() {
            let near = (first - 2)...(last + 2)
            let moved = previousPlan.groups.contains { group in
                group.contains { $0.canonicalIndex.map(near.contains) ?? false } && !plan.groups.contains(group)
            }
            if moved {
                graph.plan = previousPlan
                graph.spreads = previousSpreads
                graph.holdsSpreadBehindVisiblePages = previousHolds
                #if DEBUG
                ReaderSpreadDebugLog.note("AHEAD would move the spreads by \(shown.sorted()): waits")
                #endif
                return false
            }
        }
        #if DEBUG
        ReaderSpreadDebugLog.note("AHEAD re-paired during a turn")
        #endif
        navigation.neighboursChangedDuringTurn = true
        return true
    }

    private func updateWideLeaf(_ leaf: ReaderPageViewController) {
        guard let index = graph.entries.firstIndex(where: { $0.leaf === leaf }),
              !graph.entries[index].skipsProcessing else { return }
        let slideMoving = (navigation.slidePan?.view as? UIScrollView).map {
            $0.isTracking || $0.isDragging || $0.isDecelerating
        } ?? false
        if turning || navigation.finishMove != nil || slideMoving {
            if repairsDuringTurn(leaf), repairSpreadsAheadDuringTurn() {
                return
            }
            #if DEBUG
            ReaderSpreadDebugLog.note("DEFER page \(index + 1) turning \(turning) finishMove \(navigation.finishMove != nil) slide \(slideMoving)")
            #endif
            if !navigation.deferredWideLeaves.contains(where: { $0 === leaf }) {
                navigation.deferredWideLeaves.append(leaf)
            }
            return
        }
        let defaults = UserDefaults.standard
        guard leaf.isWideImage, defaults.bool(forKey: "Reader.splitWideImages"),
              let split = leaf.pageView?.cutDownTheMiddle() else {
            repairSpreadsForImageShape()
            return
        }
        let entry = graph.entries[index]
        if let chapter = graph.chapter {
            ReaderPagedSplitStore.store(.init(left: split.left, right: split.right,
                                              source: ReaderPagedSplitStore.source(of: entry.page)),
                                        canonicalPage: entry.canonicalPage,
                                        key: ReaderPagedSplitStore.key(manga: manga, chapter: chapter))
        }
        let rightFirst = (readingMode == .rtl) != defaults.bool(forKey: "Reader.reverseSplitOrder")
        let halves = [rightFirst, !rightFirst].map { isRight in
            var page = entry.page
            page.half = .init(picture: isRight ? split.right : split.left, isRight: isRight)
            return ReaderPagedGraph.Entry(canonicalPage: entry.canonicalPage, page: page,
                                          leaf: makeImageLeaf(), skipsProcessing: true)
        }
        graph.entries.replaceSubrange(index...index, with: halves)
        graph.spreads.removeAll()
        graph.plan = nil
        rebuildBookPlan()
        let destination = currentPage > index + 1 ? currentPage + 1 : currentPage
        replacePagerForGraphChange(at: destination)
        fetchImages(of: (index + 1)...(index + 2))
    }
}
