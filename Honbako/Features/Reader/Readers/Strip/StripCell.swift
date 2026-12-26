import AsyncDisplayKit

protocol StripCell: ASCellNode {
    func height(atWidth width: CGFloat) -> CGFloat
}

extension StripCell {
    func fullWidthSize(in offered: CGSize) -> CGSize {
        let width = offered.width.isFinite ? offered.width : 0
        return CGSize(width: width, height: height(atWidth: width))
    }
}

final class StripJointCell: ASCellNode, StripCell {
    static let seam: CGFloat = 1

    let crossing: ReaderChapterCrossing
    var isSeam: Bool { didSet { paper.isHidden = isSeam } }
    var goOn: (() -> Void)? { didSet { paper.honbakoContinue = goOn } }

    private let paper: ReaderTransitionNode
    private let margins: SideMargins

    init(_ crossing: ReaderChapterCrossing, margins: SideMargins, isSeam: Bool) {
        (self.crossing, self.margins, self.isSeam) = (crossing, margins, isSeam)
        paper = ReaderTransitionNode(crossing)
        super.init()
        paper.isHidden = isSeam
        addSubnode(paper)
    }

    func height(atWidth width: CGFloat) -> CGFloat {
        width > 0 ? isSeam ? Self.seam : margins.now.contentWidth(in: width) : 0
    }

    override func calculateSizeThatFits(_ offered: CGSize) -> CGSize { fullWidthSize(in: offered) }

    override func layout() {
        super.layout()
        let side = height(atWidth: bounds.width)
        paper.frame = CGRect(x: bounds.midX - side / 2, y: 0, width: side, height: bounds.height)
    }
}
