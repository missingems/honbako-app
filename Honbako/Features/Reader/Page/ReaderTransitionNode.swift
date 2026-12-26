import AsyncDisplayKit
import UIKit

class ReaderTransitionNode: ASDisplayNode {
    var crossing: ReaderChapterCrossing
    var honbakoContinue: (() -> Void)?

    private lazy var boundaryNode = ASDisplayNode { [weak self] in
        let boundary = HonbakoChapterBoundaryView()
        if let self { boundary.show(crossing) }
        boundary.onContinue = { [weak self] in self?.honbakoContinue?() }
        return boundary
    }

    init(_ crossing: ReaderChapterCrossing) {
        self.crossing = crossing
        super.init()
        automaticallyManagesSubnodes = true
    }

    override func layoutSpecThatFits(_: ASSizeRange) -> ASLayoutSpec {
        ASWrapperLayoutSpec(layoutElement: boundaryNode)
    }
}
