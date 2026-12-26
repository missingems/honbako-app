import HonbakoKit
import UIKit

extension ReaderPagedGraph {
    static func numbers(of pages: [ChapterPage], in old: [ChapterPage]) -> [Int?] {
        var places: [String: [Int]] = [:]
        for (index, page) in old.enumerated().reversed() {
            guard let source = ReaderPagedSplitStore.source(of: page) else { continue }
            places[source, default: []].append(index + 1)
        }
        return pages.map { page in ReaderPagedSplitStore.source(of: page).flatMap { places[$0]?.popLast() } }
    }
}

extension ReaderPagedViewController {
    func honbakoTakeUp(_ change: HonbakoPageListChange) -> Bool? {
        guard honbakoPagesAreLaidOut, let chapter, let pager, let visible = pager.viewControllers else { return false }
        guard change.isShown(by: pageList.pages) else { return nil }
        guard isStill, !fingerMovesPages, navigation.finishMove == nil, navigation.deferredWideLeaves.isEmpty,
              !navigation.neighboursChangedDuringTurn else { return false }
        let shown = visible.flatMap(displayPages(in:)).filter { $0 != 0 || graph.indexLeaf == nil }
        guard shown.allSatisfy({ (1...displayPageCount).contains($0) }) else { return false }
        guard shown.allSatisfy({ actualPageIndex(from: $0) <= change.common }) else { return nil }

        let pages = pageList.chapterPages(for: change.listed, in: chapter)
        let beside = slideNeighbours(of: visible)
        let (leaves, spreads) = replacePages(with: pages, common: change.common, of: chapter)
        host?.take(.listed(pages))
        if !zip(beside, slideNeighbours(of: visible)).allSatisfy({ $0 === $1 }) {
            pager.setViewControllers(visible, direction: .forward, animated: false)
        }
        for spread in spreads { spread.releaseLeaves() }
        for leaf in leaves { leaf.honbakoReleasePreloadedImage() }
        settled(on: visible)
        (pager as? HonbakoPageCurlViewController)?.neighbourMayBeReady()
        return true
    }

    private func slideNeighbours(of visible: [UIViewController]) -> [UIViewController?] {
        guard !(pager is HonbakoPageCurlViewController), let page = visible.first else { return [] }
        return [adjacent(to: page, forward: false, loading: false), adjacent(to: page, forward: true, loading: false)]
    }

    private func replacePages(with pages: [ChapterPage], common: Int, of chapter: HonbakoKit.Chapter)
        -> (leaves: [ReaderPageViewController], spreads: [ReaderBookSpreadViewController]) {
        let old = graph.entries, plan = graph.plan
        let numbers = ReaderPagedGraph.numbers(of: pages, in: pageList.pages)
        carryShapes(to: pages, from: numbers, of: chapter)

        let kept = old.prefix { $0.canonicalPage <= common }.count
        let spreads = graph.spreads.filter { group, _ in
            plan?.groups[group].allSatisfy { ($0.canonicalIndex ?? 0) <= kept } == true
        }
        let dropped = graph.spreads.filter { spreads[$0.key] == nil }.map(\.value)
        graph.spreads = spreads

        let leaves = Dictionary(grouping: old, by: \.canonicalPage)
        graph.entries = zip(pages, numbers).enumerated().flatMap { index, listed -> [ReaderPagedGraph.Entry] in
            guard let number = listed.1, let entries = leaves[number] else {
                return [.init(canonicalPage: index + 1, page: listed.0, leaf: makeImageLeaf())]
            }
            return entries.map { entry in
                var page = listed.0
                if entry.skipsProcessing { page.half = entry.page.half }
                entry.leaf.honbakoRenumber(as: page)
                return .init(canonicalPage: index + 1, page: page, leaf: entry.leaf, skipsProcessing: entry.skipsProcessing)
            }
        }
        restoreCachedSplits(chapter: chapter, keeping: Set(numbers.indices.filter { numbers[$0] != nil }.map { $0 + 1 }))
        pageList.show(pages, of: chapter)
        passedPages.forget(after: common)
        navigation.preparedDisplay = nil
        rebuildBookPlan()
        let held = Set(graph.entries.map { ObjectIdentifier($0.leaf) })
        return (old.map(\.leaf).filter { !held.contains(ObjectIdentifier($0)) }, dropped)
    }

    private func carryShapes(to pages: [ChapterPage], from numbers: [Int?], of chapter: HonbakoKit.Chapter) {
        let key = ReaderPagedSplitStore.key(manga: manga, chapter: chapter)
        let moved = zip(pages, numbers).enumerated().compactMap { index, listed -> (from: Int, to: Int, source: String?)? in
            guard let number = listed.1, number != index + 1 else { return nil }
            return (number, index + 1, ReaderPagedSplitStore.source(of: listed.0))
        }
        let known = moved.map { page in
            (page, wide: ReaderPagedWideStore.shape(canonicalPage: page.from, source: page.source, key: key),
             edges: ReaderPagedSpreadStore.edges(canonicalPage: page.from, source: page.source, key: key))
        }
        for (page, wide, edges) in known {
            if let wide { ReaderPagedWideStore.record(canonicalPage: page.to, source: page.source, wide: wide, key: key) }
            if let edges { ReaderPagedSpreadStore.record(edges, canonicalPage: page.to, source: page.source, key: key) }
        }
        shapeProbe.cancelPending()
        shapeProbe.rename(moved.map { page in
            (Self.shapeProbeID(page: page.from, source: page.source, key: key),
             Self.shapeProbeID(page: page.to, source: page.source, key: key))
        })
    }
}
