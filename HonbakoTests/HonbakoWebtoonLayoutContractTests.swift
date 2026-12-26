@testable import Honbako
import AsyncDisplayKit
import Testing
import UIKit

@MainActor
@Suite(.serialized)
struct HonbakoWebtoonLayoutContractTests {
    @Test("Items stack at full width with their queried heights; spacing follows every item, including the last")
    func stacking() async throws {
        let rig = try await LayoutRig([[100, 200], [nil, 50]])
        defer { rig.close() }
        #expect(rig.frame(0, 0) == CGRect(x: 0, y: 0, width: 300, height: 100))
        #expect(rig.frame(1, 0) == CGRect(x: 0, y: 100, width: 300, height: 200))
        #expect(rig.frame(0, 1) == CGRect(x: 0, y: 300, width: 300, height: 0), "A cell that is not StripCell is 0 tall")
        #expect(rig.frame(1, 1) == CGRect(x: 0, y: 300, width: 300, height: 50))
        #expect(rig.layout.collectionViewContentSize == CGSize(width: 300, height: 350))
        #expect(rig.layout.scrollDirection == .vertical)
        #expect(rig.layout.minimumInteritemSpacing == 0)
        #expect(rig.layout.sectionInset == .zero)

        rig.layout.gap = 10
        rig.relayout()
        #expect(rig.frame(1, 0)?.minY == 110)
        #expect(rig.frame(0, 1)?.minY == 320)
        #expect(rig.frame(1, 1)?.minY == 330)
        #expect(rig.layout.collectionViewContentSize.height == 390, "Four items, four spacings")
    }

    @Test("The plan places pieces with the gap below each, and finds them by height")
    func planLookups() {
        var plan = StripPlan(width: 300, gap: 20)
        plan.add([(nil, 100), (nil, 200)])
        plan.add([(nil, 0), (nil, 40)])
        plan.add([])
        #expect(plan.height == 420, "Four pieces, four gaps")
        #expect(plan.frame(at: [1, 1]) == CGRect(x: 0, y: 360, width: 300, height: 40))
        #expect(plan.piece(at: [0, 2]) == nil && plan.piece(at: [3, 0]) == nil)
        #expect(plan.path(at: -5) == [0, 0] && plan.path(at: 99) == [0, 0])
        #expect(plan.path(at: 110) == [0, 1], "In a gap, the next one down")
        #expect(plan.path(at: 330) == [1, 1], "One without a height is passed over")
        #expect(plan.path(at: 9_000) == [1, 1], "Below them all, the last")
        #expect(StripPlan().path(at: 0) == nil)
        #expect(plan.paths(from: 0, to: 420) == [[0, 0], [0, 1], [1, 1]])
        #expect(plan.paths(from: 100, to: 120).isEmpty, "Only a gap is there")
        #expect(plan.paths(from: 90, to: 121) == [[0, 0], [0, 1]])
        #expect(plan.reachable(-4, screen: 100) == 0 && plan.reachable(500, screen: 100) == 320 && plan.reachable(50, screen: 900) == 0)
    }

    @Test("A mark is found again by its piece, wherever that lies now")
    func planMarks() throws {
        let cells = (0..<4).map { _ in NSObject() }, ids = cells.map(ObjectIdentifier.init)
        var old = StripPlan(width: 300)
        old.add([(ids[0], 200), (ids[1], 200), (ids[2], 200)])
        let top = try #require(old.mark(atTop: 250)), middle = try #require(old.mark(inMiddleOf: 100, at: 250))
        var new = StripPlan(width: 300)
        new.add([(ids[3], 1_000)])
        new.add([(ids[0], 300), (ids[1], 400), (ids[2], 200)])
        #expect(new.offset(showing: top, screen: 100) == 1_350, "As many points into its piece as before")
        #expect(new.offset(showing: middle, screen: 100) == 1_450, "As far down its piece as before, in the middle of the screen")
        #expect(new.offset(showing: StripPlan.mark(topOf: [0, 1], id: ids[1]), screen: 100) == 1_300, "By its id before its old place")
        #expect(new.offset(showing: StripPlan.mark(topOf: [1, 2], id: nil), screen: 100) == 1_700)
        var gone = StripPlan(width: 300)
        gone.add([(ids[0], 200)])
        #expect(gone.offset(showing: top, screen: 100) == nil)
        var unknown = StripPlan(width: 300)
        unknown.add([(nil, 200)])
        #expect(unknown.mark(atTop: 10) == nil, "What can't be told apart can't be kept")
    }

