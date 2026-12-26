import UIKit

class ReaderInfoPageView: UIView {
    var crossing: ReaderChapterCrossing { didSet { boundary.show(crossing) } }

    var namesBeginning: Bool {
        get { boundary.namesBeginning }
        set {
            boundary.namesBeginning = newValue
            boundary.show(crossing)
        }
    }

    var honbakoContinue: (() -> Void)? { didSet { boundary.onContinue = honbakoContinue } }

    private(set) var adPage: HonbakoAdPageView?

    private let boundary = HonbakoChapterBoundaryView()

    init(_ crossing: ReaderChapterCrossing) {
        self.crossing = crossing
        super.init(frame: .zero)
        addSubview(boundary)
        boundary.show(crossing)
    }

    required init?(coder: NSCoder) { preconditionFailure("Honbako builds its screens in code") }

    func show(_ page: HonbakoAdPageView) {
        adPage = page
        page.showsContinue = false
        boundary.isHidden = true
        addSubview(page)
        setNeedsLayout()
    }

    func removeAd() {
        if let adPage, adPage.superview === self { adPage.removeFromSuperview() }
        adPage = nil
        boundary.isHidden = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        boundary.frame = bounds
        if let adPage, adPage.superview === self { adPage.lay(in: bounds, insets: safeAreaInsets) }
    }

    func applyTextTheme() {
        backgroundColor = ReadingPaper.shownGround
        boundary.applyTextTheme()
    }
}
