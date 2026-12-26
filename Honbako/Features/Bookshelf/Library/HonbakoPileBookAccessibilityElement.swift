import UIKit

final class HonbakoPileBookAccessibilityElement: UIAccessibilityElement {
    weak var pileView: HonbakoBookPileView?
    let bookID: String

    init(view: HonbakoBookPileView, bookID: String) {
        pileView = view
        self.bookID = bookID
        super.init(accessibilityContainer: view)
        accessibilityTraits = .button
        accessibilityIdentifier = "Honbako.Library.Book.\(bookID)"
        accessibilityHint = String(localized: "Open book")
    }

    override func accessibilityActivate() -> Bool {
        pileView?.openBook(withID: bookID) ?? false
    }
}