    @Test("Attribute queries return the stored frames: by item, and every item intersecting a rect")
    func attributeQueries() async throws {
        let rig = try await LayoutRig([[100, 200, 300]])
        defer { rig.close() }
        let hits = rig.layout.layoutAttributesForElements(in: CGRect(x: 0, y: 50, width: 300, height: 60)) ?? []
        #expect(Set(hits.map(\.indexPath)) == [IndexPath(item: 0, section: 0), IndexPath(item: 1, section: 0)])
        #expect(rig.layout.layoutAttributesForItem(at: IndexPath(item: 9, section: 0)) == nil)
    }

    @Test("After keepPlace, the next layout keeps the top visible item still; only once")
    func preserveAcrossChangeAbove() async throws {
        let rig = try await LayoutRig([[200, 200, 200, 200, 200]])
        defer { rig.close() }
        rig.collection.view.contentOffset = CGPoint(x: 0, y: 450)

        rig.cells[0][0]?.height = 300
        rig.layout.keepPlace()
        #expect(rig.layout.isKeepingPlace)
        rig.relayout()
        #expect(!rig.layout.isKeepingPlace)
        #expect(rig.collection.view.contentOffset.y == 550, "Item 2 moved down 100 pt, so did the offset")

        rig.cells[0][1]?.height = 300
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 550, "Without the request the offset stays")
    }

    @Test("A resize of the top visible item itself does not move the offset")
    func anchorResize() async throws {
        let rig = try await LayoutRig([[200, 200, 200, 200, 200]])
        defer { rig.close() }
        rig.collection.view.contentOffset = CGPoint(x: 0, y: 450)
        rig.cells[0][2]?.height = 400
        rig.cells[0][3]?.height = 50
        rig.layout.keepPlace()
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 450)
    }

    @Test("When every item gets another size, what is in the middle of the screen stays there; only once")
    func keepsMiddle() async throws {
        let rig = try await LayoutRig([[800, 800, 800, 800, 800]])
        defer { rig.close() }
        rig.collection.view.contentOffset = CGPoint(x: 0, y: 1_500)
        rig.cells[0].forEach { $0?.height = 600 }
        rig.layout.keepMiddle()
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 1_050, "A quarter down item 2, as before")

        rig.cells[0].forEach { $0?.height = 800 }
        rig.layout.keepMiddle()
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 1_500, "And back again")

        rig.cells[0][0]?.height = 700
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 1_500, "Without the request the offset stays")
    }

    @Test("A held item stays at the viewport top through height changes until released, clamped to the content end")
    func heldPosition() async throws {
        let rig = try await LayoutRig([[200, 200, 200, 200, 200]])
        defer { rig.close() }
        rig.layout.pin(IndexPath(item: 2, section: 0))
        rig.collection.view.layoutIfNeeded()
        #expect(rig.collection.view.contentOffset.y == 400)

        rig.cells[0][0]?.height = 250
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 450)
        #expect(rig.layout.targetContentOffset(forProposedContentOffset: .zero) == CGPoint(x: 0, y: 450))

        rig.layout.unpin()
        rig.cells[0][0]?.height = 300
        rig.relayout()
        #expect(rig.collection.view.contentOffset.y == 450, "Released: nothing follows the item")
        #expect(rig.layout.targetContentOffset(forProposedContentOffset: CGPoint(x: 0, y: 7)) == CGPoint(x: 0, y: 7))

        rig.layout.pin(IndexPath(item: 4, section: 0))
        rig.collection.view.layoutIfNeeded()
        #expect(abs(rig.collection.view.contentOffset.y - (1100 - 600)) < 0.5, "The last item is held at the content end")
    }

    @Test("A held item is followed by identity when sections are inserted above it")
    func heldPositionFollowsNode() async throws {
        let rig = try await LayoutRig([[200, 200, 200, 200, 200, 200]])
        defer { rig.close() }
        rig.layout.pin(IndexPath(item: 2, section: 0))
        rig.collection.view.layoutIfNeeded()
        #expect(rig.collection.view.contentOffset.y == 400)
        await rig.insertSection([150], at: 0)
        #expect(rig.collection.view.contentOffset.y == 550)
        rig.layout.unpin()
    }

    @Test("A preserved visible position re-centres the same point of the centre item after a size change")
    func preservedVisiblePosition() async throws {
        let rig = try await LayoutRig([[200, 200, 200, 200, 200]])
        defer { rig.close() }
        #expect(rig.layout.targetContentOffset(forProposedContentOffset: CGPoint(x: 0, y: 3)) == CGPoint(x: 0, y: 3))
        rig.collection.view.contentOffset = CGPoint(x: 0, y: 250)
        rig.layout.rememberMiddle()
        for index in 0..<5 { rig.cells[0][index]?.height = 400 }
        rig.relayout()
        #expect(rig.layout.targetContentOffset(forProposedContentOffset: .zero) == CGPoint(x: 0, y: 800))
        rig.layout.forgetMiddle()
        #expect(rig.layout.targetContentOffset(forProposedContentOffset: CGPoint(x: 0, y: 3)) == CGPoint(x: 0, y: 3))
    }

    @Test("The reader has no zoom layer: its scroll view never zooms and nothing listens for a double tap")
    func readerHasNoZoom() throws {
        let reader = StripViewController(source: nil, manga: WebtoonFixture.manga(),
                                                 temporaryPageStore: ReaderTemporaryPageStore())
        #expect(reader.scrollView === reader.collectionNode.view)
        #expect(reader.scrollView.minimumZoomScale == 1)
        #expect(reader.scrollView.maximumZoomScale == 1)
        #expect(reader.scrollView.pinchGestureRecognizer?.isEnabled != true)
        #expect(WebtoonFixture.doubleTapRecognizers(in: reader.view).isEmpty)
        #expect(reader.collectionNode.collectionViewLayout is StripLayout)
    }
}

