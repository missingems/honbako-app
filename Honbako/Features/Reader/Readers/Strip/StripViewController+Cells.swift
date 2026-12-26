import AsyncDisplayKit
import UIKit

extension StripViewController: ASCollectionDataSource, ASCollectionDelegate {
    func numberOfSections(in _: ASCollectionNode) -> Int { parts.all.count }

    func collectionNode(_: ASCollectionNode, numberOfItemsInSection place: Int) -> Int { parts.all[place].pieces.count }

    func collectionNode(_: ASCollectionNode, nodeForItemAt path: IndexPath) -> ASCellNode {
        switch parts.all[path.section].pieces[path.item] {
        case .page(let page):
            let cell = StripPageCell(page, source: pageList.source, store: store, margins: margins)
            cell.strip = self
            guide(cell)
            return cell
        case .head: return joint(.previous, of: path.section)
        case .foot: return joint(.next, of: path.section)
        }
    }

    private func joint(_ side: ChapterRun.Side, of place: Int) -> StripJointCell {
        let cell = StripJointCell(crossing(side, of: place), margins: margins, isSeam: readsOn)
        cell.goOn = { [weak self, weak cell] in
            guard let self, let cell, let to = cell.crossing.to, let from = cell.crossing.from, chapter?.id == from.id else { return }
            host?.take(.entered(to))
            open(to, at: 1)
        }
        return cell
    }

    func collectionNode(_: ASCollectionNode, willDisplayItemWith cell: ASCellNode) {
        guard let page = cell as? StripPageCell else { return }
        guide(page)
        page.setJapaneseLearningVisible(guideIsShown)
    }

    func collectionNode(_: ASCollectionNode, didEndDisplayingItemWith cell: ASCellNode) {
        (cell as? StripPageCell)?.setJapaneseLearningVisible(false)
    }

    func looksDifferent() { host?.take(.looksDifferent) }

    func mayHaveResized(_ cell: ASCellNode) {
        if let path = collectionNode.indexPath(for: cell), let lies = layout.plan.piece(at: path) {
            let width = scrollView.bounds.width
            if layout.plan.width == width, let wanted = (cell as? StripCell)?.height(atWidth: width),
               abs(wanted - lies.height) < 0.001 { return }
            if lies.top < scrollView.contentOffset.y - 0.5 { layout.keepPlace() }
        }
        layout.invalidateLayout()
    }

    private var guideIsShown: Bool { guideIsOn && guideIsActive && stand == nil && viewIfLoaded?.window != nil }

    func configureJapaneseLearning(enabled: Bool, onSelect: HonbakoJapaneseSelectionHandler?) {
        (guideIsOn, guideSelects) = (enabled, onSelect)
        for page in pagesOnScreen { guide(page) }
        updateGuide()
    }

    func setJapaneseLearningActive(_ active: Bool) {
        guideIsActive = active
        updateGuide()
    }

    func updateGuide(on pages: [StripPageCell]? = nil) {
        let shown = guideIsShown
        (pages ?? pagesOnScreen).forEach { $0.setJapaneseLearningVisible(shown) }
    }

    private func guide(_ cell: StripPageCell) {
        cell.configureJapaneseLearning(enabled: guideIsOn, onSelect: guideSelects.map { select in
            { [weak self, weak cell] region, word, anchor in
                guard let self, let cell, guideIsShown, cell.isVisible else { return }
                select(region, word, anchor)
            }
        })
    }
}
