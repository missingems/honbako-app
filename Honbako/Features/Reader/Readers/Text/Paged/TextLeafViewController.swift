import UIKit

final class TextLeafViewController: UIViewController {
    enum Place { case alone, left, right, facing }

    let slot: Int
    let sheets: [TextSheet]
    let place: Place
    private let geometry: ReaderTextPageGeometry
    private var pages: [TextSheetView] = []
    private let divider = UIView()
    private let edge = CAShapeLayer()

    init(slot: Int, sheets: [TextSheet], place: Place, geometry: ReaderTextPageGeometry) {
        (self.slot, self.sheets, self.place, self.geometry) = (slot, sheets, place, geometry)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        ReadingPaper.paint(view)
        pages = sheets.enumerated().map { order, sheet in
            let left = switch place {
            case .left: true
            case .right: false
            case .facing: order == 0
            case .alone: sheet.index.isMultiple(of: 2)
            }
            return TextSheetView(sheet, isLeftHand: left)
        }
        pages.forEach(view.addSubview)
        guard place == .facing else { return }
        divider.backgroundColor = ReadingPaper.shownInk.withAlphaComponent(0.15)
        divider.isUserInteractionEnabled = false
        view.addSubview(divider)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let paper = view.bounds
        guard paper.width > 0, let first = pages.first else { return }
        switch place {
        case .alone:
            first.lay(in: paper, insets: geometry.textInsets)
        case .left, .right:
            first.lay(in: paper, insets: Self.insets(place, width: paper.width, geometry: geometry))
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edge.frame = paper
            edge.path = ReaderBookSpineView.pagePath(in: paper, bindingEdge: place == .left ? .right : .left)
            view.layer.mask = edge
            CATransaction.commit()
        case .facing:
            layFacing(on: paper.inset(by: geometry.spreadOuterInsets))
        }
    }

    private func layFacing(on paper: CGRect) {
        let line = ReaderTextPageGeometry.spreadSpacing, pixel = 1 / max(1, traitCollection.displayScale)
        let half = ((paper.width - line) / 2 / pixel).rounded(.down) * pixel
        var insets = geometry.textInsets
        insets.right += half - geometry.pageSize.width
        for (page, x) in zip(pages, [paper.minX, paper.maxX - half]) {
            page.lay(in: CGRect(x: x, y: paper.minY, width: half, height: paper.height), insets: insets)
        }
        divider.frame = CGRect(x: paper.midX - line / 2, y: paper.minY, width: line, height: paper.height).insetBy(dx: 0, dy: 20)
    }

    static func insets(_ place: Place, width: CGFloat, geometry: ReaderTextPageGeometry) -> UIEdgeInsets {
        var insets = geometry.textInsets
        let spare = max(0, width - geometry.pageSize.width), outer = geometry.spreadOuterInsets
        if place == .left {
            insets.left += outer.left
            insets.right += spare - outer.left
        } else {
            insets.right += outer.right
            insets.left += spare - outer.right
        }
        return insets
    }
}

final class TextSheetView: UIView {
    static let numberLine: CGFloat = 20

    let words: UITextView
    private let number = UILabel()

    init(_ sheet: TextSheet, isLeftHand: Bool) {
        words = UITextView(usingTextLayoutManager: false)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        words.backgroundColor = .clear
        (words.isEditable, words.isSelectable, words.isScrollEnabled) = (false, false, false)
        words.contentInsetAdjustmentBehavior = .never
        words.textContainer.lineFragmentPadding = 0
        if #available(iOS 26.0, *) {
            for effect in [words.topEdgeEffect, words.bottomEdgeEffect, words.leftEdgeEffect, words.rightEdgeEffect] { effect.isHidden = true }
        }
        words.attributedText = sheet.text

        number.text = (sheet.index + 1).formatted(.number.grouping(.never))
        number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        number.textColor = ReadingPaper.shownInk.withAlphaComponent(0.45)
        number.textAlignment = isLeftHand ? .left : .right
        number.isAccessibilityElement = false
        addSubview(words)
        addSubview(number)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func lay(in place: CGRect, insets: UIEdgeInsets) {
        frame = place
        words.frame = bounds
        if words.textContainerInset != insets { words.textContainerInset = insets }
        let line = CGRect(x: 0, y: bounds.maxY - insets.bottom + 2, width: bounds.width, height: Self.numberLine - 2)
        number.frame = line.inset(by: UIEdgeInsets(top: 0, left: insets.left, bottom: 0, right: insets.right))
    }
}
