import AsyncDisplayKit
import HonbakoKit
import UIKit

struct ReadyNext {
    var id: String?
    var task: Task<Void, Never>?
    var retryAfter = Date.distantPast
    var asked: (page: Int, at: Date)?

    mutating func forget() {
        task?.cancel()
        self = ReadyNext()
    }

    func mayAsk(at page: Int) -> Bool {
        guard retryAfter <= .now else { return false }
        guard let asked, asked.page == page else { return true }
        return asked.at.timeIntervalSinceNow <= -0.5
    }
}

extension StripViewController {
    func prepareNext(around page: Int) {
        guard let chapter, pageList.chapter?.id == chapter.id,
              HonbakoNextChapterPreloadPolicy.shouldPrepare(page: page, total: pageList.pages.count), readyNext.mayAsk(at: page) else { return }
        readyNext.asked = (page, .now)
        guard let next = host?.neighbour(.next, of: chapter), next.id != chapter.id, next.id != readyNext.id else { return }
        readyNext.task?.cancel()
        readyNext.id = next.id
        readyNext.task = Task { [weak self] in
            guard let pages = await self?.pageList.prepare(next), let self,
                  !Task.isCancelled, self.chapter?.id == chapter.id, readyNext.id == next.id else { return }
            guard !pages.isEmpty else {
                (readyNext.id, readyNext.retryAfter) = (nil, .now + HonbakoNextChapterPreloadPolicy.retryDelay)
                return
            }
            await warmer.warm(pages, first: HonbakoNextChapterPreloadPolicy.firstPages, of: next.key, from: pageList.manga.sourceKey,
                              room: .init(width: view.bounds.width, scale: view.traitCollection.displayScale))
        }
    }

    func lookBeside() {
        guard readsOn, stand == nil, let here = parts.place(of: chapter) else { return }
        let seen = layout.plan.paths(from: scrollView.bounds.minY, to: scrollView.bounds.maxY)
        let bottom = seen.last
        if seen.first.map({ $0 == IndexPath(item: 0, section: 0) }) ?? true { grow(.previous) }

        let part = parts.all[here], atFoot = bottom == IndexPath(item: part.foot, section: here)
        if atFoot || bottom == nil { host?.take(.finished) }
        noteEnd(atFoot && here == parts.all.count - 1 ? part.chapter : nil)

        let last = parts.all.count - 1
        guard bottom.map({ $0.section == last }) ?? true else { return }
        let left = bottom.map { parts.all[last].foot - $0.item } ?? 0
        if left <= UserDefaults.standard.integer(forKey: "Reader.pagesToPreload") { grow(.next) }
    }

    private func noteEnd(_ chapter: HonbakoKit.Chapter?) {
        let isEnd = chapter.map { host?.neighbour(.next, of: $0) == nil } ?? false
        if isEnd, !hasNotedEnd, let chapter, let host, host.endsBook(after: chapter) {
            note.show(String(localized: "You’ve Reached the End"), in: view, overControls: !host.barsHidden)
        }
        hasNotedEnd = isEnd
    }

    private func grow(_ side: ChapterRun.Side) {
        guard growth[side] == nil, let chapter, let beside = host?.neighbour(side, of: chapter),
              beside.id != chapter.id, parts.place(of: beside) == nil else { return }
        let round = growthRound
        growth[side] = Task { [weak self] in
            guard let pages = await self?.pageList.prepare(beside) else { return }
            while self?.isScrolling == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self, round == growthRound else { return }
            growth[side] = nil
            guard !Task.isCancelled, !pages.isEmpty, parts.place(of: beside) == nil else { return }
            put(beside, pages, on: side)
        }
    }

    func stopGrowing() {
        growthRound += 1
        growth.values.forEach { $0.cancel() }
        growth = [:]
    }

    private func put(_ chapter: HonbakoKit.Chapter, _ pages: [ChapterPage], on side: ChapterRun.Side) {
        change(above: side == .previous) { [self] in
            collectionNode.insertSections([parts.extend(side, with: chapter, pages: pages)])
        }
        let seen = layout.plan.paths(from: scrollView.bounds.minY, to: scrollView.bounds.maxY)
        if let far = parts.surplus(after: side, reading: self.chapter), !seen.contains(where: { $0.section == far }) {
            change(above: far == 0) { [self] in
                parts.remove(at: far)
                collectionNode.deleteSections([far])
            }
        }
        renewJoints()
    }