@MainActor
private final class LayoutRig: NSObject, ASCollectionDataSource {
    let layout = StripLayout()
    let collection: ASCollectionNode
    let window: UIWindow
    var cells: [[LayoutCell?]]
    private var plain: [IndexPath: ASCellNode] = [:]

    init(_ heights: [[CGFloat?]], size: CGSize = CGSize(width: 300, height: 600)) async throws {
        cells = heights.map { $0.map { $0.map(LayoutCell.init(height:)) } }
        collection = ASCollectionNode(collectionViewLayout: layout)
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        super.init()
        collection.dataSource = self
        collection.frame = CGRect(origin: .zero, size: size)
        window.addSubview(collection.view)
        window.isHidden = false
        await collection.reloadData()
        collection.view.layoutIfNeeded()
    }

    func frame(_ item: Int, _ section: Int) -> CGRect? {
        layout.layoutAttributesForItem(at: IndexPath(item: item, section: section))?.frame
    }

    func relayout() {
        layout.invalidateLayout()
        collection.view.layoutIfNeeded()
    }

    func insertSection(_ heights: [CGFloat], at index: Int) async {
        cells.insert(heights.map(LayoutCell.init(height:)), at: index)
        plain = [:]
        await collection.performBatch(animated: false) {
            collection.insertSections(IndexSet(integer: index))
        }
        collection.view.layoutIfNeeded()
    }

    func close() {
        window.isHidden = true
        collection.view.removeFromSuperview()
    }

    func numberOfSections(in collectionNode: ASCollectionNode) -> Int { cells.count }

    func collectionNode(_ collectionNode: ASCollectionNode, numberOfItemsInSection section: Int) -> Int {
        cells[section].count
    }

    func collectionNode(_ collectionNode: ASCollectionNode, nodeForItemAt indexPath: IndexPath) -> ASCellNode {
        if let cell = cells[indexPath.section][indexPath.item] { return cell }
        let node = ASCellNode()
        plain[indexPath] = node
        return node
    }
}

private final class LayoutCell: ASCellNode, StripCell {
    var height: CGFloat

    init(height: CGFloat) {
        self.height = height
        super.init()
    }

    func height(atWidth _: CGFloat) -> CGFloat { height }
}
