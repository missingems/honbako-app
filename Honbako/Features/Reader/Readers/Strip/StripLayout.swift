import AsyncDisplayKit
import UIKit

final class StripLayout: UICollectionViewFlowLayout {
    private(set) var plan = StripPlan()
    private(set) var isKeepingPlace = false

    private var cells: [[UICollectionViewLayoutAttributes]] = []
    private var pinned: StripPlan.Mark?
    private var middle: StripPlan.Mark?
    private var resized: StripPlan.Mark?

    var gap: CGFloat = 0 { didSet { if gap != oldValue { invalidateLayout() } } }

    override init() {
        super.init()
        minimumLineSpacing = 0
        minimumInteritemSpacing = 0
    }

    required init?(coder: NSCoder) {
        preconditionFailure("Honbako builds its screens in code")
    }

    func keepPlace() { isKeepingPlace = true }

    func pin(_ path: IndexPath) {
        pinned = StripPlan.mark(topOf: path, id: cell(at: path).map(ObjectIdentifier.init))
        invalidateLayout()
    }

    func unpin() { pinned = nil }

    var isPinned: Bool { pinned != nil }

    func rememberMiddle() { middle = markInMiddle }

    func keepMiddle() { resized = markInMiddle }

    private var markInMiddle: StripPlan.Mark? {
        collectionView.flatMap { plan.mark(inMiddleOf: $0.bounds.height, at: $0.contentOffset.y) }
    }

    func forgetMiddle() { middle = nil }

    func putBackPinned() {
        guard let collectionView, let target = offset(showing: pinned),
              abs(collectionView.contentOffset.y - target) > 0.5 else { return }
        collectionView.contentOffset.y = target
    }

    private func offset(showing mark: StripPlan.Mark?) -> CGFloat? {
        guard let collectionView, let mark else { return nil }
        let screen = collectionView.bounds.height
        return plan.offset(showing: mark, screen: screen).map { plan.reachable($0, screen: screen) }
    }

    override func prepare() {
        super.prepare()
        guard let collectionView else { return }
        let next = freshPlan()
        let keeps = isKeepingPlace || !plan.chapters.isEmpty && plan.chapters.count != next.chapters.count
        let top = keeps && pinned == nil && resized == nil ? plan.mark(atTop: collectionView.contentOffset.y) : nil
        isKeepingPlace = false
        plan = next
        cells = next.chapters.enumerated().map { section, pieces in
            pieces.enumerated().map { item, piece in
                let cell = UICollectionViewLayoutAttributes(forCellWith: IndexPath(item: item, section: section))
                cell.frame = CGRect(x: 0, y: piece.top, width: next.width, height: piece.height)
                return cell
            }
        }
        let mark = pinned ?? resized
        resized = nil
        let target = mark != nil ? offset(showing: mark)
            : top.flatMap { next.offset(showing: $0, screen: collectionView.bounds.height) }
        if let target, collectionView.contentOffset.y != target { collectionView.contentOffset.y = target }
    }

    private func freshPlan() -> StripPlan {
        guard let collectionView else { return StripPlan() }
        var plan = StripPlan(width: collectionView.bounds.width, gap: gap)
        for section in 0..<collectionView.numberOfSections {
            plan.add((0..<collectionView.numberOfItems(inSection: section)).map { item in
                let cell = cell(at: IndexPath(item: item, section: section))
                return (cell.map(ObjectIdentifier.init), max(0, (cell as? StripCell)?.height(atWidth: plan.width) ?? 0))
            })
        }
        return plan
    }

    private func cell(at path: IndexPath) -> ASCellNode? {
        (collectionView as? ASCollectionView)?.nodeForItem(at: path)
    }

    override var collectionViewContentSize: CGSize { CGSize(width: plan.width, height: plan.height) }

    override func layoutAttributesForItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        cells.indices.contains(path.section) && cells[path.section].indices.contains(path.item) ? cells[path.section][path.item] : nil
    }

    override func layoutAttributesForElements(in area: CGRect) -> [UICollectionViewLayoutAttributes]? {
        plan.paths(from: area.minY, to: area.maxY).map { cells[$0.section][$0.item] }
    }

    override func initialLayoutAttributesForAppearingItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        layoutAttributesForItem(at: path)
    }

    override func finalLayoutAttributesForDisappearingItem(at path: IndexPath) -> UICollectionViewLayoutAttributes? {
        layoutAttributesForItem(at: path)
    }

    override func shouldInvalidateLayout(forBoundsChange bounds: CGRect) -> Bool { bounds.width != plan.width }

    override func targetContentOffset(forProposedContentOffset proposed: CGPoint) -> CGPoint {
        CGPoint(x: proposed.x, y: offset(showing: pinned ?? middle) ?? proposed.y)
    }
}

final class StripCollectionView: ASCollectionView {
    override func layoutSubviews() {
        super.layoutSubviews()
        (collectionViewLayout as? StripLayout)?.putBackPinned()
    }
}