    private func change(above: Bool, _ changes: @escaping () -> Void) {
        if above { layout.keepPlace() }
        collectionNode.performBatch(animated: false, updates: changes, completion: nil)
        collectionNode.waitUntilAllUpdatesAreProcessed()
    }

    func crossing(_ side: ChapterRun.Side, of place: Int) -> ReaderChapterCrossing {
        parts.crossing(side, of: place) { $0.id == self.chapter?.id ? self.host?.neighbour(side, of: $0) : nil }
    }

    func renewJoints() {
        guard let here = parts.place(of: chapter) else { return }
        let part = parts.all[here]
        var ends: [(ChapterRun.Side, Int)] = []
        if here == 0, part.lead > 0 { ends.append((.previous, 0)) }
        if here == parts.all.count - 1, part.hasFoot { ends.append((.next, part.foot)) }
        let old = ends.compactMap { side, item -> IndexPath? in
            let path = IndexPath(item: item, section: here), now = crossing(side, of: here)
            guard let was = (collectionNode.nodeForItem(at: path) as? StripJointCell)?.crossing,
                  was.from?.id != now.from?.id || was.to?.id != now.to?.id else { return nil }
            return path
        }
        guard !old.isEmpty else { return }
        change(above: old.contains { (layout.plan.piece(at: $0)?.top ?? 0) < scrollView.contentOffset.y - 0.5 }) { [self] in
            collectionNode.reloadItems(at: old)
        }
    }

    func reshapeJoints() {
        let joints = parts.all.indices.flatMap { place in
            [0, parts.all[place].foot].compactMap {
                collectionNode.nodeForItem(at: IndexPath(item: $0, section: place)) as? StripJointCell
            }
        }.filter { $0.isSeam != readsOn }
        guard !joints.isEmpty else { return }
        for joint in joints {
            joint.isSeam = readsOn
            joint.setNeedsLayout()
        }
        layout.keepPlace()
        layout.invalidateLayout()
    }

    func neighboursChanged() {
        readyNext.asked = nil
        Task { [weak self] in
            while self?.isAtRest == false {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            self?.renewJoints()
        }
    }

    func honbakoTakeUp(_ change: HonbakoPageListChange) -> Bool? {
        guard stand == nil, let place = parts.all.firstIndex(where: { $0.chapter.key == change.key.chapterKey }),
              change.isShown(by: parts.all[place].pages) else { return nil }
        let part = parts.all[place], old = (part.lead + change.common)..<(part.lead + change.shown.count)
        let first = IndexPath(item: old.lowerBound, section: place), end = IndexPath(item: old.upperBound, section: place)
        let seen = layout.plan.paths(from: scrollView.bounds.minY, to: scrollView.bounds.maxY).filter(parts.isPage(at:))
        guard !seen.contains(where: { $0 >= first && $0 < end }) else { return nil }
        let lieAbove = seen.contains { $0 >= end }
        guard isAtRest, !lieAbove || !seen.contains(where: { $0 < first }) else { return false }

        let new = pageList.chapterPages(for: change.listed, in: part.chapter).dropFirst(change.common)
        self.change(above: lieAbove) { [self] in
            parts.replace(old, of: place, with: new)
            if !old.isEmpty { collectionNode.deleteItems(at: old.map { IndexPath(item: $0, section: place) }) }
            if !new.isEmpty { collectionNode.insertItems(at: new.indices.map { IndexPath(item: part.lead + $0, section: place) }) }
        }
        scrollView.layoutIfNeeded()

        guard part.chapter.id == chapter?.id else { return true }
        let pages = parts.all[place].pages
        pageList.show(pages, of: part.chapter)
        host?.take(.listed(pages))
        let wasScrolling = isScrolling
        toldPage = nil
        look()
        isScrolling = wasScrolling
        host?.take(.looksDifferent)
        return true
    }
}
